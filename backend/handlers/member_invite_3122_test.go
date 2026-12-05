package handlers

// #3122 网点管理员「添加成员」：结构化申请 + 审批即建号 + 角色镜像。
//
// R1 申请契约：结构化字段落 request_payload（不含密码）、必填/枚举/唯一/去重负例；
// R2 审批即建号：复用 addMembersCore（IAM 建号 + site_members + 初始密码），
//    并发抢占 40910、失败回滚为待审批、存量（request_payload 为空）保持发邀请；
// R3 角色镜像：users.role/roles 与 site_members.role 同源派生（不再硬编码 site_member）。
//
// mock IAM 与 #2788 同口径（直接激活走 skip_activation，角色模板分配返回 200）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// iam3122 是 beaconiam 的最小替身：建号、绑定、角色模板分配。
type iam3122 struct {
	mu         sync.Mutex
	failCreate bool
	created    int
	lastCreate map[string]interface{}
}

func (f *iam3122) setFailCreate(v bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.failCreate = v
}

type staff3122Fixture struct {
	router   *gin.Engine
	db       *gorm.DB
	tenantID string
	siteID   string
	siteOrg  string
	adminID  string
	fake     *iam3122
}

func setupMemberInvite3122(t *testing.T) staff3122Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID := uuid.New().String()
	siteOrg := uuid.New().String()
	siteID := uuid.New().String()
	adminID := uuid.New().String()

	testfixtures.SeedTenantFK(t, db, tenantID)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: tenantID,
		AdminUID: adminID, Name: "卡丹萨3122", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: siteOrg, Name: "海淀门店", Type: "normal", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: adminID, IAMSub: adminID, TenantID: tenantID, OrgID: tenantID,
		Username: "merchant3122", Name: "商户管理员", Role: "OWNER", Status: "active",
	}).Error)

	fake := &iam3122{}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t3122", "expires_in": 7200, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet { // CreateOrGetUser 的冲突预检
			writeJSON(w, map[string]interface{}{"data": []interface{}{}})
			return
		}
		fake.mu.Lock()
		fail := fake.failCreate
		fake.mu.Unlock()
		if fail {
			w.WriteHeader(http.StatusInternalServerError)
			writeJSON(w, map[string]interface{}{"error": "iam unavailable"})
			return
		}
		body := map[string]interface{}{}
		_ = json.NewDecoder(r.Body).Decode(&body)
		fake.mu.Lock()
		fake.lastCreate = body
		fake.created++
		fake.mu.Unlock()
		status := "pending"
		if skip, _ := body["skip_activation"].(bool); skip {
			status = "active"
		}
		writeJSON(w, map[string]interface{}{"user_id": uuid.New().String(), "status": status})
	})
	// PUT /api/v1/organizations/{org}/users/{uid}/bind
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
	})
	// POST /api/v1/users/{uid}/roles
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"success": true})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if bytes.Contains([]byte(r.URL.Path), []byte("role-templates")) {
			writeJSON(w, []map[string]string{
				{"id": "tmpl-3122-site-member", "code": "site_member"},
				{"id": "tmpl-3122-site-admin", "code": "site_admin"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "mock-ns-3122"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: adminID, Role: "OWNER"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.POST("/api/sites/:id/members/apply", ApplySiteMembership)
	router.POST("/api/sites/:id/members", NewSiteMemberHandler().AddMember)
	router.GET("/api/admin/invites", ListMerchantInvites)
	router.POST("/api/admin/invites/:id/approve", ApproveInvite)

	return staff3122Fixture{
		router: router, db: db, tenantID: tenantID, siteID: siteID, siteOrg: siteOrg,
		adminID: adminID, fake: fake,
	}
}

func post3122(t *testing.T, r *gin.Engine, path string, body interface{}) (int, map[string]interface{}) {
	t.Helper()
	var reader *bytes.Reader
	switch v := body.(type) {
	case nil:
		reader = bytes.NewReader(nil)
	case string:
		reader = bytes.NewReader([]byte(v))
	default:
		b, err := json.Marshal(v)
		require.NoError(t, err)
		reader = bytes.NewReader(b)
	}
	req := httptest.NewRequest(http.MethodPost, path, reader)
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// applyBody3122 返回一份完整申请体（#3122 契约 8 字段，不含密码）。
func applyBody3122(overrides map[string]interface{}) map[string]interface{} {
	suffix := strings.ReplaceAll(uuid.New().String()[:8], "-", "")
	body := map[string]interface{}{
		"name":     "张三",
		"username": "zhangsan" + suffix,
		"email":    "zhangsan" + suffix + "@example.com",
		"phone":    "138" + fmt.Sprintf("%08d", 31220000+len(suffix)),
		"position": "店员",
		"bio":      "<p>五年门店经验</p>",
		"role":     "site_admin",
		"note":     "海淀门店补一名管理员",
	}
	for k, v := range overrides {
		body[k] = v
	}
	return body
}

// ---------------------------------------------------------------------------
// R1 — 申请契约（结构化字段 + 必填/枚举/唯一/去重负例 + payload 无密码）
// ---------------------------------------------------------------------------
func TestMemberInvite3122_ApplyContract(t *testing.T) {
	fx := setupMemberInvite3122(t)
	applyPath := "/api/sites/" + fx.siteID + "/members/apply"

	body := applyBody3122(nil)
	code, resp := post3122(t, fx.router, applyPath, body)
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])
	t.Logf("APPLY_CREATE_CODE=%d", int(resp["code"].(float64)))

	var inv models.StaffInvite
	require.NoError(t, fx.db.Where("tenant_id = ? AND site_id = ?", fx.tenantID, fx.siteID).First(&inv).Error)
	require.Equal(t, "pending_approval", inv.Status)
	require.NotEmpty(t, inv.RequestPayload, "结构化申请必须落 request_payload")

	var payload map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(inv.RequestPayload), &payload))
	t.Logf("APPLY_PAYLOAD_NAME_OK=%d", b2i(payload["name"] == body["name"]))
	t.Logf("APPLY_PAYLOAD_USERNAME_OK=%d", b2i(payload["username"] == body["username"]))
	t.Logf("APPLY_PAYLOAD_POSITION_OK=%d", b2i(payload["position"] == body["position"]))
	t.Logf("APPLY_PAYLOAD_ROLE_OK=%d", b2i(payload["role"] == "site_admin" && inv.Role == "site_admin"))
	// 负例：密码不得进 request_payload（D2：申请表不收集密码明文）
	_, hasPassword := payload["password"]
	t.Logf("APPLY_PAYLOAD_HAS_PASSWORD=%d", b2i(hasPassword))

	// 必填负例：缺姓名 / 缺登录名 / 缺手机号 → 40002（不得落库成功）
	_, r1 := post3122(t, fx.router, applyPath, applyBody3122(map[string]interface{}{"name": "  "}))
	t.Logf("APPLY_MISSING_NAME=%d", int(r1["code"].(float64)))
	assert.EqualValues(t, 40002, r1["code"])

	_, r2 := post3122(t, fx.router, applyPath, applyBody3122(map[string]interface{}{"username": ""}))
	t.Logf("APPLY_MISSING_USERNAME=%d", int(r2["code"].(float64)))
	assert.EqualValues(t, 40002, r2["code"])

	_, r3 := post3122(t, fx.router, applyPath, applyBody3122(map[string]interface{}{"phone": ""}))
	t.Logf("APPLY_MISSING_PHONE=%d", int(r3["code"].(float64)))
	assert.EqualValues(t, 40002, r3["code"])

	// 枚举负例：技师角色不进网点申请
	_, r4 := post3122(t, fx.router, applyPath, applyBody3122(map[string]interface{}{"role": "repair_technician"}))
	t.Logf("APPLY_BAD_ROLE=%d", int(r4["code"].(float64)))
	assert.EqualValues(t, 40002, r4["code"])

	// 全站唯一负例：已存在的登录名（跨商户也不可用）→ 40900
	dupUsername := "taken" + strings.ReplaceAll(uuid.New().String()[:8], "-", "")
	require.NoError(t, fx.db.Create(&models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(), TenantID: uuid.New().String(),
		OrgID: uuid.New().String(), Username: dupUsername, Name: "已有账号",
		Role: "customer", Status: "active",
	}).Error)
	_, r5 := post3122(t, fx.router, applyPath, applyBody3122(map[string]interface{}{"username": dupUsername}))
	t.Logf("APPLY_DUP_GLOBAL=%d", int(r5["code"].(float64)))
	assert.EqualValues(t, 40900, r5["code"], "resp=%v", r5)

	// 去重负例：同网点同一个人再次提交 → 40900
	_, r6 := post3122(t, fx.router, applyPath, applyBody3122(map[string]interface{}{
		"username": body["username"], "phone": body["phone"], "email": body["email"],
	}))
	t.Logf("APPLY_DUP_PENDING=%d", int(r6["code"].(float64)))
	assert.EqualValues(t, 40900, r6["code"], "resp=%v", r6)
}

