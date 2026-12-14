package handlers

// #3343：逐码回收的**第二类 404**——「该 org 无 active 关系」也必须幂等。
//
// 背景（#3275 Follow-up）：`services.removeFunctionalRole` 原只把 404
// `role not assigned to user` 当成功；beaconiam `RemoveRole` 的另一条 404 分支
// `user not found in organization`（关系已解绑/已停用）仍按失败处理，于是
// 「本地档案 active、IAM 关系已停用」的存量残差态下两条生产入口恒定 500。
//
// 断言（计划 Evidence Contract R1 / R2）：
//   R1  DELETE /api/admin/merchants/:id/members/:uid：关系缺失 404 → 200、档案 inactive、
//       成员行删除、审计 1 行；其它 404（`{"error":"not found"}`）→ 500、档案仍 active、
//       成员行保留（放宽不是「任何 404 都成功」）。
//   R2  POST /api/admin/user-management/:id/mark-deleted：关系缺失 404 → 200、档案 inactive、
//       账号 inactive、`DeleteUser` 1 次；其它 404 → 500、账号仍 active、`DeleteUser` 0 次。
//
// 复用 #3275 的 fixture / fake IAM / 调用辅助（同包），不改写其用例与断言（Decision Lock D10）。
//
// token 行格式：`#3343 NAME=<int>`（由 scripts/verify-3343.sh r1/r2 提取）。

