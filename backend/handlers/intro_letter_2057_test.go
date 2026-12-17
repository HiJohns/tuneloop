package handlers

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"testing"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #3162: 第二证件类型与介绍信已退役 —— 上传/审核都不再要求类型或介绍信。
// 本文件原 #2057 断言（student 缺介绍信 → 40902/40912、类型落库）已翻转。

// uploadFormExtra 构造 multipart 表单，在 side 之外附加 extra 字段。
func uploadFormExtra(side string, extra map[string]string) (*bytes.Buffer, string) {
	body := &bytes.Buffer{}
	w := multipart.NewWriter(body)
	_ = w.WriteField("side", side)
	for k, v := range extra {
		_ = w.WriteField(k, v)
	}
	hdr := make(textproto.MIMEHeader)
	hdr.Set("Content-Disposition", `form-data; name="file"; filename="id_`+side+`.jpg"`)
	hdr.Set("Content-Type", "image/jpeg")
	fw, err := w.CreatePart(hdr)
	if err != nil {
		panic(err)
	}
	_, _ = fw.Write(smallValidJPG())
	w.Close()
	return body, w.FormDataContentType()
}

func postSecondDoc(t *testing.T, router *gin.Engine, extra map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	body, ctype := uploadFormExtra("other", extra)
	req := httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

// #3162 翻转（原：student 缺介绍信 → 40902 + no_intro_letter）。
func TestIntroLetter_2057_StudentNoLongerRequiresLetter(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	// 第二证件以身份证正反面为前提（#2039）
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg"}).Error)
	router := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))

	w := postSecondDoc(t, router, map[string]string{"second_doc_type": "student"})
	assert.Equal(t, http.StatusOK, w.Code)
	assert.NotContains(t, w.Body.String(), "no_intro_letter")

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	assert.Nil(t, u.IntroLetterURL, "介绍信仍退役，不写入")
	require.NotNil(t, u.IdPhotoOtherType, "#3562: 第二证件类型随上传持久化")
	assert.Equal(t, "student", *u.IdPhotoOtherType)
	assert.False(t, u.IdPhotoOtherVerified, "提交后必须重置认证态")
}

// #3162 翻转（原：student + 介绍信 → 落 id_photo_other_type=student）。
func TestIntroLetter_2057_StudentWithLetterNotPersisted(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg"}).Error)
	router := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))

	w := postSecondDoc(t, router, map[string]string{
		"second_doc_type":  "student",
		"intro_letter_url": "id_photos/intro.jpg",
	})
	assert.Equal(t, http.StatusOK, w.Code)

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	assert.Nil(t, u.IntroLetterURL, "旧客户端传介绍信仍被忽略")
	require.NotNil(t, u.IdPhotoOtherType, "#3562: 合法类型随第二证件持久化")
	assert.Equal(t, "student", *u.IdPhotoOtherType)
}

// #3162 翻转（原：teacher 传入介绍信被忽略/清空 → 任意值都被忽略，两列 NULL）。
func TestIntroLetter_2057_AnyLetterValueIgnored(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg"}).Error)
	router := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))

	w := postSecondDoc(t, router, map[string]string{
		"second_doc_type":  "teacher",
		"intro_letter_url": "id_photos/should_be_ignored.jpg",
	})
	assert.Equal(t, http.StatusOK, w.Code)

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	assert.Nil(t, u.IntroLetterURL, "介绍信仍被忽略")
	require.NotNil(t, u.IdPhotoOtherType, "#3562: 第二证件类型随上传持久化")
	assert.Equal(t, "teacher", *u.IdPhotoOtherType)
}

// #3162 翻转（原：审核 student 缺介绍信 → 40912；带介绍信 → 写类型）。
func TestIntroLetter_2057_ReviewerApprovesWithoutTypeOrLetter(t *testing.T) {
	userID, batchID, db := setupSecondDocFixture(t, "second_doc", true)
	router := faceReviewRouter(t, uuid.New().String())

	w := postReview(t, router, batchID, map[string]interface{}{
		"action": "approve",
	})
	assert.Equal(t, http.StatusOK, w.Code)
	assert.NotContains(t, w.Body.String(), "no_intro_letter")

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	assert.True(t, u.IdPhotoOtherVerified, "第二证件复审只置认证态")
	assert.Nil(t, u.IdPhotoOtherType, "审核不再回填类型")

	// 旧客户端仍传 second_doc_type：接受并忽略，行为一致。
	userID2, batchID2, db2 := setupSecondDocFixture(t, "second_doc", true)
	w = postReview(t, router, batchID2, map[string]interface{}{
		"action": "approve", "second_doc_type": "student",
	})
	assert.Equal(t, http.StatusOK, w.Code)
	var u2 models.User
	require.NoError(t, db2.First(&u2, "id = ?", userID2).Error)
	assert.True(t, u2.IdPhotoOtherVerified)
	assert.Nil(t, u2.IdPhotoOtherType, "旧客户端传类型也不得回填")
}

// #2057 审计 H1 回归：GET /users/me 必须返回 intro_letter_url（历史值只读展示）
// 及第二证件认证态（同函数既有缺口，审计顺带补齐）。#3162 保持 historical_baseline 只读。
func TestGetCurrentUser_ReturnsIntroLetter_2057(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	key := "media/intro_letter_abc.webp"
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{
			"is_shadow":               false,
			"intro_letter_url":        key,
			"id_photo_other_type":     "student",
			"id_photo_other_verified": true,
		}).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := testutil.MakeCustomer(tenantID, userID).InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/users/me", (&UserStaffHandler{}).GetCurrentUser)

	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/users/me", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	assert.Equal(t, key, resp.Data["intro_letter_url"])
	assert.Equal(t, "student", resp.Data["id_photo_other_type"])
	assert.Equal(t, true, resp.Data["id_photo_other_verified"])
}
