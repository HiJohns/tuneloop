package handlers

// #3685：网点管理员/员工以 IAM sub 调用 GET /api/staff/members 的回归测试。
//
// 生产 JWT 的 sub（IAM 主体）与本地 users.id 不相等，staff_members.user_id 存的是
// 本地 users.id。List 必须先复用 resolveLocalUserIDForScope(ctx, db, sub) 解析，
// 再查 site_members；否则网点角色会误报 403「你不在任何网点中」。
//
// 证据 token 由本用例 t.Logf 输出，runner（scripts/verify-3685.sh r1）从
// go test -v 日志提取——token 先输出再断言，保证修前红时 token 仍可读。

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func intFlag3685(b bool) int {
	if b {
		return 1
	}
	return 0
}

func staffRows3685(resp map[string]interface{}) (float64, map[string]map[string]interface{}) {
	rows := map[string]map[string]interface{}{}
	data, ok := resp["data"].(map[string]interface{})
	if !ok {
		return 0, rows
	}
	total, _ := data["total"].(float64)
	list, _ := data["list"].([]interface{})
	for _, it := range list {
		row, ok := it.(map[string]interface{})
		if !ok {
			continue
		}
		if id, ok := row["user_id"].(string); ok {
			rows[id] = row
		}
	}
	return total, rows
}

func staffNoSite403_3685(code int, resp map[string]interface{}) int {
	if code != http.StatusForbidden {
		return 0
	}
	c, _ := resp["code"].(float64)
	m, _ := resp["message"].(string)
	return intFlag3685(int(c) == 40300 && m == "你不在任何网点中")
}

