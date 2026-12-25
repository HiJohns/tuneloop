package handlers

// #3656 Rev3 R1：当前登录组织上下文 + scope 过滤 + 认领 + created_by + 守卫的定向测试。
// 所有 token 输出由 scripts/verify-3656.sh r1 提取。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type vis3656Fixture struct {
	db *gorm.DB
	r  *gin.Engine

	tenantA, orgA                   string
	tenantB, orgB                   string
	siteA1, siteA2, siteB1          string
	siteOrgA1, siteOrgA2, siteOrgB1 string

	merchantAdminSub string
	merchantStaffSub string
	pureTechLocal    string
	pureTechSub      string
	otherTechLocal   string
	otherTechSub     string
	combinedLocal    string
	combinedSub      string
	siteAdminSub     string
	siteMemberSub    string
	stale163Sub      string
	crossUserSub     string
	platformSub      string
	techBLocal       string
	techBSub         string
	customerSub      string
	otherCustomerSub string
	ensureUserLocal  string
	ensureSub        string
	profileUserLocal string

	wA1Unclaimed     string
	wA1OwnWorker     string
	wA1OtherAssigned string
	wA1Closed        string
	wA1CreatedBySite string
	wCombinedOwn     string
	wHistoricalNull  string
	wA2Unclaimed     string
	wNoSiteUnclaimed string
	wB1Unclaimed     string
	wDirtySiteB      string
	wCustomerOwn     string
	wTimeOld         string
	wTimeMid         string
	wTimeNew         string

	sAOwnSub     string
	sAOwnLocal   string
	sAOtherTechA string
	sAAssignedB  string
	sBAssignedA  string
	sCustomerOwn string
	sCombinedOwn string
	sTimeOld     string
	sTimeNew     string
}

func mkUser3656(t *testing.T, db *gorm.DB, tenant, org, name string) (localID, sub string) {
	t.Helper()
	localID = uuid.NewString()
	sub = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: sub, TenantID: tenant, OrgID: org,
		Username: "u3656-" + name + "-" + uuid.NewString()[:6], Name: name, Status: "active",
	}).Error)
	return localID, sub
}

func seedWork3656(t *testing.T, db *gorm.DB, tenant, site, user, status string, worker, createdBy *string, createdAt time.Time, desc string) string {
	t.Helper()
	rr := models.RepairRequest{
		ID:               uuid.NewString(),
		TenantID:         tenant,
		UserID:           user,
		UserInstrumentID: uuid.NewString(),
		Status:           status,
		Type:             "warranty",
		Description:      desc,
		MerchantType:     "full",
		WorkerID:         worker,
		CreatedBy:        createdBy,
		Photos:           "[]",
		ReceivePhotos:    "[]",
		CreatedAt:        createdAt,
		UpdatedAt:        createdAt,
	}
	if site != "" {
		rr.SiteID = site
	}
	q := db
	if site == "" {
		q = db.Omit("site_id")
	}
	require.NoError(t, q.Create(&rr).Error)
	return rr.ID
}

func seedSvc3656(t *testing.T, db *gorm.DB, tenant, tech, user, status, code string, createdAt time.Time) string {
	t.Helper()
	tid := tech
	rc := code
	rr := models.RepairRequest{
		ID:            uuid.NewString(),
		TenantID:      tenant,
		UserID:        user,
		Status:        status,
		Type:          repairServiceTypeVal,
		Description:   "svc-" + code,
		TechnicianID:  &tid,
		RepairCode:    &rc,
		Photos:        "[]",
		ReceivePhotos: "[]",
		CreatedAt:     createdAt,
		UpdatedAt:     createdAt,
	}
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&rr).Error)
	return rr.ID
}

