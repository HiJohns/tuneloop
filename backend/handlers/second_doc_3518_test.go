package handlers

// #3518: 第二证件复审队列附带最近核身批次素材、审核快照留痕，
// /users/me 第二证件状态/原因派生，以及驳回后重新提交行为。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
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

func TestFaceReviewSecondDoc3518(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	iamSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/api/v1/auth/token" {
			_, _ = w.Write([]byte(`{"access_token":"t3518","expires_in":3600}`))
			return
		}
		_, _ = w.Write([]byte(`{}`))
	}))
	defer iamSrv.Close()
	services.SetIAMInternalURLForTesting(iamSrv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	frontKey := "/uploads/media/id_photos/3518_front.jpg"
	backKey := "/uploads/media/id_photos/3518_back.jpg"
	otherKey := "/uploads/media/id_photos/3518_other.jpg"
	imageKey := "face_captures/3518/u1/new/selfie.jpg"
	videoKey := "face_captures/3518/u1/new/selfie.mp4"

	user := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "sd3518-" + uuid.NewString()[:6], Status: "active", Name: "张三",
		IdPhotoFront: &frontKey, IdPhotoBack: &backKey, IdPhotoOther: &otherKey,
		IdPhotoOtherType: strPtr("student"), FaceVerified: true,
	}
	require.NoError(t, db.Create(&user).Error)

	oldReg := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: user.ID, Status: "approved", Kind: "registration",
		SubmittedAt: time.Now().Add(-2 * time.Hour), CreatedAt: time.Now().Add(-2 * time.Hour),
	}
	newReg := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: user.ID, Status: "approved", Kind: "registration",
		SubmittedAt: time.Now().Add(-1 * time.Hour), CreatedAt: time.Now().Add(-1 * time.Hour),
	}
	secondDoc := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: user.ID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&oldReg).Error)
	require.NoError(t, db.Create(&newReg).Error)
	require.NoError(t, db.Create(&secondDoc).Error)
	require.NoError(t, db.Create(&models.MediaAsset{
		ID: uuid.NewString(), StorageKey: imageKey, SourceType: "face_capture", SourceID: newReg.ID,
		FileType: "image", CreatedAt: time.Now(),
	}).Error)
	require.NoError(t, db.Create(&models.MediaAsset{
		ID: uuid.NewString(), StorageKey: videoKey, SourceType: "face_capture", SourceID: newReg.ID,
		FileType: "video", CreatedAt: time.Now(),
	}).Error)

	// Second user: pending second_doc only, no registration batch.
	otherKey2 := "/uploads/media/id_photos/3518_other2.jpg"
	user2 := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "sd3518-" + uuid.NewString()[:6], Status: "active", Name: "李四",
		IdPhotoOther: &otherKey2,
	}
	require.NoError(t, db.Create(&user2).Error)
	secondDoc2 := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: user2.ID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&secondDoc2).Error)

	router := faceReviewRouter(t, uuid.NewString())
	callQueue := func(userID string) []map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/admin/face-review/queue?user_id="+userID, nil)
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
		return resp.Data.List
	}

	list1 := callQueue(user.ID)
	require.Len(t, list1, 1)
	item1 := list1[0]
	require.Equal(t, secondDoc.ID, item1["batch_id"])
	captureRaw, ok := item1["latest_face_capture"]
	require.True(t, ok, "second_doc item must carry latest_face_capture")
	capture, ok := captureRaw.(map[string]interface{})
	require.True(t, ok)
	latestBatchOK := capture["batch_id"] == newReg.ID
	latestSourceTimeOK := capture["submitted_at"] == newReg.SubmittedAt.Format(time.RFC3339)
	urlsRaw, _ := capture["selfie_urls"].([]interface{})
	urls := make([]string, 0, len(urlsRaw))
	for _, u := range urlsRaw {
		if s, ok := u.(string); ok {
			urls = append(urls, s)
		}
	}
	photoOK, videoOK := false, false
	for _, u := range urls {
		if strings.Contains(u, imageKey) {
			photoOK = true
		}
		if strings.Contains(u, videoKey) {
			videoOK = true
		}
	}
	firstDocApproved1, _ := item1["first_doc_approved"].(bool)
	frontPhoto1, _ := item1["id_front_photo"].(string)
	queueFirstDocOK := firstDocApproved1 &&
		strings.Contains(frontPhoto1, "3518_front.jpg") &&
		!strings.Contains(frontPhoto1, "3518_back.jpg") &&
		!strings.Contains(frontPhoto1, "3518_other.jpg")
	photosRaw, _ := item1["id_photos"].([]interface{})
	idPhotosGrouped := len(photosRaw) == 1
	if idPhotosGrouped {
		only, _ := photosRaw[0].(string)
		idPhotosGrouped = strings.Contains(only, "3518_other.jpg") &&
			!strings.Contains(only, "3518_front.jpg") && !strings.Contains(only, "3518_back.jpg")
	}

	list2 := callQueue(user2.ID)
	require.Len(t, list2, 1)
	_, hasCapture := list2[0]["latest_face_capture"]
	noFaceOmitted := !hasCapture
	firstDocApproved2, _ := list2[0]["first_doc_approved"].(bool)
	_, hasFront2 := list2[0]["id_front_photo"]
	queueUser2NotApproved := !firstDocApproved2 && !hasFront2

	// Review approve second_doc → snapshot carries photo key + latest capture refs.
	w := postReviewCompat3876(t, router, secondDoc.ID, map[string]interface{}{"action": "approve"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var updated models.User
	require.NoError(t, db.Where("id = ?", user.ID).First(&updated).Error)
	faceVerifiedUnchanged := updated.FaceVerified

	var audit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_approve", user.ID).
		Order("created_at DESC").First(&audit).Error)
	require.NotNil(t, audit.Details)
	var snapshot map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &snapshot))
	rawSnapshot := *audit.Details
	// #3827 翻转：新快照不再写原始 key，仅保留 media_purge 摘要。
	_, hasOldPhotoKey := snapshot["second_doc_photo"]
	_, hasOldFaceKeys := snapshot["latest_face_capture_media_keys"]
	noRawKeys := !strings.Contains(rawSnapshot, otherKey) &&
		!strings.Contains(rawSnapshot, imageKey) && !strings.Contains(rawSnapshot, videoKey)
	mediaPurge, _ := snapshot["media_purge"].(map[string]interface{})
	policyOK := mediaPurge != nil && mediaPurge["policy"] == "delete_face_capture_after_review" &&
		mediaPurge["grace_days"] == float64(0)
	refs := map[string]bool{}
	summaryOK := true
	if mediaList, ok := mediaPurge["media"].([]interface{}); ok {
		for _, entry := range mediaList {
			m, _ := entry.(map[string]interface{})
			ref, _ := m["key_ref"].(string)
			sha, _ := m["sha256"].(string)
			ft, _ := m["file_type"].(string)
			if ref == "" || sha == "" || ft == "" {
				summaryOK = false
				continue
			}
			if _, ok := m["key"]; ok {
				summaryOK = false
			}
			refs[ref] = true
		}
	} else {
		summaryOK = false
	}
	// 2027-01-03: second_doc approve purges face_capture only; ID photos retained.
	refsOK := refs[services.IdentityMediaPurgeKeyRef(imageKey)] &&
		refs[services.IdentityMediaPurgeKeyRef(videoKey)] &&
		!refs[services.IdentityMediaPurgeKeyRef(otherKey)]
	archiveSnap, _ := snapshot["media_archive"].(map[string]interface{})
	archiveList, _ := archiveSnap["media"].([]interface{})
	archiveEmpty := archiveSnap != nil && archiveSnap["policy"] == "archive_after_invalidation" && len(archiveList) == 0
	ctxField, _ := snapshot["latest_face_capture_media"].(map[string]interface{})
	_, hasRetained := ctxField["retained"]
	snapshotPhotoOK := noRawKeys && policyOK && summaryOK && refsOK && archiveEmpty &&
		!hasOldPhotoKey && !hasOldFaceKeys && !hasRetained
	snapshotFaceRefsOK := snapshot["latest_face_capture_batch_id"] == newReg.ID &&
		noRawKeys && snapshot["second_doc_type"] == "student"

	// Review reject second_doc also records snapshot refs.
	otherKey3 := "/uploads/media/id_photos/3518_other3.jpg"
	user3 := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "sd3518-" + uuid.NewString()[:6], Status: "active", Name: "王五",
		IdPhotoFront: &frontKey, IdPhotoBack: &backKey, IdPhotoOther: &otherKey3, FaceVerified: true,
	}
	require.NoError(t, db.Create(&user3).Error)
	secondDoc3 := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: user3.ID, Status: "pending", Kind: "second_doc",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}
	require.NoError(t, db.Create(&secondDoc3).Error)
	w = postReviewCompat3876(t, router, secondDoc3.ID, map[string]interface{}{
		"action": "reject", "reject_code": "other", "reason": "第二证件模糊",
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var rejectAudit models.AuditLog
	require.NoError(t, db.Where("action = ? AND resource_id = ?", "face_review_reject", user3.ID).
		Order("created_at DESC").First(&rejectAudit).Error)
	require.NotNil(t, rejectAudit.Details)
	var rejectSnapshot map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*rejectAudit.Details), &rejectSnapshot))
	_, rejectHasType := rejectSnapshot["second_doc_type"]
	_, rejectHasOldPhoto := rejectSnapshot["second_doc_photo"]
	rejectMedia, _ := rejectSnapshot["media_purge"].(map[string]interface{})
	rejectPurgeHasIDPhoto := false
	if list, ok := rejectMedia["media"].([]interface{}); ok {
		for _, entry := range list {
			m, _ := entry.(map[string]interface{})
			if m["key_ref"] == services.IdentityMediaPurgeKeyRef(otherKey3) {
				rejectPurgeHasIDPhoto = true
			}
		}
	}
	rejectArchive, _ := rejectSnapshot["media_archive"].(map[string]interface{})
	rejectArchiveHasRef := false
	if list, ok := rejectArchive["media"].([]interface{}); ok {
		for _, entry := range list {
			m, _ := entry.(map[string]interface{})
			if m["key_ref"] == services.IdentityMediaPurgeKeyRef(otherKey3) &&
				m["side"] == "other" && m["reason"] == nil {
				rejectArchiveHasRef = true
			}
		}
	}
	// media_archive summaries do not carry a reason field; verify key_ref + side + expires_at.
	if list, ok := rejectArchive["media"].([]interface{}); ok {
		for _, entry := range list {
			m, _ := entry.(map[string]interface{})
			if m["key_ref"] == services.IdentityMediaPurgeKeyRef(otherKey3) && m["side"] == "other" {
				if exp, _ := m["expires_at"].(string); exp != "" {
					rejectArchiveHasRef = true
				}
			}
		}
	}
	rejectSnapshotOK := !rejectHasOldPhoto && !rejectPurgeHasIDPhoto && rejectArchiveHasRef &&
		rejectSnapshot["result"] == "rejected" && !rejectHasType &&
		!strings.Contains(*rejectAudit.Details, otherKey3)
	snapshotPhotoOK = snapshotPhotoOK && rejectSnapshotOK

	fmt.Printf("R1_QUEUE_FIRST_DOC_APPROVED=%d\n", boolToken3486(queueFirstDocOK))
	fmt.Printf("R1_QUEUE_USER2_NOT_APPROVED=%d\n", boolToken3486(queueUser2NotApproved))
	fmt.Printf("R1_LATEST_FACE_BATCH=%d\n", boolToken3486(latestBatchOK))
	fmt.Printf("R1_LATEST_SELFIE_PHOTO=%d\n", boolToken3486(photoOK))
	fmt.Printf("R1_LATEST_SELFIE_VIDEO=%d\n", boolToken3486(videoOK))
	fmt.Printf("R1_LATEST_SOURCE_TIME=%d\n", boolToken3486(latestSourceTimeOK))
	fmt.Printf("R1_NO_FACE_OMITTED=%d\n", boolToken3486(noFaceOmitted))
	fmt.Printf("R1_ID_PHOTOS_GROUPED=%d\n", boolToken3486(idPhotosGrouped))
	fmt.Printf("R1_SNAPSHOT_PHOTO_KEY=%d\n", boolToken3486(snapshotPhotoOK))
	fmt.Printf("R1_SNAPSHOT_FACE_REFS=%d\n", boolToken3486(snapshotFaceRefsOK))
	fmt.Printf("R1_FACE_VERIFIED_UNCHANGED=%d\n", boolToken3486(faceVerifiedUnchanged))

	require.True(t, queueFirstDocOK, "队列 second_doc 必须返回 first_doc_approved=true 与仅身份证正面 id_front_photo")
	require.True(t, queueUser2NotApproved, "未通过第一证件的队列条目 first_doc_approved=false 且无 id_front_photo")
	require.True(t, latestBatchOK, "latest_face_capture 必须指向最新 registration 批次")
	require.True(t, latestSourceTimeOK, "latest_face_capture 提交时间必须与批次一致")
	require.True(t, photoOK, "selfie_urls 必须包含图片素材")
	require.True(t, videoOK, "selfie_urls 必须包含视频素材")
	require.True(t, noFaceOmitted, "无 registration 批次时必须缺省 latest_face_capture")
	require.True(t, idPhotosGrouped, "second_doc id_photos 仅第二证件照")
	require.True(t, snapshotPhotoOK, "审核快照必须记录 second_doc_photo 与用户 second_doc_type")
	require.True(t, snapshotFaceRefsOK, "审核快照必须记录最近核身批次与素材 key")
	require.True(t, faceVerifiedUnchanged, "second_doc approve 不改变已通过的第一证件状态")
}

