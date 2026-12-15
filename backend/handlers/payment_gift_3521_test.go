package handlers

// #3521 乐币支付缺陷修复的契约测试：
//   R1 纯乐币 0 元支付：prepay 记账 paid + 订单 paid + 乐币 FIFO 扣减
//   R2 真实回调路径保留乐币抵扣（部分抵扣）
//   R3 prepay 乐币校验：余额/比例上限/金额一致性/优惠码互斥
//   R4 迁移工件与模型列登记

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

const (
	gift3521UpPath   = "../database/migrations/20261215001_order_payment_records_gift_points_used.up.sql"
	gift3521DownPath = "../database/migrations/20261215001_order_payment_records_gift_points_used.down.sql"
)

type stub3521Client struct{}

func (s *stub3521Client) CreateJSAPIOrder(context.Context, wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	return &wechatpay.JSAPIResult{
		PrepayID:  "stub_prepay_3521",
		Package:   "prepay_id=stub_prepay_3521",
		TimeStamp: "1750003521",
		NonceStr:  "stub3521_nonce",
		SignType:  "RSA",
		Sign:      "stub3521_sign",
	}, nil
}

func (s *stub3521Client) CreateNativeOrder(context.Context, wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?pr=stub3521"}, nil
}

func (s *stub3521Client) CreateH5Order(context.Context, wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return &wechatpay.H5Result{}, nil
}

func (s *stub3521Client) QueryOrder(context.Context, string) (*wechatpay.QueryResult, error) {
	return &wechatpay.QueryResult{TradeState: "SUCCESS"}, nil
}

func (s *stub3521Client) CloseOrder(context.Context, string) error { return nil }

func (s *stub3521Client) Refund(context.Context, wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (s *stub3521Client) QueryRefund(context.Context, string) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (s *stub3521Client) VerifyPaymentCallback(context.Context, []byte, string, string, string, string) (*wechatpay.CallbackResult, error) {
	return &wechatpay.CallbackResult{}, nil
}

func useClient3521(t *testing.T) {
	t.Helper()
	wechatpay.ResetGlobalForTesting()
	wechatpay.SetClientForTesting(&stub3521Client{}, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost:5553/api/wechatpay/notify",
		RefundNotifyURL: "http://localhost:5553/api/wechatpay/notify",
	})
	t.Cleanup(func() {
		wechatpay.ResetGlobalForTesting()
		testfixtures.SetupWechatPayMock(t)
	})
}

type gift3521Fixture struct {
	db         *gorm.DB
	router     *gin.Engine
	tenantID   string
	userID     string
	orderID    string
	instrument string
}

func seedGift3521Fixture(t *testing.T, grossCents int64, payRatio float64, batchCents int64) *gift3521Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)

	instrumentID := uuid.NewString()
	testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, orgID)

	startDate := "2026-12-01"
	endDate := "2026-12-31"
	pricing := fmt.Sprintf(`{"total_amount":%d}`, grossCents)
	orderID := uuid.NewString()
	order := models.Order{
		ID:               orderID,
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrumentID,
		StartDate:        &startDate,
		EndDate:          &endDate,
		LeaseTerm:        30,
		Status:           models.OrderStatusReserved,
		Deposit:          models.Cents(0),
		ShippingFee:      models.Cents(0),
		PricingBreakdown: &pricing,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	require.NoError(t, db.Create(&models.GiftPolicy{
		LevelID:           0,
		PayRatio:          payRatio,
		ReferralRatio:     0,
		ReferralRegPoints: 0,
		IsActive:          true,
	}).Error)

	require.NoError(t, db.Create(&models.PointBatch{
		ID:             uuid.NewString(),
		UserID:         userID,
		SourceType:     "manual",
		AmountCents:    models.Cents(batchCents),
		RemainingCents: models.Cents(batchCents),
		AcquiredAt:     time.Now(),
	}).Error)

	customer := testutil.MakeCustomer("", userID)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := customer.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/pay/prepay", PrepayOrder)
	return &gift3521Fixture{
		db:         db,
		router:     router,
		tenantID:   tenantID,
		userID:     userID,
		orderID:    orderID,
		instrument: instrumentID,
	}
}

