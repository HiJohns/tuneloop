#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3656.sh — evidence runner for #3656 (Rev 2)
#   维修域统一可见性（后端谓词 + 角色口径同步）、PC 角色 Tab/真实 DOM、
#   消息中心直达、移动端 /my-repairs 角色可见性、文档同步。
#
# 用法：
#   bash scripts/verify-3656.sh r1   # 后端：go build + 定向 TestRepairVisibility3656_*
#   bash scripts/verify-3656.sh r2   # PC 角色 Tab 真实 DOM（roles）
#   bash scripts/verify-3656.sh r3   # PC 消息中心真实 DOM（notif）
#   bash scripts/verify-3656.sh r4   # PC node --test（repairAccess/notificationRoute/menuPermissions）
#   bash scripts/verify-3656.sh r5   # PC ESLint + 既有 node tests + fresh build
#   bash scripts/verify-3656.sh r6   # 移动端 vitest 页面烟雾（repair-visibility-3656）
#   bash scripts/verify-3656.sh r7   # 移动端 ESLint + 回归 vitest + build:h5/weapp + wxml 探针
#   bash scripts/verify-3656.sh r8   # 5 篇文档静态断言
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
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
BODY="$WORK/body.txt"
: > "$BODY"
MODE_FAIL=0

info() { printf '# %s\n' "$*" >> "$BODY"; }

tok() { # tok <log> <TOKEN>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

emit_check() { # emit_check <TOKEN> <actual> <expected>
  local token="$1" actual="$2" expected="$3"
  verify_lib_emit "$token=$actual" >> "$BODY"
  printf '%s=%s\n' "$token" "$actual"
  if [ "$actual" != "$expected" ]; then
    echo "CHECK:$token=MISMATCH actual=$actual expected=$expected" >&2
    MODE_FAIL=1
  fi
}

want_from_log() { # want_from_log <TOKEN> <expected> <log>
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
  ( cd "$REPO" && heavy node "$REPO/scripts/verify-3656-ui.mjs" "$scope" ) > "$out" 2> "$log" || rc=$?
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
  local build_rc=0 test_rc=0
  ( cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r1-build.log" 2>&1 || build_rc=$?
  ( cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^(TestRepairVisibility3656_.*|TestListTasks2122_SiteStaffInvisible|TestListMerchantRepairServices2129|TestListMerchantRepairServices_2229_SiteAdminVisibilityAndUnmask|TestRepairService2513_.*|TestRepairService_TaskListScopes)$' -count=1 -v -timeout 15m
  ) > "$WORK/r1-test.log" 2>&1 || test_rc=$?
  strip_ansi "$WORK/r1-test.log" > "$WORK/r1-test.clean.log"
  info "backend_build_rc=$build_rc backend_test_rc=$test_rc"
  if [ "$build_rc" != "0" ]; then tail -30 "$WORK/r1-build.log" | sed 's/^/# build: /' >> "$BODY"; fi
  if [ "$test_rc" != "0" ]; then tail -60 "$WORK/r1-test.clean.log" | sed 's/^/# test: /' >> "$BODY"; fi
  if [ "$build_rc" = "0" ]; then emit_check B3656_BACKEND_BUILD_EXIT 0 0; else emit_check B3656_BACKEND_BUILD_EXIT 1 0; fi
  if [ "$test_rc" = "0" ]; then emit_check B3656_TEST_EXIT 0 0; else emit_check B3656_TEST_EXIT 1 0; fi
  for tokname in B3656_OWNER_WORK_ALL B3656_STAFF_SITE_WORK B3656_STAFF_SERVICE \
    B3656_TECH_OWN_SERVICE B3656_TECH_OWN_WORK B3656_TECH_UNCLAIMED_WORK \
    B3656_TECH_EXCLUDES_OTHER_ASSIGNED B3656_TECH_EXCLUDES_FOREIGN B3656_STAFF_EXCLUDES_FOREIGN \
    B3656_STALE_SITE_ROLE_JWT_FN_RECOGNIZED B3656_ENSURE_SITE_MEMBER_NO_DOWNGRADE \
    B3656_CUSTOMER_OWN_WORK B3656_DETAIL_TECH_OWN_ONLY B3656_ROUTE_CUSTOMER_DENIED; do
    want_from_log "$tokname" 1 "$WORK/r1-test.clean.log"
  done
  finish_artifact "$OUT_DIR/R1-backend-visibility.txt"
}

run_r2() {
  run_ui_row roles R2-role-tabs-ui.txt R2_UI_EXIT \
    UI3656_OWNER_BOTH_TABS UI3656_OWNER_DEFAULT_WARRANTY UI3656_WARRANTY_ROW_VISIBLE \
    UI3656_SERVICE_LOADS UI3656_WARRANTY_ERROR_VISIBLE UI3656_TECH_BOTH_TABS \
    UI3656_TECH_DEFAULT_SERVICE UI3656_TECH_WORK_ROW_VISIBLE UI3656_TECH_SERVICE_ROW_VISIBLE \
    UI3656_SITE_MEMBER_BOTH_TABS UI3656_STAFF_BOTH_TABS UI3656_CUSTOMER_NO_TABS \
    UI3656_DETAIL_OPENS UI3656_QUERY_ORDER_OPENS UI3656_NO_JS_ERRORS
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
  if [ "$rc" != "0" ]; then tail -50 "$log" | sed 's/^/# node: /' >> "$BODY"; fi
  for tokname in T3656_PERM_FUNCTIONAL_ROLE T3656_REPAIR_MENU_STAFF_VISIBLE \
    T3656_ACCESS_STAFF_BOTH T3656_ACCESS_TECH_BOTH T3656_ACCESS_OWNER_BOTH \
    T3656_ACCESS_CUSTOMER_NONE T3656_NOTIF_ROUTE_REPAIR T3656_NOTIF_ROUTE_MISSING_ID \
    T3656_NOTIF_ROUTE_INVITE T3656_NOTIF_ROUTE_UNKNOWN; do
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
      src/config/menuPermissions.js src/App.jsx \
      src/pages/admin/repair/MerchantRepairList.jsx src/components/NotificationCenter.jsx \
      src/utils/repairAccess.js src/utils/notificationRoute.js src/utils/businessRole.js ) > "$e_log" 2>&1 || e_rc=$?
  undef="$(grep -c 'no-undef' "$e_log" 2>/dev/null || true)"
  [ -n "$undef" ] || undef=0
  if [ "$e_rc" = "0" ]; then emit_check T3656_PC_ESLINT_EXIT 0 0; else emit_check T3656_PC_ESLINT_EXIT 1 0; fi
  emit_check T3656_PC_ESLINT_UNDEF "$undef" 0
  ( cd "$REPO/frontend-pc" && heavy node --test \
      src/config/menuPermissions.test.js src/utils/businessRole.test.js ) > "$t_log" 2>&1 || t_rc=$?
  if [ "$t_rc" = "0" ]; then emit_check T3656_PC_EXISTING_TESTS_EXIT 0 0; else emit_check T3656_PC_EXISTING_TESTS_EXIT 1 0; fi
  ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$b_log" 2>&1 || b_rc=$?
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
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/repair-visibility-3656.test.jsx --reporter=verbose
  ) > "$log" 2>&1 || rc=$?
  strip_ansi "$log" > "$clean"
  if [ "$rc" != "0" ]; then tail -60 "$clean" | sed 's/^/# vitest: /' >> "$BODY"; fi
  for tokname in M3656_STAFF_BOTH_TABS M3656_STAFF_WORK_ROW M3656_STAFF_SERVICE_ROW \
    M3656_STAFF_SERVICE_SCOPE_SITE M3656_STAFF_ERROR_VISIBLE M3656_TECH_DEFAULT_SERVICE \
    M3656_TECH_WORK_OWN_UNCLAIMED M3656_TECH_SERVICE_MINE M3656_TECH_NO_ADMIN_CALL \
    M3656_COMBINED_BOTH M3656_CUSTOMER_UNAFFECTED; do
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
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/repair-visibility-3656.test.jsx \
      scripts/page-smoke/repair-merchant-tech-3613.test.jsx --reporter=dot
  ) > "$v_log" 2>&1 || v_rc=$?
  if [ "$v_rc" = "0" ]; then emit_check M3656_REGRESSION_VITEST_EXIT 0 0; else emit_check M3656_REGRESSION_VITEST_EXIT 1 0; fi

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:h5
  ) > "$h5_log" 2>&1 || h5_rc=$?
  if [ "$h5_rc" = "0" ]; then emit_check M3656_H5_BUILD_EXIT 0 0; else emit_check M3656_H5_BUILD_EXIT 1 0; fi

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:weapp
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
  if [ "$v_rc" != "0" ]; then tail -30 "$v_log" | sed 's/^/# vitest: /' >> "$BODY"; fi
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

