package handlers

// #2881 (S5 of #2863): the repair-service / order / transit-order / rental /
// auth / wechat-bind / assessment / settings / settlement / public family now
// exits its binding failures through `bindmsg` with business code 40002
// (#2769 exit 口径, #2877 gate).
//
// The 33 sites fall into three shapes (§0 of the Accepted Plan):
//   - 20 pure binding failures                       → 400 + 40002 + bindmsg
//   - 8 mixed (`err != nil || <business cond>`)      → split into two branches
//   - 5 optional bodies (`_ =`, bare call, `err == nil`) → io.EOF = absent body
//                                                          keeps the default;
//                                                          every other error = 40002
//
// Contract tests:
//   - TestBindMigration2881_BindFailure      28 subtests (20 pure + 8 mixed bind side)
//   - TestBindMigration2881_BusinessBranch    8 subtests (business side keeps its pre-migration code)
//   - TestBindMigration2881_OptionalBody      5 sites × 2 sides (absent body / bad JSON)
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
	"gorm.io/gorm"
)

// bind2881SyntaxBody is malformed JSON (raw control character inside a string
// literal) → *json.SyntaxError → bindmsg.SyntaxMessage.
const bind2881SyntaxBody = "{\"probe\":\"\x17\"}"

var bind2881RawPhrases = []string{
	"invalid character",
	"invalid request",
	"cannot unmarshal",
	"unexpected end of JSON",
	"field validation",
	"json:",
	"eof",
	"is required",
}

func bind2881LeaksRawPhrase(msg string) (string, bool) {
	lower := strings.ToLower(msg)
	for _, phrase := range bind2881RawPhrases {
		if strings.Contains(lower, phrase) {
			return phrase, true
		}
	}
	return "", false
}

func bind2881HasCJK(s string) bool {
	for _, r := range s {
		if r >= 0x4E00 && r <= 0x9FFF {
			return true
		}
	}
	return false
}

type bind2881FixtureData struct {
	db          *gorm.DB
	tenantID    string
	orgID       string
	siteID      string
	customerID  string
	customerIAM string
	orderID     string
	instrument  string
}

// bind2881Fixture seeds the tenant / org / site / local customer the handlers
// need *before* they reach the binding branch (shadow-user resolution, order
// lookup for the optional-body rows).
func bind2881Fixture(t *testing.T) bind2881FixtureData {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}

	fx := bind2881FixtureData{
		db:          db,
		tenantID:    uuid.New().String(),
		orgID:       uuid.New().String(),
		siteID:      uuid.New().String(),
		customerID:  uuid.New().String(),
		customerIAM: uuid.New().String(),
		orderID:     uuid.New().String(),
		instrument:  uuid.New().String(),
	}

	require.NoError(t, db.Create(&models.Site{
		ID: fx.siteID, TenantID: fx.tenantID, OrgID: fx.orgID,
		Name: "S5 site", Type: "normal", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: fx.customerID, IAMSub: fx.customerIAM, TenantID: fx.tenantID, OrgID: fx.orgID,
		Role: "USER", Name: "S5 customer", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Instrument{
		ID: fx.instrument, TenantID: fx.tenantID,
		StockStatus: models.StockStatusAvailable,
	}).Error)
	// in_lease order owned by the seeded customer: the settlement optional-body
	// row walks the full flow so the `refund_method=prepaid` default is provable.
	require.NoError(t, db.Create(&models.Order{
		ID: fx.orderID, TenantID: fx.tenantID, OrgID: fx.orgID,
		UserID: fx.customerID, InstrumentID: fx.instrument,
		Level: "entry", LeaseTerm: 1, MonthlyRent: models.FromYuan(100),
		Status: models.OrderStatusInLease,
	}).Error)

	return fx
}

func (fx bind2881FixtureData) customer() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.tenantID, UserID: fx.customerIAM, Role: "USER"}
}

