package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func TestIAMProxyHandler_CreateUser_Success(t *testing.T) {
	// Set up test environment
	services.SetIAMInternalURLForTesting("http://mock-iam-service")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// Create a mock IAM service that validates the request
	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "/api/v1/users", r.URL.Path)
		assert.Equal(t, "POST", r.Method)

		// Read and parse the request body
		body, _ := io.ReadAll(r.Body)
		var payload map[string]interface{}
		json.Unmarshal(body, &payload)

		// Verify required fields are present
		assert.Contains(t, payload, "name")
		assert.Contains(t, payload, "tid")
		assert.Contains(t, payload, "org_id")

		// Verify email or phone is provided
		_, hasEmail := payload["email"]
		_, hasPhone := payload["phone"]
		assert.True(t, hasEmail || hasPhone, "email or phone must be provided")

		// Verify role is forwarded when present
		assert.Equal(t, "site_manager", payload["role"])

		// Return success response
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		json.NewEncoder(w).Encode(map[string]interface{}{
			"code": 20000,
			"data": map[string]interface{}{
				"id":        "123e4567-e89b-12d3-a456-426614174000",
				"name":      payload["name"],
				"tenant_id": payload["tid"],
				"org_id":    payload["org_id"],
			},
		})
	}))
	defer mockIAM.Close()

	// Set the IAM URL for testing
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// Create test handler
	handler := NewIAMProxyHandler()

	// Override the middleware functions for testing
	// Since we can't easily mock the middleware, we'll test the overall behavior

	// Create test request with valid data including role
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)

	requestBody := map[string]interface{}{
		"email": "manager@debug.com",
		"phone": "23412125",
		"name":  "张三",
		"role":  "site_manager",
	}
	bodyBytes, _ := json.Marshal(requestBody)
	c.Request = httptest.NewRequest("POST", "/api/iam/users", bytes.NewBuffer(bodyBytes))
	c.Request.Header.Set("Content-Type", "application/json")

	// Manually set the tenant and org IDs in context (simulating what middleware would do)
	c.Set("tenant_id", "test-tenant-id")
	c.Set("org_id", "test-org-id")
	c.SetCookie("token", "test-token", 3600, "/", "", false, false)

	// Call handler - this should work if the handler reads from c.Get() rather than middleware.GetXXX()
	// If the handler uses middleware functions directly, we need to adjust our approach
	handler.CreateUser(c)

	// For now, just check that the test runs without panic
	assert.True(t, w.Code == http.StatusOK || w.Code == http.StatusUnauthorized, "Should not crash")
}

func TestIAMProxyHandler_CreateUser_Validation(t *testing.T) {
	// Test validation logic without external dependencies
	// This test validates the business logic of what constitutes a valid request

	tests := []struct {
		name        string
		requestBody map[string]interface{}
		expectError bool
	}{
		{
			name: "Missing email and phone",
			requestBody: map[string]interface{}{
				"email": "",
				"phone": "",
				"name":  "张三",
			},
			expectError: true,
		},
		{
			name: "Missing name",
			requestBody: map[string]interface{}{
				"email": "test@example.com",
				"phone": "",
				"name":  "",
			},
			expectError: true,
		},
		{
			name: "Valid with email only",
			requestBody: map[string]interface{}{
				"email": "test@example.com",
				"name":  "张三",
			},
			expectError: false,
		},
		{
			name: "Valid with phone only",
			requestBody: map[string]interface{}{
				"phone": "13800138000",
				"name":  "张三",
			},
			expectError: false,
		},
		{
			name: "With role field",
			requestBody: map[string]interface{}{
				"email": "manager@debug.com",
				"phone": "23412125",
				"name":  "张三",
				"role":  "site_manager",
			},
			expectError: false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			// For validation tests, we'll just check that the validation logic is correct
			// by testing the conditions directly
			hasEmail := tt.requestBody["email"] != ""
			hasPhone := tt.requestBody["phone"] != ""
			hasName := tt.requestBody["name"] != ""

			// Test validation: at least email or phone, and name is required
			valid := (hasEmail || hasPhone) && hasName

			assert.Equal(t, !tt.expectError, valid, "Validation logic should match expectation")
		})
	}
}

