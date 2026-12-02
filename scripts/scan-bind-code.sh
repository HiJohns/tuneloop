#!/usr/bin/env bash
# scan-bind-code.sh — 「bindmsg 出口业务码必须是 40002」防漂移闸（#2769）。
#
# 背景：同一类「请求体绑定失败」曾同时回 40000 / 40001 / 40002（33 处无业务规律），
# 三张绑定文案表的 code 字段把漂移固化成了契约。本闸让漂移无法再静默进入主干。
#
# 用法：
#   bash scripts/scan-bind-code.sh --check      # 全部出口必须 40002；违规 → exit 1
#   bash scripts/scan-bind-code.sh --report     # 打印统计 + 逐条明细（不判红）
#   bash scripts/scan-bind-code.sh --self-test  # 夹具自检：一条 40001 假出口必须判红
#
# 解析方式：以 `bindmsg.Message(` / `bindmsg.MessageScoped(` 为锚点，在前后 400 字符
# 窗口内取最近的 `"code": N`；取不到 → UNRESOLVED 并 exit 2（不静默当 0）。
# `--check` 同时要求计划 §1 清单（CHECKLIST，33 条文件:行锚点）全部命中且为 40002；
# 任一条目因行号漂移失配 → `CHECKLIST_MISS` + `CHECKLIST_DRIFT=1` + exit 1
# （#2769 Round 1 低危建议 1：漂移不得让覆盖率静默下降）。`--self-test` 的夹具建在
# 项目 `tmp/` 下（仓库约定：临时目录一律用项目 tmp/）。
#
# 输出（机器可判定）：
#   BIND_SITES=<出口数> CODE_40002=<数> CODE_OTHER=<数> UNRESOLVED=<数>
#   CHECKLIST_COVERED=<计划 §1 清单中被确认 40002 的条数>
#   OK: <file>:<line> <code> / VIOLATION: <file>:<line> code=<n>
#   SCAN_EXIT=0|1|2
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

SCAN_ROOT="${BIND_SCAN_ROOT:-$ROOT}"
MODE="${1:---check}"
case "$MODE" in
  --check|--report|--self-test) ;;
  -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) echo "usage: $0 [--check|--report|--self-test]" >&2; exit 2 ;;
esac

# Plan §1 checklist: the 33 sites that answered 40000/40001 before #2769.
CHECKLIST="backend/handlers/api.go:867
backend/handlers/api.go:934
backend/handlers/api.go:1066
backend/handlers/confirmation_session.go:70
backend/handlers/face_verify.go:47
backend/handlers/face_verify.go:106
backend/handlers/iam_orphan.go:213
backend/handlers/instrument.go:960
backend/handlers/lease.go:130
backend/handlers/lease.go:189
backend/handlers/lease.go:345
backend/handlers/lease.go:401
backend/handlers/merchant.go:201
backend/handlers/merchant.go:685
backend/handlers/merchant.go:765
backend/handlers/merchant_member.go:148
backend/handlers/merchant_member.go:484
backend/handlers/merchant_member.go:971
backend/handlers/permission_manage.go:120
backend/handlers/permission_manage.go:169
backend/handlers/pricing.go:122
backend/handlers/pricing.go:257
backend/handlers/role_manage.go:126
backend/handlers/role_manage.go:177
backend/handlers/setup.go:65
backend/handlers/site_member.go:91
backend/handlers/site_member.go:181
backend/handlers/transit_site_admin.go:430
backend/handlers/user_staff.go:208
backend/handlers/user_staff.go:1348
backend/handlers/user_staff.go:1878
backend/handlers/user_staff.go:2518
backend/handlers/user_staff.go:2579"

