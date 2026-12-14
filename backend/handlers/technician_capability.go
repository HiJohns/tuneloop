package handlers

// #3275 D-1：维修师**能力回收**的唯一实现点。
//
// 身份三层（docs/spec/permissions.md §4.2.1 / docs/ops/technician-identity.md）：
//   - 登录身份 = IAM 关系角色（OWNER / ADMIN / STAFF / member）；
//   - 能力     = IAM 功能角色 `repair_technician`；
//   - 业务开关 = 本地 `technician_profiles.status`。
//
// 写入侧（#3258）在分配/邀请/启用时补写 fn；本文件是它的**对称面**：成员移除、
// 账号停用两条生产路径必须把能力一起收回，否则前技师仍带 fn → 仍可接手本商户网点维修。
//
// 顺序（fail-closed 契约，Decision Lock D5）：
//  1. 读本用户 `technician_profiles(status=active)`（可按商户 org 收窄）；无行 → (0, nil)，
//     **零 IAM 调用**（幂等：重复移除/重复停用不会产生副作用）。
//  2. 解析 IAM sub；账号缺 `iam_sub` → 错误（不猜、不跳过）。
//  3. 按档案 tenant 去重，逐个 `RemoveFunctionalRole`（服务身份）。任一失败立即返回错误，
//     **本地零写入**（此时解绑/停用/删行都还没发生）——避免「本地停用、IAM 仍有能力」的半态。
//     幂等：目标 org 本来就没有该能力（beaconiam 404 `role not assigned`）或该 org
//     已无 active 关系（404 `user not found in organization`：已解绑/已停用）时，
//     `services` 包的逐码回收客户端都按成功处理（`functional_roles.go::isIdempotentRemoveMiss`，
//     #3258 D-3 / #3343），因此存量残差与多租户半进度态的重试都能走通，不会把
//     成员移除/账号停用永久卡成 500。
//  4. IAM 全部成功后单事务：命中的 active 档案置 `inactive` → `reconcileUserCache`
//     → 每个档案一条审计（`revoke_technician_capability`）。
//  5. 事务失败 → 返回错误（IAM 已回收、本地未变；调用方 500，重试幂等）。
//
// 只移除 `repair_technician`：`merchant_staff` / `site_member` / `customer` 一律不动
// （#3258 D-4 双能力并存的对称面）。

import (
	"context"
	"fmt"
	"log"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"gorm.io/gorm"
)

const (
	// techRevokeSourceMemberRemove 商户直属成员移除（DELETE /api/admin/merchants/:id/members/:uid）。
	techRevokeSourceMemberRemove = "member_remove"
	// techRevokeSourceAccountDisable 平台账号停用（POST /api/admin/user-management/:id/mark-deleted）。
	techRevokeSourceAccountDisable = "account_disable"
	// techRevokeAuditAction 能力回收审计动作名（#3275 D-5）。
	techRevokeAuditAction = "revoke_technician_capability"
	// techRevokeResource 审计资源类型（与档案变更共用）。
	techRevokeResource = "technician_profile"
)

// technicianRevoke 描述一次能力回收请求。
type technicianRevoke struct {
	// TenantID 为空表示「该用户全部租户」（账号停用）；非空时只回收该商户 org 的档案。
	TenantID string
	UserID   string
	// Source 写入审计 details.source：member_remove | account_disable。
	Source string
}

