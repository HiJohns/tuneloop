#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# #2686 定向验收：SyncOrganizations 业务角色门控（R1/R2）+ 单一真值前端（R5–R7）
# + 注释/文档口径（R3/R4）。
#
# 用法：bash scripts/verify-2686.sh <r1|r2|r3|r4|r5|r6|r7>
# 每个模式把带 provenance 头的输出写入 docs/evidence/2686/ 对应产物，
# 末行打印 RESULT: PASS|FAIL 并以 exit 0/1 反映判定。
#
# 依赖前置：
#   - 一次性 PostgreSQL（非 dev 的 jobmaster-postgres）：POSTGRES_PORT=15433
#   - TUNELOOP_TEST_DB=tuneloop_test_2686（handlers TestMain 白名单允许）
#   - frontend-pc/node_modules（R7 build/eslint）
#   构建临时目录：默认 $REPO_ROOT/tmp/gobuild（可用空间 >=5GB），否则回退
#   $HOME/.cache/tuneloop-build-2686（worktree 位于小 tmpfs 时必需）。
#   - #2681 fix 4f6093da1 必须是 HEAD 祖先（R1 红绿成立的前提）
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="f0c3574ddd577f3001aeed60d3f09afbc414d6c8"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="f0c3574ddd577f3001aeed60d3f09afbc414d6c8"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1) ART="docs/evidence/2686/R1-sync-gate.txt" ;;
  r2) ART="docs/evidence/2686/R2-sync-regression.txt" ;;
  r3) ART="docs/evidence/2686/R3-warehouse-comment.txt" ;;
  r4) ART="docs/evidence/2686/R4-docs-sync.txt" ;;
  r5) ART="docs/evidence/2686/R5-business-role-util.txt" ;;
  r6) ART="docs/evidence/2686/R6-frontend-single-truth.txt" ;;
  r7) ART="docs/evidence/2686/R7-build-lint.txt" ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5|r6|r7>" >&2
    exit 2
    ;;
esac

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "FATAL: not a git repository" >&2; exit 3; }
cd "$REPO_ROOT" || { echo "FATAL: cannot cd $REPO_ROOT" >&2; exit 3; }

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2686}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TERM="${TERM:-dumb}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
# Go 构建临时目录需要数 GB。worktree 可能位于 tmpfs（本仓 /tmp 仅 3.8G，
# 大包构建会 "disk quota exceeded"），因此默认目录按可用空间选择：
# 项目 tmp/gobuild 有 >=5GB 才用，否则回退 host-local 缓存目录。
pick_build_tmp() {
  local cand="$REPO_ROOT/tmp/gobuild" avail_kb
  mkdir -p "$cand" 2>/dev/null || true
  avail_kb="$(df -Pk "$cand" 2>/dev/null | awk 'NR==2{print $4}')"
  if [ -n "${avail_kb:-}" ] && [ "${avail_kb:-0}" -ge 5242880 ]; then
    printf '%s' "$cand"
  else
    printf '%s' "$HOME/.cache/tuneloop-build-2686"
  fi
}
export TMPDIR="${TMPDIR:-$(pick_build_tmp)}"
mkdir -p "$TMPDIR" "$GOCACHE" "$(dirname "$ART")" 2>/dev/null || true

# 重命令（go test / vite build）走 host 锁，只在命令期间持锁（AGENTS.md #2651）。
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host -- "$@"
  else
    "$@"
  fi
}

# --- provenance -------------------------------------------------------------
# 本单 fix 提交（参数化：按提交信息 grep，禁止硬编码 hash）。
FIX_COMMIT="${FIX_COMMIT:-$FIX_FIRST_PIN}"
PROV_REF="${PROV_REF:-${FIX_COMMIT:-HEAD}}"
PROV_COMMIT="$(git rev-parse "${PROV_REF}")" || { echo "FATAL: bad PROV_REF=$PROV_REF" >&2; exit 3; }
git merge-base --is-ancestor "$PROV_COMMIT" HEAD || { echo "FATAL: provenance commit $PROV_COMMIT not an ancestor of HEAD" >&2; exit 3; }
BUILD="1.0.$(git rev-parse --short "$PROV_COMMIT")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no)" ] && DIRTY=true
PROVENANCE="# build=$BUILD # commit=$PROV_COMMIT # dirty=$DIRTY"
PLAN_SHA="$(sha256sum docs/evidence/2686/plan.md 2>/dev/null | awk '{print $1}')"

