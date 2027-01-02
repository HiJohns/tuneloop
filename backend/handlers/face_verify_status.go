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

// #3836: 「有效人脸采集批次」统一谓词——排除第二证件复审（second_doc）与
// 历史证件复审批次（identity，legacy never produced），并要求批次提交时间
// 严格晚于最近一次主证件失效（identity_invalidated）审计；单条派生、批量
// 派生、face-capture/status、下单 gate 与审核素材查询全部复用同一谓词，
// 避免旧人脸批次或 identity 批次污染新状态。
const (
	faceBatchFaceKindPredicate         = "kind IS DISTINCT FROM ? AND kind IS DISTINCT FROM ?"
	faceBatchPostInvalidationPredicate = "NOT EXISTS (SELECT 1 FROM audit_logs a WHERE a.user_id = face_capture_batches.user_id AND a.action = ? AND a.created_at >= face_capture_batches.submitted_at)"
)

func faceBatchFaceKindArgs() []interface{} {
	return []interface{}{faceCaptureKindSecondDoc, IdentityReviewKind}
}

func faceBatchPostInvalidationArgs() []interface{} {
	return []interface{}{AuditActionIdentityInvalidated}
}

// faceBatchEligiblePredicate returns the shared SQL predicate + args for
// eligible face-capture batches (kind filter + post-invalidation truncation +
// auto-invalidated rejected filter). Callers must use this helper instead of
// hand-building arg order.
func faceBatchEligiblePredicate() (string, []interface{}) {
	sql := faceBatchFaceKindPredicate + " AND " + faceBatchPostInvalidationPredicate +
		" AND " + faceBatchExcludeInvalidatedPredicate
	args := make([]interface{}, 0, 10)
	args = append(args, faceBatchFaceKindArgs()...)
	args = append(args, faceBatchPostInvalidationArgs()...)
	args = append(args, faceBatchExcludeInvalidatedArgs()...)
	return sql, args
}

// applyFaceBatchEligibility applies the shared eligible face-batch predicate.
func applyFaceBatchEligibility(q *gorm.DB) *gorm.DB {
	sql, args := faceBatchEligiblePredicate()
	return q.Where(sql, args...)
}

// #3518: 第二证件审核状态（与实名核身五态严格独立）。
const (
	SecondDocStatusNone       = "none"
	SecondDocStatusPending    = "pending"
	SecondDocStatusApproved   = "approved"
	SecondDocStatusRejected   = "rejected"
	SecondDocStatusUnverified = "unverified"
)

// 实名核身五态（#1787/#1789 T1）
const (
	IdVerifyStatusNone          = "none"           // 未上传证件照
	IdVerifyStatusUploaded      = "uploaded"       // 已上传证件照，未提交自拍/未比对
	IdVerifyStatusPendingReview = "pending_review" // 自拍已提交，待人工审核
	IdVerifyStatusVerified      = "verified"       // 已核身（tencent 自动比对或 manual 人工审核）
	IdVerifyStatusRejected      = "rejected"       // 审核驳回（可重新采集）
)

// hasIdCardPair reports whether both primary ID card sides are present (#3517).
func hasIdCardPair(user *models.User) bool {
	if user == nil {
		return false
	}
	front := user.IdPhotoFront != nil && *user.IdPhotoFront != ""
	back := user.IdPhotoBack != nil && *user.IdPhotoBack != ""
	return front && back
}

