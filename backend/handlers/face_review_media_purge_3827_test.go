package handlers

import (
	"bytes"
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
	raw, _ := json.Marshal(payload)
	req := httptest.NewRequest(http.MethodPost, "/admin/face-review/"+batchID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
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

func TestFaceReviewMediaPurge3827PrimaryApprove(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	frontKey := "id_photos/3827_front_" + id + ".jpg"
	backKey := "id_photos/3827_back_" + id + ".jpg"
	selfieKey := "face_captures/" + id + "/selfie.jpg"
	user := seedUserPurge3827(t, db, frontKey, backKey, "", "")
	batch := seedBatchPurge3827(t, db, user.ID, "registration")
	selfieKey = "face_captures/" + user.ID + "/" + batch.ID + "/selfie.jpg"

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
	var remainingAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{frontKey, backKey, selfieKey}).Count(&remainingAssets).Error)
	ok := u.FaceVerified && ptrEmpty3827(u.IdPhotoFront) && ptrEmpty3827(u.IdPhotoBack) &&
		fileMissing3827(frontFile) && fileMissing3827(backFile) && fileMissing3827(selfieFile) &&
		remainingAssets == 0 && task.Status == services.IdentityMediaPurgeStatusDone && task.CompletedAt != nil
	emit3827(t, "R2_PRIMARY_APPROVE_PURGED", ok)
	require.True(t, ok, "primary approve must clear columns, files, assets and complete task")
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

	writeMediaFile3827(t, frontKey, "front-bytes")
	writeMediaFile3827(t, backKey, "back-bytes")
	seedAssetPurge3827(t, db, frontKey, services.SourceTypeIDPhoto, user.ID, "image", 11, "")
	seedAssetPurge3827(t, db, backKey, services.SourceTypeIDPhoto, user.ID, "image", 10, "")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "照片模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	u := reloadUserPurge3827(t, db, user.ID)
	task := purgeTaskByBatch3827(t, db, batch.ID)
	var remainingAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{frontKey, backKey}).Count(&remainingAssets).Error)
	ok := !u.FaceVerified && ptrEmpty3827(u.IdPhotoFront) && ptrEmpty3827(u.IdPhotoBack) &&
		fileMissing3827(frontKey) && fileMissing3827(backKey) &&
		remainingAssets == 0 && task.Status == services.IdentityMediaPurgeStatusDone
	emit3827(t, "R2_PRIMARY_REJECT_PURGED", ok)
	require.True(t, ok, "primary reject must purge primary media")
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
	// #3825 D17: 第二证件审核前置要求第一证件已通过（face_verified=true）。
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
	otherRemoved := fileMissing3827(otherKey)
	frontRemoved := fileMissing3827(frontKey)
	// #3825 D17: second_doc 完成清理 other + 保留的 front；back 与 face capture 不触碰。
	var purgedAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key IN ?", []string{otherKey, frontKey}).Count(&purgedAssets).Error)
	var backAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key = ?", backKey).Count(&backAssets).Error)
	var selfieAssets int64
	require.NoError(t, db.Model(&models.MediaAsset{}).
		Where("storage_key = ?", selfieKey).Count(&selfieAssets).Error)
	ok := u.IdPhotoOtherVerified && u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "student" &&
		ptrEmpty3827(u.IdPhotoOther) && otherRemoved &&
		ptrEmpty3827(u.IdPhotoFront) && frontRemoved &&
		!ptrEmpty3827(u.IdPhotoBack) && !fileMissing3827(backKey) &&
		purgedAssets == 0 && backAssets == 1 && selfieAssets == 1 && !fileMissing3827(selfieFile) &&
		task.Status == services.IdentityMediaPurgeStatusDone && task.Kind == "second_doc"
	emit3827(t, "R2_SECOND_DOC_APPROVE_PURGED", ok)
	require.True(t, ok, "second_doc approve must purge id_photo_other and retained id_photo_front, leaving back")
}

func TestFaceReviewMediaPurge3827SecondDocReject(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	otherKey := "id_photos/3827_sd_rej_other_" + id + ".jpg"
	user := seedUserPurge3827(t, db, "", "", otherKey, "work")
	// #3825 D17: 第一证件已通过（无正面可清理）后第二证件驳回继续验证 other 清理与类型保留。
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
	task := purgeTaskByBatch3827(t, db, batch.ID)
	var remaining int64
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key = ?", otherKey).Count(&remaining).Error)
	// #3823: 驳回保留类型；#3827: 照片/列值/登记仍按审核完成规则删除。
	ok := !u.IdPhotoOtherVerified && u.IdPhotoOtherType != nil && *u.IdPhotoOtherType == "work" && ptrEmpty3827(u.IdPhotoOther) &&
		fileMissing3827(otherKey) && remaining == 0 && task.Status == services.IdentityMediaPurgeStatusDone
	emit3827(t, "R2_SECOND_DOC_REJECT_PURGED", ok)
	require.True(t, ok, "second_doc reject must purge other media and reset verification")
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

	// Business media for the same user and identity media of another user.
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

	// Isolation: other user and business assets/files survive.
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

	// Audit snapshot: media_purge summaries only, no raw storage keys.
	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", user.ID).
		Order("created_at DESC").First(&audit).Error)
	require.NotNil(t, audit.Details)
	raw := *audit.Details
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(raw), &snap))
	_, hasOldPhoto := snap["second_doc_photo"]
	_, hasOldKeys := snap["latest_face_capture_media_keys"]
	noRawKeys := !strings.Contains(raw, frontKey) && !strings.Contains(raw, backKey) &&
		!strings.Contains(raw, selfieKey)
	purge, _ := snap["media_purge"].(map[string]interface{})
	policyOK := purge != nil && purge["policy"] == "delete_after_review" &&
		purge["grace_days"] == float64(0)
	refs := map[string]bool{}
	summaryOK := false
	if list, ok := purge["media"].([]interface{}); ok && len(list) == 3 {
		summaryOK = true
		for _, e := range list {
			m, _ := e.(map[string]interface{})
			ref, _ := m["key_ref"].(string)
			if ref == "" {
				summaryOK = false
			}
			refs[ref] = true
			if _, leaked := m["key"]; leaked {
				summaryOK = false
			}
		}
	}
	allRefs := refs[services.IdentityMediaPurgeKeyRef(frontKey)] &&
		refs[services.IdentityMediaPurgeKeyRef(backKey)] &&
		refs[services.IdentityMediaPurgeKeyRef(selfieKey)]
	// content_sha256 from the registry is carried into the summary.
	shaKept := false
	if list, ok := purge["media"].([]interface{}); ok {
		for _, e := range list {
			m, _ := e.(map[string]interface{})
			if m["key_ref"] == services.IdentityMediaPurgeKeyRef(frontKey) && m["sha256"] == "known-sha-3827" {
				shaKept = true
			}
		}
	}
	auditOK := noRawKeys && policyOK && summaryOK && allRefs && shaKept && !hasOldPhoto && !hasOldKeys
	emit3827(t, "R2_AUDIT_NO_RAW_KEY", auditOK)
	require.True(t, isolationOK, "purge must not delete other users or business media")
	require.True(t, auditOK, "audit snapshot must contain only safe media summaries: noRawKeys=%v policyOK=%v summaryOK=%v allRefs=%v shaKept=%v oldPhoto=%v oldKeys=%v raw=%s",
		noRawKeys, policyOK, summaryOK, allRefs, shaKept, hasOldPhoto, hasOldKeys, raw)
}

