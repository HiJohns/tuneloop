#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3377.sh — evidence runner for #3377
#   S5 会员中心 / 注册 / 发票：定高 ScrollView 缺 overflowY（H5/weapp 行为不等价）
#
# 用法：
#   bash scripts/verify-3377.sh r1   # 会员中心：滚动契约 + 底部手册可达可点 + 等价容器负例
#   bash scripts/verify-3377.sh r2   # 注册：滚动契约 + 最底部输入/提交 + 既有 2 用例零改动回归
#   bash scripts/verify-3377.sh r3   # 发票：两个 Tab 滚动契约 + 底条在容器外 + 两条负例
#   bash scripts/verify-3377.sh r4   # weapp 中性（diff 作用域）+ 产品文件恰 3 个
#   bash scripts/verify-3377.sh r5   # 变更文件 ESLint（no-undef / 解析错误）
#   bash scripts/verify-3377.sh r6   # ui.md §2.1a 与 h5-weapp-differences §2 口径
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3377），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（vitest / eslint）经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * 修前形态一律取自不可变对象（fix commit 的 merge-base），不用当前文件反推。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3377
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
MC_SRC="frontend-mobile/src/pages/MembershipCenter.jsx"
REG_SRC="frontend-mobile/src/pages/Register.jsx"
INV_SRC="frontend-mobile/src/pages/Invoice.jsx"
NEW_TEST="frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx"
SMOKE_DIR="frontend-mobile/scripts/page-smoke"
UI_SPEC="docs/spec/ui/ui.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

WORK="$REPO/tmp/verify-$ISSUE"
mkdir -p "$WORK" 2>/dev/null || true

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# 代码 fix 提交（不可变历史对象；不依赖 HEAD 是否已含 evidence 提交）。
# #3434: fix commit is an immutable pin；禁止由历史反推。
FIX_COMMIT_PIN="0815726a8a4d3b8f992177362abc2207726f9525"
FIX_COMMIT="$FIX_COMMIT_PIN"
git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }
SCOPE_BASE="${SCOPE_BASE:-$(git merge-base origin/develop "$FIX_COMMIT" 2>/dev/null || true)}"
[ -n "$SCOPE_BASE" ] || { echo "ERROR: cannot resolve merge-base with origin/develop" >&2; exit 2; }

# Node 22（Taro v4 / Vite 工具链在 Node 22 下验证过）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand" && break
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"

