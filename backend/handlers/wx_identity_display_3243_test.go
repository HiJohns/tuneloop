package handlers

// #3243 Phase 3：登录点选择展示口径（label / 排序 / 徽标 / 合并）的行为用例。
//
// 口径（docs/evidence/3243/plan.md D1–D6）：登录时选择的是**登录点**，不是身份；
// 一个组织关系 = 一个登录点，同组织多角色合并为徽标并集。
//
// 证据 token（scripts/verify-3243.sh r1/r2/r3/r4）：
//
//	r1: LBL_ORG_BASE_OK / LBL_PRIMARY_OVERRIDE / LBL_COLLISION_PAIR /
//	    LBL_FALLBACK_OK / LBL_LEGACY_SITE / LBL_LEGACY_MERCHANT /
//	    LBL_LEGACY_NOT_CUSTOMER / LBL_UNIQUE_OK / LBL_SAME_ORG_UNIQUE
//	r2: ORD_COUNT / ORD_RANKS_OK / ORD_CUSTOMER_LAST / ORD_IDEMPOTENT / ORD_TIE_USER
//	r3: MRG_POINTS / MRG_BADGE_COUNT / MRG_ADMIN_IMPLIES / MRG_CUSTOMER_BADGE
//	r4: PAY_CONTEXTS / PAY_RANKS_OK / PAY_BADGES / PAY_LABEL_ORG / PAY_FIELDS_KEPT /
//	    PAY_LEGACY_NOT_CUSTOMER / PAY_CONTEXT_KEYS_KEPT

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func wxBool(v bool) int {
	if v {
		return 1
	}
	return 0
}