type prepay3521Resp struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func postPrepay3521(t *testing.T, router *gin.Engine, body map[string]interface{}) (*httptest.ResponseRecorder, prepay3521Resp) {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/api/pay/prepay", bytes.NewBuffer(payload))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp prepay3521Resp
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w, resp
}

func b2i3521(v bool) int {
	if v {
		return 1
	}
	return 0
}

func legacyGiftUsedFromRaw3521(raw *string) int64 {
	if raw == nil || *raw == "" {
		return 0
	}
	var points struct {
		GiftUsed float64 `json:"gift_used"`
	}
	if err := json.Unmarshal([]byte(*raw), &points); err != nil {
		return 0
	}
	return int64(points.GiftUsed)
}

// R1: 纯乐币 0 元支付 —— prepay 记账 paid（method=points）+ 订单 paid + FIFO 扣币。
func TestPrepayGiftZeroCash_3521(t *testing.T) {
	f := seedGift3521Fixture(t, 10000, 1.0, 10000)
	useClient3521(t)

	w, resp := postPrepay3521(t, f.router, map[string]interface{}{
		"order_id":   f.orderID,
		"order_type": "rent",
		"amount":     0,
		"gift_used":  100,
	})
	ok := w.Code == http.StatusOK && resp.Code == 20000

	var record models.OrderPaymentRecord
	_ = f.db.Where("order_id = ? AND order_type = ?", f.orderID, "rent").First(&record).Error
	var order models.Order
	_ = f.db.Where("id = ?", f.orderID).First(&order).Error
	var batch models.PointBatch
	_ = f.db.Where("user_id = ?", f.userID).First(&batch).Error
	var txCount int64
	_ = f.db.Model(&models.PointsTransaction{}).Where("user_id = ? AND type = ?", f.userID, "gift_used").Count(&txCount).Error
	var tx models.PointsTransaction
	_ = f.db.Where("user_id = ? AND type = ?", f.userID, "gift_used").First(&tx).Error

	methodPoints := record.Method != nil && *record.Method == "points"
	orderPaid := record.Status == "paid" && methodPoints && record.Amount == 0 && record.GiftPointsUsed == 10000 &&
		order.Status == models.OrderStatusPaid && order.CashPaid == 0 && order.GiftPointsUsed == 10000
	pointsDeducted := batch.RemainingCents == 0 && txCount == 1 && tx.Amount == 10000

	// Renewal zero-cash gift path: Days must be resolved before the zero-cash
	// branch so applyRenewalSideEffects can extend the order and write term_version.
	days := 10
	prevRenewal := models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  f.tenantID,
		UserID:    f.userID,
		OrderID:   &f.orderID,
		OrderType: "renewal",
		Type:      "payment",
		Status:    "pending",
		Amount:    models.Cents(10000),
		Days:      &days,
		CreatedAt: time.Now().Add(time.Second),
		UpdatedAt: time.Now().Add(time.Second),
	}
	require.NoError(t, f.db.Create(&prevRenewal).Error)
	renewalBatchID := uuid.NewString()
	require.NoError(t, f.db.Create(&models.PointBatch{
		ID:             renewalBatchID,
		UserID:         f.userID,
		SourceType:     "manual",
		AmountCents:    models.Cents(10000),
		RemainingCents: models.Cents(10000),
		AcquiredAt:     time.Now(),
	}).Error)

	rw, rresp := postPrepay3521(t, f.router, map[string]interface{}{
		"order_id":   f.orderID,
		"order_type": "renewal",
		"amount":     0,
		"gift_used":  100,
	})
	renewalOK := rw.Code == http.StatusOK && rresp.Code == 20000

	var renewalRecord models.OrderPaymentRecord
	_ = f.db.Where("order_id = ? AND order_type = ? AND status = ?", f.orderID, "renewal", "paid").
		Order("created_at desc").First(&renewalRecord).Error
	var renewedOrder models.Order
	_ = f.db.Where("id = ?", f.orderID).First(&renewedOrder).Error
	var termVersion models.OrderTermVersion
	_ = f.db.Where("order_id = ? AND version = ?", f.orderID, 1).First(&termVersion).Error
	var secondBatch models.PointBatch
	_ = f.db.Where("id = ?", renewalBatchID).First(&secondBatch).Error

	renewalRecordOK := renewalRecord.ID != "" && renewalRecord.Status == "paid" &&
		renewalRecord.Method != nil && *renewalRecord.Method == "points" &&
		renewalRecord.Amount == 0 && renewalRecord.GiftPointsUsed == 10000
	actualEndDate := ""
	if renewedOrder.EndDate != nil {
		actualEndDate = *renewedOrder.EndDate
	}
	termEndDate := ""
	if termVersion.EndDate != nil {
		termEndDate = *termVersion.EndDate
	}
	renewalOrderOK := strings.HasPrefix(actualEndDate, "2027-01-10") &&
		renewedOrder.Status == models.OrderStatusInLease
	renewalTermOK := termVersion.ID != "" && termVersion.Days == 10 &&
		strings.HasPrefix(termEndDate, "2027-01-10")

	t.Logf("P3521_ZERO_GIFT_OK=%d", b2i3521(ok))
	t.Logf("P3521_ZERO_GIFT_POINTS_DEDUCTED=%d", b2i3521(pointsDeducted))
	t.Logf("P3521_ZERO_GIFT_ORDER_PAID=%d", b2i3521(orderPaid))
	t.Logf("P3521_ZERO_GIFT_RENEWAL_OK=%d", b2i3521(renewalOK))
	t.Logf("P3521_ZERO_GIFT_RENEWAL_RECORD=%d", b2i3521(renewalRecordOK))
	t.Logf("P3521_ZERO_GIFT_RENEWAL_ORDER=%d", b2i3521(renewalOrderOK))
	t.Logf("P3521_ZERO_GIFT_RENEWAL_TERM=%d", b2i3521(renewalTermOK))

	require.True(t, ok, "zero-cash gift prepay should return 20000, got http=%d resp=%+v body=%s", w.Code, resp, w.Body.String())
	require.True(t, orderPaid, "order/record must be paid via points, got record=%+v order=%+v", record, order)
	require.True(t, pointsDeducted, "gift batch must be consumed once, batch=%+v txCount=%d tx=%+v", batch, txCount, tx)
	require.True(t, renewalOK, "zero-cash gift renewal should return 20000, got http=%d resp=%+v body=%s", rw.Code, rresp, rw.Body.String())
	require.True(t, renewalRecordOK, "renewal record must be paid via points with gift_points_used, got %+v", renewalRecord)
	require.True(t, renewalOrderOK, "renewal must extend end date by 10 days and set in_lease, got end_date=%q status=%s", actualEndDate, renewedOrder.Status)
	require.True(t, renewalTermOK, "renewal must write term_version, got id=%q days=%d end_date=%q", termVersion.ID, termVersion.Days, termEndDate)
	require.Equal(t, models.Cents(0), secondBatch.RemainingCents, "renewal gift points must be deducted")
}

