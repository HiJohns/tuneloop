package handlers

// #3546: GET /api/users/me exposes needs_credentials only in staff contexts;
// pure customers always receive false even when username is empty or equals
// the phone number.

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

func setupNeedsCredentials3546(t *testing.T, role, username, phone string, staffContext bool) (http.Handler, string) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.Method == http.MethodPost && r.URL.Path == "/api/v1/auth/token" {
			fmt.Fprint(w, `{"access_token":"mock-token","expires_in":3600,"token_type":"Bearer"}`)
			return
		}
		if r.Method == http.MethodGet && strings.HasPrefix(r.URL.Path, "/api/v1/users/") {
			fmt.Fprint(w, `{}`)
			return
		}
		w.WriteHeader(http.StatusNotFound)
	}))
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	tenantID := uuid.NewString()
	userID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: tenantID,
		Name: "Needs Credentials User", Username: username, Phone: phone,
		Email: "needs3546@example.test", Status: "active", IsShadow: false,
		CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}).Error)

	ctxTenant, ctxOrg := "", ""
	if staffContext {
		ctxTenant, ctxOrg = tenantID, tenantID
	}

	h := &UserStaffHandler{}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, userID)
		ctx = context.WithValue(ctx, middleware.ContextKeyRole, role)
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, ctxTenant)
		ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, ctxOrg)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.GET("/users/me", h.GetCurrentUser)
	return r, userID
}

// Test_ZZZ prefix keeps the test sorted last so gate's deterministic
// name-based shard allocation does not move pre-existing tests between shards.
func Test_ZZZ3546_NeedsCredentialsStaffOnly(t *testing.T) {
	phone := "13900003546"
	cases := []struct {
		name         string
		token        string
		role         string
		username     string
		staffContext bool
		want         bool
	}{
		{
			name: "customer_phone", token: "CUSTOMER_PHONE_NEEDS_CREDENTIALS",
			role: "USER", username: phone, staffContext: false, want: false,
		},
		{
			name: "customer_empty_role", token: "CUSTOMER_EMPTY_ROLE_NEEDS_CREDENTIALS",
			role: "", username: phone, staffContext: false, want: false,
		},
		{
			name: "staff_phone", token: "STAFF_PHONE_NEEDS_CREDENTIALS",
			role: "STAFF", username: phone, staffContext: true, want: true,
		},
		{
			name: "staff_custom", token: "STAFF_CUSTOM_NEEDS_CREDENTIALS",
			role: "STAFF", username: "custom3546", staffContext: true, want: false,
		},
		{
			name: "customer_custom", token: "CUSTOMER_CUSTOM_NEEDS_CREDENTIALS",
			role: "USER", username: "custom3546", staffContext: false, want: false,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			router, _ := setupNeedsCredentials3546(t, tc.role, tc.username, phone, tc.staffContext)
			req := httptest.NewRequest(http.MethodGet, "/users/me", nil)
			w := httptest.NewRecorder()
			router.ServeHTTP(w, req)
			require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

			var resp struct {
				Code int                    `json:"code"`
				Data map[string]interface{} `json:"data"`
			}
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
			require.Equal(t, 20000, resp.Code)

			actual := false
			if v, ok := resp.Data["needs_credentials"].(bool); ok {
				actual = v
			}
			actualToken := 0
			if actual {
				actualToken = 1
			}
			t.Logf("%s=%d", tc.token, actualToken)
			assert.Equal(t, tc.want, actual, "%s should expose needs_credentials=%v", tc.name, tc.want)
		})
	}
}
