#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3338.sh — evidence runner for #3338
#   波次单包预算（660s）小于 handlers 历史全绿运行时（755s）→ 稳定假红；
#   把全量预算的唯一来源交回 scripts/gate.sh，并给出可观测的预算报告。
#
# 用法：bash scripts/verify-3338.sh <r1|r2|r3>
#   r1  docs/evidence/3338/R1-gate-budget.txt
#       `--print` 语义不变 / `--stream` 透传原始输出 / 非 `--stream` 不回显 /
#       退出码透传 / 预算 token 取自真实汇总行 / 紧预算只告警 / 非法
#       GATE_TIMEOUT fail-closed / 语法检查（桩 `go`，不跑真实全量）
#   r2  docs/evidence/3338/R2-budget-doc.txt
#       docs/ops/gate-wave-budget.md 的机器块与处置段特征断言
#   r3  docs/evidence/3338/R3-budget-gap.txt
#       预算缺口静态证明：历史实测 + 当前用例数外推 vs 波次预算
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 模式只打印到 stdout，调用方重定向到合同声明的产物路径。
#   * 本单零 Go 改动：r1 只用桩 `go`（PATH 注入），r3 只用 git grep，不跑真实全量。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3338
OUT_DIR="docs/evidence/$ISSUE"
DOC="docs/ops/gate-wave-budget.md"
HIST="docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt"
PLAN="$OUT_DIR/plan.md"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# doc_value KEY — first numeric value of `KEY: <n>` in the machine block/doc.
doc_value() {
  sed -n "s/^$1:[[:space:]]*\([0-9][0-9]*\).*$/\1/p" "$DOC" 2>/dev/null | head -1
}

run_r1() {
  verify_lib_provenance "$ISSUE" || exit 2

  local stub_dir="$REPO/tmp/stub-go-3338"
  local stub_abs="$stub_dir/go"
  rm -rf "$stub_dir"
  mkdir -p "$stub_dir"
  cat > "$stub_abs" <<'STUB'
#!/usr/bin/env bash
# Deterministic `go` stand-in for #3338 R1 (never runs a real build/test).
cmd="${1:-}"
case "$cmd" in
  build) exit 0 ;;
  test)
    if [ "${STUB_EMIT_FAIL:-1}" = "1" ]; then
      printf '%s\n' '--- FAIL: TestProbe (0.00s)'
    fi
    printf '%s\t%s\t%s\n' "${STUB_RESULT:-ok}" "${STUB_PKG:-tuneloop-backend/handlers}" "${STUB_SEC:-755.095}s"
    exit "${STUB_EXIT:-0}"
    ;;
  *) exit 0 ;;
