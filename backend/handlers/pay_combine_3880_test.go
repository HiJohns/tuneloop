package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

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

// #3880 R4: 微信支付 APIv3 合单支付（预付/回调/查询/调度/迁移）。
// 契约 token 由 scripts/verify-3880.sh r4 对账。

type combineStub3880 struct {
	mu                 sync.Mutex
	nativeCalls        []wechatpay.CombineNativeParams
	jsapiCalls         []wechatpay.CombineJSAPIParams
	queryCombineCalls  []string
	closeCombineCalls  []wechatpay.CombineCloseParams
	queryOrderCalls    []string
	closeOrderCalls    []string
	queryCombineResult *wechatpay.CombineQueryResult
	callbackResult     *wechatpay.CallbackResult
	callbackErr        error
}

func (s *combineStub3880) CreateJSAPIOrder(context.Context, wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	return &wechatpay.JSAPIResult{PrepayID: "single_prepay", Package: "prepay_id=single_prepay"}, nil
}

func (s *combineStub3880) CreateNativeOrder(context.Context, wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?pr=single"}, nil
}

func (s *combineStub3880) CreateH5Order(context.Context, wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return &wechatpay.H5Result{}, nil
}

func (s *combineStub3880) QueryOrder(_ context.Context, outTradeNo string) (*wechatpay.QueryResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.queryOrderCalls = append(s.queryOrderCalls, outTradeNo)
	return &wechatpay.QueryResult{TradeState: "SUCCESS", OutTradeNo: outTradeNo}, nil
}

func (s *combineStub3880) CloseOrder(_ context.Context, outTradeNo string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.closeOrderCalls = append(s.closeOrderCalls, outTradeNo)
	return nil
}

func (s *combineStub3880) Refund(context.Context, wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{RefundID: "refund", Status: "SUCCESS"}, nil
}

func (s *combineStub3880) QueryRefund(context.Context, string) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{RefundID: "refund", Status: "SUCCESS"}, nil
}

func (s *combineStub3880) VerifyPaymentCallback(context.Context, []byte, string, string, string, string) (*wechatpay.CallbackResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.callbackErr != nil {
		return nil, s.callbackErr
	}
	if s.callbackResult != nil {
		return s.callbackResult, nil
	}
	return &wechatpay.CallbackResult{}, nil
}

func (s *combineStub3880) CreateCombineNativeOrder(_ context.Context, params wechatpay.CombineNativeParams) (*wechatpay.NativeResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.nativeCalls = append(s.nativeCalls, params)
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?combine=stub3880"}, nil
}

func (s *combineStub3880) CreateCombineJSAPIOrder(_ context.Context, params wechatpay.CombineJSAPIParams) (*wechatpay.JSAPIResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.jsapiCalls = append(s.jsapiCalls, params)
	return &wechatpay.JSAPIResult{
		PrepayID:  "combine_prepay_3880",
		Package:   "prepay_id=combine_prepay_3880",
		TimeStamp: "1750003880",
		NonceStr:  "combine_nonce_3880",
		SignType:  "RSA",
		Sign:      "combine_sign_3880",
	}, nil
}

func (s *combineStub3880) QueryCombineOrder(_ context.Context, combineOutTradeNo string) (*wechatpay.CombineQueryResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.queryCombineCalls = append(s.queryCombineCalls, combineOutTradeNo)
	if s.queryCombineResult != nil {
		return s.queryCombineResult, nil
	}
	return &wechatpay.CombineQueryResult{CombineOutTradeNo: combineOutTradeNo, TradeState: "NOTPAY"}, nil
}

func (s *combineStub3880) CloseCombineOrder(_ context.Context, params wechatpay.CombineCloseParams) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.closeCombineCalls = append(s.closeCombineCalls, params)
	return nil
}

func useClient3880(t *testing.T, stub *combineStub3880) {
	t.Helper()
	wechatpay.ResetGlobalForTesting()
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		MchID:           "mch3880",
		NotifyURL:       "http://localhost:5553/api/wechatpay/notify",
		RefundNotifyURL: "http://localhost:5553/api/wechatpay/notify",
	})
	t.Cleanup(func() {
		wechatpay.ResetGlobalForTesting()
		testfixtures.SetupWechatPayMock(t)
	})
}

