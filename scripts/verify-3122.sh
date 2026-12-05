#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3122.sh — evidence runner for #3122
#   网点管理员「申请加入」→「添加成员」，申请表补齐完整员工信息（与商户创建表单一致），
#   审批通过即建号（商户管理员）。
#
# 用法：bash scripts/verify-3122.sh <r1|r2|r3|r4|r5|r6|r7>
#   r1  docs/evidence/3122/R1-apply-contract.txt
#       ApplySiteMembership 结构化契约（真实 gin 路由 + 测试库 + IAM 假服务器）
#       → APPLY_CREATE_CODE / APPLY_PAYLOAD_* / APPLY_MISSING_* / APPLY_BAD_ROLE
#         / APPLY_DUP_GLOBAL / APPLY_DUP_PENDING
#   r2  docs/evidence/3122/R2-approve-create.txt
#       ApproveInvite 审批即建号（初始密码 / 状态 / 并发抢占 / 失败回滚 / 存量兼容）
#       → APPROVE_CREATE_CODE … APPROVE_LEGACY_STATUS_OK
#   r3  docs/evidence/3122/R3-role-mirror.txt
#       addMembersCore 角色镜像（users.role/roles 与 site_members.role 同源）
#       → ROLE_MIRROR_PRIMARY_OK / ROLE_MIRROR_SITE_MEMBER_OK / ROLE_MIRROR_DEFAULT_OK
#   r4  docs/evidence/3122/R4-migration.txt
#       迁移 up/down + db.go 工件登记（静态断言）
#       → MIG_UP_EXISTS / MIG_DOWN_EXISTS / MIG_UP_ADD_COLUMNS / MIG_DOWN_DROP_COLUMNS
#         / MIG_ARTIFACT_REGISTERED
#   r5  docs/evidence/3122/R5-builder-entry.txt
#       前端结构化 payload + 入口文案（node --test 4 个用例文件 + 源码断言）
#       → APPLY_BUILDER_* / STAFF_ENTRY_*
#   r6  docs/evidence/3122/R6-ui-render.txt
#       两个弹窗的 headless Chromium 真实渲染（scripts/verify-3122-ui.mjs）
#       → UI_APPLY_* / UI_APPROVE_*
#   r7  docs/evidence/3122/R7-docs.txt
#       五份权威文档的口径同步（静态 grep 断言）
#       → DOC_UI_SECTION / DOC_API_APPLY_BODY / DOC_API_APPROVE_CREATE / DOC_CASES_O06
#         / DOC_CASES_ENTRY_LABEL / DOC_USER_MGMT_ENTRY_LABEL / DOC_LEGACY_APPLY_SAYS_INVITE
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance）、末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 每个模式自己写 `docs/evidence/3122/...txt`，调用方不需要重定向。
#   * `verify_lib_finish` 会按合同对账**全部** 7 行，因此首次运行（后续产物尚未落盘）
#     前几个模式会 `RESULT: FAIL`，属预期：r1→r7 落盘一遍后再跑一遍，以第二遍为准。
#   * 重命令（go build / go test / node --test / Chromium）经 host 锁
#     （~/.config/opencode/scripts/heavy-run.sh），锁只覆盖单条命令。
#   * 不跑全量 `go test ./...`（P20）：只跑本单定向用例。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *)
    sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3122
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
export FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-apply-contract.txt" ;;
  r2) OUT="$OUT_DIR/R2-approve-create.txt" ;;
  r3) OUT="$OUT_DIR/R3-role-mirror.txt" ;;
  r4) OUT="$OUT_DIR/R4-migration.txt" ;;
  r5) OUT="$OUT_DIR/R5-builder-entry.txt" ;;
  r6) OUT="$OUT_DIR/R6-ui-render.txt" ;;
  r7) OUT="$OUT_DIR/R7-docs.txt" ;;
