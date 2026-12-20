package handlers

// #3516 定向测试：待支付订单金额修改（权限严格门禁 / scope / 金额与快照 /
// 日志与审计逐项明细 / 幂等 / 支付权威金额与旧会话失效）。
//
// 契约 token 由用例以 t.Logf("NAME=VALUE") 输出，scripts/verify-3516.sh 抓取写入
// docs/evidence/3516/R*.txt；token 唯一源 = docs/evidence/3516/plan.md。
//
// 夹具契约：数据访问只经 testfixtures.SetupTestDB(t)（禁止自建连接 / 局部 DDL）。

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
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

type stubAmount3516 struct {
	closed        []string
	nativeAmounts []int64
	jsapiAmounts  []int64
}

func (s *stubAmount3516) CreateJSAPIOrder(_ context.Context, p wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	s.jsapiAmounts = append(s.jsapiAmounts, p.TotalAmount)
	return &wechatpay.JSAPIResult{
		PrepayID:  "stub_prepay_3516",
		Package:   "prepay_id=stub_prepay_3516",
		TimeStamp: "1750003516",
		NonceStr:  "stub3516_nonce",
		SignType:  "RSA",
		Sign:      "stub3516_sign",
	}, nil
}

func (s *stubAmount3516) CreateNativeOrder(_ context.Context, p wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	s.nativeAmounts = append(s.nativeAmounts, p.TotalAmount)
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?pr=stub3516"}, nil
}

func (s *stubAmount3516) CreateH5Order(context.Context, wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return &wechatpay.H5Result{}, nil
}

func (s *stubAmount3516) QueryOrder(context.Context, string) (*wechatpay.QueryResult, error) {
	return &wechatpay.QueryResult{TradeState: "SUCCESS"}, nil
}

func (s *stubAmount3516) CloseOrder(_ context.Context, outTradeNo string) error {
	s.closed = append(s.closed, outTradeNo)
	return nil
}

func (s *stubAmount3516) Refund(context.Context, wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (s *stubAmount3516) QueryRefund(context.Context, string) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (s *stubAmount3516) VerifyPaymentCallback(context.Context, []byte, string, string, string, string) (*wechatpay.CallbackResult, error) {
	return &wechatpay.CallbackResult{}, nil
}

func useAmountClient3516(t *testing.T) *stubAmount3516 {
	t.Helper()
	stub := &stubAmount3516{}
	wechatpay.ResetGlobalForTesting()
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost:5553/api/wechatpay/notify",
		RefundNotifyURL: "http://localhost:5553/api/wechatpay/notify",
	})
	t.Cleanup(func() {
		wechatpay.ResetGlobalForTesting()
		testfixtures.SetupWechatPayMock(t)
	})
	return stub
}

type amountFixture3516 struct {
	db         *gorm.DB
	router     *gin.Engine
	registry   *services.PermissionRegistry
	t          *testing.T
	tenantID   string
	orgA       string
	orgB       string
	customerID string
	adminSub   string
	adminLocal string
	memberSub  string
	memberLoc  string
	merchSub   string
	merchLoc   string
	systemSub  string
	nobitSub   string
	nobitLoc   string
	otherAdm   string
	otherLoc   string
	instrument string
}