type combineFixture3880 struct {
	db         *gorm.DB
	router     *gin.Engine
	tenantID   string
	iamSub     string
	localID    string
	instrument string
}

func seedCombineFixture3880(t *testing.T, amounts []int64) (*combineFixture3880, []models.Order) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	t.Setenv("PAYSCORE_ENFORCE", "")
	db := testfixtures.SetupTestDB(t)
	tenantID := uuid.NewString()
	orgID := tenantID
	localID := uuid.NewString()
	iamSub := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
		Username: "u-" + localID[:8], Name: "Combine3880", Status: "active", Role: "USER",
	}).Error)
	instrumentID := uuid.NewString()
	testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, orgID)

	start := "2026-12-01"
	end := "2026-12-31"
	orders := make([]models.Order, 0, len(amounts))
	rents := []int64{3000, 27000, 339000, 27000}
	for i, amt := range amounts {
		rent := amt
		deposit := int64(0)
		if i < len(rents) && amt == 627000 && i == 1 {
			rent, deposit = 27000, 600000
		} else if i < len(rents) && amt == 939000 {
			rent, deposit = 339000, 600000
		} else if i < len(rents) && amt == 627000 {
			rent, deposit = 27000, 600000
		}
		pb := fmt.Sprintf(`{"total_amount":%d}`, rent)
		o := models.Order{
			ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, UserID: localID,
			InstrumentID: instrumentID, Level: "standard", LeaseTerm: 30,
			Status: models.OrderStatusReserved, DepositTier: models.DepositTierFull,
			Deposit: models.Cents(deposit), ShippingFee: 0,
			PricingBreakdown: &pb, StartDate: &start, EndDate: &end,
		}
		testfixtures.SeedOrderParents(t, db, &o)
		require.NoError(t, db.Create(&o).Error)
		orders = append(orders, o)
	}
	return &combineFixture3880{
		db: db, router: customerRouter3880(iamSub),
		tenantID: tenantID, iamSub: iamSub, localID: localID, instrument: instrumentID,
	}, orders
}

func customerRouter3880(iamSub string) *gin.Engine {
	customer := testutil.MakeCustomer("", iamSub)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := customer.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/pay/prepay", PrepayOrder)
	router.POST("/api/pay/query", QueryPayment)
	router.POST("/api/wechatpay/notify", WechatPayCallback)
	return router
}

type combineResp3880 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		Success bool `json:"success"`
		Data    struct {
			OutTradeNo string `json:"out_trade_no"`
			CodeURL    string `json:"code_url"`
			PrepayID   string `json:"prepay_id"`
			Combine    bool   `json:"combine"`
			AppID      string `json:"app_id"`
			TimeStamp  string `json:"time_stamp"`
			NonceStr   string `json:"nonce_str"`
			Package    string `json:"package"`
			SignType   string `json:"sign_type"`
			PaySign    string `json:"pay_sign"`
			SubOrders  []struct {
				OrderID    string `json:"order_id"`
				OutTradeNo string `json:"out_trade_no"`
				Amount     int64  `json:"amount"`
			} `json:"sub_orders"`
		} `json:"data"`
	} `json:"data"`
}

func postJSON3880(t *testing.T, router *gin.Engine, path string, body map[string]interface{}, headers map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewBuffer(payload))
	req.Header.Set("Content-Type", "application/json")
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func combinePrepay3880(t *testing.T, f *combineFixture3880, orderIDs []string, headers map[string]string, extra map[string]interface{}) (*httptest.ResponseRecorder, combineResp3880) {
	t.Helper()
	body := map[string]interface{}{"order_type": "rent", "order_ids": orderIDs}
	for k, v := range extra {
		body[k] = v
	}
	w := postJSON3880(t, f.router, "/api/pay/prepay", body, headers)
	var resp combineResp3880
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return w, resp
}

func bool3880(v bool) int {
	if v {
		return 1
	}
	return 0
}

