#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3476.sh — evidence runner for #3476
#   StaffOrders 子筛选条迁移 <ScrollView scrollX> + 页面层 overflowX/overflow-x-auto 静态守卫
#
# 用法：bash scripts/verify-3476.sh <r1|r2|r3|r4> [<row> ...]
#   r1  docs/evidence/3476/R1-static-guard.txt
#       页面层 overflowX / overflow-x-auto 静态守卫清零 + 红绿 selftest + 基线红样
#   r2  docs/evidence/3476/R2-h5-render.txt
#       H5 jsdom 真实渲染 StaffOrders：scrollX 契约、8 chips、点击「租赁中」改筛
#   r3  docs/evidence/3476/R3-weapp-build.txt
#       weapp fresh build 产物探针（Node 22 build:weapp）
#   r4  docs/evidence/3476/R4-regression.txt
#       既有 jsdom 用例回归（#3372 触底分页 + #3381 scrollX 契约，两文件零改动）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL（verify_lib_finish 对账；
#     token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（vitest / build:weapp）经 heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量 `npm run smoke` / `go test ./...`（全量由 Gate-Board #2450 承担）。
#
# 产物生成顺序（重要）：`verify_lib_finish` 会对账全部合同行，在其余产物落盘前先跑的
# 行必然打印 RESULT: FAIL（预期）。推荐首次顺序：r1 → r2 → r3 → r4，
# 四份产物齐备后再按任意顺序重跑一遍即全绿。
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
      echo "usage: bash scripts/verify-3476.sh <r1|r2|r3|r4> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3476.sh <r1|r2|r3|r4> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3476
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
FIX_COMMIT_PIN="15f0d486c16910cf326bcfa94146b435e87dd828"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
  echo "MISSING_INFRA: Node 22 not found under $HOME/.nvm/versions/node/v22.*" >&2
  return 1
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

# log_token NAME FILE [DEFAULT] — 采集 `NAME=<int>`（vitest reporter 可能给行加前缀/缩进）。
log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

# text_token NAME TEXT [DEFAULT] — 从命令输出文本采集 `NAME=<int>`。
text_token() {
  local name="$1" text="$2" fallback="${3:-999}" value
  value="$(printf '%s\n' "$text" | grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" 2>/dev/null \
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
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1
}

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3476 R1：页面层 overflowX / overflow-x-auto 静态守卫清零 + 红绿 selftest + 基线红样"

  local guard_out guard_rc
  guard_out="$(bash "$REPO/scripts/check-page-horizontal-overflow.sh" --root frontend-mobile/src/pages 2>&1)"
  guard_rc=$?
  printf '%s\n' "$guard_out"

  local pv ox oa scanned scanned_ok
  pv="$(text_token PAGE_OVERFLOW_VIOLATIONS "$guard_out" 999)"
  ox="$(text_token OVERFLOWX_HITS "$guard_out" 999)"
  oa="$(text_token OVERFLOW_X_AUTO_HITS "$guard_out" 999)"
  scanned="$(text_token SCANNED_FILES "$guard_out" 0)"
  scanned_ok=0
  if [ "$scanned" -gt 0 ] 2>/dev/null; then scanned_ok=1; fi

  local bad_dir="$WORK/r1-bad" good_dir="$WORK/r1-good"
  mkdir -p "$bad_dir" "$good_dir"
  cat > "$bad_dir/legacy.jsx" <<'EOF'
import { View } from '@tarojs/components'
export default function Legacy() {
  return <View className="flex gap-2 overflow-x-auto" />
}
EOF
  cat > "$bad_dir/inline.jsx" <<'EOF'
export default function Inline() {
  return <div style={{ overflowX: 'auto' }} />
}
EOF
  cat > "$good_dir/ok.jsx" <<'EOF'
