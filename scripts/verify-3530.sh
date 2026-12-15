#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3530.sh — evidence runner for #3530
#   [Bug][H5] 个人资料页打开崩溃：TypeError: useDidShow is not a function
#   （EditProfile 从 @tarojs/taro 导入 useDidShow，H5 无该命名导出）
#
# 用法：bash scripts/verify-3530.sh <r1|r2|r3|r4|r5|r6|all|finalize>
#   r1 docs/evidence/3530/R1-h5-edit-profile-render.txt
#       H5 薄壳 jsdom render 用例（@tarojs/taro mock 无 useDidShow；真实 browser.js
#       useDidShow）：负例 + 渲染 + 改昵称保存 + visibilitychange 重取 + 源码导入断言。
#   r2 docs/evidence/3530/R2-h5-taro-didshow-scan.txt
#       H5 可达源码 useDidShow 导入来源静态扫描（含 PageShell 非 H5 可达）。
#   r3 docs/evidence/3530/R3-eslint.txt
#       改动源文件 EditProfile.jsx ESLint no-undef 统计（JSON）。
#   r4 docs/evidence/3530/R4-smoke.txt
#       全量 page-smoke (`npm run smoke`)。
#   r5 docs/evidence/3530/R5-h5-build.txt
#       Vite H5 生产构建 (`npm run build`) + dist bundle 探针。
#   r6 docs/evidence/3530/R6-weapp-build.txt
#       Taro weapp 构建 (`npm run build:weapp`) + 页面 bundle 探针。
#   all        顺序生成 6 份产物后执行 finalize 统一重写对账块（推荐首轮生成）。
#   finalize   不重跑重命令，只对 6 份产物重新做合同对账（幂等）。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance 3530）、末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3530/plan.md 合同）。
#   * 重命令（vitest / eslint / vite / taro）经 heavy-run.sh（host 锁只覆盖单条命令），
#     Node 22 优先（nvm v22.* / PATH / NODE22_BIN）。
# =============================================================================
set -uo pipefail

MODE="${1:-all}"
case "$MODE" in
  r[1-6]|all|finalize) ;;
  *)
    echo "usage: bash scripts/verify-3530.sh <r1|r2|r3|r4|r5|r6|all|finalize>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3530
FM="frontend-mobile"
EVID="docs/evidence/$ISSUE"
PLAN="$EVID/plan.md"
EDIT_PROFILE="src/pages-weapp/profile/edit/EditProfile.jsx"
TEST_3530="scripts/page-smoke/edit-profile-did-show-3530.test.jsx"
H5_SCAN_ROOTS=(
  "frontend-mobile/src/pages"
  "frontend-mobile/src/App-H5.jsx"
  "frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx"
)

R1_ART="$EVID/R1-h5-edit-profile-render.txt"
R2_ART="$EVID/R2-h5-taro-didshow-scan.txt"
R3_ART="$EVID/R3-eslint.txt"
R4_ART="$EVID/R4-smoke.txt"
R5_ART="$EVID/R5-h5-build.txt"
R6_ART="$EVID/R6-weapp-build.txt"
ARTIFACTS=("$R1_ART" "$R2_ART" "$R3_ART" "$R4_ART" "$R5_ART" "$R6_ART")

