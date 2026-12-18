package handlers

// #3614 — 顾客自助注销请求字段可选化（Owner Decision 2026-12-18）。
//
// R1: 无任何字段 `{}` 对无微信绑定/有微信绑定两组顾客均成功，完整保留本地软删、
//     唯一一次 IAM 终态写（终态 deleted + 解绑 + token 吊销）与 SELF_CANCEL 审计。
// R2: 可选字段的非法非空值仍按既有契约拒绝且零写入：错误 confirm_text 40002、
//     错误 password 40923、IAM 423 锁定 42300、凭据频控 42900。
//
// 每个观测值先以 `#3614 TOKEN=<int>` 输出（证据 runner 抓取），再 require。

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
)

func tok3614(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3614 %s=%d", name, value)
}

func flag3614(v bool) int {
	if v {
		return 1
	}
	return 0
}

// seedUser3614 creates a cancellable active customer WITHOUT resetting the test
// database, so a single test can hold independent fixtures.
func seedUser3614(t *testing.T, db *gorm.DB, username, phone, email string) fixture3168 {
	t.Helper()
	f := fixture3168{localID: uuid.NewString(), iamSub: uuid.NewString(), tenantID: nilUUID3168}
	require.NoError(t, db.Create(&models.User{
		ID: f.localID, IAMSub: f.iamSub, TenantID: f.tenantID, OrgID: f.tenantID,
		Username: username, Name: "注销用户3614", Email: email, Phone: phone,
		Status: "active", Role: "USER", Roles: []string{"USER"},
	}).Error)
	return f
}

func respDataBool3614(resp cancelResponse3168, key string) bool {
	data, ok := resp.body["data"].(map[string]interface{})
	if !ok {
		return false
	}
	v, _ := data[key].(bool)
	return v
}

func auditHasCredential3614(t *testing.T, db *gorm.DB, localID string) bool {
	t.Helper()
	var audit models.AuditLog
	require.NoError(t, db.Where("user_id = ? AND action = ?", localID, auditActionSelfCancel).First(&audit).Error)
	if audit.Details == nil {
		return false
	}
	var details map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*audit.Details), &details))
	v, _ := details["has_credential"].(bool)
	return v
}

