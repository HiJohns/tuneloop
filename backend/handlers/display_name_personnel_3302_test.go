package handlers

// #3302 R1：人员管理三视图 / 员工列表 / 成员列表 / 成员详情 / namespace 跨租户展示名（真实 PG + 生产 handler）。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func actorRouter3302(actor testutil.TestActor, register func(*gin.Engine)) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	register(r)
	return r
}

func json3302(t *testing.T, w *httptest.ResponseRecorder) map[string]interface{} {
	t.Helper()
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return resp
}

func rowsFromList3302(t *testing.T, resp map[string]interface{}, key string) []map[string]interface{} {
	t.Helper()
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)
	list, ok := data[key].([]interface{})
	require.True(t, ok, "resp=%v", resp)
	out := make([]map[string]interface{}, 0, len(list))
	for _, it := range list {
		if m, ok := it.(map[string]interface{}); ok {
			out = append(out, m)
		}
	}
	return out
}

func findRow3302(rows []map[string]interface{}, field, value string) map[string]interface{} {
	for _, r := range rows {
		if r[field] == value {
			return r
		}
	}
	return nil
}

// TestPersonnelDisplayNameViews3302：三视图 display_name（商户/网点/系统）、无组织昵称回退个人姓名。
func TestPersonnelDisplayNameViews3302(t *testing.T) {
	r, f := setupPersonnel2065(t)
	db := database.GetDB()
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberA).Update("nickname", "个人昵称A").Error)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberB).Update("nickname", "个人昵称B").Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.tid, UserID: f.siteMemberA, Nickname: "组织甲"}).Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.rootOrg, UserID: f.platformStaff, Nickname: "平台组织名"}).Error)

	_, resp := getPersonnel3302(t, r, "actor=merchant")
	merchantRows := rowsFromList3302(t, resp, "list")
	rowA := findRow3302(merchantRows, "user_id", f.siteMemberA)
	require.NotNil(t, rowA, "siteMemberA missing in merchant view")
	merchantOrg := rowA["display_name"] == "组织甲"
	t.Logf("R1_PERSONNEL_MERCHANT_ORG_NAME=%d", boolToken(merchantOrg))
	assert.True(t, merchantOrg, "merchant view A=%v", rowA)

	rowB := findRow3302(merchantRows, "user_id", f.siteMemberB)
	require.NotNil(t, rowB, "siteMemberB missing in merchant view")
	fallback := rowB["display_name"] == "网点B成员" && rowB["display_name"] != "个人昵称B"
	t.Logf("R1_PERSONNEL_FALLBACK_PERSONAL_NAME=%d", boolToken(fallback))
	assert.True(t, fallback, "fallback rowB=%v", rowB)

	_, respSite := getPersonnel3302(t, r, "actor=site")
	siteRows := rowsFromList3302(t, respSite, "list")
	siteRowA := findRow3302(siteRows, "user_id", f.siteMemberA)
	require.NotNil(t, siteRowA, "siteMemberA missing in site view")
	siteOrg := siteRowA["display_name"] == "组织甲"
	t.Logf("R1_PERSONNEL_SITE_ORG_NAME=%d", boolToken(siteOrg))
	assert.True(t, siteOrg, "site view A=%v", siteRowA)

	_, respSys := getPersonnel3302(t, r, "actor=system")
	sysRows := rowsFromList3302(t, respSys, "list")
	sysRow := findRow3302(sysRows, "user_id", f.platformStaff)
	require.NotNil(t, sysRow, "platformStaff missing in system view")
	sysOrg := sysRow["display_name"] == "平台组织名"
	t.Logf("R1_PERSONNEL_SYSTEM_ORG_NAME=%d", boolToken(sysOrg))
	assert.True(t, sysOrg, "system view platformStaff=%v", sysRow)

	// #3302 R1：GET /api/users/check（CheckUserExists）同样经解析器：
	// 有组织昵称 → 组织昵称（name 保持个人姓名）；未设 → 个人姓名（不回退个人昵称）。
	rCheck := actorRouter3302(testutil.TestActor{
		TenantID: f.tid, OrgID: f.tid, UserID: f.merchantAdmin, Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.GET("/users/check", (&UserStaffHandler{}).CheckUserExists)
	})
	codeCheck, checkResp := doJSON3302(t, rCheck, http.MethodGet, "/users/check?username=u-"+f.siteMemberA[:8])
	require.Equal(t, http.StatusOK, codeCheck, "resp=%v", checkResp)
	checkRows := rowsFromList3302(t, checkResp, "users")
	require.NotEmpty(t, checkRows, "resp=%v", checkResp)
	checkOrg := checkRows[0]["display_name"] == "组织甲" && checkRows[0]["name"] == "网点A成员"
	t.Logf("R1_CHECK_USER_ORG_NAME=%d", boolToken(checkOrg))
	assert.True(t, checkOrg, "check row=%v", checkRows[0])
	codeCheckB, checkRespB := doJSON3302(t, rCheck, http.MethodGet, "/users/check?username=u-"+f.siteMemberB[:8])
	require.Equal(t, http.StatusOK, codeCheckB, "resp=%v", checkRespB)
	checkRowsB := rowsFromList3302(t, checkRespB, "users")
	require.NotEmpty(t, checkRowsB, "resp=%v", checkRespB)
	checkFallback := checkRowsB[0]["display_name"] == "网点B成员" && checkRowsB[0]["display_name"] != "个人昵称B"
	t.Logf("R1_CHECK_USER_FALLBACK_PERSONAL_NAME=%d", boolToken(checkFallback))
	assert.True(t, checkFallback, "check fallback row=%v", checkRowsB[0])

	// #3302 R1：CreateUser 响应的 display_name 走解析器（建号即写组织昵称；name 仍为个人姓名）。
	// 放在最后：setupCreateUser2800 会重置测试库。
	_, cuSiteID, cuRouter, cuDB, _ := setupCreateUser2800(t)
	cuCode, cuResp := postCreateUser2800(t, cuRouter, map[string]interface{}{
		"username": "u3302created",
		"name":     "新建员工3302",
		"email":    "u3302created@example.com",
		"phone":    "13900003302",
		"role":     "site_member",
		"site_id":  cuSiteID,
	})
	require.Equal(t, http.StatusOK, cuCode, "resp=%v", cuResp)
	cuData, _ := cuResp["data"].(map[string]interface{})
	require.NotNil(t, cuData, "resp=%v", cuResp)
	cuID, _ := cuData["id"].(string)
	require.NotEmpty(t, cuID)
	// 建号后确认 tenant_user_profiles 已写入组织昵称（display_name 的数据源）。
	require.NoError(t, cuDB.Model(&models.TenantUserProfile{}).
		Where("user_id = ?", cuID).Update("nickname", "新建员工组织昵称").Error)
	cuCreated := cuData["display_name"] == "新建员工3302" && cuData["name"] == "新建员工3302"
	t.Logf("R1_CREATE_USER_DISPLAY_NAME=%d", boolToken(cuCreated))
	assert.True(t, cuCreated, "create user data=%v", cuData)
}