func setupVis3656(t *testing.T) *vis3656Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test db unavailable")
	}
	f := &vis3656Fixture{
		db:        db,
		tenantA:   uuid.NewString(),
		orgA:      uuid.NewString(),
		tenantB:   uuid.NewString(),
		orgB:      uuid.NewString(),
		siteA1:    uuid.NewString(),
		siteA2:    uuid.NewString(),
		siteB1:    uuid.NewString(),
		siteOrgA1: uuid.NewString(),
		siteOrgA2: uuid.NewString(),
		siteOrgB1: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, f.tenantA, f.tenantB)
	require.NoError(t, db.Create(&models.Merchant{
		TenantID: f.tenantA, OrgID: f.orgA, Code: "M3656A-" + uuid.NewString()[:6],
		Name: "商户A3656", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	require.NoError(t, db.Create(&models.Merchant{
		TenantID: f.tenantB, OrgID: f.orgB, Code: "M3656B-" + uuid.NewString()[:6],
		Name: "商户B3656", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	for _, s := range []models.Site{
		{ID: f.siteA1, TenantID: f.tenantA, OrgID: f.siteOrgA1, Name: "A1", Status: "active"},
		{ID: f.siteA2, TenantID: f.tenantA, OrgID: f.siteOrgA2, Name: "A2", Status: "active"},
		{ID: f.siteB1, TenantID: f.tenantB, OrgID: f.siteOrgB1, Name: "B1", Status: "active"},
	} {
		require.NoError(t, db.Create(&s).Error)
	}

	_, f.merchantAdminSub = mkUser3656(t, db, f.tenantA, f.orgA, "m-admin")
	_, f.merchantStaffSub = mkUser3656(t, db, f.tenantA, f.orgA, "m-staff")
	f.pureTechLocal, f.pureTechSub = mkUser3656(t, db, f.tenantA, f.orgA, "pure-tech")
	f.otherTechLocal, f.otherTechSub = mkUser3656(t, db, f.tenantA, f.orgA, "other-tech")
	f.combinedLocal, f.combinedSub = mkUser3656(t, db, f.tenantA, f.orgA, "combined")
	_, f.siteAdminSub = mkUser3656(t, db, f.tenantA, f.siteOrgA1, "site-admin")
	_, f.siteMemberSub = mkUser3656(t, db, f.tenantA, f.siteOrgA1, "site-member")
	_, f.stale163Sub = mkUser3656(t, db, f.tenantA, f.siteOrgA1, "stale-163")
	_, f.crossUserSub = mkUser3656(t, db, f.tenantA, f.orgA, "cross-user")
	_, f.platformSub = mkUser3656(t, db, f.tenantA, f.orgA, "platform")
	f.techBLocal, f.techBSub = mkUser3656(t, db, f.tenantB, f.orgB, "tech-b")
	_, f.customerSub = mkUser3656(t, db, f.tenantA, f.orgA, "customer-a")
	_, f.otherCustomerSub = mkUser3656(t, db, f.tenantA, f.orgA, "other-customer")
	f.ensureUserLocal, f.ensureSub = mkUser3656(t, db, f.tenantA, f.siteOrgA1, "ensure-user")
	f.profileUserLocal, _ = mkUser3656(t, db, f.tenantA, f.orgA, "profile-user")

	// 本地 site_members 行（不应再放大任何角色能力）。
	siteMember := func(sub, siteID, role string, roles []string) {
		t.Helper()
		var local models.User
		require.NoError(t, db.Where("iam_sub = ?", sub).First(&local).Error)
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: f.tenantA, SiteID: siteID, UserID: local.ID,
			Role: role, Roles: roles, Status: "active",
		}).Error)
	}
	siteMember(f.ensureSub, f.siteA1, "site_member", []string{"site_member", "repair_technician", "site_admin"})
	// 跨 org 放大负例：本地 site_admin + repair_technician，但当前登录上下文为商户 A 员工。
	siteMember(f.crossUserSub, f.siteA1, "site_admin", []string{"site_admin", "repair_technician"})
	// 163 形态：本地/功能角色含 tech，但登录在网点上下文必须丢弃 tech。
	siteMember(f.stale163Sub, f.siteA1, "site_member", []string{"site_member", "repair_technician"})
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: f.pureTechLocal, TenantID: f.orgA, Status: "active",
	}).Error)

	base := time.Now().Add(-48 * time.Hour).Truncate(time.Second)
	cust := f.otherCustomerSub
	createdBySite := f.siteMemberSub
	createdByOther := f.otherCustomerSub
	workerOther := f.otherTechSub
	f.wA1Unclaimed = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(2*time.Hour), "A1-unclaimed")
	f.wA1OwnWorker = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusRepairing, &f.pureTechSub, &createdByOther, base.Add(3*time.Hour), "A1-own-tech")
	f.wA1OtherAssigned = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusRepairing, &workerOther, &createdByOther, base.Add(4*time.Hour), "A1-other-tech")
	f.wA1Closed = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusClosed, nil, &createdByOther, base.Add(5*time.Hour), "A1-closed")
	f.wA1CreatedBySite = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusPendingAssessment, nil, &createdBySite, base.Add(6*time.Hour), "A1-created-by-site-member")
	f.wCombinedOwn = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusRepairing, &f.combinedSub, &createdByOther, base.Add(6*time.Hour+time.Minute), "A1-combined-own")
	f.wHistoricalNull = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusPendingAssessment, nil, nil, base.Add(7*time.Hour), "A1-historical-null")
	f.wA2Unclaimed = seedWork3656(t, db, f.orgA, f.siteA2, cust, models.RepairReqStatusPendingShip, nil, &createdByOther, base.Add(8*time.Hour), "A2-unclaimed")
	f.wNoSiteUnclaimed = seedWork3656(t, db, f.orgA, "", cust, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(9*time.Hour), "no-site-unclaimed")
	f.wB1Unclaimed = seedWork3656(t, db, f.orgB, f.siteB1, cust, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(10*time.Hour), "B1-unclaimed")
	f.wDirtySiteB = seedWork3656(t, db, f.orgA, f.siteB1, cust, models.RepairReqStatusPendingAssessment, &f.pureTechSub, &createdByOther, base.Add(11*time.Hour), "dirty-siteB-tenantA")
	f.wCustomerOwn = seedWork3656(t, db, f.orgA, f.siteA1, f.customerSub, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(12*time.Hour), "customer-own")
	f.wTimeOld = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(0*time.Hour), "time-old")
	f.wTimeMid = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(24*time.Hour), "time-mid")
	f.wTimeNew = seedWork3656(t, db, f.orgA, f.siteA1, cust, models.RepairReqStatusPendingAssessment, nil, &createdByOther, base.Add(36*time.Hour), "time-new")

	f.sAOwnSub = seedSvc3656(t, db, f.orgA, f.pureTechSub, cust, models.RepairReqStatusPendingQuote, "S3656A", base.Add(1*time.Hour))
	f.sAOwnLocal = seedSvc3656(t, db, f.orgA, f.pureTechLocal, cust, models.RepairReqStatusPendingQuote, "S3656B", base.Add(2*time.Hour))
	f.sAOtherTechA = seedSvc3656(t, db, f.orgA, f.otherTechLocal, cust, models.RepairReqStatusPendingQuote, "S3656C", base.Add(3*time.Hour))
	f.sAAssignedB = seedSvc3656(t, db, f.orgA, f.techBLocal, cust, models.RepairReqStatusPendingQuote, "S3656D", base.Add(4*time.Hour))
	f.sBAssignedA = seedSvc3656(t, db, f.orgB, f.pureTechLocal, cust, models.RepairReqStatusPendingQuote, "S3656E", base.Add(5*time.Hour))
	f.sCustomerOwn = seedSvc3656(t, db, f.orgA, f.otherTechLocal, f.customerSub, models.RepairReqStatusPendingQuote, "S3656F", base.Add(6*time.Hour))
	f.sCombinedOwn = seedSvc3656(t, db, f.orgA, f.combinedLocal, cust, models.RepairReqStatusPendingQuote, "S3656G", base.Add(7*time.Hour))
	f.sTimeOld = seedSvc3656(t, db, f.orgA, f.otherTechLocal, cust, models.RepairReqStatusPendingQuote, "STOLD", base.Add(0*time.Hour))
	f.sTimeNew = seedSvc3656(t, db, f.orgA, f.otherTechLocal, cust, models.RepairReqStatusPendingQuote, "STNEW", base.Add(36*time.Hour))

	rrHandler := NewRepairRequestHandler()
	svcHandler := NewRepairServiceHandler()
	tpHandler := NewTechnicianProfileHandler()
	r := gin.New()
	r.GET("/site-members/me", GetMyRoles)
	r.GET("/repair-requests", rrHandler.List)
	r.GET("/repair-requests/:id", rrHandler.Get)
	r.POST("/repair-requests/:id/claim", ClaimRepairRequest)
	r.GET("/merchant/repair-requests", ListMerchantRepairRequests)
	r.GET("/repair-services", svcHandler.ListTasks)
	r.GET("/admin/repair-services", ListMerchantRepairServices)
	r.GET("/user/repair-services/:id", svcHandler.Get)
	r.POST("/user/repair-services", svcHandler.Create)
	r.POST("/technician-profiles", tpHandler.Create)
	r.PUT("/technician-profiles/:id/status", tpHandler.SetStatus)
	f.r = r
	return f
}

