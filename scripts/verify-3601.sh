#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3601.sh — evidence runner for #3601
#   账密多登录点：失败隔离 / pending 失效态 / 跨账号提示 / 空 token 守卫
#
# Usage: bash scripts/verify-3601.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9>
#   r1  docs/evidence/3601/R1-backend-empty-token-guard.txt   PostLogin 空 token 守卫 + build
#   r2  docs/evidence/3601/R2-current-load-failure.txt        当前账号上下文失败不回落 + 重试
#   r3  docs/evidence/3601/R3-pending-missing-state.txt       pwd-select pending 缺失/损坏失效态
#   r4  docs/evidence/3601/R4-wx-account-disclosure.txt       跨账号提示 + 微信分区点击
#   r5  docs/evidence/3601/R5-login-stale-state.txt           登录页 pending 校验 + stale 清理
#   r6  docs/evidence/3601/R6-eslint.txt                      两前端源码文件 ESLint
#   r7  docs/evidence/3601/R7-mobile-smoke.txt                移动端全量 page-smoke 回归
#   r8  docs/evidence/3601/R8-weapp-build.txt                 weapp fresh 构建 + 原生标签探针
#   r9  docs/evidence/3601/R9-docs.txt                        文档同步 + 端点契约
#
# 约定（#3046）：首行 provenance、末行 RESULT: PASS|FAIL（verify_lib_finish 对账）；
# token 唯一源为计划 `## Evidence Contract`；重命令经 heavy-run.sh（host 锁）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9) ;;
  -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 0 ;;
  *)
    echo "usage: bash scripts/verify-3601.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3601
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

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

token_of() {
  local log="$1" name="$2" def="${3:-0}" val
  val="$(grep -hoE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$log" 2>/dev/null | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

emit_tokens() {
  local log="$1"
  shift
  local t
  for t in "$@"; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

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
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3601}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3601}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

# --- R1 backend build + targeted empty-token test ---------------------------

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3601 R1：PostLogin 空 token 守卫 + go build ./... + 定向测试"
  go_env
  local build_exit=2 tests_fail=999
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  build_exit=$?
  if [ "$build_exit" -ne 0 ]; then
    echo "--- go build output (tail) ---" >&2
    tail -40 "$WORK/build.log" >&2
  fi
  ( cd "$REPO/backend" && heavy go test ./handlers -run '^TestPostLoginEmptyToken3601$' -count=1 -v -timeout 10m ) > "$WORK/test.log" 2>&1
  local test_rc=$?
  strip_ansi "$WORK/test.log" > "$WORK/test.clean.log"
  if [ "$test_rc" -ne 0 ]; then
    echo "--- go test output (tail) ---" >&2
    tail -60 "$WORK/test.clean.log" >&2
  fi
  tests_fail="$(grep -cE '^--- FAIL:' "$WORK/test.clean.log" 2>/dev/null || true)"
  [ -n "$tests_fail" ] || tests_fail=999
  if [ "$test_rc" -ne 0 ] && [ "$tests_fail" = "0" ]; then
    tests_fail=999
  fi
  emit BACKEND_BUILD_EXIT "$build_exit"
  emit EMPTY_TOKEN_TESTS_FAIL "$tests_fail"
  emit_tokens "$WORK/test.clean.log" \
    EMPTY_TOKEN_502 EMPTY_TOKEN_CODE_50001 EMPTY_TOKEN_NO_COOKIE EMPTY_TOKEN_CONTROL_OK
  verify_lib_finish "$ISSUE"
}

# --- R2-R5 frontend render rows ---------------------------------------------

run_vitest() {
  local log="$1"
  shift
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@" --reporter=verbose
  ) > "$log" 2>&1
}

run_render_row() {
  local test_name="$1" test_file="$2" title="$3"
  shift 3
  local tokens=("$@")
  verify_lib_provenance "$ISSUE" || return 2
  echo "# $title"
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    local t
    for t in "${tokens[@]}"; do emit "$t" 0; done
    verify_lib_finish "$ISSUE"
    return 2
  fi
  local log="$WORK/vitest.log"
  run_vitest "$log" "scripts/page-smoke/$test_file" -t "$test_name"
  local rc=$?
  strip_ansi "$log" > "$WORK/vitest.clean.log"
  if [ "$rc" -ne 0 ]; then
    echo "--- vitest output (tail) ---" >&2
    tail -60 "$WORK/vitest.clean.log" >&2
  fi
  emit_tokens "$WORK/vitest.clean.log" "${tokens[@]}"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  run_render_row "R2 " account-select-3601.test.jsx \
    "# #3601 R2：已登录当前账号 login-contexts 失败不回落微信绑定账号 + 重试恢复" \
    CURRENT_FAIL_ERROR_SHOWN CURRENT_FAIL_NO_WX_CALL CURRENT_FAIL_NO_OTHER_ACCOUNT \
    CURRENT_RETRY_RECOVERED CURRENT_RETRY_ORG_COUNT
}

