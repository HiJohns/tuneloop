package handlers

// #2743 R2：删除网点（生产入口 `DELETE /api/merchant/sites/:id`）的 IAM 一致性。
//
// 缺陷版实测：IAM 删除恒 404，但接口返回 200 `{"deleted":true}`，本地已写
// `status=closed` → 用户以为删成功，IAM 留孤儿组织。本用例用真实路由覆盖七轮：
//
//  1. 成功            → 200/20000 + sites.status=closed + IAM 删除 1 次（路径逐字）
//  2. 瞬时失败(500)   → 502/50200 + 本地仍 active
//  3. 用户令牌 403     → 升级服务凭据后 200（用户令牌 1 次 + 服务凭据 1 次）
//  4. 端点缺失(404)   → 500/50015 + 本地仍 active（不可重试的配置类错误）
//  5. 业务 404        → 200 幂等 + 本地 closed
//  6. 锚点网点        → 400/40002 + IAM 调用 0（守卫在 IAM 之前）
//  7. 未绑定组织       → 200 + IAM 调用 0
//
// 机器判定 token：DEL_* / R2_OK。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type deleteSiteCaseResult struct {
	name         string
	httpStatus   int
	businessCode int64
	iamCalls     int
	localStatus  string
	pathOK       int
	svcAuths     int
	userAuths    int
}

