package handlers

// #3656 Rev2 R1：维修域统一可见性谓词 + 角色口径同步的定向后端测试。
// 输出契约 token（B3656_*，由 scripts/verify-3656.sh r1 提取）。

import (
	"encoding/json"
	"fmt"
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
	"gorm.io/gorm"
)

type visFixture3656 struct {
	db                             *gorm.DB
	router                         *gin.Engine
	tenantA, orgA                  string
	tenantB, orgB                  string
	siteA1, siteA2, siteB1         string
	siteOrgA1, siteOrgA2           string
	siteOrgB1                      string
	ownerSub                       string
	staffSub                       string
	stale163Sub                    string
	merchantStaffSub               string
	techASub, techALocal           string
	otherTechASub, otherTechALocal string
	techBSub, techBLocal           string
	customerSub                    string
	otherCustomerSub               string
	wA1Unclaimed, wA1Own           string
	wA1Other, wA2Unclaimed         string
	wBUnclaimed, wBMisassigned     string
	wCustomerOwn                   string
	sAOwn, sAOther                 string
	sBAssignedA, sBAssignedB       string
	ensureUserLocal, ensureSub     string
}

func makeUser3656(t *testing.T, db *gorm.DB, tenant, org, name string) (localID, sub string) {
	t.Helper()
	localID = uuid.NewString()
	sub = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: sub, TenantID: tenant, OrgID: org,
		Username: "u-" + name + "-" + uuid.NewString()[:6], Name: name, Status: "active",
	}).Error)
	return localID, sub
}

func seedWorkOrder3656(t *testing.T, db *gorm.DB, tenant, site, user string, status string, worker *string, desc string) string {
	t.Helper()
	rr := models.RepairRequest{
		ID:               uuid.NewString(),
		TenantID:         tenant,
		SiteID:           site,
		UserID:           user,
		UserInstrumentID: uuid.NewString(),
		Status:           status,
		Type:             "warranty",
		Description:      desc,
		MerchantType:     "full",
		WorkerID:         worker,
		Photos:           "[]",
		ReceivePhotos:    "[]",
	}
	require.NoError(t, db.Create(&rr).Error)
	return rr.ID
}

func seedService3656(t *testing.T, db *gorm.DB, tenant, techLocal, user, status, code string) string {
	t.Helper()
	tech := techLocal
	rc := code
	rr := models.RepairRequest{
		ID:            uuid.NewString(),
		TenantID:      tenant,
		UserID:        user,
		Status:        status,
		Type:          repairServiceTypeVal,
		Description:   "svc-" + code,
		TechnicianID:  &tech,
		RepairCode:    &rc,
		Photos:        "[]",
		ReceivePhotos: "[]",
	}
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&rr).Error)
	return rr.ID
}