func TestCombine3880PrepayNativeAndValidation(t *testing.T) {
	amounts := []int64{3000, 627000, 939000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	ids := make([]string, 0, len(orders))
	for _, o := range orders {
		ids = append(ids, o.ID)
	}
	stub := &combineStub3880{}
	useClient3880(t, stub)

	w, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "h5"}, map[string]interface{}{"amount": 1})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)
	require.True(t, resp.Data.Success)
	pd := resp.Data.Data
	require.True(t, pd.Combine)
	require.NotEmpty(t, pd.OutTradeNo)
	require.NotEmpty(t, pd.CodeURL)
	require.Len(t, pd.SubOrders, 4)
	var sum int64
	for _, so := range pd.SubOrders {
		sum += so.Amount
		require.NotEmpty(t, so.OutTradeNo)
	}
	require.EqualValues(t, 2196000, sum)

	require.Len(t, stub.nativeCalls, 1)
	require.Len(t, stub.jsapiCalls, 0)
	call := stub.nativeCalls[0]
	require.Equal(t, pd.OutTradeNo, call.CombineOutTradeNo)
	require.Len(t, call.SubOrders, 4)
	var callSum int64
	attachOK := true
	for i, so := range call.SubOrders {
		callSum += so.TotalAmount
		if so.Attach == "" || so.Attach != orders[i].ID {
			attachOK = false
		}
	}
	require.True(t, attachOK, "every combine sub order must carry non-empty attach (order id)")
	require.EqualValues(t, 2196000, callSum)

	var records []models.OrderPaymentRecord
	require.NoError(t, f.db.Where("combine_out_trade_no = ?", pd.OutTradeNo).Find(&records).Error)
	require.Len(t, records, 4)
	for _, rec := range records {
		require.Equal(t, "pending", rec.Status)
		require.Equal(t, "rent", rec.OrderType)
		require.NotNil(t, rec.Method)
		require.Equal(t, "combine_native", *rec.Method)
		require.NotNil(t, rec.CombineOutTradeNo)
		require.Equal(t, pd.OutTradeNo, *rec.CombineOutTradeNo)
	}

	fmt.Printf("COMBINE_TOTAL_CENTS=%d\n", sum)
	fmt.Printf("COMBINE_SUBORDERS=%d\n", len(pd.SubOrders))
	fmt.Printf("COMBINE_RECORDS=%d\n", len(records))
	fmt.Printf("COMBINE_PROVIDER_NATIVE=%d\n", bool3880(len(stub.nativeCalls) == 1 && len(stub.jsapiCalls) == 0 && attachOK))

	// 负例：1 单 / 11 单 / 非 rent / order_id+order_ids / coupon/gift/deposit_tier/guarantor / 非 reserved / 非本人 / 不存在。
	negCases := []struct {
		name    string
		orderID string
		ids     []string
		extra   map[string]interface{}
	}{
		{"one", "", []string{ids[0]}, nil},
		{"eleven", "", []string{"a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8", "a9", "a10", "a11"}, nil},
		{"coupon", "", ids, map[string]interface{}{"coupon_code": "OREZ"}},
		{"gift", "", ids, map[string]interface{}{"gift_used": 100}},
		{"tier", "", ids, map[string]interface{}{"deposit_tier": "full"}},
		{"guarantor", "", ids, map[string]interface{}{"guarantor_ids": []string{"g1", "g2"}}},
		{"missing", "", []string{ids[0], uuid.NewString()}, nil},
		{"order_id_conflict", ids[0], ids, nil},
	}
	allRejected := true
	for _, tc := range negCases {
		body := map[string]interface{}{"order_type": "rent", "order_ids": tc.ids}
		if tc.orderID != "" {
			body["order_id"] = tc.orderID
		}
		for k, v := range tc.extra {
			body[k] = v
		}
		nw := postJSON3880(t, f.router, "/api/pay/prepay", body, map[string]string{"x-client-platform": "h5"})
		if nw.Code != http.StatusBadRequest {
			t.Errorf("negative case %s: status=%d body=%s", tc.name, nw.Code, nw.Body.String())
			allRejected = false
		}
	}
	// 非 rent
	nw := postJSON3880(t, f.router, "/api/pay/prepay", map[string]interface{}{"order_type": "repair", "order_ids": ids}, nil)
	if nw.Code != http.StatusBadRequest {
		t.Errorf("negative case non-rent: status=%d", nw.Code)
		allRejected = false
	}
	// 非 reserved 订单
	notReserved := models.Order{
		ID: uuid.NewString(), TenantID: f.tenantID, OrgID: f.tenantID, UserID: f.localID,
		InstrumentID: f.instrument, Level: "standard", LeaseTerm: 30, Status: models.OrderStatusPaid,
		DepositTier: models.DepositTierFull, Deposit: 100,
	}
	testfixtures.SeedOrderParents(t, f.db, &notReserved)
	require.NoError(t, f.db.Create(&notReserved).Error)
	nw = postJSON3880(t, f.router, "/api/pay/prepay", map[string]interface{}{"order_type": "rent", "order_ids": []string{ids[0], notReserved.ID}}, nil)
	if nw.Code != http.StatusBadRequest {
		t.Errorf("negative case not-reserved: status=%d body=%s", nw.Code, nw.Body.String())
		allRejected = false
	}
	// 非本人订单
	otherUser := uuid.NewString()
	testfixtures.SeedUserFK(t, f.db, otherUser, f.tenantID, f.tenantID)
	otherOrder := models.Order{
		ID: uuid.NewString(), TenantID: f.tenantID, OrgID: f.tenantID, UserID: otherUser,
		InstrumentID: f.instrument, Level: "standard", LeaseTerm: 30, Status: models.OrderStatusReserved,
		DepositTier: models.DepositTierFull, Deposit: 100,
	}
	testfixtures.SeedOrderParents(t, f.db, &otherOrder)
	require.NoError(t, f.db.Create(&otherOrder).Error)
	nw = postJSON3880(t, f.router, "/api/pay/prepay", map[string]interface{}{"order_type": "rent", "order_ids": []string{ids[0], otherOrder.ID}}, nil)
	if nw.Code != http.StatusBadRequest {
		t.Errorf("negative case not-owned: status=%d body=%s", nw.Code, nw.Body.String())
		allRejected = false
	}
	fmt.Printf("COMBINE_VALIDATION_NEG=%d\n", bool3880(allRejected))
}

