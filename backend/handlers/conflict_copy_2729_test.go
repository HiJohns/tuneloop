package handlers

// #2729：409 冲突文案收口（生产入口夹具）。
//
// 缺陷形态（Issue ①②）：后端把「可纠正的业务冲突」用**英文机器串**（或上游 `err.Error()`）
// 当 message 返回，PC 侧 `resolveErrorMessage` 把 ASCII 判为「无可读原因」→ 落
// ERROR_CODE_MAP[40900] =「数据冲突，请刷新后重试」：
//   - 维修师档案重复关联被遮蔽成通用数据冲突，还错误建议「刷新」（刷新不能解决重复关联）；
//   - 平台员工 IAM 失败把 `user already exists: {"error":"username already exists"}`
//     直接当用户文案。
//
// 本用例钉住修后基线：HTTP/code 不变（409/40900），message 为固定中文，响应内不含
// ASCII 片段、不含「请刷新后重试」，且冲突路径不得留下半态（行数不增）。
//
// 证据脚本 scripts/verify-2729.sh r2 依赖行首 `KEY=VALUE`（fmt.Printf，不经 t.Logf 前缀）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"gorm.io/gorm"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// 修后固定文案（与实现逐字一致；同时是前端兜底文案的上游权威）。
const (
	techDupMsg2729        = "该员工已是本商户的维修师，请选择其他人"
	platformDupMsg2729    = "该用户名、手机号或邮箱已被使用，请修改后重试"
	platformUnbindMsg2729 = "禁用平台员工失败：身份服务解绑未成功，请稍后重试"
	refreshAdvice2729     = "请刷新后重试"
)

var asciiRun2729 = regexp.MustCompile(`[A-Za-z]`)

func tok2729(format string, args ...interface{}) { fmt.Printf(format+"\n", args...) }

func bit2729(b bool) int {
	if b {
		return 1
	}
	return 0
}

func contains2729(s, sub string) bool { return strings.Contains(s, sub) }

func bytesReader2729(b []byte) *bytes.Reader { return bytes.NewReader(b) }

// countUsers2729 统计本组织下的 users 行数（冲突路径不得新增）。
func countUsers2729(t *testing.T, db *gorm.DB, orgID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.User{}).Where("org_id = ?", orgID).Count(&n).Error)
	return n
}

// message2729 取响应 message（非字符串 → 空串）。
func message2729(resp map[string]interface{}) string {
	msg, _ := resp["message"].(string)
	return msg
}

// 一次性 PG 上的生产 router（技师档案）+ fake IAM；与 #2247 夹具同形。
func newIAMConflictMock2729(t *testing.T) *httptest.Server {
	t.Helper()
	write := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		write(w, map[string]interface{}{"access_token": "t2729", "expires_in": 7200, "token_type": "Bearer"})
	})
	// ListUsers 成功且无冲突 → 进入真实 CreateUser 分支，由 POST 的 409 触发 err 分支。
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusConflict)
			_ = json.NewEncoder(w).Encode(map[string]string{"error": "username already exists"})
			return
		}
		write(w, map[string]interface{}{"users": []interface{}{}, "data": []interface{}{}})
	})
	// 平台员工禁用：IAM 解绑失败（上游 409）。
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusConflict)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": "unbind rejected upstream"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	return srv
}

// R2-①：同一商户下重复关联维修师 → 409/40900 + 固定中文，不建第二行。
func TestConflictCopy2729_TechnicianDuplicate(t *testing.T) {
	f := setupTPFixture(t)
	admin := testutil.TestActor{TenantID: f.tenantID, OrgID: f.siteID, UserID: f.adminSub, Role: "ADMIN"}
	db := database.GetDB()

	code, resp := tpDo(t, f, http.MethodPost, "/technician-profiles", gin.H{"user_id": f.techID}, admin)
	require.Equal(t, http.StatusOK, code, "首次创建应成功: %v", resp)

	code2, resp2 := tpDo(t, f, http.MethodPost, "/technician-profiles", gin.H{"user_id": f.techID}, admin)
	msg := message2729(resp2)
	codeVal, _ := resp2["code"].(float64)

	var rowsAfter int64
	require.NoError(t, db.Model(&models.TechnicianProfile{}).Where("user_id = ?", f.techID).Count(&rowsAfter).Error)

	tok2729("TECH_DUP_HTTP=%d", code2)
	tok2729("TECH_DUP_CODE=%d", int64(codeVal))
	tok2729("TECH_DUP_MSG_MATCH=%d", bit2729(msg == techDupMsg2729))
	tok2729("TECH_DUP_ASCII_LEAK=%d", bit2729(asciiRun2729.MatchString(msg)))
	tok2729("TECH_DUP_REFRESH_ADVICE=%d", bit2729(contains2729(msg, refreshAdvice2729)))
	tok2729("TECH_DUP_ROWS_AFTER=%d", rowsAfter)

	assert.Equal(t, http.StatusConflict, code2, "重复关联必须是业务冲突: %v", resp2)
	assert.EqualValues(t, 40900, resp2["code"], "code 基线不得漂移: %v", resp2)
	assert.Equal(t, techDupMsg2729, msg, "文案必须是具体中文原因")
	assert.False(t, asciiRun2729.MatchString(msg), "响应不得含 ASCII 片段: %q", msg)
	assert.False(t, contains2729(msg, refreshAdvice2729), "不得建议刷新（刷新不能解决重复关联）: %q", msg)
	assert.EqualValues(t, 1, rowsAfter, "冲突路径不得留下半态")
}

