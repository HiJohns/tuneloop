package handlers

// #3302 R2：订单 / 维修 / 发票 / 审计 / 活动日志 / 属性提交人 / 商户管理员工作场景展示名（真实 PG + 生产 handler）。

import (
	"bytes"
	"compress/zlib"
	"io"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type displayWorld3302 struct {
	tenant, org string
	merchantID  string
	staffID     string
	staffSub    string
	custID      string
	custSub     string
	instID      string
	orderID     string
}

func newDisplayWorld3302(t *testing.T) displayWorld3302 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	w := displayWorld3302{
		tenant:     uuid.NewString(),
		org:        uuid.NewString(),
		merchantID: uuid.NewString(),
		staffID:    uuid.NewString(),
		staffSub:   uuid.NewString(),
		custID:     uuid.NewString(),
		custSub:    uuid.NewString(),
		instID:     uuid.NewString(),
		orderID:    uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, w.tenant)
	require.NoError(t, db.Create(&models.User{
		ID: w.staffID, IAMSub: w.staffSub, TenantID: w.tenant, OrgID: w.org,
		Username: "staff3302-" + w.staffID[:6], Name: "员工个人名", Nickname: "员工个人昵称",
		Role: "ADMIN", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: w.custID, IAMSub: w.custSub, TenantID: w.tenant, OrgID: w.org,
		Username: "cust3302-" + w.custID[:6], Name: "顾客个人名", Nickname: "顾客个人昵称",
		Role: "USER", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Instrument{
		ID: w.instID, TenantID: w.tenant, OrgID: &w.org, SN: "SN-3302-" + w.instID[:6],
		CategoryName: "钢琴", StockStatus: "available",
	}).Error)
	start, end := "2026-12-01", "2026-12-31"
	require.NoError(t, db.Create(&models.Order{
		ID: w.orderID, TenantID: w.tenant, OrgID: w.org, UserID: w.custID, InstrumentID: w.instID,
		Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
		CashPaid: models.FromYuan(500), Status: models.OrderStatusReserved,
		OrderNo: "YL3302-" + w.orderID[:6], StartDate: &start, EndDate: &end,
		DepositCreditPath: "payscore", CreditState: "approved",
	}).Error)
	require.NoError(t, db.Create(&models.Merchant{
		ID: w.merchantID, TenantID: w.tenant, OrgID: w.org, Name: "测试商户3302",
		Code: testfixtures.UniqueCode("M3302"), AdminUID: w.staffID, Status: "active",
	}).Error)
	return w
}

func seedOrgNick3302(t *testing.T, tenantID, userID, nick string) {
	t.Helper()
	require.NoError(t, database.GetDB().Create(&models.TenantUserProfile{
		TenantID: tenantID, UserID: userID, Nickname: nick,
	}).Error)
}

func doJSON3302(t *testing.T, r *gin.Engine, method, path string) (int, map[string]interface{}) {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(method, path, nil))
	resp := json3302(t, w)
	return w.Code, resp
}

// TestOrderDisplayNameStaff3302：商户订单列表顾客名 + 订单时间线操作人（员工）均走组织昵称。
func TestOrderDisplayNameStaff3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	seedOrgNick3302(t, w.tenant, w.custID, "顾客组织昵称")
	seedOrgNick3302(t, w.tenant, w.staffID, "员工组织昵称")
	changedBy := w.staffID
	require.NoError(t, db.Create(&models.OrderStatusHistory{
		TenantID: w.tenant, OrderID: w.orderID, StatusFrom: "reserved", StatusTo: "in_lease",
		ChangedBy: &changedBy, ChangedAt: time.Now(),
	}).Error)

	actor := testutil.TestActor{TenantID: w.tenant, OrgID: w.org, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	r := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/merchant/orders", ListMerchantOrders)
		r.GET("/orders", GetOrders)
		r.GET("/orders/:id", GetOrder)
		r.GET("/orders/:id/logs", GetOrderLogs)
	})

	code, resp := doJSON3302(t, r, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows := rowsFromList3302(t, resp, "list")
	row := findRow3302(rows, "id", w.orderID)
	require.NotNil(t, row, "order missing resp=%v", resp)
	orderOrg := row["user_name"] == "顾客组织昵称"
	t.Logf("R2_ORDER_LIST_CUSTOMER_ORG=%d", boolToken(orderOrg))
	assert.True(t, orderOrg, "order user_name=%v", row["user_name"])

	// #3302 R2：/api/orders 列表与 /api/orders/:id 详情（staff 受众）顾客名均走组织昵称。
	codeOrders, ordersResp := doJSON3302(t, r, http.MethodGet, "/orders?page=1&page_size=10")
	require.Equal(t, http.StatusOK, codeOrders, "resp=%v", ordersResp)
	orderRows := rowsFromList3302(t, ordersResp, "list")
	orderRow := findRow3302(orderRows, "id", w.orderID)
	require.NotNil(t, orderRow, "orders list missing order resp=%v", ordersResp)
	ordersOrg := orderRow["user_name"] == "顾客组织昵称"
	t.Logf("R2_ORDERS_LIST_CUSTOMER_ORG=%d", boolToken(ordersOrg))
	assert.True(t, ordersOrg, "orders list user_name=%v", orderRow["user_name"])

	codeOrderDetail, detailResp := doJSON3302(t, r, http.MethodGet, "/orders/"+w.orderID)
	require.Equal(t, http.StatusOK, codeOrderDetail, "resp=%v", detailResp)
	detailData, _ := detailResp["data"].(map[string]interface{})
	require.NotNil(t, detailData, "detail resp=%v", detailResp)
	detailOrg := detailData["user_name"] == "顾客组织昵称"
	t.Logf("R2_ORDER_DETAIL_CUSTOMER_ORG=%d", boolToken(detailOrg))
	assert.True(t, detailOrg, "order detail user_name=%v", detailData["user_name"])

	code, logResp := doJSON3302(t, r, http.MethodGet, "/orders/"+w.orderID+"/logs")
	require.Equal(t, http.StatusOK, code, "resp=%v", logResp)
	logData, _ := logResp["data"].(map[string]interface{})
	require.NotNil(t, logData, "resp=%v", logResp)
	logs, _ := logData["logs"].([]interface{})
	require.NotEmpty(t, logs, "logs missing resp=%v", logResp)
	operatorOrg := false
	for _, it := range logs {
		if m, ok := it.(map[string]interface{}); ok && m["operator"] == "员工组织昵称" {
			operatorOrg = true
		}
	}
	t.Logf("R2_ORDER_LOG_OPERATOR_ORG=%d", boolToken(operatorOrg))
	assert.True(t, operatorOrg, "logs=%v (want operator=员工组织昵称)", logs)
}

