#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3376.sh — evidence runner for #3376
#   S4 缺陷族：MyLeases / Search / RepairQuote / RepairRequestDetail 的
#   h-screen 根层 + 纵向 ScrollView 缺 overflow 契约（H5 taro-shim 下 ScrollView=div）。
#
# 用法：
#   bash scripts/verify-3376.sh r1     # MyLeases：容器三件套 + 末位操作控件 + 页首/Tab 归属 + 负例
#   bash scripts/verify-3376.sh r2     # Search：容器三件套 + 历史项可点 + 页首归属 + 负例
#   bash scripts/verify-3376.sh r3     # RepairQuote：容器三件套 + 「确认支付」+ 页首归属 + 负例
#   bash scripts/verify-3376.sh r4     # RepairRequestDetail：容器三件套 + 「去支付」+ 页首归属 + 负例
#   bash scripts/verify-3376.sh r5     # weapp 副本零改动 + 既有 page-smoke 用例零改写（静态）
#   bash scripts/verify-3376.sh r6     # 4 个变更产品文件 ESLint no-undef=0（静态）
#   bash scripts/verify-3376.sh selfcheck  # 合同表 lint + 工具链可用性
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 合同是**跨行**对账：单个模式产出的产物只有在 R1–R6 全部存在后才能各自得到
#     `RESULT: PASS`。因此全量生成需要两轮（首轮创建产物，次轮各自对账），
#     `docs/evidence/3376/*.txt` 以**第二轮**结果为准。
#   * 重命令（vitest / eslint）经 heavy-run.sh 走 host 锁，锁只包单条命令（#2651）。
#   * jsdom 不做布局：R1–R4 证明「可滚动所需的显式契约 + 控件归属 + 可点行为」，
#     像素观感由验收阶段人力回执承接（计划 D9）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|selfcheck) ;;
  *)
    sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3376
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
SMOKE_DIR="frontend-mobile/scripts/page-smoke"
NEW_TEST="$SMOKE_DIR/h5-scroll-family-3376.test.jsx"
WEAPP_LEASES="frontend-mobile/src/pages-weapp/MyLeases.jsx"
PAGES=(
  frontend-mobile/src/pages/MyLeases.jsx
  frontend-mobile/src/pages/Search.jsx
  frontend-mobile/src/pages/RepairQuote.jsx
  frontend-mobile/src/pages/RepairRequestDetail.jsx
)

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

WORK_BASE="${WORK_BASE:-$REPO/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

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

# Node 22（Taro v4 在 Node 24 下报 `module is not defined`）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand" && break
  done
fi
if [ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ]; then
  export PATH="$(dirname "$NODE_BIN"):$PATH"
  NODE_VERSION="$("$NODE_BIN" -v 2>/dev/null)"
else
  NODE_VERSION="missing"
fi

heavy() { # heavy <timeout> <cmd...>
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}

# tok NAME OUT — last NAME=<int> occurrence in OUT (vitest may prefix reporter lines).
tok() {
  local name="$1" out="$2" value
  value="$(printf '%s\n' "$out" | grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" \
    | grep -oE "${name}=[0-9]+" | tail -1 | cut -d= -f2)"
  printf '%s' "${value:-}"
}

# run_page PAGE_LABEL PREFIX — one jsdom page spec, tokens emitted straight from the test.
run_page() {
  local label="$1" prefix="$2"
  local out rc
  out="$(cd frontend-mobile && heavy 1800 node_modules/.bin/vitest run \
    --config vitest.config.js "${NEW_TEST#frontend-mobile/}" -t "h5-scroll-3376: $label" \
    --reporter=verbose 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E '✓|×|Tests |Test Files|AssertionError|Unable to find|No test files' | head -40
  printf '%s\n' "$out" >> "$WORK/vitest-$prefix.log"

  want "${prefix}_VITEST_EXIT" 0 "$rc"
  local token actual
  for token in \
    "${prefix}_SCROLL_PRESENT" \
    "${prefix}_SCROLL_FLEX_BASIS_0" \
    "${prefix}_SCROLL_MIN_HEIGHT_0" \
    "${prefix}_SCROLL_OVERFLOW_AUTO" \
    "${prefix}_HEADER_OUTSIDE" \
    "${prefix}_NO_OVERFLOW_RED" \
    "${prefix}_NO_MIN_HEIGHT_RED"
  do
    want "$token" 1 "$(tok "$token" "$out")"
  done
  case "$prefix" in
    MYLEASES)
      want MYLEASES_LAST_ACTION_IN_SCROLL 1 "$(tok MYLEASES_LAST_ACTION_IN_SCROLL "$out")"
      want MYLEASES_LAST_ACTION_CLICK_OK 1 "$(tok MYLEASES_LAST_ACTION_CLICK_OK "$out")"
      want MYLEASES_TABS_OUTSIDE 1 "$(tok MYLEASES_TABS_OUTSIDE "$out")"
      ;;
    SEARCH)
      want SEARCH_LAST_ITEM_IN_SCROLL 1 "$(tok SEARCH_LAST_ITEM_IN_SCROLL "$out")"
      want SEARCH_LAST_ITEM_CLICK_OK 1 "$(tok SEARCH_LAST_ITEM_CLICK_OK "$out")"
      ;;
    RQUOTE|RREQ)
      want "${prefix}_LAST_ACTION_IN_SCROLL" 1 "$(tok "${prefix}_LAST_ACTION_IN_SCROLL" "$out")"
      want "${prefix}_LAST_ACTION_CLICK_OK" 1 "$(tok "${prefix}_LAST_ACTION_CLICK_OK" "$out")"
      ;;
  esac
  return 0
}