// R2: 部分乐币抵扣经真实 processPaymentCallback（覆盖 raw_response）仍扣点一次。
func TestGiftCallbackPersist_3521(t *testing.T) {
	f := seedGift3521Fixture(t, 10000, 0.3, 5000)
	useClient3521(t)

	w, resp := postPrepay3521(t, f.router, map[string]interface{}{
		"order_id":   f.orderID,
		"order_type": "rent",
		"amount":     70,
		"gift_used":  30,
		"open_id":    "openid-3521",
	})
	require.Equal(t, http.StatusOK, w.Code, "prepay body=%s", w.Body.String())
	require.Equal(t, 20000, resp.Code, "prepay resp=%+v", resp)

	var record models.OrderPaymentRecord
	require.NoError(t, f.db.Where("order_id = ? AND order_type = ?", f.orderID, "rent").First(&record).Error)
	require.Equal(t, models.Cents(7000), record.Amount, "pending record amount = cash difference (7000 cents)")
	require.Equal(t, models.Cents(3000), record.GiftPointsUsed, "pending record stores gift_points_used column")
	require.Equal(t, "pending", record.Status)
	require.NotNil(t, record.OutTradeNo)

	result := &wechatpay.CallbackResult{
		OutTradeNo:    *record.OutTradeNo,
		TransactionID: "wx-3521-" + uuid.NewString()[:8],
		Amount:        7000,
		Success:       true,
	}
	gin.SetMode(gin.TestMode)
	newCtx := func() *gin.Context {
		wc := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(wc)
		c.Request = httptest.NewRequest(http.MethodPost, "/api/wechatpay/notify", nil)
		return c
	}

	ok := processPaymentCallback(newCtx(), result)
	require.True(t, ok, "callback must succeed")

	var reloaded models.OrderPaymentRecord
	require.NoError(t, f.db.Where("id = ?", record.ID).First(&reloaded).Error)
	var order models.Order
	require.NoError(t, f.db.Where("id = ?", f.orderID).First(&order).Error)
	var batch models.PointBatch
	require.NoError(t, f.db.Where("user_id = ?", f.userID).First(&batch).Error)
	var txCount int64
	require.NoError(t, f.db.Model(&models.PointsTransaction{}).
		Where("user_id = ? AND type = ?", f.userID, "gift_used").Count(&txCount).Error)
	var tx models.PointsTransaction
	_ = f.db.Where("user_id = ? AND type = ?", f.userID, "gift_used").First(&tx).Error

	deducted := batch.RemainingCents == 2000 && txCount == 1 && tx.Amount == 3000 &&
		reloaded.Status == "paid" && reloaded.GiftPointsUsed == 3000 &&
		order.Status == models.OrderStatusPaid && order.CashPaid == 7000 && order.GiftPointsUsed == 3000

	ok2 := processPaymentCallback(newCtx(), result)
	var txCount2 int64
	_ = f.db.Model(&models.PointsTransaction{}).
		Where("user_id = ? AND type = ?", f.userID, "gift_used").Count(&txCount2).Error
	var batch2 models.PointBatch
	_ = f.db.Where("user_id = ?", f.userID).First(&batch2).Error
	once := ok2 && txCount2 == 1 && batch2.RemainingCents == 2000

	// 红证：回调后 raw_response 被回调 JSON 覆盖，旧「只读 RawResponse」逻辑读到 0。
	redProof := legacyGiftUsedFromRaw3521(reloaded.RawResponse) == 0

	t.Logf("P3521_CALLBACK_GIFT_DEDUCTED=%d", b2i3521(deducted))
	t.Logf("P3521_CALLBACK_GIFT_ONCE=%d", b2i3521(once))
	t.Logf("P3521_CALLBACK_RED_PROOF=%d", b2i3521(redProof))

	require.True(t, deducted, "callback must deduct gift once from column; batch=%+v txCount=%d tx=%+v record=%+v order=%+v",
		batch, txCount, tx, reloaded, order)
	require.True(t, once, "duplicate callback must not deduct again; txCount=%d batch=%+v", txCount2, batch2)
	require.True(t, redProof, "legacy RawResponse-only reader must yield 0 after callback overwrite")
}

