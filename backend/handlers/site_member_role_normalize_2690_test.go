package handlers

// #2690 R3：生产入口可达性 —— `PUT /api/sites/:id/members/:uid` 传业务码 `member` 时，
// 写入 IAM 的关系角色必须是规范码 `STAFF`，而**本地** `site_members.role` 仍是业务码
// `member`（本地角色空间与 IAM 关系角色空间分离，#2690 D4）。
//
// 只断言 handler 返回值是不够的：缺陷形态是「IAM 收到什么」，因此用 fake IAM 捕获
// `PUT …/role` 的真实请求体。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

func TestSiteMemberRoleNormalizeAtEntry_2690(t *testing.T) {
	gin.SetMode(gin.TestMode)
	fake := installFakeIAM2540(t)
	db := database.GetDB()
	require.NotNil(t, db)

	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	siteID := uuid.New().String()
	operatorID := uuid.New().String()

	testfixtures.SeedTenantFK(t, db, tenantID)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "网点-2690", Status: "active",
	}).Error)

	userID := createTestUser(t, db, tenantID) // 带 IAMSub（非空才会走 IAM 同步分支）
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID, UserID: userID,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)
	t.Cleanup(func() {
		_ = db.Where("site_id = ? AND user_id = ?", siteID, userID).Delete(&models.SiteMember{}).Error
		_ = db.Where("id = ?", siteID).Delete(&models.Site{}).Error
		_ = db.Where("id = ?", userID).Delete(&models.User{}).Error
	})

	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, "test-ns")
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, operatorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.PUT("/api/sites/:id/members/:uid", (&SiteMemberHandler{}).UpdateMemberRole)

	raw, err := json.Marshal(map[string]interface{}{"role": "member"})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/api/sites/"+siteID+"/members/"+userID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer member-token-2690")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	require.Equalf(t, http.StatusOK, w.Code, "UPDATE_ROLE_HTTP=%d body=%s", w.Code, w.Body.String())

	roleHits := 0
	rolePayload := ""
	for _, call := range fake.snapshot() {
		if !strings.HasSuffix(call.Path, "/role") {
			continue
		}
		var body struct {
			Role string `json:"role"`
		}
		require.NoError(t, json.Unmarshal([]byte(call.Body), &body), "IAM /role payload: %s", call.Body)
		rolePayload = body.Role
		roleHits++
	}
	require.Equalf(t, 1, roleHits, "IAM_ROLE_PATH_HIT=%d（期望恰好一次 PUT .../role）", roleHits)
	require.Equalf(t, "STAFF", rolePayload, "IAM_ROLE_PAYLOAD=%s（业务码 member 必须在写入口归一到 STAFF）", rolePayload)

	var row models.SiteMember
	require.NoError(t, db.Where("site_id = ? AND user_id = ?", siteID, userID).First(&row).Error)
	require.Equalf(t, "member", row.Role, "LOCAL_SITE_MEMBER_ROLE=%s（本地业务码不得被改成 IAM 关系角色）", row.Role)

	fmt.Printf("UPDATE_ROLE_HTTP=200\n")
	fmt.Printf("IAM_ROLE_PATH_HIT=%d\n", roleHits)
	fmt.Printf("IAM_ROLE_PAYLOAD=%s\n", rolePayload)
	fmt.Printf("LOCAL_SITE_MEMBER_ROLE=%s\n", row.Role)
}
