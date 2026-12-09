package handlers

// #3214 — credential-attempt throttle (account + IP failure counting).
//
// Scope (Decision Lock D1): the only two password-grant verification entry
// points in this repo are `POST /api/auth/login` (PostLogin) and the password
// second factor of `POST /api/user/account/cancel` (CancelAccount). Both share
// one throttle so an attacker cannot spend attempts on one endpoint and then
// replay the answer against the other (D7).
//
// Scope of the state (D3): the counters live in process memory and are never
// persisted. A blocked attempt therefore performs zero local DB writes and zero
// IAM calls, which is exactly what the acceptance contract asserts. Restart
// clears the state, instances do not share it, and the authoritative
// cross-service lockout lives in HiJohns/beaconiam#532.
//
// Counting rule (D5): only "the IAM rejected the password" (HTTP 401) counts.
// 403 (account not active), 410 (namespace disabled), transport errors and 502
// never count — otherwise an IAM outage would lock users out.

import (
	"crypto/sha256"
	"encoding/hex"
	"log"
	"math"
	"net/http"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

// Contract defaults (plan §2.2). They are also the fallback value when the
// environment variable is missing or invalid.
const (
	authThrottleDefaultAccountMax      = 5
	authThrottleDefaultAccountCooldown = 900
	authThrottleDefaultIPMax           = 30
	authThrottleDefaultIPCooldown      = 300
	authThrottleDefaultWindow          = 900
	authThrottleDefaultMaxEntries      = 20000
)

// Response dimensions: which bucket fired first (account is evaluated before IP).
const (
	authThrottleDimensionAccount = "account"
	authThrottleDimensionIP      = "ip"
)

// authAttemptThrottleConfig is the frozen configuration surface (plan §2.2).
type authAttemptThrottleConfig struct {
	AccountMax      int
	AccountCooldown time.Duration
	IPMax           int
	IPCooldown      time.Duration
	Window          time.Duration
	MaxEntries      int
	Disabled        bool
}

// authAttemptThrottleEntry is one bucket (account digest or IP).
type authAttemptThrottleEntry struct {
	count       int
	windowStart time.Time
	lockedUntil time.Time
}

// authAttemptDecision is the verdict of check.
type authAttemptDecision struct {
	Allowed    bool
	Dimension  string
	RetryAfter time.Duration
}

// authAttemptThrottle is the process-local failure counter.
type authAttemptThrottle struct {
	mu      sync.Mutex
	cfg     authAttemptThrottleConfig
	now     func() time.Time
	entries map[string]*authAttemptThrottleEntry
}

// authPasswordThrottle is the production singleton. Both password-grant
// verification entry points share it (D7). Tests replace it through
// installAuthThrottle3214 and restore the original value on cleanup.
var authPasswordThrottle = newAuthAttemptThrottleFromEnv()

// newAuthAttemptThrottleFromEnv reads the configuration once at startup (D8).
// An invalid value falls back to the contract default and logs a warning; it is
// never silently coerced into a value that disables the throttle.
func newAuthAttemptThrottleFromEnv() *authAttemptThrottle {
	cfg := authAttemptThrottleConfig{
		AccountMax:      authThrottleEnvInt("AUTH_THROTTLE_ACCOUNT_MAX", authThrottleDefaultAccountMax),
		AccountCooldown: time.Duration(authThrottleEnvInt("AUTH_THROTTLE_ACCOUNT_COOLDOWN_SECONDS", authThrottleDefaultAccountCooldown)) * time.Second,
		IPMax:           authThrottleEnvInt("AUTH_THROTTLE_IP_MAX", authThrottleDefaultIPMax),
		IPCooldown:      time.Duration(authThrottleEnvInt("AUTH_THROTTLE_IP_COOLDOWN_SECONDS", authThrottleDefaultIPCooldown)) * time.Second,
		Window:          time.Duration(authThrottleEnvInt("AUTH_THROTTLE_WINDOW_SECONDS", authThrottleDefaultWindow)) * time.Second,
		MaxEntries:      authThrottleEnvInt("AUTH_THROTTLE_MAX_ENTRIES", authThrottleDefaultMaxEntries),
		Disabled:        authThrottleEnvBool("AUTH_THROTTLE_DISABLED", false),
	}
	return newAuthAttemptThrottle(cfg, time.Now)
}

// newAuthAttemptThrottle builds an instance with an injectable clock so tests
// can advance past a cooldown deterministically.
func newAuthAttemptThrottle(cfg authAttemptThrottleConfig, now func() time.Time) *authAttemptThrottle {
	if now == nil {
		now = time.Now
	}
	return &authAttemptThrottle{
		cfg:     cfg,
		now:     now,
		entries: make(map[string]*authAttemptThrottleEntry),
	}
}

// authThrottleEnvInt parses a positive integer setting. Missing → default;
// non-integer or < 1 → default + explicit warning (never a silent fallback).
func authThrottleEnvInt(name string, fallback int) int {
	raw := strings.TrimSpace(os.Getenv(name))
	if raw == "" {
		return fallback
	}
	value, err := strconv.Atoi(raw)
	if err != nil || value < 1 {
		log.Printf("[AuthThrottle] WARN: invalid %s=%q, fallback=%d", name, raw, fallback)
		return fallback
	}
	return value
}

// authThrottleEnvBool parses the rollback switch. Only "true" enables it; any
// other value is false (D8), with a warning for unrecognised spellings.
func authThrottleEnvBool(name string, fallback bool) bool {
	raw := strings.TrimSpace(os.Getenv(name))
	if raw == "" {
		return fallback
	}
	switch strings.ToLower(raw) {
	case "true":
		return true
	case "false":
		return false
	default:
		log.Printf("[AuthThrottle] WARN: invalid %s=%q, fallback=%t", name, raw, fallback)
		return fallback
	}
}

// check reports whether a credential attempt may proceed. The account bucket is
// evaluated first so the reported dimension is the account whenever both are
// exhausted (plan §2.1).
func (t *authAttemptThrottle) check(accountKey, ip string) authAttemptDecision {
	if t == nil || t.cfg.Disabled {
		return authAttemptDecision{Allowed: true}
	}
	t.mu.Lock()
	defer t.mu.Unlock()

	now := t.now()
	if decision, allowed := t.checkBucketLocked(accountKey, now,
		t.cfg.AccountMax, t.cfg.AccountCooldown, authThrottleDimensionAccount); !allowed {
		return decision
	}
	if decision, allowed := t.checkBucketLocked(authThrottleIPBucketKey(ip), now,
		t.cfg.IPMax, t.cfg.IPCooldown, authThrottleDimensionIP); !allowed {
		return decision
	}
	return authAttemptDecision{Allowed: true}
}

// checkBucketLocked evaluates one bucket. An empty key never blocks (no shared
// "empty" bucket).
func (t *authAttemptThrottle) checkBucketLocked(key string, now time.Time, max int, cooldown time.Duration, dimension string) (authAttemptDecision, bool) {
	if key == "" {
		return authAttemptDecision{Allowed: true}, true
	}
	entry, found := t.entries[key]
	if !found {
		return authAttemptDecision{Allowed: true}, true
	}
	if !entry.lockedUntil.IsZero() {
		if now.Before(entry.lockedUntil) {
			return authAttemptDecision{
				Dimension:  dimension,
				RetryAfter: entry.lockedUntil.Sub(now),
			}, false
		}
		// Cooldown elapsed: the bucket starts over.
		entry.count = 0
		entry.lockedUntil = time.Time{}
		entry.windowStart = now
		return authAttemptDecision{Allowed: true}, true
	}
	if t.windowExpiredLocked(entry, now) {
		entry.count = 0
		entry.windowStart = now
	}
	if max > 0 && entry.count >= max {
		entry.lockedUntil = now.Add(cooldown)
		return authAttemptDecision{Dimension: dimension, RetryAfter: cooldown}, false
	}
	return authAttemptDecision{Allowed: true}, true
}

// recordFailure increments both buckets. Called only when IAM rejected the
// password (D5). Recording stays active while AUTH_THROTTLE_DISABLED=true so the
// rollback switch only bypasses the gate (the counters remain bounded by
// MaxEntries and are never consulted).
func (t *authAttemptThrottle) recordFailure(accountKey, ip string) {
	if t == nil {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()

	now := t.now()
	t.recordFailureLocked(accountKey, now)
	t.recordFailureLocked(authThrottleIPBucketKey(ip), now)
	t.evictLocked(now)
}

func (t *authAttemptThrottle) recordFailureLocked(key string, now time.Time) {
	if key == "" {
		return
	}
	entry, found := t.entries[key]
	if !found {
		t.entries[key] = &authAttemptThrottleEntry{count: 1, windowStart: now}
		return
	}
	if !entry.lockedUntil.IsZero() && !now.Before(entry.lockedUntil) {
		entry.lockedUntil = time.Time{}
		entry.count = 0
		entry.windowStart = now
	} else if t.windowExpiredLocked(entry, now) {
		entry.count = 0
		entry.windowStart = now
	}
	entry.count++
}

// recordSuccess clears the account bucket only (D6). The IP bucket is kept so a
// single known-good credential cannot reset an attacker's IP budget.
func (t *authAttemptThrottle) recordSuccess(accountKey string) {
	if t == nil || accountKey == "" {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.entries, accountKey)
}

// evictLocked bounds memory: expired buckets first, then the oldest window.
func (t *authAttemptThrottle) evictLocked(now time.Time) {
	if t.cfg.MaxEntries <= 0 {
		return
	}
	for key, entry := range t.entries {
		if t.expiredLocked(entry, now) {
			delete(t.entries, key)
		}
	}
	if len(t.entries) <= t.cfg.MaxEntries {
		return
	}
	type bucketAge struct {
		key string
		at  time.Time
	}
	ages := make([]bucketAge, 0, len(t.entries))
	for key, entry := range t.entries {
		ages = append(ages, bucketAge{key: key, at: entry.windowStart})
	}
	sort.Slice(ages, func(i, j int) bool {
		if ages[i].at.Equal(ages[j].at) {
			return ages[i].key < ages[j].key
		}
		return ages[i].at.Before(ages[j].at)
	})
	for _, age := range ages {
		if len(t.entries) <= t.cfg.MaxEntries {
			break
		}
		delete(t.entries, age.key)
	}
}

// windowExpiredLocked reports whether the counting window has elapsed.
func (t *authAttemptThrottle) windowExpiredLocked(entry *authAttemptThrottleEntry, now time.Time) bool {
	if t.cfg.Window <= 0 {
		return false
	}
	return now.Sub(entry.windowStart) >= t.cfg.Window
}

// expiredLocked reports whether a bucket is reclaimable: outside its window and
// not currently locked.
func (t *authAttemptThrottle) expiredLocked(entry *authAttemptThrottleEntry, now time.Time) bool {
	if !entry.lockedUntil.IsZero() && now.Before(entry.lockedUntil) {
		return false
	}
	return t.windowExpiredLocked(entry, now)
}

// normalizeAuthAttemptIdentifier is the pure normalization used before hashing.
func normalizeAuthAttemptIdentifier(s string) string {
	return strings.ToLower(strings.TrimSpace(s))
}

// passwordAttemptAccountKey derives the account bucket key from the identifier
// that is actually sent to the IAM password grant, so `/auth/login` and the
// cancellation second factor share one bucket (D7). Only the digest is stored
// (never the plaintext identifier).
func passwordAttemptAccountKey(identifier string) string {
	normalized := normalizeAuthAttemptIdentifier(identifier)
	if normalized == "" {
		// Never collapse distinct empty/whitespace identifiers into one bucket.
		normalized = "raw:" + identifier
	}
	sum := sha256.Sum256([]byte(normalized))
	return "acct:" + hex.EncodeToString(sum[:])
}

// authThrottleIPBucketKey maps a client address to its bucket key.
func authThrottleIPBucketKey(ip string) string {
	ip = strings.TrimSpace(ip)
	if ip == "" {
		return ""
	}
	return "ip:" + ip
}

// authThrottleAccountLabel is the log-safe form of an account key.
func authThrottleAccountLabel(accountKey string) string {
	digest := strings.TrimPrefix(accountKey, "acct:")
	if len(digest) > 8 {
		digest = digest[:8]
	}
	if digest == "" {
		return "-"
	}
	return digest
}

// authThrottleRetryAfterSeconds renders the wait as a contract-valid integer
// (>= 1) by rounding up.
func authThrottleRetryAfterSeconds(d time.Duration) int {
	seconds := int(math.Ceil(d.Seconds()))
	if seconds < 1 {
		seconds = 1
	}
	return seconds
}

// writeAuthAttemptThrottleResponse writes the frozen 429 contract (plan §2.1):
// HTTP 429 + code 42900 + data.reason/dimension/retry_after_seconds plus the
// Retry-After header. 40923 is deliberately NOT reused: it means "wrong
// password, retry now", which is the opposite of "wait" (D2).
func writeAuthAttemptThrottleResponse(c *gin.Context, decision authAttemptDecision) {
	retryAfter := authThrottleRetryAfterSeconds(decision.RetryAfter)
	c.Header("Retry-After", strconv.Itoa(retryAfter))
	c.JSON(http.StatusTooManyRequests, gin.H{
		"code":    42900,
		"message": "操作过于频繁，请稍后再试",
		"data": gin.H{
			"reason":              "too_many_attempts",
			"dimension":           decision.Dimension,
			"retry_after_seconds": retryAfter,
		},
	})
}