// R3: prepay 乐币校验 —— 4 组非法输入 40002 且不落记录；合法边界 20000。
func TestPrepayGiftValidation_3521(t *testing.T) {
	f := seedGift3521Fixture(t, 10000, 0.3, 5000)
	useClient3521(t)

	type tc struct {
		name    string
		body    map[string]interface{}
		wantMsg string
	}
	cases := []tc{
		{
			name:    "balance",
			body:    map[string]interface{}{"amount": 40, "gift_used": 60},
			wantMsg: "乐币余额不足",
		},
		{
			name:    "ratio",
			body:    map[string]interface{}{"amount": 60, "gift_used": 40},
			wantMsg: "乐币抵扣超出本单上限",
		},
		{
			name:    "mismatch",
			body:    map[string]interface{}{"amount": 0, "gift_used": 30},
			wantMsg: "支付金额与订单金额不一致，请返回支付页刷新后重试",
		},
		{
			name:    "coupon",
			body:    map[string]interface{}{"amount": 70, "gift_used": 30, "coupon_code": "VALID"},
			wantMsg: "优惠码与乐币不可同时使用",
		},
	}

	passed := 0
	noRecord := 1
	for _, c := range cases {
		body := map[string]interface{}{
			"order_id":   f.orderID,
			"order_type": "rent",
			"open_id":    "openid-3521",
		}
		for k, v := range c.body {
			body[k] = v
		}
		var before, after int64
		require.NoError(t, f.db.Model(&models.OrderPaymentRecord{}).Count(&before).Error)
		w, resp := postPrepay3521(t, f.router, body)
		require.NoError(t, f.db.Model(&models.OrderPaymentRecord{}).Count(&after).Error)
		if w.Code == http.StatusBadRequest && resp.Code == 40002 && resp.Message == c.wantMsg {
			passed++
		} else {
			t.Logf("R3 case %s unexpected: http=%d resp=%+v body=%s", c.name, w.Code, resp, w.Body.String())
		}
		if before != after {
			noRecord = 0
			t.Logf("R3 case %s created payment record (before=%d after=%d)", c.name, before, after)
		}
	}

	// 合法边界：gift=30(3000分) + amount=70(7000分) == gross 10000，余额 5000，比例上限 3000。
	wValid, respValid := postPrepay3521(t, f.router, map[string]interface{}{
		"order_id":   f.orderID,
		"order_type": "rent",
		"amount":     70,
		"gift_used":  30,
		"open_id":    "openid-3521",
	})
	validOK := wValid.Code == http.StatusOK && respValid.Code == 20000

	// 红证：ratio 用例（gift=40=4000, amount=60=6000）满足金额一致性与余额校验，
	// 仅被「比例上限 3000」拦截 —— 去掉该校验即会被接受。
	ratioGift := models.Cents(4000)
	ratioAmount := models.Cents(6000)
	gross := models.Cents(10000)
	balance := models.Cents(5000)
	maxGift := models.Cents(math.Floor(float64(gross) * 0.3))
	redProof := ratioAmount+ratioGift == gross && ratioGift <= balance && ratioGift > maxGift

	t.Logf("P3521_GIFT_VALIDATION_CASES=%d", passed)
	t.Logf("P3521_GIFT_VALIDATION_NO_RECORD=%d", noRecord)
	t.Logf("P3521_GIFT_VALIDATION_RED_PROOF=%d", b2i3521(redProof))

	require.Equal(t, 4, passed, "all 4 invalid gift requests must return matching 40002 messages")
	require.Equal(t, 1, noRecord, "invalid gift requests must not create payment records")
	require.True(t, validOK, "valid boundary gift request must return 20000, got http=%d resp=%+v body=%s",
		wValid.Code, respValid, wValid.Body.String())
	require.True(t, redProof, "ratio case must be rejected solely by the ratio cap check")
}

