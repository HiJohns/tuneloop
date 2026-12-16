#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3257.sh — evidence runner for #3257
#   IAM 关系角色（`user_org_relations.role`）只允许 OWNER / ADMIN / STAFF / member：
#   客户角色（`repair_technician` / `staff` / `merchant_staff` / `site_member` …）禁止写入，
#   写侧 fail-closed（不再静默降级），存量 5 行走 runbook 迁移（归 Ops Follow-up）。
#
# 用法：bash scripts/verify-3257.sh <r1..r10|selfcheck>
#   r1  docs/evidence/3257/R1-role-model.txt      白名单 4 值 / ToIAMRole 表 / Resolve 正负例
#   r2  docs/evidence/3257/R2-write-failclosed.txt 4 个写入口 fail-closed（非法零 HTTP）
#   r3  docs/evidence/3257/R3-callsite.txt         调用点收口（邀请 / 激活 / 改角色 / CSV / 回填）
#   r4  docs/evidence/3257/R4-scan.txt             只读巡检脚本（fixture 正负例 + 技师 member 指标）
#   r5  docs/evidence/3257/R5-docs-static.txt      文档口径同步 + 静态审计（含 VCS 冲突标记=0）
#   r6  docs/evidence/3257/R6-build.txt            编译冒烟
#   r7  docs/evidence/3257/R7-predicate-fn.txt     技师判定入口按功能角色（D-12）
#   r8  docs/evidence/3257/R8-post-migration-scope.txt 迁移后可见范围 / 接管受理不回退
#   r9  docs/evidence/3257/R9-migration-idempotency.txt 迁移 API 幂等（D-15）
#   r10 docs/evidence/3257/R10-reconcile-regression.txt 对账回归（迁移后形态）
#
# 约定（#3046 / #3257 D7）：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，末行 `RESULT: PASS|FAIL`；
#     任一断言失败 → RESULT: FAIL 且 exit 1。
#   * source scripts/verify-lib.sh；首行 verify_lib_provenance、末行 verify_lib_finish 对账。
#   * 测试库默认一次性实例 127.0.0.1:15433 / tuneloop_test_3257（不碰开发库）。
#   * 重命令经 ~/.config/opencode/scripts/heavy-run.sh（host 锁只包命令本身）。
#   * 回显全量套件被禁止（P20）：只跑 `-run` 定向用例。
#   * 合同对账是全套（r1..r10 产物齐备）后才全绿：首遍生成全部产物，第二遍全绿。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="b594c3f0d0b074c8097c8fd2310b24c51f793e2b"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|selfcheck) ;;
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
# 注意：**不导出** IAM_NAMESPACE / IAM_SECRET。`services.NewIAMClientWithCredentials`
# 的 namespace 取自 `IAM_NAMESPACE` 环境变量（不是入参），导出后会改写可见范围用例的
# 假 IAM 路径（/api/v1/namespaces/test-ns → 404），使历史 #2849 证据口径失真。
# handlers / services 包各自的 TestMain 或 t.Setenv 负责提供凭据。
# 构建缓存放用户家目录：部分机器 /tmp 是带配额的 tmpfs，Go 链接期会写爆。
export TMPDIR="${TMPDIR:-$HOME/.cache/tuneloop-test-3257}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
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

  # ④ 管理员改角色（PUT /users/:id，2375 R6）：repair_technician → STAFF（D-2 断言翻转）。
  raw_assign="$WORK/r3-assign.log"
  go_case ./handlers 'TestUpdateUserRoleIAMPayload_2375$' "$raw_assign"
  assign_rc=$?
  note "ROLE_ASSIGN_EXIT=$assign_rc"
  grep -E '^ROLE_ASSIGN_[A-Z_]*=(-|[A-Za-z0-9_]+)$' "$raw_assign" >> "$LOG" || true
  [ "$assign_rc" = "0" ] || { fail "管理员改角色用例未通过（见 ROLE_ASSIGN_EXIT）"; tail -40 "$raw_assign" >> "$LOG"; }
  expect_token ROLE_ASSIGN_EXIT 0
  expect_token ROLE_ASSIGN_TECH_ROLE_IS_STAFF 1

  # ⑤ CSV 批量导入（2540）：bind payload 只允许 4 值规范关系角色；legacy 空角色 → STAFF。
  raw_bulk="$WORK/r3-bulk.log"
  go_case ./services 'TestBulkImportIAMRole2540$' "$raw_bulk"
  bulk_rc=$?
  note "BULK_IMPORT_EXIT=$bulk_rc"
  bulk_illegal="$(sed -n 's/^BUSINESS_ROLE_AS_IAM=//p' "$raw_bulk" | tail -1)"
  bulk_legacy="$(sed -n 's/^LEGACY_BIND_ROLE=//p' "$raw_bulk" | tail -1)"
  if [ -z "$bulk_illegal" ]; then
    fail "CSV 导入未产出 BUSINESS_ROLE_AS_IAM token"
    bulk_illegal="<missing>"
  fi
  legacy_is_staff=0
  [ "$bulk_legacy" = "STAFF" ] && legacy_is_staff=1
  note "BULK_IMPORT_BUSINESS_ROLE_AS_IAM=$bulk_illegal"
  note "BULK_IMPORT_LEGACY_IS_STAFF=$legacy_is_staff"
  [ "$bulk_rc" = "0" ] || { fail "CSV 导入用例未通过（见 BULK_IMPORT_EXIT）"; tail -40 "$raw_bulk" >> "$LOG"; }
  expect_token BULK_IMPORT_EXIT 0
  expect_token BULK_IMPORT_BUSINESS_ROLE_AS_IAM 0
  expect_token BULK_IMPORT_LEGACY_IS_STAFF 1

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

  # #3257 D-11：技师关系角色必须是 STAFF；「member + fn 技师」必须被 --expect-none 拦下。
  tech_member_fixture="$FIXTURE_DIR/iam-tech-member.tsv"
  [ -r "$tech_member_fixture" ] || fail "fixture 缺失：$tech_member_fixture"
  techmember_out="$WORK/r4-techmember.log"
  bash "$scan" --iam-fixture "$tech_member_fixture" --expect-none > "$techmember_out" 2>&1
  techmember_expect_rc=$?
  # 不整段拼接：该 fixture 没有 inactive 行，拼接会覆盖 INACTIVE_IGNORED 的期望值
  # （合同 token 要求全文唯一取值）。只落本行派生 token。
  note "TECHMEMBER_EXPECT_RC=$techmember_expect_rc"

  dirty_active="$(sed -n 's/^ACTIVE_RELATION_ROWS=//p' "$dirty_out" | tail -1)"
  dirty_illegal="$(sed -n 's/^ILLEGAL_RELATION_ROLES=//p' "$dirty_out" | tail -1)"
  dirty_kinds="$(sed -n 's/^ILLEGAL_ROLE_KINDS=//p' "$dirty_out" | tail -1)"
  dirty_inactive="$(sed -n 's/^INACTIVE_IGNORED=//p' "$dirty_out" | tail -1)"
  dirty_writes="$(sed -n 's/^DB_WRITES=//p' "$dirty_out" | tail -1)"
  clean_illegal="$(sed -n 's/^ILLEGAL_RELATION_ROLES=//p' "$clean_out" | tail -1)"
  clean_writes="$(sed -n 's/^DB_WRITES=//p' "$clean_out" | tail -1)"

  dirty_tech_member="$(sed -n 's/^TECH_MEMBER_RELATIONS=//p' "$dirty_out" | tail -1)"
  clean_tech_member="$(sed -n 's/^TECH_MEMBER_RELATIONS=//p' "$clean_out" | tail -1)"
  techmember_tech_member="$(sed -n 's/^TECH_MEMBER_RELATIONS=//p' "$techmember_out" | tail -1)"

  note "DIRTY_ACTIVE_RELATION_ROWS=${dirty_active:-<missing>}"
  note "DIRTY_ILLEGAL_RELATION_ROLES=${dirty_illegal:-<missing>}"
  note "DIRTY_ROLE_KINDS=${dirty_kinds:-<missing>}"
  note "DIRTY_TECH_MEMBER=${dirty_tech_member:-<missing>}"
  note "INACTIVE_IGNORED=${dirty_inactive:-<missing>}"
  note "DIRTY_EXPECT_RC=${dirty_expect_rc}"
  note "CLEAN_ILLEGAL_RELATION_ROLES=${clean_illegal:-<missing>}"
  note "CLEAN_TECH_MEMBER=${clean_tech_member:-<missing>}"
  note "CLEAN_EXPECT_RC=${clean_expect_rc}"
  note "TECHMEMBER_TECH_MEMBER=${techmember_tech_member:-<missing>}"
  note "DB_WRITES=${dirty_writes:-<missing>}"

  [ "$dirty_rc" = "0" ] || fail "dirty fixture 正常模式应 exit 0（实际 $dirty_rc）"
  [ "$dirty_writes" = "0" ] && [ "$clean_writes" = "0" ] || fail "巡检脚本必须零写入（DB_WRITES）"
  expect_token DIRTY_ACTIVE_RELATION_ROWS 9
  expect_token DIRTY_ILLEGAL_RELATION_ROLES 5
  expect_token DIRTY_ROLE_KINDS 2
  expect_token DIRTY_TECH_MEMBER 0
  expect_token INACTIVE_IGNORED 1
  expect_token DIRTY_EXPECT_RC 1
  expect_token CLEAN_ILLEGAL_RELATION_ROLES 0
  expect_token CLEAN_TECH_MEMBER 0
  expect_token CLEAN_EXPECT_RC 0
  expect_token TECHMEMBER_TECH_MEMBER 1
  expect_token TECHMEMBER_EXPECT_RC 1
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
  note "=== 静态清点 5：注释里的已删除函数引用（必须为 0）==="
  stale_comment_refs="$(grep -rn 'NormalizeIAMRelationRole' backend --include='*.go' 2>/dev/null \
    | grep -v '_test\.go' || true)"
  if [ -n "$stale_comment_refs" ]; then
    printf '%s\n' "$stale_comment_refs" >> "$LOG"
    stale_comment_count="$(printf '%s\n' "$stale_comment_refs" | wc -l | tr -d ' ')"
  else
    stale_comment_count=0
  fi
  note "SCAN_STALE_COMMENT_REFS=$stale_comment_count"

  note "=== 静态清点 6：技师判定注释仍写关系角色（必须为 0）==="
  # D-12：technician_scope.go / middleware/iam.go 的谓词注释必须写 fn，不得再写
  # 「role=repair_technician」这类关系角色口径。
  stale_predicate="$(grep -n 'role=repair_technician\|relation role=repair_technician' \
    backend/services/technician_scope.go backend/middleware/iam.go 2>/dev/null || true)"
  if [ -n "$stale_predicate" ]; then
    printf '%s\n' "$stale_predicate" >> "$LOG"
    stale_predicate_count="$(printf '%s\n' "$stale_predicate" | wc -l | tr -d ' ')"
  else
    stale_predicate_count=0
  fi
  note "SCAN_STALE_PREDICATE_COMMENT=$stale_predicate_count"

  note "=== 静态清点 7：仓库内 VCS 冲突标记（必须为 0）==="
  # 审计 Round 1 Bug 1：merge 6a508e369 在 §3.2 残留 `>>>>>>> origin/develop`，而清点 1-6
  # 只判内容关键字 → 证据全绿但交付文档已脏。冲突标记命中即判红。
  conflict_markers="$(git grep -nE '^(<<<<<<< |=======$|>>>>>>> )' -- docs scripts backend 2>/dev/null || true)"
  if [ -n "$conflict_markers" ]; then
    printf '%s\n' "$conflict_markers" >> "$LOG"
    conflict_marker_count="$(printf '%s\n' "$conflict_markers" | wc -l | tr -d ' ')"
  else
    conflict_marker_count=0
  fi
  note "SCAN_CONFLICT_MARKERS=$conflict_marker_count"

  doc_target=0
  if [ -r "$DOC" ] && grep -q '技师是 `STAFF` + fn' "$DOC"; then
    doc_target=1
  fi
  note "DOC_TECH_STAFF_TARGET=$doc_target"
  note "DOC_CALIBER_FILES=$doc_ok"
  note "DOC_RUNBOOK_ROWS=$runbook_rows"

  expect_token SCAN_NORMALIZE_LEFT 0
  expect_token SCAN_STALE_COMMENT_REFS 0
  expect_token SCAN_STALE_PREDICATE_COMMENT 0
  expect_token SCAN_CONFLICT_MARKERS 0
  expect_token SCAN_LEGACY_READ_REFS 1
  expect_token SCAN_WHITELIST_TECH 0
  expect_token DOC_CALIBER_FILES 1
  expect_token DOC_RUNBOOK_ROWS 5
  expect_token DOC_TECH_STAFF_TARGET 1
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

