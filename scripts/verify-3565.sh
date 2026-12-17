#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3565.sh — evidence runner for #3565
#   weapp 多组织员工账密登录选择组织 + 切换登录点当前账号上下文
#
# Usage: bash scripts/verify-3565.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12|r13>
#   r1  docs/evidence/3565/R1-iam-password-contexts.txt   beaconiam 多上下文选择测试
#   r2  docs/evidence/3565/R2-iam-login-contexts.txt      beaconiam login-contexts 测试
#   r3  docs/evidence/3565/R3-login-password-selection.txt PostLogin 多上下文透传
#   r4  docs/evidence/3565/R4-login-select.txt            login-select 双模式 + 错误映射
#   r5  docs/evidence/3565/R5-login-contexts.txt          login-contexts 代理 + 鉴权
#   r6  docs/evidence/3565/R6-login-password-ui.txt       Login 账密多上下文 jsdom
#   r7  docs/evidence/3565/R7-account-select-pending.txt  AccountSelect pending 流程 jsdom
#   r8  docs/evidence/3565/R8-account-select-switch.txt   AccountSelect 已登录切换 jsdom
#   r9  docs/evidence/3565/R9-eslint.txt                  3 源码文件 ESLint no-undef=0
#   r10 docs/evidence/3565/R10-mobile-smoke.txt           移动端全量 smoke 回归
#   r11 docs/evidence/3565/R11-weapp-build.txt            weapp fresh 构建 + wxml 探针
#   r12 docs/evidence/3565/R12-backend-build.txt          backend go build + 3565 定向测试
#   r13 docs/evidence/3565/R13-docs.txt                   文档/端点契约同步
#
# 约定（#3046）：首行 provenance、末行 RESULT: PASS|FAIL（verify_lib_finish 对账）；
# token 唯一源为计划 `## Evidence Contract`；重命令经 heavy-run.sh（host 锁）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12|r13) ;;
  -h|--help) awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"; exit 0 ;;
  *)
    echo "usage: bash scripts/verify-3565.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12|r13>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3565
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
BEACONIAM_DIR="${BEACONIAM_DIR:-$HOME/beaconiam}"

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
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3565}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3565}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

# --- beaconiam rows (R1/R2) -------------------------------------------------

beaconiam_precheck() {
  if [ ! -d "$BEACONIAM_DIR/.git" ]; then
    echo "INFRA-BLOCKED: beaconiam repo missing at BEACONIAM_DIR=$BEACONIAM_DIR" >&2
    return 2
  fi
  if [ -n "$(git -C "$BEACONIAM_DIR" status --porcelain 2>/dev/null)" ]; then
    echo "INFRA-BLOCKED: beaconiam working tree dirty at $BEACONIAM_DIR" >&2
    return 2
  fi
  return 0
}

run_beaconiam_row() {
  local title="$1"
  shift
  local tokens=("$@")
  verify_lib_provenance "$ISSUE" || return 2
  echo "# $title"
  beaconiam_precheck || return 2
  local commit
  commit="$(git -C "$BEACONIAM_DIR" rev-parse HEAD)"
  printf 'BEACONIAM_COMMIT=%s dirty=false\n' "$commit"
  local log="$WORK/beaconiam.log"
  ( cd "$BEACONIAM_DIR" && heavy go test ./internal/auth -run 'TestPasswordLoginContext3565' -count=1 -v -timeout 5m ) > "$log" 2>&1
  local rc=$?
  local t
  if [ "$rc" -ne 0 ]; then
    echo "--- beaconiam test output (tail) ---" >&2
    tail -40 "$log" >&2
  fi
  for t in "${tokens[@]}"; do
    emit "$t" "$(token_of "$log" "$t" 0)"
  done
  verify_lib_finish "$ISSUE"
}