// customerNoScope models a real customer JWT: no tenant/org claims (a staff
// context is rejected by user_rental's #2964 gate before binding).
func (fx bind2881FixtureData) customerNoScope() testutil.TestActor {
	return testutil.TestActor{UserID: fx.customerIAM, Role: "USER"}
}

func (fx bind2881FixtureData) staff() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.tenantID, OrgID: fx.orgID, UserID: fx.customerIAM, Role: "STAFF"}
}

type bind2881Response struct {
	status  int
	code    int
	message string
	body    []byte
}

func bind2881Call(t *testing.T, actor testutil.TestActor, method, route, path string, handler gin.HandlerFunc, body string) bind2881Response {
	t.Helper()
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.Handle(method, route, handler)

	var reader *bytes.Buffer
	if body == "" {
		reader = bytes.NewBuffer(nil)
	} else {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)

	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &resp)
	return bind2881Response{status: rec.Code, code: resp.Code, message: resp.Message, body: rec.Body.Bytes()}
}

// ---------------------------------------------------------------------------
// R1 — 28 binding branches (20 pure + 8 mixed binding side)
// ---------------------------------------------------------------------------

type bind2881BindCase struct {
	key    string
	name   string
	method string
	route  string
	path   string
	body   string
	field  string // Go struct field name; "" when the failure is a syntax error
	suffix string // bindmsg tag suffix used with `field`
	actor  func(fx bind2881FixtureData) testutil.TestActor
	handle gin.HandlerFunc
}

func (c bind2881BindCase) want() string {
	if c.field == "" {
		return bindmsg.SyntaxMessage
	}
	return "参数不合法：" + bindmsg.FieldLabel(c.field) + c.suffix
}

