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
#   bash scripts/gate.sh [--stream] [--log FILE]
#                                        # 执行全量；stdout 输出机器可读 token
#   --stream  被测命令的输出同时写 stdout（tee 到 --log），供波次分诊解析
#             `--- FAIL:`；不带 --stream 时 stdout 只有 token。
#
# Budget report（每次执行结束都输出；口径见 docs/ops/gate-wave-budget.md）:
#   SLOWEST_PKG / SLOWEST_PKG_SEC / GATE_BUDGET_LIMIT_SEC / BUDGET_MARGIN_PCT
#   BUDGET_OK=1|0。BUDGET_OK=0 时 stderr 追加 WARN:GATE_BUDGET_TIGHT（只告警，
#   不改变退出码）。耗时只从被测命令的 `ok|FAIL <pkg> <秒>s` 汇总行推导。
#
# Env:
#   GATE_GO_PARALLEL      默认 1。仅用于诊断；正常路径不得改动（改动必须回 Issue）。
#   GATE_TIMEOUT          默认 30m（go test -timeout）。必须带单位 Ns/Nm/Nh；
#                         无法折算为 ≥1 整数秒 → ERROR:GATE_TIMEOUT_INVALID + exit 2。
#   GATE_BUDGET_TIGHT_PCT 默认 60。最慢包占比 ≥ 该百分比时 BUDGET_OK=0。
#
# Exit: 被测命令的退出码；参数或预算非法 2。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PARALLEL="${GATE_GO_PARALLEL:-1}"
TIMEOUT="${GATE_TIMEOUT:-30m}"
TIGHT_PCT="${GATE_BUDGET_TIGHT_PCT:-60}"
LOG=""
PRINT_ONLY=0
STREAM=0

usage() {
  awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --print) PRINT_ONLY=1; shift ;;
    --stream) STREAM=1; shift ;;
    --log) LOG="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# GATE_TIMEOUT must be concrete seconds: the budget report and the retry budgets
# in gate-wave.sh both compare against it, so an unparseable value fails closed
# (also for --print: callers parse the emitted GATE_TIMEOUT).
timeout_seconds() { # <duration> -> seconds on stdout; rc 1 when invalid
  local d="$1" n unit
  case "$d" in
    *s) n="${d%s}"; unit=1 ;;
    *m) n="${d%m}"; unit=60 ;;
    *h) n="${d%h}"; unit=3600 ;;
    *) return 1 ;;
  esac
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  [ "$n" -ge 1 ] || return 1
  printf '%s\n' $((n * unit))
}

LIMIT_SEC="$(timeout_seconds "$TIMEOUT")" || {
  echo "ERROR:GATE_TIMEOUT_INVALID GATE_TIMEOUT=${TIMEOUT}" >&2
  exit 2
}
case "$PARALLEL" in
  ''|*[!0-9]*) echo "ERROR:GATE_PARALLEL_NOT_INT GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2 ;;
esac
[ "$PARALLEL" -ge 1 ] || { echo "ERROR:GATE_PARALLEL_OUT_OF_RANGE GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2; }
case "$TIGHT_PCT" in
  ''|*[!0-9]*) echo "ERROR:GATE_BUDGET_TIGHT_PCT_INVALID GATE_BUDGET_TIGHT_PCT=${TIGHT_PCT}" >&2; exit 2 ;;
esac
[ "$TIGHT_PCT" -le 100 ] || { echo "ERROR:GATE_BUDGET_TIGHT_PCT_INVALID GATE_BUDGET_TIGHT_PCT=${TIGHT_PCT}" >&2; exit 2; }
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
if [ "$STREAM" = "1" ]; then
  # `--stream` keeps `--- FAIL:` visible to gate-wave.sh triage while still
  # landing the full log in --log. Tokens stay on stdout: triage only matches
  # `^(ok|FAIL)\s+<pkg>` summary lines, so they never split a package block.
  ( cd "$ROOT/backend" && bash -c "$GO_CMD" ) 2>&1 | tee "$LOG"
  RC="${PIPESTATUS[0]}"
else
  ( cd "$ROOT/backend" && bash -c "$GO_CMD" ) >"$LOG" 2>&1
  RC=$?
fi
DUR=$(( $(date +%s) - START ))

# Budget report: slowest package duration parsed from the go test summary lines
# (`ok|FAIL <pkg> <sec>s`). No matching line (e.g. build failure) means the
# budget is not the reason for this failure: report `none` and BUDGET_OK=1.
BUDGET_LINE="$(awk '
  /^(ok|FAIL)[ \t]+/ {
    sec = $3
    if (sec ~ /^[0-9]+(\.[0-9]+)?s$/) {
      sub(/s$/, "", sec)
      v = sec + 0
      if (!found || v > max) { found = 1; max = v; pkg = $2 }
    }
  }
  END { if (found) printf "%s %d\n", pkg, int(max); else print "none 0" }
' "$LOG" 2>/dev/null || true)"
[ -n "$BUDGET_LINE" ] || BUDGET_LINE="none 0"
read -r SLOWEST_PKG SLOWEST_PKG_SEC <<<"$BUDGET_LINE"
case "$SLOWEST_PKG_SEC" in ''|*[!0-9]*) SLOWEST_PKG_SEC=0 ;; esac
MARGIN_PCT=0
BUDGET_OK=1
if [ "$SLOWEST_PKG_SEC" -gt 0 ]; then
  MARGIN_PCT=$(( SLOWEST_PKG_SEC * 100 / LIMIT_SEC ))
  [ "$MARGIN_PCT" -lt "$TIGHT_PCT" ] || BUDGET_OK=0
fi

printf 'FULL_SUITE_EXIT=%s\n' "$RC"
printf 'DURATION_SEC=%s\n' "$DUR"
printf 'SLOWEST_PKG=%s\n' "$SLOWEST_PKG"
printf 'SLOWEST_PKG_SEC=%s\n' "$SLOWEST_PKG_SEC"
printf 'GATE_BUDGET_LIMIT_SEC=%s\n' "$LIMIT_SEC"
printf 'BUDGET_MARGIN_PCT=%s\n' "$MARGIN_PCT"
printf 'BUDGET_OK=%s\n' "$BUDGET_OK"
if [ "$BUDGET_OK" = "0" ]; then
  echo "WARN:GATE_BUDGET_TIGHT slowest=${SLOWEST_PKG} sec=${SLOWEST_PKG_SEC} limit=${LIMIT_SEC} pct=${MARGIN_PCT} threshold=${TIGHT_PCT}" >&2
fi
if [ "$RC" = "0" ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL\n'
fi
exit "$RC"
