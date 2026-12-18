package handlers

import (
	"encoding/json"
	"math"

	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// giftPointsAllowedOrderType restricts gift points to rent and renewal only.
func giftPointsAllowedOrderType(orderType string) bool {
	return orderType == "rent" || orderType == "renewal"
}

// orderRentBaseCents returns the order's rent base from
// pricing_breakdown.total_amount (rent only, excluding deposit/shipping).
func orderRentBaseCents(order models.Order) (models.Cents, bool) {
	if order.PricingBreakdown == nil || *order.PricingBreakdown == "" {
		return 0, false
	}
	var pb map[string]interface{}
	if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err != nil {
		return 0, false
	}
	v, ok := pb["total_amount"].(float64)
	if !ok {
		return 0, false
	}
	rent := models.Cents(math.Round(v))
	if rent < 0 {
		return 0, false
	}
	return rent, true
}

// resolvePrepayGiftBaseCents resolves the rent base for prepay gift points:
// rent uses orderRentBaseCents(order); renewal uses the latest renewal payment
// record Amount. Missing/invalid input returns an explicit error message so the
// caller can reject without writing a payment record.
func resolvePrepayGiftBaseCents(db *gorm.DB, orderType, orderID string) (models.Cents, string) {
	const errMsg = "无法确定订单租金，暂不可使用乐币"
	if db == nil || orderID == "" {
		return 0, errMsg
	}
	switch orderType {
	case "rent":
		var order models.Order
		if err := db.Where("id = ?", orderID).First(&order).Error; err != nil {
			return 0, errMsg
		}
		rent, ok := orderRentBaseCents(order)
		if !ok || rent <= 0 {
			return 0, errMsg
		}
		return rent, ""
	case "renewal":
		var record models.OrderPaymentRecord
		if err := db.Where("order_id = ? AND order_type = ? AND type = ?", orderID, "renewal", "payment").
			Order("created_at desc").First(&record).Error; err != nil {
			return 0, errMsg
		}
		if record.Amount <= 0 {
			return 0, errMsg
		}
		return record.Amount, ""
	default:
		return 0, errMsg
	}
}
