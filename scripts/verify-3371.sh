#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3371.sh — evidence runner for #3371
#   确认支付页（weapp）新建收货地址表单不可达：内容区底部留白是常量，固定底栏高度
#   由内容（协议文案换行行数）决定 → 底栏盖住「+ 使用新地址」与「详细地址 / 邮编」。
#   修复：留白 = max(实测底栏高度 + 16, 176/144)；单件载体 = 根容器 paddingBottom，
#   批量载体 = 滚动内容末尾 spacer。
#
# 用法：bash scripts/verify-3371.sh <r1|r2|r3|r4> [<row> ...]
#   r1  docs/evidence/3371/R1-batch-clearance.txt
#       批量分支：spacer 归属/高度联动（144 → 216 → 144）、入口可点、字段在滚动容器内、
#       底栏在容器外且保持浮层（jsdom 真实 render + fireEvent + screen）。
#   r2  docs/evidence/3371/R2-single-clearance.txt
#       单件分支：根容器 paddingBottom 联动（176 → 216 → 176）、字段在场、底栏 fixed。
#   r3  docs/evidence/3371/R3-lint-regression.txt
#       变更文件 ESLint `no-undef` 0 + 既有 6 个 checkout 用例零改写且全绿 + H5 副本零改动。
#   r4  docs/evidence/3371/R4-docs.txt
#       `docs/spec/ui/ui.md` 新增留白口径 + `docs/cases/h5-weapp-differences.md` 差异行。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：生成证据时按 r1→r4 顺序跑一遍，
#     再按同一顺序跑第二遍即可全绿（gate 内各 affected-cmd 在 artifact 已落盘时逐条 exit 0）。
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
      echo "usage: bash scripts/verify-3371.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3371.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3371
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
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="1485b1c5e7c28946f43226c0f6db5d3ab23afd01"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

FM="frontend-mobile"
PAGE="$FM/src/pages-weapp/Checkout.jsx"
LAYOUT="$FM/src/utils/scrollLayout.js"
H5_COPY="$FM/src/pages/Checkout.jsx"
TEST_FILE="scripts/page-smoke/checkout-bottom-bar-3371.test.jsx"
UI_DOC="docs/spec/ui/ui.md"
DIFF_DOC="docs/cases/h5-weapp-differences.md"

# 既有 checkout 用例（本单零改写）。
REGRESSION_FILES=(
  "scripts/page-smoke/checkout-address-save-2774.test.jsx"
  "scripts/page-smoke/checkout-batch-total-2436.test.jsx"
  "scripts/page-smoke/checkout-duplicate-address-2979.test.jsx"
  "scripts/page-smoke/checkout-notice-styles-3081.test.jsx"
  "scripts/page-smoke/checkout-selection-3108.test.jsx"
  "scripts/page-smoke/checkout-selection-resolve-3110.test.jsx"
)

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r1.log" rc
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'bottom-bar-3371: batch' ) >"$log" 2>&1
  rc=$?
  cat "$log"
  verify_lib_emit "BATCH_VITEST_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r2.log" rc
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'bottom-bar-3371: single' ) >"$log" 2>&1
  rc=$?
  cat "$log"
  verify_lib_emit "SINGLE_VITEST_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local base eslint_log eslint_rc no_undef reg_log reg_rc reg_files unchanged h5_touched reg_changed
  base="$(git merge-base origin/develop HEAD 2>/dev/null || true)"
  [ -n "$base" ] || base="$(git rev-parse HEAD)"

  eslint_log="$WORK/r3-eslint.log"
  ( cd "$FM" && heavy npx eslint "src/pages-weapp/Checkout.jsx" "src/utils/scrollLayout.js" ) >"$eslint_log" 2>&1
  eslint_rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$eslint_log" || true
  no_undef="$(grep -c 'no-undef' "$eslint_log" || true)"
  [ -n "$no_undef" ] || no_undef=0

  reg_log="$WORK/r3-regression.log"
  reg_files=0
  reg_changed=0
  for f in "${REGRESSION_FILES[@]}"; do
    [ -f "$FM/$f" ] && reg_files=$((reg_files + 1))
  done
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js \
      "${REGRESSION_FILES[@]}" ) >"$reg_log" 2>&1
  reg_rc=$?
  echo "--- 既有 checkout 用例 (tail) ---"
  tail -n 20 "$reg_log" || true

  # 既有用例不得为本单“通过”而改写（M/D/R 计数必须为 0）。
  reg_changed="$(git diff --name-status "$base"..HEAD -- "${REGRESSION_FILES[@]/#/$FM/}" 2>/dev/null | grep -cE '^[MDR]' || true)"
  [ -n "$reg_changed" ] || reg_changed=0
  unchanged=0
  [ "$reg_changed" = "0" ] && unchanged=1

  # H5 副本归 #3369：本单 fix range 不得触碰。
  h5_touched="$(git diff --name-only "$base"..HEAD -- "$H5_COPY" 2>/dev/null | wc -l | tr -d ' ')"
  h5_touched="${h5_touched:-0}"
  local h5_untouched=0
  [ "$h5_touched" = "0" ] && h5_untouched=1

  verify_lib_emit "ESLINT_EXIT=$eslint_rc"
  verify_lib_emit "ESLINT_NOUNDEF=$no_undef"
  verify_lib_emit "CHECKOUT_REGRESSION_FILES=$reg_files"
  verify_lib_emit "CHECKOUT_REGRESSION_EXIT=$reg_rc"
  verify_lib_emit "CHECKOUT_REGRESSION_UNCHANGED=$unchanged"
  verify_lib_emit "H5_COPY_UNTOUCHED=$h5_untouched"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local ui_hit formula diff_hit
  # `#3371` + 实测 + 底部留白 + 两个下限（176/144）同时在场。
  ui_hit=0
  if grep -q '#3371' "$UI_DOC" \
    && grep -q '实测' "$UI_DOC" \
    && grep -q '底部留白' "$UI_DOC" \
    && grep -q '176' "$UI_DOC" \
    && grep -q '144' "$UI_DOC"; then
    ui_hit=1
  fi
  # 公式必须同时含 max( / + 16 / 下限，避免只写下限不写联动。
  formula=0
  if grep -q 'max(' "$UI_DOC" && grep -q '+ 16' "$UI_DOC" && grep -q '下限' "$UI_DOC"; then
    formula=1
  fi
  diff_hit=0
  if grep -q '#3371' "$DIFF_DOC" && grep -q '实测' "$DIFF_DOC" && grep -q '底栏' "$DIFF_DOC"; then
    diff_hit=1
  fi
  echo "--- docs probe ---"
  grep -n '#3371' "$UI_DOC" "$DIFF_DOC" || true
  verify_lib_emit "DOCS_EXIT=0"
  verify_lib_emit "DOC_UI_CLEARANCE_SPEC=$ui_hit"
  verify_lib_emit "DOC_UI_MEASURED_FORMULA=$formula"
  verify_lib_emit "DOC_H5WEAPP_3371=$diff_hit"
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