// TestStaffMembersIamSub3685 覆盖「JWT sub ≠ 本地 users.id」的网点管理员/员工、
// 本地 id 回退，以及无网点用户与未知 sub 的 fail-closed 403。
func TestStaffMembersIamSub3685(t *testing.T) {
	f := newStaffFixture2386(t)
	base := time.Now().Add(-24 * time.Hour)

	admin := f.user(t, "siteadmin", "ADMIN")
	member := f.user(t, "sitemember", "site_member")
	other := f.user(t, "othersite", "site_member")
	noSite := f.user(t, "nosite", "site_member")
	f.siteMember(t, f.siteA, admin, "site_admin", []string{"site_admin"}, base)
	f.siteMember(t, f.siteA, member, "site_member", []string{"site_member"}, base)
	f.siteMember(t, f.siteB, other, "site_member", []string{"site_member"}, base)

	iamSubDiffers := intFlag3685(admin.ID != "" && admin.IAMSub != "" && admin.ID != admin.IAMSub)
	var rawCount int64
	require.NoError(t, f.db.Table("site_members").Where("user_id = ?", admin.IAMSub).Count(&rawCount).Error)
	negativeRawEmpty := intFlag3685(rawCount == 0)
	resolvedLocalMatch := intFlag3685(resolveLocalUserIDForScope(context.Background(), f.db, admin.IAMSub) == admin.ID)

	// 网点管理员：actor 只带 IAM sub，不带本地 users.id。
	rAdmin := staffRouter2386(f.tenantID, f.siteA.OrgID, admin.IAMSub, "ADMIN")
	codeAdmin, respAdmin := getStaffMembers2386(t, rAdmin, "/staff/members?scope=all&page_size=50")
	totalAdmin, rowsAdmin := staffRows3685(respAdmin)
	siteAdmin200 := intFlag3685(codeAdmin == http.StatusOK)
	siteAdminTotal := int(totalAdmin)
	siteAdminSelfVisible := intFlag3685(rowsAdmin[admin.ID] != nil)
	siteMemberVisible := intFlag3685(rowsAdmin[member.ID] != nil)
	crossSiteHidden := intFlag3685(codeAdmin == http.StatusOK && rowsAdmin[other.ID] == nil)

	// 网点员工：同样只带 IAM sub。
	rMember := staffRouter2386(f.tenantID, f.siteA.OrgID, member.IAMSub, "STAFF")
	codeMember, _ := getStaffMembers2386(t, rMember, "/staff/members?scope=all&page_size=50")
	siteMember200 := intFlag3685(codeMember == http.StatusOK)

	// 本地 users.id 回退仍需兼容。
	rLocal := staffRouter2386(f.tenantID, f.siteA.OrgID, admin.ID, "ADMIN")
	codeLocal, _ := getStaffMembers2386(t, rLocal, "/staff/members?scope=all&page_size=50")
	localFallback200 := intFlag3685(codeLocal == http.StatusOK)

	// 无网点用户：fail-closed 403 既有文案。
	rNoSite := staffRouter2386(f.tenantID, f.siteA.OrgID, noSite.IAMSub, "ADMIN")
	codeNoSite, respNoSite := getStaffMembers2386(t, rNoSite, "/staff/members?scope=all&page_size=50")
	noSite403 := staffNoSite403_3685(codeNoSite, respNoSite)

	// 未知 sub：本地无映射，fail-closed 403 既有文案。
	rUnknown := staffRouter2386(f.tenantID, f.siteA.OrgID, uuid.New().String(), "ADMIN")
	codeUnknown, respUnknown := getStaffMembers2386(t, rUnknown, "/staff/members?scope=all&page_size=50")
	unknown403 := staffNoSite403_3685(codeUnknown, respUnknown)

	// token 先输出，再断言。
	t.Logf("IAM_SUB_DIFFERS_LOCAL_ID=%d", iamSubDiffers)
	t.Logf("NEGATIVE_RAW_SUB_LOOKUP_EMPTY=%d", negativeRawEmpty)
	t.Logf("RESOLVED_LOCAL_ID_MATCH=%d", resolvedLocalMatch)
	t.Logf("SITE_ADMIN_IAMSUB_200=%d", siteAdmin200)
	t.Logf("SITE_ADMIN_TOTAL=%d", siteAdminTotal)
	t.Logf("SITE_ADMIN_SELF_VISIBLE=%d", siteAdminSelfVisible)
	t.Logf("SITE_MEMBER_VISIBLE=%d", siteMemberVisible)
	t.Logf("CROSS_SITE_HIDDEN=%d", crossSiteHidden)
	t.Logf("SITE_MEMBER_IAMSUB_200=%d", siteMember200)
	t.Logf("LOCAL_ID_FALLBACK_200=%d", localFallback200)
	t.Logf("NO_SITE_403=%d", noSite403)
	t.Logf("UNKNOWN_SUB_403=%d", unknown403)

	// 断言。
	assert.Equal(t, 1, iamSubDiffers, "fixture must model JWT sub != local users.id")
	assert.Equal(t, 1, negativeRawEmpty, "raw site_members.user_id = IAM sub must match 0 rows")
	assert.Equal(t, 1, resolvedLocalMatch, "resolveLocalUserIDForScope must map IAM sub to local id")
	assert.Equal(t, 1, siteAdmin200, "site_admin with IAM sub must get 200")
	assert.Equal(t, 2, siteAdminTotal, "site_admin sees exactly siteA's two members")
	assert.Equal(t, 1, siteAdminSelfVisible, "site_admin must see self")
	assert.Equal(t, 1, siteMemberVisible, "site_admin must see siteA member")
	assert.Equal(t, 1, crossSiteHidden, "site_admin must not see siteB member")
	assert.Equal(t, 1, siteMember200, "site_member with IAM sub must get 200")
	assert.Equal(t, 1, localFallback200, "local users.id fallback must still get 200")
	assert.Equal(t, 1, noSite403, "user without site membership must get 403 40300 你不在任何网点中")
	assert.Equal(t, 1, unknown403, "unknown IAM sub must get 403 40300 你不在任何网点中")
}
