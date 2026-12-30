package handlers

import (
	"log"
	"net/http"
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

// SubmitQuote submits a repair quote (v3). Reads repair-request ID from path param :id.
func SubmitQuote(c *gin.Context) {
	repairRequestID := c.Param("id")
	if repairRequestID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "repair_request_id required"})
		return
	}

	var req struct {
		MaterialFee  float64 `json:"material_fee"`
		ServiceFee   float64 `json:"service_fee"`
		LogisticsFee float64 `json:"logistics_fee"`
		Duration     string  `json:"duration"`
		Comment      string  `json:"comment"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// Scan comment for sensitive content
	if req.Comment != "" {
		if services.HandleSensitiveQuote(repairRequestID, "", req.Comment) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "quote comment contains sensitive information"})
			return
		}
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	// #1881: only a repair_technician site member may quote; the quote is
	// attributed to their site.
	var reqModel models.RepairRequest
	if err := db.Where("id = ?", repairRequestID).First(&reqModel).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "repair request not found"})
		return
	}
	siteID := ""
	for _, m := range resolveOperatorSiteMemberships(db, userID) {
		// #3613：按成员有效角色集合判定（roles 优先，回退主角色），避免复合角色
		// （site_member + repair_technician）被主角色过滤拒绝。
		if hasSiteRole([]siteMembership{m}, m.SiteID, services.RoleRepairTechnician) {
			siteID = m.SiteID
			break
		}
	}
	// #2849 R2：商户级技师（无 site_members 行）可对本商户子树网点的维修请求报价，
	// 报价归属该请求的网点；跨商户仍被 merchantTechnicianCoversSite 拒绝。
	if siteID == "" && merchantTechnicianCoversSite(ctx, db, reqModel.SiteID) {
		siteID = reqModel.SiteID
	}
	if siteID == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "only repair technicians may submit quotes"})
		return
	}

	// Generate a unique quote number
	quoteNo := "Q" + uuid.New().String()[:8]

	quote := models.RepairQuote{
		ID:              uuid.New().String(),
		RepairRequestID: repairRequestID,
		SiteID:          siteID,
		WorkerID:        userID,
		QuoteNo:         quoteNo,
		MaterialFee:     models.FromYuan(req.MaterialFee),
		ServiceFee:      models.FromYuan(req.ServiceFee),
		LogisticsFee:    models.FromYuan(req.LogisticsFee),
		Duration:        req.Duration,
		Comment:         req.Comment,
		Status:          models.RepairQuotePending,
		CreatedAt:       time.Now(),
	}
	if err := db.Create(&quote).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create quote"})
		return
	}

	// Notify customer of new quote (reqModel loaded above for authorization)
	{
		var customerUser models.User
		if err := database.GetDB().Where("iam_sub = ?", reqModel.UserID).First(&customerUser).Error; err == nil {
			title := "收到新报价"
			content := "您的维修工单收到一份新报价，请查看并确认。"
			services.NotifyCustomer(db, reqModel.TenantID, customerUser.ID, "quote", title, content, repairRequestID, "repair_request")
		}
	}

	createRepairRecord(db, repairRequestID, userID, "quote_submitted", "师傅提交报价", nil)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": quote})
}

// ListQuotes lists quotes for a repair request with visibility filtering (v3).
func ListQuotes(c *gin.Context) {
	repairRequestID := c.Param("id")
	if repairRequestID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "repair_request_id required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)
	role := middleware.GetRole(ctx)

	var quotes []models.RepairQuote
	query := db.Where("repair_request_id = ?", repairRequestID)

	// Visibility filtering (v3):
	// - The repair request owner sees all quotes (with desensitization for controlled)
	// - Technicians see only quotes from their own site
	// - Cross-site quotes are invisible

	// Check if this is a controlled repair request (for desensitization)
	var repairReq models.RepairRequest
	isControlled := false
	if err := db.Where("id = ?", repairRequestID).First(&repairReq).Error; err == nil {
		isControlled = repairReq.MerchantType == models.MerchantTypeControlled
	}

	if role == "USER" {
		query.Find(&quotes)
	} else {
		// #1881 R7: staff/tech see only quotes from their own sites; no
		// memberships → empty list (never fall back to a cross-site listing).
		siteIDs := []string{}
		seen := map[string]struct{}{}
		for _, m := range resolveOperatorSiteMemberships(db, userID) {
			if _, ok := seen[m.SiteID]; ok {
				continue
			}
			seen[m.SiteID] = struct{}{}
			siteIDs = append(siteIDs, m.SiteID)
		}
		// #3613: 商户级技师（无 site_members 行）按本商户所属站点过滤；
		// 查询失败 fail-closed，不静默返回空集。
		merchantSiteIDs, err := merchantSiteIDsForTechnician(ctx, db)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询网点失败，请稍后重试"})
			return
		}
		for _, sid := range merchantSiteIDs {
			if _, ok := seen[sid]; ok {
				continue
			}
			seen[sid] = struct{}{}
			siteIDs = append(siteIDs, sid)
		}
		if len(siteIDs) == 0 {
			c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": []interface{}{}, "accepted_quote": nil}})
			return
		}
		query = query.Where("site_id IN ?", siteIDs)
		query.Find(&quotes)
	}

	// Server-side quote total (#1740): customers must never sum fees client-side.
	// Transit fees live on the repair's transit order (same source as the
	// detail endpoint's transit_service_fee/transit_logistics_fee).
	var transitOrder models.RepairTransitOrder
	db.Where("repair_request_id = ?", repairRequestID).Limit(1).Find(&transitOrder)
	var transitServiceFee, transitLogisticsFee models.Cents
	if transitOrder.TransitServiceFee != nil {
		transitServiceFee = *transitOrder.TransitServiceFee
	}
	if transitOrder.TransitLogisticsFee != nil {
		transitLogisticsFee = *transitOrder.TransitLogisticsFee
	}

	// Desensitize for controlled: strip worker/site identity for USER
	acceptedQuote := findAcceptedQuote(db, repairRequestID, "")
	if isControlled && role == "USER" {
		desensitized := make([]gin.H, len(quotes))
		for i, q := range quotes {
			desensitized[i] = gin.H{
				"id":            q.ID,
				"quote_no":      q.QuoteNo,
				"material_fee":  q.MaterialFee,
				"service_fee":   q.ServiceFee,
				"logistics_fee": q.LogisticsFee,
				"duration":      q.Duration,
				"comment":       q.Comment,
				"status":        q.Status,
				"created_at":    q.CreatedAt,
				"total_amount":  quoteTotalAmount(q, isControlled, transitServiceFee, transitLogisticsFee),
			}
		}
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": desensitized, "accepted_quote": acceptedQuote}})
		return
	}

	items := make([]gin.H, len(quotes))
	for i, q := range quotes {
		items[i] = gin.H{
			"id":                q.ID,
			"repair_request_id": q.RepairRequestID,
			"site_id":           q.SiteID,
			"worker_id":         q.WorkerID,
			"quote_no":          q.QuoteNo,
			"material_fee":      q.MaterialFee,
			"service_fee":       q.ServiceFee,
			"logistics_fee":     q.LogisticsFee,
			"duration":          q.Duration,
			"comment":           q.Comment,
			"is_renegotiation":  q.IsRenegotiation,
			"status":            q.Status,
			"created_at":        q.CreatedAt,
			"total_amount":      quoteTotalAmount(q, isControlled, transitServiceFee, transitLogisticsFee),
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": items, "accepted_quote": acceptedQuote}})
}

// quoteTotalAmount computes the customer-facing quote total server-side (#1740):
// material + service + logistics (+ transit service/logistics for controlled requests).
func quoteTotalAmount(q models.RepairQuote, isControlled bool, transitServiceFee, transitLogisticsFee models.Cents) models.Cents {
	total := q.MaterialFee + q.ServiceFee + q.LogisticsFee
	if isControlled {
		total += transitServiceFee + transitLogisticsFee
	}
	return total
}

// findAcceptedQuote returns the latest accepted quote of a repair request
// (or a specific quote id if excludeID is set), as a gin.H summary.
func findAcceptedQuote(db *gorm.DB, repairRequestID, excludeID string) gin.H {
	var q models.RepairQuote
	query := db.Where("repair_request_id = ? AND status = ?", repairRequestID, "accepted")
	if excludeID != "" {
		query = query.Where("id != ?", excludeID)
	}
	if err := query.Order("created_at DESC").First(&q).Error; err != nil {
		return nil
	}
	total := q.MaterialFee + q.ServiceFee + q.LogisticsFee
	return gin.H{
		"id":            q.ID,
		"quote_no":      q.QuoteNo,
		"material_fee":  q.MaterialFee,
		"service_fee":   q.ServiceFee,
		"logistics_fee": q.LogisticsFee,
		"total":         total,
		"status":        q.Status,
		"created_at":    q.CreatedAt,
	}
}

// AcceptQuote marks a quote as accepted and transitions the repair request (v3).
// Path params: :id = repair_request_id, :qid = quote_id
func AcceptQuote(c *gin.Context) {
	repairRequestID := c.Param("id")
	quoteID := c.Param("qid")
	if repairRequestID == "" || quoteID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "repair_request_id and quote_id required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	// #1880: only the reporter may accept a quote for their request
	var acceptReq models.RepairRequest
	if err := db.Where("id = ?", repairRequestID).First(&acceptReq).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "repair request not found"})
		return
	}
	if !isRepairRequestOwner(acceptReq, middleware.GetUserID(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "only the reporter can accept a quote"})
		return
	}

	var quote models.RepairQuote
	if err := db.Where("id = ? AND repair_request_id = ?", quoteID, repairRequestID).First(&quote).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "quote not found"})
		return
	}
	if quote.Status != models.RepairQuotePending {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "quote is not pending"})
		return
	}

	// Transaction: mark accepted, supersede others, set accepted_quote_id, transition status
	tx := db.Begin()

	// Mark this quote as accepted
	if err := tx.Model(&quote).Update("status", models.RepairQuoteAccepted).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to accept quote"})
		return
	}

	// Supersede all other pending quotes for this repair request
	tx.Model(&models.RepairQuote{}).
		Where("repair_request_id = ? AND id != ? AND status = ?", repairRequestID, quoteID, models.RepairQuotePending).
		Update("status", models.RepairQuoteSuperseded)

	updates := map[string]interface{}{
		"accepted_quote_id": quoteID,
		"status":            models.RepairReqStatusPendingPay,
	}

	// If controlled, record the winning quote's site as controlled_site_id
	if quote.SiteID != "" {
		updates["controlled_site_id"] = quote.SiteID
	}

	if err := tx.Model(&models.RepairRequest{}).Where("id = ?", repairRequestID).Updates(updates).Error; err != nil {
		tx.Rollback()
		log.Printf("[AcceptQuote] Failed to update repair request %s: %v", repairRequestID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update repair request"})
		return
	}

	tx.Commit()

	// Notify winning technician's site
	var reqModel models.RepairRequest
	if err := db.Where("id = ?", repairRequestID).First(&reqModel).Error; err == nil {
		if quote.SiteID != "" {
			title := "报价已被接受"
			content := "您的报价已被顾客接受，维修工单进入待付款状态。"
			services.NotifyTechniciansOfSite(db, reqModel.TenantID, quote.SiteID, "quote_accepted", title, content, repairRequestID, "repair_request")
		}
	}

	createRepairRecord(db, repairRequestID, middleware.GetUserID(ctx), "quote_accepted", "接受报价", nil)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "quote accepted"})
}
