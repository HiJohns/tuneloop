package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net/http"
	"sort"
	"strings"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// GET /api/pricing/templates - List available pricing templates
func ListPricingTemplates(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var templates []models.PricingTemplate
	if err := db.Where("is_active = ?", true).Find(&templates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to fetch pricing templates: " + err.Error(),
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": templates,
	})
}

// GET /api/merchant/pricing-config - Get current merchant's pricing config
func GetMerchantPricingConfig(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "tenant_id not found"})
		return
	}

	// #2251：商户配置按商户 org 锚定（共享 tenant 的商户不得共用配置）
	db := merchantConfigDB(ctx)
	anchor, ok := resolveMerchantConfigAnchor(ctx)
	if !ok {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "merchant scope not found"})
		return
	}

	var config models.MerchantPricingConfig
	if err := db.Where("tenant_id = ?", anchor).First(&config).Error; err != nil {
		// Return default template config if merchant hasn't configured yet
		var defaultTemplate models.PricingTemplate
		if err := db.Where("is_system_default = ? AND is_active = ?", true, true).First(&defaultTemplate).Error; err != nil {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "no pricing template found",
			})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"template_id":       defaultTemplate.ID,
				"template_name":     defaultTemplate.Name,
				"template_code":     defaultTemplate.Code,
				"is_system_default": defaultTemplate.IsSystemDefault,
				"config":            json.RawMessage(defaultTemplate.ConfigSchema),
				"configured":        false,
			},
		})
		return
	}

	// Fetch template name
	var tmpl models.PricingTemplate
	tmplName := ""
	if err := db.Where("id = ?", config.TemplateID).First(&tmpl).Error; err == nil {
		tmplName = tmpl.Name
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"id":                config.ID,
			"template_id":       config.TemplateID,
			"template_name":     tmplName,
			"is_system_default": tmpl.IsSystemDefault,
			"config":            json.RawMessage(config.Config),
			"configured":        true,
		},
	})
}

