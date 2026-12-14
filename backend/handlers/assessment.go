package handlers

import (
	"log"
	"net/http"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// AssessmentHandler handles damage assessment related operations
type AssessmentHandler struct {
	db *gorm.DB
}

// NewAssessmentHandler creates a new assessment handler
func NewAssessmentHandler(db *gorm.DB) *AssessmentHandler {
	return &AssessmentHandler{db: db}
}

// GetAssessmentData returns outbound and return photos for comparison
func (h *AssessmentHandler) GetAssessmentData(c *gin.Context) {
	orderID := c.Param("id")

	// Fetch order with instrument and photos
	var order struct {
		ID           string    `json:"id"`
		UserID       string    `json:"user_id"`
		InstrumentID string    `json:"instrument_id"`
		StartDate    string    `json:"start_date"`
		EndDate      string    `json:"end_date"`
		Status       string    `json:"status"`
		CreatedAt    time.Time `json:"created_at"`
	}

	if err := h.db.Table("orders").Where("id = ? AND tenant_id = ?", orderID, middleware.GetTenantID(c.Request.Context())).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "订单不存在",
		})
		return
	}

	// Query instrument_media for shipping (outbound) photos
	var outboundMedia []models.InstrumentMedia
	h.db.Where("instrument_id = ? AND batch_type = ? AND file_type = ?",
		order.InstrumentID, "shipping", "image").
		Order("sort_order ASC").
		Find(&outboundMedia)

	// Query instrument_media for receiving/returning (return) photos
	var returnMedia []models.InstrumentMedia
	h.db.Where("instrument_id = ? AND batch_type IN ? AND file_type = ?",
		order.InstrumentID, []string{"receiving", "returning"}, "image").
		Order("sort_order ASC").
		Find(&returnMedia)

	outboundPhotos := make([]string, 0)
	for _, m := range outboundMedia {
		outboundPhotos = append(outboundPhotos, m.StorageKey)
	}

	returnPhotos := make([]string, 0)
	for _, m := range returnMedia {
		returnPhotos = append(returnPhotos, m.StorageKey)
	}

	damageLevel := "none"
	if order.Status == models.OrderStatusCompleted {
		damageLevel = "damaged"
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"outbound_condition": gin.H{
				"photos": outboundPhotos,
			},
			"return_condition": gin.H{
				"photos":       returnPhotos,
				"damage_level": damageLevel,
			},
			"assessment_status": "pending",
		},
	})
}

// SubmitAssessment submits damage assessment and optionally creates maintenance ticket
func (h *AssessmentHandler) SubmitAssessment(c *gin.Context) {
	orderID := c.Param("id")

	var req struct {
		HasDamage  bool   `json:"hasDamage"`
		Signature  string `json:"signature"`
		AssessedAt string `json:"assessedAt"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 40002 + bindmsg（整支即绑定失败，无业务支）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// Fetch order to get instrument ID
	var order struct {
		InstrumentID string `json:"instrument_id"`
		Status       string `json:"status"`
		OrgID        string `json:"org_id"`
	}

	if err := h.db.Table("orders").Where("id = ? AND tenant_id = ?", orderID, middleware.GetTenantID(c.Request.Context())).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "订单不存在",
		})
		return
	}

	// If has damage, update instrument status (#1886: legacy maintenance
	// ticket creation removed with the deprecated maintenance module)
	if req.HasDamage {
		// Update instrument status to maintenance + repair_pending
		instUpdates := map[string]interface{}{"stock_status": models.StockStatusMaintenance, "repair_status": "repair_pending"}
		// #1889: record where the instrument physically is so the acceptance
		// gate can verify the operator's site. Prefer the assessing operator's
		// site; fall back to the order's site.
		// #3233 W7: S2 resolves the tenant scope from the GORM statement context
		// (fail-closed when missing), so this caller must pass the request context
		// just like InspectReturn / AssessDamage do.
		opDB := h.db.WithContext(c.Request.Context())
		if siteID := resolveOperatorSiteID(opDB, middleware.GetUserID(c.Request.Context())); siteID != nil {
			instUpdates["current_site_id"] = *siteID
		} else if resolved := resolveSiteIDByOrg(opDB, order.OrgID); resolved != "" {
			// #2511/#2532: order.OrgID is an organization ID; resolve it to a
			// sites.id before writing, never write the org ID itself.
			instUpdates["current_site_id"] = resolved
		} else {
			// #1889/#2511/#2532: unresolvable → keep the existing value and WARN.
			log.Printf("[WARN] #2532: no site resolved for instrument %s entering repair (operator has no site membership; order org %q maps to no site)", order.InstrumentID, order.OrgID)
		}
		if err := h.db.Table("instruments").Where("id = ?", order.InstrumentID).
			Updates(instUpdates).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "更新乐器状态失败",
			})
			return
		}
	}

	// Update order status to assessed
	if err := h.db.Table("orders").Where("id = ?", orderID).Update("status", "assessed").Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "更新订单状态失败",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "定损结果已提交",
		"data": gin.H{
			"maintenance_ticket_created": req.HasDamage,
			"instrument_status_updated":  req.HasDamage,
		},
	})
}
