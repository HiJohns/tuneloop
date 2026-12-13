package services

// #3260 R8：启动期 IAM 组织同步（BootstrapIAM → syncIAMOrganizations）建站必须写
// 显式枚举值 direct。
//
// 背景（Round 1 审计 Bug 1）：`syncIAMOrganizations` 的 `models.Site{...}` 字面量没有
// `Type`，GORM INSERT 会显式写 `type=''`。该路径每次启动都会执行（用于恢复在 IAM 侧
// 直接创建的组织），发生在迁移 20261209001 之后 → 迁移归一后的枚举不变量会被再次打破。
// 端点路径 `POST /api/iam/organizations/sync` 已由 R4 覆盖，本用例覆盖第二条写入路径。
//
// Token 行用 fmt.Printf，供 scripts/verify-3260.sh r8 grep（#3046 合同对账）。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/models"
)

// newFakeIAMForBootstrap3260 模拟 beaconiam 侧的最小接口（不是 tuneloop 路由表）：
// 服务凭据换 token、按名称解析 namespace、组织列表、用户列表。
func newFakeIAMForBootstrap3260(t *testing.T, nsID string, orgs []map[string]interface{}) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "svc-token-3260", "expires_in": 3600, "token_type": "Bearer",
			})
		case r.Method == http.MethodGet && strings.HasPrefix(r.URL.Path, "/api/v1/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": nsID})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/organizations":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": orgs,
				"total":         len(orgs),
				"page":          1,
				"page_size":     len(orgs),
			})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/users":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"users": []interface{}{}})
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	return srv
}

func TestSyncIAMOrganizations_SiteType_3260(t *testing.T) {
	db := ensureServiceTestDB2949(t)
	require.NoError(t, db.AutoMigrate(&models.Tenant{}, &models.Merchant{}, &models.Site{}))

	// 每轮唯一：org 名/ID 不得与既有行重名，查询一律按 org_id 限定。
	merchantOrgID := uuid.NewString()
	siteOrgID := uuid.NewString()
	merchantOrgName := "bootstrap-merchant-" + merchantOrgID[:8]
	siteOrgName := "bootstrap-site-" + siteOrgID[:8]
	nsName := "bootstrap-ns-" + uuid.NewString()[:8]

	srv := newFakeIAMForBootstrap3260(t, "ns-3260", []map[string]interface{}{
		{"id": merchantOrgID, "name": merchantOrgName, "parent_id": nil},
		{"id": siteOrgID, "name": siteOrgName, "parent_id": merchantOrgID},
	})
	SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_NAMESPACE", "test-ns-3260")
	t.Setenv("IAM_SECRET", "test-secret-3260")

	t.Cleanup(func() {
		orgIDs := []string{merchantOrgID, siteOrgID}
		_ = db.Where("org_id IN ?", orgIDs).Delete(&models.Site{}).Error
		_ = db.Where("org_id IN ?", orgIDs).Delete(&models.Merchant{}).Error
		_ = db.Where("id = ?", merchantOrgID).Delete(&models.Tenant{}).Error
	})

	syncIAMOrganizations(db, nsName)

	var siteRows, siteDirect, siteEmpty, merchantRows int64
	require.NoError(t, db.Model(&models.Site{}).Where("org_id = ?", siteOrgID).Count(&siteRows).Error)
	require.NoError(t, db.Model(&models.Site{}).
		Where("org_id = ? AND type = ?", siteOrgID, SiteTypeDirect).Count(&siteDirect).Error)
	require.NoError(t, db.Model(&models.Site{}).
		Where("org_id = ? AND (type IS NULL OR type = '')", siteOrgID).Count(&siteEmpty).Error)
	require.NoError(t, db.Model(&models.Merchant{}).Where("org_id = ?", merchantOrgID).Count(&merchantRows).Error)

	fmt.Printf("BOOTSTRAP_SITE_ROWS=%d\n", siteRows)
	fmt.Printf("BOOTSTRAP_SITE_TYPE_DIRECT=%d\n", siteDirect)
	fmt.Printf("BOOTSTRAP_EMPTY_TYPE_ROWS=%d\n", siteEmpty)
	fmt.Printf("BOOTSTRAP_MERCHANT_ROWS=%d\n", merchantRows)

	// BOOTSTRAP_MERCHANT_ROWS 同时是「同步真的执行了」的证据：fake IAM 未命中时
	// 四个 token 全为 0 会看起来像通过，这里显式断言，避免假绿。
	require.EqualValues(t, 1, merchantRows, "顶层 IAM org 必须建出 merchant（证明同步执行）")
}
