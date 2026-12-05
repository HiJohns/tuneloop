package handlers

// #3092（P2-B4）：顾客可直连 public 家族残留英文 message 中文化后的定向断言。
//
// 覆盖 5 个顾客可直连函数（`backend/main.go` 注册行）：
//   GET /api/public/settings/:key            → GetPublicSetting
//   GET /api/common/sites/nearby             → GetNearbySites
//   GET /api/common/sites/:id                → GetSiteDetail
//   GET /api/common/repair-technicians       → PublicList（5xx 分支仅静态证据）
//   GET /api/common/repair-technicians/:id   → PublicGet
//
// 每例同时断言 `code` + HTTP 状态 + `message` 三元组；空参数分支（gin `:key`/`:id`
// 不匹配空段）在顾客入口不可达，用「状态码 ≠ 200 且响应体不含该文案」的行为断言
// 反向证明（计划 R2 case 5/7）。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

const (
	msgMissingLocation3092 = "缺少位置信息"
	msgMissingSite3092     = "缺少网点信息"
	msgSiteNotFound3092    = "未找到网点"
	msgSiteQueryFail3092   = "获取网点信息失败"
	msgTechNotFound3092    = "未找到维修师傅"
	msgSettingKeyReq3092   = "缺少配置项标识"
)

// legacyASCII3092 — 本批中文化的 8 个旧 ASCII 串（响应体里一个都不得再出现）。
var legacyASCII3092 = []string{
	"setting key is required",
	"lat and lng are required",
	"failed to query nearby sites: ",
	"site id is required",
	"site not found",
	"failed to get site: ",
	"failed to list technicians",
	"technician not found",
}

// newCustomerRouter3092 用真实 handler 注册 4 条顾客可直连路由，并注入顾客上下文
// （MakeCustomer：tid/oid 均为空，与顾客 JWT 一致）。
func newCustomerRouter3092() *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.MakeCustomer("", "cust-3092")
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewSiteHandler()
	tech := &TechnicianProfileHandler{}
	r.GET("/public/settings/:key", GetPublicSetting)
	r.GET("/common/sites/nearby", h.GetNearbySites)
	r.GET("/common/sites/:id", h.GetSiteDetail)
	r.GET("/common/repair-technicians/:id", tech.PublicGet)
	return r
}

type resp3092 struct {
	status  int
	code    int
	message string
	body    string
}

func call3092(t *testing.T, r *gin.Engine, path string) resp3092 {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
	var payload struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &payload)
	return resp3092{status: w.Code, code: payload.Code, message: payload.Message, body: w.Body.String()}
}

func assertNoLegacy3092(t *testing.T, label string, res resp3092) {
	t.Helper()
	for _, legacy := range legacyASCII3092 {
		assert.NotContains(t, res.body, legacy,
			"%s: 响应体仍含旧英文文案 %q（code=%d status=%d）", label, legacy, res.code, res.status)
	}
	if res.message != "" {
		assert.Regexp(t, `[\x{4e00}-\x{9fff}]`, res.message,
			"%s: message 必须是中文业务文案，实际 %q", label, res.message)
	}
}

func TestPublicMsgs3092(t *testing.T) {
	gin.SetMode(gin.TestMode)
	require.NotNil(t, testfixtures.SetupTestDB(t), "测试库不可用：本用例禁止 skip（DB_UNAVAILABLE_SKIPS 必须为 0）")
	r := newCustomerRouter3092()

	t.Run("case1_nearby_missing_lat", func(t *testing.T) {
		res := call3092(t, r, "/common/sites/nearby?lng=116.4")
		assert.Equal(t, http.StatusBadRequest, res.status)
		assert.Equal(t, 40002, res.code)
		assert.Equal(t, msgMissingLocation3092, res.message)
		assertNoLegacy3092(t, "case1", res)
	})

	t.Run("case2_nearby_missing_lng", func(t *testing.T) {
		res := call3092(t, r, "/common/sites/nearby?lat=39.9")
		assert.Equal(t, http.StatusBadRequest, res.status)
		assert.Equal(t, 40002, res.code)
		assert.Equal(t, msgMissingLocation3092, res.message)
		assertNoLegacy3092(t, "case2", res)
	})

	t.Run("case3_site_detail_not_found", func(t *testing.T) {
		res := call3092(t, r, "/common/sites/00000000-0000-4000-8000-000000000001")
		assert.Equal(t, http.StatusNotFound, res.status)
		assert.Equal(t, 40400, res.code)
		assert.Equal(t, msgSiteNotFound3092, res.message)
		assertNoLegacy3092(t, "case3", res)
	})

	t.Run("case4_site_detail_invalid_uuid_5xx", func(t *testing.T) {
		// sites.id 是 `type:uuid` → PG 报错，走非 ErrRecordNotFound 分支（500）。
		res := call3092(t, r, "/common/sites/not-a-uuid")
		assert.Equal(t, http.StatusInternalServerError, res.status)
		assert.Equal(t, 50000, res.code)
		assert.Equal(t, msgSiteQueryFail3092, res.message)
		assert.NotContains(t, res.body, "failed to get site")
		assertNoLegacy3092(t, "case4", res)
	})

	t.Run("case5_site_detail_empty_id_unreachable", func(t *testing.T) {
		// gin `:id` 不匹配空段 → 空 id 分支在顾客入口不可达（301/404，非 200）。
		res := call3092(t, r, "/common/sites/")
		assert.NotEqual(t, http.StatusOK, res.status)
		assert.NotContains(t, res.body, msgMissingSite3092)
		assertNoLegacy3092(t, "case5", res)
	})

	t.Run("case6_technician_not_found", func(t *testing.T) {
		res := call3092(t, r, "/common/repair-technicians/00000000-0000-4000-8000-000000000002")
		assert.Equal(t, http.StatusNotFound, res.status)
		assert.Equal(t, 40400, res.code)
		assert.Equal(t, msgTechNotFound3092, res.message)
		assertNoLegacy3092(t, "case6", res)
	})

	t.Run("case7_public_setting_empty_key_unreachable", func(t *testing.T) {
		// gin `:key` 不匹配空段 → 空 key 分支在顾客入口不可达（301/404，非 200）。
		res := call3092(t, r, "/public/settings/")
		assert.NotEqual(t, http.StatusOK, res.status)
		assert.NotContains(t, res.body, msgSettingKeyReq3092)
		assertNoLegacy3092(t, "case7", res)
	})

	t.Run("case8_no_legacy_ascii_across_cases", func(t *testing.T) {
		// 汇总负例：7 个入口的响应体都不含 8 个旧 ASCII 串，且出现的 message 均含 CJK。
		paths := []string{
			"/common/sites/nearby?lng=116.4",
			"/common/sites/nearby?lat=39.9",
			"/common/sites/00000000-0000-4000-8000-000000000001",
			"/common/sites/not-a-uuid",
			"/common/sites/",
			"/common/repair-technicians/00000000-0000-4000-8000-000000000002",
			"/public/settings/",
		}
		for _, p := range paths {
			res := call3092(t, r, p)
			for _, legacy := range legacyASCII3092 {
				assert.False(t, strings.Contains(res.body, legacy),
					"%s 响应体仍含旧英文文案 %q: %s", p, legacy, res.body)
			}
			if res.code != 0 {
				assert.Regexp(t, `[\x{4e00}-\x{9fff}]`, res.message,
					"%s: message 必须是中文业务文案，实际 %q", p, res.message)
			}
		}
	})
}