# 前置：一次性 PG 必须可达（不可达 → 输入缺口，不是验收失败）。
psql_bin="${PSQL_BIN:-$(command -v psql || echo /home/coder/opt/pg/bin/psql)}"
pg_isready_bin="${PGISREADY_BIN:-$(command -v pg_isready || echo /home/coder/opt/pg/bin/pg_isready)}"
requires_pg() {
  if [ "$MODE" != "r1" ] && [ "$MODE" != "r2" ]; then return 0; fi
  if ! PGPASSWORD="$POSTGRES_PASSWORD" "$pg_isready_bin" -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" >/dev/null 2>&1; then
    echo "FATAL: PostgreSQL not reachable at $POSTGRES_HOST:$POSTGRES_PORT" >&2
    exit 2
  fi
}
requires_pg

# --- helpers ----------------------------------------------------------------
require_file() { [ -f "$1" ] || { echo "FATAL: missing file $1" >&2; exit 3; }; }
go_handlers_test() { heavy bash -c "cd '$REPO_ROOT/backend' && go test ./handlers -count=1 $1"; }
token_ok() { grep -qE "^$1=$2\$" "$ART" 2>/dev/null; }

# report_result 接受 NAME（期望 1）或 NAME=VALUE（期望指定值）。
report_result() {
  local required=("$@") missing=() t name want
  for t in "${required[@]}"; do
    case "$t" in
      *=*) name="${t%%=*}"; want="${t#*=}" ;;
      *)   name="$t"; want=1 ;;
    esac
    token_ok "$name" "$want" || missing+=("${name}=${want}")
  done
  if [ "${#missing[@]}" -eq 0 ]; then
    printf 'RESULT: PASS\n' | tee -a "$ART"
    return 0
  fi
  printf 'RESULT: FAIL missing=%s\n' "${missing[*]}" | tee -a "$ART"
  return 1
}

