package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func Test3710_ObligationPredicateOnlyTwoTypes(t *testing.T) {
	db, user, inst := seedBase3710(t, "rented")
	// 1) real pending payment_shortfall: record.user_id is deliberately a
	// foreign IAM-sub value; the predicate must join orders.user_id.
	shortOrder := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusCompleted)
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID,
		UserID: uuid.NewString(), OrderID: &shortOrder.ID,
		OrderType: "payment_shortfall", Amount: models.FromYuan(123.45),
		Type: "payment", Status: "pending", CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)
	// 2) expired order + 3) in_lease with end_date before today fallback.
	expired := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusExpired)
	yesterday := time.Now().AddDate(0, 0, -1).Format("2006-01-02")
	overdueLease := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusInLease)
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", overdueLease.ID).Update("end_date", yesterday).Error)
	// 4) in_lease future end_date is not overdue.
	futureLease := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusInLease)
	future := time.Now().AddDate(0, 0, 10).Format("2006-01-02")
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", futureLease.ID).Update("end_date", future).Error)
	// 5) excluded pending types: damage/loss/repair/renewal/unpaid.
	for _, typ := range []string{"damage", "loss", "repair", "renewal"} {
		require.NoError(t, db.Create(&models.OrderPaymentRecord{
			ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
			OrderID: &futureLease.ID, OrderType: typ, Amount: models.FromYuan(9),
			Type: "payment", Status: "pending", CreatedAt: time.Now(), UpdatedAt: time.Now(),
		}).Error)
	}

	items, err := services.ListPendingObligations(db, user.ID, time.Now())
	require.NoError(t, err)
	var shortItems, overdueItems int
	shortOK := false
	overdueExpired := false
	overdueLeaseSeen := false
	for _, it := range items {
		switch it.Type {
		case "payment_shortfall":
			shortItems++
			if it.OrderID == shortOrder.ID && it.Amount == 12345 {
				shortOK = true
			}
		case "overdue_order":
			overdueItems++
			if it.OrderID == expired.ID {
				overdueExpired = true
			}
			if it.OrderID == overdueLease.ID {
				overdueLeaseSeen = true
			}
		}
		if it.OrderID == futureLease.ID && it.Type != "overdue_order" {
			// futureLease only has excluded pending types; it must not appear.
			t.Fatalf("excluded pending type leaked into obligations: %+v", it)
		}
	}
	require.Equal(t, 1, shortItems)
	require.True(t, shortOK, "pending payment_shortfall amount/join must be included")
	require.Equal(t, 2, overdueItems)
	require.True(t, overdueExpired)
	require.True(t, overdueLeaseSeen)
	require.Len(t, items, 3)
	fmt.Printf("OBLIGATION_ONLY_TWO_TYPES=1\n")
}

func Test3710_ObligationJoinsOrderUser(t *testing.T) {
	db, user, inst := seedBase3710(t, "rented")
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusCompleted)
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID,
		UserID: uuid.NewString(), OrderID: &order.ID,
		OrderType: "payment_shortfall", Amount: models.FromYuan(50),
		Type: "payment", Status: "pending", CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)
	items, err := services.ListPendingObligations(db, user.ID, time.Now())
	require.NoError(t, err)
	require.Len(t, items, 1)
	require.Equal(t, "payment_shortfall", items[0].Type)
	require.Equal(t, order.ID, items[0].OrderID)
	fmt.Printf("OBLIGATION_JOIN_BY_ORDER_USER=1\n")
}

func Test3710_ObligationQueryFailClosed(t *testing.T) {
	db, user, _ := seedBase3710(t, "rented")
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := services.ListPendingObligations(db.WithContext(ctx), user.ID, time.Now())
	require.Error(t, err)
	fmt.Printf("OBLIGATION_FAIL_CLOSED=1\n")
}

