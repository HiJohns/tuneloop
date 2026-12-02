package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #2734：商户展示名解析（锚链 + 歧义守卫）与 /users/me、/users/check 的字段契约。
//
// 真实数据拓扑（Issue 背景事实 2/3/4）与本文件夹具一致：
//   merchants.tenant_id = 平台级 IAM 租户（多商户共享），merchants.org_id = 商户组织；
//   sites.tenant_id     = 商户组织，sites.org_id = 网点组织；
//   users.tenant_id     = 商户组织，users.org_id = 网点组织；
//   组织级登录 JWT tid = 所选组织自身（网点组织）。

const zeroTenant2734 = "00000000-0000-0000-0000-000000000000"

func createMerchant2734(t *testing.T, db *gorm.DB, name, platformTenant, merchantOrg string) *models.Merchant {
	t.Helper()
	m := &models.Merchant{
		ID:       uuid.NewString(),
		TenantID: platformTenant,
		OrgID:    merchantOrg,
		Name:     name,
		// merchants(tenant_id, code) 唯一：共享平台租户的多个商户必须各有 code。
		Code:     uuid.NewString(),
		AdminUID: uuid.NewString(),
		Status:   "active",
	}
	require.NoError(t, db.Create(m).Error)
	return m
}

func createSite2734(t *testing.T, db *gorm.DB, name, merchantOrg, siteOrg string) *models.Site {
	t.Helper()
	// 严格 schema 下 sites.tenant_id / site_members.tenant_id 有 tenants FK（#2443）。
	testfixtures.SeedTenantFK(t, db, merchantOrg, siteOrg)
	s := &models.Site{
		ID:       uuid.NewString(),
		TenantID: merchantOrg,
		OrgID:    siteOrg,
		Name:     name,
		Status:   "active",
	}
	require.NoError(t, db.Create(s).Error)
	return s
}

func createUser2734(t *testing.T, db *gorm.DB, tenantID, orgID, role string) *models.User {
	t.Helper()
	if orgID == "" {
		orgID = zeroTenant2734 // users.org_id 是 uuid not null，空串会被 PG 拒绝
	}
	id := uuid.NewString()
	u := &models.User{
		ID:       id,
		TenantID: tenantID,
		OrgID:    orgID,
		IAMSub:   id,
		Role:     role,
		Status:   "active",
	}
	require.NoError(t, db.Create(u).Error)
	return u
}

func createSiteMember2734(t *testing.T, db *gorm.DB, tenantID, siteID, userID string) {
	t.Helper()
	require.NoError(t, db.Create(&models.SiteMember{
		ID:       uuid.NewString(),
		TenantID: tenantID,
		SiteID:   siteID,
		UserID:   userID,
		Role:     "Staff",
		Roles:    []string{"staff"},
		Status:   "active",
	}).Error)
}

// getCurrentUser2734 走真实路由 + JWT actor 上下文，返回 (HTTP status, data map)。
func getCurrentUser2734(t *testing.T, actor testutil.TestActor) (int, map[string]interface{}) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.GET("/api/users/me", (&UserStaffHandler{}).GetCurrentUser)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/users/me", nil))

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return w.Code, resp.Data
}

// R1-1：真实形态——商户 org 锚（sites.tenant_id / users.tenant_id），平台租户被多商户共享。
func TestGetCurrentUser2734_OrgAnchorName(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	merchantOrg := uuid.NewString()
	siteOrg := uuid.NewString()

	createMerchant2734(t, db, "cadenza", platformTenant, merchantOrg)
	createMerchant2734(t, db, "卡丹萨", platformTenant, uuid.NewString()) // 共享平台租户的另一商户
	createMerchant2734(t, db, "发发发", platformTenant, uuid.NewString())

	site := createSite2734(t, db, "海淀店", merchantOrg, siteOrg)
	user := createUser2734(t, db, merchantOrg, siteOrg, "STAFF")
	createSiteMember2734(t, db, merchantOrg, site.ID, user.ID)

	status, data := getCurrentUser2734(t, testutil.TestActor{
		TenantID: siteOrg, // 组织级登录：JWT tid = 所选组织自身（网点组织）
		OrgID:    siteOrg,
		UserID:   user.ID,
		Role:     "STAFF",
	})
	require.Equal(t, http.StatusOK, status)

	name, ok := data["tenant_name"]
	require.True(t, ok, "员工上下文必须输出 tenant_name 键（解析不到为空串）")
	assert.Equal(t, "cadenza", name, "应按 merchants.org_id 锚解析到本商户名")
	if s, ok := name.(string); ok {
		fmt.Printf("ORG_ANCHOR_NAME=%s\n", s)
	}
}

