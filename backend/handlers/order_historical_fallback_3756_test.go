package handlers

// #3756: historical settled orders whose persisted settlements.breakdown lacks
// #3709 split accounts must keep opening (HTTP 200 / code 20000) by falling
// back to the persisted paid/payable/net blocks when live backfill calculation
// fails conservation/limit invariants. Calculation paths stay fail-closed.

import (
	"encoding/json"
	"errors"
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
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

const historicalBreakdown3756 = `{
  "paid_block": {
    "contract_rent": {"amount": 1000, "date": "2026-12-01", "tiers": [{"tier": 1, "rate": 100, "days": 10, "subtotal": 1000}]},
    "deposit": {"amount": 200},
    "renewals": [],
    "subtotal": 1200
  },
  "payable_block": {
    "actual_rent": {"amount": 100, "days": 1, "tiers": [{"tier": 1, "rate": 100, "days": 1, "subtotal": 100}]},
    "discount_amount": 0,
    "overdue_fee": {"amount": 0, "days": 0},
    "shipping_fee": {"amount": 0},
    "damage_fee": {"amount": 0},
    "subtotal": 100
  },
  "net_block": {"direction": "refund", "amount": 200, "items": []}
}`

func seedHistoricalOrder3756(t *testing.T, db *gorm.DB, depositCents, cashPaidCents int64, breakdown string) (string, string, models.Order) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instID, tenantID, orgID)

	delivered := time.Date(2026, 12, 15, 10, 0, 0, 0, time.UTC)
	returned := time.Date(2026, 12, 15, 12, 0, 0, 0, time.UTC)
	start := "2026-12-01"
	end := "2026-12-10"
	pb := `{"base_daily_rent":100,"rent_days":10,"total_amount":1000,` +
		`"tier_segments":[{"tier":1,"days":10,"rate":100,"discount":1,"subtotal":1000}]}`
	pointsPolicy := `{"pay_ratio":1,"cap_rate":100}`

	order := models.Order{
		ID:                   uuid.NewString(),
		TenantID:             tenantID,
		OrgID:                orgID,
		UserID:               userID,
		InstrumentID:         instID,
		Level:                "standard",
		LeaseTerm:            10,
		Status:               models.OrderStatusCompleted,
		StartDate:            &start,
		EndDate:              &end,
		DeliveredAt:          &delivered,
		ReturnedAt:           &returned,
		Deposit:              models.Cents(depositCents),
		CashPaid:             models.Cents(cashPaidCents),
		GiftPointsUsed:       0,
		ShippingFee:          0,
		CouponDiscount:       0,
		PricingBreakdown:     &pb,
		PointsPolicySnapshot: &pointsPolicy,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	require.NoError(t, db.Create(&models.Settlement{
		ID:                  uuid.NewString(),
		OrderID:             order.ID,
		ActualRentDays:      1,
		ActualRentAmount:    models.Cents(100),
		OriginalRentAmount:  models.Cents(1000),
		GiftPointsRefunded:  0,
		CashRefundable:      models.Cents(200),
		RefundMethod:        "wechat_pay",
		RefundStatus:        "completed",
		OverdueChargesTotal: 0,
		Breakdown:           breakdown,
		CreatedAt:           time.Now(),
		UpdatedAt:           time.Now(),
	}).Error)
	return tenantID, userID, order
}

func decodeOrderDetail3756(t *testing.T, body []byte) (int, map[string]interface{}) {
	t.Helper()
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(body, &resp), string(body))
	return resp.Code, resp.Data
}

