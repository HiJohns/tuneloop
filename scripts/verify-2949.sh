#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2949.sh — 证据执行器（#2949 收敛 backend/{handlers,services,database}
# 残留既有失败：断言过期 / 测试库不自举 / 损坏输入断言过期）
#
# 用法：bash scripts/verify-2949.sh <r1..r8>
#   r1  docs/evidence/2949/R1-handlers-stale.txt  handlers 文案/角色/损坏输入断言
#   r2  docs/evidence/2949/R2-handlers-scope.txt  handlers 同步归属夹具
#   r3  docs/evidence/2949/R3-services-db.txt     services 测试库自举（缺库 / 缺表）
#   r4  docs/evidence/2949/R4-drill-db.txt        database 演练库自举（迁移链重放 + 守卫）
#   r5  docs/evidence/2949/R5-build.txt           go build ./... + 全包编译冒烟
#   r6  docs/evidence/2949/R6-scope.txt           变更作用域（只改测试 + 本单脚本）
#   r7  docs/evidence/2949/R7-gate.txt            pre-ready 门禁
#   r8  docs/evidence/2949/R8-bind-2879.txt       2879 SEND_STAFF_INVITE 门控夹具（Rev 3 / F7）
#   selfcheck   只做接线自检（provenance + 合同对账），不跑 go / PG
#   --dry-run  只打印将执行的命令与环境（不跑测试、不写证据）
#
# 口径（Accepted Plan Rev.2）：
#   - 红/绿对照：红段在父提交树（`git merge-base origin/develop HEAD`）的 detached
#     worktree 上跑同一 `-run` 选择器，绿段在本单 HEAD 上跑；两段都用**本行唯一**的
#     测试库名，结束后 best-effort DROP DATABASE（失败只 WARN）。
#   - 演练库 `<base>_p4drill` / 模板库 `tuneloop_test_template` 是保留型 fixture（D9）。
#   - 证据 token 全部由用例内 `t.Logf` / `fmt.Printf` 计算，本脚本只做提取与比对，
#     不合成任何语义 token（`WEBHOOK_SENT` / `BULK_ROLES` / `MISSING_SITE_*` 均来自
#     被测代码路径）。
#   - 重命令（go build/go test）一律经 `~/.config/opencode/scripts/heavy-run.sh` 取 host 锁。
#   - Provenance（P14/§7）：首行 `# build=1.0.<fix 短码> # commit=<sha> # dirty=<bool>`，
#     次行 `GENERATED_AT_HEAD=<sha>`；`FIX_REF` 可覆盖（默认 HEAD = 本单 fix commit）。
#   - #3046/#3212：source scripts/verify-lib.sh；首行 verify_lib_provenance、末行
#     verify_lib_finish 对账；`selfcheck` 只做接线自检（provenance + 合同对账），不跑 go / PG。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|selfcheck|--dry-run) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2949
# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

EVIDENCE_DIR="docs/evidence/$ISSUE"
CLEANUP_DIR="tmp/verify-$ISSUE"
mkdir -p "$EVIDENCE_DIR" "$CLEANUP_DIR"

FIX_REF="${FIX_REF:-HEAD}"
FIX_SHA="$(git rev-parse "$FIX_REF")" || { echo "cannot resolve FIX_REF=$FIX_REF" >&2; exit 2; }
FIX_SHORT="$(git rev-parse --short=9 "$FIX_SHA")"
BASE_REF="${BASE_REF:-origin/develop}"
# Rev 4：红基线钉 claim base（#2883 已把同一处修复落进 trunk，merge-base 不再为红）
CLAIM_BASE_SHA="$(jq -r '.base_sha // empty' docs/evidence/2949/claim-base.json 2>/dev/null || true)"
BASE_SHA="${BASE_SHA:-$(git merge-base "$BASE_REF" "$FIX_SHA")}" || { echo "cannot resolve merge-base" >&2; exit 2; }
# R8 的红段树用 claim base（缺失时回落 merge-base）；R1–R4 的红段树与 R6/R7 的作用域 diff
# 仍用 merge-base —— 若全局改成 claim base，trunk 自 claim 以来的改动会全部落进
# NON_TEST_CHANGED（实测 880 条非测试路径），R6 的 10 文件集断言会当场失效。
R8_BASE_SHA="${R8_BASE_SHA:-${CLAIM_BASE_SHA:-$BASE_SHA}}"
# 红段基线树：默认落在仓库 tmp/ 下；仓库位于 tmpfs（/tmp/opencode）时可覆盖到真实磁盘
# （整棵树放不进 tmpfs）。
BASE_WT="${VERIFY_2949_BASE_WT:-$CLEANUP_DIR/base}"

# --- 门禁环境契约（计划 §1；可覆盖，实测值写入 Work Summary） -----------------
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
# go 链接阶段要写 >1G 的临时文件：/tmp 是 tmpfs，必须落在有空间的分区上。
export TMPDIR="${VERIFY_2949_TMPDIR:-$HOME/tmp/gobuild}"
mkdir -p "$TMPDIR"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
PRE_READY="${PRE_READY:-$HOME/.config/opencode/scripts/pre-ready-check.sh}"

