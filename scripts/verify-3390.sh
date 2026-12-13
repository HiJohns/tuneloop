#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3390.sh — evidence runner for #3390
#   H5 其余 7 条路径参数路由未读取路径参数（#3389 同类，参数被静默丢弃）
#
# 用法：
#   bash scripts/verify-3390.sh r1   # 7 条路径参数形态经路由层重定向后加载目标对象 + 接线 props + 修前形态负例
#   bash scripts/verify-3390.sh r2   # 路径参数形态保留既有 query（instrument/resume_pending/consent）+ 丢 search 负例
#   bash scripts/verify-3390.sh r3   # canonical query 不回退 + canonical 身份 + #3389 回归
#   bash scripts/verify-3390.sh r4   # 两个改动源文件 ESLint（no-undef）
#   bash scripts/verify-3390.sh r5   # H5 生产构建（Vite `npm run build`）
#   bash scripts/verify-3390.sh r6   # 页面冒烟全量（jsdom，含本单新增用例）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3390），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（vitest / eslint / npm build）经 heavy-run.sh 走 host 锁，锁只包单条命令。
#   * 修前形态一律在用例内内联复刻（naive 组件），不从当前文件反推。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3390
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
APP_SRC="frontend-mobile/src/App-H5.jsx"
REDIRECT_SRC="frontend-mobile/src/routes/PathParamRedirect.jsx"
NEW_TEST="frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx"
FM_DIR="frontend-mobile"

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

# fix 提交（不可变历史对象；不依赖 HEAD 是否已含 evidence 提交）。
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log -1 --format=%H --grep='^fix(issue-3390)')" || FIX_REF=""
  [ -n "$FIX_REF" ] || FIX_REF="$(git log -1 --format=%H -- "$APP_SRC" "$REDIRECT_SRC")"
fi
[ -n "$FIX_REF" ] || { echo "ERROR: cannot resolve fix commit for #$ISSUE sources" >&2; exit 2; }
export FIX_REF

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
# R1 — 路径参数形态：接线 + 真实渲染/请求 + 修前形态负例 + weapp 入口图
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_REF" "$NODE_VERSION"

  run_vitest 1800 'R1'
  local out rc
  out="$(last_vitest_out)"; rc="$(last_vitest_rc)"

  want R1_CASES 7 "$(tok R1_CASES "$out")"
  want R1_ID_FETCH_HITS 7 "$(tok R1_ID_FETCH_HITS "$out")"
  want R1_WIRING_PROPS 7 "$(tok R1_WIRING_PROPS "$out")"
  want R1_NAIVE_PATH_FORM_RED 7 "$(tok R1_NAIVE_PATH_FORM_RED "$out")"
  want R1_WEAPP_IMPORT_HITS 0 "$(tok R1_WEAPP_IMPORT_HITS "$out")"
  want R1_VITEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R2 — 保留既有 query 串 + 页面真的收到 instrument + 丢 search 负例
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_REF" "$NODE_VERSION"

  run_vitest 1800 'R2'
  local out rc
  out="$(last_vitest_out)"; rc="$(last_vitest_rc)"

  want R2_SEARCH_PRESERVED 3 "$(tok R2_SEARCH_PRESERVED "$out")"
  want R2_PAGE_RECEIVES_INSTRUMENT 1 "$(tok R2_PAGE_RECEIVES_INSTRUMENT "$out")"
  want R2_NAIVE_DROP_SEARCH_RED 1 "$(tok R2_NAIVE_DROP_SEARCH_RED "$out")"
  want R2_VITEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — canonical query 形态 / canonical 身份 / #3389 回归
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_REF" "$NODE_VERSION"

  run_vitest 1800 'R3'
  local out rc
  out="$(last_vitest_out)"; rc="$(last_vitest_rc)"

  want R3_QUERY_FETCH_HITS 7 "$(tok R3_QUERY_FETCH_HITS "$out")"
  want R3_CANONICAL_IDENTITY 7 "$(tok R3_CANONICAL_IDENTITY "$out")"
  want R3_3389_REGRESSION 1 "$(tok R3_3389_REGRESSION "$out")"
  want R3_VITEST_EXIT 0 "$rc"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — 两个改动源文件 ESLint：no-undef 0、解析错误 0、文件数 2
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_REF" "$NODE_VERSION"

  local files=("src/App-H5.jsx" "src/routes/PathParamRedirect.jsx")
  local out rc
  out="$(cd "$FM_DIR" && heavy 900 node_modules/.bin/eslint --format json "${files[@]}" 2>&1)"
  rc=$?
  printf '%s\n' "$out" | head -c 1500; printf '\n'

  local counted no_undef parse_errors
  counted="$(printf '%s' "$out" | grep -o '"filePath"' | wc -l | tr -d ' ')"
  no_undef="$(printf '%s' "$out" | grep -o '"ruleId":"no-undef"' | wc -l | tr -d ' ')"
  parse_errors="$(printf '%s' "$out" | grep -o '"fatal":true' | wc -l | tr -d ' ')"

  want R4_ESLINT_FILES 2 "$counted"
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
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_REF" "$NODE_VERSION"

  local out rc
  out="$(cd "$FM_DIR" && heavy 2400 npm run build 2>&1)"
  rc=$?
  printf '%s\n' "$out" | tail -20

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
  printf 'fix_commit=%s\nnode=%s\n' "$FIX_REF" "$NODE_VERSION"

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
