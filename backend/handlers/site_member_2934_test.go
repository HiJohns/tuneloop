package handlers

// #2934 R2：网点管理员 / 商户管理员 × 直建端点的角色矩阵 + 网点成员 P1/P3 门控回归。
//
// 矩阵（6 例，与 Accepted Plan 的 R2 行一一对应）：
//   1. site_admin  + POST /users                       → 403（角色守卫，0 次 IAM 建号）
//   2. site_admin  + POST /admin/bulk-import/accounts  → 403（无文件也必须先拒）
//   3. site_admin  + POST /sites/:id/invites/send      → 403（O-06：网点不可直发邀请）
//   4. site_admin  + POST /sites/:id/members{new_users} → 403 + 40311 + need_apply（既有 P3 门控保持不变）
//   5. site_admin  + POST /sites/:id/members{user_ids}  → 2xx（P1：本商户已有成员可直接绑定）
//   6. merchant_admin + POST /users{merchant_direct}    → 200（守卫不得误拒正向路径）
//
// 输出 token（供 scripts/verify-2934.sh r2 断言）：
//   CASE_SA_USERS_HTTP=403 CASE_SA_USERS_CREATES=0 CASE_SA_BULK_HTTP=403
//   CASE_SA_INVITE_SEND_HTTP=403 CASE_SA_MEMBERS_NEW_USERS=40311
//   CASE_SA_MEMBERS_P1_HTTP=201 CASE_MA_USERS_HTTP=200
//   MATRIX_CASES=6 MATRIX_FAIL=0

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// bindCall2934 记录一次组织绑定调用（断言 bind 目标组织）。
type bindCall2934 struct {
	OrgID  string
	UserID string
}

// iamFake2934 是 #2934 矩阵所需的最小 IAM 契约（在 #2766 fake 之上补齐
// 「组织祖先链 / 用户组织关系 / 角色模板 / 绑定」——即 P1 判定与 bind 依赖的调用）。
type iamFake2934 struct {
	mu      sync.Mutex
	creates int
	binds   []bindCall2934

	// 组织图：siteOrg → merchantOrg → namespaceOrg(is_primary)。P1 判定的祖先链
	// 因此恰好等于 {siteOrg, merchantOrg}。
	siteOrg      string
	merchantOrg  string
	namespaceOrg string
	// memberOrgs：GET /users/{id} 返回的 active 组织关系（P1 = 含 merchantOrg）。
	memberOrgs map[string][]string
}

func (f *iamFake2934) createCalls() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.creates
}

func (f *iamFake2934) serve(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2934", "expires_in": 7200, "token_type": "Bearer"})
	})

	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet { // CreateOrGetUser 冲突预检
			writeJSON(w, map[string]interface{}{"data": []interface{}{}})
			return
		}
		f.mu.Lock()
		f.creates++
		f.mu.Unlock()
		newID := uuid.NewString()
		// CreateUser 读 data.user_id；CreateOrGetUser 读顶层 user_id——两者同时提供。
		writeJSON(w, map[string]interface{}{
			"user_id": newID,
			"status":  "active",
			"data":    map[string]interface{}{"user_id": newID, "status": "active"},
		})
	})

	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		// /api/v1/users/{id} → parts = [api, v1, users, id]
		userID := ""
		if len(parts) >= 4 {
			userID = parts[3]
		}
		switch {
		case r.Method == http.MethodDelete && strings.HasSuffix(r.URL.Path, "/purge"):
			writeJSON(w, map[string]interface{}{"code": 20000})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/roles"):
			writeJSON(w, map[string]interface{}{"code": 20000})
		case r.Method == http.MethodGet:
			f.mu.Lock()
			orgs := f.memberOrgs[userID]
			f.mu.Unlock()
			items := make([]map[string]interface{}, 0, len(orgs))
			for _, org := range orgs {
				items = append(items, map[string]interface{}{"id": org, "is_active": true})
			}
			writeJSON(w, map[string]interface{}{
				"id": userID, "status": "active", "organizations": items,
			})
		default:
			writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"user_id": userID}})
		}
	})

	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut && strings.HasSuffix(r.URL.Path, "/bind") {
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/v1/organizations/"), "/")
			orgID, uid := "", ""
			if len(parts) > 0 {
				orgID = parts[0]
			}
			if len(parts) >= 3 {
				uid = parts[2]
			}
			f.mu.Lock()
			f.binds = append(f.binds, bindCall2934{OrgID: orgID, UserID: uid})
			f.mu.Unlock()
			writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
			return
		}
		// GET /organizations/{id}：祖先链（is_primary 为终止条件）
		orgID := strings.Trim(strings.TrimPrefix(r.URL.Path, "/api/v1/organizations/"), "/")
		switch orgID {
		case f.siteOrg:
			writeJSON(w, map[string]interface{}{"id": f.siteOrg, "parent_id": f.merchantOrg, "is_primary": false})
		case f.merchantOrg:
			writeJSON(w, map[string]interface{}{"id": f.merchantOrg, "parent_id": f.namespaceOrg, "is_primary": false})
		case f.namespaceOrg:
			writeJSON(w, map[string]interface{}{"id": f.namespaceOrg, "is_primary": true})
		default:
			writeJSON(w, map[string]interface{}{"id": orgID, "is_primary": false})
		}
	})

	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{
				{"id": "rt-2934-site-member", "code": "site_member"},
				{"id": "rt-2934-site-admin", "code": "site_admin"},
				{"id": "rt-2934-merchant-staff", "code": "merchant_staff"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-2934", "organizations": []interface{}{}})
	})

	mux.HandleFunc("/api/v1/perm-version/increment", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})

	return httptest.NewServer(mux)
}

