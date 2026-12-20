#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3656.sh — evidence runner for #3656 (Rev 3)
#   R1 后端当前组织上下文/scope/认领/迁移+守卫（定向 Go 测试）
#   R2 PC 角色矩阵真实 DOM（headless Chromium）
#   R3 PC 消息中心维修通知点击直达（headless Chromium）
#   R4 PC 纯函数 + 源码接线（node --test）
#   R5 PC ESLint + 既有 node tests + build
#   R6 移动端 /my-repairs 角色矩阵真实 render（vitest）
#   R7 移动端 ESLint + 回归 vitest + build:h5/weapp + wxml 探针
#   R8 核心文档 + 认领路由注册 + 计划端点门
#   R9 网点技师绑定只读巡检脚本 fixture 正负例 + runbook
# 用法：bash scripts/verify-3656.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9>
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9) ;;
  -h|--help)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
    exit 0
    ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3656
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck disable=SC1091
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

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3656}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3656}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/tmp"
BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

info() { printf '# %s\n' "$*" >> "$BODY"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

emit_check() {
  local token="$1" actual="$2" expected="$3"
  verify_lib_emit "$token=$actual" >> "$BODY"
  printf '%s=%s\n' "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    echo "CHECK:$token=MISMATCH actual=$actual expected=$expected" >&2
    MODE_FAIL=1
  fi
}

want_from_log() {
  local token="$1" expected="$2" log="$3" actual
  actual="$(tok "$log" "$token")"
  emit_check "$token" "$actual" "$expected"
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL" prov
  mkdir -p "$(dirname "$artifact")"
  if ! prov="$(verify_lib_provenance "$ISSUE")"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    return 2
  fi
  {
    printf '%s\n' "$prov"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  printf '%s\n' "$result_line" >> "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:' | tail -n 15 || true
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

run_ui_row() {
  local scope="$1" artifact="$2" rc_token="$3"; shift 3
  local out="$WORK/$scope.out" log="$WORK/$scope.log" rc=0 tokname
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO" && TMPDIR="$WORK/tmp" heavy node "$REPO/scripts/verify-3656-ui.mjs" "$scope" ) > "$out" 2> "$log" || rc=$?
  for tokname in "$@"; do
    want_from_log "$tokname" 1 "$out"
  done
  if [ "$rc" = "0" ]; then emit_check "$rc_token" 0 0; else emit_check "$rc_token" 1 0; fi
  if [ "$rc" != "0" ]; then
    tail -40 "$log" | sed 's/^/# ui: /' >> "$BODY"
  fi
  finish_artifact "$OUT_DIR/$artifact"
}

run_r1() {
  : > "$BODY"; MODE_FAIL=0
  go_env
  local build_rc=0 new_rc=0 old_rc=0 db_rc=0
  ( cd "$REPO/backend" || exit 2; heavy go build ./... ) > "$WORK/r1-build.log" 2>&1 || build_rc=$?
  ( cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^TestRepair3656_' -count=1 -v -timeout 15m
  ) > "$WORK/r1-new.log" 2>&1 || new_rc=$?
  ( cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^(TestListTasks2116_IncludesSubmitterName|TestListTasks2122_SiteStaffInvisible|TestListTasks2128_TimeWindow|TestListMerchantRepairServices2129|TestListMerchantRepairServices_2229_SiteAdminVisibilityAndUnmask|TestRepairService2513_.*|TestRepairService_TaskListScopes|TestMerchantTechLegacyRepairVisibility3613|TestRepairService_LeafOrgTenantScope_2134|TestRepairService_MerchantParentTenantScope_2134|TestRepairService_LeafOrgScope_Isolation_2134|TestListMerchantRepairServices_SharedTenantNoLeak_2248|TestCreateRepairService_WriteAnchoredToMerchantOrg_2248|TestRepairDomain_ExplicitScopeIsolation_2261)$' -count=1 -v -timeout 15m
  ) > "$WORK/r1-old.log" 2>&1 || old_rc=$?
  ( cd "$REPO/backend" || exit 2
    heavy go test ./database -run '^TestRepair3656_' -count=1 -v -timeout 10m
  ) > "$WORK/r1-db.log" 2>&1 || db_rc=$?
  strip_ansi "$WORK/r1-new.log" > "$WORK/r1-new.clean.log"
  strip_ansi "$WORK/r1-old.log" > "$WORK/r1-old.clean.log"
  strip_ansi "$WORK/r1-db.log" > "$WORK/r1-db.clean.log"
  cat "$WORK/r1-new.clean.log" "$WORK/r1-old.clean.log" "$WORK/r1-db.clean.log" > "$WORK/r1-all.clean.log"
  info "backend_build_rc=$build_rc handlers_new_rc=$new_rc handlers_existing_rc=$old_rc database_rc=$db_rc"
  if [ "$build_rc" != "0" ]; then tail -30 "$WORK/r1-build.log" | sed 's/^/# build: /' >> "$BODY"; fi
  if [ "$new_rc" != "0" ]; then tail -80 "$WORK/r1-new.clean.log" | sed 's/^/# new-test: /' >> "$BODY"; fi
  if [ "$old_rc" != "0" ]; then tail -80 "$WORK/r1-old.clean.log" | sed 's/^/# existing-test: /' >> "$BODY"; fi
  if [ "$db_rc" != "0" ]; then tail -60 "$WORK/r1-db.clean.log" | sed 's/^/# db-test: /' >> "$BODY"; fi
  if [ "$build_rc" = "0" ]; then emit_check B3656_BACKEND_BUILD_EXIT 0 0; else emit_check B3656_BACKEND_BUILD_EXIT 1 0; fi
  if [ "$new_rc" = "0" ]; then emit_check B3656_HANDLERS_TEST_EXIT 0 0; else emit_check B3656_HANDLERS_TEST_EXIT 1 0; fi
  if [ "$old_rc" = "0" ]; then emit_check B3656_EXISTING_TESTS_EXIT 0 0; else emit_check B3656_EXISTING_TESTS_EXIT 1 0; fi
  if [ "$db_rc" = "0" ]; then emit_check B3656_DATABASE_TEST_EXIT 0 0; else emit_check B3656_DATABASE_TEST_EXIT 1 0; fi
  for tokname in B3656_MERCHANT_STAFF_TABS B3656_PURE_TECH_TABS B3656_COMBINED_TABS B3656_SITE_TABS \
    B3656_PLATFORM_DENIED B3656_CROSS_ORG_NO_AMPLIFY B3656_SITE_ORG_TECH_GUARD \
    B3656_ENSURE_SITE_MEMBER_DROPS_TECH B3656_MERCHANT_ALL_SCOPE B3656_SITE_ALL_SCOPE \
    B3656_SITE_MINE_CREATED_BY B3656_TECH_MINE_WORKER B3656_TECH_UNASSIGNED_NONTERMINAL \
    B3656_COMBINED_MINE_TECH B3656_SERVICE_ALL_SCOPE B3656_SERVICE_TECH_MINE B3656_SERVICE_COMBINED \
    B3656_SITE_SERVICE_DENIED B3656_SCOPE_FORBIDDEN_403 B3656_INVALID_SCOPE_400 \
    B3656_PAGE_SIZE_WHITELIST B3656_ORDER_CREATED_DESC B3656_TIME_RANGE B3656_CLAIM_CONCURRENCY \
    B3656_CLAIM_RULES B3656_WORK_DETAIL_PARITY B3656_SERVICE_DETAIL_PARITY B3656_CUSTOMER_PATH \
    B3656_ME_REPAIR_ACCESS B3656_CREATED_BY_ARTIFACT B3656_CROSS_MERCHANT; do
    want_from_log "$tokname" 1 "$WORK/r1-all.clean.log"
  done
  finish_artifact "$OUT_DIR/R1-backend-visibility.txt"
}

run_r2() {
  run_ui_row roles R2-role-tabs-ui.txt R2_UI_EXIT \
    UI3656_MERCHANT_DEFAULT_SERVICE UI3656_MERCHANT_WORK_BUTTONS UI3656_TECH_DEFAULT_SERVICE_MINE \
    UI3656_TECH_WORK_BUTTONS UI3656_COMBINED_BUTTONS UI3656_SITE_ONLY_WORK UI3656_SITE_WORK_BUTTONS \
    UI3656_SERVICE_NO_UNASSIGNED UI3656_SCOPE_SINGLE_SELECT UI3656_PAGE_SIZE_25_50 \
    UI3656_TIME_RANGE_TAG_REMOVABLE UI3656_STATUS_PLACEHOLDER UI3656_PAGE_NO_DUPLICATE_TITLE \
    UI3656_CLAIM_BUTTON_FLOW UI3656_SCOPE_FORBIDDEN_ALERT UI3656_CUSTOMER_NO_ACCESS \
    UI3656_PLATFORM_ADMIN_DENIED UI3656_DEEPLINK_OPENS_DETAIL UI3656_NO_JS_ERRORS
}

run_r3() {
  run_ui_row notif R3-notification-route-ui.txt R3_UI_EXIT \
    UI3656_NOTIF_NAVIGATE UI3656_NOTIF_ORDER_QUERY UI3656_NOTIF_READ_POST \
    UI3656_NOTIF_MISSING_ID_BASE UI3656_NOTIF_INVITE_STILL
}

run_r4() {
  local log="$WORK/r4.log" rc=0
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/frontend-pc" && node --test \
      tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs \
      src/config/menuPermissions.test.js ) > "$log" 2>&1 || rc=$?
  if [ "$rc" != "0" ]; then tail -60 "$log" | sed 's/^/# node: /' >> "$BODY"; fi
  for tokname in T3656_ACCESS_NORMALIZE T3656_ACCESS_SCOPES T3656_ACCESS_INVALID_NONE \
    T3656_MENU_ROLE_MATRIX T3656_MENU_EXCLUDES_PLATFORM T3656_MENU_CUSTOMER_DENIED \
    T3656_SOURCE_MENU_LABEL T3656_SOURCE_BREADCRUMB_TITLE T3656_SOURCE_NO_CARD_TITLE \
    T3656_SOURCE_SERVER_ACCESS T3656_SOURCE_PAGE_SIZE T3656_SOURCE_NO_DEFAULT_RANGE \
    T3656_NOTIF_ROUTE; do
    want_from_log "$tokname" 1 "$log"
  done
  if [ "$rc" = "0" ]; then emit_check R4_NODE_TEST_EXIT 0 0; else emit_check R4_NODE_TEST_EXIT 1 0; fi
  finish_artifact "$OUT_DIR/R4-node-tests.txt"
}

run_r5() {
  local e_log="$WORK/r5-eslint.log" t_log="$WORK/r5-test.log" b_log="$WORK/r5-build.log"
  local e_rc=0 t_rc=0 b_rc=0 undef=0
  : > "$BODY"; MODE_FAIL=0
  ( cd "$REPO/frontend-pc" && heavy ./node_modules/.bin/eslint \
      src/App.jsx src/config/menuPermissions.js src/components/ProtectedRoute.jsx \
      src/utils/businessRole.js src/utils/repairAccess.js src/utils/notificationRoute.js \
      src/pages/admin/repair/MerchantRepairList.jsx src/components/NotificationCenter.jsx ) > "$e_log" 2>&1 || e_rc=$?
  undef="$(grep -c 'no-undef' "$e_log" 2>/dev/null || true)"
  [ -n "$undef" ] || undef=0
  if [ "$e_rc" = "0" ]; then emit_check T3656_PC_ESLINT_EXIT 0 0; else emit_check T3656_PC_ESLINT_EXIT 1 0; fi
  emit_check T3656_PC_ESLINT_UNDEF "$undef" 0
  ( cd "$REPO/frontend-pc" && heavy node --test \
      src/config/menuPermissions.test.js src/utils/businessRole.test.js ) > "$t_log" 2>&1 || t_rc=$?
  if [ "$t_rc" = "0" ]; then emit_check T3656_PC_EXISTING_TESTS_EXIT 0 0; else emit_check T3656_PC_EXISTING_TESTS_EXIT 1 0; fi
  ( cd "$REPO/frontend-pc" && TMPDIR="$WORK/tmp" heavy npm run build ) > "$b_log" 2>&1 || b_rc=$?
  if [ "$b_rc" = "0" ]; then emit_check T3656_PC_BUILD_EXIT 0 0; else emit_check T3656_PC_BUILD_EXIT 1 0; fi
  if [ "$e_rc" != "0" ]; then tail -30 "$e_log" | sed 's/^/# eslint: /' >> "$BODY"; fi
  if [ "$t_rc" != "0" ]; then tail -30 "$t_log" | sed 's/^/# test: /' >> "$BODY"; fi
  if [ "$b_rc" != "0" ]; then tail -30 "$b_log" | sed 's/^/# build: /' >> "$BODY"; fi
  finish_artifact "$OUT_DIR/R5-pc-lint-build.txt"
}

run_r6() {
  local log="$WORK/r6.log" clean="$WORK/r6.clean.log" rc=0
  : > "$BODY"; MODE_FAIL=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    TMPDIR="$WORK/tmp" heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/repair-visibility-3656.test.jsx --reporter=verbose
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$clean"
  if [ "$rc" != "0" ]; then tail -80 "$clean" | sed 's/^/# vitest: /' >> "$BODY"; fi
  for tokname in M3656_MERCHANT_STAFF_SERVICE_DEFAULT M3656_MERCHANT_STAFF_WORK_SCOPE_ALL \
    M3656_SITE_ONLY_WORK M3656_SITE_NO_SERVICE_CALL M3656_TECH_SERVICE_MINE \
    M3656_TECH_WORK_MINE_AND_UNASSIGNED M3656_COMBINED_SERVICE_ALL \
    M3656_SCOPE_403_EXPLICIT_ERROR M3656_CUSTOMER_UNCHANGED; do
    want_from_log "$tokname" 1 "$clean"
  done
  if [ "$rc" = "0" ]; then emit_check R6_VITEST_EXIT 0 0; else emit_check R6_VITEST_EXIT 1 0; fi
  finish_artifact "$OUT_DIR/R6-mobile-ui.txt"
}

run_r7() {
  local e_log="$WORK/r7-eslint.log" v_log="$WORK/r7-vitest.log" h5_log="$WORK/r7-h5.log" w_log="$WORK/r7-weapp.log"
  local e_rc=0 v_rc=0 h5_rc=0 w_rc=0 undef=0 raw_count=999
  : > "$BODY"; MODE_FAIL=0
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/eslint src/pages/MyRepairs.jsx
  ) > "$e_log" 2>&1 || e_rc=$?
  undef="$(grep -c 'no-undef' "$e_log" 2>/dev/null || true)"
  [ -n "$undef" ] || undef=0
  if [ "$e_rc" = "0" ]; then emit_check M3656_ESLINT_EXIT 0 0; else emit_check M3656_ESLINT_EXIT 1 0; fi
  emit_check M3656_ESLINT_UNDEF "$undef" 0

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    TMPDIR="$WORK/tmp" heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/repair-visibility-3656.test.jsx \
      scripts/page-smoke/repair-merchant-tech-3613.test.jsx --reporter=dot
  ) > "$v_log" 2>&1 || v_rc=$?
  if [ "$v_rc" = "0" ]; then emit_check M3656_REGRESSION_VITEST_EXIT 0 0; else emit_check M3656_REGRESSION_VITEST_EXIT 1 0; fi

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    TMPDIR="$WORK/tmp" heavy npm run build:h5
  ) > "$h5_log" 2>&1 || h5_rc=$?
  if [ "$h5_rc" = "0" ]; then emit_check M3656_H5_BUILD_EXIT 0 0; else emit_check M3656_H5_BUILD_EXIT 1 0; fi

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    TMPDIR="$WORK/tmp" heavy npm run build:weapp
  ) > "$w_log" 2>&1 || w_rc=$?
  if [ "$w_rc" = "0" ]; then emit_check M3656_WEAPP_BUILD_EXIT 0 0; else emit_check M3656_WEAPP_BUILD_EXIT 1 0; fi

  if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' \
      "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null \
      | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
    [ -n "$raw_count" ] || raw_count=999
  fi
  emit_check M3656_WXML_RAW_HTML "$raw_count" 0
  if [ "$e_rc" != "0" ]; then tail -20 "$e_log" | sed 's/^/# eslint: /' >> "$BODY"; fi
  if [ "$v_rc" != "0" ]; then tail -40 "$v_log" | sed 's/^/# vitest: /' >> "$BODY"; fi
  if [ "$h5_rc" != "0" ]; then tail -20 "$h5_log" | sed 's/^/# h5: /' >> "$BODY"; fi
  if [ "$w_rc" != "0" ]; then tail -20 "$w_log" | sed 's/^/# weapp: /' >> "$BODY"; fi
  finish_artifact "$OUT_DIR/R7-mobile-build.txt"
}

