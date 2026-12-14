#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3369.sh — evidence runner for #3369
#   H5 确认支付页（批量结算）点「+ 使用新地址」后，「详细地址 / 邮编」不可达。
#   根因：H5 生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，
#   `ScrollView` 即普通 `div`（`scrollY` 不生效），根层 `h-screen … overflow-hidden`
#   裁掉内容、固定底栏再盖住末尾。
#   修复：滚动容器显式 `flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`，
#   底部留白 = `computeBarClearance({ measuredHeight: 底栏 offsetHeight, fallback: 144 })`
#   写入容器 `paddingBottom`（`pb-36` 保留下限/兜底）。
#
# 用法：bash scripts/verify-3369.sh <r1|r2|r3|r4> [<row> ...]
#   r1  docs/evidence/3369/R1-h5-scroll.txt
#       H5 批量结算：滚动容器三项显式契约 + 逐字段可达可输入 + 留白接线（144/172/144）
#       + 三条自证伪负例（jsdom 真实 render + fireEvent + screen）。
#   r2  docs/evidence/3369/R2-weapp-parity.txt
#       weapp 副本同交互等价（spacer 在末尾 / 底栏在外 / 逐字段在场 / 未选市无「区」）
#       + 该副本不在 fix range 内。
#   r3  docs/evidence/3369/R3-lint-regression.txt
#       源码 ESLint `no-undef` 0 + 7 个既有/同域 checkout 用例零改写且全绿。
#   r4  docs/evidence/3369/R4-docs.txt
#       `docs/spec/ui/ui.md` §2.22 H5 条款 + `docs/cases/h5-weapp-differences.md` A28 扩写
#       + A27 未被覆盖 + weapp 副本零改动。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：生成证据时按 r1→r4 顺序跑一遍，
#     再按同一顺序跑第二遍即可全绿。
#   * 重命令（vitest / eslint）经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
#     Taro v4 必须 Node 22（Node 24 `module is not defined in ES module scope`）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3369.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3369.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3369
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
  # 非 nvm 安装（系统/发行版 Node）：已是 22.x 就直接复用其 bin 目录。
  _node_major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  if [ "$_node_major" = "22" ]; then
    NODE22_BIN="$(cd "$(dirname "$(command -v node)")" && pwd)"
  fi
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="fd442c42aa0e379b9e33fcde08bdfbd539faf077"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

FM="frontend-mobile"
H5_COPY="$FM/src/pages/Checkout.jsx"
WEAPP_COPY="$FM/src/pages-weapp/Checkout.jsx"
TEST_FILE="scripts/page-smoke/checkout-h5-scroll-3369.test.jsx"
UI_DOC="docs/spec/ui/ui.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

# 既有/同域 checkout 用例（本单零改写；#3371 的 weapp 底栏用例也是同域回归面）。
REGRESSION_FILES=(
  "scripts/page-smoke/checkout-address-save-2774.test.jsx"
  "scripts/page-smoke/checkout-batch-total-2436.test.jsx"
  "scripts/page-smoke/checkout-bottom-bar-3371.test.jsx"
  "scripts/page-smoke/checkout-duplicate-address-2979.test.jsx"
  "scripts/page-smoke/checkout-notice-styles-3081.test.jsx"
  "scripts/page-smoke/checkout-selection-3108.test.jsx"
  "scripts/page-smoke/checkout-selection-resolve-3110.test.jsx"
)

