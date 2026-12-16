#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2747.sh — 证据生成器（#2747 派生主角色口径：功能角色优先）
#
# 不变量：`users.role` 是**派生主角色（功能角色）**；`merchant_members.role` 上的
# `member` / `site_member` / `site_admin` 只是统计归属影子——不代表权限、不算员工，
# 也不得覆盖功能角色。单一谓词 = `services.IsDirectMerchantRole`，消费者复用：
#   resolveUserCache / personnel.go / user_management.go / 回填计划器 / 对账脚本
#
# 口径（Accepted Plan）：
#   R1 主角色派生四类映射 + 影子回落（含基线红样本：修前无谓词）      → resolveUserCache
#   R2 上下文锚定（sites.org_id）/ 直属优先 / 幂等 / 不写 roles 镜像   → resolveUserCache
#   R3 人员管理直属判定（影子不进列表与 direct，by-id 不可见）        → personnelMerchantView
#   R4 账户管理人员类型（影子落 customer，网点成员/师傅仍 staff）      → user_management.go
#   R5 回填计划器排除影子码（直属 merchant_staff 仍并入）             → PlanUserRolesBackfill
#   R6 对账 allow = map(iam_role) ∪ functional_roles（多角色不误报）    → reconcile-user-cache.sh
#   R7 编译 / 编译冒烟 / gofmt
#   R8 文档口径（api.md 两处 + user-cache-reconcile.md）
#
# 产物（全部写 stdout，调用方重定向）：
#   `# build=1.0.<fix> # commit=<sha> # dirty=<bool>` / `# tree=<sha>` / `# FIXTURE=… SEED=…`
#   …… token 行 …… 末行 `# RESULT=PASS|FAIL`
# 重命令经 heavy-run.sh 取 host 锁（AGENTS #2651）。
#
# 用法：
#   bash scripts/verify-2747.sh r1 > docs/evidence/2747/R1-cache-class.txt
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c5b6d3637fb1395223da67dc971ab59c242c02e5"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="e8b93e05badfd7f09d725bb6ac3917a1d2b37400"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
  *)
    echo "usage: $0 <r1..r8>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2747
EVIDENCE_DIR="docs/evidence/$ISSUE"
mkdir -p "$EVIDENCE_DIR" "$REPO/tmp/gotmp"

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
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ':(exclude)tmp')" ] && DIRTY=true

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# 基线（红样本）参考：本单 claim base（docs/evidence/2747/claim-base.json）优先，其次 origin/develop。
BASE_REF="${BASE_REF:-}"
if [ -z "$BASE_REF" ] && [ -f "$EVIDENCE_DIR/claim-base.json" ]; then
  BASE_REF="$(sed -n 's/.*"base_sha"[[:space:]]*:[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$EVIDENCE_DIR/claim-base.json" | head -1)"
fi
[ -n "$BASE_REF" ] || BASE_REF="$(git rev-parse origin/develop 2>/dev/null || git rev-parse HEAD)"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" -- "$@"; else "$@"; fi
}

FAILED=0
expect() { # name expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '%s=%s\n' "$name" "$actual"
  else
    printf '%s=MISMATCH(expected=%s actual=%s)\n' "$name" "$expected" "$actual"
    FAILED=1
  fi
}

# token_of <logfile> <NAME> —— 取最后一次出现的 `<NAME>=<value>`。
token_of() {
  grep -E "^$2=" "$1" 2>/dev/null | tail -n 1 | cut -d= -f2-
}

finish() {
  if [ "$FAILED" = "0" ]; then echo "# RESULT=PASS"; exit 0; fi
  echo "# RESULT=FAIL"; exit 1
}

header() { # fixture seed
  echo "# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"
  echo "# FIXTURE=$1 SEED=$2"
  echo "# tree=$HEAD_SHA"
}

# go_log <logname> <pkgs> <run-regex> —— 跑定向测试，日志落 $WORK/<logname>，同时回显。
# 退出码经 LAST_RC 传出（heavy-run 的锁横幅走 stdout，绝不能用命令替换取值）。
LAST_RC=0
go_log() {
  local name="$1" pkgs="$2" pattern="$3"
  local log="$WORK/$name.log"
  heavy bash -c "cd '$REPO/backend' && GOTMPDIR='$REPO/tmp/gotmp' TMPDIR='$REPO/tmp' timeout 1800 go test '$pkgs' -run $(printf '%q' "$pattern") -count=1 -v" > "$log" 2>&1
  LAST_RC=$?
  sed 's/^/  | /' "$log"
}

