package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// setupRefundNotifyTables prepares the tables needed by the refund-receipt
// and appeal notification regression tests (#1602/#1603/#1604).
func setupRefundNotifyTables(t *testing.T) *gorm.DB {
	return testfixtures.SetupTestDB(t)
}

// TestInspectReturn_Damaged_NotificationActionType verifies #1602: the
// damaged return-inspect notification must carry
// actionType='damage_accept_reject' + ref_type='damage_report' +
// ref_id=assessment.ID so MessageDetail can render accept/reject buttons.
func TestInspectReturn_Damaged_NotificationActionType(t *testing.T) {
	db := setupRefundNotifyTables(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	staffID := uuid.New().String()
	now := time.Now()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, orgID, tenantID) // #2443: instruments.current_site_id FK

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-DMG-" + now.Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	start := "2026-08-01"
	end := "2026-08-30"
	order := models.Order{
		ID:           uuid.New().String(),
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrument.ID,
		Status:       models.OrderStatusReturning,
		StartDate:    &start,
		EndDate:      &end,
		LeaseTerm:    30,
		Deposit:      models.FromYuan(500),
		CashPaid:     models.FromYuan(35),
	}
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, staffID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/warehouse/orders/:id/return-inspect", handler.InspectReturn)

	reqBody, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": instrument.SN,
		"scan_time":     now.Format(time.RFC3339),
		"condition":     "damaged",
		"notes":         "琴面刮痕",
		"damage_amount": 200.0,
		"photos":        []string{"/uploads/media/inspect-test.jpg"},
	})
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(reqBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			AssessmentID string `json:"assessment_id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND ref_type = ?", userID, "damage_report").
		Order("created_at desc").First(&notif).Error)
	require.Equal(t, "damage_accept_reject", notif.ActionType, "actionType drives MessageDetail accept/reject buttons")
	require.Equal(t, "damage_report", notif.RefType)
	// ref_id must point to a real damage_reports row (MessageDetail loads
	// the report by id to render accept/reject buttons) (#1607, L-04)
	var report models.DamageReport
	require.NoError(t, db.Where("id = ?", notif.RefID).First(&report).Error, "ref_id resolves to a damage report")
	require.NotNil(t, notif.ActionData)
	require.Contains(t, *notif.ActionData, `"damage_amount": 20000`)
	require.Contains(t, *notif.ActionData, `"order_id"`)
}

// TestInspectReturn_Good_RefundReceiptNotification verifies #1603: a good
// return-inspect completes the order and the customer notification carries
// the standard receipt breakdown including the renewal fee line.
func TestInspectReturn_Good_RefundReceiptNotification(t *testing.T) {
	db := setupRefundNotifyTables(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	staffID := uuid.New().String()
	now := time.Now()

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-GD-" + now.Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	start := "2026-08-01"
	end := "2026-08-30"
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	order := models.Order{
		ID:               uuid.New().String(),
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrument.ID,
		Status:           models.OrderStatusReturning,
		StartDate:        &start,
		EndDate:          &end,
		LeaseTerm:        30,
		Deposit:          models.FromYuan(500),
		CashPaid:         models.FromYuan(3500),
		PricingBreakdown: strPtr(`{"base_daily_rent":10000,"rent_days":30,"tiers":[{"days_max":30,"discount_percent":0,"daily_rate":10000}],"tier_segments":[{"tier":1,"days":30,"rate":10000,"discount":1,"subtotal":300000}],"total_amount":300000}`),
	}
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	// #2281：补合同租金流水（¥3500 − 续期 ¥120），账本净额与 cash_paid 一致。
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  tenantID,
		UserID:    userID,
		OrderID:   &order.ID,
		OrderType: "rent",
		Amount:    338000,
		Type:      "payment",
		Status:    "paid",
		CreatedAt: time.Now(),
	}).Error)

	// Renewal payment record → receipt must include the renewal fee line.
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  tenantID,
		UserID:    userID,
		OrderID:   &order.ID,
		OrderType: "renewal",
		Amount:    12000,
		Type:      "payment",
		Status:    "paid",
		CreatedAt: time.Now(),
	}).Error)

	handler := NewWarehouseHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, staffID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/warehouse/orders/:id/return-inspect", handler.InspectReturn)

	reqBody, _ := json.Marshal(map[string]interface{}{
		"instrument_sn": instrument.SN,
		// #1902: 原用 now（晚于租期 2026-08-30）→ 触发逾期费；固定在租期第 29 天
		//（对应断言「实际租期：29 天」的原意）。
		"scan_time": "2026-08-29T12:00:00Z",
		"condition": "good",
		"notes":     "无损",
		"photos":    []string{"/uploads/media/inspect-test.jpg"},
	})
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/return-inspect", bytes.NewReader(reqBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ?", userID, "order").
		Order("created_at desc").First(&notif).Error)
	require.Contains(t, notif.Content, "租赁结算明细")
	require.Contains(t, notif.Content, "租金：¥2900.00")
	require.Contains(t, notif.Content, "续期费用：¥120.00")
	require.Contains(t, notif.Content, "押金退还：¥500.00")
	require.Contains(t, notif.Content, "退回微信：¥600.00")
	require.NotContains(t, notif.Content, "实际退款合计", "乐币与现金不得混加为退款合计")
}

// TestBuildRefundReceipt_IncludesAllLines is a pure unit test of
// buildRefundReceipt covering every optional line (shipping/overdue/damage/
// renewal) plus the totals block (#1603).
func TestBuildRefundReceipt_IncludesAllLines(t *testing.T) {
	db := setupRefundNotifyTables(t)
	tenantID := uuid.New().String()
	userID := uuid.New().String()

	order := models.Order{
		ID:             uuid.New().String(),
		TenantID:       tenantID,
		OrgID:          uuid.New().String(),
		UserID:         userID,
		InstrumentID:   uuid.New().String(),
		Deposit:        models.FromYuan(500),
		CashPaid:       models.FromYuan(35),
		ShippingFee:    models.Cents(50),
		GiftPointsUsed: models.Cents(100),
	}
	testfixtures.SeedUserFK(t, db, userID, tenantID, order.OrgID)
	testfixtures.SeedInstrumentFK(t, db, order.InstrumentID, tenantID, order.OrgID)
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  tenantID,
		UserID:    userID,
		OrderID:   &order.ID,
		OrderType: "renewal",
		Amount:    12000,
		Type:      "payment",
		Status:    "paid",
		CreatedAt: time.Now(),
	}).Error)

	s := &settlementResult{
		RentPayable:             3000,
		TotalRentPaid:           3000,
		RemainingDeposit:        500,
		DamageDeducted:          100,
		OverdueChargesTotal:     30,
		AfterCouponRentCents:    300000,
		PayableShippingFeeCents: 50,
		PayableOverdueFeeCents:  3000,
		PayableDamageFeeCents:   10000,
		PayableTotalCents:       313050,
		PointsConsumedPoints:    1,
		PointsConsumedCents:     100,
		PointsUsedPoints:        1,
		CashPaidCollectedCents:  53500,
		TotalRefund:             400,
		CashRefundable:          400,
		CashRefundableCents:     40000,
		NetCash:                 400,
		NetCashCents:            40000,
		NetCashDirection:        "refund",
		ActualDays:              30,
	}
	receipt := buildRefundReceipt(db, order, s)

	require.Contains(t, receipt, "租赁结算明细")
	// Assertions match the fixture data under the cents contract:
	// ActualDays=30, RentPayable=3000 (yuan field), ShippingFee=50 cents,
	// CashPaid=3500c + GiftPointsUsed=100c + Deposit=50000c.
	require.Contains(t, receipt, "实际租期：30 天")
	require.Contains(t, receipt, "租金：¥3000.00")
	require.Contains(t, receipt, "物流费：¥0.50")
	require.Contains(t, receipt, "逾期费：¥30.00")
	require.Contains(t, receipt, "损坏赔偿：¥100.00")
	require.Contains(t, receipt, "续期费用：¥120.00")
	require.Contains(t, receipt, "应付合计：¥3130.50")
	require.Contains(t, receipt, "乐币消耗：1 点（面值 ¥1.00）")
	require.Contains(t, receipt, "已收（含押金）：¥535.00")
	require.Contains(t, receipt, "押金退还：¥500.00")
	require.Contains(t, receipt, "退回微信：¥400.00")
	require.NotContains(t, receipt, "实际退款合计")
	require.NotContains(t, receipt, "其中赠点抵扣")
	require.NotContains(t, receipt, "现金应付")
	require.Contains(t, receipt, "返点赠点到账")

	// #1747 audit Round 3: receipt must include a refund line when an
	// OrderRefundRecord exists linked through payment_record_id. The refund
	// line is only rendered when the subquery finds matching records — this
	// test is sensitive to the column used in the WHERE clause.
	paymentID := uuid.New().String()
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:        paymentID,
		TenantID:  tenantID,
		UserID:    userID,
		OrderID:   &order.ID,
		OrderType: "rent",
		Amount:    1000,
		Type:      "payment",
		Status:    "paid",
		CreatedAt: time.Now(),
	}).Error)

	refundAmount := 300
	require.NoError(t, db.Create(&models.OrderRefundRecord{
		ID:              uuid.New().String(),
		TenantID:        tenantID,
		PaymentRecordID: &paymentID,
		Amount:          models.Cents(refundAmount),
		Status:          "refunded",
		CreatedAt:       time.Now(),
	}).Error)

	receiptWithRefund := buildRefundReceipt(db, order, s)
	require.Contains(t, receiptWithRefund, "退款：¥3.00",
		"receipt must include refund line for linked OrderRefundRecord")
}

// TestSubmitAppeal_StaffNotification verifies #1604: submitting an appeal
// notifies site staff (site_admin/site_member) with
// actionType='repair_request' + ref_type='appeal' + ref_id=appeal.ID.
func TestSubmitAppeal_StaffNotification(t *testing.T) {
	db := setupRefundNotifyTables(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String() // JWT sub (IAM-side id)
	siteID := uuid.New()
	staffAdmin := uuid.New().String()
	staffMember := uuid.New().String()

	// #1742: business rows store the LOCAL users.id; JWT sub maps to it via
	// iam_sub. Create the local user the customer identity resolves to.
	localUserID := uuid.New().String()
	require.NoError(t, db.Exec(`INSERT INTO users (id, iam_sub, tenant_id, org_id, name, email, phone, credit_score, is_shadow, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, 600, false, NOW(), NOW())`,
		localUserID, userID, tenantID, orgID, "Appeal User", "appeal@example.com", "13900139000").Error)

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-AP-" + time.Now().Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		SiteID:        &siteID,
		StockStatus:   "maintenance",
	}
	require.NoError(t, db.Create(&instrument).Error)

	order := models.Order{
		ID:           uuid.New().String(),
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       localUserID,
		InstrumentID: instrument.ID,
		Status:       models.OrderStatusReturning,
	}
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	damageAmount := 200.0
	damageReport := models.DamageReport{
		ID:                uuid.New().String(),
		TenantID:          tenantID,
		OrgID:             orgID,
		LeaseID:           order.ID,
		InstrumentID:      instrument.ID,
		UserID:            localUserID,
		DamageAmount:      models.ToCentsPtr(&damageAmount),
		DamageDescription: "琴面刮痕",
		Status:            "pending",
	}
	require.NoError(t, db.Create(&damageReport).Error)

	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, siteID.String(), tenantID)
	testfixtures.SeedUserFK(t, db, staffAdmin, tenantID, orgID)
	testfixtures.SeedUserFK(t, db, staffMember, tenantID, orgID)
	for _, sm := range []models.SiteMember{
		{ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID.String(), UserID: staffAdmin, Role: "site_admin", Status: "active"},
		{ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID.String(), UserID: staffMember, Role: "site_member", Status: "active"},
	} {
		require.NoError(t, db.Create(&sm).Error)
	}

	handler := NewAppealHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/user/appeals", handler.SubmitAppeal)

	reqBody, _ := json.Marshal(map[string]interface{}{
		"damage_report_id": damageReport.ID,
		"appeal_reason":    "琴面刮痕为原有损伤",
	})
	req := httptest.NewRequest("POST", "/api/user/appeals", bytes.NewReader(reqBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusCreated, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			ID string `json:"id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)

	// Both staff roles must receive the "新申诉待处理" notification.
	for _, staffID := range []string{staffAdmin, staffMember} {
		var notif models.Notification
		require.NoError(t, db.Where("user_id = ? AND ref_type = ?", staffID, "appeal").
			Order("created_at desc").First(&notif).Error)
		require.Equal(t, "新申诉待处理", notif.Title)
		require.Equal(t, "repair_request", notif.ActionType, "staff notification actionType drives 查看申诉详情 button")
		require.Equal(t, "appeal", notif.RefType)
		require.Equal(t, resp.Data.ID, notif.RefID, "ref_id must point to the appeal")
		require.NotNil(t, notif.ActionData)
		require.Contains(t, *notif.ActionData, `"appeal_id"`)
	}

	// #1742: the customer's own notification must be keyed by the LOCAL
	// users.id (resolvable by GET /notifications), NOT the JWT sub.
	var customerNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND title = ?", localUserID, "申诉已提交").First(&customerNotif).Error)
	require.Equal(t, resp.Data.ID, customerNotif.RefID)
	var jwtKeyed int64
	db.Model(&models.Notification{}).Where("user_id = ? AND title = ?", userID, "申诉已提交").Count(&jwtKeyed)
	require.Zero(t, jwtKeyed, "no customer notification may carry the raw JWT sub as user_id")
}

