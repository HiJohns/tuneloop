#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2956.sh — 证据生成器（#2956 删除 PC 品牌化死代码 + 规格口径对齐）
#
# 行定义（Accepted Plan #2956 Rev 1 / Decision Lock D1–D7）：
#   r1  死代码消失 + 零引用 + 断链消失；父提交红样（git show/git grep）证明断言不自证真
#                                       → docs/evidence/2956/R1-dead-code.txt
#   r2  PC 生产构建（npm run build）      → docs/evidence/2956/R2-build.txt
#   r3  ESLint no-undef 零错误            → docs/evidence/2956/R3-eslint.txt
#   r4  规格口径（ui.md §1.1 / §3.2 / §6.1）→ docs/evidence/2956/R4-docs.txt
#
# 用法：bash scripts/verify-2956.sh r1|r2|r3|r4
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       末行 `# RESULT=PASS|FAIL`；dirty=true 判 FAIL
#       只输出 NAME=VALUE token（构建/eslint 原始日志留 TMPDIR，退出清理）
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2956
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
PC_DIR="$REPO/frontend-pc"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

DEAD_LOGIN="frontend-pc/src/pages/Login/index.tsx"
DEAD_PROVIDER="frontend-pc/src/components/BrandProvider/index.tsx"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2
WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-$ISSUE-$MODE-XXXXXX")" || exit 2
trap 'rm -f "$LOG" "$RAW"; rm -rf "$WORK"' EXIT
: > "$LOG"

finish() {
  local art="$OUT_DIR/$1"
  if [ "$DIRTY" = "true" ]; then
    echo "EVIDENCE_DIRTY: uncommitted changes outside $EVIDENCE_DIR" >&2
    RC=1
  fi
  if [ "$RC" = "0" ]; then printf '# RESULT=PASS\n' >> "$LOG"; else printf '# RESULT=FAIL\n' >> "$LOG"; fi
  { printf '%s\n' "$PROV"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fxq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

ref_hits() { # 源码树引用计数（BrandProvider + pages/Login 两个模式）
  grep -rn "BrandProvider\|pages/Login" frontend-pc/src 2>/dev/null | wc -l | tr -d ' '
}

BASE_REF="$(git rev-parse "$FIX_SHA^")"
# R1 红样必须取「删除前」的基线：首个 fix(issue-2956) 提交的父提交
# （后续返工提交的父提交已不含死代码，不能作为删除类红样）。
FIRST_FIX_SHA="$(git log --format=%H --grep="^fix(issue-$ISSUE)" --reverse 2>/dev/null | head -1)"
R1_BASE_REF="$(git rev-parse "${FIRST_FIX_SHA:-$FIX_SHA}^")"

case "$MODE" in
r1)
  files_present=0
  [ -e "$DEAD_LOGIN" ] && files_present=$((files_present + 1))
  [ -e "$DEAD_PROVIDER" ] && files_present=$((files_present + 1))
  green_refs="$(ref_hits)"
  broken=0; [ -d frontend-pc/src/pages/components ] && broken=1

  red_files=0
  git cat-file -e "$R1_BASE_REF:$DEAD_LOGIN" 2>/dev/null && red_files=$((red_files + 1))
  git cat-file -e "$R1_BASE_REF:$DEAD_PROVIDER" 2>/dev/null && red_files=$((red_files + 1))
  red_refs="$(git grep -h -E "BrandProvider|pages/Login" "$R1_BASE_REF" -- frontend-pc/src 2>/dev/null | wc -l | tr -d ' ')"

  # 「断链」定义：消费页存在，但它的相对导入目标目录不存在
  # （pages/Login 的 '../components/BrandProvider' 解析为 src/pages/components/...）。
  base_login_present=0
  git cat-file -e "$R1_BASE_REF:$DEAD_LOGIN" 2>/dev/null && base_login_present=1
  base_pages_components=0
  git cat-file -e "$R1_BASE_REF:frontend-pc/src/pages/components" 2>/dev/null && base_pages_components=1
  red_broken=0
  if [ "$base_login_present" = "1" ] && [ "$base_pages_components" = "0" ]; then red_broken=1; fi

  echo "GREEN_FILES_PRESENT=$files_present" >> "$LOG"
  echo "GREEN_REF_HITS=$green_refs" >> "$LOG"
  echo "GREEN_BROKEN_IMPORT=$broken" >> "$LOG"
  echo "RED_FILES_PRESENT=$red_files" >> "$LOG"
  echo "RED_REF_HITS=$red_refs" >> "$LOG"
  echo "RED_REF_HITS_ATLEAST_2=$([ "$red_refs" -ge 2 ] && echo 1 || echo 0)" >> "$LOG"
  echo "RED_BROKEN_IMPORT=$red_broken" >> "$LOG"

  [ "$files_present" = "0" ] || RC=1
  [ "$green_refs" = "0" ] || RC=1
  [ "$broken" = "0" ] || RC=1
  [ "$red_files" = "2" ] || RC=1
  [ "$red_refs" -ge 2 ] || RC=1
  [ "$red_broken" = "1" ] || RC=1

  require_tokens "$LOG" "GREEN_FILES_PRESENT=0" "GREEN_REF_HITS=0" "GREEN_BROKEN_IMPORT=0" \
    "RED_FILES_PRESENT=2" "RED_REF_HITS_ATLEAST_2=1" "RED_BROKEN_IMPORT=1"
  finish "R1-dead-code.txt"
  ;;
r2)
  ( cd "$PC_DIR" && heavy npm run build ) > "$RAW" 2>&1
  build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$LOG"
  idx=0; [ -f "$PC_DIR/dist/index.html" ] && idx=1
  echo "DIST_INDEX=$idx" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1
  [ "$idx" = "1" ] || RC=1

  if [ "$build_rc" != "0" ]; then
    # 失败分级：同命令跑父提交（tmp 内导出 + 复用依赖），区分「本单引入」与「既存」。
    echo "--- build log (tail) ---" >> "$LOG"
    tail -20 "$RAW" >> "$LOG"
    mkdir -p "$WORK/base"
    git archive "$BASE_REF" frontend-pc | tar -x -C "$WORK/base" 2>/dev/null || true
    base_exit="not-run"
    if [ -d "$WORK/base/frontend-pc" ]; then
      ln -s "$PC_DIR/node_modules" "$WORK/base/frontend-pc/node_modules" 2>/dev/null || true
      ( cd "$WORK/base/frontend-pc" && heavy npm run build ) > "$WORK/base-build.log" 2>&1
      base_exit=$?
    fi
    echo "BASE_BUILD_EXIT=$base_exit" >> "$LOG"
  fi

  require_tokens "$LOG" "BUILD_EXIT=0" "DIST_INDEX=1"
  finish "R2-build.txt"
  ;;
