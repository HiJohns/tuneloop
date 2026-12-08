package handlers

// #3181：公共乐器列表 / 详情读时计算定价（`pricing` 不再是存量快照）。
//
// 契约（Accepted Plan Rev 1）：
//   - 列表与详情的 `pricing` 由 `base_daily_rate` 列 + 当前商户配置实时派生，
//     两个路由逐字节相同（R1/R2）；
//   - 无 tiers 快照的乐器也走同一计算链；只有配置显式 `tiers: []` 才回退 base（R3）；
//   - 商户配置改动即时生效，且不写乐器行（R4）；
//   - 手工值（deposit 列 / pricing_overrides / pricing.shipping_fee）仍为权威（R5）；
//   - 读路径不写订单（R6）；
//   - 负例：响应不得回吐存量快照档位，无 base 不得借快照造价（R7）。
//
// 断言 token 以 `PRICING3181_TOKEN <name>=<value>` 形式 t.Logf 输出，由
// scripts/verify-3181.sh 逐项对账（缺 token 视为失败）。

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"sort"
	"strconv"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

const pricing3181TokenPrefix = "PRICING3181_TOKEN "

// pricing3181DefaultConfig 是内置默认模板的逐字副本（0/20/40%）：缺配置行的租户
// 必须落到同一份默认值，否则列表价与详情页档位表会分叉（D2）。
const pricing3181DefaultConfig = defaultMerchantPricingConfigJSON

func pricing3181Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", pricing3181TokenPrefix, name, value)
}

func pricing3181Bool(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

// pricing3181JSON 是列表 / 详情响应的最小解析结构。
type pricing3181JSON struct {
	Code int `json:"code"`
	Data struct {
		List     []map[string]interface{} `json:"list"`
		Total    int64                    `json:"total"`
		Page     int                      `json:"page"`
		PageSize int                      `json:"pageSize"`
	} `json:"data"`
}

type pricing3181DetailJSON struct {
	Code int                    `json:"code"`
	Data map[string]interface{} `json:"data"`
}

func pricing3181Router() *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/api/public/instruments", GetPublicInstruments)
	router.GET("/api/public/instruments/:id", GetPublicInstrumentByID)
	router.GET("/api/public/instruments/:id/pricing-v2", GetPublicInstrumentPricingV2)
	return router
}

// pricing3181Setup 换入一个干净的测试库并返回路由。
func pricing3181Setup(t *testing.T) (*gorm.DB, *gin.Engine) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	return db, pricing3181Router()
}

func pricing3181SeedTenant(t *testing.T, db *gorm.DB, id, name string) string {
	t.Helper()
	require.NoError(t, db.Create(&models.Tenant{ID: id, Name: name, Status: "active"}).Error)
	return id
}

// pricing3181SeedConfig 写入商户定价配置（每租户一行）。
// merchant_pricing_configs.template_id 有 FK，先幂等建一条模板行。
func pricing3181SeedConfig(t *testing.T, db *gorm.DB, tenantID, configJSON string) {
	t.Helper()
	templateID := "00000000-0000-4000-8000-0000000000ee"
	require.NoError(t, db.Clauses(clause.OnConflict{DoNothing: true}).Create(&models.PricingTemplate{
		ID: templateID, Code: "fixture-3181", Name: "fixture-3181",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantPricingConfig{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		TemplateID: templateID,
		Config:     configJSON,
		UpdatedAt:  time.Now(),
	}).Error)
}

// pricing3181Instrument 描述一行种子乐器；nil 字段表示"不设置"。
type pricing3181Instrument struct {
	ID              string
	TenantID        string
	SN              string
	BaseDailyRate   *int64
	Pricing         string
	PricingOverride string
	Deposit         *int64
	StockStatus     string
}

func pricing3181SeedInstrument(t *testing.T, db *gorm.DB, seed pricing3181Instrument) {
	t.Helper()
	created := time.Now().Add(-time.Hour)
	inst := models.Instrument{
		ID:               seed.ID,
		TenantID:         seed.TenantID,
		SN:               seed.SN,
		StockStatus:      seed.StockStatus,
		Images:           "[]",
		Pricing:          seed.Pricing,
		PricingOverrides: seed.PricingOverride,
		Specifications:   "{}",
		Properties:       "{}",
		CreatedAt:        created,
		UpdatedAt:        created,
	}
	if inst.StockStatus == "" {
		inst.StockStatus = models.StockStatusAvailable
	}
	if inst.Pricing == "" {
		inst.Pricing = "{}"
	}
	if inst.PricingOverrides == "" {
		inst.PricingOverrides = "{}"
	}
	if seed.BaseDailyRate != nil {
		cents := models.Cents(*seed.BaseDailyRate)
		inst.BaseDailyRate = &cents
	}
	if seed.Deposit != nil {
		deposit := models.Cents(*seed.Deposit)
		inst.Deposit = &deposit
	}
	require.NoError(t, db.Create(&inst).Error, "播种乐器失败：%s", seed.ID)
}

func pricing3181GetList(t *testing.T, router *gin.Engine, query string) (pricing3181JSON, []byte) {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/public/instruments?"+query, nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp pricing3181JSON
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code, w.Body.String())
	return resp, w.Body.Bytes()
}

