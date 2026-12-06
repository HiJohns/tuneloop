package handlers

// #3136 — 创建商户后添加新管理员必 409；重试 201 但未加成员。
//
// 四个互锁缺陷的回归夹具（全部走真实 gin handler + 一次性测试库）：
//   RC1 跨租户闸门把「同一请求刚创建的自家人」判成跨商户 → 首次必 409/40911
//   RC2 冲突预检只读 IAM 列表第一页 → 重试落到 POST → 409 → 裸 error → bind_errors
//   RC3 directly_added 为空 + bind_errors 非空仍 201/20100（静默部分成功）
//   RC4 「已是本商户成员」不是幂等成功（user_ids → 400/40001，new_users → 409/40901）
//
// 每个用例先用 `#3136 NAME=<int>` 输出观测值（证据 runner 抓取），再 require。
// 这样「修前红样」也能产出 RED_* 观测值（require 失败不影响已打印的 token）。

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

const merchant3136NilUUID = "00000000-0000-0000-0000-000000000000"

// allBindsOK3136 marks a stub that never fails a bind.
const allBindsOK3136 = -1

// iam3136 is a scriptable IAM stub. Its GET /api/v1/users is genuinely paged so
// the assertions can tell a single-page conflict pre-check (broken: misses
// accounts past page 1) from a full-list one.
type iam3136 struct {
	mu sync.Mutex

	users       []services.User
	listPages   []int
	createCalls int
	writeCalls  int
	bindPaths   []string
	bindTouched int

	// createStatus != 0 makes POST /api/v1/users answer with that status and an
	// IAM-shaped 409 body that carries no account id.
	createStatus int
	// unknownEnvelopeGets = number of leading GET /api/v1/users calls answered
	// with a well-formed JSON object that carries neither `users` nor `data`
	// (the corrupted envelope R1 audit Bug 2 is about).
	unknownEnvelopeGets int
	// bindOKBudget = number of binds served 200 before answering 500.
	bindOKBudget int
}

func writeJSON3136(w http.ResponseWriter, payload interface{}) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(payload)
}

func newIAM3136(t *testing.T, bindOKBudget int, users ...services.User) *iam3136 {
	t.Helper()
	stub := &iam3136{
		users:        append([]services.User{}, users...),
		bindOKBudget: bindOKBudget,
	}
	mux := http.NewServeMux()

	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON3136(w, map[string]interface{}{"access_token": "t", "expires_in": 3600, "token_type": "Bearer"})
	})

	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodGet:
			page, _ := strconv.Atoi(r.URL.Query().Get("page"))
			if page < 1 {
				page = 1
			}
			size, _ := strconv.Atoi(r.URL.Query().Get("page_size"))
			if size <= 0 {
				size = 20 // IAM default — the very limit that hid accounts
			}
			stub.mu.Lock()
			stub.listPages = append(stub.listPages, page)
			all := append([]services.User{}, stub.users...)
			corrupt := stub.unknownEnvelopeGets > 0
			if corrupt {
				stub.unknownEnvelopeGets--
			}
			stub.mu.Unlock()
			if corrupt {
				// Well-formed JSON object, but neither `users` nor `data` exists:
				// the list reader must not read this as an empty page.
				writeJSON3136(w, map[string]interface{}{"items": []services.User{}, "list": []services.User{}})
				return
			}
			start := (page - 1) * size
			if start > len(all) {
				start = len(all)
			}
			end := start + size
			if end > len(all) {
				end = len(all)
			}
			writeJSON3136(w, map[string]interface{}{
				"users":     all[start:end],
				"page":      page,
				"page_size": size,
			})
		case http.MethodPost:
			stub.mu.Lock()
			defer stub.mu.Unlock()
			stub.createCalls++
			if stub.createStatus != 0 {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(stub.createStatus)
				_, _ = w.Write([]byte(`{"error":"username already exists"}`))
				return
			}
			var req services.CreateUserRequest
			_ = json.NewDecoder(r.Body).Decode(&req)
			id := uuid.NewString()
			stub.users = append(stub.users, services.User{
				ID: id, Username: req.Username, Name: req.Name, Email: req.Email, Phone: req.Phone, Status: "active",
			})
			writeJSON3136(w, map[string]interface{}{"user_id": id, "status": "active"})
		default:
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		}
	})

	// AssignRoleTemplateToUserWithToken → POST /api/v1/users/{id}/roles
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		stub.mu.Lock()
		stub.writeCalls++
		stub.mu.Unlock()
		writeJSON3136(w, map[string]interface{}{"code": 20000, "message": "success"})
	})

	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut && strings.HasSuffix(r.URL.Path, "/bind") {
			stub.mu.Lock()
			stub.writeCalls++
			stub.bindPaths = append(stub.bindPaths, r.URL.Path)
			stub.bindTouched++
			touched := stub.bindTouched
			budget := stub.bindOKBudget
			stub.mu.Unlock()
			if budget == allBindsOK3136 || touched <= budget {
				writeJSON3136(w, map[string]interface{}{"code": 20000, "message": "success"})
				return
			}
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = w.Write([]byte(`{"error":"upstream bind failure"}`))
			return
		}
		writeJSON3136(w, map[string]interface{}{"code": 20000, "message": "success"})
	})

	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		writeJSON3136(w, []map[string]interface{}{
			{"id": uuid.NewString(), "code": services.RoleMerchantAdmin},
			{"id": uuid.NewString(), "code": services.RoleMerchantStaff},
			{"id": uuid.NewString(), "code": services.RoleSiteMember},
		})
	})

	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return stub
}

