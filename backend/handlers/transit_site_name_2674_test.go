package handlers

// #2674：中转网点名称归一化（复用 #2477 的 `NormalizeSiteName`）+ IAM-first 改名。
//
// 缺陷面（计划「背景与现状核对」1/2）：`CreateAdminTransitSite` 原样写 `req.Name`
// （IAM 组织名与本地 `sites.name` 各一份、且不归一化），`UpdateAdminTransitSite`
// 只写本地 `name` 列、完全不调 IAM（单边改名 → `sites.name ≠ organizations.name`）。
//
// 每个用例把可 grep 的 `TOKEN=VALUE` 打到 stdout（fmt.Printf），供
// scripts/verify-2674.sh 逐行断言（不依赖 go test -v 的缩进）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// transitNameUserToken2674 是请求侧注入的调用者令牌，fake 可据此只对该令牌返回
// 指定状态码（#2677 R10：用户令牌 403 → 服务凭据 200 的降级分支）。
const transitNameUserToken2674 = "test-user-token"

// renameCall2674 记录一次 IAM 组织改名（`PUT /api/v1/organizations/{id}`）。
type renameCall2674 struct {
	Org  string
	Name string
	User string // Authorization 头（区分调用者令牌 / 服务凭据）
}

// transitNameIAM2674 只实现本单用到的 IAM 端点：token、命名空间解析、组织列表
// （解析 `is_primary`）、建组织（记录 body.name）、组织改名（记录 body.name 并可
// 注入 409/403 失败）。
type transitNameIAM2674 struct {
	mu sync.Mutex

	creates []map[string]interface{}
	renames []renameCall2674

	primaryID string
	// renameMode: "ok" | "conflict" | "forbidden"
	renameMode string
	// userTokenStatus: 非 0 时，仅对调用者令牌（Authorization 含 transitNameUserToken2674）
	// 返回该状态码；服务凭据（`/api/v1/auth/token` 换来的 token）仍走 renameMode。
	// 0 = 不区分令牌（既有 R1–R6 行为不变）。
	userTokenStatus int
	// #2720：组织改名回 404 时的响应体旋钮（零值 = 既有 renameMode 三态行为不变）。
	// 端点缺失形状（404 且无 `{\"error\":…}` 信封）与业务 404 无法用 renameMode 表达，
	// 故加此开关；rename404Text=true 时按 text/plain 返回空/纯文本体。
	rename404Body string
	rename404Text bool
}

func (f *transitNameIAM2674) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"access_token": "mock-client-token", "expires_in": 3600, "token_type": "Bearer",
		})
	})
	// 建站先解析命名空间主组织（`is_primary` 恰好 1 个）。
	mux.HandleFunc("/api/v1/organizations", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"organizations": []map[string]interface{}{
				{"id": f.primaryID, "name": "平台根组织", "is_primary": true},
			},
		})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		trimmed := strings.TrimPrefix(r.URL.Path, "/api/v1/organizations/")
		parts := strings.Split(trimmed, "/")
		w.Header().Set("Content-Type", "application/json")
		// 组织改名：`PUT /api/v1/organizations/{id}`（无 users 后缀）。
		if r.Method == http.MethodPut && len(parts) == 1 && parts[0] != "" {
			body := new(bytes.Buffer)
			_, _ = body.ReadFrom(r.Body)
			var parsed map[string]interface{}
			_ = json.Unmarshal(body.Bytes(), &parsed)
			name, _ := parsed["name"].(string)
			f.mu.Lock()
			f.renames = append(f.renames, renameCall2674{
				Org: parts[0], Name: name, User: r.Header.Get("Authorization"),
			})
			mode := f.renameMode
			userStatus := f.userTokenStatus
			notFoundBody := f.rename404Body
			notFoundText := f.rename404Text
			f.mu.Unlock()
			// #2720：404 旋钮优先于 renameMode/userTokenStatus 判定（端点缺失 vs 业务 404）。
			if notFoundBody != "" {
				if notFoundText {
					w.Header().Set("Content-Type", "text/plain; charset=utf-8")
				}
				w.WriteHeader(http.StatusNotFound)
				_, _ = w.Write([]byte(notFoundBody))
				return
			}
			// #2677：只对调用者令牌注入失败，服务凭据继续成功（降级重试分支）。
			if userStatus != 0 && strings.Contains(r.Header.Get("Authorization"), transitNameUserToken2674) {
				w.WriteHeader(userStatus)
				_, _ = w.Write([]byte(`{"code":40300,"message":"permission denied"}`))
				return
			}
			switch mode {
			case "conflict":
				w.WriteHeader(http.StatusConflict)
				_, _ = w.Write([]byte(`{"code":40900,"message":"organization name exists"}`))
				return
			case "forbidden":
				w.WriteHeader(http.StatusForbidden)
				_, _ = w.Write([]byte(`{"code":40300,"message":"permission denied"}`))
				return
			}
			// 成功路径必须回 id：updateOrganizationName 缺 id 会判为「IAM 假失败」。
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"id": parts[0], "name": name,
			})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000, "message": "success"})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/role-templates"):
			_ = json.NewEncoder(w).Encode([]map[string]interface{}{
				{"id": uuid.New().String(), "code": "site_member"},
				{"id": uuid.New().String(), "code": "site_admin"},
			})
		case strings.HasSuffix(r.URL.Path, "/organizations"):
			body := new(bytes.Buffer)
			_, _ = body.ReadFrom(r.Body)
			var parsed map[string]interface{}
			_ = json.Unmarshal(body.Bytes(), &parsed)
			f.mu.Lock()
			f.creates = append(f.creates, parsed)
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"org_id": uuid.New().String(), "admin_id": uuid.New().String(),
			})
		default:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": uuid.New().String()})
		}
	})
	return mux
}

