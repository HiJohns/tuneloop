#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3805.sh — evidence runner for #3805
#   登录点选择与账号切换交互两端一致化（入口显隐统一 / 密码登录边界）
#
# 用法：bash scripts/verify-3805.sh <r1|r2|r3|r4|all> [row ...]
#   r1  docs/evidence/3805/R1-profile-entry-login-entry.txt
#       Node 22 vitest jsdom render：weapp/H5 Profile 多/单/游客/GUEST/失败四态入口，
#       游客 Profile / ProfileComplete 用户名密码登录跳登录页
#   r2  docs/evidence/3805/R2-account-select-logged-in.txt
#       Node 22 vitest jsdom render：已登录 account-select 仅当前账号登录点（无 wx 调用/分区/账密/注册）
#       及 Bearer 切换；未登录列表与 pending 回归
#   r3  docs/evidence/3805/R3-regression-build.txt
#       Node 22 ESLint 5 源文件 + 10 文件定向 page-smoke + fresh build/build:weapp + wxml 探针
#   r4  docs/evidence/3805/R4-doc-sync.txt
#       只读文档静态审计（ui.md / h5-weapp-differences A37 / cases / iam-notes）
#   all 顺序生成 r1..r4 并统一对账回写 RESULT 行
#
# 约定（#3046）：首行 provenance、末行 RESULT，token 唯一源 = docs/evidence/3805/plan.md。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4); shift ;;
    *)
      echo "usage: bash scripts/verify-3805.sh <r1|r2|r3|r4|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3805.sh <r1|r2|r3|r4|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3805
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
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

tok_in() { # tok_in <log> <NAME>
  local log="$1" name="$2" v
  v="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
    | grep -oE "${name}=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-profile-entry-login-entry.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-account-select-logged-in.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-regression-build.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-doc-sync.txt" ;;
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
  local row="$1" pattern="$2" log="$3"
  local rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/login-point-consistency-3805.test.jsx -t "$pattern"
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$WORK/clean-$row.log"
  return "$rc"
}

