package services

// #2849 R1：技师域判定单点（techician scope predicate）表驱动 8 例。
//
// 判定口径（Accepted Plan §3 R1 / D7）：
//   - IsMerchantLevelTechnician：JWT fn 含 repair_technician 且 oid==tid==商户根；
//     存量网点技师（tid=商户、oid=网点）必须判**非**商户级（否则网点身份越权到商户子树）。
//     #3257 D-12：判定改看功能角色，关系角色迁移为 STAFF 后本组 8 例结果不变
//     （原位补 fn 入参，token 值保持不变 —— D-16）。
//   - IsSiteDomainOrg：sites 表存在 org_id = orgID 的记录 = 网点域；商户根/命名空间域
//     没有 sites 行 → false（这是「网点域禁止技师」的唯一谓词）。
//
// 机器可判定 token（scripts/verify-2849.sh r1 逐行过滤成 artifact）：
//
//	SCOPE_CASES=8
//	SCOPE_MISMATCH=0

import (
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

const (
	scopeMerchant2849  = "28490000-0000-4000-8000-000000000011"
	scopeSite2849      = "28490000-0000-4000-8000-000000000012"
	scopeOther2849     = "28490000-0000-4000-8000-000000000013"
	scopeOtherSite2849 = "28490000-0000-4000-8000-000000000014"
	scopeMissing2849   = "28490000-0000-4000-8000-000000000015"
)

type scopeCase2849 struct {
	name         string
	role         string // 诊断用（关系角色已不参与技师判定）
	funcRoles    []string
	orgID        string
	tenantID     string
	wantMerchant bool
	wantSiteOrg  bool
}

func prevDB2849() (db *gorm.DB) {
	defer func() { _ = recover() }()
	return database.GetDB()
}

// setupScopeDB2849 在默认测试库的事务里补齐 sites/tenants 表并整体回滚：
// 不与其他包/节点争用共享 fixture，也不留残留行。
func setupScopeDB2849(t *testing.T) *gorm.DB {
	t.Helper()
	prev := prevDB2849()
	base, err := database.InitDB(database.LoadConfig())
	require.NoError(t, err, "测试 Postgres 不可用（#2849：不得跳过，skip 视为 FAIL）")
	tx := base.Begin()
	require.NoError(t, tx.Error)
	database.SetDB(tx)
	t.Cleanup(func() {
		if prev != nil {
			database.SetDB(prev)
		} else {
			database.SetDB(base)
		}
		_ = tx.Rollback().Error
	})
	require.NoError(t, tx.AutoMigrate(&models.Tenant{}, &models.Site{}))
	return tx
}

func TestTechnicianScope2849(t *testing.T) {
	db := setupScopeDB2849(t)

	// sites 行：S 属于商户 M；OS 属于他商户 O。
	require.NoError(t, db.Create(&models.Site{
		ID: "28490000-0000-4000-8000-0000000000a2", TenantID: scopeMerchant2849,
		OrgID: scopeSite2849, Name: "卡丹萨西铁营", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: "28490000-0000-4000-8000-0000000000a3", TenantID: scopeOther2849,
		OrgID: scopeOtherSite2849, Name: "他商户网点", Status: "active",
	}).Error)

	cases := []scopeCase2849{
		{name: "P_MERCHANT_TECH", role: "STAFF", funcRoles: []string{"repair_technician"}, orgID: scopeMerchant2849, tenantID: scopeMerchant2849, wantMerchant: true, wantSiteOrg: false},
		{name: "N_SITE_TECH", role: "STAFF", funcRoles: []string{"repair_technician"}, orgID: scopeSite2849, tenantID: scopeMerchant2849, wantMerchant: false, wantSiteOrg: true},
		{name: "N_SITE_ADMIN", role: "ADMIN", orgID: scopeSite2849, tenantID: scopeMerchant2849, wantMerchant: false, wantSiteOrg: true},
		{name: "N_EMPTY_ORG", role: "STAFF", funcRoles: []string{"repair_technician"}, orgID: "", tenantID: scopeMerchant2849, wantMerchant: false, wantSiteOrg: false},
		{name: "N_CUSTOMER", role: "USER", orgID: "", tenantID: "", wantMerchant: false, wantSiteOrg: false},
		{name: "P_SITE_IN_MERCHANT", role: "STAFF", funcRoles: []string{"repair_technician"}, orgID: scopeMerchant2849, tenantID: scopeMerchant2849, wantMerchant: true, wantSiteOrg: false},
		{name: "N_SITE_OTHER_MERCHANT", role: "STAFF", funcRoles: []string{"repair_technician"}, orgID: scopeOtherSite2849, tenantID: scopeMerchant2849, wantMerchant: false, wantSiteOrg: true},
		{name: "N_SITE_MISSING", role: "STAFF", funcRoles: []string{"repair_technician"}, orgID: scopeMissing2849, tenantID: scopeMerchant2849, wantMerchant: false, wantSiteOrg: false},
	}

	mismatch := 0
	for _, c := range cases {
		gotMerchant := IsMerchantLevelTechnician(c.funcRoles, c.orgID, c.tenantID)
		gotSiteOrg, err := IsSiteDomainOrg(db, c.orgID)
		require.NoError(t, err, "%s: IsSiteDomainOrg must not fail", c.name)
		ok := gotMerchant == c.wantMerchant && gotSiteOrg == c.wantSiteOrg
		if !ok {
			mismatch++
			t.Errorf("%s: merchant=%v(siteDomain=%v), want merchant=%v(siteDomain=%v) [role=%q fn=%v oid=%q tid=%q]",
				c.name, gotMerchant, gotSiteOrg, c.wantMerchant, c.wantSiteOrg, c.role, c.funcRoles, c.orgID, c.tenantID)
		}
	}

	fmt.Printf("SCOPE_CASES=%d\n", len(cases))
	fmt.Printf("SCOPE_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("technician scope matrix mismatch=%d", mismatch)
	}
}
