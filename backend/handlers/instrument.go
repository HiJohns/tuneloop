package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"log"
	"net/http"
	"sort"
	"strings"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/internal/service"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
)

var pricingService = service.NewPricingService()

// CreateInstrumentRequest is used for POST (create). Fields are optional except CategoryID.
// 紧急修改：deposit=0 既可能是「未配置」（历史默认 0），也可能是「显式零押金」。
// 约定：pricing JSON 的 deposit 也为 0 时视为显式；>0 的顶层值始终权威。
func instrumentDepositExplicit(instrument *models.Instrument) bool {
	if instrument == nil || instrument.Deposit == nil {
		return false
	}
	if *instrument.Deposit > 0 {
		return true
	}
	if instrument.Pricing == "" {
		return false
	}
	var pb map[string]interface{}
	if json.Unmarshal([]byte(instrument.Pricing), &pb) != nil {
		return false
	}
	v, ok := pb["deposit"].(float64)
	return ok && v == 0
}

// mergePricingDeposit keeps the historical single-record call sites unchanged.
// #2519 Rev.7 (B4): it is a thin wrapper over mergePricingFields so the JSONB
// merge logic exists exactly once.
func mergePricingDeposit(raw string, yuan float64) string {
	return mergePricingFields(raw, map[string]interface{}{"deposit": yuan})
}

type CreateInstrumentRequest struct {
	LevelID               string                   `json:"level_id"`
	CategoryID            string                   `json:"category_id" binding:"required"`
	SN                    string                   `json:"sn"`
	SiteID                string                   `json:"site_id"`
	Status                string                   `json:"status"`
	Pricing               map[string]interface{}   `json:"pricing"`
	BaseDailyRate         *float64                 `json:"base_daily_rate"`
	TotalPrice            *float64                 `json:"total_price"`
	Deposit               *float64                 `json:"deposit"`
	DepositReducedEnabled *bool                    `json:"deposit_reduced_enabled"`
	DepositReduced        *float64                 `json:"deposit_reduced"`
	Description           string                   `json:"description"`
	Images                []string                 `json:"images"`
	Video                 string                   `json:"video"`
	Poster                string                   `json:"poster"`
	Specifications        []map[string]interface{} `json:"specifications"`
	Properties            map[string]interface{}   `json:"properties"`
	Level                 string                   `json:"level"`
}

// UpdateInstrumentRequest is used for PUT (partial update). Pointer fields distinguish
// "not sent" (nil) from "explicitly cleared" (empty string).
type UpdateInstrumentRequest struct {
	CategoryID            *string                  `json:"category_id"`
	LevelID               *string                  `json:"level_id"`
	SiteID                *string                  `json:"site_id"`
	Status                *string                  `json:"status"`
	Description           *string                  `json:"description"`
	Video                 *string                  `json:"video"`
	Poster                *string                  `json:"poster"`
	Images                []string                 `json:"images"`
	Pricing               map[string]interface{}   `json:"pricing"`
	BaseDailyRate         *float64                 `json:"base_daily_rate"`
	TotalPrice            *float64                 `json:"total_price"`
	Deposit               *float64                 `json:"deposit"`
	DepositReducedEnabled *bool                    `json:"deposit_reduced_enabled"`
	DepositReduced        *float64                 `json:"deposit_reduced"`
	Specifications        []map[string]interface{} `json:"specifications"`
	Properties            map[string]interface{}   `json:"properties"`
	Level                 *string                  `json:"level"`
}

// instrumentPriceFieldsPresent reports whether the request carries any price
// field. #3568: non-managers may edit instrument profiles but must not set or
// modify pricing fields.
func instrumentPriceFieldsPresent(pricing map[string]interface{}, baseDailyRate, totalPrice, deposit, depositReduced *float64, depositReducedEnabled *bool) bool {
	return pricing != nil || baseDailyRate != nil || totalPrice != nil || deposit != nil || depositReduced != nil || depositReducedEnabled != nil
}

// processProperties handles the properties association logic for instruments
func processProperties(db *gorm.DB, instrumentID string, tenantID string, userID string, properties map[string]interface{}) error {
	return processPropertiesWithScope(db, instrumentID, tenantID, userID, properties, "", nil)
}

