#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3516.sh — evidence runner for #3516
#   [PC] 待支付订单金额修改：reserved 阶段可改租金/押金/物流费等（order:amount_edit）
#
# 用法：bash scripts/verify-3516.sh <r1..r6|all|finalize>
#   r1  Go 定向测试 TestOrderAmountEditR1Authz_3516 + go build → R1-authz.txt
#   r2  Go 定向测试 TestOrderAmountEditR2Apply_3516          → R2-apply.txt
#   r3  迁移/工件/模型/夹具守卫静态断言                       → R3-migration.txt
#   r4  node --test orderAmountEdit-3516.test.mjs + ESLint     → R4-pc-wiring.txt
#   r5  四份文档契约静态断言                                   → R5-docs.txt
#   r6  Go 定向测试 TestOrderAmountEditR6Payment_3516         → R6-payment.txt
#   all      顺序生成 r1..r6 产物，再对账回写 RESULT 行
#   finalize 不重跑，仅重新对账并回写全部产物 RESULT 行
#
# 约定（#3046）：首行 provenance，末行 RESULT: PASS|FAIL（verify_lib_finish），
# token 唯一源 = docs/evidence/3516/plan.md 的 Evidence Contract。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r[1-6]|all|finalize) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3516
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1 || true)"
fi
if [ -z "$NODE22_BIN" ]; then
  _sys_node="$(command -v node 2>/dev/null || true)"
  case "$("${_sys_node:-node}" -v 2>/dev/null || true)" in
    v22.*) NODE22_BIN="$(dirname "$_sys_node")" ;;
  esac
  unset _sys_node
fi

# Test DB env (isolated one-shot instance, same convention as #3521).
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3516}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3516}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export TMPDIR="${TMPDIR:-$REPO/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:${NODE22_BIN:+$NODE22_BIN:}$PATH"
mkdir -p "$TMPDIR" "$GOCACHE"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROVENANCE_LINE="$(verify_lib_provenance "$ISSUE")" || exit 2

emit() { verify_lib_emit "$1" || echo "EMIT_FAILED:$1" >&2; }
emit_bin() { # emit_bin NAME VALUE
  if [ "${2:-0}" = "1" ]; then emit "$1=1"; else emit "$1=0"; fi
}

