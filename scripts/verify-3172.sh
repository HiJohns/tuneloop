#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3172.sh — evidence runner for #3172
#   （停用期下单后不跳评测页 + 支付页隐藏评测入口 + 新资格文案 + 档位文案 + 评测页兜底）
#
# Usage:
#   bash scripts/verify-3172.sh r1   # R1 post-order route pure function (node --test)
#   bash scripts/verify-3172.sh r2   # R2 creditGate capability flag (node --test)
#   bash scripts/verify-3172.sh r3   # R3 payment entry hidden (H5 + weapp render)
#   bash scripts/verify-3172.sh r4   # R4 weapp checkout post-order route (render)
#   bash scripts/verify-3172.sh r5   # R5 H5 checkout post-order route (render)
#   bash scripts/verify-3172.sh r6   # R6 waiver copy + old keys absent + 40301 passthrough
#   bash scripts/verify-3172.sh r7   # R7 checkout tier copy (H5 + weapp render)
#   bash scripts/verify-3172.sh r8   # R8 credit assessment 40002 fallback (render)
#
# 产物写法（调用方负责重定向）：
#   bash scripts/verify-3172.sh r1 > docs/evidence/3172/R1-post-order-route.txt
#
# Token 的唯一来源是 plan 的 `## Evidence Contract`（#3046）：source
# scripts/verify-lib.sh，首行 verify_lib_provenance，末行 RESULT: PASS|FAIL
# （verify_lib_finish 对账整张合同；同序跑两遍后全部 PASS）。
# 重命令（vitest）经 heavy-run.sh 走 host 锁，锁只覆盖单条命令。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR:not-a-git-repo" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3172
FM="frontend-mobile"
HEAVY_RUN="${OPENCODE_HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:MISSING_INFRA heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }
VITEST_ENTRY="$FM/node_modules/vitest/vitest.mjs"
[ -f "$VITEST_ENTRY" ] || { echo "ERROR:MISSING_INFRA $VITEST_ENTRY missing" >&2; exit 2; }

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || { echo "ERROR:workdir-create-failed" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT

EMIT_FAILED=0

# heavy <timeout> <cmd...> — one command under the host lock (#2651).
heavy() {
  local tmo="$1"; shift
  bash "$HEAVY_RUN" --scope host --timeout "$tmo" -- "$@"
}

# carry <log> <TOKEN>... — 从用例输出里搬运 NAME=<int>（同一名字取第一条）；
# 缺失时发出 NAME=0（让对账报 VALUE_MISMATCH 而不是静默放行）。
carry() {
  local log="$1"; shift
  local name value
  for name in "$@"; do
    value="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9-]+" "$log" 2>/dev/null \
      | grep -oE "${name}=[0-9-]+" | head -n 1 | cut -d= -f2-)"
    if [ -z "$value" ]; then
      echo "MISSING_TOKEN:$name" >&2
      verify_lib_emit "$name=0" || true
      EMIT_FAILED=1
      continue
    fi
    verify_lib_emit "$name=$value" || EMIT_FAILED=1
  done
}

# strip_tokens — 回显测试输出时剔除 token 行，token 只由 carry 统一 emit。
strip_tokens() {
  grep -vE '^([[:space:]]*# ?)?[A-Z][A-Z0-9_]*=[0-9-]+$'
}

run_node_test_file() {
  local file="$1" log="$2" rc
  node --test "$file" >"$log" 2>&1
  rc=$?
  printf '# node --test %s (exit=%s)\n' "$file" "$rc"
  strip_tokens <"$log" | grep -E '^(ok |not ok |# (tests|pass|fail|suites|cancelled|skipped|todo) [0-9]+|1\.\.)' || true
  return "$rc"
}

run_vitest_file() {
  local file="$1" log="$2" rc
  heavy 900 bash -c "cd '$REPO/$FM' && exec node node_modules/vitest/vitest.mjs run --config vitest.config.js '$file'" >"$log" 2>&1
  rc=$?
  printf '# vitest run %s (exit=%s)\n' "$file" "$rc"
  strip_tokens <"$log" | grep -E 'Test Files|Tests  |✓|×|FAIL ' | sed 's/\x1b\[[0-9;]*m//g' | head -40 || true
  return "$rc"
}