func actor3656MerchantAdmin(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.merchantAdminSub, Role: "OWNER", FunctionalRoles: []string{"merchant_admin"}}
}
func actor3656MerchantStaff(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.merchantStaffSub, Role: "STAFF", FunctionalRoles: []string{"merchant_staff"}}
}
func actor3656PureTech(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.pureTechSub, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
}
func actor3656OtherTech(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.otherTechSub, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
}
func actor3656Combined(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.combinedSub, Role: "STAFF", FunctionalRoles: []string{"merchant_admin", "repair_technician"}}
}
func actor3656SiteAdmin(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.siteOrgA1, UserID: f.siteAdminSub, Role: "ADMIN", FunctionalRoles: []string{"site_admin"}}
}
func actor3656SiteMember(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.siteOrgA1, UserID: f.siteMemberSub, Role: "STAFF", FunctionalRoles: []string{"site_member"}}
}
func actor3656Stale163(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.siteOrgA1, UserID: f.stale163Sub, Role: "STAFF", FunctionalRoles: []string{"site_member", "repair_technician", "site_admin"}}
}
func actor3656CrossUser(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.crossUserSub, Role: "STAFF", FunctionalRoles: []string{"merchant_staff"}}
}
func actor3656Platform(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.platformSub, Role: "STAFF", FunctionalRoles: []string{"namespace_admin", "repair_technician"}}
}
func actor3656TechB(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantB, OrgID: f.orgB, UserID: f.techBSub, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
}
func actor3656Customer(f *vis3656Fixture) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.customerSub, Role: "USER"}
}

func call3656(t *testing.T, f *vis3656Fixture, method, path string, actor testutil.TestActor) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	req.Header.Set("Content-Type", "application/json")
	req = req.WithContext(actor.InjectContext(req.Context()))
	w := httptest.NewRecorder()
	f.r.ServeHTTP(w, req)
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func listIDs3656(resp map[string]interface{}) []string {
	data, _ := resp["data"].(map[string]interface{})
	raw, _ := data["list"].([]interface{})
	out := make([]string, 0, len(raw))
	for _, it := range raw {
		m, ok := it.(map[string]interface{})
		if !ok {
			continue
		}
		if id, ok := m["id"].(string); ok {
			out = append(out, id)
		}
	}
	return out
}

func code3656(resp map[string]interface{}) int {
	if v, ok := resp["code"].(float64); ok {
		return int(v)
	}
	return 0
}

func repairAccess3656(resp map[string]interface{}) map[string]interface{} {
	data, _ := resp["data"].(map[string]interface{})
	ra, _ := data["repair_access"].(map[string]interface{})
	return ra
}

