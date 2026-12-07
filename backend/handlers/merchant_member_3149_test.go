package handlers

// #3149 — `MerchantMemberHandler.AddMember` 的 `userResult.Conflict` 分支
// 本地缓存恢复写被 JWT tenant 过滤吞掉（#3136 的同类路径未收口）。
//
// 缺陷：该分支的恢复写是 `Where("id = ? AND tenant_id = ?", existingLocal.ID, tenantID)`，
// 而本地缓存行的写锚是**商户 org**（#2274 / #3136 D7）。新商户形态下
// `merchants.org_id != tenant_id`，于是：
//   * `Updates` 命中 0 行且 `err == nil` → 无日志、无响应差异；
//   * 请求照常 201/20100、成员照常加上，只有本地 `users` 缓存与 IAM 真值长期漂移
//     （被软删/置 pending 的行不会恢复 active，姓名/邮箱/手机保持旧值）。
//
// 两个用例都走真实 gin handler + `ExplicitTenantScope` 路由（无它时 GORM 会按
// JWT tenant 自动过滤 `users`，org 锚行不可见，缺陷反而被掩盖），并复用
// #3136 的 mock IAM 与 HTTP harness：
//   A `TestMerchantAddMemberConflictCacheRestore3149`  —— C1 红→绿
//   B `TestMerchantAddMemberConflictNoBleed3149`      —— 刷新不扩散/不重复建行/不改锚
//
// 每个观测值先用 `#3149 NAME=<int>` 输出（证据 runner 抓取），再做 require，
// 这样 `-overlay` 修前红样也能产出旧行为 token。

