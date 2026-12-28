#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3792.sh — evidence runner for #3792
#   [Follow-up of #3601] [Enhancement][H5] 引入与小程序一致的“切换登录点”入口
#
# 用法：bash scripts/verify-3792.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]
#   r1  docs/evidence/3792/R1-profile-entry.txt
#       H5 jsdom render：个人中心多/单/游客/失败四态入口与导航
#   r2  docs/evidence/3792/R2-account-select.txt
#       H5 jsdom render：登录点选择页渲染/排序/当前徽标/Bearer POST/存储刷新
#   r3  docs/evidence/3792/R3-account-select-fallback.txt
#       H5 jsdom render：加载失败重试恢复 + 游客不请求
#   r4  docs/evidence/3792/R4-switch-refresh.txt
#       H5 jsdom MemoryRouter 端到端：切换后身份/角色/会员/权限刷新
#   r5  docs/evidence/3792/R5-eslint.txt
#       Node 22 ESLint（4 源文件，no-undef=0）
#   r6  docs/evidence/3792/R6-regression.txt
#       Node 22 定向 vitest 7 文件回归
#   r7  docs/evidence/3792/R7-builds.txt
#       fresh Vite H5 构建 + weapp 构建 + wxml 原生 HTML 探针
#   r8  docs/evidence/3792/R8-docs.txt
#       6 份文档 grep 锚点 + 旧口径负例
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3792/plan.md。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7|r8) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7 r8); shift ;;
    *)
      echo "usage: bash scripts/verify-3792.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3792.sh <r1|r2|r3|r4|r5|r6|r7|r8|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3792
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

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
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  if [ -z "$v" ]; then
    printf 'MISSING\n'
  else
    printf '%s\n' "$v"
  fi
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  info "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-profile-entry.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-account-select.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-account-select-fallback.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-switch-refresh.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-eslint.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-regression.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-builds.txt" ;;
    r8) printf '%s\n' "$OUT_DIR/R8-docs.txt" ;;
  esac
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  [ -e "$MOBILE_DIR/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -e "$MOBILE_DIR/node_modules" ]
}

run_vitest_filtered() {
  local pattern="$1" log="$2"
  local rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/h5-account-switch-3792.test.jsx -t "$pattern"
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$WORK/clean-$(basename "$log")"
  return "$rc"
}

collect_tokens() {
  local log="$1" tokens_file="$WORK/tokens-$(basename "$log").txt"
  shift
  grep -oE "($(IFS='|'; printf '%s' "$*"))=[0-9-]+" "$log" > "$tokens_file" 2>/dev/null || true
  local token v want failed=0
  for token in "$@"; do
    v="$(tok "$tokens_file" "$token")"
    want=1
    case "$token" in
      H5_ACCOUNT_SELECT_CONTEXTS|H5_ACCOUNT_SELECT_STORED_COUNT) want=4 ;;
    esac
    emit "$token" "$v"
    expect "$token" "$v" "$want" || failed=1
  done
  return "$failed"
}

