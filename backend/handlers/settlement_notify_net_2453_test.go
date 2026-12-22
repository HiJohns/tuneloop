package handlers

// #2453/#3709：通知/收据/action_data 金额使用执行净额，乐币与现金分列为
// 分账户字段（不得混加为单一「实际退款合计」）。

import (
	"encoding/json"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

// R1：#2339 形状（毛退 500 / 毛补 460 / net 40 / 赠点 160 点）。
func TestBuildRefundReceipt_NetCash_2453(t *testing.T) {
	db := setupRefundNotifyTables(t)
	order := models.Order{ID: uuid.New().String()}
	s := &settlementResult{
		CashRefundable:             500,
		CashRefundableGross:        500,
		PayableShortfall:           460,
		PayableShortfallGross:      460,
		CashRefundableGrossCents:   50000,
		PayableShortfallGrossCents: 46000,
		NetCash:                    40,
		NetCashCents:               4000,
		NetCashDirection:           "refund",
		CashRefundableCents:        4000,
		CashPaidCollectedCents:     66000,
		PointsRefundPoints:         160,
		PointsRefundedCents:        16000,
		GiftPointsRefunded:         160,
		AfterCouponRentCents:       0,
		PayableTotalCents:          0,
		ActualDays:                 28,
	}
	receipt := buildRefundReceipt(db, order, s)

	require.Contains(t, receipt, "退回微信：¥40.00", "实际退款 = net_cash")
	require.Contains(t, receipt, "乐币退还：160 点（面值 ¥160.00）", "乐币退还单列")
	require.NotContains(t, receipt, "实际退款合计", "不得混加乐币与现金为退款合计")
	require.NotContains(t, receipt, "退回微信：¥500.00", "毛额不得冒充实际退款")
	require.NotContains(t, receipt, "退回微信：¥200.00", "net+赠点不得冒充现金退款")
	require.NotContains(t, receipt, "仅")
}

// R2：action_data 退款/补缴金额 = 净额并带分账户字段；正负 net 均可判别。
func TestBuildRefundActionData_NetCash_2453(t *testing.T) {
	db := setupRefundNotifyTables(t)
	order := models.Order{ID: uuid.New().String()}

	positive := &settlementResult{
		CashRefundable:             500,
		CashRefundableGrossCents:   50000,
		PayableShortfall:           460,
		PayableShortfallGrossCents: 46000,
		NetCash:                    40,
		NetCashCents:               4000,
		NetCashDirection:           "refund",
		CashRefundableCents:        4000,
		PointsRefundPoints:         160,
		PointsRefundedCents:        16000,
		GiftPointsRefunded:         160,
	}
	var ad map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(buildRefundActionData(db, order, positive)), &ad))
	require.EqualValues(t, 4000, ad["refund_cents"], "refund = net 40 元 = 4000 分")
	require.EqualValues(t, 0, ad["shortfall_cents"])
	require.EqualValues(t, 16000, ad["gift_refund_cents"])
	require.EqualValues(t, 160, ad["points_refunded_points"])
	require.Equal(t, "refund", ad["net_cash_direction"])
	require.EqualValues(t, 50000, ad["cash_refundable_gross_cents"])
	require.EqualValues(t, 46000, ad["payable_shortfall_gross_cents"])

	negative := &settlementResult{
		CashRefundable:             0,
		PayableShortfall:           1.00,
		NetCash:                    -0.28,
		NetCashCents:               -28,
		NetCashDirection:           "shortfall",
		CashShortfallCents:         28,
		PayableShortfallGrossCents: 100,
	}
	require.NoError(t, json.Unmarshal([]byte(buildRefundActionData(db, order, negative)), &ad))
	require.EqualValues(t, 0, ad["refund_cents"])
	require.EqualValues(t, 28, ad["shortfall_cents"], "补缴 = −net 0.28 元 = 28 分")
	require.EqualValues(t, 0, ad["gift_refund_cents"])
	require.Equal(t, "shortfall", ad["net_cash_direction"])
	require.EqualValues(t, 100, ad["payable_shortfall_gross_cents"])
}

// R3：补缴文本 = −NetCash，按分账户明细，不出现退款进度。
func TestBuildShortfallBreakdownText_NetCash_2453(t *testing.T) {
	order := models.Order{}
	s := &settlementResult{
		RentPayable:             0.36,
		PayableShortfall:        1.00,
		NetCash:                 -0.28,
		NetCashCents:            -28,
		CashShortfallCents:      28,
		NetCashDirection:        "shortfall",
		AfterCouponRentCents:    36,
		PayableOverdueFeeCents:  0,
		PayableShippingFeeCents: 0,
		PayableDamageFeeCents:   0,
		PayableTotalCents:       100,
		GiftPointsRefunded:      0,
	}
	text := buildShortfallBreakdownText(order, s)
	require.Contains(t, text, "需补缴：¥0.28", "补缴结论 = −net_cash")
	require.NotContains(t, text, "需补缴：¥1.00", "毛额不得冒充实际补缴")
	require.Contains(t, text, "已收现金：", "补缴明细按现金分账户")
	require.NotContains(t, text, "退款", "补缴通知不得引用退款进度")
}