// TestRepairWorkerAndServiceTech3302：乐器维修记录 worker_name 与维修服务技师名均走组织昵称。
func TestRepairWorkerAndServiceTech3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	seedOrgNick3302(t, w.tenant, w.staffID, "技师组织昵称")
	seedOrgNick3302(t, w.tenant, w.custID, "报修顾客组织")
	cust2ID, cust2Sub := uuid.NewString(), uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: cust2ID, IAMSub: cust2Sub, TenantID: w.tenant, OrgID: w.org,
		Username: "cust2-3302-" + cust2ID[:6], Name: "顾客二号", Nickname: "顾客二号昵称",
		Role: "USER", Status: "active",
	}).Error)
	seedOrgNick3302(t, w.tenant, cust2ID, "顾客二号组织")
	require.NoError(t, db.Create(&models.RepairRecord{
		InstrumentID: w.instID, WorkerID: w.staffSub, Comment: "已检修", Photos: "[]",
	}).Error)
	technicianID := w.staffID
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: uuid.NewString(), TenantID: w.tenant, UserID: w.custSub, Type: "service",
		Status: models.RepairReqStatusPendingQuote, TechnicianID: &technicianID,
		Description: "维修服务", ReturnAddress: "测试地址",
	}).Error)

	legacyReq1, legacyReq2 := uuid.NewString(), uuid.NewString()
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: legacyReq1, TenantID: w.tenant, UserID: w.custSub, Type: "legacy",
		Status: models.RepairReqStatusPendingShip, Description: "老工单1", ReturnAddress: "地址1",
	}).Error)
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: legacyReq2, TenantID: w.tenant, UserID: cust2Sub, Type: "legacy",
		Status: models.RepairReqStatusPendingShip, Description: "老工单2", ReturnAddress: "地址2",
	}).Error)

	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: w.staffID, TenantID: w.tenant, Status: "active",
	}).Error)
	// #3302 R2 / Bug 5：乐器详情 booker_name / repair_worker_name 经解析器（staff 受众）。
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", w.instID).
		Updates(map[string]interface{}{
			"stock_status":     models.StockStatusRented,
			"repair_worker_id": w.staffSub,
		}).Error)

	actor := testutil.TestActor{TenantID: w.tenant, OrgID: w.org, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	var serviceID string
	require.NoError(t, db.Model(&models.RepairRequest{}).
		Where("type = ? AND tenant_id = ?", "service", w.tenant).
		Pluck("id", &serviceID).Error)
	require.NotEmpty(t, serviceID)
	r := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/repair/:id/records", (&RepairHandler{}).ListRecords)
		r.GET("/user/repair-services/:id", (&RepairServiceHandler{}).Get)
		r.GET("/repair-requests", (&RepairRequestHandler{}).List)
		r.GET("/repair-requests/:id", (&RepairRequestHandler{}).Get)
		r.GET("/technician-profiles", (&TechnicianProfileHandler{}).List)
		r.GET("/technician-options", (&TechnicianProfileHandler{}).Options)
		r.GET("/instruments/:id", GetInstrumentByID)
	})

	code, recResp := doJSON3302(t, r, http.MethodGet, "/repair/"+w.instID+"/records")
	require.Equal(t, http.StatusOK, code, "resp=%v", recResp)
	recData, _ := recResp["data"].(map[string]interface{})
	recs, _ := recData["records"].([]interface{})
	require.NotEmpty(t, recs, "records=%v", recResp)
	workerOrg := false
	for _, it := range recs {
		if m, ok := it.(map[string]interface{}); ok && m["worker_name"] == "技师组织昵称" {
			workerOrg = true
		}
	}
	t.Logf("R2_REPAIR_WORKER_ORG=%d", boolToken(workerOrg))
	assert.True(t, workerOrg, "records=%v", recs)

	code, svcResp := doJSON3302(t, r, http.MethodGet, "/user/repair-services/"+serviceID)
	require.Equal(t, http.StatusOK, code, "resp=%v", svcResp)
	svcData, _ := svcResp["data"].(map[string]interface{})
	tech, _ := svcData["technician"].(map[string]interface{})
	serviceTechOrg := tech != nil && tech["name"] == "技师组织昵称"
	t.Logf("R2_REPAIR_SERVICE_TECH_ORG=%d", boolToken(serviceTechOrg))
	assert.True(t, serviceTechOrg, "technician=%v resp=%v", tech, svcResp)

	// #3302 R2：legacy 报修工单列表/详情 staff 受众组织昵称；批量解析不得 N+1（同租户仅 1 次昵称查询）。
	nickQueries := countTenantNicknameQueries3302(t)
	code, rrListResp := doJSON3302(t, r, http.MethodGet, "/repair-requests")
	require.Equal(t, http.StatusOK, code, "resp=%v", rrListResp)
	rrRows := rowsFromList3302(t, rrListResp, "list")
	rrRow1 := findRow3302(rrRows, "id", legacyReq1)
	rrRow2 := findRow3302(rrRows, "id", legacyReq2)
	require.NotNil(t, rrRow1, "legacyReq1 missing resp=%v", rrListResp)
	require.NotNil(t, rrRow2, "legacyReq2 missing resp=%v", rrListResp)
	listOrg := rrRow1["reporter_name"] == "报修顾客组织" && rrRow2["reporter_name"] == "顾客二号组织"
	t.Logf("R2_REPAIR_REQUEST_LIST_ORG=%d", boolToken(listOrg))
	assert.True(t, listOrg, "row1=%v row2=%v", rrRow1["reporter_name"], rrRow2["reporter_name"])
	t.Logf("R2_REPAIR_REQUEST_LIST_NICK_QUERIES=%d", atomic.LoadInt64(nickQueries))
	assert.LessOrEqual(t, atomic.LoadInt64(nickQueries), int64(1), "tenant nickname queries must be batched per tenant")

	code, rrGetResp := doJSON3302(t, r, http.MethodGet, "/repair-requests/"+legacyReq1)
	require.Equal(t, http.StatusOK, code, "resp=%v", rrGetResp)
	rrGetData, _ := rrGetResp["data"].(map[string]interface{})
	rrDetailOrg := rrGetData != nil && rrGetData["reporter_name"] == "报修顾客组织"
	t.Logf("R2_REPAIR_REQUEST_DETAIL_ORG=%d", boolToken(rrDetailOrg))
	assert.True(t, rrDetailOrg, "detail=%v", rrGetResp)

	// #3302 R2：技师档案管理端列表/选项（staff 受众）显示组织昵称。
	code, techListResp := doJSON3302(t, r, http.MethodGet, "/technician-profiles?page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", techListResp)
	techRows := rowsFromList3302(t, techListResp, "list")
	techRow := findRow3302(techRows, "user_id", w.staffID)
	require.NotNil(t, techRow, "technician missing resp=%v", techListResp)
	techListOrg := techRow["name"] == "技师组织昵称"
	t.Logf("R2_TECHNICIAN_LIST_ORG=%d", boolToken(techListOrg))
	assert.True(t, techListOrg, "technician list row=%v", techRow)

	code, techOptResp := doJSON3302(t, r, http.MethodGet, "/technician-options?status=active")
	require.Equal(t, http.StatusOK, code, "resp=%v", techOptResp)
	optRows := rowsFromList3302(t, techOptResp, "list")
	optRow := findRow3302(optRows, "id", w.staffID)
	require.NotNil(t, optRow, "technician option missing resp=%v", techOptResp)
	techOptOrg := optRow["name"] == "技师组织昵称"
	t.Logf("R2_TECHNICIAN_OPTIONS_ORG=%d", boolToken(techOptOrg))
	assert.True(t, techOptOrg, "technician option row=%v", optRow)

	// #3302 R2：乐器详情 booker_name（订单租户）与 repair_worker_name（乐器租户）
	codeInst, instResp := doJSON3302(t, r, http.MethodGet, "/instruments/"+w.instID)
	require.Equal(t, http.StatusOK, codeInst, "resp=%v", instResp)
	instData, _ := instResp["data"].(map[string]interface{})
	require.NotNil(t, instData, "resp=%v", instResp)
	bookerOrg := instData["booker_name"] == "报修顾客组织"
	workerFieldOrg := instData["repair_worker_name"] == "技师组织昵称"
	t.Logf("R2_INSTRUMENT_BOOKER_ORG=%d", boolToken(bookerOrg))
	t.Logf("R2_INSTRUMENT_REPAIR_WORKER_ORG=%d", boolToken(workerFieldOrg))
	assert.True(t, bookerOrg, "booker_name=%v", instData["booker_name"])
	assert.True(t, workerFieldOrg, "repair_worker_name=%v", instData["repair_worker_name"])
}