// R1-2：#2117 回归——零租户自注册员工，只有站点租户可作锚。
func TestGetCurrentUser2734_SelfRegisteredStaff(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	merchantOrg := uuid.NewString()
	siteOrg := uuid.NewString()

	createMerchant2734(t, db, "cadenza", platformTenant, merchantOrg)
	site := createSite2734(t, db, "海淀店", merchantOrg, siteOrg)
	user := createUser2734(t, db, zeroTenant2734, "", "STAFF")
	createSiteMember2734(t, db, merchantOrg, site.ID, user.ID)

	status, data := getCurrentUser2734(t, testutil.TestActor{
		TenantID: siteOrg,
		OrgID:    siteOrg,
		UserID:   user.ID,
		Role:     "STAFF",
	})
	require.Equal(t, http.StatusOK, status)
	assert.Equal(t, "cadenza", data["tenant_name"], "零租户员工仍应经站点租户/组织锚解析到商户名")
	if s, ok := data["tenant_name"].(string); ok {
		fmt.Printf("SELF_REGISTERED_STAFF_NAME=%s\n", s)
	}
}

// R1-3：共享租户歧义——同一 tenant_id 多商户且无 org 锚 → 必须为空串（不得取任意商户名）。
func TestGetCurrentUser2734_SharedTenantAmbiguousEmpty(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	createMerchant2734(t, db, "cadenza", platformTenant, uuid.NewString())
	createMerchant2734(t, db, "卡丹萨", platformTenant, uuid.NewString())

	user := createUser2734(t, db, platformTenant, "", "STAFF")

	status, data := getCurrentUser2734(t, testutil.TestActor{
		TenantID: platformTenant,
		OrgID:    "",
		UserID:   user.ID,
		Role:     "STAFF",
	})
	require.Equal(t, http.StatusOK, status)
	name, ok := data["tenant_name"]
	require.True(t, ok, "员工上下文必须输出该键（值为空串）")
	assert.Equal(t, "", name, "共享租户歧义时不得返回任一商户名")
	assert.NotEqual(t, "cadenza", name)
	assert.NotEqual(t, "卡丹萨", name)
	fmt.Printf("SHARED_TENANT_AMBIGUOUS_EMPTY=%d\n", map[bool]int{true: 1, false: 0}[name == ""])
}

// R1-4：顾客上下文不输出 tenant_name（即使 tid 恰为该商户 org）。
func TestGetCurrentUser2734_CustomerKeyAbsent(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	merchantOrg := uuid.NewString()
	createMerchant2734(t, db, "cadenza", platformTenant, merchantOrg)

	customer := createUser2734(t, db, merchantOrg, "", "USER")

	status, data := getCurrentUser2734(t, testutil.TestActor{
		TenantID: merchantOrg,
		OrgID:    "",
		UserID:   customer.ID,
		Role:     "USER",
	})
	require.Equal(t, http.StatusOK, status)
	_, ok := data["tenant_name"]
	assert.False(t, ok, "顾客上下文不得输出 tenant_name 键")
	fmt.Printf("CUSTOMER_KEY_ABSENT=%d\n", map[bool]int{true: 1, false: 0}[!ok])
}

