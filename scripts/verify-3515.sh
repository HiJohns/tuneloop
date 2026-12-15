#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3515.sh — evidence runner for #3515
#   [Task] [PC] 订单管理 → 订单详情页：状态驱动的完整详情（金额/日期/状态/日志）
#
# 用法：bash scripts/verify-3515.sh <r1|r2|r3|r4>
#   r1  Go 定向测试（scope/字段/event_label）+ go build ./...
#   r2  node --test PC 接线源码断言 + 6 个变异负例
#   r3  PC ESLint no-undef + npm run build
#   r4  文档契约静态断言
#
# 约定：首行 provenance（verify_lib_provenance）、末行 RESULT（verify_lib_finish）。
# 命令 stdout 直接重定向到 docs/evidence/3515/<row>.txt（见计划 Evidence Contract）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3515
mkdir -p docs/evidence/$ISSUE tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then "$HEAVY_RUN" -- "$@"; else "$@"; fi
}

NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | tail -n 1 || true)"
node22() {
  if [ -n "$NODE22_BIN" ]; then PATH="$NODE22_BIN:$PATH" "$@"; else "$@"; fi
}

if [ -f backend/.env ]; then
  set -a
  # shellcheck disable=SC1091
  . backend/.env
  set +a
fi
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-5432}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-tune_secret_2026}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

run_r1() {
  local test_rc=0 build_rc=0 log="$WORK/r1-test.log"
  ( cd backend && heavy go test ./handlers -run '^(TestOrderDetailScope3515|TestOrderVisibility2621)$' -count=1 -v ) > "$log" 2>&1 || test_rc=$?
  printf '# --- cd backend && go test ./handlers -run ^(TestOrderDetailScope3515|TestOrderVisibility2621)$ -count=1 -v (exit=%s) ---\n' "$test_rc"
  if [ "$test_rc" = "0" ]; then
    grep -oE '(SCOPE_[A-Z0-9_]+|EVENT_LABEL_MAP_OK|DETAIL_CREDIT_INVOICE_FIELDS)=[0-9]+' "$log" | awk -F= '!seen[$1]++ {print $0}' || true
  fi
  ( cd backend && heavy go build ./... ) > "$WORK/r1-build.log" 2>&1 || build_rc=$?
  printf 'GO_BUILD_RC=%s\n' "$build_rc"
}

run_r2() {
  local rc=0 log="$WORK/r2-test.log"
  printf '# --- cd frontend-pc && node --test tests/orderDetail-3515.test.mjs ---\n'
  ( cd frontend-pc && node22 heavy node --test tests/orderDetail-3515.test.mjs ) > "$log" 2>&1 || rc=$?
  printf 'node_test.exit=%s\n' "$rc"
  if [ "$rc" = "0" ]; then
    grep -oE 'PC_[A-Z0-9_]+=[0-9]+' "$log" | awk -F= '!seen[$1]++ {print $0}' || true
  fi
}

run_r3() {
  local eslint_rc=0 build_rc=0 eslint_err="ERR"
  printf '# --- cd frontend-pc && npx eslint <changed files> -f json ---\n'
  ( cd frontend-pc && node22 heavy npx eslint \
      src/pages/OrderDetail.jsx \
      src/pages/OrderManagement.jsx \
      src/App.jsx \
      src/utils/orderStatus.js \
      -f json ) > "$WORK/r3-eslint.json" 2> "$WORK/r3-eslint.err" || eslint_rc=$?
  eslint_err="$(python3 - "$WORK/r3-eslint.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(sum(int(x.get("errorCount", 0)) for x in data))
except Exception:
    print("ERR")
PY
)"
  printf 'eslint.exit=%s errors=%s\n' "$eslint_rc" "$eslint_err"
  printf '# --- cd frontend-pc && npm run build ---\n'
  ( cd frontend-pc && node22 heavy npm run build ) > "$WORK/r3-build.log" 2>&1 || build_rc=$?
  printf 'build.exit=%s\n' "$build_rc"
  printf 'PC_ESLINT_NOUNDEF=%s\n' "$eslint_err"
  printf 'PC_BUILD_RC=%s\n' "$build_rc"
}

run_r4() {
  local sec="$WORK/ui-pc-detail.md"
  sed -n '/^### 3.33 PC 订单详情/,/^## 八、/p' docs/spec/ui/ui.md > "$sec"
  local ui_detail=0 ui_rows=0 api_scope=0 api_fields=0
  if grep -Fq '### 3.33 PC 订单详情' "$sec" \
    && grep -Fq '只读边界' "$sec" \
    && grep -Fq 'formatCents' "$sec" \
    && grep -Fq 'event_label' "$sec" \
    && grep -Fq 'log.detail' "$sec"; then
    ui_detail=1
  fi
  ui_rows="$(grep -cE '^\| `(reserved|paid|pending_shipment|in_transit|shipped|in_lease|returning|returned|completed|cancelled|deposit_refunding|damage_appealing|pending_damage_response|expired|transferred)` \|' "$sec" || true)"
  if grep -Fq 'applyOrderVisibilityScope' docs/spec/api/api.md \
    && grep -Fq '跨网点访问详情返回 404' docs/spec/api/api.md \
    && grep -Fq '同一可见性谓词' docs/spec/api/api.md; then
    api_scope=1
  fi
  if grep -Fq 'deposit_credit_path' docs/spec/api/api.md \
    && grep -Fq 'credit_state' docs/spec/api/api.md \
    && grep -Fq 'invoice_applied' docs/spec/api/api.md \
    && grep -Fq 'invoice_applied_at' docs/spec/api/api.md \
    && grep -Fq 'event_label' docs/spec/api/api.md; then
    api_fields=1
  fi
  printf 'DOC_UI_PC_DETAIL=%s\n' "$ui_detail"
  printf 'DOC_UI_STATUS_ROWS=%s\n' "$ui_rows"
  printf 'DOC_API_SCOPE=%s\n' "$api_scope"
  printf 'DOC_API_FIELDS=%s\n' "$api_fields"
}

verify_lib_provenance "$ISSUE"
case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
esac
verify_lib_finish "$ISSUE"
