package handlers

import (
	"log"
	"net/http"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
)

type UserPointsHandler struct{}

func NewUserPointsHandler() *UserPointsHandler {
	return &UserPointsHandler{}
}

func (h *UserPointsHandler) GetBalance(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	db := database.GetDB().WithContext(ctx)

	// #2621 身份查询：users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid，
	// 查「我自己那行」必须用身份句柄（域数据查询仍用 db，隔离不放宽）。
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}

	// Lazy re-check membership level (fixes stale levels after aggregation bug)
	if err := services.CheckAndUpgradeLevel(localUser.ID, nil); err != nil {
		log.Printf("[GetBalance] membership level check failed: %v", err)
	}

	// #1900: effective usage cap from gift_policies (per level, level-0 fallback).
	maxPayRatio := 0.3
	if policy := services.GetGiftPolicyByLevel(db, levelIDOrZero(localUser.MembershipLevelID)); policy != nil {
		maxPayRatio = policy.PayRatio
	}

	// #1983 阶段 2：余额 = 未过期批次 SUM（users.promo_points 快照已废弃）。
	promoBalance, err := services.GetUserPointsBalance(db, localUser.ID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "计算乐币余额失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"prepaid_points":         localUser.PrepaidPoints,
			"promo_points":           promoBalance,
			"max_pay_ratio":          maxPayRatio,
			"membership_gift_points": getMembershipGiftPoints(db),
		},
	})
}

func (h *UserPointsHandler) ListTransactions(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	db := database.GetDB().WithContext(ctx)

	// #2621 身份查询：users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid，
	// 查「我自己那行」必须用身份句柄（域数据查询仍用 db，隔离不放宽）。
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到用户"})
		return
	}

	txType := c.Query("type")
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := parseInt(c.DefaultQuery("page_size", "20"), 20)
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	query := db.Where("user_id = ?", localUser.ID)
	if txType != "" {
		query = query.Where("type = ?", txType)
	}

	var total int64
	query.Model(&models.PointsTransaction{}).Count(&total)

	var transactions []models.PointsTransaction
	if err := query.Order("created_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&transactions).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询乐币明细失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":      transactions,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
		},
	})
}
