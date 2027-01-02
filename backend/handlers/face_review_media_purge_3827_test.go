package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

func emit3827(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("#3827 %s=%d", name, v)
}

func strPtr3827(s string) *string { return &s }

func ptrEmpty3827(p *string) bool { return p == nil || strings.TrimSpace(*p) == "" }

func ptrVal3827(p *string) string {
	if p == nil {
		return ""
	}
	return strings.TrimSpace(*p)
}

func purgeStoragePath3827(key string) string {
	norm := services.NormalizeIdentityMediaKey(key)
	return filepath.Join("uploads", "media", filepath.FromSlash(norm))
}

func writeMediaFile3827(t *testing.T, key, content string) string {
	t.Helper()
	full := purgeStoragePath3827(key)
	require.NoError(t, os.MkdirAll(filepath.Dir(full), 0o755))
	require.NoError(t, os.WriteFile(full, []byte(content), 0o644))
	t.Cleanup(func() {
		_ = os.Remove(full)
	})
	return full
}

func fileMissing3827(key string) bool {
	_, err := os.Stat(purgeStoragePath3827(key))
	return os.IsNotExist(err)
}

func seedUserPurge3827(t *testing.T, db *gorm.DB, front, back, other, otherType string) models.User {
	t.Helper()
	id := uuid.NewString()
	u := models.User{
		ID: id, IAMSub: id, TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "purge-" + id[:8], Status: "active", Name: "Purge User",
		RealName:        strPtr3827("张三"),
		IdCardNo:        strPtr3827("110101199001011234"),
		IdCardExpire:    strPtr3827("2036-03-03"),
		IdCardAuthority: strPtr3827("北京市公安局"),
		IdCardAddress:   strPtr3827("北京市朝阳区XX路3号"),
	}
	if front != "" {
		u.IdPhotoFront = strPtr3827(front)
	}
	if back != "" {
		u.IdPhotoBack = strPtr3827(back)
	}
	if other != "" {
		u.IdPhotoOther = strPtr3827(other)
	}
	if otherType != "" {
		u.IdPhotoOtherType = strPtr3827(otherType)
	}
	require.NoError(t, db.Create(&u).Error)
	return u
}

func seedBatchPurge3827(t *testing.T, db *gorm.DB, userID, kind string) models.FaceCaptureBatch {
	t.Helper()
	b := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: userID, Kind: kind, Status: "pending",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&b).Error)
	return b
}

func seedAssetPurge3827(t *testing.T, db *gorm.DB, key, sourceType, sourceID, fileType string, size int64, sha string) models.MediaAsset {
	t.Helper()
	a := models.MediaAsset{
		ID: uuid.NewString(), StorageKey: key, SourceType: sourceType, SourceID: sourceID,
		IsReferenced: true, RefCount: 1, FileSize: size, FileType: fileType,
		CreatedAt: time.Now(), LastReferencedAt: time.Now(),
	}
	require.NoError(t, db.Create(&a).Error)
	if sha != "" {
		require.NoError(t, db.Exec("UPDATE media_assets SET content_sha256 = ? WHERE id = ?", sha, a.ID).Error)
		a.ContentSHA256 = &sha
	}
	return a
}

func postReview3827(t *testing.T, router *gin.Engine, batchID string, payload map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	return postReviewCompat3876(t, router, batchID, payload)
}

func reloadUserPurge3827(t *testing.T, db *gorm.DB, id string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, db.Where("id = ?", id).First(&u).Error)
	return u
}

func purgeTaskByBatch3827(t *testing.T, db *gorm.DB, batchID string) models.IdentityMediaPurgeTask {
	t.Helper()
	var task models.IdentityMediaPurgeTask
	require.NoError(t, db.Where("idempotency_key = ?", "batch:"+batchID).First(&task).Error)
	return task
}

func latestAuditSnapshot3827(t *testing.T, db *gorm.DB, action, resourceID string) (string, map[string]interface{}) {
	t.Helper()
	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", action, resourceID).
		Order("created_at DESC").First(&audit).Error)
	require.NotNil(t, audit.Details)
	raw := *audit.Details
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(raw), &snap))
	return raw, snap
}

