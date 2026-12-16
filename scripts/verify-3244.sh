#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3244.sh — evidence runner for #3244
#   价格排序 SQL 的商户折扣绑定参数缺少显式类型：pgx extended protocol 把
#   `CASE ... THEN ? / ELSE ?` 的值槽推断成 text，绑定 int 折扣时 encode 失败，
#   预生产/生产 `sort=price_asc|price_desc` 与用户端默认 `sort=price` 全部 500。
#
# 用法：bash scripts/verify-3244.sh <r1..r4|selfcheck>
#   r1  docs/evidence/3244/R1-sql-cast.txt        折扣 CASE 显式 cast + 空集分支（文本 + 扩展协议执行 + 红绿）
#   r2  docs/evidence/3244/R2-existing-sort.txt   既有 #3047 排序契约不回退
#   r3  docs/evidence/3244/R3-handler-extended.txt handler 端到端（扩展协议）：public 两向 + 用户端默认 sort=price
#   r4  docs/evidence/3244/R4-audit.txt           同类审计（33 处 Raw/Exec + 2 处 clause.Expr + CASE 站点）
#
# 约定（#3046 / #3244 D5）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3244（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 回显全量套件被禁止（P20）：r1..r3 只跑 `-run` 定向用例。
#   * 合同对账是全套（r1..r4 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e28442709e065c012e1adbfbf26f33df644ba01d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    sed -n '3,33p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3244
OUT_DIR="$REPO/docs/evidence/$ISSUE"
AUDIT_DOC="$OUT_DIR/sql-bind-audit.md"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3244}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3244}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3244}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# run_case <mode> <go test name> <token prefix> —— 单条后端契约用例（-v 以取 token）
run_case() {
  local mode=$1 test_name=$2 prefix=$3
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "^${test_name}$" ) > "$raw" 2>&1
  local test_rc=$?
  sed -n "s/.*DISC3244_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$raw" | sort -u >> "$LOG"
  sed -n "s/.*SORT3181_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$raw" | sort -u >> "$LOG"
  note "${prefix}_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "契约用例 ${test_name} 未通过（见 ${prefix}_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token "${prefix}_TEST_EXIT" 0
}

finish() { # artifact-name
  local art="$OUT_DIR/$1" lib_rc=0 provline
  # provenance 先算到变量再截断 tracked 产物（否则 dirty 恒为 true）。
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$art"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" | tee -a "$art"
    lib_rc=${PIPESTATUS[0]}
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail | tee -a "$art"
    lib_rc=1
  fi
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

case "$MODE" in

r1)
  run_case r1 TestDiscountCaseSQLText3244 L1
  run_case r1r TestDiscountCaseSQLRuntime3244 L1R
  expect_token TEST_PG_MODE cache_statement
  expect_token SQL_CAST_OK 1
  expect_token SQL_EMPTY_OK 1
  expect_token EXT_EMPTY_OK 1
  expect_token EXT_NONEMPTY_OK 1
  expect_token EXT_UNTYPED_FAILS 1
  finish "R1-sql-cast.txt"
  ;;

r2)
  run_case r2 TestPublicInstrumentsPriceSort3047 L2
  expect_token ASC_MATCH 1
  expect_token DESC_MATCH 1
  if [ "$(grep -E '^L2_TEST_EXIT=' "$LOG" | tail -1 | cut -d= -f2-)" = "0" ] \
     && [ "$(grep -E '^ASC_MATCH=' "$LOG" | tail -1 | cut -d= -f2-)" = "1" ] \
     && [ "$(grep -E '^DESC_MATCH=' "$LOG" | tail -1 | cut -d= -f2-)" = "1" ]; then
    note "EXISTING_SORT_PASS=1"
  else
    note "EXISTING_SORT_PASS=0"
  fi
  note "EXISTING_SORT_EXIT=$(grep -E '^L2_TEST_EXIT=' "$LOG" | tail -1 | cut -d= -f2-)"
  expect_token EXISTING_SORT_PASS 1
  expect_token EXISTING_SORT_EXIT 0
  finish "R2-existing-sort.txt"
  ;;

