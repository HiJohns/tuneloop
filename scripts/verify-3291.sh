#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3291.sh — evidence runner for #3291
#   结算争议金额未接线：DisputedAmountCents 只在计算器实现，申诉金额不会隔离
#
# 用法：bash scripts/verify-3291.sh <r1..r8|all>
#   r1   docs/evidence/3291/R1-services-dispute.txt
#        SplitDisputedDeductions 单一公式（正常 / 负数拒绝 / 越界拒绝，不 clamp）
#        + 计算器 T24 夹具（§1.8）守恒：disputed/undisputed/押金退额/净现金。
#   r2   docs/evidence/3291/R2-compute-dispute.txt
#        生产 computeSettlement：申诉中只扣未争议（damage_deducted=0、settlement_hold）。
#        + 未裁决状态全集（reviewing/forwarded/open）不得 fail-open 全额预扣；
#        + damage_amount 为 NULL 时争议金额 0 但 settlement_hold 仍为 true；
#   r3   docs/evidence/3291/R3-exec-guard.txt
#        executeRefund 拒绝 + ConfirmSettlement 409/40900（guard 在白名单之前）
#        + 无申诉控制组仍 400/40002（白名单未被遮蔽）。
#   r4   docs/evidence/3291/R4-supplement.txt
#        ResolveAppeal(no_damage) 结案后一次结算：恰好 1 行 settlement。
#   r5   docs/evidence/3291/R5-no-dispute-regression.txt
#        无申诉的 pending_damage_response 仍全额扣款（#1852 B2 口径不变）。
#   r6   docs/evidence/3291/R6-damage-panel.txt
#        客户定损面板两态对照（申诉期 vs 待回应期），差额 = 争议金额。
#   r7   docs/evidence/3291/R7-docs.txt
#        三份真身文档口径登记（api.md 8 个争议键 distinct / cases / 规格）。
#   r8   docs/evidence/3291/R8-build.txt
#        `go build ./...` 编译冒烟。
#   all  依次跑 r1..r8 两遍（第一遍落 artifact，第二遍做合同对账）。
#
# 约定（#3046）：
#   * 首行 provenance（`verify_lib_provenance 3291`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 唯一源 = 计划 `## Evidence Contract`）。
#   * token 由用例输出行首 `NAME=<int>`，runner 不手写取值。
#   * 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 不跑全量测试套件（P20）：只跑 `-run` 定向用例；`go build ./...` 由 R8 承担。
#
# 测试库由**环境**提供（POSTGRES_HOST / POSTGRES_PORT / POSTGRES_USER /
#   POSTGRES_PASSWORD / TUNELOOP_TEST_DB），脚本不写死主机名；数据库不可达时
#   `go test` 直接非 0（禁 skip），不静默判绿。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7|r8|all) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3291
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

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="8c6f8e81db8eea15993580bd349c87e25cceb000"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

# 一次性测试库（与 #3168/#3214/#3270 同口径的 15433 实例），绝不连开发库。
test_db_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

BODY="$WORK/body.txt"
: > "$BODY"

PROVENANCE="$WORK/provenance.txt"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi

