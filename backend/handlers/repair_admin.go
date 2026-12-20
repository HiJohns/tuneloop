package handlers

import (
	"encoding/json"
	"log"
	"net/http"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// ListMerchantRepairRequests returns repair work orders visible to the caller
// (#3656 Rev3: current-org context + scope param + page_size whitelist).
func ListMerchantRepairRequests(c *gin.Context) {
	ctx := c.Request.Context()
	authDB := database.GetDB().WithContext(ctx)
	db := authDB.WithContext(database.IdentityCtx(ctx))
	status := c.Query("status")

	scope := resolveRepairCallerScope(ctx, authDB)
	if len(scope.workScopes()) == 0 {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "当前账号无权执行此操作"})
		return
	}
	scopeName, statusCode, errCode, errMsg := parseRepairScopeParam(
		c.Query("scope"), scope.workScopes(), scope.defaultWorkScope(), "work", "")
	if statusCode != 0 {
		c.JSON(statusCode, gin.H{"code": errCode, "message": errMsg})
		return
	}
	pageSize, statusCode, errMsg := parseRepairPageSizeParam(c.Query("page_size"))
	if statusCode != 0 {
		c.JSON(statusCode, gin.H{"code": 40002, "message": errMsg})
		return
	}

	query := db.Model(&models.RepairRequest{}).Where("type <> ?", repairServiceTypeVal)
	query = applyWorkOrderScope(query, scope, scopeName)
	if status != "" {
		query = query.Where("status = ?", status)
	}
	if sp := c.Query("start"); sp != "" {
		if t, ok := parseTimeParam(sp); ok {
			query = query.Where("created_at >= ?", t)
		}
	}
	if ep := c.Query("end"); ep != "" {
		if t, ok := parseTimeParam(ep); ok {
			query = query.Where("created_at < ?", t)
		}
	}
	// #2168: 服务端分页 + total
	var total int64
	query.Count(&total)
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	if page < 1 {
		page = 1
	}

	var requests []models.RepairRequest
	query.Order("created_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&requests)

	// #1879: resolve display identifiers (instrument SN + site name)
	uiIDs := make([]string, 0, len(requests))
	siteIDs := make([]string, 0, len(requests))
	for _, r := range requests {
		if r.UserInstrumentID != "" {
			uiIDs = append(uiIDs, r.UserInstrumentID)
		}
		if r.SiteID != "" {
			siteIDs = append(siteIDs, r.SiteID)
		}
	}
	snMap := map[string]string{}
	if len(uiIDs) > 0 {
		var uis []models.UserInstrument
		db.Select("id, sn").Where("id IN ?", uiIDs).Find(&uis)
		for _, ui := range uis {
			snMap[ui.ID] = ui.SN
		}
	}
	siteNameMap := map[string]string{}
	if len(siteIDs) > 0 {
		var sites []models.Site
		db.Select("id, name").Where("id IN ?", siteIDs).Find(&sites)
		for _, s := range sites {
			siteNameMap[s.ID] = s.Name
		}
	}

	type merchantRepairItem struct {
		models.RepairRequest
		SN       string `json:"sn"`
		SiteName string `json:"site_name"`
	}
	result := make([]merchantRepairItem, len(requests))
	for i, r := range requests {
		result[i] = merchantRepairItem{RepairRequest: r, SN: snMap[r.UserInstrumentID], SiteName: siteNameMap[r.SiteID]}
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": result, "total": total, "page": page, "page_size": pageSize}})
}

// ListAppeals returns appeals for the current user or admin.
func ListAppeals(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)
	role := middleware.GetRole(c.Request.Context())

	var appeals []models.Appeal
	query := db.Model(&models.Appeal{})

	if role == "USER" {
		query = query.Where("appellant_id = ?", userID)
	} else {
		tenantID := middleware.GetTenantID(ctx)
		if tenantID != "" {
			query = query.Where("tenant_id = ?", tenantID)
		}
	}

	query.Order("created_at DESC").Find(&appeals)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": appeals}})
}

