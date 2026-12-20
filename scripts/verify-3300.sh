#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3300.sh — 证据执行器（#3300 / #3297 S2 组织昵称写侧）
#
# 用法：bash scripts/verify-3300.sh <r1|r2|r3|r4>   # 产物写到 stdout
#   bash scripts/verify-3300.sh r1 > docs/evidence/3300/R1-create-initial-nickname.txt 2>&1
#
#   r1  建员工同一事务写组织昵称初值（正常 / 65 rune 截断 / 触发器回滚）
#   r2  合并转移组织昵称（授权迁移+重放幂等 / 回退 users.name / 覆盖 / 未授权 / shadow 不复制姓名）
#   r3  组合链路：建员工 → 合并 → S1 解析器（staff=管理员设定名 / customer=个人资料不变）
#   r4  文档口径静态锚点（api.md 合并步骤 + details 键；cases 语义表）+ 端点核对
#
# 验收 token 的唯一来源是 plan 的 `## Evidence Contract`；脚本 `. verify-lib.sh`，
# 产物首行 provenance、末行 RESULT（verify_lib_finish 自动对账整张合同）。
# 对账需两遍：首遍兄弟产物未齐时先红，四模式各跑两遍后全部 `RESULT: PASS`。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$ROOT/scripts/go-test-guard.sh"

ISSUE=3300
MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "usage: bash scripts/verify-3300.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

# 本机 /tmp 是受限 tmpfs（usrquota）：Go 临时目录一律放 home 侧缓存。
GO_TMP="${TMPDIR_3300:-$HOME/.cache/tuneloop-build-$ISSUE}"
mkdir -p "$GO_TMP" || exit 2
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"
export PATH="${PATH_3300:-/usr/local/go/bin:$PATH}"

# 真实 PG 夹具；缺库必须红，不得 SKIP。
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3300}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
unset TUNELOOP_TEST_ALLOW_SKIP

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

run_heavy() { # <dir> <cmd...>
  local dir="$1"
  shift
  if [ -x "$HEAVY_RUN" ]; then
    ( cd "$dir" && "$HEAVY_RUN" --scope host -- "$@" )
  else
    ( cd "$dir" && "$@" )
  fi
}

emit() { verify_lib_emit "$1"; }

tok() { # <log> <NAME>
  local v
  v="$(grep -oE "$2=[0-9]+" "$1" 2>/dev/null | tail -1 | cut -d= -f2)"
  printf '%s\n' "${v:--}"
}

to01() {
  if [ "${1:-0}" = "0" ] || [ -z "${1:-}" ]; then printf '0\n'; else printf '1\n'; fi
}

count_passed() {
  grep -cE '^--- PASS: ' "$1" 2>/dev/null || true
}

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