// TestInvoiceAuditActivityProperty3302：发票顾客名、审计 actor_name 回填、活动日志操作人、属性提交人。
func TestInvoiceAuditActivityProperty3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	seedOrgNick3302(t, w.tenant, w.custID, "发票顾客组织")
	seedOrgNick3302(t, w.tenant, w.staffID, "员工组织昵称")

	// 发票申请
	invoiceID := uuid.NewString()
	require.NoError(t, db.Create(&models.InvoiceApplication{
		ID: invoiceID, UserID: w.custID, TenantID: w.tenant, Status: "pending", InvoiceType: "普通",
		Title: "个人", TotalAmount: models.FromYuan(100), OrderCount: 1,
	}).Error)
	// 申诉（damage report → order → customer），供 GetAppeal 工作场景展示名校验
	appealDamageID := uuid.NewString()
	require.NoError(t, db.Create(&models.DamageReport{
		ID: appealDamageID, TenantID: w.tenant, OrgID: w.org, LeaseID: w.orderID,
		InstrumentID: w.instID, UserID: w.custID, Status: "pending",
	}).Error)
	appealID := uuid.NewString()
	appealReason := "测试申诉3302"
	require.NoError(t, db.Create(&models.Appeal{
		ID: appealID, TenantID: w.tenant, OrgID: w.org, SiteID: uuid.Nil.String(),
		ObjectType: "order", ObjectID: uuid.Nil.String(), AppellantID: uuid.Nil.String(),
		DamageReportID: &appealDamageID, UserID: &w.custID, AppealReason: &appealReason,
		Status: "pending", SubmittedAt: time.Now(),
	}).Error)
	// 审计日志（actor_name 为空 → 回填）
	auditLogOrg := w.org
	require.NoError(t, db.Create(&models.AuditLog{
		TenantID: w.tenant, OrgID: &auditLogOrg, UserID: w.staffSub, ActorName: "", Action: "test_action",
		ResourceType: "test_resource", ResourceID: "r1", Status: "success", StatusCode: 200, IPAddress: "127.0.0.1",
	}).Error)
	// 活动日志历史（changed_by = 员工本地 ID）
	changedBy := w.staffID
	require.NoError(t, db.Create(&models.OrderStatusHistory{
		TenantID: w.tenant, OrderID: w.orderID, StatusFrom: "reserved", StatusTo: "in_lease",
		ChangedBy: &changedBy, ChangedAt: time.Now(),
	}).Error)
	// 属性选项提交人
	require.NoError(t, db.Create(&models.Property{
		TenantID: w.tenant, Name: "品牌3302", PropertyType: "text", Caption: "品牌3302", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.PropertyOption{
		TenantID: w.tenant, PropertyName: "品牌3302", Value: "雅马哈3302", Status: "pending",
		SubmitterID: w.staffSub, MerchantID: w.merchantID, InstrumentID: w.instID,
	}).Error)

	actor := testutil.TestActor{TenantID: w.tenant, OrgID: w.org, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	r := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/merchant/invoices", (&MerchantInvoiceHandler{}).ListApplications)
		r.GET("/merchant/invoices/:id", (&MerchantInvoiceHandler{}).GetApplication)
		r.GET("/merchant/appeals/:id", (&AppealHandler{}).GetAppeal)
		r.GET("/admin/audit-logs", ListAuditLogs)
		r.GET("/instruments/:id/activity-log", GetInstrumentActivityLog)
		r.GET("/properties", (&PropertyHandler{}).ListProperties)
		r.GET("/orders/:order_id/assessment-report", HandleAssessmentReport(db))
	})

	// 发票列表
	code, invResp := doJSON3302(t, r, http.MethodGet, "/merchant/invoices")
	require.Equal(t, http.StatusOK, code, "resp=%v", invResp)
	invRows := rowsFromList3302(t, invResp, "list")
	require.NotEmpty(t, invRows, "invoices=%v", invResp)
	invoiceOrg := invRows[0]["customer_name"] == "发票顾客组织"
	t.Logf("R2_INVOICE_CUSTOMER_ORG=%d", boolToken(invoiceOrg))
	assert.True(t, invoiceOrg, "invoice row=%v", invRows[0])

	// #3302 R2：发票详情 customer_name（staff 受众）
	code, invDetailResp := doJSON3302(t, r, http.MethodGet, "/merchant/invoices/"+invoiceID)
	require.Equal(t, http.StatusOK, code, "resp=%v", invDetailResp)
	invDetailData, _ := invDetailResp["data"].(map[string]interface{})
	invDetailOrg := invDetailData != nil && invDetailData["customer_name"] == "发票顾客组织"
	t.Logf("R2_INVOICE_DETAIL_CUSTOMER_ORG=%d", boolToken(invDetailOrg))
	assert.True(t, invDetailOrg, "invoice detail=%v", invDetailResp)

	// #3302 R2：申诉详情 user_name（staff 受众）
	code, appealDetailResp := doJSON3302(t, r, http.MethodGet, "/merchant/appeals/"+appealID)
	require.Equal(t, http.StatusOK, code, "resp=%v", appealDetailResp)
	appealDetailData, _ := appealDetailResp["data"].(map[string]interface{})
	appealDetailOrg := appealDetailData != nil && appealDetailData["user_name"] == "发票顾客组织"
	t.Logf("R2_APPEAL_DETAIL_CUSTOMER_ORG=%d", boolToken(appealDetailOrg))
	assert.True(t, appealDetailOrg, "appeal detail=%v", appealDetailResp)

	// #3302 R2：定损报告 PDF「用户」列使用组织昵称（ASCII 昵称便于验证解压文本）。
	require.NoError(t, db.Model(&models.TenantUserProfile{}).
		Where("tenant_id = ? AND user_id = ?", w.tenant, w.custID).
		Update("nickname", "ReportOrg3302").Error)
	wPdf := httptest.NewRecorder()
	r.ServeHTTP(wPdf, httptest.NewRequest(http.MethodGet, "/orders/"+w.orderID+"/assessment-report", nil))
	require.Equal(t, http.StatusOK, wPdf.Code, "body=%s", wPdf.Body.String())
	pdfText := decompressPDF3302(wPdf.Body.Bytes())
	reportOrg := bytes.Contains([]byte(pdfText), []byte("ReportOrg3302"))
	t.Logf("R2_ASSESSMENT_REPORT_USER_ORG=%d", boolToken(reportOrg))
	assert.True(t, reportOrg, "report pdf does not contain org nickname (len=%d)", len(pdfText))
	require.NoError(t, db.Model(&models.TenantUserProfile{}).
		Where("tenant_id = ? AND user_id = ?", w.tenant, w.custID).
		Update("nickname", "发票顾客组织").Error)

	// 审计日志
	code, auditResp := doJSON3302(t, r, http.MethodGet, "/admin/audit-logs?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", auditResp)
	auditRows := rowsFromList3302(t, auditResp, "list")
	auditOrg := false
	for _, row := range auditRows {
		if row["actor_name"] == "员工组织昵称" {
			auditOrg = true
		}
	}
	t.Logf("R2_AUDIT_ACTOR_ORG=%d", boolToken(auditOrg))
	assert.True(t, auditOrg, "audit rows=%v", auditRows)

	// 活动日志
	code, actResp := doJSON3302(t, r, http.MethodGet, "/instruments/"+w.instID+"/activity-log")
	require.Equal(t, http.StatusOK, code, "resp=%v", actResp)
	actData, _ := actResp["data"].(map[string]interface{})
	sessions, _ := actData["sessions"].([]interface{})
	activityName := false
	activityNotUUID := false
	for _, s := range sessions {
		sm, _ := s.(map[string]interface{})
		events, _ := sm["events"].([]interface{})
		for _, e := range events {
			em, _ := e.(map[string]interface{})
			if em["operator"] == "员工组织昵称" {
				activityName = true
			}
			if em["operator"] != w.staffID && em["operator"] != w.staffSub {
				activityNotUUID = true
			}
		}
	}
	t.Logf("R2_ACTIVITY_OPERATOR_NAME=%d", boolToken(activityName && activityNotUUID))
	assert.True(t, activityName, "sessions=%v", sessions)
	assert.True(t, activityNotUUID, "sessions=%v", sessions)

	// 属性提交人
	code, propResp := doJSON3302(t, r, http.MethodGet, "/properties")
	require.Equal(t, http.StatusOK, code, "resp=%v", propResp)
	propOrg := false
	if arr, ok := propResp["data"].([]interface{}); ok {
		for _, it := range arr {
			pm, _ := it.(map[string]interface{})
			opts, _ := pm["options"].([]interface{})
			for _, o := range opts {
				om, _ := o.(map[string]interface{})
				if om["value"] == "雅马哈3302" && om["submitter_name"] == "员工组织昵称" {
					propOrg = true
				}
			}
		}
	}
	t.Logf("R2_PROPERTY_SUBMITTER_ORG=%d", boolToken(propOrg))
	assert.True(t, propOrg, "properties resp=%v", propResp)
}

