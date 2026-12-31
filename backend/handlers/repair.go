package handlers

import (
	"context"
	"encoding/json"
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
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type RepairHandler struct{}

func NewRepairHandler() *RepairHandler {
	return &RepairHandler{}
}

// StartRepair transitions an instrument from repair_pending to repair_in_progress,
// setting the current user as the repair worker.
func (h *RepairHandler) StartRepair(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	var inst models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).First(&inst).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	if inst.RepairStatus != "repair_pending" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "instrument is not pending repair"})
		return
	}

	// If another worker is assigned, allow takeover
	if inst.RepairWorkerID != nil && *inst.RepairWorkerID != userID {
		// Allow takeover — caller has confirmed
	}

	if err := db.Model(&inst).Updates(map[string]interface{}{
		"repair_status":    "repair_in_progress",
		"repair_worker_id": userID,
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to start repair"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "repair started"})
}

// CompleteRepair transitions an instrument from repair_in_progress to repair_completed.
// Requires at least one repair record with photos (validated in #1104).
func (h *RepairHandler) CompleteRepair(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	var inst models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).First(&inst).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	if inst.RepairStatus != "repair_in_progress" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "instrument is not being repaired"})
		return
	}

	if inst.RepairWorkerID == nil || *inst.RepairWorkerID != userID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "only the assigned repair worker can complete"})
		return
	}

	// Verify at least one repair record with photos exists (#1875: photos is
	// JSONB — comparing it to '' raises a Postgres error, so use jsonb_typeof/
	// jsonb_array_length which are safe for any valid JSON value).
	var recordCount int64
	if err := db.Model(&models.RepairRecord{}).
		Where("instrument_id = ? AND worker_id = ?", instrumentID, userID).
		Where("photos IS NOT NULL AND jsonb_typeof(photos) = 'array' AND jsonb_array_length(photos) > 0").
		Count(&recordCount).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to verify repair records"})
		return
	}
	if recordCount == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "at least one photo record is required before completing"})
		return
	}

	if err := db.Model(&inst).Update("repair_status", "repair_completed").Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to complete repair"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "repair completed"})
}