func processPropertiesWithScope(db *gorm.DB, instrumentID string, tenantID string, userID string,
	properties map[string]interface{}, categoryID string, rowPropValues map[string]string) error {

	// Resolve audit fields from user info (for pending property options)
	submitterID := userID
	merchantID := tenantID
	siteID := ""
	if userID != "" {
		var member struct{ SiteID string }
		if err := database.GetDB().Table("site_members").
			Joins("JOIN users ON users.id = site_members.user_id").
			Where("users.iam_sub = ?", userID).
			Select("site_members.site_id").First(&member).Error; err == nil {
			siteID = member.SiteID
		}
	}

	for propName, rawValues := range properties {

		// 1. Find property definition by name (platform-wide, unscoped)
		var prop models.Property
		if err := database.GetDB().Where("name = ?", propName).First(&prop).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				log.Printf("[processProperties] property '%s' not defined, skipping", propName)
				continue
			}
			return err
		}
		// Use the property's own tenant_id (properties are platform-level, FK requires matching tenant)
		effectiveTenantID := prop.TenantID

		// Determine scope for this property
		scopeCategoryID := ""
		scopeParentValue := ""
		if prop.ScopeType == "category" && prop.RelatedCategoryID != nil && categoryID != "" {
			scopeCategoryID = categoryID
		} else if prop.ScopeType == "property" && prop.RelatedPropertyID != nil && rowPropValues != nil {
			var parentProp models.Property
			if err := database.GetDB().Where("id = ?", *prop.RelatedPropertyID).First(&parentProp).Error; err == nil {
				if pv, ok := rowPropValues[parentProp.Name]; ok {
					scopeParentValue = pv
				}
			}
		}

		// Convert values to string slice
		values, ok := toStringSlice(rawValues)
		if !ok || len(values) == 0 {
			continue
		}

		for _, value := range values {
			if value == "" {
				continue
			}

			// 2. Check if property option exists (handle scope and alias)
			var propOption models.PropertyOption
			q := database.GetDB().Where("property_name = ? AND value = ?", prop.Name, value)
			if scopeCategoryID != "" {
				q = q.Where("scope_category_id = ?", scopeCategoryID)
			} else {
				q = q.Where("scope_category_id IS NULL")
			}
			if scopeParentValue != "" {
				q = q.Where("scope_parent_value = ?", scopeParentValue)
			} else {
				q = q.Where("scope_parent_value IS NULL")
			}
			err := q.First(&propOption).Error

			if errors.Is(err, gorm.ErrRecordNotFound) {
				// 3. Create new property option with status=pending
				propOption = models.PropertyOption{
					ID:           uuid.New().String(),
					TenantID:     effectiveTenantID,
					PropertyName: prop.Name,
					Value:        value,
					Status:       "pending",
					SubmitterID:  submitterID,
					MerchantID:   merchantID,
					InstrumentID: instrumentID,
				}
				if siteID != "" {
					propOption.SiteID = &siteID
				}
				if scopeCategoryID != "" {
					propOption.ScopeCategoryID = &scopeCategoryID
				}
				if scopeParentValue != "" {
					propOption.ScopeParentValue = &scopeParentValue
				}
				if err := db.Create(&propOption).Error; err != nil {
					return fmt.Errorf("failed to create property_option for '%s=%s': %w", propName, value, err)
				}
			} else if err != nil {
				return fmt.Errorf("failed to query property_option: %w", err)
			} else if propOption.Alias != nil {
				// Auto-resolve alias: if this option has an alias, use the target option's value
				var aliasOption models.PropertyOption
				if err := database.GetDB().Where("id = ?", *propOption.Alias).First(&aliasOption).Error; err == nil {
					value = aliasOption.Value
				}
			}

			// 5. Create instrument_property association
			instProp := models.InstrumentProperty{
				ID:           uuid.New().String(),
				TenantID:     tenantID,
				InstrumentID: instrumentID,
				PropertyName: prop.Name,
				Value:        value,
			}
			if err := db.Create(&instProp).Error; err != nil {
				return fmt.Errorf("failed to create instrument_property for '%s=%s': %w", propName, value, err)
			}
		}
	}
	return nil
}

// Helper function to convert interface{} to []string
func toStringSlice(raw interface{}) ([]string, bool) {
	switch v := raw.(type) {
	case string:
		return []string{v}, true
	case []interface{}:
		result := make([]string, 0, len(v))
		for _, item := range v {
			if s, ok := item.(string); ok {
				result = append(result, s)
			}
		}
		return result, true
	case []string:
		return v, true
	default:
		return nil, false
	}
}

func GetInstrumentPricing(c *gin.Context) {
	instrumentID := c.Param("id")

	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "instrument id is required",
		})
		return
	}

	pricing := pricingService.GetInstrumentPricing(instrumentID)

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": pricing,
	})
}

