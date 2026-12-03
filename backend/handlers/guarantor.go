package handlers

import (
	"log"
	"net/http"
	"os"
	"path/filepath"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services/tencentcloud"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// GuarantorHandler manages the current user's deposit guarantors (#1557).
// Registered in userOptionalAuth — customers have no tenant/org context.
type GuarantorHandler struct {
	ocrProvider tencentcloud.IDCardOCRProvider // injected for testability; nil → use env config
}

func NewGuarantorHandler(ocrProvider tencentcloud.IDCardOCRProvider) *GuarantorHandler {
	return &GuarantorHandler{ocrProvider: ocrProvider}
}

// ListGuarantors returns the current user's saved guarantors.
func (h *GuarantorHandler) ListGuarantors(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Guarantor] ensure local user failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户信息失败，请稍后重试"})
		return
	}

	var guarantors []models.Guarantor
	if err := db.Where("user_id = ?", userID).Order("created_at DESC").Find(&guarantors).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询担保人失败"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list": guarantors,
		},
	})
}

// CreateGuarantor saves a new guarantor for the current user.
// #1782: accepts id_card_no, id_photo_front, id_photo_back, other_cert_photo.
func (h *GuarantorHandler) CreateGuarantor(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Guarantor] ensure local user failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户信息失败，请稍后重试"})
		return
	}

	var req struct {
		Name           string `json:"name" binding:"required"`
		Phone          string `json:"phone" binding:"required"`
		Company        string `json:"company"`
		Title          string `json:"title"`
		Address        string `json:"address"`
		IDCardNo       string `json:"id_card_no" binding:"required"`
		IDPhotoFront   string `json:"id_photo_front" binding:"required"`
		IDPhotoBack    string `json:"id_photo_back" binding:"required"`
		OtherCertPhoto string `json:"other_cert_photo" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err, bindmsg.ScopePerson)})
		return
	}

	if len(req.IDCardNo) != 18 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "身份证号必须为18位"})
		return
	}

	g := models.Guarantor{
		ID:             uuid.New().String(),
		UserID:         userID,
		Name:           req.Name,
		Phone:          req.Phone,
		Company:        req.Company,
		Title:          req.Title,
		Address:        req.Address,
		IDCardNo:       req.IDCardNo,
		IDPhotoFront:   req.IDPhotoFront,
		IDPhotoBack:    req.IDPhotoBack,
		OtherCertPhoto: req.OtherCertPhoto,
		CreatedAt:      time.Now(),
	}
	if err := db.Create(&g).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "添加担保人失败"})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data":    g,
	})
}

// DeleteGuarantor removes a guarantor belonging to the current user.
func (h *GuarantorHandler) DeleteGuarantor(c *gin.Context) {
	ctx := c.Request.Context()
	guarantorID := c.Param("id")

	db := database.GetDB().WithContext(ctx)
	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Guarantor] ensure local user failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "同步用户信息失败，请稍后重试"})
		return
	}

	result := db.Where("id = ? AND user_id = ?", guarantorID, userID).Delete(&models.Guarantor{})
	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "担保人不存在"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
	})
}

// OCRIDCard performs ID card OCR on a previously uploaded image (#1782).
// POST /user/idcard-ocr { storage_key, side }
func (h *GuarantorHandler) OCRIDCard(c *gin.Context) {
	var req struct {
		StorageKey string `json:"storage_key" binding:"required"`
		Side       string `json:"side" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	if req.Side != "FRONT" && req.Side != "BACK" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "证件面别只能是正面或反面"})
		return
	}

	// Resolve local file path from storage_key
	imagePath := filepath.Join("uploads", "media", req.StorageKey)
	if _, err := os.Stat(imagePath); os.IsNotExist(err) {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到上传的图片"})
		return
	}

	provider := h.ocrProvider
	if provider == nil {
		cfg := tencentcloud.LoadConfig()
		if !cfg.Configured() {
			c.JSON(http.StatusOK, gin.H{
				"code":    20000,
				"data":    gin.H{"available": false},
				"message": "证件识别服务未配置",
			})
			return
		}
		provider = tencentcloud.NewRealOCRProvider(cfg)
	}
	info, err := provider.RecognizeIDCard(imagePath, req.Side)
	if err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Guarantor] OCR recognize failed: %v", err)
		// Return available:false on failure so frontend can degrade to manual
		c.JSON(http.StatusOK, gin.H{
			"code":    20000,
			"data":    gin.H{"available": false},
			"message": "证件识别失败，请手动填写信息",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"available":  true,
			"name":       info.Name,
			"sex":        info.Sex,
			"nation":     info.Nation,
			"birth":      info.Birth,
			"address":    info.Address,
			"id_num":     info.IdNum,
			"authority":  info.Authority,
			"valid_date": info.ValidDate,
			"warnings":   info.Warnings,
		},
	})
}
