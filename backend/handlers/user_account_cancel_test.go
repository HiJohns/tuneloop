package handlers

// #3168 — 顾客自助注销（S1 服务端）回归夹具（Accepted Plan Rev 2）。
//
// Rev 2 的核心改动：假 IAM **有状态**——`UpdateUser` 按 beaconiam 的写语义落
// 状态（`Status` / `Password` → `tokenVersion` / 空 `WxOpenid` → 解绑），
// `GetUserStatus` 读回该状态。断言的是「最终有效状态」，而不是调用顺序
// （Round 1 的盲区正是「顺序对但终态被覆盖」）。
//
// 每个用例都走**真实生产路由** `POST /api/user/account/cancel` +
// `testfixtures.SetupTestDB` 一次性测试库。R7 复用真实 `services.IAMClient`
// 打桩 HTTP IAM。
//
// 每个观测值先用 `#3168 NAME=<int>` 输出（证据 runner 抓取），再 require。

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

const nilUUID3168 = "00000000-0000-0000-0000-000000000000"

// tok3168 prints one observed value in the shape the evidence runner greps.
func tok3168(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3168 %s=%d", name, value)
}

// tok3615 prints one observed value for the #3615 evidence runner.
func tok3615(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3615 %s=%d", name, value)
}

// raw3168 prints a string observation verbatim (the contract has string-valued
// tokens such as `R1_IAM_FINAL_STATUS=deleted` that a 0/1 flag cannot express).
func raw3168(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("#3168 %s=%s", name, value)
}

// flag3168 renders a boolean observation as the 0/1 the contract expects.
func flag3168(v bool) int {
	if v {
		return 1
	}
	return 0
}

// fakeCancelIAM3168 is a *stateful* IAM double: it applies the documented write
// semantics of beaconiam's `UpdateUser` so tests can assert the resulting
// effective account state (status / token version / binding count) instead of a
// call sequence. `deleteCalls` can never be incremented — the interface has no
// DeleteUser, which is exactly what `R*_NO_DELETE_CALL` asserts.
type fakeCancelIAM3168 struct {
	mu sync.Mutex

	status       string // effective IAM status, initialised to "active"
	tokenVersion int64
	bindings     int

	writes      int // UpdateUser invocations
	applied     int // invocations that actually changed the stored state
	deleteCalls int // always 0: the dependency surface has no DeleteUser

	openid     string // ResolveUserOpenid result
	resolveErr error
	verifyErr  error

	updateErr         error // returned after applying the state (simulates 5xx)
	updateSkipped     bool  // true → do not apply the state before returning updateErr
	verifyUnavailable bool  // true → GetUserStatus returns a transport error
}

func newFakeCancelIAM3168() *fakeCancelIAM3168 {
	return &fakeCancelIAM3168{status: "active"}
}

func (f *fakeCancelIAM3168) ResolveUserOpenid(identifier string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.resolveErr != nil {
		return "", f.resolveErr
	}
	return f.openid, nil
}

func (f *fakeCancelIAM3168) VerifyPassword(identifier, password string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.verifyErr
}

// UpdateUser mirrors beaconiam UserHandler.UpdateUser:
//   - `Status` is written verbatim (no enum validation upstream);
//   - a non-empty `Password` triggers SetPassword + BumpTokenVersion;
//   - an explicitly empty `WxOpenid` deletes every binding row.
func (f *fakeCancelIAM3168) UpdateUser(userID string, req *services.UpdateUserRequest) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.writes++
	if req == nil {
		return errors.New("nil update request")
	}
	if !f.updateSkipped {
		f.applied++
		if req.Status != "" {
			f.status = req.Status
		}
		if strings.TrimSpace(req.Password) != "" {
			f.tokenVersion++
		}
		if req.WxOpenid != nil && *req.WxOpenid == "" {
			f.bindings = 0
		}
	}
	return f.updateErr
}

func (f *fakeCancelIAM3168) GetUserStatus(userID string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.verifyUnavailable {
		return "", errors.New("iam read-back unavailable")
	}
	return f.status, nil
}

func (f *fakeCancelIAM3168) snapshot() (status string, tokenVersion int64, bindings, writes, deleteCalls int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.status, f.tokenVersion, f.bindings, f.writes, f.deleteCalls
}

