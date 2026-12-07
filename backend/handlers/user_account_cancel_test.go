package handlers

// #3168 — 顾客自助注销（S1 服务端）回归夹具。
//
// 每个用例都走**真实生产路由** `POST /api/user/account/cancel`
// + `testfixtures.SetupTestDB` 一次性测试库 + 可注入 `AccountCancelIAM`
// 假实现（调用序列可断言）。R7 复用真实 `services.IAMClient` 打桩 HTTP
// IAM，验证「不再复用已删账户 / 同步不复活软删行」。
//
// 每个观测值先用 `#3168 NAME=<int>` 输出（证据 runner 抓取），再 require；
// 这样修前红样也能产出旧行为 token。

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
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

// flag3168 renders a boolean observation as the 0/1 the contract expects.
func flag3168(v bool) int {
	if v {
		return 1
	}
	return 0
}

// fakeCancelIAM3168 is the injectable AccountCancelIAM double. It records the
// write-call sequence so the "IAM terminal state first, cleanup second" order
// (Decision Lock D3) is machine-checkable.
type fakeCancelIAM3168 struct {
	mu sync.Mutex

	openid     string
	resolveErr error
	verifyErr  error
	updateErr  error
	deleteErr  error

	calls       []string
	lastUpdate  *services.UpdateUserRequest
	deleteCalls int
	verifiedIDs []string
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
	f.verifiedIDs = append(f.verifiedIDs, identifier)
	return f.verifyErr
}

func (f *fakeCancelIAM3168) UpdateUser(userID string, req *services.UpdateUserRequest) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, "UpdateUser")
	cp := *req
	f.lastUpdate = &cp
	return f.updateErr
}

func (f *fakeCancelIAM3168) DeleteUser(userID string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, "DeleteUser")
	f.deleteCalls++
	return f.deleteErr
}

func (f *fakeCancelIAM3168) writeCalls() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	n := 0
	for _, c := range f.calls {
		if c == "UpdateUser" || c == "DeleteUser" {
			n++
		}
	}
	return n
}

func (f *fakeCancelIAM3168) callSequence() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string{}, f.calls...)
}

func (f *fakeCancelIAM3168) updateRequest() *services.UpdateUserRequest {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.lastUpdate
}

type cancelResponse3168 struct {
	status int
	code   int
	body   map[string]interface{}
	raw    string
}

func (r cancelResponse3168) dataString(t *testing.T, key string) string {
	t.Helper()
	data, ok := r.body["data"].(map[string]interface{})
	require.True(t, ok, "response has no data object: %s", r.raw)
	v, ok := data[key].(string)
	require.True(t, ok, "response data.%s is not a string: %s", key, r.raw)
	return v
}

func (r cancelResponse3168) dataInt(t *testing.T, key string) int {
	t.Helper()
	data, ok := r.body["data"].(map[string]interface{})
	require.True(t, ok, "response has no data object: %s", r.raw)
	v, ok := data[key].(float64)
	require.True(t, ok, "response data.%s is not a number: %s", key, r.raw)
	return int(v)
}