func bind2881BindCases() []bind2881BindCase {
	repair := &RepairServiceHandler{}
	rental := &UserRentalHandler{}
	auth := &AuthHandler{}
	bind := &WechatBindHandler{}
	assessment := &AssessmentHandler{}
	idPath := func(prefix, suffix string) string { return prefix + "/" + uuid.New().String() + suffix }

	return []bind2881BindCase{
		// 1./2./3./5./6./10. repair_service.go — pure binding
		{key: "REPAIR_CREATE", name: "repair_service.Create", method: http.MethodPost, route: "/api/user/repair-services", path: "/api/user/repair-services", body: bind2881SyntaxBody, actor: bind2881FixtureData.customer, handle: repair.Create},
		{key: "REPAIR_SELECT_TECHNICIAN", name: "repair_service.SelectTechnician", method: http.MethodPost, route: "/api/rs/:id/select-technician", path: idPath("/api/rs", "/select-technician"), body: `{}`, field: "TechnicianID", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: repair.SelectTechnician},
		{key: "REPAIR_REASSIGN", name: "repair_service.Reassign", method: http.MethodPost, route: "/api/rs/:id/reassign", path: idPath("/api/rs", "/reassign"), body: `{}`, field: "TechnicianID", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Reassign},
		{key: "REPAIR_DECLINE_QUOTE", name: "repair_service.DeclineQuote", method: http.MethodPost, route: "/api/rs/:id/quote/decline", path: idPath("/api/rs", "/quote/decline"), body: bind2881SyntaxBody, actor: bind2881FixtureData.customer, handle: repair.DeclineQuote},
		{key: "REPAIR_SHIP", name: "repair_service.Ship", method: http.MethodPost, route: "/api/rs/:id/ship", path: idPath("/api/rs", "/ship"), body: `{}`, field: "TrackingNumber", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: repair.Ship},
		{key: "REPAIR_DISPATCH", name: "repair_service.Dispatch", method: http.MethodPost, route: "/api/rs/:id/dispatch", path: idPath("/api/rs", "/dispatch"), body: `{}`, field: "TrackingNumber", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Dispatch},

		// 4./7./8./9./11. repair_service.go — mixed, binding side
		{key: "REPAIR_QUOTE", name: "repair_service.Quote", method: http.MethodPost, route: "/api/rs/:id/quote", path: idPath("/api/rs", "/quote"), body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: repair.Quote},
		{key: "REPAIR_RECEIVE", name: "repair_service.Receive", method: http.MethodPost, route: "/api/rs/:id/receive", path: idPath("/api/rs", "/receive"), body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: repair.Receive},
		{key: "REPAIR_ADD_LEG_FEE", name: "repair_service.AddLegFee", method: http.MethodPost, route: "/api/rs/:id/legs", path: idPath("/api/rs", "/legs"), body: `{}`, field: "Leg", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.AddLegFee},
		{key: "REPAIR_ADJUST", name: "repair_service.Adjust", method: http.MethodPost, route: "/api/rs/:id/adjust", path: idPath("/api/rs", "/adjust"), body: `{}`, field: "NewQuoteCents", suffix: "不能为空", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		{key: "REPAIR_REVIEW", name: "repair_service.Review", method: http.MethodPost, route: "/api/rs/:id/review", path: idPath("/api/rs", "/review"), body: `{}`, field: "Rating", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: repair.Review},

		// 15. order.go — pure binding
		{key: "ORDER_ADMIN_UPDATE", name: "order.AdminUpdateOrder", method: http.MethodPut, route: "/api/orders/:id/admin-update", path: idPath("/api/orders", "/admin-update"), body: `{"start_date":7}`, field: "StartDate", suffix: "类型不正确", actor: bind2881FixtureData.staff, handle: AdminUpdateOrder},

		// 16./17. transit_order.go — mixed, binding side
		{key: "TRANSIT_RECEIVE", name: "transit_order.TransitOrderReceive", method: http.MethodPost, route: "/api/transit-orders/:id/receive", path: idPath("/api/transit-orders", "/receive"), body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: TransitOrderReceive},
		{key: "TRANSIT_REPACK", name: "transit_order.TransitOrderRepack", method: http.MethodPost, route: "/api/transit-orders/:id/repack", path: idPath("/api/transit-orders", "/repack"), body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: TransitOrderRepack},

		// 18./19./20. user_rental.go — pure ×2 + mixed binding side
		{key: "RENTAL_CREATE_ORDER", name: "user_rental.CreateOrder", method: http.MethodPost, route: "/api/user/orders", path: "/api/user/orders", body: bind2881SyntaxBody, actor: bind2881FixtureData.customerNoScope, handle: rental.CreateOrder},
		{key: "RENTAL_BATCH_CREATE_ORDER", name: "user_rental.BatchCreateOrder", method: http.MethodPost, route: "/api/user/orders/batch", path: "/api/user/orders/batch", body: bind2881SyntaxBody, actor: bind2881FixtureData.customerNoScope, handle: rental.BatchCreateOrder},
		{key: "RENTAL_CALCULATE", name: "user_rental.CalculateRental", method: http.MethodPost, route: "/api/orders/:id/renewal/calculate", path: idPath("/api/orders", "/renewal/calculate"), body: `{}`, field: "InstrumentID", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: rental.CalculateRental},

		// 22.–26. auth.go — pure binding
		{key: "AUTH_WX_LOGIN", name: "auth.WxLogin", method: http.MethodPost, route: "/api/auth/wx-login", path: "/api/auth/wx-login", body: `{}`, field: "Code", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.WxLogin},
		{key: "AUTH_WX_LOGIN_SELECT", name: "auth.WxLoginSelect", method: http.MethodPost, route: "/api/auth/wx-login-select", path: "/api/auth/wx-login-select", body: `{}`, field: "ExchangeToken", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.WxLoginSelect},
		{key: "AUTH_WX_PHONE", name: "auth.WxPhone", method: http.MethodPost, route: "/api/wx/phone", path: "/api/wx/phone", body: `{}`, field: "EncryptedData", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.WxPhone},
		{key: "AUTH_WX_PHONE_CODE", name: "auth.WxPhoneCode", method: http.MethodPost, route: "/api/auth/wx-phone-code", path: "/api/auth/wx-phone-code", body: `{}`, field: "Code", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.WxPhoneCode},
		{key: "AUTH_REFRESH", name: "auth.Refresh", method: http.MethodPost, route: "/api/auth/refresh", path: "/api/auth/refresh", body: `{}`, field: "RefreshToken", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: auth.Refresh},

		// 27./28. wechat_bind.go — pure binding
		{key: "BIND_CONFIRM", name: "wechat_bind.ConfirmBind", method: http.MethodPost, route: "/api/wechat-bind/confirm", path: "/api/wechat-bind/confirm", body: `{}`, field: "Token", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: bind.ConfirmBind},
		{key: "BIND_MERGE", name: "wechat_bind.MergeBind", method: http.MethodPost, route: "/api/wechat-bind/merge", path: "/api/wechat-bind/merge", body: `{}`, field: "Token", suffix: "不能为空", actor: bind2881FixtureData.customer, handle: bind.MergeBind},

		// 29. assessment.go — pure binding
		{key: "ASSESSMENT_SUBMIT", name: "assessment.SubmitAssessment", method: http.MethodPost, route: "/api/orders/:id/assessment", path: idPath("/api/orders", "/assessment"), body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: assessment.SubmitAssessment},

		// 30./31. settings.go — pure binding
		{key: "SETTINGS_GLOBAL", name: "settings.UpsertGlobalSetting", method: http.MethodPut, route: "/api/admin/content/:key", path: "/api/admin/content/s5", body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: UpsertGlobalSetting},
		{key: "SETTINGS_TENANT", name: "settings.UpsertSetting", method: http.MethodPut, route: "/api/settings/:key", path: "/api/settings/s5", body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: UpsertSetting},

		// 33. public.go — pure binding
		{key: "PUBLIC_HOME_MENU", name: "public.SetHomeMenuConfig", method: http.MethodPut, route: "/api/config/home-menu", path: "/api/config/home-menu", body: bind2881SyntaxBody, actor: bind2881FixtureData.staff, handle: SetHomeMenuConfig},
	}
}

func TestBindMigration2881_BindFailure(t *testing.T) {
	fx := bind2881Fixture(t)

	cases := bind2881BindCases()
	require.Len(t, cases, 28, "20 pure + 8 mixed binding sides (#2881 §0)")

	total, got400, got40002, fromBindmsg, errLeak, cjk, failed := 0, 0, 0, 0, 0, 0, 0

	for _, tc := range cases {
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
				fromBindmsg++
			} else {
				t.Errorf("%s: message = %q, want %q", tc.name, resp.message, want)
				ok = false
			}
			if phrase, leaked := bind2881LeaksRawPhrase(resp.message); leaked {
				t.Errorf("%s: message leaks raw phrase %q: %q", tc.name, phrase, resp.message)
				errLeak++
				ok = false
			}
			if bind2881HasCJK(resp.message) {
				cjk++
			} else {
				t.Errorf("%s: message has no Chinese text: %q", tc.name, resp.message)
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
// R2 — 8 business branches keep their pre-migration code + Chinese wording
// ---------------------------------------------------------------------------

type bind2881BizCase struct {
	key      string
	name     string
	method   string
	route    string
	path     string
	body     string
	wantCode int
	wantMsg  string
	actor    func(fx bind2881FixtureData) testutil.TestActor
	handle   gin.HandlerFunc
}

func bind2881BusinessCases() []bind2881BizCase {
	repair := &RepairServiceHandler{}
	rental := &UserRentalHandler{}
	path := func(prefix, suffix string) string { return prefix + "/" + uuid.New().String() + suffix }

	return []bind2881BizCase{
		// 4. Quote — negative quote amount
		{key: "REPAIR_QUOTE", name: "repair_service.Quote", method: http.MethodPost, route: "/api/rs/:id/quote", path: path("/api/rs", "/quote"), body: `{"quote_repair_cents":-1}`, wantCode: 40002, wantMsg: "报价金额不正确", actor: bind2881FixtureData.staff, handle: repair.Quote},
		// 7. Receive — no photos
		{key: "REPAIR_RECEIVE", name: "repair_service.Receive", method: http.MethodPost, route: "/api/rs/:id/receive", path: path("/api/rs", "/receive"), body: `{"photos":[]}`, wantCode: 40002, wantMsg: "请先拍照留档", actor: bind2881FixtureData.staff, handle: repair.Receive},
		// 8. AddLegFee — negative leg count (`required` rejects 0 first)
		{key: "REPAIR_ADD_LEG_FEE", name: "repair_service.AddLegFee", method: http.MethodPost, route: "/api/rs/:id/legs", path: path("/api/rs", "/legs"), body: `{"leg":-1}`, wantCode: 40002, wantMsg: "上门费金额不正确", actor: bind2881FixtureData.staff, handle: repair.AddLegFee},
		// 9. Adjust — negative amounts
		{key: "REPAIR_ADJUST", name: "repair_service.Adjust", method: http.MethodPost, route: "/api/rs/:id/adjust", path: path("/api/rs", "/adjust"), body: `{"new_quote_cents":-1,"incurred_cents":-1,"adjust_type":"mandatory","adjust_note":"x"}`, wantCode: 40002, wantMsg: "新报价与实际发生费用不能为空", actor: bind2881FixtureData.staff, handle: repair.Adjust},
		// 11. Review — rating out of range
		{key: "REPAIR_REVIEW", name: "repair_service.Review", method: http.MethodPost, route: "/api/rs/:id/review", path: path("/api/rs", "/review"), body: `{"rating":9}`, wantCode: 40002, wantMsg: "评分必须在 1 到 5 之间", actor: bind2881FixtureData.customer, handle: repair.Review},
		// 16./17. transit_order.go — business branch keeps 40001 (D5)
		{key: "TRANSIT_RECEIVE", name: "transit_order.TransitOrderReceive", method: http.MethodPost, route: "/api/transit-orders/:id/receive", path: path("/api/transit-orders", "/receive"), body: `{"photos":[]}`, wantCode: 40001, wantMsg: "请至少上传一张照片", actor: bind2881FixtureData.staff, handle: TransitOrderReceive},
		{key: "TRANSIT_REPACK", name: "transit_order.TransitOrderRepack", method: http.MethodPost, route: "/api/transit-orders/:id/repack", path: path("/api/transit-orders", "/repack"), body: `{"number":""}`, wantCode: 40001, wantMsg: "请填写物流单号", actor: bind2881FixtureData.staff, handle: TransitOrderRepack},
		// 20. CalculateRental — non-positive days (`required` rejects 0 first)
		{key: "RENTAL_CALCULATE", name: "user_rental.CalculateRental", method: http.MethodPost, route: "/api/orders/:id/renewal/calculate", path: path("/api/orders", "/renewal/calculate"), body: `{"instrument_id":"x","days":-1}`, wantCode: 40002, wantMsg: "请选择乐器并填写大于 0 的续租天数", actor: bind2881FixtureData.customer, handle: rental.CalculateRental},
	}
}

func TestBindMigration2881_BusinessBranch(t *testing.T) {
	fx := bind2881Fixture(t)

	cases := bind2881BusinessCases()
	require.Len(t, cases, 8, "8 mixed sites keep their business branch (#2881 §0)")

	total, baselineCode, code40001, bindmsgPrefix, cjk, failed := 0, 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++
			resp := bind2881Call(t, tc.actor(fx), tc.method, tc.route, tc.path, tc.handle, tc.body)

			ok := true
			if resp.status != http.StatusBadRequest {
				t.Errorf("%s: HTTP %d, want 400 (message=%q)", tc.name, resp.status, resp.message)
				ok = false
			}
			if resp.code != tc.wantCode {
				t.Errorf("%s: code %d, want baseline %d", tc.name, resp.code, tc.wantCode)
				ok = false
			} else {
				baselineCode++
			}
			if resp.code == 40001 {
				code40001++
			}
			if resp.message != tc.wantMsg {
				t.Errorf("%s: message = %q, want %q", tc.name, resp.message, tc.wantMsg)
				ok = false
			}
			if strings.HasPrefix(resp.message, "参数不合法：") {
				t.Errorf("%s: business branch must not use the bindmsg exit: %q", tc.name, resp.message)
				bindmsgPrefix++
				ok = false
			}
			if bind2881HasCJK(resp.message) {
				cjk++
			} else {
				t.Errorf("%s: message has no Chinese text: %q", tc.name, resp.message)
				ok = false
			}
			if !ok {
				failed++
			}
		})
	}

	t.Logf("BIZ_CASES=%d", total)
	t.Logf("BIZ_BASELINE_CODE=%d", baselineCode)
	t.Logf("BIZ_40001_KEPT=%d", code40001)
	t.Logf("BIZ_BINDMSG_PREFIX=%d", bindmsgPrefix)
	t.Logf("BIZ_CJK=%d", cjk)
	t.Logf("BIZ_SUBTESTS_FAIL=%d", failed)
}

