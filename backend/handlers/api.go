package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"github.com/chai2010/webp"
	"github.com/disintegration/imaging"
	"github.com/gin-gonic/gin"
	"golang.org/x/image/draw"
	"gorm.io/gorm"
	"image"
	"io"
	"log"
	"math/rand"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

func getAbsPath(relativePath string) string {
	execDir, _ := os.Getwd()
	return filepath.Join(execDir, relativePath)
}

func GetInstrumentByID(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "instrument id is required",
		})
		return
	}

	// Get tenant_id from context
	tenantID := middleware.GetTenantID(ctx)

	// #3246 D6: by-ID read uses the same visibility sentinel as writes.
	loaded, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, instrumentID)
	switch scopeStatus {
	case writeScopeNotFound:
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "instrument not found",
		})
		return
	case writeScopeForbidden:
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40300,
			"message": "无权操作该乐器：超出当前账号的数据范围",
		})
		return
	}
	instrument := *loaded

	// Parse JSON fields
	var specsArray []interface{}
	if instrument.Specifications != "" && instrument.Specifications != "{}" {
		if err := json.Unmarshal([]byte(instrument.Specifications), &specsArray); err != nil {
			specsArray = []interface{}{}
		}
	}
	if specsArray == nil {
		specsArray = []interface{}{}
	}

	// Get site_name and site_address from Site table
	var siteName = "-"
	var siteAddress = ""
	if instrument.SiteID != nil {
		var site models.Site
		if err := db.First(&site, "id = ?", instrument.SiteID).Error; err == nil {
			siteName = site.Name
			siteAddress = site.Address
		}
	}

	transitInfo := GetMerchantTransitInfo(c.Request.Context(), instrument.TenantID)
	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		siteAddress = transitInfo.Address
	}

	// #3568: price fields are only returned to inventory managers / system-level
	// readers. Non-managers omit base_daily_rate / total_price / pricing entirely
	// (and skip the pricing fallback calculation).
	canViewPrice := middleware.CanViewInstrumentPrice(ctx)
	var pricingField json.RawMessage
	if canViewPrice {
		// Compute pricing fallback: if instrument has no explicit pricing, use CalculatePricing with merchant defaults
		pricingField = json.RawMessage(instrument.Pricing)
		if instrument.Pricing == "" || instrument.Pricing == "{}" || instrument.Pricing == "[]" {
			var mConfig models.MerchantPricingConfig
			configJSON := "{}"
			if err := db.Where("tenant_id = ?", instrument.TenantID).First(&mConfig).Error; err != nil {
				if err == gorm.ErrRecordNotFound {
					var defaultTemplate models.PricingTemplate
					if err2 := db.Where("is_system_default = ? AND is_active = ?", true, true).First(&defaultTemplate).Error; err2 == nil {
						configJSON = defaultTemplate.ConfigSchema
					}
				}
			} else {
				configJSON = mConfig.Config
			}
			baseRate := 0.0
			if instrument.BaseDailyRate != nil {
				baseRate = (*instrument.BaseDailyRate).ToYuan()
			}
			totalPrice := 0.0
			if instrument.TotalPrice != nil {
				totalPrice = (*instrument.TotalPrice).ToYuan()
			}
			computed := services.CalculatePricing(baseRate, totalPrice, configJSON, instrument.PricingOverrides, instrument.Pricing)
			// Object-format pricing (single source of truth, #1487): base_daily_rate
			// matches the first tier so detail-page displays stay consistent.
			computedObj := map[string]interface{}{
				"daily_rent":      computed.BaseDailyRate,
				"base_daily_rate": computed.BaseDailyRate,
				"tiers":           computed.Tiers,
				"deposit":         computed.Deposit,
				"deposit_mode":    computed.DepositMode,
				"shipping_fee":    computed.ShippingFee,
			}
			raw, _ := json.Marshal(computedObj)
			pricingField = json.RawMessage(raw)
		}
	}

	// Resolve video URL from instrument_media storage_key (fallback to instrument.Video)
	videoURL := instrument.Video
	var mediaVideo models.InstrumentMedia
	if db.Where("instrument_id = ? AND file_type = 'video'", instrumentID).
		Order("created_at desc").First(&mediaVideo).Error == nil {
		videoURL = "/uploads/media/" + normalizeMediaKey(mediaVideo.StorageKey)
	}

	instrumentMap := map[string]interface{}{
		"id":            instrument.ID,
		"tenant_id":     instrument.TenantID,
		"org_id":        instrument.OrgID,
		"category_id":   instrument.CategoryID,
		"category_name": instrument.CategoryName,
		"sn":            instrument.SN,
		"level_id":      instrument.LevelID,
		"level_name":    instrument.LevelName,
		"site_id":       instrument.SiteID,
		"site_name":     siteName,
		"site_address":  siteAddress,
		"description":   instrument.Description,
		"images":        json.RawMessage(instrument.Images),
		"video":         videoURL,
		"poster":        instrument.Poster,
		"cover_image":   instrument.CoverImage,
		"stock_status":  instrument.StockStatus,
		"status":        instrument.StockStatus,
		// Repair workflow fields (#1868): RepairWorkflow.jsx drives all action
		// panels (start / records / takeover / accept) from these values.
		"repair_status":      instrument.RepairStatus,
		"repair_worker_id":   instrument.RepairWorkerID,
		"repair_worker_name": repairWorkerName(ctx, instrument.RepairWorkerID, db, instrument.TenantID),
		"current_site_id":    instrument.CurrentSiteID, // #1884: site-scoped UI gating
		"created_at":         instrument.CreatedAt,
		"updated_at":         instrument.UpdatedAt,
		"specifications":     specsArray,
	}
	if canViewPrice {
		instrumentMap["base_daily_rate"] = instrument.BaseDailyRate
		instrumentMap["total_price"] = instrument.TotalPrice
		instrumentMap["pricing"] = pricingField
	}

	// Fetch dynamic properties from instrument_properties table
	var instrumentProps []models.InstrumentProperty
	db.Where("instrument_id = ?", instrumentID).Find(&instrumentProps)
	propsMap := make(map[string][]string)
	for _, prop := range instrumentProps {
		propsMap[prop.PropertyName] = append(propsMap[prop.PropertyName], prop.Value)
	}

	// Merge with all property definitions (even unassigned)
	var propDefs []models.Property
	query := db.Where("scope_type = ?", "global")
	if instrument.CategoryID != nil {
		query = query.Or("related_category_id = ?", *instrument.CategoryID)
	}
	query.Find(&propDefs)
	for _, p := range propDefs {
		if _, exists := propsMap[p.Name]; !exists {
			propsMap[p.Name] = []string{}
		}
	}
	instrumentMap["properties"] = propsMap

	// Fetch booker info for reserved instruments (staff only)
	if instrument.StockStatus == models.StockStatusRented {
		var order models.Order
		if err := db.Where("instrument_id = ?", instrumentID).
			Where("status NOT IN ?", []string{models.OrderStatusCancelled, models.OrderStatusCompleted}).
			Order("created_at DESC").
			Limit(1).
			First(&order).Error; err == nil {
			// Get user info (#3302: 展示名经解析器，展示租户 = 订单租户，受众按当前请求)
			var user models.User
			if err := db.First(&user, "id = ?", order.UserID).Error; err == nil {
				bookerNames := loadDisplayNames(ctx, db, order.TenantID, displayAudience(ctx), []models.User{user})
				instrumentMap["booker_name"] = bookerNames[user.ID]
				instrumentMap["booker_phone"] = user.Phone
				instrumentMap["booker_email"] = user.Email
			}
			// #2010 S2: 收货地址取自 orders.delivery_address
			if order.DeliveryAddress != nil {
				instrumentMap["delivery_address"] = *order.DeliveryAddress
			}
		}
	}

	// Return instrument data with parsed JSON
	instrumentMap["transit_info"] = nil
	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		instrumentMap["transit_info"] = map[string]string{
			"address": transitInfo.Address,
			"phone":   transitInfo.Phone,
			"contact": transitInfo.ContactName,
		}
	}

	// Fetch media from instrument_media table
	var mediaList []models.InstrumentMedia
	if err := db.Where("instrument_id = ? AND tenant_id = ?", instrumentID, tenantID).
		Order("sort_order asc, created_at desc").
		Find(&mediaList).Error; err == nil && len(mediaList) > 0 {
		type mediaItem struct {
			BatchID    string `json:"batch_id"`
			BatchType  string `json:"batch_type"`
			FileType   string `json:"file_type"`
			StorageKey string `json:"storage_key"`
			URL        string `json:"url"`
			ThumbURL   string `json:"thumb_url,omitempty"`
			SortOrder  int    `json:"sort_order"`
		}
		type batchInfo struct {
			BatchID   string `json:"batch_id"`
			BatchType string `json:"batch_type"`
			Count     int    `json:"count"`
			CreatedAt string `json:"created_at"`
		}
		var displayItems []mediaItem
		var videoItem *mediaItem
		batchesMap := make(map[string]*batchInfo)
		thumbMap := make(map[string]string)
		for _, m := range mediaList {
			url := "/uploads/media/" + m.StorageKey
			if m.FileType == "video_thumb" {
				thumbMap[m.BatchID] = url
				continue
			}
			item := mediaItem{
				BatchID:    m.BatchID,
				BatchType:  m.BatchType,
				FileType:   m.FileType,
				StorageKey: m.StorageKey,
				URL:        url,
				SortOrder:  m.SortOrder,
			}
			if m.IsDisplay && m.FileType != "video" {
				displayItems = append(displayItems, item)
			}
			if m.FileType == "video" {
				videoItem = &item
			}
			if _, ok := batchesMap[m.BatchID]; !ok {
				batchesMap[m.BatchID] = &batchInfo{
					BatchID:   m.BatchID,
					BatchType: m.BatchType,
					CreatedAt: m.CreatedAt.Format(time.RFC3339),
				}
			}
			batchesMap[m.BatchID].Count++
		}
		if videoItem != nil {
			if thumbURL, ok := thumbMap[videoItem.BatchID]; ok {
				videoItem.ThumbURL = thumbURL
			}
		}
		var batches []batchInfo
		for _, b := range batchesMap {
			batches = append(batches, *b)
		}
		instrumentMap["media"] = gin.H{
			"display": displayItems,
			"batches": batches,
			"video":   videoItem,
		}
	} else {
		instrumentMap["media"] = gin.H{
			"display": []interface{}{},
			"batches": []interface{}{},
			"video":   nil,
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": instrumentMap,
	})
}

