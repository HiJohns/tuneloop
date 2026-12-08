package handlers

// #3176: the merchant_admin confirmation flow must address IAM with the IAM
// subject (users.iam_sub), not the local users.id.
//
// Self-registered / historical / pending accounts have users.id != users.iam_sub.
// Passing the local id to beaconiam yields `404 user or organization not found`,
// so the bind failed, the customer-permission bitmap was never written, and the
// compensating unbind 404'd as well — the merchant administrator could never
// finish the confirmation and was left half-provisioned.
//
// Assertions are made against a fake IAM that records the *subject carried in
// the request path* (/api/v1/organizations/{org}/users/{subject}/...). Existing
// confirmation tests seed iam_sub but never assert the subject, which is exactly
// why this defect could pass them.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// subjectCall3176 is one IAM call with the subject parsed out of the URL path.
type subjectCall3176 struct {
	Method  string
	OrgID   string
	Subject string
	Kind    string // "bind" | "unbind" | "customer-permissions"
	Role    string
}

// subjectIAM3176 records every IAM write the confirmation flow performs and can
// inject failures on the customer-permission / unbind legs.
type subjectIAM3176 struct {
	mu sync.Mutex

	calls []subjectCall3176

	cusPermStatus int // 0 == 200
	unbindStatus  int // 0 == 200
	purgeCalls    int
}

// parseOrgUserPath3176 splits /api/v1/organizations/{org}/users/{subject}/{suffix}.
func parseOrgUserPath3176(path string) (orgID, subject, suffix string, ok bool) {
	parts := strings.Split(strings.Trim(path, "/"), "/")
	if len(parts) != 7 {
		return "", "", "", false
	}
	if parts[0] != "api" || parts[1] != "v1" || parts[2] != "organizations" || parts[4] != "users" {
		return "", "", "", false
	}
	return parts[3], parts[5], parts[6], true
}

func newSubjectIAM3176(t *testing.T) *subjectIAM3176 {
	t.Helper()
	m := &subjectIAM3176{}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	statusOf := func(code int) int {
		if code == 0 {
			return http.StatusOK
		}
		return code
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "svc-token-3176", "expires_in": 3600})
	})
	mux.HandleFunc("/api/v1/perm-version/increment", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		orgID, subject, suffix, ok := parseOrgUserPath3176(r.URL.Path)
		if !ok {
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}

		body := new(bytes.Buffer)
		if r.Body != nil {
			_, _ = body.ReadFrom(r.Body)
		}
		kind, role := suffix, ""
		if suffix == "bind" {
			var req struct {
				Action string `json:"action"`
				Role   string `json:"role"`
			}
			_ = json.Unmarshal(body.Bytes(), &req)
			kind = "bind"
			if req.Action == "unbind" {
				kind = "unbind"
			} else {
				role = req.Role
			}
		}

		m.mu.Lock()
		m.calls = append(m.calls, subjectCall3176{
			Method: r.Method, OrgID: orgID, Subject: subject, Kind: kind, Role: role,
		})
		status := http.StatusOK
		switch kind {
		case "unbind":
			status = statusOf(m.unbindStatus)
		case "customer-permissions":
			status = statusOf(m.cusPermStatus)
		}
		m.mu.Unlock()

		if status != http.StatusOK {
			w.WriteHeader(status)
			writeJSON(w, map[string]string{"error": "injected failure"})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000, "data": map[string]interface{}{}})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		// #2542: this flow must never purge (it did not create the principal).
		if r.Method == http.MethodDelete || strings.HasSuffix(r.URL.Path, "/purge") {
			m.mu.Lock()
			m.purgeCalls++
			m.mu.Unlock()
		}
		writeJSON(w, map[string]interface{}{"code": 20000})
	})

	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	return m
}

// subjects returns the recorded subjects of one call kind (call order kept).
func (m *subjectIAM3176) subjects(kind string) []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := []string{}
	for _, c := range m.calls {
		if c.Kind == kind {
			out = append(out, c.Subject)
		}
	}
	return out
}