func (r cancelResponse3168) dataBool(t *testing.T, key string) bool {
	t.Helper()
	data, ok := r.body["data"].(map[string]interface{})
	require.True(t, ok, "response has no data object: %s", r.raw)
	v, ok := data[key].(bool)
	require.True(t, ok, "response data.%s is not a bool: %s", key, r.raw)
	return v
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

// snapshot3168 captures the local write state used by the "zero change" rows.
type snapshot3168 struct {
	deleted      bool
	status       string
	pendingFaces int
	auditRows    int
	userRows     int
}

func readSnapshot3168(t *testing.T, db *gorm.DB, localID string) snapshot3168 {
	t.Helper()
	var user models.User
	require.NoError(t, db.Where("id = ?", localID).First(&user).Error)
	var pending int64
	require.NoError(t, db.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", localID, "pending").Count(&pending).Error)
	var audits int64
	require.NoError(t, db.Model(&models.AuditLog{}).Where("user_id = ?", localID).Count(&audits).Error)
	var rows int64
	require.NoError(t, db.Model(&models.User{}).Where("deleted_at IS NULL").Count(&rows).Error)
	return snapshot3168{
		deleted:      user.DeletedAt != nil,
		status:       user.Status,
		pendingFaces: int(pending),
		auditRows:    int(audits),
		userRows:     int(rows),
	}
}

func (s snapshot3168) equals(o snapshot3168) bool {
	return s.deleted == o.deleted && s.status == o.status &&
		s.pendingFaces == o.pendingFaces && s.auditRows == o.auditRows && s.userRows == o.userRows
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

// TestAccountCancelSuccess3168 is R1: the happy path deletes locally, terminates
// the IAM account, unbinds WeChat, invalidates pending face batches and audits.
func TestAccountCancelSuccess3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	pendingID, approvedID := seedPendingFaceBatches3168(t, db, f.localID)

	iam := &fakeCancelIAM3168{openid: ""}
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)

	var user models.User
	require.NoError(t, db.Where("id = ?", f.localID).First(&user).Error)
	var pendingBatch, approvedBatch models.FaceCaptureBatch
	require.NoError(t, db.Where("id = ?", pendingID).First(&pendingBatch).Error)
	require.NoError(t, db.Where("id = ?", approvedID).First(&approvedBatch).Error)

	calls := iam.callSequence()
	updateReq := iam.updateRequest()

	unbound := updateReq != nil && updateReq.WxOpenid != nil && *updateReq.WxOpenid == "" && updateReq.Status == "deleted"
	rejectReasonOK := pendingBatch.RejectReason != nil && *pendingBatch.RejectReason == "账号已注销"

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "LOCAL_DELETED", flag3168(user.DeletedAt != nil))
	tok3168(t, "LOCAL_STATUS_DELETED", flag3168(user.Status == "deleted"))
	tok3168(t, "FACE_PENDING_REJECTED", flag3168(pendingBatch.Status == "rejected"))
	tok3168(t, "FACE_REJECT_REASON", flag3168(rejectReasonOK))
	tok3168(t, "FACE_APPROVED_UNTOUCHED", flag3168(approvedBatch.Status == "approved" && approvedBatch.RejectReason == nil))
	tok3168(t, "AUDIT_SELF_CANCEL", countAudit3168(t, db, f.localID, auditActionSelfCancel))
	tok3168(t, "IAM_UPDATE_FIRST", flag3168(len(calls) == 2 && calls[0] == "UpdateUser"))
	tok3168(t, "IAM_DELETE_SECOND", flag3168(len(calls) == 2 && calls[1] == "DeleteUser"))
	tok3168(t, "IAM_UNBIND", flag3168(unbound))
	tok3168(t, "IAM_CLEANUP_DONE", flag3168(resp.dataString(t, "iam_cleanup") == accountCancelIAMCleanupDone))

	okResp := resp.status == http.StatusOK && resp.code == 20000
	okLocal := user.DeletedAt != nil && user.Status == "deleted"
	okFaces := pendingBatch.Status == "rejected" && rejectReasonOK && approvedBatch.Status == "approved"
	okAudit := countAudit3168(t, db, f.localID, auditActionSelfCancel) == 1
	okIAM := len(calls) == 2 && calls[0] == "UpdateUser" && calls[1] == "DeleteUser" && unbound
	okResp2 := resp.dataString(t, "iam_cleanup") == accountCancelIAMCleanupDone &&
		resp.dataInt(t, "face_batches_rejected") == 1 && resp.dataString(t, "user_id") == f.localID
	tok3168(t, "OK", flag3168(okResp && okLocal && okFaces && okAudit && okIAM && okResp2))

	require.True(t, okResp, "R1 must answer 200/20000: %s", resp.raw)
	require.True(t, okLocal, "R1 local row must be soft-deleted with terminal status")
	require.True(t, okFaces, "R1 must invalidate pending face batches only")
	require.True(t, okAudit, "R1 must write exactly one SELF_CANCEL audit row")
	require.True(t, okIAM, "R1 must set status=deleted + empty wx_openid before deleting")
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
	iam := &fakeCancelIAM3168{}
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)
	after := readSnapshot3168(t, db, f.localID)

	count := 0
	if data, ok := resp.body["data"].(map[string]interface{}); ok {
		if v, ok := data["count"].(float64); ok {
			count = int(v)
		}
	}

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "COUNT", count)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "AUDIT_ROWS", countAudit3168(t, db, f.localID, auditActionSelfCancel))
	tok3168(t, "IAM_WRITES", iam.writeCalls())

	ok := resp.status == http.StatusConflict && resp.code == 40921 && count == 2 &&
		before.equals(after) && countAudit3168(t, db, f.localID, auditActionSelfCancel) == 0 &&
		iam.writeCalls() == 0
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
	iam := &fakeCancelIAM3168{}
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

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "COUNT", count)
	tok3168(t, "SHORTFALL_ITEM", shortfallItems)
	tok3168(t, "REFUND_ITEM", refundItems)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "IAM_WRITES", iam.writeCalls())

	ok := resp.status == http.StatusConflict && resp.code == 40922 && count == 2 &&
		shortfallItems == 1 && refundItems == 1 && before.equals(after) && iam.writeCalls() == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R3 must block with 409/40922 count=2 covering both sources: %s", resp.raw)
}

