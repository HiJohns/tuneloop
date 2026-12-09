package handlers

// #3241：乐器写路径（PUT/DELETE 单条 + DELETE 批量）按组织可见范围隔离。
//
// 缺陷：写路径只有 tenant 谓词，同租户跨网点/跨 org 子树可改可删。
// 修复：复用列表侧唯一可见性谓词（resolveInstrumentScope），
// 由 loadInstrumentForWrite 在取数层判定 OK / NotFound / Forbidden。
//
// 机器可判定 token（scripts/verify-3241.sh 逐行过滤成 artifact）：
//
//	#3241 UP_OWN_HTTP=200
//	#3241 UP_OWN_APPLIED=1
//	#3241 UP_MULTI_SITE_HTTP=200
//	#3241 UP_MULTI_SITE_SECOND_HTTP=200
//	#3241 UP_OTHER_SITE_ADMIN_HTTP=403
//	#3241 UP_OTHER_SITE_STAFF_HTTP=403
//	#3241 UP_OTHER_SITE_DESC_UNCHANGED=1
//	#3241 DEL_OWN_HTTP=200
//	#3241 DEL_OWN_GONE=1
//	#3241 DEL_OTHER_SITE_HTTP=403
//	#3241 DEL_OTHER_SITE_KEPT=1
//	#3241 BDEL_DELETED_OWN=1
//	#3241 BDEL_FAILED_OTHER=1
//	#3241 BDEL_OTHER_KEPT=1
//	#3241 BDEL_REASON_AD=1
//	#3241 XT_UPDATE_HTTP=404
//	#3241 XT_UPDATE_DESC_UNCHANGED=1
//	#3241 XT_DELETE_HTTP=404
//	#3241 XT_DELETE_KEPT=1
//	#3241 MA_SUBTREE_UPDATE_HTTP=200
//	#3241 MA_SUBTREE_DELETE_HTTP=200
//	#3241 MS_ROOT_UPDATE_HTTP=200
//	#3241 MA_OUTSIDE_HTTP=403
//	#3241 MA_OUTSIDE_DESC_UNCHANGED=1
//	#3241 NS_UPDATE_HTTP=403
//	#3241 NS_DELETE_HTTP=403
//	#3241 NS_DESC_UNCHANGED=1
//
// 组织树经脚本内 httptest IAM 注入真实 *services.IAMClient（R4）：
// 用 nil 客户端会走 getOrgDescendants 的降级路径（只返回 [orgID]），用例恒真。

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

const (
	scope3241MerchantOrg = "32410000-0000-4000-8000-000000000001" // 商户根 M
	scope3241SiteOrg1    = "32410000-0000-4000-8000-000000000002" // 网点组织 S1
	scope3241SiteOrg2    = "32410000-0000-4000-8000-000000000003" // 网点组织 S2
	scope3241OutsideOrg  = "32410000-0000-4000-8000-000000000009" // 同租户、不在 M 子树
)