// repairWorkerName resolves the display name for an instrument's assigned
// repair worker (#1868/#3302). Display-only field: lookup failures are logged
// as a warning and return nil — they must never fail the instrument detail request.
// (#1873) worker ids store the IAM sub (JWT sub), not users.id — the two
// diverge for most users; resolve by iam_sub via the shared resolver adapter.
// #3302 Bug 3: tenantID 必须是乐器/业务行租户，不得按 users.tenant_id 推断。
func repairWorkerName(ctx context.Context, workerID *string, db *gorm.DB, tenantID string) *string {
	if workerID == nil || *workerID == "" {
		return nil
	}
	names := resolveUserNamesByIAMSub(ctx, db, tenantID, []string{*workerID})
	if name := names[*workerID]; name != "" {
		return &name
	}
	return nil
}

// resolveUserNamesByIAMSub batch-resolves display names for IAM subs (#1873/#3302).
// 只委托 display_name.go 适配层（受众按请求上下文判定，不再自行拼接 name→username→phone）。
func resolveUserNamesByIAMSub(ctx context.Context, db *gorm.DB, tenantID string, iamSubs []string) map[string]string {
	return loadDisplayNamesByIDsForTenant(ctx, db, tenantID, displayAudience(ctx), iamSubs)
}

// instrumentScope is the single instrument visibility predicate (#3241).
//
// SiteIDs/OrgIDs are the resolved visible set; Deny marks a staff identity whose
// scope cannot be resolved (write paths must fail closed). The read paths
// (list/export/ledger/sort) ignore Deny and keep their historical fail-open
// behaviour so their SQL shape does not change.
type instrumentScope struct {
	SiteIDs []string
	OrgIDs  []string
	Deny    bool
}

