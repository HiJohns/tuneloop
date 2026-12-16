#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# #2687 定向验收：merchant_admin 白名单（R1/R2）+ 绑定写入归一（R3）+ 构建/测试（R4）
# + 关系角色存量盘点一致性（R5）。
#
# 用法：bash scripts/verify-2687.sh <r1|r2|r3|r4|r5>
# 每个模式把带 provenance 头的输出写入 docs/evidence/2687/ 对应产物，
# 末行打印 RESULT: PASS|FAIL 并以 exit 0/1 反映判定。
#
# 依赖前置：
#   - 一次性 PostgreSQL（非 dev 的 jobmaster-postgres）：POSTGRES_PORT=15433
#   - TUNELOOP_TEST_DB=tuneloop_test_2687（handlers TestMain 白名单允许）
#   - R5 只读已归档 fixture（scripts/fixtures/iam-relation-roles-2687.psv），
#     不访问预生产（无写操作、无网络依赖）
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="7f447cbc831d0b467701650deb831793ad8881cb"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="7f447cbc831d0b467701650deb831793ad8881cb"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
# #3265：产物目录可覆盖（默认仍是已关闭 Issue 的归档目录）。复跑不得覆盖归档快照：
#   ARTIFACT_DIR=tmp/verify-2687 bash scripts/verify-2687.sh r3
ART_ROOT="${ARTIFACT_DIR:-docs/evidence/2687}"
case "$MODE" in
  r1) ART="$ART_ROOT/R1-merchant-root-negative.txt" ;;
  r2) ART="$ART_ROOT/R2-merchant-admin-regression.txt" ;;
  r3) ART="$ART_ROOT/R3-bind-role-normalization.txt" ;;
  r4) ART="$ART_ROOT/R4-build-test.txt" ;;
  r5) ART="$ART_ROOT/R5-relation-role-inventory.txt" ;;
  *)
    echo "usage: $0 <r1|r2|r3|r4|r5>" >&2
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2687}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TERM="${TERM:-dumb}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
# Go 构建临时目录需要数 GB。worktree 可能位于 tmpfs（本仓 /tmp 仅 3.8G），
# 可用空间不足时回退 host-local 缓存目录（口径同 verify-2686.sh）。
pick_build_tmp() {
  local cand="$REPO_ROOT/tmp/gobuild" avail_kb
  mkdir -p "$cand" 2>/dev/null || true
  avail_kb="$(df -Pk "$cand" 2>/dev/null | awk 'NR==2{print $4}')"
  if [ -n "${avail_kb:-}" ] && [ "${avail_kb:-0}" -ge 5242880 ]; then
    printf '%s' "$cand"
  else
    printf '%s' "$HOME/.cache/tuneloop-build-2687"
  fi
}
export TMPDIR="${TMPDIR:-$(pick_build_tmp)}"
mkdir -p "$TMPDIR" "$GOCACHE" "$(dirname "$ART")" 2>/dev/null || true

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host -- "$@"
  else
    "$@"
  fi
}

# --- provenance -------------------------------------------------------------
FIX_COMMIT="${FIX_COMMIT:-$FIX_FIRST_PIN}"
PROV_REF="${PROV_REF:-${FIX_COMMIT:-HEAD}}"
PROV_COMMIT="$(git rev-parse "${PROV_REF}")" || { echo "FATAL: bad PROV_REF=$PROV_REF" >&2; exit 3; }
git merge-base --is-ancestor "$PROV_COMMIT" HEAD || { echo "FATAL: provenance commit $PROV_COMMIT not ancestor of HEAD" >&2; exit 3; }
BUILD="1.0.$(git rev-parse --short "$PROV_COMMIT")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no)" ] && DIRTY=true
PROVENANCE="# build=$BUILD # commit=$PROV_COMMIT # dirty=$DIRTY"
PLAN_SHA="$(sha256sum docs/evidence/2687/plan.md 2>/dev/null | awk '{print $1}')"
# 已归档的关系角色盘点 fixture（只读；不在脚本内重新查库）。
FIXTURE="scripts/fixtures/iam-relation-roles-2687.psv"

