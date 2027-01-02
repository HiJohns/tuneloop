package handlers

// #2880 (S4 of #2863): the hand-written `c.ShouldBindJSON` branches in the
// order / transit / asset-misc family now all exit through `bindmsg` with
// business code 40002 (#2769 exit 口径, #2877 gate).
//
// The 21 sites fall into three shapes (§0 of the Accepted Plan, rev 2):
//   - 17 pure binding failures                       → 400 + 40002 + bindmsg
//   - 2 mixed (`err != nil || <business cond>`)      → split into two branches
//   - 2 optional bodies (`_ = c.ShouldBindJSON`)     → io.EOF = absent body,
//                                                      every other error = 40002
//
// Three contract tests pin the three shapes:
//   - TestBindMigration2880_BindFailure     19 subtests (17 pure + 2 mixed bind side)
//   - TestBindMigration2880_BusinessBranch   5 subtests (2 mixed business side + 3 pure business)
//   - TestBindMigration2880_OptionalBody     2 sites × 2 variants (empty body / bad JSON)
//
// Every binding case returns before touching the database, so only the two
// handlers that resolve the local user before binding (invoice, pending order)
// need a fixture row.

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// bind2880SyntaxBody is malformed JSON: a raw control character inside a
// string literal. `encoding/json` reports it as *json.SyntaxError, which
// bindmsg renders as SyntaxMessage without ever naming a field.
const bind2880SyntaxBody = "{\"probe\":\"\x17\"}"

// bind2880RawPhrases are fragments of Go decoder / validator wording that must
// never reach the user.
var bind2880RawPhrases = []string{
	"invalid character",
	"invalid request",
	"cannot unmarshal",
	"unexpected end of JSON",
	"field validation",
	"json:",
	"eof",
}

func bind2880LeaksRawPhrase(msg string) (string, bool) {
	lower := strings.ToLower(msg)
	for _, phrase := range bind2880RawPhrases {
		if strings.Contains(lower, phrase) {
			return phrase, true
		}
	}
	return "", false
}

func bind2880HasCJK(s string) bool {
	for _, r := range s {
		if r >= 0x4E00 && r <= 0x9FFF {
			return true
		}
	}
	return false
}

// bind2880Call mounts one handler on a fresh router with the actor's claims and
// performs a single request. `body == ""` sends no body at all (the
// optional-body shape relies on that difference).
func bind2880Call(t *testing.T, actor testutil.TestActor, method, route, path string, handler gin.HandlerFunc, body string) (int, int, string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.Handle(method, route, handler)

	var req *http.Request
	if body == "" {
		req = httptest.NewRequest(method, path, nil)
	} else {
		req = httptest.NewRequest(method, path, bytes.NewBufferString(body))
	}
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)

	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &resp)
	return rec.Code, resp.Code, resp.Message
}

// bind2880Fixture returns a seeded DB plus the actors the 21 sites need.
func bind2880Fixture(t *testing.T) (customer, admin testutil.TestActor) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	iamSub := uuid.New().String()

	require.NoError(t, db.Create(&models.User{
		ID:       userID,
		TenantID: tenantID,
		OrgID:    tenantID,
		IAMSub:   iamSub,
		Name:     "bind2880",
		Status:   "active",
	}).Error)

	return testutil.TestActor{TenantID: tenantID, UserID: iamSub, Role: "USER"},
		testutil.MakeSiteAdmin(tenantID, tenantID, uuid.New().String())
}

// ---------------------------------------------------------------------------
// R1 — 19 binding branches
// ---------------------------------------------------------------------------

type bind2880BindCase struct {
	key    string
	name   string
	method string
	route  string
	path   string
	body   string
	field  string // Go struct field name; "" when the failure is a syntax error
	suffix string // bindmsg tag suffix used with `field`
	actor  func(customer, admin testutil.TestActor) testutil.TestActor
	handle gin.HandlerFunc
}

func (c bind2880BindCase) want() string {
	if c.field == "" {
		return bindmsg.SyntaxMessage
	}
	return "参数不合法：" + bindmsg.FieldLabel(c.field) + c.suffix
}

func bind2880UseCustomer(customer, _ testutil.TestActor) testutil.TestActor { return customer }
func bind2880UseAdmin(_, admin testutil.TestActor) testutil.TestActor       { return admin }