// staffScopeDenyRole reports whether role is a staff role that must always
// resolve to a concrete visible set. system_admin / platform_staff / customer
// domains are intentionally unscoped.
func staffScopeDenyRole(role string) bool {
	switch role {
	case middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember, middleware.BusinessRoleMerchantAdmin:
		return true
	default:
		return false
	}
}

// resolveInstrumentScope (#1911 / #3241): scope of the by-ID write sentinel
// (loadInstrumentForWrite). Site-level staff and repair technicians keep the
// site-membership set #1911/#3241 defined for writes; operators without site
// membership rows and admin roles fall back to the org scope.
//
// #3234: the READ paths no longer use this function — see
// applyInstrumentListScope for the single read predicate.
func resolveInstrumentScope(db *gorm.DB, ctx context.Context) instrumentScope {
	role := middleware.GetBusinessRole(ctx)
	if role == middleware.BusinessRoleSiteAdmin || role == middleware.BusinessRoleSiteMember {
		memberships := resolveOperatorSiteMemberships(db, middleware.GetUserID(ctx))
		if len(memberships) > 0 {
			siteIDs := make([]string, 0, len(memberships))
			for _, m := range memberships {
				siteIDs = append(siteIDs, m.SiteID)
			}
			return instrumentScope{SiteIDs: siteIDs}
		}
	}
	orgIDs, err := middleware.GetVisibleOrgIDs(ctx)
	if err != nil {
		// Write paths must not fall open on a resolution error (#3241 D4).
		return instrumentScope{Deny: true}
	}
	return instrumentScope{OrgIDs: orgIDs, Deny: orgIDs == nil && staffScopeDenyRole(role)}
}

// apply narrows q to the resolved visible set. Deny is deliberately ignored
// here: the caller decides how to fail (write sentinel denies explicitly).
func (s instrumentScope) apply(q *gorm.DB) *gorm.DB {
	if len(s.SiteIDs) > 0 {
		return q.Where("site_id IN ?", s.SiteIDs)
	}
	if s.OrgIDs != nil {
		return q.Where("org_id IN ?", s.OrgIDs)
	}
	return q
}

// applyInstrumentListScope (#3234): 乐器可见性 = 当前登录组织上下文——唯一谓词
// middleware.GetVisibleOrgIDs（经 ApplyOrgScope），与订单（#2621 D8/D9）、库存
// （GetRentSetting）、网点列表（ListSites）与丢失台账（#2515）同口径。
//
// #1911 → #3234：撤销「按 site_members 全部站点聚合」的旧特例。多网点员工只看到
// **当前登录网点**（JWT oid = 登录时选定的网点）；商户直属身份（oid == tid）由
// GetVisibleOrgIDs 提供商户子树。成员行不再参与乐器**读取**可见性判定（按 ID 的
// 写入哨兵属 #3241，见 resolveInstrumentScope）。
//
// db 形参保留以稳定 6 处调用点（Go 允许未使用形参）；口径只在这里，调用方不得
// 各自再写一份过滤（筛选选项/批量删除/排序/导出/丢失台账都复用它）。
func applyInstrumentListScope(db *gorm.DB, ctx context.Context, query *gorm.DB) *gorm.DB {
	if scopedDB, err := middleware.ApplyOrgScope(query, ctx); err == nil {
		return scopedDB
	}
	return query
}

