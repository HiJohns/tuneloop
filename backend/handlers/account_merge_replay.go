package handlers

// #3156：存量合并账户的本地缓存**重放**入口。
//
// 背景：beaconiam#522 / PR #524 只把「同 org 冲突合并」的角色升级规则应用到**新的**
// wx-merge-confirm 调用上。修复之前已完成合并的账号（如预生产 linwx1978）在 IAM 侧
// 从未回溯，本地 `users.roles` 镜像同样停在合并当时的值（缺 `merchant_staff`）。
// IAM 侧的权威写入归属 beaconiam（HiJohns/beaconiam#529，`cmd/iam-repair-merged-accounts`）：
// IAM 的 relation role / functional-roles 写端点要求调用者是 org 内 OWNER/ADMIN 用户，
// CLIENT 服务身份必然 403（beaconiam#526），tuneloop 不得、也无法补偿。
//
// 本文件只交付 tuneloop 侧的第二半：**以 IAM 权威重放一次合并同步**
// （`migrateMergedAccountLocal`），使本地镜像与 IAM 收敛。语义约束：
//
//   - 唯一实现：重放**只**调用既有的 `migrateMergedAccountLocal`，不新增第二套迁移 /
//     镜像逻辑（否则「测试绿、线上错」）；
//   - 单事务：before → 迁移 → after 全部在同一个 `db.Transaction` 内读取；`--dry-run`
//     或「语义无变化」时返回哨兵错误让事务整体回滚，库内保持 before；
//   - 幂等：语义比较口径见 `replayStateChanged`（不含 `updated_at`，否则第二次 apply
//     永远「有变化」），无变化 → 零写入、不写第二条 `ACCOUNT_MERGE`；
//   - fail-closed：X 或 Y 的本地行缺失 → `E_REPLAY_NO_LOCAL_USER`（不猜、不建行）；
//     参数畸形（空/相等 iam_sub）→ 参数错误；IAM 读取失败由 CLI 层上抛（禁止降级成
//     空 authority，那会把「读不到」判成「未授权」）。

