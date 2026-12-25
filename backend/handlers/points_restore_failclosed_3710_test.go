package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

func seedPointsFailFixture3710(t *testing.T, status string) (*gormDB3710, models.Order, models.Instrument) {
	t.Helper()
	db, user, inst := seedBase3710(t, "rented")
	start := "2026-08-01"
	end := "2026-08-10"
	delivered := time.Date(2026, 8, 1, 10, 0, 0, 0, time.UTC)
	returned := time.Date(2026, 8, 1, 12, 0, 0, 0, time.UTC)
	pb := `{"base_daily_rent":100,"rent_days":10,"pricing_tiers":[{"days_max":30,"daily_rate":100,"discount_percent":0}],"tier_segments":[{"tier":1,"days":10,"rate":100,"discount":1,"subtotal":1000}],"total_amount":1000}`
	order := models.Order{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID, UserID: user.ID,
		InstrumentID: inst.ID, Level: "entry", LeaseTerm: 10, Status: status,
		StartDate: &start, EndDate: &end, DeliveredAt: &delivered, ReturnedAt: &returned,
		CashPaid: 0, Deposit: 0, GiftPointsUsed: models.FromYuan(10), PricingBreakdown: &pb,
		PointsPolicySnapshot: strPtr(`{"cap_rate":100,"pay_ratio":1}`),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	rentRec := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "rent", Amount: 0, Type: "payment", Status: "paid",
	}
	require.NoError(t, db.Create(&rentRec).Error)
	// Intentionally no PointBatch/Consumption: restoration returns 0 < 900.
	return &gormDB3710{db: db, user: user, rentRec: rentRec}, order, inst
}

// gormDB3710 keeps the test fixture compact without hiding the concrete *gorm.DB.
type gormDB3710 struct {
	db      *gorm.DB
	user    models.User
	rentRec models.OrderPaymentRecord
}

func Test3710_PointsRestoreFailClosedConfirmAndExecute(t *testing.T) {
	// ConfirmSettlement must fail and roll back settlement/shortfall writes.
	fx, order, _ := seedPointsFailFixture3710(t, models.OrderStatusDepositRefunding)
	r := router3710(testutil.MakeCustomer(fx.user.TenantID, fx.user.ID), func(r *gin.Engine) {
		r.POST("/api/user/settlements/:id", (&UserSettlementHandler{}).ConfirmSettlement)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/settlements/"+order.ID, bytes.NewBufferString(`{}`)))
	require.Equal(t, http.StatusInternalServerError, w.Code, w.Body.String())
	var stCount int64
	require.NoError(t, fx.db.Model(&models.Settlement{}).Where("order_id = ?", order.ID).Count(&stCount).Error)
	require.Zero(t, stCount, "failed points restore must roll back settlement")
	var after models.Order
	require.NoError(t, fx.db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusDepositRefunding, after.Status, "order status must roll back")

	// executeRefund must return an explicit error and not persist settlement.
	_, err := executeRefund(fx.db, order)
	require.Error(t, err)
	require.NoError(t, fx.db.Model(&models.Settlement{}).Where("order_id = ?", order.ID).Count(&stCount).Error)
	require.Zero(t, stCount)
	fmt.Printf("CONFIRM_POINTS_ROLLBACK=1\n")
	fmt.Printf("EXECUTE_POINTS_ROLLBACK=1\n")
	fmt.Printf("NO_PARTIAL_SETTLEMENT=1\n")
}

func Test3710_CancelOrderPointsRestoreFailClosed(t *testing.T) {
	fx, order, inst := seedPointsFailFixture3710(t, models.OrderStatusReserved)
	r := router3710(testutil.MakeCustomer("", fx.user.IAMSub), func(r *gin.Engine) {
		r.POST("/api/orders/:id/cancel-by-user", CancelOrderByCustomer)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/cancel-by-user", nil))
	require.Equal(t, http.StatusInternalServerError, w.Code, w.Body.String())
	var after models.Order
	require.NoError(t, fx.db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusReserved, after.Status, "cancel must roll back when points restore fails")
	var instAfter models.Instrument
	require.NoError(t, fx.db.Where("id = ?", inst.ID).First(&instAfter).Error)
	require.Equal(t, models.StockStatusRented, instAfter.StockStatus, "stock release must roll back with cancellation")
	var refunds int64
	require.NoError(t, fx.db.Model(&models.OrderRefundRecord{}).Where("order_id = ?", order.ID).Count(&refunds).Error)
	require.Zero(t, refunds)
	fmt.Printf("CANCEL_POINTS_ROLLBACK=1\n")
}

func Test3710_InspectReturnPointsRestoreRollback(t *testing.T) {
	fx, order, inst := seedPointsFailFixture3710(t, models.OrderStatusReturning)
	staffID := uuid.NewString()
	actor := testutil.MakeSiteMember(fx.user.TenantID, fx.user.OrgID, staffID)
	r := router3710(actor, func(r *gin.Engine) {
		r.PUT("/api/warehouse/orders/:id/return-inspect", (&WarehouseHandler{}).InspectReturn)
	})
	body, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": inst.SN, "scan_time": "2026-08-01T12:00:00Z",
		"condition": "good", "notes": "ok", "photos": []string{"/uploads/media/x.jpg"},
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(body)))
	require.Equal(t, http.StatusInternalServerError, w.Code, w.Body.String())

	var after models.Order
	require.NoError(t, fx.db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusReturning, after.Status, "good inspect must roll back to returning")
	var instAfter models.Instrument
	require.NoError(t, fx.db.Where("id = ?", inst.ID).First(&instAfter).Error)
	require.Equal(t, models.StockStatusRented, instAfter.StockStatus, "stock status must roll back")
	var settlementCount, shortfallCount, reportCount, historyCount, notifCount int64
	require.NoError(t, fx.db.Model(&models.Settlement{}).Where("order_id = ?", order.ID).Count(&settlementCount).Error)
	require.Zero(t, settlementCount, "failed points restore must roll back settlement")
	require.NoError(t, fx.db.Model(&models.OrderPaymentRecord{}).Where("order_id = ? AND order_type = ?", order.ID, "payment_shortfall").Count(&shortfallCount).Error)
	require.Zero(t, shortfallCount, "failed points restore must not leave pending shortfall")
	require.NoError(t, fx.db.Model(&models.DamageReport{}).Where("lease_id = ?", order.ID).Count(&reportCount).Error)
	require.Zero(t, reportCount, "damage report must roll back with transaction")
	require.NoError(t, fx.db.Model(&models.OrderStatusHistory{}).Where("order_id = ?", order.ID).Count(&historyCount).Error)
	require.Zero(t, historyCount, "status history must roll back with transaction")
	require.NoError(t, fx.db.Model(&models.Notification{}).Where("ref_id = ?", order.ID).Count(&notifCount).Error)
	require.Zero(t, notifCount, "notification must roll back with transaction")
	fmt.Printf("INSPECT_RETURN_POINTS_ROLLBACK=1\n")
}