# ---------------------------------------------------------------------------
# R1：建员工写组织昵称初值（同一事务）
# ---------------------------------------------------------------------------
row_r1() {
  local log="$ROOT/tmp/verify-$ISSUE-r1.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./handlers \
    -run '^(TestCreateStaffOrgNicknameInitial3300|TestCreateStaffOrgNicknameLongName3300|TestCreateStaffOrgNicknameRollback3300)$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 建员工写组织昵称初值（POST /api/users，真实 PG；rc test=$test_rc）"
  emit "R1_PROFILE_NICKNAME_IS_ADMIN=$(tok "$log" R1_PROFILE_NICKNAME_IS_ADMIN)"
  emit "R1_PROFILE_TENANT_IS_USER_TENANT=$(tok "$log" R1_PROFILE_TENANT_IS_USER_TENANT)"
  emit "R1_PROFILE_ROWS=$(tok "$log" R1_PROFILE_ROWS)"
  emit "R1_USERS_NICKNAME_NOT_WRITTEN=$(tok "$log" R1_USERS_NICKNAME_NOT_WRITTEN)"
  emit "R1_LONG_NAME_TRUNCATED_64=$(tok "$log" R1_LONG_NAME_TRUNCATED_64)"
  emit "R1_LONG_NAME_ACCOUNT_CREATED=$(tok "$log" R1_LONG_NAME_ACCOUNT_CREATED)"
  emit "R1_ROLLBACK_HTTP_500=$(tok "$log" R1_ROLLBACK_HTTP_500)"
  emit "R1_ROLLBACK_USER_ABSENT=$(tok "$log" R1_ROLLBACK_USER_ABSENT)"
  emit "R1_ROLLBACK_PROFILE_ABSENT=$(tok "$log" R1_ROLLBACK_PROFILE_ABSENT)"
  emit "R1_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r1-handlers"; then
    echo "# go-test-guard: r1 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r1.log）"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R2：合并链路转移组织昵称
# ---------------------------------------------------------------------------
row_r2() {
  local log="$ROOT/tmp/verify-$ISSUE-r2.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./handlers \
    -run '^(TestMergeTransfersOrgNickname3300|TestMergeOrgNicknameFallsBackToUserName3300|TestMergeOrgNicknameOverwritesTarget3300|TestMergeOrgNicknameSkippedWithoutGrant3300|TestMergeShadowDoesNotCopyNames3300)$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 合并转移组织昵称（migrateMergedAccountLocal，真实 PG；rc test=$test_rc）"
  emit "R2_TARGET_NICKNAME_IS_ADMIN=$(tok "$log" R2_TARGET_NICKNAME_IS_ADMIN)"
  emit "R2_SOURCE_ROW_UNCHANGED=$(tok "$log" R2_SOURCE_ROW_UNCHANGED)"
  emit "R2_SOURCE_OBSOLETE=$(tok "$log" R2_SOURCE_OBSOLETE)"
  emit "R2_AUDIT_TRANSFER_MIGRATED=$(tok "$log" R2_AUDIT_TRANSFER_MIGRATED)"
  emit "R2_AUDIT_ROWS_AFTER_FIRST=$(tok "$log" R2_AUDIT_ROWS_AFTER_FIRST)"
  emit "R2_AUDIT_ROWS_AFTER_REPLAY=$(tok "$log" R2_AUDIT_ROWS_AFTER_REPLAY)"
  emit "R2_REPLAY_NICKNAME_STABLE=$(tok "$log" R2_REPLAY_NICKNAME_STABLE)"
  emit "R2_FALLBACK_SOURCE_IS_USER_NAME=$(tok "$log" R2_FALLBACK_SOURCE_IS_USER_NAME)"
  emit "R2_OVERWRITES_EXISTING_TARGET=$(tok "$log" R2_OVERWRITES_EXISTING_TARGET)"
  emit "R2_NO_GRANT_TARGET_ROW_ABSENT=$(tok "$log" R2_NO_GRANT_TARGET_ROW_ABSENT)"
  emit "R2_NO_GRANT_AUDIT_NONE=$(tok "$log" R2_NO_GRANT_AUDIT_NONE)"
  emit "R2_SHADOW_TARGET_NAME_EMPTY=$(tok "$log" R2_SHADOW_TARGET_NAME_EMPTY)"
  emit "R2_SHADOW_TARGET_NICKNAME_EMPTY=$(tok "$log" R2_SHADOW_TARGET_NICKNAME_EMPTY)"
  emit "R2_TARGET_USERS_NAME_UNCHANGED=$(tok "$log" R2_TARGET_USERS_NAME_UNCHANGED)"
  emit "R2_TARGET_USERS_NICKNAME_UNCHANGED=$(tok "$log" R2_TARGET_USERS_NICKNAME_UNCHANGED)"
  emit "R2_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r2-handlers"; then
    echo "# go-test-guard: r2 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r2.log）"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R3：组合链路（建员工 → 合并 → S1 解析器）
# ---------------------------------------------------------------------------
row_r3() {
  local log="$ROOT/tmp/verify-$ISSUE-r3.log"
  mkdir -p "$ROOT/tmp" || return 2

  run_heavy "$ROOT/backend" go test ./handlers \
    -run '^TestBindKeepsAdminNameEndToEnd3300$' \
    -count=1 -v > "$log" 2>&1
  local test_rc=$?
  local total
  total="$(count_passed "$log")"

  printf '%s\n' "$PROV"
  echo "# 组合链路：建员工 → 合并 → S1 解析器（真实 PG；rc test=$test_rc）"
  emit "R3_STAFF_DISPLAY_IS_ADMIN=$(tok "$log" R3_STAFF_DISPLAY_IS_ADMIN)"
  emit "R3_CUSTOMER_DISPLAY_IS_PERSONAL=$(tok "$log" R3_CUSTOMER_DISPLAY_IS_PERSONAL)"
  emit "R3_SOURCE_ROW_KEPT=$(tok "$log" R3_SOURCE_ROW_KEPT)"
  emit "R3_AUDIT_SINGLE_MIGRATED=$(tok "$log" R3_AUDIT_SINGLE_MIGRATED)"
  emit "R3_USERS_NAME_UNCHANGED=$(tok "$log" R3_USERS_NAME_UNCHANGED)"
  emit "R3_CASES_PASSED=${total:-0}"

  if ! gtg_verify_log "$log" "r3-handlers"; then
    echo "# go-test-guard: r3 未真正执行用例或存在失败（见 tmp/verify-$ISSUE-r3.log）"
  fi

  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------------------
# R4：文档口径同步 + 端点核对（静态）
# ---------------------------------------------------------------------------
row_r4() {
  local api="docs/spec/api/api.md" cases="docs/cases/account-select.md"
  [ -f "$api" ] || { echo "ERROR: missing $api" >&2; return 2; }
  [ -f "$cases" ] || { echo "ERROR: missing $cases" >&2; return 2; }

  local merge_sec
  merge_sec="$(awk '/^#### `POST \/api\/wechat-bind\/merge`/{f=1;next} f && /^#### /{exit} f{print}' "$api")"

  local api_step api_noname api_audit case_row endpoint_unknown
  api_step="$(printf '%s\n' "$merge_sec" | grep -c '#3297 组织昵称承继')"
  api_noname="$(printf '%s\n' "$merge_sec" | grep -c '姓名不再迁移')"
  api_audit="$(printf '%s\n' "$merge_sec" | grep -c 'org_nickname_transfer')"
  case_row="$(grep -cE '^\| 组织昵称（#3297.*org_nickname_transfer' "$cases")"

  local ep_out ep_rc
  ep_out="$(bash scripts/api-endpoint-check.sh --check docs/evidence/3300/plan.md 2>&1)"
  ep_rc=$?
  endpoint_unknown="$(printf '%s\n' "$ep_out" | grep -oE 'UNKNOWN=[0-9]+' | tail -1 | cut -d= -f2)"
  if [ "$ep_rc" != "0" ] || [ -z "$endpoint_unknown" ]; then
    endpoint_unknown="-"
  fi

  printf '%s\n' "$PROV"
  echo "# 文档口径静态锚点（api.md 合并小节 / cases 语义表）+ 端点核对（rc endpoint=$ep_rc）"
  emit "R4_API_ORG_NICKNAME_STEP=$(to01 "$api_step")"
  emit "R4_API_NO_NAME_MIGRATION=$(to01 "$api_noname")"
  emit "R4_API_AUDIT_KEY=$(to01 "$api_audit")"
  emit "R4_CASE_TABLE_ORG_NICKNAME=$(to01 "$case_row")"
  emit "R4_ENDPOINT_UNKNOWN=$endpoint_unknown"

  verify_lib_finish "$ISSUE"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac
