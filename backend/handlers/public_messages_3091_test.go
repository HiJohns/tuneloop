package handlers

// #3091：P2-B3 顾客可见英文 message —— public 家族（`public.go` 全域 + `api.go` 的
// `HandleUpload` 块）文案中文化的运行时契约测试。
//
// 断言对象是**响应三元组**（HTTP 状态 / 业务 code / message），不是源码字符串位置：
// 每条用例都走真实 gin 路由 + 真实 handler（用例 2–4 还需真实测试库），旧 ASCII 串
// 作为负例必须已不再出现。
//
// 用例清单（子用例名与 Accepted Plan §3.3 一一对应，测试数量由
// scripts/verify-3091.sh r2 以 `--- PASS:` 计数断言 CASES_PASSED=8）：
//   lookup_sn_required          GET  /api/public/instruments/lookup（缺 sn）
//   pricing_v2_not_found        GET  /api/public/instruments/:id/pricing-v2
//   media_not_found             GET  /api/public/instruments/:id/media
//   display_media_not_found     GET  /api/public/instruments/:id/display-media
//   upload_no_file              POST /api/upload（顾客上下文，无文件）
//   upload_bad_type             POST /api/upload（text/plain）
//   upload_too_large            POST /api/upload（UPLOAD_IMAGE_MAX_SIZE=1，2MiB PNG）
//   no_legacy_ascii            负例：上述 4 个 public 分支的 message 不含旧 ASCII 串且含 CJK

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"unicode"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/testutil"
)

// pmsg3091MissingID 是不存在的乐器 id（合法 UUID → 走 404 分支而不是 40003）。
const pmsg3091MissingID = "00000000-0000-4000-8000-000000000001"

// legacy3091Messages 必须已在 public 家族消失的旧 ASCII 文案（负例集合）。
var legacy3091Messages = []string{
	"instrument not found",
	"instrument id is required",
	"sn is required",
	"failed to query pricing config",
}

type pmsg3091Response struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

// pmsg3091Router 只装配本单涉及的 5 条生产路由；actor 非 nil 时注入顾客/员工上下文
// （#2075：`/api/upload` 在 userOptionalAuth 组，顾客 tid="" 也可上传）。
func pmsg3091Router(actor *testutil.TestActor) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	if actor != nil {
		a := *actor
		router.Use(func(c *gin.Context) {
			c.Request = c.Request.WithContext(a.InjectContext(c.Request.Context()))
			c.Next()
		})
	}
	router.GET("/api/public/instruments/lookup", LookupInstrumentBySN)
	router.GET("/api/public/instruments/:id/pricing-v2", GetPublicInstrumentPricingV2)
	router.GET("/api/public/instruments/:id/media", GetPublicInstrumentMedia)
	router.GET("/api/public/instruments/:id/display-media", GetPublicInstrumentDisplayMedia)
	router.POST("/api/upload", HandleUpload)
	return router
}

