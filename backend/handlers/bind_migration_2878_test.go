package handlers

// #2878 S2：维修族 20 处手写绑定分支迁移样板（#2863 子单）。
//
// 口径（Accepted Plan §0/§3/§4）：
//   - 20 个站点：绑定失败一律 400 + 40002 + bindmsg 文案（用户面中文），不得出现
//     err.Error() 原文（invalid character / cannot unmarshal / Field validation …）；
//   - 6 处登记的业务支保持 40002 + 逐字中文可行动文案；
//   - F1（instrument_create_test 的 level_id）是业务校验，保持 40001 + 原文案（不翻转）。
//
// 机器可判定 token（scripts/verify-2878.sh r1/r2 逐行过滤成 artifact）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

const malformedBody2878 = "{\"probe\":\"\x17\"}"

func tok2878(format string, args ...interface{}) { fmt.Printf(format+"\n", args...) }

func hasCJK2878(s string) bool {
	for _, r := range s {
		if r >= 0x4e00 && r <= 0x9fff {
			return true
		}
	}
	return false
}

func hasASCII2878(s string) bool {
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			return true
		}
	}
	return false
}

var rawPhrases2878 = []string{"invalid character", "cannot unmarshal", "Field validation", "json:", "EOF", "invalid request", "invalid parameters"}

type bindCase2878 struct {
	key     string
	method  string
	path    string
	body    string
	goField string // 非空 = 由 FieldLabel 派生；空 = 语法错误消息
	suffix  string // 不能为空 / 取值不在允许范围内
	scope   string // 非空 = 走 FieldLabelScoped（端点 scoped 称呼）
}

type bindFixture2878 struct {
	tenantID   string
	orgID      string
	userID     string // actor iam_sub
	instrument string
	siteID     string
	reqTransit string
	reqRequote string
	reqPlain   string
}

func setupBindFixture2878(t *testing.T) *bindFixture2878 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	f := &bindFixture2878{tenantID: uuid.NewString(), orgID: uuid.NewString(), userID: uuid.NewString()}
	testfixtures.SeedTenantFK(t, db, f.tenantID)

	siteOrg := uuid.NewString()
	f.siteID = uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: f.siteID, TenantID: f.tenantID, OrgID: siteOrg, Name: "S2878", Type: "normal", Status: "active",
	}).Error)
	actorLocalID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: actorLocalID, IAMSub: f.userID, TenantID: f.tenantID, OrgID: f.orgID,
		Username: "actor2878" + uuid.NewString()[:6], Name: "actor", Role: "ADMIN", Status: "active",
	}).Error)
	// TransitProcess（site_member）/ Requote（repair_technician）的成员校验需要 site_members 行。
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: f.tenantID, SiteID: f.siteID, UserID: actorLocalID,
		Role: "repair_technician", Roles: []string{"site_admin", "site_member", "repair_technician"},
	}).Error)

	f.instrument = uuid.NewString()
	siteUUID, err := uuid.Parse(f.siteID)
	require.NoError(t, err)
	// #3241 D6/D9: by-ID writes are gated by the instrument visibility predicate,
	// so the fixture row must carry the same org/site columns production writes
	// (CreateInstrument derives them from the request site). Assertions unchanged.
	require.NoError(t, db.Create(&models.Instrument{
		ID: f.instrument, TenantID: f.tenantID, OrgID: &f.orgID, SiteID: &siteUUID,
		SN:            "SN2878" + uuid.NewString()[:6],
		CurrentSiteID: &siteUUID, StockStatus: "in_stock", RepairStatus: "repair_in_progress",
	}).Error)

	mkReq := func(status string, controlled bool) string {
		id := uuid.NewString()
		req := models.RepairRequest{
			ID: id, TenantID: f.tenantID, SiteID: f.siteID, UserID: f.userID,
			UserInstrumentID: uuid.NewString(), Status: status, MerchantType: "full",
			Description: "2878",
		}
		if controlled {
			req.MerchantType = models.MerchantTypeControlled
			transit := f.siteID
			req.TransitSiteID = &transit
			req.ControlledSiteID = &transit
		}
		require.NoError(t, db.Create(&req).Error)
		return id
	}
	f.reqTransit = mkReq(models.RepairReqStatusTransitProcessing, true)
	f.reqRequote = mkReq(models.RepairReqStatusRepairing, false)
	f.reqPlain = mkReq(models.RepairReqStatusShipping, false)
	return f
}

