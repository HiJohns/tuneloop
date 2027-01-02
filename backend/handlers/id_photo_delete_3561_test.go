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

// #3561 integration tests. Tokens are emitted as `#3561 NAME=<n>` and picked
// up by scripts/verify-3561.sh into docs/evidence/3561/R*.txt.

func emit3561(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("#3561 %s=%d", name, v)
}

type fixture3561 struct {
	db       *gorm.DB
	tenantID string
	orgID    string
}

func newFixture3561(t *testing.T) *fixture3561 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	return &fixture3561{
		db:       db,
		tenantID: uuid.New().String(),
		orgID:    uuid.New().String(),
	}
}

type user3561 struct {
	ID  string
	Sub string
}

func strPtr3561(s string) *string { return &s }

func (f *fixture3561) seedUser3561(t *testing.T, faceVerified, otherVerified, coreInfo bool, front, back, other string) user3561 {
	t.Helper()
	id := uuid.New().String()
	sub := uuid.New().String()
	u := models.User{
		ID: id, IAMSub: sub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "u3561-" + id[:8], Name: "3561 user", Status: "active",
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
		u.RealName = strPtr3561("张三")
		u.IdCardNo = strPtr3561("110101199001011234")
	}
	if front != "" {
		u.IdPhotoFront = strPtr3561(front)
	}
	if back != "" {
		u.IdPhotoBack = strPtr3561(back)
	}
	if other != "" {
		u.IdPhotoOther = strPtr3561(other)
	}
	require.NoError(t, f.db.Create(&u).Error)
	return user3561{ID: id, Sub: sub}
}

func (f *fixture3561) seedOrder3561(t *testing.T, userID, status string) {
	t.Helper()
	instID := uuid.New().String()
	inst := models.Instrument{
		ID:       instID,
		TenantID: f.tenantID,
		SN:       "sn-3561-" + instID[:8],
	}
	require.NoError(t, f.db.Create(&inst).Error)
	o := models.Order{
		ID:           uuid.New().String(),
		TenantID:     f.tenantID,
		OrgID:        f.orgID,
		UserID:       userID,
		InstrumentID: instID,
		Level:        "standard",
		LeaseTerm:    1,
		MonthlyRent:  models.FromYuan(100),
		Status:       status,
	}
	require.NoError(t, f.db.Create(&o).Error)
}

func (f *fixture3561) seedBatch3561(t *testing.T, userID, kind, status string) string {
	t.Helper()
	now := time.Now()
	b := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: now, CreatedAt: now,
	}
	require.NoError(t, f.db.Create(&b).Error)
	return b.ID
}

func (f *fixture3561) seedMergedBatch3561(t *testing.T, userID, status string) string {
	t.Helper()
	id := f.seedBatch3561(t, userID, "registration", status)
	if status == "pending" {
		require.NoError(t, f.db.Model(&models.FaceCaptureBatch{}).Where("id = ?", id).
			Update("includes_second_doc", true).Error)
	}
	return id
}

func (f *fixture3561) loadUser3561(t *testing.T, userID string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, f.db.Where("id = ?", userID).First(&u).Error)
	return u
}

func (f *fixture3561) loadBatch3561(t *testing.T, batchID string) models.FaceCaptureBatch {
	t.Helper()
	var b models.FaceCaptureBatch
	require.NoError(t, f.db.Where("id = ?", batchID).First(&b).Error)
	return b
}

func (f *fixture3561) countAudit3561(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, f.db.Model(&models.AuditLog{}).
		Where("user_id = ? AND action = ?", userID, AuditActionIdentityInvalidated).
		Count(&n).Error)
	return n
}

func (f *fixture3561) countNotify3561(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, f.db.Model(&models.Notification{}).
		Where("user_id = ? AND type = ?", userID, "id_verify").Count(&n).Error)
	return n
}

func (f *fixture3561) countPending3561(t *testing.T, userID string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, f.db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", userID, "pending").Count(&n).Error)
	return n
}