WORK="$(mktemp -d "$CLEANUP_DIR/run-XXXXXX")" || exit 2
KEEP_WORK="${KEEP_WORK:-}"
cleanup_all() {
  cleanup_base_worktree
  [ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"
}
trap cleanup_all EXIT

DRY=0
[ "$MODE" = "--dry-run" ] && DRY=1

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

say() { printf '%s\n' "$*"; }
fail_assert() { printf 'ASSERT_FAIL: %s\n' "$*"; RESULT_FAILED=1; }
RESULT_FAILED=0

provenance_head() {
  FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$FIX_SHA"
  printf 'BASE_TREE=%s\n' "$BASE_SHA"
  printf 'MODE=%s\n' "$MODE"
}

# tok <log> <NAME> — 取最后一次出现的 NAME=value（用例内 t.Logf/fmt.Printf 双通道）。
tok() {
  local log=$1 name=$2
  grep -oE "(^|[[:space:]])${name}=[^[:space:]]*" "$log" 2>/dev/null \
    | tail -1 | sed -E "s/^[[:space:]]*${name}=//"
}

# res <log> <TestName> — PASS / FAIL / ABSENT（只看该用例自己的 --- 行）。
res() {
  local log=$1 name=$2
  if grep -qE "^--- PASS: ${name}( |$)" "$log" 2>/dev/null; then echo PASS
  elif grep -qE "^--- FAIL: ${name}( |$)" "$log" 2>/dev/null; then echo FAIL
  else echo ABSENT
  fi
}

# overall <rc> <log> — 整段结果（退出码 + 失败行 + 零用例守卫）。
overall() {
  local rc=$1 log=$2
  local ran
  ran=$(grep -cE '^=== RUN|^--- (PASS|FAIL|SKIP): ' "$log" 2>/dev/null || true)
  [ -n "$ran" ] || ran=0
  if [ "$ran" -eq 0 ]; then echo "ZERO_CASES"; return; fi
  if [ "$rc" -ne 0 ] || grep -qE '^--- FAIL: ' "$log" 2>/dev/null; then echo FAIL; return; fi
  echo PASS
}

# skips <log> — 该段里被 skip 的用例数（strict 段必须为 0）。
skips() {
  local log=$1 n
  n=$(grep -cE '^--- SKIP: ' "$log" 2>/dev/null || true)
  [ -n "$n" ] || n=0
  echo "$n"
}

cleanup_base_worktree() {
  git worktree remove --force "$BASE_WT" >/dev/null 2>&1 || true
}

ensure_base_worktree() {
  local sha="${1:-$BASE_SHA}"
  cleanup_base_worktree
  if [ "$DRY" = "1" ]; then
    say "DRY: git worktree add --detach $BASE_WT $sha"
    return 0
  fi
  git worktree add --detach "$BASE_WT" "$sha" >/dev/null 2>&1 || {
    fail_assert "cannot create base worktree at $sha"
    return 1
  }
}

# drop_db <name> — best-effort 清理本单脚手架库（只允许 tuneloop_test_2949_* 前缀）。
drop_db() {
  local name=$1
  case "$name" in
    tuneloop_test_2949_*) ;;
    *) return 0 ;;
  esac
  [ "$DRY" = "1" ] && { say "DRY: drop database $name"; return 0; }
  ( cd backend && VERIFY_2949_DB_ADMIN=drop VERIFY_2949_DB_TARGET="$name" \
      TUNELOOP_TEST_DB="$name" TUNELOOP_DB="$name" \
      heavy go test ./services -run '^TestServiceTestDB2949AdminHook$' -count=1 ) \
    >/dev/null 2>&1 || echo "WARN:DROP_DB_FAILED $name"
}

# ensure_empty_db <name> — 建库（已存在则先删再建，保证「存在但无业务表」的敌对夹具）。
ensure_empty_db() {
  local name=$1
  if [ "$DRY" = "1" ]; then
    say "DRY: drop+create database $name"
    return 0
  fi
  ( cd backend && VERIFY_2949_DB_ADMIN=drop VERIFY_2949_DB_TARGET="$name" \
      TUNELOOP_TEST_DB="$name" TUNELOOP_DB="$name" \
      heavy go test ./services -run '^TestServiceTestDB2949AdminHook$' -count=1 ) >/dev/null 2>&1 || true
  ( cd backend && VERIFY_2949_DB_ADMIN=ensure VERIFY_2949_DB_TARGET="$name" \
      TUNELOOP_TEST_DB="$name" TUNELOOP_DB="$name" \
      heavy go test ./services -run '^TestServiceTestDB2949AdminHook$' -count=1 ) >/dev/null 2>&1 || true
}

# run_tree <tree-root> <log> <db> <pkg> <selector> [extra env assignments...]
run_tree() {
  local root=$1 log=$2 db=$3 pkg=$4 sel=$5; shift 5
  if [ "$DRY" = "1" ]; then
    say "DRY: (cd $root && TUNELOOP_TEST_DB=$db TUNELOOP_DB=$db $* heavy go test $pkg -run '$sel' -count=1 -v)"
    return 0
  fi
  (
    cd "$root" || exit 2
    export TUNELOOP_TEST_DB="$db" TUNELOOP_DB="$db"
    for pair in "$@"; do export "$pair"; done
    heavy go test "$pkg" -run "$sel" -count=1 -v
  ) >"$log" 2>&1
}

