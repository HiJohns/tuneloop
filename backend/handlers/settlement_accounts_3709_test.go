package handlers

// #3709：结算分账户字段统一 + 定损/退款/收据/通知/支付确认页单一计算源。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

type acct3709Opts struct {
	GiftPointsUsedCents int64
	CashPaidCents       int64
	ShippingCents       int64
	DamageCents         int64
	DepositCents        int64
	ContractDays        int
	Status              string
}

type acct3709Fixture struct {
	TenantID  string
	OrgID     string
	UserID    string
	InstID    string
	Order     models.Order
	Report    models.DamageReport
	HasReport bool
}

func seedAccountOrder3709(t *testing.T, db *gorm.DB, opts acct3709Opts) acct3709Fixture {
	t.Helper()
	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instID, tenantID, orgID)

	contractDays := opts.ContractDays
	if contractDays <= 0 {
		contractDays = 10
	}
	contractTotal := contractDays * 100 // 1 元/天
	pb := fmt.Sprintf(`{"base_daily_rent":100,"rent_days":%d,"deposit":%d,"total_amount":%d,`+
		`"tier_segments":[{"tier":1,"days":%d,"rate":100,"discount":1,"subtotal":%d}]}`,
		contractDays, opts.DepositCents, contractTotal, contractDays, contractTotal)
	delivered := time.Date(2026, 12, 18, 18, 54, 41, 0, time.UTC)
	returned := time.Date(2026, 12, 18, 18, 55, 4, 0, time.UTC)
	status := opts.Status
	if status == "" {
		status = models.OrderStatusPendingDamageResponse
	}
	pointsSnapshot := `{"pay_ratio":1,"cap_rate":100}`
	order := models.Order{
		ID:                   uuid.NewString(),
		TenantID:             tenantID,
		OrgID:                orgID,
		UserID:               userID,
		InstrumentID:         instID,
		Level:                "entry",
		LeaseTerm:            contractDays,
		Status:               status,
		StartDate:            strPtr("2026-12-01"),
		EndDate:              strPtr("2026-12-31"),
		DeliveredAt:          &delivered,
		ReturnedAt:           &returned,
		Deposit:              models.Cents(opts.DepositCents),
		CashPaid:             models.Cents(opts.CashPaidCents),
		GiftPointsUsed:       models.Cents(opts.GiftPointsUsedCents),
		ShippingFee:          models.Cents(opts.ShippingCents),
		PricingBreakdown:     &pb,
		PointsPolicySnapshot: &pointsSnapshot,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	tradeNo := "acct3709" + uuid.NewString()[:10]
	rentRecID := uuid.NewString()
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:             rentRecID,
		TenantID:       tenantID,
		OrgID:          &orgID,
		UserID:         userID,
		OrderID:        &order.ID,
		OutTradeNo:     &tradeNo,
		OrderType:      "rent",
		Amount:         models.Cents(opts.CashPaidCents),
		GiftPointsUsed: models.Cents(opts.GiftPointsUsedCents),
		Type:           "payment",
		Status:         "paid",
		Method:         strPtr("jsapi"),
		CreatedAt:      delivered,
		UpdatedAt:      delivered,
	}).Error)
	if opts.GiftPointsUsedCents > 0 {
		batchID := uuid.NewString()
		require.NoError(t, db.Create(&models.PointBatch{
			ID:             batchID,
			UserID:         userID,
			SourceType:     "signup",
			AmountCents:    models.Cents(opts.GiftPointsUsedCents),
			RemainingCents: 0,
			AcquiredAt:     delivered,
		}).Error)
		require.NoError(t, db.Create(&models.PointBatchConsumption{
			ID:            uuid.NewString(),
			TransactionID: rentRecID,
			BatchID:       batchID,
			AmountCents:   models.Cents(opts.GiftPointsUsedCents),
			ConsumedAt:    delivered,
		}).Error)
	}

	fx := acct3709Fixture{
		TenantID: tenantID, OrgID: orgID, UserID: userID, InstID: instID, Order: order,
	}
	if opts.DamageCents > 0 {
		dmg := models.Cents(opts.DamageCents)
		report := models.DamageReport{
			ID:                uuid.NewString(),
			TenantID:          tenantID,
			OrgID:             orgID,
			LeaseID:           order.ID,
			InstrumentID:      instID,
			UserID:            userID,
			DamageAmount:      &dmg,
			DepositDeducted:   dmg,
			DamageDescription: "面板划痕",
			Status:            "pending",
		}
		require.NoError(t, db.Create(&report).Error)
		fx.Report = report
		fx.HasReport = true
	}
	return fx
}