// R2-②：平台员工创建遇 IAM 409 → 409/40900 + 固定中文，不建 users 行。
func TestConflictCopy2729_PlatformStaffCreateIAMConflict(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	rootOrg := uuid.New().String()
	operatorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: rootOrg, OrgID: rootOrg,
		Username: "sysadmin2729", Role: "NAMESPACE_ADMIN", Status: "active",
	}).Error)
	newIAMConflictMock2729(t)

	h := &PlatformStaffHandler{}
	r := gin.New()
	actor := testutil.TestActor{TenantID: rootOrg, OrgID: rootOrg, UserID: operatorID, Role: "NAMESPACE_ADMIN"}
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/admin/platform-staff", h.Create)

	before := countUsers2729(t, db, rootOrg)
	body, _ := json.Marshal(map[string]interface{}{
		"username": "zhaojiu", "name": "冲突员工", "phone": "13100002729",
		"email": "conflict2729@example.com", "auto_generate": true,
	})
	req := httptest.NewRequest(http.MethodPost, "/admin/platform-staff", bytesReader2729(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	msg := message2729(resp)
	codeVal, _ := resp["code"].(float64)
	after := countUsers2729(t, db, rootOrg)

	tok2729("PLAT_DUP_HTTP=%d", w.Code)
	tok2729("PLAT_DUP_CODE=%d", int64(codeVal))
	tok2729("PLAT_DUP_MSG_MATCH=%d", bit2729(msg == platformDupMsg2729))
	tok2729("PLAT_DUP_ASCII_LEAK=%d", bit2729(asciiRun2729.MatchString(msg)))
	tok2729("PLAT_DUP_ROWS_AFTER=%d", after-before)

	assert.Equal(t, http.StatusConflict, w.Code, "IAM 冲突映射 409: %v", resp)
	assert.EqualValues(t, 40900, resp["code"], "code 基线不得漂移: %v", resp)
	assert.Equal(t, platformDupMsg2729, msg, "IAM 原始错误不得成为用户文案")
	assert.False(t, asciiRun2729.MatchString(msg), "响应不得含 ASCII 片段: %q", msg)
	assert.EqualValues(t, 0, after-before, "冲突路径不得建 users 行")
}

// R2-③：平台员工禁用遇 IAM 解绑失败 → 409/40900 + 中文可行动文案。
func TestConflictCopy2729_PlatformStaffDisableUnbindFailure(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	rootOrg := uuid.New().String()
	operatorID := uuid.New().String()
	staffID := uuid.New().String()
	for _, u := range []struct{ id, name, role string }{
		{operatorID, "sysadmin2729b", "NAMESPACE_ADMIN"},
		{staffID, "平台员工2729", "STAFF"},
	} {
		require.NoError(t, db.Create(&models.User{
			ID: u.id, IAMSub: u.id, TenantID: rootOrg, OrgID: rootOrg,
			Username: u.name, Name: u.name, Role: u.role, Status: "active",
		}).Error)
	}
	newIAMConflictMock2729(t)

	h := &PlatformStaffHandler{}
	r := gin.New()
	actor := testutil.TestActor{TenantID: rootOrg, OrgID: rootOrg, UserID: operatorID, Role: "NAMESPACE_ADMIN"}
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.DELETE("/admin/platform-staff/:id", h.Disable)

	req := httptest.NewRequest(http.MethodDelete, "/admin/platform-staff/"+staffID, nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	msg := message2729(resp)
	codeVal, _ := resp["code"].(float64)

	tok2729("PLAT_DISABLE_HTTP=%d", w.Code)
	tok2729("PLAT_DISABLE_CODE=%d", int64(codeVal))
	tok2729("PLAT_DISABLE_MSG_CJK=%d", bit2729(!asciiRun2729.MatchString(msg) && msg != ""))
	tok2729("PLAT_DISABLE_ASCII_LEAK=%d", bit2729(asciiRun2729.MatchString(msg)))
	tok2729("PLAT_DISABLE_MSG_MATCH=%d", bit2729(msg == platformUnbindMsg2729))

	assert.Equal(t, http.StatusConflict, w.Code, "解绑失败映射 409: %v", resp)
	assert.EqualValues(t, 40900, resp["code"], "code 基线不得漂移: %v", resp)
	assert.Equal(t, platformUnbindMsg2729, msg)
	assert.False(t, asciiRun2729.MatchString(msg), "响应不得含 ASCII 片段: %q", msg)

	// 解绑失败不得把本地缓存标记为 disabled（IAM 才是权威，#685）。
	var after models.User
	require.NoError(t, db.Where("id = ?", staffID).First(&after).Error)
	assert.Equal(t, "active", after.Status, "IAM 解绑失败不得本地置 disabled")
}
