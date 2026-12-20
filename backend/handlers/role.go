package handlers

import (
	"log"
	"net/http"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
)

// GetMyRoles returns the current user's site_members roles and site bindings.
// (#1884) `sites` powers site-scoped UI gating (e.g. acceptance panel only for
// the instrument's site staff). `roles` is preserved for backward compatibility.
func GetMyRoles(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)
	// #3656 Rev3：维修域当前组织上下文能力（PC/移动端共用唯一 payload）。
	repairAccess := repairAccessPayload(resolveRepairCallerScope(ctx, database.GetDB().WithContext(ctx)))

	// #2082: JWT 职能角色（fn_roles）并入角色并集——直属商户维修师傅（#1974 T1）
	// 没有 site_members 行，仅靠网点角色会让 roles 为空，前端师傅入口
	//（维修师工作台 / 租赁 Tab 互斥 #1884 / 维修流程门 #1883）被隐藏。
	// customer 为零权限顾客角色（B1），不属于员工角色集，排除。
	roles := []string{}
	for _, r := range middleware.GetFunctionalRoles(ctx) {
		if r == "customer" {
			continue
		}
		roles = append(roles, r)
	}

	// #3233 S1：读侧 tenant 作用域。成员关系读取必须限定在**本商户**：
	// 平台级角色沿用既有「无租户过滤」；其余角色按 JWT tid（= 商户 org）限定，
	// tid 为空时 fail-closed（roles 只保留 JWT fn 角色、sites 返回空数组），
	// 不得把跨商户身份当作自己的角色/网点。
	scopeTenant, platformWide := membershipScopeTenant(ctx)

	var localUser models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
			"roles": uniqueStrings(roles), "sites": []interface{}{}, "repair_access": repairAccess,
		}})
		return
	}

	// #2034: roles 为多重角色全集的并集（roles 列优先，回退主 role）
	var members []models.SiteMember
	if platformWide || scopeTenant != "" {
		// 以网点所属商户为准（sites.tenant_id = 商户 org）；子查询避免别名被
		// GORM 自动 tenant 作用域二次过滤。
		memberQuery := db.Where("user_id = ?", localUser.ID)
		if !platformWide {
			memberQuery = memberQuery.Where("site_id IN (SELECT id FROM sites WHERE tenant_id = ?)", scopeTenant)
		}
		if err := memberQuery.Find(&members).Error; err != nil {
			// 不静默吞错（仍返回 200，避免破坏前端站点门控）
			log.Printf("[GetMyRoles] load members failed user=%s: %v", localUser.ID, err)
		}
	}
	for _, m := range members {
		roles = append(roles, m.EffectiveRoles()...)
	}

	type siteRole struct {
		SiteID   string   `json:"site_id"`
		Role     string   `json:"role"`
		Roles    []string `gorm:"serializer:json" json:"roles"` // #2034 多重角色
		SiteType string   `json:"site_type"`                    // #1937: 中转工作台入口按站点类型判断（transit）
	}
	sites := []siteRole{}
	if platformWide || scopeTenant != "" {
		siteQuery := db.Table("site_members sm").
			Select("sm.site_id, sm.role, sm.roles, s.type AS site_type").
			Joins("LEFT JOIN sites s ON s.id = sm.site_id").
			Where("sm.user_id = ?", localUser.ID)
		if !platformWide {
			siteQuery = siteQuery.Where("COALESCE(s.tenant_id, sm.tenant_id) = ?", scopeTenant)
		}
		if err := siteQuery.Find(&sites).Error; err != nil {
			// 不静默吞错（仍返回 200，避免破坏前端站点门控）
			log.Printf("[GetMyRoles] load sites failed user=%s: %v", localUser.ID, err)
		}
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"roles": uniqueStrings(roles), "sites": sites, "repair_access": repairAccess,
	}})
}

func uniqueStrings(s []string) []string {
	seen := map[string]bool{}
	result := []string{}
	for _, v := range s {
		if !seen[v] {
			seen[v] = true
			result = append(result, v)
		}
	}
	return result
}