// 微信支付 APIv3 合单下单要求 sub_orders[].attach 必填；这里直接校验 real.go
// 构造并序列化后的请求 JSON（防止 stub 只检查 Go 结构体而遗漏协议字段）。
func TestCombine3880CombineRequestJSONAttachContract(t *testing.T) {
	cfg := &wechatpay.Config{AppID: "wxcb44a1be70e356ed", MchID: "mch3880"}
	subOrders := []wechatpay.CombineSubOrder{
		{Attach: "order-attach-1", OutTradeNo: "rent3880001", Description: "乐器租赁订单", TotalAmount: 3000},
		{Attach: "", OutTradeNo: "rent3880002", Description: "乐器租赁订单", TotalAmount: 627000},
		{Attach: "", OutTradeNo: "rent3880003", Description: "乐器租赁订单", TotalAmount: 939000},
		{Attach: "order-attach-4", OutTradeNo: "rent3880004", Description: "乐器租赁订单", TotalAmount: 627000},
	}
	type probe struct {
		SubOrders []struct {
			MchID       string  `json:"mchid"`
			Attach      *string `json:"attach"`
			OutTradeNo  string  `json:"out_trade_no"`
			Description string  `json:"description"`
		} `json:"sub_orders"`
	}
	assertBody := func(raw []byte) {
		t.Helper()
		var body probe
		require.NoError(t, json.Unmarshal(raw, &body))
		require.Len(t, body.SubOrders, 4)
		for i, so := range body.SubOrders {
			require.NotNil(t, so.Attach, "sub_orders[%d].attach must be present in JSON", i)
			require.NotEmpty(t, *so.Attach, "sub_orders[%d].attach must be non-empty", i)
			require.LessOrEqual(t, len(*so.Attach), 128)
			require.Equal(t, "mch3880", so.MchID)
			require.NotEmpty(t, so.OutTradeNo)
		}
	}
	nativeRaw, err := wechatpay.CombineNativeRequestJSON(cfg, wechatpay.CombineNativeParams{
		CombineOutTradeNo: "cb3880native",
		SubOrders:         subOrders,
		NotifyURL:         "http://localhost/notify",
	})
	require.NoError(t, err)
	assertBody(nativeRaw)

	jsapiRaw, err := wechatpay.CombineJSAPIRequestJSON(cfg, wechatpay.CombineJSAPIParams{
		CombineOutTradeNo: "cb3880jsapi",
		OpenID:            "openid3880",
		SubOrders:         subOrders,
		NotifyURL:         "http://localhost/notify",
	})
	require.NoError(t, err)
	assertBody(jsapiRaw)
}

