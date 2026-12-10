#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3257.sh — evidence runner for #3257
#   IAM 关系角色（`user_org_relations.role`）只允许 OWNER / ADMIN / STAFF / member：
#   客户角色（`repair_technician` / `staff` / `merchant_staff` / `site_member` …）禁止写入，
#   写侧 fail-closed（不再静默降级），存量 5 行走 runbook 迁移（归 Ops Follow-up）。
#
# 用法：bash scripts/verify-3257.sh <r1..r6|selfcheck>
#   r1  docs/evidence/3257/R1-role-model.txt      白名单 4 值 / ToIAMRole 表 / Resolve 正负例
#   r2  docs/evidence/3257/R2-write-failclosed.txt 4 个写入口 fail-closed（非法零 HTTP）
#   r3  docs/evidence/3257/R3-callsite.txt         调用点收口（技师邀请 / 技师激活 / 中转回填）
#   r4  docs/evidence/3257/R4-scan.txt             只读巡检脚本（fixture 正负例）
#   r5  docs/evidence/3257/R5-docs-static.txt      文档口径同步 + 静态审计
#   r6  docs/evidence/3257/R6-build.txt            编译冒烟
#
# 约定（#3046 / #3257 D7）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3257（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁只包命令本身）。
#   * 回显全量套件被禁止（P20）：只跑 `-run` 定向用例。
#   * 合同对账是全套（r1..r6 产物齐备）后才全绿：首遍生成全部产物，第二遍全绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|selfcheck) ;;
  *)
    sed -n '3,27p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3257
OUT_DIR="$REPO/docs/evidence/$ISSUE"
FIXTURE_DIR="$OUT_DIR/fixture"
DOC="$REPO/docs/ops/user-cache-reconcile.md"
mkdir -p "$OUT_DIR" "$REPO/tmp"

if [ "$MODE" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3257}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3257}"
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3257}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

token_of() { # KEY
  grep -E "^$1=" "$LOG" | tail -1 | cut -d= -f2-
}

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# go_case <pkg> <run-regex> <raw-log> —— 定向用例（-v 以取 token），返回测试退出码
go_case() {
  local pkg=$1 pattern=$2 raw=$3
  ( cd "$REPO/backend" && heavy go test "$pkg" -count=1 -v -run "$pattern" ) > "$raw" 2>&1
}

finish() { # artifact-basename
  local art="$OUT_DIR/$1" body="$WORK/artifact.body" lib_rc=0 provline
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$body"
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" >> "$body" 2>&1
    lib_rc=$?
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$body"
    verify_lib_result fail >> "$body"
    lib_rc=1
  fi
  # 唯一写入口：先算好全部内容，最后一次覆盖写入（调用方若用 `> artifact 2>&1`
  # 重定向，本写入在其后且更晚，故最终内容 = $body）。
  cat "$body" > "$art"
  # 冻结 stdout/stderr：之后任何写入都会落回调用方重定向的同一文件起点并覆盖首行。
  exec 1>/dev/null 2>/dev/null
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    return 1
  fi
  return 0
}

case "$MODE" in

r1)
  raw="$WORK/r1.log"
  go_case ./services 'TestIAMRelationRolesWhitelist_3257$|TestToIAMRoleMapping_3257$|TestResolveIAMRelationRole_3257$|TestResolveIAMRelationRole_2690$|TestNormalizeIAMRelationRoleRemoved_2690$|TestToIAMRoleMapping2540$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R1_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "关系角色模型用例未通过（见 R1_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R1_TEST_EXIT 0
  expect_token WHITELIST_SIZE 4
  expect_token WHITELIST_TECH_WRITE_LEGAL 0
  expect_token WHITELIST_MEMBER_WRITE_LEGAL 1
  expect_token TO_IAM_ROLE_TECH_LEGAL 1
  expect_token TO_IAM_ROLE_TECH_STAFF 1
  expect_token TO_IAM_ROLE_TABLE_LEGAL 9
  expect_token TO_IAM_ROLE_UNKNOWN_EMPTY 1
  expect_token RESOLVE_CANONICAL_ACCEPT 4
  expect_token RESOLVE_ILLEGAL_REJECT 9
  finish "R1-role-model.txt" || exit 1
  ;;

