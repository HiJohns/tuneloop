package handlers

// #3234 R2/R4/R5：数据可见范围口径（真实 handler + 真实测试库 + IAM stub）。
//
// 口径（Accepted Plan §2）：
//   - D1 唯一谓词 middleware.GetVisibleOrgIDs：商户直属身份（oid == tid == 商户根）
//     → 商户子树；网点级身份（oid != tid）→ 本组织。
//   - D2 applyInstrumentListScope = ApplyOrgScope（撤销 #1911 的「按 site_members
//     全部站点聚合」）：多网点员工只看到**当前登录网点**。
//   - D3 筛选选项 sites 下拉 = 同一可见组织集合（不再列出「可点但必空」的网点）。
//
// 夹具（G0）：商户 tid；网点 A（orgA）、网点 B（orgB）各 1 台乐器；他商户
// （otherTenant / otherOrg）1 台乐器 + 1 个网点。身份 6 类：
//   - MERCHANT_STAFF       商户直属 STAFF（oid == tid，无 site_members 行）
//   - MULTISITE_STAFF      两条 site_members（A + B），JWT oid = orgA
//   - MERCHANT_TECH        商户直属 member（oid == tid，无 site_members 行）
//   - SITE_TECH            网点级 repair_technician（oid = orgA）
//   - MERCHANT_ADMIN       商户管理员（ADMIN + oid == tid）
//   - OTHER_STAFF          他商户员工（otherTenant / otherOrg）
//
// IAM stub 只替代**外部** IAM（组织树）；被测 handler / middleware 一律真实执行。
// 机器可判定 token 见文件末尾各用例的 fmt.Printf（scripts/verify-3234.sh 逐行过滤）。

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
	scope3234Tenant      = "32340000-0000-4000-8000-000000000001"
	scope3234OrgA        = "32340000-0000-4000-8000-000000000002"
	scope3234OrgB        = "32340000-0000-4000-8000-000000000003"
	scope3234OtherTenant = "32340000-0000-4000-8000-000000000009"
	scope3234OtherOrg    = "32340000-0000-4000-8000-00000000000a"

	scope3234SNa = "3234-A"
	scope3234SNb = "3234-B"
	scope3234SNx = "3234-X"
)

