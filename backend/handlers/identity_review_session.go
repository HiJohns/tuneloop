package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// SubmitIdentityReview handles POST /user/identity/submit (#3876).
// Uploads stay as draft (no pending session); this explicit submit creates the
// single merged review session for the current user.
func SubmitIdentityReview(c *gin.Context) {
	ctx := c.Request.Context()
	iamSub := middleware.GetUserID(ctx)
	if iamSub == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40104, "message": "请先登录"})
		return
	}
	db := database.GetDB().WithContext(ctx)

	var user models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).
		Where("iam_sub = ?", iamSub).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}
	if user.FaceVerified {
		c.JSON(http.StatusConflict, gin.H{"code": 40903, "message": "已完成实名认证"})
		return
	}
	if user.IdPhotoFront == nil || strings.TrimSpace(*user.IdPhotoFront) == "" ||
		user.IdPhotoBack == nil || strings.TrimSpace(*user.IdPhotoBack) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先上传身份证正反面照片"})
		return
	}

	var draft models.FaceCaptureBatch
	if err := db.Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
		user.ID, "draft", faceCaptureKindSecondDoc).
		Order("submitted_at DESC").First(&draft).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先完成人脸采集"})
		return
	}
	var imageCount int64
	if err := db.Model(&models.MediaAsset{}).
		Where("source_type = ? AND source_id = ? AND file_type = ?", services.SourceTypeFaceCapture, draft.ID, "image").
		Count(&imageCount).Error; err != nil {
		log.Printf("[SubmitIdentityReview] asset count failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交失败，请稍后重试"})
		return
	}
	if imageCount == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先完成人脸采集"})
		return
	}

	includesSecond := user.IdPhotoOther != nil && strings.TrimSpace(*user.IdPhotoOther) != "" && !user.IdPhotoOtherVerified
	now := time.Now()
	err := db.Transaction(func(tx *gorm.DB) error {
		// Cancel all old pending sessions: second_doc ones with merged reason,
		// merged/legacy ones with resubmitted reason; clear tokens.
		if err := tx.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND status = ? AND kind = ?", user.ID, "pending", faceCaptureKindSecondDoc).
			Updates(map[string]interface{}{
				"status":                    "rejected",
				"reject_reason":             mergedIntoPrimaryRejectReason,
				"review_session_token_hash": nil,
				"review_session_expires_at": nil,
				"review_opened_at":          nil,
				"reviewer_id":               nil,
			}).Error; err != nil {
			return err
		}
		if err := tx.Model(&models.FaceCaptureBatch{}).
			Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate, user.ID, "pending", faceCaptureKindSecondDoc).
			Updates(map[string]interface{}{
				"status":                    "rejected",
				"reject_reason":             faceBatchResubmittedRejectReason,
				"review_session_token_hash": nil,
				"review_session_expires_at": nil,
				"review_opened_at":          nil,
				"reviewer_id":               nil,
			}).Error; err != nil {
			return err
		}
		updates := map[string]interface{}{
			"status":                    "pending",
			"kind":                      "registration",
			"includes_second_doc":       includesSecond,
			"submitted_at":              now,
			"reject_reason":             nil,
			"reviewed_by":               nil,
			"reviewed_at":               nil,
			"review_session_token_hash": nil,
			"review_session_expires_at": nil,
			"review_opened_at":          nil,
			"reviewer_id":               nil,
			"primary_decision":          nil,
			"second_doc_decision":       nil,
			"primary_reject_code":       nil,
			"primary_reject_reason":     nil,
			"second_doc_reject_code":    nil,
			"second_doc_reject_reason":  nil,
		}
		return tx.Model(&models.FaceCaptureBatch{}).Where("id = ? AND user_id = ?", draft.ID, user.ID).Updates(updates).Error
	})
	if err != nil {
		msg := strings.ToLower(err.Error())
		if strings.Contains(msg, "duplicate key") || strings.Contains(msg, "unique") || strings.Contains(msg, "uq_face_capture_batches_user_pending") {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "您已有待审核的实名认证申请，请勿重复提交"})
			return
		}
		log.Printf("[SubmitIdentityReview] submit failed for %s: %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交认证失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"batch_id":            draft.ID,
			"status":              "pending_review",
			"includes_second_doc": includesSecond,
			"scenario":            2,
			"scenario_substate":   "2b",
		},
	})
}

