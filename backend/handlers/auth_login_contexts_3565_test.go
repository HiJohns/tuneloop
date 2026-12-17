package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func loginContexts3565Bool(v bool) int {
	if v {
		return 1
	}
	return 0
}

// --- R3: PostLogin multi-context selection passthrough --------------------

func TestPostLoginMultiContext3565(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	gin.SetMode(gin.TestMode)

	tenantID := uuid.NewString()
	orgA, orgB, orgC := uuid.NewString(), uuid.NewString(), uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("L3565"), TenantID: tenantID,
		OrgID: uuid.NewString(), Name: "卡丹萨", Address: "x", ContactName: "c",
		ContactPhone: "1", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	for _, s := range []models.Site{
		{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgA, Name: "卡丹萨西铁营", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgB, Name: "海淀店", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgC, Name: "cadenza", Status: "active"},
	} {
		require.NoError(t, db.Create(&s).Error)
	}

	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		w.Header().Set("Content-Type", "application/json")
		if strings.HasPrefix(body["username"], "single3565") {
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token":  signHS256Token(t, "u-single-3565", "Single"),
				"refresh_token": "single-refresh",
				"token_type":    "Bearer",
				"expires_in":    3600,
			})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"needs_context_selection": true,
			"user_id":                 "u3565",
			"exchange_token":          "ex-3565",
			"contexts": []map[string]interface{}{
				{"type": "customer", "label": "顾客"},
				{"type": "org", "org_id": orgA, "org_name": "卡丹萨西铁营", "role": "STAFF", "functional_roles": []string{"repair_technician"}, "label": "卡丹萨西铁营"},
				{"type": "org", "org_id": orgB, "org_name": "海淀店", "role": "ADMIN", "label": "海淀店"},
				{"type": "org", "org_id": orgC, "org_name": "cadenza", "role": "OWNER", "label": "cadenza"},
			},
		})
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	router := gin.New()
	router.POST("/api/auth/login", NewAuthHandler(db).PostLogin)

	post := func(identifier string) *httptest.ResponseRecorder {
		raw, _ := json.Marshal(map[string]string{"identifier": identifier, "password": "secret123"})
		req := httptest.NewRequest(http.MethodPost, "/api/auth/login", strings.NewReader(string(raw)))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}

	w := post("multi3565@example.com")
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			NeedsContextSelection bool                     `json:"needs_context_selection"`
			ExchangeToken         string                   `json:"exchange_token"`
			UserID                string                   `json:"user_id"`
			AccessToken           string                   `json:"access_token"`
			Contexts              []map[string]interface{} `json:"contexts"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.EqualValues(t, 20000, resp.Code)

	noAccessToken := resp.Data.AccessToken == "" && !strings.Contains(w.Body.String(), "access_token")
	orgFirst := len(resp.Data.Contexts) == 4 && resp.Data.Contexts[0]["type"] == "org"
	customerLast := len(resp.Data.Contexts) == 4 && resp.Data.Contexts[3]["type"] == "customer"
	roleBadges := false
	for _, ct := range resp.Data.Contexts {
		badges, ok := ct["role_badges"].([]interface{})
		if !ok || len(badges) == 0 {
			roleBadges = false
			break
		}
		roleBadges = true
	}
	noCookie := w.Result().Header.Get("Set-Cookie") == ""
	fmt.Printf("POSTLOGIN_NEEDS_SELECTION=%d\n", loginContexts3565Bool(resp.Data.NeedsContextSelection))
	fmt.Printf("POSTLOGIN_EXCHANGE_TOKEN_PRESENT=%d\n", loginContexts3565Bool(resp.Data.ExchangeToken == "ex-3565"))
	fmt.Printf("POSTLOGIN_NO_ACCESS_TOKEN=%d\n", loginContexts3565Bool(noAccessToken))
	fmt.Printf("POSTLOGIN_ORG_FIRST=%d\n", loginContexts3565Bool(orgFirst))
	fmt.Printf("POSTLOGIN_CUSTOMER_LAST=%d\n", loginContexts3565Bool(customerLast))
	fmt.Printf("POSTLOGIN_ROLE_BADGES=%d\n", loginContexts3565Bool(roleBadges))
	fmt.Printf("POSTLOGIN_NO_COOKIE=%d\n", loginContexts3565Bool(noCookie))
	require.True(t, resp.Data.NeedsContextSelection)
	require.True(t, noAccessToken)
	require.True(t, orgFirst, "contexts=%v", resp.Data.Contexts)
	require.True(t, customerLast)
	require.True(t, roleBadges)
	require.True(t, noCookie)
	require.Equal(t, "u3565", resp.Data.UserID)

	// Single-token response stays unchanged (access token + no selection field).
	ws := post("single3565@example.com")
	require.Equal(t, http.StatusOK, ws.Code, ws.Body.String())
	var single struct {
		Code int `json:"code"`
		Data struct {
			AccessToken string `json:"access_token"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(ws.Body.Bytes(), &single))
	singleUnchanged := single.Data.AccessToken != "" && !strings.Contains(ws.Body.String(), "needs_context_selection")
	fmt.Printf("POSTLOGIN_SINGLE_TOKEN_UNCHANGED=%d\n", loginContexts3565Bool(singleUnchanged))
	require.True(t, singleUnchanged)
}