// CreateAppeal creates a new appeal.
func CreateAppeal(c *gin.Context) {
	var req struct {
		Category    string   `json:"category"`
		ObjectType  string   `json:"object_type"`
		ObjectID    string   `json:"object_id"`
		Description string   `json:"description"`
		Images      []string `json:"images"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)

	imagesJSON, _ := json.Marshal(req.Images)

	// #2260（S4/S7）：申诉归属 = 被申诉对象的**数据归属**（商户 org）；
	// 顾客（tid 空）创建时不得写空串（uuid 列会 22P02）；无法解析则用平台零 UUID 占位。
	anchor := "00000000-0000-0000-0000-000000000000"
	objOrg, objSite := "", ""
	switch req.ObjectType {
	case "repair_request":
		var rr models.RepairRequest
		if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Select("tenant_id, site_id").Where("id = ?", req.ObjectID).First(&rr).Error; err == nil && rr.TenantID != "" {
			anchor = rr.TenantID
			objSite = rr.SiteID
		}
	case "order":
		var od models.Order
		if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Select("tenant_id, org_id").Where("id = ?", req.ObjectID).First(&od).Error; err == nil && od.TenantID != "" {
			anchor = od.TenantID
			objOrg = od.OrgID
		}
	case "damage_report":
		var dr models.DamageReport
		if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Select("tenant_id").Where("id = ?", req.ObjectID).First(&dr).Error; err == nil && dr.TenantID != "" {
			anchor = dr.TenantID
		}
	}

	appeal := models.Appeal{
		ID:          uuid.New().String(),
		TenantID:    anchor,
		OrgID:       objOrg,
		SiteID:      objSite,
		AppellantID: userID,
		Category:    req.Category,
		ObjectType:  req.ObjectType,
		ObjectID:    req.ObjectID,
		Description: req.Description,
		Images:      string(imagesJSON),
		Status:      "open",
		CreatedAt:   time.Now(),
	}

	db := database.GetDB().WithContext(ctx)
	// org_id/site_id 为 uuid 列：空串会 22P02，空值需 Omit（同根修复）
	create := db
	var omit []string
	if appeal.OrgID == "" {
		omit = append(omit, "org_id")
	}
	if appeal.SiteID == "" {
		omit = append(omit, "site_id")
	}
	if len(omit) > 0 {
		create = create.Omit(omit...)
	}
	if err := create.Create(&appeal).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": appeal})
}

// CloseAppeal closes an appeal (admin only) and cascades to close linked repair request.
func CloseAppeal(c *gin.Context) {
	id := c.Param("id")
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "id required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	scopes := repairServiceTenantScope(ctx)

	var appeal models.Appeal
	if err := db.Where("id = ? AND tenant_id IN ?", id, scopes).First(&appeal).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "not found"})
		return
	}

	now := time.Now()
	appeal.Status = models.AppealStatusClosed
	appeal.ClosedAt = &now
	db.Save(&appeal)

	// Cascade: close linked repair request
	if appeal.ObjectType == "repair_request" && appeal.ObjectID != "" {
		db.Model(&models.RepairRequest{}).Where("id = ? AND tenant_id IN ?", appeal.ObjectID, scopes).
			Updates(map[string]interface{}{"status": models.RepairReqStatusClosed, "closed_at": now})
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "appeal closed"})
}

// ReviewAppeal allows a transit site employee to review and desensitize an appeal before forwarding.
// v3: only for controlled/partner path appeals; sets desensitized_description and transitions to reviewing.
func ReviewAppeal(c *gin.Context) {
	id := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	var req struct {
		DesensitizedDesc string `json:"desensitized_description" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	scopes := repairServiceTenantScope(ctx)

	var appeal models.Appeal
	if err := db.Where("id = ? AND tenant_id IN ?", id, scopes).First(&appeal).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "appeal not found"})
		return
	}

	if appeal.Status != models.AppealStatusPending {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "appeal is not in pending state"})
		return
	}

	appeal.Status = models.AppealStatusReviewing
	appeal.ReviewerID = userID
	appeal.DesensitizedDesc = req.DesensitizedDesc
	db.Save(&appeal)

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "appeal under review"})
}

// ForwardAppeal forwards a reviewed appeal to the controlled site admin, stripping user contact info.
// v3: sets forwarded_to, transitions to forwarded; controlled site admin can then close.
func ForwardAppeal(c *gin.Context) {
	id := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var req struct {
		ForwardedTo string `json:"forwarded_to" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	scopes := repairServiceTenantScope(ctx)

	var appeal models.Appeal
	if err := db.Where("id = ? AND tenant_id IN ?", id, scopes).First(&appeal).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "appeal not found"})
		return
	}

	if appeal.Status != models.AppealStatusReviewing {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "appeal is not under review"})
		return
	}

	appeal.Status = models.AppealStatusForwarded
	appeal.ForwardedTo = req.ForwardedTo
	db.Save(&appeal)

	// Cascade: notify the controlled site admin (placeholder, will use services.Notify in later integration)
	log.Printf("[ForwardAppeal] Forwarded appeal %s to controlled site admin %s", id, req.ForwardedTo)

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "appeal forwarded"})
}