// R4: 迁移工件登记 / 模型列 / 成对迁移文件。
func TestPaymentGiftMigrationArtifact_3521(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	registered := database.MigrationArtifactRegisteredForTest(20261215001, "order_payment_records", "gift_points_used")
	modelColumn := db.Migrator().HasColumn(&models.OrderPaymentRecord{}, "gift_points_used")

	upSQL, upErr := os.ReadFile(gift3521UpPath)
	downSQL, downErr := os.ReadFile(gift3521DownPath)
	pair := upErr == nil && downErr == nil && len(upSQL) > 0 && len(downSQL) > 0 &&
		strings.Contains(string(upSQL), "ADD COLUMN IF NOT EXISTS gift_points_used") &&
		strings.Contains(string(downSQL), "DROP COLUMN IF EXISTS gift_points_used")

	t.Logf("P3521_MIGRATION_ARTIFACT=%d", b2i3521(registered))
	t.Logf("P3521_MODEL_COLUMN=%d", b2i3521(modelColumn))
	t.Logf("P3521_MIGRATION_PAIR=%d", b2i3521(pair))

	require.True(t, registered, "defaultMigrationArtifacts must register 20261215001 order_payment_records.gift_points_used")
	require.True(t, modelColumn, "OrderPaymentRecord must have gift_points_used column")
	require.True(t, pair, "up/down migration pair must exist with ADD/DROP gift_points_used")
}
