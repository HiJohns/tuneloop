#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3602.sh — evidence runner for #3602
#   定损补缴金额单一权威（面板 / 接受 / 支付计算 / prepay）+ 双端支付小票 + 确认框
#
# 用法：bash scripts/verify-3602.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]
#   r1  docs/evidence/3602/R1-backend-single-source.txt
#       Go: TestDamageShortfall3602_SingleSource + TestDamageReceipt3602_DepositBreakdown
#   r2  docs/evidence/3602/R2-prepay-and-regression.txt
#       Go: TestDamagePrepay3602_ServerPriced + go build ./... + 既有 11 项定向回归
#   r3  docs/evidence/3602/R3-h5-payment-receipt.txt
#       vitest render: H5 Payment.jsx damage 小票（扁平全分）
#   r4  docs/evidence/3602/R4-weapp-payment-receipt.txt
#       vitest render: weapp Payment.jsx damage 小票
#   r5  docs/evidence/3602/R5-confirm-and-message.txt
#       vitest render: OrderDetail H5/weapp 确认框 + MessageDetail 方向/确认/跳转
#   r6  docs/evidence/3602/R6-eslint.txt
#       Node 22 eslint 6 个文件（exit 0 / no-undef=0）
#   r7  docs/evidence/3602/R7-docs.txt
#       三篇用例/记账文档规则静态核对
#   all 顺序生成 r1..r7 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3602/plan.md）。
#   * 重命令（go build/test / vitest / eslint）经 heavy-run.sh --scope host 单条持锁。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    *)
      echo "usage: bash scripts/verify-3602.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3602.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3602
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3602}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3602}"
MAIN_ROOT="$(dirname "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || git -C "$REPO" rev-parse --git-common-dir)")"
export TMPDIR="${TMPDIR:-$MAIN_ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
unset TUNELOOP_TEST_ALLOW_SKIP
mkdir -p "$TMPDIR" "$GOCACHE"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-HEAD}"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() { # tok <log> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-backend-single-source.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-prepay-and-regression.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-h5-payment-receipt.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-weapp-payment-receipt.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-confirm-and-message.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-eslint.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-docs.txt" ;;
  esac
}

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