scan() { # <scan-root> <default|checklist-only> [strict-checklist]
  local root="$1" mode="$2" strict="${3:-1}"
  BIND_SCAN_ROOT="$root" BIND_CHECKLIST="$CHECKLIST" BIND_MODE="$mode" \
    BIND_STRICT_CHECKLIST="$strict" python3 - <<'PY'
import os, pathlib, re, sys

root = pathlib.Path(os.environ['BIND_SCAN_ROOT'])
mode = os.environ['BIND_MODE']
strict_checklist = os.environ.get('BIND_STRICT_CHECKLIST', '1') == '1'
anchor = re.compile(r'bindmsg\.Message(?:Scoped)?\(')
code_re = re.compile(r'"code"\s*:\s*(\d+)')

sites = []
unresolved = []
for path in sorted((root / 'backend/handlers').glob('*.go')):
    if path.name.endswith('_test.go'):
        continue
    text = path.read_text()
    for m in anchor.finditer(text):
        pos = m.start()
        line = text[:pos].count('\n') + 1
        window = text[max(0, pos - 400):pos]
        matches = list(code_re.finditer(window))
        if matches:
            code = matches[-1].group(1)
        else:
            fwd = list(code_re.finditer(text[pos:pos + 400]))
            code = fwd[0].group(1) if fwd else None
        rel = str(path.relative_to(root))
        if code is None:
            unresolved.append((rel, line, 'UNRESOLVED'))
        else:
            sites.append((rel, line, code))

by_code = {}
for _, _, code in sites:
    by_code[code] = by_code.get(code, 0) + 1

others = [(f, l, c) for f, l, c in sites if c != '40002']

checklist = [line.strip() for line in os.environ.get('BIND_CHECKLIST', '').splitlines() if line.strip()]
covered = 0
missing = []
for entry in checklist:
    rel, _, want_line = entry.rpartition(':')
    key = (rel, int(want_line))
    hit = [c for f, l, c in sites if (f, l) == key]
    if hit and hit[0] == '40002':
        covered += 1
    else:
        missing.append(f'{rel}:{want_line} (resolved={hit[0] if hit else "no-anchor-at-line"})')

print(f'BIND_SITES={len(sites)}')
print(f'CODE_40002={by_code.get("40002", 0)}')
print(f'CODE_OTHER={len(others)}')
print(f'UNRESOLVED={len(unresolved)}')
print(f'CHECKLIST_COVERED={covered}')
print(f'CHECKLIST_TOTAL={len(checklist)}')
print(f'CHECKLIST_MISS_COUNT={len(missing)}')

for f, l, c in sites:
    print(('OK: ' if c == '40002' else 'VIOLATION: ') + f'{f}:{l} code={c}')
for f, l, c in unresolved:
    print(f'UNRESOLVED: {f}:{l}')
for entry in missing:
    print(f'CHECKLIST_MISS: {entry}')

exit_code = 0
if unresolved:
    exit_code = 2
elif others:
    exit_code = 1
elif missing and strict_checklist:
    # #2769 Round 1 audit（低危建议 1）：清单条目行号漂移过去会让
    # CHECKLIST_COVERED 静默下降而闸仍然 0。现在清单未全覆盖即判红，漂移必须
    # 显式修（更新 CHECKLIST 锚点），不得静默降级。
    print('CHECKLIST_DRIFT=1')
    exit_code = 1
print(f'SCAN_EXIT={exit_code}')
sys.exit(exit_code)
PY
}

if [ "$MODE" = "--self-test" ]; then
  mkdir -p "$ROOT/tmp"
  fixture="$(mktemp -d "$ROOT/tmp/bind-self.XXXXXX")"
  trap 'rm -rf "$fixture"' EXIT
  mkdir -p "$fixture/dirty/backend/handlers" "$fixture/clean/backend/handlers"

  cat > "$fixture/dirty/backend/handlers/sample.go" <<'GO'
package handlers

func Sample(c *gin.Context) {
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": bindmsg.Message(err)})
		return
	}
}
GO
  cat > "$fixture/clean/backend/handlers/sample.go" <<'GO'
package handlers

func Sample(c *gin.Context) {
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
}
GO

  dirty_out="$(scan "$fixture/dirty" default 0 2>&1)"; dirty_rc=$?
  clean_out="$(scan "$fixture/clean" default 0 2>&1)"; clean_rc=$?

  detected=0
  printf '%s' "$dirty_out" | grep -q '^CODE_OTHER=1$' && detected=1
  printf 'SELF_TEST_DETECTED=%d\n' "$detected"
  printf 'SELF_TEST_CLEAN=%d\n' "$clean_rc"
  [ "$detected" = "1" ] && [ "$clean_rc" = "0" ] && exit 0 || exit 1
fi

if [ "$MODE" = "--report" ]; then
  scan "$SCAN_ROOT" default || true
  exit 0
fi

scan "$SCAN_ROOT" default
