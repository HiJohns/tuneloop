#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3727.sh — evidence runner for #3727
#   维修服务线术语统一 + 送修方式说明 + return_address 必填快照/共享 AddressSelector + 金额宽容解析
#
# 用法：bash scripts/verify-3727.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]
#   r1  docs/evidence/3727/R1-backend-address-migration.txt
#   r2  docs/evidence/3727/R2-backend-terms-amounts.txt
#   r3  docs/evidence/3727/R3-mobile-render-i18n.txt
#   r4  docs/evidence/3727/R4-mobile-build-weapp.txt
#   r5  docs/evidence/3727/R5-pc-render-build.txt
#   r6  docs/evidence/3727/R6-docs-scope-static.txt
#   r7  docs/evidence/3727/R7-address-selector-checkout.txt
#   all 顺序生成 r1..r7 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3727/plan.md）。
#   * 重命令（go/vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3727.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3727.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3727
MOBILE_DIR="$REPO/frontend-mobile"
PC_DIR="$REPO/frontend-pc"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3727}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3727}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  local dir="$1"
  [ -e "$dir/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -e "$dir/node_modules" ]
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

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-backend-address-migration.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-backend-terms-amounts.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-mobile-render-i18n.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-mobile-build-weapp.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-pc-render-build.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs-scope-static.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-address-selector-checkout.txt" ;;
  esac
}