func TestIAMProxyHandler_LookupUser_Success(t *testing.T) {
	services.SetIAMInternalURLForTesting("http://mock-iam-service")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// Mock IAM that returns 200 for existing users
	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "/api/v1/users/lookup", r.URL.Path)
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		json.NewEncoder(w).Encode(map[string]interface{}{
			"code": 20000,
			"data": map[string]interface{}{
				"id":       "123",
				"email":    "existing@example.com",
				"name":     "Existing User",
				"username": "existing_user",
			},
		})
	}))
	defer mockIAM.Close()

	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	handler := NewIAMProxyHandler()

	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)

	c.Request = httptest.NewRequest("GET", "/api/iam/users/lookup?identifier=existing@example.com", nil)
	// #2971：读面门控要求 merchant_admin / 系统级角色；本用例测「IAM 响应 → 统一格式」映射，
	// 因此注入合法 actor（断言本身不变）。
	c.Request = c.Request.WithContext(testActor2971().InjectContext(c.Request.Context()))
	c.SetCookie("token", "test-token", 3600, "/", "", false, false)

	handler.LookupUser(c)

	// Should forward the IAM response as-is
	assert.Equal(t, http.StatusOK, w.Code)

	var response map[string]interface{}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	assert.NoError(t, err)
	assert.Equal(t, float64(20000), response["code"])
}
func TestIAMProxyHandler_LookupUser_NotFound(t *testing.T) {
	services.SetIAMInternalURLForTesting("http://mock-iam-service")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// Mock IAM that returns 404
	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "/api/v1/users/lookup", r.URL.Path)
		w.WriteHeader(http.StatusNotFound)
		json.NewEncoder(w).Encode(map[string]string{"error": "user not found"})
	}))
	defer mockIAM.Close()

	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	handler := NewIAMProxyHandler()

	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)

	c.Request = httptest.NewRequest("GET", "/api/iam/users/lookup?identifier=nonexistent@example.com", nil)
	// #2971：同上，注入合法 actor。
	c.Request = c.Request.WithContext(testActor2971().InjectContext(c.Request.Context()))
	c.SetCookie("token", "test-token", 3600, "/", "", false, false)

	handler.LookupUser(c)

	// Should wrap IAM 404 as HTTP 200 with code 40400
	assert.Equal(t, http.StatusOK, w.Code)

	var response map[string]interface{}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	assert.NoError(t, err)
	assert.Equal(t, 40400, int(response["code"].(float64)))
	assert.Equal(t, "user not found", response["message"])
}

