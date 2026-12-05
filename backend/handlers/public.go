package handlers

import (
	"context"
	"errors"
	"log"
	"net/http"
	"strconv"
	"strings"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// resolveTenantName resolves tenant name from local DB with IAM fallback
func resolveTenantName(db *gorm.DB, tenantID string) string {
	if tenantID == "" {
		return ""
	}
	var tenant models.Tenant
	if err := db.First(&tenant, "id = ?", tenantID).Error; err == nil {
		return tenant.Name
	}
	// Fallback to IAM
	iamClient := services.NewIAMClient()
	org, err := iamClient.GetOrganization(tenantID)
	if err != nil || org == nil {
		return ""
	}
	// Async sync to local DB for future requests
	go func() {
		// #2683 D7：goroutine 内不得取 panic 连接（Recovery 捕获不到 → 进程退出）。
		syncDB := database.GetDBOrNil()
		if syncDB == nil {
			log.Printf("[resolveTenantName] database unavailable; skip tenant sync (tenant=%s)", tenantID)
			return
		}
		if err := syncDB.Clauses(clause.OnConflict{DoNothing: true}).
			Create(&models.Tenant{ID: tenantID, Name: org.Name}).Error; err != nil {
			log.Printf("[resolveTenantName] Failed to sync tenant %s: %v", tenantID, err)
		}
	}()
	return org.Name
}

// ---------------------------------------------------------------------------
// #3047 公共乐器列表服务端价格排序（sort=price_asc|price_desc）
//
// 排序口径的唯一来源是前端 helper：frontend-mobile/src/utils/pricing.js
// (getMinTierDailyRateYuan) + frontend-mobile/src/utils/homeSort.js
// (getHomeDisplayPrice / sortHomeInstruments)。双端逐件一致性由共享夹具
// backend/testdata/public_instruments_price_sort.json 断言。
//
// 表达式中的标识符只来自常量，方向取自枚举后的 sortMode，不含任何请求原文。
// ---------------------------------------------------------------------------

// publicInstrumentSortMode* 是 sort 参数的规范化取值（空串 = 缺省模式）。
const (
	PublicInstrumentSortPriceAsc  = "price_asc"
	PublicInstrumentSortPriceDesc = "price_desc"
)

// publicInstrumentVisibleStatusSQL：价格排序模式下排除归档/丢失。
// COALESCE 让 NULL 状态不被 SQL 三值逻辑误删（前端只丢弃 archived/lost）。
const publicInstrumentVisibleStatusSQL = "COALESCE(stock_status, '') NOT IN ('archived','lost')"

// pricingRoot：pricing 列是 jsonb，但 Go 侧以 string 承载；BTRIM/NULLIF 防御空串，
// 保证任何历史脏值都不会让 ::jsonb 转型抛错（坏输入降级而非 500）。
const publicInstrumentPricingRootSQL = `(NULLIF(BTRIM(pricing::text), ''))::jsonb`

// pricingTiers：tiers 非数组（缺失 / 对象 / 标量）时降级为空数组，
// 否则 jsonb_array_elements 会直接抛错。
const publicInstrumentPricingTiersSQL = `(CASE WHEN jsonb_typeof(` + publicInstrumentPricingRootSQL + `->'tiers') = 'array' THEN ` + publicInstrumentPricingRootSQL + `->'tiers' ELSE '[]'::jsonb END)`

// tierMinYuan：pricing.tiers[].daily_rate 的最小正值（元）。
// daily_rate 允许 JSON 数字或数字字符串（对齐前端 Number(t.daily_rate)），
// 非数字/非正/非标量条目一律忽略。
// 正则用 `{0,1}` 而非 `?`，避免 GORM 把问号当成绑定占位符（证据脚本会内联该片段）。
const publicInstrumentTierMinYuanSQL = `(SELECT MIN((tier_entry->>'daily_rate')::numeric) ` +
	`FROM jsonb_array_elements(` + publicInstrumentPricingTiersSQL + `) AS tier_entry ` +
	`WHERE (tier_entry->>'daily_rate') ~ '^[0-9]+([.][0-9]+){0,1}$' AND (tier_entry->>'daily_rate')::numeric > 0)`

// baseDailyRateYuan：分 → 元（仅正值），对齐 resolveDailyRateCents 的 BaseDailyRate 分支。
const publicInstrumentBaseDailyRateYuanSQL = `(CASE WHEN base_daily_rate > 0 THEN base_daily_rate / 100.0 END)`

// dailyRentYuan：pricing.daily_rent（元）回退，对齐 services.ParseInstrumentPricing
// 只接受 JSON 数值（布尔/数组/对象不算价）。
const publicInstrumentDailyRentYuanSQL = `(CASE WHEN (` + publicInstrumentPricingRootSQL + `->>'daily_rent') ~ '^[0-9]+([.][0-9]+){0,1}$' ` +
	`THEN NULLIF((` + publicInstrumentPricingRootSQL + `->>'daily_rent')::numeric, 0) END)`

// publicInstrumentDisplayPriceYuanSQL：展示价（元），与 getHomeDisplayPrice 一致：
// 最小档位价优先 → base_daily_rate/100 → daily_rent；≤0 视为无价（NULL）；
// 展示价/排序价是同一个值：十进制 half-up 保留 2 位（PG ROUND(numeric, 2) 语义），与前端 pricing.js::roundYuanHalfUpTwo 同口径；禁止按双精度缩放/舍入（1.005 会得 1.00，与 PG 的 1.01 分叉）。
const publicInstrumentDisplayPriceYuanSQL = `ROUND(CASE WHEN COALESCE(` +
	publicInstrumentTierMinYuanSQL + `, ` + publicInstrumentBaseDailyRateYuanSQL + `, ` + publicInstrumentDailyRentYuanSQL + `) > 0 ` +
	`THEN COALESCE(` + publicInstrumentTierMinYuanSQL + `, ` + publicInstrumentBaseDailyRateYuanSQL + `, ` + publicInstrumentDailyRentYuanSQL + `) END, 2)`

// publicInstrumentPriceClassSQL：三段分段（0 可租有价 / 1 可租无价 / 2 非可租）。
const publicInstrumentPriceClassSQL = `(CASE WHEN COALESCE(stock_status, '') <> 'available' THEN 2 ` +
	`WHEN ` + publicInstrumentDisplayPriceYuanSQL + ` IS NULL THEN 1 ELSE 0 END)`

// normalizePublicInstrumentSort 规范化 sort 参数：大小写不敏感、两端去空格；
// 未知值返回空串（按缺省处理，不报错——保持既有调用方兼容）。
func normalizePublicInstrumentSort(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case PublicInstrumentSortPriceAsc:
		return PublicInstrumentSortPriceAsc
	case PublicInstrumentSortPriceDesc:
		return PublicInstrumentSortPriceDesc
	default:
		return ""
	}
}

