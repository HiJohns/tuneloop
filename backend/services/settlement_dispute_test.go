package services

// #3291：争议金额隔离的单一公式出口 + 计算器 T24 生产夹具。
//
// 本文件把可判定的 `TOKEN=VALUE` 打到 stdout 行首（沿用
// transit_site_name_2674_test.go 风格），供 scripts/verify-3291.sh 采集：
//   TestSplitDisputedDeductions_3291          → SPLIT_OK / SPLIT_NEG_REJECT / SPLIT_OVER_REJECT
//   TestSettlementCalculatorDisputeIsolation_3291 → CALC_DISPUTED / CALC_UNDISPUTED /
//                                                  CALC_DEPOSIT_REFUND / CALC_NET_CASH

import (
	"errors"
	"fmt"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// TestSplitDisputedDeductions_3291：正常 / 负数拒绝 / 越界拒绝。
// 越界必须报错而**不是** clamp（负例 SPLIT_OVER_REJECT=1 守护）。
func TestSplitDisputedDeductions_3291(t *testing.T) {
	cases := []struct {
		total    int64
		disputed int64
	}{
		{40000, 0},
		{40000, 30000},
		{40000, 40000},
		{0, 0},
	}
	ok := 0
	for _, c := range cases {
		got, err := SplitDisputedDeductions(c.total, c.disputed)
		require.NoError(t, err, "total=%d disputed=%d", c.total, c.disputed)
		assert.EqualValues(t, c.total-c.disputed, got,
			"undisputed = total - disputed (total=%d disputed=%d)", c.total, c.disputed)
		ok++
	}
	assert.Equal(t, len(cases), ok)
	fmt.Printf("SPLIT_OK=%d\n", 1)

	negReject := 1
	if _, err := SplitDisputedDeductions(40000, -1); err == nil || !errors.Is(err, ErrSettlementInvalidInput) {
		negReject = 0
	}
	if _, err := SplitDisputedDeductions(-1, 0); err == nil || !errors.Is(err, ErrSettlementInvalidInput) {
		negReject = 0
	}
	fmt.Printf("SPLIT_NEG_REJECT=%d\n", negReject)

	// 越界必须报错而**不是** clamp（返回 0 就是被静默抹平）。
	overReject := 1
	if _, err := SplitDisputedDeductions(40000, 40001); err == nil || !errors.Is(err, ErrSettlementInvalidInput) {
		overReject = 0
	}
	if got, err := SplitDisputedDeductions(40000, 40001); err == nil || got != 0 {
		overReject = 0
	}
	fmt.Printf("SPLIT_OVER_REJECT=%d\n", overReject)

	assert.Equal(t, 1, negReject, "negative inputs must be rejected with ErrSettlementInvalidInput")
	assert.Equal(t, 1, overReject, "disputed > total must be rejected (no silent clamp)")
}

// TestSettlementCalculatorDisputeIsolation_3291：T24 生产夹具（§1.8）跑计算器，
// 断言分账户各项 + 守恒式通过。
//
// 推演（分）：deductions_total=40000（逾期 10000 + 定损 30000）；disputed=30000；
// undisputed=10000；deposit_deductions=min(50000,10000)=10000；deposit_refund=40000；
// 租金实收 10000 = 应收 10000 → 租金差额 0；net_cash=40000。
func TestSettlementCalculatorDisputeIsolation_3291(t *testing.T) {
	in := SettlementInput{
		SettlementID:                 "settle-3291",
		OrderID:                      "order-3291",
		SettlementVersion:            1,
		RatioNum:                     3,
		RatioDen:                     10,
		RatioSource:                  RatioSourceSnapshot,
		PricingPolicyVersion:         "policy-v1",
		DailyRateCents:               10000,
		PricingTiers:                 []PricingTier{{DaysMax: 30, DiscountPercent: 0}, {DaysMax: -1, DiscountPercent: 0}},
		ActualDays:                   1,
		GiftPointsUsedStoredCents:    0,
		CashPaidCents:                60000, // 租金 10000 + 押金 50000
		RentCashPaidNetCents:         10000,
		DepositCashCollectedNetCents: 50000,
		DepositHeldCents:             50000,
		OverduePenaltyCents:          10000,
		DamageFeeCents:               30000,
		LogisticsFeeCents:            0,
		DisputedAmountCents:          30000,
		DisputeStatus:                DisputeStatusPending,
		DisputeReferenceID:           "appeal-3291",
	}

	res, err := NewSettlementCalculator().Calculate(in)
	require.NoError(t, err, "T24 fixture must satisfy the conservation invariant")
	require.NotNil(t, res)

	assert.EqualValues(t, int64(40000), res.DeductionsTotalCents, "deductions_total = 10000 + 30000")
	assert.EqualValues(t, int64(30000), res.DisputedAmountCents, "disputed stays isolated")
	assert.EqualValues(t, int64(10000), res.UndisputedDeductionsCents, "undisputed = 40000 - 30000")
	assert.EqualValues(t, int64(10000), res.DepositDeductionsCents, "only undisputed hits the deposit")
	assert.EqualValues(t, int64(40000), res.DepositRefundCents, "50000 - 10000")
	assert.EqualValues(t, int64(40000), res.NetCashCents)
	assert.EqualValues(t, DisputeStatusPending, res.DisputeStatus)
	assert.EqualValues(t, "appeal-3291", res.DisputeReferenceID)

	fmt.Printf("CALC_DISPUTED=%d\n", res.DisputedAmountCents)
	fmt.Printf("CALC_UNDISPUTED=%d\n", res.UndisputedDeductionsCents)
	fmt.Printf("CALC_DEPOSIT_REFUND=%d\n", res.DepositRefundCents)
	fmt.Printf("CALC_NET_CASH=%d\n", res.NetCashCents)
}
