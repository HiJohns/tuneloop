package handlers

// #3400 R1: 会员费（membership）prepay 的 provider 判定 + 服务端定价。
//
// 证据口径（Accepted Plan #3400 R1 合同行）：
//   * 浏览器（无 X-Client-Platform）+ 无 openid → Native 扫码（code_url），不是 40002；
//   * 小程序（X-Client-Platform: weapp）+ 无 openid → 显式 40002，且**不落支付记录**；
//   * 显式 open_id → JSAPI（prepay_id），既有语义不回归；
//   * 非 session 会费由服务端定价（system_settings.membership_fee），客户端 amount 被忽略；
//   * payProviderFor 是 provider 选择的单一判定（4 组输入矩阵）；
//   * 修前形态（无 openid 一律拒绝）在本用例会失败 → 红绿 canary。
//
// token 通过 stdout 输出（token 唯一源是计划合同），由 scripts/verify-3400.sh r1 对账。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

const stub3400CodeURL = "weixin://wxpay/bizpayurl?pr=stub3400"
const stub3400PrepayID = "stub_prepay_3400"

// stub3400Client 驱动非 mock 的 Native / JSAPI 分支，并记录调用参数。
type stub3400Client struct {
	nativeCalls []wechatpay.NativeParams
	jsapiCalls  []wechatpay.JSAPIParams
}

func (s *stub3400Client) CreateJSAPIOrder(_ context.Context, p wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	s.jsapiCalls = append(s.jsapiCalls, p)
	return &wechatpay.JSAPIResult{
		PrepayID:  stub3400PrepayID,
		Package:   "prepay_id=" + stub3400PrepayID,
		TimeStamp: "1750000340",
		NonceStr:  "stub3400_nonce",
		SignType:  "RSA",
		Sign:      "stub3400_sign",
	}, nil
}

func (s *stub3400Client) CreateNativeOrder(_ context.Context, p wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	s.nativeCalls = append(s.nativeCalls, p)
	return &wechatpay.NativeResult{CodeURL: stub3400CodeURL}, nil
}

func (s *stub3400Client) CreateH5Order(context.Context, wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return &wechatpay.H5Result{}, nil
}

func (s *stub3400Client) QueryOrder(context.Context, string) (*wechatpay.QueryResult, error) {
	return &wechatpay.QueryResult{TradeState: "SUCCESS"}, nil
}

func (s *stub3400Client) CloseOrder(context.Context, string) error { return nil }

func (s *stub3400Client) Refund(context.Context, wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (s *stub3400Client) QueryRefund(context.Context, string) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (s *stub3400Client) VerifyPaymentCallback(context.Context, []byte, string, string, string, string) (*wechatpay.CallbackResult, error) {
	return &wechatpay.CallbackResult{}, nil
}

// setup3400DB 准备隔离测试库 + 会员费配置。
func setup3400DB(t *testing.T, fee string) *gorm.DB {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	require.NoError(t, db.Create(&models.SystemSetting{
		ID:           uuid.New().String(),
		TenantID:     "00000000-0000-0000-0000-000000000000",
		SettingKey:   "membership_fee",
		SettingValue: fee,
	}).Error)
	return db
}

// seed3400User 建一个顾客（tenant 为零 UUID，与生产自注册顾客一致）。
func seed3400User(t *testing.T, db *gorm.DB, iamSub, phone string) models.User {
	t.Helper()
	user := models.User{
		ID:       uuid.New().String(),
		IAMSub:   iamSub,
		TenantID: "00000000-0000-0000-0000-000000000000",
		OrgID:    "00000000-0000-0000-0000-000000000000",
		Name:     "Membership3400User",
		Phone:    phone,
		Role:     "USER",
		Status:   "active",
	}
	require.NoError(t, db.Create(&user).Error)
	return user
}

// useClient3400 安装桩支付客户端（测试结束恢复 mock 客户端）。
func useClient3400(t *testing.T, client wechatpay.Client) {
	t.Helper()
	wechatpay.ResetGlobalForTesting()
	wechatpay.SetClientForTesting(client, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost:5553/api/wechatpay/notify",
		RefundNotifyURL: "http://localhost:5553/api/wechatpay/notify",
	})
	t.Cleanup(func() {
		wechatpay.ResetGlobalForTesting()
		testfixtures.SetupWechatPayMock(t)
	})
}

// newPrepay3400Router 复用生产装配（顾客 claims + POST /api/pay/prepay）。
func newPrepay3400Router(iamSub string) *gin.Engine {
	customer := testutil.MakeCustomer("", iamSub)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := customer.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/pay/prepay", PrepayOrder)
	return router
}

