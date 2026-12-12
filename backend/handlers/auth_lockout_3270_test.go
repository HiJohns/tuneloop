package handlers

// #3270 — IAM password-grant 423 (persistent account lockout) mapping.
//
// beaconiam #532 answers the password grant with HTTP 423 plus
// `{"error":"account locked","remaining_seconds":N}` and a `Retry-After: N`
// header while the account sits in its persistent lockout window; the password
// is not compared at all. Before this change tuneloop fell into the generic
// transport branch, so the user saw 502「登录服务暂不可用」/「注销失败」.
//
// The rows below drive the **production** handlers (gin router + httptest +
// IAM stub / the existing #3168 stateful IAM double), never a self-made helper:
//   R1 TestLoginLockout3270        — login 423 contract (status/code/header/body)
//   R2 TestLoginStatusMapping3270  — 401/403/410/500 unchanged + degraded 423
//   R3 TestCancelLockout3270       — cancel 423 contract + 401/transport negatives
//
// Every case logs `#3270 NAME=<int>` observations so scripts/verify-3270.sh can
// derive the contract tokens instead of hand-copying them.

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/services"
)

// tok3270 prints one integer observation in the shape the evidence runner greps.
func tok3270(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3270 %s=%d", name, value)
}

// flag3270 renders a boolean observation as the 0/1 the contract expects.
func flag3270(v bool) int {
	if v {
		return 1
	}
	return 0
}

// lockResponse3270 carries the parsed JSON body plus the response headers — the
// Retry-After header is part of the frozen 423 contract.
type lockResponse3270 struct {
	status int
	code   int
	body   map[string]interface{}
	header http.Header
	raw    string
}

func (r lockResponse3270) dataString(t *testing.T, key string) string {
	t.Helper()
	data, ok := r.body["data"].(map[string]interface{})
	require.True(t, ok, "response has no data object: %s", r.raw)
	v, ok := data[key].(string)
	require.True(t, ok, "response data.%s is not a string: %s", key, r.raw)
	return v
}

func (r lockResponse3270) dataInt(t *testing.T, key string) int {
	t.Helper()
	data, ok := r.body["data"].(map[string]interface{})
	require.True(t, ok, "response has no data object: %s", r.raw)
	v, ok := data[key].(float64)
	require.True(t, ok, "response data.%s is not a number: %s", key, r.raw)
	return int(v)
}

func (r lockResponse3270) message(t *testing.T) string {
	t.Helper()
	msg, ok := r.body["message"].(string)
	require.True(t, ok, "response has no message string: %s", r.raw)
	return msg
}

// passwordStatusStub3270 is an IAM token-endpoint double keyed by the password
// the caller sends, so one stub can serve every status of the mapping table.
// `remaining_seconds` is emitted only for the `locked` case; the
// `locked-no-remaining` case exercises the degraded branch.
func passwordStatusStub3270(t *testing.T) *httptest.Server {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/auth/token" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		var payload struct {
			Password string `json:"password"`
		}
		_ = json.NewDecoder(r.Body).Decode(&payload)
		w.Header().Set("Content-Type", "application/json")
		switch payload.Password {
		case "unauthorized":
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":"invalid credentials"}`))
		case "forbidden":
			w.WriteHeader(http.StatusForbidden)
			_, _ = w.Write([]byte(`{"error":"account not active"}`))
		case "gone":
			w.WriteHeader(http.StatusGone)
			_, _ = w.Write([]byte(`{"error":"namespace disabled"}`))
		case "boom":
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = w.Write([]byte(`{"error":"internal error"}`))
		case "locked":
			w.Header().Set("Retry-After", "1800")
			w.WriteHeader(http.StatusLocked)
			_, _ = w.Write([]byte(`{"error":"account locked","remaining_seconds":1800}`))
		case "locked-no-remaining":
			w.WriteHeader(http.StatusLocked)
			_, _ = w.Write([]byte(`{"error":"account locked"}`))
		default:
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = w.Write([]byte(`{"error":"unexpected password in fixture"}`))
		}
	}))
	t.Cleanup(server.Close)
	return server
}

// login3270 issues POST /api/auth/login through the production handler.
func login3270(t *testing.T, db *gorm.DB, identifier, password, remoteAddr string) lockResponse3270 {
	t.Helper()
	handler := NewAuthHandler(db)
	router := gin.New()
	router.POST("/api/auth/login", handler.PostLogin)

	body := `{"identifier":"` + identifier + `","password":"` + password + `"}`
	req := httptest.NewRequest(http.MethodPost, "/api/auth/login", bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	req.RemoteAddr = remoteAddr
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var parsed map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &parsed)
	out := lockResponse3270{status: w.Code, body: parsed, header: w.Header(), raw: w.Body.String()}
	if v, ok := parsed["code"].(float64); ok {
		out.code = int(v)
	}
	return out
}

