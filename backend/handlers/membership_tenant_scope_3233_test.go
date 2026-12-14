package handlers

// #3233 —— 读侧 tenant 作用域（R7）：`/site-members/me`、resolveOperatorSiteMemberships、
// loadStaffMerchantMembership 在「同一账号跨商户」数据下只返回本商户结果；
// 平台级角色保持无租户过滤（不是放宽），空 tid fail-closed（不是全量）。
//
// 夹具只用 middleware 键注入身份（不写 database.tenant 键）：生产 JWT tid 即商户 org，
// GORM 自动 tenant 作用域是同一过滤的第二份实现；本行要验收的是**显式**作用域，
// 因此不能让它被自动作用域掩盖（否则改前改后都只返回 1 条，红绿不可证）。

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

// injectScopeContext3233 只注入 middleware 身份键（见文件头说明）。
func injectScopeContext3233(ctx context.Context, tenantID, orgID, userID, role string, fnRoles []string) context.Context {
	ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
	ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
	ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
	ctx = context.WithValue(ctx, middleware.ContextKeyRole, role)
	ctx = context.WithValue(ctx, middleware.ContextKeyFunctionalRoles, fnRoles)
	return ctx
}

// TestMembershipTenantScope3233 covers R7.
func TestMembershipTenantScope3233(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	orgA, orgB, merchantA, _ := seedCrossMerchantFixture3233(t)
	var merchantB models.Merchant
	require.NoError(t, db.Where("org_id = ?", orgB).First(&merchantB).Error)

	// 同一账号：商户 A / 商户 B 各有 site_members + merchant_members 一行。
	// B 的直属行更早创建（display 首选）：若 S3 的 tenant_id 过滤缺失，
	// loadStaffMerchantMembership 会选到 B（跨商户），本行即转红。
	uid := uuid.NewString()
	testfixtures.SeedUserFK(t, db, uid, orgA, orgA)
	siteA := uuid.NewString()
	seedSite3139(t, siteA, orgA, uuid.NewString(), "normal")
	siteB := uuid.NewString()
	seedSite3139(t, siteB, orgB, uuid.NewString(), "normal")
	require.NoError(t, db.Create(&models.SiteMember{TenantID: orgA, SiteID: siteA, UserID: uid, Role: "site_member", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.SiteMember{TenantID: orgB, SiteID: siteB, UserID: uid, Role: "site_admin", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: merchantB.ID, UserID: uid,
		Role: "merchant_admin", Status: "active", CreatedAt: time.Now().Add(-2 * time.Hour),
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgA, MerchantID: merchantA.ID, UserID: uid,
		Role: "merchant_staff", Status: "active", CreatedAt: time.Now().Add(-1 * time.Hour),
	}).Error)

	router := gin.New()
	router.GET("/site-members/me", GetMyRoles)
	myRoles := func(ctx context.Context) (sites []string, roles []string) {
		req := httptest.NewRequest(http.MethodGet, "/site-members/me", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req.WithContext(ctx))
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Data struct {
				Roles []string `json:"roles"`
				Sites []struct {
					SiteID string `json:"site_id"`
					Role   string `json:"role"`
				} `json:"sites"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
		for _, s := range resp.Data.Sites {
			sites = append(sites, s.SiteID)
		}
		return sites, resp.Data.Roles
	}

	// 1) 商户 A 身份：只返回 A 的网点，且不携带 B 的角色（site_admin）。
	ctxA := injectScopeContext3233(context.Background(), orgA, orgA, uid, "STAFF", nil)
	sitesA, rolesA := myRoles(ctxA)
	crossRoles := 0
	for _, r := range rolesA {
		if r == "site_admin" {
			crossRoles++
		}
	}

	// 2) resolveOperatorSiteMemberships：只含 A 的网点。
	memberships := resolveOperatorSiteMemberships(db.WithContext(ctxA), uid)
	operatorCross := 0
	for _, m := range memberships {
		if m.SiteID == siteB {
			operatorCross++
		}
	}

	// 3) loadStaffMerchantMembership：只返回 A 的商户归属。token 必须由**函数返回值**
	//    推导（不能直接数 DB 行——那样函数有没有过滤都无法转红）。
	staffMembership, err := loadStaffMerchantMembership(db.WithContext(ctxA), uid)
	require.NoError(t, err)
	staffRows := 0
	if staffMembership.HasAny && staffMembership.IsDirect &&
		staffMembership.MerchantID == merchantA.ID && staffMembership.Role == "merchant_staff" {
		staffRows = 1
	}
	staffShowsA := staffRows

	// 4) 平台级角色（NAMESPACE_ADMIN）：不加租户限定，两个商户的网点都可见。
	ctxPlatform := injectScopeContext3233(context.Background(), orgA, orgA, uid, "NAMESPACE_ADMIN", nil)
	sitesPlatform, _ := myRoles(ctxPlatform)
	// 同一夹具在「无 tenant 过滤」口径下（平台可见）展示的会是更早的 B 行，
	// 证明若 S3 过滤缺失，本行会拿到 B 而不是 A（红绿可证）。
	platformStaff, err := loadStaffMerchantMembership(db.WithContext(ctxPlatform), uid)
	require.NoError(t, err)
	assert.Equal(t, merchantB.ID, platformStaff.MerchantID, "未过滤时 display 必须是他商户 B（证明夹具能区分过滤是否生效）")

	// 5) 空 tid 的顾客身份：fail-closed，不得看到任何网点。
	ctxEmpty := injectScopeContext3233(context.Background(), "", "", uid, "USER", nil)
	sitesEmpty, _ := myRoles(ctxEmpty)

	tok3233(t, "SCOPE_MYROLES_SITES", len(sitesA))
	tok3233(t, "SCOPE_MYROLES_CROSS_ROLES", crossRoles)
	tok3233(t, "SCOPE_OPERATOR_MEMBERSHIPS", len(memberships))
	tok3233(t, "SCOPE_OPERATOR_CROSS", operatorCross)
	tok3233(t, "SCOPE_STAFF_MERCHANT_ROWS", int(staffRows))
	tok3233(t, "SCOPE_PLATFORM_SITES", len(sitesPlatform))
	tok3233(t, "SCOPE_EMPTY_TENANT_SITES", len(sitesEmpty))

	require.Len(t, sitesA, 1, "只返回本商户网点")
	assert.Equal(t, siteA, sitesA[0])
	assert.Equal(t, 0, crossRoles, "角色并集不得包含跨商户角色：%v", rolesA)
	require.Len(t, memberships, 1, "只含本商户网点成员关系")
	assert.Equal(t, 0, operatorCross, "跨商户 site_members 不得参与维修域门禁")
	assert.EqualValues(t, 1, staffRows, "loadStaffMerchantMembership 必须返回本商户直属归属")
	assert.Equal(t, 1, staffShowsA, "商户归属必须显示本商户：%+v", staffMembership)
	assert.Len(t, sitesPlatform, 2, "平台级角色保持无租户过滤（不是放宽，而是既有口径）：%v", sitesPlatform)
	assert.Empty(t, sitesEmpty, "空 tid 必须 fail-closed（不得返回全量）")

	// 反向：同一夹具下未加作用域时会看到 2 条商户归属（改前行为），证明本行红绿可证。
	unscoped := countRows3233(t, "merchant_members", "user_id = ? AND status = 'active'", uid)
	assert.EqualValues(t, 2, unscoped, "夹具必须真的存在跨商户行（否则红绿不可证）")
}
