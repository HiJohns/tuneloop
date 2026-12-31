#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3817.sh — evidence runner for #3817
#   PC 商户分账配置「个人 openid」改为微信扫码授权
#
# 用法：bash scripts/verify-3817.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]
#   r1  docs/evidence/3817/R1-backend-auth.txt
#   r2  docs/evidence/3817/R2-migration-registration.txt
#   r3  docs/evidence/3817/R3-frontend-unit.txt
#   r4  docs/evidence/3817/R4-pc-dom.txt
#   r5  docs/evidence/3817/R5-weapp-page.txt
#   r6  docs/evidence/3817/R6-docs.txt
#   r7  docs/evidence/3817/R7-build-lint.txt
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3817/plan.md）。
#   * 重命令（go build/test/Chromium/ESLint/build/weapp build）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    *)
      echo "usage: bash scripts/verify-3817.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3817.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3817
PC_DIR="$REPO/frontend-pc"
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

heavy_batch() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" --batch --keep-going -- "$@"
  else
    local _cmd
    for _cmd in "$@"; do bash -c "$_cmd" || true; done
    return 0
  fi
}

rc_of() {
  local f="$1"
  if [ -f "$f" ]; then cat "$f"; else printf '1\n'; fi
}

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME"/.nvm/versions/node/v22.*/bin/node "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3817}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3817}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }
mkdir -p "$WORK/tmp"

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-backend-auth.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-migration-registration.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-frontend-unit.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-pc-dom.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-weapp-page.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-build-lint.txt" ;;
  esac
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      go_env
      local build_log="$WORK/r1-build.log" log="$WORK/r1.log" existing_log="$WORK/r1-existing.log"
      local cmd_build cmd_test cmd_existing
      cmd_build="cd '$REPO/backend' || exit 2; go build ./... > '$build_log' 2>&1; echo \$? > '$WORK/r1-build.rc'"
      cmd_test="cd '$REPO/backend' || exit 2; go test ./handlers -run 'Test_zzzzSettlementReceiverAuth_3817' -count=1 -v > '$log' 2>&1; echo \$? > '$WORK/r1.rc'"
      cmd_existing="cd '$REPO/backend' || exit 2; go test ./handlers -run 'TestSettlementConfig_RatioRangeAndSwitch_3781|TestSettlementConfig_ExplicitMerchantScope_2261|TestSettlementConfig_3636' -count=1 > '$existing_log' 2>&1; echo \$? > '$WORK/r1-existing.rc'"
      heavy_batch "$cmd_build" "$cmd_test" "$cmd_existing" > "$WORK/r1-lock.log" 2>&1 || true

      local build_rc build_exit=0
      build_rc="$(rc_of "$WORK/r1-build.rc")"
      [ "$build_rc" -eq 0 ] || build_exit=1
      emit R1_GO_BUILD_EXIT "$build_exit"
      expect R1_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:"
        tail -n 80 "$build_log" || true
      fi

      local rc guard_out guard_rc tests_ran=0
      rc="$(rc_of "$WORK/r1.rc")"
      printf '# --- cd backend && go test ./handlers -run Test_zzzzSettlementReceiverAuth_3817 -count=1 -v (exit=%s) ---\n' "$rc"
      cat "$log"
      guard_out="$(bash "$REPO/scripts/go-test-guard.sh" --log "$log" "r1" 2>&1)"
      guard_rc=$?
      printf '# go-test-guard exit=%s\n%s\n' "$guard_rc" "$guard_out"
      if [ "$guard_rc" = "0" ] && printf '%s\n' "$guard_out" | grep -qE '^TESTS_EXECUTED=[1-9]'; then
        tests_ran=1
      fi
      local go_exit=0
      [ "$rc" -eq 0 ] || go_exit=1
      emit R1_GO_TEST_EXIT "$go_exit"
      emit R1_TESTS_RAN "$tests_ran"
      expect R1_GO_TEST_EXIT "$go_exit" 0 || failed=1
      expect R1_TESTS_RAN "$tests_ran" 1 || failed=1

      local token v
      for token in R1_AUTH_CREATE_OK R1_SCENE_PREFIX_OK R1_WXACODE_FAIL_SURFACED \
                   R1_CONFIRM_PENDING_OK R1_CONFIRM_IDEMPOTENT_SAME R1_CONFIRM_DIFFERENT_OPENID_REJECTED \
                   R1_CONFIRM_EXPIRED_REJECTED R1_CANCEL_OK R1_CANCEL_IDEMPOTENT \
                   R1_CONFIRM_CANCELLED_REJECTED R1_CONFIRM_FORGED_OPENID_IGNORED R1_MASK_NO_RAW_OPENID \
                   R1_PUT_PERSONAL_MANUAL_REJECTED R1_PUT_PERSONAL_REQUIRES_AUTH R1_PUT_PERSONAL_WITH_AUTH_OK \
                   R1_PUT_PERSONAL_RESPONSE_MASKED R1_GET_PERSONAL_NO_RAW_OPENID \
                   R1_PUT_PERSONAL_KEEP_EXISTING_OK R1_PUT_PERSONAL_KEEP_WITHOUT_EXISTING_REJECTED \
                   R1_PUT_CROSS_MERCHANT_AUTH_REJECTED R1_EXISTING_MERCHANT_TYPE_OK \
                   R1_CROSS_MERCHANT_SCOPE R1_MIGRATION_TABLE_OK; do
        v="$(tok "$log" "$token")"
        emit "$token" "$v"
        case "$token" in
          R1_AUTH_CREATE_OK|R1_CONFIRM_PENDING_OK|R1_CONFIRM_IDEMPOTENT_SAME|R1_CANCEL_OK|R1_CANCEL_IDEMPOTENT|R1_PUT_PERSONAL_WITH_AUTH_OK|R1_PUT_PERSONAL_KEEP_EXISTING_OK|R1_EXISTING_MERCHANT_TYPE_OK) expect "$token" "$v" 200 || failed=1 ;;
          R1_WXACODE_FAIL_SURFACED) expect "$token" "$v" 500 || failed=1 ;;
          R1_CONFIRM_DIFFERENT_OPENID_REJECTED) expect "$token" "$v" 409 || failed=1 ;;
          R1_CONFIRM_EXPIRED_REJECTED|R1_CONFIRM_CANCELLED_REJECTED|R1_PUT_PERSONAL_MANUAL_REJECTED|R1_PUT_PERSONAL_REQUIRES_AUTH|R1_PUT_PERSONAL_KEEP_WITHOUT_EXISTING_REJECTED|R1_PUT_CROSS_MERCHANT_AUTH_REJECTED) expect "$token" "$v" 400 || failed=1 ;;
          R1_CROSS_MERCHANT_SCOPE) expect "$token" "$v" 404 || failed=1 ;;
          *) expect "$token" "$v" 1 || failed=1 ;;
        esac
      done

      local existing_rc existing_exit=0
      existing_rc="$(rc_of "$WORK/r1-existing.rc")"
      [ "$existing_rc" -eq 0 ] || existing_exit=1
      emit R1_EXISTING_SETTLEMENT_TESTS_EXIT "$existing_exit"
      expect R1_EXISTING_SETTLEMENT_TESTS_EXIT "$existing_exit" 0 || failed=1
      return "$failed"
      ;;
    r2)
      local up="backend/database/migrations/20261230003_settlement_receiver_auth.up.sql"
      local down="backend/database/migrations/20261230003_settlement_receiver_auth.down.sql"
      local pair_exit=1
      if [ -s "$up" ] && [ -s "$down" ]; then pair_exit=0; fi
      local up_table=0 up_cols=0 down_drops=0
      if grep -q 'CREATE TABLE IF NOT EXISTS settlement_receiver_auths' "$up" 2>/dev/null; then up_table=1; fi
      if grep -q 'receiver_name' "$up" 2>/dev/null && grep -q 'receiver_account_masked' "$up" 2>/dev/null; then up_cols=1; fi
      if grep -q 'DROP TABLE IF EXISTS settlement_receiver_auths' "$down" 2>/dev/null \
         && grep -q 'DROP COLUMN IF EXISTS receiver_name' "$down" 2>/dev/null \
         && grep -q 'DROP COLUMN IF EXISTS receiver_account_masked' "$down" 2>/dev/null; then down_drops=1; fi
      local main_model=0 fixture_model=0 validate_model=0 artifacts=0
      if grep -q '&models.SettlementReceiverAuth{}' backend/handlers/main_test.go 2>/dev/null; then main_model=1; fi
      if grep -q '&models.SettlementReceiverAuth{}' backend/handlers/testfixtures/db.go 2>/dev/null; then fixture_model=1; fi
      if grep -q '&models.SettlementReceiverAuth{}' backend/database/db.go 2>/dev/null; then validate_model=1; fi
      if grep -q '{20261230003, "settlement_receiver_auths"' backend/database/db.go 2>/dev/null \
         && grep -q '{20261230003, "merchant_settlement_configs", "receiver_name"' backend/database/db.go 2>/dev/null \
         && grep -q '{20261230003, "merchant_settlement_configs", "receiver_account_masked"' backend/database/db.go 2>/dev/null; then artifacts=1; fi
      emit R2_MIGRATION_PAIR_EXIT "$pair_exit"
      emit R2_UP_HAS_TABLE "$up_table"
      emit R2_UP_HAS_COLUMNS "$up_cols"
      emit R2_DOWN_DROPS "$down_drops"
      emit R2_MODEL_IN_MAIN_TEST_MODELS "$main_model"
      emit R2_MODEL_IN_TESTFIXTURE_TABLES "$fixture_model"
      emit R2_MODEL_IN_MODELS_TO_VALIDATE "$validate_model"
      emit R2_ARTIFACTS_REGISTERED "$artifacts"
      expect R2_MIGRATION_PAIR_EXIT "$pair_exit" 0 || failed=1
      expect R2_UP_HAS_TABLE "$up_table" 1 || failed=1
      expect R2_UP_HAS_COLUMNS "$up_cols" 1 || failed=1
      expect R2_DOWN_DROPS "$down_drops" 1 || failed=1
      expect R2_MODEL_IN_MAIN_TEST_MODELS "$main_model" 1 || failed=1
      expect R2_MODEL_IN_TESTFIXTURE_TABLES "$fixture_model" 1 || failed=1
      expect R2_MODEL_IN_MODELS_TO_VALIDATE "$validate_model" 1 || failed=1
      expect R2_ARTIFACTS_REGISTERED "$artifacts" 1 || failed=1
      return "$failed"
      ;;
    r3)
      local token_file="$WORK/r3-tokens.txt" test_log="$WORK/r3-node-test.log"
      : > "$token_file"
      local c_main c_3330 c_3781 c_3636
      c_main="cd '$PC_DIR' || exit 2; VERIFY_TOKEN_FILE='$token_file' '$NODE' --test tests/settlementForm-3817.test.mjs tests/settlementWiring-3817.test.mjs > '$test_log' 2>&1; echo \$? > '$WORK/r3-main.rc'"
      c_3330="cd '$PC_DIR' || exit 2; '$NODE' --test tests/operationOutcome-3330.test.mjs tests/operationOutcomeWiring-3330.test.mjs > '$WORK/r3-reg-3330.log' 2>&1; echo \$? > '$WORK/r3-reg-3330.rc'"
      c_3781="cd '$PC_DIR' || exit 2; '$NODE' --test tests/settlementForm-3781.test.mjs tests/settlementWiring-3781.test.mjs > '$WORK/r3-reg-3781.log' 2>&1; echo \$? > '$WORK/r3-reg-3781.rc'"
      c_3636="cd '$PC_DIR' || exit 2; '$NODE' --test tests/merchantDeleteFailure-3636.test.mjs > '$WORK/r3-reg-3636.log' 2>&1; echo \$? > '$WORK/r3-reg-3636.rc'"
      heavy_batch "$c_main" "$c_3330" "$c_3781" "$c_3636" > "$WORK/r3-lock.log" 2>&1 || true

      local test_rc node_exit=0
      test_rc="$(rc_of "$WORK/r3-main.rc")"
      [ "$test_rc" -eq 0 ] || node_exit=1
      info "r3 node_test_rc=$test_rc"
      emit R3_NODE_TEST_EXIT "$node_exit"
      expect R3_NODE_TEST_EXIT "$node_exit" 0 || failed=1
      if [ "$test_rc" -ne 0 ]; then
        echo "# node test failure tail:"
        tail -n 100 "$test_log" || true
      fi
      local token v
      for token in R3_PAYLOAD_PERSONAL_NO_OPENID R3_PAYLOAD_PERSONAL_AUTH_ID \
                   R3_PAYLOAD_KEEP_EXISTING R3_PAYLOAD_MERCHANT_ACCOUNT \
                   R3_STATUS_MESSAGES_CN R3_NO_VISIBLE_OPENID_INPUT R3_QR_PANEL_WIRED; do
        v="$(tok "$token_file" "$token")"
        if [ "$v" = "0" ] && grep -qE "^${token}=" "$test_log" 2>/dev/null; then
          v="$(tok "$test_log" "$token")"
        fi
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done

      local reg3330_rc reg3330_exit=0
      reg3330_rc="$(rc_of "$WORK/r3-reg-3330.rc")"
      [ "$reg3330_rc" -eq 0 ] || reg3330_exit=1
      emit R3_REGRESSION_3330_EXIT "$reg3330_exit"
      expect R3_REGRESSION_3330_EXIT "$reg3330_exit" 0 || failed=1
      local reg3781_rc reg3781_exit=0
      reg3781_rc="$(rc_of "$WORK/r3-reg-3781.rc")"
      [ "$reg3781_rc" -eq 0 ] || reg3781_exit=1
      emit R3_REGRESSION_3781_EXIT "$reg3781_exit"
      expect R3_REGRESSION_3781_EXIT "$reg3781_exit" 0 || failed=1
      local reg3636_rc reg3636_exit=0
      reg3636_rc="$(rc_of "$WORK/r3-reg-3636.rc")"
      [ "$reg3636_rc" -eq 0 ] || reg3636_exit=1
      emit R3_REGRESSION_3636_EXIT "$reg3636_exit"
      expect R3_REGRESSION_3636_EXIT "$reg3636_exit" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local ui_log="$WORK/r4-ui.log" ui_rc=0
      ( cd "$REPO" || exit 2; heavy "$NODE" "$REPO/scripts/verify-3817-ui.mjs" ) > "$ui_log" 2>&1 || ui_rc=$?
      local ui_exit=0
      [ "$ui_rc" -eq 0 ] || ui_exit=1
      info "r4 ui_rc=$ui_rc"
      emit R4_UI_EXIT "$ui_exit"
      expect R4_UI_EXIT "$ui_exit" 0 || failed=1
      if [ "$ui_rc" -ne 0 ]; then
        echo "# ui failure tail:" >&2
        tail -n 120 "$ui_log" >&2 || true
      fi
      local pair token src v
      for pair in \
        "R4_NO_MANUAL_OPENID_INPUT:UI3817_NO_MANUAL_OPENID_INPUT" \
        "R4_QR_VISIBLE:UI3817_QR_VISIBLE" \
        "R4_EXPIRED_PROMPT:UI3817_EXPIRED_PROMPT" \
        "R4_CANCELLED_PROMPT:UI3817_CANCELLED_PROMPT" \
        "R4_POLL_FAILED_PROMPT:UI3817_POLL_FAILED_PROMPT" \
        "R4_AUTHORIZED_DISPLAY:UI3817_AUTHORIZED_DISPLAY" \
        "R4_AUTHORIZED_MASKED_NO_RAW:UI3817_AUTHORIZED_MASKED_NO_RAW" \
        "R4_PUT_AUTH_ID_ONLY:UI3817_PUT_AUTH_ID_ONLY" \
        "R4_KEEP_EXISTING_PAYLOAD:UI3817_KEEP_EXISTING_PAYLOAD" \
        "R4_MERCHANT_INPUT_STILL_WORKS:UI3817_MERCHANT_INPUT_STILL_WORKS" \
        "R4_NO_JS_ERRORS:UI3817_NO_JS_ERRORS"; do
        token="${pair%%:*}"
        src="${pair##*:}"
        v="$(tok "$ui_log" "$src")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      return "$failed"
      ;;
    r5)
      local page_log="$WORK/r5-page.log" smoke_log="$WORK/r5-smoke.log"
      local c_page c_smoke
      c_page="cd '$MOBILE_DIR' || exit 2; npx vitest run --config vitest.config.js scripts/page-smoke/settlement-receiver-auth-3817.test.jsx > '$page_log' 2>&1; echo \$? > '$WORK/r5-page.rc'"
      c_smoke="cd '$MOBILE_DIR' || exit 2; npm run smoke > '$smoke_log' 2>&1; echo \$? > '$WORK/r5-smoke.rc'"
      heavy_batch "$c_page" "$c_smoke" > "$WORK/r5-lock.log" 2>&1 || true

      local page_rc page_exit=0
      page_rc="$(rc_of "$WORK/r5-page.rc")"
      [ "$page_rc" -eq 0 ] || page_exit=1
      info "r5 page_test_rc=$page_rc"
      emit R5_PAGE_TEST_EXIT "$page_exit"
      expect R5_PAGE_TEST_EXIT "$page_exit" 0 || failed=1
      if [ "$page_rc" -ne 0 ]; then
        echo "# page test failure tail:" >&2
        tail -n 120 "$page_log" >&2 || true
      fi
      local token v
      for token in R5_PAGE_REGISTERED R5_SCENE_PARSED R5_CONFIRM_OK R5_CONFIRM_NO_FORGED_OPENID \
                   R5_CANCEL_OK R5_EXPIRED_CN R5_FAILURE_CN R5_INVALID_TOKEN_CN \
                   R5_RETRY_OR_BACK_VISIBLE R5_NO_RAW_OPENID; do
        v="$(tok "$page_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done

      local stale_fix=0
      local stale_fixture="frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx"
      if grep -q "name: 'AccountSelect'.*title: '选择登录点'" "$stale_fixture" 2>/dev/null \
         && ! grep -q "name: 'AccountSelect'.*title: '选择账户'" "$stale_fixture" 2>/dev/null \
         && grep -q "name: 'AccountSelect'.*to: '/profile'.*PROFILE_STUB_3765" "$stale_fixture" 2>/dev/null \
         && ! grep -q "name: 'AccountSelect'.*HOME_STUB" "$stale_fixture" 2>/dev/null; then
        stale_fix=1
      fi
      emit R5_STALE_3765_FIX "$stale_fix"
      expect R5_STALE_3765_FIX "$stale_fix" 1 || failed=1

      local smoke_rc smoke_exit=0
      smoke_rc="$(rc_of "$WORK/r5-smoke.rc")"
      [ "$smoke_rc" -eq 0 ] || smoke_exit=1
      info "r5 smoke_rc=$smoke_rc"
      emit R5_SMOKE_EXIT "$smoke_exit"
      expect R5_SMOKE_EXIT "$smoke_exit" 0 || failed=1
      if [ "$smoke_rc" -ne 0 ]; then
        echo "# smoke failure tail:" >&2
        tail -n 120 "$smoke_log" >&2 || true
      fi
      return "$failed"
      ;;
    r6)
      local api_doc="$REPO/docs/spec/api/api.md" ui_doc="$REPO/docs/spec/ui/ui.md"
      local perm_doc="$REPO/docs/spec/permissions.md" wx_doc="$REPO/docs/topics/wechat/wechat-pay-integration.md"
      local api_endpoints=0 api_masking=0 api_keep=0 ui_qr=0 perm_spec=0 wx_sync=0
      if grep -qF '/api/admin/merchant/:id/settlement/receiver-auth' "$api_doc" \
         && grep -qF '/api/admin/merchant/:id/settlement/receiver-auth/:auth_id' "$api_doc" \
         && grep -qF '/api/public/settlement-receiver-auth/:token/confirm' "$api_doc" \
         && grep -qF '/api/public/settlement-receiver-auth/:token/cancel' "$api_doc"; then
        api_endpoints=1
      fi
      if grep -qF 'receiver_account_masked' "$api_doc" && grep -qF '不返回原始 openid' "$api_doc" \
         && grep -qF '40002' "$api_doc" && grep -qF '40400' "$api_doc" \
         && grep -qF '40900' "$api_doc" && grep -qF '50200' "$api_doc" && grep -qF '50000' "$api_doc"; then
        api_masking=1
      fi
      if grep -qF 'receiver_auth_id' "$api_doc" && grep -qF 'keep_existing_receiver' "$api_doc"; then
        api_keep=1
      fi
      if grep -qF '个人微信（扫码授权）' "$ui_doc" && grep -qF 'settlement-receiver-qr' "$ui_doc" \
         && grep -qF '每 2 秒轮询' "$ui_doc" && grep -qF '刷新二维码' "$ui_doc" \
         && grep -qF 'settlementReceiverAuthStatusMessage' "$ui_doc" \
         && grep -qF '不渲染可编辑的 openid 输入框' "$ui_doc"; then
        ui_qr=1
      fi
      if grep -qF 'settlementConfigAllowed' "$perm_doc" && grep -qF '不新增权限位' "$perm_doc" \
         && grep -qF '无 JWT' "$perm_doc" && grep -qF 'receiver_account_masked' "$perm_doc"; then
        perm_spec=1
      fi
      if grep -qF '分账个人接收方扫码授权' "$wx_doc" && grep -qF 'getwxacodeunlimit' "$wx_doc" \
         && grep -qF 'wx.login' "$wx_doc" && grep -qF 'wx-accounts' "$wx_doc" \
         && grep -qF 'appsecret' "$wx_doc" && grep -qF 'receiver_account_masked' "$wx_doc" \
         && grep -qF '幂等' "$wx_doc"; then
        wx_sync=1
      fi
      emit R6_API_SPEC_ENDPOINTS "$api_endpoints"
      emit R6_API_SPEC_MASKING "$api_masking"
      emit R6_API_SPEC_KEEP_EXISTING "$api_keep"
      emit R6_UI_SPEC_QR_FLOW "$ui_qr"
      emit R6_PERMISSION_SPEC "$perm_spec"
      emit R6_WECHAT_DOC_SYNC "$wx_sync"
      expect R6_API_SPEC_ENDPOINTS "$api_endpoints" 1 || failed=1
      expect R6_API_SPEC_MASKING "$api_masking" 1 || failed=1
      expect R6_API_SPEC_KEEP_EXISTING "$api_keep" 1 || failed=1
      expect R6_UI_SPEC_QR_FLOW "$ui_qr" 1 || failed=1
      expect R6_PERMISSION_SPEC "$perm_spec" 1 || failed=1
      expect R6_WECHAT_DOC_SYNC "$wx_sync" 1 || failed=1
      local doc_exit=0
      [ "$failed" -eq 0 ] || doc_exit=1
      emit R6_DOC_AUDIT_EXIT "$doc_exit"
      expect R6_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
      return "$failed"
      ;;
    r7)
      local eslint_log="$WORK/r7-pc-eslint.log" pc_build_log="$WORK/r7-pc-build.log"
      local m_eslint_log="$WORK/r7-m-eslint.log" weapp_log="$WORK/r7-weapp-build.log"
      local c_eslint c_pcbuild c_meslint c_weapp
      c_eslint="cd '$PC_DIR' || exit 2; '$NODE' ./node_modules/.bin/eslint src/pages/MerchantManagement.jsx src/utils/settlementForm.js > '$eslint_log' 2>&1; echo \$? > '$WORK/r7-pc-eslint.rc'"
      c_pcbuild="cd '$PC_DIR' || exit 2; TMPDIR='$WORK/tmp' npm run build > '$pc_build_log' 2>&1; echo \$? > '$WORK/r7-pc-build.rc'"
      c_meslint="cd '$MOBILE_DIR' || exit 2; '$NODE' ./node_modules/.bin/eslint src/pages-weapp/settlement-receiver-auth/SettlementReceiverAuth.jsx src/pages-weapp/settlement-receiver-auth/index.tsx src/app.config.ts > '$m_eslint_log' 2>&1; echo \$? > '$WORK/r7-m-eslint.rc'"
      c_weapp="cd '$MOBILE_DIR' || exit 2; TMPDIR='$WORK/tmp' npm run build:weapp > '$weapp_log' 2>&1; echo \$? > '$WORK/r7-weapp-build.rc'"
      heavy_batch "$c_eslint" "$c_pcbuild" "$c_meslint" "$c_weapp" > "$WORK/r7-lock.log" 2>&1 || true

      local eslint_rc pc_eslint_exit=0 errors=0
      eslint_rc="$(rc_of "$WORK/r7-pc-eslint.rc")"
      [ "$eslint_rc" -eq 0 ] || pc_eslint_exit=1
      errors="$(grep -oE '[0-9]+ error' "$eslint_log" 2>/dev/null | tail -n 1 | grep -oE '[0-9]+' || true)"
      [ -n "$errors" ] || errors=0
      emit R7_PC_ESLINT_ERRORS "$errors"
      emit R7_PC_ESLINT_EXIT "$pc_eslint_exit"
      expect R7_PC_ESLINT_ERRORS "$errors" 0 || failed=1
      expect R7_PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# pc eslint failure tail:"
        tail -n 60 "$eslint_log" || true
      fi

      local pc_build_rc pc_build_exit=0 pc_build_index=0
      pc_build_rc="$(rc_of "$WORK/r7-pc-build.rc")"
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      [ -f "$PC_DIR/dist/index.html" ] && pc_build_index=1
      emit R7_PC_BUILD_EXIT "$pc_build_exit"
      emit R7_PC_BUILD_INDEX "$pc_build_index"
      expect R7_PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      expect R7_PC_BUILD_INDEX "$pc_build_index" 1 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then
        echo "# pc build failure tail:"
        tail -n 80 "$pc_build_log" || true
      fi

      local m_eslint_rc m_eslint_exit=0
      m_eslint_rc="$(rc_of "$WORK/r7-m-eslint.rc")"
      [ "$m_eslint_rc" -eq 0 ] || m_eslint_exit=1
      emit R7_MOBILE_ESLINT_EXIT "$m_eslint_exit"
      expect R7_MOBILE_ESLINT_EXIT "$m_eslint_exit" 0 || failed=1
      if [ "$m_eslint_rc" -ne 0 ]; then
        echo "# mobile eslint failure tail:"
        tail -n 80 "$m_eslint_log" || true
      fi

      local weapp_rc weapp_exit=0 weapp_no_raw=0
      weapp_rc="$(rc_of "$WORK/r7-weapp-build.rc")"
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      if [ "$weapp_rc" -eq 0 ] && [ -d "$MOBILE_DIR/dist-weapp" ]; then
        local raw_hits
        raw_hits="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
        if [ -z "$raw_hits" ]; then weapp_no_raw=1; fi
      fi
      emit R7_WEAPP_BUILD_EXIT "$weapp_exit"
      emit R7_WEAPP_NO_RAW_HTML "$weapp_no_raw"
      expect R7_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      expect R7_WEAPP_NO_RAW_HTML "$weapp_no_raw" 1 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# weapp build failure tail:"
        tail -n 100 "$weapp_log" || true
      fi
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: |CHECK:)' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6 r7; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
