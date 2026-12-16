#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3202.sh — evidence runner for #3202
#   顾客端（PC）乐器列表 / 详情读价改为读时计算：`instruments.pricing` 快照不再
#   作为读源，`daily_rent` = 最低档展示价，周/月租按档位派生，`sort=price` 与展示价
#   同源（复用 #3181 的单一计算链）。
#
# 用法：bash scripts/verify-3202.sh <r1..r9|selfcheck>
#   r1  docs/evidence/3202/R1-list-computed.txt
#       LIST_CB117_DAILY / LIST_CB71_DAILY / LIST_TIER_MIN / LIST_TIER_MID /
#       LIST_TIER_MAX / LIST_SNAPSHOT_LEAK
#   r2  docs/evidence/3202/R2-same-source.txt
#       DETAIL_LIST_PRICING_EQUAL / USER_PUBLIC_PRICING_EQUAL /
#       USER_DAILY_EQ_PUBLIC_MIN / PUBLIC_MIN_TIER
#   r3  docs/evidence/3202/R3-sort-same-source.txt
#       SORT_POS_A / SORT_POS_B / SORT_POS_N / SNAPSHOT_SORT_LEAK / NO_PRICE_LAST
#   r4  docs/evidence/3202/R4-config-hot.txt
#       CONFIG_HOT_BEFORE / CONFIG_HOT_AFTER / INSTRUMENT_ROW_TOUCHED
#   r5  docs/evidence/3202/R5-manual-tier.txt
#       MANUAL_DEPOSIT / MANUAL_OVERDUE / MANUAL_SHIPPING / TIER_WEEKLY /
#       TIER_MONTHLY / RAW_RATIO_LEFTOVER
#   r6  docs/evidence/3202/R6-order-frozen.txt
#       ORDER_SNAPSHOT_UNCHANGED / ORDERS_WRITTEN
#   r7  docs/evidence/3202/R7-negative-no-snapshot.txt
#       NO_BASE_DAILY / NO_BASE_PRICING_EMPTY / SNAPSHOT_PRICE_LEAK
#   r8  docs/evidence/3202/R8-regression.txt
#       REG_SUITE_EXIT / BUILD_EXIT / COMPILE_SMOKE_EXIT
#   r9  docs/evidence/3202/R9-docs.txt
#       DOC_USER_READ_TIME / DOC_DAILY_IS_DISPLAY / DOC_TIER_WEEKLY /
#       DOC_SORT_FORMULA / DOC_STALE_CLAIM
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3202），不碰开发库。
#   * 重命令经 scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 不回显裸全量套件（P20）：r8 只跑受影响用例族 + 编译冒烟。
#   * 合同对账是全套（r1..r9 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ffd3ce49eab23e3cc554db51d43f1601bca5cd58"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|selfcheck) ;;
  *)
    sed -n '3,45p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3202
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

# #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3202}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3202}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3202}"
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

# run_case <mode> <go test name> — 单条后端契约用例（-v 以取 token）
run_case() {
  local mode=$1 test_name=$2
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "^${test_name}$" ) > "$raw" 2>&1
  local test_rc=$?
  sed -n 's/.*USER3202_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p' "$raw" | sort -u >> "$LOG"
  note "TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "契约用例 ${test_name} 未通过（见 TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token TEST_EXIT 0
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
  run_case r1 TestUserInstrumentsPricingR1_3202
  expect_token LIST_CB117_DAILY 1200
  expect_token LIST_CB71_DAILY 1200
  expect_token LIST_TIER_MIN 1200
  expect_token LIST_TIER_MID 1600
  expect_token LIST_TIER_MAX 2000
  expect_token LIST_SNAPSHOT_LEAK 0
  finish "R1-list-computed.txt"
  ;;

r2)
  run_case r2 TestUserInstrumentsPricingR2_3202
  expect_token DETAIL_LIST_PRICING_EQUAL 1
  expect_token USER_PUBLIC_PRICING_EQUAL 1
  expect_token USER_DAILY_EQ_PUBLIC_MIN 1
  expect_token PUBLIC_MIN_TIER 1200
  finish "R2-same-source.txt"
  ;;

r3)
  run_case r3 TestUserInstrumentsPricingR3_3202
  expect_token SORT_POS_A 0
  expect_token SORT_POS_B 1
  expect_token SORT_POS_N 2
  expect_token SNAPSHOT_SORT_LEAK 0
  expect_token NO_PRICE_LAST 1
  finish "R3-sort-same-source.txt"
  ;;

r4)
  run_case r4 TestUserInstrumentsPricingR4_3202
  expect_token CONFIG_HOT_BEFORE 1200
  expect_token CONFIG_HOT_AFTER 1400
  expect_token INSTRUMENT_ROW_TOUCHED 0
  finish "R4-config-hot.txt"
  ;;

