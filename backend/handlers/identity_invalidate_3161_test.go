package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #3161 integration tests. Tokens are emitted as `#3161 NAME=<n>` and picked
// up by scripts/verify-3161.sh into docs/evidence/3161/R*.txt.

func emit3161(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3161 %s=%d", name, value)
}

func boolInt3161(v bool) int {
	if v {
		return 1
	}
	return 0
}

func strPtr3161(s string) *string { return &s }

func timePtr3161(t time.Time) *time.Time { return &t }

func seed3161User(t *testing.T, db *gorm.DB, tenantID, orgID, iamSub string, faceVerified, otherVerified bool, credit int) string {
	t.Helper()
	userID := uuid.New().String()
	now := time.Now()
	u := models.User{
		ID: userID, IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
		Username: "u-" + iamSub[:8], Status: "active",
		FaceVerified: faceVerified, IdPhotoOtherVerified: otherVerified,
		CreditScore: credit,
	}
	if faceVerified {
		method := "manual"
		u.FaceVerifyMethod = &method
		u.FaceVerifiedAt = timePtr3161(now)
		u.IdPhotoFront = strPtr3161("/uploads/media/id-front.jpg")
		u.IdPhotoBack = strPtr3161("/uploads/media/id-back.jpg")
	}
	if otherVerified {
		u.IdPhotoOther = strPtr3161("/uploads/media/second-doc.jpg")
	}
	require.NoError(t, db.Create(&u).Error)
	return userID
}

func identityRouter3161(actor testutil.TestActor, withOrders bool) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	router.POST("/api/user/id-photo", onboarding.UploadIDPhoto)
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.GET("/api/users/me", staff.GetCurrentUser)
	router.PUT("/api/users/me", staff.UpdateCurrentUser)
	if withOrders {
		rental := NewUserRentalHandler()
		router.POST("/api/user/orders", rental.CreateOrder)
		router.POST("/api/user/orders/batch", rental.BatchCreateOrder)
	}
	return router
}

func countAudit3161(t *testing.T, db *gorm.DB, userID, action string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.AuditLog{}).Where("user_id = ? AND action = ?", userID, action).Count(&n).Error)
	return n
}

func countNotify3161(t *testing.T, db *gorm.DB, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.Notification{}).Where("user_id = ? AND type = ?", userID, "id_verify").Count(&n).Error)
	return n
}

