package handlers

// #3179: 「成员与权限」列表 (GET /api/admin/users) 把 site_members.user_id 当成
// IAM sub 来 join users，导致 users.id != users.iam_sub 的成员（自注册 / 历史 /
// pending 账号）不出现在列表里 —— 管理员无法在 PC 上选中他们配权（#3178 修复的
// UI 可达性前置缺口）。
//
// 本文件的用例直接打生产 handler 入口 ListUsers（gin 路由 + 真实测试库），逐形态
// 覆盖验收条款：
//   R1 本地 id ≠ iam_sub 的成员出现在列表，user_id = 本地 users.id；
//   R2 本地 id == iam_sub 的既有账号仍只出现一次（回归）；
//   R3 历史 iam_sub 形态的行不丢失、不重复，返回本地 id（夹具用 SQL 自证确为 legacy）；
//   R4 冲突形态（某行 user_id 同时等于 A.id 与 B.iam_sub）不重复，local id 胜出；
//   R5 total 与列表同口径（分页 + 跨租户排除）。
//
// 每个断言值先以 `#3179 <TOKEN>=<n>` 形式打到测试日志，证据 runner
// (scripts/verify-3179.sh) 采集后写入 docs/evidence/3179/*.txt。

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// listMembersResp3179 is the response envelope of GET /api/admin/users.
type listMembersResp3179 struct {
	Code int    `json:"code"`
	Msg  string `json:"message"`
	Data struct {
		List []struct {
			UserID   string   `json:"user_id"`
			Name     string   `json:"name"`
			SiteID   string   `json:"site_id"`
			SiteName string   `json:"site_name"`
			RoleCode string   `json:"role_code"`
			RoleName string   `json:"role_name"`
			Codes    []string `json:"cus_perm_codes"`
		} `json:"list"`
		Total    int64 `json:"total"`
		Page     int   `json:"page"`
		PageSize int   `json:"page_size"`
	} `json:"data"`
}

// ensureCusPermCodesColumn3179 adds site_members.cus_perm_codes when the shared
// test schema lacks it: the column is created by migration 041 (permission
// management) but has no GORM model field, so testfixtures' model-based
// CreateTable never emits it.
func ensureCusPermCodesColumn3179(t *testing.T, db *gorm.DB) {
	t.Helper()
	require.NoError(t,
		db.Exec(`ALTER TABLE site_members ADD COLUMN IF NOT EXISTS cus_perm_codes TEXT[] DEFAULT '{}'`).Error,
		"site_members.cus_perm_codes must exist for the member list query")
}

// memberListRouter3179 wires the production handler behind the real route with a
// tenant-scoped staff actor (the route group guard is not what this Issue tests).
func memberListRouter3179(db *gorm.DB, tenantID string) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{
				TenantID: tenantID,
				OrgID:    tenantID,
				UserID:   uuid.NewString(),
				Role:     "ADMIN",
				SysPerm:  -1,
			}.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewPermissionManageHandler(db, nil, nil)
	r.GET("/api/admin/users", h.ListUsers)
	return r
}

// getMembers3179 performs the list request and decodes the envelope.
func getMembers3179(t *testing.T, r *gin.Engine, path string) (*httptest.ResponseRecorder, listMembersResp3179) {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp listMembersResp3179
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w, resp
}

// seedTenant3179 creates an isolated tenant row and returns its id.
func seedTenant3179(t *testing.T, db *gorm.DB) string {
	t.Helper()
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	return tenantID
}

// seedUser3179 creates a user with an explicit local id and IAM subject.
func seedUser3179(t *testing.T, db *gorm.DB, tenantID, orgID, name string, iamSub string) models.User {
	t.Helper()
	u := models.User{
		ID:       uuid.NewString(),
		IAMSub:   iamSub,
		TenantID: tenantID,
		OrgID:    orgID,
		Username: "u-" + uuid.NewString()[:8],
		Name:     name,
		Role:     "site_member",
		Status:   "active",
	}
	require.NoError(t, db.Create(&u).Error)
	return u
}

// seedSite3179 creates a site under the tenant.
func seedSite3179(t *testing.T, db *gorm.DB, tenantID, orgID, name string) models.Site {
	t.Helper()
	s := models.Site{ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID, Name: name, Type: "normal", Status: "active"}
	require.NoError(t, db.Create(&s).Error)
	return s
}

// seedMember3179 creates a site_members row whose user_id is written verbatim
// (local users.id in the canonical form, IAM subject in the legacy form).
func seedMember3179(t *testing.T, db *gorm.DB, tenantID, siteID, userID string) {
	t.Helper()
	require.NoError(t, db.Create(&models.SiteMember{
		ID:       uuid.NewString(),
		TenantID: tenantID,
		SiteID:   siteID,
		UserID:   userID,
		Role:     "site_member",
		Roles:    []string{"site_member"},
	}).Error)
}