run_row() { # run_row <row> ; writes body to stdout
  local row="$1"
  case "$row" in
    r1)
      local log="$WORK/r1-go.log" rc=0 failed=0 token
      ( cd "$REPO/backend" && heavy go test ./handlers \
          -run '^(TestDamageShortfall3602_SingleSource|TestDamageReceipt3602_DepositBreakdown)$' \
          -count=1 -v ) > "$log" 2>&1 || rc=$?
      info "r1 go_test_exit=$rc"
      local tokens=(D3602_PANEL_SHORTFALL D3602_PAYCALC_AMOUNT D3602_AGREE_PENDING D3602_SINGLE_SOURCE D3602_RECEIPT_KEYS D3602_RECEIPT_SUM_OK D3602_OLD_AMOUNT_ABSENT)
      local expected=(11000 11000 11000 1 1 1 1)
      local i
      for ((i = 0; i < ${#tokens[@]}; i++)); do
        token="${tokens[$i]}"
        emit "$token" "$(tok "$log" "$token")"
        expect "$token" "$(tok "$log" "$token")" "${expected[$i]}" || failed=1
      done
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# go test failure tail:" >&2
        tail -n 40 "$log" >&2 || true
      fi
      return "$failed"
      ;;
    r2)
      local log="$WORK/r2-prepay.log" reg_log="$WORK/r2-reg.log" build_log="$WORK/r2-build.log"
      local rc=0 reg_rc=0 build_rc=0 failed=0 token
      ( cd "$REPO/backend" && heavy go test ./handlers \
          -run '^TestDamagePrepay3602_ServerPriced$' -count=1 -v ) > "$log" 2>&1 || rc=$?
      ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
      ( cd "$REPO/backend" && heavy go test ./handlers -count=1 \
          -run '^(TestAgreeDamage_CustomerNoTenant|TestAgreeDamage_ShortfallPositive|TestAgreeDamage_IdempotentGuard|TestGetNotificationDetail_DamageRef_RefundShape|TestGetNotificationDetail_DamageRef_ShortfallShape|TestLoadDamagePayment_IdCompat|TestDamagePanel_DisputeIsolation_3291|TestGetOrder_DamagePanel|TestGetOrder_DamagePanel_FromDamageReport|TestDamagePayment3551_NoAutoRefund|TestComputeSettlement_NoAppealFullDeduction_3291)$' \
          ) > "$reg_log" 2>&1 || reg_rc=$?

      local go_exit=0
      if [ "$rc" -eq 0 ]; then go_exit=0; else go_exit=1; fi
      local reg_exit=0
      if [ "$reg_rc" -eq 0 ]; then reg_exit=0; else reg_exit=1; fi
      local build_exit=0
      if [ "$build_rc" -eq 0 ]; then build_exit=0; else build_exit=1; fi

      info "r2 prepay_test_rc=$rc build_rc=$build_rc regression_rc=$reg_rc"
      emit D3602_PREPAY_AMOUNT "$(tok "$log" D3602_PREPAY_AMOUNT)"
      emit D3602_PREPAY_STALE_IGNORED "$(tok "$log" D3602_PREPAY_STALE_IGNORED)"
      emit D3602_GO_BUILD_EXIT "$build_exit"
      emit D3602_REGRESSION_EXIT "$reg_exit"
      expect D3602_PREPAY_AMOUNT "$(tok "$log" D3602_PREPAY_AMOUNT)" 11000 || failed=1
      expect D3602_PREPAY_STALE_IGNORED "$(tok "$log" D3602_PREPAY_STALE_IGNORED)" 1 || failed=1
      expect D3602_GO_BUILD_EXIT "$build_exit" 0 || failed=1
      expect D3602_REGRESSION_EXIT "$reg_exit" 0 || failed=1
      [ "$rc" -eq 0 ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# prepay test failure tail:" >&2
        tail -n 30 "$log" >&2 || true
      fi
      if [ "$reg_rc" -ne 0 ]; then
        echo "# regression failure tail:" >&2
        tail -n 30 "$reg_log" >&2 || true
      fi
      if [ "$build_rc" -ne 0 ]; then
        echo "# build failure tail:" >&2
        tail -n 20 "$build_log" >&2 || true
      fi
      return "$failed"
      ;;
    r3|r4|r5)
      if ! ensure_frontend_deps; then return 2; fi
      local pattern label tokens expected_str
      case "$row" in
        r3) pattern="R3 "; tokens=(H3602_H5_RENDER H3602_H5_ROWS_OK H3602_H5_PAY_110 H3602_H5_NO_030 H3602_H5_NO_180); expected_str="1 1 1 1 1" ;;
        r4) pattern="R4 "; tokens=(W3602_W_RENDER W3602_W_ROWS_OK W3602_W_PAY_110 W3602_W_NO_030 W3602_W_NO_180); expected_str="1 1 1 1 1" ;;
        r5) pattern="R5 "; tokens=(C3602_RENDER C3602_ORDER_H5_CONFIRM_110 C3602_ORDER_W_CONFIRM_110 C3602_MSG_DIRECTION_110 C3602_MSG_CONFIRM_110 C3602_MSG_PAY_110 C3602_MSG_NAV_PAYMENT); expected_str="1 1 1 1 1 1 1" ;;
      esac
      local log="$WORK/$row-vitest.log" rc=0 failed=0 i token
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/damage-receipt-3602.test.jsx -t "$pattern"
      ) > "$log" 2>&1 || rc=$?
      sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | grep -E '^[HW]3602_[A-Z0-9_]+=|^C3602_[A-Z0-9_]+=' > "$WORK/$row-tokens.txt" || true
      info "$row vitest_exit=$rc"
      local exps=($expected_str)
      for ((i = 0; i < ${#tokens[@]}; i++)); do
        token="${tokens[$i]}"
        local v
        v="$(tok "$WORK/$row-tokens.txt" "$token")"
        emit "$token" "$v"
        expect "$token" "$v" "${exps[$i]}" || failed=1
      done
      [ "$rc" = "0" ] || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# vitest failure tail:" >&2
        sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 60 >&2 || true
      fi
      return "$failed"
      ;;
    r6)
      if ! ensure_frontend_deps; then return 2; fi
      local log="$WORK/r6-eslint.log" json="$WORK/r6-eslint.json" rc=0 failed=0
      local files=(
        src/pages/Payment.jsx
        src/pages-weapp/payment/Payment.jsx
        src/pages/OrderDetail.jsx
        src/pages-weapp/order-detail/OrderDetail.jsx
        src/pages/MessageDetail.jsx
        scripts/page-smoke/damage-receipt-3602.test.jsx
      )
      (
        cd "$MOBILE_DIR" || exit 2
        node22_env >/dev/null || exit 2
        heavy ./node_modules/.bin/eslint --no-ignore -f json -o "$json" "${files[@]}"
      ) > "$log" 2>&1 || rc=$?
      local no_undef=0
      if node22_env >/dev/null 2>&1; then
        no_undef="$(node -e '
          const fs = require("fs");
          let n = 0;
          try {
            const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
            for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
          } catch (e) { console.log("PARSE_ERROR"); process.exit(0); }
          console.log(n);
        ' "$json" 2>/dev/null || echo PARSE_ERROR)"
      fi
      local eslint_exit=0
      if [ "$rc" -eq 0 ]; then eslint_exit=0; else eslint_exit=1; fi
      info "r6 eslint_rc=$rc no_undef=$no_undef"
      emit F3602_ESLINT_EXIT "$eslint_exit"
      emit F3602_NO_UNDEF "$no_undef"
      expect F3602_ESLINT_EXIT "$eslint_exit" 0 || failed=1
      expect F3602_NO_UNDEF "$no_undef" 0 || failed=1
      if [ "$rc" -ne 0 ]; then
        echo "# eslint output tail:" >&2
        tail -n 30 "$log" >&2 || true
      fi
      return "$failed"
      ;;
    r7)
      local cases="docs/cases/cases.md" lease="docs/cases/lease.md" rules="docs/cases/settlement-accounting-rules.md"
      local single=0 receipt=0 prepay=0
      if grep -Fq 'computeDamageBreakdown' "$cases" && grep -Fq 'computeDamageBreakdown' "$rules" \
        && ! grep -Fq '需补付 = max(0, 损失评估金额 - 押金)' "$cases"; then
        single=1
      fi
      if grep -Fq 'rent_subtotal + shipping_fee + damage_amount - paid_total' "$cases" \
        && grep -Fq '全部为分' "$cases"; then
        receipt=1
      fi
      if grep -Fq 'POST /api/pay/prepay' "$lease" && grep -Fq '服务端定价' "$lease" \
        && grep -Fq 'POST /api/pay/prepay' "$rules" && grep -Fq '服务端定价' "$rules"; then
        prepay=1
      fi
      info "r7 single_source=$single receipt=$receipt prepay=$prepay"
      emit DOC3602_SINGLE_SOURCE_RULE "$single"
      emit DOC3602_RECEIPT_RULE "$receipt"
      emit DOC3602_PREPAY_RULE "$prepay"
      local failed=0
      expect DOC3602_SINGLE_SOURCE_RULE "$single" 1 || failed=1
      expect DOC3602_RECEIPT_RULE "$receipt" 1 || failed=1
      expect DOC3602_PREPAY_RULE "$prepay" 1 || failed=1
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6 r7; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