func TestFaceReviewMediaPurge3827PrimaryApprove(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_front_" + id + ".jpg"
	backKey := "id_photos/3827_back_" + id + ".jpg"
	user := seedUserPurge3827(t, db, frontKey, backKey, "", "")
	batch := seedBatchPurge3827(t, db, user.ID, "registration")
	selfieKey := "face_captures/" + user.ID + "/" + batch.ID + "/selfie.jpg"

	frontFile := writeMediaFile3827(t, frontKey, "front-bytes")
	backFile := writeMediaFile3827(t, backKey, "back-bytes")
	selfieFile := writeMediaFile3827(t, selfieKey, "selfie-bytes")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 11, "sha-front")
	seedAssetPurge3827(t, db, backKey, services.SourceTypeIDPhoto, user.ID, "image", 10, "")
	seedAssetPurge3827(t, db, selfieKey, services.SourceTypeFaceCapture, batch.ID, "image", 12, "sha-selfie")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	u := reloadUserPurge3827(t, db, user.ID)
	task := purgeTaskByBatch3827(t, db, batch.ID)
	var idRemaining, faceRemaining int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{frontKey, backKey}).Count(&idRemaining).Error)
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key = ?", selfieKey).Count(&faceRemaining).Error)
	var archived int64
	require.NoError(t, db.Model(&models.IdentityMediaArchive{}).Where("user_id = ?", user.ID).Count(&archived).Error)

	retains := u.FaceVerified && ptrVal3827(u.IdPhotoFront) == frontKey && ptrVal3827(u.IdPhotoBack) == backKey &&
		!fileMissing3827(frontFile) && !fileMissing3827(backFile) && idRemaining == 2 && archived == 0
	faceOnly := fileMissing3827(selfieFile) && faceRemaining == 0 &&
		task.Status == services.IdentityMediaPurgeStatusDone && task.CompletedAt != nil &&
		task.PurgePrefix == "face_captures/"+user.ID+"/" &&
		strings.Contains(task.Payload, services.SourceTypeFaceCapture) &&
		!strings.Contains(task.Payload, services.SourceTypeIDPhoto) &&
		!strings.Contains(task.Payload, frontKey) && !strings.Contains(task.Payload, backKey)
	emit3827(t, "R2_REVIEW_APPROVE_RETAINS_ID", retains)
	emit3827(t, "R2_REVIEW_PURGES_FACE_ONLY", faceOnly)
	require.True(t, retains, "primary approve must retain ID photo columns/files/assets")
	require.True(t, faceOnly, "primary approve must purge face_capture only: %+v", task)
}

func TestFaceReviewMediaPurge3827PrimaryReject(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_rej_front_" + id + ".jpg"
	backKey := "id_photos/3827_rej_back_" + id + ".jpg"
	user := seedUserPurge3827(t, db, frontKey, backKey, "", "")
	batch := seedBatchPurge3827(t, db, user.ID, "registration")
	selfieKey := "face_captures/" + user.ID + "/" + batch.ID + "/selfie.jpg"

	writeMediaFile3827(t, frontKey, "front-bytes")
	writeMediaFile3827(t, backKey, "back-bytes")
	writeMediaFile3827(t, selfieKey, "selfie-bytes")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 11, "sha-rej-front")
	seedAssetPurge3827(t, db, backKey, services.SourceTypeIDPhoto, user.ID, "image", 10, "")
	seedAssetPurge3827(t, db, selfieKey, services.SourceTypeFaceCapture, batch.ID, "image", 12, "")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "照片模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	u := reloadUserPurge3827(t, db, user.ID)
	task := purgeTaskByBatch3827(t, db, batch.ID)
	var idRemaining int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{frontKey, backKey}).Count(&idRemaining).Error)
	var archives []models.IdentityMediaArchive
	require.NoError(t, db.Where("user_id = ?", user.ID).Order("side ASC").Find(&archives).Error)
	expiryOK := len(archives) == 2
	for _, a := range archives {
		if a.Reason != "review_rejected" || a.Status != services.IdentityMediaArchiveStatusArchived ||
			!a.ExpiresAt.Equal(a.ArchivedAt.AddDate(3, 0, 0)) {
			expiryOK = false
		}
	}
	retainedAndArchived := !u.FaceVerified && ptrVal3827(u.IdPhotoFront) == frontKey &&
		ptrVal3827(u.IdPhotoBack) == backKey &&
		!fileMissing3827(frontKey) && !fileMissing3827(backKey) && idRemaining == 2 && expiryOK &&
		fileMissing3827(selfieKey) &&
		task.Status == services.IdentityMediaPurgeStatusDone &&
		!strings.Contains(task.Payload, services.SourceTypeIDPhoto)
	emit3827(t, "R2_REVIEW_REJECT_ARCHIVES_ID", retainedAndArchived)
	require.True(t, retainedAndArchived, "primary reject must retain + archive ID photos, purge only face_capture")

	raw, snap := latestAuditSnapshot3827(t, db, "face_review_reject", user.ID)
	purge, _ := snap["media_purge"].(map[string]interface{})
	archive, _ := snap["media_archive"].(map[string]interface{})
	mediaPurge, _ := purge["media"].([]interface{})
	mediaArchive, _ := archive["media"].([]interface{})
	noRaw := !strings.Contains(raw, frontKey) && !strings.Contains(raw, backKey) && !strings.Contains(raw, selfieKey)
	auditOK := noRaw && purge["policy"] == "delete_face_capture_after_review" && len(mediaPurge) == 1 &&
		archive["policy"] == "archive_after_invalidation" && archive["retention_years"] == float64(3) && len(mediaArchive) == 2
	emit3827(t, "R2_AUDIT_NO_RAW_KEY", auditOK)
	require.True(t, auditOK, "audit snapshot must carry summaries without raw keys: %s", raw)
}

