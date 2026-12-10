#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_verify_2363_settlement.sh — red/green for the R2 receipt
# verifier (#2458): template must FAIL, a complete synthetic receipt must PASS.
#
# Usage: bash scripts/tests/test_verify_2363_settlement.sh
# Exit: 0 = both cases behaved as expected, 1 = mismatch.
# =============================================================================
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
VERIFY="$REPO/scripts/verify-2363-settlement.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-2363-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

fail=0

run_case() { # name expected_rc expected_status receipt
  local name="$1" want_rc="$2" want_status="$3" receipt="$4" out rc
  out="$(bash "$VERIFY" scenarios --receipt "$receipt" 2>&1)"
  rc=$?
  echo "--- $name (rc=$rc, want rc=$want_rc)"
  echo "$out" | sed 's/^/  /'
  if [ "$rc" != "$want_rc" ] || ! printf '%s\n' "$out" | grep -qx "R2_STATUS=$want_status"; then
    echo "FAIL: $name"
    fail=1
  fi
}

bash "$VERIFY" template --out "$WORK/template.md" >/dev/null || { echo "FAIL: template mode"; exit 1; }
run_case "template is incomplete" 1 FAIL "$WORK/template.md"

scenarios=(足额 历史少收 零押金 差额 续费 逾期 定损 券 乐币少用 乐币超用 争议 部分失败)
{
  echo "# R2 12 场景回执（合成自测）"
  echo
  echo "- 执行人：selftest"
  echo "- 日期：2026-12-10"
  echo "- 版本：1.0.115"
  echo
  echo "| 场景 | 订单号 | net_cash | 毛额 | 押金 | 券 | 赠点 | 实际退款 | 结论 |"
  echo "|---|---|---|---|---|---|---|---|---|"
  i=0
  for s in "${scenarios[@]}"; do
    i=$((i + 1))
    printf '| %s | YL20261201-%03d | 100.00 | 120.00 | 50.00 | 10.00 | 0.00 | 20.00 | PASS |\n' "$s" "$i"
  done
  echo
  echo "12/12 PASS"
} > "$WORK/pass.md"
run_case "complete receipt" 0 PASS "$WORK/pass.md"

if [ "$fail" = "0" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL"
exit 1
