package handlers

// #3255 R2/R6：网点成员改/删的**目标侧** owner 守卫（owner ⊃ admin）。
//
// 判定链：本地 site_members 行 → 非 admin 短路（零 IAM 查询，D-7）→ IAM 组织关系
// → OWNER 则 403/40303 +「该成员是本组织负责人，请先完成负责人移交」。
// 守卫必须在任何 IAM 写调用之前：命中时 0 次 IAM 写、0 次本地写。
//
// 机器可判定 token（scripts/verify-3255.sh 逐行过滤成 artifact）：
//
//	SITE_UPDATE_OWNER_STATUS / SITE_UPDATE_OWNER_CODE / SITE_UPDATE_OWNER_MSG_OK
//	SITE_UPDATE_OWNER_IAM_WRITES / SITE_UPDATE_OWNER_LOCAL_UNCHANGED
//	SITE_REMOVE_OWNER_STATUS / SITE_REMOVE_OWNER_IAM_UNBIND / SITE_REMOVE_OWNER_LOCAL_UNCHANGED
//	SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN
//	SITE_PLAIN_UPDATE_STATUS / SITE_PLAIN_REMOVE_STATUS

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

type siteOwnerIAMMock3255 struct {
	mu sync.Mutex

	bindCalls   int
	roleCalls   int
	unbindCalls int

	relRole     map[string]string // IAM sub -> relation role on the site org
	userLookups map[string]int    // IAM sub -> GET /users/<sub> count
}

func (m *siteOwnerIAMMock3255) writes() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.bindCalls + m.roleCalls + m.unbindCalls
}

func (m *siteOwnerIAMMock3255) lookups(sub string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.userLookups[sub]
}

func setupSiteOwnerIAMMock3255(t *testing.T, m *siteOwnerIAMMock3255, orgID string) {
	t.Helper()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "svc-token-3255", "expires_in": 3600})
	})
	mux.HandleFunc("/api/v1/perm-version/increment", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-3255"})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		sub := strings.TrimPrefix(r.URL.Path, "/api/v1/users/")
		m.mu.Lock()
		if m.userLookups == nil {
			m.userLookups = map[string]int{}
		}
		m.userLookups[sub]++
		role := m.relRole[sub]
		m.mu.Unlock()
		if role == "" {
			role = "ADMIN"
		}
		writeJSON(w, map[string]interface{}{
			"id":     sub,
			"status": "active",
			"organizations": []map[string]interface{}{
				{"id": orgID, "role": role, "is_active": true},
			},
		})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var req struct {
			Action string `json:"action"`
		}
		_ = json.Unmarshal(raw, &req)
		m.mu.Lock()
		switch {
		case strings.HasSuffix(r.URL.Path, "/role"):
			m.roleCalls++
		case req.Action == "unbind":
			m.unbindCalls++
		default:
			m.bindCalls++
		}
		m.mu.Unlock()
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
}

type siteOwnerFixture3255 struct {
	tenantID string
	orgID    string

	mainSiteID  string // 有 IAM org：owner 目标与普通目标
	plainSiteID string // 无 IAM org：普通成员改/删回归

	ownerUserID  string
	ownerSub     string
	plainUserID  string
	plainSub     string
	lookupUserID string
	lookupSub    string
}

func seedSiteOwnerFixture3255(t *testing.T) siteOwnerFixture3255 {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	f := siteOwnerFixture3255{
		tenantID: uuid.NewString(),
		orgID:    uuid.NewString(),
	}
	testfixtures.SeedTenantFK(t, db, f.tenantID)

	f.mainSiteID = uuid.NewString()
	f.plainSiteID = uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: f.mainSiteID, TenantID: f.tenantID, OrgID: f.orgID, Name: "main-3255", Status: "active",
	}).Error)
	// sites.org_id 是 uuid 列：无 IAM 组织的网点在库里是 NULL（不能写空串）。
	require.NoError(t, db.Create(&models.Site{
		ID: f.plainSiteID, TenantID: f.tenantID, OrgID: f.orgID, Name: "plain-3255", Status: "active",
	}).Error)
	require.NoError(t, db.Exec("UPDATE sites SET org_id = NULL WHERE id = ?", f.plainSiteID).Error)

	seedUser := func() (string, string) {
		id := uuid.NewString()
		sub := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: sub, TenantID: f.tenantID, OrgID: f.orgID,
			Username: "u-" + uuid.NewString()[:8], Name: "member-" + id[:8],
			Email: id[:8] + "@example.test", Role: "site_admin", Status: "active",
		}).Error)
		return id, sub
	}
	f.ownerUserID, f.ownerSub = seedUser()
	f.plainUserID, f.plainSub = seedUser()
	f.lookupUserID, f.lookupSub = seedUser()

	seedMember := func(siteID, userID, role string) {
		require.NoError(t, db.Create(&models.SiteMember{
			TenantID: f.tenantID, SiteID: siteID, UserID: userID, Role: role, Status: "active",
		}).Error)
	}
	// owner 目标：本地行已是 site_admin（owner ⇒ admin 的必要条件）。
	seedMember(f.mainSiteID, f.ownerUserID, "site_admin")
	// mainSite 的普通成员：非 admin → 守卫短路，零 IAM 关系查询。
	seedMember(f.mainSiteID, f.lookupUserID, "site_member")
	// 无 IAM org 网点：普通成员改/删回归（R6）。
	seedMember(f.plainSiteID, f.plainUserID, "site_member")

	return f
}

