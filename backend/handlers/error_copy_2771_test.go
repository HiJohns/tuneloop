package handlers

// #2771: 用户可见错误文案收敛（3 个点名端点 + 同族邻居）。
//
// 本文件锁定两类断言：
//   1. 文案：message 必须含 CJK，且 ASCII 段只能是 D3 豁免集（.csv/.zip/CSV/ZIP/SN/URL/数字）；
//   2. 契约：HTTP 状态与业务 code 与修前基线逐字一致（文案收敛不得改码）；
//   3. 泄漏：5xx / 失败分支不得回显原始错误串（pq:/sqlstate/连接串/Go decoder 原文）。
//
// #3126：绑定失败码自 #2878（e1f2b93b9）起统一为 40002（bindmsg.MessageScoped，
// 口径 docs/spec/api/api.md:43），`ExecuteBatchImport` 的两条绑定分支断言本轮同步
// 40001 → 40002；非绑定业务校验（缺商户上下文 / UploadBatchMedia 无 session_id）
// 仍为 40001（api.md:45），不得一并翻转。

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
	msgZipOnly2771  = "仅支持压缩包（.zip）文件"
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
// forms 是随文件一起提交的表单字段（例如 media 上传的 session_id）——
// #2771 Round 1 Bug 1：缺少 session_id 会让 UploadBatchMedia 提前走「会话不存在」
// 分支，被测的「非 .zip」分支根本不会执行。
func multipartHandler2771(t *testing.T, handler gin.HandlerFunc, path, filename string, content []byte, tenantID string, forms ...string) (*httptest.ResponseRecorder, apiResp2771) {
	t.Helper()
	require.Zero(t, len(forms)%2, "forms must be key/value pairs")
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.POST(path, handler)

	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	part, err := writer.CreateFormFile("file", filename)
	require.NoError(t, err)
	_, err = part.Write(content)
	require.NoError(t, err)
	for i := 0; i < len(forms); i += 2 {
		require.NoError(t, writer.WriteField(forms[i], forms[i+1]))
	}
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

	// asserted 收集本轮所有被断言的消息，BATCH_ASCII_LEAK / BATCH_RAW_LEAK 由它
	// 机器计算（#2771 Round 1 Bug 2：此前两个 token 是手写常量，且不含 ZIP 分支文案）。
	asserted := make([]string, 0, 12)

	// 1) 缺 session_id（字段缺失）→ bindmsg 作用域称呼「导入会话」
	// #3126：绑定失败码自 #2878（e1f2b93b9）起统一为 40002（bindmsg.MessageScoped，
	// instrument_batch_import.go:445；口径 docs/spec/api/api.md:43「绑定失败一律
	// 400 + 40002，无例外」）——本轮同步陈旧断言，不回退 handler。
	rec, resp := jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", `{}`, "tenant-2771")
	require.Equal(t, http.StatusBadRequest, rec.Code)
	require.Equal(t, 40002, resp.Code)
	require.Equal(t, "参数不合法：导入会话不能为空", resp.Message)
	missing := resp
	asserted = append(asserted, resp.Message)

	// 1b) 语法错误体（G0 R2 声明的 fixture：{"probe":"\x17"}）→ 统一的语法错误文案，
	//     不得回显 Go decoder 原文（#2771 Round 1 Bug 3）。绑定失败同样是 40002（#3126）。
	syntaxRec, syntaxResp := jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", "{\"probe\":\"\x17\"}", "tenant-2771")
	require.Equal(t, http.StatusBadRequest, syntaxRec.Code)
	require.Equal(t, 40002, syntaxResp.Code)
	require.Equal(t, "请求体格式不正确，请检查后重试", syntaxResp.Message)
	require.True(t, hasCJK2771(syntaxResp.Message))
	asserted = append(asserted, syntaxResp.Message)

	// 2) 未知 session
	_, resp = jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", `{"session_id":"nope-2771"}`, "tenant-2771")
	require.Equal(t, 40002, resp.Code)
	require.Equal(t, "导入会话不存在或已失效，请重新上传文件", resp.Message)
	unknown := resp
	asserted = append(asserted, resp.Message)

	// 3) 过期 session（31 分钟前创建）
	importSessions["sess-2771-expired"] = &ImportSession{TenantID: "tenant-2771", CreatedAt: time.Now().Add(-31 * time.Minute)}
	defer delete(importSessions, "sess-2771-expired")
	_, resp = jsonHandler2771(t, ExecuteBatchImport, "/instruments/batch-import", `{"session_id":"sess-2771-expired"}`, "tenant-2771")
	require.Equal(t, 40003, resp.Code)
	require.Equal(t, "导入会话已过期（超过 30 分钟），请重新上传文件", resp.Message)
	expired := resp
	asserted = append(asserted, resp.Message)

	// 4) 缺少商户上下文
	_, resp = jsonHandler2771(t, PreviewBatchImport, "/instruments/batch-import/preview", ``, "")
	require.Equal(t, 40001, resp.Code)
	require.Equal(t, "当前账号缺少商户上下文，请重新登录", resp.Message)
	asserted = append(asserted, resp.Message)

	// 5) 非 CSV 文件
	_, resp = multipartHandler2771(t, PreviewBatchImport, "/instruments/batch-import/preview", "rows.txt", []byte("sn,name\n"), "tenant-2771")
	require.Equal(t, 40003, resp.Code)
	require.Equal(t, "仅支持逗号分隔（.csv）文件", resp.Message)
	csvCode := resp
	asserted = append(asserted, resp.Message)

	// 6) 空 CSV（无数据行）
	_, resp = multipartHandler2771(t, PreviewBatchImport, "/instruments/batch-import/preview", "rows.csv", []byte("识别码,分类名称\n"), "tenant-2771")
	require.Equal(t, 40005, resp.Code)
	require.Equal(t, "CSV 文件为空或没有数据行", resp.Message)
	empty := resp
	asserted = append(asserted, resp.Message)

	// 7) 非 ZIP 文件（media 上传，带有效 session_id → 真正命中「非 .zip」分支）
	//    #2771 Round 1 Bug 1：此前未提交 session_id，断言的是「会话不存在」分支。
	importSessions["sess-2771-media"] = &ImportSession{TenantID: "tenant-2771", CreatedAt: time.Now()}
	defer delete(importSessions, "sess-2771-media")

	// 7a) 对照：不提交 session_id → 走「会话不存在」（40001），证明第 7 步的 40003
	//     确实来自 session 有效时的「非 .zip」分支，而不是被前一个分支吞掉。
	ctrlRec, ctrlResp := multipartHandler2771(t, UploadBatchMedia, "/instruments/batch-import/media",
		"media.csv", []byte("sn\n"), "tenant-2771")
	require.Equal(t, http.StatusBadRequest, ctrlRec.Code)
	require.Equal(t, 40001, ctrlResp.Code, "无 session_id 必须先命中会话校验")
	require.NotEqual(t, msgZipOnly2771, ctrlResp.Message, "对照分支不得返回非 zip 文案")
	asserted = append(asserted, ctrlResp.Message)

	zipRec, zipResp := multipartHandler2771(t, UploadBatchMedia, "/instruments/batch-import/media",
		"media.csv", []byte("sn\n"), "tenant-2771", "session_id", "sess-2771-media")
	require.Equal(t, http.StatusBadRequest, zipRec.Code)
	require.Equal(t, 40003, zipResp.Code, "非 zip 文件必须返回 40003")
	require.Equal(t, msgZipOnly2771, zipResp.Message)
	require.True(t, hasCJK2771(zipResp.Message))
	asserted = append(asserted, zipResp.Message)

	// 8) 同一「非 .zip」分支的旧入口 BatchImportInstruments（真 ZIP 之外的扩展名）
	legacyRec, legacyResp := multipartHandler2771(t, BatchImportInstruments, "/instruments/batch-import/legacy",
		"rows.csv", []byte("sn,name\n"), "tenant-2771")
	require.Equal(t, http.StatusBadRequest, legacyRec.Code)
	require.Equal(t, 40003, legacyResp.Code, "BatchImportInstruments 非 zip 文件必须返回 40003")
	require.Equal(t, msgZipOnly2771, legacyResp.Message)
	asserted = append(asserted, legacyResp.Message)

	// 全部被断言的 400 分支均不得回显原始错误 / 非豁免 ASCII（机器求和，非手写常量）
	// 计数器自检：英文文案/原始 decoder 文本必须被判红，否则 *_LEAK=0 是空断言。
	require.NotEmpty(t, asciiLeaks2771("Only ZIP files are supported"), "泄漏计数器不得放行英文文案")
	require.NotEmpty(t, rawLeaks2771("invalid character '\\x17' in string literal"), "泄漏计数器不得放行 decoder 原文")

	asciiLeakCount := 0
	rawLeakCount := 0
	for _, message := range asserted {
		asciiLeakCount += len(asciiLeaks2771(message))
		rawLeakCount += len(rawLeaks2771(message))
	}
	require.Zero(t, asciiLeakCount, "messages=%q", asserted)
	require.Zero(t, rawLeakCount, "messages=%q", asserted)

	t.Logf("BATCH_MISSING_CODE=%d", missing.Code)
	t.Logf("BATCH_MISSING_MSG=%s", missing.Message)
	t.Logf("BATCH_UNKNOWN_CODE=%d", unknown.Code)
	t.Logf("BATCH_EXPIRED_CODE=%d", expired.Code)
	t.Logf("BATCH_CSV_CODE=%d", csvCode.Code)
	t.Logf("BATCH_ZIP_CODE=%d", zipResp.Code)
	t.Logf("BATCH_EMPTY_CODE=%d", empty.Code)
	t.Logf("BATCH_ASCII_LEAK=%d", asciiLeakCount)
	t.Logf("BATCH_RAW_LEAK=%d", rawLeakCount)
}
