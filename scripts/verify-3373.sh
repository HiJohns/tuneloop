#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3373.sh — evidence runner for #3373
#   （S1 购物车 / 我的：裁剪根层 + ScrollView 缺 overflowY → H5 内容不可达）
#
# Usage:
#   bash scripts/verify-3373.sh all                 # 生成 R1–R4 四份产物（默认）
#   bash scripts/verify-3373.sh r1                  # 仅重跑购物车渲染用例（调试用）
#   bash scripts/verify-3373.sh r2                  # 仅重跑「我的」渲染用例（调试用）
#   bash scripts/verify-3373.sh r3                  # 仅重跑 lint + 回归 + weapp 中性
#   bash scripts/verify-3373.sh r4                  # 仅重跑静态文档/结构断言
#
# 产物（仓库可见，四份独立，Decision Lock D6）：
#   docs/evidence/3373/R1-cart-h5-scroll.txt
#   docs/evidence/3373/R2-profile-h5-scroll.txt
#   docs/evidence/3373/R3-lint-regression.txt
#   docs/evidence/3373/R4-docs.txt
#
# Token 的唯一来源是 plan 的 `## Evidence Contract`（#3046）：本脚本
# `. scripts/verify-lib.sh`，每份产物首行 `verify_lib_provenance 3373`。
# `all` 先写满四份产物、再调用一次 `verify_lib_finish 3373` 对账，并把同一
# `RESULT:` 行追加到四份产物末尾 —— 避免「先跑的行因兄弟产物未落盘而恒判红」。
#
# 重命令（vitest / eslint）经 host 锁（`OPENCODE_HEAVY_RUN`，默认
# ~/.config/opencode/scripts/heavy-run.sh），锁只覆盖单条命令（AGENTS #2651）。
# 已被外层锁包裹时用 `VERIFY_3373_NO_LOCK=1`。
# =============================================================================
set -uo pipefail

ISSUE=3373
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

EVID="docs/evidence/$ISSUE"
TEST_FILE="scripts/page-smoke/cart-profile-scroll-3373.test.jsx"
CART_JSX="frontend-mobile/src/pages/Cart.jsx"
PROFILE_JSX="frontend-mobile/src/pages/Profile.jsx"
WEAPP_PROFILE="frontend-mobile/src/pages-weapp/Profile.jsx"
UI_DOC="docs/spec/ui/ui.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

R1_ART="$EVID/R1-cart-h5-scroll.txt"
R2_ART="$EVID/R2-profile-h5-scroll.txt"
R3_ART="$EVID/R3-lint-regression.txt"
R4_ART="$EVID/R4-docs.txt"

# R3：必须全绿且文件未被改动的既有回归用例（本单不修改）。
REGRESSION_FILES=(
  scripts/page-smoke/cart-checkbox-2616.test.jsx
  scripts/page-smoke/cart-didshow-rented-3109.test.jsx
  scripts/page-smoke/cart-empty-state-3073.test.jsx
  scripts/page-smoke/cart-header-2616.test.jsx
  scripts/page-smoke/cart-item-nav-2963.test.jsx
  scripts/page-smoke/cart-rented-out-label-2735.test.jsx
  scripts/page-smoke/cart-reshow-h5-3109.test.jsx
  scripts/page-smoke/checkout-selection-3108.test.jsx
  scripts/page-smoke/staff-cart-2962.test.jsx
  scripts/page-smoke/invite-merge-badge-3087.test.jsx
  scripts/page-smoke/profile-identity-badge-2502.test.jsx
)

# Taro v4 requires Node 22 for frontend-mobile (AGENTS.md「Node.js 版本要求」).
NODE22_BIN="${NODE22_BIN:-$HOME/.nvm/versions/node/v22.23.5/bin}"
[ -d "$NODE22_BIN" ] && export PATH="$NODE22_BIN:$PATH"

