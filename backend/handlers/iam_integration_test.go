package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func skipIfNoIAM(t *testing.T) {
	if os.Getenv("BEACONIAM_INTERNAL_URL") == "" {
		t.Skip("BEACONIAM_INTERNAL_URL not set, skipping IAM integration test")
	}
	nsID := os.Getenv("IAM_NAMESPACE")
	pcID := os.Getenv("IAM_PC_CLIENT_ID")
	clientID := os.Getenv("IAM_CLIENT_ID")
	if nsID == "" && pcID == "" && clientID == "" {
		t.Skip("No IAM client ID set (IAM_NAMESPACE or IAM_PC_CLIENT_ID), skipping IAM integration test")
	}
	// #2284：外部 IAM 不可达时跳过（集成测试依赖外部服务，不得因连不上而红）。
	base := strings.TrimRight(os.Getenv("BEACONIAM_INTERNAL_URL"), "/")
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Get(base + "/api/v1/auth/public-key.pem")
	if err != nil {
		t.Skipf("IAM unavailable: %v", err)
	}
	resp.Body.Close()
}

func setupIAMTestDB(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.GetTestDB(t)
	if db == nil {
		return
	}
	testutil.SetDB(t, db)
}

func TestIAMIntegration_MerchantCreate(t *testing.T) {
	skipIfNoIAM(t)
	setupIAMTestDB(t)

	db := database.GetDB()

	tenantID := uuid.New().String()
	userID := uuid.New().String()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "project_admin")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	merchantHandler := NewMerchantHandler()
	router.POST("/api/merchants", merchantHandler.CreateMerchant)

	testCode := "test-merchant-" + uuid.New().String()[:8]
	merchantReq := map[string]interface{}{
		"name":           "Test Merchant IAM",
		"code":           testCode,
		"address":        "Test Address",
		"contact_phone":  "13800138000",
		"admin_name":     "Test Admin",
		"admin_username": "testadmin_" + uuid.New().String()[:8],
		"admin_email":    "test_" + uuid.New().String()[:8] + "@example.com",
		"admin_phone":    "13800138000",
	}

	body, _ := json.Marshal(merchantReq)
	req := httptest.NewRequest("POST", "/api/merchants", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	if w.Code == http.StatusCreated || w.Code == http.StatusOK {
		var response map[string]interface{}
		json.Unmarshal(w.Body.Bytes(), &response)
		assert.Equal(t, float64(20100), response["code"].(float64))

		data := response["data"].(map[string]interface{})
		assert.NotEmpty(t, data["id"])
		assert.NotEmpty(t, data["iam_org_id"], "org_id should be returned from IAM")
		assert.NotEmpty(t, data["iam_admin_id"], "admin_id should be returned from IAM")
		assert.Equal(t, "pending", data["confirmation"])

		db.Where("id = ?", data["id"]).Delete(&models.Merchant{})
	} else {
		t.Logf("Response: %s", w.Body.String())
	}
}

func TestIAMIntegration_SiteCreate(t *testing.T) {
	skipIfNoIAM(t)
	setupIAMTestDB(t)

	db := database.GetDB()

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	parentOrgID := uuid.New().String()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, parentOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "merchant_admin")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	siteHandler := NewSiteHandler()
	router.POST("/api/merchant/sites", siteHandler.CreateSite)

	siteReq := map[string]interface{}{
		"name":           "Test Site IAM",
		"address":        "Test Site Address",
		"type":           "direct",
		"latitude":       39.9042,
		"longitude":      116.4074,
		"phone":          "13800138001",
		"business_hours": "09:00-18:00",
	}

	body, _ := json.Marshal(siteReq)
	req := httptest.NewRequest("POST", "/api/merchant/sites", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	if w.Code == http.StatusCreated || w.Code == http.StatusOK {
		var response map[string]interface{}
		json.Unmarshal(w.Body.Bytes(), &response)
		assert.Equal(t, float64(20000), response["code"])

		data := response["data"].(map[string]interface{})
		site := data["site"].(map[string]interface{})
		assert.NotEmpty(t, site["id"])
		assert.NotEmpty(t, data["iam_org_id"], "site.org_id should be returned from IAM")
		assert.NotEqual(t, parentOrgID, data["iam_org_id"], "site.org_id should be different from merchant org_id")

		db.Where("id = ?", site["id"]).Delete(&models.Site{})
	} else {
		t.Logf("Response: %s", w.Body.String())
	}
}