func installIAMSuccessMock3161(t *testing.T) {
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

func uploadIDPhoto3161(t *testing.T, router *gin.Engine, side string) (int, string) {
	t.Helper()
	body, ctype := uploadForm(side)
	req := httptest.NewRequest(http.MethodPost, "/api/user/id-photo", body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func deleteIDPhoto3161(t *testing.T, router *gin.Engine, side string) (int, string) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, "/api/user/id-photo?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func latestAuditReason3161(t *testing.T, db *gorm.DB, userID string) (string, string) {
	t.Helper()
	var log models.AuditLog
	require.NoError(t, db.Where("user_id = ? AND action = ?", userID, AuditActionIdentityInvalidated).
		Order("created_at DESC").First(&log).Error)
	reason := ""
	if log.Details != nil {
		var details map[string]interface{}
		if json.Unmarshal([]byte(*log.Details), &details) == nil {
			if v, ok := details["reason"].(string); ok {
				reason = v
			}
		}
	}
	return reason, log.ResourceType
}

// --- R1: primary photo replacement invalidates verification -----------------

func TestIdentity3161R1UploadReplace(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3161a1b2c3d4")
	subA := uuid.New().String()
	userA := seed3161User(t, db, tenantID, orgID, subA, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userA).Updates(map[string]interface{}{
		"id_photo_front": "/uploads/media/old-front.jpg",
		"id_photo_back":  "/uploads/media/old-back.jpg",
	}).Error)
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userA, Kind: "registration", Status: "pending",
		SubmittedAt: time.Now(), CreatedAt: time.Now(),
	}).Error)

	router := identityRouter3161(testutil.MakeCustomer(tenantID, subA), false)
	httpCode, body := uploadIDPhoto3161(t, router, "back")
	require.Equal(t, http.StatusOK, httpCode, body)

	var u models.User
	require.NoError(t, db.Where("id = ?", userA).First(&u).Error)
	emit3161(t, "UPLOAD_REPLACE_VERIFIED", boolInt3161(u.FaceVerified))
	emit3161(t, "UPLOAD_REPLACE_METHOD_NULL", boolInt3161(u.FaceVerifyMethod == nil))
	emit3161(t, "UPLOAD_REPLACE_AT_NULL", boolInt3161(u.FaceVerifiedAt == nil))
	emit3161(t, "UPLOAD_REPLACE_AUDIT", int(countAudit3161(t, db, userA, AuditActionIdentityInvalidated)))
	emit3161(t, "UPLOAD_REPLACE_NOTIFY", int(countNotify3161(t, db, userA)))

	var batch models.FaceCaptureBatch
	require.NoError(t, db.Where("user_id = ?", userA).First(&batch).Error)
	emit3161(t, "UPLOAD_REPLACE_PENDING_VOIDED", boolInt3161(batch.Status == "rejected"))

	reason, resourceType := latestAuditReason3161(t, db, userA)
	emit3161(t, "UPLOAD_REPLACE_REASON", boolInt3161(reason == "id_photo_back_changed" && resourceType == "user"))

	// First upload (no old value) must not invalidate or notify.
	subB := uuid.New().String()
	userB := seed3161User(t, db, tenantID, orgID, subB, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userB).Updates(map[string]interface{}{
		"id_photo_front": nil, "id_photo_back": nil,
	}).Error)
	routerB := identityRouter3161(testutil.MakeCustomer(tenantID, subB), false)
	httpCode, body = uploadIDPhoto3161(t, routerB, "front")
	require.Equal(t, http.StatusOK, httpCode, body)
	var uB models.User
	require.NoError(t, db.Where("id = ?", userB).First(&uB).Error)
	firstClean := uB.FaceVerified && countAudit3161(t, db, userB, AuditActionIdentityInvalidated) == 0 && countNotify3161(t, db, userB) == 0
	emit3161(t, "UPLOAD_FIRST_NO_NOTIFY", boolInt3161(firstClean))

	// PUT /api/users/me with a different primary photo key also invalidates.
	installIAMSuccessMock3161(t)
	subC := uuid.New().String()
	userC := seed3161User(t, db, tenantID, orgID, subC, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userC).Update("id_photo_front", "/uploads/media/old-front-c.jpg").Error)
	routerC := identityRouter3161(testutil.MakeCustomer(tenantID, subC), false)
	putBody, err := json.Marshal(map[string]interface{}{"id_photo_front": "/uploads/media/new-front-c.jpg"})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/api/users/me", bytes.NewReader(putBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	routerC.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var uC models.User
	require.NoError(t, db.Where("id = ?", userC).First(&uC).Error)
	emit3161(t, "PUT_PHOTO_CHANGE_VERIFIED", boolInt3161(uC.FaceVerified))

	// First-time PUT setup (that side had no old value) must not invalidate,
	// audit, or notify.
	subE := uuid.New().String()
	userE := seed3161User(t, db, tenantID, orgID, subE, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userE).Update("id_photo_front", nil).Error)
	routerE := identityRouter3161(testutil.MakeCustomer(tenantID, subE), false)
	putFirstBody, err := json.Marshal(map[string]interface{}{"id_photo_front": "/uploads/media/first-front-e.jpg"})
	require.NoError(t, err)
	reqE := httptest.NewRequest(http.MethodPut, "/api/users/me", bytes.NewReader(putFirstBody))
	reqE.Header.Set("Content-Type", "application/json")
	wE := httptest.NewRecorder()
	routerE.ServeHTTP(wE, reqE)
	require.Equal(t, http.StatusOK, wE.Code, wE.Body.String())
	var uE models.User
	require.NoError(t, db.Where("id = ?", userE).First(&uE).Error)
	require.True(t, uE.FaceVerified, "first-time PUT must keep face_verified")
	require.NotNil(t, uE.FaceVerifyMethod, "first-time PUT must keep face_verify_method")
	require.NotNil(t, uE.FaceVerifiedAt, "first-time PUT must keep face_verified_at")
	require.Equal(t, int64(0), countAudit3161(t, db, userE, AuditActionIdentityInvalidated))
	require.Equal(t, int64(0), countNotify3161(t, db, userE))
	meReqE := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
	meWE := httptest.NewRecorder()
	routerE.ServeHTTP(meWE, meReqE)
	require.Equal(t, http.StatusOK, meWE.Code, meWE.Body.String())
	var meE struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(meWE.Body.Bytes(), &meE))
	require.Nil(t, meE.Data["identity_invalidated_at"], "first-time PUT must leave invalidation timestamp null")
	require.Nil(t, meE.Data["identity_invalidation_reason"], "first-time PUT must leave invalidation reason null")
}