// TestAccountCancelNoRequiredFields3614 is R1: `{}` cancels both a non-WeChat
// bound customer and a WeChat-bound customer, keeping the single IAM terminal
// write, local soft-delete, binding removal and audit semantics intact.
func TestAccountCancelNoRequiredFields3614(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	unbound := seedUser3614(t, db, "qa-3614-unbound", "13900003611", "unbound-3614@example.test")
	bound := seedUser3614(t, db, "qa-3614-bound", "13900003612", "bound-3614@example.test")

	iamUnbound := newFakeCancelIAM3168()
	respUnbound := cancel3168(t, iamUnbound, customerActor3168(unbound), `{}`)

	iamBound := newFakeCancelIAM3168()
	iamBound.openid = "wx-openid-3614"
	iamBound.bindings = 1
	respBound := cancel3168(t, iamBound, customerActor3168(bound), `{}`)

	var userUnbound, userBound models.User
	require.NoError(t, db.Where("id = ?", unbound.localID).First(&userUnbound).Error)
	require.NoError(t, db.Where("id = ?", bound.localID).First(&userBound).Error)
	localDeleted := userUnbound.DeletedAt != nil && userUnbound.Status == "deleted" &&
		userBound.DeletedAt != nil && userBound.Status == "deleted"

	hasCredentialUnbound := auditHasCredential3614(t, db, unbound.localID)
	hasCredentialBound := auditHasCredential3614(t, db, bound.localID)

	iamStatusUnbound, tokenUnbound, _, writesUnbound, _ := iamUnbound.snapshot()
	iamStatusBound, tokenBound, bindingsBound, writesBound, _ := iamBound.snapshot()

	wxUnboundNoBinding := respDataBool3614(respUnbound, "wx_unbound")
	wxUnboundBound := respDataBool3614(respBound, "wx_unbound")

	httpTok := respUnbound.status
	if httpTok == http.StatusOK {
		httpTok = respBound.status
	}
	codeTok := respUnbound.code
	if codeTok == 20000 {
		codeTok = respBound.code
	}

	iamWritesTok := 0
	if writesUnbound == 1 && writesBound == 1 {
		iamWritesTok = 1
	}
	iamFinalStatusTok := flag3614(iamStatusUnbound == accountCancelTerminalStatus &&
		iamStatusBound == accountCancelTerminalStatus)

	tok3614(t, "R1_HTTP", httpTok)
	tok3614(t, "R1_CODE", codeTok)
	tok3614(t, "R1_LOCAL_DELETED", flag3614(localDeleted))
	tok3614(t, "R1_IAM_WRITES", iamWritesTok)
	tok3614(t, "R1_AUDIT_HAS_CREDENTIAL", flag3614(hasCredentialUnbound || hasCredentialBound))
	tok3614(t, "R1_WX_UNBOUND_NO_BINDING", flag3614(wxUnboundNoBinding))
	tok3614(t, "R1_WX_UNBOUND_BOUND", flag3614(wxUnboundBound))
	tok3614(t, "R1_BINDINGS_AFTER", bindingsBound)
	tok3614(t, "R1_IAM_FINAL_STATUS", iamFinalStatusTok)

	ok := respUnbound.status == http.StatusOK && respUnbound.code == 20000 &&
		respBound.status == http.StatusOK && respBound.code == 20000 &&
		localDeleted && !hasCredentialUnbound && !hasCredentialBound &&
		!wxUnboundNoBinding && wxUnboundBound &&
		writesUnbound == 1 && writesBound == 1 &&
		iamStatusUnbound == accountCancelTerminalStatus && iamStatusBound == accountCancelTerminalStatus &&
		tokenUnbound > 0 && tokenBound > 0 && bindingsBound == 0
	tok3614(t, "R1_OK", flag3614(ok))

	require.True(t, ok,
		"R1 must cancel both fixtures with {} and keep terminal/local/audit semantics: unbound=%s bound=%s",
		respUnbound.raw, respBound.raw)
}