func CreateInstrument(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	orgID := middleware.GetOrgID(ctx)
	userID := middleware.GetUserID(ctx)

	log.Printf("[DEBUG CreateInstrument] tenantID=%s, orgID=%s, userID=%s", tenantID, orgID, userID)

	if tenantID == "" {
		log.Printf("[DEBUG CreateInstrument] WARNING: tenantID is empty, orgID=%s", orgID)
		if orgID != "" {
			tenantID = orgID
			log.Printf("[DEBUG CreateInstrument] Using orgID as tenantID: %s", tenantID)
		} else {
			c.JSON(http.StatusUnauthorized, gin.H{
				"code":    40100,
				"message": "missing tenant_id in context",
			})
			return
		}
	}

	var req CreateInstrumentRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		log.Printf("[DEBUG] CreateInstrument - BindJSON error: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.MessageScoped("instrument", err),
		})
		return
	}
	if !middleware.IsInventoryManager(ctx) && instrumentPriceFieldsPresent(req.Pricing, req.BaseDailyRate, req.TotalPrice, req.Deposit, req.DepositReduced, req.DepositReducedEnabled) {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40300,
			"message": "无权设置乐器价格字段",
		})
		return
	}

	// Validate level_id is provided (level string is deprecated)
	if req.LevelID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "level_id is required",
		})
		return
	}

	log.Printf("[DEBUG] CreateInstrument - Parsed: SN='%s', Level='%s', LevelID='%s', CategoryID='%s', SiteID='%s', Properties=%v",
		req.SN, req.Level, req.LevelID, req.CategoryID, req.SiteID, req.Properties)

	log.Printf("[DEBUG CreateInstrument] Creating instrument: sn=%s", req.SN)

	// Get category_name from database
	var categoryName string
	if req.CategoryID != "" {
		var cat struct {
			Name string `json:"name"`
		}
		if err := db.Table("categories").Where("id = ?", req.CategoryID).Select("name").First(&cat).Error; err == nil {
			categoryName = cat.Name
		}
	}

	// Map level to level_name and level_id
	levelName := ""
	var levelID *uuid.UUID

	// Use LevelID directly if provided
	if req.LevelID != "" {
		if parsedID, err := uuid.Parse(req.LevelID); err == nil {
			levelID = &parsedID
			// Get level_name from instrument_levels table
			var level models.InstrumentLevel
			if err := db.Where("id = ?", levelID).First(&level).Error; err == nil {
				levelName = level.Caption
			}
		}
	} else if req.Level != "" {
		// Legacy: map level string to level_id
		var level models.InstrumentLevel
		// Try to find by code or caption
		if err := db.Where("code = ? OR caption = ?", req.Level, req.Level).First(&level).Error; err == nil {
			levelID = &level.ID
			levelName = level.Caption
		} else {
			// Fallback to old mapping for backward compatibility
			switch req.Level {
			case "beginner":
				levelName = "入门级"
			case "intermediate":
				levelName = "中级"
			case "advanced":
				levelName = "高级"
			case "professional":
				levelName = "专业级"
			}
			log.Printf("[DEBUG] Level '%s' not found in instrument_levels, using legacy mapping: %s", req.Level, levelName)
		}
	}

	// Check SN uniqueness within tenant
	if req.SN != "" {
		var snCount int64
		if err := db.Model(&models.Instrument{}).Where("sn = ? AND tenant_id = ?", req.SN, tenantID).Count(&snCount).Error; err == nil && snCount > 0 {
			c.JSON(http.StatusConflict, gin.H{"code": 40901, "message": "识别码已存在"})
			return
		}
	}

	instrument := models.Instrument{
		TenantID:     tenantID,
		SN:           req.SN,
		LevelName:    levelName,
		LevelID:      levelID,
		CategoryName: categoryName,
		Description:  req.Description,
		StockStatus:  "available",
	}
	if req.CategoryID != "" {
		instrument.CategoryID = &req.CategoryID
	}

	// Handle SiteID
	if req.SiteID != "" {
		if siteUUID, err := uuid.Parse(req.SiteID); err == nil {
			instrument.SiteID = &siteUUID
		}
	}

	// Resolve OrgID from site's IAM org (matches ApplyOrgScope filtering in GetInstruments)
	if req.SiteID != "" {
		var site models.Site
		if err := db.Where("id = ?", req.SiteID).First(&site).Error; err == nil && site.OrgID != "" {
			instrument.OrgID = &site.OrgID
		}
	}
	if instrument.OrgID == nil && orgID != "" {
		instrument.OrgID = &orgID
	}

	// Handle Images field
	if req.Images != nil && len(req.Images) > 0 {
		imagesJSON, err := json.Marshal(req.Images)
		if err != nil {
			log.Printf("[ERROR] Failed to marshal images: %v", err)
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40003,
				"message": "invalid images format: " + err.Error(),
			})
			return
		}
		instrument.Images = string(imagesJSON)
	} else {
		instrument.Images = "[]"
	}

	// Handle Specifications field
	if req.Specifications != nil && len(req.Specifications) > 0 {
		specsJSON, err := json.Marshal(req.Specifications)
		if err != nil {
			log.Printf("[ERROR] Failed to marshal specifications: %v", err)
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40004,
				"message": "invalid specifications format: " + err.Error(),
			})
			return
		}
		instrument.Specifications = string(specsJSON)
	} else if req.Properties != nil && len(req.Properties) > 0 {
		// Also accept properties from frontend and convert to specifications JSON
		propsJSON, err := json.Marshal(req.Properties)
		if err != nil {
			log.Printf("[ERROR] Failed to marshal properties: %v", err)
		} else {
			instrument.Specifications = string(propsJSON)
		}
	} else {
		instrument.Specifications = "[]"
	}

	// Handle Pricing field
	if req.Pricing != nil {
		pricingJSON, err := json.Marshal(req.Pricing)
		if err != nil {
			log.Printf("[ERROR] Failed to marshal pricing: %v", err)
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40005,
				"message": "invalid pricing format: " + err.Error(),
			})
			return
		}
		instrument.Pricing = string(pricingJSON)
	} else {
		instrument.Pricing = "{}"
	}
	if req.Deposit != nil {
		instrument.Pricing = mergePricingDeposit(instrument.Pricing, *req.Deposit)
	}

	if req.BaseDailyRate != nil && *req.BaseDailyRate > 0 {
		instrument.BaseDailyRate = models.ToCentsPtr(req.BaseDailyRate)
	}
	if req.TotalPrice != nil && *req.TotalPrice > 0 {
		instrument.TotalPrice = models.ToCentsPtr(req.TotalPrice)
	}

	// Handle Video field
	if req.Deposit != nil {
		instrument.Deposit = models.ToCentsPtr(req.Deposit)
	}
	if req.DepositReducedEnabled != nil && *req.DepositReducedEnabled {
		if req.DepositReduced == nil || *req.DepositReduced < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced must be >= 0 when enabled"})
			return
		}
		instrument.DepositReduced = models.ToCentsPtr(req.DepositReduced)
	} else if req.DepositReducedEnabled != nil {
		instrument.DepositReduced = nil
	} else if req.DepositReduced != nil {
		if *req.DepositReduced < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced must be >= 0"})
			return
		}
		instrument.DepositReduced = models.ToCentsPtr(req.DepositReduced)
	}
	if instrument.Deposit != nil && instrument.DepositReduced != nil && *instrument.DepositReduced > *instrument.Deposit {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced cannot exceed deposit"})
		return
	}

	instrument.Video = req.Video
	instrument.Poster = req.Poster

	log.Printf("[DEBUG CreateInstrument] Before DB Create: tenantID=%s", instrument.TenantID)

	if err := db.Create(&instrument).Error; err != nil {
		log.Printf("[ERROR CreateInstrument] DB Error: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to create instrument: " + err.Error(),
		})
		return
	}

	log.Printf("[DEBUG CreateInstrument] Success: instrument.ID=%s", instrument.ID)

	// Process properties if provided
	if req.Properties != nil && len(req.Properties) > 0 {
		if err := processProperties(db, instrument.ID, tenantID, userID, req.Properties); err != nil {
			log.Printf("[ERROR] Failed to process properties: %v", err)
			// Don't fail the request if properties processing fails
			// The instrument was already created successfully
		}
	}

	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": gin.H{
			"id": instrument.ID,
			"sn": instrument.SN,
		},
	})
}