func pricing3181GetDetail(t *testing.T, router *gin.Engine, id string) pricing3181DetailJSON {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/public/instruments/"+id, nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp pricing3181DetailJSON
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code, w.Body.String())
	return resp
}

// pricing3181Pricing 解析响应里的 `pricing` JSON 字符串（元语义）。
func pricing3181Pricing(t *testing.T, item map[string]interface{}) map[string]interface{} {
	t.Helper()
	raw, ok := item["pricing"].(string)
	require.True(t, ok, "pricing 必须是 JSON 字符串（wire type 不改造）")
	var parsed map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(raw), &parsed), raw)
	return parsed
}

func pricing3181Number(t *testing.T, value interface{}) float64 {
	t.Helper()
	switch v := value.(type) {
	case float64:
		return v
	case int:
		return float64(v)
	case json.Number:
		f, err := v.Float64()
		require.NoError(t, err)
		return f
	default:
		t.Fatalf("不是数值：%T %v", value, value)
		return 0
	}
}

// pricing3181Rates 返回 tiers[].daily_rate（元，按出现顺序）。
func pricing3181Rates(t *testing.T, pricing map[string]interface{}) []float64 {
	t.Helper()
	raw, _ := pricing["tiers"].([]interface{})
	rates := make([]float64, 0, len(raw))
	for _, entry := range raw {
		tier, ok := entry.(map[string]interface{})
		require.True(t, ok, "tier 必须是对象")
		rates = append(rates, pricing3181Number(t, tier["daily_rate"]))
	}
	return rates
}

// pricing3181CardPrice 镜像 frontend-mobile/src/utils/pricing.js::getMinTierDailyRateYuan +
// homeSort.js::getHomeDisplayPrice：最低档优先，缺档位回退 daily_rate_cents/100。
func pricing3181CardPrice(t *testing.T, item map[string]interface{}) (float64, bool) {
	t.Helper()
	pricing := pricing3181Pricing(t, item)
	rates := pricing3181Rates(t, pricing)
	best := 0.0
	found := false
	for _, rate := range rates {
		if rate <= 0 || math.IsNaN(rate) {
			continue
		}
		if !found || rate < best {
			best = rate
			found = true
		}
	}
	if found {
		return best, true
	}
	cents := pricing3181Number(t, item["daily_rate_cents"])
	if cents > 0 {
		return cents / 100, true
	}
	return 0, false
}

func pricing3181ItemByID(t *testing.T, resp pricing3181JSON, id string) map[string]interface{} {
	t.Helper()
	for _, item := range resp.Data.List {
		if got, _ := item["id"].(string); got == id {
			return item
		}
	}
	t.Fatalf("列表响应缺少乐器 %s", id)
	return nil
}

func pricing3181FormatRates(rates []float64) string {
	parts := make([]string, 0, len(rates))
	for _, rate := range rates {
		parts = append(parts, strconv.FormatFloat(rate, 'f', -1, 64))
	}
	return joinComma(parts)
}

func joinComma(parts []string) string {
	out := ""
	for i, p := range parts {
		if i > 0 {
			out += ","
		}
		out += p
	}
	return out
}

// 预生产形态常量：CB-117 快照 135/114.75/101.25；CB-71 快照 205/184.5/164。
const (
	pricing3181TenantA = "00000000-0000-4000-8000-000000003181"
	pricing3181TenantB = "00000000-0000-4000-8000-000000003182"
	pricing3181TenantC = "00000000-0000-4000-8000-000000003183"
	pricing3181CB117   = "00000000-0000-4000-8000-000000003184"
	pricing3181CB71    = "00000000-0000-4000-8000-000000003185"
)