// --- R2: order blocked after change + /users/me exposes invalidation --------

func TestIdentity3161R2OrderAfterChange(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3161b2c3d4e5")
	sub := uuid.New().String()
	userID := seed3161User(t, db, tenantID, orgID, sub, true, true, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_front": "/uploads/media/r2-front.jpg",
		"id_photo_back":  "/uploads/media/r2-back.jpg",
	}).Error)

	// Replace back through the real upload route.
	actor := testutil.MakeCustomer(tenantID, sub)
	router := identityRouter3161(actor, true)
	httpCode, body := uploadIDPhoto3161(t, router, "back")
	require.Equal(t, http.StatusOK, httpCode, body)

	orderInst := seedTierInstrument(t, db, tenantID, orgID, 6000, nil)
	orderActor := testutil.MakeOrderingCustomer(sub)
	orderRouter := identityRouter3161(orderActor, true)
	req := httptest.NewRequest(http.MethodPost, "/api/user/orders", bytes.NewReader(mustJSON3161(t, map[string]interface{}{
		"instrument_id": orderInst, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	orderRouter.ServeHTTP(w, req)
	var orderResp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &orderResp))
	emit3161(t, "ORDER_AFTER_CHANGE_HTTP", w.Code)
	emit3161(t, "ORDER_AFTER_CHANGE_CODE", orderResp.Code)
	reasons := reasonsOf3161(orderResp.Data)
	emit3161(t, "ORDER_AFTER_CHANGE_NOT_VERIFIED", boolInt3161(containsString3161(reasons, "not_verified")))

	// GET /api/users/me shows invalidation facts.
	getReq := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
	getW := httptest.NewRecorder()
	orderRouter.ServeHTTP(getW, getReq)
	require.Equal(t, http.StatusOK, getW.Code, getW.Body.String())
	var meResp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(getW.Body.Bytes(), &meResp))
	emit3161(t, "USERS_ME_NOT_VERIFIED", boolInt3161(meResp.Data["id_verify_status"] != "verified"))
	emit3161(t, "USERS_ME_INVALIDATED_AT", boolInt3161(meResp.Data["identity_invalidated_at"] != nil))
	emit3161(t, "USERS_ME_INVALIDATION_REASON", boolInt3161(meResp.Data["identity_invalidation_reason"] == "id_photo_back_changed"))

	// Verified user with no change: fields present and null.
	subD := uuid.New().String()
	seed3161User(t, db, tenantID, orgID, subD, true, true, 700)
	routerD := identityRouter3161(testutil.MakeOrderingCustomer(subD), false)
	reqD := httptest.NewRequest(http.MethodGet, "/api/users/me", nil)
	wD := httptest.NewRecorder()
	routerD.ServeHTTP(wD, reqD)
	require.Equal(t, http.StatusOK, wD.Code, wD.Body.String())
	var meD struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(wD.Body.Bytes(), &meD))
	_, present := meD.Data["identity_invalidated_at"]
	absent := present && meD.Data["identity_invalidated_at"] == nil
	emit3161(t, "USERS_ME_FIELD_ABSENT_VERIFIED", boolInt3161(absent))
}

func mustJSON3161(t *testing.T, v interface{}) []byte {
	t.Helper()
	raw, err := json.Marshal(v)
	require.NoError(t, err)
	return raw
}