row_r3() {
  run_render_row "R3 " account-select-3601.test.jsx \
    "# #3601 R3：?mode=pwd-select pending 缺失/损坏失效态 + 返回登录 + pending 不继承旧徽标" \
    PWD_MODE_MISSING_EXPIRED_SHOWN PWD_MODE_MISSING_NO_WX_CALL PWD_MODE_MISSING_NO_OTHER_ACCOUNT \
    PWD_MODE_INVALID_PENDING_CLEARED PWD_MODE_BACK_TO_LOGIN PWD_MODE_PENDING_NO_STALE_BADGE
}

row_r4() {
  run_render_row "R4 " account-select-3601.test.jsx \
    "# #3601 R4：跨账号提示 + greeting/副标题/徽标归属隔离 + 微信分区点击 wx-login-select" \
    WX_DIFF_CURRENT_ORG_COUNT WX_DIFF_SECTION_TITLE WX_DIFF_WARNING_SHOWN \
    WX_DIFF_WX_CUSTOMER_ROW WX_DIFF_WX_CLICK_ENDPOINT WX_SAME_HIDDEN_NO_HINT \
    WX_DIFF_GREETING_ISOLATED WX_DIFF_SUBTITLE_CURRENT WX_DIFF_WX_ACCOUNT_NAME \
    WX_DIFF_BADGE_SINGLE WX_DIFF_BADGE_ISOLATED WX_DIFF_BADGE_USER_SCOPED
}

row_r5() {
  run_render_row "R5 " login-password-3601.test.jsx \
    "# #3601 R5：登录页 pending 校验 + stale 残留清理 + login_context.user_id" \
    LOGIN_PENDING_CLEARS_WX_PREFETCH LOGIN_INVALID_PENDING_BLOCKED \
    LOGIN_DIRECT_CLEARS_STALE_CONTEXTS LOGIN_DIRECT_TOKEN_OK LOGIN_PENDING_NO_TOKEN \
    LOGIN_DIRECT_CONTEXT_USER_ID
}

