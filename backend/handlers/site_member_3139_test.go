package handlers

// #3139 — 网点 / 中转网点成员创建的两类同类缺陷（#3136 明确排除的路径）：
//   SD1 网点入口「全部失败」仍 201/20100 + data.bind_errors（静默部分成功，红线）
//   SD2 中转入口「全部失败」仍 200/20000 + data.bind_errors（同上）
//   SD3 网点跨租户闸门用单值比较（users.tenant_id != JWT tid），把商户锚用户
//       （商户 org / 平台租户）判成跨商户 → 误 409/40911
//
// 每个观测值先用 `#3139 NAME=<int>` 输出（证据 runner 抓取），再 require：
// 这样「修前红样」（-overlay 换回旧 handler）也能取到旧行为取值。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// site3139NilUUID 是「零/空锚」在 uuid 列上的可落库形态（users.tenant_id 为 not null uuid）。
const site3139NilUUID = "00000000-0000-0000-0000-000000000000"

// allBindsOK3139 表示 bind 永不失败。
const allBindsOK3139 = -1

// iam3139 是可编排的最小 IAM stub：bind 前 bindOKBudget 次成功，之后 500。
type iam3139 struct {
	mu sync.Mutex

	users        []services.User
	bindOKBudget int
	bindTouched  int
	bindPaths    []string
	createCalls  int
	writeCalls   int
}

func writeJSON3139(w http.ResponseWriter, payload interface{}) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(payload)
}

func newIAM3139(t *testing.T, bindOKBudget int) *iam3139 {
	t.Helper()
	stub := &iam3139{bindOKBudget: bindOKBudget}
	mux := http.NewServeMux()

	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON3139(w, map[string]interface{}{"access_token": "t3139", "expires_in": 3600, "token_type": "Bearer"})
	})

	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodGet:
			// CreateOrGetUser 的冲突预检：本单夹具全部走 user_ids，不会建号。
			writeJSON3139(w, map[string]interface{}{"users": []services.User{}, "page": 1, "page_size": 20})
		case http.MethodPost:
			stub.mu.Lock()
			stub.createCalls++
			stub.mu.Unlock()
			var req services.CreateUserRequest
			_ = json.NewDecoder(r.Body).Decode(&req)
			id := uuid.NewString()
			writeJSON3139(w, map[string]interface{}{"user_id": id, "status": "active"})
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
	})

	// AssignRoleTemplateToUserWithToken → POST /api/v1/users/{id}/roles
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		stub.mu.Lock()
		stub.writeCalls++
		stub.mu.Unlock()
		writeJSON3139(w, map[string]interface{}{"code": 20000, "message": "success"})
	})

	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut && strings.HasSuffix(r.URL.Path, "/bind") {
			stub.mu.Lock()
			stub.writeCalls++
			stub.bindPaths = append(stub.bindPaths, r.URL.Path)
			stub.bindTouched++
			touched := stub.bindTouched
			budget := stub.bindOKBudget
			stub.mu.Unlock()
			if budget == allBindsOK3139 || touched <= budget {
				writeJSON3139(w, map[string]interface{}{"code": 20000, "message": "success"})
				return
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = w.Write([]byte(`{"error":"upstream bind failure"}`))
			return
		}
		writeJSON3139(w, map[string]interface{}{"code": 20000, "message": "success"})
	})

	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "/role-templates") {
			writeJSON3139(w, []map[string]interface{}{
				{"id": uuid.NewString(), "code": "site_member"},
				{"id": uuid.NewString(), "code": "site_admin"},
				{"id": uuid.NewString(), "code": "staff"},
			})
			return
		}
		writeJSON3139(w, map[string]interface{}{"id": uuid.NewString()})
	})

	mux.HandleFunc("/api/v1/perm-version/increment", func(w http.ResponseWriter, r *http.Request) {
		writeJSON3139(w, map[string]interface{}{"code": 20000})
	})

	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return stub
}

func (s *iam3139) bindCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.bindPaths)
}

// tok3139 输出一行 runner 可 grep 的观测值。
func tok3139(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3139 %s=%d", name, value)
}

