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
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #3166 integration tests, flipped by #3836: replacing/deleting the primary ID
// document no longer enqueues kind=identity pending batches; a fresh face
// capture is required before re-verification.

func emit3166(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3166 %s=%d", name, value)
}

func boolInt3166(v bool) int {
	if v {
		return 1
	}
	return 0
}

func strPtr3166(s string) *string { return &s }

type fixture3166 struct {
	db       *gorm.DB
	tenantID string
	orgID    string
}

func newFixture3166(t *testing.T) *fixture3166 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, orgID, tenantID)
	return &fixture3166{db: db, tenantID: tenantID, orgID: orgID}
}

// seed3166User creates a local user. realInfo=true means real_name + id_card_no
// are collected (core ID info); front/back control whether the ID photos exist.
func (f *fixture3166) seedUser(t *testing.T, faceVerified, realInfo, front, back bool) string {
	t.Helper()
	userID := uuid.New().String()
	u := models.User{
		ID:           userID,
		IAMSub:       userID,
		TenantID:     f.tenantID,
		OrgID:        f.orgID,
		Username:     "u-" + userID[:8],
		Name:         "3166 user",
		Status:       "active",
		Role:         "USER",
		FaceVerified: faceVerified,
	}
	if realInfo {
		u.RealName = strPtr3166("张三")
		u.IdCardNo = strPtr3166("110101199001011234")
		u.IdCardExpire = strPtr3166("2036-03-03")
		u.IdCardAuthority = strPtr3166("北京市公安局")
		u.IdCardAddress = strPtr3166("北京市朝阳区XX路3号")
	}
	if front {
		u.IdPhotoFront = strPtr3166("id_photos/front-" + userID[:8] + ".jpg")
	}
	if back {
		u.IdPhotoBack = strPtr3166("id_photos/back-" + userID[:8] + ".jpg")
	}
	if faceVerified {
		method := "manual"
		now := time.Now()
		u.FaceVerifyMethod = &method
		u.FaceVerifiedAt = &now
	}
	require.NoError(t, f.db.Create(&u).Error)
	return userID
}

func (f *fixture3166) countBatches(t *testing.T, userID, kind, status string) int64 {
	t.Helper()
	var n int64
	q := f.db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", userID)
	if kind != "" {
		q = q.Where("kind = ?", kind)
	}
	if status != "" {
		q = q.Where("status = ?", status)
	}
	require.NoError(t, q.Count(&n).Error)
	return n
}

func (f *fixture3166) routerFor(actor testutil.TestActor) *gin.Engine {
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	router.POST("/api/user/id-photo", onboarding.UploadIDPhoto)
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.POST("/api/admin/user-management/:id/id-photo", onboarding.AdminUploadIDPhoto)
	router.DELETE("/api/admin/user-management/:id/id-photo", onboarding.AdminDeleteIdPhoto)
	router.GET("/api/users/me", staff.GetCurrentUser)
	router.PUT("/api/users/me", staff.UpdateCurrentUser)
	return router
}

func uploadPhoto3166(t *testing.T, router *gin.Engine, path, side string) (int, string) {
	t.Helper()
	body, ctype := uploadForm(side)
	req := httptest.NewRequest(http.MethodPost, path, body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func deletePhoto3166(t *testing.T, router *gin.Engine, path, side string) (int, string) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, path+"?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func installIAMSuccessMock3166(t *testing.T) {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "mock-token", "expires_in": 3600, "token_type": "Bearer",
		})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000, "message": "success"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
}

// --- R1: upload no longer creates kind=identity batches (#3836) -------------