func TestFaceReviewMediaPurge3827FailureRetry(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	blockedKey := "id_photos/3827_blocked_" + id + ".jpg"
	user := seedUserPurge3827(t, db, blockedKey, "", "", "")
	batch := seedBatchPurge3827(t, db, user.ID, "registration")

	// Failure injection: path at the storage key is a non-empty directory so
	// os.Remove fails while Stat still reports an existing object.
	blockedDir := purgeStoragePath3827(blockedKey)
	require.NoError(t, os.MkdirAll(blockedDir, 0o755))
	require.NoError(t, os.WriteFile(filepath.Join(blockedDir, "child"), []byte("x"), 0o644))
	t.Cleanup(func() { _ = os.RemoveAll(blockedDir) })
	seedAssetPurge3827(t, db, blockedKey, services.SourceTypeIDPhoto, user.ID, "image", 5, "")

	router := faceReviewRouter(t, uuid.NewString())
	w := postReview3827(t, router, batch.ID, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	task := purgeTaskByBatch3827(t, db, batch.ID)
	u := reloadUserPurge3827(t, db, user.ID)
	failedVisible := task.Status == services.IdentityMediaPurgeStatusPending &&
		task.Attempts >= 1 && task.LastError != "" &&
		!strings.Contains(task.LastError, blockedKey) &&
		ptrEmpty3827(u.IdPhotoFront)
	emit3827(t, "R2_FAILURE_RETRY_VISIBLE", failedVisible)
	require.True(t, failedVisible, "failed delete must leave pending task with attempts and last_error")

	// Clear the blocker; scheduler retry succeeds.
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
	// #3825 D17: 第一证件已通过；second_doc 完成清理 other + 保留的 front。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Update("face_verified", true).Error)
	primaryBatch := seedBatchPurge3827(t, db, user.ID, "registration")
	primaryBatch.Status = "approved"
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

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", user.ID).
		Order("created_at DESC").First(&audit).Error)
	require.NotNil(t, audit.Details)
	raw := *audit.Details
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(raw), &snap))
	purge, _ := snap["media_purge"].(map[string]interface{})
	media, _ := purge["media"].([]interface{})
	bothPurged := len(media) == 2
	if bothPurged {
		seen := map[string]bool{}
		for _, e := range media {
			m, _ := e.(map[string]interface{})
			ref, _ := m["key_ref"].(string)
			seen[ref] = true
		}
		bothPurged = seen[services.IdentityMediaPurgeKeyRef(otherKey)] &&
			seen[services.IdentityMediaPurgeKeyRef(frontKey)] &&
			!seen[services.IdentityMediaPurgeKeyRef(backKey)] &&
			!seen[services.IdentityMediaPurgeKeyRef(selfieKey)]
	}
	ctxField, _ := snap["latest_face_capture_media"].(map[string]interface{})
	ctxRetained, _ := ctxField["retained"].(bool)
	ctxMedia, _ := ctxField["media"].([]interface{})
	ctxHasSelfie := false
	for _, e := range ctxMedia {
		m, _ := e.(map[string]interface{})
		if m["key_ref"] == services.IdentityMediaPurgeKeyRef(selfieKey) {
			ctxHasSelfie = true
		}
	}
	_ = id
	ok := bothPurged && ctxRetained && ctxHasSelfie &&
		!strings.Contains(raw, otherKey) && !strings.Contains(raw, frontKey) && !strings.Contains(raw, selfieKey) &&
		!fileMissing3827(selfieKey) && !fileMissing3827(backKey) && fileMissing3827(frontKey) && fileMissing3827(otherKey)
	emit3827(t, "R2_SECOND_DOC_SNAPSHOT_SCOPE", ok)
	require.True(t, ok, "media_purge.media must list purged other+front; back/selfie untouched; latest face capture is separate retained context: purge=%v ctxRetained=%v ctxHasSelfie=%v raw=%s",
		media, ctxRetained, ctxHasSelfie, raw)
}