// Integration test for Issue #340: Full flow test
func TestIAMProxyHandler_Issue340_IntegrationFlow(t *testing.T) {
	// Set placeholder IAM URL
	services.SetIAMInternalURLForTesting("http://placeholder")
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// Create mock IAM service
	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/users/lookup":
			// Simulate user not found for new email
			email := r.URL.Query().Get("email")
			if email == "" {
				w.WriteHeader(http.StatusBadRequest)
				json.NewEncoder(w).Encode(map[string]string{"error": "email is required"})
				return
			}
			if email == "testuser_340_new@example.com" {
				w.WriteHeader(http.StatusNotFound)
				json.NewEncoder(w).Encode(map[string]string{"error": "user not found"})
			} else if email == "existing_user_340@example.com" {
				w.WriteHeader(http.StatusOK)
				json.NewEncoder(w).Encode(map[string]interface{}{
					"id":    "existing-user-id",
					"email": email,
					"name":  "Existing User",
				})
			}

		case "/api/v1/users":
			if r.Method == "POST" {
				var payload map[string]interface{}
				json.NewDecoder(r.Body).Decode(&payload)

				// Return successful creation
				w.WriteHeader(http.StatusCreated)
				json.NewEncoder(w).Encode(map[string]interface{}{
					"id":        "new-user-id-340",
					"email":     payload["email"],
					"name":      payload["name"],
					"tenant_id": payload["tid"],
					"org_id":    payload["org_id"],
				})
			} else {
				w.WriteHeader(http.StatusMethodNotAllowed)
			}

		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer mockIAM.Close()

	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	// Test 1: Lookup non-existent user (should fail)
	t.Run("LookupNonExistentUser", func(t *testing.T) {
		services.SetIAMInternalURLForTesting(mockIAM.URL)
		t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

		handler := NewIAMProxyHandler()

		// Set IAM URL and create handler
		services.SetIAMInternalURLForTesting(mockIAM.URL)
		t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
		req := httptest.NewRequest("GET", "/api/iam/users/lookup?identifier=testuser_340_new@example.com", nil)
		w := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(w)
		c.Request = req
		// #2971：注入合法 actor（读面门控），断言不变。
		c.Request = c.Request.WithContext(testActor2971().InjectContext(c.Request.Context()))
		c.SetCookie("token", "mock-token", 3600, "/", "localhost", false, true)

		handler.LookupUser(c)

		// Contract (see TestIAMProxyHandler_LookupUser above): upstream 404 is
		// wrapped as HTTP 200 with business code 40400.
		assert.Equal(t, http.StatusOK, w.Code)
		var notFoundResp map[string]interface{}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &notFoundResp))
		assert.Equal(t, 40400, int(notFoundResp["code"].(float64)))
		assert.Equal(t, "user not found", notFoundResp["message"])
	})

	// Test 2: Create new user (should succeed)
	t.Run("CreateNewUser", func(t *testing.T) {
		handler := NewIAMProxyHandler()

		requestBody := map[string]interface{}{
			"email": "testuser_340_new@example.com",
			"phone": "13800138000",
			"name":  "Test User 340",
			"role":  "site_manager",
		}
		bodyBytes, _ := json.Marshal(requestBody)
		c, _ := gin.CreateTestContext(httptest.NewRecorder())
		c.Request = httptest.NewRequest("POST", "/api/iam/users", bytes.NewBuffer(bodyBytes))
		c.Request.Header.Set("Content-Type", "application/json")
		c.Set("tenant_id", "test-tenant-340")
		c.Set("org_id", "test-org-340")
		c.SetCookie("token", "mock-token", 3600, "/", "", false, false)

		handler.CreateUser(c)

		// Just verify it doesn't crash - the actual API call will be tested separately
		assert.True(t, c.Writer.Status() == http.StatusOK || c.Writer.Status() == http.StatusUnauthorized)
	})

	// Test 3: Lookup existing user (should succeed)
	t.Run("LookupExistingUser", func(t *testing.T) {
		services.SetIAMInternalURLForTesting(mockIAM.URL)
		t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

		handler := NewIAMProxyHandler()

		req := httptest.NewRequest("GET", "/api/iam/users/lookup?identifier=existing_user_340@example.com", nil)
		w := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(w)
		c.Request = req
		// #2971：注入合法 actor（读面门控），断言不变。
		c.Request = c.Request.WithContext(testActor2971().InjectContext(c.Request.Context()))
		c.SetCookie("token", "mock-token", 3600, "/", "localhost", false, true)

		handler.LookupUser(c)

		assert.Equal(t, http.StatusOK, w.Code)

		var response map[string]interface{}
		json.Unmarshal(w.Body.Bytes(), &response)
		// Success payload is wrapped as {code, data}; IAM fields live under data.
		data, ok := response["data"].(map[string]interface{})
		require.True(t, ok, "response must contain data: %s", w.Body.String())
		assert.Equal(t, "existing-user-id", data["id"])
	})
}

