#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3394.sh — evidence runner for #3394
#   H5 `/payment` 与 `/repair-quote` 缺参直达的「缺参终止态」：不再永久停在
#   「加载中...」、零业务请求、带参主链路零回归。
#
# 用法：bash scripts/verify-3394.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]
#   r1  docs/evidence/3394/R1-payment-missing-param.txt
#       jsdom 真实渲染（`@testing-library/react` `render(` + `MemoryRouter`）：
#       五缺参入口终止态 / 零业务请求 / `appeal` 缺 id 同终止 / 修前形态负例仍转圈。
#   r2  docs/evidence/3394/R2-repair-quote-missing-param.txt
#       同上，`/repair-quote` 两入口 + 修前形态负例。
#   r3  docs/evidence/3394/R3-with-param-regression.txt
#       带参主链路回归 + `membership`（无 id）豁免 + `discoverH5Routes()` 接线断言。
#   r4  docs/evidence/3394/R4-eslint.txt
#       两个改动源文件 ESLint 退出码与 `no-undef` 命中数。
#   r5  docs/evidence/3394/R5-h5-build.txt
#       `npm run build`（Vite H5 生产构建，Node 22）退出码。
#   r6  docs/evidence/3394/R6-smoke.txt
#       全量 `npm run smoke`（含本单新增用例）退出码 + 通过文件数/失败标记。
#   r7  docs/evidence/3394/R7-weapp-probe.txt
#       `npm run build:weapp` 退出码 + wxml 原生 HTML 标签探针 + 两页产物存在。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：生成证据时按 r1→r7 顺序跑完，
#     再按同一顺序跑一遍即可全绿。
#   * 重命令（vitest / npm build / eslint）经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
#     Taro v4 必须 Node 22（Node 24 → `module is not defined in ES module scope`）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-7]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3394.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3394.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3394
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# Taro v4 只支持 Node 22（Node 24 → `module is not defined in ES module scope`）。
NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
fi
if [ -z "$NODE22_BIN" ]; then
  # 回退：PATH 上的 node 已是 v22 时直接使用（node 由 nvm/system 提供，路径不固定）。
  if node -v 2>/dev/null | grep -qE '^v22\.'; then
    NODE22_BIN="$(dirname "$(command -v node)")"
  fi
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="bf590d23648dfd3c945404a4bf9acaed5de775cb"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

FM="frontend-mobile"
PAYMENT="$FM/src/pages/Payment.jsx"
REPAIR_QUOTE="$FM/src/pages/RepairQuote.jsx"
TEST_FILE="scripts/page-smoke/missing-param-terminal-3394.test.jsx"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# 单行渲染证据：单文件 + 用例名过滤（`-t '^R<N> '`）。
row_render() { # <row-id>
  local row="$1" token log rc
  token="$(printf '%s' "$row" | tr '[:lower:]' '[:upper:]')"
  verify_lib_provenance "$ISSUE" || return 2
  log="$WORK/${row}.log"
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t "^${token} " ) >"$log" 2>&1
  rc=$?
  # 逐行回放 vitest 输出（用例自身 emit 的 token 也在这里）。
  cat "$log"
  verify_lib_emit "${token}_VITEST_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r1() {
  row_render r1
}

row_r2() {
  row_render r2
}

row_r3() {
  row_render r3
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r4.log" rc no_undef files
  files=0
  for f in "$PAYMENT" "$REPAIR_QUOTE"; do [ -f "$f" ] && files=$((files + 1)); done
  ( cd "$FM" && heavy npx eslint src/pages/Payment.jsx src/pages/RepairQuote.jsx ) >"$log" 2>&1
  rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$log" || true
  no_undef="$(grep -c 'no-undef' "$log" || true)"
  [ -n "$no_undef" ] || no_undef=0
  verify_lib_emit "R4_ESLINT_EXIT=$rc"
  verify_lib_emit "R4_ESLINT_NO_UNDEF=$no_undef"
  verify_lib_emit "R4_ESLINT_FILES=$files"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r5.log" rc
  ( cd "$FM" && heavy npm run build ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build (tail) ---"
  tail -n 20 "$log" || true
  verify_lib_emit "R5_H5_BUILD_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r6.log" rc passed_files failed_tokens
  ( cd "$FM" && heavy npm run smoke ) >"$log" 2>&1
  rc=$?
  echo "--- npm run smoke (tail) ---"
  tail -n 30 "$log" || true
  # vitest 汇总行：` Test Files  63 passed (63)` / `... 1 failed | 62 passed (63)`
  passed_files="$(grep -oE 'Test Files[[:space:]]+.*' "$log" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed_files" ] || passed_files=0
  if [ "$passed_files" -gt 0 ]; then passed_files=1; else passed_files=0; fi
  failed_tokens="$(grep -cE '^[[:space:]]*Test Files[[:space:]]+.*[0-9]+ failed' "$log" || true)"
  [ -n "$failed_tokens" ] || failed_tokens=0
  verify_lib_emit "R6_SMOKE_EXIT=$rc"
  verify_lib_emit "R6_SMOKE_PASSED_FILES_POSITIVE=$passed_files"
  verify_lib_emit "R6_SMOKE_FAILED_TOKENS=$failed_tokens"
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r7.log" rc native_tags page_hit pages=0
  ( cd "$FM" && heavy npm run build:weapp ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build:weapp (tail) ---"
  tail -n 20 "$log" || true

  native_tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  native_tags="${native_tags:-0}"

  for page in payment repair-quote; do
    if [ -f "$FM/dist-weapp/pages-weapp/$page/index.js" ]; then
      pages=$((pages + 1))
      echo "PROBE: dist-weapp/pages-weapp/$page/index.js present"
    else
      echo "PROBE: dist-weapp/pages-weapp/$page/index.js MISSING"
    fi
  done
  page_hit="$pages"

  echo "--- wxml native-tag probe ---"
  if [ "$native_tags" = "0" ]; then
    echo "PROBE: no native HTML tags in dist-weapp/*.wxml (base.wxml excluded)"
  else
    { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' || true
  fi

  verify_lib_emit "R7_WEAPP_BUILD_EXIT=$rc"
  verify_lib_emit "R7_WEAPP_NATIVE_TAGS=$native_tags"
  verify_lib_emit "R7_WEAPP_PAGE_BUNDLE=$page_hit"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-payment-missing-param.txt" ;;
    r2) artifact="$OUT_DIR/R2-repair-quote-missing-param.txt" ;;
    r3) artifact="$OUT_DIR/R3-with-param-regression.txt" ;;
    r4) artifact="$OUT_DIR/R4-eslint.txt" ;;
    r5) artifact="$OUT_DIR/R5-h5-build.txt" ;;
    r6) artifact="$OUT_DIR/R6-smoke.txt" ;;
    r7) artifact="$OUT_DIR/R7-weapp-probe.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  # 合同命令不含重定向（计划冻结）：runner 自身 tee 到仓库可见产物，
  # 保证 `bash scripts/verify-3394.sh r<N>` 单条命令即可产出可对账 artifact。
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
      r6) row_r6 ;;
      r7) row_r7 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
