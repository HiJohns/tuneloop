#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3396.sh — evidence runner for #3396
#   GET /api/user/instruments：Count / Find 查询错误必须 fail-closed（500/50000），
#   禁止再退化为「200 + 空列表 + total=0」（把数据源故障伪装成没有数据）。
#
# 用法：bash scripts/verify-3396.sh <r1|r2|r3|r4|selfcheck>
#   r1  docs/evidence/3396/R1-count-fail.txt   Count 失败 → 500/50000 + 日志含 tenant/参数 + legacy canary
#   r2  docs/evidence/3396/R2-find-fail.txt    Find 失败 → 500/50000（Count 成功，锁定失败点）
#   r3  docs/evidence/3396/R3-happy-path.txt   正常路径 200/20000 + list + total（真实测试库）
#   r4  docs/evidence/3396/R4-docs-api.txt     api.md §6.0 两行 5xx + 实现文案为字面量
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3396（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 只跑 `-run` 定向用例（P20：禁止本地全量套件；全量归 P5）。
#   * 合同对账是全套（r1..r4 产物齐备）后才全绿：首轮生成全部产物，
#     再整体复跑一遍让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|selfcheck) ;;
  *)
    sed -n '3,22p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3396
OUT_DIR="$REPO/docs/evidence/$ISSUE"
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3396}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3396}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3396}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
# #3434: fix commit is an immutable pin；禁止由历史反推。
FIX_COMMIT_PIN="0b7887697a9fe77b9624f5d89fa07771e422d04d"
FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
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

# run_case <mode> <go test name> <token prefix>
run_case() {
  local mode=$1 test_name=$2 prefix=$3
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "^${test_name}$" ) > "$raw" 2>&1
  local test_rc=$?
  sed -n "s/.*USER3396_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$raw" | sort -u >> "$LOG"
  note "${prefix}_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "契约用例 ${test_name} 未通过（见 ${prefix}_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token "${prefix}_TEST_EXIT" 0
}

# ensure_test_db — 一次性测试库不存在则创建（幂等；失败视为已存在）。
ensure_test_db() {
  local psql_bin=""
  if command -v psql >/dev/null 2>&1; then
    psql_bin="$(command -v psql)"
  elif [ -x "$HOME/opt/pg/bin/psql" ]; then
    psql_bin="$HOME/opt/pg/bin/psql"
  fi
  if [ -z "$psql_bin" ]; then
    note "TEST_DB_PSQL=missing(依赖 Go 侧报错，不静默跳过)"
    return 0
  fi
  if PGPASSWORD="$POSTGRES_PASSWORD" "$psql_bin" -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" \
      -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='${TUNELOOP_TEST_DB}'" 2>/dev/null | grep -q 1; then
    note "TEST_DB_PRESENT=${TUNELOOP_TEST_DB}"
    return 0
  fi
  if PGPASSWORD="$POSTGRES_PASSWORD" "$psql_bin" -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" \
      -d postgres -c "CREATE DATABASE \"${TUNELOOP_TEST_DB}\"" >/dev/null 2>&1; then
    note "TEST_DB_CREATED=${TUNELOOP_TEST_DB}"
  else
    note "TEST_DB_CREATE_FAILED=${TUNELOOP_TEST_DB}"
  fi
  return 0
}

finish() { # artifact-name
  local art="$OUT_DIR/$1" lib_rc=0 provline
  # provenance 先算到变量再写产物（否则 tracked 产物本身会让 dirty 恒为 true）。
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
  run_case r1 TestUserInstruments3396CountFail R1
  expect_token R1_COUNT_HTTP 500
  expect_token R1_COUNT_CODE 50000
  expect_token R1_COUNT_MSG_HIT 1
  expect_token R1_COUNT_LIST_ABSENT 1
  expect_token R1_COUNT_LOG_TENANT 1
  expect_token R1_COUNT_LEGACY_200_EMPTY 1
  note "R1_OK=1"
  finish "R1-count-fail.txt"
  ;;

r2)
  run_case r2 TestUserInstruments3396FindFail R2
  expect_token R2_FIND_HTTP 500
  expect_token R2_FIND_CODE 50000
  expect_token R2_FIND_MSG_HIT 1
  expect_token R2_FIND_LIST_ABSENT 1
  expect_token R2_FIND_LOG_TENANT 1
  expect_token R2_COUNT_OK 1
  note "R2_OK=1"
  finish "R2-find-fail.txt"
  ;;

