package handlers

import (
	"fmt"
	"log"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// #3314: 第二证件复审批次（kind=second_doc）只代表证件审核，不参与实名核身
// 五态派生；同表另有 id_photo_other_verified 承载第二证件状态。
// 单一出口：所有「最新人脸批次」查询必须复用这两个常量，禁止各调用点手写。
const (
	faceCaptureKindSecondDoc = "second_doc"
	faceBatchKindPredicate   = "kind IS DISTINCT FROM ?"
)

// 实名核身五态（#1787/#1789 T1）
const (
	IdVerifyStatusNone          = "none"           // 未上传证件照
	IdVerifyStatusUploaded      = "uploaded"       // 已上传证件照，未提交自拍/未比对
	IdVerifyStatusPendingReview = "pending_review" // 自拍已提交，待人工审核
	IdVerifyStatusVerified      = "verified"       // 已核身（tencent 自动比对或 manual 人工审核）
	IdVerifyStatusRejected      = "rejected"       // 审核驳回（可重新采集）
)

// deriveIdVerifyStatus (#1789 T1): 派生用户核身五态。
// 判定优先级（R2 C6）：
//  1. 三张证件照（front/back/other）均空 → none（优先于批次判定）
//  2. face_verified=true → verified（直接返回，不查批次——tencent 通道同步通过）
//  3. face_verified=false → 查最新**人脸**批次（submitted_at DESC LIMIT 1，
//     排除 kind=second_doc 的第二证件复审批次，#3314）：
//     pending → pending_review / rejected → rejected / 无批次 → uploaded
//
// 容错（R2 H4）：批次表不存在/为空 → 按 uploaded/none 处理（不 panic、不报错）。
func deriveIdVerifyStatus(db *gorm.DB, user *models.User) string {
	status, _ := deriveIdVerifyStatusAndReason(db, user)
	return status
}

// deriveIdVerifyStatusAndReason (#3486): 与 deriveIdVerifyStatus 同源同查询派生
// 五态与驳回原因。rejectReason 仅在 status == rejected 时为最新人脸批次的
// reject_reason（去除首尾空白，nil/空串 → 空串），其它状态恒为空串；second_doc
// 批次不参与（与 #3314 同一谓词）。
func deriveIdVerifyStatusAndReason(db *gorm.DB, user *models.User) (status string, rejectReason string) {
	if user == nil {
		return IdVerifyStatusNone, ""
	}
	// 1. 证件照三张均空 → none。
	if (user.IdPhotoFront == nil || *user.IdPhotoFront == "") &&
		(user.IdPhotoBack == nil || *user.IdPhotoBack == "") &&
		(user.IdPhotoOther == nil || *user.IdPhotoOther == "") {
		return IdVerifyStatusNone, ""
	}
	// 2. face_verified → verified。
	if user.FaceVerified {
		return IdVerifyStatusVerified, ""
	}
	// 3. 查最新人脸批次（#3314：second_doc 批次不参与实名五态派生）。
	var batch models.FaceCaptureBatch
	if err := db.Where("user_id = ? AND "+faceBatchKindPredicate, user.ID, faceCaptureKindSecondDoc).
		Order("submitted_at DESC").First(&batch).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			// 无批次 → uploaded（已上传证件照未提交自拍）。
			return IdVerifyStatusUploaded, ""
		}
		// 表不存在/查询失败 → 容错按 uploaded（不 panic、不报错，R2 H4）。
		log.Printf("[deriveIdVerifyStatus] batch query failed for user %s: %v", user.ID, err)
		return IdVerifyStatusUploaded, ""
	}
	switch batch.Status {
	case "pending":
		return IdVerifyStatusPendingReview, ""
	case "rejected":
		reason := ""
		if batch.RejectReason != nil {
			reason = strings.TrimSpace(*batch.RejectReason)
		}
		return IdVerifyStatusRejected, reason
	case "approved":
		// approved 但 face_verified=false（异常态）→ 按 uploaded 处理。
		return IdVerifyStatusUploaded, ""
	default:
		return IdVerifyStatusUploaded, ""
	}
}

// latestFaceBatchStatuses (#3314): 一次 IN 查询返回 user_id → 最新「人脸批次」
// 状态（排除 kind=second_doc 的第二证件复审批次），供批量派生复用。
//
// 语义与 deriveIdVerifyStatus 的第 3 步严格同源（同一个 kind 谓词常量），
// 避免「单条派生正确、员工订单列表仍按第二证件批次标错」的分叉。
// userIDs 为空 → 空映射且不报错；查询失败 → 返回 error，由调用方显式降级
// （不得静默当成「无批次」放行）。
func latestFaceBatchStatuses(db *gorm.DB, userIDs []string) (map[string]string, error) {
	latest := map[string]string{}
	if len(userIDs) == 0 {
		return latest, nil
	}
	rows := []struct {
		UserID string
		Status string
	}{}
	if err := db.Raw(`SELECT DISTINCT ON (user_id) user_id, status FROM face_capture_batches
		WHERE user_id IN ? AND `+faceBatchKindPredicate+`
		ORDER BY user_id, submitted_at DESC`, userIDs, faceCaptureKindSecondDoc).Scan(&rows).Error; err != nil {
		return nil, fmt.Errorf("latest face batch statuses: %w", err)
	}
	for _, r := range rows {
		latest[r.UserID] = r.Status
	}
	return latest, nil
}

// deriveIdVerifyStatusBulk (#1791 T3 R2 H6): 批量场景的派生版本——
// 最新批次状态由调用方预加载（一次 IN 查询），避免逐行查批次表（N+1）。
// 判定优先级与 deriveIdVerifyStatus 一致（证件照全空 → none 优先；
// face_verified → verified；否则按 latestBatchStatus）。
func deriveIdVerifyStatusBulk(user *models.User, latestBatchStatus string) string {
	if user == nil {
		return IdVerifyStatusNone
	}
	if (user.IdPhotoFront == nil || *user.IdPhotoFront == "") &&
		(user.IdPhotoBack == nil || *user.IdPhotoBack == "") &&
		(user.IdPhotoOther == nil || *user.IdPhotoOther == "") {
		return IdVerifyStatusNone
	}
	if user.FaceVerified {
		return IdVerifyStatusVerified
	}
	switch latestBatchStatus {
	case "pending":
		return IdVerifyStatusPendingReview
	case "rejected":
		return IdVerifyStatusRejected
	default:
		return IdVerifyStatusUploaded
	}
}