func bind2880BindCases() []bind2880BindCase {
	outbound := &OutboundHandler{}
	loss := &InstrumentLossHandler{}
	invoice := &InvoiceHandler{}
	merchantInvoice := &MerchantInvoiceHandler{}
	labels := &LabelHandler{}
	confirmation := &ConfirmationSessionHandler{}
	faceReview := &FaceReviewHandler{}
	siteAdmin := bind2880UseAdmin
	customer := bind2880UseCustomer

	return []bind2880BindCase{
		// transit_site_admin.go (3)
		{key: "TRANSIT_SITE_CREATE", name: "transit_site_admin.CreateAdminTransitSite", method: http.MethodPost, route: "/admin/transit-sites", path: "/admin/transit-sites", body: `{}`, field: "Name", suffix: "不能为空", actor: siteAdmin, handle: CreateAdminTransitSite},
		{key: "TRANSIT_SITE_UPDATE", name: "transit_site_admin.UpdateAdminTransitSite", method: http.MethodPut, route: "/admin/transit-sites/:id", path: "/admin/transit-sites/" + uuid.New().String(), body: `{"name":123}`, field: "name", suffix: "类型不正确", actor: siteAdmin, handle: UpdateAdminTransitSite},
		{key: "TRANSIT_MEMBER_ROLE", name: "transit_site_admin.UpdateTransitSiteMemberRole", method: http.MethodPut, route: "/admin/transit-sites/:id/members/:user_id", path: "/admin/transit-sites/" + uuid.New().String() + "/members/" + uuid.New().String(), body: `{}`, field: "Role", suffix: "不能为空", actor: siteAdmin, handle: UpdateTransitSiteMemberRole},

		// transit_route.go (1)
		{key: "TRANSIT_ROUTE", name: "transit_route.CreateTransitRoute", method: http.MethodPost, route: "/transit-routes", path: "/transit-routes", body: `{}`, field: "ControlledSiteID", suffix: "不能为空", actor: siteAdmin, handle: CreateTransitRoute},

		// outbound.go (1) — the payload carries no validator tags, so the only
		// reachable binding failure is malformed JSON.
		{key: "OUTBOUND", name: "outbound.ConfirmOutbound", method: http.MethodPost, route: "/orders/:id/outbound-confirm", path: "/orders/" + uuid.New().String() + "/outbound-confirm", body: bind2880SyntaxBody, actor: siteAdmin, handle: outbound.ConfirmOutbound},

		// pending_order.go (1, mixed bind side)
		{key: "PENDING_ORDER", name: "pending_order.CreatePendingOrder", method: http.MethodPost, route: "/user/pending-orders", path: "/user/pending-orders", body: bind2880SyntaxBody, actor: customer, handle: CreatePendingOrder},

		// forwarding_session.go (1 of 3 — the two optional bodies are in R3)
		{key: "FORWARDING_LAST_MILE", name: "forwarding_session.LastMileForwardingSession", method: http.MethodPut, route: "/forwarding/sessions/:id/last-mile", path: "/forwarding/sessions/" + uuid.New().String() + "/last-mile", body: `{}`, field: "TrackingCompany", suffix: "不能为空", actor: siteAdmin, handle: LastMileForwardingSession},

		// invoice.go / merchant_invoice.go (2)
		{key: "INVOICE_SUBMIT", name: "invoice.Submit", method: http.MethodPost, route: "/user/invoices", path: "/user/invoices", body: `{}`, field: "Groups", suffix: "不能为空", actor: customer, handle: invoice.Submit},
		{key: "MERCHANT_INVOICE_REPLY", name: "merchant_invoice.Reply", method: http.MethodPost, route: "/merchant/invoices/:id/reply", path: "/merchant/invoices/" + uuid.New().String() + "/reply", body: bind2880SyntaxBody, actor: siteAdmin, handle: merchantInvoice.Reply},

		// quote.go / warning.go (2)
		{key: "QUOTE", name: "quote.SubmitQuote", method: http.MethodPost, route: "/repair-requests/:id/quotes", path: "/repair-requests/" + uuid.New().String() + "/quotes", body: bind2880SyntaxBody, actor: siteAdmin, handle: SubmitQuote},
		// warning.CreateWarning is mixed: the bind side must win for broken JSON.
		{key: "WARNING", name: "warning.CreateWarning", method: http.MethodPost, route: "/warnings", path: "/warnings", body: bind2880SyntaxBody, actor: siteAdmin, handle: CreateWarning},

		// instrument_loss.go (2)
		{key: "LOSS_REGISTER", name: "instrument_loss.Register", method: http.MethodPost, route: "/instruments/:id/lost", path: "/instruments/" + uuid.New().String() + "/lost", body: `{}`, field: "Description", suffix: "不能为空", actor: siteAdmin, handle: loss.Register},
		{key: "LOSS_RESTORE", name: "instrument_loss.Restore", method: http.MethodPost, route: "/instruments/:id/restore", path: "/instruments/" + uuid.New().String() + "/restore", body: bind2880SyntaxBody, actor: siteAdmin, handle: loss.Restore},

		// instrument_media.go (1)
		{key: "MEDIA_DISPLAY", name: "instrument_media.SetMediaDisplay", method: http.MethodPut, route: "/instruments/:id/media/display", path: "/instruments/" + uuid.New().String() + "/media/display", body: bind2880SyntaxBody, actor: siteAdmin, handle: SetMediaDisplay},

		// label.go (2)
		{key: "LABEL_CREATE", name: "label.CreateLabel", method: http.MethodPost, route: "/labels", path: "/labels", body: `{}`, field: "Name", suffix: "不能为空", actor: siteAdmin, handle: labels.CreateLabel},
		{key: "LABEL_MERGE", name: "label.MergeLabels", method: http.MethodPost, route: "/labels/merge", path: "/labels/merge", body: `{}`, field: "SourceLabelIDs", suffix: "不能为空", actor: siteAdmin, handle: labels.MergeLabels},

		// audit_log.go (1)
		{key: "AUDIT_EXPORT", name: "audit_log.ExportAuditLogs", method: http.MethodPost, route: "/admin/audit-logs/export", path: "/admin/audit-logs/export", body: bind2880SyntaxBody, actor: siteAdmin, handle: ExportAuditLogs},

		// confirmation_session.go (1)
		{key: "CONFIRM_REJECT", name: "confirmation_session.Reject", method: http.MethodPost, route: "/confirmation-sessions/:id/reject", path: "/confirmation-sessions/" + uuid.New().String() + "/reject", body: `{}`, field: "Token", suffix: "不能为空", actor: siteAdmin, handle: confirmation.Reject},

		// face_review.go (1)
		{key: "FACE_REVIEW", name: "face_review.Review", method: http.MethodPost, route: "/admin/face-review/:batchId", path: "/admin/face-review/" + uuid.New().String(), body: `{"session_token":123}`, field: "SessionToken", suffix: "类型不正确", actor: siteAdmin, handle: faceReview.Review},
	}
}