func setupVisFixture3656(t *testing.T) *visFixture3656 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test db unavailable")
	}
	f := &visFixture3656{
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

	_, f.ownerSub = makeUser3656(t, db, f.tenantA, f.orgA, "owner")
	_, f.staffSub = makeUser3656(t, db, f.tenantA, f.siteOrgA1, "staff")
	_, f.stale163Sub = makeUser3656(t, db, f.tenantA, f.orgA, "stale163")
	_, f.merchantStaffSub = makeUser3656(t, db, f.tenantA, f.orgA, "merchant-staff")
	f.techALocal, f.techASub = makeUser3656(t, db, f.tenantA, f.orgA, "tech-a")
	f.otherTechALocal, f.otherTechASub = makeUser3656(t, db, f.tenantA, f.orgA, "tech-a-other")
	f.techBLocal, f.techBSub = makeUser3656(t, db, f.tenantB, f.orgB, "tech-b")
	_, f.customerSub = makeUser3656(t, db, f.tenantA, f.orgA, "customer-a")
	_, f.otherCustomerSub = makeUser3656(t, db, f.tenantA, f.orgA, "customer-other")
	f.ensureUserLocal, f.ensureSub = makeUser3656(t, db, f.tenantA, f.orgA, "ensure-user")

	siteMember := func(localID, sub, siteID, role string, roles []string) {
		t.Helper()
		var local models.User
		require.NoError(t, db.Where("iam_sub = ?", sub).First(&local).Error)
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: f.tenantA, SiteID: siteID, UserID: local.ID,
			Role: role, Roles: roles, Status: "active",
		}).Error)
	}
	siteMember("", f.staffSub, f.siteA1, "site_member", []string{"site_member"})
	// 163 形态：本地 roles 仅 site_member（陈旧/降级），JWT fn_roles 含 site_admin + repair_technician。
	siteMember("", f.stale163Sub, f.siteA1, "site_member", []string{"site_member"})
	// ensureSiteMember 不降级夹具：多角色行（主角色 site_member，附 repair_technician + site_admin）。
	siteMember("", f.ensureSub, f.siteA1, "site_member", []string{"site_member", "repair_technician", "site_admin"})

	// 工单（type=warranty）
	f.wA1Unclaimed = seedWorkOrder3656(t, db, f.orgA, f.siteA1, f.otherCustomerSub, models.RepairReqStatusPendingAssessment, nil, "A1-unclaimed")
	f.wA1Own = seedWorkOrder3656(t, db, f.orgA, f.siteA1, f.otherCustomerSub, models.RepairReqStatusRepairing, &f.techASub, "A1-own-techA")
	f.wA1Other = seedWorkOrder3656(t, db, f.orgA, f.siteA1, f.otherCustomerSub, models.RepairReqStatusRepairing, &f.otherTechASub, "A1-other-tech")
	f.wA2Unclaimed = seedWorkOrder3656(t, db, f.orgA, f.siteA2, f.otherCustomerSub, models.RepairReqStatusPendingShip, nil, "A2-unclaimed")
	f.wCustomerOwn = seedWorkOrder3656(t, db, f.orgA, f.siteA1, f.customerSub, models.RepairReqStatusPendingAssessment, nil, "customer-own")
	f.wBUnclaimed = seedWorkOrder3656(t, db, f.orgB, f.siteB1, f.otherCustomerSub, models.RepairReqStatusPendingAssessment, nil, "B-unclaimed")
	f.wBMisassigned = seedWorkOrder3656(t, db, f.orgB, f.siteB1, f.otherCustomerSub, models.RepairReqStatusRepairing, &f.techASub, "B-misassigned-techA")

	// 服务单（type=service）：归属锚 = 商户 org
	f.sAOwn = seedService3656(t, db, f.orgA, f.techALocal, f.customerSub, models.RepairReqStatusPendingQuote, "S3656A")
	f.sAOther = seedService3656(t, db, f.orgA, f.otherTechALocal, f.customerSub, models.RepairReqStatusPendingQuote, "S3656B")
	f.sBAssignedA = seedService3656(t, db, f.orgB, f.techALocal, f.customerSub, models.RepairReqStatusPendingQuote, "S3656C")
	f.sBAssignedB = seedService3656(t, db, f.orgB, f.techBLocal, f.customerSub, models.RepairReqStatusPendingQuote, "S3656D")

	rrHandler := NewRepairRequestHandler()
	svcHandler := NewRepairServiceHandler()
	r := gin.New()
	r.GET("/repair-requests", rrHandler.List)
	r.GET("/repair-requests/:id", rrHandler.Get)
	r.GET("/merchant/repair-requests", ListMerchantRepairRequests)
	r.GET("/repair-services", svcHandler.ListTasks)
	r.GET("/admin/repair-services", ListMerchantRepairServices)
	r.GET("/user/repair-services/:id", svcHandler.Get)
	f.router = r
	return f
}

func actorOwnerA(f *visFixture3656) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.ownerSub, Role: "OWNER", FunctionalRoles: []string{"merchant_admin"}}
}

