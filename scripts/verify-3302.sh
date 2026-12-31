#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3302.sh — evidence runner for #3302
#   S4 工作场景展示路径盘点与收敛到解析器
#
# 用法：bash scripts/verify-3302.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3302/R1-staff-personnel.txt
#   r2  docs/evidence/3302/R2-staff-workbench.txt
#   r3  docs/evidence/3302/R3-audience-negative.txt
#   r4  docs/evidence/3302/R4-docs-static.txt
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3302/plan.md）。
#   * 重命令（go/node）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3302.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3302.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3302
BACKEND_DIR="$REPO/backend"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$REPO/scripts/go-test-guard.sh"

export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3302}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3302}"
export GIN_MODE=release
unset TUNELOOP_TEST_ALLOW_SKIP

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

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
    r1) printf '%s\n' "$OUT_DIR/R1-staff-personnel.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-staff-workbench.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-audience-negative.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs-static.txt" ;;
  esac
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

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      local test_log="$WORK/r1-go-test.log" test_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers \
        -run 'TestPersonnelDisplayNameViews3302|TestStaffDisplayNameListDetail3302|TestPersonnelNamespaceTenantIsolation3302|TestStaffDisplayNameFallback3302' \
        -count=1 -v ) > "$test_log" 2>&1 || test_rc=$?
      cat "$test_log" >&2 || true
      if ! gtg_verify_log "$test_log" "r1"; then failed=1; fi
      local tokens=(
        R1_PERSONNEL_MERCHANT_ORG_NAME R1_PERSONNEL_SITE_ORG_NAME R1_PERSONNEL_SYSTEM_ORG_NAME
        R1_PERSONNEL_FALLBACK_PERSONAL_NAME R1_STAFF_LIST_ORG_NAME
        R1_STAFF_DETAIL_NAME_IS_PERSONAL R1_STAFF_DETAIL_DISPLAY_NAME_IS_ORG
        R1_MEMBERS_LIST_ORG_NAME R1_NAMESPACE_TARGET_TENANT_ORG_NAME
        R1_NAMESPACE_OTHER_TENANT_ISOLATED
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local cases
      cases="$(grep -cE '^--- PASS: ' "$test_log" 2>/dev/null || true)"
      [ -n "$cases" ] || cases=0
      emit R1_CASES_PASSED "$cases"
      expect R1_CASES_PASSED "$cases" 4 || failed=1
      info "r1 go_test_rc=$test_rc"
      return "$failed"
      ;;
    r2)
      local hlog="$WORK/r2-handlers.log" slog="$WORK/r2-services.log" test_log="$WORK/r2-all.log"
      local hrc=0 src=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers \
        -run 'TestOrderDisplayNameStaff3302|TestRepairWorkerAndServiceTech3302|TestInvoiceAuditActivityProperty3302|TestMerchantAdminDisplayName3302' \
        -count=1 -v ) > "$hlog" 2>&1 || hrc=$?
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./services \
        -run 'TestCollectionReminderDisplayName3302' -count=1 -v ) > "$slog" 2>&1 || src=$?
      cat "$hlog" >&2 || true
      cat "$slog" >&2 || true
      if ! gtg_verify_log "$hlog" "r2-handlers"; then failed=1; fi
      if ! gtg_verify_log "$slog" "r2-services"; then failed=1; fi
      cat "$hlog" "$slog" > "$test_log"
      local tokens=(
        R2_ORDER_LIST_CUSTOMER_ORG R2_ORDER_LOG_OPERATOR_ORG R2_REPAIR_WORKER_ORG
        R2_REPAIR_SERVICE_TECH_ORG R2_INVOICE_CUSTOMER_ORG R2_AUDIT_ACTOR_ORG
        R2_ACTIVITY_OPERATOR_NAME R2_NOTIFICATION_CUSTOMER_ORG
        R2_PROPERTY_SUBMITTER_ORG R2_MERCHANT_ADMIN_ORG
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local cases
      cases="$(grep -cE '^--- PASS: ' "$test_log" 2>/dev/null || true)"
      [ -n "$cases" ] || cases=0
      emit R2_CASES_PASSED "$cases"
      expect R2_CASES_PASSED "$cases" 5 || failed=1
      info "r2 handlers_rc=$hrc services_rc=$src"
      return "$failed"
      ;;
    r3)
      local test_log="$WORK/r3-go-test.log" test_rc=0
      ( cd "$BACKEND_DIR" || exit 2; heavy go test ./handlers \
        -run 'TestNoOrgNicknameFallback3302|TestCustomerAudienceNegative3302|TestTenantIsolation3302' \
        -count=1 -v ) > "$test_log" 2>&1 || test_rc=$?
      cat "$test_log" >&2 || true
      if ! gtg_verify_log "$test_log" "r3"; then failed=1; fi
      local tokens=(
        R3_NO_ORG_NICKNAME_IS_PERSONAL_NAME R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME
        R3_CUSTOMER_ORDER_LOG_IS_PERSONAL_NICKNAME R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME
        R3_CUSTOMER_APPEAL_IS_PERSONAL_NICKNAME R3_CUSTOMER_REPAIR_TECH_IS_PERSONAL_NICKNAME
        R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok "$test_log" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local cases
      cases="$(grep -cE '^--- PASS: ' "$test_log" 2>/dev/null || true)"
      [ -n "$cases" ] || cases=0
      emit R3_CASES_PASSED "$cases"
      expect R3_CASES_PASSED "$cases" 3 || failed=1
      info "r3 go_test_rc=$test_rc"
      return "$failed"
      ;;
    r4)
      local api_section=0
      if grep -q '#3302 展示名字段注册表' docs/spec/api/api.md; then
        local api_line personnel_line
        api_line="$(grep -n '#3302 展示名字段注册表' docs/spec/api/api.md | head -1 | cut -d: -f1)"
        personnel_line="$(grep -n '^### 10.18 人员管理' docs/spec/api/api.md | head -1 | cut -d: -f1)"
        if [ -n "$api_line" ] && [ -n "$personnel_line" ] && [ "$api_line" -lt "$personnel_line" ]; then
          api_section=1
        fi
      fi
      emit R4_API_DISPLAY_SECTION "$api_section"
      expect R4_API_DISPLAY_SECTION "$api_section" 1 || failed=1

      local ui_count ui_annotation=0
      ui_count="$(grep -c '已按解析器（#3299+#3302）' docs/spec/ui/ui.md 2>/dev/null || true)"
      if [ "${ui_count:-0}" -ge 6 ]; then ui_annotation=1; fi
      emit R4_UI_DISPLAY_ANNOTATION "$ui_annotation"
      expect R4_UI_DISPLAY_ANNOTATION "$ui_annotation" 1 || failed=1

      local node_log="$WORK/r4-node.log" node_rc=0 node_pass=0
      if node22_env >/dev/null; then
        ( cd "$REPO" || exit 2; node --test frontend-pc/tests/personnelDisplayName-3302.test.mjs ) > "$node_log" 2>&1 || node_rc=$?
        cat "$node_log" >&2 || true
        local p
        p="$(grep -oE '(^# pass |ℹ pass )[0-9]+' "$node_log" 2>/dev/null | grep -oE '[0-9]+' | tail -n1 || true)"
        [ -n "$p" ] || p=0
        node_pass="$p"
      else
        failed=1
      fi
      local wiring=0
      if [ "$node_rc" -eq 0 ] && [ "$node_pass" -eq 1 ] && \
         grep -q "dataIndex: 'display_name'" frontend-pc/src/pages/StaffManagement.jsx && \
         grep -q "displayName || record.name" frontend-pc/src/pages/StaffManagement.jsx; then
        wiring=1
      fi
      emit R4_PC_COLUMN_WIRING "$wiring"
      expect R4_PC_COLUMN_WIRING "$wiring" 1 || failed=1
      emit R4_CASES_PASSED "$node_pass"
      expect R4_CASES_PASSED "$node_pass" 1 || failed=1

      local self_concat
      self_concat="$(git grep -n 'n := u.Name' -- backend 2>/dev/null | wc -l | tr -d ' ')"
      emit R4_SELF_CONCAT_REMAINING "$self_concat"
      expect R4_SELF_CONCAT_REMAINING "$self_concat" 0 || failed=1

      local helpers
      helpers="$(git grep -c 'loadDisplayNamesByIDs' -- backend/handlers/repair_service.go backend/handlers/api.go 2>/dev/null | awk -F: '{s+=$NF} END{print s+0}')"
      [ -n "$helpers" ] || helpers=0
      emit R4_HELPERS_DELEGATE "$helpers"
      expect R4_HELPERS_DELEGATE "$helpers" 2 || failed=1

      local callsites callsites_ok=0
      callsites="$(git grep -n -E 'loadDisplayNames|ResolveDisplayName' -- 'backend/handlers/*.go' ':(exclude)backend/handlers/*_test.go' 2>/dev/null | wc -l | tr -d ' ')"
      if [ "${callsites:-0}" -ge 15 ]; then callsites_ok=1; fi
      info "r4 resolver_callsites=$callsites"
      emit R4_RESOLVER_CALLSITES_AT_LEAST_15 "$callsites_ok"
      expect R4_RESOLVER_CALLSITES_AT_LEAST_15 "$callsites_ok" 1 || failed=1
      info "r4 node_rc=$node_rc node_pass=$node_pass"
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
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"; then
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
