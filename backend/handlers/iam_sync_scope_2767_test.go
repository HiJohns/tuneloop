package handlers

// #2767: IAM user sync must derive tenant/org from the USER's own deepest active
// relation, and must never rewrite a merchant user into the caller's (platform)
// organization.
//
//   R1  platform identity: merchant users → skipped_out_of_tenant, row untouched.
//   R2  merchant identity: deepest relation wins (site beats merchant), tenant
//       unchanged, sibling tenant skipped.
//   R3  new shadow user takes the derived tenant/org (site → sites.tenant_id).
//
// Tokens are logged via t.Logf and collected by scripts/verify-2767.sh.

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

type iamSyncFixture2767 struct {
	platformOrg string
	merchantA   string
	merchantB   string
	siteA1      string
	siteA1ID    string
	u1          models.User
	u2          models.User
	u3          models.User
	u4          models.User
	srv         *httptest.Server
}

// newIAMSyncFixture2767 seeds the local cache (4 users) and a fake IAM serving
// the org tree platformOrg → {merchantA → siteA1, merchantB} plus the given users.
func newIAMSyncFixture2767(t *testing.T, buildIAMUsers func(*iamSyncFixture2767) []services.User) *iamSyncFixture2767 {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}

	f := &iamSyncFixture2767{
		platformOrg: uuid.NewString(),
		merchantA:   uuid.NewString(),
		merchantB:   uuid.NewString(),
		siteA1:      uuid.NewString(),
	}
	f.siteA1ID = uuid.NewString()

	for _, tenantID := range []string{f.platformOrg, f.merchantA, f.merchantB} {
		testfixtures.SeedTenantFK(t, db, tenantID)
	}
	require.NoError(t, db.Create(&models.Site{
		ID: f.siteA1ID, TenantID: f.merchantA, OrgID: f.siteA1, Name: "网点A1-2767", Type: "normal", Status: "active",
	}).Error)

	f.u1 = models.User{ID: uuid.NewString(), IAMSub: "iam-u1-2767", TenantID: f.merchantA, OrgID: f.siteA1, Name: "U1-local", Email: "u1-2767@example.com", Phone: "13900007601", Role: "site_admin", Status: "active"}
	f.u2 = models.User{ID: uuid.NewString(), IAMSub: "iam-u2-2767", TenantID: f.merchantA, OrgID: f.merchantA, Name: "U2-local", Email: "u2-2767@example.com", Phone: "13900007602", Role: "merchant_staff", Status: "active"}
	f.u3 = models.User{ID: uuid.NewString(), IAMSub: "iam-u3-2767", TenantID: f.platformOrg, OrgID: f.platformOrg, Name: "U3-local", Email: "u3-2767@example.com", Phone: "13900007603", Role: "namespace_admin", Status: "active"}
	f.u4 = models.User{ID: uuid.NewString(), IAMSub: "iam-u4-2767", TenantID: f.merchantB, OrgID: f.merchantB, Name: "U4-local", Email: "u4-2767@example.com", Phone: "13900007604", Role: "merchant_staff", Status: "active"}
	for _, u := range []models.User{f.u1, f.u2, f.u3, f.u4} {
		require.NoError(t, db.Create(&u).Error)
	}

	parent := func(id string) *string { return &id }
	orgs := []services.Organization{
		{ID: f.platformOrg, Name: "platform", Type: "namespace"},
		{ID: f.merchantA, Name: "merchantA", Type: "merchant", ParentID: parent(f.platformOrg)},
		{ID: f.siteA1, Name: "siteA1", Type: "site", ParentID: parent(f.merchantA)},
		{ID: f.merchantB, Name: "merchantB", Type: "merchant", ParentID: parent(f.platformOrg)},
	}

	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "mock-service-token", "expires_in": 3600, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"id": "ns-2767"})
	})
	mux.HandleFunc("/api/v1/organizations", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"organizations": orgs, "total": len(orgs), "page": 1, "page_size": 100})
	})
	iamUsers := buildIAMUsers(f)
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"users": iamUsers})
	})
	f.srv = httptest.NewServer(mux)
	t.Cleanup(f.srv.Close)
	services.SetIAMInternalURLForTesting(f.srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	return f
}

// iamUser2767 builds the IAM view of one user with the given active relations.
func iamUser2767(t *testing.T, id, name, email, phone string, rels ...services.OrgRelation) services.User {
	t.Helper()
	return services.User{ID: id, Name: name, Email: email, Phone: phone, Status: "active", Organizations: rels}
}

