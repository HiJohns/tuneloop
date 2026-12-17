package handlers

// #2435 restored by #3562: PUT /users/me validates/persists id_photo_other_type,
// locks it once verified (40903) and rejects clearing the type while a second
// document photo exists (40002).

import (
	"bytes"
	"encoding/json"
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

	// 合法类型 → 200，落库并回显。
	w := put(`{"id_photo_other_type":"student"}`)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	assert.Equal(t, 20000, resp.Code)
	assert.Equal(t, "student", resp.Data["id_photo_other_type"])
	var user models.User
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType)
	assert.Equal(t, "student", *user.IdPhotoOtherType)

	// 未认证时允许更新（带空格会被 trim）。
	w = put(`{"id_photo_other_type":" work "}`)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType)
	assert.Equal(t, "work", *user.IdPhotoOtherType)

	// 非法枚举 → 40002，不写库。
	w = put(`{"id_photo_other_type":"bad"}`)
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "40002")
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType)
	assert.Equal(t, "work", *user.IdPhotoOtherType, "非法值不得写库")

	// 已有第二证件照时清空类型 → 40002，保持原值。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Update("id_photo_other", "id_photos/other.jpg").Error)
	w = put(`{"id_photo_other_type":""}`)
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "40002")
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType)
	assert.Equal(t, "work", *user.IdPhotoOtherType)

	// 已认证时改类型 → 40903，原值不变。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{
			"id_photo_other_verified": true,
			"id_photo_other_type":     "student",
		}).Error)
	w = put(`{"id_photo_other_type":"teacher"}`)
	assert.Equal(t, http.StatusConflict, w.Code, w.Body.String())
	assert.Contains(t, w.Body.String(), "40903")
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoOtherType)
	assert.Equal(t, "student", *user.IdPhotoOtherType, "已认证类型不可修改")
}