// --- R4: PostLoginSelect dual mode + error mapping ------------------------

type loginSelect3565Recorder struct {
	mu       sync.Mutex
	requests []map[string]interface{}
}

func TestPostLoginSelect3565(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	gin.SetMode(gin.TestMode)

	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	orgA := uuid.NewString()
	rec := &loginSelect3565Recorder{}
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, status int, body map[string]interface{}) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(body)
	}
	record := func(r *http.Request) map[string]interface{} {
		raw, _ := io.ReadAll(r.Body)
		var body map[string]interface{}
		_ = json.Unmarshal(raw, &body)
		rec.mu.Lock()
		rec.requests = append(rec.requests, map[string]interface{}{
			"path":    r.URL.Path,
			"auth":    r.Header.Get("Authorization"),
			"body":    body,
			"rawBody": string(raw),
		})
		rec.mu.Unlock()
		return body
	}
	mux.HandleFunc("/api/v1/auth/password-login-select", func(w http.ResponseWriter, r *http.Request) {
		body := record(r)
		ex, _ := body["exchange_token"].(string)
		switch ex {
		case "valid-ex":
			writeJSON(w, http.StatusOK, map[string]interface{}{
				"access_token": signHS256Token(t, "u3565", "林维训"), "refresh_token": "r-ex", "token_type": "Bearer", "expires_in": 3600,
			})
		case "expired-ex":
			writeJSON(w, http.StatusBadRequest, map[string]interface{}{"error": "invalid or expired exchange_token"})
		case "nonmember-ex":
			writeJSON(w, http.StatusForbidden, map[string]interface{}{"error": "not a member of this organization"})
		default:
			writeJSON(w, http.StatusBadRequest, map[string]interface{}{"error": "invalid or expired exchange_token"})
		}
	})
	mux.HandleFunc("/api/v1/auth/select-org", func(w http.ResponseWriter, r *http.Request) {
		record(r)
		writeJSON(w, http.StatusOK, map[string]interface{}{
			"access_token": signHS256Token(t, "u3565", "林维训"), "refresh_token": "r-org", "token_type": "Bearer", "expires_in": 3600,
		})
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	router := gin.New()
	router.Use(func(c *gin.Context) {
		if c.GetHeader("Authorization") != "" {
			ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, "u3565")
			c.Request = c.Request.WithContext(ctx)
		}
		c.Next()
	})
	router.POST("/api/auth/login-select", NewAuthHandler(db).PostLoginSelect)

	post := func(body map[string]string, bearer string) *httptest.ResponseRecorder {
		raw, _ := json.Marshal(body)
		req := httptest.NewRequest(http.MethodPost, "/api/auth/login-select", strings.NewReader(string(raw)))
		req.Header.Set("Content-Type", "application/json")
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}
	parse := func(w *httptest.ResponseRecorder) map[string]interface{} {
		var out map[string]interface{}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &out))
		return out
	}

	// A: exchange_token + org context
	wA := post(map[string]string{"exchange_token": "valid-ex", "context": orgA}, "")
	require.Equal(t, http.StatusOK, wA.Code, wA.Body.String())
	bodyA := parse(wA)
	dataA, _ := bodyA["data"].(map[string]interface{})
	tokA, _ := dataA["access_token"].(string)
	cookies := wA.Result().Cookies()
	hasTokenCookie := false
	for _, ck := range cookies {
		if ck.Name == "token" && ck.Value == tokA {
			hasTokenCookie = true
		}
	}
	fmt.Printf("LOGIN_SELECT_EXCHANGE_OK=%d\n", loginContexts3565Bool(tokA != "" && bodyA["code"] == float64(20000)))
	fmt.Printf("LOGIN_SELECT_TOKEN_SET=%d\n", loginContexts3565Bool(hasTokenCookie))
	require.NotEmpty(t, tokA)
	require.True(t, hasTokenCookie)

	// D: expired exchange token -> 401/40110
	wD := post(map[string]string{"exchange_token": "expired-ex", "context": orgA}, "")
	bodyD := parse(wD)
	fmt.Printf("LOGIN_SELECT_EXPIRED_40110=%d\n", loginContexts3565Bool(wD.Code == http.StatusUnauthorized && bodyD["code"] == float64(40110)))
	require.Equal(t, http.StatusUnauthorized, wD.Code)
	require.EqualValues(t, 40110, bodyD["code"])

	// B: bearer + org context -> select-org {org_id}
	wB := post(map[string]string{"context": orgA}, "bearer-token-3565")
	require.Equal(t, http.StatusOK, wB.Code, wB.Body.String())
	bearerOrgOK := false
	rec.mu.Lock()
	for _, rq := range rec.requests {
		if rq["path"] == "/api/v1/auth/select-org" && rq["auth"] == "Bearer bearer-token-3565" {
			if b, _ := rq["body"].(map[string]interface{}); b["org_id"] == orgA {
				bearerOrgOK = true
			}
		}
	}
	rec.mu.Unlock()
	fmt.Printf("LOGIN_SELECT_BEARER_ORG_OK=%d\n", loginContexts3565Bool(bearerOrgOK))
	require.True(t, bearerOrgOK)

	// C: bearer + customer context -> select-org {context:"customer", client_id:"test-ns_wechat"}
	wC := post(map[string]string{"context": "customer"}, "bearer-token-3565")
	require.Equal(t, http.StatusOK, wC.Code, wC.Body.String())
	bearerCustomerClient := false
	rec.mu.Lock()
	for _, rq := range rec.requests {
		if rq["path"] == "/api/v1/auth/select-org" && rq["auth"] == "Bearer bearer-token-3565" {
			if b, _ := rq["body"].(map[string]interface{}); b["context"] == "customer" && b["client_id"] == "test-ns_wechat" {
				bearerCustomerClient = true
			}
		}
	}
	rec.mu.Unlock()
	fmt.Printf("LOGIN_SELECT_BEARER_CUSTOMER_CLIENT=%d\n", loginContexts3565Bool(bearerCustomerClient))
	require.True(t, bearerCustomerClient)

	// E: anonymous (no exchange_token, no bearer) -> 401/40104
	wE := post(map[string]string{"context": orgA}, "")
	bodyE := parse(wE)
	fmt.Printf("LOGIN_SELECT_ANON_40104=%d\n", loginContexts3565Bool(wE.Code == http.StatusUnauthorized && bodyE["code"] == float64(40104)))
	require.Equal(t, http.StatusUnauthorized, wE.Code)
	require.EqualValues(t, 40104, bodyE["code"])

	// F: non-member org -> 403/40303
	wF := post(map[string]string{"exchange_token": "nonmember-ex", "context": uuid.NewString()}, "")
	bodyF := parse(wF)
	fmt.Printf("LOGIN_SELECT_NON_MEMBER_403=%d\n", loginContexts3565Bool(wF.Code == http.StatusForbidden && bodyF["code"] == float64(40303)))
	require.Equal(t, http.StatusForbidden, wF.Code)
	require.EqualValues(t, 40303, bodyF["code"])
}

