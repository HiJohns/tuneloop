package middleware

import "context"

// InventoryManagerRoles is the single whitelist of business roles allowed to
// access inventory monitoring capabilities (pricing fields, batch pricing,
// deletion, loss/restore, inventory management, import family).
//
// #3568: site_member / merchant_staff / repair_technician / customer are not
// managers even if a stale token/relation still carries instrument:delete.
var InventoryManagerRoles = []string{
	BusinessRoleMerchantAdmin,
	BusinessRoleSiteAdmin,
}

// IsInventoryManager reports whether the request's business role belongs to
// the inventory manager whitelist. Unknown/empty roles fail closed.
func IsInventoryManager(ctx context.Context) bool {
	role := GetBusinessRole(ctx)
	for _, allowed := range InventoryManagerRoles {
		if role == allowed {
			return true
		}
	}
	return false
}

// CanViewInstrumentPrice reports whether the caller may receive price fields
// from list/detail/export responses. System-level roles keep the read-only
// bypass established by #1964/#2579; write paths remain guarded by the route
// level RequireRole.
func CanViewInstrumentPrice(ctx context.Context) bool {
	if IsInventoryManager(ctx) {
		return true
	}
	switch GetBusinessRole(ctx) {
	case BusinessRoleSystemAdmin, BusinessRolePlatformStaff:
		return true
	default:
		return false
	}
}
