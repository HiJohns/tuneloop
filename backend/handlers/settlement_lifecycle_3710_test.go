package handlers

import (
	"bytes"
	"context"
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
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

type refundStub3710 struct {
	wechatpay.Client
	calls int
	err   error
	last  wechatpay.RefundParams
}

func (s *refundStub3710) Refund(_ context.Context, p wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	s.calls++
	s.last = p
	if s.err != nil {
		return nil, s.err
	}
	return &wechatpay.RefundResult{RefundID: fmt.Sprintf("wx-3710-%d", s.calls)}, nil
}

func router3710(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	register(r)
	return r
}

func seedBase3710(t *testing.T, stock string) (*gorm.DB, models.User, models.Instrument) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	tid := uuid.NewString()
	uid := uuid.NewString()
	iid := uuid.NewString()
	user := models.User{ID: uid, IAMSub: uid, TenantID: tid, OrgID: tid, Username: "u-" + uid[:8], Status: "active"}
	require.NoError(t, db.Create(&user).Error)
	inst := models.Instrument{ID: iid, TenantID: tid, OrgID: &tid, SN: "SN-" + uid[:8], StockStatus: stock, BaseDailyRate: models.ToCentsPtr(float64Ptr(100))}
	require.NoError(t, db.Create(&inst).Error)
	return db, user, inst
}

const pb3710Shortfall = `{"base_daily_rent":1000,"rent_days":35,"pricing_tiers":[{"days_max":30,"daily_rate":1000,"discount_percent":0},{"days_max":35,"daily_rate":1000,"discount_percent":20}],"tier_segments":[{"tier":1,"days":30,"rate":1000,"discount":1,"subtotal":30000},{"tier":2,"days":5,"rate":1000,"discount":0.8,"subtotal":4000}],"total_amount":34000}`

func seedShortfallOrder3710(t *testing.T, db *gorm.DB, user models.User, inst models.Instrument, status string) models.Order {
	t.Helper()
	start := "2026-08-01"
	end := "2026-09-05"
	ret := time.Date(2026, 9, 5, 12, 0, 0, 0, time.UTC)
	order := models.Order{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
		UserID: user.ID, InstrumentID: inst.ID, Level: "entry", LeaseTerm: 35,
		Status: status, StartDate: &start, EndDate: &end, ReturnedAt: &ret,
		CashPaid: models.FromYuan(200), Deposit: 0, PricingBreakdown: strPtr(pb3710Shortfall),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	return order
}

func seedRefundOrder3710(t *testing.T, db *gorm.DB, user models.User, inst models.Instrument) models.Order {
	t.Helper()
	start := "2026-07-01"
	end := "2026-07-30"
	ret := time.Date(2026, 7, 30, 12, 0, 0, 0, time.UTC)
	pb := `{"base_daily_rent":10000,"rent_days":30,"tiers":[{"days_max":30,"discount_percent":0,"daily_rate":10000}],"tier_segments":[{"tier":1,"days":30,"rate":10000,"discount":1,"subtotal":300000}],"total_amount":300000}`
	order := models.Order{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
		UserID: user.ID, InstrumentID: inst.ID, Level: "entry", LeaseTerm: 30,
		Status: models.OrderStatusDepositRefunding, StartDate: &start, EndDate: &end,
		ReturnedAt: &ret, Deposit: models.FromYuan(500), CashPaid: models.FromYuan(3000),
		PricingBreakdown: strPtr(pb),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	otn := "rent3710" + uuid.NewString()[:8]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "rent", OutTradeNo: &otn, Amount: models.FromYuan(3500),
		Type: "payment", Status: "paid", Method: strPtr("mock"),
	}).Error)
	return order
}