run_render_row() {
  local row="$1" pattern="$2" log="$3"
  shift 3
  if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
  if ! node22_env >/dev/null; then return 2; fi
  local rc=0 failed=0
  run_vitest_filtered "$pattern" "$log" || rc=$?
  local clean="$WORK/clean-$(basename "$log")"
  info "$row vitest_exit=$rc"
  collect_tokens "$clean" "$@" || failed=1
  if [ "$rc" -ne 0 ]; then
    tail -n 80 "$clean" >&2 || true
    failed=1
  fi
  return "$failed"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      run_render_row r1 'R1 ' "$WORK/r1-vitest.log" \
        H5_PROFILE_MULTI_SWITCH H5_PROFILE_SWITCH_NAV H5_PROFILE_SINGLE_NO_SWITCH \
        H5_PROFILE_GUEST_NO_SWITCH H5_PROFILE_FAIL_NO_SWITCH || failed=1
      return "$failed"
      ;;
    r2)
      run_render_row r2 'R2 ' "$WORK/r2-vitest.log" \
        H5_ACCOUNT_SELECT_CONTEXTS H5_ACCOUNT_SELECT_CURRENT_BADGE H5_ACCOUNT_SELECT_POST_BEARER \
        H5_ACCOUNT_SELECT_POST_CONTEXT H5_ACCOUNT_SELECT_TOKEN_SAVED H5_ACCOUNT_SELECT_REFRESH_CLEARED \
        H5_ACCOUNT_SELECT_CONTEXT_SAVED H5_ACCOUNT_SELECT_STORED_COUNT H5_ACCOUNT_SELECT_PERMS_UPDATED \
        H5_ACCOUNT_SELECT_LOGIN_EVENT H5_ACCOUNT_SELECT_NAV_PROFILE || failed=1
      return "$failed"
      ;;
    r3)
      run_render_row r3 'R3 ' "$WORK/r3-vitest.log" \
        H5_ACCOUNT_SELECT_ERROR_TEXT H5_ACCOUNT_SELECT_RETRY_OK H5_ACCOUNT_SELECT_GUEST_NO_FETCH || failed=1
      return "$failed"
      ;;
    r4)
      run_render_row r4 'R4 ' "$WORK/r4-vitest.log" \
        H5_E2E_SWITCH_PROFILE_BADGE H5_E2E_SWITCH_ROLES_REFRESHED \
        H5_E2E_SWITCH_MEMBERSHIP_NEW H5_E2E_SWITCH_OLD_PERMS_REPLACED || failed=1
      return "$failed"
      ;;
    r5)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local eslint_json="$WORK/r5-eslint.json" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/Profile.jsx \
          src/pages/AccountSelect.jsx \
          src/pages/account-select/index.tsx \
          src/utils/accountSelect.mjs
      ) > "$WORK/r5-eslint.log" 2>&1 || eslint_rc=$?
      local stats
      stats="$(node -e '
        const fs = require("fs");
        let files = 0, n = 0;
        try {
          const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
          files = data.length;
          for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
        } catch (e) { console.log("0 999"); process.exit(0); }
        console.log(`${files} ${n}`);
      ' "$eslint_json" 2>/dev/null || echo '0 999')"
      local lint_files lint_no_undef lint_exit
      lint_files="$(printf '%s' "$stats" | awk '{print $1}')"
      lint_no_undef="$(printf '%s' "$stats" | awk '{print $2}')"
      lint_exit=0
      [ "$eslint_rc" -eq 0 ] || lint_exit=1
      [ -n "$lint_files" ] || lint_files=0
      [ -n "$lint_no_undef" ] || lint_no_undef=999
      info "r5 eslint_rc=$eslint_rc files=$lint_files no_undef=$lint_no_undef"
      emit LINT_EXIT "$lint_exit"
      emit LINT_NO_UNDEF "$lint_no_undef"
      emit LINT_FILES "$lint_files"
      expect LINT_EXIT "$lint_exit" 0 || failed=1
      expect LINT_NO_UNDEF "$lint_no_undef" 0 || failed=1
      expect LINT_FILES "$lint_files" 4 || failed=1
      if [ "$eslint_rc" -ne 0 ]; then tail -n 40 "$WORK/r5-eslint.log" >&2 || true; fi
      return "$failed"
      ;;
    r6)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local reg_log="$WORK/r6-vitest.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/h5-account-switch-3792.test.jsx \
          scripts/page-smoke/account-select-2849.test.jsx \
          scripts/page-smoke/account-select-3243.test.jsx \
          scripts/page-smoke/account-select-3565.test.jsx \
          scripts/page-smoke/account-select-3601.test.jsx \
          scripts/page-smoke/account-switch-3487.test.jsx \
          scripts/page-smoke/cart-profile-scroll-3373.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      strip_ansi "$reg_log" > "$WORK/r6-clean.log"
      local summary passed failed_files reg_exit
      summary="$(grep -E '^[[:space:]]*Test Files' "$WORK/r6-clean.log" | tail -n 1 || true)"
      passed="$(printf '%s\n' "$summary" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -n 1)"
      failed_files="$(printf '%s\n' "$summary" | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | head -n 1)"
      [ -n "$passed" ] || passed=0
      [ -n "$failed_files" ] || failed_files=0
      reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r6 vitest_rc=$reg_rc files_passed=$passed files_failed=$failed_files"
      emit REGRESSION_EXIT "$reg_exit"
      emit REGRESSION_FILES_PASSED "$passed"
      emit REGRESSION_FAILED "$failed_files"
      expect REGRESSION_EXIT "$reg_exit" 0 || failed=1
      expect REGRESSION_FILES_PASSED "$passed" 7 || failed=1
      expect REGRESSION_FAILED "$failed_files" 0 || failed=1
      if [ "$reg_rc" -ne 0 ]; then tail -n 100 "$WORK/r6-clean.log" >&2 || true; fi
      return "$failed"
      ;;
    r7)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      rm -rf "$MOBILE_DIR/dist" "$MOBILE_DIR/dist-weapp"
      local h5_rc=0 weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build
      ) > "$WORK/r7-build-h5.log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r7 build_h5_rc=$h5_rc"
      if [ "$h5_rc" -ne 0 ]; then tail -n 40 "$WORK/r7-build-h5.log" >&2 || true; fi
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$WORK/r7-build-weapp.log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r7 build_weapp_rc=$weapp_rc"
      if [ "$weapp_rc" -ne 0 ]; then tail -n 40 "$WORK/r7-build-weapp.log" >&2 || true; fi
      local h5_index=0 raw_html_count=0
      if [ -s "$MOBILE_DIR/dist/index.html" ]; then h5_index=1; fi
      if [ -d "$MOBILE_DIR/dist-weapp" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      info "r7 h5_index=$h5_index raw_html_count=$raw_html_count"
      emit H5_BUILD_EXIT "$h5_exit"
      emit H5_DIST_INDEX "$h5_index"
      emit WEAPP_BUILD_EXIT "$weapp_exit"
      emit WEAPP_NATIVE_HTML_WXML "$raw_html_count"
      expect H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      expect H5_DIST_INDEX "$h5_index" 1 || failed=1
      expect WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      expect WEAPP_NATIVE_HTML_WXML "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r8)
      local ui_switch=0 ui_account=0 api_reuse=0 diff_a37=0 diff_a23=0 case_account=0 case_profile=0 case_nav=0 docs_exit=1
      if grep -qF '#3792' docs/spec/ui/ui.md && grep -qF 'H5（#3792）' docs/spec/ui/ui.md && grep -qF 'contexts.length > 1' docs/spec/ui/ui.md; then
        ui_switch=1
      fi
      if grep -qF 'H5 当前账号登录点切换（#3792）' docs/spec/ui/ui.md && grep -qF '/account-select' docs/spec/ui/ui.md && grep -qF 'POST /api/auth/login-select' docs/spec/ui/ui.md; then
        ui_account=1
      fi
      if grep -qF 'H5 复用既有端点（#3792）' docs/spec/api/api.md && grep -qF 'GET /api/auth/login-contexts' docs/spec/api/api.md && grep -qF 'POST /api/auth/login-select' docs/spec/api/api.md; then
        api_reuse=1
      fi
      if grep -qF '| A37 |' docs/cases/h5-weapp-differences.md && grep '^| A37 |' docs/cases/h5-weapp-differences.md | grep -qF '#3792'; then
        diff_a37=1
      fi
      if grep '^| A23 |' docs/cases/h5-weapp-differences.md | grep -qF '#3792' \
        && ! grep -qF 'H5 无 `login_contexts`/切换登录点' docs/cases/h5-weapp-differences.md; then
        diff_a23=1
      fi
      if grep -qF 'H5 登录点选择页（#3792）' docs/cases/account-select.md && grep -qF '/account-select' docs/cases/account-select.md && grep -qF '切换登录点' docs/cases/account-select.md; then
        case_account=1
      fi
      if grep -qF 'H5 多登录点入口（#3792）' docs/cases/profile.md && grep -qF 'contexts.length > 1' docs/cases/profile.md; then
        case_profile=1
      fi
      if grep -qF '#3792' docs/cases/navigation.md && grep -qF '多登录点' docs/cases/navigation.md && grep -qF '/account-select' docs/cases/navigation.md; then
        case_nav=1
      fi
      if [ "$ui_switch" = 1 ] && [ "$ui_account" = 1 ] && [ "$api_reuse" = 1 ] && [ "$diff_a37" = 1 ] \
        && [ "$diff_a23" = 1 ] && [ "$case_account" = 1 ] && [ "$case_profile" = 1 ] && [ "$case_nav" = 1 ]; then
        docs_exit=0
      fi
      info "r8 anchors ui_switch=$ui_switch ui_account=$ui_account api_reuse=$api_reuse diff_a37=$diff_a37 diff_a23=$diff_a23 case_account=$case_account case_profile=$case_profile case_nav=$case_nav"
      emit DOC_UI_H5_SWITCH "$ui_switch"
      emit DOC_UI_H5_ACCOUNT_SELECT "$ui_account"
      emit DOC_API_H5_REUSE "$api_reuse"
      emit DOC_DIFF_A37 "$diff_a37"
      emit DOC_DIFF_A23_UPDATED "$diff_a23"
      emit DOC_CASE_ACCOUNT_SELECT_H5 "$case_account"
      emit DOC_CASE_PROFILE_H5 "$case_profile"
      emit DOC_CASE_NAV_H5 "$case_nav"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_UI_H5_SWITCH "$ui_switch" 1 || failed=1
      expect DOC_UI_H5_ACCOUNT_SELECT "$ui_account" 1 || failed=1
      expect DOC_API_H5_REUSE "$api_reuse" 1 || failed=1
      expect DOC_DIFF_A37 "$diff_a37" 1 || failed=1
      expect DOC_DIFF_A23_UPDATED "$diff_a23" 1 || failed=1
      expect DOC_CASE_ACCOUNT_SELECT_H5 "$case_account" 1 || failed=1
      expect DOC_CASE_PROFILE_H5 "$case_profile" 1 || failed=1
      expect DOC_CASE_NAV_H5 "$case_nav" 1 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

finalize_row() {
  local m="$1" target tmp out rc=0
  target="$(artifact_for "$m")"
  [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; return 1; }
  tmp="$WORK/fin-$m.txt"
  strip_finish_lines "$target" > "$tmp"
  if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
    printf '%s\n' "$out" >> "$tmp"
    mv "$tmp" "$target"
  else
    printf '%s\n' "$out" >> "$tmp"
    mv "$tmp" "$target"
    rc=1
  fi
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^# CHECK:.*MISMATCH' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

# Finalize only artifacts for the rows requested in this invocation. If other
# artifacts are missing, verify_lib_finish will still report them (contract is
# global); running `all` after a fix commit is the full reconciliation path.
for row in "${ROWS[@]}"; do
  finalize_row "$row" || overall=1
done

exit "$overall"
