package handlers

// #2879 (S3 of #2863): the identity / account / merchant-staff family now exits
// its binding failures through `bindmsg` with business code 40002 (#2769 exit
// 口径, #2877 gate).
//
// The 14 sites fall into three shapes (§0 of the Accepted Plan):
//   - 7 pure binding failures                       → 400 + 40002 + bindmsg
//   - 7 mixed (`err != nil || <business cond>`)     → split into two branches
//   - 1 swallowed binding (`_ = c.ShouldBindJSON`)  → io.EOF = absent body,
//                                                      every other error = 40002
//
// Contract tests:
//   - TestBindMigration2879_BindFailure            14 subtests (7 pure + 7 mixed bind side + 1 bad JSON)
//   - TestBindMigration2879_BusinessBranch          8 subtests (business side keeps its pre-migration code)
//   - TestBindMigration2879_RejectInviteOptionalBody  2 variants (absent body / bad JSON)
//
// Expected binding messages are derived from `bindmsg.FieldLabel`, never
// hardcoded: the label table is owned by #2883, so this contract must follow it
// instead of pinning ASCII strings.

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

// bind2879SyntaxBody is malformed JSON (raw control character inside a string
// literal) → *json.SyntaxError → bindmsg.SyntaxMessage.
const bind2879SyntaxBody = "{\"probe\":\"\x17\"}"

var bind2879RawPhrases = []string{
	"invalid character",
	"invalid client error payload",
	"invalid request",
	"cannot unmarshal",
	"unexpected end of JSON",
	"field validation",
	"json:",
	"eof",
}

func bind2879LeaksRawPhrase(msg string) (string, bool) {
	lower := strings.ToLower(msg)
	for _, phrase := range bind2879RawPhrases {
		if strings.Contains(lower, phrase) {
			return phrase, true
		}
	}
	return "", false
}

func bind2879HasCJK(s string) bool {
	for _, r := range s {
		if r >= 0x4E00 && r <= 0x9FFF {
			return true
		}
	}
	return false
}

type bind2879FixtureData struct {
	tenantID   string
	orgID      string
	siteID     string
	adminUser  string
	iamSub     string
	merchantID string
}

// bind2879Fixture seeds the tenant / org / site / local user the S3 handlers
// need *before* they reach the binding branch (site access check, local-user
// resolution, system-admin role).
func bind2879Fixture(t *testing.T) bind2879FixtureData {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}

	fx := bind2879FixtureData{
		tenantID:   uuid.New().String(),
		orgID:      uuid.New().String(),
		siteID:     uuid.New().String(),
		adminUser:  uuid.New().String(),
		iamSub:     uuid.New().String(),
		merchantID: uuid.New().String(),
	}

	require.NoError(t, db.Create(&models.Site{
		ID: fx.siteID, TenantID: fx.tenantID, OrgID: fx.orgID,
		Name: "S3 site", Type: "normal", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: fx.adminUser, IAMSub: fx.iamSub, TenantID: fx.tenantID, OrgID: fx.orgID,
		Role: "OWNER", Name: "S3 admin", Status: "active",
	}).Error)

	return fx
}

func (fx bind2879FixtureData) admin() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.tenantID, OrgID: fx.orgID, UserID: fx.adminUser, Role: "ADMIN"}
}

// The merchantAdmin actor is owned by #2883 (backend/handlers/bind_migration_2879_test.go);
// this branch keeps only the TestBindMigration2879_SiteAdminDoor reverse guard
// that protects the #2934 site_admin door from being removed for green tests.
func (fx bind2879FixtureData) systemAdmin() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.tenantID, OrgID: fx.orgID, UserID: fx.adminUser, Role: "NAMESPACE_ADMIN"}
}

// merchantAdmin is the caller allowed to send staff invites directly. #2934
// closed the site_admin path (`siteAdminDirectCreateDenied` answers 403/40301
// before ShouldBindJSON), and GetBusinessRole derives merchant_admin only when
// the caller's tenant and org are the same (#2687 whitelist: role OWNER/ADMIN).
// Without this actor the two SEND_STAFF_INVITE cases never reach the binding
// branch they assert on.
func (fx bind2879FixtureData) merchantAdmin() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.tenantID, OrgID: fx.tenantID, UserID: fx.adminUser, Role: "ADMIN"}
}