func Test3710_AccountCancelObligationGate(t *testing.T) {
	// Expired order must block account cancellation with 40922 overdue_order.
	f := seedUser3168(t, "active")
	db := database.GetDB()
	order := seedOrder3168(t, db, f, models.OrderStatusExpired)
	_ = order
	resp := cancel3168(t, newFakeCancelIAM3168(), customerActor3168(f), `{}`)
	require.Equal(t, http.StatusConflict, resp.status, resp.raw)
	require.Equal(t, 40922, resp.code, resp.raw)
	data, _ := resp.body["data"].(map[string]interface{})
	items, _ := data["items"].([]interface{})
	foundOverdue := false
	for _, raw := range items {
		item, _ := raw.(map[string]interface{})
		if item["type"] == "overdue_order" {
			foundOverdue = true
		}
	}
	require.True(t, foundOverdue, "40922 must include overdue_order: %s", resp.raw)

	// renewal pending is excluded by the unified predicate (and does not block).
	f2 := seedUser3168(t, "active")
	db2 := database.GetDB()
	order2 := seedOrder3168(t, db2, f2, models.OrderStatusCompleted)
	require.NoError(t, db2.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: f2.tenantID, UserID: f2.localID, OrderID: &order2,
		OrderType: "renewal", Amount: models.FromYuan(50), Type: "payment", Status: "pending",
		CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)
	items2, err := loadAccountCancelUnsettledBills(db2, f2.localID)
	require.NoError(t, err)
	require.Empty(t, items2, "renewal pending must not be a 40922 obligation")
	fmt.Printf("ACCOUNT_CANCEL_BLOCKS=1\n")
}

func Test3710_CreateOrderAndBatchObligationGate(t *testing.T) {
	db, user, inst := seedBase3710(t, "rented")
	// Expired order gives user a pending overdue obligation.
	seedShortfallOrder3710(t, db, user, inst, models.OrderStatusExpired)
	handler := NewUserRentalHandler()
	router := router3710(testutil.MakeOrderingCustomer(user.IAMSub), func(r *gin.Engine) {
		r.POST("/api/user/orders", handler.CreateOrder)
		r.POST("/api/user/orders/batch", handler.BatchCreateOrder)
	})
	body := map[string]interface{}{
		"instrument_id": uuid.NewString(), "start_date": "2026-12-24", "end_date": "2026-12-26",
		"rent_days": 3, "deposit_tier": "full", "deposit_credit_path": "internal",
	}
	raw, _ := json.Marshal(body)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/orders", bytes.NewReader(raw)))
	require.Equal(t, http.StatusConflict, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Reason string                   `json:"reason"`
			Count  int                      `json:"count"`
			Items  []map[string]interface{} `json:"items"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 40922, resp.Code)
	require.Equal(t, "pending_obligations", resp.Data.Reason)
	require.GreaterOrEqual(t, resp.Data.Count, 1)
	require.NotEmpty(t, resp.Data.Items)

	batch := map[string]interface{}{"items": []map[string]interface{}{{
		"instrument_id": uuid.NewString(), "start_date": "2026-12-24", "end_date": "2026-12-26", "rent_days": 3,
	}}, "deposit_tier": "full", "deposit_credit_path": "internal"}
	rawBatch, _ := json.Marshal(batch)
	w2 := httptest.NewRecorder()
	router.ServeHTTP(w2, httptest.NewRequest("POST", "/api/user/orders/batch", bytes.NewReader(rawBatch)))
	require.Equal(t, http.StatusConflict, w2.Code, w2.Body.String())
	require.Contains(t, w2.Body.String(), `"code":40922`)
	require.Contains(t, w2.Body.String(), `"pending_obligations"`)
	var orders int64
	require.NoError(t, db.Model(&models.Order{}).Where("user_id = ?", user.ID).Count(&orders).Error)
	require.EqualValues(t, 1, orders, "blocked new orders must not persist")
	fmt.Printf("CREATE_ORDER_BLOCKS=1\n")
	fmt.Printf("BATCH_CREATE_BLOCKS=1\n")
}

func Test3710_RenewalPromptDoesNotBlock(t *testing.T) {
	db, user, inst := seedBase3710(t, "rented")
	start := time.Now().AddDate(0, 0, -40).Format("2006-01-02")
	end := time.Now().AddDate(0, 0, -1).Format("2006-01-02")
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusExpired)
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", order.ID).
		Updates(map[string]interface{}{"start_date": start, "end_date": end}).Error)
	// Pending shortfall too, so prompt has multiple obligations but does not block.
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "payment_shortfall", Amount: models.FromYuan(10),
		Type: "payment", Status: "pending", CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)

	r := router3710(testutil.MakeCustomer("", user.IAMSub), func(r *gin.Engine) {
		r.POST("/api/orders/:id/renewal/calculate", CalculateRenewal)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/renewal/calculate", bytes.NewBufferString(`{"additional_days":30}`)))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			HasPendingObligations bool                         `json:"has_pending_obligations"`
			PendingObligations    []services.PendingObligation `json:"pending_obligations"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.True(t, resp.Data.HasPendingObligations)
	require.NotEmpty(t, resp.Data.PendingObligations)

	// Renewal side effects transition expired -> in_lease and clear overdue obligation.
	days := 30
	meta := `{"additional_days":30,"order_id":"` + order.ID + `","out_trade_no":"rn3710"}`
	rec := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.IAMSub,
		OrderID: &order.ID, OrderType: "renewal", Amount: models.FromYuan(10),
		Type: "payment", Status: "paid", Days: &days, RawResponse: &meta,
	}
	require.NoError(t, db.Create(&rec).Error)
	require.NoError(t, applyRenewalSideEffects(db, &rec, time.Now()))
	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusInLease, after.Status)
	obligations, err := services.ListPendingObligations(db, user.ID, time.Now())
	require.NoError(t, err)
	for _, it := range obligations {
		require.False(t, it.Type == "overdue_order" && it.OrderID == order.ID, "renewal must clear overdue obligation")
	}
	fmt.Printf("RENEWAL_PROMPT_NO_BLOCK=1\n")
	fmt.Printf("RENEWAL_CLEARS_EXPIRED=1\n")
}