func TestSecondDocResubmit3518(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	iamSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/api/v1/auth/token" {
			_, _ = w.Write([]byte(`{"access_token":"t3518","expires_in":3600}`))
			return
		}
		_, _ = w.Write([]byte(`{}`))
	}))
	defer iamSrv.Close()
	services.SetIAMInternalURLForTesting(iamSrv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	frontKey := "/uploads/media/id_photos/3518_front.jpg"
	backKey := "/uploads/media/id_photos/3518_back.jpg"
	makeUser := func(name, other string) models.User {
		uid := uuid.NewString()
		u := models.User{
			ID: uid, IAMSub: uid, TenantID: uuid.NewString(), OrgID: uuid.NewString(),
			Username: "sd3518-" + uuid.NewString()[:6], Status: "active", Name: name,
			IdPhotoFront: &frontKey, IdPhotoBack: &backKey,
		}
		if other != "" {
			otherCopy := other
			u.IdPhotoOther = &otherCopy
		}
		require.NoError(t, db.Create(&u).Error)
		return u
	}
	addBatch := func(userID, status, reason string, submittedAt time.Time) models.FaceCaptureBatch {
		b := models.FaceCaptureBatch{
			ID: uuid.NewString(), UserID: userID, Kind: "second_doc", Status: status,
			SubmittedAt: submittedAt, CreatedAt: submittedAt,
		}
		if reason != "" {
			b.RejectReason = &reason
		}
		require.NoError(t, db.Create(&b).Error)
		return b
	}

	otherKey := "/uploads/media/id_photos/3518_other_rejected.jpg"
	rejectedUser := makeUser("驳回用户", otherKey)
	rejectedUser.FaceVerified = true
	rejectedUser.IdPhotoOtherType = strPtr("student")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", rejectedUser.ID).
		Updates(map[string]interface{}{"face_verified": true, "id_photo_other_type": "student"}).Error)
	addBatch(rejectedUser.ID, "rejected", "第二证件不清晰", time.Now().Add(-time.Hour))

	pendingUser := makeUser("待审用户", "/uploads/media/id_photos/3518_other_pending.jpg")
	addBatch(pendingUser.ID, "pending", "", time.Now().Add(-time.Hour))

	approvedUser := makeUser("通过用户", "/uploads/media/id_photos/3518_other_ok.jpg")
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", approvedUser.ID).
		Update("id_photo_other_verified", true).Error)

	noneUser := makeUser("无照片用户", "")

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actorID := c.GetHeader("X-Test-Actor")
		actor := testutil.TestActor{UserID: actorID, Role: "USER"}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.GET("/api/users/me", (&UserStaffHandler{}).GetCurrentUser)
	router.POST("/api/user/id-photo", NewUserOnboardingHandler().UploadIDPhoto)
	callMe := func(userID string) map[string]interface{} {
		req := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
		req.Header.Set("X-Test-Actor", userID)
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

	rejectedMe := callMe(rejectedUser.ID)
	rejectedStatusOK := rejectedMe["id_photo_other_status"] == SecondDocStatusRejected
	rejectedReasonOK := rejectedMe["id_photo_other_reject_reason"] == "第二证件不清晰"
	idVerifyStillVerified := rejectedMe["id_verify_status"] == IdVerifyStatusVerified

	pendingMe := callMe(pendingUser.ID)
	pendingOK := pendingMe["id_photo_other_status"] == SecondDocStatusPending &&
		pendingMe["id_photo_other_reject_reason"] == ""

	approvedMe := callMe(approvedUser.ID)
	approvedOK := approvedMe["id_photo_other_status"] == SecondDocStatusApproved &&
		approvedMe["id_photo_other_reject_reason"] == ""

	noneMe := callMe(noneUser.ID)
	noneOK := noneMe["id_photo_other_status"] == SecondDocStatusNone

	// Resubmit rejected second_doc: POST /api/user/id-photo side=other (#3562 carries type).
	body, ctype := uploadFormExtra("other", map[string]string{"second_doc_type": "student"})
	req := httptest.NewRequest(http.MethodPost, "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	req.Header.Set("X-Test-Actor", rejectedUser.ID)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var pendingCount, rejectedCount int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", rejectedUser.ID, "second_doc", "pending").
		Count(&pendingCount).Error)
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ? AND status = ?", rejectedUser.ID, "second_doc", "rejected").
		Count(&rejectedCount).Error)

	var afterUser models.User
	require.NoError(t, db.Where("id = ?", rejectedUser.ID).First(&afterUser).Error)
	faceVerifiedKept := afterUser.FaceVerified
	historyTypeKept := afterUser.IdPhotoOtherType != nil && *afterUser.IdPhotoOtherType == "student"
	afterMe := callMe(rejectedUser.ID)
	idVerifyUnchanged := afterMe["id_verify_status"] == IdVerifyStatusVerified
	pendingAfterSubmit := afterMe["id_photo_other_status"] == SecondDocStatusPending &&
		afterMe["id_photo_other_reject_reason"] == ""

	fmt.Printf("R2_ME_STATUS_REJECTED=%d\n", boolToken3486(rejectedStatusOK))
	fmt.Printf("R2_ME_REJECT_REASON=%d\n", boolToken3486(rejectedReasonOK))
	fmt.Printf("R2_ME_STATUS_PENDING=%d\n", boolToken3486(pendingOK))
	fmt.Printf("R2_ME_STATUS_APPROVED=%d\n", boolToken3486(approvedOK))
	fmt.Printf("R2_ME_NO_OTHER_NONE=%d\n", boolToken3486(noneOK))
	fmt.Printf("R2_RESUBMIT_NEW_PENDING=%d\n", boolToken3486(pendingCount == 1))
	fmt.Printf("R2_OLD_REJECTED_KEPT=%d\n", boolToken3486(rejectedCount == 1))
	fmt.Printf("R2_FACE_VERIFIED_UNCHANGED=%d\n", boolToken3486(faceVerifiedKept && !afterUser.IdPhotoOtherVerified))
	fmt.Printf("R2_ID_VERIFY_STATUS_UNCHANGED=%d\n", boolToken3486(idVerifyStillVerified && idVerifyUnchanged))
	fmt.Printf("R2_HISTORY_TYPE_KEPT=%d\n", boolToken3486(historyTypeKept))
	fmt.Printf("R2_PENDING_AFTER_SUBMIT=%d\n", boolToken3486(pendingAfterSubmit))

	require.True(t, rejectedStatusOK, "rejected 用户必须返回 status=rejected")
	require.True(t, rejectedReasonOK, "rejected 用户必须返回原样驳回原因")
	require.True(t, idVerifyStillVerified, "second_doc 不影响人脸五态（五态由 face_verified 决定）")
	require.True(t, pendingOK, "pending 用户状态 pending 且原因为空")
	require.True(t, approvedOK, "approved 用户状态 approved 且原因为空")
	require.True(t, noneOK, "无照片用户状态 none")
	require.EqualValues(t, 1, pendingCount, "重提必须新建恰好 1 条 pending second_doc")
	require.EqualValues(t, 1, rejectedCount, "旧 rejected 批次必须保留")
	require.True(t, faceVerifiedKept, "重提不得改变 face_verified")
	require.False(t, afterUser.IdPhotoOtherVerified, "重提必须重置 id_photo_other_verified")
	require.True(t, idVerifyUnchanged, "重提不得改变 id_verify_status")
	require.True(t, historyTypeKept, "历史 id_photo_other_type 必须保留")
	require.True(t, pendingAfterSubmit, "重提后 /users/me 状态转 pending 且原因清空")
}