HEAVY="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() { # one host lock per heavy command (#135 / AGENTS #2651)
  if [ "${VERIFY_3373_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY" ]; then
    "$@"
  else
    bash "$HEAVY" -- "$@"
  fi
}

WORK="$(mktemp -d "$REPO_ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BASE_REF="${BASE_REF:-$(git merge-base HEAD origin/develop 2>/dev/null || git rev-parse HEAD^)}"
CHANGED="$(git diff --name-only "$BASE_REF"..HEAD 2>/dev/null || true)"

# token_of <log> <NAME> — last numeric value of NAME=<n> in the log, empty when absent.
token_of() {
  local file="$1" name="$2"
  [ -r "$file" ] || return 0
  grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | cut -d= -f2 | tail -1 || true
}

# emit_token <log> <NAME> — emit the observed value, or 0 when the token is absent
# (a missing token must show up as VALUE_MISMATCH, never as a silent omission).
emit_token() {
  local file="$1" name="$2" value
  value="$(token_of "$file" "$name")"
  printf '%s=%s\n' "$name" "${value:-0}"
}

# diff_lines <path> — added/removed lines for one path across the fix range.
diff_lines() {
  local path="$1"
  git diff -U0 "$BASE_REF"..HEAD -- "$path" 2>/dev/null | grep -E '^[+-]' | grep -vE '^(\+\+\+|---)' || true
}

run_vitest() { # <log> <test file...>
  local log="$1"; shift
  heavy bash -c 'cd frontend-mobile && npx vitest run --config vitest.config.js "$@"' _ "$@" > "$log" 2>&1
}

# ---------------------------------------------------------------------------
# R1 / R2 / R3-weapp: one vitest invocation drives the shared render contract.
# ---------------------------------------------------------------------------
VITEST_LOG="$WORK/vitest-single.log"
VITEST_RC=1
run_r1_r2() {
  run_vitest "$VITEST_LOG" "$TEST_FILE"
  VITEST_RC=$?
  {
    verify_lib_provenance "$ISSUE"
    emit_token "$VITEST_LOG" R1_SCROLL_PRESENT
    emit_token "$VITEST_LOG" R1_OVERFLOW_AUTO
    emit_token "$VITEST_LOG" R1_FLEX_BASIS_0
    emit_token "$VITEST_LOG" R1_MIN_HEIGHT_0
    emit_token "$VITEST_LOG" R1_PADDING_KEPT
    emit_token "$VITEST_LOG" R1_ROOT_BOUNDED
    emit_token "$VITEST_LOG" R1_LAST_ITEM_IN_SCROLL
    emit_token "$VITEST_LOG" R1_LAST_ITEM_CLICKABLE
    emit_token "$VITEST_LOG" R1_BAR_OUTSIDE_SCROLL
    emit_token "$VITEST_LOG" R1_NOT_ON_ROOT
    emit_token "$VITEST_LOG" R1_NO_OVERFLOW_RED
    emit_token "$VITEST_LOG" R1_NO_MIN_HEIGHT_RED
  } > "$R1_ART"
  {
    verify_lib_provenance "$ISSUE"
    emit_token "$VITEST_LOG" R2_SCROLL_PRESENT
    emit_token "$VITEST_LOG" R2_OVERFLOW_AUTO
    emit_token "$VITEST_LOG" R2_FLEX_BASIS_0
    emit_token "$VITEST_LOG" R2_MIN_HEIGHT_0
    emit_token "$VITEST_LOG" R2_PADDING_KEPT
    emit_token "$VITEST_LOG" R2_ABOUT_IN_SCROLL
    emit_token "$VITEST_LOG" R2_VERSION_IN_SCROLL
    emit_token "$VITEST_LOG" R2_ABOUT_CLICKABLE
    emit_token "$VITEST_LOG" R2_BOTTOMNAV_OUTSIDE
    emit_token "$VITEST_LOG" R2_NO_OVERFLOW_RED
    emit_token "$VITEST_LOG" R2_NO_MIN_HEIGHT_RED
  } > "$R2_ART"
}