// appliedCount reports how many UpdateUser calls actually changed the state.
func (f *fakeCancelIAM3168) appliedCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.applied
}

type cancelResponse3168 struct {
	status int
	code   int
	body   map[string]interface{}
	raw    string
}

func (r cancelResponse3168) dataObject(t *testing.T) map[string]interface{} {
	t.Helper()
	data, ok := r.body["data"].(map[string]interface{})
	require.True(t, ok, "response has no data object: %s", r.raw)
	return data
}

func (r cancelResponse3168) dataString(t *testing.T, key string) string {
	t.Helper()
	v, ok := r.dataObject(t)[key].(string)
	require.True(t, ok, "response data.%s is not a string: %s", key, r.raw)
	return v
}

func (r cancelResponse3168) dataInt(t *testing.T, key string) int {
	t.Helper()
	v, ok := r.dataObject(t)[key].(float64)
	require.True(t, ok, "response data.%s is not a number: %s", key, r.raw)
	return int(v)
}

func (r cancelResponse3168) dataBool(t *testing.T, key string) bool {
	t.Helper()
	v, ok := r.dataObject(t)[key].(bool)
	require.True(t, ok, "response data.%s is not a bool: %s", key, r.raw)
	return v
}

func (r cancelResponse3168) hasDataKey(key string) bool {
	data, ok := r.body["data"].(map[string]interface{})
	if !ok {
		return false
	}
	_, exists := data[key]
	return exists
}

// cancel3168 issues the request through the production handler + gin route.
func cancel3168(t *testing.T, iam AccountCancelIAM, actor testutil.TestActor, body string) cancelResponse3168 {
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
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var parsed map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &parsed)
	out := cancelResponse3168{status: w.Code, body: parsed, raw: w.Body.String()}
	if v, ok := parsed["code"].(float64); ok {
		out.code = int(v)
	}
	return out
}

// fixture3168 is one cancellable customer.
type fixture3168 struct {
	localID  string
	iamSub   string
	tenantID string
}

// seedUser3168 creates the local mirror row (customer: zero-UUID tenant/org).
func seedUser3168(t *testing.T, status string) fixture3168 {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	f := fixture3168{localID: uuid.NewString(), iamSub: uuid.NewString(), tenantID: nilUUID3168}
	require.NoError(t, db.Create(&models.User{
		ID: f.localID, IAMSub: f.iamSub, TenantID: f.tenantID, OrgID: f.tenantID,
		Username: "qa-3168-user", Name: "注销用户", Email: "cancel-3168@example.test",
		Phone: "13900003168", Status: status, Role: "USER", Roles: []string{"USER"},
	}).Error)
	return f
}

// customerActor3168 is the production customer identity (no tid/oid → not staff).
func customerActor3168(f fixture3168) testutil.TestActor {
	return testutil.MakeOrderingCustomer(f.iamSub)
}

// snapshot3168 captures the local *business* state used by the "zero change"
// rows. Audit rows are deliberately excluded: a failure path must still leave an
// audit trail (D7), and that write is asserted separately by the AUDIT_* tokens.
type snapshot3168 struct {
	deleted      bool
	status       string
	pendingFaces int
	userRows     int
}

func readSnapshot3168(t *testing.T, db *gorm.DB, localID string) snapshot3168 {
	t.Helper()
	var user models.User
	require.NoError(t, db.Where("id = ?", localID).First(&user).Error)
	var pending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", localID, "pending").Count(&pending).Error)
	var rows int64
	require.NoError(t, db.Model(&models.User{}).Where("deleted_at IS NULL").Count(&rows).Error)
	return snapshot3168{
		deleted:      user.DeletedAt != nil,
		status:       user.Status,
		pendingFaces: int(pending),
		userRows:     int(rows),
	}
}

func (s snapshot3168) equals(o snapshot3168) bool {
	return s.deleted == o.deleted && s.status == o.status &&
		s.pendingFaces == o.pendingFaces && s.userRows == o.userRows
}

