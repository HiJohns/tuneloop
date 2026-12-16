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

// #3560 integration test tokens (`#3560 NAME=<n>`) are collected by
// scripts/verify-3560.sh into docs/evidence/3560/R1-backend-filter-withdraw.txt.

func emit3560(t *testing.T, name string, ok bool) int {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("#3560 %s=%d", name, v)
	return v
}

type fixture3560 struct {
	db       *gorm.DB
	tenantID string
	orgID    string
}

func newFixture3560(t *testing.T) *fixture3560 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	return &fixture3560{
		db:       db,
		tenantID: uuid.New().String(),
		orgID:    uuid.New().String(),
	}
}

type user3560 struct {
	ID  string
	Sub string
}

func strPtr3560(s string) *string { return &s }

// seedUser3560 creates a local user. Empty front/back/other leave the column nil.
func (f *fixture3560) seedUser3560(t *testing.T, front, back, other string) user3560 {
	t.Helper()
	id := uuid.New().String()
	sub := uuid.New().String()
	u := models.User{
		ID: id, IAMSub: sub, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "u3560-" + id[:8], Name: "3560 user", Status: "active",
		Role: "USER", IsShadow: false,
	}
	if front != "" {
		u.IdPhotoFront = strPtr3560(front)
	}
	if back != "" {
		u.IdPhotoBack = strPtr3560(back)
	}
	if other != "" {
		u.IdPhotoOther = strPtr3560(other)
	}
	require.NoError(t, f.db.Create(&u).Error)
	return user3560{ID: id, Sub: sub}
}

func (f *fixture3560) seedBatch3560(t *testing.T, userID, kind, status string, at time.Time) string {
	t.Helper()
	b := models.FaceCaptureBatch{
		ID: uuid.New().String(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: at, CreatedAt: at,
	}
	require.NoError(t, f.db.Create(&b).Error)
	return b.ID
}

func (f *fixture3560) loadBatch3560(t *testing.T, batchID string) models.FaceCaptureBatch {
	t.Helper()
	var b models.FaceCaptureBatch
	require.NoError(t, f.db.Where("id = ?", batchID).First(&b).Error)
	return b
}

func (f *fixture3560) batchStatus3560(t *testing.T, batchID string) string {
	t.Helper()
	return f.loadBatch3560(t, batchID).Status
}

func router3560(actor testutil.TestActor) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	onboarding := NewUserOnboardingHandler()
	mgmt := &UserManagementHandler{}
	face := &FaceReviewHandler{}
	router.GET("/admin/face-review/queue", face.Queue)
	router.DELETE("/api/user/id-photo", onboarding.DeleteIdPhoto)
	router.DELETE("/api/admin/user-management/:id/id-photo", onboarding.AdminDeleteIdPhoto)
	router.PUT("/api/admin/user-management/:id", mgmt.Update)
	return router
}