// TestWxIdentityLabel3243 覆盖 D2：基名 = IAM 覆盖 label → org_name →
// site_name → merchant_name → #<org_id:8>；同响应内基名冲突整体升级为
// 「商户名 · 基名」；legacy 员工回退网点/商户基名且**永不**是「顾客」。
func TestWxIdentityLabel3243(t *testing.T) {
	// 1) 唯一基名：org_name 优先（与 PC 选择组织页主文本同源）。
	base := wxIdentityLabelBase("", "海淀店", "卡丹萨乐器", "cadenza", "org-11111111")
	require.Equal(t, "海淀店", base, "基名必须取 IAM 组织名")
	t.Logf("LBL_ORG_BASE_OK=%d", wxBool(base == "海淀店"))

	// 2) IAM 覆盖 label（primary → 「平台总部」）优先于 org_name。
	override := wxIdentityLabelBase("平台总部", "平台总部组织", "", "cadenza", "org-hq")
	require.Equal(t, "平台总部", override, "IAM 覆盖 label 必须优先")
	t.Logf("LBL_PRIMARY_OVERRIDE=%d", wxBool(override == "平台总部"))

	// 3) 同响应内两条同名 org_name（跨商户）→ 整体升级为「商户名 · 基名」。
	entries := []wxIdentityEntry{
		{Type: "org", OrgID: "org-aaaaaaaaaaaa", OrgName: "卡丹萨乐器", MerchantName: "cadenza", SiteName: "卡丹萨乐器"},
		{Type: "org", OrgID: "org-bbbbbbbbbbbb", OrgName: "卡丹萨乐器", MerchantName: "卡丹萨", SiteName: "卡丹萨乐器"},
	}
	resp := []wxIdentityEntry{
		entries[0],
		entries[1],
		{Type: "org", OrgID: "org-hd", OrgName: "海淀店", MerchantName: "cadenza", SiteName: "卡丹萨乐器"},
		{Type: "org", OrgID: "org-hq", OrgName: "平台总部组织", IAMLabel: "平台总部", MerchantName: "cadenza"},
		{Type: "org", OrgID: "org-xty", MerchantName: "卡丹萨", SiteName: "卡丹萨西铁营", Legacy: true},
		{Type: "org", MerchantName: "cadenza", Legacy: true, AccountName: "员工小李"},
		{Type: "customer", IAMLabel: "顾客"},
	}
	disambiguateWxIdentityLabels(resp)

	require.Equal(t, "cadenza · 卡丹萨乐器", resp[0].Label, "LBL_COLLISION_A")
	require.Equal(t, "卡丹萨 · 卡丹萨乐器", resp[1].Label, "LBL_COLLISION_B")
	collisionPair := 0
	for _, e := range resp[:2] {
		if strings.Contains(e.Label, " · ") {
			collisionPair++
		}
	}
	require.Equal(t, 2, collisionPair, "LBL_COLLISION_PAIR：冲突组整体升级")
	t.Logf("LBL_COLLISION_PAIR=%d", collisionPair)

	// 消歧结果与输入顺序无关（同一集合不同顺序 → 同一组 label）。
	reversed := []wxIdentityEntry{entries[1], entries[0]}
	disambiguateWxIdentityLabels(reversed)
	require.Equal(t, "卡丹萨 · 卡丹萨乐器", reversed[0].Label, "顺序无关：第二条仍是 B")
	require.Equal(t, "cadenza · 卡丹萨乐器", reversed[1].Label, "顺序无关：第一条仍是 A")

	// 4) 全字段缺失 → `#<org_id 前 8 位>`（D2 规格口径；按 fixture 计算，不写字面量）。
	fallbackOrgID := "org12345abcdef"
	fallback := wxIdentityLabelBase("", "", "", "", fallbackOrgID)
	require.Equal(t, "#"+fallbackOrgID[:8], fallback, "LBL_FALLBACK：末级必须是 #<org_id 前 8 位>")
	t.Logf("LBL_FALLBACK_OK=%d", wxBool(fallback == "#"+fallbackOrgID[:8]))

	// 5) legacy 员工：有 org_id → 网点基名；无 org_id → 商户基名；永不为「顾客」。
	require.Equal(t, "卡丹萨西铁营", resp[4].Label, "LBL_LEGACY_SITE")
	t.Logf("LBL_LEGACY_SITE=%d", wxBool(resp[4].Label == "卡丹萨西铁营"))
	require.Equal(t, "cadenza", resp[5].Label, "LBL_LEGACY_MERCHANT")
	t.Logf("LBL_LEGACY_MERCHANT=%d", wxBool(resp[5].Label == "cadenza"))
	legacyNotCustomer := wxBool(resp[5].Label != "顾客" && resp[4].Label != "顾客")
	require.Equal(t, 1, legacyNotCustomer, "LBL_LEGACY_NOT_CUSTOMER：legacy 员工不得被写成顾客")
	t.Logf("LBL_LEGACY_NOT_CUSTOMER=%d", legacyNotCustomer)

	// 6) 同响应内非顾客 label 互不相同（#2455 可辨识性不回归）。
	seen := map[string]bool{}
	unique := 1
	for _, e := range resp {
		if e.Type == "customer" {
			continue
		}
		if seen[e.Label] {
			unique = 0
		}
		seen[e.Label] = true
	}
	require.Equal(t, 1, unique, "LBL_UNIQUE_OK：同响应内非顾客 label 必须互不相同")
	t.Logf("LBL_UNIQUE_OK=%d", unique)

	// 7) 跨账户同一 org_id（不同用户）→ 第 4 级 `基名 · #<user_id 前 4 位>`：
	//    两个 user_id 的前 4 位不同时必须靠该级区分（Round 3 Bug 1 的闭环）。
	level4 := []wxIdentityEntry{
		{Account: 0, UserID: "aaaa1111", Type: "org", OrgID: "org-shared3", OrgName: "合奏店"},
		{Account: 1, UserID: "bbbb2222", Type: "org", OrgID: "org-shared3", OrgName: "合奏店"},
	}
	disambiguateWxIdentityLabels(level4)
	require.Equal(t, "合奏店 · #"+"aaaa", level4[0].Label, "第 4 级：user_id 前 4 位区分跨账户同 org")
	require.Equal(t, "合奏店 · #"+"bbbb", level4[1].Label, "第 4 级：user_id 前 4 位区分跨账户同 org")
	require.NotEqual(t, level4[0].Label, level4[1].Label, "第 4 级必须产出互不相同的 label")

	// 8) 同 org 跨账户 + user_id 前 4 位相同 → 第 5 级兜底序数（严格唯一有实现保证）。
	//    G0 的两组 fixture：`user-aaaa1111` / `user-bbbb2222`（同 org-shared）、
	//    `user-c1` / `user-c2`（同 org-shared2）；它们的 user_id 前 4 位恰好都是
	//    「user」，因此这两组都必须落到兜底序数而不是第 4 级。
	sameOrg := []wxIdentityEntry{
		{Account: 0, UserID: "user-aaaa1111", Type: "org", OrgID: "org-shared", OrgName: "卡丹萨乐器"},
		{Account: 1, UserID: "user-bbbb2222", Type: "org", OrgID: "org-shared", OrgName: "卡丹萨乐器"},
		{Account: 2, UserID: "user-c1", Type: "org", OrgID: "org-shared2", OrgName: "海淀店"},
		{Account: 3, UserID: "user-c2", Type: "org", OrgID: "org-shared2", OrgName: "海淀店"},
		{Account: 4, UserID: "user-z", Type: "customer", IAMLabel: "顾客"},
	}
	disambiguateWxIdentityLabels(sameOrg)
	ensureUniqueWxIdentityLabels(sameOrg)
	seenSameOrg := map[string]bool{}
	sameOrgUnique := 1
	for _, e := range sameOrg {
		if e.Type == "customer" {
			continue
		}
		if seenSameOrg[e.Label] {
			sameOrgUnique = 0
		}
		seenSameOrg[e.Label] = true
	}
	require.Equal(t, 1, sameOrgUnique, "LBL_SAME_ORG_UNIQUE：跨账户同 org 也必须严格唯一")
	t.Logf("LBL_SAME_ORG_UNIQUE=%d", sameOrgUnique)
	require.Equal(t, "卡丹萨乐器 · #2", sameOrg[1].Label, "兜底序数从 2 起（(user_id, account) 升序保留第一条）")
	require.Equal(t, "海淀店 · #2", sameOrg[3].Label, "第二组同 org 同样走兜底，互不串味")

	// 兜底是幂等的：重复调用不得继续追加序数。
	before := []string{sameOrg[1].Label, sameOrg[3].Label}
	ensureUniqueWxIdentityLabels(sameOrg)
	require.Equal(t, before, []string{sameOrg[1].Label, sameOrg[3].Label}, "ensureUniqueWxIdentityLabels 必须幂等")
}

