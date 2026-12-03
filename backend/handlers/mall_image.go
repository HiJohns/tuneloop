package handlers

import (
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

// MallImageHandler 商城页图片（#2210）——平台级全站配置，与租户无关。
// 读 = 公开 status='active'；写 = namespace_admin（mall_image:manage cus_perm）。
type MallImageHandler struct{}

func NewMallImageHandler() *MallImageHandler {
	return &MallImageHandler{}
}

func (h *MallImageHandler) ListMallImages(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var images []models.MallImage
	if err := db.Order("sort_order asc").Find(&images).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询商城图片失败"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data": gin.H{
			"list": images,
		},
	})
}

func (h *MallImageHandler) CreateMallImage(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var req struct {
		ImageURL  string `json:"image_url" binding:"required"`
		LinkURL   string `json:"link_url"`
		Title     string `json:"title"`
		SortOrder int    `json:"sort_order"`
		Status    string `json:"status"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	status := req.Status
	if status == "" {
		status = "active"
	}

	image := models.MallImage{
		ID:        uuid.New().String(),
		ImageURL:  req.ImageURL,
		LinkURL:   req.LinkURL,
		Title:     req.Title,
		SortOrder: req.SortOrder,
		Status:    status,
		CreatedAt: time.Now(),
		UpdatedAt: time.Now(),
	}
	if err := db.Create(&image).Error; err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[MallImage] create failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建商城图片失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data":    image,
	})
}

func (h *MallImageHandler) UpdateMallImage(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	id := c.Param("id")
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "商城图片编号不能为空"})
		return
	}

	var existing models.MallImage
	if err := db.Where("id = ?", id).First(&existing).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "商城图片不存在"})
		return
	}

	var req struct {
		ImageURL  string `json:"image_url"`
		LinkURL   string `json:"link_url"`
		Title     string `json:"title"`
		SortOrder *int   `json:"sort_order"`
		Status    string `json:"status"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	updates := map[string]interface{}{
		"updated_at": time.Now(),
	}
	if req.ImageURL != "" {
		updates["image_url"] = req.ImageURL
	}
	if req.LinkURL != "" {
		updates["link_url"] = req.LinkURL
	}
	if req.Title != "" {
		updates["title"] = req.Title
	}
	// #2210 R-1: 仅显式携带 sort_order 时写入，避免状态启停/编辑（不含该字段）把排序重置为 0。
	if req.SortOrder != nil {
		updates["sort_order"] = *req.SortOrder
	}
	if req.Status != "" {
		updates["status"] = req.Status
	}

	if err := db.Model(&existing).Updates(updates).Error; err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[MallImage] update failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新商城图片失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
	})
}

func (h *MallImageHandler) DeleteMallImage(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	id := c.Param("id")
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "商城图片编号不能为空"})
		return
	}

	var image models.MallImage
	if err := db.Where("id = ?", id).First(&image).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "商城图片不存在"})
		return
	}

	// Delete the uploaded file from disk
	if image.ImageURL != "" && strings.HasPrefix(image.ImageURL, "/uploads/media/") {
		key := strings.TrimPrefix(image.ImageURL, "/uploads/media/")
		filePath := filepath.Join("./uploads/media", key)
		if err := os.Remove(filePath); err != nil && !os.IsNotExist(err) {
			log.Printf("[MallImage] failed to delete file %s: %v", filePath, err)
		}
	}

	result := db.Where("id = ?", id).Delete(&image)
	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "商城图片不存在"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
	})
}

func (h *MallImageHandler) GetPublicMallImages(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var images []models.MallImage
	if err := db.Where("status = ?", "active").Order("sort_order asc").Find(&images).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询商城图片失败"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data": gin.H{
			"list": images,
		},
	})
}
