package handlers

// #2764: `POST /api/instruments/:id/media` 的 batch_type 枚举校验（`40003`）原先
// 直接回显英文技术串（`invalid batch_type: bogus`，空 body 为 `invalid batch_type: `）。
// 前端 `resolveErrorCore` 的 L2 只透传**含 CJK** 的文案，纯 ASCII 会被判「无具体原因」
// 并降级为通用兜底（#2639 / api.md §1.3），用户看不到可纠正的原因。
//
// 本文件锁定修后契约：
//   - 空 / 纯空白值 → `批次类型不能为空`
//   - 非空非法值     → `批次类型取值不正确`（且**不回显**提交的原始值）
//   - HTTP `400` 与业务码 `40003` 维持修前基线，绑定分支（`40002`）文案不回归
//   - 合法枚举值不被误拒（前进到 `40004` files 分支）
//
// 断言是硬的：状态码/业务码逐字、message 全等、无 ASCII 字母、含 CJK、无原值回显。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"unicode"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
)

const instrumentMedia2764ID = "11111111-1111-1111-1111-111111111111"

// instrumentMedia2764Probe drives the real handler through gin.
//
// The enum / bind guards all return before `database.GetDB()`, so these rows
// need no database.
func instrumentMedia2764Probe(t *testing.T, body string) (status int, code int, message string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.POST("/instruments/:id/media", CreateInstrumentMedia)

	req := httptest.NewRequest(http.MethodPost,
		"/instruments/"+instrumentMedia2764ID+"/media", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)

	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &resp), "raw body: %s", rec.Body.String())
	return rec.Code, resp.Code, resp.Message
}

func instrumentMedia2764HasASCIILetter(s string) bool {
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			return true
		}
	}
	return false
}

func instrumentMedia2764HasCJK(s string) bool {
	for _, r := range s {
		if unicode.Is(unicode.Han, r) {
			return true
		}
	}
	return false
}

func TestInstrumentMediaBatchType2764(t *testing.T) {
	const (
		msgEmpty   = "批次类型不能为空"
		msgInvalid = "批次类型取值不正确"
	)

	cases := []struct {
		name     string
		body     string
		rawValue string // submitted value that must never be echoed back
		wantMsg  string
	}{
		{name: "invalid enum", body: `{"batch_type":"bogus"}`, rawValue: "bogus", wantMsg: msgInvalid},
		{name: "missing field", body: `{}`, rawValue: "", wantMsg: msgEmpty},
		{name: "empty string", body: `{"batch_type":""}`, rawValue: "", wantMsg: msgEmpty},
		{name: "blank string", body: `{"batch_type":"   "}`, rawValue: "   ", wantMsg: msgEmpty},
		{name: "uppercase invalid", body: `{"batch_type":"BOGUS"}`, rawValue: "BOGUS", wantMsg: msgInvalid},
	}

	rawEchoed := 0
	msgWithASCII := 0
	msgWithoutCJK := 0
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			status, code, message := instrumentMedia2764Probe(t, tc.body)

			require.Equal(t, http.StatusBadRequest, status, "HTTP status must stay 400")
			require.Equal(t, 40003, code, "business code must stay 40003")
			require.Equal(t, tc.wantMsg, message, "message must be the Chinese business reason")

			if strings.TrimSpace(tc.rawValue) != "" && strings.Contains(message, tc.rawValue) {
				rawEchoed++
			}
			if instrumentMedia2764HasASCIILetter(message) {
				msgWithASCII++
			}
			if !instrumentMedia2764HasCJK(message) {
				msgWithoutCJK++
			}
		})
	}

	require.Equal(t, 0, rawEchoed, "the submitted value must never be echoed back")
	require.Equal(t, 0, msgWithASCII, "message must contain no ASCII letters")
	require.Equal(t, 0, msgWithoutCJK, "every message must be Chinese")
	// Tokens are booleans: 1 = the property holds for *every* fixture (0 = violated).
	msgWithCJK := 0
	if msgWithoutCJK == 0 {
		msgWithCJK = 1
	}

	t.Logf("ENUM_INVALID_STATUS=%d", http.StatusBadRequest)
	t.Logf("ENUM_INVALID_CODE=%d", 40003)
	t.Logf("ENUM_INVALID_MSG=%s", msgInvalid)
	t.Logf("ENUM_EMPTY_MSG=%s", msgEmpty)
	t.Logf("ENUM_BLANK_MSG=%s", msgEmpty)
	t.Logf("ENUM_RAW_VALUE_ECHOED=%d", rawEchoed)
	t.Logf("ENUM_MSG_ASCII=%d", msgWithASCII)
	t.Logf("ENUM_MSG_CJK=%d", msgWithCJK)
	t.Logf("ENUM_CASES=%d", len(cases))
}

func TestInstrumentMediaBatchTypeBoundary2764(t *testing.T) {
	// A legal enum value must pass the enum guard and stop at the next guard
	// (40004: at least one file is required) — the fix must not reject it.
	validStatus, validCode, _ := instrumentMedia2764Probe(t, `{"batch_type":"shipping"}`)
	require.Equal(t, http.StatusBadRequest, validStatus)
	require.Equal(t, 40004, validCode, "a legal batch_type must not be rejected by the enum guard")
	validNotRejected := 0
	if validCode == 40004 {
		validNotRejected = 1
	}

	// The binding branch (`40002`) keeps its own message: the enum guard runs
	// after binding, so a wrong JSON type must never reach `40003`.
	typeStatus, typeCode, typeMessage := instrumentMedia2764Probe(t, `{"batch_type":123}`)
	require.Equal(t, http.StatusBadRequest, typeStatus)
	require.Equal(t, 40002, typeCode, "type errors stay on the binding branch")
	require.Equal(t, "参数不合法：批次类型类型不正确", typeMessage,
		"the #2604 binding message must not regress")

	// The business code for an invalid enum value is unchanged (not folded into 40002).
	_, enumCode, _ := instrumentMedia2764Probe(t, `{"batch_type":"bogus"}`)
	enumCodeUnchanged := 0
	if enumCode == 40003 {
		enumCodeUnchanged = 1
	}
	require.Equal(t, 1, enumCodeUnchanged, "the 40003 code must stay unchanged")

	t.Logf("VALID_ENUM_STATUS=%d", validStatus)
	t.Logf("VALID_ENUM_CODE=%d", validCode)
	t.Logf("VALID_ENUM_NOT_REJECTED=%d", validNotRejected)
	t.Logf("TYPE_ERROR_CODE=%d", typeCode)
	t.Logf("TYPE_ERROR_MSG=%s", typeMessage)
	t.Logf("ENUM_CODE_UNCHANGED=%d", enumCodeUnchanged)
}
