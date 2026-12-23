package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

// TestLeaseEarlyReturn covers §2.7 early-return refund end-to-end:
// full lease flow with return BEFORE the lease end → rebate on unused
// days. Delivery 27d ago, return at day 28 → 2 unused days rebated.
func TestLeaseEarlyReturn(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupWechatPayMock(t)
	db := testfixtures.SetupTestDB(t)

	tenantID, orgID, userID := testfixtures.NewTenantIDs("00000000e1f2")
	testutil.SeedVerifiedCustomer(t, db, tenantID, orgID, userID)
	instrumentID := uuid.New().String()

	// Instrument: daily 100, deposit 500. Lease 30 days → rent 3000.
	baseRate := 100.0
	require.NoError(t, db.Create(&models.Instrument{
		ID:            instrumentID,
		TenantID:      tenantID,
		OrgID:         &orgID,
		StockStatus:   models.StockStatusAvailable,
		BaseDailyRate: models.ToCentsPtr(&baseRate),
		Pricing:       `{"daily_rent":100.0,"monthly_rent":3000.0,"deposit":500.0,"overdue_daily_fee":0}`,
	}).Error)

	require.NoError(t, db.Create(&models.PricingTemplate{
		ID:              uuid.New().String(),
		Code:            "default",
		Name:            "Default",
		IsSystemDefault: false,
		IsActive:        true,
		ConfigSchema:    `{"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20}],"deposit_ratio":0}`,
	}).Error)

	// Customer (guest) + staff actors.
	customer := testutil.MakeCustomer("", userID)
	staff := testutil.MakeSiteMember(tenantID, orgID, userID)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		if c.Request.URL.Path == "/api/user/orders" {
			ctx = customer.InjectContext(ctx)
		} else {
			ctx = staff.InjectContext(ctx)
		}
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	userRentalHandler := NewUserRentalHandler()
	warehouseHandler := NewWarehouseHandler()
	router.POST("/api/user/orders", userRentalHandler.CreateOrder)
	router.POST("/api/orders/:id/pay", PayOrder)
	router.PUT("/api/warehouse/orders/:id/shipping", warehouseHandler.UpdateShipping)
	router.PUT("/api/warehouse/orders/:id/delivery", warehouseHandler.ConfirmDelivery)
	router.POST("/api/orders/:id/return", ReturnOrder)
	router.PUT("/api/warehouse/orders/:id/return-inspect", warehouseHandler.InspectReturn)

	// Delivery 27 days ago: lease runs now-27 .. now+2 (30 days from
	// delivery, end = delivered + rent_days - 1, #1847). Return happens
	// today → 28 actual days (CalculateDays is inclusive of both
	// endpoints), 2 unused days rebated.
	now := time.Now()
	deliveredAt := now.AddDate(0, 0, -27)
	scanTime := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)

	// Step 1: Create order (30-day lease).
	createBody := map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2026-07-01",
		"end_date":      "2026-07-30",
		"rent_days":     30,
	}
	jsonBody, _ := json.Marshal(createBody)
	req := httptest.NewRequest("POST", "/api/user/orders", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusCreated, w.Code, "create order: %s", w.Body.String())

	var createResp struct {
		Code int `json:"code"`
		Data struct {
			OrderID string `json:"order_id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &createResp))
	require.Equal(t, 20000, createResp.Code)
	orderID := createResp.Data.OrderID

	// Step 2: Pay + record payment (mock books directly).
	req = httptest.NewRequest("POST", "/api/orders/"+orderID+"/pay", nil)
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	testutil.AssertState(t, orderID, models.OrderStatusPaid)

	outTradeNo := "mock" + uuid.New().String()[:20]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrgID:      &orgID,
		UserID:     userID,
		OrderID:    &orderID,
		OrderType:  "rent",
		Amount:     models.FromYuan(3500),
		Type:       "payment",
		Status:     "paid",
		Method:     strPtr("mock"),
		OutTradeNo: &outTradeNo,
	}).Error)

	// Step 3: Ship.
	shipBody, _ := json.Marshal(map[string]interface{}{
		"tracking_number": "SF-" + uuid.New().String()[:8],
		"company":         "顺丰快递",
		"shipped_at":      time.Now().UTC(),
	})
	req = httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/shipping", bytes.NewBuffer(shipBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "ship: %s", w.Body.String())
	testutil.AssertState(t, orderID, models.OrderStatusShipped)

	// Step 4: Deliver (27d ago → 30-day window ends now+2).
	deliverBody, _ := json.Marshal(map[string]interface{}{
		"delivered_at": deliveredAt,
		"photos":       []string{"/uploads/media/test-delivery.jpg"}, // #1806: #1720 收货必须上传照片
	})
	req = httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/delivery", bytes.NewBuffer(deliverBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "deliver: %s", w.Body.String())
	testutil.AssertState(t, orderID, models.OrderStatusInLease)

	// Step 5: Return.
	returnBody, _ := json.Marshal(map[string]interface{}{
		"courier_company": "顺丰快递",
		"tracking_number": "SF-" + uuid.New().String()[:8],
	})
	req = httptest.NewRequest("POST", "/api/orders/"+orderID+"/return", bytes.NewBuffer(returnBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	testutil.AssertState(t, orderID, models.OrderStatusReturning)

	// Step 6: Inspect good (early return, no overdue).
	inspectBody, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": "SN-" + uuid.New().String()[:8],
		"scan_time":     scanTime,
		"condition":     "good",
		"photos":        []string{},
	})
	req = httptest.NewRequest("PUT", "/api/warehouse/orders/"+orderID+"/return-inspect", bytes.NewBuffer(inspectBody))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)
	testutil.AssertState(t, orderID, models.OrderStatusDepositRefunding)

	// Step 7: Settlement — actual days = delivered..scan (28 days),
	// rent payable = 28×100 = 2800, refund = 3000+500-2800 = 700.
	var settlement models.Settlement
	require.NoError(t, db.Where("order_id = ?", orderID).First(&settlement).Error)
	require.Equal(t, 28, settlement.ActualRentDays)
	require.Equal(t, models.Cents(280000), settlement.ActualRentAmount)                                        // #1806: #1726 Cents 迁移后断言单位未同步
	require.Equal(t, models.Cents(0), settlement.OverdueChargesTotal)                                          // #1806
	require.Equal(t, models.Cents(70000), settlement.CashRefundable, "3000 rent + 500 deposit - 2800 payable") // #1806

	// Step 8: Refund record booked (mock). With a paid payment record, the
	// refund goes through WeChat Pay async — record stays "pending" until the
	// callback (#1530). Only the no-payment-record path marks "refunded" inline.
	var refundRecord models.OrderRefundRecord
	require.NoError(t, db.Where("tenant_id = ?", tenantID).Order("created_at desc").First(&refundRecord).Error)
	assert.Equal(t, "pending", refundRecord.Status)           // #1806: async refund → pending until callback
	assert.Equal(t, models.Cents(70000), refundRecord.Amount) // #1806

	// Step 9: Instrument returned to available by physical inspection.
	var instrument models.Instrument
	require.NoError(t, db.Where("id = ?", instrumentID).First(&instrument).Error)
	assert.Equal(t, models.StockStatusAvailable, instrument.StockStatus)

	// Step 10: REFUND.SUCCESS callback completes settlement/order/deposit.
	require.NotNil(t, refundRecord.OutRefundNo)
	cb, _ := gin.CreateTestContext(httptest.NewRecorder())
	cb.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
	require.True(t, processRefundCallback(cb, &wechatpay.CallbackResult{
		OutRefundNo: *refundRecord.OutRefundNo, RefundID: "wx-lease-early", EventType: "REFUND.SUCCESS",
	}))
	testutil.AssertState(t, orderID, models.OrderStatusCompleted)
	var after models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&after).Error)
	assert.True(t, after.DepositRefunded)
}

// Ensure unused imports compile even when the test DB is skipped.
var _ = context.Background()