// publicInstrumentPriceSortOrderSQL 构造价格排序 ORDER BY 片段。
// 只有 cls = 0（可租有价）受方向影响；类 1/2 与同价并列恒按稳定序 sn,id，
// 即 price_desc 不会把无价/非可租整体反转。
// 稳定序 = (sn, id) 两列元组：sn 为 NULL/空串时按空字符串参与比较（与前端 homeSort.js::stableTuple 一致）；禁止「sn+id」拼接比较（SN-1/SN-10 会反序）。
func publicInstrumentPriceSortOrderSQL(sortMode string) string {
	direction := "ASC"
	if sortMode == PublicInstrumentSortPriceDesc {
		direction = "DESC"
	}
	class := publicInstrumentPriceClassSQL
	display := publicInstrumentDisplayPriceYuanSQL
	return class + " ASC, (CASE WHEN " + class + " = 0 THEN " + display + " END) " + direction + " NULLS LAST, " +
		"COALESCE(sn, '') ASC, id ASC"
}

func GetPublicInstruments(c *gin.Context) {
	db := database.GetDB()

	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	categoryID := c.Query("category_id")
	siteID := c.Query("site_id")
	levelID := c.Query("level_id")
	tenantID := c.Query("tenant")
	sortMode := normalizePublicInstrumentSort(c.Query("sort"))

	if page < 1 {
		page = 1
	}
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	offset := (page - 1) * pageSize

	query := db.Model(&models.Instrument{})
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}
	if categoryID != "" {
		catIDs := getDescendantCategoryIDs(db, categoryID)
		query = query.Where("category_id IN ?", catIDs)
	}
	if siteID != "" {
		query = query.Where("current_site_id = ?", siteID)
	}
	if levelID != "" {
		query = query.Where("level_id = ?", levelID)
	}
	// #3047：价格排序模式由服务端承担排序与「已归档/已丢失」过滤（前端
	// normalizeHomeInstrumentPages 的丢弃语义），保证 total 与实际页长自洽。
	// 缺省模式（sort 缺省/未知）行为不变：不排序、不过滤。
	if sortMode != "" {
		query = query.Where(publicInstrumentVisibleStatusSQL)
	}

	var total int64
	if err := query.Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "统计乐器数量失败",
		})
		return
	}

	orderClause := "created_at DESC"
	if sortMode != "" {
		orderClause = publicInstrumentPriceSortOrderSQL(sortMode)
	}

	var instruments []models.Instrument
	if err := query.Order(orderClause).Offset(offset).Limit(pageSize).Find(&instruments).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "查询乐器列表失败",
		})
		return
	}

	// Batch query first display image per instrument for thumbnails
	instrumentIDs := make([]string, len(instruments))
	for i, inst := range instruments {
		instrumentIDs[i] = inst.ID
	}
	type thumbResult struct {
		InstrumentID string
		StorageKey   string
	}
	var thumbs []thumbResult
	db.Raw("SELECT DISTINCT ON (instrument_id) instrument_id, storage_key "+
		"FROM instrument_media WHERE instrument_id IN ? AND file_type = 'image' AND is_display = true "+
		"ORDER BY instrument_id, sort_order ASC, created_at DESC",
		instrumentIDs).Scan(&thumbs)

	storage := services.NewMediaStorage()
	thumbMap := make(map[string]string)
	for _, t := range thumbs {
		key := normalizeMediaKey(t.StorageKey)
		url, _ := storage.GetURL(context.Background(), key)
		if url == "" {
			url = "/uploads/media/" + key
		}
		thumbMap[t.InstrumentID] = url
	}

	// #2451: 逐件查询 sites/tenants/merchants 是 N+1（pageSize=100 → 300 查/页）。
	// 改为按当前页去重 ID 批量富化：sites 1 + tenants 1 + merchants 1（与页大小无关）。
	siteIDSet := make(map[string]struct{}, len(instruments))
	tenantIDSet := make(map[string]struct{}, len(instruments))
	for _, instrument := range instruments {
		if instrument.SiteID != nil {
			siteIDSet[instrument.SiteID.String()] = struct{}{}
		}
		if instrument.TenantID != "" {
			tenantIDSet[instrument.TenantID] = struct{}{}
		}
	}
	siteIDs := make([]string, 0, len(siteIDSet))
	for id := range siteIDSet {
		siteIDs = append(siteIDs, id)
	}
	tenantIDs := make([]string, 0, len(tenantIDSet))
	for id := range tenantIDSet {
		tenantIDs = append(tenantIDs, id)
	}
	siteMap := batchSitesByID(db, siteIDs)
	tenantNameMap := batchTenantNames(db, tenantIDs)
	transitMap := GetMerchantTransitInfos(c.Request.Context(), tenantIDs)

	var responseInstruments []map[string]interface{}
	for _, instrument := range instruments {
		siteName := "-"
		siteAddress := "-"
		sitePhone := "-"
		if instrument.SiteID != nil {
			if site, ok := siteMap[instrument.SiteID.String()]; ok {
				siteName = site.Name
				if site.Address != "" {
					siteAddress = site.Address
				}
				if site.Phone != "" {
					sitePhone = site.Phone
				}
			}
		}

		if instrTransitInfo := transitMap[instrument.TenantID]; instrTransitInfo != nil &&
			instrTransitInfo.MerchantType == models.MerchantTypeControlled {
			siteAddress = instrTransitInfo.Address
		}

		// Get tenant name
		tenantName := tenantNameMap[instrument.TenantID]

		coverURL := instrument.CoverImage
		if coverURL == "" {
			coverURL = thumbMap[instrument.ID]
		}

		responseInstruments = append(responseInstruments, map[string]interface{}{
			"id":               instrument.ID,
			"sn":               instrument.SN,
			"category_id":      instrument.CategoryID,
			"category_name":    instrument.CategoryName,
			"level_name":       instrument.LevelName,
			"level_id":         instrument.LevelID,
			"images":           instrument.Images,
			"cover_image":      coverURL,
			"pricing":          instrument.Pricing,
			"base_daily_rate":  instrument.BaseDailyRate,
			"daily_rate_cents": resolveDailyRateCents(instrument), // #1750: 分契约统一字段（前端 /100 显示）
			"total_price":      instrument.TotalPrice,
			"stock_status":     instrument.StockStatus,
			"tenant_id":        instrument.TenantID,
			"tenant_name":      tenantName,
			"site_id":          instrument.SiteID,
			"site_name":        siteName,
			"site_address":     siteAddress,
			"site_phone":       sitePhone,
			"description":      instrument.Description,
			"thumbnail":        thumbMap[instrument.ID],
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":     responseInstruments,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// batchSitesByID (#2451): 按 ID 集合批量取站点，返回 id → Site。
// ids 为空直接返回空 map（不发查询，避免 `IN ()` 语法错误）。
// 查询失败返回空 map：调用方保留各自默认值（"-"），与逐条查询失败时的回退一致。
func batchSitesByID(db *gorm.DB, ids []string) map[string]models.Site {
	out := make(map[string]models.Site, len(ids))
	if len(ids) == 0 {
		return out
	}
	var sites []models.Site
	if err := db.Where("id IN ?", ids).Find(&sites).Error; err != nil {
		return out
	}
	for _, site := range sites {
		out[site.ID] = site
	}
	return out
}

// batchTenantNames (#2451): 按 ID 集合批量取租户名，返回 id → name。
// 空集合不发查询；查询失败返回空 map（调用方回退为空字符串，与逐条失败一致）。
func batchTenantNames(db *gorm.DB, ids []string) map[string]string {
	out := make(map[string]string, len(ids))
	if len(ids) == 0 {
		return out
	}
	var tenants []models.Tenant
	if err := db.Select("id", "name").Where("id IN ?", ids).Find(&tenants).Error; err != nil {
		return out
	}
	for _, tenant := range tenants {
		out[tenant.ID] = tenant.Name
	}
	return out
}

// resolveDailyRateCents (#1750): 服务端单点解析乐器日租金（分）。
// 优先 instruments.base_daily_rate（Cents 列权威，无单位歧义）；
// 缺失时从 pricing JSONB daily_rent（元语义）归一兜底。
func resolveDailyRateCents(instrument models.Instrument) int64 {
	if instrument.BaseDailyRate != nil && *instrument.BaseDailyRate > 0 {
		return int64(*instrument.BaseDailyRate)
	}
	if instrument.Pricing != "" {
		pf := services.ParseInstrumentPricing(instrument.Pricing)
		if pf.DailyRent > 0 {
			return int64(models.FromYuan(pf.DailyRent))
		}
	}
	return 0
}

func GetPublicInstrumentByID(c *gin.Context) {
	db := database.GetDB()
	id := c.Param("id")

	var instrument models.Instrument
	if err := db.First(&instrument, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "乐器不存在",
		})
		return
	}

	// Get site info (name, address, phone) - fallback to CurrentSiteID if SiteID is nil
	siteName := "-"
	siteAddress := "-"
	sitePhone := "-"
	lookupSiteID := instrument.SiteID
	if lookupSiteID == nil {
		lookupSiteID = instrument.CurrentSiteID
	}
	if lookupSiteID != nil {
		var site models.Site
		if err := db.First(&site, "id = ?", lookupSiteID).Error; err == nil {
			siteName = site.Name
			if site.Address != "" {
				siteAddress = site.Address
			}
			if site.Phone != "" {
				sitePhone = site.Phone
			}
		}
	}

	transitInfo := GetMerchantTransitInfo(c.Request.Context(), instrument.TenantID)
	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		siteAddress = transitInfo.Address
	}

	// Get tenant name with IAM fallback
	tenantName := resolveTenantName(db, instrument.TenantID)

	response := map[string]interface{}{
		"id":               instrument.ID,
		"sn":               instrument.SN,
		"category_id":      instrument.CategoryID,
		"category_name":    instrument.CategoryName,
		"level_name":       instrument.LevelName,
		"level_id":         instrument.LevelID,
		"images":           instrument.Images,
		"cover_image":      instrument.CoverImage,
		"video":            instrument.Video,
		"poster":           instrument.Poster,
		"pricing":          instrument.Pricing,
		"base_daily_rate":  instrument.BaseDailyRate,
		"daily_rate_cents": resolveDailyRateCents(instrument), // #1750: 分契约统一字段
		"total_price":      instrument.TotalPrice,
		"stock_status":     instrument.StockStatus,
		"tenant_id":        instrument.TenantID,
		"tenant_name":      tenantName,
		"site_id":          instrument.SiteID,
		"site_name":        siteName,
		"site_address":     siteAddress,
		"site_phone":       sitePhone,
		"description":      instrument.Description,
		"specifications":   instrument.Specifications,
	}

	// Fetch first DISPLAY image for thumbnail (#1099 分层: 封面/缩略图必须
	// 来自 is_display=true 的展示图，流程记录图不得冒充封面)
	var thumb models.InstrumentMedia
	if db.Where("instrument_id = ? AND file_type = 'image' AND is_display = true", id).
		Order("sort_order asc, created_at desc").First(&thumb).Error == nil {
		storage := services.NewMediaStorage()
		key := normalizeMediaKey(thumb.StorageKey)
		url, _ := storage.GetURL(c.Request.Context(), key)
		if url == "" {
			url = "/uploads/media/" + key
		}
		response["thumbnail"] = url
		// Fallback: use first display image as cover if none set
		if response["cover_image"] == "" {
			response["cover_image"] = url
		}
	}

	// Resolve video URL from instrument_media storage_key (more reliable than instrument.Video)
	var videoURL string
	var mediaVideo models.InstrumentMedia
	if db.Where("instrument_id = ? AND file_type = 'video'", id).
		Order("created_at desc").First(&mediaVideo).Error == nil {
		storage := services.NewMediaStorage()
		key := normalizeMediaKey(mediaVideo.StorageKey)
		url, _ := storage.GetURL(c.Request.Context(), key)
		if url == "" {
			url = "/uploads/media/" + key
		}
		videoURL = url
	}
	if videoURL != "" {
		response["video"] = videoURL
	}
	response["deposit"] = instrument.Deposit

	// Fetch dynamic properties from instrument_properties table
	var instrumentProps []models.InstrumentProperty
	db.Where("instrument_id = ?", id).Find(&instrumentProps)
	propsMap := make(map[string][]string)
	for _, prop := range instrumentProps {
		propsMap[prop.PropertyName] = append(propsMap[prop.PropertyName], prop.Value)
	}

	// #1896: only assigned properties are returned for the customer view.
	// Injecting every definition produced rows with empty values ("-") that
	// made fully-unfilled instruments look partially filled.
	response["properties"] = propsMap

	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		response["transit_info"] = map[string]string{
			"address": transitInfo.Address,
			"phone":   transitInfo.Phone,
			"contact": transitInfo.ContactName,
		}
	} else {
		response["transit_info"] = nil
	}

	// (#1863): attach rent_to_own config for mobile detail page
	var rentOverride models.InstrumentPromoOverride
	rentToOwn := gin.H{"enabled": true, "content": ""}
	if err := db.Where("tenant_id = ? AND instrument_id = ? AND override_type = ?",
		instrument.TenantID, instrument.ID, "rent_to_own").First(&rentOverride).Error; err == nil {
		rentToOwn["enabled"] = rentOverride.Enabled != nil && *rentOverride.Enabled
		rentToOwn["content"] = rentOverride.Content
	}
	response["rent_to_own"] = rentToOwn

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": response,
	})
}