doc_has_all() {
  local file="$1"; shift
  local phrase
  for phrase in "$@"; do
    grep -Fq "$phrase" "$file" || return 1
  done
  return 0
}

run_r8() {
  local pass=0 ok=1
  : > "$BODY"; MODE_FAIL=0
  if doc_has_all docs/spec/ui/ui.md \
      '交易管理 → 维修管理' 'TuneLoop / 交易管理 / 维修管理' '页面内无重复总标题' \
      'service_scopes' 'work_scopes' 'excludeSystemRoles' 'default_tab' 'page_size' \
      '25' '50' 'created_at DESC' '未分配' '服务单范围按钮'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL ui.md"
  fi
  emit_check T3656_DOC_UI_MENU "$pass" 1
  if doc_has_all docs/spec/ui/ui.md \
      '商户管理员/直属员工' '纯维修师' '维修师 + 商户管理/员工' '网点管理员/网点员工' '平台/系统管理员'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL ui.md role matrix"
  fi
  emit_check T3656_DOC_UI_ROLE_MATRIX "$pass" 1

  if doc_has_all docs/spec/api/api.md \
      'scope=all|mine|unassigned' 'page_size' '25/50' 'created_at DESC' '/api/admin/repair-services' \
      'repair_access' '40305' 'start/end'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL api scope"
  fi
  emit_check T3656_DOC_API_SCOPE "$pass" 1
  if doc_has_all docs/spec/api/api.md \
      '/api/repair-requests/:id/claim' 'POST' '409/40900' 'can_claim'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL api claim"
  fi
  emit_check T3656_DOC_API_CLAIM "$pass" 1
  if doc_has_all docs/spec/api/api.md \
      'created_by' '可空 varchar(255) index' '不回填' 'IAM sub'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL api created_by"
  fi
  emit_check T3656_DOC_API_CREATED_BY "$pass" 1

  if doc_has_all docs/spec/permissions.md \
      '当前登录组织' '不合并其它组织' 'repair_technician' 'ensureSiteMember' \
      'audit-site-technician-3656.sh' '无权限模板位变更'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL permissions"
  fi
  emit_check T3656_DOC_PERMS_CURRENT_ORG "$pass" 1

  if doc_has_all docs/cases/repair-service.md \
      'repair_access' 'scope=all' 'created_at DESC' '25/50' '未分配' 'PC 消息中心直达' '网点级'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL cases service"
  fi
  emit_check T3656_DOC_CASES_SERVICE "$pass" 1

  if doc_has_all docs/cases/repair.md \
      'scope=all' 'unassigned' 'created_by' 'POST /api/repair-requests/:id/claim' \
      'created_at DESC' '25/50' '当前登录组织'; then
    pass=1
  else
    pass=0; ok=0; info "DOC_CHECK_FAIL cases repair"
  fi
  emit_check T3656_DOC_CASES_REPAIR "$pass" 1

  local extract_out
  extract_out="$(bash scripts/api-endpoint-check.sh --extract 2>/dev/null || true)"
  if printf '%s\n' "$extract_out" | grep -Fx 'POST /api/repair-requests/:id/claim' >/dev/null; then
    pass=1
  else
    pass=0; ok=0; info "ROUTE_CLAIM_MISSING"
  fi
  emit_check T3656_ROUTE_CLAIM "$pass" 1

  local plan_out unknown
  plan_out="$(bash scripts/api-endpoint-check.sh --check docs/evidence/3656/plan.md 2>&1)"
  unknown="$(printf '%s\n' "$plan_out" | sed -n 's/.*UNKNOWN=\([0-9][0-9]*\).*/\1/p' | tail -n 1)"
  [ -n "$unknown" ] || unknown=999
  if [ "$unknown" != "0" ]; then ok=0; fi
  emit_check T3656_PLAN_ENDPOINT_UNKNOWN "$unknown" 0
  if [ "$ok" = "1" ]; then emit_check R8_CMD_EXIT 0 0; else emit_check R8_CMD_EXIT 1 0; fi
  finish_artifact "$OUT_DIR/R8-docs-sync.txt"
}