func GetInstruments(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))

	if page < 1 {
		page = 1
	}
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	offset := (page - 1) * pageSize

	query := db.Model(&models.Instrument{})

	tenantID := middleware.GetTenantID(ctx)
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}

	// #1911: multi-site staff/technicians see every site they belong to.
	query = applyInstrumentListScope(db, ctx, query)

	if sn := c.Query("sn"); sn != "" {
		query = query.Where("sn ILIKE ?", "%"+sn+"%")
	}
	if categoryID := c.Query("category_id"); categoryID != "" {
		// #1843: 顶级分类须筛出全部后代分类的乐器（与 public 端同语义）。
		// 旧实现仅含一层直接子级（parent_id = X OR id = X），分类加深即漏。
		childIDs := getDescendantCategoryIDs(db, categoryID)
		if len(childIDs) > 0 {
			query = query.Where("category_id IN ?", childIDs)
		} else {
			query = query.Where("category_id = ?", categoryID)
		}
	}
	if levelID := c.Query("level_id"); levelID != "" {
		query = query.Where("level_id = ?", levelID)
	}
	if stockStatus := c.Query("stock_status"); stockStatus != "" {
		query = query.Where("stock_status = ?", stockStatus)
	}
	// #2140：附加可选排除状态（csv）——服务端角色状态范围（非管理员排除 lost/archived/sold）
	if excludeStatus := c.Query("exclude_status"); excludeStatus != "" {
		query = query.Where("stock_status NOT IN ?", strings.Split(excludeStatus, ","))
	}

	sortParam := c.DefaultQuery("sort", "sort_order")
	// #2241（方案 A）：默认视图按分类分组，组内按 sort_order 排序——
	// 与 SortInstrument 的「分类内排序」语义一致（旧全局 sort_order 顺序会
	// 使组内换位在其他组 0 值记录间“乱跳”）。
	orderClause := "category_id ASC, sort_order ASC, created_at DESC, id ASC"
	switch sortParam {
	case "created_at", "+created_at":
		orderClause = "created_at ASC"
	case "-created_at":
		orderClause = "created_at DESC"
	}
	query = query.Order(orderClause)

	var total int64
	if err := query.Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to count instruments",
		})
		return
	}

	// Get paginated results
	var instruments []models.Instrument
	if err := query.Offset(offset).Limit(pageSize).Find(&instruments).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to fetch instruments",
		})
		return
	}

	// Build thumbnail map from InstrumentMedia (prefer is_display=true, fallback to any image)
	thumbMap := make(map[string]string)
	var instIDs []string
	for _, inst := range instruments {
		instIDs = append(instIDs, inst.ID)
	}
	var allMedia []models.InstrumentMedia
	if len(instIDs) > 0 {
		// First pass: get display images
		db.Where("instrument_id IN ? AND file_type = ? AND is_display = ?", instIDs, "image", true).
			Order("sort_order asc, created_at desc").Find(&allMedia)
		for _, m := range allMedia {
			if m.InstrumentID == nil {
				continue
			}
			id := *m.InstrumentID
			if _, exists := thumbMap[id]; !exists {
				key := normalizeMediaKey(m.StorageKey)
				storageSvc := services.NewMediaStorage()
				url, _ := storageSvc.GetURL(ctx, key)
				if url == "" {
					url = "/uploads/media/" + key
				}
				thumbMap[id] = url
			}
		}
		// Second pass: fallback to any image for instruments still missing thumbnail
		db.Where("instrument_id IN ? AND file_type = ? AND is_display = ?", instIDs, "image", false).
			Order("sort_order asc, created_at desc").Find(&allMedia)
		for _, m := range allMedia {
			if m.InstrumentID == nil {
				continue
			}
			id := *m.InstrumentID
			if _, exists := thumbMap[id]; !exists {
				key := normalizeMediaKey(m.StorageKey)
				storageSvc := services.NewMediaStorage()
				url, _ := storageSvc.GetURL(ctx, key)
				if url == "" {
					url = "/uploads/media/" + key
				}
				thumbMap[id] = url
			}
		}
	}

	// Process instruments to parse specifications and pricing into specs array
	var responseInstruments []map[string]interface{}
	// #2528 D6: merchant pricing config is loaded at most once per request.
	pricingConfigCache := map[string]string{}
	// #3568: price fields are conditional on the caller's business role.
	canViewPrice := middleware.CanViewInstrumentPrice(ctx)
	for _, instrument := range instruments {
		// Get site_name from Site table if SiteID exists
		var siteName = "-"
		if instrument.SiteID != nil {
			var site models.Site
			if err := db.First(&site, "id = ?", instrument.SiteID).Error; err == nil {
				siteName = site.Name
			}
		}
		// Get category_name from Category table if CategoryID exists
		var catName string
		if instrument.CategoryID != nil {
			var cat models.Category
			if err := database.GetDB().First(&cat, "id = ?", *instrument.CategoryID).Error; err == nil {
				catName = cat.Name
			}
		}

		instrumentMap := map[string]interface{}{
			"id":             instrument.ID,
			"tenant_id":      instrument.TenantID,
			"org_id":         instrument.OrgID,
			"sn":             instrument.SN,
			"site_id":        instrument.SiteID,
			"site_name":      siteName,
			"category_id":    instrument.CategoryID,
			"category_name":  catName,
			"level_id":       instrument.LevelID,
			"level_name":     instrument.LevelName,
			"description":    instrument.Description,
			"images":         json.RawMessage(instrument.Images),
			"thumbnail":      thumbMap[instrument.ID],
			"video":          instrument.Video,
			"poster":         instrument.Poster,
			"stock_status":   instrument.StockStatus,
			"status":         instrument.StockStatus,
			"created_at":     instrument.CreatedAt,
			"updated_at":     instrument.UpdatedAt,
			"specifications": json.RawMessage(instrument.Specifications),
		}

		if canViewPrice {
			instrumentMap["base_daily_rate"] = instrument.BaseDailyRate
			instrumentMap["pricing"] = json.RawMessage(instrument.Pricing)
			// #2528: additive pricing fields — same single-source helpers as pricing-v2
			// (resolved_daily_rate / deposit / deposit_reduced, all in cents).
			listPricing := instrumentListPriceFields(ctx, &instrument, pricingConfigCache)
			instrumentMap["resolved_daily_rate"] = listPricing.ResolvedDailyRate
			if listPricing.Deposit != nil {
				instrumentMap["deposit"] = *listPricing.Deposit
			} else {
				instrumentMap["deposit"] = nil
			}
			if listPricing.DepositReduced != nil {
				instrumentMap["deposit_reduced"] = *listPricing.DepositReduced
			} else {
				instrumentMap["deposit_reduced"] = nil
			}
			// #2537: overdue rent column (cents); same chain as pricing-v2.
			if listPricing.OverdueDailyFee != nil {
				instrumentMap["overdue_daily_fee"] = *listPricing.OverdueDailyFee
			} else {
				instrumentMap["overdue_daily_fee"] = nil
			}
		}

		// Fetch dynamic properties from instrument_properties table
		var instrumentProps []models.InstrumentProperty
		if err := db.Where("instrument_id = ?", instrument.ID).Find(&instrumentProps).Error; err == nil {
			propsMap := make(map[string][]string)
			for _, prop := range instrumentProps {
				propsMap[prop.PropertyName] = append(propsMap[prop.PropertyName], prop.Value)
			}
			instrumentMap["properties"] = propsMap
		} else {
			instrumentMap["properties"] = map[string]interface{}{}
		}

		// Parse specifications JSON
		var specs []map[string]interface{}
		if instrument.Specifications != "" && instrument.Specifications != "{}" {
			if err := json.Unmarshal([]byte(instrument.Specifications), &specs); err != nil {
				log.Printf("[WARN] Failed to parse specifications for instrument %s: %v", instrument.ID, err)
			}
		}

		// If specs is empty, try parsing as object and convert to single-element array
		if len(specs) == 0 && instrument.Specifications != "" && instrument.Specifications != "{}" {
			var specObj map[string]interface{}
			if err := json.Unmarshal([]byte(instrument.Specifications), &specObj); err == nil {
				specs = []map[string]interface{}{specObj}
			}
		}

		// Parse pricing JSON and merge into specs (managers only; never leak via specs)
		if canViewPrice && instrument.Pricing != "" && instrument.Pricing != "{}" {
			var pricing map[string]interface{}
			if err := json.Unmarshal([]byte(instrument.Pricing), &pricing); err == nil {
				// If specs is empty, create one from pricing
				if len(specs) == 0 {
					specs = []map[string]interface{}{pricing}
				} else {
					// Merge pricing into first spec (maintain backward compatibility)
					for k, v := range pricing {
						if len(specs) > 0 {
							specs[0][k] = v
						}
					}
				}
			}
		}

		// Add specifications to response
		instrumentMap["specifications"] = specs

		// Calculate total stock from specs
		totalStock := 0
		for _, spec := range specs {
			if stock, ok := spec["stock"].(float64); ok {
				totalStock += int(stock)
			} else if stock, ok := spec["stock"].(int); ok {
				totalStock += stock
			}
		}
		instrumentMap["stock"] = totalStock

		responseInstruments = append(responseInstruments, instrumentMap)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":       responseInstruments,
			"total":      total,
			"page":       page,
			"pageSize":   pageSize,
			"totalPages": (total + int64(pageSize) - 1) / int64(pageSize),
		},
	})
}