run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\npage=%s\n' "$NODE_VERSION" 'frontend-mobile/src/pages/MyLeases.jsx'
  run_page 'MyLeases' 'MYLEASES'
}

run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\npage=%s\n' "$NODE_VERSION" 'frontend-mobile/src/pages/Search.jsx'
  run_page 'Search' 'SEARCH'
}

run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\npage=%s\n' "$NODE_VERSION" 'frontend-mobile/src/pages/RepairQuote.jsx'
  run_page 'RepairQuote' 'RQUOTE'
}

run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'node=%s\npage=%s\n' "$NODE_VERSION" 'frontend-mobile/src/pages/RepairRequestDetail.jsx'
  run_page 'RepairRequestDetail' 'RREQ'
}

# R5 — weapp 副本零改动 + 既有 page-smoke 用例零改写（静态 diff，非 UI 行）。
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local base
  base="$(git merge-base origin/develop HEAD 2>/dev/null || true)"
  [ -n "$base" ] || base="$(git rev-parse HEAD^ 2>/dev/null || git rev-parse HEAD)"
  printf 'base=%s\nhead=%s\n' "$base" "$(git rev-parse HEAD)"

  local weapp_changed
  weapp_changed="$(git diff --name-only "$base"..HEAD -- \
    frontend-mobile/src/pages-weapp 2>/dev/null | awk 'NF' | wc -l | tr -d ' ')"
  [ -n "$weapp_changed" ] || weapp_changed=0
  want WEAPP_FILES_CHANGED 0 "$weapp_changed"

  local leases_unchanged=0
  if git diff --quiet "$base"..HEAD -- "$WEAPP_LEASES" 2>/dev/null; then
    leases_unchanged=1
  fi
  want WEAPP_LEASES_UNCHANGED 1 "$leases_unchanged"

  local existing_modified
  existing_modified="$(git diff --name-status "$base"..HEAD -- "$SMOKE_DIR" 2>/dev/null \
    | awk '$1 ~ /^(M|D|R)/ {c++} END {printf "%d", c+0}')"
  [ -n "$existing_modified" ] || existing_modified=0
  want SMOKE_EXISTING_MODIFIED 0 "$existing_modified"

  local new_added
  new_added="$(git diff --name-status "$base"..HEAD -- "$SMOKE_DIR" 2>/dev/null \
    | awk '$1 == "A" {c++} END {printf "%d", c+0}')"
  [ -n "$new_added" ] || new_added=0
  want SMOKE_NEW_ADDED 1 "$new_added"
  return 0
}

# R6 — 变更产品文件 ESLint no-undef=0（静态 lint，非 UI 行）。
run_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local present=() rel
  for rel in "${PAGES[@]}"; do
    [ -f "$rel" ] && present+=("${rel#frontend-mobile/}")
  done
  local lint_out lint_rc undef=0
  lint_out="$(cd frontend-mobile && heavy 600 node_modules/.bin/eslint "${present[@]}" 2>&1)"
  lint_rc=$?
  printf '%s\n' "$lint_out" | tail -30
  undef="$(printf '%s\n' "$lint_out" | grep -cE 'no-undef' || true)"
  [ -n "$undef" ] || undef=0
  printf 'ESLINT_RAW_EXIT=%s\n' "$lint_rc"
  want ESLINT_EXIT 0 "$lint_rc"
  want ESLINT_NOUNDEF 0 "$undef"
  want ESLINT_FILES 4 "${#present[@]}"
  return 0
}

run_selfcheck() {
  printf 'runner=%s\n' "$0"
  bash -n "$0" || fail 'bash -n'
  if [ -r "$PLAN" ]; then
    printf 'plan=%s\n' "$PLAN"
    bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --lint-plan || fail 'contract lint-plan'
  else
    fail "plan not readable: $PLAN"
  fi
  [ -f "$NEW_TEST" ] || fail "missing test: $NEW_TEST"
  [ -x "$HEAVY_RUN" ] || fail "missing heavy-run: $HEAVY_RUN"
  printf 'node=%s\n' "$NODE_VERSION"
  return 0
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
  selfcheck) run_selfcheck ;;
esac
MODE_RC=$?

if [ "$MODE" = "selfcheck" ]; then
  [ "$MODE_RC" = "0" ] && [ "$FAILED" = "0" ] || exit 1
  exit 0
fi

# 跨行合同对账（#3046）：产物齐备时各模式都能独立得到 RESULT 行。
verify_lib_finish "$ISSUE" --plan "$PLAN"
RECON_RC=$?

# finish 已在失败时打印 `RESULT: FAIL`；这里只补齐「本模式断言失败但合同对账通过」
# 与「finish 基础设施错误（无 RESULT 行）」两种情形，保证末行恒为 RESULT。
if [ "$RECON_RC" = "2" ]; then
  verify_lib_result fail
  exit 1
fi
if [ "$MODE_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  [ "$RECON_RC" = "0" ] && verify_lib_result fail
  exit 1
fi
[ "$RECON_RC" = "0" ] || exit 1
exit 0
