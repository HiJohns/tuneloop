#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3381.sh — evidence runner for #3381
#   H5 横向 ScrollView（scrollX）缺 overflow 契约 → MyLeases 子筛选条撑宽页面、无法横滑
#
# 用法：bash scripts/verify-3381.sh <r1|r2|r3|r4|r5|r6> [<row> ...]
#   r1  docs/evidence/3381/R1-contract.txt
#       taro-shim.js 的 ScrollView 横向契约组件级 jsdom 用例（横向 / 纵向中性 / style 合并 /
#       标记 / 调用方覆盖三态）
#   r2  docs/evidence/3381/R2-layout.txt
#       真实 Chromium 布局正例：视口 375×667、真实 Tailwind 产物、真实 MyLeases.jsx + shim；
#       页面不被撑宽、chips 条可横滑、chip 可点并改筛
#   r3  docs/evidence/3381/R3-negative.txt
#       负例红绿：运行时剥离契约锚点块后的 shim 副本，同一夹具页面被撑宽且容器不可横滑
#   r4  docs/evidence/3381/R4-regression.txt
#       既有 3 个 page-smoke 用例回归且 3 个文件未被本单改动
#   r5  docs/evidence/3381/R5-docs.txt
#       文档口径：§2 横向滚动差异行 + C6 收敛 + ui.md §2.1a 新准则
#   r6  docs/evidence/3381/R6-static.txt
#       ESLint + weapp 构建链无 shim alias + 调用点/weapp 副本零改动 + 页面层零 overflowX
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / eslint / 真实 Chromium 夹具）经 heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（全量由 Gate-Board #2450 承担）。
#
# 产物生成顺序（重要）：`verify_lib_finish` 会对账全部合同行，在其余产物落盘前先跑的
# 行必然打印 RESULT: FAIL（预期）。推荐首次顺序：
#   r5 → r6 → r4 → r1 → r3 → r2（此时六份产物齐备，r2 判绿），再按任意顺序重跑一遍全绿。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3381.sh <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3381.sh <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3381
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

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ff1d7404dcaed4fdd52bfbc856862003212737f3"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; break; fi
  done
  node -v 2>/dev/null || echo unknown
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  return 1
}

