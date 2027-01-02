package handlers

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"log"
	"net/http"
	"sort"
	"strings"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

const reviewSessionTTL = 15 * time.Minute

const reviewSessionStaleMessage = "证件材料已变化或审核会话已被其他窗口接管，请刷新后重试"

const reviewSessionStaleBusinessCode = 40904

func newReviewSessionToken() (plain, hash string, err error) {
	buf := make([]byte, 32)
	if _, err = rand.Read(buf); err != nil {
		return "", "", err
	}
	plain = hex.EncodeToString(buf)
	h := sha256.Sum256([]byte(plain))
	return plain, hex.EncodeToString(h[:]), nil
}

func hashReviewSessionToken(token string) string {
	h := sha256.Sum256([]byte(token))
	return hex.EncodeToString(h[:])
}

func reviewTargetLabel(batch models.FaceCaptureBatch, user *models.User) string {
	docType := ""
	if user != nil {
		docType = trimmedDeref(user.IdPhotoOtherType)
	}
	if batch.Kind == faceCaptureKindSecondDoc {
		if strings.TrimSpace(docType) == "" {
			return "第二证件（未指定类型）"
		}
		return secondDocTypeLabel(docType)
	}
	if batch.IncludesSecondDoc {
		return "身份证和" + secondDocTypeLabel(docType)
	}
	return "身份证"
}

