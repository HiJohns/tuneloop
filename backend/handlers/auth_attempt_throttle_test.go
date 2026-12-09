package handlers

// #3214 — credential-attempt throttle (account + IP) regression fixtures.
//
// Every case prints `#3214 NAME=<int>` observations (plus a few verbatim string
// observations through raw3214) before asserting them, so scripts/verify-3214.sh
// can turn the run into the contract artifacts without hand-copied tokens.
//
// The endpoint rows drive the **production** gin handler against a real test DB
// (testfixtures.SetupTestDB) with a counting IAM double and an injected clock, so
// "the blocked attempt never reached IAM and never wrote locally" is measured,
// not inferred from the handler's return value.
//
// The `#3168` fixtures are reused read-only: `fakeCancelIAM3168` is embedded (not
// modified) and `customerActor3168`/`snapshot3168` are used as-is.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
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

// tok3214 prints one integer observation in the shape the evidence runner greps.
func tok3214(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3214 %s=%d", name, value)
}

// raw3214 prints a string-valued observation verbatim (e.g. dimension=ip).
func raw3214(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("#3214 %s=%s", name, value)
}

// flag3214 renders a boolean observation as the 0/1 the contract expects.
func flag3214(v bool) int {
	if v {
		return 1
	}
	return 0
}

// fakeClock3214 is the injectable clock: cooldowns are advanced, never slept.
type fakeClock3214 struct {
	mu      sync.Mutex
	current time.Time
}

func newFakeClock3214() *fakeClock3214 {
	return &fakeClock3214{current: time.Date(2026, 12, 8, 12, 0, 0, 0, time.UTC)}
}

func (f *fakeClock3214) Now() time.Time {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.current
}

func (f *fakeClock3214) Advance(d time.Duration) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.current = f.current.Add(d)
}

// installAuthThrottle3214 swaps the production singleton for the duration of a
// case and restores the previous instance on cleanup.
func installAuthThrottle3214(t *testing.T, cfg authAttemptThrottleConfig, clock *fakeClock3214) *authAttemptThrottle {
	t.Helper()
	previous := authPasswordThrottle
	throttle := newAuthAttemptThrottle(cfg, clock.Now)
	authPasswordThrottle = throttle
	t.Cleanup(func() { authPasswordThrottle = previous })
	return throttle
}

// throttleLen3214 reports the bucket count under the instance lock.
func throttleLen3214(throttle *authAttemptThrottle) int {
	throttle.mu.Lock()
	defer throttle.mu.Unlock()
	return len(throttle.entries)
}

// countingCancelIAM3214 wraps the #3168 stateful IAM double and additionally
// counts VerifyPassword invocations, which is how R1/R3 prove that a throttled
// attempt never reached IAM.
type countingCancelIAM3214 struct {
	*fakeCancelIAM3168
	verifyCalls atomic.Int64
}

func newCountingCancelIAM3214() *countingCancelIAM3214 {
	return &countingCancelIAM3214{fakeCancelIAM3168: newFakeCancelIAM3168()}
}

func (f *countingCancelIAM3214) VerifyPassword(identifier, password string) error {
	f.verifyCalls.Add(1)
	return f.fakeCancelIAM3168.VerifyPassword(identifier, password)
}

func (f *countingCancelIAM3214) verifyCount() int { return int(f.verifyCalls.Load()) }

// throttleResponse3214 carries the JSON body plus the response headers (the
// Retry-After header is part of the frozen contract).
type throttleResponse3214 struct {
	cancelResponse3168
	header http.Header
}

// cancel3214 issues POST /api/user/account/cancel through the production handler
// with an explicit RemoteAddr so the IP bucket is deterministic.
func cancel3214(t *testing.T, iam AccountCancelIAM, actor testutil.TestActor, body, remoteAddr string) throttleResponse3214 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	handler := &AccountCancelHandler{iam: iam}
	r.POST("/api/user/account/cancel", handler.CancelAccount)

	req := httptest.NewRequest(http.MethodPost, "/api/user/account/cancel", bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	if remoteAddr != "" {
		req.RemoteAddr = remoteAddr
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var parsed map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &parsed)
	out := cancelResponse3168{status: w.Code, body: parsed, raw: w.Body.String()}
	if v, ok := parsed["code"].(float64); ok {
		out.code = int(v)
	}
	return throttleResponse3214{cancelResponse3168: out, header: w.Result().Header}
}