func TestBindMigration2880_BindFailure(t *testing.T) {
	customer, admin := bind2880Fixture(t)

	cases := bind2880BindCases()
	require.Len(t, cases, 19, "17 pure binding sites + 2 mixed binding sides (#2880 §0)")

	total, got400, got40002, fromBindmsg, errLeak, cjk, failed := 0, 0, 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			status, code, message := bind2880Call(t, tc.actor(customer, admin), tc.method, tc.route, tc.path, tc.handle, tc.body)

			ok := true
			if status != http.StatusBadRequest {
				t.Errorf("%s: HTTP %d, want 400 (message=%q)", tc.name, status, message)
				ok = false
			} else {
				got400++
			}
			if code != 40002 {
				t.Errorf("%s: code %d, want 40002", tc.name, code)
				ok = false
			} else {
				got40002++
			}
			want := tc.want()
			if message == want {
				fromBindmsg++
			} else {
				t.Errorf("%s: message = %q, want %q", tc.name, message, want)
				ok = false
			}
			if phrase, leaked := bind2880LeaksRawPhrase(message); leaked {
				t.Errorf("%s: message leaks raw phrase %q: %q", tc.name, phrase, message)
				errLeak++
				ok = false
			}
			if bind2880HasCJK(message) {
				cjk++
			} else {
				t.Errorf("%s: message has no Chinese text: %q", tc.name, message)
				ok = false
			}
			if !ok {
				failed++
			}
		})
	}

	t.Logf("BIND_CASES=%d", total)
	t.Logf("BIND_400=%d", got400)
	t.Logf("BIND_40002=%d", got40002)
	t.Logf("BIND_MSG_FROM_BINDMSG=%d", fromBindmsg)
	t.Logf("BIND_ERRTEXT_LEAK=%d", errLeak)
	t.Logf("BIND_CJK=%d", cjk)
	t.Logf("BIND_SUBTESTS_FAIL=%d", failed)
}

