package handlers

import (
	"gorm.io/gorm"
)

// #2734：商户展示名（merchants.name）的**唯一**解析实现（展示用，非授权）。
//
// 数据形态（预生产/生产只读实测，见 Issue 背景事实 2/3/4）：
//   - `merchants.tenant_id` 是**平台级 IAM 租户**，可被多个商户共享；
//   - 本地业务租户维度是 `merchants.org_id`（商户组织锚）；
//   - `sites.tenant_id` = 商户 org，`sites.org_id` = 网点组织。
//
// 因此先用调用方给的锚集合匹配 `merchants.org_id`（每个锚都可能直接命中商户组织），
// 再退回唯一命中的 `merchants.tenant_id`。0 行 = 未知、≥2 行 = 歧义（共享租户），
// 两种情况一律返回 ""：绝不返回「任意一个商户名」（#2248/#2338 歧义纪律）。
func resolveMerchantNameByScope(db *gorm.DB, scopes ...string) string {
	for _, scope := range scopes {
		if name := uniqueMerchantName(db, "org_id = ?", scope); name != "" {
			return name
		}
	}
	for _, scope := range scopes {
		if name := uniqueMerchantName(db, "tenant_id = ?", scope); name != "" {
			return name
		}
	}
	return ""
}

// uniqueMerchantName 是唯一查询点：命中恰好 1 行才返回商户名。
//
// 使用 `Table("merchants")`（不带 Model schema）——带 schema 时 GORM 的
// addTenantScope 会再按请求租户过滤 merchants.tenant_id，把 org 锚查询吞成 0 行。
func uniqueMerchantName(db *gorm.DB, clause, value string) string {
	if value == "" {
		return ""
	}
	var names []string
	if err := db.Table("merchants").Where(clause, value).Limit(2).Pluck("name", &names).Error; err != nil {
		return ""
	}
	if len(names) != 1 {
		return ""
	}
	return names[0]
}