// scope3241IAM builds the httptest IAM server returning M → S1/S2 plus the
// unrelated org O, and returns a real client (no nil-client fallback path).
func scope3241IAM(t *testing.T) *services.IAMClient {
	t.Helper()
	orgs := []map[string]interface{}{
		{"id": scope3241MerchantOrg, "name": "3241 商户", "parent_id": nil},
		{"id": scope3241SiteOrg1, "name": "3241 网点一", "parent_id": scope3241MerchantOrg},
		{"id": scope3241SiteOrg2, "name": "3241 网点二", "parent_id": scope3241MerchantOrg},
		{"id": scope3241OutsideOrg, "name": "3241 无关组织", "parent_id": nil},
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		// getNamespaceID asks for /api/v1/namespaces/<IAM_NAMESPACE>; the
		// namespace name comes from the environment, so match the prefix.
		if strings.HasPrefix(r.URL.Path, "/api/v1/namespaces/") {
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-3241"})
			return
		}
		switch r.URL.Path {
		case "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "svc-token-3241", "expires_in": 3600})
		case "/api/v1/organizations":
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

// scope3241Fixture is the shared seed: tenant T, orgs OA/OB, sites SA/SB and
// the local users / site_members rows the operators resolve through.
type scope3241Fixture struct {
	tenantID string
	sites    map[string]string // "A"/"B" → site id
	orgs     map[string]string // "A"/"B" → org id
	actors   map[string]testutil.TestActor
}

func scope3241Seed(t *testing.T) (scope3241Fixture, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Tenant{ID: tenantID, Name: "T3241", Status: "active"}).Error)
	fx := scope3241Fixture{
		tenantID: tenantID,
		sites:    map[string]string{"A": uuid.NewString(), "B": uuid.NewString()},
		orgs:     map[string]string{"A": uuid.NewString(), "B": uuid.NewString()},
		actors:   map[string]testutil.TestActor{},
	}
	for _, key := range []string{"A", "B"} {
		require.NoError(t, db.Create(&models.Site{
			ID: fx.sites[key], TenantID: tenantID, OrgID: fx.orgs[key],
			Name: "3241 网点" + key, Type: "normal", Status: "active",
		}).Error)
	}

	// localUser seeds a users row so resolveOperatorSiteMemberships can map
	// iam_sub → users.id (production path, not a stub).
	localUser := func(orgID, role string) string {
		iamSub := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: uuid.NewString(), IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
			Role: role, Name: "3241 user " + role, Status: "active",
		}).Error)
		return iamSub
	}
	siteMember := func(iamSub, siteID string) {
		var u models.User
		require.NoError(t, db.Select("id").Where("iam_sub = ?", iamSub).First(&u).Error)
		require.NoError(t, db.Create(&models.SiteMember{
			TenantID: tenantID, SiteID: siteID, UserID: u.ID, Role: "staff", Roles: []string{"staff"}, Status: "active",
		}).Error)
	}

	// staffSA: site_member with a site_members(SA) row.
	staffSA := localUser(fx.orgs["A"], "STAFF")
	siteMember(staffSA, fx.sites["A"])
	// siteAdminA: ADMIN with oid=OA but no membership row → org scope [OA].
	siteAdminA := localUser(fx.orgs["A"], "ADMIN")
	// multiSite: site_member with memberships in BOTH SA and SB (#1911).
	multiSite := localUser(fx.orgs["A"], "STAFF")
	siteMember(multiSite, fx.sites["A"])
	siteMember(multiSite, fx.sites["B"])

	fx.actors["staffSA"] = testutil.TestActor{TenantID: tenantID, OrgID: fx.orgs["A"], UserID: staffSA, Role: "STAFF"}
	fx.actors["siteAdminA"] = testutil.TestActor{TenantID: tenantID, OrgID: fx.orgs["A"], UserID: siteAdminA, Role: "ADMIN"}
	fx.actors["multiSite"] = testutil.TestActor{TenantID: tenantID, OrgID: fx.orgs["A"], UserID: multiSite, Role: "STAFF"}
	// noscope: staff role with NO org and NO membership row (anomalous token).
	// noscope: staff role with NO org in the token and NO membership row
	// (anomalous token). The local users row still needs a valid uuid org.
	fx.actors["noscope"] = testutil.TestActor{TenantID: tenantID, OrgID: "", UserID: localUser(fx.orgs["A"], "STAFF"), Role: "STAFF"}
	return fx, db
}

// scope3241Instrument seeds one instrument in the given site/org.
func scope3241Instrument(t *testing.T, db *gorm.DB, tenantID, orgID, siteID, description string) string {
	t.Helper()
	id := uuid.NewString()
	siteUUID, err := uuid.Parse(siteID)
	require.NoError(t, err)
	org := orgID
	row := &models.Instrument{
		ID: id, TenantID: tenantID, SN: "SN3241" + uuid.NewString()[:8],
		SiteID: &siteUUID, StockStatus: models.StockStatusAvailable, Description: description,
	}
	if org != "" {
		row.OrgID = &org
	}
	require.NoError(t, db.Create(row).Error)
	return id
}