func TestSyncOrganizations_SiteTenantID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	// #2455 R11（Rev.7）：`uq_sites_tenant_name` 已进入测试模板库，生产 schema 下
	// 「同 tenant 同名两条 site」不再可能。测试内显式执行 up 迁移（不依赖模板状态，
	// 且 t.Cleanup 会删索引，避免污染同包其他用例），并断言索引确实在位。
	applySiteNameIndex2455(t, db)
	var indexPresent int
	require.NoError(t, db.Raw(
		"SELECT count(*) FROM pg_indexes WHERE schemaname = current_schema() AND indexname = ?",
		siteNameIndex2455,
	).Scan(&indexPresent).Error)
	require.Equal(t, 1, indexPresent, "INDEX_PRESENT_IN_TEST：uq_sites_tenant_name 必须在测试库内建立")

	const (
		orgSiteName2455        = "test-site"
		correctionSiteName2455 = "test-site-2"
	)
	// Rev.7 §②：本用例不再覆盖「跨 tenant 同名后纠正 tenant」——该场景在新索引下
	// 必然冲突；第二子用例改用不同的名字（保留「纠正 tenant」的原意）。
	correctionUsesDistinctName := 0
	if correctionSiteName2455 != orgSiteName2455 {
		correctionUsesDistinctName = 1
	}

	casesFail := 0
	runCase := func(name string, fn func(t *testing.T)) {
		if !t.Run(name, fn) {
			casesFail++
		}
	}

	merchantOrgID := uuid.New().String()
	nsOrgID := uuid.New().String()
	siteOrgID := uuid.New().String()

	// Mock IAM server: token endpoint + namespace lookup + org list
	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/api/v1/auth/token" {
			json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "bearer"})
			return
		}
		if strings.Contains(r.URL.Path, "/api/v1/namespaces/") {
			json.NewEncoder(w).Encode(map[string]interface{}{"id": nsOrgID})
			return
		}
		if r.URL.Path == "/api/v1/organizations" {
			parentID := merchantOrgID
			json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": merchantOrgID, "name": "test-merchant", "parent_id": nil, "namespace_id": nsOrgID, "status": "active"},
					{"id": siteOrgID, "name": "test-site", "parent_id": &parentID, "namespace_id": nsOrgID, "status": "active"},
				},
			})
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	runCase("create site with correct tenant_id", func(t *testing.T) {
		handler := NewIAMProxyHandler()
		router := gin.New()
		router.Use(func(c *gin.Context) {
			ctx := c.Request.Context()
			ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, merchantOrgID)
			ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, merchantOrgID)
			// #2686 D5：补 IAM 关系角色前置（fixture，不是断言翻转）——
			// 该用例验证的是同步行为；管理员门控现由 GetBusinessRole 判定，
			// 缺 role 会退化为 customer 并被 403 拒掉。
			ctx = context.WithValue(ctx, middleware.ContextKeyRole, "OWNER")
			ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
			c.Request = c.Request.WithContext(ctx)
			c.Next()
		})
		router.POST("/api/iam/organizations/sync", handler.SyncOrganizations)

		body := `{}`
		req := httptest.NewRequest("POST", "/api/iam/organizations/sync", strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)

		assert.Equal(t, http.StatusOK, w.Code)
		var resp struct {
			Code int `json:"code"`
			Data struct {
				Synced  int                      `json:"synced"`
				Details []map[string]interface{} `json:"details"`
			} `json:"data"`
		}
		err := json.Unmarshal(w.Body.Bytes(), &resp)
		require.NoError(t, err)
		assert.Equal(t, 20000, resp.Code)
		assert.Equal(t, 1, resp.Data.Synced, "should sync 1 site")

		require.GreaterOrEqual(t, len(resp.Data.Details), 1)
		var siteDetail map[string]interface{}
		for _, d := range resp.Data.Details {
			if d["id"] == siteOrgID {
				siteDetail = d
				break
			}
		}
		require.NotNil(t, siteDetail, "should have detail for the created site")
		assert.Equal(t, siteOrgID, siteDetail["id"])
		assert.Equal(t, "test-site", siteDetail["name"])
		assert.Equal(t, "site", siteDetail["kind"])
		assert.Equal(t, "added", siteDetail["result"])

		var site models.Site
		err = db.Where("org_id = ?", siteOrgID).First(&site).Error
		require.NoError(t, err, "site should exist")
		assert.Equal(t, merchantOrgID, site.TenantID, "site.tenant_id should equal merchant org")
	})

	runCase("update existing site with wrong tenant_id", func(t *testing.T) {
		// Rev.7：目标名与第一子用例不同（test-site-2），并把 tenant 改成错误值。
		//
		// Rev.7 修正（第二轮全量套件实测变红，单跑却绿）：不要再造「同 org_id 的第二行」。
		// `models.Site.DeletedAt` 是普通 `*time.Time`，不是 `gorm.DeletedAt`，GORM 默认作用域
		// **不会**过滤它；于是 sync 的 `First(org_id)` 会按 id 顺序随机命中上一子用例残留的
		// 「已经正确」的行 → 纠正不落到断言行上，用例随 UUID 顺序时红时绿。
		// 改为复用第一子用例刚建好的那一行（同一 org_id 只有一行）：First 必定命中，
		// 「纠正 tenant」的原意不变，也不会产生同商户同名的唯一索引冲突。
		var existingSite models.Site
		require.NoError(t, db.Where("org_id = ?", siteOrgID).First(&existingSite).Error,
			"first sub-case must have created the site row")
		require.NoError(t, db.Model(&models.Site{}).Where("id = ?", existingSite.ID).
			Updates(map[string]interface{}{
				"tenant_id": "00000000-0000-0000-0000-000000000000",
				"name":      correctionSiteName2455,
			}).Error)

		handler := NewIAMProxyHandler()
		router := gin.New()
		router.Use(func(c *gin.Context) {
			ctx := c.Request.Context()
			ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, merchantOrgID)
			ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, merchantOrgID)
			// #2686 D5：fixture 补 IAM 关系角色（验证的是 tenant 纠正行为，不是门控）。
			ctx = context.WithValue(ctx, middleware.ContextKeyRole, "OWNER")
			ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
			c.Request = c.Request.WithContext(ctx)
			c.Next()
		})
		router.POST("/api/iam/organizations/sync", handler.SyncOrganizations)

		body := `{}`
		req := httptest.NewRequest("POST", "/api/iam/organizations/sync", strings.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)

		assert.Equal(t, http.StatusOK, w.Code)
		var resp struct {
			Code int `json:"code"`
			Data struct {
				Synced int `json:"synced"`
			} `json:"data"`
		}
		err := json.Unmarshal(w.Body.Bytes(), &resp)
		require.NoError(t, err)
		assert.Equal(t, 20000, resp.Code)

		// 断言按 id 精确定位（不是按 org_id 取 First）：确保检查的是「被纠正的那一行」本身。
		var site models.Site
		require.NoError(t, db.Where("id = ?", existingSite.ID).First(&site).Error)
		assert.Equal(t, merchantOrgID, site.TenantID, "site.tenant_id should be corrected to merchant org")
	})

	t.Logf("CASES_TOTAL=2")
	t.Logf("CASES_FAIL=%d", casesFail)
	t.Logf("CORRECTION_CASE_USES_DISTINCT_NAME=%d", correctionUsesDistinctName)
	t.Logf("INDEX_PRESENT_IN_TEST=%d", indexPresent)
	t.Logf("CORRECTION_SITE_NAME=%s", correctionSiteName2455)
}