// 合单支付记录必须逐单归属各自订单的 tenant_id（不能用首单租户覆盖全部子单）。
func TestCombine3880PerOrderTenantRecords(t *testing.T) {
	amounts := []int64{3000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	tenantB := uuid.NewString()
	orgB := tenantB
	instrumentB := uuid.NewString()
	testfixtures.SeedTenantFK(t, f.db, tenantB)
	testfixtures.SeedInstrumentFK(t, f.db, instrumentB, tenantB, orgB)
	pbB := `{"total_amount":5000}`
	start, end := "2026-12-01", "2026-12-31"
	orderB := models.Order{
		ID: uuid.NewString(), TenantID: tenantB, OrgID: orgB, UserID: f.localID,
		InstrumentID: instrumentB, Level: "standard", LeaseTerm: 30,
		Status: models.OrderStatusReserved, DepositTier: models.DepositTierFull,
		Deposit: 0, ShippingFee: 0, PricingBreakdown: &pbB,
		StartDate: &start, EndDate: &end,
	}
	testfixtures.SeedOrderParents(t, f.db, &orderB)
	require.NoError(t, f.db.Create(&orderB).Error)

	stub := &combineStub3880{}
	useClient3880(t, stub)
	ids := []string{orders[0].ID, orderB.ID}
	w, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "h5"}, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)
	pd := resp.Data.Data
	require.True(t, pd.Combine)

	var records []models.OrderPaymentRecord
	require.NoError(t, f.db.Where("combine_out_trade_no = ?", pd.OutTradeNo).Find(&records).Error)
	require.Len(t, records, 2)
	tenantByOrder := map[string]string{}
	for _, rec := range records {
		require.NotNil(t, rec.OrderID)
		tenantByOrder[*rec.OrderID] = rec.TenantID
	}
	require.Equal(t, f.tenantID, tenantByOrder[orders[0].ID])
	require.Equal(t, tenantB, tenantByOrder[orderB.ID])
}

func TestCombine3880WeappJSAPIAndNoOpenID(t *testing.T) {
	amounts := []int64{3000, 627000, 939000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	ids := make([]string, 0, len(orders))
	for _, o := range orders {
		ids = append(ids, o.ID)
	}
	stub := &combineStub3880{}
	useClient3880(t, stub)

	w, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "weapp"}, map[string]interface{}{"open_id": "openid3880"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)
	pd := resp.Data.Data
	require.True(t, pd.Combine)
	require.Equal(t, "combine_prepay_3880", pd.PrepayID)
	require.NotEmpty(t, pd.TimeStamp)
	require.NotEmpty(t, pd.NonceStr)
	require.NotEmpty(t, pd.Package)
	require.Equal(t, "RSA", pd.SignType)
	require.Equal(t, "combine_sign_3880", pd.PaySign)
	require.Len(t, stub.jsapiCalls, 1)
	require.Len(t, stub.nativeCalls, 0)
	require.Equal(t, "openid3880", stub.jsapiCalls[0].OpenID)
	require.Len(t, stub.jsapiCalls[0].SubOrders, 4)
	jsapiAttachOK := true
	for i, so := range stub.jsapiCalls[0].SubOrders {
		if so.Attach == "" || so.Attach != orders[i].ID {
			jsapiAttachOK = false
		}
	}
	require.True(t, jsapiAttachOK, "every JSAPI combine sub order must carry non-empty attach (order id)")

	var records []models.OrderPaymentRecord
	require.NoError(t, f.db.Where("combine_out_trade_no = ?", pd.OutTradeNo).Find(&records).Error)
	require.Len(t, records, 4)
	for _, rec := range records {
		require.NotNil(t, rec.Method)
		require.Equal(t, "combine_jsapi", *rec.Method)
	}
	fmt.Printf("COMBINE_PROVIDER_JSAPI=%d\n", bool3880(len(stub.jsapiCalls) == 1 && len(stub.nativeCalls) == 0 && jsapiAttachOK))

	// weapp 无 openid：IAM 解析失败后必须显式拒绝 40002（不静默降级 Native）。
	services.SetIAMInternalURLForTesting("http://127.0.0.1:1")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	nw := postJSON3880(t, f.router, "/api/pay/prepay",
		map[string]interface{}{"order_type": "rent", "order_ids": ids},
		map[string]string{"x-client-platform": "weapp"})
	require.Equal(t, http.StatusBadRequest, nw.Code, nw.Body.String())
	require.Len(t, stub.jsapiCalls, 1, "no-openid reject must not call combine JSAPI")
	fmt.Printf("COMBINE_WEAPP_NO_OPENID_REJECT=%d\n", bool3880(nw.Code == http.StatusBadRequest))
}