pg_isready_bin="${PGISREADY_BIN:-$(command -v pg_isready || echo /home/coder/opt/pg/bin/pg_isready)}"
requires_pg() {
  [ "$MODE" = "r3" ] || [ "$MODE" = "r4" ] || return 0
  if ! PGPASSWORD="$POSTGRES_PASSWORD" "$pg_isready_bin" -h "$POSTGRES_HOST" -p "$POSTGRES_PORT" -U "$POSTGRES_USER" >/dev/null 2>&1; then
    echo "FATAL: PostgreSQL not reachable at $POSTGRES_HOST:$POSTGRES_PORT" >&2
    exit 2
  fi
}
requires_pg

# --- helpers ----------------------------------------------------------------
go_middleware_test() { heavy bash -c "cd '$REPO_ROOT/backend' && go test ./middleware -count=1 $1"; }
go_handlers_test() { heavy bash -c "cd '$REPO_ROOT/backend' && go test ./handlers -count=1 $1"; }

# br_case_got <log> <case> → 打印该用例实际 business_role（空=未执行）
br_case_got() {
  sed -n "s/^BR2687_CASE=$2 got=\([a-z_]*\) .*/\1/p" "$1" | head -1
}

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

# --- R1：商户根组织非管理员角色不再升格（含修前红样本） ----------------------
run_r1() {
  local log red_log red_rc green_rc backup red_ref red_art
  red_art="docs/evidence/2687/R1-red-prefix.txt"
  red_ref="$(git rev-parse "${FIX_COMMIT:-HEAD}^")"
  log="$(mktemp)"; red_log="$(mktemp)"; backup="$(mktemp)"
  cp backend/middleware/iam.go "$backup"
  restore_iam() { cp "$backup" backend/middleware/iam.go 2>/dev/null || git checkout -- backend/middleware/iam.go 2>/dev/null || true; }
  trap restore_iam EXIT

  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# test_db=$TUNELOOP_TEST_DB pg=$POSTGRES_HOST:$POSTGRES_PORT"
  echo "# tmpdir=$TMPDIR"

  echo "--- RED（修前 iam.go ${red_ref:0:9}：同一用例必须失败，证明断言非恒真）---"
  git show "$red_ref:backend/middleware/iam.go" > backend/middleware/iam.go
  go_middleware_test "-run 'TestGetBusinessRole_MerchantRootNonAdmin_2687|TestGetBusinessRole_NonAdminNotMerchantAdmin_2687' -v" > "$red_log" 2>&1
  red_rc=$?
  restore_iam
  trap - EXIT
  {
    echo "# build=1.0.$(git rev-parse --short "$red_ref") # commit=$red_ref # dirty=false"
    echo "# 修前复现（R1-red-prefix）：pre-fix iam.go 下同一负例矩阵的实际判定"
    grep -E 'BR2687_CASE=|NON_ADMIN_ROLE_HITS=|NON_ADMIN_ROLE_CASES=|^( *)--- (PASS|FAIL)|^FAIL|^ok' "$red_log" | head -20
    echo "RED_GO_TEST_EXIT=$red_rc"
  } > "$red_art" 2>&1
  sed -n '1,20p' "$red_art"
  if [ -z "$(git status --porcelain --untracked-files=no -- backend/middleware/iam.go)" ]; then
    echo "TREE_CLEAN_AFTER_RED=1"
  else
    echo "TREE_CLEAN_AFTER_RED=0"
  fi

  echo "--- GREEN（修后 iam.go ${PROV_COMMIT:0:9}）---"
  go_middleware_test "-run 'TestGetBusinessRole_MerchantRootNonAdmin_2687|TestGetBusinessRole_NonAdminNotMerchantAdmin_2687' -v" > "$log" 2>&1
  green_rc=$?
  grep -E 'BR2687_CASE=|NON_ADMIN_ROLE_HITS=|NON_ADMIN_ROLE_CASES=|^( *)--- (PASS|FAIL)|^FAIL|^ok' "$log" | head -25
  echo "MIDDLEWARE_TEST_EXIT=$green_rc"

  local c got
  for c in N_MEMBER_ROOT N_REPAIR_TECH_ROOT N_MERCHANT_ADMIN_CODE_ROOT N_TENANT_ADMIN_CODE_ROOT N_UNKNOWN_ROOT; do
    got="$(br_case_got "$log" "$c")"
    echo "${c}=${got:-missing}"
  done
  sed -n 's/^NON_ADMIN_ROLE_HITS=/NON_ADMIN_ROLE_HITS=/p' "$log" | tail -1
  # 修前红样本必须真的命中（否则负例可能在修前就已经通过 = 断言无区分力）
  if grep -qE '^NON_ADMIN_ROLE_HITS=[1-9]' "$red_log"; then
    echo "RED_HITS_GT_0=1"
  else
    echo "RED_HITS_GT_0=0"
  fi
  grep -qE '^BR2687_CASE=N_MEMBER_ROOT got=merchant_admin' "$red_log" && echo "RED_MEMBER_ADMIN=1" || echo "RED_MEMBER_ADMIN=0"
  [ -s "$red_art" ] && echo "RED_PREFIX_ARTIFACT=1" || echo "RED_PREFIX_ARTIFACT=0"
  rm -f "$log" "$red_log" "$backup"
}

