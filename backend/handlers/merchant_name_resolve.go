package handlers

import (
	"strings"

	"tuneloop-backend/models"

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

// merchantRow 是商户解析结果（`merchants.id` + 组织锚 + 展示名），
// 供 #3087 的分组合并（组键 = id）与 #3088 的 sibling 选择共用。
type merchantRow struct {
	ID    string
	OrgID string
	Name  string
}

// uniqueMerchantRow 与 uniqueMerchantName 同源同序，只是同时取 id/org_id。
//
// 0 行 / ≥2 行 / 名称为空一律 fail-closed（#2248/#2338 歧义纪律）：绝不返回
// 「任意一行」，否则重名或共享租户的两个不同商户会被并成一条。
// 必须沿用 `Table("merchants")`（带 schema 会被 addTenantScope 吞成 0 行）。
func uniqueMerchantRow(db *gorm.DB, clause, value string) (merchantRow, bool) {
	if value == "" {
		return merchantRow{}, false
	}
	var rows []merchantRow
	if err := db.Table("merchants").Select("id", "org_id", "name").
		Where(clause, value).Limit(2).Scan(&rows).Error; err != nil {
		return merchantRow{}, false
	}
	if len(rows) != 1 || strings.TrimSpace(rows[0].Name) == "" || rows[0].ID == "" {
		return merchantRow{}, false
	}
	return rows[0], true
}

// merchantForSite 是「网点 → 商户行」解析的唯一实现（org_id 锚优先，再退回唯一命中的 tenant_id）。
//
// 顺序与 resolveMerchantNameForSite（#2222 D2）历史语义一致：
//  1. `merchants.org_id = sites.tenant_id`（实测主形态：卡丹萨 site tenant = cadenza org）；
//  2. `merchants.tenant_id = sites.tenant_id`（共享平台租户，必须唯一命中）；
//  3. `merchants.org_id = sites.org_id`（网点组织直接是商户组织）。
func merchantForSite(db *gorm.DB, siteOrgID, siteTenantID string) (merchantRow, bool) {
	if row, ok := uniqueMerchantRow(db, "org_id = ?", siteTenantID); ok {
		return row, true
	}
	if row, ok := uniqueMerchantRow(db, "tenant_id = ?", siteTenantID); ok {
		return row, true
	}
	return uniqueMerchantRow(db, "org_id = ?", siteOrgID)
}

// merchantForOrgAnchor 是「商户级邀请（site_id 为 NULL）→ 商户行」解析：
// 只按邀请自身的 `org_id` 锚查，不做 tenant_id 回退（回退会跨商户误合并）。
func merchantForOrgAnchor(db *gorm.DB, orgID string) (merchantRow, bool) {
	return uniqueMerchantRow(db, "org_id = ?", orgID)
}

// ResolveMerchantForInvite 是邀请 → 商户行（id + 组织锚）的唯一导出入口（#3087/#3088）。
//
// siteID 非空 → 查 `sites` 取 org_id/tenant_id 后走 merchantForSite；
// 否则走 merchantForOrgAnchor。解析失败（0 行 / ≥2 行 / 名为空 / 网点悬空）返回两个空串，
// 调用方据此回落 `group_key = "invite:<id>"` 且不参与合并。
func ResolveMerchantForInvite(db *gorm.DB, orgID string, siteID *string) (merchantID, merchantOrgID string) {
	if siteID != nil && strings.TrimSpace(*siteID) != "" {
		var site models.Site
		if err := db.Select("org_id", "tenant_id").First(&site, "id = ?", *siteID).Error; err != nil {
			return "", ""
		}
		if row, ok := merchantForSite(db, site.OrgID, site.TenantID); ok {
			return row.ID, row.OrgID
		}
		return "", ""
	}
	if row, ok := merchantForOrgAnchor(db, orgID); ok {
		return row.ID, row.OrgID
	}
	return "", ""
}

// IsSubordinateMerchantInvite 判定「从属邀请」——Owner D1 只覆盖商户级 `merchant_member`
// （`kind==""` 时按 role 等价识别）。`merchant_staff` / `repair_technician` / `platform_staff`
// 承载各自不同的角色授予，不得一并抑制（#3087 D2）。#3088 的 sibling 选择复用本谓词。
func IsSubordinateMerchantInvite(kind, role string) bool {
	k := strings.ToLower(strings.TrimSpace(kind))
	r := strings.ToLower(strings.TrimSpace(role))
	if k == "merchant_member" {
		return true
	}
	if k == "" {
		switch r {
		case "", "member", "merchant_member":
			return true
		}
	}
	return false
}
