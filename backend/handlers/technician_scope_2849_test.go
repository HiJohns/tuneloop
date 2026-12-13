package handlers

// #2849 R2/R3：技师域判定的请求级验收（不是源码 grep）。
//
// R2（权限面）：商户级技师（JWT fn 含 repair_technician、oid==tid==商户根）可对本商户
// 子树网点报价 / 接管 / 受理（含 AcceptRepair 受理维修完成）；跨商户一律拒绝；
// 存量网点技师（site_members 行）行为不变。
// R3（写入面）：网点域写入入口 + PUT /users/:id（含仅改 site_id 的 performSiteTransfer
// 派生行）不再产出技师（400 + 40002），且拒绝路径不调用 IAM、不落 site_members /
// staff_invites；2 个商户级正例保持放行。
//
// 机器可判定 token（scripts/verify-2849.sh r2/r3 逐行过滤成 artifact）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

func tok2849(name string, ok bool) {
	v := 0
	if ok {
		v = 1
	}
	fmt.Printf("%s=%d\n", name, v)
}

// iamWrites2849 统计 IAM **写**调用（用户创建 / 组织绑定），用于断言拒绝路径不触达 IAM。
type iamWrites2849 struct {
	userWrites int32
	orgBinds   int32
}

func newIAMMock2849(t *testing.T) *iamWrites2849 {
	t.Helper()
	c := &iamWrites2849{}
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2849", "expires_in": 7200, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			atomic.AddInt32(&c.userWrites, 1)
		}
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"user_id": uuid.New().String(), "status": "active"}})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			atomic.AddInt32(&c.userWrites, 1)
		}
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"user_id": uuid.New().String(), "status": "active"}})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			atomic.AddInt32(&c.orgBinds, 1)
		}
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{}})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-2849", "data": []interface{}{}})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	return c
}

type fixture2849 struct {
	db        *gorm.DB
	merchant  string // 商户根组织（JWT tid/oid）
	other     string // 他商户根组织
	site      string // 商户网点（site id）
	otherSite string // 他商户网点（site id）
	techSub   string // 商户级技师的 IAM sub（users.iam_sub）
	techUser  string // 商户级技师的本地 users.id
	legacySub string // 存量网点技师的 IAM sub
	adminSub  string // 商户管理员的 IAM sub
	adminUser string
	targetID  string // 网点域账号（R3 写入目标）
}

func setupFixture2849(t *testing.T) *fixture2849 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	f := &fixture2849{db: db}
	f.merchant = uuid.NewString()
	f.other = uuid.NewString()
	testfixtures.SeedTenantFK(t, db, f.merchant)
	testfixtures.SeedTenantFK(t, db, f.other)

	f.site = uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: f.site, TenantID: f.merchant, OrgID: uuid.NewString(), Name: "卡丹萨西铁营", Type: "normal", Status: "active",
	}).Error)
	f.otherSite = uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: f.otherSite, TenantID: f.other, OrgID: uuid.NewString(), Name: "他商户网点", Type: "normal", Status: "active",
	}).Error)

	// 商户级技师：JWT role=repair_technician，tid==oid==merchant；无 site_members 行。
	f.techSub = uuid.NewString()
	f.techUser = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: f.techUser, IAMSub: f.techSub, TenantID: f.merchant, OrgID: f.merchant,
		Username: "tech2849" + uuid.NewString()[:6], Name: "商户技师", Role: "repair_technician", Status: "active",
	}).Error)

	// 存量网点技师：site_members 行（ROLE=repair_technician）——行为必须保持。
	f.legacySub = uuid.NewString()
	legacyUser := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: legacyUser, IAMSub: f.legacySub, TenantID: f.merchant, OrgID: f.merchant,
		Username: "legacy2849" + uuid.NewString()[:6], Name: "存量网点技师", Role: "repair_technician", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: f.merchant, SiteID: f.site, UserID: legacyUser,
		Role: "repair_technician", Roles: []string{"repair_technician"},
	}).Error)

	// 商户管理员（写入入口的调用者）。
	f.adminSub = uuid.NewString()
	f.adminUser = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: f.adminUser, IAMSub: f.adminSub, TenantID: f.merchant, OrgID: f.merchant,
		Username: "admin2849" + uuid.NewString()[:6], Name: "商户管理员", Role: "ADMIN", Status: "active",
	}).Error)

	// 网点域账号（R3 的 PUT /users/:id 目标）。
	f.targetID = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: f.targetID, IAMSub: uuid.NewString(), TenantID: f.merchant, OrgID: uuid.NewString(),
		Username: "target2849" + uuid.NewString()[:6], Name: "网点员工", Role: "site_member", Status: "active",
	}).Error)
	// 目标账号归属 = 网点组织（R3 谓词依据）
	var site models.Site
	require.NoError(t, db.Where("id = ?", f.site).First(&site).Error)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.targetID).Update("org_id", site.OrgID).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: f.merchant, SiteID: f.site, UserID: f.targetID,
		Role: "site_member", Roles: []string{"site_member"},
	}).Error)
	return f
}

