#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3204.sh — evidence runner for #3204
#   PC 顾客端乐器浏览：GET /api/user/instruments 接受 level_id（保留 level 兼容）
#   并实现 search（sn/品牌/型号）；PC 详情「确认租赁」改为按后端档位报价，
#   合计 = 租金 + 押金，失败阻塞提交（不回落本地公式）。
#
# 用法：bash scripts/verify-3204.sh <r1..r9|selfcheck>
#   r1  docs/evidence/3204/R1-level-filter.txt        level_id / level 兼容 / 非法值 fail-closed
#   r2  docs/evidence/3204/R2-search.txt              sn / 品牌 / 型号 / 空白 / 跨租户负例
#   r3  docs/evidence/3204/R3-pricing-invariance.txt  筛选不改变读价（相对不变量）
#   r4  docs/evidence/3204/R4-quote-tiers.txt         /api/rental/calculate 档位分段
#   r5  docs/evidence/3204/R5-quote-matches-charge.txt 报价合计 == 下单 amount + 天数对齐
#   r6  docs/evidence/3204/R7-docs-api.txt            PC 报价接线（静态）+ 两条注入负例
#   r7  docs/evidence/3204/R7-docs-api.txt            api.md §6.0 参数/检索/错误码/交叉引用
#   r8  docs/evidence/3204/R8-docs-ui.txt             ui.md §3.32 报价口径
#   r9  docs/evidence/3204/R9-lint-build.txt          eslint（改动文件）+ vite build
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3204（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 回显全量套件被禁止（P20）：r1..r5 只跑 `-run` 定向用例。
#   * 合同对账是全套（r1..r9 产物齐备）后才全绿：首次 pass 生成全部产物，
#     再跑一次让每个产物都带 `RESULT: PASS`（runner 幂等）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="3872073505386d3225e39a729df875b36152766a"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|selfcheck) ;;
  *)
    sed -n '3,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3204
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"
NODE_BIN_DIR="${NODE_BIN_DIR:-$HOME/.nvm/versions/node/v22.22.3/bin}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3204}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3204}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3204}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
[ -d "$NODE_BIN_DIR" ] && export PATH="$NODE_BIN_DIR:$PATH"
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
  local mode=$1 test_name=$2 prefix=$3
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "^${test_name}$" ) > "$raw" 2>&1
  local test_rc=$?
  sed -n "s/.*USER3204_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p" "$raw" | sort -u >> "$LOG"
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

doc_token() { # TOKEN CONDITION-RESULT(0|1)
  local key=$1 hit=$2
  note "${key}=${hit}"
  expect_token "$key" 1
}

case "$MODE" in

r1)
  run_case r1 TestUserInstrumentsLevelFilter3204 L1
  expect_token L1_UNFILTERED_TOTAL 3
  expect_token L1_LEVEL_ID_TOTAL 2
  expect_token L1_LEVEL_COMPAT_TOTAL 2
  expect_token L1_LEVEL_COMPAT_SAME_SET 1
  expect_token L1_BAD_LEVEL_HTTP 400
  expect_token L1_BAD_LEVEL_CODE 40002
  expect_token L1_INVALID_LEVEL_SILENT_FILTER 0
  expect_token L1_OK 1
  finish "R1-level-filter.txt"
  ;;

r2)
  run_case r2 TestUserInstrumentsSearch3204 L2
  expect_token L2_SN_TOTAL 1
  expect_token L2_BRAND_TOTAL 1
  expect_token L2_MODEL_TOTAL 1
  expect_token L2_NOMATCH_TOTAL 0
  expect_token L2_BLANK_TOTAL 6
  expect_token L2_CROSS_TENANT_HITS 0
  expect_token L2_COMBINED_TOTAL 1
  expect_token L2_OK 1
  finish "R2-search.txt"
  ;;

r3)
  run_case r3 TestUserInstrumentsPricingInvariant3204 L3
  expect_token L3_FIELDS_COMPARED 3
  expect_token L3_PRICE_DIFFS 0
  expect_token L3_ORDER_WRITES 0
  expect_token L3_OK 1
  finish "R3-pricing-invariance.txt"
  ;;

r4)
  run_case r4 TestRentalCalculateTiers3204 L4
  expect_token L4_TIER_ROWS 2
  expect_token L4_RENT_DAYS 30
  expect_token L4_TOTAL_RENT 255000
  expect_token L4_TIER1_SUBTOTAL 150000
  expect_token L4_TIER2_SUBTOTAL 105000
  expect_token L4_DEPOSIT 100000
  expect_token L4_SUM_MATCH 1
  expect_token L4_CASH_INVARIANT 1
  expect_token L4_OK 1
  finish "R4-quote-tiers.txt"
  ;;

r5)
  run_case r5 TestRentalQuoteMatchesCharge3204 L5
  expect_token L5_QUOTE_RENT_YUAN 2550
  expect_token L5_QUOTE_DEPOSIT_YUAN 1000
  expect_token L5_ORDER_AMOUNT 3550
  expect_token L5_CHARGE_EQUALS_QUOTE 1
  expect_token L5_ORDER_DAYS 30
  expect_token L5_ORDER_END_DATE_MATCH 1
  expect_token L5_OK 1
  finish "R5-quote-matches-charge.txt"
  ;;