esac
STUB
  chmod +x "$stub_abs"

  # --- --print keeps its historical contract (no budget report) --------------
  local print_out print_rc
  print_out="$(PATH="$stub_dir:$PATH" GATE_TIMEOUT=30m bash scripts/gate.sh --print 2>&1)"
  print_rc=$?
  if [ "$print_rc" = "0" ]; then want R1_PRINT_P1 1 "$(printf '%s' "$print_out" | grep -q -- '-p 1' && echo 1 || echo 0)"; else emit R1_PRINT_P1=0; fail "R1_PRINT_P1 --print exit=$print_rc"; fi
  want R1_PRINT_NO_BUDGET 1 "$(printf '%s' "$print_out" | grep -q '^SLOWEST_PKG=' && echo 0 || echo 1)"

  # --- --stream: raw output reaches stdout, exit code propagates -------------
  local stream_out stream_rc
  stream_out="$(PATH="$stub_dir:$PATH" GATE_TIMEOUT=30m STUB_SEC=755.095 STUB_EXIT=7 STUB_EMIT_FAIL=1 \
    bash scripts/gate.sh --stream --log tmp/r1-stream.log 2>tmp/r1-stream.err)"
  stream_rc=$?
  want R1_STREAM_RAW 1 "$(printf '%s' "$stream_out" | grep -q -- '--- FAIL: TestProbe' && echo 1 || echo 0)"
  want R1_EXIT_PROPAGATED 1 "$([ "$stream_rc" = "7" ] && echo 1 || echo 0)"
  want R1_SLOWEST_SEC 755 "$(printf '%s' "$stream_out" | sed -n 's/^SLOWEST_PKG_SEC=\([0-9][0-9]*\)$/\1/p' | head -1)"
  want R1_MARGIN_PCT 41 "$(printf '%s' "$stream_out" | sed -n 's/^BUDGET_MARGIN_PCT=\([0-9][0-9]*\)$/\1/p' | head -1)"
  want R1_BUDGET_OK 1 "$(printf '%s' "$stream_out" | sed -n 's/^BUDGET_OK=\([01]\)$/\1/p' | head -1)"
  printf 'R1_STREAM_LOG=%s\n' "tmp/r1-stream.log"
  printf 'R1_SLOWEST_PKG=%s\n' "$(printf '%s' "$stream_out" | sed -n 's/^SLOWEST_PKG=//p' | head -1)"

  # --- without --stream the raw output must stay out of stdout --------------
  local plain_out
  plain_out="$(PATH="$stub_dir:$PATH" GATE_TIMEOUT=30m STUB_SEC=755.095 STUB_EXIT=0 STUB_EMIT_FAIL=1 \
    bash scripts/gate.sh --log tmp/r1-plain.log 2>tmp/r1-plain.err)"
  want R1_NONSTREAM_RAW 0 "$(printf '%s' "$plain_out" | grep -q -- '--- FAIL: TestProbe' && echo 1 || echo 0)"

  # --- sub-second packages still name a slowest package (never `none`) ------
  local sub_out sub_pkg sub_sec
  sub_out="$(PATH="$stub_dir:$PATH" GATE_TIMEOUT=30m STUB_SEC=0.9 STUB_EXIT=0 STUB_EMIT_FAIL=0 \
    bash scripts/gate.sh --log tmp/r1-sub.log 2>tmp/r1-sub.err)"
  sub_pkg="$(printf '%s' "$sub_out" | sed -n 's/^SLOWEST_PKG=//p' | head -1)"
  sub_sec="$(printf '%s' "$sub_out" | sed -n 's/^SLOWEST_PKG_SEC=//p' | head -1)"
  if [ "$sub_pkg" = "tuneloop-backend/handlers" ] && [ "$sub_sec" = "0" ]; then
    printf 'R1_SUBSEC_SLOWEST=1\n'
  else
    printf 'R1_SUBSEC_SLOWEST=0\n'
    fail "R1_SUBSEC_SLOWEST expected=tuneloop-backend/handlers/0 actual=${sub_pkg}/${sub_sec}"
  fi

  # --- tight budget (1700s vs 1800s = 94%) warns but keeps the exit code ----
  local tight_out tight_rc tight_ok tight_warn
  tight_out="$(PATH="$stub_dir:$PATH" GATE_TIMEOUT=30m STUB_SEC=1700 STUB_EXIT=0 STUB_EMIT_FAIL=0 \
    bash scripts/gate.sh --log tmp/r1-tight.log 2>tmp/r1-tight.err)"
  tight_rc=$?
  tight_ok="$(printf '%s' "$tight_out" | sed -n 's/^BUDGET_OK=\([01]\)$/\1/p' | head -1)"
  want R1_TIGHT_OK 0 "$tight_ok"
  tight_warn="$(grep -q 'WARN:GATE_BUDGET_TIGHT' tmp/r1-tight.err && echo 1 || echo 0)"
  want R1_TIGHT_WARN 1 "$tight_warn"
  if [ "$tight_rc" = "0" ]; then :; else fail "R1_TIGHT_EXIT expected=0 actual=$tight_rc"; fi

  # --- invalid GATE_TIMEOUT fails closed, also for --print ------------------
  local bad_rc
  PATH="$stub_dir:$PATH" GATE_TIMEOUT=30x bash scripts/gate.sh --print >tmp/r1-bad.out 2>tmp/r1-bad.err
  bad_rc=$?
  want R1_BAD_TIMEOUT_EXIT 2 "$bad_rc"

  local syn_rc
  bash -n scripts/gate.sh
  syn_rc=$?
  want R1_SYNTAX 0 "$syn_rc"

  return 0
}