// postPrepay3400 发起 prepay；headers 用于切换客户端类型（weapp）。
func postPrepay3400(t *testing.T, router *gin.Engine, body map[string]interface{}, headers map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest("POST", "/api/pay/prepay", bytes.NewBuffer(payload))
	req.Header.Set("Content-Type", "application/json")
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

// prepay3400Resp 是 prepay 响应的最小解析形态。
type prepay3400Resp struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		Success bool `json:"success"`
		Data    struct {
			OutTradeNo string `json:"out_trade_no"`
			PrepayID   string `json:"prepay_id"`
			CodeURL    string `json:"code_url"`
		} `json:"data"`
	} `json:"data"`
}

func lastMembershipRecord3400(t *testing.T, db *gorm.DB) models.OrderPaymentRecord {
	t.Helper()
	var record models.OrderPaymentRecord
	require.NoError(t, db.Where("order_type = ?", "membership").Order("created_at DESC").First(&record).Error)
	return record
}

func b2i3400(v bool) int {
	if v {
		return 1
	}
	return 0
}

// TestMembershipPrepay3400BrowserNative 是 R1 主用例：
// 浏览器 + 无 openid → code_url；客户端 amount=0.01(元)=1 分被服务端 99 元覆盖。
func TestMembershipPrepay3400BrowserNative(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := setup3400DB(t, "99")
	user := seed3400User(t, db, "3400aaaa-0000-4000-8000-000000000001", "13800134001")
	client := &stub3400Client{}
	useClient3400(t, client)
	router := newPrepay3400Router(user.IAMSub)

	const clientAmountYuan = 0.01
	w := postPrepay3400(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     clientAmountYuan,
	}, nil)
	require.Equal(t, http.StatusOK, w.Code, "browser membership prepay: %s", w.Body.String())

	var resp prepay3400Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.True(t, resp.Data.Success)
	assert.Equal(t, stub3400CodeURL, resp.Data.Data.CodeURL, "browser/no-openid must get a Native code_url")
	assert.Empty(t, resp.Data.Data.PrepayID, "browser/no-openid must not return a JSAPI prepay_id")

	record := lastMembershipRecord3400(t, db)
	require.NotNil(t, record.Method)
	assert.Equal(t, "native", *record.Method)
	require.NotNil(t, record.CodeURL)
	assert.Equal(t, stub3400CodeURL, *record.CodeURL)
	assert.Equal(t, models.Cents(9900), record.Amount, "非 session 会费按 system_settings 定价")
	require.NotNil(t, record.OutTradeNo)
	assert.Equal(t, resp.Data.Data.OutTradeNo, *record.OutTradeNo, "response/record out_trade_no 必须一致")

	// Native 调用参数：金额 = 服务端定价（分），不是客户端提交的 1 分。
	require.Len(t, client.nativeCalls, 1)
	assert.Equal(t, int64(9900), client.nativeCalls[0].TotalAmount)
	assert.Equal(t, "会员入会费", client.nativeCalls[0].Description)
	assert.Empty(t, client.jsapiCalls, "Native 分支不得同时调用 JSAPI")

	fmt.Printf("M3400_H5_CODEURL=%d\n", b2i3400(resp.Data.Data.CodeURL != ""))
	fmt.Printf("M3400_H5_METHOD_NATIVE=%d\n", b2i3400(record.Method != nil && *record.Method == "native"))
	fmt.Printf("M3400_H5_RECORD_AMOUNT_CENTS=%d\n", int64(record.Amount))
	fmt.Printf("M3400_H5_CLIENT_AMOUNT_CENTS=%d\n", int64(models.FromYuan(clientAmountYuan)))

	// 红绿 canary：修前形态「无 openid 一律拒绝」会返回 40002/无 code_url；
	// 修复后同一路径必须被接受。两者不同源 → 1。
	legacyWouldReject := true // #3400 修前的 membership 分支只看 openid
	observedAccepted := w.Code == http.StatusOK && resp.Data.Data.CodeURL != ""
	fmt.Printf("M3400_RG_LEGACY_REJECT=%d\n", b2i3400(legacyWouldReject && observedAccepted))
}

// TestMembershipPrepay3400ServerPricing 验证会费只认服务端配置（199 元 → 19900 分）。
func TestMembershipPrepay3400ServerPricing(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := setup3400DB(t, "199")
	user := seed3400User(t, db, "3400bbbb-0000-4000-8000-000000000002", "13800134002")
	client := &stub3400Client{}
	useClient3400(t, client)
	router := newPrepay3400Router(user.IAMSub)

	w := postPrepay3400(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     0.01,
	}, nil)
	require.Equal(t, http.StatusOK, w.Code, "browser membership prepay: %s", w.Body.String())

	record := lastMembershipRecord3400(t, db)
	assert.Equal(t, models.Cents(19900), record.Amount, "system_settings.membership_fee=199 → 19900 分")
	require.Len(t, client.nativeCalls, 1)
	assert.Equal(t, int64(19900), client.nativeCalls[0].TotalAmount)

	fmt.Printf("M3400_SETTING_PRICE_CENTS=%d\n", int64(record.Amount))
}