func TestIAMIntegration_ConfirmationCallback(t *testing.T) {
	setupIAMTestDB(t)

	db := database.GetDB()

	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	sessionID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID) // #2443: strict schema tenant FK

	session := models.ConfirmationSession{
		ID:             sessionID,
		TenantID:       tenantID,
		OrgID:          orgID,
		UserID:         userID,
		ConfirmType:    "email",
		ConfirmTarget:  "test@example.com",
		ActionType:     "site_staff",
		ActionTargetID: uuid.New().String(),
		MerchantID:     uuid.New().String(),
		IAMSessionID:   uuid.New().String(),
		Status:         "waiting",
		Token:          uuid.New().String(),
		ExpiresAt:      time.Now().Add(24 * time.Hour),
	}
	require.NoError(t, db.Create(&session).Error)
	testfixtures.SeedSiteFK(t, db, session.ActionTargetID, tenantID) // #2443: site_members.site_id FK

	user := models.User{
		ID:          userID,
		TenantID:    tenantID,
		OrgID:       orgID,
		Name:        "Test User",
		Email:       "test@example.com",
		Status:      "pending",
		IsShadow:    true,
		CreditScore: 600,
	}
	require.NoError(t, db.Create(&user).Error)

	router := gin.New()
	confirmationHandler := NewConfirmationSessionHandler()
	router.GET("/api/iam/confirmation-callback", confirmationHandler.IAMConfirmationCallback)

	req := httptest.NewRequest("GET", "/api/iam/confirmation-callback?session="+sessionID+"&result=accept", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusFound, w.Code)
	location := w.Header().Get("Location")
	assert.Contains(t, location, "status=success")

	var updatedSession models.ConfirmationSession
	db.First(&updatedSession, "id = ?", sessionID)
	assert.Equal(t, "confirmed", updatedSession.Status)

	var updatedUser models.User
	db.First(&updatedUser, "id = ?", userID)
	assert.Equal(t, "active", updatedUser.Status)

	db.Where("id = ?", sessionID).Delete(&models.ConfirmationSession{})
	db.Where("id = ?", userID).Delete(&models.User{})
}

func TestIAMIntegration_ConfirmationCallback_Reject(t *testing.T) {
	setupIAMTestDB(t)

	db := database.GetDB()

	tenantID := uuid.New().String()
	orgID := uuid.New().String()
	userID := uuid.New().String()
	sessionID := uuid.New().String()

	session := models.ConfirmationSession{
		ID:             sessionID,
		TenantID:       tenantID,
		OrgID:          orgID,
		UserID:         userID,
		ConfirmType:    "email",
		ConfirmTarget:  "test@example.com",
		ActionType:     "merchant_admin",
		ActionTargetID: uuid.New().String(),
		MerchantID:     uuid.New().String(),
		Status:         "waiting",
		Token:          uuid.New().String(),
		ExpiresAt:      time.Now().Add(24 * time.Hour),
	}
	require.NoError(t, db.Create(&session).Error)

	router := gin.New()
	confirmationHandler := NewConfirmationSessionHandler()
	router.GET("/api/iam/confirmation-callback", confirmationHandler.IAMConfirmationCallback)

	req := httptest.NewRequest("GET", "/api/iam/confirmation-callback?session="+sessionID+"&result=reject", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusFound, w.Code)
	location := w.Header().Get("Location")
	assert.Contains(t, location, "status=rejected")

	var updatedSession models.ConfirmationSession
	db.First(&updatedSession, "id = ?", sessionID)
	assert.Equal(t, "rejected", updatedSession.Status)

	db.Where("id = ?", sessionID).Delete(&models.ConfirmationSession{})
}

