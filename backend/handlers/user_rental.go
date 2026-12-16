package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type pointsUsageError struct {
	Code    int
	Message string
}

// resolveOrderOrgID 解析订单归属组织（sites.org_id 域，不得写入 sites.id）：
// instrument.OrgID → 按 site_id / current_site_id 反查 sites.org_id → 解析不到返回 ""。
// 口径：#2509 同族 ID 域审计 / #2512；权威 docs/cases/cases.md:289（sites.id = 站点主键，
// sites.org_id = 组织域）与 docs/spec/api/api.md:91（归属从对象推导）。
func resolveOrderOrgID(db *gorm.DB, inst *models.Instrument) string {
	if inst.OrgID != nil && *inst.OrgID != "" {
		return *inst.OrgID
	}
	for _, sid := range []*uuid.UUID{inst.SiteID, inst.CurrentSiteID} {
		if sid == nil {
			continue
		}
		var site models.Site
		if err := db.Select("org_id").Where("id = ?", *sid).First(&site).Error; err == nil && site.OrgID != "" {
			return site.OrgID
		}
	}
	return ""
}

// pointsRatioFromDecimal 把十进制比例（如 points_policies.max_pay_ratio=0.3）归一化为整数比。
// #2362 Rev.2 A1/D3：只通过十进制字符串解析，禁止二进制浮点参与 cap 运算。
func pointsRatioFromDecimal(v float64) (int64, int64, bool) {
	if v < 0 || v > 1 {
		return 0, 0, false
	}
	s := strconv.FormatFloat(v, 'f', -1, 64)
	parts := strings.SplitN(s, ".", 2)
	whole, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil {
		return 0, 0, false
	}
	num, den := whole, int64(1)
	if len(parts) == 2 && parts[1] != "" {
		frac := parts[1]
		if len(frac) > 9 { // 0.1234567891 级精度足够；超长截断避免溢出
			frac = frac[:9]
		}
		den = 1
		for i := 0; i < len(frac); i++ {
			den *= 10
		}
		f, err := strconv.ParseInt(frac, 10, 64)
		if err != nil {
			return 0, 0, false
		}
		num = num*den + f
	}
	if num < 0 || num > den {
		return 0, 0, false
	}
	if num == 0 {
		return 0, 1, true
	}
	g := gcdInt64(num, den)
	return num / g, den / g, true
}

func gcdInt64(a, b int64) int64 {
	for b != 0 {
		a, b = b, a%b
	}
	if a < 0 {
		return -a
	}
	return a
}

// validatePointsUsage 执行支付端乐币校验（#2362 Rev.2）：
//   - 负数 / 非整点（不足 100 分）→ 拒绝；
//   - cap 与结算端同源（services.CalcPointsCap），基数为券后租金；
//   - 乐币折算不得超过券后租金（押金/运费不可用乐币抵扣 → 首付不足）。
func validatePointsUsage(rentAfterCouponCents, usedCents, ratioNum, ratioDen int64) (int64, *pointsUsageError) {
	if usedCents < 0 {
		return 0, &pointsUsageError{40002, "乐币使用数量不能为负"}
	}
	if usedCents%100 != 0 {
		return 0, &pointsUsageError{40002, "乐币必须为整点数（100 分/点）"}
	}
	capPoints, err := services.CalcPointsCap(rentAfterCouponCents, ratioNum, ratioDen)
	if err != nil {
		return 0, &pointsUsageError{40002, "乐币比例配置无效，暂不可使用乐币"}
	}
	if usedCents > capPoints*100 {
		return capPoints, &pointsUsageError{40002, fmt.Sprintf(
			"乐币使用超出上限：本次 %.2f 点，上限 %.2f 点",
			float64(usedCents)/100, float64(capPoints))}
	}
	return capPoints, nil
}

type UserRentalHandler struct{}

// buildOrderDeliveryAddress 把下单请求的 delivery_address（interface{}）转为 orders.delivery_address
// （TEXT）存储值：#2010 S2 —— 字符串直存原值；其他结构存紧凑 JSON 文本；空值返回 nil。
func buildOrderDeliveryAddress(v interface{}) *string {
	if v == nil {
		return nil
	}
	if s, ok := v.(string); ok {
		if s == "" {
			return nil
		}
		return &s
	}
	b, err := json.Marshal(v)
	if err != nil || string(b) == "null" || string(b) == "\"\"" {
		return nil
	}
	out := string(b)
	return &out
}

func NewUserRentalHandler() *UserRentalHandler {
	return &UserRentalHandler{}
}

// parseUUIDQueryParam canonicalises a UUID query parameter (#3222).
//
// It returns ("", true) for an absent/empty parameter so callers keep "empty
// means no filter" semantics. A value that is not a UUID returns ("", false) and
// the caller MUST fail closed (400 + 40002) — never "ignore the filter".
// The returned string is the canonical `uuid.String()` form, because values like
// `{uuid}` or `urn:uuid:uuid` parse successfully yet still break the PG `uuid`
// cast (22P02) and degrade to a silently empty result set.
func parseUUIDQueryParam(raw string) (string, bool) {
	if raw == "" {
		return "", true
	}
	parsed, err := uuid.Parse(raw)
	if err != nil {
		return "", false
	}
	return parsed.String(), true
}

