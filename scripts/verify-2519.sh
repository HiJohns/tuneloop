#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2519.sh — 证据生成器（#2519 批量操作能力缺口）
#
# 行定义（Accepted Plan #2519 Rev.5 / Decision Lock D1–D11）：
#   r1  批量状态 3 条成功            → docs/evidence/2519/R1-batch-status.txt
#   r2  跨租户阻断 + 无权限 403      → docs/evidence/2519/R2-cross-tenant.txt
#   r3  单条状态生产可用（去 Debug） → docs/evidence/2519/R3-status-route.txt
#   r4  批量状态部分失败上报         → docs/evidence/2519/R4-partial-fail.txt
#   r5  日租金 + 删除同名 override   → docs/evidence/2519/R5-daily-rate.txt
#   r6  逾期日租金落 pricing         → docs/evidence/2519/R6-overdue.txt
#   r7  押金列 + JSONB 双写（含 0）  → docs/evidence/2519/R7-deposit.txt
#   r8  三字段同时设置 + 缺失 id     → docs/evidence/2519/R8-multi-field.txt
#   r9  前端开关模型纯函数（node）   → docs/evidence/2519/R9-toggles.txt
#   r10 前端接线（无旧选择器）       → docs/evidence/2519/R10-frontend-wiring.txt
#   r11 API 文档同步                 → docs/evidence/2519/R11-docs.txt
#   r12 构建 + 定向测试              → docs/evidence/2519/R12-build.txt
#   r13 legacy overrides 拒绝        → docs/evidence/2519/R13-legacy-overrides.txt
#   r14 全量后端 gate（Rev.7 B5）     → docs/evidence/2519/R14-full-gate.txt
#   r15 UI 状态取值契约（Rev.7 B2）   → docs/evidence/2519/R15-ui-status-contract.txt
#   r16 详情页逾期日费（Rev.7 B1）    → docs/evidence/2519/R16-detail-overdue.txt
#   r17 非法 status 契约（Rev.7 B3）  → docs/evidence/2519/R17-invalid-status-contract.txt
#
# 用法：bash scripts/verify-2519.sh <r1..r17>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="bbcdcfb55165aa5f2729dd312ffaea2d4d10b166"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12|r13|r14|r15|r16|r17|gate) ;;
  *) echo "usage: $0 <r1..r17|gate>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2519
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"
export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

NAME=""; RC=0
LOG="$WORK/$MODE.log"; : > "$LOG"
ART="$OUT_DIR"

# run_go_row <file> <run-regex> : runs `go test -run` and returns exit code, log at $WORK/go.log
run_go_row() {
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$2" -count=1 -v -timeout 10m ) > "$1" 2>&1
}