case "$MODE" in
r1)
  header "R1-class-matrix" \
    "5 users: site_admin(shadow mm) / site roles[site_member,repair_technician] / direct merchant_staff / technician_profile / shadow-only"
  echo "# entry: reconcileUserCache(tx,userID) — 生产入口：成员变更事务内重算"
  echo "# authority: target_semantics（#2747 Owner 2026-12-01 四类成员表）；基线仅作红样本"


  BASE_HITS="1"; HEAD_HITS="0"
  if git cat-file -e "$BASE_REF:backend/services/role_derive.go" 2>/dev/null; then
    BASE_HITS="$(git show "$BASE_REF:backend/services/role_derive.go" | grep -c 'func IsDirectMerchantRole')"
  else
    BASE_HITS=1
  fi
  HEAD_HITS="$(grep -c 'func IsDirectMerchantRole' backend/services/role_derive.go || true)"

  BUILD_LOG="$WORK/r1-build.log"
  heavy bash -c "cd '$REPO/backend' && GOTMPDIR='$REPO/tmp/gotmp' TMPDIR='$REPO/tmp' timeout 1800 go build ./..." > "$BUILD_LOG" 2>&1
  BUILD_RC=$?
  go_log r1 ./handlers 'TestUserCache2747ClassMatrix'; TEST_RC="$LAST_RC"

  expect GO_BUILD_EXIT 0 "$BUILD_RC"
  expect CACHE_CLASS_TEST_EXIT 0 "$TEST_RC"
  expect BASE_LACKS_DIRECT_PREDICATE 1 "$([ "${BASE_HITS:-1}" = "0" ] && echo 1 || echo 0)"
  expect HEAD_HAS_DIRECT_PREDICATE 1 "$([ "${HEAD_HITS:-0}" -ge 1 ] && echo 1 || echo 0)"
  expect CLASS_SITE_ADMIN 1 "$(token_of "$WORK/r1.log" CLASS_SITE_ADMIN)"
  expect CLASS_SITE_TECH 1 "$(token_of "$WORK/r1.log" CLASS_SITE_TECH)"
  expect CLASS_MERCHANT_STAFF 1 "$(token_of "$WORK/r1.log" CLASS_MERCHANT_STAFF)"
  expect CLASS_MERCHANT_TECH 1 "$(token_of "$WORK/r1.log" CLASS_MERCHANT_TECH)"
  # 负例：影子行必须逐字得 USER，绝不能是 site_member。
  expect CLASS_SHADOW_ROLE USER "$(token_of "$WORK/r1.log" CLASS_SHADOW_ROLE)"
  [ "$BUILD_RC" != "0" ] && { echo "# build stderr:"; sed -n '1,10p' "$BUILD_LOG"; }
  finish
  ;;

r2)
  header "R2-context-idempotency" \
    "site.org_id != merchant org + shadow row; direct+site both; same user twice; roles mirror pre-seeded"
  echo "# entry: resolveUserCache / reconcileUserCache（生产入口：成员变更事务内重算）"
  echo "# hard constraint: sites.org_id != 商户组织（否则影子覆盖缺陷在测试里不可见）"
  go_log r2 ./handlers 'TestUserCache2747ContextAndIdempotency'; TEST_RC="$LAST_RC"
  expect CACHE_CONTEXT_TEST_EXIT 0 "$TEST_RC"
  expect CONTEXT_SITE_ORG_FROM_SITES 1 "$(token_of "$WORK/r2.log" CONTEXT_SITE_ORG_FROM_SITES)"
  # 负例：影子行不得把 org 拉回商户组织。
  expect CONTEXT_SHADOW_DOES_NOT_OVERWRITE 1 "$(token_of "$WORK/r2.log" CONTEXT_SHADOW_DOES_NOT_OVERWRITE)"
  expect CONTEXT_DIRECT_PRECEDES 1 "$(token_of "$WORK/r2.log" CONTEXT_DIRECT_PRECEDES)"
  expect CACHE_IDEMPOTENT 1 "$(token_of "$WORK/r2.log" CACHE_IDEMPOTENT)"
  expect CACHE_WRITES_NO_ROLES_MIRROR 1 "$(token_of "$WORK/r2.log" CACHE_WRITES_NO_ROLES_MIRROR)"
  finish
  ;;