# =============================================================== r1 / r2 =====
HANDLERS_SEL_R1='^(TestAccountMergeSiteVariant_2794|TestComplete2116_ShippingDirectBlocked|TestReassignRepairService_2229_Validation)$'
HANDLERS_SEL_R2='^TestSyncUsers_ScopeFilter$'

run_r1() {
  provenance_head
  say "SELECTOR=$HANDLERS_SEL_R1"
  local red_log="$WORK/r1-red.log" green_log="$WORK/r1-green.log"
  local red_db="tuneloop_test_2949_r1red" green_db="tuneloop_test_2949_r1"
  ensure_base_worktree || return 1
  run_tree "$BASE_WT/backend" "$red_log" "$red_db" ./handlers "$HANDLERS_SEL_R1"; local red_rc=$?
  run_tree "$REPO/backend" "$green_log" "$green_db" ./handlers "$HANDLERS_SEL_R1"; local green_rc=$?
  drop_db "$red_db"; drop_db "$green_db"

  local r_2794 r_2116 r_2229 g_2794 g_2116 g_2229
  r_2794=$(res "$red_log" TestAccountMergeSiteVariant_2794)
  r_2116=$(res "$red_log" TestComplete2116_ShippingDirectBlocked)
  r_2229=$(res "$red_log" TestReassignRepairService_2229_Validation)
  g_2794=$(res "$green_log" TestAccountMergeSiteVariant_2794)
  g_2116=$(res "$green_log" TestComplete2116_ShippingDirectBlocked)
  g_2229=$(res "$green_log" TestReassignRepairService_2229_Validation)

  say "RED_EXIT=$red_rc"
  say "GREEN_EXIT=$green_rc"
  say "RED_2794=$r_2794"
  say "RED_2116=$r_2116"
  say "RED_2229=$r_2229"
  say "GREEN_2794=$g_2794"
  say "GREEN_2116=$g_2116"
  say "GREEN_2229=$g_2229"
  say "GREEN_GRANTED_Y_ROLE=$(tok "$green_log" GRANTED_Y_ROLE)"
  say "GREEN_COMPLETE_MSG=$(tok "$green_log" COMPLETE_SHIPPING_MSG)"
  say "GREEN_REASSIGN_MSG=$(tok "$green_log" REASSIGN_VALIDATION_MSG)"
  say "GREEN_MISSING_SITE_MERGE_ERR=$(tok "$green_log" MISSING_SITE_MERGE_ERR)"
  say "GREEN_MISSING_SITE_MIGRATED=$(tok "$green_log" MISSING_SITE_MIGRATED)"
  say "GREEN_MISSING_SITE_ROWS_KEPT=$(tok "$green_log" MISSING_SITE_ROWS_KEPT)"
  say "GREEN_MISSING_SITE_MERCHANT_KEPT=$(tok "$green_log" MISSING_SITE_MERCHANT_KEPT)"
  say "GREEN_MISSING_SITE_X_STATUS=$(tok "$green_log" MISSING_SITE_X_STATUS)"

  if [ "$r_2794" = ABSENT ] || [ "$r_2116" = ABSENT ] || [ "$r_2229" = ABSENT ]; then
    say "RED_LOG_TAIL_BEGIN"
    tail -30 "$red_log" 2>/dev/null
    say "RED_LOG_TAIL_END"
    fail_assert "red segment produced no per-test result (zero cases / compile / fixture failure)"
  fi
  [ "$r_2794" = FAIL ] || fail_assert "RED_2794 expected FAIL (got $r_2794): the parent tree must still be red"
  [ "$r_2116" = FAIL ] || fail_assert "RED_2116 expected FAIL (got $r_2116)"
  [ "$r_2229" = FAIL ] || fail_assert "RED_2229 expected FAIL (got $r_2229)"
  [ "$g_2794" = PASS ] || fail_assert "GREEN_2794 expected PASS (got $g_2794)"
  [ "$g_2116" = PASS ] || fail_assert "GREEN_2116 expected PASS (got $g_2116)"
  [ "$g_2229" = PASS ] || fail_assert "GREEN_2229 expected PASS (got $g_2229)"
  [ "$(tok "$green_log" GRANTED_Y_ROLE)" = "repair_technician" ] || fail_assert "GREEN_GRANTED_Y_ROLE must be repair_technician (#2626 D4)"
  [ "$(tok "$green_log" COMPLETE_SHIPPING_MSG)" = "当前状态无法完成维修" ] || fail_assert "GREEN_COMPLETE_MSG must be the localized production message"
  [ "$(tok "$green_log" REASSIGN_VALIDATION_MSG)" = "请填写原因" ] || fail_assert "GREEN_REASSIGN_MSG must be the localized production message"
  [ "$(tok "$green_log" MISSING_SITE_MERGE_ERR)" = "1" ] || fail_assert "GREEN_MISSING_SITE_MERGE_ERR must be 1 (fail-closed)"
  [ "$(tok "$green_log" MISSING_SITE_MIGRATED)" = "0" ] || fail_assert "GREEN_MISSING_SITE_MIGRATED must be 0"
  [ "$(tok "$green_log" MISSING_SITE_ROWS_KEPT)" = "1" ] || fail_assert "GREEN_MISSING_SITE_ROWS_KEPT must be 1 (orphan row stays on the retired account)"
  [ "$(tok "$green_log" MISSING_SITE_MERCHANT_KEPT)" = "1" ] || fail_assert "GREEN_MISSING_SITE_MERCHANT_KEPT must be 1"
  [ "$(tok "$green_log" MISSING_SITE_X_STATUS)" = "active" ] || fail_assert "GREEN_MISSING_SITE_X_STATUS must be active (transaction rolled back)"
}