func intVal3709(v interface{}) int64 {
	switch n := v.(type) {
	case int64:
		return n
	case int:
		return int64(n)
	case float64:
		return int64(n)
	case models.Cents:
		return int64(n)
	case json.Number:
		i, err := n.Int64()
		if err == nil {
			return i
		}
	}
	return -999999
}

func boolInt3709(b bool) int64 {
	if b {
		return 1
	}
	return 0
}

// TestSettlementAccounts3709_ScreenshotAndFeeCalc covers R1 screenshot fixture
// and GET /api/orders/:id fee_detail == GET /api/user/settlements/:id/calculate.
func TestSettlementAccounts_Screenshot_3709(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	fx := seedAccountOrder3709(t, db, acct3709Opts{
		GiftPointsUsedCents: 1000, // 10 点
		CashPaidCents:       0,
		ShippingCents:       100, // 1 元
		DamageCents:         100, // 1 元
		DepositCents:        0,
		ContractDays:        10,
	})
	sr, err := computeSettlement(fx.Order, db)
	require.NoError(t, err)

	require.EqualValues(t, 10, sr.PointsUsedPoints, "p_used points")
	require.EqualValues(t, 1, sr.PointsCapPoints, "p_cap points")
	require.EqualValues(t, 1, sr.PointsConsumedPoints, "p_consumed points")
	require.EqualValues(t, 9, sr.PointsRefundPoints, "p_refund points")
	require.EqualValues(t, 100, sr.PointsConsumedCents)
	require.EqualValues(t, 900, sr.PointsRefundedCents)
	require.EqualValues(t, 0, sr.CashPaidCollectedCents)
	require.EqualValues(t, -200, sr.NetCashCents)
	require.EqualValues(t, 200, sr.CashShortfallCents)
	require.EqualValues(t, 0, sr.CashRefundableCents)
	require.Equal(t, "shortfall", sr.NetCashDirection)
	require.EqualValues(t, 300, sr.PayableTotalCents)
	require.EqualValues(t, 100, sr.PayableDamageFeeCents)
	require.EqualValues(t, 100, sr.AfterCouponRentCents)

	// Real handler: GET /api/orders/:id -> fee_detail
	router := setupTestRouter(t, fx.TenantID, fx.UserID)
	router.GET("/orders/:id", GetOrder)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/orders/"+fx.Order.ID, nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var orderResp struct {
		Code int `json:"code"`
		Data struct {
			FeeDetail struct {
				Settled        bool                   `json:"settled"`
				PayableBlock   map[string]interface{} `json:"payable_block"`
				NetBlock       map[string]interface{} `json:"net_block"`
				PointsAccount  map[string]interface{} `json:"points_account"`
				CashAccount    map[string]interface{} `json:"cash_account"`
				PayableAccount map[string]interface{} `json:"payable_account"`
			} `json:"fee_detail"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &orderResp))
	require.Equal(t, 20000, orderResp.Code, w.Body.String())
	fd := orderResp.Data.FeeDetail
	require.False(t, fd.Settled)
	require.EqualValues(t, 300, intVal3709(fd.PayableBlock["subtotal"]))
	require.EqualValues(t, 100, intVal3709(fd.PayableBlock["damage_fee"].(map[string]interface{})["amount"]))
	require.Equal(t, "shortfall", fd.NetBlock["direction"])
	require.EqualValues(t, 200, intVal3709(fd.NetBlock["amount"]))

	// Real handler: GET /api/user/settlements/:id/calculate -> same Breakdown
	router.GET("/user/settlements/:id/calculate", (&UserSettlementHandler{}).CalculateSettlement)
	wCalc := httptest.NewRecorder()
	router.ServeHTTP(wCalc, httptest.NewRequest(http.MethodGet, "/user/settlements/"+fx.Order.ID+"/calculate", nil))
	require.Equal(t, http.StatusOK, wCalc.Code, wCalc.Body.String())
	var calcResp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(wCalc.Body.Bytes(), &calcResp))
	require.Equal(t, 20000, calcResp.Code)
	calcPoints := calcResp.Data["points_account"].(map[string]interface{})
	calcCash := calcResp.Data["cash_account"].(map[string]interface{})
	calcPayable := calcResp.Data["payable_account"].(map[string]interface{})
	accountsEqual := fmt.Sprintf("%v", fd.PointsAccount) == fmt.Sprintf("%v", calcPoints) &&
		fmt.Sprintf("%v", fd.CashAccount) == fmt.Sprintf("%v", calcCash) &&
		fmt.Sprintf("%v", fd.PayableAccount) == fmt.Sprintf("%v", calcPayable)
	if !accountsEqual {
		// Compare normalized numeric values (JSON numbers are float64 on both sides).
		norm := func(m map[string]interface{}) map[string]int64 {
			out := map[string]int64{}
			for k, v := range m {
				out[k] = intVal3709(v)
			}
			return out
		}
		accountsEqual = fmt.Sprintf("%v", norm(fd.PointsAccount)) == fmt.Sprintf("%v", norm(calcPoints)) &&
			fmt.Sprintf("%v", norm(fd.CashAccount)) == fmt.Sprintf("%v", norm(calcCash)) &&
			fmt.Sprintf("%v", norm(fd.PayableAccount)) == fmt.Sprintf("%v", norm(calcPayable))
	}
	require.True(t, accountsEqual, "fee_detail accounts must equal calculate accounts")
	require.Equal(t, "shortfall", calcCash["net_cash_direction"])

	dirOK := sr.NetCashDirection == "shortfall" && fd.NetBlock["direction"] == "shortfall" &&
		calcCash["net_cash_direction"] == "shortfall"

	fmt.Printf("R1_PTS_USED=%d\n", sr.PointsUsedPoints)
	fmt.Printf("R1_PTS_CAP=%d\n", sr.PointsCapPoints)
	fmt.Printf("R1_PTS_CONSUMED=%d\n", sr.PointsConsumedPoints)
	fmt.Printf("R1_PTS_REFUND=%d\n", sr.PointsRefundPoints)
	fmt.Printf("R1_FACE_CONSUMED=%d\n", sr.PointsConsumedCents)
	fmt.Printf("R1_FACE_REFUND=%d\n", sr.PointsRefundedCents)
	fmt.Printf("R1_CASH_COLLECTED=%d\n", sr.CashPaidCollectedCents)
	fmt.Printf("R1_NET_SHORTFALL=%d\n", -sr.NetCashCents)
	fmt.Printf("R1_CASH_REFUND=%d\n", sr.CashRefundableCents)
	fmt.Printf("R1_DIR_IS_SHORTFALL=%d\n", boolInt3709(dirOK))
	fmt.Printf("R1_PAYABLE_SUBTOTAL=%d\n", intVal3709(fd.PayableBlock["subtotal"]))
	fmt.Printf("R1_PAYABLE_DAMAGE=%d\n", intVal3709(fd.PayableBlock["damage_fee"].(map[string]interface{})["amount"]))
	fmt.Printf("R1_FEE_CALC_MATCH=%d\n", boolInt3709(accountsEqual))
}

// TestSettlementAccounts3709_Combos covers the 7 split-account combinations.
func TestSettlementAccounts_Combinations_3709(t *testing.T) {
	type combo struct {
		name          string
		opts          acct3709Opts
		wantDir       string
		wantPtsRef    int64
		wantCashRef   int64
		wantCashShort int64
		wantGrossBoth bool
	}
	cases := []combo{
		{name: "refund_points_shortfall_cash", opts: acct3709Opts{GiftPointsUsedCents: 1000, ShippingCents: 200, ContractDays: 10},
			wantDir: "shortfall", wantPtsRef: 9, wantCashShort: 200},
		{name: "refund_points_refund_cash", opts: acct3709Opts{GiftPointsUsedCents: 1000, CashPaidCents: 300, ShippingCents: 100, ContractDays: 10},
			wantDir: "refund", wantPtsRef: 9, wantCashRef: 200},
		{name: "refund_points_only", opts: acct3709Opts{GiftPointsUsedCents: 1000, ContractDays: 10},
			wantDir: "none", wantPtsRef: 9},
		{name: "refund_cash_only", opts: acct3709Opts{CashPaidCents: 300, ContractDays: 10, Status: models.OrderStatusReturning},
			wantDir: "refund", wantCashRef: 200},
		{name: "shortfall_cash_only", opts: acct3709Opts{ShippingCents: 100, ContractDays: 10, Status: models.OrderStatusReturning},
			wantDir: "shortfall", wantCashShort: 200},
		{name: "no_funds", opts: acct3709Opts{CashPaidCents: 100, ContractDays: 10},
			wantDir: "none"},
		{name: "gross_both_net_refund", opts: acct3709Opts{CashPaidCents: 600, ShippingCents: 460, ContractDays: 10},
			wantDir: "refund", wantCashRef: 40, wantGrossBoth: true},
	}
	passed := int64(0)
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			db := testfixtures.SetupTestDB(t)
			fx := seedAccountOrder3709(t, db, tc.opts)
			sr, err := computeSettlement(fx.Order, db)
			require.NoError(t, err)
			require.Equal(t, tc.wantDir, sr.NetCashDirection, "direction %s", tc.name)
			require.EqualValues(t, tc.wantPtsRef, sr.PointsRefundPoints)
			require.EqualValues(t, tc.wantCashRef, sr.CashRefundableCents)
			require.EqualValues(t, tc.wantCashShort, sr.CashShortfallCents)
			if tc.wantGrossBoth {
				require.Greater(t, sr.CashRefundableGrossCents, int64(0))
				require.Greater(t, sr.PayableShortfallGrossCents, int64(0))
			}
			// 乐币与现金分列：account objects consistent with struct fields.
			pa := sr.Breakdown["points_account"].(map[string]interface{})
			ca := sr.Breakdown["cash_account"].(map[string]interface{})
			require.EqualValues(t, sr.PointsRefundPoints, intVal3709(pa["refund_points"]))
			require.EqualValues(t, sr.NetCashCents, intVal3709(ca["net_cash_cents"]))
			require.Equal(t, tc.wantDir, ca["net_cash_direction"])
			passed++
		})
	}
	fmt.Printf("R1_COMBO_CASES=%d\n", passed)
}

// TestDamageAccounts3709_PanelAgreeReceiptAppeal covers R2 screenshot shape.
func TestDamageUnifiedAccounts_3709(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	fx := seedAccountOrder3709(t, db, acct3709Opts{
		GiftPointsUsedCents: 1000,
		CashPaidCents:       0,
		ShippingCents:       100,
		DamageCents:         100,
		DepositCents:        0,
		ContractDays:        10,
	})
	require.True(t, fx.HasReport)

	panel, err := buildDamagePanelData(db, &fx.Order, &fx.Report, nil, nil)
	require.NoError(t, err)
	panelShortfall := intVal3709(panel["shortfall"])
	panelRefund := intVal3709(panel["refund"])
	panelPtsRefund := intVal3709(panel["points_refund"])
	require.EqualValues(t, 200, panelShortfall)
	require.EqualValues(t, 0, panelRefund)
	require.EqualValues(t, 9, panelPtsRefund)

	var calcResp PaymentCalculateResponse
	require.NoError(t, loadDamagePayment(db, fx.Report.ID, &calcResp))
	paycalcAmount := int64(calcResp.Amount)
	require.EqualValues(t, 200, paycalcAmount)

	// GetNotificationDetail uses the same buildDamagePanelData source.
	notifRow := models.Notification{
		ID: uuid.NewString(), TenantID: fx.TenantID, OrgID: fx.OrgID, UserID: fx.UserID,
		Type: "damage", Title: "定损通知", Content: "验收发现损坏",
		RefID: fx.Report.ID, RefType: "damage_report", ActionType: "damage_accept_reject",
		Status: "unread",
	}
	require.NoError(t, db.Create(&notifRow).Error)
	notifRouter := newCustomerRouter(fx.UserID, func(r *gin.Engine) {
		r.GET("/api/user/notifications/:id", GetNotificationDetail)
	})
	wNotif := httptest.NewRecorder()
	notifRouter.ServeHTTP(wNotif, httptest.NewRequest(http.MethodGet, "/api/user/notifications/"+notifRow.ID, nil))
	require.Equal(t, http.StatusOK, wNotif.Code, wNotif.Body.String())
	var notifResp struct {
		Data struct {
			Ref struct {
				Damage map[string]interface{} `json:"damage"`
			} `json:"ref"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(wNotif.Body.Bytes(), &notifResp))
	require.EqualValues(t, 200, intVal3709(notifResp.Data.Ref.Damage["shortfall"]))
	require.EqualValues(t, 0, intVal3709(notifResp.Data.Ref.Damage["refund"]))
	require.EqualValues(t, 9, intVal3709(notifResp.Data.Ref.Damage["points_refund"]))

	// AgreeDamage via real customer route.
	router := newCustomerRouter(fx.UserID, func(r *gin.Engine) {
		r.POST("/api/user/appeals/:id/agree", (&AppealHandler{}).AgreeDamage)
	})
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/api/user/appeals/"+fx.Report.ID+"/agree", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var agreeResp struct {
		Code int `json:"code"`
		Data struct {
			PaymentRequired bool    `json:"payment_required"`
			Amount          float64 `json:"amount"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &agreeResp))
	require.Equal(t, 20000, agreeResp.Code, w.Body.String())
	require.True(t, agreeResp.Data.PaymentRequired)

	var pendingRec models.OrderPaymentRecord
	require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?",
		fx.Order.ID, "damage", "pending").First(&pendingRec).Error)
	agreePayment := int64(pendingRec.Amount)
	require.EqualValues(t, 200, agreePayment)

	var notif models.Notification
	require.NoError(t, db.Where("user_id = ? AND type = ? AND ref_id = ?",
		fx.UserID, "payment", fx.Order.ID).Order("created_at DESC").First(&notif).Error)
	require.NotNil(t, notif.ActionData)
	var ad map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*notif.ActionData), &ad))
	agreePtsRefund := intVal3709(ad["points_refund"])
	require.EqualValues(t, 9, agreePtsRefund)
	require.EqualValues(t, 200, intVal3709(ad["pay_amount"]))
	require.Equal(t, "shortfall", ad["net_cash_direction"])
	require.EqualValues(t, -200, intVal3709(ad["net_cash"]))
	noStale := boolInt3709(
		!strings.Contains(notif.Content, "应退 ¥7") &&
			!strings.Contains(notif.Content, "应退款 ¥9") &&
			!strings.Contains(notif.Content, "将退还差额") &&
			!strings.Contains(notif.Content, "需支付差额") &&
			strings.Contains(notif.Content, "乐币退还 9 点") &&
			strings.Contains(notif.Content, "需补缴 ¥2.00"))
	require.EqualValues(t, 1, noStale, "notification content: %s", notif.Content)

	sr, err := computeSettlement(fx.Order, db)
	require.NoError(t, err)
	receipt := buildRefundReceipt(db, fx.Order, &sr)
	receiptNoMix := boolInt3709(
		!strings.Contains(receipt, "实际退款合计") &&
			!strings.Contains(receipt, "退回微信：¥7.00") &&
			!strings.Contains(receipt, "退回微信：¥9.00") &&
			!strings.Contains(receipt, "其中赠点抵扣") &&
			!strings.Contains(receipt, "现金应付") &&
			!strings.Contains(receipt, "仅") &&
			strings.Contains(receipt, "应补缴现金：¥2.00"))
	receiptPayable := int64(0)
	if strings.Contains(receipt, "应付合计：¥3.00") {
		receiptPayable = 300
	}
	receiptShortfall := int64(0)
	if strings.Contains(receipt, "应补缴现金：¥2.00") {
		receiptShortfall = 200
	}
	require.EqualValues(t, 1, receiptNoMix, "receipt: %s", receipt)
	require.EqualValues(t, 300, receiptPayable)
	require.EqualValues(t, 200, receiptShortfall)

	fmt.Printf("R2_PANEL_SHORTFALL=%d\n", panelShortfall)
	fmt.Printf("R2_PANEL_REFUND=%d\n", panelRefund)
	fmt.Printf("R2_PANEL_PTS_REFUND=%d\n", panelPtsRefund)
	fmt.Printf("R2_PAYCALC_AMOUNT=%d\n", paycalcAmount)
	fmt.Printf("R2_AGREE_PAYMENT=%d\n", agreePayment)
	fmt.Printf("R2_AGREE_PTS_REFUND=%d\n", agreePtsRefund)
	fmt.Printf("R2_AGREE_NO_STALE=%d\n", noStale)
	fmt.Printf("R2_RECEIPT_NO_MIX=%d\n", receiptNoMix)
	fmt.Printf("R2_RECEIPT_PAYABLE=%d\n", receiptPayable)
	fmt.Printf("R2_RECEIPT_SHORTFALL=%d\n", receiptShortfall)
}

// TestResolveAppeal_Accounts_3709 covers ResolveAppeal split-account notification
// (no deposit-diff formula).
func TestResolveAppeal_Accounts_3709(t *testing.T) {
	gin.SetMode(gin.TestMode)
	apDB := testfixtures.SetupTestDB(t)

	apFx := seedAccountOrder3709(t, apDB, acct3709Opts{
		GiftPointsUsedCents: 1000,
		CashPaidCents:       0,
		ShippingCents:       100,
		DamageCents:         100,
		DepositCents:        0,
		ContractDays:        10,
		Status:              models.OrderStatusDamageAppealing,
	})
	require.True(t, apFx.HasReport)
	apDB.Model(&models.DamageReport{}).Where("id = ?", apFx.Report.ID).Updates(map[string]interface{}{
		"status": "appealed",
	})
	appeal := models.Appeal{
		ID:             uuid.NewString(),
		TenantID:       apFx.TenantID,
		OrgID:          apFx.OrgID,
		SiteID:         uuid.Nil.String(),
		Category:       "damage",
		ObjectType:     "damage_report",
		ObjectID:       apFx.Report.ID,
		AppellantID:    apFx.UserID,
		DamageReportID: &apFx.Report.ID,
		UserID:         &apFx.UserID,
		Status:         "pending",
		SubmittedAt:    time.Now(),
	}
	require.NoError(t, apDB.Create(&appeal).Error)
	apRouter := gin.New()
	apRouter.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, apFx.TenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, apFx.OrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.NewString())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	apRouter.PUT("/api/merchant/appeals/:id/resolve", (&AppealHandler{}).ResolveAppeal)
	body, _ := json.Marshal(map[string]interface{}{"decision": "confirm", "comment": "定损成立"})
	req := httptest.NewRequest(http.MethodPut, "/api/merchant/appeals/"+appeal.ID+"/resolve", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	wAp := httptest.NewRecorder()
	apRouter.ServeHTTP(wAp, req)
	require.Equal(t, http.StatusOK, wAp.Code, wAp.Body.String())
	var custNotif models.Notification
	require.NoError(t, apDB.Where("user_id = ? AND ref_type = ?", apFx.UserID, "appeal").
		Order("created_at DESC").First(&custNotif).Error)
	var apAd map[string]interface{}
	require.NotNil(t, custNotif.ActionData)
	require.NoError(t, json.Unmarshal([]byte(*custNotif.ActionData), &apAd))
	noDepositDiff := boolInt3709(
		!strings.Contains(custNotif.Content, "将退还差额") &&
			!strings.Contains(custNotif.Content, "需支付差额") &&
			!strings.Contains(custNotif.Content, "押金 ¥") &&
			!strings.Contains(custNotif.Content, "应退 ¥") &&
			!strings.Contains(custNotif.Content, "应退款") &&
			!strings.Contains(custNotif.Content, "仅") &&
			intVal3709(apAd["net_cash"]) != 0 &&
			intVal3709(apAd["points_refund"]) == 9)
	require.EqualValues(t, 1, noDepositDiff, "content=%s ad=%s", custNotif.Content, *custNotif.ActionData)

	fmt.Printf("R2_APPEAL_NO_DEPOSIT_DIFF=%d\n", noDepositDiff)
}

// TestShortfallAndCancelAccounts_3709 covers R3 payment confirmation pages,
// shortfall success notification idempotency, and cancelled/refund splits.
func TestShortfallAndCancelAccounts_3709(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	fx := seedAccountOrder3709(t, db, acct3709Opts{
		GiftPointsUsedCents: 1000,
		CashPaidCents:       0,
		ShippingCents:       100,
		DamageCents:         100,
		DepositCents:        0,
		ContractDays:        10,
	})
	_, err := executeRefund(db, fx.Order)
	require.NoError(t, err)

	var pendingRec models.OrderPaymentRecord
	require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?",
		fx.Order.ID, "payment_shortfall", "pending").First(&pendingRec).Error)
	require.EqualValues(t, 200, int64(pendingRec.Amount))

	var sfResp PaymentCalculateResponse
	msg := loadShortfallPayment(db, fx.Order.ID, &sfResp)
	require.Empty(t, msg)
	sfCalcAmount := int64(sfResp.Amount)
	require.EqualValues(t, 200, sfCalcAmount)
	details := sfResp.Details
	sfDetailsOK := boolInt3709(
		intVal3709(details["shortfall_amount"]) == 200 &&
			intVal3709(details["rent"]) == 100 &&
			intVal3709(details["shipping_fee"]) == 100 &&
			intVal3709(details["overdue_fee"]) == 0 &&
			intVal3709(details["damage_amount"]) == 100 &&
			intVal3709(details["payable_total"]) == 300 &&
			intVal3709(details["paid_total"]) == 0 &&
			intVal3709(details["cash_paid_collected"]) == 0 &&
			intVal3709(details["points_consumed"]) == 1 &&
			intVal3709(details["points_refund"]) == 9 &&
			intVal3709(details["net_cash"]) == -200)
	require.EqualValues(t, 1, sfDetailsOK, "shortfall details: %#v", details)

	// Shortfall notification content only covers obligation (no refund progress).
	var sfNotif models.Notification
	require.NoError(t, db.Where("ref_id = ? AND action_type = ?", fx.Order.ID, "payment_shortfall").
		First(&sfNotif).Error)
	sfNoRefundProgress := boolInt3709(
		!strings.Contains(sfNotif.Content, "退款") &&
			!strings.Contains(sfNotif.Content, "退回微信") &&
			strings.Contains(sfNotif.Content, "需补缴"))
	require.EqualValues(t, 1, sfNoRefundProgress)

	// applySideEffects emits exactly one independent "补缴成功" notification (idempotent).
	require.NoError(t, applySideEffects(db, &pendingRec, time.Now()))
	var sfSuccessCount int64
	require.NoError(t, db.Model(&models.Notification{}).
		Where("ref_id = ? AND title = ?", fx.Order.ID, "补缴成功").
		Count(&sfSuccessCount).Error)
	sfSuccessSent := boolInt3709(sfSuccessCount == 1)
	require.EqualValues(t, 1, sfSuccessSent)
	replay := pendingRec
	replay.Amount = 0
	require.NoError(t, applySideEffects(db, &replay, time.Now()))
	var sfSuccessCount2 int64
	require.NoError(t, db.Model(&models.Notification{}).
		Where("ref_id = ? AND title = ?", fx.Order.ID, "补缴成功").
		Count(&sfSuccessCount2).Error)
	sfSuccessOnce := boolInt3709(sfSuccessCount2 == 1)
	require.EqualValues(t, 1, sfSuccessOnce)

	// #3709 B5 red-green: the notification gate must be the pending-record
	// closure RowsAffected (not a pre-insert count). Delete the notification and
	// replay the same (already closed) record: a count-only gate would re-create
	// it; the RowsAffected gate keeps the count at 0.
	require.NoError(t, db.Where("ref_id = ? AND title = ?", fx.Order.ID, "补缴成功").
		Delete(&models.Notification{}).Error)
	replayAfterDelete := pendingRec
	replayAfterDelete.Amount = 0
	require.NoError(t, applySideEffects(db, &replayAfterDelete, time.Now()))
	var sfSuccessCount3 int64
	require.NoError(t, db.Model(&models.Notification{}).
		Where("ref_id = ? AND title = ?", fx.Order.ID, "补缴成功").
		Count(&sfSuccessCount3).Error)
	require.EqualValues(t, 0, sfSuccessCount3, "replay after closure must not re-create notification (RowsAffected gate)")
	fmt.Printf("ASSERT shortfall_success_rows_affected_gate=1\n")

	var allNotifs []models.Notification
	require.NoError(t, db.Where("user_id = ?", fx.UserID).Find(&allNotifs).Error)
	notifyNoJin := int64(1)
	for _, n := range allNotifs {
		if strings.Contains(n.Content, "仅") || strings.Contains(n.Title, "仅") {
			notifyNoJin = 0
		}
	}
	require.EqualValues(t, 1, notifyNoJin)

	// Refund payment page splits cash / points.
	rfDB := testfixtures.SetupTestDB(t)
	rfFx := seedAccountOrder3709(t, rfDB, acct3709Opts{
		GiftPointsUsedCents: 1000,
		CashPaidCents:       300,
		ShippingCents:       100,
		DamageCents:         0,
		DepositCents:        0,
		ContractDays:        10,
		Status:              models.OrderStatusReturning,
	})
	sr, err := computeSettlement(rfFx.Order, rfDB)
	require.NoError(t, err)
	bdJSON, _ := json.Marshal(sr.Breakdown)
	st := models.Settlement{
		ID:                 uuid.NewString(),
		OrderID:            rfFx.Order.ID,
		ActualRentDays:     sr.ActualDays,
		ActualRentAmount:   models.FromYuan(sr.RentPayable),
		GiftPointsRefunded: models.FromYuan(sr.GiftPointsRefunded),
		CashRefundable:     models.FromYuan(sr.NetCash),
		RefundStatus:       "refunded",
		Breakdown:          string(bdJSON),
	}
	require.NoError(t, rfDB.Create(&st).Error)
	var rfResp PaymentCalculateResponse
	loadRefundPayment(rfDB, st.ID, &rfResp)
	refundSplitOK := boolInt3709(
		intVal3709(rfResp.Amount) == 200 &&
			intVal3709(rfResp.Details["cash_refundable"]) == 200 &&
			intVal3709(rfResp.Details["points_refunded"]) == 9 &&
			intVal3709(rfResp.Details["points_refunded_cents"]) == 900 &&
			rfResp.Details["net_cash_direction"] == "refund")
	require.EqualValues(t, 1, refundSplitOK, "refund details: %#v", rfResp.Details)

	// Cancelled order refund page splits cash / points; Amount = cash execution.
	caDB := testfixtures.SetupTestDB(t)
	caFx := seedAccountOrder3709(t, caDB, acct3709Opts{
		GiftPointsUsedCents: 1000,
		CashPaidCents:       500,
		ShippingCents:       0,
		DamageCents:         0,
		DepositCents:        0,
		ContractDays:        10,
		Status:              models.OrderStatusCancelled,
	})
	var caResp PaymentCalculateResponse
	loadCancelledOrderRefund(caDB, caFx.Order.ID, &caResp)
	cancelSplitOK := boolInt3709(
		intVal3709(caResp.Amount) == 500 &&
			intVal3709(caResp.Details["cash_paid"]) == 500 &&
			intVal3709(caResp.Details["cash_refundable"]) == 500 &&
			intVal3709(caResp.Details["points_used"]) == 10 &&
			intVal3709(caResp.Details["points_refunded"]) == 10 &&
			intVal3709(caResp.Details["points_refunded_cents"]) == 1000)
	require.EqualValues(t, 1, cancelSplitOK, "cancel details: %#v", caResp.Details)

	fmt.Printf("R3_SF_CALC_AMOUNT=%d\n", sfCalcAmount)
	fmt.Printf("R3_SF_DETAILS_OK=%d\n", sfDetailsOK)
	fmt.Printf("R3_REFUND_SPLIT_OK=%d\n", refundSplitOK)
	fmt.Printf("R3_CANCEL_SPLIT_OK=%d\n", cancelSplitOK)
	fmt.Printf("R3_SF_SUCCESS_SENT=%d\n", sfSuccessSent)
	fmt.Printf("R3_SF_SUCCESS_ONCE=%d\n", sfSuccessOnce)
	fmt.Printf("R3_SF_NO_REFUND_PROGRESS=%d\n", sfNoRefundProgress)
	fmt.Printf("R3_NOTIFY_NO_JIN=%d\n", notifyNoJin)
}