// scene2934 在 #2766 现场（商户 + 本网点 + 兄弟网点）之上，替换为支持 P1 判定的 fake IAM。
type scene2934 struct {
	*scene2766
	iam2934 *iamFake2934
}

func setupScene2934(t *testing.T) *scene2934 {
	t.Helper()
	fx := setupScene2766(t)
	fake := &iamFake2934{
		siteOrg:      fx.siteOrg,
		merchantOrg:  fx.merchantOrg,
		namespaceOrg: fx.namespaceOrg,
		memberOrgs:   map[string][]string{},
	}
	srv := fake.serve(t)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	return &scene2934{scene2766: fx, iam2934: fake}
}

// router2934 挂载矩阵涉及的四类端点（与 backend/main.go 的路由分组同口径：
// 业务角色门控在 handler 内部，路由层只做 RequireRole/RequireSysPerm）。
func router2934(t *testing.T, fx *scene2934, actor testutil.TestActor) *gin.Engine {
	t.Helper()
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	staffHandler := &UserStaffHandler{}
	bulkHandler := NewBulkImportHandler(nil, nil)
	siteMemberHandler := NewSiteMemberHandler()
	r.POST("/users", staffHandler.CreateUser)
	r.POST("/admin/bulk-import/accounts", bulkHandler.ImportAccounts)
	r.POST("/sites/:id/invites/send", SendStaffInvite)
	r.POST("/sites/:id/members", siteMemberHandler.AddMember)
	return r
}

