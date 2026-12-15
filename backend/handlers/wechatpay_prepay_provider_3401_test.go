package handlers

// #3401 R1/R2/R3: prepay provider selection is driven by client capability
// (mini-program vs browser), not by whether an openid exists.
//
// Evidence contract tokens are emitted via stdout and reconciled by
// scripts/verify-3401.sh (token source: docs/evidence/3401/plan.md).

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

const stub3401CodeURL = "weixin://wxpay/bizpayurl?pr=stub3401"
const stub3401PrepayID = "stub_prepay_3401"

// providerRecorder3401 is a contract client that records Native/JSAPI calls.
type providerRecorder3401 struct {
	jsapiCalls  []wechatpay.JSAPIParams
	nativeCalls []wechatpay.NativeParams
}

func (p *providerRecorder3401) CreateJSAPIOrder(_ context.Context, params wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	p.jsapiCalls = append(p.jsapiCalls, params)
	return &wechatpay.JSAPIResult{
		PrepayID:  stub3401PrepayID,
		Package:   "prepay_id=" + stub3401PrepayID,
		TimeStamp: "1750003401",
		NonceStr:  "stub3401_nonce",
		SignType:  "RSA",
		Sign:      "stub3401_sign",
	}, nil
}

func (p *providerRecorder3401) CreateNativeOrder(_ context.Context, params wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	p.nativeCalls = append(p.nativeCalls, params)
	return &wechatpay.NativeResult{CodeURL: stub3401CodeURL}, nil
}

func (p *providerRecorder3401) CreateH5Order(context.Context, wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return &wechatpay.H5Result{}, nil
}

func (p *providerRecorder3401) QueryOrder(context.Context, string) (*wechatpay.QueryResult, error) {
	return &wechatpay.QueryResult{TradeState: "SUCCESS"}, nil
}

func (p *providerRecorder3401) CloseOrder(context.Context, string) error { return nil }

