package handlers

// #3241: by-ID instrument writes were only tenant-scoped, so any operator with
// `instrument:update` / `instrument:delete` could modify or delete a same-tenant
// instrument from another site by knowing its id.
//
// This contract drives the real gin handlers (`PUT /instruments/:id`,
// `DELETE /instruments/:id`, `DELETE /instruments/batch`) through a one-shot
// test database and pins the visibility predicate:
//   - site-domain operators (site_admin / site_member) → only their site
//     memberships (multi-site staff keep every membership, #1911);
//   - merchant_admin → its merchant subtree (resolved through a real
//     *services.IAMClient against an httptest org tree, never the nil client
//     fallback);
//   - a staff identity whose scope cannot be resolved fails closed (403);
//   - cross-tenant targets stay 404 so other tenants' existence never leaks.
//
// Subtests: update / delete / tenant-isolation / merchant-subtree / fail-closed.
//
// Machine-readable tokens (filtered into docs/evidence/3241/R*.txt):
//
//	UP_OWN_HTTP / UP_OWN_APPLIED / UP_MULTI_SITE_HTTP / UP_MULTI_SITE_SECOND_HTTP /
//	UP_OTHER_SITE_ADMIN_HTTP / UP_OTHER_SITE_STAFF_HTTP / UP_OTHER_SITE_DESC_UNCHANGED
//	DEL_OWN_HTTP / DEL_OWN_GONE / DEL_OTHER_SITE_HTTP / DEL_OTHER_SITE_KEPT /
//	BDEL_DELETED_OWN / BDEL_FAILED_OTHER / BDEL_OTHER_KEPT / BDEL_REASON_AD
//	XT_UPDATE_HTTP / XT_UPDATE_DESC_UNCHANGED / XT_DELETE_HTTP / XT_DELETE_KEPT
//	MA_SUBTREE_UPDATE_HTTP / MA_SUBTREE_DELETE_HTTP / MS_ROOT_UPDATE_HTTP /
//	MA_OUTSIDE_HTTP / MA_OUTSIDE_DESC_UNCHANGED
//	NS_UPDATE_HTTP / NS_DELETE_HTTP / NS_DESC_UNCHANGED

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func token3241(name string, v int) { fmt.Printf("%s=%d\n", name, v) }

// instrumentScope3241Fixture holds one tenant with two sites/orgs plus the local
// user rows the site-membership predicate resolves.
type instrumentScope3241Fixture struct {
	tenantID      string
	orgA          string
	orgB          string
	siteA         string
	siteB         string
	staffA        string // site_member of siteA (has a site_members row)
	adminA        string // site_admin of siteA (no site_members row)
	multi         string // site_member of siteA AND siteB
	merchantStaff string // merchant direct staff: no site_members row
}

func newInstrumentScope3241Fixture(t *testing.T) instrumentScope3241Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}

	fx := instrumentScope3241Fixture{
		tenantID:      uuid.NewString(),
		orgA:          uuid.NewString(),
		orgB:          uuid.NewString(),
		siteA:         uuid.NewString(),
		siteB:         uuid.NewString(),
		staffA:        uuid.NewString(),
		adminA:        uuid.NewString(),
		multi:         uuid.NewString(),
		merchantStaff: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, fx.tenantID)

	for _, s := range []struct{ id, org, name string }{
		{fx.siteA, fx.orgA, "3241-A"},
		{fx.siteB, fx.orgB, "3241-B"},
	} {
		require.NoError(t, db.Create(&models.Site{
			ID: s.id, TenantID: fx.tenantID, OrgID: s.org, Name: s.name, Type: "normal", Status: "active",
		}).Error)
	}

	for _, u := range []struct{ id, org, name string }{
		{fx.staffA, fx.orgA, "staffA"},
		{fx.adminA, fx.orgA, "adminA"},
		{fx.multi, fx.orgA, "multi"},
		{fx.merchantStaff, fx.orgA, "merchantStaff"},
	} {
		require.NoError(t, db.Create(&models.User{
			ID: u.id, IAMSub: u.id, TenantID: fx.tenantID, OrgID: u.org,
			Username: "u3241" + uuid.NewString()[:6], Name: u.name, Role: "STAFF", Status: "active",
		}).Error)
	}

	// staffA belongs to siteA only; multi belongs to siteA + siteB (#1911);
	// adminA and merchantStaff have no site_members rows at all.
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: fx.tenantID, SiteID: fx.siteA, UserID: fx.staffA,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)
	for _, siteID := range []string{fx.siteA, fx.siteB} {
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: fx.tenantID, SiteID: siteID, UserID: fx.multi,
			Role: "site_member", Roles: []string{"site_member"}, Status: "active",
		}).Error)
	}

	return fx
}

