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
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

// #3710: pending shortfall does not block completion; duplicate receive is
// rejected because the order is no longer in returning status.
func TestInspectReturn_BlocksDuplicateReceiveWhenShortfallPending(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	staffID := uuid.New().String()
	now := time.Now()

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-SHORTFALL-RECV-" + now.Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	start := "2026-08-01"
	end := "2026-08-30"
	order := models.Order{
		ID:               uuid.New().String(),
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrument.ID,
		Status:           models.OrderStatusReturning,
		StartDate:        &start,
		EndDate:          &end,
		LeaseTerm:        30,
		Deposit:          0,
		CashPaid:         0,
		PricingBreakdown: strPtr(`{"base_daily_rent":100,"rent_days":30,"tier_segments":[{"tier":1,"days":30,"rate":100,"discount":1,"subtotal":3000}],"total_amount":3000}`),
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	// pending payment_shortfall record — first receive already created it
	shortfallOrgID := orgID
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  tenantID,
		OrgID:     &shortfallOrgID,
		UserID:    userID,
		OrderID:   &order.ID,
		OrderType: "payment_shortfall",
		Amount:    models.FromYuan(30),
		Type:      "payment",
		Status:    "pending",
		CreatedAt: time.Now(),
		UpdatedAt: time.Now(),
	}).Error)

	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, staffID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/warehouse/orders/:id/return-inspect", handler.InspectReturn)

	reqBody, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": instrument.SN,
		"scan_time":     "2026-08-30T12:00:00Z",
		"condition":     "good",
		"notes":         "验收通过",
		"damage_amount": 0,
		"photos":        []string{"/uploads/media/inspect-test.jpg"},
	})
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(reqBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusCompleted, after.Status, "pending shortfall must not block completion")
	var pending int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").
		Count(&pending).Error)
	require.EqualValues(t, 1, pending, "pending shortfall obligation remains payable")

	// Duplicate receive is rejected because order is no longer returning.
	req2 := httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(reqBody))
	req2.Header.Set("Content-Type", "application/json")
	w2 := httptest.NewRecorder()
	router.ServeHTTP(w2, req2)
	require.Equal(t, http.StatusBadRequest, w2.Code)
	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w2.Body.Bytes(), &resp))
	require.Equal(t, 40002, resp.Code)
}

// TestInspectReturn_NoShortfallCompletesOrder:
// 无 pending shortfall → 正常一次接收 completed（回归，不受防御影响）。
func TestInspectReturn_NoShortfallCompletesOrder(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	staffID := uuid.New().String()
	now := time.Now()

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-NOSHORTFALL-" + now.Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	start := "2026-08-01"
	end := "2026-08-30"
	order := models.Order{
		ID:               uuid.New().String(),
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrument.ID,
		Status:           models.OrderStatusReturning,
		StartDate:        &start,
		EndDate:          &end,
		LeaseTerm:        30,
		Deposit:          0,
		CashPaid:         models.FromYuan(28),
		PricingBreakdown: strPtr(`{"base_daily_rent":100,"rent_days":30,"tier_segments":[{"tier":1,"days":30,"rate":100,"discount":1,"subtotal":3000}],"total_amount":3000}`),
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, staffID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/warehouse/orders/:id/return-inspect", handler.InspectReturn)

	reqBody, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": instrument.SN,
		// #1902: 原用 now（晚于租期）→ 逾期费触发补缴路径；固定在租期内回归
		// "无 shortfall 正常完成" 的原意。
		"scan_time":     "2026-08-29T12:00:00Z",
		"condition":     "good",
		"notes":         "验收通过",
		"damage_amount": 0,
		"photos":        []string{"/uploads/media/inspect-test.jpg"},
	})
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(reqBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)

	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusCompleted, after.Status)
}
