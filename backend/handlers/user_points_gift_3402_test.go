package handlers

// #3402 R5：GET /api/user/points/balance 下发 membership_gift_points（三态默认/配置/非法）
// 与 max_pay_ratio（来自 gift_policies.pay_ratio，非硬编码 0.3）。
// token 经 stdout 输出，由 scripts/verify-3402.sh r5 收集对账。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

const zeroTenant3402 = "00000000-0000-0000-0000-000000000000"

func setupBalanceGift3402(t *testing.T, giftSetting *string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	if giftSetting != nil {
		require.NoError(t, db.Create(&models.SystemSetting{
			ID:           uuid.New().String(),
			TenantID:     zeroTenant3402,
			SettingKey:   "membership_gift_points",
			SettingValue: *giftSetting,
		}).Error)
	}
	require.NoError(t, db.Create(&models.GiftPolicy{
		ID:        uuid.New().String(),
		LevelID:   0,
		PayRatio:  0.5,
		IsActive:  true,
		CreatedAt: time.Now(),
		UpdatedAt: time.Now(),
	}).Error)

	userID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID:       userID,
		IAMSub:   userID,
		TenantID: zeroTenant3402,
		OrgID:    zeroTenant3402,
		Username: "gift-3402",
		Role:     "USER",
		Status:   "active",
	}).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.MakeCustomer("", userID)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.GET("/api/user/points/balance", NewUserPointsHandler().GetBalance)
	return router
}

func queryBalanceGift3402(t *testing.T, router *gin.Engine) map[string]interface{} {
	t.Helper()
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/user/points/balance", nil))
	require.Equal(t, http.StatusOK, rec.Code, "body=%s", rec.Body.String())
	var body struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &body), "body=%s", rec.Body.String())
	require.Equal(t, 20000, body.Code)
	return body.Data
}

func numericToken3402(data map[string]interface{}, key string) string {
	raw, ok := data[key]
	if !ok || raw == nil {
		return "-"
	}
	v, ok := raw.(float64)
	if !ok {
		return "-"
	}
	return strconv.FormatFloat(v, 'f', -1, 64)
}

func TestUserPointsBalanceGift3402(t *testing.T) {
	t.Run("default_99", func(t *testing.T) {
		router := setupBalanceGift3402(t, nil)
		data := queryBalanceGift3402(t, router)
		gift := numericToken3402(data, "membership_gift_points")
		ratioRaw, _ := data["max_pay_ratio"].(float64)
		fmt.Printf("M3402_GIFT_DEFAULT=%s\n", gift)
		fmt.Printf("M3402_RATIO_FROM_POLICY_PCT=%d\n", int(ratioRaw*100+0.5))
		require.Equal(t, "99", gift)
		require.Equal(t, 50, int(ratioRaw*100+0.5))
	})

	t.Run("configured_150", func(t *testing.T) {
		setting := "150"
		router := setupBalanceGift3402(t, &setting)
		data := queryBalanceGift3402(t, router)
		gift := numericToken3402(data, "membership_gift_points")
		fmt.Printf("M3402_GIFT_CONFIGURED=%s\n", gift)
		require.Equal(t, "150", gift)
	})

	t.Run("invalid_falls_back_99", func(t *testing.T) {
		setting := "abc"
		router := setupBalanceGift3402(t, &setting)
		data := queryBalanceGift3402(t, router)
		gift := numericToken3402(data, "membership_gift_points")
		fmt.Printf("M3402_GIFT_INVALID=%s\n", gift)
		require.Equal(t, "99", gift)
	})
}
