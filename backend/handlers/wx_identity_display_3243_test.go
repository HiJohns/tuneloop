package handlers

// #3243：身份选择展示口径（label 组成 / 排序）的行为用例。
//
// 证据 token（scripts/verify-3243.sh r1/r2/r3）：
//
//	r1: LABEL_BASE=海淀店 / LABEL_COLLIDE_A=cadenza · 卡丹萨乐器 /
//	    LABEL_COLLIDE_B=卡丹萨 · 卡丹萨乐器 / LABEL_FALLBACK=org12345 / LABEL_UNIQUE=1
//	r2: ORDER_RANKS=0,0,1,1,2 / CUSTOMER_LAST=1 / TECH_AFTER_STAFF=1 / ORDER_IDEMPOTENT=1
//	r3: CONTEXT_COUNT=4 / CONTEXT_RANKS=0,0,1,2 / LABEL_FROM_ORG_NAME=1 / FIELDS_KEPT=1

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

// TestWxIdentityLabel3243 覆盖 D1：基名 = IAM 组织名；同基名跨商户冲突升级为
// 「商户名 · 基名」；全字段缺失回退 org_id 前 8 位。
func TestWxIdentityLabel3243(t *testing.T) {
	// 1) 唯一基名：org_name 优先（PC 主文本同源）。
	base := wxIdentityLabelBase("海淀店", "卡丹萨乐器", "cadenza", "org-11111111")
	require.Equal(t, "海淀店", base, "基名必须取 IAM 组织名")
	t.Logf("LABEL_BASE=%s", base)

	// 2) 同一响应内两条同名 org_name（跨商户）→ 升级为「商户名 · 基名」。
	entries := []wxIdentityEntry{
		{Type: "org", OrgID: "org-aaaaaaaaaaaa", OrgName: "卡丹萨乐器", MerchantName: "cadenza", SiteName: "卡丹萨乐器"},
		{Type: "org", OrgID: "org-bbbbbbbbbbbb", OrgName: "卡丹萨乐器", MerchantName: "卡丹萨", SiteName: "卡丹萨乐器"},
	}
	disambiguateWxIdentityLabels(entries)
	require.Equal(t, "cadenza · 卡丹萨乐器", entries[0].Label, "LABEL_COLLIDE_A")
	require.Equal(t, "卡丹萨 · 卡丹萨乐器", entries[1].Label, "LABEL_COLLIDE_B")
	t.Logf("LABEL_COLLIDE_A=%s", entries[0].Label)
	t.Logf("LABEL_COLLIDE_B=%s", entries[1].Label)

	// 消歧结果与输入顺序无关（同一集合不同顺序 → 同一组 label）。
	reversed := []wxIdentityEntry{entries[1], entries[0]}
	disambiguateWxIdentityLabels(reversed)
	require.Equal(t, "卡丹萨 · 卡丹萨乐器", reversed[0].Label, "顺序无关：第二条仍为 B")
	require.Equal(t, "cadenza · 卡丹萨乐器", reversed[1].Label, "顺序无关：第一条仍为 A")

	unique := 1
	if entries[0].Label == entries[1].Label {
		unique = 0
	}
	require.Equal(t, 1, unique, "LABEL_UNIQUE：同响应内 label 必须互不相同")
	t.Logf("LABEL_UNIQUE=%d", unique)

	// 3) 全字段缺失 → org_id 前 8 位（不返回空串）。
	fallback := wxIdentityLabelBase("", "", "", "org12345abcdef")
	require.Equal(t, "org12345", fallback, "LABEL_FALLBACK")
	t.Logf("LABEL_FALLBACK=%s", fallback)
}

