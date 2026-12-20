package handlers

import (
	"math"

	"gorm.io/gorm"
	"tuneloop-backend/models"
)

// damageBreakdown 是定损净缺口的唯一计算产物（全部为分，#3602）。
//
// 口径（D1）：due = 折后租金 + 物流 + 未争议定损；paid = 结算口径已付合计
// （含押金与已核销补款；租金券已折入租金，不重复计入）；
// pay = max(0, due − paid)；refund = max(0, paid − due)。
type damageBreakdown struct {
	RentCents             int64
	ShippingCents         int64
	DamageCents           int64
	DepositCents          int64
	PaidTotalCents        int64
	DepositDeductionCents int64
	PayCents              int64
	RefundCents           int64
}

// computeDamageBreakdown 是定损补缴/退还金额的单一入口（#3602）。
// 面板预览（buildDamagePanelData）、接受定损（AgreeDamage）、支付页计算
// （loadDamagePayment）与预支付服务端定价全部复用本函数，禁止另写公式。
// damageOverrideCents 非 nil 时用报告金额（AgreeDamage）；否则取
// computeSettlement 的未争议实际扣款（#3291 争议隔离）。
func computeDamageBreakdown(db *gorm.DB, order models.Order, damageOverrideCents *int64) (damageBreakdown, error) {
	sr, err := computeSettlement(order, db)
	if err != nil {
		return damageBreakdown{}, err
	}

	var rentCents int64
	if sr.SegmentModel {
		// 段模型折后租金可以是 0（优惠券把实际租金折为 0，如 #3602），
		// 不得再用 > 0 守卫回退到原价 bdr×days。
		rentCents = int64(math.Round(sr.DiscountedRent * 100))
	} else {
		rentCents = int64(math.Round(sr.RentPayable * 100))
	}

	var damageCents int64
	if damageOverrideCents != nil {
		damageCents = *damageOverrideCents
	} else {
		damageCents = int64(math.Round(sr.DamageDeducted * 100))
	}

	shippingCents := sr.ShippingFeeCents
	paidTotalCents := sr.PaidTotalCents
	depositCents := int64(order.Deposit)

	due := rentCents + shippingCents + damageCents
	net := paidTotalCents - due
	var payCents, refundCents int64
	if net < 0 {
		payCents = -net
	} else {
		refundCents = net
	}

	// 押金实际抵扣（信息项：已含在 paidTotalCents 内，不重复参与现金净额）。
	depositDeduction := due - (paidTotalCents - depositCents)
	if depositDeduction < 0 {
		depositDeduction = 0
	}
	if depositDeduction > depositCents {
		depositDeduction = depositCents
	}

	return damageBreakdown{
		RentCents:             rentCents,
		ShippingCents:         shippingCents,
		DamageCents:           damageCents,
		DepositCents:          depositCents,
		PaidTotalCents:        paidTotalCents,
		DepositDeductionCents: depositDeduction,
		PayCents:              payCents,
		RefundCents:           refundCents,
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