// router2849 的 fnRoles 对应 JWT `fn_roles` claim（#3257 D-12：技师能力只看功能角色）。
func router2849(t *testing.T, tenant, org, user, role string, fnRoles []string) *gin.Engine {
	t.Helper()
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenant, OrgID: org, UserID: user, Role: role, FunctionalRoles: fnRoles}.InjectContext(c.Request.Context()))
		c.Next()
	})
	userH := &UserStaffHandler{}
	memberH := NewSiteMemberHandler()
	repairH := NewRepairHandler()
	reqH := NewRepairRequestHandler()
	r.POST("/users", userH.CreateUser)
	r.PUT("/users/:id", userH.UpdateUser)
	r.POST("/sites/:id/members", memberH.AddMember)
	r.PUT("/sites/:id/members/:uid", memberH.UpdateMemberRole)
	r.POST("/sites/:id/members/apply", ApplySiteMembership)
	r.POST("/sites/:id/invites/send", SendStaffInvite)
	r.POST("/admin/merchants/:id/invites", InviteToMerchant)
	r.POST("/repair-requests/:id/quotes", SubmitQuote)
	r.POST("/repair/:id/takeover", repairH.TakeoverRepair)
	r.POST("/repair/:id/accept", repairH.AcceptRepair)
	r.POST("/repair-requests/:id/receive", reqH.Receive)
	return r
}