var pricing3181CB117Snapshot = `{"base_daily_rate":135,"daily_rent":135,"tiers":[{"days_max":30,"daily_rate":135},{"days_max":150,"daily_rate":114.75},{"days_max":-1,"daily_rate":101.25}]}`

var pricing3181CB71Snapshot = `{"base_daily_rate":205,"daily_rent":205,"tiers":[{"days_max":30,"daily_rate":205},{"days_max":150,"daily_rate":184.5},{"days_max":-1,"daily_rate":164}]}`

// R1：预生产 CB-117 / CB-71 形态——列表档位按 base 2000 + 当前配置（0/20/40）重算。
func TestPublicInstrumentsPricingR1_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	pricing3181SeedTenant(t, db, pricing3181TenantA, "CB")
	// 0/20/40%：与内置默认模板同值，但显式落库，证明读的是"当前配置"。
	pricing3181SeedConfig(t, db, pricing3181TenantA, `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":40}]}`)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantA, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB71, TenantID: pricing3181TenantA, SN: "CB-71",
		BaseDailyRate: &base, Pricing: pricing3181CB71Snapshot,
	})

	resp, body := pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")

	cb117 := pricing3181ItemByID(t, resp, pricing3181CB117)
	cb117Pricing := pricing3181Pricing(t, cb117)
	cb117Rates := pricing3181Rates(t, cb117Pricing)
	require.Equal(t, []float64{2000, 1600, 1200}, cb117Rates, "CB-117 档位必须按 base 2000 × (1-0/20/40%) 重算")

	cb71 := pricing3181ItemByID(t, resp, pricing3181CB71)
	cb71Rates := pricing3181Rates(t, pricing3181Pricing(t, cb71))
	require.Equal(t, []float64{2000, 1600, 1200}, cb71Rates, "CB-71 档位必须按 base 2000 × (1-0/20/40%) 重算")

	require.Equal(t, 2000.0, pricing3181Number(t, cb117Pricing["base_daily_rate"]))
	require.Equal(t, 2000.0, pricing3181Number(t, cb117Pricing["daily_rent"]), "daily_rent = 生效 base")

	card, ok := pricing3181CardPrice(t, cb117)
	require.True(t, ok)
	require.Equal(t, 1200.0, card, "卡片最低档 = 1200")

	// 负例：响应体不得出现存量快照档位（101.25 / 114.75 / 135 / 205 / 184.5 / 164）
	leak := []string{"101.25", "114.75", "205", "184.5", "164", `"daily_rate":135`}
	leaked := ""
	for _, token := range leak {
		if containsJSONToken(body, token) {
			leaked = token
			break
		}
	}

	pricing3181Emit(t, "BASE_TIERS_MIN_YUAN", strconv.FormatFloat(card, 'f', 0, 64))
	pricing3181Emit(t, "BASE_TIERS_FULL", pricing3181FormatRates(cb117Rates))
	pricing3181Emit(t, "CB71_TIERS_FULL", pricing3181FormatRates(cb71Rates))
	// SNAPSHOT_TIER_LEAK 是「泄漏计数」语义（0 = 无泄漏），与合同口径一致。
	pricing3181Emit(t, "SNAPSHOT_TIER_LEAK", pricing3181Bool(leaked != ""))
	require.Empty(t, leaked, "响应体回吐了存量快照档位：%s", leaked)
}

// R2：详情与列表同源——同一乐器两个路由产出逐字节相同的 `pricing`。
func TestPublicInstrumentsPricingR2_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	pricing3181SeedTenant(t, db, pricing3181TenantA, "CB")
	pricing3181SeedConfig(t, db, pricing3181TenantA, pricing3181DefaultConfig)

	base := int64(200000)
	deposit := int64(30000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantA, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot, Deposit: &deposit,
	})

	listResp, _ := pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")
	listItem := pricing3181ItemByID(t, listResp, pricing3181CB117)
	listRaw, _ := listItem["pricing"].(string)

	detail := pricing3181GetDetail(t, router, pricing3181CB117)
	detailRaw, ok := detail.Data["pricing"].(string)
	require.True(t, ok)

	require.Equal(t, detailRaw, listRaw, "列表与详情的 pricing 必须逐字节相同")

	detailDeposit := pricing3181Number(t, pricing3181Pricing(t, detail.Data)["deposit"])
	listDeposit := pricing3181Number(t, pricing3181Pricing(t, listItem)["deposit"])
	require.Equal(t, 300.0, detailDeposit, "instruments.deposit 列（分→元）为权威")
	require.Equal(t, 300.0, listDeposit)

	pricing3181Emit(t, "DETAIL_LIST_PRICING_EQUAL", pricing3181Bool(detailRaw == listRaw))
	pricing3181Emit(t, "DETAIL_DEPOSIT_YUAN", strconv.FormatFloat(detailDeposit, 'f', 0, 64))
	pricing3181Emit(t, "LIST_DEPOSIT_YUAN", strconv.FormatFloat(listDeposit, 'f', 0, 64))
}

