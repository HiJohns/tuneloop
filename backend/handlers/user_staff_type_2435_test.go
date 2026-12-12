package handlers

// #3162 翻转（原 #2435）：PUT /users/me 的 id_photo_other_type 已退役 ——
// 字段仍可提交（旧客户端兼容），但一律接受并忽略：不校验枚举、不加锁、不写库。

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/models"
)

func TestUpdateCurrentUser_SecondDocType_2435(t *testing.T) {
	db, router, _, userID := setupUpdateCurrentUserTest(t, http.StatusOK)

	put := func(body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPut, "/api/users/me", bytes.NewReader([]byte(body)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}

	// 旧客户端自报类型 → 接受但忽略（列保持 NULL）
	w := put(`{"id_photo_other_type":"student"}`)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var user models.User
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	assert.Nil(t, user.IdPhotoOtherType, "#3162: PUT 不再写历史类型列")

	// 非法枚举也不再是 40002（字段已退役，不做任何校验）
	w = put(`{"id_photo_other_type":"bad"}`)
	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	assert.Nil(t, user.IdPhotoOtherType, "非法值同样不得写库")

	// 已认证状态不再构成 40903 锁：任意值都被忽略而非拒绝
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{
			"id_photo_other_verified": true,
			"id_photo_other_type":     "student",
		}).Error)
	w = put(`{"id_photo_other_type":"teacher"}`)
	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType)
	assert.Equal(t, "student", *user.IdPhotoOtherType, "历史值原样保留，不被旧客户端覆盖")
}