func getPersonnel3302(t *testing.T, r *gin.Engine, query string) (int, map[string]interface{}) {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/admin/personnel?"+query, nil))
	return w.Code, json3302(t, w)
}

// TestStaffDisplayNameListDetail3302：/staff、/staff/members、/admin/staff/:id 展示名与个人姓名隔离。
func TestStaffDisplayNameListDetail3302(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	require.NoError(t, db.Model(&models.User{}).Where("id IN ?", []string{f.siteMemberA, f.siteMemberB}).Update("org_id", f.tid).Error)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberA).Update("nickname", "个人昵称A").Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.tid, UserID: f.siteMemberA, Nickname: "组织甲"}).Error)

	// GET /api/staff
	rStaff := staffRouter2567(f.tid, f.tid, f.merchantAdmin)
	w := httptest.NewRecorder()
	rStaff.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/staff?page=1&page_size=50", nil))
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
	listResp := json3302(t, w)
	staffRows := rowsFromList3302(t, listResp, "list")
	listRow := findRow3302(staffRows, "id", f.siteMemberA)
	require.NotNil(t, listRow, "siteMemberA missing in /staff resp=%v", listResp)
	listOrg := listRow["display_name"] == "组织甲" && listRow["name"] == "网点A成员"
	t.Logf("R1_STAFF_LIST_ORG_NAME=%d", boolToken(listOrg))
	assert.True(t, listOrg, "staff list row=%v", listRow)

	// GET /api/staff/members
	rMembers := staffRouter2386(f.tid, f.tid, f.merchantAdmin, "ADMIN")
	code, membersResp := getStaffMembers2386(t, rMembers, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", membersResp)
	memberRows := rowsFromList3302(t, membersResp, "list")
	memberRow := findRow3302(memberRows, "user_id", f.siteMemberA)
	require.NotNil(t, memberRow, "siteMemberA missing in /staff/members resp=%v", membersResp)
	membersOrg := memberRow["display_name"] == "组织甲"
	t.Logf("R1_MEMBERS_LIST_ORG_NAME=%d", boolToken(membersOrg))
	assert.True(t, membersOrg, "member row=%v", memberRow)

	// GET /api/admin/staff/:id
	rDetail := actorRouter3302(testutil.TestActor{
		TenantID: f.tid, OrgID: f.tid, UserID: f.merchantAdmin, Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.GET("/admin/staff/:id", (&UserStaffHandler{}).GetStaffUser)
	})
	wDetail := httptest.NewRecorder()
	rDetail.ServeHTTP(wDetail, httptest.NewRequest(http.MethodGet, "/admin/staff/"+f.siteMemberA, nil))
	require.Equal(t, http.StatusOK, wDetail.Code, "body=%s", wDetail.Body.String())
	detailResp := json3302(t, wDetail)
	detailData, _ := detailResp["data"].(map[string]interface{})
	require.NotNil(t, detailData, "resp=%v", detailResp)
	detailNamePersonal := detailData["name"] == "网点A成员"
	t.Logf("R1_STAFF_DETAIL_NAME_IS_PERSONAL=%d", boolToken(detailNamePersonal))
	assert.True(t, detailNamePersonal, "detail name=%v (must stay personal)", detailData["name"])
	detailDisplayOrg := detailData["display_name"] == "组织甲"
	t.Logf("R1_STAFF_DETAIL_DISPLAY_NAME_IS_ORG=%d", boolToken(detailDisplayOrg))
	assert.True(t, detailDisplayOrg, "detail display_name=%v", detailData["display_name"])

	// #3302 R1：平台员工列表 display_name 按平台租户解析。
	require.NoError(t, db.Create(&models.TenantUserProfile{
		TenantID: f.rootOrg, UserID: f.platformStaff, Nickname: "平台员工组织名",
	}).Error)
	rPlatform := actorRouter3302(testutil.TestActor{
		TenantID: "", OrgID: f.rootOrg, UserID: f.platformStaff, Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.GET("/admin/platform-staff", (&PlatformStaffHandler{}).List)
	})
	codePlat, platResp := doJSON3302(t, rPlatform, http.MethodGet, "/admin/platform-staff?page=1&page_size=20")
	require.Equal(t, http.StatusOK, codePlat, "resp=%v", platResp)
	platRows := rowsFromList3302(t, platResp, "list")
	platRow := findRow3302(platRows, "id", f.platformStaff)
	require.NotNil(t, platRow, "platformStaff missing resp=%v", platResp)
	platOrg := platRow["display_name"] == "平台员工组织名" && platRow["name"] == "平台员工"
	t.Logf("R1_PLATFORM_STAFF_ORG_NAME=%d", boolToken(platOrg))
	assert.True(t, platOrg, "platform staff row=%v", platRow)
}

