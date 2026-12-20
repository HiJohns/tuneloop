package services_test

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func refundSpecNonZero(s services.RefundSpec) int {
	if s != (services.RefundSpec{}) {
		return 1
	}
	return 0
}

// R1：ComputeRefundSpec 任何校验失败返回零值结果 + 限额不变量负例。
func TestComputeRefundSpecFailClosed3583(t *testing.T) {
	partial := 0

	// 1) 非法输入 → ErrSettlementInvalidInput + 零值。
	invalid, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents: -1, RatioNum: 0, RatioDen: 1,
	})
	invalidZero := 0
	if errors.Is(err, services.ErrSettlementInvalidInput) && invalid == (services.RefundSpec{}) {
		invalidZero = 1
	}
	partial += refundSpecNonZero(invalid)

	// 2) 守恒破坏 → ErrSettlementInvariantViolation + 零值。
	conservation, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents:            250000,
		PUsedPoints:                  900,
		RentCashPaidNetCents:         160000,
		DepositCashCollectedNetCents: 50000,
		DepositHeldCents:             50000,
		CashPaidNetCents:             160000, // 漏算押金 → 守恒失败
		RatioNum:                     3,
		RatioDen:                     10,
	})
	conservationZero := 0
	if errors.Is(err, services.ErrSettlementInvariantViolation) && conservation == (services.RefundSpec{}) {
		conservationZero = 1
	}
	partial += refundSpecNonZero(conservation)

	// 2b) 点→分换算溢出 → ErrSettlementOverflow + 零值（不得回绕后误判通过）。
	overflow, err := services.ComputeRefundSpec(services.RefundSpecInput{
		PUsedPoints: math.MaxInt64,
		RatioNum:    0,
		RatioDen:    1,
	})
	overflowZero := 0
	if errors.Is(err, services.ErrSettlementOverflow) && overflow == (services.RefundSpec{}) {
		overflowZero = 1
	}
	partial += refundSpecNonZero(overflow)

	// 3) 现金退款限额破坏（仅现金限额违约：PUsed=1 点全部消耗，
	//    refundable=100 > cash_paid=50，但 refundTotal=100 <= paidTotal=150）。
	cashLimit, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents:    100,
		PUsedPoints:          1,
		RentCashPaidNetCents: 0,
		DepositHeldCents:     100,
		CashPaidNetCents:     50,
		RatioNum:             1,
		RatioDen:             1,
	})
	cashLimitErr := 0
	if errors.Is(err, services.ErrSettlementInvariantViolation) && cashLimit == (services.RefundSpec{}) &&
		strings.Contains(err.Error(), "cash refundable") {
		cashLimitErr = 1
	}
	partial += refundSpecNonZero(cashLimit)

	// 4) 退款合计限额破坏（仅命中合计限额分支：PUsed=100、比例 0、押金 100、
	//    现金实收 0；合计 10100 > 实付 10000，若合计守卫缺失会落到现金分支）。
	totalLimit, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents:    0,
		PUsedPoints:          100,
		RentCashPaidNetCents: 0,
		DepositHeldCents:     100,
		CashPaidNetCents:     0,
		RatioNum:             0,
		RatioDen:             1,
	})
	totalLimitErr := 0
	if errors.Is(err, services.ErrSettlementInvariantViolation) && totalLimit == (services.RefundSpec{}) &&
		strings.Contains(err.Error(), "total refund") {
		totalLimitErr = 1
	}
	partial += refundSpecNonZero(totalLimit)

	// 5) 合法 T23 对照：字段与守恒保持成功语义。
	t23, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents:            250000,
		PUsedPoints:                  900,
		RentCashPaidNetCents:         160000,
		DepositCashCollectedNetCents: 50000,
		DepositHeldCents:             50000,
		OtherFeeCents:                0,
		CashPaidNetCents:             210000,
		RatioNum:                     3,
		RatioDen:                     10,
	})
	validOK := 0
	if err == nil && t23.PCapPoints == 750 && t23.PRefundPoints == 150 &&
		t23.NetCashCents == 35000 && t23.ConservationOK {
		validOK = 1
	}

	fmt.Printf("REFUND_SPEC_INVALID_ZERO=%d\n", invalidZero)
	fmt.Printf("REFUND_SPEC_CONSERVATION_ZERO=%d\n", conservationZero)
	fmt.Printf("REFUND_SPEC_OVERFLOW_ZERO=%d\n", overflowZero)
	fmt.Printf("REFUND_SPEC_CASH_LIMIT_ERROR=%d\n", cashLimitErr)
	fmt.Printf("REFUND_SPEC_TOTAL_LIMIT_ERROR=%d\n", totalLimitErr)
	fmt.Printf("REFUND_SPEC_VALID_OK=%d\n", validOK)
	fmt.Printf("REFUND_SPEC_PARTIAL_FIELDS=%d\n", partial)

	require.Equal(t, 1, invalidZero, "invalid input must fail-closed with zero value")
	require.Equal(t, 1, conservationZero, "conservation failure must fail-closed with zero value")
	require.Equal(t, 1, overflowZero, "points-to-cents overflow must fail-closed with zero value")
	require.Equal(t, 1, cashLimitErr, "cash limit violation must fail-closed with zero value")
	require.Equal(t, 1, totalLimitErr, "total limit violation must fail-closed with zero value")
	require.Equal(t, 1, validOK, "valid T23 input must remain successful")
	require.Equal(t, 0, partial, "no failure path may return partial RefundSpec fields")
}

