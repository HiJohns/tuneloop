package handlers

// #3825: 第二证件审核前置门禁 —— 第一证件（身份证正/反 + 实名核身）审核通过
// （deriveIdVerifyStatus == verified）前禁止审核 second_doc；队列输出
// first_doc_approved / id_front_photo；越序 approve/reject 返回 409/40902 且零副作用。

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

func strPtr3825(s string) *string { return &s }

func boolToken3825(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

func seedUser3825(t *testing.T, db *gorm.DB, status string, withOther bool) (models.User, models.FaceCaptureBatch) {
	t.Helper()
	uid := uuid.NewString()
	user := models.User{
		ID: uid, IAMSub: uid, TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "gate3825-" + uid[:8], Status: "active", Name: "门禁测试-" + status,
	}
	front := "/uploads/media/id_photos/3825_" + status + "_front.jpg"
	back := "/uploads/media/id_photos/3825_" + status + "_back.jpg"
	other := "/uploads/media/id_photos/3825_" + status + "_other.jpg"
	switch status {
	case "none":
		// 未上传身份证照：无 front/back/face_verified。
	case "uploaded":
		user.IdPhotoFront = strPtr3825(front)
		user.IdPhotoBack = strPtr3825(back)
	case "pending_review":
		user.IdPhotoFront = strPtr3825(front)
		user.IdPhotoBack = strPtr3825(back)
	case "rejected":
		user.IdPhotoFront = strPtr3825(front)
		user.IdPhotoBack = strPtr3825(back)
	case "verified":
		user.IdPhotoFront = strPtr3825(front)
		user.IdPhotoBack = strPtr3825(back)
		user.FaceVerified = true
	}
	if withOther {
		user.IdPhotoOther = strPtr3825(other)
		user.IdPhotoOtherType = strPtr3825("student")
	}
	require.NoError(t, db.Create(&user).Error)

	now := time.Now()
	switch status {
	case "pending_review":
		require.NoError(t, db.Create(&models.FaceCaptureBatch{
			ID: uuid.NewString(), UserID: user.ID, Kind: "registration", Status: "pending",
			SubmittedAt: now.Add(-2 * time.Minute), CreatedAt: now.Add(-2 * time.Minute),
		}).Error)
	case "rejected":
		reason := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"
		require.NoError(t, db.Create(&models.FaceCaptureBatch{
			ID: uuid.NewString(), UserID: user.ID, Kind: "registration", Status: "rejected",
			RejectReason: &reason,
			SubmittedAt:  now.Add(-2 * time.Minute), CreatedAt: now.Add(-2 * time.Minute),
		}).Error)
	}
	batch := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: user.ID, Kind: "second_doc", Status: "pending",
		SubmittedAt: now, CreatedAt: now,
	}
	require.NoError(t, db.Create(&batch).Error)
	return user, batch
}

