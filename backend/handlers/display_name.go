package handlers

// #3302: 展示名适配层（唯一允许调用 S1 解析器 services.ResolveDisplayName 的地方）。
//
// 本文件只负责：
//   - 请求上下文 → 受众（displayAudience）与租户（displayTenantIDFor）的单一映射；
//   - 按租户批量装载组织昵称（LoadTenantNicknames 每租户最多一次，禁止 N+1）；
//   - 解析优先级完全委托 services.ResolveDisplayName，本文件不自行拼接
//     users.name / users.nickname。

import (
	"context"
	"log"
	"strings"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// displayAudience 把请求角色映射为 S1 的 Audience（单一映射点）。
// 只做角色→受众映射，不做任何名称拼接。
func displayAudience(ctx context.Context) services.Audience {
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleCustomer {
		return services.AudienceCustomer
	}
	return services.AudienceStaff
}

// displayTenantIDFor 解析展示用租户：
// 租户归属以“被展示的人所在行”的租户为准，行租户缺失时才回退请求租户
// （namespace_admin 跨租户查看时不得用 JWT 自有租户猜目标租户）。
func displayTenantIDFor(ctx context.Context, rowTenantID string) string {
	tid := strings.TrimSpace(rowTenantID)
	if isNilAttribution(tid) {
		tid = strings.TrimSpace(middleware.GetTenantID(ctx))
	}
	if isNilAttribution(tid) {
		return ""
	}
	return tid
}

// loadDisplayNames：单租户批量解析（一次 LoadTenantNicknames，禁止 N+1）；
// 解析优先级完全交给 services.ResolveDisplayName。
// LoadTenantNicknames 失败 → 显式 WARN 并按无组织昵称回退个人姓名，
// 不返回 500、不静默返回空串。
func loadDisplayNames(ctx context.Context, db *gorm.DB, tenantID string, audience services.Audience, users []models.User) map[string]string {
	out := make(map[string]string, len(users))
	if len(users) == 0 {
		return out
	}
	tid := displayTenantIDFor(ctx, tenantID)

	ids := make([]string, 0, len(users))
	seen := make(map[string]bool, len(users))
	for _, u := range users {
		if u.ID == "" || seen[u.ID] {
			continue
		}
		seen[u.ID] = true
		ids = append(ids, u.ID)
	}

	nickByUser := map[string]string{}
	if audience == services.AudienceStaff && tid != "" && len(ids) > 0 {
		nick, err := services.LoadTenantNicknames(db, tid, ids)
		if err != nil {
			log.Printf("[DisplayName] WARN: load tenant nicknames failed (tenant=%s): %v", tid, err)
		} else {
			nickByUser = nick
		}
	}

	for _, u := range users {
		name := services.ResolveDisplayName(u, nickByUser[u.ID], audience)
		if strings.TrimSpace(name) == "" {
			name = strings.TrimSpace(u.Name)
		}
		out[u.ID] = name
	}
	return out
}

// loadDisplayNamesForUsers 在已加载 users 行时按“行租户优先、fallbackTenant 兜底”分组批量解析。
// 每个涉及租户最多一次 LoadTenantNicknames（禁止 N+1）。
func loadDisplayNamesForUsers(ctx context.Context, db *gorm.DB, fallbackTenant string, audience services.Audience, users []models.User) map[string]string {
	out := make(map[string]string, len(users))
	if len(users) == 0 {
		return out
	}
	groups := map[string][]models.User{}
	for _, u := range users {
		// 明确传入的展示租户（请求/订单上下文）优先；为空时才回退用户行租户。
		tid := strings.TrimSpace(fallbackTenant)
		if isNilAttribution(tid) {
			tid = strings.TrimSpace(u.TenantID)
		}
		if isNilAttribution(tid) {
			tid = ""
		}
		groups[tid] = append(groups[tid], u)
	}
	for tid, group := range groups {
		for id, name := range loadDisplayNames(ctx, db, tid, audience, group) {
			out[id] = name
		}
	}
	return out
}

// loadDisplayNamesByIDs 按 id/iam_sub 批量取用户 → 按租户分组 → loadDisplayNames。
// 供 resolveUserNamesByAnyID / resolveUserNamesByIAMSub 复用。
func loadDisplayNamesByIDs(ctx context.Context, db *gorm.DB, ids []string) map[string]string {
	out := make(map[string]string, len(ids))
	clean := make([]string, 0, len(ids))
	seen := map[string]bool{}
	for _, raw := range ids {
		id := strings.TrimSpace(raw)
		if id == "" || id == "system" || seen[id] {
			continue
		}
		seen[id] = true
		clean = append(clean, id)
	}
	if len(clean) == 0 {
		return out
	}

	// users.id 是 uuid 列：仅把合法 UUID 放进 id IN，其余只匹配 iam_sub，
	// 避免 PostgreSQL 22P02「invalid input syntax for type uuid」把整个解析打空。
	uuidIDs := make([]string, 0, len(clean))
	for _, id := range clean {
		if _, err := uuid.Parse(id); err == nil {
			uuidIDs = append(uuidIDs, id)
		}
	}
	var users []models.User
	identityCtx := database.IdentityCtx(ctx)
	q := db.WithContext(identityCtx).Model(&models.User{}).Where("iam_sub IN ?", clean)
	if len(uuidIDs) > 0 {
		q = q.Or("id IN ?", uuidIDs)
	}
	if err := q.Select("id, iam_sub, name, nickname, username, tenant_id, org_id").
		Find(&users).Error; err != nil {
		log.Printf("[DisplayName] WARN: load users failed (count=%d): %v", len(clean), err)
		return out
	}
	if len(users) == 0 {
		return out
	}

	audience := displayAudience(ctx)
	// 按每个用户所在行的租户（缺失回退请求租户）分组，每组一次 LoadTenantNicknames。
	byTenant := map[string][]models.User{}
	for _, u := range users {
		tid := strings.TrimSpace(u.TenantID)
		if isNilAttribution(tid) {
			tid = strings.TrimSpace(middleware.GetTenantID(ctx))
		}
		if isNilAttribution(tid) {
			tid = ""
		}
		byTenant[tid] = append(byTenant[tid], u)
	}

	nameByID := map[string]string{}
	for tid, group := range byTenant {
		resolved := loadDisplayNames(ctx, db, tid, audience, group)
		for _, u := range group {
			name := resolved[u.ID]
			nameByID[u.ID] = name
			if u.IAMSub != "" {
				nameByID[u.IAMSub] = name
			}
		}
	}

	for _, id := range clean {
		if name, ok := nameByID[id]; ok {
			out[id] = name
		}
	}
	return out
}