r2)
  raw="$WORK/r2.log"
  go_case ./services 'TestIAMRoleWriteEntrypoints_3257$|TestIAMRoleWriteEntrypoints_2690$' "$raw"
  test_rc=$?
  grep -E '^[A-Z][A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R2_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "写入口 fail-closed 用例未通过（见 R2_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R2_TEST_EXIT 0
  expect_token ENTRYPOINTS 4
  expect_token LEGAL_ACCEPTED 16
  expect_token LEGAL_PAYLOAD_CANONICAL 16
  expect_token ILLEGAL_REJECTED 36
  expect_token ILLEGAL_HTTP_CALLS 0
  finish "R2-write-failclosed.txt" || exit 1
  ;;

r3)
  # ① 商户级技师邀请（bindInvitee）：关系角色必须 STAFF（技师身份只写 functional_roles）
  #    注：整用例运行（聚合断言假设 7 个邀请角色全部执行，不能只跑子用例）。
  raw_invite="$WORK/r3-invite.log"
  go_case ./handlers 'TestBindInvitee_NormalizesIAMRelationRole_2687$' "$raw_invite"
  invite_rc=$?
  note "R3_INVITE_EXIT=$invite_rc"
  grep -E '^BIND_(TOTAL|NON_WHITELIST)=' "$raw_invite" >> "$LOG" || true
  [ "$invite_rc" = "0" ] || { fail "技师邀请用例未通过（见 R3_INVITE_EXIT）"; tail -40 "$raw_invite" >> "$LOG"; }
  expect_token R3_INVITE_EXIT 0
  expect_token BIND_NON_WHITELIST 0

  # ② 技师激活（ActivateUser，users.role=repair_technician）——同样整用例运行。
  raw_act="$WORK/r3-activate.log"
  go_case ./handlers 'TestActivateUser2540_RoleMapping$' "$raw_act"
  act_rc=$?
  note "R3_ACTIVATE_EXIT=$act_rc"
  grep -E '^(ILLEGAL_ROLE_COUNT|ILLEGAL_TEMPLATE_COUNT|ROLE_TEMPLATE_MISMATCH|TECH_BIND_ROLE|TECH_ROLE_TEMPLATE)=' "$raw_act" >> "$LOG" || true
  [ "$act_rc" = "0" ] || { fail "技师激活用例未通过（见 R3_ACTIVATE_EXIT）"; tail -40 "$raw_act" >> "$LOG"; }
  expect_token R3_ACTIVATE_EXIT 0
  expect_token ILLEGAL_ROLE_COUNT 0

  # ③ 中转回填纯函数（本地角色 → 关系角色；无法映射即跳过）
  raw_transit="$WORK/r3-transit.log"
  go_case ./services 'TestTransitBackfillIAMRole_3257$' "$raw_transit"
  transit_rc=$?
  grep -E '^TRANSIT_[A-Z_]*=(-|[0-9]+)$' "$raw_transit" >> "$LOG" || true
  note "R3_TRANSIT_EXIT=$transit_rc"
  [ "$transit_rc" = "0" ] || { fail "中转回填用例未通过（见 R3_TRANSIT_EXIT）"; tail -40 "$raw_transit" >> "$LOG"; }
  expect_token R3_TRANSIT_EXIT 0

  # 两个 handler 行为用例各捕获一次真实 bind payload（只统计技师角色那两次）
  legal=0
  illegal=0
  while IFS= read -r flag; do
    case "$flag" in
      1) legal=$((legal + 1)) ;;
      0) illegal=$((illegal + 1)) ;;
    esac
  done < <(sed -n 's/^BIND_CASE=repair_technician bind=[^ ]* in_whitelist=\([01]\) .*/\1/p' "$raw_invite")
  if grep -qE '^TECH_BIND_ROLE=(OWNER|ADMIN|STAFF|member)$' "$raw_act"; then
    legal=$((legal + 1))
  elif grep -qE '^TECH_BIND_ROLE=' "$raw_act"; then
    illegal=$((illegal + 1))
  else
    fail "技师激活未捕获到 bind payload（缺 TECH_BIND_ROLE token）"
  fi
  note "CALLSITE_LEGAL_PAYLOADS=$legal"
  note "CALLSITE_ILLEGAL_PAYLOADS=$illegal"
  expect_token TRANSIT_BACKFILL_LEGAL 4
  expect_token TRANSIT_BACKFILL_SKIPPED 1
  expect_token CALLSITE_LEGAL_PAYLOADS 2
  expect_token CALLSITE_ILLEGAL_PAYLOADS 0
  finish "R3-callsite.txt" || exit 1
  ;;