func GetPublicCategories(c *gin.Context) {
	db := database.GetDB()
	tenantID := c.Query("tenant")

	var categories []models.Category
	query := db.Model(&models.Category{}).Where("visible = ?", true)
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}
	if err := query.Order("sort ASC, created_at ASC").Find(&categories).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "查询乐器分类失败",
		})
		return
	}

	// Note (#1645): category display is driven ONLY by category.visible
	// (maintained via the PC category admin page). The legacy home_menu_config
	// system setting is deprecated and must NOT override it — a stale
	// visible_ids entry would both mask admin hide/sort changes and filter
	// out sub-categories.
	//
	// Note (#2133): visibility is decided by `visible` ALONE. `sort` is a pure
	// ordering value and is deliberately NOT part of the filter — any integer
	// (0 and negatives included) is a legitimate order position. The old
	// `sort > 0` predicate encoded a sentinel convention (hide-by-zero) which
	// coupled ordering to visibility and made sort=0 indistinguishable from
	// "hidden".

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list": categories,
		},
	})
}

func GetPublicSites(c *gin.Context) {
	db := database.GetDB()

	query := db.Where("status = ?", "active")

	if merchantID := c.Query("merchant_id"); merchantID != "" {
		var merchant models.Merchant
		if err := db.Where("id = ?", merchantID).First(&merchant).Error; err == nil {
			query = query.Where("tenant_id = ?", merchant.OrgID)
		}
	}
	if typeFilter := c.Query("type"); typeFilter != "" {
		query = query.Where("type = ?", typeFilter)
	}

	var sites []models.Site
	if err := query.Find(&sites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询网点信息失败"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": sites}})
}

