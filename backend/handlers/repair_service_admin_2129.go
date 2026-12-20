package handlers

// #2129：PC 后台「维修服务单」列表——**授权范围 = 商户组织**（维修单关联商户组织；
// 网点账号 oid=网点组织 → 查不到商户 → 天然不可见，不依赖 cus_perm）。
// cus_perm `repair:read` 作为操作谓词由路由中间件叠加。
// #2229：**本商户网点管理员**（site_admin 成员的站点归属该商户）亦可见——转派询价要求
// 的前置可见性（受控商户脱敏口径不适用：当前维修师信息对用户可见、用户信息对商户亦可见）。

import (
	"net/http"
	"strconv"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
)

// ListMerchantRepairServices GET /api/admin/repair-services（#2129 / #2229 / #3656）
// #3656 Rev3：当前登录组织上下文 + scope 参数 + created_at 排序/时间范围 + page_size 25/50。
func ListMerchantRepairServices(c *gin.Context) {
	ctx := c.Request.Context()
	authDB := database.GetDB().WithContext(ctx)
	db := authDB.WithContext(database.IdentityCtx(ctx))
	scope := resolveRepairCallerScope(ctx, authDB)
	if len(scope.serviceScopes()) == 0 {
		c.JSON(http.StatusForbidden, gin.H{"code": 40305, "message": "当前账号无权执行此操作"})
		return
	}
	scopeName, statusCode, errCode, errMsg := parseRepairScopeParam(
		c.Query("scope"), scope.serviceScopes(), scope.defaultServiceScope(), "service", "")
	if statusCode != 0 {
		c.JSON(statusCode, gin.H{"code": errCode, "message": errMsg})
		return
	}
	ps, statusCode, errMsg := parseRepairPageSizeParam(c.Query("page_size"))
	if statusCode != 0 {
		c.JSON(statusCode, gin.H{"code": 40002, "message": errMsg})
		return
	}

	// #2237/#3656：显式 scope 已由统一谓词限定，必须用 IdentityCtx 关闭 GORM 自动租户范围。
	q := db.Model(&models.RepairRequest{}).Where("type = ?", repairServiceTypeVal)
	q = applyServiceOrderScope(q, scope, scopeName)
	if s := c.Query("status"); s != "" {
		q = q.Where("status IN ?", strings.Split(s, ","))
	}
	if sp := c.Query("start"); sp != "" {
		if t, ok := parseTimeParam(sp); ok {
			q = q.Where("created_at >= ?", t)
		}
	}
	if ep := c.Query("end"); ep != "" {
		if t, ok := parseTimeParam(ep); ok {
			q = q.Where("created_at < ?", t)
		}
	}

	var total int64
	q.Count(&total)

	page, err := strconv.Atoi(c.DefaultQuery("page", "1"))
	if err != nil || page < 1 {
		page = 1
	}

	var list []models.RepairRequest
	if err := q.Order("created_at DESC").Offset((page - 1) * ps).Limit(ps).Find(&list).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})
		return
	}

	// 相关人：顾客（脱敏）+ 维修师名
	userIDs := make([]string, 0, len(list)*2)
	for _, rr := range list {
		if rr.UserID != "" {
			userIDs = append(userIDs, rr.UserID)
		}
		if rr.TechnicianID != nil && *rr.TechnicianID != "" {
			userIDs = append(userIDs, *rr.TechnicianID)
		}
	}
	names := resolveUserNamesByAnyID(db, userIDs)
	phones := map[string]string{}
	if len(userIDs) > 0 {
		var us []models.User
		if err := db.WithContext(database.IdentityCtx(ctx)).
			Where("id IN ? OR iam_sub IN ?", userIDs, userIDs).
			Select("id, iam_sub, phone").Find(&us).Error; err == nil {
			for _, u := range us {
				phones[u.ID] = u.Phone
				if u.IAMSub != "" {
					phones[u.IAMSub] = u.Phone
				}
			}
		}
	}

	// 费用汇总（批量，避免 N+1）
	orderIDs := make([]string, 0, len(list))
	for _, rr := range list {
		orderIDs = append(orderIDs, rr.ID)
	}
	paidByOrder := map[string]int64{}
	shortfallByOrder := map[string]int64{}
	if len(orderIDs) > 0 {
		type agg struct {
			OrderID string
			Sum     int64
		}
		var paid []agg
		db.Model(&models.OrderPaymentRecord{}).
			Select("order_id, COALESCE(SUM(amount),0) as sum").
			Where("order_id IN ? AND order_type = ? AND type = ? AND status = ?", orderIDs, "repair", "payment", "paid").
			Group("order_id").Scan(&paid)
		for _, a := range paid {
			paidByOrder[a.OrderID] = a.Sum
		}
		var short []agg
		db.Model(&models.OrderPaymentRecord{}).
			Select("order_id, COALESCE(SUM(amount),0) as sum").
			Where("order_id IN ? AND order_type = ? AND type = ? AND status = ? AND method = ?", orderIDs, "repair", "payment", "pending", "shortfall").
			Group("order_id").Scan(&short)
		for _, a := range short {
			shortfallByOrder[a.OrderID] = a.Sum
		}
	}

	rows := make([]gin.H, 0, len(list))
	for _, rr := range list {
		techName := ""
		if rr.TechnicianID != nil {
			techName = names[*rr.TechnicianID]
		}
		quoteTotal := int64(0)
		if rr.QuoteRepairCents != nil {
			quoteTotal += int64(*rr.QuoteRepairCents)
		}
		quoteTotal += int64(repairServiceMaterialCents(&rr))
		if rr.QuoteLogisticsCents != nil {
			quoteTotal += int64(*rr.QuoteLogisticsCents)
		}
		rows = append(rows, gin.H{
			"id":                rr.ID,
			"repair_code":       rr.RepairCode,
			"status":            rr.Status,
			"description":       rr.Description,
			"customer_name":     names[rr.UserID],
			"customer_phone":    phones[rr.UserID],
			"technician_name":   techName,
			"quote_total_cents": quoteTotal,
			"paid_cents":        paidByOrder[rr.ID],
			"shortfall_cents":   shortfallByOrder[rr.ID],
			"created_at":        rr.CreatedAt,
			"updated_at":        rr.UpdatedAt,
		})
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"list": rows, "total": total, "page": page, "page_size": ps,
	}})
}
