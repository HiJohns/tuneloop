package handlers

// #3013 [Follow-up to #2797] 5xx 固定中文文案分支补上游错误日志 + 去文案裸 UUID/枚举。
//
// 本文件锁定 23 个站点（A01–A18 / B01–B04 / C01）的双证据：
//  1. 响应：HTTP 状态 + 业务 code 与修前逐字一致；message = 固定中文（A 组冻结文案，
//     B 组与 CreateOrder 同名分支逐字一致，C01 去枚举），且**不**含上游原文、不含
//     乐器 UUID 形态（`[0-9a-f]{8}-`）、不含内部枚举词（rent/renewal/membership）；
//  2. 日志：同一请求的服务端日志必须含**原始上游错误**（A10/A12 因主键冲突是真实上游
//     错误；C01 为请求校验分支，日志含被移除的 orderType）。
//
// 注入机制只存在于测试代码（生产路径零改动，Decision Lock D5）：
//   - DB 侧：GORM 回调 testkit3013:<ID>:<op>:<table>（Before gorm:<op>）+ tx.AddError
//     哨兵错误，按 `Statement.Table` + 第 N 次命中；t.Cleanup Remove。
//   - 微信支付侧：wechatpay.SetClientForTesting(failClient3013{}) 失败桩。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"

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

// ---------------------------------------------------------------- 断言口径

var (
	// 乐器 UUID 形态（用户面文案禁入）。
	uuidToken3013 = regexp.MustCompile(`[0-9a-f]{8}-`)
	// 内部枚举词（用户面文案禁入；C01 曾拼 "业务类型为 rent"）。
	enumWords3013 = []string{"rent", "renewal", "membership"}
)

type observed3013 struct {
	status  int
	code    float64
	message string
	logs    string
}

type harness3013 struct {
	t        *testing.T
	db       *gorm.DB
	logs     *bytes.Buffer
	sentinel error
}

func newHarness3013(t *testing.T) *harness3013 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	var buf bytes.Buffer
	oldWriter := log.Writer()
	oldFlags := log.Flags()
	log.SetOutput(&buf)
	log.SetFlags(0)
	t.Cleanup(func() {
		log.SetOutput(oldWriter)
		log.SetFlags(oldFlags)
	})
	return &harness3013{t: t, db: db, logs: &buf}
}

// install3013 在 <op> 的 gorm:<op> 之前注册注入回调，命中 `Statement.Table == table`
// 的第 nth 次时写入哨兵错误（随后 gorm:<op> 因 db.Error != nil 直接跳过真实语句）。
func (h *harness3013) install3013(id, op, table string, nth int, match func(*gorm.Statement) bool) {
	h.t.Helper()
	require.NotNil(h.t, h.sentinel, "%s: sentinel must be set before install", id)

	name := "testkit3013:" + id + ":" + op + ":" + table
	hits := 0
	fn := func(tx *gorm.DB) {
		if tx.Statement == nil || tx.Statement.Table != table {
			return
		}
		if match != nil && !match(tx.Statement) {
			return
		}
		hits++
		if hits == nth {
			tx.AddError(h.sentinel)
		}
	}

	cb := h.db.Callback()
	var err error
	switch op {
	case "create":
		err = cb.Create().Before("gorm:create").Register(name, fn)
	case "update":
		err = cb.Update().Before("gorm:update").Register(name, fn)
	case "query":
		err = cb.Query().Before("gorm:query").Register(name, fn)
	default:
		h.t.Fatalf("%s: unsupported inject op %q", id, op)
	}
	require.NoError(h.t, err, "%s: register %s", id, name)
	h.t.Cleanup(func() {
		var rmErr error
		switch op {
		case "create":
			rmErr = cb.Create().Remove(name)
		case "update":
			rmErr = cb.Update().Remove(name)
		case "query":
			rmErr = cb.Query().Remove(name)
		}
		require.NoError(h.t, rmErr, "%s: remove %s", id, name)
	})
}