func reasonsOf3161(data map[string]interface{}) []string {
	if data == nil {
		return nil
	}
	raw, ok := data["reasons"]
	if !ok {
		return nil
	}
	list, ok := raw.([]interface{})
	if !ok {
		return nil
	}
	out := make([]string, 0, len(list))
	for _, item := range list {
		if s, ok := item.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

func containsString3161(list []string, want string) bool {
	for _, s := range list {
		if s == want {
			return true
		}
	}
	return false
}

// --- R3: primary photo deletion invalidates verification --------------------

func TestIdentity3161R3DeleteInvalidate(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3161c3d4e5f6")

	subFront := uuid.New().String()
	userFront := seed3161User(t, db, tenantID, orgID, subFront, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userFront).Updates(map[string]interface{}{
		"id_photo_front": "/uploads/media/del-front.jpg",
		"id_photo_back":  "/uploads/media/del-back.jpg",
	}).Error)
	router := identityRouter3161(testutil.MakeCustomer(tenantID, subFront), false)
	httpCode, body := deleteIDPhoto3161(t, router, "front")
	require.Equal(t, http.StatusOK, httpCode, body)
	var u models.User
	require.NoError(t, db.Where("id = ?", userFront).First(&u).Error)
	emit3161(t, "DELETE_FRONT_VERIFIED", boolInt3161(u.FaceVerified))
	emit3161(t, "DELETE_FRONT_AUDIT", int(countAudit3161(t, db, userFront, AuditActionIdentityInvalidated)))
	emit3161(t, "DELETE_FRONT_NOTIFY", int(countNotify3161(t, db, userFront)))
	reason, _ := latestAuditReason3161(t, db, userFront)
	emit3161(t, "DELETE_FRONT_REASON", boolInt3161(reason == "id_photo_front_deleted"))

	// No old value: no audit and no notification.
	subMissing := uuid.New().String()
	userMissing := seed3161User(t, db, tenantID, orgID, subMissing, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userMissing).Updates(map[string]interface{}{
		"id_photo_front": nil, "id_photo_back": nil,
	}).Error)
	routerMissing := identityRouter3161(testutil.MakeCustomer(tenantID, subMissing), false)
	httpCode, body = deleteIDPhoto3161(t, routerMissing, "front")
	require.Equal(t, http.StatusOK, httpCode, body)
	missingClean := countAudit3161(t, db, userMissing, AuditActionIdentityInvalidated) == 0 && countNotify3161(t, db, userMissing) == 0
	emit3161(t, "DELETE_MISSING_NO_NOTIFY", boolInt3161(missingClean))

	subBack := uuid.New().String()
	userBack := seed3161User(t, db, tenantID, orgID, subBack, true, false, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userBack).Updates(map[string]interface{}{
		"id_photo_front": "/uploads/media/del2-front.jpg",
		"id_photo_back":  "/uploads/media/del2-back.jpg",
	}).Error)
	routerBack := identityRouter3161(testutil.MakeCustomer(tenantID, subBack), false)
	httpCode, body = deleteIDPhoto3161(t, routerBack, "back")
	require.Equal(t, http.StatusOK, httpCode, body)
	var uBack models.User
	require.NoError(t, db.Where("id = ?", userBack).First(&uBack).Error)
	emit3161(t, "DELETE_BACK_VERIFIED", boolInt3161(uBack.FaceVerified))
}

// --- R4: second document change resets verification and notifies -----------

func TestIdentity3161R4SecondDocNotify(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3161d4e5f6a7")

	// Replace.
	subReplace := uuid.New().String()
	userReplace := seed3161User(t, db, tenantID, orgID, subReplace, true, true, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userReplace).Update("id_photo_other", "/uploads/media/old-other-1.jpg").Error)
	router := identityRouter3161(testutil.MakeCustomer(tenantID, subReplace), false)
	httpCode, body := uploadIDPhoto3161(t, router, "other")
	require.Equal(t, http.StatusOK, httpCode, body)
	var u models.User
	require.NoError(t, db.Where("id = ?", userReplace).First(&u).Error)
	emit3161(t, "SECOND_DOC_REPLACE_VERIFIED", boolInt3161(u.IdPhotoOtherVerified))
	emit3161(t, "SECOND_DOC_REPLACE_NOTIFY", int(countNotify3161(t, db, userReplace)))

	// Delete.
	subDelete := uuid.New().String()
	userDelete := seed3161User(t, db, tenantID, orgID, subDelete, true, true, 700)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userDelete).Update("id_photo_other", "/uploads/media/old-other-2.jpg").Error)
	routerDelete := identityRouter3161(testutil.MakeCustomer(tenantID, subDelete), false)
	httpCode, body = deleteIDPhoto3161(t, routerDelete, "other")
	require.Equal(t, http.StatusOK, httpCode, body)
	var uDel models.User
	require.NoError(t, db.Where("id = ?", userDelete).First(&uDel).Error)
	emit3161(t, "SECOND_DOC_DELETE_VERIFIED", boolInt3161(uDel.IdPhotoOtherVerified))
	emit3161(t, "SECOND_DOC_DELETE_NOTIFY", int(countNotify3161(t, db, userDelete)))

	// First upload: no notification.
	subFirst := uuid.New().String()
	userFirst := seed3161User(t, db, tenantID, orgID, subFirst, true, false, 700)
	routerFirst := identityRouter3161(testutil.MakeCustomer(tenantID, subFirst), false)
	httpCode, body = uploadIDPhoto3161(t, routerFirst, "other")
	require.Equal(t, http.StatusOK, httpCode, body)
	emit3161(t, "SECOND_DOC_FIRST_NO_NOTIFY", boolInt3161(countNotify3161(t, db, userFirst) == 0))
}

