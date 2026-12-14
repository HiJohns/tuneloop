package handlers

// #2687 R3（#3257 翻转）：商户级邀请绑定写入 IAM 的关系角色必须落在白名单
// （OWNER / ADMIN / STAFF / member；`repair_technician` 已于 #3257 移出）。
//
// 根因：`toIAMRole` 只是业务码 → 关系角色的**映射**，未知码原样返回（`member`
// 等默认邀请码），直接写入 IAM 会污染 user_org_relations 并让 `GetBusinessRole`
// 的判定面失效（#2687 数据侧实测存在 `member` / `repair_technician` 行）。
// #3257 起映射层对未知码返回空串、写入口 fail-closed 拒绝；技师邀请的关系角色取
// STAFF（技师身份只写 functional_roles）。
//
// 断言面向 fake IAM 捕获的**真实 bind payload**（不是 handler 返回值）——
// 错写入 IAM 才是本缺陷的形态（同 #2540 口径）。

import (
	"fmt"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// bindRoleCases2687：邀请业务角色码 → 期望写入 IAM 的关系角色。
var bindRoleCases2687 = []struct {
	inviteRole string
	kind       string
	wantBind   string
}{
	{inviteRole: "member", kind: "merchant_member", wantBind: services.IAMRoleStaff},
	{inviteRole: "merchant_member", kind: "merchant_member", wantBind: services.IAMRoleStaff},
	{inviteRole: "merchant_staff", kind: "merchant_member", wantBind: services.IAMRoleStaff},
	{inviteRole: "repair_technician", kind: "repair_technician", wantBind: services.IAMRoleStaff},
	{inviteRole: "merchant_admin", kind: "merchant_member", wantBind: services.IAMRoleOwner},
	{inviteRole: "site_admin", kind: "merchant_member", wantBind: services.IAMRoleAdmin},
	{inviteRole: "user", kind: "merchant_member", wantBind: services.IAMRoleStaff},
}

func TestBindInvitee_NormalizesIAMRelationRole_2687(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	f := installFakeIAM2540(t)

	merchantOrgID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID:       uuid.NewString(),
		TenantID: merchantOrgID,
		OrgID:    merchantOrgID,
		Name:     "merchant-2687",
		AdminUID: uuid.NewString(), // admin_uid 为 uuid 列，空串会 SQLSTATE 22P02
		Status:   "active",
	}).Error)

	whitelist := services.IAMRelationRoles
	nonWhitelist := 0

	for _, c := range bindRoleCases2687 {
		c := c
		t.Run(c.inviteRole, func(t *testing.T) {
			user := models.User{
				ID:       uuid.NewString(),
				IAMSub:   "iam-sub-2687-" + uuid.NewString()[:8],
				TenantID: merchantOrgID,
				OrgID:    merchantOrgID,
				Name:     "邀请对象 " + c.inviteRole,
				Status:   "active",
			}
			require.NoError(t, db.Create(&user).Error)
			require.NotEmpty(t, user.IAMSub)

			invite := &models.StaffInvite{
				ID:       uuid.NewString(),
				TenantID: merchantOrgID,
				OrgID:    merchantOrgID,
				SiteID:   nil, // 商户级邀请：绑定到商户根组织
				Kind:     c.kind,
				Role:     c.inviteRole,
				Status:   "accepted",
			}

			before := len(f.bindRoles())
			err := bindInvitee(db, invite, &user, inviteBindOpts{})
			require.NoError(t, err, "bindInvitee 必须成功（role=%s）", c.inviteRole)

			roles := f.bindRoles()
			require.Greater(t, len(roles), before, "必须产生一次 bind 调用（role=%s）", c.inviteRole)
			got := roles[len(roles)-1]

			_, inWhitelist := whitelist[got]
			if !inWhitelist {
				nonWhitelist++
			}
			fmt.Printf("BIND_CASE=%s bind=%s in_whitelist=%d want=%s ok=%d\n",
				c.inviteRole, got, map[bool]int{true: 1, false: 0}[inWhitelist], c.wantBind,
				map[bool]int{true: 1, false: 0}[got == c.wantBind])

			require.Equal(t, c.wantBind, got, "邀请角色 %s 写入 IAM 的关系角色不符", c.inviteRole)
			// #3257：业务码泄漏的判据改为「payload ∈ IAMRelationRoles」——
			// `member` 已是合法关系角色值，不能再作为「业务码泄漏」的判据。
			require.Contains(t, []string{services.IAMRoleOwner, services.IAMRoleAdmin, services.IAMRoleStaff, services.IAMRoleMember},
				got, "邀请角色 %s 的关系角色 %q 不在写侧白名单内", c.inviteRole, got)
		})
	}

	fmt.Printf("BIND_TOTAL=%d\n", len(bindRoleCases2687))
	fmt.Printf("BIND_NON_WHITELIST=%d\n", nonWhitelist)
	require.Equal(t, 0, nonWhitelist, "所有 bind payload 的关系角色必须落在白名单")
}