func router3013(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	register(r)
	return r
}

func (h *harness3013) do3013(r *gin.Engine, method, path string, body interface{}) observed3013 {
	h.t.Helper()
	var reader *bytes.Reader
	if body != nil {
		b, err := json.Marshal(body)
		require.NoError(h.t, err)
		reader = bytes.NewReader(b)
	} else {
		reader = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	code, _ := resp["code"].(float64)
	msg, _ := resp["message"].(string)
	return observed3013{status: w.Code, code: code, message: msg, logs: h.logs.String()}
}

func flag3013(b bool) int {
	if b {
		return 1
	}
	return 0
}

// verify3013 断言并输出唯一一条机器行：CASE=<ID> STATUS=… CODE=… LOG_RAW=…
func (h *harness3013) verify3013(id string, got observed3013, wantHTTP int, wantCode float64, wantMsg, logNeed string) {
	h.t.Helper()

	sentinelText := ""
	if h.sentinel != nil {
		sentinelText = h.sentinel.Error()
	}
	logHit := logNeed != "" && strings.Contains(got.logs, logNeed)
	rawInMsg := sentinelText != "" && strings.Contains(got.message, sentinelText)
	idTokenInMsg := uuidToken3013.MatchString(got.message)
	for _, w := range enumWords3013 {
		if strings.Contains(got.message, w) {
			idTokenInMsg = true
		}
	}

	ok := got.status == wantHTTP && got.code == wantCode && got.message == wantMsg &&
		!rawInMsg && !idTokenInMsg && logHit
	verdict := "FAIL"
	if ok {
		verdict = "PASS"
	}
	fmt.Printf("CASE=%s STATUS=%d CODE=%d LOG_RAW=%d RAW_IN_MSG=%d ID_TOKEN_IN_MSG=%d VERDICT=%s\n",
		id, got.status, int64(got.code), flag3013(logHit), flag3013(rawInMsg), flag3013(idTokenInMsg), verdict)

	require.Equal(h.t, wantHTTP, got.status, "%s: http status", id)
	require.Equal(h.t, wantCode, got.code, "%s: business code", id)
	require.Equal(h.t, wantMsg, got.message, "%s: message must be the frozen/target text", id)
	require.False(h.t, rawInMsg, "%s: upstream error must not leak into message (message=%q)", id, got.message)
	require.False(h.t, idTokenInMsg, "%s: message must not carry UUID/enum tokens (message=%q)", id, got.message)
	require.True(h.t, logHit, "%s: server log must carry %q; logs=%s", id, logNeed, got.logs)
}

// ---------------------------------------------------------------- seeds

func (h *harness3013) seedInstrument3013(tenantID, orgID, instrumentID string, deposit, reduced *float64) {
	h.t.Helper()
	inst := models.Instrument{
		ID:             instrumentID,
		TenantID:       tenantID,
		SN:             "SN-" + uuid.New().String()[:8],
		StockStatus:    "available",
		Pricing:        `[{"daily_rent": 10.0, "weekly_rent": 70.0, "monthly_rent": 240.0, "deposit": 500.0}]`,
		Specifications: "{}",
	}
	if orgID != "" {
		org := orgID
		inst.OrgID = &org
	}
	if deposit != nil {
		c := models.FromYuan(*deposit)
		inst.Deposit = &c
	}
	if reduced != nil {
		c := models.FromYuan(*reduced)
		inst.DepositReduced = &c
	}
	require.NoError(h.t, h.db.Create(&inst).Error)
}

func (h *harness3013) seedOrder3013(tenantID, orgID, userID, instrumentID, status string) string {
	h.t.Helper()
	orderID := uuid.New().String()
	require.NoError(h.t, h.db.Create(&models.Order{
		ID:           orderID,
		TenantID:     tenantID,
		OrgID:        orgID,
		UserID:       userID,
		InstrumentID: instrumentID,
		Level:        "standard",
		LeaseTerm:    3,
		Status:       status,
		MonthlyRent:  models.FromYuan(30),
		Deposit:      models.FromYuan(500),
		// Fail-closed settlement fixture: held deposit must be backed by cash paid.
		CashPaid: models.FromYuan(500),
	}).Error)
	return orderID
}

// tenantUserInst3013 是 A02–A09 共用的最小夹具：租户 + 用户行（FK）+ 乐器 + 可选订单。
func (h *harness3013) tenantUserInst3013() (tenantID, orgID, userID, instrumentID string) {
	h.t.Helper()
	tenantID = uuid.New().String()
	orgID = uuid.New().String()
	userID = uuid.New().String()
	instrumentID = uuid.New().String()
	testfixtures.SeedTenantFK(h.t, h.db, tenantID)
	testfixtures.SeedUserFK(h.t, h.db, userID, tenantID, orgID)
	h.seedInstrument3013(tenantID, orgID, instrumentID, nil, nil)
	return tenantID, orgID, userID, instrumentID
}

// ---------------------------------------------------------------- 微信支付失败桩

type failClient3013 struct{ err error }

func (c failClient3013) CreateJSAPIOrder(_ context.Context, _ wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	return nil, c.err
}
func (c failClient3013) CreateNativeOrder(_ context.Context, _ wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	return nil, c.err
}
func (c failClient3013) CreateH5Order(_ context.Context, _ wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return nil, c.err
}
func (c failClient3013) QueryOrder(_ context.Context, _ string) (*wechatpay.QueryResult, error) {
	return nil, c.err
}
func (c failClient3013) CloseOrder(_ context.Context, _ string) error { return c.err }
func (c failClient3013) Refund(_ context.Context, _ wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return nil, c.err
}
func (c failClient3013) QueryRefund(_ context.Context, _ string) (*wechatpay.RefundResult, error) {
	return nil, c.err
}
func (c failClient3013) VerifyPaymentCallback(_ context.Context, _ []byte, _, _, _, _ string) (*wechatpay.CallbackResult, error) {
	return nil, c.err
}

func (h *harness3013) installWechatPayStub3013() {
	h.t.Helper()
	prevClient := wechatpay.GetClient()
	prevCfg := wechatpay.GetConfig()
	wechatpay.SetClientForTesting(failClient3013{err: h.sentinel}, &wechatpay.Config{
		AppID:           "wx3013test",
		MchID:           "1900003013",
		NotifyURL:       "http://127.0.0.1:1/api/wechatpay/notify",
		RefundNotifyURL: "http://127.0.0.1:1/api/wechatpay/notify",
	})
	// openid 回填（IAM 绑定表）必须快速失败，且不阻断支付桩分支。
	services.SetIAMInternalURLForTesting("http://127.0.0.1:1")
	h.t.Cleanup(func() {
		wechatpay.SetClientForTesting(prevClient, prevCfg)
		services.SetIAMInternalURLForTesting("")
	})
}

// ---------------------------------------------------------------- A01–A09（order.go）

func run3013A01(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A01")
	tenantID, orgID, userID, _ := h.tenantUserInst3013()
	h.install3013("A01", "query", "orders", 1, nil)

	r := router3013(testutil.MakeSiteAdmin(tenantID, orgID, userID), func(e *gin.Engine) {
		e.GET("/api/orders/:id", GetOrder)
	})
	got := h.do3013(r, http.MethodGet, "/api/orders/"+uuid.New().String(), nil)
	h.verify3013("A01", got, http.StatusInternalServerError, 50000,
		"查询订单失败，请稍后重试", h.sentinel.Error())
}

func run3013A02(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A02")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusReserved)
	h.install3013("A02", "update", "orders", 1, nil)

	r := router3013(testutil.MakeSiteAdmin(tenantID, orgID, userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/pay", PayOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/pay", nil)
	h.verify3013("A02", got, http.StatusInternalServerError, 50000,
		"更新订单状态失败，请稍后重试", h.sentinel.Error())
}

func run3013A03(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A03")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusReserved)
	// #1 = status -> paid（放行），#2 = delivery_address（命中注入）
	h.install3013("A03", "update", "orders", 2, nil)

	r := router3013(testutil.MakeSiteAdmin(tenantID, orgID, userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/pay", PayOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/pay", map[string]interface{}{
		"delivery_address": "北京市朝阳区测试路 1 号",
	})
	h.verify3013("A03", got, http.StatusInternalServerError, 50000,
		"更新收货地址失败，请稍后重试", h.sentinel.Error())
}

func run3013A04(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A04")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusPaid)
	h.install3013("A04", "update", "orders", 1, nil)

	r := router3013(testutil.MakeSiteAdmin(tenantID, orgID, userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/pickup", PickupOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/pickup", nil)
	h.verify3013("A04", got, http.StatusInternalServerError, 50000,
		"更新订单状态失败，请稍后重试", h.sentinel.Error())
}

func run3013A05(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A05")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusInLease)
	h.install3013("A05", "update", "orders", 1, nil)

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/return", ReturnOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/return", nil)
	h.verify3013("A05", got, http.StatusInternalServerError, 50000,
		"更新订单状态失败，请稍后重试", h.sentinel.Error())
}

func run3013A06(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A06")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusInLease)
	h.install3013("A06", "update", "instruments", 1, nil)

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/return", ReturnOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/return", nil)
	h.verify3013("A06", got, http.StatusInternalServerError, 50000,
		"更新乐器状态失败，请稍后重试", h.sentinel.Error())
}

func run3013A07(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A07")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusInLease)
	h.install3013("A07", "create", "order_status_history", 1, nil)

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/return", ReturnOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/return", nil)
	h.verify3013("A07", got, http.StatusInternalServerError, 50000,
		"记录订单状态变更失败，请稍后重试", h.sentinel.Error())
}

func run3013A08(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A08")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusReserved)
	h.install3013("A08", "update", "orders", 1, nil)

	r := router3013(testutil.MakeSiteAdmin(tenantID, orgID, userID), func(e *gin.Engine) {
		e.POST("/api/orders/:id/cancel", CancelOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/orders/"+orderID+"/cancel", nil)
	h.verify3013("A08", got, http.StatusInternalServerError, 50000,
		"更新订单状态失败，请稍后重试", h.sentinel.Error())
}

func run3013A09(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A09")
	tenantID, orgID, userID, instrumentID := h.tenantUserInst3013()
	orderID := h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusReserved)
	h.install3013("A09", "update", "orders", 1, nil)

	r := router3013(testutil.MakeSiteAdmin(tenantID, orgID, userID), func(e *gin.Engine) {
		e.PUT("/api/orders/:id/admin-update", AdminUpdateOrder)
	})
	got := h.do3013(r, http.MethodPut, "/api/orders/"+orderID+"/admin-update", map[string]interface{}{
		"status": models.OrderStatusPaid,
	})
	h.verify3013("A09", got, http.StatusInternalServerError, 50000,
		"更新订单失败，请稍后重试", h.sentinel.Error())
}

// ---------------------------------------------------------------- A10–A13（user_rental.go）

// selectlessUsersQuery3013 匹配「无 Select 的 users 查询」——EnsureLocalUser 的
// iam_sub 查询与下单路径的 `where id = ?` 查询都无 Select；CheckIdentityForOrder
// 走 Select(...) 因此不参与计数（计划 §3.3 A10/A12）。
func selectlessUsersQuery3013(stmt *gorm.Statement) bool {
	return len(stmt.Selects) == 0
}

// customerOrderSeed3013 是 CreateOrder / BatchCreateOrder 共用夹具（guest 语义：
// 上下文无 tid/org，租户与 org 由乐器推导）。
func customerOrderSeed3013(h *harness3013) (tenantID, orgID, userID, instrumentID string) {
	h.t.Helper()
	tenantID = uuid.New().String()
	orgID = uuid.New().String()
	userID = uuid.New().String()
	instrumentID = uuid.New().String()
	testfixtures.SeedTenantFK(h.t, h.db, tenantID)
	testutil.SeedVerifiedCustomer(h.t, h.db, tenantID, orgID, userID)
	h.seedInstrument3013(tenantID, orgID, instrumentID, nil, nil)
	return tenantID, orgID, userID, instrumentID
}

func run3013A10(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A10")
	_, _, userID, instrumentID := customerOrderSeed3013(h)
	// #1 = EnsureLocalUser(iam_sub) 放行；#2 = `where id = ?` 命中 → 影子用户分支
	h.install3013("A10", "query", "users", 2, selectlessUsersQuery3013)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders", hnd.CreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders", map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2024-01-01",
		"end_date":      "2024-01-15",
	})
	// 影子用户 Create 因主键/iam_sub 唯一冲突**真实**失败 → 日志是真实上游错误
	h.verify3013("A10", got, http.StatusInternalServerError, 50000,
		"创建用户记录失败，请稍后重试", "duplicate key")
}

func run3013A11(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A11")
	_, _, userID, instrumentID := customerOrderSeed3013(h)
	h.install3013("A11", "create", "orders", 1, nil)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders", hnd.CreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders", map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2024-01-01",
		"end_date":      "2024-01-15",
	})
	h.verify3013("A11", got, http.StatusInternalServerError, 50000,
		"创建订单失败，请稍后重试", h.sentinel.Error())
}

