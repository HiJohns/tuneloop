package handlers

// #3656 Rev3：维修师在 PC 认领未分配工单（单条条件 UPDATE 保并发）。
// 路由：POST /api/repair-requests/:id/claim（authRequired + ExplicitTenantScope）。

import (
	"net/http"
	"strings"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
)

// ClaimRepairRequest POST /api/repair-requests/:id/claim
func ClaimRepairRequest(c *gin.Context) {
	ctx := c.Request.Context()
	authDB := database.GetDB().WithContext(ctx)
	db := authDB.WithContext(database.IdentityCtx(ctx))
	scope := resolveRepairCallerScope(ctx, authDB)
	if !scope.canClaim() {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "当前账号无权执行此操作"})
		return
	}
	id := strings.TrimSpace(c.Param("id"))
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "id is required"})
		return
	}

	var req models.RepairRequest
	if err := db.Where("id = ? AND type <> ?", id, repairServiceTypeVal).First(&req).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "工单不存在"})
		return
	}
	if !merchantRangeAllows(scope, req) {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "工单不存在"})
		return
	}

	ids := scopeIdentityIDs(scope)
	worker := ""
	if req.WorkerID != nil {
		worker = strings.TrimSpace(*req.WorkerID)
	}
	if worker != "" && repairStringInList(ids, worker) {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
			"id": req.ID, "worker_id": worker, "status": req.Status,
		}})
		return
	}
	if req.Status == models.RepairReqStatusClosed || req.Status == models.RepairReqStatusCancelled {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "工单已结束，无法认领"})
		return
	}
	if worker != "" {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "工单已被其他维修师认领"})
		return
	}

	assignee := scope.Sub
	if assignee == "" {
		assignee = scope.LocalUserID
	}
	now := time.Now()
	result := db.Model(&models.RepairRequest{}).
		Where("id = ? AND type <> ?", id, repairServiceTypeVal).
		Where("(worker_id IS NULL OR CAST(worker_id AS TEXT) = '')").
		Where("status NOT IN ?", []string{models.RepairReqStatusClosed, models.RepairReqStatusCancelled}).
		Updates(map[string]interface{}{"worker_id": assignee, "updated_at": now})
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "认领失败，请稍后重试"})
		return
	}
	if result.RowsAffected == 0 {
		var latest models.RepairRequest
		if err := db.Where("id = ? AND type <> ?", id, repairServiceTypeVal).First(&latest).Error; err != nil {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "工单不存在"})
			return
		}
		latestWorker := ""
		if latest.WorkerID != nil {
			latestWorker = strings.TrimSpace(*latest.WorkerID)
		}
		if latestWorker != "" && repairStringInList(ids, latestWorker) {
			c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
				"id": latest.ID, "worker_id": latestWorker, "status": latest.Status,
			}})
			return
		}
		if latest.Status == models.RepairReqStatusClosed || latest.Status == models.RepairReqStatusCancelled {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "工单已结束，无法认领"})
			return
		}
		if latestWorker != "" {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "工单已被其他维修师认领"})
			return
		}
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "认领失败，请刷新后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"id": req.ID, "worker_id": assignee, "status": req.Status,
	}})
}
