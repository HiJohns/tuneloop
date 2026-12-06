package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// #3087 S1：待接受邀请的「同商户合并 + 计数」与商户解析单一实现。
//
// Owner 决策：
//   - D1 同一商户只展示真正发起邀请的岗位（网点级）条目；商户级 merchant_member
//     作为从属关系不再单独占一条；
//   - D2 计数按合并后的条目数（不是 staff_invites 行数）；
//   - D3（角标）由前端 profileBadgeTotal 承担，见 profileBadge.test.mjs。
//
// 本文件是 R1（合并与计数）/ R2（商户解析单一实现）的唯一断言源：所有 token 通过
// t.Logf 以 `I3087_TOKEN NAME=value` 机器行输出，由 scripts/verify-3087.sh 解析。
//
// 表驱动用例覆盖：①网点+merchant_member→1 条；②仅商户级→1 条；③同商户两条
// merchant_member→1 条；④重名不同商户→2 条；⑤merchant_staff 不被抑制→2 条；
// ⑥同 tenant_id 歧义→2 条且 merchant_id 为空；⑦两个网点各 1 条→2 条；
// ⑧悬空 site_id→不合并。

func i3087Emit(t *testing.T, name string, value int) {
	t.Helper()
	t.Logf("I3087_TOKEN %s=%d", name, value)
}

// merge3087Fixture 是一组隔离的商户/网点/用户种子。
type merge3087Fixture struct {
	db        *gorm.DB
	userSub   string
	userID    string
	merchantA models.Merchant
	merchantB models.Merchant
	siteS1    models.Site
	siteS2    models.Site
	created   []models.StaffInvite
}

func newMerchant3087(t *testing.T, db *gorm.DB, orgID, tenantID, name string) models.Merchant {
	t.Helper()
	m := models.Merchant{
		ID: uuid.New().String(), TenantID: tenantID, OrgID: orgID,
		Name: name, Code: uuid.New().String()[:12],
		Address: "x", ContactName: "c", ContactPhone: "13800000000",
		Status: "active", AdminUID: uuid.New().String(),
	}
	require.NoError(t, db.Create(&m).Error)
	return m
}

// setupMerge3087 按 G0 R1 的 seed 建库：商户 A/B（同名「卡丹萨」不同 id）+ 网点 S1/S2。
func setupMerge3087(t *testing.T) *merge3087Fixture {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	f := &merge3087Fixture{db: db, userSub: uuid.New().String(), userID: uuid.New().String()}
	require.NoError(t, db.Create(&models.User{
		ID: f.userID, IAMSub: f.userSub,
		Phone: "138" + uuid.New().String()[:8], Email: uuid.New().String()[:8] + "@example.com",
		TenantID: uuid.New().String(), OrgID: uuid.New().String(), Status: "active",
	}).Error)

	f.merchantA = newMerchant3087(t, db, uuid.New().String(), uuid.New().String(), "卡丹萨")
	f.merchantB = newMerchant3087(t, db, uuid.New().String(), uuid.New().String(), "卡丹萨")

	// 网点 S1/S2 挂在商户 A 的 org（实测形态：site.tenant_id = merchants.org_id）。
	mkSite := func(name string) models.Site {
		s := models.Site{
			ID: uuid.New().String(), TenantID: f.merchantA.OrgID, OrgID: uuid.New().String(),
			Name: name, Type: "normal", Status: "active",
		}
		require.NoError(t, db.Create(&s).Error)
		return s
	}
	f.siteS1 = mkSite("卡丹萨西铁营")
	f.siteS2 = mkSite("卡丹萨广安门")
	return f
}

// mkInvite3087 建一条可见邀请；order 越小 created_at 越新（查询按 created_at DESC）。
func mkInvite3087(t *testing.T, f *merge3087Fixture, kind, role string, siteID *string, orgID string, order int) models.StaffInvite {
	t.Helper()
	invitee := f.userID
	inv := models.StaffInvite{
		ID: uuid.New().String(), TenantID: uuid.New().String(), OrgID: orgID,
		SiteID: siteID, Kind: kind, Role: role, Code: uuid.New().String()[:16],
		Status: "pending", ExpiresAt: time.Now().Add(time.Hour),
		InviteeUserID: &invitee,
		CreatedAt:     time.Now().Add(-time.Duration(order) * time.Minute),
	}
	require.NoError(t, f.db.Create(&inv).Error)
	f.created = append(f.created, inv)
	return inv
}