// GET /api/user/instruments - Get instrument list (user-facing)
func (h *UserRentalHandler) ListInstruments(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	categoryID := c.Query("category_id")
	siteID := c.Query("site_id")
	// #3204: the PC user-facing list sends `level_id`; `level` stays accepted for
	// backward compatibility. When both are present `level_id` wins (docs/spec/api
	// §6.0). A non-UUID value fails closed instead of silently returning the whole
	// catalogue — a silent ignore is what hid the parameter drift this Issue fixes.
	levelParam := c.Query("level_id")
	if levelParam == "" {
		levelParam = c.Query("level")
	}
	search := strings.TrimSpace(c.Query("search"))
	status := c.Query("status")
	sort := c.DefaultQuery("sort", "price")
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	// #3222: all UUID filters fail closed. Before this, an illegal value reached
	// PG as a `uuid` cast (22P02) while Count/Find dropped the error, so the
	// response was 200 + empty list + total=0 — a typo looked like "the store has
	// no such instrument". The canonical form is what goes into SQL: `{uuid}` /
	// `urn:uuid:uuid` pass uuid.Parse but still fail the PG cast.
	categoryID, ok := parseUUIDQueryParam(categoryID)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "分类筛选参数不合法"})
		return
	}
	siteID, ok = parseUUIDQueryParam(siteID)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "网点筛选参数不合法"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	query := db.Model(&models.Instrument{}).Where("tenant_id = ? AND stock_status = ?", tenantID, "available")

	if categoryID != "" {
		query = query.Where("category_id = ?", categoryID)
	}
	if siteID != "" {
		query = query.Where("site_id = ?", siteID)
	}
	if levelParam != "" {
		normalizedLevel, ok := parseUUIDQueryParam(levelParam)
		if !ok {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "级别筛选参数不合法"})
			return
		}
		query = query.Where("level_id = ?", normalizedLevel)
	}
	// #3204: `search` matches instruments.sn plus the 品牌 / 型号 dynamic
	// properties (instruments.brand / instruments.model were removed from the
	// model — see models.go). The whole OR group is wrapped in one pair of
	// parentheses: an ungrouped OR would short-circuit the tenant/stock-status
	// scope above into a cross-tenant leak (#688). Same SQL shape as
	// inventory.go (#2316).
	if search != "" {
		like := "%" + search + "%"
		query = query.Where(`(sn ILIKE ?
			OR EXISTS (SELECT 1 FROM instrument_properties ip
				WHERE ip.instrument_id = instruments.id AND ip.property_name = ? AND ip.value ILIKE ?)
			OR EXISTS (SELECT 1 FROM instrument_properties ip
				WHERE ip.instrument_id = instruments.id AND ip.property_name = ? AND ip.value ILIKE ?))`,
			like, "品牌", like, "型号", like)
	}
	if status != "" {
		query = query.Where("status = ?", status)
	}

	// #3202: the merchant pricing config drives every derived price. A read
	// failure degrades to the built-in template (logged) instead of failing the
	// list — same contract as the public routes (#3181 D7). One query per
	// request, never one per row.
	configJSON, configErr := loadMerchantPricingConfigJSON(ctx, tenantID)
	if configErr != nil {
		log.Printf("[UserInstruments] WARN: pricing config unavailable tenant=%s: %v; using built-in template", tenantID, configErr)
		configJSON = defaultMerchantPricingConfigJSON
	}

	// Sorting (#3202 D3): price mode reuses the #3181 ORDER BY expression, so the
	// sort key and the displayed daily_rent are the same number. distance/rating
	// keep their historical no-op behaviour.
	var priceOrder *clause.OrderBy
	switch sort {
	case "price":
		discounts := map[string]int{tenantID: services.MaxTierDiscountPercent(configJSON)}
		orderSQL, orderVars := publicInstrumentPriceSortOrderSQLWith(discounts, PublicInstrumentSortPriceAsc)
		priceOrder = &clause.OrderBy{Expression: clause.Expr{SQL: orderSQL, Vars: orderVars}}
	case "distance":
		// TODO: Implement distance-based sorting if location provided
	case "rating":
		// TODO: Implement rating-based sorting
	}

	// Count on a session without the bound ORDER BY (aggregate queries must not
	// carry price bindings).
	//
	// #3396: a DB read failure must fail closed. Discarding Count/Find errors makes
	// the customer see "this store has no instruments" (200 + empty list + total=0),
	// the same defect class #3222 closed for malformed input. Same wording as the
	// public list route (backend/handlers/public.go) so one semantic keeps one text.
	var total int64
	if err := query.Session(&gorm.Session{}).Count(&total).Error; err != nil {
		log.Printf("[UserInstruments] ERROR: count instruments failed tenant=%s search=%q status=%q page=%d pageSize=%d: %v",
			tenantID, search, status, page, pageSize, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "统计乐器数量失败"})
		return
	}

	if priceOrder != nil {
		query = query.Clauses(*priceOrder)
	}

	offset := (page - 1) * pageSize
	var instruments []models.Instrument
	if err := query.Offset(offset).Limit(pageSize).Find(&instruments).Error; err != nil {
		log.Printf("[UserInstruments] ERROR: query instruments failed tenant=%s search=%q status=%q page=%d pageSize=%d: %v",
			tenantID, search, status, page, pageSize, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询乐器列表失败"})
		return
	}

	// Transform results to include pricing calculation
	type InstrumentResponse struct {
		models.Instrument
		DailyRent   float64 `json:"daily_rent"`
		WeeklyRent  float64 `json:"weekly_rent"`
		MonthlyRent float64 `json:"monthly_rent"`
		Deposit     float64 `json:"deposit"`
	}

	var response []InstrumentResponse
	for i := range instruments {
		inst := &instruments[i]
		// #3202: `pricing` is a read-time calculation (base_daily_rate column +
		// current merchant config), never the stored snapshot. Only the response
		// copy is overwritten — the DB row and the embedded model stay untouched.
		parts := buildInstrumentPricingParts(inst, configJSON)
		view := *inst
		view.Pricing = parts.JSON

		response = append(response, InstrumentResponse{
			Instrument: view,
			// daily_rent = cheapest tier = card price = sort=price key (D1).
			DailyRent: instrumentDisplayDailyRate(parts.Tiers, parts.BaseDailyRate),
			// Weekly/monthly derive from the tier table (D2), not from ratios.
			WeeklyRent:  round2Money(instrumentTierDailyRate(parts.Tiers, parts.BaseDailyRate, 7) * 7),
			MonthlyRent: round2Money(instrumentTierDailyRate(parts.Tiers, parts.BaseDailyRate, 30) * 30),
			Deposit:     parts.Deposit,
		})
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":     response,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// GET /api/user/instruments/:id - Get instrument details (user-facing)
func (h *UserRentalHandler) GetInstrument(c *gin.Context) {
	instrumentID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)

	var instrument models.Instrument
	if err := db.Where("id = ? AND tenant_id = ?", instrumentID, tenantID).First(&instrument).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "乐器不存在"})
		return
	}

	type InstrumentDetail struct {
		models.Instrument
		DailyRent   float64 `json:"daily_rent"`
		WeeklyRent  float64 `json:"weekly_rent"`
		MonthlyRent float64 `json:"monthly_rent"`
		Deposit     float64 `json:"deposit"`
	}

	// #3202: same read-time chain as the list route — base_daily_rate column +
	// current merchant config. Config failure falls back to the built-in template
	// (WARN), matching the list route (D7).
	configJSON, configErr := loadMerchantPricingConfigJSON(ctx, tenantID)
	if configErr != nil {
		log.Printf("[UserInstrument] WARN: pricing config unavailable tenant=%s: %v; using built-in template", tenantID, configErr)
		configJSON = defaultMerchantPricingConfigJSON
	}

	// #3202: derived prices come from the shared parts builder, so the detail and
	// the list route emit byte-identical `pricing` JSON for the same instrument.
	parts := buildInstrumentPricingParts(&instrument, configJSON)
	instrument.Pricing = parts.JSON

	response := InstrumentDetail{
		Instrument:  instrument,
		DailyRent:   instrumentDisplayDailyRate(parts.Tiers, parts.BaseDailyRate),
		WeeklyRent:  round2Money(instrumentTierDailyRate(parts.Tiers, parts.BaseDailyRate, 7) * 7),
		MonthlyRent: round2Money(instrumentTierDailyRate(parts.Tiers, parts.BaseDailyRate, 30) * 30),
		Deposit:     parts.Deposit,
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": response,
	})
}

func centsPtr(yuan float64) *models.Cents {
	c := models.FromYuan(yuan)
	return &c
}

func reducedSnapshot(instrument *models.Instrument) *models.Cents {
	if instrument.DepositReduced == nil {
		return nil
	}
	v := *instrument.DepositReduced
	return &v
}

// #3162: 推荐信已退役 —— 请求字段仍接收（旧客户端兼容）但不再落库。
// 历史订单的 orders.recommendation_letter 原样保留供只读展示。
func recommendationLetter(needs bool, letter string) string {
	return ""
}

func validDepositTier(tier string) bool {
	return tier == "" || tier == models.DepositTierFull || tier == models.DepositTierReduced || tier == models.DepositTierZero
}

// validateReducedDepositRequest enforces D1/D4 for the reduced tier:
// existing waiver eligibility + 2 owned guarantors.
// #3162: the recommendation letter is retired and no longer required.
func validateReducedDepositRequest(c *gin.Context, db *gorm.DB, userID string, guarantorIDs []string, letter string) bool {
	if bizCode, msg, reasons := checkDepositWaiverEligibility(db, userID); bizCode != 0 {
		c.JSON(http.StatusForbidden, gin.H{"code": bizCode, "message": msg, "data": gin.H{"reasons": reasons}})
		return false
	}
	return validateGuarantors(c, db, userID, guarantorIDs)
}

// validateCreditPathDepositRequest 按下单信用路径选择 reduced 档资格校验（#2327 D1/D3/D13）：
//   - internal（默认）：沿用 #1867 内部免押资格 + 2 担保人（#3162：推荐信退役）；
//   - payscore：不要求内部资格，但仍需 2 位本人担保人。
func validateCreditPathDepositRequest(c *gin.Context, db *gorm.DB, userID string, guarantorIDs []string, letter, creditPath string) bool {
	// #3161: reduced tier requires an approved second certificate on every
	// credit path (both internal and payscore). Runs before the guarantor
	// check so 40313 precedes 40002.
	if !requireSecondDocVerified(c, db, userID) {
		return false
	}
	if creditPath == models.DepositCreditPathPayscore {
		return validateGuarantors(c, db, userID, guarantorIDs)
	}
	return validateReducedDepositRequest(c, db, userID, guarantorIDs, letter)
}

// normalizeDepositCreditPath 归一化信用路径；空值按 internal 兼容旧客户端（D13）。
func normalizeDepositCreditPath(path string) (string, bool) {
	switch path {
	case "":
		return models.DepositCreditPathInternal, true
	case models.DepositCreditPathInternal, models.DepositCreditPathPayscore:
		return path, true
	default:
		return "", false
	}
}

// validateGuarantors 校验 reduced 档必须有 2 位本人名下担保人。
func validateGuarantors(c *gin.Context, db *gorm.DB, userID string, guarantorIDs []string) bool {
	if len(guarantorIDs) < 2 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "差额押金订单需至少 2 位担保人"})
		return false
	}
	var guarantorCount int64
	if err := db.Model(&models.Guarantor{}).
		Where("id IN ? AND user_id = ?", guarantorIDs, userID).
		Count(&guarantorCount).Error; err != nil || int(guarantorCount) != len(guarantorIDs) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "担保人无效：只能选择本人的担保人"})
		return false
	}
	return true
}

// validateRequestedTier 校验确认页提交的押金档位（#2357）。
//
//	zero  —— 仅当乐器全额押金 = 0（不得凭信用免掉全额押金）；
//	reduced —— 乐器必须配置了小于全额的第二档（deposit_reduced > 0）；
//	full  —— 恒可。
func validateRequestedTier(requested string, fullDeposit, reducedAmount float64) error {
	if fullDeposit <= 0 {
		return nil // 零押金乐器忽略 requested tier
	}
	switch requested {
	case models.DepositTierZero:
		if fullDeposit > 0 {
			return fmt.Errorf("该乐器不支持零押金档，请选择其他押金档位")
		}
	case models.DepositTierReduced:
		if reducedAmount < 0 || reducedAmount >= fullDeposit {
			return fmt.Errorf("该乐器未配置差额押金档")
		}
	}
	return nil
}

// resolveDepositTier picks the payable tier for one instrument.
// full is authoritative from instruments.deposit when set (including 0).
func resolveDepositTier(instrument *models.Instrument, pricingResult *services.InstrumentPricing, requested string) (tier string, full, reduced float64, validReduced bool) {
	full = pricingResult.Deposit
	// 紧急修改：instruments.deposit 非 nil 即为权威（含显式 0）；NULL 才回落定价。
	if instrumentDepositExplicit(instrument) {
		full = (*instrument.Deposit).ToYuan()
	}
	if full <= 0 {
		return models.DepositTierZero, full, 0, false
	}
	if requested == models.DepositTierReduced && instrument.DepositReduced != nil {
		reduced = (*instrument.DepositReduced).ToYuan()
		// 紧急修改：deposit_reduced = 0 表示显式零差额档（需资格/担保人）；0 <= reduced < full。
		if reduced >= 0 && reduced < full {
			return models.DepositTierReduced, full, reduced, true
		}
		log.Printf("[deposit] invalid reduced=%v full=%v instrument=%s; falling back to full", reduced, full, instrument.ID)
	}
	return models.DepositTierFull, full, 0, false
}