func TestIdentityRequeueOnUpload3166(t *testing.T) {
	f := newFixture3166(t)

	// A: collected + both photos present → re-upload must NOT enqueue identity.
	userA := f.seedUser(t, false, true, true, true)
	routerA := f.routerFor(testutil.MakeCustomer(f.tenantID, userA))
	code, body := uploadPhoto3166(t, routerA, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	afterFirst := f.countBatches(t, userA, IdentityReviewKind, "pending")
	emit3166(t, "REQ_NO_IDENTITY_BATCH", boolInt3166(afterFirst == 0))

	// Replace back, then front again: still zero identity batches / zero pending.
	code, body = uploadPhoto3166(t, routerA, "/api/user/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	code, body = uploadPhoto3166(t, routerA, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	afterRepeat := f.countBatches(t, userA, IdentityReviewKind, "")
	totalPendingA := f.countBatches(t, userA, "", "pending")
	emit3166(t, "REQ_IDEMPOTENT_NO_BATCH", boolInt3166(afterRepeat == 0))
	emit3166(t, "REQ_ZERO_PENDING", boolInt3166(totalPendingA == 0))

	var ua models.User
	require.NoError(t, f.db.Where("id = ?", userA).First(&ua).Error)
	emit3166(t, "REQ_STATUS_UPLOADED", boolInt3166(deriveIdVerifyStatus(f.db, &ua) == IdVerifyStatusUploaded))

	// B: never collected (no real_name / id_card_no) → still no identity batch.
	userB := f.seedUser(t, false, false, false, false)
	routerB := f.routerFor(testutil.MakeCustomer(f.tenantID, userB))
	code, body = uploadPhoto3166(t, routerB, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	code, body = uploadPhoto3166(t, routerB, "/api/user/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	emit3166(t, "REQ_FIRST_TIME_NO_BATCH", boolInt3166(f.countBatches(t, userB, IdentityReviewKind, "") == 0))

	// C: collected + first-time upload → no identity batch.
	userC := f.seedUser(t, false, true, false, true)
	routerC := f.routerFor(testutil.MakeCustomer(f.tenantID, userC))
	code, body = uploadPhoto3166(t, routerC, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	emit3166(t, "REQ_INCOMPLETE_PHOTOS_NO_BATCH", boolInt3166(f.countBatches(t, userC, IdentityReviewKind, "") == 0))
}

// --- R2: delete/admin paths share the no-requeue semantics -------------------

func TestIdentityRequeueDeleteAndAdmin3166(t *testing.T) {
	f := newFixture3166(t)

	// Delete front: no identity batch.
	userDel := f.seedUser(t, false, true, true, true)
	routerDel := f.routerFor(testutil.MakeCustomer(f.tenantID, userDel))
	code, body := deletePhoto3166(t, routerDel, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	emit3166(t, "REQ_DELETE_NO_BATCH", boolInt3166(f.countBatches(t, userDel, IdentityReviewKind, "") == 0))

	// Admin upload back completing photos → still no identity batch.
	userAdminUp := f.seedUser(t, false, true, true, false)
	admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
	routerAdminUp := f.routerFor(admin)
	code, body = uploadPhoto3166(t, routerAdminUp, "/api/admin/user-management/"+userAdminUp+"/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	emit3166(t, "REQ_ADMIN_UPLOAD_NO_BATCH", boolInt3166(f.countBatches(t, userAdminUp, IdentityReviewKind, "") == 0))

	// Admin delete: no identity batch.
	userAdminDel := f.seedUser(t, false, true, true, true)
	routerAdminDel := f.routerFor(admin)
	code, body = deletePhoto3166(t, routerAdminDel, "/api/admin/user-management/"+userAdminDel+"/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	emit3166(t, "REQ_ADMIN_DELETE_NO_BATCH", boolInt3166(f.countBatches(t, userAdminDel, IdentityReviewKind, "") == 0))

	// Existing pending second_doc batch is not preempted by a primary photo change.
	userSecond := f.seedUser(t, false, true, true, true)
	require.NoError(t, f.db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userSecond, Kind: "second_doc", Status: "pending",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error)
	routerSecond := f.routerFor(testutil.MakeCustomer(f.tenantID, userSecond))
	code, body = uploadPhoto3166(t, routerSecond, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	emit3166(t, "REQ_PENDING_SECOND_DOC_NO_IDENTITY", boolInt3166(f.countBatches(t, userSecond, IdentityReviewKind, "") == 0))
	emit3166(t, "REQ_SECOND_DOC_STILL_PENDING", boolInt3166(f.countBatches(t, userSecond, "second_doc", "pending") == 1))
}

// --- R3: PUT /api/users/me photo change: no requeue; same value no-op -------

func TestIdentityRequeuePutMe3166(t *testing.T) {
	f := newFixture3166(t)
	installIAMSuccessMock3166(t)

	userID := f.seedUser(t, false, true, true, true)
	router := f.routerFor(testutil.MakeCustomer(f.tenantID, userID))
	body, err := json.Marshal(map[string]interface{}{
		"id_photo_front": "id_photos/new-front-3166.jpg",
	})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/api/users/me", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	afterChange := f.countBatches(t, userID, IdentityReviewKind, "pending")
	emit3166(t, "PUTME_NO_IDENTITY_BATCH", boolInt3166(afterChange == 0))

	// Same value must remain a no-op (still no batch).
	body, err = json.Marshal(map[string]interface{}{
		"id_photo_front": "id_photos/new-front-3166.jpg",
	})
	require.NoError(t, err)
	req = httptest.NewRequest(http.MethodPut, "/api/users/me", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w = httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	afterSame := f.countBatches(t, userID, IdentityReviewKind, "pending")
	emit3166(t, "PUTME_SAME_VALUE_NO_BATCH", boolInt3166(afterSame == 0))
}

// --- R4: order closure now requires a fresh face capture + approve ----------

func postOrder3166(t *testing.T, router *gin.Engine, body map[string]interface{}) (int, int, string, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/api/user/orders", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp struct {
		Code    int                    `json:"code"`
		Message string                 `json:"message"`
		Data    map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	return w.Code, resp.Code, resp.Message, resp.Data
}

func TestIdentityRequeueClosure3166(t *testing.T) {
	f := newFixture3166(t)
	userID := f.seedUser(t, true, true, true, true)

	customerRouter := f.routerFor(testutil.MakeCustomer(f.tenantID, userID))
	code, body := uploadPhoto3166(t, customerRouter, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	code, body = uploadPhoto3166(t, customerRouter, "/api/user/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)

	// Re-upload clears face_verified (#3161) and no longer enqueues identity (#3836).
	var afterReupload models.User
	require.NoError(t, f.db.Where("id = ?", userID).First(&afterReupload).Error)
	require.False(t, afterReupload.FaceVerified, "reupload must clear face_verified via endpoint flow")
	require.Nil(t, afterReupload.FaceVerifyMethod, "reupload must clear face_verify_method")
	require.Nil(t, afterReupload.FaceVerifiedAt, "reupload must clear face_verified_at")
	require.Equal(t, int64(0), f.countBatches(t, userID, IdentityReviewKind, ""),
		"reupload must not enqueue kind=identity batches")

	meReq := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
	meW := httptest.NewRecorder()
	customerRouter.ServeHTTP(meW, meReq)
	require.Equal(t, http.StatusOK, meW.Code, meW.Body.String())
	var meResp struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(meW.Body.Bytes(), &meResp))
	require.Equal(t, "uploaded", meResp.Data["id_verify_status"],
		"reuploaded primary ID must derive uploaded (needs fresh face capture)")

	instID := seedTierInstrument(t, f.db, f.tenantID, f.orgID, 500, nil)
	orderRouter := gin.New()
	orderActor := testutil.MakeOrderingCustomer(userID)
	orderRouter.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(orderActor.InjectContext(c.Request.Context()))
		c.Next()
	})
	orderRouter.POST("/api/user/orders", NewUserRentalHandler().CreateOrder)

	httpCode, bizCode, msg, data := postOrder3166(t, orderRouter, map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	emit3166(t, "ORDER_REUPLOAD_CODE", bizCode)
	if httpCode != http.StatusForbidden || bizCode != 40310 {
		t.Logf("order after reupload: http=%d code=%d msg=%s data=%v", httpCode, bizCode, msg, data)
	}
	var reasons []string
	if raw, ok := data["reasons"].([]interface{}); ok {
		for _, r := range raw {
			if s, ok := r.(string); ok {
				reasons = append(reasons, s)
			}
		}
	}
	hasNotVerified := false
	for _, r := range reasons {
		if r == "not_verified" {
			hasNotVerified = true
		}
	}
	emit3166(t, "ORDER_REUPLOAD_REASONS_NOT_VERIFIED", boolInt3166(hasNotVerified))
	emit3166(t, "ORDER_REUPLOAD_MSG_REVIEW", boolInt3166(bytes.Contains([]byte(msg), []byte("审核中"))))

	// A fresh face capture batch (submitted after invalidation, with media
	// asset) is required before re-verification.
	submitAt := time.Now().Add(time.Second)
	batchID := uuid.New().String()
	require.NoError(t, f.db.Create(&models.FaceCaptureBatch{
		ID: batchID, UserID: userID, Kind: "registration", Status: "pending",
		SubmittedAt: submitAt, CreatedAt: submitAt,
	}).Error)
	require.NoError(t, f.db.Create(&models.MediaAsset{
		ID: uuid.New().String(), StorageKey: "face_captures/" + userID + "/" + batchID + "/selfie.jpg",
		SourceType: "face_capture", SourceID: batchID, FileType: "image", IsReferenced: true, RefCount: 1,
		CreatedAt: submitAt, LastReferencedAt: submitAt,
	}).Error)

	adminRouter := gin.New()
	adminActor := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
	adminRouter.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(adminActor.InjectContext(c.Request.Context()))
		c.Next()
	})
	adminRouter.POST("/api/admin/face-review/:batchId", (&FaceReviewHandler{}).Review)
	reviewBody, err := json.Marshal(map[string]interface{}{
		"action":               "approve",
		"name_matches_id_card": true,
	})
	require.NoError(t, err)
	reviewReq := httptest.NewRequest(http.MethodPost, "/api/admin/face-review/"+batchID, bytes.NewReader(reviewBody))
	reviewReq.Header.Set("Content-Type", "application/json")
	reviewW := httptest.NewRecorder()
	adminRouter.ServeHTTP(reviewW, reviewReq)
	require.Equal(t, http.StatusOK, reviewW.Code, reviewW.Body.String())

	var u models.User
	require.NoError(t, f.db.Where("id = ?", userID).First(&u).Error)
	emit3166(t, "APPROVE_NEW_FACE_RESTORES_VERIFIED", boolInt3166(u.FaceVerified))
	method := ""
	if u.FaceVerifyMethod != nil {
		method = *u.FaceVerifyMethod
	}
	emit3166(t, "APPROVE_NEW_FACE_METHOD_MANUAL", boolInt3166(method == "manual"))

	_, afterCode, afterMsg, _ := postOrder3166(t, orderRouter, map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	if afterCode != 20000 {
		t.Logf("order after approve: code=%d msg=%s", afterCode, afterMsg)
	}
	emit3166(t, "ORDER_AFTER_APPROVE_CODE", afterCode)
}