eslint_undef_count() { # eslint_undef_count <json-file>
  node -e '
    const fs = require("fs");
    let n = 0;
    try {
      const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
    } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
    console.log(n);
  ' "$1" 2>/dev/null || echo PARSE_ERROR
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      go_env
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_exit=$build_rc"
      emit R1_GO_BUILD_EXIT "$build_exit"
      expect R1_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 60 "$build_log" >&2 || true
      fi

      local log="$WORK/r1-address.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestRepairServiceReturnAddress3727$' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      local addr_exit=0
      [ "$rc" -eq 0 ] || addr_exit=1
      info "r1 go_address_test_exit=$rc"
      emit R1_GO_ADDRESS_TEST_EXIT "$addr_exit"
      expect R1_GO_ADDRESS_TEST_EXIT "$addr_exit" 0 || failed=1
      local tf="$WORK/r1-address-tokens.txt"
      strip_ansi "$log" | grep -oE 'T3727_RETURN_ADDR_[A-Z0-9_]+=[0-9-]+' > "$tf" || true
      local t
      for t in T3727_RETURN_ADDR_CREATED T3727_RETURN_ADDR_REQUIRED_REJECTED T3727_RETURN_ADDR_TOO_LONG_REJECTED T3727_RETURN_ADDR_GET_RETURNS T3727_RETURN_ADDR_SNAPSHOT_IMMUTABLE; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$rc" -ne 0 ]; then
        echo "# address test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi

      local dlog="$WORK/r1-migration.log" drc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./database -run '^TestRepair3727_' -count=1 -v
      ) > "$dlog" 2>&1 || drc=$?
      local mig_exit=0
      [ "$drc" -eq 0 ] || mig_exit=1
      info "r1 go_migration_test_exit=$drc"
      emit R1_GO_MIGRATION_TEST_EXIT "$mig_exit"
      expect R1_GO_MIGRATION_TEST_EXIT "$mig_exit" 0 || failed=1
      local dtf="$WORK/r1-migration-tokens.txt"
      strip_ansi "$dlog" | grep -oE 'T3727_MIGRATION_[A-Z0-9_]+=[0-9-]+' > "$dtf" || true
      for t in T3727_MIGRATION_ARTIFACT T3727_MIGRATION_MISSING_DETECTED T3727_MIGRATION_RENAME_PAIRED T3727_MIGRATION_APPLIED_OLD_COMPAT; do
        local v; v="$(tok "$dtf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$drc" -ne 0 ]; then
        echo "# database test failure tail:" >&2
        strip_ansi "$dlog" | tail -n 100 >&2 || true
      fi

      local hlog="$WORK/r1-handler-regression.log" hrc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^(TestRepairService|TestCreateRepairService|TestRepair3656|TestReceive2116|TestStart2116|TestComplete2116|TestAdjust2116|TestListTasks2116|TestDispatch2122|TestSelectTechnician2122|TestListTasks2122|TestGet2125|TestListTasks2128|TestListMerchantRepairServices)' -count=1
      ) > "$hlog" 2>&1 || hrc=$?
      local reg_exit=0
      [ "$hrc" -eq 0 ] || reg_exit=1
      info "r1 go_handler_regression_exit=$hrc"
      emit R1_GO_HANDLER_REGRESSION_EXIT "$reg_exit"
      expect R1_GO_HANDLER_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$hrc" -ne 0 ]; then
        echo "# handler regression failure tail:" >&2
        strip_ansi "$hlog" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      go_env
      local failed=0
      local log="$WORK/r2-terms.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestRepairServiceTermsAndAmounts3727$' -count=1 -v
      ) > "$log" 2>&1 || rc=$?
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      info "r2 go_test_exit=$rc"
      emit R2_GO_TEST_EXIT "$test_exit"
      expect R2_GO_TEST_EXIT "$test_exit" 0 || failed=1
      local tf="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE 'T3727_[A-Z0-9_]+=[0-9-]+' > "$tf" || true
      local t
      for t in T3727_QUOTE_TIMELINE_TERM T3727_PAYMENT_PREPAY_TERM T3727_PAYMENT_SHORTFALL_TERM \
        T3727_SHORTFALL_NOTIFY_TERM T3727_ADDLEG_MESSAGES_UNCHANGED T3727_QUOTE_ZERO_EMPTY_ACCEPTED \
        T3727_QUOTE_NEGATIVE_REJECTED T3727_DISPATCH_ZERO_EMPTY_ACCEPTED T3727_DISPATCH_NEGATIVE_REJECTED \
        T3727_ADDLEG_ZERO_EMPTY_ACCEPTED T3727_ADDLEG_NEGATIVE_REJECTED; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$rc" -ne 0 ]; then
        echo "# terms/amounts test failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local vlog="$WORK/r3-vitest.log" vrc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-3727.test.jsx \
          scripts/page-smoke/shortfall-payment-param-3399.test.jsx
      ) > "$vlog" 2>&1 || vrc=$?
      local vitest_exit=0
      [ "$vrc" -eq 0 ] || vitest_exit=1
      info "r3 vitest_exit=$vrc"
      emit R3_VITEST_EXIT "$vitest_exit"
      expect R3_VITEST_EXIT "$vitest_exit" 0 || failed=1
      local tf="$WORK/r3-tokens.txt"
      strip_ansi "$vlog" | grep -oE 'T3727_[A-Z0-9_]+=[0-9-]+' > "$tf" || true
      local t
      for t in T3727_MOBILE_RENDER_OK T3727_CREATE_NOTICE_TEXT T3727_CREATE_HIGHLIGHT_COLOR \
        T3727_CREATE_HIGHLIGHT_ONLY T3727_CREATE_RETURN_ADDRESS_INLINE T3727_CREATE_RETURN_ADDRESS_REQUIRED \
        T3727_CREATE_RETURN_ADDRESS_PAYLOAD T3727_DETAIL_TERMS_UPDATED T3727_DETAIL_OLD_TERMS_ABSENT \
        T3727_DETAIL_RETURN_ADDRESS_DISPLAY T3727_DETAIL_RETURN_ADDRESS_FALLBACK \
        T3727_DETAIL_RETURN_ADDRESS_UNFILLED T3727_DETAIL_RETURN_ADDRESS_OLD_ABSENT \
        T3727_STAFF_DISPATCH_RETURN_ADDRESS T3727_TECH_WORKBENCH_RETURN_ADDRESS \
        T3727_QUOTE_TERMS_UPDATED T3727_QUOTE_EMPTY_ZERO T3727_QUOTE_NEGATIVE_ALERT \
        T3727_PAYMENT_LABEL_RENDER T3727_I18N_KEYS_PRESENT T3727_CREATE_LINES_263_267; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$vrc" -ne 0 ]; then
        echo "# mobile vitest failure tail:" >&2
        strip_ansi "$vlog" | tail -n 120 >&2 || true
      fi

      local self_log="$WORK/r3-i18n-self.log" self_rc=0
      heavy node scripts/i18n-inventory-build.mjs --self-test > "$self_log" 2>&1 || self_rc=$?
      local self_exit=0
      [ "$self_rc" -eq 0 ] || self_exit=1
      info "r3 i18n_self_test_exit=$self_rc"
      emit R3_I18N_SELF_TEST_EXIT "$self_exit"
      expect R3_I18N_SELF_TEST_EXIT "$self_exit" 0 || failed=1
      if [ "$self_rc" -ne 0 ]; then
        tail -n 30 "$self_log" >&2 || true
      fi

      local ver_log="$WORK/r3-i18n-verify.log" ver_rc=0
      heavy node scripts/i18n-inventory-verify.mjs > "$ver_log" 2>&1 || ver_rc=$?
      local inv_ok=0
      [ "$ver_rc" -eq 0 ] && inv_ok=1
      info "r3 i18n_verify_exit=$ver_rc"
      emit T3727_I18N_INVENTORY_VERIFY "$inv_ok"
      expect T3727_I18N_INVENTORY_VERIFY "$inv_ok" 1 || failed=1
      if [ "$ver_rc" -ne 0 ]; then
        tail -n 30 "$ver_log" >&2 || true
      fi

      local line263 line267
      line263="$(sed -n '263p' frontend-mobile/src/pages/RepairServiceCreate.jsx)"
      line267="$(sed -n '267p' frontend-mobile/src/pages/RepairServiceCreate.jsx)"
      if [ "$line263" = "              <Text style={{ fontSize: 13, color: '#A1A1AA' }}>＋ 录制/选择试奏视频（≤60s）</Text>" ] && \
         [ "$line267" = "              <Text style={{ fontSize: 13, color: '#A1A1AA' }}>＋ 选择试奏视频</Text>" ]; then
        info "CHECK:T3727_CREATE_LINES_263_267=OK"
      else
        echo "CHECK:T3727_CREATE_LINES_263_267=MISMATCH"
        failed=1
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local eslint_log="$WORK/r4-eslint.log" eslint_json="$WORK/r4-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/components/AddressSelector.jsx \
          src/utils/addressFlow.mjs \
          src/pages/RepairServiceCreate.jsx \
          src/pages/RepairServiceDetail.jsx \
          src/components/TechRepairSections.jsx \
          src/pages/Checkout.jsx \
          src/pages-weapp/Checkout.jsx \
          scripts/page-smoke/repair-service-3727.test.jsx \
          scripts/page-smoke/address-selector-3727.test.jsx \
          scripts/page-smoke/repair-service-filepicker-3723.test.jsx \
          scripts/page-smoke/checkout-address-save-2774.test.jsx \
          scripts/page-smoke/checkout-duplicate-address-2979.test.jsx \
          scripts/page-smoke/checkout-bottom-bar-3371.test.jsx \
          scripts/page-smoke/checkout-h5-scroll-3369.test.jsx \
          scripts/page-smoke/checkout-region-3558.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local undef; undef="$(eslint_undef_count "$eslint_json")"
      local eslint_exit=0; [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r4 mobile_eslint_rc=$eslint_rc no_undef=$undef"
      emit T3727_MOBILE_ESLINT_UNDEF "$undef"
      emit R4_MOBILE_ESLINT_EXIT "$eslint_exit"
      expect T3727_MOBILE_ESLINT_UNDEF "$undef" 0 || failed=1
      expect R4_MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# mobile eslint failure tail:" >&2
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local reg_log="$WORK/r4-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/repair-service-detail-3657.test.jsx \
          scripts/page-smoke/repair-service-detail-3661.test.jsx \
          scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx \
          scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx \
          scripts/page-smoke/repair-service-return-entry-3689.test.jsx \
          scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx \
          scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx \
          scripts/page-smoke/repair-service-detail-resume-preserve-h5-3721.test.jsx \
          scripts/page-smoke/repair-service-detail-resume-preserve-weapp-3721.test.jsx \
          scripts/page-smoke/repair-service-filepicker-3723.test.jsx \
          scripts/page-smoke/repair-service-3727.test.jsx \
          scripts/page-smoke/shortfall-payment-param-3399.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0; [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r4 mobile_regression_rc=$reg_rc"
      emit R4_MOBILE_REGRESSION_EXIT "$reg_exit"
      expect R4_MOBILE_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# mobile regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 100 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0; [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build_h5_rc=$h5_rc"
      emit R4_BUILD_H5_EXIT "$h5_exit"
      expect R4_BUILD_H5_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then tail -n 40 "$h5_log" >&2 || true; fi

      local wa_log="$WORK/r4-build-weapp.log" wa_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$wa_log" 2>&1 || wa_rc=$?
      local wa_exit=0; [ "$wa_rc" -eq 0 ] || wa_exit=1
      info "r4 build_weapp_rc=$wa_rc"
      emit R4_BUILD_WEAPP_EXIT "$wa_exit"
      expect R4_BUILD_WEAPP_EXIT "$wa_exit" 0 || failed=1
      if [ "$wa_rc" -ne 0 ]; then tail -n 40 "$wa_log" >&2 || true; fi

      local raw_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_count" ] || raw_count=0
      else
        raw_count=-1
      fi
      local probe_ok=0
      [ "$wa_rc" -eq 0 ] && [ "$raw_count" = "0" ] && probe_ok=1
      info "r4 weapp_raw_html_count=$raw_count"
      emit T3727_WEAPP_RENDER_PROBE "$probe_ok"
      emit T3727_WEAPP_RAW_HTML_COUNT "$raw_count"
      expect T3727_WEAPP_RENDER_PROBE "$probe_ok" 1 || failed=1
      expect T3727_WEAPP_RAW_HTML_COUNT "$raw_count" 0 || failed=1

      local cmd_exit=0
      [ "$failed" -eq 0 ] || cmd_exit=1
      emit R4_CMD_EXIT "$cmd_exit"
      expect R4_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r5)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local pclog="$WORK/r5-pc-render.log" pcrc=0
      heavy node scripts/verify-3727-pc.mjs > "$pclog" 2> "$WORK/r5-pc-render.err" || pcrc=$?
      info "r5 pc_render_exit=$pcrc"
      local tf="$WORK/r5-pc-tokens.txt"
      grep -oE 'T3727_PC_[A-Z0-9_]+=[0-9-]+' "$pclog" > "$tf" || true
      local t
      for t in T3727_PC_DOM_RENDER T3727_PC_LABEL_RENDER T3727_PC_RETURN_ADDRESS_RENDER \
        T3727_PC_RETURN_ADDRESS_FALLBACK T3727_PC_RETURN_ADDRESS_UNFILLED \
        T3727_PC_OLD_ADDRESS_LABEL_ABSENT T3727_PC_SEGMENT_LABEL_UNCHANGED T3727_PC_NO_JS_ERRORS; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$pcrc" -ne 0 ]; then
        echo "# pc render failure:" >&2
        tail -n 80 "$WORK/r5-pc-render.err" >&2 || true
        failed=1
      fi

      local r18log="$WORK/r5-pc-3718.log" r18rc=0
      heavy node scripts/verify-3718-pc.mjs > "$r18log" 2> "$WORK/r5-pc-3718.err" || r18rc=$?
      local r18_exit=0; [ "$r18rc" -eq 0 ] || r18_exit=1
      info "r5 pc_3718_regression_rc=$r18rc"
      emit R5_PC_3718_REGRESSION_EXIT "$r18_exit"
      expect R5_PC_3718_REGRESSION_EXIT "$r18_exit" 0 || failed=1
      if [ "$r18rc" -ne 0 ]; then
        echo "# pc 3718 regression failure:" >&2
        tail -n 60 "$WORK/r5-pc-3718.err" >&2 || true
      fi

      local eslint_log="$WORK/r5-eslint.log" eslint_json="$WORK/r5-eslint.json" eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/admin/repair/MerchantRepairList.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local undef; undef="$(eslint_undef_count "$eslint_json")"
      local eslint_exit=0; [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r5 pc_eslint_rc=$eslint_rc no_undef=$undef"
      emit R5_PC_ESLINT_UNDEF "$undef"
      emit R5_PC_ESLINT_EXIT "$eslint_exit"
      expect R5_PC_ESLINT_UNDEF "$undef" 0 || failed=1
      expect R5_PC_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then tail -n 40 "$eslint_log" >&2 || true; fi

      local build_log="$WORK/r5-pc-build.log" build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0; [ "$build_rc" -eq 0 ] || build_exit=1
      info "r5 pc_build_rc=$build_rc"
      emit R5_PC_BUILD_EXIT "$build_exit"
      expect R5_PC_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then tail -n 40 "$build_log" >&2 || true; fi

      local cmd_exit=0; [ "$failed" -eq 0 ] || cmd_exit=1
      emit R5_CMD_EXIT "$cmd_exit"
      expect R5_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r6)
      local failed=0
      local api=docs/spec/api/api.md ui=docs/spec/ui/ui.md cases=docs/cases/repair-service.md dbdoc=docs/spec/database/database.md zh=frontend-mobile/src/i18n/locales/zh-CN.json
      local v

      v=0
      grep -qF 'return_address' "$api" && grep -qF '请选择返程地址' "$api" && \
        grep -qF '返程地址过长（≤500）' "$api" && grep -qF 'repair.return_address' "$api" && v=1
      emit DOC3727_API_RETURN_FIELD "$v"; expect DOC3727_API_RETURN_FIELD "$v" 1 || failed=1

      v=0
      grep -qF '并归一为 `0`' "$api" && grep -qF '报价金额不正确' "$api" && \
        grep -qF '物流费/上门费金额不正确' "$api" && grep -qF '上门费金额不正确' "$api" && v=1
      emit DOC3727_API_AMOUNT_TOLERANCE "$v"; expect DOC3727_API_AMOUNT_TOLERANCE "$v" 1 || failed=1

      v=0
      grep -qF '物流费/上门费补缴' "$api" && grep -qF '物流费/上门费预估' "$api" && \
        grep -qF '维修单需补缴物流费/上门费' "$api" && grep -qF '实际物流费/上门费超出已付' "$api" && v=1
      emit DOC3727_API_LABEL_TERMS "$v"; expect DOC3727_API_LABEL_TERMS "$v" 1 || failed=1

      v=0
      grep -qF '乐器送修方式*' "$ui" && grep -qF '#C21838' "$ui" && \
        grep -qF '自行送修：支持自送或快递寄送' "$ui" && grep -qF '预约上门：支持预约维修师上门服务' "$ui" && v=1
      emit DOC3727_UI_CREATE_NOTICE "$v"; expect DOC3727_UI_CREATE_NOTICE "$v" 1 || failed=1

      v=0
      grep -qF '返程地址 *' "$ui" && grep -qF '选择返程地址' "$ui" && \
        grep -qF '用于维修完成后的寄回' "$ui" && grep -qF '地址加载失败，请重试' "$ui" && \
        grep -qF '未填写' "$ui" && grep -qF 'done_repair' "$ui" && v=1
      emit DOC3727_UI_RETURN_ADDRESS "$v"; expect DOC3727_UI_RETURN_ADDRESS "$v" 1 || failed=1

      v=0
      grep -qF '共享地址选择器' "$ui" && grep -qF 'AddressSelector' "$ui" && \
        grep -qF '选择收货地址' "$ui" && grep -qF 'autoSelectDefault' "$ui" && v=1
      emit DOC3727_UI_CHECKOUT_SELECTOR "$v"; expect DOC3727_UI_CHECKOUT_SELECTOR "$v" 1 || failed=1

      v=0
      grep -qF '乐器送修方式*' "$cases" && grep -qF 'return_address' "$cases" && \
        grep -qF '请选择返程地址' "$cases" && grep -qF '共享地址选择器' "$cases" && v=1
      emit DOC3727_CASE_RS01 "$v"; expect DOC3727_CASE_RS01 "$v" 1 || failed=1

      v=0
      grep -qF '物流费/上门费预估' "$cases" && grep -qF '返程地址' "$cases" && \
        grep -qF '未填写' "$cases" && grep -qF 'detail.customer.address' "$cases" && v=1
      emit DOC3727_CASE_RS12 "$v"; expect DOC3727_CASE_RS12 "$v" 1 || failed=1

      v=0
      grep -qF "| return_address | varchar(500) | NOT NULL, DEFAULT '' | #3727" "$dbdoc" && v=1
      emit DOC3727_DB_COLUMN "$v"; expect DOC3727_DB_COLUMN "$v" 1 || failed=1

      v=0
      local scope_ok=1
      grep -qF '"物流费": "物流费"' "$zh" || scope_ok=0
      grep -qF "leg_fee: '分段物流费登记'" frontend-mobile/src/pages/RepairServiceDetail.jsx || scope_ok=0
      grep -qF '分段物流费（实填）' frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx || scope_ok=0
      grep -qF '第 %d 段物流费' backend/handlers/repair_service.go || scope_ok=0
      grep -qF '上门费金额不正确' backend/handlers/repair_service.go || scope_ok=0
      grep -qF '当前状态不允许收取上门费' backend/handlers/repair_service.go || scope_ok=0
      grep -qF '添加上门费失败' backend/handlers/repair_service.go || scope_ok=0
      grep -qF '物流公司' frontend-mobile/src/pages/RepairServiceDetail.jsx || scope_ok=0
      grep -qF '物流单号' frontend-mobile/src/pages/RepairServiceDetail.jsx || scope_ok=0
      local doc old_doc_hit
      for doc in "$api" "$ui" "$cases" "$dbdoc"; do
        if grep -qF '上门/发回地址' "$doc" || grep -qF 'service_address' "$doc"; then scope_ok=0; fi
      done
      local base changed forbidden required_f
      base="$(git merge-base origin/develop HEAD 2>/dev/null || true)"
      if [ -n "$base" ]; then
        changed="$(git diff --name-only "$base" HEAD 2>/dev/null || true)"
        for forbidden in \
          frontend-mobile/src/pages-weapp/payment/Payment.jsx \
          frontend-mobile/src/pages/RepairRequestDetail.jsx \
          frontend-mobile/src/pages/RepairQuote.jsx \
          frontend-pc/src/pages/admin/repair/RepairConfigPage.jsx \
          frontend-mobile/src/pages/OrderDetail.jsx \
          frontend-mobile/src/pages/Payment.jsx; do
          printf '%s\n' "$changed" | grep -qxF "$forbidden" && scope_ok=0
        done
        for required_f in \
          frontend-mobile/src/pages/Checkout.jsx \
          frontend-mobile/src/pages-weapp/Checkout.jsx; do
          printf '%s\n' "$changed" | grep -qxF "$required_f" || scope_ok=0
        done
      else
        scope_ok=0
      fi
      [ "$scope_ok" = "1" ] && v=1
      emit T3727_SCOPE_UNCHANGED "$v"; expect T3727_SCOPE_UNCHANGED "$v" 1 || failed=1

      local cmd_exit=0; [ "$failed" -eq 0 ] || cmd_exit=1
      emit R6_CMD_EXIT "$cmd_exit"; expect R6_CMD_EXIT "$cmd_exit" 0 || failed=1
      return "$failed"
      ;;
    r7)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local helper_log="$WORK/r7-helper.log" helper_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy node --test src/utils/addressFlow.test.mjs
      ) > "$helper_log" 2>&1 || helper_rc=$?
      local helper_exit=0; [ "$helper_rc" -eq 0 ] || helper_exit=1
      info "r7 node_test_exit=$helper_rc"
      emit R7_NODE_TEST_EXIT "$helper_exit"
      expect R7_NODE_TEST_EXIT "$helper_exit" 0 || failed=1
      local htf="$WORK/r7-helper-tokens.txt"
      grep -oE 'T3727_ADDRESS_FLOW_HELPER=[0-9-]+' "$helper_log" > "$htf" || true
      local hv; hv="$(tok "$htf" T3727_ADDRESS_FLOW_HELPER)"
      emit T3727_ADDRESS_FLOW_HELPER "$hv"
      expect T3727_ADDRESS_FLOW_HELPER "$hv" 1 || failed=1
      if [ "$helper_rc" -ne 0 ]; then
        echo "# helper test failure tail:" >&2
        tail -n 80 "$helper_log" >&2 || true
      fi

      local vlog="$WORK/r7-vitest.log" vrc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/address-selector-3727.test.jsx \
          scripts/page-smoke/checkout-address-save-2774.test.jsx \
          scripts/page-smoke/checkout-duplicate-address-2979.test.jsx \
          scripts/page-smoke/checkout-bottom-bar-3371.test.jsx \
          scripts/page-smoke/checkout-h5-scroll-3369.test.jsx \
          scripts/page-smoke/checkout-region-3558.test.jsx
      ) > "$vlog" 2>&1 || vrc=$?
      local vitest_exit=0; [ "$vrc" -eq 0 ] || vitest_exit=1
      info "r7 vitest_exit=$vrc"
      emit R7_VITEST_EXIT "$vitest_exit"
      expect R7_VITEST_EXIT "$vitest_exit" 0 || failed=1
      local tf="$WORK/r7-vitest-tokens.txt"
      strip_ansi "$vlog" | grep -oE 'T3727_(SELECTOR|CHECKOUT)_[A-Z0-9_]+=[0-9-]+' > "$tf" || true
      local t
      for t in T3727_SELECTOR_RENDER_OK T3727_SELECTOR_INLINE_UNSELECTED T3727_SELECTOR_INLINE_SELECTED \
        T3727_SELECTOR_MODAL_LIST T3727_SELECTOR_INTERNAL_SCROLL T3727_SELECTOR_DEFAULT_HIGHLIGHT \
        T3727_SELECTOR_CONFIRM_DISABLED T3727_SELECTOR_CONFIRM_BACKFILL T3727_SELECTOR_CANCEL_KEEPS \
        T3727_SELECTOR_ADD_VALIDATE T3727_SELECTOR_CREATE_AUTOSELECT T3727_SELECTOR_DUPLICATE_AUTOSELECT \
        T3727_SELECTOR_ERROR_KEEPS_FORM T3727_SELECTOR_LIST_RETRY T3727_SELECTOR_NO_RAW_HTML \
        T3727_CHECKOUT_DEFAULT_SELECTED T3727_CHECKOUT_SINGLE_ADDRESS T3727_CHECKOUT_BATCH_ADDRESS \
        T3727_CHECKOUT_WEAPP_SINGLE T3727_CHECKOUT_WEAPP_BATCH T3727_CHECKOUT_DELIVERY_FORMAT \
        T3727_CHECKOUT_REGRESSION_FIXED; do
        local v; v="$(tok "$tf" "$t")"
        emit "$t" "$v"
        expect "$t" "$v" 1 || failed=1
      done
      if [ "$vrc" -ne 0 ]; then
        echo "# selector/checkout vitest failure tail:" >&2
        strip_ansi "$vlog" | tail -n 140 >&2 || true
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
