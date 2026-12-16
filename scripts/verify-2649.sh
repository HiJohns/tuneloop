#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2649.sh — Evidence Contract 执行器（#2649）。
#
# 用法：bash scripts/verify-2649.sh <r12|r2>
#
#   r12 → docs/evidence/2649/R12-orphan-compensation.txt   （23505 竞态后的 IAM 组织补偿）
#   r2  → docs/evidence/2649/R2-org-count.txt              （重名拒绝路径的 IAM 组织数不变）
#         同时刷新 docs/evidence/2455/R2-create-conflict.txt（Decision Lock D4：同一内容、
#         同一 provenance，由本单 fix commit 重新生成）
#
# 每行产物首行为 provenance：
#   # build=1.0.<short> # commit=<full> # dirty=false
# 并在 artifact 末尾追加可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c8352c7c37b05e98222dd7b1c441e8ce053c0b1c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2649
EDIR="docs/evidence/$ISSUE"
EDIR_2455="docs/evidence/2455"
# Provenance 锚定到本单最新 fix commit（与 pre-ready P12/P14 同口径）：证据提交后重新生成
# 仍保持一致，不会因 HEAD 后移（docs(evidence) 提交）导致 artifact 与 evidence.json 冲突。
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$EDIR" "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

# run_heavy: one heavy command under the host lock (falls back to direct exec).
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines emitted by t.Logf/echo.
extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Z0-9_]+=' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Z0-9_]+=' \
    | awk '!seen[$0]++'
}

go_test_row() { # <artifact> <test-regex> <log-name>
  local artifact="$1" regex="$2" log="$ROOT/tmp/evidence-$ISSUE/$3.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$regex" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  return $rc
}

# R12：IAM 建组织成功、本地 db.Create 撞 uq_sites_tenant_name → 补偿删除 IAM 组织；
# 补偿失败只记 CRITICAL，对外仍是 409。
row_r12() {
  local artifact="$EDIR/R12-orphan-compensation.txt"
  go_test_row "$artifact" '^TestCreateSite_OrphanOrgCompensation_2649$' r12 || return 1
  grep -Fq 'HTTP=409' "$artifact" || return 1
  grep -Fq 'CODE=40900' "$artifact" || return 1
  grep -Fq 'IAM_CREATE_CALLS=1' "$artifact" || return 1
  grep -Fq 'ORG_DELETE_CALLS=1' "$artifact" || return 1
  grep -Fq 'ORG_COUNT_UNCHANGED=1' "$artifact" || return 1
  grep -Fq 'LOCAL_ROWS_ADDED=0' "$artifact" || return 1
  grep -Fq 'NEG_HTTP=409' "$artifact" || return 1
  grep -Fq 'NEG_COMP_ERR_LOGGED=1' "$artifact" || return 1
  grep -Fq 'NEG_ORG_COUNT_UNCHANGED=0' "$artifact" || return 1
  return 0
}

# R2：重名创建由 IAM 判定 → 409/40900 中文；IAM 组织数不变（拒绝路径不产生组织）。
# 同一份运行同时刷新 #2455 的 R2 artifact（D4：内容与 provenance 与本单一致）。
row_r2() {
  local artifact="$EDIR/R2-org-count.txt" legacy="$EDIR_2455/R2-create-conflict.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers \
      -run '^TestCreateSite_DuplicateNameRejectedByIAM_2455$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  [ "$rc" = "0" ] || return 1
  # #2455 的冻结 artifact 由本单 fix commit 重新生成（Decision Lock D4）。
  mkdir -p "$EDIR_2455"
  cp "$artifact" "$legacy"
  grep -Fq 'HTTP=409' "$artifact" || return 1
  grep -Fq 'CODE=40900' "$artifact" || return 1
  grep -Fq 'MSG_ZH=1' "$artifact" || return 1
  grep -Fq 'IAM_CALLS=1' "$artifact" || return 1
  grep -Fq 'LOCAL_ROWS_ADDED=0' "$artifact" || return 1
  grep -Fq 'TRIMMED_CASE_HTTP=409' "$artifact" || return 1
  grep -Fq 'ORG_COUNT_UNCHANGED=1' "$artifact" || return 1

  # #2455 evidence.json 的 R2 行 actual 必须与刷新后的 artifact 同批派生（禁止手抄）。
  # 该单已冻结：assert 保持 2455 计划原文（P12 口径），只更新 actual 并标注来源。
  if [ -f "$EDIR_2455/evidence.json" ]; then
    python3 - "$EDIR_2455/evidence.json" "$artifact" <<'PY' || echo "WARN:EVIDENCE_SYNC_FAILED" >&2
import json
import re
import sys

path, artifact = sys.argv[1], sys.argv[2]
text = open(artifact, encoding="utf-8").read()
tokens = {}
for match in re.finditer(r"^([A-Z][A-Z0-9_]+)=(\S.*)$", text, re.MULTILINE):
    tokens.setdefault(match.group(1), match.group(2).strip())

required = ("HTTP", "CODE", "MSG_ZH", "IAM_CALLS", "LOCAL_ROWS_ADDED",
            "TRIMMED_CASE_HTTP", "ORG_COUNT_UNCHANGED")
missing = [name for name in required if name not in tokens]
if missing:
    sys.exit("artifact missing tokens: " + ",".join(missing))

actual = (
    "PASS："
    + "、".join(f"{name}={tokens[name]}" for name in required)
    + "（由 #2649 fix commit 重新生成）"
)

bundle = json.load(open(path, encoding="utf-8"))
updated = 0
for row in bundle.get("rows", []):
    if row.get("id") == "R2":
        row["actual"] = actual
        updated += 1
with open(path, "w", encoding="utf-8") as handle:
    json.dump(bundle, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
print(f"EVIDENCE_SYNC=R2 rows={updated}")
PY
  fi
  return 0
}

ROW="${1:-}"
case "$ROW" in
  r12) row_r12 ;;
  r2) row_r2 ;;
  *)
    echo "usage: $0 <r12|r2>" >&2
    exit 2 ;;
esac

rc=$?
if [ "$rc" = "0" ]; then
  echo "$ROW: PASS"
else
  echo "$ROW: FAIL"
fi
exit "$rc"