func baseSettlementInput3583(days int, cash, rentPaid, deposit, pointsStored int64) services.SettlementInput {
	return services.SettlementInput{
		SettlementID:                 "settle-3583",
		OrderID:                      "order-3583",
		SettlementVersion:            1,
		RatioNum:                     3,
		RatioDen:                     10,
		RatioSource:                  services.RatioSourceSnapshot,
		PricingPolicyVersion:         "policy-v1",
		DailyRateCents:               10000,
		PricingTiers:                 []services.PricingTier{{DaysMax: 30, DiscountPercent: 0}, {DaysMax: -1, DiscountPercent: 0}},
		ActualDays:                   days,
		GiftPointsUsedStoredCents:    pointsStored,
		CashPaidCents:                cash,
		RentCashPaidNetCents:         rentPaid,
		DepositCashCollectedNetCents: deposit,
		DepositHeldCents:             deposit,
	}
}

// R2：SettlementCalculator fail-closed + 限额不变量负例。
func TestSettlementCalculatorFailClosed3583(t *testing.T) {
	calc := services.NewSettlementCalculator()

	base := func() services.SettlementInput {
		in := baseSettlementInput3583(28, 210000, 160000, 50000, 90000)
		in.CouponDiscountCents = 30000
		return in
	}

	// 输入非法
	inInvalid := base()
	inInvalid.RatioDen = 0
	resInvalid, errInvalid := calc.Calculate(inInvalid)
	inputErrNil := 0
	if resInvalid == nil && errors.Is(errInvalid, services.ErrSettlementInvalidInput) {
		inputErrNil = 1
	}

	// 守恒破坏
	inCons := base()
	inCons.CashPaidCents = 1
	resCons, errCons := calc.Calculate(inCons)
	consErrNil := 0
	if resCons == nil && errors.Is(errCons, services.ErrSettlementInvariantViolation) {
		consErrNil = 1
	}

	// 现金限额破坏（仅现金限额违约：PUsed=1000 点按比例消耗 750 点，
	// refundable=100000 > cash_paid=50000，但 refundTotal=125000 <= paidTotal=150000）。
	inCash := base()
	inCash.GiftPointsUsedStoredCents = 100000 // 1000 点
	inCash.RentCashPaidNetCents = 0
	inCash.DepositCashCollectedNetCents = 0
	inCash.DepositHeldCents = 100000
	inCash.CashPaidCents = 50000
	resCash, errCash := calc.Calculate(inCash)
	cashErrNil := 0
	if resCash == nil && errors.Is(errCash, services.ErrSettlementInvariantViolation) &&
		strings.Contains(errCash.Error(), "cash refundable") {
		cashErrNil = 1
	}

	// 退款合计限额破坏（合计 200000 > 实付 100000；若合计守卫缺失会落到现金分支）。
	inTotal := base()
	inTotal.RatioNum = 0 // cap=0 → 1000 点全部退还
	inTotal.GiftPointsUsedStoredCents = 100000
	inTotal.RentCashPaidNetCents = 0
	inTotal.DepositCashCollectedNetCents = 0
	inTotal.DepositHeldCents = 100000
	inTotal.CashPaidCents = 0
	resTotal, errTotal := calc.Calculate(inTotal)
	totalErrNil := 0
	if resTotal == nil && errors.Is(errTotal, services.ErrSettlementInvariantViolation) &&
		strings.Contains(errTotal.Error(), "total refund") {
		totalErrNil = 1
	}

	// 合法 T23
	inT23 := base()
	resT23, errT23 := calc.Calculate(inT23)
	validT23 := 0
	if errT23 == nil && resT23 != nil &&
		resT23.GiftPointsCap == 750 && resT23.GiftPointsRefunded == 150 &&
		resT23.NetCashCents == 35000 && resT23.CashRefundableCents == 50000 {
		validT23 = 1
	}
	limitOK := 0
	if resT23 != nil {
		refundTotal := resT23.CashRefundableCents + services.StoredCentsFromPoints(resT23.GiftPointsRefunded)
		paidTotal := inT23.CashPaidCents + services.StoredCentsFromPoints(resT23.GiftPointsUsed)
		if resT23.CashRefundableCents <= inT23.CashPaidCents && refundTotal <= paidTotal {
			limitOK = 1
		}
	}

	fmt.Printf("CALC_INPUT_ERROR_NIL=%d\n", inputErrNil)
	fmt.Printf("CALC_CONSERVATION_ERROR_NIL=%d\n", consErrNil)
	fmt.Printf("CALC_CASH_LIMIT_ERROR_NIL=%d\n", cashErrNil)
	fmt.Printf("CALC_TOTAL_LIMIT_ERROR_NIL=%d\n", totalErrNil)
	fmt.Printf("CALC_VALID_T23_OK=%d\n", validT23)
	fmt.Printf("CALC_LIMIT_INVARIANT_OK=%d\n", limitOK)

	require.Equal(t, 1, inputErrNil, "invalid input must return nil result + error")
	require.Equal(t, 1, consErrNil, "conservation failure must return nil result + error")
	require.Equal(t, 1, cashErrNil, "cash limit violation must return nil result + error")
	require.Equal(t, 1, totalErrNil, "total limit violation must return nil result + error")
	require.Equal(t, 1, validT23, "valid T23 calculation must pass")
	require.Equal(t, 1, limitOK, "valid T23 result must satisfy limit invariants")
}