r3)
  if [ ! -d "$PC_DIR/node_modules" ]; then
    echo "NOUNDEF_ERRORS=missing-deps" >> "$LOG"
    echo "ESLINT_ERRORS_TOTAL=missing-deps" >> "$LOG"
    RC=1
    finish "R3-eslint.txt"
  fi
  ( cd "$PC_DIR" && heavy npx eslint "src/**/*.{js,jsx}" --format json ) > "$RAW" 2>&1
  # eslint 退出码：0 无 error；1 有 error；2 配置/致命错误（仍按报告统计，不静默）
  python3 - "$RAW" <<'PY' >> "$LOG"
import json, sys
raw = open(sys.argv[1], encoding='utf-8', errors='replace').read()
start = raw.find('[')
data = []
if start != -1:
    try:
        data = json.loads(raw[start:])
    except Exception:
        data = []
errors_total = 0
noundef = 0
for f in data:
    for m in f.get('messages', []) or []:
        if m.get('severity') == 2:
            errors_total += 1
            if m.get('ruleId') == 'no-undef':
                noundef += 1
print(f"NOUNDEF_ERRORS={noundef}")
print(f"ESLINT_ERRORS_TOTAL={errors_total}")
PY
  require_tokens "$LOG" "NOUNDEF_ERRORS=0"
  # 允许 ESLINT_ERRORS_TOTAL>0（既有 lint 债，D6），但必须记录在案。
  grep -Eq '^ESLINT_ERRORS_TOTAL=[0-9]+$' "$LOG" || RC=1
  finish "R3-eslint.txt"
  ;;
r4)
  # Rev 2（D8）：文档级 sweep 不变式，输出固定 10 个 token（顺序见 Accepted Plan §3.3）。
  # 命中行号只写 stderr（不写 artifact，保证 token 行数恒定）。
  UI_DOC="docs/spec/ui/ui.md"
  R4_RED1_REF="${R4_RED1_REF:-697dfa979^}"   # 首个 fix 提交之父（删除前基线）
  R4_RED2_REF="${R4_RED2_REF:-442d9c5c0}"     # Round 2 被拒 HEAD

  SWEEP_PY="$WORK/sweep-2956.py"
  cat > "$SWEEP_PY" <<'SWEEP_PY_EOF'
import re
import sys

KW = ['BrandProvider', 'brand-config', '白标', '--brand-primary', '--brand-logo-url',
      'useBrandConfig', 'getBrandConfig', 'globalData.brandConfig']
AFF = ['✅', '实现', '注入', '动态加载', 'setProperty', 'getApp().globalData',
       'import ', 'config=', '已上线', '已支持', '写入方']
NEG = ['未接入', '未实现', '已删除', '不存在', '没有', '规划中', '另立 Issue',
       '不读取', '无任何', '已移除', '已下线', '未提供']