# --- R6 ESLint --------------------------------------------------------------

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3601 R6：改动 3 个前端源码文件 ESLint no-undef=0（Node 22）"
  local lint_exit=2 no_undef=999 files=0
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
  else
    local files_list=(
      src/pages-weapp/login/Login.jsx
      src/pages-weapp/account-select/AccountSelect.jsx
      src/utils/accountSelect.mjs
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

# --- R7 smoke ---------------------------------------------------------------

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3601 R7：移动端全量 page-smoke 回归（Node 22 npm run smoke）"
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
      tail -60 "$WORK/smoke.clean.log" >&2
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

# --- R8 weapp build ---------------------------------------------------------

row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3601 R8：weapp fresh 构建通过且产物无原生 HTML 控件（Node 22 npm run build:weapp）"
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
      "$REPO/frontend-mobile/dist-weapp/pages-weapp/login/index.js" \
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

# --- R9 docs / endpoint contract -------------------------------------------

has_all() {
  local file="$1"; shift
  local p
  for p in "$@"; do
    if ! grep -qE "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
  done
  printf '1'
}

row_r9() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3601 R9：文档/端点契约同步（static）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md" ac="docs/cases/account-select.md"

  local api_502 ui_cur ui_pwd ui_wx ui_member ui_greet ui_badge case_err case_owner
  api_502="$(has_all "$api" '#3601' '502 / 50001' '不返回.*空 token' '不写.*auth cookie')"
  ui_cur="$(has_all "$ui" '#3601' '无法加载当前账号登录点，请重试' '不回落' '重试')"
  ui_pwd="$(has_all "$ui" '#3601' '登录选择已失效，请返回重新登录' '返回登录' 'mode=pwd-select')"
  ui_wx="$(has_all "$ui" '#3601' '该微信绑定账号与当前登录账号不同，切换后将使用该账号登录')"
  ui_member="$(has_all "$ui" '#3601' 'member' '不是登录点' '4 个登录点')"
  ui_greet="$(has_all "$ui" '#3601' '选择登录点' '当前账号有 N 个登录点' '不得使用微信绑定账号')"
  ui_badge="$(has_all "$ui" '#3601' 'login_context' 'user_id' 'pending' '不显示「当前登录点」')"
  case_err="$(has_all "$ac" '#3601' '无法加载当前账号登录点，请重试' '登录选择已失效，请返回重新登录' '该微信绑定账号与当前登录账号不同，切换后将使用该账号登录' '4 个登录点')"
  case_owner="$(has_all "$ac" '#3601' '选择登录点' '微信账号：' '当前登录点' 'user_id')"

  sed -n '/^#### 账密登录多上下文响应（#3565）/,/^### 2\.3 /p' "$api" | sed '$d' > "$WORK/sec-3601.md"
  local endpoint_out endpoint_rc endpoint_summary unknown total
  endpoint_out="$(bash "$REPO/scripts/api-endpoint-check.sh" --check "$WORK/sec-3601.md" 2>&1)"
  endpoint_rc=$?
  printf '%s\n' "$endpoint_out"
  endpoint_summary="$(printf '%s\n' "$endpoint_out" | grep -E '^OK=[0-9]+ UNKNOWN=[0-9]+ TOTAL=[0-9]+$' | tail -n 1)"
  unknown="$(printf '%s\n' "$endpoint_summary" | sed -nE 's/.*UNKNOWN=([0-9]+).*/\1/p')"
  total="$(printf '%s\n' "$endpoint_summary" | sed -nE 's/.*TOTAL=([0-9]+).*/\1/p')"
  [ -n "$unknown" ] || unknown=999
  [ -n "$total" ] || total=0
  if [ "$endpoint_rc" -ne 0 ]; then
    echo "ENDPOINT_CHECK_FAILED: rc=$endpoint_rc" >&2
  fi

  emit DOC_API_EMPTY_TOKEN_502 "$api_502"
  emit DOC_UI_CURRENT_FAIL_NO_FALLBACK "$ui_cur"
  emit DOC_UI_PWD_MODE_EXPIRED "$ui_pwd"
  emit DOC_UI_WX_DIFF_HINT "$ui_wx"
  emit DOC_UI_MEMBER_NOT_LOGIN_POINT "$ui_member"
  emit DOC_UI_GREETING_ISOLATED "$ui_greet"
  emit DOC_UI_BADGE_ISOLATION "$ui_badge"
  emit DOC_CASE_ERROR_STATES "$case_err"
  emit DOC_CASE_ACCOUNT_OWNERSHIP "$case_owner"
  emit DOC_ENDPOINT_UNKNOWN "$unknown"
  emit DOC_ENDPOINT_SECTION_TOTAL "$total"
  verify_lib_finish "$ISSUE"
}

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-backend-empty-token-guard.txt" ;;
  r2) ARTIFACT="$OUT_DIR/R2-current-load-failure.txt" ;;
  r3) ARTIFACT="$OUT_DIR/R3-pending-missing-state.txt" ;;
  r4) ARTIFACT="$OUT_DIR/R4-wx-account-disclosure.txt" ;;
  r5) ARTIFACT="$OUT_DIR/R5-login-stale-state.txt" ;;
  r6) ARTIFACT="$OUT_DIR/R6-eslint.txt" ;;
  r7) ARTIFACT="$OUT_DIR/R7-mobile-smoke.txt" ;;
  r8) ARTIFACT="$OUT_DIR/R8-weapp-build.txt" ;;
  r9) ARTIFACT="$OUT_DIR/R9-docs.txt" ;;
esac
# Capture output first and publish the artifact only after the row has finished:
# truncating a tracked artifact before verify_lib_provenance would mark the tree
# dirty even when the evidence run itself started from a clean worktree.
RUN_OUT="$WORK/row-$MODE.out"
{
  case "$MODE" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    r6) row_r6 ;;
    r7) row_r7 ;;
    r8) row_r8 ;;
    r9) row_r9 ;;
  esac
} > "$RUN_OUT" 2>&1
rc=$?
cat "$RUN_OUT" > "$ARTIFACT"
cat "$RUN_OUT"
exit "$rc"
