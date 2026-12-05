package handlers

import (
	"context"
	"net/http"

	"tuneloop-backend/middleware"

	"github.com/gin-gonic/gin"
)

// #2934：网点管理员（site_admin）「只能申请加入、不能直接建号/直发邀请」的角色门控。
//
// 背景（Owner 在 #2810 复测中裁定）：
//   - 网点管理员不能直接创建员工/账户，只能提交「加入申请」，由商户管理员审批后
//     发出邀请（O-06「邀请一律由商户管理员发出」）；
//   - 商户管理员保留「直接创建员工」（商户直属员工 + 网点成员）。
//
// 缺陷面：路由层 `RequireRole("ADMIN", ...)` 对 site_admin **放行**（IAM 关系角色
// 同为 ADMIN），sys_perm bit17 也同时授予了网点管理员，因此「能进路由」≠「业务角色
// 允许」。收口点必须在 handler 内按 business_role 判定，且**早于任何 IAM 调用**：
// 一旦先建号再拒绝，就会留下 active 孤儿并占用手机号/邮箱。
//
// 判据唯一（Decision Lock D4）：`middleware.GetBusinessRole(ctx) == BusinessRoleSiteAdmin`。
// 不新增 sys_perm 位、不改 IAM；`merchant_admin` / `system_admin` / `platform_staff`
// 以及未知角色一律放行（后端既有守卫继续兜底越界）。

// siteAdminDirectCreateDenialMessage 是面向用户的固定中文文案，与
// docs/spec/ui/ui.md §3.31 的 403 文案逐字一致。
const siteAdminDirectCreateDenialMessage = "仅商户管理员可创建/邀请，请提交申请"

// siteAdminDirectCreateDenied 判定调用方是否为「只能申请、不能直建」的网点管理员。
func siteAdminDirectCreateDenied(ctx context.Context) bool {
	return middleware.GetBusinessRole(ctx) == middleware.BusinessRoleSiteAdmin
}

// respondSiteAdminDirectCreateDenied 输出 403 / 40301 + 固定中文。
//
// `need_apply` 与网点成员 P3 路径（#2114，40311）保持一致的语义提示，前端可据此
// 直接引导「申请加入」，但错误码仍是 40301（角色禁止），不与「需申请」混用。
func respondSiteAdminDirectCreateDenied(c *gin.Context) {
	c.JSON(http.StatusForbidden, gin.H{
		"code":    40301,
		"message": siteAdminDirectCreateDenialMessage,
		"data":    gin.H{"need_apply": true},
	})
}