// PUT /api/merchant/pricing-config - Update merchant pricing config
func UpdateMerchantPricingConfig(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "tenant_id not found"})
		return
	}

	var req struct {
		TemplateID string                 `json:"template_id" binding:"required"`
		Config     map[string]interface{} `json:"config" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// Verify template exists
	db := merchantConfigDB(ctx)
	anchor, ok := resolveMerchantConfigAnchor(ctx)
	if !ok {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "merchant scope not found"})
		return
	}
	var tmpl models.PricingTemplate
	if err := db.Where("id = ? AND is_active = ?", req.TemplateID, true).First(&tmpl).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "pricing template not found",
		})
		return
	}

	configJSON, err := json.Marshal(req.Config)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to marshal config: " + err.Error(),
		})
		return
	}

	userID := middleware.GetUserID(ctx)

	// #2251：读写同一锚（商户 org）
	var existing models.MerchantPricingConfig
	if err := db.Where("tenant_id = ?", anchor).First(&existing).Error; err == nil {
		// Update existing config
		if err := db.Model(&existing).Updates(map[string]interface{}{
			"template_id": req.TemplateID,
			"config":      string(configJSON),
			"updated_by":  userID,
		}).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "failed to update pricing config: " + err.Error(),
			})
			return
		}
		c.JSON(http.StatusOK, gin.H{
			"code":    20000,
			"message": "pricing config updated successfully",
		})
		return
	}

	// Create new config
	config := models.MerchantPricingConfig{
		TenantID:   anchor,
		TemplateID: req.TemplateID,
		Config:     string(configJSON),
		UpdatedBy:  userID,
	}
	if err := db.Create(&config).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to create pricing config: " + err.Error(),
		})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20100,
		"message": "pricing config created successfully",
	})
}

// mergePricingFields merges the given fields into an instrument's pricing JSONB
// while preserving unrelated keys (#2519).
func mergePricingFields(raw string, fields map[string]interface{}) string {
	pb := map[string]interface{}{}
	if raw != "" {
		_ = json.Unmarshal([]byte(raw), &pb)
	}
	for key, value := range fields {
		pb[key] = value
	}
	b, err := json.Marshal(pb)
	if err != nil {
		return raw
	}
	return string(b)
}

// mergePricingOverrides 按键合并 pricing_overrides（#3183 D2）：
// 先删除 `remove` 中的键，再写入 `set`，其余键原样保留。
//
// 三个写价接口（batch-pricing / rent-setting/batch / 单条 `PUT /api/instruments/:id`
// 的 #3198 清理）共用本函数，禁止各自实现「整体重建」（历史缺陷：未提及的键被清除，
// 例如 deposit_reduced）。单条 PUT 只用到 `remove`（本次写入权威位置的键集合），
// 语义与 §5.6.2「显式设置优先」一致。
//
// 语义：空串 = 尚未写过 override（等价空对象）；非空且不是合法 JSON 时返回 error，
// 由调用方按逐条失败上报 —— 绝不静默重建为空对象并丢数据。
func mergePricingOverrides(current string, set map[string]interface{}, remove []string) (string, error) {
	overrides := map[string]interface{}{}
	trimmed := strings.TrimSpace(current)
	if trimmed != "" && trimmed != "null" {
		if err := json.Unmarshal([]byte(trimmed), &overrides); err != nil {
			return "", err
		}
		if overrides == nil {
			overrides = map[string]interface{}{}
		}
	}
	for _, key := range remove {
		delete(overrides, key)
	}
	for key, value := range set {
		overrides[key] = value
	}
	b, err := json.Marshal(overrides)
	if err != nil {
		return "", err
	}
	return string(b), nil
}

// legacyOverrideFieldAliases 是旧客户端 `overrides` 键 → 显式字段的映射（#3183 D1）。
//
// 旧前端包（#2519 Rev.5 之前）把金额放在 `overrides` 里提交；新请求结构没有该字段时
// Gin 会静默丢弃 → 运营改价「提示成功但数值不变」。本映射把这三类键展开为对应显式
// 字段，保证旧包继续生效并留下 `WARN:LEGACY_OVERRIDES` 便于统计旧客户端占比。
// 未列出的键（如 shipping_fee）按键合并回 pricing_overrides，保留旧客户端效果。
//
// 下线条件（D2）：新版 PC 全量上线 + 连续 14 天无 `WARN:LEGACY_OVERRIDES` 日志。
// 满足后另立 Issue 删除本映射与 mergePricingOverrides 的兼容分支。
var legacyOverrideFieldAliases = map[string]string{
	"daily_rent":        "base_daily_rate",
	"overdue_daily_fee": "overdue_daily_fee",
	"deposit":           "deposit",
}

// legacyOverrideNumber 只接受 JSON 数字（#3183「损坏输入拒绝」）：
// 字符串 / 对象 / 数组一律忽略（不 panic、不写脏值），但仍计入 WARN 键名。
func legacyOverrideNumber(raw interface{}) (float64, bool) {
	switch value := raw.(type) {
	case float64:
		return value, true
	case float32:
		return float64(value), true
	case int:
		return float64(value), true
	case int64:
		return float64(value), true
	case json.Number:
		parsed, err := value.Float64()
		if err != nil {
			return 0, false
		}
		return parsed, true
	}
	return 0, false
}

// maxBatchPricingItems bounds one batch-pricing request (#2519).
const maxBatchPricingItems = 500

// batchPricingReducedMessages2711 为差额押金的请求级 400 文案（#2711 D5）。
//
// 前端 `frontend-pc/src/utils/batchPricing.js` 的三条提示必须与本组文案的**中文前缀
// 逐字一致**（`scripts/verify-2711.sh r2` 的 MSG_ALIGNED 断言），避免前后端口径分裂。
const (
	batchPricingMsgReducedRequiresAmount = "差额押金必须填写金额（deposit_reduced）"
	batchPricingMsgReducedNegative       = "差额押金不能为负数（deposit_reduced）"
	batchPricingMsgReducedExceedsDeposit = "差额押金不能大于全额押金（deposit_reduced > deposit）"
)

// PUT /api/instruments/batch-pricing - Batch set instrument pricing fields
//
// #2519 Rev.5：入参为「三个显式字段 + 逐项开关」——base_daily_rate / overdue_daily_fee /
// deposit，单位元；每项至少一个字段，否则该条进 failed[]（reason=no_fields）。
//
// #3183 D1（翻转 #2519 D11）：旧客户端把金额放在 `overrides` 里提交。为保证「写价失败在
// 任何客户端版本下都不可能静默」，`overrides` 重新被消费：
//   - `daily_rent` / `overdue_daily_fee` / `deposit` 展开为同名显式字段（显式字段优先）；
//   - `shipping_fee` 与未识别键按键合并回 `pricing_overrides`（保留旧客户端效果）；
//   - 命中兼容层时记录 `WARN:LEGACY_OVERRIDES instrument=<id> keys=<排序后的键名>`。
//
// 只传 `overrides` 且含可识别/可合并键的条目不再返回 no_fields。
//
// #2711：新增 deposit_reduced_enabled / deposit_reduced（元）。语义与单条 PUT 刻意不同
// （D2）：显式 `false` 是「不改」（单条是「清空」）；缺省同样不改。上界基准解析顺序见
// D3（请求内 deposit → 库内 instruments.deposit → 库内 NULL 判 deposit_not_configured）。
//
// 显式设置优先（D8）：写入权威位置（base_daily_rate / deposit 列 + pricing JSONB 元值）
// 的同时删除 pricing_overrides 的同名键，避免遗留 override 屏蔽设置值。单条失败必须
// 上报（D3）：`{updated, failed:[{id, reason}]}`。
func BatchSetInstrumentPricing(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	var req struct {
		Items []struct {
			ID                    string   `json:"id" binding:"required"`
			BaseDailyRate         *float64 `json:"base_daily_rate"`
			OverdueDailyFee       *float64 `json:"overdue_daily_fee"`
			Deposit               *float64 `json:"deposit"`
			DepositReducedEnabled *bool    `json:"deposit_reduced_enabled"`
			DepositReduced        *float64 `json:"deposit_reduced"`
			// #3183 D1：旧客户端兼容入参（见函数注释）。未提供时为 nil。
			Overrides *map[string]interface{} `json:"overrides"`
		} `json:"items" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}
	if len(req.Items) == 0 || len(req.Items) > maxBatchPricingItems {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": fmt.Sprintf("items must contain 1-%d entries", maxBatchPricingItems),
		})
		return
	}

	// 请求级校验（#2711 D11）：全部在写入循环之前完成并以 return 结束，因此越界请求
	// 对整批零副作用。顺序固定：`true` 缺金额 → 负值 → 越过请求内 `deposit`。
	rejectBatch := func(message string) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": message})
	}
	for _, item := range req.Items {
		if item.DepositReducedEnabled == nil || !*item.DepositReducedEnabled {
			continue
		}
		if item.DepositReduced == nil {
			rejectBatch(batchPricingMsgReducedRequiresAmount)
			return
		}
	}
	for _, item := range req.Items {
		if item.DepositReducedEnabled != nil && !*item.DepositReducedEnabled {
			continue // 显式 `false` 短路：不校验、不写入（D11）
		}
		if item.DepositReduced != nil && *item.DepositReduced < 0 {
			rejectBatch(batchPricingMsgReducedNegative)
			return
		}
	}
	for _, item := range req.Items {
		if item.DepositReducedEnabled != nil && !*item.DepositReducedEnabled {
			continue
		}
		if item.DepositReduced == nil || item.Deposit == nil {
			continue
		}
		if models.FromYuan(*item.DepositReduced) > models.FromYuan(*item.Deposit) {
			rejectBatch(batchPricingMsgReducedExceedsDeposit)
			return
		}
	}

	db := database.GetDB().WithContext(ctx)
	updatedCount := 0
	failed := make([]gin.H, 0)

	for _, item := range req.Items {
		// #3246 D3: same by-ID visibility sentinel as single writes; same-tenant
		// out-of-scope rows fail explicitly with zero writes.
		loaded, scopeStatus := loadInstrumentForWrite(db, ctx, tenantID, item.ID)
		switch scopeStatus {
		case writeScopeForbidden:
			failed = append(failed, gin.H{"id": item.ID, "reason": "access denied"})
			continue
		case writeScopeNotFound:
			failed = append(failed, gin.H{"id": item.ID, "reason": "not_found_or_forbidden"})
			continue
		}
		instrument := *loaded

		// #3183 D1 兼容层：把旧客户端的 overrides 展开为显式字段 / 残余键。
		// 显式字段优先：同一条里两者并存时用显式值，override 侧只计入 WARN 键名。
		legacyBase, legacyOverdue, legacyDeposit := (*float64)(nil), (*float64)(nil), (*float64)(nil)
		legacyResidual := map[string]interface{}{}
		legacyKeys := make([]string, 0, 4)
		if item.Overrides != nil {
			for key, raw := range *item.Overrides {
				legacyKeys = append(legacyKeys, key)
				value, ok := legacyOverrideNumber(raw)
				if !ok {
					continue // 损坏输入：忽略该键（计入 WARN），不写脏值
				}
				switch legacyOverrideFieldAliases[key] {
				case "base_daily_rate":
					legacyBase = &value
				case "overdue_daily_fee":
					legacyOverdue = &value
				case "deposit":
					legacyDeposit = &value
				default:
					// shipping_fee 及未识别键：按键合并回 pricing_overrides。
					legacyResidual[key] = value
				}
			}
			if len(legacyKeys) > 0 {
				sort.Strings(legacyKeys)
				log.Printf("WARN:LEGACY_OVERRIDES instrument=%s keys=%s", item.ID, strings.Join(legacyKeys, ","))
			}
		}

		baseDailyRate := item.BaseDailyRate
		if baseDailyRate == nil {
			baseDailyRate = legacyBase
		}
		overdueDailyFee := item.OverdueDailyFee
		if overdueDailyFee == nil {
			overdueDailyFee = legacyOverdue
		}
		deposit := item.Deposit
		if deposit == nil {
			deposit = legacyDeposit
		}

		updates := map[string]interface{}{}
		pricingFields := map[string]interface{}{}
		overrideKeys := make([]string, 0, 3)
		reason := ""

		if baseDailyRate != nil {
			if *baseDailyRate <= 0 {
				reason = "invalid_base_daily_rate"
			} else {
				updates["base_daily_rate"] = models.ToCentsPtr(baseDailyRate)
				pricingFields["daily_rent"] = *baseDailyRate
				overrideKeys = append(overrideKeys, "daily_rent")
			}
		}
		if reason == "" && overdueDailyFee != nil {
			if *overdueDailyFee <= 0 {
				reason = "invalid_overdue_daily_fee"
			} else {
				pricingFields["overdue_daily_fee"] = *overdueDailyFee
				overrideKeys = append(overrideKeys, "overdue_daily_fee")
			}
		}
		if reason == "" && deposit != nil {
			if *deposit < 0 {
				reason = "invalid_deposit"
			} else {
				// D6：列（分）+ JSONB（元）双写，与单条编辑同语义；0 是显式零押金。
				updates["deposit"] = models.ToCentsPtr(deposit)
				pricingFields["deposit"] = *deposit
				overrideKeys = append(overrideKeys, "deposit")
			}
		}
		// #2711：差额押金。显式 `false` 短路为「不改」（D2/D11），且不参与任何校验。
		if reason == "" && item.DepositReducedEnabled != nil && !*item.DepositReducedEnabled {
			// no-op：批量语义下 `false` 不写 nil（与单条 PUT 的 false=清空刻意不同）。
		} else if reason == "" && item.DepositReduced != nil {
			// D3 上界基准：请求内 deposit（已在请求级校验）→ 库内 instruments.deposit → NULL。
			base := instrument.Deposit
			if deposit != nil {
				base = models.ToCentsPtr(deposit)
			}
			switch {
			case base == nil:
				// 无法证明上界：禁止把 NULL 当 0（0 会把任何正差额判成越界）。
				reason = "deposit_not_configured"
			case models.FromYuan(*item.DepositReduced) > *base:
				reason = "invalid_deposit_reduced"
			default:
				updates["deposit_reduced"] = models.ToCentsPtr(item.DepositReduced)
			}
		}
		// 差额押金只有列字段（无 JSONB 镜像、无 override），故守卫必须同时看三个集合
		// （#2711 B1 + #3183 兼容层残余键）。
		if reason == "" && len(updates) == 0 && len(pricingFields) == 0 && len(legacyResidual) == 0 {
			reason = "no_fields"
		}
		if reason != "" {
			failed = append(failed, gin.H{"id": item.ID, "reason": reason})
			continue
		}

		// #2711 B3：reduced-only 的条目不再产生空 pricing 重写。
		if len(pricingFields) > 0 {
			updates["pricing"] = mergePricingFields(instrument.Pricing, pricingFields)
		}
		if len(overrideKeys) > 0 || len(legacyResidual) > 0 {
			// #3183 D2：按键合并（删除显式字段同名键 + 写入残余键），不再整体重建。
			merged, err := mergePricingOverrides(instrument.PricingOverrides, legacyResidual, overrideKeys)
			if err != nil {
				log.Printf("[BatchSetPricing] merge pricing_overrides %s failed: %v", item.ID, err)
				failed = append(failed, gin.H{"id": item.ID, "reason": "update_failed"})
				continue
			}
			updates["pricing_overrides"] = merged
		}

		result := db.Model(&models.Instrument{}).
			Where("id = ? AND tenant_id = ?", item.ID, tenantID).
			Updates(updates)
		if result.Error != nil {
			log.Printf("[BatchSetPricing] Failed to update instrument %s: %v", item.ID, result.Error)
			failed = append(failed, gin.H{"id": item.ID, "reason": "update_failed"})
			continue
		}
		if result.RowsAffected == 0 {
			failed = append(failed, gin.H{"id": item.ID, "reason": "not_found_or_forbidden"})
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

// pricingResponseWithInstrument merges per-instrument deposit fields into the
// pricing-v2 response.
//
// #2437-urgent：instruments.deposit/deposit_reduced 只要非 nil 即为权威（0 也有效）。
// NULL 才回落到定价结果；0 表示显式零押金/零差额档。前端据此展示与下单同源。
func pricingResponseWithInstrument(result *services.InstrumentPricing, instrument *models.Instrument) map[string]interface{} {
	data := services.FormatPricingResult(result)
	if instrumentDepositExplicit(instrument) {
		data["deposit"] = int64(*instrument.Deposit)
	}
	if instrument.DepositReduced != nil {
		data["deposit_reduced"] = int64(*instrument.DepositReduced)
	} else {
		data["deposit_reduced"] = nil
	}
	return data
}

// defaultMerchantPricingConfigJSON is the built-in template used when a merchant
// has no pricing config row yet. Single source: pricing-v2 and the instrument
// list both fall back to it (#2528 D6).
const defaultMerchantPricingConfigJSON = `{"deposit_mode":"ratio","deposit_ratio":0.3,"deposit_multiplier":7,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":40}]}`

// loadMerchantPricingConfigJSON resolves the merchant pricing config for a tenant.
//
// #2528: extracted from pricing-v2 so the instrument list shares one source of
// truth for deposit/daily-rate derivation. Behaviour contract:
//   - row found      → its Config JSON
//   - ErrRecordNotFound → built-in default template, nil error
//   - other DB error    → ("", err); callers decide (pricing-v2: 500; list: log + default, D7)
func loadMerchantPricingConfigJSON(ctx context.Context, tenantID string) (string, error) {
	var config models.MerchantPricingConfig
	if err := merchantConfigDB(ctx).Where("tenant_id = ?", tenantID).First(&config).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return defaultMerchantPricingConfigJSON, nil
		}
		return "", fmt.Errorf("failed to query pricing config: %w", err)
	}
	return config.Config, nil
}

