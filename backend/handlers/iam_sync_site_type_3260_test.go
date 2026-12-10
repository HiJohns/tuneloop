package handlers

// #3260 R4：POST /api/iam/organizations/sync 新建本地站点时必须显式写 type=direct。
//
// 旧实现在 models.Site 字面量里不设 Type → 落空串（违反枚举契约）。

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestSyncOrganizations_SiteType_3260(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	merchantOrgID := uuid.NewString()
	nsOrgID := uuid.NewString()
	siteOrgID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, merchantOrgID)

	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.URL.Path == "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "bearer"})
		case strings.Contains(r.URL.Path, "/api/v1/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": nsOrgID})
		case r.URL.Path == "/api/v1/organizations":
			parentID := merchantOrgID
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": merchantOrgID, "name": "merchant-3260", "parent_id": nil, "namespace_id": nsOrgID, "status": "active"},
					{"id": siteOrgID, "name": "同步网点-3260", "parent_id": &parentID, "namespace_id": nsOrgID, "status": "active"},
				},
			})
		default:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
		}
	}))
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "OWNER")
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.NewString())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/iam/organizations/sync", NewIAMProxyHandler().SyncOrganizations)

	req := httptest.NewRequest(http.MethodPost, "/api/iam/organizations/sync", strings.NewReader(`{}`))
	req.Header.Set("Content-Type", "application/json")
	req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	require.Equal(t, http.StatusOK, rec.Code, "body=%s", rec.Body.String())

	var synced []models.Site
	require.NoError(t, db.Where("org_id = ?", siteOrgID).Find(&synced).Error)
	require.Len(t, synced, 1, "sync must create exactly one local site")

	siteRows := len(synced)
	typeDirect := 0
	if synced[0].Type == services.SiteTypeDirect {
		typeDirect = 1
	}
	emptyTypeRows := 0
	for _, s := range synced {
		if strings.TrimSpace(s.Type) == "" {
			emptyTypeRows++
		}
	}

	fmt.Printf("SYNC_SITE_TYPE_DIRECT=%d\n", typeDirect)
	fmt.Printf("SYNC_SITE_ROWS=%d\n", siteRows)
	fmt.Printf("SYNC_EMPTY_TYPE_ROWS=%d\n", emptyTypeRows)
}