run_r2() {
  provenance_head
  say "SELECTOR=$HANDLERS_SEL_R2"
  local red_log="$WORK/r2-red.log" green_log="$WORK/r2-green.log"
  local red_db="tuneloop_test_2949_r2red" green_db="tuneloop_test_2949_r2"
  ensure_base_worktree || return 1
  run_tree "$BASE_WT/backend" "$red_log" "$red_db" ./handlers "$HANDLERS_SEL_R2"; local red_rc=$?
  run_tree "$REPO/backend" "$green_log" "$green_db" ./handlers "$HANDLERS_SEL_R2"; local green_rc=$?
  drop_db "$red_db"; drop_db "$green_db"

  local r_scope g_scope
  r_scope=$(res "$red_log" TestSyncUsers_ScopeFilter)
  g_scope=$(res "$green_log" TestSyncUsers_ScopeFilter)
  say "RED_EXIT=$red_rc"
  say "GREEN_EXIT=$green_rc"
  say "RED_SCOPE_SYNCUSERS=$r_scope"
  say "GREEN_SCOPE_SYNCUSERS=$g_scope"
  say "SCOPE_SYNCED=$(tok "$green_log" SCOPE_SYNCED)"
  say "SCOPE_SKIPPED=$(tok "$green_log" SCOPE_SKIPPED)"
  say "SCOPE_SITE_MEMBERS=$(tok "$green_log" SCOPE_SITE_MEMBERS)"

  if [ "$r_scope" = ABSENT ]; then
    say "RED_LOG_TAIL_BEGIN"
    tail -30 "$red_log" 2>/dev/null
    say "RED_LOG_TAIL_END"
    fail_assert "red segment produced no per-test result (zero cases / compile / fixture failure)"
  fi
  [ "$r_scope" = FAIL ] || fail_assert "RED_SCOPE_SYNCUSERS expected FAIL (got $r_scope): the old fixture shape must still be red"
  [ "$g_scope" = PASS ] || fail_assert "GREEN_SCOPE_SYNCUSERS expected PASS (got $g_scope)"
  [ "$(tok "$green_log" SCOPE_SYNCED)" = "1" ] || fail_assert "SCOPE_SYNCED must be 1"
  [ "$(tok "$green_log" SCOPE_SKIPPED)" = "1" ] || fail_assert "SCOPE_SKIPPED must be 1"
  [ "$(tok "$green_log" SCOPE_SITE_MEMBERS)" = "1" ] || fail_assert "SCOPE_SITE_MEMBERS must be 1 (site derivation, not tenant coincidence)"
}

# ================================================================= r3 =======
run_r3() {
  provenance_head
  local red_bulk="$WORK/r3-red-bulk.log" red_hook="$WORK/r3-red-webhook.log"
  local green_bulk="$WORK/r3-green-bulk.log" green_hook="$WORK/r3-green-webhook.log"
  local red_absent_db="tuneloop_test_2949_r3ared" red_empty_db="tuneloop_test_2949_r3bred"
  local green_absent_db="tuneloop_test_2949_r3ag" green_empty_db="tuneloop_test_2949_r3bg"

  ensure_empty_db "$red_empty_db"
  drop_db "$red_absent_db"
  drop_db "$green_absent_db"
  ensure_empty_db "$green_empty_db"
  ensure_base_worktree || return 1

  # 敌对夹具 ①：库不存在（2540）。红段在父树上跑，绿段在本单 HEAD 上跑。
  run_tree "$BASE_WT/backend" "$red_bulk" "$red_absent_db" ./services '^TestBulkImportIAMRole2540$'
  local red_bulk_rc=$?
  run_tree "$REPO/backend" "$green_bulk" "$green_absent_db" ./services '^TestBulkImportIAMRole2540$'
  local green_bulk_rc=$?

  # 敌对夹具 ②：库已存在但无业务表（1909）。
  run_tree "$BASE_WT/backend" "$red_hook" "$red_empty_db" ./services '^TestWarningWebhookRouting$'
  local red_hook_rc=$?
  run_tree "$REPO/backend" "$green_hook" "$green_empty_db" ./services '^TestWarningWebhookRouting$'
  local green_hook_rc=$?

  local red_bulk_res green_bulk_res red_hook_res green_hook_res
  red_bulk_res=$(overall "$red_bulk_rc" "$red_bulk")
  green_bulk_res=$(overall "$green_bulk_rc" "$green_bulk")
  red_hook_res=$(overall "$red_hook_rc" "$red_hook")
  green_hook_res=$(overall "$green_hook_rc" "$green_hook")

  say "RED_SVC_BULK=$red_bulk_res"
  say "RED_SVC_WEBHOOK=$red_hook_res"
  say "GREEN_SVC_BULK=$green_bulk_res"
  say "GREEN_SVC_WEBHOOK=$green_hook_res"
  say "SVC_DB=$(tok "$green_bulk" SVC_DB)"
  say "SVC_DB_CREATED=$(tok "$green_bulk" SVC_DB_CREATED)"
  say "SVC_SKIP=$(expr "$(skips "$green_bulk")" + "$(skips "$green_hook")")"
  say "BULK_ROLES=$(tok "$green_bulk" BULK_ROLES)"
  say "BUSINESS_ROLE_AS_IAM=$(tok "$green_bulk" BUSINESS_ROLE_AS_IAM)"
  say "WEBHOOK_SENT=$(tok "$green_hook" WEBHOOK_SENT)"
  say "WEBHOOK_DB=$(tok "$green_hook" SVC_DB)"

  drop_db "$red_absent_db"; drop_db "$red_empty_db"
  drop_db "$green_absent_db"; drop_db "$green_empty_db"

  [ "$red_bulk_res" = FAIL ] || fail_assert "RED_SVC_BULK expected FAIL (got $red_bulk_res): missing database must still be red on the parent tree"
  [ "$red_hook_res" = FAIL ] || fail_assert "RED_SVC_WEBHOOK expected FAIL (got $red_hook_res): tableless database must still be red on the parent tree"
  [ "$green_bulk_res" = PASS ] || fail_assert "GREEN_SVC_BULK expected PASS (got $green_bulk_res)"
  [ "$green_hook_res" = PASS ] || fail_assert "GREEN_SVC_WEBHOOK expected PASS (got $green_hook_res)"
  [ "$(tok "$green_bulk" SVC_DB_CREATED)" = "1" ] || fail_assert "SVC_DB_CREATED must be 1 (the helper must create the missing database)"
  [ "$(expr "$(skips "$green_bulk")" + "$(skips "$green_hook")")" = "0" ] || fail_assert "SVC_SKIP must be 0 (a skipped red evidences nothing)"
  [ "$(tok "$green_bulk" BULK_ROLES)" = "STAFF,ADMIN" ] || fail_assert "BULK_ROLES must be STAFF,ADMIN"
  [ "$(tok "$green_hook" WEBHOOK_SENT)" = "merchant" ] || fail_assert "WEBHOOK_SENT must be merchant"
}