// changes counts the business-row mutations between two snapshots.
func (s snapshot3168) changes(o snapshot3168) int {
	n := 0
	if s.deleted != o.deleted {
		n++
	}
	if s.status != o.status {
		n++
	}
	if s.pendingFaces != o.pendingFaces {
		n++
	}
	if s.userRows != o.userRows {
		n++
	}
	return n
}

// seedPendingFaceBatches3168 seeds one pending + one approved batch (R1).
func seedPendingFaceBatches3168(t *testing.T, db *gorm.DB, localID string) (pendingID, approvedID string) {
	t.Helper()
	pendingID, approvedID = uuid.NewString(), uuid.NewString()
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: pendingID, UserID: localID, Status: "pending", Kind: "registration",
	}).Error)
	require.NoError(t, db.Create(&models.FaceCaptureBatch{
		ID: approvedID, UserID: localID, Status: "approved", Kind: "registration",
	}).Error)
	return pendingID, approvedID
}

// seedOrder3168 creates an order for the fixture customer and seeds the strict
// schema FK parents (tenant / user / instrument) first.
func seedOrder3168(t *testing.T, db *gorm.DB, f fixture3168, status string) string {
	t.Helper()
	order := models.Order{
		ID: uuid.NewString(), TenantID: f.tenantID, OrgID: f.tenantID, UserID: f.localID,
		InstrumentID: uuid.NewString(), Level: "entry", LeaseTerm: 1,
		MonthlyRent: models.FromYuan(100), Status: status,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	return order.ID
}

func countAudit3168(t *testing.T, db *gorm.DB, localID, action string) int {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.AuditLog{}).
		Where("user_id = ? AND action = ?", localID, action).Count(&n).Error)
	return int(n)
}

// TestAccountCancelSuccess3168 is R1: the happy path must leave IAM in the
// terminal `deleted` state after exactly ONE write (terminal + unbind + token
// revocation all in that single call), soft-delete locally, invalidate pending
// face batches only, and audit the cancel.
func TestAccountCancelSuccess3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	pendingID, approvedID := seedPendingFaceBatches3168(t, db, f.localID)

	iam := newFakeCancelIAM3168()
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)

	var user models.User
	require.NoError(t, db.Where("id = ?", f.localID).First(&user).Error)
	var pendingBatch, approvedBatch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", pendingID).First(&pendingBatch).Error)
	require.NoError(t, db.Where("id = ?", approvedID).First(&approvedBatch).Error)

	iamStatus, tokenVersion, bindings, writes, deleteCalls := iam.snapshot()
	rejectReasonOK := pendingBatch.RejectReason != nil && *pendingBatch.RejectReason == "账号已注销"
	respTokenRevoked := resp.dataBool(t, "token_revoked")

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "LOCAL_DELETED", flag3168(user.DeletedAt != nil))
	tok3168(t, "LOCAL_STATUS_DELETED", flag3168(user.Status == "deleted"))
	tok3168(t, "FACE_PENDING_REJECTED", flag3168(pendingBatch.Status == "rejected"))
	tok3168(t, "FACE_REJECT_REASON", flag3168(rejectReasonOK))
	tok3168(t, "FACE_APPROVED_UNTOUCHED", flag3168(approvedBatch.Status == "approved" && approvedBatch.RejectReason == nil))
	tok3168(t, "AUDIT_SELF_CANCEL", countAudit3168(t, db, f.localID, auditActionSelfCancel))
	tok3168(t, "IAM_WRITE_COUNT", writes)
	tok3168(t, "IAM_FINAL_STATUS", flag3168(iamStatus == accountCancelTerminalStatus))
	raw3168(t, "IAM_STATUS_RAW", iamStatus)
	tok3168(t, "IAM_TOKEN_REVOKED", flag3168(tokenVersion > 0))
	tok3168(t, "IAM_UNBIND", flag3168(bindings == 0))
	tok3168(t, "NO_DELETE_CALL", flag3168(deleteCalls == 0))
	tok3168(t, "RESP_TOKEN_REVOKED", flag3168(respTokenRevoked))

	okResp := resp.status == http.StatusOK && resp.code == 20000
	okLocal := user.DeletedAt != nil && user.Status == "deleted"
	okFaces := pendingBatch.Status == "rejected" && rejectReasonOK && approvedBatch.Status == "approved"
	okAudit := countAudit3168(t, db, f.localID, auditActionSelfCancel) == 1
	okIAM := writes == 1 && iamStatus == accountCancelTerminalStatus && tokenVersion > 0 &&
		bindings == 0 && deleteCalls == 0
	okBody := respTokenRevoked && resp.dataInt(t, "face_batches_rejected") == 1 &&
		resp.dataString(t, "user_id") == f.localID && !resp.hasDataKey("iam_cleanup")
	tok3168(t, "OK", flag3168(okResp && okLocal && okFaces && okAudit && okIAM && okBody))

	require.True(t, okResp, "R1 must answer 200/20000: %s", resp.raw)
	require.True(t, okLocal, "R1 local row must be soft-deleted with terminal status")
	require.True(t, okFaces, "R1 must invalidate pending face batches only")
	require.True(t, okAudit, "R1 must write exactly one SELF_CANCEL audit row")
	require.True(t, okIAM, "R1 must end with IAM deleted after exactly one write (revoked+unbound), got status=%q token=%d bindings=%d writes=%d",
		iamStatus, tokenVersion, bindings, writes)
	require.True(t, okBody, "R1 response must carry token_revoked and no iam_cleanup: %s", resp.raw)
}

