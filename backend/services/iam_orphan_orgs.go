package services

// #2743：只读「IAM 孤儿组织」清单。
//
// 背景：删除网点曾因错误路径 + 静默吞错，在 IAM 留下无本地引用的孤儿组织
// （预生产可复现）。历史数据无法靠代码回填——任何 IAM 数据动作都必须由 Owner
// 授权后交运维执行（Decision Lock D6），所以本文件只提供**只读**判据与报告：
//
//	候选 = IAM 侧 is_active=true 且 is_primary=false 且 id 不在
//	       sites.org_id ∪ merchants.org_id
//
// 说明：
//   - `is_active=false` 的组织是先前 DELETE 的产物（上游 DELETE 是软停用，D1），
//     已经不可用，不属于「待清理孤儿」，必须排除；
//   - 命名空间主组织（is_primary=true）是根组织，永远不会因为某个网点被删而孤儿化；
//   - 本文件没有任何写路径，也不调用 Delete/Update 组织接口。

import (
	"fmt"
	"sort"

	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// IAMOrgRef 是 IAM 侧组织快照（只读清单的比较输入）。
type IAMOrgRef struct {
	ID        string
	Name      string
	IsActive  bool
	IsPrimary bool
}

// OrphanOrgRow 是一行孤儿组织（IAM 侧存在、本地无引用）。
type OrphanOrgRow struct {
	ID   string
	Name string
}

// ComputeOrphanOrgs 是本文件唯一的比较核心：由 RunIAMOrphanOrgReport 与单测共用，
// 禁止在 CLI/报表里另写一套过滤（否则两边判据必然分叉）。
//
// referenced 是本地引用集合（sites.org_id ∪ merchants.org_id）；空串忽略。
// 输出按 (name, id) 稳定排序，便于报告 diff 与断言。
func ComputeOrphanOrgs(referenced []string, iam []IAMOrgRef) []OrphanOrgRow {
	refSet := make(map[string]bool, len(referenced))
	for _, orgID := range referenced {
		if orgID != "" {
			refSet[orgID] = true
		}
	}

	rows := make([]OrphanOrgRow, 0, len(iam))
	for _, org := range iam {
		if org.ID == "" {
			continue
		}
		if !org.IsActive || org.IsPrimary {
			continue
		}
		if refSet[org.ID] {
			continue
		}
		rows = append(rows, OrphanOrgRow{ID: org.ID, Name: org.Name})
	}

	sort.SliceStable(rows, func(i, j int) bool {
		if rows[i].Name != rows[j].Name {
			return rows[i].Name < rows[j].Name
		}
		return rows[i].ID < rows[j].ID
	})
	return rows
}

// RunIAMOrphanOrgReport 打印 IAM 孤儿组织清单（只读，无任何写路径）。
//
// 输出格式与 `--site-name-drift` 同构：
//
//	ORPHAN_ORG: id=<id> name=<name>
//	ORPHAN_ORG: <count>
func RunIAMOrphanOrgReport(db *gorm.DB) error {
	if db == nil {
		return fmt.Errorf("iam orphan org report: database is nil")
	}

	// 本地引用集合：网点组织 + 商户组织。已关闭（status=closed）的网点仍算引用——
	// 它的组织是被本系统主动停用的，不是孤儿。
	var siteOrgIDs []string
	if err := db.Model(&models.Site{}).
		Where("org_id IS NOT NULL AND org_id::text <> ''").
		Pluck("org_id", &siteOrgIDs).Error; err != nil {
		return fmt.Errorf("iam orphan org report: load sites: %w", err)
	}

	var merchantOrgIDs []string
	if err := db.Model(&models.Merchant{}).
		Where("org_id IS NOT NULL AND org_id::text <> ''").
		Pluck("org_id", &merchantOrgIDs).Error; err != nil {
		return fmt.Errorf("iam orphan org report: load merchants: %w", err)
	}

	orgs, err := NewIAMClient().ListOrganizations()
	if err != nil {
		return fmt.Errorf("iam orphan org report: list IAM organizations: %w", err)
	}

	referenced := make([]string, 0, len(siteOrgIDs)+len(merchantOrgIDs))
	referenced = append(referenced, siteOrgIDs...)
	referenced = append(referenced, merchantOrgIDs...)

	iam := make([]IAMOrgRef, 0, len(orgs))
	for _, org := range orgs {
		iam = append(iam, IAMOrgRef{
			ID:        org.ID,
			Name:      org.Name,
			IsActive:  org.IsActive,
			IsPrimary: org.IsPrimary,
		})
	}

	rows := ComputeOrphanOrgs(referenced, iam)
	for _, row := range rows {
		fmt.Printf("ORPHAN_ORG: id=%s name=%s\n", row.ID, row.Name)
	}
	fmt.Printf("ORPHAN_ORG: %d\n", len(rows))
	return nil
}