func Test3710_ClosedPrepayAttemptKeepsObligation(t *testing.T) {
	db, user, inst := seedBase3710(t, "available")
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusCompleted)
	obligationCreated := time.Now().Add(-2 * time.Hour)
	obligation := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "payment_shortfall", Amount: models.FromYuan(140),
		Type: "payment", Status: "pending", CreatedAt: obligationCreated, UpdatedAt: obligationCreated,
	}
	require.NoError(t, db.Create(&obligation).Error)
	// A later prepay attempt (out_trade_no set) timed out and the scheduler
	// marked it closed. It is not settlement evidence and must not reap the
	// real pending obligation.
	outTradeNo := "paymentshortf" + uuid.NewString()[:8]
	attempt := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "payment_shortfall", OutTradeNo: &outTradeNo,
		Amount: models.FromYuan(140), Type: "payment", Status: "closed",
		CreatedAt: time.Now().Add(-time.Hour), UpdatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&attempt).Error)

	items, err := services.ListPendingObligations(db, user.ID, time.Now())
	require.NoError(t, err)
	require.Len(t, items, 1, "timeout-closed prepay attempt must not hide the real obligation")
	require.Equal(t, "payment_shortfall", items[0].Type)
	require.Equal(t, order.ID, items[0].OrderID)
	require.Equal(t, int64(14000), items[0].Amount)
	var reloaded models.OrderPaymentRecord
	require.NoError(t, db.Where("id = ?", obligation.ID).First(&reloaded).Error)
	require.Equal(t, "pending", reloaded.Status, "real pending obligation must not be reaped")

	handler := NewUserRentalHandler()
	router := router3710(testutil.MakeOrderingCustomer(user.IAMSub), func(r *gin.Engine) {
		r.POST("/api/user/orders", handler.CreateOrder)
	})
	body := map[string]interface{}{
		"instrument_id": uuid.NewString(), "start_date": "2026-12-24", "end_date": "2026-12-26",
		"rent_days": 3, "deposit_tier": "full", "deposit_credit_path": "internal",
	}
	raw, _ := json.Marshal(body)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/orders", bytes.NewReader(raw)))
	require.Equal(t, http.StatusConflict, w.Code, w.Body.String())
	require.Contains(t, w.Body.String(), `"code":40922`)
	require.Contains(t, w.Body.String(), `"pending_obligations"`)
	fmt.Printf("CLOSED_ATTEMPT_KEEPS_OBLIGATION=1\n")
}
