package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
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

// seedSettlementFailClosed3583 用共享截图 fixture 构造订单形状：
// 租金 5 分 + 押金 100 分 + 物流 10 分 + 乐币 1 点（100 分）+ 现金 5 分 + pay_ratio=1。
func seedSettlementFailClosed3583(t *testing.T) (tenantID, userID string, order models.Order) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	fx := testutil.GiftPointScreenshotFixture()
	tenantID = uuid.New().String()
	orgID := tenantID
	userID = uuid.New().String()
	instrumentID := uuid.New().String()

	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, orgID)

	delivered := time.Date(2026, 12, 1, 10, 0, 0, 0, time.UTC)
	returned := time.Date(2026, 12, 1, 12, 0, 0, 0, time.UTC)
	startDate := "2026-12-01"
	endDate := "2026-12-01"
	pricing := fmt.Sprintf(
		`{"base_daily_rent":%d,"final_daily_rent":%d,"rent_days":1,"deposit":%d,"total_amount":%d,`+
			`"pricing_tiers":[{"days_max":30,"daily_rate":%d,"discount_percent":0}],`+
			`"tier_segments":[{"tier":1,"days":1,"rate":%d,"discount":1,"subtotal":%d}]}`,
		fx.RentCents, fx.RentCents, fx.DepositCents, fx.RentCents, fx.RentCents, fx.RentCents, fx.RentCents)
	pointsPolicy := `{"pay_ratio":1}`

	order = models.Order{
		ID:                   uuid.New().String(),
		TenantID:             tenantID,
		OrgID:                orgID,
		UserID:               userID,
		InstrumentID:         instrumentID,
		Status:               models.OrderStatusReturning,
		StartDate:            &startDate,
		EndDate:              &endDate,
		LeaseTerm:            1,
		DeliveredAt:          &delivered,
		ReturnedAt:           &returned,
		Deposit:              models.Cents(fx.DepositCents),
		CashPaid:             models.Cents(fx.RentCents),
		GiftPointsUsed:       models.Cents(fx.GiftPoints * 100),
		ShippingFee:          models.Cents(fx.ShippingCents),
		PricingBreakdown:     &pricing,
		PointsPolicySnapshot: &pointsPolicy,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	return tenantID, userID, order
}

func contains185Or185Yuan(s string) bool {
	return strings.Contains(s, "185") || strings.Contains(s, "1.85")
}