// GET /api/public/instruments/:id/pricing-v2 — Public pricing info (no auth)
func GetPublicInstrumentPricingV2(c *gin.Context) {
	db := database.GetDB()
	id := c.Param("id")

	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "instrument id is required"})
		return
	}
	if _, err := uuid.Parse(id); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "乐器编号格式不正确"})
		return
	}

	var instrument models.Instrument
	if err := db.First(&instrument, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	// #2047: 统一用 resolveDailyRateCents 单点解析（>0 才认定）。
	// ≤0 时回退 pricing JSONB daily_rent（元语义），语义与列表端对齐。
	rate := resolveDailyRateCents(instrument)
	if rate <= 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40004, "message": "该乐器未配置基础日租金"})
		return
	}
	rateCents := models.Cents(rate)
	instrument.BaseDailyRate = &rateCents

	var config models.MerchantPricingConfig
	if err := db.Where("tenant_id = ?", instrument.TenantID).First(&config).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			config.Config = `{"deposit_mode":"ratio","deposit_ratio":0.3,"deposit_multiplier":7,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":40}]}`
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query pricing config"})
			return
		}
	}

	totalPrice := 0.0
	if instrument.TotalPrice != nil {
		totalPrice = (*instrument.TotalPrice).ToYuan()
	}
	result := services.CalculatePricing((*instrument.BaseDailyRate).ToYuan(), totalPrice, config.Config, instrument.PricingOverrides, instrument.Pricing)
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": pricingResponseWithInstrument(result, &instrument),
	})
}