// NormalizeIdentityReviewSessions idempotently replays the 2027-01-01 migration
// normalization rules on startup (also covers runtime dirty data). It writes
// audit records, repairs invariant violations and notifies affected users once.
// Any DB error is returned so startup can fail closed (FATAL).
func NormalizeIdentityReviewSessions(db *gorm.DB) error {
	if db == nil {
		return errors.New("normalize identity review sessions: nil db")
	}
	now := time.Now()
	writeAudit := func(userID, tenantID, action string, details map[string]interface{}) error {
		raw, err := json.Marshal(details)
		if err != nil {
			return err
		}
		detailStr := string(raw)
		return db.Create(&models.AuditLog{
			ID:           uuid.New().String(),
			TenantID:     normalizeAuditTenantID(tenantID),
			UserID:       userID,
			Action:       action,
			ResourceType: "user",
			ResourceID:   userID,
			Details:      &detailStr,
			CreatedAt:    now,
		}).Error
	}
	tenantOf := func(userID string) string {
		var u models.User
		if err := db.Select("tenant_id").Where("id = ?", userID).First(&u).Error; err == nil {
			return u.TenantID
		}
		return ""
	}
	notifyAudit := func(batchID, userID, reason string) error {
		return writeAudit(userID, tenantOf(userID), "identity_review_migration", map[string]interface{}{
			"batch_id": batchID, "user_id": userID,
			"from_status": "pending", "to_status": "rejected", "reason": reason,
		})
	}

	// 1) cancel legacy kind=identity pending.
	var legacy []models.FaceCaptureBatch
	if err := db.Where("status = ? AND kind = ?", "pending", IdentityReviewKind).Find(&legacy).Error; err != nil {
		return fmt.Errorf("normalize: load legacy identity: %w", err)
	}
	for _, b := range legacy {
		if err := db.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
			"status": "rejected", "reject_reason": identityLegacyCancelledRejectReason,
			"review_session_token_hash": nil, "review_session_expires_at": nil,
		}).Error; err != nil {
			return fmt.Errorf("normalize: cancel legacy identity: %w", err)
		}
		if err := notifyAudit(b.ID, b.UserID, identityLegacyCancelledRejectReason); err != nil {
			return err
		}
	}

	// 2) cancel empty-material pending sessions.
	var emptyIDs []models.FaceCaptureBatch
	if err := db.Raw(`SELECT b.id, b.user_id, b.kind FROM face_capture_batches b
		JOIN users u ON u.id = b.user_id
		WHERE b.status = 'pending' AND (
			(b.kind = ? AND BTRIM(COALESCE(u.id_photo_other,''), E' \\t\\n\\r\\f\\v') = '')
			OR (b.kind IS DISTINCT FROM ? AND BTRIM(COALESCE(u.id_photo_front,''), E' \\t\\n\\r\\f\\v') = '' AND BTRIM(COALESCE(u.id_photo_back,''), E' \\t\\n\\r\\f\\v') = '')
		)`, faceCaptureKindSecondDoc, faceCaptureKindSecondDoc).Scan(&emptyIDs).Error; err != nil {
		return fmt.Errorf("normalize: load empty pending: %w", err)
	}
	for _, b := range emptyIDs {
		if err := db.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
			"status": "rejected", "reject_reason": faceReviewEmptyMaterialRejectReason,
			"review_session_token_hash": nil, "review_session_expires_at": nil,
		}).Error; err != nil {
			return fmt.Errorf("normalize: cancel empty pending: %w", err)
		}
		if err := notifyAudit(b.ID, b.UserID, faceReviewEmptyMaterialRejectReason); err != nil {
			return err
		}
	}

	// 3) cancel second_doc pending when primary is not verified.
	var secBad []models.FaceCaptureBatch
	if err := db.Raw(`SELECT b.id, b.user_id FROM face_capture_batches b
		JOIN users u ON u.id = b.user_id
		WHERE b.status = 'pending' AND b.kind = ? AND COALESCE(u.face_verified,FALSE) = FALSE
		  AND NOT EXISTS (SELECT 1 FROM face_capture_batches r WHERE r.user_id=b.user_id AND r.status='pending' AND r.kind='registration')`,
		faceCaptureKindSecondDoc).Scan(&secBad).Error; err != nil {
		return fmt.Errorf("normalize: load invalid second pending: %w", err)
	}
	for _, b := range secBad {
		if err := db.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
			"status": "rejected", "reject_reason": secondDocRequiresPrimaryRejectReason,
			"review_session_token_hash": nil, "review_session_expires_at": nil,
		}).Error; err != nil {
			return fmt.Errorf("normalize: cancel invalid second pending: %w", err)
		}
		if err := notifyAudit(b.ID, b.UserID, secondDocRequiresPrimaryRejectReason); err != nil {
			return err
		}
	}

	// 4) collapse multiple pending sessions per user.
	type pendingRow struct {
		ID     string
		UserID string
		Kind   string
	}
	var pending []pendingRow
	if err := db.Table("face_capture_batches").
		Select("id, user_id, kind").
		Where("status = ?", "pending").
		Order("user_id, CASE WHEN kind='registration' THEN 0 WHEN kind='second_doc' THEN 1 ELSE 2 END, submitted_at DESC, id").
		Scan(&pending).Error; err != nil {
		return fmt.Errorf("normalize: load pending: %w", err)
	}
	seen := map[string]bool{}
	for _, b := range pending {
		if !seen[b.UserID] {
			seen[b.UserID] = true
			continue
		}
		reason := faceBatchResubmittedRejectReason
		if b.Kind == faceCaptureKindSecondDoc {
			reason = mergedIntoPrimaryRejectReason
		}
		if err := db.Model(&models.FaceCaptureBatch{}).Where("id = ?", b.ID).Updates(map[string]interface{}{
			"status": "rejected", "reject_reason": reason,
			"review_session_token_hash": nil, "review_session_expires_at": nil,
		}).Error; err != nil {
			return fmt.Errorf("normalize: collapse pending: %w", err)
		}
		if err := notifyAudit(b.ID, b.UserID, reason); err != nil {
			return err
		}
	}

	// 5) mark includes_second_doc for surviving sessions.
	if err := db.Exec(`UPDATE face_capture_batches b
		SET includes_second_doc = TRUE
		FROM users u
		WHERE b.user_id = u.id AND b.status='pending' AND b.kind='registration'
		  AND BTRIM(COALESCE(u.id_photo_other,''), E' \\t\\n\\r\\f\\v') <> ''
		  AND COALESCE(u.id_photo_other_verified,FALSE) = FALSE`).Error; err != nil {
		return fmt.Errorf("normalize: mark merged pending: %w", err)
	}
	if err := db.Exec(`UPDATE face_capture_batches b
		SET includes_second_doc = TRUE
		FROM users u
		WHERE b.user_id = u.id AND b.status='pending' AND b.kind='second_doc' AND COALESCE(u.face_verified,FALSE)=TRUE`).Error; err != nil {
		return fmt.Errorf("normalize: mark second pending: %w", err)
	}

	// 6) repair id_photo_other_verified invariant violations.
	var violations []models.User
	if err := db.Raw(`SELECT u.id, u.tenant_id FROM users u
		WHERE u.id_photo_other_verified = TRUE AND (
			COALESCE(u.face_verified,FALSE) = FALSE
			OR (BTRIM(COALESCE(u.id_photo_other,''), E' \\t\\n\\r\\f\\v') = '' AND NOT EXISTS (
				SELECT 1 FROM face_capture_batches b
				WHERE b.user_id=u.id AND b.status='approved'
				  AND (b.kind=? OR b.second_doc_decision='accepted')
			))
		)`, faceCaptureKindSecondDoc).Scan(&violations).Error; err != nil {
		return fmt.Errorf("normalize: load invariant violations: %w", err)
	}
	for _, u := range violations {
		if err := db.Model(&models.User{}).Where("id = ?", u.ID).
			Update("id_photo_other_verified", false).Error; err != nil {
			return fmt.Errorf("normalize: repair invariant: %w", err)
		}
		if err := writeAudit(u.ID, u.TenantID, "identity_other_invariant_repaired", map[string]interface{}{
			"user_id": u.ID, "reason": "id_photo_other_verified_invariant",
		}); err != nil {
			return err
		}
	}

	// 6b) re-mark includes_second_doc after invariant repair so repaired
	// unverified second documents are included in the merged session.
	if err := db.Exec(`UPDATE face_capture_batches b
		SET includes_second_doc = TRUE
		FROM users u
		WHERE b.user_id = u.id AND b.status='pending' AND b.kind='registration'
		  AND BTRIM(COALESCE(u.id_photo_other,''), E' \\t\\n\\r\\f\\v') <> ''
		  AND COALESCE(u.id_photo_other_verified,FALSE) = FALSE`).Error; err != nil {
		return fmt.Errorf("normalize: re-mark merged pending: %w", err)
	}

	// 7) notify users affected by migration audits once.
	var affected []string
	if err := db.Table("audit_logs").
		Where("action = ?", "identity_review_migration").
		Distinct().Pluck("user_id", &affected).Error; err != nil {
		return fmt.Errorf("normalize: load affected users: %w", err)
	}
	for _, userID := range affected {
		if userID == "" {
			continue
		}
		var notified int64
		if err := db.Table("audit_logs").
			Where("action = ? AND user_id = ?", "identity_review_migration_notified", userID).
			Count(&notified).Error; err != nil {
			return fmt.Errorf("normalize: check notified: %w", err)
		}
		if notified > 0 {
			continue
		}
		var u models.User
		if err := db.Select("id, tenant_id").Where("id = ?", userID).First(&u).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				continue
			}
			return fmt.Errorf("normalize: load user for notify: %w", err)
		}
		notif := models.Notification{
			ID:         uuid.New().String(),
			TenantID:   normalizeAuditTenantID(u.TenantID),
			Audience:   models.NotificationAudienceCustomer,
			UserID:     userID,
			Type:       "id_verify",
			Title:      "实名认证申请状态已更新",
			Content:    "您的旧实名认证待审核申请已按新流程自动归一化，请前往「编辑资料」查看最新状态并按需重新提交。",
			RefID:      userID,
			RefType:    "user",
			ActionType: "info",
			Status:     "unread",
			CreatedAt:  now,
			UpdatedAt:  now,
		}
		if err := db.Omit("org_id").Create(&notif).Error; err != nil {
			return fmt.Errorf("normalize: create notification: %w", err)
		}
		if err := writeAudit(userID, u.TenantID, "identity_review_migration_notified", map[string]interface{}{
			"user_id": userID,
		}); err != nil {
			return err
		}
	}
	return nil
}

// ensure bindmsg is referenced (kept for future request validation errors).
var _ = bindmsg.ScopePerson
