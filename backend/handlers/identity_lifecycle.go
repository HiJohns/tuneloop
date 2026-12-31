package handlers

import (
	"encoding/json"
	"fmt"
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
)

// faceBatchAutoRejectReasons are automatic/non-review rejection reasons that
// must never participate in status derivation (#3517/#3827).
func faceBatchAutoRejectReasons() []string {
	return []string{
		identityInvalidationBatchRejectReason,
		identityInfoInvalidatedBatchRejectReason,
		faceReviewEmptyMaterialRejectReason,
		secondDocDeletedRejectReason,
		faceBatchResubmittedRejectReason,
	}
}

// faceBatchExcludeInvalidatedPredicate excludes rejected batches whose
// reject_reason marks an automatic invalidation/withdrawal (not a real reviewer
// rejection). Kept as a shared SQL fragment so single and bulk derivation
// stay in lockstep (#3517/#3827).
const faceBatchExcludeInvalidatedPredicate = "NOT (status = ? AND COALESCE(reject_reason, '') IN (?, ?, ?, ?, ?))"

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

// invalidatePrimaryIdentity clears the real-name verification state and writes
// the audit trail inside the caller's transaction (#3161). Any failure rolls the
// whole upload/delete back so a changed photo can never keep an old verified
// flag. It also rejects pending registration capture batches so staff cannot
// approve an old selfie batch after the document changed.
func invalidatePrimaryIdentity(tx *gorm.DB, userID, tenantID, side, verb string, verifiedBefore bool) error {
	if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"face_verified":      false,
		"face_verify_method": nil,
		"face_verified_at":   nil,
	}).Error; err != nil {
		return fmt.Errorf("invalidate primary identity: clear verification: %w", err)
	}

	if err := rejectPendingFaceBatches(tx, userID, identityInvalidationBatchRejectReason); err != nil {
		return fmt.Errorf("invalidate primary identity: %w", err)
	}

	reason := identityInvalidationReason(side, verb)
	raw, err := json.Marshal(map[string]interface{}{
		"reason":          reason,
		"side":            side,
		"verified_before": verifiedBefore,
	})
	if err != nil {
		return fmt.Errorf("invalidate primary identity: marshal audit details: %w", err)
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
		CreatedAt:    time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("invalidate primary identity: write audit log: %w", err)
	}
	return nil
}

// rejectPendingFaceBatches rejects pending face batches while keeping pending
// second_doc batches untouched (#3314/#3517).
func rejectPendingFaceBatches(tx *gorm.DB, userID, reason string) error {
	if err := tx.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
			userID, "pending", faceCaptureKindSecondDoc).
		Updates(map[string]interface{}{"status": "rejected", "reject_reason": reason}).Error; err != nil {
		return fmt.Errorf("reject pending face batches: %w", err)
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
