package handlers

// #3778：人员管理列表返回只读 display_name（工作场合展示名）。
// 真实 PG + 生产 handler：/staff/members 与 /staff 两端点。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func staffRowByUserID3778(t *testing.T, resp map[string]interface{}) map[string]map[string]interface{} {
	t.Helper()
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)
	list, ok := data["list"].([]interface{})
	require.True(t, ok, "resp=%v", resp)
	out := make(map[string]map[string]interface{}, len(list))
	for _, it := range list {
		row := it.(map[string]interface{})
		id, _ := row["user_id"].(string)
		if id == "" {
			id, _ = row["id"].(string)
		}
		out[id] = row
	}
	return out
}

func staffStr3778(row map[string]interface{}, key string) string {
	v, _ := row[key].(string)
	return v
}

// TestStaffMembersDisplayName3778：有组织昵称显示组织昵称、无昵称/清空回退个人姓名，
// 且 name 保持个人姓名、不回退个人昵称。
func TestStaffMembersDisplayName3778(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()

	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberA).Update("nickname", "个人昵称A").Error)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberB).Update("nickname", "个人昵称B").Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{
		TenantID: f.tid, UserID: f.siteMemberA, Nickname: "组织甲",
	}).Error)

	r := staffRouter2386(f.tid, f.tid, f.merchantAdmin, "ADMIN")
	code, resp := getStaffMembers2386(t, r, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows := staffRowByUserID3778(t, resp)
	rowA, ok := rows[f.siteMemberA]
	require.True(t, ok, "siteMemberA missing; resp=%v", resp)
	rowB, ok := rows[f.siteMemberB]
	require.True(t, ok, "siteMemberB missing; resp=%v", resp)

	orgShown := staffStr3778(rowA, "display_name") == "组织甲" && staffStr3778(rowA, "name") != "组织甲"
	t.Logf("R1_MEMBERS_ORG_NICKNAME_SHOWN=%d", boolToken(orgShown))
	assert.True(t, orgShown, "A display_name=%q name=%q", staffStr3778(rowA, "display_name"), staffStr3778(rowA, "name"))

	personalKept := staffStr3778(rowA, "name") == "网点A成员"
	t.Logf("R1_MEMBERS_PERSONAL_NAME_KEPT=%d", boolToken(personalKept))
	assert.True(t, personalKept, "A name=%q", staffStr3778(rowA, "name"))

	fallbackPersonal := staffStr3778(rowB, "display_name") == "网点B成员"
	t.Logf("R1_MEMBERS_FALLBACK_PERSONAL_NAME=%d", boolToken(fallbackPersonal))
	assert.True(t, fallbackPersonal, "B display_name=%q", staffStr3778(rowB, "display_name"))

	notPersonalNick := staffStr3778(rowB, "display_name") != "个人昵称B" && staffStr3778(rowA, "display_name") != "个人昵称A"
	t.Logf("R1_MEMBERS_NOT_PERSONAL_NICKNAME=%d", boolToken(notPersonalNick))
	assert.True(t, notPersonalNick, "A display_name=%q B display_name=%q", staffStr3778(rowA, "display_name"), staffStr3778(rowB, "display_name"))

	require.NoError(t, db.Where("tenant_id = ? AND user_id = ?", f.tid, f.siteMemberA).Delete(&models.TenantUserProfile{}).Error)
	code, resp = getStaffMembers2386(t, r, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows = staffRowByUserID3778(t, resp)
	rowA = rows[f.siteMemberA]
	require.NotNil(t, rowA)
	clearedFallback := staffStr3778(rowA, "display_name") == "网点A成员"
	t.Logf("R1_MEMBERS_CLEARED_FALLBACK=%d", boolToken(clearedFallback))
	assert.True(t, clearedFallback, "after clear display_name=%q", staffStr3778(rowA, "display_name"))
}

// TestStaffMembersDisplayNameTenantIsolation3778：同一用户在不同商户按请求租户解析，互不串号。
func TestStaffMembersDisplayNameTenantIsolation3778(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()

	otherSite := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{
		ID: otherSite, TenantID: f.otherTid, OrgID: f.otherTid, Name: "乙店网点", Type: "normal",
	}).Error)
	testfixtures.SeedTenantFK(t, db, f.otherTid)
	require.NoError(t, db.Create(&models.SiteMember{
		TenantID: f.otherTid, SiteID: otherSite, UserID: f.siteMemberA,
		Role: "STAFF", Roles: []string{"STAFF"}, Status: "active",
	}).Error)

	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.tid, UserID: f.siteMemberA, Nickname: "甲店昵称"}).Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.otherTid, UserID: f.siteMemberA, Nickname: "乙店昵称"}).Error)

	routerA := staffRouter2386(f.tid, f.tid, f.merchantAdmin, "ADMIN")
	code, respA := getStaffMembers2386(t, routerA, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", respA)
	rowsA := staffRowByUserID3778(t, respA)
	rowA, ok := rowsA[f.siteMemberA]
	require.True(t, ok, "tenant A missing siteMemberA; resp=%v", respA)
	tenantADisplay := staffStr3778(rowA, "display_name") == "甲店昵称"
	t.Logf("R1_TENANT_A_DISPLAY=%d", boolToken(tenantADisplay))
	assert.True(t, tenantADisplay, "A display_name=%q", staffStr3778(rowA, "display_name"))

	routerB := staffRouter2386(f.otherTid, f.otherTid, f.merchantAdmin, "ADMIN")
	code, respB := getStaffMembers2386(t, routerB, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", respB)
	rowsB := staffRowByUserID3778(t, respB)
	rowB, ok := rowsB[f.siteMemberA]
	require.True(t, ok, "tenant B missing siteMemberA; resp=%v", respB)
	tenantBDisplay := staffStr3778(rowB, "display_name") == "乙店昵称"
	t.Logf("R1_TENANT_B_DISPLAY=%d", boolToken(tenantBDisplay))
	assert.True(t, tenantBDisplay, "B display_name=%q", staffStr3778(rowB, "display_name"))

	isolated := staffStr3778(rowA, "display_name") != "乙店昵称" && staffStr3778(rowB, "display_name") != "甲店昵称"
	t.Logf("R1_TENANT_ISOLATION=%d", boolToken(isolated))
	assert.True(t, isolated, "A=%q B=%q", staffStr3778(rowA, "display_name"), staffStr3778(rowB, "display_name"))
}

// TestListStaffDisplayName3778：GET /api/staff（ListStaff）同步追加只读 display_name，name 保持个人姓名。
func TestListStaffDisplayName3778(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()

	require.NoError(t, db.Create(&models.TenantUserProfile{
		TenantID: f.tid, UserID: f.siteMemberA, Nickname: "组织甲",
	}).Error)
	// Make both site members visible in ListStaff's org scope for this actor.
	require.NoError(t, db.Model(&models.User{}).Where("id IN ?", []string{f.siteMemberA, f.siteMemberB}).Update("org_id", f.tid).Error)

	r := staffRouter2567(f.tid, f.tid, f.merchantAdmin)
	req := httptest.NewRequest(http.MethodGet, "/staff?page=1&page_size=50", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)
	list, ok := data["list"].([]interface{})
	require.True(t, ok, "resp=%v", resp)
	byID := map[string]map[string]interface{}{}
	for _, it := range list {
		item := it.(map[string]interface{})
		id, _ := item["id"].(string)
		byID[id] = item
	}
	rowA, ok := byID[f.siteMemberA]
	require.True(t, ok, "siteMemberA missing; resp=%v", resp)
	rowB, ok := byID[f.siteMemberB]
	require.True(t, ok, "siteMemberB missing; resp=%v", resp)

	orgShown := staffStr3778(rowA, "display_name") == "组织甲"
	t.Logf("R1_STAFF_LIST_ORG_NICKNAME_SHOWN=%d", boolToken(orgShown))
	assert.True(t, orgShown, "display_name=%q", staffStr3778(rowA, "display_name"))

	nameKept := staffStr3778(rowA, "name") == "网点A成员" && staffStr3778(rowB, "display_name") == "网点B成员"
	t.Logf("R1_STAFF_LIST_PERSONAL_NAME_KEPT=%d", boolToken(nameKept))
	assert.True(t, nameKept, "A name=%q B display_name=%q", staffStr3778(rowA, "name"), staffStr3778(rowB, "display_name"))
}