import (
	"net/http"
	"testing"

	"tuneloop-backend/models"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// userStatus3343 读账号当前 status（IAM 权威的本地缓存）。
func userStatus3343(t *testing.T, db *gorm.DB, userID string) string {
	t.Helper()
	var u models.User
	require.NoError(t, db.Session(&gorm.Session{NewDB: true}).Where("id = ?", userID).First(&u).Error)
	return u.Status
}

// memberRows3343 统计成员行数（回收失败必须保留）。
func memberRows3343(db *gorm.DB, merchantID, userID string) int64 {
	var n int64
	db.Session(&gorm.Session{NewDB: true}).Model(&models.MerchantMember{}).
		Where("merchant_id = ? AND user_id = ?", merchantID, userID).Count(&n)
	return n
}

// TestTechCapability3343MemberRemoveRelationMissing 覆盖 R1。
func TestTechCapability3343MemberRemoveRelationMissing(t *testing.T) {
	fx := setupCapFixture3275(t)

	// 目标变体：本地档案 active、IAM 该 org 关系已停用（404 user not found in organization）。
	missing := seedCapUser3275(t, fx, "关系已停用账号")
	seedCapMember3275(t, fx, missing.ID, "merchant_staff")
	missingProfile := seedCapProfile3275(t, fx, missing.ID, "active")
	fx.iam.setRemoveMissingMode("relation")
	wMissing := callMerchantRemove3275(t, fx, fx.merchant.ID, missing.ID)
	fx.iam.setRemoveMissingMode("")
	missingHTTP := wMissing.Code
	missingProfileInactive := 0
	if profileStatus3275(t, fx.db, missingProfile.ID) == "inactive" {
		missingProfileInactive = 1
	}
	missingMemberRows := memberRows3343(fx.db, fx.merchant.ID, missing.ID)
	auditRows := revokeAuditRows3275(fx.db)

	// 负例：同一位置返回**其它** 404 → 必须 fail-closed（500、零本地变更）。
	unknown := seedCapUser3275(t, fx, "其它404账号")
	seedCapMember3275(t, fx, unknown.ID, "merchant_staff")
	unknownProfile := seedCapProfile3275(t, fx, unknown.ID, "active")
	fx.iam.setRemoveMissingMode("unknown")
	wUnknown := callMerchantRemove3275(t, fx, fx.merchant.ID, unknown.ID)
	fx.iam.setRemoveMissingMode("")
	unknownHTTP := wUnknown.Code
	unknownProfileActive := 0
	if profileStatus3275(t, fx.db, unknownProfile.ID) == "active" {
		unknownProfileActive = 1
	}
	unknownMemberRows := memberRows3343(fx.db, fx.merchant.ID, unknown.ID)
	auditRowsAfterUnknown := revokeAuditRows3275(fx.db)

	t.Logf("#3343 MEMBER_REMOVE_REL404_HTTP=%d", missingHTTP)
	t.Logf("#3343 MEMBER_REMOVE_REL404_PROFILE_INACTIVE=%d", missingProfileInactive)
	t.Logf("#3343 MEMBER_REMOVE_REL404_MEMBER_ROWS=%d", missingMemberRows)
	t.Logf("#3343 MEMBER_REMOVE_REL404_AUDIT_ROWS=%d", auditRows)
	t.Logf("#3343 MEMBER_REMOVE_UNKNOWN404_HTTP=%d", unknownHTTP)
	t.Logf("#3343 MEMBER_REMOVE_UNKNOWN404_PROFILE_ACTIVE=%d", unknownProfileActive)
	t.Logf("#3343 MEMBER_REMOVE_UNKNOWN404_MEMBER_ROWS=%d", unknownMemberRows)

	assert.Equal(t, http.StatusOK, missingHTTP, "关系缺失 404 必须视为回收完成（body=%s）", wMissing.Body.String())
	assert.Equal(t, 1, missingProfileInactive, "关系缺失 404 时档案仍必须转 inactive")
	assert.EqualValues(t, 0, missingMemberRows, "关系缺失 404 时成员行仍应删除")
	assert.EqualValues(t, 1, auditRows, "回收审计恰好 1 行")
	assert.Equal(t, http.StatusInternalServerError, unknownHTTP, "其它 404 必须 fail-closed")
	assert.Equal(t, 1, unknownProfileActive, "其它 404 时档案必须保持 active（零本地变更）")
	assert.EqualValues(t, 1, unknownMemberRows, "其它 404 时成员行必须保留")
	assert.EqualValues(t, 1, auditRowsAfterUnknown, "负例不得新增审计行")
}

// TestTechCapability3343AccountDisableRelationMissing 覆盖 R2。
func TestTechCapability3343AccountDisableRelationMissing(t *testing.T) {
	fx := setupCapFixture3275(t)

	// 目标变体：1 个 active 档案 + 逐码回收返回 404 user not found in organization。
	user := seedCapUser3275(t, fx, "关系已停用待停用账号")
	profile := seedCapProfile3275(t, fx, user.ID, "active")
	_, _, _, _, deleteCallsBefore := fx.iam.snapshot()
	fx.iam.setRemoveMissingMode("relation")
	w := callMarkDeleted3275(t, fx, user.ID)
	fx.iam.setRemoveMissingMode("")
	httpCode := w.Code
	profileInactive := 0
	if profileStatus3275(t, fx.db, profile.ID) == "inactive" {
		profileInactive = 1
	}
	userInactive := 0
	if userStatus3343(t, fx.db, user.ID) == "inactive" {
		userInactive = 1
	}
	_, _, _, _, deleteCallsAfter := fx.iam.snapshot()
	deleteCalls := deleteCallsAfter - deleteCallsBefore

	// 负例：其它 404 → 500、账号仍 active、不得调用 DeleteUser。
	blocked := seedCapUser3275(t, fx, "其它404待停用账号")
	blockedProfile := seedCapProfile3275(t, fx, blocked.ID, "active")
	fx.iam.setRemoveMissingMode("unknown")
	wBlocked := callMarkDeleted3275(t, fx, blocked.ID)
	fx.iam.setRemoveMissingMode("")
	blockedHTTP := wBlocked.Code
	blockedUserActive := 0
	if userStatus3343(t, fx.db, blocked.ID) == "active" {
		blockedUserActive = 1
	}
	blockedProfileActive := 0
	if profileStatus3275(t, fx.db, blockedProfile.ID) == "active" {
		blockedProfileActive = 1
	}
	_, _, _, _, deleteCallsBlocked := fx.iam.snapshot()
	blockedDeleteCalls := deleteCallsBlocked - deleteCallsAfter

	t.Logf("#3343 DISABLE_REL404_HTTP=%d", httpCode)
	t.Logf("#3343 DISABLE_REL404_PROFILE_INACTIVE=%d", profileInactive)
	t.Logf("#3343 DISABLE_REL404_USER_INACTIVE=%d", userInactive)
	t.Logf("#3343 DISABLE_REL404_DELETE_USER_CALLS=%d", deleteCalls)
	t.Logf("#3343 DISABLE_UNKNOWN404_HTTP=%d", blockedHTTP)
	t.Logf("#3343 DISABLE_UNKNOWN404_USER_ACTIVE=%d", blockedUserActive)
	t.Logf("#3343 DISABLE_UNKNOWN404_DELETE_USER_CALLS=%d", blockedDeleteCalls)

	assert.Equal(t, http.StatusOK, httpCode, "关系缺失 404 时停用必须成功（body=%s）", w.Body.String())
	assert.Equal(t, 1, profileInactive, "关系缺失 404 时档案必须转 inactive")
	assert.Equal(t, 1, userInactive, "关系缺失 404 时账号必须停用")
	assert.Equal(t, 1, deleteCalls, "关系缺失 404 时 DeleteUser 必须调用 1 次")
	assert.Equal(t, http.StatusInternalServerError, blockedHTTP, "其它 404 必须 fail-closed")
	assert.Equal(t, 1, blockedUserActive, "其它 404 时账号必须保持 active")
	assert.Equal(t, 1, blockedProfileActive, "其它 404 时档案必须保持 active")
	assert.Equal(t, 0, blockedDeleteCalls, "其它 404 时不得调用 DeleteUser")
}