func TestIAMIntegration_UserUpdate_EmailChange(t *testing.T) {
	skipIfNoIAM(t)
	setupIAMTestDB(t)

	db := database.GetDB()

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	iamSub := uuid.New().String()

	user := models.User{
		ID:          userID,
		IAMSub:      iamSub,
		TenantID:    tenantID,
		OrgID:       uuid.New().String(),
		Name:        "Test User",
		Email:       "old@example.com",
		Phone:       "13800138000",
		Status:      "active",
		IsShadow:    false,
		CreditScore: 600,
	}
	require.NoError(t, db.Create(&user).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		// #2971：写面门控要求 merchant_admin（tid==oid + ADMIN）且持 user:update(bit18)。
		// 该用例验证「邮箱变更 → email_confirmation=pending」，必须注入合法 actor 才能到达被测代码。
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "ADMIN")
		ctx = context.WithValue(ctx, middleware.ContextKeySysPerm, int64(1<<middleware.SysPermUserUpdate))
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	iamProxyHandler := NewIAMProxyHandler()
	router.PUT("/api/iam/users/:id", iamProxyHandler.UpdateIAMUser)

	updateReq := map[string]interface{}{
		"name":  "Updated Name",
		"email": "new@example.com",
		"phone": "13900139000",
	}

	body, _ := json.Marshal(updateReq)
	req := httptest.NewRequest("PUT", "/api/iam/users/"+iamSub, bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	if w.Code == http.StatusOK {
		var response map[string]interface{}
		json.Unmarshal(w.Body.Bytes(), &response)
		assert.Equal(t, float64(20000), response["code"])

		data := response["data"].(map[string]interface{})
		assert.Equal(t, "pending", data["email_confirmation"])
	}

	db.Where("id = ?", userID).Delete(&models.User{})
}

func setupMockIAMAndDB(t *testing.T) func() {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		return func() {}
	}
	testutil.SetDB(t, db)

	return func() { services.SetIAMInternalURLForTesting("") }
}

func newMockIAMServer(orgHandler, userHandler http.HandlerFunc) *httptest.Server {
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "mock-token",
			"expires_in":   3600,
			"token_type":   "Bearer",
		})
	})
	if orgHandler != nil {
		mux.HandleFunc("/api/v1/namespaces/", orgHandler)
		mux.HandleFunc("/api/v1/organizations/", orgHandler)
	} else {
		// Generic org-user bind/unbind response (org paths are not asserted in
		// most tests; the handler just needs to return 200).
		mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{
				"code":    20000,
				"message": "success",
			})
		})
	}
	if userHandler != nil {
		mux.HandleFunc("/api/v1/users/", userHandler)
	} else {
		// #2228：默认用户端点（角色模板赋值等）——成功应答
		mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000, "message": "success"})
		})
	}
	if orgHandler == nil {
		// #2228：命名空间解析 + 角色模板列表（邀请接受补授职能角色模板）
		mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "application/json")
			if strings.Contains(r.URL.Path, "/role-templates") {
				json.NewEncoder(w).Encode([]map[string]string{
					{"id": "tmpl-2228-site-member", "code": "site_member"},
					{"id": "tmpl-2228-site-admin", "code": "site_admin"},
					{"id": "tmpl-2228-repair-tech", "code": "repair_technician"},
					{"id": "tmpl-2228-merchant-staff", "code": "merchant_staff"},
				})
				return
			}
			json.NewEncoder(w).Encode(map[string]interface{}{"id": "mock-ns-2228"})
		})
	}
	return httptest.NewServer(mux)
}

func TestIAMMock_MerchantCreate_CallsIAM(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	orgCalled := false
	var orgPayload map[string]interface{}
	mockOrgID := uuid.New().String()

	mockIAM := newMockIAMServer(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && strings.HasPrefix(r.URL.Path, "/api/v1/namespaces/") {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{"id": "mock-ns", "name": "Mock NS"})
			return
		}
		if r.Method == "POST" {
			orgCalled = true
			json.NewDecoder(r.Body).Decode(&orgPayload)
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusCreated)
			json.NewEncoder(w).Encode(map[string]interface{}{
				"data": map[string]interface{}{
					"org_id":   mockOrgID,
					"admin_id": uuid.New().String(),
				},
			})
		}
	}, nil)
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	tenantID := uuid.New().String()
	adminUser := models.User{ID: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(), Name: "Mock Admin", Email: "admin@mock.com", Phone: "13800138000", Status: "active"}
	require.NoError(t, db.Create(&adminUser).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, "project-admin")
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "project_admin")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	handler := NewMerchantHandler()
	router.POST("/api/merchants", handler.CreateMerchant)

	body, _ := json.Marshal(map[string]interface{}{
		"name":          "Mock Merchant",
		"code":          "MOCK" + uuid.New().String()[:8],
		"address":       "Test Address",
		"contact_phone": "13800138000",
		"admin_uid":     adminUser.ID,
	})
	req := httptest.NewRequest("POST", "/api/merchants", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.True(t, orgCalled, "IAM CreateOrganization should be called")
	assert.Equal(t, "Mock Merchant", orgPayload["name"])
	assert.NotNil(t, orgPayload["admin_info"])

	var merchant models.Merchant
	require.NoError(t, db.Where("tenant_id = ?", tenantID).First(&merchant).Error)
	assert.Equal(t, mockOrgID, merchant.OrgID)
}