// newInstrument3241 seeds one instrument row; org_id + site_id mirror production
// CreateInstrument, which always writes both columns.
func newInstrument3241(t *testing.T, tenantID, orgID, siteID, sn, description string) string {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	org := orgID
	id := uuid.NewString()
	require.NoError(t, db.Create(&models.Instrument{
		ID: id, TenantID: tenantID, OrgID: &org, SN: sn + uuid.NewString()[:6],
		Description: description, StockStatus: "in_stock",
		CurrentSiteID: siteUUID3241(siteID), SiteID: siteUUID3241(siteID),
	}).Error)
	return id
}

func siteUUID3241(s string) *uuid.UUID {
	parsed, err := uuid.Parse(s)
	if err != nil {
		return nil
	}
	return &parsed
}

// instrumentWriteRouter3241 mounts the three write handlers behind the same
// identity/tenant-scope middleware production uses.
func instrumentWriteRouter3241(actor testutil.TestActor, iam *services.IAMClient) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		if iam != nil {
			ctx = context.WithValue(ctx, middleware.ContextKeyIAMClient, iam)
		}
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.Use(middleware.ExplicitTenantScope())
	r.PUT("/instruments/:id", UpdateInstrument)
	r.DELETE("/instruments/:id", DeleteInstrument)
	r.DELETE("/instruments/batch", BatchDeleteInstruments)
	return r
}

func call3241(r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// instrumentRow3241 returns the stored row and its row count (0 when deleted).
func instrumentRow3241(t *testing.T, id string) (models.Instrument, int64) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	var row models.Instrument
	err := db.Where("id = ?", id).First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return models.Instrument{}, 0
	}
	require.NoError(t, err)
	var count int64
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).Count(&count).Error)
	return row, count
}

// newInstrumentScopeIAM3241 serves a real org tree:
// M (merchant root) → S1, S2; O (unrelated, no parent).
func newInstrumentScopeIAM3241(t *testing.T, merchantOrg, site1Org, site2Org, otherOrg string) *services.IAMClient {
	t.Helper()
	orgs := []map[string]interface{}{
		{"id": merchantOrg, "name": "3241-merchant", "parent_id": nil},
		{"id": site1Org, "name": "3241-site1", "parent_id": merchantOrg},
		{"id": site2Org, "name": "3241-site2", "parent_id": merchantOrg},
		{"id": otherOrg, "name": "3241-other", "parent_id": nil},
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.URL.Path == "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "svc-token-3241", "expires_in": 3600})
		case strings.HasPrefix(r.URL.Path, "/api/v1/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-3241"})
		case r.URL.Path == "/api/v1/organizations":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": orgs, "total": len(orgs), "page": 1, "page_size": 1000,
			})
		default:
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte(`{"error":"unexpected path"}`))
		}
	}))
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return services.NewIAMClientWithCredentials("ns-3241", "secret-3241")
}

func TestInstrumentWriteScope3241(t *testing.T) {
	t.Run("update", testInstrumentWriteScope3241Update)
	t.Run("delete", testInstrumentWriteScope3241Delete)
	t.Run("tenant-isolation", testInstrumentWriteScope3241TenantIsolation)
	t.Run("merchant-subtree", testInstrumentWriteScope3241MerchantSubtree)
	t.Run("fail-closed", testInstrumentWriteScope3241FailClosed)
}

