package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"gorm.io/gorm/clause"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
	"tuneloop-backend/database"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func setupE2ETestEnv(t *testing.T) (*gin.Engine, string, string, string, string) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	// #1945: executeRefund reads gift_policies — clear rows (table via SetupTestDB)
	require.NoError(t, db.Exec("DELETE FROM gift_policies").Error)
	// iam_sub is excluded from migration (-:migration tag); add manually
	if !db.Migrator().HasColumn(&models.User{}, "iam_sub") {
		require.NoError(t, db.Exec(`ALTER TABLE users ADD COLUMN iam_sub varchar(255)`).Error)
	}

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	orgID := tenantID
	// #2339/#2357: 严格 schema 下 sites/users 有 FK；先种 tenant + site（org 即网点）。
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, orgID, tenantID)

	instrumentID := uuid.New().String()
	db.Create(&models.Instrument{
		ID:          instrumentID,
		TenantID:    tenantID,
		StockStatus: models.StockStatusAvailable,
		Pricing:     `[{"monthly_rent": 100.0, "deposit": 500.0}]`,
	})

	testutil.SeedVerifiedCustomer(t, db, tenantID, orgID, userID)
	actor := testutil.MakeSiteMember(tenantID, orgID, userID)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		ctx = context.WithValue(ctx, middleware.ContextKeyGid, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	warehouseHandler := NewWarehouseHandler()
	router.PUT("/api/warehouse/orders/:id/shipping", warehouseHandler.UpdateShipping)
	router.PUT("/api/warehouse/orders/:id/delivery", warehouseHandler.ConfirmDelivery)
	router.PUT("/api/warehouse/orders/:id/return-inspect", warehouseHandler.InspectReturn)
	router.POST("/api/orders/:id/pay", PayOrder)
	router.POST("/api/orders/:id/cancel", CancelOrder)
	router.POST("/api/orders/:id/return", ReturnOrder)
	appealHandler := NewAppealHandler()
	router.POST("/api/user/appeals/:id/agree", appealHandler.AgreeDamage)
	router.POST("/api/appeals", appealHandler.SubmitAppeal)

	return router, tenantID, userID, orgID, instrumentID
}

func createTestOrder(t *testing.T, db *gorm.DB, tenantID, orgID, userID, instrumentID string) string {
	orderID := uuid.New().String()
	ord2443_0 := models.Order{
		ID:           orderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrumentID,
		Status:       models.OrderStatusReserved,
		StartDate:    strPtr("2026-06-01"),
		EndDate:      strPtr("2026-07-01"),
		Deposit:      models.FromYuan(500),
		// Fail-closed invariant: held deposit must be backed by cash paid.
		CashPaid: models.FromYuan(500),
	}
	testfixtures.SeedOrderParents(t, db, &ord2443_0)
	require.NoError(t, db.Create(&ord2443_0).Error)

	return orderID
}