run_r2() {
  verify_lib_provenance "$ISSUE" || exit 2
  [ -f "$DOC" ] || { echo "ERROR: missing $DOC" >&2; exit 2; }

  want R2_WAVE_CMD 1 "$(grep -Fq -- 'wave_command: bash scripts/gate.sh --stream' "$DOC" && echo 1 || echo 0)"
  want R2_MIN_BUDGET_RULE 1 "$(grep -Fq -- 'min_budget_rule: 2x_slowest_pkg' "$DOC" && echo 1 || echo 0)"
  want R2_BUDGET_SOURCE 1 "$(grep -Fq -- 'budget_source: scripts/gate.sh GATE_TIMEOUT' "$DOC" && echo 1 || echo 0)"
  want R2_KNOWN_SEC 755 "$(doc_value slowest_pkg_sec_known)"

  local samples_then samples_now
  samples_then="$(doc_value slowest_pkg_samples_then)"
  samples_now="$(doc_value slowest_pkg_samples_now)"
  case "$samples_now" in ''|*[!0-9]*) samples_now=0 ;; esac
  if [ "$samples_then" = "882" ] && [ "$samples_now" -ge 1400 ]; then
    emit R2_GROWTH_TESTS=1
  else
    emit R2_GROWTH_TESTS=0
    fail "R2_GROWTH_TESTS then=$samples_then now=$samples_now (need 882 and >=1400)"
  fi

  want R2_TIGHT_WARN_GUIDE 1 "$(grep -q 'WARN:GATE_BUDGET_TIGHT' "$DOC" && grep -q 'GATE_TIMEOUT' "$DOC" && echo 1 || echo 0)"
  want R2_FOLLOWUP_OPENCODE 1 "$(grep -Fq -- 'HiJohns/opencode#453' "$DOC" && echo 1 || echo 0)"
  want R2_FOLLOWUP_PERF 1 "$(grep -Fq -- 'HiJohns/tuneloop#3339' "$DOC" && echo 1 || echo 0)"
  return 0
}

run_r3() {
  verify_lib_provenance "$ISSUE" || exit 2
  [ -f "$DOC" ] || { echo "ERROR: missing $DOC" >&2; exit 2; }

  local known=0
  if [ -f "$HIST" ]; then
    known="$(grep -E '^ok[[:space:]]+tuneloop-backend/handlers[[:space:]]+[0-9]+(\.[0-9]+)?s$' "$HIST" \
      | head -1 | sed -E 's/.*[[:space:]]([0-9]+)(\.[0-9]+)?s$/\1/')"
  fi
  case "$known" in ''|*[!0-9]*) known=0 ;; esac

  local tests_now
  tests_now="$(git grep -c '^func Test' -- 'backend/handlers/*_test.go' 2>/dev/null \
    | awk -F: '{ s += $NF } END { printf "%d\n", s + 0 }')"
  case "$tests_now" in ''|*[!0-9]*) tests_now=0 ;; esac

  local samples_base=882 est=0 wave
  wave="$(doc_value wave_budget_sec_known)"
  case "$wave" in ''|*[!0-9]*) wave=0 ;; esac
  if [ "$known" -gt 0 ] && [ "$tests_now" -gt 0 ]; then
    est=$(( known * tests_now / samples_base ))
  fi

  printf 'HANDLERS_TESTS_NOW=%s\n' "$tests_now"
  printf 'EST_RUNTIME_SEC=%s\n' "$est"
  [ "$wave" -gt 0 ] && [ "$est" -gt "$wave" ] && printf 'SHORTFALL_SEC=%s\n' "$(( est - wave ))"

  want HANDLERS_TESTS_AT_LEAST_1400 1 "$([ "$tests_now" -ge 1400 ] && echo 1 || echo 0)"
  want HANDLERS_RUNTIME_KNOWN_SEC 755 "$known"
  want EST_RUNTIME_AT_LEAST_1200 1 "$([ "$est" -ge 1200 ] && echo 1 || echo 0)"
  want WAVE_BUDGET_SEC 660 "$wave"
  want SHORTFALL_AT_LEAST_400 1 "$(( est - wave >= 400 ? 1 : 0 ))"
  want VERDICT_BUDGET_INSUFFICIENT 1 "$([ "$wave" -gt 0 ] && [ "$est" -gt "$wave" ] && echo 1 || echo 0)"
  return 0
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
esac

# A failed assertion must never be reported as a green artifact: the RESULT line
# is the machine-readable verdict, so emit FAIL without asking the contract.
if [ "$FAILED" != "0" ]; then
  printf 'RESULT: FAIL\n'
  exit 1
fi

verify_lib_finish "$ISSUE" --plan "$PLAN"
exit $?
