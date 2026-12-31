package handlers

// #3817: personal settlement receiver QR authorization + masked config API.
// Covers lifecycle (create/confirm/idempotency/expiry/cancel), security
// negatives (forged openid ignored, manual openid rejected, cross-merchant
// authorization rejected), masking, keep_existing_receiver, merchant type
// compatibility, explicit merchant scope, and migration table/column presence.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func Test_zzzzSettlementReceiverAuth_3817(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	var wxMu sync.Mutex
	wxFail := false
	lastScene := ""
	lastPage := ""
	lastCheckPath := true
	wxSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.HasPrefix(r.URL.Path, "/cgi-bin/token"):
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"access_token":"tok-3817","expires_in":7200}`))
		case strings.HasPrefix(r.URL.Path, "/wxa/getwxacodeunlimit"):
			wxMu.Lock()
			fail := wxFail
			wxMu.Unlock()
			if fail {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusInternalServerError)
				_, _ = w.Write([]byte(`{"errcode":50001,"errmsg":"stub wxacode failure"}`))
				return
			}
			var body struct {
				Scene     string `json:"scene"`
				Page      string `json:"page"`
				CheckPath bool   `json:"check_path"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			wxMu.Lock()
			lastScene, lastPage, lastCheckPath = body.Scene, body.Page, body.CheckPath
			wxMu.Unlock()
			w.Header().Set("Content-Type", "image/png")
			_, _ = w.Write([]byte("\x89PNG\r\n\x1a\nFAKE3817"))
		default:
			http.NotFound(w, r)
		}
	}))
	defer wxSrv.Close()
	services.SetWxAPIBaseURLForTesting(wxSrv.URL)
	t.Cleanup(func() { services.SetWxAPIBaseURLForTesting("https://api.weixin.qq.com") })
	t.Setenv("WX_APPID", "wx-appid-3817")
	t.Setenv("WX_APPSECRET", "wx-secret-3817")

	const (
		openidA = "wx-openid-aaa-1234567890"
		openidB = "wx-openid-bbb-0987654321"
	)
	iamSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/auth/wx-accounts" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Query().Get("code") {
		case "code-a":
			_, _ = fmt.Fprintf(w, `{"openid":%q,"accounts":[{"name":"张三","nickname":"三"}]}`, openidA)
		case "code-b":
			_, _ = fmt.Fprintf(w, `{"openid":%q,"accounts":[{"name":"李四","nickname":"四"}]}`, openidB)
		default:
			w.WriteHeader(http.StatusBadRequest)
			_, _ = w.Write([]byte(`{"error":"invalid_code"}`))
		}
	}))
	defer iamSrv.Close()
	services.SetIAMInternalURLForTesting(iamSrv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	sharedTenant := uuid.NewString()
	otherTenant := uuid.NewString()
	platformOrg := uuid.NewString()
	orgA, orgB, orgX := uuid.NewString(), uuid.NewString(), uuid.NewString()
	merchantA, merchantB, merchantX := uuid.NewString(), uuid.NewString(), uuid.NewString()

	for _, m := range []models.Merchant{
		{ID: merchantA, TenantID: sharedTenant, OrgID: orgA, Name: "SRA3817-A"},
		{ID: merchantB, TenantID: sharedTenant, OrgID: orgB, Name: "SRA3817-B"},
		{ID: merchantX, TenantID: otherTenant, OrgID: orgX, Name: "SRA3817-X"},
	} {
		require.NoError(t, db.Create(&models.Merchant{
			ID: m.ID, TenantID: m.TenantID, OrgID: m.OrgID, Name: m.Name,
			Code:         testfixtures.UniqueCode("SRA3817"),
			Address:      "x",
			ContactName:  "c",
			ContactPhone: "1",
			Status:       "active",
			AdminUID:     uuid.NewString(),
		}).Error)
	}

	platformAdmin := testutil.TestActor{
		TenantID:        sharedTenant,
		OrgID:           platformOrg,
		UserID:          uuid.NewString(),
		Role:            "OWNER",
		FunctionalRoles: []string{"namespace_admin"},
	}
	merchantAdminA := testutil.TestActor{
		TenantID: orgA,
		OrgID:    orgA,
		UserID:   uuid.NewString(),
		Role:     "OWNER",
	}

	r := gin.New()
	r.POST("/api/admin/merchant/:id/settlement/receiver-auth", CreateSettlementReceiverAuth)
	r.GET("/api/admin/merchant/:id/settlement/receiver-auth/:auth_id", GetSettlementReceiverAuth)
	r.POST("/api/public/settlement-receiver-auth/:token/confirm", ConfirmSettlementReceiverAuth)
	r.POST("/api/public/settlement-receiver-auth/:token/cancel", CancelSettlementReceiverAuth)
	r.GET("/api/admin/merchant/:id/settlement", GetSettlementConfig)
	r.PUT("/api/admin/merchant/:id/settlement", UpsertSettlementConfig)

	call := func(actor *testutil.TestActor, method, path string, body interface{}) (int, map[string]interface{}, string) {
		t.Helper()
		var reader *bytes.Reader
		if body != nil {
			b, err := json.Marshal(body)
			require.NoError(t, err)
			reader = bytes.NewReader(b)
		} else {
			reader = bytes.NewReader(nil)
		}
		req := httptest.NewRequest(method, path, reader)
		req.Header.Set("Content-Type", "application/json")
		if actor != nil {
			req = req.WithContext(actor.InjectContext(req.Context()))
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		var resp map[string]interface{}
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
		return w.Code, resp, w.Body.String()
	}
	dataOf := func(resp map[string]interface{}) map[string]interface{} {
		if v, ok := resp["data"].(map[string]interface{}); ok {
			return v
		}
		return map[string]interface{}{}
	}
	currentScene := func() string {
		wxMu.Lock()
		defer wxMu.Unlock()
		return lastScene
	}
	setScene := func() (string, string, bool) {
		wxMu.Lock()
		defer wxMu.Unlock()
		return lastScene, lastPage, lastCheckPath
	}

	// 1) Create authorization session → QR returned; scene token is psr_ + <=32.
	code, resp, _ := call(&platformAdmin, http.MethodPost, "/api/admin/merchant/"+merchantA+"/settlement/receiver-auth", nil)
	t.Logf("R1_AUTH_CREATE_OK=%d", code)
	require.Equal(t, http.StatusOK, code, "create receiver-auth: %v", resp)
	require.EqualValues(t, 20000, resp["code"])
	data1 := dataOf(resp)
	auth1ID, _ := data1["auth_id"].(string)
	require.NotEmpty(t, auth1ID)
	require.NotEmpty(t, data1["wxacode_base64"])
	token1 := currentScene()
	scene, page, checkPath := setScene()
	t.Logf("SCENE=%s PAGE=%s CHECK_PATH=%v", scene, page, checkPath)
	sceneOK := 0
	if strings.HasPrefix(scene, "psr_") && len(scene) <= 32 && page == "pages-weapp/settlement-receiver-auth/index" && !checkPath && strings.HasPrefix(token1, "psr_") {
		sceneOK = 1
	}
	t.Logf("R1_SCENE_PREFIX_OK=%d", sceneOK)
	require.Equal(t, 1, sceneOK, "scene/page/check_path must match wxacode contract")

	// 2) wxacode failure → 500/50000 and no new session persisted.
	var beforeCount int64
	require.NoError(t, db.Model(&models.SettlementReceiverAuth{}).Where("tenant_id = ?", orgA).Count(&beforeCount).Error)
	wxMu.Lock()
	wxFail = true
	wxMu.Unlock()
	code, resp, _ = call(&platformAdmin, http.MethodPost, "/api/admin/merchant/"+merchantA+"/settlement/receiver-auth", nil)
	wxMu.Lock()
	wxFail = false
	wxMu.Unlock()
	msg, _ := resp["message"].(string)
	t.Logf("R1_WXACODE_FAIL_SURFACED=%d", code)
	require.Equal(t, http.StatusInternalServerError, code)
	require.Equal(t, "生成授权二维码失败，请稍后重试", msg)
	var afterCount int64
	require.NoError(t, db.Model(&models.SettlementReceiverAuth{}).Where("tenant_id = ?", orgA).Count(&afterCount).Error)
	require.Equal(t, beforeCount, afterCount, "failed QR generation must not persist a session")

	// 3) Confirm with forged client openid fields → server-side IAM openid wins.
	code, resp, bodyStr := call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token1+"/confirm", map[string]interface{}{
		"wx_code":       "code-a",
		"receiver_name": "张三",
		"wx_openid":     "forged-openid-xyz",
		"openid":        "forged-openid-xyz",
	})
	t.Logf("R1_CONFIRM_PENDING_OK=%d", code)
	require.Equal(t, http.StatusOK, code, "confirm: %v", resp)
	dataC := dataOf(resp)
	require.Equal(t, "authorized", dataC["status"])
	require.Equal(t, "张三", dataC["receiver_name"])
	masked := fmt.Sprintf("%v", dataC["receiver_account_masked"])
	var row1 models.SettlementReceiverAuth
	require.NoError(t, db.Where("token = ?", token1).First(&row1).Error)
	forgedIgnored := 0
	if row1.ReceiverOpenID == openidA && !strings.Contains(row1.ReceiverOpenID, "forged") {
		forgedIgnored = 1
	}
	t.Logf("R1_CONFIRM_FORGED_OPENID_IGNORED=%d", forgedIgnored)
	require.Equal(t, 1, forgedIgnored, "openid must come from server-side IAM exchange")
	maskOK := 0
	if !strings.Contains(bodyStr, openidA) && masked != openidA && masked == maskSettlementOpenid(openidA) && strings.Contains(masked, "****") {
		maskOK = 1
	}
	t.Logf("R1_MASK_NO_RAW_OPENID=%d", maskOK)
	require.Equal(t, 1, maskOK, "response must only expose masked openid")

	// 4) Same openid confirm is idempotent 200.
	code, resp, _ = call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token1+"/confirm", map[string]interface{}{
		"wx_code":       "code-a",
		"receiver_name": "张三改名",
	})
	t.Logf("R1_CONFIRM_IDEMPOTENT_SAME=%d", code)
	require.Equal(t, http.StatusOK, code, "idempotent confirm: %v", resp)
	require.Equal(t, "张三", dataOf(resp)["receiver_name"], "idempotent confirm must return same identity")

	// 5) Different openid on same token → 409/40900.
	code, resp, _ = call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token1+"/confirm", map[string]interface{}{
		"wx_code":       "code-b",
		"receiver_name": "李四",
	})
	t.Logf("R1_CONFIRM_DIFFERENT_OPENID_REJECTED=%d", code)
	require.Equal(t, http.StatusConflict, code)
	require.EqualValues(t, 40900, resp["code"])
	require.Equal(t, "该二维码已被使用，请重新生成", resp["message"])

	// 6) Expired pending session cannot be confirmed.
	code, resp, _ = call(&platformAdmin, http.MethodPost, "/api/admin/merchant/"+merchantA+"/settlement/receiver-auth", nil)
	require.Equal(t, http.StatusOK, code, "create second auth: %v", resp)
	auth2ID := fmt.Sprintf("%v", dataOf(resp)["auth_id"])
	token2 := currentScene()
	require.NoError(t, db.Model(&models.SettlementReceiverAuth{}).Where("id = ?", auth2ID).
		Update("expires_at", time.Now().Add(-time.Minute)).Error)
	code, resp, _ = call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token2+"/confirm", map[string]interface{}{
		"wx_code":       "code-a",
		"receiver_name": "张三",
	})
	t.Logf("R1_CONFIRM_EXPIRED_REJECTED=%d", code)
	require.Equal(t, http.StatusBadRequest, code, "expired confirm: %v", resp)
	require.EqualValues(t, 40002, resp["code"])
	require.Equal(t, "授权二维码已过期，请重新生成", resp["message"])

	// 7) Cancel pending (idempotent) and reject confirm afterwards.
	code, resp, _ = call(&platformAdmin, http.MethodPost, "/api/admin/merchant/"+merchantA+"/settlement/receiver-auth", nil)
	require.Equal(t, http.StatusOK, code, "create third auth: %v", resp)
	token3 := currentScene()
	code, resp, _ = call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token3+"/cancel", nil)
	t.Logf("R1_CANCEL_OK=%d", code)
	require.Equal(t, http.StatusOK, code, "cancel: %v", resp)
	require.Equal(t, "cancelled", dataOf(resp)["status"])
	code, resp, _ = call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token3+"/cancel", nil)
	t.Logf("R1_CANCEL_IDEMPOTENT=%d", code)
	require.Equal(t, http.StatusOK, code, "idempotent cancel: %v", resp)
	code, resp, _ = call(nil, http.MethodPost, "/api/public/settlement-receiver-auth/"+token3+"/confirm", map[string]interface{}{
		"wx_code":       "code-a",
		"receiver_name": "张三",
	})
	t.Logf("R1_CONFIRM_CANCELLED_REJECTED=%d", code)
	require.Equal(t, http.StatusBadRequest, code, "confirm cancelled: %v", resp)
	require.EqualValues(t, 40002, resp["code"])
	require.Equal(t, "授权已取消，请重新生成二维码", resp["message"])

	// 8) Manual personal openid is rejected without writing config.
	code, resp, _ = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantA+"/settlement", map[string]interface{}{
		"receiver_type":      "personal_openid",
		"receiver_account":   "manual-openid-123",
		"profit_share_ratio": 10,
		"is_enabled":         true,
	})
	t.Logf("R1_PUT_PERSONAL_MANUAL_REJECTED=%d", code)
	require.Equal(t, http.StatusBadRequest, code)
	require.EqualValues(t, 40002, resp["code"])
	require.Equal(t, "个人接收方账号须通过微信扫码授权获取，不支持手工填写", resp["message"])
	var cfgCount int64
	require.NoError(t, db.Model(&models.MerchantSettlementConfig{}).Where("tenant_id = ?", orgA).Count(&cfgCount).Error)
	require.Equal(t, int64(0), cfgCount, "rejected manual openid must not persist")

	// 9) Personal without auth id/keep is rejected.
	code, resp, _ = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantA+"/settlement", map[string]interface{}{
		"receiver_type":      "personal_openid",
		"profit_share_ratio": 10,
		"is_enabled":         true,
	})
	t.Logf("R1_PUT_PERSONAL_REQUIRES_AUTH=%d", code)
	require.Equal(t, http.StatusBadRequest, code)
	require.EqualValues(t, 40002, resp["code"])
	require.Equal(t, "个人接收方需先微信扫码授权", resp["message"])

	// 10) Authorized auth_id saves personal receiver; response is masked.
	code, resp, bodyStr = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantA+"/settlement", map[string]interface{}{
		"receiver_type":      "personal_openid",
		"receiver_auth_id":   auth1ID,
		"profit_share_ratio": 15,
		"is_enabled":         true,
	})
	t.Logf("R1_PUT_PERSONAL_WITH_AUTH_OK=%d", code)
	require.Equal(t, http.StatusOK, code, "save with auth: %v", resp)
	require.Equal(t, "", dataOf(resp)["receiver_account"])
	require.Equal(t, "张三", dataOf(resp)["receiver_name"])
	respMasked := fmt.Sprintf("%v", dataOf(resp)["receiver_account_masked"])
	respMaskedOK := 0
	if !strings.Contains(bodyStr, openidA) && respMasked == maskSettlementOpenid(openidA) && respMasked != openidA {
		respMaskedOK = 1
	}
	t.Logf("R1_PUT_PERSONAL_RESPONSE_MASKED=%d", respMaskedOK)
	require.Equal(t, 1, respMaskedOK, "PUT response must mask openid")

	// 11) GET never returns raw openid.
	code, resp, bodyStr = call(&platformAdmin, http.MethodGet, "/api/admin/merchant/"+merchantA+"/settlement", nil)
	require.Equal(t, http.StatusOK, code)
	dataG := dataOf(resp)
	getOK := 0
	if !strings.Contains(bodyStr, openidA) && dataG["receiver_account"] == "" && dataG["receiver_name"] == "张三" && fmt.Sprintf("%v", dataG["receiver_account_masked"]) == maskSettlementOpenid(openidA) {
		getOK = 1
	}
	t.Logf("R1_GET_PERSONAL_NO_RAW_OPENID=%d", getOK)
	require.Equal(t, 1, getOK, "GET must return masked identity only")

	// 12) keep_existing_receiver preserves receiver while updating ratio/switch.
	code, resp, _ = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantA+"/settlement", map[string]interface{}{
		"receiver_type":          "personal_openid",
		"keep_existing_receiver": true,
		"profit_share_ratio":     20,
		"is_enabled":             false,
	})
	t.Logf("R1_PUT_PERSONAL_KEEP_EXISTING_OK=%d", code)
	require.Equal(t, http.StatusOK, code, "keep existing: %v", resp)
	var cfgA models.MerchantSettlementConfig
	require.NoError(t, db.Where("tenant_id = ?", orgA).First(&cfgA).Error)
	require.Equal(t, openidA, cfgA.ReceiverAccount)
	require.Equal(t, "张三", cfgA.ReceiverName)
	require.Equal(t, maskSettlementOpenid(openidA), cfgA.ReceiverAccountMasked)
	require.InDelta(t, 20.0, cfgA.ProfitShareRatio, 0.001)
	require.False(t, cfgA.IsEnabled)

	// 13) keep_existing_receiver without existing personal config → 400.
	code, resp, _ = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantB+"/settlement", map[string]interface{}{
		"receiver_type":          "personal_openid",
		"keep_existing_receiver": true,
		"profit_share_ratio":     10,
		"is_enabled":             true,
	})
	t.Logf("R1_PUT_PERSONAL_KEEP_WITHOUT_EXISTING_REJECTED=%d", code)
	require.Equal(t, http.StatusBadRequest, code)
	require.Equal(t, "个人接收方需先微信扫码授权", resp["message"])

	// 14) Cross-merchant auth id is rejected.
	code, resp, _ = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantB+"/settlement", map[string]interface{}{
		"receiver_type":      "personal_openid",
		"receiver_auth_id":   auth1ID,
		"profit_share_ratio": 10,
		"is_enabled":         true,
	})
	t.Logf("R1_PUT_CROSS_MERCHANT_AUTH_REJECTED=%d", code)
	require.Equal(t, http.StatusBadRequest, code)
	require.Equal(t, "授权凭证无效，请重新扫码", resp["message"])

	// 15) Existing merchant receiver type still saves.
	code, resp, _ = call(&platformAdmin, http.MethodPut, "/api/admin/merchant/"+merchantB+"/settlement", map[string]interface{}{
		"receiver_type":      "merchant",
		"receiver_account":   "1900003817",
		"profit_share_ratio": 5,
		"is_enabled":         true,
	})
	t.Logf("R1_EXISTING_MERCHANT_TYPE_OK=%d", code)
	require.Equal(t, http.StatusOK, code, "merchant type: %v", resp)
	require.Equal(t, "1900003817", dataOf(resp)["receiver_account"])

	// 16) Explicit merchant scope on new endpoint: merchant A admin cannot access B.
	code, resp, _ = call(&merchantAdminA, http.MethodPost, "/api/admin/merchant/"+merchantB+"/settlement/receiver-auth", nil)
	t.Logf("R1_CROSS_MERCHANT_SCOPE=%d", code)
	require.Equal(t, http.StatusNotFound, code, "cross-merchant scope must be 404: %v", resp)

	// 17) Migration table/columns exist in test schema.
	migOK := 0
	if db.Migrator().HasTable(&models.SettlementReceiverAuth{}) &&
		db.Migrator().HasColumn(&models.MerchantSettlementConfig{}, "receiver_name") &&
		db.Migrator().HasColumn(&models.MerchantSettlementConfig{}, "receiver_account_masked") {
		migOK = 1
	}
	t.Logf("R1_MIGRATION_TABLE_OK=%d", migOK)
	require.Equal(t, 1, migOK, "authorization table and masked columns must exist")
}