r4)
  scan="./scripts/check-iam-relation-roles.sh"
  dirty_fixture="$FIXTURE_DIR/iam.tsv"
  clean_fixture="$FIXTURE_DIR/iam-clean.tsv"
  for f in "$dirty_fixture" "$clean_fixture"; do
    [ -r "$f" ] || { fail "fixture 缺失：$f"; }
  done

  note "=== dirty fixture（$dirty_fixture）==="
  dirty_out="$WORK/r4-dirty.log"
  bash "$scan" --iam-fixture "$dirty_fixture" > "$dirty_out" 2>&1
  dirty_rc=$?
  cat "$dirty_out" >> "$LOG"
  note "DIRTY_RC=$dirty_rc"

  note "=== dirty fixture + --expect-none ==="
  bash "$scan" --iam-fixture "$dirty_fixture" --expect-none > "$WORK/r4-dirty-expect.log" 2>&1
  dirty_expect_rc=$?
  note "DIRTY_EXPECT_RC=$dirty_expect_rc"

  note "=== clean fixture + --expect-none（$clean_fixture）==="
  clean_out="$WORK/r4-clean.log"
  bash "$scan" --iam-fixture "$clean_fixture" --expect-none > "$clean_out" 2>&1
  clean_expect_rc=$?
  cat "$clean_out" >> "$LOG"
  note "CLEAN_EXPECT_RC=$clean_expect_rc"

  dirty_active="$(sed -n 's/^ACTIVE_RELATION_ROWS=//p' "$dirty_out" | tail -1)"
  dirty_illegal="$(sed -n 's/^ILLEGAL_RELATION_ROLES=//p' "$dirty_out" | tail -1)"
  dirty_kinds="$(sed -n 's/^ILLEGAL_ROLE_KINDS=//p' "$dirty_out" | tail -1)"
  dirty_inactive="$(sed -n 's/^INACTIVE_IGNORED=//p' "$dirty_out" | tail -1)"
  dirty_writes="$(sed -n 's/^DB_WRITES=//p' "$dirty_out" | tail -1)"
  clean_illegal="$(sed -n 's/^ILLEGAL_RELATION_ROLES=//p' "$clean_out" | tail -1)"
  clean_writes="$(sed -n 's/^DB_WRITES=//p' "$clean_out" | tail -1)"

  note "DIRTY_ACTIVE_RELATION_ROWS=${dirty_active:-<missing>}"
  note "DIRTY_ILLEGAL_RELATION_ROLES=${dirty_illegal:-<missing>}"
  note "DIRTY_ROLE_KINDS=${dirty_kinds:-<missing>}"
  note "INACTIVE_IGNORED=${dirty_inactive:-<missing>}"
  note "DIRTY_EXPECT_RC=${dirty_expect_rc}"
  note "CLEAN_ILLEGAL_RELATION_ROLES=${clean_illegal:-<missing>}"
  note "CLEAN_EXPECT_RC=${clean_expect_rc}"
  note "DB_WRITES=${dirty_writes:-<missing>}"

  [ "$dirty_rc" = "0" ] || fail "dirty fixture 正常模式应 exit 0（实际 $dirty_rc）"
  [ "$dirty_writes" = "0" ] && [ "$clean_writes" = "0" ] || fail "巡检脚本必须零写入（DB_WRITES）"
  expect_token DIRTY_ACTIVE_RELATION_ROWS 9
  expect_token DIRTY_ILLEGAL_RELATION_ROLES 5
  expect_token DIRTY_ROLE_KINDS 2
  expect_token INACTIVE_IGNORED 1
  expect_token DIRTY_EXPECT_RC 1
  expect_token CLEAN_ILLEGAL_RELATION_ROLES 0
  expect_token CLEAN_EXPECT_RC 0
  expect_token DB_WRITES 0
  finish "R4-scan.txt" || exit 1
  ;;

