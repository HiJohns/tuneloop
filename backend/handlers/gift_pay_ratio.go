package handlers

import (
	"gorm.io/gorm"

	"tuneloop-backend/services"
)

// DefaultGiftPayRatio is the fallback gift-point deduct ratio, kept identical to
// the historical payment-page implementation (#1605).
const DefaultGiftPayRatio = 0.3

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
	if policy := services.GetGiftPolicyByLevel(db, levelID); policy != nil {
		return policy.PayRatio
	}
	if policies, err := queryApplicablePointsPolicies(db, tenantID, orgID); err == nil && len(policies) > 0 {
		return policies[0].MaxPayRatio
	}
	return DefaultGiftPayRatio
}
