#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3181.sh — evidence runner for #3181
#   乐器定价的派生值（tiers / base_daily_rate / daily_rent 回显）在读时按
#   `base_daily_rate` 列 + 当前商户配置统一计算，列表与详情同源；排序价同源。
#
# 用法：bash scripts/verify-3181.sh <r1..r11|selfcheck>
#   r1  docs/evidence/3181/R1-list-computed.txt
#       列表读时计算（预生产 CB-117 / CB-71 形态）：
#       BASE_TIERS_MIN_YUAN / BASE_TIERS_FULL / CB71_TIERS_FULL / SNAPSHOT_TIER_LEAK
#   r2  docs/evidence/3181/R2-detail-same-source.txt
#       DETAIL_LIST_PRICING_EQUAL / DETAIL_DEPOSIT_YUAN / LIST_DEPOSIT_YUAN
#   r3  docs/evidence/3181/R3-no-snapshot-tiers.txt
#       NO_TIER_SNAPSHOT_COMPUTED / NO_TIER_SNAPSHOT_MIN /
#       EMPTY_TIERS_FALLBACK_BASE / EMPTY_TIERS_MIN
#   r4  docs/evidence/3181/R4-config-hot.txt
#       CONFIG_HOT_BEFORE / CONFIG_HOT_EFFECT / INSTRUMENT_ROW_TOUCHED
#   r5  docs/evidence/3181/R5-manual-authority.txt
#       MANUAL_DEPOSIT / MANUAL_OVERDUE / MANUAL_SHIPPING / PV2_MATCH
#   r6  docs/evidence/3181/R6-order-frozen.txt
#       ORDER_SNAPSHOT_UNCHANGED / ORDERS_WRITTEN_BY_READ_PATH
#   r7  docs/evidence/3181/R7-negative-no-snapshot.txt
#       SNAPSHOT_TIER_LEAK / FABRICATED_PRICE / NO_BASE_PRICING_EMPTY
#   r8  docs/evidence/3181/R8-sort-same-source.txt
#       PRICE_MATCH / SNAPSHOT_SORT_LEAK / CLASS_SPLIT / STABLE_ORDER /
#       ASC_MATCH / DESC_MATCH / FIXTURE_TENANTS
#   r9  docs/evidence/3181/R9-docs.txt
#       DOC_READ_TIME / DOC_CANONICAL_KEYS / DOC_SORT_FORMULA / DOC_FRONTPAGE_HOT /
#       DOC_UI_SAME_SOURCE / DOC_UI_HINT / DOC_STALE_CLAIM
#   r10 docs/evidence/3181/R10-pc-hint.txt
#       PC_HINT / PC_HOT_EFFECT / PC_ORDER_FROZEN / PC_BUILD_EXIT / PC_ESLINT_EXIT
#   r11 docs/evidence/3181/R11-regression.txt
#       REG_SUITE_EXIT / BUILD_EXIT / COMPILE_SMOKE_EXIT / ESLINT_EXIT / JS_ROUND_PARITY
#
# 约定（#3046）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3181），不碰开发库。
#   * 重命令经 scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 不回显裸全量套件（P20）：r11 只跑受影响用例族 + 编译冒烟。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="62d9d5cdc77c151f0bf647db7ff998b14613a2af"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|selfcheck) ;;
  *)
    sed -n '3,40p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3181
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3181}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3181}"
export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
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

pick_node() {
  local cand version
  local candidates=()
  [ -n "${NODE_BIN:-}" ] && candidates+=("$NODE_BIN")
  # nvm 安装目录里的 22/23/24 版本（不依赖固定补丁号）
  for cand in "$HOME"/.nvm/versions/node/v2[234].*/bin/node; do
    [ -x "$cand" ] && candidates+=("$cand")
  done
  candidates+=("$(command -v node 2>/dev/null || true)")
  for cand in "${candidates[@]}"; do
    [ -n "$cand" ] && [ -x "$cand" ] || continue
    version="$("$cand" -v 2>/dev/null || true)"
    case "$version" in
      v22.*|v23.*|v24.*) printf '%s\n' "$cand"; return 0 ;;
    esac
  done
  return 1
}

