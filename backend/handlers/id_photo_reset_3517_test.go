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

// #3517 integration tests. Tokens are emitted as `#3517 NAME=<n>` and picked
// up by scripts/verify-3517.sh into docs/evidence/3517/R*.txt.

func emit3517(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("#3517 %s=%d", name, v)
}

type fixture3517 struct {
	db       *gorm.DB
	tenantID string
	orgID    string
}

func newFixture3517(t *testing.T) *fixture3517 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	return &fixture3517{
		db:       db,
		tenantID: uuid.New().String(),
		orgID:    uuid.New().String(),
	}
}

type user3517 struct {
	ID  string
	Sub string
}

func strPtr3517(s string) *string { return &s }

// seedUser creates a local user. front/back/other empty leaves the column nil.
func (f *fixture3517) seedUser(t *testing.T, faceVerified, otherVerified, coreInfo bool, front, back, other string) user3517 {
	t.Helper()
	id := uuid.New().String()
	sub := uuid.New().String()
	u := models.User{
		ID: id, IAMSub: sub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "u3517-" + id[:8], Name: "3517 user", Status: "active",
		Role: "USER", IsShadow: false,
		FaceVerified: faceVerified, IdPhotoOtherVerified: otherVerified,
	}
	if faceVerified {
		method := "manual"
		now := time.Now()
		u.FaceVerifyMethod = &method
		u.FaceVerifiedAt = &now
	}
	if coreInfo {
		u.RealName = strPtr3517("张三")
		u.IdCardNo = strPtr3517("110101199001011234")
	}
	if front != "" {
		u.IdPhotoFront = strPtr3517(front)
	}
	if back != "" {
		u.IdPhotoBack = strPtr3517(back)
	}
	if other != "" {
		u.IdPhotoOther = strPtr3517(other)
	}
	require.NoError(t, f.db.Create(&u).Error)
	return user3517{ID: id, Sub: sub}
}

func (f *fixture3517) seedBatch(t *testing.T, userID, kind, status, reason string, at time.Time) string {
	t.Helper()
	b := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: at, CreatedAt: at,
	}
	if reason != "" {
		b.RejectReason = &reason
	}
	require.NoError(t, f.db.Create(&b).Error)
	return b.ID
}

func (f *fixture3517) loadUser(t *testing.T, userID string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, f.db.Where("id = ?", userID).First(&u).Error)
	return u
}

func (f *fixture3517) countAudit(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, f.db.Model(&models.AuditLog{}).
		Where("user_id = ? AND action = ?", userID, AuditActionIdentityInvalidated).
		Count(&n).Error)
	return n
}

func (f *fixture3517) countNotify(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, f.db.Model(&models.Notification{}).
		Where("user_id = ? AND type = ?", userID, "id_verify").Count(&n).Error)
	return n
}

func (f *fixture3517) latestAuditReason(t *testing.T, userID string) string {
	t.Helper()
	var log models.AuditLog
	require.NoError(t, f.db.Where("user_id = ? AND action = ?", userID, AuditActionIdentityInvalidated).
		Order("created_at DESC, details DESC").First(&log).Error)
	reason := ""
	if log.Details != nil {
		var details struct {
			Reason string `json:"reason"`
		}
		if json.Unmarshal([]byte(*log.Details), &details) == nil {
			reason = details.Reason
		}
	}
	return reason
}

func (f *fixture3517) loadBatch(t *testing.T, batchID string) models.FaceCaptureBatch {
	t.Helper()
	var b models.FaceCaptureBatch
	require.NoError(t, f.db.Where("id = ?", batchID).First(&b).Error)
	return b
}