// POST /api/user/orders - Create rental order
func (h *UserRentalHandler) CreateOrder(c *gin.Context) {
	// #2964：顾客域端点身份门控——员工上下文必须在绑定/影子用户/IAM/落库之前拒绝。
	if middleware.IsStaffContext(c.Request.Context()) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40312, "message": "员工账户不支持下单，请切换到顾客身份后使用"})
		return
	}

	var req struct {
		InstrumentID         string      `json:"instrument_id" binding:"required"`
		StartDate            string      `json:"start_date" binding:"required"`
		EndDate              string      `json:"end_date" binding:"required"`
		RentDays             int         `json:"rent_days"`
		DeliveryAddress      interface{} `json:"delivery_address"`
		Notes                string      `json:"notes"`
		GiftPointsUsed       float64     `json:"gift_points_used"`
		DiscountCode         string      `json:"discount_code"`         // redeemable code (#1539)
		DepositWaived        bool        `json:"deposit_waived"`        // legacy alias: mapped to reduced (#1557/#2321)
		DepositTier          string      `json:"deposit_tier"`          // #2321: full|reduced|zero
		DepositCreditPath    string      `json:"deposit_credit_path"`   // #2327 D13: internal|payscore（默认 internal）
		GuarantorIDs         []string    `json:"guarantor_ids"`         // guarantors for reduced-deposit order (#1557)
		RecommendationLetter string      `json:"recommendation_letter"` // #1867: deposit-free letter URL
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg（中文点名，不回传 Go/JSON 内部措辞）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)
	if !validDepositTier(req.DepositTier) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "押金档位无效"})
		return
	}
	creditPath, ok := normalizeDepositCreditPath(req.DepositCreditPath)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "押金信用方式无效"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "用户信息同步失败，请重试"})
		return
	}

	effectiveTenantID := tenantID
	effectiveOrgID := orgID

	db = database.GetDB().WithContext(ctx)

	// Look up instrument (no tenant_id filter — guest doesn't know it)
	var instrument models.Instrument
	if err := db.Where("id = ? AND stock_status = ?", req.InstrumentID, "available").First(&instrument).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该乐器暂不可租"})
		return
	}

	// Guest (tid empty): derive tenant/org from instrument
	if effectiveTenantID == "" {
		effectiveTenantID = instrument.TenantID
		// #2509/#2512: resolve the org through sites.org_id (never sites.id).
		org := resolveOrderOrgID(db, &instrument)
		if org == "" {
			log.Printf("[CreateOrder] WARN: instrument %s has no resolvable org (org_id/site_id/current_site_id empty or site missing org)", instrument.ID)
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器归属信息不完整，暂时无法下单，请联系门店"})
			return
		}
		effectiveOrgID = org
	}

	// Ensure user exists locally (guest may not have a local record yet)
	var existingUser models.User
	if err := db.Where("id = ?", userID).First(&existingUser).Error; err != nil {
		iamSub := middleware.GetUserID(ctx)
		nilUUID := "00000000-0000-0000-0000-000000000000"
		shadowUser := models.User{
			ID:        userID,
			IAMSub:    iamSub,
			TenantID:  nilUUID,
			OrgID:     nilUUID,
			IsShadow:  true,
			Status:    "active",
			Name:      "Guest",
			CreatedAt: time.Now(),
			UpdatedAt: time.Now(),
		}
		if err := db.Create(&shadowUser).Error; err != nil {
			log.Printf("[CreateOrder] create shadow user failed: userID=%s err=%v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建用户记录失败，请稍后重试"})
			return
		}
		// Fetch real user info from IAM to replace shadow defaults
		iamClient := services.NewIAMClient()
		if iamUser, err := iamClient.GetUser(userID); err == nil && iamUser != nil {
			db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
				"name":  iamUser.Name,
				"email": iamUser.Email,
				"phone": iamUser.Phone,
			})
		}
	}

	// #2040/#3171: 下单前置——身份证照 + 已实名（员工审核放行）方可下单。
	// 零押金档另有 #3171 双证资格闸门（身份证正反 + 人脸核身 + 第二证件已审核），
	// 位于档位解析之后、写库之前；差额档资格继承同一函数。
	// Fail fast before the transaction/row-lock; the guarantor ownership check
	// keeps its original position inside the flow.
	if !requireIdentityForOrder(c, db, userID) {
		return
	}

	// Begin transaction with row lock to prevent oversell
	tx := db.Begin()
	var lockedInstrument models.Instrument
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
		Where("id = ? AND tenant_id = ? AND stock_status = ?", req.InstrumentID, effectiveTenantID, "available").
		First(&lockedInstrument).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该乐器已被租出"})
		return
	}

	// Parse start and end dates
	startDate, err := time.Parse("2006-01-02", req.StartDate)
	if err != nil {
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "开始日期格式不正确"})
		return
	}

	// #1762: server-authoritative end_date. When rent_days is provided, the
	// server recomputes end_date = start + (rent_days − 1) and overrides the
	// client-supplied value — the frontend never decides the lease window.
	// The old mismatch-rejection branch is removed: with server-side
	// recomputation there is nothing to reject, the value is simply trusted.
	var endDate time.Time
	if req.RentDays > 0 {
		endDate = services.CalculateEndDate(startDate, req.RentDays)
		req.EndDate = endDate.Format("2006-01-02")
	} else {
		// Legacy path (no rent_days): derive days from the submitted dates.
		endDate, err = time.Parse("2006-01-02", req.EndDate)
		if err != nil {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "结束日期格式不正确"})
			return
		}
		if endDate.Before(startDate) {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "结束日期必须晚于开始日期"})
			return
		}
	}

	// Calculate rental amount
	days := services.CalculateDays(startDate, endDate)
	months := days / 30

	// Compute pricing via CalculatePricing (merchant defaults as fallback)
	var merchantConfigJSON string
	var config models.MerchantPricingConfig
	if err := db.Where("tenant_id = ?", effectiveTenantID).First(&config).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			var defaultTemplate models.PricingTemplate
			if err2 := db.Where("is_system_default = ? AND is_active = ?", true, true).First(&defaultTemplate).Error; err2 != nil {
				merchantConfigJSON = "{}"
			} else {
				merchantConfigJSON = defaultTemplate.ConfigSchema
			}
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "价格配置读取失败，请重试"})
			tx.Rollback()
			return
		}
	} else {
		merchantConfigJSON = config.Config
	}

	baseRate := 0.0
	if instrument.BaseDailyRate != nil {
		baseRate = (*instrument.BaseDailyRate).ToYuan()
	}
	totalPrice := 0.0
	if instrument.TotalPrice != nil {
		totalPrice = (*instrument.TotalPrice).ToYuan()
	}
	pricingResult := services.CalculatePricing(baseRate, totalPrice, merchantConfigJSON, instrument.PricingOverrides, instrument.Pricing)

	dailyRent := 0.0
	if len(pricingResult.Tiers) > 0 {
		dailyRent = pricingResult.Tiers[0].DailyRate
	}
	// #2352 / #2357（Owner 2026-11-15 改判）：档位决定回归「确认订单页」——
	// 确认页展示全额押金，并提供「差额押金」拉杆（差额需 2 位担保人）。
	requestedTier := req.DepositTier
	if requestedTier == "" {
		requestedTier = models.DepositTierFull
	}
	depositTier, fullDeposit, reducedAmount, validReduced := resolveDepositTier(&lockedInstrument, pricingResult, requestedTier)
	if requestedTier == models.DepositTierReduced && !validReduced && fullDeposit > 0 {
		// #2357 修正：不得静默回落成全额定档（会造成确认页与支付页金额不一致）。
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该乐器未配置差额押金档"})
		return
	}
	// #2357：确认页可请求 full / reduced（zero 仅当乐器全额押金 = 0）。
	if err := validateRequestedTier(requestedTier, fullDeposit, reducedAmount); err != nil {
		tx.Rollback()
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": err.Error()})
		return
	}
	// #2352 Rev.2 D1: 所有新单都进入信用评测（payscore），下单即落 pending。
	creditPath = models.DepositCreditPathPayscore
	deposit := fullDeposit
	if depositTier == models.DepositTierZero {
		deposit = 0
	}
	// #3171：零押金档下单强制双证资格（身份证正反 + 人脸核身 + 第二证件已审核）。
	// 档位来自乐器全额押金（resolveDepositTier），不看请求字符串（D5）。
	if depositTier == models.DepositTierZero {
		if bizCode, msg, reasons := checkDepositWaiverEligibility(db, userID); bizCode != 0 {
			tx.Rollback()
			c.JSON(http.StatusForbidden, gin.H{
				"code":    bizCode,
				"message": msg,
				"data":    gin.H{"reasons": reasons},
			})
			return
		}
	}
	needsGuarantors := false
	if depositTier == models.DepositTierReduced {
		if !validateCreditPathDepositRequest(c, db, userID, req.GuarantorIDs, req.RecommendationLetter, creditPath) {
			tx.Rollback()
			return
		}
		deposit = reducedAmount
		needsGuarantors = true
	}
	// Shipping fee is NOT charged at order creation (#1621): it is
	// confirmed at staff return-inspection (deducted from deposit).
	shippingFee := 0.0

	// Determine deposit calculation method for audit trail
	depositMethod := "base_daily_rate"
	depositRatio := 0.0
	depositMultiplier := 0.0
	{
		var cfgMap map[string]interface{}
		if json.Unmarshal([]byte(merchantConfigJSON), &cfgMap) == nil {
			if v, ok := cfgMap["deposit_ratio"].(float64); ok {
				depositRatio = v
			}
			if v, ok := cfgMap["deposit_multiplier"].(float64); ok {
				depositMultiplier = v
			}
		}
	}
	if totalPrice > 0 {
		depositMethod = "total_price"
	}

	// Build pricing tier snapshot
	pricingTiers := make([]services.PricingTierConfig, 0, len(pricingResult.Tiers))
	for _, t := range pricingResult.Tiers {
		pricingTiers = append(pricingTiers, services.PricingTierConfig{
			DaysMax:         t.DaysMax,
			DailyRate:       t.DailyRate,
			DiscountPercent: 0,
		})
	}

	// Calculate pricing_breakdown via rent calculator (before amount math:
	// TotalAmount includes discount-code/promo factors that must drive the
	// charged total — #1569).
	pricingBreakdown, err := services.CalculatePricingBreakdown(services.RentCalcInput{
		BaseDailyRate:     baseRate,
		LeaseTerm:         days,
		InstrumentID:      req.InstrumentID,
		DiscountCode:      req.DiscountCode,
		TenantID:          effectiveTenantID,
		OrgID:             &effectiveOrgID,
		Deposit:           deposit,
		DepositMethod:     depositMethod,
		DepositRatio:      depositRatio,
		DepositMultiplier: depositMultiplier,
		TotalPrice:        totalPrice,
		ShippingFee:       shippingFee,
		PricingTiers:      pricingTiers,
	})
	pricingBreakdownJSON := ""
	if err == nil && pricingBreakdown != nil {
		pricingBreakdownJSON = services.FormatPricingBreakdownJSON(pricingBreakdown)
	}

	// Total = rent subtotal (from pricing_breakdown, discount-inclusive) +
	// deposit + shipping. Fall back to dailyRate×days when the breakdown is
	// unavailable (should not happen).
	rentSubtotal := dailyRent * float64(days)
	if pricingBreakdown != nil && pricingBreakdown.TotalAmount > 0 {
		rentSubtotal = pricingBreakdown.TotalAmount
	}
	totalAmount := rentSubtotal + deposit + shippingFee

	// Points wallet validation
	var userWallet models.User
	if err := db.Where("id = ?", userID).First(&userWallet).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		tx.Rollback()
		return
	}

	// #2362 Rev.2（B1/A1/D4）：请求单位仍是元（兼容旧客户端），此处是唯一的
	// float→cents 边界；cap 基数为券后租金（rentSubtotal，不含押金/运费），
	// 比例来自 points_policies（整数比），无政策时按 legacy 三级回退不猜比例。
	rentAfterCouponCents := models.FromYuan(rentSubtotal)
	capRatioNum, capRatioDen := int64(0), int64(1)
	capRatioResolved := false
	capRatioSource := "unresolved"
	capPolicyPayRatio := 0.0
	var capPolicyRow struct {
		ScopeType string  `json:"scope_type"`
		ScopeID   *string `json:"scope_id"`
		PayRatio  float64 `json:"pay_ratio"`
	}
	if err := db.Table("points_policies").
		Select("scope_type, scope_id, max_pay_ratio AS pay_ratio").
		Where("is_active = ?", true).
		Order("CASE scope_type WHEN 'site' THEN 0 WHEN 'merchant' THEN 1 WHEN 'system' THEN 2 END ASC").
		Limit(1).Find(&capPolicyRow).Error; err == nil && capPolicyRow.PayRatio > 0 {
		if n, d, ok := pointsRatioFromDecimal(capPolicyRow.PayRatio); ok {
			capRatioNum, capRatioDen, capRatioResolved = n, d, true
			capRatioSource = "points_policy"
			capPolicyPayRatio = capPolicyRow.PayRatio
		}
	}
	if !capRatioResolved {
		if policy := services.GetGiftPolicyByLevel(db, levelIDOrZero(userWallet.MembershipLevelID)); policy != nil && policy.PayRatio > 0 {
			if n, d, ok := pointsRatioFromDecimal(policy.PayRatio); ok {
				capRatioNum, capRatioDen, capRatioResolved = n, d, true
				capRatioSource = "gift_policy"
				capPolicyPayRatio = policy.PayRatio
			}
		}
	}

	if req.GiftPointsUsed < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币使用数量不能为负"})
		tx.Rollback()
		return
	}
	if req.GiftPointsUsed > 0 {
		usedCents := models.FromYuan(req.GiftPointsUsed)
		if !capRatioResolved {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该订单的乐币比例无法确定，暂不可使用乐币"})
			tx.Rollback()
			return
		}
		if _, perr := validatePointsUsage(int64(rentAfterCouponCents), int64(usedCents), capRatioNum, capRatioDen); perr != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": perr.Code, "message": perr.Message})
			tx.Rollback()
			return
		}
		// #1757: wallet balance is cents; request is yuan (legacy client).
		// #1983 阶段 2：余额 = 未过期批次 SUM（users.promo_points 快照已废弃）。
		walletBalance, berr := services.GetUserPointsBalance(db, userWallet.ID)
		if berr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "计算乐币余额失败，请稍后重试"})
			tx.Rollback()
			return
		}
		if usedCents > walletBalance {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币不足"})
			tx.Rollback()
			return
		}
	}

	cashPaid := totalAmount - req.GiftPointsUsed
	if cashPaid < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币抵扣超过应付金额"})
		tx.Rollback()
		return
	}

	// Create order
	// #2010 S2: 收货地址并入 orders（TEXT）——字符串直存原值，对象/结构存 JSON 文本，
	// 与 GetOrder 原 lease_sessions 解包口径保真（string → 原值；object → JSON 文本）。
	orderDeliveryAddress := buildOrderDeliveryAddress(req.DeliveryAddress)
	startDateStr := req.StartDate
	endDateStr := req.EndDate
	// #3170：评测停用时下单不落 pending（整条评测链路不参与）；启用期与 develop 一致。
	creditState := ""
	if wechatpay.CreditAssessmentEnabled() {
		creditState = services.CreditStatePending
	}
	order := models.Order{
		ID:                   uuid.New().String(),
		TenantID:             effectiveTenantID,
		OrgID:                effectiveOrgID,
		UserID:               userID,
		InstrumentID:         req.InstrumentID,
		Level:                instrument.Level,
		LeaseTerm:            months,
		MonthlyRent:          0,
		Deposit:              models.FromYuan(deposit),
		DepositTier:          depositTier,
		DepositCreditPath:    creditPath,
		CreditState:          creditState, // #3170：启用期 pending（#2352 Rev.2 D1），停用期 ''
		DepositFull:          centsPtr(fullDeposit),
		DepositReduced:       reducedSnapshot(&lockedInstrument),
		DepositWaived:        false,
		RecommendationLetter: recommendationLetter(needsGuarantors, req.RecommendationLetter),
		ShippingFee:          models.FromYuan(shippingFee),
		DeliveryAddress:      orderDeliveryAddress,
		Status:               models.OrderStatusReserved, // Must pay via WeChat Pay before status becomes paid
		StartDate:            &startDateStr,
		EndDate:              &endDateStr,
		CashPaid:             models.FromYuan(cashPaid),
		GiftPointsUsed:       models.FromYuan(req.GiftPointsUsed),
		CreatedAt:            time.Now(),
		UpdatedAt:            time.Now(),
		PaymentDeadline:      computePaymentDeadline(db, effectiveTenantID, effectiveOrgID),
	}
	if pricingBreakdownJSON != "" {
		order.PricingBreakdown = &pricingBreakdownJSON
	}

	// Snapshot the applicable points policy at time of order（#2362 Rev.2 A1）：
	// 整数比 ratio_num/ratio_den 是 cap 的唯一来源；pay_ratio 仅保留兼容/展示。
	func() {
		snap := map[string]interface{}{
			"pay_ratio": capPolicyPayRatio,
			"ratio_num": capRatioNum,
			"ratio_den": capRatioDen,
			"source":    capRatioSource,
		}
		if capRatioSource == "points_policy" {
			snap["scope_type"] = capPolicyRow.ScopeType
			snap["scope_id"] = capPolicyRow.ScopeID
		}
		snapBytes, err := json.Marshal(snap)
		if err == nil {
			snapStr := string(snapBytes)
			order.PointsPolicySnapshot = &snapStr
		}
	}()

	// Snapshot creation request for audit/compliance
	requestSnapshot := map[string]interface{}{
		"start_date":       req.StartDate,
		"end_date":         req.EndDate,
		"rent_days":        days,
		"instrument_id":    req.InstrumentID,
		"delivery_address": req.DeliveryAddress,
		"notes":            req.Notes,
		"gift_points_used": req.GiftPointsUsed,
		"deposit_tier":     depositTier,
		"deposit_waived":   req.DepositWaived,
		"deposit_full":     fullDeposit,
		"deposit_reduced":  reducedAmount,
		"guarantor_ids":    req.GuarantorIDs,
	}
	if reqSnapshotJSON, err := json.Marshal(requestSnapshot); err == nil {
		snapStr := string(reqSnapshotJSON)
		order.RequestSnapshot = &snapStr
	}

	// Snapshot pricing config + calculation inputs for audit
	pricingConfigSnapshot := map[string]interface{}{
		"base_daily_rate":       baseRate,
		"total_price":           totalPrice,
		"merchant_config":       merchantConfigJSON,
		"tiers":                 pricingResult.Tiers,
		"calculated_daily_rent": dailyRent,
		"deposit":               deposit,
		"shipping_fee":          shippingFee,
		"days":                  days,
	}
	if pcSnapshotJSON, err := json.Marshal(pricingConfigSnapshot); err == nil {
		snapStr := string(pcSnapshotJSON)
		order.PricingConfigSnapshot = &snapStr
	}

	snapshotReferralLevel(&order)
	if err := createOrderWithNo(tx, &order); err != nil {
		tx.Rollback()
		log.Printf("[CreateOrder] create order failed: instrumentID=%s userID=%s err=%v", req.InstrumentID, userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建订单失败，请稍后重试"})
		return
	}
	insertInitialTermVersion(tx, &order)

	// Link guarantors to the order (#1557/#2321)
	if needsGuarantors {
		for _, gid := range req.GuarantorIDs {
			if err := tx.Create(&models.OrderGuarantor{OrderID: order.ID, GuarantorID: gid}).Error; err != nil {
				tx.Rollback()
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "关联担保人失败，请稍后重试"})
				return
			}
		}
	}

	// Record discount code usage and increment usage count (#1539)
	if req.DiscountCode != "" {
		if dc, policy := services.ResolveDiscountCode(tx, req.DiscountCode); dc != nil && policy != nil {
			discountAmount := order.CashPaid.ToYuan() * (1 - policy.RentDiscount)
			if policy.MaxAmount > 0 && discountAmount > policy.MaxAmount.ToYuan() {
				discountAmount = policy.MaxAmount.ToYuan()
			}
			tx.Create(&models.DiscountCodeUsage{
				ID:             uuid.New().String(),
				CodeID:         dc.ID,
				OrderID:        order.ID,
				UserID:         userID,
				DiscountAmount: discountAmount,
				CreatedAt:      time.Now(),
			})
			tx.Model(&models.DiscountCode{}).Where("id = ?", dc.ID).
				Update("usage_count", gorm.Expr("usage_count + 1"))
		}
	}

	// Deduct gift points from wallet (inside transaction). #1757: wallet
	// balance is cents; the request value is yuan (legacy client) → convert.
	// #1983 阶段 2：改为按 FIFO 扣减批次（余额唯一真源），不再写 users.promo_points 快照。
	if req.GiftPointsUsed > 0 {
		giftUsedCents := models.FromYuan(req.GiftPointsUsed)

		// Pre-generate the transaction id: FIFO 留痕以该 id 作为 transaction_id（与支付回调口径一致）。
		txID := uuid.New().String()
		consumed, cerr := services.ConsumePointsFIFO(tx, userID, giftUsedCents, txID)
		if cerr != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "扣除乐币失败，请稍后重试"})
			return
		}
		if consumed < giftUsedCents {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐币不足"})
			return
		}

		// 扣减后余额（同事务内 SUM，供流水展示）。
		newPromo, _ := services.GetUserPointsBalance(tx, userID)

		pt := models.PointsTransaction{
			ID:                txID,
			UserID:            userID,
			TenantID:          effectiveTenantID,
			Type:              "order_deduct",
			Amount:            -giftUsedCents,
			BalanceAfterPromo: float64(newPromo),
			OrderID:           &order.ID,
			Description:       "订单赠送点数抵扣",
			CreatedAt:         time.Now(),
		}
		if err := tx.Create(&pt).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "记录乐币流水失败，请稍后重试"})
			return
		}
	}

	// Create electronic contract
	contract := models.ElectronicContract{
		ID:             uuid.New().String(),
		TenantID:       effectiveTenantID,
		OrgID:          stringPtr(effectiveOrgID),
		OrderID:        order.ID,
		UserID:         userID,
		InstrumentID:   req.InstrumentID,
		ContractNumber: fmt.Sprintf("CT-%s", order.ID[:8]),
		Status:         "active",
		GeneratedAt:    time.Now(),
		ContractURL:    "",
	}
	if err := tx.Create(&contract).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建合同失败，请稍后重试"})
		return
	}

	// Update instrument stock_status
	if err := tx.Model(&models.Instrument{}).Where("id = ?", req.InstrumentID).Update("stock_status", models.StockStatusRented).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "锁定乐器库存失败，请稍后重试"})
		return
	}

	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交订单事务失败，请稍后重试"})
		return
	}

	// Build response
	respData := gin.H{
		"order_id": order.ID,
		"amount":   totalAmount,
		// #3170：下单响应下发评测需求位（停用恒 false），前端据此决定是否进入评测。
		"requires_assessment": services.RequiresCreditAssessment(
			order.DepositTier, order.DepositCreditPath, orderDepositCents(&order),
			wechatpay.CreditAssessmentEnabled()),
		"deposit":         deposit,
		"deposit_tier":    depositTier,
		"deposit_full":    fullDeposit,
		"deposit_reduced": reducedAmount,
		"lease_id":        order.ID, // #2010 S4: session 已废弃；lease_id 语义=order.ID
		"contract_id":     contract.ID,
		"payment_url":     "https://pay.example.com/" + order.ID,
	}

	// #1934（受控商户）: outbound 转发会话在下单时自动创建（docs/cases/transit.md B1）。
	// 判定：乐器的归属租户为受控商户（GetMerchantTransitInfo 命中 controlled）。
	// audit #1934 Bug6: 幂等守卫 —— 同 order 同 direction 已存在则跳过，防重复下单/重试产生重复会话。
	if ti := GetMerchantTransitInfo(c.Request.Context(), instrument.TenantID); ti != nil && ti.MerchantType == models.MerchantTypeControlled {
		dbCommitted := database.GetDB().WithContext(c.Request.Context())
		var outboundCount int64
		dbCommitted.Model(&models.ForwardingSession{}).
			Where("order_id = ? AND direction = ?", order.ID, models.ForwardingDirectionOutbound).
			Count(&outboundCount)
		if outboundCount == 0 {
			createForwardingSession(c, dbCommitted, instrument.TenantID, order.OrgID, order.ID, order.ID, order.InstrumentID, models.ForwardingDirectionOutbound)
		}
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20000,
		"message": "下单成功",
		"data":    respData,
	})
}