// TestMerchantAdminDisplayName3302：商户列表 admin_name 按商户租户解析组织昵称；并覆盖商户/网点/成员/转出/协议/账单/逾期/仓库展示路径。
func TestMerchantAdminDisplayName3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	seedOrgNick3302(t, w.tenant, w.staffID, "管理员组织昵称")
	seedOrgNick3302(t, w.tenant, w.custID, "顾客组织昵称")

	actor := testutil.TestActor{TenantID: w.tenant, OrgID: w.org, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	// 商户管理员身份（tid == oid）用于 billing/协议/转出/Warehouse 等依赖 merchant_admin 口径的入口。
	merchantActor := testutil.TestActor{TenantID: w.tenant, OrgID: w.tenant, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}

	// 网点 + 成员关系（含负责人组织昵称）
	mgrUID, err := uuid.Parse(w.staffID)
	require.NoError(t, err)
	siteID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: w.tenant, OrgID: w.org, Name: "测试网点3302", Type: "normal", Status: "active",
		ManagerID: &mgrUID,
	}).Error)
	transitSiteID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: transitSiteID, TenantID: w.tenant, OrgID: w.org, Name: "中转网点3302", Type: "transit", Status: "active",
	}).Error)
	testfixtures.SeedTenantFK(t, db, w.tenant)
	require.NoError(t, db.Create(&models.SiteMember{
		TenantID: w.tenant, SiteID: siteID, UserID: w.staffID, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active",
	}).Error)
	testfixtures.SeedTenantFK(t, db, w.tenant)
	require.NoError(t, db.Create(&models.SiteMember{
		TenantID: w.tenant, SiteID: transitSiteID, UserID: w.staffID, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		TenantID: w.org, MerchantID: w.merchantID, UserID: w.staffID, Role: "merchant_admin", Status: "active",
	}).Error)

	// 转出申请（列表 + 详情）；第二条用于验证 site 级列表批量解析（≤1 次租户昵称查询）。
	transferID := uuid.NewString()
	require.NoError(t, db.Create(&models.SiteMemberTransferRequest{
		ID: transferID, TenantID: w.tenant, MerchantID: w.merchantID, MerchantOrgID: w.org,
		SiteID: siteID, SiteOrgID: w.org, UserID: w.staffID, Role: "site_member",
		Roles: []string{"site_member"}, Status: "pending", RequestedBy: w.staffID,
		RequestedByName: "发起人", RequestedAt: time.Now(),
		IdentitySnapshot: []models.MemberIdentity{}, UnbindScope: []string{},
	}).Error)
	transferID2 := uuid.NewString()
	require.NoError(t, db.Create(&models.SiteMemberTransferRequest{
		ID: transferID2, TenantID: w.tenant, MerchantID: w.merchantID, MerchantOrgID: w.org,
		SiteID: siteID, SiteOrgID: w.org, UserID: w.custID, Role: "site_member",
		Roles: []string{"site_member"}, Status: "pending", RequestedBy: w.staffID,
		RequestedByName: "发起人", RequestedAt: time.Now(),
		IdentitySnapshot: []models.MemberIdentity{}, UnbindScope: []string{},
	}).Error)
	// #3302 Bug 1：申请人展示名走解析器——无组织昵称回退个人姓名（不是个人昵称/旧快照），
	// 用户行不可查时才回退创建时快照。
	requesterID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: requesterID, IAMSub: uuid.NewString(), TenantID: w.tenant, OrgID: w.org,
		Username: "requester3302", Name: "申请人个人名", Nickname: "申请人个人昵称",
		Role: "ADMIN", Status: "active",
	}).Error)
	transferID3 := uuid.NewString()
	require.NoError(t, db.Create(&models.SiteMemberTransferRequest{
		ID: transferID3, TenantID: w.tenant, MerchantID: w.merchantID, MerchantOrgID: w.org,
		SiteID: siteID, SiteOrgID: w.org, UserID: requesterID, Role: "site_member",
		Roles: []string{"site_member"}, Status: "pending", RequestedBy: requesterID,
		RequestedByName: "旧快照申请人", RequestedAt: time.Now(),
		IdentitySnapshot: []models.MemberIdentity{}, UnbindScope: []string{},
	}).Error)
	extraTargetID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: extraTargetID, IAMSub: uuid.NewString(), TenantID: w.tenant, OrgID: w.org,
		Username: "transfertarget3302", Name: "目标成员丁", Role: "STAFF", Status: "active",
	}).Error)
	transferID4 := uuid.NewString()
	require.NoError(t, db.Create(&models.SiteMemberTransferRequest{
		ID: transferID4, TenantID: w.tenant, MerchantID: w.merchantID, MerchantOrgID: w.org,
		SiteID: siteID, SiteOrgID: w.org, UserID: extraTargetID, Role: "site_member",
		Roles: []string{"site_member"}, Status: "pending", RequestedBy: uuid.NewString(),
		RequestedByName: "历史快照申请人", RequestedAt: time.Now(),
		IdentitySnapshot: []models.MemberIdentity{}, UnbindScope: []string{},
	}).Error)

	// 待审协议（列表 customer_name）
	now := time.Now()
	require.NoError(t, db.Create(&models.OrderAgreement{
		ID: uuid.NewString(), OrderID: w.orderID, TenantID: w.tenant,
		TemplateID: uuid.NewString(), TemplateVersion: 1,
		Status:     models.AgreementStatusPendingReview,
		UploadedAt: &now, CreatedAt: now, UpdatedAt: now,
	}).Error)

	// 账单/仓库：订单状态改为 paid（非 reserved/cancelled）；另建 expired 订单验证逾期列表。
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", w.orderID).
		Update("status", models.OrderStatusPaid).Error)
	overdueOrderID := uuid.NewString()
	start, end := "2026-11-01", "2026-11-30"
	require.NoError(t, db.Create(&models.Order{
		ID: overdueOrderID, TenantID: w.tenant, OrgID: w.org, UserID: w.custID, InstrumentID: w.instID,
		Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
		CashPaid: models.FromYuan(500), Status: models.OrderStatusExpired,
		OrderNo: "YL3302-OVD-" + overdueOrderID[:6], StartDate: &start, EndDate: &end,
	}).Error)

	r := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/merchants", (&MerchantHandler{}).ListMerchants)
		r.GET("/site-tree", (&SiteHandler{}).GetSiteTree)
		r.GET("/sites/:id", (&SiteHandler{}).GetSiteDetail)
		r.GET("/sites/:id/members", (&SiteMemberHandler{}).ListMembers)
		r.GET("/merchants/:id/members", (&MerchantMemberHandler{}).ListMembers)
		r.GET("/transit-sites/:id/members", ListTransitSiteMembers)
	})
	rMerchant := actorRouter3302(merchantActor, func(r *gin.Engine) {
		r.GET("/admin/member-transfer-requests", ListMerchantTransferRequests)
		r.GET("/admin/member-transfer-requests/:id", GetMerchantTransferRequest)
		r.GET("/agreements/pending-review", ListPendingAgreementReviews)
		r.GET("/admin/billing/report", GetBillingReport)
		r.GET("/overdue-leases", GetOverdueLeases)
		r.GET("/warehouse/orders", NewWarehouseHandler().ListOrders)
		r.GET("/sites/:id/transfer-requests", ListSiteTransferRequests)
	})

	code, resp := doJSON3302(t, r, http.MethodGet, "/merchants?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows := rowsFromList3302(t, resp, "list")
	row := findRow3302(rows, "id", w.merchantID)
	require.NotNil(t, row, "merchant missing resp=%v", resp)
	adminOrg := row["admin_name"] == "管理员组织昵称"
	t.Logf("R2_MERCHANT_ADMIN_ORG=%d", boolToken(adminOrg))
	assert.True(t, adminOrg, "admin_name=%v", row["admin_name"])

	// 网点详情/树负责人 display_name
	code, siteDetailResp := doJSON3302(t, r, http.MethodGet, "/sites/"+siteID)
	require.Equal(t, http.StatusOK, code, "resp=%v", siteDetailResp)
	siteDetailData, _ := siteDetailResp["data"].(map[string]interface{})
	var siteMgr map[string]interface{}
	if siteDetailData != nil {
		siteMgr, _ = siteDetailData["manager"].(map[string]interface{})
	}
	siteMgrOrg := siteMgr != nil && siteMgr["display_name"] == "管理员组织昵称"
	t.Logf("R2_SITE_DETAIL_MANAGER_ORG=%d", boolToken(siteMgrOrg))
	assert.True(t, siteMgrOrg, "site detail manager=%v", siteMgr)

	code, siteTreeResp := doJSON3302(t, r, http.MethodGet, "/site-tree")
	require.Equal(t, http.StatusOK, code, "resp=%v", siteTreeResp)
	treeRows := rowsFromList3302(t, siteTreeResp, "list")
	treeRow := findRow3302(treeRows, "id", siteID)
	require.NotNil(t, treeRow, "site tree missing site resp=%v", siteTreeResp)
	treeMgr, _ := treeRow["manager"].(map[string]interface{})
	treeMgrOrg := treeMgr != nil && treeMgr["display_name"] == "管理员组织昵称"
	t.Logf("R2_SITE_TREE_MANAGER_ORG=%d", boolToken(treeMgrOrg))
	assert.True(t, treeMgrOrg, "site tree manager=%v", treeMgr)

	// 网点成员/商户成员/中转网点成员 user_name
	code, siteMembersResp := doJSON3302(t, r, http.MethodGet, "/sites/"+siteID+"/members?page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", siteMembersResp)
	siteMemberRows := rowsFromList3302(t, siteMembersResp, "list")
	siteMemberRow := findRow3302(siteMemberRows, "user_id", w.staffID)
	require.NotNil(t, siteMemberRow, "site member missing resp=%v", siteMembersResp)
	siteMemberOrg := siteMemberRow["user_name"] == "管理员组织昵称"
	t.Logf("R2_SITE_MEMBER_ORG=%d", boolToken(siteMemberOrg))
	assert.True(t, siteMemberOrg, "site member row=%v", siteMemberRow)

	code, merchMembersResp := doJSON3302(t, r, http.MethodGet, "/merchants/"+w.merchantID+"/members?include=all&page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", merchMembersResp)
	merchMemberRows := rowsFromList3302(t, merchMembersResp, "list")
	merchMemberRow := findRow3302(merchMemberRows, "user_id", w.staffID)
	require.NotNil(t, merchMemberRow, "merchant member missing resp=%v", merchMembersResp)
	merchMemberOrg := merchMemberRow["user_name"] == "管理员组织昵称"
	t.Logf("R2_MERCHANT_MEMBER_ORG=%d", boolToken(merchMemberOrg))
	assert.True(t, merchMemberOrg, "merchant member row=%v", merchMemberRow)

	code, transitResp := doJSON3302(t, r, http.MethodGet, "/transit-sites/"+transitSiteID+"/members?page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", transitResp)
	transitRows := rowsFromList3302(t, transitResp, "list")
	transitRow := findRow3302(transitRows, "user_id", w.staffID)
	require.NotNil(t, transitRow, "transit member missing resp=%v", transitResp)
	transitOrg := transitRow["user_name"] == "管理员组织昵称"
	t.Logf("R2_TRANSIT_MEMBER_ORG=%d", boolToken(transitOrg))
	assert.True(t, transitOrg, "transit member row=%v", transitRow)

	// 成员转出申请列表/详情 user_name
	code, transfersResp := doJSON3302(t, rMerchant, http.MethodGet, "/admin/member-transfer-requests?page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", transfersResp)
	transferRows := rowsFromList3302(t, transfersResp, "list")
	transferRow := findRow3302(transferRows, "id", transferID)
	require.NotNil(t, transferRow, "transfer missing resp=%v", transfersResp)
	transferOrg := transferRow["user_name"] == "管理员组织昵称"
	t.Logf("R2_TRANSFER_LIST_USER_ORG=%d", boolToken(transferOrg))
	assert.True(t, transferOrg, "transfer row=%v", transferRow)
	// Bug 1：申请人 requested_by_name 走解析器（组织昵称），不是创建时快照"发起人"。
	transferReqOrg := transferRow["requested_by_name"] == "管理员组织昵称"
	assert.True(t, transferReqOrg, "transfer requested_by_name=%v", transferRow["requested_by_name"])
	rowReqFallback := findRow3302(transferRows, "id", transferID3)
	require.NotNil(t, rowReqFallback, "transfer3 missing resp=%v", transfersResp)
	transferReqFallback := rowReqFallback["requested_by_name"] == "申请人个人名" &&
		rowReqFallback["requested_by_name"] != "申请人个人昵称" &&
		rowReqFallback["requested_by_name"] != "旧快照申请人"
	assert.True(t, transferReqFallback, "transfer3 requested_by_name=%v", rowReqFallback["requested_by_name"])
	rowReqSnapshot := findRow3302(transferRows, "id", transferID4)
	require.NotNil(t, rowReqSnapshot, "transfer4 missing resp=%v", transfersResp)
	transferReqSnapshot := rowReqSnapshot["requested_by_name"] == "历史快照申请人"
	assert.True(t, transferReqSnapshot, "transfer4 requested_by_name=%v", rowReqSnapshot["requested_by_name"])

	code, transferDetailResp := doJSON3302(t, rMerchant, http.MethodGet, "/admin/member-transfer-requests/"+transferID)
	require.Equal(t, http.StatusOK, code, "resp=%v", transferDetailResp)
	transferDetailData, _ := transferDetailResp["data"].(map[string]interface{})
	transferDetailOrg := transferDetailData != nil && transferDetailData["user_name"] == "管理员组织昵称"
	t.Logf("R2_TRANSFER_DETAIL_USER_ORG=%d", boolToken(transferDetailOrg))
	assert.True(t, transferDetailOrg, "transfer detail=%v", transferDetailResp)
	assert.True(t, transferDetailData != nil && transferDetailData["requested_by_name"] == "管理员组织昵称",
		"transfer detail requested_by_name=%v", transferDetailResp)

	// #3302 Bug 2 / Bug 5：网点侧转出申请列表（GET /api/sites/:id/transfer-requests）
	// user_name 走组织昵称，且两条不同申请人仅触发 ≤1 次 LoadTenantNicknames（无 N+1）。
	siteNickQueries := countTenantNicknameQueries3302(t)
	codeSiteTransfers, siteTransfersResp := doJSON3302(t, rMerchant, http.MethodGet, "/sites/"+siteID+"/transfer-requests?page=1&page_size=20")
	require.Equal(t, http.StatusOK, codeSiteTransfers, "resp=%v", siteTransfersResp)
	siteTransferRows := rowsFromList3302(t, siteTransfersResp, "list")
	stRow1 := findRow3302(siteTransferRows, "id", transferID)
	stRow2 := findRow3302(siteTransferRows, "id", transferID2)
	require.NotNil(t, stRow1, "site transfer 1 missing resp=%v", siteTransfersResp)
	require.NotNil(t, stRow2, "site transfer 2 missing resp=%v", siteTransfersResp)
	siteTransferOrg := stRow1["user_name"] == "管理员组织昵称" && stRow2["user_name"] == "顾客组织昵称"
	t.Logf("R2_SITE_TRANSFER_LIST_USER_ORG=%d", boolToken(siteTransferOrg))
	assert.True(t, siteTransferOrg, "row1=%v row2=%v", stRow1["user_name"], stRow2["user_name"])
	siteReqOrg := stRow1["requested_by_name"] == "管理员组织昵称" &&
		stRow2["requested_by_name"] == "管理员组织昵称"
	assert.True(t, siteReqOrg, "site transfer requested_by_name row1=%v row2=%v",
		stRow1["requested_by_name"], stRow2["requested_by_name"])
	t.Logf("R2_SITE_TRANSFER_NICK_QUERIES=%d", atomic.LoadInt64(siteNickQueries))
	assert.LessOrEqual(t, atomic.LoadInt64(siteNickQueries), int64(1),
		"site transfer list tenant nickname queries must be batched per tenant")

	// 待审协议列表 customer_name
	code, agreementsResp := doJSON3302(t, rMerchant, http.MethodGet, "/agreements/pending-review?page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", agreementsResp)
	agreementRows := rowsFromList3302(t, agreementsResp, "list")
	agreementRow := findRow3302(agreementRows, "order_id", w.orderID)
	require.NotNil(t, agreementRow, "agreement missing resp=%v", agreementsResp)
	agreementOrg := agreementRow["customer_name"] == "顾客组织昵称"
	t.Logf("R2_AGREEMENT_CUSTOMER_ORG=%d", boolToken(agreementOrg))
	assert.True(t, agreementOrg, "agreement row=%v", agreementRow)

	// 账单报表 JSON + CSV 导出 user_name
	code, billingResp := doJSON3302(t, rMerchant, http.MethodGet, "/admin/billing/report?page=1&page_size=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", billingResp)
	billRows := rowsFromList3302(t, billingResp, "list")
	billRow := findRow3302(billRows, "order_id", w.orderID)
	require.NotNil(t, billRow, "billing missing order resp=%v", billingResp)
	billingOrg := billRow["user_name"] == "顾客组织昵称"
	t.Logf("R2_BILLING_CUSTOMER_ORG=%d", boolToken(billingOrg))
	assert.True(t, billingOrg, "billing row=%v", billRow)

	wCSV := httptest.NewRecorder()
	rMerchant.ServeHTTP(wCSV, httptest.NewRequest(http.MethodGet, "/admin/billing/report?format=csv", nil))
	require.Equal(t, http.StatusOK, wCSV.Code, "body=%s", wCSV.Body.String())
	billingCSVOrg := bytes.Contains(wCSV.Body.Bytes(), []byte("顾客组织昵称"))
	t.Logf("R2_BILLING_CSV_CUSTOMER_ORG=%d", boolToken(billingCSVOrg))
	assert.True(t, billingCSVOrg, "billing csv=%s", wCSV.Body.String())

	// #3302 Bug 3：system_admin 跨租户账单——同一用户在不同租户各有组织昵称时按
	// （订单租户, 用户）解析，不得按 UserID 扁平缓存互相覆盖（串号）。
	tenantB := uuid.NewString()
	orgB := uuid.NewString()
	instB := uuid.NewString()
	orderB := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantB)
	require.NoError(t, db.Create(&models.Instrument{
		ID: instB, TenantID: tenantB, OrgID: &orgB, SN: "SN-3302-BILL-B", StockStatus: "available",
	}).Error)
	startB, endB := "2026-12-01", "2026-12-31"
	require.NoError(t, db.Create(&models.Order{
		ID: orderB, TenantID: tenantB, OrgID: orgB, UserID: w.custID, InstrumentID: instB,
		Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
		CashPaid: models.FromYuan(500), Status: models.OrderStatusPaid,
		OrderNo: "YL3302-BILL-B-" + orderB[:6], StartDate: &startB, EndDate: &endB,
	}).Error)
	seedOrgNick3302(t, tenantB, w.custID, "乙店顾客组织昵称")
	sysAdmin := testutil.TestActor{OrgID: orgB, UserID: "sysadmin-3302", Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	rSys := actorRouter3302(sysAdmin, func(r *gin.Engine) {
		r.GET("/admin/billing/report", GetBillingReport)
	})
	codeSys, sysResp := doJSON3302(t, rSys, http.MethodGet, "/admin/billing/report?page=1&page_size=50")
	require.Equal(t, http.StatusOK, codeSys, "resp=%v", sysResp)
	sysRows := rowsFromList3302(t, sysResp, "list")
	billRowA := findRow3302(sysRows, "order_id", w.orderID)
	billRowB := findRow3302(sysRows, "order_id", orderB)
	require.NotNil(t, billRowA, "billing A missing resp=%v", sysResp)
	require.NotNil(t, billRowB, "billing B missing resp=%v", sysResp)
	billingCrossTenant := billRowA["user_name"] == "顾客组织昵称" &&
		billRowB["user_name"] == "乙店顾客组织昵称" &&
		billRowA["user_name"] != billRowB["user_name"]
	assert.True(t, billingCrossTenant, "billing cross-tenant A=%v B=%v",
		billRowA["user_name"], billRowB["user_name"])

	// 逾期租约列表 user_name
	code, overdueResp := doJSON3302(t, rMerchant, http.MethodGet, "/overdue-leases?page=1&page_size=10")
	require.Equal(t, http.StatusOK, code, "resp=%v", overdueResp)
	overdueRows := rowsFromList3302(t, overdueResp, "list")
	overdueRow := findRow3302(overdueRows, "order_id", overdueOrderID)
	require.NotNil(t, overdueRow, "overdue missing resp=%v", overdueResp)
	overdueOrg := overdueRow["user_name"] == "顾客组织昵称"
	t.Logf("R2_OVERDUE_CUSTOMER_ORG=%d", boolToken(overdueOrg))
	assert.True(t, overdueOrg, "overdue row=%v", overdueRow)

	// 仓库订单列表 user_name
	code, warehouseResp := doJSON3302(t, rMerchant, http.MethodGet, "/warehouse/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", warehouseResp)
	warehouseRows := rowsFromList3302(t, warehouseResp, "list")
	warehouseRow := findRow3302(warehouseRows, "id", w.orderID)
	require.NotNil(t, warehouseRow, "warehouse missing order resp=%v", warehouseResp)
	warehouseOrg := warehouseRow["user_name"] == "顾客组织昵称"
	t.Logf("R2_WAREHOUSE_CUSTOMER_ORG=%d", boolToken(warehouseOrg))
	assert.True(t, warehouseOrg, "warehouse row=%v", warehouseRow)
}