// write-scope sentinel outcomes for by-ID instrument writes (#3241).
const (
	writeScopeOK = iota
	writeScopeNotFound
	writeScopeForbidden
)

// loadInstrumentForWrite is the single by-ID authorization gate for
// `PUT/DELETE /api/instruments/:id` and `DELETE /api/instruments/batch` (#3241).
//
// It reuses the list visibility predicate (resolveInstrumentScope) so the write
// path cannot drift from the read path:
//   - the row is loaded with `id + tenant_id` AND the operator's visible set;
//   - a miss inside the tenant (row exists, operator cannot see it) is 403;
//   - a miss outside the tenant stays 404 so other tenants' existence never leaks.
//
// A staff identity whose scope cannot be resolved (Deny) fails closed without an
// existence probe.
func loadInstrumentForWrite(db *gorm.DB, ctx context.Context, tenantID, id string) (*models.Instrument, int) {
	if tenantID == "" || id == "" {
		return nil, writeScopeNotFound
	}

	scope := resolveInstrumentScope(db, ctx)
	if scope.Deny {
		// A staff identity whose visible set cannot be resolved must not write:
		// the read path's fail-open behaviour would otherwise let an anomaly
		// token through (#3241 D4/R5).
		return nil, writeScopeForbidden
	}

	var instrument models.Instrument
	query := db.Where("id = ? AND tenant_id = ?", id, tenantID)
	if err := scope.apply(query).First(&instrument).Error; err == nil {
		return &instrument, writeScopeOK
	}

	// Existence is probed inside the tenant only: a same-tenant row the operator
	// cannot see is a permission failure, anything else stays "not found".
	var exists int64
	if err := db.Model(&models.Instrument{}).Where("id = ? AND tenant_id = ?", id, tenantID).Count(&exists).Error; err == nil && exists > 0 {
		return nil, writeScopeForbidden
	}
	return nil, writeScopeNotFound
}

