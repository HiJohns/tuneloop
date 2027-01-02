package handlers

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"log"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

type UserOnboardingHandler struct{}

func NewUserOnboardingHandler() *UserOnboardingHandler {
	return &UserOnboardingHandler{}
}

func (h *UserOnboardingHandler) GetOnboardingStatus(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		log.Printf("[GetOnboardingStatus] user sync failed: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户资料失败，请稍后重试"})
		return
	}

	var user models.User
	if err := db.Select("id, name, onboarding_completed").
		Where("id = ?", userID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}

	// #1983 阶段 2：余额 = 未过期批次 SUM（users.promo_points 快照已废弃）。
	promoBalance, _ := services.GetUserPointsBalance(db, user.ID)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"name":                 user.Name,
			"onboarding_completed": user.OnboardingCompleted,
			"promo_points":         promoBalance,
		},
	})
}

func (h *UserOnboardingHandler) CompleteOnboarding(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		log.Printf("[CompleteOnboarding] user sync failed: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户资料失败，请稍后重试"})
		return
	}

	var req struct {
		Name *string `json:"name"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err, bindmsg.ScopePerson)})
		return
	}

	updates := map[string]interface{}{
		"onboarding_completed": true,
		"updated_at":           time.Now(),
	}
	if req.Name != nil {
		updates["name"] = *req.Name
	}

	if err := db.Model(&models.User{}).Where("id = ?", userID).Updates(updates).Error; err != nil {
		log.Printf("[CompleteOnboarding] failed to complete onboarding: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "完成实名认证失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "实名认证已完成",
	})
}

func (h *UserOnboardingHandler) UploadIDPhoto(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		log.Printf("[UploadIDPhoto] user sync failed: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户资料失败，请稍后重试"})
		return
	}

	side := c.PostForm("side")
	if side != "front" && side != "back" && side != "other" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "证件照片方向无效，只能是正面、反面或其他"})
		return
	}

	// #2039: 第二证件（other）以身份证正反面已上传为前提（后端权威，防绕过）。
	// #3827: 已认证用户审核后正反面已清理，face_verified=true 时豁免该前置。
	if side == "other" {
		var u models.User
		if err := db.Select("id_photo_front, id_photo_back, face_verified").First(&u, "id = ?", userID).Error; err == nil {
			if !u.FaceVerified && (u.IdPhotoFront == nil || *u.IdPhotoFront == "" || u.IdPhotoBack == nil || *u.IdPhotoBack == "") {
				c.JSON(http.StatusForbidden, gin.H{
					"code":    40902,
					"message": "请先上传身份证正反面，再提交第二证件",
					"data":    gin.H{"reasons": []string{"no_id_photo"}},
				})
				return
			}
		}
	}

	// #3562: 提交/替换第二证件必须指定类型（student/teacher/work/other）。
	// 校验先于任何文件保存/DB 写入（零副作用）。介绍信 `intro_letter_url` 继续忽略。
	secondDocType := ""
	if side == "other" {
		secondDocType = strings.TrimSpace(c.PostForm("second_doc_type"))
		if !validSecondDocType(secondDocType) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": secondDocTypeRequiredMessage})
			return
		}
	}

	c.Request.ParseMultipartForm(10 << 20)
	file, err := c.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请先选择要上传的文件"})
		return
	}

	mimeType := file.Header.Get("Content-Type")
	if mimeType != "image/jpeg" && mimeType != "image/png" && mimeType != "image/webp" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "仅支持 JPEG、PNG、WebP 格式的图片"})
		return
	}

	if file.Size > 5*1024*1024 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "文件过大，最大支持 5MB"})
		return
	}

	ext := filepath.Ext(file.Filename)
	filename := fmt.Sprintf("id_photos/%s_%d%s", userID, time.Now().UnixNano(), ext)

	reader, err := file.Open()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50002, "message": "打开上传文件失败，请重新上传"})
		return
	}
	defer reader.Close()

	storage := services.NewMediaStorage()
	hasher := sha256.New()
	if err := storage.Upload(ctx, filename, io.TeeReader(reader, hasher), mimeType); err != nil {
		log.Printf("id photo upload failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50003, "message": "保存上传文件失败，请稍后重试"})
		return
	}
	contentSHA := hex.EncodeToString(hasher.Sum(nil))

	if err := services.NewMediaRegistry().RegisterAsset(ctx, filename, services.SourceTypeIDPhoto, userID, file.Size, "image", contentSHA); err != nil {
		log.Printf("[MediaRegistry] register id photo %s failed: %v", filename, err)
	}

	fileURL, _ := storage.GetURL(ctx, filename)
	if fileURL == "" {
		fileURL = fmt.Sprintf("/uploads/media/%s", filename)
	}

	// Persist the storage key to the user's profile (#1598). Save the raw
	// storage key so it can be re-resolved via GetURL later.
	col := "id_photo_front"
	if side == "back" {
		col = "id_photo_back"
	} else if side == "other" {
		col = "id_photo_other"
	}
	// Mark the previous id photo on this side as unreferenced before overwrite.
	var oldUser models.User
	var oldKey string
	if err := db.Select(col+", face_verified, tenant_id").Where("id = ?", userID).First(&oldUser).Error; err == nil {
		switch col {
		case "id_photo_front":
			if oldUser.IdPhotoFront != nil {
				oldKey = *oldUser.IdPhotoFront
			}
		case "id_photo_back":
			if oldUser.IdPhotoBack != nil {
				oldKey = *oldUser.IdPhotoBack
			}
		case "id_photo_other":
			if oldUser.IdPhotoOther != nil {
				oldKey = *oldUser.IdPhotoOther
			}
		}
		if oldKey != "" && oldKey != filename {
			if err := services.NewMediaRegistry().MarkUnreferenced(ctx, oldKey); err != nil {
				log.Printf("[MediaRegistry] mark old id photo %s unreferenced failed: %v", oldKey, err)
			}
		}
	}
	userTenantID := oldUser.TenantID
	if userTenantID == "" {
		userTenantID = middleware.GetTenantID(ctx)
	}
	// #3161: replacing an existing primary ID document invalidates the
	// real-name verification in the same transaction as the photo write.
	primaryReplaced := side != "other" && oldKey != ""
	if side == "other" {
		// #3876: unified second-doc cascade — save draft when primary not verified;
		// auto-create a single second_doc pending session only when verified.
		if err := db.Transaction(func(tx *gorm.DB) error {
			if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
				"id_photo_other": filename,
				"updated_at":     time.Now(),
			}).Error; err != nil {
				return err
			}
			return onSecondDocReplacedTx(tx, userID, userTenantID, secondDocType)
		}); err != nil {
			log.Printf("[IDPhoto] second-doc persist/cascade failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50004, "message": "保存照片记录失败，请稍后重试"})
			return
		}
		if oldKey != "" {
			notifySecondDocInvalidated(db, userTenantID, userID)
		}
	} else {
		// #3161/#3836/#3876: primary ID photo change keeps invalidation/cascade
		// in the same transaction; no kind=identity batch is enqueued anymore.
		if err := db.Transaction(func(tx *gorm.DB) error {
			if err := tx.Model(&models.User{}).Where("id = ?", userID).Update(col, filename).Error; err != nil {
				return err
			}
			if primaryReplaced {
				if err := invalidatePrimaryIdentity(tx, userID, userTenantID, side, "changed", oldUser.FaceVerified); err != nil {
					return err
				}
			} else if err := clearReviewTokenTx(tx, userID); err != nil {
				return err
			}
			return nil
		}); err != nil {
			log.Printf("id photo persist/cascade failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50004, "message": "保存照片记录失败，请稍后重试"})
			return
		}
		if primaryReplaced {
			notifyPrimaryIdentityInvalidated(db, userTenantID, userID)
		}
	}

	msg := "照片已上传"
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": msg,
		"data": gin.H{
			"url":  fileURL,
			"side": side,
		},
	})
}

// GetIdPhotos returns the current user's ID photo URLs (front + back + other).
func (h *UserOnboardingHandler) GetIdPhotos(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		log.Printf("[GetIdPhotos] user sync failed: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户资料失败，请稍后重试"})
		return
	}

	var user models.User
	if err := db.Select("id_photo_front, id_photo_back, id_photo_other").Where("id = ?", userID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}

	storage := services.NewMediaStorage()
	front := ""
	if user.IdPhotoFront != nil && *user.IdPhotoFront != "" {
		front, _ = storage.GetURL(ctx, *user.IdPhotoFront)
	}
	back := ""
	if user.IdPhotoBack != nil && *user.IdPhotoBack != "" {
		back, _ = storage.GetURL(ctx, *user.IdPhotoBack)
	}
	other := ""
	if user.IdPhotoOther != nil && *user.IdPhotoOther != "" {
		other, _ = storage.GetURL(ctx, *user.IdPhotoOther)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"front": front,
			"back":  back,
			"other": other,
		},
	})
}

// DeleteIdPhoto clears one side of the current user's ID photo.
func (h *UserOnboardingHandler) DeleteIdPhoto(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		log.Printf("[DeleteIdPhoto] user sync failed: %v", err.Error())
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户资料失败，请稍后重试"})
		return
	}

	side := c.Query("side")
	if side != "front" && side != "back" && side != "other" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "证件照片方向无效，只能是正面、反面或其他"})
		return
	}

	col := "id_photo_front"
	if side == "back" {
		col = "id_photo_back"
	} else if side == "other" {
		col = "id_photo_other"
	}
	var user models.User
	// #3825 D17: 删除第二证件且第一证件已认证时需一并清理保留的 id_photo_front。
	if err := db.Select("id_photo_front, id_photo_back, id_photo_other, face_verified, tenant_id").
		Where("id = ?", userID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}
	// #3561: rental guard must run before any file/DB/audit/notification side effect.
	if !guardUnreturnedRentalForDelete(c, db, userID, "DeleteIdPhoto") {
		return
	}
	var oldKey string
	switch col {
	case "id_photo_front":
		if user.IdPhotoFront != nil {
			oldKey = *user.IdPhotoFront
		}
	case "id_photo_back":
		if user.IdPhotoBack != nil {
			oldKey = *user.IdPhotoBack
		}
	case "id_photo_other":
		if user.IdPhotoOther != nil {
			oldKey = *user.IdPhotoOther
		}
	}
	userTenantID := user.TenantID
	if userTenantID == "" {
		userTenantID = middleware.GetTenantID(ctx)
	}
	updates := map[string]interface{}{col: ""}
	retainedFrontKey := ""
	if side == "other" {
		// #3825 D17: verified users deleting second doc also release retained front.
		if user.FaceVerified && user.IdPhotoFront != nil && strings.TrimSpace(*user.IdPhotoFront) != "" {
			retainedFrontKey = *user.IdPhotoFront
		}
	}
	primaryDeleted := side != "other" && oldKey != ""
	// #3561: DB changes are committed atomically before physical file removal.
	if err := db.Transaction(func(tx *gorm.DB) error {
		if side == "other" {
			return onSecondDocDeletedTx(tx, userID, userTenantID)
		}
		if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(updates).Error; err != nil {
			return err
		}
		if primaryDeleted {
			if err := invalidatePrimaryIdentity(tx, userID, userTenantID, side, "deleted", user.FaceVerified); err != nil {
				return err
			}
		} else if err := clearReviewTokenTx(tx, userID); err != nil {
			return err
		}
		return nil
	}); err != nil {
		log.Printf("[DeleteIdPhoto] clear/withdraw failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "删除照片失败，请稍后重试"})
		return
	}
	purgeKeys := make([]string, 0, 2)
	if oldKey != "" {
		purgeKeys = append(purgeKeys, oldKey)
	}
	if retainedFrontKey != "" && retainedFrontKey != oldKey {
		purgeKeys = append(purgeKeys, retainedFrontKey)
	}
	if len(purgeKeys) > 0 {
		storage := services.NewMediaStorage()
		for _, key := range purgeKeys {
			if err := storage.Delete(ctx, key); err != nil {
				log.Printf("[DeleteIdPhoto] failed to delete physical file %s: %v", key, err)
			}
			if err := services.NewMediaRegistry().MarkUnreferenced(ctx, key); err != nil {
				log.Printf("[MediaRegistry] mark id photo %s unreferenced failed: %v", key, err)
			}
		}
	}
	if side == "other" {
		if oldKey != "" {
			notifySecondDocInvalidated(db, userTenantID, userID)
		}
	} else if primaryDeleted {
		notifyPrimaryIdentityInvalidated(db, userTenantID, userID)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "已删除",
	})
}

// GetUserIdPhotos returns a user's ID photo URLs for staff identity
// verification (shipping/receiving/repair). Tenant isolation is enforced by
// checking the caller's org scope against the target user's org binding.
// GET /api/user/:userId/id-photos
func (h *UserOnboardingHandler) GetUserIdPhotos(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	role := middleware.GetBusinessRole(ctx)
	switch role {
	case middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember, middleware.BusinessRoleMerchantAdmin, middleware.BusinessRoleSystemAdmin:
		// staff or platform-level: allowed
	default:
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权查看该用户的证件照片"})
		return
	}

	targetID := c.Param("userId")
	var user models.User
	if err := db.Select("id_photo_front, id_photo_back").Where("id = ?", targetID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	storage := services.NewMediaStorage()
	front := ""
	if user.IdPhotoFront != nil && *user.IdPhotoFront != "" {
		front, _ = storage.GetURL(ctx, *user.IdPhotoFront)
	}
	back := ""
	if user.IdPhotoBack != nil && *user.IdPhotoBack != "" {
		back, _ = storage.GetURL(ctx, *user.IdPhotoBack)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"front": front,
			"back":  back,
		},
	})
}

// AdminUploadIDPhoto uploads an ID photo on behalf of a user (PC admin).
// POST /api/admin/user-management/:id/id-photo
func (h *UserOnboardingHandler) AdminUploadIDPhoto(c *gin.Context) {
	// Platform-level admin operation: exempt from tenant query scoping so
	// customers (empty tenant_id) can be located (see UserManagementHandler.platformDB).
	ctx := context.WithValue(c.Request.Context(), database.TenantIDKey, "")
	db := database.GetDB().WithContext(ctx)

	targetID := c.Param("id")
	var target models.User
	if err := db.Select("id").Where("id = ?", targetID).First(&target).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	side := c.PostForm("side")
	if side != "front" && side != "back" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "invalid side, must be front or back"})
		return
	}

	c.Request.ParseMultipartForm(10 << 20)
	file, err := c.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请先选择要上传的文件"})
		return
	}

	mimeType := file.Header.Get("Content-Type")
	if mimeType != "image/jpeg" && mimeType != "image/png" && mimeType != "image/webp" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "仅支持 JPEG、PNG、WebP 格式的图片"})
		return
	}

	if file.Size > 5*1024*1024 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "文件过大，最大支持 5MB"})
		return
	}

	ext := filepath.Ext(file.Filename)
	filename := fmt.Sprintf("id_photos/%s_%d%s", targetID, time.Now().UnixNano(), ext)

	reader, err := file.Open()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50002, "message": "打开上传文件失败，请重新上传"})
		return
	}
	defer reader.Close()

	storage := services.NewMediaStorage()
	hasher := sha256.New()
	if err := storage.Upload(ctx, filename, io.TeeReader(reader, hasher), mimeType); err != nil {
		log.Printf("admin id photo upload failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50003, "message": "保存上传文件失败，请稍后重试"})
		return
	}
	contentSHA := hex.EncodeToString(hasher.Sum(nil))

	if err := services.NewMediaRegistry().RegisterAsset(ctx, filename, services.SourceTypeIDPhoto, targetID, file.Size, "image", contentSHA); err != nil {
		log.Printf("[MediaRegistry] register id photo %s failed: %v", filename, err)
	}

	fileURL, _ := storage.GetURL(ctx, filename)
	if fileURL == "" {
		fileURL = fmt.Sprintf("/uploads/media/%s", filename)
	}

	col := "id_photo_front"
	if side == "back" {
		col = "id_photo_back"
	}
	// Mark the previous id photo on this side as unreferenced before overwrite.
	var oldUser models.User
	if err := db.Select("id_photo_front, id_photo_back, face_verified, tenant_id").
		Where("id = ?", targetID).First(&oldUser).Error; err != nil {
		log.Printf("admin id photo load old user failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50004, "message": "保存照片记录失败，请稍后重试"})
		return
	}
	var oldKey string
	if col == "id_photo_front" {
		if oldUser.IdPhotoFront != nil {
			oldKey = *oldUser.IdPhotoFront
		}
	} else {
		if oldUser.IdPhotoBack != nil {
			oldKey = *oldUser.IdPhotoBack
		}
	}
	if oldKey != "" && oldKey != filename {
		if err := services.NewMediaRegistry().MarkUnreferenced(ctx, oldKey); err != nil {
			log.Printf("[MediaRegistry] mark old id photo %s unreferenced failed: %v", oldKey, err)
		}
	}
	targetTenantID := oldUser.TenantID
	if targetTenantID == "" {
		targetTenantID = middleware.GetTenantID(ctx)
	}
	primaryReplaced := oldKey != ""
	// #3161/#3517/#3836: admin primary ID photo replacement uses the same
	// invalidation semantics as the customer endpoint; no kind=identity requeue.
	if err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.User{}).Where("id = ?", targetID).Update(col, filename).Error; err != nil {
			return err
		}
		if primaryReplaced {
			if err := invalidatePrimaryIdentity(tx, targetID, targetTenantID, side, "changed", oldUser.FaceVerified); err != nil {
				return err
			}
		} else if err := clearReviewTokenTx(tx, targetID); err != nil {
			return err
		}
		return nil
	}); err != nil {
		log.Printf("admin id photo persist/requeue failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50004, "message": "保存照片记录失败，请稍后重试"})
		return
	}
	if primaryReplaced {
		notifyPrimaryIdentityInvalidated(db, targetTenantID, targetID)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "上传成功",
		"data": gin.H{
			"url":  fileURL,
			"side": side,
		},
	})
}

// AdminDeleteIdPhoto clears one side of a user's ID photo (PC admin).
// DELETE /api/admin/user-management/:id/id-photo?side=front|back|other
func (h *UserOnboardingHandler) AdminDeleteIdPhoto(c *gin.Context) {
	// Platform-level admin operation: exempt from tenant query scoping
	// (see UserManagementHandler.platformDB).
	ctx := context.WithValue(c.Request.Context(), database.TenantIDKey, "")
	db := database.GetDB().WithContext(ctx)

	targetID := c.Param("id")
	var target models.User
	if err := db.Select("id").Where("id = ?", targetID).First(&target).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	side := c.Query("side")
	if side != "front" && side != "back" && side != "other" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "证件照片方向无效，只能是正面、反面或其他"})
		return
	}

	col := "id_photo_front"
	if side == "back" {
		col = "id_photo_back"
	} else if side == "other" {
		col = "id_photo_other"
	}
	var oldUser models.User
	if err := db.Select("id_photo_front, id_photo_back, id_photo_other, face_verified, tenant_id").
		Where("id = ?", targetID).First(&oldUser).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}
	// #3561: same rental guard as the user endpoint (admins must not bypass).
	if !guardUnreturnedRentalForDelete(c, db, targetID, "AdminDeleteIdPhoto") {
		return
	}
	var oldKey string
	switch col {
	case "id_photo_front":
		if oldUser.IdPhotoFront != nil {
			oldKey = *oldUser.IdPhotoFront
		}
	case "id_photo_back":
		if oldUser.IdPhotoBack != nil {
			oldKey = *oldUser.IdPhotoBack
		}
	case "id_photo_other":
		if oldUser.IdPhotoOther != nil {
			oldKey = *oldUser.IdPhotoOther
		}
	}
	targetTenantID := oldUser.TenantID
	if targetTenantID == "" {
		targetTenantID = middleware.GetTenantID(ctx)
	}
	primaryDeleted := side != "other" && oldKey != ""
	updates := map[string]interface{}{col: ""}
	retainedFrontKey := ""
	if side == "other" {
		// #3825 D17: verified users deleting second doc also release retained front.
		if oldUser.FaceVerified && oldUser.IdPhotoFront != nil && strings.TrimSpace(*oldUser.IdPhotoFront) != "" {
			retainedFrontKey = *oldUser.IdPhotoFront
		}
	}
	// #3561: DB changes are committed atomically before physical file removal.
	if err := db.Transaction(func(tx *gorm.DB) error {
		if side == "other" {
			return onSecondDocDeletedTx(tx, targetID, targetTenantID)
		}
		if err := tx.Model(&models.User{}).Where("id = ?", targetID).Updates(updates).Error; err != nil {
			return err
		}
		if primaryDeleted {
			if err := invalidatePrimaryIdentity(tx, targetID, targetTenantID, side, "deleted", oldUser.FaceVerified); err != nil {
				return err
			}
		} else if err := clearReviewTokenTx(tx, targetID); err != nil {
			return err
		}
		return nil
	}); err != nil {
		log.Printf("[AdminDeleteIdPhoto] clear/withdraw failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "删除照片失败，请稍后重试"})
		return
	}
	purgeKeys := make([]string, 0, 2)
	if oldKey != "" {
		purgeKeys = append(purgeKeys, oldKey)
	}
	if retainedFrontKey != "" && retainedFrontKey != oldKey {
		purgeKeys = append(purgeKeys, retainedFrontKey)
	}
	if len(purgeKeys) > 0 {
		storage := services.NewMediaStorage()
		for _, key := range purgeKeys {
			if err := storage.Delete(ctx, key); err != nil {
				log.Printf("[AdminDeleteIdPhoto] failed to delete physical file %s: %v", key, err)
			}
			if err := services.NewMediaRegistry().MarkUnreferenced(ctx, key); err != nil {
				log.Printf("[MediaRegistry] mark id photo %s unreferenced failed: %v", key, err)
			}
		}
	}
	if side == "other" {
		if oldKey != "" {
			notifySecondDocInvalidated(db, targetTenantID, targetID)
		}
	} else if primaryDeleted {
		notifyPrimaryIdentityInvalidated(db, targetTenantID, targetID)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "已删除",
	})
}
