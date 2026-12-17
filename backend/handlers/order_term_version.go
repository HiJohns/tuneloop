package handlers

// #2282 P4a：订单创建时写入不可变期限版本（version=1）。

import (
	"database/sql"
	"encoding/json"
	"log"
	"math"

	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"gorm.io/gorm"
)

// snapshotReferralLevel 下单时记录推荐人会员等级（#2282 P4c）。
func snapshotReferralLevel(order *models.Order) {
	if order == nil || order.UserID == "" {
		return
	}
	if ref := services.FindReferrer(order.UserID); ref != nil && ref.MembershipLevelID != nil {
		order.ReferralLevelID = ref.MembershipLevelID
	}
}

func insertInitialTermVersion(tx *gorm.DB, order *models.Order) {
	if order == nil || order.PricingBreakdown == nil || *order.PricingBreakdown == "" {
		return
	}
	var pb services.PricingBreakdown
	if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err != nil {
		log.Printf("[TermVersion] parse pricing_breakdown failed for order %s: %v", order.ID, err)
		return
	}
	days := order.LeaseTerm
	if pb.RentDays > 0 {
		days = pb.RentDays
	}
	seg, err := json.Marshal(pb.TierSegments)
	if err != nil {
		seg = []byte("[]")
	}
	v := models.OrderTermVersion{
		OrderID:      order.ID,
		Version:      1,
		StartDate:    order.StartDate,
		EndDate:      order.EndDate,
		Days:         days,
		TierSegments: string(seg),
		// pricing_breakdown.total_amount is already in cents (FormatPricingBreakdownJSON).
		TotalAmount: models.Cents(math.Round(pb.TotalAmount)),
	}
	if err := tx.Create(&v).Error; err != nil {
		log.Printf("[TermVersion] insert initial version failed for order %s: %v", order.ID, err)
	}
}

// #2282 P4a：按版本读取（无版本 → 旧单 fallback 由调用方处理）。
// #3551: 旧版 insertInitialTermVersion 把已是分的 pricing_breakdown.total_amount
// 再次 ×100 写入 version=1；读侧以不可变 pricing_breakdown 为权威，仅按精确
// ×100 签名在内存中归一（不写回 DB，不改写快照）。
func LoadTermVersions(db *gorm.DB, orderID string) ([]models.OrderTermVersion, error) {
	var versions []models.OrderTermVersion
	err := db.Where("order_id = ?", orderID).Order("version ASC").Find(&versions).Error
	if err != nil || len(versions) == 0 {
		return versions, err
	}
	normalizeLegacyInitialTermVersion(db, orderID, versions)
	return versions, nil
}

func normalizeLegacyInitialTermVersion(db *gorm.DB, orderID string, versions []models.OrderTermVersion) {
	var raw sql.NullString
	if err := db.Model(&models.Order{}).Where("id = ?", orderID).
		Select("pricing_breakdown").Scan(&raw).Error; err != nil {
		log.Printf("[TermVersion] load pricing_breakdown failed for order %s: %v", orderID, err)
		return
	}
	if !raw.Valid || raw.String == "" || raw.String == "null" {
		return
	}
	var pb struct {
		TotalAmount *float64 `json:"total_amount"`
	}
	if err := json.Unmarshal([]byte(raw.String), &pb); err != nil {
		log.Printf("[TermVersion] invalid pricing_breakdown for order %s: %v", orderID, err)
		return
	}
	if pb.TotalAmount == nil || *pb.TotalAmount <= 0 {
		return
	}
	legacySignature := models.FromYuan(*pb.TotalAmount)
	normalized := models.Cents(math.Round(*pb.TotalAmount))
	for i := range versions {
		if versions[i].Version == 1 && versions[i].TotalAmount == legacySignature {
			versions[i].TotalAmount = normalized
		}
	}
}

// termVersionTotals 返回版本覆盖天数与合计金额（分）；无版本 ok=false。
func termVersionTotals(db *gorm.DB, orderID string) (days int, total models.Cents, ok bool) {
	versions, err := LoadTermVersions(db, orderID)
	if err != nil || len(versions) == 0 {
		return 0, 0, false
	}
	for _, v := range versions {
		days += v.Days
		total += v.TotalAmount
	}
	return days, total, days > 0
}