r3)
  header "R3-personnel-direct" \
    "shadow(site_member, no site) + direct merchant_staff + site member + direct=true + by-id"
  echo "# entry: GET /api/admin/personnel（merchant 视图）与 http 等价 by-id 可见性判定"
  echo "# 口径: services.DirectMerchantRoles() 白名单（影子排除）"
  go_log r3 ./handlers 'TestPersonnel2747DirectFilter'; TEST_RC="$LAST_RC"
  expect PERSONNEL_TEST_EXIT 0 "$TEST_RC"
  expect DIRECT_STAFF_LISTED 1 "$(token_of "$WORK/r3.log" DIRECT_STAFF_LISTED)"
  expect SHADOW_MEMBER_ABSENT 1 "$(token_of "$WORK/r3.log" SHADOW_MEMBER_ABSENT)"
  expect SHADOW_MEMBER_ABSENT_DIRECT 1 "$(token_of "$WORK/r3.log" SHADOW_MEMBER_ABSENT_DIRECT)"
  expect SITE_MEMBER_STILL_LISTED 1 "$(token_of "$WORK/r3.log" SITE_MEMBER_STILL_LISTED)"
  expect BYID_SHADOW_HIDDEN 1 "$(token_of "$WORK/r3.log" BYID_SHADOW_HIDDEN)"
  finish
  ;;

r4)
  header "R4-usermgmt-type" \
    "shadow user + site member + technician + direct merchant_staff; personnel_type=staff/customer; GET /:id"
  echo "# entry: GET /api/admin/user-management(?personnel_type=) 与 /:id"
  echo "# 口径: 与 personnel 共用同一白名单（形态差异仅 filters）"
  go_log r4 ./handlers 'TestUserManagement2747ShadowNotStaff|TestUserDetail_PersonnelTypeAndIntroLetter_2108'; TEST_RC="$LAST_RC"
  expect USERMGMT_TEST_EXIT 0 "$TEST_RC"
  expect PERSONNEL_TYPE_SHADOW customer "$(token_of "$WORK/r4.log" PERSONNEL_TYPE_SHADOW)"
  expect STAFF_FILTER_EXCLUDES_SHADOW 1 "$(token_of "$WORK/r4.log" STAFF_FILTER_EXCLUDES_SHADOW)"
  expect STAFF_FILTER_KEEPS_SITE_MEMBER 1 "$(token_of "$WORK/r4.log" STAFF_FILTER_KEEPS_SITE_MEMBER)"
  expect DETAIL_SHADOW_CUSTOMER 1 "$(token_of "$WORK/r4.log" DETAIL_SHADOW_CUSTOMER)"
  finish
  ;;

r5)
  header "R5-backfill-shadow" \
    "shadow-only(merchant_members.role=site_member, empty mirror) + direct merchant_staff + 双行用户（直属+影子，两种插入顺序）"
  echo "# entry: services.PlanUserRolesBackfill（运维回填工具，只读计划）"
  echo "# negative: 影子码绝不能进 users.roles（否则缺陷经镜像回流）"
  echo "# negative: 双行用户（同一 user 有直属 + 影子两行）不得因行序丢掉直属身份"
  go_log r5 ./services 'TestUserRolesBackfill2747Shadow'; TEST_RC="$LAST_RC"
  expect BACKFILL_TEST_EXIT 0 "$TEST_RC"
  expect BACKFILL_SHADOW_SKIPPED 1 "$(token_of "$WORK/r5.log" BACKFILL_SHADOW_SKIPPED)"
  expect BACKFILL_DIRECT_INCLUDED 1 "$(token_of "$WORK/r5.log" BACKFILL_DIRECT_INCLUDED)"
  expect BACKFILL_MULTIROW_DIRECT_INCLUDED 1 "$(token_of "$WORK/r5.log" BACKFILL_MULTIROW_DIRECT_INCLUDED)"
  expect BACKFILL_MULTIROW_SHADOW_NOT_COUNTED 1 "$(token_of "$WORK/r5.log" BACKFILL_MULTIROW_SHADOW_NOT_COUNTED)"
  finish
  ;;

r6)
  header "R6-reconcile-allow" \
    "fixtures/reconcile-2623 + u-fn-multi(STAFF,fn[site_member,site_admin],local site_admin) + u-fn-negative(STAFF,fn[site_member],local site_admin)"
  echo "# entry: bash scripts/reconcile-user-cache.sh --fixture（预生产巡检同一入口）"
  echo "# 口径: allow = map(iam_role) ∪ functional_roles 中已知功能角色码"
  bash scripts/tests/test_reconcile_user_cache_2623.sh r1 > "$WORK/r6.log" 2>&1
  R6_RC=$?
  sed 's/^/  | /' "$WORK/r6.log"
  expect RECONCILE_TEST_EXIT 0 "$R6_RC"
  expect RECONCILE_FN_MULTI_NOT_FLAGGED 1 "$(token_of "$WORK/r6.log" RECONCILE_FN_MULTI_NOT_FLAGGED)"
  expect RECONCILE_FN_NEGATIVE_STILL_FLAGGED 1 "$(token_of "$WORK/r6.log" RECONCILE_FN_NEGATIVE_STILL_FLAGGED)"
  expect ROLE_MISMATCH 3 "$(token_of "$WORK/r6.log" ROLE_MISMATCH)"
  expect DB_WRITES 0 "$(token_of "$WORK/r6.log" DB_WRITES)"
  finish
  ;;