// TestWxIdentityOrder3243 覆盖 D3：rank 组织 0 / 顾客 1；三级全序
// （rank → label → user_id）；幂等（同一输入两次、逆序输入结果一致）。
func TestWxIdentityOrder3243(t *testing.T) {
	build := func() []wxIdentityEntry {
		return []wxIdentityEntry{
			// 故意打乱输入顺序：顾客在前、组织乱序。
			{Type: "customer", UserID: "user-b", IAMLabel: "顾客"},
			{Type: "org", UserID: "user-1", OrgID: "org-b", OrgName: "Bravo"},
			{Type: "customer", UserID: "user-a", IAMLabel: "顾客"},
			{Type: "org", UserID: "user-1", OrgID: "org-a", OrgName: "Alpha"},
			{Type: "org", UserID: "user-1", OrgID: "org-c", OrgName: "Charlie"},
		}
	}
	sortFinal := func(entries []wxIdentityEntry) []wxIdentityEntry {
		disambiguateWxIdentityLabels(entries)
		sortWxIdentityContexts(entries)
		return entries
	}
	signature := func(entries []wxIdentityEntry) (string, string) {
		labels := make([]string, 0, len(entries))
		users := make([]string, 0, len(entries))
		for _, e := range entries {
			labels = append(labels, e.Label)
			users = append(users, e.UserID)
		}
		return strings.Join(labels, "|"), strings.Join(users, "|")
	}
	rankSeq := func(entries []wxIdentityEntry) string {
		parts := make([]string, 0, len(entries))
		for _, e := range entries {
			parts = append(parts, string(rune('0'+wxIdentityRank(e.Type))))
		}
		return strings.Join(parts, ",")
	}

	ordered := sortFinal(build())
	require.Len(t, ordered, 5)
	t.Logf("ORD_COUNT=%d", len(ordered))

	ranks := rankSeq(ordered)
	require.Equal(t, "0,0,0,1,1", ranks, "ORD_RANKS_OK")
	t.Logf("ORD_RANKS_OK=%d", wxBool(ranks == "0,0,0,1,1"))

	customerLast := ordered[len(ordered)-1].Type == "customer"
	require.True(t, customerLast, "ORD_CUSTOMER_LAST：顾客恒在最后")
	t.Logf("ORD_CUSTOMER_LAST=%d", wxBool(customerLast))

	// 幂等：同一输入再排一次，以及逆序输入，结果一致。
	labels1, users1 := signature(ordered)
	again := build()
	disambiguateWxIdentityLabels(again)
	sortWxIdentityContexts(again)
	sortWxIdentityContexts(again)
	labels2, users2 := signature(again)

	reversed := make([]wxIdentityEntry, 0, 5)
	for i := len(build()) - 1; i >= 0; i-- {
		reversed = append(reversed, build()[i])
	}
	disambiguateWxIdentityLabels(reversed)
	sortWxIdentityContexts(reversed)
	labels3, users3 := signature(reversed)

	idempotent := labels1 == labels2 && labels1 == labels3 && users1 == users2 && users1 == users3
	require.True(t, idempotent, "ORD_IDEMPOTENT：重复排序 / 逆序输入必须得到同一序列")
	t.Logf("ORD_IDEMPOTENT=%d", wxBool(idempotent))

	// 同名顾客按 user_id 稳定（三级全序的第三级）。
	tieUser := strings.Join([]string{ordered[3].UserID, ordered[4].UserID}, ",") == "user-a,user-b"
	require.True(t, tieUser, "ORD_TIE_USER：同名顾客按 user_id 升序")
	t.Logf("ORD_TIE_USER=%d", wxBool(tieUser))
}