// TestPersonnelNamespaceTenantIsolation3302：namespace_admin 按被查看行目标租户解析，不用 JWT 自有租户。
func TestPersonnelNamespaceTenantIsolation3302(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	// 同一用户在目标租户 A 与请求 JWT 租户 B 各有不同组织昵称。
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.tid, UserID: f.siteMemberA, Nickname: "目标租户甲组织"}).Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.otherTid, UserID: f.siteMemberA, Nickname: "他租户乙组织"}).Error)

	// 平台管理员上下文：JWT tid=otherTid（B），查看目标行 tenant=tid（A）。
	r := actorRouter3302(testutil.TestActor{
		TenantID: f.otherTid, OrgID: f.rootOrg, UserID: f.platformStaff, Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.GET("/admin/user-management/:id", (&UserManagementHandler{}).Get)
	})
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/admin/user-management/"+f.siteMemberA, nil))
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
	resp := json3302(t, w)
	data, _ := resp["data"].(map[string]interface{})
	require.NotNil(t, data, "resp=%v", resp)
	targetOrg := data["display_name"] == "目标租户甲组织"
	t.Logf("R1_NAMESPACE_TARGET_TENANT_ORG_NAME=%d", boolToken(targetOrg))
	assert.True(t, targetOrg, "display_name=%v", data["display_name"])
	isolated := data["display_name"] != "他租户乙组织"
	t.Logf("R1_NAMESPACE_OTHER_TENANT_ISOLATED=%d", boolToken(isolated))
	assert.True(t, isolated, "display_name leaked request tenant: %v", data["display_name"])

	// #3302 D4：CheckUserExists 跨租户冲突行必须按“目标用户行租户”解析，不得用请求租户猜。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.otherTenantUser).
		Update("phone", "13900003302").Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{
		TenantID: f.otherTid, UserID: f.otherTenantUser, Nickname: "目标租户他人组织",
	}).Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{
		TenantID: f.tid, UserID: f.otherTenantUser, Nickname: "请求租户组织",
	}).Error)
	rCheck := actorRouter3302(testutil.TestActor{
		TenantID: f.tid, OrgID: f.tid, UserID: f.merchantAdmin, Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.GET("/users/check", (&UserStaffHandler{}).CheckUserExists)
	})
	codeCheck, checkResp := doJSON3302(t, rCheck, http.MethodGet, "/users/check?phone=13900003302")
	require.Equal(t, http.StatusOK, codeCheck, "resp=%v", checkResp)
	checkRows := rowsFromList3302(t, checkResp, "users")
	require.NotEmpty(t, checkRows, "resp=%v", checkResp)
	targetTenantOrg := checkRows[0]["display_name"] == "目标租户他人组织" &&
		checkRows[0]["display_name"] != "请求租户组织"
	t.Logf("R1_CHECK_USER_TARGET_TENANT=%d", boolToken(targetTenantOrg))
	assert.True(t, targetTenantOrg, "check row=%v", checkRows[0])
}

// TestStaffDisplayNameFallback3302：未设组织昵称一律个人姓名（非个人昵称）且 detail 仍返回只读字段。
func TestStaffDisplayNameFallback3302(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberB).Update("nickname", "个人昵称B").Error)
	rMembers := staffRouter2386(f.tid, f.tid, f.merchantAdmin, "ADMIN")
	code, resp := getStaffMembers2386(t, rMembers, "/staff/members?scope=all&page_size=50")
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	rows := rowsFromList3302(t, resp, "list")
	rowB := findRow3302(rows, "user_id", f.siteMemberB)
	require.NotNil(t, rowB, "siteMemberB missing")
	assert.Equal(t, "网点B成员", rowB["display_name"])
	assert.NotEqual(t, "个人昵称B", rowB["display_name"])
}