// PUT /api/instruments/:id - Update instrument
func UpdateInstrument(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)

	instrumentID := c.Param("id")
	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "instrument id is required",
		})
		return
	}

	loaded, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, instrumentID)
	switch scopeStatus {
	case writeScopeNotFound:
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40401,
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

	oldInstrument := instrument

	var req UpdateInstrumentRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		log.Printf("[DEBUG] UpdateInstrument - BindJSON error: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.MessageScoped("instrument", err),
		})
		return
	}
	if !middleware.IsInventoryManager(ctx) && instrumentPriceFieldsPresent(req.Pricing, req.BaseDailyRate, req.TotalPrice, req.Deposit, req.DepositReduced, req.DepositReducedEnabled) {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40300,
			"message": "无权设置乐器价格字段",
		})
		return
	}

	if req.CategoryID != nil {
		instrument.CategoryID = req.CategoryID
	}
	if req.Description != nil {
		instrument.Description = *req.Description
	}
	if req.Video != nil {
		instrument.Video = *req.Video
	}
	if req.Poster != nil {
		instrument.Poster = *req.Poster
	}
	if req.Deposit != nil {
		instrument.Deposit = models.ToCentsPtr(req.Deposit)
	}
	if req.DepositReducedEnabled != nil && *req.DepositReducedEnabled {
		if req.DepositReduced == nil || *req.DepositReduced < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced must be >= 0 when enabled"})
			return
		}
		instrument.DepositReduced = models.ToCentsPtr(req.DepositReduced)
	} else if req.DepositReducedEnabled != nil {
		instrument.DepositReduced = nil
	} else if req.DepositReduced != nil {
		if *req.DepositReduced < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced must be >= 0"})
			return
		}
		instrument.DepositReduced = models.ToCentsPtr(req.DepositReduced)
	}
	if instrument.Deposit != nil && instrument.DepositReduced != nil && *instrument.DepositReduced > *instrument.Deposit {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced cannot exceed deposit"})
		return
	}
	log.Printf("[DEBUG] req.CategoryID = '%v', req.Level = '%v'", req.CategoryID, req.Level)

	if req.SiteID != nil {
		if siteUUID, err := uuid.Parse(*req.SiteID); err == nil {
			instrument.SiteID = &siteUUID
			// #3246 D8: keep org_id aligned with the target site's org so the
			// org-level visibility predicate does not drift after a move.
			var site models.Site
			if err := db.Where("id = ?", siteUUID).First(&site).Error; err == nil && site.OrgID != "" {
				instrument.OrgID = &site.OrgID
			} else if operatorOrg := middleware.GetOrgID(ctx); operatorOrg != "" {
				instrument.OrgID = &operatorOrg
			}
		}
	}

	if req.Status != nil {
		instrument.StockStatus = *req.Status
	}

	if req.CategoryID != nil && *req.CategoryID != "" {
		if _, err := uuid.Parse(*req.CategoryID); err == nil {
			var cat struct {
				Name string `json:"name"`
			}
			if err := db.Table("categories").Where("id = ?", *req.CategoryID).Select("name").First(&cat).Error; err == nil {
				instrument.CategoryName = cat.Name
			}
		} else {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "invalid category_id format: must be a valid UUID",
			})
			return
		}
	}

	if req.LevelID != nil && *req.LevelID != "" {
		if parsedID, err := uuid.Parse(*req.LevelID); err == nil {
			instrument.LevelID = &parsedID
			var level models.InstrumentLevel
			if err := db.Where("id = ?", instrument.LevelID).First(&level).Error; err == nil {
				instrument.LevelName = level.Caption
			}
		}
	} else if req.Level != nil && *req.Level != "" {
		var level models.InstrumentLevel
		if err := db.Where("code = ? OR caption = ?", *req.Level, *req.Level).First(&level).Error; err == nil {
			instrument.LevelID = &level.ID
			instrument.LevelName = level.Caption
		} else {
			// Fallback to old mapping for backward compatibility
			switch *req.Level {
			case "beginner":
				instrument.LevelName = "入门级"
			case "intermediate":
				instrument.LevelName = "中级"
			case "advanced":
				instrument.LevelName = "高级"
			case "professional":
				instrument.LevelName = "专业级"
			}
			log.Printf("[DEBUG] Level '%s' not found in instrument_levels, using legacy mapping: %s", *req.Level, instrument.LevelName)
		}
	}

	if req.Images != nil {
		imagesJSON, err := json.Marshal(req.Images)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40003,
				"message": "invalid images format: " + err.Error(),
			})
			return
		}
		instrument.Images = string(imagesJSON)
	}

	if req.Specifications != nil && len(req.Specifications) > 0 {
		specsJSON, err := json.Marshal(req.Specifications)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40004,
				"message": "invalid specifications format: " + err.Error(),
			})
			return
		}
		instrument.Specifications = string(specsJSON)
	}

	if req.Pricing != nil {
		pricingJSON, err := json.Marshal(req.Pricing)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40005,
				"message": "invalid pricing format: " + err.Error(),
			})
			return
		}
		instrument.Pricing = string(pricingJSON)
	}

	// Step 2: 构建 updates map
	updates := map[string]interface{}{}

	if req.Description != nil {
		updates["description"] = *req.Description
	}

	if req.Video != nil {
		updates["video"] = *req.Video
	}

	if req.Poster != nil {
		updates["poster"] = *req.Poster
	}

	if req.Deposit != nil {
		// #1987: request is yuan, stored as cents — mirror Create handler.
		updates["deposit"] = models.ToCentsPtr(req.Deposit)
		// 紧急修改：同步 pricing.deposit，保证显式 0 在读路径可判定。
		updates["pricing"] = mergePricingDeposit(instrument.Pricing, *req.Deposit)
	}
	if req.DepositReducedEnabled != nil {
		if *req.DepositReducedEnabled {
			if req.DepositReduced == nil || *req.DepositReduced < 0 {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced must be >= 0 when enabled"})
				return
			}
			updates["deposit_reduced"] = models.ToCentsPtr(req.DepositReduced)
		} else {
			updates["deposit_reduced"] = nil
		}
	} else if req.DepositReduced != nil {
		if *req.DepositReduced < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "deposit_reduced must be >= 0"})
			return
		}
		updates["deposit_reduced"] = models.ToCentsPtr(req.DepositReduced)
	}

	if req.CategoryID != nil && *req.CategoryID != "" {
		if _, err := uuid.Parse(*req.CategoryID); err == nil {
			updates["category_id"] = *req.CategoryID
			var cat struct {
				Name string `json:"name"`
			}
			if err := db.Table("categories").Where("id = ?", *req.CategoryID).Select("name").First(&cat).Error; err == nil {
				updates["category_name"] = cat.Name
			}
		}
	}

	if req.LevelID != nil && *req.LevelID != "" {
		if parsedID, err := uuid.Parse(*req.LevelID); err == nil {
			updates["level_id"] = parsedID
			var level models.InstrumentLevel
			if err := db.Where("id = ?", parsedID).First(&level).Error; err == nil {
				updates["level_name"] = level.Caption
			}
		}
	}

	if req.SiteID != nil && *req.SiteID != "" {
		if siteUUID, err := uuid.Parse(*req.SiteID); err == nil {
			updates["site_id"] = siteUUID
			if instrument.OrgID != nil {
				updates["org_id"] = *instrument.OrgID
			}
		}
	}

	if req.Status != nil {
		updates["stock_status"] = *req.Status
	}

	if req.Images != nil && len(req.Images) > 0 {
		imagesJSON, _ := json.Marshal(req.Images)
		updates["images"] = string(imagesJSON)
	}

	// Specifications - 非空数组才更新
	if req.Specifications != nil && len(req.Specifications) > 0 {
		specsJSON, _ := json.Marshal(req.Specifications)
		updates["specifications"] = string(specsJSON)
	}

	// Pricing - 非空才更新
	if req.Pricing != nil {
		pricingJSON, _ := json.Marshal(req.Pricing)
		updates["pricing"] = string(pricingJSON)
	}
	if req.BaseDailyRate != nil && *req.BaseDailyRate > 0 {
		// #1987: request is yuan, stored as cents — mirror Create handler.
		updates["base_daily_rate"] = models.ToCentsPtr(req.BaseDailyRate)
	}
	if req.TotalPrice != nil && *req.TotalPrice > 0 {
		// #1987: request is yuan, stored as cents — mirror Create handler.
		updates["total_price"] = models.ToCentsPtr(req.TotalPrice)
	}

	// #3198：写入权威位置即删除 pricing_overrides 的同名键（api.md §5.6.2 同口径）。
	// 读路径 override 优先（services.CalculatePricing）：同名键保留时本端点返回 200
	// 且 pricing 已改，但生效值仍是旧 override（#3193 同族缺陷）。
	written := map[string]struct{}{}
	if req.Pricing != nil {
		for key := range req.Pricing {
			written[key] = struct{}{}
		}
	}
	if req.Deposit != nil {
		written["deposit"] = struct{}{}
	}
	if req.BaseDailyRate != nil && *req.BaseDailyRate > 0 {
		written["daily_rent"] = struct{}{}
	}
	if len(written) > 0 {
		keys := make([]string, 0, len(written))
		for key := range written {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		current := strings.TrimSpace(instrument.PricingOverrides)
		if current != "" && current != "null" && current != "{}" {
			merged, err := mergePricingOverrides(instrument.PricingOverrides, nil, keys)
			if err != nil {
				// 原始解析错误只进日志：用户可见文案保持中文前缀（不把驱动原文直出，
				// scripts/scan-ascii-messages.sh 表达式闸口径），也不静默跳过清理。
				log.Printf("[InstrumentUpdate] merge pricing_overrides %s failed: %v", instrument.ID, err)
				c.JSON(http.StatusInternalServerError, gin.H{
					"code":    50000,
					"message": "pricing_overrides 内容损坏，无法清理同名键（拒绝静默覆盖）",
				})
				return
			}
			updates["pricing_overrides"] = merged
		}
	}

	// Step 3: 确保 tenant_id 不为空
	if instrument.TenantID == "" {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50001,
			"message": "instrument is missing tenant_id",
		})
		return
	}

	// Build field-level diff for audit log
	diffFields := map[string]interface{}{}
	for key, newVal := range updates {
		oldVal := map[string]interface{}{}
		switch key {
		case "description":
			oldVal["old"] = oldInstrument.Description
		case "video":
			oldVal["old"] = oldInstrument.Video
		case "poster":
			oldVal["old"] = oldInstrument.Poster
		case "category_id":
			oldVal["old"] = oldInstrument.CategoryID
		case "level_id":
			oldVal["old"] = oldInstrument.LevelID
		case "base_daily_rate":
			oldVal["old"] = oldInstrument.BaseDailyRate
		default:
			continue
		}
		oldVal["new"] = newVal
		diffFields[key] = oldVal
	}
	if len(diffFields) > 0 {
		diffJSON, _ := json.Marshal(diffFields)
		log.Printf("[InstrumentUpdate] diff: %s", string(diffJSON))
	}

	// 只有当有字段需要更新时才执行更新
	if len(updates) > 0 {
		if err := db.Model(&instrument).Where("id = ? AND tenant_id = ?", instrument.ID, instrument.TenantID).Updates(updates).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "failed to update instrument: " + err.Error(),
			})
			return
		}
	}

	// Process properties if provided (delete existing and recreate)
	if req.Properties != nil && len(req.Properties) > 0 {
		// Delete existing properties for this instrument
		db.Where("instrument_id = ?", instrument.ID).Delete(&models.InstrumentProperty{})

		// Create new property associations
		if err := processProperties(db, instrument.ID, tenantID, userID, req.Properties); err != nil {
			log.Printf("[ERROR] Failed to process properties: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to save properties: " + err.Error()})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"id": instrument.ID,
			"sn": instrument.SN,
		},
	})
}