# --- R1：SyncOrganizations 业务角色门控 + 红绿 --------------------------------
run_r1() {
  require_file backend/handlers/iam_proxy.go
  require_file backend/handlers/iam_proxy_sync_role_2686_test.go

  # 红样本来源：本单 fix 提交的父提交（修复前实现）。
  local red_ref red_log green_log red_rc green_rc backup
  red_ref="$(git rev-parse "${FIX_COMMIT:-HEAD}^")"
  red_log="$(mktemp)"; green_log="$(mktemp)"; backup="$(mktemp)"
  cp backend/handlers/iam_proxy.go "$backup"
  restore_handler() { cp "$backup" backend/handlers/iam_proxy.go 2>/dev/null || git checkout -- backend/handlers/iam_proxy.go 2>/dev/null || true; }
  trap restore_handler EXIT

  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# red_ref=$red_ref (pre-fix) commit=$PROV_COMMIT (post-fix)"
  echo "# test_db=$TUNELOOP_TEST_DB pg=$POSTGRES_HOST:$POSTGRES_PORT"
  echo "# tmpdir=$TMPDIR gocache=$GOCACHE"

  # 依赖前置：#2681 的 fix 必须在树内，否则红绿不成立（D6）。
  if git merge-base --is-ancestor 4f6093da1 HEAD 2>/dev/null; then
    echo "DEP_2681_ANCESTOR=1"
  else
    echo "DEP_2681_ANCESTOR=0"
  fi

  # 静态：handler 内不得再有 tid/oid 结构门控，必须走 GetBusinessRole。
  if grep -qE 'tid [!=]= oid' backend/handlers/iam_proxy.go; then
    echo "NO_TID_OID_GATE=0"
  else
    echo "NO_TID_OID_GATE=1"
  fi
  if grep -qF 'middleware.GetBusinessRole(ctx) != middleware.BusinessRoleMerchantAdmin' backend/handlers/iam_proxy.go; then
    echo "BUSINESS_ROLE_GATE=1"
  else
    echo "BUSINESS_ROLE_GATE=0"
  fi

  echo "--- RED (pre-fix handler ${red_ref:0:9}): STAFF+tid==oid must be allowed (defect) ---"
  git show "$red_ref:backend/handlers/iam_proxy.go" > backend/handlers/iam_proxy.go
  go_handlers_test "-run 'TestSyncOrganizations_BusinessRoleGate_2686' -v" > "$red_log" 2>&1
  red_rc=$?
  restore_handler
  trap - EXIT
  grep -E 'STAFF_HTTP=|OWNER_HTTP=|ROOT_ADMIN_HTTP=|SITE_ADMIN_HTTP=|NO_ROLE_HTTP=|^(    )?--- (PASS|FAIL)|^FAIL|^ok' "$red_log" | head -40
  echo "RED_GO_TEST_EXIT=$red_rc"
  grep -q 'STAFF_HTTP=200' "$red_log" && echo "RED_STAFF_200=1" || echo "RED_STAFF_200=0"
  grep -qE '^--- FAIL: TestSyncOrganizations_BusinessRoleGate_2686' "$red_log" && echo "RED_TEST_FAILED=1" || echo "RED_TEST_FAILED=0"

  # 恢复后必须干净（trap 已一次性关闭，此处显式校验）。
  if [ -z "$(git status --porcelain --untracked-files=no -- backend/handlers/iam_proxy.go)" ]; then
    echo "TREE_CLEAN_AFTER_RED=1"
  else
    echo "TREE_CLEAN_AFTER_RED=0"
  fi

  echo "--- GREEN (post-fix handler ${PROV_COMMIT:0:9}) ---"
  go_handlers_test "-run 'TestSyncOrganizations_BusinessRoleGate_2686' -v" > "$green_log" 2>&1
  green_rc=$?
  grep -E 'STAFF_HTTP=|STAFF_CODE=|STAFF_SITES=|OWNER_HTTP=|OWNER_CODE=|OWNER_SYNCED=|OWNER_SITE_ROW=|OWNER_SITE_TENANT_MATCH=|ROOT_ADMIN_HTTP=|ROOT_ADMIN_CODE=|SITE_ADMIN_HTTP=|SITE_ADMIN_CODE=|NO_ROLE_HTTP=|NO_ROLE_CODE=|^(    )?--- (PASS|FAIL)|^FAIL|^ok' "$green_log" | head -40
  echo "GO_TEST_EXIT=$green_rc"

  grep -q 'STAFF_HTTP=403 STAFF_CODE=40300' "$green_log" && echo "SYNC_STAFF_403=1" || echo "SYNC_STAFF_403=0"
  grep -q 'STAFF_SITES=0' "$green_log" && echo "SYNC_STAFF_NO_SITE_WRITE=1" || echo "SYNC_STAFF_NO_SITE_WRITE=0"
  grep -q 'OWNER_HTTP=200 OWNER_CODE=20000' "$green_log" && echo "SYNC_OWNER_200=1" || echo "SYNC_OWNER_200=0"
  grep -q 'OWNER_SYNCED=1' "$green_log" && echo "SYNC_OWNER_WROTE_SITE=1" || echo "SYNC_OWNER_WROTE_SITE=0"
  grep -q 'OWNER_SITE_ROW=1 OWNER_SITE_TENANT_MATCH=1' "$green_log" && echo "SYNC_OWNER_SITE_TENANT=1" || echo "SYNC_OWNER_SITE_TENANT=0"
  grep -q 'ROOT_ADMIN_HTTP=200 ROOT_ADMIN_CODE=20000' "$green_log" && echo "SYNC_ROOT_ADMIN_200=1" || echo "SYNC_ROOT_ADMIN_200=0"
  grep -q 'SITE_ADMIN_HTTP=403 SITE_ADMIN_CODE=40300' "$green_log" && echo "SYNC_SITE_ADMIN_403=1" || echo "SYNC_SITE_ADMIN_403=0"
  grep -q 'NO_ROLE_HTTP=403 NO_ROLE_CODE=40300' "$green_log" && echo "SYNC_NO_ROLE_403=1" || echo "SYNC_NO_ROLE_403=0"

  rm -f "$red_log" "$green_log" "$backup"
}