// ---------------------------------------------------------------------------
// R3 — 5 optional bodies: absent body (io.EOF) keeps the pre-existing default,
// malformed body is rejected instead of being swallowed.
// ---------------------------------------------------------------------------

type bind2881OptCase struct {
	key string
	// absent-body side: the pre-existing semantics must be preserved.
	method     string
	route      string
	path       func(fx bind2881FixtureData) string
	actor      func(fx bind2881FixtureData) testutil.TestActor
	handle     gin.HandlerFunc
	eofStatus  int
	eofCode    int
	eofMessage string
	eofCheck   func(t *testing.T, fx bind2881FixtureData, resp bind2881Response)
}

func bind2881OptionalCases() []bind2881OptCase {
	orderPath := func(prefix, suffix string) func(fx bind2881FixtureData) string {
		return func(fx bind2881FixtureData) string { return prefix + "/" + uuid.New().String() + suffix }
	}

	return []bind2881OptCase{
		{
			key: "ORDER_PAY", method: http.MethodPost, route: "/api/orders/:id/pay",
			path: orderPath("/api/orders", "/pay"), actor: bind2881FixtureData.customer, handle: PayOrder,
			eofStatus: http.StatusNotFound, eofCode: 40400, eofMessage: "未找到订单",
		},
		{
			key: "ORDER_RETURN", method: http.MethodPost, route: "/api/orders/:id/return",
			path: orderPath("/api/orders", "/return"), actor: bind2881FixtureData.customer, handle: ReturnOrder,
			eofStatus: http.StatusNotFound, eofCode: 40400, eofMessage: "未找到订单",
		},
		{
			key: "ORDER_STAFF_CANCEL", method: http.MethodPost, route: "/api/warehouse/orders/:id/staff-cancel",
			path: orderPath("/api/warehouse/orders", "/staff-cancel"), actor: bind2881FixtureData.staff, handle: StaffCancelOrder,
			eofStatus: http.StatusNotFound, eofCode: 40400, eofMessage: "order not found",
		},
		{
			key: "AUTH_CALLBACK", method: http.MethodPost, route: "/api/auth/callback",
			path:  func(fx bind2881FixtureData) string { return "/api/auth/callback" },
			actor: bind2881FixtureData.customer, handle: (&AuthHandler{}).Callback,
			eofStatus: http.StatusBadRequest, eofCode: 40002, eofMessage: "缺少微信登录凭证，请重新授权",
		},
		{
			key: "SETTLEMENT_CONFIRM", method: http.MethodPost, route: "/api/user/settlements/:id",
			path:  func(fx bind2881FixtureData) string { return "/api/user/settlements/" + fx.orderID },
			actor: bind2881FixtureData.customer, handle: (&UserSettlementHandler{}).ConfirmSettlement,
			eofStatus: http.StatusOK, eofCode: 20000, eofMessage: "结算已确认",
			eofCheck: func(t *testing.T, fx bind2881FixtureData, resp bind2881Response) {
				t.Helper()
				require.NotNil(t, fx.db)
				var settlement models.Settlement
				require.NoError(t, fx.db.Where("order_id = ?", fx.orderID).First(&settlement).Error,
					"absent body must still create the settlement")
				if settlement.RefundMethod != "prepaid" {
					t.Errorf("absent body must keep the prepaid default, got refund_method=%q", settlement.RefundMethod)
				}
			},
		},
	}
}