# pricing_case <mode> <go test name> <artifact> — 单条后端契约用例（-v 以取 token）
pricing_case() {
  local mode=$1 test_name=$2 artifact=$3
  local raw="$WORK/$mode.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v -run "^${test_name}$" ) > "$raw" 2>&1
  local test_rc=$?
  sed -n 's/.*PRICING3181_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p' "$raw" | sort -u >> "$LOG"
  note "TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || fail "契约用例 ${test_name} 未通过（见 TEST_EXIT）"
  expect_token TEST_EXIT 0
  finish "$artifact"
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
  pricing_case r1 TestPublicInstrumentsPricingR1_3181 "R1-list-computed.txt"
  ;;

r2)
  pricing_case r2 TestPublicInstrumentsPricingR2_3181 "R2-detail-same-source.txt"
  ;;

r3)
  pricing_case r3 TestPublicInstrumentsPricingR3_3181 "R3-no-snapshot-tiers.txt"
  ;;

r4)
  pricing_case r4 TestPublicInstrumentsPricingR4_3181 "R4-config-hot.txt"
  ;;

r5)
  pricing_case r5 TestPublicInstrumentsPricingR5_3181 "R5-manual-authority.txt"
  ;;

r6)
  pricing_case r6 TestPublicInstrumentsPricingR6_3181 "R6-order-frozen.txt"
  ;;

r7)
  pricing_case r7 TestPublicInstrumentsPricingR7_3181 "R7-negative-no-snapshot.txt"
  ;;

r8)
  RAW="$WORK/r8.log"
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v \
      -run '^TestPublicInstrumentsPriceSort3047$' ) > "$RAW" 2>&1
  TEST_RC=$?
  sed -n 's/.*SORT3181_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p' "$RAW" | sort -u >> "$LOG"
  note "TEST_EXIT=$TEST_RC"
  [ "$TEST_RC" = "0" ] || fail "排序契约用例未通过（见 TEST_EXIT）"

  expect_token PRICE_MATCH 1
  expect_token SNAPSHOT_SORT_LEAK 0
  expect_token CLASS_SPLIT 1
  expect_token CLASS_COUNT 3
  expect_token STABLE_ORDER 1
  expect_token ASC_MATCH 1
  expect_token DESC_MATCH 1
  expect_token FIXTURE_TENANTS 4
  expect_token TEST_EXIT 0

  # 负例：把「读时折扣」换成「快照 tiers 最小」的旧口径后 ASC_MATCH 必须转红，
  # 证明该行断言真的在把关（用 -overlay 注入缺陷版 public.go）。
  MUT_DIR="$WORK/mut"
  mkdir -p "$MUT_DIR"
  python3 - "$REPO/backend/handlers/public.go" "$MUT_DIR/public.go" <<'PY'
import sys
src_path, dst_path = sys.argv[1], sys.argv[2]
src = open(src_path, encoding='utf-8').read()
old = """		vars = append(vars, tenant, discounts[tenant])"""
new = """		vars = append(vars, tenant, 0)"""
if old not in src:
    sys.stderr.write("MUTATION_ANCHOR_MISSING\n")
    sys.exit(4)
open(dst_path, 'w', encoding='utf-8').write(src.replace(old, new, 1))
PY
  if [ "$?" != "0" ]; then
    fail "negative[ignore_discount]: 变异锚点缺失（脚本与实现漂移）"
    note "NEGATIVE_ignore_discount=anchor_missing"
  else
    printf '{"Replace":{"%s":"%s"}}\n' "$REPO/backend/handlers/public.go" "$MUT_DIR/public.go" > "$MUT_DIR/overlay.json"
    ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v \
        -run '^TestPublicInstrumentsPriceSort3047$' -overlay "$MUT_DIR/overlay.json" ) > "$WORK/red.log" 2>&1
    RED_RC=$?
    if [ "$RED_RC" != "0" ]; then
      note "NEGATIVE_ignore_discount=reproduced"
    else
      note "NEGATIVE_ignore_discount=not_reproduced"
      fail "negative[ignore_discount] 未复现（忽略租户折扣后 ASC_MATCH 仍为绿）"
    fi
  fi
  finish "R8-sort-same-source.txt"
  ;;