func (s *iam3136) snapshotListPages() []int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]int{}, s.listPages...)
}

func (s *iam3136) resetListPages() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.listPages = nil
}

func (s *iam3136) createCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.createCalls
}

func (s *iam3136) writeCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.writeCalls
}

func (s *iam3136) binds() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]string{}, s.bindPaths...)
}

// setCorruptEnvelopes makes the next n list reads answer with an envelope that
// has neither `users` nor `data`.
func (s *iam3136) setCorruptEnvelopes(n int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.unknownEnvelopeGets = n
}

// setCreateStatus makes POST /api/v1/users answer with a bare status (IAM's
// 409 carries no account id).
func (s *iam3136) setCreateStatus(status int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.createStatus = status
}

// captureLog3136 redirects the standard logger into a buffer for the duration of
// the test so the "corrupted list response" WARN can be asserted.
func captureLog3136(t *testing.T) *bytes.Buffer {
	t.Helper()
	buf := &bytes.Buffer{}
	prev := log.Writer()
	log.SetOutput(buf)
	t.Cleanup(func() { log.SetOutput(prev) })
	return buf
}

// tok3136 prints one observed value in the shape the evidence runner greps.
func tok3136(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("#3136 %s=%d", name, value)
}

type merchant3136Response struct {
	status int
	code   int
	body   map[string]interface{}
	raw    string
}

func decodeMerchant3136(w *httptest.ResponseRecorder) merchant3136Response {
	out := merchant3136Response{status: w.Code, raw: w.Body.String()}
	_ = json.Unmarshal(w.Body.Bytes(), &out.body)
	if v, ok := out.body["code"].(float64); ok {
		out.code = int(v)
	}
	return out
}

// addMember3136 drives the real handler through a gin router that carries the
// production route's ExplicitTenantScope (without it GORM auto-scopes `users`
// by JWT tenant and the RC1 anchor bug is masked).
func addMember3136(t *testing.T, actor testutil.TestActor, merchantID, body string) merchant3136Response {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(middleware.ExplicitTenantScope())
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/admin/merchants/:id/members", NewMerchantMemberHandler().AddMember)

	req := httptest.NewRequest(http.MethodPost, "/admin/merchants/"+merchantID+"/members", bytes.NewReader([]byte(body)))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return decodeMerchant3136(w)
}

func memberCount3136(t *testing.T, merchantID string) int64 {
	t.Helper()
	var n int64
	db := testfixtures.GetTestDB(t)
	require.NoError(t, db.Model(&models.MerchantMember{}).Where("merchant_id = ?", merchantID).Count(&n).Error)
	return n
}

