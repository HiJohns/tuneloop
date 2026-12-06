package handlers

// #2979：重复收货地址必须返回结构化 `data.address_id`，让客户端自动选中已有地址，
// 而不是「提示后继续建单」。
//
// 覆盖 Accepted Plan #2979 Rev 1 的 R1 行：
//   - 首次创建 200；同一四元组（user_id + recipient_name + phone + detail）再提交 → 409 / 40900
//     且 `data.address_id` == 首条 id，库里仍只有 1 行；
//   - 重复响应文案是 CJK 且不含「数据冲突」（L3 通用兜底不得进入用户可见路径）；
//   - 既有行不被重复请求改写（`is_default` 按现值 false 保持）；
//   - 负例：`detail` 不同的地址正常新增（不得误判为重复）。

import (
	"net/http"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

const dupAddressPath2979 = "/api/user/addresses"

// duplicatePayload2979 是 R1 的精确输入：四元组重复判定只看 recipient_name/phone/detail。
func duplicatePayload2979(detail string) map[string]interface{} {
	return map[string]interface{}{
		"recipient_name": "张三",
		"phone":          "13800000000",
		"province":       "北京市",
		"city":           "东城区",
		"district":       "",
		"detail":         detail,
		"is_default":     true,
	}
}

func isCJK2979(s string) bool {
	for _, r := range s {
		if r >= '\u4e00' && r <= '\u9fff' {
			return true
		}
	}
	return false
}

func bit2979(v bool) string {
	if v {
		return "1"
	}
	return "0"
}

func TestUserAddressDuplicate2979(t *testing.T) {
	iamSub := uuid.New().String()
	router, db := setupUserAddressTest(t, iamSub)
	seedAddressUser2765(t, db, iamSub)

	// 1) 首次创建：同一四元组的第一条（is_default 传 false，便于验证重复请求不改写既有行）。
	first := duplicatePayload2979("某路1号")
	first["is_default"] = false
	code, resp := addrCall(t, router, "POST", dupAddressPath2979, first)
	require.Equal(t, http.StatusCreated, code, "首次创建应 201 Created（CreateAddress 既有契约）")
	t.Logf("CASE_FIRST_HTTP=%d", code)
	t.Logf("CASE_FIRST_CODE=%d", int(resp["code"].(float64)))

	var seeded models.UserAddress
	require.NoError(t, db.Where("recipient_name = ? AND phone = ?", "张三", "13800000000").First(&seeded).Error)
	require.Equal(t, "某路1号", seeded.Detail)
	require.False(t, seeded.IsDefault, "夹具：首条地址不是默认地址")

	// 2) 重复提交：四元组完全相同（is_default 这次传 true，验证不写库）。
	code, resp = addrCall(t, router, "POST", dupAddressPath2979, duplicatePayload2979("某路1号"))
	t.Logf("CASE_DUP_HTTP=%d", code)
	assert.Equal(t, http.StatusConflict, code, "重复地址应 409")

	dupCode := 0
	if v, ok := resp["code"].(float64); ok {
		dupCode = int(v)
	}
	t.Logf("CASE_DUP_CODE=%d", dupCode)
	assert.Equal(t, 40900, dupCode, "重复地址应沿用 40900（D1 不新增业务码）")

	data, _ := resp["data"].(map[string]interface{})
	returnedID, _ := data["address_id"].(string)
	t.Logf("CASE_DUP_ADDRESS_ID_MATCH=%s", bit2979(returnedID == seeded.ID))
	assert.Equal(t, seeded.ID, returnedID, "重复响应必须携带既有地址 id")

	// data.address 必须是既有行（前端据此原样选中，不写库）。
	addressObj, _ := data["address"].(map[string]interface{})
	returnedIsDefault := true
	if v, ok := addressObj["is_default"].(bool); ok {
		returnedIsDefault = v
	}
	t.Logf("CASE_DUP_IS_DEFAULT=%s", bit2979(returnedIsDefault))
	assert.False(t, returnedIsDefault, "data.address.is_default 必须是现值（false）")

	msg, _ := resp["message"].(string)
	t.Logf("CASE_DUP_MSG_CJK=%s", bit2979(isCJK2979(msg)))
	t.Logf("CASE_DUP_MSG_NO_CONFLICT=%s", bit2979(!strings.Contains(msg, "数据冲突")))
	assert.True(t, isCJK2979(msg), "重复地址文案必须是中文")
	assert.NotContains(t, msg, "数据冲突", "不得复用 L3 通用冲突文案")

	// 库里仍只有 1 行，且既有行 is_default 未被重复请求改写。
	var rows int64
	require.NoError(t, db.Model(&models.UserAddress{}).Count(&rows).Error)
	t.Logf("CASE_DUP_ROWS=%d", rows)
	assert.Equal(t, int64(1), rows, "重复请求不得新增行")

	var afterDup models.UserAddress
	require.NoError(t, db.Where("id = ?", seeded.ID).First(&afterDup).Error)
	assert.False(t, afterDup.IsDefault, "重复请求不得改写既有行")

	// 3) 负例：detail 不同 → 正常新增（重复判定只看四元组）。
	code, resp = addrCall(t, router, "POST", dupAddressPath2979, duplicatePayload2979("某路2号"))
	diffCode := 0
	if v, ok := resp["code"].(float64); ok {
		diffCode = int(v)
	}
	// 计划矩阵写作「200」，实际 CreateAddress 以 201 Created + code 20000 返回成功；
	// 这里记录真实状态码并另给成功语义 token，避免把 409（被误判重复）当成通过。
	t.Logf("CASE_DIFF_HTTP=%d", code)
	t.Logf("CASE_DIFF_CODE=%d", diffCode)
	t.Logf("CASE_DIFF_SUCCESS=%s", bit2979(code == http.StatusOK || code == http.StatusCreated))
	assert.NotEqual(t, http.StatusConflict, code, "不同 detail 不得被判定为重复")
	assert.True(t, code == http.StatusOK || code == http.StatusCreated, "不同 detail 应创建成功")
	assert.Equal(t, 20000, diffCode)
	require.NoError(t, db.Model(&models.UserAddress{}).Count(&rows).Error)
	t.Logf("CASE_DIFF_ROWS=%d", rows)
	assert.Equal(t, int64(2), rows, "不同 detail 必须新增第二行")

	ok := (code == http.StatusOK || code == http.StatusCreated) && rows == 2 && returnedID == seeded.ID && !returnedIsDefault &&
		isCJK2979(msg) && !strings.Contains(msg, "数据冲突")
	t.Logf("R1_OK=%s", bit2979(ok))
	assert.True(t, ok, "R1 全部断言必须成立")
}