// POST /api/user/orders/batch - Batch create rental orders
func (h *UserRentalHandler) BatchCreateOrder(c *gin.Context) {
	// #2964：批量下单同规则（#1014 邻居检查），不得只改单件路径。
	if middleware.IsStaffContext(c.Request.Context()) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40312, "message": "员工账户不支持下单，请切换到顾客身份后使用"})
		return
	}

	var req struct {
		Items []struct {
			InstrumentID string `json:"instrument_id" binding:"required"`
			StartDate    string `json:"start_date" binding:"required"`
			EndDate      string `json:"end_date" binding:"required"`
			RentDays     int    `json:"rent_days"`
		} `json:"items" binding:"required,min=1"`
		DeliveryAddress      interface{} `json:"delivery_address"`
		DepositWaived        bool        `json:"deposit_waived"`        // legacy alias: mapped to reduced (#1557/#2321)
		DepositTier          string      `json:"deposit_tier"`          // #2321: full|reduced|zero (all items)
		DepositCreditPath    string      `json:"deposit_credit_path"`   // #2327 D13: internal|payscore (all items)
		GuarantorIDs         []string    `json:"guarantor_ids"`         // shared guarantors for all items (#1557)
		RecommendationLetter string      `json:"recommendation_letter"` // #1867: deposit-free letter URL
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg（中文点名，不回传 Go/JSON 内部措辞）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)
	if !validDepositTier(req.DepositTier) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "押金档位无效"})
		return
	}
	creditPath, ok := normalizeDepositCreditPath(req.DepositCreditPath)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "押金信用方式无效"})
		return
	}
	// #3161 decision 5: server fixes the credit path for both single and batch
	// orders; the client-supplied value is ignored after validation.
	creditPath = models.DepositCreditPathPayscore

	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "用户信息同步失败，请重试"})
		return
	}

	effectiveTenantID := tenantID
	effectiveOrgID := orgID

	db = database.GetDB().WithContext(ctx)

	// Verify all instruments are available (no tenant_id filter for guests)
	verified := make([]models.Instrument, 0, len(req.Items))
	for _, item := range req.Items {
		var inst models.Instrument
		if err := db.Where("id = ? AND stock_status = ?", item.InstrumentID, "available").First(&inst).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器 " + item.InstrumentID + " 暂不可租"})
			return
		}
		verified = append(verified, inst)
	}

	// #2509/#2512: guest (tid empty) — derive tenant/org from the instruments.
	// The org is always sites.org_id (never sites.id); if any instrument cannot
	// be resolved the whole batch is rejected before any write (D4).
	if effectiveTenantID == "" && len(verified) > 0 {
		effectiveTenantID = verified[0].TenantID
		org := ""
		for i := range verified {
			resolved := resolveOrderOrgID(db, &verified[i])
			if resolved == "" {
				log.Printf("[CreateBatchOrders] WARN: instrument %s has no resolvable org (org_id/site_id/current_site_id empty or site missing org)", verified[i].ID)
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器 " + verified[i].ID + " 归属信息不完整，暂时无法下单，请联系门店"})
				return
			}
			if org == "" {
				org = resolved
			}
		}
		effectiveOrgID = org
	}

	// #2040/#3171: 下单前置——身份证照 + 已实名（员工审核放行）方可下单。
	// 零押金档的双证资格闸门在循环内按逐件解析出的档位触发（waiverChecked）。
	// Runs before the guarantor ownership check so the more fundamental
	// eligibility failure surfaces first; EnsureLocalUser has already
	// guaranteed the local user row.
	if !requireIdentityForOrder(c, db, userID) {
		return
	}

	// Ensure user exists locally (guest may not have a local record yet)
	var existingUser models.User
	if err := db.Where("id = ?", userID).First(&existingUser).Error; err != nil {
		iamSub := middleware.GetUserID(ctx)
		nilUUID := "00000000-0000-0000-0000-000000000000"
		shadowUser := models.User{
			ID:        userID,
			IAMSub:    iamSub,
			TenantID:  nilUUID,
			OrgID:     nilUUID,
			IsShadow:  true,
			Status:    "active",
			Name:      "Guest",
			CreatedAt: time.Now(),
			UpdatedAt: time.Now(),
		}
		if err := db.Create(&shadowUser).Error; err != nil {
			log.Printf("[BatchCreateOrder] create shadow user failed: userID=%s err=%v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建用户记录失败，请稍后重试"})
			return
		}
		// Fetch real user info from IAM to replace shadow defaults
		iamClient := services.NewIAMClient()
		if iamUser, err := iamClient.GetUser(userID); err == nil && iamUser != nil {
			db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
				"name":  iamUser.Name,
				"email": iamUser.Email,
				"phone": iamUser.Phone,
			})
		}
	}

	// Fetch user wallet for membership_level_id (needed for pricing_breakdown)
	var userWallet models.User
	db.Where("id = ?", userID).First(&userWallet)

	// Resolve merchant pricing config once (used for all items)
	var merchantConfigJSON string
	var config models.MerchantPricingConfig
	if err := db.Where("tenant_id = ?", effectiveTenantID).First(&config).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			var defaultTemplate models.PricingTemplate
			if err2 := db.Where("is_system_default = ? AND is_active = ?", true, true).First(&defaultTemplate).Error; err2 != nil {
				merchantConfigJSON = "{}"
			} else {
				merchantConfigJSON = defaultTemplate.ConfigSchema
			}
		} else {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "价格配置读取失败，请重试"})
			return
		}
	} else {
		merchantConfigJSON = config.Config
	}

	// Process all orders in a single transaction
	tx := db.Begin()

	type orderResult struct {
		OrderID            string  `json:"order_id"`
		Amount             float64 `json:"amount"`
		Status             string  `json:"status"`
		RequiresAssessment bool    `json:"requires_assessment"` // #3170
	}

	var results []orderResult
	totalAmount := 0.0
	guarantorChecked := false
	// #3171：零押金档资格只缓存「通过」结果（D6）——缓存失败会让后续件跳过校验。
	waiverChecked := false
	requestedTier := req.DepositTier
	if requestedTier == "" {
		requestedTier = models.DepositTierFull
	}

	for _, item := range req.Items {
		startDate, err := time.Parse("2006-01-02", item.StartDate)
		if err != nil {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器 " + item.InstrumentID + " 的开始日期格式不正确"})
			return
		}

		// #1762: server-authoritative end_date — rent_qty overrides the
		// client-supplied end_date (same rule as CreateOrder).
		var endDate time.Time
		if item.RentDays > 0 {
			endDate = services.CalculateEndDate(startDate, item.RentDays)
			item.EndDate = endDate.Format("2006-01-02")
		} else {
			endDate, err = time.Parse("2006-01-02", item.EndDate)
			if err != nil {
				tx.Rollback()
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器 " + item.InstrumentID + " 的结束日期格式不正确"})
				return
			}
			if endDate.Before(startDate) {
				tx.Rollback()
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "乐器 " + item.InstrumentID + " 的结束日期早于开始日期"})
				return
			}
		}

		// Lock and verify instrument
		var lockedInstrument models.Instrument
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Where("id = ? AND tenant_id = ? AND stock_status = ?", item.InstrumentID, effectiveTenantID, "available").
			First(&lockedInstrument).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "乐器 " + item.InstrumentID + " 已被租出"})
			return
		}

		// Calculate pricing
		days := services.CalculateDays(startDate, endDate)
		months := days / 30

		baseRate := 0.0
		if lockedInstrument.BaseDailyRate != nil {
			baseRate = (*lockedInstrument.BaseDailyRate).ToYuan()
		}
		totalPrice := 0.0
		if lockedInstrument.TotalPrice != nil {
			totalPrice = (*lockedInstrument.TotalPrice).ToYuan()
		}
		pricingResult := services.CalculatePricing(baseRate, totalPrice, merchantConfigJSON, lockedInstrument.PricingOverrides, lockedInstrument.Pricing)
		dailyRent := 0.0
		if len(pricingResult.Tiers) > 0 {
			dailyRent = pricingResult.Tiers[0].DailyRate
		}
		depositTier, fullDeposit, reducedAmount, _ := resolveDepositTier(&lockedInstrument, pricingResult, requestedTier)
		// #2357: 零押档只允许「乐器全额押金 = 0」；全额>0 请求 zero 直接拒绝
		// （旧版曾按 payscore 放行，等于凭信用免掉全部押金，已按 Owner 口径废止）。
		if requestedTier == models.DepositTierZero && fullDeposit > 0 {
			tx.Rollback()
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该乐器不支持零押金档，请选择其他押金档位"})
			return
		}
		deposit := fullDeposit
		if depositTier == models.DepositTierZero {
			deposit = 0
		}
		// #3171：逐件解析出的档位为 zero 时校验双证资格（D5：不收请求字符串）。
		if depositTier == models.DepositTierZero && !waiverChecked {
			if bizCode, msg, reasons := checkDepositWaiverEligibility(db, userID); bizCode != 0 {
				tx.Rollback()
				c.JSON(http.StatusForbidden, gin.H{
					"code":    bizCode,
					"message": msg,
					"data":    gin.H{"reasons": reasons},
				})
				return
			}
			waiverChecked = true
		}
		needsGuarantors := false
		if depositTier == models.DepositTierReduced {
			if !guarantorChecked {
				if !validateCreditPathDepositRequest(c, db, userID, req.GuarantorIDs, req.RecommendationLetter, creditPath) {
					tx.Rollback()
					return
				}
				guarantorChecked = true
			}
			deposit = reducedAmount
			needsGuarantors = true
		}
		// Shipping fee is NOT charged at order creation (#1621): it is
		// confirmed at staff return-inspection (deducted from deposit).
		shippingFee := 0.0

		// Calculate pricing_breakdown (needed for payment page display)
		pricingTiers := make([]services.PricingTierConfig, 0, len(pricingResult.Tiers))
		for _, t := range pricingResult.Tiers {
			pricingTiers = append(pricingTiers, services.PricingTierConfig{
				DaysMax:   t.DaysMax,
				DailyRate: t.DailyRate,
			})
		}
		var pricingBreakdownJSON *string
		pb, calcErr := services.CalculatePricingBreakdown(services.RentCalcInput{
			BaseDailyRate: baseRate,
			LeaseTerm:     days,
			InstrumentID:  item.InstrumentID,
			TenantID:      effectiveTenantID,
			OrgID:         &effectiveOrgID,
			Deposit:       deposit,
			ShippingFee:   shippingFee,
			TotalPrice:    totalPrice,
			PricingTiers:  pricingTiers,
		})
		if calcErr == nil && pb != nil {
			pbJSON := services.FormatPricingBreakdownJSON(pb)
			pricingBreakdownJSON = &pbJSON
		}

		rentSubtotal := dailyRent * float64(days)
		orderAmount := rentSubtotal + deposit + shippingFee

		startDateStr := item.StartDate
		endDateStr := item.EndDate

		// #3170：评测停用时不落 pending（两个下单入口同一口径）。
		batchCreditState := ""
		if wechatpay.CreditAssessmentEnabled() {
			batchCreditState = services.CreditStatePending
		}
		order := models.Order{
			ID:                   uuid.New().String(),
			TenantID:             effectiveTenantID,
			OrgID:                effectiveOrgID,
			UserID:               userID,
			InstrumentID:         item.InstrumentID,
			Level:                lockedInstrument.Level,
			LeaseTerm:            months,
			MonthlyRent:          0,
			Deposit:              models.FromYuan(deposit),
			DepositTier:          depositTier,
			DepositCreditPath:    creditPath,
			CreditState:          batchCreditState, // #3170：启用期 pending，停用期 ''
			DepositFull:          centsPtr(fullDeposit),
			DepositReduced:       reducedSnapshot(&lockedInstrument),
			DepositWaived:        false,
			RecommendationLetter: recommendationLetter(needsGuarantors, req.RecommendationLetter),
			ShippingFee:          models.FromYuan(shippingFee),
			DeliveryAddress:      buildOrderDeliveryAddress(req.DeliveryAddress), // #2010 S2
			CashPaid:             models.FromYuan(orderAmount),
			Status:               models.OrderStatusReserved,
			StartDate:            &startDateStr,
			EndDate:              &endDateStr,
			PaymentDeadline:      computePaymentDeadline(db, effectiveTenantID, effectiveOrgID),
			CreatedAt:            time.Now(),
			UpdatedAt:            time.Now(),
			PricingBreakdown:     pricingBreakdownJSON,
		}

		// Snapshot applicable gift policy (#1900: replaces legacy points_policies)
		if policy := services.GetGiftPolicyByLevel(database.GetDB().WithContext(c.Request.Context()), levelIDOrZero(userWallet.MembershipLevelID)); policy != nil {
			snap, err := json.Marshal(map[string]interface{}{
				"source":         "gift_policies",
				"level_id":       policy.LevelID,
				"pay_ratio":      policy.PayRatio,
				"referral_ratio": policy.ReferralRatio,
			})
			if err == nil {
				snapStr := string(snap)
				order.PointsPolicySnapshot = &snapStr
			}
		}

		// Snapshot creation request for audit/compliance
		requestSnapshot := map[string]interface{}{
			"start_date":       item.StartDate,
			"end_date":         item.EndDate,
			"rent_days":        days,
			"instrument_id":    item.InstrumentID,
			"delivery_address": req.DeliveryAddress,
			"deposit_tier":     depositTier,
			"deposit_waived":   req.DepositWaived,
			"deposit_full":     fullDeposit,
			"deposit_reduced":  reducedAmount,
			"guarantor_ids":    req.GuarantorIDs,
		}
		if reqSnapshotJSON, err := json.Marshal(requestSnapshot); err == nil {
			snapStr := string(reqSnapshotJSON)
			order.RequestSnapshot = &snapStr
		}

		// Snapshot pricing config + calculation inputs for audit
		pricingConfigSnapshot := map[string]interface{}{
			"base_daily_rate":       baseRate,
			"total_price":           totalPrice,
			"merchant_config":       merchantConfigJSON,
			"tiers":                 pricingResult.Tiers,
			"calculated_daily_rent": dailyRent,
			"deposit":               deposit,
			"shipping_fee":          shippingFee,
			"days":                  days,
		}
		if pcSnapshotJSON, err := json.Marshal(pricingConfigSnapshot); err == nil {
			snapStr := string(pcSnapshotJSON)
			order.PricingConfigSnapshot = &snapStr
		}

		snapshotReferralLevel(&order)
		if err := createOrderWithNo(tx, &order); err != nil {
			tx.Rollback()
			log.Printf("[BatchCreateOrder] create order failed: instrumentID=%s err=%v", item.InstrumentID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建订单失败，请稍后重试"})
			return
		}
		insertInitialTermVersion(tx, &order)

		// Link guarantors to this order (batch shares the same guarantors) (#1557/#2321)
		if needsGuarantors {
			for _, gid := range req.GuarantorIDs {
				if err := tx.Create(&models.OrderGuarantor{OrderID: order.ID, GuarantorID: gid}).Error; err != nil {
					tx.Rollback()
					log.Printf("[BatchCreateOrder] link guarantor failed: instrumentID=%s guarantorID=%s err=%v", item.InstrumentID, gid, err)
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "关联担保人失败，请稍后重试"})
					return
				}
			}
		}

		// Create electronic contract
		contract := models.ElectronicContract{
			TenantID:       effectiveTenantID,
			OrgID:          stringPtr(effectiveOrgID),
			OrderID:        order.ID,
			UserID:         userID,
			InstrumentID:   item.InstrumentID,
			ContractNumber: fmt.Sprintf("CT-%s", order.ID[:8]),
			Status:         "active",
			GeneratedAt:    time.Now(),
			ContractURL:    "",
		}
		if err := tx.Create(&contract).Error; err != nil {
			tx.Rollback()
			log.Printf("[BatchCreateOrder] create contract failed: instrumentID=%s err=%v", item.InstrumentID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建合同失败，请稍后重试"})
			return
		}

		// Update instrument stock_status
		if err := tx.Model(&models.Instrument{}).Where("id = ?", item.InstrumentID).Update("stock_status", models.StockStatusRented).Error; err != nil {
			tx.Rollback()
			log.Printf("[BatchCreateOrder] reserve instrument failed: instrumentID=%s err=%v", item.InstrumentID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "锁定乐器库存失败，请稍后重试"})
			return
		}

		results = append(results, orderResult{
			OrderID: order.ID,
			Amount:  orderAmount,
			Status:  models.OrderStatusReserved,
			RequiresAssessment: services.RequiresCreditAssessment(
				order.DepositTier, order.DepositCreditPath, orderDepositCents(&order),
				wechatpay.CreditAssessmentEnabled()),
		})
		totalAmount += orderAmount
	}

	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交订单事务失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20000,
		"message": "下单成功",
		"data": gin.H{
			"orders":       results,
			"total_amount": totalAmount,
		},
	})
}