func Test3710_FinalizeCreatesShortfallImmediately(t *testing.T) {
	// AgreeDamage path: finalization creates settlement + pending shortfall
	// immediately, completes the order (shortfall does not block completion),
	// and a repeated agree is idempotent.
	t.Run("agree_damage", func(t *testing.T) {
		db, user, inst := seedBase3710(t, "rented")
		order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusPendingDamageResponse)
		dmg := models.Cents(0)
		report := models.DamageReport{
			ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
			LeaseID: order.ID, InstrumentID: inst.ID, UserID: user.ID,
			DamageAmount: &dmg, Status: "pending",
		}
		require.NoError(t, db.Create(&report).Error)
		r := router3710(testutil.MakeCustomer("", user.IAMSub), func(r *gin.Engine) {
			r.POST("/api/appeals/:id/agree", (&AppealHandler{}).AgreeDamage)
		})
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("POST", "/api/appeals/"+report.ID+"/agree", nil))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var st models.Settlement
		require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error, "settlement snapshot must exist at finalization")
		var rec models.OrderPaymentRecord
		require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").First(&rec).Error)
		require.Equal(t, int64(14000), int64(rec.Amount))
		var after models.Order
		require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
		require.Equal(t, models.OrderStatusCompleted, after.Status)
		// idempotent second agree: no duplicate pending shortfall.
		w2 := httptest.NewRecorder()
		r.ServeHTTP(w2, httptest.NewRequest("POST", "/api/appeals/"+report.ID+"/agree", nil))
		require.Equal(t, http.StatusOK, w2.Code)
		var count int64
		require.NoError(t, db.Model(&models.OrderPaymentRecord{}).Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").Count(&count).Error)
		require.EqualValues(t, 1, count)
		require.Equal(t, int64(14000), int64(rec.Amount))
		_ = st
		fmt.Printf("IMMEDIATE_SHORTFALL=1\n")
		fmt.Printf("SHORTFALL_IDEMPOTENT=1\n")
	})

	// InspectReturn(good) path: finalization creates shortfall immediately.
	t.Run("inspect_return_good", func(t *testing.T) {
		db, user, inst := seedBase3710(t, "rented")
		order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusReturning)
		staffID := uuid.NewString()
		actor := testutil.MakeSiteMember(user.TenantID, user.OrgID, staffID)
		r := router3710(actor, func(r *gin.Engine) {
			r.PUT("/api/warehouse/orders/:id/return-inspect", (&WarehouseHandler{}).InspectReturn)
		})
		body, _ := json.Marshal(map[string]interface{}{
			"instrument_sn": inst.SN, "scan_time": "2026-09-05T12:00:00Z",
			"condition": "good", "notes": "ok", "photos": []string{"/uploads/media/x.jpg"},
		})
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(body)))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var st models.Settlement
		require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
		var rec models.OrderPaymentRecord
		require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").First(&rec).Error)
		var after models.Order
		require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
		require.Equal(t, models.OrderStatusCompleted, after.Status)
	})

	// ResolveAppeal path: finalization creates shortfall immediately.
	t.Run("resolve_appeal", func(t *testing.T) {
		db, user, inst := seedBase3710(t, "rented")
		order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusDamageAppealing)
		dmg := models.Cents(0)
		report := models.DamageReport{
			ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
			LeaseID: order.ID, InstrumentID: inst.ID, UserID: user.ID,
			DamageAmount: &dmg, Status: "appealed",
		}
		require.NoError(t, db.Create(&report).Error)
		appeal := models.Appeal{
			ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
			SiteID: uuid.Nil.String(), Category: "damage", ObjectType: "damage_report",
			ObjectID: report.ID, DamageReportID: &report.ID, UserID: &user.IAMSub,
			Status: "pending", SubmittedAt: time.Now(),
		}
		require.NoError(t, db.Create(&appeal).Error)
		managerID := uuid.NewString()
		r := router3710(testutil.MakeSiteMember(user.TenantID, user.OrgID, managerID), func(r *gin.Engine) {
			r.PUT("/api/appeals/:id/resolve", (&AppealHandler{}).ResolveAppeal)
		})
		body, _ := json.Marshal(map[string]interface{}{"decision": "no_damage", "comment": "无损坏"})
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("PUT", "/api/appeals/"+appeal.ID+"/resolve", bytes.NewReader(body)))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var st models.Settlement
		require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
		var rec models.OrderPaymentRecord
		require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").First(&rec).Error)
	})
}