esac

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <NAME> <file> [default] — last `NAME=<int>` line; `-` when absent (never 0,
# so a missing measurement can not masquerade as a green zero).
tok() {
  local name="$1" file="$2" fallback="${3:-}" value
  value="$(grep -oE "${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  if [ -z "$value" ]; then
    if [ -n "$fallback" ]; then printf '%s\n' "$fallback"; return 0; fi
    echo "MISSING_TOKEN:$name" >&2
    printf '%s\n' "-"
    return 0
  fi
  printf '%s\n' "$value"
}

# count_lines <file> — 0 when empty/absent
count_lines() {
  local n
  n="$(grep -c . "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# ---------------------------------------------------------------------------
# Go test environment: isolated test DB on the 15433 instance (never the dev DB).
# ---------------------------------------------------------------------------
go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="${TMPDIR:-$HOME/.cache/tmp}"
  mkdir -p "$GOCACHE" "$TMPDIR" 2>/dev/null || true
}

run_go_test() {
  local label="$1" pattern="$2" log="$3" rc
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  echo "## $label (go test ./handlers -run '$pattern')"
  grep -E "^(--- |ok |FAIL)|^ *member_invite_3122_test.go:.*=" "$log" | tail -40
  return "$rc"
}

# ---------------------------------------------------------------------------
# r1: ApplySiteMembership 结构化契约（含 4 个 40002 负例 + 2 个 40900 负例）
# ---------------------------------------------------------------------------
run_r1() {
  go_env
  run_go_test "apply contract" '^TestMemberInvite3122_ApplyContract$' "$WORK/r1.log"
  GO_EXIT=$?
  emit GO_TEST_EXIT "$GO_EXIT"
  local token
  for token in \
    APPLY_CREATE_CODE APPLY_PAYLOAD_NAME_OK APPLY_PAYLOAD_USERNAME_OK APPLY_PAYLOAD_POSITION_OK \
    APPLY_PAYLOAD_ROLE_OK APPLY_PAYLOAD_HAS_PASSWORD APPLY_MISSING_NAME APPLY_MISSING_USERNAME \
    APPLY_MISSING_PHONE APPLY_BAD_ROLE APPLY_DUP_GLOBAL APPLY_DUP_PENDING; do
    emit "$token" "$(tok "$token" "$WORK/r1.log")"
  done
  return 0
}

# ---------------------------------------------------------------------------
# r2: ApproveInvite 审批即建号（初始密码 / 并发 / 失败回滚 / 存量兼容）
# ---------------------------------------------------------------------------
run_r2() {
  go_env
  run_go_test "approve creates staff" '^TestMemberInvite3122_ApproveCreatesStaff$' "$WORK/r2.log"
  GO_EXIT=$?
  emit GO_TEST_EXIT "$GO_EXIT"
  local token
  for token in \
    APPROVE_CREATE_CODE APPROVE_STATUS_OK APPROVE_RESULT_USER_ID_OK APPROVE_INITIAL_PASSWORD_LEN \
    APPROVE_SITE_MEMBER_ROLE_OK APPROVE_MANUAL_PASSWORD APPROVE_NO_PASSWORD APPROVE_SECOND_APPROVE \
    APPROVE_FAIL_KEEPS_PENDING APPROVE_LEGACY_STATUS_OK; do
    emit "$token" "$(tok "$token" "$WORK/r2.log")"
  done
  return 0
}

# ---------------------------------------------------------------------------
# r3: 角色镜像（users.role/roles 与 site_members.role 同源派生）
# ---------------------------------------------------------------------------
run_r3() {
  go_env
  run_go_test "role mirror" '^TestAddMember3122_RoleMirror$' "$WORK/r3.log"
  GO_EXIT=$?
  emit GO_TEST_EXIT "$GO_EXIT"
  local token
  for token in ROLE_MIRROR_PRIMARY_OK ROLE_MIRROR_SITE_MEMBER_OK ROLE_MIRROR_DEFAULT_OK; do
    emit "$token" "$(tok "$token" "$WORK/r3.log")"
  done
  return 0
}

# ---------------------------------------------------------------------------
# r4: 迁移 up/down + db.go 工件登记
# ---------------------------------------------------------------------------
run_r4() {
  local up down version
  version=20261205001
  up="$(git ls-files "backend/database/migrations/${version}_*3122.up.sql")"
  down="$(git ls-files "backend/database/migrations/${version}_*3122.down.sql")"

  local up_exists=0 down_exists=0 up_cols=0 down_cols=0 artifacts=0
  if [ -n "$up" ] && [ -s "$up" ]; then
    up_exists=1
    up_cols="$(grep -ciE 'ADD COLUMN (IF NOT EXISTS )?(request_payload|result_user_id)' "$up")"
  fi
  if [ -n "$down" ] && [ -s "$down" ]; then
    down_exists=1
    down_cols="$(grep -ciE 'DROP COLUMN (IF EXISTS )?(request_payload|result_user_id)' "$down")"
  fi
  artifacts="$(grep -c "version: *${version}\|${version}," backend/database/db.go 2>/dev/null || true)"
  [ -n "$artifacts" ] || artifacts=0

  echo "## migration artifacts"
  echo "UP=$up"
  echo "DOWN=$down"
  grep -nE 'ADD COLUMN' "$up" 2>/dev/null || true
  grep -nE 'DROP COLUMN' "$down" 2>/dev/null || true
  grep -nE "request_payload|result_user_id" backend/database/db.go | head -10

  emit MIG_UP_EXISTS "$up_exists"
  emit MIG_DOWN_EXISTS "$down_exists"
  emit MIG_UP_ADD_COLUMNS "$up_cols"
  emit MIG_DOWN_DROP_COLUMNS "$down_cols"
  emit MIG_ARTIFACT_REGISTERED "$artifacts"
  return 0
}

# ---------------------------------------------------------------------------
# r5: 前端结构化 payload（4 个 node --test 用例文件）+ 入口文案源码断言
# ---------------------------------------------------------------------------
run_r5() {
  local node_log="$WORK/node.log"
  (
    cd "$REPO" || exit 2
    heavy node --test \
      frontend-pc/tests/siteMemberApply-3122.test.mjs \
      frontend-pc/tests/siteMemberEntry.test.mjs \
      frontend-pc/tests/siteMemberApply-2939.test.mjs \
      frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs
  ) > "$node_log" 2>&1
  NODE_EXIT=$?
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$node_log" > "$node_log.clean"
  echo "## node --test (4 files)"
  grep -E "APPLY_BUILDER_|^# (pass|fail)|^not ok" "$node_log.clean" | tail -20
  emit NODE_TEST_EXIT "$NODE_EXIT"

  local token
  for token in \
    APPLY_BUILDER_FIELDS APPLY_BUILDER_OPTIONAL_OMITTED APPLY_BUILDER_IDENTIFIER \
    APPLY_BUILDER_TRIM APPLY_BUILDER_DEFAULT_ROLE_OK; do
    emit "$token" "$(tok "$token" "$node_log.clean")"
  done

  # 入口文案：StaffManagement.jsx 必须是「添加成员」，且旧文案 0 处。
  local staff="frontend-pc/src/pages/StaffManagement.jsx"
  local entry_label old_label
  entry_label="$(grep -c '添加成员' "$staff" 2>/dev/null || true)"
  old_label="$(grep -c '申请加入' "$staff" 2>/dev/null || true)"
  [ -n "$entry_label" ] || entry_label=0
  [ -n "$old_label" ] || old_label=0
  echo "## entry label (${staff})"
  echo "STAFF_ENTRY_LABEL_HITS=$entry_label"
  echo "STAFF_ENTRY_OLD_LABEL_HITS=$old_label"
  emit STAFF_ENTRY_ADD_MEMBER_LABEL "$([ "$entry_label" -gt 0 ] && echo 1 || echo 0)"
  emit STAFF_ENTRY_OLD_LABEL "$old_label"
  return 0
}

# ---------------------------------------------------------------------------
# r6: 弹窗真实渲染（headless Chromium；Chromium 缺失 → FAIL，不 SKIP）
# ---------------------------------------------------------------------------
run_r6() {
  if ! command -v node >/dev/null 2>&1; then
    echo "MISSING_INFRA: node not found"
    emit UI_RENDER_EXIT 1
  else
    heavy node "$REPO/scripts/verify-3122-ui.mjs" > "$WORK/ui.log" 2>&1
    UI_EXIT=$?
    echo "## node scripts/verify-3122-ui.mjs"
    grep -E "^UI_|^## UI_|CHROMIUM_NOT_FOUND" "$WORK/ui.log" | tail -20
    emit UI_RENDER_EXIT "$UI_EXIT"
  fi
  local token
  for token in \
    UI_APPLY_TITLE_OK UI_APPLY_OLD_TITLE UI_APPLY_FIELD_LABELS UI_APPLY_PHOTO_LABEL UI_APPLY_HINT \
    UI_APPROVE_PREFILL UI_APPROVE_PASSWORD_MODES UI_APPROVE_OK_TEXT_OK; do
    emit "$token" "$(tok "$token" "$WORK/ui.log")"
  done
  return 0
}

# ---------------------------------------------------------------------------
# r7: 五份权威文档口径同步
# ---------------------------------------------------------------------------
run_r7() {
  local ui="docs/spec/ui/ui.md" api="docs/spec/api/api.md"
  local org="docs/cases/organization.md" cases="docs/cases/cases.md" um="docs/cases/user-management.md"

  echo "## ui.md §3.31"
  grep -n '3.31 人员创建/邀请与重置入口' "$ui" | head -2
  grep -n '根据规定，您不能直接创建成员' "$ui" | head -2
  grep -n '审批通过即建号' "$ui" | head -2

  doc_ui_section=0
  if grep -q '3.31 人员创建/邀请与重置入口' "$ui" \
     && grep -q '添加成员' "$ui" \
     && grep -q '根据规定，您不能直接创建成员' "$ui" \
     && grep -q '审批通过即建号' "$ui"; then
    doc_ui_section=1
  fi

  echo "## api.md apply/approve"
  grep -n 'name, username, email?, phone, position?, bio?, role, note?' "$api" | head -3
  grep -n '审批即建号' "$api" | head -2

  doc_api_apply=0
  if grep -q 'name, username, email?, phone, position?, bio?, role, note?' "$api" \
     && grep -q 'staff_invites.request_payload' "$api" \
     && grep -q '40900' "$api"; then
    doc_api_apply=1
  fi

  doc_api_approve=0
  if grep -q '审批即建号' "$api" && grep -q 'addMembersCore' "$api" && grep -q '40910' "$api"; then
    doc_api_approve=1
  fi

  echo "## organization.md O-06"
  grep -n '审批即建号' "$org" | head -2
  doc_o06=0
  if grep -q '审批即建号' "$org" && grep -q '添加成员' "$org" && grep -q 'request_payload' "$org"; then
    doc_o06=1
  fi

  echo "## cases.md / user-management.md entry label"
  grep -n '添加成员' "$cases" | head -2
  grep -n '添加成员' "$um" | head -2
  doc_cases_entry=0
  if grep -q '添加成员' "$cases" && ! grep -q '「申请加入」' "$cases"; then
    doc_cases_entry=1
  fi
  doc_um_entry=0
  if grep -q '添加成员' "$um" && ! grep -q '「申请加入」' "$um"; then
    doc_um_entry=1
  fi

  # 负例：不得残留「审批 = 邀请」这条被推翻的旧断言（存量申请分支另述）。
  legacy=0
  for f in "$ui" "$api" "$org" "$cases" "$um"; do
    n="$(grep -c '审批 = 邀请' "$f" 2>/dev/null || true)"
    legacy=$((legacy + ${n:-0}))
  done
  echo "DOC_LEGACY_HITS=$legacy"

  emit DOC_UI_SECTION "$doc_ui_section"
  emit DOC_API_APPLY_BODY "$doc_api_apply"
  emit DOC_API_APPROVE_CREATE "$doc_api_approve"
  emit DOC_CASES_O06 "$doc_o06"
  emit DOC_CASES_ENTRY_LABEL "$doc_cases_entry"
  emit DOC_USER_MGMT_ENTRY_LABEL "$doc_um_entry"
  emit DOC_LEGACY_APPLY_SAYS_INVITE "$legacy"
  return 0
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
run_mode() {
  local rc=0
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_r1 || rc=$? ;;
    r2) run_r2 || rc=$? ;;
    r3) run_r3 || rc=$? ;;
    r4) run_r4 || rc=$? ;;
    r5) run_r5 || rc=$? ;;
    r6) run_r6 || rc=$? ;;
    r7) run_r7 || rc=$? ;;
  esac
  if [ "$rc" -ne 0 ]; then
    echo "MODE_FAILED=$MODE rc=$rc" >&2
    verify_lib_result fail
    return 1
  fi
  verify_lib_finish "$ISSUE"
}

run_mode 2>&1 | tee "$OUT"
exit "${PIPESTATUS[0]}"