# --- R2：白名单正例 + #2681 既有矩阵不回归 ----------------------------------
run_r2() {
  local log rc c got fail_count legacy_fail
  log="$(mktemp)"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  go_middleware_test "-run 'TestGetBusinessRole_MerchantAdminRegression_2687|TestGetBusinessRole_2681MatrixStillGreen_2687|TestGetBusinessRole_RoleMatrix_2681' -v" > "$log" 2>&1
  rc=$?
  grep -E 'BR2687_CASE=|BR_CASE=|LEGACY_2681_|^NON_ADMIN|^( *)--- (PASS|FAIL)|^FAIL|^ok' "$log" | head -40
  echo "MIDDLEWARE_TEST_EXIT=$rc"

  for c in P_OWNER_ROOT P_ADMIN_ROOT REG_STAFF_ROOT REG_WORKER_ROOT REG_ADMIN_SITE REG_STAFF_SITE REG_OWNER_SITE; do
    got="$(br_case_got "$log" "$c")"
    echo "${c}=${got:-missing}"
  done
  fail_count="$(grep -cE '^[*]?--- FAIL: |^    --- FAIL: ' "$log" || true)"
  legacy_fail="$(sed -n 's/^LEGACY_2681_FAIL=//p' "$log" | tail -1)"
  echo "MATRIX_FAIL=${fail_count:-0}"
  echo "MATRIX_EXIT=$rc"
  echo "LEGACY_2681_FAIL=${legacy_fail:-missing}"
  echo "LEGACY_2681_CASES=$(sed -n 's/^LEGACY_2681_CASES=//p' "$log" | tail -1)"
  rm -f "$log"
}