func (p *providerRecorder3401) Refund(context.Context, wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (p *providerRecorder3401) QueryRefund(context.Context, string) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (p *providerRecorder3401) VerifyPaymentCallback(context.Context, []byte, string, string, string, string) (*wechatpay.CallbackResult, error) {
	return &wechatpay.CallbackResult{}, nil
}

func useClient3401(t *testing.T, client wechatpay.Client) {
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

func seedUser3401(t *testing.T, db *gorm.DB, iamSub, phone string) models.User {
	t.Helper()
	user := models.User{
		ID:       uuid.New().String(),
		IAMSub:   iamSub,
		TenantID: "00000000-0000-0000-0000-000000000000",
		OrgID:    "00000000-0000-0000-0000-000000000000",
		Name:     "Provider3401User",
		Phone:    phone,
		Role:     "USER",
		Status:   "active",
	}
	require.NoError(t, db.Create(&user).Error)
	return user
}

func newPrepayRouter3401(iamSub string) *gin.Engine {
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

func postPrepay3401(t *testing.T, router *gin.Engine, body map[string]interface{}, headers map[string]string) *httptest.ResponseRecorder {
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

type prepay3401Resp struct {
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

func b2i3401(v bool) int {
	if v {
		return 1
	}
	return 0
}

// TestPayProvider3401 locks the 4-input provider matrix and the old/new canary.
func TestPayProvider3401(t *testing.T) {
	cases := []struct {
		name   string
		mini   bool
		openid string
		want   string
	}{
		{"browser-openid", false, "openid-3401", payProviderNative},
		{"browser-no-openid", false, "", payProviderNative},
		{"weapp-openid", true, "openid-3401", payProviderJSAPI},
		{"weapp-no-openid", true, "", payProviderReject},
	}
	matched := 0
	for _, tc := range cases {
		if got := payProviderFor(tc.mini, tc.openid); got == tc.want {
			matched++
		} else {
			t.Errorf("%s: payProviderFor(mini=%v, openid=%q) = %q, want %q",
				tc.name, tc.mini, tc.openid, got, tc.want)
		}
	}
	assert.Equal(t, len(cases), matched, "provider matrix must match all rows")

	// legacyProvider3401 is the pre-#3401 rule: openid presence alone chose JSAPI.
	legacyProvider3401 := func(isMiniProgram bool, openid string) string {
		if openid != "" {
			return payProviderJSAPI
		}
		if isMiniProgram {
			return payProviderReject
		}
		return payProviderNative
	}
	legacy := legacyProvider3401(false, "openid-3401")
	now := payProviderFor(false, "openid-3401")

	fmt.Printf("E3401_PROVIDER_ROWS=%d\n", matched)
	fmt.Printf("E3401_PROVIDER_BROWSER_OPENID_JSAPI=%d\n", b2i3401(payProviderFor(false, "openid-3401") == payProviderJSAPI))
	fmt.Printf("E3401_PROVIDER_BROWSER_OPENID_NATIVE=%d\n", b2i3401(payProviderFor(false, "openid-3401") == payProviderNative))
	fmt.Printf("E3401_PROVIDER_BROWSER_NOOPENID_NATIVE=%d\n", b2i3401(payProviderFor(false, "") == payProviderNative))
	fmt.Printf("E3401_PROVIDER_WEAPP_OPENID_JSAPI=%d\n", b2i3401(payProviderFor(true, "openid-3401") == payProviderJSAPI))
	fmt.Printf("E3401_PROVIDER_WEAPP_NOOPENID_REJECT=%d\n", b2i3401(payProviderFor(true, "") == payProviderReject))
	fmt.Printf("E3401_RG_LEGACY_BROWSER_OPENID_JSAPI=%d\n", b2i3401(legacy == payProviderJSAPI))
	fmt.Printf("E3401_RG_NEW_BROWSER_OPENID_NATIVE=%d\n", b2i3401(now == payProviderNative))
	fmt.Printf("E3401_RG_DIFF=%d\n", b2i3401(legacy != now))
}

// TestPrepay3401Rent covers the rent family: browser always Native (no IAM),
// weapp JSAPI, weapp without openid rejected with no payment record.
func TestPrepay3401Rent(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	user := seedUser3401(t, db, "3401aaaa-0000-4000-8000-000000000101", "13800134101")

	client := &providerRecorder3401{}
	useClient3401(t, client)
	router := newPrepayRouter3401(user.IAMSub)

	// Mock beaconiam for the browser/no-openid case; count IAM requests.
	var iamCalls atomic.Int32
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/internal/users/", func(w http.ResponseWriter, r *http.Request) {
		iamCalls.Add(1)
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]string{"openid": "browser_bound_3401"})
	})
	iamSrv := httptest.NewServer(mux)
	defer iamSrv.Close()
	services.SetIAMInternalURLForTesting(iamSrv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// ① browser + body open_id → Native, zero JSAPI calls.
	orderID1 := uuid.New().String()
	jsapiBefore := len(client.jsapiCalls)
	w := postPrepay3401(t, router, map[string]interface{}{
		"order_type": "rent",
		"order_id":   orderID1,
		"amount":     0.02,
		"open_id":    "o3401",
	}, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp1 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp1))
	require.Equal(t, 20000, resp1.Code)
	record1 := lastRecord3401(t, db, orderID1, "rent")
	rentBrowserCodeURL := resp1.Data.Data.CodeURL != ""
	rentBrowserPrepayEmpty := resp1.Data.Data.PrepayID == ""
	rentBrowserJSAPICalls := len(client.jsapiCalls) - jsapiBefore
	rentBrowserMethodNative := record1.Method != nil && *record1.Method == "native"

	// ② browser + no open_id + IAM resolvable → Native and IAM called 0 times.
	iamCalls.Store(0)
	orderID2 := uuid.New().String()
	jsapiBefore = len(client.jsapiCalls)
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "rent",
		"order_id":   orderID2,
		"amount":     0.02,
	}, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp2 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp2))
	require.Equal(t, 20000, resp2.Code)
	require.NotEmpty(t, resp2.Data.Data.CodeURL)
	require.Empty(t, resp2.Data.Data.PrepayID)
	require.Equal(t, jsapiBefore, len(client.jsapiCalls), "browser prepay must not call JSAPI")
	require.EqualValues(t, 0, iamCalls.Load(), "browser prepay must not call IAM ResolveUserOpenid")
	rentBrowserIAMCalls := int(iamCalls.Load())

	// ③ weapp + open_id → JSAPI, zero Native calls.
	orderID3 := uuid.New().String()
	nativeBefore := len(client.nativeCalls)
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "rent",
		"order_id":   orderID3,
		"amount":     0.02,
		"open_id":    "o3401-weapp",
	}, map[string]string{"X-Client-Platform": "weapp"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp3 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp3))
	require.Equal(t, 20000, resp3.Code)
	record3 := lastRecord3401(t, db, orderID3, "rent")
	rentWeappPrepayID := resp3.Data.Data.PrepayID != ""
	rentWeappNativeCalls := len(client.nativeCalls) - nativeBefore
	rentWeappMethodJSAPI := record3.Method != nil && *record3.Method == "jsapi"

	// ④ weapp + no openid (IAM unresolvable) → 40002 and no record for this order.
	services.SetIAMInternalURLForTesting("")
	orderID4 := uuid.New().String()
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "rent",
		"order_id":   orderID4,
		"amount":     0.02,
	}, map[string]string{"X-Client-Platform": "weapp"})
	var resp4 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp4))
	require.Equal(t, 40002, resp4.Code, w.Body.String())
	var rentWeappNoOpenIDRecords int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ?", orderID4, "rent").Count(&rentWeappNoOpenIDRecords).Error)

	fmt.Printf("E3401_RENT_BROWSER_CODEURL=%d\n", b2i3401(rentBrowserCodeURL))
	fmt.Printf("E3401_RENT_BROWSER_PREPAYID_EMPTY=%d\n", b2i3401(rentBrowserPrepayEmpty))
	fmt.Printf("E3401_RENT_BROWSER_JSAPI_CALLS=%d\n", rentBrowserJSAPICalls)
	fmt.Printf("E3401_RENT_BROWSER_METHOD_NATIVE=%d\n", b2i3401(rentBrowserMethodNative))
	fmt.Printf("E3401_RENT_BROWSER_IAM_CALLS=%d\n", rentBrowserIAMCalls)
	fmt.Printf("E3401_RENT_WEAPP_PREPAYID=%d\n", b2i3401(rentWeappPrepayID))
	fmt.Printf("E3401_RENT_WEAPP_NATIVE_CALLS=%d\n", rentWeappNativeCalls)
	fmt.Printf("E3401_RENT_WEAPP_METHOD_JSAPI=%d\n", b2i3401(rentWeappMethodJSAPI))
	fmt.Printf("E3401_RENT_WEAPP_NOOPENID_CODE=%d\n", resp4.Code)
	fmt.Printf("E3401_RENT_WEAPP_NOOPENID_RECORDS=%d\n", rentWeappNoOpenIDRecords)
}

