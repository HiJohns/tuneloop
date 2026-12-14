#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3389.sh — evidence runner for #3389
#   H5 /staff/instrument/:id（路径参数形态）永久停在「加载中...」
#
# 用法：
#   bash scripts/verify-3389.sh r1   # 路径参数形态经路由层兼容后加载出该乐器详情 + 修前形态负例
#   bash scripts/verify-3389.sh r2   # 缺 id 不再永久加载（无 query / 空段）+ 修前 effect 负例
#   bash scripts/verify-3389.sh r3   # ?id= 主链路 + canonical 路由 + /new 静态段不回退
#   bash scripts/verify-3389.sh r4   # 三个改动源文件 ESLint（no-undef / 解析错误）
#   bash scripts/verify-3389.sh r5   # H5 生产构建（Vite `npm run build`）
#   bash scripts/verify-3389.sh r6   # 页面冒烟全量（jsdom，含本单新增用例）
#   bash scripts/verify-3389.sh r7   # weapp 构建 + wxml 原生标签探针 + 页面产物存在
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3389），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（vitest / eslint / npm build）经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * 修前形态一律在用例内内联复刻（naive 组件），不从当前文件反推。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *)
    sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3389
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
APP_SRC="frontend-mobile/src/App-H5.jsx"
REDIRECT_SRC="frontend-mobile/src/routes/PathParamRedirect.jsx"
DETAIL_SRC="frontend-mobile/src/pages/StaffInstrumentDetail.jsx"
NEW_TEST="frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx"
FM_DIR="frontend-mobile"
WEAPP_PAGE="dist-weapp/pages-weapp/staff-instrument-detail/index.js"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }

WORK="$REPO/tmp/verify-$ISSUE"
mkdir -p "$WORK" 2>/dev/null || true
VITEST_OUT="$WORK/vitest-out.log"
VITEST_RC="$WORK/vitest-rc"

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
FIX_COMMIT_PIN="774e19453bb9a2e3f577551afb82332d030bba67"
FIX_COMMIT="$FIX_COMMIT_PIN"
git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }

# Node 22（Taro v4 / Vite 工具链在 Node 22 下验证过；Node 24 会 module is not defined）。
NODE_BIN="$(command -v node || true)"
if [ -z "$NODE_BIN" ] || ! "$NODE_BIN" -v 2>/dev/null | grep -q '^v22'; then
  for cand in "$HOME"/.nvm/versions/node/v22*/bin/node; do
    [ -x "$cand" ] && NODE_BIN="$cand" && break
  done
fi
[ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ] || { echo "ERROR: node 22 not found" >&2; exit 2; }
export PATH="$(dirname "$NODE_BIN"):$PATH"
NODE_VERSION="$("$NODE_BIN" -v)"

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

# run_vitest <timeout> <name filter> — 单文件 vitest，输出落 $VITEST_OUT，退出码落 $VITEST_RC。
run_vitest() {
  local tmo="$1" filter="$2" rc
  ( cd "$FM_DIR" && heavy "$tmo" \
      node_modules/.bin/vitest run --config vitest.config.js \
      "${NEW_TEST#frontend-mobile/}" -t "$filter" --reporter=verbose >"$VITEST_OUT" 2>&1 )
  rc=$?
  printf '%s' "$rc" > "$VITEST_RC"
  grep -E '✓|×|Test Files|Tests ' "$VITEST_OUT" || true
}

last_vitest_rc() { cat "$VITEST_RC" 2>/dev/null || echo 1; }
last_vitest_out() { cat "$VITEST_OUT" 2>/dev/null || true; }

