#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3732.sh — evidence runner for #3732
#   员工订单管理搜索栏样式异常 + 搜索按订单号头部前缀匹配列表
#
# 用法：bash scripts/verify-3732.sh <r1|r2|r3|r4|r5|r6|all> [row ...]
#   r1  docs/evidence/3732/R1-backend-order-prefix.txt
#       go build ./... + 定向 go test TestListWarehouseOrdersOrderPrefix
#   r2  docs/evidence/3732/R2-h5-search-list.txt
#       H5 jsdom render：order_prefix 列表前缀过滤/不跳详情/空值/清空/状态协同
#   r3  docs/evidence/3732/R3-weapp-layout-search.txt
#       weapp jsdom render：搜索栏 inline style 契约 + 按钮前缀请求/不导航/空值
#   r4  docs/evidence/3732/R4-prefix-pagination.txt
#       前缀搜索触底分页：首次单发、3 次请求、45 唯一、0 重复、状态保持
#   r5  docs/evidence/3732/R5-regression-build.txt
#       Node 22 ESLint + 5 文件回归 + fresh build:h5/build:weapp + wxml 探针
#   r6  docs/evidence/3732/R6-docs-static.txt
#       核心文档同步 + 基线红样 + 端点注册静态断言
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3732/plan.md。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6); shift ;;
    *)
      echo "usage: bash scripts/verify-3732.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3732.sh <r1|r2|r3|r4|r5|r6|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3732
MOBILE_DIR="$REPO/frontend-mobile"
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

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-order-prefix.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-h5-search-list.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-weapp-layout-search.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-prefix-pagination.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-regression-build.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-docs-static.txt" ;;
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
  [ -e "$MOBILE_DIR/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -e "$MOBILE_DIR/node_modules" ]
}

