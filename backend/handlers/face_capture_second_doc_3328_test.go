package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"gorm.io/gorm"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// #3876 (supersedes #3328 per-kind pending coexistence): uploads are drafts
// and there is at most one pending session per user.

const (
	faceSecondDocKind3328             = "second_doc"
	faceRegistrationKindDefault3328   = "registration"
	faceCaptureTestSecondDocPhoto3328 = "/uploads/media/other-3328.jpg"
)

func seedFaceBatch3328(t *testing.T, db *gorm.DB, userID, kind, status string, submittedAt time.Time) models.FaceCaptureBatch {
	t.Helper()
	b := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	require.NoError(t, db.Create(&b).Error)
	return b
}

func seedSecondDocUser3328(t *testing.T, db *gorm.DB) (models.User, models.FaceCaptureBatch) {
	t.Helper()
	user := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: uuid.New().String(), OrgID: uuid.New().String(),
		Username: "sd-3328-" + uuid.NewString()[:6], Status: "active",
		IdPhotoFront: strPtr("/uploads/media/front-3328.jpg"),
		IdPhotoBack:  strPtr("/uploads/media/back-3328.jpg"),
		FaceVerified: true,
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&user).Error)
	batch := seedFaceBatch3328(t, db, user.ID, faceSecondDocKind3328, "pending", time.Now().Add(-time.Hour))
	return user, batch
}

func submitFaceCapture3328(t *testing.T, router *gin.Engine) int {
	t.Helper()
	body, contentType := multipartBody(t, false)
	req := httptest.NewRequest("POST", "/user/face-capture", body)
	req.Header.Set("Content-Type", contentType)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code
}

func TestFaceSubmitKeepsSecondDocPending3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user, secondDocBatch := seedSecondDocUser3328(t, db)
	router := faceCaptureRouter(t, user.IAMSub)
	httpCode := submitFaceCapture3328(t, router)
	require.Equal(t, http.StatusOK, httpCode)
	// #3876: upload cancels the old pending session (single pending invariant)
	// and stores a draft instead.
	kept := models.FaceCaptureBatch{}
	require.NoError(t, db.Where("id = ?", secondDocBatch.ID).First(&kept).Error)
	require.Equal(t, "rejected", kept.Status)
	require.NotNil(t, kept.RejectReason)
	require.Equal(t, faceBatchResubmittedRejectReason, *kept.RejectReason)
	var draftCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", user.ID, "draft").Count(&draftCount).Error)
	require.EqualValues(t, 1, draftCount)
}

func TestFaceCapturePendingIndexPerKind3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	// New migration replaces per-kind pending index with per-user single pending.
	var indexDef string
	require.NoError(t, db.Raw("SELECT COALESCE(indexdef,'') FROM pg_indexes WHERE schemaname=current_schema() AND indexname='uq_face_capture_batches_user_pending'").Scan(&indexDef).Error)
	require.NotEmpty(t, indexDef)
	require.Contains(t, indexDef, "UNIQUE INDEX")
	require.Contains(t, indexDef, "user_id")
	require.Contains(t, indexDef, "pending")
	var oldDef string
	require.NoError(t, db.Raw("SELECT COALESCE(indexdef,'') FROM pg_indexes WHERE schemaname=current_schema() AND indexname='uq_face_capture_batches_user_kind_pending'").Scan(&oldDef).Error)
	require.Empty(t, oldDef, "old per-kind index must be absent")

	up, err := os.ReadFile("../database/migrations/20270102001_identity_review_merged_3876.up.sql")
	require.NoError(t, err)
	down, err := os.ReadFile("../database/migrations/20270102001_identity_review_merged_3876.down.sql")
	require.NoError(t, err)
	require.Contains(t, string(up), "CREATE UNIQUE INDEX uq_face_capture_batches_user_pending")
	require.Contains(t, string(down), "CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_kind_pending")

	u := models.User{ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(), Username: "dup-3328", Status: "active"}
	require.NoError(t, db.Create(&u).Error)
	seedFaceBatch3328(t, db, u.ID, faceRegistrationKindDefault3328, "pending", time.Now().Add(-time.Minute))
	err = db.Create(&models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: u.ID, Kind: faceSecondDocKind3328, Status: "pending",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error
	require.Error(t, err, "same user second pending (even different kind) must be rejected by unique index")
}

