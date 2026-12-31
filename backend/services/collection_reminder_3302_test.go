package services

// #3302 R2：催缴通知发送给网点员工/商户管理员（staff 受众），顾客展示名按订单租户组织昵称解析。

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

func TestCollectionReminderDisplayName3302(t *testing.T) {
	t.Setenv("TUNELOOP_DB", serviceTestDBName2949())
	ensureDatabase2949(database.LoadConfig())
	pre := ensureServiceTestDB2949(t)
	for _, m := range []interface{}{&models.InstrumentLevel{}, &models.Category{}} {
		if !pre.Migrator().HasTable(m) {
			require.NoError(t, pre.Migrator().CreateTable(m))
		}
	}
	setupReminderTestDB(t)
	db := database.GetDB()
	if !db.Migrator().HasTable(&models.TenantUserProfile{}) {
		require.NoError(t, db.Migrator().CreateTable(&models.TenantUserProfile{}))
	}

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: orgID,
		Username: "reminder-3302-cust", Status: "active", Name: "顾客个人名", Nickname: "顾客个人昵称", Phone: "13900139302",
	}).Error)
	adminID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: adminID, IAMSub: adminID, TenantID: tenantID, OrgID: orgID,
		Username: "reminder-3302-admin", Status: "active", Role: "OWNER", Name: "管理员",
	}).Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{
		TenantID: tenantID, UserID: userID, Nickname: "顾客组织昵称",
	}).Error)

	orderID := uuid.NewString()
	instrumentID := uuid.NewString()
	require.NoError(t, db.Create(&models.Order{
		ID: orderID, TenantID: tenantID, OrgID: orgID, UserID: userID,
		InstrumentID: instrumentID, Status: models.OrderStatusReturning,
	}).Error)
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: &orgID, UserID: userID,
		OrderID: &orderID, OrderType: "payment_shortfall",
		Amount: models.FromYuan(150), Type: "payment", Status: "pending",
		CreatedAt: time.Now().Add(-30 * time.Hour),
	}).Error)

	s := &CollectionReminderScheduler{db: db}
	require.NoError(t, s.process())

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND action_type = ?", adminID, "collect_reminder").First(&notif).Error)
	require.NotNil(t, notif.ActionData)
	var ad struct {
		CustomerName string `json:"customer_name"`
	}
	require.NoError(t, json.Unmarshal([]byte(*notif.ActionData), &ad))
	ok := notif.Content != "" && strings.Contains(notif.Content, "顾客组织昵称") &&
		!strings.Contains(notif.Content, "顾客个人名") && ad.CustomerName == "顾客组织昵称"
	t.Logf("R2_NOTIFICATION_CUSTOMER_ORG=%d", boolToken3302(ok))
	assert.True(t, ok, "content=%q action_data=%s", notif.Content, *notif.ActionData)
}

func boolToken3302(ok bool) int {
	if ok {
		return 1
	}
	return 0
}
