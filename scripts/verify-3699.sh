#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3699.sh — evidence runner for #3699
#   员工订单管理列表显示不稳定 / 触底仅少量增加 / 大量订单不可见
#
# 用法：bash scripts/verify-3699.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3699/R1-backend-status-filter.txt
#       go build ./... + 定向 go test TestListWarehouseOrdersStatusCSV
#   r2  docs/evidence/3699/R2-frontend-pagination-render.txt
#       Node 22 vitest jsdom 真实 render(StaffOrders) 分页/竞态/失败重试
#   r3  docs/evidence/3699/R3-regression-lint.txt
#       Node 22 ESLint（no-undef）+ 既有 #3372/#3476 两个 render 回归
#   r4  docs/evidence/3699/R4-weapp-build.txt
#       Node 22 fresh build:h5 + build:weapp + weapp wxml 原生 HTML 探针
#   r5  docs/evidence/3699/R5-docs-sync.txt
#       api.md / ui.md 核心文档同步 + 端点注册表静态断言
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3699/plan.md。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3699.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3699.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3699
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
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

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() { # tok <tokens-file> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$v" ]; then
    printf 'MISSING\n'
  else
    printf '%s\n' "$v"
  fi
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-status-filter.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-frontend-pagination-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-lint.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-weapp-build.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-sync.txt" ;;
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

collect_tokens() { # collect_tokens <log> <tokens-file> <token...>
  local log="$1" out="$2"; shift 2
  local pattern
  pattern="$(printf '%s|' "$@" | sed 's/|$//')"
  strip_ansi "$log" | grep -oE "(${pattern})=[0-9-]+" > "$out" || true
}

emit_tokens() { # emit_tokens <tokens-file> <token...> ; echoes failures count
  local tokens_file="$1"; shift
  local failed=0 token v
  for token in "$@"; do
    v="$(tok "$tokens_file" "$token")"
    emit "$token" "$v"
    expect "$token" "$v" "${EXPECTED_TOKENS[$token]:-}" || failed=1
  done
  return "$failed"
}

declare -A EXPECTED_TOKENS=(
  [BACKEND_BUILD_EXIT]=0 [BACKEND_STATUS_CSV_TEST_EXIT]=0 [BACKEND_STATUS_CSV_TEST_PASS]=1
  [STAFF_ORDERS_ACTIVE_STATUS_PARAM]=1 [STAFF_ORDERS_INITIAL_PAGE1_REQUESTS]=1
  [STAFF_ORDERS_DAMAGE_STATUS_VISIBLE]=1 [STAFF_ORDERS_ACTIVE_UNIQUE]=45
  [STAFF_ORDERS_COMPLETED_ALL_CHIP]=1 [STAFF_ORDERS_COMPLETED_STATUS_PARAM]=1
  [STAFF_ORDERS_STALE_RACE_LEAK]=0 [STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY]=1
  [STAFF_ORDERS_RENDER_ERRORS]=0 [STAFF_ORDERS_RENDER_TEST_EXIT]=0
  [STAFF_ORDERS_ESLINT_EXIT]=0 [STAFF_ORDERS_ESLINT_UNDEF]=0
  [STAFF_ORDERS_REGRESSION_TESTS]=2 [STAFF_ORDERS_REGRESSION_EXIT]=0
  [STAFF_ORDERS_H5_BUILD_EXIT]=0 [STAFF_ORDERS_WEAPP_BUILD_EXIT]=0
  [STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT]=1 [STAFF_ORDERS_WEAPP_RAW_HTML_COUNT]=0
  [DOC_API_STATUS_CSV]=1 [DOC_UI_STAFF_ORDERS_STATUS]=1 [ENDPOINT_WAREHOUSE_ORDERS_REGISTERED]=1
)

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_rc=$build_rc"

      local test_log="$WORK/r1-test.log" test_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run '^TestListWarehouseOrdersStatusCSV$' -count=1 -v
      ) > "$test_log" 2>&1 || test_rc=$?
      local test_exit=0
      [ "$test_rc" -eq 0 ] || test_exit=1
      local test_pass=0
      if grep -q -- '--- PASS: TestListWarehouseOrdersStatusCSV' "$test_log"; then test_pass=1; fi
      info "r1 status_csv_test_rc=$test_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      emit BACKEND_STATUS_CSV_TEST_EXIT "$test_exit"
      emit BACKEND_STATUS_CSV_TEST_PASS "$test_pass"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      expect BACKEND_STATUS_CSV_TEST_EXIT "$test_exit" 0 || failed=1
      expect BACKEND_STATUS_CSV_TEST_PASS "$test_pass" 1 || failed=1
      if [ "$build_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        tail -n 60 "$build_log" "$test_log" >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r2-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/staff-orders-pagination-3699.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      local tokens=(
        STAFF_ORDERS_ACTIVE_STATUS_PARAM
        STAFF_ORDERS_INITIAL_PAGE1_REQUESTS
        STAFF_ORDERS_DAMAGE_STATUS_VISIBLE
        STAFF_ORDERS_ACTIVE_UNIQUE
        STAFF_ORDERS_COMPLETED_ALL_CHIP
        STAFF_ORDERS_COMPLETED_STATUS_PARAM
        STAFF_ORDERS_STALE_RACE_LEAK
        STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY
        STAFF_ORDERS_RENDER_ERRORS
      )
      collect_tokens "$log" "$tokens_file" "${tokens[@]}"
      emit_tokens "$tokens_file" "${tokens[@]}" || failed=1
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit STAFF_ORDERS_RENDER_TEST_EXIT "$test_exit"
      expect STAFF_ORDERS_RENDER_TEST_EXIT "$test_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local eslint_log="$WORK/r3-eslint.log" eslint_json="$WORK/r3-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/StaffOrders.jsx \
          scripts/page-smoke/staff-orders-pagination-3699.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local no_undef=0
      no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r3 eslint_rc=$eslint_rc no_undef=$no_undef"
      emit STAFF_ORDERS_ESLINT_EXIT "$eslint_exit"
      emit STAFF_ORDERS_ESLINT_UNDEF "$no_undef"
      expect STAFF_ORDERS_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect STAFF_ORDERS_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local reg_a="scripts/page-smoke/scroll-pagination-3372.test.jsx"
      local reg_b="scripts/page-smoke/staff-orders-scrollx-3476.test.jsx"
      local regression_files=0
      [ -f "$MOBILE_DIR/$reg_a" ] && [ -f "$MOBILE_DIR/$reg_b" ] && regression_files=2
      local reg_log="$WORK/r3-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "$reg_a" "$reg_b"
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 regression_rc=$reg_rc"
      emit STAFF_ORDERS_REGRESSION_TESTS "$regression_files"
      emit STAFF_ORDERS_REGRESSION_EXIT "$reg_exit"
      expect STAFF_ORDERS_REGRESSION_TESTS "$regression_files" 2 || failed=1
      expect STAFF_ORDERS_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build_h5_rc=$h5_rc"
      emit STAFF_ORDERS_H5_BUILD_EXIT "$h5_exit"
      expect STAFF_ORDERS_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build_weapp_rc=$weapp_rc"
      emit STAFF_ORDERS_WEAPP_BUILD_EXIT "$weapp_exit"
      expect STAFF_ORDERS_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local page_js=0
      if [ -f "$MOBILE_DIR/dist-weapp/pages-weapp/staff-orders/index.js" ]; then page_js=1; fi
      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r4 weapp_page_js_present=$page_js weapp_raw_html_count=$raw_html_count"
      emit STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT "$page_js"
      emit STAFF_ORDERS_WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT "$page_js" 1 || failed=1
      expect STAFF_ORDERS_WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r5)
      local failed=0 doc_api=0 doc_ui=0 endpoint_ok=0
      if grep -Fq '支持单个状态或逗号分隔多状态' docs/spec/api/api.md && \
         grep -Fq '状态条件同时作用于 `data.total` 与分页 `data.list`' docs/spec/api/api.md && \
         grep -Fq 'updated_at DESC, id DESC' docs/spec/api/api.md; then
        doc_api=1
      fi
      if grep -Fq '「进行中·全部」包含 reserved/paid/pending_shipment/in_transit/shipped/in_lease/expired/returning/pending_damage_response/damage_appealing/deposit_refunding' docs/spec/ui/ui.md && \
         grep -Fq '「已完成」含「全部」子筛，范围 returned/completed/cancelled/transferred' docs/spec/ui/ui.md; then
        doc_ui=1
      fi
      if bash scripts/api-endpoint-check.sh --extract 2>/dev/null | grep -F 'GET /api/warehouse/orders' >/dev/null; then
        endpoint_ok=1
      fi
      info "r5 doc_api=$doc_api doc_ui=$doc_ui endpoint=$endpoint_ok"
      emit DOC_API_STATUS_CSV "$doc_api"
      emit DOC_UI_STAFF_ORDERS_STATUS "$doc_ui"
      emit ENDPOINT_WAREHOUSE_ORDERS_REGISTERED "$endpoint_ok"
      expect DOC_API_STATUS_CSV "$doc_api" 1 || failed=1
      expect DOC_UI_STAFF_ORDERS_STATUS "$doc_ui" 1 || failed=1
      expect ENDPOINT_WAREHOUSE_ORDERS_REGISTERED "$endpoint_ok" 1 || failed=1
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
  for m in r1 r2 r3 r4 r5; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5; do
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
