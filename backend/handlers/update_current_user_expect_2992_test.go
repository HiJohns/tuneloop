package handlers

// #2992: 合并成功后「设置登录账号」必须校验会话主体。
//
// 现场（修复前）：`PUT /api/users/me` 恒用 JWT `sub` 作为写入主体，请求体无法
// 表达目标身份 → 手机残留前一账户 token 时，用户名/密码被写进他人账户
// （事故：cust2263 合并成功后凭据写进了 163 账户）。
//
// R1：expect_iam_sub 四种形态（匹配 / 不匹配 / 缺省 / 非凭据更新）+ IAM 零调用 +
// 本地零写入 + 审计行。
// R2：IAM 409 冲突文案中文收敛（username / Username / email / phone）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

type expectResp struct {
	Code    int                    `json:"code"`
	Message string                 `json:"message"`
	Data    map[string]interface{} `json:"data"`
}

func doPutMe(t *testing.T, router http.Handler, body string) (int, expectResp) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPut, "/users/me", bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp expectResp
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// emit 以 `KEY=VALUE` 打印断言值（verify-2992.sh 采集，见 Evidence Contract）。
func emit(t *testing.T, key string, value interface{}) {
	t.Helper()
	t.Logf("%s=%v", key, value)
}

func TestUpdateCurrentUserExpectIAMSub2992(t *testing.T) {
	otherSub := uuid.NewString()
	failures := 0

	// --- 形态 1：expect == 会话 sub + 新密码 → 放行，IAM 收到更新 ---
	t.Run("match_allows", func(t *testing.T) {
		stub := &credIAMStub{updateStatus: http.StatusOK, updateBody: map[string]interface{}{}}
		_, router, _, userID := setupCredentialTest(t, stub)

		status, resp := doPutMe(t, router, fmt.Sprintf(`{"password":"Abcd1234","expect_iam_sub":%q}`, userID))
		ok := status == http.StatusOK && resp.Code == 20000 && stub.updateBody["password"] == "Abcd1234"
		if !ok {
			failures++
		}
		emit(t, "EXPECT_MATCH_ALLOW", boolToken(ok))
	})

	// --- 形态 2：expect == 他人 sub + 新密码 → 403/40304，零 IAM、零本地、有审计 ---
	t.Run("mismatch_denies", func(t *testing.T) {
		stub := &credIAMStub{updateStatus: http.StatusOK, updateBody: map[string]interface{}{}}
		db, router, tenantID, userID := setupCredentialTest(t, stub)

		status, resp := doPutMe(t, router,
			fmt.Sprintf(`{"username":"hijack2992","password":"Abcd1234","expect_iam_sub":%q}`, otherSub))
		denied := status == http.StatusForbidden
		if !denied {
			failures++
		}
		emit(t, "EXPECT_MISMATCH_DENY", boolToken(denied))
		if resp.Code != 40304 {
			failures++
		}
		emit(t, "MISMATCH_CODE", resp.Code)

		// IAM 零调用：stub 的 updateBody 只有真正收到 PUT 才会被解码（非空）。
		noIAM := len(stub.updateBody) == 0
		if !noIAM {
			failures++
		}
		emit(t, "MISMATCH_NO_IAM_CALL", boolToken(noIAM))

		var user models.User
		require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
		noLocalWrite := user.Username == "13800002446" && !user.ForcePasswordChange
		if !noLocalWrite {
			failures++
		}
		emit(t, "MISMATCH_NO_LOCAL_WRITE", boolToken(noLocalWrite))

		var audit models.AuditLog
		err := db.Where("action = ?", "user.credentials_identity_mismatch").First(&audit).Error
		auditOK := err == nil && audit.ResourceID == userID && audit.UserID == userID && audit.TenantID == tenantID
		if !auditOK {
			failures++
		}
		emit(t, "MISMATCH_AUDIT_ROW", boolToken(auditOK))
	})

	// --- 形态 3：无 expect_iam_sub + 新密码 → 兼容旧客户端（放行） ---
	t.Run("absent_allows", func(t *testing.T) {
		stub := &credIAMStub{updateStatus: http.StatusOK, updateBody: map[string]interface{}{}}
		_, router, _, _ := setupCredentialTest(t, stub)

		status, resp := doPutMe(t, router, `{"password":"Abcd1234"}`)
		ok := status == http.StatusOK && resp.Code == 20000
		if !ok {
			failures++
		}
		emit(t, "EXPECT_ABSENT_ALLOW", boolToken(ok))
	})

	// --- 形态 4：expect == 他人 sub + 仅改 name → 纯资料更新不因该字段被拒 ---
	t.Run("non_credential_ignores_expect", func(t *testing.T) {
		stub := &credIAMStub{updateStatus: http.StatusOK, updateBody: map[string]interface{}{}}
		_, router, _, _ := setupCredentialTest(t, stub)

		status, resp := doPutMe(t, router, fmt.Sprintf(`{"name":"Renamed 2992","expect_iam_sub":%q}`, otherSub))
		ok := status == http.StatusOK && resp.Code == 20000
		if !ok {
			failures++
		}
		emit(t, "NON_CREDENTIAL_IGNORES_EXPECT", boolToken(ok))
	})

	emit(t, "R1_MISMATCH", failures)
}