func jsonMap3136(body map[string]interface{}, path ...string) map[string]interface{} {
	var cur interface{} = body
	for _, key := range path {
		m, ok := cur.(map[string]interface{})
		if !ok {
			return nil
		}
		cur = m[key]
	}
	m, _ := cur.(map[string]interface{})
	return m
}

func jsonList3136(t *testing.T, body map[string]interface{}, path ...string) []interface{} {
	t.Helper()
	var cur interface{} = body
	for _, key := range path {
		m, ok := cur.(map[string]interface{})
		if !ok {
			return nil
		}
		cur = m[key]
	}
	list, _ := cur.([]interface{})
	return list
}

// TestMerchantAddMemberAnchor3136 covers RC1: a fresh merchant whose org_id
// differs from the shared tenant must accept the account created by the very
// same request (201/20100, one member row anchored to the merchant org).
func TestMerchantAddMemberAnchor3136(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	stub := newIAM3136(t, allBindsOK3136)

	shared, orgA, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		Code: testfixtures.UniqueCode("M"), ID: merchantID,
		TenantID: shared, OrgID: orgA, Name: "QA-3136-Anchor",
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: merchant3136NilUUID,
	}).Error)

	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}
	body := `{"new_users":[{"username":"qa-3136-admin","name":"新管理员","auto_generate":true,"role":"merchant_admin"}]}`
	resp := addMember3136(t, actor, merchantID, body)

	members := memberCount3136(t, merchantID)
	tok3136(t, "ADD_STATUS", resp.status)
	tok3136(t, "ADD_CODE", resp.code)
	tok3136(t, "MEMBERS", int(members))

	// 写锚 = 商户 org（D7 不改写锚），管理员指针不得被添加成员改写（D1）。
	memberAnchorOK, userAnchorOK := 0, 0
	var member models.MerchantMember
	if err := db.Where("merchant_id = ?", merchantID).First(&member).Error; err == nil && member.TenantID == orgA {
		memberAnchorOK = 1
	}
	var local models.User
	if err := db.Where("username = ?", "qa-3136-admin").First(&local).Error; err == nil && local.TenantID == orgA && local.OrgID == orgA {
		userAnchorOK = 1
	}
	var after models.Merchant
	require.NoError(t, db.Where("id = ?", merchantID).First(&after).Error)
	adminUnchanged := 0
	if after.AdminUID == merchant3136NilUUID {
		adminUnchanged = 1
	}
	bindOrgOK := 0
	binds := stub.binds()
	if len(binds) > 0 {
		bindOrgOK = 1
		for _, p := range binds {
			parts := strings.Split(p, "/")
			// ["", "api", "v1", "organizations", <org>, "users", <uid>, "bind"]
			if len(parts) < 5 || parts[4] != orgA {
				bindOrgOK = 0
			}
		}
	}
	tok3136(t, "MEMBER_ANCHOR_OK", memberAnchorOK)
	tok3136(t, "USER_ANCHOR_OK", userAnchorOK)
	tok3136(t, "ADMIN_UID_UNCHANGED", adminUnchanged)
	tok3136(t, "IAM_BIND_ORG_OK", bindOrgOK)

	require.Equal(t, http.StatusCreated, resp.status, resp.raw)
	require.Equal(t, 20100, resp.code, resp.raw)
	require.EqualValues(t, 1, members)
	assert.Equal(t, 1, memberAnchorOK)
	assert.Equal(t, 1, userAnchorOK)
	assert.Equal(t, 1, adminUnchanged)
	assert.Equal(t, 1, bindOrgOK)
}