func lastRecord3401(t *testing.T, db *gorm.DB, orderID, orderType string) models.OrderPaymentRecord {
	t.Helper()
	var record models.OrderPaymentRecord
	require.NoError(t, db.Where("order_id = ? AND order_type = ?", orderID, orderType).
		Order("created_at DESC").First(&record).Error)
	return record
}

// seedRenewal3401 creates an in-lease order plus the ConfirmRenewal pending
// record carrying days=1 (amount 3600 cents).
func seedRenewal3401(t *testing.T, db *gorm.DB, iamSub string) (string, string) {
	t.Helper()
	tenantID := uuid.New().String()
	localUserID := uuid.New().String()
	_, orderID := setupRenewalOrder(t, tenantID, localUserID, tenantID, 5)
	days := 1
	prevOutTradeNo := "prev-renewal-" + uuid.New().String()[:8]
	prev := models.OrderPaymentRecord{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrgID:      &tenantID,
		UserID:     iamSub,
		OrderID:    &orderID,
		OrderType:  "renewal",
		Type:       "payment",
		Status:     "pending",
		Amount:     models.Cents(3600),
		Days:       &days,
		OutTradeNo: &prevOutTradeNo,
		CreatedAt:  time.Now().Add(-time.Minute),
		UpdatedAt:  time.Now().Add(-time.Minute),
	}
	require.NoError(t, db.Create(&prev).Error)
	return orderID, prevOutTradeNo
}