// ---------------------------------------------------------------------------
// R2 — 5 business branches keep their pre-migration code + verbatim wording
// ---------------------------------------------------------------------------

type bind2880BizCase struct {
	key      string
	name     string
	method   string
	route    string
	path     string
	body     string
	wantCode int
	wantMsg  string
	actor    func(customer, admin testutil.TestActor) testutil.TestActor
	handle   gin.HandlerFunc
}

func bind2880BusinessCases() []bind2880BizCase {
	faceReview := &FaceReviewHandler{}
	siteAdmin := bind2880UseAdmin
	customer := bind2880UseCustomer

	return []bind2880BizCase{
		// mixed: payload missing (#6)
		{key: "PENDING_PAYLOAD", name: "pending_order.CreatePendingOrder", method: http.MethodPost, route: "/user/pending-orders", path: "/user/pending-orders", body: `{}`, wantCode: 40002, wantMsg: "请提供待处理订单数据", actor: customer, handle: CreatePendingOrder},
		// mixed: reason missing (#13), code AND wording stay verbatim (#2639 gate, D9)
		{key: "WARNING_REASON", name: "warning.CreateWarning", method: http.MethodPost, route: "/warnings", path: "/warnings", body: `{}`, wantCode: 40001, wantMsg: "请求参数有误，请填写预警原因", actor: siteAdmin, handle: CreateWarning},
		// pure business (#2): blank address, code AND wording stay verbatim
		{key: "TRANSIT_ADDRESS", name: "transit_site_admin.UpdateAdminTransitSite", method: http.MethodPut, route: "/admin/transit-sites/:id", path: "/admin/transit-sites/" + uuid.New().String(), body: `{"address":""}`, wantCode: 40001, wantMsg: "address/phone 不可为空", actor: siteAdmin, handle: UpdateAdminTransitSite},
		// pure business (#16): batch_id missing, code AND wording stay verbatim
		{key: "MEDIA_BATCH", name: "instrument_media.SetMediaDisplay", method: http.MethodPut, route: "/instruments/:id/media/display", path: "/instruments/" + uuid.New().String() + "/media/display", body: `{}`, wantCode: 40003, wantMsg: "batch_id is required", actor: siteAdmin, handle: SetMediaDisplay},
		// pure business (#21): reject without reason, code AND wording stay verbatim
		// #3547: reason 必填仅适用于 reject_code=other（标准 4 类 reason 选填）。
		{key: "FACE_REJECT_REASON", name: "face_review.Review", method: http.MethodPost, route: "/admin/face-review/:batchId", path: "/admin/face-review/" + uuid.New().String(), body: `{"session_token":"dummy","primary":{"decision":"rejected","reject_code":"other"}}`, wantCode: 40002, wantMsg: "reason is required for reject", actor: siteAdmin, handle: faceReview.Review},
	}
}