func (f *transitNameIAM2674) createdNames() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]string, 0, len(f.creates))
	for _, c := range f.creates {
		if s, ok := c["name"].(string); ok {
			out = append(out, s)
		}
	}
	return out
}

// setRename404 让组织改名固定回 404 + 指定 body（#2720）。
// 零值（body=""）时回落到既有 renameMode / userTokenStatus 行为，字节不变。
func (f *transitNameIAM2674) setRename404(body string, asText bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.rename404Body = body
	f.rename404Text = asText
}

func (f *transitNameIAM2674) renameCalls() []renameCall2674 {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]renameCall2674(nil), f.renames...)
}

func installTransitNameIAM2674(t *testing.T, rec *transitNameIAM2674) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(rec.handler())
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() {
		services.SetIAMInternalURLForTesting("")
		srv.Close()
	})
	return srv
}

// transitNameRouter2674 用请求头注入 actor（tenant 可空），并挂上本单两个入口。
// 既有 4 处调用点签名/行为不变（等价委托 sysperm=0，#2677 D7 零翻转）。
func transitNameRouter2674() *gin.Engine { return transitNameRouterPerm2674(0) }

// transitNameRouterPerm2674 是 router 的唯一实现：sysPerm 注入 actor 的系统权限位图，
// 用于「用户令牌 403 但持 organization_update 位 → 服务凭据重试」分支（#2677 R10）。
func transitNameRouterPerm2674(sysPerm int64) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		tid := c.GetHeader("X-Test-Tenant")
		actor := testutil.TestActor{
			TenantID: tid, OrgID: tid, UserID: uuid.New().String(), Role: "admin", SysPerm: sysPerm,
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/api/admin/transit-sites", CreateAdminTransitSite)
	r.PUT("/api/admin/transit-sites/:id", UpdateAdminTransitSite)
	return r
}