r9)
  API_DOC="docs/spec/api/api.md"
  FRONTPAGE="docs/topics/frontpage.md"
  UI_DOC="docs/spec/ui/ui.md"

  if grep -qF '读时计算' "$API_DOC"; then note "DOC_READ_TIME=1"; else note "DOC_READ_TIME=0"; fi
  if grep -qF 'canonical 键集' "$API_DOC" && grep -qF 'base_daily_rate' "$API_DOC" &&
     grep -qF 'overdue_daily_fee' "$API_DOC" && grep -qF 'shipping_fee' "$API_DOC"; then
    note "DOC_CANONICAL_KEYS=1"
  else
    note "DOC_CANONICAL_KEYS=0"
  fi
  if grep -qF '当前商户配置最大档折扣' "$API_DOC" && grep -qF 'ROUND(' "$API_DOC" &&
     grep -qF '生效 base' "$API_DOC"; then
    note "DOC_SORT_FORMULA=1"
  else
    note "DOC_SORT_FORMULA=0"
  fi
  if grep -qF '配置变更即时生效' "$FRONTPAGE" && grep -qF '不参与' "$FRONTPAGE"; then
    note "DOC_FRONTPAGE_HOT=1"
  else
    note "DOC_FRONTPAGE_HOT=0"
  fi
  if grep -qF '列表与详情同源' "$UI_DOC"; then note "DOC_UI_SAME_SOURCE=1"; else note "DOC_UI_SAME_SOURCE=0"; fi
  if grep -qF '定价策略页提示' "$UI_DOC" && grep -qF '已创建订单' "$UI_DOC"; then
    note "DOC_UI_HINT=1"
  else
    note "DOC_UI_HINT=0"
  fi
  if grep -qF '历史写入可能为分——勿用于金额计算' "$API_DOC"; then note "DOC_STALE_CLAIM=1"; else note "DOC_STALE_CLAIM=0"; fi

  expect_token DOC_READ_TIME 1
  expect_token DOC_CANONICAL_KEYS 1
  expect_token DOC_SORT_FORMULA 1
  expect_token DOC_FRONTPAGE_HOT 1
  expect_token DOC_UI_SAME_SOURCE 1
  expect_token DOC_UI_HINT 1
  expect_token DOC_STALE_CLAIM 0
  finish "R9-docs.txt"
  ;;

r10)
  PC_FILE="frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx"
  hot=0; frozen=0; hint=0
  grep -qF '立即影响' "$PC_FILE" && hot=1
  grep -qF '已创建订单' "$PC_FILE" && frozen=1
  if grep -qF '在售' "$PC_FILE" && [ "$hot" = "1" ] && [ "$frozen" = "1" ]; then hint=1; fi
  note "PC_HINT=$hint"
  note "PC_HOT_EFFECT=$hot"
  note "PC_ORDER_FROZEN=$frozen"

  # 负例：页面不得新增自写价格计算（读 daily_rate / 自己 round / 拼 tiers）。
  self_calc=0
  grep -qE 'Math\.round|Math\.min|daily_rate|tiers\s*\.\s*reduce' "$PC_FILE" && self_calc=1
  note "PC_SELF_CALC=$self_calc"
  [ "$self_calc" = "0" ] || fail "定价策略页出现自写价格计算（应由服务端读时计算）"

  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/pc-build.log" 2>&1
  PC_BUILD=$?
  note "PC_BUILD_EXIT=$PC_BUILD"
  [ "$PC_BUILD" = "0" ] || { fail "PC 构建失败"; tail -20 "$WORK/pc-build.log" >> "$LOG"; }

  ( cd "$REPO/frontend-pc" && heavy npx eslint "src/pages/admin/pricing/MerchantPricingConfig.jsx" ) > "$WORK/pc-eslint.log" 2>&1
  PC_ESLINT=$?
  note "PC_ESLINT_EXIT=$PC_ESLINT"
  [ "$PC_ESLINT" = "0" ] || { fail "PC ESLint 失败"; tail -20 "$WORK/pc-eslint.log" >> "$LOG"; }

  expect_token PC_HINT 1
  expect_token PC_HOT_EFFECT 1
  expect_token PC_ORDER_FROZEN 1
  expect_token PC_BUILD_EXIT 0
  expect_token PC_ESLINT_EXIT 0
  finish "R10-pc-hint.txt"
  ;;