// TestAccountCancelActiveOrdersBlock3168 is R2: in-flight orders block with 40921
// and zero writes (terminal orders must not count).
func TestAccountCancelActiveOrdersBlock3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)

	for _, status := range []string{models.OrderStatusInLease, models.OrderStatusDepositRefunding} {
		seedOrder3168(t, db, f, status)
	}
	// A terminal order must NOT be treated as in-flight.
	seedOrder3168(t, db, f, models.OrderStatusCompleted)

	before := readSnapshot3168(t, db, f.localID)
	iam := newFakeCancelIAM3168()
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)
	after := readSnapshot3168(t, db, f.localID)

	count := 0
	if data, ok := resp.body["data"].(map[string]interface{}); ok {
		if v, ok := data["count"].(float64); ok {
			count = int(v)
		}
	}
	_, _, _, writes, _ := iam.snapshot()

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "COUNT", count)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "AUDIT_ROWS", countAudit3168(t, db, f.localID, auditActionSelfCancel))
	tok3168(t, "IAM_WRITES", writes)

	ok := resp.status == http.StatusConflict && resp.code == 40921 && count == 2 &&
		before.equals(after) && countAudit3168(t, db, f.localID, auditActionSelfCancel) == 0 &&
		writes == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R2 must block with 409/40921 count=2 and zero writes: %s", resp.raw)
}

// TestAccountCancelUnsettledBillsBlock3168 is R3: both 40922 sources (arrears and
// pending settlement refunds) are detected, with zero writes.
func TestAccountCancelUnsettledBillsBlock3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)

	orderID := seedOrder3168(t, db, f, models.OrderStatusCompleted)
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: f.tenantID, UserID: f.localID, OrderID: &orderID,
		OrderType: "payment_shortfall", Amount: models.FromYuan(50), Status: "pending",
	}).Error)
	require.NoError(t, db.Create(&models.Settlement{
		ID: uuid.NewString(), OrderID: orderID, CashRefundable: models.FromYuan(20), RefundStatus: "pending",
	}).Error)

	before := readSnapshot3168(t, db, f.localID)
	iam := newFakeCancelIAM3168()
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)
	after := readSnapshot3168(t, db, f.localID)

	count, shortfallItems, refundItems := 0, 0, 0
	if data, ok := resp.body["data"].(map[string]interface{}); ok {
		if v, ok := data["count"].(float64); ok {
			count = int(v)
		}
		if items, ok := data["items"].([]interface{}); ok {
			for _, raw := range items {
				item, _ := raw.(map[string]interface{})
				switch item["type"] {
				case "payment_shortfall":
					shortfallItems++
				case "settlement_refund":
					refundItems++
				}
			}
		}
	}
	_, _, _, writes, _ := iam.snapshot()

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "COUNT", count)
	tok3168(t, "SHORTFALL_ITEM", shortfallItems)
	tok3168(t, "REFUND_ITEM", refundItems)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "IAM_WRITES", writes)

	ok := resp.status == http.StatusConflict && resp.code == 40922 && count == 2 &&
		shortfallItems == 1 && refundItems == 1 && before.equals(after) && writes == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R3 must block with 409/40922 count=2 covering both sources: %s", resp.raw)
}

