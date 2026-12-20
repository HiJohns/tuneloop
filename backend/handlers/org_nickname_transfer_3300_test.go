package handlers

// #3300 (#3297 S2): 绑定/合并链路写组织昵称（停止改写 users.name / 昵称 / IAM 账户名）。
//
// R1 建员工：POST /api/users 同一事务写 tenant_user_profiles 初值（超长按 rune 截断，失败整笔回滚）。
// R2 合并：migrateMergedAccountLocal 复用 result.Migrated > 0 转移组织昵称（回退 / 覆盖 / 未授权不写 / shadow 不复制姓名）。
// R3 组合：建员工 → 合并 → S1 解析器（staff = 管理员设定名 / customer = 个人资料不变）。
//
// 每条用例把机器可判定 token 打到 t.Log，由 scripts/verify-3300.sh 抓取。

import (
	"errors"
	"net/http"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

func bit3300(v bool) int {
	if v {
		return 1
	}
	return 0
}

func findProfile3300(t *testing.T, db *gorm.DB, tenantID, userID string) (models.TenantUserProfile, bool) {
	t.Helper()
	var row models.TenantUserProfile
	err := db.Where("tenant_id = ? AND user_id = ?", tenantID, userID).First(&row).Error
	if err == nil {
		return row, true
	}
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return models.TenantUserProfile{}, false
	}
	require.NoError(t, err)
	return models.TenantUserProfile{}, false
}

func userByID3300(t *testing.T, db *gorm.DB, id string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, db.Where("id = ?", id).First(&u).Error)
	return u
}

// ---------------------------------------------------------------------------
// R1：创建员工写组织昵称初值（同一事务）
// ---------------------------------------------------------------------------

func TestCreateStaffOrgNicknameInitial3300(t *testing.T) {
	tenantID, siteID, router, db, _ := setupCreateUser2800(t)

	code, resp := postCreateUser2800(t, router, map[string]interface{}{
		"username": "u3300normal",
		"name":     "管理员设定名",
		"email":    "u3300normal@example.com",
		"phone":    "13900003301",
		"role":     "site_member",
		"site_id":  siteID,
	})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok)
	localID, _ := data["id"].(string)
	require.NotEmpty(t, localID)

	user := userByID3300(t, db, localID)
	profile, found := findProfile3300(t, db, tenantID, localID)

	var rows int64
	require.NoError(t, db.Model(&models.TenantUserProfile{}).Where("user_id = ?", localID).Count(&rows).Error)

	nicknameOK := found && profile.Nickname == "管理员设定名" && user.Name == "管理员设定名"
	tenantOK := found && profile.TenantID == user.TenantID
	usersNickUnwritten := user.Nickname == ""

	t.Logf("R1_PROFILE_NICKNAME_IS_ADMIN=%d", bit3300(nicknameOK))
	t.Logf("R1_PROFILE_TENANT_IS_USER_TENANT=%d", bit3300(tenantOK))
	t.Logf("R1_PROFILE_ROWS=%d", rows)
	t.Logf("R1_USERS_NICKNAME_NOT_WRITTEN=%d", bit3300(usersNickUnwritten))

	assert.True(t, nicknameOK, "profile=%+v user=%+v", profile, user)
	assert.True(t, tenantOK, "profile=%+v user=%+v", profile, user)
	assert.EqualValues(t, 1, rows)
	assert.True(t, usersNickUnwritten, "users.nickname must stay empty on CreateUser")
}

func TestCreateStaffOrgNicknameLongName3300(t *testing.T) {
	tenantID, siteID, router, db, _ := setupCreateUser2800(t)
	longName := strings.Repeat("汉", 65)

	code, resp := postCreateUser2800(t, router, map[string]interface{}{
		"username": "u3300long",
		"name":     longName,
		"email":    "u3300long@example.com",
		"phone":    "13900003302",
		"role":     "site_member",
		"site_id":  siteID,
	})
	created := code == http.StatusOK
	data, _ := resp["data"].(map[string]interface{})
	localID, _ := data["id"].(string)
	require.NotEmpty(t, localID, "resp=%v", resp)

	user := userByID3300(t, db, localID)
	profile, found := findProfile3300(t, db, tenantID, localID)
	truncated64 := found && utf8.RuneCountInString(profile.Nickname) == 64 &&
		profile.Nickname == string([]rune(longName)[:64])
	userNameFullLen := utf8.RuneCountInString(user.Name) == 65

	t.Logf("R1_LONG_NAME_ACCOUNT_CREATED=%d", bit3300(created))
	t.Logf("R1_LONG_NAME_TRUNCATED_64=%d", bit3300(truncated64))

	assert.True(t, created, "resp=%v", resp)
	assert.True(t, truncated64, "profile=%+v", profile)
	assert.True(t, userNameFullLen, "users.name must keep the full personal name")
}