func (f *fixture3517) countBatches(t *testing.T, userID, kind, status string) int64 {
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

func reasonIs3517(b models.FaceCaptureBatch, want string) bool {
	return b.RejectReason != nil && *b.RejectReason == want
}

func router3517(actor testutil.TestActor) *gin.Engine {
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	mgmt := &UserManagementHandler{}
	router.POST("/api/user/id-photo", onboarding.UploadIDPhoto)
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.GET("/api/users/me", staff.GetCurrentUser)
	router.PUT("/api/users/me", staff.UpdateCurrentUser)
	router.POST("/api/admin/user-management/:id/id-photo", onboarding.AdminUploadIDPhoto)
	router.DELETE("/api/admin/user-management/:id/id-photo", onboarding.AdminDeleteIdPhoto)
	router.PUT("/api/admin/user-management/:id", mgmt.Update)
	return router
}

func uploadPhoto3517(t *testing.T, router *gin.Engine, path, side string) (int, string) {
	t.Helper()
	body, ctype := uploadForm(side)
	req := httptest.NewRequest(http.MethodPost, path, body)
	req.Header.Set("Content-Type", ctype)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func deletePhoto3517(t *testing.T, router *gin.Engine, path, side string) (int, string) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, path+"?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func putJSON3517(t *testing.T, router *gin.Engine, path string, body map[string]interface{}) (int, string) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code, w.Body.String()
}

func getUsersMe3517(t *testing.T, router *gin.Engine) map[string]interface{} {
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

func installIAMSuccessMock3517(t *testing.T) {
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

func primaryResetProbe3517(t *testing.T, db *gorm.DB, userID string) bool {
	t.Helper()
	var u models.User
	require.NoError(t, db.Where("id = ?", userID).First(&u).Error)
	return !u.FaceVerified && u.FaceVerifyMethod == nil && u.FaceVerifiedAt == nil
}

// --- R1: customer upload/delete resets verification and keeps second_doc ----

func Test_ZZZ3517_TestUserIdPhotoReset3517(t *testing.T) {
	f := newFixture3517(t)
	now := time.Now()

	// U1: verified user replaces front/back → reset + invalidated batch + second_doc kept.
	u1ok := true
	for _, side := range []string{"front", "back"} {
		u := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
		reg := f.seedBatch(t, u.ID, "registration", "pending", "", now.Add(-2*time.Hour))
		sec := f.seedBatch(t, u.ID, "second_doc", "pending", "", now.Add(-time.Hour))
		router := router3517(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := uploadPhoto3517(t, router, "/api/user/id-photo", side)
		require.Equal(t, http.StatusOK, code, body)
		reset := primaryResetProbe3517(t, f.db, u.ID)
		audit := f.countAudit(t, u.ID) == 1 && f.latestAuditReason(t, u.ID) == "id_photo_"+side+"_changed"
		notify := f.countNotify(t, u.ID) == 1
		regB := f.loadBatch(t, reg)
		secB := f.loadBatch(t, sec)
		batchesOK := regB.Status == "rejected" && reasonIs3517(regB, identityInvalidationBatchRejectReason) &&
			secB.Status == "pending"
		loaded := f.loadUser(t, u.ID)
		derived := deriveIdVerifyStatus(f.db, &loaded) == IdVerifyStatusUploaded
		if !(reset && audit && notify && batchesOK && derived) {
			t.Logf("U1 side=%s reset=%v audit=%v notify=%v batchesOK=%v derived=%v", side, reset, audit, notify, batchesOK, derived)
			u1ok = false
		}
	}
	emit3517(t, "U1_REPLACE_RESET", u1ok)

	// U2: verified user deletes front/back → reset + derived none.
	u2ok := true
	for _, side := range []string{"front", "back"} {
		u := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
		reg := f.seedBatch(t, u.ID, "registration", "pending", "", now.Add(-2*time.Hour))
		sec := f.seedBatch(t, u.ID, "second_doc", "pending", "", now.Add(-time.Hour))
		router := router3517(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := deletePhoto3517(t, router, "/api/user/id-photo", side)
		require.Equal(t, http.StatusOK, code, body)
		reset := primaryResetProbe3517(t, f.db, u.ID)
		audit := f.countAudit(t, u.ID) == 1 && f.latestAuditReason(t, u.ID) == "id_photo_"+side+"_deleted"
		notify := f.countNotify(t, u.ID) == 1
		regB := f.loadBatch(t, reg)
		secB := f.loadBatch(t, sec)
		batchesOK := regB.Status == "rejected" && reasonIs3517(regB, identityInvalidationBatchRejectReason) &&
			secB.Status == "pending"
		loaded := f.loadUser(t, u.ID)
		derived := deriveIdVerifyStatus(f.db, &loaded) == IdVerifyStatusNone
		if !(reset && audit && notify && batchesOK && derived) {
			t.Logf("U2 side=%s reset=%v audit=%v notify=%v batchesOK=%v derived=%v", side, reset, audit, notify, batchesOK, derived)
			u2ok = false
		}
	}
	emit3517(t, "U2_DELETE_NONE", u2ok)

	// U3: replace second document keeps face_verified and pending face batch.
	u3 := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
	reg3 := f.seedBatch(t, u3.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec3 := f.seedBatch(t, u3.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router3 := router3517(testutil.MakeCustomer(f.tenantID, u3.Sub))
	code, body := uploadPhoto3517(t, router3, "/api/user/id-photo", "other")
	require.Equal(t, http.StatusOK, code, body)
	loaded3 := f.loadUser(t, u3.ID)
	reg3B := f.loadBatch(t, reg3)
	sec3B := f.loadBatch(t, sec3)
	u3ok := loaded3.FaceVerified && loaded3.FaceVerifyMethod != nil && loaded3.FaceVerifiedAt != nil &&
		!loaded3.IdPhotoOtherVerified && f.countAudit(t, u3.ID) == 0 &&
		reg3B.Status == "pending" && sec3B.Status == "pending" &&
		deriveIdVerifyStatus(f.db, &loaded3) == IdVerifyStatusVerified
	emit3517(t, "U3_OTHER_REPLACE_SAFE", u3ok)

	// U4: delete second document keeps face_verified, clears other, rejects second_doc.
	u4 := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
	reg4 := f.seedBatch(t, u4.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec4 := f.seedBatch(t, u4.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router4 := router3517(testutil.MakeCustomer(f.tenantID, u4.Sub))
	code, body = deletePhoto3517(t, router4, "/api/user/id-photo", "other")
	require.Equal(t, http.StatusOK, code, body)
	loaded4 := f.loadUser(t, u4.ID)
	reg4B := f.loadBatch(t, reg4)
	sec4B := f.loadBatch(t, sec4)
	otherCleared := loaded4.IdPhotoOther == nil || *loaded4.IdPhotoOther == ""
	u4ok := loaded4.FaceVerified && loaded4.FaceVerifyMethod != nil && loaded4.FaceVerifiedAt != nil &&
		!loaded4.IdPhotoOtherVerified && otherCleared && f.countAudit(t, u4.ID) == 0 &&
		reg4B.Status == "pending" && sec4B.Status == "rejected" &&
		deriveIdVerifyStatus(f.db, &loaded4) == IdVerifyStatusVerified
	emit3517(t, "U4_OTHER_DELETE_SAFE", u4ok)

	// U5: pre-auth first upload (both sides) has no invalidation/audit/notify.
	u5 := f.seedUser(t, false, false, false, "", "", "")
	router5 := router3517(testutil.MakeCustomer(f.tenantID, u5.Sub))
	code, body = uploadPhoto3517(t, router5, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	code, body = uploadPhoto3517(t, router5, "/api/user/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	loaded5 := f.loadUser(t, u5.ID)
	u5ok := !loaded5.FaceVerified && loaded5.FaceVerifyMethod == nil && loaded5.FaceVerifiedAt == nil &&
		f.countAudit(t, u5.ID) == 0 && f.countNotify(t, u5.ID) == 0 &&
		f.countBatches(t, u5.ID, "", "") == 0 &&
		deriveIdVerifyStatus(f.db, &loaded5) == IdVerifyStatusUploaded
	emit3517(t, "U5_PREAUTH_FIRST_UPLOAD", u5ok)

	// U6: pre-auth replace/delete with old value still invalidates and audits.
	u6 := f.seedUser(t, false, false, false, "old-front-3517.jpg", "old-back-3517.jpg", "")
	router6 := router3517(testutil.MakeCustomer(f.tenantID, u6.Sub))
	code, body = uploadPhoto3517(t, router6, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	replaceOK := f.countAudit(t, u6.ID) == 1 &&
		f.latestAuditReason(t, u6.ID) == "id_photo_front_changed" &&
		f.countNotify(t, u6.ID) == 1
	// Use a fresh user for delete.
	u6del := f.seedUser(t, false, false, false, "old-front-3517.jpg", "old-back-3517.jpg", "")
	router6del := router3517(testutil.MakeCustomer(f.tenantID, u6del.Sub))
	code, body = deletePhoto3517(t, router6del, "/api/user/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	loaded6del := f.loadUser(t, u6del.ID)
	deleteOK := f.countAudit(t, u6del.ID) == 1 &&
		f.latestAuditReason(t, u6del.ID) == "id_photo_back_deleted" &&
		f.countNotify(t, u6del.ID) == 1 &&
		!loaded6del.FaceVerified &&
		deriveIdVerifyStatus(f.db, &loaded6del) == IdVerifyStatusNone
	// Replacing on an unverified user also resets (face already false).
	u6reset := f.seedUser(t, true, false, false, "old-front-3517.jpg", "old-back-3517.jpg", "")
	router6reset := router3517(testutil.MakeCustomer(f.tenantID, u6reset.Sub))
	code, body = uploadPhoto3517(t, router6reset, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	resetUnverified := primaryResetProbe3517(t, f.db, u6reset.ID)
	emit3517(t, "U6_PREAUTH_REPLACE_DELETE", replaceOK && deleteOK && resetUnverified)
}

// --- R2: admin upload/delete resets verification ----------------------------

func Test_ZZZ3517_TestAdminIdPhotoReset3517(t *testing.T) {
	f := newFixture3517(t)
	now := time.Now()
	admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
	router := router3517(admin)

	// A1: admin upload replaces front.
	u1 := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
	reg1 := f.seedBatch(t, u1.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec1 := f.seedBatch(t, u1.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	code, body := uploadPhoto3517(t, router, "/api/admin/user-management/"+u1.ID+"/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	loaded1 := f.loadUser(t, u1.ID)
	reg1B := f.loadBatch(t, reg1)
	sec1B := f.loadBatch(t, sec1)
	a1 := primaryResetProbe3517(t, f.db, u1.ID) &&
		f.countAudit(t, u1.ID) == 1 && f.latestAuditReason(t, u1.ID) == "id_photo_front_changed" &&
		f.countNotify(t, u1.ID) == 1 &&
		reg1B.Status == "rejected" && reasonIs3517(reg1B, identityInvalidationBatchRejectReason) &&
		sec1B.Status == "pending" &&
		deriveIdVerifyStatus(f.db, &loaded1) == IdVerifyStatusUploaded
	emit3517(t, "A1_ADMIN_UPLOAD_RESET", a1)

	// A2: admin deletes back.
	u2 := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
	reg2 := f.seedBatch(t, u2.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec2 := f.seedBatch(t, u2.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	code, body = deletePhoto3517(t, router, "/api/admin/user-management/"+u2.ID+"/id-photo", "back")
	require.Equal(t, http.StatusOK, code, body)
	loaded2 := f.loadUser(t, u2.ID)
	reg2B := f.loadBatch(t, reg2)
	sec2B := f.loadBatch(t, sec2)
	a2 := primaryResetProbe3517(t, f.db, u2.ID) &&
		f.countAudit(t, u2.ID) == 1 && f.latestAuditReason(t, u2.ID) == "id_photo_back_deleted" &&
		f.countNotify(t, u2.ID) == 1 &&
		reg2B.Status == "rejected" && reasonIs3517(reg2B, identityInvalidationBatchRejectReason) &&
		sec2B.Status == "pending" &&
		(loaded2.IdPhotoBack == nil || *loaded2.IdPhotoBack == "") &&
		deriveIdVerifyStatus(f.db, &loaded2) == IdVerifyStatusNone
	emit3517(t, "A2_ADMIN_DELETE_NONE", a2)

	// A3: admin deletes other → face stays verified; second_doc rejected.
	u3 := f.seedUser(t, true, true, true, "old-front-3517.jpg", "old-back-3517.jpg", "old-other-3517.jpg")
	reg3 := f.seedBatch(t, u3.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec3 := f.seedBatch(t, u3.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	code, body = deletePhoto3517(t, router, "/api/admin/user-management/"+u3.ID+"/id-photo", "other")
	require.Equal(t, http.StatusOK, code, body)
	loaded3 := f.loadUser(t, u3.ID)
	reg3B := f.loadBatch(t, reg3)
	sec3B := f.loadBatch(t, sec3)
	otherCleared3 := loaded3.IdPhotoOther == nil || *loaded3.IdPhotoOther == ""
	a3 := loaded3.FaceVerified && loaded3.FaceVerifyMethod != nil && loaded3.FaceVerifiedAt != nil &&
		!loaded3.IdPhotoOtherVerified && otherCleared3 && f.countAudit(t, u3.ID) == 0 &&
		reg3B.Status == "pending" && sec3B.Status == "rejected" &&
		deriveIdVerifyStatus(f.db, &loaded3) == IdVerifyStatusVerified
	emit3517(t, "A3_ADMIN_OTHER_SAFE", a3)
}

// --- R3: PUT /api/users/me and PUT /api/admin/user-management/:id ------------

func Test_ZZZ3517_TestUpdateCurrentUserAndAdminUpdateIdPhotoReset3517(t *testing.T) {
	f := newFixture3517(t)
	installIAMSuccessMock3517(t)
	now := time.Now()

	// P1: PUT /api/users/me replaces back.
	u1 := f.seedUser(t, true, true, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "id_photos/other-3517.jpg")
	reg1 := f.seedBatch(t, u1.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec1 := f.seedBatch(t, u1.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router1 := router3517(testutil.MakeCustomer(f.tenantID, u1.Sub))
	code, body := putJSON3517(t, router1, "/api/users/me", map[string]interface{}{"id_photo_back": "id_photos/new-back-3517.jpg"})
	require.Equal(t, http.StatusOK, code, body)
	loaded1 := f.loadUser(t, u1.ID)
	reg1B := f.loadBatch(t, reg1)
	sec1B := f.loadBatch(t, sec1)
	p1 := primaryResetProbe3517(t, f.db, u1.ID) &&
		f.countAudit(t, u1.ID) == 1 && f.latestAuditReason(t, u1.ID) == "id_photo_back_changed" &&
		f.countNotify(t, u1.ID) == 1 &&
		reg1B.Status == "rejected" && reasonIs3517(reg1B, identityInvalidationBatchRejectReason) &&
		sec1B.Status == "pending" &&
		deriveIdVerifyStatus(f.db, &loaded1) == IdVerifyStatusUploaded
	emit3517(t, "P1_PUT_REPLACE_RESET", p1)

	// P2: same-value resubmission is a no-op.
	u2 := f.seedUser(t, true, false, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	reg2 := f.seedBatch(t, u2.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec2 := f.seedBatch(t, u2.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router2 := router3517(testutil.MakeCustomer(f.tenantID, u2.Sub))
	code, body = putJSON3517(t, router2, "/api/users/me", map[string]interface{}{
		"id_photo_front": "/uploads/media/id_photos/front-3517.jpg",
		"id_photo_back":  "/uploads/media/id_photos/back-3517.jpg",
	})
	require.Equal(t, http.StatusOK, code, body)
	loaded2 := f.loadUser(t, u2.ID)
	reg2B := f.loadBatch(t, reg2)
	sec2B := f.loadBatch(t, sec2)
	p2 := loaded2.FaceVerified && loaded2.FaceVerifyMethod != nil && loaded2.FaceVerifiedAt != nil &&
		f.countAudit(t, u2.ID) == 0 && f.countNotify(t, u2.ID) == 0 &&
		reg2B.Status == "pending" && sec2B.Status == "pending" &&
		f.countBatches(t, u2.ID, IdentityReviewKind, "pending") == 0 &&
		deriveIdVerifyStatus(f.db, &loaded2) == IdVerifyStatusVerified
	emit3517(t, "P2_PUT_SAME_KEEP", p2)

	// P3: explicit clear of front resets and derives none.
	u3 := f.seedUser(t, true, false, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	reg3 := f.seedBatch(t, u3.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec3 := f.seedBatch(t, u3.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router3 := router3517(testutil.MakeCustomer(f.tenantID, u3.Sub))
	code, body = putJSON3517(t, router3, "/api/users/me", map[string]interface{}{"id_photo_front": ""})
	require.Equal(t, http.StatusOK, code, body)
	loaded3 := f.loadUser(t, u3.ID)
	reg3B := f.loadBatch(t, reg3)
	sec3B := f.loadBatch(t, sec3)
	p3 := primaryResetProbe3517(t, f.db, u3.ID) &&
		f.countAudit(t, u3.ID) == 1 && f.latestAuditReason(t, u3.ID) == "id_photo_front_deleted" &&
		f.countNotify(t, u3.ID) == 1 &&
		reg3B.Status == "rejected" && reasonIs3517(reg3B, identityInvalidationBatchRejectReason) &&
		sec3B.Status == "pending" &&
		(loaded3.IdPhotoFront == nil || *loaded3.IdPhotoFront == "") &&
		deriveIdVerifyStatus(f.db, &loaded3) == IdVerifyStatusNone
	emit3517(t, "P3_PUT_CLEAR_NONE", p3)

	// P4: id_photo_other is ignored and never clears face_verified.
	u4 := f.seedUser(t, true, true, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "id_photos/other-3517.jpg")
	reg4 := f.seedBatch(t, u4.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec4 := f.seedBatch(t, u4.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router4 := router3517(testutil.MakeCustomer(f.tenantID, u4.Sub))
	code, body = putJSON3517(t, router4, "/api/users/me", map[string]interface{}{"id_photo_other": "id_photos/new-other-3517.jpg"})
	require.Equal(t, http.StatusOK, code, body)
	loaded4 := f.loadUser(t, u4.ID)
	reg4B := f.loadBatch(t, reg4)
	sec4B := f.loadBatch(t, sec4)
	p4 := loaded4.FaceVerified && loaded4.FaceVerifyMethod != nil && loaded4.FaceVerifiedAt != nil &&
		f.countAudit(t, u4.ID) == 0 && f.countNotify(t, u4.ID) == 0 &&
		reg4B.Status == "pending" && sec4B.Status == "pending" &&
		loaded4.IdPhotoOther != nil && *loaded4.IdPhotoOther == "id_photos/other-3517.jpg" &&
		deriveIdVerifyStatus(f.db, &loaded4) == IdVerifyStatusVerified
	emit3517(t, "P4_PUT_OTHER_SAFE", p4)

	// P5: admin PUT replaces front.
	u5 := f.seedUser(t, true, false, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	reg5 := f.seedBatch(t, u5.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec5 := f.seedBatch(t, u5.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
	router5 := router3517(admin)
	code, body = putJSON3517(t, router5, "/api/admin/user-management/"+u5.ID, map[string]interface{}{
		"id_photo_front": "/uploads/media/id_photos/admin-new-front-3517.jpg",
	})
	require.Equal(t, http.StatusOK, code, body)
	loaded5 := f.loadUser(t, u5.ID)
	reg5B := f.loadBatch(t, reg5)
	sec5B := f.loadBatch(t, sec5)
	p5 := primaryResetProbe3517(t, f.db, u5.ID) &&
		f.countAudit(t, u5.ID) == 1 && f.latestAuditReason(t, u5.ID) == "id_photo_front_changed" &&
		f.countNotify(t, u5.ID) == 1 &&
		reg5B.Status == "rejected" && reasonIs3517(reg5B, identityInvalidationBatchRejectReason) &&
		sec5B.Status == "pending" &&
		loaded5.IdPhotoFront != nil && *loaded5.IdPhotoFront == "id_photos/admin-new-front-3517.jpg" &&
		deriveIdVerifyStatus(f.db, &loaded5) == IdVerifyStatusUploaded
	emit3517(t, "P5_ADMIN_PUT_RESET", p5)

	// P6: admin PUT same value is a 200 no-op.
	u6 := f.seedUser(t, true, false, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	reg6 := f.seedBatch(t, u6.ID, "registration", "pending", "", now.Add(-2*time.Hour))
	sec6 := f.seedBatch(t, u6.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	router6 := router3517(admin)
	code, body = putJSON3517(t, router6, "/api/admin/user-management/"+u6.ID, map[string]interface{}{
		"id_photo_front": "/uploads/media/id_photos/front-3517.jpg",
		"id_photo_back":  "id_photos/back-3517.jpg",
	})
	require.Equal(t, http.StatusOK, code, body)
	var putResp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal([]byte(body), &putResp))
	loaded6 := f.loadUser(t, u6.ID)
	reg6B := f.loadBatch(t, reg6)
	sec6B := f.loadBatch(t, sec6)
	p6 := putResp.Code == 20000 && loaded6.FaceVerified && loaded6.FaceVerifyMethod != nil && loaded6.FaceVerifiedAt != nil &&
		f.countAudit(t, u6.ID) == 0 && f.countNotify(t, u6.ID) == 0 &&
		reg6B.Status == "pending" && sec6B.Status == "pending" &&
		f.countBatches(t, u6.ID, IdentityReviewKind, "pending") == 0 &&
		deriveIdVerifyStatus(f.db, &loaded6) == IdVerifyStatusVerified
	emit3517(t, "P6_ADMIN_PUT_SAME_KEEP", p6)
}

// --- R4: derivation semantics + /api/users/me reflect immediately ------------

func Test_ZZZ3517_TestDeriveIdVerifyStatusIdPhotoReset3517(t *testing.T) {
	f := newFixture3517(t)
	now := time.Now()

	// D1: invalidated rejected batches (both reasons) are ignored.
	u1a := f.seedUser(t, false, false, true, "front-3517.jpg", "back-3517.jpg", "")
	f.seedBatch(t, u1a.ID, "registration", "rejected", identityInvalidationBatchRejectReason, now.Add(-time.Hour))
	s1a, r1a := deriveIdVerifyStatusAndReason(f.db, &models.User{
		ID: u1a.ID, IdPhotoFront: strPtr3517("front-3517.jpg"), IdPhotoBack: strPtr3517("back-3517.jpg"),
	})
	u1b := f.seedUser(t, false, false, true, "front-3517.jpg", "back-3517.jpg", "")
	f.seedBatch(t, u1b.ID, "identity", "rejected", identityInfoInvalidatedBatchRejectReason, now.Add(-time.Hour))
	s1b, r1b := deriveIdVerifyStatusAndReason(f.db, &models.User{
		ID: u1b.ID, IdPhotoFront: strPtr3517("front-3517.jpg"), IdPhotoBack: strPtr3517("back-3517.jpg"),
	})
	// Real reviewer rejection stays rejected with its reason.
	u1c := f.seedUser(t, false, false, true, "front-3517.jpg", "back-3517.jpg", "")
	realReason := "身份证照片不清晰或不完整"
	f.seedBatch(t, u1c.ID, "registration", "rejected", realReason, now.Add(-time.Hour))
	s1c, r1c := deriveIdVerifyStatusAndReason(f.db, &models.User{
		ID: u1c.ID, IdPhotoFront: strPtr3517("front-3517.jpg"), IdPhotoBack: strPtr3517("back-3517.jpg"),
	})
	d1 := s1a == IdVerifyStatusUploaded && r1a == "" &&
		s1b == IdVerifyStatusUploaded && r1b == "" &&
		s1c == IdVerifyStatusRejected && r1c == realReason
	emit3517(t, "D1_INVALIDATED_IGNORED", d1)

	// D2: incomplete pair (front-only/back-only/other-only/verified missing back) → none.
	frontOnly := models.User{ID: uuid.New().String(), IdPhotoFront: strPtr3517("front.jpg"), IdPhotoOther: strPtr3517("other.jpg")}
	backOnly := models.User{ID: uuid.New().String(), IdPhotoBack: strPtr3517("back.jpg")}
	otherOnly := models.User{ID: uuid.New().String(), IdPhotoOther: strPtr3517("other.jpg")}
	verifiedMissingBack := models.User{ID: uuid.New().String(), FaceVerified: true, IdPhotoFront: strPtr3517("front.jpg")}
	verifiedPair := models.User{ID: uuid.New().String(), FaceVerified: true, IdPhotoFront: strPtr3517("front.jpg"), IdPhotoBack: strPtr3517("back.jpg")}
	// #3827: face_verified=true 优先于证件照存在性（审核完成后媒体已清理仍保持 verified）。
	d2 := deriveIdVerifyStatus(f.db, &frontOnly) == IdVerifyStatusNone &&
		deriveIdVerifyStatus(f.db, &backOnly) == IdVerifyStatusNone &&
		deriveIdVerifyStatus(f.db, &otherOnly) == IdVerifyStatusNone &&
		deriveIdVerifyStatus(f.db, &verifiedMissingBack) == IdVerifyStatusVerified &&
		deriveIdVerifyStatus(f.db, &verifiedPair) == IdVerifyStatusVerified
	emit3517(t, "D2_MISSING_PAIR_NONE", d2)

	// D3: bulk derivation matches single derivation for every shape.
	bulkUsers := []*models.User{
		{ID: u1a.ID, IdPhotoFront: strPtr3517("front-3517.jpg"), IdPhotoBack: strPtr3517("back-3517.jpg")},
		{ID: u1b.ID, IdPhotoFront: strPtr3517("front-3517.jpg"), IdPhotoBack: strPtr3517("back-3517.jpg")},
		{ID: u1c.ID, IdPhotoFront: strPtr3517("front-3517.jpg"), IdPhotoBack: strPtr3517("back-3517.jpg")},
		{ID: verifiedPair.ID, FaceVerified: true, IdPhotoFront: strPtr3517("f.jpg"), IdPhotoBack: strPtr3517("b.jpg")},
		{ID: uuid.New().String(), IdPhotoFront: strPtr3517("f.jpg"), IdPhotoBack: strPtr3517("b.jpg")},
	}
	// Add pending, second_doc-only, and reject-case users.
	pendingU := f.seedUser(t, false, false, true, "f.jpg", "b.jpg", "")
	f.seedBatch(t, pendingU.ID, "registration", "pending", "", now.Add(-time.Hour))
	secondOnlyU := f.seedUser(t, false, false, true, "f.jpg", "b.jpg", "")
	f.seedBatch(t, secondOnlyU.ID, "second_doc", "pending", "", now.Add(-time.Hour))
	bulkUsers = append(bulkUsers, &models.User{ID: pendingU.ID, IdPhotoFront: strPtr3517("f.jpg"), IdPhotoBack: strPtr3517("b.jpg")},
		&models.User{ID: secondOnlyU.ID, IdPhotoFront: strPtr3517("f.jpg"), IdPhotoBack: strPtr3517("b.jpg")})
	ids := make([]string, 0, len(bulkUsers))
	for _, u := range bulkUsers {
		ids = append(ids, u.ID)
	}
	latest, err := latestFaceBatchStatuses(f.db, ids)
	require.NoError(t, err)
	parity := true
	for _, u := range bulkUsers {
		single := deriveIdVerifyStatus(f.db, u)
		bulk := deriveIdVerifyStatusBulk(u, latest[u.ID])
		if single != bulk {
			t.Logf("parity mismatch user=%s single=%s bulk=%s", u.ID, single, bulk)
			parity = false
		}
	}
	// second_doc pending must not hide the uploaded state.
	secondUserSingle := deriveIdVerifyStatus(f.db, &models.User{ID: secondOnlyU.ID, IdPhotoFront: strPtr3517("f.jpg"), IdPhotoBack: strPtr3517("b.jpg")})
	if secondUserSingle != IdVerifyStatusUploaded {
		parity = false
	}
	emit3517(t, "D3_BULK_SAME", parity)

	// D4: PUT /users/me replace with core info → pending_review on GET /users/me.
	installIAMSuccessMock3517(t)
	u4 := f.seedUser(t, true, false, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	router4 := router3517(testutil.MakeCustomer(f.tenantID, u4.Sub))
	code, body := putJSON3517(t, router4, "/api/users/me", map[string]interface{}{"id_photo_front": "id_photos/new-front-3517.jpg"})
	require.Equal(t, http.StatusOK, code, body)
	me4 := getUsersMe3517(t, router4)
	d4 := me4["id_verify_status"] == IdVerifyStatusPendingReview && me4["face_verified"] == false
	emit3517(t, "D4_USERS_ME_REPLACE_PENDING", d4)

	// D5: DELETE front → none on GET /users/me.
	u5 := f.seedUser(t, true, false, true, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	router5 := router3517(testutil.MakeCustomer(f.tenantID, u5.Sub))
	code, body = deletePhoto3517(t, router5, "/api/user/id-photo", "front")
	require.Equal(t, http.StatusOK, code, body)
	me5 := getUsersMe3517(t, router5)
	d5 := me5["id_verify_status"] == IdVerifyStatusNone && me5["face_verified"] == false
	emit3517(t, "D5_USERS_ME_DELETE_NONE", d5)

	// D6: PUT replace without core info → uploaded on GET /users/me.
	u6 := f.seedUser(t, true, false, false, "id_photos/front-3517.jpg", "id_photos/back-3517.jpg", "")
	router6 := router3517(testutil.MakeCustomer(f.tenantID, u6.Sub))
	code, body = putJSON3517(t, router6, "/api/users/me", map[string]interface{}{"id_photo_back": "id_photos/new-back-3517.jpg"})
	require.Equal(t, http.StatusOK, code, body)
	me6 := getUsersMe3517(t, router6)
	d6 := me6["id_verify_status"] == IdVerifyStatusUploaded && me6["face_verified"] == false
	emit3517(t, "D6_USERS_ME_REPLACE_UPLOADED", d6)
}
