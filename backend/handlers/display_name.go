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
// 适用于被展示对象就是 users 行的场景（CheckUserExists / CheckStaffUser / platform staff）。
func loadDisplayNamesForUsers(ctx context.Context, db *gorm.DB, fallbackTenant string, audience services.Audience, users []models.User) map[string]string {
	out := make(map[string]string, len(users))
	if len(users) == 0 {
		return out
	}
	groups := map[string][]models.User{}
	for _, u := range users {
		// #3302 D4：被展示人所在行的租户优先；仅行租户缺失时回退请求租户。
		tid := strings.TrimSpace(u.TenantID)
		if isNilAttribution(tid) {
			tid = strings.TrimSpace(fallbackTenant)
		}
		if isNilAttribution(tid) {
			tid = ""
		}
		groups[tid] = append(groups[tid], u)
	}
	for tid, group := range groups {
		for id, name := range loadDisplayNames(ctx, db, tid, audience, group) {
			if strings.TrimSpace(name) == "" {
				for _, u := range group {
					if u.ID == id {
						name = strings.TrimSpace(u.Name)
						break
					}
				}
			}
			out[id] = name
		}
	}
	return out
}

// loadDisplayNamesForRowTenants 解析“展示行”所属租户与用户行租户不同的场景
// （例如商户 B 的订单展示顾客 A 的昵称：展示租户 = 订单租户 B，而非顾客 home 租户 A）。
// tenantByUser 显式给出每行的展示租户；缺失时回退 fallbackTenant，再回退用户行租户。
// 每租户最多一次 LoadTenantNicknames（禁止 N+1）。
func loadDisplayNamesForRowTenants(ctx context.Context, db *gorm.DB, fallbackTenant string, audience services.Audience, users []models.User, tenantByUser map[string]string) map[string]string {
	out := make(map[string]string, len(users))
	if len(users) == 0 {
		return out
	}
	groups := map[string][]models.User{}
	for _, u := range users {
		tid := strings.TrimSpace(tenantByUser[u.ID])
		if isNilAttribution(tid) {
			tid = strings.TrimSpace(fallbackTenant)
		}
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
			if strings.TrimSpace(name) == "" {
				for _, u := range group {
					if u.ID == id {
						name = strings.TrimSpace(u.Name)
						break
					}
				}
			}
			out[id] = name
		}
	}
	return out
}

// loadDisplayUsersByIDs 按 id/iam_sub 批量取用户行。
// users.id 是 uuid 列：仅把合法 UUID 放进 id IN，其余只匹配 iam_sub，
// 避免 PostgreSQL 22P02「invalid input syntax for type uuid」把整个解析打空。
// 主查询失败 → 显式 WARN 并回退最小列（个人姓名）查询（#3302 D5）。
func loadDisplayUsersByIDs(ctx context.Context, db *gorm.DB, ids []string) ([]models.User, []string) {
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
		return nil, nil
	}

	uuidIDs := make([]string, 0, len(clean))
	for _, id := range clean {
		if _, err := uuid.Parse(id); err == nil {
			uuidIDs = append(uuidIDs, id)
		}
	}
	identityCtx := database.IdentityCtx(ctx)
	baseQuery := func() *gorm.DB {
		q := db.WithContext(identityCtx).Model(&models.User{}).Where("iam_sub IN ?", clean)
		if len(uuidIDs) > 0 {
			q = q.Or("id IN ?", uuidIDs)
		}
		return q
	}

	var users []models.User
	if err := baseQuery().Select("id, iam_sub, name, nickname, username, tenant_id, org_id").
		Find(&users).Error; err != nil {
		log.Printf("[DisplayName] WARN: load users failed (count=%d): %v", len(clean), err)
		// #3302 D5：显式 WARN 后回退最小列查询（个人姓名），不得静默返回空串。
		if ferr := baseQuery().Select("id, iam_sub, name").Find(&users).Error; ferr != nil {
			log.Printf("[DisplayName] WARN: fallback personal names failed (count=%d): %v", len(clean), ferr)
			return nil, clean
		}
	}
	return users, clean
}