// OpenSession handles POST /admin/face-review/:batchId/open.
// It issues a one-time session token (stored only as sha256) and returns the
// complete review data for the merged session.
func (h *FaceReviewHandler) OpenSession(c *gin.Context) {
	ctx := c.Request.Context()
	db := h.platformDB(c)
	operatorID := middleware.GetUserID(ctx)
	batchID := c.Param("batchId")

	var batch models.FaceCaptureBatch
	if err := db.Where("id = ? AND status = ?", batchID, "pending").First(&batch).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "batch not found or already reviewed"})
		return
	}
	if batch.Kind == IdentityReviewKind {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该批次为证件复审批次，不包含人脸采集素材，请重新完成人脸识别后审核"})
		return
	}

	var user models.User
	if err := db.Where("id = ?", batch.UserID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "user not found"})
		return
	}
	// Material validation (same predicate as queue).
	hasSecond := batch.Kind == faceCaptureKindSecondDoc || batch.IncludesSecondDoc
	if batch.Kind == faceCaptureKindSecondDoc {
		if user.IdPhotoOther == nil || strings.TrimSpace(*user.IdPhotoOther) == "" {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": faceReviewEmptyMaterialRejectReason})
			return
		}
	} else if (user.IdPhotoFront == nil || strings.TrimSpace(*user.IdPhotoFront) == "") &&
		(user.IdPhotoBack == nil || strings.TrimSpace(*user.IdPhotoBack) == "") {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": faceReviewEmptyMaterialRejectReason})
		return
	}
	if batch.Kind == faceCaptureKindSecondDoc && deriveIdVerifyStatus(db, &user) != IdVerifyStatusVerified {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40902,
			"message": "请先完成身份证照审核后再审核第二证件",
			"data":    gin.H{"reasons": []string{"first_doc_not_approved"}},
		})
		return
	}

	plain, hash, err := newReviewSessionToken()
	if err != nil {
		log.Printf("[FaceReview] generate session token failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建审核会话失败，请稍后重试"})
		return
	}
	now := time.Now()
	expires := now.Add(reviewSessionTTL)
	res := db.Model(&models.FaceCaptureBatch{}).
		Where("id = ? AND status = ?", batch.ID, "pending").
		Updates(map[string]interface{}{
			"review_session_token_hash": hash,
			"review_session_expires_at": expires,
			"reviewer_id":               operatorID,
			"review_opened_at":          now,
		})
	if res.Error != nil {
		log.Printf("[FaceReview] open session update failed for %s: %v", batch.ID, res.Error)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建审核会话失败，请稍后重试"})
		return
	}
	if res.RowsAffected != 1 {
		c.JSON(http.StatusConflict, gin.H{"code": reviewSessionStaleBusinessCode, "message": reviewSessionStaleMessage,
			"data": gin.H{"reasons": []string{"review_session_stale"}}})
		return
	}

	frontURL, backURL, otherURL := "", "", ""
	if user.IdPhotoFront != nil && *user.IdPhotoFront != "" {
		frontURL = resolveSelfieURL(ctx, *user.IdPhotoFront)
	}
	if user.IdPhotoBack != nil && *user.IdPhotoBack != "" {
		backURL = resolveSelfieURL(ctx, *user.IdPhotoBack)
	}
	if user.IdPhotoOther != nil && *user.IdPhotoOther != "" {
		otherURL = resolveSelfieURL(ctx, *user.IdPhotoOther)
	}
	idPhotos := make([]string, 0, 3)
	if batch.Kind == faceCaptureKindSecondDoc {
		if otherURL != "" {
			idPhotos = append(idPhotos, otherURL)
		}
	} else {
		if frontURL != "" {
			idPhotos = append(idPhotos, frontURL)
		}
		if backURL != "" {
			idPhotos = append(idPhotos, backURL)
		}
		if hasSecond && otherURL != "" {
			idPhotos = append(idPhotos, otherURL)
		}
	}
	assets, err := faceCaptureMediaAssets(db, batch.ID)
	if err != nil {
		log.Printf("[FaceReview] open session assets failed for %s: %v", batch.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加载审核素材失败，请稍后重试"})
		return
	}
	selfieURLs := make([]string, 0, len(assets))
	for _, a := range assets {
		selfieURLs = append(selfieURLs, resolveSelfieURL(ctx, a.StorageKey))
	}
	docType := trimmedDeref(user.IdPhotoOtherType)
	data := gin.H{
		"batch_id":              batch.ID,
		"user_id":               user.ID,
		"user_name":             user.Name,
		"session_token":         plain,
		"expires_at":            expires.Format(time.RFC3339),
		"ttl_seconds":           int(reviewSessionTTL.Seconds()),
		"kind":                  batch.Kind,
		"includes_second_doc":   hasSecond,
		"submitted_at":          batch.SubmittedAt.Format(time.RFC3339),
		"review_target":         reviewTargetLabel(batch, &user),
		"id_photo_front":        frontURL,
		"id_photo_back":         backURL,
		"id_photo_other":        otherURL,
		"id_photo_other_type":   docType,
		"second_doc_type":       docType,
		"second_doc_type_label": secondDocTypeLabel(docType),
		"id_photos":             idPhotos,
		"selfie_urls":           selfieURLs,
		"primary": gin.H{
			"id_photo_front": frontURL,
			"id_photo_back":  backURL,
			"selfie_urls":    selfieURLs,
		},
		"second_doc": gin.H{
			"photo":      otherURL,
			"type":       docType,
			"type_label": secondDocTypeLabel(docType),
		},
	}
	if userHasCompleteIDInfo(&user) {
		data["id_info_collected"] = true
		data["real_name"] = trimmedDeref(user.RealName)
		data["id_card_no_masked"] = maskIDCardNo(trimmedDeref(user.IdCardNo))
		data["id_card_expire"] = trimmedDeref(user.IdCardExpire)
		data["id_card_authority"] = trimmedDeref(user.IdCardAuthority)
		data["id_card_address"] = trimmedDeref(user.IdCardAddress)
	} else {
		data["id_info_collected"] = false
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": data})
}

// mergePurgeItems merges two purge item lists by normalized key (dedupe).
func mergePurgeItems(a, b []services.IdentityMediaPurgeItem) []services.IdentityMediaPurgeItem {
	m := map[string]services.IdentityMediaPurgeItem{}
	for _, it := range a {
		m[it.Key] = it
	}
	for _, it := range b {
		if _, ok := m[it.Key]; !ok {
			m[it.Key] = it
		}
	}
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]services.IdentityMediaPurgeItem, 0, len(keys))
	for _, k := range keys {
		out = append(out, m[k])
	}
	return out
}

// collectSecondDocPurgeItems builds id_photo purge entries for the second doc
// photo column for merged review transitions.
func collectSecondDocPurgeItems(db *gorm.DB, user models.User, includeFront bool) ([]services.IdentityMediaPurgeItem, []string, error) {
	synthBatch := models.FaceCaptureBatch{Kind: faceCaptureKindSecondDoc, UserID: user.ID}
	return collectIdentityMediaPurgeItems(db, user, synthBatch)
}

// ensure unused imports are referenced in this file.
var _ = database.IdentityCtx