func deletePhoto3560(t *testing.T, router *gin.Engine, path, side string) {
	t.Helper()
	req := httptest.NewRequest(http.MethodDelete, path+"?side="+side, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
}

type queueRow3560 struct {
	BatchID string `json:"batch_id"`
	UserID  string `json:"user_id"`
	Kind    string `json:"kind"`
}

func listQueue3560(t *testing.T, router *gin.Engine) ([]queueRow3560, int) {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/admin/face-review/queue?page=1&page_size=50", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			List  []queueRow3560 `json:"list"`
			Total int            `json:"total"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code)
	return resp.Data.List, resp.Data.Total
}

func TestFaceReviewEmptyPending3560(t *testing.T) {
	f := newFixture3560(t)
	now := time.Now()

	// User A: only blank/whitespace photo columns → no valid material.
	uA := f.seedUser3560(t, "   ", "", "  ")
	aIdentity := f.seedBatch3560(t, uA.ID, "identity", "pending", now.Add(-3*time.Hour))
	aSecond := f.seedBatch3560(t, uA.ID, "second_doc", "pending", now.Add(-2*time.Hour))

	// User B: valid front/back → registration batch kept.
	uB := f.seedUser3560(t, "id_photos/b_front.jpg", "id_photos/b_back.jpg", "")
	bReg := f.seedBatch3560(t, uB.ID, "registration", "pending", now.Add(-2*time.Hour))

	// User C: valid front/back/other → both registration and second_doc kept.
	uC := f.seedUser3560(t, "id_photos/c_front.jpg", "id_photos/c_back.jpg", "id_photos/c_other.jpg")
	cReg := f.seedBatch3560(t, uC.ID, "registration", "pending", now.Add(-2*time.Hour))
	cSecond := f.seedBatch3560(t, uC.ID, "second_doc", "pending", now.Add(-time.Hour))

	// R1_EMPTY_FILTERED + R1_VALID_KEPT: queue list and total exclude A's empty rows.
	rows, total := listQueue3560(t, router3560(testutil.MakeCustomer(f.tenantID, uA.Sub)))
	present := map[string]bool{}
	for _, row := range rows {
		present[row.BatchID] = true
	}
	emptyFiltered := total == 3 && len(rows) == 3 &&
		!present[aIdentity] && !present[aSecond]
	for _, row := range rows {
		if row.UserID == uA.ID {
			emptyFiltered = false
		}
	}
	validKept := present[bReg] && present[cReg] && present[cSecond]

	// R1_CLEANUP_REJECTED: startup cleanup rejects only the empty pending rows, idempotently.
	n1, err := WithdrawEmptyPendingReviewBatches(f.db)
	require.NoError(t, err)
	a1 := f.loadBatch3560(t, aIdentity)
	a2 := f.loadBatch3560(t, aSecond)
	cleanupOK := n1 == 2 &&
		a1.Status == "rejected" && a1.RejectReason != nil && *a1.RejectReason == faceReviewEmptyMaterialRejectReason &&
		a2.Status == "rejected" && a2.RejectReason != nil && *a2.RejectReason == faceReviewEmptyMaterialRejectReason &&
		f.batchStatus3560(t, bReg) == "pending" &&
		f.batchStatus3560(t, cReg) == "pending" &&
		f.batchStatus3560(t, cSecond) == "pending"
	n2, err := WithdrawEmptyPendingReviewBatches(f.db)
	require.NoError(t, err)
	cleanupOK = cleanupOK && n2 == 0

	// R1_DELETE_FRONT_WITHDRAWN:
	// - C has non-empty front: DELETE front withdraws non-second_doc pending, keeps second_doc.
	// - D/E have empty old front/back keys (repeat clear / abnormal pending): unconditional helper
	//   still withdraws non-second_doc pending for both sides and keeps second_doc.
	deletePhoto3560(t, router3560(testutil.MakeCustomer(f.tenantID, uC.Sub)), "/api/user/id-photo", "front")
	cRegAfterFront := f.loadBatch3560(t, cReg)
	frontOK := cRegAfterFront.Status == "rejected" &&
		cRegAfterFront.RejectReason != nil && *cRegAfterFront.RejectReason == identityInvalidationBatchRejectReason &&
		f.batchStatus3560(t, cSecond) == "pending"

	uD := f.seedUser3560(t, "", "", "")
	dIdentity := f.seedBatch3560(t, uD.ID, "identity", "pending", now.Add(-2*time.Hour))
	dReg := f.seedBatch3560(t, uD.ID, "registration", "pending", now.Add(-time.Hour))
	dSecond := f.seedBatch3560(t, uD.ID, "second_doc", "pending", now)
	deletePhoto3560(t, router3560(testutil.MakeCustomer(f.tenantID, uD.Sub)), "/api/user/id-photo", "front")
	frontOK = frontOK &&
		f.batchStatus3560(t, dIdentity) == "rejected" &&
		f.batchStatus3560(t, dReg) == "rejected" &&
		f.batchStatus3560(t, dSecond) == "pending"

	uE := f.seedUser3560(t, "", "", "")
	eIdentity := f.seedBatch3560(t, uE.ID, "identity", "pending", now.Add(-time.Hour))
	deletePhoto3560(t, router3560(testutil.MakeCustomer(f.tenantID, uE.Sub)), "/api/user/id-photo", "back")
	frontOK = frontOK && f.batchStatus3560(t, eIdentity) == "rejected"

	// R1_DELETE_OTHER_WITHDRAWN:
	// - C DELETE other withdraws C's pending second_doc (C registration already withdrawn above).
	// - F has non-empty other: second_doc withdrawn, registration kept pending.
	// - G has empty other (old key empty): second_doc withdrawn, registration kept pending.
	deletePhoto3560(t, router3560(testutil.MakeCustomer(f.tenantID, uC.Sub)), "/api/user/id-photo", "other")
	cSecondAfter := f.loadBatch3560(t, cSecond)
	otherOK := cSecondAfter.Status == "rejected" &&
		cSecondAfter.RejectReason != nil && *cSecondAfter.RejectReason == "second document deleted"

	uF := f.seedUser3560(t, "id_photos/f_front.jpg", "id_photos/f_back.jpg", "id_photos/f_other.jpg")
	fReg := f.seedBatch3560(t, uF.ID, "registration", "pending", now.Add(-2*time.Hour))
	fSecond := f.seedBatch3560(t, uF.ID, "second_doc", "pending", now.Add(-time.Hour))
	deletePhoto3560(t, router3560(testutil.MakeCustomer(f.tenantID, uF.Sub)), "/api/user/id-photo", "other")
	otherOK = otherOK &&
		f.batchStatus3560(t, fSecond) == "rejected" &&
		f.batchStatus3560(t, fReg) == "pending"

	uG := f.seedUser3560(t, "id_photos/g_front.jpg", "id_photos/g_back.jpg", "")
	gReg := f.seedBatch3560(t, uG.ID, "registration", "pending", now.Add(-2*time.Hour))
	gSecond := f.seedBatch3560(t, uG.ID, "second_doc", "pending", now.Add(-time.Hour))
	deletePhoto3560(t, router3560(testutil.MakeCustomer(f.tenantID, uG.Sub)), "/api/user/id-photo", "other")
	otherOK = otherOK &&
		f.batchStatus3560(t, gSecond) == "rejected" &&
		f.batchStatus3560(t, gReg) == "pending"

	// R1_ADMIN_CLEAR_WITHDRAWN: admin PUT clearing front withdraws non-second_doc pending,
	// keeps second_doc pending.
	uH := f.seedUser3560(t, "id_photos/h_front.jpg", "id_photos/h_back.jpg", "id_photos/h_other.jpg")
	hIdentity := f.seedBatch3560(t, uH.ID, "identity", "pending", now.Add(-3*time.Hour))
	hReg := f.seedBatch3560(t, uH.ID, "registration", "pending", now.Add(-2*time.Hour))
	hSecond := f.seedBatch3560(t, uH.ID, "second_doc", "pending", now.Add(-time.Hour))
	adminRouter := router3560(testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.New().String()))
	body, err := json.Marshal(map[string]interface{}{"id_photo_front": ""})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/api/admin/user-management/"+uH.ID, bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	adminRouter.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	adminOK := f.batchStatus3560(t, hIdentity) == "rejected" &&
		f.batchStatus3560(t, hReg) == "rejected" &&
		f.batchStatus3560(t, hSecond) == "pending"

	require.Equal(t, 1, emit3560(t, "R1_EMPTY_FILTERED", emptyFiltered))
	require.Equal(t, 1, emit3560(t, "R1_VALID_KEPT", validKept))
	require.Equal(t, 1, emit3560(t, "R1_CLEANUP_REJECTED", cleanupOK))
	require.Equal(t, 1, emit3560(t, "R1_DELETE_FRONT_WITHDRAWN", frontOK))
	require.Equal(t, 1, emit3560(t, "R1_DELETE_OTHER_WITHDRAWN", otherOK))
	require.Equal(t, 1, emit3560(t, "R1_ADMIN_CLEAR_WITHDRAWN", adminOK))
}