# emit TOKEN VALUE — 合同 token（同时写 artifact body 与 stdout；值必须是整数）。
emit() {
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

# info TEXT — artifact 内的解释行（`#` 注释，不参与 token 判定）。
info() { printf '# %s\n' "$*" | tee -a "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# pick NAME LOGFILE — 取用例最后一次输出行首的 `NAME=<int>`。
pick() {
  local name="$1" file="$2" value
  value="$(grep -oE "^${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

# emit_tokens LOGFILE NAME... — 每个 token 从用例观测值写入 artifact。
emit_tokens() {
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "$name" "$value" || MODE_FAIL=1
    [ "$value" = "-1" ] && MODE_FAIL=1
  done
  return 0
}

MODE_FAIL=0

# run_go_test <label> <package> <run-regex> <logfile>
run_go_test() {
  local label="$1" pkg="$2" selector="$3" log="$4"
  test_db_env
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)|^FATAL' "$log.clean" \
    | sed "s/^/# $label /" | tee -a "$BODY" | tail -12
  return $rc
}

# finish_artifact <artifact-path>
finish_artifact() {
  local artifact="$1" verification="" result_line="RESULT: FAIL"
  if [ "$MODE_FAIL" = "0" ]; then
    verification="$(verify_lib_finish "$ISSUE" 2>&1)"
    result_line="$(printf '%s\n' "$verification" | tail -n 1)"
    case "$result_line" in
      "RESULT: PASS"|"RESULT: FAIL") ;;
      *) result_line="RESULT: FAIL" ;;
    esac
  fi
  {
    cat "$PROVENANCE"
    cat "$BODY"
    printf '%s\n' "$result_line"
  } > "$artifact"
  printf '%s\n' "$verification" | grep -vE '^RESULT:|^VERIFY_HIT|^VERIFY_MANUAL|^VERIFY_MISS=0|^VERIFY_MISMATCH=0' | tail -n 20
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$result_line"
  case "$result_line" in
    "RESULT: PASS") return 0 ;;
    *) return 1 ;;
  esac
}

# docs_count FILE PATTERN — 出现该模式的**文件**数（0 或 1）。
docs_count() {
  local file="$1" pattern="$2"
  if [ -r "$file" ] && grep -q -- "$pattern" "$file"; then printf '1\n'; else printf '0\n'; fi
}

