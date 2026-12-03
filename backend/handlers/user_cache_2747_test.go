package handlers

// #2747：`resolveUserCache` 的派生主角色矩阵与上下文/幂等断言。
//
// 口径（Issue #2747 Owner 2026-12-01）：`users.role` 是**派生主角色（功能角色）**；
// `merchant_members.role` 上的 `member` / `site_member` / `site_admin` 只是统计影子，
// 不代表权限、不算员工、也不得覆盖功能角色。`users.roles` 镜像不是派生输入（D4）。
//
// Token 行用 fmt.Printf 输出，供 scripts/verify-2747.sh grep（不依赖 -v 缩进）。

import (
	"fmt"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// userCache2747Fixture 是 R1/R2 的夹具：一个商户 + 两个网点（站点组织 ≠ 商户组织）。
type userCache2747Fixture struct {
	tid        string // 商户租户 / 商户组织
	siteTenant string // 网点所属租户（与商户同租户，便于区分 org）
	siteID     string
	siteOrg    string // sites.org_id（≠ merchant org）
	siteAdmin  string // 网点管理员（site_members.roles=[site_admin] + 商户影子行）
	siteTech   string // 网点技师（roles=[site_member,repair_technician] + 商户影子行）
	mStaff     string // 商户直属 staff（merchant_members.role=merchant_staff）
	mTech      string // 商户直属技师（仅 technician_profiles）
	shadowOnly string // 仅商户影子行（role=site_member，无网点/无技师档案）
}

func setupUserCache2747(t *testing.T) (*gorm.DB, userCache2747Fixture) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	f := userCache2747Fixture{
		tid:        uuid.New().String(),
		siteTenant: uuid.New().String(),
		siteID:     uuid.New().String(),
		siteOrg:    uuid.New().String(),
		siteAdmin:  uuid.New().String(),
		siteTech:   uuid.New().String(),
		mStaff:     uuid.New().String(),
		mTech:      uuid.New().String(),
		shadowOnly: uuid.New().String(),
	}
	// 网点成员行的 tenant FK 与 users.tenant FK 都要先有行（严格 schema）。
	testfixtures.SeedTenantFK(t, db, f.tid, f.siteTenant)
	// 夹具硬约束：站点组织必须 ≠ 商户组织，否则「影子行把 org 拉回商户组织」的
	// 缺陷在测试里不可见（#2747 R2 负例）。
	require.NotEqual(t, f.tid, f.siteOrg)

	mkUser := func(id, role string) {
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: id, TenantID: f.tid, OrgID: f.tid,
			Username: "u-" + id[:8], Name: "n-" + id[:8], Role: role, Status: "active",
		}).Error)
	}
	for _, id := range []string{f.siteAdmin, f.siteTech, f.mStaff, f.mTech, f.shadowOnly} {
		mkUser(id, "USER")
	}

	require.NoError(t, db.Create(&models.Site{
		ID: f.siteID, TenantID: f.siteTenant, OrgID: f.siteOrg, Name: "网点-2747", Type: "normal",
	}).Error)

	// 网点成员：roles[] 携带**功能角色**（生产形态）。
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.siteTenant, SiteID: f.siteID,
		UserID: f.siteAdmin, Role: "site_admin", Roles: []string{"site_admin"}, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.siteTenant, SiteID: f.siteID,
		UserID: f.siteTech, Role: "site_member", Roles: []string{"site_member", "repair_technician"}, Status: "active",
	}).Error)

	// 商户行的影子角色（member / site_member / site_admin）——只提供归属上下文。
	for _, uid := range []string{f.siteAdmin, f.siteTech, f.shadowOnly} {
		require.NoError(t, db.Create(&models.MerchantMember{
			ID: uuid.New().String(), TenantID: f.tid, MerchantID: uuid.New().String(),
			UserID: uid, Role: "site_member", Status: "active",
		}).Error)
	}
	// 真正的直属关系。
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: f.tid, MerchantID: uuid.New().String(),
		UserID: f.mStaff, Role: "merchant_staff", Status: "active",
	}).Error)

	// 商户直属技师（无网点、无 merchant_members 行）。
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.New().String(), UserID: f.mTech, TenantID: f.tid, Status: "active",
	}).Error)

	return db, f
}