// runSync2767 calls POST /api/v1/iam/users/sync as the given tenant/org identity.
func runSync2767(t *testing.T, tenantID, orgID string) map[string]interface{} {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(testutil.TestActor{
			TenantID: tenantID, OrgID: orgID, UserID: uuid.NewString(),
			Role: "OWNER", SysPerm: -1, CusPerm: -1,
		}.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewIAMProxyHandler()
	r.POST("/api/v1/iam/users/sync", h.SyncUsers)

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/iam/users/sync", nil)
	req.Header.Set("Authorization", "Bearer test-user-token-2767")
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp struct {
		Data struct {
			Synced    int                      `json:"synced"`
			Skipped   int                      `json:"skipped"`
			Conflicts int                      `json:"conflicts"`
			Details   []map[string]interface{} `json:"details"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return map[string]interface{}{
		"synced":    resp.Data.Synced,
		"skipped":   resp.Data.Skipped,
		"conflicts": resp.Data.Conflicts,
		"details":   resp.Data.Details,
	}
}

func detailResult2767(details []map[string]interface{}, iamSub string) string {
	for _, d := range details {
		if id, _ := d["id"].(string); id == iamSub {
			result, _ := d["result"].(string)
			return result
		}
	}
	return ""
}

func countResult2767(details []map[string]interface{}, result string) int {
	n := 0
	for _, d := range details {
		if r, _ := d["result"].(string); r == result {
			n++
		}
	}
	return n
}

func reloadUser2767(t *testing.T, id string) models.User {
	t.Helper()
	var got models.User
	require.NoError(t, database.GetDB().Where("id = ?", id).First(&got).Error)
	return got
}

// R1: platform identity must not touch merchant users (the production defect).
func TestIAMSyncPlatformScope_2767(t *testing.T) {
	f := newIAMSyncFixture2767(t, func(f *iamSyncFixture2767) []services.User {
		return []services.User{
			iamUser2767(t, f.u1.IAMSub, "U1-iam", f.u1.Email, f.u1.Phone,
				services.OrgRelation{ID: f.siteA1, Role: "ADMIN", IsActive: true},
				services.OrgRelation{ID: f.platformOrg, Role: "STAFF", IsActive: true}),
			iamUser2767(t, f.u2.IAMSub, "U2-iam", f.u2.Email, f.u2.Phone,
				services.OrgRelation{ID: f.merchantA, Role: "STAFF", IsActive: true}),
			iamUser2767(t, f.u3.IAMSub, "U3-iam", f.u3.Email, f.u3.Phone,
				services.OrgRelation{ID: f.platformOrg, Role: "OWNER", IsActive: true}),
			iamUser2767(t, f.u4.IAMSub, "U4-iam", f.u4.Email, f.u4.Phone,
				services.OrgRelation{ID: f.merchantB, Role: "STAFF", IsActive: true}),
		}
	})

	data := runSync2767(t, f.platformOrg, f.platformOrg)
	details := data["details"].([]map[string]interface{})

	merchantSkipped := countResult2767(details, "skipped_out_of_tenant")
	// 3 = U1/U2/U4; U3 is the platform's own employee and must still sync.
	reasonOutOfTenant := 0
	if detailResult2767(details, f.u1.IAMSub) == "skipped_out_of_tenant" &&
		detailResult2767(details, f.u2.IAMSub) == "skipped_out_of_tenant" &&
		detailResult2767(details, f.u4.IAMSub) == "skipped_out_of_tenant" {
		reasonOutOfTenant = 3
	}

	gotU1 := reloadUser2767(t, f.u1.ID)
	gotU2 := reloadUser2767(t, f.u2.ID)
	gotU4 := reloadUser2767(t, f.u4.ID)
	tenantUnchanged := 0
	if gotU1.TenantID == f.merchantA && gotU2.TenantID == f.merchantA && gotU4.TenantID == f.merchantB {
		tenantUnchanged = 1
	}
	orgUnchanged := 0
	if gotU1.OrgID == f.siteA1 && gotU2.OrgID == f.merchantA && gotU4.OrgID == f.merchantB {
		orgUnchanged = 1
	}
	ownUpdated := 0
	if detailResult2767(details, f.u3.IAMSub) == "updated" && reloadUser2767(t, f.u3.ID).Name == "U3-iam" {
		ownUpdated = 1
	}

	// A different failure mode of the same defect: when the merchant row is not
	// reachable inside the caller's tenant scope, an unguarded sync creates a
	// second, platform-owned shadow row for the same IAM subject. Exactly one row
	// per iam_sub must survive a sync.
	duplicated := 0
	for _, sub := range []string{f.u1.IAMSub, f.u2.IAMSub, f.u4.IAMSub} {
		var n int64
		require.NoError(t, database.GetDB().Model(&models.User{}).Where("iam_sub = ?", sub).Count(&n).Error)
		if n != 1 {
			duplicated++
		}
	}

	assert.Equal(t, 3, merchantSkipped, "PLAT_MERCHANT_SKIPPED")
	assert.Equal(t, 3, reasonOutOfTenant, "PLAT_REASON_OUT_OF_TENANT")
	assert.Equal(t, 1, tenantUnchanged, "PLAT_TENANT_UNCHANGED")
	assert.Equal(t, 1, orgUnchanged, "PLAT_ORG_UNCHANGED")
	assert.Equal(t, 1, ownUpdated, "PLAT_OWN_UPDATED")
	assert.Equal(t, 0, duplicated, "PLAT_NO_DUPLICATE_ROWS：跨租户用户不得被复制成调用者租户的影子行")

	t.Logf("PLAT_MERCHANT_SKIPPED=%d", merchantSkipped)
	t.Logf("PLAT_REASON_OUT_OF_TENANT=%d", reasonOutOfTenant)
	t.Logf("PLAT_TENANT_UNCHANGED=%d", tenantUnchanged)
	t.Logf("PLAT_ORG_UNCHANGED=%d", orgUnchanged)
	t.Logf("PLAT_OWN_UPDATED=%d", ownUpdated)
}

// R2: merchant identity — deepest relation wins, tenant never changes to caller,
// and a sibling tenant's user is skipped.
func TestIAMSyncMerchantScope_2767(t *testing.T) {
	f := newIAMSyncFixture2767(t, func(f *iamSyncFixture2767) []services.User {
		return []services.User{
			iamUser2767(t, f.u1.IAMSub, "U1-iam", f.u1.Email, f.u1.Phone,
				services.OrgRelation{ID: f.platformOrg, Role: "STAFF", IsActive: true},
				services.OrgRelation{ID: f.siteA1, Role: "ADMIN", IsActive: true}),
			iamUser2767(t, f.u2.IAMSub, "U2-local", f.u2.Email, f.u2.Phone,
				services.OrgRelation{ID: f.merchantA, Role: "STAFF", IsActive: true}),
			iamUser2767(t, f.u4.IAMSub, "U4-iam", f.u4.Email, f.u4.Phone,
				services.OrgRelation{ID: f.merchantB, Role: "STAFF", IsActive: true}),
		}
	})

	data := runSync2767(t, f.merchantA, f.merchantA)
	details := data["details"].([]map[string]interface{})

	gotU1 := reloadUser2767(t, f.u1.ID)
	gotU2 := reloadUser2767(t, f.u2.ID)

	deepestOrg := 0
	if gotU1.OrgID == f.siteA1 {
		deepestOrg = 1
	}
	tenantUnchanged := 0
	if gotU1.TenantID == f.merchantA {
		tenantUnchanged = 1
	}
	siblingSkipped := 0
	if r := detailResult2767(details, f.u4.IAMSub); r == "skipped" || r == "skipped_out_of_tenant" {
		siblingSkipped = 1
	}

	assert.Equal(t, 1, deepestOrg, "MERCHANT_DEEPEST_ORG")
	assert.Equal(t, f.siteA1, gotU1.OrgID, "MERCHANT_DEEPEST_ORG_ID")
	assert.Equal(t, 1, tenantUnchanged, "MERCHANT_TENANT_UNCHANGED")
	assert.Equal(t, 1, siblingSkipped, "MERCHANT_SIBLING_SKIPPED")
	assert.Equal(t, f.merchantA, gotU2.OrgID, "MERCHANT_ROOT_ORG")
	assert.Equal(t, "site_admin", gotU1.Role, "MERCHANT_ROLE_DERIVED")

	t.Logf("MERCHANT_DEEPEST_ORG=%s", map[bool]string{true: "siteA1", false: gotU1.OrgID}[gotU1.OrgID == f.siteA1])
	t.Logf("MERCHANT_TENANT_UNCHANGED=%d", tenantUnchanged)
	t.Logf("MERCHANT_SIBLING_SKIPPED=%d", siblingSkipped)
	t.Logf("MERCHANT_ROLE_DERIVED=%s", gotU1.Role)
}

// R3: an IAM user unknown locally becomes a shadow user owned by the DERIVED
// tenant (site org → sites.tenant_id), not by the caller.
func TestIAMSyncShadowUser_2767(t *testing.T) {
	const newSub = "iam-new-2767"
	f := newIAMSyncFixture2767(t, func(f *iamSyncFixture2767) []services.User {
		return []services.User{
			iamUser2767(t, newSub, "新用户", "new-2767@example.com", "13900007699",
				services.OrgRelation{ID: f.siteA1, Role: "STAFF", IsActive: true}),
		}
	})

	data := runSync2767(t, f.merchantA, f.merchantA)
	details := data["details"].([]map[string]interface{})
	require.Equal(t, "added", detailResult2767(details, newSub), "shadow user must be created")

	var created models.User
	require.NoError(t, database.GetDB().Where("iam_sub = ?", newSub).First(&created).Error)

	var siteMember models.SiteMember
	require.NoError(t, database.GetDB().Where("user_id = ?", created.ID).First(&siteMember).Error)

	assert.Equal(t, f.merchantA, created.TenantID, "NEW_USER_TENANT")
	assert.Equal(t, f.siteA1, created.OrgID, "NEW_USER_ORG")
	assert.Equal(t, f.merchantA, siteMember.TenantID, "NEW_SITE_MEMBER_TENANT")
	assert.Equal(t, f.siteA1ID, siteMember.SiteID, "NEW_SITE_MEMBER_SITE")

	t.Logf("NEW_USER_TENANT=%s", map[bool]string{true: "merchantA", false: created.TenantID}[created.TenantID == f.merchantA])
	t.Logf("NEW_USER_ORG=%s", map[bool]string{true: "siteA1", false: created.OrgID}[created.OrgID == f.siteA1])
	t.Logf("NEW_SITE_MEMBER_TENANT=%s", map[bool]string{true: "merchantA", false: siteMember.TenantID}[siteMember.TenantID == f.merchantA])
}
