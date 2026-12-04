package handlers

import (
	"encoding/json"
	"net/http"
	"path/filepath"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// TransitOrderReceive marks a transit order as arrived with photos.
func TransitOrderReceive(c *gin.Context) {
	id := c.Param("id")
	var req struct {
		Photos []string `json:"photos"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 40002 + bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if len(req.Photos) == 0 {
		// #2881：业务校验保持 40001 + 中文可行动文案（D5）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请至少上传一张照片"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	photosJSON, _ := json.Marshal(req.Photos)

	objectID := id
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)

	db.Model(&models.TransitOrder{}).Where("id = ?", id).Updates(map[string]interface{}{
		"status":        models.TransitOrderArrived,
		"unpack_photos": string(photosJSON),
		"updated_at":    time.Now(),
	})

	if len(req.Photos) > 0 {
		batchID := uuid.New().String()
		for i, url := range req.Photos {
			media := models.InstrumentMedia{
				TenantID:   tenantID,
				OrgID:      orgID,
				ObjectType: "transit_order",
				ObjectID:   &objectID,
				BatchID:    batchID,
				BatchType:  "relaying",
				FileName:   filepath.Base(url),
				FileType:   "image",
				StorageKey: url,
				IsDisplay:  false,
				SortOrder:  i,
			}
			db.Create(&media)
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "已确认收货"})
}

// TransitOrderRepack records repack info and marks as repacked.
func TransitOrderRepack(c *gin.Context) {
	id := c.Param("id")
	var req struct {
		Company string   `json:"company"`
		Number  string   `json:"number"`
		Photos  []string `json:"photos"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 40002 + bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if req.Number == "" {
		// #2881：业务校验保持 40001 + 中文可行动文案（D5）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请填写物流单号"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	photosJSON, _ := json.Marshal(req.Photos)

	objectID := id
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)

	db.Model(&models.TransitOrder{}).Where("id = ?", id).Updates(map[string]interface{}{
		"status":                 models.TransitOrderRepacked,
		"repack_company":         req.Company,
		"repack_tracking_number": req.Number,
		"unpack_photos":          string(photosJSON),
		"updated_at":             time.Now(),
	})

	if len(req.Photos) > 0 {
		batchID := uuid.New().String()
		for i, url := range req.Photos {
			media := models.InstrumentMedia{
				TenantID:   tenantID,
				OrgID:      orgID,
				ObjectType: "transit_order",
				ObjectID:   &objectID,
				BatchID:    batchID,
				BatchType:  "relaying",
				FileName:   filepath.Base(url),
				FileType:   "image",
				StorageKey: url,
				IsDisplay:  false,
				SortOrder:  i,
			}
			db.Create(&media)
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "已重新打包"})
}

// TransitOrderShip marks as shipped (final transit).
func TransitOrderShip(c *gin.Context) {
	id := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	db.Model(&models.TransitOrder{}).Where("id = ?", id).Updates(map[string]interface{}{
		"status":     models.TransitOrderShipped,
		"updated_at": time.Now(),
	})
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "已确认发货"})
}

// ListTransitOrders lists transit orders for a site.
func ListTransitOrders(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	query := db.Model(&models.TransitOrder{})
	if siteID := c.Query("site_id"); siteID != "" {
		query = query.Where("transit_site_id = ? OR controlled_site_id = ?", siteID, siteID)
	}
	if status := c.Query("status"); status != "" {
		query = query.Where("status = ?", status)
	}

	var orders []models.TransitOrder
	query.Order("created_at DESC").Find(&orders)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": orders}})
}