// TestWxIdentityMergeBadges3243 覆盖 D1/D4：同账户同 org_id 的多条关系合并为
// 一个登录点，徽标取并集；site_admin 隐含 site_member；顾客徽标为「顾客」。
func TestWxIdentityMergeBadges3243(t *testing.T) {
	entries := []wxIdentityEntry{
		{
			Account: 0, UserID: "user-1", Type: "org", OrgID: "org-shared", OrgName: "新街口店",
			Role: "ADMIN", RoleCodes: normalizeWxIdentityRoleCodes("ADMIN", nil),
		},
		{
			Account: 0, UserID: "user-1", Type: "org", OrgID: "org-shared", OrgName: "新街口店",
			Role: "STAFF", FunctionalRoles: []string{"repair_technician"},
			RoleCodes: normalizeWxIdentityRoleCodes("STAFF", []string{"repair_technician"}),
		},
		{Account: 0, UserID: "user-1", Type: "customer", IAMLabel: "顾客", RoleCodes: normalizeWxIdentityRoleCodes("USER", nil)},
	}

	final := finalizeWxIdentityResponse(entries)

	points := make([]wxIdentityEntry, 0, len(final))
	for _, e := range final {
		if e.Type != "customer" {
			points = append(points, e)
		}
	}
	require.Len(t, points, 1, "MRG_POINTS：同组织多角色恰一条登录点")
	t.Logf("MRG_POINTS=%d", len(points))

	badges := points[0].RoleBadges
	require.Len(t, badges, 2, "MRG_BADGE_COUNT：网点管理员 + 维修师傅")
	require.Equal(t, "网点管理员 · 维修师傅", strings.Join(badges, " · "))
	t.Logf("MRG_BADGE_COUNT=%d", len(badges))

	implies := wxBool(!strings.Contains(strings.Join(badges, " · "), "员工"))
	require.Equal(t, 1, implies, "MRG_ADMIN_IMPLIES：site_admin 隐含 site_member，不并列「员工」")
	t.Logf("MRG_ADMIN_IMPLIES=%d", implies)

	customerBadges := []string{}
	for _, e := range final {
		if e.Type == "customer" {
			customerBadges = e.RoleBadges
		}
	}
	require.Equal(t, []string{"顾客"}, customerBadges, "MRG_CUSTOMER_BADGE")
	t.Logf("MRG_CUSTOMER_BADGE=%d", wxBool(len(customerBadges) == 1 && customerBadges[0] == "顾客"))
}