// GET /api/public/instruments/:id/media — Public instrument media (no auth)
func GetPublicInstrumentMedia(c *gin.Context) {
	db := database.GetDB()
	id := c.Param("id")
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	var instrument models.Instrument
	if err := db.First(&instrument, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	var mediaList []models.InstrumentMedia
	db.Where("(instrument_id = ? OR (object_type = 'instrument' AND object_id = ?)) AND (is_display = ? OR file_type = ?)", id, id, true, "video").
		Order("sort_order asc, created_at desc").
		Find(&mediaList)

	type mediaItem struct {
		URL      string `json:"url"`
		ThumbURL string `json:"thumb_url,omitempty"`
		FileType string `json:"file_type"`
	}

	storage := services.NewMediaStorage()
	var images []mediaItem
	var video *mediaItem

	for _, m := range mediaList {
		key := normalizeMediaKey(m.StorageKey)
		url, _ := storage.GetURL(c.Request.Context(), key)
		if url == "" {
			url = "/uploads/media/" + key
		}

		item := mediaItem{URL: url, FileType: m.FileType}

		if m.FileType == "video" {
			var thumb models.InstrumentMedia
			if db.Where("instrument_id = ? AND batch_id = ? AND file_type = ?", id, m.BatchID, "video_thumb").First(&thumb).Error == nil {
				thumbURL, _ := storage.GetURL(c.Request.Context(), thumb.StorageKey)
				if thumbURL != "" {
					item.ThumbURL = thumbURL
				}
			}
			video = &item
		} else if m.FileType != "video_thumb" {
			images = append(images, item)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"images": images,
			"video":  video,
		},
	})
}