func TestIAMMock_SiteMemberAdd_CallsBind(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	bindCalled := false
	var bindPayload map[string]interface{}

	mockIAM := newMockIAMServer(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{"id": "mock-org", "name": "Mock Org"})
			return
		}
		if r.Method == "PUT" {
			bindCalled = true
			json.NewDecoder(r.Body).Decode(&bindPayload)
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{
				"code":    20000,
				"message": "success",
			})
		}
	}, nil)
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID) // #2443: strict schema tenant FK
	siteOrgID := uuid.New().String()

	site := models.Site{
		Name:     "Mock Site",
		TenantID: tenantID,
		OrgID:    siteOrgID,
		Status:   "active",
	}
	require.NoError(t, db.Create(&site).Error)

	user := models.User{
		ID:       uuid.New().String(),
		IAMSub:   "iam-user-mock",
		TenantID: tenantID,
		OrgID:    uuid.New().String(),
		Name:     "Mock User",
		Email:    "user@mock.com",
	}
	require.NoError(t, db.Create(&user).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "ADMIN")
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, "operator")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	handler := NewSiteMemberHandler()
	router.POST("/api/sites/:id/members", handler.AddMember)

	body, _ := json.Marshal(map[string]interface{}{
		"user_ids": []map[string]interface{}{
			{"user_id": user.ID, "role": "Staff"},
		},
	})
	req := httptest.NewRequest("POST", "/api/sites/"+site.ID+"/members", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.True(t, bindCalled, "IAM Bind API should be called")
	assert.Equal(t, "bind", bindPayload["action"])
	assert.Equal(t, "STAFF", bindPayload["role"])

	var member models.SiteMember
	require.NoError(t, db.Where("site_id = ? AND user_id = ?", site.ID, user.ID).First(&member).Error)
	assert.Equal(t, "Staff", member.Role)
}

func TestIAMMock_ConfirmationCallback_Failed(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	sessionID := uuid.New().String()

	user := models.User{
		ID:       userID,
		IAMSub:   userID,
		TenantID: tenantID,
		Name:     "Failed Test User",
		Email:    "failed@mock.com",
		OrgID:    uuid.New().String(),
		Status:   "pending",
	}
	require.NoError(t, db.Create(&user).Error)

	session := models.ConfirmationSession{
		ID:             sessionID,
		TenantID:       tenantID,
		OrgID:          uuid.New().String(),
		UserID:         userID,
		ConfirmType:    "email",
		ConfirmTarget:  "failed@mock.com",
		ActionType:     "merchant_admin",
		ActionTargetID: uuid.New().String(),
		MerchantID:     uuid.New().String(),
		IAMSessionID:   uuid.New().String(),
		Status:         "waiting",
		Token:          uuid.New().String(),
		ExpiresAt:      time.Now().Add(24 * time.Hour),
	}
	require.NoError(t, db.Create(&session).Error)

	handler := NewConfirmationSessionHandler()
	router := gin.New()
	router.GET("/api/iam/confirmation-callback", handler.IAMConfirmationCallback)

	req := httptest.NewRequest("GET", "/api/iam/confirmation-callback?session="+sessionID+"&result=failed", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusFound, w.Code)
	location := w.Header().Get("Location")
	assert.Contains(t, location, "status=failed")

	var updated models.ConfirmationSession
	require.NoError(t, db.Where("id = ?", sessionID).First(&updated).Error)
	assert.Equal(t, "failed", updated.Status)
}

func TestIAMMock_UserUpdate_EmailChange_ReturnsPending(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()

	updateCalled := false
	mockIAM := newMockIAMServer(nil, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "PUT" {
			updateCalled = true
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{
				"code":    20000,
				"message": "success",
			})
		}
	})
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	tenantID := uuid.New().String()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, "operator")
		// #2971：同上，注入 merchant_admin + bit18，保持 updateCalled / email_confirmation 断言不变。
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "ADMIN")
		ctx = context.WithValue(ctx, middleware.ContextKeySysPerm, int64(1<<middleware.SysPermUserUpdate))
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	handler := NewIAMProxyHandler()
	router.PUT("/api/iam/users/:id", handler.UpdateIAMUser)

	body, _ := json.Marshal(map[string]interface{}{
		"name":  "Updated Name",
		"email": "newemail@mock.com",
		"phone": "13900139000",
	})
	req := httptest.NewRequest("PUT", "/api/iam/users/some-iam-id", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.True(t, updateCalled, "IAM UpdateUser should be called")
	assert.Equal(t, http.StatusOK, w.Code)

	var response map[string]interface{}
	json.Unmarshal(w.Body.Bytes(), &response)
	data := response["data"].(map[string]interface{})
	assert.Equal(t, "pending", data["email_confirmation"])
}