// TestWxAccountsLoginPointsPayload3243 覆盖 R4：`GET /api/auth/wx-accounts`
// 的登录点契约 —— 每账户 contexts 按 D3 排好、每条带 rank / role_badges、
// label 基名来自 IAM org_name、展示字段保留、legacy 员工不再是「顾客」。
func TestWxAccountsLoginPointsPayload3243(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantCadenza, tenantKadansa := uuid.NewString(), uuid.NewString()
	orgSharedCadenza := uuid.NewString() // 同名 org_name「卡丹萨乐器」，商户 cadenza
	orgSharedKadansa := uuid.NewString() // 同名 org_name「卡丹萨乐器」，商户 卡丹萨
	orgHaidian := uuid.NewString()       // 账户 B 的独立组织，不与 A 撞名

	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("L3243"), TenantID: tenantCadenza,
		OrgID: uuid.NewString(), Name: "cadenza", Address: "x", ContactName: "c",
		ContactPhone: "1", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("L3243"), TenantID: tenantKadansa,
		OrgID: uuid.NewString(), Name: "卡丹萨", Address: "x", ContactName: "c",
		ContactPhone: "1", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	for _, s := range []models.Site{
		{ID: uuid.NewString(), TenantID: tenantCadenza, OrgID: orgSharedCadenza, Name: "卡丹萨乐器", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantKadansa, OrgID: orgSharedKadansa, Name: "卡丹萨乐器", Status: "active"},
	} {
		require.NoError(t, db.Create(&s).Error)
	}

	legacyStaff := uuid.NewString()
	accounts := []map[string]interface{}{
		{
			// 账户 A：两个组织登录点（同名跨商户）+ 顾客；contexts 输入序故意打乱。
			"user_id": uuid.NewString(), "name": "员工小王", "nickname": "小王", "role": "STAFF",
			"org_id": orgSharedCadenza, "tenant_id": tenantCadenza,
			"contexts": []map[string]interface{}{
				{"type": "customer", "label": "顾客"},
				{"type": "org", "org_id": orgSharedKadansa, "org_name": "卡丹萨乐器", "role": "STAFF"},
				{"type": "org", "org_id": orgSharedCadenza, "org_name": "卡丹萨乐器", "role": "ADMIN"},
			},
		},
		{
			// 账户 B：一个组织登录点（独立组织，不与 A 撞名）。
			"user_id": uuid.NewString(), "name": "员工小李", "nickname": "小李", "role": "STAFF",
			"org_id": orgHaidian, "tenant_id": tenantCadenza,
			"contexts": []map[string]interface{}{
				{"type": "org", "org_id": orgHaidian, "org_name": "海淀店", "role": "site_member"},
			},
		},
		{
			// 账户 C：legacy 员工（无 contexts、org_id 空）——不得显示成「顾客」。
			"user_id": legacyStaff, "name": "员工小赵", "nickname": "小赵", "role": "STAFF",
			"org_id": "", "tenant_id": tenantCadenza,
		},
	}

	srv := newWxAccountsMockServer(t, accounts)
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	router := gin.New()
	router.GET("/api/auth/wx-accounts", NewAuthHandler(db).WxAccounts)

	req := httptest.NewRequest(http.MethodGet, "/api/auth/wx-accounts?code=login-points-3243", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			Accounts []map[string]interface{} `json:"accounts"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.EqualValues(t, 20000, resp.Code)
	require.Len(t, resp.Data.Accounts, 3, "三个账户各占一个 accounts[] 元素")

	contextCount := 0
	ranksOK := 1
	badgesOK := 1
	labelOrg := 1
	fieldsKept := 1
	keysKept := 1
	requiredKeys := []string{"type", "org_id", "role", "functional_roles", "label", "rank", "role_badges"}

	for _, rawAccount := range resp.Data.Accounts {
		contexts, ok := rawAccount["contexts"].([]interface{})
		require.True(t, ok, "contexts 必须是数组: %v", rawAccount["contexts"])
		if len(contexts) == 0 {
			continue
		}
		lastRank := -1
		for _, raw := range contexts {
			item := raw.(map[string]interface{})
			contextCount++

			for _, key := range requiredKeys {
				if _, exists := item[key]; !exists {
					keysKept = 0
				}
			}

			rankFloat, ok := item["rank"].(float64)
			if !ok {
				ranksOK = 0
				continue
			}
			rank := int(rankFloat)
			if rank < lastRank {
				ranksOK = 0
			}
			lastRank = rank

			badges, _ := item["role_badges"].([]interface{})
			if len(badges) == 0 {
				badgesOK = 0
			}

			ctxType, _ := item["type"].(string)
			if ctxType == "customer" {
				continue
			}
			label, _ := item["label"].(string)
			orgName, _ := item["org_name"].(string)
			// 基名 = org_name（冲突时才加商户前缀）。
			if label != orgName && !strings.HasSuffix(label, " · "+orgName) {
				labelOrg = 0
			}
			for _, key := range []string{"org_name", "merchant_name", "site_name"} {
				if _, exists := item[key]; !exists {
					fieldsKept = 0
				}
			}
		}
	}
	require.Equal(t, 4, contextCount, "PAY_CONTEXTS")
	t.Logf("PAY_CONTEXTS=%d", contextCount)

	require.Equal(t, 1, ranksOK, "PAY_RANKS_OK：每账户 contexts 必须按 rank 升序")
	t.Logf("PAY_RANKS_OK=%d", ranksOK)
	require.Equal(t, 1, badgesOK, "PAY_BADGES：每条登录点必须带非空 role_badges")
	t.Logf("PAY_BADGES=%d", badgesOK)
	require.Equal(t, 1, labelOrg, "PAY_LABEL_ORG：label 基名必须来自 IAM org_name")
	t.Logf("PAY_LABEL_ORG=%d", labelOrg)
	require.Equal(t, 1, fieldsKept, "PAY_FIELDS_KEPT：org_name/merchant_name/site_name 必须保留")
	t.Logf("PAY_FIELDS_KEPT=%d", fieldsKept)
	require.Equal(t, 1, keysKept, "PAY_CONTEXT_KEYS_KEPT：既有字段 + rank/role_badges 必须同时存在")
	t.Logf("PAY_CONTEXT_KEYS_KEPT=%d", keysKept)

	// legacy 账户：rank=0、label 非「顾客」、role_badges 非空。
	legacyLabel, _ := resp.Data.Accounts[2]["label"].(string)
	legacyRank, _ := resp.Data.Accounts[2]["rank"].(float64)
	legacyBadges, _ := resp.Data.Accounts[2]["role_badges"].([]interface{})
	require.NotEqual(t, "顾客", legacyLabel, "PAY_LEGACY_NOT_CUSTOMER：legacy 员工不得显示成顾客")
	require.Equal(t, 0, int(legacyRank), "legacy 员工 rank = 0（组织登录点）")
	require.NotEmpty(t, legacyBadges, "legacy 员工必须有 role_badges")
	require.Equal(t, "员工", legacyBadges[0], "legacy 员工徽标 = 员工")
	t.Logf("PAY_LEGACY_NOT_CUSTOMER=%d", wxBool(legacyLabel != "顾客" && legacyRank == 0))
}