// seedThrottleUser3214 creates one cancellable customer with an explicit
// username. The username is what the handler sends to the IAM password grant, so
// distinct usernames land in distinct account buckets.
func seedThrottleUser3214(t *testing.T, db *gorm.DB, username, phone string) fixture3168 {
	t.Helper()
	f := fixture3168{localID: uuid.NewString(), iamSub: uuid.NewString(), tenantID: nilUUID3168}
	require.NoError(t, db.Create(&models.User{
		ID: f.localID, IAMSub: f.iamSub, TenantID: f.tenantID, OrgID: f.tenantID,
		Username: username, Name: "频控用户", Email: username + "@example.test",
		Phone: phone, Status: "active", Role: "USER", Roles: []string{"USER"},
	}).Error)
	return f
}

// countAllAudit3214 counts every audit row written for the local user.
func countAllAudit3214(t *testing.T, db *gorm.DB, localID string) int {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.AuditLog{}).Where("user_id = ?", localID).Count(&n).Error)
	return int(n)
}

// wrongPasswordBody is the delete-confirmation body with a wrong password.
const wrongPasswordBody3214 = `{"confirm_text":"注销账号","password":"wrong-password"}`

// TestAuthThrottleCancelAccountDimension3214 is R1: after `AccountMax` rejected
// passwords the next attempt is answered 429/42900 with Retry-After, and that
// attempt performs zero IAM verification, zero IAM writes and zero local writes.
func TestAuthThrottleCancelAccountDimension3214(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedThrottleUser3214(t, db, "throttle-3214", "13900003214")
	iam := newCountingCancelIAM3214()
	iam.verifyErr = errAccountCancelBadPassword

	clock := newFakeClock3214()
	installAuthThrottle3214(t, authAttemptThrottleConfig{
		AccountMax:      3,
		AccountCooldown: 120 * time.Second,
		IPMax:           100,
		IPCooldown:      300 * time.Second,
		Window:          15 * time.Minute,
		MaxEntries:      1000,
	}, clock)

	actor := customerActor3168(f)
	before := readSnapshot3168(t, db, f.localID)
	const remote = "198.51.100.11:4000"

	first := cancel3214(t, iam, actor, wrongPasswordBody3214, remote)
	require.Equal(t, http.StatusConflict, first.status, "first attempt: %s", first.raw)
	require.Equal(t, 40923, first.code, "first attempt: %s", first.raw)
	tok3214(t, "ATTEMPT_HTTP", first.status)
	tok3214(t, "ATTEMPT_CODE", first.code)

	failures := 1
	for i := 2; i <= 3; i++ {
		resp := cancel3214(t, iam, actor, wrongPasswordBody3214, remote)
		require.Equal(t, http.StatusConflict, resp.status, "attempt %d: %s", i, resp.raw)
		require.Equal(t, 40923, resp.code, "attempt %d: %s", i, resp.raw)
		failures++
	}
	tok3214(t, "FAILURES_ALLOWED", failures)
	tok3214(t, "VERIFY_CALLS", iam.verifyCount())

	verifyBeforeBlock := iam.verifyCount()
	blocked := cancel3214(t, iam, actor, wrongPasswordBody3214, remote)
	require.Equal(t, http.StatusTooManyRequests, blocked.status, "blocked attempt: %s", blocked.raw)
	require.Equal(t, 42900, blocked.code, "blocked attempt: %s", blocked.raw)

	retryAfterSeconds := blocked.dataInt(t, "retry_after_seconds")
	tok3214(t, "THROTTLE_HTTP", blocked.status)
	tok3214(t, "THROTTLE_CODE", blocked.code)
	tok3214(t, "RETRY_AFTER_SECONDS", retryAfterSeconds)
	tok3214(t, "RETRY_AFTER_HEADER", flag3214(blocked.header.Get("Retry-After") == fmt.Sprintf("%d", retryAfterSeconds)))
	raw3214(t, "THROTTLE_DIMENSION", blocked.dataString(t, "dimension"))
	raw3214(t, "THROTTLE_REASON", blocked.dataString(t, "reason"))
	tok3214(t, "NO_EXTRA_VERIFY_CALL", flag3214(iam.verifyCount() == verifyBeforeBlock))

	_, _, _, iamWrites, _ := iam.snapshot()
	tok3214(t, "IAM_WRITES", iamWrites)

	after := readSnapshot3168(t, db, f.localID)
	tok3214(t, "LOCAL_UNCHANGED", flag3214(after.equals(before)))
	tok3214(t, "AUDIT_ROWS", countAllAudit3214(t, db, f.localID))

	expected := first.status == http.StatusConflict &&
		failures == 3 &&
		verifyBeforeBlock == 3 &&
		blocked.status == http.StatusTooManyRequests &&
		blocked.code == 42900 &&
		retryAfterSeconds == 120 &&
		blocked.dataString(t, "dimension") == authThrottleDimensionAccount &&
		iam.verifyCount() == verifyBeforeBlock &&
		iamWrites == 0 &&
		after.equals(before) &&
		countAllAudit3214(t, db, f.localID) == 0
	tok3214(t, "OK", flag3214(expected))
	require.True(t, expected, "R1 contract tokens diverged")
}

