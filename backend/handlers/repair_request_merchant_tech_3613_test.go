package handlers

// #3613：商户级技师（无 site_members 行）在旧 v3 维修工单列表/报价列表/提交报价
// 的可见性与复合角色提交；以及新维修服务 scope=mine/quote 的回归锁定。
//
// 夹具：商户 A（tid=oid=A）、网点 S1/S2（tenant_id=A）、他商户网点 FS（tenant_id=F）、
// 挂本商户 tenant 的他商户站点请求、他商户 tenant 请求；商户级技师 JWT：
// role=STAFF、fn_roles=[repair_technician]、oid==tid=A、无 site_members 行。
//
// token 行格式：`NAME=<int>`（由 scripts/verify-3613.sh r1 提取）。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type fixture3613 struct {
	db            *gorm.DB
	merchantA     string
	foreignTenant string
	site1         string
	site2         string
	foreignSite   string
	siteOrg1      string
	siteOrg2      string
	foreignSiteOrg string
	techSub       string
	techLocal     string
	siteStaffSub  string
	noSiteSub     string
	multiRoleSub   string
	siteTechSub    string
	foreignTechSub string
	customerSub    string
	customerLocal  string
}

func setupFixture3613(t *testing.T) *fixture3613 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	f := &fixture3613{
		db:            db,
		merchantA:     uuid.NewString(),
		foreignTenant: uuid.NewString(),
		site1:          uuid.NewString(),
		site2:          uuid.NewString(),
		foreignSite:    uuid.NewString(),
		siteOrg1:       uuid.NewString(),
		siteOrg2:       uuid.NewString(),
		foreignSiteOrg: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, f.merchantA, f.foreignTenant)

	// sites S1/S2 belong to merchant A; FS belongs to the foreign tenant.
	for _, s := range []models.Site{
		{ID: f.site1, TenantID: f.merchantA, OrgID: f.siteOrg1, Name: "S1-3613", Type: "normal", Status: "active"},
		{ID: f.site2, TenantID: f.merchantA, OrgID: f.siteOrg2, Name: "S2-3613", Type: "normal", Status: "active"},
		{ID: f.foreignSite, TenantID: f.foreignTenant, OrgID: f.foreignSiteOrg, Name: "FS-3613", Type: "normal", Status: "active"},
	} {
		require.NoError(t, db.Create(&s).Error)
	}
	// Merchant rows anchor repair-service tenant scoping (tid==oid==merchant org).
	require.NoError(t, db.Create(&models.Merchant{
		TenantID: f.merchantA, OrgID: f.merchantA, Code: "M3613A-" + uuid.NewString()[:6],
		Name: "商户A3613", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	require.NoError(t, db.Create(&models.Merchant{
		TenantID: f.foreignTenant, OrgID: f.foreignTenant, Code: "M3613F-" + uuid.NewString()[:6],
		Name: "商户F3613", Status: "active", AdminUID: uuid.NewString(),
	}).Error)

	mkUser := func(tenant, org, name string) (string, string) {
		sub := testfixtures.UniqueIAMSub("3613-" + name)
		localID := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: localID, IAMSub: sub, TenantID: tenant, OrgID: org,
			Username: "u-" + name + "-" + uuid.NewString()[:6], Name: name, Status: "active",
		}).Error)
		return sub, localID
	}

	f.techSub, f.techLocal = mkUser(f.merchantA, f.merchantA, "merchant-tech")
	f.siteStaffSub, _ = mkUser(f.merchantA, f.siteOrg1, "site-staff")
	f.noSiteSub, _ = mkUser(f.merchantA, f.merchantA, "no-site-staff")
	f.multiRoleSub, _ = mkUser(f.merchantA, f.siteOrg1, "multi-role-tech")
	f.siteTechSub, _ = mkUser(f.merchantA, f.siteOrg1, "site-tech")
	f.foreignTechSub, _ = mkUser(f.foreignTenant, f.foreignTenant, "foreign-tech")
	f.customerSub, f.customerLocal = mkUser(f.merchantA, f.merchantA, "customer")

	siteMember := func(sub, siteID, role string, roles []string) {
		var local models.User
		require.NoError(t, db.Where("iam_sub = ?", sub).First(&local).Error)
		require.NoError(t, db.Create(&models.SiteMember{
			ID: uuid.NewString(), TenantID: f.merchantA, SiteID: siteID, UserID: local.ID,
			Role: role, Roles: roles, Status: "active",
		}).Error)
	}
	siteMember(f.siteStaffSub, f.site1, "site_member", []string{"site_member"})
	siteMember(f.multiRoleSub, f.site1, "site_member", []string{"site_member", "repair_technician"})
	siteMember(f.siteTechSub, f.site1, "repair_technician", []string{"repair_technician"})
	return f
}