func newAmountFixture3516(t *testing.T) *amountFixture3516 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	prevRegistry := middleware.PermissionRegistry
	reg := services.NewPermissionRegistry()
	middleware.PermissionRegistry = reg
	t.Cleanup(func() { middleware.PermissionRegistry = prevRegistry })

	f := &amountFixture3516{
		db:         db,
		registry:   reg,
		t:          t,
		tenantID:   uuid.NewString(),
		orgA:       uuid.NewString(),
		orgB:       uuid.NewString(),
		customerID: uuid.NewString(),
		adminSub:   uuid.NewString(),
		adminLocal: uuid.NewString(),
		memberSub:  uuid.NewString(),
		memberLoc:  uuid.NewString(),
		merchSub:   uuid.NewString(),
		merchLoc:   uuid.NewString(),
		systemSub:  uuid.NewString(),
		nobitSub:   uuid.NewString(),
		nobitLoc:   uuid.NewString(),
		otherAdm:   uuid.NewString(),
		otherLoc:   uuid.NewString(),
		instrument: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, f.tenantID)
	testfixtures.SeedInstrumentFK(t, db, f.instrument, f.tenantID, f.orgA)

	seedUser := func(id, iamSub, orgID, name, role string) {
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: iamSub, TenantID: f.tenantID, OrgID: orgID,
			Username: "u-" + id[:8], Name: name, Status: "active", Role: role,
		}).Error)
	}
	seedUser(f.customerID, f.customerID, f.orgA, "顾客甲", "USER")
	seedUser(f.adminLocal, f.adminSub, f.orgA, "网点管理员", "ADMIN")
	seedUser(f.memberLoc, f.memberSub, f.orgA, "网点员工", "STAFF")
	seedUser(f.merchLoc, f.merchSub, f.tenantID, "商户管理员", "OWNER")
	seedUser(f.nobitLoc, f.nobitSub, f.orgA, "无权限员工", "STAFF")
	seedUser(f.otherLoc, f.otherAdm, f.orgB, "跨网点管理员", "ADMIN")

	r := gin.New()
	r.Use(amountAuthGate3516())
	r.PUT("/api/orders/:id/amounts",
		middleware.ExplicitTenantScope(),
		middleware.RequireCusPermStrict("order:amount_edit"),
		UpdateOrderAmounts)
	r.GET("/api/orders/:id/logs", GetOrderLogs)
	r.GET("/api/orders/:id", GetOrder)
	r.POST("/api/pay/calculate", CalculatePayment)
	r.POST("/api/pay/prepay", PrepayOrder)
	r.POST("/api/orders/:id/pay", PayOrder)
	f.router = r
	return f
}

// amountAuthGate3516 mirrors the authRequired group's anonymous rejection
// (production uses IAMInterceptor; tests inject actor claims via TestActor).
func amountAuthGate3516() gin.HandlerFunc {
	return func(c *gin.Context) {
		ctx := c.Request.Context()
		if middleware.GetUserID(ctx) == "" && middleware.GetTenantID(ctx) == "" {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
			return
		}
		c.Next()
	}
}

func (f *amountFixture3516) bit(t *testing.T, code string) int64 {
	t.Helper()
	bit := f.registry.GetCusPermBit(code)
	require.GreaterOrEqual(t, bit, 0, "permission %s must be registered", code)
	return int64(1) << uint(bit)
}

func (f *amountFixture3516) seedOrder(t *testing.T, status, pb string, deposit, shipping int64, tier string) models.Order {
	t.Helper()
	// t is stored above only for bit(); use explicit arg.
	start := "2026-12-01"
	end := "2026-12-10"
	o := models.Order{
		ID:           uuid.NewString(),
		TenantID:     f.tenantID,
		OrgID:        f.orgA,
		UserID:       f.customerID,
		InstrumentID: f.instrument,
		Level:        "standard",
		LeaseTerm:    1,
		OrderNo:      "YL3516-" + uuid.NewString()[:8],
		MonthlyRent:  models.FromYuan(0),
		Deposit:      models.Cents(deposit),
		ShippingFee:  models.Cents(shipping),
		// Fail-closed settlement fixture: initial cash paid matches the order
		// creation payable (rent 10000 + deposit + shipping = 12500).
		CashPaid:         models.Cents(10000 + deposit + shipping),
		DepositTier:      tier,
		DepositFull:      centsPtr3516(models.Cents(2000)),
		DepositReduced:   centsPtr3516(models.Cents(1000)),
		Status:           status,
		PricingBreakdown: &pb,
		StartDate:        &start,
		EndDate:          &end,
	}
	require.NoError(t, f.db.Create(&o).Error)
	insertInitialTermVersion(f.db, &o)
	var version models.OrderTermVersion
	require.NoError(t, f.db.Where("order_id = ? AND version = ?", o.ID, 1).First(&version).Error)
	return o
}

func centsPtr3516(c models.Cents) *models.Cents { return &c }

const pbAmount3516 = `{"base_daily_rent":1000,"final_daily_rent":1000,"rent_days":10,"total_amount":10000,"deposit":2000,"shipping_fee":500,"total_price":50000,"tier_segments":[{"tier":1,"days":10,"rate":1000,"discount":1,"subtotal":10000}],"pricing_tiers":[{"days_max":30,"daily_rate":1000,"discount_percent":0}]}`