// TestAuthThrottleCancelCooldownAndReset3214 is R2: the account is never locked
// forever (cooldown elapses → correct password succeeds) and a successful
// verification resets the account bucket.
func TestAuthThrottleCancelCooldownAndReset3214(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	// Two local rows share one identifier: the second one stands for the
	// re-registered account after the first cancellation succeeded (same shape as
	// the #3168 R7 re-registration precondition), which is how the account bucket
	// survives a success long enough to be observed.
	first := seedThrottleUser3214(t, db, "throttle-reset-3214", "13900003215")
	second := seedThrottleUser3214(t, db, "throttle-reset-3214", "13900003216")

	iam := newCountingCancelIAM3214()
	iam.verifyErr = errAccountCancelBadPassword

	clock := newFakeClock3214()
	installAuthThrottle3214(t, authAttemptThrottleConfig{
		AccountMax:      3,
		AccountCooldown: 120 * time.Second,
		IPMax:           100,
		IPCooldown:      300 * time.Second,
		Window:          15 * time.Minute,
		MaxEntries:      1000,
	}, clock)

	const remote = "198.51.100.12:4000"
	actor := customerActor3168(first)

	var last throttleResponse3214
	for i := 1; i <= 4; i++ {
		last = cancel3214(t, iam, actor, wrongPasswordBody3214, remote)
	}
	require.Equal(t, http.StatusTooManyRequests, last.status, "4th attempt: %s", last.raw)
	require.Equal(t, 42900, last.code, "4th attempt: %s", last.raw)
	tok3214(t, "THROTTLED_HTTP", last.status)
	tok3214(t, "THROTTLED_CODE", last.code)

	// Cooldown elapses → the account must not be locked forever.
	clock.Advance(121 * time.Second)
	iam.verifyErr = nil
	ok := cancel3214(t, iam, actor, `{"confirm_text":"注销账号","password":"right-password"}`, remote)
	require.Equal(t, http.StatusOK, ok.status, "after cooldown: %s", ok.raw)
	require.Equal(t, 20000, ok.code, "after cooldown: %s", ok.raw)
	tok3214(t, "AFTER_COOLDOWN_HTTP", ok.status)
	tok3214(t, "AFTER_COOLDOWN_CODE", ok.code)

	// Success cleared the account bucket: three more failures are allowed again,
	// only the fourth one is throttled.
	iam.verifyErr = errAccountCancelBadPassword
	actor2 := customerActor3168(second)
	allowed := 0
	var fourth throttleResponse3214
	for i := 1; i <= 4; i++ {
		resp := cancel3214(t, iam, actor2, wrongPasswordBody3214, remote)
		if i < 4 {
			if resp.status == http.StatusConflict && resp.code == 40923 {
				allowed++
			}
			continue
		}
		fourth = resp
	}
	tok3214(t, "FAILURES_AFTER_RESET", allowed)
	tok3214(t, "FOURTH_AFTER_RESET_HTTP", fourth.status)
	tok3214(t, "FOURTH_AFTER_RESET_CODE", fourth.code)
	tok3214(t, "RESET_ALLOWS_3", flag3214(allowed == 3 && fourth.status == http.StatusTooManyRequests))

	expected := last.status == http.StatusTooManyRequests &&
		ok.status == http.StatusOK &&
		ok.code == 20000 &&
		allowed == 3 &&
		fourth.status == http.StatusTooManyRequests &&
		fourth.code == 42900
	tok3214(t, "OK", flag3214(expected))
	require.True(t, expected, "R2 contract tokens diverged")
}

