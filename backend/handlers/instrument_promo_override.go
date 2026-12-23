package handlers

import (
	"net/http"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// resolveOverrideAnchor（#2260 / #3246 D7）：促销覆盖的归属 = **乐器商户 org**（数据归属）。
// 可见范围统一走 by-ID 哨兵 loadInstrumentForWrite（同租户越权 403、跨租户/不存在 404）。
// 返回 (anchor, scopeStatus)：仅 writeScopeOK 时 anchor 有效。
func resolveOverrideAnchor(c *gin.Context, db *gorm.DB, instrumentID string) (string, int) {
	ctx := c.Request.Context()
	loaded, scopeStatus := loadInstrumentForWrite(db, ctx, middleware.GetTenantID(ctx), instrumentID)
	if scopeStatus != writeScopeOK {
		return "", scopeStatus
	}
	if loaded.TenantID == "" {
		return "", writeScopeNotFound
	}
	return loaded.TenantID, writeScopeOK
}

func GetInstrumentPromoOverrides(c *gin.Context) {
	instrumentID := c.Param("id")
	if _, err := uuid.Parse(instrumentID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器编号不正确"})
		return
	}
	db := database.GetDB().WithContext(c.Request.Context())
	anchor, scopeStatus := resolveOverrideAnchor(c, db, instrumentID)
	switch scopeStatus {
	case writeScopeNotFound:
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	case writeScopeForbidden:
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权操作该乐器：超出当前账号的数据范围"})
		return
	}
	var overrides []models.InstrumentPromoOverride
	if err := db.Where("tenant_id = ? AND instrument_id = ?", anchor, instrumentID).Find(&overrides).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": overrides})
}

func UpdateInstrumentPromoOverride(c *gin.Context) {
	instrumentID := c.Param("id")
	if _, err := uuid.Parse(instrumentID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器编号不正确"})
		return
	}
	var req struct {
		OverrideType string  `json:"override_type" binding:"required"`
		Enabled      *bool   `json:"enabled"`
		Content      *string `json:"content"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if req.OverrideType != "discount" && req.OverrideType != "rebate" && req.OverrideType != "rent_to_own" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "推广类型必须是折扣、返利或租转售"})
		return
	}
	db := database.GetDB().WithContext(c.Request.Context())
	// #2260：归属 = 乐器商户 org（写入数据归属，不用操作者 tid）
	anchor, scopeStatus := resolveOverrideAnchor(c, db, instrumentID)
	switch scopeStatus {
	case writeScopeNotFound:
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	case writeScopeForbidden:
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权操作该乐器：超出当前账号的数据范围"})
		return
	}

	var existing models.InstrumentPromoOverride
	result := db.Where("tenant_id = ? AND instrument_id = ? AND override_type = ?", anchor, instrumentID, req.OverrideType).First(&existing)
	if result.Error != nil {
		override := models.InstrumentPromoOverride{
			TenantID:     anchor,
			InstrumentID: instrumentID,
			OverrideType: req.OverrideType,
		}
		if req.Enabled != nil {
			v := *req.Enabled
			override.Enabled = &v
		}
		if req.Content != nil {
			override.Content = *req.Content
		}
		if err := db.Create(&override).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": err.Error()})
			return
		}
	} else {
		// #1863 audit fix: only update fields explicitly provided — an omitted
		// content must NOT wipe the stored custom copy (PC switch sends
		// enabled-only). Empty string still resets to the default copy.
		updates := map[string]interface{}{}
		if req.Enabled != nil {
			updates["enabled"] = *req.Enabled
		}
		if req.Content != nil {
			updates["content"] = *req.Content
		}
		if len(updates) > 0 {
			if err := db.Model(&existing).Updates(updates).Error; err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": err.Error()})
				return
			}
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "updated"})
}
