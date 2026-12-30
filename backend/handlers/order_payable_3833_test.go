package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

// #3833 R5: GET /api/orders/:id additive fields for batch payment summary
// (requires_assessment / payable_amount in cents / payment_deadline).
func TestGetOrder_PayableAssessment_3833(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	orgID := tenantID
	userID := uuid.New().String()
	instrumentID := uuid.New().String()
	deadline := time.Date(2026, 12, 30, 10, 0, 0, 0, time.UTC)

	start := "2026-12-01"
	end := "2026-12-31"
	createOrder := func(id string, pb *string) models.Order {
		order := models.Order{
			ID:                id,
			TenantID:          tenantID,
			OrgID:             orgID,
			UserID:            userID,
			InstrumentID:      instrumentID,
			StartDate:         &start,
			EndDate:           &end,
			Level:             "standard",
			LeaseTerm:         30,
			Status:            models.OrderStatusReserved,
			DepositTier:       models.DepositTierFull,
			DepositCreditPath: models.DepositCreditPathPayscore,
			CreditState:       "",
			Deposit:           models.FromYuan(6000), // 6000 元 = 600000 分
			CashPaid:          models.FromYuan(6000), // held deposit backed by cash paid
			ShippingFee:       0,
			PricingBreakdown:  pb,
			PaymentDeadline:   &deadline,
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error)
		return order
	}

	getOrderData := func(id string) map[string]interface{} {
		router := setupTestRouter(t, tenantID, userID)
		router.GET("/orders/:id", GetOrder)
		req := httptest.NewRequest(http.MethodGet, "/orders/"+id, nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Code int                    `json:"code"`
			Data map[string]interface{} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data
	}

	pb := `{"base_daily_rent":900,"rent_days":30,"tiers":[],"tier_segments":[],"total_amount":27000}`
	orderWithPB := createOrder(uuid.New().String(), &pb)
	legacyOrder := createOrder(uuid.New().String(), nil)

	// 启用评测：requires_assessment=true, payable_amount=627000 (rent 27000 + deposit 600000).
	t.Setenv("PAYSCORE_ENFORCE", "true")
	enabled := getOrderData(orderWithPB.ID)
	assessTrue := enabled["requires_assessment"] == true
	payable := int64(enabled["payable_amount"].(float64))
	deadlineStr, _ := enabled["payment_deadline"].(string)
	deadlineEmitted := deadlineStr != ""
	fmt.Printf("BACKEND_REQUIRES_ASSESS_TRUE=%d\n", boolToken3833(assessTrue))
	fmt.Printf("BACKEND_PAYABLE_CENTS=%d\n", payable)
	fmt.Printf("BACKEND_DEADLINE_EMITTED=%d\n", boolToken3833(deadlineEmitted))
	require.True(t, assessTrue, "PAYSCORE_ENFORCE=true should require assessment")
	require.EqualValues(t, 627000, payable)
	require.Equal(t, "2026-12-30T10:00:00Z", deadlineStr)

	// 停用评测：requires_assessment=false.
	t.Setenv("PAYSCORE_ENFORCE", "")
	disabled := getOrderData(orderWithPB.ID)
	assessFalse := disabled["requires_assessment"] == false
	fmt.Printf("BACKEND_REQUIRES_ASSESS_FALSE=%d\n", boolToken3833(assessFalse))
	require.True(t, assessFalse, "PAYSCORE_ENFORCE empty should not require assessment")

	// 无 pricing_breakdown 的历史订单：payable_amount 回落 Deposit + ShippingFee = 600000.
	legacy := getOrderData(legacyOrder.ID)
	legacyPayable := int64(legacy["payable_amount"].(float64))
	fmt.Printf("BACKEND_LEGACY_PAYABLE_CENTS=%d\n", legacyPayable)
	require.EqualValues(t, 600000, legacyPayable)
}

func boolToken3833(v bool) int {
	if v {
		return 1
	}
	return 0
}