// TestIAMIntegration_DualRoleBindings verifies that creating a merchant
// binds the admin with dual roles: OWNER (org role for IAM) + merchant_admin (functional role).
func TestIAMIntegration_DualRoleBindings(t *testing.T) {
	skipIfNoIAM(t)
	setupIAMTestDB(t)

	tenantID := uuid.New().String()
	adminID := uuid.New().String()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, adminID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "project_admin")
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, "09496ff3-337f-46eb-bc46-cbac534983a0")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})

	merchantHandler := NewMerchantHandler()
	router.POST("/api/merchants", merchantHandler.CreateMerchant)

	uniq := uuid.New().String()[:8]
	merchantReq := map[string]interface{}{
		"name":            "Test DualRole " + uniq,
		"address":         "Test",
		"admin_name":      "DualRole Admin",
		"admin_username":  "dualrole_" + uniq,
		"admin_email":     "dualrole_" + uniq + "@example.com",
		"admin_phone":     "13800000" + uniq,
		"skip_activation": true,
	}

	body, _ := json.Marshal(merchantReq)
	req := httptest.NewRequest("POST", "/api/merchants", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	if token := os.Getenv("TEST_IAM_TOKEN"); token != "" {
		req.Header.Set("Authorization", token)
	}
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var resp map[string]interface{}
	json.Unmarshal(w.Body.Bytes(), &resp)

	if w.Code != http.StatusOK && w.Code != http.StatusCreated {
		respMsg := fmt.Sprintf("%v", resp["message"])
		if strings.Contains(respMsg, "IAM") || strings.Contains(respMsg, "401") || strings.Contains(respMsg, "authorization") {
			t.Skipf("IAM service not available, skipping: %s", respMsg)
		}
		t.Fatalf("merchant create failed with code %d: %s", w.Code, w.Body.String())
	}

	t.Logf("Merchant create response: %s", w.Body.String())

	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "response should have data")
	iamOrgID := data["iam_org_id"].(string)
	require.NotEmpty(t, iamOrgID)
	adminIAMSub := data["iam_admin_id"].(string)
	require.NotEmpty(t, adminIAMSub)

	// Verify IAM user_org_relations via psql
	iamResult, _ := queryIAMUserOrgRelation(adminIAMSub, iamOrgID)
	if iamResult != nil {
		t.Logf("IAM record: role=%q functional_roles=%q", iamResult.Role, iamResult.FunctionalRoles)
		assert.Equal(t, "OWNER", iamResult.Role, "IAM org role should be OWNER")
		assert.Contains(t, iamResult.FunctionalRoles, "merchant_admin", "functional roles should include merchant_admin")
	} else {
		t.Fatalf("could not query IAM user_org_relations for user=%s org=%s", adminIAMSub, iamOrgID)
	}

	// Cleanup
	db := database.GetDB()
	db.Where("id = ?", data["id"]).Delete(&models.Merchant{})
	db.Where("iam_sub = ?", adminIAMSub).Delete(&models.User{})
	db.Where("id = ?", iamOrgID).Delete(&models.Tenant{})
}

type dualRoleResult struct {
	Role            string
	FunctionalRoles string
}

func queryIAMUserOrgRelation(userID, orgID string) (*dualRoleResult, error) {
	cmd := exec.Command("psql",
		"-h", "localhost",
		"-U", "iam_user",
		"-d", "beaconiam_debug",
		"-t", "-A",
		"-c", "SELECT role, COALESCE(functional_roles::text,'[]') FROM user_org_relations WHERE user_id = '"+userID+"' AND org_id = '"+orgID+"' LIMIT 1",
	)
	cmd.Env = append(os.Environ(), "PGPASSWORD=iam_secret_2026")
	out, err := cmd.Output()
	if err != nil {
		return nil, err
	}
	fields := strings.SplitN(strings.TrimSpace(string(out)), "|", 2)
	if len(fields) != 2 || fields[0] == "" {
		return nil, nil
	}
	return &dualRoleResult{Role: fields[0], FunctionalRoles: fields[1]}, nil
}

