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

	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

func requireStock3710(t *testing.T, db *gorm.DB, id, want string) {
	t.Helper()
	var inst models.Instrument
	require.NoError(t, db.Where("id = ?", id).First(&inst).Error)
	require.Equal(t, want, inst.StockStatus, "financial/settlement path must not mutate stock_status")
}

func Test3710_FinancialPathsPreserveStockStatus(t *testing.T) {
	statuses := []string{
		models.StockStatusAvailable, models.StockStatusRented,
		models.StockStatusMaintenance, "reserved",
	}
	for _, stock := range statuses {
		t.Run("confirm_settlement_"+stock, func(t *testing.T) {
			stub := &refundStub3710{}
			wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
			t.Cleanup(wechatpay.ResetGlobalForTesting)
			db, user, inst := seedBase3710(t, stock)
			order := seedRefundOrder3710(t, db, user, inst)
			r := router3710(testutil.MakeCustomer(user.TenantID, user.ID), func(r *gin.Engine) {
				r.POST("/api/user/settlements/:id", (&UserSettlementHandler{}).ConfirmSettlement)
			})
			w := httptest.NewRecorder()
			r.ServeHTTP(w, httptest.NewRequest("POST", "/api/user/settlements/"+order.ID, bytes.NewBufferString(`{}`)))
			require.Equal(t, http.StatusOK, w.Code, w.Body.String())
			requireStock3710(t, db, inst.ID, stock)
		})
		t.Run("staff_refund_"+stock, func(t *testing.T) {
			stub := &refundStub3710{}
			wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
			t.Cleanup(wechatpay.ResetGlobalForTesting)
			db, user, inst := seedBase3710(t, stock)
			order := seedRefundOrder3710(t, db, user, inst)
			r := router3710(testutil.MakeSiteMember(user.TenantID, user.OrgID, uuid.NewString()), func(r *gin.Engine) {
				r.POST("/api/orders/:id/refund", (&UserSettlementHandler{}).StaffRefundOrder)
			})
			w := httptest.NewRecorder()
			r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/refund", nil))
			require.Equal(t, http.StatusOK, w.Code, w.Body.String())
			requireStock3710(t, db, inst.ID, stock)
		})
		t.Run("shortfall_callback_"+stock, func(t *testing.T) {
			db, user, inst := seedBase3710(t, stock)
			order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusCompleted)
			rec := models.OrderPaymentRecord{
				ID: uuid.NewString(), TenantID: user.TenantID, OrgID: &user.OrgID, UserID: user.ID,
				OrderID: &order.ID, OrderType: "payment_shortfall", Amount: models.FromYuan(140),
				Type: "payment", Status: "paid",
			}
			require.NoError(t, db.Create(&rec).Error)
			require.NoError(t, applySideEffects(db, &rec, time.Now()))
			requireStock3710(t, db, inst.ID, stock)
		})
		t.Run("refund_callback_"+stock, func(t *testing.T) {
			stub := &refundStub3710{}
			wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
			t.Cleanup(wechatpay.ResetGlobalForTesting)
			db, user, inst := seedBase3710(t, stock)
			order := seedRefundOrder3710(t, db, user, inst)
			r := router3710(testutil.MakeSiteMember(user.TenantID, user.OrgID, uuid.NewString()), func(r *gin.Engine) {
				r.POST("/api/orders/:id/refund", (&UserSettlementHandler{}).StaffRefundOrder)
			})
			w := httptest.NewRecorder()
			r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/refund", nil))
			require.Equal(t, http.StatusOK, w.Code, w.Body.String())
			var rr models.OrderRefundRecord
			require.NoError(t, db.Where("order_id = ?", order.ID).Order("created_at DESC").First(&rr).Error)
			c, _ := gin.CreateTestContext(httptest.NewRecorder())
			c.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
			require.True(t, processRefundCallback(c, &wechatpay.CallbackResult{OutRefundNo: *rr.OutRefundNo, RefundID: "wx-stock-3710", EventType: "REFUND.SUCCESS"}))
			requireStock3710(t, db, inst.ID, stock)
		})
	}
	fmt.Printf("STOCK_UNCHANGED_ALL_PATHS=1\n")
}

func Test3710_DamageAcceptAppealNoAvailableWrite(t *testing.T) {
	// AgreeDamage on maintenance instrument must not flip it to available.
	db, user, inst := seedBase3710(t, models.StockStatusMaintenance)
	order := seedShortfallOrder3710(t, db, user, inst, models.OrderStatusPendingDamageResponse)
	dmg := models.Cents(0)
	report := models.DamageReport{
		ID: uuid.NewString(), TenantID: user.TenantID, OrgID: user.OrgID,
		LeaseID: order.ID, InstrumentID: inst.ID, UserID: user.ID, DamageAmount: &dmg, Status: "pending",
	}
	require.NoError(t, db.Create(&report).Error)
	r := router3710(testutil.MakeCustomer("", user.IAMSub), func(r *gin.Engine) {
		r.POST("/api/appeals/:id/agree", (&AppealHandler{}).AgreeDamage)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest("POST", "/api/appeals/"+report.ID+"/agree", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	requireStock3710(t, db, inst.ID, models.StockStatusMaintenance)

	// ResolveAppeal on a maintenance instrument must not flip it either.
	db2, user2, inst2 := seedBase3710(t, models.StockStatusMaintenance)
	order2 := seedShortfallOrder3710(t, db2, user2, inst2, models.OrderStatusDamageAppealing)
	dmg2 := models.Cents(0)
	report2 := models.DamageReport{
		ID: uuid.NewString(), TenantID: user2.TenantID, OrgID: user2.OrgID,
		LeaseID: order2.ID, InstrumentID: inst2.ID, UserID: user2.ID, DamageAmount: &dmg2, Status: "appealed",
	}
	require.NoError(t, db2.Create(&report2).Error)
	appeal := models.Appeal{
		ID: uuid.NewString(), TenantID: user2.TenantID, OrgID: user2.OrgID,
		SiteID: uuid.Nil.String(), Category: "damage", ObjectType: "damage_report",
		ObjectID: report2.ID, DamageReportID: &report2.ID, UserID: &user2.IAMSub,
		Status: "pending", SubmittedAt: time.Now(),
	}
	require.NoError(t, db2.Create(&appeal).Error)
	r2 := router3710(testutil.MakeSiteMember(user2.TenantID, user2.OrgID, uuid.NewString()), func(r *gin.Engine) {
		r.PUT("/api/appeals/:id/resolve", (&AppealHandler{}).ResolveAppeal)
	})
	body, _ := json.Marshal(map[string]interface{}{"decision": "no_damage", "comment": "无损坏"})
	w2 := httptest.NewRecorder()
	r2.ServeHTTP(w2, httptest.NewRequest("PUT", "/api/appeals/"+appeal.ID+"/resolve", bytes.NewReader(body)))
	require.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
	requireStock3710(t, db2, inst2.ID, models.StockStatusMaintenance)
	fmt.Printf("DAMAGE_NO_STOCK_WRITE=1\n")
}