func TestFaceResubmitRejectsOnlyFaceBatch3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	user, secondDocBatch := seedSecondDocUser3328(t, db)
	router := faceCaptureRouter(t, user.IAMSub)
	require.Equal(t, http.StatusOK, submitFaceCapture3328(t, router))
	first := models.FaceCaptureBatch{}
	require.NoError(t, db.Where("user_id = ? AND status = ?", user.ID, "draft").First(&first).Error)
	require.Equal(t, http.StatusOK, submitFaceCapture3328(t, router))
	var draftCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", user.ID, "draft").Count(&draftCount).Error)
	require.EqualValues(t, 1, draftCount, "re-upload reuses draft, no new batch")
	oldSecond := models.FaceCaptureBatch{}
	require.NoError(t, db.Where("id = ?", secondDocBatch.ID).First(&oldSecond).Error)
	require.Equal(t, "rejected", oldSecond.Status)
	require.NotNil(t, oldSecond.RejectReason)
	require.Equal(t, faceBatchResubmittedRejectReason, *oldSecond.RejectReason)
}

func TestFaceApproveNoDuplicateSecondDoc3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	uid := uuid.NewString()
	user := models.User{
		ID: uid, IAMSub: uid, TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "merge-3328", Status: "active",
		IdPhotoFront: strPtr("front-3328.jpg"), IdPhotoBack: strPtr("back-3328.jpg"),
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328), IdPhotoOtherType: strPtr("student"),
	}
	require.NoError(t, db.Create(&user).Error)
	batch := seedFaceBatch3328(t, db, uid, faceRegistrationKindDefault3328, "pending", time.Now())
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("id = ?", batch.ID).Update("includes_second_doc", true).Error)
	router := faceReviewRouter(t, uuid.NewString())
	w := postReviewCompat3876(t, router, batch.ID, map[string]interface{}{
		"action": "approve", "name_matches_user": true,
		"real_name": "张三", "id_card_no": "110101199001011234",
		"id_card_expire": "2035-12-31", "id_card_authority": "北京市公安局",
		"id_card_address": "北京市东城区XX街道1号", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var updated models.User
	require.NoError(t, db.Where("id = ?", uid).First(&updated).Error)
	require.True(t, updated.FaceVerified)
	require.True(t, updated.IdPhotoOtherVerified)
	var secondTotal int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND kind = ?", uid, faceSecondDocKind3328).Count(&secondTotal).Error)
	require.EqualValues(t, 0, secondTotal, "merged review must not create duplicate second_doc batch")
}

func TestSecondDocBatchCoexistsWithFacePending3328(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	// ensureSecondDocBatch requires verified primary + photo + no pending session.
	u := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "ensure-3328", Status: "active", FaceVerified: true,
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&u).Error)
	ensureSecondDocBatch(db, u.ID)
	ensureSecondDocBatch(db, u.ID)
	var n int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND status = ?", u.ID, "pending").Count(&n).Error)
	require.EqualValues(t, 1, n, "ensureSecondDocBatch idempotent")

	// Requeue only verified users with no pending session.
	u2 := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "requeue-3328", Status: "active", FaceVerified: true,
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&u2).Error)
	uPending := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "requeue-pending-3328", Status: "active", FaceVerified: true,
		IdPhotoOther: strPtr(faceCaptureTestSecondDocPhoto3328),
	}
	require.NoError(t, db.Create(&uPending).Error)
	seedFaceBatch3328(t, db, uPending.ID, faceRegistrationKindDefault3328, "pending", time.Now())
	created, err := RequeueSecondDocBatches(false)
	require.NoError(t, err)
	require.EqualValues(t, 1, created, "only verified user without pending is requeued")
	var pendingCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND status = ?", uPending.ID, "pending").Count(&pendingCount).Error)
	require.EqualValues(t, 1, pendingCount, "single pending invariant kept for pending-registration user")
}

func TestUploadSecondDocWhileFacePending3328(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_front": "front-3328.jpg", "id_photo_back": "back-3328.jpg",
	}).Error)
	seedFaceBatch3328(t, db, userID, faceRegistrationKindDefault3328, "pending", time.Now())
	router := idPhotoRouter(testutil.MakeCustomer(tenantID, userID))
	body, ctype := uploadForm("other")
	req := httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.NotContains(t, w.Body.String(), "50004")
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, float64(20000), resp["code"])
	require.False(t, strings.Contains(w.Body.String(), "已提交审核"), "unverified upload only saves draft")
	var secondPending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, faceSecondDocKind3328, "pending").Count(&secondPending).Error)
	require.EqualValues(t, 0, secondPending, "primary not verified -> no second_doc pending session")
}

func boolToken3328(ok bool) int {
	if ok {
		return 1
	}
	return 0
}
