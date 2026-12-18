package handlers

// #3028 (follow-up of #2883; #3622 adjust 13 sites): the 13 `binding:"required"` binding sites of the
// 11 fields that still surfaced their ASCII JSON name, plus the wrong-type face
// of the same 11 fields.
//
// The sites already exit through `bindmsg.Message*(err)` (#2881) with code
// 40002, so this contract only has to prove that the *user-facing* text now
// reads the agreed 称呼 (§2.1 of the Accepted Plan):
//
//	参数不合法：分类不能为空        (category_id, POST /api/instruments)
//	参数不合法：维修师傅不能为空    (technician_id, select-technician / reassign)
//	参数不合法：手机号密文不能为空  (encrypted_data, POST /api/wx/phone)
//	参数不合法：加密向量不能为空    (iv, POST /api/wx/phone)
//	参数不合法：物流段数不能为空    (leg, POST /api/repair-services/:id/legs)
//	参数不合法：新报价金额不能为空  (new_quote_cents, .../adjust)
//	参数不合法：加价类型不能为空    (adjust_type, .../adjust, #3622)
//	参数不合法：加价说明不能为空    (adjust_note, .../adjust, #3622)
//	参数不合法：评分不能为空        (rating, .../review)
//	参数不合法：租赁天数不能为空    (days, POST /api/rental/calculate)
//	参数不合法：刷新令牌不能为空    (refresh_token, POST /api/auth/refresh)
//	参数不合法：合并凭证不能为空    (merge_ticket, POST /api/wechat-bind/merge)
//
// Expected wording is derived from `bindmsg.FieldLabel` — the label table is the
// single owner (pinned to §2.1 by backend/bindmsg/bindmsg_3028_test.go), so this
// contract follows it instead of pinning the Chinese strings a second time.
// The fixture helpers (`bind2881Fixture`, `bind2881Call`, `bind2881FixtureData`)
// are reused verbatim (D4): no second DB seed, no second call harness.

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

// bind3028LegacyNames are the ASCII JSON names that must never reach a user.
var bind3028LegacyNames = []string{
	"category_id", "technician_id", "encrypted_data", "iv", "leg",
	"new_quote_cents", "incurred_cents", "rating", "days",
	"refresh_token", "merge_ticket",
}

type bind3028Case struct {
	key    string
	name   string
	method string
	route  string
	path   string
	body   string
	field  string // Go struct field name; bindmsg.FieldLabel resolves it
	suffix string // bindmsg tag suffix (不能为空 / 类型不正确)
	actor  func(fx bind2881FixtureData) testutil.TestActor
	handle gin.HandlerFunc
}

// want derives the expected user-facing sentence from the label table.
func (c bind3028Case) want() string {
	return "参数不合法：" + bindmsg.FieldLabel(c.field) + c.suffix
}