r7)
  # D-12：技师判定入口只看功能角色（关系角色已迁移为 STAFF）。
  raw="$WORK/r7.log"
  go_case ./services '^(TestTechnicianScope2849|TestTechnicianScopeFn3257)$' "$raw"
  test_rc=$?
  grep -E '^(FN_[A-Z0-9_]*|SCOPE_CASES|SCOPE_MISMATCH)=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R7_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "技师 fn 谓词用例未通过（见 R7_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R7_TEST_EXIT 0
  expect_token FN_TECH_CASES 4
  expect_token FN_TECH_MISMATCH 0
  expect_token FN_MERCHANT_TECH_TRUE 1
  expect_token FN_RELATION_ONLY_FALSE 1
  expect_token FN_SITE_TECH_FALSE 1
  expect_token FN_EMPTY_FN_FALSE 1
  # 回归：既有 8 例矩阵不变（D-16：token 值保持）
  expect_token SCOPE_CASES 8
  expect_token SCOPE_MISMATCH 0
  finish "R7-predicate-fn.txt" || exit 1
  ;;

r8)
  # 迁移后形态：关系 STAFF + fn 技师仍覆盖商户子树、仍可跨网点接管/受理。
  vis_raw="$WORK/r8-vis.log"
  go_case ./middleware '^(TestVisibleOrgIDsTechnicianFn3257|TestVisibleOrgIDs2849)$' "$vis_raw"
  vis_rc=$?
  grep -E '^(FN_VIS_[A-Z0-9_]*|VIS_MISMATCH)=(-|[0-9]+)$' "$vis_raw" >> "$LOG" || true
  note "R8_VIS_EXIT=$vis_rc"
  [ "$vis_rc" = "0" ] || { fail "迁移后可见范围用例未通过（见 R8_VIS_EXIT）"; tail -40 "$vis_raw" >> "$LOG"; }
  expect_token R8_VIS_EXIT 0
  expect_token FN_VIS_MERCHANT_TECH_ORGS 4
  expect_token FN_VIS_CROSS_MERCHANT 0
  expect_token FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER 1
  expect_token FN_VIS_MISMATCH 0

  handler_raw="$WORK/r8-handler.log"
  go_case ./handlers '^TestMerchantTechnicianFn3257$' "$handler_raw"
  handler_rc=$?
  grep -E '^FN_TECH_[A-Z0-9_]*=(-|[0-9]+)$' "$handler_raw" >> "$LOG" || true
  note "R8_HANDLER_EXIT=$handler_rc"
  [ "$handler_rc" = "0" ] || { fail "迁移后接管/受理用例未通过（见 R8_HANDLER_EXIT）"; tail -40 "$handler_raw" >> "$LOG"; }
  expect_token R8_HANDLER_EXIT 0
  expect_token FN_TECH_TAKEOVER_SAME_MERCHANT_ALLOW 1
  expect_token FN_TECH_TAKEOVER_CROSS_MERCHANT_DENY 1
  expect_token FN_TECH_ACCEPT_CROSS_MERCHANT_DENY 1
  expect_token FN_TECH_LEGACY_SITE_ALLOW 1
  expect_token FN_TECH_MISMATCH 0
  finish "R8-post-migration-scope.txt" || exit 1
  ;;

