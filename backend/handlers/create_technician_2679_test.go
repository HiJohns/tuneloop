package handlers

import (
	"fmt"
	"net/http"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func boolToken2679(b bool) int {
	if b {
		return 1
	}
	return 0
}

// tok2679 把测量值打成行首 `KEY=VALUE`（scripts/verify-2679.sh 用 grep -qxF 精确断言；
// t.Logf 的缩进/文件前缀会被 -v 包装，不适合机械断言）。只加可观测性，断言不变。
func tok2679(format string, args ...interface{}) {
	fmt.Printf(format+"\n", args...)
}

// #2679 R4：人员管理页「创建维修师」只提交一次 `staffApi.createUser`——
// 服务端 `POST /users`（user_type=repair_technician）必须同一次调用建立
// users + technician_profiles 各 1 行，前端不需要再去「技师档案」页绑 user_id；
// 用户名冲突必须回 409/40900（前端 FormConflictAlert 依赖该 code）且不留半态
// （不建用户、不建师傅档案）。
func TestCreateTechnician2679_UserAndProfileThenUsernameConflictNoHalfState(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID) // #2443: 严格 schema 下 tenant FK 先行
	operatorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: tenantID, OrgID: tenantID,
		Username: "op2679", Role: "admin", Status: "active",
	}).Error)

	srv := newIAMMock2068(t, uuid.New().String())
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)

	h := &UserStaffHandler{}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: operatorID, Role: "ADMIN"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/users", h.CreateUser)

	username := "tech2679" + uuid.New().String()[:6]

	// (1) 一次提交 → 用户 1 行 + 技师档案 1 行（前端不再需要第二次绑定）
	code, resp := doCreate2068(t, r, map[string]interface{}{
		"name": "维修师甲", "phone": "13900002679", "email": "tech2679a@example.com",
		"username": username, "user_type": "repair_technician", "position": "钢琴维修",
	})
	require.Equal(t, http.StatusOK, code, resp)
	tok2679("R4_HTTP=%d", code)
	data, _ := resp["data"].(map[string]interface{})
	userID, _ := data["id"].(string)
	require.NotEmpty(t, userID, "响应须含用户 id")
	require.NotEmpty(t, data["technician_profile_id"], "同一次提交须返回 technician_profile_id（R4）")
	tok2679("R4_TECH_PROFILE_ID=%d", boolToken2679(data["technician_profile_id"] != nil && data["technician_profile_id"] != ""))

	var profile models.TechnicianProfile
	require.NoError(t, db.First(&profile, "user_id = ?", userID).Error)
	assert.Equal(t, tenantID, profile.TenantID)

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.Equal(t, username, user.Username, "登录用户名按提交落库（R3：前端只提交一次）")
	assert.Equal(t, "钢琴维修", user.Position)

	var userRows, profileRows int64
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Count(&userRows).Error)
	require.NoError(t, db.Model(&models.TechnicianProfile{}).Where("user_id = ?", userID).Count(&profileRows).Error)
	tok2679("R4_USER_ROWS=%d", userRows)
	tok2679("R4_PROFILE_ROWS=%d", profileRows)

	var usersBefore, profilesBefore int64
	require.NoError(t, db.Model(&models.User{}).Count(&usersBefore).Error)
	require.NoError(t, db.Model(&models.TechnicianProfile{}).Count(&profilesBefore).Error)

	// (2) 重复用户名（手机号/邮箱不同）→ 409 + 40900 + 无半态
	code2, resp2 := doCreate2068(t, r, map[string]interface{}{
		"name": "维修师乙", "phone": "13900002680", "email": "tech2679b@example.com",
		"username": username, "user_type": "repair_technician",
	})
	require.Equal(t, http.StatusConflict, code2, resp2)
	assert.EqualValues(t, 40900, resp2["code"], "用户名冲突须回 40900（前端 FormConflictAlert 判定）")
	tok2679("R4_CONFLICT_HTTP=%d", code2)
	tok2679("R4_CONFLICT_CODE=%v", resp2["code"])

	var usersAfter, profilesAfter int64
	require.NoError(t, db.Model(&models.User{}).Count(&usersAfter).Error)
	require.NoError(t, db.Model(&models.TechnicianProfile{}).Count(&profilesAfter).Error)
	assert.Equal(t, usersBefore, usersAfter, "冲突不得建用户（无半态）")
	assert.Equal(t, profilesBefore, profilesAfter, "冲突不得建技师档案（无半态）")
	tok2679("R4_USERS_UNCHANGED=%d", boolToken2679(usersBefore == usersAfter))
	tok2679("R4_PROFILES_UNCHANGED=%d", boolToken2679(profilesBefore == profilesAfter))

	var dup int64
	require.NoError(t, db.Model(&models.User{}).
		Where("tenant_id = ? AND username = ? AND deleted_at IS NULL", tenantID, username).Count(&dup).Error)
	assert.EqualValues(t, 1, dup, "同名用户名只应存在首次创建的那一行")
	tok2679("R4_DUP_USERNAME_ROWS=%d", dup)
}