# emit <artifact-name> [extra lines already in $LOG]
finish() {
  local name=$1
  local art="$ART/$name"
  { printf '%s\n%s\n' "$PROV" "# generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ) HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then echo "RESULT: FAIL ($MODE)" >&2; exit 1; fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

# run_build_rows：R12 与 gate 共用（go build ./... + 定向 handler 测试 + npm build + eslint）。
run_build_rows() {
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  BUILD=$?
  ( cd "$REPO/backend" && heavy go test ./handlers -run '2519|PricingOverdue' -count=1 -timeout 10m ) > "$WORK/gotest.log" 2>&1
  GTEST=$?
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/npm.log" 2>&1
  NPM=$?
  ( cd "$REPO/frontend-pc" && heavy npx eslint src/utils/batchPricing.js src/pages/InstrumentStock.jsx src/pages/admin/instrument/List.jsx src/pages/admin/instrument/Detail.jsx ) > "$WORK/eslint.log" 2>&1
  LINT=$?
  NO_UNDEF="$(grep -c 'no-undef' "$WORK/eslint.log" || true)"
  # Contract tokens (Accepted Plan R12): GO_TEST_OK / BUILD_OK / NPM_BUILD_OK / ESLINT_OK.
  OK_TEST=0; OK_BUILD=0; OK_NPM=0; OK_LINT=0
  [ "$GTEST" = "0" ] && OK_TEST=1
  [ "$BUILD" = "0" ] && OK_BUILD=1
  [ "$NPM" = "0" ] && OK_NPM=1
  [ "$LINT" = "0" ] && [ "$NO_UNDEF" = "0" ] && OK_LINT=1
  {
    echo "BUILD_EXIT=$BUILD"
    echo "GO_TEST_EXIT=$GTEST"
    echo "NPM_BUILD_EXIT=$NPM"
    echo "ESLINT_EXIT=$LINT"
    echo "ESLINT_NO_UNDEF=$NO_UNDEF"
    echo "BUILD_OK=$OK_BUILD"
    echo "GO_TEST_OK=$OK_TEST"
    echo "NPM_BUILD_OK=$OK_NPM"
    echo "ESLINT_OK=$OK_LINT"
    tail -3 "$WORK/gotest.log"
    tail -5 "$WORK/npm.log"
    tail -10 "$WORK/eslint.log"
  } >> "$LOG"
  [ "$BUILD" = "0" ] && [ "$GTEST" = "0" ] && [ "$NPM" = "0" ] && [ "$LINT" = "0" ] && [ "$NO_UNDEF" = "0" ] || RC=1
  require_tokens "$LOG" 'BUILD_OK=1' 'GO_TEST_OK=1' 'NPM_BUILD_OK=1' 'ESLINT_OK=1'
}

case "$MODE" in
r1)
  NAME="R1-batch-status.txt"
  run_go_row "$WORK/go.log" '^TestBatchUpdateInstrumentStatus_Success_2519$'
  T=$?
  grep -E 'R1 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'STATUS=20000' 'UPDATED=3' 'FAILED=0' 'DB_CHANGED=3'
  ;;
r2)
  NAME="R2-cross-tenant.txt"
  run_go_row "$WORK/go.log" '^TestBatchUpdateInstrumentStatus_CrossTenantAndPermission_2519$'
  T=$?
  grep -E 'R2 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'CROSS_TENANT_BLOCKED=1' 'NO_PERM_STATUS=403' 'DB_UNCHANGED=1'
  ;;
r3)
  NAME="R3-status-route.txt"
  # 静态面：路由行不得再挂 RequireDebugMode
  ROUTE_LINE="$(grep -n '"/instruments/:id/status"' "$REPO/backend/main.go" | head -1)"
  HAS_DEBUG=0
  echo "$ROUTE_LINE" | grep -q 'RequireDebugMode' && HAS_DEBUG=1
  # 运行时面：同形中间件链（不含 DebugMode）下单条状态可用
  run_go_row "$WORK/go.log" '^TestUpdateInstrumentStatusRoute_2519$'
  T=$?
  echo "MIDDLEWARE_HAS_DEBUG=$HAS_DEBUG" >> "$LOG"
  grep -E 'R3 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  echo "ROUTE=$ROUTE_LINE" >> "$LOG"
  [ "$HAS_DEBUG" = "0" ] || RC=1
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'MIDDLEWARE_HAS_DEBUG=0' 'STATUS=20000'
  ;;
r4)
  NAME="R4-partial-fail.txt"
  run_go_row "$WORK/go.log" '^TestBatchUpdateInstrumentStatus_PartialFail_2519$'
  T=$?
  grep -E 'R4 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'FAILED=1' 'REASON_PRESENT=1' 'DB_CHANGED=1'
  ;;
r5)
  NAME="R5-daily-rate.txt"
  run_go_row "$WORK/go.log" '^TestBatchSetInstrumentPricing_DailyRate_2519$'
  T=$?
  grep -E 'R5 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'BASE_DAILY_RATE=5000' 'PRICING_DAILY_RENT=50' \
    'OVERRIDE_DAILY_RENT_REMOVED=1' 'PRICING_V2_RATE=5000'
  ;;