func TestFaceReviewMediaPurge3827SecondDocApprove(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_sd_front_" + id + ".jpg"
	backKey := "id_photos/3827_sd_back_" + id + ".jpg"
	otherKey := "id_photos/3827_sd_other_" + id + ".jpg"
	user := seedUserPurge3827(t, db, frontKey, backKey, otherKey, "student")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Update("face_verified", true).Error)
	batch := seedBatchPurge3827(t, db, user.ID, "second_doc")
	selfieKey := "face_captures/" + user.ID + "/" + batch.ID + "/selfie.jpg"

	writeMediaFile3827(t, frontKey, "front")
	writeMediaFile3827(t, backKey, "back")
	writeMediaFile3827(t, otherKey, "other")
	selfieFile := writeMediaFile3827(t, selfieKey, "selfie")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "")
	seedAssetPurge3827(t, db, backKey, services.SourceTypeIDPhoto, user.ID, "image", 4, "")
	seedAssetPurge3827(t, db, otherKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "sha-other")
	seedAssetPurge3827(t, db, selfieKey, services.SourceTypeFaceCapture, batch.ID, "image", 6, "")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	u := reloadUserPurge3827(t, db, user.ID)
	task := purgeTaskByBatch3827(t, db, batch.ID)
	var idAssets, archived int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{frontKey, backKey, otherKey}).Count(&idAssets).Error)
	require.NoError(t, db.Model(&models.IdentityMediaArchive{}).Where("user_id = ?", user.ID).Count(&archived).Error)
	ok := u.FaceVerified && u.IdPhotoOtherVerified &&
		ptrVal3827(u.IdPhotoFront) == frontKey && ptrVal3827(u.IdPhotoBack) == backKey && ptrVal3827(u.IdPhotoOther) == otherKey &&
		!fileMissing3827(frontKey) && !fileMissing3827(backKey) && !fileMissing3827(otherKey) &&
		idAssets == 3 && archived == 0 &&
		fileMissing3827(selfieFile) && task.Status == services.IdentityMediaPurgeStatusDone &&
		!strings.Contains(task.Payload, services.SourceTypeIDPhoto)
	emit3827(t, "R2_SECOND_DOC_APPROVE_RETAINS_ID", ok)
	require.True(t, ok, "second_doc approve must retain other/front/back and purge only face_capture")
}

func TestFaceReviewMediaPurge3827SecondDocReject(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	otherKey := "id_photos/3827_sd_rej_other_" + id + ".jpg"
	user := seedUserPurge3827(t, db, "", "", otherKey, "work")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Update("face_verified", true).Error)
	batch := seedBatchPurge3827(t, db, user.ID, "second_doc")
	writeMediaFile3827(t, otherKey, "other")
	seedAssetPurge3827(t, db, otherKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "证件模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	u := reloadUserPurge3827(t, db, user.ID)
	var remaining int64
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key = ?", otherKey).Count(&remaining).Error)
	var archive models.IdentityMediaArchive
	require.NoError(t, db.Where("user_id = ? AND side = ?", user.ID, "other").First(&archive).Error)
	ok := !u.IdPhotoOtherVerified && u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "work" &&
		ptrVal3827(u.IdPhotoOther) == otherKey && !fileMissing3827(otherKey) &&
		remaining == 1 && archive.Reason == "review_rejected" &&
		archive.StorageKey == otherKey &&
		archive.KeyRef == services.IdentityMediaPurgeKeyRef(otherKey)
	emit3827(t, "R2_SECOND_DOC_REJECT_ARCHIVES_ID", ok)
	require.True(t, ok, "second_doc reject must retain + archive other and keep type")
}

