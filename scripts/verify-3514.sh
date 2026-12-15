#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3514.sh — evidence runner for #3514
#   H5 /instrument「乐器不存在」终止态与订单/内容终止态统一为单一
#   TerminalState 组件（全屏 #FDFBF7 居中 + text-zinc-400 font-medium）。
#
# 用法：bash scripts/verify-3514.sh <r1|r2|r3|r4|r5|r6|r7|all|finalize>
#   r1  docs/evidence/3514/R1-terminal-unified.txt
#       单文件 jsdom render 用例：7 个页面（缺参 + 取数失败）统一终止态、
#       文案/请求语义不变、weapp 对等、裸样式负例判红。
#   r2  docs/evidence/3514/R2-existing-terminal-regression.txt
#       既有四个终止态测试文件全部 PASS（#3391/#3392/#3395/#3414）。
#   r3  docs/evidence/3514/R3-smoke.txt
#       全量 `npm run smoke`（含本单新增用例）。
#   r4  docs/evidence/3514/R4-eslint.txt
#       8 个改动源文件 ESLint（no-undef 必须为 0）。
#   r5  docs/evidence/3514/R5-h5-build.txt
#       Vite H5 生产构建（`npm run build`）。
#   r6  docs/evidence/3514/R6-weapp-probe.txt
#       `npm run build:weapp` + wxml 原生标签探针 + 详情页 bundle 存在。
#   r7  docs/evidence/3514/R7-layout-screenshots.txt
#       真实 Chromium 布局测量 + 320/375 截图（terminal-320.png / terminal-375.png）
#       + 裸 `p-4` 负例判红。
#   all       顺序跑 r1→r7，再统一对账七份产物（推荐首轮生成）。
#   finalize  不重跑重命令，只对七份产物重新做合同对账（幂等）。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3514/plan.md 合同）。
#   * 重命令（vitest / eslint / vite / taro / Chromium）经 heavy-run.sh
#     （host 锁只覆盖单条命令），Taro v4 / Vite / Chromium 统一 Node 22。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r[1-7]|all|finalize) ;;
  *)
    echo "usage: bash scripts/verify-3514.sh <r1|r2|r3|r4|r5|r6|r7|all|finalize>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3514
FM="frontend-mobile"
EVID="docs/evidence/$ISSUE"
TEST_3514="scripts/page-smoke/terminal-state-3514.test.jsx"
EXISTING_TESTS=(
  "scripts/page-smoke/missing-param-terminal-3391.test.jsx"
  "scripts/page-smoke/missing-param-terminal-3392.test.jsx"
  "scripts/page-smoke/detail-missing-param-3395.test.jsx"
  "scripts/page-smoke/fetch-failure-terminal-3414.test.jsx"
)
SOURCE_FILES=(
  "src/components/TerminalState.jsx"
  "src/pages/Detail.jsx"
  "src/pages-weapp/Detail.jsx"
  "src/pages/ContentPage.jsx"
  "src/pages/ReceiveConfirm.jsx"
  "src/pages/ReturnConfirm.jsx"
  "src/pages/StaffReceiveConfirm.jsx"
  "src/pages/ReturnSettlement.jsx"
)

R1_ART="$EVID/R1-terminal-unified.txt"
R2_ART="$EVID/R2-existing-terminal-regression.txt"
R3_ART="$EVID/R3-smoke.txt"
R4_ART="$EVID/R4-eslint.txt"
R5_ART="$EVID/R5-h5-build.txt"
R6_ART="$EVID/R6-weapp-probe.txt"
R7_ART="$EVID/R7-layout-screenshots.txt"
ARTIFACTS=("$R1_ART" "$R2_ART" "$R3_ART" "$R4_ART" "$R5_ART" "$R6_ART" "$R7_ART")

mkdir -p "$EVID" "$REPO/tmp"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# Taro v4 / Vite / Chromium require Node 22.
NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1 || true)"
fi
if [ -z "$NODE22_BIN" ]; then
  _sys_node="$(command -v node 2>/dev/null || true)"
  case "$("${_sys_node:-node}" -v 2>/dev/null || true)" in
    v22.*) NODE22_BIN="$(dirname "$_sys_node")" ;;
  esac
  unset _sys_node
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/artifact.body"

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

token_of() { # log name -> last numeric value or empty
  local file="$1" name="$2"
  [ -r "$file" ] || return 0
  grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | cut -d= -f2 | tail -1 || true
}

