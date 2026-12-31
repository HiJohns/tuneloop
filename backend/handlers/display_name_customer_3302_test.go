package handlers

// #3302 R3：受众负例（未设组织昵称回退个人姓名 / 顾客场合个人昵称 / 多租户隔离）。

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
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

// TestNoOrgNicknameFallback3302：工作场合未设组织昵称 → 个人姓名，绝不回退个人昵称。
func TestNoOrgNicknameFallback3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	actor := testutil.TestActor{TenantID: w.tenant, OrgID: w.org, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	r := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/merchant/orders", ListMerchantOrders)
	})
	code, resp := doJSON3302(t, r, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows := rowsFromList3302(t, resp, "list")
	row := findRow3302(rows, "id", w.orderID)
	require.NotNil(t, row, "order missing resp=%v", resp)
	nameIsPersonal := row["user_name"] == "顾客个人名"
	t.Logf("R3_NO_ORG_NICKNAME_IS_PERSONAL_NAME=%d", boolToken(nameIsPersonal))
	assert.True(t, nameIsPersonal, "user_name=%v (want personal name)", row["user_name"])
	notPersonalNick := row["user_name"] != "顾客个人昵称"
	t.Logf("R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME=%d", boolToken(notPersonalNick))
	assert.True(t, notPersonalNick, "user_name=%v leaked personal nickname", row["user_name"])

	// #3302 R3：技师管理端列表在无组织昵称时同样回退个人姓名（不是个人昵称）。
	db := database.GetDB()
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: w.staffID, TenantID: w.tenant, Status: "active",
	}).Error)
	rTech := actorRouter3302(actor, func(r *gin.Engine) {
		r.GET("/technician-profiles", (&TechnicianProfileHandler{}).List)
	})
	codeTech, techResp := doJSON3302(t, rTech, http.MethodGet, "/technician-profiles?page=1&page_size=20")
	require.Equal(t, http.StatusOK, codeTech, "resp=%v", techResp)
	techRows := rowsFromList3302(t, techResp, "list")
	techRow := findRow3302(techRows, "user_id", w.staffID)
	require.NotNil(t, techRow, "technician row missing resp=%v", techResp)
	techFallback := techRow["name"] == "员工个人名" && techRow["name"] != "员工个人昵称"
	t.Logf("R3_NO_ORG_NICKNAME_TECH_PERSONAL_NAME=%d", boolToken(techFallback))
	assert.True(t, techFallback, "technician row=%v", techRow)

	// #3302 D5：装载组织昵称失败 → 显式 WARN + 回退个人姓名（不得空串/不得 500）。
	seedOrgNick3302(t, w.tenant, w.custID, "顾客组织昵称")
	failTenantNicknameQueries3302(t)
	codeFail, failResp := doJSON3302(t, r, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, codeFail, "resp=%v", failResp)
	failRows := rowsFromList3302(t, failResp, "list")
	failRow := findRow3302(failRows, "id", w.orderID)
	require.NotNil(t, failRow, "order missing resp=%v", failResp)
	failureFallback := failRow["user_name"] == "顾客个人名" && failRow["user_name"] != ""
	t.Logf("R3_DISPLAY_LOAD_FAILURE_FALLBACK=%d", boolToken(failureFallback))
	assert.True(t, failureFallback, "fallback user_name=%v", failRow["user_name"])
}