func (f *amountFixture3516) doAs(t *testing.T, actor testutil.TestActor, method, target string, body interface{}) (int, []byte) {
	t.Helper()
	var rdr *bytes.Buffer
	if body != nil {
		raw, err := json.Marshal(body)
		require.NoError(t, err)
		rdr = bytes.NewBuffer(raw)
	}
	var req *http.Request
	if rdr != nil {
		req = httptest.NewRequest(method, target, rdr)
		req.Header.Set("Content-Type", "application/json")
	} else {
		req = httptest.NewRequest(method, target, nil)
	}
	// zero-value actor stays anonymous: do not inject empty keys over nothing.
	if actor.UserID != "" || actor.TenantID != "" || actor.Role != "" {
		req = req.WithContext(actor.InjectContext(req.Context()))
	}
	w := httptest.NewRecorder()
	f.router.ServeHTTP(w, req)
	return w.Code, w.Body.Bytes()
}

type amountResp3516 struct {
	Code    int              `json:"code"`
	Message string           `json:"message"`
	Data    amountEditResult `json:"data"`
}

func (f *amountFixture3516) putAmount(t *testing.T, actor testutil.TestActor, orderID string, body map[string]interface{}) (int, amountResp3516, []byte) {
	t.Helper()
	code, raw := f.doAs(t, actor, http.MethodPut, "/api/orders/"+orderID+"/amounts", body)
	var resp amountResp3516
	_ = json.Unmarshal(raw, &resp)
	return code, resp, raw
}

func (f *amountFixture3516) adminActor() testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.tenantID, OrgID: f.orgA, UserID: f.adminSub, Role: "ADMIN",
		CusPerm: f.bit(f.t, "order:amount_edit"),
	}
}

func (f *amountFixture3516) memberActor() testutil.TestActor {
	return testutil.TestActor{
		TenantID: f.tenantID, OrgID: f.orgA, UserID: f.memberSub, Role: "STAFF",
		CusPerm: f.bit(f.t, "order:amount_edit"),
	}
}

func amountBit3516(v bool) int {
	if v {
		return 1
	}
	return 0
}

// TestOrderAmountEditR1Authz_3516 covers R1: strict permission gate + order visibility scope.
func TestOrderAmountEditR1Authz_3516(t *testing.T) {
	f := newAmountFixture3516(t)
	order := f.seedOrder(t, models.OrderStatusReserved, pbAmount3516, 2000, 500, "full")

	siteAdmin := f.adminActor()
	siteMember := f.memberActor()
	merchantAdmin := testutil.TestActor{
		TenantID: f.tenantID, OrgID: f.tenantID, UserID: f.merchSub, Role: "OWNER",
		CusPerm: f.bit(f.t, "order:read"),
	}
	customer := testutil.TestActor{UserID: f.customerID, Role: "USER"}
	systemAdmin := testutil.TestActor{UserID: f.systemSub, Role: "NAMESPACE_ADMIN"}
	noBit := testutil.TestActor{
		TenantID: f.tenantID, OrgID: f.orgA, UserID: f.nobitSub, Role: "STAFF",
		CusPerm: f.bit(f.t, "order:update"),
	}
	crossOrg := testutil.TestActor{
		TenantID: f.tenantID, OrgID: f.orgB, UserID: f.otherAdm, Role: "ADMIN",
		CusPerm: f.bit(f.t, "order:amount_edit"),
	}

	body := func(rid string, rent int64) map[string]interface{} {
		return map[string]interface{}{
			"monthly_rent_cents": rent,
			"reason_text":        "权限验证",
			"request_id":         rid,
		}
	}

	codeAdmin, respAdmin, raw := f.putAmount(t, siteAdmin, order.ID, body("r1-admin", 9000))
	require.Equal(t, http.StatusOK, codeAdmin, raw)
	require.Equal(t, 20000, respAdmin.Code)
	codeMember, respMember, raw := f.putAmount(t, siteMember, order.ID, body("r1-member", 8500))
	require.Equal(t, http.StatusOK, codeMember, raw)
	require.Equal(t, 20000, respMember.Code)
	siteAdminOK := codeAdmin == http.StatusOK && respAdmin.Code == 20000
	siteMemberOK := codeMember == http.StatusOK && respMember.Code == 20000

	c1, _, raw := f.putAmount(t, merchantAdmin, order.ID, body("r1-merchant", 8000))
	require.Equal(t, http.StatusForbidden, c1, raw)
	c2, _, raw := f.putAmount(t, customer, order.ID, body("r1-customer", 8000))
	require.Equal(t, http.StatusForbidden, c2, raw)
	c3, _, raw := f.putAmount(t, systemAdmin, order.ID, body("r1-system", 8000))
	require.Equal(t, http.StatusForbidden, c3, raw)
	c4, _, raw := f.putAmount(t, noBit, order.ID, body("r1-nobit", 8000))
	require.Equal(t, http.StatusForbidden, c4, raw)
	c5, _, raw := f.putAmount(t, crossOrg, order.ID, body("r1-cross", 8000))
	require.Equal(t, http.StatusNotFound, c5, raw)
	c6, _, raw := f.putAmount(t, testutil.TestActor{}, order.ID, body("r1-anon", 8000))
	require.Equal(t, http.StatusUnauthorized, c6, raw)

	t.Logf("AUTHZ_SITE_ADMIN_200=%d", amountBit3516(siteAdminOK))
	t.Logf("AUTHZ_SITE_MEMBER_200=%d", amountBit3516(siteMemberOK))
	t.Logf("AUTHZ_MERCHANT_ADMIN_403=%d", amountBit3516(c1 == http.StatusForbidden))
	t.Logf("AUTHZ_CUSTOMER_403=%d", amountBit3516(c2 == http.StatusForbidden))
	t.Logf("AUTHZ_SYSTEM_ADMIN_403=%d", amountBit3516(c3 == http.StatusForbidden))
	t.Logf("AUTHZ_NO_BIT_403=%d", amountBit3516(c4 == http.StatusForbidden))
	t.Logf("AUTHZ_CROSS_ORG_404=%d", amountBit3516(c5 == http.StatusNotFound))
	t.Logf("AUTHZ_ANON_401=%d", amountBit3516(c6 == http.StatusUnauthorized))

	// Role templates: only site_admin / site_member get the code by default.
	hasCode := func(role string) bool {
		for _, c := range services.AllRoleTemplates[role].CusPermCodes {
			if c == "order:amount_edit" {
				return true
			}
		}
		return false
	}
	require.True(t, hasCode("site_admin"))
	require.True(t, hasCode("site_member"))
	for _, role := range []string{"namespace_admin", "sys_admin", "merchant_admin", "merchant_staff", "repair_technician", "customer"} {
		require.False(t, hasCode(role), "role %s must not get order:amount_edit by default", role)
	}
}