// userActor is the logged-in account holder (accept-invite / change-password).
func (fx bind2879FixtureData) userActor() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.tenantID, UserID: fx.iamSub, Role: "USER"}
}

func bind2879Call(t *testing.T, actor testutil.TestActor, method, route, path string, handler gin.HandlerFunc, body string) (int, int, string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.Handle(method, route, handler)

	req := httptest.NewRequest(method, path, bytes.NewBufferString(body))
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

// ---------------------------------------------------------------------------
// R1 — 14 binding branches
// ---------------------------------------------------------------------------

type bind2879BindCase struct {
	key    string
	name   string
	method string
	route  string
	path   string
	body   string
	field  string // Go struct field name; "" when the failure is a syntax error
	suffix string // bindmsg tag suffix used with `field`
	// scope is the endpoint scope the handler passes to bindmsg.MessageScoped
	// (#2883). Empty = the global 称呼 table owns the wording.
	scope  string
	actor  func(fx bind2879FixtureData) testutil.TestActor
	handle gin.HandlerFunc
}

func (c bind2879BindCase) want() string {
	if c.field == "" {
		return bindmsg.SyntaxMessage
	}
	if c.scope != "" {
		return "参数不合法：" + bindmsg.FieldLabelScoped(c.scope, c.field) + c.suffix
	}
	return "参数不合法：" + bindmsg.FieldLabel(c.field) + c.suffix
}

func bind2879BindCases() []bind2879BindCase {
	userStaff := &UserStaffHandler{}
	tech := &TechnicianProfileHandler{}
	siteIDPath := func() string { return uuid.New().String() }

	return []bind2879BindCase{
		// 2. user_change_password.go
		{key: "CHANGE_PASSWORD", name: "user_change_password.ChangePasswordSelf", method: http.MethodPost, route: "/api/user/change-password", path: "/api/user/change-password", body: `{}`, field: "NewPassword", suffix: "不能为空", actor: bind2879FixtureData.userActor, handle: ChangePasswordSelf},

		// 3. client_error.go — no validator tags, so only malformed JSON can fail
		{key: "CLIENT_ERROR", name: "client_error.ClientError", method: http.MethodPost, route: "/api/client-error", path: "/api/client-error", body: bind2879SyntaxBody, actor: bind2879FixtureData.admin, handle: ClientError},

		// 4. smtp_config.go
		{key: "SMTP_TEST", name: "smtp_config.TestSMTPConfig", method: http.MethodPost, route: "/api/admin/smtp-config/test", path: "/api/admin/smtp-config/test", body: `{}`, field: "To", suffix: "不能为空", actor: bind2879FixtureData.systemAdmin, handle: TestSMTPConfig},

		// 5. staff_invite.go — AcceptInvite
		{key: "ACCEPT_INVITE", name: "staff_invite.AcceptInvite", method: http.MethodPost, route: "/api/user/accept-invite", path: "/api/user/accept-invite", body: `{}`, field: "Code", suffix: "不能为空", scope: "staff_invite", actor: bind2879FixtureData.userActor, handle: AcceptInvite},

		// 6./7. technician_profile.go — pure binding
		{key: "TECH_CREATE", name: "technician_profile.Create", method: http.MethodPost, route: "/api/technician-profiles", path: "/api/technician-profiles", body: `{}`, field: "UserID", suffix: "不能为空", actor: bind2879FixtureData.admin, handle: tech.Create},
		{key: "TECH_UPDATE", name: "technician_profile.Update", method: http.MethodPut, route: "/api/technician-profiles/:id", path: "/api/technician-profiles/" + siteIDPath(), body: bind2879SyntaxBody, actor: bind2879FixtureData.admin, handle: tech.Update},

		// 8./10./11. member_invite_2114.go — mixed, binding side
		{key: "APPLY_MEMBER", name: "member_invite_2114.ApplySiteMembership", method: http.MethodPost, route: "/api/sites/:id/members/apply", path: "/api/sites/PLACEHOLDER/members/apply", body: bind2879SyntaxBody, actor: bind2879FixtureData.admin, handle: ApplySiteMembership},
		{key: "INVITE_MERCHANT", name: "member_invite_2114.InviteToMerchant", method: http.MethodPost, route: "/api/admin/merchants/:id/invites", path: "/api/admin/merchants/PLACEHOLDER/invites", body: bind2879SyntaxBody, actor: bind2879FixtureData.admin, handle: InviteToMerchant},
		{key: "INVITE_PLATFORM", name: "member_invite_2114.InvitePlatformStaff", method: http.MethodPost, route: "/api/admin/platform-staff/invites", path: "/api/admin/platform-staff/invites", body: bind2879SyntaxBody, actor: bind2879FixtureData.systemAdmin, handle: InvitePlatformStaff},

		// 9. member_invite_2114.go — RejectInvite (swallowed binding)
		{key: "REJECT_INVITE_BAD_JSON", name: "member_invite_2114.RejectInvite", method: http.MethodPost, route: "/api/admin/invites/:id/reject", path: "/api/admin/invites/PLACEHOLDER/reject", body: bind2879SyntaxBody, actor: bind2879FixtureData.admin, handle: RejectInvite},

		// 12. staff_invite.go — SendStaffInvite (mixed, binding side)
		// #2883: actor is merchant_admin — #2934 denies site_admin before binding.
		{key: "SEND_STAFF_INVITE", name: "staff_invite.SendStaffInvite", method: http.MethodPost, route: "/api/sites/:id/invites/send", path: "/api/sites/PLACEHOLDER/invites/send", body: bind2879SyntaxBody, actor: bind2879FixtureData.merchantAdmin, handle: SendStaffInvite},

		// 13./14. user_staff.go — mixed, binding side
		{key: "BATCH_DELETE", name: "user_staff.BatchDeleteUsers", method: http.MethodDelete, route: "/api/users/batch", path: "/api/users/batch", body: `{}`, field: "IDs", suffix: "不能为空", scope: "user_batch", actor: bind2879FixtureData.admin, handle: userStaff.BatchDeleteUsers},
		{key: "RESET_PASSWORD", name: "user_staff.ResetPassword", method: http.MethodPost, route: "/api/users/reset-password", path: "/api/users/reset-password", body: `{}`, field: "UserIDs", suffix: "不能为空", actor: bind2879FixtureData.admin, handle: userStaff.ResetPassword},

		// 15. technician_profile.go — SetStatus (mixed, binding side)
		{key: "TECH_SETSTATUS", name: "technician_profile.SetStatus", method: http.MethodPut, route: "/api/technician-profiles/:id/status", path: "/api/technician-profiles/" + siteIDPath() + "/status", body: `{}`, field: "Status", suffix: "不能为空", actor: bind2879FixtureData.admin, handle: tech.SetStatus},
	}
}

// bind2879WithSite replaces the PLACEHOLDER path segment with the seeded site id.
func bind2879WithSite(path, siteID string) string {
	return strings.ReplaceAll(path, "PLACEHOLDER", siteID)
}

func TestBindMigration2879_BindFailure(t *testing.T) {
	fx := bind2879Fixture(t)

	cases := bind2879BindCases()
	require.Len(t, cases, 14, "6 pure binding sites + 7 mixed binding sides + 1 swallowed binding (#2879 §0; #2951 removed the unrouted user.SyncUser site)")

	total, got400, got40002, fromBindmsg, errLeak, cjk, failed := 0, 0, 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			path := bind2879WithSite(tc.path, fx.siteID)
			status, code, message := bind2879Call(t, tc.actor(fx), tc.method, tc.route, path, tc.handle, tc.body)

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
			if want := tc.want(); message == want {
				fromBindmsg++
			} else {
				t.Errorf("%s: message = %q, want %q", tc.name, message, want)
				ok = false
			}
			if phrase, leaked := bind2879LeaksRawPhrase(message); leaked {
				t.Errorf("%s: message leaks raw phrase %q: %q", tc.name, phrase, message)
				errLeak++
				ok = false
			}
			if bind2879HasCJK(message) {
				cjk++
			} else {
				t.Errorf("%s: message has no Chinese text: %q", tc.name, message)
				ok = false
			}
			if tc.key == "SEND_STAFF_INVITE" {
				t.Logf("BIND_SEND_INVITE_HTTP=%d", status)
				t.Logf("BIND_SEND_INVITE_CODE=%d", code)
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
// R2 — 8 business branches keep their pre-migration code + Chinese wording
// ---------------------------------------------------------------------------

type bind2879BizCase struct {
	key      string
	name     string
	method   string
	route    string
	path     string
	body     string
	wantCode int
	wantMsg  string
	actor    func(fx bind2879FixtureData) testutil.TestActor
	handle   gin.HandlerFunc
}

func bind2879BusinessCases() []bind2879BizCase {
	userStaff := &UserStaffHandler{}
	tech := &TechnicianProfileHandler{}
	admin := bind2879FixtureData.admin

	return []bind2879BizCase{
		// mixed: identifier missing (#8 / #10 / #11 / #12)
		{key: "APPLY_MEMBER", name: "member_invite_2114.ApplySiteMembership", method: http.MethodPost, route: "/api/sites/:id/members/apply", path: "/api/sites/PLACEHOLDER/members/apply", body: `{}`, wantCode: 40002, wantMsg: "请填写被邀请人的手机号或邮箱", actor: admin, handle: ApplySiteMembership},
		{key: "INVITE_MERCHANT", name: "member_invite_2114.InviteToMerchant", method: http.MethodPost, route: "/api/admin/merchants/:id/invites", path: "/api/admin/merchants/PLACEHOLDER/invites", body: `{}`, wantCode: 40002, wantMsg: "请填写被邀请人的手机号或邮箱", actor: admin, handle: InviteToMerchant},
		{key: "INVITE_PLATFORM", name: "member_invite_2114.InvitePlatformStaff", method: http.MethodPost, route: "/api/admin/platform-staff/invites", path: "/api/admin/platform-staff/invites", body: `{}`, wantCode: 40002, wantMsg: "请填写被邀请人的手机号或邮箱", actor: bind2879FixtureData.systemAdmin, handle: InvitePlatformStaff},
		// #2883: actor is merchant_admin — #2934 denies site_admin before binding.
		{key: "SEND_STAFF_INVITE", name: "staff_invite.SendStaffInvite", method: http.MethodPost, route: "/api/sites/:id/invites/send", path: "/api/sites/PLACEHOLDER/invites/send", body: `{}`, wantCode: 40002, wantMsg: "请填写被邀请人的手机号或邮箱", actor: bind2879FixtureData.merchantAdmin, handle: SendStaffInvite},
		// mixed: empty slice passes `required`, so the business branch owns it (#13 / #14)
		{key: "BATCH_DELETE_EMPTY", name: "user_staff.BatchDeleteUsers", method: http.MethodDelete, route: "/api/users/batch", path: "/api/users/batch", body: `{"ids":[]}`, wantCode: 40001, wantMsg: "请至少选择一名用户", actor: admin, handle: userStaff.BatchDeleteUsers},
		{key: "RESET_PASSWORD_EMPTY", name: "user_staff.ResetPassword", method: http.MethodPost, route: "/api/users/reset-password", path: "/api/users/reset-password", body: `{"user_ids":[]}`, wantCode: 40001, wantMsg: "请至少选择一名待重置密码的用户", actor: admin, handle: userStaff.ResetPassword},
		// mixed: enum out of range (#15)
		{key: "TECH_STATUS", name: "technician_profile.SetStatus", method: http.MethodPut, route: "/api/technician-profiles/:id/status", path: "/api/technician-profiles/PLACEHOLDER/status", body: `{"status":"xx"}`, wantCode: 40002, wantMsg: "状态只能设置为启用或停用", actor: admin, handle: tech.SetStatus},
		// pure business: short password
		{key: "SHORT_PASSWORD", name: "user_change_password.ChangePasswordSelf", method: http.MethodPost, route: "/api/user/change-password", path: "/api/user/change-password", body: `{"new_password":"short"}`, wantCode: 40002, wantMsg: "密码长度不能少于 8 位", actor: bind2879FixtureData.userActor, handle: ChangePasswordSelf},
	}
}

func TestBindMigration2879_BusinessBranch(t *testing.T) {
	fx := bind2879Fixture(t)

	cases := bind2879BusinessCases()
	require.Len(t, cases, 8, "4 invite entries + 2 empty-slice branches + enum + short password (#2879 §2)")

	total, baselineCode, bindmsgPrefix, cjk, failed := 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			path := bind2879WithSite(tc.path, fx.siteID)
			status, code, message := bind2879Call(t, tc.actor(fx), tc.method, tc.route, path, tc.handle, tc.body)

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
			}
			if message != tc.wantMsg {
				t.Errorf("%s: message = %q, want %q", tc.name, message, tc.wantMsg)
				ok = false
			}
			if strings.HasPrefix(message, "参数不合法：") {
				t.Errorf("%s: business branch must not use the bindmsg exit: %q", tc.name, message)
				bindmsgPrefix++
				ok = false
			}
			if bind2879HasCJK(message) {
				cjk++
			} else {
				t.Errorf("%s: message has no Chinese text: %q", tc.name, message)
				ok = false
			}
			if tc.key == "SEND_STAFF_INVITE" {
				t.Logf("BIZ_SEND_INVITE_HTTP=%d", status)
				t.Logf("BIZ_SEND_INVITE_CODE=%d", code)
			}
			if !ok {
				failed++
			}
		})
	}

	t.Logf("BIZ_CASES=%d", total)
	t.Logf("BIZ_BASELINE_CODE=%d", baselineCode)
	t.Logf("BIZ_BINDMSG_PREFIX=%d", bindmsgPrefix)
	t.Logf("BIZ_CJK=%d", cjk)
	t.Logf("BIZ_SUBTESTS_FAIL=%d", failed)
}

