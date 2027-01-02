package handlers

import (
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"

	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// AuditActionIdentityInvalidated is the audit action written when an already
// uploaded primary ID document (id card front/back) is replaced or deleted
// (#3161). Changing the document invalidates the face verification result.
const AuditActionIdentityInvalidated = "identity_invalidated"

const (
	identityInvalidationBatchRejectReason    = "证件已变更，请重新采集"
	identityInfoInvalidatedBatchRejectReason = "身份信息已变更，请重新采集"
	secondDocDeletedRejectReason             = "second document deleted"
	faceBatchResubmittedRejectReason         = "已重新提交"
	// #3876 merged-session automatic reasons (never shown as a real rejection).
	identityPrimaryDeletedRejectReason   = "identity_primary_deleted"
	mergedIntoPrimaryRejectReason        = "merged_into_primary_review"
	secondDocRequiresPrimaryRejectReason = "second_doc_requires_primary"
	identityLegacyCancelledRejectReason  = "identity_review_legacy_cancelled"
)

// faceBatchAutoRejectReasons are automatic/non-review rejection reasons that
// must never participate in status derivation (#3517/#3827/#3876).
func faceBatchAutoRejectReasons() []string {
	return []string{
		identityInvalidationBatchRejectReason,
		identityInfoInvalidatedBatchRejectReason,
		faceReviewEmptyMaterialRejectReason,
		secondDocDeletedRejectReason,
		faceBatchResubmittedRejectReason,
		identityPrimaryDeletedRejectReason,
		mergedIntoPrimaryRejectReason,
		secondDocRequiresPrimaryRejectReason,
		identityLegacyCancelledRejectReason,
		"证件照被管理员拒绝，请重新提交",
	}
}

// faceBatchExcludeInvalidatedPredicate excludes rejected batches whose
// reject_reason marks an automatic invalidation/withdrawal (not a real reviewer
// rejection). Built dynamically so all automatic reasons stay in lockstep.
var faceBatchExcludeInvalidatedPredicate = func() string {
	reasons := faceBatchAutoRejectReasons()
	placeholders := strings.TrimSuffix(strings.Repeat("?, ", len(reasons)), ", ")
	return "NOT (status = ? AND COALESCE(reject_reason, '') IN (" + placeholders + "))"
}()

func faceBatchExcludeInvalidatedArgs() []interface{} {
	args := make([]interface{}, 0, 1+len(faceBatchAutoRejectReasons()))
	args = append(args, "rejected")
	for _, reason := range faceBatchAutoRejectReasons() {
		args = append(args, reason)
	}
	return args
}

func isInvalidatedFaceBatchReason(reason string) bool {
	r := strings.TrimSpace(reason)
	for _, auto := range faceBatchAutoRejectReasons() {
		if r == auto {
			return true
		}
	}
	return false
}

func identityInvalidationReason(side, verb string) string {
	return fmt.Sprintf("id_photo_%s_%s", side, verb)
}

// normalizeAuditTenantID keeps audit_logs.tenant_id (uuid NOT NULL) valid for
// customer contexts that carry no tenant claim.
func normalizeAuditTenantID(tenantID string) string {
	if strings.TrimSpace(tenantID) == "" {
		return uuid.Nil.String()
	}
	return tenantID
}

// clearReviewTokenTx clears the review session token state for every pending
// session of a user. Called in the same transaction as any material change.
func clearReviewTokenTx(tx *gorm.DB, userID string) error {
	if err := tx.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", userID, "pending").
		Updates(map[string]interface{}{
			"review_session_token_hash": nil,
			"review_session_expires_at": nil,
			"review_opened_at":          nil,
			"reviewer_id":               nil,
		}).Error; err != nil {
		return fmt.Errorf("clear review token: %w", err)
	}
	return nil
}

// deleteFaceCaptureMediaForUserTx removes face-capture media_assets rows for a
// user during primary-identity invalidation (selfie/video must not survive).
func deleteFaceCaptureMediaForUserTx(tx *gorm.DB, userID string) error {
	if err := tx.Exec(`DELETE FROM media_assets
		WHERE source_type = ? AND source_id IN (
			SELECT id::text FROM face_capture_batches WHERE user_id = ?
		)`, services.SourceTypeFaceCapture, userID).Error; err != nil {
		return fmt.Errorf("delete face capture media: %w", err)
	}
	return nil
}

// purgeIdentityMediaTasks runs purge tasks after a transaction commit; failures
// are left pending for the scheduler and logged explicitly (never silent).
func purgeIdentityMediaTasks(ids []string) {
	for _, id := range ids {
		if strings.TrimSpace(id) == "" {
			continue
		}
		if err := services.PurgeIdentityMediaByTask(id); err != nil {
			log.Printf("[IdentityMediaPurge] deferred task=%s: %v", id, err)
		}
	}
}

// createFaceCapturePurgeTaskForUserTx creates a durable face_capture purge
// task inside the caller's transaction. It only ever includes face_capture
// media and a face_captures/{userID}/ prefix.
func createFaceCapturePurgeTaskForUserTx(tx *gorm.DB, userID, batchID, kind, idemKey string, now time.Time) (*models.IdentityMediaPurgeTask, error) {
	items, _, err := collectFaceCapturePurgeItems(tx, userID)
	if err != nil {
		return nil, fmt.Errorf("collect face capture items: %w", err)
	}
	payload, err := json.Marshal(items)
	if err != nil {
		return nil, fmt.Errorf("marshal face capture purge payload: %w", err)
	}
	if len(idemKey) > 120 {
		idemKey = idemKey[:120]
	}
	task := models.IdentityMediaPurgeTask{
		ID:             uuid.New().String(),
		IdempotencyKey: idemKey,
		UserID:         userID,
		Kind:           kind,
		PurgePrefix:    "face_captures/" + userID + "/",
		Payload:        string(payload),
		Status:         services.IdentityMediaPurgeStatusPending,
		CreatedAt:      now,
		UpdatedAt:      now,
	}
	if strings.TrimSpace(batchID) == "" {
		batchID = uuid.Nil.String()
	}
	task.BatchID = batchID
	if err := tx.Create(&task).Error; err != nil {
		return nil, fmt.Errorf("create face capture purge task: %w", err)
	}
	return &task, nil
}

// invalidatePrimaryIdentity clears the real-name verification state, cascades
// second-certificate verification, cancels every pending merged session, clears
// tokens, schedules face_capture media purge and writes the audit trail inside
// the caller's transaction (#3161/#3876/#3827). Returns created purge task IDs
// for post-commit execution.
func invalidatePrimaryIdentity(tx *gorm.DB, userID, tenantID, side, verb string, verifiedBefore bool) ([]string, error) {
	now := time.Now()
	if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"face_verified":      false,
		"face_verify_method": nil,
		"face_verified_at":   nil,
		// Second document photo/type are retained but certification is revoked.
		"id_photo_other_verified": false,
	}).Error; err != nil {
		return nil, fmt.Errorf("invalidate primary identity: clear verification: %w", err)
	}

	reason := identityInvalidationReason(side, verb)
	batchReason := identityInvalidationBatchRejectReason
	if verb == "deleted" {
		batchReason = identityPrimaryDeletedRejectReason
	}
	if err := tx.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", userID, "pending").
		Updates(map[string]interface{}{
			"status":                    "rejected",
			"reject_reason":             batchReason,
			"review_session_token_hash": nil,
			"review_session_expires_at": nil,
			"review_opened_at":          nil,
			"reviewer_id":               nil,
		}).Error; err != nil {
		return nil, fmt.Errorf("invalidate primary identity: %w", err)
	}
	purgeTask, err := createFaceCapturePurgeTaskForUserTx(tx, userID, "", "invalidation",
		fmt.Sprintf("invalidate:%s:%s:%d", userID, reason, now.UnixNano()), now)
	if err != nil {
		return nil, fmt.Errorf("invalidate primary identity: %w", err)
	}
	if err := deleteFaceCaptureMediaForUserTx(tx, userID); err != nil {
		return nil, fmt.Errorf("invalidate primary identity: %w", err)
	}

	raw, err := json.Marshal(map[string]interface{}{
		"reason":          reason,
		"side":            side,
		"verified_before": verifiedBefore,
	})
	if err != nil {
		return nil, fmt.Errorf("invalidate primary identity: marshal audit details: %w", err)
	}
	details := string(raw)
	if err := tx.Create(&models.AuditLog{
		ID:           uuid.New().String(),
		TenantID:     normalizeAuditTenantID(tenantID),
		UserID:       userID,
		Action:       AuditActionIdentityInvalidated,
		ResourceType: "user",
		ResourceID:   userID,
		Details:      &details,
		CreatedAt:    now,
	}).Error; err != nil {
		return nil, fmt.Errorf("invalidate primary identity: write audit log: %w", err)
	}
	return []string{purgeTask.ID}, nil
}