func TestAddMember_ExistingAccount_Returns40902_NoAttach(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	conflictUser := services.User{
		ID:       "u-lisi-1",
		Username: "lisi",
		Name:     "李四",
		Email:    "nanjing_head@tuneloop.com",
	}
	mockIAM := newMockIAMServer(nil, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{"users": []services.User{conflictUser}})
			return
		}
		t.Errorf("POST /api/v1/users must not be called when username conflicts with a different account")
	})
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	tenantID := uuid.New().String()
	site := models.Site{
		Name:     "New Conflict Site",
		TenantID: tenantID,
		OrgID:    uuid.New().String(),
		Status:   "active",
	}
	require.NoError(t, db.Create(&site).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "ADMIN")
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, "operator")
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	handler := NewSiteMemberHandler()
	router.POST("/api/sites/:id/members", handler.AddMember)

	body, _ := json.Marshal(map[string]interface{}{
		"new_users": []map[string]interface{}{
			{"username": "lisi", "name": "李四", "email": "xjk_admin@tuneloop.com", "phone": "555123", "role": "site_admin"},
		},
		"skip_activation": true,
	})
	req := httptest.NewRequest("POST", "/api/sites/"+site.ID+"/members", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusConflict, w.Code, "identifier already registered must return 409")
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
		Data    struct {
			Registered bool `json:"registered"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	// #2028 Step 2（一人一号）：不允许管理员挂接既有账户，返回明确指引；
	// 不再返回可挂接的 conflicts 清单。
	require.Equal(t, 40902, resp.Code)
	require.True(t, resp.Data.Registered)
	require.NotEmpty(t, resp.Message)
	require.NotContains(t, w.Body.String(), "conflicts")
}

func TestAddMember_ExistingAccount_SameMerchant_Returns40902_NoAttach(t *testing.T) {
	cleanup := setupMockIAMAndDB(t)
	defer cleanup()
	db := database.GetDB()

	conflictUser := services.User{
		ID:       "6e493294-a257-47c2-8dd1-39999d9493cc",
		Username: "lisi",
		Name:     "李四",
		Email:    "nanjing_head@tuneloop.com",
		Phone:    "342989",
	}
	mockIAM := newMockIAMServer(nil, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(map[string]interface{}{"users": []services.User{conflictUser}})
			return
		}
		t.Errorf("POST /api/v1/users must not be called when username conflicts with a different account")
	})
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID) // #2443: strict schema tenant FK
	otherSite := models.Site{
		Name:     "测试商户",
		TenantID: tenantID,
		OrgID:    uuid.New().String(),
		Status:   "active",
	}
	require.NoError(t, db.Create(&otherSite).Error)
	testfixtures.SeedUserFK(t, db, conflictUser.ID, tenantID, otherSite.OrgID) // #2443: site_members.user_id FK
	testfixtures.SeedTenantFK(t, db, tenantID)                                 // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{
		TenantID: tenantID,
		SiteID:   otherSite.ID,
		UserID:   conflictUser.ID,
		Role:     "site_member",
	}).Error)

	currentSite := models.Site{
		Name:     "新街口店",
		TenantID: tenantID,
		OrgID:    uuid.New().String(),
		Status:   "active",
	}
	require.NoError(t, db.Create(&currentSite).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "ADMIN")
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, "operator")
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	handler := NewSiteMemberHandler()
	router.POST("/api/sites/:id/members", handler.AddMember)

	body, _ := json.Marshal(map[string]interface{}{
		"new_users": []map[string]interface{}{
			{"username": "lisi", "name": "李四", "email": "xjk_admin@tuneloop.com", "phone": "555123", "role": "site_admin"},
		},
		"skip_activation": true,
	})
	req := httptest.NewRequest("POST", "/api/sites/"+currentSite.ID+"/members", bytes.NewBuffer(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	require.Equal(t, http.StatusConflict, w.Code)
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
		Data    struct {
			Registered bool `json:"registered"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	// #2028 Step 2：同商户已有成员身份也不例外——不走管理员挂接，
	// 由本人自助加入（一人一号）。
	require.Equal(t, 40902, resp.Code)
	require.True(t, resp.Data.Registered)
	require.NotEmpty(t, resp.Message)
	require.NotContains(t, w.Body.String(), "conflicts")
}
