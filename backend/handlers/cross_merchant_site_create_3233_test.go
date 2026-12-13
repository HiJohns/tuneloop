package handlers

// #3233 R10 —— 建网点负责人绑定（POST /api/merchant/sites）的跨商户守卫（W6）。
//
// 两组子场景：
//  1. 拒绝面：manager_id 指向在商户 B 已有 active 身份的账号 → 409/40904，
//     sites 0 行、site_members 0 行、IAM 组织 0 次创建（守卫必须早于
//     CreateOrganization，否则留下孤儿组织）、审计 1 行；
//  2. 正例对照（防过度拦截）：manager_id 指向仅属商户 A 的账号 → 201，
//     新绑定 site_members 1 行、IAM 组织 1 次创建。
//
// 所有观测值先 `#3233 NAME=<int>` 输出再断言（require 提前中止不得吞掉 token），
// 行数/调用次数由测试显式计算（前后计数差、stub 计数器），不写死 0。

import (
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
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func TestCrossMerchant3233SiteCreate(t *testing.T) {
	gin.SetMode(gin.TestMode)
	testfixtures.SetupTestDB(t)
	db := testfixtures.GetTestDB(t)
	orgA, orgB, _, _ := seedCrossMerchantFixture3233(t)

	// 商户 B 已有身份的目标账号 U：manager_id 指向它必须被拒绝。
	uid := uuid.NewString()
	seedUser3139(t, uid, orgA, orgA, "qa3233-sitecreate")
	siteB := uuid.NewString()
	seedSite3139(t, siteB, orgB, uuid.NewString(), "normal")
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: orgB, SiteID: siteB, UserID: uid, Role: "site_member", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: uuid.NewString(), UserID: uid, Role: "merchant_staff", Status: "active",
	}).Error)

	// 同商户正例对照：U2 只在商户 A 有身份（不得被过度拦截）。
	uid2 := uuid.NewString()
	seedUser3139(t, uid2, orgA, orgA, "qa3233-sitecreate-ok")
	siteA := uuid.NewString()
	seedSite3139(t, siteA, orgA, uuid.NewString(), "normal")
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: orgA, SiteID: siteA, UserID: uid2, Role: "site_member", Status: "active",
	}).Error)

	// IAM stub：只计数组织创建（守卫必须在 CreateOrganization 之前）。
	var mu sync.Mutex
	orgCreateCalls := 0
	iam := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/auth/token"):
			writeJSON3139(w, map[string]interface{}{"access_token": "t3233", "expires_in": 3600, "token_type": "Bearer"})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			mu.Lock()
			orgCreateCalls++
			mu.Unlock()
			writeJSON3139(w, map[string]interface{}{"org_id": uuid.NewString()})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/namespaces/"):
			writeJSON3139(w, map[string]interface{}{"id": uuid.NewString()})
		default:
			writeJSON3139(w, map[string]interface{}{"code": 20000, "message": "success"})
		}
	}))
	t.Cleanup(iam.Close)
	services.SetIAMInternalURLForTesting(iam.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	actor := testutil.TestActor{TenantID: orgA, OrgID: orgA, UserID: uuid.NewString(), Role: "OWNER", SysPerm: -1, CusPerm: -1}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/api/merchant/sites", NewSiteHandler().CreateSite)

	// 1) 拒绝面：跨商户负责人。
	sitesBefore := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersBefore := countRows3233(t, "site_members", "user_id = ?", uid)

	resp := postJSON3139(t, r, "/api/merchant/sites", `{"name":"跨商户网点-3233","manager_id":"`+uid+`"}`)

	sitesAfter := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersAfter := countRows3233(t, "site_members", "user_id = ?", uid)
	mu.Lock()
	orgsRejected := orgCreateCalls
	mu.Unlock()
	audits := auditCount3233(t, uid)

	tok3233(t, "XC_SITE_CREATE_STATUS", resp.status)
	tok3233(t, "XC_SITE_CREATE_CODE", resp.code)
	tok3233(t, "XC_SITE_CREATE_SITES", int(sitesAfter-sitesBefore))
	tok3233(t, "XC_SITE_CREATE_MEMBERS", int(membersAfter-membersBefore))
	tok3233(t, "XC_SITE_CREATE_ORGS", orgsRejected)
	tok3233(t, "XC_SITE_CREATE_AUDIT", int(audits))

	require.Equal(t, http.StatusConflict, resp.status, resp.raw)
	assert.Equal(t, 40904, resp.code, resp.raw)
	assert.EqualValues(t, 0, sitesAfter-sitesBefore, "命中时不得落 sites 行：%s", resp.raw)
	assert.EqualValues(t, 0, membersAfter-membersBefore, "命中时不得落 site_members 行：%s", resp.raw)
	assert.Equal(t, 0, orgsRejected, "守卫必须早于 IAM CreateOrganization（否则留下孤儿组织）")
	assert.EqualValues(t, 1, audits, "命中必须写审计行")

	// 2) 正例对照：同商户负责人仍能建网点并绑定。
	okMembersBefore := countRows3233(t, "site_members", "user_id = ?", uid2)
	okResp := postJSON3139(t, r, "/api/merchant/sites", `{"name":"同商户网点-3233","manager_id":"`+uid2+`"}`)
	okMembersAfter := countRows3233(t, "site_members", "user_id = ?", uid2)
	mu.Lock()
	okOrgs := orgCreateCalls - orgsRejected
	mu.Unlock()

	tok3233(t, "XC_SITE_CREATE_OK_STATUS", okResp.status)
	tok3233(t, "XC_SITE_CREATE_OK_MEMBERS", int(okMembersAfter-okMembersBefore))
	tok3233(t, "XC_SITE_CREATE_OK_ORGS", okOrgs)

	require.Equal(t, http.StatusCreated, okResp.status, okResp.raw)
	assert.EqualValues(t, 1, okMembersAfter-okMembersBefore, "同商户负责人必须仍被绑定为 site_members：%s", okResp.raw)
	assert.Equal(t, 1, okOrgs, "同商户建网点必须仍创建 IAM 组织：%s", okResp.raw)
}
