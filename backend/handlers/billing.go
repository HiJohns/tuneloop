package handlers

import (
	"context"
	"encoding/csv"
	"log"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// GetBillingReport returns order billing report for merchant admin / platform admin.
// GET /api/admin/billing/report
func GetBillingReport(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	tenantID := middleware.GetTenantID(ctx)
	businessRole := middleware.GetBusinessRole(ctx)

	// Parse query params
	startStr := c.Query("start")
	endStr := c.Query("end")
	pageStr := c.DefaultQuery("page", "1")
	pageSizeStr := c.DefaultQuery("page_size", "20")

	page, _ := strconv.Atoi(pageStr)
	pageSize, _ := strconv.Atoi(pageSizeStr)
	if page < 1 {
		page = 1
	}
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	// Build base query
	baseQuery := db.Model(&struct{}{}).Table("orders").
		Where("orders.status NOT IN ?", []string{"reserved", "cancelled"})

	if startStr != "" {
		if startTime, err := time.Parse("2006-01-02", startStr); err == nil {
			baseQuery = baseQuery.Where("orders.created_at >= ?", startTime)
		}
	}
	if endStr != "" {
		if endTime, err := time.Parse("2006-01-02", endStr); err == nil {
			baseQuery = baseQuery.Where("orders.created_at < ?", endTime.Add(24*time.Hour))
		}
	}

	// Permission scoping
	if businessRole == middleware.BusinessRoleMerchantAdmin {
		baseQuery = baseQuery.Where("orders.tenant_id = ?", tenantID)
	} else if businessRole != middleware.BusinessRoleSystemAdmin {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "access denied"})
		return
	}

	// Count total
	var total int64
	baseQuery.Count(&total)

	// Compute summary
	var summary struct {
		TotalCashPaid models.Cents `gorm:"column:total_cash"`
		TotalPrepaid  models.Cents `gorm:"column:total_prepaid"`
		TotalGift     models.Cents `gorm:"column:total_gift"`
	}
	// ::bigint 必须保留：Postgres SUM(bigint) 返回 numeric，驱动以文本回传，
	// 会被 models.Cents.Scan 当作「元」再 ×100（#1999 S1 分→元修复）。
	baseQuery.Select("COALESCE(SUM(orders.cash_paid),0)::bigint as total_cash, COALESCE(SUM(orders.prepaid_points_used),0)::bigint as total_prepaid, COALESCE(SUM(orders.gift_points_used),0)::bigint as total_gift").
		Scan(&summary)

	// Compute refund total
	refundQuery := db.Model(&struct{}{}).Table("order_refund_records rr").
		Joins("JOIN order_payment_records pr ON pr.id = rr.payment_record_id").
		Where("rr.status = ?", "refunded")
	if startStr != "" {
		if startTime, err := time.Parse("2006-01-02", startStr); err == nil {
			refundQuery = refundQuery.Where("rr.created_at >= ?", startTime)
		}
	}
	if endStr != "" {
		if endTime, err := time.Parse("2006-01-02", endStr); err == nil {
			refundQuery = refundQuery.Where("rr.created_at < ?", endTime.Add(24*time.Hour))
		}
	}
	if businessRole == middleware.BusinessRoleMerchantAdmin {
		refundQuery = refundQuery.Where("pr.tenant_id = ?", tenantID)
	}
	var totalRefund models.Cents
	refundQuery.Select("COALESCE(SUM(rr.amount),0)::bigint").Scan(&totalRefund)

	// Fetch order list. 金额字段一律以 models.Cents（分）扫描，输出时经 Cents.ToYuan() 转元
	// （#1999 S1 / #1757：DB 存分，导出/展示为元，两位小数）。
	type OrderRow struct {
		OrderID         string
		OrderNo         string
		OutTradeNo      *string
		CreatedAt       string
		InstrumentName  string
		UserName        string
		CashPaid        models.Cents
		PrepaidUsed     models.Cents
		GiftUsed        models.Cents
		Deposit         models.Cents
		ShippingFee     models.Cents
		RenewalAmount   models.Cents
		OverdueAmount   models.Cents
		RefundAmount    models.Cents
		DepositRefunded bool
		Status          string
	}

	var rows []OrderRow
	offset := (page - 1) * pageSize
	isCSV := c.Query("format") == "csv"

	listQuery := baseQuery.Select(`
		orders.id as order_id,
		orders.order_no,
		(SELECT pr.out_trade_no FROM order_payment_records pr
			WHERE pr.order_id = orders.id AND pr.type = 'payment'
			ORDER BY pr.created_at DESC LIMIT 1) as out_trade_no,
		orders.created_at,
		COALESCE(instruments.sn, '') as instrument_name,
		COALESCE(users.name, '') as user_name,
		orders.cash_paid,
		orders.prepaid_points_used as prepaid_used,
		orders.gift_points_used as gift_used,
		orders.deposit,
		orders.shipping_fee,
		(SELECT COALESCE(SUM(pr.amount),0)::bigint FROM order_payment_records pr
			WHERE pr.order_id = orders.id AND pr.order_type = 'renewal'
				AND pr.type = 'payment' AND pr.status = 'paid') as renewal_amount,
		(SELECT COALESCE(SUM(dr.overdue_fee),0)::bigint FROM damage_reports dr
			WHERE dr.lease_id = orders.id) as overdue_amount,
		(SELECT COALESCE(SUM(rr.amount),0)::bigint FROM order_refund_records rr
			JOIN order_payment_records pr2 ON pr2.id = rr.payment_record_id
			WHERE pr2.order_id = orders.id AND rr.status = 'refunded') as refund_amount,
		orders.deposit_refunded,
		orders.status`).
		Joins("LEFT JOIN instruments ON instruments.id = orders.instrument_id").
		Joins("LEFT JOIN users ON users.id = orders.user_id").
		Order("orders.created_at DESC")

	if !isCSV {
		listQuery = listQuery.Offset(offset).Limit(pageSize)
	}

	if err := listQuery.Scan(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query billing: " + err.Error()})
		return
	}

	// CSV export
	if c.Query("format") == "csv" {
		c.Header("Content-Type", "text/csv")
		c.Header("Content-Disposition", "attachment; filename=billing_report.csv")
		writer := csv.NewWriter(c.Writer)
		writer.Write([]string{
			"订单号", "订单ID", "微信支付单号", "时间", "用户", "乐器",
			"实付", "预付点抵扣", "赠点抵扣", "押金", "物流费", "续费", "逾期费", "退款", "押金已退", "状态",
		})
		yuan := func(c models.Cents) string {
			return strconv.FormatFloat(c.ToYuan(), 'f', 2, 64)
		}
		for _, r := range rows {
			orderNo := r.OrderNo
			if orderNo == "" {
				orderNo = r.OrderID
			}
			outTradeNo := ""
			if r.OutTradeNo != nil {
				outTradeNo = *r.OutTradeNo
			}
			writer.Write([]string{
				orderNo,
				r.OrderID,
				outTradeNo,
				firstN(r.CreatedAt, 10),
				r.UserName,
				r.InstrumentName,
				yuan(r.CashPaid),
				yuan(r.PrepaidUsed),
				yuan(r.GiftUsed),
				yuan(r.Deposit),
				yuan(r.ShippingFee),
				yuan(r.RenewalAmount),
				yuan(r.OverdueAmount),
				yuan(r.RefundAmount),
				strconv.FormatBool(r.DepositRefunded),
				r.Status,
			})
		}
		writer.Flush()
		return
	}

	jsonRows := make([]gin.H, 0, len(rows))
	for _, r := range rows {
		outTradeNo := ""
		if r.OutTradeNo != nil {
			outTradeNo = *r.OutTradeNo
		}
		jsonRows = append(jsonRows, gin.H{
			"order_id":         r.OrderID,
			"order_no":         r.OrderNo,
			"out_trade_no":     outTradeNo,
			"created_at":       r.CreatedAt,
			"instrument_name":  r.InstrumentName,
			"user_name":        r.UserName,
			"cash_paid":        r.CashPaid.ToYuan(),
			"prepaid_used":     r.PrepaidUsed.ToYuan(),
			"gift_used":        r.GiftUsed.ToYuan(),
			"deposit":          r.Deposit.ToYuan(),
			"shipping_fee":     r.ShippingFee.ToYuan(),
			"renewal_amount":   r.RenewalAmount.ToYuan(),
			"overdue_amount":   r.OverdueAmount.ToYuan(),
			"refund_amount":    r.RefundAmount.ToYuan(),
			"deposit_refunded": r.DepositRefunded,
			"status":           r.Status,
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"summary": gin.H{
				"total_orders":       total,
				"total_cash_paid":    summary.TotalCashPaid.ToYuan(),
				"total_prepaid_used": summary.TotalPrepaid.ToYuan(),
				"total_gift_used":    summary.TotalGift.ToYuan(),
				"total_refund":       totalRefund.ToYuan(),
			},
			"list":      jsonRows,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
		},
	})
}

