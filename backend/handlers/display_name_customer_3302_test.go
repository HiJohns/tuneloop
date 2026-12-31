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
	db := database.GetDB()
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

	// #3302 Bug 4：买家全列加载失败（注入）→ 显式 WARN + 最小列(id,name)回退，
	// 返回非空个人姓名，不得返回空串，也不得回退 username/email/phone 自写链。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", w.custID).Updates(map[string]interface{}{
		"username": "buyer_user_3302",
		"email":    "buyer3302@example.com",
		"phone":    "13933029901",
	}).Error)
	failBuyerName := "fail_buyer_3302_" + uuid.NewString()
	db.Callback().Query().Before("gorm:query").Register(failBuyerName, func(tx *gorm.DB) {
		if _, ok := tx.Statement.Dest.(*[]models.User); ok &&
			strings.Contains(strings.Join(tx.Statement.Selects, ","), "nickname") {
			tx.AddError(errors.New("injected buyer full-column load failure"))
		}
	})
	codeBuyerFail, buyerFailResp := doJSON3302(t, r, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	db.Callback().Query().Remove(failBuyerName)
	require.Equal(t, http.StatusOK, codeBuyerFail, "resp=%v", buyerFailResp)
	buyerFailRows := rowsFromList3302(t, buyerFailResp, "list")
	buyerFailRow := findRow3302(buyerFailRows, "id", w.orderID)
	require.NotNil(t, buyerFailRow, "order missing resp=%v", buyerFailResp)
	buyerFallback := buyerFailRow["user_name"] == "顾客个人名" &&
		buyerFailRow["user_name"] != "buyer_user_3302" &&
		buyerFailRow["user_name"] != "buyer3302@example.com" &&
		buyerFailRow["user_name"] != "13933029901"
	t.Logf("R3_BUYER_QUERY_FAILURE_PERSONAL_NAME=%d", boolToken(buyerFallback))
	assert.True(t, buyerFallback, "user_name=%v (want non-empty personal name)", buyerFailRow["user_name"])

	// #3302 R3：技师管理端列表在无组织昵称时同样回退个人姓名（不是个人昵称）。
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

	// #3302 Bug 4：顾客推荐列表（GET /api/users/me/referrals）按顾客口径解析被推荐人展示名
	// （有个人昵称→个人昵称，无昵称→个人姓名），且不展示组织昵称。
	refereeNick := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: w.tenant, OrgID: w.org,
		Username: "refnick3302", Name: "被推荐人个人名", Nickname: "被推荐人个人昵称",
		Role: "USER", Status: "active",
	}
	require.NoError(t, db.Create(&refereeNick).Error)
	refereeNoNick := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: w.tenant, OrgID: w.org,
		Username: "refnonick3302", Name: "被推荐人乙", Role: "USER", Status: "active",
	}
	require.NoError(t, db.Create(&refereeNoNick).Error)
	seedOrgNick3302(t, w.tenant, refereeNick.ID, "被推荐人组织昵称")
	require.NoError(t, db.Create(&models.Referral{
		ID: uuid.NewString(), ReferrerID: w.custID, RefereeID: refereeNick.ID,
		RefCode: "REFNICK3302", Status: "registered", CreatedAt: time.Now(),
	}).Error)
	require.NoError(t, db.Create(&models.Referral{
		ID: uuid.NewString(), ReferrerID: w.custID, RefereeID: refereeNoNick.ID,
		RefCode: "REFNONICK3302", Status: "registered", CreatedAt: time.Now(),
	}).Error)

	customer := testutil.TestActor{UserID: w.custSub, Role: "USER"}
	r := actorRouter3302(customer, func(r *gin.Engine) {
		r.GET("/orders/:id/logs", GetOrderLogs)
		r.GET("/user/appeals", (&AppealHandler{}).ListAppeals)
		r.GET("/user/repair-services/:id", (&RepairServiceHandler{}).Get)
		r.GET("/common/repair-technicians", (&TechnicianProfileHandler{}).PublicList)
		r.GET("/common/repair-technicians/:id", (&TechnicianProfileHandler{}).PublicGet)
		r.GET("/users/me/referrals", NewReferralHandler().ListReferrals)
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

	// 5) 顾客推荐列表：个人昵称 → 个人姓名；不展示组织昵称
	codeRef, refResp := doJSON3302(t, r, http.MethodGet, "/users/me/referrals")
	require.Equal(t, http.StatusOK, codeRef, "resp=%v", refResp)
	refRows := rowsFromList3302(t, refResp, "list")
	refNickRow := findRow3302(refRows, "ref_code", "REFNICK3302")
	refNoNickRow := findRow3302(refRows, "ref_code", "REFNONICK3302")
	require.NotNil(t, refNickRow, "referral nick row missing resp=%v", refResp)
	require.NotNil(t, refNoNickRow, "referral no-nick row missing resp=%v", refResp)
	refPersonal := refNickRow["name"] == "被推荐人个人昵称" && refNoNickRow["name"] == "被推荐人乙"
	assert.True(t, refPersonal, "referral rows nick=%v noNick=%v",
		refNickRow["name"], refNoNickRow["name"])
	assert.NotContains(t, toString3302(refResp), "被推荐人组织昵称",
		"customer referrals leaked org nickname")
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
	// B 租户商户锚（staff 上下文按商户范围可见本商户工单/维修服务）。
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), TenantID: tenantB, OrgID: tenantB, Name: "乙店商户3302",
		Code: "M3302B", AdminUID: w.staffID, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Instrument{
		ID: instB, TenantID: tenantB, OrgID: &tenantB, SN: "SN-3302-B", StockStatus: "available",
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
	seedOrgNick3302(t, w.tenant, w.staffID, "甲店员工组织")
	seedOrgNick3302(t, tenantB, w.staffID, "乙店员工组织")

	// #3302 Bug 3 / Bug 5：B 租户的工单/记录/活动日志/订单日志也必须按业务行租户解析
	// （用户行 users.tenant_id 仍是 A；若按用户行租户取会串成 A 的组织昵称）。
	changedBy := w.staffID
	require.NoError(t, db.Create(&models.OrderStatusHistory{
		TenantID: tenantB, OrderID: orderB, StatusFrom: "reserved", StatusTo: "in_lease",
		ChangedBy: &changedBy, ChangedAt: time.Now(),
	}).Error)
	techID := w.staffID
	serviceIDB := uuid.NewString()
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: serviceIDB, TenantID: tenantB, UserID: w.custSub, Type: "service",
		Status: models.RepairReqStatusPendingQuote, TechnicianID: &techID,
		Description: "跨租户维修服务", ReturnAddress: "测试地址",
	}).Error)
	reqBID := uuid.NewString()
	require.NoError(t, db.Omit("site_id", "user_instrument_id").Create(&models.RepairRequest{
		ID: reqBID, TenantID: tenantB, UserID: w.custSub, Type: "legacy",
		Status: models.RepairReqStatusPendingShip, Description: "跨租户工单", ReturnAddress: "测试地址",
	}).Error)
	require.NoError(t, db.Create(&models.RepairRequestRecord{
		RepairRequestID: reqBID, WorkerID: w.staffSub, Comment: "跨租户记录", Photos: "[]", RecordType: "note",
	}).Error)

	actorA := testutil.TestActor{TenantID: w.tenant, OrgID: w.tenant, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	actorB := testutil.TestActor{TenantID: tenantB, OrgID: tenantB, UserID: w.staffSub, Role: "ADMIN", SysPerm: -1, CusPerm: -1}
	rA := actorRouter3302(actorA, func(r *gin.Engine) { r.GET("/merchant/orders", ListMerchantOrders) })
	rB := actorRouter3302(actorB, func(r *gin.Engine) {
		r.GET("/merchant/orders", ListMerchantOrders)
		r.GET("/user/repair-services/:id", (&RepairServiceHandler{}).Get)
		r.GET("/repair-requests/:id/records", (&RepairRequestHandler{}).ListRecords)
		r.GET("/instruments/:id/activity-log", GetInstrumentActivityLog)
		r.GET("/orders/:id/logs", GetOrderLogs)
	})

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

	// B 租户维修服务详情
	codeSvc, svcResp := doJSON3302(t, rB, http.MethodGet, "/user/repair-services/"+serviceIDB)
	require.Equal(t, http.StatusOK, codeSvc, "resp=%v", svcResp)
	svcData, _ := svcResp["data"].(map[string]interface{})
	tech, _ := svcData["technician"].(map[string]interface{})
	cust, _ := svcData["customer"].(map[string]interface{})
	svcIsolated := tech != nil && tech["name"] == "乙店员工组织" &&
		cust != nil && cust["name"] == "乙店组织昵称" &&
		!strings.Contains(toString3302(svcResp), "甲店")
	t.Logf("R3_TENANT_B_REPAIR_SERVICE_ISOLATED=%d", boolToken(svcIsolated))
	assert.True(t, svcIsolated, "service=%v", svcResp)

	// B 租户工单记录
	codeRec, recResp := doJSON3302(t, rB, http.MethodGet, "/repair-requests/"+reqBID+"/records")
	require.Equal(t, http.StatusOK, codeRec, "resp=%v", recResp)
	recData, _ := recResp["data"].(map[string]interface{})
	recs, _ := recData["records"].([]interface{})
	recIsolated := len(recs) == 1
	if recIsolated {
		if m, ok := recs[0].(map[string]interface{}); ok {
			recIsolated = m["worker_name"] == "乙店员工组织" && !strings.Contains(toString3302(recResp), "甲店")
		} else {
			recIsolated = false
		}
	}
	t.Logf("R3_TENANT_B_REPAIR_RECORD_ISOLATED=%d", boolToken(recIsolated))
	assert.True(t, recIsolated, "records=%v", recResp)

	// B 租户乐器活动日志
	codeAct, actResp := doJSON3302(t, rB, http.MethodGet, "/instruments/"+instB+"/activity-log")
	require.Equal(t, http.StatusOK, codeAct, "resp=%v", actResp)
	actData, _ := actResp["data"].(map[string]interface{})
	sessions, _ := actData["sessions"].([]interface{})
	actIsolated := false
	for _, s := range sessions {
		sm, _ := s.(map[string]interface{})
		events, _ := sm["events"].([]interface{})
		for _, e := range events {
			em, _ := e.(map[string]interface{})
			if em["operator"] == "乙店员工组织" {
				actIsolated = true
			}
		}
	}
	actIsolated = actIsolated && !strings.Contains(toString3302(actResp), "甲店")
	t.Logf("R3_TENANT_B_ACTIVITY_ISOLATED=%d", boolToken(actIsolated))
	assert.True(t, actIsolated, "activity=%v", actResp)

	// B 租户订单日志
	codeLog, logResp := doJSON3302(t, rB, http.MethodGet, "/orders/"+orderB+"/logs")
	require.Equal(t, http.StatusOK, codeLog, "resp=%v", logResp)
	logData, _ := logResp["data"].(map[string]interface{})
	logs, _ := logData["logs"].([]interface{})
	logIsolated := false
	for _, it := range logs {
		if m, ok := it.(map[string]interface{}); ok && m["operator"] == "乙店员工组织" {
			logIsolated = true
		}
	}
	logIsolated = logIsolated && !strings.Contains(toString3302(logResp), "甲店")
	t.Logf("R3_TENANT_B_ORDER_LOG_ISOLATED=%d", boolToken(logIsolated))
	assert.True(t, logIsolated, "order logs=%v", logResp)

	isolated = isolated && svcIsolated && recIsolated && actIsolated && logIsolated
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