// TestAccountCancelConfirmAndPassword3168 is R4: the three confirmation failures
// (40002 ×2, 40923 ×1) all stop before any write. #3615 removed the old
// "no password on an unbound account → 40002" expectation; that request now
// succeeds and is covered by TestAccountCancelNoPassword3615.
func TestAccountCancelConfirmAndPassword3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)
	before := readSnapshot3168(t, db, f.localID)

	iam := newFakeCancelIAM3168()
	missing := cancel3168(t, iam, customerActor3168(f), `{}`)
	mismatch := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销"}`)

	iam.verifyErr = errAccountCancelBadPassword
	wrongPassword := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"wrong"}`)
	iam.verifyErr = nil

	after := readSnapshot3168(t, db, f.localID)
	_, _, _, writes, _ := iam.snapshot()

	tok3168(t, "CONFIRM_MISSING_HTTP", missing.status)
	tok3168(t, "CONFIRM_MISSING_CODE", missing.code)
	tok3168(t, "CONFIRM_MISMATCH_HTTP", mismatch.status)
	tok3168(t, "CONFIRM_MISMATCH_CODE", mismatch.code)
	tok3168(t, "WRONG_PASSWORD_HTTP", wrongPassword.status)
	tok3168(t, "WRONG_PASSWORD_CODE", wrongPassword.code)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "IAM_WRITES", writes)

	ok := missing.status == http.StatusBadRequest && missing.code == 40002 &&
		mismatch.status == http.StatusBadRequest && mismatch.code == 40002 &&
		wrongPassword.status == http.StatusConflict && wrongPassword.code == 40923 &&
		before.equals(after) && writes == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R4 all three negatives must be 4xx with zero writes: %s | %s | %s",
		missing.raw, mismatch.raw, wrongPassword.raw)
}

// TestAccountCancelWxBoundNoPassword3168 is R5: a WeChat binding is itself the
// credential, so no password is required (and the audit says so).
func TestAccountCancelWxBoundNoPassword3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")

	iam := newFakeCancelIAM3168()
	iam.openid = "wx-openid-3168"
	iam.bindings = 1
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号"}`)

	var audit models.AuditLog
	require.NoError(t, db.Where("user_id = ? AND action = ?", f.localID, auditActionSelfCancel).First(&audit).Error)
	hasCredential := true
	if audit.Details != nil {
		var details map[string]interface{}
		require.NoError(t, json.Unmarshal([]byte(*audit.Details), &details))
		if v, ok := details["has_credential"].(bool); ok {
			hasCredential = v
		}
	}
	iamStatus, _, bindings, _, _ := iam.snapshot()

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "WX_UNBOUND", flag3168(resp.status == http.StatusOK && resp.dataBool(t, "wx_unbound")))
	tok3168(t, "AUDIT_HAS_CREDENTIAL", flag3168(hasCredential))
	tok3168(t, "IAM_UNBIND", flag3168(bindings == 0))
	tok3168(t, "IAM_FINAL_STATUS", flag3168(iamStatus == accountCancelTerminalStatus))
	raw3168(t, "IAM_STATUS_RAW", iamStatus)

	ok := resp.status == http.StatusOK && resp.code == 20000 && resp.dataBool(t, "wx_unbound") &&
		!hasCredential && bindings == 0 && iamStatus == accountCancelTerminalStatus
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R5 must accept a wx-bound account without a password: %s", resp.raw)
}

