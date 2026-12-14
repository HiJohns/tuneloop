#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3487.sh — evidence runner for #3487
#   weapp 纯顾客「切换登录点」入口 + account-select 用户名密码登录 + 直登上下文元数据
#
# Usage: bash scripts/verify-3487.sh <r1|r2|r3|r4|r5|r6|r7> [...]
#   r1  docs/evidence/3487/R1-profile-switch.txt     Profile 入口 jsdom render
#   r2  docs/evidence/3487/R2-account-select-pwd.txt AccountSelect 账密登录 jsdom render
#   r3  docs/evidence/3487/R3-login-routing.txt      resolveLogin 路由回归（mock platform）
#   r4  docs/evidence/3487/R4-eslint.txt             3 源码文件 ESLint no-undef=0
#   r5  docs/evidence/3487/R5-docs.txt               5 份文档同步 + 旧门控清零
#   r6  docs/evidence/3487/R6-smoke.txt              移动端全量 smoke 回归
#   r7  docs/evidence/3487/R7-weapp-build.txt        weapp fresh 构建 + wxml 探针
#
# 约定（#3046）：首行 provenance、末行 RESULT: PASS|FAIL（verify_lib_finish 对账）；
# token 唯一源为计划 `## Evidence Contract`；重命令经 heavy-run.sh（host 锁）。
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
      echo "usage: bash scripts/verify-3487.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3487.sh <r1|r2|r3|r4|r5|r6|r7> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3487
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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; node -v 2>/dev/null; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    node -v 2>/dev/null
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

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

log_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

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

run_render_row() {
  local row="$1" test_name="$2" test_file="$3" title="$4"
  shift 4
  verify_lib_provenance "$ISSUE" || return 2
  echo "# $title"
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    for t in "$@"; do emit "$t" 0; done
    verify_lib_finish "$ISSUE"
    return 2
  fi
  run_vitest "$WORK/vitest-$row.log" "scripts/page-smoke/$test_file" -t "$test_name"
  local rc=$?
  strip_ansi "$WORK/vitest-$row.log" > "$WORK/vitest-$row.clean.log"
  grep -E "^(PROFILE_|ACCOUNT_SELECT_|LOGIN_|Tests |Test Files |not ok|FAIL)" "$WORK/vitest-$row.clean.log" | tail -40
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -40 "$WORK/vitest-$row.clean.log" >&2
  fi
  local t
  for t in "$@"; do
    emit "$t" "$(log_token "$t" "$WORK/vitest-$row.clean.log" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r1() {
  run_render_row r1 "R1 " account-switch-3487.test.jsx \
    "# #3487 R1：Profile 切换登录点入口（顾客/员工显示，游客不显示，点击导航 account-select）" \
    PROFILE_CUSTOMER_SWITCH PROFILE_SWITCH_NAV PROFILE_STAFF_SWITCH PROFILE_GUEST_NO_SWITCH
}

row_r2() {
  run_render_row r2 "R2 " account-switch-3487.test.jsx \
    "# #3487 R2：纯顾客 account-select 账密登录（可见/提交/token/清旧上下文+预取）+ 员工混合 4 登录点" \
    ACCOUNT_SELECT_CUSTOMER_PWD_LINK ACCOUNT_SELECT_PWD_SUBMIT ACCOUNT_SELECT_PWD_TOKEN \
    ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED ACCOUNT_SELECT_STAFF_LINK ACCOUNT_SELECT_STAFF_ITEMS
}

