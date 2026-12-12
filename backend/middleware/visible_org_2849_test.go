package middleware

// #2849 R7：商户级技师的可见范围（D6 锁定 business_role 不动，只扩可见组织）。
//
// 判定要求（Accepted Plan §3/§5）：
//   - 商户级技师（fn 含 repair_technician、tid==oid==商户根）→ 商户根 + 商户子树网点；
//     #3257 D-12：判定改看功能角色；关系角色已是 STAFF（原位补 fn，token 不变）。
//   - 存量网点技师（tid=商户、oid=网点）→ 保持 [oid]（不扩面）；
//   - 网点员工 → [oid]；商户管理员 → 子树（回归不变）；顾客（空 oid）→ nil；
//   - GetBusinessRole 不得被顺手改成新角色值（TECH_BUSINESS_ROLE=site_member）。
//
// 组织树由脚本内 httptest IAM 提供并注入真实 *services.IAMClient：
// 用 nil 客户端会走 getOrgDescendants 的降级路径（只返回 [orgID]），用例恒真。
//
// 机器可判定 token（scripts/verify-2849.sh r7 逐行过滤成 artifact）：
//
//	VIS_MERCHANT_TECH_ORGS=4
//	VIS_MERCHANT_TECH_CROSS_MERCHANT=0
//	VIS_SITE_TECH_ORGS=1
//	VIS_SITE_STAFF_ORGS=1
//	VIS_MERCHANT_ADMIN_ORGS=4
//	VIS_CUSTOMER_ORGS=0
//	TECH_BUSINESS_ROLE=site_member
//	VIS_MISMATCH=0

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/services"
)

const (
	// 商户根 M 及其子树：S1、S2（直属网点）、S3（S1 的下级）。
	visMerchantOrg2849 = "28490000-0000-4000-8000-000000000001"
	visSite1Org2849    = "28490000-0000-4000-8000-000000000002"
	visSite2Org2849    = "28490000-0000-4000-8000-000000000003"
	visSite3Org2849    = "28490000-0000-4000-8000-000000000004"
	// 他商户 O 及其网点 OS：任何情况下都不得进入可见集。
	visOtherMerchantOrg2849 = "28490000-0000-4000-8000-000000000009"
	visOtherSiteOrg2849     = "28490000-0000-4000-8000-00000000000a"
)

func newVisibleOrgIAM2849(t *testing.T) *services.IAMClient {
	t.Helper()
	orgs := []map[string]interface{}{
		{"id": visMerchantOrg2849, "name": "卡丹萨", "parent_id": nil, "is_primary": false},
		{"id": visSite1Org2849, "name": "卡丹萨西铁营", "parent_id": visMerchantOrg2849},
		{"id": visSite2Org2849, "name": "卡丹萨东铁营", "parent_id": visMerchantOrg2849},
		{"id": visSite3Org2849, "name": "卡丹萨西铁营分点", "parent_id": visSite1Org2849},
		{"id": visOtherMerchantOrg2849, "name": "他商户", "parent_id": nil},
		{"id": visOtherSiteOrg2849, "name": "他商户网点", "parent_id": visOtherMerchantOrg2849},
	}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/api/v1/auth/token":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": "svc-token-2849", "expires_in": 3600})
		case "/api/v1/namespaces/", "/api/v1/namespaces/ns-2849":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-2849"})
		case "/api/v1/organizations":
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"organizations": orgs, "total": len(orgs), "page": 1, "page_size": 1000,
			})
		default:
			w.WriteHeader(http.StatusNotFound)
			_, _ = w.Write([]byte(`{"error":"unexpected path"}`))
		}
	}))
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return services.NewIAMClientWithCredentials("ns-2849", "secret-2849")
}

type visibleOrgCase2849 struct {
	name      string
	tenant    string
	org       string
	role      string
	funcRoles []string
	wantN     int
	wantOID   bool // true = 期望集合包含 oid 本身
}