// scope3241Router wires the production handlers the way main.go does
// (ExplicitTenantScope on the route group) plus the actor/IAM context.
func scope3241Router(actor testutil.TestActor, iamClient *services.IAMClient) *gin.Engine {
	r := gin.New()
	r.Use(middleware.ExplicitTenantScope())
	r.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		if iamClient != nil {
			ctx = context.WithValue(ctx, middleware.ContextKeyIAMClient, iamClient)
		}
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.PUT("/instruments/:id", UpdateInstrument)
	r.DELETE("/instruments/:id", DeleteInstrument)
	r.DELETE("/instruments/batch", BatchDeleteInstruments)
	return r
}

func scope3241Call(t *testing.T, actor testutil.TestActor, iamClient *services.IAMClient, method, path, body string) int {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	scope3241Router(actor, iamClient).ServeHTTP(w, req)
	return w.Code
}

func scope3241Description(t *testing.T, db *gorm.DB, id string) string {
	t.Helper()
	var row models.Instrument
	if err := db.Select("description").Where("id = ?", id).First(&row).Error; err != nil {
		return "<missing>"
	}
	return row.Description
}

func scope3241Exists(t *testing.T, db *gorm.DB, id string) bool {
	t.Helper()
	var count int64
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).Count(&count).Error)
	return count > 0
}

// scope3241Token prints a machine-readable token line (integer only).
func scope3241Token(name string, value int) {
	fmt.Printf("#3241 %s=%d\n", name, value)
}