func run3013A12(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A12")
	_, _, userID, instrumentID := customerOrderSeed3013(h)
	h.install3013("A12", "query", "users", 2, selectlessUsersQuery3013)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders/batch", hnd.BatchCreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instrumentID, "start_date": "2024-01-01", "end_date": "2024-01-15"},
		},
	})
	h.verify3013("A12", got, http.StatusInternalServerError, 50000,
		"创建用户记录失败，请稍后重试", "duplicate key")
}

func run3013A13(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A13")
	userID := uuid.New().String()
	h.install3013("A13", "query", "electronic_contracts", 1, nil)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.GET("/api/user/contracts", hnd.ListContracts)
	})
	got := h.do3013(r, http.MethodGet, "/api/user/contracts", nil)
	h.verify3013("A13", got, http.StatusInternalServerError, 50000,
		"查询合同失败，请稍后重试", h.sentinel.Error())
}

// ---------------------------------------------------------------- A14–A18（wechatpay_prepay.go）

// prepaySeed3013 是 PrepayOrder / QueryPayment 共用夹具：租户 + 实名用户 + 乐器 + 订单。
func prepaySeed3013(h *harness3013) (tenantID, orgID, userID, orderID string) {
	h.t.Helper()
	tenantID = uuid.New().String()
	orgID = uuid.New().String()
	userID = uuid.New().String()
	instrumentID := uuid.New().String()
	testfixtures.SeedTenantFK(h.t, h.db, tenantID)
	testutil.SeedVerifiedCustomer(h.t, h.db, tenantID, orgID, userID)
	h.seedInstrument3013(tenantID, orgID, instrumentID, nil, nil)
	orderID = h.seedOrder3013(tenantID, orgID, userID, instrumentID, models.OrderStatusReserved)
	return tenantID, orgID, userID, orderID
}

