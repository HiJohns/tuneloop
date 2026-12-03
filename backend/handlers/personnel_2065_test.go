package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// #2065 人员管理三视图：商户（全员含师傅）/ 网点（本网点）/ 系统（平台员工+中转网点成员）

type personnel2065Fixture struct {
	tid, oid, otherTid string
	rootOrg            string
	siteA, siteB       string
	siteBOrg           string // #2508: siteB 自身的组织 ID（≠ siteB，生产 1 组织 = 1 网点且 id ≠ org_id）
	transitSite        string
	merchantAdmin      string
	siteAdminAcct      string
	siteMemberA        string
	siteMemberB        string
	technician         string
	platformStaff      string
	transitMember      string
	customerOnly       string
	otherTenantUser    string
	zeroTenantMember   string // #2067: users.tenant_id 全零但 membership 在商户内（林维训形态）
	directMember       string // #2067: 商户直属员工（merchant_members，直属角色）
	shadowMember       string // #2747: 仅商户影子行（role='site_member'、无网点）→ 不算员工
}

func setupPersonnel2065(t *testing.T) (*gin.Engine, personnel2065Fixture) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	f := personnel2065Fixture{
		tid:              uuid.New().String(),
		oid:              uuid.New().String(),
		otherTid:         uuid.New().String(),
		rootOrg:          uuid.New().String(),
		siteA:            uuid.New().String(),
		siteB:            uuid.New().String(),
		siteBOrg:         uuid.New().String(),
		transitSite:      uuid.New().String(),
		merchantAdmin:    uuid.New().String(),
		siteAdminAcct:    uuid.New().String(),
		siteMemberA:      uuid.New().String(),
		siteMemberB:      uuid.New().String(),
		technician:       uuid.New().String(),
		platformStaff:    uuid.New().String(),
		transitMember:    uuid.New().String(),
		customerOnly:     uuid.New().String(),
		otherTenantUser:  uuid.New().String(),
		zeroTenantMember: uuid.New().String(),
		directMember:     uuid.New().String(),
		shadowMember:     uuid.New().String(),
	}

	// #2344: 严格 schema 下 site_members 的 tenant_id/site_id 均有 FK（含 rootOrg/otherTid 场景）。
	testfixtures.SeedTenantFK(t, db, f.tid, f.rootOrg, f.otherTid)

	mkUser := func(id, tid, oid, name, role string) {
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: id, TenantID: tid, OrgID: oid, Username: "u-" + id[:8], Name: name, Role: role, Status: "active",
		}).Error)
	}
	mkUser(f.merchantAdmin, f.tid, f.tid, "商户管理员", "admin")
	mkUser(f.siteAdminAcct, f.tid, f.oid, "网点管理员", "admin")
	mkUser(f.siteMemberA, f.tid, f.oid, "网点A成员", "member")
	mkUser(f.siteMemberB, f.tid, f.siteBOrg, "网点B成员", "member")
	mkUser(f.technician, f.tid, f.tid, "维修张师傅", "member")
	mkUser(f.platformStaff, f.rootOrg, f.rootOrg, "平台员工", "staff")
	mkUser(f.transitMember, f.tid, f.transitSite, "中转成员", "member")
	mkUser(f.customerOnly, f.tid, f.tid, "纯顾客", "USER")
	mkUser(f.otherTenantUser, f.otherTid, f.otherTid, "他商户成员", "member")
	// #2067: 本地 users 行租户号不可靠（全零）但 site_members 归属本商户
	mkUser(f.zeroTenantMember, "00000000-0000-0000-0000-000000000000", "00000000-0000-0000-0000-000000000000", "零租户成员", "member")
	mkUser(f.directMember, f.tid, f.tid, "直属员工", "member")
	mkUser(f.shadowMember, f.tid, f.tid, "影子成员", "USER")

	// 网点（含一个中转网点，归属根组织）
	// #2508: sites.org_id 是网点自身的 IAM 组织 ID，与 sites.id（PK）**不同域**。
	// 夹具必须保持 id ≠ org_id，否则「oid 当 site_id 用」的缺陷在测试里不可见。
	require.NoError(t, db.Create(&models.Site{ID: f.siteA, TenantID: f.tid, OrgID: f.oid, Name: "网点A", Type: "normal"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: f.siteB, TenantID: f.tid, OrgID: f.siteBOrg, Name: "网点B", Type: "normal"}).Error)
	require.NoError(t, db.Create(&models.Site{ID: f.transitSite, TenantID: f.rootOrg, OrgID: f.rootOrg, Name: "中转网点", Type: "transit"}).Error)

	// 成员关系
	testfixtures.SeedTenantFK(t, db, f.tid) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{TenantID: f.tid, SiteID: f.siteA, UserID: f.siteMemberA, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active"}).Error)
	testfixtures.SeedTenantFK(t, db, f.tid) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{TenantID: f.tid, SiteID: f.siteB, UserID: f.siteMemberB, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active"}).Error)
	// #2067: 零租户用户的网点成员身份（归属由 sites.tenant_id 决定）
	testfixtures.SeedTenantFK(t, db, f.tid) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{TenantID: f.tid, SiteID: f.siteA, UserID: f.zeroTenantMember, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active"}).Error)
	// #2747：商户直属员工 = 真正的直属角色（merchant_staff）；此前夹具用
	// role='site_member' 断言「直属员工」，等于把缺陷固化进测试。
	require.NoError(t, db.Create(&models.MerchantMember{TenantID: f.tid, MerchantID: uuid.New().String(), UserID: f.directMember, Role: "merchant_staff", Status: "active"}).Error)
	// #2747：仅影子行（无网点/无技师档案）→ 统计归属，不得渲染成「直属员工」。
	require.NoError(t, db.Create(&models.MerchantMember{TenantID: f.tid, MerchantID: uuid.New().String(), UserID: f.shadowMember, Role: "site_member", Status: "active"}).Error)
	testfixtures.SeedTenantFK(t, db, f.rootOrg) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{TenantID: f.rootOrg, SiteID: f.transitSite, UserID: f.transitMember, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active"}).Error)
	// #2344: 他租户网点必须是真实行（严格 schema 下 site_members.site_id 有 FK）。
	otherSite := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{ID: otherSite, TenantID: f.otherTid, OrgID: f.otherTid, Name: "他商户网点", Type: "normal"}).Error)
	testfixtures.SeedTenantFK(t, db, f.otherTid) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{TenantID: f.otherTid, SiteID: otherSite, UserID: f.otherTenantUser, Role: "STAFF", Roles: []string{"STAFF"}, Status: "active"}).Error)

	// 师傅档案（直属商户，无网点）
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.New().String(), UserID: f.technician, TenantID: f.tid, Status: "active",
	}).Error)

	h := NewPersonnelHandler()
	r := gin.New()
	r.GET("/admin/personnel", func(c *gin.Context) {
		c.Request = c.Request.WithContext(actorOf(f, c).InjectContext(c.Request.Context()))
		c.Next()
	}, h.List)
	return r, f
}