func TestSecondDocFirstDocGate3825(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	suspendPendingUniqueIndex3876(t, db)
	operatorID := uuid.NewString()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, operatorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &FaceReviewHandler{}
	router.GET("/api/admin/face-review/queue", h.Queue)
	router.POST("/api/admin/face-review/:batchId/open", h.OpenSession)
	router.POST("/api/admin/face-review/:batchId", h.Review)

	statuses := []string{"none", "uploaded", "pending_review", "rejected", "verified"}
	fixtures := map[string]struct {
		user  models.User
		batch models.FaceCaptureBatch
	}{}
	order := make([]string, 0, len(statuses))
	for _, status := range statuses {
		user, batch := seedUser3825(t, db, status, true)
		fixtures[status] = struct {
			user  models.User
			batch models.FaceCaptureBatch
		}{user: user, batch: batch}
		order = append(order, status)
	}

	callQueueAny := func(userID string) map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/api/admin/face-review/queue?page_size=50&user_id="+userID, nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Code int `json:"code"`
			Data struct {
				List []map[string]interface{} `json:"list"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		for _, item := range resp.Data.List {
			if item["user_id"] == userID {
				return item
			}
		}
		t.Fatalf("queue item not found for user %s", userID)
		return nil
	}
	callQueue := func(userID string) map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/api/admin/face-review/queue?page_size=50&user_id="+userID, nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Code int `json:"code"`
			Data struct {
				List []map[string]interface{} `json:"list"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		require.Equal(t, 20000, resp.Code)
		for _, item := range resp.Data.List {
			if item["user_id"] == userID && item["kind"] == "second_doc" {
				return item
			}
		}
		t.Fatalf("second_doc queue item not found for user %s", userID)
		return nil
	}

	queueFalse := map[string]bool{}
	queueTrueVerified := false
	frontPhotoOK := true
	itemVerified := callQueue(fixtures["verified"].user.ID)
	if v, ok := itemVerified["first_doc_approved"].(bool); ok && v {
		queueTrueVerified = true
	}
	frontURL, _ := itemVerified["id_front_photo"].(string)
	frontPhotoOK = strings.Contains(frontURL, "3825_verified_front.jpg") &&
		!strings.Contains(frontURL, "3825_verified_back.jpg") &&
		!strings.Contains(frontURL, "3825_verified_other.jpg")
	for _, status := range []string{"none", "uploaded", "pending_review", "rejected"} {
		item := callQueue(fixtures[status].user.ID)
		v, ok := item["first_doc_approved"].(bool)
		queueFalse[status] = ok && !v
		if status == "none" {
			if _, has := item["id_front_photo"]; has {
				frontPhotoOK = false
			}
		} else {
			url, _ := item["id_front_photo"].(string)
			if !strings.Contains(url, "3825_"+status+"_front.jpg") ||
				strings.Contains(url, "3825_"+status+"_back.jpg") ||
				strings.Contains(url, "3825_"+status+"_other.jpg") {
				frontPhotoOK = false
			}
		}
	}

	postReview := func(batchID string, body map[string]interface{}) *httptest.ResponseRecorder {
		return postReviewCompat3876(t, router, batchID, body)
	}
	postReviewMerged := func(batchID string, body map[string]interface{}) *httptest.ResponseRecorder {
		openReq := httptest.NewRequest(http.MethodPost, "/api/admin/face-review/"+batchID+"/open", nil)
		openW := httptest.NewRecorder()
		router.ServeHTTP(openW, openReq)
		if openW.Code != http.StatusOK {
			return openW
		}
		var openResp struct {
			Code int `json:"code"`
			Data struct {
				SessionToken string `json:"session_token"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(openW.Body.Bytes(), &openResp))
		payload := map[string]interface{}{
			"session_token":        openResp.Data.SessionToken,
			"name_matches_id_card": body["name_matches_id_card"],
			"primary":              map[string]interface{}{"decision": "accepted"},
			"second_doc":           map[string]interface{}{"decision": "accepted"},
		}
		raw, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPost, "/api/admin/face-review/"+batchID, strings.NewReader(string(raw)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}
	responseCode := func(w *httptest.ResponseRecorder) int {
		var resp struct {
			Code int `json:"code"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
			return 0
		}
		return resp.Code
	}
	reasonsOK := func(w *httptest.ResponseRecorder) bool {
		var resp struct {
			Data struct {
				Reasons []string `json:"reasons"`
			} `json:"data"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
			return false
		}
		for _, r := range resp.Data.Reasons {
			if r == "first_doc_not_approved" {
				return true
			}
		}
		return false
	}

	approveBlocked := true
	rejectBlocked := true
	code40902 := true
	batchPending := true
	noSideEffect := true

	for _, status := range []string{"none", "uploaded", "pending_review", "rejected"} {
		fx := fixtures[status]
		before := fx.user

		wApprove := postReview(fx.batch.ID, map[string]interface{}{"action": "approve"})
		if wApprove.Code != http.StatusConflict || !reasonsOK(wApprove) {
			approveBlocked = false
		}
		if responseCode(wApprove) != 40902 {
			code40902 = false
		}
		wReject := postReview(fx.batch.ID, map[string]interface{}{
			"action": "reject", "reject_code": "id_photo_unclear",
		})
		if wReject.Code != http.StatusConflict || !reasonsOK(wReject) {
			rejectBlocked = false
		}
		if responseCode(wReject) != 40902 {
			code40902 = false
		}

		var batchAfter models.FaceCaptureBatch
		require.NoError(t, db.First(&batchAfter, "id = ?", fx.batch.ID).Error)
		if batchAfter.Status != "pending" {
			batchPending = false
		}
		var auditCount, notifCount int64
		require.NoError(t, db.Model(&models.AuditLog{}).
			Where("resource_id = ? AND action IN ?", fx.user.ID, []string{"face_review_approve", "face_review_reject"}).
			Count(&auditCount).Error)
		require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ?", fx.user.ID).Count(&notifCount).Error)
		var userAfter models.User
		require.NoError(t, db.First(&userAfter, "id = ?", fx.user.ID).Error)
		if auditCount != 0 || notifCount != 0 ||
			userAfter.IdPhotoOtherVerified != before.IdPhotoOtherVerified ||
			userAfter.FaceVerified != before.FaceVerified {
			noSideEffect = false
		}
	}

	// verified 用户：approve 成功且不改动 face_verified。
	verified := fixtures["verified"]
	w := postReview(verified.batch.ID, map[string]interface{}{"action": "approve"})
	verifiedApproveOK := w.Code == http.StatusOK
	var verifiedUser models.User
	require.NoError(t, db.First(&verifiedUser, "id = ?", verified.user.ID).Error)
	verifiedApproveOK = verifiedApproveOK && verifiedUser.IdPhotoOtherVerified && verifiedUser.FaceVerified
	var approvedBatch models.FaceCaptureBatch
	require.NoError(t, db.First(&approvedBatch, "id = ?", verified.batch.ID).Error)
	verifiedApproveOK = verifiedApproveOK && approvedBatch.Status == "approved"

	// verified 用户重新上传第二证件后新 pending second_doc：reject 仍按既有语义成功。
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", verified.user.ID).Updates(map[string]interface{}{
		"id_photo_other":      "/uploads/media/id_photos/3825_verified_other_retry.jpg",
		"id_photo_other_type": "student",
	}).Error)
	secondPending := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: verified.user.ID, Kind: "second_doc", Status: "pending",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&secondPending).Error)
	w = postReview(secondPending.ID, map[string]interface{}{
		"action": "reject", "reject_code": "id_photo_unclear",
	})
	verifiedRejectOK := w.Code == http.StatusOK
	var rejectedBatch models.FaceCaptureBatch
	require.NoError(t, db.First(&rejectedBatch, "id = ?", secondPending.ID).Error)
	verifiedRejectOK = verifiedRejectOK && rejectedBatch.Status == "rejected"

	// #3876: merged session — includes_second_doc primary approval covers both
	// documents in one confirmation and purges all inspected media.
	comboID := uuid.NewString()[:8]
	comboFront := "id_photos/3825_combo_front_" + comboID + ".jpg"
	comboBack := "id_photos/3825_combo_back_" + comboID + ".jpg"
	comboOther := "id_photos/3825_combo_other_" + comboID + ".jpg"
	comboUser := seedUserPurge3827(t, db, comboFront, comboBack, comboOther, "student")
	comboRegBatch := seedBatchPurge3827(t, db, comboUser.ID, "registration")
	comboSelfie := "face_captures/" + comboUser.ID + "/" + comboRegBatch.ID + "/selfie.jpg"
	writeMediaFile3827(t, comboFront, "combo-front")
	writeMediaFile3827(t, comboBack, "combo-back")
	writeMediaFile3827(t, comboOther, "combo-other")
	writeMediaFile3827(t, comboSelfie, "combo-selfie")
	seedAssetPurge3827(t, db, comboFront, "id_photo", comboUser.ID, "image", 10, "sha-combo-front")
	seedAssetPurge3827(t, db, comboBack, "id_photo", comboUser.ID, "image", 9, "")
	seedAssetPurge3827(t, db, comboOther, "id_photo", comboUser.ID, "image", 10, "")
	seedAssetPurge3827(t, db, comboSelfie, "face_capture", comboRegBatch.ID, "image", 12, "")
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).Where("id = ?", comboRegBatch.ID).
		Update("includes_second_doc", true).Error)
	comboQueueItem := callQueueAny(comboUser.ID)
	comboQueueTarget, _ := comboQueueItem["review_target"].(string)
	comboQueueIncludes, _ := comboQueueItem["includes_second_doc"].(bool)
	comboQueueFrontOK := comboQueueIncludes && strings.Contains(comboQueueTarget, "身份证") &&
		strings.Contains(comboQueueTarget, "学生证")

	wComboPrimary := postReviewMerged(comboRegBatch.ID, map[string]interface{}{
		"action": "approve", "name_matches_id_card": true,
	})
	var comboAfterPrimary models.User
	require.NoError(t, db.First(&comboAfterPrimary, "id = ?", comboUser.ID).Error)
	var comboRegAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&comboRegAfter, "id = ?", comboRegBatch.ID).Error)
	comboPrimaryOK := wComboPrimary.Code == http.StatusOK && comboRegAfter.Status == "approved" &&
		comboAfterPrimary.FaceVerified && comboAfterPrimary.IdPhotoOtherVerified
	var comboFrontAssetCount, comboBackAssetCount, comboOtherAssetCount, comboSelfieAssetCount int64
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key = ?", comboFront).Count(&comboFrontAssetCount).Error)
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key = ?", comboBack).Count(&comboBackAssetCount).Error)
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key = ?", comboOther).Count(&comboOtherAssetCount).Error)
	require.NoError(t, db.Model(&models.MediaAsset{}).Where("storage_key = ?", comboSelfie).Count(&comboSelfieAssetCount).Error)
	comboFrontRetained := ptrVal3827(comboAfterPrimary.IdPhotoFront) == comboFront &&
		!fileMissing3827(comboFront) && comboFrontAssetCount == 1
	comboBackRetained := ptrVal3827(comboAfterPrimary.IdPhotoBack) == comboBack &&
		!fileMissing3827(comboBack) && comboBackAssetCount == 1 &&
		fileMissing3827(comboSelfie) && comboSelfieAssetCount == 0
	comboSecondOK := ptrVal3827(comboAfterPrimary.IdPhotoOther) == comboOther &&
		!fileMissing3827(comboOther) && comboOtherAssetCount == 1

	// #3876: deleting second doc clears type as well.
	delID := uuid.NewString()[:8]
	delFront := "id_photos/3825_del_front_" + delID + ".jpg"
	delOther := "id_photos/3825_del_other_" + delID + ".jpg"
	delUser := seedUserPurge3827(t, db, delFront, "", delOther, "work")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", delUser.ID).Update("face_verified", true).Error)
	delBatch := seedBatchPurge3827(t, db, delUser.ID, "second_doc")
	writeMediaFile3827(t, delFront, "del-front")
	writeMediaFile3827(t, delOther, "del-other")
	seedAssetPurge3827(t, db, delFront, "id_photo", delUser.ID, "image", 9, "")
	seedAssetPurge3827(t, db, delOther, "id_photo", delUser.ID, "image", 9, "")

	userRouter := gin.New()
	userRouter.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, delUser.IAMSub)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	userRouter.DELETE("/api/user/id-photo", (&UserOnboardingHandler{}).DeleteIdPhoto)
	wDel := httptest.NewRecorder()
	delReq := httptest.NewRequest(http.MethodDelete, "/api/user/id-photo?side=other", nil)
	userRouter.ServeHTTP(wDel, delReq)
	var delUserAfter models.User
	require.NoError(t, db.First(&delUserAfter, "id = ?", delUser.ID).Error)
	var delBatchAfter models.FaceCaptureBatch
	require.NoError(t, db.First(&delBatchAfter, "id = ?", delBatch.ID).Error)
	var delFrontAsset models.MediaAsset
	delFrontAssetFound := db.Where("storage_key = ?", delFront).First(&delFrontAsset).Error == nil
	comboDeleteOK := wDel.Code == http.StatusOK &&
		ptrVal3827(delUserAfter.IdPhotoFront) == delFront &&
		!fileMissing3827(delFront) && delFrontAssetFound &&
		(delUserAfter.IdPhotoOther == nil || *delUserAfter.IdPhotoOther == "") &&
		!delUserAfter.IdPhotoOtherVerified && delUserAfter.IdPhotoOtherType == nil &&
		delBatchAfter.Status == "rejected" &&
		!fileMissing3827(delOther)

	// #3825 D18: 存量 pending second_doc 已被 #3827 清理正面（id_photo_front 为空）：
	// 队列省略 id_front_photo、first_doc_approved=true，且仍可审核（占位不阻塞）。
	legID := uuid.NewString()[:8]
	legOther := "id_photos/3825_legacy_other_" + legID + ".jpg"
	legUser := seedUserPurge3827(t, db, "", "", legOther, "teacher")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", legUser.ID).Update("face_verified", true).Error)
	legBatch := seedBatchPurge3827(t, db, legUser.ID, "second_doc")
	writeMediaFile3827(t, legOther, "legacy-other")
	seedAssetPurge3827(t, db, legOther, "id_photo", legUser.ID, "image", 9, "")
	legQueueItem := callQueue(legUser.ID)
	legApproved, _ := legQueueItem["first_doc_approved"].(bool)
	_, legHasFront := legQueueItem["id_front_photo"]
	wLeg := postReview(legBatch.ID, map[string]interface{}{"action": "approve"})
	legacyNoFrontOK := legApproved && !legHasFront && wLeg.Code == http.StatusOK

	t.Logf("R1_QUEUE_FALSE_NONE=%d", boolToken3825(queueFalse["none"]))
	t.Logf("R1_QUEUE_FALSE_UPLOADED=%d", boolToken3825(queueFalse["uploaded"]))
	t.Logf("R1_QUEUE_FALSE_PENDING=%d", boolToken3825(queueFalse["pending_review"]))
	t.Logf("R1_QUEUE_FALSE_REJECTED=%d", boolToken3825(queueFalse["rejected"]))
	t.Logf("R1_QUEUE_TRUE_VERIFIED=%d", boolToken3825(queueTrueVerified))
	t.Logf("R1_QUEUE_FRONT_PHOTO_OK=%d", boolToken3825(frontPhotoOK))
	t.Logf("R1_REVIEW_APPROVE_BLOCKED_409=%d", boolToken3825(approveBlocked))
	t.Logf("R1_REVIEW_REJECT_BLOCKED_409=%d", boolToken3825(rejectBlocked))
	t.Logf("R1_BLOCK_CODE_40902=%d", boolToken3825(code40902))
	t.Logf("R1_BLOCK_BATCH_PENDING=%d", boolToken3825(batchPending))
	t.Logf("R1_BLOCK_NO_SIDE_EFFECT=%d", boolToken3825(noSideEffect))
	t.Logf("R1_VERIFIED_APPROVE_OK=%d", boolToken3825(verifiedApproveOK))
	t.Logf("R1_VERIFIED_REJECT_OK=%d", boolToken3825(verifiedRejectOK))
	t.Logf("R1_COMBO_PRIMARY_APPROVE_OK=%d", boolToken3825(comboPrimaryOK))
	t.Logf("R1_COMBO_FRONT_RETAINED=%d", boolToken3825(comboFrontRetained))
	t.Logf("R1_COMBO_BACK_RETAINED_SELFIE_PURGED=%d", boolToken3825(comboBackRetained))
	t.Logf("R1_COMBO_QUEUE_FRONT_URL=%d", boolToken3825(comboQueueFrontOK))
	t.Logf("R1_COMBO_SECOND_APPROVE_OK=%d", boolToken3825(comboSecondOK))
	t.Logf("R1_COMBO_DELETE_SECOND_KEEPS_FRONT=%d", boolToken3825(comboDeleteOK))
	var delArchive models.IdentityMediaArchive
	delArchiveOK := db.Where("user_id = ? AND side = ? AND reason = ?", delUser.ID, "other", "id_photo_other_deleted").
		First(&delArchive).Error == nil
	require.True(t, delArchiveOK, "delete second doc archives old other photo")
	t.Logf("R1_LEGACY_NO_FRONT_OMITTED=%d", boolToken3825(legacyNoFrontOK))
	t.Logf("R1_TESTS_RAN=1")

	require.True(t, comboPrimaryOK, "真实组合路径：第一证件 approve 成功且 second_doc 保持 pending")
	require.True(t, comboFrontRetained, "2027-01-03 口径：合并 approve 后保留身份证正面列/文件/登记")
	require.True(t, comboBackRetained, "2027-01-03 口径：合并 approve 后保留反面，仅清理自拍")
	require.True(t, comboQueueFrontOK, "真实合并会话：队列返回合并认证对象标签")
	require.True(t, comboSecondOK, "2027-01-03 口径：第二证件随合并 approve 通过并保留第二证件照")
	require.True(t, comboDeleteOK, "删除第二证件清当前列/类型、归档旧照并取消 pending，保留正面")
	require.True(t, legacyNoFrontOK, "存量无正面 pending 省略 id_front_photo 且仍可审核")

	require.True(t, queueFalse["none"], "none 状态第一证件未通过")
	require.True(t, queueFalse["uploaded"], "uploaded 状态第一证件未通过")
	require.True(t, queueFalse["pending_review"], "pending_review 状态第一证件未通过")
	require.True(t, queueFalse["rejected"], "rejected 状态第一证件未通过")
	require.True(t, queueTrueVerified, "verified 状态 first_doc_approved=true")
	require.True(t, frontPhotoOK, "second_doc 仅返回身份证正面解析 URL（不含反面/其他）")
	require.True(t, approveBlocked, "未通过态 second_doc approve 必须 409")
	require.True(t, rejectBlocked, "未通过态 second_doc reject 必须 409")
	require.True(t, code40902, "门禁响应码必须 40902")
	require.True(t, batchPending, "门禁拒绝后 second_doc 批次保持 pending")
	require.True(t, noSideEffect, "门禁拒绝必须零审计/零通知/零用户态变更")
	require.True(t, verifiedApproveOK, "verified 后 second_doc approve 成功且保持 face_verified")
	require.True(t, verifiedRejectOK, "verified 后 second_doc reject 成功")
}