emit_token_from_log() { # log name
  local file="$1" name="$2" value
  value="$(token_of "$file" "$name")"
  verify_lib_emit "${name}=${value:-0}" || true
}

LAST_RECONCILE_RC=0
write_artifact() { # artifact body-file
  local art="$1" body="$2" out rc
  cp "$body" "$art"
  printf '__CONTRACT_RECONCILE__\n' >> "$art"
  out="$(verify_lib_finish "$ISSUE" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >> "$art"
  LAST_RECONCILE_RC="$rc"
}

row_r1() {
  local log="$WORK/r1.log" rc
  ( cd "$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js "$TEST_3514" -t '^R1' ) > "$log" 2>&1
  rc=$?
  {
    verify_lib_provenance "$ISSUE" || return 2
    emit_token_from_log "$log" R1_UNIFIED_TERMINAL
    emit_token_from_log "$log" R1_TEXTS_PRESERVED
    emit_token_from_log "$log" R1_ZERO_FETCH_MISSING_PARAM
    emit_token_from_log "$log" R1_FETCH_FAILURE_TERMINAL
    emit_token_from_log "$log" R1_WEAPP_DETAIL_PARITY
    emit_token_from_log "$log" R1_NAIVE_TERMINAL_RED
    printf 'R1_VITEST_EXIT=%s\n' "$rc"
    printf -- '-- vitest -t ^R1 (rc=%s) --\n' "$rc"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$log" 2>/dev/null | tail -4 || true
  } > "$BODY"
  write_artifact "$R1_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r2() {
  local log="$WORK/r2.log" clean rc passed
  ( cd "$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js "${EXISTING_TESTS[@]}" ) > "$log" 2>&1
  rc=$?
  clean="$WORK/r2.clean.log"
  strip_ansi "$log" > "$clean"
  passed="$(grep -oE 'Test Files[[:space:]]+[0-9]+ passed' "$clean" 2>/dev/null | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed" ] || passed=0
  {
    verify_lib_provenance "$ISSUE" || return 2
    printf 'R2_EXISTING_FILES_PASSED=%s\n' "$passed"
    printf 'R2_EXISTING_VITEST_EXIT=%s\n' "$rc"
    printf -- '-- vitest four existing files (rc=%s) --\n' "$rc"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$clean" 2>/dev/null | tail -4 || true
  } > "$BODY"
  write_artifact "$R2_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r3() {
  local log="$WORK/r3.log" clean rc passed passed_positive failed_tokens
  ( cd "$FM" && heavy npm run smoke ) > "$log" 2>&1
  rc=$?
  clean="$WORK/r3.clean.log"
  strip_ansi "$log" > "$clean"
  passed="$(grep -oE 'Test Files[[:space:]]+[0-9]+ passed' "$clean" 2>/dev/null | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed" ] || passed=0
  if [ "$passed" -gt 0 ]; then passed_positive=1; else passed_positive=0; fi
  failed_tokens="$(grep -cE '(Test Files|Tests)[[:space:]]+.*[0-9]+ failed' "$clean" 2>/dev/null || true)"
  failed_tokens="${failed_tokens:-0}"
  {
    verify_lib_provenance "$ISSUE" || return 2
    printf 'R3_SMOKE_EXIT=%s\n' "$rc"
    printf 'R3_SMOKE_PASSED_FILES_POSITIVE=%s\n' "$passed_positive"
    printf 'R3_SMOKE_FAILED_TOKENS=%s\n' "$failed_tokens"
    printf -- '-- npm run smoke (rc=%s) --\n' "$rc"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$clean" 2>/dev/null | tail -4 || true
  } > "$BODY"
  write_artifact "$R3_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r4() {
  local log="$WORK/r4.log" rc files no_undef f
  files=0
  for f in "${SOURCE_FILES[@]}"; do
    [ -f "$FM/$f" ] && files=$((files + 1))
  done
  ( cd "$FM" && heavy ./node_modules/.bin/eslint "${SOURCE_FILES[@]}" ) > "$log" 2>&1
  rc=$?
  no_undef="$(grep -c 'no-undef' "$log" 2>/dev/null || true)"
  no_undef="${no_undef:-0}"
  {
    verify_lib_provenance "$ISSUE" || return 2
    printf 'R4_ESLINT_EXIT=%s\n' "$rc"
    printf 'R4_ESLINT_NO_UNDEF=%s\n' "$no_undef"
    printf 'R4_ESLINT_FILES=%s\n' "$files"
    printf -- '-- eslint (rc=%s) --\n' "$rc"
    tail -20 "$log" 2>/dev/null || true
  } > "$BODY"
  write_artifact "$R4_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r5() {
  local log="$WORK/r5.log" rc
  ( cd "$FM" && heavy npm run build ) > "$log" 2>&1
  rc=$?
  {
    verify_lib_provenance "$ISSUE" || return 2
    printf 'R5_H5_BUILD_EXIT=%s\n' "$rc"
    printf -- '-- vite build (rc=%s) --\n' "$rc"
    grep -E 'built in|error|Error|dist/' "$log" 2>/dev/null | tail -12 || true
  } > "$BODY"
  write_artifact "$R5_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r6() {
  local log="$WORK/r6.log" rc native_tags bundle
  ( cd "$FM" && heavy npm run build:weapp ) > "$log" 2>&1
  rc=$?
  native_tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  native_tags="${native_tags:-0}"
  bundle=0
  [ -f "$FM/dist-weapp/pages-weapp/detail/index.js" ] && bundle=1
  {
    verify_lib_provenance "$ISSUE" || return 2
    printf 'R6_WEAPP_BUILD_EXIT=%s\n' "$rc"
    printf 'R6_WEAPP_NATIVE_TAGS=%s\n' "$native_tags"
    printf 'R6_WEAPP_PAGE_BUNDLE=%s\n' "$bundle"
    printf -- '-- taro build:weapp (rc=%s) --\n' "$rc"
    grep -E 'error|Error|Compiled|compiled|生成|dist-weapp' "$log" 2>/dev/null | tail -10 || true
  } > "$BODY"
  write_artifact "$R6_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r7() {
  local log="$WORK/r7.log" rc tok
  ( cd "$REPO" && heavy node scripts/verify-3514-layout.mjs ) > "$log" 2>&1
  rc=$?
  {
    verify_lib_provenance "$ISSUE" || return 2
    for tok in R7_SCREENSHOT_320_OK R7_SCREENSHOT_375_OK R7_CENTER_320_OK R7_CENTER_375_OK \
               R7_BG_TEXT_320_OK R7_BG_TEXT_375_OK R7_NAIVE_BARE_LAYOUT_RED; do
      emit_token_from_log "$log" "$tok"
    done
    printf 'R7_LAYOUT_EXIT=%s\n' "$rc"
    printf -- '-- chromium layout (rc=%s) --\n' "$rc"
    grep -E '^(VIEWPORT=|R7_HARNESS_OK=)' "$log" 2>/dev/null | tail -10 || true
    if [ "$rc" -ne 0 ]; then
      tail -20 "$log" 2>/dev/null || true
    fi
  } > "$BODY"
  write_artifact "$R7_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

finalize_all() {
  local art tmp="$WORK/finalize.tmp" out rc_all=0
  for art in "${ARTIFACTS[@]}"; do
    if [ ! -s "$art" ]; then
      echo "MISSING:$art" >&2
      rc_all=1
      continue
    fi
    awk '/^__CONTRACT_RECONCILE__$/{exit} {print}' "$art" > "$tmp"
    cat "$tmp" > "$art"
    printf '__CONTRACT_RECONCILE__\n' >> "$art"
    out="$(verify_lib_finish "$ISSUE" 2>&1)"
    printf '%s\n' "$out" >> "$art"
    if ! printf '%s\n' "$out" | grep -qx 'RESULT: PASS'; then
      echo "CONTRACT_FAIL:$art" >&2
      rc_all=1
    fi
  done
  if [ "$rc_all" -eq 0 ]; then
    echo "FINALIZE: PASS (${#ARTIFACTS[@]} artifacts reconciled)"
  else
    echo "FINALIZE: FAIL" >&2
  fi
  return "$rc_all"
}

case "$MODE" in
  r1) row_r1; exit $? ;;
  r2) row_r2; exit $? ;;
  r3) row_r3; exit $? ;;
  r4) row_r4; exit $? ;;
  r5) row_r5; exit $? ;;
  r6) row_r6; exit $? ;;
  r7) row_r7; exit $? ;;
  all)
    row_r1; row_r2; row_r3; row_r4; row_r5; row_r6; row_r7
    finalize_all
    exit $?
    ;;
  finalize)
    finalize_all
    exit $?
    ;;
esac
