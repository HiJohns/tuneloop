package services

// #3299: 展示名解析（个人昵称 / 组织昵称 / 个人姓名）的唯一实现。
//
// 口径（Owner 2026-12-11，#3297 comment #3/#4）：
//
//	AudienceStaff    -> 组织昵称 -> 个人姓名(users.name) -> 用户名
//	AudienceCustomer -> 个人昵称(users.nickname) -> 个人姓名 -> 用户名
//
// 工作场合永不显示个人昵称；顾客场合永不显示组织昵称（即使该商户已设）。
// 受众由调用方**显式声明**：禁止用「有没有 tenant_id」推断（顾客在商户内看自己
// 订单就是有租户上下文但必须横顾客口径）。
// 任何 handler 不得再自写 `nickname || name`。

import (
	"context"
	"fmt"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

// Audience 是展示受众（新建枚举，取值固定为下面两个）。
type Audience string

const (
	AudienceStaff    Audience = "staff"    // 有租户上下文的工作场合
	AudienceCustomer Audience = "customer" // 顾客自身视角
)

// ResolveDisplayName 是唯一的解析入口；空值逐级回退，最终可能返回 ""（调用方决定占位）。
func ResolveDisplayName(user models.User, orgNickname string, audience Audience) string {
	// 未声明/未知受众一律按顾客口径（fail-safe）：宁可少显示组织昵称，
	// 也不能把商户设定的昵称泄漏到顾客场合（N3）。
	if audience == AudienceStaff {
		if v := strings.TrimSpace(orgNickname); v != "" {
			return v
		}
		if v := strings.TrimSpace(user.Name); v != "" {
			return v
		}
		return strings.TrimSpace(user.Username)
	}
	if v := strings.TrimSpace(user.Nickname); v != "" {
		return v
	}
	if v := strings.TrimSpace(user.Name); v != "" {
		return v
	}
	return strings.TrimSpace(user.Username)
}

// LoadTenantNicknames 批量装载某租户的组织昵称（列表禁止 N+1）。
//
// tenantID 为空 / userIDs 为空 → 空 map + nil error（不查库）；空串昵称不放入 map
// （空串 = 未设，与 migration DEFAULT ” 同义）。
func LoadTenantNicknames(db *gorm.DB, tenantID string, userIDs []string) (map[string]string, error) {
	out := make(map[string]string, len(userIDs))

	tid := strings.TrimSpace(tenantID)
	if tid == "" {
		return out, nil
	}

	ids := make([]string, 0, len(userIDs))
	seen := make(map[string]struct{}, len(userIDs))
	for _, raw := range userIDs {
		id := strings.TrimSpace(raw)
		if id == "" {
			continue
		}
		if _, dup := seen[id]; dup {
			continue
		}
		seen[id] = struct{}{}
		ids = append(ids, id)
	}
	if len(ids) == 0 {
		return out, nil
	}

	var rows []models.TenantUserProfile
	// 一律经 IdentityCtx 关闭自动 tenant scope，把隔离维度显式写在谓词里：
	// 调用方 ctx 缺 tid 时不会静默查空，也不会跨租户串号。
	ctx := database.IdentityCtx(context.Background())
	if err := db.WithContext(ctx).
		Where("tenant_id = ? AND user_id IN ?", tid, ids).
		Find(&rows).Error; err != nil {
		return nil, fmt.Errorf("load tenant nicknames (tenant=%s): %w", tid, err)
	}

	for _, row := range rows {
		if v := strings.TrimSpace(row.Nickname); v != "" {
			out[row.UserID] = v
		}
	}
	return out, nil
}
