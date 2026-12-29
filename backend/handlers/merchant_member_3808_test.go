package handlers

// #3808 — 商户 AddMember new_users 遇到已存在 IAM 用户不得静默绑定：
//   R1 跨商户既有 IAM 账号 → 409/40904 零业务写；本地无行 → 409/40902 零写
//   R2 同商户续做 / 直绑 IAM sub → 成员 user_id = 本地 users.id、IAM 主体 = iam_sub；
//      本地无行直绑 fail-closed 409/40911
//
// 所有用例走真实 gin handler（addMember3136 的 ExplicitTenantScope 路由）+
// 一次性测试库 + IAM stub；每个观测值先以 `#3808 NAME=<int>` 输出再做断言。

import (
	"net/http"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func tok3808(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3808 %s=%d", name, value)
}

func flag3808(v bool) int {
	if v {
		return 1
	}
	return 0
}

func newMerchant3808(t *testing.T, id, tenantID, orgID, name string) models.Merchant {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	m := models.Merchant{
		ID: id, TenantID: tenantID, OrgID: orgID,
		Code: testfixtures.UniqueCode("M3808"), Name: name,
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: merchant3136NilUUID,
	}
	require.NoError(t, db.Create(&m).Error)
	return m
}

func TestMerchantAddMemberExistingIAMReject3808(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	platform := uuid.NewString()
	orgA, orgB, orgC, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()
	testfixtures.SeedTenantFK(t, db, platform, orgA, orgB, orgC, nsOrg)

	merchantA := newMerchant3808(t, uuid.NewString(), platform, orgA, "QA-3808-A")
	merchantB := newMerchant3808(t, uuid.NewString(), platform, orgB, "QA-3808-B")
	merchantC := newMerchant3808(t, uuid.NewString(), platform, orgC, "QA-3808-C")

	actor := testutil.TestActor{
		TenantID: platform, OrgID: nsOrg, UserID: uuid.NewString(),
		Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}

	// --- Case 1: existing IAM account whose local row belongs to another merchant ---
	localID := uuid.NewString()
	iamSub := uuid.NewString()
	reqEmail := "qa-3808-xm-" + uuid.NewString()[:8] + "@example.test"
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: iamSub, TenantID: orgB, OrgID: orgB,
		Username: "qa-3808-xm", Name: "旧名字", Email: reqEmail,
		Status: "pending", Role: "merchant_admin", Roles: []string{"merchant_admin"},
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgB, MerchantID: merchantB.ID,
		UserID: localID, Role: "merchant_admin", Status: "active",
	}).Error)

	stub1 := newIAM3136(t, allBindsOK3136, services.User{
		ID: iamSub, Username: "qa-3808-xm-iam", Name: "IAM-3808-真名",
		Email: reqEmail, Status: "active",
	})

	beforeA := memberCount3136(t, merchantA.ID)
	respCross := addMember3136(t, actor, merchantA.ID,
		`{"new_users":[{"username":"qa-3808-xm-new","name":"新管理员","email":"`+reqEmail+`","auto_generate":true,"role":"merchant_admin"}]}`)
	afterA := memberCount3136(t, merchantA.ID)

	var afterUser models.User
	readErr := db.Where("id = ?", localID).First(&afterUser).Error
	untouched := readErr == nil && afterUser.Name == "旧名字" && afterUser.Status == "pending"
	audits := auditCount3233(t, localID)

	tok3808(t, "R1_CROSS_MERCHANT_STATUS", respCross.status)
	tok3808(t, "R1_CROSS_MERCHANT_CODE", respCross.code)
	tok3808(t, "R1_CROSS_MERCHANT_MEMBERS", int(afterA-beforeA))
	tok3808(t, "R1_CROSS_MERCHANT_IAM_WRITES", stub1.writeCount())
	tok3808(t, "R1_CROSS_MERCHANT_USER_UNTOUCHED", flag3808(untouched))
	tok3808(t, "R1_CROSS_MERCHANT_AUDIT", int(audits))

	require.Equal(t, http.StatusConflict, respCross.status, respCross.raw)
	assert.Equal(t, 40904, respCross.code, respCross.raw)
	assert.EqualValues(t, 0, afterA-beforeA, "跨商户拒绝不得写入 merchant_members: %s", respCross.raw)
	assert.Equal(t, 0, stub1.writeCount(), "拒绝路径不得写 IAM")
	assert.Equal(t, 0, stub1.createCount(), "冲突分支不得创建 IAM 账号")
	assert.Equal(t, 1, flag3808(untouched), "拒绝路径不得刷新本地用户缓存")
	assert.EqualValues(t, 1, audits, "跨商户命中必须写审计行")

	// --- Case 2: existing IAM account with no local users row ---
	iamSub2 := uuid.NewString()
	username2 := "qa-3808-norow-" + uuid.NewString()[:8]
	reqEmail2 := "qa-3808-norow-" + uuid.NewString()[:8] + "@example.test"
	stub2 := newIAM3136(t, allBindsOK3136, services.User{
		ID: iamSub2, Username: "qa-3808-norow-iam", Name: "IAM-3808-无行",
		Email: reqEmail2, Status: "active",
	})

	beforeC := memberCount3136(t, merchantC.ID)
	respNoRow := addMember3136(t, actor, merchantC.ID,
		`{"new_users":[{"username":"`+username2+`","name":"新成员","email":"`+reqEmail2+`","auto_generate":true,"role":"merchant_admin"}]}`)
	afterC := memberCount3136(t, merchantC.ID)
	registered := 0
	if v, ok := jsonMap3136(respNoRow.body, "data")["registered"].(bool); ok && v {
		registered = 1
	}
	userRows := countRows3233(t, "users", "iam_sub = ? OR email = ? OR username = ?", iamSub2, reqEmail2, username2)

	tok3808(t, "R1_NO_LOCAL_ROW_STATUS", respNoRow.status)
	tok3808(t, "R1_NO_LOCAL_ROW_CODE", respNoRow.code)
	tok3808(t, "R1_NO_LOCAL_ROW_USERS", int(userRows))
	tok3808(t, "R1_NO_LOCAL_ROW_MEMBERS", int(afterC-beforeC))
	tok3808(t, "R1_NO_LOCAL_ROW_IAM_WRITES", stub2.writeCount())

	require.Equal(t, http.StatusConflict, respNoRow.status, respNoRow.raw)
	assert.Equal(t, 40902, respNoRow.code, respNoRow.raw)
	assert.Equal(t, 1, registered, "40902 必须带 data.registered=true")
	assert.EqualValues(t, 0, userRows, "本地无行时不得伪造 id=iam_sub 的 users 行")
	assert.EqualValues(t, 0, afterC-beforeC, "本地无行时不得写入 merchant_members")
	assert.Equal(t, 0, stub2.writeCount(), "拒绝路径不得写 IAM")
	assert.Equal(t, 0, stub2.createCount(), "冲突分支不得创建 IAM 账号")
}