func TestCreateStaffOrgNicknameRollback3300(t *testing.T) {
	tenantID, siteID, router, db, _ := setupCreateUser2800(t)

	require.NoError(t, db.Exec(`CREATE OR REPLACE FUNCTION t3300_block_profile() RETURNS trigger AS $$
BEGIN
  RAISE EXCEPTION 't3300 forced profile failure';
END;
$$ LANGUAGE plpgsql`).Error)
	require.NoError(t, db.Exec(`DROP TRIGGER IF EXISTS t3300_block_profile ON tenant_user_profiles`).Error)
	require.NoError(t, db.Exec(`CREATE TRIGGER t3300_block_profile BEFORE INSERT ON tenant_user_profiles
		FOR EACH ROW EXECUTE FUNCTION t3300_block_profile()`).Error)
	t.Cleanup(func() {
		db.Exec(`DROP TRIGGER IF EXISTS t3300_block_profile ON tenant_user_profiles`)
		db.Exec(`DROP FUNCTION IF EXISTS t3300_block_profile()`)
	})

	code, resp := postCreateUser2800(t, router, map[string]interface{}{
		"username": "u3300rollback",
		"name":     "回滚测试名",
		"email":    "u3300rollback@example.com",
		"phone":    "13900003303",
		"role":     "site_member",
		"site_id":  siteID,
	})
	http500 := code == http.StatusInternalServerError

	var userRows, profileRows int64
	require.NoError(t, db.Model(&models.User{}).
		Where("tenant_id = ? AND username = ?", tenantID, "u3300rollback").Count(&userRows).Error)
	require.NoError(t, db.Model(&models.TenantUserProfile{}).Count(&profileRows).Error)

	t.Logf("R1_ROLLBACK_HTTP_500=%d", bit3300(http500))
	t.Logf("R1_ROLLBACK_USER_ABSENT=%d", bit3300(userRows == 0))
	t.Logf("R1_ROLLBACK_PROFILE_ABSENT=%d", bit3300(profileRows == 0))

	assert.True(t, http500, "resp=%v", resp)
	assert.EqualValues(t, 0, userRows, "users row must roll back with the profile write")
	assert.EqualValues(t, 0, profileRows, "profile row must not persist")
}

// ---------------------------------------------------------------------------
// R2：合并链路转移组织昵称
// ---------------------------------------------------------------------------