func TestCombine3880CallbackHappyAndIdempotent(t *testing.T) {
	amounts := []int64{3000, 627000, 939000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	ids := make([]string, 0, len(orders))
	for _, o := range orders {
		ids = append(ids, o.ID)
	}
	stub := &combineStub3880{}
	useClient3880(t, stub)
	_, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "h5"}, nil)
	require.Equal(t, 20000, resp.Code)
	pd := resp.Data.Data
	require.Len(t, pd.SubOrders, 4)

	subs := make([]wechatpay.CallbackSubOrder, 0, len(pd.SubOrders))
	for i, so := range pd.SubOrders {
		subs = append(subs, wechatpay.CallbackSubOrder{
			OutTradeNo: so.OutTradeNo, TransactionID: fmt.Sprintf("wx_tx_%d", i+1), Amount: so.Amount,
		})
	}
	stub.callbackResult = &wechatpay.CallbackResult{
		Success: true, EventType: "TRANSACTION.SUCCESS",
		CombineOutTradeNo: pd.OutTradeNo, OpenID: "openid3880", SubOrders: subs,
	}

	notify := func() string {
		nw := postJSON3880(t, f.router, "/api/wechatpay/notify", map[string]interface{}{}, nil)
		require.Equal(t, http.StatusOK, nw.Code)
		var out struct {
			Code string `json:"code"`
		}
		require.NoError(t, json.Unmarshal(nw.Body.Bytes(), &out))
		return out.Code
	}
	require.Equal(t, "SUCCESS", notify())

	var paidCount int64
	require.NoError(t, f.db.Model(&models.OrderPaymentRecord{}).
		Where("combine_out_trade_no = ? AND status = ?", pd.OutTradeNo, "paid").Count(&paidCount).Error)
	require.EqualValues(t, 4, paidCount)
	var ordersPaid int64
	require.NoError(t, f.db.Model(&models.Order{}).Where("id IN ? AND status = ?", ids, models.OrderStatusPaid).Count(&ordersPaid).Error)
	require.EqualValues(t, 4, ordersPaid)
	var logCount int64
	require.NoError(t, f.db.Model(&models.OrderLog{}).Where("order_id IN ? AND event = ?", ids, "已支付").Count(&logCount).Error)
	require.EqualValues(t, 4, logCount)
	fmt.Printf("COMBINE_CALLBACK_ORDERS_PAID=%d\n", ordersPaid)
	fmt.Printf("COMBINE_CALLBACK_LOGS=%d\n", logCount)

	// 重放同一回调：幂等成功，不重复写日志/副作用。
	require.Equal(t, "SUCCESS", notify())
	var logCountAfter int64
	require.NoError(t, f.db.Model(&models.OrderLog{}).Where("order_id IN ? AND event = ?", ids, "已支付").Count(&logCountAfter).Error)
	require.Equal(t, logCount, logCountAfter)
	fmt.Printf("COMBINE_CALLBACK_IDEMPOTENT=%d\n", bool3880(logCountAfter == logCount))
}

