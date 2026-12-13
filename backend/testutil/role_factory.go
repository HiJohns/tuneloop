package testutil

import (
	"context"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
)

type TestActor struct {
	TenantID string
	UserID   string
	OrgID    string
	SiteID   string
	Role     string
	SysPerm  int64
	CusPerm  int64
	// FunctionalRoles 对应用户 JWT 的 `fn_roles` claim（生产中间件写入
	// ContextKeyFunctionalRoles，见 middleware/iam.go）。#3257 D-12：技师能力只由
	// 功能角色承载，因此夹具必须能表达「关系角色 STAFF + fn repair_technician」。
	FunctionalRoles []string
}

// MakeCustomer is the fixture for customer-domain READ endpoints (order detail,
// eligibility lookup, ...). TenantID 非空 ⇒ middleware.IsStaffContext == true
// (#2964)，**不得用于 CreateOrder / BatchCreateOrder 夹具**——下单域必须用
// MakeOrderingCustomer，否则门控恒为真、用例恒返回 403/40312（#3126）。
func MakeCustomer(tenantID, userID string) TestActor {
	return TestActor{
		TenantID: tenantID,
		UserID:   userID,
		OrgID:    "",
		Role:     "USER",
	}
}

// MakeOrderingCustomer is the production customer identity for order creation
// (#3126): role=USER with NO tenant/org binding — AGENTS.md 「customer (USER) 的
// JWT oid/tid 为空」. The order's tenant/org is derived from the instrument by
// the handler (resolveOrderOrgID), so the fixture must not pre-fill them.
//
// middleware.IsStaffContext (#2964) treats a non-empty tid/oid as staff, so any
// order-creation fixture built with MakeCustomer/MakeSiteMember would trip the
// customer-domain gate before binding/IAM/persistence.
func MakeOrderingCustomer(userID string) TestActor {
	return TestActor{
		UserID: userID,
		Role:   "USER",
	}
}

func MakeSiteMember(tenantID, orgID, userID string) TestActor {
	return TestActor{
		TenantID: tenantID,
		UserID:   userID,
		OrgID:    orgID,
		Role:     "STAFF",
	}
}

func MakeSiteAdmin(tenantID, orgID, userID string) TestActor {
	return TestActor{
		TenantID: tenantID,
		UserID:   userID,
		OrgID:    orgID,
		Role:     "ADMIN",
		SysPerm:  -1,
		CusPerm:  -1,
	}
}

func MakeForwardingSiteMember(tenantID, orgID, userID string) TestActor {
	return TestActor{
		TenantID: tenantID,
		UserID:   userID,
		OrgID:    orgID,
		Role:     "STAFF",
	}
}

func (a TestActor) InjectContext(ctx context.Context) context.Context {
	// #2260 审计（Bug2）：生产中间件同时写 middleware 与 database 两套 key；
	// 测试上下文补齐 database 键，使 GORM 租户回调（addTenantScope）真实执行。
	ctx = database.SetTenantID(ctx, a.TenantID)
	ctx = database.SetOrgID(ctx, a.OrgID)
	ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, a.TenantID)
	ctx = context.WithValue(ctx, middleware.ContextKeyUserID, a.UserID)
	ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, a.OrgID)
	ctx = context.WithValue(ctx, middleware.ContextKeyRole, a.Role)
	// #3257 D-12：镜像生产 JWT 的 fn_roles claim（未设置时为 nil 切片，与
	// "无功能角色" 等价）。
	ctx = context.WithValue(ctx, middleware.ContextKeyFunctionalRoles, a.FunctionalRoles)
	ctx = context.WithValue(ctx, middleware.ContextKeyGid, a.TenantID)
	if a.SysPerm != 0 {
		ctx = context.WithValue(ctx, middleware.ContextKeySysPerm, a.SysPerm)
	}
	if a.CusPerm != 0 {
		ctx = context.WithValue(ctx, middleware.ContextKeyCusPerm, a.CusPerm)
	}
	return ctx
}
