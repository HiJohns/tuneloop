package services

// #2773：IAM 孤儿台账写入（Owner 决策 A）。
//
// 何时写：`POST /users` 在 IAM 建号成功后回滚失败——
//   - `bind_failed`：BindUserToOrganization 失败且 PurgeUser 被 IAM 拒绝（403）；
//   - `local_tx_failed`：本地事务失败且 PurgeUser 被拒。
//
// 这类账号是 active + 已带组织关系 + 本地无 users 行，不满足 isEligibleOrphan 的
// pending/org 空 判定，IAM 扫描看不到；台账是唯一的产品内发现入口。
//
// 语义约束（Decision Lock D2/D5）：
//   - best effort：调用方失败只记日志，不得覆盖原始创建失败的 500 语义；
//   - upsert by iam_user_id：同一账号重复触发不产生第二行，**保留 status**（已 resolved
//     的行不被重新打开），只刷新 reason / error_message / created_at 等现场信息。

import (
	"fmt"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"tuneloop-backend/models"
)

// 孤儿原因码（写入 iam_orphan_records.reason；面板「原因」列按此映射中文）。
const (
	// OrphanReasonBindFailed 绑定组织失败后回滚 purge 被 IAM 拒绝。
	OrphanReasonBindFailed = "bind_failed"
	// OrphanReasonLocalTxFailed 本地事务失败后回滚 purge 被 IAM 拒绝。
	OrphanReasonLocalTxFailed = "local_tx_failed"
)

// 台账状态。
const (
	// OrphanRecordOpen 待清理。
	OrphanRecordOpen = "open"
	// OrphanRecordResolved 已清理（resolved_at/resolved_by 留痕）。
	OrphanRecordResolved = "resolved"
)

// RecordIAMOrphanInput 是一次孤儿登记所需的现场信息。
type RecordIAMOrphanInput struct {
	IAMUserID    string
	Username     string
	Email        string
	Phone        string
	Name         string
	Reason       string
	TargetOrgID  string
	ErrorMessage string
}

// RecordIAMOrphan 把一次孤儿写进台账（upsert by iam_user_id）。
//
// 冲突时只刷新现场信息（reason/error_message/created_at/username/email/phone/name/
// target_org_id），**保留 status 与 resolved_at/resolved_by**：已经人工清理过的账号
// 不应因再次触发失败而重新出现在待清理列表里。
func RecordIAMOrphan(db *gorm.DB, in RecordIAMOrphanInput) error {
	iamUserID := strings.TrimSpace(in.IAMUserID)
	if iamUserID == "" {
		return fmt.Errorf("RecordIAMOrphan: empty iam_user_id")
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return fmt.Errorf("RecordIAMOrphan: empty reason for iam_user_id=%s", iamUserID)
	}

	rec := models.IAMOrphanRecord{
		ID:           uuid.NewString(),
		IAMUserID:    iamUserID,
		Username:     in.Username,
		Email:        in.Email,
		Phone:        in.Phone,
		Name:         in.Name,
		Reason:       reason,
		TargetOrgID:  in.TargetOrgID,
		ErrorMessage: in.ErrorMessage,
		Status:       OrphanRecordOpen,
		CreatedAt:    time.Now(),
	}
	return db.Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "iam_user_id"}},
		DoUpdates: clause.AssignmentColumns([]string{
			"username", "email", "phone", "name", "reason",
			"target_org_id", "error_message", "created_at",
		}),
	}).Create(&rec).Error
}
