package handlers

// #2766：网点管理员创建「商户直属员工」必失败（IAM 404 → 500 + 孤儿）的回归用例。
//
// 缺陷链（预生产 1.0.108 / bdf6e0b8f）：
//  1. 前端固定提交 user_type=merchant_direct（#2390/#2401）；
//  2. handler 把 orgID 定为商户根组织；
//  3. site_admin JWT 的 oid = 网点组织，IAM 可见范围只含 `oid + 子孙`，父组织 → 404；
//  4. handler 把 404 映射 500，回滚 purge 被 IAM 403 拒绝 → active 孤儿 + 占用邮箱。
//
// 本文件的 R1 用例是「红绿」样本：修复前（fix 父提交）走 IAM bind 失败路径并打印
// RED_*，修复后（守卫前置拦截）打印 GREEN_*。用例**不引用**守卫函数本身，因此可以
// 在修复前的 worktree 里编译并运行（差异由行为暴露，而不是编译错误）。
//
// 输出 token（供 scripts/verify-2766.sh 断言）：
//   R1: RED_GUARD_HTTP=500 RED_IAM_CREATE_CALLS=1 RED_ORPHAN_FLAG=1 RED_FAIL=1
//       GREEN_GUARD_HTTP=403 GREEN_IAM_CREATE_CALLS=0 GREEN_ORPHAN_FLAG=0 GREEN_FAIL=0
//   R2: MATRIX_CASES=6 MATRIX_FAIL=0 + 每个 CASE_* token
//
// #2934（Owner 裁定）取代 CASE 3 的「网点管理员建本网点员工 = 200」语义：网点管理员
// 不得直接创建员工，只能提交申请（O-06）。CASE 3 现断言 403 + 40301 + 0 create。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

const (
	userTypeSiteStaff2766      = "site_staff"
	userTypeMerchantDirect2766 = "merchant_direct"
	userTypeTechnician2766     = "repair_technician"
)

var cjk2766 = regexp.MustCompile(`[\p{Han}]`)

// iamBindCall2766 记录一次组织绑定请求（用于断言 bind 目标组织）。
type iamBindCall2766 struct {
	OrgID  string
	UserID string
	Role   string
}

// iamFake2766 是 CreateUser 依赖的最小 IAM 契约：
//   - POST /users          → 计数（`create_calls`），返回新 user_id；
//   - PUT  /organizations/{org}/users/{uid}/bind → 可配置 404；
//   - DELETE /users/{uid}/purge                  → 可配置 403；
//   - GET /organizations/{org}                   → 非主组织（isPlatformOrg2247=false）；
//   - GET /namespaces/{ns}/role-templates        → 返回矩阵用角色模板；
//   - POST /users/{uid}/roles                    → 200。
type iamFake2766 struct {
	mu sync.Mutex

	creates    int
	purges     int
	binds      []iamBindCall2766
	bindFailed map[string]int
	purgeCode  int
}

func newIAMFake2766() *iamFake2766 {
	return &iamFake2766{bindFailed: map[string]int{}}
}

// configure 重置计数并设置失败注入（bindFailOrg="" 表示 bind 全部成功）。
func (f *iamFake2766) configure(bindFailOrg string, bindFailStatus, purgeStatus int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.creates = 0
	f.purges = 0
	f.binds = nil
	f.bindFailed = map[string]int{}
	if bindFailOrg != "" && bindFailStatus != 0 {
		f.bindFailed[bindFailOrg] = bindFailStatus
	}
	f.purgeCode = purgeStatus
}

func (f *iamFake2766) createCalls() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.creates
}

func (f *iamFake2766) bindCalls() []iamBindCall2766 {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]iamBindCall2766, len(f.binds))
	copy(out, f.binds)
	return out
}