// GET /api/public/instruments/:id/display-media — Return display images, fallback to latest archives
func GetPublicInstrumentDisplayMedia(c *gin.Context) {
	db := database.GetDB()
	id := c.Param("id")
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "instrument id is required"})
		return
	}

	var instrument models.Instrument
	if err := db.First(&instrument, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	var displayMedia []models.InstrumentMedia
	db.Where("(instrument_id = ? OR (object_type = 'instrument' AND object_id = ?)) AND is_display = ?", id, id, true).
		Order("sort_order asc, created_at desc").
		Find(&displayMedia)

	storage := services.NewMediaStorage()
	type mediaItem struct {
		URL      string `json:"url"`
		ThumbURL string `json:"thumb_url,omitempty"`
		FileType string `json:"file_type"`
	}
	var images []mediaItem
	var video *mediaItem

	for _, m := range displayMedia {
		key := normalizeMediaKey(m.StorageKey)
		url, _ := storage.GetURL(c.Request.Context(), key)
		if url == "" {
			url = "/uploads/media/" + key
		}

		item := mediaItem{URL: url, FileType: m.FileType}

		if m.FileType == "video" {
			var thumb models.InstrumentMedia
			if db.Where("instrument_id = ? AND batch_id = ? AND file_type = ?", id, m.BatchID, "video_thumb").First(&thumb).Error == nil {
				thumbURL, _ := storage.GetURL(c.Request.Context(), thumb.StorageKey)
				if thumbURL != "" {
					item.ThumbURL = thumbURL
				}
			}
			video = &item
		} else if m.FileType != "video_thumb" {
			images = append(images, item)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"images": images,
			"video":  video,
		},
	})
}