func GetInstrumentFilterOptions(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	query := db.Model(&models.Instrument{}).Where("tenant_id = ?", tenantID)
	// #1911: same multi-site scope as the instrument list.
	query = applyInstrumentListScope(db, ctx, query)

	type categoryOption struct {
		CategoryID   string `json:"category_id"`
		CategoryName string `json:"category_name"`
	}
	var categories []categoryOption
	database.GetDB().Model(&models.Category{}).
		Select("id AS category_id, name AS category_name").
		Find(&categories)

	type levelOption struct {
		LevelID   string `json:"level_id"`
		LevelName string `json:"level_name"`
	}
	var levels []levelOption
	db.Raw(`SELECT DISTINCT i.level_id, l.caption AS level_name
		FROM instruments i
		JOIN instrument_levels l ON l.id = i.level_id
		WHERE i.tenant_id = ? AND i.level_id IS NOT NULL`, tenantID).Scan(&levels)

	type statusOption struct {
		Value string `gorm:"column:stock_status" json:"value"`
	}
	var statuses []statusOption
	query.Select("DISTINCT stock_status").Find(&statuses)

	type siteOption struct {
		SiteID   string `json:"site_id"`
		SiteName string `json:"site_name"`
	}
	var sites []siteOption
	// #3234 D3：下拉候选 = 列表作用域（同一谓词）——只列出可见组织下的网点，
	// 否则多网点员工会看到「可点但必空」的网点。用 s.org_id 显式限定列名，避免与
	// instruments.org_id 二义。
	siteQuery := db.Table("instruments AS i").
		Select("DISTINCT i.site_id, s.name AS site_name").
		Joins("JOIN sites s ON s.id = i.site_id").
		Where("i.tenant_id = ? AND i.site_id IS NOT NULL", tenantID)
	if orgIDs, err := middleware.GetVisibleOrgIDs(ctx); err == nil && orgIDs != nil {
		siteQuery = siteQuery.Where("s.org_id IN ?", orgIDs)
	}
	siteQuery.Scan(&sites)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"categories": categories,
			"levels":     levels,
			"statuses":   statuses,
			"sites":      sites,
		},
	})
}