// actorOf 依据查询参数 actor=merchant|site|system|customer 注入对应角色上下文
func actorOf(f personnel2065Fixture, c *gin.Context) testutil.TestActor {
	switch c.Query("actor") {
	case "merchant":
		return testutil.TestActor{TenantID: f.tid, OrgID: f.tid, UserID: f.merchantAdmin, Role: "ADMIN"}
	case "site":
		// #2508: site 级账号 JWT `oid` == `sites.org_id`（组织 ID），**不是** `sites.id`。
		return testutil.TestActor{TenantID: f.tid, OrgID: f.oid, UserID: f.siteAdminAcct, Role: "ADMIN"}
	case "system":
		return testutil.TestActor{TenantID: "", OrgID: f.rootOrg, UserID: f.platformStaff, Role: "ADMIN"}
	default:
		return testutil.TestActor{TenantID: f.tid, OrgID: f.tid, UserID: f.customerOnly, Role: "USER"}
	}
}

func personnelList2065(t *testing.T, r *gin.Engine, actor string) (int, []map[string]interface{}) {
	return personnelList2065Q(t, r, "actor="+actor)
}

func personnelList2065Q(t *testing.T, r *gin.Engine, query string) (int, []map[string]interface{}) {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/admin/personnel?"+query, nil))
	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	list, _ := resp.Data["list"].([]interface{})
	out := make([]map[string]interface{}, 0, len(list))
	for _, it := range list {
		if m, ok := it.(map[string]interface{}); ok {
			out = append(out, m)
		}
	}
	return w.Code, out
}

