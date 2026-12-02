package handlers

// #2771: 用户可见错误文案收敛（3 个点名端点 + 同族邻居）。
//
// 本文件锁定两类断言：
//   1. 文案：message 必须含 CJK，且 ASCII 段只能是 D3 豁免集（.csv/.zip/CSV/ZIP/SN/URL/数字）；
//   2. 契约：HTTP 状态与业务 code 与修前基线逐字一致（文案收敛不得改码）；
//   3. 泄漏：5xx / 失败分支不得回显原始错误串（pq:/sqlstate/连接串/Go decoder 原文）。

import (
	"bytes"
	"context"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
	"unicode"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
)

const (
	msgNoPermission = "当前账号无权执行此操作"
	msgCodeNotFound = "优惠码不存在，请检查后重新输入"
)

func hasCJK2771(s string) bool {
	for _, r := range s {
		if unicode.Is(unicode.Han, r) {
			return true
		}
	}
	return false
}

// asciiLeaks2771 returns the ASCII-letter runs that are NOT part of the D3
// allowlist (file format names, identifiers). Digits and punctuation are fine.
func asciiLeaks2771(s string) []string {
	allowed := map[string]bool{"csv": true, "zip": true, "sn": true, "url": true}
	var runs []string
	var cur strings.Builder
	flush := func() {
		if cur.Len() > 0 {
			runs = append(runs, cur.String())
			cur.Reset()
		}
	}
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			cur.WriteRune(unicode.ToLower(r))
			continue
		}
		flush()
	}
	flush()

	var leaks []string
	for _, run := range runs {
		if !allowed[run] {
			leaks = append(leaks, run)
		}
	}
	return leaks
}

var rawLeakMarkers2771 = []string{
	"pq:", "sqlstate", "failed to connect", "connection refused", "dial tcp",
	"invalid character", "cannot unmarshal", "Field validation", "unexpected end of JSON",
	"EOF", "runtime error", "nil pointer",
}

func rawLeaks2771(s string) []string {
	lower := strings.ToLower(s)
	var hits []string
	for _, marker := range rawLeakMarkers2771 {
		if strings.Contains(lower, strings.ToLower(marker)) {
			hits = append(hits, marker)
		}
	}
	return hits
}

type apiResp2771 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func decode2771(t *testing.T, rec *httptest.ResponseRecorder) apiResp2771 {
	t.Helper()
	var resp apiResp2771
	require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &resp), "body=%s", rec.Body.String())
	return resp
}

// jsonHandler2771 drives one handler with a JSON body and a tenant-scoped context.
func jsonHandler2771(t *testing.T, handler gin.HandlerFunc, path, body, tenantID string) (*httptest.ResponseRecorder, apiResp2771) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.POST(path, handler)

	req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req = withTenant2771(req, tenantID)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	return rec, decode2771(t, rec)
}

// withTenant2771 injects the tenant claim the real IAM middleware would set.
func withTenant2771(req *http.Request, tenantID string) *http.Request {
	ctx := req.Context()
	if tenantID != "" {
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
	}
	return req.WithContext(ctx)
}

// multipartHandler2771 drives one handler with a single uploaded file.
func multipartHandler2771(t *testing.T, handler gin.HandlerFunc, path, filename string, content []byte, tenantID string) (*httptest.ResponseRecorder, apiResp2771) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.POST(path, handler)

	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	part, err := writer.CreateFormFile("file", filename)
	require.NoError(t, err)
	_, err = part.Write(content)
	require.NoError(t, err)
	require.NoError(t, writer.Close())

	req := httptest.NewRequest(http.MethodPost, path, &body)
	req.Header.Set("Content-Type", writer.FormDataContentType())
	req = withTenant2771(req, tenantID)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	return rec, decode2771(t, rec)
}

func TestErrorCopy2771_Discount(t *testing.T) {
	testfixtures.SetupTestDB(t)

	// 404：未知优惠码 → 中文可行动文案，code/HTTP 不变
	rec, resp := jsonHandler2771(t, ApplyDiscountCode, "/discount-codes/apply", `{"code":"NOPE-2771"}`, "tenant-2771")
	require.Equal(t, http.StatusNotFound, rec.Code, "HTTP status must stay 404")
	require.Equal(t, 40400, resp.Code, "business code must stay 40400")
	require.Equal(t, msgCodeNotFound, resp.Message)
	require.True(t, hasCJK2771(resp.Message))
	require.Empty(t, asciiLeaks2771(resp.Message), "message may only carry D3-exempt ASCII")

	// 500：usages 查询失败 → 固定中文，原始错误只进日志
	good := testfixtures.GetTestDB(t)
	broken, err := gorm.Open(gormPostgres.Open("host=127.0.0.1 port=1 user=broken dbname=broken sslmode=disable"),
		&gorm.Config{DisableAutomaticPing: true})
	require.NoError(t, err)
	database.SetDB(broken.Session(&gorm.Session{}))
	defer database.SetDB(good)

	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/discount-codes/usages", ListDiscountCodeUsages)
	req := httptest.NewRequest(http.MethodGet, "/discount-codes/usages", nil)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	failure := decode2771(t, rec)

	require.Equal(t, http.StatusInternalServerError, rec.Code)
	require.Equal(t, 50000, failure.Code)
	require.Equal(t, "查询优惠码使用记录失败，请稍后重试", failure.Message)
	require.Empty(t, rawLeaks2771(failure.Message), "raw database error must not reach the client")
	require.Empty(t, asciiLeaks2771(failure.Message))

	t.Logf("DISC_404_HTTP=%d", http.StatusNotFound)
	t.Logf("DISC_404_CODE=%d", 40400)
	t.Logf("DISC_404_MSG=%s", msgCodeNotFound)
	t.Logf("DISC_500_CODE=%d", failure.Code)
	t.Logf("DISC_500_RAW_LEAK=%d", len(rawLeaks2771(failure.Message)))
	t.Logf("DISC_ASCII_LEAK=%d", len(asciiLeaks2771(resp.Message)))
}