// TestMerchantAddMemberRetry3136 covers RC2 + RC4: resubmitting the identical
// body must be idempotent (201/20100 + already_member) even when the account
// sits on page 2 of the IAM list, and must not create the account twice.
func TestMerchantAddMemberRetry3136(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	// 100 unrelated accounts keep page 1 full, so the target lands on page 2 —
	// exactly what a single-page conflict pre-check cannot see.
	seed := make([]services.User, 0, 100)
	for i := 0; i < 100; i++ {
		seed = append(seed, services.User{
			ID: uuid.NewString(), Username: "filler-3136-" + strconv.Itoa(i),
			Name: "填充用户", Email: "filler" + strconv.Itoa(i) + "@example.test", Status: "active",
		})
	}
	stub := newIAM3136(t, allBindsOK3136, seed...)

	shared, orgA, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()
	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		Code: testfixtures.UniqueCode("M"), ID: merchantID,
		TenantID: shared, OrgID: orgA, Name: "QA-3136-Retry",
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: merchant3136NilUUID,
	}).Error)

	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}
	body := `{"new_users":[{"username":"qa-3136-admin","name":"新管理员","auto_generate":true,"role":"merchant_admin"}]}`

	first := addMember3136(t, actor, merchantID, body)
	firstMembers := memberCount3136(t, merchantID)

	stub.resetListPages()
	retry := addMember3136(t, actor, merchantID, body)
	retryMembers := memberCount3136(t, merchantID)

	alreadyMember := 0
	if list := jsonList3136(t, retry.body, "data", "directly_added"); len(list) > 0 {
		if entry, ok := list[0].(map[string]interface{}); ok {
			if v, ok := entry["already_member"].(bool); ok && v {
				alreadyMember = 1
			}
		}
	}
	dupRows := 0
	if retryMembers > 1 {
		dupRows = int(retryMembers - 1)
	}

	tok3136(t, "FIRST_STATUS", first.status)
	tok3136(t, "FIRST_MEMBERS", int(firstMembers))
	tok3136(t, "RETRY_STATUS", retry.status)
	tok3136(t, "RETRY_CODE", retry.code)
	tok3136(t, "RETRY_ALREADY_MEMBER", alreadyMember)
	tok3136(t, "RETRY_MEMBERS", int(retryMembers))
	tok3136(t, "RETRY_DUP_ROWS", dupRows)
	tok3136(t, "RETRY_IAM_CREATE_CALLS", stub.createCount())
	tok3136(t, "RETRY_LIST_PAGES", len(stub.snapshotListPages()))

	require.Equal(t, http.StatusCreated, first.status, first.raw)
	require.EqualValues(t, 1, firstMembers)
	require.Equal(t, http.StatusCreated, retry.status, retry.raw)
	assert.Equal(t, 20100, retry.code, retry.raw)
	assert.Equal(t, 1, alreadyMember, "已是本商户成员必须幂等成功并标记 already_member")
	assert.EqualValues(t, 1, retryMembers)
	assert.Equal(t, 0, dupRows)
	assert.Equal(t, 1, stub.createCount(), "重试不得再次创建账号")
	assert.Len(t, stub.snapshotListPages(), 2, "冲突预检必须翻页到命中账号（列表页数 2）")
}