func TestMergeTransfersOrgNickname3300(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	require.NoError(t, upsertTenantNickname(db, env.tenantID, env.x.ID, "管理员设定名"))
	beforeY := userByID3300(t, db, env.y.ID)

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub,
		iamAuthority2794(env.tenantID, env.orgID)))

	profile, found := findProfile3300(t, db, env.tenantID, env.y.ID)
	targetIsAdmin := found && profile.Nickname == "管理员设定名"

	srcProfile, srcFound := findProfile3300(t, db, env.tenantID, env.x.ID)
	sourceUnchanged := srcFound && srcProfile.Nickname == "管理员设定名"

	xAfter := userByID3300(t, db, env.x.ID)
	sourceObsolete := xAfter.Status == "obsolete"

	audits := mergeAudits2794(t)
	auditMigrated := 0
	if len(audits) == 1 {
		details := auditDetails2794(t, audits[0])
		if details["org_nickname_transfer"] == "migrated" {
			auditMigrated = 1
		}
	}
	rowsAfterFirst := len(audits)

	yAfter := userByID3300(t, db, env.y.ID)
	nameUnchanged := bit3300(yAfter.Name == beforeY.Name && beforeY.Name == "顾客A")
	nickUnchanged := bit3300(yAfter.Nickname == beforeY.Nickname)

	t.Logf("R2_TARGET_NICKNAME_IS_ADMIN=%d", bit3300(targetIsAdmin))
	t.Logf("R2_SOURCE_ROW_UNCHANGED=%d", bit3300(sourceUnchanged))
	t.Logf("R2_SOURCE_OBSOLETE=%d", bit3300(sourceObsolete))
	t.Logf("R2_AUDIT_TRANSFER_MIGRATED=%d", auditMigrated)
	t.Logf("R2_AUDIT_ROWS_AFTER_FIRST=%d", rowsAfterFirst)
	t.Logf("R2_TARGET_USERS_NAME_UNCHANGED=%d", nameUnchanged)
	t.Logf("R2_TARGET_USERS_NICKNAME_UNCHANGED=%d", nickUnchanged)

	assert.True(t, targetIsAdmin, "profile=%+v", profile)
	assert.True(t, sourceUnchanged, "source profile=%+v", srcProfile)
	assert.True(t, sourceObsolete)
	assert.Equal(t, 1, auditMigrated)
	assert.Equal(t, 1, rowsAfterFirst)
	assert.Equal(t, 1, nameUnchanged, "users.name must not be polluted by the org nickname")
	assert.Equal(t, 1, nickUnchanged, "users.nickname must not be polluted by the org nickname")

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub,
		iamAuthority2794(env.tenantID, env.orgID)))
	replayAudits := mergeAudits2794(t)
	replayProfile, replayFound := findProfile3300(t, db, env.tenantID, env.y.ID)
	t.Logf("R2_AUDIT_ROWS_AFTER_REPLAY=%d", len(replayAudits))
	t.Logf("R2_REPLAY_NICKNAME_STABLE=%d", bit3300(replayFound && replayProfile.Nickname == "管理员设定名"))
	assert.Len(t, replayAudits, 1, "replay must not write a second audit row")
	assert.True(t, replayFound && replayProfile.Nickname == "管理员设定名")
}

func TestMergeOrgNicknameFallsBackToUserName3300(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	fromBefore := userByID3300(t, db, env.x.ID)

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub,
		iamAuthority2794(env.tenantID, env.orgID)))

	profile, found := findProfile3300(t, db, env.tenantID, env.y.ID)
	fallbackOK := found && profile.Nickname == fromBefore.Name && fromBefore.Name == "原员工C"
	t.Logf("R2_FALLBACK_SOURCE_IS_USER_NAME=%d", bit3300(fallbackOK))
	assert.True(t, fallbackOK, "profile=%+v sourceName=%q", profile, fromBefore.Name)
}

func TestMergeOrgNicknameOverwritesTarget3300(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	require.NoError(t, upsertTenantNickname(db, env.tenantID, env.x.ID, "管理员设定名"))
	require.NoError(t, upsertTenantNickname(db, env.tenantID, env.y.ID, "老昵称"))

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub,
		iamAuthority2794(env.tenantID, env.orgID)))

	profile, found := findProfile3300(t, db, env.tenantID, env.y.ID)
	overwritten := found && profile.Nickname == "管理员设定名"
	t.Logf("R2_OVERWRITES_EXISTING_TARGET=%d", bit3300(overwritten))
	assert.True(t, overwritten, "profile=%+v", profile)
}

func TestMergeOrgNicknameSkippedWithoutGrant3300(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	require.NoError(t, upsertTenantNickname(db, env.tenantID, env.x.ID, "管理员设定名"))

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub, nil))

	_, found := findProfile3300(t, db, env.tenantID, env.y.ID)
	srcProfile, srcFound := findProfile3300(t, db, env.tenantID, env.x.ID)
	sourceUnchanged := srcFound && srcProfile.Nickname == "管理员设定名"

	audits := mergeAudits2794(t)
	auditNone := 0
	if len(audits) == 1 {
		details := auditDetails2794(t, audits[0])
		if details["org_nickname_transfer"] == "none" {
			auditNone = 1
		}
	}

	t.Logf("R2_NO_GRANT_TARGET_ROW_ABSENT=%d", bit3300(!found))
	t.Logf("R2_NO_GRANT_AUDIT_NONE=%d", auditNone)

	assert.False(t, found, "no IAM grant → no nickname transfer")
	assert.True(t, sourceUnchanged)
	assert.Equal(t, 1, auditNone)
}