emit() {
  verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# log_token NAME LOG [DEFAULT] — 采集 `NAME=<int>`（vitest reporter 可能给行加前缀/缩进）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# run_vitest <log> <test-file...> — 缺基础设施时显式判红（不 skip 过绿）。
run_vitest() {
  local log="$1"
  shift
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found" > "$log"
    return 2
  fi
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3381 R1：ScrollView 横向契约组件级（jsdom render）"
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    for t in WRAPPER_SCROLLX_OVERFLOWX WRAPPER_SCROLLX_OVERFLOWY WRAPPER_SCROLLY_UNAFFECTED \
             WRAPPER_STYLE_MERGED WRAPPER_MARKER; do emit "$t" 0; done
    emit VITEST_EXIT_WRAPPER 2
    verify_lib_finish "$ISSUE"
    return 2
  fi
  run_vitest "$WORK/vitest-r1.log" scripts/page-smoke/scrollx-contract-3381.test.jsx
  local rc=$?
  strip_ansi "$WORK/vitest-r1.log" > "$WORK/vitest-r1.clean.log"
  grep -E "^(WRAPPER_|Tests |Test Files |not ok|FAIL)" "$WORK/vitest-r1.clean.log" | tail -25
  emit WRAPPER_SCROLLX_OVERFLOWX "$(log_token WRAPPER_SCROLLX_OVERFLOWX "$WORK/vitest-r1.clean.log" 0)"
  emit WRAPPER_SCROLLX_OVERFLOWY "$(log_token WRAPPER_SCROLLX_OVERFLOWY "$WORK/vitest-r1.clean.log" 0)"
  emit WRAPPER_SCROLLY_UNAFFECTED "$(log_token WRAPPER_SCROLLY_UNAFFECTED "$WORK/vitest-r1.clean.log" 0)"
  emit WRAPPER_STYLE_MERGED "$(log_token WRAPPER_STYLE_MERGED "$WORK/vitest-r1.clean.log" 0)"
  emit WRAPPER_MARKER "$(log_token WRAPPER_MARKER "$WORK/vitest-r1.clean.log" 0)"
  emit VITEST_EXIT_WRAPPER "$rc"
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -40 "$WORK/vitest-r1.clean.log" >&2
  fi
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3381 R2：真实 Chromium 布局正例（视口 375x667；真实 Tailwind CSS + MyLeases.jsx + shim）"
  local out_dir="$WORK/layout-main" log="$WORK/layout-main.log" rc
  mkdir -p "$out_dir"
  (
    cd "$REPO" || exit 2
    node22_env >/dev/null
    heavy node scripts/verify-3381-layout.mjs main "$out_dir"
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$WORK/layout-main.clean.log"
  grep -E "^(HARNESS_|PAGE_|CHIPS_|CHIP_|RENDER_|DETAILS=|#)" "$WORK/layout-main.clean.log" | tail -30
  emit PAGE_OVERFLOW_PX "$(log_token PAGE_OVERFLOW_PX "$WORK/layout-main.clean.log" 0)"
  emit CHIPS_SCROLLABLE "$(log_token CHIPS_SCROLLABLE "$WORK/layout-main.clean.log" 0)"
  emit CHIPS_SCROLLED "$(log_token CHIPS_SCROLLED "$WORK/layout-main.clean.log" 0)"
  emit CHIPS_COUNT "$(log_token CHIPS_COUNT "$WORK/layout-main.clean.log" 0)"
  emit CHIP_CLICK_REQUESTS "$(log_token CHIP_CLICK_REQUESTS "$WORK/layout-main.clean.log" 0)"
  emit RENDER_ERRORS "$(log_token RENDER_ERRORS "$WORK/layout-main.clean.log" 0)"
  if [ "$rc" -eq 0 ]; then
    emit HARNESS_EXIT 0
  else
    echo "HARNESS_FAILURE: verify-3381-layout main exit=$rc" >&2
    tail -30 "$WORK/layout-main.clean.log" >&2
    emit HARNESS_EXIT "$rc"
  fi
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3381 R3：剥离横向契约锚点块后的负例（同一真实 Chromium 夹具）"
  local out_dir="$WORK/layout-plant" log="$WORK/layout-plant.log" rc
  mkdir -p "$out_dir"
  (
    cd "$REPO" || exit 2
    node22_env >/dev/null
    heavy node scripts/verify-3381-layout.mjs plant "$out_dir"
  ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$WORK/layout-plant.clean.log"
  grep -E "^(HARNESS_|PLANT_|DETAILS=|#)" "$WORK/layout-plant.clean.log" | tail -30
  if [ "$rc" -eq 2 ]; then
    echo "PLANT_INFRA_ERROR: verify-3381-layout plant exit 2 (不得判负例成立)" >&2
    tail -30 "$WORK/layout-plant.clean.log" >&2
    emit PLANT_PAGE_OVERFLOW_GT0 0
    emit PLANT_CHIPS_SCROLLED 0
    emit PLANT_RENDER_ERRORS 0
    emit HARNESS_PLANT_EXIT 2
    verify_lib_finish "$ISSUE"
    return 2
  fi
  emit PLANT_PAGE_OVERFLOW_GT0 "$(log_token PLANT_PAGE_OVERFLOW_GT0 "$WORK/layout-plant.clean.log" 0)"
  emit PLANT_CHIPS_SCROLLED "$(log_token PLANT_CHIPS_SCROLLED "$WORK/layout-plant.clean.log" 0)"
  emit PLANT_RENDER_ERRORS "$(log_token PLANT_RENDER_ERRORS "$WORK/layout-plant.clean.log" 0)"
  if [ "$rc" -eq 0 ]; then
    emit HARNESS_PLANT_EXIT 0
  else
    echo "HARNESS_PLANT_FAILURE: verify-3381-layout plant exit=$rc" >&2
    tail -30 "$WORK/layout-plant.clean.log" >&2
    emit HARNESS_PLANT_EXIT "$rc"
  fi
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3381 R4：既有 page-smoke 用例回归（3 个文件未改动）"
  local tests=(
    scripts/page-smoke/smoke.test.jsx
    scripts/page-smoke/home-scroll-layout.test.jsx
    scripts/page-smoke/instrument-loss-2615.test.jsx
  )
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit REGRESSION_FILES 0
    emit REGRESSION_EXIT 2
    emit REGRESSION_UNCHANGED 0
    verify_lib_finish "$ISSUE"
    return 2
  fi
  run_vitest "$WORK/vitest-r4.log" "${tests[@]}"
  local rc=$?
  strip_ansi "$WORK/vitest-r4.log" > "$WORK/vitest-r4.clean.log"
  grep -E "^(Tests |Test Files |not ok|FAIL)" "$WORK/vitest-r4.clean.log" | tail -10
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -40 "$WORK/vitest-r4.clean.log" >&2
  fi

  local files=0 t
  for t in "${tests[@]}"; do
    [ -f "frontend-mobile/$t" ] && files=$((files + 1))
  done

  local base changed unchanged=1
  base="$(git merge-base origin/develop HEAD 2>/dev/null || git rev-parse origin/develop 2>/dev/null || true)"
  changed="$(git diff --name-only "$base" HEAD 2>/dev/null || true)"
  for t in "${tests[@]}"; do
    if printf '%s\n' "$changed" | grep -Fxq -- "frontend-mobile/$t"; then
      echo "REGRESSION_FILE_MODIFIED=$t"
      unchanged=0
    fi
  done

  emit REGRESSION_FILES "$files"
  emit REGRESSION_EXIT "$rc"
  emit REGRESSION_UNCHANGED "$unchanged"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3381 R5：文档口径（h5-weapp-differences §2/§4 + ui.md §2.1a）"
  local diff_doc="docs/cases/h5-weapp-differences.md"
  local ui_doc="docs/spec/ui/ui.md"

  awk '/^## 2\. /{on=1} on && /^### 2\.1 /{exit} on{print}' "$diff_doc" > "$WORK/diff-section2.md"
  local row_count=0 line
  while IFS= read -r line; do
    if printf '%s' "$line" | grep -Fq 'scrollX' \
      && printf '%s' "$line" | grep -Fq 'overflowX' \
      && printf '%s' "$line" | grep -Fq 'overflowY' \
      && printf '%s' "$line" | grep -Fq 'data-scroll-x' \
      && printf '%s' "$line" | grep -Fq '语义等价'; then
      row_count=$((row_count + 1))
      echo "DIFF_ROW: $(printf '%s' "$line" | cut -c1-120)"
    fi
  done < "$WORK/diff-section2.md"
  local diff_table_row=0
  [ "$row_count" -eq 1 ] && diff_table_row=1

  local c6_resolved=0 c6_count
  c6_count="$(grep -E '^\| C6 \|' "$diff_doc" | grep -F '#3381' | grep -F '已收敛' | wc -l | tr -d ' ')"
  [ "$c6_count" -eq 1 ] && c6_resolved=1

  awk '/^### 2\.1a /{on=1} on && /^### 2\.1b /{exit} on{print}' "$ui_doc" > "$WORK/ui-section2-1a.md"
  local ui_count=0
  while IFS= read -r line; do
    if printf '%s' "$line" | grep -Fq 'scrollX' \
      && printf '%s' "$line" | grep -Fq 'taro-shim' \
      && printf '%s' "$line" | grep -Fq '禁止'; then
      ui_count=$((ui_count + 1))
      echo "UI_ROW: $(printf '%s' "$line" | cut -c1-120)"
    fi
  done < "$WORK/ui-section2-1a.md"
  local ui_spec=0
  [ "$ui_count" -eq 1 ] && ui_spec=1

  local docs_exit=1
  if [ "$diff_table_row" = "1" ] && [ "$c6_resolved" = "1" ] && [ "$ui_spec" = "1" ]; then
    docs_exit=0
  fi
  echo "# DIFF_TABLE_SCROLLX_ROW count=$row_count; C6 resolved count=$c6_count; UI_SPEC_SCROLL_X count=$ui_count"

  emit DIFF_TABLE_SCROLLX_ROW "$diff_table_row"
  emit DIFF_C6_RESOLVED "$c6_resolved"
  emit UI_SPEC_SCROLL_X "$ui_spec"
  emit DOCS_EXIT "$docs_exit"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3381 R6：静态隔离（ESLint + weapp 中性 + 单一 owner）"
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit ESLINT_EXIT 2
    emit LINT_NO_UNDEF 0
    emit WEAPP_SHIM_ALIAS 0
    emit CALLSITE_UNCHANGED 0
    emit WEAPP_COPY_UNCHANGED 0
    emit PAGE_LEVEL_OVERFLOWX 0
    verify_lib_finish "$ISSUE"
    return 2
  fi
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
    emit ESLINT_EXIT 2
    emit LINT_NO_UNDEF 0
    emit WEAPP_SHIM_ALIAS 0
    emit CALLSITE_UNCHANGED 0
    emit WEAPP_COPY_UNCHANGED 0
    emit PAGE_LEVEL_OVERFLOWX 0
    verify_lib_finish "$ISSUE"
    return 2
  fi

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/eslint src/taro-shim.js
  ) > "$WORK/eslint-shim.log" 2>&1
  local eslint_shim_rc=$?
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/eslint --no-ignore scripts/page-smoke/scrollx-contract-3381.test.jsx
  ) > "$WORK/eslint-test.log" 2>&1
  local eslint_test_rc=$?
  strip_ansi "$WORK/eslint-shim.log" > "$WORK/eslint.clean.log"
  strip_ansi "$WORK/eslint-test.log" >> "$WORK/eslint.clean.log"
  cat "$WORK/eslint.clean.log"
  local eslint_exit="$eslint_shim_rc"
  [ "$eslint_test_rc" -ne 0 ] && eslint_exit="$eslint_test_rc"
  local no_undef
  no_undef="$(grep -c "no-undef" "$WORK/eslint.clean.log" 2>/dev/null || true)"
  no_undef="${no_undef:-0}"

  local weapp_alias
  weapp_alias="$(grep -c '@tarojs/components' frontend-mobile/config/index.js 2>/dev/null || true)"
  weapp_alias="${weapp_alias:-0}"

  local base changed callsite_unchanged=1 weapp_copy_unchanged=1
  base="$(git merge-base origin/develop HEAD 2>/dev/null || git rev-parse origin/develop 2>/dev/null || true)"
  changed="$(git diff --name-only "$base" HEAD 2>/dev/null || true)"
  if printf '%s\n' "$changed" | grep -Fxq -- 'frontend-mobile/src/pages/MyLeases.jsx'; then
    callsite_unchanged=0
  fi
  if printf '%s\n' "$changed" | grep -Fxq -- 'frontend-mobile/src/pages-weapp/MyLeases.jsx'; then
    weapp_copy_unchanged=0
  fi

  local page_overflowx
  page_overflowx="$(grep -h -o 'overflowX' frontend-mobile/src/pages/*.jsx 2>/dev/null | wc -l | tr -d ' ')"
  page_overflowx="${page_overflowx:-0}"

  emit ESLINT_EXIT "$eslint_exit"
  emit LINT_NO_UNDEF "$no_undef"
  emit WEAPP_SHIM_ALIAS "$weapp_alias"
  emit CALLSITE_UNCHANGED "$callsite_unchanged"
  emit WEAPP_COPY_UNCHANGED "$weapp_copy_unchanged"
  emit PAGE_LEVEL_OVERFLOWX "$page_overflowx"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-contract.txt" ;;
    r2) artifact="$OUT_DIR/R2-layout.txt" ;;
    r3) artifact="$OUT_DIR/R3-negative.txt" ;;
    r4) artifact="$OUT_DIR/R4-regression.txt" ;;
    r5) artifact="$OUT_DIR/R5-docs.txt" ;;
    r6) artifact="$OUT_DIR/R6-static.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
      r5) row_r5 ;;
      r6) row_r6 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