doc_lacks_line() { # doc_lacks_line <file> <ERE>
  local file="$1" re="$2"
  ! grep -nE "$re" "$file" >/dev/null 2>&1
}

run_r8() {
  local ok=1 pass=0
  : > "$BODY"; MODE_FAIL=0
  if doc_has_all docs/spec/ui/ui.md \
      '站点/商户/维修师双 Tab' 'scope=site' '未认领' 'REPAIR_LIST_PERMISSION' 'site_member' \
      && doc_lacks_line docs/spec/ui/ui.md '/repair/requests.*scope=mine|scope=mine.*/repair/requests'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit_check T3656_DOC_UI "$pass" 1
  if doc_has_all docs/spec/api/api.md \
      '统一可见性' 'worker_id 空' 'GET /api/merchant/repair-requests' 'description' '403/40305'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit_check T3656_DOC_API "$pass" 1
  if doc_has_all docs/spec/permissions.md \
      'JWT fn_roles 权威并集' 'ensureSiteMember' '店员' '未认领' '无权限模板位变更'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit_check T3656_DOC_PERMS "$pass" 1
  if doc_has_all docs/cases/repair-service.md \
      '店员' '维修师' 'scope=site' 'PC 消息中心直达' \
      && doc_lacks_line docs/cases/repair-service.md '网点账号返回空|仅商户层级'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit_check T3656_DOC_CASES "$pass" 1
  if doc_has_all docs/cases/repair.md '未认领' 'worker_id'; then
    pass=1
  else
    pass=0; ok=0
  fi
  emit_check T3656_DOC_REPAIR "$pass" 1
  if [ "$ok" = "1" ]; then emit_check R8_CMD_EXIT 0 0; else emit_check R8_CMD_EXIT 1 0; fi
  finish_artifact "$OUT_DIR/R8-docs-sync.txt"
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
esac