// revokeTechnicianCapability 先回收 IAM 能力，再收敛本地档案与镜像；返回命中的档案数。
func revokeTechnicianCapability(ctx context.Context, db *gorm.DB, in technicianRevoke) (int, error) {
	userID := strings.TrimSpace(in.UserID)
	if userID == "" {
		return 0, fmt.Errorf("revoke technician capability: user id is required")
	}
	// 身份句柄：回收可能跨租户（账号停用），不能带自动 tenant 作用域查询。
	idb := db.WithContext(database.IdentityCtx(ctx))

	q := idb.Where("user_id = ? AND status = ?", userID, "active")
	if tenant := strings.TrimSpace(in.TenantID); tenant != "" {
		q = q.Where("tenant_id = ?", tenant)
	}
	var profiles []models.TechnicianProfile
	if err := q.Order("tenant_id ASC").Find(&profiles).Error; err != nil {
		return 0, fmt.Errorf("revoke technician capability: load profiles user=%s: %w", userID, err)
	}
	// 幂等：无 active 档案 → 零 IAM、零本地写入。
	if len(profiles) == 0 {
		return 0, nil
	}

	// 与 resolveIAMSub 同口径，但**不**兜底本地 id：缺 iam_sub 是损坏输入，必须显式失败。
	var u models.User
	if err := idb.Select("id, iam_sub").Where("id = ?", userID).First(&u).Error; err != nil {
		return 0, fmt.Errorf("revoke technician capability: load user %s: %w", userID, err)
	}
	iamSub := strings.TrimSpace(u.IAMSub)
	if iamSub == "" {
		return 0, fmt.Errorf("revoke technician capability: user %s has no IAM subject", userID)
	}

	// 同一商户多条档案只回收一次（按 tenant 去重，保持稳定顺序）。
	orgs := make([]string, 0, len(profiles))
	seen := make(map[string]struct{}, len(profiles))
	for _, p := range profiles {
		tenant := strings.TrimSpace(p.TenantID)
		if tenant == "" {
			return 0, fmt.Errorf("revoke technician capability: profile %s has no tenant", p.ID)
		}
		if _, ok := seen[tenant]; ok {
			continue
		}
		seen[tenant] = struct{}{}
		orgs = append(orgs, tenant)
	}
	for _, orgID := range orgs {
		if err := services.RemoveFunctionalRole(iamSub, orgID, services.RoleRepairTechnician); err != nil {
			return 0, fmt.Errorf("revoke technician capability: remove %s user=%s org=%s: %w",
				services.RoleRepairTechnician, iamSub, orgID, err)
		}
	}

	// IAM 成功后单事务收敛本地：档案停用 + 镜像重算 + 审计（同事务，避免半态）。
	profileIDs := make([]string, 0, len(profiles))
	for _, p := range profiles {
		profileIDs = append(profileIDs, p.ID)
	}
	operatorID := middleware.GetUserID(ctx)
	if err := idb.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.TechnicianProfile{}).Where("id IN ?", profileIDs).
			Updates(map[string]interface{}{"status": "inactive", "updated_at": tx.NowFunc()}).Error; err != nil {
			return fmt.Errorf("deactivate profiles: %w", err)
		}
		// #3258 D-6 + #3275：停用后立即重算 `users.role` 派生，收敛「停用仍被派单」窗口。
		// `users.roles` 的唯一 owner 是 services.DeriveRoles，本链路刻意不写该列
		// （user_cache.go 的 no-mirror 约定，见 #2647/#2657）。
		if err := reconcileUserCache(tx, userID); err != nil {
			return fmt.Errorf("reconcile user cache: %w", err)
		}
		for _, p := range profiles {
			writeAuditLog(tx, p.TenantID, operatorID, techRevokeAuditAction, techRevokeResource, p.ID,
				map[string]interface{}{
					"source":  in.Source,
					"org_id":  p.TenantID,
					"code":    services.RoleRepairTechnician,
					"user_id": userID,
				})
		}
		return nil
	}); err != nil {
		log.Printf("[TechnicianCapability] local revoke failed user=%s source=%s: %v", userID, in.Source, err)
		return 0, fmt.Errorf("revoke technician capability: local sync user=%s: %w", userID, err)
	}
	log.Printf("[TechnicianCapability] revoked %s user=%s source=%s orgs=%d profiles=%d",
		services.RoleRepairTechnician, userID, in.Source, len(orgs), len(profiles))
	return len(profiles), nil
}