// TestWxIdentityOrder3243 覆盖 D2：员工 0 → 维修师 1 → 顾客 2；组内 label 字节序；
// 排序幂等（同一输入两次结果一致）。
func TestWxIdentityOrder3243(t *testing.T) {
	build := func() []wxIdentityEntry {
		return []wxIdentityEntry{
			// 故意打乱输入顺序。
			{Type: "org", OrgID: "merchant-org-1", OrgName: "卡丹萨", Role: "repair_technician"},
			{Type: "org", OrgID: "site-org-2", OrgName: "西铁营", Role: "site_member"},
			{Type: "customer", Label: "顾客"},
			{Type: "org", OrgID: "tech-org-1", OrgName: "维修部", Role: "repair_technician"},
			{Type: "org", OrgID: "site-org-1", OrgName: "海淀店", Role: "ADMIN"},
		}
	}
	rendered := func(entries []wxIdentityEntry) (string, []int) {
		disambiguateWxIdentityLabels(entries)
		sortWxIdentityContexts(entries)
		ranks := make([]int, 0, len(entries))
		labels := make([]string, 0, len(entries))
		for _, e := range entries {
			ranks = append(ranks, wxIdentityRank(e.Type, e.Role, e.FunctionalRoles))
			labels = append(labels, e.Label)
		}
		return strings.Join(labels, "|"), ranks
	}
	joinRanks := func(ranks []int) string {
		parts := make([]string, 0, len(ranks))
		for _, r := range ranks {
			parts = append(parts, string(rune('0'+r)))
		}
		return strings.Join(parts, ",")
	}

	labels, ranks := rendered(build())
	orderRanks := joinRanks(ranks)
	require.Equal(t, "0,0,1,1,2", orderRanks, "ORDER_RANKS")
	t.Logf("ORDER_RANKS=%s", orderRanks)

	customerLast := 0
	if ranks[len(ranks)-1] == 2 {
		customerLast = 1
	}
	require.Equal(t, 1, customerLast, "CUSTOMER_LAST")
	t.Logf("CUSTOMER_LAST=%d", customerLast)

	// 维修师排在所有员工之后（第一个 rank=1 的位置 > 最后一个 rank=0 的位置）。
	lastStaff, firstTech := -1, -1
	for i, r := range ranks {
		if r == 0 {
			lastStaff = i
		}
		if r == 1 && firstTech < 0 {
			firstTech = i
		}
	}
	techAfterStaff := 0
	if firstTech > lastStaff && firstTech >= 0 {
		techAfterStaff = 1
	}
	require.Equal(t, 1, techAfterStaff, "TECH_AFTER_STAFF")
	t.Logf("TECH_AFTER_STAFF=%d", techAfterStaff)

	// 幂等：同一输入再次排序不得改变 label 序列。
	again := build()
	disambiguateWxIdentityLabels(again)
	sortWxIdentityContexts(again)
	sortWxIdentityContexts(again)
	idempotent := 1
	rebuilt := make([]string, 0, len(again))
	for _, e := range again {
		rebuilt = append(rebuilt, e.Label)
	}
	if strings.Join(rebuilt, "|") != labels {
		idempotent = 0
	}
	require.Equal(t, 1, idempotent, "ORDER_IDEMPOTENT")
	t.Logf("ORDER_IDEMPOTENT=%d", idempotent)

	// 负例语义：维修师不得被并进员工组（rank 1 必须存在且排在 rank 0 之后）。
	require.NotEqual(t, 0, ranks[firstTech], "维修师 rank 必须为 1")
}