// newScopeIAM3234 起一个 httptest IAM：组织树含商户根 tid（A/B 为其下级）与
// 他商户 otherTenant（otherOrg 为其下级），返回真实 *services.IAMClient。
// 只返回商户子树会让「跨商户 = 0」恒真（假绿），因此他商户组织必须在树里。
func newScopeIAM3234(t *testing.T) *services.IAMClient {
	t.Helper()
	orgs := []map[string]interface{}{
		{"id": scope3234Tenant, "name": "3234 商户", "parent_id": nil, "is_primary": false},
		{"id": scope3234OrgA, "name": "3234 网点A", "parent_id": scope3234Tenant},
		{"id": scope3234OrgB, "name": "3234 网点B", "parent_id": scope3234Tenant},
		{"id": scope3234OtherTenant, "name": "3234 他商户", "parent_id": nil},
		{"id": scope3234OtherOrg, "name": "3234 他商户网点", "parent_id": scope3234OtherTenant},
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.URL.Path == "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "svc-token-3234", "expires_in": 3600})
		case strings.HasPrefix(r.URL.Path, "/api/v1/namespaces"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-3234"})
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
	// namespace 取自 IAM_NAMESPACE（handlers TestMain = test-ns），stub 按前缀应答。
	return services.NewIAMClientWithCredentials("tuneloop_3234", "secret-3234")
}

type scopeFixture3234 struct {
	orgA, orgB       string // sites.org_id
	siteA, siteB     string // sites.id
	instA, instB     string
	instX            string
	siteX            string
	multiSiteStaffID string
}

// seedScope3234 建两台网点乐器（A/B）、他商户一台乐器与一个网点，以及一个多网点
// 员工的两条 site_members 行（D2 之后这两行不再影响乐器可见性）。
func seedScope3234(t *testing.T, db *gorm.DB) scopeFixture3234 {
	t.Helper()
	f := scopeFixture3234{
		orgA: scope3234OrgA, orgB: scope3234OrgB,
		siteA: uuid.NewString(), siteB: uuid.NewString(), siteX: uuid.NewString(),
		instA: uuid.NewString(), instB: uuid.NewString(), instX: uuid.NewString(),
		multiSiteStaffID: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, scope3234Tenant, scope3234OtherTenant)
	require.NoError(t, db.Create(&models.Site{ID: f.siteA, TenantID: scope3234Tenant, OrgID: f.orgA, Name: "3234-网点A", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: f.siteB, TenantID: scope3234Tenant, OrgID: f.orgB, Name: "3234-网点B", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: f.siteX, TenantID: scope3234OtherTenant, OrgID: scope3234OtherOrg, Name: "3234-他商户网点", Status: "active"}).Error)

	mkInstrument := func(id, tenant, org, site, sn string) {
		siteUUID := uuid.MustParse(site)
		orgCopy := org
		require.NoError(t, db.Create(&models.Instrument{
			ID: id, TenantID: tenant, OrgID: &orgCopy, SiteID: &siteUUID,
			SN: sn, StockStatus: "available",
		}).Error)
	}
	mkInstrument(f.instA, scope3234Tenant, f.orgA, f.siteA, scope3234SNa)
	mkInstrument(f.instB, scope3234Tenant, f.orgB, f.siteB, scope3234SNb)
	mkInstrument(f.instX, scope3234OtherTenant, scope3234OtherOrg, f.siteX, scope3234SNx)

	// 多网点员工本人（site_members.user_id 有 FK）。
	require.NoError(t, db.Create(&models.User{
		ID: f.multiSiteStaffID, IAMSub: f.multiSiteStaffID, TenantID: scope3234Tenant,
		OrgID: scope3234OrgA, Username: "scope3234multi", Name: "多网点员工",
		Role: "STAFF", Status: "active",
	}).Error)
	for _, site := range []string{f.siteA, f.siteB} {
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: scope3234Tenant, SiteID: site,
			UserID: f.multiSiteStaffID, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active",
		}).Error)
	}
	return f
}

// scopeRouter3234 镜像生产路由的中间件组合：
//   - /api/instruments 挂 middleware.ExplicitTenantScope()（backend/main.go:361）；
//   - /api/inventory/rent-setting、/api/common/sites、/api/instruments/filter-options
//     不挂（生产同样不挂，沿用自动租户作用域）。
func scopeRouter3234(actor testutil.TestActor, client *services.IAMClient, explicitTenant bool, register func(*gin.Engine)) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		ctx = context.WithValue(ctx, middleware.ContextKeyIAMClient, client)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	if explicitTenant {
		r.Use(middleware.ExplicitTenantScope())
	}
	register(r)
	return r
}

// scopeInstrumentRow 是 GET /api/instruments 列表行的可见范围内所需字段。
type scopeInstrumentRow struct {
	SN       string  `json:"sn"`
	TenantID string  `json:"tenant_id"`
	OrgID    *string `json:"org_id"`
}

