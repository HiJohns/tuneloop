package handlers

// #2703 R3/R4：详情读路径返回成员关系多角色 + 改角色时镜像基线不降级。
//
// R3（读）：users.roles=[] 且 site_members.roles=["site_member","repair_technician"] 时，
//   GET /admin/staff/:id 必须返回 2 个角色（旧实现只回退单值 → 1 个）；
//   镜像非空时镜像优先（#2626 D1 权威）；读路径不得回写镜像；纯顾客不返回角色。
// R4（写）：改主角色时镜像基线 = 既有镜像 ∪ users.role ∪ site_members.roles ∪ newRole，
//   只保留规范码；不得因为「存量镜像为空」而丢掉既有功能角色。
//
// Token lines 用 fmt.Printf 输出，供 scripts/verify-2703.sh grep。

import (
	"fmt"
	"net/http"
	"sort"
	"strings"
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func flagRoleSet2703(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func rolesFromResp2703(data map[string]interface{}) []string {
	raw, ok := data["roles"].([]interface{})
	if !ok {
		return nil
	}
	out := make([]string, 0, len(raw))
	for _, item := range raw {
		if s, ok := item.(string); ok && strings.TrimSpace(s) != "" {
			out = append(out, strings.TrimSpace(s))
		}
	}
	return out
}

func contains2703(list []string, want string) bool {
	for _, v := range list {
		if v == want {
			return true
		}
	}
	return false
}

// TestStaffDetailRoles2703 对应矩阵 R3。
func TestStaffDetailRoles2703(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	r := staffRouter2526(f)

	mkUser := func(role string, roles []string, name string) string {
		id := uuid.New().String()
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: id, TenantID: f.tid, OrgID: f.tid,
			Username: "u-" + id[:8], Name: name, Role: role, Roles: roles, Status: "active",
		}).Error)
		return id
	}

	// 目标行：空镜像 + 单个网点 membership 的集合（生产主诉形态）。
	targetID := mkUser("repair_technician", nil, "空镜像多角色师傅")
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.tid, SiteID: f.siteA, UserID: targetID,
		Role: "site_member", Roles: []string{"site_member", "repair_technician"}, Status: "active",
	}).Error)

	// 对照组：镜像非空（[site_admin]），本地成员集合不同 → 镜像必须胜出。
	mirrorID := mkUser("site_admin", []string{"site_admin"}, "镜像优先样本")
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.tid, SiteID: f.siteA, UserID: mirrorID,
		Role: "site_member", Roles: []string{"site_member", "repair_technician"}, Status: "active",
	}).Error)

	// 负例：纯顾客（role=USER，无 membership）→ 不得返回任何角色。
	customerID := mkUser("USER", nil, "纯顾客无角色")

	target := serveStaff2526(t, r, http.MethodGet, "/admin/staff/"+targetID, "merchant", nil)
	require.Equal(t, http.StatusOK, target.status, "详情必须 200")
	targetRoles := rolesFromResp2703(target.data)
	primary, _ := target.data["role"].(string)

	mirror := serveStaff2526(t, r, http.MethodGet, "/admin/staff/"+mirrorID, "merchant", nil)
	require.Equal(t, http.StatusOK, mirror.status)
	mirrorRoles := rolesFromResp2703(mirror.data)

	customer := serveStaff2526(t, r, http.MethodGet, "/admin/staff/"+customerID, "merchant", nil)
	// 纯顾客对员工接口不可见时返回 404（存在性不泄漏）；两种结果都不得带角色。
	require.Contains(t, []int{http.StatusOK, http.StatusNotFound}, customer.status)
	customerRoles := rolesFromResp2703(customer.data)

	// 读路径不得回写镜像。
	var mirrorAfter string
	require.NoError(t, db.Raw("SELECT roles::text FROM users WHERE id = ?", targetID).Scan(&mirrorAfter).Error)

	readNoWriteback := 0
	if strings.TrimSpace(mirrorAfter) == "[]" || strings.TrimSpace(mirrorAfter) == "" {
		readNoWriteback = 1
	}

	require.Len(t, targetRoles, 2, "空镜像 + 成员集合 2 项 → 详情必须返回 2 个角色，实际 %v", targetRoles)
	require.True(t, contains2703(targetRoles, "site_member"))
	require.True(t, contains2703(targetRoles, "repair_technician"))
	require.Equal(t, "repair_technician", strings.TrimSpace(primary))

	require.Equal(t, []string{"site_admin"}, mirrorRoles, "镜像非空时必须镜像优先（#2626 D1）")
	require.Empty(t, customerRoles, "纯顾客不得返回角色集合")
	require.Equal(t, 1, readNoWriteback, "读路径不得回写 users.roles")

	fmt.Printf("DETAIL_HTTP=%d\n", target.status)
	fmt.Printf("DETAIL_ROLES_COUNT=%d\n", len(targetRoles))
	fmt.Printf("DETAIL_HAS_SITE_MEMBER=%d\n", flagRoleSet2703(contains2703(targetRoles, "site_member")))
	fmt.Printf("DETAIL_HAS_REPAIR=%d\n", flagRoleSet2703(contains2703(targetRoles, "repair_technician")))
	fmt.Printf("DETAIL_PRIMARY=%s\n", strings.TrimSpace(primary))
	fmt.Printf("MIRROR_WINS_COUNT=%d\n", len(mirrorRoles))
	fmt.Printf("MIRROR_WINS_VALUE=%s\n", strings.Join(mirrorRoles, ","))
	fmt.Printf("READ_NO_WRITEBACK=%d\n", readNoWriteback)
	fmt.Printf("NEG_CUSTOMER_HTTP=%d\n", customer.status)
	fmt.Printf("NEG_CUSTOMER_ROLES_COUNT=%d\n", len(customerRoles))
}