func run3013A14(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A14")
	_, _, userID, orderID := prepaySeed3013(h)
	h.installWechatPayStub3013()

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/pay/prepay", PrepayOrder)
	})
	// 无 open_id + 非 weapp UA → Native（扫码）分支
	got := h.do3013(r, http.MethodPost, "/api/pay/prepay", map[string]interface{}{
		"order_type": "rent",
		"order_id":   orderID,
		"amount":     10,
	})
	h.verify3013("A14", got, http.StatusInternalServerError, 50000,
		"创建支付单失败，请稍后重试", h.sentinel.Error())
}

func run3013A15(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A15")
	_, _, userID, orderID := prepaySeed3013(h)
	h.installWechatPayStub3013()

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/pay/prepay", PrepayOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/pay/prepay", map[string]interface{}{
		"order_type": "rent",
		"order_id":   orderID,
		"amount":     10,
		"open_id":    "o3013",
	})
	h.verify3013("A15", got, http.StatusInternalServerError, 50000,
		"创建支付单失败，请稍后重试", h.sentinel.Error())
}

func run3013A16(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A16")
	_, _, userID, _ := prepaySeed3013(h)
	h.installWechatPayStub3013()

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/pay/prepay", PrepayOrder)
	})
	// order_id 为空 → 跳过续期天数回填，直达 renewal JSAPI 分支
	got := h.do3013(r, http.MethodPost, "/api/pay/prepay", map[string]interface{}{
		"order_type": "renewal",
		"amount":     10,
		"open_id":    "o3013",
	})
	h.verify3013("A16", got, http.StatusInternalServerError, 50000,
		"创建支付单失败，请稍后重试", h.sentinel.Error())
}