func testInstrumentWriteScope3241Update(t *testing.T) {
	fx := newInstrumentScope3241Fixture(t)

	own := newInstrument3241(t, fx.tenantID, fx.orgA, fx.siteA, "UP-OWN", "original-own")
	other := newInstrument3241(t, fx.tenantID, fx.orgB, fx.siteB, "UP-OTHER", "original-other")

	// ① site_member of siteA updates its own site instrument → 200 + applied.
	memberRouter := instrumentWriteRouter3241(testutil.MakeSiteMember(fx.tenantID, fx.orgA, fx.staffA), nil)
	w := call3241(memberRouter, http.MethodPut, "/instruments/"+own, `{"description":"updated-by-3241"}`)
	token3241("UP_OWN_HTTP", w.Code)
	row, _ := instrumentRow3241(t, own)
	applied := 0
	if row.Description == "updated-by-3241" {
		applied = 1
	}
	token3241("UP_OWN_APPLIED", applied)

	// ② multi-site staff updates both siteA and siteB instruments (#1911).
	multiRouter := instrumentWriteRouter3241(testutil.MakeSiteMember(fx.tenantID, fx.orgA, fx.multi), nil)
	first := call3241(multiRouter, http.MethodPut, "/instruments/"+own, `{"description":"multi-first"}`)
	token3241("UP_MULTI_SITE_HTTP", first.Code)
	second := call3241(multiRouter, http.MethodPut, "/instruments/"+other, `{"description":"multi-second"}`)
	token3241("UP_MULTI_SITE_SECOND_HTTP", second.Code)

	// ③ site_member of siteA must not touch siteB.
	other2 := newInstrument3241(t, fx.tenantID, fx.orgB, fx.siteB, "UP-OTHER2", "original-other2")
	wStaff := call3241(memberRouter, http.MethodPut, "/instruments/"+other2, `{"description":"hijacked"}`)
	token3241("UP_OTHER_SITE_STAFF_HTTP", wStaff.Code)
	staffRow, _ := instrumentRow3241(t, other2)
	staffUnchanged := 0
	if staffRow.Description == "original-other2" {
		staffUnchanged = 1
	}

	// ④ site_admin of siteA (no site_members row) must not touch siteB either.
	other3 := newInstrument3241(t, fx.tenantID, fx.orgB, fx.siteB, "UP-OTHER3", "original-other3")
	adminRouter := instrumentWriteRouter3241(testutil.MakeSiteAdmin(fx.tenantID, fx.orgA, fx.adminA), nil)
	wAdmin := call3241(adminRouter, http.MethodPut, "/instruments/"+other3, `{"description":"hijacked-admin"}`)
	token3241("UP_OTHER_SITE_ADMIN_HTTP", wAdmin.Code)
	adminRow, _ := instrumentRow3241(t, other3)
	adminUnchanged := 0
	if adminRow.Description == "original-other3" {
		adminUnchanged = 1
	}
	token3241("UP_OTHER_SITE_DESC_UNCHANGED", staffUnchanged*adminUnchanged)
}

func testInstrumentWriteScope3241Delete(t *testing.T) {
	fx := newInstrumentScope3241Fixture(t)
	memberRouter := instrumentWriteRouter3241(testutil.MakeSiteMember(fx.tenantID, fx.orgA, fx.staffA), nil)

	own := newInstrument3241(t, fx.tenantID, fx.orgA, fx.siteA, "DEL-OWN", "own-to-delete")
	wOwn := call3241(memberRouter, http.MethodDelete, "/instruments/"+own, "")
	token3241("DEL_OWN_HTTP", wOwn.Code)
	_, ownCount := instrumentRow3241(t, own)
	gone := 0
	if ownCount == 0 {
		gone = 1
	}
	token3241("DEL_OWN_GONE", gone)

	other := newInstrument3241(t, fx.tenantID, fx.orgB, fx.siteB, "DEL-OTHER", "other-to-keep")
	wOther := call3241(memberRouter, http.MethodDelete, "/instruments/"+other, "")
	token3241("DEL_OTHER_SITE_HTTP", wOther.Code)
	_, otherCount := instrumentRow3241(t, other)
	kept := 0
	if otherCount == 1 {
		kept = 1
	}
	token3241("DEL_OTHER_SITE_KEPT", kept)

	batchOwn := newInstrument3241(t, fx.tenantID, fx.orgA, fx.siteA, "BDEL-OWN", "batch-own")
	batchOther := newInstrument3241(t, fx.tenantID, fx.orgB, fx.siteB, "BDEL-OTHER", "batch-other")
	wBatch := call3241(memberRouter, http.MethodDelete, "/instruments/batch",
		`{"ids":["`+batchOwn+`","`+batchOther+`"]}`)
	token3241("BDEL_HTTP", wBatch.Code)

	var batchResp struct {
		Deleted []string            `json:"deleted"`
		Failed  []map[string]string `json:"failed"`
	}
	require.NoError(t, json.Unmarshal(wBatch.Body.Bytes(), &batchResp))

	deletedOwn := 0
	for _, id := range batchResp.Deleted {
		if id == batchOwn {
			deletedOwn = 1
		}
	}
	token3241("BDEL_DELETED_OWN", deletedOwn)

	failedOther, reasonAD := 0, 0
	for _, entry := range batchResp.Failed {
		if entry["id"] == batchOther {
			failedOther = 1
			if entry["reason"] == "access denied" {
				reasonAD = 1
			}
		}
	}
	token3241("BDEL_FAILED_OTHER", failedOther)
	token3241("BDEL_REASON_AD", reasonAD)
	_, batchOtherCount := instrumentRow3241(t, batchOther)
	batchKept := 0
	if batchOtherCount == 1 {
		batchKept = 1
	}
	token3241("BDEL_OTHER_KEPT", batchKept)
}