// AcceptRepair transitions an instrument from repair_completed to available.
// Only staff belonging to the instrument's site can accept.
func (h *RepairHandler) AcceptRepair(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var inst models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).First(&inst).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	if inst.RepairStatus != "repair_completed" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "instrument is not repair_completed"})
		return
	}

	// #1882 R1: only staff of this instrument's site may accept, and the
	// assigned repair worker can never accept their own repair.
	userID := middleware.GetUserID(ctx)
	siteID := inst.CurrentSiteID
	if siteID == nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "instrument has no site"})
		return
	}
	memberships := resolveOperatorSiteMemberships(db, userID)
	if !hasSiteRole(memberships, siteID.String(), "site_admin", "site_member") &&
		!merchantTechnicianCoversSite(ctx, db, siteID.String()) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "only staff of this instrument's site can accept"})
		return
	}
	if inst.RepairWorkerID != nil && *inst.RepairWorkerID == userID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "the repair worker cannot accept their own repair"})
		return
	}

	if err := db.Model(&inst).Updates(map[string]interface{}{
		"stock_status":     "available",
		"repair_status":    nil,
		"repair_worker_id": nil,
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to accept repair"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "repair accepted, instrument is now available"})
}

// RejectRepair returns an instrument from repair_completed back to repair_in_progress
// with a required comment (stored via #1104 records API).
func (h *RepairHandler) RejectRepair(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	var req struct {
		Comment string `json:"comment"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if req.Comment == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写记录内容"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var inst models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).First(&inst).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	if inst.RepairStatus != "repair_completed" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "instrument is not repair_completed"})
		return
	}

	// #1882 R1: same site/role gate as accept; the repair worker cannot reject
	// their own repair either.
	userID := middleware.GetUserID(ctx)
	siteID := inst.CurrentSiteID
	if siteID == nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "instrument has no site"})
		return
	}
	memberships := resolveOperatorSiteMemberships(db, userID)
	if !hasSiteRole(memberships, siteID.String(), "site_admin", "site_member") {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "only staff of this instrument's site can reject"})
		return
	}
	if inst.RepairWorkerID != nil && *inst.RepairWorkerID == userID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "the repair worker cannot reject their own repair"})
		return
	}

	// #1882 R3: persist the rejection reason as a repair record
	record := models.RepairRecord{
		ID:           uuid.New().String(),
		InstrumentID: instrumentID,
		WorkerID:     userID,
		Comment:      "验收驳回：" + req.Comment,
		Photos:       "[]",
		CreatedAt:    time.Now(),
	}
	if err := db.Create(&record).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to record rejection reason"})
		return
	}

	if err := db.Model(&inst).Update("repair_status", "repair_in_progress").Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to reject repair"})
		return
	}

	log.Printf("[Repair] Rejected: instrument=%s comment=%q", instrumentID, req.Comment)

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "repair rejected, returned to in_progress"})
}

// TakeoverRepair sets the current user as the repair worker for an instrument
// that is repair_pending or repair_in_progress. Used when a worker takes over
// an existing repair from another worker.
func (h *RepairHandler) TakeoverRepair(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	var inst models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).First(&inst).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	if inst.RepairStatus != "repair_pending" && inst.RepairStatus != "repair_in_progress" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "instrument must be pending or in progress"})
		return
	}

	// #1882 R4: takeover is restricted to the instrument's site (no cross-site)
	siteID := inst.CurrentSiteID
	if siteID == nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "instrument has no site"})
		return
	}
	memberships := resolveOperatorSiteMemberships(db, userID)
	if !hasSiteRole(memberships, siteID.String(), "site_admin", "site_member", "repair_technician") &&
		!merchantTechnicianCoversSite(ctx, db, siteID.String()) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "you do not belong to this instrument's site"})
		return
	}

	if err := db.Model(&inst).Updates(map[string]interface{}{
		"repair_status":    "repair_in_progress",
		"repair_worker_id": userID,
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to takeover repair"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "repair taken over"})
}

// ReassignRepair changes the repair worker for an active repair.
// Intended for admin/manager use.
func (h *RepairHandler) ReassignRepair(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	var req struct {
		WorkerID string `json:"worker_id"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if req.WorkerID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择维修师傅"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var inst models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).First(&inst).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	if inst.RepairStatus != "repair_in_progress" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "instrument must be in progress"})
		return
	}

	// #1882 R5: only the instrument's site_admin may reassign; the target must
	// be a member of the same site.
	userID := middleware.GetUserID(ctx)
	siteID := inst.CurrentSiteID
	if siteID == nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "instrument has no site"})
		return
	}
	if !hasSiteRole(resolveOperatorSiteMemberships(db, userID), siteID.String(), "site_admin") {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "only site_admin can reassign"})
		return
	}
	if !hasSiteRole(resolveOperatorSiteMemberships(db, req.WorkerID), siteID.String(), "site_admin", "site_member", "repair_technician") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "worker is not a member of this instrument's site"})
		return
	}

	if err := db.Model(&inst).Update("repair_worker_id", req.WorkerID).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to reassign repair"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "repair reassigned"})
}