// allMerchantPricingConfigs loads every merchant pricing config in one query
// (#3181 D4): tenant_id → config JSON.
//
// The sort expression needs the per-tenant tier discount *before* the page query
// runs, so a page-local batch is not enough. The table holds one row per merchant
// (unique tenant_id), so the scan is bounded by the merchant count, not the
// instrument count. Tenants without a row are simply absent from the map and
// fall back to the built-in template at the call site.
func allMerchantPricingConfigs(ctx context.Context) (map[string]string, error) {
	var rows []models.MerchantPricingConfig
	if err := merchantConfigDB(ctx).Select("tenant_id", "config").Find(&rows).Error; err != nil {
		return nil, fmt.Errorf("failed to query pricing configs: %w", err)
	}
	out := make(map[string]string, len(rows))
	for _, row := range rows {
		out[row.TenantID] = row.Config
	}
	return out, nil
}

// pricingConfigForTenant resolves a tenant's config from a preloaded map,
// falling back to the built-in template when the merchant has no row yet
// (#2528 D6 / #3181 D2). Shared by the list join and the detail route so both
// routes derive from the exact same string.
func pricingConfigForTenant(configs map[string]string, tenantID string) string {
	if configs != nil {
		if cfg, ok := configs[tenantID]; ok && strings.TrimSpace(cfg) != "" {
			return cfg
		}
	}
	return defaultMerchantPricingConfigJSON
}