// R3：无 tiers 快照的乐器也走同一计算链；只有配置显式 tiers:[] 才回退 base。
func TestPublicInstrumentsPricingR3_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	// A：无配置行（内置 0/20/40% 模板）
	pricing3181SeedTenant(t, db, pricing3181TenantA, "Steinway")
	// B：配置显式 tiers:[]（无档位 → 0% 折扣 → 回退 base）
	pricing3181SeedTenant(t, db, pricing3181TenantB, "NoTier")
	pricing3181SeedConfig(t, db, pricing3181TenantB, `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[]}`)

	base := int64(10000) // 100 元
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantA, SN: "STEINWAY",
		BaseDailyRate: &base, Pricing: `{"deposit":50000,"daily_rent":10000}`,
	})
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB71, TenantID: pricing3181TenantB, SN: "NO-TIER",
		BaseDailyRate: &base, Pricing: `{"deposit":50000,"daily_rent":10000}`,
	})

	resp, _ := pricing3181GetList(t, router, "pageSize=100")

	defaultItem := pricing3181ItemByID(t, resp, pricing3181CB117)
	defaultRates := pricing3181Rates(t, pricing3181Pricing(t, defaultItem))
	require.Equal(t, []float64{100, 80, 60}, defaultRates, "无快照 tiers 也按默认模板派生档位")
	defaultCard, ok := pricing3181CardPrice(t, defaultItem)
	require.True(t, ok)

	emptyItem := pricing3181ItemByID(t, resp, pricing3181CB71)
	emptyRates := pricing3181Rates(t, pricing3181Pricing(t, emptyItem))
	require.Empty(t, emptyRates, "配置 tiers:[] 不得凭空造出档位")
	emptyCard, ok := pricing3181CardPrice(t, emptyItem)
	require.True(t, ok)
	require.Equal(t, 100.0, emptyCard, "无档位时回退 daily_rate_cents/100 = base")

	pricing3181Emit(t, "NO_TIER_SNAPSHOT_COMPUTED", pricing3181Bool(len(defaultRates) == 3))
	pricing3181Emit(t, "NO_TIER_SNAPSHOT_MIN", strconv.FormatFloat(defaultCard, 'f', 0, 64))
	pricing3181Emit(t, "EMPTY_TIERS_FALLBACK_BASE", pricing3181Bool(emptyCard == 100))
	pricing3181Emit(t, "EMPTY_TIERS_MIN", strconv.FormatFloat(emptyCard, 'f', 0, 64))
}

// R4：商户配置改动即时生效，且乐器行零写入（决策 4：不做数据修复）。
func TestPublicInstrumentsPricingR4_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	pricing3181SeedTenant(t, db, pricing3181TenantA, "CB")
	pricing3181SeedConfig(t, db, pricing3181TenantA, `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":40}]}`)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantA, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})

	before := pricing3181InstrumentRowSnapshot(t, db, pricing3181CB117)
	respBefore, _ := pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")
	cardBefore, ok := pricing3181CardPrice(t, pricing3181ItemByID(t, respBefore, pricing3181CB117))
	require.True(t, ok)
	require.Equal(t, 1200.0, cardBefore)

	// 仅测试库：把长期档 40% 改成 30%（决策 2 的"配置即时影响"）。
	require.NoError(t, db.Model(&models.MerchantPricingConfig{}).
		Where("tenant_id = ?", pricing3181TenantA).
		Update("config", `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":30}]}`).Error)

	respAfter, _ := pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")
	cardAfter, ok := pricing3181CardPrice(t, pricing3181ItemByID(t, respAfter, pricing3181CB117))
	require.True(t, ok)
	require.Equal(t, 1400.0, cardAfter, "配置改动必须即时影响列表价")

	after := pricing3181InstrumentRowSnapshot(t, db, pricing3181CB117)
	touched := before != after
	require.False(t, touched, "读路径不得写入乐器行")

	pricing3181Emit(t, "CONFIG_HOT_EFFECT_BEFORE", strconv.FormatFloat(cardBefore, 'f', 0, 64))
	pricing3181Emit(t, "CONFIG_HOT_EFFECT", strconv.FormatFloat(cardAfter, 'f', 0, 64))
	pricing3181Emit(t, "INSTRUMENT_ROW_TOUCHED", pricing3181Bool(touched))
}

