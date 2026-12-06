package handlers

// #3089 (P2-B1 user 家族残留收尾): 顾客可达 emitter 的 `message` 已中文化，且与两端
// `ERROR_MESSAGE_MAP` 的 L1 中文值逐字相等（顾客可见文本零变化，D1）。
//
// 本文件只钉死两条 HTTP 级可注入分支（计划 §2 N1/N2）；另外 2 条文案
// （`user sync failed` / `failed to query pricing config`）位于 EnsureLocalUser /
// DB 查询失败的 500 分支，无注入点，由 `scripts/verify-3089.sh r1` 的扫描器计数
// （顾客可达站点归零）静态钉死。
//
// K2 保持断言：只改 `message` 字面量，HTTP 状态与业务 code 原值不变（404 / 40400）。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/testutil"
)

// userMessages3089Response 是顾客可达端点的统一响应外壳（code + message + data）。
type userMessages3089Response struct {
	Code    int             `json:"code"`
	Message string          `json:"message"`
	Data    json.RawMessage `json:"data"`
}

// newCustomerRouter3089 用真实的 customer 身份注入上下文（无 org/tenant 绑定，
// 与生产 `userOptionalAuth` 下的顾客一致）。
func newCustomerRouter3089(actor testutil.TestActor) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	return r
}

func decodeUserMessages3089(t *testing.T, rec *httptest.ResponseRecorder) userMessages3089Response {
	t.Helper()
	var body userMessages3089Response
	require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &body), "response body: %s", rec.Body.String())
	return body
}

// N1: GetBalance 在本地没有该顾客的 users 行时 → 404 / 40400 / 未找到用户。
func TestUserMessages3089_BalanceUserNotFound(t *testing.T) {
	gin.SetMode(gin.TestMode)
	_ = testfixtures.SetupTestDB(t) // 硬失败（不可达不 skip），#3089 R3 fixture 要求

	actor := testutil.MakeCustomer(uuid.NewString(), uuid.NewString())
	r := newCustomerRouter3089(actor)
	h := NewUserPointsHandler()
	r.GET("/api/user/points/balance", h.GetBalance)

	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/user/points/balance", nil))

	body := decodeUserMessages3089(t, rec)
	assert.Equal(t, http.StatusNotFound, rec.Code, "HTTP 状态不得随文案改动（K2）")
	assert.Equal(t, 40400, body.Code, "业务 code 不得随文案改动（K2）")
	assert.Equal(t, "未找到用户", body.Message, "顾客可见文案须与 L1 中文值逐字相等（D1）")
}

// N2: CalculateSettlement 对不存在的订单 → 404 / 40400 / 未找到订单。
func TestUserMessages3089_SettlementOrderNotFound(t *testing.T) {
	gin.SetMode(gin.TestMode)
	_ = testfixtures.SetupTestDB(t)

	actor := testutil.MakeCustomer(uuid.NewString(), uuid.NewString())
	r := newCustomerRouter3089(actor)
	h := &UserSettlementHandler{}
	r.GET("/api/user/settlements/:id/calculate", h.CalculateSettlement)

	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, httptest.NewRequest(http.MethodGet,
		"/api/user/settlements/"+uuid.NewString()+"/calculate", nil))

	body := decodeUserMessages3089(t, rec)
	assert.Equal(t, http.StatusNotFound, rec.Code, "HTTP 状态不得随文案改动（K2）")
	assert.Equal(t, 40400, body.Code, "业务 code 不得随文案改动（K2）")
	assert.Equal(t, "未找到订单", body.Message, "顾客可见文案须与 L1 中文值逐字相等（D1）")
}