BASE_REF="$(git merge-base origin/develop HEAD 2>/dev/null || true)"
[ -n "$BASE_REF" ] || BASE_REF="$(git rev-parse HEAD)"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r1.log" rc
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'h5-scroll-3369' ) >"$log" 2>&1
  rc=$?
  cat "$log"
  verify_lib_emit "VITEST_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r2.log" rc touched untouched
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'weapp-parity-3369' ) >"$log" 2>&1
  rc=$?
  cat "$log"
  verify_lib_emit "WEAPP_RENDER_EXIT=$rc"

  touched="$(git diff --name-only "$BASE_REF"..HEAD -- "$WEAPP_COPY" 2>/dev/null | wc -l | tr -d ' ')"
  [ -n "$touched" ] || touched=0
  untouched=0
  [ "$touched" = "0" ] && untouched=1
  verify_lib_emit "WEAPP_COPY_UNTOUCHED=$untouched"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local eslint_log eslint_rc no_undef reg_log reg_rc reg_files reg_changed unchanged
  eslint_log="$WORK/r3-eslint.log"
  ( cd "$FM" && heavy npx eslint "src/pages/Checkout.jsx" ) >"$eslint_log" 2>&1
  eslint_rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$eslint_log" || true
  no_undef="$(grep -c 'no-undef' "$eslint_log" || true)"
  [ -n "$no_undef" ] || no_undef=0

  reg_log="$WORK/r3-regression.log"
  reg_files=0
  for f in "${REGRESSION_FILES[@]}"; do
    [ -f "$FM/$f" ] && reg_files=$((reg_files + 1))
  done
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js \
      "${REGRESSION_FILES[@]}" ) >"$reg_log" 2>&1
  reg_rc=$?
  echo "--- 既有 checkout 用例 (tail) ---"
  tail -n 20 "$reg_log" || true

  # 既有用例不得为本单“通过”而改写（M/D/R 计数必须为 0）。
  reg_changed="$(git diff --name-status "$BASE_REF"..HEAD -- "${REGRESSION_FILES[@]/#/$FM/}" 2>/dev/null | grep -cE '^[MDR]' || true)"
  [ -n "$reg_changed" ] || reg_changed=0
  unchanged=0
  [ "$reg_changed" = "0" ] && unchanged=1

  verify_lib_emit "ESLINT_EXIT=$eslint_rc"
  verify_lib_emit "ESLINT_NOUNDEF=$no_undef"
  verify_lib_emit "CHECKOUT_REGRESSION_FILES=$reg_files"
  verify_lib_emit "CHECKOUT_REGRESSION_EXIT=$reg_rc"
  verify_lib_emit "CHECKOUT_REGRESSION_UNCHANGED=$unchanged"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local spec reason carrier measure authority a28 a27 touched doc_untouched
  spec=0; reason=0; carrier=0; measure=0; authority=0; a28=0; a27=0
  grep -q 'H5 批量结算滚动容器' "$UI_DOC" && spec=1
  if grep -q 'taro-shim' "$UI_DOC" && grep -q 'div' "$UI_DOC" && grep -q 'scrollY' "$UI_DOC"; then
    reason=1
  fi
  if grep -q 'paddingBottom' "$UI_DOC" && grep -q 'spacer' "$UI_DOC"; then
    carrier=1
  fi
  if grep -q 'offsetHeight' "$UI_DOC" && grep -q 'ResizeObserver' "$UI_DOC"; then
    measure=1
  fi
  if grep -q 'computeBarClearance' "$UI_DOC" && grep -q '底栏实测高' "$UI_DOC"; then
    authority=1
  fi
  grep '^| A28' "$DIFF_DOC" | grep -q '#3369' && grep '^| A28' "$DIFF_DOC" | grep -q 'overflowY' && a28=1
  grep '^| A27' "$DIFF_DOC" | grep -q '#3377' && a27=1

  touched="$(git diff --name-only "$BASE_REF"..HEAD -- "$WEAPP_COPY" 2>/dev/null | wc -l | tr -d ' ')"
  [ -n "$touched" ] || touched=0
  doc_untouched=0
  [ "$touched" = "0" ] && doc_untouched=1

  echo "--- docs probe ---"
  grep -n 'H5 批量结算滚动容器' "$UI_DOC" || true
  grep -n '^| A28' "$DIFF_DOC" || true

  verify_lib_emit "DOCS_EXIT=0"
  verify_lib_emit "DOC_UI_H5_SCROLL_SPEC=$spec"
  verify_lib_emit "DOC_UI_SCROLL_REASON=$reason"
  verify_lib_emit "DOC_UI_H5_CARRIER=$carrier"
  verify_lib_emit "DOC_UI_H5_MEASURE=$measure"
  verify_lib_emit "DOC_UI_PAD_AUTHORITY=$authority"
  verify_lib_emit "DOC_H5WEAPP_A28_H5=$a28"
  verify_lib_emit "DOC_H5WEAPP_A27_UNCHANGED=$a27"
  verify_lib_emit "DOC_WEAPP_COPY_UNTOUCHED=$doc_untouched"
  verify_lib_finish "$ISSUE"
}

rc=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 || rc=1 ;;
    r2) row_r2 || rc=1 ;;
    r3) row_r3 || rc=1 ;;
    r4) row_r4 || rc=1 ;;
  esac
done
exit "$rc"