// TestAccountCancelConfirmAndPassword3168 is R4: the four confirmation failures
// (40002 ×3, 40923 ×1) all stop before any write.
func TestAccountCancelConfirmAndPassword3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)
	before := readSnapshot3168(t, db, f.localID)

	iam := &fakeCancelIAM3168{}
	missing := cancel3168(t, iam, customerActor3168(f), `{}`)
	mismatch := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销"}`)
	noPassword := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号"}`)

	iam.verifyErr = errAccountCancelBadPassword
	wrongPassword := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"wrong"}`)

	after := readSnapshot3168(t, db, f.localID)

	tok3168(t, "CONFIRM_MISSING_HTTP", missing.status)
	tok3168(t, "CONFIRM_MISSING_CODE", missing.code)
	tok3168(t, "CONFIRM_MISMATCH_HTTP", mismatch.status)
	tok3168(t, "CONFIRM_MISMATCH_CODE", mismatch.code)
	tok3168(t, "PASSWORD_REQUIRED_HTTP", noPassword.status)
	tok3168(t, "PASSWORD_REQUIRED_CODE", noPassword.code)
	tok3168(t, "WRONG_PASSWORD_HTTP", wrongPassword.status)
	tok3168(t, "WRONG_PASSWORD_CODE", wrongPassword.code)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	tok3168(t, "IAM_WRITES", iam.writeCalls())

	ok := missing.status == http.StatusBadRequest && missing.code == 40002 &&
		mismatch.status == http.StatusBadRequest && mismatch.code == 40002 &&
		noPassword.status == http.StatusBadRequest && noPassword.code == 40002 &&
		wrongPassword.status == http.StatusConflict && wrongPassword.code == 40923 &&
		before.equals(after) && iam.writeCalls() == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R4 all four negatives must be 4xx with zero writes: %s | %s | %s | %s",
		missing.raw, mismatch.raw, noPassword.raw, wrongPassword.raw)
}

// TestAccountCancelWxBoundNoPassword3168 is R5: a WeChat binding is itself the
// credential, so no password is required (and the audit says so).
func TestAccountCancelWxBoundNoPassword3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")

	iam := &fakeCancelIAM3168{openid: "wx-openid-3168"}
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
	updateReq := iam.updateRequest()
	unbound := updateReq != nil && updateReq.WxOpenid != nil && *updateReq.WxOpenid == ""

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "WX_UNBOUND", flag3168(resp.status == http.StatusOK && resp.dataBool(t, "wx_unbound")))
	tok3168(t, "AUDIT_HAS_CREDENTIAL", flag3168(hasCredential))
	tok3168(t, "IAM_UNBIND", flag3168(unbound))

	ok := resp.status == http.StatusOK && resp.code == 20000 && resp.dataBool(t, "wx_unbound") &&
		!hasCredential && unbound
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R5 must accept a wx-bound account without a password: %s", resp.raw)
}

// TestAccountCancelIAMTerminalFailure3168 is R8: a failed IAM terminal write is
// 502/50000 with zero local changes and no cleanup call.
func TestAccountCancelIAMTerminalFailure3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")
	seedPendingFaceBatches3168(t, db, f.localID)
	before := readSnapshot3168(t, db, f.localID)

	iam := &fakeCancelIAM3168{updateErr: errors.New("iam 500")}
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)
	after := readSnapshot3168(t, db, f.localID)

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "LOCAL_UNCHANGED", flag3168(before.equals(after)))
	writes := (after.auditRows - before.auditRows) + (after.pendingFaces - before.pendingFaces)
	if after.deleted != before.deleted {
		writes++
	}
	if after.status != before.status {
		writes++
	}
	tok3168(t, "LOCAL_WRITES", writes)
	tok3168(t, "IAM_DELETE_CALLS", iam.deleteCalls)

	ok := resp.status == http.StatusBadGateway && resp.code == 50000 && before.equals(after) &&
		after.auditRows == 0 && iam.deleteCalls == 0
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R8 must fail closed with 502/50000 and zero local writes: %s", resp.raw)
}

// TestAccountCancelIAMCleanupFailure3168 is R9: a failed IAM cleanup is never
// silent — it is audited and reported as iam_cleanup=pending while the local row
// stays cancelled.
func TestAccountCancelIAMCleanupFailure3168(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	f := seedUser3168(t, "active")

	iam := &fakeCancelIAM3168{deleteErr: errors.New("iam 500")}
	resp := cancel3168(t, iam, customerActor3168(f), `{"confirm_text":"注销账号","password":"s3cret"}`)

	var user models.User
	require.NoError(t, db.Where("id = ?", f.localID).First(&user).Error)

	tok3168(t, "HTTP", resp.status)
	tok3168(t, "CODE", resp.code)
	tok3168(t, "CLEANUP_PENDING", flag3168(resp.dataString(t, "iam_cleanup") == accountCancelIAMCleanupPending))
	tok3168(t, "AUDIT_SELF_CANCEL", countAudit3168(t, db, f.localID, auditActionSelfCancel))
	tok3168(t, "AUDIT_CLEANUP_FAILED", countAudit3168(t, db, f.localID, auditActionSelfCancelCleanupFailed))
	tok3168(t, "LOCAL_DELETED", flag3168(user.DeletedAt != nil))

	ok := resp.status == http.StatusOK && resp.code == 20000 &&
		resp.dataString(t, "iam_cleanup") == accountCancelIAMCleanupPending &&
		countAudit3168(t, db, f.localID, auditActionSelfCancel) == 1 &&
		countAudit3168(t, db, f.localID, auditActionSelfCancelCleanupFailed) == 1 &&
		user.DeletedAt != nil
	tok3168(t, "OK", flag3168(ok))

	require.True(t, ok, "R9 must not swallow the cleanup failure: %s", resp.raw)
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
