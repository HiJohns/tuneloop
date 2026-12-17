package middleware

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

func inventoryCtx3568(tenant, org, role string, fnRoles ...string) context.Context {
	ctx := context.Background()
	ctx = context.WithValue(ctx, ContextKeyTenantID, tenant)
	ctx = context.WithValue(ctx, ContextKeyOrgID, org)
	ctx = context.WithValue(ctx, ContextKeyRole, role)
	ctx = context.WithValue(ctx, ContextKeyFunctionalRoles, fnRoles)
	return ctx
}

// TestInventoryManagerRole3568 verifies the single backend predicate used by
// handlers and route guards: managers are merchant_admin/site_admin only;
// system-level readers keep read-only price access; everything else fails closed.
func TestInventoryManagerRole3568(t *testing.T) {
	tenant := "00000000-0000-4000-8000-000000000001"
	site := "00000000-0000-4000-8000-000000000002"
	platform := "11111111-1111-4111-8111-111111111111"
	originalPlatformRoot := PlatformRootOrgID()
	SetPlatformRootOrgIDForTesting(platform)
	defer SetPlatformRootOrgIDForTesting(originalPlatformRoot)

	cases := []struct {
		name        string
		ctx         context.Context
		manager     bool
		canSeePrice bool
	}{
		{"merchant_admin", inventoryCtx3568(tenant, tenant, "OWNER"), true, true},
		{"site_admin", inventoryCtx3568(tenant, site, "ADMIN"), true, true},
		{"site_member", inventoryCtx3568(tenant, site, "STAFF"), false, false},
		{"merchant_staff", inventoryCtx3568(tenant, tenant, "STAFF"), false, false},
		{"repair_technician", inventoryCtx3568(tenant, site, "STAFF", "repair_technician"), false, false},
		{"customer", inventoryCtx3568(tenant, site, "USER"), false, false},
		{"empty_role", inventoryCtx3568(tenant, site, ""), false, false},
		{"unknown_role", inventoryCtx3568(tenant, site, "mystery_role"), false, false},
		{"system_admin", inventoryCtx3568(tenant, site, "NAMESPACE_ADMIN"), false, true},
		{"platform_staff", inventoryCtx3568(tenant, platform, "STAFF"), false, true},
	}
	for _, c := range cases {
		gotManager := IsInventoryManager(c.ctx)
		gotPrice := CanViewInstrumentPrice(c.ctx)
		fmt.Printf("INV_ROLE_CASE=%s manager=%d price=%d\n", c.name, map[bool]int{true: 1, false: 0}[gotManager], map[bool]int{true: 1, false: 0}[gotPrice])
		if gotManager != c.manager {
			t.Fatalf("%s: IsInventoryManager = %v, want %v", c.name, gotManager, c.manager)
		}
		if gotPrice != c.canSeePrice {
			t.Fatalf("%s: CanViewInstrumentPrice = %v, want %v", c.name, gotPrice, c.canSeePrice)
		}
	}
}

func TestRequireInventoryManagerRole3568(t *testing.T) {
	gin.SetMode(gin.TestMode)
	cases := []struct {
		role string
		want int
	}{
		{"STAFF", http.StatusForbidden},
		{"merchant_staff", http.StatusForbidden},
		{"repair_technician", http.StatusForbidden},
		{"", http.StatusForbidden},
		{"ADMIN", http.StatusOK},
		{"OWNER", http.StatusOK},
		{"site_admin", http.StatusOK},
	}
	guarded := gin.New()
	guarded.GET("/guarded", RequireRole("ADMIN", "OWNER", "site_admin"), func(c *gin.Context) {
		c.Status(http.StatusOK)
	})
	for _, c := range cases {
		r := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/guarded", nil)
		ctx := context.WithValue(req.Context(), ContextKeyRole, c.role)
		req = req.WithContext(ctx)
		guarded.ServeHTTP(r, req)
		fmt.Printf("INV_REQUIRE_ROLE=%s status=%d\n", c.role, r.Code)
		if r.Code != c.want {
			t.Fatalf("role %q: status = %d, want %d", c.role, r.Code, c.want)
		}
	}
}