func do2849(r *gin.Engine, method, path string, body interface{}) *httptest.ResponseRecorder {
	var raw []byte
	if body != nil {
		raw, _ = json.Marshal(body)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func codeOf2849(w *httptest.ResponseRecorder) float64 {
	var resp map[string]interface{}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	if v, ok := resp["code"].(float64); ok {
		return v
	}
	return 0
}

// seedRepairCase2849 建一条维修请求 + 乐器（tenant=merchant，site 可指向他商户网点模拟
// 引用漂移，用于验证 merchantTechnicianCoversSite 的跨商户拒绝）。
func seedRepairCase2849(t *testing.T, db *gorm.DB, f *fixture2849, siteID string) (requestID, instrumentID string) {
	t.Helper()
	instrumentID = uuid.NewString()
	siteUUID, err := uuid.Parse(siteID)
	require.NoError(t, err)
	require.NoError(t, db.Create(&models.Instrument{
		ID: instrumentID, TenantID: f.merchant, SN: "SN2849" + uuid.NewString()[:8],
		CurrentSiteID: &siteUUID, StockStatus: "in_stock", RepairStatus: "repair_pending",
	}).Error)
	requestID = uuid.NewString()
	require.NoError(t, db.Create(&models.RepairRequest{
		ID: requestID, TenantID: f.merchant, SiteID: siteID,
		UserID: f.techSub, UserInstrumentID: uuid.NewString(), Status: models.RepairReqStatusShipping,
		Description: "无声音",
	}).Error)
	return requestID, instrumentID
}

func TestTechnicianScope2849Handlers(t *testing.T) {
	f := setupFixture2849(t)
	db := f.db
	mismatch := 0
	check := func(name string, got, want int) {
		ok := got == want
		tok2849(name, ok)
		if !ok {
			mismatch++
			t.Errorf("%s: http=%d want=%d", name, got, want)
		}
	}
	// checkResp 同时断言 HTTP 与业务 code（受理行要求 200/20000 与 403/40300）。
	checkResp := func(name string, w *httptest.ResponseRecorder, wantHTTP int, wantCode float64) {
		ok := w.Code == wantHTTP && codeOf2849(w) == wantCode
		tok2849(name, ok)
		if !ok {
			mismatch++
			t.Errorf("%s: http=%d code=%v want=%d/%v body=%s", name, w.Code, codeOf2849(w), wantHTTP, wantCode, w.Body.String())
		}
	}

	techRouter := router2849(t, f.merchant, f.merchant, f.techSub, "STAFF", []string{"repair_technician"})
	legacyRouter := router2849(t, f.merchant, f.merchant, f.legacySub, "repair_technician", nil)

	// --- 报价：同商户网点允许 / 他商户网点拒绝 ---
	reqID, _ := seedRepairCase2849(t, db, f, f.site)
	w := do2849(techRouter, http.MethodPost, "/repair-requests/"+reqID+"/quotes", map[string]interface{}{
		"material_fee": 10, "service_fee": 20, "logistics_fee": 0, "duration": "1d", "comment": "ok",
	})
	check("QUOTE_SAME_MERCHANT_ALLOW", w.Code, http.StatusOK)

	crossReq, _ := seedRepairCase2849(t, db, f, f.otherSite)
	w = do2849(techRouter, http.MethodPost, "/repair-requests/"+crossReq+"/quotes", map[string]interface{}{
		"material_fee": 10, "service_fee": 20, "logistics_fee": 0, "duration": "1d", "comment": "ok",
	})
	check("QUOTE_CROSS_MERCHANT_DENY", w.Code, http.StatusForbidden)

	// --- 接管：同商户网点允许 / 他商户网点拒绝 ---
	_, instID := seedRepairCase2849(t, db, f, f.site)
	w = do2849(techRouter, http.MethodPost, "/repair/"+instID+"/takeover", nil)
	check("TAKEOVER_SAME_MERCHANT_ALLOW", w.Code, http.StatusOK)

	_, crossInst := seedRepairCase2849(t, db, f, f.otherSite)
	w = do2849(techRouter, http.MethodPost, "/repair/"+crossInst+"/takeover", nil)
	check("TAKEOVER_CROSS_MERCHANT_DENY", w.Code, http.StatusForbidden)

	// --- 受理（维修请求收货）：同商户网点允许 / 他商户网点拒绝 ---
	accReq, _ := seedRepairCase2849(t, db, f, f.site)
	w = do2849(techRouter, http.MethodPost, "/repair-requests/"+accReq+"/receive", nil)
	check("REQ_ACCEPT_SAME_MERCHANT_ALLOW", w.Code, http.StatusOK)

	crossAcc, _ := seedRepairCase2849(t, db, f, f.otherSite)
	w = do2849(techRouter, http.MethodPost, "/repair-requests/"+crossAcc+"/receive", nil)
	check("REQ_ACCEPT_CROSS_MERCHANT_DENY", w.Code, http.StatusForbidden)

	// --- 受理（AcceptRepair：repair_completed → 可用）：商户级技师对本商户网点放行 /
	//     他商户网点拒绝（Round 2 Audit Bug 2：merchantTechnicianCoversSite 分支零断言）。
	_, acceptInst := seedRepairCase2849(t, db, f, f.site)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", acceptInst).
		Updates(map[string]interface{}{"repair_status": "repair_completed", "repair_worker_id": nil}).Error)
	w = do2849(techRouter, http.MethodPost, "/repair/"+acceptInst+"/accept", nil)
	checkResp("ACCEPT_REPAIR_SAME_MERCHANT_ALLOW", w, http.StatusOK, 20000)

	_, crossAcceptInst := seedRepairCase2849(t, db, f, f.otherSite)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", crossAcceptInst).
		Updates(map[string]interface{}{"repair_status": "repair_completed", "repair_worker_id": nil}).Error)
	w = do2849(techRouter, http.MethodPost, "/repair/"+crossAcceptInst+"/accept", nil)
	checkResp("ACCEPT_REPAIR_CROSS_MERCHANT_DENY", w, http.StatusForbidden, 40300)

	// --- 存量网点技师：报价路径保持可用（不得回归） ---
	legacyReq, _ := seedRepairCase2849(t, db, f, f.site)
	w = do2849(legacyRouter, http.MethodPost, "/repair-requests/"+legacyReq+"/quotes", map[string]interface{}{
		"material_fee": 10, "service_fee": 20, "logistics_fee": 0, "duration": "1d", "comment": "ok",
	})
	check("LEGACY_SITE_TECH_ALLOW", w.Code, http.StatusOK)

	fmt.Printf("R2_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("R2 mismatch=%d", mismatch)
	}
}