r6)
  NAME="R6-overdue.txt"
  run_go_row "$WORK/go.log" '^TestBatchSetInstrumentPricing_ExplicitOverdue_2519$'
  T=$?
  grep -E 'R6 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'PRICING_OVERDUE=120' 'OVERRIDE_OVERDUE_REMOVED=1' 'PRICING_V2_OVERDUE=120'
  ;;
r7)
  NAME="R7-deposit.txt"
  run_go_row "$WORK/go.log" '^TestBatchSetInstrumentPricing_Deposit_2519$'
  T=$?
  grep -E 'R7 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'DEPOSIT_COL=10000' 'PRICING_DEPOSIT=100' \
    'OVERRIDE_DEPOSIT_REMOVED=1' 'ZERO_CASE_COL=0' 'ZERO_CASE_TIER=zero'
  ;;
r8)
  NAME="R8-multi-field.txt"
  run_go_row "$WORK/go.log" '^TestBatchSetInstrumentPricing_MultiFieldPartialFail_2519$'
  T=$?
  grep -E 'R8 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'UPDATED=1' 'FAILED=1' 'BASE=5000' 'OVERDUE=120' 'DEPOSIT=10000'
  ;;
r13)
  NAME="R13-legacy-overrides.txt"
  run_go_row "$WORK/go.log" '^TestBatchSetInstrumentPricing_LegacyOverridesRejected_2519$'
  T=$?
  grep -E 'R13 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  require_tokens "$LOG" 'UPDATED=0' 'FAILED=1' 'FAILED_REASON=no_fields' 'OVERRIDES_STORED=0' 'PRICING_V2_OVERDUE=0'
  ;;
r9)
  NAME="R9-toggles.txt"
  ( cd "$REPO/frontend-pc" && heavy node --test --test-reporter=tap tests/batchPricingToggles.test.mjs tests/batchPricing.test.mjs ) > "$WORK/node.log" 2>&1
  T=$?
  cat "$WORK/node.log" >> "$LOG"
  PASS_COUNT="$(grep -c '^ok ' "$WORK/node.log" || true)"
  echo "TESTS_PASS=$PASS_COUNT" >> "$LOG"
  echo "NODE_TEST_EXIT=$T" >> "$LOG"
  # 旧三段式用例不得再断言废弃 API
  LEGACY=1
  grep -q 'BATCH_PRICE_TYPE_OPTIONS\|BATCH_PRICE_OPERATOR_OPTIONS' "$REPO/frontend-pc/tests/batchPricing.test.mjs" && LEGACY=0
  echo "LEGACY_TEST_REWRITTEN=$LEGACY" >> "$LOG"
  ONLY_ENABLED=0; grep -q '^ok .*only enabled fields are submitted' "$WORK/node.log" && ONLY_ENABLED=1
  ALL_OFF=0; grep -q '^ok .*all toggles off is rejected' "$WORK/node.log" && ALL_OFF=1
  DEP_ZERO=0; grep -q '^ok .*deposit accepts 0 but daily rent rejects 0' "$WORK/node.log" && DEP_ZERO=1
  printf 'ONLY_ENABLED_SUBMITTED=%s\nALL_OFF_ERROR=%s\nDEPOSIT_ZERO_OK=%s\n' \
    "$ONLY_ENABLED" "$ALL_OFF" "$DEP_ZERO" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  [ "${PASS_COUNT:-0}" -ge 6 ] || RC=1
  require_tokens "$LOG" 'LEGACY_TEST_REWRITTEN=1' 'ONLY_ENABLED_SUBMITTED=1' 'ALL_OFF_ERROR=1' 'DEPOSIT_ZERO_OK=1'
  ;;
