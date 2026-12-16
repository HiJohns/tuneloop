#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2703.sh — 证据生成器（#2703 users.roles 镜像空 → 详情单角色 / 编辑页只显示一个）
#
# 口径（Accepted Plan）：
#   R1 已知角色码收敛（顾客哨兵 / 历史域角色不入镜像）        → services.FilterKnownRoleCodes
#   R2 回填计划 + SQL 幂等/可回滚                            → PlanUserRolesBackfill / Render…SQL
#   R3 详情读路径返回成员关系多角色（镜像空也可得全集）        → GET /admin/staff/:id
#   R4 改角色时镜像基线含既有集合                            → PUT /users/:id
#   R5 编辑页展示全部角色（标签单一 owner + 构建 + 文档）      → staffForm.describeRoleSet
#   R6 编译 / vet / 编译冒烟 / 既有镜像回归
#
# 产物首行 provenance `# build=1.0.<fix> # commit=<sha> # dirty=<bool>`，末行 `# RESULT=PASS|FAIL`。
# 重命令经 heavy-run.sh 取 host 锁（AGENTS #2651）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="6b71d0746334b1486505ab546aa3d4b5bf170a4c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="2dba20e1ea7c8a54a66d6625927232619129ee9b"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    echo "usage: $0 <r1..r6>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2703
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
STAFF_FORM="frontend-pc/src/utils/staffForm.js"
STAFF_FORM_TEST="frontend-pc/src/utils/staffForm.test.js"
STAFF_EDIT="frontend-pc/src/pages/StaffEdit.jsx"
UI_DOC="docs/spec/ui/ui.md"

# 测试库：一次性 PostgreSQL（#2341 口径，不使用 jobmaster-postgres）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

require_tokens() { # log tokens...
  local log="$1"; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$log" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then
    echo "ASSERT_FAIL: missing tokens:$missing" >&2
    return 1
  fi
}

