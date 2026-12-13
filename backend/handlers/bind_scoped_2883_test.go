package handlers

// #2883 (S4 of #2863): the 8 call sites that must pass an endpoint scope to
// bindmsg.MessageScoped so that 同名异义 fields read correctly.
//
// Scope is opt-in: the global table keeps the neutral wording and only the
// endpoints listed in the Accepted Plan §3 B3–B6 override it. This file mounts
// those 8 handlers directly and asserts
//   - HTTP 400 + business code 40002 unchanged (CASE_CODE_UNCHANGED),
//   - the message carries the scoped 称呼 derived from FieldLabelScoped
//     (CASE_SCOPE_WORD_OK) and therefore differs from the global wording
//     (CASE_SCOPE_WINS),
// so "table updated but call site forgotten" cannot pass.

import (
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

type bindScoped2883Case struct {
	key    string
	name   string
	method string
	route  string
	path   string
	body   string
	field  string // JSON name as reported by encoding/json
	scope  string // endpoint scope the handler must pass
	suffix string // bindmsg tag suffix
	actor  func(fx bind2879FixtureData) testutil.TestActor
	handle gin.HandlerFunc
}

func (c bindScoped2883Case) want() string {
	return "参数不合法：" + bindmsg.FieldLabelScoped(c.scope, c.field) + c.suffix
}

// wantGlobal is the wording the endpoint would render without the scope; it
// must differ from want() for every case (otherwise the test proves nothing).
func (c bindScoped2883Case) wantGlobal() string {
	return "参数不合法：" + bindmsg.FieldLabel(c.field) + c.suffix
}

// bindScoped2883SiteID is substituted with the seeded site id at call time.
const bindScoped2883SiteID = "SITE_PLACEHOLDER"

// bindScoped2883MerchantID is substituted with a random merchant id.
const bindScoped2883MerchantID = "MERCHANT_PLACEHOLDER"

// bindScoped2883InstrumentID is substituted with the seeded instrument id.
const bindScoped2883InstrumentID = "INSTRUMENT_PLACEHOLDER"

// bindScoped2883Instrument seeds the instrument UpdateInstrument needs before it
// reaches ShouldBindJSON (it loads the row first, mirroring production).
func bindScoped2883Instrument(t *testing.T, fx bind2879FixtureData) string {
	t.Helper()
	db := database.GetDB()
	require.NotNil(t, db)

	instrumentID := uuid.NewString()
	siteUUID, err := uuid.Parse(fx.siteID)
	require.NoError(t, err)
	// #3241 D9: by-ID writes are gated by the instrument visibility predicate.
	// The actor is a site-domain ADMIN (tid != oid) whose site_members row is
	// absent, so its visible set is the org; the fixture row must carry that org.
	// The asserted binding failure (400 / 40002) is unchanged.
	require.NoError(t, db.Create(&models.Instrument{
		ID: instrumentID, TenantID: fx.tenantID, OrgID: &fx.orgID, SN: "SN2883" + uuid.NewString()[:6],
		CurrentSiteID: &siteUUID, StockStatus: "in_stock", RepairStatus: "repair_in_progress",
	}).Error)
	return instrumentID
}

func bindScoped2883Cases() []bindScoped2883Case {
	userStaff := &UserStaffHandler{}

	return []bindScoped2883Case{
		// B3 instrument.go — CreateInstrument / UpdateInstrument
		{key: "CREATE_INSTRUMENT", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments",
			body: `{"level_id":123}`, field: "level_id", scope: "instrument", suffix: "类型不正确",
			actor: bind2879FixtureData.admin, handle: CreateInstrument},
		{key: "UPDATE_INSTRUMENT", name: "instrument.UpdateInstrument", method: http.MethodPut,
			route: "/api/instruments/:id", path: "/api/instruments/" + bindScoped2883InstrumentID,
			body: `{"level_id":123}`, field: "level_id", scope: "instrument", suffix: "类型不正确",
			actor: bind2879FixtureData.admin, handle: UpdateInstrument},

		// B4 user_staff.go — BatchDeleteUsers
		{key: "BATCH_DELETE_USERS", name: "user_staff.BatchDeleteUsers", method: http.MethodDelete,
			route: "/api/users/batch", path: "/api/users/batch",
			body: `{}`, field: "ids", scope: "user_batch", suffix: "不能为空",
			actor: bind2879FixtureData.admin, handle: userStaff.BatchDeleteUsers},

		// B5 staff_invite.go — AcceptInvite / SendStaffInvite
		{key: "ACCEPT_INVITE", name: "staff_invite.AcceptInvite", method: http.MethodPost,
			route: "/api/user/accept-invite", path: "/api/user/accept-invite",
			body: `{}`, field: "code", scope: "staff_invite", suffix: "不能为空",
			actor: bind2879FixtureData.userActor, handle: AcceptInvite},
		{key: "SEND_STAFF_INVITE", name: "staff_invite.SendStaffInvite", method: http.MethodPost,
			route: "/api/sites/:id/invites/send", path: "/api/sites/" + bindScoped2883SiteID + "/invites/send",
			body: `{"identifier":123}`, field: "identifier", scope: "staff_invite", suffix: "类型不正确",
			actor: bind2879FixtureData.merchantAdmin, handle: SendStaffInvite},

		// B6 member_invite_2114.go — ApplySiteMembership / InviteToMerchant / InvitePlatformStaff
		{key: "APPLY_MEMBERSHIP", name: "member_invite_2114.ApplySiteMembership", method: http.MethodPost,
			route: "/api/sites/:id/members/apply", path: "/api/sites/" + bindScoped2883SiteID + "/members/apply",
			body: `{"identifier":123}`, field: "identifier", scope: "member_invite", suffix: "类型不正确",
			actor: bind2879FixtureData.admin, handle: ApplySiteMembership},
		{key: "INVITE_MERCHANT", name: "member_invite_2114.InviteToMerchant", method: http.MethodPost,
			route: "/api/admin/merchants/:id/invites", path: "/api/admin/merchants/" + bindScoped2883MerchantID + "/invites",
			body: `{"identifier":123}`, field: "identifier", scope: "member_invite", suffix: "类型不正确",
			actor: bind2879FixtureData.admin, handle: InviteToMerchant},
		{key: "INVITE_PLATFORM", name: "member_invite_2114.InvitePlatformStaff", method: http.MethodPost,
			route: "/api/admin/platform-staff/invites", path: "/api/admin/platform-staff/invites",
			body: `{"identifier":123}`, field: "identifier", scope: "member_invite", suffix: "类型不正确",
			actor: bind2879FixtureData.systemAdmin, handle: InvitePlatformStaff},
	}
}

func bindScoped2883Path(t *testing.T, raw, siteID, instrumentID string) string {
	t.Helper()
	out := strings.ReplaceAll(raw, bindScoped2883SiteID, siteID)
	out = strings.ReplaceAll(out, bindScoped2883InstrumentID, instrumentID)
	out = strings.ReplaceAll(out, bindScoped2883MerchantID, uuid.NewString())
	return out
}

func TestBindScoped2883Callsites(t *testing.T) {
	fx := bind2879Fixture(t)
	instrumentID := bindScoped2883Instrument(t, fx)

	cases := bindScoped2883Cases()
	require.Len(t, cases, 8, "8 call sites are locked by the Accepted Plan §3 B3–B6 / D5")

	total, codeOK, wordOK, scopeWins, fails := 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			path := bindScoped2883Path(t, tc.path, fx.siteID, instrumentID)
			status, code, message := bind2879Call(t, tc.actor(fx), tc.method, tc.route, path, tc.handle, tc.body)

			if status != http.StatusBadRequest {
				t.Errorf("%s: HTTP %d, want 400 (message=%q)", tc.name, status, message)
				fails++
			}
			if code != 40002 {
				t.Errorf("%s: code %d, want 40002 (D7: business code unchanged)", tc.name, code)
				fails++
			} else {
				codeOK++
			}

			want := tc.want()
			if message == want {
				wordOK++
			} else {
				t.Errorf("%s: message = %q, want %q", tc.name, message, want)
				fails++
			}

			global := tc.wantGlobal()
			if global == want {
				t.Errorf("%s: fixture is meaningless — global and scoped wording are identical (%q)", tc.name, want)
				fails++
			} else if message == global {
				t.Errorf("%s: scope not applied, message is the global wording %q", tc.name, global)
				fails++
			} else if message == want {
				scopeWins++
			}
		})
	}

	t.Logf("SCOPED_CALLSITES=%d", total)
	t.Logf("CASE_CODE_UNCHANGED=%d", codeOK)
	t.Logf("CASE_SCOPE_WORD_OK=%d", wordOK)
	t.Logf("CASE_SCOPE_WINS=%d", scopeWins)
	t.Logf("CASE_SUBTESTS_FAIL=%d", fails)

	if fails != 0 || total != 8 || codeOK != 8 || wordOK != 8 || scopeWins != 8 {
		t.Fatalf("scoped callsite matrix fails=%d total=%d code=%d word=%d wins=%d",
			fails, total, codeOK, wordOK, scopeWins)
	}
}