r10)
  NAME="R10-frontend-wiring.txt"
  STOCK="$REPO/frontend-pc/src/pages/InstrumentStock.jsx"
  LIST="$REPO/frontend-pc/src/pages/admin/instrument/List.jsx"
  LEGACY_SELECTORS=0
  for f in "$STOCK" "$LIST"; do
    n="$(grep -cE 'name="price_type"|name="operator"|BATCH_PRICE_TYPE_OPTIONS|BATCH_PRICE_OPERATOR_OPTIONS' "$f" || true)"
    LEGACY_SELECTORS=$((LEGACY_SELECTORS + n))
  done
  BATCH_STATUS_CALL="$(grep -h -c "/instruments/batch/status" "$STOCK" "$LIST" | paste -sd+ - | bc)"
  FIELDS_CONST="$(sed -n '/export const BATCH_PRICE_FIELDS/,/^]/p' "$REPO/frontend-pc/src/utils/batchPricing.js" | grep -c "key: '" || true)"
  # #2711（D10）：字段集是 #2519 三项的**超集**（新增 deposit_reduced）。原 `=3` 是历史
  # 时刻快照，改为「≥3 且三支旧键全部仍在」——比原断言更强，不是放宽。
  LEGACY_FIELDS_PRESENT=0
  FIELDS_BLOCK="$(sed -n '/export const BATCH_PRICE_FIELDS/,/^]/p' "$REPO/frontend-pc/src/utils/batchPricing.js")"
  for key in base_daily_rate overdue_daily_fee deposit; do
    printf '%s' "$FIELDS_BLOCK" | grep -q "key: '$key'" && LEGACY_FIELDS_PRESENT=$((LEGACY_FIELDS_PRESENT + 1))
  done
  echo "LEGACY_SELECTORS=$LEGACY_SELECTORS" >> "$LOG"
  echo "BATCH_STATUS_CALL=$BATCH_STATUS_CALL" >> "$LOG"
  echo "FIELDS_CONST=$FIELDS_CONST" >> "$LOG"
  echo "LEGACY_FIELDS_PRESENT=$LEGACY_FIELDS_PRESENT" >> "$LOG"
  echo "BATCH_PRICE_FIELDS_USES=$(grep -h -c 'BATCH_PRICE_FIELDS' "$STOCK" "$LIST" | paste -sd+ - | bc)" >> "$LOG"
  [ "$LEGACY_SELECTORS" = "0" ] || RC=1
  [ "${BATCH_STATUS_CALL:-0}" -ge 1 ] || RC=1
  [ "${FIELDS_CONST:-0}" -ge 3 ] || RC=1
  [ "${LEGACY_FIELDS_PRESENT:-0}" = "3" ] || RC=1
  require_tokens "$LOG" 'LEGACY_SELECTORS=0' 'LEGACY_FIELDS_PRESENT=3'
  ;;
r11)
  NAME="R11-docs.txt"
  DOC="$REPO/docs/spec/api/api.md"
  TOKENS=0
  for tok in 'batch/status' 'deposit' 'overdue_daily_fee' 'failed'; do
    if grep -q -- "$tok" "$DOC"; then TOKENS=$((TOKENS + 1)); echo "DOC_HAS=$tok"; fi
  done
  echo "DOC_TOKENS=$TOKENS" >> "$LOG"
  [ "$TOKENS" = "4" ] || RC=1
  require_tokens "$LOG" 'DOC_TOKENS=4'
  ;;
r12)
  NAME="R12-build.txt"
  run_build_rows
  ;;

