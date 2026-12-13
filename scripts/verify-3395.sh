#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3395.sh — evidence runner for #3395
#   （H5 /instrument + weapp 详情页「缺参直达」以空 id 发请求 → 终止态 + 零请求）
#
# Usage:
#   bash scripts/verify-3395.sh all    # 生成 R1–R7 全部产物（默认）
#   bash scripts/verify-3395.sh r1     # H5 缺参终止态（jsdom render）
#   bash scripts/verify-3395.sh r2     # H5 带参回归 + canonical 路由接线
#   bash scripts/verify-3395.sh r3     # weapp 对等面
#   bash scripts/verify-3395.sh r4     # 两个改动源文件 ESLint
#   bash scripts/verify-3395.sh r5     # H5 生产构建（Vite）
#   bash scripts/verify-3395.sh r6     # 冒烟全量（含本单新增用例）
#   bash scripts/verify-3395.sh r7     # weapp 构建 + wxml 原生标签探针 + 详情页 bundle
#
# 产物（仓库可见，七份独立，Decision Lock D6）：
#   docs/evidence/3395/R1-detail-missing-param.txt
#   docs/evidence/3395/R2-detail-with-param-regression.txt
#   docs/evidence/3395/R3-weapp-detail-parity.txt
#   docs/evidence/3395/R4-eslint.txt
#   docs/evidence/3395/R5-h5-build.txt
#   docs/evidence/3395/R6-smoke.txt
#   docs/evidence/3395/R7-weapp-probe.txt
#
# Token 的唯一来源是 plan 的 `## Evidence Contract`（#3046）：本脚本
# `. scripts/verify-lib.sh`，每份产物首行 `verify_lib_provenance 3395`。
# `all` 先写满七份产物、再调用一次 `verify_lib_finish 3395` 对账，并把同一
# `RESULT:` 行追加到七份产物末尾 —— 避免「先跑的行因兄弟产物未落盘而恒判红」。
#
# 重命令（vitest / vite build / taro build / eslint）经 host 锁
# （`OPENCODE_HEAVY_RUN`，默认 ~/.config/opencode/scripts/heavy-run.sh），
# 锁只覆盖单条命令（AGENTS #2651）。已被外层锁包裹时用 `VERIFY_3395_NO_LOCK=1`。
# =============================================================================
set -uo pipefail

ISSUE=3395
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

EVID="docs/evidence/$ISSUE"
TEST_FILE="scripts/page-smoke/detail-missing-param-3395.test.jsx"
H5_JSX="frontend-mobile/src/pages/Detail.jsx"
WEAPP_JSX="frontend-mobile/src/pages-weapp/Detail.jsx"

R1_ART="$EVID/R1-detail-missing-param.txt"
R2_ART="$EVID/R2-detail-with-param-regression.txt"
R3_ART="$EVID/R3-weapp-detail-parity.txt"
R4_ART="$EVID/R4-eslint.txt"
R5_ART="$EVID/R5-h5-build.txt"
R6_ART="$EVID/R6-smoke.txt"
R7_ART="$EVID/R7-weapp-probe.txt"

# Taro v4 requires Node 22 for frontend-mobile (AGENTS.md「Node.js 版本要求」).
NODE22_BIN="${NODE22_BIN:-$HOME/.nvm/versions/node/v22.23.5/bin}"
[ -d "$NODE22_BIN" ] && export PATH="$NODE22_BIN:$PATH"

HEAVY="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() { # one host lock per heavy command (#135 / AGENTS #2651)
  if [ "${VERIFY_3395_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY" ]; then
    "$@"
  else
    bash "$HEAVY" -- "$@"
  fi
}

WORK="$(mktemp -d "$REPO_ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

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

run_vitest() { # <log> <name filter> <test file...>
  local log="$1" filter="$2"; shift 2
  heavy bash -c 'cd frontend-mobile && npx vitest run --config vitest.config.js -t "$1" "${@:2}"' _ "$filter" "$@" > "$log" 2>&1
}

# ---------------------------------------------------------------------------
# R1 / R2 / R3: jsdom render contracts (one vitest invocation per row).
# ---------------------------------------------------------------------------
R1_LOG="$WORK/r1.log"; R1_RC=1
R2_LOG="$WORK/r2.log"; R2_RC=1
R3_LOG="$WORK/r3.log"; R3_RC=1