func postOrder3161(t *testing.T, method, path string, router *gin.Engine, body map[string]interface{}) (int, int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(method, path, bytes.NewReader(mustJSON3161(t, body)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return w.Code, resp.Code, resp.Data
}

// --- R5: reduced tier requires an approved second document -----------------

func TestIdentity3161R5ReducedGate(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3161e5f6a7b8")

	// User A: verified primary identity but second document not approved.
	subA := uuid.New().String()
	userA := seed3161User(t, db, tenantID, orgID, subA, true, false, 700)
	gA := seedEligibleGuarantors(t, db, userA)
	routerA := identityRouter3161(testutil.MakeOrderingCustomer(subA), true)

	inst := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, data := postOrder3161(t, http.MethodPost, "/api/user/orders", routerA, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced",
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	emit3161(t, "REDUCED_NO_DOC_CODE", code)
	emit3161(t, "REDUCED_NO_DOC_REASON", boolInt3161(containsString3161(reasonsOf3161(data), "second_doc_not_verified")))
	emit3161(t, "REDUCED_NO_DOC_ORDERS", int(orderRows3171(t, db, userA)))

	inst = seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, _ = postOrder3161(t, http.MethodPost, "/api/user/orders", routerA, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced", "guarantor_ids": gA,
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	emit3161(t, "REDUCED_NO_DOC_WITH_GUARANTORS_CODE", code)

	inst = seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, _ = postOrder3161(t, http.MethodPost, "/api/user/orders", routerA, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced", "deposit_credit_path": "internal", "guarantor_ids": gA,
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	emit3161(t, "REDUCED_INTERNAL_SPOOF_CODE", code)

	instA := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, _ = postOrder3161(t, http.MethodPost, "/api/user/orders/batch", routerA, map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instA, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
		"deposit_tier": "reduced", "guarantor_ids": gA,
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	emit3161(t, "REDUCED_BATCH_NO_DOC_CODE", code)
	emit3161(t, "REDUCED_BATCH_NO_DOC_ORDERS", int(orderRows3171(t, db, userA)))

	// User B: second document approved.
	subB := uuid.New().String()
	userB := seed3161User(t, db, tenantID, orgID, subB, true, true, 700)
	gB := seedEligibleGuarantors(t, db, userB)
	routerB := identityRouter3161(testutil.MakeOrderingCustomer(subB), true)

	inst = seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, data = postOrder3161(t, http.MethodPost, "/api/user/orders", routerB, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced", "guarantor_ids": gB,
	})
	require.Equal(t, http.StatusCreated, httpCode, data)
	emit3161(t, "REDUCED_WITH_DOC_CODE", code)
	var order models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", userB, inst).First(&order).Error)
	emit3161(t, "REDUCED_DEPOSIT_YUAN", int(order.Deposit.ToYuan()))
	var links int64
	require.NoError(t, db.Model(&models.OrderGuarantor{}).Where("order_id = ?", order.ID).Count(&links).Error)
	emit3161(t, "REDUCED_GUARANTOR_LINKS", int(links))

	// With approved second doc but no guarantors → 40002 (gate order proof).
	inst = seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, _ = postOrder3161(t, http.MethodPost, "/api/user/orders", routerB, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced",
	})
	assert.Equal(t, http.StatusBadRequest, httpCode)
	emit3161(t, "REDUCED_MISSING_GUARANTOR_CODE", code)
}

// --- R6: creditPath fixed to payscore for single and batch -----------------

func TestIdentity3161R6CreditPathFixed(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3161f6a7b8c9")
	sub := uuid.New().String()
	userID := seed3161User(t, db, tenantID, orgID, sub, true, true, 700)
	guarantors := seedEligibleGuarantors(t, db, userID)
	router := identityRouter3161(testutil.MakeOrderingCustomer(sub), true)

	inst := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, data := postOrder3161(t, http.MethodPost, "/api/user/orders", router, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced", "deposit_credit_path": "internal", "guarantor_ids": guarantors,
	})
	require.Equal(t, http.StatusCreated, httpCode, data)
	require.Equal(t, 20000, code)
	var single models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", userID, inst).First(&single).Error)
	emit3161(t, "SINGLE_CREDITPATH_STORED_PAYSCORE", boolInt3161(single.DepositCreditPath == models.DepositCreditPathPayscore))

	instBatch := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	httpCode, code, data = postOrder3161(t, http.MethodPost, "/api/user/orders/batch", router, map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instBatch, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
		"deposit_tier": "reduced", "deposit_credit_path": "internal", "guarantor_ids": guarantors,
	})
	require.Equal(t, http.StatusCreated, httpCode, data)
	require.Equal(t, 20000, code)
	var batchOrder models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", userID, instBatch).First(&batchOrder).Error)
	emit3161(t, "BATCH_CREDITPATH_STORED_PAYSCORE", boolInt3161(batchOrder.DepositCreditPath == models.DepositCreditPathPayscore))
}

// --- R7: full tier unaffected, credit score not a criterion ----------------

func TestIdentity3161R7FullTierCredit(t *testing.T) {
	db, _ := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("31617a7b8c9d")

	subH := uuid.New().String()
	seed3161User(t, db, tenantID, orgID, subH, true, false, 700)
	routerH := identityRouter3161(testutil.MakeOrderingCustomer(subH), true)
	inst := seedTierInstrument(t, db, tenantID, orgID, 6000, ptrFloat(1000))
	httpCode, code, data := postOrder3161(t, http.MethodPost, "/api/user/orders", routerH, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "full",
	})
	require.Equal(t, http.StatusCreated, httpCode, data)
	emit3161(t, "FULL_NO_DOC_CODE", code)
	var order models.Order
	require.NoError(t, db.Where("user_id = ? AND instrument_id = ?", func() string {
		var u models.User
		require.NoError(t, db.Where("iam_sub = ?", subH).First(&u).Error)
		return u.ID
	}(), inst).First(&order).Error)
	emit3161(t, "FULL_NO_DOC_DEPOSIT_YUAN", int(order.Deposit.ToYuan()))

	// Credit score 0: reduced with approved second doc + guarantors passes;
	// without second doc fails with 40313.
	subI := uuid.New().String()
	userI := seed3161User(t, db, tenantID, orgID, subI, true, true, 0)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userI).Update("credit_score", 0).Error)
	gI := seedEligibleGuarantors(t, db, userI)
	routerI := identityRouter3161(testutil.MakeOrderingCustomer(subI), true)
	inst = seedTierInstrument(t, db, tenantID, orgID, 6000, ptrFloat(1000))
	httpCode, code, data = postOrder3161(t, http.MethodPost, "/api/user/orders", routerI, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced", "guarantor_ids": gI,
	})
	require.Equal(t, http.StatusCreated, httpCode, data)
	emit3161(t, "CRED_ZERO_REDUCED_WITH_DOC_CODE", code)

	subJ := uuid.New().String()
	userJ := seed3161User(t, db, tenantID, orgID, subJ, true, false, 0)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userJ).Update("credit_score", 0).Error)
	gJ := seedEligibleGuarantors(t, db, userJ)
	routerJ := identityRouter3161(testutil.MakeOrderingCustomer(subJ), true)
	inst = seedTierInstrument(t, db, tenantID, orgID, 6000, ptrFloat(1000))
	httpCode, code, _ = postOrder3161(t, http.MethodPost, "/api/user/orders", routerJ, map[string]interface{}{
		"instrument_id": inst, "start_date": "2026-12-15", "end_date": "2026-12-20",
		"deposit_tier": "reduced", "guarantor_ids": gJ,
	})
	assert.Equal(t, http.StatusForbidden, httpCode)
	emit3161(t, "CRED_ZERO_REDUCED_NO_DOC_CODE", code)
}