// TestUserCache2747ClassMatrix 覆盖四类成员映射 + 影子回落（R1）。
func TestUserCache2747ClassMatrix(t *testing.T) {
	db, f := setupUserCache2747(t)

	roleOf := func(id string) string {
		t.Helper()
		require.NoError(t, reconcileUserCache(db, id))
		var u models.User
		require.NoError(t, db.Where("id = ?", id).First(&u).Error)
		return u.Role
	}

	siteAdminRole := roleOf(f.siteAdmin)
	siteTechRole := roleOf(f.siteTech)
	mStaffRole := roleOf(f.mStaff)
	mTechRole := roleOf(f.mTech)
	shadowRole := roleOf(f.shadowOnly)

	require.Equal(t, "site_admin", siteAdminRole, "网点管理员不得被商户影子行降级为 site_member")
	require.Equal(t, "repair_technician", siteTechRole, "网点技师功能角色优先")
	require.Equal(t, "merchant_staff", mStaffRole, "直属 staff 由直属 merchant_members 行产出")
	require.Equal(t, "repair_technician", mTechRole, "直属技师档案产出维修师傅")
	require.Equal(t, "USER", shadowRole, "仅影子行不得产生主角色（member 不算员工）")

	fmt.Printf("CLASS_SITE_ADMIN=%d\n", classToken(siteAdminRole, "site_admin"))
	fmt.Printf("CLASS_SITE_TECH=%d\n", classToken(siteTechRole, "repair_technician"))
	fmt.Printf("CLASS_MERCHANT_STAFF=%d\n", classToken(mStaffRole, "merchant_staff"))
	fmt.Printf("CLASS_MERCHANT_TECH=%d\n", classToken(mTechRole, "repair_technician"))
	// 负例：必须逐字等于 USER，绝不能落到 site_member（缺陷原形）。
	fmt.Printf("CLASS_SHADOW_ROLE=%s\n", shadowRole)
}

// classToken 把「断言成立与否」渲染成 0/1 token。
func classToken(actual, expected string) int {
	if actual == expected {
		return 1
	}
	return 0
}