func strSliceFromJSON(v interface{}) []string {
	raw, _ := v.([]interface{})
	out := make([]string, 0, len(raw))
	for _, it := range raw {
		if s, ok := it.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

func hasAll3656(list []string, wants ...string) bool {
	for _, w := range wants {
		if !repairStringInList(list, w) {
			return false
		}
	}
	return true
}

func hasNone3656(list []string, wants ...string) bool {
	for _, w := range wants {
		if repairStringInList(list, w) {
			return false
		}
	}
	return true
}

func emit3656(name string, ok bool) {
	v := 0
	if ok {
		v = 1
	}
	fmt.Printf("%s=%d\n", name, v)
}

func TestRepair3656_RoleMatrixAndAccess(t *testing.T) {
	f := setupVis3656(t)

	// 角色矩阵 repair_access
	checkAccess := func(actor testutil.TestActor, wantContext string, wantTabs, wantWork, wantService []string, wantDefaultTab, wantDefaultWork, wantDefaultService string, wantClaim bool) bool {
		status, resp := call3656(t, f, http.MethodGet, "/site-members/me", actor)
		if status != http.StatusOK || code3656(resp) != 20000 {
			return false
		}
		access := repairAccess3656(resp)
		if access == nil {
			return false
		}
		ok := access["context"] == wantContext &&
			equalStringSlice3656(strSliceFromJSON(access["tabs"]), wantTabs) &&
			equalStringSlice3656(strSliceFromJSON(access["work_scopes"]), wantWork) &&
			equalStringSlice3656(strSliceFromJSON(access["service_scopes"]), wantService) &&
			access["default_tab"] == wantDefaultTab &&
			access["default_work_scope"] == wantDefaultWork &&
			access["default_service_scope"] == wantDefaultService &&
			access["can_claim"] == wantClaim
		return ok
	}

	merchantStaffOK := checkAccess(actor3656MerchantStaff(f), "merchant",
		[]string{"service", "warranty"}, []string{"all", "unassigned"}, []string{"all"}, "service", "all", "all", false)
	merchantAdminOK := checkAccess(actor3656MerchantAdmin(f), "merchant",
		[]string{"service", "warranty"}, []string{"all", "unassigned"}, []string{"all"}, "service", "all", "all", false)
	pureTechOK := checkAccess(actor3656PureTech(f), "merchant",
		[]string{"service", "warranty"}, []string{"mine", "unassigned"}, []string{"mine"}, "service", "mine", "mine", true)
	combinedOK := checkAccess(actor3656Combined(f), "merchant",
		[]string{"service", "warranty"}, []string{"all", "mine", "unassigned"}, []string{"all", "mine"}, "service", "all", "all", true)
	siteAdminOK := checkAccess(actor3656SiteAdmin(f), "site",
		[]string{"warranty"}, []string{"all", "mine"}, []string{}, "warranty", "all", "", false)
	siteMemberOK := checkAccess(actor3656SiteMember(f), "site",
		[]string{"warranty"}, []string{"all", "mine"}, []string{}, "warranty", "all", "", false)
	stale163OK := checkAccess(actor3656Stale163(f), "site",
		[]string{"warranty"}, []string{"all", "mine"}, []string{}, "warranty", "all", "", false)
	emit3656("B3656_MERCHANT_STAFF_TABS", merchantStaffOK && merchantAdminOK)
	emit3656("B3656_PURE_TECH_TABS", pureTechOK)
	emit3656("B3656_COMBINED_TABS", combinedOK)
	emit3656("B3656_SITE_TABS", siteAdminOK && siteMemberOK && stale163OK)
	assert.True(t, merchantStaffOK && merchantAdminOK && pureTechOK && combinedOK && siteAdminOK && siteMemberOK && stale163OK)

	// 跨 org / 本地 site_members 角色不得放大；163 网点上下文丢弃 tech
	_, crossResp := call3656(t, f, http.MethodGet, "/site-members/me", actor3656CrossUser(f))
	crossAccess := repairAccess3656(crossResp)
	crossRoles := strSliceFromJSON(crossAccess["roles"])
	_, staleResp := call3656(t, f, http.MethodGet, "/site-members/me", actor3656Stale163(f))
	staleAccess := repairAccess3656(staleResp)
	staleRoles := strSliceFromJSON(staleAccess["roles"])
	crossOrgNoAmplify := !repairStringInList(crossRoles, "site_admin") &&
		!repairStringInList(crossRoles, "repair_technician") &&
		equalStringSlice3656(crossRoles, []string{"merchant_staff"}) &&
		!repairStringInList(staleRoles, "repair_technician") &&
		len(strSliceFromJSON(staleAccess["service_scopes"])) == 0 &&
		staleAccess["can_claim"] == false
	emit3656("B3656_CROSS_ORG_NO_AMPLIFY", crossOrgNoAmplify)
	assert.True(t, crossOrgNoAmplify, "cross roles=%v stale roles=%v", crossRoles, staleRoles)

	// 平台/系统管理员拒绝
	_, platResp := call3656(t, f, http.MethodGet, "/site-members/me", actor3656Platform(f))
	platAccess := repairAccess3656(platResp)
	platMeOK := platAccess != nil && len(strSliceFromJSON(platAccess["tabs"])) == 0 &&
		platAccess["default_tab"] == "" && platAccess["can_claim"] == false
	platListCode, _ := call3656(t, f, http.MethodGet, "/merchant/repair-requests", actor3656Platform(f))
	platSvcCode, _ := call3656(t, f, http.MethodGet, "/admin/repair-services", actor3656Platform(f))
	platClaimCode, _ := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Unclaimed+"/claim", actor3656Platform(f))
	platDenied := platMeOK && platListCode == http.StatusForbidden && platSvcCode == http.StatusForbidden && platClaimCode == http.StatusForbidden
	emit3656("B3656_PLATFORM_DENIED", platDenied)
	assert.True(t, platDenied)

	// /site-members/me repair_access 字段完整
	meOK := merchantStaffOK && pureTechOK && combinedOK && siteMemberOK && stale163OK
	emit3656("B3656_ME_REPAIR_ACCESS", meOK)
}

func TestRepair3656_WorkScopesAndServices(t *testing.T) {
	f := setupVis3656(t)

	// merchant staff all：本商户范围全部（含无站点、closed、历史 NULL），排除他商户/误归属站点
	_, msResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=all&page=1&page_size=50", actor3656MerchantStaff(f))
	msIDs := listIDs3656(msResp)
	merchantAllOK := hasAll3656(msIDs, f.wA1Unclaimed, f.wA1OwnWorker, f.wA1OtherAssigned, f.wA1Closed,
		f.wA1CreatedBySite, f.wCombinedOwn, f.wHistoricalNull, f.wA2Unclaimed, f.wNoSiteUnclaimed, f.wCustomerOwn) &&
		hasNone3656(msIDs, f.wB1Unclaimed, f.wDirtySiteB, f.sAOwnSub)
	emit3656("B3656_MERCHANT_ALL_SCOPE", merchantAllOK)

	// tech mine：worker_id 本人（不含 created_by，不含他人指派）
	_, techMineResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=mine&page=1&page_size=50", actor3656PureTech(f))
	techMineIDs := listIDs3656(techMineResp)
	techMineOK := repairStringInList(techMineIDs, f.wA1OwnWorker) &&
		hasNone3656(techMineIDs, f.wA1Unclaimed, f.wA1OtherAssigned, f.wA1CreatedBySite, f.wHistoricalNull, f.wA2Unclaimed, f.wB1Unclaimed, f.wDirtySiteB)
	emit3656("B3656_TECH_MINE_WORKER", techMineOK)

	// tech unassigned：非终态 worker 空；排除 closed / 他商户 / 误归属站点
	_, techUnResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=unassigned&page=1&page_size=50", actor3656PureTech(f))
	techUnIDs := listIDs3656(techUnResp)
	techUnOK := hasAll3656(techUnIDs, f.wA1Unclaimed, f.wA2Unclaimed, f.wNoSiteUnclaimed) &&
		hasNone3656(techUnIDs, f.wA1Closed, f.wA1OwnWorker, f.wA1OtherAssigned, f.wB1Unclaimed, f.wDirtySiteB)
	emit3656("B3656_TECH_UNASSIGNED_NONTERMINAL", techUnOK)

	// combined mine = tech 规则（worker 本人，不是 staff all）
	_, combMineResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=mine&page=1&page_size=50", actor3656Combined(f))
	combMineIDs := listIDs3656(combMineResp)
	combMineOK := repairStringInList(combMineIDs, f.wCombinedOwn) &&
		hasNone3656(combMineIDs, f.wA1Unclaimed, f.wA1OtherAssigned, f.wA1OwnWorker, f.wA2Unclaimed)
	emit3656("B3656_COMBINED_MINE_TECH", combMineOK)

	// site all：严格本网点 A1 + 本商户 tenant；不含 A2 / B / 无站点 / 误归属
	_, siteAllResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=all&page=1&page_size=50", actor3656SiteMember(f))
	siteAllIDs := listIDs3656(siteAllResp)
	siteAllOK := hasAll3656(siteAllIDs, f.wA1Unclaimed, f.wA1OwnWorker, f.wA1OtherAssigned, f.wA1Closed, f.wHistoricalNull, f.wA1CreatedBySite) &&
		hasNone3656(siteAllIDs, f.wA2Unclaimed, f.wNoSiteUnclaimed, f.wB1Unclaimed, f.wDirtySiteB)
	emit3656("B3656_SITE_ALL_SCOPE", siteAllOK)

	// site mine：本站点 created_by 本人；不含 NULL/他人创建
	_, siteMineResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=mine&page=1&page_size=50", actor3656SiteMember(f))
	siteMineIDs := listIDs3656(siteMineResp)
	siteMineOK := repairStringInList(siteMineIDs, f.wA1CreatedBySite) &&
		hasNone3656(siteMineIDs, f.wHistoricalNull, f.wA1Unclaimed, f.wA1OwnWorker, f.wA2Unclaimed, f.wB1Unclaimed)
	emit3656("B3656_SITE_MINE_CREATED_BY", siteMineOK)

	// 服务单：merchant all / tech mine / combined / site denied
	_, svcAllResp := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=50", actor3656MerchantStaff(f))
	svcAllIDs := listIDs3656(svcAllResp)
	svcAllOK := hasAll3656(svcAllIDs, f.sAOwnSub, f.sAOwnLocal, f.sAOtherTechA, f.sAAssignedB, f.sCustomerOwn) &&
		hasNone3656(svcAllIDs, f.sBAssignedA)
	emit3656("B3656_SERVICE_ALL_SCOPE", svcAllOK)

	_, svcMineResp := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=mine&page=1&page_size=50", actor3656PureTech(f))
	svcMineIDs := listIDs3656(svcMineResp)
	svcMineOK := hasAll3656(svcMineIDs, f.sAOwnSub, f.sAOwnLocal) &&
		hasNone3656(svcMineIDs, f.sAOtherTechA, f.sAAssignedB, f.sBAssignedA)
	emit3656("B3656_SERVICE_TECH_MINE", svcMineOK)

	_, combSvcAll := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=50", actor3656Combined(f))
	_, combSvcMine := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=mine&page=1&page_size=50", actor3656Combined(f))
	combSvcAllIDs := listIDs3656(combSvcAll)
	combSvcMineIDs := listIDs3656(combSvcMine)
	svcCombinedOK := hasAll3656(combSvcAllIDs, f.sAOwnSub, f.sAOtherTechA, f.sCombinedOwn) &&
		hasNone3656(combSvcAllIDs, f.sBAssignedA) &&
		hasAll3656(combSvcMineIDs, f.sCombinedOwn) &&
		hasNone3656(combSvcMineIDs, f.sAOwnSub, f.sAOwnLocal, f.sAOtherTechA, f.sBAssignedA)
	emit3656("B3656_SERVICE_COMBINED", svcCombinedOK)

	siteSvcAdminCode, siteSvcAdminResp := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=50", actor3656SiteMember(f))
	siteSvcTasksCode, siteSvcTasksResp := call3656(t, f, http.MethodGet, "/repair-services?scope=mine", actor3656SiteMember(f))
	siteSvcDetailCode, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOwnSub, actor3656SiteMember(f))
	siteSvcDenied := siteSvcAdminCode == http.StatusForbidden && code3656(siteSvcAdminResp) == 40305 &&
		siteSvcTasksCode == http.StatusForbidden && code3656(siteSvcTasksResp) == 40300 &&
		siteSvcDetailCode == http.StatusForbidden
	emit3656("B3656_SITE_SERVICE_DENIED", siteSvcDenied)

	assert.True(t, merchantAllOK && techMineOK && techUnOK && combMineOK && siteAllOK && siteMineOK &&
		svcAllOK && svcMineOK && svcCombinedOK && siteSvcDenied)
}