NAME=""
RC=0
LOG="$WORK/$MODE.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-role-codes.txt"
    ( cd "$REPO/backend" && heavy go test ./services -run 'TestRoleCodeFilter2703' -count=1 -v -timeout 5m ) \
      > "$WORK/r1.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# services.FilterKnownRoleCodes / KnownRoleCode（6 组输入）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^CASE[0-9]_(LEN|ORDER)=|^FILTER_FAIL=' "$WORK/r1.gotest.log"
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r1.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R1_OK"; else echo "R1_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R1_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'CASE1_LEN=2' 'CASE2_LEN=1' 'CASE3_LEN=0' \
      'CASE4_LEN=0' 'CASE5_ORDER=1' 'CASE6_LEN=0' 'FILTER_FAIL=0' || RC=1
    ;;
  r2)
    NAME="R2-backfill.txt"
    ( cd "$REPO/backend" && heavy go test ./services -run 'TestUserRolesBackfill2703' -count=1 -v -timeout 10m ) \
      > "$WORK/r2.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# PlanUserRolesBackfill / RenderUserRolesBackfillSQL（4 seed：U1 网点多角色 / U2 直属+师傅 / U3 纯顾客 / U4 已一致）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^(PLAN_|U1_|U2_|SQL_|APPLY_|IDEMPOTENT=|ROLLBACK_|U4_|NEG_)' "$WORK/r2.gotest.log"
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r2.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R2_OK"; else echo "R2_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R2_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'PLAN_ROWS=4' 'PLAN_NEEDS_UPDATE=2' 'PLAN_SKIP_NO_STAFF=1' \
      'PLAN_NOOP=1' 'U1_DESIRED=site_member,repair_technician' 'U2_DESIRED=merchant_staff,repair_technician' \
      'U1_PRIMARY=repair_technician' 'U2_PRIMARY=repair_technician' 'SQL_HAS_DISTINCT_WHERE=1' \
      'SQL_UP_SORTED=1' 'APPLY_FIRST_ROWS=2' 'APPLY_SECOND_ROWS=0' 'IDEMPOTENT=1' 'ROLLBACK_ROWS=2' \
      'ROLLBACK_IDEMPOTENT=1' 'U4_UNTOUCHED=1' 'NEG_EMPTY_DESIRED_WRITTEN=0' || RC=1
    ;;
  r3)
    NAME="R3-detail-roles.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestStaffDetailRoles2703' -count=1 -v -timeout 10m ) \
      > "$WORK/r3.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# GET /admin/staff/:id（users.roles=[] + site_members.roles=[site_member,repair_technician]）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^(DETAIL_|MIRROR_WINS_|READ_NO_WRITEBACK=|NEG_CUSTOMER_)' "$WORK/r3.gotest.log"
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r3.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R3_OK"; else echo "R3_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R3_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'DETAIL_HTTP=200' 'DETAIL_ROLES_COUNT=2' 'DETAIL_HAS_SITE_MEMBER=1' \
      'DETAIL_HAS_REPAIR=1' 'DETAIL_PRIMARY=repair_technician' 'MIRROR_WINS_COUNT=1' 'MIRROR_WINS_VALUE=site_admin' \
      'READ_NO_WRITEBACK=1' 'NEG_CUSTOMER_ROLES_COUNT=0' || RC=1
    ;;
  r4)
    NAME="R4-mirror-baseline.txt"
    ( cd "$REPO/backend" && heavy go test ./handlers -run 'TestStaffUpdateMirrorBaseline2703' -count=1 -v -timeout 10m ) \
      > "$WORK/r4.gotest.log" 2>&1
    TEST_RC=$?
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# PUT /users/:id（users.roles=[] / users.role=repair_technician / 两个网点 membership / 请求 role=site_admin）"
      printf 'GO_TEST_EXIT=%s\n' "$TEST_RC"
      grep -E '^(UPDATE_HTTP=|USERS_MIRROR_|SITE_A_ROLES=|SITE_B_ROLES=|OLD_SINGLE_MIRROR=)' "$WORK/r4.gotest.log"
      grep -E '^--- (PASS|FAIL): Test' "$WORK/r4.gotest.log"
      if [ "$TEST_RC" = "0" ]; then echo "R4_OK"; else echo "R4_FAIL"; fi
    } > "$LOG" 2>&1
    grep -q '^R4_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'GO_TEST_EXIT=0' 'UPDATE_HTTP=200' \
      'USERS_MIRROR_ROLES=repair_technician,site_member,site_admin' 'USERS_MIRROR_PRIMARY=site_admin' \
      'USERS_MIRROR_COUNT=3' 'SITE_A_ROLES=site_admin,repair_technician' 'SITE_B_ROLES=site_admin' \
      'OLD_SINGLE_MIRROR=0' || RC=1
    ;;
  r5)
    NAME="R5-frontend-roles.txt"
    ( cd "$REPO/frontend-pc" && node --test --test-reporter=tap "$REPO/$STAFF_FORM_TEST" ) > "$WORK/r5.unit.log" 2>&1
    UNIT_RC=$?
    PASS_CNT="$(sed -n 's/^# pass \([0-9]\+\)$/\1/p' "$WORK/r5.unit.log" | head -1)"
    FAIL_CNT="$(sed -n 's/^# fail \([0-9]\+\)$/\1/p' "$WORK/r5.unit.log" | head -1)"
    ( cd "$REPO/frontend-pc" && npx eslint src/utils/staffForm.js src/pages/StaffEdit.jsx ) > "$WORK/r5.lint.log" 2>&1
    LINT_RC=$?
    LINT_ERRORS="$(grep -c ' error ' "$WORK/r5.lint.log" || true)"
    ( cd "$REPO/frontend-pc" && heavy npm run build ) > "$WORK/r5.build.log" 2>&1
    BUILD_RC=$?
    EDIT_USES_DESCRIBE=0; grep -Fq 'describeRoleSet(' "$REPO/$STAFF_EDIT" && EDIT_USES_DESCRIBE=1
    EDIT_INLINE_ROLEMAP="$(grep -c 'roleMap' "$REPO/$STAFF_EDIT" || true)"
    UI_DOC_LINE=0; grep -Fq '全部角色集合' "$REPO/$UI_DOC" && UI_DOC_LINE=1
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "# staffForm.describeRoleSet（纯函数）+ StaffEdit 接线 + ESLint + PC 生产构建 + ui.md 口径"
      printf 'NODE_TEST_EXIT=%s\n' "$UNIT_RC"
      printf 'NODE_TEST_PASS=%s\n' "${PASS_CNT:-0}"
      printf 'NODE_TEST_FAIL=%s\n' "${FAIL_CNT:-1}"
      grep -E '^(# )?DESCRIBE_ROLE_' "$WORK/r5.unit.log" | sed 's/^# //'
      printf 'EDIT_USES_DESCRIBE=%s\n' "$EDIT_USES_DESCRIBE"
      printf 'EDIT_INLINE_ROLEMAP=%s\n' "$EDIT_INLINE_ROLEMAP"
      printf 'LINT_EXIT=%s\n' "$LINT_RC"
      printf 'LINT_ERRORS=%s\n' "$LINT_ERRORS"
      printf 'PC_BUILD=%s\n' "$BUILD_RC"
      printf 'UI_DOC_LINE=%s\n' "$UI_DOC_LINE"
      if [ "$UNIT_RC" = "0" ] && [ "${FAIL_CNT:-1}" = "0" ] && [ "$LINT_RC" = "0" ] && \
         [ "$LINT_ERRORS" = "0" ] && [ "$BUILD_RC" = "0" ] && [ "$EDIT_USES_DESCRIBE" = "1" ] && \
         [ "$EDIT_INLINE_ROLEMAP" = "0" ] && [ "$UI_DOC_LINE" = "1" ]; then
        echo "R5_OK"
      else
        echo "R5_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R5_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'NODE_TEST_EXIT=0' 'NODE_TEST_FAIL=0' 'DESCRIBE_ROLE_MULTI=成员 · 维修师傅' \
      'DESCRIBE_ROLE_EMPTY=—' 'DESCRIBE_ROLE_LEGACY=成员' 'EDIT_USES_DESCRIBE=1' 'EDIT_INLINE_ROLEMAP=0' \
      'LINT_EXIT=0' 'LINT_ERRORS=0' 'PC_BUILD=0' 'UI_DOC_LINE=1' || RC=1
    ;;
  r6)
    NAME="R6-build.txt"
    {
      printf '%s\n' "$PROV"
      printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
      echo "BUILD_CMD=cd backend && go build ./..."
      ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/gobuild.out" 2>&1
      BUILD=$?
      tail -3 "$WORK/gobuild.out"
      printf 'BUILD_EXIT=%s\n' "$BUILD"
      echo "VET_CMD=cd backend && go vet ./services ./handlers"
      ( cd "$REPO/backend" && heavy go vet ./services ./handlers ) > "$WORK/govet.out" 2>&1
      VET=$?
      grep -v 'sqlite3-binding\|zTail\|discarded-qualifiers\|^ *|' "$WORK/govet.out" | tail -3
      printf 'VET_EXIT=%s\n' "$VET"
      echo "COMPILE_SMOKE_CMD=cd backend && go test ./... -run '^\$' -count=1"
      ( cd "$REPO/backend" && heavy go test ./... -run '^$' -count=1 ) > "$WORK/gosmoke.out" 2>&1
      SMOKE=$?
      tail -4 "$WORK/gosmoke.out"
      printf 'COMPILE_SMOKE_EXIT=%s\n' "$SMOKE"
      echo "REGRESSION_CMD=cd backend && go test ./handlers -run 'Role|Staff|Personnel' -count=1"
      ( cd "$REPO/backend" && heavy go test ./handlers -run 'Role|Staff|Personnel' -count=1 -timeout 20m ) \
        > "$WORK/regress.out" 2>&1
      REGRESS=$?
      tail -3 "$WORK/regress.out"
      printf 'REGRESSION_EXIT=%s\n' "$REGRESS"
      if [ "$BUILD" = "0" ] && [ "$VET" = "0" ] && [ "$SMOKE" = "0" ] && [ "$REGRESS" = "0" ]; then
        echo "R6_OK"
      else
        echo "R6_FAIL"
      fi
    } > "$LOG" 2>&1
    grep -q '^R6_OK$' "$LOG" || RC=1
    require_tokens "$LOG" 'BUILD_EXIT=0' 'VET_EXIT=0' 'COMPILE_SMOKE_EXIT=0' 'REGRESSION_EXIT=0' || RC=1
    ;;
esac

if [ "$RC" = "0" ]; then
  echo "# RESULT=PASS" >> "$LOG"
else
  echo "# RESULT=FAIL" >> "$LOG"
fi

ART="$OUT_DIR/$NAME"
cp "$LOG" "$ART"
echo "ARTIFACT=$ART"
if [ "$RC" != "0" ]; then
  echo "RESULT: FAIL ($MODE)" >&2
  exit 1
fi
echo "RESULT: PASS ($MODE)"