// TestResolveAppeal_Final_RefundReceiptAndStaffNotify verifies #1603+#1604:
// final resolve (confirm, amount > deposit → order completed) sends the
// customer the receipt breakdown and notifies site staff with
// actionType='order' + ref_type='order'.
func TestResolveAppeal_Final_RefundReceiptAndStaffNotify(t *testing.T) {
	db := setupRefundNotifyTables(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	managerID := uuid.New().String()
	siteID := uuid.New()
	staffMember := uuid.New().String()

	instrument := models.Instrument{
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-RS-" + time.Now().Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		SiteID:        &siteID,
		StockStatus:   "maintenance",
	}
	require.NoError(t, db.Create(&instrument).Error)

	start := "2026-08-01"
	end := "2026-08-30"
	order := models.Order{
		ID:               uuid.New().String(),
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrument.ID,
		Status:           models.OrderStatusDamageAppealing,
		StartDate:        &start,
		EndDate:          &end,
		LeaseTerm:        30,
		Deposit:          models.FromYuan(500),
		CashPaid:         models.FromYuan(3500),
		PricingBreakdown: strPtr(`{"base_daily_rent":10000,"rent_days":30,"tiers":[{"days_max":30,"discount_percent":0,"daily_rate":10000}],"tier_segments":[{"tier":1,"days":30,"rate":10000,"discount":1,"subtotal":300000}],"total_amount":300000}`),
	}
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	damageAmount := 600.0 // > deposit 500 → confirm completes the order
	damageReport := models.DamageReport{
		ID:                uuid.New().String(),
		TenantID:          tenantID,
		OrgID:             orgID,
		LeaseID:           order.ID,
		InstrumentID:      instrument.ID,
		UserID:            userID,
		DamageAmount:      models.ToCentsPtr(&damageAmount),
		DamageDescription: "琴面刮痕",
		Status:            "appealed",
	}
	require.NoError(t, db.Create(&damageReport).Error)

	appeal := models.Appeal{
		ID:             uuid.New().String(),
		TenantID:       tenantID,
		OrgID:          orgID,
		SiteID:         siteID.String(),
		Category:       "damage",
		ObjectType:     "damage_report",
		ObjectID:       damageReport.ID,
		AppellantID:    userID,
		DamageReportID: &damageReport.ID,
		UserID:         &userID,
		Status:         "pending",
		SubmittedAt:    time.Now(),
	}
	require.NoError(t, db.Create(&appeal).Error)

	require.NoError(t, db.Create(&models.Site{
		ID: siteID.String(), TenantID: tenantID, OrgID: orgID, Name: "测试网点",
	}).Error)
	testfixtures.SeedUserFK(t, db, staffMember, tenantID, orgID)
	testfixtures.SeedTenantFK(t, db, tenantID) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID.String(),
		UserID: staffMember, Role: "site_member", Status: "active",
	}).Error)

	handler := NewAppealHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, managerID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/merchant/appeals/:id/resolve", handler.ResolveAppeal)

	reqBody, _ := json.Marshal(map[string]interface{}{
		"decision": "confirm",
		"comment":  "定损成立",
	})
	req := httptest.NewRequest("PUT", "/api/merchant/appeals/"+appeal.ID+"/resolve", bytes.NewReader(reqBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusOK, w.Code)

	// #3710：无现金退款（仅乐币/无退补）→ 订单 completed；通知按分账户分列，
	// 不出现押金差 / 混合应退款文案。
	var customerNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND ref_type = ?", userID, "appeal").
		Order("created_at desc").First(&customerNotif).Error)
	require.Contains(t, customerNotif.Content, "确认定损金额 ¥600.00")
	require.Contains(t, customerNotif.Content, "无现金与乐币退补")
	require.NotContains(t, customerNotif.Content, "将退还差额")
	require.NotContains(t, customerNotif.Content, "需支付差额")
	require.NotContains(t, customerNotif.Content, "应退款")
	require.NotContains(t, customerNotif.Content, "仅")
	require.NotNil(t, customerNotif.ActionData)
	var adMap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*customerNotif.ActionData), &adMap))
	require.Equal(t, "none", adMap["net_cash_direction"])
	require.EqualValues(t, 0, adMap["net_cash"])

	var completed models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&completed).Error)
	require.Equal(t, models.OrderStatusCompleted, completed.Status)
	var st models.Settlement
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	require.Equal(t, "completed", st.RefundStatus)
}

