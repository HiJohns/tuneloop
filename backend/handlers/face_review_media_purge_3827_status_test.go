package handlers

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

func TestFaceReviewMediaPurge3827StatusDerivationAndGates(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	id := uuid.NewString()[:8]

	// 1. face_verified=true remains verified even with no photos left.
	verified := seedUserPurge3827(t, db, "", "", "", "")
	verified.FaceVerified = true
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", verified.ID).Update("face_verified", true).Error)
	s1, r1 := deriveIdVerifyStatusAndReason(db, &verified)

	// 2. real rejection survives purged photos (rejected + reason, not none).
	rejected := seedUserPurge3827(t, db, "", "", "", "")
	reason := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: rejected.ID, Kind: "registration", Status: "rejected",
		RejectReason: &reason, SubmittedAt: time.Now().Add(-time.Minute), CreatedAt: time.Now(),
	}).Error)
	s2, r2 := deriveIdVerifyStatusAndReason(db, &rejected)

	// 3. automatic withdrawal reason is excluded from derivation.
	auto := seedUserPurge3827(t, db, "id_photos/3827_auto_f_"+id+".jpg", "id_photos/3827_auto_b_"+id+".jpg", "", "")
	autoReason := faceReviewEmptyMaterialRejectReason
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: auto.ID, Kind: "registration", Status: "rejected",
		RejectReason: &autoReason, SubmittedAt: time.Now().Add(-time.Minute), CreatedAt: time.Now(),
	}).Error)
	s3, r3 := deriveIdVerifyStatusAndReason(db, &auto)

	// 4. second_doc verified with cleared photo stays approved.
	secondVerified := seedUserPurge3827(t, db, "", "", "", "student")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", secondVerified.ID).
		Update("id_photo_other_verified", true).Error)
	secondVerified.IdPhotoOtherVerified = true
	s4, r4 := deriveSecondDocStatusAndReason(db, &secondVerified)

	// 5. second_doc real rejection with cleared photo stays rejected + reason.
	secondRejected := seedUserPurge3827(t, db, "", "", "", "student")
	secondReason := "其他（见审核备注）：请补充清晰照片"
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: secondRejected.ID, Kind: "second_doc", Status: "rejected",
		RejectReason: &secondReason, SubmittedAt: time.Now().Add(-time.Minute), CreatedAt: time.Now(),
	}).Error)
	s5, r5 := deriveSecondDocStatusAndReason(db, &secondRejected)

	deriveOK := s1 == IdVerifyStatusVerified && r1 == "" &&
		s2 == IdVerifyStatusRejected && r2 == reason &&
		s3 == IdVerifyStatusUploaded && r3 == "" &&
		s4 == SecondDocStatusApproved && r4 == "" &&
		s5 == SecondDocStatusRejected && r5 == secondReason

	// 6. Bulk derivation parity for verified-without-photos.
	bulkVerified := deriveIdVerifyStatusBulk(&verified, "")
	deriveOK = deriveOK && bulkVerified == IdVerifyStatusVerified

	// 7. Order identity gate: verified user without photos is allowed.
	gateCode, gateMsg, gateReasons := CheckIdentityForOrder(db, verified.ID)
	gateOK := gateCode == 0 && gateMsg == "" && gateReasons == nil
	// Negative: unverified user without photos is still blocked.
	unverified := seedUserPurge3827(t, db, "", "", "", "")
	blockCode, _, blockReasons := CheckIdentityForOrder(db, unverified.ID)
	gateOK = gateOK && blockCode == BIZNeedIdentity &&
		len(blockReasons) == 2 && blockReasons[0] == "no_id_photo" && blockReasons[1] == "not_verified"

	// 8. Deposit waiver: verified user with cleared ID photos remains eligible;
	// unverified user with missing photos still reports id_card_photos_missing.
	tenantID := uuid.NewString()
	orgID := uuid.NewString()
	waiverVerifiedSub := uuid.NewString()
	waiverVerifiedID := seed1867User(t, db, tenantID, orgID, waiverVerifiedSub, true, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, waiverVerifiedID, "id_photo_front")
	waiverVerified := EvaluateDepositWaiverEligibility(db, waiverVerifiedID)
	waiverUnverifiedSub := uuid.NewString()
	waiverUnverifiedID := seed1867User(t, db, tenantID, orgID, waiverUnverifiedSub, false, strPtr1867("student"), true, 700)
	clearUserPhoto3171(t, db, waiverUnverifiedID, "id_photo_front")
	waiverUnverified := EvaluateDepositWaiverEligibility(db, waiverUnverifiedID)
	waiverOK := waiverVerified.Eligible && waiverVerified.IdCardReady &&
		!hasReason3171(waiverVerified.Reasons, "id_card_photos_missing") &&
		!waiverUnverified.Eligible && !waiverUnverified.IdCardReady &&
		hasReason3171(waiverUnverified.Reasons, "id_card_photos_missing")

	statusOK := deriveOK && gateOK && waiverOK
	emit3827(t, "R2_STATUS_DERIVATION_OK", statusOK)
	require.True(t, statusOK,
		"deriveOK=%v gateOK=%v waiverOK=%v", deriveOK, gateOK, waiverOK)
}

func TestFaceReviewMediaPurge3827SecondDocResubmitAllow(t *testing.T) {
	db, tenantID, userID := setupIdPhotoTestDB(t)
	actor := testutil.MakeCustomer(tenantID, userID)
	router := idPhotoRouter(actor)

	// Verified user has had front/back cleared by post-review purge.
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{
			"face_verified":  true,
			"id_photo_front": "",
			"id_photo_back":  "",
		}).Error)
	body, ctype := uploadForm("other")
	req := httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	verifiedAllowed := w.Code == http.StatusOK

	var updated models.User
	require.NoError(t, db.Where("id = ?", userID).First(&updated).Error)
	var pending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", userID, "second_doc", "pending").
		Count(&pending).Error)
	verifiedAllowed = verifiedAllowed && updated.IdPhotoOther != nil && *updated.IdPhotoOther != "" &&
		updated.IdPhotoOtherType != nil && *updated.IdPhotoOtherType == "student" && pending == 1

	// Negative: unverified user without front/back is still blocked with 40902.
	_, tenantGate, userGate := setupIdPhotoTestDB(t)
	gateRouter := idPhotoRouter(testutil.MakeCustomer(tenantGate, userGate))
	body, ctype = uploadForm("other")
	req = httptest.NewRequest("POST", "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w = httptest.NewRecorder()
	gateRouter.ServeHTTP(w, req)
	unverifiedBlocked := w.Code == http.StatusForbidden && bodyCode3562(t, w) == 40902

	ok := verifiedAllowed && unverifiedBlocked
	emit3827(t, "R2_SECOND_DOC_RESUBMIT_ALLOW", ok)
	require.True(t, ok, "verified user side=other allowed=%v, unverified blocked=%v", verifiedAllowed, unverifiedBlocked)
}