// GET /api/user/contracts/:id - Get electronic contract
// GET /api/user/contracts - List my contracts
func (h *UserRentalHandler) ListContracts(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)

	db := database.GetDB().WithContext(ctx)

	var contracts []models.ElectronicContract
	if err := db.Where("user_id = ?", userID).Order("generated_at DESC").Find(&contracts).Error; err != nil {
		log.Printf("[ListContracts] query contracts failed: userID=%s err=%v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询合同失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list": contracts,
		},
	})
}

// GET /api/user/contracts/:id - Get contract with joined data
func (h *UserRentalHandler) GetContract(c *gin.Context) {
	contractID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)

	db := database.GetDB().WithContext(ctx)

	var contract models.ElectronicContract
	q := db.Where("id = ? AND user_id = ?", contractID, userID)
	if tenantID != "" {
		q = q.Where("tenant_id = ?", tenantID)
	}
	if err := q.First(&contract).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "合同不存在"})
		return
	}

	// Join with order and instrument for display data
	type ContractDetail struct {
		models.ElectronicContract
		InstrumentName string  `json:"instrument_name"`
		OrderStatus    string  `json:"order_status"`
		StartDate      string  `json:"start_date"`
		EndDate        string  `json:"end_date"`
		MonthlyRent    float64 `json:"monthly_rent"`
		Deposit        float64 `json:"deposit"`
	}

	detail := ContractDetail{
		ElectronicContract: contract,
	}

	var order struct {
		Status      string  `json:"status"`
		StartDate   string  `json:"start_date"`
		EndDate     string  `json:"end_date"`
		MonthlyRent float64 `json:"monthly_rent"`
		Deposit     float64 `json:"deposit"`
	}
	if err := db.Table("orders").Where("id = ?", contract.OrderID).First(&order).Error; err == nil {
		detail.OrderStatus = order.Status
		detail.StartDate = order.StartDate
		detail.EndDate = order.EndDate
		detail.MonthlyRent = order.MonthlyRent
		detail.Deposit = order.Deposit
	}

	var instrument struct {
		SN string `json:"sn"`
	}
	if err := db.Table("instruments").Where("id = ?", contract.InstrumentID).First(&instrument).Error; err == nil {
		detail.InstrumentName = instrument.SN
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": detail,
	})
}