// TestMerchantAddMemberScope3136 covers RC1 + RC4 scope edges:
// (a) same-tenant *other* merchant anchor still needs an invitation,
// (b) a login name owned by another account still conflicts,
// (c) a same-merchant local row without a membership row resumes.
func TestMerchantAddMemberScope3136(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	shared, orgA, orgB, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()

	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		Code: testfixtures.UniqueCode("M"), ID: merchantID,
		TenantID: shared, OrgID: orgA, Name: "QA-3136-Scope",
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: merchant3136NilUUID,
	}).Error)
	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}

	// (a) 同 tenant、另一个商户 org 的用户 → 40911 + need_invite
	stubOther := newIAM3136(t, allBindsOK3136)
	otherID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: otherID, IAMSub: otherID, TenantID: orgB, OrgID: orgB,
		Username: "qa-3136-other", Name: "其他商户用户", Status: "active",
	}).Error)
	respOther := addMember3136(t, actor, merchantID,
		`{"user_ids":[{"user_id":"`+otherID+`","role":"merchant_staff"}]}`)
	needInvite := 0
	if v, ok := jsonMap3136(respOther.body, "data")["need_invite"].(bool); ok && v {
		needInvite = 1
	}
	tok3136(t, "OTHER_MERCHANT_STATUS", respOther.status)
	tok3136(t, "OTHER_MERCHANT_CODE", respOther.code)
	tok3136(t, "OTHER_MERCHANT_NEED_INVITE", needInvite)
	otherMembers := memberCount3136(t, merchantID)
	otherWrites := stubOther.writeCount()
	tok3136(t, "OTHER_MERCHANT_MEMBERS", int(otherMembers))
	tok3136(t, "OTHER_MERCHANT_IAM_WRITES", otherWrites)

	// (b) 登录名属于「其他账号」（email 不同）→ 409/40901 + same_merchant=0
	callerID := uuid.NewString()
	newIAM3136(t, allBindsOK3136, services.User{
		ID: callerID, Username: "qa-3136-taken", Name: "别人", Email: "other@example.test", Status: "active",
	})
	respConflict := addMember3136(t, actor, merchantID,
		`{"new_users":[{"username":"qa-3136-taken","name":"X","email":"qa-3136-new@example.test","auto_generate":true}]}`)
	sameMerchant := -1
	if list := jsonList3136(t, respConflict.body, "data", "conflicts"); len(list) > 0 {
		if entry, ok := list[0].(map[string]interface{}); ok {
			switch v := entry["same_merchant"].(type) {
			case bool:
				if v {
					sameMerchant = 1
				} else {
					sameMerchant = 0
				}
			case float64:
				sameMerchant = int(v)
			}
		}
	}
	tok3136(t, "ACCOUNT_CONFLICT_STATUS", respConflict.status)
	tok3136(t, "ACCOUNT_CONFLICT_CODE", respConflict.code)
	tok3136(t, "ACCOUNT_CONFLICT_SAME_MERCHANT", sameMerchant)
	conflictMembers := memberCount3136(t, merchantID)
	tok3136(t, "ACCOUNT_CONFLICT_MEMBERS", int(conflictMembers))

	// (c) 本地已有同商户锚行（pending）且无成员行 → 续做 201/20100
	resumeID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: resumeID, IAMSub: resumeID, TenantID: orgA, OrgID: orgA,
		Username: "qa-3136-resume", Name: "", Status: "pending",
	}).Error)
	newIAM3136(t, allBindsOK3136, services.User{
		ID: resumeID, Username: "qa-3136-resume", Name: "续做账号", Email: "", Status: "pending",
	})
	respResume := addMember3136(t, actor, merchantID,
		`{"new_users":[{"username":"qa-3136-resume","name":"","auto_generate":true,"role":"merchant_staff"}]}`)
	resumedActive := 0
	var resumed models.User
	if err := db.Where("id = ?", resumeID).First(&resumed).Error; err == nil &&
		resumed.Status == "active" && resumed.DeletedAt == nil {
		resumedActive = 1
	}
	tok3136(t, "RESUME_STATUS", respResume.status)
	tok3136(t, "RESUME_CODE", respResume.code)
	resumeMembers := memberCount3136(t, merchantID)
	tok3136(t, "RESUME_MEMBERS", int(resumeMembers))
	tok3136(t, "RESUME_USER_ACTIVE", resumedActive)

	require.Equal(t, http.StatusConflict, respOther.status, respOther.raw)
	assert.Equal(t, 40911, respOther.code, respOther.raw)
	assert.Equal(t, 1, needInvite)
	assert.EqualValues(t, 0, otherMembers, "跨商户用户不得被直接绑定")
	assert.Equal(t, 0, otherWrites, "跨商户拒绝时不得写 IAM")

	require.Equal(t, http.StatusConflict, respConflict.status, respConflict.raw)
	assert.Equal(t, 40901, respConflict.code, respConflict.raw)
	assert.Equal(t, 0, sameMerchant, "登录名属于其他账号时 same_merchant 必须为 0")
	assert.EqualValues(t, 0, conflictMembers)

	require.Equal(t, http.StatusCreated, respResume.status, respResume.raw)
	assert.Equal(t, 20100, respResume.code, respResume.raw)
	assert.EqualValues(t, 1, resumeMembers)
	assert.Equal(t, 1, resumedActive, "续做必须刷新本地缓存 status=active")
}