// TestWxAccountsIdentityPayload3243 覆盖 R3：端点响应顺序 = 员工 → 维修师 → 顾客，
// label 基名来自 IAM org_name（冲突才加商户前缀），展示字段全部保留。
func TestWxAccountsIdentityPayload3243(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantCadenza, tenantKadansa := uuid.NewString(), uuid.NewString()
	orgHaidianCadenza := uuid.NewString() // 同名 org_name「卡丹萨乐器」，商户 cadenza
	orgHaidianKadansa := uuid.NewString() // 同名 org_name「卡丹萨乐器」，商户 卡丹萨（技师上下文）
	orgXitieying := uuid.NewString()      // org_name「海淀店」，无冲突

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
		{ID: uuid.NewString(), TenantID: tenantCadenza, OrgID: orgHaidianCadenza, Name: "卡丹萨乐器", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantKadansa, OrgID: orgHaidianKadansa, Name: "卡丹萨乐器", Status: "active"},
		{ID: uuid.NewString(), TenantID: tenantCadenza, OrgID: orgXitieying, Name: "海淀店", Status: "active"},
	} {
		require.NoError(t, db.Create(&s).Error)
	}

	accounts := []map[string]interface{}{
		{
			"user_id": uuid.NewString(), "name": "员工小王", "nickname": "小王", "role": "STAFF",
			"org_id": orgHaidianCadenza, "tenant_id": tenantCadenza,
			"contexts": []map[string]interface{}{
				// 输入顺序故意不是期望顺序（顾客在前）。
				{"type": "customer", "label": "顾客"},
				{"type": "org", "org_id": orgHaidianKadansa, "org_name": "卡丹萨乐器", "role": "repair_technician", "functional_roles": []string{}},
				{"type": "org", "org_id": orgXitieying, "org_name": "海淀店", "role": "site_member", "functional_roles": []string{"site_member"}},
				{"type": "org", "org_id": orgHaidianCadenza, "org_name": "卡丹萨乐器", "role": "site_admin", "functional_roles": []string{"site_admin"}},
			},
		},
	}

	srv := newWxAccountsMockServer(t, accounts)
	defer srv.Close()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })

	router := gin.New()
	router.GET("/api/auth/wx-accounts", NewAuthHandler(db).WxAccounts)

	req := httptest.NewRequest(http.MethodGet, "/api/auth/wx-accounts?code=identity-3243", nil)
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
	require.Len(t, resp.Data.Accounts, 1)

	contexts, ok := resp.Data.Accounts[0]["contexts"].([]interface{})
	require.True(t, ok, "contexts 必须是数组: %v", resp.Data.Accounts[0]["contexts"])
	require.Len(t, contexts, 4)
	t.Logf("CONTEXT_COUNT=%d", len(contexts))

	ranks := make([]string, 0, len(contexts))
	labelFromOrgName := 1
	fieldsKept := 1
	for _, raw := range contexts {
		item := raw.(map[string]interface{})
		ctxType, _ := item["type"].(string)
		role, _ := item["role"].(string)
		functionalRoles := make([]string, 0)
		if list, ok := item["functional_roles"].([]interface{}); ok {
			for _, v := range list {
				if s, ok := v.(string); ok {
					functionalRoles = append(functionalRoles, s)
				}
			}
		}
		ranks = append(ranks, string(rune('0'+wxIdentityRank(ctxType, role, functionalRoles))))

		label, _ := item["label"].(string)
		orgName, _ := item["org_name"].(string)
		if ctxType != "customer" && orgName != "" && label != orgName && !strings.Contains(label, orgName) {
			labelFromOrgName = 0
		}
		if ctxType != "customer" {
			for _, key := range []string{"org_name", "merchant_name", "site_name"} {
				if _, exists := item[key]; !exists {
					fieldsKept = 0
				}
			}
		}
	}
	require.Equal(t, "0,0,1,2", strings.Join(ranks, ","), "CONTEXT_RANKS")
	require.Equal(t, 1, labelFromOrgName, "LABEL_FROM_ORG_NAME：label 基名必须来自 IAM org_name")
	require.Equal(t, 1, fieldsKept, "FIELDS_KEPT：org_name/merchant_name/site_name 必须保留")
	t.Logf("CONTEXT_RANKS=%s", strings.Join(ranks, ","))
	t.Logf("LABEL_FROM_ORG_NAME=%d", labelFromOrgName)
	t.Logf("FIELDS_KEPT=%d", fieldsKept)

	// 顾客恒为最后一条。
	last := contexts[len(contexts)-1].(map[string]interface{})
	require.Equal(t, "customer", last["type"], "顾客身份必须排在最后")
}