// pricing3181InstrumentRowSnapshot 返回乐器行的可比较快照（派生值 + 时间戳）。
func pricing3181InstrumentRowSnapshot(t *testing.T, db *gorm.DB, id string) string {
	t.Helper()
	var inst models.Instrument
	require.NoError(t, db.Where("id = ?", id).First(&inst).Error)
	base := int64(-1)
	if inst.BaseDailyRate != nil {
		base = int64(*inst.BaseDailyRate)
	}
	return fmt.Sprintf("base=%d|pricing=%s|overrides=%s|updated=%s",
		base, inst.Pricing, inst.PricingOverrides, inst.UpdatedAt.UTC().Format(time.RFC3339Nano))
}

// R5：手工值权威（deposit 列显式 0 / overrides 逾期 / pricing 运费），且与 /pricing-v2 一致。
func TestPublicInstrumentsPricingR5_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	pricing3181SeedTenant(t, db, pricing3181TenantC, "Manual")
	pricing3181SeedConfig(t, db, pricing3181TenantC, pricing3181DefaultConfig)

	base := int64(12000) // 120 元
	deposit := int64(0)  // 显式零押金
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantC, SN: "MANUAL",
		BaseDailyRate: &base, Deposit: &deposit,
		Pricing:         `{"shipping_fee":9,"overdue_daily_fee":7}`,
		PricingOverride: `{"overdue_daily_fee":33}`,
	})

	detail := pricing3181GetDetail(t, router, pricing3181CB117)
	pricing := pricing3181Pricing(t, detail.Data)
	manualDeposit := pricing3181Number(t, pricing["deposit"])
	manualOverdue := pricing3181Number(t, pricing["overdue_daily_fee"])
	manualShipping := pricing3181Number(t, pricing["shipping_fee"])
	require.Equal(t, 0.0, manualDeposit, "显式零押金不得被派生值覆盖")
	require.Equal(t, 33.0, manualOverdue, "pricing_overrides.overdue_daily_fee 优先于 pricing 快照")
	require.Equal(t, 9.0, manualShipping, "pricing.shipping_fee 手工值保留")

	// 同一乐器走 /pricing-v2（分制）交叉校验。
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/public/instruments/"+pricing3181CB117+"/pricing-v2", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var v2 struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &v2))
	require.Equal(t, 20000, v2.Code)

	pv2Deposit := pricing3181Number(t, v2.Data["deposit"]) / 100
	pv2Overdue := pricing3181Number(t, v2.Data["overdue_daily_fee"]) / 100
	pv2Shipping := pricing3181Number(t, v2.Data["shipping_fee"]) / 100
	pv2Match := pv2Deposit == manualDeposit && pv2Overdue == manualOverdue && pv2Shipping == manualShipping
	require.True(t, pv2Match, "pricing 与 pricing-v2 三值必须一致（元）：%.2f/%.2f/%.2f", pv2Deposit, pv2Overdue, pv2Shipping)

	pricing3181Emit(t, "MANUAL_DEPOSIT", strconv.FormatFloat(manualDeposit, 'f', 0, 64))
	pricing3181Emit(t, "MANUAL_OVERDUE", strconv.FormatFloat(manualOverdue, 'f', 0, 64))
	pricing3181Emit(t, "MANUAL_SHIPPING", strconv.FormatFloat(manualShipping, 'f', 0, 64))
	pricing3181Emit(t, "PV2_MATCH", pricing3181Bool(pv2Match))
}