// rejectPendingFaceBatches rejects pending face batches while keeping pending
// second_doc batches untouched (#3314/#3517). It also clears review tokens on
// all pending sessions because identity information changed.
func rejectPendingFaceBatches(tx *gorm.DB, userID, reason string) error {
	if err := tx.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
			userID, "pending", faceCaptureKindSecondDoc).
		Updates(map[string]interface{}{
			"status":                    "rejected",
			"reject_reason":             reason,
			"review_session_token_hash": nil,
			"review_session_expires_at": nil,
			"review_opened_at":          nil,
			"reviewer_id":               nil,
		}).Error; err != nil {
		return fmt.Errorf("reject pending face batches: %w", err)
	}
	if err := clearReviewTokenTx(tx, userID); err != nil {
		return err
	}
	return nil
}

// onSecondDocDeletedTx applies the unified second-document delete cascade.
// It clears photo + type + verification, downgrades a pending merged session to
// primary-only, cancels a pending second-only session, and clears tokens.
// The caller handles physical file deletion and user notification.
func onSecondDocDeletedTx(tx *gorm.DB, userID, tenantID string) error {
	var u models.User
	if err := tx.Select("id, tenant_id, face_verified, id_photo_front, id_photo_other, id_photo_other_type").
		Where("id = ?", userID).First(&u).Error; err != nil {
		return fmt.Errorf("second doc delete: load user: %w", err)
	}
	if u.IdPhotoOther != nil && strings.TrimSpace(*u.IdPhotoOther) != "" {
		if _, err := services.ArchiveIdentityPhotoTx(tx, userID, "other", *u.IdPhotoOther, "id_photo_other_deleted", time.Now()); err != nil {
			return fmt.Errorf("second doc delete: archive other: %w", err)
		}
	}
	updates := map[string]interface{}{
		"id_photo_other":          "",
		"id_photo_other_type":     nil,
		"intro_letter_url":        nil,
		"id_photo_other_verified": false,
		"updated_at":              time.Now(),
	}
	if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(updates).Error; err != nil {
		return fmt.Errorf("second doc delete: update user: %w", err)
	}

	var pending []models.FaceCaptureBatch
	if err := tx.Where("user_id = ? AND status = ?", userID, "pending").Find(&pending).Error; err != nil {
		return fmt.Errorf("second doc delete: load pending sessions: %w", err)
	}
	for _, b := range pending {
		if b.Kind == faceCaptureKindSecondDoc {
			if err := tx.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
				"status":                    "rejected",
				"reject_reason":             secondDocDeletedRejectReason,
				"review_session_token_hash": nil,
				"review_session_expires_at": nil,
				"review_opened_at":          nil,
				"reviewer_id":               nil,
			}).Error; err != nil {
				return fmt.Errorf("second doc delete: cancel second session: %w", err)
			}
			continue
		}
		// Merged primary session: downgrade to primary-only, keep pending and materials.
		if err := tx.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
			"includes_second_doc":       false,
			"review_session_token_hash": nil,
			"review_session_expires_at": nil,
			"review_opened_at":          nil,
			"reviewer_id":               nil,
		}).Error; err != nil {
			return fmt.Errorf("second doc delete: downgrade merged session: %w", err)
		}
	}
	details, _ := json.Marshal(map[string]interface{}{
		"reason":          "id_photo_other_deleted",
		"cleared_type":    trimmedDeref(u.IdPhotoOtherType),
		"verified_before": false,
	})
	detailStr := string(details)
	if err := tx.Create(&models.AuditLog{
		ID:           uuid.New().String(),
		TenantID:     normalizeAuditTenantID(tenantID),
		UserID:       userID,
		Action:       "identity_second_doc_deleted",
		ResourceType: "user",
		ResourceID:   userID,
		Details:      &detailStr,
		CreatedAt:    time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("second doc delete: write audit: %w", err)
	}
	return nil
}

