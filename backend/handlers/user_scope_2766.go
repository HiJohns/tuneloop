package handlers

import (
	"context"
	"slices"

	"tuneloop-backend/middleware"
)

// #2766：创建员工时的「绑定目标组织」可见范围前置校验。
//
// 缺陷链（预生产 1.0.108）：网点管理员（site_admin）的 JWT oid = 网点组织，
// 前端固定提交 user_type=merchant_direct → handler 把 orgID 定为商户根组织；
// IAM 对 ADMIN 的可见范围只含 oid + 子孙（不含父组织），`BindUser` 因此返回
// 404 organization not found，handler 映射成 500，回滚 purge 又被 IAM 拒绝
// （仅 namespace admin 可 purge 他人）→ 每次失败留下一个 active 孤儿账号。
//
// 判据唯一：targetOrg ∈ middleware.GetVisibleOrgIDs(ctx)。该集合与 IAM
// `BindUser` 的可见性过滤同源，因此「前置放行」与「绑定成功」不会分叉；
// 这里刻意不做 `business_role × user_type` 白名单（Decision Lock D1）——
// 商户管理员为子网点创建 site_staff（targetOrg 为子孙 org）必须仍然放行。
//
// 返回空串表示放行；非空为面向用户的中文原因（不得含英文 IAM 原文）。
func createUserScopeViolation(ctx context.Context, userType, targetOrg string) string {
	// 无绑定目标（如 merchantOrg 解析为空的历史路径）：交给后续既有校验，
	// 前置校验不制造新的失败面。
	if targetOrg == "" {
		return ""
	}

	visible, err := middleware.GetVisibleOrgIDs(ctx)
	if err != nil {
		// 与 user_settlement.go 同口径：解析失败保守降级为操作者自身组织。
		visible = []string{middleware.GetOrgID(ctx)}
	} else if len(visible) == 0 {
		// nil = 平台级 / 系统管理员（不受组织范围限制）。
		return ""
	}

	if slices.Contains(visible, targetOrg) {
		return ""
	}

	switch userType {
	case "merchant_direct":
		return "当前账号无权创建商户直属员工，请由商户管理员创建"
	case "repair_technician":
		return "当前账号无权创建维修师傅，请由商户管理员创建"
	default:
		return "当前账号无权在该网点创建员工，请确认归属网点在您的管理范围内"
	}
}