// instrumentPricingParts is the complete product of the read-time pricing chain:
// the canonical `pricing` JSON plus every derived value a customer-facing read
// route needs. It is the single implementation shared by the public routes
// (#3181) and the customer instrument routes (#3202), so no route can grow a
// second pricing formula.
type instrumentPricingParts struct {
	JSON               string // canonical pricing JSON (yuan semantics, wire type of the column)
	EffectiveBaseCents int64  // effective base daily rate in cents
	BaseDailyRate      float64
	Tiers              []services.TierPrice
	Deposit            float64
	DepositMode        string
	OverdueDailyFee    float64
	ShippingFee        float64
}

// buildInstrumentPricingParts is the single read-time pricing implementation for
// the customer-facing instrument reads (public list/detail #3181, customer
// list/detail #3202).
//
// Nothing is read from the stored instruments.pricing snapshot except the manual
// fallbacks CalculatePricing already owns (deposit / shipping_fee /
// overdue_daily_fee); the derived tiers always come from the base rate column and
// the *current* merchant config.
//
// Behaviour (fixed order, see #3202 plan U1):
//  1. rate := resolveDailyRateCents(inst) — base_daily_rate column first, then
//     pricing.daily_rent (yuan). Same function the detail page uses.
//  2. rate <= 0 → "{}" and 0: never fabricate a price from a stale snapshot.
//  3. services.CalculatePricing(ToYuan(rate), totalPrice, config, overrides, pricing)
//  4. instruments.deposit non-nil is authoritative (explicit 0 included, #2437).
//  5. canonical key set: base_daily_rate / daily_rent / tiers /
//     deposit / deposit_mode / overdue_daily_fee / shipping_fee (>0 only).
func buildInstrumentPricingParts(inst *models.Instrument, configJSON string) instrumentPricingParts {
	if inst == nil {
		return instrumentPricingParts{JSON: "{}"}
	}
	rate := resolveDailyRateCents(*inst)
	if strings.TrimSpace(configJSON) == "" {
		configJSON = defaultMerchantPricingConfigJSON
	}

	totalPrice := 0.0
	if inst.TotalPrice != nil {
		totalPrice = inst.TotalPrice.ToYuan()
	}
	// Mirror pricing-v2: the resolved rate is the base, and
	// pricing_overrides.daily_rent still takes effect inside CalculatePricing.
	// The effective base is read back from the result (not from `rate`) so an
	// instrument that only has an override is priced exactly like the sort key
	// derived by publicInstrumentEffectiveBaseYuanSQL.
	result := services.CalculatePricing(float64(rate)/100, totalPrice, configJSON, inst.PricingOverrides, inst.Pricing)
	if result.BaseDailyRate <= 0 {
		// No base rate anywhere (column / override / pricing.daily_rent) → no price.
		// Never fabricate one from the stale snapshot's tiers.
		return instrumentPricingParts{JSON: "{}"}
	}

	tiers := make([]map[string]interface{}, 0, len(result.Tiers))
	for _, tier := range result.Tiers {
		tiers = append(tiers, map[string]interface{}{
			"days_max":   tier.DaysMax,
			"daily_rate": tier.DailyRate,
		})
	}
	deposit := result.Deposit
	if instrumentDepositExplicit(inst) {
		deposit = inst.Deposit.ToYuan()
	}

	view := map[string]interface{}{
		"base_daily_rate":   result.BaseDailyRate,
		"daily_rent":        result.BaseDailyRate,
		"tiers":             tiers,
		"deposit":           deposit,
		"deposit_mode":      result.DepositMode,
		"overdue_daily_fee": result.OverdueDailyFee,
	}
	if result.ShippingFee > 0 {
		view["shipping_fee"] = result.ShippingFee
	}

	parts := instrumentPricingParts{
		EffectiveBaseCents: int64(math.Round(result.BaseDailyRate * 100)),
		BaseDailyRate:      result.BaseDailyRate,
		Tiers:              result.Tiers,
		Deposit:            deposit,
		DepositMode:        result.DepositMode,
		OverdueDailyFee:    result.OverdueDailyFee,
		ShippingFee:        result.ShippingFee,
	}

	encoded, err := json.Marshal(view)
	if err != nil {
		log.Printf("[PricingView] WARN: cannot encode pricing view instrument=%s: %v", inst.ID, err)
		return instrumentPricingParts{JSON: "{}"}
	}
	parts.JSON = string(encoded)
	return parts
}

