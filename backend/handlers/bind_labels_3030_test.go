package handlers

// #3030 (follow-up of #2883): production-entry sampling of the 72 wrong-type
// binding fields now registered in the bindmsg 称呼 table.
//
// Per the Accepted Plan §0.1 the sample covers 6 endpoints / 28 fields (S1–S6);
// the remaining 44 fields are guaranteed by R1 (public exit, per field) plus P6
// (this Issue does not touch any `backend/handlers/*.go` implementation, so the
// binding exits stay put).
//
// Expected wording is derived from `bindmsg.FieldLabel` — the label table is the
// single owner (pinned to §2.1 by backend/bindmsg/bindmsg_3030_test.go). The
// fixture helpers (`bind2881Fixture`, `bind2881Call`, `bind2881FixtureData`) are
// reused verbatim (D5): no second DB seed, no second call harness.

import (
	"net/http"
	"strings"
	"testing"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// bind3030LegacyNames are the ASCII JSON names sampled by R2; none of them may
// survive into a user-facing message.
var bind3030LegacyNames = []string{
	"message", "route", "stack", "user_agent", "version",
	"hasDamage", "signature", "assessedAt",
	"category", "level",
	"images", "video", "poster", "pricing", "specifications", "properties", "total_price",
	"rent_days", "gift_points_used", "discount_code", "deposit_waived", "deposit_credit_path", "recommendation_letter",
	"resource_type", "date_from", "date_to", "keyword",
}

type bind3030Case struct {
	key    string
	site   string // S1..S6 (§0.1)
	name   string
	method string
	route  string
	path   string
	body   string
	field  string // Go struct field name; bindmsg.FieldLabel resolves it
	actor  func(fx bind2881FixtureData) testutil.TestActor
	handle gin.HandlerFunc
}

// want derives the expected user-facing sentence from the label table.
func (c bind3030Case) want() string {
	return "参数不合法：" + bindmsg.FieldLabel(c.field) + "类型不正确"
}

func bind3030Cases() []bind3030Case {
	assessment := &AssessmentHandler{}
	rental := &UserRentalHandler{}
	idPath := func(prefix, suffix string) string { return prefix + "/" + uuid.New().String() + suffix }

	return []bind3030Case{
		// S1 — POST /api/client-error → ClientError (5 fields)
		{key: "CLIENT_ERROR_MESSAGE", site: "S1", name: "client_error.ClientError", method: http.MethodPost,
			route: "/api/client-error", path: "/api/client-error", body: `{"message":123}`,
			field: "Message", actor: bind2881FixtureData.customer, handle: ClientError},
		{key: "CLIENT_ERROR_ROUTE", site: "S1", name: "client_error.ClientError", method: http.MethodPost,
			route: "/api/client-error", path: "/api/client-error", body: `{"route":123}`,
			field: "Route", actor: bind2881FixtureData.customer, handle: ClientError},
		{key: "CLIENT_ERROR_STACK", site: "S1", name: "client_error.ClientError", method: http.MethodPost,
			route: "/api/client-error", path: "/api/client-error", body: `{"stack":123}`,
			field: "Stack", actor: bind2881FixtureData.customer, handle: ClientError},
		{key: "CLIENT_ERROR_USER_AGENT", site: "S1", name: "client_error.ClientError", method: http.MethodPost,
			route: "/api/client-error", path: "/api/client-error", body: `{"user_agent":123}`,
			field: "UserAgent", actor: bind2881FixtureData.customer, handle: ClientError},
		{key: "CLIENT_ERROR_VERSION", site: "S1", name: "client_error.ClientError", method: http.MethodPost,
			route: "/api/client-error", path: "/api/client-error", body: `{"version":123}`,
			field: "Version", actor: bind2881FixtureData.customer, handle: ClientError},

		// S2 — POST /api/orders/:id/assessment → AssessmentHandler.SubmitAssessment (3 fields)
		{key: "ASSESSMENT_HAS_DAMAGE", site: "S2", name: "assessment.SubmitAssessment", method: http.MethodPost,
			route: "/api/orders/:id/assessment", path: idPath("/api/orders", "/assessment"), body: `{"hasDamage":"x"}`,
			field: "HasDamage", actor: bind2881FixtureData.staff, handle: assessment.SubmitAssessment},
		{key: "ASSESSMENT_SIGNATURE", site: "S2", name: "assessment.SubmitAssessment", method: http.MethodPost,
			route: "/api/orders/:id/assessment", path: idPath("/api/orders", "/assessment"), body: `{"signature":123}`,
			field: "Signature", actor: bind2881FixtureData.staff, handle: assessment.SubmitAssessment},
		{key: "ASSESSMENT_ASSESSED_AT", site: "S2", name: "assessment.SubmitAssessment", method: http.MethodPost,
			route: "/api/orders/:id/assessment", path: idPath("/api/orders", "/assessment"), body: `{"assessedAt":123}`,
			field: "AssessedAt", actor: bind2881FixtureData.staff, handle: assessment.SubmitAssessment},

		// S3 — POST /api/warnings → CreateWarning (2 fields)
		{key: "WARNING_CATEGORY", site: "S3", name: "warning.CreateWarning", method: http.MethodPost,
			route: "/api/warnings", path: "/api/warnings", body: `{"category":123}`,
			field: "Category", actor: bind2881FixtureData.staff, handle: CreateWarning},
		{key: "WARNING_LEVEL", site: "S3", name: "warning.CreateWarning", method: http.MethodPost,
			route: "/api/warnings", path: "/api/warnings", body: `{"level":123}`,
			field: "Level", actor: bind2881FixtureData.staff, handle: CreateWarning},

		// S4 — POST /api/instruments → CreateInstrument (8 fields)
		{key: "INSTRUMENT_IMAGES", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"images":123}`,
			field: "Images", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_VIDEO", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"video":123}`,
			field: "Video", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_POSTER", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"poster":123}`,
			field: "Poster", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_PRICING", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"pricing":123}`,
			field: "Pricing", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_SPECIFICATIONS", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"specifications":123}`,
			field: "Specifications", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_PROPERTIES", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"properties":123}`,
			field: "Properties", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_TOTAL_PRICE", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"total_price":"x"}`,
			field: "TotalPrice", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "INSTRUMENT_LEVEL", site: "S4", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"level":123}`,
			field: "Level", actor: bind2881FixtureData.staff, handle: CreateInstrument},

		// S5 — POST /api/user/orders → UserRentalHandler.CreateOrder (6 fields; 顾客域)
		{key: "ORDER_RENT_DAYS", site: "S5", name: "user_rental.CreateOrder", method: http.MethodPost,
			route: "/api/user/orders", path: "/api/user/orders", body: `{"rent_days":"x"}`,
			field: "RentDays", actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},
		{key: "ORDER_GIFT_POINTS_USED", site: "S5", name: "user_rental.CreateOrder", method: http.MethodPost,
			route: "/api/user/orders", path: "/api/user/orders", body: `{"gift_points_used":"x"}`,
			field: "GiftPointsUsed", actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},
		{key: "ORDER_DISCOUNT_CODE", site: "S5", name: "user_rental.CreateOrder", method: http.MethodPost,
			route: "/api/user/orders", path: "/api/user/orders", body: `{"discount_code":123}`,
			field: "DiscountCode", actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},
		{key: "ORDER_DEPOSIT_WAIVED", site: "S5", name: "user_rental.CreateOrder", method: http.MethodPost,
			route: "/api/user/orders", path: "/api/user/orders", body: `{"deposit_waived":"x"}`,
			field: "DepositWaived", actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},
		{key: "ORDER_DEPOSIT_CREDIT_PATH", site: "S5", name: "user_rental.CreateOrder", method: http.MethodPost,
			route: "/api/user/orders", path: "/api/user/orders", body: `{"deposit_credit_path":123}`,
			field: "DepositCreditPath", actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},
		{key: "ORDER_RECOMMENDATION_LETTER", site: "S5", name: "user_rental.CreateOrder", method: http.MethodPost,
			route: "/api/user/orders", path: "/api/user/orders", body: `{"recommendation_letter":123}`,
			field: "RecommendationLetter", actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},

		// S6 — POST /api/admin/audit-logs/export → ExportAuditLogs (4 fields)
		{key: "AUDIT_RESOURCE_TYPE", site: "S6", name: "audit_log.ExportAuditLogs", method: http.MethodPost,
			route: "/api/admin/audit-logs/export", path: "/api/admin/audit-logs/export", body: `{"resource_type":123}`,
			field: "ResourceType", actor: bind2881FixtureData.staff, handle: ExportAuditLogs},
		{key: "AUDIT_DATE_FROM", site: "S6", name: "audit_log.ExportAuditLogs", method: http.MethodPost,
			route: "/api/admin/audit-logs/export", path: "/api/admin/audit-logs/export", body: `{"date_from":123}`,
			field: "DateFrom", actor: bind2881FixtureData.staff, handle: ExportAuditLogs},
		{key: "AUDIT_DATE_TO", site: "S6", name: "audit_log.ExportAuditLogs", method: http.MethodPost,
			route: "/api/admin/audit-logs/export", path: "/api/admin/audit-logs/export", body: `{"date_to":123}`,
			field: "DateTo", actor: bind2881FixtureData.staff, handle: ExportAuditLogs},
		{key: "AUDIT_KEYWORD", site: "S6", name: "audit_log.ExportAuditLogs", method: http.MethodPost,
			route: "/api/admin/audit-logs/export", path: "/api/admin/audit-logs/export", body: `{"keyword":123}`,
			field: "Keyword", actor: bind2881FixtureData.staff, handle: ExportAuditLogs},
	}
}

// bind3030HasASCII reports whether a user-facing message leaked Latin letters.
func bind3030HasASCII(s string) bool {
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			return true
		}
	}
	return false
}

// bind3030ShowsLegacyName reports whether a pre-#3030 ASCII field name survived.
func bind3030ShowsLegacyName(msg string) bool {
	for _, name := range bind3030LegacyNames {
		if strings.Contains(msg, name) {
			return true
		}
	}
	return false
}

// TestBindLabels3030 is the R2 row of the Evidence Contract: 28 sampled
// production-entry cases must answer HTTP 400 + code 40002 with the §2.1 称呼,
// and must never echo an ASCII field name.
func TestBindLabels3030(t *testing.T) {
	fx := bind2881Fixture(t)

	list := bind3030Cases()
	require.Len(t, list, 28, "S1–S6 sample (#3030 §0.1)")

	sites := map[string]bool{}
	total, got400, got40002, exact, asciiLeak, asciiNegative, failures := 0, 0, 0, 0, 0, 0, 0

	for _, tc := range list {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			sites[tc.site] = true
			resp := bind2881Call(t, tc.actor(fx), tc.method, tc.route, tc.path, tc.handle, tc.body)

			ok := true
			if resp.status != http.StatusBadRequest {
				t.Errorf("%s: HTTP %d, want 400 (message=%q)", tc.name, resp.status, resp.message)
				ok = false
			} else {
				got400++
			}
			if resp.code != 40002 {
				t.Errorf("%s: code %d, want 40002", tc.name, resp.code)
				ok = false
			} else {
				got40002++
			}
			if want := tc.want(); resp.message == want {
				exact++
			} else {
				t.Errorf("%s: message = %q, want %q", tc.name, resp.message, want)
				ok = false
			}
			if bind3030HasASCII(resp.message) {
				t.Errorf("%s: message leaked ASCII: %q", tc.name, resp.message)
				asciiLeak++
				ok = false
			}
			if bind3030ShowsLegacyName(resp.message) {
				t.Errorf("%s: message still shows the legacy ASCII field name: %q", tc.name, resp.message)
				asciiNegative++
				ok = false
			}
			if phrase, leaked := bind2881LeaksRawPhrase(resp.message); leaked {
				t.Errorf("%s: message leaks raw phrase %q: %q", tc.name, phrase, resp.message)
				ok = false
			}
			if !bind2881HasCJK(resp.message) {
				t.Errorf("%s: message has no Chinese text: %q", tc.name, resp.message)
				ok = false
			}
			if !ok {
				failures++
			}
		})
	}

	t.Logf("HANDLER_CASES=%d", total)
	t.Logf("SITES_COVERED=%d", len(sites))
	t.Logf("HANDLER_400=%d", got400)
	t.Logf("HANDLER_40002=%d", got40002)
	t.Logf("HANDLER_EXACT=%d", exact)
	t.Logf("HANDLER_ASCII_LEAK=%d", asciiLeak)
	t.Logf("HANDLER_ASCII_NEGATIVE=%d", asciiNegative)
	t.Logf("HANDLER_SUBTESTS_FAIL=%d", failures)

	if total != 28 || len(sites) != 6 || failures != 0 {
		t.Fatalf("HANDLER_CASES=%d SITES_COVERED=%d HANDLER_SUBTESTS_FAIL=%d", total, len(sites), failures)
	}
}