// isValidInstrumentStockStatus reports whether status is one of the stock statuses
// writable through the status endpoints (#2519: single and batch share one set).
func isValidInstrumentStockStatus(status string) bool {
	switch status {
	case models.StockStatusAvailable,
		models.StockStatusRented,
		models.StockStatusMaintenance,
		models.StockStatusArchived,
		models.StockStatusLost:
		return true
	default:
		return false
	}
}

// maxBatchStatusIDs bounds one batch status request (#2519).
const maxBatchStatusIDs = 500

// BatchUpdateInstrumentStatus sets stock_status for many instruments at once.
// PUT /api/instruments/batch/status
//
// #2519（Owner 1A）：替代前端已调用但后端缺失的 `/instruments/batch/status`（此前恒
// 404）。逐条处理，单条不存在/跨租户/非法状态进 failed[]（机器可读 reason），
// 成功计数 updated；绝不静默丢弃（D3）。
func BatchUpdateInstrumentStatus(c *gin.Context) {
	var req struct {
		IDs    []string `json:"ids" binding:"required"`
		Status string   `json:"status" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		log.Printf("[DEBUG] BatchUpdateInstrumentStatus - BindJSON error: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}
	if len(req.IDs) == 0 || len(req.IDs) > maxBatchStatusIDs {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "ids must contain 1-500 entries",
		})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	updated := 0
	failed := make([]gin.H, 0)
	seen := make(map[string]struct{}, len(req.IDs))

	for _, id := range req.IDs {
		if strings.TrimSpace(id) == "" {
			failed = append(failed, gin.H{"id": id, "reason": "invalid_id"})
			continue
		}
		if _, dup := seen[id]; dup {
			// 同一 id 重复提交只处理一次，其余条目显式进 failed[]（不静默丢弃）。
			failed = append(failed, gin.H{"id": id, "reason": "duplicate_id"})
			continue
		}
		seen[id] = struct{}{}
		if !isValidInstrumentStockStatus(req.Status) {
			failed = append(failed, gin.H{"id": id, "reason": "invalid_status"})
			continue
		}
		// #3246 D3: same predicate as the by-ID write sentinel; invisible rows
		// fail explicitly in failed[] without touching the database.
		_, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, id)
		switch scopeStatus {
		case writeScopeForbidden:
			failed = append(failed, gin.H{"id": id, "reason": "access denied"})
			continue
		case writeScopeNotFound:
			failed = append(failed, gin.H{"id": id, "reason": "not_found_or_forbidden"})
			continue
		}
		result := db.Model(&models.Instrument{}).
			Where("id = ? AND tenant_id = ?", id, tenantID).
			Update("stock_status", req.Status)
		if result.Error != nil {
			log.Printf("[BatchUpdateInstrumentStatus] update %s failed: %v", id, result.Error)
			failed = append(failed, gin.H{"id": id, "reason": "update_failed"})
			continue
		}
		if result.RowsAffected == 0 {
			// 不存在与跨租户同码，避免泄漏其它租户的存在性。
			failed = append(failed, gin.H{"id": id, "reason": "not_found_or_forbidden"})
			continue
		}
		updated++
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"updated": updated,
			"failed":  failed,
		},
	})
}

// PUT /api/instruments/:id/status - Update instrument stock status
func UpdateInstrumentStatus(c *gin.Context) {
	instrumentID := c.Param("id")

	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "instrument id is required",
		})
		return
	}

	var req struct {
		StockStatus string `json:"stock_status" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// Validate stock_status value (#2519: shared with the batch endpoint).
	if !isValidInstrumentStockStatus(req.StockStatus) {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "invalid stock_status. Valid values: available, reserved, shipping, rented, returning, maintenance, archived",
		})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	// #3246 D2/D18: sentinel after request validation, before the write.
	_, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, instrumentID)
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

	// Update the instrument
	result := db.Model(&models.Instrument{}).
		Where("id = ? AND tenant_id = ?", instrumentID, tenantID).
		Update("stock_status", req.StockStatus)

	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to update instrument status: " + result.Error.Error(),
		})
		return
	}

	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "instrument not found",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"id":           instrumentID,
			"stock_status": req.StockStatus,
		},
	})
}