// instrumentPricingView keeps the #3181 public-route signature; it is a thin
// wrapper over the shared parts builder so both route families emit byte-identical
// `pricing` JSON.
func instrumentPricingView(inst *models.Instrument, configJSON string) (string, int64) {
	parts := buildInstrumentPricingParts(inst, configJSON)
	return parts.JSON, parts.EffectiveBaseCents
}

// round2Money rounds a yuan amount half-up to two decimals. Same semantics as
// SQL ROUND(numeric, 2), so a Go-derived display value and the SQL sort key stay
// the same number (#2355 / #3202 D3).
func round2Money(v float64) float64 {
	return math.Round(v*100) / 100
}

// instrumentTierDailyRate returns the per-day tier rate (yuan) that applies to a
// rental of `days` days:
//   - the tier with the smallest `days_max >= days` wins;
//   - `days_max < 0` is the unbounded catch-all, used only when no bounded tier
//     covers the duration;
//   - no tier at all (config `tiers: []`) falls back to the effective base rate.
//
// #3202 D2: this replaces the hardcoded 0.9 / 0.8 ratios, so weekly/monthly rent
// derive from the same tier table the order pricing uses.
func instrumentTierDailyRate(tiers []services.TierPrice, effectiveBase float64, days int) float64 {
	best := 0.0
	bestDaysMax := 0
	found := false
	unbounded := 0.0
	hasUnbounded := false
	for _, tier := range tiers {
		if tier.DaysMax < 0 {
			if !hasUnbounded {
				unbounded = tier.DailyRate
				hasUnbounded = true
			}
			continue
		}
		if tier.DaysMax < days {
			continue
		}
		if !found || tier.DaysMax < bestDaysMax {
			best = tier.DailyRate
			bestDaysMax = tier.DaysMax
			found = true
		}
	}
	if found {
		return best
	}
	if hasUnbounded {
		return unbounded
	}
	return effectiveBase
}

