package testutil

import "tuneloop-backend/services"

// GiftPointScreenshotParams 是 #3578 截图测试单的冻结参数基线，供
// services 与 handlers 测试共同消费（#3583 D4 唯一共享 fixture）。
type GiftPointScreenshotParams struct {
	RentCents     int64 // 5
	DepositCents  int64 // 100
	ShippingCents int64 // 10
	GiftPoints    int64 // 1 (1 点 = 100 分)
	RatioNum      int64 // 1
	RatioDen      int64 // 1
}

// GiftPointScreenshotFixture 返回冻结的截图单参数。
func GiftPointScreenshotFixture() GiftPointScreenshotParams {
	return GiftPointScreenshotParams{
		RentCents:     5,
		DepositCents:  100,
		ShippingCents: 10,
		GiftPoints:    1,
		RatioNum:      1,
		RatioDen:      1,
	}
}

// ValidRefundSpecInput 按截图参数构造合法的结算输入（押金不持有、现金实收
// 仅 5 分）。注意：由订单行推导出的 handler 输入（守恒失败）不由此方法返回。
func (f GiftPointScreenshotParams) ValidRefundSpecInput() services.RefundSpecInput {
	return services.RefundSpecInput{
		RAfterCouponCents:            f.RentCents,
		PUsedPoints:                  f.GiftPoints,
		RentCashPaidNetCents:         f.RentCents,
		DepositCashCollectedNetCents: 0,
		DepositHeldCents:             0,
		OtherFeeCents:                f.ShippingCents,
		CashPaidNetCents:             f.RentCents,
		RatioNum:                     f.RatioNum,
		RatioDen:                     f.RatioDen,
	}
}