// TestCustomerAudienceNegative3302：顾客场合三入口一律个人昵称，即使商户设了组织昵称。
func TestCustomerAudienceNegative3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	seedOrgNick3302(t, w.tenant, w.custID, "顾客组织昵称")
	seedOrgNick3302(t, w.tenant, w.staffID, "员工组织昵称")

	changedBy := w.staffID
	require.NoError(t, db.Create(&models.OrderStatusHistory{
		TenantID: w.tenant, OrderID: w.orderID, StatusFrom: "reserved", StatusTo: "in_lease",
		ChangedBy: &changedBy, ChangedAt: time.Now(),
	}).Error)

	// 申诉（damage report → order → customer）
	appealReason := "测试申诉"
	damageID := uuid.NewString()
	require.NoError(t, db.Create(&models.DamageReport{
		ID: damageID, TenantID: w.tenant, OrgID: w.org, LeaseID: w.orderID,
		InstrumentID: w.instID, UserID: w.custID, Status: "pending",
	}).Error)
	zeroUUID := "00000000-0000-0000-0000-000000000000"
	custID := w.custID
	require.NoError(t, db.Create(&models.Appeal{
		ID: uuid.NewString(), TenantID: w.tenant, OrgID: w.org, SiteID: zeroUUID,
		ObjectType: "order", ObjectID: zeroUUID, AppellantID: zeroUUID,
		DamageReportID: &damageID, UserID: &custID, AppealReason: &appealReason,
		Status: "pending", SubmittedAt: time.Now(),
	}).Error)

	// 维修服务（技师在商户内设了组织昵称，顾客侧仍显示个人昵称）
	technicianID := w.staffID
	repairID := uuid.NewString()
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: repairID, TenantID: w.tenant, UserID: w.custSub, Type: "service",
		Status: models.RepairReqStatusPendingQuote, TechnicianID: &technicianID,
		Description: "维修服务", ReturnAddress: "测试地址",
	}).Error)

	// 顾客公开技师列表/详情（PublicList/PublicGet）同样属顾客受众：即使设了组织昵称也回个人昵称。
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: w.staffID, TenantID: w.tenant, Status: "active",
	}).Error)

	customer := testutil.TestActor{UserID: w.custSub, Role: "USER"}
	r := actorRouter3302(customer, func(r *gin.Engine) {
		r.GET("/orders/:id/logs", GetOrderLogs)
		r.GET("/user/appeals", (&AppealHandler{}).ListAppeals)
		r.GET("/user/repair-services/:id", (&RepairServiceHandler{}).Get)
		r.GET("/common/repair-technicians", (&TechnicianProfileHandler{}).PublicList)
		r.GET("/common/repair-technicians/:id", (&TechnicianProfileHandler{}).PublicGet)
	})

	// 1) 顾客订单日志
	code, logResp := doJSON3302(t, r, http.MethodGet, "/orders/"+w.orderID+"/logs")
	require.Equal(t, http.StatusOK, code, "resp=%v", logResp)
	logData, _ := logResp["data"].(map[string]interface{})
	logs, _ := logData["logs"].([]interface{})
	logPersonal := false
	for _, it := range logs {
		if m, ok := it.(map[string]interface{}); ok && m["operator"] == "员工个人昵称" {
			logPersonal = true
		}
	}
	t.Logf("R3_CUSTOMER_ORDER_LOG_IS_PERSONAL_NICKNAME=%d", boolToken(logPersonal))
	assert.True(t, logPersonal, "logs=%v (want operator=员工个人昵称)", logs)
	logBody := strings.TrimSpace(toString3302(logResp))
	neverOrg := !strings.Contains(logBody, "顾客组织昵称") && !strings.Contains(logBody, "员工组织昵称")
	t.Logf("R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME=%d", boolToken(neverOrg))
	assert.True(t, neverOrg, "customer logs leaked org nickname: %s", logBody)

	// 2) 顾客申诉列表
	code, appealResp := doJSON3302(t, r, http.MethodGet, "/user/appeals")
	require.Equal(t, http.StatusOK, code, "resp=%v", appealResp)
	appealRows := rowsFromList3302(t, appealResp, "list")
	require.NotEmpty(t, appealRows, "appeals=%v", appealResp)
	appealPersonal := appealRows[0]["user_name"] == "顾客个人昵称"
	t.Logf("R3_CUSTOMER_APPEAL_IS_PERSONAL_NICKNAME=%d", boolToken(appealPersonal))
	assert.True(t, appealPersonal, "appeal row=%v (want 顾客个人昵称)", appealRows[0])

	// 3) 顾客维修服务详情（技师名）
	code, svcResp := doJSON3302(t, r, http.MethodGet, "/user/repair-services/"+repairID)
	require.Equal(t, http.StatusOK, code, "resp=%v", svcResp)
	svcData, _ := svcResp["data"].(map[string]interface{})
	tech, _ := svcData["technician"].(map[string]interface{})
	techPersonal := tech != nil && tech["name"] == "员工个人昵称"
	t.Logf("R3_CUSTOMER_REPAIR_TECH_IS_PERSONAL_NICKNAME=%d", boolToken(techPersonal))
	assert.True(t, techPersonal, "technician=%v resp=%v", tech, svcResp)
	svcBody := strings.TrimSpace(toString3302(svcResp))
	assert.NotContains(t, svcBody, "员工组织昵称", "customer service detail leaked org nickname")

	// 额外负例：顾客申诉响应也不得出现组织昵称
	assert.NotContains(t, strings.TrimSpace(toString3302(appealResp)), "顾客组织昵称")

	// 4) 顾客公开技师列表/详情：个人昵称，不泄漏员工组织昵称
	codePubList, pubListResp := doJSON3302(t, r, http.MethodGet, "/common/repair-technicians")
	require.Equal(t, http.StatusOK, codePubList, "resp=%v", pubListResp)
	pubRows := rowsFromList3302(t, pubListResp, "list")
	pubRow := findRow3302(pubRows, "technician_id", w.staffID)
	require.NotNil(t, pubRow, "public technician missing resp=%v", pubListResp)
	pubListPersonal := pubRow["name"] == "员工个人昵称"
	t.Logf("R3_CUSTOMER_PUBLIC_TECH_LIST_IS_PERSONAL_NICKNAME=%d", boolToken(pubListPersonal))
	assert.True(t, pubListPersonal, "public list row=%v", pubRow)
	pubListBody := toString3302(pubListResp)
	assert.NotContains(t, pubListBody, "员工组织昵称", "customer public list leaked org nickname")

	codePubGet, pubGetResp := doJSON3302(t, r, http.MethodGet, "/common/repair-technicians/"+w.staffID)
	require.Equal(t, http.StatusOK, codePubGet, "resp=%v", pubGetResp)
	pubGetData, _ := pubGetResp["data"].(map[string]interface{})
	pubGetPersonal := pubGetData != nil && pubGetData["name"] == "员工个人昵称"
	t.Logf("R3_CUSTOMER_PUBLIC_TECH_DETAIL_IS_PERSONAL_NICKNAME=%d", boolToken(pubGetPersonal))
	assert.True(t, pubGetPersonal, "public detail=%v", pubGetResp)
	assert.NotContains(t, toString3302(pubGetResp), "员工组织昵称", "customer public detail leaked org nickname")
}