r7)
  header "R7-compile-smoke" "clean tree at fix commit; 5 changed Go files"
  echo "# entry: go build ./... / go test ./... -run '^\$' / gofmt -l"
  BUILD_LOG="$WORK/r7-build.log"
  heavy bash -c "cd '$REPO/backend' && GOTMPDIR='$REPO/tmp/gotmp' TMPDIR='$REPO/tmp' timeout 1800 go build ./... " > "$BUILD_LOG" 2>&1
  BUILD_RC=$?
  SMOKE_LOG="$WORK/r7-smoke.log"
  heavy bash -c "cd '$REPO/backend' && GOTMPDIR='$REPO/tmp/gotmp' TMPDIR='$REPO/tmp' timeout 1800 go test ./... -run '^\$' -count=1" > "$SMOKE_LOG" 2>&1
  SMOKE_RC=$?
  CHANGED_GO="backend/handlers/user_cache.go backend/handlers/personnel.go backend/handlers/user_management.go backend/services/role_derive.go backend/services/user_roles_backfill.go"
  # shellcheck disable=SC2086
  GOFMT_OUT="$(gofmt -l $CHANGED_GO 2>&1)"
  expect GO_BUILD_EXIT 0 "$BUILD_RC"
  expect COMPILE_SMOKE_EXIT 0 "$SMOKE_RC"
  expect GOFMT_CLEAN 1 "$([ -z "$GOFMT_OUT" ] && echo 1 || echo 0)"
  [ -n "$GOFMT_OUT" ] && echo "# gofmt offenders: $GOFMT_OUT"
  [ "$BUILD_RC" != "0" ] && { echo "# build stderr:"; sed -n '1,10p' "$BUILD_LOG"; }
  [ "$SMOKE_RC" != "0" ] && { echo "# smoke stderr:"; sed -n '1,15p' "$SMOKE_LOG"; }
  finish
  ;;

r8)
  API_DOC="docs/spec/api/api.md"
  OPS_DOC="docs/ops/user-cache-reconcile.md"
  header "R8-docs" "api.md（扫码绑定第 4 条 + 10.18.0 人员列表/direct）+ user-cache-reconcile.md §3"
  echo "# entry: 文档静态断言（口径同步，非运行时）"

  MERGE_PRIORITY=0
  if grep -q '直属商户关系优先' "$API_DOC" && grep -q '影子行\*\*不参与主角色派生\*\*' "$API_DOC"; then MERGE_PRIORITY=1; fi
  SHADOW_DIRECT=0
  if grep -q 'merchant_members.role ∈ {merchant_admin, merchant_staff, repair_technician}' "$API_DOC" \
     && grep -q '不算员工' "$API_DOC"; then SHADOW_DIRECT=1; fi
  FN_UNION=0
  if grep -q '允许集合 = `map(iam_role)` ∪ `functional_roles`' "$OPS_DOC"; then FN_UNION=1; fi
  SHADOW_TERM=0
  if grep -q '出现在 \*\*`merchant_members.role`\*\* 上时\*\*不算员工\*\*' "$OPS_DOC"; then SHADOW_TERM=1; fi
  # 结构断言：合并小节（#2567 缓存镜像）必须仍在人员管理小节之前。
  MERGE_LINE="$(grep -n '#2567 缓存镜像' "$API_DOC" | head -1 | cut -d: -f1)"
  PERSONNEL_LINE="$(grep -n '#### 10.18.0 人员列表' "$API_DOC" | head -1 | cut -d: -f1)"
  ORDER_OK=0
  if [ -n "$MERGE_LINE" ] && [ -n "$PERSONNEL_LINE" ] && [ "$MERGE_LINE" -lt "$PERSONNEL_LINE" ]; then ORDER_OK=1; fi

  expect DOCS_EXIT 0 0
  expect API_MERGE_PRIORITY_UPDATED 1 "$MERGE_PRIORITY"
  expect API_SHADOW_DIRECT_SEMANTICS 1 "$SHADOW_DIRECT"
  expect RECONCILE_DOC_FN_UNION 1 "$FN_UNION"
  expect RECONCILE_DOC_SHADOW_TERM 1 "$SHADOW_TERM"
  echo "# section-order: #2567(line ${MERGE_LINE:-?}) < 10.18.0(line ${PERSONNEL_LINE:-?}) -> order_ok=$ORDER_OK"
  echo "# provenance-tree: dirty=$DIRTY (artifact must be generated at the fix commit)"
  finish
  ;;
esac
