package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

func doReq3876(router http.Handler, method, path string, body []byte, contentType string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, bytes.NewReader(body))
	if contentType != "" {
		req.Header.Set("Content-Type", contentType)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func Test_zzzzz3876Cascade(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	operator := uuid.NewString()
	_ = operator

	t.Run("scene5_delete_second_doc", func(t *testing.T) {
		otherKey := "id_photos/" + uuid.NewString() + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = true
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
			u.IdPhotoOtherVerified = true
		})
		router := identityUserRouter3876(t, u.IAMSub)
		w := doReq3876(router, http.MethodDelete, "/user/id-photo?side=other", nil, "")
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		got := reloadUser3876(t, db, u.ID)
		require.True(t, got.FaceVerified)
		require.False(t, got.IdPhotoOtherVerified)
		require.True(t, got.IdPhotoOther == nil || *got.IdPhotoOther == "")
		require.Nil(t, got.IdPhotoOtherType, "deleting second doc clears type")
	})

	t.Run("primary_delete_cascade", func(t *testing.T) {
		uid := uuid.NewString()
		frontKey := "id_photos/" + uid + "/front.jpg"
		backKey := "id_photos/" + uid + "/back.jpg"
		otherKey := "id_photos/" + uid + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			completeIdentityInfo3876(u)
			u.FaceVerified = true
			method := "manual"
			u.FaceVerifyMethod = &method
			u.IdPhotoFront = strPtr3876(frontKey)
			u.IdPhotoBack = strPtr3876(backKey)
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
			u.IdPhotoOtherVerified = true
		})
		tokenHash := "hash-primary-delete"
		expires := time.Now().Add(time.Minute)
		batch := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = true
			b.ReviewSessionTokenHash = &tokenHash
			b.ReviewSessionExpiresAt = &expires
		})
		faceAsset := seedMediaAsset3876(t, db, "face_capture", batch.ID, "image", "face_captures/"+u.ID+"/"+batch.ID+"/selfie.jpg")
		router := identityUserRouter3876(t, u.IAMSub)
		w := doReq3876(router, http.MethodDelete, "/user/id-photo?side=front", nil, "")
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		got := reloadUser3876(t, db, u.ID)
		require.True(t, got.IdPhotoFront == nil || *got.IdPhotoFront == "", "deleted front cleared")
		require.NotNil(t, got.IdPhotoBack, "other side of primary ID remains")
		require.False(t, got.FaceVerified)
		require.False(t, got.IdPhotoOtherVerified, "second-doc certification revoked")
		require.NotNil(t, got.IdPhotoOther)
		require.Equal(t, otherKey, *got.IdPhotoOther, "second-doc photo retained unverified")
		require.NotNil(t, got.IdPhotoOtherType)
		require.Equal(t, "student", *got.IdPhotoOtherType)
		var gotBatch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batch.ID).First(&gotBatch).Error)
		require.Equal(t, "rejected", gotBatch.Status)
		require.NotNil(t, gotBatch.RejectReason)
		require.Equal(t, identityPrimaryDeletedRejectReason, *gotBatch.RejectReason)
		require.Nil(t, gotBatch.ReviewSessionTokenHash)
		var faceMedia int64
		require.NoError(t, db.Model(&models.MediaAsset{}).Where("id = ?", faceAsset.ID).Count(&faceMedia).Error)
		require.Equal(t, int64(0), faceMedia, "face/selfie media removed on primary invalidation")
		tlog3876(t, "R4_DELETE_PRIMARY_CASCADE", true)
		tlog3876(t, "R4_OTHER_DOC_RETAINED_UNVERIFIED", true)
	})

	t.Run("merged_delete_second_downgrade", func(t *testing.T) {
		otherKey := "id_photos/" + uuid.NewString() + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			u.IdPhotoFront = strPtr3876("front.jpg")
			u.IdPhotoBack = strPtr3876("back.jpg")
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
		})
		tokenHash := "hash-merged-delete"
		expires := time.Now().Add(time.Minute)
		batch := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = true
			b.ReviewSessionTokenHash = &tokenHash
			b.ReviewSessionExpiresAt = &expires
		})
		router := identityUserRouter3876(t, u.IAMSub)
		w := doReq3876(router, http.MethodDelete, "/user/id-photo?side=other", nil, "")
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		got := reloadUser3876(t, db, u.ID)
		require.NotNil(t, got.IdPhotoFront)
		require.NotNil(t, got.IdPhotoBack)
		require.True(t, got.IdPhotoOther == nil || *got.IdPhotoOther == "")
		require.Nil(t, got.IdPhotoOtherType)
		require.False(t, got.FaceVerified)
		var gotBatch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batch.ID).First(&gotBatch).Error)
		require.Equal(t, "pending", gotBatch.Status, "merged session downgraded, not cancelled")
		require.False(t, gotBatch.IncludesSecondDoc)
		require.Nil(t, gotBatch.ReviewSessionTokenHash)
		tlog3876(t, "R4_MERGED_DELETE_OTHER_DOWNGRADE", true)
	})

	t.Run("second_only_delete_cancel", func(t *testing.T) {
		otherKey := "id_photos/" + uuid.NewString() + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = true
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
		})
		tokenHash := "hash-second-only"
		expires := time.Now().Add(time.Minute)
		batch := seedBatch3876(t, db, u.ID, "second_doc", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = true
			b.ReviewSessionTokenHash = &tokenHash
			b.ReviewSessionExpiresAt = &expires
		})
		router := identityUserRouter3876(t, u.IAMSub)
		w := doReq3876(router, http.MethodDelete, "/user/id-photo?side=other", nil, "")
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		got := reloadUser3876(t, db, u.ID)
		require.True(t, got.FaceVerified, "primary certification preserved")
		require.True(t, got.IdPhotoOther == nil || *got.IdPhotoOther == "")
		require.Nil(t, got.IdPhotoOtherType)
		var gotBatch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batch.ID).First(&gotBatch).Error)
		require.Equal(t, "rejected", gotBatch.Status)
		require.NotNil(t, gotBatch.RejectReason)
		require.Equal(t, secondDocDeletedRejectReason, *gotBatch.RejectReason)
		require.Nil(t, gotBatch.ReviewSessionTokenHash)
		tlog3876(t, "R4_SECOND_ONLY_DELETE_CANCEL", true)
	})

	t.Run("admin_same_cascade", func(t *testing.T) {
		uid := uuid.NewString()
		frontKey := "id_photos/" + uid + "/front.jpg"
		backKey := "id_photos/" + uid + "/back.jpg"
		otherKey := "id_photos/" + uid + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = true
			u.IdPhotoFront = strPtr3876(frontKey)
			u.IdPhotoBack = strPtr3876(backKey)
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
			u.IdPhotoOtherVerified = true
		})
		tokenHash := "hash-admin-delete"
		expires := time.Now().Add(time.Minute)
		batch := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = true
			b.ReviewSessionTokenHash = &tokenHash
			b.ReviewSessionExpiresAt = &expires
		})
		router := identityUserRouter3876(t, "admin-actor")
		w := doReq3876(router, http.MethodDelete, "/admin/user-management/"+u.ID+"/id-photo?side=front", nil, "")
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		got := reloadUser3876(t, db, u.ID)
		require.False(t, got.FaceVerified)
		require.False(t, got.IdPhotoOtherVerified)
		require.NotNil(t, got.IdPhotoOther)
		require.Equal(t, otherKey, *got.IdPhotoOther)
		var gotBatch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batch.ID).First(&gotBatch).Error)
		require.Equal(t, "rejected", gotBatch.Status)
		require.Nil(t, gotBatch.ReviewSessionTokenHash)
		tlog3876(t, "R4_ADMIN_SAME_CASCADE", true)
	})

	t.Run("put_users_me_same_cascade", func(t *testing.T) {
		installIAMSuccessMock3517(t)
		uid := uuid.NewString()
		frontKey := "id_photos/" + uid + "/front.jpg"
		backKey := "id_photos/" + uid + "/back.jpg"
		otherKey := "id_photos/" + uid + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = true
			u.IdPhotoFront = strPtr3876(frontKey)
			u.IdPhotoBack = strPtr3876(backKey)
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
			u.IdPhotoOtherVerified = true
		})
		tokenHash := "hash-put-delete"
		expires := time.Now().Add(time.Minute)
		batch := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = true
			b.ReviewSessionTokenHash = &tokenHash
			b.ReviewSessionExpiresAt = &expires
		})
		router := identityUserRouter3876(t, u.IAMSub)
		body, _ := json.Marshal(map[string]interface{}{
			"id_photo_front": "id_photos/" + uid + "/front_new.jpg",
		})
		w := doReq3876(router, http.MethodPut, "/users/me", body, "application/json")
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		got := reloadUser3876(t, db, u.ID)
		require.False(t, got.FaceVerified)
		require.False(t, got.IdPhotoOtherVerified)
		require.NotNil(t, got.IdPhotoOther)
		require.Equal(t, otherKey, *got.IdPhotoOther)
		require.Equal(t, "id_photos/"+uid+"/front_new.jpg", *got.IdPhotoFront)
		var gotBatch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batch.ID).First(&gotBatch).Error)
		require.Equal(t, "rejected", gotBatch.Status)
		require.Nil(t, gotBatch.ReviewSessionTokenHash)
		tlog3876(t, "R4_PUT_RESET_SAME_CASCADE", true)
	})

	t.Run("normalize_keeps_merged_approved_snapshot", func(t *testing.T) {
		operator := uuid.NewString()
		router := reviewRouter3876(t, operator)
		uid := uuid.NewString()
		frontKey := "id_photos/" + uid + "/front.jpg"
		backKey := "id_photos/" + uid + "/back.jpg"
		otherKey := "id_photos/" + uid + "/other.jpg"
		u := seedUser3876(t, db, func(u *models.User) {
			completeIdentityInfo3876(u)
			u.IdPhotoFront = strPtr3876(frontKey)
			u.IdPhotoBack = strPtr3876(backKey)
			u.IdPhotoOther = strPtr3876(otherKey)
			u.IdPhotoOtherType = strPtr3876("student")
		})
		batch := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = true
		})
		seedMediaAsset3876(t, db, "id_photo", u.ID, "image", frontKey)
		seedMediaAsset3876(t, db, "id_photo", u.ID, "image", backKey)
		seedMediaAsset3876(t, db, "id_photo", u.ID, "image", otherKey)
		seedMediaAsset3876(t, db, "face_capture", batch.ID, "image", "face_captures/"+u.ID+"/"+batch.ID+"/selfie.jpg")

		token, _ := openReview3876(t, router, batch.ID)
		payload := map[string]interface{}{
			"session_token":        token,
			"name_matches_id_card": true,
			"primary":              map[string]interface{}{"decision": "accepted"},
			"second_doc":           map[string]interface{}{"decision": "accepted"},
		}
		w := postReview3876(t, router, batch.ID, payload)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())

		reviewed := reloadUser3876(t, db, u.ID)
		require.True(t, reviewed.FaceVerified)
		require.True(t, reviewed.IdPhotoOtherVerified, "merged accept+accept snapshot verified")
		require.Equal(t, otherKey, *reviewed.IdPhotoOther, "2027-01-03 口径：合并 approve 保留第二证件照")
		require.Equal(t, frontKey, *reviewed.IdPhotoFront, "2027-01-03 口径：合并 approve 保留身份证正面")
		require.Equal(t, backKey, *reviewed.IdPhotoBack, "2027-01-03 口径：合并 approve 保留身份证反面")

		var notifBefore int64
		require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", u.ID, "id_verify").Count(&notifBefore).Error)
		require.Greater(t, notifBefore, int64(0))

		require.NoError(t, NormalizeIdentityReviewSessions(db))
		after := reloadUser3876(t, db, u.ID)
		require.True(t, after.FaceVerified)
		require.True(t, after.IdPhotoOtherVerified, "normalize must not downgrade merged-approved snapshot")
		var repairAudits int64
		require.NoError(t, db.Model(&models.AuditLog{}).
			Where("action = ? AND user_id = ?", "identity_other_invariant_repaired", u.ID).
			Count(&repairAudits).Error)
		require.Equal(t, int64(0), repairAudits, "no invariant repair audit for merged-approved snapshot")
		var notifAfter int64
		require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", u.ID, "id_verify").Count(&notifAfter).Error)
		require.Equal(t, notifBefore, notifAfter, "no migration notification for merged-approved snapshot")

		require.NoError(t, NormalizeIdentityReviewSessions(db))
		require.True(t, reloadUser3876(t, db, u.ID).IdPhotoOtherVerified, "idempotent replay keeps snapshot")
	})

	t.Run("migration_normalization_fixture", func(t *testing.T) {
		// Simulate pre-migration state: temporarily drop the new single-pending
		// unique index so legacy multi-pending data can be seeded.
		require.NoError(t, db.Exec("DROP INDEX IF EXISTS uq_face_capture_batches_user_pending").Error)
		defer func() {
			_ = db.Exec("CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_pending ON face_capture_batches (user_id) WHERE status = 'pending'").Error
		}()
		// User with legacy identity + registration + second_doc pending and violating invariant.
		u := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = false
			u.IdPhotoFront = strPtr3876("front.jpg")
			u.IdPhotoBack = strPtr3876("back.jpg")
			u.IdPhotoOther = strPtr3876("other.jpg")
			u.IdPhotoOtherType = strPtr3876("student")
			u.IdPhotoOtherVerified = true
		})
		legacy := seedBatch3876(t, db, u.ID, "identity", "pending", nil)
		reg := seedBatch3876(t, db, u.ID, "registration", "pending", nil)
		sec := seedBatch3876(t, db, u.ID, "second_doc", "pending", nil)

		// Invariant violation: primary not verified but second verified; and another
		// with no photo/no approved snapshot.
		bad1 := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = false
			u.IdPhotoOther = strPtr3876("other.jpg")
			u.IdPhotoOtherVerified = true
		})
		bad2 := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = true
			u.IdPhotoOtherVerified = true
		})
		// Legal #3827 snapshot row: approved second_doc batch + no photo remains verified.
		legal := seedUser3876(t, db, func(u *models.User) {
			u.FaceVerified = true
			u.IdPhotoOtherVerified = true
			u.IdPhotoOtherType = strPtr3876("student")
		})
		seedBatch3876(t, db, legal.ID, "second_doc", "approved", nil)

		require.NoError(t, NormalizeIdentityReviewSessions(db))

		var gotLegacy models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", legacy.ID).First(&gotLegacy).Error)
		require.Equal(t, "rejected", gotLegacy.Status)
		require.Equal(t, identityLegacyCancelledRejectReason, *gotLegacy.RejectReason)

		var pending []models.FaceCaptureBatch
		require.NoError(t, db.Where("user_id = ? AND status = ?", u.ID, "pending").Find(&pending).Error)
		require.Equal(t, 1, len(pending), "multiple pending collapsed to one")
		require.Equal(t, reg.ID, pending[0].ID)
		require.True(t, pending[0].IncludesSecondDoc)
		var gotSec models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", sec.ID).First(&gotSec).Error)
		require.Equal(t, "rejected", gotSec.Status)
		require.Equal(t, mergedIntoPrimaryRejectReason, *gotSec.RejectReason)

		require.False(t, reloadUser3876(t, db, u.ID).IdPhotoOtherVerified, "invariant repaired")
		require.False(t, reloadUser3876(t, db, bad1.ID).IdPhotoOtherVerified, "invariant repaired face_verified=false")
		require.False(t, reloadUser3876(t, db, bad2.ID).IdPhotoOtherVerified, "invariant repaired missing photo/no snapshot")
		require.True(t, reloadUser3876(t, db, legal.ID).IdPhotoOtherVerified, "#3827 legal snapshot kept")

		var migAudits int64
		require.NoError(t, db.Model(&models.AuditLog{}).Where("action = ? AND user_id = ?", "identity_review_migration", u.ID).Count(&migAudits).Error)
		require.GreaterOrEqual(t, migAudits, int64(2))
		var repairAudits int64
		require.NoError(t, db.Model(&models.AuditLog{}).Where("action = ? AND user_id = ?", "identity_other_invariant_repaired", bad1.ID).Count(&repairAudits).Error)
		require.GreaterOrEqual(t, repairAudits, int64(1))

		var notifCount int64
		require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", u.ID, "id_verify").Count(&notifCount).Error)
		require.Equal(t, int64(1), notifCount, "one migration notification per affected user")
		// Idempotent replay must not duplicate notifications.
		require.NoError(t, NormalizeIdentityReviewSessions(db))
		var notifCountAfter int64
		require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", u.ID, "id_verify").Count(&notifCountAfter).Error)
		require.Equal(t, notifCount, notifCountAfter)

		tlog3876(t, "R4_MIGRATION_NORMALIZED", true)
		tlog3876(t, "R4_INVARIANT_REPAIRED", true)
		tlog3876(t, "R4_MIGRATION_AUDIT_NOTIFY", true)
		tlog3876(t, "R4_CASCADE_TESTS_PASS", true)
	})
}