func TestMerchantAddMemberLocalIDMapping3808(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	platform := uuid.NewString()
	orgA, orgD, orgE, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()
	testfixtures.SeedTenantFK(t, db, platform, orgA, orgD, orgE, nsOrg)

	merchantA := newMerchant3808(t, uuid.NewString(), platform, orgA, "QA-3808-Same")
	merchantD := newMerchant3808(t, uuid.NewString(), platform, orgD, "QA-3808-Direct")
	merchantE := newMerchant3808(t, uuid.NewString(), platform, orgE, "QA-3808-Missing")

	actor := testutil.TestActor{
		TenantID: platform, OrgID: nsOrg, UserID: uuid.NewString(),
		Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}

	// --- Case 1: same-merchant resume via new_users conflict branch ---
	localID := uuid.NewString()
	iamSub := uuid.NewString()
	reqEmail := "qa-3808-same-" + uuid.NewString()[:8] + "@example.test"
	require.NoError(t, db.Create(&models.User{
		ID: localID, IAMSub: iamSub, TenantID: orgA, OrgID: orgA,
		Username: "qa-3808-same", Name: "", Email: "",
		Status: "pending", Role: "staff", Roles: []string{"staff"},
	}).Error)
	stub1 := newIAM3136(t, allBindsOK3136, services.User{
		ID: iamSub, Username: "qa-3808-same-iam", Name: "IAM-3808-同商户",
		Email: reqEmail, Status: "active",
	})

	beforeA := memberCount3136(t, merchantA.ID)
	respSame := addMember3136(t, actor, merchantA.ID,
		`{"new_users":[{"username":"qa-3808-same-new","name":"新成员","email":"`+reqEmail+`","auto_generate":true,"role":"merchant_admin"}]}`)
	afterA := memberCount3136(t, merchantA.ID)

	var memberA models.MerchantMember
	memberAErr := db.Where("merchant_id = ? AND user_id = ?", merchantA.ID, localID).First(&memberA).Error
	memberLocalID := flag3808(memberAErr == nil && memberA.UserID == localID)

	var resumed models.User
	resumedErr := db.Where("id = ?", localID).First(&resumed).Error
	localActive := flag3808(resumedErr == nil && resumed.Status == "active")

	bindIAMSub := 0
	for _, path := range stub1.binds() {
		if strings.Contains(path, "/users/"+iamSub+"/bind") {
			bindIAMSub = 1
			break
		}
	}

	tok3808(t, "R2_SAME_MERCHANT_STATUS", respSame.status)
	tok3808(t, "R2_SAME_MERCHANT_CODE", respSame.code)
	tok3808(t, "R2_SAME_MERCHANT_MEMBERS", int(afterA-beforeA))
	tok3808(t, "R2_SAME_MERCHANT_MEMBER_LOCAL_ID", memberLocalID)
	tok3808(t, "R2_SAME_MERCHANT_BIND_IAM_SUB", bindIAMSub)
	tok3808(t, "R2_SAME_MERCHANT_LOCAL_ACTIVE", localActive)

	require.Equal(t, http.StatusCreated, respSame.status, respSame.raw)
	assert.Equal(t, 20100, respSame.code, respSame.raw)
	assert.EqualValues(t, 1, afterA-beforeA, "同商户续做必须添加成员")
	assert.Equal(t, 1, memberLocalID, "merchant_members.user_id 必须是本地 users.id")
	assert.Equal(t, 1, bindIAMSub, "IAM bind 主体必须是 users.iam_sub")
	assert.Equal(t, 1, localActive, "同商户续做必须刷新本地缓存为 active")

	// --- Case 2: direct user_ids binding with the IAM sub ---
	localID2 := uuid.NewString()
	iamSub2 := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localID2, IAMSub: iamSub2, TenantID: orgD, OrgID: orgD,
		Username: "qa-3808-direct", Name: "直绑用户", Email: "qa-3808-direct@example.test",
		Status: "active", Role: "staff", Roles: []string{"staff"},
	}).Error)
	stub2 := newIAM3136(t, allBindsOK3136)

	respDirect := addMember3136(t, actor, merchantD.ID,
		`{"user_ids":[{"user_id":"`+iamSub2+`","role":"merchant_staff"}]}`)

	var memberD models.MerchantMember
	memberDErr := db.Where("merchant_id = ? AND user_id = ?", merchantD.ID, localID2).First(&memberD).Error
	directLocalID := flag3808(memberDErr == nil && memberD.UserID == localID2)
	directBindIAMSub := 0
	for _, path := range stub2.binds() {
		if strings.Contains(path, "/users/"+iamSub2+"/bind") {
			directBindIAMSub = 1
			break
		}
	}

	tok3808(t, "R2_DIRECT_IAM_SUB_STATUS", respDirect.status)
	tok3808(t, "R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID", directLocalID)

	require.Equal(t, http.StatusCreated, respDirect.status, respDirect.raw)
	assert.Equal(t, 20100, respDirect.code, respDirect.raw)
	assert.Equal(t, 1, directLocalID, "直绑传入 IAM sub 时成员 user_id 仍必须是本地 users.id")
	assert.Equal(t, 1, directBindIAMSub, "直绑 IAM bind 主体必须是 users.iam_sub")

	// --- Case 3: direct user_ids with an unknown id (no local row) ---
	stub3 := newIAM3136(t, allBindsOK3136)
	unknownID := uuid.NewString()
	beforeE := memberCount3136(t, merchantE.ID)
	respMissing := addMember3136(t, actor, merchantE.ID,
		`{"user_ids":[{"user_id":"`+unknownID+`","role":"merchant_staff"}]}`)
	afterE := memberCount3136(t, merchantE.ID)
	needInvite := 0
	if v, ok := jsonMap3136(respMissing.body, "data")["need_invite"].(bool); ok && v {
		needInvite = 1
	}

	tok3808(t, "R2_MISSING_LOCAL_STATUS", respMissing.status)
	tok3808(t, "R2_MISSING_LOCAL_MEMBERS", int(afterE-beforeE))
	tok3808(t, "R2_MISSING_LOCAL_IAM_WRITES", stub3.writeCount())

	require.Equal(t, http.StatusConflict, respMissing.status, respMissing.raw)
	assert.Equal(t, 40911, respMissing.code, respMissing.raw)
	assert.Equal(t, 1, needInvite, "本地无行直绑必须 fail-closed 并提示 need_invite")
	assert.EqualValues(t, 0, afterE-beforeE, "不得写入成员行")
	assert.Equal(t, 0, stub3.writeCount(), "fail-closed 路径不得写 IAM")
}