type resp3139 struct {
	status int
	code   int
	body   map[string]interface{}
	raw    string
}

func decodeResp3139(w *httptest.ResponseRecorder) resp3139 {
	out := resp3139{status: w.Code, raw: w.Body.String()}
	_ = json.Unmarshal(w.Body.Bytes(), &out.body)
	if v, ok := out.body["code"].(float64); ok {
		out.code = int(v)
	}
	return out
}

// router3139 复刻 backend/main.go 的生产挂载形态：网点端点带 ExplicitTenantScope
// （关闭自动 tenant 过滤，否则 GORM 会把其它租户的 users 行隐藏起来、闸门被掩盖）。
func router3139(t *testing.T, actor testutil.TestActor) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(middleware.ExplicitTenantScope())
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	siteMemberHandler := NewSiteMemberHandler()
	r.POST("/sites/:id/members", siteMemberHandler.AddMember)
	r.POST("/admin/transit-sites/:id/members", AddTransitSiteMember)
	return r
}

func postJSON3139(t *testing.T, r *gin.Engine, path, body string) resp3139 {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return decodeResp3139(w)
}

func siteMembers3139(t *testing.T, siteID string) int64 {
	t.Helper()
	var n int64
	db := testfixtures.GetTestDB(t)
	require.NoError(t, db.Model(&models.SiteMember{}).Where("site_id = ?", siteID).Count(&n).Error)
	return n
}

func msgCJK3139(v interface{}) int {
	msg, _ := v.(string)
	for _, r := range msg {
		if r >= 0x4e00 && r <= 0x9fff {
			return 1
		}
	}
	return 0
}

func hasField3139(body map[string]interface{}, path ...string) int {
	var cur interface{} = body
	for _, key := range path {
		m, ok := cur.(map[string]interface{})
		if !ok {
			return 0
		}
		cur, ok = m[key]
		if !ok {
			return 0
		}
	}
	return 1
}

func listLen3139(body map[string]interface{}, path ...string) int {
	var cur interface{} = body
	for _, key := range path {
		m, ok := cur.(map[string]interface{})
		if !ok {
			return 0
		}
		cur = m[key]
	}
	list, _ := cur.([]interface{})
	return len(list)
}

func seedSite3139(t *testing.T, siteID, tenantID, orgID, siteType string) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	testfixtures.SeedTenantFK(t, db, tenantID, orgID)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID,
		Name: "QA-3139-" + siteID[:8], Type: siteType, Status: "active",
	}).Error)
}

func seedUser3139(t *testing.T, userID, tenantID, orgID, username string) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	testfixtures.SeedTenantFK(t, db, tenantID, orgID)
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: orgID,
		Username: username, Name: "QA 3139 " + username, Email: username + "@example.test",
		Role: "site_member", Status: "active",
	}).Error)
}

func seedMerchant3139(t *testing.T, merchantID, tenantID, orgID, name string) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	testfixtures.SeedTenantFK(t, db, tenantID, orgID)
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, Code: testfixtures.UniqueCode("M"),
		TenantID: tenantID, OrgID: orgID, Name: name,
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: site3139NilUUID,
	}).Error)
}