r3)
  run_case r3 TestPublicInstrumentsPriceSort3244 L3
  expect_token TEST_PG_MODE cache_statement
  expect_token HANDLER_ASC_OK 1
  expect_token HANDLER_DESC_OK 1
  expect_token HANDLER_USER_OK 1
  expect_token HANDLER_UNTYPED_FAILS 1
  finish "R3-handler-extended.txt"
  ;;

r4)
  # 4 条清点命令（判据见 docs/evidence/3244/sql-bind-audit.md §1）
  note "=== 清点 1：CASE 分支的未 cast 值槽 ==="
  grep -rnE '(WHEN|THEN|ELSE) \?' backend --include='*.go' | grep -v _test | grep -vE '\?::' >> "$LOG" || true
  case_uncast="$(grep -rnE '(WHEN|THEN|ELSE) \?' backend --include='*.go' | grep -v _test | grep -vE '\?::' | grep -oE '(WHEN|THEN|ELSE) \?' | wc -l | tr -d ' ')"
  note "AUDIT_CASE_UNCAST=${case_uncast}"

  note "=== 清点 1b：带显式 cast 的 CASE 站点（文件数） ==="
  cast_sites="$(grep -rl 'WHEN ?::uuid THEN ?::numeric' backend --include='*.go' | grep -v _test | wc -l | tr -d ' ')"
  grep -rn 'WHEN ?::uuid THEN ?::numeric' backend --include='*.go' | grep -v _test >> "$LOG" || true
  note "AUDIT_CAST_SITES=${cast_sites}"

  note "=== 清点 2：clause.Expr{SQL: ... Vars ...} ==="
  grep -rn 'clause.Expr{SQL:' backend --include='*.go' | grep -v _test >> "$LOG" || true
  expr_vars="$(grep -rn 'clause.Expr{SQL:' backend --include='*.go' | grep -v _test | wc -l | tr -d ' ')"
  note "AUDIT_EXPR_VARS=${expr_vars}"

  note "=== 清点 3：Raw/Exec 含绑定参数 ==="
  grep -rnE '(Raw|Exec)\(' backend --include='*.go' | grep -v _test | grep '?' >> "$LOG" || true
  raw_total="$(grep -rnE '(Raw|Exec)\(' backend --include='*.go' | grep -v _test | grep '?' | wc -l | tr -d ' ')"
  note "AUDIT_RAW_TOTAL=${raw_total}"

  note "=== 审计表核对（$AUDIT_DOC） ==="
  if [ ! -r "$AUDIT_DOC" ]; then
    fail "审计表缺失：$AUDIT_DOC"
    table_rows=0; unsafe_left=0
  else
    table_rows="$(awk '
      /<!-- audit-table:start -->/ {inb=1; next}
      /<!-- audit-table:end -->/ {inb=0}
      inb && /^[[:space:]]*\|/ {
        line=$0
        gsub(/^[[:space:]]*\|/, "", line); gsub(/\|[[:space:]]*$/, "", line)
        n=split(line, c, "|")
        if (n < 5) next
        if (c[1] ~ /^[[:space:]]*#/) next
        if (c[1] ~ /^[-: ]+$/) next
        print
      }' "$AUDIT_DOC" | wc -l | tr -d ' ')"
    unsafe_left="$(awk -F'|' '
      /<!-- audit-table:start -->/ {inb=1; next}
      /<!-- audit-table:end -->/ {inb=0}
      inb && /^[[:space:]]*\|/ {
        if ($2 ~ /^[[:space:]]*#/) next
        if ($2 ~ /^[-: ]+$/) next
        verdict=$5
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", verdict)
        if (verdict == "需修复") count++
      }
      END {print count+0}' "$AUDIT_DOC")"
    if grep -q '待定' "$AUDIT_DOC"; then
      fail "审计表仍含「待定」行"
    fi
  fi
  note "AUDIT_TABLE_ROWS=${table_rows}"
  note "AUDIT_UNSAFE_LEFT=${unsafe_left}"

  expect_token AUDIT_CASE_UNCAST 0
  expect_token AUDIT_CAST_SITES 1
  expect_token AUDIT_EXPR_VARS 2
  expect_token AUDIT_RAW_TOTAL 33
  expect_token AUDIT_TABLE_ROWS 33
  expect_token AUDIT_UNSAFE_LEFT 0
  finish "R4-audit.txt"
  ;;
esac
