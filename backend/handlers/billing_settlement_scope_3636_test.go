package handlers

// #3636: platform admin settlement config scope must not be reduced to the
// single merchant row whose org_id happens to equal the platform admin's JWT
// org (production topology: shared tenant + platform merchant row). Platform
// admins are allowed to read/write settlement config for every merchant in
// their tenant; cross-tenant targets stay 404; merchant admins stay scoped to
// their own merchant; unresolved non-platform identities are denied.

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestSettlementConfig_3636(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	sharedTenant := uuid.NewString()
	otherTenant := uuid.NewString()
	platformOrg := uuid.NewString()
	orgA, orgB, orgX := uuid.NewString(), uuid.NewString(), uuid.NewString()
	siteOrg := uuid.NewString()

	merchantPlatform := uuid.NewString()
	merchantA := uuid.NewString()
	merchantB := uuid.NewString()
	merchantX := uuid.NewString()

	seed := []models.Merchant{
		{ID: merchantPlatform, TenantID: sharedTenant, OrgID: platformOrg, Name: "SC3636-Platform"},
		{ID: merchantA, TenantID: sharedTenant, OrgID: orgA, Name: "SC3636-A"},
		{ID: merchantB, TenantID: sharedTenant, OrgID: orgB, Name: "SC3636-B"},
		{ID: merchantX, TenantID: otherTenant, OrgID: orgX, Name: "SC3636-X"},
	}
	for _, m := range seed {
		require.NoError(t, db.Create(&models.Merchant{
			ID: m.ID, TenantID: m.TenantID, OrgID: m.OrgID, Name: m.Name,
			Code:         testfixtures.UniqueCode("SC3636"),
			Address:      "x",
			ContactName:  "c",
			ContactPhone: "1",
			Status:       "active",
			AdminUID:     uuid.NewString(),
		}).Error)
	}

	r := gin.New()
	r.GET("/api/admin/merchant/:id/settlement", GetSettlementConfig)
	r.PUT("/api/admin/merchant/:id/settlement", UpsertSettlementConfig)

	call := func(actor testutil.TestActor, method, path string, body interface{}) (int, map[string]interface{}) {
		t.Helper()
		var raw *bytes.Reader
		if body != nil {
			b, _ := json.Marshal(body)
			raw = bytes.NewReader(b)
		} else {
			raw = bytes.NewReader(nil)
		}
		req := httptest.NewRequest(method, path, raw)
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
		var resp map[string]interface{}
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
		return w.Code, resp
	}

	// Production platform admin topology: non-empty tenant/org coherent with
	// JWT claims, fn_roles contains namespace_admin, and a platform merchant
	// row exists with org_id == platformOrg.
	platformAdmin := testutil.TestActor{
		TenantID:        sharedTenant,
		OrgID:           platformOrg,
		UserID:          uuid.NewString(),
		Role:            "OWNER",
		FunctionalRoles: []string{"namespace_admin"},
	}

	code, resp := call(platformAdmin, http.MethodGet, "/api/admin/merchant/"+merchantPlatform+"/settlement", nil)
	t.Logf("R1_ADMIN_GET_PLATFORM=%d", code)
	assert.Equal(t, http.StatusOK, code, "platform admin reads platform merchant: %v", resp)

	code, resp = call(platformAdmin, http.MethodGet, "/api/admin/merchant/"+merchantA+"/settlement", nil)
	t.Logf("R1_ADMIN_GET_TARGET=%d", code)
	assert.Equal(t, http.StatusOK, code, "platform admin reads target merchant A: %v", resp)

	code, resp = call(platformAdmin, http.MethodGet, "/api/admin/merchant/"+merchantB+"/settlement", nil)
	assert.Equal(t, http.StatusOK, code, "platform admin reads target merchant B: %v", resp)

	code, resp = call(platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantB+"/settlement", map[string]interface{}{
		"receiver_type":      "bank",
		"receiver_account":   "622200003636",
		"profit_share_ratio": 0.4,
		"is_enabled":         true,
	})
	t.Logf("R1_ADMIN_PUT_TARGET=%d", code)
	assert.Equal(t, http.StatusOK, code, "platform admin writes target merchant B: %v", resp)
	var cfgB models.MerchantSettlementConfig
	if err := db.Where("tenant_id = ?", orgB).First(&cfgB).Error; err == nil {
		assert.Equal(t, orgB, cfgB.TenantID, "merchant B config anchors to merchant org")
		assert.Equal(t, "622200003636", cfgB.ReceiverAccount)
	} else {
		assert.NoError(t, err, "merchant B config row must be persisted")
	}

	code, _ = call(platformAdmin, http.MethodGet, "/api/admin/merchant/"+merchantX+"/settlement", nil)
	t.Logf("R1_ADMIN_CROSS_TENANT=%d", code)
	assert.Equal(t, http.StatusNotFound, code, "platform admin cross-tenant merchant stays 404")

	// Merchant admin A: own merchant allowed, other merchant forbidden.
	merchantAdminA := testutil.TestActor{
		TenantID: orgA,
		OrgID:    orgA,
		UserID:   uuid.NewString(),
		Role:     "OWNER",
	}
	code, resp = call(merchantAdminA, http.MethodGet, "/api/admin/merchant/"+merchantA+"/settlement", nil)
	t.Logf("R1_MERCHANT_ADMIN_OWN=%d", code)
	assert.Equal(t, http.StatusOK, code, "merchant admin A reads own merchant: %v", resp)

	code, _ = call(merchantAdminA, http.MethodGet, "/api/admin/merchant/"+merchantB+"/settlement", nil)
	t.Logf("R1_MERCHANT_ADMIN_CROSS=%d", code)
	assert.Equal(t, http.StatusNotFound, code, "merchant admin A cannot read merchant B")

	code, _ = call(merchantAdminA, http.MethodPut, "/api/admin/merchant/"+merchantB+"/settlement", map[string]interface{}{
		"receiver_type":      "bank",
		"receiver_account":   "622200003637",
		"profit_share_ratio": 0.5,
		"is_enabled":         true,
	})
	assert.Equal(t, http.StatusNotFound, code, "merchant admin A cannot write merchant B")

	// Unresolved non-platform site admin must be denied (old fallback allowed).
	siteAdmin := testutil.TestActor{
		TenantID: orgA,
		OrgID:    siteOrg,
		UserID:   uuid.NewString(),
		Role:     "ADMIN",
	}
	code, _ = call(siteAdmin, http.MethodGet, "/api/admin/merchant/"+merchantA+"/settlement", nil)
	t.Logf("R1_SITE_ADMIN_DENIED=%d", code)
	assert.Equal(t, http.StatusNotFound, code, "unresolved site_admin must not read arbitrary merchant settlement config")

	// Empty tid/org platform admin keeps the existing #2261 synthetic contract.
	emptyPlatformAdmin := testutil.TestActor{
		UserID: uuid.NewString(),
		Role:   "NAMESPACE_ADMIN",
	}
	code, _ = call(emptyPlatformAdmin, http.MethodGet, "/api/admin/merchant/"+merchantB+"/settlement", nil)
	t.Logf("R1_EMPTY_TID_ADMIN=%d", code)
	assert.Equal(t, http.StatusOK, code, "empty tid/org platform admin keeps #2261 behavior")
}