import (
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// tok3149 prints one observed value in the shape the evidence runner greps.
func tok3149(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3149 %s=%d", name, value)
}

// flag3149 renders a boolean observation as the 0/1 the contract expects.
func flag3149(v bool) int {
	if v {
		return 1
	}
	return 0
}

// conflict3149Fixture seeds the shared shape of both cases and returns the ids
// the assertions need.
type conflict3149Fixture struct {
	merchantID string
	shared     string
	orgA       string
	iamSub     string
	decoyID    string
}

// newConflict3149Fixture builds:
//   - a merchant whose org anchor (orgA) differs from the shared tenant (shared),
//   - a stale local `users` row anchored to the merchant org (pending, soft-deleted,
//     old name/email, empty phone),
//   - and (optionally) a decoy row for the no-bleed guard.
//
// The request below then collides with an IAM account that shares the email but
// not the username, so the pre-check resolves to the `userResult.Conflict` branch
// (not the `UsernameConflictError` resume branch #3136 fixed).
func newConflict3149Fixture(t *testing.T, withDecoy bool) conflict3149Fixture {
	t.Helper()
	db := testfixtures.SetupTestDB(t)

	f := conflict3149Fixture{
		merchantID: uuid.NewString(),
		shared:     uuid.NewString(),
		orgA:       uuid.NewString(),
		iamSub:     uuid.NewString(),
		decoyID:    uuid.NewString(),
	}

	require.NoError(t, db.Create(&models.Merchant{
		Code: testfixtures.UniqueCode("M"), ID: f.merchantID,
		TenantID: f.shared, OrgID: f.orgA, Name: "QA-3149",
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: merchant3136NilUUID,
	}).Error)

	deletedAt := time.Now().Add(-time.Hour)
	require.NoError(t, db.Create(&models.User{
		ID: f.iamSub, IAMSub: f.iamSub, TenantID: f.orgA, OrgID: f.orgA,
		Username: "qa-3149-existing", Name: "旧名字", Email: "stale-3149@example.test",
		Phone: "", Status: "pending", Role: "staff", Roles: []string{"staff"},
		DeletedAt: &deletedAt,
	}).Error)

	if withDecoy {
		// 同 tenant、另一 org 域的诱饵行：任何「按 tenant 批量刷新」的写法都会写坏它。
		require.NoError(t, db.Create(&models.User{
			ID: f.decoyID, IAMSub: f.decoyID, TenantID: f.shared, OrgID: uuid.NewString(),
			Username: "qa-3149-decoy", Name: "别动我", Email: "decoy-3149@example.test",
			Status: "active", Role: "staff", Roles: []string{"staff"},
		}).Error)
	}

	return f
}

// newIAM3149 starts the scriptable IAM stub holding the same-email account the
// request collides with.
func newIAM3149(t *testing.T, iamSub string) *iam3136 {
	t.Helper()
	return newIAM3136(t, allBindsOK3136, services.User{
		ID: iamSub, Username: "qa-3149-existing", Name: "IAM-3149-真名",
		Email: "iam-3149@example.test", Phone: "", Status: "active",
	})
}

// conflict3149Request has a username that does NOT exist in IAM but an email that
// does, so `scanUserConflicts` resolves it to the Conflict branch.
func conflict3149Request() string {
	return `{"new_users":[{"username":"qa-3149-new-login","name":"新成员","email":"iam-3149@example.test","phone":"13900003149","auto_generate":true,"role":"merchant_staff"}]}`
}

// TestMerchantAddMemberConflictCacheRestore3149 covers C1: an admin re-adding a
// member whose email already exists in IAM must refresh the local cache row even
// though the row is anchored to the merchant org (not the JWT tenant).
func TestMerchantAddMemberConflictCacheRestore3149(t *testing.T) {
	db := testfixtures.GetTestDB(t)
	f := newConflict3149Fixture(t, false)
	newIAM3149(t, f.iamSub)

	actor := testutil.TestActor{
		TenantID: f.shared, OrgID: uuid.NewString(), UserID: uuid.NewString(),
		Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}
	resp := addMember3136(t, actor, f.merchantID, conflict3149Request())

	var after models.User
	readErr := db.Where("id = ?", f.iamSub).First(&after).Error
	readOK := readErr == nil

	tok3149(t, "ADD_STATUS", resp.status)
	tok3149(t, "ADD_CODE", resp.code)
	tok3149(t, "MEMBERS", int(memberCount3136(t, f.merchantID)))
	tok3149(t, "USER_STATUS_ACTIVE", flag3149(readOK && after.Status == "active"))
	tok3149(t, "USER_DELETED_NULL", flag3149(readOK && after.DeletedAt == nil))
	tok3149(t, "USER_NAME_OK", flag3149(readOK && after.Name == "IAM-3149-真名"))
	tok3149(t, "USER_EMAIL_OK", flag3149(readOK && after.Email == "iam-3149@example.test"))
	tok3149(t, "USER_PHONE_OK", flag3149(readOK && after.Phone == "13900003149"))

	require.Equal(t, http.StatusCreated, resp.status, resp.raw)
	require.Equal(t, 20100, resp.code, resp.raw)
	require.NoError(t, readErr, "本地缓存行必须仍在（恢复写不得删行/换主键）")
	assert.EqualValues(t, 1, memberCount3136(t, f.merchantID), "成员必须被加上")
	assert.Equal(t, "active", after.Status, "恢复写必须把 pending 行恢复为 active")
	assert.Nil(t, after.DeletedAt, "恢复写必须清空 deleted_at")
	assert.Equal(t, "IAM-3149-真名", after.Name, "姓名必须刷新为 IAM 真值")
	assert.Equal(t, "iam-3149@example.test", after.Email, "邮箱必须刷新为 IAM 真值")
	assert.Equal(t, "13900003149", after.Phone, "本地 phone 为空时必须用请求值补齐")
	assert.Equal(t, f.orgA, after.TenantID, "刷新不得改写写锚 tenant_id（#2274）")
	assert.Equal(t, f.orgA, after.OrgID, "刷新不得改写写锚 org_id（#2274）")
}

// TestMerchantAddMemberConflictNoBleed3149 is the negative guard: the refresh must
// touch only the targeted row — no tenant-wide update, no duplicate local row, no
// second IAM account creation, no anchor rewrite.
func TestMerchantAddMemberConflictNoBleed3149(t *testing.T) {
	db := testfixtures.GetTestDB(t)
	f := newConflict3149Fixture(t, true)
	stub := newIAM3149(t, f.iamSub)

	actor := testutil.TestActor{
		TenantID: f.shared, OrgID: uuid.NewString(), UserID: uuid.NewString(),
		Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}
	resp := addMember3136(t, actor, f.merchantID, conflict3149Request())

	var after models.User
	readErr := db.Where("id = ?", f.iamSub).First(&after).Error
	readOK := readErr == nil

	var decoy models.User
	decoyErr := db.Where("id = ?", f.decoyID).First(&decoy).Error
	decoyOK := decoyErr == nil

	var userRows int64
	require.NoError(t, db.Model(&models.User{}).Where("iam_sub = ?", f.iamSub).Count(&userRows).Error)

	tok3149(t, "ADD_STATUS", resp.status)
	tok3149(t, "MEMBERS", int(memberCount3136(t, f.merchantID)))
	tok3149(t, "USER_ROWS", int(userRows))
	tok3149(t, "IAM_CREATE_CALLS", stub.createCount())
	tok3149(t, "DECOY_NAME_UNCHANGED", flag3149(decoyOK && decoy.Name == "别动我"))
	tok3149(t, "DECOY_STATUS_UNCHANGED", flag3149(decoyOK && decoy.Status == "active"))
	tok3149(t, "ANCHOR_UNCHANGED", flag3149(readOK && after.TenantID == f.orgA && after.OrgID == f.orgA))

	require.Equal(t, http.StatusCreated, resp.status, resp.raw)
	require.Equal(t, 20100, resp.code, resp.raw)
	assert.EqualValues(t, 1, memberCount3136(t, f.merchantID), "只加一个成员")
	assert.EqualValues(t, 1, userRows, "不得重复建本地行")
	assert.Equal(t, 0, stub.createCount(), "冲突分支不得走「创建账号」上游端点")
	require.NoError(t, decoyErr, "诱饵行必须仍在")
	assert.Equal(t, "别动我", decoy.Name, "同 tenant 其它 org 的行不得被一并刷新")
	assert.Equal(t, "active", decoy.Status, "诱饵行状态不得被改写")
	require.NoError(t, readErr)
	assert.Equal(t, f.orgA, after.TenantID, "刷新不得改写 tenant_id 写锚")
	assert.Equal(t, f.orgA, after.OrgID, "刷新不得改写 org_id 写锚")
}