row_r3() {
  run_render_row r3 "R3 " resolve-login-3487.test.jsx \
    "# #3487 R3：resolveLogin 单上下文直登落盘上下文/清预取；多上下文进 account-select 不直登" \
    LOGIN_SINGLE_AUTO LOGIN_SINGLE_CONTEXT_SAVED LOGIN_PREFETCH_CLEARED \
    LOGIN_MULTI_SELECT_PAGE LOGIN_MULTI_NO_AUTO
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3487 R4：改动 3 个前端源码文件 ESLint no-undef=0（Node 22）"
  local lint_exit=2 no_undef=999 files=0
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    local files_list=(
      src/pages-weapp/Profile.jsx
      src/pages-weapp/account-select/AccountSelect.jsx
      src/services/api.js
    )
    local f
    for f in "${files_list[@]}"; do
      [ -f "$REPO/frontend-mobile/$f" ] && files=$((files + 1))
    done
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null || exit 2
      heavy ./node_modules/.bin/eslint "${files_list[@]}" -f json
    ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    lint_exit=$?
    if [ ! -s "$WORK/eslint.json" ]; then
      cat "$WORK/eslint.err" >&2
      no_undef=999
    else
      no_undef="$(node -e 'const fs=require("fs"); const raw=fs.readFileSync(process.argv[1],"utf8"); try { const r=JSON.parse(raw); let n=0; for (const f of r) for (const m of (f.messages||[])) if (m.ruleId==="no-undef") n++; process.stdout.write(String(n)); } catch(e) { process.stdout.write("999"); }' "$WORK/eslint.json")"
    fi
    [ -n "$no_undef" ] || no_undef=999
  fi
  emit LINT_EXIT "$lint_exit"
  emit LINT_NO_UNDEF "$no_undef"
  emit LINT_FILES "$files"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3487 R5：规格/用例/主题文档同步且旧门控清零（static，Owner 豁免见 D6）"
  local ui="docs/spec/ui/ui.md" ac="docs/cases/account-select.md" nav="docs/cases/navigation.md"
  local prof="docs/cases/profile.md" iam="docs/topics/iam/iam-notes.md"

  has() { grep -qE "$1" "$2" 2>/dev/null && printf '1' || printf '0'; }
  has_all() { # file pattern1 pattern2 ...
    local file="$1"; shift
    local p
    for p in "$@"; do
      if ! grep -qE "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
    done
    printf '1'
  }

  local ui_switch ui_pwd case_switch case_pwd nav_switch profile_switch iam_pwd
  ui_switch="$(has_all "$ui" '#3487' '所有已登录非游客')"
  ui_pwd="$(has_all "$ui" '#3487' '用户名密码登录' '含纯顾客')"
  case_switch="$(has_all "$ac" '#3487' '已登录非游客')"
  case_pwd="$(has_all "$ac" '#3487' '用户名密码登录' '始终显示' '含纯顾客')"
  nav_switch="$(has_all "$nav" '#3487' '所有已登录非游客')"
  profile_switch="$(has_all "$prof" '#3487' '所有已登录非游客')"
  iam_pwd="$(has_all "$iam" '#3487' '用户名密码登录' '始终显示')"

  local old_hits
  old_hits="$(grep -nE '仅员工场景显示|纯用户只退出登录|当前为员工上下文或可登录上下文|当前上下文为员工（claims\.role|login_contexts\.length > 1 \|\| isStaff|仅单一上下文（无员工身份）' \
    "$ui" "$ac" "$nav" "$prof" "$iam" 2>/dev/null || true)"
  local old_absent=1
  if [ -n "$old_hits" ]; then
    old_absent=0
    printf '%s\n' "$old_hits"
  fi

  emit DOC_UI_SWITCH_ALL "$ui_switch"
  emit DOC_UI_PWD_ALL "$ui_pwd"
  emit DOC_CASE_SWITCH_ALL "$case_switch"
  emit DOC_CASE_PWD_ALL "$case_pwd"
  emit DOC_NAV_SWITCH_ALL "$nav_switch"
  emit DOC_PROFILE_SWITCH_ALL "$profile_switch"
  emit DOC_IAM_PWD_ALL "$iam_pwd"
  emit DOC_OLD_GATES_ABSENT "$old_absent"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3487 R6：移动端全量 page-smoke 回归（Node 22 npm run smoke）"
  local smoke_exit=2 passed_positive=0 failed_tokens=999
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null || exit 2
      heavy npm run smoke
    ) > "$WORK/smoke.log" 2>&1
    smoke_exit=$?
    strip_ansi "$WORK/smoke.log" > "$WORK/smoke.clean.log"
    grep -E "^(Test Files|Tests )" "$WORK/smoke.clean.log" | tail -5
    if [ "$smoke_exit" -ne 0 ]; then
      echo "--- smoke output (tail) ---" >&2
      tail -40 "$WORK/smoke.clean.log" >&2
    fi
    if grep -qE 'Test Files[[:space:]]+[1-9][0-9]* passed' "$WORK/smoke.clean.log"; then
      passed_positive=1
    fi
    failed_tokens="$(grep -cE '(Test Files|Tests )[[:space:]].*failed' "$WORK/smoke.clean.log" 2>/dev/null || true)"
    [ -n "$failed_tokens" ] || failed_tokens=999
  fi
  emit SMOKE_EXIT "$smoke_exit"
  emit SMOKE_PASSED_FILES_POSITIVE "$passed_positive"
  emit SMOKE_FAILED_TOKENS "$failed_tokens"
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3487 R7：weapp fresh 构建通过且产物无原生 HTML 控件（Node 22 npm run build:weapp）"
  local build_exit=2 pages_js=0 native_html=999
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    rm -rf "$REPO/frontend-mobile/dist-weapp"
    (
      cd "$REPO/frontend-mobile" || exit 2
      node22_env >/dev/null || exit 2
      heavy npm run build:weapp
    ) > "$WORK/weapp-build.log" 2>&1
    build_exit=$?
    strip_ansi "$WORK/weapp-build.log" > "$WORK/weapp-build.clean.log"
    tail -20 "$WORK/weapp-build.clean.log"
    if [ "$build_exit" -ne 0 ]; then
      echo "WEAPP_BUILD_FAILURE: exit=$build_exit" >&2
    fi
    local js
    for js in \
      "$REPO/frontend-mobile/dist-weapp/pages-weapp/profile/index.js" \
      "$REPO/frontend-mobile/dist-weapp/pages-weapp/account-select/index.js"; do
      if [ -f "$js" ]; then
        pages_js=$((pages_js + 1))
        echo "WEAPP_PAGE_JS: $js"
      else
        echo "WEAPP_PAGE_JS_MISSING: $js"
      fi
    done
    if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
      native_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
        "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null \
        | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
      native_html="${native_html:-999}"
    fi
  fi
  emit WEAPP_BUILD_EXIT "$build_exit"
  emit WEAPP_PAGES_JS "$pages_js"
  emit WEAPP_NATIVE_HTML_WXML "$native_html"
  verify_lib_finish "$ISSUE"
}

rc_all=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-profile-switch.txt" ;;
    r2) artifact="$OUT_DIR/R2-account-select-pwd.txt" ;;
    r3) artifact="$OUT_DIR/R3-login-routing.txt" ;;
    r4) artifact="$OUT_DIR/R4-eslint.txt" ;;
    r5) artifact="$OUT_DIR/R5-docs.txt" ;;
    r6) artifact="$OUT_DIR/R6-smoke.txt" ;;
    r7) artifact="$OUT_DIR/R7-weapp-build.txt" ;;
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
      r7) row_r7 ;;
    esac
  } 2>&1 | tee "$artifact"
  rc="${PIPESTATUS[0]}"
  [ "$rc" = "0" ] || rc_all=1
done

exit "$rc_all"