// GET /api/user/orders/counts - Get order counts by status for current user
func (h *UserRentalHandler) GetOrderCounts(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)

	db := database.GetDB().WithContext(ctx)

	var localUser models.User
	if err := db.Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{"reserved": 0, "in_lease": 0, "returning": 0, "completed": 0},
		})
		return
	}

	var reserved, inLease, returning, completed int64
	db.Model(&models.Order{}).Where("user_id = ? AND status = ?", localUser.ID, "reserved").Count(&reserved)
	db.Model(&models.Order{}).Where("user_id = ? AND status = ?", localUser.ID, "in_lease").Count(&inLease)
	db.Model(&models.Order{}).Where("user_id = ? AND status = ?", localUser.ID, "returning").Count(&returning)
	db.Model(&models.Order{}).Where("user_id = ? AND status = ?", localUser.ID, "completed").Count(&completed)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"reserved":  reserved,
			"in_lease":  inLease,
			"returning": returning,
			"completed": completed,
		},
	})
}

func queryApplicablePointsPolicies(db *gorm.DB, tenantID string, orgID string) ([]models.PointsPolicy, error) {
	var policies []models.PointsPolicy
	if err := db.Where("is_active = ?", true).Find(&policies).Error; err != nil {
		return nil, err
	}
	sort.Slice(policies, func(i, j int) bool {
		return policyPriority(policies[i], tenantID, orgID) < policyPriority(policies[j], tenantID, orgID)
	})
	return policies, nil
}