func siteOwnerRouter3255(t *testing.T, actor testutil.TestActor) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	members := &SiteMemberHandler{}
	r.PUT("/sites/:id/members/:uid", members.UpdateMemberRole)
	r.DELETE("/sites/:id/members/:uid", members.RemoveMember)
	return r
}

func doSiteOwnerRequest3255(t *testing.T, r *gin.Engine, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewBufferString(body)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer tok-3255")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func decodeSiteOwnerResponse3255(t *testing.T, w *httptest.ResponseRecorder) struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
} {
	t.Helper()
	var resp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return resp
}

func tokenBool3255(v bool) int {
	if v {
		return 1
	}
	return 0
}

func TestSiteOwnerGuard3255(t *testing.T) {
	f := seedSiteOwnerFixture3255(t)
	mock := &siteOwnerIAMMock3255{
		relRole:     map[string]string{f.ownerSub: "OWNER", f.plainSub: "ADMIN", f.lookupSub: "ADMIN"},
		userLookups: map[string]int{},
	}
	setupSiteOwnerIAMMock3255(t, mock, f.orgID)
	actor := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.NewString())
	r := siteOwnerRouter3255(t, actor)

	// R2a：改 OWNER 的角色 → 403/40303 + 固定中文，0 次 IAM 写、本地行不变。
	writesAtStart := mock.writes()
	wUpdateOwner := doSiteOwnerRequest3255(t, r, http.MethodPut,
		"/sites/"+f.mainSiteID+"/members/"+f.ownerUserID, `{"role":"site_member"}`)
	respUpdateOwner := decodeSiteOwnerResponse3255(t, wUpdateOwner)
	writesAfterOwnerUpdate := mock.writes()

	var ownerRow models.SiteMember
	require.NoError(t, database.GetDB().
		Where("site_id = ? AND user_id = ?", f.mainSiteID, f.ownerUserID).First(&ownerRow).Error)

	// R2c：非 admin 目标 → 守卫短路（零 IAM 关系查询），改角色仍走既有成功路径。
	wPlainLookup := doSiteOwnerRequest3255(t, r, http.MethodPut,
		"/sites/"+f.mainSiteID+"/members/"+f.lookupUserID, `{"role":"site_admin"}`)
	lookupCount := mock.lookups(f.lookupSub)

	writesBeforeRemove := mock.writes()
	mock.mu.Lock()
	unbindBeforeRemove := mock.unbindCalls
	mock.mu.Unlock()

	// R2b：删 OWNER → 403，0 次 IAM 解绑、本地行保留。
	wRemoveOwner := doSiteOwnerRequest3255(t, r, http.MethodDelete,
		"/sites/"+f.mainSiteID+"/members/"+f.ownerUserID, "")
	respRemoveOwner := decodeSiteOwnerResponse3255(t, wRemoveOwner)
	writesAfterRemove := mock.writes()
	mock.mu.Lock()
	unbindAfterRemove := mock.unbindCalls
	mock.mu.Unlock()

	var ownerRowAfter models.SiteMember
	removeRowErr := database.GetDB().
		Where("site_id = ? AND user_id = ?", f.mainSiteID, f.ownerUserID).First(&ownerRowAfter).Error

	var ownerRowFinal models.SiteMember
	finalRowErr := database.GetDB().
		Where("site_id = ? AND user_id = ?", f.mainSiteID, f.ownerUserID).First(&ownerRowFinal).Error

	// 先 log token、后断言（#3255 D7）：缺陷版（R2.patch 守卫恒 true）运行时
	// 仍会产出 NEG_ 前缀的实测 token。
	t.Logf("SITE_UPDATE_OWNER_STATUS=%d", wUpdateOwner.Code)
	t.Logf("SITE_UPDATE_OWNER_CODE=%d", respUpdateOwner.Code)
	t.Logf("SITE_UPDATE_OWNER_MSG_OK=%d", tokenBool3255(respUpdateOwner.Message == siteOwnerGuardMessage))
	t.Logf("SITE_UPDATE_OWNER_IAM_WRITES=%d", writesAfterOwnerUpdate-writesAtStart)
	t.Logf("SITE_UPDATE_OWNER_LOCAL_UNCHANGED=%d", tokenBool3255(finalRowErr == nil && ownerRowFinal.Role == "site_admin"))
	t.Logf("SITE_REMOVE_OWNER_STATUS=%d", wRemoveOwner.Code)
	t.Logf("SITE_REMOVE_OWNER_IAM_UNBIND=%d", unbindAfterRemove-unbindBeforeRemove)
	t.Logf("SITE_REMOVE_OWNER_LOCAL_UNCHANGED=%d", tokenBool3255(removeRowErr == nil))
	t.Logf("SITE_OWNER_LOOKUP_SKIPPED_FOR_NON_ADMIN=%d", tokenBool3255(lookupCount == 0))

	require.Equal(t, http.StatusForbidden, wUpdateOwner.Code, wUpdateOwner.Body.String())
	assert.Equal(t, 40303, respUpdateOwner.Code)
	assert.Equal(t, siteOwnerGuardMessage, respUpdateOwner.Message)
	assert.Equal(t, 0, writesAfterOwnerUpdate-writesAtStart, "OWNER 改角色不得产生 IAM 写")
	assert.Equal(t, "site_admin", ownerRow.Role, "OWNER 本地行不得被改")
	assert.Equal(t, http.StatusOK, wPlainLookup.Code, wPlainLookup.Body.String())
	assert.Equal(t, 0, lookupCount, "非 admin 目标不得触发 IAM 关系查询")
	require.Equal(t, http.StatusForbidden, wRemoveOwner.Code, wRemoveOwner.Body.String())
	assert.Equal(t, 40303, respRemoveOwner.Code)
	assert.Equal(t, siteOwnerGuardMessage, respRemoveOwner.Message)
	assert.Equal(t, writesBeforeRemove, writesAfterRemove, "OWNER 删除不得产生 IAM 写")
	require.NoError(t, removeRowErr, "OWNER 本地行不得被删")
	require.NoError(t, finalRowErr, "OWNER 本地行必须仍可读")
	assert.Equal(t, "site_admin", ownerRowFinal.Role)
}