func actorTech3613(f *fixture3613, sub string) testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.merchantA, OrgID: f.merchantA, UserID: sub, Role: "STAFF",
		FunctionalRoles: []string{"repair_technician"},
	}
}

func actorStaff3613(f *fixture3613, sub string) testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.merchantA, OrgID: f.merchantA, UserID: sub, Role: "STAFF",
	}
}

func actorSiteStaff3613(f *fixture3613, sub string) testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.merchantA, OrgID: f.siteOrg1, UserID: sub, Role: "STAFF",
		FunctionalRoles: []string{"site_member"},
	}
}

func actorForeignTech3613(f *fixture3613, sub string) testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.foreignTenant, OrgID: f.foreignTenant, UserID: sub, Role: "STAFF",
		FunctionalRoles: []string{"repair_technician"},
	}
}

func call3613(t *testing.T, method, path, body string, actor testutil.TestActor, params gin.Params, handler gin.HandlerFunc) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req = req.WithContext(actor.InjectContext(req.Context()))
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = req
	c.Params = params
	handler(c)
	return w
}

func respCode3613(w *httptest.ResponseRecorder) float64 {
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	if v, ok := resp["code"].(float64); ok {
		return v
	}
	return 0
}

func listIDs3613(w *httptest.ResponseRecorder, field string) []string {
	var resp struct {
		Data map[string]interface{} `json:"data"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		return nil
	}
	raw, ok := resp.Data[field].([]interface{})
	if !ok {
		return nil
	}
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

func contains3613(list []string, want string) bool {
	for _, v := range list {
		if v == want {
			return true
		}
	}
	return false
}

func seedRepairReq3613(t *testing.T, db *gorm.DB, tenantID, siteID, status string) models.RepairRequest {
	t.Helper()
	req := models.RepairRequest{
		ID:               uuid.NewString(),
		TenantID:         tenantID,
		SiteID:           siteID,
		UserID:           uuid.NewString(),
		UserInstrumentID: uuid.NewString(),
		Status:           status,
		Type:             "warranty",
		Description:      "3613",
		MerchantType:     "full",
		Photos:           "[]",
		ReceivePhotos:    "[]",
	}
	require.NoError(t, db.Create(&req).Error)
	return req
}

func seedQuote3613(t *testing.T, db *gorm.DB, requestID, siteID, quoteNo string) models.RepairQuote {
	t.Helper()
	q := models.RepairQuote{
		ID:              uuid.NewString(),
		RepairRequestID: requestID,
		SiteID:          siteID,
		WorkerID:        uuid.NewString(),
		QuoteNo:         quoteNo,
		MaterialFee:     models.FromYuan(10),
		ServiceFee:      models.FromYuan(20),
		Status:          models.RepairQuotePending,
	}
	require.NoError(t, db.Create(&q).Error)
	return q
}

func seedServiceReq3613(t *testing.T, db *gorm.DB, tenantID, techLocal, customerSub, status, code string) string {
	t.Helper()
	techID := techLocal
	rr := models.RepairRequest{
		ID:            uuid.NewString(),
		TenantID:      tenantID,
		UserID:        customerSub,
		Status:        status,
		Type:          repairServiceTypeVal,
		Description:   "service-3613",
		TechnicianID:  &techID,
		RepairCode:    &code,
		Photos:        "[]",
		ReceivePhotos: "[]",
	}
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&rr).Error)
	return rr.ID
}

func TestMerchantTechLegacyRepairVisibility3613(t *testing.T) {
	f := setupFixture3613(t)
	db := f.db

	reqS1 := seedRepairReq3613(t, db, f.merchantA, f.site1, models.RepairReqStatusPendingAssessment)
	reqS2 := seedRepairReq3613(t, db, f.merchantA, f.site2, models.RepairReqStatusPendingAssessment)
	reqForeignSiteWithLocalTenant := seedRepairReq3613(t, db, f.merchantA, f.foreignSite, models.RepairReqStatusPendingAssessment)
	reqForeignTenant := seedRepairReq3613(t, db, f.foreignTenant, f.foreignSite, models.RepairReqStatusPendingAssessment)

	tech := actorTech3613(f, f.techSub)
	siteStaff := actorSiteStaff3613(f, f.siteStaffSub)
	noSiteStaff := actorStaff3613(f, f.noSiteSub)

	rrHandler := NewRepairRequestHandler()

	// #3656 Rev3：维修师未认领范围 = 显式 scope=unassigned；scope=mine 仅本人 worker_id。
	techList := call3613(t, http.MethodGet, "/repair-requests?scope=unassigned", "", tech, nil, rrHandler.List)
	techListIDs := listIDs3613(techList, "list")
	hasS1 := contains3613(techListIDs, reqS1.ID)
	hasS2 := contains3613(techListIDs, reqS2.ID)
	excludesForeignSite := !contains3613(techListIDs, reqForeignSiteWithLocalTenant.ID)
	excludesForeignTenant := !contains3613(techListIDs, reqForeignTenant.ID)

	staffList := call3613(t, http.MethodGet, "/repair-requests?scope=all", "", siteStaff, nil, rrHandler.List)
	staffListIDs := listIDs3613(staffList, "list")
	staffUnchanged := contains3613(staffListIDs, reqS1.ID) &&
		!contains3613(staffListIDs, reqS2.ID) &&
		!contains3613(staffListIDs, reqForeignSiteWithLocalTenant.ID)

	// #3656 Rev3：无 site 成员但当前 org=商户 STAFF → 按当前登录组织判断为 merchant_staff，见本商户全部
	noSiteList := call3613(t, http.MethodGet, "/repair-requests?scope=all", "", noSiteStaff, nil, rrHandler.List)
	noSiteIDs := listIDs3613(noSiteList, "list")
	noSiteSeesMerchantAll := contains3613(noSiteIDs, reqS1.ID) &&
		contains3613(noSiteIDs, reqS2.ID) &&
		!contains3613(noSiteIDs, reqForeignSiteWithLocalTenant.ID) &&
		!contains3613(noSiteIDs, reqForeignTenant.ID)

	// tech scope=mine 仅本人 worker_id（不含未分配 S1/S2）
	reqMine := seedRepairReq3613(t, db, f.merchantA, f.site1, models.RepairReqStatusRepairing)
	require.NoError(t, db.Model(&models.RepairRequest{}).Where("id = ?", reqMine.ID).Update("worker_id", f.techSub).Error)
	techMine := call3613(t, http.MethodGet, "/repair-requests?scope=mine", "", tech, nil, rrHandler.List)
	techMineIDs := listIDs3613(techMine, "list")
	techMineOnlyOwn := contains3613(techMineIDs, reqMine.ID) &&
		!contains3613(techMineIDs, reqS1.ID) && !contains3613(techMineIDs, reqS2.ID) &&
		!contains3613(techMineIDs, reqForeignSiteWithLocalTenant.ID)

	// Merchant-level technician quote submit: 200, attributed to the request site.
	submit := call3613(t, http.MethodPost, "/repair-requests/"+reqS1.ID+"/quotes",
		`{"material_fee":100,"service_fee":50,"logistics_fee":20,"duration":"3天","comment":"tech-quote"}`,
		tech, gin.Params{{Key: "id", Value: reqS1.ID}}, SubmitQuote)
	submitStatus := submit.Code
	attributed := 0
	var ownQuote models.RepairQuote
	if err := db.Where("repair_request_id = ? AND worker_id = ? AND quote_no <> ''", reqS1.ID, f.techSub).
		Order("created_at DESC").First(&ownQuote).Error; err == nil && ownQuote.SiteID == reqS1.SiteID {
		attributed = 1
	}
	// Seed a merchant-A site2 quote and a foreign-site quote on the same request.
	seedQuote3613(t, db, reqS1.ID, f.site2, "QS2-3613")
	seedQuote3613(t, db, reqS1.ID, f.foreignSite, "QFS-3613")

	quotesList := call3613(t, http.MethodGet, "/repair-requests/"+reqS1.ID+"/quotes", "", tech, gin.Params{{Key: "id", Value: reqS1.ID}}, ListQuotes)
	quoteIDs := listIDs3613(quotesList, "list")
	quotesHaveOwn := contains3613(quoteIDs, ownQuote.ID)
	quotesExcludeForeignSite := true
	for _, q := range []string{"QFS-3613"} {
		var qrow models.RepairQuote
		if err := db.Where("quote_no = ?", q).First(&qrow).Error; err == nil && contains3613(quoteIDs, qrow.ID) {
			quotesExcludeForeignSite = false
		}
	}

	// Legacy site technician at S1 sees only S1 quotes (no S2/FS leak).
	siteTech := actorSiteStaff3613(f, f.siteTechSub)
	siteQuotes := call3613(t, http.MethodGet, "/repair-requests/"+reqS1.ID+"/quotes", "", siteTech, gin.Params{{Key: "id", Value: reqS1.ID}}, ListQuotes)
	siteQuoteIDs := listIDs3613(siteQuotes, "list")
	siteQuotesIsolated := contains3613(siteQuoteIDs, ownQuote.ID)
	var s2Quote models.RepairQuote
	if err := db.Where("quote_no = ?", "QS2-3613").First(&s2Quote).Error; err == nil && contains3613(siteQuoteIDs, s2Quote.ID) {
		siteQuotesIsolated = false
	}
	var fsQuote models.RepairQuote
	if err := db.Where("quote_no = ?", "QFS-3613").First(&fsQuote).Error; err == nil && contains3613(siteQuoteIDs, fsQuote.ID) {
		siteQuotesIsolated = false
	}

	// Composite-role site technician (site_member + repair_technician) may quote.
	multiRole := actorSiteStaff3613(f, f.multiRoleSub)
	multiSubmit := call3613(t, http.MethodPost, "/repair-requests/"+reqS1.ID+"/quotes",
		`{"material_fee":10,"service_fee":20,"logistics_fee":0,"duration":"1天","comment":"multi-role"}`,
		multiRole, gin.Params{{Key: "id", Value: reqS1.ID}}, SubmitQuote)
	multiStatus := multiSubmit.Code

	// New repair-service regression: merchant-level technician sees & quotes own pending_quote order.
	serviceID := seedServiceReq3613(t, db, f.merchantA, f.techLocal, f.customerLocal, models.RepairReqStatusPendingQuote, "R3613A")
	foreignServiceID := seedServiceReq3613(t, db, f.foreignTenant, f.techLocal, f.customerLocal, models.RepairReqStatusPendingQuote, "F3613A")
	svcH := NewRepairServiceHandler()
	svcList := call3613(t, http.MethodGet, "/repair-services?scope=mine&status=pending_quote", "", tech, nil, svcH.ListTasks)
	svcIDs := listIDs3613(svcList, "list")
	svcHasPending := contains3613(svcIDs, serviceID) && !contains3613(svcIDs, foreignServiceID)
	svcQuote := call3613(t, http.MethodPost, "/repair-services/"+serviceID+"/quote",
		`{"quote_repair_cents":10000,"quote_material_cents":1000,"quote_logistics_cents":500}`,
		tech, gin.Params{{Key: "id", Value: serviceID}}, svcH.Quote)
	svcQuoteStatus := svcQuote.Code
	svcCrossQuote := call3613(t, http.MethodPost, "/repair-services/"+foreignServiceID+"/quote",
		`{"quote_repair_cents":10000,"quote_material_cents":1000,"quote_logistics_cents":500}`,
		tech, gin.Params{{Key: "id", Value: foreignServiceID}}, svcH.Quote)

	// Rev 2 (#3613): Requote effective-role gating + quote attribution.
	reqRepairMulti := seedRepairReq3613(t, db, f.merchantA, f.site1, models.RepairReqStatusRepairing)
	reqRepairSiteTech := seedRepairReq3613(t, db, f.merchantA, f.site1, models.RepairReqStatusRepairing)
	reqRepairMerchantS2 := seedRepairReq3613(t, db, f.merchantA, f.site2, models.RepairReqStatusRepairing)
	reqRepairNonSite := seedRepairReq3613(t, db, f.merchantA, f.site2, models.RepairReqStatusRepairing)
	reqRepairSiteMember := seedRepairReq3613(t, db, f.merchantA, f.site1, models.RepairReqStatusRepairing)
	reqRepairForeign := seedRepairReq3613(t, db, f.merchantA, f.site1, models.RepairReqStatusRepairing)

	requoteBody := `{"material_fee":30,"service_fee":40,"logistics_fee":0,"duration":"2天","comment":"requote"}`
	requoteCall := func(reqID string, actor testutil.TestActor) *httptest.ResponseRecorder {
		return call3613(t, http.MethodPost, "/repair-requests/"+reqID+"/requote", requoteBody, actor,
			gin.Params{{Key: "id", Value: reqID}}, rrHandler.Requote)
	}

	multiRequote := requoteCall(reqRepairMulti.ID, multiRole)
	multiRequoteStatus := multiRequote.Code
	multiRequoteAttributed := 0
	var multiRequoteQuote models.RepairQuote
	if err := db.Where("repair_request_id = ? AND is_renegotiation = ?", reqRepairMulti.ID, true).
		First(&multiRequoteQuote).Error; err == nil && multiRequoteQuote.SiteID == reqRepairMulti.SiteID {
		multiRequoteAttributed = 1
	}

	siteTechRequote := requoteCall(reqRepairSiteTech.ID, siteTech)
	siteTechRequoteStatus := siteTechRequote.Code
	merchantRequote := requoteCall(reqRepairMerchantS2.ID, tech)
	merchantRequoteStatus := merchantRequote.Code
	nonSiteRequote := requoteCall(reqRepairNonSite.ID, siteTech)
	nonSiteRequoteStatus := nonSiteRequote.Code
	siteMemberRequote := requoteCall(reqRepairSiteMember.ID, siteStaff)
	siteMemberRequoteStatus := siteMemberRequote.Code
	foreignRequote := requoteCall(reqRepairForeign.ID, actorForeignTech3613(f, f.foreignTechSub))
	foreignRequoteDenied := foreignRequote.Code == http.StatusForbidden || foreignRequote.Code == http.StatusNotFound

	emit := func(name string, v int) {
		fmt.Printf("%s=%d\n", name, v)
	}
	flag := func(b bool) int {
		if b {
			return 1
		}
		return 0
	}
	emit("TECH_LIST_HAS_MERCHANT_SITE1", flag(hasS1))
	emit("TECH_LIST_HAS_MERCHANT_SITE2", flag(hasS2))
	emit("TECH_LIST_EXCLUDES_FOREIGN_SITE", flag(excludesForeignSite))
	emit("TECH_LIST_EXCLUDES_FOREIGN_TENANT", flag(excludesForeignTenant))
	emit("TECH_LIST_MINE_ONLY_OWN", flag(techMineOnlyOwn))
	emit("SITE_STAFF_LIST_UNCHANGED", flag(staffUnchanged))
	emit("NO_SITE_STAFF_SEES_MERCHANT_ALL", flag(noSiteSeesMerchantAll))
	emit("TECH_QUOTE_SUBMIT_STATUS", submitStatus)
	emit("TECH_QUOTE_ATTRIBUTED_REQUEST_SITE", attributed)
	emit("TECH_QUOTES_LIST_HAS_OWN", flag(quotesHaveOwn))
	emit("TECH_QUOTES_LIST_EXCLUDES_FOREIGN_SITE", flag(quotesExcludeForeignSite))
	emit("SITE_TECH_QUOTES_ISOLATED", flag(siteQuotesIsolated))
	emit("MULTI_ROLE_TECH_QUOTE_STATUS", multiStatus)
	emit("MULTI_ROLE_TECH_REQUOTE_STATUS", multiRequoteStatus)
	emit("MULTI_ROLE_REQUOTE_ATTRIBUTED_REQUEST_SITE", multiRequoteAttributed)
	emit("SITE_TECH_REQUOTE_REGRESSION_STATUS", siteTechRequoteStatus)
	emit("MERCHANT_TECH_REQUOTE_STATUS", merchantRequoteStatus)
	emit("NON_SITE_TECH_REQUOTE_STATUS", nonSiteRequoteStatus)
	emit("SITE_MEMBER_REQUOTE_STATUS", siteMemberRequoteStatus)
	emit("FOREIGN_TECH_REQUOTE_DENIED", flag(foreignRequoteDenied))
	emit("SERVICE_MINE_LIST_HAS_PENDING", flag(svcHasPending))
	emit("SERVICE_QUOTE_STATUS", svcQuoteStatus)

	require.Equal(t, http.StatusOK, techList.Code, "tech list body=%s", techList.Body.String())
	require.True(t, hasS1, "merchant tech list must include site1 request")
	require.True(t, hasS2, "merchant tech list must include site2 request")
	require.True(t, excludesForeignSite, "foreign site request (even under merchant tenant) must be excluded")
	require.True(t, excludesForeignTenant, "foreign tenant request must be excluded")
	require.True(t, staffUnchanged, "site staff list must remain site-scoped")
	require.True(t, noSiteSeesMerchantAll, "merchant-context STAFF with no site membership sees merchant all (#3656 Rev3)")
	require.True(t, techMineOnlyOwn, "tech scope=mine must only contain own worker_id rows")
	require.Equal(t, http.StatusOK, submitStatus, "merchant tech quote body=%s", submit.Body.String())
	require.Equal(t, 1, attributed, "merchant tech quote must be attributed to request site")
	require.True(t, quotesHaveOwn, "merchant tech must see own quote")
	require.True(t, quotesExcludeForeignSite, "merchant tech must not see foreign-site quote")
	require.True(t, siteQuotesIsolated, "site technician must only see own-site quotes")
	require.Equal(t, http.StatusOK, multiStatus, "multi-role site technician quote body=%s", multiSubmit.Body.String())
	require.Equal(t, http.StatusOK, multiRequoteStatus, "multi-role site technician requote body=%s", multiRequote.Body.String())
	require.Equal(t, 1, multiRequoteAttributed, "multi-role requote must be attributed to the request/controlled site")
	require.Equal(t, http.StatusOK, siteTechRequoteStatus, "site technician requote regression body=%s", siteTechRequote.Body.String())
	require.Equal(t, http.StatusOK, merchantRequoteStatus, "merchant technician requote body=%s", merchantRequote.Body.String())
	require.Equal(t, http.StatusForbidden, nonSiteRequoteStatus, "non-site technician requote must be 403 body=%s", nonSiteRequote.Body.String())
	require.Equal(t, http.StatusForbidden, siteMemberRequoteStatus, "site member requote must be 403 body=%s", siteMemberRequote.Body.String())
	require.True(t, foreignRequoteDenied, "foreign merchant technician requote must be denied, got %d body=%s", foreignRequote.Code, foreignRequote.Body.String())
	require.True(t, svcHasPending, "merchant tech scope=mine must see own pending_quote service")
	require.Equal(t, http.StatusOK, svcQuoteStatus, "service quote body=%s", svcQuote.Body.String())
	require.True(t, svcCrossQuote.Code == http.StatusForbidden || svcCrossQuote.Code == http.StatusNotFound,
		"cross-merchant service quote must be 403 or invisible 404, got %d body=%s", svcCrossQuote.Code, svcCrossQuote.Body.String())
}