func policyPriority(p models.PointsPolicy, tenantID string, orgID string) int {
	if p.ScopeType == "site" && p.ScopeID != nil && *p.ScopeID == orgID {
		return 1
	}
	if p.ScopeType == "merchant" && p.ScopeID != nil && *p.ScopeID == tenantID {
		return 2
	}
	if p.ScopeType == "system" {
		return 3
	}
	return 4
}

func floorFloat(v float64) float64 {
	return float64(int(v))
}

// CalculateRental calculates pricing breakdown for a rental (v3 tiered + points caps).
func (h *UserRentalHandler) CalculateRental(c *gin.Context) {
	var req struct {
		InstrumentID string `json:"instrument_id" binding:"required"`
		Days         int    `json:"days" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if req.Days <= 0 {
		// #2881：业务校验保持 40002 + 中文可行动文案
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择乐器并填写大于 0 的续租天数"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	// Load instrument
	var instrument models.Instrument
	if err := db.Where("id = ?", req.InstrumentID).First(&instrument).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "乐器不存在"})
		return
	}

	baseRate := float64(0)
	if instrument.BaseDailyRate != nil {
		baseRate = (*instrument.BaseDailyRate).ToYuan()
	}
	totalPrice := float64(0)
	if instrument.TotalPrice != nil {
		totalPrice = (*instrument.TotalPrice).ToYuan()
	}

	// #2414：与 pricing-v2 / 下单同源——商户定价配置（缺省回退系统默认模板）。
	var merchantConfigJSON string
	var pricingConfig models.MerchantPricingConfig
	if err := merchantConfigDB(ctx).Where("tenant_id = ?", instrument.TenantID).First(&pricingConfig).Error; err != nil {
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "价格配置读取失败，请重试"})
			return
		}
		var defaultTemplate models.PricingTemplate
		if err := db.Where("is_system_default = ? AND is_active = ?", true, true).First(&defaultTemplate).Error; err != nil {
			merchantConfigJSON = "{}"
		} else {
			merchantConfigJSON = defaultTemplate.ConfigSchema
		}
	} else {
		merchantConfigJSON = pricingConfig.Config
	}

	pricingResult := services.CalculatePricing(baseRate, totalPrice, merchantConfigJSON, instrument.PricingOverrides, instrument.Pricing)

	// 紧急修改：instrument.deposit 非 nil 即覆盖（0=显式零押金）；NULL 才取定价押金。
	depositYuan := pricingResult.Deposit
	if instrumentDepositExplicit(&instrument) {
		depositYuan = (*instrument.Deposit).ToYuan()
	}
	// 响应 deposit 与 pricing-v2 逐值相等（分，见 docs/spec/api/api.md §8.12）。
	depositCents := int64(math.Round(depositYuan * 100))

	// 租金分解复用同一份 InstrumentPricing.Tiers（不再走 CalculateTieredPricing 的全局档位）。
	// #3222：报价用「未打折基准 + 折扣因子」表达档位，而不是「折后价 + 折扣因子」——
	// 后者会让 CalculatePricingBreakdown 再乘一次 (1−d) 形成双重折扣，也让
	// tiers[].discount_percent 恒为 0（与 effective_rate 已打折自相矛盾）。
	// 逐值金额不变：base × (1−d) × days 与旧的「折后 rate × 1 × days」相等。
	pricingTiers := make([]services.PricingTierConfig, 0, len(pricingResult.Tiers))
	for _, t := range pricingResult.Tiers {
		pricingTiers = append(pricingTiers, services.PricingTierConfig{
			DaysMax:         t.DaysMax,
			DailyRate:       pricingResult.BaseDailyRate, // 未打折基准
			DiscountPercent: t.DiscountPercent,           // 折扣只由折扣因子承载
		})
	}

	// Shipping fee
	shippingFee := float64(50) // system default

	breakdown, err := services.CalculatePricingBreakdown(services.RentCalcInput{
		BaseDailyRate: pricingResult.BaseDailyRate,
		LeaseTerm:     req.Days,
		InstrumentID:  instrument.ID,
		TenantID:      instrument.TenantID,
		OrgID:         instrument.OrgID,
		Deposit:       depositYuan,
		DepositMethod: pricingResult.DepositMode,
		TotalPrice:    totalPrice,
		ShippingFee:   shippingFee,
		PricingTiers:  pricingTiers,
	})
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "计算租金失败，请稍后重试"})
		return
	}
	totalRent := breakdown.TotalAmount
	tierDetails := make([]services.TierDetail, 0, len(breakdown.TierSegments))
	daysMin := 1
	for _, seg := range breakdown.TierSegments {
		daysMax := daysMin + seg.Days - 1
		tierDetails = append(tierDetails, services.TierDetail{
			DaysMin:         daysMin,
			DaysMax:         daysMax,
			DiscountPercent: int(math.Round((1 - seg.Discount) * 100)),
			DaysInTier:      seg.Days,
			EffectiveRate:   seg.Rate * seg.Discount,
			Subtotal:        math.Round(seg.Subtotal * 100), // D4: 分
		})
		daysMin = daysMax + 1
	}

	totalRentCents := int64(math.Round(totalRent * 100))
	// Membership discount
	memberDiscountPercent := float64(0)
	memberDiscountAmountCents := int64(0)
	var localUser models.User
	if err := db.Where("iam_sub = ?", userID).First(&localUser).Error; err == nil && localUser.MembershipLevelID != nil {
		var rebate models.RebateConfig
		if err := db.Where("level_id = ? AND is_active = ?", *localUser.MembershipLevelID, true).First(&rebate).Error; err == nil {
			// RebateConfig.rent_ratio is a discount ratio (e.g., 0.95 = 5% off)
			if rebate.RentRatio > 0 && rebate.RentRatio < 1 {
				memberDiscountPercent = (1 - rebate.RentRatio) * 100
				memberDiscountAmountCents = int64(math.Round(float64(totalRentCents) * (1 - rebate.RentRatio)))
			}
		}
	}

	// Points caps
	giftPointsBalance := float64(0)
	prepaidPointsBalance := float64(0)
	if localUser.ID != "" {
		// #1983 阶段 2：余额 = 未过期批次 SUM（users.promo_points 快照已废弃）。
		if bal, berr := services.GetUserPointsBalance(db, localUser.ID); berr == nil {
			giftPointsBalance = float64(bal)
		}
		prepaidPointsBalance = localUser.PrepaidPoints.ToYuan()
	}

	// #3397: the gift cap uses the very same formula as POST /api/pay/calculate:
	//   cap_cents = cash_to_pay(分) × pay_ratio; cash_to_pay = total_rent + deposit
	// The estimated shipping fee is disclosed only, never part of the base
	// (#3222/#1621), and the ratio comes from the shared resolver.
	giftPointsMaxCents := float64(0)
	if localUser.ID != "" {
		giftCapBaseCents := totalRentCents + depositCents
		ratio := resolveGiftPayRatio(db, levelIDOrZero(localUser.MembershipLevelID), middleware.GetTenantID(ctx), "")
		giftPointsMaxCents = math.Floor(float64(giftCapBaseCents) * ratio)
		if giftPointsBalance < giftPointsMaxCents {
			giftPointsMaxCents = giftPointsBalance
		}
	}

	prepaidPointsMax := prepaidPointsBalance
	shippingFeeCents := int64(math.Round(shippingFee * 100))
	// #3222：cash_to_pay 是本单实收（租金 + 押金），与 POST /api/user/orders 的
	// amount 同源。物流费不在下单收取（#1621），仅作预计值单独披露。
	cashToPayCents := totalRentCents + depositCents

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"tiers":                   tierDetails,
		"total_rent":              totalRentCents,
		"member_discount_percent": memberDiscountPercent,
		"member_discount_amount":  memberDiscountAmountCents,
		"deposit":                 depositCents,
		"shipping_fee":            shippingFeeCents,
		"gift_points_max":         math.Floor(giftPointsMaxCents / 100),
		"prepaid_points_max":      prepaidPointsMax,
		"gift_points_used":        0,
		"prepaid_points_used":     0,
		"cash_to_pay":             cashToPayCents,
	}})
}

// computePaymentDeadline returns the deadline for payment.
// Priority: merchant_setting → system_setting → default 10 minutes.
func computePaymentDeadline(db *gorm.DB, tenantID, orgID string) *time.Time {
	defaultMin := 10

	// Check merchant-level override
	if tenantID != "" {
		var cfg struct{ PaymentTimeout *int }
		if err := db.Table("merchant_settlement_configs").
			Select("payment_timeout").
			Where("tenant_id = ? AND is_enabled = ?", tenantID, true).
			First(&cfg).Error; err == nil && cfg.PaymentTimeout != nil && *cfg.PaymentTimeout > 0 {
			deadline := time.Now().Add(time.Duration(*cfg.PaymentTimeout) * time.Minute)
			return &deadline
		}
	}

	// Check system-wide setting
	var setting models.SystemSetting
	if err := db.Where("setting_key = ?", "payment_timeout_minutes").First(&setting).Error; err == nil && setting.SettingValue != "" {
		if val, err2 := strconv.Atoi(setting.SettingValue); err2 == nil && val > 0 {
			deadline := time.Now().Add(time.Duration(val) * time.Minute)
			return &deadline
		}
	}

	// Default
	deadline := time.Now().Add(time.Duration(defaultMin) * time.Minute)
	return &deadline
}

// validateZeroTierForFullDeposit 落实 #2352 D1：zero 档仅适用于「乐器全额押金 == 0」。
// 全额押金 > 0 的订单不得只凭信用评测免掉全部押金（4xx 拒绝）。
func validateZeroTierForFullDeposit(tier string, fullDeposit float64) error {
	if tier == models.DepositTierZero && fullDeposit > 0 {
		return errors.New("该乐器不支持零押金档，请选择其他押金档位")
	}
	return nil
}