func TestFaceReviewMediaPurge3827AuditAndIsolation(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_iso_front_" + id + ".jpg"
	backKey := "id_photos/3827_iso_back_" + id + ".jpg"
	user := seedUserPurge3827(t, db, frontKey, backKey, "", "")
	batch := seedBatchPurge3827(t, db, user.ID, "registration")
	selfieKey := "face_captures/" + user.ID + "/" + batch.ID + "/selfie.jpg"

	writeMediaFile3827(t, frontKey, "front")
	writeMediaFile3827(t, backKey, "back")
	writeMediaFile3827(t, selfieKey, "selfie")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "known-sha-3827")
	seedAssetPurge3827(t, db, backKey, services.SourceTypeIDPhoto, user.ID, "image", 4, "")
	seedAssetPurge3827(t, db, selfieKey, services.SourceTypeFaceCapture, batch.ID, "image", 6, "")

	bizKeys := []string{
		"content_image/3827_keep_" + id + ".webp",
		"avatar/3827_keep_" + id + ".png",
		"instrument_media/3827_keep_" + id + ".jpg",
	}
	for _, key := range bizKeys {
		writeMediaFile3827(t, key, "keep")
	}
	seedAssetPurge3827(t, db, bizKeys[0], services.SourceTypeContentImage, "content-3827", "image", 4, "")
	seedAssetPurge3827(t, db, bizKeys[1], services.SourceTypeAvatar, user.ID, "image", 4, "")
	seedAssetPurge3827(t, db, bizKeys[2], services.SourceTypeInstrumentMedia, "instrument-3827", "image", 4, "")

	otherFront := "id_photos/3827_other_user_front_" + id + ".jpg"
	otherSelfie := "face_captures/" + id + "-other/selfie.jpg"
	otherUser := seedUserPurge3827(t, db, otherFront, "", "", "")
	writeMediaFile3827(t, otherFront, "other-front")
	writeMediaFile3827(t, otherSelfie, "other-selfie")
	seedAssetPurge3827(t, db, otherFront, services.SourceTypeIDPhoto, otherUser.ID, "image", 5, "")
	seedAssetPurge3827(t, db, otherSelfie, services.SourceTypeFaceCapture, uuid.NewString(), "image", 6, "")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	other := reloadUserPurge3827(t, db, otherUser.ID)
	var bizAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key IN ?", bizKeys).Count(&bizAssets).Error)
	var otherAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{otherFront, otherSelfie}).Count(&otherAssets).Error)
	isolationOK := !ptrEmpty3827(other.IdPhotoFront) && !fileMissing3827(otherFront) &&
		!fileMissing3827(otherSelfie) && bizAssets == 3 && otherAssets == 2
	for _, key := range bizKeys {
		if fileMissing3827(key) {
			isolationOK = false
		}
	}
	emit3827(t, "R2_ISOLATION_INTACT", isolationOK)

	raw, snap := latestAuditSnapshot3827(t, db, "face_review_approve", user.ID)
	noRawKeys := !strings.Contains(raw, frontKey) && !strings.Contains(raw, backKey) &&
		!strings.Contains(raw, selfieKey) && !strings.Contains(raw, "uploads/media/")
	_, hasOldPhoto := snap["second_doc_photo"]
	_, hasOldKeys := snap["latest_face_capture_media_keys"]
	purge, _ := snap["media_purge"].(map[string]interface{})
	archive, _ := snap["media_archive"].(map[string]interface{})
	policyOK := purge != nil && purge["policy"] == "delete_face_capture_after_review" &&
		purge["grace_days"] == float64(0)
	summaryOK := false
	if list, ok := purge["media"].([]interface{}); ok && len(list) == 1 {
		m, _ := list[0].(map[string]interface{})
		_, leaked := m["key"]
		summaryOK = m["key_ref"] == services.IdentityMediaPurgeKeyRef(selfieKey) &&
			m["source_type"] == services.SourceTypeFaceCapture && !leaked &&
			m["sha256"] == "unavailable"
	}
	archiveOK := archive != nil && archive["policy"] == "archive_after_invalidation"
	if list, ok := archive["media"].([]interface{}); ok && len(list) == 0 {
	} else {
		archiveOK = false
	}
	auditOK := noRawKeys && policyOK && summaryOK && archiveOK && !hasOldPhoto && !hasOldKeys
	emit3827(t, "R2_AUDIT_NO_RAW_KEY", auditOK)
	require.True(t, isolationOK, "purge must not delete other users or business media")
	require.True(t, auditOK, "audit snapshot must contain only face_capture summaries and no raw keys: raw=%s", raw)
}