// TestMerchantAddMemberResumeScope3136 covers R1 audit Bug 1: the silent-resume
// branch must only accept rows anchored to THIS merchant's org. A same-tenant
// account anchored to another org (the local cache row of a site member) is a
// different person and must keep the 409/40901 conflict response.
func TestMerchantAddMemberResumeScope3136(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	shared, orgA, orgB, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()

	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		Code: testfixtures.UniqueCode("M"), ID: merchantID,
		TenantID: shared, OrgID: orgA, Name: "QA-3136-ResumeScope",
		Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
		AdminUID: merchant3136NilUUID,
	}).Error)
	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}

	// 本地行锚在共享 tenant（同租户的网点员工形态）、org = 另一个 org，与请求
	// 登录名相同但 email 不同 → 不得静默续做，必须回到 409/40901 +
	// same_merchant=0，且不写成员/IAM、不动本地缓存。
	peerID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: peerID, IAMSub: peerID, TenantID: shared, OrgID: orgB,
		Username: "qa-3136-tenant-peer", Name: "同租户网点员工", Status: "pending",
	}).Error)
	stubPeer := newIAM3136(t, allBindsOK3136, services.User{
		ID: peerID, Username: "qa-3136-tenant-peer", Name: "同租户网点员工",
		Email: "peer@example.test", Status: "active",
	})
	respPeer := addMember3136(t, actor, merchantID,
		`{"new_users":[{"username":"qa-3136-tenant-peer","name":"X","email":"qa-3136-tenant-peer-request@example.test","auto_generate":true,"role":"merchant_admin"}]}`)
	peerSameMerchant := -1
	if list := jsonList3136(t, respPeer.body, "data", "conflicts"); len(list) > 0 {
		if entry, ok := list[0].(map[string]interface{}); ok {
			switch v := entry["same_merchant"].(type) {
			case bool:
				if v {
					peerSameMerchant = 1
				} else {
					peerSameMerchant = 0
				}
			case float64:
				peerSameMerchant = int(v)
			}
		}
	}
	var peerAfter models.User
	peerUntouched := 0
	if err := db.Where("id = ?", peerID).First(&peerAfter).Error; err == nil && peerAfter.Status == "pending" {
		peerUntouched = 1
	}
	var peerMembers int64
	require.NoError(t, db.Model(&models.MerchantMember{}).
		Where("merchant_id = ? AND user_id = ?", merchantID, peerID).Count(&peerMembers).Error)

	tok3136(t, "TENANT_PEER_STATUS", respPeer.status)
	tok3136(t, "TENANT_PEER_CODE", respPeer.code)
	tok3136(t, "TENANT_PEER_SAME_MERCHANT", peerSameMerchant)
	tok3136(t, "TENANT_PEER_MEMBERS", int(peerMembers))
	tok3136(t, "TENANT_PEER_IAM_WRITES", stubPeer.writeCount())
	tok3136(t, "TENANT_PEER_LOCAL_UNTOUCHED", peerUntouched)

	require.Equal(t, http.StatusConflict, respPeer.status, respPeer.raw)
	assert.Equal(t, 40901, respPeer.code, respPeer.raw)
	assert.Equal(t, 0, peerSameMerchant, "同租户其它 org 的账号不得被静默续做为本商户成员")
	assert.EqualValues(t, 0, peerMembers, "该账号不得被加进本商户成员表")
	assert.Equal(t, 0, stubPeer.writeCount(), "拒绝路径不得写 IAM")
	assert.Equal(t, 1, peerUntouched, "拒绝路径不得改写本地缓存状态")
}