// instrumentDisplayDailyRate is the "starting from" price shown on a card and
// used as the `sort=price` key: the cheapest positive tier rate, falling back to
// the effective base when the merchant config has no tiers (#3202 D1).
func instrumentDisplayDailyRate(tiers []services.TierPrice, effectiveBase float64) float64 {
	best := 0.0
	found := false
	for _, tier := range tiers {
		if tier.DailyRate <= 0 {
			continue
		}
		if !found || tier.DailyRate < best {
			best = tier.DailyRate
			found = true
		}
	}
	if !found {
		return round2Money(effectiveBase)
	}
	return round2Money(best)
}

// instrumentListPricing holds the additive price fields returned by the
// instrument list (#2528). All money values are **cents**; nil means "unknown /
// not configured" so the PC layer can render `-` instead of a fake ¥0.00.
type instrumentListPricing struct {
	ResolvedDailyRate int64  // pricing-v2 effective base daily rate; 0 = cannot resolve (pricing-v2 → 40004)
	Deposit           *int64 // nil = cannot resolve; 0 = explicit zero deposit
	DepositReduced    *int64 // nil = no reduced tier; 0 = explicit zero difference
	// #2537: overdue rent column; same chain as pricing-v2
	// (overrides → pricing JSONB → config default). nil = cannot resolve.
	OverdueDailyFee *int64
}

