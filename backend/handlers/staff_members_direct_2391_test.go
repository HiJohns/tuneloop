package handlers

// #2391：`GET /api/staff/members` 的直属口径对齐（D6）。
//
// 覆盖四件事：
//   - D6.1 影子角色（`merchant_members.role` 的 member/site_member/site_admin）不再算直属；
//   - D6.2 只有 `technician_profiles` 的商户级师傅并入 direct 与 all 两侧；
//   - D6.3 停用 / 废止 / 已删账号不得出现（与 `/admin/personnel` 同口径）；
//   - D6.4 三个只读展示字段（has_iam / attribution_missing / position）。
//
// 证据 token 由本用例 `t.Logf` 输出，runner（scripts/verify-2391.sh r2/r3）
// 从 `go test -v` 日志提取——断言与 token 同源，禁止两处各写一份。

import (
	"net/http"
	"testing"
	"time"

	"tuneloop-backend/models"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// mkUser2391 造一个可定制的用户（apply 在落库前修改字段）。
func (f *staffFixture2386) mkUser2391(t *testing.T, key, role, status string, apply func(*models.User)) *models.User {
	t.Helper()
	u := &models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(), TenantID: f.tenantID, OrgID: f.tenantID,
		Username: "u2391_" + key, Name: "成员2391 " + key, Role: role, Status: status,
	}
	if apply != nil {
		apply(u)
	}
	require.NoError(t, f.db.Create(u).Error)
	return u
}

// techProfile 追加商户级师傅档案（只有档案，没有 merchant_members 行）。
func (f *staffFixture2386) techProfile(t *testing.T, u *models.User, created time.Time) {
	t.Helper()
	require.NoError(t, f.db.Create(&models.TechnicianProfile{
		ID: uuid.New().String(), UserID: u.ID, TenantID: f.tenantID,
		Status: "active", CreatedAt: created, UpdatedAt: created,
	}).Error)
}

func staffRowsByID(t *testing.T, resp map[string]interface{}) map[string]map[string]interface{} {
	t.Helper()
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)
	list, ok := data["list"].([]interface{})
	require.True(t, ok, "resp=%v", resp)
	out := make(map[string]map[string]interface{}, len(list))
	for _, it := range list {
		row := it.(map[string]interface{})
		out[row["user_id"].(string)] = row
	}
	return out
}

func staffIdentities(row map[string]interface{}) map[string]bool {
	out := map[string]bool{}
	raw, ok := row["identities"].([]interface{})
	if !ok {
		return out
	}
	for _, v := range raw {
		if s, ok := v.(string); ok {
			out[s] = true
		}
	}
	return out
}

func flag2391(b bool) int {
	if b {
		return 1
	}
	return 0
}