// TestAuthThrottleIPDimension3214 is R3: the same IP tripping the IP bucket is
// throttled across different accounts, the attempt count stops at the IAM, and
// no account bucket was mislocked.
func TestAuthThrottleIPDimension3214(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	a := seedThrottleUser3214(t, db, "throttle-ip-a", "13900003217")
	b := seedThrottleUser3214(t, db, "throttle-ip-b", "13900003218")
	c := seedThrottleUser3214(t, db, "throttle-ip-c", "13900003219")

	iam := newCountingCancelIAM3214()
	iam.verifyErr = errAccountCancelBadPassword

	clock := newFakeClock3214()
	installAuthThrottle3214(t, authAttemptThrottleConfig{
		AccountMax:      5,
		AccountCooldown: 900 * time.Second,
		IPMax:           2,
		IPCooldown:      300 * time.Second,
		Window:          15 * time.Minute,
		MaxEntries:      1000,
	}, clock)

	const sharedIP = "198.51.100.7:4000"
	first := cancel3214(t, iam, customerActor3168(a), wrongPasswordBody3214, sharedIP)
	require.Equal(t, http.StatusConflict, first.status, "account A: %s", first.raw)
	second := cancel3214(t, iam, customerActor3168(b), wrongPasswordBody3214, sharedIP)
	require.Equal(t, http.StatusConflict, second.status, "account B: %s", second.raw)

	blocked := cancel3214(t, iam, customerActor3168(c), wrongPasswordBody3214, sharedIP)
	require.Equal(t, http.StatusTooManyRequests, blocked.status, "account C: %s", blocked.raw)
	require.Equal(t, 42900, blocked.code, "account C: %s", blocked.raw)

	tok3214(t, "BLOCKED_HTTP", blocked.status)
	tok3214(t, "BLOCKED_CODE", blocked.code)
	raw3214(t, "BLOCKED_DIMENSION", blocked.dataString(t, "dimension"))
	tok3214(t, "VERIFY_CALLS", iam.verifyCount())

	// Account B's bucket holds a single failure: from another IP it must not be
	// locked (only the IP bucket fired).
	otherIP := cancel3214(t, iam, customerActor3168(b), wrongPasswordBody3214, "203.0.113.99:4000")
	tok3214(t, "ACCOUNT_BUCKET_CLEAR", flag3214(otherIP.status == http.StatusConflict && otherIP.code == 40923))

	expected := blocked.status == http.StatusTooManyRequests &&
		blocked.code == 42900 &&
		blocked.dataString(t, "dimension") == authThrottleDimensionIP &&
		iam.verifyCount() == 3 && // A + B + the cross-IP retry; C never reached IAM
		otherIP.status == http.StatusConflict && otherIP.code == 40923
	tok3214(t, "OK", flag3214(expected))
	require.True(t, expected, "R3 contract tokens diverged")
}