// ---------------------------------------------------------------------------
// R8 reverse guard (Rev 3 / F7): #2934's owner ruling (O-06) must stay in force.
//
// 2879's SEND_STAFF_INVITE cases use the merchant-admin actor so they reach the
// binding branch; this test proves the *site_admin* shape is still rejected
// before any binding work — switching the actor fixed a stale fixture, it did
// not remove the gate (removing it would be the "green by weakening" failure
// mode R8's negative column rejects).
// ---------------------------------------------------------------------------

func TestBindMigration2879_SiteAdminDoor(t *testing.T) {
	fx := bind2879Fixture(t)

	status, code, message := bind2879Call(t, fx.admin(), http.MethodPost,
		"/api/sites/:id/invites/send", "/api/sites/"+fx.siteID+"/invites/send", SendStaffInvite, `{}`)
	t.Logf("BIND_SEND_INVITE_SA_HTTP=%d", status)
	t.Logf("BIND_SEND_INVITE_SA_CODE=%d", code)
	if status != http.StatusForbidden || code != 40301 || message != siteAdminDirectCreateDenialMessage {
		t.Errorf("site_admin must stay gated by #2934 (403/40301/%q), got HTTP %d code %d message=%q",
			siteAdminDirectCreateDenialMessage, status, code, message)
	}
}