func TestCombine3880StaleAmountRejected(t *testing.T) {
	amounts := []int64{3000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	ids := make([]string, 0, len(orders))
	for _, o := range orders {
		ids = append(ids, o.ID)
	}
	stub := &combineStub3880{}
	useClient3880(t, stub)
	_, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "h5"}, nil)
	require.Equal(t, 20000, resp.Code)
	pd := resp.Data.Data
	require.Len(t, pd.SubOrders, 2)

	// 员工改价（应付变化）后旧金额回调必须被拒绝。
	newPB := `{"total_amount":99900}`
	require.NoError(t, f.db.Model(&models.Order{}).Where("id = ?", orders[0].ID).
		Updates(map[string]interface{}{"pricing_breakdown": newPB}).Error)

	subs := make([]wechatpay.CallbackSubOrder, 0, len(pd.SubOrders))
	for i, so := range pd.SubOrders {
		subs = append(subs, wechatpay.CallbackSubOrder{
			OutTradeNo: so.OutTradeNo, TransactionID: fmt.Sprintf("wx_stale_%d", i+1), Amount: so.Amount,
		})
	}
	stub.callbackResult = &wechatpay.CallbackResult{
		Success: true, EventType: "TRANSACTION.SUCCESS",
		CombineOutTradeNo: pd.OutTradeNo, OpenID: "openid3880", SubOrders: subs,
	}
	nw := postJSON3880(t, f.router, "/api/wechatpay/notify", map[string]interface{}{}, nil)
	require.Equal(t, http.StatusOK, nw.Code)
	var out struct {
		Code string `json:"code"`
	}
	require.NoError(t, json.Unmarshal(nw.Body.Bytes(), &out))
	require.Equal(t, "FAIL", out.Code)

	var paid int64
	require.NoError(t, f.db.Model(&models.OrderPaymentRecord{}).
		Where("combine_out_trade_no = ? AND status = ?", pd.OutTradeNo, "paid").Count(&paid).Error)
	require.EqualValues(t, 0, paid)
	fmt.Printf("COMBINE_STALE_REJECT=%d\n", bool3880(out.Code == "FAIL" && paid == 0))
}