run_row() {
  local row="$1"
  local failed=0
  case "$row" in
    r1)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r1-vitest.log" rc=0
      run_vitest_filtered r1 'R1 ' "$log" || rc=$?
      local clean="$WORK/clean-r1.log"
      info "r1 vitest_exit=$rc"
      local tokens=(
        R1_WEAPP_MULTI_SWITCH
        R1_WEAPP_SWITCH_NAV
        R1_WEAPP_SINGLE_HIDDEN
        R1_WEAPP_GUEST_HIDDEN
        R1_WEAPP_FAIL_HIDDEN
        R1_GUEST_PWD_LOGIN_NAV
        R1_PROFILE_COMPLETE_PWD_NAV
        R1_H5_MULTI_SWITCH
        R1_H5_SINGLE_HIDDEN
      )
      local token v
      for token in "${tokens[@]}"; do
        v="$(tok_in "$clean" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" 1 || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R1_VITEST_EXIT "$test_exit"
      expect R1_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# r1 vitest failure tail:" >&2
        tail -n 100 "$clean" >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi
      local log="$WORK/r2-vitest.log" rc=0
      run_vitest_filtered r2 'R2 ' "$log" || rc=$?
      local clean="$WORK/clean-r2.log"
      info "r2 vitest_exit=$rc"
      local tokens=(
        R2_SELECT_CURRENT_ROWS
        R2_SELECT_NO_WX_CALL
        R2_SELECT_NO_WX_SECTION
        R2_SELECT_NO_PWD_FORM
        R2_SELECT_NO_REGISTER
        R2_SELECT_SWITCH_BEARER
        R2_SELECT_SWITCH_SAVED
        R2_UNLOGGED_NO_PWD
        R2_UNLOGGED_ROWS
        R2_PENDING_SELECT_OK
      )
      local token v want
      for token in "${tokens[@]}"; do
        v="$(tok_in "$clean" "$token")"
        case "$token" in
          R2_SELECT_CURRENT_ROWS) want=4 ;;
          R2_UNLOGGED_ROWS) want=2 ;;
          *) want=1 ;;
        esac
        emit "$token" "$v"
        expect "$token" "$v" "$want" || failed=1
      done
      local test_exit=0
      [ "$rc" -eq 0 ] || test_exit=1
      emit R2_VITEST_EXIT "$test_exit"
      expect R2_VITEST_EXIT "$test_exit" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# r2 vitest failure tail:" >&2
        tail -n 100 "$clean" >&2 || true
      fi
      return "$failed"
      ;;
    r3)
      if ! ensure_frontend_deps; then echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2; return 2; fi
      if ! node22_env >/dev/null; then return 2; fi

      local eslint_json="$WORK/r3-eslint.json" eslint_log="$WORK/r3-eslint.log" eslint_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
          src/pages/Profile.jsx \
          src/pages-weapp/Profile.jsx \
          src/pages-weapp/account-select/AccountSelect.jsx \
          src/pages-weapp/profile-complete/ProfileComplete.jsx \
          src/utils/accountSelect.mjs
      ) > "$eslint_log" 2>&1 || eslint_rc=$?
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
      local lint_files lint_undef lint_exit
      lint_files="$(printf '%s' "$stats" | awk '{print $1}')"
      lint_undef="$(printf '%s' "$stats" | awk '{print $2}')"
      lint_exit=0
      [ "$eslint_rc" -eq 0 ] || lint_exit=1
      [ -n "$lint_files" ] || lint_files=0
      [ -n "$lint_undef" ] || lint_undef=999
      info "r3 eslint_rc=$eslint_rc files=$lint_files no_undef=$lint_undef"
      if [ "$eslint_rc" -ne 0 ]; then tail -n 40 "$eslint_log" >&2 || true; fi
      emit R3_ESLINT_EXIT "$lint_exit"
      emit R3_ESLINT_UNDEF "$lint_undef"
      emit R3_ESLINT_FILES "$lint_files"
      expect R3_ESLINT_EXIT "$lint_exit" 0 || failed=1
      expect R3_ESLINT_UNDEF "$lint_undef" 0 || failed=1
      expect R3_ESLINT_FILES "$lint_files" 5 || failed=1

      local reg_log="$WORK/r3-regression.log" reg_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/login-point-consistency-3805.test.jsx \
          scripts/page-smoke/account-switch-3487.test.jsx \
          scripts/page-smoke/account-select-3565.test.jsx \
          scripts/page-smoke/account-select-3601.test.jsx \
          scripts/page-smoke/account-select-3243.test.jsx \
          scripts/page-smoke/h5-account-switch-3792.test.jsx \
          scripts/page-smoke/login-password-3565.test.jsx \
          scripts/page-smoke/login-password-3601.test.jsx \
          scripts/page-smoke/resolve-login-3487.test.jsx \
          scripts/page-smoke/profile-nav-layout-3764.test.jsx
      ) > "$reg_log" 2>&1 || reg_rc=$?
      strip_ansi "$reg_log" > "$WORK/r3-clean.log"
      local summary passed failed_files reg_exit
      summary="$(grep -E '^[[:space:]]*Test Files' "$WORK/r3-clean.log" | tail -n 1 || true)"
      passed="$(printf '%s\n' "$summary" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -n 1)"
      failed_files="$(printf '%s\n' "$summary" | grep -oE '[0-9]+ failed' | grep -oE '[0-9]+' | head -n 1)"
      [ -n "$passed" ] || passed=0
      [ -n "$failed_files" ] || failed_files=0
      reg_exit=0
      [ "$reg_rc" -eq 0 ] || reg_exit=1
      info "r3 vitest_rc=$reg_rc files_passed=$passed files_failed=$failed_files"
      if [ "$reg_rc" -ne 0 ]; then tail -n 120 "$WORK/r3-clean.log" >&2 || true; fi
      emit R3_REGRESSION_EXIT "$reg_exit"
      emit R3_REGRESSION_FILES_PASSED "$passed"
      emit R3_REGRESSION_FAILED "$failed_files"
      expect R3_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      expect R3_REGRESSION_FILES_PASSED "$passed" 10 || failed=1
      expect R3_REGRESSION_FAILED "$failed_files" 0 || failed=1

      # Keep fresh build output off the small /tmp tmpfs (project worktree lives
      # there) by pointing the gitignored dist dirs at scratch on the root fs;
      # removed after probing so the worktree stays clean.
      local build_tmp="$HOME/.cache/tmp/opencode/verify-3805-build"
      rm -rf "$build_tmp"
      mkdir -p "$build_tmp/h5" "$build_tmp/weapp"
      rm -rf "$MOBILE_DIR/dist" "$MOBILE_DIR/dist-weapp"
      ln -s "$build_tmp/h5" "$MOBILE_DIR/dist"
      ln -s "$build_tmp/weapp" "$MOBILE_DIR/dist-weapp"
      local h5_log="$WORK/r3-build-h5.log" h5_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build
      ) > "$h5_log" 2>&1 || h5_rc=$?
      local h5_exit=0
      [ "$h5_rc" -eq 0 ] || h5_exit=1
      info "r3 build rc=$h5_rc"
      if [ "$h5_rc" -ne 0 ]; then tail -n 40 "$h5_log" >&2 || true; fi
      local h5_index=0
      [ -s "$MOBILE_DIR/dist/index.html" ] && h5_index=1
      emit R3_H5_BUILD_EXIT "$h5_exit"
      emit R3_H5_DIST_INDEX "$h5_index"
      expect R3_H5_BUILD_EXIT "$h5_exit" 0 || failed=1
      expect R3_H5_DIST_INDEX "$h5_index" 1 || failed=1

      local weapp_log="$WORK/r3-build-weapp.log" weapp_rc=0
      (
        cd "$MOBILE_DIR" || exit 2
        heavy npm run build:weapp
      ) > "$weapp_log" 2>&1 || weapp_rc=$?
      local weapp_exit=0
      [ "$weapp_rc" -eq 0 ] || weapp_exit=1
      info "r3 build:weapp rc=$weapp_rc"
      if [ "$weapp_rc" -ne 0 ]; then tail -n 40 "$weapp_log" >&2 || true; fi
      local raw_html_count=0
      local weapp_dist_real=""
      [ -d "$MOBILE_DIR/dist-weapp" ] && weapp_dist_real="$(realpath "$MOBILE_DIR/dist-weapp")"
      if [ -n "$weapp_dist_real" ] && [ -d "$weapp_dist_real" ]; then
        raw_html_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$weapp_dist_real" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
        [ -n "$raw_html_count" ] || raw_html_count=0
      else
        raw_html_count=-1
      fi
      rm -f "$MOBILE_DIR/dist" "$MOBILE_DIR/dist-weapp"
      rm -rf "$build_tmp"
      info "r3 weapp_raw_html_count=$raw_html_count"
      emit R3_WEAPP_BUILD_EXIT "$weapp_exit"
      emit R3_WEAPP_RAW_HTML "$raw_html_count"
      expect R3_WEAPP_BUILD_EXIT "$weapp_exit" 0 || failed=1
      expect R3_WEAPP_RAW_HTML "$raw_html_count" 0 || failed=1
      return "$failed"
      ;;
    r4)
      local ui="$REPO/docs/spec/ui/ui.md"
      local diffs="$REPO/docs/cases/h5-weapp-differences.md"
      local case_account="$REPO/docs/cases/account-select.md"
      local case_profile="$REPO/docs/cases/profile.md"
      local case_nav="$REPO/docs/cases/navigation.md"
      local iam_notes="$REPO/docs/topics/iam/iam-notes.md"

      local ui_entry=0 ui_scope=0 diff_a37=0 case_acc=0 case_prof=0 case_nav_ok=0 iam_ok=0
      if [ -r "$ui" ] \
        && grep -Fq '#3805' "$ui" \
        && grep -Fq 'contexts.length > 1' "$ui" \
        && grep -Fq 'weapp（#3805）' "$ui" \
        && ! grep -Fq '!isGuest` 常显' "$ui" \
        && ! grep -Fq '!isGuest` 始终显示' "$ui" \
        && ! grep -Fq '所有已登录非游客（`!isGuest`）' "$ui"; then
        ui_entry=1
      fi
      if [ -r "$ui" ] \
        && grep -Fq '#3805' "$ui" \
        && grep -Fq '已登录切换模式只调用' "$ui" \
        && grep -Fq '不内嵌用户名密码表单' "$ui" \
        && grep -Fq '不渲染微信绑定分区' "$ui" \
        && grep -Fq '只展示当前账号登录点' "$ui"; then
        ui_scope=1
      fi

      local row
      row="$(grep -E '^\| A37 \|' "$diffs" 2>/dev/null | head -n 1 || true)"
      if [ -n "$row" ] \
        && printf '%s\n' "$row" | grep -Fq '#3805' \
        && printf '%s\n' "$row" | grep -Fq 'contexts.length > 1' \
        && printf '%s\n' "$row" | grep -Fq '只展示当前账号登录点' \
        && ! printf '%s\n' "$row" | grep -Fq '另有微信绑定账号分区' \
        && ! printf '%s\n' "$row" | grep -Fq '!isGuest'; then
        diff_a37=1
      fi

      if [ -r "$case_account" ] \
        && grep -Fq '#3805' "$case_account" \
        && grep -Fq 'loginPointCount > 1' "$case_account" \
        && grep -Fq '不内嵌用户名密码表单' "$case_account" \
        && ! grep -Fq '对所有账户构成' "$case_account" \
        && ! grep -Fq '已登录切换页分区（#3565）' "$case_account" \
        && ! grep -Fq '始终显示用户名密码登录' "$case_account" \
        && ! grep -Fq '所有已登录非游客（含纯顾客单上下文' "$case_account"; then
        case_acc=1
      fi

      if [ -r "$case_profile" ] \
        && grep -Fq '#3805' "$case_profile" \
        && grep -Fq 'contexts.length > 1' "$case_profile" \
        && grep -Fq '用户名密码登录' "$case_profile" \
        && ! grep -Fq 'weapp「切换登录点」入口对所有已登录非游客' "$case_profile"; then
        case_prof=1
      fi

      if [ -r "$case_nav" ] \
        && grep -Fq '#3805' "$case_nav" \
        && grep -Fq 'contexts.length > 1' "$case_nav" \
        && grep -Fq '/pages-weapp/account-select/index' "$case_nav" \
        && ! grep -Fq '#3487：所有已登录非游客' "$case_nav" \
        && ! grep -Fq '常显' "$case_nav"; then
        case_nav_ok=1
      fi

      if [ -r "$iam_notes" ] \
        && grep -Fq '#3805' "$iam_notes" \
        && grep -Fq '不内嵌用户名密码表单' "$iam_notes" \
        && grep -Fq '用户名密码登录归登录页' "$iam_notes" \
        && ! grep -Fq '对所有账户构成' "$iam_notes" \
        && ! grep -Fq '「用户名密码登录」入口（#3487）' "$iam_notes"; then
        iam_ok=1
      fi

      local doc_exit=0
      if [ "$ui_entry" != 1 ] || [ "$ui_scope" != 1 ] || [ "$diff_a37" != 1 ] \
        || [ "$case_acc" != 1 ] || [ "$case_prof" != 1 ] || [ "$case_nav_ok" != 1 ] \
        || [ "$iam_ok" != 1 ]; then
        doc_exit=1
      fi
      info "r4 ui_entry=$ui_entry ui_scope=$ui_scope diff_a37=$diff_a37 case_account=$case_acc case_profile=$case_prof case_nav=$case_nav_ok iam_notes=$iam_ok doc_exit=$doc_exit"
      emit R4_UI_ENTRY_UNIFIED "$ui_entry"
      emit R4_UI_ACCOUNT_SELECT_SCOPE "$ui_scope"
      emit R4_DIFF_A37_UPDATED "$diff_a37"
      emit R4_CASE_ACCOUNT_SELECT_UPDATED "$case_acc"
      emit R4_CASE_PROFILE_UPDATED "$case_prof"
      emit R4_CASE_NAV_UPDATED "$case_nav_ok"
      emit R4_IAM_NOTES_UPDATED "$iam_ok"
      emit R4_DOC_AUDIT_EXIT "$doc_exit"
      expect R4_UI_ENTRY_UNIFIED "$ui_entry" 1 || failed=1
      expect R4_UI_ACCOUNT_SELECT_SCOPE "$ui_scope" 1 || failed=1
      expect R4_DIFF_A37_UPDATED "$diff_a37" 1 || failed=1
      expect R4_CASE_ACCOUNT_SELECT_UPDATED "$case_acc" 1 || failed=1
      expect R4_CASE_PROFILE_UPDATED "$case_prof" 1 || failed=1
      expect R4_CASE_NAV_UPDATED "$case_nav_ok" 1 || failed=1
      expect R4_IAM_NOTES_UPDATED "$iam_ok" 1 || failed=1
      expect R4_DOC_AUDIT_EXIT "$doc_exit" 0 || failed=1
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

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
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
  done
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

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