// --- R8: existing orders are exempt from identity re-verification ----------

func TestIdentity3161R8ExistingOrderExempt(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	testfixtures.SetupWechatPayMock(t)

	db := database.GetDB()
	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: orgID,
		Username: "u-r8-" + userID[:8], Status: "active",
		FaceVerified: true, IdPhotoFront: strPtr3161("/uploads/media/r8-front.jpg"),
		IdPhotoBack: strPtr3161("/uploads/media/r8-back.jpg"),
	}).Error)
	setupRenewalIAMStub(t, userID, "openid-r8-3161")

	_, orderID := setupRenewalOrder(t, tenantID, userID, orgID, 0)

	var before models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&before).Error)
	beforeStatus := before.Status
	beforeTier := before.DepositTier
	beforeDeposit := before.Deposit
	beforeUpdated := before.UpdatedAt

	// #3831: deleting an ID photo while an in-lease order exists is blocked by
	// the #3561 rental guard (409/40900) with zero side effects.
	deleteRouter := identityRouter3161(testutil.MakeCustomer(tenantID, userID), false)
	httpCode, body := deleteIDPhoto3161(t, deleteRouter, "back")
	require.Equal(t, http.StatusConflict, httpCode, body)

	var blocked struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal([]byte(body), &blocked), body)
	emit3161(t, "EXISTING_ORDER_DELETE_BLOCKED", boolInt3161(
		blocked.Code == unreturnedRentalCode && blocked.Message == unreturnedRentalDeleteMessage))
	require.Equal(t, unreturnedRentalCode, blocked.Code, body)
	require.Equal(t, unreturnedRentalDeleteMessage, blocked.Message, body)

	var blockedUser models.User
	require.NoError(t, db.Where("id = ?", userID).First(&blockedUser).Error)
	photoUnchanged := blockedUser.FaceVerified &&
		blockedUser.IdPhotoFront != nil && *blockedUser.IdPhotoFront == "/uploads/media/r8-front.jpg" &&
		blockedUser.IdPhotoBack != nil && *blockedUser.IdPhotoBack == "/uploads/media/r8-back.jpg" &&
		countAudit3161(t, db, userID, AuditActionIdentityInvalidated) == 0 &&
		countNotify3161(t, db, userID) == 0
	emit3161(t, "EXISTING_ORDER_PHOTO_UNCHANGED", boolInt3161(photoUnchanged))
	require.True(t, photoUnchanged, "blocked delete must not modify photos, verification, audit, or notification")

	// #3831: the legal path for identity invalidation while in lease is a
	// replacement upload (POST /api/user/id-photo), which is not blocked by the
	// delete guard. The existing order must stay exempt from re-verification.
	upCode, upBody := uploadIDPhoto3161(t, deleteRouter, "back")
	require.Equal(t, http.StatusOK, upCode, upBody)
	var uploadedUser models.User
	require.NoError(t, db.Where("id = ?", userID).First(&uploadedUser).Error)
	replaceInvalidated := !uploadedUser.FaceVerified &&
		uploadedUser.IdPhotoBack != nil && *uploadedUser.IdPhotoBack != "" &&
		*uploadedUser.IdPhotoBack != "/uploads/media/r8-back.jpg" &&
		countAudit3161(t, db, userID, AuditActionIdentityInvalidated) == 1
	emit3161(t, "EXISTING_ORDER_REPLACE_INVALIDATED", boolInt3161(replaceInvalidated))
	require.True(t, replaceInvalidated, "replacement upload must invalidate primary identity")

	var after models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&after).Error)
	rowUnchanged := after.Status == beforeStatus && after.DepositTier == beforeTier &&
		after.Deposit == beforeDeposit && after.UpdatedAt.Equal(beforeUpdated)
	emit3161(t, "EXISTING_ORDER_ROW_UNCHANGED", boolInt3161(rowUnchanged))

	router := renewalRouter(tenantID, userID)
	req := httptest.NewRequest(http.MethodPost, "/api/orders/"+orderID+"/renewal/confirm",
		bytes.NewReader(mustJSON3161(t, map[string]interface{}{"additional_days": 3})))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	emit3161(t, "EXISTING_ORDER_RENEWAL_CODE", resp.Code)

	gateBlocked := resp.Code == BIZNeedIdentity || resp.Code == BIZNeedSecondDoc
	emit3161(t, "EXISTING_ORDER_PAY_GATE_EXIT", boolInt3161(gateBlocked))
	// Sanity: route-level 403 on identity gate would have failed the renewal.
	require.Equal(t, 20000, resp.Code, fmt.Sprintf("renewal must stay exempt: %s", w.Body.String()))
}