run_r1() {
  run_vitest "$R1_LOG" '^R1' "$TEST_FILE"
  R1_RC=$?
  {
    verify_lib_provenance "$ISSUE"
    emit_token "$R1_LOG" R1_TERMINAL_TEXT
    emit_token "$R1_LOG" R1_NO_SPINNER
    emit_token "$R1_LOG" R1_NO_DETAIL_CONTROLS
    emit_token "$R1_LOG" R1_ZERO_FETCH_CALLS
    emit_token "$R1_LOG" R1_NULL_LITERAL_TERMINAL
    emit_token "$R1_LOG" R1_UNDEFINED_LITERAL_TERMINAL
    emit_token "$R1_LOG" R1_NAIVE_PANEL_RED
    printf 'R1_VITEST_EXIT=%s\n' "$R1_RC"
    printf -- '-- vitest (rc=%s) --\n' "$R1_RC"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$R1_LOG" 2>/dev/null || true
    printf -- '-- 探针说明 --\n'
    printf 'invalid-id 探针: /public/instruments/ 后接空串、undefined 或 null 视为空参请求\n'
  } > "$R1_ART"
}

run_r2() {
  run_vitest "$R2_LOG" '^R2' "$TEST_FILE"
  R2_RC=$?
  {
    verify_lib_provenance "$ISSUE"
    emit_token "$R2_LOG" R2_DETAIL_RENDERED
    emit_token "$R2_LOG" R2_INSTRUMENT_REQUEST
    emit_token "$R2_LOG" R2_DISPLAY_MEDIA_REQUEST
    emit_token "$R2_LOG" R2_PRICING_V2_REQUEST
    emit_token "$R2_LOG" R2_ROUTE_WIRED
    printf 'R2_VITEST_EXIT=%s\n' "$R2_RC"
    printf -- '-- vitest (rc=%s) --\n' "$R2_RC"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$R2_LOG" 2>/dev/null || true
  } > "$R2_ART"
}

run_r3() {
  run_vitest "$R3_LOG" '^R3' "$TEST_FILE"
  R3_RC=$?
  {
    verify_lib_provenance "$ISSUE"
    emit_token "$R3_LOG" R3_WEAPP_TERMINAL_TEXT
    emit_token "$R3_LOG" R3_WEAPP_NO_SPINNER
    emit_token "$R3_LOG" R3_WEAPP_NO_DETAIL_CONTROLS
    emit_token "$R3_LOG" R3_WEAPP_ZERO_FETCH_CALLS
    emit_token "$R3_LOG" R3_WEAPP_WITH_PARAM_DETAIL
    emit_token "$R3_LOG" R3_WEAPP_NAIVE_PANEL_RED
    printf 'R3_VITEST_EXIT=%s\n' "$R3_RC"
    printf -- '-- vitest (rc=%s) --\n' "$R3_RC"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$R3_LOG" 2>/dev/null || true
  } > "$R3_ART"
}

# ---------------------------------------------------------------------------
# R4: ESLint (no-undef) on the two changed source files.
# ---------------------------------------------------------------------------
R4_LOG="$WORK/r4.log"; R4_RC=1; R4_FILES=0
run_r4() {
  local present=()
  local f
  for f in "src/pages/Detail.jsx" "src/pages-weapp/Detail.jsx"; do
    [ -f "frontend-mobile/$f" ] && present+=("$f")
  done
  R4_FILES="${#present[@]}"
  ( cd frontend-mobile && heavy npx eslint "${present[@]}" ) > "$R4_LOG" 2>&1
  R4_RC=$?
  local no_undef
  no_undef="$(grep -c 'no-undef' "$R4_LOG" 2>/dev/null || true)"
  [ -n "$no_undef" ] || no_undef=0
  {
    verify_lib_provenance "$ISSUE"
    printf 'R4_ESLINT_EXIT=%s\n' "$R4_RC"
    printf 'R4_ESLINT_NO_UNDEF=%s\n' "$no_undef"
    printf 'R4_ESLINT_FILES=%s\n' "$R4_FILES"
    printf -- '-- eslint (rc=%s) --\n' "$R4_RC"
    tail -20 "$R4_LOG" 2>/dev/null || true
  } > "$R4_ART"
}