mkdir -p "$EVID" "$REPO/tmp"

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true (#2454/#3125).
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# Node 22 is required by Taro v4 / Vite.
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

token_of() { # <file> <name> -> last numeric value or empty
  local file="$1" name="$2"
  [ -r "$file" ] || return 0
  grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | cut -d= -f2 | tail -1 || true
}

emit_token_from_log() { # <log> <name>
  local file="$1" name="$2" value
  value="$(token_of "$file" "$name")"
  if [ -n "$value" ]; then
    verify_lib_emit "${name}=${value}" || true
  fi
}

LAST_RECONCILE_RC=0
write_artifact() { # <artifact> <body-file>
  local art="$1" body="$2" out rc
  cp "$body" "$art"
  printf '__CONTRACT_RECONCILE__\n' >> "$art"
  out="$(verify_lib_finish "$ISSUE" --plan "$PLAN" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >> "$art"
  LAST_RECONCILE_RC="$rc"
}

row_r1() {
  local log="$WORK/r1.log" clean="$WORK/r1.clean.log" rc
  ( cd "$FM" && heavy ./node_modules/.bin/vitest run --config vitest.config.js "$TEST_3530" -t '^R1' ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  {
    verify_lib_provenance "$ISSUE" || return 2
    local tok
    for tok in R3530_H5_TARO_NO_DIDSHOW R3530_H5_PREFIX_SHAPE_FAILS \
               R3530_H5_RENDER_NO_FATAL R3530_H5_RENDER_SHELL_LOADED \
               R3530_H5_RENDER_FIELDS R3530_H5_RENDER_UPLOAD_SLOTS \
               R3530_H5_SAVE_PUT_NICKNAME R3530_H5_VISIBILITY_REFETCH \
               R3530_H5_PREFIX_TARO_IMPORT R3530_H5_PLATFORM_IMPORT; do
      emit_token_from_log "$clean" "$tok"
    done
    printf 'R3530_R1_VITEST_EXIT=%s\n' "$rc"
    printf -- '-- vitest %s -t ^R1 (rc=%s) --\n' "$TEST_3530" "$rc"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+|not ok|FAIL' "$clean" 2>/dev/null | tail -8 || true
    if [ "$rc" -ne 0 ]; then
      tail -30 "$clean" 2>/dev/null | sed 's/^/# vitest: /' || true
    fi
  } > "$BODY"
  write_artifact "$R1_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r2() {
  local bad_imports weapp_imports pageshell_refs edit_platform
  local comp comp_base file refs

  bad_imports="$( { git grep -nE "(@tarojs/taro.*useDidShow|useDidShow.*@tarojs/taro)" -- \
      frontend-mobile/src/pages frontend-mobile/src/App-H5.jsx \
      frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx 2>/dev/null || true; } \
    | wc -l | tr -d ' ')"

  weapp_imports="$( { git grep -nE "from ['\"].*pages-weapp/" -- frontend-mobile/src/pages 2>/dev/null || true; } \
    | wc -l | tr -d ' ')"

  pageshell_refs=0
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    comp="${file#frontend-mobile/src/components/}"
    comp_base="${comp%.jsx}"
    refs="$( { git grep -nE "(^|[^A-Za-z0-9_])${comp_base}([^A-Za-z0-9_]|$)" -- \
        frontend-mobile/src/pages frontend-mobile/src/App-H5.jsx 2>/dev/null || true; } \
      | wc -l | tr -d ' ')"
    pageshell_refs=$((pageshell_refs + refs))
  done < <(git grep -lE "(@tarojs/taro.*useDidShow|useDidShow.*@tarojs/taro)" -- \
    frontend-mobile/src/components 2>/dev/null || true)

  if grep -qE "useDidShow.*from ['\"]\.\./\.\./\.\./platform['\"]|from ['\"]\.\./\.\./\.\./platform['\"].*useDidShow" \
    "$FM/$EDIT_PROFILE"; then
    edit_platform=1
  else
    edit_platform=0
  fi

  {
    verify_lib_provenance "$ISSUE" || return 2
    verify_lib_emit "R3530_SCAN_H5_TARO_BAD_IMPORTS=${bad_imports}" || true
    verify_lib_emit "R3530_SCAN_PAGES_WEAPP_IMPORTS=${weapp_imports}" || true
    verify_lib_emit "R3530_SCAN_PAGESHELL_H5_REFS=${pageshell_refs}" || true
    verify_lib_emit "R3530_SCAN_EDIT_PROFILE_PLATFORM=${edit_platform}" || true
    printf -- '-- static scan (pages / App-H5 / EditProfile / components) --\n'
    printf 'scan.root=%s\n' "${H5_SCAN_ROOTS[*]}"
    printf 'scan.files=%s\n' "$(git ls-files -- $EDIT_PROFILE)"
  } > "$BODY"
  write_artifact "$R2_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r3() {
  local json_log="$WORK/r3.eslint.json" err_log="$WORK/r3.eslint.err" rc files no_undef
  ( cd "$FM" && heavy ./node_modules/.bin/eslint "$EDIT_PROFILE" -f json ) > "$json_log" 2> "$err_log"
  rc=$?
  files="$(jq 'length' "$json_log" 2>/dev/null || echo 0)"
  no_undef="$(jq '[.[] | .messages[]? | select(.ruleId == "no-undef")] | length' "$json_log" 2>/dev/null || echo -1)"
  [ -n "$files" ] || files=0
  [ -n "$no_undef" ] || no_undef=-1
  {
    verify_lib_provenance "$ISSUE" || return 2
    verify_lib_emit "R3530_ESLINT_EXIT=${rc}" || true
    verify_lib_emit "R3530_ESLINT_NO_UNDEF=${no_undef}" || true
    verify_lib_emit "R3530_ESLINT_FILES=${files}" || true
    printf -- '-- eslint %s -f json (rc=%s) --\n' "$EDIT_PROFILE" "$rc"
    jq -r '.[] | "\(.filePath): errors=\(.errorCount) warnings=\(.warningCount)"' "$json_log" 2>/dev/null | tail -5 || true
  } > "$BODY"
  write_artifact "$R3_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r4() {
  local log="$WORK/r4.log" clean="$WORK/r4.clean.log" rc passed passed_positive failed_tokens
  ( cd "$FM" && heavy npm run smoke ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$clean"
  passed="$(grep -oE 'Test Files[[:space:]]+[0-9]+ passed' "$clean" 2>/dev/null | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed" ] || passed=0
  if [ "$passed" -gt 0 ]; then passed_positive=1; else passed_positive=0; fi
  failed_tokens="$(grep -cE '(Test Files|Tests)[[:space:]]+.*[0-9]+ failed' "$clean" 2>/dev/null || true)"
  failed_tokens="${failed_tokens:-0}"
  {
    verify_lib_provenance "$ISSUE" || return 2
    verify_lib_emit "R3530_SMOKE_EXIT=${rc}" || true
    verify_lib_emit "R3530_SMOKE_PASSED_FILES_POSITIVE=${passed_positive}" || true
    verify_lib_emit "R3530_SMOKE_FAILED_TOKENS=${failed_tokens}" || true
    printf -- '-- npm run smoke (rc=%s) --\n' "$rc"
    grep -E 'Tests +[0-9]+ (passed|failed)|Test Files +[0-9]+' "$clean" 2>/dev/null | tail -4 || true
    if [ "$rc" -ne 0 ]; then
      grep -E 'FAIL|failed|not ok' "$clean" 2>/dev/null | tail -20 | sed 's/^/# smoke: /' || true
    fi
  } > "$BODY"
  write_artifact "$R4_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r5() {
  local log="$WORK/r5.log" rc bundle=0
  ( cd "$FM" && heavy npm run build ) > "$log" 2>&1
  rc=$?
  if [ -f "$FM/dist/index.html" ] && ls "$FM"/dist/assets/*.js >/dev/null 2>&1; then
    bundle=1
  fi
  {
    verify_lib_provenance "$ISSUE" || return 2
    verify_lib_emit "R3530_H5_BUILD_EXIT=${rc}" || true
    verify_lib_emit "R3530_H5_BUILD_BUNDLE=${bundle}" || true
    printf -- '-- npm run build (H5 Vite, rc=%s) --\n' "$rc"
    grep -E 'built in|error|Error|dist/' "$log" 2>/dev/null | tail -10 || true
    if [ "$rc" -ne 0 ]; then
      tail -20 "$log" 2>/dev/null | sed 's/^/# build: /' || true
    fi
  } > "$BODY"
  write_artifact "$R5_ART" "$BODY"
  return "$LAST_RECONCILE_RC"
}

row_r6() {
  local log="$WORK/r6.log" rc dist=0
  ( cd "$FM" && heavy npm run build:weapp ) > "$log" 2>&1
  rc=$?
  if [ -f "$FM/dist-weapp/pages-weapp/profile/edit/index.js" ]; then
    dist=1
  fi
  {
    verify_lib_provenance "$ISSUE" || return 2
    verify_lib_emit "R3530_WEAPP_BUILD_EXIT=${rc}" || true
    verify_lib_emit "R3530_WEAPP_DIST=${dist}" || true
    printf -- '-- npm run build:weapp (Taro, rc=%s) --\n' "$rc"
    grep -E 'error|Error|Compiled|compiled|dist-weapp' "$log" 2>/dev/null | tail -10 || true
    if [ "$rc" -ne 0 ]; then
      tail -20 "$log" 2>/dev/null | sed 's/^/# build:weapp: /' || true
    fi
  } > "$BODY"
  write_artifact "$R6_ART" "$BODY"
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
    out="$(verify_lib_finish "$ISSUE" --plan "$PLAN" 2>&1)"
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
  all)
    row_r1
    row_r2
    row_r3
    row_r4
    row_r5
    row_r6
    finalize_all
    exit $?
    ;;
  finalize)
    finalize_all
    exit $?
    ;;
esac
