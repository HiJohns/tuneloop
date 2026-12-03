package handlers

// #2904：`GET /admin/staff/:id` 的 `is_direct_staff` 收敛到 services.IsDirectMerchantRole。
//
// 缺陷（#2747 的漏项）：handler 用「存在任一 active `merchant_members` 行」判定直属，
// 于是影子行（`site_member` / `member` / `site_admin`——只表示商户统计归属）被判成直属员工；
// 且 `Scan(&mm)` 单结构体、无 ORDER BY、错误被吞。
//
// 本文件覆盖四条：影子行不再直建、混行确定化、无关系兜底保持、Scan 错误不静默。

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"
)

// getStaffUserRouter2904 构造 in-process GET /api/admin/staff/:id（租户上下文同 #2429 用例）。
func getStaffUserRouter2904(t *testing.T, handler *UserStaffHandler, tenantID string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/admin/staff/:id", handler.GetStaffUser)
	return router
}

func fetchStaffUser2904(t *testing.T, router *gin.Engine, userID string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest("GET", "/api/admin/staff/"+userID, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp struct {
		Code    int                    `json:"code"`
		Message string                 `json:"message"`
		Data    map[string]interface{} `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	if resp.Data == nil {
		resp.Data = map[string]interface{}{"message": resp.Message, "code": resp.Code}
	}
	return w.Code, resp.Data
}

// addMerchantMember2904 插入一行 merchant_members（created_at 可指定，用于顺序断言）。
func addMerchantMember2904(t *testing.T, tenantID, userID, merchantID, role string, createdAt time.Time) {
	t.Helper()
	require.NoError(t, database.GetDB().Create(&models.MerchantMember{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		MerchantID: merchantID,
		UserID:     userID,
		Role:       role,
		Status:     "active",
		CreatedAt:  createdAt,
		UpdatedAt:  createdAt,
	}).Error)
}

// TestGetStaffUserShadowMerchantNotDirect_2904 是验收用例：影子行（无 site）不再判直属。
func TestGetStaffUserShadowMerchantNotDirect_2904(t *testing.T) {
	shadowRoles := []string{"site_member", "member", "site_admin"}
	for _, role := range shadowRoles {
		role := role
		t.Run("shadow_"+role, func(t *testing.T) {
			_, handler, tenantID, _ := setupUserStaffTest(t)
			db := database.GetDB()
			testfixtures.SeedTenantFK(t, db, tenantID)
			userID := createTestUser(t, db, tenantID)
			merchantID := uuid.New().String()
			addMerchantMember2904(t, tenantID, userID, merchantID, role, time.Now().Add(-time.Hour))

			router := getStaffUserRouter2904(t, handler, tenantID)
			code, data := fetchStaffUser2904(t, router, userID)
			require.Equal(t, http.StatusOK, code, "resp=%v", data)

			assert.Equal(t, false, data["is_direct_staff"], "影子角色 %q 不得判为直属员工", role)
			assert.Equal(t, "", data["site_id"], "无 site_members 时必须返回空 site_id")
			assert.Equal(t, merchantID, data["merchant_id"], "影子行仍保留商户归属（不零化）")
		})
	}
}

// TestGetStaffUserDirectRowWinsOverShadow_2904 锁定多行确定性：直属行优先展示。
func TestGetStaffUserDirectRowWinsOverShadow_2904(t *testing.T) {
	_, handler, tenantID, _ := setupUserStaffTest(t)
	db := database.GetDB()
	testfixtures.SeedTenantFK(t, db, tenantID)
	userID := createTestUser(t, db, tenantID)

	shadowMerchant := uuid.New().String()
	directMerchant := uuid.New().String()
	now := time.Now()
	// 影子行更早（created_at 升序时排在前面），若实现仍取首行就会误判。
	addMerchantMember2904(t, tenantID, userID, shadowMerchant, "site_member", now.Add(-2*time.Hour))
	addMerchantMember2904(t, tenantID, userID, directMerchant, "merchant_staff", now.Add(-time.Hour))

	router := getStaffUserRouter2904(t, handler, tenantID)
	code, data := fetchStaffUser2904(t, router, userID)
	require.Equal(t, http.StatusOK, code, "resp=%v", data)

	assert.Equal(t, true, data["is_direct_staff"], "存在直属角色行时必须判直属")
	assert.Equal(t, directMerchant, data["merchant_id"], "展示行必须是直属行（不是更早的影子行）")
	assert.Equal(t, "merchant_staff", data["merchant_role"])
}

// TestGetStaffUserNoRelationsKeepsDirect_2904 锁住 #2429 兼容兜底（无 site 且无商户行 → true）。
func TestGetStaffUserNoRelationsKeepsDirect_2904(t *testing.T) {
	_, handler, tenantID, _ := setupUserStaffTest(t)
	db := database.GetDB()
	testfixtures.SeedTenantFK(t, db, tenantID)
	userID := createTestUser(t, db, tenantID)

	router := getStaffUserRouter2904(t, handler, tenantID)
	code, data := fetchStaffUser2904(t, router, userID)
	require.Equal(t, http.StatusOK, code, "resp=%v", data)

	assert.Equal(t, true, data["is_direct_staff"], "无归属用户编辑页仍走 direct（#2429 兜底）")
	assert.Equal(t, "", data["merchant_id"])
	assert.Equal(t, "", data["site_id"])
}

// TestLoadStaffMerchantMembershipScanError_2904 覆盖错误路径：查询失败必须上抛，不得静默返回零值。
func TestLoadStaffMerchantMembershipScanError_2904(t *testing.T) {
	// 独立坏连接池：host/port 指向不可达端点（不 ping，Open 本身 succeeds），
	// 首次查询必然失败 → 断言错误上抛而不是静默零值。
	badDB, err := gorm.Open(gormPostgres.Open("host=127.0.0.1 port=1 user=broken dbname=broken sslmode=disable"),
		&gorm.Config{DisableAutomaticPing: true})
	require.NoError(t, err)
	sqlDB, err := badDB.DB()
	require.NoError(t, err)
	t.Cleanup(func() { _ = sqlDB.Close() })

	_, gotErr := loadStaffMerchantMembership(badDB, uuid.New().String())
	require.Error(t, gotErr, "DB 故障不得被静默吞掉（#2427 R3 同类缺陷）")
	assert.True(t, strings.Contains(gotErr.Error(), "query merchant memberships"),
		"错误必须带上下文前缀，实际=%q", gotErr.Error())
}