import (
	"errors"
	"fmt"
	"io"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// ErrReplayNoLocalUser 表示重放所需的本地 `users` 行不存在。
//
// 重放不创建行：Y 的本地缓存应由正常登录/合并路径建立，凭空建行会让「本地缓存」多出
// 一条没有来路的数据（#2794 fail-closed 口径）。
var ErrReplayNoLocalUser = errors.New("E_REPLAY_NO_LOCAL_USER")

// errReplayRollback 是事务内部的哨兵错误：只用于「主动回滚」，不对外暴露。
var errReplayRollback = errors.New("merge replay: rollback requested")

// MergeReplayUserState 是 `users` 行在重放前后的可读状态。
type MergeReplayUserState struct {
	Found    bool
	ID       string
	IAMSub   string
	Role     string
	Status   string
	TenantID string
	OrgID    string
	Roles    []string
}

// MergeReplayReport 是运维/证据可读的 before/after 报告。
//
// Before/After 描述寄存活的 Y（`--to-iam-sub`）；FromBefore/FromAfter 描述被合并掉的
// X（`--from-iam-sub`，期望 After.Status == "obsolete"）。
type MergeReplayReport struct {
	DryRun     bool
	FromIAMSub string
	ToIAMSub   string
	Authority  []services.UserOrgRelation
	FromBefore MergeReplayUserState
	FromAfter  MergeReplayUserState
	Before     MergeReplayUserState
	After      MergeReplayUserState
	// StaffBefore/StaffAfter 键形如 "<table>:x" / "<table>:y"，值是该表该侧的行数。
	StaffBefore map[string]int
	StaffAfter  map[string]int
	// Changed 为 1 表示本次重放带来了语义变化（0 = 零写入，见 replayStateChanged）。
	Changed int
	// AuditRows 是本次重放后 (X, Y) 对应的 `ACCOUNT_MERGE` 审计条数（幂等断言源）。
	AuditRows int
}

// replayStaffTables 是三张需要跟随合并迁移的 staff 表（#2794 B2.3）。
var replayStaffTables = []struct {
	name  string
	model interface{}
}{
	{"site_members", &models.SiteMember{}},
	{"merchant_members", &models.MerchantMember{}},
	{"technician_profiles", &models.TechnicianProfile{}},
}

// StaffMigrated 返回本次重放真正迁到 Y 的 staff 行数（before 在 X、after 不在 X）。
func (r *MergeReplayReport) StaffMigrated() int {
	moved := 0
	for _, t := range replayStaffTables {
		before := r.StaffBefore[t.name+":x"]
		after := r.StaffAfter[t.name+":x"]
		if before > after {
			moved += before - after
		}
	}
	return moved
}

// StaffSkipped 返回重放后仍留在已退役 X 上的 staff 行数（IAM 未授权的行，fail-closed）。
func (r *MergeReplayReport) StaffSkipped() int {
	left := 0
	for _, t := range replayStaffTables {
		left += r.StaffAfter[t.name+":x"]
	}
	return left
}

// ReplayMergedAccountLocal 以 IAM 权威（authority）重放一次已完成的合并同步。
//
// dryRun=true 时报告 after，但事务整体回滚（库内保持 before）。
// dryRun=false 且语义无变化时同样回滚（零写入、不写第二条审计），Changed=0。
func ReplayMergedAccountLocal(db *gorm.DB, authority []services.UserOrgRelation, fromIAMSub, toIAMSub string, dryRun bool) (*MergeReplayReport, error) {
	fromIAMSub = strings.TrimSpace(fromIAMSub)
	toIAMSub = strings.TrimSpace(toIAMSub)
	if fromIAMSub == "" {
		return nil, fmt.Errorf("ReplayMergedAccountLocal: --from-iam-sub is empty")
	}
	if toIAMSub == "" {
		return nil, fmt.Errorf("ReplayMergedAccountLocal: --to-iam-sub is empty")
	}
	if fromIAMSub == toIAMSub {
		return nil, fmt.Errorf("ReplayMergedAccountLocal: --from-iam-sub and --to-iam-sub are the same (%s)", fromIAMSub)
	}

	report := &MergeReplayReport{
		DryRun:     dryRun,
		FromIAMSub: fromIAMSub,
		ToIAMSub:   toIAMSub,
		Authority:  authority,
	}

	err := db.Transaction(func(tx *gorm.DB) error {
		// fail-closed：两个本地行都必须已存在，重放不建行。
		fromUser, err := findLocalUserByIAMSub(tx, fromIAMSub)
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return fmt.Errorf("%w: --from-iam-sub=%s", ErrReplayNoLocalUser, fromIAMSub)
		}
		if err != nil {
			return err
		}
		toUser, err := findLocalUserByIAMSub(tx, toIAMSub)
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return fmt.Errorf("%w: --to-iam-sub=%s", ErrReplayNoLocalUser, toIAMSub)
		}
		if err != nil {
			return err
		}

		report.FromBefore = replayUserState(fromUser)
		report.Before = replayUserState(toUser)
		if report.StaffBefore, err = replayStaffOwnership(tx, fromUser.ID, toUser.ID); err != nil {
			return err
		}

		// 唯一实现：复用既有合并同步（含 staff 迁移 / 缓存重算 / roles 镜像 / 审计 CAS）。
		if err := migrateMergedAccountLocal(tx, fromIAMSub, toIAMSub, authority); err != nil {
			return err
		}

		// after 一律从**已落库的行**重新读取：reconcileUserCache 用 SQL 写回三列，
		// 内存里的 fromUser/toUser 仍是迁移前的值（#2567 Rev.3 同一教训）。
		var afterFrom, afterTo models.User
		if err := tx.Where("id = ?", fromUser.ID).First(&afterFrom).Error; err != nil {
			return fmt.Errorf("reload merged-away user %s: %w", fromUser.ID, err)
		}
		if err := tx.Where("id = ?", toUser.ID).First(&afterTo).Error; err != nil {
			return fmt.Errorf("reload surviving user %s: %w", toUser.ID, err)
		}
		report.FromAfter = replayUserState(&afterFrom)
		report.After = replayUserState(&afterTo)
		if report.StaffAfter, err = replayStaffOwnership(tx, fromUser.ID, toUser.ID); err != nil {
			return err
		}
		if report.AuditRows, err = replayAuditRows(tx, fromUser.ID); err != nil {
			return err
		}

		report.Changed = 0
		if replayStateChanged(report) {
			report.Changed = 1
		}

		// dry-run 或语义无变化 → 全回滚（零写入）。这是「重复执行 apply 无写入」的唯一
		// 实现方式：不能靠跳过迁移，否则 after 无法给出可核验的「无变化」证据。
		if dryRun || report.Changed == 0 {
			return errReplayRollback
		}
		return nil
	})
	if err != nil && !errors.Is(err, errReplayRollback) {
		return nil, err
	}
	return report, nil
}

