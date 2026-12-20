package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

type orderScope3515Env struct {
	tenantID string
	orgA     string
	orgB     string
	staffSub string
	custSub  string
	orderA   string
	orderB   string
}

func doOrderScope3515(t *testing.T, router *gin.Engine, actor testutil.TestActor, method, path string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func setupOrderScope3515(t *testing.T) (*gin.Engine, orderScope3515Env) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	env := orderScope3515Env{
		tenantID: uuid.NewString(),
		orgA:     uuid.NewString(),
		orgB:     uuid.NewString(),
		staffSub: "iam-sub-3515-staff",
		custSub:  "iam-sub-3515-customer",
	}
	testfixtures.SeedTenantFK(t, db, env.tenantID)
	testfixtures.SeedSiteFK(t, db, uuid.NewString(), env.tenantID)

	staff := models.User{
		ID: uuid.NewString(), IAMSub: env.staffSub, TenantID: env.tenantID, OrgID: env.orgA,
		Username: "staff3515", Name: "网点员工3515", Status: "active", Role: "site_member",
	}
	require.NoError(t, db.Create(&staff).Error)

	require.NoError(t, db.Create(&models.User{
		ID: uuid.NewString(), IAMSub: "iam-sub-3515-customer-other", TenantID: env.tenantID, OrgID: env.orgA,
		Username: "cust3515other", Name: "其他顾客3515", Status: "active",
	}).Error)

	owner := models.User{
		ID: uuid.NewString(), IAMSub: env.custSub, TenantID: env.tenantID, OrgID: env.orgA,
		Username: "cust3515", Name: "顾客3515", Status: "active",
	}
	require.NoError(t, db.Create(&owner).Error)

	instA := models.Instrument{ID: uuid.NewString(), TenantID: env.tenantID, OrgID: &env.orgA, SN: "SN-3515-A", StockStatus: "rented"}
	instB := models.Instrument{ID: uuid.NewString(), TenantID: env.tenantID, OrgID: &env.orgB, SN: "SN-3515-B", StockStatus: "rented"}
	require.NoError(t, db.Create(&instA).Error)
	require.NoError(t, db.Create(&instB).Error)

	start := "2026-12-01"
	end := "2026-12-31"
	invoiceAt := time.Now()
	mkOrder := func(orgID, instID, no, status string) string {
		id := uuid.NewString()
		require.NoError(t, db.Create(&models.Order{
			ID: id, TenantID: env.tenantID, OrgID: orgID, UserID: owner.ID, InstrumentID: instID,
			Level: "standard", LeaseTerm: 1, MonthlyRent: models.FromYuan(100), Deposit: models.FromYuan(500),
			// Fail-closed settlement fixture: held deposit must be backed by cash paid.
			CashPaid: models.FromYuan(500),
			Status:   status, OrderNo: no, StartDate: &start, EndDate: &end,
			DepositCreditPath: models.DepositCreditPathPayscore,
			CreditState:       "approved",
			InvoiceApplied:    true,
			InvoiceAppliedAt:  &invoiceAt,
			PricingBreakdown:  strPtrOrderScope3515(`{"base_daily_rent":100,"rent_days":30,"tiers":[{"days_max":30,"discount_percent":0,"daily_rate":100}],"total_amount":3000}`),
		}).Error)
		return id
	}
	env.orderA = mkOrder(env.orgA, instA.ID, "YL35150001", "reserved")
	env.orderB = mkOrder(env.orgB, instB.ID, "YL35150002", "reserved")

	router := gin.New()
	router.GET("/orders/:id", GetOrder)
	router.GET("/orders/:id/logs", GetOrderLogs)
	router.GET("/orders/:id/agreement", GetOrderAgreement)
	router.GET("/merchant/orders", ListMerchantOrders)
	return router, env
}

func strPtrOrderScope3515(s string) *string { return &s }