// pmsg3091Get 发一次 GET 并解出 {code,message}。
func pmsg3091Get(t *testing.T, router *gin.Engine, path string) (int, pmsg3091Response) {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
	var resp pmsg3091Response
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// pmsg3091Multipart 构造一次 multipart 上传；fileName 为空时不附加文件字段。
func pmsg3091Multipart(t *testing.T, fileName, contentType string, payload []byte) (*bytes.Buffer, string) {
	t.Helper()
	body := &bytes.Buffer{}
	writer := multipart.NewWriter(body)
	if fileName != "" {
		part, err := writer.CreatePart(map[string][]string{
			"Content-Disposition": {`form-data; name="file"; filename="` + fileName + `"`},
			"Content-Type":        {contentType},
		})
		require.NoError(t, err)
		_, err = part.Write(payload)
		require.NoError(t, err)
	}
	require.NoError(t, writer.Close())
	return body, writer.FormDataContentType()
}

// pmsg3091Post 发一次 multipart POST 上传并解出 {code,message}。
func pmsg3091Post(t *testing.T, router *gin.Engine, body *bytes.Buffer, contentType string) (int, pmsg3091Response) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/api/upload", body)
	req.Header.Set("Content-Type", contentType)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp pmsg3091Response
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func pmsg3091ContainsHan(s string) bool {
	return strings.ContainsFunc(s, func(r rune) bool { return unicode.Is(unicode.Han, r) })
}

func TestPublicMessages3091(t *testing.T) {
	// 用例 1 不触库，但 2–4 需要真实测试库；DB 不可用即硬失败（禁 skip）。
	testfixtures.SetupTestDB(t)

	customer := testutil.MakeCustomer("", "cust-3091")
	router := pmsg3091Router(&customer)

	// 供用例 8（负例）复用的 public 分支响应。
	publicResponses := make(map[string]pmsg3091Response, 4)

	t.Run("lookup_sn_required", func(t *testing.T) {
		status, resp := pmsg3091Get(t, router, "/api/public/instruments/lookup")
		require.Equal(t, http.StatusBadRequest, status, "body=%+v", resp)
		require.Equal(t, 40001, resp.Code)
		require.Equal(t, "请填写乐器序列号", resp.Message)
		publicResponses["lookup"] = resp
	})

	t.Run("pricing_v2_not_found", func(t *testing.T) {
		status, resp := pmsg3091Get(t, router, "/api/public/instruments/"+pmsg3091MissingID+"/pricing-v2")
		require.Equal(t, http.StatusNotFound, status, "body=%+v", resp)
		require.Equal(t, 40400, resp.Code)
		require.Equal(t, "乐器不存在", resp.Message)
		publicResponses["pricing-v2"] = resp
	})

	t.Run("media_not_found", func(t *testing.T) {
		status, resp := pmsg3091Get(t, router, "/api/public/instruments/"+pmsg3091MissingID+"/media")
		require.Equal(t, http.StatusNotFound, status, "body=%+v", resp)
		require.Equal(t, 40400, resp.Code)
		require.Equal(t, "乐器不存在", resp.Message)
		publicResponses["media"] = resp
	})

	t.Run("display_media_not_found", func(t *testing.T) {
		status, resp := pmsg3091Get(t, router, "/api/public/instruments/"+pmsg3091MissingID+"/display-media")
		require.Equal(t, http.StatusNotFound, status, "body=%+v", resp)
		require.Equal(t, 40400, resp.Code)
		require.Equal(t, "乐器不存在", resp.Message)
		publicResponses["display-media"] = resp
	})

	t.Run("upload_no_file", func(t *testing.T) {
		body, contentType := pmsg3091Multipart(t, "", "", nil)
		status, resp := pmsg3091Post(t, router, body, contentType)
		require.Equal(t, http.StatusBadRequest, status, "body=%+v", resp)
		require.Equal(t, 40001, resp.Code)
		require.Equal(t, "请选择要上传的文件", resp.Message)
	})

	t.Run("upload_bad_type", func(t *testing.T) {
		body, contentType := pmsg3091Multipart(t, "note.txt", "text/plain", []byte("hello-3091"))
		status, resp := pmsg3091Post(t, router, body, contentType)
		require.Equal(t, http.StatusBadRequest, status, "body=%+v", resp)
		require.Equal(t, 40002, resp.Code)
		require.Equal(t, "文件格式不支持，请上传 JPEG、PNG、GIF、WebP、MP4、WebM、MOV 或 PDF 文件", resp.Message)
	})

	t.Run("upload_too_large", func(t *testing.T) {
		// 顾客上下文 tid="" → 上限来自环境变量（UPLOAD_IMAGE_MAX_SIZE=1MB）。
		t.Setenv("UPLOAD_IMAGE_MAX_SIZE", "1")
		payload := bytes.Repeat([]byte{0x89}, 2*1024*1024)
		body, contentType := pmsg3091Multipart(t, "big.png", "image/png", payload)
		status, resp := pmsg3091Post(t, router, body, contentType)
		require.Equal(t, http.StatusBadRequest, status, "body=%+v", resp)
		require.Equal(t, 40003, resp.Code)
		require.Equal(t, "文件过大，最大支持 1MB", resp.Message)
	})

	t.Run("no_legacy_ascii", func(t *testing.T) {
		require.Len(t, publicResponses, 4, "用例 1–4 未全部执行，无法做负例汇总")
		for name, resp := range publicResponses {
			for _, legacy := range legacy3091Messages {
				require.NotContains(t, resp.Message, legacy, "分支 %s 仍返回旧 ASCII 文案", name)
			}
			require.True(t, pmsg3091ContainsHan(resp.Message), "分支 %s 的 message 不含中文：%q", name, resp.Message)
		}
	})
}