// TestSiteAddMemberAllFail3139 covers SD1: an all-failed batch must answer
// 502/50000 in the fixed Chinese wording with no `data` envelope the caller
// could mistake for partial success; a partially successful batch keeps the
// 201/20100 + bind_errors contract the PC client already consumes.
func TestSiteAddMemberAllFail3139(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	shared, siteOrg, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()

	siteID := uuid.NewString()
	seedSite3139(t, siteID, shared, siteOrg, "normal")
	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}
	_ = db

	// (a) 单用户、bind 全失败 → 502/50000 + 中文 + 无 bind_errors + 0 行。
	newIAM3139(t, 0)
	failUser := uuid.NewString()
	seedUser3139(t, failUser, shared, siteOrg, "qa3139-fail")
	respAllFail := postJSON3139(t, router3139(t, actor), "/sites/"+siteID+"/members",
		`{"user_ids":[{"user_id":"`+failUser+`","role":"site_member"}]}`)
	tok3139(t, "ALLFAIL_SITE_STATUS", respAllFail.status)
	tok3139(t, "ALLFAIL_SITE_CODE", respAllFail.code)
	tok3139(t, "ALLFAIL_SITE_MSG_CJK", msgCJK3139(respAllFail.body["message"]))
	tok3139(t, "ALLFAIL_SITE_BIND_ERRORS_FIELD", hasField3139(respAllFail.body, "data", "bind_errors"))
	tok3139(t, "ALLFAIL_SITE_MEMBERS", int(siteMembers3139(t, siteID)))

	// (b) 两用户、第一个 bind 成功第二个失败 → 201/20100 + directly_added=1 + bind_errors=1 + 1 行。
	partialSiteID := uuid.NewString()
	seedSite3139(t, partialSiteID, shared, siteOrg, "normal")
	newIAM3139(t, 1)
	okUser, boomUser := uuid.NewString(), uuid.NewString()
	seedUser3139(t, okUser, shared, siteOrg, "qa3139-ok")
	seedUser3139(t, boomUser, shared, siteOrg, "qa3139-boom")
	respPartial := postJSON3139(t, router3139(t, actor), "/sites/"+partialSiteID+"/members",
		`{"user_ids":[{"user_id":"`+okUser+`","role":"site_member"},{"user_id":"`+boomUser+`","role":"site_member"}]}`)
	tok3139(t, "PARTIAL_SITE_STATUS", respPartial.status)
	tok3139(t, "PARTIAL_SITE_DIRECT", listLen3139(respPartial.body, "data", "directly_added"))
	tok3139(t, "PARTIAL_SITE_BIND_ERRORS", listLen3139(respPartial.body, "data", "bind_errors"))
	tok3139(t, "PARTIAL_SITE_MEMBERS", int(siteMembers3139(t, partialSiteID)))

	require.Equal(t, http.StatusBadGateway, respAllFail.status, respAllFail.raw)
	assert.Equal(t, 50000, respAllFail.code, respAllFail.raw)
	assert.Equal(t, 1, msgCJK3139(respAllFail.body["message"]), "全失败文案必须是中文：%s", respAllFail.raw)
	assert.Equal(t, 0, hasField3139(respAllFail.body, "data", "bind_errors"),
		"全失败不得下发 data.bind_errors（调用方会按部分成功处理）：%s", respAllFail.raw)
	assert.EqualValues(t, 0, siteMembers3139(t, siteID))

	require.Equal(t, http.StatusCreated, respPartial.status, respPartial.raw)
	assert.Equal(t, 20100, respPartial.code, respPartial.raw)
	assert.Equal(t, 1, listLen3139(respPartial.body, "data", "directly_added"), respPartial.raw)
	assert.Equal(t, 1, listLen3139(respPartial.body, "data", "bind_errors"), respPartial.raw)
	assert.EqualValues(t, 1, siteMembers3139(t, partialSiteID))
}