# ---------------------------------------------------------------------------
# R1 — resolvePostOrderRoute pure function + weapp path mapping (node --test)
# ---------------------------------------------------------------------------
r1() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r1.log" rc
  run_node_test_file "$FM/src/utils/creditFlow.test.mjs" "$log"
  rc=$?
  carry "$log" ROUTE_TO_PAY ROUTE_TO_ASSESS ROUTE_MISSING_TO_ASSESS ROUTE_WEAPP_PAY_PATH ROUTE_WEAPP_ASSESS_PATH
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R2 — creditGate capability flag + resolveAssessmentEnabled (node --test)
# ---------------------------------------------------------------------------
r2() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r2.log" rc
  run_node_test_file "$FM/src/utils/creditFlow.test.mjs" "$log"
  rc=$?
  carry "$log" GATE_DISABLED_HIDDEN GATE_DISABLED_CANPAY GATE_ENABLED_SHOWN GATE_ENABLED_BLOCKED GATE_NOFLAG_PRESERVED
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R3 — payment entry hidden (H5 + weapp jsdom render)
# ---------------------------------------------------------------------------
r3() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r3.log" rc
  run_vitest_file "scripts/page-smoke/payment-credit-hidden-3172.test.jsx" "$log"
  rc=$?
  carry "$log" WEAPP_BLOCK_ABSENT WEAPP_PAY_ENABLED WEAPP_BLOCK_PRESENT WEAPP_40320_BLOCK_ABSENT WEAPP_DEFAULT_BLOCK_PRESENT \
    H5_BLOCK_ABSENT H5_PAY_ENABLED H5_BLOCK_PRESENT H5_40320_BLOCK_ABSENT H5_DEFAULT_BLOCK_PRESENT
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R4 — weapp checkout post-order route (render)
# ---------------------------------------------------------------------------
r4() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r4.log" rc
  run_vitest_file "scripts/page-smoke/checkout-post-order-3172.test.jsx" "$log"
  rc=$?
  carry "$log" WEAPP_SUBMIT_PAY WEAPP_SUBMIT_ASSESS WEAPP_SUBMIT_MISSING_ASSESS WEAPP_BATCH_PAY
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R5 — H5 checkout post-order route (render)
# ---------------------------------------------------------------------------
r5() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r5.log" rc
  run_vitest_file "scripts/page-smoke/checkout-post-order-3172.test.jsx" "$log"
  rc=$?
  carry "$log" H5_SUBMIT_PAY H5_SUBMIT_ASSESS H5_BATCH_PAY
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R6 — waiver reason copy + old reason keys absent + 40301 passthrough
# ---------------------------------------------------------------------------
r6() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r6.log" rc hits
  run_node_test_file "$FM/src/utils/waiverReasonCopy.test.mjs" "$log"
  rc=$?
  carry "$log" REASON_NEW_SET REASON_VERIFY_GATE ERRMSG_40301_PASSTHROUGH

  hits="$(git grep -l -E 'identity_not_student_or_teacher|credit_below_threshold' -- "$FM/src" 2>/dev/null | wc -l | tr -d ' ')"
  printf 'OLD_REASON_SOURCE_HITS=%s\n' "$hits"
  if [ "$rc" = "0" ] && [ "$hits" = "0" ]; then
    verify_lib_emit "REASON_OLD_ABSENT=1"
  else
    verify_lib_emit "REASON_OLD_ABSENT=0"
    EMIT_FAILED=1
  fi
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R7 — checkout tier copy (H5 + weapp render)
# ---------------------------------------------------------------------------
r7() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r7.log" rc
  run_vitest_file "scripts/page-smoke/checkout-post-order-3172.test.jsx" "$log"
  rc=$?
  carry "$log" WEAPP_TIER_PLAIN WEAPP_TIER_LEGACY H5_TIER_PLAIN H5_TIER_LEGACY
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R8 — credit assessment disabled fallback (render)
# ---------------------------------------------------------------------------
r8() {
  verify_lib_provenance "$ISSUE"
  local log="$WORK/r8.log" rc
  run_vitest_file "scripts/page-smoke/credit-assessment-disabled-3172.test.jsx" "$log"
  rc=$?
  carry "$log" ASSESS_40002_EXIT_PRESENT ASSESS_40002_EXIT_CLICKABLE ASSESS_40002_TEXT
  [ "$rc" = "0" ] || EMIT_FAILED=1
  [ "$EMIT_FAILED" = "0" ] || return 1
  return 0
}

case "$MODE" in
  r1) r1 ;;
  r2) r2 ;;
  r3) r3 ;;
  r4) r4 ;;
  r5) r5 ;;
  r6) r6 ;;
  r7) r7 ;;
  r8) r8 ;;
esac
rc=$?
[ "$rc" = "0" ] || EMIT_FAILED=1

if [ "$EMIT_FAILED" != "0" ]; then
  verify_lib_result fail
  exit 1
fi
verify_lib_finish "$ISSUE"