// normalizeMediaKey 归一化媒体存储 key：循环去除 /uploads/media/ 前缀。
// #1807: 历史脏数据可能带双前缀（/uploads/media//uploads/media/...），循环处理。
func normalizeMediaKey(storageKey string) string {
	for strings.HasPrefix(storageKey, "/uploads/media/") {
		storageKey = strings.TrimPrefix(storageKey, "/uploads/media/")
	}
	if strings.HasPrefix(storageKey, "uploads/media/") {
		storageKey = strings.TrimPrefix(storageKey, "uploads/media/")
	}
	return storageKey
}

// getDescendantCategoryIDs returns the given category ID and all recursive descendant IDs.
func getDescendantCategoryIDs(db *gorm.DB, parentID string) []string {
	ids := []string{parentID}
	var children []struct{ ID string }
	db.Table("categories").Select("id").Where("parent_id = ?", parentID).Find(&children)
	for _, child := range children {
		ids = append(ids, getDescendantCategoryIDs(db, child.ID)...)
	}
	return ids
}

// ListPublicMerchants returns full-control merchants and a has_controlled flag.
// No auth required — used by customer-facing pages (create repair, etc.).
func ListPublicMerchants(c *gin.Context) {
	db := database.GetDB()

	var merchants []models.Merchant
	db.Where("merchant_type = ? AND status = ?", models.MerchantTypeFull, "active").
		Select("id, name, address, phone").
		Find(&merchants)

	var controlledCount int64
	db.Model(&models.Merchant{}).Where("merchant_type = ? AND status = ?", models.MerchantTypeControlled, "active").
		Count(&controlledCount)

	type merchantItem struct {
		ID      string `json:"id"`
		Name    string `json:"name"`
		Address string `json:"address"`
		Phone   string `json:"phone"`
	}
	list := make([]merchantItem, 0, len(merchants))
	for _, m := range merchants {
		list = append(list, merchantItem{ID: m.ID, Name: m.Name, Address: m.Address, Phone: m.Phone})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"merchants":      list,
			"has_controlled": controlledCount > 0,
		},
	})
}