// conflictStubServer 依序返回不同 409 body（R2 四种 fixture：username / 大写变体 /
// email / phone）。大写变体用于证明匹配是大小写不敏感的。
func conflictStubServer(t *testing.T, bodies []string) *httptest.Server {
	t.Helper()
	idx := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost && r.URL.Path == "/api/v1/auth/token" {
			fmt.Fprint(w, `{"access_token":"mock-token","expires_in":3600,"token_type":"Bearer"}`)
			return
		}
		if r.Method == http.MethodPut {
			body := `{}`
			if idx < len(bodies) {
				body = bodies[idx]
			}
			idx++
			w.WriteHeader(http.StatusConflict)
			fmt.Fprint(w, body)
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	t.Cleanup(srv.Close)
	return srv
}

func TestUpdateCurrentUserConflictCopy2992(t *testing.T) {
	bodies := []string{
		`{"error":"username already exists"}`,
		`{"error":"Username already exists"}`,
		`{"error":"email already exists"}`,
		`{"error":"phone already exists"}`,
	}
	db, router, _, _ := setupCredentialTest(t, &credIAMStub{updateStatus: http.StatusOK})
	require.NotNil(t, db)
	services.SetIAMInternalURLForTesting(conflictStubServer(t, bodies).URL)

	cases := []struct {
		name     string
		body     string
		wantWord string
		token    string
	}{
		{"lowercase username", `{"username":"taken2992"}`, "用户名已被占用", "CONFLICT_USERNAME_ZH"},
		{"uppercase username", `{"username":"taken2992b"}`, "用户名已被占用", "CONFLICT_USERNAME_UPPER_ZH"},
		{"email", `{"email":"taken2992@example.test"}`, "邮箱已被占用", "CONFLICT_EMAIL_ZH"},
		{"phone", `{"phone":"13900002992"}`, "手机号已被占用", "CONFLICT_PHONE_ZH"},
	}
	mismatch := 0
	asciiLeak := 0
	for _, c := range cases {
		status, resp := doPutMe(t, router, c.body)
		matched := strings.Contains(resp.Message, c.wantWord)
		if status != http.StatusConflict || resp.Code != 40900 || !matched {
			mismatch++
		}
		if strings.Contains(resp.Message, "already exists") {
			asciiLeak++
		}
		emit(t, c.token, boolToken(matched))
	}
	emit(t, "ASCII_LEAK", asciiLeak)
	emit(t, "R2_MISMATCH", mismatch)
}
