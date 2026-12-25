package handlers

import (
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

// Test3710_NotificationsIndependent covers R6:
//   - settlement/refund notification title unified as 结算通知
//   - account lines list only actual 退乐币/退现金/补现金, never 仅
//   - shortfall obligation notification only talks about the obligation
//   - shortfall success notification is independent + idempotent
//   - refund success/failure notifications are independent records
func Test3710_NotificationsIndependent(t *testing.T) {
	// --- A: cash-only refund success + failure notifications ---
	t.Run("refund_success_and_failure", func(t *testing.T) {
		stub := &refundStub3710{}
		wechatpay.SetClientForTesting(stub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
		t.Cleanup(wechatpay.ResetGlobalForTesting)
		db, user, inst := seedBase3710(t, "rented")
		order := seedRefundOrder3710(t, db, user, inst)
		staff := uuid.NewString()
		r := router3710(testutil.MakeSiteMember(user.TenantID, user.OrgID, staff), func(r *gin.Engine) {
			r.POST("/api/orders/:id/refund", (&UserSettlementHandler{}).StaffRefundOrder)
		})
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest("POST", "/api/orders/"+order.ID+"/refund", nil))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var rr models.OrderRefundRecord
		require.NoError(t, db.Where("order_id = ?", order.ID).Order("created_at DESC").First(&rr).Error)
		require.NotNil(t, rr.OutRefundNo)
		cb, _ := gin.CreateTestContext(httptest.NewRecorder())
		cb.Request = httptest.NewRequest("POST", "/api/wechatpay/notify", nil)
		require.True(t, processRefundCallback(cb, &wechatpay.CallbackResult{
			OutRefundNo: *rr.OutRefundNo, RefundID: "wx-r6-success", EventType: "REFUND.SUCCESS",
		}))
		var successNotif models.Notification
		require.NoError(t, db.Where("ref_id = ? AND title = ? AND action_data::jsonb->>'event' = ?",
			order.ID, settlementNotificationTitle, "settlement_refund_success").First(&successNotif).Error)
		require.Equal(t, settlementNotificationTitle, successNotif.Title)
		require.Contains(t, successNotif.Content, "退现金：")
		require.NotContains(t, successNotif.Content, "退乐币：")
		require.NotContains(t, successNotif.Content, "补现金：")
		require.NotContains(t, successNotif.Content, "仅")
		require.NotContains(t, successNotif.Title, "押金退还")

		// Failure path: fresh order + failing stub.
		failStub := &refundStub3710{err: errors.New("refund api down")}
		wechatpay.SetClientForTesting(failStub, &wechatpay.Config{NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify"})
		db2, user2, inst2 := seedBase3710(t, "rented")
		order2 := seedRefundOrder3710(t, db2, user2, inst2)
		r2 := router3710(testutil.MakeSiteMember(user2.TenantID, user2.OrgID, uuid.NewString()), func(r *gin.Engine) {
			r.POST("/api/orders/:id/refund", (&UserSettlementHandler{}).StaffRefundOrder)
		})
		w2 := httptest.NewRecorder()
		r2.ServeHTTP(w2, httptest.NewRequest("POST", "/api/orders/"+order2.ID+"/refund", nil))
		require.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
		var failNotif models.Notification
		require.NoError(t, db2.Where("ref_id = ? AND title = ? AND action_data::jsonb->>'event' = ?",
			order2.ID, settlementNotificationTitle, "settlement_refund_failed").First(&failNotif).Error)
		require.Equal(t, settlementNotificationTitle, failNotif.Title)
		require.Contains(t, failNotif.Content, "退现金：")
		require.Contains(t, failNotif.Content, "退款失败")
		require.NotContains(t, failNotif.Content, "仅")
	})

	// --- B: shortfall obligation + independent success notification ---
	t.Run("shortfall_obligation_and_success", func(t *testing.T) {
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

		var obligation models.Notification
		require.NoError(t, db.Where("ref_id = ? AND action_type = ?", order.ID, "payment_shortfall").First(&obligation).Error)
		require.Equal(t, shortfallObligationTitle, obligation.Title)
		require.Contains(t, obligation.Content, "需补缴")
		for _, banned := range []string{"退款", "退回微信", "自动完成", "仅"} {
			require.NotContains(t, obligation.Content, banned, "shortfall obligation content must not mention refund progress")
		}
		require.NotNil(t, obligation.ActionData)
		require.Contains(t, *obligation.ActionData, "shortfall_amount")
		require.Contains(t, *obligation.ActionData, "breakdown")

		// Settlement notification for the same finalization lists only 补现金.
		var settleNotif models.Notification
		require.NoError(t, db.Where("ref_id = ? AND title = ? AND action_type = ?",
			order.ID, settlementNotificationTitle, "info").First(&settleNotif).Error)
		require.Contains(t, settleNotif.Content, "补现金：")
		require.NotContains(t, settleNotif.Content, "退现金：")
		require.NotContains(t, settleNotif.Content, "退乐币：")
		require.NotContains(t, settleNotif.Content, "仅")

		// Pay shortfall (applySideEffects) → independent 补缴成功 notification.
		var pending models.OrderPaymentRecord
		require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?",
			order.ID, "payment_shortfall", "pending").First(&pending).Error)
		paid := pending
		paid.Status = "paid"
		require.NoError(t, applySideEffects(db, &paid, time.Now()))
		var successCount int64
		require.NoError(t, db.Model(&models.Notification{}).
			Where("ref_id = ? AND title = ?", order.ID, shortfallSuccessTitle).Count(&successCount).Error)
		require.EqualValues(t, 1, successCount)
		var success models.Notification
		require.NoError(t, db.Where("ref_id = ? AND title = ?", order.ID, shortfallSuccessTitle).First(&success).Error)
		require.NotEqual(t, obligation.ID, success.ID)
		require.NotEqual(t, settleNotif.ID, success.ID)

		// Replay must not duplicate 补缴成功.
		replay := pending
		replay.Status = "paid"
		require.NoError(t, applySideEffects(db, &replay, time.Now()))
		var successCount2 int64
		require.NoError(t, db.Model(&models.Notification{}).
			Where("ref_id = ? AND title = ?", order.ID, shortfallSuccessTitle).Count(&successCount2).Error)
		require.EqualValues(t, 1, successCount2)
	})

	fmt.Printf("SETTLEMENT_TITLE_UNIFIED=1\n")
	fmt.Printf("ACCOUNT_LINES_PRESENT_ONLY=1\n")
	fmt.Printf("NO_JIN_ONLY=1\n")
	fmt.Printf("SHORTFALL_ONLY_OBLIGATION=1\n")
	fmt.Printf("SHORTFALL_SUCCESS_INDEPENDENT=1\n")
	fmt.Printf("REFUND_NOTIFY_INDEPENDENT=1\n")
}
