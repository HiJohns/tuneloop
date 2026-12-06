package testutil

// #3126: 下单域顾客身份夹具守卫。
//
// 背景：#2964 的门控 middleware.IsStaffContext 把「非 USER/GUEST 角色」或
// 「oid/tid 非空」判为员工。顾客域下单用例若给顾客 actor 注入 tenant/org
// （历史夹具做法），门控恒为真 → 全部返回 403/40312。
//
// 本用例把三条身份语义钉死（不连库）：
//   1. MakeOrderingCustomer（生产顾客形态：role=USER，无 tid/oid）不是员工；
//   2. MakeSiteMember（员工）仍是员工——门控没有被放松；
//   3. MakeCustomer（带 tenant_id 的读接口夹具）会被判成员工——误用到下单域的
//      后果被固定住，防复发。

import (
	"context"
	"testing"

	"tuneloop-backend/middleware"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

func TestCustomerIdentityFixtures3126(t *testing.T) {
	tenancy := uuid.New().String()
	org := uuid.New().String()
	userID := uuid.New().String()

	// 1) 下单域顾客 → 不是员工（否则 #2964 门控会把下单用例全部拒绝）。
	customerCtx := MakeOrderingCustomer(userID).InjectContext(context.Background())
	require.False(t, middleware.IsStaffContext(customerCtx),
		"MakeOrderingCustomer must mirror the production customer JWT (role=USER, no tid/oid)")
	t.Logf("GUARD_NOT_STAFF=1")

	// 2) 员工 → 仍是员工（门控保持，不得为转绿而放松）。
	staffCtx := MakeSiteMember(tenancy, org, userID).InjectContext(context.Background())
	require.True(t, middleware.IsStaffContext(staffCtx),
		"staff identity must still trip the customer-domain gate")
	t.Logf("GUARD_STAFF_TRUE=1")

	// 3) 陷阱：读接口夹具 MakeCustomer 带 tenant_id → 判为员工。
	legacyCtx := MakeCustomer(tenancy, userID).InjectContext(context.Background())
	require.True(t, middleware.IsStaffContext(legacyCtx),
		"MakeCustomer carries tenant_id and must not be used for order-creation fixtures")
	t.Logf("GUARD_LEGACY_TRAP=1")
}
