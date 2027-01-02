package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

// #3886: GET /api/users/check 的平台级全局查重必须在 GORM auto-scope
// 激活（生产 IAMInterceptor 会写入 database.SetTenantID）时仍能命中
// 同租户 / 跨租户 / 零租户（自注册 USER）用户。
func checkUser3886(t *testing.T, db *gorm.DB, tenantID, query string) map[string]interface{} {
	t.Helper()
	require.Same(t, db, database.GetDB(), "handler must use the fixture DB")
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		// 镜像生产 IAMInterceptor：middleware 与 database 两套租户 key 都写入。
		ctx := database.SetTenantID(c.Request.Context(), tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.GET("/api/users/check", (&UserStaffHandler{}).CheckUserExists)
	req := httptest.NewRequest(http.MethodGet, "/api/users/check?"+query, nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return resp.Data
}

func firstUser3886(data map[string]interface{}) map[string]interface{} {
	users, _ := data["users"].([]interface{})
	if len(users) == 0 {
		return nil
	}
	u, _ := users[0].(map[string]interface{})
	return u
}

func boolToken3886(v bool) int {
	if v {
		return 1
	}
	return 0
}

func TestCheckUserExistsAutoScope3886(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantA := uuid.New().String()
	tenantB := uuid.New().String()
	zeroTenant := "00000000-0000-0000-0000-000000000000"

	require.NoError(t, db.Create(&models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(), TenantID: tenantA, OrgID: tenantA,
		Username: "same3886", Name: "同租户用户", Phone: "13811110001", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(), TenantID: tenantB, OrgID: tenantB,
		Username: "cross3886", Name: "跨租户用户", Phone: "13811110002", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.New().String(), TenantID: tenantB, OrgID: tenantB, AdminUID: uuid.New().String(),
		Name: "跨租户商户3886", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(), TenantID: zeroTenant, OrgID: zeroTenant,
		Username: "zero3886", Name: "零租户用户", Phone: "13811110003", Status: "active",
	}).Error)

	// 自证 auto-scope 已激活：普通查询只命中 tenantA 的 1 行（未激活时会得到 3）。
	var scopedCount int64
	require.NoError(t, db.WithContext(database.SetTenantID(context.Background(), tenantA)).
		Model(&models.User{}).Count(&scopedCount).Error)
	t.Logf("R1_AUTOSCOPE_ACTIVE=%d", boolToken3886(scopedCount == 1))
	require.Equal(t, int64(1), scopedCount, "GORM auto tenant scope must be active for tenantA")

	// 同租户命中。
	sameData := checkUser3886(t, db, tenantA, "phone=13811110001")
	sameUser := firstUser3886(sameData)
	sameExists := sameData["exists"] == true
	sameFlag := sameUser != nil && sameUser["same_tenant"] == true
	t.Logf("R1_SAME_TENANT_EXISTS=%d", boolToken3886(sameExists))
	t.Logf("R1_SAME_TENANT_FLAG=%d", boolToken3886(sameFlag))
	assert.Equal(t, true, sameData["exists"])
	require.NotNil(t, sameUser, "同租户用户应命中")
	assert.Equal(t, true, sameUser["same_tenant"])
	assert.Equal(t, "138****0001", sameUser["phone_masked"])

	// 跨租户命中：same_tenant=false 且 merchant_name 按 org 锚解析。
	crossData := checkUser3886(t, db, tenantA, "phone=13811110002")
	crossUser := firstUser3886(crossData)
	crossExists := crossData["exists"] == true
	crossFlag := crossUser != nil && crossUser["same_tenant"] == true
	crossMerchantOK := crossUser != nil && crossUser["merchant_name"] == "跨租户商户3886"
	t.Logf("R1_CROSS_TENANT_EXISTS=%d", boolToken3886(crossExists))
	t.Logf("R1_CROSS_TENANT_FLAG=%d", boolToken3886(crossFlag))
	t.Logf("R1_CROSS_MERCHANT_NAME_OK=%d", boolToken3886(crossMerchantOK))
	assert.Equal(t, true, crossData["exists"])
	require.NotNil(t, crossUser, "跨租户用户应命中")
	assert.Equal(t, false, crossUser["same_tenant"])
	assert.Equal(t, "跨租户商户3886", crossUser["merchant_name"])
	assert.Equal(t, "138****0002", crossUser["phone_masked"])
	body, _ := json.Marshal(crossData)
	assert.NotContains(t, string(body), "13811110002")

	// 零租户（自注册 USER）命中：phone / username 都能查到。
	zeroData := checkUser3886(t, db, tenantA, "phone=13811110003")
	zeroUser := firstUser3886(zeroData)
	zeroExists := zeroData["exists"] == true
	zeroFlag := zeroUser != nil && zeroUser["same_tenant"] == true
	t.Logf("R1_ZERO_TENANT_EXISTS=%d", boolToken3886(zeroExists))
	t.Logf("R1_ZERO_TENANT_FLAG=%d", boolToken3886(zeroFlag))
	assert.Equal(t, true, zeroData["exists"])
	require.NotNil(t, zeroUser, "零租户用户应命中")
	assert.Equal(t, false, zeroUser["same_tenant"])
	zeroByName := checkUser3886(t, db, tenantA, "username=zero3886")
	assert.Equal(t, true, zeroByName["exists"])

	// 不存在的账号仍返回 exists=false。
	missingData := checkUser3886(t, db, tenantA, "phone=19900003886")
	missingExists := missingData["exists"] == true
	t.Logf("R1_MISSING_EXISTS=%d", boolToken3886(missingExists))
	assert.Equal(t, false, missingData["exists"])
}