def scan(path, label):
    prose = 0
    fence = 0
    prose_lines = []
    fence_lines = []
    in_fence = False
    with open(path, encoding='utf-8', errors='replace') as fh:
        for idx, raw in enumerate(fh, 1):
            line = raw.rstrip('\n')
            if line.strip().startswith('```'):
                in_fence = not in_fence
                continue
            has_kw = any(k in line for k in KW)
            has_aff = any(a in line for a in AFF)
            has_neg = any(n in line for n in NEG)
            if in_fence:
                if has_kw and not has_neg:
                    fence += 1
                    fence_lines.append(idx)
            else:
                if has_kw and has_aff and not has_neg:
                    prose += 1
                    prose_lines.append(idx)
    if prose_lines:
        print(f'[{label}] prose hits at lines: {prose_lines}', file=sys.stderr)
    if fence_lines:
        print(f'[{label}] code-fence hits at lines: {fence_lines}', file=sys.stderr)
    return prose, fence


def coverage(path):
    rows = []
    total_line = ''
    header_line = ''
    in_section = False
    with open(path, encoding='utf-8', errors='replace') as fh:
        for raw in fh:
            line = raw.rstrip('\n')
            if line.startswith('> 覆盖度') and not header_line:
                header_line = line
            if re.match(r'^##\s*五', line):
                in_section = True
                continue
            if in_section and line.startswith('## '):
                in_section = False
            if not in_section:
                continue
            if line.startswith('**总体覆盖率') and not total_line:
                total_line = line
                continue
            if not line.startswith('|'):
                continue
            cells = [c.strip() for c in line.strip().strip('|').split('|')]
            if all(re.fullmatch(r':?-{2,}:?', c) for c in cells if c):
                continue
            if '功能模块' in line:
                continue
            rows.append(line)
    impl = sum(1 for r in rows if '100%' in r)
    unimpl = sum(1 for r in rows if '未实现' in r)
    total = len(rows)
    pairs = re.findall(r'(\d+)\s*/\s*(\d+)', total_line)
    ok = 0
    if len(pairs) == 1:
        n, m = int(pairs[0][0]), int(pairs[0][1])
        if m == total and n == impl and (total - impl) == unimpl:
            if unimpl == 0 or ('100%' not in total_line and '100%' not in header_line):
                ok = 1
    return total, impl, unimpl, ok


green, red1, red2 = sys.argv[1], sys.argv[2], sys.argv[3]
red1_ok, red2_ok = sys.argv[4] == '1', sys.argv[5] == '1'

gp, gf = scan(green, 'green')
print(f'DOC_BRAND_CLAIM_HITS={gp}')
print(f'DOC_BRAND_CODE_FENCE_HITS={gf}')

rows, impl, unimpl, ok = coverage(green)
print(f'DOC_COVERAGE_ROWS={rows}')
print(f'DOC_COVERAGE_IMPL_ROWS={impl}')
print(f'DOC_COVERAGE_UNIMPL_ROWS={unimpl}')
print(f'DOC_COVERAGE_TOTAL_CONSISTENT={ok}')

if red1_ok:
    rp, rf = scan(red1, 'red1')
    print(f'DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1={1 if rp >= 1 else 0}')
    print(f'DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1={1 if rf >= 1 else 0}')
else:
    print('DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=missing-ref')
    print('DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=missing-ref')

if red2_ok:
    _, _, _, red_ok = coverage(red2)
    print(f'DOC_COVERAGE_TOTAL_CONSISTENT_RED={red_ok}')
else:
    print('DOC_COVERAGE_TOTAL_CONSISTENT_RED=missing-ref')
SWEEP_PY_EOF

  GREEN_TXT="$WORK/ui-green.md"
  RED1_TXT="$WORK/ui-red1.md"
  RED2_TXT="$WORK/ui-red2.md"
  cp "$UI_DOC" "$GREEN_TXT"
  git show "$R4_RED1_REF:$UI_DOC" > "$RED1_TXT" 2>/dev/null || : > "$RED1_TXT"
  git show "$R4_RED2_REF:$UI_DOC" > "$RED2_TXT" 2>/dev/null || : > "$RED2_TXT"
  RED1_OK=0; [ -s "$RED1_TXT" ] && RED1_OK=1
  RED2_OK=0; [ -s "$RED2_TXT" ] && RED2_OK=1
  echo "R4_RED1_REF=$R4_RED1_REF" >&2
  echo "R4_RED2_REF=$R4_RED2_REF" >&2
  python3 "$SWEEP_PY" "$GREEN_TXT" "$RED1_TXT" "$RED2_TXT" "$RED1_OK" "$RED2_OK" >> "$LOG"

  require_tokens "$LOG" \
    "DOC_BRAND_CLAIM_HITS=0" \
    "DOC_BRAND_CODE_FENCE_HITS=0" \
    "DOC_COVERAGE_ROWS=16" \
    "DOC_COVERAGE_IMPL_ROWS=15" \
    "DOC_COVERAGE_UNIMPL_ROWS=1" \
    "DOC_COVERAGE_TOTAL_CONSISTENT=1" \
    "DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1" \
    "DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1" \
    "DOC_COVERAGE_TOTAL_CONSISTENT_RED=0"

  if [ "$RC" = "0" ]; then echo "DOCS_EXIT=0" >> "$LOG"; else echo "DOCS_EXIT=1" >> "$LOG"; fi

  require_tokens "$LOG" "DOCS_EXIT=0"
  finish "R4-docs.txt"
  ;;
esac