// R6：已创建订单价格冻结——读列表不写订单。
func TestPublicInstrumentsPricingR6_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	pricing3181SeedTenant(t, db, pricing3181TenantA, "CB")
	pricing3181SeedConfig(t, db, pricing3181TenantA, pricing3181DefaultConfig)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantA, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})

	// orders.user_id 有 FK → 先建一个顾客用户。
	buyerID := uuid.New().String()
	require.NoError(t, db.Clauses(clause.OnConflict{DoNothing: true}).Create(&models.User{
		ID: buyerID, TenantID: pricing3181TenantA, OrgID: pricing3181TenantA, Status: "active",
	}).Error)

	breakdown := `{"base_daily_rent":200000,"final_daily_rent":120000,"total_rent":120000}`
	require.NoError(t, db.Create(&models.Order{
		ID:               uuid.New().String(),
		TenantID:         pricing3181TenantA,
		OrgID:            pricing3181TenantA,
		UserID:           buyerID,
		InstrumentID:     pricing3181CB117,
		Level:            "entry",
		LeaseTerm:        30,
		MonthlyRent:      models.FromYuan(1200),
		Status:           "reserved",
		PricingBreakdown: &breakdown,
	}).Error)

	snapshot := func() string {
		var order models.Order
		require.NoError(t, db.Where("instrument_id = ?", pricing3181CB117).First(&order).Error)
		value := ""
		if order.PricingBreakdown != nil {
			value = *order.PricingBreakdown
		}
		return fmt.Sprintf("%s|%s", value, order.UpdatedAt.UTC().Format(time.RFC3339Nano))
	}
	before := snapshot()

	// 配置改动 + 两次列表读取：订单快照必须逐字节不变。
	require.NoError(t, db.Model(&models.MerchantPricingConfig{}).
		Where("tenant_id = ?", pricing3181TenantA).
		Update("config", `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":30}]}`).Error)
	pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")
	pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")

	after := snapshot()
	var orders int64
	require.NoError(t, db.Model(&models.Order{}).Count(&orders).Error)

	pricing3181Emit(t, "ORDER_SNAPSHOT_UNCHANGED", pricing3181Bool(before == after))
	pricing3181Emit(t, "ORDERS_WRITTEN_BY_READ_PATH", strconv.FormatInt(orders-1, 10))
	require.Equal(t, before, after, "读路径改写了订单 pricing_breakdown")
	require.Equal(t, int64(1), orders, "读路径新增/删除了订单行")
}

// R7：负例——无 base 的乐器不得借存量快照造出价格。
func TestPublicInstrumentsPricingR7_3181(t *testing.T) {
	db, router := pricing3181Setup(t)
	pricing3181SeedTenant(t, db, pricing3181TenantA, "CB")
	pricing3181SeedConfig(t, db, pricing3181TenantA, pricing3181DefaultConfig)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB117, TenantID: pricing3181TenantA, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})
	// 无 base_daily_rate：快照里仍有 tiers[0].daily_rate = 7（旧快照有价）
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: pricing3181CB71, TenantID: pricing3181TenantA, SN: "NO-BASE",
		Pricing: `{"tiers":[{"daily_rate":7}]}`,
	})

	resp, body := pricing3181GetList(t, router, "tenant="+pricing3181TenantA+"&pageSize=100")

	noBase := pricing3181ItemByID(t, resp, pricing3181CB71)
	noBasePricing := pricing3181Pricing(t, noBase)
	require.Empty(t, noBasePricing, "无 base 时 pricing 必须是空对象")
	require.Equal(t, 0.0, pricing3181Number(t, noBase["daily_rate_cents"]))
	_, priced := pricing3181CardPrice(t, noBase)
	require.False(t, priced, "无 base 不得借快照造出价格")

	leaked := containsJSONToken(body, "101.25") || containsJSONToken(body, "114.75") || containsJSONToken(body, `"daily_rate":135`)
	fabricated := containsJSONToken(body, `"tiers":[{"daily_rate":7}]`)

	// 两个 token 都是「缺陷计数」语义（0 = 缺陷未发生），与合同口径一致。
	pricing3181Emit(t, "SNAPSHOT_TIER_LEAK", pricing3181Bool(leaked))
	pricing3181Emit(t, "FABRICATED_PRICE", pricing3181Bool(fabricated))
	pricing3181Emit(t, "NO_BASE_PRICING_EMPTY", pricing3181Bool(len(noBasePricing) == 0))
	require.False(t, leaked, "响应体回吐了存量快照档位")
	require.False(t, fabricated, "无 base 乐器回吐了快照 tiers")
}

// containsJSONToken 在响应体里做逐字节子串匹配（负例断言用）。
func containsJSONToken(body []byte, token string) bool {
	return string(body) != "" && len(token) > 0 && containsString(string(body), token)
}

func containsString(haystack, needle string) bool {
	if len(needle) > len(haystack) {
		return false
	}
	for i := 0; i+len(needle) <= len(haystack); i++ {
		if haystack[i:i+len(needle)] == needle {
			return true
		}
	}
	return false
}

// pricing3181SortedKeys 便于调试输出（保持稳定性）。
func pricing3181SortedKeys(m map[string]interface{}) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}