// TestOrderDetailScope3515 covers #3515 R1: single visibility predicate across
// detail/logs/agreement/list, additive credit/invoice fields, and event_label mapping.
func TestOrderDetailScope3515(t *testing.T) {
	router, env := setupOrderScope3515(t)

	staffA := testutil.TestActor{TenantID: env.tenantID, OrgID: env.orgA, UserID: env.staffSub, Role: "STAFF"}
	customer := testutil.TestActor{UserID: env.custSub, Role: "USER"}
	otherCustomer := testutil.TestActor{UserID: "iam-sub-3515-customer-other", Role: "USER"}

	sameCode, sameResp := doOrderScope3515(t, router, staffA, http.MethodGet, "/orders/"+env.orderA)
	require.Equal(t, http.StatusOK, sameCode, "%v", sameResp)
	crossCode, _ := doOrderScope3515(t, router, staffA, http.MethodGet, "/orders/"+env.orderB)
	require.Equal(t, http.StatusNotFound, crossCode)

	logsSame, logsSameResp := doOrderScope3515(t, router, staffA, http.MethodGet, "/orders/"+env.orderA+"/logs?page=1&pageSize=100")
	require.Equal(t, http.StatusOK, logsSame, "%v", logsSameResp)
	logsCross, _ := doOrderScope3515(t, router, staffA, http.MethodGet, "/orders/"+env.orderB+"/logs")
	require.Equal(t, http.StatusNotFound, logsCross)

	agreementCross, _ := doOrderScope3515(t, router, staffA, http.MethodGet, "/orders/"+env.orderB+"/agreement")
	require.Equal(t, http.StatusNotFound, agreementCross)
	agreementSame, _ := doOrderScope3515(t, router, staffA, http.MethodGet, "/orders/"+env.orderA+"/agreement")
	require.Equal(t, http.StatusOK, agreementSame)

	userOther, _ := doOrderScope3515(t, router, otherCustomer, http.MethodGet, "/orders/"+env.orderA)
	require.Equal(t, http.StatusNotFound, userOther)
	userOwn, _ := doOrderScope3515(t, router, customer, http.MethodGet, "/orders/"+env.orderA)
	require.Equal(t, http.StatusOK, userOwn)

	anonCode, _ := doOrderScope3515(t, router, testutil.TestActor{}, http.MethodGet, "/orders/"+env.orderA)
	require.Equal(t, http.StatusUnauthorized, anonCode)

	// Merchant admin (tenant-wide) still sees both orgs within the same tenant.
	merchantAdmin := testutil.TestActor{TenantID: env.tenantID, OrgID: env.tenantID, UserID: env.staffSub, Role: "OWNER"}
	adminCross, _ := doOrderScope3515(t, router, merchantAdmin, http.MethodGet, "/orders/"+env.orderB)
	require.Equal(t, http.StatusOK, adminCross)

	// Additive fields on GetOrder.
	data, ok := sameResp["data"].(map[string]interface{})
	require.True(t, ok, "data object missing: %v", sameResp)
	creditPath, _ := data["deposit_credit_path"].(string)
	creditState, _ := data["credit_state"].(string)
	invoiceApplied, _ := data["invoice_applied"].(bool)
	_, hasInvoiceAt := data["invoice_applied_at"]
	detailFieldsOK := creditPath == models.DepositCreditPathPayscore && creditState == "approved" && invoiceApplied && hasInvoiceAt
	require.True(t, detailFieldsOK, "additive fields mismatch: %v", data)

	// ListMerchantOrders shares the same visibility predicate (same org visible, cross org hidden; empty org fails closed).
	listCode, listResp := doOrderScope3515(t, router, staffA, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, listCode, "%v", listResp)
	listData, _ := listResp["data"].(map[string]interface{})
	listItems, _ := listData["list"].([]interface{})
	var listIDs []string
	for _, it := range listItems {
		if row, ok := it.(map[string]interface{}); ok {
			if id, ok := row["id"].(string); ok {
				listIDs = append(listIDs, id)
			}
		}
	}
	hasA, hasB := false, false
	for _, id := range listIDs {
		if id == env.orderA {
			hasA = true
		}
		if id == env.orderB {
			hasB = true
		}
	}
	emptyOrgActor := testutil.TestActor{TenantID: env.tenantID, OrgID: "", UserID: env.staffSub, Role: "STAFF"}
	emptyCode, emptyResp := doOrderScope3515(t, router, emptyOrgActor, http.MethodGet, "/merchant/orders?page=1&pageSize=20")
	require.Equal(t, http.StatusOK, emptyCode, "%v", emptyResp)
	emptyData, _ := emptyResp["data"].(map[string]interface{})
	emptyList, _ := emptyData["list"].([]interface{})
	listOK := hasA && !hasB && len(emptyList) == 0
	require.True(t, listOK, "ListMerchantOrders scope mismatch: hasA=%v hasB=%v empty=%d ids=%v", hasA, hasB, len(emptyList), listIDs)

	// Event label map: all mobile EVENT_LABELS keys + #3516 amount_edited + unknown passthrough.
	expectedLabels := map[string]string{
		"created": "下单", "paid": "已付款", "pending_shipment": "待发货", "shipped": "已发货",
		"in_transit": "运输中", "delivered": "已收货", "in_lease": "租赁中", "returning": "归还中",
		"returned": "已归还", "completed": "已完成", "cancelled": "已取消", "expired": "已超期",
		"settlement_confirmed": "结算确认", "renewed": "已续期", "pickup_confirmed": "已提货",
		"damage_assessed": "定损完成", "return_inspected": "验货完成", "reserved": "未支付",
		"deposit_refunding": "押金退款中", "damage_appealing": "定损申诉",
		"pending_damage_response": "待回应定损", "transferred": "已过户", "amount_edited": "修改金额",
	}
	eventLabelOK := true
	for k, want := range expectedLabels {
		if got := orderEventLabel(k); got != want {
			eventLabelOK = false
			t.Errorf("orderEventLabel(%q)=%q want %q", k, got, want)
		}
	}
	if got := orderEventLabel("自定义中文事件"); got != "自定义中文事件" {
		eventLabelOK = false
		t.Errorf("unknown event must pass through, got %q", got)
	}
	// Logs response must carry event_label for the synthesized created event.
	logsOK := false
	logsData, _ := logsSameResp["data"].(map[string]interface{})
	if rows, ok := logsData["logs"].([]interface{}); ok {
		for _, r := range rows {
			if row, ok := r.(map[string]interface{}); ok && row["event"] == "created" {
				if row["event_label"] == "下单" {
					logsOK = true
				}
			}
		}
	}
	require.True(t, logsOK, "logs response event_label missing: %v", logsSameResp)
	eventLabelOK = eventLabelOK && logsOK

	if t.Failed() {
		return
	}
	fmt.Printf("SCOPE_DETAIL_SAME_ORG=%d\n", sameCode)
	fmt.Printf("SCOPE_DETAIL_CROSS_ORG=%d\n", crossCode)
	fmt.Printf("SCOPE_LOGS_SAME_ORG=%d\n", logsSame)
	fmt.Printf("SCOPE_LOGS_CROSS_ORG=%d\n", logsCross)
	fmt.Printf("SCOPE_AGREEMENT_CROSS_ORG=%d\n", agreementCross)
	fmt.Printf("SCOPE_DETAIL_USER_OTHER=%d\n", userOther)
	fmt.Printf("SCOPE_DETAIL_ANON=%d\n", anonCode)
	fmt.Printf("SCOPE_LIST_2621_OK=%d\n", map[bool]int{true: 1, false: 0}[listOK])
	fmt.Printf("EVENT_LABEL_MAP_OK=%d\n", map[bool]int{true: 1, false: 0}[eventLabelOK])
	fmt.Printf("DETAIL_CREDIT_INVOICE_FIELDS=%d\n", map[bool]int{true: 1, false: 0}[detailFieldsOK])
}