// ---------------------------------------------------------------------------
// R2 — 审批即建号（初始密码、状态、并发、失败回滚、存量兼容）
// ---------------------------------------------------------------------------

// seedApply3122 直接落一条 pending_approval 申请（可选择是否带结构化 payload）。
func seedApply3122(t *testing.T, fx staff3122Fixture, role, payload string) models.StaffInvite {
	t.Helper()
	siteID := fx.siteID
	identifier := phone3122()
	if payload != "" {
		var p models.StaffInviteRequestPayload
		require.NoError(t, json.Unmarshal([]byte(payload), &p))
		if p.Phone != "" {
			identifier = p.Phone
		}
	}
	inv := models.StaffInvite{
		TenantID:          fx.tenantID,
		OrgID:             fx.siteOrg,
		SiteID:            &siteID,
		Kind:              "site_member",
		Role:              role,
		Status:            "pending_approval",
		Code:              newInviteCode(),
		RequestPayload:    payload,
		InviteeName:       "张三",
		InviteeIdentifier: identifier,
	}
	require.NoError(t, fx.db.Create(&inv).Error)
	return inv
}

func payload3122(t *testing.T, role string) string {
	t.Helper()
	suffix := strings.ReplaceAll(uuid.New().String()[:8], "-", "")
	b, err := json.Marshal(models.StaffInviteRequestPayload{
		Name: "李四", Username: "lisi" + suffix, Email: "lisi" + suffix + "@example.com",
		Phone: phone3122(), Position: "店员",
		Role: role, Note: "补一名门店员工",
	})
	require.NoError(t, err)
	return string(b)
}