r14)
  NAME="R14-full-gate.txt"
  # Rev.7 审计 B5：独立 Issue 必须跑全量后端 gate（不能只用 -run 过滤）。
  ( cd "$REPO/backend" && heavy go test ./... -count=1 -timeout 20m ) > "$WORK/full.log" 2>&1
  FULL_RC=$?
  FAIL_COUNT="$(grep -cE '^(--- FAIL|FAIL[[:space:]])' "$WORK/full.log" || true)"
  # 计划点名的既有用例必须确实被执行（证明 -run 过滤没有把它排除）。
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestInstrumentsLeftovers' -count=1 -v -timeout 10m ) > "$WORK/leftovers.log" 2>&1
  LEFTOVERS_RC=$?
  LEFTOVERS_RAN=0
  grep -q '^--- PASS: TestInstrumentsLeftovers' "$WORK/leftovers.log" && LEFTOVERS_RAN=1
  FULL_OK=0
  [ "$FULL_RC" = "0" ] && [ "$FAIL_COUNT" = "0" ] && FULL_OK=1
  {
    echo "GO_TEST_FULL_OK=$FULL_OK"
    echo "GO_TEST_FULL_EXIT=$FULL_RC"
    echo "FAIL_COUNT=$FAIL_COUNT"
    echo "LEFTOVERS_RAN=$LEFTOVERS_RAN"
    echo "LEFTOVERS_EXIT=$LEFTOVERS_RC"
    grep -E '^--- (PASS|FAIL): TestInstrumentsLeftovers' "$WORK/leftovers.log" || true
    grep -E '^FAIL[[:space:]]' "$WORK/full.log" | head -20 || true
    tail -3 "$WORK/full.log"
  } >> "$LOG"
  [ "$FULL_OK" = "1" ] || RC=1
  [ "$LEFTOVERS_RAN" = "1" ] || RC=1
  require_tokens "$LOG" 'GO_TEST_FULL_OK=1' 'FAIL_COUNT=0' 'LEFTOVERS_RAN=1' 'TestInstrumentsLeftovers'
  ;;
r15)
  NAME="R15-ui-status-contract.txt"
  # Rev.7 审计 B2：前端真实提交值必须 ∈ 后端白名单，且隐藏块必须解除。
  LIST="$REPO/frontend-pc/src/pages/admin/instrument/List.jsx"
  UI_STATUS_VALUES=""
  UP=0; DOWN=0
  grep -qF "batchChangeStatus('available')" "$LIST" && UP=1
  grep -qF "batchChangeStatus('archived')" "$LIST" && DOWN=1
  [ "$UP" = "1" ] && [ "$DOWN" = "1" ] && UI_STATUS_VALUES="available,archived"
  UI_HIDDEN_BLOCK="$(grep -cF '{false &&' "$LIST" || true)"
  LEGACY_UI_VALUES="$(grep -cE "batchChangeStatus\('(active|inactive)'\)" "$LIST" || true)"
  run_go_row "$WORK/go.log" '^TestBatchUpdateInstrumentStatus_UiStatuses_2519$'
  T=$?
  grep -E 'R15 UI_STATUS_VALUES=|^BATCH_UPDATED=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  echo "UI_STATUS_VALUES=$UI_STATUS_VALUES" >> "$LOG"
  echo "UI_HIDDEN_BLOCK=$UI_HIDDEN_BLOCK" >> "$LOG"
  echo "LEGACY_UI_VALUES=$LEGACY_UI_VALUES" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  [ "$UI_HIDDEN_BLOCK" = "0" ] || RC=1
  [ "$LEGACY_UI_VALUES" = "0" ] || RC=1
  require_tokens "$LOG" 'UI_STATUS_VALUES=available,archived' 'UI_HIDDEN_BLOCK=0' 'BATCH_UPDATED=2' 'BATCH_FAILED=0'
  ;;