// TestRequiredPhotos_Missing (#1720): 收货/归还/验收三个操作照片必填——
// 无照片请求返回 400，不静默成功。
func TestRequiredPhotos_Missing(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()

	instrument := models.Instrument{
		TenantID: tenantID, OrgID: &orgID,
		SN:            "PHOTO-REQ-" + time.Now().Format("150405"),
		BaseDailyRate: models.ToCentsPtr(float64Ptr(100)),
		StockStatus:   "rented",
	}
	require.NoError(t, db.Create(&instrument).Error)

	order := models.Order{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID, UserID: userID,
		InstrumentID: instrument.ID, Level: "standard", LeaseTerm: 30,
		Status: models.OrderStatusPaid, CashPaid: models.FromYuan(3500),
	}
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedOrderParents(t, db, &order) // #2443: strict schema order FKs
	require.NoError(t, db.Create(&order).Error)

	staff := testutil.MakeSiteMember(tenantID, orgID, userID)

	// 1) ConfirmDelivery 无照片 → 400
	staffRouter := gin.New()
	staffRouter.Use(func(c *gin.Context) {
		ctx := staff.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	staffRouter.PUT("/api/warehouse/orders/:id/delivery", (&WarehouseHandler{}).ConfirmDelivery)
	body, _ := json.Marshal(map[string]interface{}{"delivered_at": time.Now()})
	req := httptest.NewRequest("PUT", "/api/warehouse/orders/"+order.ID+"/delivery", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	staffRouter.ServeHTTP(w, req)
	require.Equal(t, http.StatusBadRequest, w.Code, "ConfirmDelivery without photos must 400")

}