// firstN 返回 s 的前 n 个字符；s 短于 n 时原样返回（避免切片越界 panic）。
func firstN(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n]
}

// settlementConfigResponseView is the single API view for a settlement
// config. For personal_openid receivers the raw openid is never returned; only
// the displayed name and masked identifier are exposed (#3817).
func settlementConfigResponseView(cfg models.MerchantSettlementConfig) gin.H {
	receiverAccount := cfg.ReceiverAccount
	receiverName := cfg.ReceiverName
	receiverMasked := cfg.ReceiverAccountMasked
	if cfg.ReceiverType == settlementReceiverTypePersonal {
		receiverAccount = ""
		if receiverName == "" {
			receiverName = "微信用户"
		}
		if receiverMasked == "" && cfg.ReceiverAccount != "" {
			receiverMasked = maskSettlementOpenid(cfg.ReceiverAccount)
		}
	} else {
		receiverName = ""
		receiverMasked = ""
	}
	return gin.H{
		"id":                      cfg.ID,
		"tenant_id":               cfg.TenantID,
		"receiver_type":           cfg.ReceiverType,
		"receiver_account":        receiverAccount,
		"receiver_name":           receiverName,
		"receiver_account_masked": receiverMasked,
		"profit_share_ratio":      cfg.ProfitShareRatio,
		"is_enabled":              cfg.IsEnabled,
		"payment_timeout":         cfg.PaymentTimeout,
		"created_at":              cfg.CreatedAt,
		"updated_at":              cfg.UpdatedAt,
	}
}