r16)
  NAME="R16-detail-overdue.txt"
  # Rev.7 审计 B1：详情页不得再传 overrides（后端已不消费），且必须消费 failed[]。
  DETAIL="$REPO/frontend-pc/src/pages/admin/instrument/Detail.jsx"
  DETAIL_SENDS_OVERRIDES="$(grep -cE 'overrides\s*:|overrides\.overdue_daily_fee' "$DETAIL" || true)"
  DETAIL_EXPLICIT="$(grep -cF 'pricingItem.overdue_daily_fee = editValues.overdue_daily_fee' "$DETAIL" || true)"
  FAILED_CONSUMED=0
  grep -qF 'res?.data?.failed' "$DETAIL" && FAILED_CONSUMED=1
  run_go_row "$WORK/go.log" '^TestBatchSetInstrumentPricing_ExplicitOverdue_2519$'
  T=$?
  grep -E 'R6 STATUS=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  echo "DETAIL_SENDS_OVERRIDES=$DETAIL_SENDS_OVERRIDES" >> "$LOG"
  echo "DETAIL_EXPLICIT_OVERDUE=$DETAIL_EXPLICIT" >> "$LOG"
  echo "FAILED_CONSUMED=$FAILED_CONSUMED" >> "$LOG"
  PRICING_OVERDUE_UPDATED=0
  grep -q 'PRICING_OVERDUE=120' "$WORK/go.log" && [ "$T" = "0" ] && PRICING_OVERDUE_UPDATED=1
  echo "PRICING_OVERDUE_UPDATED=$PRICING_OVERDUE_UPDATED" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  [ "$DETAIL_SENDS_OVERRIDES" = "0" ] || RC=1
  [ "$DETAIL_EXPLICIT" -ge 1 ] || RC=1
  [ "$FAILED_CONSUMED" = "1" ] || RC=1
  require_tokens "$LOG" 'DETAIL_SENDS_OVERRIDES=0' 'PRICING_OVERDUE_UPDATED=1' 'FAILED_CONSUMED=1'
  ;;
r17)
  NAME="R17-invalid-status-contract.txt"
  # Rev.7 审计 B3：文档与实现一致（HTTP 200 + 逐项 failed[]{invalid_status}），reason 全集列全。
  DOC="$REPO/docs/spec/api/api.md"
  DOC_REASONS=0
  for tok in 'invalid_status' 'not_found_or_forbidden' 'invalid_id' 'duplicate_id' 'update_failed'; do
    grep -q -- "$tok" "$DOC" && DOC_REASONS=$((DOC_REASONS + 1))
  done
  DOC_INVALID_AS_GLOBAL=0
  grep -q '非法 `status` → 全局 `400 40003`' "$DOC" && DOC_INVALID_AS_GLOBAL=1
  run_go_row "$WORK/go.log" '^TestBatchUpdateInstrumentStatus_FailedReasons_2519$'
  T=$?
  grep -E 'R17 API_INVALID_STATUS_IN_FAILED=' "$WORK/go.log" >> "$LOG"
  echo "GO_TEST_EXIT=$T" >> "$LOG"
  echo "DOC_FAILED_REASONS=$DOC_REASONS" >> "$LOG"
  echo "DOC_INVALID_AS_GLOBAL=$DOC_INVALID_AS_GLOBAL" >> "$LOG"
  [ "$T" = "0" ] || RC=1
  [ "$DOC_REASONS" = "5" ] || RC=1
  [ "$DOC_INVALID_AS_GLOBAL" = "0" ] || RC=1
  require_tokens "$LOG" 'DOC_FAILED_REASONS=5' 'API_INVALID_STATUS_IN_FAILED=1'
  ;;

gate)
  # --full-gate-cmd 入口：pre-ready 会在**干净 worktree** 里执行本命令（无 node_modules）。
  # 先装前端依赖（node_modules 被 gitignore），再跑与 R12 同口径的构建/测试/lint。
  NAME="R12-build.txt"
  if [ ! -d "$REPO/frontend-pc/node_modules" ]; then
    echo "GATE_NPM_CI=1" >> "$LOG"
    ( cd "$REPO/frontend-pc" && heavy npm ci --prefer-offline --no-audit --no-fund ) >> "$LOG" 2>&1 || RC=1
  else
    echo "GATE_NPM_CI=0" >> "$LOG"
  fi
  if [ "$RC" = "0" ]; then
    run_build_rows
  fi
  ;;
esac

finish "$NAME"