// ---------------------------------------------------------------------------
// RejectInvite optional body (D3): absent body keeps the business flow,
// malformed body is rejected instead of being swallowed.
// ---------------------------------------------------------------------------

func TestBindMigration2879_RejectInviteOptionalBody(t *testing.T) {
	fx := bind2879Fixture(t)

	// Empty body → io.EOF → the pre-existing business flow answers 40404 for an
	// unknown invite id.
	status, code, message := bind2879Call(t, fx.admin(), http.MethodPost,
		"/api/admin/invites/:id/reject", "/api/admin/invites/"+uuid.New().String()+"/reject", RejectInvite, "")
	t.Logf("REJECT_EMPTY_BODY_STATUS=%d", status)
	t.Logf("REJECT_EMPTY_BODY_CODE=%d", code)
	t.Logf("REJECT_EMPTY_BODY_MESSAGE=%s", message)
	emptyBodyBiz := 0
	if status == http.StatusNotFound && code == 40404 && bind2879HasCJK(message) {
		emptyBodyBiz = 1
	} else {
		t.Errorf("empty body must keep the business flow (404/40404 邀请不存在), got HTTP %d code %d message=%q", status, code, message)
	}

	// Malformed body → 40002 + bindmsg, never silently ignored.
	status, code, message = bind2879Call(t, fx.admin(), http.MethodPost,
		"/api/admin/invites/:id/reject", "/api/admin/invites/"+uuid.New().String()+"/reject", RejectInvite, bind2879SyntaxBody)
	badJSONRejected := 0
	if status == http.StatusBadRequest && code == 40002 && message == bindmsg.SyntaxMessage {
		badJSONRejected = 1
	} else {
		t.Errorf("malformed body must be rejected with 400/40002/SyntaxMessage, got HTTP %d code %d message=%q", status, code, message)
	}

	t.Logf("REJECT_EMPTY_BODY_BIZ=%d", emptyBodyBiz)
	t.Logf("REJECT_BAD_JSON_40002=%d", badJSONRejected)
}