heavy() { # heavy <timeout> <cmd...>  — host-level lock (lock-dir.sh default)
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

# tok TOKEN <output> — last NAME=VALUE occurrence in the test output.
tok() {
  local name="$1" out="$2"
  printf '%s\n' "$out" | grep -oE "(^|[^A-Za-z0-9_])$name=[0-9]+" | tail -1 | sed -E "s/.*$name=//"
}

run_vitest() { # run_vitest <timeout> <vitest args...>  — args are repo-relative test paths
  local tmo="$1" out rc arg
  shift
  local args=()
  for arg in "$@"; do
    case "$arg" in
      frontend-mobile/*) args+=("${arg#frontend-mobile/}") ;;
      *) args+=("$arg") ;;
    esac
  done
  out="$(cd frontend-mobile && heavy "$tmo" \
    node_modules/.bin/vitest run --config vitest.config.js "${args[@]}" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|Test Files|Tests ' || true
  printf '%s\n' "$out"
  printf 'VITEST_EXIT_RAW=%s\n' "$rc"
  printf '%s' "$rc" > "$WORK/last-vitest-rc"
}

last_vitest_rc() { cat "$WORK/last-vitest-rc" 2>/dev/null || echo 1; }

# ---------------------------------------------------------------------------
# R1 — 会员中心：根定高容器滚动契约 + 底部手册可达可点 + 等价容器负例
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nscope_base=%s\n' "$FIX_COMMIT" "$SCOPE_BASE"

  local out
  out="$(run_vitest 1800 "$NEW_TEST" -t '#3377-MEMBERSHIP' --reporter=verbose)"
  local rc; rc="$(last_vitest_rc)"

  want MEMBERSHIP_SCROLL_PRESENT 1 "$(tok MEMBERSHIP_SCROLL_PRESENT "$out")"
  want MEMBERSHIP_OVERFLOW_AUTO 1 "$(tok MEMBERSHIP_OVERFLOW_AUTO "$out")"
  want MEMBERSHIP_ROOT_CONTAINER 1 "$(tok MEMBERSHIP_ROOT_CONTAINER "$out")"
  want MEMBERSHIP_HSCREEN_KEPT 1 "$(tok MEMBERSHIP_HSCREEN_KEPT "$out")"
  want MEMBERSHIP_BG_KEPT 1 "$(tok MEMBERSHIP_BG_KEPT "$out")"
  want MEMBERSHIP_PROMO_BTN_IN_SCROLL 1 "$(tok MEMBERSHIP_PROMO_BTN_IN_SCROLL "$out")"
  want MEMBERSHIP_BOTTOM_CARD_IN_SCROLL 1 "$(tok MEMBERSHIP_BOTTOM_CARD_IN_SCROLL "$out")"
  want MEMBERSHIP_HANDBOOK_CLICKABLE 1 "$(tok MEMBERSHIP_HANDBOOK_CLICKABLE "$out")"
  want MEMBERSHIP_NO_OVERFLOW_RED 1 "$(tok MEMBERSHIP_NO_OVERFLOW_RED "$out")"
  want MEMBERSHIP_CASES_PASS 2 "$(tok MEMBERSHIP_CASES_PASS "$out")"
  want MEMBERSHIP_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — 注册：根定高容器滚动契约 + 底部输入/提交 + 既有 2 用例零改动且全绿
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nscope_base=%s\n' "$FIX_COMMIT" "$SCOPE_BASE"

  local out
  out="$(run_vitest 1800 "$NEW_TEST" -t '#3377-REGISTER' --reporter=verbose)"
  local rc; rc="$(last_vitest_rc)"

  want REGISTER_SCROLL_PRESENT 1 "$(tok REGISTER_SCROLL_PRESENT "$out")"
  want REGISTER_OVERFLOW_AUTO 1 "$(tok REGISTER_OVERFLOW_AUTO "$out")"
  want REGISTER_ROOT_CONTAINER 1 "$(tok REGISTER_ROOT_CONTAINER "$out")"
  want REGISTER_HSCREEN_KEPT 1 "$(tok REGISTER_HSCREEN_KEPT "$out")"
  want REGISTER_BOTTOM_INPUT_IN_SCROLL 1 "$(tok REGISTER_BOTTOM_INPUT_IN_SCROLL "$out")"
  want REGISTER_BOTTOM_INPUT_EDITABLE 1 "$(tok REGISTER_BOTTOM_INPUT_EDITABLE "$out")"
  want REGISTER_SUBMIT_IN_SCROLL 1 "$(tok REGISTER_SUBMIT_IN_SCROLL "$out")"
  want REGISTER_SUBMIT_CLICKABLE 1 "$(tok REGISTER_SUBMIT_CLICKABLE "$out")"
  want REGISTER_NO_OVERFLOW_RED 1 "$(tok REGISTER_NO_OVERFLOW_RED "$out")"
  want REGISTER_CASES_PASS 2 "$(tok REGISTER_CASES_PASS "$out")"
  want REGISTER_EXIT 0 "$rc"

  # 既有 2 个 Register 用例：存在 + 全绿 + 本单零改动
  local existing=(
    "$SMOKE_DIR/register-address-3313.test.jsx"
    "$SMOKE_DIR/second-doc-retired-3162.test.jsx"
  )
  local found=0 rel
  for rel in "${existing[@]}"; do
    if [ -f "$REPO/$rel" ]; then found=$((found + 1)); else fail "missing smoke file: $rel"; fi
  done
  want REGISTER_EXISTING_FILES 2 "$found"

  local reg_out reg_rc
  reg_out="$(run_vitest 1800 "${existing[@]#frontend-mobile/}" --reporter=verbose)"
  reg_rc="$(last_vitest_rc)"
  printf '%s\n' "$reg_out" | grep -E 'Test Files|Tests ' || true
  want REGISTER_EXISTING_EXIT 0 "$reg_rc"

  local touched=0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case " ${existing[*]} " in
      *" $rel "*) touched=$((touched + 1)) ;;
    esac
  done <<< "$(git diff --name-only "$SCOPE_BASE" "$FIX_COMMIT" -- "$SMOKE_DIR" || true)"
  want REGISTER_EXISTING_UNCHANGED 1 "$([ "$touched" = "0" ] && echo 1 || echo 0)"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — 发票：两个 Tab 滚动契约 + 列表项可点 + 底条在容器外 + 两条负例
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nscope_base=%s\n' "$FIX_COMMIT" "$SCOPE_BASE"

  local out
  out="$(run_vitest 1800 "$NEW_TEST" -t '#3377-INVOICE' --reporter=verbose)"
  local rc; rc="$(last_vitest_rc)"

  want INVOICE_ELIGIBLE_PRESENT 1 "$(tok INVOICE_ELIGIBLE_PRESENT "$out")"
  want INVOICE_ELIGIBLE_OVERFLOW_AUTO 1 "$(tok INVOICE_ELIGIBLE_OVERFLOW_AUTO "$out")"
  want INVOICE_ELIGIBLE_HEIGHT_KEPT 1 "$(tok INVOICE_ELIGIBLE_HEIGHT_KEPT "$out")"
  want INVOICE_ITEM_CLICKABLE 1 "$(tok INVOICE_ITEM_CLICKABLE "$out")"
  want INVOICE_BAR_OUTSIDE_SCROLL 1 "$(tok INVOICE_BAR_OUTSIDE_SCROLL "$out")"
  want INVOICE_APPLIED_PRESENT 1 "$(tok INVOICE_APPLIED_PRESENT "$out")"
  want INVOICE_APPLIED_OVERFLOW_AUTO 1 "$(tok INVOICE_APPLIED_OVERFLOW_AUTO "$out")"
  want INVOICE_APPLIED_HEIGHT_KEPT 1 "$(tok INVOICE_APPLIED_HEIGHT_KEPT "$out")"
  want INVOICE_VIEW_INVOICE_CLICKABLE 1 "$(tok INVOICE_VIEW_INVOICE_CLICKABLE "$out")"
  want INVOICE_NO_OVERFLOW_RED 1 "$(tok INVOICE_NO_OVERFLOW_RED "$out")"
  want INVOICE_BAR_INSIDE_RED 1 "$(tok INVOICE_BAR_INSIDE_RED "$out")"
  want INVOICE_CASES_PASS 3 "$(tok INVOICE_CASES_PASS "$out")"
  want INVOICE_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — weapp 中性（diff 作用域）+ 产品文件恰 3 个 + weapp 入口仍共用 .jsx
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nscope_base=%s\n' "$FIX_COMMIT" "$SCOPE_BASE"

  local changed rc
  changed="$(git diff --name-only "$SCOPE_BASE" "$FIX_COMMIT" 2>&1)"
  rc=$?
  printf '%s\n' "$changed" | sed '/^$/d' | sed 's/^/changed: /'
  want SCOPE_DIFF_EXIT 0 "$rc"

  local weapp=0 product=0 testfile=0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case "$rel" in
      frontend-mobile/src/pages-weapp/*) weapp=$((weapp + 1)) ;;
      frontend-mobile/src/pages/*) product=$((product + 1)) ;;
      "$NEW_TEST") testfile=$((testfile + 1)) ;;
    esac
  done <<< "$changed"

  want WEAPP_CHANGED_FILES 0 "$weapp"
  want WEAPP_PAGES_UNTOUCHED 1 "$([ "$weapp" = "0" ] && echo 1 || echo 0)"
  want PRODUCT_FILES_CHANGED 3 "$product"
  want TEST_FILE_CHANGED 1 "$testfile"

  local mc_entry="frontend-mobile/src/pages-weapp/membership/index.tsx"
  local inv_entry="frontend-mobile/src/pages-weapp/invoice/index.tsx"
  local mc_shared=0 inv_shared=0
  grep -q "pages/MembershipCenter" "$REPO/$mc_entry" 2>/dev/null && mc_shared=1
  grep -q "pages/Invoice" "$REPO/$inv_entry" 2>/dev/null && inv_shared=1
  want WEAPP_MEMBERSHIP_IMPORTS_SHARED 1 "$mc_shared"
  want WEAPP_INVOICE_IMPORTS_SHARED 1 "$inv_shared"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — 变更文件 ESLint：no-undef 0、解析错误 0、文件数 4
# ---------------------------------------------------------------------------
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\n' "$FIX_COMMIT"

  local files=("src/pages/MembershipCenter.jsx" "src/pages/Register.jsx" "src/pages/Invoice.jsx" \
    "scripts/page-smoke/h5-scroll-contract-3377.test.jsx")
  local out rc
  out="$(cd frontend-mobile && heavy 900 \
    node_modules/.bin/eslint --format json "${files[@]}" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | head -c 2000; printf '\n'

  local counted noUndef parseErrors
  counted="$(printf '%s' "$out" | grep -o '"filePath"' | wc -l | tr -d ' ')"
  noUndef="$(printf '%s' "$out" | grep -o '"ruleId":"no-undef"' | wc -l | tr -d ' ')"
  parseErrors="$(printf '%s' "$out" | grep -o '"fatal":true' | wc -l | tr -d ' ')"

  want ESLINT_FILES 4 "$counted"
  want ESLINT_NOUNDEF 0 "$noUndef"
  want ESLINT_PARSE_ERRORS 0 "$parseErrors"
  want ESLINT_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — 规格与跨端差异口径（ui.md §2.1a / h5-weapp-differences.md §2）
# ---------------------------------------------------------------------------
run_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'spec=%s\ndiff_doc=%s\n' "$UI_SPEC" "$DIFF_DOC"

  local docs_exit=0

  # ui.md：同一行必须同时含 #3377 / ScrollView / 定高 / overflowY / taro-shim
  local ui_line ui_refs
  ui_line="$(grep -F '#3377' "$UI_SPEC" 2>/dev/null | grep -F 'ScrollView' | grep -F '定高' | grep -F 'overflowY' | grep -F 'taro-shim' | head -1)"
  ui_refs="$(grep -cF '#3377' "$UI_SPEC" 2>/dev/null || true)"
  want DOC_UI_3377 1 "$([ "${ui_refs:-0}" -ge 1 ] && echo 1 || echo 0)"
  [ -n "$ui_line" ] || { fail "ui.md missing 定高 ScrollView row (#3377)"; docs_exit=1; }
  want DOC_UI_SCROLL_CONTRACT 1 "$([ -n "$ui_line" ] && echo 1 || echo 0)"

  # 差异清单：同一行必须同时含 #3377 / ScrollView / overflowY / 会员中心
  local diff_line
  diff_line="$(grep -F '#3377' "$DIFF_DOC" 2>/dev/null | grep -F 'ScrollView' | grep -F 'overflowY' | grep -F '会员中心' | head -1)"
  want DOC_H5WEAPP_3377 1 "$([ -n "$diff_line" ] && echo 1 || echo 0)"
  [ -n "$diff_line" ] || { fail "h5-weapp-differences.md missing #3377 row"; docs_exit=1; }

  printf '%s\n' "$ui_line" | sed 's/^/ui_row: /'
  printf '%s\n' "$diff_line" | sed 's/^/diff_row: /'
  want DOCS_EXIT 0 "$docs_exit"
  return 0
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
esac
MODE_RC=$?

if [ "$MODE_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --issue "$ISSUE" --verify || true
  verify_lib_result fail
  exit 1
fi

verify_lib_finish "$ISSUE"
exit $?
