package handlers

// #3778：人员管理列表展示名适配（只消费展示名解析单一 owner）。
//
// 解析优先级只来自 services.ResolveDisplayName(..., AudienceStaff)：
// 组织昵称 → 个人姓名 → 用户名（绝不回退个人昵称）。
// 本文件不自行拼接 u.Name / u.Nickname。

import (
	"log"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// staffDisplayNameMap 批量解析工作场合展示名（AudienceStaff）。
//   - 按 tenantID 分组，每个租户最多调用一次 services.LoadTenantNicknames（禁止 N+1）；
//   - 每行调用 services.ResolveDisplayName(user, orgNick, services.AudienceStaff)；
//   - tenantForUser[user.ID] 为空时回退 fallbackTenant；两者都空则 orgNick=""（回退个人姓名）；
//   - LoadTenantNicknames 失败 → log.Printf("[StaffDisplayName] WARN: ...") 后该租户按 orgNick="" 回退，
//     不返回 500、不返回空串、不静默。
func staffDisplayNameMap(db *gorm.DB, tenantForUser map[string]string, fallbackTenant string, users []models.User) map[string]string {
	out := make(map[string]string, len(users))
	if len(users) == 0 {
		return out
	}

	tidByUser := make(map[string]string, len(users))
	idsByTenant := make(map[string][]string)
	for _, u := range users {
		tid := ""
		if tenantForUser != nil {
			tid = strings.TrimSpace(tenantForUser[u.ID])
		}
		if isNilAttribution(tid) {
			tid = strings.TrimSpace(fallbackTenant)
		}
		if isNilAttribution(tid) {
			tid = ""
		}
		tidByUser[u.ID] = tid
		if tid != "" {
			idsByTenant[tid] = append(idsByTenant[tid], u.ID)
		}
	}

	nickByTenant := make(map[string]map[string]string, len(idsByTenant))
	for tid, ids := range idsByTenant {
		nick, err := services.LoadTenantNicknames(db, tid, ids)
		if err != nil {
			log.Printf("[StaffDisplayName] WARN: load tenant nicknames failed (tenant=%s): %v", tid, err)
			continue
		}
		nickByTenant[tid] = nick
	}

	for _, u := range users {
		orgNick := ""
		if tid := tidByUser[u.ID]; tid != "" {
			if nick, ok := nickByTenant[tid]; ok {
				orgNick = nick[u.ID]
			}
		}
		out[u.ID] = services.ResolveDisplayName(u, orgNick, services.AudienceStaff)
	}
	return out
}