func TestRepair3656_ScopesPagingOrderingTime(t *testing.T) {
	f := setupVis3656(t)

	// 越权 scope → 403；非法 scope → 400；page_size 非 25/50 → 400
	forbid1, forbidResp1 := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=25", actor3656PureTech(f))
	forbid2, forbidResp2 := call3656(t, f, http.MethodGet, "/repair-services?scope=all", actor3656MerchantStaff(f)) // wait staff can all; use mine? staff no mine -> 403
	_ = forbid2
	_ = forbidResp2
	// merchant staff 请求 service? /repair-services?scope=all allowed; use scope=mine → 403
	forbid2, forbidResp2 = call3656(t, f, http.MethodGet, "/repair-services?scope=mine", actor3656MerchantStaff(f))
	forbid3, forbidResp3 := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=unassigned&page=1&page_size=25", actor3656SiteMember(f))
	forbidOK := forbid1 == http.StatusForbidden && code3656(forbidResp1) == 40305 &&
		forbid2 == http.StatusForbidden && code3656(forbidResp2) == 40305 &&
		forbid3 == http.StatusForbidden && code3656(forbidResp3) == 40300
	emit3656("B3656_SCOPE_FORBIDDEN_403", forbidOK)

	inv1, invResp1 := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=bogus&page=1&page_size=25", actor3656MerchantStaff(f))
	inv2, invResp2 := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=unassigned&page=1&page_size=25", actor3656MerchantStaff(f))
	inv3, invResp3 := call3656(t, f, http.MethodGet, "/repair-services?scope=site", actor3656PureTech(f))
	inv4, invResp4 := call3656(t, f, http.MethodGet, "/repair-requests?scope=bad", actor3656PureTech(f))
	invalidOK := inv1 == http.StatusBadRequest && code3656(invResp1) == 40002 &&
		inv3 == http.StatusBadRequest && code3656(invResp3) == 40002 &&
		inv4 == http.StatusBadRequest && code3656(invResp4) == 40002
	_ = inv2
	_ = invResp2
	emit3656("B3656_INVALID_SCOPE_400", invalidOK)

	// page_size 白名单
	ps1, psResp1 := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=all&page=1&page_size=20", actor3656MerchantStaff(f))
	ps2, psResp2 := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=20", actor3656MerchantStaff(f))
	ps3, psResp3 := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=all&page=1&page_size=50", actor3656MerchantStaff(f))
	psOK := ps1 == http.StatusBadRequest && code3656(psResp1) == 40002 &&
		ps2 == http.StatusBadRequest && code3656(psResp2) == 40002 &&
		ps3 == http.StatusOK && code3656(psResp3) == 20000
	emit3656("B3656_PAGE_SIZE_WHITELIST", psOK)

	// created_at DESC（含无站点行也参与排序）
	_, ordResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=all&page=1&page_size=50", actor3656MerchantStaff(f))
	orderOK := true
	var prev time.Time
	data, _ := ordResp["data"].(map[string]interface{})
	rawList, _ := data["list"].([]interface{})
	if len(rawList) < 2 {
		orderOK = false
	}
	for _, it := range rawList {
		m, _ := it.(map[string]interface{})
		s, _ := m["created_at"].(string)
		ts, err := time.Parse(time.RFC3339Nano, s)
		if err != nil {
			// encoding/json time uses RFC3339Nano with offset; parse fallback
			ts, err = time.Parse("2006-01-02T15:04:05.999999999Z07:00", s)
		}
		if err != nil {
			orderOK = false
			break
		}
		if !prev.IsZero() && ts.After(prev) {
			orderOK = false
			break
		}
		prev = ts
	}
	// service list order too
	_, svcOrdResp := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=50", actor3656MerchantStaff(f))
	sdata, _ := svcOrdResp["data"].(map[string]interface{})
	sraw, _ := sdata["list"].([]interface{})
	if len(sraw) < 2 {
		orderOK = false
	}
	prev = time.Time{}
	for _, it := range sraw {
		m, _ := it.(map[string]interface{})
		s, _ := m["created_at"].(string)
		ts, err := time.Parse(time.RFC3339Nano, s)
		if err != nil {
			orderOK = false
			break
		}
		if !prev.IsZero() && ts.After(prev) {
			orderOK = false
			break
		}
		prev = ts
	}
	emit3656("B3656_ORDER_CREATED_DESC", orderOK)

	// 时间范围（created_at ∈ [start,end)）
	start := time.Now().Add(-36 * time.Hour).UTC().Format(time.RFC3339)
	end := time.Now().Add(-6 * time.Hour).UTC().Format(time.RFC3339)
	_, tResp := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=all&page=1&page_size=50&start="+start+"&end="+end, actor3656MerchantStaff(f))
	tIDs := listIDs3656(tResp)
	timeOK := hasAll3656(tIDs, f.wTimeMid, f.wTimeNew) &&
		hasNone3656(tIDs, f.wTimeOld)
	_, tsResp := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=all&page=1&page_size=50&start="+start+"&end="+end, actor3656MerchantStaff(f))
	tsIDs := listIDs3656(tsResp)
	timeOK = timeOK && repairStringInList(tsIDs, f.sTimeNew) &&
		!repairStringInList(tsIDs, f.sTimeOld)
	emit3656("B3656_TIME_RANGE", timeOK)

	assert.True(t, forbidOK && invalidOK && psOK && orderOK && timeOK,
		"forbid=%v invalid=%v ps=%v order=%v time=%v", forbidOK, invalidOK, psOK, orderOK, timeOK)
}