func doTransitNameJSON2674(t *testing.T, r *gin.Engine, method, path, tenantID string, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	var raw []byte
	if body != nil {
		var err error
		raw, err = json.Marshal(body)
		require.NoError(t, err)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+transitNameUserToken2674)
	if tenantID != "" {
		req.Header.Set("X-Test-Tenant", tenantID)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp map[string]interface{}
	if w.Body.Len() > 0 {
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
	}
	return w.Code, resp
}

// seedTransitNameSite2674 建一个「组织与租户不同域」的中转网点（#2547 形态）。
func seedTransitNameSite2674(t *testing.T, tenantID, name string) models.Site {
	t.Helper()
	site := models.Site{
		ID:       uuid.New().String(),
		TenantID: tenantID,
		OrgID:    uuid.New().String(),
		Name:     name,
		Address:  "上海市浦东新区xx路1号",
		Phone:    "021-12345678",
		Type:     "transit",
		Status:   "active",
	}
	require.NoError(t, database.GetDB().Create(&site).Error)
	return site
}

func codeOf2674(resp map[string]interface{}) int {
	if v, ok := resp["code"].(float64); ok {
		return int(v)
	}
	return -1
}

func bit2674(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

// R1：归一化口径（复用既有函数，不改实现）。负例样本是旧口径 `strings.TrimSpace`：
// 它只去首尾空白，无法折叠**内部**连续空白（U+3000/TAB/多个 ASCII 空格），
// 因此同样的「中转 网点」在旧口径下是不同串 → 视觉重名。
func TestNormalizeTransitName2674(t *testing.T) {
	trimmed := NormalizeSiteName(" 中转网点 ")
	fullwidth := NormalizeSiteName("中转\u3000\u3000网点")
	tabbed := NormalizeSiteName("中转\t网点")
	newlined := NormalizeSiteName("中转\n网点")
	blank := NormalizeSiteName("\u3000 ")
	spacedOne := NormalizeSiteName("中转 网点")
	spacedNone := NormalizeSiteName("中转网点")
	oldTrimFullwidth := strings.TrimSpace("中转\u3000\u3000网点")
	greenSame := NormalizeSiteName("中转\u3000\u3000网点") == NormalizeSiteName(" 中转\t网点 ")

	fmt.Printf("NORM_TRANSIT_TRIM=%d\n", bit2674(trimmed == "中转网点"))
	fmt.Printf("NORM_TRANSIT_FULLWIDTH=%d\n", bit2674(fullwidth == "中转 网点"))
	fmt.Printf("NORM_TRANSIT_TAB=%d\n", bit2674(tabbed == "中转 网点"))
	fmt.Printf("NORM_TRANSIT_NEWLINE=%d\n", bit2674(newlined == "中转 网点"))
	fmt.Printf("NORM_EMPTY=%d\n", bit2674(blank == ""))
	// D2：内部单个空格是语义分隔符——不得把「中转 网点」与「中转网点」判同。
	fmt.Printf("SPACE_SIGNIFICANT=%d\n", bit2674(spacedOne != spacedNone))
	fmt.Printf("RED_OLD_TRIMSPACE_DISTINCT=%d\n", bit2674(oldTrimFullwidth != fullwidth))
	fmt.Printf("GREEN_NORMALIZED_SAME=%d\n", bit2674(greenSame))

	require.Equal(t, "中转网点", trimmed)
	require.Equal(t, "中转 网点", fullwidth)
	require.Equal(t, "中转 网点", tabbed)
	require.Equal(t, "中转 网点", newlined)
	require.Equal(t, "", blank, "纯空白名归一化后必须为空串（由 handler 拒绝）")
	require.NotEqual(t, spacedOne, spacedNone, "内部单空格有意义，不得折叠成无空格")
	require.NotEqual(t, oldTrimFullwidth, fullwidth, "旧 TrimSpace 口径无法折叠全角空白，必须与本单口径不同")
	require.True(t, greenSame, "同一名称的不同空白变体归一化后必须同串")
}

// R2：创建时归一化名同时写 IAM 组织名与本地 sites.name。
func TestCreateTransitName2674_NormalizedBothSides(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2674aa0c0001")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouter2674()

	status, resp := doTransitNameJSON2674(t, router, http.MethodPost, "/api/admin/transit-sites", tenantID,
		map[string]interface{}{
			"name": " 中转\u3000\u3000网点 ", "address": "上海市黄浦区xx路1号", "phone": "021-87654321",
		})
	require.Equal(t, http.StatusOK, status, "create: %v", resp)

	createdNames := rec.createdNames()
	iamName := ""
	if len(createdNames) > 0 {
		iamName = createdNames[0]
	}
	var site models.Site
	require.NoError(t, db.Where("type = ?", transitSiteType).Order("created_at DESC").First(&site).Error)

	fmt.Printf("HTTP=%d\n", status)
	fmt.Printf("IAM_CREATE_CALLS=%d\n", len(createdNames))
	fmt.Printf("IAM_NAME=%s\n", iamName)
	fmt.Printf("LOCAL_NAME=%s\n", site.Name)
	fmt.Printf("NAMES_EQUAL=%d\n", bit2674(iamName == site.Name))

	require.Equal(t, 1, len(createdNames), "必须恰好一次建组织调用")
	require.Equal(t, "中转 网点", iamName, "IAM 组织名必须是归一化串")
	require.Equal(t, "中转 网点", site.Name, "本地 sites.name 必须与 IAM 组织名同串")
}

// R3：归一化后为空 → 400/40002，且在任何 IAM 调用之前拒绝（不建组织、不落站）。
func TestCreateTransitName2674_EmptyRejected(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2674aa0c0002")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouter2674()

	status, resp := doTransitNameJSON2674(t, router, http.MethodPost, "/api/admin/transit-sites", tenantID,
		map[string]interface{}{"name": "\u3000  ", "address": "x", "phone": "1"})

	createdNames := rec.createdNames()
	var sites int64
	require.NoError(t, db.Model(&models.Site{}).Where("type = ?", transitSiteType).Count(&sites).Error)
	msg, _ := resp["message"].(string)
	msgZH := strings.Contains(msg, "不能为空")

	fmt.Printf("HTTP=%d\n", status)
	fmt.Printf("CODE=%d\n", codeOf2674(resp))
	fmt.Printf("MSG_ZH=%d\n", bit2674(msgZH))
	fmt.Printf("IAM_CREATE_CALLS=%d\n", len(createdNames))
	fmt.Printf("SITES=%d\n", sites)

	require.Equal(t, http.StatusBadRequest, status, "空白名必须 400: %v", resp)
	require.Equal(t, 40002, codeOf2674(resp))
	require.True(t, msgZH, "错误文案必须是中文（点名字段）")
	require.Zero(t, len(createdNames), "归一化后为空不得调用 IAM 建组织")
	require.Zero(t, sites, "归一化后为空不得落站")
}

// R4：改名 IAM 先写、本地后写，两处同串。
func TestUpdateTransitName2674_IAMFirst(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2674aa0c0003")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouter2674()

	site := seedTransitNameSite2674(t, tenantID, "旧中转站")

	status, resp := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+site.ID, tenantID,
		map[string]interface{}{"name": " 新\u3000站 "})
	require.Equal(t, http.StatusOK, status, "rename: %v", resp)

	calls := rec.renameCalls()
	iamName := ""
	if len(calls) > 0 {
		iamName = calls[0].Name
	}
	var updated models.Site
	require.NoError(t, db.Where("id = ?", site.ID).First(&updated).Error)

	fmt.Printf("HTTP=%d\n", status)
	fmt.Printf("IAM_PUT_CALLS=%d\n", len(calls))
	fmt.Printf("RENAME_IAM_NAME=%s\n", iamName)
	fmt.Printf("RENAME_LOCAL_NAME=%s\n", updated.Name)
	fmt.Printf("NAMES_EQUAL=%d\n", bit2674(iamName == updated.Name))

	require.Equal(t, 1, len(calls), "改名必须调用 IAM 一次（禁止本地单边改名）")
	require.Equal(t, site.OrgID, calls[0].Org, "IAM 改名目标必须是站点自己的组织")
	require.Equal(t, "新 站", iamName, "IAM 组织名必须是归一化串")
	require.Equal(t, "新 站", updated.Name, "本地 sites.name 必须与 IAM 同串")
}

// R5：改名守卫与幂等——(a) 空名 (b) 空白变体（不改名、不调 IAM） (c) 未绑组织。
func TestUpdateTransitName2674_Guards(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2674aa0c0004")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "ok"}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouter2674()

	// (a) 归一化后为空 → 400/40002，且不调 IAM。
	emptySite := seedTransitNameSite2674(t, tenantID, "空名守卫站")
	statusA, respA := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+emptySite.ID, tenantID,
		map[string]interface{}{"name": "\u3000 "})
	require.Equal(t, http.StatusBadRequest, statusA, "empty name: %v", respA)
	require.Equal(t, 40002, codeOf2674(respA))

	// (b) 现值 `新 站` + 请求 `新　站`（全角空白变体）→ 归一化后与现值同串：
	// 视为未改名，不写 IAM 也不写本地（D1 幂等）。
	variantSite := seedTransitNameSite2674(t, tenantID, "新 站")
	beforeB := len(rec.renameCalls())
	statusB, respB := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+variantSite.ID, tenantID,
		map[string]interface{}{"name": "新\u3000站"})
	require.Equal(t, http.StatusOK, statusB, "variant name: %v", respB)
	variantCalls := len(rec.renameCalls()) - beforeB
	var variantAfter models.Site
	require.NoError(t, db.Where("id = ?", variantSite.ID).First(&variantAfter).Error)

	// (c) 未绑 IAM 组织（org_id 为 NULL → 读回空串）→ 400/40002 且不调 IAM（禁止本地单边改名）。
	// 注意：`org_id` 是 uuid 列，空串会触发 SQLSTATE 22P02，必须用 Omit 让列保持 NULL。
	looseSite := models.Site{
		ID:       uuid.New().String(),
		TenantID: tenantID,
		Name:     "未绑组织站",
		Address:  "上海市静安区xx路9号",
		Phone:    "021-11112222",
		Type:     transitSiteType,
		Status:   "active",
	}
	require.NoError(t, db.Omit("org_id").Create(&looseSite).Error)
	var looseLoaded models.Site
	require.NoError(t, db.Where("id = ?", looseSite.ID).First(&looseLoaded).Error)
	require.Equal(t, "", looseLoaded.OrgID, "夹具前提：未绑组织的中转网点 org_id 读回空串")
	beforeC := len(rec.renameCalls())
	statusC, respC := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+looseSite.ID, tenantID,
		map[string]interface{}{"name": "未绑组织站改"})
	require.Equal(t, http.StatusBadRequest, statusC, "no org: %v", respC)
	require.Equal(t, 40002, codeOf2674(respC))
	noOrgCalls := len(rec.renameCalls()) - beforeC

	fmt.Printf("EMPTY_HTTP=%d\n", statusA)
	fmt.Printf("EMPTY_CODE=%d\n", codeOf2674(respA))
	fmt.Printf("VARIANT_IAM_PUT_CALLS=%d\n", variantCalls)
	fmt.Printf("VARIANT_LOCAL_UNCHANGED=%d\n", bit2674(variantAfter.Name == "新 站"))
	fmt.Printf("NOORG_HTTP=%d\n", statusC)
	fmt.Printf("NOORG_CODE=%d\n", codeOf2674(respC))
	fmt.Printf("NOORG_IAM_PUT_CALLS=%d\n", noOrgCalls)

	require.Zero(t, variantCalls, "空白变体不得被当成改名（不调 IAM）")
	require.Equal(t, "新 站", variantAfter.Name, "空白变体不得用未归一化串覆盖本地")
	require.Zero(t, noOrgCalls, "未绑组织不得调 IAM")
}