run_mode() {
  MODE_FAIL=0
  : > "$BODY"
  case "$MODE" in
    r1)
      LOG="$WORK/r1.log"
      run_go_test "R1" ./services \
        'TestSplitDisputedDeductions_3291|TestSettlementCalculatorDisputeIsolation_3291' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" SPLIT_OK SPLIT_NEG_REJECT SPLIT_OVER_REJECT \
        CALC_DISPUTED CALC_UNDISPUTED CALC_DEPOSIT_REFUND CALC_NET_CASH
      finish_artifact "$OUT_DIR/R1-services-dispute.txt"
      ;;

    r2)
      LOG="$WORK/r2.log"
      # #3291 R1 审计 B1/B4：未裁决状态集合（reviewing/forwarded/open）与
      # damage_amount NULL 边界同属 M2 争议隔离语义，并入 R2 证据（token 不变）。
      run_go_test "R2" ./handlers \
        'TestComputeSettlement_DisputeIsolation_3291|TestComputeSettlement_UnadjudicatedStatuses_3291|TestComputeSettlement_NullDamageAmountHold_3291|TestComputeSettlement_ResolvedAppealNoHold_3291' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" PROD_DAMAGE_FEE PROD_DISPUTED PROD_UNDISPUTED PROD_DAMAGE_DEDUCTED \
        PROD_REMAINING_DEPOSIT PROD_NET_CASH PROD_HOLD_FLAG PROD_STATUS_PENDING PROD_REF_PRESENT
      finish_artifact "$OUT_DIR/R2-compute-dispute.txt"
      ;;

    r3)
      LOG="$WORK/r3.log"
      run_go_test "R3" ./handlers 'TestExecuteRefund_DisputePendingBlocked_3291' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" GUARD_REFUND_BLOCKED GUARD_SETTLEMENT_ROWS GUARD_REFUND_RECORDS \
        GUARD_CONFIRM_HTTP GUARD_CONFIRM_CODE GUARD_WHITELIST_HTTP GUARD_WHITELIST_CODE
      finish_artifact "$OUT_DIR/R3-exec-guard.txt"
      ;;

    r4)
      LOG="$WORK/r4.log"
      run_go_test "R4" ./handlers 'TestAppealResolved_SupplementarySettlement_3291' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" SUPP_ORDER_STATUS_REFUNDING SUPP_DISPUTED_AFTER SUPP_SETTLEMENT_ROWS \
        SUPP_NET_CASH SUPP_CASH_REFUNDABLE_CENTS
      finish_artifact "$OUT_DIR/R4-supplement.txt"
      ;;

    r5)
      LOG="$WORK/r5.log"
      run_go_test "R5" ./handlers 'TestComputeSettlement_NoAppealFullDeduction_3291' "$LOG" || MODE_FAIL=1
      emit_tokens "$LOG" NODISP_DISPUTED NODISP_DAMAGE_DEDUCTED NODISP_NET_CASH
      finish_artifact "$OUT_DIR/R5-no-dispute-regression.txt"
      ;;

    r6)
      LOG="$WORK/r6.log"
      run_go_test "R6" ./handlers 'TestDamagePanel_DisputeIsolation_3291' "$LOG" || MODE_FAIL=1
      # R2 审计 Bug 1：把 settlement_hold 断言（申诉态 / 待回应态 / NULL 定损变体）
      # 的观测值落进产物，便于审计 grep；布尔值不参与合同 token 判定。
      grep -E '^ASSERT settlement_hold ' "$LOG.clean" 2>/dev/null \
        | sed 's/^/# R6 /' | tee -a "$BODY" || true
      emit_tokens "$LOG" PANEL_REFUND PANEL_DISPUTED PANEL_PENDING_REFUND \
        PANEL_PENDING_DISPUTED PANEL_STATE_DIFF
      finish_artifact "$OUT_DIR/R6-damage-panel.txt"
      ;;

    r7)
      API_DOC="docs/spec/api/api.md"
      CASES_DOC="docs/cases/cases.md"
      SPEC_DOC="docs/cases/settlement-refund-spec-v2.md"

      # 口径（Rev 2 A-7）：distinct 键出现数，与排版/行数无关。
      keys_present=0
      for k in damage_fee_cents deductions_total_cents disputed_amount_cents \
               undisputed_deductions_cents dispute_status dispute_reference_id \
               settlement_hold settlement_hold_reason; do
        if [ -r "$API_DOC" ] && grep -q -- "$k" "$API_DOC"; then
          keys_present=$((keys_present + 1))
        fi
      done
      cases_hit="$(docs_count "$CASES_DOC" '#3291')"
      spec_hit="$(docs_count "$SPEC_DOC" '#3291')"

      info "docs: api=$API_DOC distinct_keys=$keys_present cases_3291=$cases_hit spec_3291=$spec_hit"
      emit DOC_API_DISPUTE_KEYS "$keys_present" || MODE_FAIL=1
      emit DOC_CASES_3291 "$cases_hit" || MODE_FAIL=1
      emit DOC_SPEC_3291 "$spec_hit" || MODE_FAIL=1

      [ "$keys_present" = "8" ] || MODE_FAIL=1
      [ "$cases_hit" = "1" ] || MODE_FAIL=1
      [ "$spec_hit" = "1" ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R7-docs.txt"
      ;;

    r8)
      BUILD_LOG="$WORK/r8-build.log"
      test_db_env
      (
        cd "$REPO/backend" || exit 2
        heavy go build ./...
      ) > "$BUILD_LOG" 2>&1
      build_rc=$?
      if [ "$build_rc" -ne 0 ]; then
        tail -n 20 "$BUILD_LOG" | sed 's/^/# build /' | tee -a "$BODY"
        MODE_FAIL=1
      fi
      build_ok=0
      [ "$build_rc" = "0" ] && build_ok=1
      emit BUILD_OK "$build_ok" || MODE_FAIL=1
      [ "$build_ok" = "1" ] || MODE_FAIL=1
      finish_artifact "$OUT_DIR/R8-build.txt"
      ;;
  esac
}

if [ "$MODE" = "all" ]; then
  overall=0
  for pass in 1 2; do
    for mode in r1 r2 r3 r4 r5 r6 r7 r8; do
      printf '=== pass %s mode %s ===\n' "$pass" "$mode"
      MODE="$mode"
      run_mode || [ "$pass" = "1" ] || overall=1
    done
  done
  if [ "$overall" = "0" ]; then
    echo "ALL_MODES: PASS"
    exit 0
  fi
  echo "ALL_MODES: FAIL"
  exit 1
fi

run_mode
exit $?