r9)
  raw="$WORK/r9.log"
  go_case ./handlers '^TestSetUserRoleMigrationIdempotent3257$' "$raw"
  test_rc=$?
  grep -E '^MIGRATION_[A-Z0-9_]*=(-|[0-9]+)$' "$raw" >> "$LOG" || true
  note "R9_TEST_EXIT=$test_rc"
  [ "$test_rc" = "0" ] || { fail "迁移 API 幂等用例未通过（见 R9_TEST_EXIT）"; tail -40 "$raw" >> "$LOG"; }
  expect_token R9_TEST_EXIT 0
  expect_token MIGRATION_IDEMPOTENT_PUTS 2
  expect_token MIGRATION_FINAL_RELATION_ROLE_IS_STAFF 1
  expect_token MIGRATION_DUPLICATE_RELATIONS 0
  expect_token MIGRATION_FAILED_CALLS 0
  expect_token MIGRATION_MISMATCH 0
  finish "R9-migration-idempotency.txt" || exit 1
  ;;

r10)
  # 迁移后形态对账：关系 STAFF + fn 技师的本地 repair_technician 不报差异；负例必须报。
  clean_iam="$FIXTURE_DIR/iam-clean.tsv"
  local_tsv="$FIXTURE_DIR/post-migration-local.tsv"
  for f in "$clean_iam" "$local_tsv"; do
    [ -r "$f" ] || fail "fixture 缺失：$f"
  done

  pos_out="$WORK/r10-positive.log"
  bash ./scripts/reconcile-user-cache.sh --iam-fixture "$clean_iam" --local-fixture "$local_tsv" > "$pos_out" 2>&1
  pos_rc=$?
  cat "$pos_out" >> "$LOG"
  note "RECONCILE_EXIT=$pos_rc"

  tok_of() { sed -n "s/^$1=//p" "$2" | tail -1; }
  note "RECONCILE_TENANT_MISMATCH=$(tok_of TENANT_MISMATCH "$pos_out")"
  note "RECONCILE_ORG_MISMATCH=$(tok_of ORG_MISMATCH "$pos_out")"
  note "RECONCILE_NIL_UUID=$(tok_of NIL_UUID "$pos_out")"
  note "RECONCILE_ROLE_MISMATCH=$(tok_of ROLE_MISMATCH "$pos_out")"
  note "RECONCILE_ROLE_UNVERIFIED=$(tok_of ROLE_UNVERIFIED "$pos_out")"
  note "RECONCILE_DB_WRITES=$(tok_of DB_WRITES "$pos_out")"

  # 负例：把本地 u-owner-0001 的角色改成 site_admin（merchant:OWNER 允许集只有 merchant_admin）。
  neg_local="$WORK/r10-neg-local.tsv"
  awk 'BEGIN{FS=OFS="\t"} $1=="u-owner-0001" {$5="site_admin"} {print}' "$local_tsv" > "$neg_local"
  neg_out="$WORK/r10-negative.log"
  bash ./scripts/reconcile-user-cache.sh --iam-fixture "$clean_iam" --local-fixture "$neg_local" > "$neg_out" 2>&1
  note "RECONCILE_NEG_ROLE_MISMATCH=$(tok_of ROLE_MISMATCH "$neg_out")"

  [ "$pos_rc" = "0" ] || fail "对账正例应 exit 0（实际 $pos_rc）"
  expect_token RECONCILE_EXIT 0
  expect_token RECONCILE_ROLE_MISMATCH 0
  expect_token RECONCILE_TENANT_MISMATCH 0
  expect_token RECONCILE_ORG_MISMATCH 0
  expect_token RECONCILE_NIL_UUID 0
  expect_token RECONCILE_ROLE_UNVERIFIED 0
  expect_token RECONCILE_DB_WRITES 0
  expect_token RECONCILE_NEG_ROLE_MISMATCH 1
  finish "R10-reconcile-regression.txt" || exit 1
  ;;

esac

exec 1>/dev/null 2>/dev/null
exit 0
