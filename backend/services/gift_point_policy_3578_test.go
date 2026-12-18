package services_test

import (
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/services"
)

func TestGiftPointRefundPolicy3578(t *testing.T) {
	// 1. 截图单参数：租金 5 分、押金 100 分、物流 10 分、乐币 1 点（100 分）、ratio=1/1。
	//    cap 只能基于券后租金 5 分 => floor(5*1/(100*1)) = 0 点；1 点超过 cap 被拒绝。
	capPoints, err := services.CalcPointsCap(5, 1, 1)
	require.NoError(t, err)
	require.Equal(t, int64(0), capPoints, "screenshot cap must be 0 when rent=5 cents")
	giftRejected := 0
	if int64(100) > capPoints*100 {
		giftRejected = 1
	}
	require.Equal(t, 1, giftRejected, "1 gift point (100 cents) must exceed cap 0")
	t.Logf("SETTLE_SCREENSHOT_CAP_POINTS=%d", capPoints)
	t.Logf("SETTLE_SCREENSHOT_GIFT_REJECTED=%d", giftRejected)

	// 2. 正常返还：30 天租金 300000 分、无券、ratio=3/10、p_used=900、
	//    租金现金实收 210000 分、押金 50000 分、cash_paid=260000、other_fee=0。
	//    cap=900、p_refund=0；正常返还只退押金，现金退款 50000 全部为押金。
	normal, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents:            300000,
		PUsedPoints:                  900,
		RentCashPaidNetCents:         210000,
		DepositCashCollectedNetCents: 50000,
		DepositHeldCents:             50000,
		OtherFeeCents:                0,
		CashPaidNetCents:             260000,
		RatioNum:                     3,
		RatioDen:                     10,
	})
	require.NoError(t, err, "normal return ComputeRefundSpec must succeed")
	require.True(t, normal.ConservationOK, "normal return conservation must hold")
	require.Equal(t, int64(0), normal.PRefundPoints, "normal return p_refund must be 0")
	require.Equal(t, int64(50000), normal.CashRefundableCents)
	require.Equal(t, int64(50000), normal.DepositRefundCents)
	require.Equal(t, int64(0), normal.RentRefundCents)
	require.Equal(t, int64(50000), normal.NetCashCents)
	t.Logf("SETTLE_NORMAL_P_REFUND_POINTS=%d", normal.PRefundPoints)
	t.Logf("SETTLE_NORMAL_CASH_REFUNDABLE_CENTS=%d", normal.CashRefundableCents)
	t.Logf("SETTLE_NORMAL_DEPOSIT_REFUND_CENTS=%d", normal.DepositRefundCents)
	normalConservation := 0
	if normal.ConservationOK {
		normalConservation = 1
	}
	t.Logf("SETTLE_NORMAL_CONSERVATION_OK=%d", normalConservation)

	// 3. 提前归还：28 天 R_after_coupon=280000、同比例/已用点/实收/押金。
	//    cap=840、p_refund=60、rent_refund=14000、deposit_refund=50000、
	//    cash_refundable=64000、net_cash=64000。
	early, err := services.ComputeRefundSpec(services.RefundSpecInput{
		RAfterCouponCents:            280000,
		PUsedPoints:                  900,
		RentCashPaidNetCents:         210000,
		DepositCashCollectedNetCents: 50000,
		DepositHeldCents:             50000,
		OtherFeeCents:                0,
		CashPaidNetCents:             260000,
		RatioNum:                     3,
		RatioDen:                     10,
	})
	require.NoError(t, err, "early return ComputeRefundSpec must succeed")
	require.True(t, early.ConservationOK, "early return conservation must hold")
	require.Equal(t, int64(840), early.PCapPoints)
	require.Equal(t, int64(60), early.PRefundPoints)
	require.Equal(t, int64(14000), early.RentRefundCents)
	require.Equal(t, int64(50000), early.DepositRefundCents)
	require.Equal(t, int64(64000), early.CashRefundableCents)
	require.Equal(t, int64(64000), early.NetCashCents)
	t.Logf("SETTLE_EARLY_CAP_POINTS=%d", early.PCapPoints)
	t.Logf("SETTLE_EARLY_P_REFUND_POINTS=%d", early.PRefundPoints)
	t.Logf("SETTLE_EARLY_NET_CASH_CENTS=%d", early.NetCashCents)
	earlyConservation := 0
	if early.ConservationOK {
		earlyConservation = 1
	}
	t.Logf("SETTLE_EARLY_CONSERVATION_OK=%d", earlyConservation)
}
