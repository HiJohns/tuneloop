package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #3836 integration tests. Tokens are emitted as `#3836 NAME=<n>` and picked
// up by scripts/verify-3836.sh into docs/evidence/3836/R*.txt.

func emit3836(t *testing.T, name string, v int) {
	t.Helper()
	t.Logf("#3836 %s=%d", name, v)
}

func int3836(v bool) int {
	if v {
		return 1
	}
	return 0
}

type fixture3836 struct {
	db       *gorm.DB
	tenantID string
	orgID    string
}

func newFixture3836(t *testing.T) *fixture3836 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, orgID, tenantID)
	return &fixture3836{db: db, tenantID: tenantID, orgID: orgID}
}

func strPtr3836(s string) *string { return &s }

// seedUser3836 creates a fully-collected user with primary ID photos.
func (f *fixture3836) seedUser3836(t *testing.T, faceVerified bool, front, back string) models.User {
	t.Helper()
	id := uuid.New().String()
	u := models.User{
		ID:              id,
		IAMSub:          id,
		TenantID:        f.tenantID,
		OrgID:           f.orgID,
		Username:        "u-" + id[:8],
		Name:            "3836 user",
		Status:          "active",
		Role:            "USER",
		FaceVerified:    faceVerified,
		RealName:        strPtr3836("张三"),
		IdCardNo:        strPtr3836("110101199001011234"),
		IdCardExpire:    strPtr3836("2036-03-03"),
		IdCardAuthority: strPtr3836("北京市公安局"),
		IdCardAddress:   strPtr3836("北京市朝阳区XX路3号"),
	}
	if faceVerified {
		method := "manual"
		now := time.Now()
		u.FaceVerifyMethod = &method
		u.FaceVerifiedAt = &now
	}
	if front != "" {
		u.IdPhotoFront = strPtr3836(front)
	}
	if back != "" {
		u.IdPhotoBack = strPtr3836(back)
	}
	require.NoError(t, f.db.Create(&u).Error)
	return u
}

func (f *fixture3836) seedBatch3836(t *testing.T, userID, kind, status, reason string, submittedAt time.Time) string {
	t.Helper()
	b := models.FaceCaptureBatch{
		ID:          uuid.New().String(),
		UserID:      userID,
		Kind:        kind,
		Status:      status,
		SubmittedAt: submittedAt,
		CreatedAt:   submittedAt,
	}
	if reason != "" {
		b.RejectReason = &reason
	}
	require.NoError(t, f.db.Create(&b).Error)
	return b.ID
}

func (f *fixture3836) seedInvalidation3836(t *testing.T, userID string, at time.Time) {
	t.Helper()
	details := `{"reason":"id_photo_front_changed","side":"front","verified_before":true}`
	require.NoError(t, f.db.Create(&models.AuditLog{
		ID:           uuid.New().String(),
		TenantID:     normalizeAuditTenantID(f.tenantID),
		UserID:       userID,
		Action:       AuditActionIdentityInvalidated,
		ResourceType: "user",
		ResourceID:   userID,
		Details:      &details,
		CreatedAt:    at,
	}).Error)
}

func (f *fixture3836) seedMedia3836(t *testing.T, batchID string) {
	t.Helper()
	at := time.Now()
	require.NoError(t, f.db.Create(&models.MediaAsset{
		ID:               uuid.New().String(),
		StorageKey:       "face_captures/" + batchID + "/selfie.jpg",
		SourceType:       "face_capture",
		SourceID:         batchID,
		IsReferenced:     true,
		RefCount:         1,
		FileType:         "image",
		CreatedAt:        at,
		LastReferencedAt: at,
	}).Error)
}

func (f *fixture3836) countIdentity3836(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, f.db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND kind = ?", userID, IdentityReviewKind).Count(&n).Error)
	return n
}

func (f *fixture3836) loadUser3836(t *testing.T, userID string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, f.db.Where("id = ?", userID).First(&u).Error)
	return u
}

func (f *fixture3836) loadBatch3836(t *testing.T, batchID string) models.FaceCaptureBatch {
	t.Helper()
	var b models.FaceCaptureBatch
	require.NoError(t, f.db.Where("id = ?", batchID).First(&b).Error)
	return b
}