// deleteSiteRouter2743 wires the production route plus a merchant-admin actor
// holding the organization-delete permission bit (#2743 D4 escalation precondition).
func deleteSiteRouter2743(tenantID string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{
			TenantID: tenantID,
			UserID:   uuid.NewString(),
			OrgID:    tenantID,
			Role:     "ADMIN",
			SysPerm:  1 << middleware.SysPermOrganizationDelete,
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewSiteHandler()
	r.DELETE("/api/merchant/sites/:id", h.DeleteSite)
	return r
}

func deleteSiteRequest2743(t *testing.T, r *gin.Engine, tenantID, siteID, token string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, "/api/merchant/sites/"+siteID, nil)
	req.Header.Set("X-Tenant", tenantID)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// seedDeleteSite2743 creates a non-anchor site bound to its own IAM organization.
func seedDeleteSite2743(t *testing.T, db *gorm.DB, tenantID, siteOrgID string) models.Site {
	t.Helper()
	site := models.Site{
		ID:       uuid.NewString(),
		TenantID: tenantID,
		OrgID:    siteOrgID,
		Name:     "删除测试网点-" + uuid.NewString()[:8],
		Status:   "active",
	}
	require.NoError(t, db.Create(&site).Error)
	return site
}

func siteStatus2743(t *testing.T, db *gorm.DB, siteID string) string {
	t.Helper()
	var site models.Site
	require.NoError(t, db.Where("id = ?", siteID).First(&site).Error)
	return site.Status
}

func TestDeleteSiteIAMFirst_2743(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	const userToken = "user-token-delete-2743"
	const wantPathPrefix = "/api/v1/organizations/"

	results := make(map[string]*deleteSiteCaseResult, 7)
	fails := 0

	record := func(res *deleteSiteCaseResult, router *gin.Engine, tenantID string, site models.Site, token string) {
		code, resp := deleteSiteRequest2743(t, router, tenantID, site.ID, token)
		res.httpStatus = code
		if v, ok := resp["code"].(float64); ok {
			res.businessCode = int64(v)
		}
		res.localStatus = siteStatus2743(t, db, site.ID)
		results[res.name] = res
	}

	t.Run("1 success closes local site after IAM delete", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743")
		site := seedDeleteSite2743(t, db, merchant.OrgID, uuid.NewString())
		iam.registerOrg(site.OrgID, merchant.OrgID)

		res := &deleteSiteCaseResult{name: "success"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		paths := iam.deletePathSnapshot()
		auths := iam.deleteAuthSnapshot()
		res.iamCalls = iam.deleteStats()
		res.pathOK = 1
		for _, p := range paths {
			if p != wantPathPrefix+site.OrgID {
				res.pathOK = 0
			}
		}
		for _, a := range auths {
			if strings.Contains(a, userToken) {
				res.userAuths++
			}
		}

		require.Equal(t, http.StatusOK, res.httpStatus)
		require.EqualValues(t, 20000, res.businessCode)
		require.Equal(t, 1, res.iamCalls, "IAM 删除必须恰好 1 次")
		require.Equal(t, 1, res.pathOK, "请求路径必须逐字为 %s（实际 %v）", wantPathPrefix+site.OrgID, paths)
		require.Equal(t, "closed", res.localStatus)
	})

	t.Run("2 transient IAM failure answers 502 and keeps the local site active", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		iam.setDeleteStatus(http.StatusInternalServerError, `{"error":"boom"}`)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743-500")
		site := seedDeleteSite2743(t, db, merchant.OrgID, uuid.NewString())

		res := &deleteSiteCaseResult{name: "transient"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		res.iamCalls = iam.deleteStats()

		require.Equal(t, http.StatusBadGateway, res.httpStatus, "瞬时失败必须 502，不得 200（静默吞错红线）")
		require.EqualValues(t, 50200, res.businessCode)
		require.Equal(t, "active", res.localStatus, "IAM 失败不得写本地")
		require.Equal(t, 1, res.iamCalls)
	})

	t.Run("3 user-token 403 escalates to service credentials", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		iam.setDeleteUserTokenStatus(http.StatusForbidden)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743-esc")
		site := seedDeleteSite2743(t, db, merchant.OrgID, uuid.NewString())
		iam.registerOrg(site.OrgID, merchant.OrgID)

		res := &deleteSiteCaseResult{name: "escalate"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		auths := iam.deleteAuthSnapshot()
		for _, a := range auths {
			if strings.Contains(a, userToken) {
				res.userAuths++
			}
			if a == "Bearer svc-token-2455" {
				res.svcAuths++
			}
		}
		res.iamCalls = iam.deleteStats()

		require.Equal(t, http.StatusOK, res.httpStatus, "403 必须升级服务凭据后成功，不得直接对外报错")
		require.EqualValues(t, 20000, res.businessCode)
		require.Equal(t, 1, res.userAuths, "必须先尝试用户令牌")
		require.Equal(t, 1, res.svcAuths, "用户令牌 403 后必须用服务凭据重试 1 次")
		require.Equal(t, "closed", res.localStatus)
	})

	t.Run("4 missing upstream endpoint answers 500/50015", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		iam.setDeleteStatus(http.StatusNotFound, `{"message":"Not Found"}`)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743-em")
		site := seedDeleteSite2743(t, db, merchant.OrgID, uuid.NewString())

		res := &deleteSiteCaseResult{name: "endpoint_missing"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		res.iamCalls = iam.deleteStats()

		require.Equal(t, http.StatusInternalServerError, res.httpStatus)
		require.EqualValues(t, 50015, res.businessCode)
		require.Equal(t, "active", res.localStatus, "端点缺失不得写本地")
	})

	t.Run("5 business 404 is idempotent success", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		iam.setDeleteStatus(http.StatusNotFound, `{"error":"organization not found"}`)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743-biz404")
		site := seedDeleteSite2743(t, db, merchant.OrgID, uuid.NewString())

		res := &deleteSiteCaseResult{name: "biz404"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		res.iamCalls = iam.deleteStats()

		require.Equal(t, http.StatusOK, res.httpStatus, "组织已不存在 = 幂等成功")
		require.EqualValues(t, 20000, res.businessCode)
		require.Equal(t, "closed", res.localStatus)
	})

	t.Run("6 anchor site is rejected before IAM", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743-anchor")
		// 锚点网点：sites.org_id == sites.tenant_id（商户/命名空间根组织）。
		site := seedDeleteSite2743(t, db, merchant.OrgID, merchant.OrgID)

		res := &deleteSiteCaseResult{name: "anchor"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		res.iamCalls = iam.deleteStats()

		require.Equal(t, http.StatusBadRequest, res.httpStatus)
		require.EqualValues(t, 40002, res.businessCode)
		require.Equal(t, 0, res.iamCalls, "锚点守卫必须在 IAM 调用之前")
		require.Equal(t, "active", res.localStatus)
	})

	t.Run("7 site without IAM organization skips IAM", func(t *testing.T) {
		iam := newFakeIAMSite2455(t)
		merchant := seedMerchant2455(t, db, "cadenza-del-2743-noorg")
		site := seedDeleteSite2743(t, db, merchant.OrgID, uuid.NewString())
		// sites.org_id 是 uuid 列，无法插入空串：先建带组织的行，再置 NULL
		// （handler 从库里重新载入 site，读到的 org_id 为空）。
		require.NoError(t, db.Exec("UPDATE sites SET org_id = NULL WHERE id = ?", site.ID).Error)

		res := &deleteSiteCaseResult{name: "no_org"}
		record(res, deleteSiteRouter2743(merchant.OrgID), merchant.OrgID, site, userToken)
		res.iamCalls = iam.deleteStats()

		require.Equal(t, http.StatusOK, res.httpStatus)
		require.EqualValues(t, 20000, res.businessCode)
		require.Equal(t, 0, res.iamCalls, "未绑定组织不得调用 IAM")
		require.Equal(t, "closed", res.localStatus)
	})

	for _, name := range []string{"success", "transient", "escalate", "endpoint_missing", "biz404", "anchor", "no_org"} {
		if results[name] == nil {
			fails++
		}
	}

	success := results["success"]
	transient := results["transient"]
	escalate := results["escalate"]
	endpointMissing := results["endpoint_missing"]
	biz404 := results["biz404"]
	anchor := results["anchor"]
	noOrg := results["no_org"]
	require.NotNil(t, success)
	require.NotNil(t, transient)
	require.NotNil(t, escalate)
	require.NotNil(t, endpointMissing)
	require.NotNil(t, biz404)
	require.NotNil(t, anchor)
	require.NotNil(t, noOrg)

	t.Logf("DEL_HTTP=%d", success.httpStatus)
	t.Logf("DEL_IAM_CALLS=%d", success.iamCalls)
	t.Logf("DEL_PATH_OK=%d", success.pathOK)
	t.Logf("DEL_USER_AUTH=%d", success.userAuths)
	t.Logf("DEL_LOCAL_STATUS=%s", success.localStatus)
	t.Logf("DEL_FAIL_HTTP=%d", transient.httpStatus)
	t.Logf("DEL_FAIL_CODE=%d", transient.businessCode)
	t.Logf("DEL_FAIL_LOCAL_STATUS=%s", transient.localStatus)
	t.Logf("DEL_ESC_USER_CALLS=%d", escalate.userAuths)
	t.Logf("DEL_ESC_SVC_CALLS=%d", escalate.svcAuths)
	t.Logf("DEL_ESC_HTTP=%d", escalate.httpStatus)
	t.Logf("DEL_EM_HTTP=%d", endpointMissing.httpStatus)
	t.Logf("DEL_EM_CODE=%d", endpointMissing.businessCode)
	t.Logf("DEL_EM_LOCAL_STATUS=%s", endpointMissing.localStatus)
	t.Logf("DEL_BIZ404_HTTP=%d", biz404.httpStatus)
	t.Logf("DEL_BIZ404_LOCAL_STATUS=%s", biz404.localStatus)
	t.Logf("DEL_ANCHOR_HTTP=%d", anchor.httpStatus)
	t.Logf("DEL_ANCHOR_CODE=%d", anchor.businessCode)
	t.Logf("DEL_ANCHOR_IAM_CALLS=%d", anchor.iamCalls)
	t.Logf("DEL_NOORG_IAM_CALLS=%d", noOrg.iamCalls)
	t.Logf("DEL_CASES=7")
	t.Logf("DEL_CASES_FAIL=%d", fails)

	require.Zero(t, fails, "DEL_CASES_FAIL：七轮用例必须全部执行")
	t.Logf("R2_OK=1")
}
