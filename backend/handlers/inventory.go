package handlers

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strconv"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

type InventoryTransfer struct {
	ID          string     `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	AssetID     string     `gorm:"type:uuid;index;not null" json:"asset_id"`
	FromSiteID  string     `gorm:"type:uuid;not null" json:"from_site_id"`
	ToSiteID    string     `gorm:"type:uuid;not null" json:"to_site_id"`
	Reason      string     `gorm:"type:text" json:"reason"`
	Status      string     `gorm:"type:varchar(20);default:'pending'" json:"status"`
	CreatedBy   string     `gorm:"type:uuid" json:"created_by"`
	CreatedAt   time.Time  `json:"created_at"`
	CompletedAt *time.Time `json:"completed_at,omitempty"`
}

type InventoryHandler struct{}

func NewInventoryHandler() *InventoryHandler {
	return &InventoryHandler{}
}

// GET /api/merchant/inventory - List inventory by site
func (h *InventoryHandler) ListInventory(c *gin.Context) {
	siteID := c.Query("site_id")
	category := c.Query("category")
	status := c.Query("status")

	if siteID == "" {
		ctx := c.Request.Context()
		tid := middleware.GetTenantID(ctx)

		var sites []models.Site
		db := database.GetDB().WithContext(ctx)
		siteQuery := db.Model(&models.Site{}).Where("tenant_id = ? AND status = ?", tid, "active")
		if scopedDB, err := middleware.ApplyOrgScope(siteQuery, ctx); err == nil {
			siteQuery = scopedDB
		}
		if err := siteQuery.Find(&sites).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "site_id is required",
			})
			return
		}

		// Auto-select if exactly 1 site available
		if len(sites) == 1 {
			siteID = sites[0].ID
		} else if len(sites) > 1 {
			siteList := make([]gin.H, len(sites))
			for i, site := range sites {
				siteList[i] = gin.H{
					"id":   site.ID,
					"name": site.Name,
				}
			}
			c.JSON(http.StatusBadRequest, gin.H{
				"code":            40002,
				"message":         "site_id is required",
				"available_sites": siteList,
			})
			return
		} else {
			// No sites at all
			if err := database.GetDB().WithContext(ctx).Where("tenant_id = ? AND status = 'active'", tid).Find(&sites).Error; err == nil && len(sites) == 0 {
				c.JSON(http.StatusOK, gin.H{
					"code": 20000,
					"data": gin.H{"list": []interface{}{}, "total": 0},
				})
				return
			}
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "site_id is required",
			})
			return
		}
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())

	query := db.Model(&models.Instrument{}).Where("current_site_id = ?", siteID)

	if category != "" {
		query = query.Where("category = ?", category)
	}

	if status != "" {
		query = query.Where("stock_status = ?", status)
	}

	var instruments []models.Instrument
	var total int64

	query.Count(&total)
	query.Find(&instruments)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":  instruments,
			"total": total,
		},
	})
}

// POST /api/merchant/inventory/transfer - Transfer asset between sites
func (h *InventoryHandler) TransferInventory(c *gin.Context) {
	var req struct {
		AssetID    string `json:"asset_id" binding:"required"`
		FromSiteID string `json:"from_site_id" binding:"required"`
		ToSiteID   string `json:"to_site_id" binding:"required"`
		Reason     string `json:"reason"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())

	// Validate asset exists and is at from_site
	var asset models.Instrument
	if err := db.First(&asset, "id = ?", req.AssetID).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "asset not found",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to validate asset: " + err.Error(),
		})
		return
	}

	// Validate sites exist
	var fromSite, toSite models.Site
	if err := db.First(&fromSite, "id = ?", req.FromSiteID).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "from_site not found",
		})
		return
	}
	if err := db.First(&toSite, "id = ?", req.ToSiteID).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "to_site not found",
		})
		return
	}

	// Create transfer record
	transfer := InventoryTransfer{
		AssetID:    req.AssetID,
		FromSiteID: req.FromSiteID,
		ToSiteID:   req.ToSiteID,
		Reason:     req.Reason,
		Status:     "pending",
		CreatedAt:  time.Now(),
	}

	tx := db.Begin()
	if err := tx.WithContext(c.Request.Context()).Create(&transfer).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to create transfer: " + err.Error(),
		})
		return
	}

	// Update asset current_site_id
	if err := tx.WithContext(c.Request.Context()).Model(&models.Instrument{}).Where("id = ?", req.AssetID).Update("current_site_id", req.ToSiteID).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to update asset location: " + err.Error(),
		})
		return
	}

	tx.Commit()

	c.JSON(http.StatusCreated, gin.H{
		"code": 20000,
		"data": gin.H{
			"transfer_id": transfer.ID,
			"asset_id":    transfer.AssetID,
			"status":      transfer.Status,
			"created_at":  transfer.CreatedAt,
		},
	})
}