func TestTechnicianWritePath2849(t *testing.T) {
	f := setupFixture2849(t)
	db := f.db
	iam := newIAMMock2849(t)
	adminRouter := router2849(t, f.merchant, f.merchant, f.adminSub, "ADMIN", nil)
	mismatch := 0

	deny := func(name string, w *httptest.ResponseRecorder) {
		ok := w.Code == http.StatusBadRequest && codeOf2849(w) == 40002
		tok2849(name, ok)
		if !ok {
			mismatch++
			t.Errorf("%s: http=%d code=%v body=%s", name, w.Code, codeOf2849(w), w.Body.String())
		}
	}
	allow := func(name string, w *httptest.ResponseRecorder, want int) {
		ok := w.Code == want && codeOf2849(w) == 20000
		tok2849(name, ok)
		if !ok {
			mismatch++
			t.Errorf("%s: http=%d code=%v body=%s", name, w.Code, codeOf2849(w), w.Body.String())
		}
	}

	beforeSiteTech := countSiteTech2849(t, db)

	// 1) POST /api/users：site_staff + role=repair_technician
	w := do2849(adminRouter, http.MethodPost, "/users", map[string]interface{}{
		"username": "site9" + uuid.NewString()[:6], "name": "网点技师", "site_id": f.site,
		"role": "repair_technician", "user_type": "site_staff", "auto_generate": true,
	})
	deny("SITE_STAFF_TECH_DENY", w)

	// 2) POST /sites/:id/members：主角色技师
	w = do2849(adminRouter, http.MethodPost, "/sites/"+f.site+"/members", map[string]interface{}{
		"user_id": f.targetID, "role": "repair_technician",
	})
	// target 已是本网点成员 → 先移除以触达守卫（守卫在成员计数之后、IAM 之前）
	require.NoError(t, db.Where("site_id = ? AND user_id = ?", f.site, f.targetID).Delete(&models.SiteMember{}).Error)
	w = do2849(adminRouter, http.MethodPost, "/sites/"+f.site+"/members", map[string]interface{}{
		"user_id": f.targetID, "role": "repair_technician",
	})
	deny("SITE_ADD_MEMBER_TECH_DENY", w)

	// 3) POST /sites/:id/members：user_ids 的 roles 集合含技师
	otherUser := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: otherUser, IAMSub: uuid.NewString(), TenantID: f.merchant, OrgID: f.merchant,
		Username: "set2849" + uuid.NewString()[:6], Name: "集合用户", Role: "site_member", Status: "active",
	}).Error)
	w = do2849(adminRouter, http.MethodPost, "/sites/"+f.site+"/members", map[string]interface{}{
		"user_ids": []map[string]interface{}{{"user_id": otherUser, "role": "site_member", "roles": []string{"site_member", "repair_technician"}}},
	})
	deny("SITE_ADD_MEMBER_ROLESET_TECH_DENY", w)

	// 4) PUT /sites/:id/members/:uid 改派技师
	w = do2849(adminRouter, http.MethodPut, "/sites/"+f.site+"/members/"+f.targetID, map[string]interface{}{
		"role": "repair_technician",
	})
	deny("SITE_ROLE_PUT_TECH_DENY", w)

	// 5) POST /sites/:id/members/apply 加入申请（技师）
	w = do2849(adminRouter, http.MethodPost, "/sites/"+f.site+"/members/apply", map[string]interface{}{
		"identifier": "apply2849@example.com", "role": "repair_technician",
	})
	deny("SITE_APPLY_TECH_DENY", w)

	// 6) POST /sites/:id/invites/send 网点级技师邀请
	w = do2849(adminRouter, http.MethodPost, "/sites/"+f.site+"/invites/send", map[string]interface{}{
		"identifier": "invite2849@example.com", "role": "repair_technician",
	})
	deny("SITE_INVITE_SEND_TECH_DENY", w)

	// 7) PUT /users/:id：目标账号归属网点域 → 改派技师拒绝
	w = do2849(adminRouter, http.MethodPut, "/users/"+f.targetID, map[string]interface{}{
		"role": "repair_technician",
	})
	deny("SITE_USER_PUT_TECH_DENY", w)

	// 7b) PUT /users/:id 仅发 site_id（不改 role）：商户级技师（无 site_members 行、org=商户根）
	//     不得被 performSiteTransfer 的派生行落成网点级技师（Round 2 Audit Bug 1）——
	//     400 + 40002 + 中文文案，且在 IAM / 本地写入之前拒绝。
	w = do2849(adminRouter, http.MethodPut, "/users/"+f.techUser, map[string]interface{}{
		"site_id": f.site,
	})
	transferDenied := w.Code == http.StatusBadRequest && codeOf2849(w) == 40002 &&
		strings.Contains(w.Body.String(), services.SiteScopeTechnicianMessage)
	tok2849("SITE_USER_TRANSFER_TECH_DENY", transferDenied)
	if !transferDenied {
		mismatch++
		t.Errorf("SITE_USER_TRANSFER_TECH_DENY: http=%d code=%v body=%s", w.Code, codeOf2849(w), w.Body.String())
	}
	var techSiteRows int64
	require.NoError(t, db.Model(&models.SiteMember{}).Where("user_id = ?", f.techUser).Count(&techSiteRows).Error)
	require.EqualValues(t, 0, techSiteRows, "被拒的网点转移不得落 site_members 行")

	// 拒绝路径不得触达 IAM / 不得新增技师行
	require.EqualValues(t, 0, atomic.LoadInt32(&iam.userWrites), "拒绝路径不得创建 IAM 用户")
	require.EqualValues(t, 0, atomic.LoadInt32(&iam.orgBinds), "拒绝路径不得绑定 IAM 组织")
	require.Equal(t, beforeSiteTech, countSiteTech2849(t, db), "拒绝路径不得新增技师 site_members 行")
	var techInvites int64
	require.NoError(t, db.Model(&models.StaffInvite{}).
		Where("role = ? AND site_id IS NOT NULL", "repair_technician").Count(&techInvites).Error)
	require.EqualValues(t, 0, techInvites, "拒绝路径不得新增网点级技师邀请")

	// 8) 正例：user_type=repair_technician 创建商户级技师 → 200 + 20000
	w = do2849(adminRouter, http.MethodPost, "/users", map[string]interface{}{
		"username": "merchanttech" + uuid.NewString()[:6], "name": "商户技师", "user_type": "repair_technician",
		"auto_generate": true,
	})
	allow("MERCHANT_TECH_CREATE_ALLOW", w, http.StatusOK)

	// 9) 正例：商户级技师邀请（kind=repair_technician、site_id IS NULL）→ 201 + 20100
	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: f.merchant, OrgID: f.merchant, AdminUID: uuid.NewString(), Name: "卡丹萨", Status: "active",
	}).Error)
	w = do2849(adminRouter, http.MethodPost, "/admin/merchants/"+merchantID+"/invites", map[string]interface{}{
		"identifier": "merchant-tech2849@example.com", "kind": "repair_technician",
	})
	okAllow := w.Code == http.StatusCreated && codeOf2849(w) == 20100
	tok2849("MERCHANT_INVITE_TECH_ALLOW", okAllow)
	if !okAllow {
		mismatch++
		t.Errorf("MERCHANT_INVITE_TECH_ALLOW: http=%d code=%v body=%s", w.Code, codeOf2849(w), w.Body.String())
	}

	fmt.Printf("R3_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("R3 mismatch=%d", mismatch)
	}
}

func countSiteTech2849(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.SiteMember{}).Where("role = ?", "repair_technician").Count(&n).Error)
	return n
}
