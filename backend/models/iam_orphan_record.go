package models

import "time"

// IAMOrphanRecord 是 IAM 孤儿账号台账（#2773，Owner 决策 A）。
//
// 背景：`POST /users` 在 IAM 建号成功后若绑定组织失败（bind_failed）或本地事务失败
// （local_tx_failed），会尝试以 service 身份 PurgeUser 回滚；IAM 只允许 namespace admin
// 清理他人（403），于是留下 **active + 已带组织关系 + 本地无 users 行** 的 IAM 账号。
// 这类孤儿不满足 `isEligibleOrphan` 的 pending/org 空 判定，面板（IAM 扫描）永远看不到。
//
// 台账是这类形态的唯一产品内发现入口：
//   - 写入：`services.RecordIAMOrphan`（best effort，来源 user_staff.go 两处回滚失败分支）；
//   - 读取：`GET /admin/iam-orphans`（IAM 扫描 ∪ 台账 open 行，台账行优先）；
//   - 关闭：`POST /admin/iam-orphans/purge` 成功后置 `resolved`（不删行，留审计）。
//
// status 语义：open = 待清理；resolved = 已清理（resolved_at/resolved_by 留痕）。
type IAMOrphanRecord struct {
	ID           string     `gorm:"column:id;type:uuid;primaryKey" json:"id"`
	IAMUserID    string     `gorm:"column:iam_user_id;type:varchar(255);not null" json:"iam_user_id"`
	Username     string     `gorm:"column:username;type:varchar(255)" json:"username"`
	Email        string     `gorm:"column:email;type:varchar(255)" json:"email"`
	Phone        string     `gorm:"column:phone;type:varchar(64)" json:"phone"`
	Name         string     `gorm:"column:name;type:varchar(255)" json:"name"`
	Reason       string     `gorm:"column:reason;type:varchar(64);not null" json:"reason"`
	TargetOrgID  string     `gorm:"column:target_org_id;type:varchar(255)" json:"target_org_id"`
	ErrorMessage string     `gorm:"column:error_message;type:text" json:"error_message"`
	Status       string     `gorm:"column:status;type:varchar(32);not null;default:open" json:"status"`
	CreatedAt    time.Time  `gorm:"column:created_at;autoCreateTime" json:"created_at"`
	ResolvedAt   *time.Time `gorm:"column:resolved_at" json:"resolved_at,omitempty"`
	ResolvedBy   string     `gorm:"column:resolved_by;type:varchar(255)" json:"resolved_by,omitempty"`
}

func (IAMOrphanRecord) TableName() string {
	return "iam_orphan_records"
}