// installLockoutThrottle3270 pins a wide-open throttle: these rows assert the
// *mapping*, and the local counter must never be the reason a case is refused.
func installLockoutThrottle3270(t *testing.T) *authAttemptThrottle {
	t.Helper()
	return installAuthThrottle3214(t, authAttemptThrottleConfig{
		AccountMax:      100,
		AccountCooldown: time.Minute,
		IPMax:           1000,
		IPCooldown:      time.Minute,
		Window:          15 * time.Minute,
		MaxEntries:      1000,
	}, newFakeClock3214())
}

// accountFailures3270 reports the recorded failure count of one identifier's
// account bucket (0 when the bucket does not exist).
func accountFailures3270(throttle *authAttemptThrottle, identifier string) int {
	throttle.mu.Lock()
	defer throttle.mu.Unlock()
	entry, found := throttle.entries[passwordAttemptAccountKey(identifier)]
	if !found {
		return 0
	}
	return entry.count
}

// TestLoginLockout3270 is R1: an IAM 423 on the password grant becomes the
// frozen 423/42300 contract with the upstream countdown, and never leaks the
// parameter-error family.
func TestLoginLockout3270(t *testing.T) {
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3270")

	server := passwordStatusStub3270(t)
	services.SetIAMInternalURLForTesting(server.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	installLockoutThrottle3270(t)

	db := testfixtures.SetupTestDB(t)
	resp := login3270(t, db, "lock-3270", "locked", "198.51.100.31:4000")

	retryAfter := resp.header.Get("Retry-After")
	message := resp.message(t)
	msgHasSeconds := strings.Contains(message, "1800")
	msgForbidden := strings.Contains(resp.raw, "40001") || strings.Contains(resp.raw, "参数有误")

	tok3270(t, "R1_LOCK_HTTP", resp.status)
	tok3270(t, "R1_LOCK_CODE", resp.code)
	retryInt := -1
	if retryAfter == "1800" {
		retryInt = 1800
	}
	tok3270(t, "R1_LOCK_RETRY_AFTER", retryInt)
	tok3270(t, "R1_LOCK_DATA_RETRY", resp.dataInt(t, "retry_after_seconds"))
	tok3270(t, "R1_LOCK_MSG_SECONDS", flag3270(msgHasSeconds))
	tok3270(t, "R1_LOCK_MSG_FORBIDDEN", flag3270(msgForbidden))

	require.Equal(t, http.StatusLocked, resp.status, "R1 must answer 423: %s", resp.raw)
	require.Equal(t, codeIAMAccountLocked, resp.code, "R1 must use 42300: %s", resp.raw)
	require.Equal(t, "1800", retryAfter, "R1 must forward the upstream Retry-After: %s", resp.raw)
	require.Equal(t, "account_locked", resp.dataString(t, "reason"), "R1 data.reason: %s", resp.raw)
	require.Equal(t, 1800, resp.dataInt(t, "retry_after_seconds"), "R1 data.retry_after_seconds: %s", resp.raw)
	require.True(t, msgHasSeconds, "R1 message must carry the upstream seconds: %s", resp.raw)
	require.False(t, msgForbidden, "R1 must not leak the parameter-error family: %s", resp.raw)
}

// TestLoginStatusMapping3270 is R2: the existing 401/403/410/500 mappings are
// unchanged, a 423 without `remaining_seconds` degrades without inventing a
// countdown, and a 423 never increments the local credential throttle.
func TestLoginStatusMapping3270(t *testing.T) {
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3270")

	server := passwordStatusStub3270(t)
	services.SetIAMInternalURLForTesting(server.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	throttle := installLockoutThrottle3270(t)

	db := testfixtures.SetupTestDB(t)
	const remote = "198.51.100.32:4000"
	unauthorized := login3270(t, db, "mapping-unauthorized-3270", "unauthorized", remote)
	forbidden := login3270(t, db, "mapping-forbidden-3270", "forbidden", remote)
	gone := login3270(t, db, "mapping-gone-3270", "gone", remote)
	transport := login3270(t, db, "mapping-boom-3270", "boom", remote)
	locked := login3270(t, db, "mapping-locked-3270", "locked-no-remaining", remote)

	failures := accountFailures3270(throttle, "mapping-locked-3270")
	retryAfter := locked.header.Get("Retry-After")
	lockedMessage := locked.message(t)
	noCountdown := retryAfter == "1" && !strings.ContainsAny(lockedMessage, "0123456789")

	tok3270(t, "R2_UNAUTHORIZED_CODE", unauthorized.code)
	tok3270(t, "R2_FORBIDDEN_CODE", forbidden.code)
	tok3270(t, "R2_GONE_CODE", gone.code)
	tok3270(t, "R2_TRANSPORT_HTTP", transport.status)
	tok3270(t, "R2_TRANSPORT_CODE", transport.code)
	tok3270(t, "R2_LOCK_THROTTLE_FAILURES", failures)
	tok3270(t, "R2_LOCK_NO_REMAINING_RETRY", flag3270(noCountdown))

	require.Equal(t, http.StatusUnauthorized, unauthorized.status, "401 stays 401: %s", unauthorized.raw)
	require.Equal(t, 40006, unauthorized.code, "401 stays 40006: %s", unauthorized.raw)
	require.Equal(t, http.StatusForbidden, forbidden.status, "403 stays 403: %s", forbidden.raw)
	require.Equal(t, 40007, forbidden.code, "403 stays 40007: %s", forbidden.raw)
	require.Equal(t, http.StatusGone, gone.status, "410 stays 410: %s", gone.raw)
	require.Equal(t, 40008, gone.code, "410 stays 40008: %s", gone.raw)
	require.Equal(t, http.StatusBadGateway, transport.status, "500 stays 502: %s", transport.raw)
	require.Equal(t, 50001, transport.code, "500 stays 50001: %s", transport.raw)
	require.Equal(t, http.StatusLocked, locked.status, "degraded 423 stays 423: %s", locked.raw)
	require.Equal(t, codeIAMAccountLocked, locked.code, "degraded 423 stays 42300: %s", locked.raw)
	require.True(t, noCountdown, "degraded 423 must not invent a countdown (Retry-After=%q message=%q): %s",
		retryAfter, lockedMessage, locked.raw)
	require.Equal(t, 0, failures, "a 423 must not count as a local password failure")
}

// TestCancelLockout3270 is R3: the account-cancel password confirmation maps an
// IAM 423 onto the same contract with zero IAM/local writes, keeps 401 at
// 40923, and keeps a generic IAM failure at 502/50000.
func TestCancelLockout3270(t *testing.T) {
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3270")

	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	before := readSnapshot3168(t, db, f.localID)
	installLockoutThrottle3270(t)

	iam := newFakeCancelIAM3168()
	iam.verifyErr = &accountCancelAccountLocked{RemainingSeconds: 1800}
	locked := cancel3214(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"pw"}`, "198.51.100.33:4000")
	_, _, _, writes, _ := iam.snapshot()
	after := readSnapshot3168(t, db, f.localID)

	retryAfter := locked.header.Get("Retry-After")
	retryInt := -1
	if retryAfter == "1800" {
		retryInt = 1800
	}

	tok3270(t, "R3_LOCK_HTTP", locked.status)
	tok3270(t, "R3_LOCK_CODE", locked.code)
	tok3270(t, "R3_LOCK_RETRY_AFTER", retryInt)
	tok3270(t, "R3_LOCK_IAM_WRITES", writes)
	tok3270(t, "R3_LOCK_LOCAL_ROWS", after.userRows)

	require.Equal(t, http.StatusLocked, locked.status, "R3 lockout must answer 423: %s", locked.raw)
	require.Equal(t, codeIAMAccountLocked, locked.code, "R3 lockout must use 42300: %s", locked.raw)
	require.Equal(t, "1800", retryAfter, "R3 must forward the upstream Retry-After: %s", locked.raw)
	require.Equal(t, "account_locked", locked.dataString(t, "reason"), "R3 data.reason: %s", locked.raw)
	require.Equal(t, 1800, locked.dataInt(t, "retry_after_seconds"), "R3 data.retry_after_seconds: %s", locked.raw)
	require.Equal(t, 0, writes, "R3 lockout must not write to IAM: %s", locked.raw)
	require.True(t, before.equals(after), "R3 lockout must leave the local row untouched")
	require.Equal(t, 1, after.userRows, "R3 lockout must keep exactly one active local row")

	// 401 stays a password rejection (40923) and a generic IAM error stays 502.
	iam.verifyErr = errAccountCancelBadPassword
	badPassword := cancel3214(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"pw"}`, "198.51.100.33:4000")
	iam.verifyErr = errors.New("iam unavailable")
	transport := cancel3214(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"pw"}`, "198.51.100.33:4000")

	tok3270(t, "R3_BADPASSWORD_CODE", badPassword.code)
	tok3270(t, "R3_TRANSPORT_CODE", transport.code)

	require.Equal(t, http.StatusConflict, badPassword.status, "R3 401 stays 409: %s", badPassword.raw)
	require.Equal(t, 40923, badPassword.code, "R3 401 stays 40923: %s", badPassword.raw)
	require.Equal(t, http.StatusBadGateway, transport.status, "R3 transport stays 502: %s", transport.raw)
	require.Equal(t, 50000, transport.code, "R3 transport stays 50000: %s", transport.raw)

	// D4: the production dependency really maps IAM 423 onto the sentinel. This
	// guards against a handler-only fix that leaves the transport mapping dead.
	stub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Retry-After", "1800")
		w.WriteHeader(http.StatusLocked)
		_, _ = w.Write([]byte(`{"error":"account locked","remaining_seconds":1800}`))
	}))
	defer stub.Close()
	services.SetIAMInternalURLForTesting(stub.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	verifyErr := defaultAccountCancelIAM{}.VerifyPassword("lock-3270-cancel", "pw")
	var realLocked *accountCancelAccountLocked
	require.True(t, errors.As(verifyErr, &realLocked),
		"VerifyPassword must map IAM 423 onto accountCancelAccountLocked, got %v", verifyErr)
	require.Equal(t, 1800, realLocked.RemainingSeconds,
		"VerifyPassword must forward remaining_seconds")
}