// TestMerchantAddMemberCorruptIAM3136 covers the plan's corrupted-input rule
// (R1 audit Bug 2 + the rescan coverage the audit asked for):
//
// (a) a list envelope with neither `users` nor `data` is NOT an empty page: the
//
//	pre-check must log its explicit WARN and fall back to creating the account;
//
// (b) a POST → /api/v1/users 409 without an id must be re-scanned into a typed
//
//	conflict (409/40901) instead of an opaque error string.
func TestMerchantAddMemberCorruptIAM3136(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	shared, orgA, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()

	newMerchant := func(name string) string {
		id := uuid.NewString()
		require.NoError(t, db.Create(&models.Merchant{
			Code: testfixtures.UniqueCode("M"), ID: id,
			TenantID: shared, OrgID: orgA, Name: name,
			Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
			AdminUID: merchant3136NilUUID,
		}).Error)
		return id
	}
	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}

	// (a) 损坏的列表信封 → 显式 WARN + 继续创建（禁止当成「无冲突」）
	stubCorrupt := newIAM3136(t, allBindsOK3136)
	stubCorrupt.setCorruptEnvelopes(1000)
	logs := captureLog3136(t)
	merchantA := newMerchant("QA-3136-Corrupt")
	respCorrupt := addMember3136(t, actor, merchantA,
		`{"new_users":[{"username":"qa-3136-corrupt","name":"损坏信封用户","auto_generate":true,"role":"merchant_staff"}]}`)
	corruptWarn := 0
	if strings.Contains(logs.String(), "ListAllUsers failed, falling back to create") {
		corruptWarn = 1
	}
	tok3136(t, "CORRUPT_ENVELOPE_STATUS", respCorrupt.status)
	tok3136(t, "CORRUPT_ENVELOPE_CODE", respCorrupt.code)
	tok3136(t, "CORRUPT_ENVELOPE_WARN", corruptWarn)
	tok3136(t, "CORRUPT_ENVELOPE_MEMBERS", int(memberCount3136(t, merchantA)))

	// (b) POST → 409 且 body 无 id → 重扫列表解析为类型化冲突（409/40901）
	existingID := uuid.NewString()
	stubRescan := newIAM3136(t, allBindsOK3136, services.User{
		ID: existingID, Username: "qa-3136-rescan", Name: "已存在账号",
		Email: "rescan@example.test", Status: "active",
	})
	stubRescan.setCreateStatus(http.StatusConflict)
	// 预检读到一个损坏信封（落到创建分支），重扫才是正常列表。
	stubRescan.setCorruptEnvelopes(1)
	merchantB := newMerchant("QA-3136-Rescan")
	respRescan := addMember3136(t, actor, merchantB,
		`{"new_users":[{"username":"qa-3136-rescan","name":"X","email":"qa-3136-rescan-new@example.test","auto_generate":true}]}`)
	rescanSameMerchant := -1
	if list := jsonList3136(t, respRescan.body, "data", "conflicts"); len(list) > 0 {
		if entry, ok := list[0].(map[string]interface{}); ok {
			switch v := entry["same_merchant"].(type) {
			case bool:
				if v {
					rescanSameMerchant = 1
				} else {
					rescanSameMerchant = 0
				}
			case float64:
				rescanSameMerchant = int(v)
			}
		}
	}
	tok3136(t, "RESCAN_STATUS", respRescan.status)
	tok3136(t, "RESCAN_CODE", respRescan.code)
	tok3136(t, "RESCAN_SAME_MERCHANT", rescanSameMerchant)
	tok3136(t, "RESCAN_CREATE_CALLS", stubRescan.createCount())
	tok3136(t, "RESCAN_MEMBERS", int(memberCount3136(t, merchantB)))

	require.Equal(t, http.StatusCreated, respCorrupt.status, respCorrupt.raw)
	assert.Equal(t, 20100, respCorrupt.code, respCorrupt.raw)
	assert.Equal(t, 1, corruptWarn, "损坏信封必须走显式 WARN，不得静默当作无冲突")
	assert.EqualValues(t, 1, memberCount3136(t, merchantA), "WARN 后必须继续创建账号并加成员")

	require.Equal(t, http.StatusConflict, respRescan.status, respRescan.raw)
	assert.Equal(t, 40901, respRescan.code, respRescan.raw)
	assert.Equal(t, 0, rescanSameMerchant, "409 重扫命中的是别人的账号，same_merchant 必须为 0")
	assert.Equal(t, 1, stubRescan.createCount(), "类型化冲突前只允许一次创建尝试")
	assert.EqualValues(t, 0, memberCount3136(t, merchantB))
}