// TestUserCache2747ContextAndIdempotency 覆盖上下文锚定、直属优先、幂等与镜像不写（R2）。
func TestUserCache2747ContextAndIdempotency(t *testing.T) {
	db, f := setupUserCache2747(t)

	// 1) 网点成员 + 影子商户行 → 归属取 sites（tenant/org），不得被影子行覆盖。
	state, err := resolveUserCache(db, f.siteAdmin)
	require.NoError(t, err)
	require.Equal(t, f.siteTenant, state.TenantID, "归属租户应取自 sites.tenant_id")
	require.Equal(t, f.siteOrg, state.OrgID, "归属组织应取自 sites.org_id（≠ 商户组织）")
	fmt.Printf("CONTEXT_SITE_ORG_FROM_SITES=%d\n", classToken(state.OrgID, f.siteOrg))
	fmt.Printf("CONTEXT_SHADOW_DOES_NOT_OVERWRITE=%d\n", boolToken2747(state.OrgID != f.tid))

	// 2) 直属 + 网点并存 → 直属上下文优先（商户组织即其租户）。
	both := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: both, IAMSub: both, TenantID: f.tid, OrgID: f.tid,
		Username: "u-" + both[:8], Name: "直属兼网点", Role: "USER", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: f.tid, MerchantID: uuid.New().String(),
		UserID: both, Role: "merchant_admin", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.siteTenant, SiteID: f.siteID,
		UserID: both, Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)
	directState, err := resolveUserCache(db, both)
	require.NoError(t, err)
	require.Equal(t, f.tid, directState.TenantID, "直属商户关系优先于网点上下文")
	fmt.Printf("CONTEXT_DIRECT_PRECEDES=%d\n", classToken(directState.TenantID, f.tid))

	// 3) 幂等：连续两次重算结果一致（成员变更重复触发不得抖动）。
	require.NoError(t, reconcileUserCache(db, f.siteTech))
	var first models.User
	require.NoError(t, db.Where("id = ?", f.siteTech).First(&first).Error)
	require.NoError(t, reconcileUserCache(db, f.siteTech))
	var second models.User
	require.NoError(t, db.Where("id = ?", f.siteTech).First(&second).Error)
	idempotent := first.Role == second.Role && first.TenantID == second.TenantID && first.OrgID == second.OrgID
	require.True(t, idempotent, "重复重算必须幂等")
	fmt.Printf("CACHE_IDEMPOTENT=%d\n", boolToken2747(idempotent))

	// 4) users.roles 是 IAM 镜像，本函数只写三列缓存（#2657 REGISTRY_ROLE_NO_MIRROR）。
	mirrorBefore := []string{"site_member"}
	var seeded models.User
	require.NoError(t, db.Where("id = ?", f.siteAdmin).First(&seeded).Error)
	seeded.Roles = mirrorBefore
	require.NoError(t, db.Model(&seeded).Select("roles").Updates(&seeded).Error)
	require.NoError(t, reconcileUserCache(db, f.siteAdmin))
	var afterMirror models.User
	require.NoError(t, db.Where("id = ?", f.siteAdmin).First(&afterMirror).Error)
	mirrorKept := len(afterMirror.Roles) == len(mirrorBefore) && afterMirror.Roles[0] == mirrorBefore[0]
	require.True(t, mirrorKept, "users.roles 不得被 resolveUserCache 写入")
	fmt.Printf("CACHE_WRITES_NO_ROLES_MIRROR=%d\n", boolToken2747(mirrorKept))
}

// boolToken2747 把布尔渲染成 0/1 token（外部/内部测试包通用）。
func boolToken2747(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

// TestNormalizeToFunctionalRole2747Legacy 覆盖成员行角色码的收敛口径（#2747 F2）。
//
// 建站写点（handlers/site.go）把负责人写成小写 `manager`，而既有 handlers.normalizeRole
// 只认首字母大写的 `Manager`/`Staff`；若这里 fail-closed 丢弃，网点负责人在
// reconcileUserCache 后会被降级成 USER（审计 Round 1 F2）。规范码、旧域名、未知码三类
// 必须分别给出「原样保留 / 映射到网点功能角色 / 丢弃（不升权）」。
func TestNormalizeToFunctionalRole2747Legacy(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want string
	}{
		{name: "canonical site_admin", in: "site_admin", want: services.RoleSiteAdmin},
		{name: "canonical padded/uppercase", in: " Site_Admin ", want: services.RoleSiteAdmin},
		{name: "legacy lowercase manager (site.go writer)", in: "manager", want: services.RoleSiteAdmin},
		{name: "legacy capitalized Manager (normalizeRole)", in: "Manager", want: services.RoleSiteAdmin},
		{name: "legacy lowercase staff", in: "staff", want: services.RoleSiteMember},
		{name: "legacy capitalized Staff", in: "Staff", want: services.RoleSiteMember},
		{name: "IAM relation admin at site level", in: "ADMIN", want: services.RoleSiteAdmin},
		{name: "shadow site_member stays canonical", in: "site_member", want: services.RoleSiteMember},
		{name: "empty", in: "   ", want: ""},
		{name: "unknown code is dropped (fail-closed)", in: "totally_unknown", want: ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			require.Equal(t, tc.want, normalizeToFunctionalRole(tc.in))
		})
	}
}
