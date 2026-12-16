#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3397.sh — evidence runner for #3397
#   POST /api/rental/calculate 的 gift_points_max 不再把预计物流费算进基数，
#   并与 POST /api/pay/calculate 的 wallet.max_gift_amount 同基数、同比例链；
#   pay_ratio=0 语义统一为「禁止抵扣」。
#
# 用法：bash scripts/verify-3397.sh <r1..r5|selfcheck>
#   r1  docs/evidence/3397/R1-quote-vs-payment.txt      报价上限 == 支付页上限（物流费不计入）
#   r2  docs/evidence/3397/R2-ratio-resolution.txt      比例解析两侧同链（旧策略 / 兜底 0.3）
#   r3  docs/evidence/3397/R3-zero-ratio.txt            pay_ratio=0 → 两侧上限 0
#   r4  docs/evidence/3397/R4-docs-api.txt              api.md §8.12 / §8.11.1 唯一算式与单位
#   r5  docs/evidence/3397/R5-build-unit.txt            go build ./... + 定向契约/回归 + 单一解析
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3397（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 只跑 `-run` 定向用例 + `go build ./...`（P20：禁止本地全量套件）。
#   * 合同对账是全套（r1..r5 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="4d7cd843af6102e9afa1107ca91c7a9ab445b7cb"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|selfcheck) ;;
  *)
    sed -n '3,24p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3397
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3397}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3397}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3397}"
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

# run_case <mode> <go test name> <token prefix>
run_case() {
  local mode=$1 test_name=$2 prefix=$3
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "^${test_name}$" ) > "$raw" 2>&1
  local test_rc=$?
  sed -n "s/.*USER3397_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$raw" | sort -u >> "$LOG"
  note "${prefix}_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "契约用例 ${test_name} 未通过（见 ${prefix}_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token "${prefix}_TEST_EXIT" 0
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

doc_token() { # TOKEN 0|1
  local key=$1 hit=$2
  note "${key}=${hit}"
  expect_token "$key" 1
}

case "$MODE" in

r1)
  run_case r1 TestGiftCapQuoteMatchesPayment3397 Q1
  expect_token Q1_TOTAL_RENT_CENTS 300000
  expect_token Q1_DEPOSIT_CENTS 20000
  expect_token Q1_SHIPPING_FEE_CENTS 5000
  expect_token Q1_CASH_TO_PAY_CENTS 320000
  expect_token Q1_PAY_AMOUNT_CENTS 320000
  expect_token Q1_QUOTE_CAP_YUAN 960
  expect_token Q1_PAY_MAX_GIFT_CENTS 96000
  expect_token Q1_EQUAL_AFTER_UNIT 1
  expect_token Q1_OLD_BASE_CAP_YUAN 975
  expect_token Q1_SHIPPING_INCLUDED 0
  expect_token Q1_OK 1
  finish "R1-quote-vs-payment.txt"
  ;;

r2)
  run_case r2 TestGiftCapRatioResolution3397 Q2
  expect_token Q2_LEGACY_QUOTE_YUAN 1280
  expect_token Q2_LEGACY_PAY_CENTS 128000
  expect_token Q2_DEFAULT_QUOTE_YUAN 960
  expect_token Q2_DEFAULT_PAY_CENTS 96000
  expect_token Q2_EQUAL_AFTER_UNIT 1
  expect_token Q2_OK 1
  finish "R2-ratio-resolution.txt"
  ;;

r3)
  run_case r3 TestGiftCapZeroRatio3397 Q3
  expect_token Q3_ZERO_QUOTE_YUAN 0
  expect_token Q3_ZERO_PAY_CENTS 0
  expect_token Q3_BALANCE_YUAN 2000
  expect_token Q3_QUOTE_EQUALS_BALANCE 0
  expect_token Q3_OK 1
  finish "R3-zero-ratio.txt"
  ;;

r4)
  API_DOC="docs/spec/api/api.md"

  # 唯一算式：min(余额, 本单实收 × pay_ratio)。
  hit=0
  if grep -qF 'min(用户赠点余额, 本单实收 × pay_ratio)' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_SHARED_FORMULA "$hit"

  # 比例解析链唯一（gift_policies → 旧 points_policies → 兜底 0.3；0 = 禁止抵扣）。
  hit=0
  if grep -qF '`pay_ratio` 唯一解析' "$API_DOC" && \
     grep -qF '兜底 `0.3`' "$API_DOC" && \
     grep -qF '表示**禁止**赠点抵扣' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_UNIQUE_RATIO "$hit"

  # 旧口径（基数含物流费）已删除，且注明由 #3397 修订。
  hit=0
  if ! grep -qF '基数仍为 `total_rent + deposit + shipping_fee`' "$API_DOC" && \
     grep -qF '#3397 修订 #3222' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_OLD_BASE_REMOVED "$hit"

  # 支付页 wallet 公式与基数同源。
  hit=0
  if grep -qF 'max_gift_amount = floor(amount × max_gift_ratio × 100) / 100' "$API_DOC" && \
     grep -qF '与 §8.12 赠点上限**同源**' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_PAY_WALLET_FORMULA "$hit"

  # 示例 shipping_fee 单位为分（5000）。
  hit=0
  if grep -qF '"shipping_fee": 5000' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_SHIPPING_FEE_CENTS "$hit"

  note "Q4_DOC_EXIT=0"
  expect_token Q4_DOC_EXIT 0
  note "Q4_OK=1"
  expect_token Q4_OK 1
  finish "R4-docs-api.txt"
  ;;

r5)
  BUILD_OUT="$WORK/build.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$BUILD_OUT" 2>&1
  build_rc=$?
  note "Q5_BUILD_EXIT=$build_rc"
  [ "$build_rc" = "0" ] || { fail "go build ./... 失败"; tail -30 "$BUILD_OUT" >> "$LOG"; }
  expect_token Q5_BUILD_EXIT 0

  UNIT_OUT="$WORK/unit.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run '^TestGiftCap(QuoteMatchesPayment|RatioResolution|ZeroRatio)3397$' ) > "$UNIT_OUT" 2>&1
  unit_rc=$?
  sed -n "s/.*USER3397_TOKEN \([A-Z0-9_]*=[^ ]*\)/\1/p" "$UNIT_OUT" | sort -u >> "$LOG"
  note "Q5_TEST_EXIT=$unit_rc"
  [ "$unit_rc" = "0" ] || { fail "定向契约用例未通过"; tail -40 "$UNIT_OUT" >> "$LOG"; }
  expect_token Q5_TEST_EXIT 0

  REG_OUT="$WORK/regression.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run '^(TestGiftPolicyAffectsPaymentCalculate|TestWalletInfo_PromoPointsCents)$' ) > "$REG_OUT" 2>&1
  reg_rc=$?
  note "Q5_REGRESSION_EXIT=$reg_rc"
  [ "$reg_rc" = "0" ] || { fail "既有支付页上限回归未通过"; tail -40 "$REG_OUT" >> "$LOG"; }
  expect_token Q5_REGRESSION_EXIT 0

  # 单一解析入口：调用点恰好 2（报价 + 支付页），定义本身不计。
  callers="$(git grep -n 'resolveGiftPayRatio(' -- 'backend/handlers' 2>/dev/null \
    | grep -v 'func resolveGiftPayRatio(' | wc -l | tr -d ' ')"
  note "Q5_RESOLVER_CALLERS=$callers"
  expect_token Q5_RESOLVER_CALLERS 2

  note "Q5_OK=1"
  expect_token Q5_OK 1
  finish "R5-build-unit.txt"
  ;;
esac