func TestHistoricalBreakdownFallback3756(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	// Fixture A: Deposit=200 cents, CashPaid=0, historical three-block breakdown
	// without split accounts. computeSettlement still fails closed with
	// "total refund 200 exceeds total paid 0", while GET /api/orders/:id must
	// return 200 with the persisted blocks and omit the missing account keys.
	tenantA, userA, orderA := seedHistoricalOrder3756(t, db, 200, 0, historicalBreakdown3756)

	_, err := computeSettlement(orderA, db)
	require.Error(t, err, "computeSettlement must stay fail-closed")
	require.True(t, errors.Is(err, services.ErrSettlementInvariantViolation), "want invariant violation, got %v", err)
	require.Contains(t, err.Error(), "total refund 200 exceeds total paid 0")
	conservationFailClosed := 1

	routerA := setupTestRouter(t, tenantA, userA)
	routerA.GET("/orders/:id", GetOrder)
	wA := httptest.NewRecorder()
	routerA.ServeHTTP(wA, httptest.NewRequest(http.MethodGet, "/orders/"+orderA.ID, nil))
	require.Equal(t, http.StatusOK, wA.Code, wA.Body.String())
	codeA, dataA := decodeOrderDetail3756(t, wA.Body.Bytes())
	require.Equal(t, 20000, codeA, wA.Body.String())
	fdA, ok := dataA["fee_detail"].(map[string]interface{})
	require.True(t, ok, "fee_detail missing: %v", dataA)

	var expectedBreakdown map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(historicalBreakdown3756), &expectedBreakdown))
	require.Equal(t, expectedBreakdown["paid_block"], fdA["paid_block"], "persisted paid_block must be preserved")
	require.Equal(t, expectedBreakdown["payable_block"], fdA["payable_block"], "persisted payable_block must be preserved")
	require.Equal(t, expectedBreakdown["net_block"], fdA["net_block"], "persisted net_block must be preserved")

	accountsOmitted := 1
	for _, key := range []string{"points_account", "cash_account", "payable_account"} {
		if v, exists := fdA[key]; exists && v != nil {
			accountsOmitted = 0
		}
	}

	http200 := 0
	if codeA == 20000 {
		http200 = 1
	}
	blocksKept := 1
	if fdA["paid_block"] == nil || fdA["payable_block"] == nil || fdA["net_block"] == nil {
		blocksKept = 0
	}

	// Fixture B: the same inconsistent order through buildFeeDetail without
	// historical breakdown data (unsettled/non-historical branch) must still
	// return an error — the fallback must not swallow errors globally.
	_, unsettledErr := buildFeeDetail(orderA, db, nil)
	require.Error(t, unsettledErr, "non-historical buildFeeDetail must stay fail-closed")
	unsettledFailClosed := 1

	// Fixture C: consistent historical order (Deposit=200, CashPaid=300) still
	// backfills all three account objects from computeSettlement (#3709).
	tenantC, userC, orderC := seedHistoricalOrder3756(t, db, 200, 300, historicalBreakdown3756)
	routerC := setupTestRouter(t, tenantC, userC)
	routerC.GET("/orders/:id", GetOrder)
	wC := httptest.NewRecorder()
	routerC.ServeHTTP(wC, httptest.NewRequest(http.MethodGet, "/orders/"+orderC.ID, nil))
	require.Equal(t, http.StatusOK, wC.Code, wC.Body.String())
	codeC, dataC := decodeOrderDetail3756(t, wC.Body.Bytes())
	require.Equal(t, 20000, codeC, wC.Body.String())
	fdC, ok := dataC["fee_detail"].(map[string]interface{})
	require.True(t, ok, "fee_detail missing: %v", dataC)
	pointsC, okPoints := fdC["points_account"].(map[string]interface{})
	cashC, okCash := fdC["cash_account"].(map[string]interface{})
	payableC, okPayable := fdC["payable_account"].(map[string]interface{})
	require.True(t, okPoints && okCash && okPayable, "all accounts must be backfilled: %v", fdC)
	require.EqualValues(t, 0, intVal3709(pointsC["used_points"]))
	require.EqualValues(t, 300, intVal3709(cashC["cash_paid_collected_cents"]))
	require.EqualValues(t, 100, intVal3709(payableC["payable_total_cents"]))
	backfillOK := 1

	fmt.Printf("HIST_LEGACY_HTTP_200=%d\n", http200)
	fmt.Printf("HIST_LEGACY_BLOCKS_KEPT=%d\n", blocksKept)
	fmt.Printf("HIST_LEGACY_ACCOUNTS_OMITTED=%d\n", accountsOmitted)
	fmt.Printf("HIST_LEGACY_CONSERVATION_FAIL_CLOSED=%d\n", conservationFailClosed)
	fmt.Printf("HIST_UNSETTLED_FAIL_CLOSED=%d\n", unsettledFailClosed)
	fmt.Printf("HIST_LEGACY_BACKFILL_OK=%d\n", backfillOK)
}
