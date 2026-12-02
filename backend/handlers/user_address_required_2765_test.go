package handlers

// #2765: POST/PUT /api/user/addresses 的必填校验回归。
//
// 覆盖 Issue 要求的三类（空 body / 缺字段 / 类型错误）+ 空白串 + 直辖市（district
// 可空）+ 更新空 body 不得清空既有行。计划：Accepted Plan #2765 §3.4 / Decision
// Lock D1–D3、D8。

import (
	"fmt"
	"net/http"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// addressRequiredFields2765 mirrors Decision Lock D1 (order = reporting order).
var addressRequiredFields2765 = []struct {
	json  string
	label string
}{
	{"recipient_name", "收件人"},
	{"phone", "手机号"},
	{"province", "省份"},
	{"city", "城市"},
	{"detail", "详细地址"},
}

// validAddress2765 returns a payload that satisfies every required field.
func validAddress2765() map[string]interface{} {
	return map[string]interface{}{
		"recipient_name": "张三",
		"phone":          "13800000000",
		"province":       "北京市",
		"city":           "东城区",
		"detail":         "某路1号",
	}
}

// without2765 clones the valid payload without `key`.
func without2765(key string) map[string]interface{} {
	body := validAddress2765()
	delete(body, key)
	return body
}

// with2765 clones the valid payload with `key` overridden.
func with2765(key string, value interface{}) map[string]interface{} {
	body := validAddress2765()
	body[key] = value
	return body
}

// seedAddressUser2765 seeds the local users row so addressGuard resolves without
// creating a shadow user (same shape as TestUserAddress_LoggedIn_CRUD).
func seedAddressUser2765(t *testing.T, db *gorm.DB, iamSub string) {
	t.Helper()
	require.NoError(t, db.Exec(`INSERT INTO users (id, iam_sub, tenant_id, org_id, name, status, is_shadow, created_at, updated_at)
		VALUES (?, ?, ?, ?, 'U', 'active', false, now(), now())`,
		uuid.New().String(), iamSub, uuid.New().String(), uuid.New().String()).Error)
}

// TestUserAddressRequired2765Create 表驱动覆盖创建路径的四类拒绝形态。
func TestUserAddressRequired2765Create(t *testing.T) {
	iamSub := uuid.New().String()
	router, db := setupUserAddressTest(t, iamSub)
	seedAddressUser2765(t, db, iamSub)

	const path = "/api/user/addresses"

	// 空 body：{}（全部字段为 Go 零值）
	code, resp := addrCall(t, router, "POST", path, map[string]interface{}{})
	assert.Equal(t, http.StatusBadRequest, code, "POST {} 应 400")
	assert.Equal(t, float64(40002), resp["code"])
	assert.Equal(t, "参数不合法：收件人不能为空", resp["message"])
	t.Logf("CREATE_EMPTY_BODY_STATUS=%d", code)
	t.Logf("CREATE_EMPTY_BODY_CODE=%v", int(resp["code"].(float64)))
	t.Logf("CREATE_EMPTY_BODY_MSG=%v", resp["message"])

	// 无 body（ShouldBindJSON 拿到 EOF）
	code, resp = addrCall(t, router, "POST", path, nil)
	assert.Equal(t, http.StatusBadRequest, code, "POST 无 body 应 400")
	assert.Equal(t, float64(40002), resp["code"])
	assert.Equal(t, "参数不合法，请检查后重试", resp["message"])
	t.Logf("CREATE_NO_BODY_MSG=%v", resp["message"])

	// 逐个缺 5 个必填字段：报错顺序即 D1 顺序
	missingCases := 0
	for _, f := range addressRequiredFields2765 {
		want := "参数不合法：" + f.label + "不能为空"
		code, resp = addrCall(t, router, "POST", path, without2765(f.json))
		assert.Equal(t, http.StatusBadRequest, code, "缺 %s 应 400", f.json)
		assert.Equal(t, float64(40002), resp["code"], "缺 %s code 应 40002", f.json)
		assert.Equal(t, want, resp["message"], "缺 %s 应点名 %s", f.json, f.label)
		if code == http.StatusBadRequest && resp["code"] == float64(40002) && resp["message"] == want {
			missingCases++
		}
	}
	t.Logf("CREATE_MISSING_FIELD_CASES=%d", missingCases)

	// 空白串：required 校验会放行，必须由 TrimSpace 判定拦下
	whitespaceRejected := 0
	for _, tc := range []struct {
		field string
		label string
	}{
		{"recipient_name", "收件人"},
		{"detail", "详细地址"},
	} {
		code, resp = addrCall(t, router, "POST", path, with2765(tc.field, "   "))
		assert.Equal(t, http.StatusBadRequest, code, "%s 空白串应 400", tc.field)
		assert.Equal(t, "参数不合法："+tc.label+"不能为空", resp["message"])
		if code == http.StatusBadRequest {
			whitespaceRejected++
		}
	}
	require.Equal(t, 2, whitespaceRejected, "两处空白串都必须被拒")
	// 计划口径：任一处空白串被放行即判红，故 token 为 1/0 而非计数。
	whitespaceToken := 0
	if whitespaceRejected == 2 {
		whitespaceToken = 1
	}
	t.Logf("CREATE_WHITESPACE_REJECTED=%d", whitespaceToken)

	// 类型错误：解码期先于必填判定，文案 owner 仍是 bindmsg
	code, resp = addrCall(t, router, "POST", path, with2765("province", 123))
	assert.Equal(t, http.StatusBadRequest, code)
	assert.Equal(t, "参数不合法：省份类型不正确", resp["message"])
	t.Logf("CREATE_TYPE_ERROR_MSG=%v", resp["message"])

	// 被拒请求零写入
	var rows int64
	require.NoError(t, db.Model(&models.UserAddress{}).Count(&rows).Error)
	t.Logf("CREATE_ROWS_AFTER_REJECT=%d", rows)
	assert.Zero(t, rows, "被拒请求不得写入任何地址")
}

// TestUserAddressRequired2765DistrictOptional 直辖市（无 district 级）不得被误拒。
func TestUserAddressRequired2765DistrictOptional(t *testing.T) {
	iamSub := uuid.New().String()
	router, db := setupUserAddressTest(t, iamSub)
	seedAddressUser2765(t, db, iamSub)

	code, resp := addrCall(t, router, "POST", "/api/user/addresses", map[string]interface{}{
		"recipient_name": "赵六",
		"phone":          "13700000000",
		"province":       "北京市",
		"city":           "东城区",
		"district":       "",
		"postal_code":    "",
		"detail":         "某路2号",
	})
	require.Equal(t, http.StatusCreated, code, "%v", resp)
	assert.Equal(t, float64(20000), resp["code"])

	detail, _ := resp["data"].(map[string]interface{})["detail"].(string)
	assert.Equal(t, "某路2号", detail, "直辖市地址的 detail 必须落库")
	t.Logf("CREATE_VALID_STATUS=%d", code)
	districtOptional := 0
	if code == http.StatusCreated && detail == "某路2号" {
		districtOptional = 1
	}
	t.Logf("CREATE_DISTRICT_OPTIONAL=%d", districtOptional)
}

// TestUserAddressRequired2765Update 更新路径：空/缺字段拒绝且不清空既有行。
func TestUserAddressRequired2765Update(t *testing.T) {
	iamSub := uuid.New().String()
	router, db := setupUserAddressTest(t, iamSub)
	seedAddressUser2765(t, db, iamSub)

	code, resp := addrCall(t, router, "POST", "/api/user/addresses", map[string]interface{}{
		"recipient_name": "张三",
		"phone":          "13800000000",
		"province":       "北京市",
		"city":           "东城区",
		"detail":         "某路1号",
		"is_default":     true,
	})
	require.Equal(t, http.StatusCreated, code, "%v", resp)
	addrID := resp["data"].(map[string]interface{})["id"].(string)

	var before models.UserAddress
	require.NoError(t, db.Where("id = ?", addrID).First(&before).Error)

	path := "/api/user/addresses/" + addrID

	// PUT {}
	code, resp = addrCall(t, router, "PUT", path, map[string]interface{}{})
	assert.Equal(t, http.StatusBadRequest, code, "PUT {} 应 400")
	assert.Equal(t, float64(40002), resp["code"])
	assert.Equal(t, "参数不合法：收件人不能为空", resp["message"])
	t.Logf("UPDATE_EMPTY_BODY_STATUS=%d", code)
	t.Logf("UPDATE_EMPTY_BODY_CODE=%v", int(resp["code"].(float64)))
	t.Logf("UPDATE_EMPTY_BODY_MSG=%v", resp["message"])

	// 逐个缺 5 个必填字段
	missingCases := 0
	for _, f := range addressRequiredFields2765 {
		want := "参数不合法：" + f.label + "不能为空"
		code, resp = addrCall(t, router, "PUT", path, without2765(f.json))
		assert.Equal(t, http.StatusBadRequest, code, "PUT 缺 %s 应 400", f.json)
		assert.Equal(t, float64(40002), resp["code"], "PUT 缺 %s code 应 40002", f.json)
		assert.Equal(t, want, resp["message"], "PUT 缺 %s 应点名 %s", f.json, f.label)
		if code == http.StatusBadRequest && resp["code"] == float64(40002) && resp["message"] == want {
			missingCases++
		}
	}
	t.Logf("UPDATE_MISSING_FIELD_CASES=%d", missingCases)

	// 既有行逐字段不变（全字段覆盖 + 空体会就地清空，D3 要求前置拒绝）
	var afterReject models.UserAddress
	require.NoError(t, db.Where("id = ?", addrID).First(&afterReject).Error)
	unchanged := afterReject.RecipientName == before.RecipientName &&
		afterReject.Phone == before.Phone &&
		afterReject.Province == before.Province &&
		afterReject.City == before.City &&
		afterReject.Detail == before.Detail &&
		afterReject.IsDefault == before.IsDefault
	rowUnchanged := 0
	if unchanged {
		rowUnchanged = 1
	}
	t.Logf("UPDATE_ROW_UNCHANGED=%d", rowUnchanged)
	require.Equal(t, 1, rowUnchanged, "被拒的更新不得改变既有行")

	// 合法 PUT 仍生效
	code, resp = addrCall(t, router, "PUT", path, map[string]interface{}{
		"recipient_name": "李四",
		"phone":          "13800000001",
		"province":       "上海市",
		"city":           "浦东新区",
		"detail":         "某路9号",
		"is_default":     false,
	})
	assert.Equal(t, http.StatusOK, code, "%v", resp)
	t.Logf("UPDATE_VALID_STATUS=%d", code)

	var afterUpdate models.UserAddress
	require.NoError(t, db.Where("id = ?", addrID).First(&afterUpdate).Error)
	persisted := 0
	if afterUpdate.RecipientName == "李四" && afterUpdate.Phone == "13800000001" &&
		afterUpdate.Province == "上海市" && afterUpdate.City == "浦东新区" &&
		afterUpdate.Detail == "某路9号" {
		persisted = 1
	}
	t.Logf("UPDATE_VALID_PERSISTED=%d", persisted)
	require.Equal(t, 1, persisted, fmt.Sprintf("合法更新应落库，实际=%+v", afterUpdate))
}
