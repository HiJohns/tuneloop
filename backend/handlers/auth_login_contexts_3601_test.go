package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// TestPostLoginEmptyToken3601 verifies the #3601 empty-token guard: when IAM
// answers 200 without needs_context_selection and without access_token, login
// must fail with 502/50001 and set no cookie; normal single-context tokens are
// unaffected.
func TestPostLoginEmptyToken3601(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	gin.SetMode(gin.TestMode)

	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		w.Header().Set("Content-Type", "application/json")
		if strings.HasPrefix(body["username"], "malformed") {
			_ = json.NewEncoder(w).Encode(map[string]interface{}{})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token":  signHS256Token(t, "u-control-3601", "Control"),
			"refresh_token": "control-refresh-3601",
			"token_type":    "Bearer",
			"expires_in":    3600,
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

	w := post("malformed3601@example.com")
	var resp struct {
		Code    int             `json:"code"`
		Message string          `json:"message"`
		Data    json.RawMessage `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	is502 := w.Code == http.StatusBadGateway
	isCode50001 := resp.Code == 50001
	noCookie := w.Result().Header.Get("Set-Cookie") == ""
	noAccessToken := !strings.Contains(w.Body.String(), "access_token")
	require.True(t, is502, "status=%d body=%s", w.Code, w.Body.String())
	require.True(t, isCode50001, "body=%s", w.Body.String())
	require.True(t, noCookie)
	require.True(t, noAccessToken)

	ws := post("control3601@example.com")
	var single struct {
		Code int `json:"code"`
		Data struct {
			AccessToken string `json:"access_token"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(ws.Body.Bytes(), &single))
	controlOK := ws.Code == http.StatusOK && single.Code == 20000 && single.Data.AccessToken != ""
	require.True(t, controlOK, "status=%d body=%s", ws.Code, ws.Body.String())

	fmt.Printf("EMPTY_TOKEN_502=%d\n", loginContexts3565Bool(is502))
	fmt.Printf("EMPTY_TOKEN_CODE_50001=%d\n", loginContexts3565Bool(isCode50001))
	fmt.Printf("EMPTY_TOKEN_NO_COOKIE=%d\n", loginContexts3565Bool(noCookie && noAccessToken))
	fmt.Printf("EMPTY_TOKEN_CONTROL_OK=%d\n", loginContexts3565Bool(controlOK))
}
