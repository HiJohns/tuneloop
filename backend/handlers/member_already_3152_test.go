package handlers

// #3152 — 三端点成员创建「已是成员」幂等口径统一（#3139 D8 显式排除的缺口）。
//
// 修复前：网点 / 中转入口命中「已是本网点成员」时静默 continue → directly_added
// 为空 → 落「没有可添加用户」分支，返回 400/40001（网点，英文）或 400/40002
// （中转）；商户入口（#3136 RC4）早已是幂等成功（already_member）。
//
// 每个观测值先 `#3152 NAME=<int>` 输出（证据 runner 抓取；红样 `-overlay` 换回
// 旧 core 时也要取到旧取值），再做 require/assert —— require 提前中止不得吞掉 token。

import (
	"net/http"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// tok3152 输出一行 runner 可 grep 的中性观测值（红/绿样共用同一用例）。
func tok3152(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3152 %s=%d", name, value)
}

// directAdded3152 取 data.directly_added 数组（缺失/类型不符 = nil）。
func directAdded3152(body map[string]interface{}) []interface{} {
	data, _ := body["data"].(map[string]interface{})
	list, _ := data["directly_added"].([]interface{})
	return list
}

// firstEntry3152 取 data.directly_added[0]（缺失/类型不符 = nil）。
func firstEntry3152(body map[string]interface{}) map[string]interface{} {
	list := directAdded3152(body)
	if len(list) == 0 {
		return nil
	}
	entry, _ := list[0].(map[string]interface{})
	return entry
}

// entryFlag3152 读取条目上的布尔/数值标记（true → 1，false/缺失 → 0）。
func entryFlag3152(entry map[string]interface{}, key string) int {
	if entry == nil {
		return 0
	}
	switch v := entry[key].(type) {
	case bool:
		if v {
			return 1
		}
	case float64:
		return int(v)
	}
	return 0
}

// entryHas3152 判断条目是否携带某个键（首次添加不得带 already_member / message）。
func entryHas3152(entry map[string]interface{}, key string) int {
	if entry == nil {
		return 0
	}
	if _, ok := entry[key]; ok {
		return 1
	}
	return 0
}

// entryRole3152 读取条目 role（缺失 = 空串）。
func entryRole3152(entry map[string]interface{}) string {
	if entry == nil {
		return ""
	}
	role, _ := entry["role"].(string)
	return role
}

// entryMsgCJK3152 读取条目 message 并判定是否含 CJK。
func entryMsgCJK3152(entry map[string]interface{}) int {
	if entry == nil {
		return 0
	}
	return msgCJK3139(entry["message"])
}

// storedSiteRole3152 直读 DB 真值（不用响应体自证）。
func storedSiteRole3152(t *testing.T, siteID, userID string) string {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	var rows []models.SiteMember
	require.NoError(t, db.Where("site_id = ? AND user_id = ?", siteID, userID).Find(&rows).Error)
	if len(rows) == 0 {
		return ""
	}
	return rows[0].Role
}

// TestSiteAddMemberAlreadyMember3152 covers R1: the site endpoint must answer
// 201/20100 for a first add and an idempotent 201/20100 + already_member=true +
// Chinese message on retries — without a second row, without a second IAM bind,
// and without silently rewriting the existing role.
func TestSiteAddMemberAlreadyMember3152(t *testing.T) {
	testfixtures.SetupTestDB(t)
	shared, siteOrg, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
	siteID := uuid.NewString()
	seedSite3139(t, siteID, shared, siteOrg, "normal")

	actor := testutil.TestActor{
		TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}
	stub := newIAM3139(t, allBindsOK3139)
	uid := uuid.NewString()
	seedUser3139(t, uid, shared, siteOrg, "qa3152-site")

	router := router3139(t, actor)
	path := "/sites/" + siteID + "/members"
	body := `{"user_ids":[{"user_id":"` + uid + `","role":"site_member"}]}`

	first := postJSON3139(t, router, path, body)
	firstEntry := firstEntry3152(first.body)
	firstAlready := entryFlag3152(firstEntry, "already_member")
	firstMsgField := entryHas3152(firstEntry, "message")

	retry := postJSON3139(t, router, path, body)
	retryEntry := firstEntry3152(retry.body)
	retryAlready := entryFlag3152(retryEntry, "already_member")
	retryMsgCJK := entryMsgCJK3152(retryEntry)

	// 第三次用不同角色重试：不得隐式改角色（响应与 DB 都保持既有 site_member）。
	roleDiff := postJSON3139(t, router, path,
		`{"user_ids":[{"user_id":"`+uid+`","role":"site_admin"}]}`)
	roleDiffEntry := firstEntry3152(roleDiff.body)
	roleDiffAlready := entryFlag3152(roleDiffEntry, "already_member")
	roleDiffRoleKept := 0
	if entryRole3152(roleDiffEntry) == "site_member" && storedSiteRole3152(t, siteID, uid) == "site_member" {
		roleDiffRoleKept = 1
	}
	roleKept := 0
	if entryRole3152(retryEntry) == "site_member" {
		roleKept = 1
	}

	rows := siteMembers3139(t, siteID)
	bindCalls := stub.bindCount()

	tok3152(t, "SITE_FIRST_STATUS", first.status)
	tok3152(t, "SITE_FIRST_CODE", first.code)
	tok3152(t, "SITE_FIRST_ALREADY_FIELD", firstAlready)
	tok3152(t, "SITE_FIRST_MSG_FIELD", firstMsgField)
	tok3152(t, "SITE_RETRY_STATUS", retry.status)
	tok3152(t, "SITE_RETRY_CODE", retry.code)
	tok3152(t, "SITE_ALREADY", retryAlready)
	tok3152(t, "SITE_MSG_CJK", retryMsgCJK)
	tok3152(t, "SITE_MEMBER_ROWS", int(rows))
	tok3152(t, "SITE_BIND_CALLS", bindCalls)
	tok3152(t, "SITE_ROLE_KEPT", roleKept)
	tok3152(t, "SITE_ROLE_DIFF_STATUS", roleDiff.status)
	tok3152(t, "SITE_ROLE_DIFF_ALREADY", roleDiffAlready)
	tok3152(t, "SITE_ROLE_DIFF_ROLE_KEPT", roleDiffRoleKept)

	// 首次添加：成功码与条目形状逐字不变（不携带 already_member / message）。
	require.Equal(t, http.StatusCreated, first.status, first.raw)
	assert.Equal(t, 20100, first.code, first.raw)
	assert.Equal(t, 0, firstAlready, "首次添加的条目不携带 already_member：%s", first.raw)
	assert.Equal(t, 0, firstMsgField, "首次添加的条目不携带 message：%s", first.raw)

	// 重复添加：幂等成功 + 中文提示 + 不增行 / 不重复 bind。
	require.Equal(t, http.StatusCreated, retry.status, retry.raw)
	assert.Equal(t, 20100, retry.code, retry.raw)
	assert.Equal(t, 1, retryAlready, "重复添加必须标 already_member：%s", retry.raw)
	assert.Equal(t, 1, retryMsgCJK, "重复添加必须给中文提示：%s", retry.raw)
	assert.EqualValues(t, 1, rows, "重复添加不得产生第二条成员行")
	assert.Equal(t, 1, bindCalls, "重复添加不得再调 IAM bind")
	assert.Equal(t, 1, roleKept, "重复添加的条目角色必须是既有角色：%s", retry.raw)

	// 异角色重复添加：仍是幂等成功，且不隐式改角色。
	require.Equal(t, http.StatusCreated, roleDiff.status, roleDiff.raw)
	assert.Equal(t, 1, roleDiffAlready, "异角色重复添加仍是 already_member：%s", roleDiff.raw)
	assert.Equal(t, 1, roleDiffRoleKept, "已是成员时不得隐式改角色：%s", roleDiff.raw)
}

// TestTransitAddMemberAlreadyMember3152 covers R2: the transit endpoint keeps
// its 200/20000 success code and becomes idempotent on repeat adds.
func TestTransitAddMemberAlreadyMember3152(t *testing.T) {
	testfixtures.SetupTestDB(t)
	platform, branchOrg, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
	siteID := uuid.NewString()
	seedSite3139(t, siteID, platform, branchOrg, "transit")

	actor := testutil.TestActor{
		TenantID: platform, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}
	stub := newIAM3139(t, allBindsOK3139)
	uid := uuid.NewString()
	seedUser3139(t, uid, platform, branchOrg, "qa3152-transit")

	router := router3139(t, actor)
	path := "/admin/transit-sites/" + siteID + "/members"
	body := `{"user_id":"` + uid + `","role":"site_member"}`

	first := postJSON3139(t, router, path, body)
	firstEntry := firstEntry3152(first.body)
	firstAlready := entryFlag3152(firstEntry, "already_member")

	retry := postJSON3139(t, router, path, body)
	retryEntry := firstEntry3152(retry.body)
	retryAlready := entryFlag3152(retryEntry, "already_member")
	retryMsgCJK := entryMsgCJK3152(retryEntry)

	roleDiff := postJSON3139(t, router, path, `{"user_id":"`+uid+`","role":"site_admin"}`)
	roleDiffEntry := firstEntry3152(roleDiff.body)
	roleDiffRoleKept := 0
	if entryRole3152(roleDiffEntry) == "site_member" && storedSiteRole3152(t, siteID, uid) == "site_member" {
		roleDiffRoleKept = 1
	}
	roleKept := 0
	if entryRole3152(retryEntry) == "site_member" {
		roleKept = 1
	}

	rows := siteMembers3139(t, siteID)
	bindCalls := stub.bindCount()

	tok3152(t, "TRANSIT_FIRST_STATUS", first.status)
	tok3152(t, "TRANSIT_FIRST_CODE", first.code)
	tok3152(t, "TRANSIT_FIRST_ALREADY_FIELD", firstAlready)
	tok3152(t, "TRANSIT_RETRY_STATUS", retry.status)
	tok3152(t, "TRANSIT_RETRY_CODE", retry.code)
	tok3152(t, "TRANSIT_ALREADY", retryAlready)
	tok3152(t, "TRANSIT_MSG_CJK", retryMsgCJK)
	tok3152(t, "TRANSIT_MEMBER_ROWS", int(rows))
	tok3152(t, "TRANSIT_BIND_CALLS", bindCalls)
	tok3152(t, "TRANSIT_ROLE_KEPT", roleKept)
	tok3152(t, "TRANSIT_ROLE_DIFF_STATUS", roleDiff.status)
	tok3152(t, "TRANSIT_ROLE_DIFF_ROLE_KEPT", roleDiffRoleKept)

	require.Equal(t, http.StatusOK, first.status, first.raw)
	assert.Equal(t, 20000, first.code, first.raw)
	assert.Equal(t, 0, firstAlready, "首次添加的条目不携带 already_member：%s", first.raw)

	require.Equal(t, http.StatusOK, retry.status, retry.raw)
	assert.Equal(t, 20000, retry.code, retry.raw)
	assert.Equal(t, 1, retryAlready, "重复添加必须标 already_member：%s", retry.raw)
	assert.Equal(t, 1, retryMsgCJK, "重复添加必须给中文提示：%s", retry.raw)
	assert.EqualValues(t, 1, rows, "重复添加不得产生第二条成员行")
	assert.Equal(t, 1, bindCalls, "重复添加不得再调 IAM bind")
	assert.Equal(t, 1, roleKept, "重复添加的条目角色必须是既有角色：%s", retry.raw)

	require.Equal(t, http.StatusOK, roleDiff.status, roleDiff.raw)
	assert.Equal(t, 1, roleDiffRoleKept, "已是成员时不得隐式改角色：%s", roleDiff.raw)
}

// TestMerchantAddMemberAlreadyMember3152 covers R3(a): the merchant entry now
// carries the same Chinese message as site/transit (its already_member
// semantics and 201/20100 success code stay unchanged, #3136).
func TestMerchantAddMemberAlreadyMember3152(t *testing.T) {
	testfixtures.SetupTestDB(t)
	db := testfixtures.GetTestDB(t)
	shared, orgA, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
	merchantID := uuid.NewString()
	seedMerchant3139(t, merchantID, shared, orgA, "QA-3152-Merchant")

	actor := testutil.TestActor{
		TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}
	// 商户路径的 IAM 探针由 #3136 夹具提供（CreateOrGetUser 冲突预检 + bind）。
	newIAM3136(t, allBindsOK3136)
	uid := uuid.NewString()
	seedUser3139(t, uid, shared, orgA, "qa3152-merchant")

	first := addMember3136(t, actor, merchantID, `{"user_id":"`+uid+`","role":"site_member"}`)
	firstEntry := firstEntry3152(first.body)
	firstAlready := entryFlag3152(firstEntry, "already_member")

	retry := addMember3136(t, actor, merchantID, `{"user_id":"`+uid+`","role":"merchant_admin"}`)
	retryEntry := firstEntry3152(retry.body)
	retryAlready := entryFlag3152(retryEntry, "already_member")
	retryMsgCJK := entryMsgCJK3152(retryEntry)

	var rows []models.MerchantMember
	require.NoError(t, db.Where("merchant_id = ? AND user_id = ?", merchantID, uid).Find(&rows).Error)
	roleKept := 0
	if entryRole3152(retryEntry) == "site_member" {
		roleKept = 1
	}

	tok3152(t, "MERCHANT_FIRST_STATUS", first.status)
	tok3152(t, "MERCHANT_FIRST_CODE", first.code)
	tok3152(t, "MERCHANT_FIRST_ALREADY_FIELD", firstAlready)
	tok3152(t, "MERCHANT_RETRY_STATUS", retry.status)
	tok3152(t, "MERCHANT_RETRY_CODE", retry.code)
	tok3152(t, "MERCHANT_ALREADY", retryAlready)
	tok3152(t, "MERCHANT_MSG_CJK", retryMsgCJK)
	tok3152(t, "MERCHANT_MEMBER_ROWS", len(rows))
	tok3152(t, "MERCHANT_ROLE_KEPT", roleKept)

	require.Equal(t, http.StatusCreated, first.status, first.raw)
	assert.Equal(t, 20100, first.code, first.raw)
	assert.Equal(t, 0, firstAlready, "首次添加的条目不携带 already_member：%s", first.raw)

	require.Equal(t, http.StatusCreated, retry.status, retry.raw)
	assert.Equal(t, 20100, retry.code, retry.raw)
	assert.Equal(t, 1, retryAlready, "重复添加必须标 already_member：%s", retry.raw)
	assert.Equal(t, 1, retryMsgCJK, "商户幂等条目必须给中文提示（#3152 三端点同形）：%s", retry.raw)
	assert.Equal(t, 1, len(rows), "重复添加不得产生第二条成员行")
	assert.Equal(t, 1, roleKept, "重复添加的条目角色必须是既有角色：%s", retry.raw)
}

// TestAddMemberInvalidStillFails3152 covers R3(b): «no identifiable entry» is
// NOT «already a member». Both forms that reach the two-empty branch must stay
// 400 with each endpoint's own code — the idempotent path must never swallow an
// invalid request into a 2xx.
func TestAddMemberInvalidStillFails3152(t *testing.T) {
	testfixtures.SetupTestDB(t)
	shared, siteOrg := uuid.NewString(), uuid.NewString()
	siteID, transitID := uuid.NewString(), uuid.NewString()
	seedSite3139(t, siteID, shared, siteOrg, "normal")
	seedSite3139(t, transitID, shared, siteOrg, "transit")

	actor := testutil.TestActor{
		TenantID: shared, OrgID: siteOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1,
	}
	newIAM3139(t, allBindsOK3139)
	router := router3139(t, actor)

	// 形态 A：`user_ids: []` → core 的「没有可添加条目」守卫（两端口同为 400/40001）。
	emptySite := postJSON3139(t, router, "/sites/"+siteID+"/members", `{"user_ids":[]}`)
	emptyTransit := postJSON3139(t, router, "/admin/transit-sites/"+transitID+"/members", `{"user_ids":[]}`)

	// 形态 B：条目缺 user_id → 进入「directly_added / bind_errors 两空」分支，
	// 各端点保持既有 code（site 40001、transit 40002）。
	siteResp := postJSON3139(t, router, "/sites/"+siteID+"/members",
		`{"user_ids":[{"role":"site_member"}]}`)
	transitResp := postJSON3139(t, router, "/admin/transit-sites/"+transitID+"/members",
		`{"user_ids":[{"role":"site_member"}]}`)

	tok3152(t, "INVALID_SITE_STATUS", siteResp.status)
	tok3152(t, "INVALID_SITE_CODE", siteResp.code)
	tok3152(t, "INVALID_TRANSIT_STATUS", transitResp.status)
	tok3152(t, "INVALID_TRANSIT_CODE", transitResp.code)

	// 形态 A 不得被吞成 2xx（无 token，仅负例断言）。
	require.Equal(t, http.StatusBadRequest, emptySite.status, emptySite.raw)
	require.Equal(t, http.StatusBadRequest, emptyTransit.status, emptyTransit.raw)

	require.Equal(t, http.StatusBadRequest, siteResp.status, siteResp.raw)
	assert.Equal(t, 40001, siteResp.code, siteResp.raw)
	require.Equal(t, http.StatusBadRequest, transitResp.status, transitResp.raw)
	assert.Equal(t, 40002, transitResp.code, transitResp.raw)
}