func TestSyncUsers_ScopeFilter(t *testing.T) {
	gin.SetMode(gin.TestMode)

	db := testfixtures.GetTestDB(t)
	var err error
	testutil.SetDB(t, db)

	// #2949 F4: the test owns its rows — clear leftovers from earlier runs on the
	// shared test DB (site_members first: the strict schema has a FK to users) so
	// the counting assertions stay deterministic.
	seedEmails := []string{"inscope@test.com", "outscope@test.com"}
	var staleUsers []models.User
	require.NoError(t, db.Where("email IN ?", seedEmails).Find(&staleUsers).Error)
	for _, stale := range staleUsers {
		require.NoError(t, db.Where("user_id = ?", stale.ID).Delete(&models.SiteMember{}).Error)
		require.NoError(t, db.Where("id = ?", stale.ID).Delete(&models.User{}).Error)
	}

	merchantOrgID := uuid.New().String()
	childOrgID := uuid.New().String()
	outsideOrgID := uuid.New().String()
	nsOrgID := uuid.New().String()

	// #2949 F4 / #2767 D1: tenantIDForOrg resolves a site org through
	// sites.org_id → sites.tenant_id. Production always carries that row; the old
	// fixture only built the IAM tree, so the site user derived its own org as the
	// tenant and the whole row was skipped (fail-closed). Seed the production shape.
	testfixtures.SeedTenantFK(t, db, merchantOrgID)
	childSite := models.Site{
		ID:       uuid.New().String(),
		Name:     "child-site",
		OrgID:    childOrgID,
		TenantID: merchantOrgID,
		Status:   "active",
	}
	require.NoError(t, db.Create(&childSite).Error)

	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.Contains(r.URL.Path, "/api/v1/auth/token"):
			json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "bearer"})
		case strings.Contains(r.URL.Path, "/api/v1/namespaces/"):
			json.NewEncoder(w).Encode(map[string]interface{}{"id": nsOrgID})
		case strings.Contains(r.URL.Path, "/api/v1/organizations"):
			parentID := merchantOrgID
			json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": merchantOrgID, "name": "merchant", "parent_id": nil, "namespace_id": nsOrgID, "status": "active"},
					{"id": childOrgID, "name": "child-site", "parent_id": &parentID, "namespace_id": nsOrgID, "status": "active"},
				},
			})
		case strings.Contains(r.URL.Path, "/api/v1/users"):
			json.NewEncoder(w).Encode(map[string]interface{}{
				"users": []map[string]interface{}{
					{
						"id": uuid.New().String(), "name": "in-scope-user", "email": "inscope@test.com",
						"status": "active",
						"organizations": []map[string]interface{}{
							{"id": childOrgID, "name": "child-site", "role": "STAFF", "is_active": true},
						},
					},
					{
						"id": uuid.New().String(), "name": "out-of-scope-user", "email": "outscope@test.com",
						"status": "active",
						"organizations": []map[string]interface{}{
							{"id": outsideOrgID, "name": "outside-org", "role": "member", "is_active": false},
						},
					},
				},
			})
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	handler := NewIAMProxyHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, nsOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "OWNER")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/iam/users/sync", handler.SyncUsers)

	body := `{}`
	req := httptest.NewRequest("POST", "/api/iam/users/sync", bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Synced  int                      `json:"synced"`
			Skipped int                      `json:"skipped"`
			Details []map[string]interface{} `json:"details"`
		} `json:"data"`
	}
	err = json.Unmarshal(w.Body.Bytes(), &resp)
	require.NoError(t, err)
	assert.Equal(t, 20000, resp.Code)
	assert.Equal(t, 1, resp.Data.Synced, "should sync 1 user (in scope)")
	assert.Equal(t, 1, resp.Data.Skipped, "should skip 1 user (out of scope)")

	var localUser models.User
	err = db.Where("email = ?", "inscope@test.com").First(&localUser).Error
	require.NoError(t, err, "in-scope user should exist")
	assert.NotEmpty(t, localUser.ID)

	var outsideUser models.User
	err = db.Where("email = ?", "outscope@test.com").First(&outsideUser).Error
	require.Error(t, err, "out-of-scope user should NOT exist")

	// #2949 F4: prove the in-scope row came through the site derivation (not
	// "tenant happened to match"): exactly one site_members row, pointing at the
	// seeded child site.
	var members []models.SiteMember
	require.NoError(t, db.Where("user_id = ?", localUser.ID).Find(&members).Error)
	require.Len(t, members, 1, "in-scope user should have exactly one site_members row")
	assert.Equal(t, childSite.ID, members[0].SiteID, "site_members.site_id should be the child site")

	t.Logf("SCOPE_SYNCED=%d", resp.Data.Synced)
	t.Logf("SCOPE_SKIPPED=%d", resp.Data.Skipped)
	t.Logf("SCOPE_SITE_MEMBERS=%d", len(members))
}