// GetSettlementConfig returns the settlement config for a merchant.
// GET /api/admin/merchant/:id/settlement
func GetSettlementConfig(c *gin.Context) {
	merchantID := c.Param("id")
	if merchantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "merchant id required"})
		return
	}

	// #2261（B3 域3 前置）：关闭自动租户范围 + 显式商户范围校验。
	// 商户管理员仅可访问自己商户；无法解析商户（平台管理员）不限制。
	db := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context()))

	var merchant models.Merchant
	if err := db.Where("id = ?", merchantID).First(&merchant).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "merchant not found"})
		return
	}
	if !settlementConfigAllowed(c, merchant) {
		return
	}

	// #2260：配置键 = 商户 org（数据归属；merchants.tenant_id 可能多商户共享）
	var cfg models.MerchantSettlementConfig
	if err := db.Where("tenant_id = ?", merchant.OrgID).First(&cfg).Error; err != nil {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": nil})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": settlementConfigResponseView(cfg)})
}

// UpsertSettlementConfig creates or updates a merchant's settlement config.
// PUT /api/admin/merchant/:id/settlement
func UpsertSettlementConfig(c *gin.Context) {
	merchantID := c.Param("id")
	if merchantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "merchant id required"})
		return
	}

	var req struct {
		ReceiverType         string  `json:"receiver_type"`
		ReceiverAccount      string  `json:"receiver_account"`
		ReceiverAuthID       string  `json:"receiver_auth_id"`
		KeepExistingReceiver bool    `json:"keep_existing_receiver"`
		ProfitShareRatio     float64 `json:"profit_share_ratio"`
		IsEnabled            *bool   `json:"is_enabled"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// #3781：分账比例必须是有限数字且落在 0–100（含端点）。
	if math.IsNaN(req.ProfitShareRatio) || math.IsInf(req.ProfitShareRatio, 0) ||
		req.ProfitShareRatio < 0 || req.ProfitShareRatio > 100 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "分账比例必须在 0–100 之间"})
		return
	}

	ctx := c.Request.Context()
	// #2261（B3 域3 前置）：关闭自动租户范围 + 显式商户范围校验
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))

	// Resolve merchant anchor：配置键 = 商户 org（#2260 数据归属）
	var merchant models.Merchant
	if err := db.Where("id = ?", merchantID).First(&merchant).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "merchant not found"})
		return
	}
	if !settlementConfigAllowed(c, merchant) {
		return
	}
	tenantID := merchant.OrgID
	if tenantID == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "merchant org anchor is missing"})
		return
	}

	var existing models.MerchantSettlementConfig
	found := db.Where("tenant_id = ?", tenantID).First(&existing).Error == nil
	now := time.Now()

	cfg := models.MerchantSettlementConfig{
		TenantID:         tenantID,
		ReceiverType:     req.ReceiverType,
		ProfitShareRatio: req.ProfitShareRatio,
		IsEnabled:        true,
		UpdatedAt:        now,
	}
	if req.IsEnabled != nil {
		cfg.IsEnabled = *req.IsEnabled
	}

	if req.ReceiverType == settlementReceiverTypePersonal {
		if strings.TrimSpace(req.ReceiverAccount) != "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "个人接收方账号须通过微信扫码授权获取，不支持手工填写"})
			return
		}
		authID := strings.TrimSpace(req.ReceiverAuthID)
		switch {
		case authID != "":
			var auth models.SettlementReceiverAuth
			if err := db.Where("id = ? AND tenant_id = ?", authID, tenantID).First(&auth).Error; err != nil {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权凭证无效，请重新扫码"})
				return
			}
			if expireSettlementReceiverAuth(db, &auth, now) {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权已过期，请重新扫码"})
				return
			}
			switch auth.Status {
			case settlementReceiverAuthPending:
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先完成微信扫码授权"})
				return
			case settlementReceiverAuthCancelled:
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权已取消，请重新扫码"})
				return
			case settlementReceiverAuthExpired:
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权已过期，请重新扫码"})
				return
			case settlementReceiverAuthOK:
				cfg.ReceiverAccount = auth.ReceiverOpenID
				cfg.ReceiverName = auth.ReceiverName
				cfg.ReceiverAccountMasked = auth.ReceiverAccountMasked
				if cfg.ReceiverAccountMasked == "" && auth.ReceiverOpenID != "" {
					cfg.ReceiverAccountMasked = maskSettlementOpenid(auth.ReceiverOpenID)
				}
			default:
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "授权凭证无效，请重新扫码"})
				return
			}
		case req.KeepExistingReceiver && found && existing.ReceiverType == settlementReceiverTypePersonal && existing.ReceiverAccount != "":
			cfg.ReceiverAccount = existing.ReceiverAccount
			cfg.ReceiverName = existing.ReceiverName
			cfg.ReceiverAccountMasked = existing.ReceiverAccountMasked
			if cfg.ReceiverAccountMasked == "" {
				cfg.ReceiverAccountMasked = maskSettlementOpenid(existing.ReceiverAccount)
			}
		default:
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "个人接收方需先微信扫码授权"})
			return
		}
	} else {
		cfg.ReceiverAccount = req.ReceiverAccount
		cfg.ReceiverName = ""
		cfg.ReceiverAccountMasked = ""
	}

	if found {
		cfg.ID = existing.ID
		cfg.CreatedAt = existing.CreatedAt
		if err := db.Save(&cfg).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update settlement: " + err.Error()})
			return
		}
	} else {
		cfg.ID = uuid.New().String()
		cfg.CreatedAt = now
		if err := db.Create(&cfg).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create settlement: " + err.Error()})
			return
		}
	}

	loggedAccount := cfg.ReceiverAccount
	if req.ReceiverType == settlementReceiverTypePersonal {
		loggedAccount = cfg.ReceiverAccountMasked
	}
	log.Printf("[SettlementConfig] %s merchant=%s receiver=%s/%s ratio=%.2f enabled=%v",
		map[bool]string{true: "updated", false: "created"}[found],
		merchantID, req.ReceiverType, loggedAccount, req.ProfitShareRatio, cfg.IsEnabled)

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": settlementConfigResponseView(cfg)})
}

// isPlatformAdminSettlementScope（#3636）：平台管理员判定复用共享业务角色
// 谓词与 IAM 主组织判定，不新写第二份角色字符串解析。
func isPlatformAdminSettlementScope(ctx context.Context) bool {
	switch middleware.GetBusinessRole(ctx) {
	case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff:
		return true
	}
	if client, ok := ctx.Value(middleware.ContextKeyIAMClient).(*services.IAMClient); ok && client != nil {
		return isPlatformOrg2247(client, middleware.GetOrgID(ctx))
	}
	return false
}

// settlementConfigAllowed（#2261 / #3636）：结算配置的显式商户范围校验。
//   - 平台管理员不是某一单一商户：按自身 tenant 允许同 tenant 商户（tid 为空时
//     兼容 #2261 合成平台管理员用例），跨 tenant 仍 404（保持 #2260）。
//   - 商户管理员/已解析商户：仅允许本商户 org。
//   - 未解析的非平台身份一律拒绝，关闭 site_admin 等越权读写面。
//
// 返回 false 时已写入 404 响应（不暴露他商户存在性）。
func settlementConfigAllowed(c *gin.Context, merchant models.Merchant) bool {
	ctx := c.Request.Context()
	allowed := false
	if isPlatformAdminSettlementScope(ctx) {
		tid := middleware.GetTenantID(ctx)
		if tid == "" || merchant.TenantID == tid || merchant.OrgID == tid {
			allowed = true
		}
	} else if op, ok := resolveOperatorMerchantConfig(ctx); ok && op.OrgID != "" && op.OrgID == merchant.OrgID {
		allowed = true
	}
	if allowed {
		return true
	}
	c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "merchant not found"})
	return false
}