# ---------------------------------------------------------------------------
# R5: H5 production build (Vite `npm run build`, not Taro build:h5).
# ---------------------------------------------------------------------------
R5_LOG="$WORK/r5.log"; R5_RC=1
run_r5() {
  ( cd frontend-mobile && heavy npm run build ) > "$R5_LOG" 2>&1
  R5_RC=$?
  {
    verify_lib_provenance "$ISSUE"
    printf 'R5_H5_BUILD_EXIT=%s\n' "$R5_RC"
    printf -- '-- vite build (rc=%s) --\n' "$R5_RC"
    grep -E 'built in|error|Error|dist/' "$R5_LOG" 2>/dev/null | tail -15 || true
  } > "$R5_ART"
}

# ---------------------------------------------------------------------------
# R6: full page-smoke suite (includes this Issue's new cases + existing ones).
# ---------------------------------------------------------------------------
R6_LOG="$WORK/r6.log"; R6_RC=1
run_r6() {
  ( cd frontend-mobile && heavy npm run smoke ) > "$R6_LOG" 2>&1
  R6_RC=$?
  local passed_files failed_tokens new_file_hit
  passed_files="$(grep -cE 'Test Files +[1-9][0-9]* passed' "$R6_LOG" 2>/dev/null || true)"
  [ -n "$passed_files" ] || passed_files=0
  failed_tokens="$(grep -cE '^[[:space:]]*FAIL[[:space:]]|Tests[[:space:]]+[0-9]+ failed|Test Files[[:space:]]+[1-9][0-9]* failed' "$R6_LOG" 2>/dev/null || true)"
  [ -n "$failed_tokens" ] || failed_tokens=0
  new_file_hit="$(grep -c 'detail-missing-param-3395' "$R6_LOG" 2>/dev/null || true)"
  [ -n "$new_file_hit" ] || new_file_hit=0
  {
    verify_lib_provenance "$ISSUE"
    printf 'R6_SMOKE_EXIT=%s\n' "$R6_RC"
    printf 'R6_SMOKE_PASSED_FILES_POSITIVE=%s\n' "$passed_files"
    printf 'R6_SMOKE_FAILED_TOKENS=%s\n' "$failed_tokens"
    printf 'R6_SMOKE_NEW_FILE_HITS=%s\n' "$new_file_hit"
    printf -- '-- smoke (rc=%s) --\n' "$R6_RC"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$R6_LOG" 2>/dev/null | tail -4 || true
  } > "$R6_ART"
}

# ---------------------------------------------------------------------------
# R7: weapp build + wxml native-tag probe + detail page bundle present.
# ---------------------------------------------------------------------------
R7_LOG="$WORK/r7.log"; R7_RC=1
run_r7() {
  ( cd frontend-mobile && heavy npm run build:weapp ) > "$R7_LOG" 2>&1
  R7_RC=$?
  local native_tags bundle
  native_tags="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ' || true)"
  [ -n "$native_tags" ] || native_tags=0
  bundle=0
  [ -f frontend-mobile/dist-weapp/pages-weapp/detail/index.js ] && bundle=1
  {
    verify_lib_provenance "$ISSUE"
    printf 'R7_WEAPP_BUILD_EXIT=%s\n' "$R7_RC"
    printf 'R7_WEAPP_NATIVE_TAGS=%s\n' "$native_tags"
    printf 'R7_WEAPP_PAGE_BUNDLE=%s\n' "$bundle"
    printf -- '-- taro build:weapp (rc=%s) --\n' "$R7_RC"
    grep -E 'error|Error|Compiled|compiled|生成|dist-weapp' "$R7_LOG" 2>/dev/null | tail -10 || true
  } > "$R7_ART"
}

artifacts() { echo "$R1_ART $R2_ART $R3_ART $R4_ART $R5_ART $R6_ART $R7_ART"; }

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
    run_r1; run_r2; run_r3; run_r4; run_r5; run_r6; run_r7
    finish_all
    exit $?
    ;;
  r1) run_r1; cat "$R1_ART"; finish_all; exit $? ;;
  r2) run_r2; cat "$R2_ART"; finish_all; exit $? ;;
  r3) run_r3; cat "$R3_ART"; finish_all; exit $? ;;
  r4) run_r4; cat "$R4_ART"; finish_all; exit $? ;;
  r5) run_r5; cat "$R5_ART"; finish_all; exit $? ;;
  r6) run_r6; cat "$R6_ART"; finish_all; exit $? ;;
  r7) run_r7; cat "$R7_ART"; finish_all; exit $? ;;
  *)
    echo "Usage: $0 {all|r1|r2|r3|r4|r5|r6|r7}" >&2
    exit 2
    ;;
esac