run_vitest_filtered() {
  local row="$1" pattern="$2" log="$3"
  local rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx -t "$pattern"
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$WORK/${row}-clean.log"
  return "$rc"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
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
        heavy go test ./handlers -run '^TestListWarehouseOrdersOrderPrefix$' -count=1 -v
      ) > "$test_log" 2>&1 || test_rc=$?
      local test_exit=0
      [ "$test_rc" -eq 0 ] || test_exit=1
      local test_pass=0
      if grep -q -- '--- PASS: TestListWarehouseOrdersOrderPrefix' "$test_log"; then test_pass=1; fi
      info "r1 order_prefix_test_rc=$test_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      emit BACKEND_ORDER_PREFIX_TEST_EXIT "$test_exit"
      emit BACKEND_ORDER_PREFIX_TEST_PASS "$test_pass"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      expect BACKEND_ORDER_PREFIX_TEST_EXIT "$test_exit" 0 || failed=1
      expect BACKEND_ORDER_PREFIX_TEST_PASS "$test_pass" 1 || failed=1
      if [ "$build_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        tail -n 60 "$build_log" "$test_log" >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest_filtered r2 '#3732 H5' "$WORK/r2-vitest.log" || rc=$?
      info "r2 vitest_exit=$rc"
      local log="$WORK/r2-clean.log" tokens_file="$WORK/r2-tokens.txt"
      grep -oE '(H5_PREFIX_REQUEST|H5_PREFIX_RESULTS_FILTERED|H5_ENTER_PREFIX_REQUEST|H5_SEARCH_NO_DETAIL_NAV|H5_EMPTY_NO_SEARCH|H5_CLEAR_RESTORES|H5_STATUS_PREFIX_COMBINED)=[0-9-]+' \
        "$log" > "$tokens_file" || true
      local token v
      for token in H5_PREFIX_REQUEST H5_PREFIX_RESULTS_FILTERED H5_ENTER_PREFIX_REQUEST \
        H5_SEARCH_NO_DETAIL_NAV H5_EMPTY_NO_SEARCH H5_CLEAR_RESTORES H5_STATUS_PREFIX_COMBINED; do
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit H5_VITEST_EXIT "$test_exit"
      expect H5_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest_filtered r3 '#3732 WEAPP' "$WORK/r3-vitest.log" || rc=$?
      info "r3 vitest_exit=$rc"
      local log="$WORK/r3-clean.log" tokens_file="$WORK/r3-tokens.txt"
      grep -oE '(WEAPP_LAYOUT_ROW_CONTRACT|WEAPP_LAYOUT_INPUT_SHRINKABLE|WEAPP_LAYOUT_BUTTON_INTACT|WEAPP_BUTTON_PREFIX_REQUEST|WEAPP_NO_DETAIL_NAV|WEAPP_EMPTY_NO_SEARCH)=[0-9-]+' \
        "$log" > "$tokens_file" || true
      local token v
      for token in WEAPP_LAYOUT_ROW_CONTRACT WEAPP_LAYOUT_INPUT_SHRINKABLE WEAPP_LAYOUT_BUTTON_INTACT \
        WEAPP_BUTTON_PREFIX_REQUEST WEAPP_NO_DETAIL_NAV WEAPP_EMPTY_NO_SEARCH; do
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit WEAPP_VITEST_EXIT "$test_exit"
      expect WEAPP_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local rc=0
      run_vitest_filtered r4 '#3732 PREFIX PAGINATION' "$WORK/r4-vitest.log" || rc=$?
      info "r4 vitest_exit=$rc"
      local log="$WORK/r4-clean.log" tokens_file="$WORK/r4-tokens.txt"
      grep -oE '(PREFIX_PAGINATION_FIRST_REQUESTS|PREFIX_PAGINATION_REQUESTS|PREFIX_PAGINATION_UNIQUE|PREFIX_PAGINATION_DUP|PREFIX_PAGINATION_STATUS_KEPT)=[0-9-]+' \
        "$log" > "$tokens_file" || true
      local token v expected
      for pair in PREFIX_PAGINATION_FIRST_REQUESTS=1 PREFIX_PAGINATION_REQUESTS=3 \
        PREFIX_PAGINATION_UNIQUE=45 PREFIX_PAGINATION_DUP=0 PREFIX_PAGINATION_STATUS_KEPT=1; do
        token="${pair%%=*}"
        expected="${pair#*=}"
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "$expected" || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit PREFIX_PAGINATION_VITEST_EXIT "$test_exit"
      expect PREFIX_PAGINATION_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        tail -n 80 "$log" >&2 || true
        failed=1
      fi
      return "$failed"
      ;;
    r5)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      local eslint_log="$WORK/r5-eslint.log" eslint_json="$WORK/r5-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/StaffOrders.jsx \
          scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx \
          scripts/page-smoke/staff-orders-search-3702.test.jsx
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
      local eslint_no_undef
      eslint_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("999"); process.exit(0); }
        console.log(n);
      ' "$eslint_json" 2>/dev/null || echo 999)"
      local eslint_exit=0
      [ "$eslint_rc" -eq 0 ] || eslint_exit=1
      info "r5 eslint_rc=$eslint_rc no_undef=$eslint_no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$eslint_no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$eslint_no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        tail -n 40 "$eslint_log" >&2 || true
      fi

      local reg_files=(
        scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx
        scripts/page-smoke/staff-orders-search-3702.test.jsx
        scripts/page-smoke/staff-orders-scrollx-3476.test.jsx
        scripts/page-smoke/staff-orders-pagination-3699.test.jsx
        scripts/page-smoke/scroll-pagination-3372.test.jsx
      )
      local reg_count=0 f
      for f in "${reg_files[@]}"; do
        [ -f "$MOBILE_DIR/$f" ] && reg_count=$((reg_count + 1))
      done
      local reg_log="$WORK/r5-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${reg_files[@]}"
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r5 regression_rc=$reg_rc files=$reg_count"
      emit MOBILE_REGRESSION_TESTS "$reg_count"
      emit MOBILE_REGRESSION_EXIT "$reg_exit"
      expect MOBILE_REGRESSION_TESTS "$reg_count" 5 || failed=1
      expect MOBILE_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        strip_ansi "$reg_log" > "$WORK/r5-regression.clean.log"
        tail -n 100 "$WORK/r5-regression.clean.log" >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r5-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r5 build_h5_rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r5-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r5 build_weapp_rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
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
      local flipped_count
      flipped_count="$(grep -cE 'H5_BUTTON_SEARCH_NAV|H5_ENTER_SEARCH_NAV|WEAPP_BUTTON_SEARCH_NAV|order-detail/index\?id=order-3702' \
        "$MOBILE_DIR/scripts/page-smoke/staff-orders-search-3702.test.jsx" 2>/dev/null || true)"
      flipped_count="${flipped_count:-0}"
      local confirm_wired=0
      if grep -Fq "confirmType: 'search'" "$MOBILE_DIR/src/pages/StaffOrders.jsx" \
        && grep -Fq 'onConfirm' "$MOBILE_DIR/src/pages/StaffOrders.jsx"; then
        confirm_wired=1
      fi
      info "r5 weapp_page_js=$page_js raw_html_count=$raw_html_count flipped=$flipped_count confirm_wired=$confirm_wired"
      emit STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT "$page_js"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      emit FLIPPED_3702_DETAIL_NAV "$flipped_count"
      emit WEAPP_CONFIRM_WIRED "$confirm_wired"
      expect STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT "$page_js" 1 || failed=1
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1
      expect FLIPPED_3702_DETAIL_NAV "$flipped_count" 0 || failed=1
      expect WEAPP_CONFIRM_WIRED "$confirm_wired" 1 || failed=1
      return "$failed"
      ;;
    r6)
      local ui_ok=0 api_ok=0 baseline_red=0 endpoint_ok=0
      if grep -Fq '前缀匹配' docs/spec/ui/ui.md \
        && grep -Fq '不跳转详情' docs/spec/ui/ui.md \
        && grep -Fq '清空输入' docs/spec/ui/ui.md \
        && grep -Fq '恢复当前 Tab' docs/spec/ui/ui.md \
        && grep -Fq '可收缩' docs/spec/ui/ui.md \
        && grep -Fq 'box-sizing:border-box' docs/spec/ui/ui.md; then
        ui_ok=1
      fi
      if grep -Fq 'order_prefix' docs/spec/api/api.md \
        && grep -Fq 'keyword' docs/spec/api/api.md \
        && grep -Fq '语义不变' docs/spec/api/api.md; then
        api_ok=1
      fi
      local base
      base="$(git merge-base origin/develop HEAD 2>/dev/null || git rev-parse origin/develop 2>/dev/null || true)"
      if [ -n "$base" ]; then
        git show "$base:docs/spec/ui/ui.md" > "$WORK/ui-base.md" 2>/dev/null || : > "$WORK/ui-base.md"
        if grep -Fq '进入详情' "$WORK/ui-base.md" && ! grep -Fq '前缀匹配' "$WORK/ui-base.md"; then
          baseline_red=1
        fi
      fi
      if bash scripts/api-endpoint-check.sh --extract 2>/dev/null | grep -F 'GET /api/warehouse/orders' >/dev/null; then
        endpoint_ok=1
      fi
      info "r6 ui=$ui_ok api=$api_ok baseline_red=$baseline_red endpoint=$endpoint_ok"
      emit DOC_UI_STAFF_ORDERS_SEARCH "$ui_ok"
      emit DOC_API_ORDER_PREFIX "$api_ok"
      emit DOC_BASELINE_OLD_UI_RED "$baseline_red"
      emit ENDPOINT_WAREHOUSE_ORDERS_REGISTERED "$endpoint_ok"
      expect DOC_UI_STAFF_ORDERS_SEARCH "$ui_ok" 1 || failed=1
      expect DOC_API_ORDER_PREFIX "$api_ok" 1 || failed=1
      expect DOC_BASELINE_OLD_UI_RED "$baseline_red" 1 || failed=1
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
  for m in r1 r2 r3 r4 r5 r6; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6; do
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