// TestTransitAddMemberAllFail3139 covers SD2: the transit entry must not answer
// 200/20000 when every bind failed (its success code stays 200/20000).
func TestTransitAddMemberAllFail3139(t *testing.T) {
	testfixtures.SetupTestDB(t)
	platform, branchOrg := uuid.NewString(), uuid.NewString()

	siteID := uuid.NewString()
	seedSite3139(t, siteID, platform, branchOrg, "transit")
	newIAM3139(t, 0)
	uid := uuid.NewString()
	seedUser3139(t, uid, platform, branchOrg, "qa3139-transit")

	actor := testutil.TestActor{TenantID: platform, OrgID: branchOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}
	resp := postJSON3139(t, router3139(t, actor), "/admin/transit-sites/"+siteID+"/members",
		`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)

	tok3139(t, "ALLFAIL_TRANSIT_STATUS", resp.status)
	tok3139(t, "ALLFAIL_TRANSIT_CODE", resp.code)
	tok3139(t, "ALLFAIL_TRANSIT_MSG_CJK", msgCJK3139(resp.body["message"]))
	tok3139(t, "ALLFAIL_TRANSIT_DATA_FIELD", hasField3139(resp.body, "data"))
	tok3139(t, "ALLFAIL_TRANSIT_MEMBERS", int(siteMembers3139(t, siteID)))

	require.Equal(t, http.StatusBadGateway, resp.status, resp.raw)
	assert.Equal(t, 50000, resp.code, resp.raw)
	assert.Equal(t, 1, msgCJK3139(resp.body["message"]), "全失败文案必须是中文：%s", resp.raw)
	assert.Equal(t, 0, hasField3139(resp.body, "data"), "全失败响应不得带 data：%s", resp.raw)
	assert.EqualValues(t, 0, siteMembers3139(t, siteID))
}

// TestSiteAddMemberScope3139 covers SD3 with the five anchor fixtures of the
// Accepted Plan (platform-tenant anchor / legacy platform site / cross merchant
// / zero anchor / ambiguous merchant resolution).
func TestSiteAddMemberScope3139(t *testing.T) {
	// (a) 普通网点（tenant = 商户 org）+ 平台租户锚用户（中转域缓存）→ 放行。
	t.Run("platform_tenant_user", func(t *testing.T) {
		testfixtures.SetupTestDB(t)
		merchantOrg, platform, siteOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
		siteID, merchantID := uuid.NewString(), uuid.NewString()
		seedMerchant3139(t, merchantID, platform, merchantOrg, "QA-3139-Anchor")
		seedSite3139(t, siteID, merchantOrg, siteOrg, "normal")
		newIAM3139(t, allBindsOK3139)
		uid := uuid.NewString()
		seedUser3139(t, uid, platform, platform, "qa3139-platform")

		actor := testutil.TestActor{TenantID: merchantOrg, OrgID: merchantOrg, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1}
		resp := postJSON3139(t, router3139(t, actor), "/sites/"+siteID+"/members",
			`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)
		tok3139(t, "PLATFORM_USER_STATUS", resp.status)
		tok3139(t, "PLATFORM_USER_CODE", resp.code)
		tok3139(t, "PLATFORM_USER_MEMBERS", int(siteMembers3139(t, siteID)))

		require.Equal(t, http.StatusCreated, resp.status, resp.raw)
		assert.Equal(t, 20100, resp.code, resp.raw)
		assert.EqualValues(t, 1, siteMembers3139(t, siteID))
	})

	// (b) 存量平台租户网点 + 商户 org 锚用户（商户直属成员）→ 放行。
	t.Run("legacy_platform_site", func(t *testing.T) {
		testfixtures.SetupTestDB(t)
		merchantOrg, platform, siteOrg, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()
		siteID, merchantID := uuid.NewString(), uuid.NewString()
		seedMerchant3139(t, merchantID, platform, merchantOrg, "QA-3139-Legacy")
		seedSite3139(t, siteID, platform, siteOrg, "normal")
		newIAM3139(t, allBindsOK3139)
		uid := uuid.NewString()
		seedUser3139(t, uid, merchantOrg, merchantOrg, "qa3139-merchant-anchor")

		actor := testutil.TestActor{TenantID: platform, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}
		resp := postJSON3139(t, router3139(t, actor), "/sites/"+siteID+"/members",
			`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)
		tok3139(t, "LEGACY_SITE_STATUS", resp.status)
		tok3139(t, "LEGACY_SITE_CODE", resp.code)
		tok3139(t, "LEGACY_SITE_MEMBERS", int(siteMembers3139(t, siteID)))

		require.Equal(t, http.StatusCreated, resp.status, resp.raw)
		assert.Equal(t, 20100, resp.code, resp.raw)
		assert.EqualValues(t, 1, siteMembers3139(t, siteID))
	})

	// (c) 另一商户 org 锚用户 → 仍 409/40911 + need_invite，且不得触达 IAM bind。
	t.Run("cross_merchant", func(t *testing.T) {
		testfixtures.SetupTestDB(t)
		merchantOrg, platform, siteOrg, otherOrg := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()
		siteID, merchantID := uuid.NewString(), uuid.NewString()
		seedMerchant3139(t, merchantID, platform, merchantOrg, "QA-3139-Cross")
		seedSite3139(t, siteID, merchantOrg, siteOrg, "normal")
		stub := newIAM3139(t, allBindsOK3139)
		uid := uuid.NewString()
		seedUser3139(t, uid, otherOrg, otherOrg, "qa3139-other")

		actor := testutil.TestActor{TenantID: merchantOrg, OrgID: merchantOrg, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1}
		resp := postJSON3139(t, router3139(t, actor), "/sites/"+siteID+"/members",
			`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)
		needInvite := 0
		if data, ok := resp.body["data"].(map[string]interface{}); ok {
			if v, ok := data["need_invite"].(bool); ok && v {
				needInvite = 1
			}
		}
		tok3139(t, "CROSS_MERCHANT_STATUS", resp.status)
		tok3139(t, "CROSS_MERCHANT_CODE", resp.code)
		tok3139(t, "CROSS_MERCHANT_NEED_INVITE", needInvite)
		tok3139(t, "CROSS_MERCHANT_MEMBERS", int(siteMembers3139(t, siteID)))
		tok3139(t, "CROSS_MERCHANT_IAM_BINDS", stub.bindCount())

		require.Equal(t, http.StatusConflict, resp.status, resp.raw)
		assert.Equal(t, 40911, resp.code, resp.raw)
		assert.Equal(t, 1, needInvite, resp.raw)
		assert.EqualValues(t, 0, siteMembers3139(t, siteID))
		assert.Equal(t, 0, stub.bindCount(), "跨商户拦截必须发生在 IAM bind 之前")
	})

	// (d) 零锚用户 → 恒拦截（uuid 列上「空锚」的可落库形态；空串无法写入 uuid 列，
	// 故此处只做 HTTP 级负例）。
	t.Run("zero_anchor", func(t *testing.T) {
		testfixtures.SetupTestDB(t)
		merchantOrg, platform, siteOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
		siteID, merchantID := uuid.NewString(), uuid.NewString()
		seedMerchant3139(t, merchantID, platform, merchantOrg, "QA-3139-Zero")
		seedSite3139(t, siteID, merchantOrg, siteOrg, "normal")
		newIAM3139(t, allBindsOK3139)
		uid := uuid.NewString()
		seedUser3139(t, uid, site3139NilUUID, site3139NilUUID, "qa3139-zero")

		actor := testutil.TestActor{TenantID: merchantOrg, OrgID: merchantOrg, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1}
		resp := postJSON3139(t, router3139(t, actor), "/sites/"+siteID+"/members",
			`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)
		tok3139(t, "EMPTY_TENANT_STATUS", resp.status)
		tok3139(t, "EMPTY_TENANT_CODE", resp.code)

		require.Equal(t, http.StatusConflict, resp.status, resp.raw)
		assert.Equal(t, 40911, resp.code, resp.raw)
	})

	// (e) 共享租户下 ≥2 商户（解析歧义）→ fail-closed（409，不得猜一个商户放行）。
	t.Run("ambiguous_merchant", func(t *testing.T) {
		testfixtures.SetupTestDB(t)
		platform, siteOrg, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
		merchantAOrg, merchantBOrg := uuid.NewString(), uuid.NewString()
		siteID := uuid.NewString()
		seedMerchant3139(t, uuid.NewString(), platform, merchantAOrg, "QA-3139-Ambig-A")
		seedMerchant3139(t, uuid.NewString(), platform, merchantBOrg, "QA-3139-Ambig-B")
		seedSite3139(t, siteID, platform, siteOrg, "normal")
		newIAM3139(t, allBindsOK3139)
		uid := uuid.NewString()
		seedUser3139(t, uid, merchantAOrg, merchantAOrg, "qa3139-ambiguous")

		actor := testutil.TestActor{TenantID: platform, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}
		resp := postJSON3139(t, router3139(t, actor), "/sites/"+siteID+"/members",
			`{"user_ids":[{"user_id":"`+uid+`","role":"site_member"}]}`)
		tok3139(t, "AMBIGUOUS_TENANT_STATUS", resp.status)

		require.Equal(t, http.StatusConflict, resp.status, resp.raw)
	})
}