func names2065(rows []map[string]interface{}) map[string]map[string]interface{} {
	m := map[string]map[string]interface{}{}
	for _, r := range rows {
		m[r["name"].(string)] = r
	}
	return m
}

func TestPersonnel2065_MerchantView(t *testing.T) {
	r, f := setupPersonnel2065(t)
	code, rows := personnelList2065(t, r, "merchant")
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)

	assert.Contains(t, m, "网点A成员")
	assert.Contains(t, m, "网点B成员")
	assert.Contains(t, m, "维修张师傅", "商户视图须含师傅")
	assert.NotContains(t, m, "纯顾客", "顾客不进人员管理")
	assert.NotContains(t, m, "他商户成员", "跨商户不可见")
	assert.NotContains(t, m, "平台员工", "平台员工不在商户视图")
	// #2747：仅影子行（role='site_member'、无网点/技师档案）不得当成「直属员工」。
	assert.NotContains(t, m, "影子成员", "影子行只是统计归属，不算员工")
	// 师傅行：所属网点=直属商户、职位=维修师傅
	tech := m["维修张师傅"]
	assert.Equal(t, "直属商户", tech["site_name"])
	assert.Equal(t, "维修师傅", tech["position"])
	assert.Equal(t, true, tech["is_technician"])
	_ = f
}

// #2336 R7 / D9：商户视图租户隔离负例——跨租户成员不可见、零租户成员（membership 锚定）可见。
// 该用例是 personnelMerchantView 的 ExplicitTenantScopeOnly 追认条件；泄漏即 FAIL。
func TestPersonnel_MerchantView_TenantIsolation2336(t *testing.T) {
	r, _ := setupPersonnel2065(t)

	code, rows := personnelList2065(t, r, "merchant")
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)
	assert.Contains(t, m, "零租户成员", "membership 锚定：users.tenant_id 全零仍须可见")
	assert.NotContains(t, m, "他商户成员", "跨租户成员不得出现在本商户视图")

	// 显式按名检索：跨租户成员必须为空集（防止分页/过滤旁路）
	code, rows = personnelList2065Q(t, r, "actor=merchant&name="+url.QueryEscape("他商户成员"))
	require.Equal(t, http.StatusOK, code)
	assert.Empty(t, rows, "跨租户成员按名检索也必须为空")

	// 零租户成员按名检索必须命中（证明不是分页偶然）
	code, rows = personnelList2065Q(t, r, "actor=merchant&name="+url.QueryEscape("零租户成员"))
	require.Equal(t, http.StatusOK, code)
	m = names2065(rows)
	assert.Contains(t, m, "零租户成员")
}

func TestPersonnel2065_SiteView(t *testing.T) {
	r, _ := setupPersonnel2065(t)
	code, rows := personnelList2065(t, r, "site")
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)

	assert.Contains(t, m, "网点A成员")
	assert.NotContains(t, m, "网点B成员", "跨网点不可见")
	assert.NotContains(t, m, "维修张师傅", "网点视图不含师傅（师傅直属商户）")
	assert.NotContains(t, m, "平台员工")
}