// R1-5：本地无用户行的早退分支——JWT tid 可锚定商户时同样输出商户名。
func TestGetCurrentUser2734_EarlyReturnName(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	merchantOrg := uuid.NewString()
	createMerchant2734(t, db, "cadenza", platformTenant, merchantOrg)

	// 不创建 users 行：iam_sub 无匹配，走早退分支。
	ghostIAMSub := uuid.NewString()
	status, data := getCurrentUser2734(t, testutil.TestActor{
		TenantID: merchantOrg,
		OrgID:    "",
		UserID:   ghostIAMSub,
		Role:     "STAFF",
	})
	require.Equal(t, http.StatusOK, status)
	assert.Equal(t, "cadenza", data["tenant_name"], "影子用户早退分支也应解析商户名")
	if s, ok := data["tenant_name"].(string); ok {
		fmt.Printf("EARLY_RETURN_NAME=%s\n", s)
	}
}

// R2：/users/check 冲突清单的 merchant_name 按 org 锚解析（共享租户下不取任意商户）。
func TestCheckUserExists2734_MerchantNameByOrg(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	merchantOrg := uuid.NewString()
	createMerchant2734(t, db, "cadenza", platformTenant, merchantOrg)
	createMerchant2734(t, db, "卡丹萨", platformTenant, uuid.NewString())

	conflict := createUser2734(t, db, merchantOrg, uuid.NewString(), "STAFF")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", conflict.ID).
		Updates(map[string]interface{}{"phone": "13800002734", "username": "conflict2734"}).Error)

	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		// 自动租户作用域按 JWT tid 过滤 users；冲突用户属 merchantOrg。
		actor := testutil.TestActor{TenantID: merchantOrg, UserID: uuid.NewString(), Role: "ADMIN"}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.GET("/api/users/check", (&UserStaffHandler{}).CheckUserExists)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/users/check?phone=13800002734", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			Users []map[string]interface{} `json:"users"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)

	found := false
	for _, row := range resp.Data.Users {
		if row["id"] == conflict.ID {
			found = true
			assert.Equal(t, "cadenza", row["merchant_name"], "冲突清单商户名应按 org 锚解析")
			fmt.Printf("CHECK_USER_MERCHANT_NAME=%v\n", row["merchant_name"])
		}
	}
	require.True(t, found, "冲突清单必须包含命中的本地用户")
}

// R2：既有 #2222 网点级邀请列表的商户名语义不变（委托不得改行为）。
func TestResolveMerchantNameForSite2734_Delegation(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)

	platformTenant := uuid.NewString()
	merchantOrg := uuid.NewString()
	siteOrg := uuid.NewString()
	createMerchant2734(t, db, "cadenza", platformTenant, merchantOrg)

	// 既有语义：org_id=site.tenant 优先 → tenant_id=site.tenant → org_id=site.org
	assert.Equal(t, "cadenza", resolveMerchantNameForSite(db, siteOrg, merchantOrg))

	// 共享租户歧义：tenant_id 命中 2 行时必须为空（旧实现会取任意一行）
	shared := uuid.NewString()
	createMerchant2734(t, db, "A", shared, uuid.NewString())
	createMerchant2734(t, db, "B", shared, uuid.NewString())
	assert.Equal(t, "", resolveMerchantNameForSite(db, uuid.NewString(), shared), "共享租户歧义必须返回空串")

	// #2222 网点级邀请形态（单商户、site.tenant_id = merchants.org_id）：委托后语义不变。
	inviteMerchantOrg := uuid.NewString()
	createMerchant2734(t, db, "示例商户铭牌", uuid.NewString(), inviteMerchantOrg)
	inviteName := resolveMerchantNameForSite(db, uuid.NewString(), inviteMerchantOrg)
	assert.Equal(t, "示例商户铭牌", inviteName, "网点级邀请的商户名解析不得回归")
	fmt.Printf("INVITE_MERCHANT_NAME=%s\n", inviteName)
}

// 边界：空锚 / 未知锚不 panic、不回落全表，返回空串。
func TestResolveMerchantNameByScope2734_EmptyAndUnknown(t *testing.T) {
	db, _, _ := setupIdPhotoTestDB(t)
	assert.Equal(t, "", resolveMerchantNameByScope(db))
	assert.Equal(t, "", resolveMerchantNameByScope(db, "", ""))
	assert.Equal(t, "", resolveMerchantNameByScope(db, uuid.NewString(), uuid.NewString()))
}