run_r9() {
  local fx_bad="$WORK/fx-bad.tsv" fx_clean="$WORK/fx-clean.tsv"
  local bad_out="$WORK/r9-bad.out" clean_out="$WORK/r9-clean.out"
  local rows_bad=999 rows_clean=999 db_writes=999 has_163=0 runbook=0 expect_bad=0 expect_clean_rc=0
  : > "$BODY"; MODE_FAIL=0
  printf 'site-xty\torg-xty\t3332ac1f-sim\tsite_member,repair_technician\nsite-a1\torg-a1\tuser-clean\tsite_member\n' > "$fx_bad"
  printf 'site-a1\torg-a1\tuser-clean\tsite_member\nsite-a2\torg-a2\tuser-clean2\tsite_admin\n' > "$fx_clean"
  ( TMPDIR="$WORK/tmp" bash scripts/audit-site-technician-3656.sh --fixture "$fx_bad" ) > "$bad_out" 2>&1 || true
  ( TMPDIR="$WORK/tmp" bash scripts/audit-site-technician-3656.sh --fixture "$fx_clean" ) > "$clean_out" 2>&1 || true
  ( TMPDIR="$WORK/tmp" bash scripts/audit-site-technician-3656.sh --fixture "$fx_bad" --expect-clean >/dev/null 2>&1 ); expect_bad=$?
  ( TMPDIR="$WORK/tmp" bash scripts/audit-site-technician-3656.sh --fixture "$fx_clean" --expect-clean >/dev/null 2>&1 ); expect_clean_rc=$?
  rows_bad="$(sed -n 's/^SITE_TECH_ROWS=\([0-9][0-9]*\).*/\1/p' "$bad_out" | tail -n1)"
  rows_clean="$(sed -n 's/^SITE_TECH_ROWS=\([0-9][0-9]*\).*/\1/p' "$clean_out" | tail -n1)"
  [ -n "$rows_bad" ] || rows_bad=999
  [ -n "$rows_clean" ] || rows_clean=999
  if grep -Fq 'DETAIL' "$bad_out" && grep -Fq '3332ac1f-sim' "$bad_out" && grep -Fq 'repair_technician' "$bad_out"; then has_163=1; fi
  if grep -Fq 'DB_WRITES=0' "$bad_out" && grep -Fq 'DB_WRITES=0' "$clean_out"; then db_writes=0; fi
  if [ -f docs/ops/repair-3656-163-account-fix.md ] && \
     grep -Fq '卡丹萨西铁营' docs/ops/repair-3656-163-account-fix.md && \
     grep -Fq 'repair_technician' docs/ops/repair-3656-163-account-fix.md && \
     grep -Fq '卡丹萨' docs/ops/repair-3656-163-account-fix.md && \
     grep -Fq 'site_members' docs/ops/repair-3656-163-account-fix.md; then runbook=1; fi
  emit_check SITE_TECH_ANOMALY_ROWS "$rows_bad" 1
  emit_check SITE_TECH_ANOMALY_HAS_163 "$has_163" 1
  emit_check SITE_TECH_CLEAN_ROWS "$rows_clean" 0
  emit_check SITE_TECH_DB_WRITES "$db_writes" 0
  emit_check SITE_TECH_RUNBOOK_READY "$runbook" 1
  if [ "$expect_bad" = "1" ] && [ "$expect_clean_rc" = "0" ]; then
    emit_check R9_CMD_EXIT 0 0
  else
    info "expect_clean bad_rc=$expect_bad clean_rc=$expect_clean_rc"
    emit_check R9_CMD_EXIT 1 0
  fi
  cat "$bad_out" "$clean_out" | sed 's/^/# audit: /' >> "$BODY"
  finish_artifact "$OUT_DIR/R9-site-tech-audit.txt"
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
  r7) run_r7 ;;
  r8) run_r8 ;;
  r9) run_r9 ;;
esac
