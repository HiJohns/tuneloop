package handlers

// #3823: 第二证件删除保留用户所选类型、重传携保留类型、审核驳回保留照片/类型。
// R1: 用户删除 / 管理员删除 side=other 保留 id_photo_other_type，清照片/重置认证/拒 pending；
// 驳回后照片与类型保留且 /users/me 仍派生 rejected + 原因 + 快照记录 second_doc_type。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

func emit3823(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("#3823 %s=%d", name, v)
}

func TestSecondDocInteraction3823(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_front":          "id_photos/front-3823.jpg",
		"id_photo_back":           "id_photos/back-3823.jpg",
		"id_photo_other":          "id_photos/other-3823.jpg",
		"id_photo_other_type":     "student",
		"id_photo_other_verified": true,
		"intro_letter_url":        "id_photos/intro-3823.jpg",
		"face_verified":           true,
	}).Error)
	pending := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: userID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&pending).Error)

	actor := testutil.MakeCustomer(tenantID, userID)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.POST("/api/user/id-photo", onboarding.UploadIDPhoto)
	router.GET("/api/users/me", staff.GetCurrentUser)
	router.DELETE("/api/admin/user-management/:id/id-photo", onboarding.AdminDeleteIdPhoto)

	reloadUser := func() models.User {
		var u models.User
		require.NoError(t, db.Where("id = ?", userID).First(&u).Error)
		return u
	}
	countPendingSecondDoc := func() int64 {
		var n int64
		require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").
			Count(&n).Error)
		return n
	}
	getMe := func() map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Code int                    `json:"code"`
			Data map[string]interface{} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		return resp.Data
	}

	// 1) 用户删除 side=other：清照片/重置认证/拒 pending，保留所选类型。
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodDelete, "/api/user/id-photo?side=other", nil)
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	loaded := reloadUser()
	userTypeKept := loaded.IdPhotoOtherType != nil && *loaded.IdPhotoOtherType == "student"
	userPhotoCleared := loaded.IdPhotoOther == nil || *loaded.IdPhotoOther == ""
	userVerifiedReset := !loaded.IdPhotoOtherVerified && loaded.IntroLetterURL == nil
	userPendingRejected := countPendingSecondDoc() == 0
	var rejectedBatch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", pending.ID).First(&rejectedBatch).Error)
	userPendingRejected = userPendingRejected && rejectedBatch.Status == "rejected"
	emit3823(t, "B3823_USER_DELETE_TYPE_KEPT", userTypeKept)
	emit3823(t, "B3823_USER_DELETE_PHOTO_CLEARED", userPhotoCleared)
	emit3823(t, "B3823_USER_DELETE_VERIFIED_RESET", userVerifiedReset)
	emit3823(t, "B3823_USER_DELETE_PENDING_REJECTED", userPendingRejected)
	require.True(t, userTypeKept)
	require.True(t, userPhotoCleared)
	require.True(t, userVerifiedReset)
	require.True(t, userPendingRejected)

	// 2) GET /users/me 仍返回保留类型且第二证件状态为 none。
	me := getMe()
	meTypeKept := me["id_photo_other_type"] == "student" &&
		(me["id_photo_other"] == "" || me["id_photo_other"] == nil) &&
		me["id_photo_other_status"] == "none"
	emit3823(t, "B3823_USER_ME_TYPE_KEPT", meTypeKept)
	require.True(t, meTypeKept)

	// 3) 携保留类型重传 → pending=1 且类型保留。
	w = postSecondDoc(t, router, map[string]string{"second_doc_type": "student"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	loaded = reloadUser()
	reuploadOK := loaded.IdPhotoOther != nil && *loaded.IdPhotoOther != "" &&
		loaded.IdPhotoOtherType != nil && *loaded.IdPhotoOtherType == "student" &&
		countPendingSecondDoc() == 1
	emit3823(t, "B3823_REUPLOAD_WITH_RETAINED_TYPE", reuploadOK)
	require.True(t, reuploadOK)

	// 4) 管理员删除 side=other：对称保留类型 teacher，清照片/重置认证/拒 pending。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_other_type":     "teacher",
		"id_photo_other_verified": true,
	}).Error)
	w = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodDelete, "/api/admin/user-management/"+userID+"/id-photo?side=other", nil)
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	loaded = reloadUser()
	adminTypeKept := loaded.IdPhotoOtherType != nil && *loaded.IdPhotoOtherType == "teacher"
	adminPhotoCleared := (loaded.IdPhotoOther == nil || *loaded.IdPhotoOther == "") && !loaded.IdPhotoOtherVerified && countPendingSecondDoc() == 0
	emit3823(t, "B3823_ADMIN_DELETE_TYPE_KEPT", adminTypeKept)
	emit3823(t, "B3823_ADMIN_DELETE_PHOTO_CLEARED", adminPhotoCleared)
	require.True(t, adminTypeKept)
	require.True(t, adminPhotoCleared)

	// 5) 审核驳回 second_doc：照片/类型保留，/users/me 派生 rejected + 原因，快照记录类型。
	w = postSecondDoc(t, router, map[string]string{"second_doc_type": "teacher"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var pendingAfterReupload models.FaceCaptureBatch
	require.NoError(t, db.Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").
		Order("created_at DESC").First(&pendingAfterReupload).Error)
	frRouter := faceReviewRouter3562(uuid.NewString())
	w = postReview3562(t, frRouter, pendingAfterReupload.ID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "第二证件模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	loaded = reloadUser()
	// #3827 审核完成即删：驳回保留 type，但第二证件照片与列值进入清理（不再保留文件）。
	rejectKeepsType := (loaded.IdPhotoOther == nil || *loaded.IdPhotoOther == "") &&
		loaded.IdPhotoOtherType != nil && *loaded.IdPhotoOtherType == "teacher"
	meAfterReject := getMe()
	rejectStatusRejected := meAfterReject["id_photo_other_status"] == "rejected" &&
		meAfterReject["id_photo_other_reject_reason"] != nil &&
		meAfterReject["id_photo_other_reject_reason"] != ""
	var rejectAudit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_reject", userID).
		Order("created_at DESC").First(&rejectAudit).Error)
	require.NotNil(t, rejectAudit.Details)
	var snapshot map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*rejectAudit.Details), &snapshot))
	emit3823(t, "B3823_REJECT_KEEPS_TYPE", rejectKeepsType)
	emit3823(t, "B3823_REJECT_STATUS_REJECTED", rejectStatusRejected)
	require.True(t, rejectKeepsType)
	require.True(t, rejectStatusRejected)
	require.Equal(t, "teacher", snapshot["second_doc_type"])
}