// TestAuthThrottleLoginEndpoint3214 is R4: POST /api/auth/login shares the same
// throttle口径 — the 4th wrong password is 429/42900 and never reaches the IAM
// token endpoint; the correct password after the cooldown still logs in.
func TestAuthThrottleLoginEndpoint3214(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	t.Setenv("IAM_SECRET", "test-secret-3214")

	var tokenCalls atomic.Int64
	iamServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/auth/token" {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		tokenCalls.Add(1)
		body, _ := io.ReadAll(r.Body)
		var payload struct {
			Password string `json:"password"`
		}
		_ = json.Unmarshal(body, &payload)
		w.Header().Set("Content-Type", "application/json")
		if payload.Password != "right-password" {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":"invalid credentials"}`))
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token":  signHS256Token(t, uuid.NewString(), "ThrottleUser"),
			"refresh_token": "rt-throttle-3214",
			"expires_in":    900,
			"token_type":    "Bearer",
		})
	}))
	defer iamServer.Close()
	services.SetIAMInternalURLForTesting(iamServer.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	clock := newFakeClock3214()
	installAuthThrottle3214(t, authAttemptThrottleConfig{
		AccountMax:      3,
		AccountCooldown: 60 * time.Second,
		IPMax:           100,
		IPCooldown:      300 * time.Second,
		Window:          15 * time.Minute,
		MaxEntries:      1000,
	}, clock)

	handler := NewAuthHandler(db)
	router := gin.New()
	router.POST("/api/auth/login", handler.PostLogin)

	login := func(password, remote string) cancelResponse3168 {
		body := fmt.Sprintf(`{"identifier":"throttle-login-3214","password":%q}`, password)
		req := httptest.NewRequest(http.MethodPost, "/api/auth/login", bytes.NewReader([]byte(body)))
		req.Header.Set("Content-Type", "application/json")
		req.RemoteAddr = remote
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		var parsed map[string]interface{}
		_ = json.Unmarshal(w.Body.Bytes(), &parsed)
		out := cancelResponse3168{status: w.Code, body: parsed, raw: w.Body.String()}
		if v, ok := parsed["code"].(float64); ok {
			out.code = int(v)
		}
		return out
	}

	const remote = "198.51.100.21:4000"
	first := login("wrong-password", remote)
	require.Equal(t, http.StatusUnauthorized, first.status, "first attempt: %s", first.raw)
	require.Equal(t, 40006, first.code, "first attempt: %s", first.raw)
	failures := 1
	for i := 2; i <= 3; i++ {
		resp := login("wrong-password", remote)
		require.Equal(t, http.StatusUnauthorized, resp.status, "attempt %d: %s", i, resp.raw)
		require.Equal(t, 40006, resp.code, "attempt %d: %s", i, resp.raw)
		failures++
	}
	callsBeforeBlock := int(tokenCalls.Load())

	blocked := login("wrong-password", remote)
	require.Equal(t, http.StatusTooManyRequests, blocked.status, "blocked attempt: %s", blocked.raw)
	require.Equal(t, 42900, blocked.code, "blocked attempt: %s", blocked.raw)

	tok3214(t, "WRONG_HTTP", first.status)
	tok3214(t, "WRONG_CODE", first.code)
	tok3214(t, "FAILURES_ALLOWED", failures)
	tok3214(t, "IAM_TOKEN_CALLS", callsBeforeBlock)
	tok3214(t, "THROTTLE_HTTP", blocked.status)
	tok3214(t, "THROTTLE_CODE", blocked.code)
	tok3214(t, "TOKEN_CALLS_AFTER_BLOCK", int(tokenCalls.Load()))

	clock.Advance(61 * time.Second)
	ok := login("right-password", remote)
	require.Equal(t, http.StatusOK, ok.status, "after cooldown: %s", ok.raw)
	require.Equal(t, 20000, ok.code, "after cooldown: %s", ok.raw)
	tok3214(t, "AFTER_COOLDOWN_HTTP", ok.status)
	tok3214(t, "AFTER_COOLDOWN_CODE", ok.code)

	expected := first.status == http.StatusUnauthorized &&
		first.code == 40006 &&
		failures == 3 &&
		callsBeforeBlock == 3 &&
		blocked.status == http.StatusTooManyRequests &&
		blocked.code == 42900 &&
		int(tokenCalls.Load()) == 4 && // only the successful login added a call
		ok.status == http.StatusOK &&
		ok.code == 20000
	tok3214(t, "OK", flag3214(expected))
	require.True(t, expected, "R4 contract tokens diverged")
}