// onSecondDocReplacedTx applies the unified second-document replace/upload
// cascade. When primary is already verified it creates a single pending
// second_doc session (cancelling any old second_doc pending); when primary is
// not verified it only saves draft (no new pending session).
func onSecondDocReplacedTx(tx *gorm.DB, userID, tenantID, secondDocType string) error {
	var u models.User
	if err := tx.Select("id, tenant_id, face_verified, id_photo_other, id_photo_other_verified").
		Where("id = ?", userID).First(&u).Error; err != nil {
		return fmt.Errorf("second doc replace: load user: %w", err)
	}
	if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"id_photo_other_verified": false,
		"id_photo_other_type":     secondDocType,
		"updated_at":              time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("second doc replace: update user: %w", err)
	}

	var pending []models.FaceCaptureBatch
	if err := tx.Where("user_id = ? AND status = ?", userID, "pending").Find(&pending).Error; err != nil {
		return fmt.Errorf("second doc replace: load pending: %w", err)
	}
	mergedPending := false
	for _, b := range pending {
		if b.Kind != faceCaptureKindSecondDoc {
			// Existing merged primary session: include (or keep including) second doc,
			// clear token so reviewer must reopen with fresh materials.
			if err := tx.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
				"includes_second_doc":       true,
				"review_session_token_hash": nil,
				"review_session_expires_at": nil,
				"review_opened_at":          nil,
				"reviewer_id":               nil,
			}).Error; err != nil {
				return fmt.Errorf("second doc replace: update merged session: %w", err)
			}
			mergedPending = true
		} else {
			// Old second_doc pending is cancelled and will be superseded below.
			if err := tx.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
				"status":                    "rejected",
				"reject_reason":             faceBatchResubmittedRejectReason,
				"review_session_token_hash": nil,
				"review_session_expires_at": nil,
				"review_opened_at":          nil,
				"reviewer_id":               nil,
			}).Error; err != nil {
				return fmt.Errorf("second doc replace: cancel old second session: %w", err)
			}
		}
	}
	if !u.FaceVerified || mergedPending {
		if err := clearReviewTokenTx(tx, userID); err != nil {
			return err
		}
		return nil
	}
	// Primary verified: auto-create a single pending second_doc session.
	if err := tx.Create(&models.FaceCaptureBatch{
		ID:                uuid.New().String(),
		UserID:            userID,
		Status:            "pending",
		Kind:              faceCaptureKindSecondDoc,
		IncludesSecondDoc: true,
		SubmittedAt:       time.Now(),
		CreatedAt:         time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("second doc replace: create second session: %w", err)
	}
	details, _ := json.Marshal(map[string]interface{}{
		"reason":          "id_photo_other_changed",
		"second_doc_type": secondDocType,
	})
	detailStr := string(details)
	if err := tx.Create(&models.AuditLog{
		ID:           uuid.New().String(),
		TenantID:     normalizeAuditTenantID(tenantID),
		UserID:       userID,
		Action:       "identity_second_doc_changed",
		ResourceType: "user",
		ResourceID:   userID,
		Details:      &detailStr,
		CreatedAt:    time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("second doc replace: write audit: %w", err)
	}
	return nil
}

// latestIdentityInvalidationStrict returns the most recent primary-identity
// invalidation time and reason for a user; ok=false when never invalidated.
// Query failures are returned explicitly so callers that gate identities on it
// (face review approve guard, #3836) can fail closed.
func latestIdentityInvalidationStrict(db *gorm.DB, userID string) (time.Time, string, bool, error) {
	var log models.AuditLog
	if err := db.Where("user_id = ? AND action = ?", userID, AuditActionIdentityInvalidated).
		Order("created_at DESC").First(&log).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			return time.Time{}, "", false, nil
		}
		return time.Time{}, "", false, fmt.Errorf("latest identity invalidation: %w", err)
	}
	reason := ""
	if log.Details != nil && *log.Details != "" {
		var details struct {
			Reason string `json:"reason"`
		}
		if json.Unmarshal([]byte(*log.Details), &details) == nil {
			reason = details.Reason
		}
	}
	return log.CreatedAt, reason, true, nil
}