func scope3241Flag(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func TestInstrumentWriteScope3241(t *testing.T) {
	t.Run("update", func(t *testing.T) {
		fx, db := scope3241Seed(t)
		own := scope3241Instrument(t, db, fx.tenantID, fx.orgs["A"], fx.sites["A"], "own-before")
		other := scope3241Instrument(t, db, fx.tenantID, fx.orgs["B"], fx.sites["B"], "other-before")

		code := scope3241Call(t, fx.actors["staffSA"], nil, http.MethodPut, "/instruments/"+own, `{"description":"own-after"}`)
		scope3241Token("UP_OWN_HTTP", code)
		scope3241Token("UP_OWN_APPLIED", scope3241Flag(scope3241Description(t, db, own) == "own-after"))

		// Cross-site attempts run before the multi-site operator, so the
		// "unchanged" assertion observes only the denied writes.
		code = scope3241Call(t, fx.actors["siteAdminA"], nil, http.MethodPut, "/instruments/"+other, `{"description":"admin-hijack"}`)
		scope3241Token("UP_OTHER_SITE_ADMIN_HTTP", code)
		code = scope3241Call(t, fx.actors["staffSA"], nil, http.MethodPut, "/instruments/"+other, `{"description":"staff-hijack"}`)
		scope3241Token("UP_OTHER_SITE_STAFF_HTTP", code)
		scope3241Token("UP_OTHER_SITE_DESC_UNCHANGED", scope3241Flag(scope3241Description(t, db, other) == "other-before"))

		// #1911 multi-site staff: both sites are inside the visible range.
		code = scope3241Call(t, fx.actors["multiSite"], nil, http.MethodPut, "/instruments/"+own, `{"description":"multi-own"}`)
		scope3241Token("UP_MULTI_SITE_HTTP", code)
		code = scope3241Call(t, fx.actors["multiSite"], nil, http.MethodPut, "/instruments/"+other, `{"description":"multi-other"}`)
		scope3241Token("UP_MULTI_SITE_SECOND_HTTP", code)

		require.Equal(t, http.StatusOK, scope3241Call(t, fx.actors["siteAdminA"], nil, http.MethodPut, "/instruments/"+own, `{"description":"admin-own"}`))
	})

	t.Run("delete", func(t *testing.T) {
		fx, db := scope3241Seed(t)

		ownDelete := scope3241Instrument(t, db, fx.tenantID, fx.orgs["A"], fx.sites["A"], "own-delete")
		code := scope3241Call(t, fx.actors["staffSA"], nil, http.MethodDelete, "/instruments/"+ownDelete, "")
		scope3241Token("DEL_OWN_HTTP", code)
		scope3241Token("DEL_OWN_GONE", scope3241Flag(!scope3241Exists(t, db, ownDelete)))

		otherDelete := scope3241Instrument(t, db, fx.tenantID, fx.orgs["B"], fx.sites["B"], "other-delete")
		code = scope3241Call(t, fx.actors["staffSA"], nil, http.MethodDelete, "/instruments/"+otherDelete, "")
		scope3241Token("DEL_OTHER_SITE_HTTP", code)
		scope3241Token("DEL_OTHER_SITE_KEPT", scope3241Flag(scope3241Exists(t, db, otherDelete)))

		batchOwn := scope3241Instrument(t, db, fx.tenantID, fx.orgs["A"], fx.sites["A"], "batch-own")
		batchOther := scope3241Instrument(t, db, fx.tenantID, fx.orgs["B"], fx.sites["B"], "batch-other")
		body := `{"ids":["` + batchOwn + `","` + batchOther + `"]}`
		req := httptest.NewRequest(http.MethodDelete, "/instruments/batch", strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		scope3241Router(fx.actors["staffSA"], nil).ServeHTTP(w, req)

		var resp struct {
			Code    int                 `json:"code"`
			Deleted []string            `json:"deleted"`
			Failed  []map[string]string `json:"failed"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))

		scope3241Token("BDEL_DELETED_OWN", scope3241Flag(len(resp.Deleted) == 1 && resp.Deleted[0] == batchOwn))
		scope3241Token("BDEL_FAILED_OTHER", scope3241Flag(len(resp.Failed) == 1 && resp.Failed[0]["id"] == batchOther))
		scope3241Token("BDEL_OTHER_KEPT", scope3241Flag(scope3241Exists(t, db, batchOther)))
		reasonAd := len(resp.Failed) == 1 && resp.Failed[0]["reason"] == "access denied"
		scope3241Token("BDEL_REASON_AD", scope3241Flag(reasonAd))
	})

	t.Run("tenant", func(t *testing.T) {
		fx, db := scope3241Seed(t)
		foreign := scope3241Instrument(t, db, fx.tenantID, fx.orgs["A"], fx.sites["A"], "tenant-one")

		otherTenant := uuid.NewString()
		crossActor := testutil.TestActor{TenantID: otherTenant, OrgID: otherTenant, UserID: uuid.NewString(), Role: "ADMIN"}

		code := scope3241Call(t, crossActor, nil, http.MethodPut, "/instruments/"+foreign, `{"description":"cross-hijack"}`)
		scope3241Token("XT_UPDATE_HTTP", code)
		scope3241Token("XT_UPDATE_DESC_UNCHANGED", scope3241Flag(scope3241Description(t, db, foreign) == "tenant-one"))

		code = scope3241Call(t, crossActor, nil, http.MethodDelete, "/instruments/"+foreign, "")
		scope3241Token("XT_DELETE_HTTP", code)
		scope3241Token("XT_DELETE_KEPT", scope3241Flag(scope3241Exists(t, db, foreign)))
	})

	t.Run("merchant", func(t *testing.T) {
		_, db := scope3241Seed(t)
		iamClient := scope3241IAM(t)

		require.NoError(t, db.Create(&models.Tenant{ID: scope3241MerchantOrg, Name: "T3241M", Status: "active"}).Error)

		// Instrument rows belong to the merchant tenant M; the org varies.
		subtreeUpdate := uuid.NewString()
		siteOrg := scope3241SiteOrg2
		require.NoError(t, db.Create(&models.Instrument{
			ID: subtreeUpdate, TenantID: scope3241MerchantOrg, OrgID: &siteOrg, SN: "SN3241SUB" + uuid.NewString()[:6],
			StockStatus: models.StockStatusAvailable, Description: "subtree-before",
		}).Error)
		subtreeDelete := uuid.NewString()
		require.NoError(t, db.Create(&models.Instrument{
			ID: subtreeDelete, TenantID: scope3241MerchantOrg, OrgID: &siteOrg, SN: "SN3241DEL" + uuid.NewString()[:6],
			StockStatus: models.StockStatusAvailable,
		}).Error)
		rootOrg := scope3241MerchantOrg
		rootRow := uuid.NewString()
		require.NoError(t, db.Create(&models.Instrument{
			ID: rootRow, TenantID: scope3241MerchantOrg, OrgID: &rootOrg, SN: "SN3241ROOT" + uuid.NewString()[:6],
			StockStatus: models.StockStatusAvailable,
		}).Error)
		outsideOrg := scope3241OutsideOrg
		outside := uuid.NewString()
		require.NoError(t, db.Create(&models.Instrument{
			ID: outside, TenantID: scope3241MerchantOrg, OrgID: &outsideOrg, SN: "SN3241OUT" + uuid.NewString()[:6],
			StockStatus: models.StockStatusAvailable, Description: "outside-before",
		}).Error)

		merchantAdmin := testutil.TestActor{
			TenantID: scope3241MerchantOrg, OrgID: scope3241MerchantOrg,
			UserID: uuid.NewString(), Role: "ADMIN",
		}
		code := scope3241Call(t, merchantAdmin, iamClient, http.MethodPut, "/instruments/"+subtreeUpdate, `{"description":"subtree-after"}`)
		scope3241Token("MA_SUBTREE_UPDATE_HTTP", code)
		code = scope3241Call(t, merchantAdmin, iamClient, http.MethodDelete, "/instruments/"+subtreeDelete, "")
		scope3241Token("MA_SUBTREE_DELETE_HTTP", code)

		// 商户直属员工（STAFF、tid==oid、无 site_members）可见集为 [oid]=商户根。
		merchantStaff := testutil.TestActor{
			TenantID: scope3241MerchantOrg, OrgID: scope3241MerchantOrg,
			UserID: uuid.NewString(), Role: "STAFF",
		}
		code = scope3241Call(t, merchantStaff, iamClient, http.MethodPut, "/instruments/"+rootRow, `{"description":"root-after"}`)
		scope3241Token("MS_ROOT_UPDATE_HTTP", code)

		code = scope3241Call(t, merchantAdmin, iamClient, http.MethodPut, "/instruments/"+outside, `{"description":"outside-after"}`)
		scope3241Token("MA_OUTSIDE_HTTP", code)
		scope3241Token("MA_OUTSIDE_DESC_UNCHANGED", scope3241Flag(scope3241Description(t, db, outside) == "outside-before"))
	})

	t.Run("noscope", func(t *testing.T) {
		fx, db := scope3241Seed(t)
		target := scope3241Instrument(t, db, fx.tenantID, fx.orgs["A"], fx.sites["A"], "noscope-before")

		code := scope3241Call(t, fx.actors["noscope"], nil, http.MethodPut, "/instruments/"+target, `{"description":"noscope-after"}`)
		scope3241Token("NS_UPDATE_HTTP", code)
		code = scope3241Call(t, fx.actors["noscope"], nil, http.MethodDelete, "/instruments/"+target, "")
		scope3241Token("NS_DELETE_HTTP", code)
		scope3241Token("NS_DESC_UNCHANGED", scope3241Flag(scope3241Description(t, db, target) == "noscope-before"))
	})
}