// TestAuthThrottleConfigDefaults3214 is R5: the contract defaults, the explicit
// fallback for invalid values, and the rollback switch.
func TestAuthThrottleConfigDefaults3214(t *testing.T) {
	envNames := []string{
		"AUTH_THROTTLE_ACCOUNT_MAX",
		"AUTH_THROTTLE_ACCOUNT_COOLDOWN_SECONDS",
		"AUTH_THROTTLE_IP_MAX",
		"AUTH_THROTTLE_IP_COOLDOWN_SECONDS",
		"AUTH_THROTTLE_WINDOW_SECONDS",
		"AUTH_THROTTLE_MAX_ENTRIES",
		"AUTH_THROTTLE_DISABLED",
	}
	for _, name := range envNames {
		t.Setenv(name, "")
	}

	defaults := newAuthAttemptThrottleFromEnv()
	tok3214(t, "DEFAULT_ACCOUNT_MAX", defaults.cfg.AccountMax)
	tok3214(t, "DEFAULT_ACCOUNT_COOLDOWN", int(defaults.cfg.AccountCooldown/time.Second))
	tok3214(t, "DEFAULT_IP_MAX", defaults.cfg.IPMax)
	tok3214(t, "DEFAULT_IP_COOLDOWN", int(defaults.cfg.IPCooldown/time.Second))
	tok3214(t, "DEFAULT_WINDOW", int(defaults.cfg.Window/time.Second))
	tok3214(t, "DEFAULT_MAX_ENTRIES", defaults.cfg.MaxEntries)

	t.Setenv("AUTH_THROTTLE_ACCOUNT_MAX", "0")
	t.Setenv("AUTH_THROTTLE_IP_MAX", "abc")
	invalid := newAuthAttemptThrottleFromEnv()
	tok3214(t, "INVALID_FALLBACK", flag3214(
		invalid.cfg.AccountMax == authThrottleDefaultAccountMax &&
			invalid.cfg.IPMax == authThrottleDefaultIPMax))

	t.Setenv("AUTH_THROTTLE_ACCOUNT_MAX", "")
	t.Setenv("AUTH_THROTTLE_IP_MAX", "")
	t.Setenv("AUTH_THROTTLE_DISABLED", "true")
	disabled := newAuthAttemptThrottleFromEnv()
	key := passwordAttemptAccountKey("disabled-3214@example.test")
	for i := 0; i < disabled.cfg.AccountMax+5; i++ {
		disabled.recordFailure(key, "198.51.100.31")
	}
	decision := disabled.check(key, "198.51.100.31")
	tok3214(t, "DISABLED_ALLOWS", flag3214(decision.Allowed))

	expected := defaults.cfg.AccountMax == 5 &&
		int(defaults.cfg.AccountCooldown/time.Second) == 900 &&
		defaults.cfg.IPMax == 30 &&
		int(defaults.cfg.IPCooldown/time.Second) == 300 &&
		int(defaults.cfg.Window/time.Second) == 900 &&
		defaults.cfg.MaxEntries == 20000 &&
		invalid.cfg.AccountMax == 5 && invalid.cfg.IPMax == 30 &&
		decision.Allowed
	tok3214(t, "OK", flag3214(expected))
	require.True(t, expected, "R5 contract tokens diverged")
}

// TestAuthThrottleMemoryBoundAndKeyNormalization3214 is R6: the bucket map stays
// bounded, expired buckets are reclaimed, and identifier variants share a key.
func TestAuthThrottleMemoryBoundAndKeyNormalization3214(t *testing.T) {
	clock := newFakeClock3214()
	throttle := newAuthAttemptThrottle(authAttemptThrottleConfig{
		AccountMax:      5,
		AccountCooldown: time.Minute,
		IPMax:           100,
		IPCooldown:      time.Minute,
		Window:          time.Minute,
		MaxEntries:      3,
	}, clock.Now)

	for i := 0; i < 5; i++ {
		throttle.recordFailure(passwordAttemptAccountKey(fmt.Sprintf("mem-%d@example.test", i)), "")
	}
	tok3214(t, "MAX_ENTRIES", throttle.cfg.MaxEntries)
	tok3214(t, "LEN_AFTER_FIVE", throttleLen3214(throttle))

	clock.Advance(2 * time.Minute)
	throttle.recordFailure(passwordAttemptAccountKey("mem-fresh@example.test"), "")
	lenAfterExpiry := throttleLen3214(throttle)
	tok3214(t, "LEN_AFTER_EXPIRY", lenAfterExpiry)
	tok3214(t, "EXPIRED_PURGED", flag3214(lenAfterExpiry == 1))

	normalized := passwordAttemptAccountKey(" User@Example.test ") == passwordAttemptAccountKey("user@example.test")
	tok3214(t, "KEY_NORMALIZED", flag3214(normalized))
	// A whitespace-only identifier must not collide with another one.
	emptyA := passwordAttemptAccountKey("   ")
	tok3214(t, "EMPTY_KEY_DISTINCT", flag3214(emptyA != passwordAttemptAccountKey("")))

	expected := throttle.cfg.MaxEntries == 3 &&
		throttleLen3214(throttle) == 1 &&
		lenAfterExpiry == 1 &&
		normalized &&
		emptyA != passwordAttemptAccountKey("") &&
		strings.HasPrefix(emptyA, "acct:")
	tok3214(t, "OK", flag3214(expected))
	require.True(t, expected, "R6 contract tokens diverged")
}