func TestMergeShadowDoesNotCopyNames3300(t *testing.T) {
	env := seedMergeEnv2567(t)
	db := database.GetDB()
	require.NoError(t, upsertTenantNickname(db, env.tenantID, env.x.ID, "管理员设定名"))
	require.NoError(t, db.Where("id = ?", env.y.ID).Delete(&models.User{}).Error)

	require.NoError(t, migrateMergedAccountLocal(db, env.x.IAMSub, env.y.IAMSub,
		iamAuthority2794(env.tenantID, env.orgID)))

	var y models.User
	require.NoError(t, db.Where("iam_sub = ?", env.y.IAMSub).First(&y).Error)
	profile, found := findProfile3300(t, db, env.tenantID, y.ID)
	audits := mergeAudits2794(t)
	actorNonEmpty := len(audits) == 1 && strings.TrimSpace(audits[0].ActorName) != ""
	shadowOK := y.IsShadow && found && profile.Nickname == "管理员设定名"

	t.Logf("R2_SHADOW_TARGET_NAME_EMPTY=%d", bit3300(y.Name == ""))
	t.Logf("R2_SHADOW_TARGET_NICKNAME_EMPTY=%d", bit3300(y.Nickname == ""))

	assert.Empty(t, y.Name, "shadow user must not copy the admin-set name into users.name")
	assert.Empty(t, y.Nickname, "shadow user must not copy the source personal nickname")
	assert.True(t, shadowOK, "y=%+v profile=%+v", y, profile)
	assert.True(t, actorNonEmpty, "audit actor_name should fall back to the transferred org nickname")
}

// ---------------------------------------------------------------------------
// R3：建员工 → 合并 → 解析器输出
// ---------------------------------------------------------------------------

func TestBindKeepsAdminNameEndToEnd3300(t *testing.T) {
	tenantID, siteID, router, db, _ := setupCreateUser2800(t)

	code, resp := postCreateUser2800(t, router, map[string]interface{}{
		"username": "u3300e2e",
		"name":     "管理员设定名",
		"email":    "u3300e2e@example.com",
		"phone":    "13900003304",
		"role":     "site_member",
		"site_id":  siteID,
	})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	data, _ := resp["data"].(map[string]interface{})
	xID, _ := data["id"].(string)
	require.NotEmpty(t, xID)
	srcUser := userByID3300(t, db, xID)

	y := models.User{
		ID: uuid.NewString(), IAMSub: "iam-Y-3300", TenantID: zeroUUID, OrgID: zeroUUID,
		Name: "顾客A", Username: "cust3300", Phone: "13900003305", Role: "USER", Status: "active",
	}
	require.NoError(t, db.Create(&y).Error)

	require.NoError(t, migrateMergedAccountLocal(db, srcUser.IAMSub, y.IAMSub,
		iamAuthority2794(tenantID)))

	yAfter := userByID3300(t, db, y.ID)
	profile, found := findProfile3300(t, db, tenantID, y.ID)
	orgNick := ""
	if found {
		orgNick = profile.Nickname
	}
	staffDisplay := services.ResolveDisplayName(yAfter, orgNick, services.AudienceStaff)
	customerDisplay := services.ResolveDisplayName(yAfter, orgNick, services.AudienceCustomer)
	_, srcKept := findProfile3300(t, db, tenantID, xID)
	audits := mergeAudits2794(t)
	auditMigrated := len(audits) == 1
	if auditMigrated {
		details := auditDetails2794(t, audits[0])
		auditMigrated = details["org_nickname_transfer"] == "migrated"
	}

	t.Logf("R3_STAFF_DISPLAY_IS_ADMIN=%d", bit3300(staffDisplay == "管理员设定名"))
	t.Logf("R3_CUSTOMER_DISPLAY_IS_PERSONAL=%d", bit3300(customerDisplay == "顾客A"))
	t.Logf("R3_SOURCE_ROW_KEPT=%d", bit3300(srcKept))
	t.Logf("R3_AUDIT_SINGLE_MIGRATED=%d", bit3300(auditMigrated))
	t.Logf("R3_USERS_NAME_UNCHANGED=%d", bit3300(yAfter.Name == "顾客A"))

	assert.Equal(t, "管理员设定名", staffDisplay)
	assert.Equal(t, "顾客A", customerDisplay)
	assert.True(t, srcKept, "X profile row must remain")
	assert.True(t, auditMigrated)
	assert.Equal(t, "顾客A", yAfter.Name, "users.name must remain the personal profile")
}