r3)
  ensure_test_db
  run_case r3 TestUserInstruments3396HappyPath R3
  expect_token R3_HAPPY_HTTP 200
  expect_token R3_HAPPY_CODE 20000
  expect_token R3_HAPPY_LIST_LEN 1
  expect_token R3_HAPPY_TOTAL 1
  note "R3_OK=1"
  finish "R3-happy-path.txt"
  ;;

r4)
  API_DOC="docs/spec/api/api.md"
  IMPL="backend/handlers/user_rental.go"

  # 两条 5xx 文案都在契约文档里（逐字）。
  hit=0; grep -qF '统计乐器数量失败' "$API_DOC" && hit=1
  note "R4_DOC_COUNT_MSG=${hit}"
  expect_token R4_DOC_COUNT_MSG 1

  hit=0; grep -qF '查询乐器列表失败' "$API_DOC" && hit=1
  note "R4_DOC_FIND_MSG=${hit}"
  expect_token R4_DOC_FIND_MSG 1

  # §6.0 错误码表中 `| 500 | `50000` |` 的行数（恰好 2）。
  rows="$(awk '/^### 6\.0 /{f=1; next} /^### 6\.[1-9]/{f=0} f' "$API_DOC" \
          | grep -cE '^\|.*\| 500 \| `50000` \|')"
  note "R4_DOC_5XX_ROWS=${rows}"
  expect_token R4_DOC_5XX_ROWS 2

  # 文档 ↔ 实现平价闸（ASCII 违反 0；CJK 按设计 SKIP_CJK）。
  gate_out="$WORK/api-doc-gate.log"
  bash "$REPO/scripts/check-api-doc-messages.sh" --report > "$gate_out" 2>&1
  gate_rc=$?
  violations="$(sed -n 's/^VIOLATION=\([0-9][0-9]*\)$/\1/p' "$gate_out" | tail -1)"
  note "R4_DOC_GATE_EXIT=${gate_rc}"
  [ "$gate_rc" = "0" ] || [ "$gate_rc" = "1" ] || fail "check-api-doc-messages.sh 用法/输入失败 rc=$gate_rc"
  [ -n "$violations" ] || { fail "check-api-doc-messages.sh 未输出 VIOLATION=<n>"; violations=UNKNOWN; }
  note "R4_DOC_GATE_VIOLATION=${violations}"
  expect_token R4_DOC_GATE_VIOLATION 0

  # 实现侧 5xx 的 message 必须是字面量，禁止拼 err.Error() / Sprintf（#2560）。
  # 只看 ListInstruments 函数体（本仓该文件有多个 5xx 端点）。
  fn_body="$(awk '/^func \(h \*UserRentalHandler\) ListInstruments\(/{f=1} f{print} f && /^}/{exit}' "$IMPL")"
  [ -n "$fn_body" ] || fail "无法从 $IMPL 提取 ListInstruments 函数体"
  impl_lines="$(printf '%s\n' "$fn_body" | grep 'StatusInternalServerError' || true)"
  impl_count="$(printf '%s\n' "$impl_lines" | grep -c '"message":' || true)"
  note "R4_IMPL_5XX_RESPONSES=${impl_count}"
  [ "$impl_count" = "2" ] || fail "user_rental.go 中 5xx 响应数=${impl_count}（want 2）"
  concat="$(printf '%s\n' "$impl_lines" | grep '"message":' | grep -cE 'err\.Error\(\)|Sprintf' || true)"
  note "R4_IMPL_ERR_CONCAT=${concat:-0}"
  expect_token R4_IMPL_ERR_CONCAT 0

  note "R4_OK=1"
  finish "R4-docs-api.txt"
  ;;
esac