r11)
  REG_RE='^(TestPublicInstrumentsPriceSort3047|TestPublicInstrumentsPricingR[0-9]+_3181|TestPublicInstruments_QueryCountInvariant_2451|TestPublicInstruments_ResponseContract_2451|TestPublicInstruments_MissingSiteAndTenantDefaults_2451|TestPublicInstruments_DailyRateCentsContract|TestResolveDailyRateCents|TestExportFieldValues2579|TestExportUnknownFields2579|TestExportRoleFields2579)$'
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -run "$REG_RE" ) > "$WORK/reg.log" 2>&1
  REG_EXIT=$?
  note "REG_SUITE_EXIT=$REG_EXIT"
  [ "$REG_EXIT" = "0" ] || { fail "受影响用例族未通过"; tail -30 "$WORK/reg.log" >> "$LOG"; }

  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  BUILD_EXIT=$?
  note "BUILD_EXIT=$BUILD_EXIT"
  [ "$BUILD_EXIT" = "0" ] || { fail "go build ./... 失败"; tail -20 "$WORK/build.log" >> "$LOG"; }

  ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$WORK/smoke.log" 2>&1
  SMOKE_EXIT=$?
  note "COMPILE_SMOKE_EXIT=$SMOKE_EXIT"
  [ "$SMOKE_EXIT" = "0" ] || { fail "编译冒烟失败"; tail -20 "$WORK/smoke.log" >> "$LOG"; }

  ( cd "$REPO/frontend-mobile" && heavy npx eslint "src/utils/pricing.js" "src/utils/homeSort.js" ) > "$WORK/eslint.log" 2>&1
  ESLINT_EXIT=$?
  note "ESLINT_EXIT=$ESLINT_EXIT"
  [ "$ESLINT_EXIT" = "0" ] || { fail "frontend-mobile ESLint 失败"; tail -20 "$WORK/eslint.log" >> "$LOG"; }

  # JS 与 SQL 的十进制 half-up 同口径（#3056 用例族，node --test）。
  NODE="$(pick_node)" || { echo "ERROR: node >= 22 not found (set NODE_BIN)" >&2; exit 2; }
  TOKEN_FILE="$WORK/js-tokens.txt"
  : > "$TOKEN_FILE"
  VERIFY_TOKEN_FILE="$TOKEN_FILE" heavy "$NODE" --test "$REPO/frontend-mobile/src/utils/homeSort3056.test.mjs" > "$WORK/node.log" 2>&1
  NODE_EXIT=$?
  note "NODE_TEST_EXIT=$NODE_EXIT"
  JS_ROUND="$(grep -hoE '^(# )?JS_ROUND_HALF_UP=[0-9]+$' "$TOKEN_FILE" "$WORK/node.log" 2>/dev/null | tail -n 1 | sed 's/^# //' | cut -d= -f2)"
  if [ "$NODE_EXIT" != "0" ]; then
    note "JS_ROUND_PARITY=0"
  else
    note "JS_ROUND_PARITY=${JS_ROUND:-0}"
  fi

  expect_token REG_SUITE_EXIT 0
  expect_token BUILD_EXIT 0
  expect_token COMPILE_SMOKE_EXIT 0
  expect_token ESLINT_EXIT 0
  expect_token JS_ROUND_PARITY 1
  finish "R11-regression.txt"
  ;;
esac
