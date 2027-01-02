package handlers

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

func completeIdentityInfo3876(u *models.User) {
	u.RealName = strPtr3876("张三")
	u.IdCardNo = strPtr3876("110101199001011234")
	u.IdCardExpire = strPtr3876("2036-12-31")
	u.IdCardAuthority = strPtr3876("北京市公安局")
	u.IdCardAddress = strPtr3876("北京市东城区XX路1号")
}

func seedMergedSession3876(t *testing.T, includesSecond bool) (testUser3876, models.FaceCaptureBatch, *models.User) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	u := seedUser3876(t, db, func(u *models.User) {
		completeIdentityInfo3876(u)
		u.IdPhotoFront = strPtr3876("front.jpg")
		u.IdPhotoBack = strPtr3876("back.jpg")
		if includesSecond {
			u.IdPhotoOther = strPtr3876("other.jpg")
			u.IdPhotoOtherType = strPtr3876("student")
		}
	})
	b := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
		b.IncludesSecondDoc = includesSecond
	})
	return u, b, &models.User{}
}

func postFaceCapture3876(t *testing.T, router routerInterface3876) string {
	t.Helper()
	body, ctype := multipartBody(t, false)
	req := httptest.NewRequest(http.MethodPost, "/user/face-capture", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			BatchID string `json:"batch_id"`
			Status  string `json:"status"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	require.Equal(t, "draft", resp.Data.Status)
	return resp.Data.BatchID
}

func Test_zzzzz3876UploadSubmit(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	u := seedUser3876(t, db, func(u *models.User) {
		u.IdPhotoFront = strPtr3876("front.jpg")
		u.IdPhotoBack = strPtr3876("back.jpg")
	})
	router := identityUserRouter3876(t, u.IAMSub)
	batchID := postFaceCapture3876(t, router)

	var batch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	require.Equal(t, "draft", batch.Status)
	var pendingCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND status = ?", u.ID, "pending").Count(&pendingCount).Error)
	require.Equal(t, int64(0), pendingCount, "upload must not create pending session")
	tlog3876(t, "R3_UPLOAD_NO_SESSION", pendingCount == 0)

	// Status endpoint exposes draft batch.
	stReq := httptest.NewRequest(http.MethodGet, "/user/face-capture/status", nil)
	stW := httptest.NewRecorder()
	router.ServeHTTP(stW, stReq)
	require.Equal(t, http.StatusOK, stW.Code, stW.Body.String())
	require.Contains(t, stW.Body.String(), `"status":"draft"`)

	// Explicit submit creates exactly one merged session.
	subReq := httptest.NewRequest(http.MethodPost, "/user/identity/submit", nil)
	subW := httptest.NewRecorder()
	router.ServeHTTP(subW, subReq)
	require.Equal(t, http.StatusOK, subW.Code, subW.Body.String())
	var subResp struct {
		Code int `json:"code"`
		Data struct {
			BatchID           string `json:"batch_id"`
			Status            string `json:"status"`
			IncludesSecondDoc bool   `json:"includes_second_doc"`
			Scenario          int    `json:"scenario"`
			ScenarioSubstate  string `json:"scenario_substate"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(subW.Body.Bytes(), &subResp))
	require.Equal(t, 20000, subResp.Code)
	require.Equal(t, "pending_review", subResp.Data.Status)
	require.False(t, subResp.Data.IncludesSecondDoc)
	require.Equal(t, 2, subResp.Data.Scenario)
	require.Equal(t, "2b", subResp.Data.ScenarioSubstate)

	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND status = ?", u.ID, "pending").Count(&pendingCount).Error)
	require.Equal(t, int64(1), pendingCount)
	require.NoError(t, db.Where("id = ?", batchID).First(&batch).Error)
	require.Equal(t, "pending", batch.Status)
	require.Equal(t, "registration", batch.Kind)
	require.False(t, batch.IncludesSecondDoc)

	// Second user with a retained second-doc photo gets a single merged session including it.
	u2 := seedUser3876(t, db, func(u *models.User) {
		u.IdPhotoFront = strPtr3876("front.jpg")
		u.IdPhotoBack = strPtr3876("back.jpg")
		u.IdPhotoOther = strPtr3876("other.jpg")
		u.IdPhotoOtherType = strPtr3876("student")
	})
	router2 := identityUserRouter3876(t, u2.IAMSub)
	postFaceCapture3876(t, router2)
	subReq2 := httptest.NewRequest(http.MethodPost, "/user/identity/submit", nil)
	subW2 := httptest.NewRecorder()
	router2.ServeHTTP(subW2, subReq2)
	require.Equal(t, http.StatusOK, subW2.Code, subW2.Body.String())
	var subResp2 struct {
		Data struct {
			BatchID           string `json:"batch_id"`
			IncludesSecondDoc bool   `json:"includes_second_doc"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(subW2.Body.Bytes(), &subResp2))
	require.True(t, subResp2.Data.IncludesSecondDoc)
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("user_id = ? AND status = ?", u2.ID, "pending").Count(&pendingCount).Error)
	require.Equal(t, int64(1), pendingCount)

	// Regression (audit Bug 2): verified user's independent second_doc pending
	// session must survive a new face-capture draft upload.
	verified := seedUser3876(t, db, func(u *models.User) {
		u.FaceVerified = true
		u.IdPhotoOther = strPtr3876("other-sec-3876.jpg")
		u.IdPhotoOtherType = strPtr3876("student")
	})
	secBatch := seedBatch3876(t, db, verified.ID, "second_doc", "pending", nil)
	routerSec := identityUserRouter3876(t, verified.IAMSub)
	postFaceCapture3876(t, routerSec)
	var storedSec models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", secBatch.ID).First(&storedSec).Error)
	require.Equal(t, "pending", storedSec.Status, "second_doc pending must survive face draft upload")
	require.Nil(t, storedSec.RejectReason)

	// Primary pending face session is still cancelled by a new face draft.
	primaryUser := seedUser3876(t, db, func(u *models.User) {
		u.IdPhotoFront = strPtr3876("front-primary-3876.jpg")
		u.IdPhotoBack = strPtr3876("back-primary-3876.jpg")
	})
	regBatch := seedBatch3876(t, db, primaryUser.ID, "registration", "pending", nil)
	routerPrimary := identityUserRouter3876(t, primaryUser.IAMSub)
	postFaceCapture3876(t, routerPrimary)
	var storedReg models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", regBatch.ID).First(&storedReg).Error)
	require.Equal(t, "rejected", storedReg.Status)
	require.NotNil(t, storedReg.RejectReason)
	require.Equal(t, faceBatchResubmittedRejectReason, *storedReg.RejectReason)

	tlog3876(t, "R3_SUBMIT_SINGLE_SESSION", pendingCount == 1)
	tlog3876(t, "R3_REVIEW_TESTS_PASS", true)
}

func Test_zzzzz3876ReviewMatrix(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	operator := uuid.NewString()
	router := reviewRouter3876(t, operator)

	cases := []struct {
		name            string
		includesSecond  bool
		primaryDecision string
		secondDecision  string
		wantStatus      string
		wantFace        bool
		wantOtherVerify bool
		wantOtherPhoto  bool
		wantAction      string
		wantNotifs      int
	}{
		{name: "accept_accept", includesSecond: true, primaryDecision: "accepted", secondDecision: "accepted", wantStatus: "approved", wantFace: true, wantOtherVerify: true, wantOtherPhoto: false, wantAction: "face_review_approve", wantNotifs: 2},
		{name: "accept_reject", includesSecond: true, primaryDecision: "accepted", secondDecision: "rejected", wantStatus: "approved", wantFace: true, wantOtherVerify: false, wantOtherPhoto: false, wantAction: "face_review_approve", wantNotifs: 2},
		{name: "accept_none", includesSecond: false, primaryDecision: "accepted", wantStatus: "approved", wantFace: true, wantOtherVerify: false, wantOtherPhoto: false, wantAction: "face_review_approve", wantNotifs: 1},
		{name: "reject_retain", includesSecond: true, primaryDecision: "rejected", secondDecision: "retained", wantStatus: "rejected", wantFace: false, wantOtherVerify: false, wantOtherPhoto: true, wantAction: "face_review_reject", wantNotifs: 1},
		{name: "reject_reject", includesSecond: true, primaryDecision: "rejected", secondDecision: "rejected", wantStatus: "rejected", wantFace: false, wantOtherVerify: false, wantOtherPhoto: false, wantAction: "face_review_reject", wantNotifs: 2},
		{name: "reject_none", includesSecond: false, primaryDecision: "rejected", wantStatus: "rejected", wantFace: false, wantOtherVerify: false, wantOtherPhoto: false, wantAction: "face_review_reject", wantNotifs: 1},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			uid := uuid.NewString()
			frontKey := "id_photos/" + uid + "/front.jpg"
			backKey := "id_photos/" + uid + "/back.jpg"
			otherKey := "id_photos/" + uid + "/other.jpg"
			u := seedUser3876(t, db, func(u *models.User) {
				completeIdentityInfo3876(u)
				u.IdPhotoFront = strPtr3876(frontKey)
				u.IdPhotoBack = strPtr3876(backKey)
				if tc.includesSecond {
					u.IdPhotoOther = strPtr3876(otherKey)
					u.IdPhotoOtherType = strPtr3876("student")
				}
			})
			batch := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
				b.IncludesSecondDoc = tc.includesSecond
			})
			assetKeys := []string{}
			frontAsset := seedMediaAsset3876(t, db, "id_photo", u.ID, "image", frontKey)
			backAsset := seedMediaAsset3876(t, db, "id_photo", u.ID, "image", backKey)
			assetKeys = append(assetKeys, frontAsset.ID, backAsset.ID)
			var otherAssetID string
			if tc.includesSecond {
				otherAsset := seedMediaAsset3876(t, db, "id_photo", u.ID, "image", otherKey)
				otherAssetID = otherAsset.ID
				assetKeys = append(assetKeys, otherAsset.ID)
			}
			faceAsset := seedMediaAsset3876(t, db, "face_capture", batch.ID, "image", "face_captures/"+u.ID+"/"+batch.ID+"/selfie.jpg")
			assetKeys = append(assetKeys, faceAsset.ID)

			// Queue aggregation + review target.
			qReq := httptest.NewRequest(http.MethodGet, "/admin/face-review/queue?user_id="+u.ID, nil)
			qW := httptest.NewRecorder()
			router.ServeHTTP(qW, qReq)
			require.Equal(t, http.StatusOK, qW.Code, qW.Body.String())
			var qResp struct {
				Data struct {
					List  []map[string]interface{} `json:"list"`
					Total int                      `json:"total"`
				} `json:"data"`
			}
			require.NoError(t, json.Unmarshal(qW.Body.Bytes(), &qResp))
			require.Equal(t, 1, len(qResp.Data.List), "merged session should be one queue row")
			require.Equal(t, tc.includesSecond, qResp.Data.List[0]["includes_second_doc"])
			if tc.includesSecond {
				require.Equal(t, "身份证和学生证", qResp.Data.List[0]["review_target"])
			} else {
				require.Equal(t, "身份证", qResp.Data.List[0]["review_target"])
			}

			token, openData := openReview3876(t, router, batch.ID)
			require.Equal(t, tc.includesSecond, openData["includes_second_doc"])
			require.NotEmpty(t, openData["expires_at"])
			require.NotEmpty(t, openData["selfie_urls"])
			var stored models.FaceCaptureBatch
			require.NoError(t, db.Where("id = ?", batch.ID).First(&stored).Error)
			require.NotNil(t, stored.ReviewSessionTokenHash)
			require.NotEqual(t, token, *stored.ReviewSessionTokenHash)
			sum := sha256.Sum256([]byte(token))
			require.Equal(t, hex.EncodeToString(sum[:]), *stored.ReviewSessionTokenHash)

			payload := map[string]interface{}{
				"session_token":        token,
				"name_matches_id_card": true,
				"primary": map[string]interface{}{
					"decision": tc.primaryDecision,
				},
			}
			if tc.primaryDecision == "rejected" {
				payload["primary"].(map[string]interface{})["reject_code"] = "id_photo_unclear"
			}
			if tc.includesSecond {
				second := map[string]interface{}{"decision": tc.secondDecision}
				if tc.secondDecision == "rejected" {
					second["reject_code"] = "id_photo_unclear"
				}
				payload["second_doc"] = second
			}
			w := postReview3876(t, router, batch.ID, payload)
			require.Equal(t, http.StatusOK, w.Code, w.Body.String())

			updated := reloadUser3876(t, db, u.ID)
			require.Equal(t, tc.wantFace, updated.FaceVerified)
			require.Equal(t, tc.wantOtherVerify, updated.IdPhotoOtherVerified)
			require.True(t, updated.IdPhotoFront == nil || *updated.IdPhotoFront == "", "front photo purged after review")
			require.True(t, updated.IdPhotoBack == nil || *updated.IdPhotoBack == "", "back photo purged after review")
			if tc.includesSecond {
				gotOther := updated.IdPhotoOther != nil && *updated.IdPhotoOther != ""
				require.Equal(t, tc.wantOtherPhoto, gotOther)
				require.NotNil(t, updated.IdPhotoOtherType)
				require.Equal(t, "student", *updated.IdPhotoOtherType, "type retained for resubmission/display")
			}
			require.NoError(t, db.Where("id = ?", batch.ID).First(&stored).Error)
			require.Equal(t, tc.wantStatus, stored.Status)
			require.Nil(t, stored.ReviewSessionTokenHash, "token cleared after confirm success")
			if tc.primaryDecision == "accepted" {
				require.NotNil(t, stored.PrimaryDecision)
				require.Equal(t, "accepted", *stored.PrimaryDecision)
			} else {
				require.NotNil(t, stored.PrimaryDecision)
				require.Equal(t, "rejected", *stored.PrimaryDecision)
				require.NotNil(t, stored.PrimaryRejectCode)
			}
			if tc.includesSecond {
				require.NotNil(t, stored.SecondDocDecision)
				require.Equal(t, tc.secondDecision, *stored.SecondDocDecision)
			}

			// Media registry purge/keep rules.
			var remaining int64
			require.NoError(t, db.Model(&models.MediaAsset{}).Where("id IN ?", assetKeys).Count(&remaining).Error)
			expectedRemaining := int64(0)
			if tc.includesSecond && tc.secondDecision == "retained" {
				expectedRemaining = 1
				require.NoError(t, db.Model(&models.MediaAsset{}).Where("id = ?", otherAssetID).Count(&remaining).Error)
				require.Equal(t, int64(1), remaining, "retained second-doc photo asset must be kept")
				require.NoError(t, db.Model(&models.MediaAsset{}).Where("id IN ?", []string{frontAsset.ID, backAsset.ID, faceAsset.ID}).Count(&remaining).Error)
				require.Equal(t, int64(0), remaining)
			} else {
				require.Equal(t, expectedRemaining, remaining, "media purged except retained case")
			}

			// Audit + notifications.
			var audits []models.AuditLog
			require.NoError(t, db.Where("resource_id = ? AND action IN ?", u.ID, []string{"face_review_approve", "face_review_reject"}).Find(&audits).Error)
			require.NotEmpty(t, audits)
			require.Equal(t, tc.wantAction, audits[0].Action)
			require.NotNil(t, audits[0].Details)
			require.Contains(t, *audits[0].Details, `"includes_second_doc"`)
			require.Contains(t, *audits[0].Details, `"primary_decision"`)
			var notifCount int64
			require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", u.ID, "id_verify").Count(&notifCount).Error)
			require.Equal(t, int64(tc.wantNotifs), notifCount)

			// Single-use CAS: reusing the same token fails 409/40904 with zero writes.
			if tc.name == "accept_accept" {
				again := postReview3876(t, router, batch.ID, payload)
				require.Equal(t, http.StatusConflict, again.Code)
				var errResp struct {
					Code int `json:"code"`
				}
				require.NoError(t, json.Unmarshal(again.Body.Bytes(), &errResp))
				require.Equal(t, 40904, errResp.Code)
				var check models.FaceCaptureBatch
				require.NoError(t, db.Where("id = ?", batch.ID).First(&check).Error)
				require.Equal(t, "approved", check.Status)
			}
		})
	}
	tlog3876(t, "R3_ROW_DECISION_MATRIX_OK", true)
	tlog3876(t, "R3_REJECT_PURGE_KEEP_RULES_OK", true)
	tlog3876(t, "R3_MERGED_AUDIT_DIALOG", true)
	tlog3876(t, "R3_REVIEW_TESTS_PASS", true)
}

func Test_zzzzz3876ReviewTokenCAS(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	operator := uuid.NewString()
	router := reviewRouter3876(t, operator)

	createPending := func(name string, includes bool) (testUser3876, models.FaceCaptureBatch) {
		u := seedUser3876(t, db, func(u *models.User) {
			completeIdentityInfo3876(u)
			u.IdPhotoFront = strPtr3876("front-" + name + ".jpg")
			u.IdPhotoBack = strPtr3876("back-" + name + ".jpg")
			if includes {
				u.IdPhotoOther = strPtr3876("other-" + name + ".jpg")
				u.IdPhotoOtherType = strPtr3876("student")
			}
		})
		b := seedBatch3876(t, db, u.ID, "registration", "pending", func(b *models.FaceCaptureBatch) {
			b.IncludesSecondDoc = includes
		})
		return u, b
	}

	t.Run("stale_concurrent_open", func(t *testing.T) {
		u, batch := createPending("stale", false)
		oldToken, _ := openReview3876(t, router, batch.ID)
		newToken, _ := openReview3876(t, router, batch.ID)
		require.NotEqual(t, oldToken, newToken)

		oldPayload := map[string]interface{}{
			"session_token": oldToken, "name_matches_id_card": true,
			"primary": map[string]interface{}{"decision": "accepted"},
		}
		w := postReview3876(t, router, batch.ID, oldPayload)
		require.Equal(t, http.StatusConflict, w.Code, w.Body.String())
		var errResp struct {
			Code int                    `json:"code"`
			Data map[string]interface{} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &errResp))
		require.Equal(t, 40904, errResp.Code)
		require.Equal(t, "证件材料已变化或审核会话已被其他窗口接管，请刷新后重试", mustDecodeMessage3876(t, w.Body.Bytes()))

		var checkBatch models.FaceCaptureBatch
		require.NoError(t, db.Where("id = ?", batch.ID).First(&checkBatch).Error)
		require.Equal(t, "pending", checkBatch.Status, "stale token must not write")
		require.Nil(t, checkBatch.PrimaryDecision)
		checkUser := reloadUser3876(t, db, u.ID)
		require.False(t, checkUser.FaceVerified)
		var audits int64
		require.NoError(t, db.Model(&models.AuditLog{}).Where("resource_id = ? AND action LIKE ?", u.ID, "face_review_%").Count(&audits).Error)
		require.Equal(t, int64(0), audits)
		var notifs int64
		require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", u.ID, "id_verify").Count(&notifs).Error)
		require.Equal(t, int64(0), notifs)
		tlog3876(t, "R3_CONCURRENT_OPEN_OLD_FAIL", true)
		tlog3876(t, "R3_STALE_TOKEN_ZERO_WRITE", true)

		// Newer token still works and clears token on success.
		newPayload := map[string]interface{}{
			"session_token": newToken, "name_matches_id_card": true,
			"primary": map[string]interface{}{"decision": "accepted"},
		}
		w2 := postReview3876(t, router, batch.ID, newPayload)
		require.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
		require.NoError(t, db.Where("id = ?", batch.ID).First(&checkBatch).Error)
		require.Equal(t, "approved", checkBatch.Status)
		require.Nil(t, checkBatch.ReviewSessionTokenHash)
		tlog3876(t, "R3_TOKEN_CAS_ROWS1", true)
		tlog3876(t, "R3_TOKEN_CLEARED_ON_SUCCESS", true)
	})

	t.Run("expired_token", func(t *testing.T) {
		u, batch := createPending("expired", false)
		token, _ := openReview3876(t, router, batch.ID)
		require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("id = ?", batch.ID).
			Update("review_session_expires_at", time.Now().Add(-time.Minute)).Error)
		payload := map[string]interface{}{
			"session_token": token, "name_matches_id_card": true,
			"primary": map[string]interface{}{"decision": "accepted"},
		}
		w := postReview3876(t, router, batch.ID, payload)
		require.Equal(t, http.StatusConflict, w.Code, w.Body.String())
		var errResp struct {
			Code int `json:"code"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &errResp))
		require.Equal(t, 40904, errResp.Code)
		checkBatch := models.FaceCaptureBatch{}
		require.NoError(t, db.Where("id = ?", batch.ID).First(&checkBatch).Error)
		require.Equal(t, "pending", checkBatch.Status)
		require.Nil(t, checkBatch.PrimaryDecision)
		require.False(t, reloadUser3876(t, db, u.ID).FaceVerified)
		tlog3876(t, "R3_TOKEN_EXPIRED_FAIL", true)
	})

	t.Run("delete_during_review", func(t *testing.T) {
		u, batch := createPending("delete", true)
		token, _ := openReview3876(t, router, batch.ID)
		userRouter := identityUserRouter3876(t, u.IAMSub)
		delReq := httptest.NewRequest(http.MethodDelete, "/user/id-photo?side=other", nil)
		delW := httptest.NewRecorder()
		userRouter.ServeHTTP(delW, delReq)
		require.Equal(t, http.StatusOK, delW.Code, delW.Body.String())

		checkBatch := models.FaceCaptureBatch{}
		require.NoError(t, db.Where("id = ?", batch.ID).First(&checkBatch).Error)
		require.Equal(t, "pending", checkBatch.Status, "deleting second doc downgrades merged session")
		require.False(t, checkBatch.IncludesSecondDoc)
		require.Nil(t, checkBatch.ReviewSessionTokenHash)
		updatedUser := reloadUser3876(t, db, u.ID)
		require.Nil(t, updatedUser.IdPhotoOtherType, "deleting second doc clears type")

		// Old window confirm must fail (token invalidated by delete).
		oldPayload := map[string]interface{}{
			"session_token": token, "name_matches_id_card": true,
			"primary": map[string]interface{}{"decision": "accepted"},
		}
		w := postReview3876(t, router, batch.ID, oldPayload)
		require.Equal(t, http.StatusConflict, w.Code, w.Body.String())
		require.Equal(t, 40904, mustDecodeCode3876(t, w.Body.Bytes()))

		// Refresh: open returns primary-only session and succeeds.
		freshToken, openData := openReview3876(t, router, batch.ID)
		require.Equal(t, false, openData["includes_second_doc"])
		require.Equal(t, "身份证", openData["review_target"])
		freshPayload := map[string]interface{}{
			"session_token": freshToken, "name_matches_id_card": true,
			"primary": map[string]interface{}{"decision": "accepted"},
		}
		w2 := postReview3876(t, router, batch.ID, freshPayload)
		require.Equal(t, http.StatusOK, w2.Code, w2.Body.String())
		require.True(t, reloadUser3876(t, db, u.ID).FaceVerified)
		tlog3876(t, "R3_DELETE_DURING_REVIEW_FAIL", true)
	})
}

func mustDecodeCode3876(t *testing.T, body []byte) int {
	t.Helper()
	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(body, &resp))
	return resp.Code
}

func mustDecodeMessage3876(t *testing.T, body []byte) string {
	t.Helper()
	var resp struct {
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(body, &resp))
	return resp.Message
}

type routerInterface3876 interface {
	ServeHTTP(http.ResponseWriter, *http.Request)
}

var _ = context.Background
var _ = middleware.GetUserID