row_r1() {
  run_beaconiam_row "# #3565 R1：beaconiam password grant 多上下文选择 + 单组织/顾客直签" \
    IAM_MULTI_NEEDS_SELECTION IAM_MULTI_NO_ACCESS_TOKEN IAM_MULTI_ORG_CONTEXTS IAM_MULTI_CUSTOMER_CONTEXT \
    IAM_SELECT_ORG_OID_MATCH IAM_SELECT_ORG_ROLE_STAFF IAM_SELECT_ORG_FN_ROLES_NONEMPTY IAM_SELECT_CUSTOMER_TID_EMPTY \
    IAM_EXCHANGE_REUSE_400 IAM_NON_MEMBER_403 IAM_SINGLE_ORG_DIRECT IAM_PURE_CUSTOMER_DIRECT IAM_PHONE_IDENTIFIER_OK
}

row_r2() {
  run_beaconiam_row "# #3565 R2：beaconiam login-contexts 查询 + 匿名 401" \
    IAM_LOGIN_CONTEXTS_200 IAM_LOGIN_CONTEXTS_ORG_COUNT IAM_LOGIN_CONTEXTS_CUSTOMER IAM_LOGIN_CONTEXTS_ANON_401
}

# --- tuneloop backend rows (R3/R4/R5) --------------------------------------

run_backend_row() {
  local regex="$1" title="$2"
  shift 2
  local tokens=("$@")
  verify_lib_provenance "$ISSUE" || return 2
  echo "# $title"
  go_env
  local log="$WORK/go-$regex.log" rc=0
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$regex" -count=1 -v -timeout 10m ) > "$log" 2>&1
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "--- go test output (tail) ---" >&2
    tail -60 "$log" >&2
  fi
  emit_tokens "$log" "${tokens[@]}"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  run_backend_row '^TestPostLoginMultiContext3565$' \
    "# #3565 R3：PostLogin 透传多上下文选择并复用 #3243 展示契约" \
    POSTLOGIN_NEEDS_SELECTION POSTLOGIN_EXCHANGE_TOKEN_PRESENT POSTLOGIN_NO_ACCESS_TOKEN \
    POSTLOGIN_ORG_FIRST POSTLOGIN_CUSTOMER_LAST POSTLOGIN_ROLE_BADGES POSTLOGIN_NO_COOKIE POSTLOGIN_SINGLE_TOKEN_UNCHANGED
}

row_r4() {
  run_backend_row '^TestPostLoginSelect3565$' \
    "# #3565 R4：login-select 双模式（exchange/bearer）与错误映射" \
    LOGIN_SELECT_EXCHANGE_OK LOGIN_SELECT_TOKEN_SET LOGIN_SELECT_EXPIRED_40110 \
    LOGIN_SELECT_BEARER_ORG_OK LOGIN_SELECT_BEARER_CUSTOMER_CLIENT LOGIN_SELECT_ANON_40104 LOGIN_SELECT_NON_MEMBER_403
}

row_r5() {
  run_backend_row '^TestLoginContexts3565$' \
    "# #3565 R5：login-contexts 代理、展示富化与鉴权" \
    LOGIN_CONTEXTS_200 LOGIN_CONTEXTS_ORG_COUNT LOGIN_CONTEXTS_CUSTOMER \
    LOGIN_CONTEXTS_ROLE_BADGES LOGIN_CONTEXTS_ANON_40104 LOGIN_CONTEXTS_FORWARDS_BEARER
}

# --- frontend render rows (R6/R7/R8) ---------------------------------------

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

row_r6() {
  run_render_row "R6 " login-password-3565.test.jsx \
    "# #3565 R6：登录页账密多上下文 UI（不写 token + pending + 导航；直接令牌写上下文）" \
    LOGIN_NEEDS_SELECTION_NO_TOKEN LOGIN_PENDING_SAVED LOGIN_NAVIGATE_ACCOUNT_SELECT \
    LOGIN_DIRECT_TOKEN_OK LOGIN_DIRECT_CONTEXT_SAVED LOGIN_PLACEHOLDER_USERNAME
}

