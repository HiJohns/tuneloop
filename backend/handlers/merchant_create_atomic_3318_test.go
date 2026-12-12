package handlers

// #3318：POST /api/merchants 的本地写必须是一个原子单元。
//
// 缺陷形态（修复前）：`merchants` 行先提交，随后 `users` 管理员镜像的两条写失败
// 出口（`setUserRolesMirror` / `Updates`）仍把整条请求判成 500 —— 于是「非 2xx」与
// 「商户行已落库」同时成立；用户重试被本地同名预检（40002 商户名已存在）挡下。
//
// 不变量（本文件的行为证据）：
//   同一 POST /api/merchants 返回任何 4xx/5xx ⇒ 该请求没有留下 `merchants` 行。
// 强化（本单选择的事务语义）：
//   本地写单元 = `users` 管理员镜像 + `merchants` 插入，整体提交或整体回滚。
//
// 用例（R1–R5 与计划 Evidence Contract 一一对应）：
//   R1 镜像写失败 → 500/50000 + 商户行 0 + 镜像未变；同用例内以「旧顺序手工复现」
//      作常驻判别力控制（`OLD_ORDER_LEAKS=1` 证明注入真失败且「先插入后失败」必残留）。
//   R2 商户插入失败 → 500/50000 + 商户行 0 + 镜像一并回滚（Option 1 专有语义）。
//   R3 第一次失败 → 撤销注入 → 同名重试成功（IAM 同名组织被复用）。
//   R4 正常创建不变：201/20100、镜像主角色/多值镜像/status、deferred_roles 形状。
//   R5 静态结构守卫：事务块同时包住两个本地写；成功响应是最后一处响应。
//
// 所有 token 以 `#3318 NAME=<int>` 打印，由 scripts/verify-3318.sh 提取落产物
// （沿用 scripts/verify-3168.sh 的口径：t.Logf 带文件行前缀，runner 用 pick 提取）。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"go/ast"
	"go/parser"
	"go/token"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

const (
	// injectedMirrorWriteFailure3318 是 R1 注入的底层错误串（判据只按前缀断言，
	// 不断言驱动细节，见计划 `### Assertions` language 行）。
	injectedMirrorWriteFailure3318 = "injected3318: mirror write failure"
	// injectedMerchantCreateFailure3318 是 R2 注入的插入失败错误串。
	injectedMerchantCreateFailure3318 = "injected3318: merchant insert failure"
)

type iam3318Org struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

// iam3318 是按 beaconiam 真实行为实现的假 IAM（自包含，不复用 #2819 的 mock）：
//   - 邀请分支建 pending 管理员（`status: pending`）；
//   - pending 账号的 bind 只入队（`queued`）；
//   - pending 账号的角色模板分配回答 404 `user not found in organization`；
//   - 同名组织再次 POST 回答 409 `name conflict`（供 :344-367 的同名复用补偿）；
//   - 组织列表返回已建组织（名字 → id 注册表）。
type iam3318 struct {
	mu          sync.Mutex
	adminUserID string
	adminStatus string
	orgs        []iam3318Org
	orgCreates  int
	bindCalls   int
	assignCalls int
}

func (f *iam3318) orgIDByName(name string) string {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, org := range f.orgs {
		if org.Name == name {
			return org.ID
		}
	}
	return ""
}

func (f *iam3318) snapshot() (bindCalls, assignCalls, orgCreates int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.bindCalls, f.assignCalls, f.orgCreates
}

type merchant3318Env struct {
	tenantID string
	router   *gin.Engine
	db       *gorm.DB
	fake     *iam3318
}

