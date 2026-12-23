package handlers

import (
	"math"

	"gorm.io/gorm"
	"tuneloop-backend/models"
)

// damageBreakdown 是定损补缴/退还金额的唯一计算产物（全部分/点，#3602/#3709）。
// #3709：全部分账户字段直接映射 computeSettlement 分账户结果，不再使用
// paidTotal − due 混合公式（乐币面值与现金不再混加）。
type damageBreakdown struct {
	RentCents                  int64 // 券后实际租金（分）
	ShippingCents              int64
	DamageCents                int64 // override 或未争议定损（分）
	DepositCents               int64
	PaidTotalCents             int64 // 现金支付期实收（不含乐币面值）
	CashPaidNetCents           int64
	DepositDeductionCents      int64
	PayCents                   int64 // 现金应补缴 = max(0, -net_cash)
	RefundCents                int64 // 现金应退 = max(0, net_cash)，绝不含乐币
	PointsUsed                 int64
	PointsCap                  int64
	PointsConsumed             int64
	PointsRefund               int64
	PointsConsumedCents        int64
	PointsRefundCents          int64
	NetCashCents               int64
	NetDirection               string
	CashRefundableGrossCents   int64
	PayableShortfallGrossCents int64
	PayableTotalCents          int64
}

// computeDamageBreakdown 是定损补缴/退还金额的单一入口（#3602/#3709）。
// 面板预览（buildDamagePanelData）、接受定损（AgreeDamage）、申诉裁决
// （ResolveAppeal）、支付页计算（loadDamagePayment）与预支付服务端定价
// 全部复用本函数，禁止另写公式。
// damageOverrideCents 非 nil 时用裁决/确认金额并视为已裁决（不受 #3291
// 争议隔离影响）；否则取 computeSettlement 的未争议实际扣款。
func computeDamageBreakdown(db *gorm.DB, order models.Order, damageOverrideCents *int64) (damageBreakdown, error) {
	sr, err := computeSettlementWithDamageOverride(order, db, damageOverrideCents)
	if err != nil {
		return damageBreakdown{}, err
	}

	return damageBreakdown{
		RentCents:                  sr.AfterCouponRentCents,
		ShippingCents:              sr.PayableShippingFeeCents,
		DamageCents:                sr.PayableDamageFeeCents,
		DepositCents:               int64(order.Deposit),
		PaidTotalCents:             sr.CashPaidCollectedCents,
		CashPaidNetCents:           sr.CashPaidNetCents,
		DepositDeductionCents:      sr.DepositDeductionsCents,
		PayCents:                   sr.CashShortfallCents,
		RefundCents:                sr.CashRefundableCents,
		PointsUsed:                 sr.PointsUsedPoints,
		PointsCap:                  sr.PointsCapPoints,
		PointsConsumed:             sr.PointsConsumedPoints,
		PointsRefund:               sr.PointsRefundPoints,
		PointsConsumedCents:        sr.PointsConsumedCents,
		PointsRefundCents:          sr.PointsRefundedCents,
		NetCashCents:               sr.NetCashCents,
		NetDirection:               sr.NetCashDirection,
		CashRefundableGrossCents:   sr.CashRefundableGrossCents,
		PayableShortfallGrossCents: sr.PayableShortfallGrossCents,
		PayableTotalCents:          sr.PayableTotalCents,
	}, nil
}

// computeDamageRefund 保留既有薄包装（返回元），err 时返回零值 + error。
// 禁止在包装内再写第二套公式。
func computeDamageRefund(db *gorm.DB, order models.Order, damageYuan float64) (refund float64, actualRent float64, paidTotal float64, err error) {
	overrideCents := int64(math.Round(damageYuan * 100))
	bd, err := computeDamageBreakdown(db, order, &overrideCents)
	if err != nil {
		return 0, 0, 0, err
	}
	return float64(bd.RefundCents) / 100, float64(bd.RentCents) / 100, float64(bd.PaidTotalCents) / 100, nil
}