// AddRecord adds a repair record (comment + photos) to an instrument repair session.
func (h *RepairHandler) AddRecord(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	var req struct {
		Comment string   `json:"comment"`
		Photos  []string `json:"photos"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	// 显式范围：记录只能写入本租户的乐器
	var scoped int64
	if err := db.Model(&models.Instrument{}).Where("id = ? AND tenant_id = ?", instrumentID, middleware.GetTenantID(ctx)).Count(&scoped).Error; err != nil || scoped == 0 {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}
	photosJSON, _ := json.Marshal(req.Photos)

	record := models.RepairRecord{
		ID:           uuid.New().String(),
		InstrumentID: instrumentID,
		WorkerID:     userID,
		Comment:      req.Comment,
		Photos:       string(photosJSON),
		CreatedAt:    time.Now(),
	}
	if err := db.Create(&record).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create record"})
		return
	}

	if len(req.Photos) > 0 {
		tenantID := middleware.GetTenantID(ctx)
		orgID := middleware.GetOrgID(ctx)
		batchID := uuid.New().String()
		for i, url := range req.Photos {
			media := models.InstrumentMedia{
				TenantID:     tenantID,
				OrgID:        orgID,
				InstrumentID: &instrumentID,
				BatchID:      batchID,
				BatchType:    "repair",
				FileName:     filepath.Base(url),
				FileType:     "image",
				StorageKey:   url,
				IsDisplay:    false,
				SortOrder:    i,
			}
			db.Create(&media)
		}
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": record.ID}})
}

// ListRecords returns all repair records for an instrument, ordered by creation time.
func (h *RepairHandler) ListRecords(c *gin.Context) {
	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	// #2276：显式模式下必须先校验乐器归属（父对象授权）
	tenantID := middleware.GetTenantID(ctx)
	var instr models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, tenantID).First(&instr).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	var records []models.RepairRecord
	if err := db.Where("instrument_id = ?", instrumentID).Order("created_at ASC").Find(&records).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query records"})
		return
	}

	// (#1873) resolve worker display names (worker_id stores the IAM sub)
	workerIDs := make([]string, 0, len(records))
	for _, r := range records {
		if r.WorkerID != "" {
			workerIDs = append(workerIDs, r.WorkerID)
		}
	}
	workerNames := resolveUserNamesByIAMSub(ctx, db, instr.TenantID, workerIDs)

	recordList := make([]gin.H, len(records))
	for i, r := range records {
		recordList[i] = gin.H{
			"id":            r.ID,
			"instrument_id": r.InstrumentID,
			"worker_id":     r.WorkerID,
			"worker_name":   workerNames[r.WorkerID],
			"comment":       r.Comment,
			"photos":        r.Photos,
			"created_at":    r.CreatedAt,
		}
	}

	// (#1866): include latest damage report for context display
	var latestDamage models.DamageReport
	damageObj := interface{}(nil)
	if err := db.Where("instrument_id = ?", instrumentID).Order("created_at DESC").First(&latestDamage).Error; err == nil {
		damageObj = latestDamage
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"records": recordList, "damage": damageObj}})
}

// ListMyRepairs returns all repairs assigned to the current user.
func (h *RepairHandler) ListMyRepairs(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	var instruments []models.Instrument
	if err := db.Where("repair_worker_id = ? AND repair_status IS NOT NULL", userID).
		Order("updated_at DESC").Find(&instruments).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query repairs"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": instruments}})
}

// ListPendingRepairs returns repair_pending instruments at the operator's
// sites (#1882: site-scoped, no tenant-wide leak).
//
// #3258 D-7/E10：商户级技师（能力由 fn repair_technician 承载、且 oid==tid==商户根）
// 没有 site_members 行，但按商户范围可见本商户全部网点的待接单维修；普通网点成员
// 保持原有 site_members 语义（不得因商户级分支放大范围）。
func (h *RepairHandler) ListPendingRepairs(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	memberships := resolveOperatorSiteMemberships(db, userID)
	siteIDs := make([]string, 0, len(memberships))
	seen := make(map[string]struct{}, len(memberships)+4)
	for _, m := range memberships {
		if _, ok := seen[m.SiteID]; ok {
			continue
		}
		seen[m.SiteID] = struct{}{}
		siteIDs = append(siteIDs, m.SiteID)
	}
	// 商户级技师（无 site_members 行）可见本商户全部网点的待接单维修。
	// 判定复用 services.IsMerchantLevelTechnician 单点（D7），本函数不自己比较
	// 角色/功能角色字符串 —— 谓词口径只有一处。
	//
	// audit R1 M2：先做一次身份短路，再按 tenant_id 一次性取网点集合。
	// 旧实现对**每个网点**调用 merchantTechnicianCoversSite（每请求 N 次 SELECT），
	// 且未命中身份时也照查一遍；现在未命中直接跳过，命中只查一次。
	if services.IsMerchantLevelTechnician(middleware.GetFunctionalRoles(ctx), middleware.GetOrgID(ctx), middleware.GetTenantID(ctx)) {
		var tenantSiteIDs []string
		if err := db.Model(&models.Site{}).Where("tenant_id = ?", middleware.GetTenantID(ctx)).
			Pluck("id", &tenantSiteIDs).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询网点失败，请稍后重试"})
			return
		}
		for _, sid := range tenantSiteIDs {
			if _, ok := seen[sid]; ok {
				continue
			}
			seen[sid] = struct{}{}
			siteIDs = append(siteIDs, sid)
		}
	}
	if len(siteIDs) == 0 {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": []interface{}{}}})
		return
	}

	var instruments []models.Instrument
	if err := db.Where("current_site_id IN ? AND repair_status = ?", siteIDs, "repair_pending").
		Order("updated_at DESC").Find(&instruments).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query repairs"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": instruments}})
}

// ListAcceptanceRepairs returns repair_completed instruments at the operator's
// sites that await staff acceptance (#1892: without this list the acceptance
// handoff from technician to site staff had no discoverable entry point).
func (h *RepairHandler) ListAcceptanceRepairs(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	memberships := resolveOperatorSiteMemberships(db, userID)
	siteIDs := make([]string, 0, len(memberships))
	for _, m := range memberships {
		siteIDs = append(siteIDs, m.SiteID)
	}
	if len(siteIDs) == 0 {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": []interface{}{}}})
		return
	}

	var instruments []models.Instrument
	if err := db.Where("current_site_id IN ? AND repair_status = ?", siteIDs, "repair_completed").
		Order("updated_at DESC").Find(&instruments).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query repairs"})
		return
	}

	// Enrich with the assigned worker's display name, same as the instrument
	// detail payload (#1873). Best-effort: never fail the request.
	workerIDs := make([]string, 0, len(instruments))
	tenantByWorker := make(map[string]string, len(instruments))
	for _, inst := range instruments {
		if inst.RepairWorkerID != nil && *inst.RepairWorkerID != "" {
			workerIDs = append(workerIDs, *inst.RepairWorkerID)
			tenantByWorker[*inst.RepairWorkerID] = inst.TenantID
		}
	}
	names := loadDisplayNamesByIDsForRows(ctx, db, middleware.GetTenantID(ctx), displayAudience(ctx), workerIDs, tenantByWorker)

	type acceptanceItem struct {
		models.Instrument
		RepairWorkerName *string `json:"repair_worker_name"`
	}
	list := make([]acceptanceItem, 0, len(instruments))
	for _, inst := range instruments {
		item := acceptanceItem{Instrument: inst}
		if inst.RepairWorkerID != nil {
			if n := names[*inst.RepairWorkerID]; n != "" {
				item.RepairWorkerName = &n
			}
		}
		list = append(list, item)
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list}})
}

// siteMembership is one site_members row for an operator (#1882).
type siteMembership struct {
	SiteID string
	Role   string   // 主角色（兼容）
	Roles  []string // #2034 多重角色全集
}

// resolveOperatorSiteMemberships returns all site memberships for the operator
// (#1882): used for site- and role-scoped gating across the repair domain.
// Returns nil for unknown users or lookup failures.
//
// #3233 S2：结果必须限定在**本商户**（JWT tid = 商户 org）：跨商户的
// site_members 行不得参与 hasSiteRole 门禁。tid 为空且非平台级 → 返回 nil
// （与「无成员关系」同构，fail-closed）；平台级角色沿用既有「无租户过滤」。
func resolveOperatorSiteMemberships(db *gorm.DB, userID string) []siteMembership {
	if userID == "" {
		return nil
	}
	scopeTenant, platformWide := membershipScopeTenant(dbContext(db))
	if !platformWide && scopeTenant == "" {
		return nil
	}
	var localUser models.User
	if err := db.Select("id").Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		return nil
	}
	var members []models.SiteMember
	query := db.Where("user_id = ?", localUser.ID)
	if !platformWide {
		query = query.Where("site_id IN (SELECT id FROM sites WHERE tenant_id = ?)", scopeTenant)
	}
	if err := query.Order("created_at ASC").Find(&members).Error; err != nil {
		return nil
	}
	out := make([]siteMembership, 0, len(members))
	for _, m := range members {
		// #2034: 承载多重角色（Roles 优先，回退主 Role）
		// #3656 Rev3：不再把 JWT fn_roles 并入每条 site_members membership（防跨组织放大）；
		// 维修域能力改由 repairCallerScope 按当前登录组织关系单独判定。
		roles := make([]string, 0, len(m.EffectiveRoles())+1)
		for _, r := range m.EffectiveRoles() {
			roles = appendUniqueStrings(roles, normRoleCode(r))
		}
		if m.Role != "" {
			roles = appendUniqueStrings(roles, normRoleCode(m.Role))
		}
		out = append(out, siteMembership{SiteID: m.SiteID, Role: m.Role, Roles: roles})
	}
	return out
}

// merchantTechnicianCoversSite reports whether the caller is a merchant-level
// technician (#2849 D6/R2) whose merchant owns siteID.
//
// 商户级技师没有 site_members 行（方案 A：绑定商户根组织），因此所有以
// hasSiteRole 为门禁的网点动作都会把他们挡在外面。本谓词与 hasSiteRole 并列使用：
//   - 存量网点技师 / 网点员工：hasSiteRole 命中，行为不变；
//   - 商户级技师：仅当网点属于本商户（sites.tenant_id == JWT tid）时放行，
//     跨商户一律拒绝（R2 负例）。
//
// 判定复用 services.IsMerchantLevelTechnician 单点（D7），此处不再比较角色字符串。
// #3257 D-12：该谓词按**功能角色**（fn 含 repair_technician）判定，关系角色已是 STAFF。
func merchantTechnicianCoversSite(ctx context.Context, db *gorm.DB, siteID string) bool {
	if !services.IsMerchantLevelTechnician(middleware.GetFunctionalRoles(ctx), middleware.GetOrgID(ctx), middleware.GetTenantID(ctx)) {
		return false
	}
	siteID = strings.TrimSpace(siteID)
	if siteID == "" {
		return false
	}
	var site models.Site
	if err := db.Where("id = ?", siteID).First(&site).Error; err != nil {
		return false
	}
	return site.TenantID != "" && site.TenantID == middleware.GetTenantID(ctx)
}

// hasSiteRole reports whether the memberships grant one of roles at siteID.
func hasSiteRole(memberships []siteMembership, siteID string, roles ...string) bool {
	for _, m := range memberships {
		if m.SiteID != siteID {
			continue
		}
		effective := m.Roles
		if len(effective) == 0 && m.Role != "" {
			effective = []string{m.Role}
		}
		for _, r := range roles {
			for _, er := range effective {
				if er == r {
					return true
				}
			}
		}
	}
	return false
}

// resolveOperatorSiteID returns the site the operator belongs to (first
// site_members row, oldest first). Used when an instrument enters the repair
// flow so the acceptance gate has a site to check (#1889). Returns nil when
// the operator has no site membership — callers fall back to the order's site.
func resolveOperatorSiteID(db *gorm.DB, userID string) *string {
	memberships := resolveOperatorSiteMemberships(db, userID)
	if len(memberships) == 0 {
		return nil
	}
	siteID := memberships[0].SiteID
	if siteID == "" {
		return nil
	}
	return &siteID
}