func (f *bindFixture2878) router(t *testing.T) *gin.Engine {
	t.Helper()
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.userID, Role: "ADMIN"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	repaH := NewRepairHandler()
	reqH := NewRepairRequestHandler()
	r.POST("/instruments", CreateInstrument)
	r.PUT("/instruments/:id", UpdateInstrument)
	r.PUT("/instruments/batch/status", BatchUpdateInstrumentStatus)
	r.PUT("/instruments/:id/sort", SortInstrument)
	r.POST("/instruments/batch-import", ExecuteBatchImport)
	r.PUT("/repair-requests/:id/tracking", reqH.UpdateTracking)
	r.POST("/repair-requests/:id/records", reqH.AddRecord)
	r.POST("/repair-requests/:id/transit-process", reqH.TransitProcess)
	r.POST("/repair-requests/:id/transit-relay", reqH.TransitRelay)
	r.PUT("/repair-requests/:id/return-shipping", reqH.ReturnShipping)
	r.POST("/repair-requests/:id/requote", reqH.Requote)
	r.POST("/repair/:id/reject", repaH.RejectRepair)
	r.POST("/repair/:id/reassign", repaH.ReassignRepair)
	r.POST("/repair/:id/records", repaH.AddRecord)
	r.POST("/repair-appeals", CreateAppeal)
	r.POST("/repair-appeals/:id/review", ReviewAppeal)
	r.POST("/repair-appeals/:id/forward", ForwardAppeal)
	r.PUT("/config/repair/single", SetRepairSetting)
	r.PUT("/sites/:id/config/shipping-fee", SetSiteShippingFee)
	r.PUT("/config/repair/check-fee", SetCheckFee)
	return r
}

