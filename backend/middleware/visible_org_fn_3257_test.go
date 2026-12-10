package middleware

// #3257 R8（D-12）：迁移后形态 — 关系角色 `STAFF` + fn 含 `repair_technician` 的
// 商户级技师，可见范围必须仍是商户子树（4 个组织），且 business_role 不被改写。
//
// 与 `visible_org_2849_test.go`（role=repair_technician + fn）互补：本文件用**目标态**
// JWT（STAFF）证明谓词已改看功能角色；迁移前形态只在 R8 负例里作为对照。
//
// 机器可判定 token（scripts/verify-3257.sh r8）：
//
//	FN_VIS_MERCHANT_TECH_ORGS=4
//	FN_VIS_CROSS_MERCHANT=0
//	FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER=1
//	FN_VIS_MISMATCH=0

import (
	"context"
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"

	"tuneloop-backend/services"
)

func ctxFn3257(tenant, org, role string, funcRoles []string, client *services.IAMClient) context.Context {
	ctx := context.Background()
	ctx = context.WithValue(ctx, ContextKeyTenantID, tenant)
	ctx = context.WithValue(ctx, ContextKeyOrgID, org)
	ctx = context.WithValue(ctx, ContextKeyRole, role)
	ctx = context.WithValue(ctx, ContextKeyFunctionalRoles, funcRoles)
	return context.WithValue(ctx, ContextKeyIAMClient, client)
}

func TestVisibleOrgIDsTechnicianFn3257(t *testing.T) {
	client := newVisibleOrgIAM2849(t)

	// 目标态：关系角色 STAFF（迁移后）+ fn 技师 + oid==tid==商户根。
	ctx := ctxFn3257(visMerchantOrg2849, visMerchantOrg2849, "STAFF", []string{"repair_technician"}, client)
	ids, err := GetVisibleOrgIDs(ctx)
	require.NoError(t, err)
	set := orgSet2849(ids)

	mismatch := 0
	if len(ids) != 4 {
		mismatch++
		t.Errorf("post-migration merchant technician visible orgs = %d (%v), want 4", len(ids), ids)
	}
	for _, want := range []string{visMerchantOrg2849, visSite1Org2849, visSite2Org2849, visSite3Org2849} {
		if !set[want] {
			mismatch++
			t.Errorf("missing descendant %s in %v", want, set)
		}
	}
	cross := 0
	for _, other := range []string{visOtherMerchantOrg2849, visOtherSiteOrg2849} {
		if set[other] {
			cross++
		}
	}
	if cross != 0 {
		mismatch++
		t.Errorf("cross-merchant org leaked into visible set: %v", set)
	}

	businessRole := GetBusinessRole(ctx)
	businessOK := 0
	if businessRole == BusinessRoleSiteMember {
		businessOK = 1
	} else {
		mismatch++
		t.Errorf("business_role = %q, want %q (#2849 D6)", businessRole, BusinessRoleSiteMember)
	}

	// 负例：关系角色 STAFF 但**无** fn → 不是技师（保持 [oid]，不扩面）。
	plain, err := GetVisibleOrgIDs(ctxFn3257(visMerchantOrg2849, visMerchantOrg2849, "STAFF", nil, client))
	require.NoError(t, err)
	if len(plain) != 1 {
		mismatch++
		t.Errorf("STAFF without fn visible orgs = %v, want [oid] only", plain)
	}

	fmt.Printf("FN_VIS_MERCHANT_TECH_ORGS=%d\n", len(ids))
	fmt.Printf("FN_VIS_CROSS_MERCHANT=%d\n", cross)
	fmt.Printf("FN_VIS_BUSINESS_ROLE_IS_SITE_MEMBER=%d\n", businessOK)
	fmt.Printf("FN_VIS_MISMATCH=%d\n", mismatch)
	if mismatch != 0 {
		t.Fatalf("post-migration visible-org mismatch=%d", mismatch)
	}
}