# ================================================================= r4 =======
run_r4() {
  provenance_head
  local red_log="$WORK/r4-red.log" green_log="$WORK/r4-green.log"
  local red_db="tuneloop_test_2949_r4red" green_db="tuneloop_test_2949_r4"
  ensure_empty_db "$red_db"
  drop_db "$green_db"
  ensure_base_worktree || return 1

  run_tree "$BASE_WT/backend" "$red_log" "$red_db" ./database '^TestTenantIDP4Batch1' 'TENANT_ID_DRILL_STRICT=1'
  local red_rc=$?
  run_tree "$REPO/backend" "$green_log" "$green_db" ./database '^TestTenantIDP4Batch1' 'TENANT_ID_DRILL_STRICT=1'
  local green_rc=$?

  local red_res green_res
  red_res=$(overall "$red_rc" "$red_log")
  green_res=$(overall "$green_rc" "$green_log")

  say "RED_EXIT=$red_rc"
  say "GREEN_EXIT=$green_rc"
  say "RED_DRILL=$red_res"
  say "GREEN_DRILL=$green_res"
  say "RED_DRILL_MISSING_FIXTURE=$(grep -c 'drill fixture missing public' "$red_log" 2>/dev/null || true)"
  say "DRILL_DB_SUFFIX=$(tok "$green_log" DRILL_DB_SUFFIX)"
  say "DRILL_PRECREATE_TABLES=$(tok "$green_log" DRILL_PRECREATE_TABLES)"
  say "DRILL_APPEALS_COLUMNS_MISSING=$(tok "$green_log" DRILL_APPEALS_COLUMNS_MISSING)"
  say "DRILL_SCHEMA_VERSION_MATCHES_DIR=$(tok "$green_log" DRILL_SCHEMA_VERSION_MATCHES_DIR)"
  say "DRILL_MIGRATIONS_APPLIED=$(tok "$green_log" DRILL_MIGRATIONS_APPLIED)"
  say "UP_RENAMED_TABLES=$(tok "$green_log" UP_RENAMED_TABLES)"
  say "UP_OLD_COLUMNS=$(tok "$green_log" UP_OLD_COLUMNS)"
  say "DOWN_RESTORED=$(tok "$green_log" DOWN_RESTORED)"
  say "MODEL_TAG_DEPRECATED=$(tok "$green_log" MODEL_TAG_DEPRECATED)"
  say "DRILL_SKIP=$(skips "$green_log")"

  drop_db "$red_db"

  [ "$red_res" = FAIL ] || fail_assert "RED_DRILL expected FAIL (got $red_res): a non-migration-built ambient database must still be red"
  [ "$(grep -c 'drill fixture missing public' "$red_log" 2>/dev/null || true)" -gt 0 ] || fail_assert "RED_DRILL must fail on 'drill fixture missing public' (the precondition being internalised)"
  [ "$green_res" = PASS ] || fail_assert "GREEN_DRILL expected PASS (got $green_res)"
  [ "$(tok "$green_log" DRILL_DB_SUFFIX)" = "_p4drill" ] || fail_assert "DRILL_DB_SUFFIX must be _p4drill"
  [ "$(tok "$green_log" DRILL_PRECREATE_TABLES)" = "appeals" ] || fail_assert "DRILL_PRECREATE_TABLES must be appeals"
  [ "$(tok "$green_log" DRILL_APPEALS_COLUMNS_MISSING)" = "0" ] || fail_assert "DRILL_APPEALS_COLUMNS_MISSING must be 0"
  [ "$(tok "$green_log" DRILL_SCHEMA_VERSION_MATCHES_DIR)" = "1" ] || fail_assert "DRILL_SCHEMA_VERSION_MATCHES_DIR must be 1 (full chain applied)"
  [ "$(skips "$green_log")" = "0" ] || fail_assert "DRILL_SKIP must be 0 (strict mode must not degrade into skips)"
  [ "$(tok "$green_log" UP_RENAMED_TABLES)" = "12" ] || fail_assert "UP_RENAMED_TABLES must be 12"
  [ "$(tok "$green_log" UP_OLD_COLUMNS)" = "0" ] || fail_assert "UP_OLD_COLUMNS must be 0"
  [ "$(tok "$green_log" DOWN_RESTORED)" = "12" ] || fail_assert "DOWN_RESTORED must be 12"
  [ "$(tok "$green_log" MODEL_TAG_DEPRECATED)" = "9" ] || fail_assert "MODEL_TAG_DEPRECATED must be 9"
}

