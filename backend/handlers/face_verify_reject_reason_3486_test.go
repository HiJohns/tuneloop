package handlers

// #3486 R1/R2: 实名核身五态 + 驳回原因同源派生，并经 GET /api/users/me 下发。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func seedIdVerifyUser3486(t *testing.T, db *gorm.DB, faceVerified bool) models.User {
	t.Helper()
	id := uuid.NewString()
	front := "/uploads/media/front-3486.jpg"
	back := "/uploads/media/back-3486.jpg"
	user := models.User{
		ID: id, IAMSub: id, TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "iv-3486-" + uuid.NewString()[:8], Status: "active",
		IsShadow: false, FaceVerified: faceVerified,
		IdPhotoFront: &front, IdPhotoBack: &back,
	}
	require.NoError(t, db.Create(&user).Error)
	return user
}

func seedFaceBatch3486(t *testing.T, db *gorm.DB, userID, kind, status, reason string, submittedAt time.Time) models.FaceCaptureBatch {
	t.Helper()
	batch := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: submittedAt, CreatedAt: submittedAt,
	}
	if reason != "" {
		batch.RejectReason = &reason
	}
	require.NoError(t, db.Create(&batch).Error)
	return batch
}

func boolToken3486(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

func TestDeriveIdVerifyStatusAndReason_3486(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	now := time.Now()

	// ① 人脸 rejected + reason → rejected + 原样原因。
	u1 := seedIdVerifyUser3486(t, db, false)
	seedFaceBatch3486(t, db, u1.ID, "registration", "rejected", "身份证照片不清晰或不完整", now.Add(-time.Hour))
	s1, r1 := deriveIdVerifyStatusAndReason(db, &u1)
	d1 := boolToken3486(s1 == IdVerifyStatusRejected && r1 == "身份证照片不清晰或不完整")

	// ② 仅 second_doc rejected → uploaded + 空原因（#3314 回归）。
	u2 := seedIdVerifyUser3486(t, db, false)
	seedFaceBatch3486(t, db, u2.ID, faceCaptureKindSecondDoc, "rejected", "第二证件不清晰", now.Add(-time.Hour))
	s2, r2 := deriveIdVerifyStatusAndReason(db, &u2)
	d2 := boolToken3486(s2 == IdVerifyStatusUploaded && r2 == "")

	// ③ 人脸 pending → pending_review + 空原因。
	u3 := seedIdVerifyUser3486(t, db, false)
	seedFaceBatch3486(t, db, u3.ID, "registration", "pending", "", now.Add(-time.Hour))
	s3, r3 := deriveIdVerifyStatusAndReason(db, &u3)
	d3 := boolToken3486(s3 == IdVerifyStatusPendingReview && r3 == "")

	// ④ 旧 rejected + 新 pending → pending_review + 空原因（最新批次胜出）。
	u4 := seedIdVerifyUser3486(t, db, false)
	seedFaceBatch3486(t, db, u4.ID, "registration", "rejected", "旧驳回原因", now.Add(-2*time.Hour))
	seedFaceBatch3486(t, db, u4.ID, "registration", "pending", "", now.Add(-time.Hour))
	s4, r4 := deriveIdVerifyStatusAndReason(db, &u4)
	d4 := boolToken3486(s4 == IdVerifyStatusPendingReview && r4 == "")

	// ⑤ face_verified=true + 旧 rejected → verified + 空原因。
	u5 := seedIdVerifyUser3486(t, db, true)
	seedFaceBatch3486(t, db, u5.ID, "registration", "rejected", "旧驳回原因", now.Add(-time.Hour))
	s5, r5 := deriveIdVerifyStatusAndReason(db, &u5)
	d5 := boolToken3486(s5 == IdVerifyStatusVerified && r5 == "")

	fmt.Printf("D1_REJECTED_REASON=%d\n", d1)
	fmt.Printf("D2_SECOND_DOC_EXCLUDED=%d\n", d2)
	fmt.Printf("D3_PENDING_NO_REASON=%d\n", d3)
	fmt.Printf("D4_LATEST_WINS=%d\n", d4)
	fmt.Printf("D5_VERIFIED_NO_REASON=%d\n", d5)

	require.Equal(t, 1, d1, "人脸 rejected 必须返回原样驳回原因")
	require.Equal(t, 1, d2, "second_doc rejected 不得参与五态/原因派生")
	require.Equal(t, 1, d3, "pending 不得泄漏驳回原因")
	require.Equal(t, 1, d4, "最新人脸批次必须覆盖旧 rejected")
	require.Equal(t, 1, d5, "face_verified=true 必须忽略旧 rejected")
}

func TestGetCurrentUser_IdVerifyRejectReason_3486(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return
	}
	iamSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/api/v1/auth/token" {
			_, _ = w.Write([]byte(`{"access_token":"t3486","expires_in":3600}`))
			return
		}
		_, _ = w.Write([]byte(`{}`))
	}))
	defer iamSrv.Close()
	services.SetIAMInternalURLForTesting(iamSrv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	now := time.Now()
	uRejected := seedIdVerifyUser3486(t, db, false)
	rejectReason := "身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片"
	seedFaceBatch3486(t, db, uRejected.ID, "registration", "rejected", rejectReason, now.Add(-time.Hour))

	uSecondDoc := seedIdVerifyUser3486(t, db, false)
	seedFaceBatch3486(t, db, uSecondDoc.ID, faceCaptureKindSecondDoc, "rejected", "第二证件不清晰", now.Add(-time.Hour))

	uPending := seedIdVerifyUser3486(t, db, false)
	seedFaceBatch3486(t, db, uPending.ID, "registration", "pending", "", now.Add(-time.Hour))

	h := &UserStaffHandler{}
	call := func(userID string) map[string]interface{} {
		r := gin.New()
		r.Use(func(c *gin.Context) {
			actor := testutil.TestActor{UserID: userID, Role: "USER"}
			c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
			c.Next()
		})
		r.GET("/users/me", h.GetCurrentUser)
		w := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/users/me", nil)
		r.ServeHTTP(w, req)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())
		var resp struct {
			Data map[string]interface{} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		return resp.Data
	}

	rData := call(uRejected.ID)
	statusRejected := rData["id_verify_status"] == IdVerifyStatusRejected
	reasonPresent := rData["id_verify_reject_reason"] == rejectReason

	sdData := call(uSecondDoc.ID)
	secondDocNoReason := sdData["id_verify_status"] == IdVerifyStatusUploaded && sdData["id_verify_reject_reason"] == ""

	pData := call(uPending.ID)
	pendingNoReason := pData["id_verify_status"] == IdVerifyStatusPendingReview && pData["id_verify_reject_reason"] == ""

	u1 := boolToken3486(statusRejected)
	u2 := boolToken3486(reasonPresent)
	u3 := boolToken3486(secondDocNoReason)
	u4 := boolToken3486(pendingNoReason)

	fmt.Printf("U1_REJECTED_STATUS=%d\n", u1)
	fmt.Printf("U2_REJECT_REASON_PRESENT=%d\n", u2)
	fmt.Printf("U3_SECOND_DOC_NO_REASON=%d\n", u3)
	fmt.Printf("U4_PENDING_NO_REASON=%d\n", u4)

	require.Equal(t, 1, u1, "rejected 用户 /users/me 必须返回 rejected")
	require.Equal(t, 1, u2, "rejected 用户 /users/me 必须返回驳回原因")
	require.Equal(t, 1, u3, "仅 second_doc rejected 必须 uploaded 且不泄漏原因")
	require.Equal(t, 1, u4, "pending_review 不得泄漏驳回原因")
}