func router3836(actor testutil.TestActor) *gin.Engine {
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	mgmt := &UserManagementHandler{}
	face := &FaceCaptureHandler{}
	review := &FaceReviewHandler{}
	router.POST("/api/user/id-photo", onboarding.UploadIDPhoto)
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.POST("/api/admin/user-management/:id/id-photo", onboarding.AdminUploadIDPhoto)
	router.DELETE("/api/admin/user-management/:id/id-photo", onboarding.AdminDeleteIdPhoto)
	router.GET("/api/users/me", staff.GetCurrentUser)
	router.PUT("/api/users/me", staff.UpdateCurrentUser)
	router.PUT("/api/admin/user-management/:id", mgmt.Update)
	router.POST("/api/user/face-capture", face.SubmitFaceCapture)
	router.GET("/api/user/face-capture/status", face.GetFaceCaptureStatus)
	router.POST("/api/user/identity/submit", SubmitIdentityReview)
	router.POST("/api/admin/face-review/:batchId/open", review.OpenSession)
	router.POST("/api/admin/face-review/:batchId", review.Review)
	router.GET("/api/admin/face-review/queue", review.Queue)
	return router
}

func uploadPhoto3836(t *testing.T, router *gin.Engine, path, side string) (int, string) {
	t.Helper()
	body, ctype := uploadForm(side)
	req := httptest.NewRequest(http.MethodPost, path, body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func deletePhoto3836(t *testing.T, router *gin.Engine, path, side string) (int, string) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, path+"?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func putJSON3836(t *testing.T, router *gin.Engine, path string, body map[string]interface{}) (int, string) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func getUsersMe3836(t *testing.T, router *gin.Engine) map[string]interface{} {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code)
	return resp.Data
}

func approve3836(t *testing.T, router *gin.Engine, batchID string) (int, string) {
	t.Helper()
	w := postReviewCompat3876(t, router, batchID, map[string]interface{}{
		"action":               "approve",
		"name_matches_id_card": true,
	})
	return w.Code, w.Body.String()
}

func respCode3836(t *testing.T, body string) (int, string) {
	t.Helper()
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal([]byte(body), &resp), body)
	return resp.Code, resp.Message
}

// --- R1: all primary-ID change paths require a fresh face capture -----------