func TestSitePlainMemberUnaffected3255(t *testing.T) {
	f := seedSiteOwnerFixture3255(t)
	mock := &siteOwnerIAMMock3255{relRole: map[string]string{}, userLookups: map[string]int{}}
	setupSiteOwnerIAMMock3255(t, mock, f.orgID)
	actor := testutil.MakeSiteAdmin(f.tenantID, f.orgID, uuid.NewString())
	r := siteOwnerRouter3255(t, actor)

	// 无 IAM org 的网点：守卫放行后走既有本地路径（不触 IAM），普通成员改角色仍 200。
	wUpdate := doSiteOwnerRequest3255(t, r, http.MethodPut,
		"/sites/"+f.plainSiteID+"/members/"+f.plainUserID, `{"role":"site_admin"}`)

	wRemove := doSiteOwnerRequest3255(t, r, http.MethodDelete,
		"/sites/"+f.plainSiteID+"/members/"+f.plainUserID, "")

	// #3623 目标语义翻转：site_admin 不得直接移除成员，必须走转出申请审批。
	var removeResp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(wRemove.Body.Bytes(), &removeResp), wRemove.Body.String())
	var localRowAfter int64
	database.GetDB().Model(&models.SiteMember{}).
		Where("site_id = ? AND user_id = ?", f.plainSiteID, f.plainUserID).Count(&localRowAfter)

	require.Equal(t, http.StatusOK, wUpdate.Code, wUpdate.Body.String())
	require.Equal(t, http.StatusForbidden, wRemove.Code, wRemove.Body.String())
	require.Equal(t, 40301, removeResp.Code)
	require.EqualValues(t, 1, localRowAfter, "site_admin 直接删除被拒后成员行必须保留")
	require.Equal(t, 0, mock.unbindCalls, "site_admin 直接删除不得产生 IAM 解绑")

	t.Logf("SITE_PLAIN_UPDATE_STATUS=%d", wUpdate.Code)
	t.Logf("SITE_PLAIN_REMOVE_STATUS=%d", wRemove.Code)
}