// instrumentListPriceFields derives the list price fields from the same helpers
// pricing-v2 uses (#2528 D6): resolveDailyRateCents → CalculatePricing →
// pricingResponseWithInstrument (which owns the explicit-deposit authority).
//
// configCache is a per-request cache keyed by tenant ID so a page costs at most
// one merchant-config query. It is never nil in callers; a nil map is tolerated.
//
// D7: a config read failure degrades to the built-in template (logged) instead of
// failing the whole list; pricing-v2 keeps its own 500 semantics.
func instrumentListPriceFields(ctx context.Context, instrument *models.Instrument, configCache map[string]string) instrumentListPricing {
	if instrument == nil {
		return instrumentListPricing{}
	}
	rate := resolveDailyRateCents(*instrument)
	if rate <= 0 {
		// No base rate → pricing-v2 answers 40004; the list reports "unknown".
		return instrumentListPricing{}
	}

	configJSON, ok := configCache[instrument.TenantID]
	if !ok {
		loaded, err := loadMerchantPricingConfigJSON(ctx, instrument.TenantID)
		if err != nil {
			log.Printf("[InstrumentList] WARN: pricing config unavailable for tenant=%s, using default template: %v",
				instrument.TenantID, err)
			loaded = defaultMerchantPricingConfigJSON
		}
		configJSON = loaded
		if configCache != nil {
			configCache[instrument.TenantID] = loaded
		}
	}

	// Mirror pricing-v2: the resolved rate becomes the model's base rate before
	// CalculatePricing, so pricing_overrides.daily_rent can still take effect.
	probe := *instrument
	rateCents := models.Cents(rate)
	probe.BaseDailyRate = &rateCents

	totalPrice := 0.0
	if probe.TotalPrice != nil {
		totalPrice = probe.TotalPrice.ToYuan()
	}
	result := services.CalculatePricing(probe.BaseDailyRate.ToYuan(), totalPrice, configJSON, probe.PricingOverrides, probe.Pricing)
	data := pricingResponseWithInstrument(result, &probe)

	out := instrumentListPricing{}
	switch v := data["base_daily_rate"].(type) {
	case float64:
		out.ResolvedDailyRate = int64(math.Round(v))
	case int64:
		out.ResolvedDailyRate = v
	}
	switch v := data["deposit"].(type) {
	case float64:
		deposit := int64(math.Round(v))
		out.Deposit = &deposit
	case int64:
		deposit := v
		out.Deposit = &deposit
	}
	switch v := data["deposit_reduced"].(type) {
	case int64:
		reduced := v
		out.DepositReduced = &reduced
	case *int64:
		if v != nil {
			reduced := *v
			out.DepositReduced = &reduced
		}
	}
	// #2537: overdue_daily_fee comes from services.FormatPricingResult (cents,
	// float64 in the map). Keep the list and pricing-v2 on one calculation chain.
	switch v := data["overdue_daily_fee"].(type) {
	case float64:
		overdue := int64(math.Round(v))
		out.OverdueDailyFee = &overdue
	case int64:
		overdue := v
		out.OverdueDailyFee = &overdue
	}
	return out
}