func actorStaffA(f *visFixture3656) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.siteOrgA1, UserID: f.staffSub, Role: "STAFF", FunctionalRoles: []string{"site_member"}}
}

func actorStale163(f *visFixture3656) testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.tenantA, OrgID: f.siteOrgA1, UserID: f.stale163Sub, Role: "STAFF",
		FunctionalRoles: []string{"site_member", "repair_technician", "site_admin"},
	}
}

func actorMerchantStaffA(f *visFixture3656) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.merchantStaffSub, Role: "STAFF", FunctionalRoles: []string{"merchant_staff"}}
}

func actorPureTechA(f *visFixture3656) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.techASub, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
}

func actorCustomerA(f *visFixture3656) testutil.TestActor {
	return testutil.TestActor{TenantID: f.tenantA, OrgID: f.orgA, UserID: f.customerSub, Role: "USER"}
}

func callVis3656(t *testing.T, f *visFixture3656, method, path string, actor testutil.TestActor) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	req = req.WithContext(actor.InjectContext(req.Context()))
	w := httptest.NewRecorder()
	f.router.ServeHTTP(w, req)
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func listIDsVis3656(resp map[string]interface{}) []string {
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

func codeValVis3656(resp map[string]interface{}) int {
	if v, ok := resp["code"].(float64); ok {
		return int(v)
	}
	return 0
}

func flag3656(b bool) int {
	if b {
		return 1
	}
	return 0
}

func TestRepairVisibility3656_Matrix(t *testing.T) {
	f := setupVisFixture3656(t)

	// 1) OWNER A 工单列表：本商户全部（A1/A2），不含 B
	_, ownerResp := callVis3656(t, f, http.MethodGet, "/repair-requests", actorOwnerA(f))
	ownerIDs := listIDsVis3656(ownerResp)
	ownerWorkAll := repairStringInList(ownerIDs, f.wA1Unclaimed) && repairStringInList(ownerIDs, f.wA1Own) &&
		repairStringInList(ownerIDs, f.wA1Other) && repairStringInList(ownerIDs, f.wA2Unclaimed) &&
		!repairStringInList(ownerIDs, f.wBUnclaimed) && !repairStringInList(ownerIDs, f.wBMisassigned)

	// 2) site_member A 工单：仅本人成员站点 A1，不含 A2/B
	_, staffResp := callVis3656(t, f, http.MethodGet, "/repair-requests", actorStaffA(f))
	staffIDs := listIDsVis3656(staffResp)
	staffSiteWork := repairStringInList(staffIDs, f.wA1Unclaimed) && repairStringInList(staffIDs, f.wA1Own) &&
		repairStringInList(staffIDs, f.wA1Other) && !repairStringInList(staffIDs, f.wA2Unclaimed) &&
		!repairStringInList(staffIDs, f.wBUnclaimed) && !repairStringInList(staffIDs, f.wBMisassigned)
	staffExcludesForeign := !repairStringInList(staffIDs, f.wBUnclaimed) && !repairStringInList(staffIDs, f.wBMisassigned)

	// 3) 员工服务单（admin 列表）：site_member A 与 163 见本商户全部服务单，不含 B
	staffSvcCode, staffSvcResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services?page=1&page_size=20", actorStaffA(f))
	staffSvcIDs := listIDsVis3656(staffSvcResp)
	staffService := staffSvcCode == http.StatusOK && repairStringInList(staffSvcIDs, f.sAOwn) &&
		repairStringInList(staffSvcIDs, f.sAOther) && !repairStringInList(staffSvcIDs, f.sBAssignedA) &&
		!repairStringInList(staffSvcIDs, f.sBAssignedB)

	// merchant_staff A 同口径（无 site 挂靠）
	msCode, msResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services?page=1&page_size=20", actorMerchantStaffA(f))
	msIDs := listIDsVis3656(msResp)
	merchantStaffService := msCode == http.StatusOK && repairStringInList(msIDs, f.sAOwn) && repairStringInList(msIDs, f.sAOther) &&
		!repairStringInList(msIDs, f.sBAssignedA)

	// 4) 163 stale role：JWT fn_roles 并集 -> 识别 staff/site_admin，服务单/工单非空且 200
	staleCode, staleSvcResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services?page=1&page_size=20", actorStale163(f))
	staleSvcIDs := listIDsVis3656(staleSvcResp)
	staleWorkCode, staleWorkResp := callVis3656(t, f, http.MethodGet, "/repair-requests", actorStale163(f))
	staleWorkIDs := listIDsVis3656(staleWorkResp)
	staleRecognized := staleCode == http.StatusOK && repairStringInList(staleSvcIDs, f.sAOwn) &&
		repairStringInList(staleSvcIDs, f.sAOther) && !repairStringInList(staleSvcIDs, f.sBAssignedA) &&
		staleWorkCode == http.StatusOK && repairStringInList(staleWorkIDs, f.wA1Unclaimed) &&
		!repairStringInList(staleWorkIDs, f.wBUnclaimed)

	// 5) 纯维修师 A：工单 = 自己已指派 + 未认领（A1/A2），不含他人已指派、不含 B
	tech := actorPureTechA(f)
	_, techWorkResp := callVis3656(t, f, http.MethodGet, "/repair-requests", tech)
	techWorkIDs := listIDsVis3656(techWorkResp)
	techOwnWork := repairStringInList(techWorkIDs, f.wA1Own)
	techUnclaimedWork := repairStringInList(techWorkIDs, f.wA1Unclaimed) && repairStringInList(techWorkIDs, f.wA2Unclaimed)
	techExcludesOther := !repairStringInList(techWorkIDs, f.wA1Other)
	techExcludesForeignWork := !repairStringInList(techWorkIDs, f.wBUnclaimed) && !repairStringInList(techWorkIDs, f.wBMisassigned)

	// 6) 纯维修师 A 服务单：scope=mine 与 /admin/repair-services 均仅见自己的 A 单，不含 B（含误指派）
	_, techMineResp := callVis3656(t, f, http.MethodGet, "/repair-services?scope=mine", tech)
	techMineIDs := listIDsVis3656(techMineResp)
	techAdminCode, techAdminResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services?page=1&page_size=20", tech)
	techAdminIDs := listIDsVis3656(techAdminResp)
	techOwnService := repairStringInList(techMineIDs, f.sAOwn) && !repairStringInList(techMineIDs, f.sAOther) &&
		!repairStringInList(techMineIDs, f.sBAssignedA) &&
		techAdminCode == http.StatusOK && repairStringInList(techAdminIDs, f.sAOwn) &&
		!repairStringInList(techAdminIDs, f.sAOther) && !repairStringInList(techAdminIDs, f.sBAssignedA)
	techExcludesForeignSvc := techExcludesForeignWork && !repairStringInList(techMineIDs, f.sBAssignedA) && !repairStringInList(techAdminIDs, f.sBAssignedA)

	// 7) 详情：纯维修师仅可读自己的服务单；他人单 403/404
	ownDetailHTTP, ownDetailResp := callVis3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOwn, tech)
	otherDetailHTTP, otherDetailResp := callVis3656(t, f, http.MethodGet, "/user/repair-services/"+f.sAOther, tech)
	// 未认领工单详情（tech A 可读）
	unclaimedDetailHTTP, _ := callVis3656(t, f, http.MethodGet, "/repair-requests/"+f.wA1Unclaimed, tech)
	detailTechOwnOnly := ownDetailHTTP == http.StatusOK && codeValVis3656(ownDetailResp) == 20000 &&
		(otherDetailHTTP == http.StatusForbidden || otherDetailHTTP == http.StatusNotFound) &&
		codeValVis3656(otherDetailResp) != 20000 && unclaimedDetailHTTP == http.StatusOK

	// 8) 顾客：仅本人工单；调用内部列表 handler 403/40300 或 40305
	_, custResp := callVis3656(t, f, http.MethodGet, "/repair-requests", actorCustomerA(f))
	custIDs := listIDsVis3656(custResp)
	customerOwnWork := repairStringInList(custIDs, f.wCustomerOwn) && len(custIDs) == 1
	custMerchCode, custMerchResp := callVis3656(t, f, http.MethodGet, "/merchant/repair-requests", actorCustomerA(f))
	custAdminCode, custAdminResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services", actorCustomerA(f))
	routeCustomerDenied := custMerchCode == http.StatusForbidden && codeValVis3656(custMerchResp) == 40300 &&
		custAdminCode == http.StatusForbidden && codeValVis3656(custAdminResp) == 40305

	// 9) ensureSiteMember 不降级：多角色行经角色变更仍保留 site_admin / repair_technician
	require.NoError(t, f.db.Transaction(func(tx *gorm.DB) error {
		changed := ensureSiteMember(tx, f.ensureUserLocal, f.siteOrgA1, "OWNER", f.tenantA)
		if !changed {
			t.Errorf("ensureSiteMember expected role correction")
		}
		return nil
	}))
	var ensureRow models.SiteMember
	require.NoError(t, f.db.Where("user_id = ? AND site_id = ?", f.ensureUserLocal, f.siteA1).First(&ensureRow).Error)
	ensureRoles := ensureRow.EffectiveRoles()
	ensureNoDowngrade := ensureRow.Role == "merchant_admin" &&
		repairStringInList(ensureRoles, "site_admin") && repairStringInList(ensureRoles, "repair_technician")

	// 10) merchant 列表端点一致（owner sees A all, excludes B）
	_, ownerMerchantResp := callVis3656(t, f, http.MethodGet, "/merchant/repair-requests", actorOwnerA(f))
	ownerMerchantIDs := listIDsVis3656(ownerMerchantResp)
	merchantOwnerAll := repairStringInList(ownerMerchantIDs, f.wA1Unclaimed) && repairStringInList(ownerMerchantIDs, f.wA2Unclaimed) &&
		!repairStringInList(ownerMerchantIDs, f.wBUnclaimed)

	// 11) 跨商户隔离（B 维修师看不到 A 服务单/工单）
	techB := testutil.TestActor{TenantID: f.tenantB, OrgID: f.orgB, UserID: f.techBSub, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
	_, techBWorkResp := callVis3656(t, f, http.MethodGet, "/repair-requests", techB)
	_, techBSvcResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services?page=1&page_size=20", techB)
	tenantIsolation := !repairStringInList(listIDsVis3656(techBWorkResp), f.wA1Unclaimed) &&
		!repairStringInList(listIDsVis3656(techBWorkResp), f.wA1Own) &&
		!repairStringInList(listIDsVis3656(techBSvcResp), f.sAOwn) &&
		repairStringInList(listIDsVis3656(techBWorkResp), f.wBUnclaimed) &&
		repairStringInList(listIDsVis3656(techBSvcResp), f.sBAssignedB)

	// owner 工单全/服务单可见（通过 admin 端点）
	ownerSvcCode, ownerSvcResp := callVis3656(t, f, http.MethodGet, "/admin/repair-services?page=1&page_size=20", actorOwnerA(f))
	ownerServiceAll := ownerSvcCode == http.StatusOK && repairStringInList(listIDsVis3656(ownerSvcResp), f.sAOwn) &&
		repairStringInList(listIDsVis3656(ownerSvcResp), f.sAOther) && !repairStringInList(listIDsVis3656(ownerSvcResp), f.sBAssignedA)

	// 12) 翻页/status 过滤仍工作（owner 工单 status=repairing 应只返回 repairing 行）
	_, filteredResp := callVis3656(t, f, http.MethodGet, "/merchant/repair-requests?status="+models.RepairReqStatusRepairing+"&page=1&page_size=2", actorOwnerA(f))
	filteredIDs := listIDsVis3656(filteredResp)
	filterAndPaging := repairStringInList(filteredIDs, f.wA1Own) && !repairStringInList(filteredIDs, f.wA1Unclaimed) && len(filteredIDs) <= 2

	emit := func(name string, ok bool) {
		fmt.Printf("%s=%d\n", name, flag3656(ok))
	}
	emit("B3656_OWNER_WORK_ALL", ownerWorkAll && merchantOwnerAll)
	emit("B3656_STAFF_SITE_WORK", staffSiteWork)
	emit("B3656_STAFF_SERVICE", staffService && merchantStaffService)
	emit("B3656_TECH_OWN_SERVICE", techOwnService)
	emit("B3656_TECH_OWN_WORK", techOwnWork && techExcludesOther)
	emit("B3656_TECH_UNCLAIMED_WORK", techUnclaimedWork)
	emit("B3656_TECH_EXCLUDES_OTHER_ASSIGNED", techExcludesOther)
	emit("B3656_TECH_EXCLUDES_FOREIGN", techExcludesForeignWork && techExcludesForeignSvc && tenantIsolation)
	emit("B3656_STAFF_EXCLUDES_FOREIGN", staffExcludesForeign)
	emit("B3656_STALE_SITE_ROLE_JWT_FN_RECOGNIZED", staleRecognized)
	emit("B3656_ENSURE_SITE_MEMBER_NO_DOWNGRADE", ensureNoDowngrade)
	emit("B3656_CUSTOMER_OWN_WORK", customerOwnWork)
	emit("B3656_DETAIL_TECH_OWN_ONLY", detailTechOwnOnly)
	emit("B3656_ROUTE_CUSTOMER_DENIED", routeCustomerDenied)

	assert.True(t, ownerWorkAll && merchantOwnerAll && ownerServiceAll, "owner must see all merchant A work orders/services")
	assert.True(t, staffSiteWork && staffExcludesForeign && staffService && merchantStaffService, "staff dual visibility")
	assert.True(t, techOwnWork && techUnclaimedWork && techExcludesOther && techExcludesForeignWork && techExcludesForeignSvc && tenantIsolation, "technician visibility matrix")
	assert.True(t, techOwnService && detailTechOwnOnly, "technician service list/detail")
	assert.True(t, staleRecognized, "163 stale role via JWT fn_roles")
	assert.True(t, ensureNoDowngrade, "ensureSiteMember must not drop multi roles: role=%s roles=%v", ensureRow.Role, ensureRoles)
	assert.True(t, customerOwnWork && routeCustomerDenied, "customer isolation and internal route denial")
	assert.True(t, filterAndPaging, "status filter and paging")
}

// TestRepairVisibility3656_ListDetailParity 锁定统一谓词的「列表 SQL ↔ 详情 Go」同义性（Bug 3）：
//  1. wide staff：tenant_id ∈ MerchantScopes 但 site_id 属他商户的误归属行，列表与详情必须一致（visible）；
//  2. transit_site_id/controlled_site_id 不参与 range 判定（只比 site_id），与 SQL 逐字对齐；
//  3. 维保师对同一误归属行保持 #3613 负例（列表/详情均不可见）。
func TestRepairVisibility3656_ListDetailParity(t *testing.T) {
	f := setupVisFixture3656(t)
	db := f.db

	// 他商户站点 + 本商户 tenant 的误归属工单（#3613 形态）
	dirtyA := seedWorkOrder3656(t, db, f.orgA, f.siteB1, f.otherCustomerSub, models.RepairReqStatusPendingAssessment, nil, "dirty-siteB-tenantA")

	// site_id 属 A、transit/controlled 属 B：B 侧 wide staff/维修师不得仅凭 transit/controlled 站点放行。
	transitB := f.siteB1
	controlledB := f.siteB1
	crossRow := models.RepairRequest{
		ID:               uuid.NewString(),
		TenantID:         f.orgA,
		SiteID:           f.siteA1,
		TransitSiteID:    &transitB,
		ControlledSiteID: &controlledB,
		UserID:           f.otherCustomerSub,
		UserInstrumentID: uuid.NewString(),
		Status:           models.RepairReqStatusPendingAssessment,
		Type:             "warranty",
		Description:      "siteA-transitB",
		MerchantType:     "full",
		Photos:           "[]",
		ReceivePhotos:    "[]",
	}
	require.NoError(t, db.Create(&crossRow).Error)
	var dirtyRow models.RepairRequest
	require.NoError(t, db.Where("id = ?", dirtyA).First(&dirtyRow).Error)

	_, wideBSub := makeUser3656(t, db, f.tenantB, f.orgB, "merchant-staff-b")
	wideB := testutil.TestActor{TenantID: f.tenantB, OrgID: f.orgB, UserID: wideBSub, Role: "STAFF", FunctionalRoles: []string{"merchant_staff"}}
	techB := testutil.TestActor{TenantID: f.tenantB, OrgID: f.orgB, UserID: f.techBSub, Role: "STAFF", FunctionalRoles: []string{"repair_technician"}}
	wideA := actorMerchantStaffA(f)
	techA := actorPureTechA(f)
	staffA := actorStaffA(f)

	scopeFor := func(actor testutil.TestActor) repairCallerScope {
		req := httptest.NewRequest(http.MethodGet, "/repair-requests", nil)
		ctx := actor.InjectContext(req.Context())
		return resolveRepairCallerScope(ctx, f.db)
	}

	checkParity := func(name string, actor testutil.TestActor, req models.RepairRequest, wantVisible bool) {
		t.Helper()
		_, resp := callVis3656(t, f, http.MethodGet, "/repair-requests", actor)
		inList := repairStringInList(listIDsVis3656(resp), req.ID)
		scope := scopeFor(actor)
		inDetailPredicate := scope.allowsWorkOrder(req)
		assert.Equal(t, inList, inDetailPredicate, "%s: list (%v) and allowsWorkOrder (%v) must agree", name, inList, inDetailPredicate)
		assert.Equal(t, wantVisible, inList, "%s: list visibility", name)
		assert.Equal(t, wantVisible, inDetailPredicate, "%s: detail predicate visibility", name)
	}

	checkParity("wideA-dirty-row", wideA, dirtyRow, true)
	checkParity("techA-dirty-row", techA, dirtyRow, false)
	checkParity("staffA-dirty-row", staffA, dirtyRow, false)
	checkParity("wideB-cross-transit", wideB, crossRow, false)
	checkParity("techB-cross-transit", techB, crossRow, false)
	checkParity("staffA-cross-own-site", staffA, crossRow, true)

	// 详情端到端：wide staff A 对误归属行列表可见 → 详情也必须 200（修复前 Go range 只查站点会 404）。
	wideDetailHTTP, wideDetailResp := callVis3656(t, f, http.MethodGet, "/repair-requests/"+dirtyRow.ID, wideA)
	assert.Equal(t, http.StatusOK, wideDetailHTTP, "wide staff A detail must be 200 for tenant-in-scope row: %v", wideDetailResp)
	assert.Equal(t, 20000, codeValVis3656(wideDetailResp))
	// 维修师 A 对同一行列表/详情均不可见。
	techDetailHTTP, _ := callVis3656(t, f, http.MethodGet, "/repair-requests/"+dirtyRow.ID, techA)
	assert.Equal(t, http.StatusNotFound, techDetailHTTP, "tech A detail must stay 404 for misassigned foreign-site row (#3613)")
}