func run3013A17(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A17")
	_, _, userID, _ := prepaySeed3013(h)
	h.installWechatPayStub3013()

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/pay/prepay", PrepayOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/pay/prepay", map[string]interface{}{
		"order_type": "membership",
		"amount":     10,
		"open_id":    "o3013",
	})
	h.verify3013("A17", got, http.StatusInternalServerError, 50000,
		"创建支付单失败，请稍后重试", h.sentinel.Error())
}

func run3013A18(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: A18")
	tenantID, _, userID, _ := prepaySeed3013(h)
	h.installWechatPayStub3013()

	outTradeNo := "T3013"
	require.NoError(t, h.db.Create(&models.OrderPaymentRecord{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		UserID:     userID,
		OrderType:  "rent",
		OutTradeNo: &outTradeNo,
		Amount:     models.FromYuan(10),
		Type:       "payment",
		Status:     "pending",
	}).Error)

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/pay/query", QueryPayment)
	})
	got := h.do3013(r, http.MethodPost, "/api/pay/query", map[string]interface{}{
		"out_trade_no": outTradeNo,
	})
	h.verify3013("A18", got, http.StatusInternalServerError, 50000,
		"查询支付记录失败，请稍后重试", h.sentinel.Error())
}

// ---------------------------------------------------------------- B01–B04（BatchCreateOrder）

