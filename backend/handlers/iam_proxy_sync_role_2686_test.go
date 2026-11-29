package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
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

// #2686 R1：SyncOrganizations 的管理员门控改由 middleware.GetBusinessRole 判定，
// 不得再用「租户 == 组织」的结构特征推断管理员。
//
// 根因：商户直属员工（IAM 关系角色 STAFF/WORKER）的 users.org_id 就是商户根组织
// （merchants.org_id），因此该结构特征对他们恒成立 → 直属员工可触发机构同步（写 sites）。
// #2681 已把 GetBusinessRole 的判定顺序改为「员工优先」，本用例锁定 handler 侧门控。
//
// 红样本（develop 上的旧实现）：role=STAFF + tenant==org → 200 并写入 sites。
func TestSyncOrganizations_BusinessRoleGate_2686(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	merchantOrgID := uuid.NewString()
	siteOrgID := uuid.NewString()
	nsOrgID := uuid.NewString()

	// 每个子用例使用不同的站点名：uq_sites_tenant_name 约束 (tenant_id, name)，
	// 同一 tenant 下同名会走冲突分支，掩盖「真实写入」这一断言。
	currentSiteName := "site-2686"

	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.URL.Path == "/api/v1/auth/token":
			json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "mock-token", "expires_in": 3600, "token_type": "bearer",
			})
		case strings.Contains(r.URL.Path, "/api/v1/namespaces/"):
			json.NewEncoder(w).Encode(map[string]interface{}{"id": nsOrgID})
		case r.URL.Path == "/api/v1/organizations":
			parentID := merchantOrgID
			json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": merchantOrgID, "name": "merchant-2686", "parent_id": nil, "namespace_id": nsOrgID, "status": "active"},
					{"id": siteOrgID, "name": currentSiteName, "parent_id": &parentID, "namespace_id": nsOrgID, "status": "active"},
				},
			})
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	handler := NewIAMProxyHandler()

	// syncAs 用给定 actor 的 context 直接调用 handler（路由层 RequireSysPerm 不在本
	// 用例范围内：本单只改 handler 内的业务角色二次门控，权限位门控保持原状）。
	syncAs := func(t *testing.T, actor testutil.TestActor, siteName string) *httptest.ResponseRecorder {
		t.Helper()
		currentSiteName = siteName
		router := gin.New()
		router.Use(func(c *gin.Context) {
			c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
			c.Next()
		})
		router.POST("/api/iam/organizations/sync", handler.SyncOrganizations)

		req := httptest.NewRequest("POST", "/api/iam/organizations/sync", strings.NewReader(`{}`))
		req.Header.Set("Content-Type", "application/json")
		req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}

	decodeSync := func(t *testing.T, w *httptest.ResponseRecorder) (int, int) {
		t.Helper()
		var resp struct {
			Code int `json:"code"`
			Data struct {
				Synced    int `json:"synced"`
				Conflicts int `json:"conflicts"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
		return resp.Code, resp.Data.Synced
	}

	countSites := func(t *testing.T, orgID string) int {
		t.Helper()
		var n int64
		require.NoError(t, db.Model(&models.Site{}).Where("org_id = ?", orgID).Count(&n).Error)
		return int(n)
	}

	// ① 直属员工：IAM 角色 STAFF + tenant == org（商户根组织直属成员）→ 必须 403。
	t.Run("staff_with_tenant_equal_org_is_forbidden", func(t *testing.T) {
		actor := testutil.TestActor{
			TenantID: merchantOrgID,
			OrgID:    merchantOrgID, // 直属员工：org_id 就是商户根组织
			UserID:   uuid.NewString(),
			Role:     "STAFF",
			SysPerm:  -1, // 路由层权限位已放行，越权面完全落在 handler 内
		}
		w := syncAs(t, actor, "site-2686-staff")
		code, _ := decodeSync(t, w)
		sites := countSites(t, siteOrgID)
		t.Logf("STAFF_HTTP=%d STAFF_CODE=%d STAFF_SITES=%d", w.Code, code, sites)
		assert.Equal(t, http.StatusForbidden, w.Code, "body=%s", w.Body.String())
		assert.Equal(t, 40300, code)
		assert.Equal(t, 0, sites, "直属员工不得写入 sites")
	})

	// ② 商户管理员（OWNER）：tenant == org → 200 且真实写入 sites。
	t.Run("owner_with_tenant_equal_org_syncs", func(t *testing.T) {
		actor := testutil.TestActor{
			TenantID: merchantOrgID,
			OrgID:    merchantOrgID,
			UserID:   uuid.NewString(),
			Role:     "OWNER",
			SysPerm:  -1,
		}
		w := syncAs(t, actor, "site-2686-owner")
		code, synced := decodeSync(t, w)
		t.Logf("OWNER_HTTP=%d OWNER_CODE=%d OWNER_SYNCED=%d", w.Code, code, synced)
		assert.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
		assert.Equal(t, 20000, code)
		assert.Equal(t, 1, synced, "商户管理员应同步 1 个站点")

		var site models.Site
		require.NoError(t, db.Where("org_id = ?", siteOrgID).First(&site).Error, "site 必须真实入库")
		t.Logf("OWNER_SITE_ROW=1 OWNER_SITE_TENANT_MATCH=%d", boolToInt2686(site.TenantID == merchantOrgID))
		assert.Equal(t, merchantOrgID, site.TenantID)
	})

	// ③ 商户根组织 ADMIN：tenant == org → 200（既有语义不变）。
	t.Run("root_admin_with_tenant_equal_org_syncs", func(t *testing.T) {
		actor := testutil.TestActor{
			TenantID: merchantOrgID,
			OrgID:    merchantOrgID,
			UserID:   uuid.NewString(),
			Role:     "ADMIN",
			SysPerm:  -1,
		}
		w := syncAs(t, actor, "site-2686-admin")
		code, _ := decodeSync(t, w)
		t.Logf("ROOT_ADMIN_HTTP=%d ROOT_ADMIN_CODE=%d", w.Code, code)
		assert.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
		assert.Equal(t, 20000, code)
	})

	// ④ 网点管理员（tenant != org）→ 403（修复前后语义一致）。
	t.Run("site_admin_is_forbidden", func(t *testing.T) {
		actor := testutil.TestActor{
			TenantID: merchantOrgID,
			OrgID:    uuid.NewString(),
			UserID:   uuid.NewString(),
			Role:     "ADMIN",
			SysPerm:  -1,
		}
		w := syncAs(t, actor, "site-2686-siteadmin")
		code, _ := decodeSync(t, w)
		t.Logf("SITE_ADMIN_HTTP=%d SITE_ADMIN_CODE=%d", w.Code, code)
		assert.Equal(t, http.StatusForbidden, w.Code, "body=%s", w.Body.String())
		assert.Equal(t, 40300, code)
	})

	// ⑤ 无 IAM 角色（role 缺失 → customer）→ 403。
	t.Run("no_role_is_forbidden", func(t *testing.T) {
		actor := testutil.TestActor{
			TenantID: merchantOrgID,
			OrgID:    merchantOrgID,
			UserID:   uuid.NewString(),
			Role:     "",
			SysPerm:  -1,
		}
		w := syncAs(t, actor, "site-2686-norole")
		code, _ := decodeSync(t, w)
		t.Logf("NO_ROLE_HTTP=%d NO_ROLE_CODE=%d", w.Code, code)
		assert.Equal(t, http.StatusForbidden, w.Code, "body=%s", w.Body.String())
		assert.Equal(t, 40300, code)
	})
}

// boolToInt2686 只用于把布尔断言写进证据日志（避免日志里出现 true/false 与
// 断言 token 混读）。
func boolToInt2686(b bool) int {
	if b {
		return 1
	}
	return 0
}