func TestScenarioA_StandardClosedLoop(t *testing.T) {
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()
	orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)

	t.Run("A3_Pay", func(t *testing.T) {
		req := httptest.NewRequest("POST", "/api/orders/"+orderID+"/pay", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusPaid)
	})

	t.Run("A4_Ship", func(t *testing.T) {
		reqBody := map[string]interface{}{
			"tracking_number": "SF12345678",
			"company":         "顺丰快递",
			"shipped_at":      time.Now().UTC(),
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/shipping", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusShipped)
		assert.True(t, testutil.AssertStateHistoryContains(t, orderID, models.OrderStatusPaid, models.OrderStatusShipped))
	})

	t.Run("A5_ConfirmDelivery", func(t *testing.T) {
		reqBody := map[string]interface{}{
			"delivered_at": time.Now().UTC(),
			"photos":       []string{"https://example.test/photo.jpg"},
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/delivery", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusInLease)
	})

	t.Run("A6_Return", func(t *testing.T) {
		reqBody := map[string]interface{}{
			"courier_company": "顺丰快递",
			"tracking_number": "SF87654321",
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("POST", "/api/orders/"+orderID+"/return", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusReturning)
	})

	t.Run("A7_InspectGood", func(t *testing.T) {
		reqBody := map[string]interface{}{
			"instrument_sn": "SN-12345",
			"scan_time":     time.Now().UTC(),
			"photos":        []string{"https://example.test/photo.jpg"},
			"condition":     "good",
			"notes":         "完好归还",
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusCompleted)
		assert.True(t, testutil.AssertStateHistoryContains(t, orderID, models.OrderStatusReturning, models.OrderStatusCompleted))

		var resp map[string]interface{}
		json.Unmarshal(w.Body.Bytes(), &resp)
		data := resp["data"].(map[string]interface{})
		assert.Equal(t, models.OrderStatusCompleted, data["status"])
	})
}

func TestScenarioC_CancelBoundary(t *testing.T) {
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()

	t.Run("C1_CancelReserved", func(t *testing.T) {
		orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)
		req := httptest.NewRequest("POST", "/api/orders/"+orderID+"/cancel", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusCancelled)
	})

	t.Run("C2_CancelPaid", func(t *testing.T) {
		orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)
		payReq := httptest.NewRequest("POST", "/api/orders/"+orderID+"/pay", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, payReq)
		require.Equal(t, http.StatusOK, w.Code)

		cancelReq := httptest.NewRequest("POST", "/api/orders/"+orderID+"/cancel", nil)
		w = httptest.NewRecorder()
		router.ServeHTTP(w, cancelReq)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusCancelled)
	})

	t.Run("C3_CannotCancelShipped", func(t *testing.T) {
		orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)
		step(t, router, orderID, "pay")
		stepShip(t, router, orderID)

		req := httptest.NewRequest("POST", "/api/orders/"+orderID+"/cancel", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		assert.Equal(t, http.StatusBadRequest, w.Code)
	})

	t.Run("C4_CannotShipFromAvailable", func(t *testing.T) {
		orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)
		reqBody := map[string]interface{}{
			"tracking_number": "SF12345678",
			"company":         "顺丰快递",
			"shipped_at":      time.Now().UTC(),
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/shipping", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		assert.Equal(t, http.StatusBadRequest, w.Code)
	})
}

func TestScenarioA_DamageVariant(t *testing.T) {
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()
	orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)
	// #2339 D5：#1724/#1854 的退款按「已付 − 定损 − 实租 − 物流」计算；
	// 该场景需显式支付记录（押金 500），否则退款恒 0、无法进入 deposit_refunding。
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: &orgID, UserID: userID,
		OrderID: &orderID, OrderType: "rent", Amount: models.FromYuan(500),
		Type: "payment", Status: "paid", Method: strPtr("mock"),
	}).Error)

	step(t, router, orderID, "pay")
	stepShip(t, router, orderID)
	stepDeliver(t, router, orderID)
	stepReturn(t, router, orderID)

	t.Run("A7_InspectDamaged", func(t *testing.T) {
		reqBody := map[string]interface{}{
			"instrument_sn": "SN-12345",
			"scan_time":     time.Now().UTC(),
			"photos":        []string{"https://example.test/photo.jpg"},
			"condition":     "damaged",
			"notes":         "琴颈断裂",
			"damage_amount": 200,
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		// New flow (#1544): damaged → pending_damage_response, customer must respond
		testutil.AssertState(t, orderID, models.OrderStatusPendingDamageResponse)
	})

	t.Run("A8_AcceptDamage", func(t *testing.T) {
		// Customer agrees via the appeal endpoint (L-04: accept → deposit_refunding)
		var report models.DamageReport
		require.NoError(t, db.Where("lease_id = ?", orderID).First(&report).Error)
		reqBody := map[string]interface{}{}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("POST", "/api/user/appeals/"+report.ID+"/agree", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusDepositRefunding)
	})
}