func bind3028Cases() []bind3028Case {
	repair := &RepairServiceHandler{}
	rental := &UserRentalHandler{}
	auth := &AuthHandler{}
	bind := &WechatBindHandler{}
	idPath := func(prefix, suffix string) string { return prefix + "/" + uuid.New().String() + suffix }

	return []bind3028Case{
		// --- required face: 13 sites (technician_id has two; #3622 adjust_type/adjust_note) ---
		{key: "CATEGORY_ID_REQUIRED", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{}`,
			field: "CategoryID", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "TECHNICIAN_ID_SELECT_REQUIRED", name: "repair_service.SelectTechnician", method: http.MethodPost,
			route: "/api/rs/:id/select-technician", path: idPath("/api/rs", "/select-technician"), body: `{}`,
			field: "TechnicianID", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: repair.SelectTechnician},
		{key: "TECHNICIAN_ID_REASSIGN_REQUIRED", name: "repair_service.Reassign", method: http.MethodPost,
			route: "/api/rs/:id/reassign", path: idPath("/api/rs", "/reassign"), body: `{}`,
			field: "TechnicianID", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Reassign},
		{key: "ENCRYPTED_DATA_REQUIRED", name: "auth.WxPhone", method: http.MethodPost,
			route: "/api/wx/phone", path: "/api/wx/phone", body: `{}`,
			field: "EncryptedData", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.WxPhone},
		{key: "IV_REQUIRED", name: "auth.WxPhone", method: http.MethodPost,
			route: "/api/wx/phone", path: "/api/wx/phone", body: `{"encrypted_data":"cipher"}`,
			field: "IV", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.WxPhone},
		{key: "LEG_REQUIRED", name: "repair_service.AddLegFee", method: http.MethodPost,
			route: "/api/rs/:id/legs", path: idPath("/api/rs", "/legs"), body: `{}`,
			field: "Leg", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.AddLegFee},
		{key: "NEW_QUOTE_CENTS_REQUIRED", name: "repair_service.Adjust", method: http.MethodPost,
			route: "/api/rs/:id/adjust", path: idPath("/api/rs", "/adjust"), body: `{}`,
			field: "NewQuoteCents", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		{key: "ADJUST_TYPE_REQUIRED", name: "repair_service.Adjust", method: http.MethodPost,
			route: "/api/rs/:id/adjust", path: idPath("/api/rs", "/adjust"), body: `{"new_quote_cents":100}`,
			field: "AdjustType", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		{key: "ADJUST_NOTE_REQUIRED", name: "repair_service.Adjust", method: http.MethodPost,
			route: "/api/rs/:id/adjust", path: idPath("/api/rs", "/adjust"), body: `{"new_quote_cents":100,"adjust_type":"mandatory"}`,
			field: "AdjustNote", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		{key: "RATING_REQUIRED", name: "repair_service.Review", method: http.MethodPost,
			route: "/api/rs/:id/review", path: idPath("/api/rs", "/review"), body: `{}`,
			field: "Rating", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: repair.Review},
		{key: "DAYS_REQUIRED", name: "user_rental.CalculateRental", method: http.MethodPost,
			route: "/api/rental/calculate", path: "/api/rental/calculate", body: `{"instrument_id":"probe"}`,
			field: "Days", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: rental.CalculateRental},
		{key: "REFRESH_TOKEN_REQUIRED", name: "auth.Refresh", method: http.MethodPost,
			route: "/api/auth/refresh", path: "/api/auth/refresh", body: `{}`,
			field: "RefreshToken", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.Refresh},
		{key: "MERGE_TICKET_REQUIRED", name: "wechat_bind.MergeBind", method: http.MethodPost,
			route: "/api/wechat-bind/merge", path: "/api/wechat-bind/merge", body: `{"token":"probe"}`,
			field: "MergeTicket", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: bind.MergeBind},

		// --- wrong-type face: 11 sites, one per field ---
		{key: "CATEGORY_ID_TYPE", name: "instrument.CreateInstrument", method: http.MethodPost,
			route: "/api/instruments", path: "/api/instruments", body: `{"category_id":123}`,
			field: "CategoryID", suffix: "类型不正确", actor: bind2881FixtureData.staff, handle: CreateInstrument},
		{key: "TECHNICIAN_ID_TYPE", name: "repair_service.SelectTechnician", method: http.MethodPost,
			route: "/api/rs/:id/select-technician", path: idPath("/api/rs", "/select-technician"), body: `{"technician_id":123}`,
			field: "TechnicianID", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: repair.SelectTechnician},
		{key: "ENCRYPTED_DATA_TYPE", name: "auth.WxPhone", method: http.MethodPost,
			route: "/api/wx/phone", path: "/api/wx/phone", body: `{"encrypted_data":123}`,
			field: "EncryptedData", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: auth.WxPhone},
		{key: "IV_TYPE", name: "auth.WxPhone", method: http.MethodPost,
			route: "/api/wx/phone", path: "/api/wx/phone", body: `{"encrypted_data":"cipher","iv":123}`,
			field: "IV", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: auth.WxPhone},
		{key: "LEG_TYPE", name: "repair_service.AddLegFee", method: http.MethodPost,
			route: "/api/rs/:id/legs", path: idPath("/api/rs", "/legs"), body: `{"leg":"1"}`,
			field: "Leg", suffix: "类型不正确", actor: bind2881FixtureData.staff, handle: repair.AddLegFee},
		{key: "NEW_QUOTE_CENTS_TYPE", name: "repair_service.Adjust", method: http.MethodPost,
			route: "/api/rs/:id/adjust", path: idPath("/api/rs", "/adjust"), body: `{"new_quote_cents":"1"}`,
			field: "NewQuoteCents", suffix: "类型不正确", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		{key: "INCURRED_CENTS_TYPE", name: "repair_service.Adjust", method: http.MethodPost,
			route: "/api/rs/:id/adjust", path: idPath("/api/rs", "/adjust"), body: `{"new_quote_cents":1,"incurred_cents":"x"}`,
			field: "IncurredCents", suffix: "类型不正确", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		{key: "RATING_TYPE", name: "repair_service.Review", method: http.MethodPost,
			route: "/api/rs/:id/review", path: idPath("/api/rs", "/review"), body: `{"rating":"5"}`,
			field: "Rating", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: repair.Review},
		{key: "DAYS_TYPE", name: "user_rental.CalculateRental", method: http.MethodPost,
			route: "/api/rental/calculate", path: "/api/rental/calculate", body: `{"instrument_id":"probe","days":"1"}`,
			field: "Days", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: rental.CalculateRental},
		{key: "REFRESH_TOKEN_TYPE", name: "auth.Refresh", method: http.MethodPost,
			route: "/api/auth/refresh", path: "/api/auth/refresh", body: `{"refresh_token":123}`,
			field: "RefreshToken", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: auth.Refresh},
		{key: "MERGE_TICKET_TYPE", name: "wechat_bind.MergeBind", method: http.MethodPost,
			route: "/api/wechat-bind/merge", path: "/api/wechat-bind/merge", body: `{"token":"probe","merge_ticket":123}`,
			field: "MergeTicket", suffix: "类型不正确", actor: bind2881FixtureData.customer, handle: bind.MergeBind},
	}
}

// bind3028HasASCII reports whether a user-facing message leaked Latin letters.
func bind3028HasASCII(s string) bool {
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			return true
		}
	}
	return false
}

// bind3028ShowsLegacyName reports whether the pre-#3028 ASCII form of any of the
// 11 field names survived into the response.
func bind3028ShowsLegacyName(msg string) bool {
	for _, name := range bind3028LegacyNames {
		if strings.Contains(msg, name) {
			return true
		}
	}
	return false
}

// TestBindLabels3028 is the R2 row of the Evidence Contract: 24 production-entry
// cases must answer HTTP 400 + code 40002 with the §2.1 称呼, and must never
// echo an ASCII field name.
func TestBindLabels3028(t *testing.T) {
	fx := bind2881Fixture(t)

	list := bind3028Cases()
	require.Len(t, list, 24, "13 required sites + 11 wrong-type sites (#3028 §6 + #3622)")

	total, got400, got40002, exact, asciiLeak, asciiNegative, failures := 0, 0, 0, 0, 0, 0, 0

	for _, tc := range list {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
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
			// The 称呼 must be纯中文: any Latin letter is the very defect #3028 closes.
			if bind3028HasASCII(resp.message) {
				t.Errorf("%s: message leaked ASCII: %q", tc.name, resp.message)
				asciiLeak++
				ok = false
			}
			// Independent negative probe: the legacy `<json name>不能为空` literal
			// must not appear even if some other ASCII slipped in.
			if bind3028ShowsLegacyName(resp.message) {
				t.Errorf("%s: message still shows the legacy ASCII field name: %q", tc.name, resp.message)
				asciiNegative++
				ok = false
			}
			// Raw Go / decoder phrasing must never reach the user either (#2603).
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
	t.Logf("HANDLER_400=%d", got400)
	t.Logf("HANDLER_40002=%d", got40002)
	t.Logf("HANDLER_EXACT=%d", exact)
	t.Logf("HANDLER_ASCII_LEAK=%d", asciiLeak)
	t.Logf("HANDLER_ASCII_NEGATIVE=%d", asciiNegative)
	t.Logf("HANDLER_SUBTESTS_FAIL=%d", failures)

	if total != 24 || failures != 0 {
		t.Fatalf("HANDLER_CASES=%d HANDLER_SUBTESTS_FAIL=%d", total, failures)
	}
}
