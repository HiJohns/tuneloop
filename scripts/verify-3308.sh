#!/usr/bin/env bash
# =============================================================================
# verify-3308.sh — evidence runner for #3308
#   （Phase 1B Release Data Migration 账本三表 DDL 与约束）
#
# Usage:
#   bash scripts/verify-3308.sh r1   # 三表 DDL 落地 + up/down 可重复执行 + go build
#   bash scripts/verify-3308.sh r2   # FK / CHECK 生效（5 违例 + 1 合法行）
#   bash scripts/verify-3308.sh r3   # 定义不可变（23514）+ 等值 UPDATE 放行 + 历史保留
#   bash scripts/verify-3308.sh r4   # 工件/模型登记 + 列校验（含 2 条合成负例）
#   bash scripts/verify-3308.sh r5   # 文档 §2.2 DDL ↔ 迁移 ↔ 模型 三方一致（含漂移负例）
#
# 产物写入标准输出（由计划合同重定向到 docs/evidence/3308/<ROW>-*.txt）。
# Token 的唯一源是计划 `## Evidence Contract`（verify_lib_finish 对账，禁止手打）。
#
# 证据顺序 r1 → r2 → r3 → r4 → r5：首次生成时同胞 artifact 尚缺，verify_lib_finish
# 按设计会报 FAIL；同序再跑一遍，每个 artifact 都是 RESULT: PASS。
# =============================================================================
set -uo pipefail

ISSUE=3308
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$REPO_ROOT/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

HEAVY="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() { # per-command host lock（#135）；只包命令本身
  if [ "${VERIFY_3308_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY" ]; then
    "$@"
  else
    bash "$HEAVY" -- "$@"
  fi
}

# 一次性测试库 + 固定端口（宿主 PG 实例，见计划 Input Truth）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3308}"
export DM3308_STRICT="${DM3308_STRICT:-1}"
# 禁止任何「缺库即跳过」通道出绿证（Decision Lock D9）。
unset TUNELOOP_TEST_ALLOW_SKIP
export PATH="$HOME/opt/pg/bin:/usr/local/go/bin:$HOME/bin:${PATH}"

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-5]) ROWS+=("$1"); shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "usage: $0 <r1|r2|r3|r4|r5> ..." >&2; exit 2 ;;
  esac
done
[ "${#ROWS[@]}" -gt 0 ] || { echo "usage: $0 <r1|r2|r3|r4|r5> ..." >&2; exit 2; }

EMIT_FAILED=0
FAILED_ANY=0

# carry <log> <token>... — 从用例输出转写整数 token（断言由 Go 用例负责，runner 不重写值）
carry() {
  local log="$1"; shift
  local name value
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$log" 2>/dev/null \
      | grep -oE "${name}=[0-9]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name (see $log)"
      EMIT_FAILED=1
      continue
    fi
    verify_lib_emit "$name=$value" || EMIT_FAILED=1
  done
}

# run_case <go-test-name> <log-name> [--go-build]
# 用例日志路径写入全局 CASE_LOG（不能用 stdout 返回：stdout 是证据产物本身）。
CASE_LOG=""
run_case() {
  local test_name="$1" log_name="$2" with_build="${3:-}"
  local log="$WORK/$log_name.txt"
  CASE_LOG="$log"
  if [ "$with_build" = "--go-build" ]; then
    local build_rc=0
    ( cd "$REPO_ROOT/backend" && heavy go build ./... ) > "$WORK/go-build.txt" 2>&1 || build_rc=$?
    verify_lib_emit "DM3308_GO_BUILD=$build_rc" || EMIT_FAILED=1
    if [ "$build_rc" != "0" ]; then
      echo "GO_BUILD_FAILED:rc=$build_rc" >&2
      sed -n '1,40p' "$WORK/go-build.txt" >&2
      EMIT_FAILED=1
    fi
  fi
  (
    cd "$REPO_ROOT/backend" && \
    heavy go test ./database -run "^${test_name}\$" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  if [ "$rc" != "0" ]; then
    echo "GO_TEST_FAILED:$test_name:rc=$rc" >&2
    sed -n '1,80p' "$log" >&2
    EMIT_FAILED=1
  fi
}

row_r1() {
  run_case TestDataMigrationLedgerDDL_3308 go-r1 --go-build
  carry "$CASE_LOG" DM3308_TABLE_DEFINITIONS DM3308_TABLE_RUNS DM3308_TABLE_BATCHES \
    DM3308_TRIGGER_PRESENT DM3308_UP_IDEMPOTENT DM3308_DOWN_DROPPED DM3308_UP_AFTER_DOWN
}

row_r2() {
  run_case TestDataMigrationLedgerConstraints_3308 go-r2
  carry "$CASE_LOG" DM3308_FK_RUN_UNKNOWN_NAME_BLOCKED DM3308_FK_BATCH_UNKNOWN_RUN_BLOCKED \
    DM3308_FK_DEFINITION_DELETE_BLOCKED DM3308_CHECK_RUN_STATUS_BLOCKED \
    DM3308_CHECK_VERIFICATION_STATUS_BLOCKED DM3308_VALID_RUN_INSERTED
}

row_r3() {
  run_case TestDataMigrationLedgerImmutability_3308 go-r3
  carry "$CASE_LOG" DM3308_UPDATE_CHECKSUM_BLOCKED DM3308_UPDATE_ARTIFACT_SHA_BLOCKED \
    DM3308_UPDATE_DATA_VERSION_BLOCKED DM3308_IMMUTABLE_ERRCODE_23514 \
    DM3308_NOOP_UPDATE_ALLOWED DM3308_HISTORY_RUNS_PRESERVED
}

row_r4() {
  run_case TestDataMigrationLedgerRegistration_3308 go-r4
  carry "$CASE_LOG" DM3308_ARTIFACTS_REGISTERED DM3308_MODELS_REGISTERED \
    DM3308_MODEL_COLUMNS_MATCH DM3308_ARTIFACT_NEGATIVE_DETECTED DM3308_MODEL_DRIFT_DETECTED
}

row_r5() {
  run_case TestDataMigrationLedgerDocConsistency_3308 go-r5
  carry "$CASE_LOG" DM3308_DOC_TABLES DM3308_DOC_DDL_COLUMN_DIFF DM3308_MODEL_DDL_COLUMN_DIFF \
    DM3308_DOC_TRIGGER_DOCUMENTED DM3308_DOC_DRIFT_DETECTED
}

for row in "${ROWS[@]}"; do
  FAILED_ANY=0
  EMIT_FAILED=0
  verify_lib_provenance "$ISSUE" || exit 2
  "row_$row"
  [ "$EMIT_FAILED" = "0" ] || FAILED_ANY=1
  if ! verify_lib_finish "$ISSUE"; then
    FAILED_ANY=1
  fi
done

exit "$FAILED_ANY"