// --- R5: LoginContexts proxy + auth ---------------------------------------

func TestLoginContexts3565(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	gin.SetMode(gin.TestMode)

	tenantID := uuid.NewString()
	orgA, orgB, orgC := uuid.NewString(), uuid.NewString(), uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("L3565"), TenantID: tenantID,
		OrgID: uuid.NewString(), Name: "卡丹萨", Address: "x", ContactName: "c",
		ContactPhone: "1", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	for _, s := range []models.Site{
		{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgA, Name: "卡丹萨西铁营", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgB, Name: "海淀店", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgC, Name: "cadenza", Status: "active"},
	} {
		require.NoError(t, db.Create(&s).Error)
	}

	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	forwardsBearer := false
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/login-contexts", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") == "Bearer valid-token-3565" {
			forwardsBearer = true
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"user_id": "u3565",
			"contexts": []map[string]interface{}{
				{"type": "org", "org_id": orgA, "org_name": "卡丹萨西铁营", "role": "STAFF", "functional_roles": []string{"site_member"}, "label": "卡丹萨西铁营"},
				{"type": "org", "org_id": orgB, "org_name": "海淀店", "role": "ADMIN", "label": "海淀店"},
				{"type": "org", "org_id": orgC, "org_name": "cadenza", "role": "OWNER", "label": "cadenza"},
				{"type": "customer", "label": "顾客"},
			},
		})
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	router := gin.New()
	router.Use(func(c *gin.Context) {
		if c.GetHeader("Authorization") != "" {
			ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, "u3565")
			c.Request = c.Request.WithContext(ctx)
		}
		c.Next()
	})
	router.GET("/api/auth/login-contexts", NewAuthHandler(db).LoginContexts)

	get := func(bearer string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, "/api/auth/login-contexts", nil)
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		return w
	}

	w := get("valid-token-3565")
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			UserID   string                   `json:"user_id"`
			Contexts []map[string]interface{} `json:"contexts"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.EqualValues(t, 20000, resp.Code)
	orgCount, customerCount := 0, 0
	roleBadges := false
	for _, ct := range resp.Data.Contexts {
		switch ct["type"] {
		case "org":
			orgCount++
		case "customer":
			customerCount++
		}
		if badges, ok := ct["role_badges"].([]interface{}); ok && len(badges) > 0 {
			roleBadges = true
		}
	}
	fmt.Printf("LOGIN_CONTEXTS_200=%d\n", loginContexts3565Bool(resp.Code == 20000 && resp.Data.UserID == "u3565"))
	fmt.Printf("LOGIN_CONTEXTS_ORG_COUNT=%d\n", orgCount)
	fmt.Printf("LOGIN_CONTEXTS_CUSTOMER=%d\n", customerCount)
	fmt.Printf("LOGIN_CONTEXTS_ROLE_BADGES=%d\n", loginContexts3565Bool(roleBadges))
	fmt.Printf("LOGIN_CONTEXTS_FORWARDS_BEARER=%d\n", loginContexts3565Bool(forwardsBearer))
	require.Equal(t, 3, orgCount)
	require.Equal(t, 1, customerCount)
	require.True(t, roleBadges)
	require.True(t, forwardsBearer)

	wAnon := get("")
	var anon struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(wAnon.Body.Bytes(), &anon))
	fmt.Printf("LOGIN_CONTEXTS_ANON_40104=%d\n", loginContexts3565Bool(wAnon.Code == http.StatusUnauthorized && anon.Code == 40104))
	require.Equal(t, http.StatusUnauthorized, wAnon.Code)
	require.EqualValues(t, 40104, anon.Code)
}