row_r7() {
  run_render_row "R7 " account-select-3565.test.jsx \
    "# #3565 R7：AccountSelect pending 账密选择（组织列表/选择/过期）" \
    PENDING_RENDERS_ORG_COUNT PENDING_CUSTOMER_ROW PENDING_CLICK_ORG_LOGIN_SELECT \
    PENDING_STAFF_TOKEN_STORED PENDING_LOGIN_CONTEXT_ORG PENDING_LOGIN_CONTEXTS_SAVED \
    PENDING_CLEARED PENDING_NO_WX_ACCOUNTS_CALL PENDING_EXPIRED_MESSAGE
}

row_r8() {
  run_render_row "R8 " account-select-3565.test.jsx \
    "# #3565 R8：AccountSelect 已登录切换（当前账号上下文分区 + 微信账号去重 + 双端点）" \
    SWITCH_CURRENT_CONTEXTS_FETCHED SWITCH_CURRENT_ORG_COUNT SWITCH_WX_DISTINCT_SECTION \
    SWITCH_WX_SAME_USER_HIDDEN SWITCH_CLICK_ORG_LOGIN_SELECT SWITCH_CLICK_WX_SELECT
}

# --- R9 ESLint --------------------------------------------------------------

row_r9() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3565 R9：改动 3 个前端源码文件 ESLint no-undef=0（Node 22）"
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

# --- R10 smoke --------------------------------------------------------------

row_r10() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3565 R10：移动端全量 page-smoke 回归（Node 22 npm run smoke）"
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

# --- R11 weapp build --------------------------------------------------------

row_r11() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3565 R11：weapp fresh 构建通过且产物无原生 HTML 控件（Node 22 npm run build:weapp）"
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

# --- R12 backend build + targeted tests ------------------------------------

row_r12() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3565 R12：backend go build ./... + 3565 定向测试"
  go_env
  local build_exit=2 tests_fail=999 run_positive=0
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/build.log" 2>&1
  build_exit=$?
  if [ "$build_exit" -ne 0 ]; then
    echo "--- go build output (tail) ---" >&2
    tail -40 "$WORK/build.log" >&2
  fi
  ( cd "$REPO/backend" && heavy go test ./handlers ./services -run '3565' -count=1 -v -timeout 10m ) > "$WORK/test.log" 2>&1
  local test_rc=$?
  strip_ansi "$WORK/test.log" > "$WORK/test.clean.log"
  if [ "$test_rc" -ne 0 ]; then
    echo "--- go test output (tail) ---" >&2
    tail -60 "$WORK/test.clean.log" >&2
  fi
  tests_fail="$(grep -cE '^--- FAIL:' "$WORK/test.clean.log" 2>/dev/null || true)"
  [ -n "$tests_fail" ] || tests_fail=999
  if grep -qE '^=== RUN' "$WORK/test.clean.log" 2>/dev/null; then
    run_positive=1
  fi
  emit BACKEND_BUILD_EXIT "$build_exit"
  emit BACKEND_TESTS_FAIL "$tests_fail"
  emit BACKEND_TESTS_RUN_POSITIVE "$run_positive"
  verify_lib_finish "$ISSUE"
}

# --- R13 docs / endpoint contract ------------------------------------------

has_all() {
  local file="$1"; shift
  local p
  for p in "$@"; do
    if ! grep -qE "$p" "$file" 2>/dev/null; then printf '0'; return 0; fi
  done
  printf '1'
}