// TestStaffMembersShadow2391 是 R2 的唯一数据源；token 先输出，再断言（R3 红证据依赖该顺序）。
func TestStaffMembersShadow2391(t *testing.T) {
	f := newStaffFixture2386(t)
	base := time.Now().Add(-48 * time.Hour)

	// 1) 影子：merchant_members.role ∈ {site_member, member}，users.role=site_member，不在任何网点
	shadow := f.mkUser2391(t, "shadow", "site_member", "active", nil)
	f.direct(t, shadow, "site_member", base)
	f.direct(t, shadow, "member", base.Add(time.Minute))

	// 2) 真直属（merchant_staff）+ 职位
	direct := f.mkUser2391(t, "direct", "merchant_staff", "active", func(u *models.User) {
		u.Position = "店长"
	})
	f.direct(t, direct, "merchant_staff", base.Add(2*time.Hour))

	// 3) 网点成员（非直属）
	siteOnly := f.mkUser2391(t, "siteonly", "site_member", "active", nil)
	f.siteMember(t, f.siteA, siteOnly, "site_member", []string{"site_member"}, base.Add(3*time.Hour))

	// 4) 商户级师傅：只有 technician_profiles
	tech := f.mkUser2391(t, "tech", "repair_technician", "active", nil)
	f.techProfile(t, tech, base.Add(4*time.Hour))

	// 5) 停用 / 废止 / 已删（三者都带真直属关系，去掉可见性过滤就会冒出来）
	disabled := f.mkUser2391(t, "disabled", "merchant_staff", "disabled", nil)
	f.direct(t, disabled, "merchant_staff", base.Add(5*time.Hour))
	obsolete := f.mkUser2391(t, "obsolete", "merchant_staff", "obsolete", nil)
	f.direct(t, obsolete, "merchant_staff", base.Add(6*time.Hour))
	deletedAt := time.Now().Add(-time.Hour)
	deleted := f.mkUser2391(t, "deleted", "merchant_staff", "active", func(u *models.User) {
		u.DeletedAt = &deletedAt
	})
	f.direct(t, deleted, "merchant_staff", base.Add(7*time.Hour))

	// 6) 无 IAM 账号（has_iam=false）
	noIAM := f.mkUser2391(t, "noiam", "merchant_staff", "active", func(u *models.User) {
		u.IAMSub = ""
	})
	f.direct(t, noIAM, "merchant_staff", base.Add(8*time.Hour))

	// 7) nil 归属（tenant/org 均为 nil UUID）——以网点成员身份挂在商户下
	nilAttr := f.mkUser2391(t, "nilattr", "site_member", "active", func(u *models.User) {
		u.TenantID = nilUUIDLiteral
		u.OrgID = nilUUIDLiteral
	})
	f.siteMember(t, f.siteA, nilAttr, "site_member", []string{"site_member"}, base.Add(9*time.Hour))

	r := staffRouter2386(f.tenantID, f.tenantID, direct.ID, "ADMIN")

	code, directResp := getStaffMembers2386(t, r, "/staff/members?scope=direct&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", directResp)
	dirRows := staffRowsByID(t, directResp)

	code, allResp := getStaffMembers2386(t, r, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", allResp)
	allRows := staffRowsByID(t, allResp)

	// ---- token 先输出（R3 回退 JOIN 角色过滤时，本用例必须红且 token 可读） ----
	shadowInDirect := flag2391(dirRows[shadow.ID] != nil)
	shadowInAll := flag2391(allRows[shadow.ID] != nil)
	shadowRoleSet := 0
	if row, ok := allRows[shadow.ID]; ok && row["merchant_role"] != nil {
		shadowRoleSet = 1
	}
	directInDirect := flag2391(dirRows[direct.ID] != nil)
	directInAll := flag2391(allRows[direct.ID] != nil)

	techRow := dirRows[tech.ID]
	techInDirect := flag2391(techRow != nil && techRow["is_direct"] == true &&
		techRow["merchant_role"] == "repair_technician" && staffIdentities(techRow)["repair_technician"])
	techInAll := flag2391(allRows[tech.ID] != nil)

	obsoleteHidden := flag2391(dirRows[disabled.ID] == nil && allRows[disabled.ID] == nil &&
		dirRows[obsolete.ID] == nil && allRows[obsolete.ID] == nil &&
		dirRows[deleted.ID] == nil && allRows[deleted.ID] == nil)

	noIAMRow := dirRows[noIAM.ID]
	hasIAMTrue := flag2391(dirRows[direct.ID] != nil && dirRows[direct.ID]["has_iam"] == true)
	hasIAMFalse := flag2391(noIAMRow != nil && noIAMRow["has_iam"] == false)

	nilRow := allRows[nilAttr.ID]
	attrMissing := flag2391(nilRow != nil && nilRow["attribution_missing"] == true &&
		dirRows[direct.ID]["attribution_missing"] == false)

	positionPresent := flag2391(dirRows[direct.ID] != nil && dirRows[direct.ID]["position"] == "店长")

	// siteOnly 只出现在 all：证明两 Tab 数据源确有差异（direct 不是 all 的子集别名）。
	siteOnlyInAll := flag2391(allRows[siteOnly.ID] != nil && dirRows[siteOnly.ID] == nil)

	t.Logf("SHADOW_IN_DIRECT=%d", shadowInDirect)
	t.Logf("SHADOW_IN_ALL=%d", shadowInAll)
	t.Logf("SHADOW_MERCHANT_ROLE_SET=%d", shadowRoleSet)
	t.Logf("DIRECT_IN_DIRECT=%d", directInDirect)
	t.Logf("DIRECT_IN_ALL=%d", directInAll)
	t.Logf("TECH_IN_DIRECT=%d", techInDirect)
	t.Logf("TECH_IN_ALL=%d", techInAll)
	t.Logf("OBSOLETE_HIDDEN=%d", obsoleteHidden)
	t.Logf("HAS_IAM_TRUE=%d", hasIAMTrue)
	t.Logf("HAS_IAM_FALSE=%d", hasIAMFalse)
	t.Logf("ATTRIBUTION_MISSING_FLAGGED=%d", attrMissing)
	t.Logf("POSITION_PRESENT=%d", positionPresent)
	t.Logf("SITE_ONLY_IN_ALL=%d", siteOnlyInAll)

	// ---- 断言 ----
	assert.Equal(t, 0, shadowInDirect, "影子角色（member/site_member）不得算直属")
	assert.Equal(t, 0, shadowInAll, "影子角色不得进入全体成员")
	assert.Equal(t, 0, shadowRoleSet, "影子行的 merchant_role 必须为空")
	assert.Equal(t, 1, directInDirect, "真直属（merchant_staff）必须在 direct")
	assert.Equal(t, 1, directInAll, "真直属必须在 all")
	assert.Equal(t, 1, techInDirect, "商户级师傅必须在 direct（D6.2）")
	assert.Equal(t, 1, techInAll, "商户级师傅必须在 all（D6.2）")
	assert.Equal(t, 1, obsoleteHidden, "停用/废止/已删账号必须不可见（D6.3）")
	assert.Equal(t, 1, hasIAMTrue, "有 IAM 账号的行 has_iam=true")
	assert.Equal(t, 1, hasIAMFalse, "无 IAM 账号的行 has_iam=false")
	assert.Equal(t, 1, attrMissing, "nil 归属行 attribution_missing=true")
	assert.Equal(t, 1, positionPresent, "users.position 必须透传到响应（D6.4）")
	assert.Equal(t, 1, siteOnlyInAll, "网点成员只出现在 all")
}