// deriveIdVerifyStatus (#1789 T1): 派生用户核身五态。
// 判定优先级（#3517 更新）：
//  1. 身份证正/反面任一缺失 → none（优先于验证态与批次判定；other 影响与否不改变 none）
//  2. face_verified=true → verified（直接返回，不查批次——tencent 通道同步通过）
//  3. face_verified=false → 查最新**人脸**批次（submitted_at DESC LIMIT 1，
//     排除 kind=second_doc 的第二证件复审批次，#3314，并忽略自动作废的 rejected，#3517）：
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
// 批次不参与（与 #3314 同一谓词）；被自动作废的 rejected 批次不参与派生（#3517）。
func deriveIdVerifyStatusAndReason(db *gorm.DB, user *models.User) (status string, rejectReason string) {
	if user == nil {
		return IdVerifyStatusNone, ""
	}
	// 1. face_verified → verified（#3827：审核后媒体已清理，不依赖证件照仍在）。
	if user.FaceVerified {
		return IdVerifyStatusVerified, ""
	}
	// 2. 查最新人脸批次（#3314：second_doc 批次不参与；#3517/#3827：忽略自动作废批次）。
	var batch models.FaceCaptureBatch
	batchErr := applyFaceBatchEligibility(db.Model(&models.FaceCaptureBatch{}).Where("user_id = ?", user.ID)).
		Order("submitted_at DESC").First(&batch).Error
	if batchErr != nil && batchErr != gorm.ErrRecordNotFound {
		// 表不存在/查询失败 → 容错按 uploaded（不 panic、不报错，R2 H4）。
		log.Printf("[deriveIdVerifyStatus] batch query failed for user %s: %v", user.ID, batchErr)
		batchErr = gorm.ErrRecordNotFound
	}
	// 3. 真实审核驳回优先于证件照缺失（#3827：驳回后媒体已删仍保留 rejected + 原因）。
	if batchErr == nil && batch.Status == "rejected" {
		reason := ""
		if batch.RejectReason != nil {
			reason = strings.TrimSpace(*batch.RejectReason)
		}
		if !isInvalidatedFaceBatchReason(reason) {
			return IdVerifyStatusRejected, reason
		}
	}
	// 4. 证件不齐（正/反面任一缺失）→ none。
	if !hasIdCardPair(user) {
		return IdVerifyStatusNone, ""
	}
	if batchErr != nil {
		// 无批次 → uploaded（已上传证件照未提交自拍）。
		return IdVerifyStatusUploaded, ""
	}
	switch batch.Status {
	case "pending":
		return IdVerifyStatusPendingReview, ""
	case "rejected":
		// 自动作废 reason（已被谓词排除；防御性回退）。
		return IdVerifyStatusUploaded, ""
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
// 语义与 deriveIdVerifyStatus 的第 3 步严格同源（同一个 kind 谓词常量与同一
// 自动作废过滤，#3517），避免「单条派生正确、员工订单列表仍按第二证件批次标错」的分叉。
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
	eligibleSQL, eligibleArgs := faceBatchEligiblePredicate()
	rawArgs := append([]interface{}{userIDs}, eligibleArgs...)
	if err := db.Raw(`SELECT DISTINCT ON (user_id) user_id, status FROM face_capture_batches
		WHERE user_id IN ? AND `+eligibleSQL+`
		ORDER BY user_id, submitted_at DESC`, rawArgs...).Scan(&rows).Error; err != nil {
		return nil, fmt.Errorf("latest face batch statuses: %w", err)
	}
	for _, r := range rows {
		latest[r.UserID] = r.Status
	}
	return latest, nil
}

// deriveIdVerifyStatusBulk (#1791 T3 R2 H6): 批量场景的派生版本——
// 最新批次状态由调用方预加载（一次 IN 查询），避免逐行查批次表（N+1）。
// 判定优先级与 deriveIdVerifyStatus 一致（证件不齐 → none 优先；
// face_verified → verified；否则按 latestBatchStatus）。
func deriveIdVerifyStatusBulk(user *models.User, latestBatchStatus string) string {
	if user == nil {
		return IdVerifyStatusNone
	}
	// #3827：与单条派生同一优先级（verified / rejected 先于证件照存在性）。
	if user.FaceVerified {
		return IdVerifyStatusVerified
	}
	if latestBatchStatus == "rejected" {
		return IdVerifyStatusRejected
	}
	if !hasIdCardPair(user) {
		return IdVerifyStatusNone
	}
	switch latestBatchStatus {
	case "pending":
		return IdVerifyStatusPendingReview
	default:
		return IdVerifyStatusUploaded
	}
}

// deriveSecondDocStatusAndReason (#3518): 派生第二证件审核状态与驳回原因。
// 与 deriveIdVerifyStatusAndReason 严格独立（#3314）：不影响实名核身五态。
func deriveSecondDocStatusAndReason(db *gorm.DB, user *models.User) (status string, rejectReason string) {
	if user == nil {
		return SecondDocStatusNone, ""
	}
	// #3827：已认证优先于照片存在性（审核后照片已清理）。
	if user.IdPhotoOtherVerified {
		return SecondDocStatusApproved, ""
	}
	var batch models.FaceCaptureBatch
	batchErr := db.Where("user_id = ? AND kind = ?", user.ID, faceCaptureKindSecondDoc).
		Order("submitted_at DESC").First(&batch).Error
	if batchErr != nil && batchErr != gorm.ErrRecordNotFound {
		log.Printf("[deriveSecondDocStatusAndReason] batch query failed for user %s: %v", user.ID, batchErr)
		batchErr = gorm.ErrRecordNotFound
	}
	// #3827：真实审核驳回优先于空照片（驳回后照片已清理仍保留 rejected + 原因）。
	if batchErr == nil && batch.Status == "rejected" {
		reason := ""
		if batch.RejectReason != nil {
			reason = strings.TrimSpace(*batch.RejectReason)
		}
		if !isInvalidatedFaceBatchReason(reason) {
			return SecondDocStatusRejected, reason
		}
	}
	if user.IdPhotoOther == nil || strings.TrimSpace(*user.IdPhotoOther) == "" {
		return SecondDocStatusNone, ""
	}
	if batchErr != nil {
		return SecondDocStatusUnverified, ""
	}
	switch batch.Status {
	case "pending":
		return SecondDocStatusPending, ""
	default:
		return SecondDocStatusUnverified, ""
	}
}

// #3876: 2027-01-01 五场景唯一判定（优先级命中即停）。
const (
	IdentityScenarioIncomplete       = 1 // 证件照不齐
	IdentityScenarioUnverified       = 2 // 身份证未认证
	IdentityScenarioSecondDocNone    = 3 // 仅第二证件照未提交
	IdentityScenarioSecondDocPending = 4 // 仅第二证件照未认证
	IdentityScenarioComplete         = 5 // 完成认证
)

const (
	IdentitySubstateNone = ""
	IdentitySubstate2A   = "2a" // 已上传未提交人脸/视频（草稿）
	IdentitySubstate2B   = "2b" // 已提交待审核
	IdentitySubstate2C   = "2c" // 真实驳回
)

// deriveIdentityScenario returns (scenario, substate, copyKey) using the single
// priority order from docs/cases/id-photos.md (2027-01-01 target semantics).
// face_verified=true is authoritative and survives #3827 post-review media purge.
func deriveIdentityScenario(db *gorm.DB, user *models.User) (int, string, string) {
	if user == nil {
		return IdentityScenarioIncomplete, IdentitySubstateNone, "identity_photos_incomplete"
	}
	if !user.FaceVerified {
		idStatus, _ := deriveIdVerifyStatusAndReason(db, user)
		if idStatus == IdVerifyStatusRejected && hasIdCardPair(user) {
			return IdentityScenarioUnverified, IdentitySubstate2C, "identity_review_rejected"
		}
		if !hasIdCardPair(user) {
			if idStatus == IdVerifyStatusRejected {
				return IdentityScenarioIncomplete, IdentitySubstateNone, "identity_review_rejected"
			}
			return IdentityScenarioIncomplete, IdentitySubstateNone, "identity_photos_incomplete"
		}
		if idStatus == IdVerifyStatusPendingReview || hasPendingFaceBatch(db, user.ID) {
			return IdentityScenarioUnverified, IdentitySubstate2B, "identity_review_pending"
		}
		return IdentityScenarioUnverified, IdentitySubstate2A, "identity_face_not_submitted"
	}
	if user.IdPhotoOtherVerified {
		return IdentityScenarioComplete, IdentitySubstateNone, "identity_verified"
	}
	secondStatus, _ := deriveSecondDocStatusAndReason(db, user)
	switch secondStatus {
	case SecondDocStatusNone:
		return IdentityScenarioSecondDocNone, IdentitySubstateNone, "second_doc_not_submitted"
	case SecondDocStatusPending:
		return IdentityScenarioSecondDocPending, IdentitySubstateNone, "second_doc_review_pending"
	case SecondDocStatusRejected:
		return IdentityScenarioSecondDocPending, IdentitySubstateNone, "second_doc_review_rejected"
	default:
		if user.IdPhotoOther != nil && strings.TrimSpace(*user.IdPhotoOther) != "" {
			return IdentityScenarioSecondDocPending, IdentitySubstateNone, "second_doc_not_verified"
		}
		return IdentityScenarioSecondDocNone, IdentitySubstateNone, "second_doc_not_submitted"
	}
}