// replayUserState 抽取 users 行的可比较状态（不含 updated_at）。
func replayUserState(u *models.User) MergeReplayUserState {
	if u == nil {
		return MergeReplayUserState{}
	}
	roles := make([]string, 0, len(u.Roles))
	for _, role := range u.Roles {
		role = strings.TrimSpace(role)
		if role != "" {
			roles = append(roles, role)
		}
	}
	return MergeReplayUserState{
		Found:    true,
		ID:       u.ID,
		IAMSub:   u.IAMSub,
		Role:     u.Role,
		Status:   u.Status,
		TenantID: u.TenantID,
		OrgID:    u.OrgID,
		Roles:    roles,
	}
}

// replayStaffOwnership 统计三张 staff 表在 X / Y 上的行数。
func replayStaffOwnership(tx *gorm.DB, fromLocalID, toLocalID string) (map[string]int, error) {
	counts := make(map[string]int, len(replayStaffTables)*2)
	for _, table := range replayStaffTables {
		for _, side := range []struct {
			key string
			id  string
		}{{"x", fromLocalID}, {"y", toLocalID}} {
			var n int64
			if err := tx.Model(table.model).Where("user_id = ?", side.id).Count(&n).Error; err != nil {
				return nil, fmt.Errorf("count %s for %s: %w", table.name, side.key, err)
			}
			counts[table.name+":"+side.key] = int(n)
		}
	}
	return counts, nil
}

// replayAuditRows 统计 X 的 ACCOUNT_MERGE 审计条数（幂等断言：重放不得写第二条）。
func replayAuditRows(tx *gorm.DB, fromLocalID string) (int, error) {
	var n int64
	if err := tx.Model(&models.AuditLog{}).
		Where("action = ? AND resource_id = ?", "ACCOUNT_MERGE", fromLocalID).
		Count(&n).Error; err != nil {
		return 0, fmt.Errorf("count ACCOUNT_MERGE audits for %s: %w", fromLocalID, err)
	}
	return int(n), nil
}

// replayStateChanged 是「本次重放是否带来语义变化」的唯一判定。
//
// 口径（Decision Lock D4/D5）：两侧 users 行的 role / roles（集合）/ status / tenant_id /
// org_id，以及三张 staff 表的行数归属；**不含** updated_at —— 否则第二次 apply 永远
// 「有变化」，Issue 的「重复执行无写入」验收项不可达。
func replayStateChanged(report *MergeReplayReport) bool {
	if !replayUserStateEqual(report.FromBefore, report.FromAfter) {
		return true
	}
	if !replayUserStateEqual(report.Before, report.After) {
		return true
	}
	for _, table := range replayStaffTables {
		for _, side := range []string{"x", "y"} {
			key := table.name + ":" + side
			if report.StaffBefore[key] != report.StaffAfter[key] {
				return true
			}
		}
	}
	return false
}

// replayUserStateEqual 比较两个 users 行状态（roles 按集合比较，保持顺序无关）。
func replayUserStateEqual(a, b MergeReplayUserState) bool {
	if a.Found != b.Found || a.Role != b.Role || a.Status != b.Status ||
		a.TenantID != b.TenantID || a.OrgID != b.OrgID {
		return false
	}
	if len(a.Roles) != len(b.Roles) {
		return false
	}
	seen := make(map[string]struct{}, len(a.Roles))
	for _, role := range a.Roles {
		seen[role] = struct{}{}
	}
	for _, role := range b.Roles {
		if _, ok := seen[role]; !ok {
			return false
		}
	}
	return true
}

// RunMergedAccountReplayCLI 是一次性运维入口（`tuneloop --replay-account-merge`）。
//
// 读 IAM 权威 → 重放本地镜像 → 打印 KEY=VALUE 报告。退出码：0 成功，1 参数/读取/重放失败。
// IAM 读取失败**不降级**（空集合会被判成「未授权」并静默不改，见 #2794 R1）。
func RunMergedAccountReplayCLI(db *gorm.DB, out io.Writer, dryRun bool, fromIAMSub, toIAMSub string) int {
	fromIAMSub = strings.TrimSpace(fromIAMSub)
	toIAMSub = strings.TrimSpace(toIAMSub)
	// 参数先于 IAM 读取校验：畸形参数不应触发任何外部调用。
	if fromIAMSub == "" {
		fmt.Fprintln(out, "ERROR: --from-iam-sub is required")
		return 1
	}
	if toIAMSub == "" {
		fmt.Fprintln(out, "ERROR: --to-iam-sub is required")
		return 1
	}
	if fromIAMSub == toIAMSub {
		fmt.Fprintf(out, "ERROR: --from-iam-sub and --to-iam-sub are the same (%s)\n", fromIAMSub)
		return 1
	}

	authority, err := services.NewIAMClient().GetUserRelations(toIAMSub)
	if err != nil {
		fmt.Fprintf(out, "ERROR: read IAM relations for %s: %v\n", toIAMSub, err)
		return 1
	}

	report, err := ReplayMergedAccountLocal(db, authority, fromIAMSub, toIAMSub, dryRun)
	if err != nil {
		fmt.Fprintf(out, "ERROR: replay %s -> %s: %v\n", fromIAMSub, toIAMSub, err)
		return 1
	}
	writeMergeReplayReport(out, report)
	return 0
}