// countSubject counts the calls of one kind addressed to a specific subject.
func (m *subjectIAM3176) countSubject(kind, subject string) int {
	n := 0
	for _, got := range m.subjects(kind) {
		if got == subject {
			n++
		}
	}
	return n
}

func (m *subjectIAM3176) countKind(kind string) int {
	return len(m.subjects(kind))
}

func (m *subjectIAM3176) purgeCount() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.purgeCalls
}

func (m *subjectIAM3176) setCusPermStatus(code int) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.cusPermStatus = code
}

func (m *subjectIAM3176) setUnbindStatus(code int) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.unbindStatus = code
}

// confirmFixture3176 seeds one merchant_admin confirmation session whose user
// row carries the local id / iam_sub pair under test.
type confirmFixture3176 struct {
	db         *gorm.DB
	tenantID   string
	orgID      string
	merchantID string
	sessionID  string
	token      string
	localID    string
	iamSub     string
}

// setupConfirm3176 builds the fixture.
//
//	localIsIAMSub: users.id == users.iam_sub (administrator-created account)
//	emptyIAMSub:   users.iam_sub == "" (historical row, resolver falls back)
func setupConfirm3176(t *testing.T, status string, localIsIAMSub, emptyIAMSub bool) *confirmFixture3176 {
	t.Helper()

	db := testfixtures.SetupTestDB(t)
	require.NotNil(t, db)
	testutil.SetDB(t, db)

	// Real registry: an all-zero bitmap would make the permission assertion vacuous.
	realRegistry := services.NewPermissionRegistry()
	orig := middleware.PermissionRegistry
	middleware.PermissionRegistry = realRegistry
	t.Cleanup(func() { middleware.PermissionRegistry = orig })

	localID := uuid.NewString()
	iamSub := testfixtures.UniqueIAMSub("c3176")
	switch {
	case localIsIAMSub:
		iamSub = localID
	case emptyIAMSub:
		iamSub = ""
	}

	f := &confirmFixture3176{
		db:         db,
		tenantID:   uuid.NewString(),
		orgID:      uuid.NewString(),
		sessionID:  uuid.NewString(),
		token:      "tok-3176-" + uuid.NewString()[:8],
		localID:    localID,
		iamSub:     iamSub,
		merchantID: uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, f.tenantID)

	require.NoError(t, db.Create(&models.User{
		ID:       f.localID,
		IAMSub:   iamSub,
		TenantID: f.tenantID,
		OrgID:    f.orgID,
		Username: "u3176-" + uuid.NewString()[:8],
		Name:     "Confirm Admin 3176",
		Email:    "c3176-" + uuid.NewString()[:8] + "@example.com",
		Role:     "merchant_admin",
		Status:   status,
	}).Error)

	require.NoError(t, db.Create(&models.Merchant{
		ID:       f.merchantID,
		TenantID: f.tenantID,
		OrgID:    f.orgID,
		Name:     "M3176",
		Code:     testfixtures.UniqueCode("m3176"),
		AdminUID: f.localID,
		Status:   "active",
	}).Error)

	require.NoError(t, db.Create(&models.ConfirmationSession{
		ID:             f.sessionID,
		TenantID:       f.tenantID,
		OrgID:          f.orgID,
		UserID:         f.localID,
		ConfirmType:    "email",
		ConfirmTarget:  "admin3176@example.com",
		MerchantID:     f.merchantID,
		ActionType:     "merchant_admin",
		ActionTargetID: f.orgID,
		Status:         "waiting",
		Token:          f.token,
		ExpiresAt:      time.Now().Add(24 * time.Hour),
	}).Error)

	return f
}

func (f *confirmFixture3176) loadSession(t *testing.T) models.ConfirmationSession {
	t.Helper()
	var s models.ConfirmationSession
	require.NoError(t, f.db.Where("id = ?", f.sessionID).First(&s).Error)
	return s
}

func (f *confirmFixture3176) userStatus(t *testing.T) string {
	t.Helper()
	var u models.User
	require.NoError(t, f.db.Where("id = ?", f.localID).First(&u).Error)
	return u.Status
}