// TestPrepay3401Renewal covers renewal: browser Native with days backfill,
// weapp JSAPI, weapp without openid rejected without a new record.
func TestPrepay3401Renewal(t *testing.T) {
	gin.SetMode(gin.TestMode)
	services.SetIAMInternalURLForTesting("")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	db := testfixtures.SetupTestDB(t)
	iamSub := "3401bbbb-0000-4000-8000-000000000102"
	user := seedUser3401(t, db, iamSub, "13800134102")

	client := &providerRecorder3401{}
	useClient3401(t, client)
	router := newPrepayRouter3401(user.IAMSub)

	// ① browser (no open_id) with prior days record → Native + days/amount fixed.
	orderID1, prevNo1 := seedRenewal3401(t, db, iamSub)
	jsapiBefore := len(client.jsapiCalls)
	w := postPrepay3401(t, router, map[string]interface{}{
		"order_type": "renewal",
		"order_id":   orderID1,
		"amount":     36.0,
	}, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp1 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp1))
	require.Equal(t, 20000, resp1.Code)
	var newRecord models.OrderPaymentRecord
	require.NoError(t, db.Where("order_id = ? AND order_type = ? AND type = ? AND status = ? AND out_trade_no <> ?",
		orderID1, "renewal", "payment", "pending", prevNo1).
		Order("created_at DESC").First(&newRecord).Error)
	renewalBrowserCodeURL := resp1.Data.Data.CodeURL != ""
	renewalBrowserMethodNative := newRecord.Method != nil && *newRecord.Method == "native"
	renewalBrowserJSAPICalls := len(client.jsapiCalls) - jsapiBefore
	renewalDays := 0
	if newRecord.Days != nil {
		renewalDays = *newRecord.Days
	}
	renewalAmountCents := int64(newRecord.Amount)

	// ② weapp + open_id → JSAPI.
	orderID2, _ := seedRenewal3401(t, db, iamSub)
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "renewal",
		"order_id":   orderID2,
		"amount":     36.0,
		"open_id":    "wx-openid-3401",
	}, map[string]string{"X-Client-Platform": "weapp"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp2 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp2))
	require.Equal(t, 20000, resp2.Code)
	record2 := lastRecord3401(t, db, orderID2, "renewal")
	renewalWeappPrepayID := resp2.Data.Data.PrepayID != ""
	renewalWeappMethodJSAPI := record2.Method != nil && *record2.Method == "jsapi"

	// ③ weapp + no openid (IAM unresolvable) → 40002 and no new record.
	services.SetIAMInternalURLForTesting("")
	orderID3, _ := seedRenewal3401(t, db, iamSub)
	var beforeCount int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ?", orderID3, "renewal").Count(&beforeCount).Error)
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "renewal",
		"order_id":   orderID3,
		"amount":     36.0,
	}, map[string]string{"X-Client-Platform": "weapp"})
	var resp3 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp3))
	require.Equal(t, 40002, resp3.Code, w.Body.String())
	var afterCount int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ?", orderID3, "renewal").Count(&afterCount).Error)
	renewalWeappNoOpenIDNewRecords := afterCount - beforeCount

	fmt.Printf("E3401_RENEWAL_BROWSER_CODEURL=%d\n", b2i3401(renewalBrowserCodeURL))
	fmt.Printf("E3401_RENEWAL_BROWSER_METHOD_NATIVE=%d\n", b2i3401(renewalBrowserMethodNative))
	fmt.Printf("E3401_RENEWAL_BROWSER_JSAPI_CALLS=%d\n", renewalBrowserJSAPICalls)
	fmt.Printf("E3401_RENEWAL_DAYS=%d\n", renewalDays)
	fmt.Printf("E3401_RENEWAL_AMOUNT_CENTS=%d\n", renewalAmountCents)
	fmt.Printf("E3401_RENEWAL_WEAPP_PREPAYID=%d\n", b2i3401(renewalWeappPrepayID))
	fmt.Printf("E3401_RENEWAL_WEAPP_METHOD_JSAPI=%d\n", b2i3401(renewalWeappMethodJSAPI))
	fmt.Printf("E3401_RENEWAL_WEAPP_NOOPENID_CODE=%d\n", resp3.Code)
	fmt.Printf("E3401_RENEWAL_WEAPP_NOOPENID_RECORDS=%d\n", renewalWeappNoOpenIDNewRecords)
}