# ================================================================= r5 =======
run_r5() {
  provenance_head
  local build_log="$WORK/r5-build.log" smoke_log="$WORK/r5-smoke.log"
  local build_rc=0 smoke_rc=0
  if [ "$DRY" = "1" ]; then
    say "DRY: (cd backend && heavy go build ./...)"
    say "DRY: (cd backend && heavy go test ./... -run '^\$' -count=1)"
  else
    ( cd backend && heavy go build ./... ) >"$build_log" 2>&1 || build_rc=$?
    ( cd backend && heavy go test ./... -run '^$' -count=1 ) >"$smoke_log" 2>&1 || smoke_rc=$?
  fi
  say "BUILD_EXIT=$build_rc"
  say "COMPILE_SMOKE_EXIT=$smoke_rc"
  [ "$build_rc" = "0" ] || fail_assert "go build ./... must exit 0 (got $build_rc)"
  [ "$smoke_rc" = "0" ] || fail_assert "go test ./... -run '^\$' compile smoke must exit 0 (got $smoke_rc)"
}

# ================================================================= r6 =======
# D13（Rev 3）：`docs/evidence/**` 归入 EVIDENCE_CHANGED（不参与 NON_TEST_CHANGED），
# 且用「预期文件集」代替纯计数，使 r6 在「fix 提交」与「fix + 证据提交」两种 HEAD 上结论一致。
EXPECTED_TEST_FILES="backend/handlers/account_merge_2794_test.go
backend/handlers/repair_service_receive_2116_test.go
backend/handlers/repair_service_reassign_2229_test.go
backend/handlers/iam_proxy_test.go
backend/services/testdb_2949_test.go
backend/services/email_1898_test.go
backend/services/webhook_1909_test.go
backend/services/bulk_import_accounts_2540_test.go
backend/database/tenant_id_p4_batch1_2643_test.go
backend/handlers/bind_migration_2879_test.go"