// TestAccountCancelNoPassword3615: a customer without a WeChat binding can cancel
// with only the confirmation text. #3615 removed the forced-password 40002 gate,
// while the single IAM write, local soft-delete and SELF_CANCEL audit must all
// still happen.
func TestAccountCancelNoPassword3615(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")

	// openid == "" and bindings == 0: no WeChat binding (the old failing shape).
	iam := newFakeCancelIAM3168()
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号"}`)

	var user models.User
	require.NoError(t, db.Where("id = ?", f.localID).First(&user).Error)

	var audits []models.AuditLog
	require.NoError(t, db.Where("user_id = ? AND action = ?", f.localID, auditActionSelfCancel).Find(&audits).Error)
	hasCredential := true
	if len(audits) > 0 && audits[0].Details != nil {
		var details map[string]interface{}
		require.NoError(t, json.Unmarshal([]byte(*audits[0].Details), &details))
		if v, ok := details["has_credential"].(bool); ok {
			hasCredential = v
		}
	}
	iamStatus, _, bindings, writes, _ := iam.snapshot()
	oldRequired := 0
	if resp.status == http.StatusBadRequest && resp.code == 40002 &&
		strings.Contains(resp.raw, "请输入登录密码以确认注销") {
		oldRequired = 1
	}
	wxUnbound := false
	if data, ok := resp.body["data"].(map[string]interface{}); ok {
		if v, ok := data["wx_unbound"].(bool); ok {
			wxUnbound = v
		}
	}

	localDeleted := user.DeletedAt != nil && user.Status == accountCancelTerminalStatus
	iamDeleted := iamStatus == accountCancelTerminalStatus

	tok3615(t, "HTTP", resp.status)
	tok3615(t, "CODE", resp.code)
	tok3615(t, "LOCAL_DELETED", flag3168(localDeleted))
	tok3615(t, "IAM_DELETED", flag3168(iamDeleted))
	tok3615(t, "IAM_WRITES", writes)
	tok3615(t, "AUDIT_HAS_CREDENTIAL", flag3168(hasCredential))
	tok3615(t, "OLD_REQUIRED", oldRequired)

	ok := resp.status == http.StatusOK && resp.code == 20000 && localDeleted && iamDeleted &&
		writes == 1 && len(audits) == 1 && !hasCredential && oldRequired == 0 &&
		!wxUnbound && bindings == 0
	tok3615(t, "OK", flag3168(ok))

	require.True(t, ok, "#3615 no-password cancel must succeed with IAM deleted/local soft-delete/audit: %s", resp.raw)
}

// TestAccountCancelIAMTerminalFailure3168 is R8: a failed IAM terminal write is
// 502/50000 with zero local changes, one SELF_CANCEL_IAM_FAILED audit row and no
// second IAM write.
func TestAccountCancelIAMTerminalFailure3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)
	before := readSnapshot3168(t, db, f.localID)

	iam := newFakeCancelIAM3168()
	iam.updateErr = &services.IAMClientHTTPError{Op: "UpdateUser", Status: http.StatusInternalServerError, Body: "boom"}
	iam.updateSkipped = true // the write never landed
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)
	after := readSnapshot3168(t, db, f.localID)

	writes := before.changes(after)
	_, _, _, iamWrites, deleteCalls := iam.snapshot()

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "LOCAL_WRITES", writes)
	tok3168(t, "AUDIT_IAM_FAILED", countAudit3168(t, db, f.localID, auditActionSelfCancelIAMFailed))
	tok3168(t, "NO_DELETE_CALL", flag3168(deleteCalls == 0))

	ok := resp.status == http.StatusBadGateway && resp.code == 50000 && before.equals(after) &&
		countAudit3168(t, db, f.localID, auditActionSelfCancel) == 0 &&
		countAudit3168(t, db, f.localID, auditActionSelfCancelIAMFailed) == 1 &&
		iamWrites == 1 && deleteCalls == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R8 must fail closed with 502/50000 and zero local writes: %s", resp.raw)
}