func TestPersonnel2065_SystemView(t *testing.T) {
	r, _ := setupPersonnel2065(t)
	code, rows := personnelList2065(t, r, "system")
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)

	assert.Contains(t, m, "平台员工")
	assert.Contains(t, m, "中转成员")
	assert.NotContains(t, m, "网点A成员", "系统视图不含普通商户网点成员")
	assert.Equal(t, "平台", m["平台员工"]["site_name"])
	assert.Equal(t, "中转网点", m["中转成员"]["site_name"])
}

func TestPersonnel2065_CustomerDenied(t *testing.T) {
	r, _ := setupPersonnel2065(t)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/admin/personnel", nil))
	assert.Equal(t, http.StatusForbidden, w.Code)
	assert.Contains(t, w.Body.String(), "40303")
}

// #2065 审计 H1 回归：页面既有搜索表单参数（name/site_id）必须生效
func TestPersonnel2065_MerchantSearchAndSiteFilter(t *testing.T) {
	r, f := setupPersonnel2065(t)

	// name 过滤：仅「网点A成员」命中
	code, rows := personnelList2065Q(t, r, "actor=merchant&name="+url.QueryEscape("网点A成员"))
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)
	assert.Contains(t, m, "网点A成员")
	assert.NotContains(t, m, "网点B成员")
	assert.NotContains(t, m, "维修张师傅")

	// site_id 过滤：仅该网点成员（师傅不属网点 → 排除）
	code, rows = personnelList2065Q(t, r, "actor=merchant&site_id="+f.siteA)
	require.Equal(t, http.StatusOK, code)
	m = names2065(rows)
	assert.Contains(t, m, "网点A成员")
	assert.NotContains(t, m, "网点B成员", "其他网点成员排除")
	assert.NotContains(t, m, "维修张师傅", "指定网点时师傅（直属商户）排除")
	assert.NotContains(t, m, "纯顾客")
}

// #2067 回归：membership 锚定（users.tenant 不可靠不得漏人）+ 只看直属筛选
func TestPersonnel2067_MembershipAnchorAndDirect(t *testing.T) {
	r, _ := setupPersonnel2065(t)

	// 商户视图：零租户用户（membership 在商户内）必须可见——修复前因 users.tenant 过滤而漏
	code, rows := personnelList2065Q(t, r, "actor=merchant")
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)
	assert.Contains(t, m, "零租户成员", "membership 锚定：users.tenant_id 不可靠")
	assert.Contains(t, m, "直属员工", "商户直属员工须可见")
	assert.Contains(t, m, "维修张师傅")
	// #2747：影子行不进商户视图（与 direct 同口径）。
	assert.NotContains(t, m, "影子成员", "影子行不得出现在商户视图")

	// direct=true → 仅直属员工 + 师傅（排除网点成员）
	code2, rows2 := personnelList2065Q(t, r, "actor=merchant&direct=true")
	require.Equal(t, http.StatusOK, code2)
	m2 := names2065(rows2)
	assert.Contains(t, m2, "直属员工")
	assert.Contains(t, m2, "维修张师傅")
	assert.NotContains(t, m2, "网点A成员", "直属筛选排除网点成员")
	assert.NotContains(t, m2, "零租户成员")
	assert.NotContains(t, m2, "影子成员", "影子行不得进 direct=true")

	// direct 优先：同时带 site_id 仍按直属（不返回空集）
	code3, rows3 := personnelList2065Q(t, r, "actor=merchant&direct=true&site_id=00000000-0000-0000-0000-000000000001")
	require.Equal(t, http.StatusOK, code3)
	m3 := names2065(rows3)
	assert.Contains(t, m3, "直属员工", "direct 优先：同时带 site_id 不得返回空集")
	assert.Contains(t, m3, "维修张师傅")
	assert.NotContains(t, m3, "网点A成员")
}

