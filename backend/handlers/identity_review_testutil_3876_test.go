package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func tlog3876(t *testing.T, name string, ok bool) {
	t.Helper()
	v := 0
	if ok {
		v = 1
	}
	t.Logf("%s=%d", name, v)
}

func strPtr3876(s string) *string { return &s }

type testUser3876 struct {
	ID       string
	IAMSub   string
	TenantID string
}

func seedUser3876(t *testing.T, db *gorm.DB, mutate func(*models.User)) testUser3876 {
	t.Helper()
	id := uuid.NewString()
	u := models.User{
		ID: id, IAMSub: id,
		TenantID: uuid.NewString(), OrgID: uuid.NewString(),
		Username: "u3876-" + id[:8], Name: "3876 User", Status: "active", Role: "USER",
		IsShadow: false,
	}
	if mutate != nil {
		mutate(&u)
	}
	require.NoError(t, db.Create(&u).Error)
	return testUser3876{ID: u.ID, IAMSub: u.IAMSub, TenantID: u.TenantID}
}

func seedBatch3876(t *testing.T, db *gorm.DB, userID, kind, status string, mutate func(*models.FaceCaptureBatch)) models.FaceCaptureBatch {
	t.Helper()
	now := time.Now()
	b := models.FaceCaptureBatch{
		ID: uuid.NewString(), UserID: userID, Kind: kind, Status: status,
		SubmittedAt: now, CreatedAt: now,
	}
	if mutate != nil {
		mutate(&b)
	}
	require.NoError(t, db.Create(&b).Error)
	return b
}

func seedMediaAsset3876(t *testing.T, db *gorm.DB, sourceType, sourceID, fileType, key string) models.MediaAsset {
	t.Helper()
	a := models.MediaAsset{
		ID: uuid.NewString(), StorageKey: key, SourceType: sourceType, SourceID: sourceID,
		IsReferenced: true, RefCount: 1, FileSize: 100, FileType: fileType,
		CreatedAt: time.Now(), LastReferencedAt: time.Now(),
	}
	require.NoError(t, db.Create(&a).Error)
	return a
}

func reviewRouter3876(t *testing.T, operatorID string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, operatorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	h := &FaceReviewHandler{}
	router.GET("/admin/face-review/queue", h.Queue)
	router.POST("/admin/face-review/:batchId/open", h.OpenSession)
	router.POST("/admin/face-review/:batchId", h.Review)
	router.GET("/admin/face-review/history", h.History)
	router.GET("/admin/face-review/user/:userId", h.UserBatches)
	return router
}

func identityUserRouter3876(t *testing.T, iamSub string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, iamSub)
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, "")
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "USER")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	fch := &FaceCaptureHandler{}
	uo := NewUserOnboardingHandler()
	sh := &UserStaffHandler{}
	router.POST("/user/face-capture", fch.SubmitFaceCapture)
	router.GET("/user/face-capture/status", fch.GetFaceCaptureStatus)
	router.POST("/user/identity/submit", SubmitIdentityReview)
	router.POST("/user/id-photo", uo.UploadIDPhoto)
	router.GET("/user/id-photos", uo.GetIdPhotos)
	router.DELETE("/user/id-photo", uo.DeleteIdPhoto)
	router.POST("/admin/user-management/:id/id-photo", uo.AdminUploadIDPhoto)
	router.DELETE("/admin/user-management/:id/id-photo", uo.AdminDeleteIdPhoto)
	router.GET("/users/me", sh.GetCurrentUser)
	router.PUT("/users/me", sh.UpdateCurrentUser)
	return router
}

func openReview3876(t *testing.T, router *gin.Engine, batchID string) (string, map[string]interface{}) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/admin/face-review/"+batchID+"/open", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	token, _ := resp.Data["session_token"].(string)
	require.NotEmpty(t, token)
	return token, resp.Data
}

func postReview3876(t *testing.T, router *gin.Engine, batchID string, payload map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	raw, err := json.Marshal(payload)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/admin/face-review/"+batchID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

func reloadUser3876(t *testing.T, db *gorm.DB, id string) models.User {
	t.Helper()
	var u models.User
	require.NoError(t, db.Where("id = ?", id).First(&u).Error)
	return u
}

func ensureDB3876(t *testing.T) *gorm.DB {
	t.Helper()
	db := database.GetDB()
	if db == nil {
		t.Fatalf("database not initialized")
	}
	return db
}

var _ = fmt.Sprintf

// postReviewCompat3876 lets legacy #3298/#3547 etc tests keep their old
// action-based request shape by opening a session first and translating the
// legacy payload into the #3876 row-level/token contract.
func postReviewCompat3876(t *testing.T, router routerInterface3876, batchID string, body map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	if body != nil {
		if _, ok := body["session_token"]; ok {
			raw, err := json.Marshal(body)
			require.NoError(t, err)
			req := httptest.NewRequest(http.MethodPost, "/admin/face-review/"+batchID, bytes.NewReader(raw))
			req.Header.Set("Content-Type", "application/json")
			w := httptest.NewRecorder()
			router.ServeHTTP(w, req)
			return w
		}
	}
	basePath := "/admin/face-review/"
	var openW *httptest.ResponseRecorder
	for _, candidate := range []string{"/admin/face-review/", "/api/admin/face-review/"} {
		openReq := httptest.NewRequest(http.MethodPost, candidate+batchID+"/open", nil)
		w := httptest.NewRecorder()
		router.ServeHTTP(w, openReq)
		openW = w
		basePath = candidate
		if w.Code != http.StatusNotFound {
			break
		}
	}
	if openW.Code != http.StatusOK {
		return openW
	}
	var openResp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(openW.Body.Bytes(), &openResp))
	token, _ := openResp.Data["session_token"].(string)
	kind, _ := openResp.Data["kind"].(string)
	includes, _ := openResp.Data["includes_second_doc"].(bool)

	action, _ := body["action"].(string)
	primary := map[string]interface{}{}
	switch action {
	case "approve":
		primary["decision"] = "accepted"
	case "reject":
		primary["decision"] = "rejected"
	}
	for _, k := range []string{"real_name", "id_card_no", "id_card_expire", "id_card_authority", "id_card_address", "reject_code", "reason"} {
		if v, ok := body[k]; ok {
			primary[k] = v
		}
	}
	payload := map[string]interface{}{
		"session_token": token,
		"primary":       primary,
	}
	if v, ok := body["name_matches_id_card"]; ok {
		payload["name_matches_id_card"] = v
	}
	if includes || kind == faceCaptureKindSecondDoc {
		second := map[string]interface{}{}
		if action == "reject" {
			second["decision"] = "rejected"
		} else {
			second["decision"] = "accepted"
		}
		for _, k := range []string{"reject_code", "reason"} {
			if v, ok := body[k]; ok {
				second[k] = v
			}
		}
		payload["second_doc"] = second
	}
	raw, err := json.Marshal(payload)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, basePath+batchID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

// suspendPendingUniqueIndex3876 temporarily drops the single-pending unique
// index so legacy-fixture tests can seed multiple pending rows, then cleans up
// pending rows and restores the index after the test.
func suspendPendingUniqueIndex3876(t *testing.T, db *gorm.DB) {
	t.Helper()
	require.NoError(t, db.Exec("DROP INDEX IF EXISTS uq_face_capture_batches_user_pending").Error)
	t.Cleanup(func() {
		_ = db.Exec("UPDATE face_capture_batches SET status = 'rejected' WHERE status = 'pending'").Error
		_ = db.Exec("CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_pending ON face_capture_batches (user_id) WHERE status = 'pending'").Error
	})
}