func mapResolvedNamesToIDs(users []models.User, clean []string, namesByUserID map[string]string) map[string]string {
	out := make(map[string]string, len(clean))
	nameByKey := map[string]string{}
	for _, u := range users {
		name := strings.TrimSpace(namesByUserID[u.ID])
		if name == "" {
			name = strings.TrimSpace(u.Name)
		}
		if name == "" {
			continue
		}
		nameByKey[u.ID] = name
		if u.IAMSub != "" {
			nameByKey[u.IAMSub] = name
		}
	}
	for _, id := range clean {
		if name, ok := nameByKey[id]; ok {
			out[id] = name
		}
	}
	return out
}

// loadDisplayNamesByIDsForTenant 按 id/iam_sub 批量取用户 → 按**显式展示租户**
// （业务行租户：维修单/订单/乐器/活动日志的 TenantID）解析展示名。
// #3302 Bug 3：不得按 users.tenant_id 推断工作场景租户——同一用户可在租户 A/B
// 各有组织昵称，必须按业务行租户取，避免跨租户串号。
// 供 resolveUserNamesByAnyID / resolveUserNamesByIAMSub 复用。
func loadDisplayNamesByIDsForTenant(ctx context.Context, db *gorm.DB, tenantID string, audience services.Audience, ids []string) map[string]string {
	users, clean := loadDisplayUsersByIDs(ctx, db, ids)
	if len(clean) == 0 || len(users) == 0 {
		return map[string]string{}
	}
	return mapResolvedNamesToIDs(users, clean, loadDisplayNames(ctx, db, tenantID, audience, users))
}

// loadDisplayNamesByIDsForRows 按 id/iam_sub 批量取用户 → 每行展示租户（tenantByKey
// 以 id 或 iam_sub 为键）分组 → 每租户一次 LoadTenantNicknames。
// 适用于列表内多行可能属于不同租户的场景；缺失时回退 fallbackTenant 再回退用户行租户。
func loadDisplayNamesByIDsForRows(ctx context.Context, db *gorm.DB, fallbackTenant string, audience services.Audience, ids []string, tenantByKey map[string]string) map[string]string {
	users, clean := loadDisplayUsersByIDs(ctx, db, ids)
	if len(clean) == 0 || len(users) == 0 {
		return map[string]string{}
	}
	tenantByUser := make(map[string]string, len(users))
	for _, u := range users {
		tid := ""
		if u.IAMSub != "" {
			tid = strings.TrimSpace(tenantByKey[u.IAMSub])
		}
		if tid == "" {
			tid = strings.TrimSpace(tenantByKey[u.ID])
		}
		if tid != "" {
			tenantByUser[u.ID] = tid
		}
	}
	return mapResolvedNamesToIDs(users, clean, loadDisplayNamesForRowTenants(ctx, db, fallbackTenant, audience, users, tenantByUser))
}

// resolveRowTenantDisplayNames 是 loadDisplayNamesByIDsForRows 的列表调用入口，
// 供跨多个业务行租户的列表批量解析展示名（每租户一次 LoadTenantNicknames）。
func resolveRowTenantDisplayNames(ctx context.Context, db *gorm.DB, fallbackTenant string, audience services.Audience, ids []string, tenantByKey map[string]string) map[string]string {
	return loadDisplayNamesByIDsForRows(ctx, db, fallbackTenant, audience, ids, tenantByKey)
}

// loadTenantDisplayNamesByIDs 按显式展示租户解析（列表展示行租户 = 站点/商户/订单租户时使用）。
// 每租户一次 LoadTenantNicknames；失败显式 WARN 并回退个人姓名。
func loadTenantDisplayNamesByIDs(ctx context.Context, db *gorm.DB, tenantID string, audience services.Audience, ids []string) map[string]string {
	users, clean := loadDisplayUsersByIDs(ctx, db, ids)
	if len(clean) == 0 || len(users) == 0 {
		return map[string]string{}
	}
	return mapResolvedNamesToIDs(users, clean, loadDisplayNames(ctx, db, tenantID, audience, users))
}