func TestRepair3656_ClaimRulesAndConcurrency(t *testing.T) {
	f := setupVis3656(t)
	techA := actor3656PureTech(f)
	techOther := actor3656OtherTech(f)

	// 认领未分配工单
	code1, resp1 := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Unclaimed+"/claim", techA)
	data1, _ := resp1["data"].(map[string]interface{})
	claimOK := code1 == http.StatusOK && code3656(resp1) == 20000 && data1["worker_id"] == f.pureTechSub
	// 幂等（本人再次认领）
	code2, resp2 := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Unclaimed+"/claim", techA)
	claimOK = claimOK && code2 == http.StatusOK && code3656(resp2) == 20000
	// 他人认领 → 409
	code3, resp3 := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Unclaimed+"/claim", techOther)
	claimOK = claimOK && code3 == http.StatusConflict && code3656(resp3) == 40900 && resp3["message"] == "工单已被其他维修师认领"
	// 已结束 → 409
	code4, resp4 := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Closed+"/claim", techA)
	claimOK = claimOK && code4 == http.StatusConflict && code3656(resp4) == 40900
	// 非维修师/网点 → 403
	code5, _ := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Unclaimed+"/claim", actor3656MerchantStaff(f))
	code6, _ := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wA1Unclaimed+"/claim", actor3656SiteMember(f))
	claimOK = claimOK && code5 == http.StatusForbidden && code6 == http.StatusForbidden
	// 跨商户/误归属 → 404
	code7, _ := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wB1Unclaimed+"/claim", techA)
	code8, _ := call3656(t, f, http.MethodPost, "/repair-requests/"+f.wDirtySiteB+"/claim", techA)
	claimOK = claimOK && code7 == http.StatusNotFound && code8 == http.StatusNotFound
	// 状态不改变
	var afterClaim models.RepairRequest
	require.NoError(t, f.db.Where("id = ?", f.wA1Unclaimed).First(&afterClaim).Error)
	claimOK = claimOK && afterClaim.Status == models.RepairReqStatusPendingAssessment &&
		afterClaim.WorkerID != nil && *afterClaim.WorkerID == f.pureTechSub
	emit3656("B3656_CLAIM_RULES", claimOK)

	// 并发认领：双 goroutine 只允许一个 200、一个 409
	var raceRow models.RepairRequest
	raceRowID := seedWork3656(t, f.db, f.orgA, f.siteA1, f.otherCustomerSub, models.RepairReqStatusPendingAssessment, nil, &f.otherCustomerSub, time.Now(), "claim-race")
	startCh := make(chan struct{})
	var wg sync.WaitGroup
	codes := make([]int, 2)
	errs := make([]int, 2)
	actors := []testutil.TestActor{techA, techOther}
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func(idx int, actor testutil.TestActor) {
			defer wg.Done()
			<-startCh
			req := httptest.NewRequest(http.MethodPost, "/repair-requests/"+raceRowID+"/claim", nil)
			req = req.WithContext(actor.InjectContext(req.Context()))
			w := httptest.NewRecorder()
			f.r.ServeHTTP(w, req)
			var resp map[string]interface{}
			_ = json.Unmarshal(w.Body.Bytes(), &resp)
			codes[idx] = w.Code
			errs[idx] = code3656(resp)
		}(i, actors[i])
	}
	close(startCh)
	wg.Wait()
	require.NoError(t, f.db.Where("id = ?", raceRowID).First(&raceRow).Error)
	one200one409 := ((codes[0] == http.StatusOK && codes[1] == http.StatusConflict) ||
		(codes[1] == http.StatusOK && codes[0] == http.StatusConflict)) &&
		((errs[0] == 20000 && errs[1] == 40900) || (errs[1] == 20000 && errs[0] == 40900))
	emit3656("B3656_CLAIM_CONCURRENCY", one200one409)

	assert.True(t, claimOK, "claim rules failed")
	assert.True(t, one200one409, "concurrent claim codes=%v errs=%v", codes, errs)
}

