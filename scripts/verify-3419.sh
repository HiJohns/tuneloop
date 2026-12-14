#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3419.sh — evidence runner for #3419
#   docs/spec/api/api.md §8.12 的等价性声明改为可判定的「整元粒度一致」
#   （禁止以 `gift_points_max × 100 == max_gift_amount` 作验收断言），
#   示例改成按兜底 pay_ratio=0.3 可复现的 26 元；并用非整百基数的契约用例
#   把「严格相等必须判红」固化为机器断言。
#
# 用法：bash scripts/verify-3419.sh <r1..r3|selfcheck>
#   r1  docs/evidence/3419/R1-docs-granularity.txt   文档整元粒度口径 + 示例可复现（含两条负例）
#   r2  docs/evidence/3419/R2-whole-yuan-test.txt    非整百基数契约用例（子例 A）+ 余额夹取（子例 B）
#   r3  docs/evidence/3419/R3-build-regression.txt   go build ./... + 本单用例 + #3397 三用例回归
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3419（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 只跑 `-run` 定向用例 + `go build ./...`（P20：禁止本地全量套件）。
#   * 合同对账是全套（r1..r3 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|selfcheck) ;;
  *)
    sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3419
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3419}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3419}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3419}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
# #3434: fix commit is an immutable pin；禁止由历史反推。
FIX_COMMIT_PIN="2e3886009d1f99bd0cfd24aa84706abde5807fd4"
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
  API_DOC="docs/spec/api/api.md"

  # 示例可复现：按兜底 pay_ratio=0.3，8800 × 0.3 = 2640 分 → 26 元。
  hit=0
  if grep -qF '"gift_points_max": 26' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_EXAMPLE_YUAN_26 "$hit"

  # 整元粒度不等式 + 修订标记。
  hit=0
  if grep -qF '两端口径关系（#3419 修订 #3397）' "$API_DOC" && \
     grep -qF 'gift_points_max × 100 <= max_gift_amount < gift_points_max × 100 + 100' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_GRANULARITY "$hit"

  # 明确禁止严格相等断言。
  hit=0
  if grep -qF '作验收断言' "$API_DOC" && \
     grep -qF 'gift_points_max × 100 == max_gift_amount' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_FORBID_EQUALITY_ASSERT "$hit"

  # 余额夹取位置只在报价侧。
  hit=0
  if grep -qF '余额夹取位置不同' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_BALANCE_CLAMP "$hit"

  # 支付侧基数差异的唯一来源（订单实际收取的物流费）。
  hit=0
  if grep -qF '基数差异的唯一来源' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_BASE_DIFF "$hit"

  # 负例：旧口径「换算后逐值相等」已消失。
  hit=0
  if ! grep -qF '因此两处在「100 分 = 1 元」换算后逐值相等' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_OLD_CLAIM_REMOVED "$hit"

  # 负例：旧示例 44 已消失（44 只在 pay_ratio=0.5 下成立）。
  hit=0
  if ! grep -qF '"gift_points_max": 44' "$API_DOC"; then hit=1; fi
  doc_token Q1_DOC_OLD_EXAMPLE_REMOVED "$hit"

  # 聚合标记（非独立断言）：置位表示本行断言全部执行完毕，合同计数含它。
  note "Q1_OK=1"
  expect_token Q1_OK 1
  finish "R1-docs-granularity.txt"
  ;;

r2)
  RAW="$WORK/r2.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run '^TestGiftCapWholeYuanGranularity3419$' ) > "$RAW" 2>&1
  test_rc=$?
  sed -n "s/.*USER3419_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$RAW" | sort -u >> "$LOG"
  note "Q2_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "契约用例 TestGiftCapWholeYuanGranularity3419 未通过（见 Q2_TEST_EXIT）"; tail -40 "$RAW" >> "$LOG"; }
  expect_token Q2_TEST_EXIT 0

  # 子例 A：非整百基数（8800 分 × 0.3 = 2640 分）→ 报价 26 元（2600 分）。
  expect_token Q2_TOTAL_RENT_CENTS 6800
  expect_token Q2_DEPOSIT_CENTS 2000
  expect_token Q2_SHIPPING_FEE_CENTS 5000
  expect_token Q2_CASH_TO_PAY_CENTS 8800
  expect_token Q2_PAY_AMOUNT_CENTS 8800
  expect_token Q2_QUOTE_CAP_YUAN 26
  expect_token Q2_PAY_MAX_GIFT_CENTS 2640
  expect_token Q2_QUOTE_TIMES100_CENTS 2600
  expect_token Q2_STRICT_EQUAL 0
  expect_token Q2_GRANULAR_EQUAL 1
  expect_token Q2_DIFF_CENTS 40

  # 子例 B：余额夹取只在报价侧（余额 1000 分 → 报价 10 元；支付侧仍 2640 分）。
  expect_token Q2_BALANCE_CENTS 1000
  expect_token Q2_BALANCE_QUOTE_YUAN 10
  expect_token Q2_BALANCE_PAY_CENTS 2640
  expect_token Q2_PAY_IGNORES_BALANCE 1
  # 负例：余额夹取时 §8.12 的整元粒度不等式必须不成立（10 × 100 = 1000 ≰ 2640）。
  expect_token Q2_BALANCE_BOUND_HOLDS 0

  # 聚合标记（非独立断言）：置位表示本行断言全部执行完毕，合同计数含它。
  note "Q2_OK=1"
  expect_token Q2_OK 1
  finish "R2-whole-yuan-test.txt"
  ;;

r3)
  BUILD_OUT="$WORK/build.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$BUILD_OUT" 2>&1
  build_rc=$?
  note "Q3_BUILD_EXIT=$build_rc"
  [ "$build_rc" = "0" ] || { fail "go build ./... 失败"; tail -30 "$BUILD_OUT" >> "$LOG"; }
  expect_token Q3_BUILD_EXIT 0

  NEW_OUT="$WORK/new.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run '^TestGiftCapWholeYuanGranularity3419$' ) > "$NEW_OUT" 2>&1
  new_rc=$?
  note "Q3_NEW_TEST_EXIT=$new_rc"
  [ "$new_rc" = "0" ] || { fail "本单契约用例未通过"; tail -40 "$NEW_OUT" >> "$LOG"; }
  expect_token Q3_NEW_TEST_EXIT 0

  REG_OUT="$WORK/regression.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run '^TestGiftCap(QuoteMatchesPayment|RatioResolution|ZeroRatio)3397$' ) > "$REG_OUT" 2>&1
  reg_rc=$?
  note "Q3_REGRESSION_3397_EXIT=$reg_rc"
  [ "$reg_rc" = "0" ] || { fail "#3397 三用例回归未通过（断言被误翻转）"; tail -40 "$REG_OUT" >> "$LOG"; }
  expect_token Q3_REGRESSION_3397_EXIT 0

  note "Q3_OK=1"
  expect_token Q3_OK 1
  finish "R3-build-regression.txt"
  ;;
esac