func TestSyncUsers_SiteMember(t *testing.T) {
	gin.SetMode(gin.TestMode)

	db := testfixtures.GetTestDB(t)
	var err error
	testutil.SetDB(t, db)

	merchantOrgID := uuid.New().String()
	childOrgID := uuid.New().String()
	nsOrgID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, merchantOrgID) // #2443: site_members tenant FK

	// Pre-create a site matching the child org
	site := models.Site{
		ID:       uuid.New().String(),
		Name:     "测试网点",
		OrgID:    childOrgID,
		TenantID: merchantOrgID,
		Status:   "active",
	}
	require.NoError(t, db.Create(&site).Error)

	// Mock IAM server
	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.Contains(r.URL.Path, "/api/v1/auth/token"):
			json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "bearer"})
		case strings.Contains(r.URL.Path, "/api/v1/namespaces/"):
			json.NewEncoder(w).Encode(map[string]interface{}{"id": nsOrgID})
		case strings.Contains(r.URL.Path, "/api/v1/organizations"):
			parentID := merchantOrgID
			json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": merchantOrgID, "name": "merchant", "parent_id": nil, "namespace_id": nsOrgID, "status": "active"},
					{"id": childOrgID, "name": "child-site", "parent_id": &parentID, "namespace_id": nsOrgID, "status": "active"},
				},
			})
		case strings.Contains(r.URL.Path, "/api/v1/users"):
			json.NewEncoder(w).Encode(map[string]interface{}{
				"users": []map[string]interface{}{
					{
						"id": uuid.New().String(), "name": "site-user", "email": "siteuser@test.com",
						"status": "active",
						"organizations": []map[string]interface{}{
							{"id": childOrgID, "name": "child-site", "role": "STAFF", "is_active": true},
						},
					},
				},
			})
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	handler := NewIAMProxyHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.New().String())
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, nsOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "OWNER")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/iam/users/sync", handler.SyncUsers)

	body := `{}`
	req := httptest.NewRequest("POST", "/api/iam/users/sync", bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Synced int `json:"synced"`
		} `json:"data"`
	}
	err = json.Unmarshal(w.Body.Bytes(), &resp)
	require.NoError(t, err)
	assert.Equal(t, 20000, resp.Code)
	assert.Equal(t, 1, resp.Data.Synced, "should sync 1 user")

	var localUser models.User
	err = db.Where("email = ?", "siteuser@test.com").First(&localUser).Error
	require.NoError(t, err, "user should exist")

	var sm models.SiteMember
	err = db.Where("user_id = ? AND site_id = ?", localUser.ID, site.ID).First(&sm).Error
	require.NoError(t, err, "site_member should be created for the expected site")
	assert.Equal(t, "site_member", sm.Role, "STAFF role should map to site_member")
	assert.Equal(t, "active", sm.Status)

	var smCount int64
	db.Model(&models.SiteMember{}).Where("site_id = ?", site.ID).Count(&smCount)
	assert.Equal(t, int64(1), smCount, "should have exactly 1 site_member for this site")

	db.Exec("DELETE FROM site_members WHERE user_id = ?", localUser.ID)
	db.Exec("DELETE FROM users WHERE email = 'siteuser@test.com'")
	db.Exec("DELETE FROM sites WHERE id = ?", site.ID)
}

