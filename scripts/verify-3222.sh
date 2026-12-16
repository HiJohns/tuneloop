#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3222.sh — evidence runner for #3222
#   POST /api/rental/calculate：tiers[].discount_percent 真实化（不再恒 0）、
#   cash_to_pay = 本单实收（total_rent + deposit，物流费不进应付）；
#   GET /api/user/instruments：category_id / site_id 非法 UUID fail-closed。
#
# 用法：bash scripts/verify-3222.sh <r1..r5|selfcheck>
#   r1  docs/evidence/3222/R1-quote-discount.txt           档位折扣百分比真值 + 不双重折扣
#   r2  docs/evidence/3222/R2-cash-to-pay.txt              报价应付 == 下单 amount；物流费不计入
#   r3  docs/evidence/3222/R3-list-param-validation.txt    合法过滤生效 / 非法 UUID 400+40002
#   r4  docs/evidence/3222/R4-docs-api.txt                 api.md §6.0/§8.12 字段·错误码·不变量
#   r5  docs/evidence/3222/R5-build-unit.txt               go build ./... + 档位折扣透传单测
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3222（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 只跑 `-run` 定向用例 + `go build ./...`（P20：禁止本地全量套件）。
#   * 合同对账是全套（r1..r5 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c88cecddcad483aa93b8dd8f91a9bd919c628492"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|selfcheck) ;;
  *)
    sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3222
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3222}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3222}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3222}"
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
  sed -n "s/.*USER3222_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$raw" | sort -u >> "$LOG"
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
  run_case r1 TestRentalQuoteDiscountPercent3222 Q1
  expect_token Q1_TIER_ROWS 2
  expect_token Q1_T1_DISCOUNT_PERCENT 0
  expect_token Q1_T1_EFFECTIVE_RATE 100
  expect_token Q1_T1_SUBTOTAL 150000
  expect_token Q1_T2_DISCOUNT_PERCENT 30
  expect_token Q1_T2_EFFECTIVE_RATE 70
  expect_token Q1_T2_SUBTOTAL 105000
  expect_token Q1_TOTAL_RENT 255000
  expect_token Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE 0
  expect_token Q1_OK 1
  finish "R1-quote-discount.txt"
  ;;

r2)
  run_case r2 TestRentalQuoteCashToPay3222 Q2
  expect_token Q2_TOTAL_RENT 255000
  expect_token Q2_DEPOSIT 100000
  expect_token Q2_SHIPPING_FEE 5000
  expect_token Q2_CASH_TO_PAY 355000
  expect_token Q2_ORDER_AMOUNT_YUAN 3550
  expect_token Q2_CASH_EQUALS_CHARGE 1
  expect_token Q2_CASH_INCLUDES_SHIPPING 0
  expect_token Q2_OK 1
  finish "R2-cash-to-pay.txt"
  ;;

r3)
  run_case r3 TestUserInstrumentsParamValidation3222 Q3
  expect_token Q3_VALID_CATEGORY_TOTAL 2
  expect_token Q3_VALID_SITE_TOTAL 2
  expect_token Q3_BAD_CATEGORY_HTTP 400
  expect_token Q3_BAD_CATEGORY_CODE 40002
  expect_token Q3_BAD_SITE_HTTP 400
  expect_token Q3_BAD_SITE_CODE 40002
  expect_token Q3_BAD_PARAM_SILENT_EMPTY 0
  expect_token Q3_OK 1
  finish "R3-list-param-validation.txt"
  ;;

r4)
  API_DOC="docs/spec/api/api.md"

  # 新不变量在场，旧不变量（含 + shipping_fee）已消失。
  hit=0
  if grep -qF 'cash_to_pay == total_rent + deposit' "$API_DOC" && \
     ! grep -qF 'cash_to_pay == total_rent + deposit + shipping_fee' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_CASH_INVARIANT "$hit"

  # 物流费只披露、不计入应付。
  hit=0
  if grep -qF '不计入 `cash_to_pay`' "$API_DOC" && grep -qF '预计' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_SHIPPING_NOT_INCLUDED "$hit"

  # tiers[].discount_percent 语义（实际生效折扣，不再恒 0）。
  hit=0
  if grep -qF '实际生效折扣百分比' "$API_DOC" && grep -qF '不再恒为 0' "$API_DOC"; then hit=1; fi
  doc_token Q4_DOC_DISCOUNT_PERCENT_SEMANTICS "$hit"

  hit=0; grep -qF '分类筛选参数不合法' "$API_DOC" && hit=1
  doc_token Q4_DOC_CATEGORY_PARAM_ERROR "$hit"

  hit=0; grep -qF '网点筛选参数不合法' "$API_DOC" && hit=1
  doc_token Q4_DOC_SITE_PARAM_ERROR "$hit"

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
  ( cd "$REPO/backend" && heavy go test ./services -count=1 -v -run '^TestCalculatePricingCarriesTierDiscount3222$' ) > "$UNIT_OUT" 2>&1
  unit_rc=$?
  sed -n "s/.*USER3222_TOKEN \([A-Z0-9_]*=[^ ]*\)/\1/p" "$UNIT_OUT" | sort -u >> "$LOG"
  note "Q5_UNIT_EXIT=$unit_rc"
  [ "$unit_rc" = "0" ] || { fail "档位折扣透传单测未通过"; tail -40 "$UNIT_OUT" >> "$LOG"; }
  expect_token Q5_UNIT_EXIT 0

  expect_token Q5_TIER_DISCOUNT_CARRIED 3
  expect_token Q5_TIER_MISSING_DISCOUNT 0
  expect_token Q5_OK 1
  finish "R5-build-unit.txt"
  ;;
esac