// GET /api/instruments/check - Check if SN exists
func CheckInstrumentSN(c *gin.Context) {
	sn := c.Query("sn")
	if sn == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "sn parameter is required",
		})
		return
	}

	tenantID := middleware.GetTenantID(c.Request.Context())
	db := database.GetDB().WithContext(c.Request.Context())

	var instrument models.Instrument
	err := db.Where("sn = ? AND tenant_id = ?", sn, tenantID).First(&instrument).Error

	if err == gorm.ErrRecordNotFound {
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"exists": false,
			},
		})
		return
	}

	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to check SN: " + err.Error(),
		})
		return
	}

	var siteName, categoryName string
	if instrument.SiteID != nil {
		var site models.Site
		if err := db.First(&site, "id = ?", instrument.SiteID).Error; err == nil {
			siteName = site.Name
		}
	}
	if instrument.CategoryName != "" {
		categoryName = instrument.CategoryName
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"exists": true,
			"info": gin.H{
				"id":            instrument.ID,
				"sn":            instrument.SN,
				"site":          siteName,
				"site_id":       instrument.SiteID,
				"category":      categoryName,
				"category_id":   instrument.CategoryID,
				"category_name": instrument.CategoryName,
				"stock_status":  instrument.StockStatus,
			},
		},
	})
}

// GET /api/instruments/levels - Get instrument levels list
func GetInstrumentLevels(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var levels []models.InstrumentLevel
	if err := db.Order("sort_order").Find(&levels).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to get instrument levels",
		})
		return
	}

	// Auto-populate default levels if table is empty
	// This ensures the API always returns data even if migration hasn't run
	if len(levels) == 0 {
		fmt.Println("[DEBUG] Instrument levels table is empty, populating default levels")
		defaultLevels := []models.InstrumentLevel{
			{Caption: "入门", Code: "entry", SortOrder: 1},
			{Caption: "专业", Code: "professional", SortOrder: 2},
			{Caption: "大师", Code: "master", SortOrder: 3},
		}

		for _, level := range defaultLevels {
			// Check if already exists before creating
			var existing models.InstrumentLevel
			if err := db.Where("caption = ? OR code = ?", level.Caption, level.Code).First(&existing).Error; err == nil {
				fmt.Printf("[DEBUG] Level already exists: %s (%s), skipping\n", level.Caption, level.Code)
				levels = append(levels, existing)
				continue
			}
			if err := db.Create(&level).Error; err != nil {
				fmt.Printf("[WARN] Failed to create instrument level %s: %v\n", level.Caption, err)
				continue
			}
			levels = append(levels, level)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": levels,
	})
}