// TestMerchantAddMemberFailure3136 covers RC3: an all-failed batch must not
// answer 2xx, while a partially successful batch keeps the 201 + bind_errors
// contract the PC client already consumes.
func TestMerchantAddMemberFailure3136(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	shared, orgA, nsOrg := uuid.NewString(), uuid.NewString(), uuid.NewString()

	newMerchant := func(name string) string {
		id := uuid.NewString()
		require.NoError(t, db.Create(&models.Merchant{
			Code: testfixtures.UniqueCode("M"), ID: id,
			TenantID: shared, OrgID: orgA, Name: name,
			Address: "x", ContactName: "c", ContactPhone: "1", Status: "active",
			AdminUID: merchant3136NilUUID,
		}).Error)
		return id
	}
	actor := testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}

	// (a) 单用户、bind 全失败 → 502/50000 + 中文，且不携带 bind_errors
	newIAM3136(t, 0)
	merchantA := newMerchant("QA-3136-AllFail")
	respAllFail := addMember3136(t, actor, merchantA,
		`{"new_users":[{"username":"qa-3136-fail","name":"失败用户","auto_generate":true,"role":"merchant_staff"}]}`)
	msgCJK := 0
	if msg, ok := respAllFail.body["message"].(string); ok && msg != "" {
		for _, r := range msg {
			if r >= 0x4e00 && r <= 0x9fff {
				msgCJK = 1
				break
			}
		}
	}
	_, hasBindErrors := jsonMap3136(respAllFail.body, "data")["bind_errors"]
	bindErrorsField := 0
	if hasBindErrors {
		bindErrorsField = 1
	}
	tok3136(t, "ALLFAIL_STATUS", respAllFail.status)
	tok3136(t, "ALLFAIL_CODE", respAllFail.code)
	tok3136(t, "ALLFAIL_MSG_CJK", msgCJK)
	tok3136(t, "ALLFAIL_BIND_ERRORS_FIELD", bindErrorsField)
	tok3136(t, "ALLFAIL_MEMBERS", int(memberCount3136(t, merchantA)))

	// (b) 两用户、第一次 bind 成功第二次失败 → 201/20100 + bind_errors
	newIAM3136(t, 1)
	merchantB := newMerchant("QA-3136-Partial")
	respPartial := addMember3136(t, actor, merchantB,
		`{"new_users":[{"username":"qa-3136-ok","name":"成功用户","auto_generate":true,"role":"merchant_staff"},{"username":"qa-3136-boom","name":"失败用户","auto_generate":true,"role":"merchant_staff"}]}`)
	partialDirect := len(jsonList3136(t, respPartial.body, "data", "directly_added"))
	partialBindErrors := len(jsonList3136(t, respPartial.body, "data", "bind_errors"))
	partialAlreadyMember := 0
	if list := jsonList3136(t, respPartial.body, "data", "directly_added"); len(list) > 0 {
		if entry, ok := list[0].(map[string]interface{}); ok {
			if _, present := entry["already_member"]; present {
				partialAlreadyMember = 1
			}
		}
	}
	tok3136(t, "PARTIAL_STATUS", respPartial.status)
	tok3136(t, "PARTIAL_CODE", respPartial.code)
	tok3136(t, "PARTIAL_DIRECT", partialDirect)
	tok3136(t, "PARTIAL_BIND_ERRORS", partialBindErrors)
	tok3136(t, "PARTIAL_MEMBERS", int(memberCount3136(t, merchantB)))

	require.Equal(t, http.StatusBadGateway, respAllFail.status, respAllFail.raw)
	assert.Equal(t, 50000, respAllFail.code, respAllFail.raw)
	assert.Equal(t, 1, msgCJK, "全失败文案必须是中文")
	assert.Equal(t, 0, bindErrorsField, "全失败不得下发 bind_errors（调用方会按部分成功处理）")
	assert.EqualValues(t, 0, memberCount3136(t, merchantA))

	require.Equal(t, http.StatusCreated, respPartial.status, respPartial.raw)
	assert.Equal(t, 20100, respPartial.code, respPartial.raw)
	assert.Equal(t, 1, partialDirect)
	assert.Equal(t, 1, partialBindErrors)
	assert.Equal(t, 0, partialAlreadyMember, "新建成功的条目不得带 already_member")
	assert.EqualValues(t, 1, memberCount3136(t, merchantB))
}