# ---------------------------------------------------------------------------
# R1 — 路径参数形态：接线 + 真实渲染 + 请求用 id + 修前形态负例
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  run_vitest 1800 'R1'
  local out rc
  out="$(last_vitest_out)"; rc="$(last_vitest_rc)"

  want R1_ROUTE_WIRED 1 "$(tok R1_ROUTE_WIRED "$out")"
  want R1_FETCH_USED_ID 1 "$(tok R1_FETCH_USED_ID "$out")"
  want R1_DETAIL_RENDERED 1 "$(tok R1_DETAIL_RENDERED "$out")"
  want R1_NAIVE_PATH_FORM_RED 1 "$(tok R1_NAIVE_PATH_FORM_RED "$out")"
  want R1_VITEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — 缺 id 终止态（无 query / 空段）+ 修前 effect 负例
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  run_vitest 1800 'R2'
  local out rc
  out="$(last_vitest_out)"; rc="$(last_vitest_rc)"

  want R2_EMPTY_ID_TERMINAL 1 "$(tok R2_EMPTY_ID_TERMINAL "$out")"
  want R2_NO_SPINNER 1 "$(tok R2_NO_SPINNER "$out")"
  want R2_TRAILING_SLASH_TERMINAL 1 "$(tok R2_TRAILING_SLASH_TERMINAL "$out")"
  want R2_NAIVE_SPINNER_RED 1 "$(tok R2_NAIVE_SPINNER_RED "$out")"
  want R2_VITEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — query 主链路 / canonical 非重定向 / 静态段 /new 不被抢占
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  run_vitest 1800 'R3'
  local out rc
  out="$(last_vitest_out)"; rc="$(last_vitest_rc)"

  want R3_QUERY_FORM_LOADS 1 "$(tok R3_QUERY_FORM_LOADS "$out")"
  want R3_CANONICAL_NOT_REDIRECT 1 "$(tok R3_CANONICAL_NOT_REDIRECT "$out")"
  want R3_NEW_ROUTE_IS_FORM 1 "$(tok R3_NEW_ROUTE_IS_FORM "$out")"
  want R3_VITEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — 三个改动源文件 ESLint：no-undef 0、解析错误 0、文件数 3
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  local files=("src/App-H5.jsx" "src/routes/PathParamRedirect.jsx" "src/pages/StaffInstrumentDetail.jsx")
  local out rc
  out="$(cd "$FM_DIR" && heavy 900 node_modules/.bin/eslint --format json "${files[@]}" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | head -c 1500; printf '\n'

  local counted no_undef parse_errors
  counted="$(printf '%s' "$out" | grep -o '"filePath"' | wc -l | tr -d ' ')"
  no_undef="$(printf '%s' "$out" | grep -o '"ruleId":"no-undef"' | wc -l | tr -d ' ')"
  parse_errors="$(printf '%s' "$out" | grep -o '"fatal":true' | wc -l | tr -d ' ')"

  want R4_ESLINT_FILES 3 "$counted"
  want R4_ESLINT_NO_UNDEF 0 "$no_undef"
  printf 'R4_ESLINT_PARSE_ERRORS=%s\n' "${parse_errors:-0}"
  want R4_ESLINT_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — H5 生产构建（Vite `npm run build`，main.jsx → App-H5.jsx 路由表）
# ---------------------------------------------------------------------------
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  local out rc
  out="$(cd "$FM_DIR" && heavy 2400 npm run build 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -20

  # 构建必须真的产出 H5 入口（不是空跑）
  local bundle=0
  [ -f "$FM_DIR/dist/index.html" ] && bundle=1
  printf 'R5_DIST_INDEX=%s\n' "$bundle"
  want R5_H5_BUILD_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — 冒烟全量（jsdom，含本单新增用例）
# ---------------------------------------------------------------------------
run_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  local out rc
  out="$(cd "$FM_DIR" && heavy 2400 npm run smoke 2>&1)"
  rc=$?
  printf '%s\n' "$out" | grep -E 'Test Files|Tests |FAIL ' | tail -20

  local passed failed
  passed="$(printf '%s\n' "$out" | grep -oE 'Test Files +[0-9]+ passed' | tail -1 | grep -oE '[0-9]+' || true)"
  failed="$(printf '%s\n' "$out" | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | awk '{s+=$1} END {print s+0}')"

  want R6_SMOKE_EXIT 0 "$rc"
  want R6_SMOKE_PASSED_FILES_POSITIVE 1 "$([ "${passed:-0}" -gt 0 ] 2>/dev/null && echo 1 || echo 0)"
  want R6_SMOKE_FAILED_TOKENS 0 "${failed:-0}"
  return 0
}

# ---------------------------------------------------------------------------
# R7 — weapp 构建 + wxml 原生标签探针 + 页面产物存在
# ---------------------------------------------------------------------------
run_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_COMMIT" "$NODE_VERSION"

  local out rc
  out="$(cd "$FM_DIR" && heavy 2400 npm run build:weapp 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -20

  # 原生 HTML 交互/媒体标签在 weapp 不渲染（AGENTS.md 产物探针，base.wxml 除外）
  local native_hits=0 probe
  probe="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM_DIR/dist-weapp" --include='*.wxml' 2>/dev/null \
    | grep -v '/base\.wxml$' || true)"
  if [ -n "$probe" ]; then
    native_hits="$(printf '%s\n' "$probe" | awk 'NF' | wc -l | tr -d ' ')"
    printf '%s\n' "$probe" | head -10 | sed "s|$FM_DIR/||" | sed 's/^/native_tag_file: /'
  fi

  local page_bundle=0
  [ -f "$FM_DIR/$WEAPP_PAGE" ] && page_bundle=1

  want R7_WEAPP_BUILD_EXIT 0 "$rc"
  want R7_WEAPP_NATIVE_TAGS 0 "${native_hits:-0}"
  want R7_WEAPP_PAGE_BUNDLE 1 "$page_bundle"
  return 0
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
  r7) run_r7 ;;
esac
MODE_RC=$?

if [ "$MODE_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  bash "$REPO/scripts/contract-tokens.sh" --plan "$PLAN" --issue "$ISSUE" --verify || true
  verify_lib_result fail
  exit 1
fi

verify_lib_finish "$ISSUE"
exit $?