// phone3122 返回一个唯一的 11 位手机号（#2114 的 pending 唯一索引按
// tenant+site+invitee_identifier 生效，同一用例内多份申请必须互不相同）。
func phone3122() string {
	digits := strings.Map(func(r rune) rune {
		if r >= '0' && r <= '9' {
			return r
		}
		return -1
	}, uuid.New().String())
	if len(digits) < 8 {
		digits = (digits + "00000000")[:8]
	}
	return "139" + digits[:8]
}

func TestMemberInvite3122_ApproveCreatesStaff(t *testing.T) {
	fx := setupMemberInvite3122(t)

	// ── 1) 自动生成密码 → 建号成功 ────────────────────────────────────────
	inv := seedApply3122(t, fx, "site_admin", payload3122(t, "site_admin"))
	code, resp := post3122(t, fx.router, "/api/admin/invites/"+inv.ID+"/approve",
		map[string]interface{}{"auto_generate": true, "force_password_change": true})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	require.EqualValues(t, 20000, resp["code"])
	t.Logf("APPROVE_CREATE_CODE=%d", int(resp["code"].(float64)))

	data := resp["data"].(map[string]interface{})
	t.Logf("APPROVE_STATUS_OK=%d", b2i(data["status"] == "accepted"))
	assert.Equal(t, "accepted", data["status"])
	userID, _ := data["user_id"].(string)
	t.Logf("APPROVE_RESULT_USER_ID_OK=%d", b2i(userID != ""))

	passwords, _ := data["initial_passwords"].([]interface{})
	require.Len(t, passwords, 1, "自动生成必须一次性回显初始密码：%v", data)
	pw := passwords[0].(map[string]interface{})
	generated, _ := pw["password"].(string)
	t.Logf("APPROVE_INITIAL_PASSWORD_LEN=%d", len(generated))
	assert.Len(t, generated, 12)

	var after models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", inv.ID).First(&after).Error)
	assert.Equal(t, "accepted", after.Status)
	require.NotNil(t, after.ResultUserID)
	assert.Equal(t, userID, *after.ResultUserID)

	var member models.SiteMember
	require.NoError(t, fx.db.Where("tenant_id = ? AND site_id = ? AND user_id = ?", fx.tenantID, fx.siteID, userID).First(&member).Error)
	t.Logf("APPROVE_SITE_MEMBER_ROLE_OK=%d", b2i(member.Role == "site_admin"))

	// ── 2) 手动密码 → 建号成功（密码模式透传）────────────────────────────
	inv2 := seedApply3122(t, fx, "site_member", payload3122(t, "site_member"))
	code, resp = post3122(t, fx.router, "/api/admin/invites/"+inv2.ID+"/approve",
		map[string]interface{}{"password": "Abcd1234Wxyz"})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	manualOK := 0
	if resp["code"] == float64(20000) {
		data2 := resp["data"].(map[string]interface{})
		if pws, ok := data2["initial_passwords"].([]interface{}); ok && len(pws) == 1 {
			if entry, ok := pws[0].(map[string]interface{}); ok && entry["password"] == "Abcd1234Wxyz" {
				manualOK = 1
			}
		}
	}
	t.Logf("APPROVE_MANUAL_PASSWORD=%d", manualOK)

	// ── 3) 未选密码模式 → 40002（不得静默降级为邀请）─────────────────────
	inv3 := seedApply3122(t, fx, "site_member", payload3122(t, "site_member"))
	_, resp = post3122(t, fx.router, "/api/admin/invites/"+inv3.ID+"/approve", map[string]interface{}{})
	t.Logf("APPROVE_NO_PASSWORD=%d", int(resp["code"].(float64)))
	assert.EqualValues(t, 40002, resp["code"])
	var after3 models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", inv3.ID).First(&after3).Error)
	assert.Equal(t, "pending_approval", after3.Status, "未选密码模式必须回滚为待审批")

	// ── 4) 并发/重复审批 → 40910（不得重复建号）──────────────────────────
	_, resp = post3122(t, fx.router, "/api/admin/invites/"+inv.ID+"/approve",
		map[string]interface{}{"auto_generate": true})
	t.Logf("APPROVE_SECOND_APPROVE=%d", int(resp["code"].(float64)))
	assert.EqualValues(t, 40910, resp["code"])

	// ── 5) 建号失败（IAM 500）→ 回滚待审批 ───────────────────────────────
	inv5 := seedApply3122(t, fx, "site_member", payload3122(t, "site_member"))
	fx.fake.setFailCreate(true)
	code, resp = post3122(t, fx.router, "/api/admin/invites/"+inv5.ID+"/approve",
		map[string]interface{}{"auto_generate": true})
	fx.fake.setFailCreate(false)
	require.NotEqual(t, http.StatusOK, code, "IAM 失败不得判成功：%v", resp)
	var after5 models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", inv5.ID).First(&after5).Error)
	t.Logf("APPROVE_FAIL_KEEPS_PENDING=%d", b2i(after5.Status == "pending_approval"))

	// ── 6) 存量申请（request_payload 为空）→ 保持旧语义：发邀请 ──────────
	inv6 := seedApply3122(t, fx, "site_member", "")
	code, resp = post3122(t, fx.router, "/api/admin/invites/"+inv6.ID+"/approve", map[string]interface{}{})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	var after6 models.StaffInvite
	require.NoError(t, fx.db.Where("id = ?", inv6.ID).First(&after6).Error)
	t.Logf("APPROVE_LEGACY_STATUS_OK=%d", b2i(after6.Status == "pending"))
	assert.Equal(t, "pending", after6.Status)
	assert.Nil(t, after6.ResultUserID)
}