func Test3710_CompletedOrderExposesPendingShortfall(t *testing.T) {
	db, user, inst := seedBase3710(t, "rented")
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusPendingDamageResponse)
	dmg := models.Cents(0)
	report := models.DamageReport{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
		LeaseID: order.ID, InstrumentID: inst.ID, UserID: user.ID,
		DamageAmount: &dmg, Status: "pending",
	}
	require.NoError(t, db.Create(&report).Error)
	agree := router3710(testutil.MakeCustomer("", user.IAMSub), func(r *gin.Engine) {
		r.POST("/api/appeals/:id/agree", (&AppealHandler{}).AgreeDamage)
	})
	w := httptest.NewRecorder()
	agree.ServeHTTP(w, httptest.NewRequest("POST", "/api/appeals/"+report.ID+"/agree", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	// Completed order must still expose payable_shortfall via GetOrder.
	get := router3710(testutil.MakeCustomer("", user.IAMSub), func(r *gin.Engine) {
		r.GET("/api/orders/:id", GetOrder)
	})
	wg := httptest.NewRecorder()
	get.ServeHTTP(wg, httptest.NewRequest("GET", "/api/orders/"+order.ID, nil))
	require.Equal(t, http.StatusOK, wg.Code, wg.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Status     string `json:"status"`
			Settlement struct {
				PayableShortfall int64 `json:"payable_shortfall"`
			} `json:"settlement"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(wg.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, models.OrderStatusCompleted, resp.Data.Status)
	require.Equal(t, int64(14000), resp.Data.Settlement.PayableShortfall)
	fmt.Printf("COMPLETED_VISIBLE_SHORTFALL=1\n")
}

func Test3710_StaleShortfallReaped(t *testing.T) {
	db, user, inst := seedBase3710(t, "available")
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusCompleted)
	pending := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "payment_shortfall", Amount: models.FromYuan(140),
		Type: "payment", Status: "pending", CreatedAt: time.Now().Add(-time.Hour), UpdatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&pending).Error)
	// Later paid/waived record makes the old pending row historical residue.
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
		OrderID: &order.ID, OrderType: "payment_shortfall", Amount: 0,
		Type: "payment", Status: "paid", Method: strPtr("waived"), CreatedAt: time.Now(),
	}).Error)
	obligations, err := services.ListPendingObligations(db, user.ID, time.Now())
	require.NoError(t, err)
	require.Empty(t, obligations)
	var reloaded models.OrderPaymentRecord
	require.NoError(t, db.Where("id = ?", pending.ID).First(&reloaded).Error)
	require.Equal(t, "closed", reloaded.Status)
	fmt.Printf("STALE_SHORTFALL_REAPED=1\n")
}

func Test3710_RefundLifecycleCallback(t *testing.T) {
	stub := &refundStub3710{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
	t.Cleanup(wechatpay.ResetGlobalForTesting)
	db, user, inst := seedBase3710(t, "rented")
	order := seedRefundOrder3710(t, db, user, inst)
	staffID := uuid.NewString()
	r := router3710(testutil.MakeSiteMember(user.TenantID, user.OrgID, staffID), func(r *gin.Engine) {
		r.POST("/api/orders/:id/refund", (&UserSettlementHandler{}).StaffRefundOrder)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/refund", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var st models.Settlement
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	require.Equal(t, refundStatusRefunding, st.RefundStatus)
	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusDepositRefunding, after.Status)
	require.False(t, after.DepositRefunded, "deposit_refunded must stay false before REFUND.SUCCESS")

	var rr models.OrderRefundRecord
	require.NoError(t, db.Where("order_id = ?", order.ID).Order("created_at DESC").First(&rr).Error)
	require.NotNil(t, rr.OutRefundNo)
	c, _ := gin.CreateTestContext(httptest.NewRecorder())
	c.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
	require.True(t, processRefundCallback(c, &wechatpay.CallbackResult{
		OutRefundNo: *rr.OutRefundNo, RefundID: "wx-3710-cb", EventType: "REFUND.SUCCESS",
	}))
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	require.Equal(t, refundStatusCompleted, st.RefundStatus)
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusCompleted, after.Status)
	require.True(t, after.DepositRefunded)
	var notif models.Notification
	require.NoError(t, db.Where("ref_id = ? AND title = ?", order.ID, settlementNotificationTitle).First(&notif).Error)
	require.Contains(t, notif.Content, "退现金：")
	require.NotContains(t, notif.Content, "仅")
	// duplicate callback must be idempotent (no extra notification).
	c2, _ := gin.CreateTestContext(httptest.NewRecorder())
	c2.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
	require.True(t, processRefundCallback(c2, &wechatpay.CallbackResult{
		OutRefundNo: *rr.OutRefundNo, RefundID: "wx-3710-cb", EventType: "REFUND.SUCCESS",
	}))
	var ncount int64
	require.NoError(t, db.Model(&models.Notification{}).Where("ref_id = ? AND title = ?", order.ID, settlementNotificationTitle).Count(&ncount).Error)
	require.EqualValues(t, 1, ncount)
	fmt.Printf("REFUND_PENDING_UNTIL_CALLBACK=1\n")
	fmt.Printf("REFUND_CALLBACK_COMPLETES=1\n")
}

func Test3710_RefundFailureRetry(t *testing.T) {
	stub := &refundStub3710{err: errors.New("refund api down")}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
	t.Cleanup(wechatpay.ResetGlobalForTesting)
	db, user, inst := seedBase3710(t, "rented")
	order := seedRefundOrder3710(t, db, user, inst)
	staffID := uuid.NewString()
	r := router3710(testutil.MakeSiteMember(user.TenantID, user.OrgID, staffID), func(r *gin.Engine) {
		r.POST("/api/orders/:id/refund", (&UserSettlementHandler{}).StaffRefundOrder)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/refund", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var st models.Settlement
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	require.Equal(t, refundStatusFailed, st.RefundStatus)
	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusDepositRefunding, after.Status)
	require.False(t, after.DepositRefunded)
	var failedNotif models.Notification
	require.NoError(t, db.Where("ref_id = ? AND title = ? AND action_data::jsonb->>'event' = ?", order.ID, settlementNotificationTitle, "settlement_refund_failed").First(&failedNotif).Error)
	require.Contains(t, failedNotif.Content, "退款失败")

	// Retry after transient failure succeeds and waits for callback.
	stub.err = nil
	w2 := httptest.NewRecorder()
	r.ServeHTTP(w2, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/refund", nil))
	require.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	require.Equal(t, refundStatusRefunding, st.RefundStatus)
	var rr models.OrderRefundRecord
	require.NoError(t, db.Where("order_id = ? AND status = ?", order.ID, "pending").Order("created_at DESC").First(&rr).Error)
	c, _ := gin.CreateTestContext(httptest.NewRecorder())
	c.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
	require.True(t, processRefundCallback(c, &wechatpay.CallbackResult{OutRefundNo: *rr.OutRefundNo, RefundID: "wx-3710-retry", EventType: "REFUND.SUCCESS"}))
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusCompleted, after.Status)
	require.True(t, after.DepositRefunded)
	fmt.Printf("REFUND_FAILURE_RETRY=1\n")
}

func Test3710_PointsOnlyCompletes(t *testing.T) {
	testfixtures.SetupWechatPayMock(t)
	db, user, inst := seedBase3710(t, "rented")
	start := "2026-08-01"
	end := "2026-08-10"
	delivered := time.Date(2026, 8, 1, 10, 0, 0, 0, time.UTC)
	returned := time.Date(2026, 8, 1, 12, 0, 0, 0, time.UTC)
	pb := `{"base_daily_rent":100,"rent_days":10,"pricing_tiers":[{"days_max":30,"daily_rate":100,"discount_percent":0}],"tier_segments":[{"tier":1,"days":10,"rate":100,"discount":1,"subtotal":1000}],"total_amount":1000}`
	order := models.Order{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID, UserID: user.ID,
		InstrumentID: inst.ID, Level: "entry", LeaseTerm: 10, Status: models.OrderStatusDepositRefunding,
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
	batch := models.PointBatch{
		ID: uuid.NewString(), UserID: user.ID, SourceType: "signup", AmountCents: 1000,
		RemainingCents: 0, AcquiredAt: time.Now().Add(-time.Hour),
	}
	require.NoError(t, db.Create(&batch).Error)
	require.NoError(t, db.Create(&models.PointBatchConsumption{
		ID: uuid.NewString(), TransactionID: rentRec.ID, BatchID: batch.ID,
		AmountCents: 1000, ConsumedAt: time.Now().Add(-time.Minute),
	}).Error)
	r := router3710(testutil.MakeCustomer(user.TenantID, user.ID), func(r *gin.Engine) {
		r.POST("/api/user/settlements/:id", (&UserSettlementHandler{}).ConfirmSettlement)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/settlements/"+order.ID, bytes.NewBufferString(`{}`)))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var st models.Settlement
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	require.Equal(t, refundStatusCompleted, st.RefundStatus)
	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusCompleted, after.Status)
	require.True(t, after.DepositRefunded)
	var refunds int64
	require.NoError(t, db.Model(&models.OrderRefundRecord{}).Where("order_id = ?", order.ID).Count(&refunds).Error)
	require.Zero(t, refunds, "points-only settlement must not create cash refund record")
	var reloaded models.PointBatch
	require.NoError(t, db.Where("id = ?", batch.ID).First(&reloaded).Error)
	require.Equal(t, models.Cents(900), reloaded.RemainingCents)
	fmt.Printf("POINTS_ONLY_COMPLETED=1\n")
}

func Test3710_DepositRefundedGuarded(t *testing.T) {
	stub := &refundStub3710{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
	t.Cleanup(wechatpay.ResetGlobalForTesting)
	db, user, inst := seedBase3710(t, "rented")
	// Pending shortfall keeps deposit_refunded false even though order completes.
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusPendingDamageResponse)
	dmg := models.Cents(0)
	report := models.DamageReport{ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID, LeaseID: order.ID, InstrumentID: inst.ID, UserID: user.ID, DamageAmount: &dmg, Status: "pending"}
	require.NoError(t, db.Create(&report).Error)
	agree := router3710(testutil.MakeCustomer("", user.IAMSub), func(r *gin.Engine) { r.POST("/api/appeals/:id/agree", (&AppealHandler{}).AgreeDamage) })
	w := httptest.NewRecorder()
	agree.ServeHTTP(w, httptest.NewRequest("POST", "/api/appeals/"+report.ID+"/agree", nil))
	require.Equal(t, http.StatusOK, w.Code)
	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusCompleted, after.Status)
	require.False(t, after.DepositRefunded, "pending shortfall must keep deposit_refunded false")

	// TerminateOrder must not unconditionally set deposit_refunded.
	t.Run("terminate_does_not_set_deposit_refunded", func(t *testing.T) {
		db2, user2, inst2 := seedBase3710(t, "rented")
		start := "2026-08-01"
		end := "2026-08-30"
		order2 := models.Order{
			ID: uuid.NewString(), TenantID: user2.TenantID, OrgID: user2.OrgID,
			UserID: user2.ID, InstrumentID: inst2.ID, Level: "entry", LeaseTerm: 30,
			Status: models.OrderStatusInLease, StartDate: &start, EndDate: &end,
			Deposit: models.FromYuan(500), DepositRefunded: false,
		}
		testfixtures.SeedOrderParents(t, db2, &order2)
		require.NoError(t, db2.Create(&order2).Error)
		r := router3710(testutil.MakeSiteMember(user2.TenantID, user2.OrgID, uuid.NewString()), func(r *gin.Engine) {
			r.POST("/api/orders/:id/terminate", TerminateOrder)
		})
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order2.ID+"/terminate", nil))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var got models.Order
		require.NoError(t, db2.Where("id = ?", order2.ID).First(&got).Error)
		require.False(t, got.DepositRefunded, "terminate must not set deposit_refunded unconditionally")
	})

	// Instrument loss with diff>0 cash refund pending keeps deposit_refunded false
	// until REFUND.SUCCESS callback.
	t.Run("loss_diff_positive_pending", func(t *testing.T) {
		f := setupLossFixture(t)
		instID, orderID := mkLossInstrument(t, f, models.StockStatusRented, true,
			models.OrderStatusShipped, "2026-09-01", "2026-09-20", 10, 5100)
		code, resp := lossPost(t, f, "/instruments/"+instID+"/lost", gin.H{
			"description": "物流丢失", "responsible_party": "logistics", "user_ratio": 0,
			"compensation_cents": 0,
		})
		require.Equal(t, http.StatusOK, code, "resp=%v", resp)
		var order models.Order
		require.NoError(t, f.db.Where("id = ?", orderID).First(&order).Error)
		require.False(t, order.DepositRefunded, "pending loss refund must keep deposit_refunded false")
		var rr models.OrderRefundRecord
		require.NoError(t, f.db.Where("out_refund_no LIKE ?", "loss_re_%").First(&rr).Error)
		require.NotNil(t, rr.OutRefundNo)
		cb, _ := gin.CreateTestContext(httptest.NewRecorder())
		cb.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
		require.True(t, processRefundCallback(cb, &wechatpay.CallbackResult{
			OutRefundNo: *rr.OutRefundNo, RefundID: "wx-loss-r2", EventType: "REFUND.SUCCESS",
		}))
		require.NoError(t, f.db.Where("id = ?", orderID).First(&order).Error)
		require.True(t, order.DepositRefunded)
	})
	fmt.Printf("DEPOSIT_REFUNDED_NOT_PREMATURE=1\n")
}