// TestPrepay3401Membership covers membership: browser + open_id → Native,
// weapp + open_id → JSAPI, weapp without openid → 40002.
func TestPrepay3401Membership(t *testing.T) {
	gin.SetMode(gin.TestMode)
	services.SetIAMInternalURLForTesting("")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	db := testfixtures.SetupTestDB(t)
	require.NoError(t, db.Create(&models.SystemSetting{
		ID:           uuid.New().String(),
		TenantID:     "00000000-0000-0000-0000-000000000000",
		SettingKey:   "membership_fee",
		SettingValue: "99",
	}).Error)
	user := seedUser3401(t, db, "3401cccc-0000-4000-8000-000000000103", "13800134103")
	client := &providerRecorder3401{}
	useClient3401(t, client)
	router := newPrepayRouter3401(user.IAMSub)

	// ① browser + open_id → Native, zero JSAPI calls.
	jsapiBefore := len(client.jsapiCalls)
	w := postPrepay3401(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     99.0,
		"open_id":    "m3401",
	}, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp1 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp1))
	require.Equal(t, 20000, resp1.Code)
	record1 := recordByOutTradeNo3401(t, db, resp1.Data.Data.OutTradeNo)
	membershipBrowserCodeURL := resp1.Data.Data.CodeURL != ""
	membershipBrowserPrepayIDEmpty := resp1.Data.Data.PrepayID == ""
	membershipBrowserMethodNative := record1.Method != nil && *record1.Method == "native"
	membershipBrowserJSAPICalls := len(client.jsapiCalls) - jsapiBefore

	// ② weapp + open_id → JSAPI.
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     99.0,
		"open_id":    "m3401-weapp",
	}, map[string]string{"X-Client-Platform": "weapp"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp2 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp2))
	require.Equal(t, 20000, resp2.Code)
	record2 := recordByOutTradeNo3401(t, db, resp2.Data.Data.OutTradeNo)
	membershipWeappPrepayID := resp2.Data.Data.PrepayID != ""
	membershipWeappMethodJSAPI := record2.Method != nil && *record2.Method == "jsapi"

	// ③ weapp + no openid → 40002.
	var beforeCount int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).Where("order_type = ?", "membership").Count(&beforeCount).Error)
	w = postPrepay3401(t, router, map[string]interface{}{
		"order_type": "membership",
		"amount":     99.0,
	}, map[string]string{"X-Client-Platform": "weapp"})
	var resp3 prepay3401Resp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp3))
	require.Equal(t, 40002, resp3.Code, w.Body.String())
	var afterCount int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).Where("order_type = ?", "membership").Count(&afterCount).Error)
	require.Equal(t, beforeCount, afterCount, "refused membership prepay must not persist a record")

	fmt.Printf("E3401_MEMBERSHIP_BROWSER_CODEURL=%d\n", b2i3401(membershipBrowserCodeURL))
	fmt.Printf("E3401_MEMBERSHIP_BROWSER_PREPAYID_EMPTY=%d\n", b2i3401(membershipBrowserPrepayIDEmpty))
	fmt.Printf("E3401_MEMBERSHIP_BROWSER_METHOD_NATIVE=%d\n", b2i3401(membershipBrowserMethodNative))
	fmt.Printf("E3401_MEMBERSHIP_BROWSER_JSAPI_CALLS=%d\n", membershipBrowserJSAPICalls)
	fmt.Printf("E3401_MEMBERSHIP_WEAPP_PREPAYID=%d\n", b2i3401(membershipWeappPrepayID))
	fmt.Printf("E3401_MEMBERSHIP_WEAPP_METHOD_JSAPI=%d\n", b2i3401(membershipWeappMethodJSAPI))
	fmt.Printf("E3401_MEMBERSHIP_WEAPP_NOOPENID_CODE=%d\n", resp3.Code)
}

func recordByOutTradeNo3401(t *testing.T, db *gorm.DB, outTradeNo string) models.OrderPaymentRecord {
	t.Helper()
	require.NotEmpty(t, outTradeNo)
	var record models.OrderPaymentRecord
	require.NoError(t, db.Where("out_trade_no = ?", outTradeNo).First(&record).Error)
	return record
}
