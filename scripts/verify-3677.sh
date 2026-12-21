#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3677.sh — evidence runner for #3677
#   维修服务单列表「已付」与详情支付汇总计入优惠码抵扣
#
# 用法：bash scripts/verify-3677.sh <r1|r2|r3|r4|r5|all> [row ...]
#   r1  docs/evidence/3677/R1-backend-paid-aggregation.txt
#       go build ./... + handlers 定向测试（#3677 聚合 + 既有支付/列表回归）
#   r2  docs/evidence/3677/R2-mobile-detail-payment-render.txt
#       vitest render: 移动端详情优惠三行/legacy + 负例
#   r3  docs/evidence/3677/R3-pc-list-detail-payment-render.txt
#       PC MerchantRepairList 列表已付/优惠抵扣 + 详情 Modal（Chromium DOM 渲染）
#   r4  docs/evidence/3677/R4-regression-builds.txt
#       Node 22: ESLint + 定向 vitest 回归 + fresh build:h5/build:weapp + wxml 探针 + PC build
#   r5  docs/evidence/3677/R5-docs-sync.txt
#       文档静态契约断言（api.md/ui.md/repair-service.md 同步）
#   all 顺序生成 r1..r5 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3677/plan.md）。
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
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3677.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3677.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3677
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

# Test DB defaults (same convention as other repo verify runners).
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
    r1) printf '%s\n' "$OUT_DIR/R1-backend-paid-aggregation.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-mobile-detail-payment-render.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-pc-list-detail-payment-render.txt" ;;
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
  [ -x "$dir/node_modules/.bin/vitest" ] || [ -x "$dir/node_modules/.bin/eslint" ] && return 0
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
      local failed=0
      local build_log="$WORK/r1-build.log" build_rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$build_log" 2>&1 || build_rc=$?
      local build_exit=0
      [ "$build_rc" -eq 0 ] || build_exit=1
      info "r1 go_build_exit=$build_rc"
      emit BACKEND_BUILD_EXIT "$build_exit"
      expect BACKEND_BUILD_EXIT "$build_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then
        echo "# go build failure tail:" >&2
        tail -n 40 "$build_log" >&2 || true
      fi

      local log="$WORK/r1-go.log" rc=0
      (
        cd "$REPO/backend" || exit 2
        heavy go test ./handlers -run 'TestRepairPaidCoupon3677|TestListMerchantRepairServices2129|TestRepairService_PaymentsSummary|TestRepairService_CouponDispatchDeduction_2096|TestRepairService_ShortfallPrepay' -v -count=1
      ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true

      local tests_exit=0
      [ "$rc" -eq 0 ] || tests_exit=1
      emit BACKEND_TESTS_EXIT "$tests_exit"
      expect BACKEND_TESTS_EXIT "$tests_exit" 0 || failed=1

      local tokens=(
        WAIVED_FULL_PAID
        WAIVED_FULL_CASH
        WAIVED_FULL_COUPON
        WAIVED_FULL_DETAIL_MADE
        PARTIAL_PAID
        PARTIAL_CASH
        PARTIAL_COUPON
        PARTIAL_DETAIL_MADE
        SUPPLEMENT_PAID
        SUPPLEMENT_CASH
        SUPPLEMENT_COUPON
        SUPPLEMENT_DETAIL_MADE
        PENDING_SHORTFALL_LIST
        PENDING_SHORTFALL_DETAIL
        UNPAID_PAID
        LIST_DETAIL_SHORTFALL_EQUAL
        NEGATIVE_AMOUNT_ONLY_REJECTED
      )
      local expected=(155000 0 155000 155000 20000 19200 800 20000 5001 4999 2 5001 30000 30000 0 1 1)
      local i=0
      for token in "${tokens[@]}"; do
        local v
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${expected[$i]}" || failed=1
        i=$((i + 1))
      done
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        strip_ansi "$log" | tail -n 100 >&2 || true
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
          scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r2 vitest_exit=$rc"
      local tokens_file="$WORK/r2-tokens.txt"
      strip_ansi "$log" | grep -oE '[A-Z][A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        DETAIL_WAIVED_CASH_ROW
        DETAIL_WAIVED_COUPON_ROW
        DETAIL_WAIVED_TOTAL_ROW
        DETAIL_PARTIAL_ROWS
        DETAIL_SUPPLEMENT_ROWS
        DETAIL_PENDING_SHORTFALL_VISIBLE
        NEGATIVE_WAIVED_NOT_ZERO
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
      local log="$WORK/r3-pc.log" rc=0
      (
        cd "$REPO" || exit 2
        heavy node scripts/verify-3677-pc.mjs
      ) > "$log" 2>&1 || rc=$?
      info "r3 pc_render_exit=$rc"
      local tokens_file="$WORK/r3-tokens.txt"
      strip_ansi "$log" | grep -oE 'PC_[A-Z0-9_]+=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        PC_LIST_WAIVED_TOTAL_VISIBLE
        PC_LIST_WAIVED_COUPON_VISIBLE
        PC_LIST_PARTIAL_VISIBLE
        PC_LIST_SUPPLEMENT_VISIBLE
        PC_LIST_PENDING_SHORTFALL_VISIBLE
        PC_DETAIL_SUMMARY_VISIBLE
        PC_LEGACY_ROW_OK
        PC_RENDER_FATAL
      )
      local expected=(1 1 1 1 1 1 1 0)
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
    r4)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! ensure_frontend_deps "$PC_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_log="$WORK/r4-mobile-eslint.log" eslint_json="$WORK/r4-mobile-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/RepairServiceDetail.jsx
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
        scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx
        scripts/page-smoke/repair-service-detail-3657.test.jsx
        scripts/page-smoke/repair-service-detail-3661.test.jsx
        scripts/page-smoke/repair-service-adjust-3622.test.jsx
        scripts/page-smoke/repair-service-adjust-split-3662.test.jsx
        scripts/page-smoke/repair-service-complete-photo-3673.test.jsx
        scripts/page-smoke/repair-visibility-3656.test.jsx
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
          src/pages/admin/repair/MerchantRepairList.jsx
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

      local api_list=0
      if grep -Fq 'cash_paid_cents, coupon_discount_cents' "$api" && \
         grep -Fq 'paid_cents = Σ(amount + coupon_discount)' "$api" && \
         grep -Fq 'shortfall_cents = Σ(amount)' "$api"; then
        api_list=1
      fi
      local api_detail=0
      if grep -Fq 'payments = {made_cents, cash_paid_cents, coupon_discount_cents, pending_shortfall_cents, refund_cents, records[]}' "$api" && \
         grep -Fq 'made_cents = Σ(amount + coupon_discount)' "$api" && \
         grep -Fq 'pending_shortfall_cents` 与列表 `shortfall_cents` 同源同值' "$api" && \
         grep -Fq 'prepaid_cents` 仍为已付现金合计' "$api"; then
        api_detail=1
      fi
      local ui_breakdown=0
      if grep -Fq '优惠抵扣 ¥X' "$ui" && \
         grep -Fq '实付现金' "$ui" && \
         grep -Fq '已付合计' "$ui" && \
         grep -Fq '优惠码抵扣' "$ui"; then
        ui_breakdown=1
      fi
      local case_coupon=0
      if grep -Fq '实付现金 + 优惠码抵扣' "$cases" && \
         grep -Fq '补缴已支付计入已付' "$cases" && \
         grep -Fq '与 PC 列表 `GET /api/admin/repair-services`' "$cases"; then
        case_coupon=1
      fi
      local docs_exit=0
      [ "$api_list" = "1" ] && [ "$api_detail" = "1" ] && [ "$ui_breakdown" = "1" ] && [ "$case_coupon" = "1" ] || docs_exit=1

      emit DOC_API_LIST_PAID_FIELDS "$api_list"
      emit DOC_API_DETAIL_PAYMENTS_FIELDS "$api_detail"
      emit DOC_UI_PAID_BREAKDOWN "$ui_breakdown"
      emit DOC_CASE_RS12_COUPON "$case_coupon"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_API_LIST_PAID_FIELDS "$api_list" 1 || failed=1
      expect DOC_API_DETAIL_PAYMENTS_FIELDS "$api_detail" 1 || failed=1
      expect DOC_UI_PAID_BREAKDOWN "$ui_breakdown" 1 || failed=1
      expect DOC_CASE_RS12_COUPON "$case_coupon" 1 || failed=1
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