// TestAccountCancelOptionalFieldValidation3614 is R2: optional fields are still
// validated when explicitly provided with invalid non-empty values, mapping to
// 40002 / 40923 / 42300 / 42900 with zero local and zero IAM writes.
func TestAccountCancelOptionalFieldValidation3614(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	clock := newFakeClock3214()
	installAuthThrottle3214(t, authAttemptThrottleConfig{
		AccountMax:      1,
		AccountCooldown: 120 * time.Second,
		IPMax:           1000,
		IPCooldown:      300 * time.Second,
		Window:          15 * time.Minute,
		MaxEntries:      1000,
	}, clock)

	fMismatch := seedUser3614(t, db, "qa-3614-mismatch", "13900003621", "mismatch-3614@example.test")
	fWrong := seedUser3614(t, db, "qa-3614-wrong", "13900003622", "wrong-3614@example.test")
	fLocked := seedUser3614(t, db, "qa-3614-locked", "13900003623", "locked-3614@example.test")
	fThrottle := seedUser3614(t, db, "qa-3614-throttle", "13900003624", "throttle-3614@example.test")

	beforeMismatch := readSnapshot3168(t, db, fMismatch.localID)
	beforeWrong := readSnapshot3168(t, db, fWrong.localID)
	beforeLocked := readSnapshot3168(t, db, fLocked.localID)
	beforeThrottle := readSnapshot3168(t, db, fThrottle.localID)

	iamMismatch := newFakeCancelIAM3168()
	respMismatch := cancel3168(t, iamMismatch, customerActor3168(fMismatch), `{"confirm_text":"注销"}`)

	iamWrong := newFakeCancelIAM3168()
	iamWrong.verifyErr = errAccountCancelBadPassword
	respWrong := cancel3168(t, iamWrong, customerActor3168(fWrong), `{"password":"wrong"}`)

	iamLocked := newFakeCancelIAM3168()
	iamLocked.verifyErr = &accountCancelAccountLocked{RemainingSeconds: 1800}
	respLocked := cancel3214(t, iamLocked, customerActor3168(fLocked), `{"password":"pw"}`, "198.51.100.61:4000")

	iamThrottle := newFakeCancelIAM3168()
	iamThrottle.verifyErr = errAccountCancelBadPassword
	actorThrottle := customerActor3168(fThrottle)
	firstThrottle := cancel3214(t, iamThrottle, actorThrottle, `{"password":"pw"}`, "198.51.100.62:4000")
	require.Equal(t, http.StatusConflict, firstThrottle.status, "first throttled attempt: %s", firstThrottle.raw)
	require.Equal(t, 40923, firstThrottle.code, "first throttled attempt: %s", firstThrottle.raw)
	respThrottle := cancel3214(t, iamThrottle, actorThrottle, `{"password":"pw"}`, "198.51.100.62:4000")

	afterMismatch := readSnapshot3168(t, db, fMismatch.localID)
	afterWrong := readSnapshot3168(t, db, fWrong.localID)
	afterLocked := readSnapshot3168(t, db, fLocked.localID)
	afterThrottle := readSnapshot3168(t, db, fThrottle.localID)

	_, _, _, writesMismatch, _ := iamMismatch.snapshot()
	_, _, _, writesWrong, _ := iamWrong.snapshot()
	_, _, _, writesLocked, _ := iamLocked.snapshot()
	_, _, _, writesThrottle, _ := iamThrottle.snapshot()

	localUnchanged := beforeMismatch.equals(afterMismatch) &&
		beforeWrong.equals(afterWrong) &&
		beforeLocked.equals(afterLocked) &&
		beforeThrottle.equals(afterThrottle)
	zeroIAMWrites := writesMismatch == 0 && writesWrong == 0 && writesLocked == 0 && writesThrottle == 0
	zeroWrites := localUnchanged && zeroIAMWrites

	lockedRetryHeader := respLocked.header.Get("Retry-After")
	lockedRetryData := respLocked.dataInt(t, "retry_after_seconds")
	lockedRetryOK := lockedRetryHeader == "1800" && lockedRetryData == 1800

	tok3614(t, "R2_MISMATCH_HTTP", respMismatch.status)
	tok3614(t, "R2_MISMATCH_CODE", respMismatch.code)
	tok3614(t, "R2_WRONG_PASSWORD_HTTP", respWrong.status)
	tok3614(t, "R2_WRONG_PASSWORD_CODE", respWrong.code)
	tok3614(t, "R2_LOCKED_HTTP", respLocked.status)
	tok3614(t, "R2_LOCKED_CODE", respLocked.code)
	tok3614(t, "R2_THROTTLE_HTTP", respThrottle.status)
	tok3614(t, "R2_THROTTLE_CODE", respThrottle.code)
	tok3614(t, "R2_ZERO_WRITES", flag3614(zeroWrites))

	ok := respMismatch.status == http.StatusBadRequest && respMismatch.code == 40002 &&
		respWrong.status == http.StatusConflict && respWrong.code == 40923 &&
		respLocked.status == http.StatusLocked && respLocked.code == 42300 && lockedRetryOK &&
		respThrottle.status == http.StatusTooManyRequests && respThrottle.code == 42900 &&
		zeroWrites
	tok3614(t, "R2_OK", flag3614(ok))

	require.True(t, ok,
		"R2 must keep optional-field validation and zero writes: mismatch=%s wrong=%s locked=%s throttle=%s",
		respMismatch.raw, respWrong.raw, respLocked.raw, respThrottle.raw)
}