// setupCreateMerchant3318 提供：隔离测试库 + tenant/operator + 邀请分支的本地镜像行
// （id=L、iam_sub=U，`users` 镜像写命中的就是这一行）+ 自包含假 IAM。
func setupCreateMerchant3318(t *testing.T) *merchant3318Env {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID := uuid.New().String()
	operatorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: tenantID, OrgID: tenantID,
		Username: "op3318", Role: "admin", Status: "active",
	}).Error)

	fake := &iam3318{adminUserID: uuid.New().String(), adminStatus: "pending"}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t3318", "expires_in": 7200, "token_type": "Bearer"})
	})
	// GET /api/v1/users（CreateOrGetUser 的冲突预检）/ POST /api/v1/users（建号）
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			writeJSON(w, map[string]interface{}{"data": []interface{}{}, "page_size": 200})
			return
		}
		fake.mu.Lock()
		userID, status := fake.adminUserID, fake.adminStatus
		fake.mu.Unlock()
		w.WriteHeader(http.StatusCreated)
		writeJSON(w, map[string]interface{}{"user_id": userID, "status": status})
	})
	// POST /api/v1/users/{uid}/roles → 角色模板分配（pending 账号 404）
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if len(parts) >= 5 && parts[4] == "roles" {
			userID := parts[3]
			fake.mu.Lock()
			fake.assignCalls++
			ownID, status := fake.adminUserID, fake.adminStatus
			fake.mu.Unlock()
			if status == "pending" && userID == ownID {
				w.WriteHeader(http.StatusNotFound)
				writeJSON(w, map[string]interface{}{"error": "user not found in organization"})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true})
			return
		}
		writeJSON(w, map[string]interface{}{"success": true})
	})
	// GET /api/v1/organizations?namespace_id=… → 组织列表（同名复用补偿的数据源）
	mux.HandleFunc("/api/v1/organizations", func(w http.ResponseWriter, r *http.Request) {
		fake.mu.Lock()
		orgs := append([]iam3318Org(nil), fake.orgs...)
		fake.mu.Unlock()
		writeJSON(w, map[string]interface{}{
			"organizations": orgs, "total": len(orgs), "page": 1, "page_size": 50,
		})
	})
	// PUT /api/v1/organizations/{org}/users/{uid}/bind → pending 账号只入队
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if r.Method == http.MethodPut && len(parts) >= 6 && parts[4] == "users" {
			fake.mu.Lock()
			fake.bindCalls++
			status := fake.adminStatus
			fake.mu.Unlock()
			if status == "pending" {
				writeJSON(w, map[string]interface{}{
					"success": true,
					"message": "user binding queued for pending user, will be applied after confirmation",
				})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000, "message": "success"})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.Contains(r.URL.Path, "role-templates"):
			if r.Method == http.MethodGet {
				writeJSON(w, []map[string]string{{"id": "tmpl-3318-merchant-admin", "code": "merchant_admin"}})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000, "message": "success"})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			var body struct {
				Name string `json:"name"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			fake.mu.Lock()
			for _, org := range fake.orgs {
				if org.Name == body.Name {
					fake.mu.Unlock()
					w.WriteHeader(http.StatusConflict)
					writeJSON(w, map[string]interface{}{"error": "name conflict"})
					return
				}
			}
			fake.orgCreates++
			org := iam3318Org{ID: uuid.New().String(), Name: body.Name}
			fake.orgs = append(fake.orgs, org)
			fake.mu.Unlock()
			w.WriteHeader(http.StatusCreated)
			writeJSON(w, map[string]interface{}{"data": map[string]interface{}{
				"org_id":   org.ID,
				"admin_id": fake.adminUserID,
			}})
		default:
			writeJSON(w, map[string]interface{}{"id": "ns-3318"})
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "ns-3318")

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: operatorID, Role: "ADMIN"}.InjectContext(ctx)
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, "ns-3318")
		c.Request = c.Request.WithContext(ctx)
		c.Set("tenant_id", tenantID)
		c.Set("user_id", operatorID)
		c.Next()
	})
	router.POST("/api/merchants", NewMerchantHandler().CreateMerchant)

	return &merchant3318Env{tenantID: tenantID, router: router, db: db, fake: fake}
}

// seedMirror3318 建立「邀请分支管理员」的本地镜像行：id=L、iam_sub=U、org 为空、
// status 为旧值 active —— 镜像写失败时它必须保持原样（不得被部分写入）。
func (e *merchant3318Env) seedMirror3318(t *testing.T) models.User {
	t.Helper()
	mirror := models.User{
		// org_id 是 uuid NOT NULL，空串会被驱动拒绝；零值 uuid 是「未绑定组织」的
		// 等价物，镜像写失败/回滚后必须仍是它（isBlankOrgID3318）。
		ID: uuid.New().String(), IAMSub: e.fake.adminUserID, TenantID: e.tenantID, OrgID: uuid.Nil.String(),
		Username: "admin3318", Name: "受邀管理员3318", Email: "admin3318@example.com",
		Status: "active", Role: "", Roles: []string{},
	}
	require.NoError(t, e.db.Create(&mirror).Error)
	return mirror
}

func (e *merchant3318Env) reloadMirror3318(t *testing.T, id string) models.User {
	t.Helper()
	var user models.User
	require.NoError(t, e.db.Where("id = ?", id).First(&user).Error)
	return user
}

func (e *merchant3318Env) countMerchantRows3318(t *testing.T, name string) int64 {
	t.Helper()
	var count int64
	require.NoError(t, e.db.Model(&models.Merchant{}).
		Where("tenant_id = ? AND name = ?", e.tenantID, name).Count(&count).Error)
	return count
}

func (e *merchant3318Env) postCreateMerchant3318(t *testing.T, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/api/merchants", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	e.router.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// injectMirrorUpdateFailure3318 注册一条**精确命中** `users` 镜像 update 的失败注入：
// 只对 `models.User` 的 map 更新、且 map 同时含 role/org_id/roles 时 AddError
// （避免让 CreateOrGetUser / initSystemRoles 的写提前失败，产生假红）。
// 返回（「注入是否真的触发过」，手动撤销注入）。t.Cleanup 也会撤销，手动撤销用于
// 「第一次失败 → 第二次重试成功」的同进程两段式用例。
func injectMirrorUpdateFailure3318(t *testing.T, db *gorm.DB, message string) (func() bool, func()) {
	t.Helper()
	var fired bool
	var mu sync.Mutex
	cbName := "test:inject3318_mirror_update_" + uuid.NewString()[:8]
	require.NoError(t, db.Callback().Update().Before("gorm:update").Register(cbName, func(tx *gorm.DB) {
		if tx.Statement == nil || tx.Statement.Schema == nil {
			return
		}
		if tx.Statement.Schema.Name != "User" {
			return
		}
		updates, ok := tx.Statement.Dest.(map[string]interface{})
		if !ok {
			return
		}
		for _, key := range []string{"role", "org_id", "roles"} {
			if _, present := updates[key]; !present {
				return
			}
		}
		mu.Lock()
		fired = true
		mu.Unlock()
		_ = tx.AddError(errors.New(message))
	}))
	remove := func() { _ = db.Callback().Update().Remove(cbName) }
	t.Cleanup(remove)
	return func() bool {
		mu.Lock()
		defer mu.Unlock()
		return fired
	}, remove
}

// injectMerchantCreateFailure3318 注册一条只命中 `models.Merchant` 插入的失败注入
// （`tenants` 的 schema 是 Tenant，不受影响）。
func injectMerchantCreateFailure3318(t *testing.T, db *gorm.DB, message string) func() bool {
	t.Helper()
	var fired bool
	var mu sync.Mutex
	cbName := "test:inject3318_merchant_create_" + uuid.NewString()[:8]
	require.NoError(t, db.Callback().Create().Before("gorm:create").Register(cbName, func(tx *gorm.DB) {
		if tx.Statement == nil || tx.Statement.Schema == nil {
			return
		}
		if tx.Statement.Schema.Name != "Merchant" {
			return
		}
		mu.Lock()
		fired = true
		mu.Unlock()
		_ = tx.AddError(errors.New(message))
	}))
	t.Cleanup(func() { _ = db.Callback().Create().Remove(cbName) })
	return func() bool {
		mu.Lock()
		defer mu.Unlock()
		return fired
	}
}

func boolToken3318(v bool) int {
	if v {
		return 1
	}
	return 0
}

// isBlankOrgID3318 判断镜像行的 org_id 是否仍是「未绑定组织」的值。
// users.org_id 是 `uuid NOT NULL`，物理空串无法落库；零值 uuid 是同一语义的
// 等价物（真实未绑定账号与测试夹具都用它）。
func isBlankOrgID3318(orgID string) bool {
	trimmed := strings.TrimSpace(orgID)
	return trimmed == "" || trimmed == uuid.Nil.String()
}

func responseMessage3318(resp map[string]interface{}) string {
	message, _ := resp["message"].(string)
	return message
}

func deferredRoles3318(data map[string]interface{}) int {
	roles, _ := data["deferred_roles"].([]interface{})
	return len(roles)
}

// R1: 镜像写失败 ⇒ 非 2xx 且**没有**商户行；镜像保持未改。注入判别力由
// 「旧顺序手工复现」常驻控制证明（先插入 → 同一注入失败 → 行仍在）。
func TestCreateMerchant3318_MirrorWriteFailureLeavesNoMerchant(t *testing.T) {
	env := setupCreateMerchant3318(t)
	mirror := env.seedMirror3318(t)

	fired, _ := injectMirrorUpdateFailure3318(t, env.db, injectedMirrorWriteFailure3318)

	code, resp := env.postCreateMerchant3318(t, map[string]interface{}{
		"name":        "原子商户3318-R1",
		"admin_name":  "受邀管理员3318",
		"admin_email": "admin3318@example.com",
		"admin_phone": "13910003318",
	})
	require.Equal(t, http.StatusInternalServerError, code, "resp=%v", resp)
	require.EqualValues(t, 50000, resp["code"])

	rows := env.countMerchantRows3318(t, "原子商户3318-R1")
	mirrorAfter := env.reloadMirror3318(t, mirror.ID)
	message := responseMessage3318(resp)

	// 判别力控制：按**旧顺序**手工复现（先落商户行 → 再让同一注入失败），
	// 证明「先插入后失败」必然残留（不是空断言，也不是注入没生效）。
	controlOrgID := uuid.New().String()
	control := models.Merchant{
		TenantID: env.tenantID, OrgID: controlOrgID, Name: "旧顺序对照商户3318",
		Code: "旧顺序对照商户3318", Status: "active", AdminUID: uuid.Nil.String(),
	}
	require.NoError(t, env.db.Create(&control).Error, "control 商户必须先落库（旧顺序第一步）")
	controlErr := env.db.Model(&models.User{}).Where("iam_sub = ?", env.fake.adminUserID).Updates(map[string]interface{}{
		"org_id": controlOrgID, "tenant_id": controlOrgID, "role": "merchant_admin",
		"roles": gorm.Expr("?::jsonb", `["merchant_admin"]`),
	}).Error
	require.Error(t, controlErr, "同一注入必须让镜像 update 失败（判别力控制）")
	controlRows := env.countMerchantRows3318(t, "旧顺序对照商户3318")

	t.Logf("#3318 HTTP_STATUS=%d", code)
	t.Logf("#3318 CODE=%d", int(resp["code"].(float64)))
	t.Logf("#3318 MERCHANT_ROWS=%d", rows)
	t.Logf("#3318 MIRROR_ORG_ID_EMPTY=%d", boolToken3318(isBlankOrgID3318(mirrorAfter.OrgID)))
	t.Logf("#3318 MESSAGE_PERSIST_ROLES=%d", boolToken3318(strings.HasPrefix(message, "failed to persist merchant admin roles: ")))
	t.Logf("#3318 FIXTURE_INJECTED_ERROR=%d", boolToken3318(fired()))
	t.Logf("#3318 OLD_ORDER_LEAKS=%d", controlRows)

	require.Equal(t, http.StatusInternalServerError, code)
	assert.EqualValues(t, 50000, resp["code"])
	assert.Equal(t, int64(0), rows, "非 2xx 不得留下 merchants 行（#3318 不变量）")
	assert.True(t, isBlankOrgID3318(mirrorAfter.OrgID), "镜像写失败时 org_id 不得被部分写入（实际=%q）", mirrorAfter.OrgID)
	assert.Empty(t, mirrorAfter.Role, "镜像写失败时 role 不得被部分写入")
	assert.True(t, fired(), "注入必须真正命中 users 镜像 update")
	assert.True(t, strings.HasPrefix(message, "failed to persist merchant admin roles: "), "message=%q", message)
	assert.Equal(t, int64(1), controlRows, "旧顺序（先插入后失败）必须残留 1 行 —— 判别力控制")
}

// R2: `merchants` 插入失败 ⇒ 500 且镜像一并回滚（Option 1 专有语义；只重排的
// Option 2 会让镜像留在「已改」状态，MIRROR_ROLLED_BACK=0）。
func TestCreateMerchant3318_MerchantInsertFailureRollsBackMirror(t *testing.T) {
	env := setupCreateMerchant3318(t)
	mirror := env.seedMirror3318(t)

	fired := injectMerchantCreateFailure3318(t, env.db, injectedMerchantCreateFailure3318)

	code, resp := env.postCreateMerchant3318(t, map[string]interface{}{
		"name":        "原子商户3318-R2",
		"admin_name":  "受邀管理员3318",
		"admin_email": "admin3318@example.com",
		"admin_phone": "13910003319",
	})
	require.Equal(t, http.StatusInternalServerError, code, "resp=%v", resp)

	rows := env.countMerchantRows3318(t, "原子商户3318-R2")
	mirrorAfter := env.reloadMirror3318(t, mirror.ID)
	message := responseMessage3318(resp)

	t.Logf("#3318 HTTP_STATUS=%d", code)
	t.Logf("#3318 MERCHANT_ROWS=%d", rows)
	t.Logf("#3318 MIRROR_ROLLED_BACK=%d", boolToken3318(isBlankOrgID3318(mirrorAfter.OrgID) && mirrorAfter.Role == ""))
	t.Logf("#3318 MESSAGE_CREATE_MERCHANT=%d", boolToken3318(strings.HasPrefix(message, "Failed to create merchant: ")))

	require.EqualValues(t, 50000, resp["code"])
	assert.Equal(t, int64(0), rows, "插入失败不得留下 merchants 行")
	assert.True(t, isBlankOrgID3318(mirrorAfter.OrgID), "插入失败时镜像 org_id 必须随事务回滚（实际=%q）", mirrorAfter.OrgID)
	assert.Empty(t, mirrorAfter.Role, "插入失败时镜像 role 必须随事务回滚")
	assert.Equal(t, "active", mirrorAfter.Status, "插入失败时镜像 status 不得被改")
	assert.True(t, fired(), "插入失败注入必须真正命中 Merchant create")
	assert.True(t, strings.HasPrefix(message, "Failed to create merchant: "), "message=%q", message)
}

// R3: 失败后重试必须成功 —— 本地回滚 + IAM 同名组织复用（:344-367 既有的
// `name conflict` 补偿）共同支撑「首次失败、第二次成功」是受支持路径。
func TestCreateMerchant3318_RetryAfterFailureSucceeds(t *testing.T) {
	env := setupCreateMerchant3318(t)
	mirror := env.seedMirror3318(t)

	body := map[string]interface{}{
		"name":        "原子商户3318-R3",
		"admin_name":  "受邀管理员3318",
		"admin_email": "admin3318@example.com",
		"admin_phone": "13910003320",
	}

	_, removeInjection := injectMirrorUpdateFailure3318(t, env.db, injectedMirrorWriteFailure3318)
	firstCode, firstResp := env.postCreateMerchant3318(t, body)
	firstRows := env.countMerchantRows3318(t, "原子商户3318-R3")
	firstOrgID := env.fake.orgIDByName("原子商户3318-R3")
	removeInjection()

	require.Equal(t, http.StatusInternalServerError, firstCode, "resp=%v", firstResp)
	require.Equal(t, int64(0), firstRows, "第一次失败不得留下 merchants 行")
	require.NotEmpty(t, firstOrgID, "第一次必须已在 IAM 侧建组织（外部系统不可回滚）")

	secondCode, secondResp := env.postCreateMerchant3318(t, body)
	retryRows := env.countMerchantRows3318(t, "原子商户3318-R3")
	mirrorAfter := env.reloadMirror3318(t, mirror.ID)

	var stored models.Merchant
	require.NoError(t, env.db.Where("tenant_id = ? AND name = ?", env.tenantID, "原子商户3318-R3").First(&stored).Error)
	data, _ := secondResp["data"].(map[string]interface{})
	deferred := deferredRoles3318(data)
	orgCreates := 0
	_, _, orgCreates = env.fake.snapshot()

	t.Logf("#3318 ATTEMPT1_STATUS=%d", firstCode)
	t.Logf("#3318 ATTEMPT1_ROWS=%d", firstRows)
	t.Logf("#3318 ATTEMPT2_STATUS=%d", secondCode)
	t.Logf("#3318 ATTEMPT2_CODE=%d", int(secondResp["code"].(float64)))
	t.Logf("#3318 RETRY_ROWS=%d", retryRows)
	t.Logf("#3318 IAM_ORG_REUSED=%d", boolToken3318(stored.OrgID == firstOrgID))
	t.Logf("#3318 MIRROR_APPLIED=%d", boolToken3318(mirrorAfter.OrgID == firstOrgID && mirrorAfter.Role == "merchant_admin"))
	t.Logf("#3318 DEFERRED_ROLES=%d", deferred)

	require.Equal(t, http.StatusCreated, secondCode, "resp=%v", secondResp)
	require.EqualValues(t, 20100, secondResp["code"])
	assert.Equal(t, int64(1), retryRows, "重试必须成功落 1 行")
	assert.Equal(t, firstOrgID, stored.OrgID, "重试必须复用第一次创建的 IAM 组织")
	assert.Equal(t, 1, orgCreates, "IAM 组织只应创建一次（第二次走 name conflict 复用）")
	assert.Equal(t, firstOrgID, mirrorAfter.OrgID, "重试后镜像 org_id 必须写入")
	assert.Equal(t, "merchant_admin", mirrorAfter.Role)
	assert.Equal(t, 1, deferred, "邀请分支 deferred_roles 形状不得改变")
}

// R4: 正常创建口径不变 —— 201/20100、镜像字段逐字段、deferred_roles 形状。
func TestCreateMerchant3318_NormalCreateUnchanged(t *testing.T) {
	env := setupCreateMerchant3318(t)
	mirror := env.seedMirror3318(t)

	code, resp := env.postCreateMerchant3318(t, map[string]interface{}{
		"name":        "原子商户3318-R4",
		"admin_name":  "受邀管理员3318",
		"admin_email": "admin3318@example.com",
		"admin_phone": "13910003321",
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)

	rows := env.countMerchantRows3318(t, "原子商户3318-R4")
	mirrorAfter := env.reloadMirror3318(t, mirror.ID)
	data, _ := resp["data"].(map[string]interface{})
	rolesExact := len(mirrorAfter.Roles) == 1 && mirrorAfter.Roles[0] == "merchant_admin"

	t.Logf("#3318 NORMAL_STATUS=%d", code)
	t.Logf("#3318 NORMAL_CODE=%d", int(resp["code"].(float64)))
	t.Logf("#3318 NORMAL_ROWS=%d", rows)
	t.Logf("#3318 MIRROR_ROLE_MERCHANT_ADMIN=%d", boolToken3318(mirrorAfter.Role == "merchant_admin"))
	t.Logf("#3318 MIRROR_ROLES_EXACT=%d", boolToken3318(rolesExact))
	t.Logf("#3318 MIRROR_STATUS_PENDING=%d", boolToken3318(mirrorAfter.Status == "pending"))

	require.EqualValues(t, 20100, resp["code"])
	assert.Equal(t, int64(1), rows, "正常创建必须落 1 行")
	assert.Equal(t, "merchant_admin", mirrorAfter.Role, "镜像主角色必须是派生值")
	assert.Equal(t, []string{"merchant_admin"}, mirrorAfter.Roles, "users.roles 必须恰为单元素集合")
	assert.Equal(t, "pending", mirrorAfter.Status, "邀请分支本地 status 取 IAM 真值")
	assert.Equal(t, 1, deferredRoles3318(data), "deferred_roles 必须恰 1 条")
	assert.NotContains(t, data, "role_errors", "pending 管理员不得产生角色失败告警")
}

// R5: 静态结构守卫 —— 事务块必须同时包住 `users` 镜像写与 `merchants` 插入，
// 且成功响应（201）必须是函数内最后一处响应（回归护栏，不替代 R1–R4 行为证据）。
func TestCreateMerchant3318_LocalWriteUnitStructure(t *testing.T) {
	fset := token.NewFileSet()
	file, err := parser.ParseFile(fset, "merchant.go", nil, 0)
	require.NoError(t, err, "必须能解析 backend/handlers/merchant.go")

	var fn *ast.FuncDecl
	for _, decl := range file.Decls {
		if f, ok := decl.(*ast.FuncDecl); ok && f.Name.Name == "CreateMerchant" {
			fn = f
			break
		}
	}
	require.NotNil(t, fn, "merchant.go 中必须存在 CreateMerchant")

	var jsonCalls []*ast.CallExpr
	statusCreatedCalls := 0
	txWraps := 0

	isSelector := func(node ast.Node, recv, sel string) (*ast.CallExpr, bool) {
		call, ok := node.(*ast.CallExpr)
		if !ok {
			return nil, false
		}
		selector, ok := call.Fun.(*ast.SelectorExpr)
		if !ok {
			return nil, false
		}
		ident, ok := selector.X.(*ast.Ident)
		if !ok || ident.Name != recv || selector.Sel.Name != sel {
			return nil, false
		}
		return call, true
	}

	ast.Inspect(fn.Body, func(node ast.Node) bool {
		call, ok := node.(*ast.CallExpr)
		if !ok {
			return true
		}
		if cJSON, ok := isSelector(call, "c", "JSON"); ok {
			jsonCalls = append(jsonCalls, cJSON)
			if len(cJSON.Args) > 0 {
				if status, ok := cJSON.Args[0].(*ast.SelectorExpr); ok {
					if pkg, ok := status.X.(*ast.Ident); ok && pkg.Name == "http" && status.Sel.Name == "StatusCreated" {
						statusCreatedCalls++
					}
				}
			}
		}

		txCall, ok := isSelector(call, "db", "Transaction")
		if !ok || len(txCall.Args) != 1 {
			return true
		}
		lit, ok := txCall.Args[0].(*ast.FuncLit)
		if !ok {
			return true
		}
		var wrapsMirror, wrapsMerchantInsert bool
		ast.Inspect(lit.Body, func(inner ast.Node) bool {
			txCall, ok := isSelector(inner, "tx", "Model")
			if ok {
				if len(txCall.Args) == 1 {
					if unary, ok := txCall.Args[0].(*ast.UnaryExpr); ok {
						if composite, ok := unary.X.(*ast.CompositeLit); ok {
							if selector, ok := composite.Type.(*ast.SelectorExpr); ok && selector.Sel.Name == "User" {
								wrapsMirror = true
							}
						}
					}
				}
				return true
			}
			createCall, ok := isSelector(inner, "tx", "Create")
			if ok && len(createCall.Args) == 1 {
				if unary, ok := createCall.Args[0].(*ast.UnaryExpr); ok {
					if ident, ok := unary.X.(*ast.Ident); ok && ident.Name == "merchant" {
						wrapsMerchantInsert = true
					}
				}
			}
			return true
		})
		if wrapsMirror && wrapsMerchantInsert {
			txWraps = 1
		}
		return true
	})

	successLast := 0
	if len(jsonCalls) > 0 && statusCreatedCalls == 1 {
		last := jsonCalls[len(jsonCalls)-1]
		if len(last.Args) > 0 {
			if status, ok := last.Args[0].(*ast.SelectorExpr); ok {
				if pkg, ok := status.X.(*ast.Ident); ok && pkg.Name == "http" && status.Sel.Name == "StatusCreated" {
					successLast = 1
				}
			}
		}
	}

	t.Logf("#3318 STRUCT_TX_WRAPS_LOCAL_WRITES=%d", txWraps)
	t.Logf("#3318 STRUCT_SUCCESS_LAST=%d", successLast)

	assert.Equal(t, 1, txWraps, "本地写单元必须在一个 db.Transaction 内同时写 users 镜像与 merchants 行")
	assert.Equal(t, 1, statusCreatedCalls, "成功响应（201）必须恰一处")
	assert.Equal(t, 1, successLast, "成功响应必须是函数内最后一处响应（失败出口不得在其之后）")
}
