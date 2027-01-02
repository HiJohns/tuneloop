package handlers

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// smallValidJPG returns a tiny fake JPEG payload (the storage layer only
// checks content-type, not the actual image bytes).
func smallValidJPG() []byte {
	return []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01}
}

func setupIdPhotoTestDB(t *testing.T) (*gorm.DB, string, string) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID:       userID,
		TenantID: tenantID,
		OrgID:    tenantID,
		IAMSub:   userID,
		Role:     "USER",
		Status:   "active",
	}).Error)

	return db, tenantID, userID
}

// idPhotoRouter builds a router with the given actor injected as the JWT
// identity, mirroring how integration tests exercise handlers.
func idPhotoRouter(actor testutil.TestActor) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := NewUserOnboardingHandler()
	router.POST("/api/user/id-photo", h.UploadIDPhoto)
	router.GET("/api/user/id-photos", h.GetIdPhotos)
	router.DELETE("/api/user/id-photo", h.DeleteIdPhoto)
	router.GET("/api/user/:userId/id-photos", h.GetUserIdPhotos)
	router.POST("/api/admin/user-management/:id/id-photo", h.AdminUploadIDPhoto)
	router.DELETE("/api/admin/user-management/:id/id-photo", h.AdminDeleteIdPhoto)
	return router
}

func uploadForm(side string) (*bytes.Buffer, string) {
	body := &bytes.Buffer{}
	w := multipart.NewWriter(body)
	_ = w.WriteField("side", side)
	// #3562: 第二证件上传必须携带合法类型（共享夹具默认 student）。
	if side == "other" {
		_ = w.WriteField("second_doc_type", "student")
	}
	// Build the file part with an explicit image/jpeg Content-Type header
	// (multipart.Writer would otherwise use application/octet-stream and the
	// handler's MIME allowlist would reject it).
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

// TestIdPhotoUploadPersistsAndDeletes covers the customer self-service
// flow: POST /user/id-photo (front) → DB column set; GET /user/id-photos
// returns URL; upload back → both present; DELETE → column cleared. (#1598)
func TestIdPhotoUploadPersistsAndDeletes(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	actor := testutil.MakeCustomer(tenantID, userID)
	router := idPhotoRouter(actor)

	// Upload front
	body, ctype := uploadForm("front")
	req := httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	resp := httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	if resp.Code != http.StatusOK {
		t.Logf("upload front response: %s", resp.Body.String())
	}
	require.Equal(t, http.StatusOK, resp.Code)
	var out map[string]interface{}
	require.NoError(t, json.Unmarshal(resp.Body.Bytes(), &out))
	assert.Equal(t, float64(20000), out["code"])
	assert.Contains(t, out["data"].(map[string]interface{})["url"].(string), "/uploads/media/id_photos/")

	// DB column is set
	var user models.User
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoFront)
	assert.Contains(t, *user.IdPhotoFront, "id_photos/")

	// GET id-photos returns front URL
	req = httptest.NewRequest("GET", "/api/user/id-photos", nil)
	resp = httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code)
	require.NoError(t, json.Unmarshal(resp.Body.Bytes(), &out))
	data := out["data"].(map[string]interface{})
	assert.Contains(t, data["front"].(string), "/uploads/media/id_photos/")
	assert.Equal(t, "", data["back"])

	// Upload back
	body, ctype = uploadForm("back")
	req = httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	resp = httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code)

	// Invalid side → 400
	body, ctype = uploadForm("middle")
	req = httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	resp = httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusBadRequest, resp.Code)

	// DELETE front → column cleared
	req = httptest.NewRequest("DELETE", "/api/user/id-photo?side=front", nil)
	resp = httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code)
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoFront)
	assert.Equal(t, "", *user.IdPhotoFront)
}

// TestUploadIDPhoto_SecondDocTriggersReview (#1924/#1924-audit): 上传第二证件照
// (side=other) 必须 重置 id_photo_other_verified + 创建 pending second_doc 审核
// 批次（报告已提交审核），且待审核期间重复上传幂等（不重复建批次）。
// 审计前缺失该用例 —— Bug2 of the #1924 rejection report.
func TestUploadIDPhoto_SecondDocTriggersReview(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	// face_capture_batches 不在 setupIdPhotoTestDB 的表集内 —— 本测试自建。

	// 用户已有「已认证」第二证件状态 —— 上传新照必须重置。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_other_verified": true, "face_verified": true}).Error)
	// 夹具补齐 #2039 前置：第二证件以身份证正反面为前提，否则 40902 no_id_photo。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"id_photo_front": "front.jpg", "id_photo_back": "back.jpg"}).Error)

	actor := testutil.MakeCustomer(tenantID, userID)
	router := idPhotoRouter(actor)

	body, ctype := uploadForm("other")
	req := httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	resp := httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code, resp.Body.String())

	var out map[string]interface{}
	require.NoError(t, json.Unmarshal(resp.Body.Bytes(), &out))
	assert.Equal(t, float64(20000), out["code"])
	msg, _ := out["message"].(string)
	assert.Equal(t, "照片已上传", msg)

	var user models.User
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	assert.False(t, user.IdPhotoOtherVerified, "second-doc upload must reset verification")
	require.NotNil(t, user.IdPhotoOther)
	assert.Contains(t, *user.IdPhotoOther, "id_photos/")

	countPending := func(t *testing.T) int64 {
		t.Helper()
		var n int64
		require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").
			Count(&n).Error)
		return n
	}
	require.Equal(t, int64(1), countPending(t), "upload must create exactly one pending second_doc batch")

	// 幂等：待审核期间重复上传不得再建批次。
	body, ctype = uploadForm("other")
	req = httptest.NewRequest("POST", "/api/user/id-photo", bytes.NewReader(body.Bytes()))
	req.Header.Set("Content-Type", ctype)
	resp = httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code, resp.Body.String())
	assert.Equal(t, int64(1), countPending(t), "repeat upload while pending must be idempotent")
}

