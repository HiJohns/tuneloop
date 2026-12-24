#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3718.sh — evidence runner for #3718
#   维修服务详情初始报价合计与加价后合计展示口径统一
#
# 用法：bash scripts/verify-3718.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3718/R1-pc-list-detail-quote-render.txt
#       PC MerchantRepairList 列表列头 + 详情 Modal（Chromium DOM 渲染）
#   r2  docs/evidence/3718/R2-mobile-detail-quote-render.txt
#       vitest render: 移动端详情费用明细初始/拆分/历史/null 物料 + 负例
#   r3  docs/evidence/3718/R3-pc-quote-helper.txt
#       PC 纯函数 repairQuoteTotals（node --test，无 DOM）
#   r4  docs/evidence/3718/R4-regression-builds.txt
#       Node 22: ESLint + 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针 + PC 回归/ESLint/build
#   r5  docs/evidence/3718/R5-docs-sync.txt
#       文档静态契约断言（ui.md/api.md/repair-service.md 同步）
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3718/plan.md）。
#   * 重命令（vitest/eslint/build/chromium）经 heavy-run.sh --scope host 单条持锁。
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
      echo "usage: bash scripts/verify-3718.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3718.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3718
MOBILE_DIR="$REPO/frontend-mobile"
PC_DIR="$REPO/frontend-pc"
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
    r1) printf '%s\n' "$OUT_DIR/R1-pc-list-detail-quote-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-detail-quote-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-quote-helper.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression-builds.txt" ;;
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
  if [ -d "$dir/node_modules" ]; then return 0; fi
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/$(basename "$dir")/node_modules" ]; then
    ln -s "$main/$(basename "$dir")/node_modules" "$dir/node_modules" 2>/dev/null || true
  fi
  [ -d "$dir/node_modules" ]
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r1-pc.log" rc=0
      (
        cd "$REPO" || exit 2
        heavy node scripts/verify-3718-pc.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r1 pc_render_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        PC_LIST_HEADER_QUOTE_TOTAL
        PC_LIST_QUOTE_TOTAL_VISIBLE
        PC_DETAIL_INITIAL_BREAKDOWN
        PC_DETAIL_SPLIT_ADJUST_TOTAL
        PC_DETAIL_LEGACY_ADJUST_TOTAL
        NEGATIVE_BARE_TOTAL_LABEL
        PC_RENDER_FATAL
      )
      local expected=(1 1 1 1 1 1 0)
      local i=0
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${expected[$i]}" || failed=1
        i=$((i + 1))
      done
      local render_exit=0
      [ "$rc" -eq 0 ] || render_exit=1
      emit PC_RENDER_EXIT "$render_exit"
      expect PC_RENDER_EXIT "$render_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# pc render failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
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
          scripts/page-smoke/repair-service-quote-total-3718.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        DETAIL_INITIAL_BREAKDOWN
        DETAIL_SPLIT_ADJUST_TOTAL
        DETAIL_LEGACY_ADJUST_TOTAL
        DETAIL_NULL_MATERIAL_TOTAL
        NEGATIVE_OLD_MISSING_TOTAL_REJECTED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit DETAIL_RENDER_TEST_EXIT "$exit_token"
      expect DETAIL_RENDER_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r3-pc-test.log" rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/repairQuoteTotals-3718.test.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r3 pc_helper_test_exit=$rc"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        PC_HELPER_INITIAL_TOTAL
        PC_HELPER_SPLIT_ADJUST_TOTAL
        PC_HELPER_LEGACY_ADJUST_TOTAL
        PC_HELPER_NO_MATERIAL
        NEGATIVE_NAIVE_LEGACY_REJECTED
      )
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local exit_token=0
      [ "$rc" -eq 0 ] || exit_token=1
      emit PC_HELPER_TEST_EXIT "$exit_token"
      expect PC_HELPER_TEST_EXIT "$exit_token" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# pc helper test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
      fi
      return "$failed"
      ;;
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r4-mobile-eslint.log" eslint_json="$WORK/r4-mobile-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/RepairServiceDetail.jsx src/utils/repairService.js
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
      info "r4 mobile_eslint_rc=$eslint_rc no_undef=$no_undef"
      emit MOBILE_ESLINT_EXIT "$eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$no_undef"
      expect MOBILE_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$no_undef" 0 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then
        echo "# mobile eslint output tail:" >&2
        tail -n 30 "$eslint_log" >&2 || true
      fi

      local regression_files=(
        scripts/page-smoke/repair-service-quote-total-3718.test.jsx
        scripts/page-smoke/repair-service-detail-3657.test.jsx
        scripts/page-smoke/repair-service-detail-3661.test.jsx
        scripts/page-smoke/repair-service-adjust-3622.test.jsx
        scripts/page-smoke/repair-service-adjust-split-3662.test.jsx
        scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx
        scripts/page-smoke/repair-service-complete-photo-3673.test.jsx
        scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx
        scripts/page-smoke/repair-service-return-entry-3689.test.jsx
        scripts/page-smoke/repair-service-3727.test.jsx
      )
      local vitest_log="$WORK/r4-vitest.log" vitest_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js "${regression_files[@]}"
      ) > "$vitest_log" 2>&1 || vitest_rc=$?
      local vitest_exit=0
      [ "$vitest_rc" -eq 0 ] || vitest_exit=1
      info "r4 mobile_regression_rc=$vitest_rc"
      emit MOBILE_REGRESSION_EXIT "$vitest_exit"
      expect MOBILE_REGRESSION_EXIT "$vitest_exit" 0 || failed=1
      if [ "$vitest_rc" -ne 0 ]; then
        echo "# regression vitest failure tail:" >&2
        strip_ansi "$vitest_log" | tail -n 100 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r4-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r4 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 40 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r4-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r4 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 40 "$weapp_log" >&2 || true
      fi

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r4 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1

      local pc_eslint_log="$WORK/r4-pc-eslint.log" pc_eslint_json="$WORK/r4-pc-eslint.json" pc_eslint_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$pc_eslint_json" \
          src/pages/admin/repair/MerchantRepairList.jsx src/utils/repairAccess.js
      ) > "$pc_eslint_log" 2>&1 || pc_eslint_rc=$?
      local pc_no_undef=0
      pc_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
        console.log(n);
      ' "$pc_eslint_json" 2>/dev/null || echo PARSE_ERROR)"
      local pc_eslint_exit=0
      [ "$pc_eslint_rc" -eq 0 ] || pc_eslint_exit=1
      info "r4 pc_eslint_rc=$pc_eslint_rc no_undef=$pc_no_undef"
      emit PC_ESLINT_EXIT "$pc_eslint_exit"
      emit PC_ESLINT_UNDEF "$pc_no_undef"
      expect PC_ESLINT_EXIT "$pc_eslint_exit" 0 || failed=1
      expect PC_ESLINT_UNDEF "$pc_no_undef" 0 || failed=1
      if [ "$pc_eslint_rc" -ne 0 ]; then
        echo "# pc eslint output tail:" >&2
        tail -n 30 "$pc_eslint_log" >&2 || true
      fi

      local pc_reg_log="$WORK/r4-pc-regression.log" pc_reg_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy node --test tests/repairQuoteTotals-3718.test.mjs tests/repairAccess-3656.test.mjs
      ) > "$pc_reg_log" 2>&1 || pc_reg_rc=$?
      info "r4 pc_regression_rc=$pc_reg_rc"
      [ "$pc_reg_rc" -eq 0 ] || { failed=1; echo "# pc regression failure tail:" >&2; strip_ansi "$pc_reg_log" | tail -n 80 >&2 || true; }

      rm -rf "$PC_DIR/dist"
      local pc_build_log="$WORK/r4-pc-build.log" pc_build_rc=0
      (
        cd "$PC_DIR" || exit 2
        heavy npm run build
      ) > "$pc_build_log" 2>&1 || pc_build_rc=$?
      local pc_build_exit=0
      [ "$pc_build_rc" -eq 0 ] || pc_build_exit=1
      info "r4 pc_build_rc=$pc_build_rc"
      emit PC_BUILD_EXIT "$pc_build_exit"
      expect PC_BUILD_EXIT "$pc_build_exit" 0 || failed=1
      if [ "$pc_build_rc" -ne 0 ]; then
        echo "# pc build failure tail:" >&2
        tail -n 40 "$pc_build_log" >&2 || true
      fi
      return "$failed"
      ;;
    r5)
      local failed=0
      local cases="docs/cases/repair-service.md"
      local api="docs/spec/api/api.md"
      local ui="docs/spec/ui/ui.md"

      local ui_ok=0
      if grep -Fq '报价合计（不含物流费）' "$ui" && \
         grep -Fq '报价合计（含物流费）' "$ui" && \
         grep -Fq '新总价（不含物流费）' "$ui" && \
         grep -Fq '加价后合计（含物流费）' "$ui" && \
         grep -Fq '物流费/上门费预估' "$ui" && \
         grep -Fq '列表列头' "$ui"; then
        ui_ok=1
      fi
      local cases_ok=0
      if grep -Fq '报价合计（不含物流费）' "$cases" && \
         grep -Fq '报价合计（含物流费）' "$cases" && \
         grep -Fq '新总价（不含物流费）' "$cases" && \
         grep -Fq '加价后合计（含物流费）' "$cases" && \
         grep -Fq 'quote_repair_cents + quote_material_cents' "$cases" && \
         grep -Fq 'adjusted_quote_cents + quote_material_cents' "$cases" && \
         grep -Fq '加价后工时费' "$cases" && \
         grep -Fq '加价后物料费' "$cases" && \
         grep -Fq '加价后修理费' "$cases" && \
         grep -Fq '新修理费总价' "$cases"; then
        cases_ok=1
      fi
      local api_ok=0
      if grep -Fq 'quote_total_cents = quote_repair_cents + quote_material_cents + quote_logistics_cents' "$api" && \
         grep -Fq '报价合计（不含物流费） = quote_repair_cents + quote_material_cents' "$api" && \
         grep -Fq '新总价（不含物流费） = adjusted_quote_cents + quote_material_cents' "$api" && \
         grep -Fq '加价后合计（含物流费） = 新总价（不含物流费） + quote_logistics_cents' "$api"; then
        api_ok=1
      fi
      local docs_exit=0
      [ "$ui_ok" = "1" ] && [ "$cases_ok" = "1" ] && [ "$api_ok" = "1" ] || docs_exit=1

      emit DOC_UI_QUOTE_TOTAL "$ui_ok"
      emit DOC_CASE_QUOTE_TOTAL "$cases_ok"
      emit DOC_API_QUOTE_TOTAL "$api_ok"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_UI_QUOTE_TOTAL "$ui_ok" 1 || failed=1
      expect DOC_CASE_QUOTE_TOTAL "$cases_ok" 1 || failed=1
      expect DOC_API_QUOTE_TOTAL "$api_ok" 1 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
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
  local m target tmp rc=0 out row_ok
  for m in r1 r2 r3 r4 r5; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    row_ok=0
    if [ -f "$WORK/status-$m" ]; then row_ok="$(cat "$WORK/status-$m")"; fi
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" | grep -v '^RESULT: ' >> "$tmp"
      if [ "$row_ok" = "0" ]; then
        printf 'RESULT: PASS\n' >> "$tmp"
      else
        printf 'RESULT: FAIL\n' >> "$tmp"
        rc=1
      fi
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
  printf '%s\n' "$row_rc" > "$WORK/status-$row"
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