func (f *merge3087Fixture) inviteOfKind(kind string) (models.StaffInvite, bool) {
	for _, inv := range f.created {
		if inv.Kind == kind {
			return inv, true
		}
	}
	return models.StaffInvite{}, false
}

// callPending3087 走生产入口（gin 路由 + 真实 handler）取待接受邀请。
func callPending3087(t *testing.T, f *merge3087Fixture) ([]map[string]interface{}, int) {
	t.Helper()
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyUserID, f.userSub)
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, uuid.New().String())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.GET("/api/user/invitations/pending", ListMyPendingInvitations)

	req := httptest.NewRequest("GET", "/api/user/invitations/pending", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code)

	var resp struct {
		Code int `json:"code"`
		Data struct {
			List  []map[string]interface{} `json:"list"`
			Count int                      `json:"count"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)
	return resp.Data.List, resp.Data.Count
}

func rowsByID3087(list []map[string]interface{}) map[string]map[string]interface{} {
	out := map[string]map[string]interface{}{}
	for _, row := range list {
		if id, ok := row["id"].(string); ok {
			out[id] = row
		}
	}
	return out
}

func intField3087(row map[string]interface{}, key string) int {
	if v, ok := row[key].(float64); ok {
		return int(v)
	}
	return -1
}

func strField3087(row map[string]interface{}, key string) string {
	if v, ok := row[key].(string); ok {
		return v
	}
	return ""
}

func inviteIDs3087(row map[string]interface{}) []string {
	raw, ok := row["group_invite_ids"].([]interface{})
	if !ok {
		return nil
	}
	out := make([]string, 0, len(raw))
	for _, v := range raw {
		if s, ok := v.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

// TestListMyPendingInvitationsMerge3087 是 R1 的唯一断言源。
func TestListMyPendingInvitationsMerge3087(t *testing.T) {
	mergeFail := 0
	groupCountMismatch := 0
	rowRows := map[string]int{}
	suppressedInGroupIDs := 0
	suppressedNotInList := 0
	merchantIDPresent := 0
	caseCount := 0

	run := func(token string, wantRows int,
		build func(t *testing.T, f *merge3087Fixture),
		check func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{}))) {
		// 用例名 = 令牌名，便于 artifact 对读。
		t.Run(token, func(t *testing.T) {
			f := setupMerge3087(t)
			build(t, f)
			list, total := callPending3087(t, f)
			caseCount++
			fail := func(format string, args ...interface{}) {
				mergeFail++
				t.Errorf(format, args...)
			}
			if len(list) != wantRows {
				fail("%s: rows=%d want %d", token, len(list), wantRows)
			}
			// D4：data.count 必须等于展示条目数（不是 staff_invites 行数）。
			if total != len(list) {
				fail("%s: data.count=%d want len(list)=%d", token, total, len(list))
			}
			rowRows[token] = len(list)

			// 通用：group_count 必须等于同组「保留条目数」。
			keptPerGroup := map[string]int{}
			for _, row := range list {
				keptPerGroup[strField3087(row, "group_key")]++
			}
			for _, row := range list {
				gk := strField3087(row, "group_key")
				if intField3087(row, "group_count") != keptPerGroup[gk] {
					groupCountMismatch++
					fail("%s: group_key=%s group_count=%d want %d", token, gk, intField3087(row, "group_count"), keptPerGroup[gk])
				}
				if len(inviteIDs3087(row)) < keptPerGroup[gk] {
					groupCountMismatch++
					fail("%s: group_key=%s group_invite_ids=%v 短于保留条目数=%d", token, gk, inviteIDs3087(row), keptPerGroup[gk])
				}
			}
			check(t, f, list, fail)
		})
	}

	// ① 网点级 + 同商户 merchant_member → 1 条岗位条目（商户级被抑制）。
	run("MERGE_ROWS_SITE_AND_MERCHANT", 1,
		func(t *testing.T, f *merge3087Fixture) {
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantA.OrgID, 1)
			mkInvite3087(t, f, "site_member", "site_member", &f.siteS1.ID, f.merchantA.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			siteInv, ok := f.inviteOfKind("site_member")
			if !ok {
				fail("①: 网点级邀请未创建")
				return
			}
			row := rowsByID3087(list)[siteInv.ID]
			if row == nil {
				fail("①: 网点级条目缺失（被错误抑制）")
				return
			}
			if strField3087(row, "group_key") != f.merchantA.ID {
				fail("①: group_key=%q want 商户 A id %q", strField3087(row, "group_key"), f.merchantA.ID)
			}
			if intField3087(row, "group_count") != 1 {
				fail("①: group_count=%d want 1", intField3087(row, "group_count"))
			}
			ids := inviteIDs3087(row)
			if len(ids) != 2 {
				fail("①: group_invite_ids=%v want 2 个 id（含被抑制的 merchant_member）", ids)
			}
			if strField3087(row, "merchant_id") == f.merchantA.ID {
				merchantIDPresent = 1
			} else {
				fail("①: merchant_id=%q want %q", strField3087(row, "merchant_id"), f.merchantA.ID)
			}
			// 被抑制条目：不得出现在 list 中。
			suppressedStillListed := false
			for _, it := range list {
				if it["kind"] == "merchant_member" {
					suppressedStillListed = true
				}
			}
			if suppressedStillListed {
				fail("①: merchant_member 未被抑制，仍在 list 中")
			} else {
				suppressedNotInList = 1
			}
			// 但它必须仍在 group_invite_ids（供 #3088 选择 sibling）。
			nonSite := 0
			for _, id := range ids {
				if id != siteInv.ID {
					nonSite++
				}
			}
			if nonSite == 1 {
				suppressedInGroupIDs = 1
			} else {
				fail("①: group_invite_ids=%v 未包含且仅包含一个被抑制 id", ids)
			}
		})

	// ② 仅商户级 → 1 条「商户成员」。
	run("MERGE_ROWS_MERCHANT_ONLY", 1,
		func(t *testing.T, f *merge3087Fixture) {
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantA.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			row := list[0]
			if strField3087(row, "role_label") != "商户成员" {
				fail("②: role_label=%q want 商户成员", strField3087(row, "role_label"))
			}
			if strField3087(row, "name") != "卡丹萨" {
				fail("②: name=%q want 卡丹萨", strField3087(row, "name"))
			}
			if strField3087(row, "merchant_id") != f.merchantA.ID {
				fail("②: merchant_id=%q want %q", strField3087(row, "merchant_id"), f.merchantA.ID)
			}
			if intField3087(row, "group_count") != 1 {
				fail("②: group_count=%d want 1", intField3087(row, "group_count"))
			}
		})

	// ③ 同商户两条 merchant_member → 1 条（保留最新）。
	run("MERGE_ROWS_DUP_MERCHANT", 1,
		func(t *testing.T, f *merge3087Fixture) {
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantA.OrgID, 1)
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantA.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			row := list[0]
			if intField3087(row, "group_count") != 1 {
				fail("③: group_count=%d want 1", intField3087(row, "group_count"))
			}
			if len(inviteIDs3087(row)) != 2 {
				fail("③: group_invite_ids=%v want 2 个 id", inviteIDs3087(row))
			}
			if strField3087(row, "id") != f.created[1].ID {
				fail("③: 保留条目=%q want 最新一条 %q", strField3087(row, "id"), f.created[1].ID)
			}
		})

	// ④ 重名不同商户（同名「卡丹萨」）→ 2 条（禁止按名字分组）。
	run("MERGE_ROWS_SAME_NAME", 2,
		func(t *testing.T, f *merge3087Fixture) {
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantA.OrgID, 1)
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantB.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			keys := map[string]bool{}
			for _, row := range list {
				keys[strField3087(row, "group_key")] = true
			}
			if len(keys) != 2 {
				fail("④: group_key 集合=%v want 2 个不同商户", keys)
			}
			want := map[string]bool{f.merchantA.ID: true, f.merchantB.ID: true}
			for _, row := range list {
				if !want[strField3087(row, "merchant_id")] {
					fail("④: merchant_id=%q 不在 {商户A, 商户B}", strField3087(row, "merchant_id"))
				}
			}
		})

	// ⑤ merchant_staff 不被抑制（承载独立角色授予）→ 2 条。
	run("MERGE_ROWS_MERCHANT_STAFF", 2,
		func(t *testing.T, f *merge3087Fixture) {
			mkInvite3087(t, f, "site_member", "site_member", &f.siteS1.ID, f.merchantA.OrgID, 1)
			mkInvite3087(t, f, "merchant_staff", "merchant_staff", nil, f.merchantA.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			labels := map[string]bool{}
			for _, row := range list {
				labels[strField3087(row, "role_label")] = true
			}
			if !labels["网点员工"] || !labels["商户员工"] {
				fail("⑤: role_label 集合=%v want {网点员工, 商户员工}", labels)
			}
			for _, row := range list {
				if intField3087(row, "group_count") != 2 {
					fail("⑤: group_count=%d want 2（同组两个角色各占一条）", intField3087(row, "group_count"))
				}
			}
		})

	// ⑥ 同 tenant_id 下两个商户且无 org_id 命中 → 歧义 fail-closed，2 条且 merchant_id 为空。
	run("MERGE_ROWS_AMBIGUOUS", 2,
		func(t *testing.T, f *merge3087Fixture) {
			sharedTenant := uuid.New().String()
			newMerchant3087(t, f.db, uuid.New().String(), sharedTenant, "歧义甲")
			newMerchant3087(t, f.db, uuid.New().String(), sharedTenant, "歧义乙")
			ambSiteOrg := uuid.New().String()
			ambSite := models.Site{
				ID: uuid.New().String(), TenantID: sharedTenant, OrgID: ambSiteOrg,
				Name: "歧义网点", Type: "normal", Status: "active",
			}
			require.NoError(t, f.db.Create(&ambSite).Error)
			// 网点级邀请：site.tenant 下 2 商户且无 org_id 命中 → 解析为空。
			mkInvite3087(t, f, "site_member", "site_member", &ambSite.ID, ambSiteOrg, 1)
			// 商户级邀请：org 锚不存在任何商户 → 解析为空。
			mkInvite3087(t, f, "merchant_member", "member", nil, uuid.New().String(), 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			_ = f
			for _, row := range list {
				if strField3087(row, "merchant_id") != "" {
					fail("⑥: merchant_id=%q want 空串（歧义必须 fail-closed）", strField3087(row, "merchant_id"))
				}
				gk := strField3087(row, "group_key")
				if gk == "" || gk == strField3087(row, "merchant_id") {
					fail("⑥: group_key=%q want invite:<id>", gk)
				}
			}
		})

	// ⑦ 同一商户两个网点各 1 条 → 2 条（每个网点级邀请 = 一个岗位条目）。
	run("MERGE_ROWS_TWO_SITES", 2,
		func(t *testing.T, f *merge3087Fixture) {
			mkInvite3087(t, f, "site_member", "site_member", &f.siteS1.ID, f.merchantA.OrgID, 1)
			mkInvite3087(t, f, "site_member", "site_member", &f.siteS2.ID, f.merchantA.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			for _, row := range list {
				if strField3087(row, "group_key") != f.merchantA.ID {
					fail("⑦: group_key=%q want %q", strField3087(row, "group_key"), f.merchantA.ID)
				}
				if intField3087(row, "group_count") != 2 {
					fail("⑦: group_count=%d want 2", intField3087(row, "group_count"))
				}
			}
		})

	// ⑧ 悬空 site_id → 不合并（不得用 invite.org_id 兜底跨组合并）。
	run("MERGE_ROWS_DANGLING", 2,
		func(t *testing.T, f *merge3087Fixture) {
			dangling := uuid.New().String()
			mkInvite3087(t, f, "site_member", "site_member", &dangling, f.merchantA.OrgID, 1)
			mkInvite3087(t, f, "merchant_member", "member", nil, f.merchantA.OrgID, 0)
		},
		func(t *testing.T, f *merge3087Fixture, list []map[string]interface{}, fail func(string, ...interface{})) {
			_ = f
			unresolved := 0
			for _, row := range list {
				if strField3087(row, "merchant_id") == "" {
					unresolved++
					if len(inviteIDs3087(row)) != 1 {
						fail("⑧: 未解析条目的 group_invite_ids=%v want 1", inviteIDs3087(row))
					}
				}
			}
			if unresolved != 1 {
				fail("⑧: 未解析条目数=%d want 1（悬空网点不得被解析为商户）", unresolved)
			}
		})

	i3087Emit(t, "MERGE_CASES", caseCount)
	i3087Emit(t, "MERGE_FAIL", mergeFail)
	for _, token := range []string{
		"MERGE_ROWS_SITE_AND_MERCHANT",
		"MERGE_ROWS_MERCHANT_ONLY",
		"MERGE_ROWS_DUP_MERCHANT",
		"MERGE_ROWS_SAME_NAME",
		"MERGE_ROWS_MERCHANT_STAFF",
		"MERGE_ROWS_AMBIGUOUS",
		"MERGE_ROWS_TWO_SITES",
		"MERGE_ROWS_DANGLING",
	} {
		i3087Emit(t, token, rowRows[token])
	}
	if groupCountMismatch == 0 {
		i3087Emit(t, "GROUP_COUNT_MATCH", 1)
	} else {
		i3087Emit(t, "GROUP_COUNT_MATCH", 0)
	}
	i3087Emit(t, "SUPPRESSED_IN_GROUP_IDS", suppressedInGroupIDs)
	i3087Emit(t, "SUPPRESSED_NOT_IN_LIST", suppressedNotInList)
	i3087Emit(t, "MERCHANT_ID_PRESENT", merchantIDPresent)
}

// TestResolveMerchantForInvite3087 是 R2 的唯一断言源：商户解析单一实现，
// 顺序为 org_id=site.tenant → tenant_id=site.tenant → org_id=site.org；
// 歧义/未知/悬空一律 fail-closed（绝不取任意一行）。商户级按 invite.org_id 锚。
func TestResolveMerchantForInvite3087(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	resolverFail := 0
	nameSame := 1
	tokens := map[string]int{}
	fail := func(format string, args ...interface{}) {
		resolverFail++
		t.Errorf(format, args...)
	}

	mkSite := func(tenantID string) models.Site {
		s := models.Site{
			ID: uuid.New().String(), TenantID: tenantID, OrgID: uuid.New().String(),
			Name: "解析网点", Type: "normal", Status: "active",
		}
		require.NoError(t, db.Create(&s).Error)
		return s
	}

	// ① org_id=site.tenant 优先：A1(org=X) 命中；A2(tenant_id=X) 是「只按 tenant 查」的陷阱。
	a1 := newMerchant3087(t, db, uuid.New().String(), uuid.New().String(), "甲商户")
	site1 := mkSite(a1.OrgID)
	newMerchant3087(t, db, uuid.New().String(), a1.OrgID, "乙商户")

	// ② tenant_id 回退：S2(tenant=T2)，无 org_id=T2 的商户，仅 A3 共享 T2。
	t2 := uuid.New().String()
	a3 := newMerchant3087(t, db, uuid.New().String(), t2, "丙商户")
	site2 := mkSite(t2)

	// ③ org_id=site.org 回退：S3(tenant=TN, org=SO3)，无 org_id=TN / tenant_id=TN，A4(org=SO3)。
	site3 := mkSite(uuid.New().String())
	a4 := newMerchant3087(t, db, site3.OrgID, uuid.New().String(), "丁商户")

	// ④ 歧义：S4(tenant=TAMB) 下两个商户，且无 org_id 命中。
	ambTenant := uuid.New().String()
	newMerchant3087(t, db, uuid.New().String(), ambTenant, "歧义甲")
	newMerchant3087(t, db, uuid.New().String(), ambTenant, "歧义乙")
	site4 := mkSite(ambTenant)

	cases := []struct {
		label    string
		site     models.Site
		wantID   string
		wantName string
		token    string
	}{
		{"org_id 优先", site1, a1.ID, a1.Name, "RESOLVER_ORG_WINS"},
		{"tenant_id 回退", site2, a3.ID, a3.Name, "RESOLVER_TENANT_FALLBACK"},
		{"org_id=site.org 回退", site3, a4.ID, a4.Name, "RESOLVER_SITE_ORG_FALLBACK"},
		{"歧义 fail-closed", site4, "", "", "RESOLVER_AMBIGUOUS_EMPTY"},
	}

	for _, tc := range cases {
		gotID, gotOrg := ResolveMerchantForInvite(db, "", &tc.site.ID)
		if gotID != tc.wantID {
			fail("%s: ResolveMerchantForInvite id=%q want %q", tc.label, gotID, tc.wantID)
		} else {
			tokens[tc.token] = 1
		}
		if tc.wantID != "" && gotOrg == "" {
			fail("%s: merchantOrgID 为空（#3088 sibling 选择需要 org 锚）", tc.label)
		}
		// 同源同序：merchantForSite 的名字必须与 resolveMerchantNameForSite 逐字相等。
		row, ok := merchantForSite(db, tc.site.OrgID, tc.site.TenantID)
		name := resolveMerchantNameForSite(db, tc.site.OrgID, tc.site.TenantID)
		if ok != (name != "") || (ok && row.Name != name) {
			nameSame = 0
			fail("%s: merchantForSite name=%q (ok=%v) ≠ resolveMerchantNameForSite=%q", tc.label, row.Name, ok, name)
		}
		if ok != (tc.wantID != "") {
			fail("%s: merchantForSite ok=%v want %v", tc.label, ok, tc.wantID != "")
		}
		if ok && (row.ID != tc.wantID || row.Name != tc.wantName) {
			fail("%s: merchantForSite id/name=%q/%q want %q/%q", tc.label, row.ID, row.Name, tc.wantID, tc.wantName)
		}
	}
	tokens["RESOLVER_NAME_SAME"] = nameSame

	// ⑤ 商户级按 invite.org_id 锚；未知 org / 悬空网点一律空。
	if gotID, gotOrg := ResolveMerchantForInvite(db, a1.OrgID, nil); gotID == a1.ID && gotOrg == a1.OrgID {
		tokens["RESOLVER_MERCHANT_LEVEL"] = 1
	} else {
		fail("⑤: 商户级解析 id=%q org=%q want (%q,%q)", gotID, gotOrg, a1.ID, a1.OrgID)
	}
	unknownEmpty := 1
	if gotID, _ := ResolveMerchantForInvite(db, uuid.New().String(), nil); gotID != "" {
		unknownEmpty = 0
		fail("未知 org 锚: got id=%q want 空串", gotID)
	}
	dangling := uuid.New().String()
	if gotID, _ := ResolveMerchantForInvite(db, a1.OrgID, &dangling); gotID != "" {
		unknownEmpty = 0
		fail("悬空网点: got id=%q want 空串（不得回落 invite.org_id）", gotID)
	}
	tokens["RESOLVER_UNKNOWN_EMPTY"] = unknownEmpty

	i3087Emit(t, "RESOLVER_CASES", len(cases)+1)
	i3087Emit(t, "RESOLVER_FAIL", resolverFail)
	for _, token := range []string{
		"RESOLVER_ORG_WINS",
		"RESOLVER_TENANT_FALLBACK",
		"RESOLVER_SITE_ORG_FALLBACK",
		"RESOLVER_AMBIGUOUS_EMPTY",
		"RESOLVER_UNKNOWN_EMPTY",
		"RESOLVER_MERCHANT_LEVEL",
		"RESOLVER_NAME_SAME",
	} {
		i3087Emit(t, token, tokens[token])
	}
}