func TestFaceReviewMediaPurge3827FailureRetry(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_blocked_front_" + id + ".jpg"
	user := seedUserPurge3827(t, db, frontKey, "", "", "")
	batch := seedBatchPurge3827(t, db, user.ID, "registration")
	selfieKey := "face_captures/" + user.ID + "/" + batch.ID + "/selfie.jpg"

	writeMediaFile3827(t, frontKey, "front")
	writeMediaFile3827(t, selfieKey, "selfie")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "")
	seedAssetPurge3827(t, db, selfieKey, services.SourceTypeFaceCapture, batch.ID, "image", 6, "")

	// Failure injection on the face_capture key (id_photo must never be the target).
	blockedDir := purgeStoragePath3827(selfieKey)
	require.NoError(t, os.Remove(blockedDir))
	require.NoError(t, os.MkdirAll(blockedDir, 0o755))
	require.NoError(t, os.WriteFile(filepath.Join(blockedDir, "child"), []byte("x"), 0o644))
	t.Cleanup(func() { _ = os.RemoveAll(blockedDir) })

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	task := purgeTaskByBatch3827(t, db, batch.ID)
	u := reloadUserPurge3827(t, db, user.ID)
	failedVisible := !fileMissing3827(frontKey) && ptrVal3827(u.IdPhotoFront) == frontKey &&
		task.Status == services.IdentityMediaPurgeStatusPending && task.Attempts >= 1 &&
		task.LastError != "" && !strings.Contains(task.LastError, selfieKey)
	emit3827(t, "R2_FAILURE_RETRY_VISIBLE", failedVisible)
	require.True(t, failedVisible, "failed face_capture delete must leave pending task with retry metadata")

	require.NoError(t, os.RemoveAll(blockedDir))
	require.NoError(t, services.PurgeIdentityMediaByTask(task.ID))
	done := purgeTaskByBatch3827(t, db, batch.ID)
	require.Equal(t, services.IdentityMediaPurgeStatusDone, done.Status)
}

func TestFaceReviewMediaPurge3827SecondDocSnapshotScope(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_scope_front_" + id + ".jpg"
	backKey := "id_photos/3827_scope_back_" + id + ".jpg"
	otherKey := "id_photos/3827_scope_other_" + id + ".jpg"
	user := seedUserPurge3827(t, db, frontKey, backKey, otherKey, "teacher")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Update("face_verified", true).Error)
	primaryBatch := seedBatchPurge3827(t, db, user.ID, "registration")
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("id = ?", primaryBatch.ID).
		Updates(map[string]interface{}{"status": "approved", "SubmittedAt": time.Now().Add(-time.Hour)}).Error)
	selfieKey := "face_captures/" + user.ID + "/" + primaryBatch.ID + "/selfie.jpg"
	writeMediaFile3827(t, frontKey, "front")
	writeMediaFile3827(t, backKey, "back")
	writeMediaFile3827(t, otherKey, "other")
	writeMediaFile3827(t, selfieKey, "selfie-keep")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "")
	seedAssetPurge3827(t, db, backKey, services.SourceTypeIDPhoto, user.ID, "image", 4, "")
	seedAssetPurge3827(t, db, otherKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "sha-other-scope")
	seedAssetPurge3827(t, db, selfieKey, services.SourceTypeFaceCapture, primaryBatch.ID, "image", 6, "sha-selfie-scope")

	secondBatch := seedBatchPurge3827(t, db, user.ID, "second_doc")
	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, secondBatch.ID, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	raw, snap := latestAuditSnapshot3827(t, db, "face_review_approve", user.ID)
	purge, _ := snap["media_purge"].(map[string]interface{})
	media, _ := purge["media"].([]interface{})
	faceOnly := len(media) == 1
	if faceOnly {
		m, _ := media[0].(map[string]interface{})
		faceOnly = m["key_ref"] == services.IdentityMediaPurgeKeyRef(selfieKey)
	}
	u := reloadUserPurge3827(t, db, user.ID)
	ok := faceOnly && u.IdPhotoOtherVerified &&
		ptrVal3827(u.IdPhotoOther) == otherKey && ptrVal3827(u.IdPhotoFront) == frontKey &&
		ptrVal3827(u.IdPhotoBack) == backKey &&
		!fileMissing3827(otherKey) && !fileMissing3827(frontKey) && !fileMissing3827(backKey) &&
		fileMissing3827(selfieKey) &&
		!strings.Contains(raw, otherKey) && !strings.Contains(raw, frontKey) && !strings.Contains(raw, selfieKey)
	emit3827(t, "R2_SECOND_DOC_SNAPSHOT_SCOPE", ok)
	require.True(t, ok, "second_doc review snapshot must purge face_capture only and retain ID photos: %s", raw)
}