# --- R2：既有 sync 用例不回归（fixture 补 role=OWNER） ----------------------
run_r2() {
  local log rc pass_cases fail_cases
  log="$(mktemp)"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# test_db=$TUNELOOP_TEST_DB pg=$POSTGRES_HOST:$POSTGRES_PORT"
  go_handlers_test "-run 'TestSyncOrganizations_SiteTenantID|TestSyncOrganizations_SiteNameConflict_2671' -v" > "$log" 2>&1
  rc=$?
  # 既有 3 个 sync fixture：SiteTenantID 的两个子用例 + SiteNameConflict_2671。
  # go test -v 的 PASS 行带耗时后缀（`--- PASS: name (0.03s)`），故不用行尾锚点。
  pass_cases=$(grep -cE '^ *--- PASS: (TestSyncOrganizations_SiteTenantID/(create_site_with_correct_tenant_id|update_existing_site_with_wrong_tenant_id)|TestSyncOrganizations_SiteNameConflict_2671) \(' "$log")
  fail_cases=$(grep -cE '^(\s+)?--- FAIL: ' "$log")
  grep -E 'CASES_=|DUP_DETAIL_CONFLICTS=|HTTP=|CODE=|^( +)?--- (PASS|FAIL)|^FAIL|^ok' "$log" | head -30
  echo "EXISTING_SYNC_CASES=$pass_cases"
  echo "EXISTING_SYNC_FAIL=$fail_cases"
  echo "GO_TEST_EXIT=$rc"
  if [ "$rc" = "0" ] && [ "$fail_cases" = "0" ] && [ "$pass_cases" = "3" ]; then
    echo "EXISTING_SYNC_OK=1"
  else
    echo "EXISTING_SYNC_OK=0"
  fi
  rm -f "$log"
}

# --- R3：warehouse 注释口径（无行为变更） -----------------------------------
run_r3() {
  require_file backend/handlers/warehouse.go
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "--- comment block (orders list scope) ---"
  sed -n '84,96p' backend/handlers/warehouse.go
  if grep -qE 'tid [!=]= oid' backend/handlers/warehouse.go; then
    echo "WAREHOUSE_COMMENT_NO_TID_OID=0"
  else
    echo "WAREHOUSE_COMMENT_NO_TID_OID=1"
  fi
  # 行为冻结（D4）：查询分支仍按 org 差异，不含角色判定新增。
  if grep -qF 'business_role' backend/handlers/warehouse.go; then
    echo "WAREHOUSE_COMMENT_BUSINESS_ROLE=1"
  else
    echo "WAREHOUSE_COMMENT_BUSINESS_ROLE=0"
  fi
}

# --- R4：两份核心文档口径同步 ------------------------------------------------
run_r4() {
  require_file docs/spec/api/api.md
  require_file docs/spec/ui/ui.md
  local api_sec ui_sec
  api_sec="$(awk '/^#### 2\.6\.3 /{f=1} f&&/^#### /&&!/^#### 2\.6\.3 /{exit} f' docs/spec/api/api.md)"
  ui_sec="$(awk '/^#### 3\.28\.1 /{f=1} f&&/^#### /&&!/^#### 3\.28\.1 /{exit} f' docs/spec/ui/ui.md)"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "--- api.md §2.6.3 permission line ---"
  printf '%s\n' "$api_sec" | grep -E '^\*\*权限\*\*' || true
  echo "--- ui.md §3.28.1 entry rule ---"
  printf '%s\n' "$ui_sec" | sed -n '1,6p'
  if printf '%s\n%s\n' "$api_sec" "$ui_sec" | grep -qE 'tid [=!]= oid|tid===oid'; then
    echo "DOCS_NO_TID_OID=0"
  else
    echo "DOCS_NO_TID_OID=1"
  fi
  if printf '%s\n' "$api_sec" | grep -q 'business_role = merchant_admin' && \
     printf '%s\n' "$api_sec" | grep -q 'organization:create'; then
    echo "APIDOC_MERCHANT_ADMIN_GATE=1"
  else
    echo "APIDOC_MERCHANT_ADMIN_GATE=0"
  fi
  if printf '%s\n' "$ui_sec" | grep -q "user_business_role === 'merchant_admin'" && \
     printf '%s\n' "$ui_sec" | grep -q '/api/users/me'; then
    echo "UIDOC_SINGLE_TRUTH=1"
  else
    echo "UIDOC_SINGLE_TRUTH=0"
  fi
}