func do2878(r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func codeOf2878(w *httptest.ResponseRecorder) (int, string) {
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	code := 0
	if v, ok := resp["code"].(float64); ok {
		code = int(v)
	}
	msg, _ := resp["message"].(string)
	return code, msg
}

func TestBindMigration2878_BindFailure(t *testing.T) {
	f := setupBindFixture2878(t)
	r := f.router(t)

	cases := []bindCase2878{
		{key: "INSTRUMENT_CREATE", method: http.MethodPost, path: "/instruments", body: `{}`, goField: "CategoryID", suffix: "不能为空"},
		{key: "INSTRUMENT_UPDATE", method: http.MethodPut, path: "/instruments/" + f.instrument, body: malformedBody2878},
		{key: "INSTRUMENT_BATCH_STATUS", method: http.MethodPut, path: "/instruments/batch/status", body: `{}`, goField: "IDs", suffix: "不能为空"},
		{key: "INSTRUMENT_SORT", method: http.MethodPut, path: "/instruments/" + f.instrument + "/sort", body: `{"direction":"sideways"}`, goField: "Direction", suffix: "取值不在允许范围内"},
		{key: "INSTRUMENT_BATCH_IMPORT", method: http.MethodPost, path: "/instruments/batch-import", body: `{}`, goField: "SessionID", suffix: "不能为空", scope: "instrument_batch_import"},
		{key: "REPAIR_TRACKING", method: http.MethodPut, path: "/repair-requests/" + f.reqPlain + "/tracking", body: malformedBody2878},
		{key: "REPAIR_REQUEST_ADD_RECORD", method: http.MethodPost, path: "/repair-requests/" + f.reqPlain + "/records", body: malformedBody2878},
		{key: "REPAIR_TRANSIT_PROCESS", method: http.MethodPost, path: "/repair-requests/" + f.reqTransit + "/transit-process", body: malformedBody2878},
		{key: "REPAIR_TRANSIT_RELAY", method: http.MethodPost, path: "/repair-requests/" + f.reqPlain + "/transit-relay", body: malformedBody2878},
		{key: "REPAIR_RETURN_SHIPPING", method: http.MethodPut, path: "/repair-requests/" + f.reqPlain + "/return-shipping", body: malformedBody2878},
		{key: "REPAIR_REQUOTE", method: http.MethodPost, path: "/repair-requests/" + f.reqRequote + "/requote", body: malformedBody2878},
		{key: "REPAIR_REJECT", method: http.MethodPost, path: "/repair/" + f.instrument + "/reject", body: malformedBody2878},
		{key: "REPAIR_REASSIGN", method: http.MethodPost, path: "/repair/" + f.instrument + "/reassign", body: malformedBody2878},
		{key: "REPAIR_ADD_RECORD", method: http.MethodPost, path: "/repair/" + f.instrument + "/records", body: malformedBody2878},
		{key: "APPEAL_CREATE", method: http.MethodPost, path: "/repair-appeals", body: malformedBody2878},
		{key: "APPEAL_REVIEW", method: http.MethodPost, path: "/repair-appeals/" + uuid.NewString() + "/review", body: `{}`, goField: "DesensitizedDesc", suffix: "不能为空"},
		{key: "APPEAL_FORWARD", method: http.MethodPost, path: "/repair-appeals/" + uuid.NewString() + "/forward", body: `{}`, goField: "ForwardedTo", suffix: "不能为空"},
		{key: "CONFIG_SET_REPAIR_SETTING", method: http.MethodPut, path: "/config/repair/single", body: malformedBody2878},
		{key: "CONFIG_SITE_SHIPPING_FEE", method: http.MethodPut, path: "/sites/" + f.siteID + "/config/shipping-fee", body: malformedBody2878},
		{key: "CONFIG_CHECK_FEE", method: http.MethodPut, path: "/config/repair/check-fee", body: malformedBody2878},
	}

	statusOK, codeOK, msgOK, leak, cjk, fails := 0, 0, 0, 0, 0, 0
	for _, c := range cases {
		want := bindmsg.SyntaxMessage
		if c.goField != "" {
			label := bindmsg.FieldLabel(c.goField)
			if c.scope != "" {
				label = bindmsg.FieldLabelScoped(c.scope, c.goField)
			}
			want = "参数不合法：" + label + c.suffix
		}
		w := do2878(r, c.method, c.path, c.body)
		code, msg := codeOf2878(w)
		if w.Code == http.StatusBadRequest {
			statusOK++
		} else {
			fails++
			t.Errorf("%s: http=%d want=400", c.key, w.Code)
		}
		if code == 40002 {
			codeOK++
		} else {
			fails++
			t.Errorf("%s: code=%d want=40002", c.key, code)
		}
		if msg == want {
			msgOK++
		} else {
			fails++
			t.Errorf("%s: message=%q want=%q", c.key, msg, want)
		}
		for _, p := range rawPhrases2878 {
			if strings.Contains(strings.ToLower(msg), strings.ToLower(p)) {
				leak++
				t.Errorf("%s: message leaks raw wording: %q", c.key, msg)
				break
			}
		}
		if hasCJK2878(msg) {
			cjk++
		} else {
			fails++
			t.Errorf("%s: message is not Chinese: %q", c.key, msg)
		}
	}

	tok2878("BIND_CASES=%d", len(cases))
	tok2878("BIND_400=%d", statusOK)
	tok2878("BIND_40002=%d", codeOK)
	tok2878("BIND_MSG_FROM_BINDMSG=%d", msgOK)
	tok2878("BIND_ERRTEXT_LEAK=%d", leak)
	tok2878("BIND_CJK=%d", cjk)
	tok2878("BIND_SUBTESTS_FAIL=%d", fails)
	if fails != 0 {
		t.Fatalf("bind failure matrix fails=%d", fails)
	}
}

func TestBindMigration2878_BusinessBranch(t *testing.T) {
	f := setupBindFixture2878(t)
	r := f.router(t)

	cases := []struct {
		key    string
		method string
		path   string
		body   string
		want   string
		code   int
	}{
		{"BIZ_CASE_TRACKING", http.MethodPut, "/repair-requests/" + f.reqPlain + "/tracking", `{}`, "请填写物流单号", 40002},
		{"BIZ_CASE_RETURN_SHIPPING", http.MethodPut, "/repair-requests/" + f.reqPlain + "/return-shipping", `{}`, "请填写发回物流单号", 40002},
		{"BIZ_CASE_ADD_RECORD", http.MethodPost, "/repair-requests/" + f.reqPlain + "/records", `{"comment":""}`, "请至少填写记录内容、照片或视频之一", 40002},
		{"BIZ_CASE_REJECT", http.MethodPost, "/repair/" + f.instrument + "/reject", `{}`, "请填写记录内容", 40002},
		{"BIZ_CASE_REASSIGN", http.MethodPost, "/repair/" + f.instrument + "/reassign", `{}`, "请选择维修师傅", 40002},
		{"BIZ_CASE_CONFIG_KEY", http.MethodPut, "/config/repair/single", `{"value":"x"}`, "请填写配置项", 40002},
		// F1：合法 JSON 只缺 level_id → 业务校验，保持 40001 + 原文案（不翻转）。
		{"F1_LEVEL_ID", http.MethodPost, "/instruments", `{"category_id":"` + uuid.NewString() + `","sn":"F1-2878"}`, "level_id is required", 40001},
	}

	ok, prefix, cjk, exact, f1kept := 0, 0, 0, 0, 0
	fails := 0
	for _, c := range cases {
		w := do2878(r, c.method, c.path, c.body)
		code, msg := codeOf2878(w)
		if strings.HasPrefix(c.key, "F1_") {
			kept := w.Code == http.StatusBadRequest && code == c.code && msg == c.want
			if kept {
				f1kept = 1
			} else {
				fails++
				t.Errorf("%s: http=%d code=%d msg=%q want 40001/%q", c.key, w.Code, code, msg, c.want)
			}
			continue
		}
		if code == 40002 {
			ok++
		} else {
			fails++
			t.Errorf("%s: code=%d want=40002", c.key, code)
		}
		if strings.HasPrefix(msg, "参数不合法：") {
			prefix++
			t.Errorf("%s: business branch must not use bindmsg wording: %q", c.key, msg)
		}
		if hasCJK2878(msg) {
			cjk++
		}
		if msg == c.want {
			exact++
		} else {
			fails++
			t.Errorf("%s: message=%q want=%q", c.key, msg, c.want)
		}
	}

	tok2878("BIZ_CASES=%d", 6)
	tok2878("BIZ_40002=%d", ok)
	tok2878("BIZ_BINDMSG_PREFIX=%d", prefix)
	tok2878("BIZ_CJK=%d", cjk)
	tok2878("BIZ_MSG_EXACT=%d", exact)
	tok2878("F1_LEVEL_ID_ASSERT_KEPT=%d", f1kept)
	if fails != 0 || ok != 6 || exact != 6 || cjk != 6 || prefix != 0 || f1kept != 1 {
		t.Fatalf("business branch matrix fails=%d ok=%d exact=%d cjk=%d prefix=%d f1=%d", fails, ok, exact, cjk, prefix, f1kept)
	}
}
