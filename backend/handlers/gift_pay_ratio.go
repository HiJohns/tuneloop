package handlers

import (
	"gorm.io/gorm"

	"tuneloop-backend/services"
)

// DefaultGiftPayRatio is the fallback gift-point deduct ratio, kept identical to
// the historical payment-page implementation (#1605).
const DefaultGiftPayRatio = 0.3

// giftRatioResolution is the single resolution result for gift-point ratios
// (#3582 D1): integer num/den drive every cap calculation, Ratio is the
// compatible decimal snapshot value, and Source records where it came from.
type giftRatioResolution struct {
	Num       int64
	Den       int64
	Ratio     float64
	Source    string
	ScopeType string
	ScopeID   *string
	OK        bool
}

// resolveGiftRatioWithSource is the single entry point for the gift-point
// deduct ratio (#3582 D1): gift_policies by membership level (missing row falls
// back to level 0) → legacy points_policies (site > merchant > system) →
// DefaultGiftPayRatio. pay_ratio=0 is a valid "no deduction" 0/1 ratio, while
// an unparseable/out-of-range active policy fails closed (OK=false).
func resolveGiftRatioWithSource(db *gorm.DB, levelID int, tenantID, orgID string) giftRatioResolution {
	if policy := services.GetGiftPolicyByLevel(db, levelID); policy != nil {
		num, den, ok := pointsRatioFromDecimal(policy.PayRatio)
		if !ok {
			return giftRatioResolution{Source: "gift_policy"}
		}
		return giftRatioResolution{
			Num:    num,
			Den:    den,
			Ratio:  policy.PayRatio,
			Source: "gift_policy",
			OK:     true,
		}
	}
	if policies, err := queryApplicablePointsPolicies(db, tenantID, orgID); err == nil && len(policies) > 0 {
		p := policies[0]
		num, den, ok := pointsRatioFromDecimal(p.MaxPayRatio)
		if !ok {
			return giftRatioResolution{Source: "points_policy", ScopeType: p.ScopeType, ScopeID: p.ScopeID}
		}
		return giftRatioResolution{
			Num:       num,
			Den:       den,
			Ratio:     p.MaxPayRatio,
			Source:    "points_policy",
			ScopeType: p.ScopeType,
			ScopeID:   p.ScopeID,
			OK:        true,
		}
	}
	return giftRatioResolution{
		Num:    3,
		Den:    10,
		Ratio:  DefaultGiftPayRatio,
		Source: "default",
		OK:     true,
	}
}

// resolveGiftPayRatio is the single entry point for the gift-point deduct ratio
// (#3397): POST /api/rental/calculate and POST /api/pay/calculate must resolve
// the very same value, otherwise the two endpoints disagree on the cap.
//
// Resolution order: gift_policies by membership level (missing row falls back to
// level 0) → legacy points_policies (site > merchant > system) →
// DefaultGiftPayRatio.
//
// The returned ratio is used as-is: 0 means "gift points are not allowed",
// never "no cap".
func resolveGiftPayRatio(db *gorm.DB, levelID int, tenantID, orgID string) float64 {
	res := resolveGiftRatioWithSource(db, levelID, tenantID, orgID)
	if !res.OK {
		return 0
	}
	return res.Ratio
}