# --- R5：businessRole 纯函数（node --test） ---------------------------------
run_r5() {
  require_file frontend-pc/src/utils/businessRole.js
  require_file frontend-pc/src/utils/businessRole.test.js
  local log rc cases fails
  log="$(mktemp)"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  ( cd frontend-pc && node --test src/utils/businessRole.test.js ) > "$log" 2>&1
  rc=$?
  grep -E '^(ok|not ok) [0-9]+ -|^# (tests|pass|fail|skipped)' "$log" | head -30
  cases=$(sed -n 's/^# tests \([0-9][0-9]*\)$/\1/p' "$log" | tail -1)
  fails=$(sed -n 's/^# fail \([0-9][0-9]*\)$/\1/p' "$log" | tail -1)
  echo "NODE_TEST_EXIT=$rc"
  echo "UTIL_CASES=${cases:-0}"
  echo "UTIL_FAIL=${fails:-missing}"
  if [ "$rc" = "0" ] && [ "${cases:-0}" -ge 6 ] && [ "${fails:-1}" = "0" ]; then
    echo "UTIL_OK=1"
  else
    echo "UTIL_OK=0"
  fi
  rm -f "$log"
}

# --- R6：前端三文件消费单一真值（源码结构断言，D9 静态豁免） ------------------
run_r6() {
  local app staff site
  app=frontend-pc/src/App.jsx
  staff=frontend-pc/src/pages/StaffManagement.jsx
  site=frontend-pc/src/pages/SiteManagement.jsx
  require_file "$app"; require_file "$staff"; require_file "$site"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# files: $app | $staff | $site"
  echo "--- residual local inference (must be empty) ---"
  grep -nE 'tid [=!]==? oid|info\.tid [=!]==? info\.oid' "$app" "$staff" "$site" || echo "(none)"
  if grep -qE 'tid [=!]==? oid|info\.tid [=!]==? info\.oid' "$app" "$staff" "$site"; then
    echo "FRONTEND_NO_TID_OID=0"
  else
    echo "FRONTEND_NO_TID_OID=1"
  fi
  echo "--- authoritative bootstrap wiring ---"
  grep -n "api.get('/users/me')" "$app" | head -3
  grep -n 'data.business_role' "$app" | head -3
  grep -n 'writeCachedBusinessRole(rawRole)' "$app" | head -3
  if grep -qF "api.get('/users/me')" "$app" && \
     grep -qF 'data.business_role' "$app" && \
     grep -qF 'writeCachedBusinessRole(rawRole)' "$app"; then
    echo "APP_READS_API_ROLE=1"
  else
    echo "APP_READS_API_ROLE=0"
  fi
  if grep -qF 'isMerchantAdminRole(readCachedBusinessRole())' "$staff"; then
    echo "STAFF_USES_CACHED_ROLE=1"
  else
    echo "STAFF_USES_CACHED_ROLE=0"
  fi
  if grep -qF 'isMerchantAdminRole(readCachedBusinessRole())' "$site"; then
    echo "SITE_USES_CACHED_ROLE=1"
  else
    echo "SITE_USES_CACHED_ROLE=0"
  fi
  grep -n 'businessRoleLabel(userInfo.businessRole)' "$app" | head -3
  if grep -qF 'businessRoleLabel(userInfo.businessRole)' "$app"; then
    echo "BADGE_USES_UTIL=1"
  else
    echo "BADGE_USES_UTIL=0"
  fi
  # 初始值必须来自缓存（最小权限），不得保留本地推导分支。
  if grep -qF 'const businessRole = readCachedBusinessRole()' "$app"; then
    echo "APP_INIT_FROM_CACHE=1"
  else
    echo "APP_INIT_FROM_CACHE=0"
  fi
}

