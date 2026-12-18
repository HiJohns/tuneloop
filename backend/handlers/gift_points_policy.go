package handlers

import (
	"encoding/json"
	"math"
	"strconv"
	"strings"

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

// parseSnapshotIntField decodes an integer field from a snapshot JSON map.
// exists reports key presence; valid reports whether the value is an integer.
func parseSnapshotIntField(m map[string]interface{}, key string) (value int64, exists, valid bool) {
	raw, ok := m[key]
	if !ok {
		return 0, false, false
	}
	n, ok := raw.(json.Number)
	if !ok {
		return 0, true, false
	}
	v, err := strconv.ParseInt(n.String(), 10, 64)
	if err != nil {
		return 0, true, false
	}
	return v, true, true
}

// parseSnapshotRatio parses the order's points_policy_snapshot into an integer
// ratio. Integer ratio_num/ratio_den win (including 0/1); an old snapshot with
// only a valid pay_ratio (0..1) is normalized to an integer ratio. Invalid
// snapshots return ok=false so callers fall back to the live resolver.
func parseSnapshotRatio(snapshot string) (num, den int64, ok bool) {
	dec := json.NewDecoder(strings.NewReader(snapshot))
	dec.UseNumber()
	var m map[string]interface{}
	if err := dec.Decode(&m); err != nil || m == nil {
		return 0, 0, false
	}
	rn, rnExists, rnValid := parseSnapshotIntField(m, "ratio_num")
	rd, rdExists, rdValid := parseSnapshotIntField(m, "ratio_den")
	if rnExists || rdExists {
		if rnExists && rdExists && rnValid && rdValid && rd > 0 && rn >= 0 && rn <= rd {
			return rn, rd, true
		}
		return 0, 0, false
	}
	raw, exists := m["pay_ratio"]
	if !exists {
		return 0, 0, false
	}
	n, ok := raw.(json.Number)
	if !ok {
		return 0, 0, false
	}
	f, err := strconv.ParseFloat(n.String(), 64)
	if err != nil || f < 0 || f > 1 {
		return 0, 0, false
	}
	return pointsRatioFromDecimal(f)
}

// resolveOrderPointsRatio returns the integer ratio for an order (#3582 D1):
// valid order.PointsPolicySnapshot first (immutable across later policy
// changes), old pay_ratio-only snapshots normalized, and only missing/invalid
// snapshots fall back read-only to the unified resolver (never writing back).
func resolveOrderPointsRatio(db *gorm.DB, order models.Order) (num, den int64, ok bool) {
	if order.PointsPolicySnapshot != nil && strings.TrimSpace(*order.PointsPolicySnapshot) != "" {
		if n, d, valid := parseSnapshotRatio(*order.PointsPolicySnapshot); valid {
			return n, d, true
		}
	}
	if db == nil || order.UserID == "" {
		return 0, 0, false
	}
	var user models.User
	if err := db.Select("membership_level_id").Where("id = ?", order.UserID).First(&user).Error; err != nil {
		return 0, 0, false
	}
	res := resolveGiftRatioWithSource(db, levelIDOrZero(user.MembershipLevelID), order.TenantID, order.OrgID)
	if !res.OK {
		return 0, 0, false
	}
	return res.Num, res.Den, true
}

// buildPointsPolicySnapshot builds the immutable points_policy_snapshot JSON
// written at order creation (#3582 D1/D5). It is shared by CreateOrder and
// BatchCreateOrder and returns ok=false when the ratio cannot be resolved.
func buildPointsPolicySnapshot(db *gorm.DB, levelID int, tenantID, orgID string) (string, bool) {
	res := resolveGiftRatioWithSource(db, levelID, tenantID, orgID)
	if !res.OK {
		return "", false
	}
	snap := map[string]interface{}{
		"pay_ratio": res.Ratio,
		"ratio_num": res.Num,
		"ratio_den": res.Den,
		"source":    res.Source,
	}
	if res.Source == "points_policy" {
		snap["scope_type"] = res.ScopeType
		snap["scope_id"] = res.ScopeID
	}
	b, err := json.Marshal(snap)
	if err != nil {
		return "", false
	}
	return string(b), true
}