// GET /api/instruments/:id/pricing-v2 - Get instrument full pricing with tier calculation
func GetInstrumentPricingV2(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	instrumentID := c.Param("id")

	if instrumentID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "instrument id is required",
		})
		return
	}

	// Validate UUID
	if _, err := uuid.Parse(instrumentID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40003,
			"message": "invalid instrument id format",
		})
		return
	}

	db := database.GetDB().WithContext(ctx)

	// Fetch instrument for base price（#3246 D6：by-ID 读取走可见性哨兵）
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

	// #2047: 统一用 resolveDailyRateCents 单点解析（>0 才认定）。
	// ≤0 时回退 pricing JSONB daily_rent（元语义），语义与列表端对齐。
	rate := resolveDailyRateCents(instrument)
	if rate <= 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40004,
			"message": "instrument has no base daily rate configured",
		})
		return
	}
	rateCents := models.Cents(rate)
	instrument.BaseDailyRate = &rateCents

	// Fetch merchant pricing config（#2251：按乐器归属商户 org，而非操作者 tenant）
	// #2528 D6：与列表共用 loadMerchantPricingConfigJSON（NotFound → 内置默认模板；
	// 其它错误保持本端点既有 500 语义）。
	configJSON, err := loadMerchantPricingConfigJSON(ctx, instrument.TenantID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "failed to query pricing config",
		})
		return
	}

	totalPrice := 0.0
	if instrument.TotalPrice != nil {
		totalPrice = (*instrument.TotalPrice).ToYuan()
	}
	result := services.CalculatePricing((*instrument.BaseDailyRate).ToYuan(), totalPrice, configJSON, instrument.PricingOverrides, instrument.Pricing)
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": pricingResponseWithInstrument(result, &instrument),
	})
}

// Helper: calculate days between two dates for tier matching
func GetDailyRateForDuration(pricing *services.InstrumentPricing, days int) float64 {
	for _, tier := range pricing.Tiers {
		if tier.DaysMax == -1 || days <= tier.DaysMax {
			return tier.DailyRate
		}
	}
	if len(pricing.Tiers) > 0 {
		return pricing.Tiers[len(pricing.Tiers)-1].DailyRate
	}
	return pricing.BaseDailyRate
}

// Re-export for other handlers to use
var GetDailyRateForDurationFn = GetDailyRateForDuration

type PricingConfigResponse struct {
	TemplateID string                 `json:"template_id"`
	Config     map[string]interface{} `json:"config"`
	Configured bool                   `json:"configured"`
}