func TestBindMigration2881_OptionalBody(t *testing.T) {
	fx := bind2881Fixture(t)

	cases := bind2881OptionalCases()
	require.Len(t, cases, 5, "5 optional-body sites (#2881 §0)")

	total, eofDefault, badJSON, cjk, failed := 0, 0, 0, 0, 0

	for _, tc := range cases {
		tc := tc
		t.Run(tc.key, func(t *testing.T) {
			total++

			// ① absent body → io.EOF → pre-existing default semantics.
			eofResp := bind2881Call(t, tc.actor(fx), tc.method, tc.route, tc.path(fx), tc.handle, "")
			if eofResp.status != tc.eofStatus || eofResp.code != tc.eofCode || eofResp.message != tc.eofMessage {
				t.Errorf("%s: absent body = HTTP %d code %d message %q, want HTTP %d code %d message %q",
					tc.key, eofResp.status, eofResp.code, eofResp.message, tc.eofStatus, tc.eofCode, tc.eofMessage)
			} else {
				eofDefault++
			}
			if phrase, leaked := bind2881LeaksRawPhrase(eofResp.message); leaked || strings.HasPrefix(eofResp.message, "参数不合法") {
				t.Errorf("%s: absent body must not hit the bindmsg exit (phrase=%q message=%q)", tc.key, phrase, eofResp.message)
			}
			if tc.eofCheck != nil {
				tc.eofCheck(t, fx, eofResp)
			}

			// ② malformed body → 400 + 40002 + bindmsg (never swallowed).
			badResp := bind2881Call(t, tc.actor(fx), tc.method, tc.route, tc.path(fx), tc.handle, bind2881SyntaxBody)
			if badResp.status == http.StatusBadRequest && badResp.code == 40002 && badResp.message == bindmsg.SyntaxMessage {
				badJSON++
			} else {
				t.Errorf("%s: malformed body = HTTP %d code %d message %q, want 400/40002/%q",
					tc.key, badResp.status, badResp.code, badResp.message, bindmsg.SyntaxMessage)
			}
			if bind2881HasCJK(badResp.message) {
				cjk++
			} else {
				t.Errorf("%s: malformed-body message has no Chinese text: %q", tc.key, badResp.message)
			}
			if phrase, leaked := bind2881LeaksRawPhrase(badResp.message); leaked {
				t.Errorf("%s: malformed-body message leaks raw phrase %q: %q", tc.key, phrase, badResp.message)
			}
		})
	}

	if t.Failed() {
		failed = total
	}
	t.Logf("OPT_CASES=%d", total)
	t.Logf("OPT_EOF_DEFAULT=%d", eofDefault)
	t.Logf("OPT_BAD_JSON_40002=%d", badJSON)
	t.Logf("OPT_BINDMSG_CJK=%d", cjk)
	t.Logf("OPT_SUBTESTS_FAIL=%d", failed)
}