// confirm3176 posts the production confirm entry (POST /api/confirmation-sessions/:id/confirm).
func confirm3176(t *testing.T, tenantID, sessionID, token string) *httptest.ResponseRecorder {
	t.Helper()
	r := confirmRouter2542(t, tenantID)
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost,
		"/api/confirmation-sessions/"+sessionID+"/confirm?token="+token, nil)
	r.ServeHTTP(w, req)
	return w
}

// R1: success path — bind and customer-permission bitmap are addressed to
// iam_sub, the local id is never used as an IAM subject, nothing is unbound and
// the local writes (users.status) still use the local id.
func TestConfirm3176MerchantAdminBindsIAMSub(t *testing.T) {
	f := setupConfirm3176(t, "pending", false, false)
	require.NotEqual(t, f.localID, f.iamSub, "fixture: local id must differ from iam_sub")
	m := newSubjectIAM3176(t)

	w := confirm3176(t, f.tenantID, f.sessionID, f.token)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))

	session := f.loadSession(t)
	bindSub := m.countSubject("bind", f.iamSub)
	bindLocal := m.countSubject("bind", f.localID)
	permSub := m.countSubject("customer-permissions", f.iamSub)
	permLocal := m.countSubject("customer-permissions", f.localID)
	unbind := m.countKind("unbind")
	sessionConfirmed := 0
	if session.Status == "confirmed" {
		sessionConfirmed = 1
	}
	userActive := 0
	if f.userStatus(t) == "active" {
		userActive = 1
	}

	assert.Equal(t, 20000, resp.Code)
	assert.Equal(t, 1, bindSub, "bind must target iam_sub")
	assert.Equal(t, 0, bindLocal, "bind must never target the local users.id")
	assert.Equal(t, 1, permSub, "customer-permissions must target iam_sub")
	assert.Equal(t, 0, permLocal, "customer-permissions must never target the local users.id")
	assert.Equal(t, 0, unbind, "success path must not unbind")
	assert.Equal(t, 1, sessionConfirmed, "session must end confirmed")
	assert.Equal(t, 1, userActive, "local users.status write still uses the local id")

	fmt.Printf("R1_STATUS=%d\n", w.Code)
	fmt.Printf("R1_CODE=%d\n", resp.Code)
	fmt.Printf("R1_BIND_SUB=%d\n", bindSub)
	fmt.Printf("R1_BIND_LOCAL=%d\n", bindLocal)
	fmt.Printf("R1_PERM_SUB=%d\n", permSub)
	fmt.Printf("R1_PERM_LOCAL=%d\n", permLocal)
	fmt.Printf("R1_UNBIND=%d\n", unbind)
	fmt.Printf("R1_SESSION_CONFIRMED=%d\n", sessionConfirmed)
	fmt.Printf("R1_USER_ACTIVE=%d\n", userActive)
}

// R2: the compensating unbind after a failed bitmap write must address iam_sub
// too (otherwise the half-provisioned binding can never be rolled back), and it
// must not purge the principal.
func TestConfirm3176RollbackUnbindUsesIAMSub(t *testing.T) {
	f := setupConfirm3176(t, "active", false, false)
	m := newSubjectIAM3176(t)
	m.setCusPermStatus(http.StatusInternalServerError)

	w := confirm3176(t, f.tenantID, f.sessionID, f.token)
	require.Equal(t, http.StatusInternalServerError, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))

	session := f.loadSession(t)
	unbindSub := m.countSubject("unbind", f.iamSub)
	unbindLocal := m.countSubject("unbind", f.localID)
	purge := m.purgeCount()
	sessionFailed := 0
	if session.Status == "failed" {
		sessionFailed = 1
	}

	assert.Equal(t, 50000, resp.Code)
	assert.Equal(t, 1, unbindSub, "rollback unbind must target iam_sub")
	assert.Equal(t, 0, unbindLocal, "rollback unbind must never target the local users.id")
	assert.Equal(t, 0, purge, "this flow did not create the principal: no purge")
	assert.Equal(t, 1, sessionFailed, "failed action must persist a failed session")

	fmt.Printf("R2_STATUS=%d\n", w.Code)
	fmt.Printf("R2_CODE=%d\n", resp.Code)
	fmt.Printf("R2_UNBIND_SUB=%d\n", unbindSub)
	fmt.Printf("R2_UNBIND_LOCAL=%d\n", unbindLocal)
	fmt.Printf("R2_PURGE=%d\n", purge)
	fmt.Printf("R2_SESSION_FAILED=%d\n", sessionFailed)
}