r5)
  note "=== 静态清点 1：旧兜底函数调用点（非测试源码）==="
  normalize_left="$(grep -rn 'NormalizeIAMRelationRole(' backend --include='*.go' 2>/dev/null | grep -v '_test\.go' || true)"
  if [ -n "$normalize_left" ]; then
    printf '%s\n' "$normalize_left" >> "$LOG"
    normalize_count="$(printf '%s\n' "$normalize_left" | wc -l | tr -d ' ')"
  else
    normalize_count=0
  fi
  note "SCAN_NORMALIZE_LEFT=$normalize_count"

  note "=== 静态清点 2：legacy 关系角色只读引用（定义文件除外）==="
  legacy_refs="$(grep -rn 'IAMRoleRepairTechnician' backend --include='*.go' 2>/dev/null \
    | grep -v '_test\.go' | grep -v '^backend/services/role_templates.go:' || true)"
  if [ -n "$legacy_refs" ]; then
    printf '%s\n' "$legacy_refs" >> "$LOG"
    legacy_count="$(printf '%s\n' "$legacy_refs" | wc -l | tr -d ' ')"
  else
    legacy_count=0
  fi
  note "SCAN_LEGACY_READ_REFS=$legacy_count"

  note "=== 静态清点 3：写侧白名单内的技师常量（必须为 0）==="
  whitelist_tech="$(awk '/^var IAMRelationRoles = map\[string\]struct\{\}\{/,/^\}/' backend/services/role_templates.go \
    | grep -c 'IAMRoleRepairTechnician' || true)"
  whitelist_tech="$(printf '%s' "${whitelist_tech:-0}" | tr -dc '0-9')"
  note "SCAN_WHITELIST_TECH=${whitelist_tech:-0}"

  note "=== 静态清点 4：文档口径（§3.2 四值 + §3.3 runbook）==="
  doc_ok=0
  if [ -r "$DOC" ]; then
    has_whitelist=0
    has_tech_staff=0
    has_old_mapping=0
    grep -q 'OWNER` / `ADMIN` / `STAFF` / `member' "$DOC" && has_whitelist=1
    grep -q '| `repair_technician` | `STAFF`' "$DOC" && has_tech_staff=1
    grep -q '| `repair_technician` | `repair_technician` |' "$DOC" && has_old_mapping=1
    if [ "$has_whitelist" = "1" ] && [ "$has_tech_staff" = "1" ] && [ "$has_old_mapping" = "0" ]; then
      doc_ok=1
    fi
    note "DOC_WHITELIST_OK=$has_whitelist"
    note "DOC_TECH_STAFF_OK=$has_tech_staff"
    note "DOC_OLD_MAPPING_LEFT=$has_old_mapping"
    runbook_rows="$(awk '
      /^存量迁移表/ {inb=1; next}
      /^迁移后判据/ {inb=0}
      inb && /^\| [0-9]+ \|/ { n++ }
      END { print n+0 }' "$DOC")"
  else
    fail "文档缺失：$DOC"
    runbook_rows=0
  fi
  note "DOC_CALIBER_FILES=$doc_ok"
  note "DOC_RUNBOOK_ROWS=$runbook_rows"

  expect_token SCAN_NORMALIZE_LEFT 0
  expect_token SCAN_LEGACY_READ_REFS 1
  expect_token SCAN_WHITELIST_TECH 0
  expect_token DOC_CALIBER_FILES 1
  expect_token DOC_RUNBOOK_ROWS 5
  finish "R5-docs-static.txt" || exit 1
  ;;

r6)
  note "=== 编译冒烟：cd backend && go build ./... ==="
  build_raw="$WORK/r6-build.log"
  ( cd "$REPO/backend" && heavy go build ./... ) > "$build_raw" 2>&1
  build_rc=$?
  tail -20 "$build_raw" >> "$LOG"
  note "BUILD_RC=$build_rc"
  expect_token BUILD_RC 0
  finish "R6-build.txt" || exit 1
  ;;

esac

exec 1>/dev/null 2>/dev/null
exit 0