func TestBindMigration2880_BusinessBranch(t *testing.T) {
	customer, admin := bind2880Fixture(t)

	cases := bind2880BusinessCases()
	require.Len(t, cases, 5, "2 mixed business sides + 3 pure business branches (#2880 §0)")

	total, baselineCode, kept40001, kept40003, bindmsgPrefix, exactMsg, failed := 0, 0, 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			status, code, message := bind2880Call(t, tc.actor(customer, admin), tc.method, tc.route, tc.path, tc.handle, tc.body)

			ok := true
			if status != http.StatusBadRequest {
				t.Errorf("%s: HTTP %d, want 400 (message=%q)", tc.name, status, message)
				ok = false
			}
			if code != tc.wantCode {
				t.Errorf("%s: code %d, want baseline %d", tc.name, code, tc.wantCode)
				ok = false
			} else {
				baselineCode++
				switch code {
				case 40001:
					kept40001++
				case 40003:
					kept40003++
				}
			}
			if message != tc.wantMsg {
				t.Errorf("%s: message = %q, want %q", tc.name, message, tc.wantMsg)
				ok = false
			} else {
				// D9: business-branch wording is frozen verbatim (some of it is
				// pre-existing English, e.g. `batch_id is required`).
				exactMsg++
			}
			if strings.HasPrefix(message, "参数不合法：") {
				t.Errorf("%s: business branch must not use the bindmsg exit: %q", tc.name, message)
				bindmsgPrefix++
				ok = false
			}
			if !ok {
				failed++
			}
		})
	}

	t.Logf("BIZ_CASES=%d", total)
	t.Logf("BIZ_BASELINE_CODE=%d", baselineCode)
	t.Logf("BIZ_40001_KEPT=%d", kept40001)
	t.Logf("BIZ_40003_KEPT=%d", kept40003)
	t.Logf("BIZ_BINDMSG_PREFIX=%d", bindmsgPrefix)
	t.Logf("BIZ_EXACT_MSG=%d", exactMsg)
	t.Logf("BIZ_SUBTESTS_FAIL=%d", failed)
}

// ---------------------------------------------------------------------------
// R3 — 2 optional bodies: io.EOF keeps the default, everything else is 40002
// ---------------------------------------------------------------------------

type bind2880OptCase struct {
	key    string
	name   string
	method string
	route  string
	path   string
	handle gin.HandlerFunc
}

func bind2880OptionalBodyCases() []bind2880OptCase {
	return []bind2880OptCase{
		{key: "OPT_SHIP", name: "forwarding_session.ShipForwardingSession", method: http.MethodPut, route: "/forwarding/sessions/:id/ship", path: "/forwarding/sessions/" + uuid.New().String() + "/ship", handle: ShipForwardingSession},
		{key: "OPT_RECEIVE", name: "forwarding_session.ReceiveForwardingSession", method: http.MethodPut, route: "/forwarding/sessions/:id/receive", path: "/forwarding/sessions/" + uuid.New().String() + "/receive", handle: ReceiveForwardingSession},
	}
}

func TestBindMigration2880_OptionalBody(t *testing.T) {
	_, admin := bind2880Fixture(t)

	cases := bind2880OptionalBodyCases()
	require.Len(t, cases, 2, "#2880 §0: ship / receive accept an absent body")

	total, eofDefault, badJSON40002, kept40400, failed := 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			// Variant 1: no body at all → io.EOF → the pre-existing default
			// semantics run (the session lookup answers 40400).
			total++
			status, code, message := bind2880Call(t, admin, tc.method, tc.route, tc.path, tc.handle, "")
			if code == 40400 {
				eofDefault++
				kept40400++
			} else {
				t.Errorf("%s/empty: code %d (HTTP %d, message=%q), want default path 40400", tc.name, code, status, message)
				failed++
			}

			// Variant 2: broken JSON → no longer swallowed.
			total++
			status, code, message = bind2880Call(t, admin, tc.method, tc.route, tc.path, tc.handle, bind2880SyntaxBody)
			ok := true
			if status != http.StatusBadRequest {
				t.Errorf("%s/bad-json: HTTP %d, want 400 (message=%q)", tc.name, status, message)
				ok = false
			}
			if code != 40002 {
				t.Errorf("%s/bad-json: code %d, want 40002", tc.name, code)
				ok = false
			} else {
				badJSON40002++
			}
			if message != bindmsg.SyntaxMessage {
				t.Errorf("%s/bad-json: message = %q, want %q", tc.name, message, bindmsg.SyntaxMessage)
				ok = false
			}
			if !ok {
				failed++
			}
		})
	}

	t.Logf("OPT_CASES=%d", len(cases))
	t.Logf("OPT_VARIANTS=%d", total)
	t.Logf("OPT_EOF_DEFAULT=%d", eofDefault)
	t.Logf("OPT_BAD_JSON_40002=%d", badJSON40002)
	t.Logf("OPT_40400_KEPT=%d", kept40400)
	t.Logf("OPT_SUBTESTS_FAIL=%d", failed)
}
