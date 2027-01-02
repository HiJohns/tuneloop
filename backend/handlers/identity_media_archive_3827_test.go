package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func archiveRouter3827(actor testutil.TestActor) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	uo := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	mgmt := &UserManagementHandler{}
	router.POST("/api/user/id-photo", uo.UploadIDPhoto)
	router.DELETE("/api/user/id-photo", uo.DeleteIdPhoto)
	router.POST("/api/admin/user-management/:id/id-photo", uo.AdminUploadIDPhoto)
	router.DELETE("/api/admin/user-management/:id/id-photo", uo.AdminDeleteIdPhoto)
	router.PUT("/api/users/me", staff.UpdateCurrentUser)
	router.PUT("/api/admin/user-management/:id", mgmt.Update)
	return router
}

func uploadRequest3827(t *testing.T, router *gin.Engine, path, side string) *httptest.ResponseRecorder {
	t.Helper()
	body, ctype := uploadForm(side)
	req := httptest.NewRequest(http.MethodPost, path, body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func putJSON3827(t *testing.T, router *gin.Engine, path string, body map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func deletePhoto3827(t *testing.T, router *gin.Engine, path, side string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, path+"?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func TestIdentityMediaArchive3827DeleteAndReplaceEntries(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	tenant := uuid.NewString()
	admin := testutil.MakeSiteAdmin(tenant, tenant, uuid.NewString())
	allOK := true

	// 1) User DELETE primary front -> clear column, keep file/asset, archive row.
	{
		front := "id_photos/3827_del_user_front_" + uuid.NewString()[:8] + ".jpg"
		u := seedUserPurge3827(t, db, front, "", "", "")
		writeMediaFile3827(t, front, "front")
		seedAssetPurge3827(t, db, front, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
		w := deletePhoto3827(t, router, "/api/user/id-photo", "front")
		got := reloadUserPurge3827(t, db, u.ID)
		var rec models.IdentityMediaArchive
		ok := w.Code == http.StatusOK && ptrEmpty3827(got.IdPhotoFront) &&
			!fileMissing3827(front)
		err := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "front", "id_photo_front_deleted").First(&rec).Error
		var assetCount int64
		db.Model(&models.MediaAsset{}).Where("storage_key = ?", front).Count(&assetCount)
		ok = ok && err == nil && rec.KeyRef == services.IdentityMediaPurgeKeyRef(front) &&
			rec.ExpiresAt.Equal(rec.ArchivedAt.AddDate(3, 0, 0)) && assetCount == 1
		allOK = allOK && ok
	}

	// 2) User upload replace back -> old archived, new column set, old file kept.
	{
		oldBack := "id_photos/3827_repl_user_back_" + uuid.NewString()[:8] + ".jpg"
		u := seedUserPurge3827(t, db, "", oldBack, "", "")
		writeMediaFile3827(t, oldBack, "back")
		seedAssetPurge3827(t, db, oldBack, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
		w := uploadRequest3827(t, router, "/api/user/id-photo", "back")
		got := reloadUserPurge3827(t, db, u.ID)
		var rec models.IdentityMediaArchive
		err := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "back", "id_photo_back_changed").First(&rec).Error
		ok := w.Code == http.StatusOK && ptrVal3827(got.IdPhotoBack) != oldBack &&
			!fileMissing3827(oldBack) && err == nil &&
			rec.KeyRef == services.IdentityMediaPurgeKeyRef(oldBack) &&
			rec.ExpiresAt.Equal(rec.ArchivedAt.AddDate(3, 0, 0))
		allOK = allOK && ok
	}

	// 3) Admin upload replace front -> old archived, old file kept.
	{
		oldFront := "id_photos/3827_repl_admin_front_" + uuid.NewString()[:8] + ".jpg"
		u := seedUserPurge3827(t, db, oldFront, "", "", "")
		writeMediaFile3827(t, oldFront, "front")
		seedAssetPurge3827(t, db, oldFront, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		router := archiveRouter3827(admin)
		w := uploadRequest3827(t, router, "/api/admin/user-management/"+u.ID+"/id-photo", "front")
		got := reloadUserPurge3827(t, db, u.ID)
		var rec models.IdentityMediaArchive
		err := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "front", "id_photo_front_changed").First(&rec).Error
		ok := w.Code == http.StatusOK && ptrVal3827(got.IdPhotoFront) != oldFront &&
			!fileMissing3827(oldFront) && err == nil
		allOK = allOK && ok
	}

	// 4) Admin DELETE back -> archived, old file kept.
	{
		oldBack := "id_photos/3827_del_admin_back_" + uuid.NewString()[:8] + ".jpg"
		u := seedUserPurge3827(t, db, "", oldBack, "", "")
		writeMediaFile3827(t, oldBack, "back")
		seedAssetPurge3827(t, db, oldBack, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		router := archiveRouter3827(admin)
		w := deletePhoto3827(t, router, "/api/admin/user-management/"+u.ID+"/id-photo", "back")
		got := reloadUserPurge3827(t, db, u.ID)
		var rec models.IdentityMediaArchive
		err := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "back", "id_photo_back_deleted").First(&rec).Error
		ok := w.Code == http.StatusOK && ptrEmpty3827(got.IdPhotoBack) &&
			!fileMissing3827(oldBack) && err == nil
		allOK = allOK && ok
	}

	// 5) PUT /api/users/me clear front + replace back -> archive both old photos.
	{
		installIAMSuccessMock3517(t)
		oldFront := "id_photos/3827_put_front_" + uuid.NewString()[:8] + ".jpg"
		oldBack := "id_photos/3827_put_back_" + uuid.NewString()[:8] + ".jpg"
		newBack := "id_photos/3827_put_back_new_" + uuid.NewString()[:8] + ".jpg"
		u := seedUserPurge3827(t, db, oldFront, oldBack, "", "")
		writeMediaFile3827(t, oldFront, "front")
		writeMediaFile3827(t, oldBack, "back")
		seedAssetPurge3827(t, db, oldFront, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		seedAssetPurge3827(t, db, oldBack, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
		w := putJSON3827(t, router, "/api/users/me", map[string]interface{}{
			"id_photo_front": "", "id_photo_back": newBack,
		})
		got := reloadUserPurge3827(t, db, u.ID)
		var fRec, bRec models.IdentityMediaArchive
		fe := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "front", "id_photo_front_deleted").First(&fRec).Error
		be := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "back", "id_photo_back_changed").First(&bRec).Error
		ok := w.Code == http.StatusOK && ptrEmpty3827(got.IdPhotoFront) &&
			ptrVal3827(got.IdPhotoBack) == newBack && !fileMissing3827(oldFront) &&
			!fileMissing3827(oldBack) && fe == nil && be == nil
		allOK = allOK && ok
	}

	// 6) Admin PUT replace front + clear back -> archive both old photos.
	{
		oldFront := "id_photos/3827_aput_front_" + uuid.NewString()[:8] + ".jpg"
		oldBack := "id_photos/3827_aput_back_" + uuid.NewString()[:8] + ".jpg"
		newFront := "id_photos/3827_aput_front_new_" + uuid.NewString()[:8] + ".jpg"
		u := seedUserPurge3827(t, db, oldFront, oldBack, "", "")
		writeMediaFile3827(t, oldFront, "front")
		writeMediaFile3827(t, oldBack, "back")
		seedAssetPurge3827(t, db, oldFront, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		seedAssetPurge3827(t, db, oldBack, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
		router := archiveRouter3827(admin)
		w := putJSON3827(t, router, "/api/admin/user-management/"+u.ID, map[string]interface{}{
			"id_photo_front": newFront, "id_photo_back": "",
		})
		got := reloadUserPurge3827(t, db, u.ID)
		var fRec, bRec models.IdentityMediaArchive
		fe := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "front", "id_photo_front_changed").First(&fRec).Error
		be := db.Where("user_id = ? AND side = ? AND reason = ?", u.ID, "back", "id_photo_back_deleted").First(&bRec).Error
		ok := w.Code == http.StatusOK && ptrVal3827(got.IdPhotoFront) == newFront &&
			ptrEmpty3827(got.IdPhotoBack) && !fileMissing3827(oldFront) &&
			!fileMissing3827(oldBack) && fe == nil && be == nil
		allOK = allOK && ok
	}

	emit3827(t, "R2_DELETE_REPLACE_ARCHIVES_ID", allOK)
	require.True(t, allOK, "delete/replace entries must archive old photos without deleting files")
}

func TestIdentityMediaArchive3827IdentityInfoChange(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	installIAMSuccessMock3517(t)
	front := "id_photos/3827_info_front_" + uuid.NewString()[:8] + ".jpg"
	back := "id_photos/3827_info_back_" + uuid.NewString()[:8] + ".jpg"
	u := seedUserPurge3827(t, db, front, back, "", "")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", u.ID).Update("face_verified", true).Error)
	writeMediaFile3827(t, front, "front")
	writeMediaFile3827(t, back, "back")
	seedAssetPurge3827(t, db, front, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
	seedAssetPurge3827(t, db, back, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
	router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
	w := putJSON3827(t, router, "/api/users/me", map[string]interface{}{"real_name": "李四"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	got := reloadUserPurge3827(t, db, u.ID)
	var archives []models.IdentityMediaArchive
	require.NoError(t, db.Where("user_id = ? AND reason = ?", u.ID, "identity_info_changed").Find(&archives).Error)
	ok := !got.FaceVerified && len(archives) == 2 && !fileMissing3827(front) && !fileMissing3827(back)
	for _, a := range archives {
		if !a.ExpiresAt.Equal(a.ArchivedAt.AddDate(3, 0, 0)) {
			ok = false
		}
	}
	require.True(t, ok, "identity info change must archive current ID photos and reset face_verified")
}

func TestIdentityMediaArchive3827AccountCancel(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]
	front := "id_photos/3827_cancel_front_" + id + ".jpg"
	back := "id_photos/3827_cancel_back_" + id + ".jpg"
	other := "id_photos/3827_cancel_other_" + id + ".jpg"
	u := seedUserPurge3827(t, db, front, back, other, "student")
	batch := seedBatchPurge3827(t, db, u.ID, "registration")
	selfie := "face_captures/" + u.ID + "/" + batch.ID + "/selfie.jpg"
	writeMediaFile3827(t, front, "front")
	writeMediaFile3827(t, back, "back")
	writeMediaFile3827(t, other, "other")
	writeMediaFile3827(t, selfie, "selfie")
	seedAssetPurge3827(t, db, front, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
	seedAssetPurge3827(t, db, back, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
	seedAssetPurge3827(t, db, other, services.SourceTypeIDPhoto, u.ID, "image", 5, "")
	seedAssetPurge3827(t, db, selfie, services.SourceTypeFaceCapture, batch.ID, "image", 6, "")

	iam := newFakeCancelIAM3168()
	resp := cancel3168(t, iam, testutil.MakeOrderingCustomer(u.IAMSub), `{}`)
	require.Equal(t, http.StatusOK, resp.status, resp.raw)
	got := reloadUserPurge3827(t, db, u.ID)
	var archives []models.IdentityMediaArchive
	require.NoError(t, db.Where("user_id = ? AND reason = ?", u.ID, "account_cancelled").Find(&archives).Error)
	var task models.IdentityMediaPurgeTask
	taskErr := db.Where("idempotency_key = ?", "account_cancel:"+u.ID).First(&task).Error
	ok := ptrEmpty3827(got.IdPhotoFront) && ptrEmpty3827(got.IdPhotoBack) && ptrEmpty3827(got.IdPhotoOther) &&
		len(archives) == 3 && !fileMissing3827(front) && !fileMissing3827(back) && !fileMissing3827(other) &&
		fileMissing3827(selfie) && taskErr == nil &&
		task.Status == services.IdentityMediaPurgeStatusDone &&
		task.PurgePrefix == "face_captures/"+u.ID+"/"
	for _, a := range archives {
		if !a.ExpiresAt.Equal(a.ArchivedAt.AddDate(3, 0, 0)) || a.ArchivedAt.Before(time.Now().Add(-5*time.Minute)) {
			ok = false
		}
	}
	emit3827(t, "R2_CANCEL_ARCHIVES_ID", ok)
	require.True(t, ok, "account cancel must archive all ID photos for 3 years and purge face captures")
}

func TestIdentityMediaArchive3827ReVerify3887(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	installIAMSuccessMock3517(t)
	tenant := uuid.NewString()
	admin := testutil.MakeSiteAdmin(tenant, tenant, uuid.NewString())
	allOK := true
	checkInvalidated := func(userID string) bool {
		got := reloadUserPurge3827(t, db, userID)
		status, _ := deriveIdVerifyStatusAndReason(db, &got)
		var audits int64
		db.Model(&models.AuditLog{}).Where("user_id = ? AND action = ?", userID, AuditActionIdentityInvalidated).Count(&audits)
		var pending int64
		db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND status = ?", userID, "pending").Count(&pending)
		return !got.FaceVerified && status == IdVerifyStatusUploaded && audits > 0 && pending == 0
	}

	// 1) User upload: face_verified=true with empty front/back (legacy purge state).
	{
		u := seedUserPurge3827(t, db, "", "", "", "")
		require.NoError(t, db.Model(&models.User{}).Where("id = ?", u.ID).Update("face_verified", true).Error)
		router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
		w1 := uploadRequest3827(t, router, "/api/user/id-photo", "front")
		w2 := uploadRequest3827(t, router, "/api/user/id-photo", "back")
		allOK = allOK && w1.Code == http.StatusOK && w2.Code == http.StatusOK && checkInvalidated(u.ID)
	}

	// 2) Admin upload.
	{
		u := seedUserPurge3827(t, db, "", "", "", "")
		require.NoError(t, db.Model(&models.User{}).Where("id = ?", u.ID).Update("face_verified", true).Error)
		router := archiveRouter3827(admin)
		w1 := uploadRequest3827(t, router, "/api/admin/user-management/"+u.ID+"/id-photo", "front")
		w2 := uploadRequest3827(t, router, "/api/admin/user-management/"+u.ID+"/id-photo", "back")
		allOK = allOK && w1.Code == http.StatusOK && w2.Code == http.StatusOK && checkInvalidated(u.ID)
	}

	// 3) PUT /api/users/me.
	{
		u := seedUserPurge3827(t, db, "", "", "", "")
		require.NoError(t, db.Model(&models.User{}).Where("id = ?", u.ID).Update("face_verified", true).Error)
		router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
		w := putJSON3827(t, router, "/api/users/me", map[string]interface{}{
			"id_photo_front": "id_photos/3827_3887_put_front_" + u.ID[:8] + ".jpg",
			"id_photo_back":  "id_photos/3827_3887_put_back_" + u.ID[:8] + ".jpg",
		})
		allOK = allOK && w.Code == http.StatusOK && checkInvalidated(u.ID)
	}

	// 4) Admin PUT.
	{
		u := seedUserPurge3827(t, db, "", "", "", "")
		require.NoError(t, db.Model(&models.User{}).Where("id = ?", u.ID).Update("face_verified", true).Error)
		router := archiveRouter3827(admin)
		w := putJSON3827(t, router, "/api/admin/user-management/"+u.ID, map[string]interface{}{
			"id_photo_front": "id_photos/3827_3887_aput_front_" + u.ID[:8] + ".jpg",
			"id_photo_back":  "id_photos/3827_3887_aput_back_" + u.ID[:8] + ".jpg",
		})
		allOK = allOK && w.Code == http.StatusOK && checkInvalidated(u.ID)
	}

	// Negative: non-verified first upload must NOT write invalidation audit.
	{
		u := seedUserPurge3827(t, db, "", "", "", "")
		router := archiveRouter3827(testutil.MakeCustomer(u.TenantID, u.IAMSub))
		w := uploadRequest3827(t, router, "/api/user/id-photo", "front")
		var audits int64
		db.Model(&models.AuditLog{}).Where("user_id = ? AND action = ?", u.ID, AuditActionIdentityInvalidated).Count(&audits)
		allOK = allOK && w.Code == http.StatusOK && audits == 0
	}
	emit3827(t, "R2_RE_VERIFY_3887_INVALIDATES", allOK)
	require.True(t, allOK, "#3887 empty-column verified re-upload must invalidate across all four entry points")
}

func TestIdentityMediaArchive3827LegacyCompat(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	// Historical cleared-but-verified user still derives verified and is allowed to order.
	verified := seedUserPurge3827(t, db, "", "", "", "")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", verified.ID).Update("face_verified", true).Error)
	v := reloadUserPurge3827(t, db, verified.ID)
	status, _ := deriveIdVerifyStatusAndReason(db, &v)
	gateCode, _, _ := CheckIdentityForOrder(db, verified.ID)

	// Historical rejected user with empty photos keeps rejected + reason.
	rejected := seedUserPurge3827(t, db, "", "", "", "")
	reason := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: rejected.ID, Kind: "registration", Status: "rejected",
		RejectReason: &reason, SubmittedAt: time.Now().Add(-time.Minute), CreatedAt: time.Now(),
	}).Error)
	r := reloadUserPurge3827(t, db, rejected.ID)
	rStatus, rReason := deriveIdVerifyStatusAndReason(db, &r)

	// Verified user with empty photos can still upload second doc (legacy exemption).
	router := archiveRouter3827(testutil.MakeCustomer(verified.TenantID, verified.IAMSub))
	w := uploadRequest3827(t, router, "/api/user/id-photo", "other")
	ok := status == IdVerifyStatusVerified && gateCode == 0 &&
		rStatus == IdVerifyStatusRejected && rReason == reason && w.Code == http.StatusOK
	emit3827(t, "R2_LEGACY_COMPAT_OK", ok)
	require.True(t, ok, "historical cleared ID photo compatibility must remain intact")
}