// TestOrderAmountEditR2Apply_3516 covers R2: amount edits, PB/fee_detail/payable
// consistency, state/validation errors, idempotency, order_logs/audit details.
func TestOrderAmountEditR2Apply_3516(t *testing.T) {
	f := newAmountFixture3516(t)
	order := f.seedOrder(t, models.OrderStatusReserved, pbAmount3516, 2000, 500, "full")
	paidOrder := f.seedOrder(t, models.OrderStatusPaid, pbAmount3516, 2000, 500, "full")
	admin := f.adminActor()

	firstBody := map[string]interface{}{
		"monthly_rent_cents": 8000,
		"deposit_cents":      3000,
		"shipping_fee_cents": 1000,
		"reason_code":        "negotiation_discount",
		"reason_text":        "协商调整租金押金物流",
		"request_id":         "r2-first",
	}
	code, resp, raw := f.putAmount(t, admin, order.ID, firstBody)
	require.Equal(t, http.StatusOK, code, raw)
	require.Equal(t, 20000, resp.Code, raw)

	itemsByField := map[string]amountEditItem{}
	for _, it := range resp.Data.Items {
		itemsByField[it.Field] = it
	}
	rentOK := itemsByField["monthly_rent"].BeforeCents == 10000 && itemsByField["monthly_rent"].AfterCents == 8000 &&
		itemsByField["monthly_rent"].DeltaCents == -2000
	depositOK := itemsByField["deposit"].BeforeCents == 2000 && itemsByField["deposit"].AfterCents == 3000 &&
		itemsByField["deposit"].DeltaCents == 1000
	shippingOK := itemsByField["shipping_fee"].BeforeCents == 500 && itemsByField["shipping_fee"].AfterCents == 1000 &&
		itemsByField["shipping_fee"].DeltaCents == 500

	var saved models.Order
	require.NoError(t, f.db.Where("id = ?", order.ID).First(&saved).Error)
	require.Equal(t, models.Cents(8000), saved.MonthlyRent)
	require.Equal(t, models.Cents(3000), saved.Deposit)
	require.Equal(t, models.Cents(1000), saved.ShippingFee)
	require.Equal(t, "", saved.DepositTier, "deposit edit must clear deposit_tier")
	require.NotNil(t, saved.PricingBreakdown)
	var pb map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*saved.PricingBreakdown), &pb))
	_, keptTiers := pb["pricing_tiers"]
	require.True(t, keptTiers, "pricing_tiers must be preserved")
	// instrument list price snapshot must not be overwritten with the payable sum (audit Bug 4)
	require.Equal(t, float64(50000), pb["total_price"], "pricing_breakdown.total_price must be preserved")
	rentOK = rentOK && pb["total_price"] == float64(50000)

	payableMatch := resp.Data.TotalBeforeCents == 12500 && resp.Data.TotalAfterCents == 12000
	// payment-calculate must agree with the new payable.
	calcCode, calcRaw := f.doAs(t, admin, http.MethodPost, "/api/pay/calculate", map[string]interface{}{"type": "rent", "id": order.ID})
	require.Equal(t, http.StatusOK, calcCode, string(calcRaw))
	var calcResp struct {
		Code int `json:"code"`
		Data struct {
			Amount float64 `json:"amount"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(calcRaw, &calcResp))
	payableMatch = payableMatch && calcResp.Code == 20000 && int64(calcResp.Data.Amount) == 12000

	// GET /api/orders/:id → fee_detail consistency (rent/shipping/deposit).
	feeCode, feeRaw := f.doAs(t, admin, http.MethodGet, "/api/orders/"+order.ID, nil)
	require.Equal(t, http.StatusOK, feeCode, string(feeRaw))
	var orderResp struct {
		Code int `json:"code"`
		Data struct {
			FeeDetail struct {
				PayableBlock struct {
					ActualRent  map[string]interface{} `json:"actual_rent"`
					ShippingFee map[string]interface{} `json:"shipping_fee"`
				} `json:"payable_block"`
				PaidBlock struct {
					Deposit map[string]interface{} `json:"deposit"`
				} `json:"paid_block"`
			} `json:"fee_detail"`
			OrderLogs []struct {
				Event  string          `json:"event"`
				Detail json.RawMessage `json:"detail"`
			} `json:"order_logs"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(feeRaw, &orderResp), string(feeRaw))
	num := func(v interface{}) int64 {
		if f, ok := v.(float64); ok {
			return int64(f)
		}
		return -1
	}
	feeDetailMatch := num(orderResp.Data.FeeDetail.PayableBlock.ActualRent["amount"]) == 8000 &&
		num(orderResp.Data.FeeDetail.PayableBlock.ShippingFee["amount"]) == 1000 &&
		num(orderResp.Data.FeeDetail.PaidBlock.Deposit["amount"]) == 3000
	// real order creation writes order_term_versions(version=1); the edit must sync
	// it so computeSettlement's version-preferring path agrees with the new rent.
	var termVersion models.OrderTermVersion
	require.NoError(t, f.db.Where("order_id = ? AND version = ?", order.ID, 1).First(&termVersion).Error)
	var termSegments []services.TierSegment
	require.NoError(t, json.Unmarshal([]byte(termVersion.TierSegments), &termSegments))
	versionMatch := termVersion.TotalAmount == models.Cents(8000) && len(termSegments) == 1 &&
		termSegments[0].Days == 10 && int64(termSegments[0].Subtotal) == 8000 &&
		int64(termSegments[0].Rate) == 800
	feeDetailMatch = feeDetailMatch && versionMatch

	// GET logs: detail must be a JSON object (not an escaped string) with 3 items.
	logsCode, logsRaw := f.doAs(t, admin, http.MethodGet, "/api/orders/"+order.ID+"/logs?page=1&pageSize=50", nil)
	require.Equal(t, http.StatusOK, logsCode, string(logsRaw))
	var logsResp struct {
		Code int `json:"code"`
		Data struct {
			Logs []struct {
				Event  string          `json:"event"`
				Detail json.RawMessage `json:"detail"`
			} `json:"logs"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(logsRaw, &logsResp), string(logsRaw))
	var logDetail map[string]interface{}
	logDetailItems := 0
	logDetailObject := false
	for _, lg := range logsResp.Data.Logs {
		if lg.Event != "amount_edited" {
			continue
		}
		trimmed := bytes.TrimSpace(lg.Detail)
		if len(trimmed) > 0 && trimmed[0] == '{' {
			var m map[string]interface{}
			if json.Unmarshal(trimmed, &m) == nil {
				logDetailObject = true
				logDetail = m
			}
		}
	}
	if logDetail != nil {
		if arr, ok := logDetail["items"].([]interface{}); ok {
			logDetailItems = len(arr)
		}
	}
	orderDetailObject := false
	for _, ol := range orderResp.Data.OrderLogs {
		if ol.Event != "amount_edited" {
			continue
		}
		trimmed := bytes.TrimSpace(ol.Detail)
		if len(trimmed) > 0 && trimmed[0] == '{' {
			orderDetailObject = true
		}
	}
	logDetailObject = logDetailObject && orderDetailObject

	var auditCount int64
	require.NoError(t, f.db.Model(&models.AuditLog{}).
		Where("action = ? AND resource_type = ? AND resource_id = ?", "order.amount_edited", "order", order.ID).
		Count(&auditCount).Error)
	auditRowOK := auditCount == 1
	var auditRowModel models.AuditLog
	require.NoError(t, f.db.Where("action = ? AND resource_id = ?", "order.amount_edited", order.ID).First(&auditRowModel).Error)
	require.NotNil(t, auditRowModel.Details)
	var auditDetail map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*auditRowModel.Details), &auditDetail))
	require.Equal(t, int64(12000), num(auditDetail["total_after_cents"]))

	// no-change → 400
	cNoChange, _, raw := f.putAmount(t, admin, order.ID, map[string]interface{}{
		"monthly_rent_cents": 8000, "deposit_cents": 3000, "shipping_fee_cents": 1000,
		"reason_text": "无变化", "request_id": "r2-nochange",
	})
	require.Equal(t, http.StatusBadRequest, cNoChange, string(raw))

	// rent-only edit → new log/audit, only changed item recorded
	code, rentOnlyResp, raw := f.putAmount(t, admin, order.ID, map[string]interface{}{
		"monthly_rent_cents": 7500, "reason_text": "仅改租金", "request_id": "r2-rent-only",
	})
	require.Equal(t, http.StatusOK, code, raw)
	require.Len(t, rentOnlyResp.Data.Items, 1)
	unchangedNone := len(rentOnlyResp.Data.Items) == 1 && rentOnlyResp.Data.Items[0].Field == "monthly_rent"
	var latestLog models.OrderLog
	require.NoError(t, f.db.Where("order_id = ? AND event = ?", order.ID, "amount_edited").
		Order("created_at DESC").First(&latestLog).Error)
	require.NotNil(t, latestLog.Detail)
	var latestDetail amountEditDetail
	require.NoError(t, json.Unmarshal([]byte(*latestLog.Detail), &latestDetail))
	unchangedNone = unchangedNone && len(latestDetail.Items) == 1 && latestDetail.Items[0].Field == "monthly_rent"

	// replay first request_id → original response, no extra writes
	var logCountBefore int64
	require.NoError(t, f.db.Model(&models.OrderLog{}).Where("order_id = ? AND event = ?", order.ID, "amount_edited").Count(&logCountBefore).Error)
	var auditCountBefore int64
	require.NoError(t, f.db.Model(&models.AuditLog{}).Where("resource_id = ? AND action = ?", order.ID, "order.amount_edited").Count(&auditCountBefore).Error)
	code, replayResp, raw := f.putAmount(t, admin, order.ID, firstBody)
	require.Equal(t, http.StatusOK, code, raw)
	require.Equal(t, resp.Data, replayResp.Data)
	require.NoError(t, f.db.Where("id = ?", order.ID).First(&saved).Error)
	require.Equal(t, models.Cents(7500), saved.MonthlyRent, "idempotent replay must not mutate order")
	var logCountAfter int64
	require.NoError(t, f.db.Model(&models.OrderLog{}).Where("order_id = ? AND event = ?", order.ID, "amount_edited").Count(&logCountAfter).Error)
	var auditCountAfter int64
	require.NoError(t, f.db.Model(&models.AuditLog{}).Where("resource_id = ? AND action = ?", order.ID, "order.amount_edited").Count(&auditCountAfter).Error)
	var termVersionAfter models.OrderTermVersion
	require.NoError(t, f.db.Where("order_id = ? AND version = ?", order.ID, 1).First(&termVersionAfter).Error)
	require.Equal(t, models.Cents(7500), termVersionAfter.TotalAmount, "rent-only edit must sync term version")
	idempotent := replayResp.Data.TotalAfterCents == 12000 && len(replayResp.Data.Items) == 3 &&
		logCountAfter == logCountBefore && auditCountAfter == auditCountBefore &&
		termVersionAfter.TotalAmount == models.Cents(7500)

	// non-reserved order → 409
	cPaid, _, raw := f.putAmount(t, admin, paidOrder.ID, map[string]interface{}{
		"monthly_rent_cents": 7000, "reason_text": "已支付", "request_id": "r2-paid",
	})
	require.Equal(t, http.StatusConflict, cPaid, string(raw))
	var paidResp amountResp3516
	_ = json.Unmarshal(raw, &paidResp)
	reservedOnly := cPaid == http.StatusConflict && paidResp.Code == 40904

	// negative amount → 400
	cNeg, _, raw := f.putAmount(t, admin, order.ID, map[string]interface{}{
		"monthly_rent_cents": -1, "reason_text": "负数", "request_id": "r2-negative",
	})
	require.Equal(t, http.StatusBadRequest, cNeg, string(raw))
	// empty reason → 400
	cEmpty, _, raw := f.putAmount(t, admin, order.ID, map[string]interface{}{
		"shipping_fee_cents": 600, "reason_text": "   ", "request_id": "r2-empty-reason",
	})
	require.Equal(t, http.StatusBadRequest, cEmpty, string(raw))

	t.Logf("EDIT_RENT_OK=%d", amountBit3516(rentOK))
	t.Logf("EDIT_DEPOSIT_OK=%d", amountBit3516(depositOK))
	t.Logf("EDIT_SHIPPING_OK=%d", amountBit3516(shippingOK))
	t.Logf("EDIT_PAYABLE_MATCH=%d", amountBit3516(payableMatch))
	t.Logf("EDIT_FEE_DETAIL_MATCH=%d", amountBit3516(feeDetailMatch))
	t.Logf("EDIT_RESERVED_ONLY_409=%d", amountBit3516(reservedOnly))
	t.Logf("EDIT_NEGATIVE_400=%d", amountBit3516(cNeg == http.StatusBadRequest))
	t.Logf("EDIT_EMPTY_REASON_400=%d", amountBit3516(cEmpty == http.StatusBadRequest))
	t.Logf("EDIT_NO_CHANGE_400=%d", amountBit3516(cNoChange == http.StatusBadRequest))
	t.Logf("EDIT_IDEMPOTENT=%d", amountBit3516(idempotent))
	t.Logf("EDIT_LOG_ITEMS=%d", logDetailItems)
	t.Logf("EDIT_UNCHANGED_NONE=%d", amountBit3516(unchangedNone))
	t.Logf("EDIT_AUDIT_ROW=%d", amountBit3516(auditRowOK))
	t.Logf("EDIT_LOG_DETAIL_OBJECT=%d", amountBit3516(logDetailObject))
}

// TestOrderAmountEditR6Payment_3516 covers R6: authoritative prepay amount,
// stale pending record close + CloseOrder, deposit tier no-override, stale callback rejection.
func TestOrderAmountEditR6Payment_3516(t *testing.T) {
	f := newAmountFixture3516(t)
	stub := useAmountClient3516(t)
	order := f.seedOrder(t, models.OrderStatusReserved, pbAmount3516, 2000, 500, "full")
	admin := f.adminActor()

	oldOutTradeNo := "rent-old-" + uuid.NewString()[:8]
	oldRecord := models.OrderPaymentRecord{
		ID:         uuid.NewString(),
		TenantID:   f.tenantID,
		UserID:     f.customerID,
		OrderID:    &order.ID,
		OrderType:  "rent",
		OutTradeNo: &oldOutTradeNo,
		Amount:     models.Cents(12500),
		Type:       "payment",
		Status:     "pending",
		CreatedAt:  time.Now(),
		UpdatedAt:  time.Now(),
	}
	require.NoError(t, f.db.Create(&oldRecord).Error)

	code, resp, raw := f.putAmount(t, admin, order.ID, map[string]interface{}{
		"monthly_rent_cents": 8000, "deposit_cents": 3000, "shipping_fee_cents": 1000,
		"reason_text": "调整待支付金额", "request_id": "r6-edit",
	})
	require.Equal(t, http.StatusOK, code, raw)
	require.Equal(t, 20000, resp.Code, raw)

	var closedRec models.OrderPaymentRecord
	require.NoError(t, f.db.Where("id = ?", oldRecord.ID).First(&closedRec).Error)
	oldClosed := closedRec.Status == "closed" && closedRec.FailReason != nil && *closedRec.FailReason == "order_amount_edited"
	closedInWechat := false
	for _, no := range stub.closed {
		if no == oldOutTradeNo {
			closedInWechat = true
			break
		}
	}

	// payment-calculate returns the new payable.
	calcCode, calcRaw := f.doAs(t, admin, http.MethodPost, "/api/pay/calculate", map[string]interface{}{"type": "rent", "id": order.ID})
	require.Equal(t, http.StatusOK, calcCode, string(calcRaw))
	var calcResp struct {
		Code int `json:"code"`
		Data struct {
			Amount float64 `json:"amount"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(calcRaw, &calcResp))
	calcNew := calcResp.Code == 20000 && int64(calcResp.Data.Amount) == 12000

	// Stale client prepay (amount=100 yuan) must create a record at the new
	// authoritative amount, and deposit_tier must not override the edited deposit.
	customerActor := testutil.TestActor{UserID: f.customerID, Role: "USER"}
	prepayCode, prepayRaw := f.doAs(t, customerActor, http.MethodPost, "/api/pay/prepay", map[string]interface{}{
		"order_id":     order.ID,
		"order_type":   "rent",
		"amount":       100,
		"deposit_tier": "full",
	})
	require.Equal(t, http.StatusOK, prepayCode, string(prepayRaw))
	var prepayResp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(prepayRaw, &prepayResp))
	require.Equal(t, 20000, prepayResp.Code, string(prepayRaw))

	var newRecord models.OrderPaymentRecord
	require.NoError(t, f.db.Where("order_id = ? AND order_type = ? AND type = ? AND status = ? AND out_trade_no <> ?",
		order.ID, "rent", "payment", "pending", oldOutTradeNo).Order("created_at DESC").First(&newRecord).Error)
	prepayNewAmount := newRecord.Amount == models.Cents(12000)
	for _, amt := range stub.nativeAmounts {
		if amt != 12000 {
			prepayNewAmount = false
		}
	}
	if len(stub.nativeAmounts) == 0 {
		for _, amt := range stub.jsapiAmounts {
			if amt == 12000 {
				prepayNewAmount = prepayNewAmount && true
			}
		}
	}

	var afterPrepay models.Order
	require.NoError(t, f.db.Where("id = ?", order.ID).First(&afterPrepay).Error)
	depositNoOverride := afterPrepay.Deposit == models.Cents(3000) && afterPrepay.DepositTier == ""

	// Old closed record callback (old amount) must be rejected; order remains reserved.
	gin.SetMode(gin.TestMode)
	wc := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(wc)
	c.Request = httptest.NewRequest(http.MethodPost, "/api/wechatpay/notify", nil)
	ok := processPaymentCallback(c, &wechatpay.CallbackResult{
		OutTradeNo:    oldOutTradeNo,
		TransactionID: "wx-old-" + uuid.NewString()[:8],
		Amount:        12500,
		Success:       true,
	})
	var afterCallback models.Order
	require.NoError(t, f.db.Where("id = ?", order.ID).First(&afterCallback).Error)
	staleRejected := !ok && afterCallback.Status == models.OrderStatusReserved

	// Same guard on the legacy PayOrder entry: after a manual deposit edit the
	// payment page deposit_tier must not overwrite the staff-adjusted deposit.
	payOrder := f.seedOrder(t, models.OrderStatusReserved, pbAmount3516, 2000, 500, "full")
	payEditCode, _, payEditRaw := f.putAmount(t, admin, payOrder.ID, map[string]interface{}{
		"deposit_cents": 3000, "reason_text": "人工调整押金", "request_id": "r6-pay-edit",
	})
	require.Equal(t, http.StatusOK, payEditCode, string(payEditRaw))
	payCode, payRaw := f.doAs(t, customerActor, http.MethodPost, "/api/orders/"+payOrder.ID+"/pay", map[string]interface{}{
		"deposit_tier": "full",
	})
	require.Equal(t, http.StatusOK, payCode, string(payRaw))
	var afterPayOrder models.Order
	require.NoError(t, f.db.Where("id = ?", payOrder.ID).First(&afterPayOrder).Error)
	payDepositNoOverride := afterPayOrder.Deposit == models.Cents(3000) &&
		afterPayOrder.DepositTier == "" && afterPayOrder.Status == models.OrderStatusPaid
	depositNoOverride = depositNoOverride && payDepositNoOverride

	t.Logf("PAY_PREPAY_NEW_AMOUNT=%d", amountBit3516(prepayNewAmount))
	t.Logf("PAY_OLD_PENDING_CLOSED=%d", amountBit3516(oldClosed && closedInWechat))
	t.Logf("PAY_STALE_CALLBACK_REJECTED=%d", amountBit3516(staleRejected))
	t.Logf("PAY_DEPOSIT_TIER_NO_OVERRIDE=%d", amountBit3516(depositNoOverride))
	t.Logf("PAY_CALC_NEW_AMOUNT=%d", amountBit3516(calcNew))
}
