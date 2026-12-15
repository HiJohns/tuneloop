package handlers

import (
	"fmt"
	"time"

	"tuneloop-backend/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// IdentityReviewKind is the face_capture_batches.kind for primary ID document
// re-review batches (#3166). Existing kinds are "registration" (default) and
// "second_doc"; "identity" marks a re-review triggered by replacing/uploading
// the primary ID card photos.
const IdentityReviewKind = "identity"

// requeueIdentityReview enqueues a kind=identity pending batch when a
// previously collected user's primary ID photos are complete again (#3166).
//
// Entry conditions (all required, otherwise a silent no-op without error):
//  1. the user has core ID info collected (real_name + id_card_no), so a
//     never-verified registration user keeps using the selfie flow;
//  2. both ID card sides (front + back) are present;
//  3. the user has no pending batch of any kind (single-pending invariant).
//
// A read/count/create failure is returned to the caller so the surrounding
// transaction fails explicitly (no half-written "photo changed, no batch"
// state).
func requeueIdentityReview(tx *gorm.DB, userID string) error {
	var u models.User
	if err := tx.Select("real_name, id_card_no, id_photo_front, id_photo_back").
		First(&u, "id = ?", userID).Error; err != nil {
		return fmt.Errorf("requeue identity review: load user %s: %w", userID, err)
	}
	if !userHasCoreIDInfo(&u) {
		return nil
	}
	front := ""
	if u.IdPhotoFront != nil {
		front = *u.IdPhotoFront
	}
	back := ""
	if u.IdPhotoBack != nil {
		back = *u.IdPhotoBack
	}
	if front == "" || back == "" {
		return nil
	}
	var pending int64
	if err := tx.Model(&models.FaceCaptureBatch{}).
		Where("user_id = ? AND status = ?", userID, "pending").
		Count(&pending).Error; err != nil {
		return fmt.Errorf("requeue identity review: count pending batches: %w", err)
	}
	if pending > 0 {
		return nil
	}
	now := time.Now()
	if err := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&models.FaceCaptureBatch{
		ID:          uuid.New().String(),
		UserID:      userID,
		Status:      "pending",
		Kind:        IdentityReviewKind,
		SubmittedAt: now,
		CreatedAt:   now,
	}).Error; err != nil {
		return fmt.Errorf("requeue identity review: create batch: %w", err)
	}
	return nil
}