// ---------------------------------------------------------------------------
// R3 — 新成员角色镜像（users.role/roles 与 site_members.role 一致）
// ---------------------------------------------------------------------------
func TestAddMember3122_RoleMirror(t *testing.T) {
	fx := setupMemberInvite3122(t)

	add := func(body map[string]interface{}) (string, string, string) {
		code, resp := post3122(t, fx.router, "/api/sites/"+fx.siteID+"/members", body)
		require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
		require.EqualValues(t, 20100, resp["code"])
		data := resp["data"].(map[string]interface{})
		added := data["directly_added"].([]interface{})
		require.Len(t, added, 1)
		userID := added[0].(map[string]interface{})["user_id"].(string)

		var u models.User
		require.NoError(t, fx.db.Where("id = ?", userID).First(&u).Error)
		var m models.SiteMember
		require.NoError(t, fx.db.Where("tenant_id = ? AND site_id = ? AND user_id = ?", fx.tenantID, fx.siteID, userID).First(&m).Error)
		return u.Role, m.Role, u.ID
	}

	suffix := func() string { return strings.ReplaceAll(uuid.New().String()[:8], "-", "") }

	// 1) 申请网点管理员 → 两侧均为 site_admin（不再硬编码 site_member）
	s1 := suffix()
	uRole1, mRole1, uid1 := add(map[string]interface{}{
		"new_users": []map[string]interface{}{{
			"username": "mirror1" + s1, "name": "镜像一", "phone": "13700000001",
			"role": "site_admin", "auto_generate": true,
		}},
	})
	t.Logf("ROLE_MIRROR_PRIMARY_OK=%d", b2i(uRole1 == "site_admin" && mRole1 == "site_admin"))
	assert.Equal(t, "site_admin", uRole1)
	assert.Equal(t, "site_admin", mRole1)
	var u1 models.User
	require.NoError(t, fx.db.Where("id = ?", uid1).First(&u1).Error)
	assert.Contains(t, u1.Roles, "site_admin")

	// 2) 显式网点员工 → 两侧均为 site_member
	s2 := suffix()
	uRole2, mRole2, _ := add(map[string]interface{}{
		"new_users": []map[string]interface{}{{
			"username": "mirror2" + s2, "name": "镜像二", "phone": "13700000002",
			"role": "site_member", "auto_generate": true,
		}},
	})
	t.Logf("ROLE_MIRROR_SITE_MEMBER_OK=%d", b2i(uRole2 == "site_member" && mRole2 == "site_member"))
	assert.Equal(t, "site_member", uRole2)
	assert.Equal(t, "site_member", mRole2)

	// 3) 未指定角色 → 默认 site_member
	s3 := suffix()
	uRole3, mRole3, _ := add(map[string]interface{}{
		"new_users": []map[string]interface{}{{
			"username": "mirror3" + s3, "name": "镜像三", "phone": "13700000003",
			"auto_generate": true,
		}},
	})
	t.Logf("ROLE_MIRROR_DEFAULT_OK=%d", b2i(uRole3 == "site_member" && mRole3 == "site_member"))
	assert.Equal(t, "site_member", uRole3)
	assert.Equal(t, "site_member", mRole3)
}
