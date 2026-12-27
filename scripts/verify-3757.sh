#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3757.sh — evidence runner for #3757
#   商户员工登录点（oid == tid）订单列表可见但详情 404（可见性 org 过滤不一致）
#
# 用法：bash scripts/verify-3757.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3757/R1-merchant-root-visibility.txt
#       商户直属员工（oid == tid）列表/详情/logs/agreement/merchant list 一致 + 跨租户负例
#   r2  docs/evidence/3757/R2-site-isolation-negative.txt
#       网点级隔离 + 空 oid fail-closed + 跨租户 404 + merchant_admin 不回归
#   r3  docs/evidence/3757/R3-regression-build.txt
#       go build ./... + 5 个既有订单可见性/仓库列表测试回归
#   r4  docs/evidence/3757/R4-docs-static.txt
#       核心文档可见性口径同步 + 旧 strict 短语移除静态断言
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3757/plan.md。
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
      echo "usage: bash scripts/verify-3757.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3757.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3757
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty counts only product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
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

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3757}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3757}"
export TMPDIR="${TMPDIR:-$REPO/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
unset TUNELOOP_TEST_ALLOW_SKIP
mkdir -p "$TMPDIR" "$GOCACHE"

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$v" ]; then
    printf 'MISSING\n'
  else
    printf '%s\n' "$v"
  fi
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-merchant-root-visibility.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-site-isolation-negative.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs-static.txt" ;;
  esac
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      local log="$WORK/r1-test.log" rc=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestOrderVisibility3757MerchantRoot$' -count=1 -v ) > "$log" 2>&1 || rc=$?
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      info "r1 go_test_rc=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      grep -oE '(MERCHANT_ROOT_LIST_COUNT|MERCHANT_ROOT_LIST_HAS_BOTH_SITES|MERCHANT_ROOT_DETAIL_A_OK|MERCHANT_ROOT_DETAIL_B_OK|MERCHANT_ROOT_LOGS_OK|MERCHANT_ROOT_AGREEMENT_OK|MERCHANT_ROOT_MERCHANT_LIST_COUNT|MERCHANT_ROOT_OTHER_TENANT_HIDDEN)=[0-9-]+' \
        "$log" > "$tokens_file" || true
      local pair token expected v
      for pair in MERCHANT_ROOT_LIST_COUNT=2 MERCHANT_ROOT_LIST_HAS_BOTH_SITES=1 \
        MERCHANT_ROOT_DETAIL_A_OK=1 MERCHANT_ROOT_DETAIL_B_OK=1 \
        MERCHANT_ROOT_LOGS_OK=1 MERCHANT_ROOT_AGREEMENT_OK=1 \
        MERCHANT_ROOT_MERCHANT_LIST_COUNT=2 MERCHANT_ROOT_OTHER_TENANT_HIDDEN=1; do
        token="${pair%%=*}"; expected="${pair#*=}"
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "$expected" || failed=1
      done
      emit R1_TEST_EXIT "$test_exit"
      expect R1_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r2)
      local log="$WORK/r2-test.log" rc=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestOrderVisibility3757SiteIsolationNegative$' -count=1 -v ) > "$log" 2>&1 || rc=$?
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      info "r2 go_test_rc=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      grep -oE '(SITE_LIST_HAS_OWN_SITE|SITE_LIST_HIDES_OTHER_SITE|SITE_DETAIL_OWN_OK|SITE_DETAIL_CROSS_404|SITE_LOGS_CROSS_404|SITE_AGREEMENT_CROSS_404|EMPTY_ORG_LIST_COUNT|EMPTY_ORG_DETAIL_404|CROSS_TENANT_DETAIL_404|MERCHANT_ADMIN_UNCHANGED)=[0-9-]+' \
        "$log" > "$tokens_file" || true
      local pair token expected v
      for pair in SITE_LIST_HAS_OWN_SITE=1 SITE_LIST_HIDES_OTHER_SITE=1 \
        SITE_DETAIL_OWN_OK=1 SITE_DETAIL_CROSS_404=1 SITE_LOGS_CROSS_404=1 \
        SITE_AGREEMENT_CROSS_404=1 EMPTY_ORG_LIST_COUNT=0 EMPTY_ORG_DETAIL_404=1 \
        CROSS_TENANT_DETAIL_404=1 MERCHANT_ADMIN_UNCHANGED=1; do
        token="${pair%%=*}"; expected="${pair#*=}"
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "$expected" || failed=1
      done
      emit R2_TEST_EXIT "$test_exit"
      expect R2_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r3)
      local build_log="$WORK/r3-build.log" build_rc=0
      ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r3 go_build_rc=$build_rc"

      local reg_log="$WORK/r3-reg.log" reg_rc=0
      ( cd "$REPO/backend" && heavy go test ./handlers \
        -run '^(TestOrderVisibility2621|TestOrderDetailScope3515|TestListWarehouseOrdersOrderPrefix|TestListWarehouseOrdersStatusCSV|TestListWarehouseOrders)$' \
        -count=1 -v ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      local reg_pass=1 name
      for name in TestOrderVisibility2621 TestOrderDetailScope3515 TestListWarehouseOrdersOrderPrefix TestListWarehouseOrdersStatusCSV TestListWarehouseOrders; do
        if ! grep -Fq -- "--- PASS: $name" "$reg_log"; then
          reg_pass=0
          info "r3 missing_pass=$name"
        fi
      done
      info "r3 regression_rc=$reg_rc pass=$reg_pass"
      emit BACKEND_BUILD_EXIT "$build_exit"
      emit BACKEND_REGRESSION_TEST_EXIT "$reg_exit"
      emit BACKEND_REGRESSION_TEST_PASS "$reg_pass"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      expect BACKEND_REGRESSION_TEST_EXIT "$reg_exit" 0 || failed=1
      expect BACKEND_REGRESSION_TEST_PASS "$reg_pass" 1 || failed=1
      if [ "$build_rc" -ne 0 ] || [ "$reg_rc" -ne 0 ]; then
        tail -n 80 "$build_log" "$reg_log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r4)
      local api_doc="docs/spec/api/api.md" perm_doc="docs/spec/permissions.md"
      local merchant_root=0 site_isolation=0 empty_org=0 list_detail=0 perm_scope=0 old_absent=0
      if grep -Fq '商户直属员工' "$api_doc" \
        && grep -Fq 'oid == tid == 商户根组织' "$api_doc" \
        && grep -Fq 'orders.tenant_id = JWT tid' "$api_doc"; then
        merchant_root=1
      fi
      if grep -Fq 'oid != tid' "$api_doc" && grep -Fq 'org_id = JWT oid' "$api_doc"; then
        site_isolation=1
      fi
      if grep -Fq '空 `oid`' "$api_doc" && grep -Fq 'fail-closed（`WHERE 1 = 0`）' "$api_doc"; then
        empty_org=1
      fi
      if grep -Fq '列表与详情共用 `applyOrderVisibilityScope`' "$api_doc" \
        && grep -Fq '列表可见的订单详情不 404' "$api_doc"; then
        list_detail=1
      fi
      if grep -Fq '订单可见性（#3757）' "$perm_doc" \
        && grep -Fq 'orders.tenant_id = tid' "$perm_doc" \
        && grep -Fq 'orders.org_id = oid' "$perm_doc"; then
        perm_scope=1
      fi
      if ! grep -Fq '`site_admin`/`site_member` 仅可见 `tenant_id = JWT tid AND org_id = JWT oid`' "$api_doc"; then
        old_absent=1
      fi
      info "r4 merchant_root=$merchant_root site_isolation=$site_isolation empty_org=$empty_org list_detail=$list_detail perm_scope=$perm_scope old_absent=$old_absent"
      local r4_exit=0
      emit DOC_API_MERCHANT_ROOT_SCOPE "$merchant_root"
      emit DOC_API_SITE_ISOLATION "$site_isolation"
      emit DOC_API_EMPTY_ORG_FAIL_CLOSED "$empty_org"
      emit DOC_API_LIST_DETAIL_CONSISTENCY "$list_detail"
      emit DOC_PERMISSIONS_ORDER_SCOPE "$perm_scope"
      emit DOC_OLD_STRICT_PREDICATE_ABSENT "$old_absent"
      [ "$merchant_root" = "1" ] || failed=1
      [ "$site_isolation" = "1" ] || failed=1
      [ "$empty_org" = "1" ] || failed=1
      [ "$list_detail" = "1" ] || failed=1
      [ "$perm_scope" = "1" ] || failed=1
      [ "$old_absent" = "1" ] || failed=1
      [ "$failed" = "0" ] || r4_exit=1
      emit R4_DOCS_EXIT "$r4_exit"
      expect R4_DOCS_EXIT "$r4_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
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
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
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