// R3: the IAM callback entry shares executeAction, so it must resolve the same
// subject (proves the fix is in the executor, not in one entry point).
func TestIAMCallback3176BindsIAMSub(t *testing.T) {
	f := setupConfirm3176(t, "pending", false, false)
	m := newSubjectIAM3176(t)

	r := confirmRouter2542(t, f.tenantID)
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet,
		"/api/iam/confirmation-callback?session="+f.sessionID+"&result=accept&confirm_type=email", nil)
	r.ServeHTTP(w, req)

	require.Equal(t, http.StatusFound, w.Code, "REDIRECT_CODE=302")
	location := w.Header().Get("Location")

	session := f.loadSession(t)
	bindSub := m.countSubject("bind", f.iamSub)
	permSub := m.countSubject("customer-permissions", f.iamSub)
	redirectFailed := 0
	if strings.Contains(location, "status=failed") {
		redirectFailed = 1
	}
	sessionConfirmed := 0
	if session.Status == "confirmed" {
		sessionConfirmed = 1
	}

	assert.Equal(t, 0, redirectFailed, "callback receipt must not report failure: %s", location)
	assert.Equal(t, 1, bindSub, "callback bind must target iam_sub")
	assert.Equal(t, 1, permSub, "callback customer-permissions must target iam_sub")
	assert.Equal(t, 1, sessionConfirmed, "session must end confirmed")

	fmt.Printf("R3_REDIRECT_FAILED=%d\n", redirectFailed)
	fmt.Printf("R3_BIND_SUB=%d\n", bindSub)
	fmt.Printf("R3_PERM_SUB=%d\n", permSub)
	fmt.Printf("R3_SESSION_CONFIRMED=%d\n", sessionConfirmed)
}

// R4: boundary + regression — equal id/iam_sub keeps using that id, and a
// historical row with an empty iam_sub still falls back to the local id and
// succeeds (no regression for legacy accounts).
func TestConfirm3176SubjectFallback(t *testing.T) {
	t.Run("equal_id_and_iam_sub", func(t *testing.T) {
		f := setupConfirm3176(t, "active", true, false)
		m := newSubjectIAM3176(t)

		w := confirm3176(t, f.tenantID, f.sessionID, f.token)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())

		expected := 0
		if m.countSubject("bind", f.localID) == 1 && m.countKind("bind") == 1 {
			expected = 1
		}
		assert.Equal(t, 1, expected, "equal fixture must bind exactly the shared id: %v", m.subjects("bind"))

		fmt.Printf("R4_EQUAL_STATUS=%d\n", w.Code)
		fmt.Printf("R4_EQUAL_SUBJECT_IS_EXPECTED=%d\n", expected)
	})

	t.Run("empty_iam_sub_falls_back", func(t *testing.T) {
		f := setupConfirm3176(t, "active", false, true)
		m := newSubjectIAM3176(t)

		w := confirm3176(t, f.tenantID, f.sessionID, f.token)
		require.Equal(t, http.StatusOK, w.Code, w.Body.String())

		fallback := 0
		if m.countSubject("bind", f.localID) == 1 && m.countKind("bind") == 1 {
			fallback = 1
		}
		assert.Equal(t, 1, fallback, "empty iam_sub must fall back to the local id: %v", m.subjects("bind"))

		fmt.Printf("R4_EMPTY_STATUS=%d\n", w.Code)
		fmt.Printf("R4_EMPTY_FALLBACK_LOCAL=%d\n", fallback)
	})
}
