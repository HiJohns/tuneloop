#!/usr/bin/env bash
# gate.sh — 全量 gate 的唯一入口（#3315）。固定包串行：`-p 1`。
#
# 为什么要串行（不要改成并行）：
#   handlers 的 TestMain 会克隆模板库、并在运行期 DROP 自己的 run 库
#   （backend/handlers/main_test.go 的 resolveTestDBName / TestMain），而
#   services / database 的 scratch 用例解析同一个 run 库名
#   （backend/services/testdb_2949_test.go 的 serviceTestDBName2949：
#    TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop）。两路并行时两个包同时连
#   同一个库，DROP/CREATE 会把对方连接 FORCE 断开（SQLSTATE 57P01），或互相
#   清表 → 偶发红、无法归因。脚本层并行度因此只有一个定义点：本文件。
#   未来若完成按包隔离测试库，再在这里统一切换并行度。
#
# 不加锁：调用方负责 host 锁（heavy-run.sh / gate-run.sh / batch-gate.sh 的外层
#   timeout）。heavy-run.sh 没有重入标记，本脚本自锁会在已被锁包裹时等到超时。
#
# Usage:
#   bash scripts/gate.sh --print         # 只输出将执行的命令（确定性，不跑测试）
#   bash scripts/gate.sh [--log FILE]    # 执行全量；stdout 输出机器可读 token
#
# Env:
#   GATE_GO_PARALLEL  默认 1。仅用于诊断；正常路径不得改动（改动必须回 Issue）。
#   GATE_TIMEOUT      默认 30m（go test -timeout）。实测全量墙钟 15–17 min。
#
# Exit: 被测命令的退出码；参数非法 2。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PARALLEL="${GATE_GO_PARALLEL:-1}"
TIMEOUT="${GATE_TIMEOUT:-30m}"
LOG=""
PRINT_ONLY=0

usage() { sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --print) PRINT_ONLY=1; shift ;;
    --log) LOG="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$PARALLEL" in
  ''|*[!0-9]*) echo "ERROR:GATE_PARALLEL_NOT_INT GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2 ;;
esac
[ "$PARALLEL" -ge 1 ] || { echo "ERROR:GATE_PARALLEL_OUT_OF_RANGE GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2; }
[ -n "$TIMEOUT" ] || { echo "ERROR:GATE_TIMEOUT_EMPTY" >&2; exit 2; }

GO_CMD="go build ./... && go test ./... -count=1 -timeout ${TIMEOUT} -p ${PARALLEL}"
FULL_GATE_CMD="cd backend && ${GO_CMD}"
TEST_DB_TARGET="${TUNELOOP_TEST_DB:-none}"

emit_prelude() {
  printf 'FULL_GATE_CMD=%s\n' "$FULL_GATE_CMD"
  printf 'GATE_PARALLEL=%s\n' "$PARALLEL"
  printf 'GATE_TIMEOUT=%s\n' "$TIMEOUT"
}

if [ "$PRINT_ONLY" = "1" ]; then
  emit_prelude
  printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"
  printf 'RESULT: PASS\n'
  exit 0
fi

if [ -z "$LOG" ]; then
  mkdir -p "$ROOT/tmp" 2>/dev/null || true
  LOG="$ROOT/tmp/gate-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
fi
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

emit_prelude
printf 'GATE_LOG=%s\n' "$LOG"
printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"

START="$(date +%s)"
( cd "$ROOT/backend" && bash -c "$GO_CMD" ) >"$LOG" 2>&1
RC=$?
DUR=$(( $(date +%s) - START ))

printf 'FULL_SUITE_EXIT=%s\n' "$RC"
printf 'DURATION_SEC=%s\n' "$DUR"
if [ "$RC" = "0" ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL\n'
fi
exit "$RC"