func TestCombine3880QueryRoutesToCombineAPI(t *testing.T) {
	amounts := []int64{3000, 627000, 939000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	ids := make([]string, 0, len(orders))
	for _, o := range orders {
		ids = append(ids, o.ID)
	}
	stub := &combineStub3880{}
	useClient3880(t, stub)
	_, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "h5"}, nil)
	require.Equal(t, 20000, resp.Code)
	pd := resp.Data.Data

	subs := make([]wechatpay.CombineSubOrderResult, 0, len(pd.SubOrders))
	for i, so := range pd.SubOrders {
		subs = append(subs, wechatpay.CombineSubOrderResult{
			OutTradeNo: so.OutTradeNo, TransactionID: fmt.Sprintf("wx_q_%d", i+1), TradeState: "SUCCESS", Amount: so.Amount,
		})
	}
	stub.queryCombineResult = &wechatpay.CombineQueryResult{
		CombineOutTradeNo: pd.OutTradeNo, TradeState: "SUCCESS", SubOrders: subs,
	}
	w := postJSON3880(t, f.router, "/api/pay/query", map[string]interface{}{"out_trade_no": pd.OutTradeNo}, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var qresp struct {
		Code int `json:"code"`
		Data struct {
			Paid          bool   `json:"paid"`
			TradeState    string `json:"trade_state"`
			TransactionID string `json:"transaction_id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &qresp))
	require.Equal(t, 20000, qresp.Code)
	require.True(t, qresp.Data.Paid)
	require.Equal(t, "SUCCESS", qresp.Data.TradeState)
	require.Len(t, stub.queryCombineCalls, 1)
	require.Len(t, stub.queryOrderCalls, 0, "combine number must never call QueryOrder")
	fmt.Printf("COMBINE_QUERY_COMBINE_API=%d\n", bool3880(len(stub.queryCombineCalls) == 1 && len(stub.queryOrderCalls) == 0 && qresp.Data.Paid))
}

func TestCombine3880SchedulerQueryAndClose(t *testing.T) {
	amounts := []int64{3000, 627000, 939000, 627000}
	f, orders := seedCombineFixture3880(t, amounts)
	ids := make([]string, 0, len(orders))
	for _, o := range orders {
		ids = append(ids, o.ID)
	}
	stub := &combineStub3880{}
	useClient3880(t, stub)
	_, resp := combinePrepay3880(t, f, ids, map[string]string{"x-client-platform": "h5"}, nil)
	require.Equal(t, 20000, resp.Code)
	pd := resp.Data.Data

	var records []models.OrderPaymentRecord
	require.NoError(t, f.db.Where("combine_out_trade_no = ?", pd.OutTradeNo).Order("created_at asc").Find(&records).Error)
	require.Len(t, records, 4)

	// 调度器查询：仅调合单查询，子单 SUCCESS 则走同一成功记账核心。
	subs := make([]wechatpay.CombineSubOrderResult, 0, len(records))
	for i, rec := range records {
		state := "NOTPAY"
		if i == 0 {
			state = "SUCCESS"
		}
		subs = append(subs, wechatpay.CombineSubOrderResult{
			OutTradeNo: *rec.OutTradeNo, TransactionID: fmt.Sprintf("wx_sched_%d", i+1), TradeState: state, Amount: int64(rec.Amount),
		})
	}
	stub.queryCombineResult = &wechatpay.CombineQueryResult{CombineOutTradeNo: pd.OutTradeNo, SubOrders: subs}
	processPendingRecord(f.db, &records[0])
	var paidRec models.OrderPaymentRecord
	require.NoError(t, f.db.First(&paidRec, "id = ?", records[0].ID).Error)
	require.Equal(t, "paid", paidRec.Status)
	require.Len(t, stub.queryCombineCalls, 1)
	require.Len(t, stub.queryOrderCalls, 0)
	fmt.Printf("COMBINE_SCHEDULER_QUERY=%d\n", bool3880(paidRec.Status == "paid" && len(stub.queryCombineCalls) == 1 && len(stub.queryOrderCalls) == 0))

	// 调度器超时关单：全部 NOTPAY 且记录超 30 分钟 → 合单关单 + 同组 pending 置 closed + reserved 订单 cancelled。
	old := time.Now().Add(-31 * time.Minute)
	require.NoError(t, f.db.Model(&models.OrderPaymentRecord{}).
		Where("combine_out_trade_no = ? AND status = ?", pd.OutTradeNo, "pending").
		Update("created_at", old).Error)
	notPaidSubs := make([]wechatpay.CombineSubOrderResult, 0, len(records))
	for i, rec := range records {
		notPaidSubs = append(notPaidSubs, wechatpay.CombineSubOrderResult{
			OutTradeNo: *rec.OutTradeNo, TransactionID: "", TradeState: "NOTPAY", Amount: int64(rec.Amount),
		})
		_ = i
	}
	stub.queryCombineResult = &wechatpay.CombineQueryResult{CombineOutTradeNo: pd.OutTradeNo, SubOrders: notPaidSubs}
	var pendingRec models.OrderPaymentRecord
	require.NoError(t, f.db.Where("combine_out_trade_no = ? AND status = ?", pd.OutTradeNo, "pending").
		Order("created_at asc").First(&pendingRec).Error)
	processPendingRecord(f.db, &pendingRec)

	require.Len(t, stub.closeCombineCalls, 1)
	require.Equal(t, pd.OutTradeNo, stub.closeCombineCalls[0].CombineOutTradeNo)
	require.Len(t, stub.closeCombineCalls[0].SubOrders, 4)
	var closedCount int64
	require.NoError(t, f.db.Model(&models.OrderPaymentRecord{}).
		Where("combine_out_trade_no = ? AND status = ?", pd.OutTradeNo, "closed").Count(&closedCount).Error)
	var cancelledCount int64
	require.NoError(t, f.db.Model(&models.Order{}).
		Where("id IN ? AND status = ?", ids, models.OrderStatusCancelled).Count(&cancelledCount).Error)
	require.EqualValues(t, 3, closedCount, "the paid record stays paid; remaining 3 pending become closed")
	require.EqualValues(t, 3, cancelledCount, "reserved orders of closed records become cancelled")
	fmt.Printf("COMBINE_SCHEDULER_CLOSE=%d\n", bool3880(len(stub.closeCombineCalls) == 1 && closedCount == 3 && cancelledCount == 3))
}
