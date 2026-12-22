#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3700.sh — evidence runner for #3700
#   排除底部系统经典导航栏（Android 三键导航）对自定义 TabBar / 固定底栏的遮挡
#
# 用法：bash scripts/verify-3700.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]
#   r1  docs/evidence/3700/R1-safe-area-render.txt
#       Node 22 vitest jsdom 真实 render：纯函数 computeBottomSafeInset / safeBottomPadding +
#       weapp platform 运行时读取 + BottomNav/PageShell/Home 经典/手势两态 + 静态接线
#   r2  docs/evidence/3700/R2-regression-build.txt
#       Node 22: ESLint（no-undef）+ 安全区新测试与定向 vitest 回归 +
#       fresh build:h5/build:weapp + 构建 CSS 安全区探针 + weapp wxml 原生 HTML 探针
#   r3  docs/evidence/3700/R3-docs-sync.txt
#       ui.md 底部安全区规范 + cases/h5-weapp-differences.md A36 静态契约断言
#   r4  docs/evidence/3700/R4-cart-bottom-bar.txt
#       共享 Cart 底栏/滚动留白安全区（经典 72 / 手势 24）
#   r5  docs/evidence/3700/R5-checkout-batch-bar.txt
#       共享 BatchCheckout 底栏安全区 + 实测 bottom-bar clearance 跟随
#   r6  docs/evidence/3700/R6-detail-bottom-panel.txt
#       weapp Detail 底栏 padding / 悬浮购物车 bottom 安全区 + CTA 可点
#   r7  docs/evidence/3700/R7-profile-edit-sheet.txt
#       weapp Profile 编辑资料底部弹层安全区 + 取消/保存可点
#   r8  docs/evidence/3700/R8-platform-fallback.txt
#       platform getWindowInfo throws → getSystemInfoSync fallback；两者皆 throws → 0
#   all 顺序生成 r1..r8 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3700/plan.md）。
#   * 重命令（vitest/eslint/build）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7|r8) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7 r8); shift ;;
    *)
      echo "usage: bash scripts/verify-3700.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3700.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3700
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp
export TMPDIR="$REPO/tmp"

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
    r1) printf '%s\n' "$OUT_DIR/R1-safe-area-render.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-regression-build.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-docs-sync.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-cart-bottom-bar.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-checkout-batch-bar.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-detail-bottom-panel.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-profile-edit-sheet.txt" ;;
    r8) printf '%s\n' "$OUT_DIR/R8-platform-fallback.txt" ;;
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

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local log="$WORK/r1-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/safe-area-3700.test.jsx
      ) > "$log" 2>&1 || rc=$?
      info "r1 vitest_exit=$rc"
      local tokens_file="$WORK/r1-tokens.txt"
      strip_ansi "$log" | grep -oE '(CLASSIC_NAV_INSET|DIFFERENT_DEVICE_INSET|GESTURE_NAV_ZERO|INVALID_INFO_ZERO|NO_HARDCODED_PIXEL|SAFE_PADDING_HELPER|PLATFORM_WEAPP_INSET|BOTTOMNAV_CLASSIC_PADDING|BOTTOMNAV_GESTURE_PADDING|BOTTOMNAV_TABS_CLICKABLE|PAGESHELL_VAR_CLASSIC|PAGESHELL_VAR_GESTURE|HOME_CART_BOTTOM_CLASSIC|HOME_CART_BOTTOM_GESTURE|HOME_VIEWPORT_EXCLUDES_NAV|NEGATIVE_OLD_LAYOUT_REJECTED)=[0-9-]+' > "$tokens_file" || true
      local tokens=(
        CLASSIC_NAV_INSET
        DIFFERENT_DEVICE_INSET
        GESTURE_NAV_ZERO
        INVALID_INFO_ZERO
        NO_HARDCODED_PIXEL
        SAFE_PADDING_HELPER
        PLATFORM_WEAPP_INSET
        BOTTOMNAV_CLASSIC_PADDING
        BOTTOMNAV_GESTURE_PADDING
        BOTTOMNAV_TABS_CLICKABLE
        PAGESHELL_VAR_CLASSIC
        PAGESHELL_VAR_GESTURE
        HOME_CART_BOTTOM_CLASSIC
        HOME_CART_BOTTOM_GESTURE
        HOME_VIEWPORT_EXCLUDES_NAV
        NEGATIVE_OLD_LAYOUT_REJECTED
      )
      local expected=(48 60 0 0 1 1 48 54 6 1 48 0 144 96 1 1)
      local i token v
      for ((i = 0; i < ${#tokens[@]}; i++)); do
        token="${tokens[$i]}"
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${expected[$i]}" || failed=1
      done
      local render_exit=0
      [ "$rc" -eq 0 ] || render_exit=1
      emit SAFE_AREA_RENDER_EXIT "$render_exit"
      expect SAFE_AREA_RENDER_EXIT "$render_exit" 0 || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0

      local eslint_files=(
        src/utils/safeArea.js
        src/platform/index.weapp.js
        src/platform/browser.js
        src/components/PageShell.jsx
        src/components-weapp/BottomNav.jsx
        src/components/BottomNav.jsx
        src/pages/Cart.jsx
        src/pages/Checkout.jsx
        src/pages-weapp/Detail.jsx
        src/pages-weapp/Home.jsx
        src/pages-weapp/Profile.jsx
        src/pages-weapp/Checkout.jsx
        src/pages-weapp/order-detail/OrderDetail.jsx
        src/pages-weapp/payment/Payment.jsx
        src/pages/TechDetail.jsx
        src/pages/Invoice.jsx
        src/pages/ContentPage.jsx
        src/pages/CreditAssessment.jsx
        src/pages/StaffInstrumentForm.jsx
        src/pages/Payment.jsx
      )
      local mobile_eslint_log="$WORK/r2-mobile-eslint.log" mobile_eslint_json="$WORK/r2-mobile-eslint.json" mobile_eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint -f json -o "$mobile_eslint_json" "${eslint_files[@]}"
      ) > "$mobile_eslint_log" 2>&1 || mobile_eslint_rc=$?
      local mobile_no_undef=0
      mobile_no_undef="$(node -e '
        const fs = require("fs");
        let n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("999"); process.exit(0); }
        console.log(n);
      ' "$mobile_eslint_json" 2>/dev/null || echo 999)"
      local mobile_eslint_exit=0
      [ "$mobile_eslint_rc" -eq 0 ] || mobile_eslint_exit=1
      info "r2 mobile_eslint_rc=$mobile_eslint_rc no_undef=$mobile_no_undef"
      emit MOBILE_ESLINT_EXIT "$mobile_eslint_exit"
      emit MOBILE_ESLINT_UNDEF "$mobile_no_undef"
      expect MOBILE_ESLINT_EXIT "$mobile_eslint_exit" 0 || failed=1
      expect MOBILE_ESLINT_UNDEF "$mobile_no_undef" 0 || failed=1
      if [ "$mobile_eslint_rc" -ne 0 ]; then
        echo "# mobile eslint output tail:" >&2
        strip_ansi "$mobile_eslint_log" | tail -n 40 >&2 || true
      fi

      local reg_log="$WORK/r2-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/safe-area-3700.test.jsx \
          scripts/page-smoke/home-scroll-layout.test.jsx \
          scripts/page-smoke/home-sort.test.jsx \
          scripts/page-smoke/home-default-category-3080.test.jsx \
          scripts/page-smoke/home-list-cache.test.jsx \
          scripts/page-smoke/h5-scroll-contract-3377.test.jsx \
          scripts/page-smoke/scroll-bridge-3372.test.jsx \
          scripts/page-smoke/scroll-prefix-3372.test.jsx \
          scripts/page-smoke/h5-scroll-loss-3375.test.jsx \
          scripts/page-smoke/cart-profile-scroll-3373.test.jsx \
          scripts/page-smoke/checkout-bottom-bar-3371.test.jsx \
          scripts/page-smoke/weapp-profile-badge-3087.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      local reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r2 regression_rc=$reg_rc"
      emit MOBILE_REGRESSION_EXIT "$reg_exit"
      expect MOBILE_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        strip_ansi "$reg_log" | tail -n 120 >&2 || true
      fi

      rm -rf "$MOBILE_DIR/dist-h5" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r2-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:h5
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r2 build:h5 rc=$h5_rc"
      emit MOBILE_H5_BUILD_EXIT "$h5_exit"
      expect MOBILE_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      if [ "$h5_rc" -ne 0 ]; then
        echo "# build:h5 failure tail:" >&2
        tail -n 50 "$h5_log" >&2 || true
      fi

      local weapp_log="$WORK/r2-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r2 build:weapp rc=$weapp_rc"
      emit MOBILE_WEAPP_BUILD_EXIT "$weapp_exit"
      expect MOBILE_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      if [ "$weapp_rc" -ne 0 ]; then
        echo "# build:weapp failure tail:" >&2
        tail -n 50 "$weapp_log" >&2 || true
      fi

      local h5_css_ok=0 weapp_css_ok=0
      if [ -d "$MOBILE_DIR/dist-h5" ] && \
         grep -rq --include='*.css' '\.safe-area-pb' "$MOBILE_DIR/dist-h5" && \
         grep -rq --include='*.css' -- '--safe-area-bottom' "$MOBILE_DIR/dist-h5" && \
         grep -rq --include='*.css' 'safe-area-inset-bottom' "$MOBILE_DIR/dist-h5"; then
        h5_css_ok=1
      fi
      if [ -d "$MOBILE_DIR/dist-weapp" ] && \
         grep -rq --include='*.wxss' '\.safe-area-pb' "$MOBILE_DIR/dist-weapp" && \
         grep -rq --include='*.wxss' -- '--safe-area-bottom' "$MOBILE_DIR/dist-weapp" && \
         grep -rq --include='*.wxss' 'safe-area-inset-bottom' "$MOBILE_DIR/dist-weapp"; then
        weapp_css_ok=1
      fi
      info "r2 h5_safe_area_css=$h5_css_ok weapp_safe_area_css=$weapp_css_ok"
      emit WEAPP_SAFE_AREA_CSS "$weapp_css_ok"
      emit H5_SAFE_AREA_CSS "$h5_css_ok"
      expect WEAPP_SAFE_AREA_CSS "$weapp_css_ok" 1 || failed=1
      expect H5_SAFE_AREA_CSS "$h5_css_ok" 1 || failed=1

      local raw_html_count=0
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r2 weapp_raw_html_count=$raw_html_count"
      emit WEAPP_RAW_HTML_COUNT "$raw_html_count"
      expect WEAPP_RAW_HTML_COUNT "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r3)
      local failed=0
      local ui_ok=1 h5weapp_ok=1 docs_exit=0
      for term in '#3700' '--safe-area-bottom' 'safe-area-inset-bottom' '经典三键导航' '手势导航' '禁止硬编码'; do
        grep -Fq -- "$term" "$REPO/docs/spec/ui/ui.md" || ui_ok=0
      done
      for term in 'A36' '#3700' 'safeArea' 'PageShell'; do
        grep -Fq -- "$term" "$REPO/docs/cases/h5-weapp-differences.md" || h5weapp_ok=0
      done
      [ "$ui_ok" = "1" ] && [ "$h5weapp_ok" = "1" ] || docs_exit=1
      info "r3 ui_ok=$ui_ok h5weapp_ok=$h5weapp_ok docs_exit=$docs_exit"
      emit DOC_UI_SAFE_AREA "$ui_ok"
      emit DOC_H5_WEAPP_SAFE_AREA "$h5weapp_ok"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_UI_SAFE_AREA "$ui_ok" 1 || failed=1
      expect DOC_H5_WEAPP_SAFE_AREA "$h5weapp_ok" 1 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
      return "$failed"
      ;;
    r4|r5|r6|r7|r8)
      if ! ensure_frontend_deps "$MOBILE_DIR"; then return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local failed=0
      local filter="" tokens_csv="" expected_csv="" exit_key="" exit_expected=0
      case "$row" in
        r4)
          filter='#3700 R4'
          tokens_csv="CART_BAR_CLASSIC_TOTAL CART_BAR_GESTURE_TOTAL CART_SCROLL_SAFE_PADDING CART_BAR_VISIBLE_CLICKABLE"
          expected_csv="72 24 1 1"
          exit_key="CART_RENDER_EXIT"
          ;;
        r5)
          filter='#3700 R5'
          tokens_csv="CHECKOUT_BATCH_BAR_CLASSIC_TOTAL CHECKOUT_BATCH_BAR_GESTURE_TOTAL CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR CHECKOUT_BATCH_CTA_VISIBLE"
          expected_csv="72 24 1 1"
          exit_key="CHECKOUT_BATCH_RENDER_EXIT"
          ;;
        r6)
          filter='#3700 R6'
          tokens_csv="DETAIL_PANEL_CLASSIC_PADDING DETAIL_PANEL_GESTURE_PADDING DETAIL_CART_BOTTOM_CLASSIC DETAIL_CTA_CLICKABLE"
          expected_csv="64 16 144 1"
          exit_key="DETAIL_RENDER_EXIT"
          ;;
        r7)
          filter='#3700 R7'
          tokens_csv="EDIT_SHEET_CLASSIC_PADDING EDIT_SHEET_GESTURE_PADDING EDIT_SHEET_ACTIONS_CLICKABLE"
          expected_csv="72 24 1"
          exit_key="EDIT_SHEET_RENDER_EXIT"
          ;;
        r8)
          filter='#3700 R8'
          tokens_csv="PLATFORM_WEAPP_FALLBACK_INSET PLATFORM_WEAPP_BOTH_THROW_ZERO"
          expected_csv="48 0"
          exit_key="PLATFORM_FALLBACK_EXIT"
          ;;
      esac
      local log="$WORK/$row-vitest.log" rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/safe-area-3700.test.jsx -t "$filter"
      ) > "$log" 2>&1 || rc=$?
      info "$row vitest_exit=$rc"
      local tokens_file="$WORK/$row-tokens.txt"
      strip_ansi "$log" | grep -oE '(CART_BAR_CLASSIC_TOTAL|CART_BAR_GESTURE_TOTAL|CART_SCROLL_SAFE_PADDING|CART_BAR_VISIBLE_CLICKABLE|CHECKOUT_BATCH_BAR_CLASSIC_TOTAL|CHECKOUT_BATCH_BAR_GESTURE_TOTAL|CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR|CHECKOUT_BATCH_CTA_VISIBLE|DETAIL_PANEL_CLASSIC_PADDING|DETAIL_PANEL_GESTURE_PADDING|DETAIL_CART_BOTTOM_CLASSIC|DETAIL_CTA_CLICKABLE|EDIT_SHEET_CLASSIC_PADDING|EDIT_SHEET_GESTURE_PADDING|EDIT_SHEET_ACTIONS_CLICKABLE|PLATFORM_WEAPP_FALLBACK_INSET|PLATFORM_WEAPP_BOTH_THROW_ZERO)=[0-9-]+' > "$tokens_file" || true
      local tokens=() expected=() token v i
      read -r -a tokens <<< "$tokens_csv"
      read -r -a expected <<< "$expected_csv"
      for ((i = 0; i < ${#tokens[@]}; i++)); do
        token="${tokens[$i]}"
        v="$(tok "$tokens_file" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${expected[$i]}" || failed=1
      done
      local render_exit=0
      [ "$rc" -eq 0 ] || render_exit=1
      emit "$exit_key" "$render_exit"
      expect "$exit_key" "$render_exit" "$exit_expected" || failed=1
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# $row vitest failure tail:" >&2
        strip_ansi "$log" | tail -n 120 >&2 || true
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
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6 r7 r8; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7 r8; do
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