// TestStaffUpdateMirrorBaseline2703 对应矩阵 R4。
func TestStaffUpdateMirrorBaseline2703(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	r := staffRouter2526(f)

	targetID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: targetID, IAMSub: "", TenantID: f.tid, OrgID: f.tid,
		Username: "u-" + targetID[:8], Name: "空镜像改角色样本", Role: "repair_technician", Roles: []string{}, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.tid, SiteID: f.siteA, UserID: targetID,
		Role: "site_member", Roles: []string{"site_member", "repair_technician"}, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: f.tid, SiteID: f.siteB, UserID: targetID,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)

	resp := serveStaff2526(t, r, http.MethodPut, "/users/"+targetID, "merchant", map[string]interface{}{"role": "site_admin"})
	require.Equal(t, http.StatusOK, resp.status, "改角色必须 200")

	var mirror struct {
		Role  string
		Roles string
	}
	require.NoError(t, db.Raw("SELECT role, roles::text AS roles FROM users WHERE id = ?", targetID).Scan(&mirror).Error)

	mirrorRoles := parseRolesList(mirror.Roles)
	sort.SliceStable(mirrorRoles, func(i, j int) bool { return false }) // 保留写入顺序

	var siteRows []struct {
		SiteID    string
		RolesJSON string
	}
	require.NoError(t, db.Raw(
		"SELECT site_id, roles::text AS roles_json FROM site_members WHERE user_id = ? ORDER BY site_id",
		targetID,
	).Scan(&siteRows).Error)
	require.Len(t, siteRows, 2)

	rolesBySite := make(map[string][]string, 2)
	for _, row := range siteRows {
		rolesBySite[row.SiteID] = parseRolesList(row.RolesJSON)
	}

	mirrorCSV := strings.Join(mirrorRoles, ",")
	siteACSV := strings.Join(rolesBySite[f.siteA], ",")
	siteBCSV := strings.Join(rolesBySite[f.siteB], ",")

	oldSingle := 0
	if len(mirrorRoles) == 1 {
		oldSingle = 1
	}

	fmt.Printf("UPDATE_HTTP=%d\n", resp.status)
	fmt.Printf("USERS_MIRROR_ROLES=%s\n", mirrorCSV)
	fmt.Printf("USERS_MIRROR_PRIMARY=%s\n", mirror.Role)
	fmt.Printf("USERS_MIRROR_COUNT=%d\n", len(mirrorRoles))
	fmt.Printf("SITE_A_ROLES=%s\n", siteACSV)
	fmt.Printf("SITE_B_ROLES=%s\n", siteBCSV)
	fmt.Printf("OLD_SINGLE_MIRROR=%d\n", oldSingle)

	require.False(t, len(mirrorRoles) == 1, "镜像不得降级为单值")
	require.True(t, contains2703(mirrorRoles, "repair_technician"), "既有功能角色 repair_technician 不得被丢弃")
	require.Equal(t, "site_admin", mirror.Role, "主角色必须按 D4 派生为 site_admin")
}