func scopeListInstruments3234(t *testing.T, r *gin.Engine) []scopeInstrumentRow {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/instruments?page=1&pageSize=50", nil))
	require.Equal(t, http.StatusOK, w.Code, "GET /api/instruments must answer 200: %s", w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []scopeInstrumentRow `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp.Data.List
}

// crossCount3234 显式计算「越权行数」：返回行中 tenant 不是本商户、或 org 不在
// 该身份的期望可见组织集合内（不得写死 0，negatives 必须由数据算出）。
func crossCount3234(rows []scopeInstrumentRow, tenant string, visible map[string]bool) int {
	cross := 0
	for _, row := range rows {
		if row.TenantID != tenant {
			cross++
			continue
		}
		if row.OrgID == nil || !visible[*row.OrgID] {
			cross++
		}
	}
	return cross
}

func scopeSNS3234(rows []scopeInstrumentRow) []string {
	sns := make([]string, 0, len(rows))
	for _, row := range rows {
		sns = append(sns, row.SN)
	}
	return sns
}

func countSN3234(rows []scopeInstrumentRow, sn string) int {
	n := 0
	for _, row := range rows {
		if row.SN == sn {
			n++
		}
	}
	return n
}

func TestScope3234Instruments(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedScope3234(t, db)
	client := newScopeIAM3234(t)

	merchantSubtree := map[string]bool{scope3234Tenant: true, scope3234OrgA: true, scope3234OrgB: true}
	siteAOnly := map[string]bool{scope3234OrgA: true}

	type identity struct {
		token   string
		actor   testutil.TestActor
		visible map[string]bool
	}
	identities := []identity{
		{"MERCHANT_STAFF", testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234Tenant, UserID: uuid.NewString(), Role: "STAFF"}, merchantSubtree},
		{"MULTISITE_STAFF", testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234OrgA, UserID: f.multiSiteStaffID, Role: "STAFF"}, siteAOnly},
		{"MERCHANT_TECH", testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234Tenant, UserID: uuid.NewString(), Role: "member"}, merchantSubtree},
		{"SITE_TECH", testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234OrgA, UserID: uuid.NewString(), Role: "repair_technician"}, siteAOnly},
		{"MERCHANT_ADMIN", testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234Tenant, UserID: uuid.NewString(), Role: "ADMIN"}, merchantSubtree},
	}

	lists := map[string][]scopeInstrumentRow{}
	for _, id := range identities {
		router := scopeRouter3234(id.actor, client, true, func(r *gin.Engine) {
			r.GET("/instruments", GetInstruments)
		})
		lists[id.token] = scopeListInstruments3234(t, router)
	}

	// 他商户员工：只看到自己商户的乐器（跨商户负例的另一半）。
	otherRouter := scopeRouter3234(testutil.TestActor{TenantID: scope3234OtherTenant, OrgID: scope3234OtherOrg, UserID: uuid.NewString(), Role: "STAFF"}, client, true, func(r *gin.Engine) {
		r.GET("/instruments", GetInstruments)
	})
	otherRows := scopeListInstruments3234(t, otherRouter)

	// 越权面：所有身份返回行里「他商户」或「组织不在可见集合」的条数。
	cross := 0
	for _, id := range identities {
		cross += crossCount3234(lists[id.token], scope3234Tenant, id.visible)
	}
	cross += crossCount3234(otherRows, scope3234OtherTenant, map[string]bool{scope3234OtherOrg: true})

	merchantStaff := lists["MERCHANT_STAFF"]
	multiSite := lists["MULTISITE_STAFF"]
	merchantTech := lists["MERCHANT_TECH"]
	siteTech := lists["SITE_TECH"]
	merchantAdmin := lists["MERCHANT_ADMIN"]

	// D1：商户直属身份（无 site_members 行）不再空列表。
	require.ElementsMatch(t, []string{scope3234SNa, scope3234SNb}, scopeSNS3234(merchantStaff),
		"merchant-direct staff must see the merchant subtree (D1)")
	// D2：多网点员工 = 当前登录网点（A），B 站 0 条（撤销 #1911 聚合）。
	require.ElementsMatch(t, []string{scope3234SNa}, scopeSNS3234(multiSite),
		"multi-site staff must see the currently logged-in site only (D2)")
	require.Zero(t, countSN3234(multiSite, scope3234SNb), "site B instrument must stay invisible")
	// 商户直属 member（#3258 技师的承载身份之一）随 D1 取子树。
	require.ElementsMatch(t, []string{scope3234SNa, scope3234SNb}, scopeSNS3234(merchantTech),
		"merchant-direct member must see the merchant subtree (D1)")
	// 网点级技师 / 商户管理员不回归。
	require.ElementsMatch(t, []string{scope3234SNa}, scopeSNS3234(siteTech), "site-level tech keeps [oid]")
	require.ElementsMatch(t, []string{scope3234SNa, scope3234SNb}, scopeSNS3234(merchantAdmin), "merchant admin unchanged")
	// 跨商户 0（显式计算）。
	require.Zero(t, cross, "no identity may see cross-merchant instruments")
	require.ElementsMatch(t, []string{scope3234SNx}, scopeSNS3234(otherRows), "other merchant sees its own instrument only")

	fmt.Printf("LIST_MERCHANT_STAFF_SNS=%d\n", len(merchantStaff))
	fmt.Printf("LIST_MULTISITE_STAFF_SNS=%d\n", len(multiSite))
	fmt.Printf("LIST_MULTISITE_SITE_B_SNS=%d\n", countSN3234(multiSite, scope3234SNb))
	fmt.Printf("LIST_MERCHANT_TECH_SNS=%d\n", len(merchantTech))
	fmt.Printf("LIST_SITE_TECH_SNS=%d\n", len(siteTech))
	fmt.Printf("LIST_MERCHANT_ADMIN_SNS=%d\n", len(merchantAdmin))
	fmt.Printf("LIST_CROSS_MERCHANT_SNS=%d\n", cross)
}

func TestScope3234Inventory(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedScope3234(t, db)
	client := newScopeIAM3234(t)

	merchantSubtree := map[string]bool{scope3234Tenant: true, scope3234OrgA: true, scope3234OrgB: true}

	rentRouter := func(actor testutil.TestActor) *gin.Engine {
		h := &InventoryHandler{}
		return scopeRouter3234(actor, client, false, func(r *gin.Engine) {
			r.GET("/inventory/rent-setting", h.GetRentSetting)
		})
	}
	type rentRow struct {
		SN string `json:"sn"`
	}
	listRent := func(r *gin.Engine) []rentRow {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/inventory/rent-setting?page=1&pageSize=50", nil))
		require.Equal(t, http.StatusOK, w.Code, "GET /api/inventory/rent-setting must answer 200: %s", w.Body.String())
		var resp struct {
			Code int `json:"code"`
			Data struct {
				List []rentRow `json:"list"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data.List
	}

	merchantStaffRows := listRent(rentRouter(testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234Tenant, UserID: uuid.NewString(), Role: "STAFF"}))
	siteStaffRows := listRent(rentRouter(testutil.TestActor{TenantID: scope3234Tenant, OrgID: f.orgA, UserID: f.multiSiteStaffID, Role: "STAFF"}))

	require.Len(t, merchantStaffRows, 2, "merchant-direct staff must see the merchant subtree inventory (D1)")
	require.Len(t, siteStaffRows, 1, "site-level staff sees the current site only")

	// 网点列表：直属员工看到商户全部网点；他商户网点不得出现（tenant + org 双重收敛）。
	sitesRouter := func(actor testutil.TestActor) *gin.Engine {
		h := &SiteHandler{}
		return scopeRouter3234(actor, client, false, func(r *gin.Engine) {
			r.GET("/common/sites", h.ListSites)
		})
	}
	type siteRow struct {
		Name     string `json:"name"`
		TenantID string `json:"tenant_id"`
		OrgID    string `json:"org_id"`
	}
	listSites := func(r *gin.Engine) []siteRow {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/common/sites?page=1&pageSize=50", nil))
		require.Equal(t, http.StatusOK, w.Code, "GET /api/common/sites must answer 200: %s", w.Body.String())
		var resp struct {
			Code int `json:"code"`
			Data struct {
				List []siteRow `json:"list"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data.List
	}

	merchantSites := listSites(sitesRouter(testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234Tenant, UserID: uuid.NewString(), Role: "STAFF"}))
	crossSites := 0
	for _, s := range merchantSites {
		if s.TenantID != scope3234Tenant || !merchantSubtree[s.OrgID] {
			crossSites++
		}
	}
	require.Len(t, merchantSites, 2, "merchant-direct staff must see all merchant sites (D1)")
	require.Zero(t, crossSites, "site list must not leak cross-merchant sites")

	fmt.Printf("INV_RENT_MERCHANT_STAFF_ROWS=%d\n", len(merchantStaffRows))
	fmt.Printf("INV_RENT_SITE_STAFF_ROWS=%d\n", len(siteStaffRows))
	fmt.Printf("SITES_MERCHANT_STAFF_ROWS=%d\n", len(merchantSites))
	fmt.Printf("SITES_CROSS_MERCHANT_ROWS=%d\n", crossSites)
}

func TestScope3234FilterSites(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedScope3234(t, db)
	client := newScopeIAM3234(t)

	type siteOption struct {
		SiteID   string `json:"site_id"`
		SiteName string `json:"site_name"`
	}
	list := func(actor testutil.TestActor) []siteOption {
		router := scopeRouter3234(actor, client, false, func(r *gin.Engine) {
			r.GET("/instruments/filter-options", GetInstrumentFilterOptions)
		})
		w := httptest.NewRecorder()
		router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/instruments/filter-options", nil))
		require.Equal(t, http.StatusOK, w.Code, "GET /api/instruments/filter-options must answer 200: %s", w.Body.String())
		var resp struct {
			Code int `json:"code"`
			Data struct {
				Sites []siteOption `json:"sites"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data.Sites
	}

	merchantStaff := list(testutil.TestActor{TenantID: scope3234Tenant, OrgID: scope3234Tenant, UserID: uuid.NewString(), Role: "STAFF"})
	siteStaff := list(testutil.TestActor{TenantID: scope3234Tenant, OrgID: f.orgA, UserID: f.multiSiteStaffID, Role: "STAFF"})
	otherStaff := list(testutil.TestActor{TenantID: scope3234OtherTenant, OrgID: scope3234OtherOrg, UserID: uuid.NewString(), Role: "STAFF"})

	// 直属员工：商户子树的两台网点都有乐器 → 2 个候选。
	require.Len(t, merchantStaff, 2, "merchant-direct staff sees the merchant subtree site options (D3)")
	// 网点员工：只有本网点的候选（旧实现会列出两个「可点但必空」的网点）。
	require.Len(t, siteStaff, 1, "site-level staff sees only the current site option (D3)")
	require.Equal(t, f.siteA, siteStaff[0].SiteID)

	// 跨商户：候选网点不得越出各自身份的可见集合（显式计算 site_id → org 归属）。
	siteOrg := map[string]string{
		f.siteA: scope3234OrgA,
		f.siteB: scope3234OrgB,
		f.siteX: scope3234OtherOrg,
	}
	cross := 0
	for _, opts := range [][]siteOption{merchantStaff, siteStaff} {
		for _, opt := range opts {
			if siteOrg[opt.SiteID] == scope3234OtherOrg {
				cross++
			}
		}
	}
	// 他商户员工只看自己商户的网点（对称负例）。
	for _, opt := range otherStaff {
		if siteOrg[opt.SiteID] != scope3234OtherOrg {
			cross++
		}
	}
	require.Zero(t, cross, "cross-merchant sites must not appear in filter options")

	fmt.Printf("FILTER_SITES_MERCHANT_STAFF=%d\n", len(merchantStaff))
	fmt.Printf("FILTER_SITES_SITE_STAFF=%d\n", len(siteStaff))
	fmt.Printf("FILTER_SITES_CROSS_MERCHANT=%d\n", cross)
}
