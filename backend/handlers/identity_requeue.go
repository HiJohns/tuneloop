package handlers

import (
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// IdentityReviewKind is the legacy face_capture_batches.kind for primary ID
// document re-review batches (#3166).
//
// #3836: legacy, never produced. Replacing/deleting the primary ID document
// now requires a fresh face capture; no kind=identity pending batch is created.
// The constant is kept so legacy rows can be cleaned up / identified.
const IdentityReviewKind = "identity"

// identityReviewSupersededRejectReason is the fixed reject_reason written when
// legacy pending kind=identity batches are withdrawn (#3836).
const identityReviewSupersededRejectReason = "证件复审已改为重新人脸核身，请重新完成人脸识别"

// WithdrawLegacyIdentityReviewBatches idempotently rejects legacy pending
// kind=identity batches (#3836). These batches never contain face-capture
// media and must not stay in the review queue or be approvable. Query/update
// failures are returned explicitly; repeated calls affect 0 rows and return no
// error.
func WithdrawLegacyIdentityReviewBatches(db *gorm.DB) (int64, error) {
	res := db.Model(&models.FaceCaptureBatch{}).
		Where("status = ? AND kind = ?", "pending", IdentityReviewKind).
		Updates(map[string]interface{}{
			"status":        "rejected",
			"reject_reason": identityReviewSupersededRejectReason,
		})
	if res.Error != nil {
		return 0, res.Error
	}
	return res.RowsAffected, nil
}
