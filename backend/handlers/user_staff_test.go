package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

func setupUserStaffTest(t *testing.T) (db *gorm.DB, handler *UserStaffHandler, tenantID, userID string) {
	gin.SetMode(gin.TestMode)
	dbConn := testfixtures.GetTestDB(t)
	database.SetDB(dbConn)

	db = database.GetDB()

	handler = &UserStaffHandler{}
	tenantID = uuid.New().String()
	userID = uuid.New().String()

	return db, handler, tenantID, userID
}

var testUserSeq int

func createTestUser(t *testing.T, db *gorm.DB, tenantID string) string {
	testUserSeq++
	userID := uuid.New().String()
	user := models.User{
		ID:        userID,
		IAMSub:    uuid.New().String(),
		TenantID:  tenantID,
		OrgID:     tenantID,
		Name:      "Test User",
		Phone:     fmt.Sprintf("138%08d", testUserSeq),
		Email:     fmt.Sprintf("test%d@example.com", testUserSeq),
		Status:    "active",
		Position:  "staff",
		Role:      "staff",
		CreatedAt: time.Now(),
		UpdatedAt: time.Now(),
	}
	err := db.Create(&user).Error
	require.NoError(t, err)
	return userID
}
func TestUpdateUser_SiteIDNoChange(t *testing.T) {
	_, handler, tenantID, _ := setupUserStaffTest(t)
	createdUserID := createTestUser(t, database.GetDB(), tenantID)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, createdUserID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/users/:id", handler.UpdateUser)

	reqBody := map[string]interface{}{
		"name": "Updated Name",
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/users/"+createdUserID, bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &resp)
	require.NoError(t, err)
	assert.Equal(t, 20000, resp.Code)
}

func TestUpdateUser_UserNotFound(t *testing.T) {
	_, handler, tenantID, userID := setupUserStaffTest(t)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/users/:id", handler.UpdateUser)

	reqBody := map[string]interface{}{
		"name": "Ghost User",
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/users/"+uuid.New().String(), bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusNotFound, w.Code)
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &resp)
	require.NoError(t, err)
	assert.Equal(t, 40400, resp.Code)
}

// userStaffIAMStub records calls so a test can assert that the IAM unbind was
// actually attempted (a local-only clear would otherwise still pass).
type userStaffIAMStub struct {
	unbindCalls int32
}

// stubUserStaffIAM starts a minimal beaconiam stub (client-credentials token +
// the bind/unbind endpoint used by UpdateUser/#2466 site transfer). The real
// service is never contacted; `unbindStatus` injects the unbind outcome.
// Pattern mirrors user_site_transfer_2466_test.go / merchant_member_test.go.
func stubUserStaffIAM(t *testing.T, unbindStatus int) *userStaffIAMStub {
	t.Helper()
	stub := &userStaffIAMStub{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if strings.HasSuffix(r.URL.Path, "/auth/token") {
			_, _ = w.Write([]byte(`{"access_token":"test-token","expires_in":3600,"token_type":"Bearer"}`))
			return
		}
		if strings.HasSuffix(r.URL.Path, "/bind") && r.Method == http.MethodPut {
			atomic.AddInt32(&stub.unbindCalls, 1)
			if unbindStatus != http.StatusOK {
				w.WriteHeader(unbindStatus)
				_, _ = w.Write([]byte(`{"code":50000,"message":"injected unbind failure"}`))
				return
			}
		}
		_, _ = w.Write([]byte(`{"code":20000,"data":{}}`))
	}))
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() {
		services.SetIAMInternalURLForTesting("")
		srv.Close()
	})
	return stub
}

func putUpdateUser(t *testing.T, handler *UserStaffHandler, tenantID, actorID, targetUserID string, body map[string]interface{}) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, actorID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/users/:id", handler.UpdateUser)
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest("PUT", "/api/users/"+targetUserID, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w
}

// #3358 D4：清空归属网点 = membership 派生 org + IAM unbind（#3180 D4）。
// unbind 成功后 users.org_id 置 NULL（旧 skip 文案已过时：IAM mock 早已可用）。
func TestUpdateUser_SiteIDClear(t *testing.T) {
	iam := stubUserStaffIAM(t, http.StatusOK)
	db, handler, tenantID, _ := setupUserStaffTest(t)
	testfixtures.SeedTenantFK(t, db, tenantID)

	orgID := uuid.New().String()
	siteID := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "clear-site", Status: "active"}).Error)

	userID := createTestUser(t, db, tenantID)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"org_id": orgID, "role": "site_member"}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID, UserID: userID,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)

	w := putUpdateUser(t, handler, tenantID, userID, userID,
		map[string]interface{}{"site_id": "00000000-0000-0000-0000-000000000000"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	assert.Equal(t, 20000, resp.Code)

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	assert.Equal(t, "", strings.TrimSpace(u.OrgID), "users.org_id must be cleared")
	// "IAM first, local cache second": a local-only clear must not pass.
	assert.Equal(t, int32(1), atomic.LoadInt32(&iam.unbindCalls),
		"IAM unbind endpoint must be called exactly once before clearing users.org_id")
}

func TestUpdateUser_SiteIDChanged_SiteNotFound(t *testing.T) {
	_, handler, tenantID, _ := setupUserStaffTest(t)
	createdUserID := createTestUser(t, database.GetDB(), tenantID)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, createdUserID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.PUT("/api/users/:id", handler.UpdateUser)

	nonexistentSiteID := uuid.New().String()
	reqBody := map[string]interface{}{
		"site_id": nonexistentSiteID,
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("PUT", "/api/users/"+createdUserID, bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusBadRequest, w.Code)
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &resp)
	require.NoError(t, err)
	assert.Equal(t, 40001, resp.Code)
}

// TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate verifies that when IAM
// unbind fails during a cross-org site_id change, the handler returns 502
// (http.StatusBadGateway — performSiteTransfer's contract, #2466) and neither
// users.org_id nor site_members.site_id is modified.
func TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate(t *testing.T) {
	iam := stubUserStaffIAM(t, http.StatusInternalServerError)
	db, handler, tenantID, _ := setupUserStaffTest(t)
	testfixtures.SeedTenantFK(t, db, tenantID)

	orgA := uuid.New().String()
	orgB := uuid.New().String()
	siteA := uuid.New().String()
	siteB := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{ID: siteA, TenantID: tenantID, OrgID: orgA, Name: "site-A", Status: "active"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: siteB, TenantID: tenantID, OrgID: orgB, Name: "site-B", Status: "active"}).Error)

	userID := createTestUser(t, db, tenantID)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", userID).
		Updates(map[string]interface{}{"org_id": orgA, "role": "site_member"}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteA, UserID: userID,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)

	w := putUpdateUser(t, handler, tenantID, userID, userID,
		map[string]interface{}{"site_id": siteB})
	require.Equal(t, http.StatusBadGateway, w.Code, w.Body.String())

	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	assert.Equal(t, 50000, resp.Code)

	var u models.User
	require.NoError(t, db.First(&u, "id = ?", userID).Error)
	assert.Equal(t, orgA, u.OrgID, "users.org_id must stay on the old org")

	var row models.SiteMember
	require.NoError(t, db.Where("user_id = ?", userID).First(&row).Error)
	assert.Equal(t, siteA, row.SiteID, "site_members.site_id must stay on the old site")
	assert.Equal(t, int32(1), atomic.LoadInt32(&iam.unbindCalls),
		"the 502 must come from the IAM unbind call, not from a local pre-check")
}
