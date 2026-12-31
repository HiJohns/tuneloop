package handlers

// #3302 R2：订单 / 维修 / 发票 / 审计 / 活动日志 / 属性提交人 / 商户管理员工作场景展示名（真实 PG + 生产 handler）。

import (
	"net/http"
	"net/http/httptest"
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
	require.NoError(t, db.Create(&models.RepairRecord{
		InstrumentID: w.instID, WorkerID: w.staffSub, Comment: "已检修", Photos: "[]",
	}).Error)
	technicianID := w.staffID
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: uuid.NewString(), TenantID: w.tenant, UserID: w.custSub, Type: "service",
		Status: models.RepairReqStatusPendingQuote, TechnicianID: &technicianID,
		Description: "维修服务", ReturnAddress: "测试地址",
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
}

// TestInvoiceAuditActivityProperty3302：发票顾客名、审计 actor_name 回填、活动日志操作人、属性提交人。
func TestInvoiceAuditActivityProperty3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	seedOrgNick3302(t, w.tenant, w.custID, "发票顾客组织")
	seedOrgNick3302(t, w.tenant, w.staffID, "员工组织昵称")

	// 发票申请
	require.NoError(t, db.Create(&models.InvoiceApplication{
		UserID: w.custID, TenantID: w.tenant, Status: "pending", InvoiceType: "普通",
		Title: "个人", TotalAmount: models.FromYuan(100), OrderCount: 1,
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
		r.GET("/admin/audit-logs", ListAuditLogs)
		r.GET("/instruments/:id/activity-log", GetInstrumentActivityLog)
		r.GET("/properties", (&PropertyHandler{}).ListProperties)
	})

	// 发票列表
	code, invResp := doJSON3302(t, r, http.MethodGet, "/merchant/invoices")
	require.Equal(t, http.StatusOK, code, "resp=%v", invResp)
	invRows := rowsFromList3302(t, invResp, "list")
	require.NotEmpty(t, invRows, "invoices=%v", invResp)
	invoiceOrg := invRows[0]["customer_name"] == "发票顾客组织"
	t.Logf("R2_INVOICE_CUSTOMER_ORG=%d", boolToken(invoiceOrg))
	assert.True(t, invoiceOrg, "invoice row=%v", invRows[0])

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

// TestMerchantAdminDisplayName3302：商户列表 admin_name 按商户租户解析组织昵称。
func TestMerchantAdminDisplayName3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	seedOrgNick3302(t, w.tenant, w.staffID, "管理员组织昵称")

	actor := testutil.TestActor{TenantID: w.tenant, OrgID: w.org, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	r := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/merchants", (&MerchantHandler{}).ListMerchants)
	})
	code, resp := doJSON3302(t, r, http.MethodGet, "/merchants?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows := rowsFromList3302(t, resp, "list")
	row := findRow3302(rows, "id", w.merchantID)
	require.NotNil(t, row, "merchant missing resp=%v", resp)
	adminOrg := row["admin_name"] == "管理员组织昵称"
	t.Logf("R2_MERCHANT_ADMIN_ORG=%d", boolToken(adminOrg))
	assert.True(t, adminOrg, "admin_name=%v", row["admin_name"])
}