// TestAccountCancelIAMForbidden3168 is R9: IAM refusing the terminal write
// (403 without an active org relation / 404) is NOT retryable — it maps to
// 409/40924 with an audit row and zero local change.
func TestAccountCancelIAMForbidden3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)
	before := readSnapshot3168(t, db, f.localID)

	iam := newFakeCancelIAM3168()
	iam.updateErr = &services.IAMClientHTTPError{Op: "UpdateUser", Status: http.StatusForbidden, Body: "user not in scope"}
	iam.updateSkipped = true
	forbidden := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)
	// Snapshot the audit after the 403 request only: the row must exist exactly once
	// for this user (the 404 case below adds a second row for its own reason).
	auditForbidden := countAudit3168(t, db, f.localID, auditActionSelfCancelForbidden)
	applied := iam.appliedCount()

	iam404 := newFakeCancelIAM3168()
	iam404.updateErr = &services.IAMClientHTTPError{Op: "UpdateUser", Status: http.StatusNotFound, Body: "user not found"}
	iam404.updateSkipped = true
	notFound := cancel3168(t, iam404, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)

	after := readSnapshot3168(t, db, f.localID)

	reason := ""
	if data, ok := forbidden.body["data"].(map[string]interface{}); ok {
		if v, ok := data["reason"].(string); ok {
			reason = v
		}
	}

	tok3168(t, "HTTP", forbidden.status)
	tok3168(t, "CODE", forbidden.code)
	tok3168(t, "REASON", flag3168(reason == "iam_forbidden"))
	raw3168(t, "REASON_RAW", reason)
	tok3168(t, "404_CODE", notFound.code)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "AUDIT_IAM_FORBIDDEN", auditForbidden)
	// IAM 侧「生效写」次数：403/404 被拒绝时状态未变更，必须为 0。
	tok3168(t, "IAM_WRITES", applied)

	ok := forbidden.status == http.StatusConflict && forbidden.code == 40924 && reason == "iam_forbidden" &&
		notFound.code == 40924 && before.equals(after) && auditForbidden == 1 && applied == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R9 403/404 must be 409/40924 with zero local change: %s | %s",
		forbidden.raw, notFound.raw)
}

// failUserUpdate3168 is the package-level switch consumed by the injected GORM
// callback in R11 (only the target user's update fails).
var failUserUpdate3168 atomic.Value

const failUserUpdateCallback3168 = "test:fail_user_update_3168"

// TestAccountCancelLocalWriteFailure3168 is R11: a failing local write must not
// answer 200. GORM's Before-Update callback injects the error, the transaction
// rolls back, and the failure is audited OUTSIDE the transaction.
func TestAccountCancelLocalWriteFailure3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)

	failUserUpdate3168.Store(f.localID)
	require.NoError(t, db.Callback().Update().Before("gorm:update").
		Register(failUserUpdateCallback3168, func(tx *gorm.DB) {
			target, _ := failUserUpdate3168.Load().(string)
			if target == "" || tx.Statement == nil || tx.Statement.Schema == nil {
				return
			}
			if tx.Statement.Schema.Name != "User" {
				return
			}
			// Only the soft-delete of the fixture row is rejected.
			if v, ok := tx.Statement.Dest.(map[string]interface{}); ok {
				if _, isSoftDelete := v["deleted_at"]; !isSoftDelete {
					return
				}
			} else {
				return
			}
			_ = tx.AddError(errors.New("injected users update failure (R11)"))
		}))
	t.Cleanup(func() {
		failUserUpdate3168.Store("")
		_ = db.Callback().Update().Remove(failUserUpdateCallback3168)
	})

	iam := newFakeCancelIAM3168()
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)

	var user models.User
	require.NoError(t, db.Where("id = ?", f.localID).First(&user).Error)

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "LOCAL_ROWS_LIVE", flag3168(user.DeletedAt == nil && user.Status == "active"))
	tok3168(t, "AUDIT_LOCAL_WRITE_FAILED", countAudit3168(t, db, f.localID, auditActionSelfCancelWriteFailed))

	ok := resp.status == http.StatusInternalServerError && resp.code == 50000 &&
		user.DeletedAt == nil && user.Status == "active" &&
		countAudit3168(t, db, f.localID, auditActionSelfCancelWriteFailed) == 1 &&
		countAudit3168(t, db, f.localID, auditActionSelfCancel) == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R11 must answer 500/50000 and keep the local row live: %s", resp.raw)
}

// newReregisterStub3168 serves the IAM endpoints used by CreateOrGetUser: a
// client token, the paged account list, and account creation.
type reregisterStub3168 struct {
	mu      sync.Mutex
	created int
}