// deleteInstrumentWithChecks validates deletion eligibility and performs delete.
// Returns a machine-readable reason code if deletion is blocked, empty string on success.
// Used by both single and batch delete to avoid logic duplication (#1798).
// #3241: the load is gated by loadInstrumentForWrite so a site/merchant operator
// can only delete instruments inside their visible set ("access denied").
func deleteInstrumentWithChecks(db *gorm.DB, ctx context.Context, tenantID, instrumentID string) (reason string) {
	instrument, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, instrumentID)
	switch scopeStatus {
	case writeScopeForbidden:
		return "access denied"
	case writeScopeNotFound:
		return "instrument not found"
	}

	if instrument.StockStatus == models.StockStatusRented {
		return "instrument in use"
	}

	var orderCount int64
	db.Model(&models.Order{}).Where("instrument_id = ?", instrumentID).Count(&orderCount)
	if orderCount > 0 {
		return "instrument has linked orders"
	}

	if err := db.Delete(instrument).Error; err != nil {
		return "delete instrument failed"
	}
	return ""
}

// DeleteInstrument handles DELETE /api/instruments/:id
func DeleteInstrument(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	instrumentID := c.Param("id")

	reason := deleteInstrumentWithChecks(db, ctx, tenantID, instrumentID)
	if reason != "" {
		switch reason {
		case "access denied":
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权操作该乐器：超出当前账号的数据范围"})
		case "instrument not found":
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": reason})
		case "instrument in use":
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": reason})
		case "instrument has linked orders":
			c.JSON(http.StatusConflict, gin.H{"code": 40901, "message": reason})
		default:
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": reason})
		}
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "乐器已删除"})
}

// BatchDeleteInstruments handles DELETE /api/instruments/batch (#1798).
// Partial-success semantics: each id is processed independently.
func BatchDeleteInstruments(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	var req struct {
		IDs []string `json:"ids" binding:"required,dive,required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if len(req.IDs) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "ids must not be empty"})
		return
	}

	var deleted []string
	var failed []map[string]string
	for _, id := range req.IDs {
		reason := deleteInstrumentWithChecks(db, ctx, tenantID, id)
		if reason == "" {
			deleted = append(deleted, id)
		} else {
			failed = append(failed, map[string]string{"id": id, "reason": reason})
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"deleted": deleted,
		"failed":  failed,
	})
}

// SortInstrument handles PUT /instruments/:id/sort (#1797 / #2241).
//
// 排序语义（#2241 方案 A）：**分类内排序**，与列表默认顺序
// (category_id, sort_order ASC, created_at DESC, id ASC) 对齐。
// 移动 = 在同分类组内把当前记录与相邻记录换位，然后按新顺序把整组
// sort_order 重排为 1..N——消除旧实现 0 → 1/2 的值域跳变（导致记录在
// 全局列表中被甩到末尾 = “乱跳转”）。
//
// 范围：与乐器列表同口径（tenant + applyInstrumentListScope），顶层管理员
// （tid 为空）在可见范围内同样可排序，不再 40400。
// 边界：组内首/末返回 40002 + 英文机器可读 message（already first / already last），
// 前端映射为 warning「已在最前/已在最后」。
func SortInstrument(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	instrumentID := c.Param("id")

	var req struct {
		Direction string `json:"direction" binding:"required,oneof=up down"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		log.Printf("[DEBUG] SortInstrument - BindJSON error: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	tx := db.Begin()

	// 目标记录：与列表同口径的可见范围（顶层管理员 tid 为空时不加 tenant 过滤）。
	findQuery := tx.Model(&models.Instrument{}).Where("id = ?", instrumentID)
	if tenantID != "" {
		findQuery = findQuery.Where("tenant_id = ?", tenantID)
	}
	findQuery = applyInstrumentListScope(tx, ctx, findQuery)

	var current models.Instrument
	if err := findQuery.First(&current).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	// 同分类组（category_id NULL 视作独立组），顺序 = 列表默认可见顺序。
	groupQuery := tx.Model(&models.Instrument{})
	if tenantID != "" {
		groupQuery = groupQuery.Where("tenant_id = ?", tenantID)
	}
	groupQuery = applyInstrumentListScope(tx, ctx, groupQuery)
	if current.CategoryID != nil {
		groupQuery = groupQuery.Where("category_id = ?", *current.CategoryID)
	} else {
		groupQuery = groupQuery.Where("category_id IS NULL")
	}

	var group []models.Instrument
	if err := groupQuery.Order("sort_order ASC, created_at DESC, id ASC").Find(&group).Error; err != nil {
		tx.Rollback()
		log.Printf("[SortInstrument] group query failed for %s: %v", instrumentID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query sort group"})
		return
	}

	idx := -1
	for i := range group {
		if group[i].ID == current.ID {
			idx = i
			break
		}
	}
	if idx < 0 {
		tx.Rollback()
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "instrument not found"})
		return
	}

	target := idx - 1
	if req.Direction == "down" {
		target = idx + 1
	}
	if target < 0 || target >= len(group) {
		tx.Rollback()
		msg := "already first"
		if req.Direction == "down" {
			msg = "already last"
		}
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
		return
	}

	// 组内换位后按新顺序重排 1..N（消除 0 值与重复序号）。
	group[idx], group[target] = group[target], group[idx]
	for i := range group {
		if err := tx.Model(&models.Instrument{}).Where("id = ?", group[i].ID).
			Update("sort_order", i+1).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update sort order"})
			return
		}
	}

	tx.Commit()
	c.JSON(http.StatusOK, gin.H{"code": 20000, "sort_order": target + 1})
}