func testInstrumentWriteScope3241TenantIsolation(t *testing.T) {
	fx := newInstrumentScope3241Fixture(t)
	target := newInstrument3241(t, fx.tenantID, fx.orgA, fx.siteA, "XT-TARGET", "cross-tenant-original")

	// A site_admin of a different tenant must still see 404 (no existence leak).
	otherTenant := uuid.NewString()
	otherOrg := uuid.NewString()
	actor := testutil.MakeSiteAdmin(otherTenant, otherOrg, uuid.NewString())
	router := instrumentWriteRouter3241(actor, nil)

	wUpdate := call3241(router, http.MethodPut, "/instruments/"+target, `{"description":"cross-tenant-update"}`)
	token3241("XT_UPDATE_HTTP", wUpdate.Code)
	row, count := instrumentRow3241(t, target)
	unchanged := 0
	if row.Description == "cross-tenant-original" && count == 1 {
		unchanged = 1
	}
	token3241("XT_UPDATE_DESC_UNCHANGED", unchanged)

	wDelete := call3241(router, http.MethodDelete, "/instruments/"+target, "")
	token3241("XT_DELETE_HTTP", wDelete.Code)
	_, afterCount := instrumentRow3241(t, target)
	kept := 0
	if afterCount == 1 {
		kept = 1
	}
	token3241("XT_DELETE_KEPT", kept)
}

func testInstrumentWriteScope3241MerchantSubtree(t *testing.T) {
	fx := newInstrumentScope3241Fixture(t)
	merchantOrg := uuid.NewString()
	subSiteOrg := uuid.NewString() // S2 of the merchant tree
	otherOrg := uuid.NewString()   // unrelated tree
	iam := newInstrumentScopeIAM3241(t, merchantOrg, uuid.NewString(), subSiteOrg, otherOrg)

	inSubtree := newInstrument3241(t, fx.tenantID, subSiteOrg, fx.siteA, "MA-SUB", "subtree-original")
	outside := newInstrument3241(t, fx.tenantID, otherOrg, fx.siteA, "MA-OUT", "outside-original")
	rootOrgInstrument := newInstrument3241(t, fx.tenantID, merchantOrg, fx.siteA, "MA-ROOT", "root-original")

	// merchant_admin: tid == oid == merchant root, whitelisted ADMIN (#2687).
	merchantAdmin := testutil.TestActor{
		TenantID: fx.tenantID, OrgID: merchantOrg, UserID: fx.adminA, Role: "ADMIN",
	}
	adminRouter := instrumentWriteRouter3241(merchantAdmin, iam)

	wSub := call3241(adminRouter, http.MethodPut, "/instruments/"+inSubtree, `{"description":"subtree-updated"}`)
	token3241("MA_SUBTREE_UPDATE_HTTP", wSub.Code)
	wSubDelete := call3241(adminRouter, http.MethodDelete, "/instruments/"+inSubtree, "")
	token3241("MA_SUBTREE_DELETE_HTTP", wSubDelete.Code)

	wOutside := call3241(adminRouter, http.MethodPut, "/instruments/"+outside, `{"description":"outside-hijacked"}`)
	token3241("MA_OUTSIDE_HTTP", wOutside.Code)
	outsideRow, _ := instrumentRow3241(t, outside)
	outsideUnchanged := 0
	if outsideRow.Description == "outside-original" {
		outsideUnchanged = 1
	}
	token3241("MA_OUTSIDE_DESC_UNCHANGED", outsideUnchanged)

	// Merchant direct staff (STAFF, tid == oid == merchant root, no site_members):
	// the existing predicate gives it [oid] == merchant root org (D3b, no widening).
	directStaff := testutil.TestActor{
		TenantID: fx.tenantID, OrgID: merchantOrg, UserID: fx.merchantStaff, Role: "STAFF",
	}
	staffRouter := instrumentWriteRouter3241(directStaff, iam)
	wRoot := call3241(staffRouter, http.MethodPut, "/instruments/"+rootOrgInstrument, `{"description":"root-updated"}`)
	token3241("MS_ROOT_UPDATE_HTTP", wRoot.Code)
}

func testInstrumentWriteScope3241FailClosed(t *testing.T) {
	fx := newInstrumentScope3241Fixture(t)
	target := newInstrument3241(t, fx.tenantID, fx.orgA, fx.siteA, "NS-TARGET", "no-scope-original")

	// Staff identity without org and without memberships: scope cannot be resolved.
	actor := testutil.TestActor{TenantID: fx.tenantID, UserID: uuid.NewString(), Role: "STAFF"}
	router := instrumentWriteRouter3241(actor, nil)

	wUpdate := call3241(router, http.MethodPut, "/instruments/"+target, `{"description":"no-scope-updated"}`)
	token3241("NS_UPDATE_HTTP", wUpdate.Code)
	row, count := instrumentRow3241(t, target)
	unchanged := 0
	if row.Description == "no-scope-original" && count == 1 {
		unchanged = 1
	}
	token3241("NS_DESC_UNCHANGED", unchanged)

	wDelete := call3241(router, http.MethodDelete, "/instruments/"+target, "")
	token3241("NS_DELETE_HTTP", wDelete.Code)
}