r5)
  run_case r5 TestUserInstrumentsPricingR5_3202
  # 源码结构断言：硬编码 0.9 / 0.8 派生系数已删除（缺陷计数语义，0 = 无残留）。
  leftover="$(grep -cE '\* *0\.9|\* *0\.8' "$REPO/backend/handlers/user_rental.go" 2>/dev/null || true)"
  [ -n "$leftover" ] || leftover=0
  note "RAW_RATIO_LEFTOVER=${leftover}"
  [ "$leftover" = "0" ] || fail "user_rental.go 仍含硬编码 0.9/0.8 派生系数（RAW_RATIO_LEFTOVER=${leftover}）"
  expect_token MANUAL_DEPOSIT 0
  expect_token MANUAL_OVERDUE 33
  expect_token MANUAL_SHIPPING 9
  expect_token TIER_WEEKLY 14000
  expect_token TIER_MONTHLY 60000
  expect_token RAW_RATIO_LEFTOVER 0
  finish "R5-manual-tier.txt"
  ;;

r6)
  run_case r6 TestUserInstrumentsPricingR6_3202
  expect_token ORDER_SNAPSHOT_UNCHANGED 1
  expect_token ORDERS_WRITTEN 0
  finish "R6-order-frozen.txt"
  ;;

r7)
  run_case r7 TestUserInstrumentsPricingR7_3202
  expect_token NO_BASE_DAILY 0
  expect_token NO_BASE_PRICING_EMPTY 1
  expect_token SNAPSHOT_PRICE_LEAK 0
  finish "R7-negative-no-snapshot.txt"
  ;;

r8)
  REG_RE='^(TestListUserInstruments|TestGetUserInstrumentDetail|TestCreateRentalOrder|TestIntegration_Scenario1_RentalClosedLoop|TestUserInstrumentsPricingR[1-7]_3202|TestPublicInstrumentsPricingR[0-9]+_3181|TestPublicInstrumentsPriceSort3047)$'
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -run "$REG_RE" ) > "$WORK/reg.log" 2>&1
  REG_EXIT=$?
  note "REG_SUITE_EXIT=$REG_EXIT"
  [ "$REG_EXIT" = "0" ] || { fail "受影响用例族未通过"; tail -40 "$WORK/reg.log" >> "$LOG"; }

  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  BUILD_EXIT=$?
  note "BUILD_EXIT=$BUILD_EXIT"
  [ "$BUILD_EXIT" = "0" ] || { fail "go build ./... 失败"; tail -20 "$WORK/build.log" >> "$LOG"; }

  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$WORK/smoke.log" 2>&1
  SMOKE_EXIT=$?
  note "COMPILE_SMOKE_EXIT=$SMOKE_EXIT"
  [ "$SMOKE_EXIT" = "0" ] || { fail "编译冒烟失败"; tail -20 "$WORK/smoke.log" >> "$LOG"; }

  expect_token REG_SUITE_EXIT 0
  expect_token BUILD_EXIT 0
  expect_token COMPILE_SMOKE_EXIT 0
  finish "R8-regression.txt"
  ;;

r9)
  API_DOC="docs/spec/api/api.md"

  if grep -qF '读时计算' "$API_DOC"; then note "DOC_USER_READ_TIME=1"; else note "DOC_USER_READ_TIME=0"; fi
  if grep -qF '最低档展示价' "$API_DOC" && grep -qF 'GET /api/user/instruments' "$API_DOC"; then
    note "DOC_DAILY_IS_DISPLAY=1"
  else
    note "DOC_DAILY_IS_DISPLAY=0"
  fi
  if grep -qF '7 天档' "$API_DOC" && grep -qF '30 天档' "$API_DOC"; then
    note "DOC_TIER_WEEKLY=1"
  else
    note "DOC_TIER_WEEKLY=0"
  fi
  if grep -qF 'ROUND(生效 base' "$API_DOC" && grep -qF '最大档折扣' "$API_DOC"; then
    note "DOC_SORT_FORMULA=1"
  else
    note "DOC_SORT_FORMULA=0"
  fi
  # 负例：文档不得再宣称「pricing 即 instruments.pricing 快照」（快照当读源）。
  if grep -qF '即 instruments.pricing 快照' "$API_DOC"; then
    note "DOC_STALE_CLAIM=1"
  else
    note "DOC_STALE_CLAIM=0"
  fi

  expect_token DOC_USER_READ_TIME 1
  expect_token DOC_DAILY_IS_DISPLAY 1
  expect_token DOC_TIER_WEEKLY 1
  expect_token DOC_SORT_FORMULA 1
  expect_token DOC_STALE_CLAIM 0
  finish "R9-docs.txt"
  ;;
esac