// TestIdPhotoStaffViewAndIsolation covers staff viewing a user's ID photos
// and the customer-forbidden path. (#1598)
func TestIdPhotoStaffViewAndIsolation(t *testing.T) {
	_, tenantID, userID := setupIdPhotoTestDB(t)

	// Seed target user with a front photo key directly
	key := "id_photos/" + userID + "_1691234567890.jpg"
	db := database.GetDB()
	db.Model(&models.User{}).Where("id = ?", userID).Update("id_photo_front", key)

	// Staff can view
	staffActor := testutil.MakeSiteMember(tenantID, tenantID, uuid.New().String())
	router := idPhotoRouter(staffActor)
	req := httptest.NewRequest("GET", "/api/user/"+userID+"/id-photos", nil)
	resp := httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code)
	var out map[string]interface{}
	require.NoError(t, json.Unmarshal(resp.Body.Bytes(), &out))
	data := out["data"].(map[string]interface{})
	assert.Contains(t, data["front"].(string), "/uploads/media/")

	// Customer viewing another user → 403
	custActor := testutil.MakeCustomer(tenantID, uuid.New().String())
	router2 := idPhotoRouter(custActor)
	req = httptest.NewRequest("GET", "/api/user/"+userID+"/id-photos", nil)
	resp = httptest.NewRecorder()
	router2.ServeHTTP(resp, req)
	require.Equal(t, http.StatusForbidden, resp.Code)
}

// TestIdPhotoAdminUploadDelete covers the PC admin endpoints:
// POST /admin/user-management/:id/id-photo and DELETE. (#1598)
func TestIdPhotoAdminUploadDelete(t *testing.T) {
	_, tenantID, userID := setupIdPhotoTestDB(t)
	adminActor := testutil.MakeSiteAdmin(tenantID, tenantID, uuid.New().String())
	router := idPhotoRouter(adminActor)

	// Admin uploads back photo for the user
	body, ctype := uploadForm("back")
	req := httptest.NewRequest("POST", "/api/admin/user-management/"+userID+"/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	resp := httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code)

	db := database.GetDB()
	var user models.User
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoBack)
	assert.Contains(t, *user.IdPhotoBack, "id_photos/")

	// Admin deletes it
	req = httptest.NewRequest("DELETE", "/api/admin/user-management/"+userID+"/id-photo?side=back", nil)
	resp = httptest.NewRecorder()
	router.ServeHTTP(resp, req)
	require.Equal(t, http.StatusOK, resp.Code)
	require.NoError(t, db.Where("id = ?", userID).First(&user).Error)
	require.NotNil(t, user.IdPhotoBack)
	assert.Equal(t, "", *user.IdPhotoBack)
}

func TestEnsureSecondDocBatch2305_Idempotent(t *testing.T) {
	db, _, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"face_verified": true, "id_photo_other": "id_photos/other.jpg",
	}).Error)
	ensureSecondDocBatch(db, userID)
	ensureSecondDocBatch(db, userID)
	var n int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").Count(&n).Error)
	assert.EqualValues(t, 1, n, "repeated registration must not duplicate second_doc batch")
}

func TestSyncLocalUserAndRewards2305_CreatesSecondDocBatch(t *testing.T) {
	db, tenantID, _ := setupIdPhotoTestDB(t)
	form := &registerForm{
		Name: "第二证件用户", Phone: "13900002315",
		IDPhotos: map[string]string{"other": "id_photos/other.jpg"},
	}
	u := syncLocalUserAndRewards(db, uuid.New().String(), tenantID, tenantID, "openid2311", form)
	require.NotNil(t, u)
	var n int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", u.ID, "second_doc", "pending").Count(&n).Error)
	assert.EqualValues(t, 0, n, "registration completion no longer auto-creates second_doc pending")
}

func TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	other := "id_photos/other.jpg"
	typ := "student"
	intro := "intro/letter.jpg"
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_other": other, "id_photo_other_type": typ,
		"id_photo_other_verified": true, "intro_letter_url": intro,
	}).Error)
	batch := models.FaceCaptureBatch{ID: uuid.New().String(), UserID: userID, Status: "pending", Kind: "second_doc", SubmittedAt: time.Now(), CreatedAt: time.Now()}
	require.NoError(t, db.Create(&batch).Error)

	router := idPhotoRouter(testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: userID, Role: "USER"})
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodDelete, "/api/user/id-photo?side=other", nil)
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var user models.User
	require.NoError(t, db.First(&user, "id = ?", userID).Error)
	assert.True(t, user.IdPhotoOther == nil || *user.IdPhotoOther == "")
	assert.Nil(t, user.IdPhotoOtherType)
	assert.False(t, user.IdPhotoOtherVerified)
	assert.Nil(t, user.IntroLetterURL)

	var got models.FaceCaptureBatch
	require.NoError(t, db.First(&got, "id = ?", batch.ID).Error)
	assert.Equal(t, "rejected", got.Status)
}