func GetCategories(c *gin.Context) {
	db := database.GetDB()

	var categories []models.Category
	if err := db.Order("sort ASC, created_at ASC").
		Find(&categories).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to fetch categories",
		})
		return
	}

	categoryMap := make(map[string]map[string]interface{})
	result := make([]map[string]interface{}, 0)

	for _, cat := range categories {
		categoryData := map[string]interface{}{
			"id":        cat.ID,
			"name":      cat.Name,
			"icon":      cat.Icon,
			"level":     cat.Level,
			"sort":      cat.Sort,
			"visible":   cat.Visible,
			"parent_id": cat.ParentID,
		}

		if cat.ParentID == nil {
			categoryData["sub_categories"] = []map[string]interface{}{}
			categoryMap[cat.ID] = categoryData
			result = append(result, categoryData)
		}
	}

	for _, cat := range categories {
		if cat.ParentID != nil {
			if parent, exists := categoryMap[*cat.ParentID]; exists {
				if subCats, ok := parent["sub_categories"].([]map[string]interface{}); ok {
					parent["sub_categories"] = append(subCats, map[string]interface{}{
						"id":      cat.ID,
						"name":    cat.Name,
						"icon":    cat.Icon,
						"level":   cat.Level,
						"sort":    cat.Sort,
						"visible": cat.Visible,
					})
				}
			}
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": result},
	})
}

// GetCategoryChildren retrieves direct children of a category for TreeSelect
func GetCategoryChildren(c *gin.Context) {
	db := database.GetDB()
	parentID := c.Param("id")

	var categories []models.Category
	query := db.Model(&models.Category{})

	if parentID == "0" || parentID == "" {
		query = query.Where("parent_id IS NULL")
	} else {
		query = query.Where("parent_id = ?", parentID)
	}

	if err := query.Order("sort ASC").Find(&categories).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to fetch category children",
		})
		return
	}

	var result []map[string]interface{}
	for _, cat := range categories {
		hasChildren := false
		var count int64
		db.Model(&models.Category{}).Where("parent_id = ?", cat.ID).Count(&count)
		if count > 0 {
			hasChildren = true
		}

		result = append(result, map[string]interface{}{
			"id":          cat.ID,
			"name":        cat.Name,
			"icon":        cat.Icon,
			"level":       cat.Level,
			"sort":        cat.Sort,
			"visible":     cat.Visible,
			"parent_id":   cat.ParentID,
			"isLeaf":      !hasChildren,
			"hasChildren": hasChildren,
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": result},
	})
}

// GetCategoryByID gets a single category by ID
func GetCategoryByID(c *gin.Context) {
	db := database.GetDB()
	categoryID := c.Param("id")

	var category models.Category
	if err := db.Where("id = ?", categoryID).First(&category).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "Category not found",
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to fetch category",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": category,
	})
}

// nextCategorySort returns the next order position (max+1) within the given
// parent scope. parentID nil or empty means the top level. Shared by level 1
// and level 2 so both levels behave identically (#2133).
func nextCategorySort(db *gorm.DB, parentID *string) int {
	q := db.Model(&models.Category{})
	if parentID != nil && *parentID != "" {
		q = q.Where("parent_id = ?", *parentID)
	} else {
		q = q.Where("parent_id IS NULL OR parent_id = ''")
	}

	var maxSort int
	q.Select("COALESCE(MAX(sort), 0)").Scan(&maxSort)
	return maxSort + 1
}

// CreateCategory creates a new category
func CreateCategory(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	unscopedDB := database.GetDB()
	tenantID := middleware.GetTenantID(ctx)

	// #2133: `level` is derived from parent_id and `sort` is auto-assigned by
	// nextCategorySort — both are intentionally absent from the request body so
	// no caller can believe they are honoured here.
	var req struct {
		Name     string  `json:"name" binding:"required"`
		Icon     string  `json:"icon"`
		Visible  bool    `json:"visible"`
		ParentID *string `json:"parent_id"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// Check name uniqueness (platform-wide)
	var existingCategory models.Category
	if err := unscopedDB.Where("name = ?", req.Name).First(&existingCategory).Error; err == nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "分类名称已存在",
		})
		return
	}

	category := models.Category{
		TenantID: tenantID,
		Name:     req.Name,
		Icon:     req.Icon,
		Visible:  req.Visible,
		ParentID: req.ParentID,
	}

	// #2133: level is derived from parent_id; sort is auto-assigned as
	// max+1 within the same parent scope for BOTH levels, so new categories
	// always append to the end of their sibling list regardless of level.
	category.Level = 1
	if req.ParentID != nil && *req.ParentID != "" {
		category.Level = 2
	}
	category.Sort = nextCategorySort(unscopedDB, req.ParentID)

	if err := db.Create(&category).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to create category",
			"error":   err.Error(),
		})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20100,
		"data":    category,
		"message": "Category created successfully",
	})
}

// UpdateCategory updates an existing category
func UpdateCategory(c *gin.Context) {
	unscopedDB := database.GetDB()
	categoryID := c.Param("id")

	// #2133: every field is a pointer so that "absent" is distinguishable from
	// an explicit zero value. This lets partial updates work — e.g. the hide
	// button sends only {visible: false} without wiping name/icon.
	var req struct {
		Name     *string `json:"name"`
		Icon     *string `json:"icon"`
		Visible  *bool   `json:"visible"`
		Sort     *int    `json:"sort"`
		ParentID *string `json:"parent_id"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// Load the full record first; absent fields keep their stored values.
	var target models.Category
	if err := unscopedDB.Where("id = ?", categoryID).First(&target).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Category not found",
		})
		return
	}

	// Check name uniqueness (platform-wide, exclude self) only when a name was
	// actually provided — otherwise an absent name would falsely collide.
	if req.Name != nil {
		var existingCategory models.Category
		if err := unscopedDB.Where("name = ? AND id != ?", *req.Name, categoryID).First(&existingCategory).Error; err == nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "分类名称已存在",
			})
			return
		}
		target.Name = *req.Name
	}

	if req.Icon != nil {
		target.Icon = *req.Icon
	}

	if req.Visible != nil {
		target.Visible = *req.Visible
	}

	// sort is a pure ordering value (#2133): any integer is legal, including 0
	// and negatives. No `> 0` sentinel guard here.
	if req.Sort != nil {
		target.Sort = *req.Sort
	}

	// parent_id drives level — level is a derived field, never taken from the
	// request body.
	if req.ParentID != nil {
		// Empty string means "promote to top level" -> clear parent_id (NULL).
		if *req.ParentID == "" {
			target.ParentID = nil
			target.Level = 1
		} else {
			target.ParentID = req.ParentID
			target.Level = 2
		}
	}

	// Save the whole record: GORM's Updates(struct) skips zero values, which
	// would make it impossible to explicitly clear icon or set sort to 0.
	if err := unscopedDB.Save(&target).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to update category",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"data":    target,
		"message": "Category updated successfully",
	})
}