token_from_log() { # <log> <name>
  local file="$1" name="$2" value
  value="$(grep -oE "${name}=[0-9]+" "$file" 2>/dev/null | tail -1 | cut -d= -f2 || true)"
  printf '%s\n' "${value:-0}"
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

run_go_test() { # <row> <test-name> <names...>
  local row="$1" testname="$2"; shift 2
  local log="$WORK/$row.log" clean="$WORK/$row.clean" rc=0
  ( cd "$REPO/backend" && heavy go test ./handlers -run "^${testname}$" -count=1 -v ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$clean"
  printf '%s\n' "$PROVENANCE_LINE"
  local name
  for name in "$@"; do
    emit "${name}=$(token_from_log "$clean" "$name")"
  done
  if [ "$rc" != "0" ]; then
    echo "-- go test failure (exit=$rc) --" >&2
    tail -n 60 "$clean" >&2 || true
  fi
  return 0
}

run_r1() {
  run_go_test r1 TestOrderAmountEditR1Authz_3516 \
    AUTHZ_SITE_ADMIN_200 AUTHZ_SITE_MEMBER_200 AUTHZ_MERCHANT_ADMIN_403 \
    AUTHZ_CUSTOMER_403 AUTHZ_SYSTEM_ADMIN_403 AUTHZ_NO_BIT_403 \
    AUTHZ_CROSS_ORG_404 AUTHZ_ANON_401
  local build_rc=0 log="$WORK/r1-build.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$log" 2>&1 || build_rc=$?
  emit "GO_BUILD_RC=${build_rc}"
}

run_r2() {
  run_go_test r2 TestOrderAmountEditR2Apply_3516 \
    EDIT_RENT_OK EDIT_DEPOSIT_OK EDIT_SHIPPING_OK EDIT_PAYABLE_MATCH \
    EDIT_FEE_DETAIL_MATCH EDIT_RESERVED_ONLY_409 EDIT_NEGATIVE_400 \
    EDIT_EMPTY_REASON_400 EDIT_NO_CHANGE_400 EDIT_IDEMPOTENT \
    EDIT_LOG_ITEMS EDIT_UNCHANGED_NONE EDIT_AUDIT_ROW EDIT_LOG_DETAIL_OBJECT
}

run_r3() {
  local up="backend/database/migrations/20261217001_order_logs_detail.up.sql"
  local down="backend/database/migrations/20261217001_order_logs_detail.down.sql"
  local up_ok=0 down_ok=0 artifact_ok=0 model_ok=0 fixture_ok=0
  [ -s "$up" ] && grep -q 'ADD COLUMN IF NOT EXISTS detail JSONB' "$up" && up_ok=1
  [ -s "$down" ] && grep -q 'DROP COLUMN IF EXISTS detail' "$down" && down_ok=1
  grep -qE '\{20261217001, "order_logs", "detail"' backend/database/db.go && artifact_ok=1
  grep -qE 'Detail[[:space:]]+\*string[[:space:]]+`gorm:"type:jsonb"' backend/models/models.go && model_ok=1
  if bash "$REPO/scripts/check-test-fixtures.sh" > "$WORK/r3-fixture.log" 2>&1; then
    fixture_ok=1
  else
    echo "-- check-test-fixtures failure --" >&2
    tail -n 40 "$WORK/r3-fixture.log" >&2 || true
  fi
  printf '%s\n' "$PROVENANCE_LINE"
  emit_bin MIG_UP_EXISTS "$up_ok"
  emit_bin MIG_DOWN_EXISTS "$down_ok"
  emit_bin ARTIFACT_REGISTERED "$artifact_ok"
  emit_bin MODEL_DETAIL_FIELD "$model_ok"
  emit_bin FIXTURE_GUARD_PASS "$fixture_ok"
}

run_r4() {
  local log="$WORK/r4-node.log" clean="$WORK/r4-node.clean" rc=0
  ( cd "$REPO/frontend-pc" && node --test tests/orderAmountEdit-3516.test.mjs ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$clean"
  local eslint_log="$WORK/r4-eslint.log" eslint_rc=0 no_undef=0
  ( cd "$REPO/frontend-pc" && ./node_modules/.bin/eslint src/pages/OrderDetail.jsx src/config/menuPermissions.js ) > "$eslint_log" 2>&1 || eslint_rc=$?
  no_undef="$(grep -c 'no-undef' "$eslint_log" 2>/dev/null || true)"
  no_undef="${no_undef:-0}"
  printf '%s\n' "$PROVENANCE_LINE"
  local name
  for name in PC_RESERVED_ONLY PC_PERM_CODE PC_MODAL_FIELDS PC_LOG_DETAIL_RENDER PC_NEGATIVE_RED; do
    emit "${name}=$(token_from_log "$clean" "$name")"
  done
  emit "PC_ESLINT_NOUNDEF=${no_undef}"
  if [ "$rc" != "0" ] || [ "$eslint_rc" != "0" ]; then
    echo "-- r4 failure node_rc=$rc eslint_rc=$eslint_rc --" >&2
    tail -n 40 "$clean" >&2 || true
    tail -n 20 "$eslint_log" >&2 || true
  fi
}

run_r5() {
  local api="docs/spec/api/api.md" perm="docs/spec/permissions.md"
  local ui="docs/spec/ui/ui.md" cases="docs/cases/lease.md"
  local api_endpoint=0 api_detail=0 api_error=0 perm_bit=0 perm_role=0 ui_edit=0 cases_edit=0
  grep -q '/api/orders/:id/amounts' "$api" && grep -q '^| 方法 | `PUT` |' "$api" && api_endpoint=1
  grep -q 'order_logs.detail' "$api" && grep -q 'before_cents' "$api" && grep -q 'after_cents' "$api" && api_detail=1
  grep -q '40002' "$api" && grep -q '40305' "$api" && grep -q '40400' "$api" && grep -q '40904' "$api" && api_error=1
  grep -qE '\| 32 \| `order:amount_edit`' "$perm" && perm_bit=1
  grep -qE '\| order:amount_edit \| ❌ \| ❌ \| ✅ \| ✅ \| ❌ \| ❌ \|' "$perm" && perm_role=1
  grep -q '修改金额' "$ui" && grep -q 'ORDER_AMOUNT_EDIT_PERMISSION' "$ui" && grep -q 'order:amount_edit' "$ui" && ui_edit=1
  grep -q '待支付订单金额修改' "$cases" && grep -q 'order:amount_edit' "$cases" && cases_edit=1
  printf '%s\n' "$PROVENANCE_LINE"
  emit_bin DOC_API_ENDPOINT "$api_endpoint"
  emit_bin DOC_API_DETAIL "$api_detail"
  emit_bin DOC_API_ERROR "$api_error"
  emit_bin DOC_PERM_BIT32 "$perm_bit"
  emit_bin DOC_PERM_ROLE "$perm_role"
  emit_bin DOC_UI_EDIT "$ui_edit"
  emit_bin DOC_CASES_EDIT "$cases_edit"
}

run_r6() {
  run_go_test r6 TestOrderAmountEditR6Payment_3516 \
    PAY_PREPAY_NEW_AMOUNT PAY_OLD_PENDING_CLOSED PAY_STALE_CALLBACK_REJECTED \
    PAY_DEPOSIT_TIER_NO_OVERRIDE PAY_CALC_NEW_AMOUNT
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-authz.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-apply.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-migration.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-pc-wiring.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-payment.txt" ;;
  esac
}

all_artifacts_exist() {
  local m f
  for m in r1 r2 r3 r4 r5 r6; do
    f="$(artifact_for "$m")"
    [ -s "$f" ] || return 1
  done
  return 0
}

write_artifact() { # <mode>
  local mode="$1" target tmp rc=0
  target="$(artifact_for "$mode")"
  tmp="$WORK/out-$mode.txt"
  "run_$mode" > "$tmp" 2>/dev/null || rc=$?
  cp "$tmp" "$target" || rc=1
  return "$rc"
}

finalize() {
  local mode target tmp rc=0
  for mode in r1 r2 r3 r4 r5 r6; do
    target="$(artifact_for "$mode")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$mode.txt"
    grep -vE '^(OK:|MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_|RESULT: )' "$target" > "$tmp" || true
    if verify_lib_finish "$ISSUE" >> "$tmp" 2>&1; then
      mv "$tmp" "$target"
    else
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

case "$MODE" in
  r[1-6])
    "run_$MODE"
    if all_artifacts_exist; then
      verify_lib_finish "$ISSUE" || exit 1
    fi
    ;;
  all)
    rc=0
    for m in r1 r2 r3 r4 r5 r6; do
      write_artifact "$m" || rc=1
    done
    finalize || rc=1
    exit "$rc"
    ;;
  finalize)
    finalize || exit 1
    ;;
esac