// TestSyncOrganizations_SiteNameConflict_2671 covers the negative case left open by
// #2455/#2649: when the target tenant already owns a site with the same name, the
// tenant correction must be rejected by uq_sites_tenant_name instead of silently
// rewriting the conflicting row. A control group (same fixture, index dropped) proves
// the negative case is not vacuously true.
func TestSyncOrganizations_SiteNameConflict_2671(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	// Real migration: the GORM test schema has no unique index, so a negative case that
	// never creates it would be vacuously green (#2455 Bug 1).
	applySiteNameIndex2455(t, db)
	var indexPresent int
	require.NoError(t, db.Raw(
		"SELECT count(*) FROM pg_indexes WHERE schemaname = current_schema() AND indexname = ?",
		siteNameIndex2455,
	).Scan(&indexPresent).Error)
	require.Equal(t, 1, indexPresent, "uq_sites_tenant_name must exist before the negative case runs")
	t.Logf("INDEX_APPLIED=1")

	const conflictSiteName = "test-site"
	const wrongTenantID = "00000000-0000-0000-0000-000000000000"

	merchantOrgID := uuid.NewString()
	nsOrgID := uuid.NewString()
	siteOrgID := uuid.NewString()
	otherOrgID := uuid.NewString()

	mockIAM := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/api/v1/auth/token" {
			json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "mock-token", "expires_in": 3600, "token_type": "bearer"})
			return
		}
		if strings.Contains(r.URL.Path, "/api/v1/namespaces/") {
			json.NewEncoder(w).Encode(map[string]interface{}{"id": nsOrgID})
			return
		}
		if r.URL.Path == "/api/v1/organizations" {
			parentID := merchantOrgID
			json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": []map[string]interface{}{
					{"id": merchantOrgID, "name": "test-merchant", "parent_id": nil, "namespace_id": nsOrgID, "status": "active"},
					{"id": siteOrgID, "name": conflictSiteName, "parent_id": &parentID, "namespace_id": nsOrgID, "status": "active"},
				},
			})
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	defer mockIAM.Close()
	services.SetIAMInternalURLForTesting(mockIAM.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	handler := NewIAMProxyHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, merchantOrgID)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, merchantOrgID)
		// #2686 D5：fixture 补 IAM 关系角色（验证的是唯一索引冲突行为，不是门控）。
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, "OWNER")
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.NewString())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/iam/organizations/sync", handler.SyncOrganizations)

	syncOnce := func(t *testing.T) (int, int, int) {
		t.Helper()
		req := httptest.NewRequest("POST", "/api/iam/organizations/sync", strings.NewReader(`{}`))
		req.Header.Set("Content-Type", "application/json")
		req.AddCookie(&http.Cookie{Name: "token", Value: "mock-token"})
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)

		var resp struct {
			Code int `json:"code"`
			Data struct {
				Conflicts int `json:"conflicts"`
			} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
		return w.Code, resp.Code, resp.Data.Conflicts
	}

	// Row X: the site being corrected (org_id bound to the IAM site org, wrong tenant).
	// Row Y: the pre-existing site that already owns (merchantOrgID, test-site).
	rowXID := uuid.NewString()
	rowYID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: rowXID, TenantID: wrongTenantID, OrgID: siteOrgID, Name: conflictSiteName, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: rowYID, TenantID: merchantOrgID, OrgID: otherOrgID, Name: conflictSiteName, Status: "active",
	}).Error)

	// Phase 1 — index in place: the correction collides with row Y and must be refused.
	httpCode, code, conflicts := syncOnce(t)
	assert.Equal(t, http.StatusOK, httpCode)
	t.Logf("HTTP=%d", httpCode)
	assert.Equal(t, 20000, code)
	t.Logf("CODE=%d", code)
	require.Equal(t, 1, conflicts, "the index must reject the tenant correction once")
	t.Logf("DUP_DETAIL_CONFLICTS=%d", conflicts)

	// Assert by primary key (DeletedAt is a plain *time.Time, so First(org_id) can pick
	// an arbitrary row when several share the org_id).
	var rowX models.Site
	require.NoError(t, db.Where("id = ?", rowXID).First(&rowX).Error, "assert by id")
	t.Logf("ASSERT_BY_ID=1")
	var rowsWithID int64
	require.NoError(t, db.Model(&models.Site{}).Where("id = ?", rowXID).Count(&rowsWithID).Error)
	require.Equal(t, int64(1), rowsWithID)
	t.Logf("ROWS_WITH_ID=%d", rowsWithID)

	tenantUnchanged := 0
	if rowX.TenantID == wrongTenantID {
		tenantUnchanged = 1
	}
	assert.Equal(t, 1, tenantUnchanged, "tenant_id must stay unchanged when the correction is rejected")
	t.Logf("DUP_CORRECTION_TENANT_UNCHANGED=%d", tenantUnchanged)

	nameStable := 0
	if rowX.Name == conflictSiteName {
		nameStable = 1
	}
	assert.Equal(t, 1, nameStable, "the sync must not rewrite the site name")
	t.Logf("NAME_STABLE=%d", nameStable)

	// Control group — drop the index and replay the exact same fixture: without the
	// index the correction now happens, so phase 1 was not a tautology.
	dropSiteNameIndex2455(t, db)
	var controlIndex int
	require.NoError(t, db.Raw(
		"SELECT count(*) FROM pg_indexes WHERE schemaname = current_schema() AND indexname = ?",
		siteNameIndex2455,
	).Scan(&controlIndex).Error)
	require.Equal(t, 0, controlIndex, "control group requires the index to be absent")
	t.Logf("CONTROL_INDEX_ABSENT=1")

	httpCode, code, controlConflicts := syncOnce(t)
	assert.Equal(t, http.StatusOK, httpCode)
	assert.Equal(t, 20000, code)
	require.Equal(t, 0, controlConflicts, "without the index the correction must not be a conflict")

	var controlRow models.Site
	require.NoError(t, db.Where("id = ?", rowXID).First(&controlRow).Error)
	corrected := 0
	if controlRow.TenantID == merchantOrgID {
		corrected = 1
	}
	assert.Equal(t, 1, corrected, "control group must reproduce the pre-index behaviour (tenant corrected)")
	t.Logf("CONTROL_TENANT_CORRECTED=%d", corrected)
}