// GET /api/merchant/inventory/transfers - List transfer records
func (h *InventoryHandler) ListTransfers(c *gin.Context) {
	siteID := c.Query("site_id")
	status := c.Query("status")

	db := database.GetDB().WithContext(c.Request.Context())

	var transfers []InventoryTransfer
	query := db.Model(&InventoryTransfer{})

	if siteID != "" {
		query = query.Where("from_site_id = ? OR to_site_id = ?", siteID, siteID)
	}

	if status != "" {
		query = query.Where("status = ?", status)
	}

	query.Order("created_at DESC").Find(&transfers)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": transfers},
	})
}

// GET /api/inventory/rent-setting - Get inventory rent settings
func (h *InventoryHandler) GetRentSetting(c *gin.Context) {
	brand := c.Query("brand")
	model := c.Query("model")
	categoryID := c.Query("category_id")
	levelID := c.Query("level_id")
	siteID := c.Query("site_id")

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	db := database.GetDB().WithContext(ctx)

	query := db.Model(&models.Instrument{}).
		Select(`instruments.id, instruments.sn, instruments.category_name, 
				instruments.level_name, instruments.site_id, instruments.pricing,
				instruments.total_price, instruments.deposit, instruments.deposit_reduced`)

	query = query.Where("instruments.tenant_id = ?", tenantID)

	if scopedDB, err := middleware.ApplyOrgScope(query, ctx); err == nil {
		query = scopedDB
	}

	// URL param takes precedence over user context
	if siteID != "" {
		query = query.Where("instruments.site_id = ?", siteID)
	}
	if categoryID != "" {
		query = query.Where("instruments.category_id = ?", categoryID)
	}
	if levelID != "" {
		query = query.Where("instruments.level_id = ?", levelID)
	}

	// #2316: brand/model live in instrument_properties (品牌/型号). Filter in SQL
	// so total/pagination are correct (previous TODO left both filters unused).
	if brand != "" {
		query = query.Where(`EXISTS (SELECT 1 FROM instrument_properties ip
			WHERE ip.instrument_id = instruments.id AND ip.property_name = ? AND ip.value ILIKE ?)`,
			"品牌", "%"+brand+"%")
	}
	if model != "" {
		query = query.Where(`EXISTS (SELECT 1 FROM instrument_properties ip
			WHERE ip.instrument_id = instruments.id AND ip.property_name = ? AND ip.value ILIKE ?)`,
			"型号", "%"+model+"%")
	}

	// Get total count before pagination
	var total int64
	query.Count(&total)

	// Pagination
	offset := (page - 1) * pageSize
	var instruments []models.Instrument
	query.Offset(offset).Limit(pageSize).Find(&instruments)

	// Transform data to include brand, model, site_name, and daily_rent
	type RentSettingItem struct {
		ID              string   `json:"id"`
		SN              string   `json:"sn"`
		CategoryName    string   `json:"category_name"`
		LevelName       string   `json:"level_name"`
		Brand           string   `json:"brand"`
		Model           string   `json:"model"`
		SiteName        string   `json:"site_name"`
		DailyRent       float64  `json:"daily_rent"`
		Deposit         float64  `json:"deposit"`
		DepositReduced  *float64 `json:"deposit_reduced"`
		ShippingFee     float64  `json:"shipping_fee"`
		OverdueDailyFee float64  `json:"overdue_daily_fee"`
		TotalPrice      *float64 `json:"total_price"`
	}

	// #2316: resolve the page's actual brand/model properties (not the filter text).
	propMap := map[string]map[string]string{}
	if len(instruments) > 0 {
		ids := make([]string, 0, len(instruments))
		for _, inst := range instruments {
			ids = append(ids, inst.ID)
		}
		var props []models.InstrumentProperty
		if err := db.Where("instrument_id IN ? AND property_name IN ?", ids, []string{"品牌", "型号"}).Find(&props).Error; err == nil {
			for _, p := range props {
				if propMap[p.InstrumentID] == nil {
					propMap[p.InstrumentID] = map[string]string{}
				}
				propMap[p.InstrumentID][p.PropertyName] = p.Value
			}
		}
	}

	var items []RentSettingItem

	for _, inst := range instruments {
		// Parse pricing JSONB (#1743 统一解析器：元语义)
		pf := services.ParseInstrumentPricing(inst.Pricing)
		dailyRent := pf.DailyRent
		// #2444 D1: 与 pricing-v2 同源——只有显式押金（top>0，或 top=0 且
		// pricing.deposit=0）才覆盖定价；历史未配置（top=0、pricing>0）回落定价。
		deposit := pf.Deposit
		if instrumentDepositExplicit(&inst) {
			deposit = (*inst.Deposit).ToYuan()
		}
		shippingFee := pf.ShippingFee
		overdueDailyFee := pf.OverdueDailyFee
		if overdueDailyFee <= 0 && dailyRent > 0 {
			overdueDailyFee = dailyRent // legacy fallback kept explicit
		}

		// Get site name
		siteName := ""
		if inst.SiteID != nil {
			var site models.Site
			db.Select("name").First(&site, "id = ?", inst.SiteID)
			siteName = site.Name
		}

		items = append(items, RentSettingItem{
			ID:              inst.ID,
			SN:              inst.SN,
			CategoryName:    inst.CategoryName,
			LevelName:       inst.LevelName,
			Brand:           propMap[inst.ID]["品牌"],
			Model:           propMap[inst.ID]["型号"],
			SiteName:        siteName,
			DailyRent:       dailyRent,
			Deposit:         deposit,
			DepositReduced:  models.ToYuanPtr(inst.DepositReduced),
			ShippingFee:     shippingFee,
			OverdueDailyFee: overdueDailyFee,
			TotalPrice:      models.ToYuanPtr(inst.TotalPrice),
		})
	}

	// Apply brand/model filters after fetching (simplified approach)
	// TODO: Implement proper filtering with JOIN

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":     items,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// PUT /api/inventory/rent-setting/batch - Batch update rent settings
//
// #3183 D3：响应扩展为 `{updated, failed:[{id, reason}]}`，逐条失败原因机器可读；
// 循环内禁止请求级 `return`（历史缺陷：差额押金非法时中途 400，此前条目已落库且
// 无法告知是哪一条）。
//
// #3183 D2：`pricing_overrides` 改为按键合并（`mergePricingOverrides`），只更新本次
// 涉及的键；未提及的键（`deposit_reduced`、历史未知键）全部保留。
//
// #3193 D1：删除同名键只发生在「本次实际写入」的键上——显式 `overdue_daily_fee > 0`
// 仍在 override 写同名键，回退（`overdue == 0 && daily_rent > 0`）写入 `pricing` 后
// 删除同名 override；`daily_rent <= 0` 的「未提及」既不写也不删。显式清空差额押金
// 仍走 `deposit_reduced_enabled=false` 的列字段语义。
//
// 校验判定本身不变（Issue 非目标 5）：`daily_rent <= 0` 视为「未提供」、
// `overdue_daily_fee == 0` 回退日租、`deposit` 缺省不重算；只有负数金额从「静默写入
// 脏值」改为「该条 failed[] + 零写入」。
func (h *InventoryHandler) BatchUpdateRent(c *gin.Context) {
	var req struct {
		Items []struct {
			ID                    string   `json:"id" binding:"required"`
			DailyRent             float64  `json:"daily_rent"`
			Deposit               *float64 `json:"deposit"`
			DepositReducedEnabled *bool    `json:"deposit_reduced_enabled"`
			DepositReduced        *float64 `json:"deposit_reduced"`
			ShippingFee           float64  `json:"shipping_fee"`
			OverdueDailyFee       float64  `json:"overdue_daily_fee"`
		} `json:"items" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	updatedCount := 0
	failed := make([]gin.H, 0)

	for _, item := range req.Items {
		query := db.WithContext(ctx).Model(&models.Instrument{}).
			Where("id = ?", item.ID)
		if scopedDB, err := middleware.ApplyOrgScope(query, ctx); err == nil {
			query = scopedDB
		}
		var instrument models.Instrument
		if err := query.First(&instrument).Error; err != nil {
			reason := "not_found_or_forbidden"
			if !errors.Is(err, gorm.ErrRecordNotFound) {
				log.Printf("[WARN] Failed to find instrument %s: %v", item.ID, err)
				reason = "query_failed"
			}
			failed = append(failed, gin.H{"id": item.ID, "reason": reason})
			continue
		}

		// #3183 D3：金额边界在写入前统一判定，失败该条零写入。
		// `daily_rent <= 0` 仍视为「未提供」（float64 无法区分 0 与负数，历史语义不变），
		// 因此不会产生 invalid_daily_rent；其余字段的负数一律拒绝。
		reason := ""
		switch {
		case item.OverdueDailyFee < 0:
			reason = "invalid_overdue_daily_fee"
		case item.ShippingFee < 0:
			reason = "invalid_shipping_fee"
		case item.Deposit != nil && *item.Deposit < 0:
			reason = "invalid_deposit"
		case item.DepositReducedEnabled != nil && *item.DepositReducedEnabled &&
			(item.DepositReduced == nil || *item.DepositReduced < 0):
			reason = "invalid_deposit_reduced"
		}
		if reason != "" {
			failed = append(failed, gin.H{"id": item.ID, "reason": reason})
			continue
		}

		// Parse current pricing
		var pricing map[string]interface{}
		if instrument.Pricing != "" {
			json.Unmarshal([]byte(instrument.Pricing), &pricing)
		}

		// Ensure pricing map exists
		if pricing == nil {
			pricing = map[string]interface{}{}
		}

		// Update pricing fields
		if item.DailyRent > 0 {
			pricing["daily_rent"] = item.DailyRent
		}
		// #2444 D2/D3: deposit 由前端显式提供才写；缺省时不得重算/改写
		// pricing.deposit（旧兜底会把历史未配置乐器归零）。
		// 历史形态（top=0、pricing.deposit>0）回传“列表显示值”视为未编辑，
		// 保持 top=0 + pricing 原值，继续回落定价。
		pricingDeposit, _ := pricing["deposit"].(float64)
		currentTopYuan := 0.0
		if instrument.Deposit != nil {
			currentTopYuan = (*instrument.Deposit).ToYuan()
		}
		legacyUnedited := item.Deposit != nil &&
			!instrumentDepositExplicit(&instrument) &&
			currentTopYuan == 0 &&
			pricingDeposit > 0 &&
			*item.Deposit == pricingDeposit
		writeDeposit := item.Deposit != nil && !legacyUnedited
		if writeDeposit {
			pricing["deposit"] = *item.Deposit
		}
		if item.DepositReducedEnabled != nil {
			if *item.DepositReducedEnabled {
				// 合法性已在上方判定（invalid_deposit_reduced → 逐条失败）。
				instrument.DepositReduced = models.ToCentsPtr(item.DepositReduced)
			} else {
				instrument.DepositReduced = nil
			}
		}
		pricing["shipping_fee"] = item.ShippingFee
		if item.OverdueDailyFee > 0 {
			pricing["overdue_daily_fee"] = item.OverdueDailyFee
		} else if item.DailyRent > 0 {
			pricing["overdue_daily_fee"] = item.DailyRent
		}

		// Marshal back to JSON
		updatedPricing, err := json.Marshal(pricing)
		if err != nil {
			log.Printf("[WARN] Failed to marshal pricing for instrument %s: %v", item.ID, err)
			failed = append(failed, gin.H{"id": item.ID, "reason": "marshal_failed"})
			continue
		}

		// Build pricing_overrides so CalculatePricing picks up manual values.
		// #3183 D2：按键合并（本次涉及的键写入，其余键原样保留），不再整体重建；
		// 历史 override 内容损坏 → 逐条 marshal_failed，绝不静默重建为空对象。
		//
		// #3193 D1：回退分支（`overdue == 0 && daily_rent > 0`）把回退值写入
		// `pricing.overdue_daily_fee`（权威口径），必须同时删除 `pricing_overrides`
		// 的同名键——读路径 override 优先（`services.CalculatePricing`），否则接口
		// 返回成功但生效值仍是旧 override，且列表（只读 pricing）与结算互相矛盾。
		// 与 api.md §5.6.2「写入权威位置即删除同名键」同口径；未提及的键仍全部保留。
		overrideSet := map[string]interface{}{}
		overrideRemove := make([]string, 0, 1)
		if item.DailyRent > 0 {
			overrideSet["daily_rent"] = item.DailyRent
		}
		if writeDeposit {
			overrideSet["deposit"] = pricing["deposit"]
		}
		overrideSet["shipping_fee"] = item.ShippingFee
		if item.OverdueDailyFee > 0 {
			overrideSet["overdue_daily_fee"] = item.OverdueDailyFee
		} else if item.DailyRent > 0 {
			// 回退：显式清理同名 override（`daily_rent <= 0` 的「未提及」既不 set 也不 remove）。
			overrideRemove = append(overrideRemove, "overdue_daily_fee")
		}
		mergedOverrides, mergeErr := mergePricingOverrides(instrument.PricingOverrides, overrideSet, overrideRemove)
		if mergeErr != nil {
			log.Printf("[WARN] Failed to merge pricing_overrides for instrument %s: %v", item.ID, mergeErr)
			failed = append(failed, gin.H{"id": item.ID, "reason": "marshal_failed"})
			continue
		}

		// Update database, scoped to user's org
		updateQuery := db.WithContext(ctx).Model(&models.Instrument{}).
			Where("id = ?", item.ID)
		if scopedDB, err := middleware.ApplyOrgScope(updateQuery, ctx); err == nil {
			updateQuery = scopedDB
		}
		updateFields := map[string]interface{}{
			"pricing":           string(updatedPricing),
			"pricing_overrides": mergedOverrides,
		}
		if writeDeposit {
			updateFields["deposit"] = models.ToCentsPtr(item.Deposit)
		}
		if item.DepositReducedEnabled != nil {
			updateFields["deposit_reduced"] = instrument.DepositReduced
		}
		if err := updateQuery.Updates(updateFields).Error; err != nil {
			log.Printf("[WARN] Failed to update pricing for instrument %s: %v", item.ID, err)
			failed = append(failed, gin.H{"id": item.ID, "reason": "update_failed"})
			continue
		}

		updatedCount++
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"updated": updatedCount,
			"failed":  failed,
		},
	})
}