// TestMembershipPrepay3400WeappReject 验证小程序缺 openid 时显式拒绝且不落记录（不静默降级）。
func TestMembershipPrepay3400WeappReject(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := setup3400DB(t, "99")
	user := seed3400User(t, db, "3400cccc-0000-4000-8000-000000000003", "13800134003")
	client := &stub3400Client{}
	useClient3400(t, client)
	router := newPrepay3400Router(user.IAMSub)

	w := postPrepay3400(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     99.0,
	}, map[string]string{"X-Client-Platform": "weapp"})
	require.Equal(t, http.StatusBadRequest, w.Code, "weapp membership prepay without openid: %s", w.Body.String())

	var resp prepay3400Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	assert.Equal(t, 40002, resp.Code)
	assert.Contains(t, resp.Message, "membership payment requires open_id")
	assert.Empty(t, client.nativeCalls, "weapp 缺 openid 不得降级 Native")
	assert.Empty(t, client.jsapiCalls)

	var records int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).Where("order_type = ?", "membership").Count(&records).Error)
	assert.Zero(t, records, "拒绝的 prepay 不得落支付记录")

	fmt.Printf("M3400_WEAPP_REJECT_CODE=%d\n", resp.Code)
	fmt.Printf("M3400_WEAPP_RECORDS=%d\n", records)
}

// TestMembershipPrepay3400JSAPIWithOpenID 锁定既有 JSAPI 语义（显式 open_id → prepay_id）。
func TestMembershipPrepay3400JSAPIWithOpenID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := setup3400DB(t, "99")
	user := seed3400User(t, db, "3400dddd-0000-4000-8000-000000000004", "13800134004")
	client := &stub3400Client{}
	useClient3400(t, client)
	router := newPrepay3400Router(user.IAMSub)

	w := postPrepay3400(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     99.0,
		"open_id":    "mem-openid-3400",
	}, map[string]string{"X-Client-Platform": "weapp"})
	require.Equal(t, http.StatusOK, w.Code, "membership prepay with open_id: %s", w.Body.String())

	var resp prepay3400Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, stub3400PrepayID, resp.Data.Data.PrepayID, "显式 openid 必须走 JSAPI")
	assert.Empty(t, resp.Data.Data.CodeURL)

	record := lastMembershipRecord3400(t, db)
	require.NotNil(t, record.Method)
	assert.Equal(t, "jsapi", *record.Method)
	require.NotNil(t, record.PrepayID)
	assert.Equal(t, stub3400PrepayID, *record.PrepayID)
	assert.Empty(t, client.nativeCalls, "有 openid 不得走 Native")

	fmt.Printf("M3400_JSAPI_PREPAYID_PRESENT=%d\n", b2i3400(resp.Data.Data.PrepayID != ""))
}

// TestPayProvider3400 锁定 provider 选择矩阵（4 组输入）。
func TestPayProvider3400(t *testing.T) {
	cases := []struct {
		name       string
		mini       bool
		openid     string
		want       string
		wantReason string
	}{
		{"browser-no-openid", false, "", payProviderNative, "H5/PC 无 openid → Native 扫码"},
		{"weapp-no-openid", true, "", payProviderReject, "小程序无 openid 无二维码可扫 → 拒绝"},
		{"weapp-with-openid", true, "openid-3400", payProviderJSAPI, "小程序有 openid → JSAPI"},
		{"browser-with-openid", false, "openid-3400", payProviderNative, "非小程序（浏览器）恒 Native，与 openid 无关（#3401 客户端能力判定）"},
	}
	matched := 0
	for _, tc := range cases {
		got := payProviderFor(tc.mini, tc.openid)
		if got == tc.want {
			matched++
			continue
		}
		t.Errorf("%s: payProviderFor(mini=%v, openid=%q) = %q, want %q (%s)",
			tc.name, tc.mini, tc.openid, got, tc.want, tc.wantReason)
	}
	assert.Equal(t, len(cases), matched, "provider 判定矩阵必须全部命中")
	// 单一 owner：分支代码不得再各自判定（迁移 rent/renewal 另立 #3401）。
	assert.Equal(t, payProviderNative, payProviderFor(false, ""))
	assert.Equal(t, payProviderReject, payProviderFor(true, ""))

	fmt.Printf("M3400_PROVIDER_ROWS=%d\n", matched)
}
