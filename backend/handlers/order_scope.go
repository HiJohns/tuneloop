package handlers

import (
	"context"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/middleware"
)

// applyOrderVisibilityScope applies the single staff-side order visibility predicate.
//
// Visibility contract (#3515 D-1, aligned with #2621, refined by #3757):
//   - site_admin / site_member with oid == tid (merchant-direct staff, no
//     site_members row) see the merchant subtree: tenant_id = tenantID. This is
//     a structural identity check, not admin credentials (#2681/#2687).
//   - site_admin / site_member with oid != tid (site-level) see only their own
//     org: tenant_id = tenantID AND org_id = orgID.
//   - site_admin / site_member with an empty orgID fail closed (WHERE 1 = 0)
//     and never widen to the tenant.
//   - other staff roles (merchant_admin / platform_staff / system_admin):
//     tenant_id = tenantID.
//
// Customer (role == USER) paths keep their existing orders.user_id ownership
// predicate and must not call this helper.
func applyOrderVisibilityScope(q *gorm.DB, ctx context.Context) *gorm.DB {
	bizRole := middleware.GetBusinessRole(ctx)
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)

	if bizRole == middleware.BusinessRoleSiteAdmin || bizRole == middleware.BusinessRoleSiteMember {
		if strings.TrimSpace(orgID) == "" {
			return q.Where("1 = 0")
		}
		if tenantID != "" && orgID == tenantID {
			return q.Where("orders.tenant_id = ?", tenantID)
		}
		return q.Where("orders.tenant_id = ? AND orders.org_id = ?", tenantID, orgID)
	}
	return q.Where("orders.tenant_id = ?", tenantID)
}