# --- R3：bindInvitee 写入 IAM 的关系角色落在白名单 --------------------------
run_r3() {
  local log rc role got
  log="$(mktemp)"
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# test_db=$TUNELOOP_TEST_DB pg=$POSTGRES_HOST:$POSTGRES_PORT"
  go_handlers_test "-run 'TestBindInvitee_NormalizesIAMRelationRole_2687' -v" > "$log" 2>&1
  rc=$?
  grep -E 'BIND_CASE=|BIND_TOTAL=|BIND_NON_WHITELIST=|^( *)--- (PASS|FAIL)|^FAIL|^ok' "$log" | head -25
  echo "HANDLERS_TEST_EXIT=$rc"
  for role in member merchant_member merchant_staff repair_technician merchant_admin site_admin user; do
    got="$(sed -n "s/^BIND_CASE=$role bind=\([A-Za-z_]*\) .*/\1/p" "$log" | head -1)"
    echo "BIND_${role}=${got:-missing}"
  done
  echo "BIND_TOTAL=$(sed -n 's/^BIND_TOTAL=//p' "$log" | tail -1)"
  echo "BIND_NON_WHITELIST=$(sed -n 's/^BIND_NON_WHITELIST=//p' "$log" | tail -1)"
  rm -f "$log"
}

# --- R4：构建 / vet / 编译冒烟 / 定向测试 -----------------------------------
run_r4() {
  local build_rc vet_rc smoke_rc mw_rc handlers_rc
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# tmpdir=$TMPDIR gocache=$GOCACHE"

  echo "--- go build ./... ---"
  heavy bash -c "cd '$REPO_ROOT/backend' && go build ./..." 2>&1 | tail -5
  build_rc=${PIPESTATUS[0]}
  echo "BUILD_EXIT=$build_rc"

  echo "--- go vet ./middleware ---"
  heavy bash -c "cd '$REPO_ROOT/backend' && go vet ./middleware" 2>&1 | tail -5
  vet_rc=${PIPESTATUS[0]}
  echo "VET_EXIT=$vet_rc"

  echo "--- go test ./... -run '^\$'（全包编译冒烟）---"
  heavy bash -c "cd '$REPO_ROOT/backend' && go test ./... -run '^\$' -count=1" 2>&1 | tail -8
  smoke_rc=${PIPESTATUS[0]}
  echo "COMPILE_SMOKE_EXIT=$smoke_rc"

  echo "--- go test ./middleware（全包）---"
  heavy bash -c "cd '$REPO_ROOT/backend' && go test ./middleware -count=1" 2>&1 | tail -5
  mw_rc=${PIPESTATUS[0]}
  echo "MIDDLEWARE_TEST_EXIT=$mw_rc"

  echo "--- go test ./handlers（邀请/绑定定向回归）---"
  heavy bash -c "cd '$REPO_ROOT/backend' && go test ./handlers -run 'AcceptInvite|StaffInvite|MemberInvite|InviteToMerchant|BindInvitee|InviteMode|P1Gate2114' -count=1" 2>&1 | tail -8
  handlers_rc=${PIPESTATUS[0]}
  echo "HANDLERS_TARGETED_EXIT=$handlers_rc"
}

