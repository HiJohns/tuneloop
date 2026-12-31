package handlers

// #3302 R1：人员管理三视图 / 员工列表 / 成员列表 / 成员详情 / namespace 跨租户展示名（真实 PG + 生产 handler）。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// syncTenantNicknameOnInsert3302 安装一次性 BEFORE INSERT 触发器，把新写入的
// tenant_user_profiles.nickname 改写为指定值，用于证明 CreateUser 响应的
// display_name 确实经解析器读取 tenant_user_profiles（而不是直接回显 users.name）。
func syncTenantNicknameOnInsert3302(t *testing.T, db *gorm.DB, nickname string) {
	t.Helper()
	fn := "override_tup_3302_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	trg := "trg_" + fn
	require.NoError(t, db.Exec(`CREATE OR REPLACE FUNCTION `+fn+`() RETURNS trigger AS $$
BEGIN
	NEW.nickname := '`+nickname+`';
	RETURN NEW;
END;
$$ LANGUAGE plpgsql`).Error)
	require.NoError(t, db.Exec(`CREATE TRIGGER `+trg+` BEFORE INSERT ON tenant_user_profiles FOR EACH ROW EXECUTE FUNCTION `+fn+`()`).Error)
	t.Cleanup(func() {
		_ = db.Exec(`DROP TRIGGER IF EXISTS ` + trg + ` ON tenant_user_profiles`).Error
		_ = db.Exec(`DROP FUNCTION IF EXISTS ` + fn + `()`).Error
	})
}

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

	// #3302 R1 / Bug 5：CreateUser 响应的 display_name 必须来自解析器读取的
	// tenant_user_profiles（建号即写组织昵称，S2）；用一次性触发器把初值改成与
	// users.name 不同的值，证明 display_name 不是直接回显个人姓名。name 仍为个人姓名。
	// 放在最后：setupCreateUser2800 会重置测试库。
	cuTenantID, cuSiteID, cuRouter, cuDB, _ := setupCreateUser2800(t)
	syncTenantNicknameOnInsert3302(t, cuDB, "新建员工组织昵称")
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
	// 建号确认 tenant_user_profiles 已写入组织昵称（display_name 的数据源）。
	var profile models.TenantUserProfile
	require.NoError(t, cuDB.Where("user_id = ?", cuID).First(&profile).Error)
	profileWritten := profile.Nickname == "新建员工组织昵称"
	assert.True(t, profileWritten, "tenant_user_profiles nickname=%q", profile.Nickname)
	cuCreated := cuData["display_name"] == "新建员工组织昵称" && cuData["name"] == "新建员工3302"
	t.Logf("R1_CREATE_USER_DISPLAY_NAME=%d", boolToken(cuCreated))
	assert.True(t, cuCreated, "create user data=%v", cuData)

	// #3302 Round 4 Bug 2：POST /api/users 与 PUT /api/users/:id 的 409 冲突名单
	// 也必须经解析器：有组织昵称 → 组织昵称；未设 → 个人姓名（不回退个人昵称）；
	// name 保持个人姓名。每个冲突集合按行租户批量解析（无 N+1）。
	conflictOrgID := uuid.NewString()
	require.NoError(t, cuDB.Create(&models.User{
		ID: conflictOrgID, IAMSub: uuid.NewString(), TenantID: cuTenantID, OrgID: cuTenantID,
		Username: "u3302conflictorg", Name: "冲突组织员工", Nickname: "冲突个人昵称甲",
		Phone: "13933020311", Email: "conflictorg@example.com", Role: "member", Status: "active",
	}).Error)
	require.NoError(t, cuDB.Create(&models.TenantUserProfile{
		TenantID: cuTenantID, UserID: conflictOrgID, Nickname: "占位",
	}).Error)
	// setupCreateUser2800 的 suite 内一次性 BEFORE INSERT 触发器会把插入值改写为
	// "新建员工组织昵称"，这里显式改回顾虑的组织昵称（触发器仅作用于 INSERT）。
	require.NoError(t, cuDB.Model(&models.TenantUserProfile{}).
		Where("tenant_id = ? AND user_id = ?", cuTenantID, conflictOrgID).
		Update("nickname", "冲突组织昵称").Error)
	conflictFallbackID := uuid.NewString()
	require.NoError(t, cuDB.Create(&models.User{
		ID: conflictFallbackID, IAMSub: uuid.NewString(), TenantID: cuTenantID, OrgID: cuTenantID,
		Username: "u3302conflictfallback", Name: "冲突回退员工", Nickname: "冲突个人昵称乙",
		Phone: "13933020312", Email: "conflictfallback@example.com", Role: "member", Status: "active",
	}).Error)
	updateTargetID := uuid.NewString()
	require.NoError(t, cuDB.Create(&models.User{
		ID: updateTargetID, IAMSub: uuid.NewString(), TenantID: cuTenantID, OrgID: cuTenantID,
		Username: "u3302updatetarget", Name: "待编辑员工", Phone: "13933020313",
		Email: "updatetarget@example.com", Role: "member", Status: "active",
	}).Error)

	conflictRowByID := func(resp map[string]interface{}, id string) map[string]interface{} {
		raw, _ := resp["data"].([]interface{})
		for _, it := range raw {
			if m, ok := it.(map[string]interface{}); ok && m["id"] == id {
				return m
			}
		}
		return nil
	}
	cuCodeConflict, cuRespConflict := postCreateUser2800(t, cuRouter, map[string]interface{}{
		"username": "u3302conflictorg",
		"name":     "冲突请求3302",
		"phone":    "13933020312",
	})
	require.Equal(t, http.StatusConflict, cuCodeConflict, "resp=%v", cuRespConflict)
	createOrgRow := conflictRowByID(cuRespConflict, conflictOrgID)
	createFallbackRow := conflictRowByID(cuRespConflict, conflictFallbackID)
	require.NotNil(t, createOrgRow, "create conflict org row missing: %v", cuRespConflict)
	require.NotNil(t, createFallbackRow, "create conflict fallback row missing: %v", cuRespConflict)
	createConflictOrg := createOrgRow["display_name"] == "冲突组织昵称" && createOrgRow["name"] == "冲突组织员工"
	createConflictFallback := createFallbackRow["display_name"] == "冲突回退员工" &&
		createFallbackRow["display_name"] != "冲突个人昵称乙" && createFallbackRow["name"] == "冲突回退员工"
	t.Logf("R1_CREATE_CONFLICT_ORG_NAME=%d", boolToken(createConflictOrg))
	t.Logf("R1_CREATE_CONFLICT_FALLBACK_PERSONAL_NAME=%d", boolToken(createConflictFallback))
	assert.True(t, createConflictOrg, "create conflict org row=%v", createOrgRow)
	assert.True(t, createConflictFallback, "create conflict fallback row=%v", createFallbackRow)

	rUpdate := actorRouter3302(testutil.TestActor{
		TenantID: cuTenantID, OrgID: cuTenantID, UserID: uuid.NewString(),
		Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.PUT("/users/:id", (&UserStaffHandler{}).UpdateUser)
	})
	putPhone := func(targetID, phone string) (int, map[string]interface{}) {
		raw, _ := json.Marshal(map[string]interface{}{"phone": phone})
		req := httptest.NewRequest(http.MethodPut, "/users/"+targetID, strings.NewReader(string(raw)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		rUpdate.ServeHTTP(w, req)
		var out map[string]interface{}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &out), "body=%s", w.Body.String())
		return w.Code, out
	}
	updCodeOrg, updRespOrg := putPhone(updateTargetID, "13933020311")
	require.Equal(t, http.StatusConflict, updCodeOrg, "resp=%v", updRespOrg)
	updOrgRow := conflictRowByID(updRespOrg, conflictOrgID)
	require.NotNil(t, updOrgRow, "update conflict org row missing: %v", updRespOrg)
	updateConflictOrg := updOrgRow["display_name"] == "冲突组织昵称" && updOrgRow["name"] == "冲突组织员工"
	updCodeFallback, updRespFallback := putPhone(updateTargetID, "13933020312")
	require.Equal(t, http.StatusConflict, updCodeFallback, "resp=%v", updRespFallback)
	updFallbackRow := conflictRowByID(updRespFallback, conflictFallbackID)
	require.NotNil(t, updFallbackRow, "update conflict fallback row missing: %v", updRespFallback)
	updateConflictFallback := updFallbackRow["display_name"] == "冲突回退员工" &&
		updFallbackRow["display_name"] != "冲突个人昵称乙" && updFallbackRow["name"] == "冲突回退员工"
	t.Logf("R1_UPDATE_CONFLICT_ORG_NAME=%d", boolToken(updateConflictOrg))
	t.Logf("R1_UPDATE_CONFLICT_FALLBACK_PERSONAL_NAME=%d", boolToken(updateConflictFallback))
	assert.True(t, updateConflictOrg, "update conflict org row=%v", updOrgRow)
	assert.True(t, updateConflictFallback, "update conflict fallback row=%v", updFallbackRow)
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

	// #3302 Bug 1 / Bug 5：邀请管理列表（GET /api/admin/invites）与权限管理列表
	// （GET /api/admin/users）同属工作场景展示，必须经唯一解析器。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberB).Update("nickname", "个人昵称B").Error)
	siteAOut := f.siteA
	invA := models.StaffInvite{
		TenantID: f.tid, OrgID: f.tid, SiteID: &siteAOut, Kind: "site_member", Role: "site_member",
		InviteeUserID: &f.siteMemberA, InviteeName: "旧快照个人名A", InviteeIdentifier: "inviteA3302@example.com",
		Code: "INVA3302", Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
	}
	require.NoError(t, db.Create(&invA).Error)
	invB := models.StaffInvite{
		TenantID: f.tid, OrgID: f.tid, SiteID: &siteAOut, Kind: "site_member", Role: "site_member",
		InviteeUserID: &f.siteMemberB, InviteeName: "旧快照个人名B", InviteeIdentifier: "inviteB3302@example.com",
		Code: "INVB3302", Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
	}
	require.NoError(t, db.Create(&invB).Error)
	invLegacy := models.StaffInvite{
		TenantID: f.tid, OrgID: f.tid, SiteID: &siteAOut, Kind: "site_member", Role: "site_member",
		InviteeName: "历史快照名", InviteeIdentifier: "legacy3302@example.com",
		Code: "INVL3302", Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
	}
	require.NoError(t, db.Create(&invLegacy).Error)

	invUser1ID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: invUser1ID, IAMSub: uuid.NewString(), TenantID: f.tid, OrgID: f.oid,
		Username: "u3302inv1", Name: "邀请员工甲", Nickname: "邀请昵称甲",
		Phone: "13933020001", Role: "member", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TenantUserProfile{TenantID: f.tid, UserID: invUser1ID, Nickname: "邀请组织甲"}).Error)

	rMgmt := actorRouter3302(testutil.TestActor{
		TenantID: f.tid, OrgID: f.tid, UserID: f.merchantAdmin, Role: "ADMIN", SysPerm: -1, CusPerm: -1,
	}, func(r *gin.Engine) {
		r.GET("/admin/invites", ListMerchantInvites)
		r.GET("/admin/users", NewPermissionManageHandler(database.GetDB(), nil, nil).ListUsers)
		r.POST("/sites/:id/invites/send", SendStaffInvite)
	})
	codeInv, invResp := doJSON3302(t, rMgmt, http.MethodGet, "/admin/invites?page=1&page_size=20")
	require.Equal(t, http.StatusOK, codeInv, "resp=%v", invResp)
	invRows := rowsFromList3302(t, invResp, "invites")
	invRowA := findRow3302(invRows, "id", invA.ID)
	invRowB := findRow3302(invRows, "id", invB.ID)
	invRowL := findRow3302(invRows, "id", invLegacy.ID)
	require.NotNil(t, invRowA, "invite A missing resp=%v", invResp)
	require.NotNil(t, invRowB, "invite B missing resp=%v", invResp)
	require.NotNil(t, invRowL, "legacy invite missing resp=%v", invResp)
	inviteOrg := invRowA["invitee_name"] == "组织甲" && invRowB["invitee_name"] == "网点B成员" &&
		invRowB["invitee_name"] != "个人昵称B" && invRowL["invitee_name"] == "历史快照名"
	t.Logf("R1_INVITE_LIST_DISPLAY_NAME=%d", boolToken(inviteOrg))
	assert.True(t, inviteOrg, "inviteA=%v inviteB=%v legacy=%v", invRowA, invRowB, invRowL)

	ensureCusPermCodesColumn3179(t, db)
	codePerm, permResp := doJSON3302(t, rMgmt, http.MethodGet, "/admin/users?page=1&page_size=50")
	require.Equal(t, http.StatusOK, codePerm, "resp=%v", permResp)
	permRows := rowsFromList3302(t, permResp, "list")
	permA := findRow3302(permRows, "user_id", f.siteMemberA)
	permB := findRow3302(permRows, "user_id", f.siteMemberB)
	require.NotNil(t, permA, "perm user A missing resp=%v", permResp)
	require.NotNil(t, permB, "perm user B missing resp=%v", permResp)
	permDisplay := permA["name"] == "组织甲" && permB["name"] == "网点B成员" && permB["name"] != "个人昵称B"
	t.Logf("R1_PERMISSION_LIST_DISPLAY_NAME=%d", boolToken(permDisplay))
	assert.True(t, permDisplay, "permA=%v permB=%v", permA, permB)

	// POST /api/sites/:id/invites/send 响应的 invitee_name（组织昵称 + 无昵称回退个人姓名）
	body := func(phone string) *strings.Reader {
		return strings.NewReader(`{"identifier":"` + phone + `","role":"site_member"}`)
	}
	req1 := httptest.NewRequest(http.MethodPost, "/sites/"+f.siteA+"/invites/send", body("13933020001"))
	req1.Header.Set("Content-Type", "application/json")
	wSend1 := httptest.NewRecorder()
	rMgmt.ServeHTTP(wSend1, req1)
	require.Equal(t, http.StatusCreated, wSend1.Code, "body=%s", wSend1.Body.String())
	send1 := json3302(t, wSend1)
	send1Data, _ := send1["data"].(map[string]interface{})
	send1Org := send1Data != nil && send1Data["invitee_name"] == "邀请组织甲"
	assert.True(t, send1Org, "send invite org resp=%v", send1)

	require.NoError(t, db.Create(&models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: f.tid, OrgID: f.oid,
		Username: "u3302inv2", Name: "邀请员工乙", Nickname: "邀请昵称乙",
		Phone: "13933020002", Role: "member", Status: "active",
	}).Error)
	req2 := httptest.NewRequest(http.MethodPost, "/sites/"+f.siteA+"/invites/send", body("13933020002"))
	req2.Header.Set("Content-Type", "application/json")
	wSend2 := httptest.NewRecorder()
	rMgmt.ServeHTTP(wSend2, req2)
	require.Equal(t, http.StatusCreated, wSend2.Code, "body=%s", wSend2.Body.String())
	send2 := json3302(t, wSend2)
	send2Data, _ := send2["data"].(map[string]interface{})
	send2Fallback := send2Data != nil && send2Data["invitee_name"] == "邀请员工乙" && send2Data["invitee_name"] != "邀请昵称乙"
	t.Logf("R1_INVITE_SEND_DISPLAY_NAME=%d", boolToken(send1Org && send2Fallback))
	assert.True(t, send2Fallback, "send invite fallback resp=%v", send2)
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