// R6：改名失败门禁——IAM 409 / 403（调用者无 organization_update 位）时本地不得落笔。
func TestUpdateTransitName2674_IAMFailureNoLocalWrite(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID, _, _ := testfixtures.NewTenantIDs("2674aa0c0005")
	testfixtures.SeedTenantFK(t, db, tenantID)

	rec := &transitNameIAM2674{primaryID: uuid.New().String(), renameMode: "conflict"}
	installTransitNameIAM2674(t, rec)
	router := transitNameRouter2674()

	// (a) IAM 409 → 409/40900，本地名不变。
	conflictSite := seedTransitNameSite2674(t, tenantID, "冲突前站名")
	statusA, respA := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+conflictSite.ID, tenantID,
		map[string]interface{}{"name": "冲突后站名"})
	var conflictAfter models.Site
	require.NoError(t, db.Where("id = ?", conflictSite.ID).First(&conflictAfter).Error)

	// (b) IAM 403 且调用者无 organization_update 位（TestActor.SysPerm=0）→ 403/40301，本地名不变。
	rec.mu.Lock()
	rec.renameMode = "forbidden"
	rec.mu.Unlock()
	forbiddenSite := seedTransitNameSite2674(t, tenantID, "禁改前站名")
	statusB, respB := doTransitNameJSON2674(t, router, http.MethodPut, "/api/admin/transit-sites/"+forbiddenSite.ID, tenantID,
		map[string]interface{}{"name": "禁改后站名"})
	var forbiddenAfter models.Site
	require.NoError(t, db.Where("id = ?", forbiddenSite.ID).First(&forbiddenAfter).Error)

	fmt.Printf("CONFLICT_HTTP=%d\n", statusA)
	fmt.Printf("CONFLICT_CODE=%d\n", codeOf2674(respA))
	fmt.Printf("CONFLICT_LOCAL_UNCHANGED=%d\n", bit2674(conflictAfter.Name == "冲突前站名"))
	fmt.Printf("FORBIDDEN_HTTP=%d\n", statusB)
	fmt.Printf("FORBIDDEN_CODE=%d\n", codeOf2674(respB))
	fmt.Printf("FORBIDDEN_LOCAL_UNCHANGED=%d\n", bit2674(forbiddenAfter.Name == "禁改前站名"))

	require.Equal(t, http.StatusConflict, statusA, "IAM 名冲突必须 409: %v", respA)
	require.Equal(t, 40900, codeOf2674(respA))
	require.Equal(t, "冲突前站名", conflictAfter.Name, "IAM 失败时不得写本地名")
	require.Equal(t, http.StatusForbidden, statusB, "IAM 拒绝必须 403: %v", respB)
	require.Equal(t, 40301, codeOf2674(respB))
	require.Equal(t, "禁改前站名", forbiddenAfter.Name, "IAM 失败时不得写本地名")
}