row_r13() {
  verify_lib_provenance "$ISSUE" || return 2
  echo "# #3565 R13：文档/端点契约同步（static，Owner 豁免见 D8）"
  local api="docs/spec/api/api.md" ui="docs/spec/ui/ui.md"
  local ac="docs/cases/account-select.md" iam="docs/topics/iam/iam-notes.md"
  local iam_api="${BEACONIAM_DIR:-$HOME/beaconiam}/docs/api.md"

  local api_select api_contexts ui_pwd ui_switch case_pwd iam_ident iam_api_ok
  api_select="$(has_all "$api" '#3565' 'POST /api/auth/login-select')"
  api_contexts="$(has_all "$api" '#3565' 'GET /api/auth/login-contexts')"
  ui_pwd="$(has_all "$ui" '#3565' '账密多上下文选择' 'pwd_login_pending')"
  ui_switch="$(has_all "$ui" '#3565' '当前账号登录点' '当前微信绑定账号')"
  case_pwd="$(has_all "$ac" '#3565' 'needs_context_selection' 'pwd_login_pending')"
  iam_ident="$(has_all "$iam" '11 位手机号' '456789' 'password-login-select' 'login-contexts')"
  if [ -r "$iam_api" ] && grep -qE 'password-login-select' "$iam_api" 2>/dev/null && grep -qE 'login-contexts' "$iam_api" 2>/dev/null; then
    iam_api_ok=1
  else
    iam_api_ok=0
    iam_ident=0
  fi

  local old_hits old_absent=1
  old_hits="$(grep -nE '切换页只显示微信|仅显示微信绑定顾客|只显示微信绑定顾客账号|账密登录只落顾客' "$api" "$ui" "$ac" "$iam" 2>/dev/null || true)"
  if [ -n "$old_hits" ]; then
    old_absent=0
    printf '%s\n' "$old_hits"
  fi

  # Extract the #3565 new api.md section (only tuneloop endpoints).
  sed -n '/^### 2\.2b /,/^### 2\.3 /p' "$api" | sed '$d' > "$WORK/sec-3565.md"
  local endpoint_out endpoint_rc endpoint_summary unknown total
  endpoint_out="$(bash "$REPO/scripts/api-endpoint-check.sh" --check "$WORK/sec-3565.md" 2>&1)"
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

  emit DOC_API_LOGIN_SELECT "$api_select"
  emit DOC_API_LOGIN_CONTEXTS "$api_contexts"
  emit DOC_UI_PASSWORD_SELECTION "$ui_pwd"
  emit DOC_UI_SWITCH_CURRENT "$ui_switch"
  emit DOC_CASE_PASSWORD_SELECTION "$case_pwd"
  emit DOC_IAM_IDENTIFIER "$iam_ident"
  emit DOC_OLD_WX_ONLY_ABSENT "$old_absent"
  emit DOC_ENDPOINT_UNKNOWN "$unknown"
  emit DOC_ENDPOINT_SECTION_TOTAL "$total"
  verify_lib_finish "$ISSUE"
}

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-iam-password-contexts.txt" ;;
  r2) ARTIFACT="$OUT_DIR/R2-iam-login-contexts.txt" ;;
  r3) ARTIFACT="$OUT_DIR/R3-login-password-selection.txt" ;;
  r4) ARTIFACT="$OUT_DIR/R4-login-select.txt" ;;
  r5) ARTIFACT="$OUT_DIR/R5-login-contexts.txt" ;;
  r6) ARTIFACT="$OUT_DIR/R6-login-password-ui.txt" ;;
  r7) ARTIFACT="$OUT_DIR/R7-account-select-pending.txt" ;;
  r8) ARTIFACT="$OUT_DIR/R8-account-select-switch.txt" ;;
  r9) ARTIFACT="$OUT_DIR/R9-eslint.txt" ;;
  r10) ARTIFACT="$OUT_DIR/R10-mobile-smoke.txt" ;;
  r11) ARTIFACT="$OUT_DIR/R11-weapp-build.txt" ;;
  r12) ARTIFACT="$OUT_DIR/R12-backend-build.txt" ;;
  r13) ARTIFACT="$OUT_DIR/R13-docs.txt" ;;
esac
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
    r10) row_r10 ;;
    r11) row_r11 ;;
    r12) row_r12 ;;
    r13) row_r13 ;;
  esac
} 2>&1 | tee "$ARTIFACT"
rc="${PIPESTATUS[0]}"
exit "$rc"