// R2：共享截图 fixture 字段与合法输入不产生 185 分 / 1.85 元混账。
func TestGiftPointScreenshotFixture3583(t *testing.T) {
	fx := testutil.GiftPointScreenshotFixture()
	match := 0
	if fx.RentCents == 5 && fx.DepositCents == 100 && fx.ShippingCents == 10 &&
		fx.GiftPoints == 1 && fx.RatioNum == 1 && fx.RatioDen == 1 {
		match = 1
	}

	spec, err := services.ComputeRefundSpec(fx.ValidRefundSpecInput())
	require.NoError(t, err, "screenshot fixture valid input must succeed")
	require.True(t, spec.ConservationOK)

	conservationOK := 0
	if spec.ConservationOK {
		conservationOK = 1
	}
	raw, _ := json.Marshal(spec)
	text := string(raw)
	no185 := 0
	if !strings.Contains(text, "185") && !strings.Contains(text, "1.85") {
		no185 = 1
	}

	fmt.Printf("SCREENSHOT_FIXTURE_MATCH=%d\n", match)
	fmt.Printf("SCREENSHOT_SPEC_CAP_POINTS=%d\n", spec.PCapPoints)
	fmt.Printf("SCREENSHOT_SPEC_P_REFUND=%d\n", spec.PRefundPoints)
	fmt.Printf("SCREENSHOT_SPEC_PAYABLE_SHORTFALL=%d\n", spec.PayableShortfallCents)
	fmt.Printf("SCREENSHOT_SPEC_CASH_REFUNDABLE=%d\n", spec.CashRefundableCents)
	fmt.Printf("SCREENSHOT_SPEC_CONSERVATION_OK=%d\n", conservationOK)

	require.Equal(t, 1, match, "screenshot fixture params must match frozen 5/100/10/1/1/1")
	require.Equal(t, int64(0), spec.PCapPoints)
	require.Equal(t, int64(1), spec.PRefundPoints)
	require.Equal(t, int64(10), spec.PayableShortfallCents)
	require.Equal(t, int64(0), spec.CashRefundableCents)
	require.Equal(t, 1, no185, "screenshot legal result must not contain 185/1.85 mix-up: %s", text)
}