// LookupInstrumentBySN looks up instrument info by serial number.
// Checks both instruments and user_instruments tables.
func LookupInstrumentBySN(c *gin.Context) {
	sn := c.Query("sn")
	if sn == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "sn is required"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var instr models.Instrument
	if err := db.Where("sn = ?", sn).First(&instr).Error; err == nil {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
			"instrument": gin.H{
				"instrument_type": instr.CategoryName,
				"brand":           "",
				"model":           "",
			},
		}})
		return
	}

	var ui models.UserInstrument
	if err := db.Where("sn = ?", sn).First(&ui).Error; err == nil {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
			"instrument": gin.H{
				"instrument_type": ui.InstrumentType,
				"brand":           ui.Brand,
				"model":           ui.Model,
			},
		}})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"instrument": nil}})
}

// GetHomeMenuConfig returns the platform-level home page category menu configuration.
func GetHomeMenuConfig(c *gin.Context) {
	ctx := c.Request.Context()
	// #2251：home_menu_config 为平台级系统设置，读取不使用操作者 tenant
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))

	var setting models.SystemSetting
	db.Where("tenant_id = ? AND setting_key = ?", systemTenantID, "home_menu_config").First(&setting)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"config": setting.SettingValue}})
}

// SetHomeMenuConfig saves the home page category menu configuration for a tenant.
func SetHomeMenuConfig(c *gin.Context) {
	var req struct {
		Config string `json:"config"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	// #2251：home_menu_config 为平台级系统设置（tenant 仅记录写入者元数据）
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))
	key := "home_menu_config"
	userID := middleware.GetUserID(ctx)

	var setting models.SystemSetting
	if err := db.Where("tenant_id = ? AND setting_key = ?", systemTenantID, key).First(&setting).Error; err == nil {
		db.Model(&setting).Updates(map[string]interface{}{"setting_value": req.Config, "updated_by": userID})
	} else {
		db.Create(&models.SystemSetting{TenantID: systemTenantID, SettingKey: key, SettingValue: req.Config, UpdatedBy: userID})
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "首页菜单配置已保存"})
}

// SearchInstruments searches instruments by SN or name.
func SearchInstruments(c *gin.Context) {
	q := strings.TrimSpace(c.Query("q"))
	if q == "" {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": []interface{}{}}})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var instruments []models.Instrument
	db.Model(&models.Instrument{}).Where("sn ILIKE ?", "%"+q+"%").Or("category_name ILIKE ?", "%"+q+"%").Find(&instruments)
	if len(instruments) == 0 {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": []interface{}{}}})
		return
	}

	type SearchResult struct {
		ID             string   `json:"id"`
		SN             string   `json:"sn"`
		CategoryName   string   `json:"category_name"`
		LevelName      string   `json:"level_name"`
		StockStatus    string   `json:"stock_status"`
		BaseDailyRate  *float64 `json:"base_daily_rate"` // #1750: 分契约（P3），与列表接口一致
		DailyRateCents int64    `json:"daily_rate_cents"`
		CoverImage     string   `json:"cover_image"`
	}
	list := make([]SearchResult, len(instruments))
	for i, inst := range instruments {
		list[i] = SearchResult{
			ID:             inst.ID,
			SN:             inst.SN,
			CategoryName:   inst.CategoryName,
			LevelName:      inst.LevelName,
			StockStatus:    inst.StockStatus,
			BaseDailyRate:  models.ToYuanPtr(inst.BaseDailyRate),
			DailyRateCents: resolveDailyRateCents(inst),
			CoverImage:     inst.CoverImage,
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list}})
}