func (h *harness3013) batchBody3013(instrumentID string, extra map[string]interface{}) map[string]interface{} {
	h.t.Helper()
	body := map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instrumentID, "start_date": "2024-01-01", "end_date": "2024-01-15"},
		},
	}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func run3013B01(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: B01")
	_, _, userID, instrumentID := customerOrderSeed3013(h)
	h.install3013("B01", "create", "orders", 1, nil)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders/batch", hnd.BatchCreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders/batch", h.batchBody3013(instrumentID, nil))
	h.verify3013("B01", got, http.StatusInternalServerError, 50000,
		"创建订单失败，请稍后重试", h.sentinel.Error())
}

func run3013B02(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: B02")
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	instrumentID := uuid.New().String()
	testfixtures.SeedTenantFK(t, h.db, tenantID)
	testutil.SeedVerifiedCustomer(t, h.db, tenantID, orgID, userID)
	// 差额押金档：deposit=500 / deposit_reduced=100（reduced 档必须 < full）
	full, reduced := 500.0, 100.0
	h.seedInstrument3013(tenantID, orgID, instrumentID, &full, &reduced)

	guarantorIDs := []string{uuid.New().String(), uuid.New().String()}
	for i, gid := range guarantorIDs {
		require.NoError(t, h.db.Create(&models.Guarantor{
			ID:     gid,
			UserID: userID,
			Name:   fmt.Sprintf("担保人%d", i+1),
			Phone:  fmt.Sprintf("1380000000%d", i+1),
		}).Error)
	}
	h.install3013("B02", "create", "order_guarantors", 1, nil)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders/batch", hnd.BatchCreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders/batch", h.batchBody3013(instrumentID, map[string]interface{}{
		"deposit_tier":        models.DepositTierReduced,
		"deposit_credit_path": models.DepositCreditPathPayscore,
		"guarantor_ids":       guarantorIDs,
	}))
	h.verify3013("B02", got, http.StatusInternalServerError, 50000,
		"关联担保人失败，请稍后重试", h.sentinel.Error())
}

