package handlers

import (
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// ListMerchantOrders returns orders filtered by the current user's scope.
func ListMerchantOrders(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	role := middleware.GetBusinessRole(ctx)
	tenantID := middleware.GetTenantID(ctx)

	q := db.Model(&models.Order{}).Order("created_at DESC")

	// Role-based scope — single visibility predicate shared with detail/logs/agreement (#3515 D-1).
	q = applyOrderVisibilityScope(q, ctx)

	// Optional filters
	if status := c.Query("status"); status != "" {
		q = q.Where("orders.status = ?", status)
	}
	if sn := c.Query("sn"); sn != "" {
		q = q.Joins("JOIN instruments ON instruments.id = orders.instrument_id").
			Where("instruments.sn ILIKE ?", "%"+sn+"%")
	}
	if siteID := c.Query("site_id"); siteID != "" {
		q = q.Where("orders.site_id = ?", siteID)
	}
	// #1778: dashboard 今日新增订单 — start_date/end_date 为 YYYY-MM-DD，
	// end_date 含当天全天（created_at < end_date + 1 day）。
	if startDate := c.Query("start_date"); startDate != "" {
		q = q.Where("orders.created_at >= ?", startDate)
	}
	if endDate := c.Query("end_date"); endDate != "" {
		q = q.Where("orders.created_at < ?", endDate+" 23:59:59.999999")
	}
	// #2009: 租约到期日精确筛选（仪表盘「今日到期租约」联动；区别于上面的 created_at 范围）
	if leaseEndDateEq := c.Query("lease_end_date_eq"); leaseEndDateEq != "" {
		q = q.Where("orders.end_date = ?", leaseEndDateEq)
	}

	// Pagination
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	if page < 1 {
		page = 1
	}
	pageSize = clampPageSize(pageSize, 20, maxPageSize)
	offset := (page - 1) * pageSize

	var total int64
	q.Count(&total)

	var orders []models.Order
	q.Offset(offset).Limit(pageSize).Find(&orders)

	log.Printf("[ListMerchantOrders] role=%s tenantID=%s page=%d total=%d orders_len=%d", role, tenantID, page, total, len(orders))

	// Build response list
	type OrderItem struct {
		ID               string  `json:"id"`
		OrderNo          string  `json:"order_no"`
		Status           string  `json:"status"`
		InstrumentName   string  `json:"instrument_name"`
		InstrumentSN     string  `json:"instrument_sn"`
		SiteName         string  `json:"site_name"`
		UserID           string  `json:"user_id"`
		UserName         string  `json:"user_name"`
		UserVerifyStatus string  `json:"user_id_verify_status"` // #1791 T3: 买家核身聚合状态（仅状态，无敏感字段）
		StartDate        string  `json:"start_date"`
		EndDate          string  `json:"end_date"`
		DeliveredAt      string  `json:"delivered_at"`
		ShippedAt        string  `json:"shipped_at"`
		ReturnedAt       string  `json:"returned_at"`
		TotalAmount      float64 `json:"total_amount"`
		CreatedAt        string  `json:"created_at"`
	}
	list := make([]OrderItem, 0, len(orders))
	// #1776: reuse a single IAM client for all user-name lookups instead of
	// creating a new one (with a new client-credentials token) per order.
	iamClient := services.NewIAMClient()

	// #3302：批量解析买家展示名（受众按请求；每租户一次 LoadTenantNicknames）。
	// 展示租户 = 订单所属租户（商户上下文），不是顾客 home 租户。
	buyerDisplay := map[string]string{}
	if len(orders) > 0 {
		ids := make([]string, 0, len(orders))
		seen := map[string]bool{}
		orderTenantByUser := map[string]string{}
		for _, o := range orders {
			if o.UserID == "" {
				continue
			}
			orderTenantByUser[o.UserID] = o.TenantID
			if !seen[o.UserID] {
				seen[o.UserID] = true
				ids = append(ids, o.UserID)
			}
		}
		if len(ids) > 0 {
			// #3302 Bug 4 / D5：查询失败显式 WARN 并回退最小列（id, name），
			// 再经解析器批量解析，空值以个人姓名兜底；不得返回空串。
			var buyers []models.User
			if err := db.WithContext(database.IdentityCtx(ctx)).
				Select("id, iam_sub, name, nickname, username, tenant_id, org_id").
				Where("id IN ?", ids).Find(&buyers).Error; err != nil {
				log.Printf("[ListMerchantOrders] WARN: load buyers for display_name failed: %v", err)
				buyers = nil
				if ferr := db.WithContext(database.IdentityCtx(ctx)).
					Select("id, name").Where("id IN ?", ids).Find(&buyers).Error; ferr != nil {
					log.Printf("[ListMerchantOrders] WARN: fallback personal names failed: %v", ferr)
				}
			}
			buyerDisplay = loadDisplayNamesForRowTenants(ctx, db, tenantID, displayAudience(ctx), buyers, orderTenantByUser)
			for _, u := range buyers {
				if strings.TrimSpace(buyerDisplay[u.ID]) == "" {
					buyerDisplay[u.ID] = strings.TrimSpace(u.Name)
				}
			}
		}
	}

	// #1791 T3 R2 H6: N+1 优化——一次 IN 查询所有买家 face 状态 + 一次批量查
	// 最新批次，构造 user_id → id_verify_status 映射（禁止逐行查批次表）。
	verifyStatusMap := map[string]string{}
	if len(orders) > 0 {
		userIDs := make([]string, 0, len(orders))
		for _, o := range orders {
			if o.UserID != "" {
				userIDs = append(userIDs, o.UserID)
			}
		}
		if len(userIDs) > 0 {
			// 批量加载买家用户（含 face 字段）。
			var buyers []models.User
			db.Select("id, face_verified, id_photo_front, id_photo_back, id_photo_other").
				Where("id IN ?", userIDs).Find(&buyers)
			// 批量加载最新人脸批次（每个用户一行，submitted_at 最新）。
			// #3314：排除 second_doc 第二证件复审批次；与单条派生共用
			// latestFaceBatchStatuses（同一 kind 谓词），禁止内联第二份 SQL。
			latestStatus, err := latestFaceBatchStatuses(db, userIDs)
			if err != nil {
				// 列表接口不因此 500，但不得静默：记录 user 数与错误后按「无批次」降级。
				log.Printf("[merchant_order] latest face batch statuses failed (users=%d): %v", len(userIDs), err)
				latestStatus = map[string]string{}
			}
			for _, b := range buyers {
				verifyStatusMap[b.ID] = deriveIdVerifyStatusBulk(&b, latestStatus[b.ID])
			}
		}
	}
	for _, o := range orders {
		startStr, endStr := "", ""
		if o.StartDate != nil {
			startStr = *o.StartDate
		}
		if o.EndDate != nil {
			endStr = *o.EndDate
		}
		item := OrderItem{
			ID:               o.ID,
			OrderNo:          o.OrderNo,
			Status:           o.Status,
			UserID:           o.UserID,
			UserVerifyStatus: verifyStatusMap[o.UserID],
			StartDate:        startStr,
			EndDate:          endStr,
			CreatedAt:        o.CreatedAt.Format("2006-01-02 15:04"),
		}
		// Resolve user name
		if o.UserID != "" {
			item.UserName = strings.TrimSpace(buyerDisplay[o.UserID])
			// #3302 Bug 4：仅当本地解析仍为空时做最小兜底——先本地 users.name，
			// 再 IAM 姓名字段（仅 Name；禁止 username/email/phone 自写展示链）。
			if item.UserName == "" {
				var local struct {
					IAMSub string `gorm:"column:iam_sub"`
					Name   string `gorm:"column:name"`
				}
				if err := db.Raw("SELECT iam_sub, name FROM users WHERE id = ? LIMIT 1", o.UserID).
					Scan(&local).Error; err == nil {
					item.UserName = strings.TrimSpace(local.Name)
					if item.UserName == "" && strings.TrimSpace(local.IAMSub) != "" {
						if iamUser, err2 := iamClient.GetUser(strings.TrimSpace(local.IAMSub)); err2 == nil && iamUser != nil {
							item.UserName = strings.TrimSpace(iamUser.Name)
						}
					}
				}
			}
		}
		// Timestamps（#1857：按业务时区 Asia/Shanghai 折算日历日展示——DB 存
		// timestamptz=UTC，直接 Format 会按 UTC 日历日投影，北京凌晨时段差一天）
		if o.DeliveredAt != nil {
			item.DeliveredAt = o.DeliveredAt.In(time.Local).Format("2006-01-02")
		}
		if o.ShippedAt != nil {
			item.ShippedAt = o.ShippedAt.In(time.Local).Format("2006-01-02")
		}
		if o.ReturnedAt != nil {
			item.ReturnedAt = o.ReturnedAt.In(time.Local).Format("2006-01-02")
		}
		// Fetch instrument name/SN
		var inst models.Instrument
		if db.First(&inst, "id = ?", o.InstrumentID).Error == nil {
			item.InstrumentName = inst.CategoryName
			item.InstrumentSN = inst.SN
		}
		list = append(list, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":  list,
			"total": total,
		},
	})
}