import { ScrollView, View } from '@tarojs/components'
// overflowX: 'auto' (comment must be ignored)
/* overflow-x-auto (comment must be ignored) */
export default function Ok() {
  return <ScrollView scrollX><View className="flex gap-2 whitespace-nowrap" /></ScrollView>
}
EOF

  local red_out red_rc red_pv red_ox red_oa
  red_out="$(bash "$REPO/scripts/check-page-horizontal-overflow.sh" --root "$bad_dir" 2>&1)"
  red_rc=$?
  red_pv="$(text_token PAGE_OVERFLOW_VIOLATIONS "$red_out" 999)"
  red_ox="$(text_token OVERFLOWX_HITS "$red_out" 999)"
  red_oa="$(text_token OVERFLOW_X_AUTO_HITS "$red_out" 999)"
  echo "SELFTEST_RED: exit=$red_rc violations=$red_pv overflowx=$red_ox overflow_x_auto=$red_oa"

  local selftest_red=0 selftest_x=0 selftest_auto=0
  if [ "$red_rc" -eq 1 ] && [ "$red_pv" -eq 2 ]; then selftest_red=1; fi
  if [ "$red_ox" -eq 1 ]; then selftest_x=1; fi
  if [ "$red_oa" -eq 1 ]; then selftest_auto=1; fi

  local green_out green_rc green_pv green_ok=0
  green_out="$(bash "$REPO/scripts/check-page-horizontal-overflow.sh" --root "$good_dir" 2>&1)"
  green_rc=$?
  green_pv="$(text_token PAGE_OVERFLOW_VIOLATIONS "$green_out" 999)"
  echo "SELFTEST_GREEN: exit=$green_rc violations=$green_pv"
  if [ "$green_rc" -eq 0 ] && [ "$green_pv" -eq 0 ]; then green_ok=1; fi

  local bad_root_rc
  bash "$REPO/scripts/check-page-horizontal-overflow.sh" --root "$WORK/r1-missing-root" >/dev/null 2>&1
  bad_root_rc=$?

  local base base_out base_rc base_pv base_auto base_red=0 base_auto_ok=0
  base="$(git merge-base origin/develop HEAD 2>/dev/null || git rev-parse origin/develop 2>/dev/null || true)"
  mkdir -p "$WORK/r1-baseline"
  if [ -n "$base" ] && git cat-file -e "$base:frontend-mobile/src/pages/StaffOrders.jsx" 2>/dev/null; then
    git show "$base:frontend-mobile/src/pages/StaffOrders.jsx" > "$WORK/r1-baseline/StaffOrders.jsx"
    base_out="$(bash "$REPO/scripts/check-page-horizontal-overflow.sh" --root "$WORK/r1-baseline" 2>&1)"
    base_rc=$?
    base_pv="$(text_token PAGE_OVERFLOW_VIOLATIONS "$base_out" 999)"
    base_auto="$(text_token OVERFLOW_X_AUTO_HITS "$base_out" 999)"
    echo "BASELINE_RED: base=${base:0:12} exit=$base_rc violations=$base_pv overflow_x_auto=$base_auto"
    if [ "$base_rc" -eq 1 ]; then base_red=1; fi
    if [ "$base_auto" -eq 1 ]; then base_auto_ok=1; fi
  else
    echo "BASELINE_RED: base file unavailable (base=${base:-none})"
  fi

  emit GUARD_EXIT "$guard_rc"
  emit PAGE_OVERFLOW_VIOLATIONS "$pv"
  emit OVERFLOWX_HITS "$ox"
  emit OVERFLOW_X_AUTO_HITS "$oa"
  emit SCANNED_FILES_OK "$scanned_ok"
  emit GUARD_SELFTEST_RED "$selftest_red"
  emit SELFTEST_OVERFLOWX_CAUGHT "$selftest_x"
  emit SELFTEST_OVERFLOW_X_AUTO_CAUGHT "$selftest_auto"
  emit GUARD_SELFTEST_GREEN "$green_ok"
  emit GUARD_BAD_ROOT_EXIT "$bad_root_rc"
  emit BASE_GUARD_RED "$base_red"
  emit BASE_STAFFORDERS_OVERFLOW_X_AUTO "$base_auto_ok"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3476 R2：H5 jsdom render（StaffOrders scrollX 契约 + 8 chips + 点击改筛）"
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit RENDER_TEST_EXIT 2
    emit STAFF_ORDERS_SCROLLX_CONTAINER 0
    emit STAFF_ORDERS_SCROLLX_CONTRACT 0
    emit STAFF_ORDERS_CHIPS_INNER_VIEW 0
    emit STAFF_ORDERS_CHIPS_COUNT 0
    emit STAFF_ORDERS_CHIP_CLICK_REQUESTS 0
    emit STAFF_ORDERS_PLAIN_OVERFLOW_X_AUTO 1
    emit STAFF_ORDERS_RENDER_ERRORS 1
    verify_lib_finish "$ISSUE"
    return 2
  fi
  run_vitest "$WORK/vitest-r2.log" scripts/page-smoke/staff-orders-scrollx-3476.test.jsx
  local rc=$?
  strip_ansi "$WORK/vitest-r2.log" > "$WORK/vitest-r2.clean.log"
  grep -E "^(STAFF_ORDERS_|Tests |Test Files |not ok|FAIL)" "$WORK/vitest-r2.clean.log" | tail -30
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -40 "$WORK/vitest-r2.clean.log" >&2
  fi
  emit RENDER_TEST_EXIT "$rc"
  emit STAFF_ORDERS_SCROLLX_CONTAINER "$(log_token STAFF_ORDERS_SCROLLX_CONTAINER "$WORK/vitest-r2.clean.log" 0)"
  emit STAFF_ORDERS_SCROLLX_CONTRACT "$(log_token STAFF_ORDERS_SCROLLX_CONTRACT "$WORK/vitest-r2.clean.log" 0)"
  emit STAFF_ORDERS_CHIPS_INNER_VIEW "$(log_token STAFF_ORDERS_CHIPS_INNER_VIEW "$WORK/vitest-r2.clean.log" 0)"
  emit STAFF_ORDERS_CHIPS_COUNT "$(log_token STAFF_ORDERS_CHIPS_COUNT "$WORK/vitest-r2.clean.log" 0)"
  emit STAFF_ORDERS_CHIP_CLICK_REQUESTS "$(log_token STAFF_ORDERS_CHIP_CLICK_REQUESTS "$WORK/vitest-r2.clean.log" 0)"
  emit STAFF_ORDERS_PLAIN_OVERFLOW_X_AUTO "$(log_token STAFF_ORDERS_PLAIN_OVERFLOW_X_AUTO "$WORK/vitest-r2.clean.log" 1)"
  emit STAFF_ORDERS_RENDER_ERRORS "$(log_token STAFF_ORDERS_RENDER_ERRORS "$WORK/vitest-r2.clean.log" 1)"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3476 R3：weapp fresh build 产物（Node 22 npm run build:weapp）"
  local page_present=0 scrollx=0 overflow_auto=1 native_html=1 shim_alias=0 build_rc=2

  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    rm -rf "$REPO/frontend-mobile/dist-weapp"
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null || exit 2
      heavy npm run build:weapp
    ) > "$WORK/weapp-build.log" 2>&1
    build_rc=$?
    strip_ansi "$WORK/weapp-build.log" > "$WORK/weapp-build.clean.log"
    tail -20 "$WORK/weapp-build.clean.log"
    if [ "$build_rc" -ne 0 ]; then
      echo "WEAPP_BUILD_FAILURE: exit=$build_rc" >&2
    fi

    local page_js="$REPO/frontend-mobile/dist-weapp/pages-weapp/staff-orders/index.js"
    if [ -f "$page_js" ]; then
      page_present=1
      if grep -q 'scrollX' "$page_js"; then scrollx=1; fi
      overflow_auto="$(grep -o 'overflow-x-auto' "$page_js" 2>/dev/null | wc -l | tr -d ' ')"
      overflow_auto="${overflow_auto:-1}"
      echo "WEAPP_PAGE_JS: $page_js scrollX=$scrollx overflow-x-auto=$overflow_auto"
    else
      echo "WEAPP_PAGE_JS_MISSING: $page_js"
    fi

    if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
      native_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
        "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null \
        | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
      native_html="${native_html:-1}"
    fi
  fi

  shim_alias="$(grep -c '@tarojs/components' frontend-mobile/config/index.js 2>/dev/null || true)"
  shim_alias="${shim_alias:-0}"

  emit WEAPP_BUILD_EXIT "$build_rc"
  emit WEAPP_PAGE_JS_PRESENT "$page_present"
  emit WEAPP_STAFF_ORDERS_SCROLLX "$scrollx"
  emit WEAPP_STAFF_ORDERS_OVERFLOW_X_AUTO "$overflow_auto"
  emit WEAPP_NATIVE_HTML_WXML "$native_html"
  emit WEAPP_SHIM_ALIAS "$shim_alias"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3476 R4：既有 jsdom render 用例回归（#3372 触底分页 + #3381 scrollX 契约，两文件零改动）"
  local tests=(
    scripts/page-smoke/scroll-pagination-3372.test.jsx
    scripts/page-smoke/scrollx-contract-3381.test.jsx
  )
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit EXISTING_RENDER_TESTS 0
    emit EXISTING_RENDER_EXIT 2
    emit EXISTING_RENDER_UNCHANGED 0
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
      echo "EXISTING_RENDER_FILE_MODIFIED=$t"
      unchanged=0
    fi
  done

  emit EXISTING_RENDER_TESTS "$files"
  emit EXISTING_RENDER_EXIT "$rc"
  emit EXISTING_RENDER_UNCHANGED "$unchanged"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-static-guard.txt" ;;
    r2) artifact="$OUT_DIR/R2-h5-render.txt" ;;
    r3) artifact="$OUT_DIR/R3-weapp-build.txt" ;;
    r4) artifact="$OUT_DIR/R4-regression.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  {
    case "$row" in
      r1) row_r1 ;;
      r2) row_r2 ;;
      r3) row_r3 ;;
      r4) row_r4 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
