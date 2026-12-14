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

	// 漂移夹具（post-IAM 兜底）：U3 在商户 B 有 active 身份，但本地 users 行的
	// 邮箱与请求的 manager_email 不一致（缓存漂移/本地查找未命中）；IAM 会按
	// admin_info 复用该账号并返回 admin_id=U3。
	uid3 := uuid.NewString()
	seedUser3139(t, uid3, orgB, orgB, "qa3233-drift-local")
	siteB3 := uuid.NewString()
	seedSite3139(t, siteB3, orgB, uuid.NewString(), "normal")
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: uuid.NewString(), UserID: uid3, Role: "merchant_staff", Status: "active",
	}).Error)

	// IAM stub：计数组织创建/补偿删除；按 admin_info.email 模拟 IAM 复用既有账号
	// 返回 admin_id（与 beaconiam CreateOrg 的 username/email 复用口径同形）。
	var mu sync.Mutex
	orgCreateCalls := 0
	orgDeleteCalls := 0
	iam := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/auth/token"):
			writeJSON3139(w, map[string]interface{}{"access_token": "t3233", "expires_in": 3600, "token_type": "Bearer"})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			var createReq struct {
				AdminInfo *struct {
					Email string `json:"email"`
				} `json:"admin_info"`
			}
			_ = json.NewDecoder(r.Body).Decode(&createReq)
			resp := map[string]interface{}{"org_id": uuid.NewString()}
			if createReq.AdminInfo != nil {
				switch createReq.AdminInfo.Email {
				case "qa3233-sitecreate-ok@example.test":
					resp["admin_id"] = uid2
				case "drifted-manager-3233@example.test":
					resp["admin_id"] = uid3
				}
			}
			mu.Lock()
			orgCreateCalls++
			mu.Unlock()
			writeJSON3139(w, resp)
		case r.Method == http.MethodDelete && strings.Contains(r.URL.Path, "/organizations/"):
			mu.Lock()
			orgDeleteCalls++
			mu.Unlock()
			writeJSON3139(w, map[string]interface{}{"code": 20000, "message": "deleted"})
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

	// 3) 拒绝面（Bug 1）：不传 manager_id，改传 manager_name/manager_username/
	//    manager_email；本地账号 U 在商户 B 有 active 身份 → 必须在 IAM 之前 409。
	mu.Lock()
	orgsBeforeName := orgCreateCalls
	mu.Unlock()
	auditsBeforeName := auditCount3233(t, uid)
	sitesBeforeName := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersBeforeName := countRows3233(t, "site_members", "user_id = ?", uid)

	nameResp := postJSON3139(t, r, "/api/merchant/sites",
		`{"name":"跨商户网点-3233-name","manager_name":"QA 3139 qa3233-sitecreate",`+
			`"manager_username":"qa3233-sitecreate","manager_email":"qa3233-sitecreate@example.test"}`)

	mu.Lock()
	nameOrgs := orgCreateCalls - orgsBeforeName
	mu.Unlock()
	sitesAfterName := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersAfterName := countRows3233(t, "site_members", "user_id = ?", uid)
	auditsAfterName := auditCount3233(t, uid)

	tok3233(t, "XC_SITE_CREATE_NAME_STATUS", nameResp.status)
	tok3233(t, "XC_SITE_CREATE_NAME_CODE", nameResp.code)
	tok3233(t, "XC_SITE_CREATE_NAME_SITES", int(sitesAfterName-sitesBeforeName))
	tok3233(t, "XC_SITE_CREATE_NAME_MEMBERS", int(membersAfterName-membersBeforeName))
	tok3233(t, "XC_SITE_CREATE_NAME_ORGS", nameOrgs)
	tok3233(t, "XC_SITE_CREATE_NAME_AUDIT", int(auditsAfterName-auditsBeforeName))

	require.Equal(t, http.StatusConflict, nameResp.status, nameResp.raw)
	assert.Equal(t, 40904, nameResp.code, nameResp.raw)
	assert.EqualValues(t, 0, sitesAfterName-sitesBeforeName, "manager_name 跨商户不得落 sites 行：%s", nameResp.raw)
	assert.EqualValues(t, 0, membersAfterName-membersBeforeName, "manager_name 跨商户不得落 site_members 行：%s", nameResp.raw)
	assert.Equal(t, 0, nameOrgs, "manager_name 守卫必须早于 IAM CreateOrganization：%s", nameResp.raw)
	assert.EqualValues(t, 1, auditsAfterName-auditsBeforeName, "manager_name 命中必须写审计行")

	// 4) 正例对照（同商户 manager_name 路径）：U2 仅在商户 A → 201 且绑定 1 行。
	mu.Lock()
	orgsBeforeNameOK := orgCreateCalls
	mu.Unlock()
	sitesBeforeNameOK := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersBeforeNameOK := countRows3233(t, "site_members", "user_id = ?", uid2)
	nameOKResp := postJSON3139(t, r, "/api/merchant/sites",
		`{"name":"同商户网点-3233-name","manager_name":"QA 3139 qa3233-sitecreate-ok",`+
			`"manager_username":"qa3233-sitecreate-ok","manager_email":"qa3233-sitecreate-ok@example.test"}`)
	mu.Lock()
	nameOKOrgs := orgCreateCalls - orgsBeforeNameOK
	mu.Unlock()
	sitesAfterNameOK := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersAfterNameOK := countRows3233(t, "site_members", "user_id = ?", uid2)

	tok3233(t, "XC_SITE_CREATE_NAME_OK_STATUS", nameOKResp.status)
	tok3233(t, "XC_SITE_CREATE_NAME_OK_SITES", int(sitesAfterNameOK-sitesBeforeNameOK))
	tok3233(t, "XC_SITE_CREATE_NAME_OK_MEMBERS", int(membersAfterNameOK-membersBeforeNameOK))
	tok3233(t, "XC_SITE_CREATE_NAME_OK_ORGS", nameOKOrgs)

	require.Equal(t, http.StatusCreated, nameOKResp.status, nameOKResp.raw)
	assert.EqualValues(t, 1, sitesAfterNameOK-sitesBeforeNameOK, "同商户 manager_name 建网点必须落 sites：%s", nameOKResp.raw)
	assert.EqualValues(t, 1, membersAfterNameOK-membersBeforeNameOK, "同商户 manager_name 必须仍绑定 site_members：%s", nameOKResp.raw)
	assert.Equal(t, 1, nameOKOrgs, "同商户 manager_name 必须仍创建 IAM 组织：%s", nameOKResp.raw)

	// 5) post-IAM 兜底（本地标识查找未命中但 IAM 复用了跨商户账号）：IAM 组织
	//    先建，落任何本地行之前由 admin_id 谓词拦截并补偿删除组织，零本地写入。
	mu.Lock()
	orgsBeforeDrift := orgCreateCalls
	deletesBeforeDrift := orgDeleteCalls
	mu.Unlock()
	sitesBeforeDrift := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersBeforeDrift := countRows3233(t, "site_members", "user_id = ?", uid3)
	auditsBeforeDrift := auditCount3233(t, uid3)

	driftResp := postJSON3139(t, r, "/api/merchant/sites",
		`{"name":"漂移网点-3233","manager_name":"Drift Manager",`+
			`"manager_username":"drifted-manager","manager_email":"drifted-manager-3233@example.test"}`)

	mu.Lock()
	driftOrgs := orgCreateCalls - orgsBeforeDrift
	driftDeletes := orgDeleteCalls - deletesBeforeDrift
	mu.Unlock()
	sitesAfterDrift := countRows3233(t, "sites", "tenant_id = ?", orgA)
	membersAfterDrift := countRows3233(t, "site_members", "user_id = ?", uid3)
	auditsAfterDrift := auditCount3233(t, uid3)

	tok3233(t, "XC_SITE_CREATE_DRIFT_STATUS", driftResp.status)
	tok3233(t, "XC_SITE_CREATE_DRIFT_CODE", driftResp.code)
	tok3233(t, "XC_SITE_CREATE_DRIFT_SITES", int(sitesAfterDrift-sitesBeforeDrift))
	tok3233(t, "XC_SITE_CREATE_DRIFT_MEMBERS", int(membersAfterDrift-membersBeforeDrift))
	tok3233(t, "XC_SITE_CREATE_DRIFT_ORGS", driftOrgs)
	tok3233(t, "XC_SITE_CREATE_DRIFT_DELETES", driftDeletes)
	tok3233(t, "XC_SITE_CREATE_DRIFT_AUDIT", int(auditsAfterDrift-auditsBeforeDrift))

	require.Equal(t, http.StatusConflict, driftResp.status, driftResp.raw)
	assert.Equal(t, 40904, driftResp.code, driftResp.raw)
	assert.EqualValues(t, 0, sitesAfterDrift-sitesBeforeDrift, "post-IAM 命中不得落 sites 行：%s", driftResp.raw)
	assert.EqualValues(t, 0, membersAfterDrift-membersBeforeDrift, "post-IAM 命中不得落 site_members 行：%s", driftResp.raw)
	assert.Equal(t, 1, driftOrgs, "IAM 已创建组织（用于验证补偿路径）")
	assert.Equal(t, 1, driftDeletes, "post-IAM 命中必须补偿删除刚创建的 IAM 组织")
	assert.EqualValues(t, 1, auditsAfterDrift-auditsBeforeDrift, "post-IAM 命中必须写审计行")
}