func step(t *testing.T, router *gin.Engine, orderID, action string) {
	var req *http.Request
	switch action {
	case "pay":
		req = httptest.NewRequest("POST", "/api/orders/"+orderID+"/pay", nil)
	case "return":
		body := map[string]interface{}{
			"courier_company": "顺丰快递",
			"tracking_number": "SF87654321",
		}
		jsonBody, _ := json.Marshal(body)
		req = httptest.NewRequest("POST", "/api/orders/"+orderID+"/return", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
}

func stepShip(t *testing.T, router *gin.Engine, orderID string) {
	reqBody := map[string]interface{}{
		"tracking_number": "SF12345678",
		"company":         "顺丰快递",
		"shipped_at":      time.Now().UTC(),
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/shipping", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
}

func stepDeliver(t *testing.T, router *gin.Engine, orderID string) {
	reqBody := map[string]interface{}{
		"delivered_at": time.Now().UTC(),
		"photos":       []string{"https://example.test/photo.jpg"},
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/delivery", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
}

func stepReturn(t *testing.T, router *gin.Engine, orderID string) {
	reqBody := map[string]interface{}{
		"courier_company": "顺丰快递",
		"tracking_number": "SF87654321",
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("POST", "/api/orders/"+orderID+"/return", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
}

// TestInspectReturn_OverdueFee verifies #1493: late return inspection returns
// overdue_days/overdue_fee and charges them once at return.
func TestInspectReturn_OverdueFee(t *testing.T) {
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()

	// Build an overdue order directly in returning status.
	orderID := uuid.New().String()
	oldEnd := time.Now().AddDate(0, 0, -10).Format("2006-01-02")
	start := time.Now().AddDate(0, 0, -30).Format("2006-01-02")
	pricing := `{"overdue_daily_fee":15,"daily_rent":10}`
	ord2443_1 := models.Order{
		ID:               orderID,
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrumentID,
		StartDate:        strPtr(start),
		EndDate:          strPtr(oldEnd),
		LeaseTerm:        20,
		Status:           models.OrderStatusReturning,
		Deposit:          models.FromYuan(500),
		CashPaid:         models.FromYuan(500),
		PricingBreakdown: strPtr(`{"base_daily_rent":100000}`),
	}
	testfixtures.SeedOrderParents(t, db, &ord2443_1)
	require.NoError(t, db.Create(&ord2443_1).Error)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", instrumentID).Update("pricing", pricing).Error)

	// Scan at today → overdue days = endDate+1 .. today = 10 days
	reqBody := map[string]interface{}{
		"instrument_sn": "TEST-SN",
		"scan_time":     time.Now(),
		"condition":     "good",
		"notes":         "overdue return test",
		"photos":        []string{"/uploads/media/e2e-test.jpg"},
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			OverdueDays      int     `json:"overdue_days"`
			OverdueDailyRate float64 `json:"overdue_daily_rate"`
			OverdueFee       float64 `json:"overdue_fee"`
		} `json:"data"`
	}
	t.Logf("RESP BODY: %s", w.Body.String())
	var dbOrder models.Order
	require.NoError(t, db.First(&dbOrder, "id = ?", orderID).Error)
	t.Logf("DB end_date=%v status=%v", *dbOrder.EndDate, dbOrder.Status)
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, 10, resp.Data.OverdueDays, "overdue days = endDate+1 to today = 10")
	require.Equal(t, 15.0, resp.Data.OverdueDailyRate, "rate from instrument pricing overdue_daily_fee")
	require.Equal(t, 150.0, resp.Data.OverdueFee, "fee = 15 × 10")
}

// TestInspectReturn_NoOverdue verifies on-time return has zero overdue fee.
func TestInspectReturn_NoOverdue(t *testing.T) {
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()

	orderID := uuid.New().String()
	futureEnd := time.Now().AddDate(0, 0, 5).Format("2006-01-02")
	start := time.Now().AddDate(0, 0, -10).Format("2006-01-02")
	ord2443_2 := models.Order{
		ID:               orderID,
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrumentID,
		StartDate:        strPtr(start),
		EndDate:          strPtr(futureEnd),
		LeaseTerm:        15,
		Status:           models.OrderStatusReturning,
		Deposit:          models.FromYuan(500),
		CashPaid:         models.FromYuan(500),
		PricingBreakdown: strPtr(`{"base_daily_rent":100000}`),
	}
	testfixtures.SeedOrderParents(t, db, &ord2443_2)
	require.NoError(t, db.Create(&ord2443_2).Error)

	reqBody := map[string]interface{}{
		"instrument_sn": "TEST-SN2",
		"scan_time":     time.Now(),
		"condition":     "good",
		"photos":        []string{"/uploads/media/e2e-test.jpg"},
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			OverdueDays int     `json:"overdue_days"`
			OverdueFee  float64 `json:"overdue_fee"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 0, resp.Data.OverdueDays, "on-time return has no overdue days")
	require.Equal(t, 0.0, resp.Data.OverdueFee)
}

// TestInspectReturn_Good_ExecutesRefund verifies that a good-condition
// return inspection auto-executes the settlement refund (#1530):
// prepaid points refunded, deposit refunded, settlement record created.
func TestInspectReturn_Good_ExecutesRefund(t *testing.T) {
	stub := &refundStub3710{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
	t.Cleanup(wechatpay.ResetGlobalForTesting)
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()

	// User row with prepaid points (required for points refund)
	// #2339/#2357: setupE2ETestEnv 已种该用户 → 用 upsert 只补 prepaid_points，避免 users_pkey 重复。
	require.NoError(t, db.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "id"}},
		DoUpdates: clause.AssignmentColumns([]string{"prepaid_points"}),
	}).Create(&models.User{
		ID:            userID,
		TenantID:      tenantID,
		OrgID:         orgID,
		IAMSub:        testfixtures.UniqueIAMSub("refund"),
		Username:      "refund_test_user",
		PrepaidPoints: models.Cents(1000),
		Status:        "active",
	}).Error)

	orderID := uuid.New().String()
	start := time.Now().AddDate(0, 0, -2).Format("2006-01-02")
	end := time.Now().AddDate(0, 0, 10).Format("2006-01-02")
	now := time.Now()
	ord2443_3 := models.Order{
		ID:           orderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrumentID,
		StartDate:    strPtr(start),
		EndDate:      strPtr(end),
		LeaseTerm:    12,
		Status:       models.OrderStatusReturning,
		// Fail-closed invariant: the held deposit must be covered by cash paid
		// (500 元押金由 500 元现金实收覆盖；旧夹具 300 现金 + 200 预存点
		// 违反「现金退款 ≤ 实收现金」限额）。预存点已在 #1531 移除。
		Deposit:           models.FromYuan(500),
		CashPaid:          models.FromYuan(500),
		PrepaidPointsUsed: 0,
		ReturnedAt:        &now,
		PricingBreakdown:  strPtr(`{"base_daily_rent":10000,"final_daily_rent":10000,"total_amount":120000,"tier_segments":[{"days":12,"rate":10000,"tier":1,"discount":1,"subtotal":120000}]}`),
	}
	testfixtures.SeedOrderParents(t, db, &ord2443_3)
	require.NoError(t, db.Create(&ord2443_3).Error)

	// Payment record for the cash portion
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  tenantID,
		OrgID:     &orgID,
		UserID:    userID,
		OrderID:   &orderID,
		OrderType: "rent",
		Amount:    models.FromYuan(500),
		Type:      "payment",
		Status:    "paid",
		Method:    strPtr("mock"),
	}).Error)

	reqBody := map[string]interface{}{
		"instrument_sn": "REFUND-SN",
		"scan_time":     time.Now(),
		"condition":     "good",
		"photos":        []string{"/uploads/media/e2e-test.jpg"},
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)

	// Settlement record created
	var settlement models.Settlement
	require.NoError(t, db.Where("order_id = ?", orderID).First(&settlement).Error)
	require.GreaterOrEqual(t, settlement.ActualRentDays, 1, "actual days >= 1")
	require.Equal(t, models.FromYuan(float64(settlement.ActualRentDays)*100), settlement.ActualRentAmount, "rent = actual days × 100 (cents)")
	require.Equal(t, models.Cents(0), settlement.PrepaidRefunded, "prepaid refunded = 0 (prepaid removed #1531)")
	require.True(t, settlement.CashRefundable > 0, "cash refund for remaining deposit + rent overpayment")

	// #3710: cash refund pending → deposit_refunding, deposit_refunded=false;
	// REFUND.SUCCESS callback completes order and sets deposit_refunded=true.
	var order models.Order
	require.NoError(t, db.First(&order, "id = ?", orderID).Error)
	require.Equal(t, models.OrderStatusDepositRefunding, order.Status)
	require.False(t, order.DepositRefunded, "deposit_refunded waits for REFUND.SUCCESS")
	require.Equal(t, refundStatusRefunding, settlement.RefundStatus)
	var rr models.OrderRefundRecord
	require.NoError(t, db.Where("order_id = ?", orderID).Order("created_at DESC").First(&rr).Error)
	require.NotNil(t, rr.OutRefundNo)
	cb, _ := gin.CreateTestContext(httptest.NewRecorder())
	cb.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
	require.True(t, processRefundCallback(cb, &wechatpay.CallbackResult{
		OutRefundNo: *rr.OutRefundNo, RefundID: "wx-e2e-good", EventType: "REFUND.SUCCESS",
	}))
	require.NoError(t, db.First(&order, "id = ?", orderID).Error)
	require.Equal(t, models.OrderStatusCompleted, order.Status)
	require.True(t, order.DepositRefunded, "deposit_refunded set after REFUND.SUCCESS")

	// User prepaid points unchanged (prepaid removed #1531)
	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	require.Equal(t, models.Cents(1000), user.PrepaidPoints, "prepaid unchanged (no prepaid refund)")
	// Idempotent: second inspect attempt must not double-refund
	req2 := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
	req2.Header.Set("Content-Type", "application/json")
	w2 := httptest.NewRecorder()
	router.ServeHTTP(w2, req2)
	require.Equal(t, http.StatusBadRequest, w2.Code, "order no longer in returning status")
}

// TestComputeSettlement_CashPaidExcludesDeposit verifies the TDD bug:
// totalRentPaid = CashPaid + GiftPointsUsed, but CashPaid includes
// deposit+shipping, causing deposit double-counting in the refund.
func TestComputeSettlement_CashPaidExcludesDeposit(t *testing.T) {
	_, _, _, _, _ = setupE2ETestEnv(t)
	// This test directly validates computeSettlement math, not via HTTP.
	db := database.GetDB()

	now := time.Now()
	start := now.AddDate(0, 0, -30).Format("2006-01-02")
	end := now.Format("2006-01-02")

	order := models.Order{
		ID:                uuid.NewString(), // #2443: uuid column requires valid UUID
		TenantID:          "00000000-0000-0000-0000-000000000000",
		UserID:            "00000000-0000-0000-0000-000000000000",
		CashPaid:          models.FromYuan(6030), // ¥3000 rent + ¥3000 deposit + ¥30 shipping
		PrepaidPointsUsed: 0,
		GiftPointsUsed:    0,
		Deposit:           models.FromYuan(3000),
		ShippingFee:       models.FromYuan(30),
		StartDate:         &start,
		EndDate:           &end,
		ReturnedAt:        &now,
		Status:            "completed",
		PricingBreakdown:  strPtr(`{"base_daily_rent":10000,"final_daily_rent":10000,"tier_segments":[{"days":30,"rate":10000,"tier":1,"discount":1,"subtotal":300000}]}`),
	}

	result, err := computeSettlement(order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	totalRefund := result.CashRefundable

	// Correct refund should be ¥3000 (deposit only, rent+shipping consumed).
	// totalRentPaid(3000) + remainingDeposit(3000) - rentPayable(3000) = 3000
	require.Equal(t, 3000.0, totalRefund,
		"Refund should be deposit only (3000). If this fails, computeSettlement is "+
			"double-counting deposit in the refund calculation.")
}

// TestComputeSettlement_EarlyReturn verifies early-return refund (TDD Scenario 3):
// 30-day lease, return on day 10. Rent ¥3000, deposit ¥3000, shipping ¥30.
// Refund = deposit + unused rent = ¥5000. Net cost = ¥1030.
func TestComputeSettlement_EarlyReturn(t *testing.T) {
	db := database.GetDB()
	now := time.Now()
	start := now.AddDate(0, 0, -10).Format("2006-01-02")
	end := now.AddDate(0, 0, 20).Format("2006-01-02")

	order := models.Order{
		ID:                uuid.NewString(), // #2443: uuid column requires valid UUID
		TenantID:          "00000000-0000-0000-0000-000000000000",
		UserID:            "00000000-0000-0000-0000-000000000000",
		CashPaid:          models.FromYuan(6030),
		PrepaidPointsUsed: 0,
		GiftPointsUsed:    0,
		Deposit:           models.FromYuan(3000),
		ShippingFee:       models.FromYuan(30),
		StartDate:         &start,
		EndDate:           &end,
		ReturnedAt:        &now,
		Status:            "completed",
		PricingBreakdown:  strPtr(`{"base_daily_rent":10000,"final_daily_rent":10000,"tier_segments":[{"days":30,"rate":10000,"tier":1,"discount":1,"subtotal":300000}]}`),
	}

	result, err := computeSettlement(order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	totalRefund := result.CashRefundable

	// Refund = deposit(3000) + unused rent = 3000 + (3000 - actualRent)
	// Formula: totalRentPaid(3000) + remainingDeposit(3000) - rentPayable(actualRent)
	require.GreaterOrEqual(t, totalRefund, 4500.0, "Early return: deposit + unused rent should be >= ¥4500")
	require.LessOrEqual(t, totalRefund, 5100.0, "Early return: deposit + unused rent should be <= ¥5100")
	require.GreaterOrEqual(t, result.ActualDays, 1, "Actual days >= 1")
	require.True(t, result.RentPayable < 3000, "Rent payable < 3000 (unused days refunded)")
}

// TestComputeSettlement_DamageAccept verifies damage-deducted refund (TDD Scenario 7):
// 30-day lease, damage ¥500. Refund = deposit(3000) - damage(500) = ¥2500.
func TestComputeSettlement_DamageAccept(t *testing.T) {
	db := database.GetDB()
	now := time.Now()
	start := now.AddDate(0, 0, -30).Format("2006-01-02")
	end := now.Format("2006-01-02")
	orderID := "00000000-0000-0000-0000-0000ddddd001"
	require.NoError(t, db.Create(&models.DamageReport{
		ID:              "00000000-0000-0000-0000-0000dddddd01",
		TenantID:        "00000000-0000-0000-0000-000000000000",
		OrgID:           "00000000-0000-0000-0000-000000000000",
		LeaseID:         orderID,
		InstrumentID:    "00000000-0000-0000-0000-0000dddddd02",
		UserID:          "00000000-0000-0000-0000-000000000000",
		DepositDeducted: models.FromYuan(500),
		Status:          "resolved",
	}).Error)

	order := models.Order{
		ID:                orderID,
		TenantID:          "00000000-0000-0000-0000-000000000000",
		UserID:            "00000000-0000-0000-0000-000000000000",
		CashPaid:          models.FromYuan(6030),
		PrepaidPointsUsed: 0,
		GiftPointsUsed:    0,
		Deposit:           models.FromYuan(3000),
		ShippingFee:       models.FromYuan(30),
		StartDate:         &start,
		EndDate:           &end,
		ReturnedAt:        &now,
		Status:            "completed",
		PricingBreakdown:  strPtr(`{"base_daily_rent":10000,"final_daily_rent":10000,"tier_segments":[{"days":30,"rate":10000,"tier":1,"discount":1,"subtotal":300000}]}`),
	}

	result, err := computeSettlement(order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	totalRefund := result.CashRefundable

	require.Equal(t, 2500.0, totalRefund, "Damage ¥500 deducted from deposit: ¥3000-¥500=¥2500")
}

// TestComputeSettlement_LateReturn verifies late-return refund with overdue (TDD Scenario 5):
// 30-day lease, return on day 35. Overdue fee ¥750 from deposit.
// Refund = ¥1780.
func TestComputeSettlement_LateReturn(t *testing.T) {
	db := database.GetDB()
	now := time.Now()
	start := now.AddDate(0, 0, -35).Format("2006-01-02")
	end := now.AddDate(0, 0, -5).Format("2006-01-02") // ended 5 days ago
	orderID := "00000000-0000-0000-0000-0000ddddd002"
	require.NoError(t, db.Create(&models.DamageReport{
		ID:           "00000000-0000-0000-0000-0000ddddda01",
		TenantID:     "00000000-0000-0000-0000-000000000000",
		OrgID:        "00000000-0000-0000-0000-000000000000",
		LeaseID:      orderID,
		InstrumentID: "00000000-0000-0000-0000-000000000000",
		UserID:       "00000000-0000-0000-0000-000000000000",
		OverdueFee:   models.FromYuan(750),
		Status:       "resolved",
	}).Error)

	order := models.Order{
		ID:                orderID,
		TenantID:          "00000000-0000-0000-0000-000000000000",
		UserID:            "00000000-0000-0000-0000-000000000000",
		CashPaid:          models.FromYuan(6030),
		PrepaidPointsUsed: 0,
		GiftPointsUsed:    0,
		Deposit:           models.FromYuan(3000),
		ShippingFee:       models.FromYuan(30),
		StartDate:         &start,
		EndDate:           &end,
		ReturnedAt:        &now,
		Status:            "completed",
		PricingBreakdown:  strPtr(`{"base_daily_rent":10000,"final_daily_rent":10000,"tier_segments":[{"days":35,"rate":10000,"tier":1,"discount":1,"subtotal":350000}]}`),
	}

	result, err := computeSettlement(order, db)
	if err != nil {
		t.Fatalf("computeSettlement: %v", err)
	}
	// #2424 Phase B：执行按净额；毛额含押金全退 2220，净额扣租金缺口 470 → 1750。
	totalRefund := result.NetCash
	require.InDelta(t, 2220.0, result.CashRefundable, 0.01, "gross cash refundable = deposit − overdue − shipping")
	// rentPaid(3000) + remainingDeposit(3000-750=2250) - rentPayable(3500) ≈ 1750
	require.GreaterOrEqual(t, totalRefund, 1500.0, "Late return: refund should be >= ¥1500")
	require.LessOrEqual(t, totalRefund, 2000.0, "Late return: refund should be <= ¥2000")
	require.Equal(t, 750.0, result.OverdueChargesTotal)
}

// TestScenarioA_RejectDamageVariant verifies the reject-damage path (#1544):
// damaged inspection → pending_damage_response → customer rejects → creates
// appeal → order → damage_appealing.
func TestScenarioA_RejectDamageVariant(t *testing.T) {
	router, tenantID, userID, orgID, instrumentID := setupE2ETestEnv(t)
	if router == nil {
		return
	}
	db := database.GetDB()
	orderID := createTestOrder(t, db, tenantID, orgID, userID, instrumentID)

	step(t, router, orderID, "pay")
	stepShip(t, router, orderID)
	stepDeliver(t, router, orderID)
	stepReturn(t, router, orderID)

	t.Run("InspectDamaged", func(t *testing.T) {
		reqBody := map[string]interface{}{
			"instrument_sn": "SN-REJECT",
			"scan_time":     time.Now().UTC(),
			"photos":        []string{"https://example.test/photo.jpg"},
			"condition":     "damaged",
			"notes":         "漆面划痕",
			"damage_amount": 300,
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code)
		testutil.AssertState(t, orderID, models.OrderStatusPendingDamageResponse)
	})

	t.Run("RejectDamage", func(t *testing.T) {
		var report models.DamageReport
		require.NoError(t, db.Where("lease_id = ?", orderID).First(&report).Error)
		reqBody := map[string]interface{}{
			"damage_report_id": report.ID,
			"appeal_reason":    "划痕是原有磨损，非本次租赁造成",
		}
		jsonBody, _ := json.Marshal(reqBody)
		req := httptest.NewRequest("POST", "/api/appeals", bytes.NewBuffer(jsonBody))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusCreated, w.Code, "appeal create: %s", w.Body.String())
		testutil.AssertState(t, orderID, models.OrderStatusDamageAppealing)

		// Appeal record created (object = the damage report)
		var appeal models.Appeal
		require.NoError(t, db.Where("object_id = ? AND category = ?", report.ID, "damage").First(&appeal).Error)
		require.NotNil(t, appeal.AppealReason)
		require.Equal(t, "划痕是原有磨损，非本次租赁造成", *appeal.AppealReason)
	})
}

// TestExecuteRefund_NoSelfRebate verifies #1945 Sub-B: 取消"退款返点给自己"——
// 订单完成后不再发放 self-rebate（refund_rebate 不再产生）。
func TestExecuteRefund_NoSelfRebate(t *testing.T) {
	// Reset tables via setup
	setupE2ETestEnv(t)
	db := database.GetDB()
	userID := "00000000-0000-0000-0000-00000000aa01"
	levelID := 2

	// User at level 2
	require.NoError(t, db.Create(&models.User{
		ID:                userID,
		TenantID:          "00000000-0000-0000-0000-000000000000",
		OrgID:             "00000000-0000-0000-0000-000000000000",
		Username:          "loyalty_user",
		MembershipLevelID: &levelID,
		Status:            "active",
	}).Error)

	// #1945: 旧 self-spend 配置已弃用；即便存在 gift policy 也不再返点给本人
	require.NoError(t, db.Create(&models.GiftPolicy{
		ID:                "00000000-0000-0000-0000-00000000aa02",
		LevelID:           levelID,
		PayRatio:          0.3,
		ReferralRatio:     0,
		ReferralRegPoints: 10,
		IsActive:          true,
	}).Error)

	now := time.Now()
	start := now.AddDate(0, 0, -30).Format("2006-01-02")
	end := now.Format("2006-01-02")
	order := models.Order{
		ID:                "00000000-0000-0000-0000-00000000aa03",
		TenantID:          "00000000-0000-0000-0000-000000000000",
		OrgID:             "00000000-0000-0000-0000-000000000000",
		UserID:            userID,
		InstrumentID:      uuid.New().String(),
		Level:             "standard",
		CashPaid:          models.FromYuan(6030),
		PrepaidPointsUsed: 0,
		GiftPointsUsed:    0,
		Deposit:           models.FromYuan(3000),
		ShippingFee:       models.FromYuan(30),
		StartDate:         &start,
		EndDate:           &end,
		ReturnedAt:        &now,
		Status:            "completed",
		PricingBreakdown:  strPtr(`{"base_daily_rent":10000,"final_daily_rent":10000,"tier_segments":[{"days":30,"rate":10000,"tier":1,"discount":1,"subtotal":300000}]}`),
	}

	testfixtures.SeedOrderParents(t, db, &order) // #2443: settlements.order_id FK
	require.NoError(t, db.Create(&order).Error)

	tx := db.Begin()
	_, err := executeRefund(tx, order)
	require.NoError(t, err)
	tx.Commit()

	require.Equal(t, models.Cents(0), pointsBalance(t, db, userID), "self-rebate 已取消（不再返点给自己）")

	var rebateCount int64
	db.Model(&models.PointsTransaction{}).
		Where("user_id = ? AND type = ?", userID, "refund_rebate").Count(&rebateCount)
	require.Equal(t, int64(0), rebateCount, "refund_rebate 不再产生")
}