# --- R7：构建 + lint --------------------------------------------------------
run_r7() {
  local build_log eslint_out build_rc eslint_rc errors undef
  build_log="$(mktemp)"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "--- npm run build (frontend-pc) ---"
  heavy bash -c "cd '$REPO_ROOT/frontend-pc' && npm run build" > "$build_log" 2>&1
  build_rc=$?
  tail -12 "$build_log"
  echo "BUILD_EXIT=$build_rc"

  echo "--- npx eslint (changed files) ---"
  # 注：仓库 eslint.config.mjs 显式 ignores `**/*.test.js`（既有约定，与
  # personnelQuery.test.js 同口径），测试文件由 R5 的 node --test 覆盖。
  eslint_out="$( cd frontend-pc && npx eslint src/App.jsx src/pages/StaffManagement.jsx src/pages/SiteManagement.jsx src/utils/businessRole.js 2>&1 )"
  eslint_rc=$?
  printf '%s\n' "$eslint_out" | tail -20
  echo "ESLINT_EXIT=$eslint_rc"
  errors="$(printf '%s\n' "$eslint_out" | grep -oE '[0-9]+ error' | head -1 | grep -oE '[0-9]+')"
  errors="${errors:-0}"
  undef="$(printf '%s\n' "$eslint_out" | grep -c 'no-undef' || true)"
  undef="${undef:-0}"
  echo "ESLINT_ERRORS=$errors"
  echo "NO_UNDEF=$undef"
  rm -f "$build_log"
}

MODE_RC=0
case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
  r7) run_r7 ;;
esac > "$ART" 2>&1

case "$MODE" in
  r1) report_result DEP_2681_ANCESTOR NO_TID_OID_GATE BUSINESS_ROLE_GATE RED_STAFF_200 RED_TEST_FAILED TREE_CLEAN_AFTER_RED SYNC_STAFF_403 SYNC_STAFF_NO_SITE_WRITE SYNC_OWNER_200 SYNC_OWNER_WROTE_SITE SYNC_OWNER_SITE_TENANT SYNC_ROOT_ADMIN_200 SYNC_SITE_ADMIN_403 SYNC_NO_ROLE_403 GO_TEST_EXIT=0 || MODE_RC=1 ;;
  r2) report_result EXISTING_SYNC_CASES=3 EXISTING_SYNC_FAIL=0 EXISTING_SYNC_OK=1 GO_TEST_EXIT=0 || MODE_RC=1 ;;
  r3) report_result WAREHOUSE_COMMENT_NO_TID_OID WAREHOUSE_COMMENT_BUSINESS_ROLE || MODE_RC=1 ;;
  r4) report_result DOCS_NO_TID_OID APIDOC_MERCHANT_ADMIN_GATE UIDOC_SINGLE_TRUTH || MODE_RC=1 ;;
  r5) report_result NODE_TEST_EXIT=0 UTIL_CASES=6 UTIL_FAIL=0 UTIL_OK=1 || MODE_RC=1 ;;
  r6) report_result FRONTEND_NO_TID_OID APP_READS_API_ROLE STAFF_USES_CACHED_ROLE SITE_USES_CACHED_ROLE BADGE_USES_UTIL APP_INIT_FROM_CACHE || MODE_RC=1 ;;
  r7) report_result BUILD_EXIT=0 ESLINT_EXIT=0 ESLINT_ERRORS=0 NO_UNDEF=0 || MODE_RC=1 ;;
esac

echo "ARTIFACT: $ART"
exit "$MODE_RC"