// countTenantNicknameQueries3302 统计本次测试窗口内 LoadTenantNicknames 触发的查询次数，
// 用于断言列表批量解析不随行数线性增长（每租户最多一次）。
func countTenantNicknameQueries3302(t *testing.T) *int64 {
	t.Helper()
	db := database.GetDB()
	name := "count_tup_3302_" + uuid.NewString()
	var n int64
	db.Callback().Query().Before("gorm:query").Register(name, func(tx *gorm.DB) {
		if _, ok := tx.Statement.Dest.(*[]models.TenantUserProfile); ok {
			atomic.AddInt64(&n, 1)
		}
	})
	t.Cleanup(func() { db.Callback().Query().Remove(name) })
	return &n
}

// decompressPDF3302 解压 PDF 的 FlateDecode stream 并拼接为文本，供内容断言。
func decompressPDF3302(data []byte) string {
	var out bytes.Buffer
	rest := data
	for {
		idx := bytes.Index(rest, []byte("stream"))
		if idx < 0 {
			break
		}
		start := idx + len("stream")
		if start < len(rest) && rest[start] == '\r' {
			start++
		}
		if start < len(rest) && rest[start] == '\n' {
			start++
		}
		end := bytes.Index(rest[start:], []byte("endstream"))
		if end < 0 {
			break
		}
		chunk := bytes.TrimRight(rest[start:start+end], "\r\n")
		if zr, err := zlib.NewReader(bytes.NewReader(chunk)); err == nil {
			if b, rerr := io.ReadAll(zr); rerr == nil {
				out.Write(b)
			}
			_ = zr.Close()
		} else {
			out.Write(chunk)
		}
		rest = rest[start+end+len("endstream"):]
	}
	return out.String()
}