func (f *iamFake2766) serve(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2766", "expires_in": 7200, "token_type": "Bearer"})
	})

	// 创建用户：计数 + 返回唯一 user_id（严格 schema 下 users.iam_sub 唯一）。
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		f.mu.Lock()
		f.creates++
		f.mu.Unlock()
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"user_id": uuid.NewString(), "status": "active"}})
	})

	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodDelete && strings.HasSuffix(r.URL.Path, "/purge"):
			f.mu.Lock()
			f.purges++
			code := f.purgeCode
			f.mu.Unlock()
			if code == 0 {
				code = http.StatusOK
			}
			w.WriteHeader(code)
			writeJSON(w, map[string]interface{}{"code": code})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/roles"):
			writeJSON(w, map[string]interface{}{"code": 20000})
		default:
			writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"user_id": uuid.NewString()}})
		}
	})

	// 组织：bind 可注入 404（模拟 IAM 可见性过滤）；GET 恒非主组织。
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut && strings.HasSuffix(r.URL.Path, "/bind") {
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/v1/organizations/"), "/")
			orgID := ""
			if len(parts) > 0 {
				orgID = parts[0]
			}
			var body struct {
				Action string `json:"action"`
				Role   string `json:"role"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)

			f.mu.Lock()
			failCode := f.bindFailed[orgID]
			if failCode == 0 {
				userID := ""
				if len(parts) >= 4 {
					userID = parts[2]
				}
				f.binds = append(f.binds, iamBindCall2766{OrgID: orgID, UserID: userID, Role: body.Role})
			}
			f.mu.Unlock()

			if failCode != 0 {
				w.WriteHeader(failCode)
				writeJSON(w, map[string]interface{}{"code": failCode, "message": "user or organization not found"})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000, "message": "success"})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000})
	})

	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{
				{"id": "rt-2766-site-member", "code": "site_member"},
				{"id": "rt-2766-site-admin", "code": "site_admin"},
				{"id": "rt-2766-merchant-staff", "code": "merchant_staff"},
				{"id": "rt-2766-technician", "code": "repair_technician"},
			})
			return
		}
		writeJSON(w, []interface{}{})
	})

	mux.HandleFunc("/api/v1/perm-version/increment", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})

	return httptest.NewServer(mux)
}

// scene2766 是角色 × 类型 × 范围矩阵的最小现场：
// merchants.tenant_id = 命名空间 org、merchants.org_id = 商户根组织；
// 网点 1（操作者所属）与网点 2（兄弟网点）同属该商户。
type scene2766 struct {
	db           *gorm.DB
	namespaceOrg string
	merchantOrg  string
	siteOrg      string
	siblingOrg   string
	siteID       string
	siblingID    string
	merchantID   string
	operatorID   string
	iam          *iamFake2766
}

func setupScene2766(t *testing.T) *scene2766 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	fx := &scene2766{
		db:           db,
		namespaceOrg: uuid.NewString(),
		merchantOrg:  uuid.NewString(),
		siteOrg:      uuid.NewString(),
		siblingOrg:   uuid.NewString(),
		siteID:       uuid.NewString(),
		siblingID:    uuid.NewString(),
		operatorID:   uuid.NewString(),
		iam:          newIAMFake2766(),
	}
	testfixtures.SeedTenantFK(t, db, fx.namespaceOrg, fx.merchantOrg)

	fx.merchantID = uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID:           fx.merchantID,
		TenantID:     fx.namespaceOrg,
		OrgID:        fx.merchantOrg,
		Name:         "M2766",
		Code:         "M2766-" + fx.merchantOrg[:8],
		Address:      "x",
		ContactName:  "c",
		ContactPhone: "1",
		Status:       "active",
		AdminUID:     fx.operatorID,
	}).Error)

	require.NoError(t, db.Create(&models.Site{
		ID: fx.siteID, TenantID: fx.merchantOrg, OrgID: fx.siteOrg, Name: "S2766", Type: "normal",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: fx.siblingID, TenantID: fx.merchantOrg, OrgID: fx.siblingOrg, Name: "S2766-SIB", Type: "normal",
	}).Error)

	srv := fx.iam.serve(t)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)

	return fx
}

// siteAdmin2766：oid = 网点组织、tid = 商户 org（预生产现场形态，IAM role=ADMIN）。
func (fx *scene2766) siteAdmin2766() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.merchantOrg, OrgID: fx.siteOrg, UserID: fx.operatorID, Role: "ADMIN"}
}

// merchantAdmin2766：oid = tid = 商户根组织（IAM role=ADMIN → merchant_admin）。
func (fx *scene2766) merchantAdmin2766() testutil.TestActor {
	return testutil.TestActor{TenantID: fx.merchantOrg, OrgID: fx.merchantOrg, UserID: fx.operatorID, Role: "ADMIN"}
}

func router2766(actor testutil.TestActor) *gin.Engine {
	h := &UserStaffHandler{}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/users", h.CreateUser)
	return r
}

func orphanFlag2766(resp map[string]interface{}) int {
	data, ok := resp["data"].(map[string]interface{})
	if !ok {
		return 0
	}
	if v, ok := data["orphan"].(bool); ok && v {
		return 1
	}
	return 0
}

func responseCode2766(resp map[string]interface{}) int {
	if v, ok := resp["code"].(float64); ok {
		return int(v)
	}
	return 0
}

// TestCreateUser2766_ScopeGuardRedGreen 是 R1：修复前 → 500 + 1 次 IAM create + 孤儿标记；
// 修复后 → 403 + 0 次 create + 无孤儿，且提示为中文。
func TestCreateUser2766_ScopeGuardRedGreen(t *testing.T) {
	fx := setupScene2766(t)
	// 现场形态：绑商户根组织被 IAM 404 拒绝，回滚 purge 403（IAM 只允许 namespace admin 清他人）。
	fx.iam.configure(fx.merchantOrg, http.StatusNotFound, http.StatusForbidden)

	r := router2766(fx.siteAdmin2766())
	code, resp := doCreate2068(t, r, map[string]interface{}{
		"name":          "红绿样本",
		"username":      "redgreen_2766",
		"user_type":     userTypeMerchantDirect2766,
		"auto_generate": true,
	})

	creates := fx.iam.createCalls()
	orphan := orphanFlag2766(resp)
	msg, _ := resp["message"].(string)
	msgASCII := strings.Contains(msg, "IAM bind user to organization failed")

	if code == http.StatusForbidden && creates == 0 && orphan == 0 && !msgASCII {
		fmt.Printf("GREEN_GUARD_HTTP=%d\n", code)
		fmt.Printf("GREEN_IAM_CREATE_CALLS=%d\n", creates)
		fmt.Printf("GREEN_ORPHAN_FLAG=%d\n", orphan)
		fmt.Printf("GREEN_FAIL=0\n")
		require.True(t, cjk2766.MatchString(msg), "越界提示必须是中文可操作文案，实际=%q", msg)
		require.Equal(t, 40301, responseCode2766(resp), "越界必须返回业务码 40301")
		return
	}

	fmt.Printf("RED_GUARD_HTTP=%d\n", code)
	fmt.Printf("RED_IAM_CREATE_CALLS=%d\n", creates)
	fmt.Printf("RED_ORPHAN_FLAG=%d\n", orphan)
	fmt.Printf("RED_FAIL=1\n")
	t.Fatalf("RED baseline：修复后仍到达 IAM 创建/绑定路径（http=%d creates=%d orphan=%d msg=%q）",
		code, creates, orphan, msg)
}

// TestCreateUser2766_ScopeMatrix 是 R2：角色 × 类型 × 范围矩阵（5 例）+ 绑定失败文案（1 例）。
func TestCreateUser2766_ScopeMatrix(t *testing.T) {
	fx := setupScene2766(t)
	cases := 0
	fails := 0
	check := func(cond bool, format string, args ...interface{}) {
		if !cond {
			fails++
			t.Logf("MATRIX_CASE_FAIL: "+format, args...)
		}
	}
	count := func(model interface{}, query string, args ...interface{}) int64 {
		var n int64
		require.NoError(t, fx.db.Model(model).Where(query, args...).Count(&n).Error)
		return n
	}

	// CASE 1：site_admin × merchant_direct → 403，不创建 IAM 账号。
	// #2934：结果口径不变，拦截点已前移到业务角色守卫（createUserScopeViolation 保留为纵深防御）。
	cases++
	fx.iam.configure(fx.merchantOrg, http.StatusNotFound, http.StatusForbidden)
	code, resp := doCreate2068(t, router2766(fx.siteAdmin2766()), map[string]interface{}{
		"name": "网点建直属", "username": "case1_2766", "user_type": userTypeMerchantDirect2766, "auto_generate": true,
	})
	creates := fx.iam.createCalls()
	fmt.Printf("CASE_SA_DIRECT_HTTP=%d\n", code)
	fmt.Printf("CASE_SA_DIRECT_CODE=%d\n", responseCode2766(resp))
	fmt.Printf("CASE_SA_DIRECT_CREATES=%d\n", creates)
	check(code == http.StatusForbidden, "site_admin×merchant_direct 应 403，实际 %d", code)
	check(creates == 0, "site_admin×merchant_direct 不得创建 IAM 账号，实际 %d", creates)
	check(cjk2766.MatchString(fmt.Sprint(resp["message"])), "越界提示必须含中文，实际 %v", resp["message"])

	// CASE 2：site_admin × repair_technician → 403（同一锚点，不得按类型漏拦）。
	cases++
	fx.iam.configure(fx.merchantOrg, http.StatusNotFound, http.StatusForbidden)
	code, resp = doCreate2068(t, router2766(fx.siteAdmin2766()), map[string]interface{}{
		"name": "网点建师傅", "username": "case2_2766", "user_type": userTypeTechnician2766, "auto_generate": true,
	})
	creates = fx.iam.createCalls()
	fmt.Printf("CASE_SA_TECH_HTTP=%d\n", code)
	fmt.Printf("CASE_SA_TECH_CREATES=%d\n", creates)
	check(code == http.StatusForbidden, "site_admin×repair_technician 应 403，实际 %d", code)
	check(creates == 0, "site_admin×repair_technician 不得创建 IAM 账号，实际 %d", creates)

	// CASE 3：site_admin × site_staff(本网点) → 403 + 40301，不创建 IAM 账号、不落 site_members。
	// #2934（Owner 裁定）取代 #2766 的局部放宽：网点管理员不得直接创建员工，
	// 只能提交「申请加入」由商户管理员审批后发邀请（O-06）。拦截点前移到角色守卫，
	// 因此本用例不再断言 bind 目标 / site_members 行数（恒为 0）。
	cases++
	fx.iam.configure("", 0, 0)
	code, resp = doCreate2068(t, router2766(fx.siteAdmin2766()), map[string]interface{}{
		"name": "本网点员工", "username": "case3_2766", "user_type": userTypeSiteStaff2766,
		"site_id": fx.siteID, "auto_generate": true,
	})
	creates = fx.iam.createCalls()
	binds := fx.iam.bindCalls()
	siteMembers := int64(0)
	if newUserID := respUserID2766(resp); newUserID != "" {
		siteMembers = count(&models.SiteMember{}, "user_id = ?", newUserID)
	}
	fmt.Printf("CASE_SA_SITE_STAFF_HTTP=%d\n", code)
	fmt.Printf("CASE_SA_SITE_STAFF_BINDS=%d\n", len(binds))
	fmt.Printf("CASE_SA_SITE_STAFF_CREATES=%d\n", creates)
	fmt.Printf("CASE_SA_SITE_STAFF_MEMBERS=%d\n", siteMembers)
	check(code == http.StatusForbidden, "site_admin×site_staff(本网点) 应 403（#2934 角色守卫），实际 %d (%v)", code, resp["message"])
	check(responseCode2766(resp) == 40301, "site_admin×site_staff(本网点) 应返回 40301，实际 %d", responseCode2766(resp))
	check(creates == 0, "site_admin×site_staff(本网点) 不得创建 IAM 账号，实际 %d", creates)
	check(len(binds) == 0, "site_admin×site_staff(本网点) 不得发生 bind，实际 %d", len(binds))
	check(siteMembers == 0, "site_members 必须 0 行，实际 %d", siteMembers)

	// CASE 4：site_admin × site_staff(兄弟网点) → 403，不创建 IAM 账号。
	// #2934：同样由角色守卫短路，不再区分网点归属（结果不变）。
	cases++
	fx.iam.configure("", 0, 0)
	code, resp = doCreate2068(t, router2766(fx.siteAdmin2766()), map[string]interface{}{
		"name": "兄弟网点员工", "username": "case4_2766", "user_type": userTypeSiteStaff2766,
		"site_id": fx.siblingID, "auto_generate": true,
	})
	creates = fx.iam.createCalls()
	fmt.Printf("CASE_SA_SIBLING_HTTP=%d\n", code)
	fmt.Printf("CASE_SA_SIBLING_CODE=%d\n", responseCode2766(resp))
	fmt.Printf("CASE_SA_SIBLING_CREATES=%d\n", creates)
	check(code == http.StatusForbidden, "site_admin×site_staff(兄弟网点) 应 403，实际 %d", code)
	check(creates == 0, "兄弟网点不得创建 IAM 账号，实际 %d", creates)

	// CASE 5：merchant_admin × merchant_direct → 200（守卫不得误拒正向路径），merchant_members 1 行。
	cases++
	fx.iam.configure("", 0, 0)
	code, resp = doCreate2068(t, router2766(fx.merchantAdmin2766()), map[string]interface{}{
		"name": "商户直属员工", "username": "case5_2766", "user_type": userTypeMerchantDirect2766, "auto_generate": true,
	})
	data, _ := resp["data"].(map[string]interface{})
	newUserID, _ := data["id"].(string)
	merchantMembers := int64(0)
	if newUserID != "" {
		merchantMembers = count(&models.MerchantMember{}, "user_id = ?", newUserID)
	}
	fmt.Printf("CASE_MA_DIRECT_HTTP=%d\n", code)
	fmt.Printf("CASE_MA_DIRECT_MEMBERS=%d\n", merchantMembers)
	check(code == http.StatusOK, "merchant_admin×merchant_direct 应 200，实际 %d (%v)", code, resp["message"])
	check(merchantMembers == 1, "merchant_members 必须恰好 1 行，实际 %d", merchantMembers)

	// CASE 6：bind 失败文案（merchant_admin 正向路径注入 404 + purge 403）→ 500 + 中文 + 无英文 IAM 串。
	cases++
	fx.iam.configure(fx.merchantOrg, http.StatusNotFound, http.StatusForbidden)
	code, resp = doCreate2068(t, router2766(fx.merchantAdmin2766()), map[string]interface{}{
		"name": "绑定失败", "username": "case6_2766", "user_type": userTypeMerchantDirect2766, "auto_generate": true,
	})
	bindMsg := fmt.Sprint(resp["message"])
	leak := strings.Contains(bindMsg, "IAM bind user to organization failed")
	fmt.Printf("CASE_BIND_FAIL_HTTP=%d\n", code)
	fmt.Printf("CASE_BIND_FAIL_MSG_CJK=%d\n", boolToken2766(cjk2766.MatchString(bindMsg)))
	fmt.Printf("CASE_BIND_FAIL_ASCII_LEAK=%d\n", boolToken2766(leak))
	fmt.Printf("CASE_BIND_FAIL_ORPHAN=%d\n", orphanFlag2766(resp))
	check(code == http.StatusInternalServerError, "bind 失败应保持 500，实际 %d", code)
	check(cjk2766.MatchString(bindMsg), "bind 失败文案必须是中文，实际 %q", bindMsg)
	check(!leak, "bind 失败文案不得外溢英文 IAM 串，实际 %q", bindMsg)
	check(orphanFlag2766(resp) == 1, "purge 403 时必须保留 orphan 标记（#2369 契约），实际 resp=%v", resp)

	fmt.Printf("MATRIX_CASES=%d\n", cases)
	fmt.Printf("MATRIX_FAIL=%d\n", fails)
	require.Equal(t, 6, cases, "矩阵用例数必须为 6")
	require.Zero(t, fails, "矩阵存在失败用例")
}

func boolToken2766(v bool) int {
	if v {
		return 1
	}
	return 0
}

// respUserID2766 安全读取创建响应里的新用户 id（缺 data 时返回空串，不 panic）。
func respUserID2766(resp map[string]interface{}) string {
	data, ok := resp["data"].(map[string]interface{})
	if !ok {
		return ""
	}
	id, _ := data["id"].(string)
	return id
}