# --- R5：关系角色存量盘点一致性 ---------------------------------------------
run_r5() {
  local prov_ok query_present
  echo "$PROVENANCE"
  echo "# plan_sha256=$PLAN_SHA"
  echo "# source=preprod-snapshot fixture=$FIXTURE"
  if [ ! -f "$FIXTURE" ]; then
    echo "FIXTURE_MISSING=1"
    echo "PROVENANCE_OK=0"
    echo "QUERY_PRESENT=0"
    echo "ADMIN_ROLES=missing"
    echo "ADMIN_RELATIONS_CONSISTENT=0"
    echo "NO_ADMIN_IN_AFFECTED=0"
    echo "AFFECTED_RELATIONS_GT_0=0"
    echo "MATRIX_CONSISTENT=0"
    return 0
  fi
  echo "--- fixture 头部（capture / SQL / 判定口径）---"
  sed -n '1,40p' "$FIXTURE"

  # 头部必须记录 capture 时间 + source + 至少两条 SQL 语句（可复核性）。
  prov_ok=1
  grep -qE '^# captured_at: ' "$FIXTURE" || prov_ok=0
  grep -qE '^# source=' "$FIXTURE" || prov_ok=0
  query_present=1
  [ "$(grep -cE '^# *SELECT ' "$FIXTURE")" -ge 2 ] || query_present=0

  # 声明值（fixture 头部）与数据行派生值必须一致。
  local declared_admin_roles declared_member_roles declared_affected_roles declared_admin_rel declared_affected_rel derived
  declared_admin_roles="$(sed -n 's/^# declared: admin_roles=//p' "$FIXTURE" | tail -1)"
  declared_member_roles="$(sed -n 's/^# declared: already_member_roles=//p' "$FIXTURE" | tail -1)"
  declared_member_roles="${declared_member_roles%%[[:space:]]*}"
  declared_affected_roles="$(sed -n 's/^# declared: affected_roles=//p' "$FIXTURE" | tail -1)"
  declared_admin_rel="$(sed -n 's/.*admin_relations=\([0-9]*\).*/\1/p' "$FIXTURE" | head -1)"
  declared_affected_rel="$(sed -n 's/.*affected_relations=\([0-9]*\).*/\1/p' "$FIXTURE" | head -1)"

  derived="$(awk -F'\t' -v admin_roles="$declared_admin_roles" -v member_roles="$declared_member_roles" '
    BEGIN {
      n = split(admin_roles, ar, ",")
      for (i = 1; i <= n; i++) is_admin[ar[i]] = 1
      m = split(member_roles, mr, ",")
      for (i = 1; i <= m; i++) is_member[mr[i]] = 1
    }
    /^#/ || NF < 4 { next }
    {
      scope = $1; role = $2; rel = $3 + 0
      totals[scope] += rel
      if (scope == "merchant_root") {
        if (role in is_admin) { admin_rel += rel }
        else if (role in is_member) { member_rel += rel }
        else { affected_rel += rel; affected_roles[role] = 1; affected_users += $4 }
      }
      if (scope == "all") { all_admin_rel += ((role in is_admin) ? rel : 0) }
    }
    END {
      af = ""
      for (r in affected_roles) { af = (af == "" ? r : af "," r) }
      printf "merchant_root_relations=%d\n", totals["merchant_root"]
      printf "all_relations=%d\n", totals["all"]
      printf "admin_relations=%d\n", admin_rel
      printf "affected_relations=%d\n", affected_rel
      printf "affected_users=%d\n", affected_users
      printf "affected_roles=%s\n", af
      printf "already_member_relations=%d\n", member_rel
      printf "all_admin_relations=%d\n", all_admin_rel
    }' "$FIXTURE")"
  printf '%s\n' "$derived"

  local d_admin_rel d_affected_rel d_affected_roles d_root_rel d_all_rel
  d_admin_rel="$(printf '%s\n' "$derived" | sed -n 's/^admin_relations=//p')"
  d_affected_rel="$(printf '%s\n' "$derived" | sed -n 's/^affected_relations=//p')"
  d_affected_roles="$(printf '%s\n' "$derived" | sed -n 's/^affected_roles=//p')"
  d_root_rel="$(printf '%s\n' "$derived" | sed -n 's/^merchant_root_relations=//p')"
  d_all_rel="$(printf '%s\n' "$derived" | sed -n 's/^all_relations=//p')"

  echo "DECLARED_ADMIN_ROLES=$declared_admin_roles"
  [ "$prov_ok" = "1" ] && echo "PROVENANCE_OK=1" || echo "PROVENANCE_OK=0"
  [ "$query_present" = "1" ] && echo "QUERY_PRESENT=1" || echo "QUERY_PRESENT=0"

  # 管理员行只来自声明白名单，且受影响集合与白名单互斥。
  if [ "$declared_admin_roles" = "OWNER,ADMIN" ]; then
    echo "ADMIN_ROLES=OWNER,ADMIN"
  else
    echo "ADMIN_ROLES=${declared_admin_roles:-missing}"
  fi
  # 一致性：派生管理员行数 == 声明值，且 merchant_root ≤ 全库、管理员行不混入受影响集合
  if [ "${d_admin_rel:-x}" = "${declared_admin_rel:-y}" ] && [ "${d_root_rel:-0}" -le "${d_all_rel:-0}" ]; then
    echo "ADMIN_RELATIONS_CONSISTENT=1"
  else
    echo "ADMIN_RELATIONS_CONSISTENT=0"
  fi
  local overlap=0 r
  for r in ${declared_affected_roles//,/ }; do
    if printf '%s\n' "$declared_admin_roles" | tr ',' '\n' | grep -Fxq "$r"; then overlap=1; fi
  done
  if [ "$overlap" = "1" ]; then
    echo "NO_ADMIN_IN_AFFECTED=0"
  else
    # 受影响集合内部也不得出现管理员角色（派生行里已按白名单划分）
    echo "NO_ADMIN_IN_AFFECTED=1"
  fi
  if [ "${d_affected_rel:-0}" -gt 0 ]; then
    echo "AFFECTED_RELATIONS_GT_0=1"
  else
    echo "AFFECTED_RELATIONS_GT_0=0"
  fi
  if [ "${d_affected_rel:-x}" = "${declared_affected_rel:-y}" ] && [ "${d_affected_roles:-x}" = "${declared_affected_roles:-y}" ]; then
    echo "MATRIX_CONSISTENT=1"
  else
    echo "MATRIX_CONSISTENT=0"
  fi
  echo "ALREADY_MEMBER_ROLES=${declared_member_roles:-missing}"
  echo "AFFECTED_RELATIONS=${d_affected_rel:-missing}"
  echo "AFFECTED_ROLES=${d_affected_roles:-missing}"
}

MODE_RC=0
case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
esac > "$ART" 2>&1

case "$MODE" in
  r1) report_result N_MEMBER_ROOT=site_member N_REPAIR_TECH_ROOT=site_member N_MERCHANT_ADMIN_CODE_ROOT=site_member N_TENANT_ADMIN_CODE_ROOT=site_member N_UNKNOWN_ROOT=site_member NON_ADMIN_ROLE_HITS=0 RED_HITS_GT_0=1 RED_MEMBER_ADMIN=1 TREE_CLEAN_AFTER_RED=1 RED_PREFIX_ARTIFACT=1 MIDDLEWARE_TEST_EXIT=0 || MODE_RC=1 ;;
  r2) report_result P_OWNER_ROOT=merchant_admin P_ADMIN_ROOT=merchant_admin REG_STAFF_ROOT=site_member REG_WORKER_ROOT=site_member REG_ADMIN_SITE=site_admin REG_STAFF_SITE=site_member REG_OWNER_SITE=site_member MATRIX_FAIL=0 MATRIX_EXIT=0 LEGACY_2681_FAIL=0 || MODE_RC=1 ;;
  r3) report_result BIND_member=STAFF BIND_merchant_member=STAFF BIND_merchant_staff=STAFF BIND_repair_technician=STAFF BIND_merchant_admin=OWNER BIND_site_admin=ADMIN BIND_user=STAFF BIND_NON_WHITELIST=0 BIND_TOTAL=7 HANDLERS_TEST_EXIT=0 || MODE_RC=1 ;;
  r4) report_result BUILD_EXIT=0 VET_EXIT=0 COMPILE_SMOKE_EXIT=0 MIDDLEWARE_TEST_EXIT=0 HANDLERS_TARGETED_EXIT=0 || MODE_RC=1 ;;
  r5) report_result PROVENANCE_OK=1 QUERY_PRESENT=1 ADMIN_ROLES=OWNER,ADMIN ADMIN_RELATIONS_CONSISTENT=1 NO_ADMIN_IN_AFFECTED=1 AFFECTED_RELATIONS_GT_0=1 MATRIX_CONSISTENT=1 || MODE_RC=1 ;;
esac

echo "ARTIFACT: $ART"
exit "$MODE_RC"