func ctxVisible2849(c visibleOrgCase2849, client *services.IAMClient) context.Context {
	ctx := context.Background()
	ctx = context.WithValue(ctx, ContextKeyTenantID, c.tenant)
	ctx = context.WithValue(ctx, ContextKeyOrgID, c.org)
	ctx = context.WithValue(ctx, ContextKeyRole, c.role)
	ctx = context.WithValue(ctx, ContextKeyFunctionalRoles, c.funcRoles)
	return context.WithValue(ctx, ContextKeyIAMClient, client)
}

func orgSet2849(ids []string) map[string]bool {
	out := make(map[string]bool, len(ids))
	for _, id := range ids {
		out[id] = true
	}
	return out
}

func TestVisibleOrgIDs2849(t *testing.T) {
	client := newVisibleOrgIAM2849(t)

	cases := []visibleOrgCase2849{
		{name: "MERCHANT_TECH", tenant: visMerchantOrg2849, org: visMerchantOrg2849, role: "repair_technician", funcRoles: []string{"repair_technician"}, wantN: 4, wantOID: true},
		{name: "SITE_TECH", tenant: visMerchantOrg2849, org: visSite1Org2849, role: "repair_technician", wantN: 1, wantOID: true},
		{name: "SITE_STAFF", tenant: visMerchantOrg2849, org: visSite1Org2849, role: "STAFF", wantN: 1, wantOID: true},
		{name: "MERCHANT_ADMIN", tenant: visMerchantOrg2849, org: visMerchantOrg2849, role: "ADMIN", wantN: 4, wantOID: true},
		{name: "CUSTOMER", tenant: visMerchantOrg2849, org: "", role: "USER", wantN: 0},
	}

	mismatch := 0
	merchantTech := map[string]bool{}
	for _, c := range cases {
		ids, err := GetVisibleOrgIDs(ctxVisible2849(c, client))
		require.NoError(t, err, "%s: GetVisibleOrgIDs must not fail", c.name)
		set := orgSet2849(ids)
		ok := len(ids) == c.wantN
		if c.wantOID && !set[c.org] {
			ok = false
		}
		if !ok {
			mismatch++
			t.Errorf("%s: got %v (n=%d), want n=%d oid=%v", c.name, ids, len(ids), c.wantN, c.wantOID)
		}
		if c.name == "MERCHANT_TECH" {
			merchantTech = set
			fmt.Printf("VIS_MERCHANT_TECH_ORGS=%d\n", len(ids))
		}
		if c.name == "SITE_TECH" {
			fmt.Printf("VIS_SITE_TECH_ORGS=%d\n", len(ids))
		}
		if c.name == "SITE_STAFF" {
			fmt.Printf("VIS_SITE_STAFF_ORGS=%d\n", len(ids))
		}
		if c.name == "MERCHANT_ADMIN" {
			fmt.Printf("VIS_MERCHANT_ADMIN_ORGS=%d\n", len(ids))
		}
		if c.name == "CUSTOMER" {
			fmt.Printf("VIS_CUSTOMER_ORGS=%d\n", len(ids))
		}
	}

	cross := 0
	for _, other := range []string{visOtherMerchantOrg2849, visOtherSiteOrg2849} {
		if merchantTech[other] {
			cross++
		}
	}
	// 商户子树网点必须在内（不只看数量）。
	for _, want := range []string{visMerchantOrg2849, visSite1Org2849, visSite2Org2849, visSite3Org2849} {
		if !merchantTech[want] {
			t.Errorf("MERCHANT_TECH: missing descendant %s in %v", want, merchantTech)
			mismatch++
		}
	}
	if cross != 0 {
		mismatch++
	}
	fmt.Printf("VIS_MERCHANT_TECH_CROSS_MERCHANT=%d\n", cross)

	// D6：business_role 不得被改成新角色值。
	techRole := GetBusinessRole(ctxVisible2849(cases[0], client))
	fmt.Printf("TECH_BUSINESS_ROLE=%s\n", techRole)
	if techRole != BusinessRoleSiteMember {
		mismatch++
		t.Errorf("merchant technician business_role = %q, want %q (D6)", techRole, BusinessRoleSiteMember)
	}

	fmt.Printf("VIS_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("visible-org matrix mismatch=%d", mismatch)
	}
}