// DeleteCategory deletes a category
func DeleteCategory(c *gin.Context) {
	unscopedDB := database.GetDB()
	categoryID := c.Param("id")

	// Check if category has children
	var childCount int64
	unscopedDB.Model(&models.Category{}).Where("parent_id = ?", categoryID).Count(&childCount)
	if childCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "该分类下存在子分类，无法删除",
		})
		return
	}

	// Check if any instruments use this category (cross-tenant check)
	var instrumentCount int64
	unscopedDB.Model(&models.Instrument{}).Where("category_id = ?", categoryID).Count(&instrumentCount)
	if instrumentCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "该分类下存在乐器，无法删除",
		})
		return
	}

	// Delete category
	if err := unscopedDB.Where("id = ?", categoryID).Delete(&models.Category{}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to delete category",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "Category deleted successfully",
	})
}

// UpdateCategorySort batch updates category sort order
func UpdateCategorySort(c *gin.Context) {
	db := database.GetDB()

	var req struct {
		Items []struct {
			ID string `json:"id" binding:"required"`
			// #2133: no `binding:"required"` on Sort — `required` rejects the
			// zero value, but sort is a pure ordering value where 0 (and
			// negatives) are legitimate positions.
			Sort int `json:"sort"`
		} `json:"items" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err, bindmsg.ScopeCategory),
		})
		return
	}

	tx := db.Begin()
	for _, item := range req.Items {
		if err := tx.Model(&models.Category{}).
			Where("id = ?", item.ID).
			Update("sort", item.Sort).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to update category sort",
			})
			return
		}
	}
	tx.Commit()

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "Category sort updated successfully",
	})
}

func HandleUpload(c *gin.Context) {
	// #2075: 路由在 userOptionalAuth 组（顾客上下文 tid="" 也可上传）；
	// 匿名请求（Optional 拦截器不注入 claims → GetUserID 为空）仍拒绝 —— #1681 保护不变
	if middleware.GetUserID(c.Request.Context()) == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录后再上传文件"})
		return
	}
	c.Request.ParseMultipartForm(100 << 20)
	file, err := c.FormFile("file")
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "请选择要上传的文件",
		})
		return
	}

	mimeType := file.Header.Get("Content-Type")
	isImage := mimeType == "image/jpeg" || mimeType == "image/png" || mimeType == "image/gif" || mimeType == "image/webp"
	isVideo := mimeType == "video/mp4" || mimeType == "video/webm" || mimeType == "video/quicktime"
	// #1967：发票/凭证场景需 PDF
	isPDF := mimeType == "application/pdf"

	if !isImage && !isVideo && !isPDF {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "文件格式不支持，请上传 JPEG、PNG、GIF、WebP、MP4、WebM、MOV 或 PDF 文件",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())
	maxSizeBytes := int64(10 * 1024 * 1024)

	var imageMaxSize, videoMaxSize string
	if tenantID != "" {
		var s models.SystemSetting
		if err := db.Where("tenant_id = ? AND setting_key = 'upload_image_max_size'", tenantID).First(&s).Error; err == nil {
			imageMaxSize = s.SettingValue
		}
		if err := db.Where("tenant_id = ? AND setting_key = 'upload_video_max_size'", tenantID).First(&s).Error; err == nil {
			videoMaxSize = s.SettingValue
		}
	} else {
		imageMaxSize = os.Getenv("UPLOAD_IMAGE_MAX_SIZE")
		videoMaxSize = os.Getenv("UPLOAD_VIDEO_MAX_SIZE")
	}

	if isImage || isPDF {
		if imageMaxSize != "" {
			if parsed, err := strconv.Atoi(imageMaxSize); err == nil && parsed > 0 {
				maxSizeBytes = int64(parsed * 1024 * 1024)
			}
		} else if envSize := os.Getenv("UPLOAD_MAX_SIZE"); envSize != "" {
			if parsed, err := strconv.Atoi(envSize); err == nil && parsed > 0 {
				maxSizeBytes = int64(parsed * 1024 * 1024)
			}
		}
	} else {
		maxSizeBytes = int64(100 * 1024 * 1024)
		if videoMaxSize != "" {
			if parsed, err := strconv.Atoi(videoMaxSize); err == nil && parsed > 0 {
				maxSizeBytes = int64(parsed * 1024 * 1024)
			}
		}
	}

	if file.Size > maxSizeBytes {
		maxMB := maxSizeBytes / 1024 / 1024
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": fmt.Sprintf("文件过大，最大支持 %dMB", maxMB),
		})
		return
	}

	ext := filepath.Ext(file.Filename)
	timestamp := time.Now().UnixNano()
	randomStr := fmt.Sprintf("%08x", rand.Int31())
	filename := fmt.Sprintf("%d_%s%s", timestamp, randomStr, ext)

	reader, err := file.Open()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50002,
			"message": "打开上传文件失败，请稍后重试",
		})
		return
	}
	defer reader.Close()

	storage := services.NewMediaStorage()

	if isImage {
		data, err := io.ReadAll(reader)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取图片失败，请换一张图片重试"})
			return
		}

		src, err := imaging.Decode(bytes.NewReader(data), imaging.AutoOrientation(true))
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "图片解析失败，请换一张图片重试"})
			return
		}

		bounds := src.Bounds()
		w := bounds.Dx()

		var final image.Image
		if w > 1040 {
			ratio := float64(1040) / float64(w)
			newW := 1040
			newH := int(float64(bounds.Dy()) * ratio)
			if newH < 1 {
				newH = 1
			}
			dst := image.NewRGBA(image.Rect(0, 0, newW, newH))
			draw.CatmullRom.Scale(dst, dst.Bounds(), src, src.Bounds(), draw.Over, nil)
			final = dst
		} else {
			final = src
		}

		var buf bytes.Buffer
		if err := webp.Encode(&buf, final, &webp.Options{Quality: 80}); err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "图片处理失败，请稍后重试"})
			return
		}

		webpFilename := strings.TrimSuffix(filename, ext) + ".webp"
		if err := storage.Upload(c.Request.Context(), webpFilename, &buf, "image/webp"); err != nil {
			log.Printf("[HandleUpload] save webp failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50003,
				"message": "文件保存失败，请稍后重试",
			})
			return
		}

		if err := services.NewMediaRegistry().RegisterAsset(c.Request.Context(), webpFilename, services.SourceTypeContentImage, "", int64(buf.Len()), "image"); err != nil {
			log.Printf("[MediaRegistry] register asset %s failed: %v", webpFilename, err)
		}

		fileURL, _ := storage.GetURL(c.Request.Context(), webpFilename)
		if fileURL == "" {
			fileURL = fmt.Sprintf("/uploads/media/%s", webpFilename)
		}

		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"url":      fileURL,
				"file_key": webpFilename,
				"fileName": file.Filename,
				"size":     buf.Len(),
			},
		})
		return
	}

	if err := storage.Upload(c.Request.Context(), filename, reader, mimeType); err != nil {
		log.Printf("[HandleUpload] save upload failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50003,
			"message": "文件保存失败，请稍后重试",
		})
		return
	}

	if err := services.NewMediaRegistry().RegisterAsset(c.Request.Context(), filename, services.SourceTypeContentImage, "", file.Size, "video"); err != nil {
		log.Printf("[MediaRegistry] register asset %s failed: %v", filename, err)
	}

	fileURL, _ := storage.GetURL(c.Request.Context(), filename)
	if fileURL == "" {
		fileURL = fmt.Sprintf("/uploads/media/%s", filename)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"url":      fileURL,
			"file_key": filename,
			"fileName": file.Filename,
			"size":     file.Size,
		},
	})
}

// GetOverdueLeases returns overdue lease data (replaces the old abnormal work orders API)
func GetOverdueLeases(c *gin.Context) {
	// #1966：语义校正 —— 「逾期告警」= **逾期未归还**（orders.status='expired'，
	// 由 overdue_deduction_scheduler 维护），而非过去的扣款失败记录（overdue_charges）。
	// 并修复原 select `users.display_name`（列不存在 → SQL 500 → 页面无显示）为 users.name。
	tenantID := middleware.GetTenantID(c.Request.Context())
	orgID := middleware.GetOrgID(c.Request.Context())

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("page_size", "10"))
	pageSize = clampPageSize(pageSize, 10, maxPageSize)

	db := database.GetDB()
	query := db.Table("orders").
		Select(`orders.id AS order_id, orders.end_date, orders.status,
			instruments.sn AS instrument_sn, instruments.category_name,
			orders.user_id AS __user_id,
			users.name AS user_name, users.phone AS user_phone,
			GREATEST(0, (CURRENT_DATE - orders.end_date)) AS overdue_days`).
		Joins("JOIN instruments ON instruments.id = orders.instrument_id").
		Joins("JOIN users ON users.id = orders.user_id").
		Where("orders.status = ?", models.OrderStatusExpired).
		Where("orders.tenant_id = ?", tenantID)

	if orgID != "" && orgID != tenantID {
		query = query.Where("orders.org_id = ?", orgID)
	}

	var total int64
	query.Count(&total)

	var results []map[string]interface{}
	offset := (page - 1) * pageSize
	query.Order("orders.end_date ASC").
		Offset(offset).Limit(pageSize).Scan(&results)

	if results == nil {
		results = []map[string]interface{}{}
	}

	// #3302：工作场景（逾期列表）客户展示名经唯一解析器（组织昵称 → 个人姓名）。
	overdueUserIDs := make([]string, 0, len(results))
	for _, row := range results {
		if uid, ok := row["__user_id"].(string); ok && uid != "" {
			overdueUserIDs = append(overdueUserIDs, uid)
		}
	}
	overdueNames := loadTenantDisplayNamesByIDs(c.Request.Context(), database.GetDB(), tenantID, displayAudience(c.Request.Context()), overdueUserIDs)
	for _, row := range results {
		if uid, ok := row["__user_id"].(string); ok && overdueNames[uid] != "" {
			row["user_name"] = overdueNames[uid]
		}
		delete(row, "__user_id")
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":  results,
			"total": total,
		},
	})
}
