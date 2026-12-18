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

// #3584: GET /api/orders/:id splits settlement refund_records into one row per
// actual refund channel (cash via s.RefundMethod, prepaid, gift_points) and
// exposes settlement.total_refund = actual refund total (DB net cash + prepaid
// + gift points). method=wechat_pay must carry cash only.

func str3584Ptr(s string) *string { return &s }

type refundSplitResp struct {
	Code int `json:"code"`
	Data struct {
		Settlement struct {
			CashRefundable     int64 `json:"cash_refundable"`
			GiftPointsRefunded int64 `json:"gift_points_refunded"`
			PrepaidRefunded    int64 `json:"prepaid_refunded"`
			TotalRefund        int64 `json:"total_refund"`
		} `json:"settlement"`
		RefundRecords []struct {
			ID        string             `json:"id"`
			Amount    float64            `json:"amount"`
			Breakdown map[string]float64 `json:"breakdown"`
			Method    string             `json:"method"`
			Status    string             `json:"status"`
		} `json:"refund_records"`
	} `json:"data"`
}

func seedRefundSplitOrder3584(t *testing.T) (tenantID, userID string, order models.Order, dbOrderID string) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	tenantID = uuid.New().String()
	orgID := tenantID
	userID = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: orgID,
		Username: "refund-split-" + uuid.New().String()[:8], Name: "Refund Split User", Status: "active",
	}).Error)

	instrumentID := uuid.New().String()
	require.NoError(t, db.Create(&models.Instrument{
		ID: instrumentID, TenantID: tenantID, OrgID: &orgID,
		SN: "SN-REFUND-SPLIT-" + uuid.New().String()[:8], StockStatus: "available",
	}).Error)

	order = models.Order{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, UserID: userID,
		InstrumentID: instrumentID,
		Status:       models.OrderStatusCompleted,
		Deposit:      models.FromYuan(1),
		CashPaid:     models.FromYuan(1),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	return tenantID, userID, order, order.ID
}

func addRefundSplitSettlement3584(t *testing.T, orderID string, cash, prepaid, gift models.Cents, method, status string) models.Settlement {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	s := models.Settlement{
		ID:                 uuid.New().String(),
		OrderID:            orderID,
		CashRefundable:     cash,
		PrepaidRefunded:    prepaid,
		GiftPointsRefunded: gift,
		RefundMethod:       method,
		RefundStatus:       status,
		Breakdown:          "{}",
		CreatedAt:          time.Now(),
		UpdatedAt:          time.Now(),
	}
	require.NoError(t, db.Create(&s).Error)
	return s
}