# ---------------------------------------------------------------------------
# R3: eslint(no-undef) + 11 existing suites unchanged & green + weapp neutrality.
# ---------------------------------------------------------------------------
ESLINT_LOG="$WORK/eslint.log"
REGRESSION_LOG="$WORK/vitest-regression.log"
ESLINT_RC=1
REGRESSION_RC=1
REGRESSION_FOUND=0
run_r3() {
  ( cd frontend-mobile && heavy npx eslint src/pages/Cart.jsx src/pages/Profile.jsx ) > "$ESLINT_LOG" 2>&1
  ESLINT_RC=$?

  local present=()
  local f
  for f in "${REGRESSION_FILES[@]}"; do
    [ -f "frontend-mobile/$f" ] && present+=("$f")
  done
  REGRESSION_FOUND="${#present[@]}"

  run_vitest "$REGRESSION_LOG" "${present[@]}"
  REGRESSION_RC=$?

  local no_undef="" unchanged=1 weapp_untouched=1 shell_exit=1
  no_undef="$(grep -c 'no-undef' "$ESLINT_LOG" 2>/dev/null || true)"
  [ -n "$no_undef" ] || no_undef=0

  for f in "${REGRESSION_FILES[@]}"; do
    printf '%s\n' "$CHANGED" | grep -qxF "frontend-mobile/$f" && unchanged=0
  done
  printf '%s\n' "$CHANGED" | grep -q '^frontend-mobile/src/pages-weapp/' && weapp_untouched=0

  # The weapp shell case lives in the same vitest file as R1/R2: it can only be
  # green when that whole run is green (conservative on purpose).
  [ "${VITEST_RC:-1}" = "0" ] && shell_exit=0

  {
    verify_lib_provenance "$ISSUE"
    printf 'R3_ESLINT_EXIT=%s\n' "$ESLINT_RC"
    printf 'R3_ESLINT_NOUNDEF=%s\n' "$no_undef"
    printf 'R3_REGRESSION_FILES=%s\n' "$REGRESSION_FOUND"
    printf 'R3_REGRESSION_EXIT=%s\n' "$REGRESSION_RC"
    printf 'R3_REGRESSION_UNCHANGED=%s\n' "$unchanged"
    printf 'R3_WEAPP_COPY_UNTOUCHED=%s\n' "$weapp_untouched"
    printf 'R3_WEAPP_SHELL_EXIT=%s\n' "$shell_exit"
    emit_token "$VITEST_LOG" R3_WEAPP_SHELL_RENDERED
  } > "$R3_ART"
  printf '%s\n' "-- eslint ($ESLINT_RC) --" >> "$R3_ART"
  tail -20 "$ESLINT_LOG" >> "$R3_ART" 2>/dev/null || true
  printf '%s\n' "-- regression ($REGRESSION_RC) --" >> "$R3_ART"
  grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$REGRESSION_LOG" >> "$R3_ART" 2>/dev/null || true
  printf '%s\n' "-- single-run ($VITEST_RC) --" >> "$R3_ART"
  grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$VITEST_LOG" >> "$R3_ART" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# R4: spec/diff registration + structure not rolled back (static evidence).
# ---------------------------------------------------------------------------
run_r4() {
  local contract_line doc_contract=0 doc_reason=0 doc_family=0 s7_row=0 s7_last=0
  local scrolly_kept=1 showscrollbar_kept=1 weapp_kept=1

  contract_line="$(grep -F '内部滚动容器显式可滚动契约' "$UI_DOC" 2>/dev/null | head -1 || true)"
  [ -n "$contract_line" ] && doc_contract=1
  if printf '%s' "$contract_line" | grep -q 'taro-shim' \
    && printf '%s' "$contract_line" | grep -q 'div' \
    && printf '%s' "$contract_line" | grep -q 'scrollY' \
    && printf '%s' "$contract_line" | grep -q 'minHeight'; then
    doc_reason=1
  fi
  printf '%s' "$contract_line" | grep -q '#3370' && doc_family=1

  if grep -qF '## 7. 内部滚动容器' "$DIFF_DOC" 2>/dev/null; then
    grep -qF '| 滚动原语 |' "$DIFF_DOC" && grep -qF '| 必要写法 |' "$DIFF_DOC" \
      && grep -qF '| 用户可见结果 |' "$DIFF_DOC" && s7_row=1
    local last_h2
    last_h2="$(grep -n '^## ' "$DIFF_DOC" | tail -1 || true)"
    case "$last_h2" in *'7. 内部滚动容器'*) s7_last=1 ;; esac
  fi

  # A25（§2 的 A 行表格，由 #3369 认领）不得出现表格行增删。只判定以 `|` 开头的
  # 表格行，散文里提到「A25 由 #3369 认领」不算改动该条。
  local a25_untouched=1
  if diff_lines "$DIFF_DOC" | grep -qE '^[+-]\|.*A25'; then
    a25_untouched=0
  fi

  local f
  for f in "$CART_JSX" "$PROFILE_JSX"; do
    grep -q 'scrollY' "$f" || scrolly_kept=0
    grep -qF 'showScrollbar={false}' "$f" || showscrollbar_kept=0
  done

  grep -qF "flex: '1 1 0%'" "$WEAPP_PROFILE" || weapp_kept=0
  grep -qE 'minHeight: 0' "$WEAPP_PROFILE" || weapp_kept=0
  grep -qE 'overflowY:' "$WEAPP_PROFILE" || weapp_kept=0

  {
    verify_lib_provenance "$ISSUE"
    printf 'R4_UI_DOC_CONTRACT=%s\n' "$doc_contract"
    printf 'R4_UI_DOC_REASON=%s\n' "$doc_reason"
    printf 'R4_UI_DOC_FAMILY=%s\n' "$doc_family"
    printf 'R4_H5WEAPP_S7_ROW=%s\n' "$s7_row"
    printf 'R4_H5WEAPP_S7_LAST=%s\n' "$s7_last"
    printf 'R4_A25_UNTOUCHED=%s\n' "$a25_untouched"
    printf 'R4_SCROLLY_KEPT=%s\n' "$scrolly_kept"
    printf 'R4_SHOWSCROLLBAR_KEPT=%s\n' "$showscrollbar_kept"
    printf 'R4_WEAPP_PROFILE_SCROLL_KEPT=%s\n' "$weapp_kept"
  } > "$R4_ART"
}

artifacts() { echo "$R1_ART $R2_ART $R3_ART $R4_ART"; }

finish_all() { # reconcile once, then stamp the same RESULT line into every artifact
  local out rc verdict f
  out="$(verify_lib_finish "$ISSUE" 2>&1)"
  rc=$?
  printf '%s\n' "$out"
  verdict="FAIL"
  [ "$rc" = "0" ] && verdict="PASS"
  for f in $(artifacts); do
    [ -f "$f" ] && printf 'RESULT: %s\n' "$verdict" >> "$f"
  done
  return "$rc"
}

MODE="${1:-all}"
mkdir -p "$EVID"

case "$MODE" in
  all)
    run_r1_r2
    run_r3
    run_r4
    finish_all
    exit $?
    ;;
  r1|r2)
    run_r1_r2
    cat "$R1_ART" "$R2_ART"
    finish_all
    exit $?
    ;;
  r3)
    run_r3
    cat "$R3_ART"
    finish_all
    exit $?
    ;;
  r4)
    run_r4
    cat "$R4_ART"
    finish_all
    exit $?
    ;;
  *)
    echo "Usage: $0 {all|r1|r2|r3|r4}" >&2
    exit 2
    ;;
esac