func newReregisterStub3168(t *testing.T) (*reregisterStub3168, string) {
	t.Helper()
	stub := &reregisterStub3168{}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "stub-token", "expires_in": 3600, "token_type": "Bearer",
		})
	})
	// A tombstoned account (status=deleted) and a live account with a different email.
	users := []services.User{
		{ID: "iam-del-3168", Name: "已注销", Username: "gone-3168", Email: "shared-3168@example.test", Status: "deleted"},
		{ID: "iam-act-3168", Name: "活跃", Username: "act-3168", Email: "act-3168@example.test", Status: "active"},
	}
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.Method {
		case http.MethodGet:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"users": users, "page": 1, "page_size": 20,
			})
		case http.MethodPost:
			stub.mu.Lock()
			stub.created++
			stub.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"user_id": "iam-new-3168", "status": "active",
			})
		default:
			w.WriteHeader(http.StatusMethodNotAllowed)
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return stub, srv.URL
}

func (s *reregisterStub3168) createdCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.created
}

// TestAccountCancelReregisterPrecondition3168 is R7: a cancelled account is never
// re-used by create-or-get, and the IAM→local sync no longer matches soft-deleted
// rows (Decision Lock D9: end-to-end re-registration belongs to beaconiam#530).
func TestAccountCancelReregisterPrecondition3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	stub, url := newReregisterStub3168(t)
	services.SetIAMInternalURLForTesting(url)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_NAMESPACE", "test-ns-3168")
	t.Setenv("IAM_SECRET", "test-secret-3168")

	// Local rows: a soft-deleted mirror of the tombstoned account and a live one.
	deletedAt := time.Now().Add(-time.Hour)
	deadLocalID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: deadLocalID, IAMSub: "iam-del-3168", TenantID: nilUUID3168, OrgID: nilUUID3168,
		Username: "gone-3168", Email: "shared-3168@example.test", Status: "deleted", Role: "USER",
		DeletedAt: &deletedAt,
	}).Error)
	liveLocalID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: liveLocalID, IAMSub: "iam-act-3168", TenantID: nilUUID3168, OrgID: nilUUID3168,
		Username: "act-3168", Email: "act-3168@example.test", Status: "active", Role: "USER",
	}).Error)

	client := services.NewIAMClient()

	// (a) Same email as the tombstone → a NEW account, never the cancelled one.
	created, err := client.CreateOrGetUser("stub-token", &services.CreateUserRequest{
		Username: "fresh-3168", Name: "新用户", Email: "shared-3168@example.test", Phone: "13900009999",
	})
	require.NoError(t, err)
	reusedDeleted := flag3168(created.UserID == "iam-del-3168")
	afterCreate := stub.createdCount()

	// (b) Same email as a live account → reused, no second creation.
	reusedResult, err := client.CreateOrGetUser("stub-token", &services.CreateUserRequest{
		Username: "act-3168", Name: "活跃", Email: "act-3168@example.test", Phone: "13900008888",
	})
	require.NoError(t, err)
	reusedActive := flag3168(reusedResult.UserID == "iam-act-3168" && reusedResult.Conflict)
	secondCreate := stub.createdCount()

	// (c) Sync lookup: the soft-deleted row must not be matched, the live row must.
	_, deadErr := findLocalUserForSync(db, "iam-unknown-3168", "shared-3168@example.test")
	syncMatchesDeleted := flag3168(!errors.Is(deadErr, gorm.ErrRecordNotFound))
	liveMatch, liveErr := findLocalUserForSync(db, "iam-act-3168", "act-3168@example.test")
	syncMatchesActive := flag3168(liveErr == nil && liveMatch != nil && liveMatch.ID == liveLocalID)

	tok3168(t, "REUSED_DELETED", reusedDeleted)
	tok3168(t, "REUSED_ACTIVE", reusedActive)
	tok3168(t, "SYNC_MATCHES_DELETED", syncMatchesDeleted)
	tok3168(t, "SYNC_MATCHES_ACTIVE", syncMatchesActive)

	ok := reusedDeleted == 0 && reusedActive == 1 && afterCreate == 1 && secondCreate == 1 &&
		syncMatchesDeleted == 0 && syncMatchesActive == 1
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R7 must never reuse a cancelled account nor revive a soft-deleted row")
	assert.True(t, strings.HasPrefix(created.UserID, "iam-new"), "R7 fresh account id, got %q", created.UserID)
}