func getOrderForRefundSplit3584(t *testing.T, tenantID, userID, orderID string) refundSplitResp {
	t.Helper()
	router := setupTestRouter(t, tenantID, userID)
	router.GET("/orders/:id", GetOrder)

	req := httptest.NewRequest(http.MethodGet, "/orders/"+orderID, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp refundSplitResp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp
}

func TestGetOrder_RefundRecordsSplit_3584(t *testing.T) {
	t.Run("mixed_cash_and_gift", func(t *testing.T) {
		tenantID, userID, order, orderID := seedRefundSplitOrder3584(t)
		settlement := addRefundSplitSettlement3584(t, orderID,
			models.Cents(500), 0, models.Cents(160), "wechat_pay", "completed")

		resp := getOrderForRefundSplit3584(t, tenantID, userID, order.ID)

		require.Equal(t, int64(500), resp.Data.Settlement.CashRefundable)
		require.Equal(t, int64(160), resp.Data.Settlement.GiftPointsRefunded)
		require.Equal(t, int64(660), resp.Data.Settlement.TotalRefund)
		require.Len(t, resp.Data.RefundRecords, 2, "cash + gift split into two rows")
		require.NotEqual(t, resp.Data.RefundRecords[0].ID, resp.Data.RefundRecords[1].ID, "split row ids must be unique")

		var cashRow, giftRow *int
		for i := range resp.Data.RefundRecords {
			switch resp.Data.RefundRecords[i].Method {
			case "wechat_pay":
				cashRow = &i
			case "gift_points":
				giftRow = &i
			}
		}
		require.NotNil(t, cashRow, "cash row uses settlement RefundMethod (wechat_pay)")
		require.NotNil(t, giftRow, "gift row uses gift_points method")

		cash := resp.Data.RefundRecords[*cashRow]
		gift := resp.Data.RefundRecords[*giftRow]
		require.Equal(t, settlement.ID, cash.ID, "cash row keeps settlement id for compatibility")
		require.Equal(t, settlement.ID+":gift", gift.ID, "gift row id suffix :gift")
		require.Equal(t, float64(500), cash.Amount)
		require.Equal(t, float64(160), gift.Amount)
		require.Equal(t, float64(500), cash.Breakdown["cash"])
		require.Equal(t, float64(0), cash.Breakdown["gift"])
		require.Equal(t, float64(0), cash.Breakdown["prepaid"])
		require.Equal(t, float64(160), gift.Breakdown["gift"])
		require.Equal(t, float64(0), gift.Breakdown["cash"])
		require.Equal(t, float64(0), gift.Breakdown["prepaid"])

		cashOnly := 0
		if cash.Method == "wechat_pay" && cash.Amount == 500 &&
			cash.Breakdown["gift"] == 0 && cash.Breakdown["prepaid"] == 0 &&
			cash.Breakdown["cash"] == 500 {
			cashOnly = 1
		}
		noMixedWechat := 1
		for _, row := range resp.Data.RefundRecords {
			if row.Method == "wechat_pay" && (row.Amount == 660 || row.Breakdown["gift"] > 0 || row.Breakdown["prepaid"] > 0) {
				noMixedWechat = 0
			}
		}

		fmt.Printf("REFUND_RECORDS_SPLIT_COUNT=%d\n", len(resp.Data.RefundRecords))
		fmt.Printf("REFUND_RECORD_CASH_ONLY=%d\n", cashOnly)
		fmt.Printf("REFUND_RECORD_WECHAT_AMOUNT=%d\n", int(cash.Amount))
		fmt.Printf("REFUND_RECORD_GIFT_AMOUNT=%d\n", int(gift.Amount))
		giftMethod := 0
		if gift.Method == "gift_points" {
			giftMethod = 1
		}
		fmt.Printf("REFUND_RECORD_GIFT_METHOD=%d\n", giftMethod)
		fmt.Printf("REFUND_RECORD_NO_MIXED_WECHAT=%d\n", noMixedWechat)
		fmt.Printf("SETTLEMENT_TOTAL_REFUND_CENTS=%d\n", resp.Data.Settlement.TotalRefund)
		fmt.Printf("SETTLEMENT_CASH_REFUNDABLE_CENTS=%d\n", resp.Data.Settlement.CashRefundable)
		fmt.Printf("SETTLEMENT_GIFT_REFUNDED_CENTS=%d\n", resp.Data.Settlement.GiftPointsRefunded)
	})

	t.Run("gift_only_no_wechat_row", func(t *testing.T) {
		tenantID, userID, order, orderID := seedRefundSplitOrder3584(t)
		addRefundSplitSettlement3584(t, orderID,
			0, 0, models.Cents(250), "wechat_pay", "completed")

		resp := getOrderForRefundSplit3584(t, tenantID, userID, order.ID)

		require.Equal(t, int64(250), resp.Data.Settlement.TotalRefund)
		require.Len(t, resp.Data.RefundRecords, 1, "zero cash component produces no wechat_pay row")
		require.Equal(t, "gift_points", resp.Data.RefundRecords[0].Method)
		require.Equal(t, float64(250), resp.Data.RefundRecords[0].Amount)
		require.Equal(t, float64(250), resp.Data.RefundRecords[0].Breakdown["gift"])
		require.Equal(t, float64(0), resp.Data.RefundRecords[0].Breakdown["cash"])
		require.Equal(t, float64(0), resp.Data.RefundRecords[0].Breakdown["prepaid"])
		for _, row := range resp.Data.RefundRecords {
			require.NotEqual(t, "wechat_pay", row.Method, "gift-only settlement must not emit wechat_pay row")
		}

		giftOnlyNoWechat := 1
		for _, row := range resp.Data.RefundRecords {
			if row.Method == "wechat_pay" {
				giftOnlyNoWechat = 0
			}
		}
		fmt.Printf("REFUND_RECORD_GIFT_ONLY_NO_WECHAT=%d\n", giftOnlyNoWechat)
	})

	t.Run("all_zero_settlement_filtered", func(t *testing.T) {
		tenantID, userID, order, orderID := seedRefundSplitOrder3584(t)
		addRefundSplitSettlement3584(t, orderID,
			0, 0, 0, "wechat_pay", "completed")

		resp := getOrderForRefundSplit3584(t, tenantID, userID, order.ID)

		require.Empty(t, resp.Data.RefundRecords, "all-zero settlement generates no refund rows")
		require.Equal(t, int64(0), resp.Data.Settlement.TotalRefund)
	})

	t.Run("cash_only_compat", func(t *testing.T) {
		tenantID, userID, order, orderID := seedRefundSplitOrder3584(t)
		settlement := addRefundSplitSettlement3584(t, orderID,
			models.Cents(50), 0, 0, "wechat_pay", "completed")

		resp := getOrderForRefundSplit3584(t, tenantID, userID, order.ID)

		require.Len(t, resp.Data.RefundRecords, 1, "cash-only settlement remains one row")
		row := resp.Data.RefundRecords[0]
		require.Equal(t, settlement.ID, row.ID)
		require.Equal(t, "wechat_pay", row.Method)
		require.Equal(t, float64(50), row.Amount)
		require.Equal(t, float64(50), row.Breakdown["cash"])
		require.Equal(t, int64(50), resp.Data.Settlement.TotalRefund)
	})

	t.Run("prepaid_split", func(t *testing.T) {
		tenantID, userID, order, orderID := seedRefundSplitOrder3584(t)
		settlement := addRefundSplitSettlement3584(t, orderID,
			0, models.Cents(70), 0, "prepaid", "completed")

		resp := getOrderForRefundSplit3584(t, tenantID, userID, order.ID)

		require.Len(t, resp.Data.RefundRecords, 1)
		row := resp.Data.RefundRecords[0]
		require.Equal(t, settlement.ID+":prepaid", row.ID)
		require.Equal(t, "prepaid", row.Method)
		require.Equal(t, float64(70), row.Amount)
		require.Equal(t, float64(70), row.Breakdown["prepaid"])
		require.Equal(t, float64(0), row.Breakdown["cash"])
		require.Equal(t, float64(0), row.Breakdown["gift"])
		require.Equal(t, int64(70), resp.Data.Settlement.TotalRefund)
	})
}

// TestCancelOrder_FullGiftPointsRefund_3584 verifies the independent legal path:
// customer cancellation returns the full used gift points (integer points) to
// original batches via refundOrderPoints and does not create a settlement or
// apply the early-return cap-difference method.
func TestCancelOrder_FullGiftPointsRefund_3584(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testfixtures.SetupWechatPayMock(t)

	org, user := uuid.New().String(), uuid.New().String()
	instID, orderID := uuid.New().String(), uuid.New().String()
	require.NoError(t, db.Create(&models.Instrument{
		ID: instID, TenantID: org, OrgID: &org, SN: "CC-3584-" + uuid.New().String()[:8], StockStatus: "rented",
	}).Error)
	order := models.Order{
		ID: orderID, TenantID: org, OrgID: org, UserID: user, InstrumentID: instID,
		Level: "entry", LeaseTerm: 30, Status: models.OrderStatusPaid,
		GiftPointsUsed: models.Cents(300), // 3 points (integer)
		CashPaid:       models.Cents(0),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	payID := uuid.New().String()
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: payID, TenantID: org, UserID: user, OrderID: &orderID,
		OrderType: "rent", Amount: models.Cents(0), Type: "payment", Status: "paid",
		Method: str3584Ptr("gift_points"), OutTradeNo: str3584Ptr("CCGIFT-" + uuid.New().String()[:8]),
		CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)

	batchID := uuid.New().String()
	now := time.Now()
	require.NoError(t, db.Create(&models.PointBatch{
		ID: batchID, UserID: user, SourceType: "signup",
		AmountCents: models.Cents(300), RemainingCents: models.Cents(0),
		AcquiredAt: now, CreatedAt: now, UpdatedAt: now,
	}).Error)
	require.NoError(t, db.Create(&models.PointBatchConsumption{
		ID: uuid.New().String(), TransactionID: payID, BatchID: batchID,
		AmountCents: models.Cents(300), ConsumedAt: now,
	}).Error)

	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.MakeCustomer(org, user)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/orders/:id/cancel-by-user", CancelOrderByCustomer)

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/orders/"+orderID+"/cancel-by-user", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			Breakdown struct {
				GiftUsed    int64 `json:"gift_used"`
				GiftRefund  int64 `json:"gift_refund"`
				TotalRefund int64 `json:"total_refund"`
				CashPaid    int64 `json:"cash_paid"`
				CashRefund  int64 `json:"cash_refund"`
			} `json:"breakdown"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, int64(300), resp.Data.Breakdown.GiftUsed)
	require.Equal(t, int64(300), resp.Data.Breakdown.GiftRefund)
	require.Equal(t, int64(300), resp.Data.Breakdown.TotalRefund)
	require.Equal(t, int64(0), resp.Data.Breakdown.CashPaid)
	require.Equal(t, int64(0), resp.Data.Breakdown.CashRefund)

	var batch models.PointBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	require.Equal(t, models.Cents(300), batch.RemainingCents, "full gift points restored to original batch")

	var settlementRows int64
	require.NoError(t, db.Model(&models.Settlement{}).Where("order_id = ?", orderID).Count(&settlementRows).Error)
	require.Equal(t, int64(0), settlementRows, "cancel path does not create settlement (no cap-difference method)")

	fmt.Printf("CANCEL_GIFT_USED_CENTS=%d\n", resp.Data.Breakdown.GiftUsed)
	fmt.Printf("CANCEL_GIFT_REFUNDED_CENTS=%d\n", resp.Data.Breakdown.GiftRefund)
	fmt.Printf("CANCEL_BATCH_RESTORED_CENTS=%d\n", int(batch.RemainingCents))
	fmt.Printf("CANCEL_SETTLEMENT_ROWS=%d\n", settlementRows)
	fmt.Printf("CANCEL_RESPONSE_TOTAL_REFUND_CENTS=%d\n", resp.Data.Breakdown.TotalRefund)
}