func TestIdentityReverify3836StateMachine(t *testing.T) {
	f := newFixture3836(t)
	installIAMSuccessMock3166(t)
	admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
	adminRouter := router3836(admin)

	now := time.Now()

	// U1: verified user with old approved + old rejected face batches.
	u1 := f.seedUser3836(t, true, "id_photos/u1-front.jpg", "id_photos/u1-back.jpg")
	f.seedBatch3836(t, u1.ID, "registration", "approved", "", now.Add(-2*time.Hour))
	f.seedBatch3836(t, u1.ID, "registration", "rejected", "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片", now.Add(-time.Hour))

	customerRouter := router3836(testutil.MakeCustomer(f.tenantID, u1.ID))
	code, body := uploadPhoto3836(t, customerRouter, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	reuploadOK := f.countIdentity3836(t, u1.ID) == 0
	u1After := f.loadUser3836(t, u1.ID)
	meAfter := getUsersMe3836(t, customerRouter)
	reuploadUploaded := !u1After.FaceVerified && meAfter["id_verify_status"] == IdVerifyStatusUploaded
	oldFaceIgnored := deriveIdVerifyStatus(f.db, &u1After) == IdVerifyStatusUploaded

	orderCode, orderMsg, _ := CheckIdentityForOrder(f.db, u1.ID)
	orderNotReviewing := orderCode == BIZNeedIdentity && !bytes.Contains([]byte(orderMsg), []byte("审核中"))

	// Real face capture submits a new batch after the invalidation.
	time.Sleep(10 * time.Millisecond)
	captureBody, captureType := multipartBody(t, false)
	captureReq := httptest.NewRequest(http.MethodPost, "/api/user/face-capture", captureBody)
	captureReq.Header.Set("Content-Type", captureType)
	captureW := httptest.NewRecorder()
	customerRouter.ServeHTTP(captureW, captureReq)
	require.Equal(t, http.StatusOK, captureW.Code, captureW.Body.String())
	var captureResp struct {
		Data struct {
			BatchID string `json:"batch_id"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(captureW.Body.Bytes(), &captureResp))
	require.NotEmpty(t, captureResp.Data.BatchID)
	// #3876: upload stays draft; explicit submit creates the pending session.
	meDraft := getUsersMe3836(t, customerRouter)
	require.Equal(t, IdVerifyStatusUploaded, meDraft["id_verify_status"])
	subReq := httptest.NewRequest(http.MethodPost, "/api/user/identity/submit", nil)
	subW := httptest.NewRecorder()
	customerRouter.ServeHTTP(subW, subReq)
	require.Equal(t, http.StatusOK, subW.Code, subW.Body.String())
	meCaptured := getUsersMe3836(t, customerRouter)
	newCapturePending := meCaptured["id_verify_status"] == IdVerifyStatusPendingReview

	reviewCode, reviewBody := approve3836(t, adminRouter, captureResp.Data.BatchID)
	require.Equal(t, http.StatusOK, reviewCode, reviewBody)
	u1Verified := f.loadUser3836(t, u1.ID)
	newFaceApproved := u1Verified.FaceVerified

	// U2: customer delete → none, no identity batch.
	u2 := f.seedUser3836(t, true, "id_photos/u2-front.jpg", "id_photos/u2-back.jpg")
	customer2 := router3836(testutil.MakeCustomer(f.tenantID, u2.ID))
	code, body = deletePhoto3836(t, customer2, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	me2 := getUsersMe3836(t, customer2)
	deleteNone := me2["id_verify_status"] == IdVerifyStatusNone && f.countIdentity3836(t, u2.ID) == 0

	// U3: admin upload replace → no identity batch.
	u3 := f.seedUser3836(t, true, "id_photos/u3-front.jpg", "id_photos/u3-back.jpg")
	code, body = uploadPhoto3836(t, adminRouter, "/api/admin/user-management/"+u3.ID+"/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	adminUploadNoBatch := f.countIdentity3836(t, u3.ID) == 0

	// U4: admin delete → no identity batch.
	u4 := f.seedUser3836(t, true, "id_photos/u4-front.jpg", "id_photos/u4-back.jpg")
	code, body = deletePhoto3836(t, adminRouter, "/api/admin/user-management/"+u4.ID+"/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	adminDeleteNoBatch := f.countIdentity3836(t, u4.ID) == 0

	// U5: PUT /api/users/me photo change → no identity batch.
	u5 := f.seedUser3836(t, true, "id_photos/u5-front.jpg", "id_photos/u5-back.jpg")
	customer5 := router3836(testutil.MakeCustomer(f.tenantID, u5.ID))
	code, body = putJSON3836(t, customer5, "/api/users/me", map[string]interface{}{
		"id_photo_front": "id_photos/u5-front-new.jpg",
	})
	require.Equal(t, http.StatusOK, code, body)
	putMeNoBatch := f.countIdentity3836(t, u5.ID) == 0

	// U6: PUT /api/admin/user-management/:id photo change → no identity batch.
	u6 := f.seedUser3836(t, true, "id_photos/u6-front.jpg", "id_photos/u6-back.jpg")
	code, body = putJSON3836(t, adminRouter, "/api/admin/user-management/"+u6.ID, map[string]interface{}{
		"id_photo_back": "id_photos/u6-back-new.jpg",
	})
	require.Equal(t, http.StatusOK, code, body)
	adminPutNoBatch := f.countIdentity3836(t, u6.ID) == 0

	allPathsNoBatch := reuploadOK && deleteNone && adminUploadNoBatch && adminDeleteNoBatch && putMeNoBatch && adminPutNoBatch

	emit3836(t, "ALL_PATHS_NO_IDENTITY_BATCH", int3836(allPathsNoBatch))
	emit3836(t, "REUPLOAD_STATUS_UPLOADED", int3836(reuploadUploaded))
	emit3836(t, "DELETE_STATUS_NONE", int3836(deleteNone))
	emit3836(t, "OLD_FACE_BATCH_IGNORED", int3836(oldFaceIgnored))
	emit3836(t, "NEW_CAPTURE_PENDING_REVIEW", int3836(newCapturePending))
	emit3836(t, "NEW_FACE_APPROVE_RESTORES_VERIFIED", int3836(newFaceApproved))
	emit3836(t, "ORDER_GATE_NOT_REVIEWING", int3836(orderNotReviewing))
}

// --- R2: approve guard rejects identity / pre-invalidation / no-media -------

func TestIdentityReverify3836ReviewGuard(t *testing.T) {
	f := newFixture3836(t)
	adminRouter := router3836(testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String()))
	now := time.Now()

	// 1. kind=identity pending batch.
	uIdentity := f.seedUser3836(t, false, "id_photos/g1-front.jpg", "id_photos/g1-back.jpg")
	identityBatch := f.seedBatch3836(t, uIdentity.ID, IdentityReviewKind, "pending", "", now)
	code, body := approve3836(t, adminRouter, identityBatch)
	bizCode, msg := respCode3836(t, body)
	blocked := code == http.StatusConflict && bizCode == 40900 &&
		msg == "该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核"
	notVerified := !f.loadUser3836(t, uIdentity.ID).FaceVerified
	stillPending := f.loadBatch3836(t, identityBatch).Status == "pending"
	emit3836(t, "APPROVE_IDENTITY_BLOCKED", int3836(blocked))
	emit3836(t, "APPROVE_IDENTITY_NOT_VERIFIED", int3836(notVerified))
	emit3836(t, "APPROVE_IDENTITY_BATCH_STILL_PENDING", int3836(stillPending))

	// 2. registration batch submitted before the latest invalidation.
	uPre := f.seedUser3836(t, false, "id_photos/g2-front.jpg", "id_photos/g2-back.jpg")
	f.seedInvalidation3836(t, uPre.ID, now)
	preBatch := f.seedBatch3836(t, uPre.ID, "registration", "pending", "", now.Add(-time.Hour))
	f.seedMedia3836(t, preBatch)
	code, body = approve3836(t, adminRouter, preBatch)
	bizCode, msg = respCode3836(t, body)
	preBlocked := code == http.StatusConflict && bizCode == 40900 &&
		msg == "证件已变更，该批次人脸素材已失效，请重新采集人脸后审核" &&
		!f.loadUser3836(t, uPre.ID).FaceVerified && f.loadBatch3836(t, preBatch).Status == "pending"
	emit3836(t, "APPROVE_PRE_INVALIDATION_BLOCKED", int3836(preBlocked))

	// 3. registration batch submitted after invalidation but without media assets.
	uNoMedia := f.seedUser3836(t, false, "id_photos/g3-front.jpg", "id_photos/g3-back.jpg")
	f.seedInvalidation3836(t, uNoMedia.ID, now)
	noMediaBatch := f.seedBatch3836(t, uNoMedia.ID, "registration", "pending", "", now.Add(time.Hour))
	code, body = approve3836(t, adminRouter, noMediaBatch)
	bizCode, msg = respCode3836(t, body)
	noMediaBlocked := code == http.StatusConflict && bizCode == 40900 &&
		msg == "未找到本次证件变更后新采集的人脸素材，禁止通过实名审核" &&
		!f.loadUser3836(t, uNoMedia.ID).FaceVerified && f.loadBatch3836(t, noMediaBatch).Status == "pending"
	emit3836(t, "APPROVE_NO_MEDIA_BLOCKED", int3836(noMediaBlocked))

	// 4. registration batch submitted after invalidation with face_capture media.
	uNew := f.seedUser3836(t, false, "id_photos/g4-front.jpg", "id_photos/g4-back.jpg")
	f.seedInvalidation3836(t, uNew.ID, now)
	newBatch := f.seedBatch3836(t, uNew.ID, "registration", "pending", "", now.Add(time.Hour))
	f.seedMedia3836(t, newBatch)
	code, body = approve3836(t, adminRouter, newBatch)
	require.Equal(t, http.StatusOK, code, body)
	newUser := f.loadUser3836(t, uNew.ID)
	newAllowed := newUser.FaceVerified && newUser.FaceVerifyMethod != nil &&
		*newUser.FaceVerifyMethod == "manual" && f.loadBatch3836(t, newBatch).Status == "approved"
	emit3836(t, "APPROVE_NEW_FACE_ALLOWED", int3836(newAllowed))
}

// --- R3: legacy cleanup + shared predicate consistency ----------------------

func TestIdentityReverify3836LegacyCleanupConsistency(t *testing.T) {
	f := newFixture3836(t)
	now := time.Now()

	// Queue hides legacy pending identity rows and excludes them from total.
	// #3876 single-pending invariant: legacy identity and merged sessions live on
	// separate users so only the visible merged registration row is counted.
	uQ := f.seedUser3836(t, false, "id_photos/q-front.jpg", "id_photos/q-back.jpg")
	require.NoError(t, f.db.Model(&models.User{}).Where("id = ?", uQ.ID).Updates(map[string]interface{}{
		"id_photo_other": "id_photos/q-other.jpg", "id_photo_other_type": "student",
	}).Error)
	regBatch := f.seedBatch3836(t, uQ.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	require.NoError(t, f.db.Model(&models.FaceCaptureBatch{}).Where("id = ?", regBatch).
		Update("includes_second_doc", true).Error)
	uLegacy := f.seedUser3836(t, false, "id_photos/q-legacy-front.jpg", "id_photos/q-legacy-back.jpg")
	identityBatch := f.seedBatch3836(t, uLegacy.ID, IdentityReviewKind, "pending", "", now.Add(-3*time.Hour))

	adminRouter := router3836(testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String()))
	qReq := httptest.NewRequest(http.MethodGet, "/api/admin/face-review/queue?page=1&page_size=50", nil)
	qW := httptest.NewRecorder()
	adminRouter.ServeHTTP(qW, qReq)
	require.Equal(t, http.StatusOK, qW.Code, qW.Body.String())
	var qResp struct {
		Code int `json:"code"`
		Data struct {
			List []struct {
				BatchID string `json:"batch_id"`
				Kind    string `json:"kind"`
			} `json:"list"`
			Total int `json:"total"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(qW.Body.Bytes(), &qResp), qW.Body.String())
	present := map[string]bool{}
	for _, row := range qResp.Data.List {
		present[row.BatchID] = true
		if row.Kind == IdentityReviewKind {
			present[row.BatchID] = true
		}
	}
	hidesIdentity := !present[identityBatch] && present[regBatch]
	totalExcludes := qResp.Data.Total == 1 && len(qResp.Data.List) == 1
	emit3836(t, "QUEUE_HIDES_IDENTITY", int3836(hidesIdentity))
	emit3836(t, "QUEUE_TOTAL_EXCLUDES_IDENTITY", int3836(totalExcludes))

	n1, err := WithdrawLegacyIdentityReviewBatches(f.db)
	require.NoError(t, err)
	b := f.loadBatch3836(t, identityBatch)
	cleanupRejected := n1 == 1 && b.Status == "rejected" &&
		b.RejectReason != nil && *b.RejectReason == identityReviewSupersededRejectReason &&
		f.loadBatch3836(t, regBatch).Status == "pending"
	emit3836(t, "LEGACY_IDENTITY_CLEANUP_REJECTED", int3836(cleanupRejected))

	n2, err := WithdrawLegacyIdentityReviewBatches(f.db)
	require.NoError(t, err)
	cleanupIdempotent := n2 == 0 && f.loadBatch3836(t, identityBatch).Status == "rejected"
	emit3836(t, "LEGACY_IDENTITY_CLEANUP_IDEMPOTENT", int3836(cleanupIdempotent))

	// Bulk derivation ignores batches submitted at/before the latest invalidation.
	uB := f.seedUser3836(t, false, "id_photos/b-front.jpg", "id_photos/b-back.jpg")
	f.seedInvalidation3836(t, uB.ID, now)
	f.seedBatch3836(t, uB.ID, "registration", "approved", "", now.Add(-time.Hour))
	latest, err := latestFaceBatchStatuses(f.db, []string{uB.ID})
	require.NoError(t, err)
	bulkStatus := deriveIdVerifyStatusBulk(&uB, latest[uB.ID])
	emit3836(t, "BULK_DERIVE_AFTER_INVALIDATION_UPLOADED", int3836(bulkStatus == IdVerifyStatusUploaded && latest[uB.ID] == ""))

	// hasPendingFaceBatch ignores legacy pending identity rows.
	uC := f.seedUser3836(t, false, "id_photos/c-front.jpg", "id_photos/c-back.jpg")
	f.seedBatch3836(t, uC.ID, IdentityReviewKind, "pending", "", now.Add(-time.Hour))
	emit3836(t, "HASPENDING_IGNORES_IDENTITY", int3836(!hasPendingFaceBatch(f.db, uC.ID)))

	// /face-capture/status latest_batch hides batches submitted before invalidation.
	uD := f.seedUser3836(t, false, "id_photos/d-front.jpg", "id_photos/d-back.jpg")
	f.seedInvalidation3836(t, uD.ID, now)
	oldBatch := f.seedBatch3836(t, uD.ID, "registration", "pending", "", now.Add(-time.Hour))
	f.seedMedia3836(t, oldBatch)
	statusRouter := router3836(testutil.MakeCustomer(f.tenantID, uD.ID))
	sReq := httptest.NewRequest(http.MethodGet, "/api/user/face-capture/status", nil)
	sW := httptest.NewRecorder()
	statusRouter.ServeHTTP(sW, sReq)
	require.Equal(t, http.StatusOK, sW.Code, sW.Body.String())
	var sResp struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(sW.Body.Bytes(), &sResp), sW.Body.String())
	_, hasLatest := sResp.Data["latest_batch"]
	statusHidden := !hasLatest && sResp.Data["id_verify_status"] == IdVerifyStatusUploaded
	emit3836(t, "STATUS_LATEST_BATCH_PRE_INVALIDATION_HIDDEN", int3836(statusHidden))
}
