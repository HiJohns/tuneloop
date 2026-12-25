package services

import (
	"fmt"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

func Test3710_DepositRefundSchedulerNoPrematureMutation(t *testing.T) {
	db := ensureServiceTestDB2949(t)
	require.NoError(t, db.AutoMigrate(&models.Tenant{}, &models.User{}, &models.Instrument{}, &models.Order{}, &models.Settlement{}, &models.Notification{}))
	require.NoError(t, db.Exec(`ALTER TABLE users ADD COLUMN IF NOT EXISTS iam_sub VARCHAR(255) NOT NULL DEFAULT ''`).Error)
	tid := uuid.NewString()
	uid := uuid.NewString()
	iid := uuid.NewString()
	require.NoError(t, db.Create(&models.Tenant{ID: tid, Name: "T3710"}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: uid, IAMSub: uid, TenantID: tid, OrgID: tid, Username: "sched-" + uid[:8], Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Instrument{
		ID: iid, TenantID: tid, OrgID: &tid, SN: "SN-SCHED-" + uid[:8],
		StockStatus: models.StockStatusRented,
	}).Error)
	start := time.Now().AddDate(0, 0, -30).Format("2006-01-02")
	end := time.Now().AddDate(0, 0, -1).Format("2006-01-02")
	order := models.Order{
		ID: uuid.NewString(), TenantID: tid, OrgID: tid, UserID: uid, InstrumentID: iid,
		Level: "entry", LeaseTerm: 30, Status: models.OrderStatusDepositRefunding,
		StartDate: &start, EndDate: &end, Deposit: models.FromYuan(500), CashPaid: models.FromYuan(3000),
		DepositRefunded: false,
	}
	require.NoError(t, db.Create(&order).Error)
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", order.ID).
		UpdateColumn("updated_at", time.Now().Add(-48*time.Hour)).Error)
	require.NoError(t, db.Create(&models.Settlement{
		ID: uuid.NewString(), OrderID: order.ID, RefundStatus: refundStatusRefundingForTest3710,
		CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)

	s := &DepositRefundScheduler{db: db}
	require.NoError(t, s.ProcessOnce())

	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	require.Equal(t, models.OrderStatusDepositRefunding, after.Status, "scheduler must not close order before REFUND.SUCCESS")
	require.False(t, after.DepositRefunded, "scheduler must not mark deposit_refunded prematurely")
	var inst models.Instrument
	require.NoError(t, db.Where("id = ?", iid).First(&inst).Error)
	require.Equal(t, models.StockStatusRented, inst.StockStatus, "scheduler must not mutate stock_status")
	var notifs int64
	require.NoError(t, db.Model(&models.Notification{}).Where("ref_id = ?", order.ID).Count(&notifs).Error)
	require.Zero(t, notifs, "scheduler must not emit premature settlement notification")
	fmt.Printf("SCHEDULER_NO_PREMATURE_MUTATION=1\n")
	fmt.Printf("DEPOSIT_REFUNDED_GUARDED=1\n")
}

const refundStatusRefundingForTest3710 = "refunding"