// postJSON2934 发送 JSON 请求并解析响应（不设置 body 时用于「无文件」路径）。
func postJSON2934(t *testing.T, r *gin.Engine, path string, body interface{}) (int, map[string]interface{}) {
	t.Helper()
	var raw []byte
	if body != nil {
		var err error
		raw, err = json.Marshal(body)
		require.NoError(t, err)
	}
	req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(string(raw)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	resp := map[string]interface{}{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func respBizCode2934(resp map[string]interface{}) int {
	if v, ok := resp["code"].(float64); ok {
		return int(v)
	}
	return 0
}

// TestSiteMember2934_RoleMatrix 是 R2：6 例角色 × 端点矩阵。
func TestSiteMember2934_RoleMatrix(t *testing.T) {
	fx := setupScene2934(t)

	cases := 0
	fails := 0
	check := func(cond bool, format string, args ...interface{}) {
		if !cond {
			fails++
			t.Errorf("MATRIX_CASE_FAIL: "+format, args...)
		}
	}

	// CASE 1：site_admin + POST /users → 403，0 次 IAM 建号。
	cases++
	r := router2934(t, fx, fx.siteAdmin2766())
	code, resp := postJSON2934(t, r, "/users", map[string]interface{}{
		"name": "网点管理员直建", "username": "matrix1_2934", "user_type": "site_staff",
		"site_id": fx.siteID, "auto_generate": true,
	})
	creates := fx.iam2934.createCalls()
	fmt.Printf("CASE_SA_USERS_HTTP=%d\n", code)
	fmt.Printf("CASE_SA_USERS_CODE=%d\n", respBizCode2934(resp))
	fmt.Printf("CASE_SA_USERS_CREATES=%d\n", creates)
	check(code == http.StatusForbidden, "site_admin×POST /users 应 403，实际 %d (%v)", code, resp["message"])
	check(respBizCode2934(resp) == 40301, "site_admin×POST /users 应返回 40301，实际 %d", respBizCode2934(resp))
	check(creates == 0, "site_admin×POST /users 不得创建 IAM 账号，实际 %d", creates)
	check(cjk2766.MatchString(fmt.Sprint(resp["message"])), "403 文案必须是中文，实际 %v", resp["message"])

	// CASE 2：site_admin + 批量导入（不带文件）→ 403（守卫先于文件解析，dry_run 同口径）。
	cases++
	r = router2934(t, fx, fx.siteAdmin2766())
	code, resp = postJSON2934(t, r, "/admin/bulk-import/accounts?dry_run=true", nil)
	fmt.Printf("CASE_SA_BULK_HTTP=%d\n", code)
	check(code == http.StatusForbidden, "site_admin×批量导入 应 403，实际 %d (%v)", code, resp["message"])

	// CASE 3：site_admin + 直发邀请 → 403（O-06）。
	cases++
	r = router2934(t, fx, fx.siteAdmin2766())
	code, resp = postJSON2934(t, r, "/sites/"+fx.siteID+"/invites/send", map[string]interface{}{
		"identifier": "invitee@example.test",
	})
	fmt.Printf("CASE_SA_INVITE_SEND_HTTP=%d\n", code)
	check(code == http.StatusForbidden, "site_admin×invites/send 应 403，实际 %d (%v)", code, resp["message"])

	// CASE 4：site_admin + members{new_users} → 403 + 40311 + need_apply（既有 P3 门控不变）。
	cases++
	r = router2934(t, fx, fx.siteAdmin2766())
	code, resp = postJSON2934(t, r, "/sites/"+fx.siteID+"/members", map[string]interface{}{
		"new_users": []map[string]interface{}{
			{"username": "matrix4_2934", "name": "新成员", "email": "matrix4_2934@example.test"},
		},
	})
	data, _ := resp["data"].(map[string]interface{})
	needApply := false
	if v, ok := data["need_apply"].(bool); ok && v {
		needApply = true
	}
	fmt.Printf("CASE_SA_MEMBERS_NEW_USERS=%d\n", respBizCode2934(resp))
	fmt.Printf("CASE_SA_MEMBERS_NEW_USERS_NEED_APPLY=%d\n", boolToken2766(needApply))
	check(code == http.StatusForbidden, "site_admin×members{new_users} 应 403，实际 %d", code)
	check(respBizCode2934(resp) == 40311, "site_admin×members{new_users} 应为 40311（需申请），实际 %d", respBizCode2934(resp))
	check(needApply, "40311 必须带 data.need_apply=true，实际 resp=%v", resp)

	// CASE 5：site_admin + members{user_ids=本商户成员} → 2xx（P1 直接绑定保持允许）。
	cases++
	memberID := uuid.NewString()
	require.NoError(t, fx.db.Create(&models.User{
		ID: memberID, IAMSub: memberID, TenantID: fx.merchantOrg, OrgID: fx.merchantOrg,
		Username: "matrix5_2934", Name: "本商户成员", Role: "site_member", Status: "active",
	}).Error)
	fx.iam2934.mu.Lock()
	fx.iam2934.memberOrgs[memberID] = []string{fx.merchantOrg}
	fx.iam2934.mu.Unlock()
	r = router2934(t, fx, fx.siteAdmin2766())
	code, resp = postJSON2934(t, r, "/sites/"+fx.siteID+"/members", map[string]interface{}{
		"user_ids": []map[string]interface{}{{"user_id": memberID, "role": "site_member"}},
	})
	fmt.Printf("CASE_SA_MEMBERS_P1_HTTP=%d\n", code)
	check(code == http.StatusCreated || code == http.StatusOK,
		"site_admin×members{P1 user_ids} 应放行（P1，O-04），实际 %d (%v)", code, resp["message"])

	// CASE 6：merchant_admin + POST /users{merchant_direct} → 200（正向路径不得被误拒）。
	cases++
	r = router2934(t, fx, fx.merchantAdmin2766())
	code, resp = postJSON2934(t, r, "/users", map[string]interface{}{
		"name": "商户直属员工2934", "username": "matrix6_2934", "user_type": "merchant_direct",
		"auto_generate": true,
	})
	fmt.Printf("CASE_MA_USERS_HTTP=%d\n", code)
	check(code == http.StatusOK, "merchant_admin×POST /users 应 200，实际 %d (%v)", code, resp["message"])

	fmt.Printf("MATRIX_CASES=%d\n", cases)
	fmt.Printf("MATRIX_FAIL=%d\n", fails)
	require.Equal(t, 6, cases, "矩阵用例数必须为 6")
	require.Zero(t, fails, "矩阵存在失败用例")
}

// TestSiteMember2934_AddMemberGates 覆盖 Accepted Plan §3.2 的第三例：
// 商户管理员 + members{new_users} 仍可直接建号并加入网点（守卫不得误伤）。
func TestSiteMember2934_AddMemberGates(t *testing.T) {
	fx := setupScene2934(t)
	r := router2934(t, fx, fx.merchantAdmin2766())

	code, resp := postJSON2934(t, r, "/sites/"+fx.siteID+"/members", map[string]interface{}{
		"new_users": []map[string]interface{}{
			{
				"username": "gates2934", "name": "商户建网点成员",
				"email": "gates2934@example.test", "auto_generate": true,
			},
		},
	})
	fmt.Printf("GATE_MA_NEW_USERS_HTTP=%d\n", code)
	require.Equal(t, http.StatusCreated, code, "商户管理员×members{new_users} 应 201，resp=%v", resp)
	require.EqualValues(t, 20100, respBizCode2934(resp), "业务码必须为 20100")

	data, _ := resp["data"].(map[string]interface{})
	added, _ := data["directly_added"].([]interface{})
	require.Len(t, added, 1, "必须真的加入 1 名成员（不是「201 但 bind 失败」）：%v", data)
	require.NotContains(t, data, "bind_errors", "正向路径不得出现 bind_errors：%v", data)
}