// latestIdentityInvalidation returns the most recent primary-identity
// invalidation time and reason for a user; ok=false when never invalidated.
// Read failures degrade to ok=false for read-only display paths; guard paths
// must use latestIdentityInvalidationStrict.
func latestIdentityInvalidation(db *gorm.DB, userID string) (time.Time, string, bool) {
	invalidatedAt, reason, ok, err := latestIdentityInvalidationStrict(db, userID)
	if err != nil {
		return time.Time{}, "", false
	}
	return invalidatedAt, reason, ok
}

func notifyPrimaryIdentityInvalidated(db *gorm.DB, tenantID, userID string) {
	services.NotifyCustomer(db, normalizeAuditTenantID(tenantID), userID, "id_verify",
		"证件已变更，需重新核身",
		"您的身份证照片已更新/删除，实名认证已失效。请重新完成实名核身后再下单；**已存在的订单不受影响**（支付、续期、归还、退款照常）。",
		userID, "user")
}

func notifySecondDocInvalidated(db *gorm.DB, tenantID, userID string) {
	services.NotifyCustomer(db, normalizeAuditTenantID(tenantID), userID, "id_verify",
		"第二证件已变更，需重新审核",
		"您的第二证件照已更新/删除，认证已失效。如需零押金或差额押金下单，请重新提交并等待审核；已存在的订单不受影响。",
		userID, "user")
}