run_r6() {
  provenance_head
  local list="$WORK/r6-files.txt" changed_tests="$WORK/r6-tests.txt"
  git diff --name-only "$BASE_SHA".."$FIX_SHA" | sed '/^$/d' >"$list"
  local total test_go script_added non_test=0 evidence_changed=0 f
  total=$(wc -l <"$list" | tr -d ' ')
  test_go=0
  script_added=0
  : >"$changed_tests"
  while IFS= read -r f; do
    case "$f" in
      backend/*_test.go) test_go=$((test_go + 1)); printf '%s\n' "$f" >>"$changed_tests" ;;
      scripts/verify-2949.sh) script_added=1 ;;
      docs/evidence/*) evidence_changed=$((evidence_changed + 1)) ;;
      *)
        say "NON_TEST_PATH=$f"
        non_test=$((non_test + 1))
        ;;
    esac
  done <"$list"

  # 预期文件集比对（缺失 / 多余），逐行列出便于审计。
  local expected_list="$WORK/r6-expected.txt" missing=0 unexpected=0
  printf '%s\n' "$EXPECTED_TEST_FILES" | sed '/^$/d' | sort >"$expected_list"
  sort -o "$changed_tests" "$changed_tests"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if ! grep -Fxq "$f" "$changed_tests"; then
      say "EXPECTED_TEST_FILE_MISSING=$f"
      missing=$((missing + 1))
    fi
  done <"$expected_list"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if ! grep -Fxq "$f" "$expected_list"; then
      say "UNEXPECTED_TEST_FILE=$f"
      unexpected=$((unexpected + 1))
    fi
  done <"$changed_tests"

  say "CHANGED_FILES_BEGIN"
  sed 's/^/FILE=/' "$list"
  say "CHANGED_FILES_END"
  say "CHANGED_TOTAL=$total"
  say "NON_TEST_CHANGED=$non_test"
  say "TEST_GO_CHANGED=$test_go"
  say "SCRIPT_ADDED=$script_added"
  say "EVIDENCE_CHANGED=$evidence_changed"
  say "EXPECTED_TEST_FILES_MISSING=$missing"
  say "UNEXPECTED_TEST_CHANGED=$unexpected"

  [ "$non_test" = "0" ] || fail_assert "NON_TEST_CHANGED must be 0 (production code is out of scope, D6)"
  [ "$test_go" = "10" ] || fail_assert "TEST_GO_CHANGED must be 10 (got $test_go)"
  [ "$missing" = "0" ] || fail_assert "EXPECTED_TEST_FILES_MISSING must be 0 (expected 10 _test.go files)"
  [ "$unexpected" = "0" ] || fail_assert "UNEXPECTED_TEST_CHANGED must be 0 (no unrelated _test.go)"
  [ "$script_added" = "1" ] || fail_assert "SCRIPT_ADDED must be 1 (scripts/verify-2949.sh)"
}

# ================================================================= r8 =======
# Rev 3 / F7：2879 的 SEND_STAFF_INVITE 两条用例换 merchant-admin actor（断言不变），
# 并新增 site_admin 反向守卫证明 #2934 门控仍在。
HANDLERS_SEL_R8='^(TestBindMigration2879_BindFailure|TestBindMigration2879_BusinessBranch|TestBindMigration2879_SiteAdminDoor)$'

run_r8() {
  provenance_head
  say "SELECTOR=$HANDLERS_SEL_R8"
  local red_log="$WORK/r8-red.log" green_log="$WORK/r8-green.log"
  local red_db="tuneloop_test_2949_r8red" green_db="tuneloop_test_2949_r8"
  say "R8_BASE_TREE=$R8_BASE_SHA"
  ensure_base_worktree "$R8_BASE_SHA" || return 1
  run_tree "$BASE_WT/backend" "$red_log" "$red_db" ./handlers "$HANDLERS_SEL_R8"; local red_rc=$?
  run_tree "$REPO/backend" "$green_log" "$green_db" ./handlers "$HANDLERS_SEL_R8"; local green_rc=$?
  drop_db "$red_db"; drop_db "$green_db"

  local r_bind r_biz g_bind g_biz g_door
  r_bind=$(res "$red_log" TestBindMigration2879_BindFailure)
  r_biz=$(res "$red_log" TestBindMigration2879_BusinessBranch)
  g_bind=$(res "$green_log" TestBindMigration2879_BindFailure)
  g_biz=$(res "$green_log" TestBindMigration2879_BusinessBranch)
  g_door=$(res "$green_log" TestBindMigration2879_SiteAdminDoor)

  say "RED_EXIT=$red_rc"
  say "GREEN_EXIT=$green_rc"
  say "RED_BIND_FAILURE=$r_bind"
  say "RED_BIND_BUSINESS=$r_biz"
  say "GREEN_BIND_FAILURE=$g_bind"
  say "GREEN_BIND_BUSINESS=$g_biz"
  say "GREEN_BIND_SA_DOOR=$g_door"

  local name
  for name in BIND_CASES BIND_400 BIND_40002 BIND_MSG_FROM_BINDMSG BIND_ERRTEXT_LEAK \
              BIND_SUBTESTS_FAIL BIND_SEND_INVITE_HTTP BIND_SEND_INVITE_CODE \
              BIZ_CASES BIZ_BASELINE_CODE BIZ_SUBTESTS_FAIL BIZ_SEND_INVITE_HTTP BIZ_SEND_INVITE_CODE \
              BIND_SEND_INVITE_SA_HTTP BIND_SEND_INVITE_SA_CODE; do
    say "$name=$(tok "$green_log" "$name")"
  done

  if [ "$r_bind" = ABSENT ] || [ "$r_biz" = ABSENT ]; then
    say "RED_LOG_TAIL_BEGIN"
    tail -30 "$red_log" 2>/dev/null
    say "RED_LOG_TAIL_END"
    fail_assert "red segment produced no per-test result (zero cases / compile / fixture failure)"
  fi
  if [ "$g_bind" = ABSENT ] || [ "$g_biz" = ABSENT ] || [ "$g_door" = ABSENT ]; then
    say "GREEN_LOG_TAIL_BEGIN"
    tail -40 "$green_log" 2>/dev/null
    say "GREEN_LOG_TAIL_END"
    fail_assert "green segment produced no per-test result (zero cases / compile / fixture failure)"
  fi

  [ "$r_bind" = FAIL ] || fail_assert "RED_BIND_FAILURE expected FAIL (got $r_bind): the #2934 gate must still reject the site_admin actor on the base tree"
  [ "$r_biz" = FAIL ] || fail_assert "RED_BIND_BUSINESS expected FAIL (got $r_biz)"
  [ "$g_bind" = PASS ] || fail_assert "GREEN_BIND_FAILURE expected PASS (got $g_bind)"
  [ "$g_biz" = PASS ] || fail_assert "GREEN_BIND_BUSINESS expected PASS (got $g_biz)"
  [ "$g_door" = PASS ] || fail_assert "GREEN_BIND_SA_DOOR expected PASS (got $g_door)"

  [ "$(tok "$green_log" BIND_CASES)" = "14" ] || fail_assert "BIND_CASES must be 14"
  [ "$(tok "$green_log" BIND_400)" = "14" ] || fail_assert "BIND_400 must be 14 (every binding branch reaches 400)"
  [ "$(tok "$green_log" BIND_40002)" = "14" ] || fail_assert "BIND_40002 must be 14"
  [ "$(tok "$green_log" BIND_MSG_FROM_BINDMSG)" = "14" ] || fail_assert "BIND_MSG_FROM_BINDMSG must be 14"
  [ "$(tok "$green_log" BIND_ERRTEXT_LEAK)" = "0" ] || fail_assert "BIND_ERRTEXT_LEAK must be 0"
  [ "$(tok "$green_log" BIND_SUBTESTS_FAIL)" = "0" ] || fail_assert "BIND_SUBTESTS_FAIL must be 0"
  [ "$(tok "$green_log" BIND_SEND_INVITE_HTTP)" = "400" ] || fail_assert "BIND_SEND_INVITE_HTTP must be 400 (actor reaches the binding branch)"
  [ "$(tok "$green_log" BIND_SEND_INVITE_CODE)" = "40002" ] || fail_assert "BIND_SEND_INVITE_CODE must be 40002"
  [ "$(tok "$green_log" BIZ_CASES)" = "8" ] || fail_assert "BIZ_CASES must be 8"
  [ "$(tok "$green_log" BIZ_BASELINE_CODE)" = "8" ] || fail_assert "BIZ_BASELINE_CODE must be 8 (business branches keep their codes)"
  [ "$(tok "$green_log" BIZ_SUBTESTS_FAIL)" = "0" ] || fail_assert "BIZ_SUBTESTS_FAIL must be 0"
  [ "$(tok "$green_log" BIZ_SEND_INVITE_HTTP)" = "400" ] || fail_assert "BIZ_SEND_INVITE_HTTP must be 400"
  [ "$(tok "$green_log" BIZ_SEND_INVITE_CODE)" = "40002" ] || fail_assert "BIZ_SEND_INVITE_CODE must be 40002"
  [ "$(tok "$green_log" BIND_SEND_INVITE_SA_HTTP)" = "403" ] || fail_assert "BIND_SEND_INVITE_SA_HTTP must be 403 (#2934 gate still in force)"
  [ "$(tok "$green_log" BIND_SEND_INVITE_SA_CODE)" = "40301" ] || fail_assert "BIND_SEND_INVITE_SA_CODE must be 40301"
}

# ================================================================= r7 =======
run_r7() {
  provenance_head
  local report="$EVIDENCE_DIR/pre-ready-$ISSUE.json"
  local summary="$EVIDENCE_DIR/work-summary.md"
  local changed="tmp/changed-$ISSUE.txt"
  git diff --name-only "$BASE_SHA".."$FIX_SHA" | sed '/^$/d' >"$changed"
  if [ ! -f "$summary" ]; then
    fail_assert "work summary missing: $summary (write it before the gate)"
    return 1
  fi
  local gate_log="$WORK/r7-gate.log" gate_rc=0
  local plan_hash
  plan_hash="$(sha256sum "$EVIDENCE_DIR/plan.md" 2>/dev/null | awk '{print $1}')"
  say "PLAN_SHA256=$plan_hash"
  if [ "$DRY" = "1" ]; then
    say "DRY: $PRE_READY $ISSUE --summary-file $summary --changed-files $changed --affected-cmd ... --fix-commit $FIX_SHA --evidence-file $EVIDENCE_DIR/evidence.json --gate-adapter go --gate-lock-scope host --report $report"
  else
    bash "$PRE_READY" "$ISSUE" \
      --summary-file "$summary" \
      --changed-files "$changed" \
      --affected-cmd "cd backend && go test ./handlers -run '$HANDLERS_SEL_R1' -count=1" \
      --affected-cmd "cd backend && go test ./handlers -run '$HANDLERS_SEL_R2' -count=1" \
      --affected-cmd "cd backend && go test ./services -run '^(TestBulkImportIAMRole2540|TestWarningWebhookRouting)$' -count=1" \
      --affected-cmd "cd backend && go test ./database -run '^TestTenantIDP4Batch1' -count=1" \
      --fix-commit "$FIX_SHA" \
      --evidence-file "$EVIDENCE_DIR/evidence.json" \
      --gate-adapter go \
      --gate-lock-scope host \
      --report "$report" >"$gate_log" 2>&1
    gate_rc=$?
  fi
  say "PRE_READY_EXIT=$gate_rc"
  if [ -f "$report" ]; then
    say "PRE_READY_RESULT=$(jq -r '.overall // empty' "$report" 2>/dev/null)"
    say "PRE_READY_FAIL=$(jq -r '[.checks[]? | select(.status == "FAIL")] | length' "$report" 2>/dev/null)"
    local p
    for p in P12 P14 P15 P17 P19; do
      say "$p=$(jq -r --arg id "$p" '[.checks[]? | select(.id == $id)][0].status // "MISSING"' "$report" 2>/dev/null)"
    done
  else
    say "PRE_READY_RESULT=MISSING"
    say "PRE_READY_FAIL=MISSING"
  fi
  say "PRE_READY_LOG_TAIL_BEGIN"
  tail -25 "$gate_log" 2>/dev/null
  say "PRE_READY_LOG_TAIL_END"
  [ "$gate_rc" = "0" ] || fail_assert "pre-ready gate must exit 0 (got $gate_rc)"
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
  --dry-run)
    DRY=1
    say "DRY_RUN=1"
    for m in r1 r2 r3 r4 r5 r6; do
      say "----- $m -----"
      "run_$m"
    done
    exit 0
    ;;
esac

if [ "$RESULT_FAILED" = "0" ]; then
  verify_lib_finish "$ISSUE"
  exit $?
fi
verify_lib_result fail
exit 1