// #2072 回归：列表按 created_at DESC（新建用户置顶）
func TestPersonnel2072_NewestFirst(t *testing.T) {
	r, f := setupPersonnel2065(t)
	db := database.GetDB()
	newID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: newID, IAMSub: newID, TenantID: f.tid, OrgID: f.tid,
		Username: "new-" + newID[:8], Name: "最新成员", Status: "active",
	}).Error)
	testfixtures.SeedTenantFK(t, db, f.tid) // #2443: site_members tenant FK
	require.NoError(t, db.Create(&models.SiteMember{
		TenantID: f.tid, SiteID: f.siteA, UserID: newID, Role: "STAFF", Status: "active",
	}).Error)

	code, rows := personnelList2065Q(t, r, "actor=merchant")
	require.Equal(t, http.StatusOK, code)
	require.NotEmpty(t, rows)
	assert.Equal(t, "最新成员", rows[0]["name"], "新建用户须排首位")
}

// #2747：直属白名单——「直属员工」只认真正的直属角色（merchant_admin /
// merchant_staff / repair_technician）；`member` / `site_member` / `site_admin`
// 是商户统计影子，不得渲染成「直属员工」，by-id 也不可见。
func TestPersonnel2747DirectFilter(t *testing.T) {
	r, f := setupPersonnel2065(t)

	// 商户视图：直属 staff 与师傅在，影子行不在。
	code, rows := personnelList2065Q(t, r, "actor=merchant")
	require.Equal(t, http.StatusOK, code)
	m := names2065(rows)
	shadowAbsent := true
	if _, ok := m["影子成员"]; ok {
		shadowAbsent = false
	}
	require.True(t, shadowAbsent, "影子行不得出现在商户人员视图")
	require.Contains(t, m, "直属员工", "直属 merchant_staff 仍须可见")

	// direct=true 同口径。
	code, rows = personnelList2065Q(t, r, "actor=merchant&direct=true")
	require.Equal(t, http.StatusOK, code)
	md := names2065(rows)
	shadowAbsentDirect := true
	if _, ok := md["影子成员"]; ok {
		shadowAbsentDirect = false
	}
	require.True(t, shadowAbsentDirect, "影子行不得进入 direct=true")
	require.Contains(t, md, "直属员工")
	require.Contains(t, md, "维修张师傅")
	// 网点成员仍须留在商户视图（过滤只能砍影子，不能误伤网点员工）。
	require.Contains(t, m, "网点A成员")

	fmt.Printf("DIRECT_STAFF_LISTED=%d\n", boolToken2747(hasName(m, "直属员工")))
	fmt.Printf("SHADOW_MEMBER_ABSENT=%d\n", boolToken2747(shadowAbsent))
	fmt.Printf("SHADOW_MEMBER_ABSENT_DIRECT=%d\n", boolToken2747(shadowAbsentDirect))
	fmt.Printf("SITE_MEMBER_STILL_LISTED=%d\n", boolToken2747(hasName(m, "网点A成员")))

	// by-id 可见性与列表同源：影子行对商户管理员不可见（与不存在统一映射为 404）。
	db := database.GetDB()
	ctx := testutil.TestActor{TenantID: f.tid, OrgID: f.tid, UserID: f.merchantAdmin, Role: "ADMIN"}.
		InjectContext(t.Context())
	_, lookup, err := loadVisibleStaffUser(db, ctx, f.shadowMember)
	require.NoError(t, err)
	byIDHidden := lookup == staffUserInvisible
	require.True(t, byIDHidden, "影子行 by-id 必须不可见（BYID_SHADOW_HIDDEN）")
	fmt.Printf("BYID_SHADOW_HIDDEN=%d\n", boolToken2747(byIDHidden))
}

// hasName 报告人员视图中是否存在该姓名行。
func hasName(rows map[string]map[string]interface{}, name string) bool {
	_, ok := rows[name]
	return ok
}