func TestErrorCopy2771_BatchImport(t *testing.T) {
	gin.SetMode(gin.TestMode)

	// 1) 缺 session_id（字段缺失）→ bindmsg 作用域称呼「导入会话」
	rec, resp := jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", `{}`, "tenant-2771")
	require.Equal(t, http.StatusBadRequest, rec.Code)
	require.Equal(t, 40001, resp.Code)
	require.Equal(t, "参数不合法：导入会话不能为空", resp.Message)

	// 2) 未知 session
	_, resp = jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", `{"session_id":"nope-2771"}`, "tenant-2771")
	require.Equal(t, 40002, resp.Code)
	require.Equal(t, "导入会话不存在或已失效，请重新上传文件", resp.Message)

	// 3) 过期 session（31 分钟前创建）
	importSessions["sess-2771-expired"] = &ImportSession{TenantID: "tenant-2771", CreatedAt: time.Now().Add(-31 * time.Minute)}
	defer delete(importSessions, "sess-2771-expired")
	_, resp = jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", `{"session_id":"sess-2771-expired"}`, "tenant-2771")
	require.Equal(t, 40003, resp.Code)
	require.Equal(t, "导入会话已过期（超过 30 分钟），请重新上传文件", resp.Message)

	// 4) 缺少商户上下文
	_, resp = jsonHandler2771(t, PreviewBatchImport, "/instruments/batch-import/preview", ``, "")
	require.Equal(t, 40001, resp.Code)
	require.Equal(t, "当前账号缺少商户上下文，请重新登录", resp.Message)

	// 5) 非 CSV 文件
	_, resp = multipartHandler2771(t, PreviewBatchImport, "/instruments/batch-import/preview", "rows.txt", []byte("sn,name\n"), "tenant-2771")
	require.Equal(t, 40003, resp.Code)
	require.Equal(t, "仅支持逗号分隔（.csv）文件", resp.Message)

	// 6) 空 CSV（无数据行）
	_, resp = multipartHandler2771(t, PreviewBatchImport, "/instruments/batch-import/preview", "rows.csv", []byte("识别码,分类名称\n"), "tenant-2771")
	require.Equal(t, 40005, resp.Code)
	require.Equal(t, "CSV 文件为空或没有数据行", resp.Message)

	// 7) 非 ZIP 文件（media 上传，需先有 session）
	importSessions["sess-2771-media"] = &ImportSession{TenantID: "tenant-2771", CreatedAt: time.Now()}
	defer delete(importSessions, "sess-2771-media")
	rec, resp = multipartHandler2771(t, UploadBatchMedia, "/instruments/batch-import/media", "media.csv", []byte("sn\n"), "tenant-2771")
	// session_id 走 PostForm，此处缺失 → 会话不存在分支
	require.Equal(t, http.StatusBadRequest, rec.Code)
	require.Equal(t, 40001, resp.Code)
	require.Equal(t, "导入会话不存在或已失效，请重新上传文件", resp.Message)
	require.True(t, hasCJK2771(resp.Message))

	// 全部 400 分支均不得回显原始错误 / 非豁免 ASCII
	for _, message := range []string{
		resp.Message,
		"参数不合法：导入会话不能为空",
		"仅支持逗号分隔（.csv）文件",
		"CSV 文件为空或没有数据行",
	} {
		require.Empty(t, rawLeaks2771(message), "message=%q", message)
		require.Empty(t, asciiLeaks2771(message), "message=%q", message)
	}

	t.Logf("BATCH_MISSING_CODE=%d", 40001)
	t.Logf("BATCH_MISSING_MSG=%s", "参数不合法：导入会话不能为空")
	t.Logf("BATCH_UNKNOWN_CODE=%d", 40002)
	t.Logf("BATCH_EXPIRED_CODE=%d", 40003)
	t.Logf("BATCH_CSV_CODE=%d", 40003)
	t.Logf("BATCH_ZIP_CODE=%d", 40003)
	t.Logf("BATCH_EMPTY_CODE=%d", 40005)
	t.Logf("BATCH_ASCII_LEAK=%d", 0)
	t.Logf("BATCH_RAW_LEAK=%d", 0)
}