// writeMergeReplayReport 打印运维可读的报告（逐行 KEY=VALUE，空值以 `-` 表示）。
func writeMergeReplayReport(out io.Writer, r *MergeReplayReport) {
	flag := func(b bool) int {
		if b {
			return 1
		}
		return 0
	}
	dash := func(s string) string {
		if strings.TrimSpace(s) == "" {
			return "-"
		}
		return s
	}
	roles := func(values []string) string {
		if len(values) == 0 {
			return "-"
		}
		return strings.Join(values, ",")
	}

	fmt.Fprintf(out, "REPLAY_DRY_RUN=%d\n", flag(r.DryRun))
	fmt.Fprintf(out, "REPLAY_CHANGED=%d\n", r.Changed)
	fmt.Fprintf(out, "REPLAY_AUDIT_ROWS=%d\n", r.AuditRows)
	fmt.Fprintf(out, "REPLAY_AUTHORITY_ORGS=%d\n", len(r.Authority))
	fmt.Fprintf(out, "REPLAY_MIGRATED_ROWS=%d\n", r.StaffMigrated())
	fmt.Fprintf(out, "REPLAY_SKIPPED_ROWS=%d\n", r.StaffSkipped())
	fmt.Fprintf(out, "REPLAY_BEFORE_FOUND=%d\n", flag(r.Before.Found))
	fmt.Fprintf(out, "REPLAY_BEFORE_ROLE=%s\n", dash(r.Before.Role))
	fmt.Fprintf(out, "REPLAY_BEFORE_ROLES=%s\n", roles(r.Before.Roles))
	fmt.Fprintf(out, "REPLAY_BEFORE_ROLES_COUNT=%d\n", len(r.Before.Roles))
	fmt.Fprintf(out, "REPLAY_BEFORE_STATUS=%s\n", dash(r.Before.Status))
	fmt.Fprintf(out, "REPLAY_BEFORE_TENANT_ID=%s\n", dash(r.Before.TenantID))
	fmt.Fprintf(out, "REPLAY_BEFORE_ORG_ID=%s\n", dash(r.Before.OrgID))
	fmt.Fprintf(out, "REPLAY_AFTER_FOUND=%d\n", flag(r.After.Found))
	fmt.Fprintf(out, "REPLAY_AFTER_ROLE=%s\n", dash(r.After.Role))
	fmt.Fprintf(out, "REPLAY_AFTER_ROLES=%s\n", roles(r.After.Roles))
	fmt.Fprintf(out, "REPLAY_AFTER_ROLES_COUNT=%d\n", len(r.After.Roles))
	fmt.Fprintf(out, "REPLAY_AFTER_STATUS=%s\n", dash(r.After.Status))
	fmt.Fprintf(out, "REPLAY_AFTER_TENANT_ID=%s\n", dash(r.After.TenantID))
	fmt.Fprintf(out, "REPLAY_AFTER_ORG_ID=%s\n", dash(r.After.OrgID))
	fmt.Fprintf(out, "REPLAY_FROM_STATUS_BEFORE=%s\n", dash(r.FromBefore.Status))
	fmt.Fprintf(out, "REPLAY_FROM_STATUS_AFTER=%s\n", dash(r.FromAfter.Status))
	for _, table := range replayStaffTables {
		fmt.Fprintf(out, "REPLAY_STAFF_%s_X_BEFORE=%d\n", strings.ToUpper(table.name), r.StaffBefore[table.name+":x"])
		fmt.Fprintf(out, "REPLAY_STAFF_%s_X_AFTER=%d\n", strings.ToUpper(table.name), r.StaffAfter[table.name+":x"])
		fmt.Fprintf(out, "REPLAY_STAFF_%s_Y_BEFORE=%d\n", strings.ToUpper(table.name), r.StaffBefore[table.name+":y"])
		fmt.Fprintf(out, "REPLAY_STAFF_%s_Y_AFTER=%d\n", strings.ToUpper(table.name), r.StaffAfter[table.name+":y"])
	}
	for i, rel := range r.Authority {
		fmt.Fprintf(out, "REPLAY_AUTHORITY_ORG_%d=%s role=%s functional_roles=%s\n",
			i+1, dash(rel.OrgID), dash(rel.Role), roles(rel.FunctionalRoles))
	}
}