r6)
  local_raw="$WORK/r6.log"
  ( cd "$REPO/frontend-pc" && heavy node --test tests/instrumentQuote-3204.test.mjs ) > "$local_raw" 2>&1
  test_rc=$?
  sed -n 's/^# \(L6_[A-Z0-9_]*=[0-9]*\)$/\1/p' "$local_raw" | sort -u >> "$LOG"
  note "L6_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "PC 接线守卫未通过"; tail -40 "$local_raw" >> "$LOG"; }
  expect_token L6_TEST_EXIT 0
  expect_token L6_QUOTE_CALL_SITES 1
  expect_token L6_OLD_FORMULA_HITS 0
  expect_token L6_SENDS_RENT_DAYS 1
  expect_token L6_RENDERS_TIER_ROWS 1
  expect_token L6_RENDERS_TOTAL 1
  expect_token L6_DISABLES_ON_ERROR 1
  expect_token L6_NEG_OLD_FORMULA_RED 1
  expect_token L6_NEG_NO_RENT_DAYS_RED 1
  expect_token L6_OK 1
  finish "R6-pc-wiring.txt"
  ;;

r7)
  API_DOC="docs/spec/api/api.md"
  hit=0; grep -qF 'level_id' "$API_DOC" && grep -qF 'GET /api/user/instruments' "$API_DOC" && hit=1
  doc_token L7_DOC_LEVEL_ID "$hit"

  hit=0; grep -qF '历史参数（兼容保留）' "$API_DOC" && hit=1
  doc_token L7_DOC_LEVEL_COMPAT "$hit"

  hit=0; grep -qF 'instrument_properties' "$API_DOC" && grep -qF '品牌' "$API_DOC" && grep -qF '型号' "$API_DOC" && hit=1
  doc_token L7_DOC_SEARCH_FIELDS "$hit"

  hit=0; grep -qF '40002' "$API_DOC" && grep -qF '级别筛选参数不合法' "$API_DOC" && hit=1
  doc_token L7_DOC_BAD_LEVEL_CODE "$hit"

  hit=0; grep -qF 'rent_days' "$API_DOC" && grep -qF 'end_date = start_date + (rent_days − 1)' "$API_DOC" && hit=1
  doc_token L7_DOC_RENT_DAYS_REF "$hit"

  hit=0; grep -qF '§8.12' "$API_DOC" && grep -qF '金额唯一来源' "$API_DOC" && hit=1
  doc_token L7_DOC_QUOTE_SOURCE "$hit"

  note "L7_DOC_EXIT=0"
  expect_token L7_DOC_EXIT 0
  note "L7_OK=1"
  expect_token L7_OK 1
  finish "R7-docs-api.txt"
  ;;

r8)
  UI_DOC="docs/spec/ui/ui.md"
  hit=0; grep -qF 'POST /api/rental/calculate' "$UI_DOC" && hit=1
  doc_token L8_UI_QUOTE_FROM_API "$hit"

  # 负例：规格必须明确禁止页面自造「日租 × 天数」公式。
  hit=0
  if grep -qF '禁止' "$UI_DOC" && grep -qF '日租 × 天数' "$UI_DOC"; then hit=1; fi
  doc_token L8_UI_NO_LOCAL_FORMULA "$hit"

  hit=0; grep -qF '合计 = total_rent + deposit' "$UI_DOC" && hit=1
  doc_token L8_UI_TOTAL_RENT_PLUS_DEPOSIT "$hit"

  hit=0
  if grep -qF '价格计算失败，请重试' "$UI_DOC" && grep -qF '不得' "$UI_DOC" && grep -qF '回落' "$UI_DOC"; then hit=1; fi
  doc_token L8_UI_ERROR_NO_FALLBACK "$hit"

  note "L8_DOC_EXIT=0"
  expect_token L8_DOC_EXIT 0
  note "L8_OK=1"
  expect_token L8_OK 1
  finish "R8-docs-ui.txt"
  ;;

r9)
  ESLINT_OUT="$WORK/eslint.log"
  ( cd "$REPO/frontend-pc" && heavy ./node_modules/.bin/eslint src/pages/InstrumentDetailUser.jsx ) > "$ESLINT_OUT" 2>&1
  eslint_rc=$?
  eslint_errors=$(grep -cE '^\s+[0-9]+:[0-9]+\s+error' "$ESLINT_OUT" || true)
  [ -n "$eslint_errors" ] || eslint_errors=0
  note "L9_ESLINT_ERRORS=$eslint_errors"
  [ "$eslint_rc" = "0" ] || { fail "eslint 非 0（rc=$eslint_rc）"; tail -30 "$ESLINT_OUT" >> "$LOG"; }
  expect_token L9_ESLINT_ERRORS 0

  BUILD_OUT="$WORK/build.log"
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$BUILD_OUT" 2>&1
  build_rc=$?
  note "L9_BUILD_EXIT=$build_rc"
  [ "$build_rc" = "0" ] || { fail "vite build 失败"; tail -30 "$BUILD_OUT" >> "$LOG"; }
  index_ok=0
  [ -f "$REPO/frontend-pc/dist/index.html" ] && index_ok=1
  note "L9_BUILD_INDEX=$index_ok"
  expect_token L9_BUILD_EXIT 0
  expect_token L9_BUILD_INDEX 1
  note "L9_OK=1"
  expect_token L9_OK 1
  finish "R9-lint-build.txt"
  ;;
esac