func router3561(actor testutil.TestActor) *gin.Engine {
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	staff := &UserStaffHandler{}
	mgmt := &UserManagementHandler{}
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.GET("/api/users/me", staff.GetCurrentUser)
	router.PUT("/api/users/me", staff.UpdateCurrentUser)
	router.DELETE("/api/admin/user-management/:id/id-photo", onboarding.AdminDeleteIdPhoto)
	router.PUT("/api/admin/user-management/:id", mgmt.Update)
	return router
}

func deletePhoto3561(t *testing.T, router *gin.Engine, path, side string) (int, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, path+"?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var out map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func putJSON3561(t *testing.T, router *gin.Engine, path string, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var out map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func getMe3561(t *testing.T, router *gin.Engine) map[string]interface{} {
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

func installIAMSuccessMock3561(t *testing.T) {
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

func strVal3561(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}

func TestIdPhotoDeleteGuard3561(t *testing.T) {
	f := newFixture3561(t)
	unreturned := []string{
		models.OrderStatusInLease,
		models.OrderStatusReturning,
		models.OrderStatusExpired,
	}
	sides := []string{"front", "back", "other"}

	all409 := true
	allCode := true
	allMsg := true
	zeroChange := true
	blockedSides := map[string]bool{}

	for _, status := range unreturned {
		for _, side := range sides {
			u := f.seedUser3561(t, true, true, true,
				"id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "id_photos/other-3561.jpg")
			f.seedOrder3561(t, u.ID, status)
			reg := f.seedMergedBatch3561(t, u.ID, "pending")
			router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))

			code, body := deletePhoto3561(t, router, "/api/user/id-photo", side)
			msg, _ := body["message"].(string)
			codeField, _ := body["code"].(float64)
			if code != http.StatusConflict {
				all409 = false
				t.Logf("rental status=%s side=%s expected 409 got %d body=%v", status, side, code, body)
			}
			if codeField != 40900 {
				allCode = false
			}
			if msg != unreturnedRentalDeleteMessage {
				allMsg = false
				t.Logf("rental status=%s side=%s message=%q", status, side, msg)
			}
			loaded := f.loadUser3561(t, u.ID)
			unchanged := strVal3561(loaded.IdPhotoFront) == "id_photos/front-3561.jpg" &&
				strVal3561(loaded.IdPhotoBack) == "id_photos/back-3561.jpg" &&
				strVal3561(loaded.IdPhotoOther) == "id_photos/other-3561.jpg" &&
				loaded.FaceVerified && loaded.IdPhotoOtherVerified &&
				f.loadBatch3561(t, reg).Status == "pending" &&
				f.countPending3561(t, u.ID) == 1 &&
				f.countAudit3561(t, u.ID) == 0 && f.countNotify3561(t, u.ID) == 0
			if !unchanged {
				zeroChange = false
				t.Logf("rental status=%s side=%s had side effects", status, side)
			}
			if code == http.StatusConflict && msg == unreturnedRentalDeleteMessage && unchanged {
				blockedSides[side] = true
			}
		}
	}

	if all409 {
		t.Logf("#3561 R1_RENTAL_HTTP=409")
	} else {
		t.Logf("#3561 R1_RENTAL_HTTP=0")
	}
	if allCode {
		t.Logf("#3561 R1_RENTAL_CODE=40900")
	} else {
		t.Logf("#3561 R1_RENTAL_CODE=0")
	}
	emit3561(t, "R1_RENTAL_MSG", allMsg)
	emit3561(t, "R1_RENTAL_ZERO_CHANGE", zeroChange)
	t.Logf("#3561 R1_RENTAL_SIDES=%d", len(blockedSides))

	// Admin DELETE must be blocked by the same guard.
	adminBlocked := true
	for _, side := range sides {
		u := f.seedUser3561(t, true, true, true,
			"id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "id_photos/other-3561.jpg")
		f.seedOrder3561(t, u.ID, models.OrderStatusInLease)
		admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
		router := router3561(admin)
		code, body := deletePhoto3561(t, router, "/api/admin/user-management/"+u.ID+"/id-photo", side)
		msg, _ := body["message"].(string)
		codeField, _ := body["code"].(float64)
		loaded := f.loadUser3561(t, u.ID)
		if code != http.StatusConflict || codeField != 40900 || msg != unreturnedRentalDeleteMessage ||
			strVal3561(loaded.IdPhotoFront) != "id_photos/front-3561.jpg" ||
			strVal3561(loaded.IdPhotoOther) != "id_photos/other-3561.jpg" ||
			!loaded.FaceVerified || f.countAudit3561(t, u.ID) != 0 {
			adminBlocked = false
			t.Logf("admin delete side=%s code=%d body=%v", side, code, body)
		}
	}
	emit3561(t, "R1_ADMIN_RENTAL_BLOCKED", adminBlocked)

	// Non-rental statuses must still allow deletion.
	nonRental := []string{
		models.OrderStatusReserved,
		models.OrderStatusPaid,
		models.OrderStatusPendingShipment,
		models.OrderStatusInTransit,
		models.OrderStatusShipped,
		models.OrderStatusReturned,
		models.OrderStatusCompleted,
		models.OrderStatusCancelled,
		models.OrderStatusDepositRefunding,
		models.OrderStatusDamageAppealing,
		models.OrderStatusPendingDamageResponse,
		models.OrderStatusTransferred,
	}
	nonRentalAllowed := true
	for _, status := range nonRental {
		u := f.seedUser3561(t, false, false, false,
			"id_photos/nonrental-front-3561.jpg", "id_photos/nonrental-back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, status)
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := deletePhoto3561(t, router, "/api/user/id-photo", "front")
		loaded := f.loadUser3561(t, u.ID)
		if code != http.StatusOK || strVal3561(loaded.IdPhotoFront) != "" {
			nonRentalAllowed = false
			t.Logf("non-rental status=%s code=%d body=%v", status, code, body)
		}
	}
	emit3561(t, "R1_NON_RENTAL_ALLOWED", nonRentalAllowed)

	// PUT /api/users/me and PUT /api/admin/user-management/:id clearing an
	// existing photo are blocked; replacing with a new photo is allowed.
	putClearBlocked := true
	{
		u := f.seedUser3561(t, true, true, true,
			"id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, models.OrderStatusReturning)
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := putJSON3561(t, router, "/api/users/me", map[string]interface{}{"id_photo_front": ""})
		loaded := f.loadUser3561(t, u.ID)
		msg, _ := body["message"].(string)
		if code != http.StatusConflict || msg != unreturnedRentalDeleteMessage ||
			strVal3561(loaded.IdPhotoFront) != "id_photos/front-3561.jpg" ||
			!loaded.FaceVerified || f.countAudit3561(t, u.ID) != 0 {
			putClearBlocked = false
			t.Logf("PUT clear front code=%d body=%v", code, body)
		}
	}
	{
		u := f.seedUser3561(t, true, true, true,
			"id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, models.OrderStatusExpired)
		admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
		router := router3561(admin)
		code, body := putJSON3561(t, router, "/api/admin/user-management/"+u.ID,
			map[string]interface{}{"id_photo_back": ""})
		loaded := f.loadUser3561(t, u.ID)
		msg, _ := body["message"].(string)
		if code != http.StatusConflict || msg != unreturnedRentalDeleteMessage ||
			strVal3561(loaded.IdPhotoBack) != "id_photos/back-3561.jpg" ||
			!loaded.FaceVerified || f.countAudit3561(t, u.ID) != 0 {
			putClearBlocked = false
			t.Logf("admin PUT clear back code=%d body=%v", code, body)
		}
	}
	emit3561(t, "R1_PUT_CLEAR_BLOCKED", putClearBlocked)

	installIAMSuccessMock3561(t)
	putReplaceAllowed := true
	{
		u := f.seedUser3561(t, true, true, true,
			"id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, models.OrderStatusInLease)
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := putJSON3561(t, router, "/api/users/me",
			map[string]interface{}{"id_photo_front": "id_photos/replaced-front-3561.jpg"})
		loaded := f.loadUser3561(t, u.ID)
		if code != http.StatusOK || strVal3561(loaded.IdPhotoFront) != "id_photos/replaced-front-3561.jpg" {
			putReplaceAllowed = false
			t.Logf("PUT replace front code=%d body=%v", code, body)
		}
	}
	{
		u := f.seedUser3561(t, true, true, true,
			"id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, models.OrderStatusInLease)
		admin := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String())
		router := router3561(admin)
		code, body := putJSON3561(t, router, "/api/admin/user-management/"+u.ID,
			map[string]interface{}{"id_photo_back": "id_photos/admin-replaced-back-3561.jpg"})
		loaded := f.loadUser3561(t, u.ID)
		if code != http.StatusOK || strVal3561(loaded.IdPhotoBack) != "id_photos/admin-replaced-back-3561.jpg" {
			putReplaceAllowed = false
			t.Logf("admin PUT replace back code=%d body=%v", code, body)
		}
	}
	emit3561(t, "R1_PUT_REPLACE_ALLOWED", putReplaceAllowed)

	// GET /api/users/me exposes has_unreturned_rental correctly.
	flagTrue := false
	{
		u := f.seedUser3561(t, true, false, false, "id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, models.OrderStatusReturning)
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		data := getMe3561(t, router)
		v, ok := data["has_unreturned_rental"].(bool)
		if ok && v {
			flagTrue = true
		} else {
			t.Logf("me flag true got %v", data["has_unreturned_rental"])
		}
	}
	emit3561(t, "R1_ME_FLAG_TRUE", flagTrue)

	flagFalse := false
	{
		u := f.seedUser3561(t, true, false, false, "id_photos/front-3561.jpg", "id_photos/back-3561.jpg", "")
		f.seedOrder3561(t, u.ID, models.OrderStatusCompleted)
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		data := getMe3561(t, router)
		v, ok := data["has_unreturned_rental"].(bool)
		if ok && !v {
			flagFalse = true
		} else {
			t.Logf("me flag false got %v", data["has_unreturned_rental"])
		}
	}
	emit3561(t, "R1_ME_FLAG_FALSE", flagFalse)
}

func TestIdPhotoDeleteWithdrawsPending3561(t *testing.T) {
	f := newFixture3561(t)

	// 1. Unverified users with a pending registration or legacy identity batch:
	// deleting one side withdraws the pending application and derives none.
	// #3876 single-pending invariant: each user carries at most one pending batch.
	withdrawReg := false
	withdrawIdentity := false
	pendingZero := false
	derivedNone := false
	{
		u := f.seedUser3561(t, false, false, true,
			"id_photos/unverified-front-3561.jpg", "id_photos/unverified-back-3561.jpg", "")
		reg := f.seedBatch3561(t, u.ID, "registration", "pending")
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := deletePhoto3561(t, router, "/api/user/id-photo", "front")
		if code != http.StatusOK {
			t.Fatalf("delete unverified front: code=%d body=%v", code, body)
		}
		regB := f.loadBatch3561(t, reg)
		withdrawReg = regB.Status == "rejected" && regB.RejectReason != nil &&
			*regB.RejectReason == identityPrimaryDeletedRejectReason
		if !withdrawReg {
			t.Logf("registration batch status=%s reason=%v", regB.Status, regB.RejectReason)
		}
		pendingZero = pendingZero || f.countPending3561(t, u.ID) == 0
		loaded := f.loadUser3561(t, u.ID)
		derivedNone = derivedNone || deriveIdVerifyStatus(f.db, &loaded) == IdVerifyStatusNone

		uLegacy := f.seedUser3561(t, false, false, true,
			"id_photos/unverified-legacy-front-3561.jpg", "id_photos/unverified-legacy-back-3561.jpg", "")
		identity := f.seedBatch3561(t, uLegacy.ID, IdentityReviewKind, "pending")
		routerLegacy := router3561(testutil.MakeCustomer(f.tenantID, uLegacy.Sub))
		code, body = deletePhoto3561(t, routerLegacy, "/api/user/id-photo", "front")
		if code != http.StatusOK {
			t.Fatalf("delete unverified legacy front: code=%d body=%v", code, body)
		}
		idB := f.loadBatch3561(t, identity)
		withdrawIdentity = idB.Status == "rejected" && idB.RejectReason != nil &&
			*idB.RejectReason == identityPrimaryDeletedRejectReason
		if !withdrawIdentity {
			t.Logf("identity batch status=%s reason=%v", idB.Status, idB.RejectReason)
		}
		pendingZero = pendingZero && f.countPending3561(t, uLegacy.ID) == 0
		loadedLegacy := f.loadUser3561(t, uLegacy.ID)
		derivedNone = derivedNone && deriveIdVerifyStatus(f.db, &loadedLegacy) == IdVerifyStatusNone
	}
	emit3561(t, "R2_WITHDRAW_REGISTRATION", withdrawReg)
	emit3561(t, "R2_WITHDRAW_IDENTITY", withdrawIdentity)
	emit3561(t, "R2_PENDING_ZERO", pendingZero)
	emit3561(t, "R2_DERIVED_NONE", derivedNone)

	// 2. Verified user deleting front resets verification and blocks ordering.
	verifiedReset := false
	orderGate40310 := false
	{
		u := f.seedUser3561(t, true, false, true,
			"id_photos/verified-front-3561.jpg", "id_photos/verified-back-3561.jpg", "")
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := deletePhoto3561(t, router, "/api/user/id-photo", "front")
		if code != http.StatusOK {
			t.Fatalf("delete verified front: code=%d body=%v", code, body)
		}
		loaded := f.loadUser3561(t, u.ID)
		verifiedReset = !loaded.FaceVerified && loaded.FaceVerifyMethod == nil && loaded.FaceVerifiedAt == nil
		gateCode, _, _ := CheckIdentityForOrder(f.db, u.ID)
		orderGate40310 = gateCode == BIZNeedIdentity
	}
	emit3561(t, "R2_VERIFIED_RESET", verifiedReset)
	emit3561(t, "R2_ORDER_GATE_40310", orderGate40310)

	// 3. Second document deletion clears columns/reset verified, rejects pending
	// second_doc in the same transaction, keeps face_verified, derives none.
	secondCleared := false
	secondPendingRejected := false
	secondFaceKept := false
	secondStatusNone := false
	{
		u := f.seedUser3561(t, true, true, true,
			"id_photos/second-front-3561.jpg", "id_photos/second-back-3561.jpg", "id_photos/second-other-3561.jpg")
		require.NoError(t, f.db.Model(&models.User{}).Where("id = ?", u.ID).
			Updates(map[string]interface{}{
				"id_photo_other_type": "student",
				"intro_letter_url":    "id_photos/intro-3561.jpg",
			}).Error)
		sec := f.seedBatch3561(t, u.ID, "second_doc", "pending")
		router := router3561(testutil.MakeCustomer(f.tenantID, u.Sub))
		code, body := deletePhoto3561(t, router, "/api/user/id-photo", "other")
		if code != http.StatusOK {
			t.Fatalf("delete second doc: code=%d body=%v", code, body)
		}
		loaded := f.loadUser3561(t, u.ID)
		secondCleared = strVal3561(loaded.IdPhotoOther) == "" &&
			loaded.IdPhotoOtherType == nil &&
			loaded.IntroLetterURL == nil &&
			!loaded.IdPhotoOtherVerified
		secB := f.loadBatch3561(t, sec)
		secondPendingRejected = secB.Status == "rejected" &&
			secB.RejectReason != nil && *secB.RejectReason == "second document deleted" &&
			f.countPending3561(t, u.ID) == 0
		secondFaceKept = loaded.FaceVerified && loaded.FaceVerifyMethod != nil && loaded.FaceVerifiedAt != nil
		status, _ := deriveSecondDocStatusAndReason(f.db, &loaded)
		secondStatusNone = status == "none"
	}
	emit3561(t, "R2_SECOND_DOC_CLEARED", secondCleared)
	emit3561(t, "R2_SECOND_DOC_PENDING_REJECTED", secondPendingRejected)
	emit3561(t, "R2_SECOND_DOC_FACE_KEPT", secondFaceKept)
	emit3561(t, "R2_SECOND_DOC_STATUS_NONE", secondStatusNone)
}