func run3013B03(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: B03")
	_, _, userID, instrumentID := customerOrderSeed3013(h)
	h.install3013("B03", "create", "electronic_contracts", 1, nil)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders/batch", hnd.BatchCreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders/batch", h.batchBody3013(instrumentID, nil))
	h.verify3013("B03", got, http.StatusInternalServerError, 50000,
		"创建合同失败，请稍后重试", h.sentinel.Error())
}

func run3013B04(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: B04")
	_, _, userID, instrumentID := customerOrderSeed3013(h)
	h.install3013("B04", "update", "instruments", 1, nil)

	hnd := NewUserRentalHandler()
	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/user/orders/batch", hnd.BatchCreateOrder)
	})
	got := h.do3013(r, http.MethodPost, "/api/user/orders/batch", h.batchBody3013(instrumentID, nil))
	h.verify3013("B04", got, http.StatusInternalServerError, 50000,
		"锁定乐器库存失败，请稍后重试", h.sentinel.Error())
}

// ---------------------------------------------------------------- C01（40002 缺 order_id）

func run3013C01(t *testing.T) {
	h := newHarness3013(t)
	h.sentinel = errors.New("testkit3013 upstream failure: C01")
	_, _, userID, _ := prepaySeed3013(h)
	h.installWechatPayStub3013()

	r := router3013(testutil.MakeCustomer("", userID), func(e *gin.Engine) {
		e.POST("/api/pay/prepay", PrepayOrder)
	})
	// 无 order_id（请求校验分支）→ 文案不得含内部枚举；日志保留 orderType 供定位
	got := h.do3013(r, http.MethodPost, "/api/pay/prepay", map[string]interface{}{
		"order_type": "rent",
		"amount":     10,
	})
	h.verify3013("C01", got, http.StatusBadRequest, 40002,
		"缺少业务单据标识，无法发起支付", "orderType=rent")
}

// ---------------------------------------------------------------- 23 例入口

func TestErrorLog3013_Sites(t *testing.T) {
	cases := []struct {
		id  string
		run func(*testing.T)
	}{
		{"A01", run3013A01}, {"A02", run3013A02}, {"A03", run3013A03}, {"A04", run3013A04},
		{"A05", run3013A05}, {"A06", run3013A06}, {"A07", run3013A07}, {"A08", run3013A08},
		{"A09", run3013A09}, {"A10", run3013A10}, {"A11", run3013A11}, {"A12", run3013A12},
		{"A13", run3013A13}, {"A14", run3013A14}, {"A15", run3013A15}, {"A16", run3013A16},
		{"A17", run3013A17}, {"A18", run3013A18},
		{"B01", run3013B01}, {"B02", run3013B02}, {"B03", run3013B03}, {"B04", run3013B04},
		{"C01", run3013C01},
	}
	require.Len(t, cases, 23, "§0 站点清单必须恰好 23 例")
	for _, c := range cases {
		c := c
		t.Run(c.id, func(t *testing.T) {
			c.run(t)
		})
	}
}