// R3：截图单形状订单在 computeSettlement / executeRefund / ConfirmSettlement /
// CalculateSettlement 全链 fail-closed：零写库、零退款、零部分响应。
func TestSettlementFailClosed3583(t *testing.T) {
	tenantID, userID, order := seedSettlementFailClosed3583(t)
	db := testfixtures.GetTestDB(t)

	// 1) computeSettlement：error + 零值结果（无 Breakdown/部分字段/185）。
	res, err := computeSettlement(order, db)
	settlementErrReturned := 0
	if err != nil {
		settlementErrReturned = 1
	}
	partialFields := 0
	if !reflect.DeepEqual(res, settlementResult{}) {
		partialFields = 1
	}
	partial185 := 0
	resJSON, _ := json.Marshal(res)
	if contains185Or185Yuan(string(resJSON)) {
		partial185 = 1
	}

	// 2) executeRefund：error + nil 结果 + 零 settlement/refund/shortfall/points 写入。
	beforeSettlements := countSettlements3583(t, db)
	beforeRefunds := countRefundRecords3583(t, db)
	beforeShortfalls := countShortfallRecords3583(t, db)
	beforePointTx := countPointsTx3583(t, db)
	refundRes, refundErr := executeRefund(db, order)
	afterSettlements := countSettlements3583(t, db)
	afterRefunds := countRefundRecords3583(t, db)
	afterShortfalls := countShortfallRecords3583(t, db)
	afterPointTx := countPointsTx3583(t, db)
	require.Error(t, refundErr, "executeRefund must fail-closed on settlement error")
	require.Nil(t, refundRes, "executeRefund must return nil result on error")
	require.EqualValues(t, beforeSettlements, afterSettlements, "no settlement row written")
	require.EqualValues(t, beforeRefunds, afterRefunds, "no refund record written")
	require.EqualValues(t, beforeShortfalls, afterShortfalls, "no payment_shortfall written")
	require.EqualValues(t, beforePointTx, afterPointTx, "no points transaction written")

	var reloaded models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&reloaded).Error)
	require.Equal(t, models.OrderStatusReturning, reloaded.Status, "order status unchanged")
	require.False(t, reloaded.DepositRefunded, "deposit_refunded unchanged")

	// 3) ConfirmSettlement / CalculateSettlement 经真实 HTTP handler。
	router := setupTestRouter(t, tenantID, userID)
	router.POST("/api/user/settlements/:id", (&UserSettlementHandler{}).ConfirmSettlement)
	router.GET("/api/user/settlements/:id/calculate", (&UserSettlementHandler{}).CalculateSettlement)

	confirmReq := httptest.NewRequest(http.MethodPost, "/api/user/settlements/"+order.ID, bytes.NewBufferString(`{}`))
	confirmReq.Header.Set("Content-Type", "application/json")
	confirmW := httptest.NewRecorder()
	router.ServeHTTP(confirmW, confirmReq)
	confirmRows := countSettlements3583(t, db)
	confirmBlocked := 0
	if confirmW.Code != http.StatusOK && confirmRows == 0 {
		confirmBlocked = 1
	}
	if contains185Or185Yuan(confirmW.Body.String()) {
		partial185 = 1
	}

	calcReq := httptest.NewRequest(http.MethodGet, "/api/user/settlements/"+order.ID+"/calculate", nil)
	calcW := httptest.NewRecorder()
	router.ServeHTTP(calcW, calcReq)
	calcRows := countSettlementCalculations3583(t, db)
	calcBody := calcW.Body.String()
	calcBlocked := 0
	if calcW.Code != http.StatusOK && calcRows == 0 &&
		!strings.Contains(calcBody, `"net_cash"`) && !strings.Contains(calcBody, `"breakdown"`) {
		calcBlocked = 1
	}
	if contains185Or185Yuan(calcBody) {
		partial185 = 1
	}

	// 4) ReturnOrder fail-closed：结算预览校验失败必须在任何写库前返回 500，
	//    订单状态/日志/照片/状态历史均无副作用（Bug 4 回归）。
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", order.ID).
		Updates(map[string]interface{}{"status": models.OrderStatusInLease, "returned_at": nil}).Error)
	router.POST("/api/orders/:id/return", ReturnOrder)
	retBody, _ := json.Marshal(map[string]interface{}{
		"courier_company": "SF",
		"tracking_number": "RET-3583",
		"photos":          []string{"/uploads/media/return-3583.jpg"},
	})
	retReq := httptest.NewRequest(http.MethodPost, "/api/orders/"+order.ID+"/return", bytes.NewBuffer(retBody))
	retReq.Header.Set("Content-Type", "application/json")
	retW := httptest.NewRecorder()
	router.ServeHTTP(retW, retReq)
	require.Equal(t, http.StatusInternalServerError, retW.Code, "ReturnOrder must fail-closed with 500: %s", retW.Body.String())
	if contains185Or185Yuan(retW.Body.String()) {
		partial185 = 1
	}
	var afterReturn models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&afterReturn).Error)
	require.Equal(t, models.OrderStatusInLease, afterReturn.Status, "ReturnOrder failure must not mutate order status")
	require.Nil(t, afterReturn.ReturnedAt, "ReturnOrder failure must not persist returned_at")
	var orderLogs, statusHistories, returnMedia int64
	require.NoError(t, db.Model(&models.OrderLog{}).Where("order_id = ?", order.ID).Count(&orderLogs).Error)
	require.NoError(t, db.Model(&models.OrderStatusHistory{}).Where("order_id = ?", order.ID).Count(&statusHistories).Error)
	require.NoError(t, db.Model(&models.InstrumentMedia{}).Where("object_type = ? AND object_id = ?", "order", order.ID).Count(&returnMedia).Error)
	require.EqualValues(t, 0, orderLogs, "ReturnOrder failure must not write order_logs")
	require.EqualValues(t, 0, statusHistories, "ReturnOrder failure must not write status history")
	require.EqualValues(t, 0, returnMedia, "ReturnOrder failure must not persist return photos")

	fmt.Printf("PROD_SETTLEMENT_ERROR_RETURNED=%d\n", settlementErrReturned)
	fmt.Printf("PROD_SETTLEMENT_PARTIAL_FIELDS=%d\n", partialFields)
	fmt.Printf("PROD_EXECUTE_REFUND_SETTLEMENT_ROWS=%d\n", afterSettlements-beforeSettlements)
	fmt.Printf("PROD_EXECUTE_REFUND_REFUND_ROWS=%d\n", afterRefunds-beforeRefunds)
	fmt.Printf("PROD_EXECUTE_REFUND_SHORTFALL_ROWS=%d\n", afterShortfalls-beforeShortfalls)
	fmt.Printf("PROD_EXECUTE_REFUND_POINT_TX_DELTA=%d\n", afterPointTx-beforePointTx)
	fmt.Printf("PROD_CONFIRM_HTTP_BLOCKED=%d\n", confirmBlocked)
	fmt.Printf("PROD_CALCULATE_HTTP_BLOCKED=%d\n", calcBlocked)
	fmt.Printf("PROD_PARTIAL_185_PRESENT=%d\n", partial185)

	require.Equal(t, 1, settlementErrReturned, "computeSettlement must return error")
	require.Equal(t, 0, partialFields, "computeSettlement error must return zero-value result")
	require.EqualValues(t, 0, afterSettlements-beforeSettlements)
	require.EqualValues(t, 0, afterRefunds-beforeRefunds)
	require.EqualValues(t, 0, afterShortfalls-beforeShortfalls)
	require.EqualValues(t, 0, afterPointTx-beforePointTx)
	require.Equal(t, 1, confirmBlocked, "ConfirmSettlement must return non-200 and write no settlement")
	require.Equal(t, 1, calcBlocked, "CalculateSettlement must return non-200 and write no audit row")
	require.Equal(t, 0, partial185, "no 185/1.85 partial value may appear in result or responses")
}

func countSettlements3583(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.Settlement{}).Count(&n).Error)
	return n
}

func countRefundRecords3583(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.OrderRefundRecord{}).Count(&n).Error)
	return n
}

func countShortfallRecords3583(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_type = ?", "payment_shortfall").Count(&n).Error)
	return n
}

func countPointsTx3583(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.PointsTransaction{}).Count(&n).Error)
	return n
}

func countSettlementCalculations3583(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.SettlementCalculation{}).Count(&n).Error)
	return n
}
