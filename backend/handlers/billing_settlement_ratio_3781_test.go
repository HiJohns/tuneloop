package handlers

// #3781: settlement config profit_share_ratio must be a finite number within
// 0..100 (inclusive endpoints); out-of-range writes are rejected with
// 400/40002 and must not persist. Disabling is_enabled keeps the config row
// (it is retained but inactive) and GET must round-trip is_enabled=false.

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestSettlementConfig_RatioRangeAndSwitch_3781(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.NewString()
	orgID := uuid.NewString()
	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: tenantID, OrgID: orgID, Name: "SR3781-Merchant",
		Code:         testfixtures.UniqueCode("SR3781"),
		Address:      "x",
		ContactName:  "c",
		ContactPhone: "1",
		Status:       "active",
		AdminUID:     uuid.NewString(),
	}).Error)

	r := gin.New()
	r.GET("/api/admin/merchant/:id/settlement", GetSettlementConfig)
	r.PUT("/api/admin/merchant/:id/settlement", UpsertSettlementConfig)

	actor := testutil.TestActor{
		UserID: uuid.NewString(),
		Role:   "NAMESPACE_ADMIN",
	}

	call := func(method string, body map[string]interface{}) (int, map[string]interface{}) {
		t.Helper()
		raw, err := json.Marshal(body)
		require.NoError(t, err)
		req := httptest.NewRequest(method, "/api/admin/merchant/"+merchantID+"/settlement", bytes.NewReader(raw))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
		var resp map[string]interface{}
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
		return w.Code, resp
	}

	put := func(ratio float64, enabled bool) (int, map[string]interface{}) {
		return call(http.MethodPut, map[string]interface{}{
			"receiver_type":      "merchant",
			"receiver_account":   "1900003781",
			"profit_share_ratio": ratio,
			"is_enabled":         enabled,
		})
	}

	codeZero, respZero := put(0, true)
	t.Logf("R1_RATIO_ZERO_OK=%d", codeZero)
	require.Equal(t, http.StatusOK, codeZero, "ratio 0 must be accepted: %v", respZero)

	codeHundred, respHundred := put(100, true)
	t.Logf("R1_RATIO_HUNDRED_OK=%d", codeHundred)
	require.Equal(t, http.StatusOK, codeHundred, "ratio 100 must be accepted: %v", respHundred)

	codeNegative, respNegative := put(-0.01, true)
	t.Logf("R1_RATIO_NEGATIVE_REJECTED=%d", codeNegative)
	require.Equal(t, http.StatusBadRequest, codeNegative, "ratio -0.01 must be rejected: %v", respNegative)

	codeOver, respOver := put(100.01, true)
	t.Logf("R1_RATIO_OVER_REJECTED=%d", codeOver)
	t.Logf("R1_RATIO_OVER_CODE=%v", respOver["code"])
	require.Equal(t, http.StatusBadRequest, codeOver, "ratio 100.01 must be rejected: %v", respOver)
	require.EqualValues(t, 40002, respOver["code"])
	require.Equal(t, "分账比例必须在 0–100 之间", respOver["message"])

	// Rejected writes must not have persisted: the last accepted ratio is 100.
	var afterRejects models.MerchantSettlementConfig
	require.NoError(t, db.Where("tenant_id = ?", orgID).First(&afterRejects).Error)
	notPersisted := 0
	if afterRejects.ProfitShareRatio == 100 {
		notPersisted = 1
	}
	t.Logf("R1_RATIO_REJECT_NOT_PERSISTED=%d", notPersisted)
	require.Equal(t, 1, notPersisted, "rejected writes must not persist")

	codeOff, respOff := put(30, false)
	t.Logf("R1_SWITCH_OFF_SAVED=%d", codeOff)
	require.Equal(t, http.StatusOK, codeOff, "ratio 30 + is_enabled=false must be accepted: %v", respOff)

	req := httptest.NewRequest(http.MethodGet, "/api/admin/merchant/"+merchantID+"/settlement", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req.WithContext(actor.InjectContext(req.Context())))
	require.Equal(t, http.StatusOK, w.Code)
	var getResp struct {
		Code int                              `json:"code"`
		Data *models.MerchantSettlementConfig `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &getResp))

	reloaded := 1
	if getResp.Data != nil && !getResp.Data.IsEnabled && getResp.Data.ProfitShareRatio == 30 {
		reloaded = 0
	}
	t.Logf("R1_SWITCH_OFF_RELOADED=%d", reloaded)
	require.Equal(t, 0, reloaded, "GET must return preserved config with is_enabled=false and ratio 30: %v", getResp.Data)

	var count int64
	require.NoError(t, db.Model(&models.MerchantSettlementConfig{}).Where("tenant_id = ?", orgID).Count(&count).Error)
	retained := 0
	if count == 1 {
		retained = 1
	}
	t.Logf("R1_CONFIG_RETAINED_ON_DISABLE=%d", retained)
	require.Equal(t, 1, retained, "disabling must retain exactly one config row")
}