func TestRepair3656_DetailParityAndGuards(t *testing.T) {
	f := setupVis3656(t)

	// 工单详情 parity
	codeStaffDirty, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wDirtySiteB, actor3656MerchantStaff(f))
	codeStaffA1, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1Unclaimed, actor3656MerchantStaff(f))
	codeTechOwn, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1OwnWorker, actor3656PureTech(f))
	codeTechUnassigned, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1Unclaimed, actor3656PureTech(f))
	codeTechOther, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1OtherAssigned, actor3656PureTech(f))
	codeSiteOwn, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1CreatedBySite, actor3656SiteMember(f))
	codeSiteA2, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA2Unclaimed, actor3656SiteMember(f))
	codeSiteTechDebug, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1Unclaimed, actor3656Stale163(f))
	workDetailOK := codeStaffDirty == http.StatusNotFound &&
		codeStaffA1 == http.StatusOK &&
		codeTechOwn == http.StatusOK && codeTechUnassigned == http.StatusOK && codeTechOther == http.StatusNotFound &&
		codeSiteOwn == http.StatusOK && codeSiteA2 == http.StatusNotFound &&
		codeSiteTechDebug == http.StatusOK
	emit3656("B3656_WORK_DETAIL_PARITY", workDetailOK)

	// 服务单详情 parity
	codeTechSvcOwnSub, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOwnSub, actor3656PureTech(f))
	codeTechSvcOwnLocal, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOwnLocal, actor3656PureTech(f))
	codeTechSvcOther, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOtherTechA, actor3656PureTech(f))
	codeTechSvcB, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sBAssignedA, actor3656PureTech(f))
	codeStaffSvc, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOtherTechA, actor3656MerchantStaff(f))
	svcDetailOK := codeTechSvcOwnSub == http.StatusOK && codeTechSvcOwnLocal == http.StatusOK &&
		codeTechSvcOther == http.StatusForbidden && codeTechSvcB == http.StatusForbidden &&
		codeStaffSvc == http.StatusOK
	emit3656("B3656_SERVICE_DETAIL_PARITY", svcDetailOK)

	// 顾客路径
	_, custList := call3656(t, f, http.MethodGet, "/repair-requests", actor3656Customer(f))
	custIDs := listIDs3656(custList)
	codeCustOwnWork, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wCustomerOwn, actor3656Customer(f))
	codeCustOtherWork, _ := call3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1Unclaimed, actor3656Customer(f))
	codeCustOwnSvc, _ := call3656(t, f, http.MethodGet, "/user/repair-services/"+f.sCustomerOwn, actor3656Customer(f))
	codeCustMerch, _ := call3656(t, f, http.MethodGet, "/merchant/repair-requests", actor3656Customer(f))
	codeCustAdmin, _ := call3656(t, f, http.MethodGet, "/admin/repair-services", actor3656Customer(f))
	customerOK := repairStringInList(custIDs, f.wCustomerOwn) && len(custIDs) == 1 &&
		codeCustOwnWork == http.StatusOK && codeCustOtherWork == http.StatusNotFound &&
		codeCustOwnSvc == http.StatusOK &&
		codeCustMerch == http.StatusForbidden && codeCustAdmin == http.StatusForbidden
	emit3656("B3656_CUSTOMER_PATH", customerOK)

	// 跨商户隔离
	codeTechBWork, _ := call3656(t, f, http.MethodGet, "/repair-requests?scope=all", actor3656TechB(f))
	_ = codeTechBWork
	_, techBList := call3656(t, f, http.MethodGet, "/merchant/repair-requests?scope=unassigned&page=1&page_size=50", actor3656TechB(f))
	techBIDs := listIDs3656(techBList)
	_, techBSvc := call3656(t, f, http.MethodGet, "/admin/repair-services?scope=mine&page=1&page_size=50", actor3656TechB(f))
	techBSvcIDs := listIDs3656(techBSvc)
	crossMerchantOK := !repairStringInList(techBIDs, f.wA1Unclaimed) &&
		!repairStringInList(techBIDs, f.wDirtySiteB) &&
		!repairStringInList(techBSvcIDs, f.sAOwnSub) &&
		repairStringInList(techBIDs, f.wB1Unclaimed)
	emit3656("B3656_CROSS_MERCHANT", crossMerchantOK)

	// ensureSiteMember 剥离 repair_technician 并保留 site_admin
	require.NoError(t, f.db.Transaction(func(tx *gorm.DB) error {
		changed := ensureSiteMember(tx, f.ensureUserLocal, f.siteOrgA1, "STAFF", f.tenantA)
		if !changed {
			t.Errorf("ensureSiteMember expected role correction")
		}
		return nil
	}))
	var ensureRow models.SiteMember
	require.NoError(t, f.db.Where("user_id = ? AND site_id = ?", f.ensureUserLocal, f.siteA1).First(&ensureRow).Error)
	ensureRoles := ensureRow.EffectiveRoles()
	ensureOK := hasNone3656(ensureRoles, "repair_technician") &&
		repairStringInList(ensureRoles, "site_admin") &&
		repairStringInList(ensureRoles, "site_member")
	emit3656("B3656_ENSURE_SITE_MEMBER_DROPS_TECH", ensureOK)

	// 网点 org 授予 technician → 400 且零 IAM（在 IAM 调用之前拒绝）
	siteActor := testutil.TestActor{TenantID: f.siteOrgA1, OrgID: f.siteOrgA1, UserID: uuid.NewString(), Role: "ADMIN"}
	body := fmt.Sprintf(`{"user_id":%q,"photo":"p.jpg"}`, f.profileUserLocal)
	req := httptest.NewRequest(http.MethodPost, "/technician-profiles", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req = req.WithContext(siteActor.InjectContext(req.Context()))
	w := httptest.NewRecorder()
	f.r.ServeHTTP(w, req)
	var tpResp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &tpResp)
	guardCreateOK := w.Code == http.StatusBadRequest && code3656(tpResp) == 40002 &&
		tpResp["message"] == services.SiteScopeTechnicianMessage

	siteProfile := models.TechnicianProfile{
		ID: uuid.NewString(), UserID: f.profileUserLocal, TenantID: f.siteOrgA1, Status: "inactive",
	}
	require.NoError(t, f.db.Create(&siteProfile).Error)
	statusBody := `{"status":"active"}`
	req2 := httptest.NewRequest(http.MethodPut, "/technician-profiles/"+siteProfile.ID+"/status", strings.NewReader(statusBody))
	req2.Header.Set("Content-Type", "application/json")
	req2 = req2.WithContext(siteActor.InjectContext(req2.Context()))
	w2 := httptest.NewRecorder()
	f.r.ServeHTTP(w2, req2)
	var stResp map[string]interface{}
	_ = json.Unmarshal(w2.Body.Bytes(), &stResp)
	guardStatusOK := w2.Code == http.StatusBadRequest && code3656(stResp) == 40002 &&
		stResp["message"] == services.SiteScopeTechnicianMessage
	emit3656("B3656_SITE_ORG_TECH_GUARD", guardCreateOK && guardStatusOK)

	// 新建服务单写 created_by = IAM sub（新创建路径）
	customerCreate := testutil.TestActor{TenantID: "", OrgID: "", UserID: f.customerSub, Role: "USER"}
	createBody := fmt.Sprintf(`{"description":"3656-created-by","technician_id":%q,"return_address":"张三 13800000000 北京市东城区 某路1号"}`, f.pureTechLocal)
	req3 := httptest.NewRequest(http.MethodPost, "/user/repair-services", strings.NewReader(createBody))
	req3.Header.Set("Content-Type", "application/json")
	req3 = req3.WithContext(customerCreate.InjectContext(req3.Context()))
	w3 := httptest.NewRecorder()
	f.r.ServeHTTP(w3, req3)
	var crResp map[string]interface{}
	_ = json.Unmarshal(w3.Body.Bytes(), &crResp)
	crData, _ := crResp["data"].(map[string]interface{})
	createdID, _ := crData["id"].(string)
	var createdRow models.RepairRequest
	if createdID != "" {
		require.NoError(t, f.db.Where("id = ?", createdID).First(&createdRow).Error)
	}
	createdByOK := createdID != "" && createdRow.CreatedBy != nil && *createdRow.CreatedBy == f.customerSub
	emit3656("B3656_CREATED_BY_ARTIFACT", createdByOK)

	assert.True(t, workDetailOK, "work detail parity failed")
	assert.True(t, svcDetailOK, "service detail parity failed")
	assert.True(t, customerOK, "customer path failed")
	assert.True(t, crossMerchantOK, "cross merchant failed")
	assert.True(t, ensureOK, "ensureSiteMember roles=%v", ensureRoles)
	assert.True(t, guardCreateOK && guardStatusOK, "site org tech guard failed create=%v status=%v", guardCreateOK, guardStatusOK)
	assert.True(t, createdByOK, "created_by not set")
}
