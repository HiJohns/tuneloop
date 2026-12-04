package middleware

// #2964: IsStaffContext mirrors the mobile client's isStaffRole()
// (frontend-mobile/src/utils/role.js). Table-driven so a口径 drift fails loudly:
// staff = non-customer role (not ""/USER/GUEST) OR oid/tid present.

import (
	"context"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestIsStaffContext2964(t *testing.T) {
	cases := []struct {
		name string
		role string
		oid  string
		tid  string
		want bool
	}{
		{"STAFF+org", "STAFF", "org-1", "tenant-1", true},
		{"USER_no_org", "USER", "", "", false},
		{"USER_with_oid_tid", "USER", "org-1", "tenant-1", true}, // 遗留 token：授权门控仍算员工
		{"empty_role_with_tid", "", "", "tenant-1", true},
		{"GUEST_no_org", "GUEST", "", "", false},
		{"all_empty", "", "", "", false},
	}

	mismatch := 0
	for _, tc := range cases {
		ctx := context.Background()
		ctx = context.WithValue(ctx, ContextKeyRole, tc.role)
		ctx = context.WithValue(ctx, ContextKeyOrgID, tc.oid)
		ctx = context.WithValue(ctx, ContextKeyTenantID, tc.tid)

		got := IsStaffContext(ctx)
		t.Logf("CASE=%s ROLE=%q OID=%q TID=%q GOT=%v WANT=%v", tc.name, tc.role, tc.oid, tc.tid, got, tc.want)
		if got != tc.want {
			mismatch++
		}
		require.Equal(t, tc.want, got, "case %s", tc.name)
	}

	t.Logf("STAFF_CONTEXT_CASES=%d", len(cases))
	t.Logf("STAFF_CONTEXT_MISMATCH=%d", mismatch)

	// 数据面口径不受影响：#2681/#2687 的 GetBusinessRole 仍把 USER 视为顾客。
	userCtx := context.Background()
	userCtx = context.WithValue(userCtx, ContextKeyRole, "USER")
	userCtx = context.WithValue(userCtx, ContextKeyOrgID, "org-1")
	userCtx = context.WithValue(userCtx, ContextKeyTenantID, "tenant-1")
	t.Logf("GET_BUSINESS_ROLE_USER=%s", GetBusinessRole(userCtx))
	require.Equal(t, BusinessRoleCustomer, GetBusinessRole(userCtx),
		"GetBusinessRole must stay unchanged (data-plane口径)")
	t.Logf("R2964_MIDDLEWARE_OK")
}