// TestTenantIsolation3302：同一用户在不同租户的组织昵称互不串号。
func TestTenantIsolation3302(t *testing.T) {
	w := newDisplayWorld3302(t)
	db := database.GetDB()
	tenantB := uuid.NewString()
	orgB := uuid.NewString()
	instB := uuid.NewString()
	orderB := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantB)
	require.NoError(t, db.Create(&models.Instrument{
		ID: instB, TenantID: tenantB, OrgID: &orgB, SN: "SN-3302-B", StockStatus: "available",
	}).Error)
	start, end := "2026-12-01", "2026-12-31"
	require.NoError(t, db.Create(&models.Order{
		ID: orderB, TenantID: tenantB, OrgID: orgB, UserID: w.custID, InstrumentID: instB,
		Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
		CashPaid: models.FromYuan(500), Status: models.OrderStatusReserved,
		OrderNo: "YL3302-B-" + orderB[:6], StartDate: &start, EndDate: &end,
	}).Error)
	seedOrgNick3302(t, w.tenant, w.custID, "甲店组织昵称")
	seedOrgNick3302(t, tenantB, w.custID, "乙店组织昵称")

	actorA := testutil.TestActor{TenantID: w.tenant, OrgID: w.tenant, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	actorB := testutil.TestActor{TenantID: tenantB, OrgID: tenantB, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	rA := actorRouter3302(actorA, func(r *gin.Engine) { r.GET("/merchant/orders", ListMerchantOrders) })
	rB := actorRouter3302(actorB, func(r *gin.Engine) { r.GET("/merchant/orders", ListMerchantOrders) })

	codeA, respA := doJSON3302(t, rA, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, codeA, "respA=%v", respA)
	rowA := findRow3302(rowsFromList3302(t, respA, "list"), "id", w.orderID)
	require.NotNil(t, rowA, "orderA missing respA=%v", respA)
	codeB, respB := doJSON3302(t, rB, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, codeB, "respB=%v", respB)
	rowB := findRow3302(rowsFromList3302(t, respB, "list"), "id", orderB)
	require.NotNil(t, rowB, "orderB missing respB=%v", respB)

	isolated := rowA["user_name"] == "甲店组织昵称" && rowB["user_name"] == "乙店组织昵称" &&
		rowA["user_name"] != "乙店组织昵称" && rowB["user_name"] != "甲店组织昵称"
	t.Logf("R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B=%d", boolToken(isolated))
	assert.True(t, isolated, "A=%v B=%v", rowA["user_name"], rowB["user_name"])
}

func toString3302(v interface{}) string {
	b, err := json.Marshal(v)
	if err != nil {
		return ""
	}
	return string(b)
}

// failTenantNicknameQueries3302 注入 LoadTenantNicknames 查询错误，验证 D5 回退路径。
func failTenantNicknameQueries3302(t *testing.T) {
	t.Helper()
	db := database.GetDB()
	name := "fail_tup_3302_" + uuid.NewString()
	db.Callback().Query().Before("gorm:query").Register(name, func(tx *gorm.DB) {
		if _, ok := tx.Statement.Dest.(*[]models.TenantUserProfile); ok {
			tx.AddError(errors.New("injected tenant nickname load failure"))
		}
	})
	t.Cleanup(func() { db.Callback().Query().Remove(name) })
}