// legacyOnlyRows3179 counts site_members rows that resolve to a user only
// through users.iam_sub (i.e. the row really carries the legacy shape).
func legacyOnlyRows3179(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Raw(`
		SELECT COUNT(*) FROM site_members sm
		LEFT JOIN users ub ON ub.id = sm.user_id
		LEFT JOIN users us ON us.iam_sub = sm.user_id::text
		WHERE ub.id IS NULL AND us.id IS NOT NULL`).Scan(&n).Error)
	return n
}

func TestPermissionListMembers3179(t *testing.T) {
	gin.SetMode(gin.TestMode)

	// R1: the reported defect — local users.id != users.iam_sub.
	t.Run("R1_local_id_member", func(t *testing.T) {
		db := testfixtures.SetupTestDB(t)
		testutil.SetDB(t, db)
		ensureCusPermCodesColumn3179(t, db)

		tenantID := seedTenant3179(t, db)
		site := seedSite3179(t, db, tenantID, tenantID, "S-R1")
		localID := uuid.NewString()
		iamSub := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: localID, IAMSub: iamSub, TenantID: tenantID, OrgID: tenantID,
			Username: "u-r1", Name: "U-R1", Role: "site_member", Status: "active",
		}).Error)
		seedMember3179(t, db, tenantID, site.ID, localID)

		w, resp := getMembers3179(t, memberListRouter3179(db, tenantID), "/api/admin/users?page=1&page_size=20")

		userID := ""
		if len(resp.Data.List) > 0 {
			userID = resp.Data.List[0].UserID
		}
		isLocal, isIamSub := 0, 0
		if userID == localID && userID != "" {
			isLocal = 1
		}
		if userID == iamSub && userID != "" {
			isIamSub = 1
		}
		ok := 0
		if w.Code == http.StatusOK && resp.Code == 20000 && resp.Data.Total == 1 &&
			len(resp.Data.List) == 1 && isLocal == 1 && isIamSub == 0 {
			ok = 1
		}

		t.Logf("#3179 R1_STATUS=%d", w.Code)
		t.Logf("#3179 R1_CODE=%d", resp.Code)
		t.Logf("#3179 R1_TOTAL=%d", resp.Data.Total)
		t.Logf("#3179 R1_LIST_LEN=%d", len(resp.Data.List))
		t.Logf("#3179 R1_USER_ID_IS_LOCAL=%d", isLocal)
		t.Logf("#3179 R1_USER_ID_IS_IAMSUB=%d", isIamSub)
		t.Logf("#3179 R1_OK=%d", ok)

		require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
		require.Equal(t, 20000, resp.Code)
		require.Equal(t, int64(1), resp.Data.Total, "本地 id != iam_sub 的成员必须被计入 total")
		require.Len(t, resp.Data.List, 1, "本地 id != iam_sub 的成员必须出现在列表")
		require.Equal(t, localID, resp.Data.List[0].UserID, "user_id 必须是本地 users.id")
	})

	// R2: regression — accounts whose local id equals the IAM subject.
	t.Run("R2_equal_id_regression", func(t *testing.T) {
		db := testfixtures.SetupTestDB(t)
		testutil.SetDB(t, db)
		ensureCusPermCodesColumn3179(t, db)

		tenantID := seedTenant3179(t, db)
		site := seedSite3179(t, db, tenantID, tenantID, "S-R2")
		sameID := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: sameID, IAMSub: sameID, TenantID: tenantID, OrgID: tenantID,
			Username: "u-r2", Name: "U-R2", Role: "site_member", Status: "active",
		}).Error)
		seedMember3179(t, db, tenantID, site.ID, sameID)

		w, resp := getMembers3179(t, memberListRouter3179(db, tenantID), "/api/admin/users?page=1&page_size=20")

		userID := ""
		if len(resp.Data.List) > 0 {
			userID = resp.Data.List[0].UserID
		}
		matches := 0
		if userID == sameID && userID != "" {
			matches = 1
		}
		ok := 0
		if w.Code == http.StatusOK && resp.Code == 20000 && resp.Data.Total == 1 &&
			len(resp.Data.List) == 1 && matches == 1 {
			ok = 1
		}

		t.Logf("#3179 R2_STATUS=%d", w.Code)
		t.Logf("#3179 R2_CODE=%d", resp.Code)
		t.Logf("#3179 R2_TOTAL=%d", resp.Data.Total)
		t.Logf("#3179 R2_LIST_LEN=%d", len(resp.Data.List))
		t.Logf("#3179 R2_USER_ID_MATCHES=%d", matches)
		t.Logf("#3179 R2_OK=%d", ok)

		require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
		require.Equal(t, 20000, resp.Code)
		require.Equal(t, int64(1), resp.Data.Total, "id == iam_sub 的账号不得漏行")
		require.Len(t, resp.Data.List, 1, "id == iam_sub 的账号不得重复")
		require.Equal(t, sameID, resp.Data.List[0].UserID)
	})

	// R3: legacy rows that stored the IAM subject in site_members.user_id.
	t.Run("R3_legacy_iamsub_row", func(t *testing.T) {
		db := testfixtures.SetupTestDB(t)
		testutil.SetDB(t, db)
		ensureCusPermCodesColumn3179(t, db)

		tenantID := seedTenant3179(t, db)
		site := seedSite3179(t, db, tenantID, tenantID, "S-R3")
		localID := uuid.NewString()
		iamSub := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: localID, IAMSub: iamSub, TenantID: tenantID, OrgID: tenantID,
			Username: "u-r3", Name: "U-R3", Role: "site_member", Status: "active",
		}).Error)
		// legacy shape: user_id carries the IAM subject, no users.id equals it.
		// Migration 026 attaches site_members.user_id → users(id); a row that stores
		// the IAM subject predates that constraint, so the FK trigger is suspended
		// for this single fixture insert (schema untouched, triggers restored below).
		require.NoError(t, db.Exec(`ALTER TABLE site_members DISABLE TRIGGER ALL`).Error)
		t.Cleanup(func() { _ = db.Exec(`ALTER TABLE site_members ENABLE TRIGGER ALL`).Error })
		seedMember3179(t, db, tenantID, site.ID, iamSub)
		require.NoError(t, db.Exec(`ALTER TABLE site_members ENABLE TRIGGER ALL`).Error)

		legacyOnly := legacyOnlyRows3179(t, db)
		w, resp := getMembers3179(t, memberListRouter3179(db, tenantID), "/api/admin/users?page=1&page_size=20")

		userID := ""
		if len(resp.Data.List) > 0 {
			userID = resp.Data.List[0].UserID
		}
		isLocal, isIamSub := 0, 0
		if userID == localID && userID != "" {
			isLocal = 1
		}
		if userID == iamSub && userID != "" {
			isIamSub = 1
		}
		ok := 0
		if legacyOnly == 1 && w.Code == http.StatusOK && resp.Code == 20000 &&
			resp.Data.Total == 1 && len(resp.Data.List) == 1 && isLocal == 1 && isIamSub == 0 {
			ok = 1
		}

		t.Logf("#3179 R3_STATUS=%d", w.Code)
		t.Logf("#3179 R3_LEGACY_ONLY_ROWS=%d", legacyOnly)
		t.Logf("#3179 R3_TOTAL=%d", resp.Data.Total)
		t.Logf("#3179 R3_LIST_LEN=%d", len(resp.Data.List))
		t.Logf("#3179 R3_USER_ID_IS_LOCAL=%d", isLocal)
		t.Logf("#3179 R3_USER_ID_IS_IAMSUB=%d", isIamSub)
		t.Logf("#3179 R3_OK=%d", ok)

		require.Equal(t, int64(1), legacyOnly, "夹具必须真的是 legacy 形态（只按 iam_sub 命中）")
		require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
		require.Equal(t, 20000, resp.Code)
		require.Equal(t, int64(1), resp.Data.Total, "legacy 形态的行不得丢失")
		require.Len(t, resp.Data.List, 1, "legacy 形态的行不得重复")
		require.Equal(t, localID, resp.Data.List[0].UserID, "legacy 行必须反解出本地 users.id")
	})

	// R4: user_id collides with another user's iam_sub — local id wins.
	t.Run("R4_collision_dedup", func(t *testing.T) {
		db := testfixtures.SetupTestDB(t)
		testutil.SetDB(t, db)
		ensureCusPermCodesColumn3179(t, db)

		tenantID := seedTenant3179(t, db)
		site := seedSite3179(t, db, tenantID, tenantID, "S-R4")
		localA := uuid.NewString()
		localB := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: localA, IAMSub: uuid.NewString(), TenantID: tenantID, OrgID: tenantID,
			Username: "u-r4a", Name: "U-R4-A", Role: "site_member", Status: "active",
		}).Error)
		// B's IAM subject equals A's local id → two subqueries can match.
		require.NoError(t, db.Create(&models.User{
			ID: localB, IAMSub: localA, TenantID: tenantID, OrgID: tenantID,
			Username: "u-r4b", Name: "U-R4-B", Role: "site_member", Status: "active",
		}).Error)
		seedMember3179(t, db, tenantID, site.ID, localA)

		w, resp := getMembers3179(t, memberListRouter3179(db, tenantID), "/api/admin/users?page=1&page_size=20")

		userID := ""
		if len(resp.Data.List) > 0 {
			userID = resp.Data.List[0].UserID
		}
		isA, isB := 0, 0
		if userID == localA && userID != "" {
			isA = 1
		}
		if userID == localB && userID != "" {
			isB = 1
		}
		ok := 0
		if w.Code == http.StatusOK && resp.Data.Total == 1 &&
			len(resp.Data.List) == 1 && isA == 1 && isB == 0 {
			ok = 1
		}

		t.Logf("#3179 R4_STATUS=%d", w.Code)
		t.Logf("#3179 R4_TOTAL=%d", resp.Data.Total)
		t.Logf("#3179 R4_LIST_LEN=%d", len(resp.Data.List))
		t.Logf("#3179 R4_USER_ID_IS_A=%d", isA)
		t.Logf("#3179 R4_USER_ID_IS_B=%d", isB)
		t.Logf("#3179 R4_OK=%d", ok)

		require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
		require.Equal(t, int64(1), resp.Data.Total, "冲突形态不得让同一成员行计数翻倍")
		require.Len(t, resp.Data.List, 1, "冲突形态不得输出 2 条")
		require.Equal(t, localA, resp.Data.List[0].UserID, "本地 id 优先于他人 iam_sub 的命中")
	})

	// R5: total and list share one FROM clause across pages and tenants.
	t.Run("R5_total_consistency", func(t *testing.T) {
		db := testfixtures.SetupTestDB(t)
		testutil.SetDB(t, db)
		ensureCusPermCodesColumn3179(t, db)

		tenantID := seedTenant3179(t, db)
		siteA := seedSite3179(t, db, tenantID, tenantID, "S-R5-A")
		siteB := seedSite3179(t, db, tenantID, tenantID, "S-R5-B")

		// member 1: local id != iam_sub
		u1 := seedUser3179(t, db, tenantID, tenantID, "U-R5-1", uuid.NewString())
		// member 2: local id == iam_sub
		sameID := uuid.NewString()
		require.NoError(t, db.Create(&models.User{
			ID: sameID, IAMSub: sameID, TenantID: tenantID, OrgID: tenantID,
			Username: "u-r5b", Name: "U-R5-2", Role: "site_member", Status: "active",
		}).Error)
		// member 3: local id != iam_sub in the second site
		u3 := seedUser3179(t, db, tenantID, tenantID, "U-R5-3", uuid.NewString())

		seedMember3179(t, db, tenantID, siteA.ID, u1.ID)
		seedMember3179(t, db, tenantID, siteA.ID, sameID)
		seedMember3179(t, db, tenantID, siteB.ID, u3.ID)

		// other tenant — must never leak into tenant T's list/total
		tenantB := seedTenant3179(t, db)
		siteC := seedSite3179(t, db, tenantB, tenantB, "S-R5-C")
		otherSiteID := siteC.ID
		other := seedUser3179(t, db, tenantB, tenantB, "U-R5-OTHER", uuid.NewString())
		seedMember3179(t, db, tenantB, otherSiteID, other.ID)

		r := memberListRouter3179(db, tenantID)
		_, p1 := getMembers3179(t, r, "/api/admin/users?page=1&page_size=20")
		_, p2 := getMembers3179(t, r, "/api/admin/users?page=2&page_size=2")

		otherRows := 0
		for _, page := range []listMembersResp3179{p1, p2} {
			for _, row := range page.Data.List {
				if row.UserID == other.ID || row.SiteID == otherSiteID {
					otherRows++
				}
			}
		}
		ok := 0
		if p1.Data.Total == 3 && len(p1.Data.List) == 3 &&
			p2.Data.Total == 3 && len(p2.Data.List) == 1 && otherRows == 0 {
			ok = 1
		}

		t.Logf("#3179 R5_TOTAL_P1=%d", p1.Data.Total)
		t.Logf("#3179 R5_LIST_LEN_P1=%d", len(p1.Data.List))
		t.Logf("#3179 R5_TOTAL_P2=%d", p2.Data.Total)
		t.Logf("#3179 R5_LIST_LEN_P2=%d", len(p2.Data.List))
		t.Logf("#3179 R5_OTHER_TENANT_ROWS=%d", otherRows)
		t.Logf("#3179 R5_OK=%d", ok)

		require.Equal(t, int64(3), p1.Data.Total)
		require.Len(t, p1.Data.List, 3, "三个成员都必须出现在第一页")
		require.Equal(t, int64(3), p2.Data.Total, "total 必须与列表同口径（不随分页变化）")
		require.Len(t, p2.Data.List, 1, "第 2 页（page_size=2）应只剩 1 条")
		require.Equal(t, 0, otherRows, "跨租户成员不得泄漏")
	})
}
