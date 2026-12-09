package handlers

// #3047 / #3181：`GET /api/public/instruments?sort=price_asc|price_desc` 服务端价格排序契约测试。
//
// #3181 起排序价与展示价都来自「读时计算」：生效 base（override → base_daily_rate 列
// → pricing.daily_rent）× 当前商户配置最大档折扣。存量 instruments.pricing 快照不再
// 参与排序或取价，夹具因此从 v1（快照 tiers 取最小）升级到 v2（4 租户配置形态）。
//
// 期望来源唯一：backend/testdata/public_instruments_price_sort.json（与前端 helper 共享
// 同一份夹具，双端逐件比对）。本文件不复制夹具数据，只读消费；`sort_modes` 由公式独立
// 推导（禁止按实测回填），测试里再用同一公式反向校验，二者不一致即夹具自相矛盾。
//
// 断言 token 以 `SORT3181_TOKEN <name>=<value>` 形式 t.Logf 输出，由
// scripts/verify-3181.sh r8 逐项断言（缺 token 视为失败）。

import (
	"encoding/json"
	"math"
	"net/http"
	"net/http/httptest"
	"os"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

const (
	sort3047FixturePath = "../testdata/public_instruments_price_sort.json"
	sort3047TokenPrefix = "SORT3181_TOKEN "
)

// sort3047Tenant 描述一个夹具租户的定价配置形态。
type sort3047Tenant struct {
	Name               string `json:"name"`
	Config             string `json:"config"`
	MaxDiscountPercent int    `json:"max_discount_percent"`
	Note               string `json:"note"`
}

type sort3047Row struct {
	ID                 string   `json:"id"`
	SN                 *string  `json:"sn"`
	Tenant             string   `json:"tenant"`
	StockStatus        string   `json:"stock_status"`
	BaseDailyRateCents *int64   `json:"base_daily_rate"`
	DailyRateCents     int64    `json:"daily_rate_cents"`
	Pricing            string   `json:"pricing"`
	SnapshotPricing    string   `json:"snapshot_pricing"`
	PricingOverrides   string   `json:"pricing_overrides"`
	Class              int      `json:"class"`
	DisplayPriceYuan   *float64 `json:"display_price_yuan"`
	CreatedAt          string   `json:"created_at"`
	Note               string   `json:"note"`
}

type sort3047Fixture struct {
	FixtureVersion         int                       `json:"fixture_version"`
	OrderContractVersion   int                       `json:"order_contract_version"`
	Semantics              string                    `json:"semantics"`
	DefaultDiscountPercent int                       `json:"default_discount_percent"`
	Tenants                map[string]sort3047Tenant `json:"tenants"`
	SortModes              map[string][]string       `json:"sort_modes"`
	Rows                   []sort3047Row             `json:"rows"`
	Excluded               []string                  `json:"excluded"`
}

type sort3047Response struct {
	Code int `json:"code"`
	Data struct {
		List     []map[string]interface{} `json:"list"`
		Total    int64                    `json:"total"`
		Page     int                      `json:"page"`
		PageSize int                      `json:"pageSize"`
	} `json:"data"`
}

// sort3181TenantIDs 是夹具租户键 → instruments.tenant_id 的固定映射（可复现）。
var sort3181TenantIDs = map[string]string{
	"TA": "00000000-0000-4000-8000-0000000000aa",
	"TB": "00000000-0000-4000-8000-0000000000bb",
	"TC": "00000000-0000-4000-8000-0000000000cc",
	"TD": "00000000-0000-4000-8000-0000000000dd",
}

func loadSort3047Fixture(t *testing.T) sort3047Fixture {
	t.Helper()
	raw, err := os.ReadFile(sort3047FixturePath)
	require.NoError(t, err, "共享排序夹具缺失：%s", sort3047FixturePath)
	var fx sort3047Fixture
	require.NoError(t, json.Unmarshal(raw, &fx), "共享排序夹具不是合法 JSON")
	return fx
}

func sort3047Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", sort3047TokenPrefix, name, value)
}

func sort3047Bool(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

func sort3047Router() *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/api/public/instruments", GetPublicInstruments)
	return router
}

// sort3047Get 调用生产 handler 并把响应解成 map 列表（评审要求：证据必须来自
// 真实 PG 查询 + JSON 序列化，不得用纯函数单测替代）。
func sort3047Get(t *testing.T, router *gin.Engine, query string) sort3047Response {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/public/instruments?"+query, nil))
	require.Equal(t, http.StatusOK, w.Code, "query=%s body=%s", query, w.Body.String())
	var resp sort3047Response
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code, w.Body.String())
	return resp
}

func sort3047IDs(resp sort3047Response) []string {
	ids := make([]string, 0, len(resp.Data.List))
	for _, item := range resp.Data.List {
		id, _ := item["id"].(string)
		ids = append(ids, id)
	}
	return ids
}

func sort3047Number(v interface{}) (float64, bool) {
	switch n := v.(type) {
	case float64:
		if math.IsNaN(n) || math.IsInf(n, 0) {
			return 0, false
		}
		return n, true
	case string:
		f, err := strconv.ParseFloat(strings.TrimSpace(n), 64)
		if err != nil {
			return 0, false
		}
		return f, true
	default:
		return 0, false
	}
}

// sort3047MinTierYuan 镜像 frontend-mobile/src/utils/pricing.js::getMinTierDailyRateYuan。
func sort3047MinTierYuan(pricingRaw string) (float64, bool) {
	if strings.TrimSpace(pricingRaw) == "" {
		return 0, false
	}
	var parsed map[string]interface{}
	if err := json.Unmarshal([]byte(pricingRaw), &parsed); err != nil {
		return 0, false
	}
	tiersRaw, ok := parsed["tiers"]
	if !ok {
		return 0, false
	}
	tiers, ok := tiersRaw.([]interface{})
	if !ok || len(tiers) == 0 {
		return 0, false
	}
	min := 0.0
	found := false
	for _, tier := range tiers {
		entry, ok := tier.(map[string]interface{})
		if !ok {
			continue
		}
		rate, ok := sort3047Number(entry["daily_rate"])
		if !ok || rate <= 0 {
			continue
		}
		if !found || rate < min {
			min = rate
			found = true
		}
	}
	return min, found
}

// sort3047RoundHalfUpTwo 镜像 #3056 D1 的十进制 half-up（= PG `ROUND(numeric, 2)`）。
// 不能用 `math.Round(raw*100)/100`：`1.005*100 = 100.49999999999999` 会被舍成 1.00，
// 而十进制 half-up（以及 PG numeric）给 1.01 —— 排序价与展示价必须同口径（#2355）。
func sort3047RoundHalfUpTwo(value float64) float64 {
	if math.IsNaN(value) || math.IsInf(value, 0) {
		return value
	}
	negative := value < 0
	abs := math.Abs(value)
	text := strconv.FormatFloat(abs, 'g', -1, 64)
	fallback := func() float64 {
		rounded := math.Round(abs*100) / 100
		if negative {
			return -rounded
		}
		return rounded
	}
	if strings.ContainsAny(text, "eE") {
		return fallback()
	}
	parts := strings.SplitN(text, ".", 2)
	frac := "000"
	if len(parts) == 2 {
		frac = parts[1] + "000"
	}
	frac = frac[:3]
	scale, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil {
		return fallback()
	}
	scaled := scale*100 + int64(frac[0]-'0')*10 + int64(frac[1]-'0')
	if frac[2] >= '5' {
		scaled++
	}
	result := float64(scaled) / 100
	if negative {
		return -result
	}
	return result
}

// sort3047DisplayPrice 镜像 frontend-mobile/src/utils/homeSort.js::getHomeDisplayPrice，
// 输入是**响应体**（pricing + daily_rate_cents），因此同时验证「服务端排序价 ==
// 客户端用同一 payload 推导出的展示价」。
func sort3047DisplayPrice(item map[string]interface{}) (float64, bool) {
	pricingRaw, _ := item["pricing"].(string)
	minTier, hasTier := sort3047MinTierYuan(pricingRaw)
	cents, _ := sort3047Number(item["daily_rate_cents"])
	fallback := 0.0
	if cents > 0 {
		fallback = cents / 100
	}
	raw := fallback
	if hasTier && minTier > 0 {
		raw = minTier
	}
	if raw <= 0 {
		return 0, false
	}
	// #3056 F1：十进制 half-up 2 位（PG ROUND(numeric,2)），不再用 math.Round(raw*100)。
	return sort3047RoundHalfUpTwo(raw), true
}

// sort3047Class 镜像服务端三段分段（0 可租有价 / 1 可租无价 / 2 非可租）。
func sort3047Class(item map[string]interface{}) int {
	status, _ := item["stock_status"].(string)
	if status != "available" {
		return 2
	}
	if _, ok := sort3047DisplayPrice(item); !ok {
		return 1
	}
	return 0
}

// sort3181Discounts 把夹具租户配置换算成 tenant_id → 最大档折扣（用生产解析器，
// 同时证明夹具声明的 max_discount_percent 与 services.MaxTierDiscountPercent 同源）。
func sort3181Discounts(t *testing.T, fx sort3047Fixture) map[string]int {
	t.Helper()
	discounts := make(map[string]int, len(fx.Tenants))
	for key, tenant := range fx.Tenants {
		tenantID, ok := sort3181TenantIDs[key]
		require.True(t, ok, "夹具租户 %s 没有固定 tenant_id 映射", key)
		configJSON := tenant.Config
		if strings.TrimSpace(configJSON) == "" {
			configJSON = defaultMerchantPricingConfigJSON
		}
		got := services.MaxTierDiscountPercent(configJSON)
		require.Equal(t, tenant.MaxDiscountPercent, got,
			"夹具租户 %s 声明的 max_discount_percent 与生产解析器不一致", key)
		discounts[tenantID] = got
	}
	return discounts
}

// sort3181EffectiveBase 是读时计算的生效 base（元）：override → base 列 → pricing.daily_rent。
func sort3181EffectiveBase(row sort3047Row) (float64, bool) {
	var overrides map[string]interface{}
	if strings.TrimSpace(row.PricingOverrides) != "" {
		_ = json.Unmarshal([]byte(row.PricingOverrides), &overrides)
	}
	if v, ok := overrides["daily_rent"].(float64); ok && v > 0 {
		return v, true
	}
	if row.BaseDailyRateCents != nil && *row.BaseDailyRateCents > 0 {
		return float64(*row.BaseDailyRateCents) / 100, true
	}
	var pricing map[string]interface{}
	if strings.TrimSpace(row.SnapshotPricing) != "" {
		_ = json.Unmarshal([]byte(row.SnapshotPricing), &pricing)
	}
	if v, ok := pricing["daily_rent"].(float64); ok && v > 0 {
		return v, true
	}
	return 0, false
}

// sort3181ExpectedPrice 独立推导期望展示价：ROUND(生效base × (100-折扣) / 100, 2)。
func sort3181ExpectedPrice(row sort3047Row, discount int) (float64, bool) {
	base, ok := sort3181EffectiveBase(row)
	if !ok || base <= 0 {
		return 0, false
	}
	return sort3047RoundHalfUpTwo(base * float64(100-discount) / 100), true
}

// sort3181LegacyPrice 复现 #3047 之前的排序价口径（快照 tiers 最小 → base → daily_rent），
// 用于证明「快照仍然决定排序」的缺陷不会再出现（SNAPSHOT_SORT_LEAK）。
func sort3181LegacyPrice(row sort3047Row) (float64, bool) {
	if min, ok := sort3047MinTierYuan(row.SnapshotPricing); ok && min > 0 {
		return sort3047RoundHalfUpTwo(min), true
	}
	if row.BaseDailyRateCents != nil && *row.BaseDailyRateCents > 0 {
		return sort3047RoundHalfUpTwo(float64(*row.BaseDailyRateCents) / 100), true
	}
	var pricing map[string]interface{}
	if strings.TrimSpace(row.SnapshotPricing) != "" {
		_ = json.Unmarshal([]byte(row.SnapshotPricing), &pricing)
	}
	if v, ok := pricing["daily_rent"].(float64); ok && v > 0 {
		return sort3047RoundHalfUpTwo(v), true
	}
	return 0, false
}

// sort3181Order 按给定价格函数生成期望 id 序列（class ASC → 价格 ASC/DESC → (sn,id)）。
func sort3181Order(fx sort3047Fixture, price func(sort3047Row) (float64, bool), direction string) []string {
	type entry struct {
		id    string
		sn    string
		class int
		price float64
	}
	excludedSN := make(map[string]struct{}, len(fx.Excluded))
	for _, sn := range fx.Excluded {
		excludedSN[sn] = struct{}{}
	}
	entries := make([]entry, 0, len(fx.Rows))
	for _, row := range fx.Rows {
		sn := ""
		if row.SN != nil {
			sn = *row.SN
		}
		if _, skip := excludedSN[sn]; skip {
			continue
		}
		class := 2
		if row.StockStatus == "available" {
			class = 1
			if _, ok := price(row); ok {
				class = 0
			}
		}
		value, _ := price(row)
		entries = append(entries, entry{id: row.ID, sn: sn, class: class, price: value})
	}
	desc := direction == PublicInstrumentSortPriceDesc
	sort.SliceStable(entries, func(i, j int) bool {
		a, b := entries[i], entries[j]
		if a.class != b.class {
			return a.class < b.class
		}
		if a.class == 0 && a.price != b.price {
			if desc {
				return a.price > b.price
			}
			return a.price < b.price
		}
		if a.sn != b.sn {
			return a.sn < b.sn
		}
		return a.id < b.id
	})
	ids := make([]string, 0, len(entries))
	for _, e := range entries {
		ids = append(ids, e.id)
	}
	return ids
}

func sort3047Setup(t *testing.T) (*gin.Engine, sort3047Fixture) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	fx := loadSort3047Fixture(t)

	// merchant_pricing_configs.template_id 有 FK：先建一条模板行。
	templateID := "00000000-0000-4000-8000-0000000000ee"
	require.NoError(t, db.Create(&models.PricingTemplate{
		ID: templateID, Code: "fixture-3181", Name: "fixture-3181",
	}).Error)

	for key, tenant := range fx.Tenants {
		tenantID, ok := sort3181TenantIDs[key]
		require.True(t, ok, "夹具租户 %s 没有固定 tenant_id 映射", key)
		require.NoError(t, db.Create(&models.Tenant{ID: tenantID, Name: tenant.Name, Status: "active"}).Error)
		if strings.TrimSpace(tenant.Config) == "" {
			// 无配置行：走内置模板（D2），不得写空 config 行。
			continue
		}
		require.NoError(t, db.Create(&models.MerchantPricingConfig{
			ID:         uuid.New().String(),
			TenantID:   tenantID,
			TemplateID: templateID,
			Config:     tenant.Config,
			UpdatedAt:  time.Now(),
		}).Error, "播种租户配置失败：%s", key)
	}

	for _, row := range fx.Rows {
		createdAt, err := time.Parse(time.RFC3339, row.CreatedAt)
		require.NoError(t, err, "夹具 created_at 非法：%s", row.ID)
		sn := ""
		if row.SN != nil {
			sn = *row.SN
		}
		tenantID, ok := sort3181TenantIDs[row.Tenant]
		require.True(t, ok, "夹具行 %s 的 tenant 未知：%s", row.ID, row.Tenant)
		overrides := row.PricingOverrides
		if strings.TrimSpace(overrides) == "" {
			overrides = "{}"
		}
		inst := models.Instrument{
			ID:               row.ID,
			TenantID:         tenantID,
			SN:               sn,
			StockStatus:      row.StockStatus,
			Images:           "[]",
			Pricing:          row.SnapshotPricing,
			PricingOverrides: overrides,
			Specifications:   "{}",
			Properties:       "{}",
			CreatedAt:        createdAt,
			UpdatedAt:        createdAt,
		}
		if row.BaseDailyRateCents != nil && *row.BaseDailyRateCents > 0 {
			cents := models.Cents(*row.BaseDailyRateCents)
			inst.BaseDailyRate = &cents
		}
		require.NoError(t, db.Create(&inst).Error, "播种夹具行失败：%s", row.ID)
	}
	return sort3047Router(), fx
}

func TestPublicInstrumentsPriceSort3047(t *testing.T) {
	router, fx := sort3047Setup(t)

	// ── 夹具完整性（FIXTURE_ROWS / FIXTURE_INTEGRITY / FIXTURE_TENANTS）──────
	sort3047Emit(t, "FIXTURE_ROWS", strconv.Itoa(len(fx.Rows)))
	sort3047Emit(t, "FIXTURE_TENANTS", strconv.Itoa(len(fx.Tenants)))

	rowByID := make(map[string]sort3047Row, len(fx.Rows))
	for _, row := range fx.Rows {
		require.NotEmpty(t, row.ID, "夹具行缺 id")
		rowByID[row.ID] = row
	}
	excludedSN := make(map[string]struct{}, len(fx.Excluded))
	for _, sn := range fx.Excluded {
		excludedSN[sn] = struct{}{}
	}

	integrity := fx.FixtureVersion >= 2 && fx.OrderContractVersion >= 2 && len(fx.Rows) >= 20
	integrity = integrity && len(fx.Tenants) == 4 && len(fx.Excluded) == 2
	for _, mode := range []string{PublicInstrumentSortPriceAsc, PublicInstrumentSortPriceDesc} {
		seq, ok := fx.SortModes[mode]
		integrity = integrity && ok
		seen := make(map[string]struct{}, len(seq))
		for _, id := range seq {
			row, exists := rowByID[id]
			integrity = integrity && exists
			if _, dup := seen[id]; dup {
				integrity = integrity && false
			}
			seen[id] = struct{}{}
			// 归档/丢失必须被排除在期望序列之外（否则夹具自相矛盾）。
			if row.SN != nil {
				if _, isExcluded := excludedSN[*row.SN]; isExcluded {
					integrity = integrity && false
				}
			}
		}
		// 序列必须覆盖全部未排除行。
		want := len(fx.Rows) - len(fx.Excluded)
		integrity = integrity && len(seq) == want
	}
	integrity = integrity && len(fx.SortModes[PublicInstrumentSortPriceAsc]) ==
		len(fx.SortModes[PublicInstrumentSortPriceDesc])
	sort3047Emit(t, "FIXTURE_INTEGRITY", sort3047Bool(integrity))
	require.True(t, integrity, "共享排序夹具自相矛盾（缺键/悬空 id/重复 id/归档丢失出现在期望序列内/序列长度不符）")

	// 夹具声明值必须与「公式独立推导」一致（禁止按实测回填）。
	discounts := sort3181Discounts(t, fx)
	derivedOK := true
	for _, row := range fx.Rows {
		discount := 0
		if tenantID, ok := sort3181TenantIDs[row.Tenant]; ok {
			discount = discounts[tenantID]
		} else {
			derivedOK = false
			continue
		}
		got, priced := sort3181ExpectedPrice(row, discount)
		if row.DisplayPriceYuan == nil {
			if priced {
				derivedOK = false
				t.Logf("FIXTURE_DERIVED id=%s want=unpriced got=%v", row.ID, got)
			}
			continue
		}
		if !priced || math.Abs(got-*row.DisplayPriceYuan) > 1e-9 {
			derivedOK = false
			t.Logf("FIXTURE_DERIVED id=%s want=%v got=%v(priced=%v)", row.ID, *row.DisplayPriceYuan, got, priced)
		}
	}
	expectPrice := func(row sort3047Row) (float64, bool) {
		tenantID, ok := sort3181TenantIDs[row.Tenant]
		if !ok {
			return 0, false
		}
		return sort3181ExpectedPrice(row, discounts[tenantID])
	}
	require.True(t, derivedOK, "夹具 display_price_yuan 与公式推导不一致（疑似实测回填）")

	// 夹具 `pricing` 是 API 返回的读时计算 payload（前端 helper 的唯一输入），
	// 其最低档 / 回退值必须与 display_price_yuan 一致 —— 否则双端断言会各说各话。
	payloadOK := true
	for _, row := range fx.Rows {
		var payload map[string]interface{}
		if strings.TrimSpace(row.Pricing) != "" {
			require.NoError(t, json.Unmarshal([]byte(row.Pricing), &payload), "夹具 %s 的 pricing 不是合法 JSON", row.ID)
		}
		minTier, hasTier := sort3047MinTierYuan(row.Pricing)
		got := 0.0
		priced := false
		if hasTier && minTier > 0 {
			got, priced = sort3047RoundHalfUpTwo(minTier), true
		} else if row.DailyRateCents > 0 {
			got, priced = sort3047RoundHalfUpTwo(float64(row.DailyRateCents)/100), true
		}
		if row.DisplayPriceYuan == nil {
			if priced {
				payloadOK = false
				t.Logf("PAYLOAD_MATCH id=%s want=unpriced got=%v", row.ID, got)
			}
			continue
		}
		if !priced || math.Abs(got-*row.DisplayPriceYuan) > 1e-9 {
			payloadOK = false
			t.Logf("PAYLOAD_MATCH id=%s want=%v got=%v(priced=%v)", row.ID, *row.DisplayPriceYuan, got, priced)
		}
	}
	require.True(t, payloadOK, "夹具 pricing payload 的卡片价与 display_price_yuan 不一致")
	expectAsc := sort3181Order(fx, expectPrice, PublicInstrumentSortPriceAsc)
	expectDesc := sort3181Order(fx, expectPrice, PublicInstrumentSortPriceDesc)
	require.Equal(t, expectAsc, fx.SortModes[PublicInstrumentSortPriceAsc], "夹具 price_asc 与公式推导不一致")
	require.Equal(t, expectDesc, fx.SortModes[PublicInstrumentSortPriceDesc], "夹具 price_desc 与公式推导不一致")

	// ── 两个 sort 模式的完整 id 序列 ───────────────────────────────────────
	responses := make(map[string]sort3047Response, 2)
	for _, mode := range []string{PublicInstrumentSortPriceAsc, PublicInstrumentSortPriceDesc} {
		responses[mode] = sort3047Get(t, router, "sort="+mode+"&pageSize=100")
	}
	ascIDs := sort3047IDs(responses[PublicInstrumentSortPriceAsc])
	descIDs := sort3047IDs(responses[PublicInstrumentSortPriceDesc])
	ascMatch := equalStringSlices(ascIDs, fx.SortModes[PublicInstrumentSortPriceAsc])
	descMatch := equalStringSlices(descIDs, fx.SortModes[PublicInstrumentSortPriceDesc])
	sort3047Emit(t, "ASC_MATCH", sort3047Bool(ascMatch))
	sort3047Emit(t, "DESC_MATCH", sort3047Bool(descMatch))
	if !ascMatch {
		t.Errorf("price_asc 序列不符\n got=%v\nwant=%v", ascIDs, fx.SortModes[PublicInstrumentSortPriceAsc])
	}
	if !descMatch {
		t.Errorf("price_desc 序列不符\n got=%v\nwant=%v", descIDs, fx.SortModes[PublicInstrumentSortPriceDesc])
	}

	// ── 快照不得再决定排序（SNAPSHOT_SORT_LEAK）─────────────────────────────
	legacyIDs := sort3181Order(fx, sort3181LegacyPrice, PublicInstrumentSortPriceAsc)
	snapshotDrivesOrder := equalStringSlices(ascIDs, legacyIDs)
	sort3047Emit(t, "SNAPSHOT_SORT_LEAK", sort3047Bool(snapshotDrivesOrder))
	if snapshotDrivesOrder {
		t.Errorf("排序价仍与存量快照 tiers 同序（快照仍在决定排序）legacy=%v", legacyIDs)
	}

	// ── 三段分段 + 稳定序 + 逐件展示价 ────────────────────────────────────
	db := testfixtures.GetTestDB(t)
	sqlPriceSQL, sqlPriceVars := publicInstrumentDisplayPriceYuanSQLWith(discounts)
	sqlPrice := make(map[string]*float64, len(fx.Rows))
	for _, row := range fx.Rows {
		var val *float64
		args := append(append([]interface{}{}, sqlPriceVars...), row.ID)
		require.NoError(t, db.Raw("SELECT ("+sqlPriceSQL+")::float8 FROM instruments WHERE id = ?", args...).
			Scan(&val).Error, "排序价表达式无法在行 %s 上求值", row.ID)
		sqlPrice[row.ID] = val
	}

	classes := make(map[int]struct{}, 3)
	classSplitOK := true
	priceMatch := true
	// 排序表达式（SQL）与前端 helper 的逐件一致性 —— 与响应派生值一起构成 PRICE_MATCH。
	for _, row := range fx.Rows {
		got := sqlPrice[row.ID]
		if row.DisplayPriceYuan == nil {
			if got != nil {
				priceMatch = false
				t.Logf("PRICE_MATCH(sql) id=%s want=unpriced got=%v", row.ID, *got)
			}
			continue
		}
		if got == nil || math.Abs(*got-*row.DisplayPriceYuan) > 1e-9 {
			priceMatch = false
			t.Logf("PRICE_MATCH(sql) id=%s want=%v got=%v", row.ID, *row.DisplayPriceYuan, got)
		}
	}
	for _, mode := range []string{PublicInstrumentSortPriceAsc, PublicInstrumentSortPriceDesc} {
		resp := responses[mode]
		seenClass := -1
		for i, item := range resp.Data.List {
			class := sort3047Class(item)
			classes[class] = struct{}{}
			if class < seenClass {
				classSplitOK = false
			}
			seenClass = class
			id, _ := item["id"].(string)
			row, ok := rowByID[id]
			if !ok || row.Class != class {
				classSplitOK = false
				continue
			}
			// PRICE_MATCH：响应体再派生的展示价必须等于夹具逐件派生值（round 2 位）。
			gotPrice, priced := sort3047DisplayPrice(item)
			if row.DisplayPriceYuan == nil {
				if priced {
					priceMatch = false
					t.Logf("PRICE_MATCH mismatch id=%s mode=%s want=unpriced got=%v", id, mode, gotPrice)
				}
			} else if !priced || math.Abs(gotPrice-*row.DisplayPriceYuan) > 1e-9 {
				priceMatch = false
				t.Logf("PRICE_MATCH mismatch id=%s mode=%s want=%v got=%v(priced=%v)",
					id, mode, *row.DisplayPriceYuan, gotPrice, priced)
			}
			// 稳定序：类 1/2 恒按 sn 升序；类 0 内同价按 sn 升序。
			if i > 0 {
				prev := resp.Data.List[i-1]
				prevClass := sort3047Class(prev)
				if class == prevClass && class >= 1 {
					if sort3047SortKey(item) <= sort3047SortKey(prev) {
						classSplitOK = false
						t.Logf("STABLE_ORDER class=%d id=%s not ascending after %v", class, id, prev["id"])
					}
				}
				if class == prevClass && class == 0 {
					prevPrice, prevPriced := sort3047DisplayPrice(prev)
					curPrice, curPriced := sort3047DisplayPrice(item)
					if prevPriced && curPriced && math.Abs(prevPrice-curPrice) < 1e-9 {
						if sort3047SortKey(item) <= sort3047SortKey(prev) {
							classSplitOK = false
							t.Logf("STABLE_ORDER tie id=%s not ascending after %v", id, prev["id"])
						}
					}
				}
			}
		}
	}

	// CLASS_SPLIT 是布尔断言（三段 0/1/2 是否齐备），CLASS_COUNT 记录段数。
	sort3047Emit(t, "CLASS_SPLIT", sort3047Bool(len(classes) == 3))
	sort3047Emit(t, "CLASS_COUNT", strconv.Itoa(len(classes)))
	sort3047Emit(t, "PRICE_MATCH", sort3047Bool(priceMatch))
	if len(classes) != 3 {
		t.Errorf("三段分段必须同时出现 0/1/2，实测 %d 段", len(classes))
	}
	if !classSplitOK {
		t.Errorf("分段顺序或稳定序不符")
	}
	if !priceMatch {
		t.Errorf("逐件展示价与夹具不一致")
	}

	// ── #3056 边界判别位（FIXTURE_CASES_OK / PREFIX_TUPLE_OK / ROUND_HALF_UP_OK）──
	const (
		idPrefix64 = "00000000-0000-4000-8000-000000003064" // SN-1
		idPrefix65 = "00000000-0000-4000-8000-000000003065" // SN-10
		idHalfUp1  = "00000000-0000-4000-8000-000000003066" // 1.005 → 1.01
		idHalfUp2  = "00000000-0000-4000-8000-000000003067" // 1.725 × 60% = 1.035 → 1.04
		idHalfUp3  = "00000000-0000-4000-8000-000000003068" // 1.004 → 1.00
	)

	// 边界行必须齐备，且 class / display_price_yuan 与夹具一致。
	fixtureCasesOK := true
	expectCase := func(id string, wantSN string, wantClass int, wantPrice *float64) bool {
		row, ok := rowByID[id]
		if !ok {
			t.Logf("FIXTURE_CASES_OK missing id=%s", id)
			return false
		}
		if row.SN == nil || *row.SN != wantSN || row.Class != wantClass {
			t.Logf("FIXTURE_CASES_OK mismatch id=%s sn=%v class=%d", id, row.SN, row.Class)
			return false
		}
		if wantPrice == nil {
			return row.DisplayPriceYuan == nil
		}
		if row.DisplayPriceYuan == nil || math.Abs(*row.DisplayPriceYuan-*wantPrice) > 1e-9 {
			t.Logf("FIXTURE_CASES_OK mismatch id=%s price=%v", id, row.DisplayPriceYuan)
			return false
		}
		return true
	}
	fourFive, oneOhFour, one := 4.5, 1.04, 1.0
	oneOhOne := 1.01
	fixtureCasesOK = expectCase(idPrefix64, "SN-1", 0, &fourFive) && fixtureCasesOK
	fixtureCasesOK = expectCase(idPrefix65, "SN-10", 0, &fourFive) && fixtureCasesOK
	fixtureCasesOK = expectCase(idHalfUp1, "SN-015", 0, &oneOhOne) && fixtureCasesOK
	fixtureCasesOK = expectCase(idHalfUp2, "SN-016", 0, &oneOhFour) && fixtureCasesOK
	fixtureCasesOK = expectCase(idHalfUp3, "SN-017", 0, &one) && fixtureCasesOK
	sort3047Emit(t, "FIXTURE_CASES_OK", sort3047Bool(fixtureCasesOK))
	if !fixtureCasesOK {
		t.Errorf("#3056 边界夹具行缺失或取值与计划不一致")
	}

	// 元组稳定序判别位：sn 前缀关系下 `(sn, id)` 元组把 SN-1 排在 SN-10 之前；
	// 「sn|id」拼接序会把 SN-10 排到 SN-1 之前（旧前端实现即此缺陷）。
	posPrefix1 := -1
	posPrefix10 := -1
	for i, id := range ascIDs {
		switch id {
		case idPrefix64:
			posPrefix1 = i
		case idPrefix65:
			posPrefix10 = i
		}
	}
	concatOrder := ""
	if rowA, okA := rowByID[idPrefix64]; okA {
		if rowB, okB := rowByID[idPrefix65]; okB {
			snA, snB := "", ""
			if rowA.SN != nil {
				snA = *rowA.SN
			}
			if rowB.SN != nil {
				snB = *rowB.SN
			}
			// 拼接键必须真的反序，否则该判别位无区分力。
			if (snB + "|" + idPrefix65) < (snA + "|" + idPrefix64) {
				concatOrder = "reversed"
			}
		}
	}
	prefixTupleOK := posPrefix1 >= 0 && posPrefix10 == posPrefix1+1 && concatOrder == "reversed"
	sort3047Emit(t, "PREFIX_TUPLE_OK", sort3047Bool(prefixTupleOK))
	if !prefixTupleOK {
		t.Errorf("元组稳定序未把 SN-1 紧随排在 SN-10 之前（pos1=%d pos10=%d concat=%q）",
			posPrefix1, posPrefix10, concatOrder)
	}

	// 十进制 half-up 判别位：SQL 侧（PG numeric）与响应派生侧都必须给 half-up 值，
	// 且 `math.Round(x*100)/100`（旧镜像/旧前端）在同一输入上给出不同值。
	roundOK := true
	for id, want := range map[string]float64{
		idHalfUp1: 1.01,
		idHalfUp2: 1.04,
		idHalfUp3: 1.00,
	} {
		got := sqlPrice[id]
		if got == nil || math.Abs(*got-want) > 1e-9 {
			roundOK = false
			t.Logf("ROUND_HALF_UP_OK sql id=%s want=%v got=%v", id, want, got)
			continue
		}
	}
	// 注意：`1.005*100` 若写成常量表达式会被 Go 用精确十进制折叠成 100.5（反而进位），
	// 必须先落成 float64 变量，才能复现旧 `math.Round(raw*100)/100` 的双精度行为。
	// 判别位取 1.005：double 下 `1.005*100 = 100.49999999999999` → 1.00 ≠ 1.01。
	// （2.675 的 `*100` 在该 double 上恰好落到 267.5，会被舍成 2.68，与裁定值巧合相同，
	// 因此它只能作为正向用例，不能作为旧实现的判别位。）
	legacyOne := float64(1.005)
	legacyDiscriminates := math.Abs(math.Round(legacyOne*100)/100-1.01) > 1e-9
	derivedDiscriminates := math.Abs(sort3047RoundHalfUpTwo(1.005)-1.01) < 1e-9 &&
		math.Abs(sort3047RoundHalfUpTwo(2.675)-2.68) < 1e-9
	roundOK = roundOK && legacyDiscriminates && derivedDiscriminates
	sort3047Emit(t, "ROUND_HALF_UP_OK", sort3047Bool(roundOK))
	if !roundOK {
		t.Errorf("十进制 half-up 口径未生效（或判别位失效：legacy=%v derived=%v）",
			legacyDiscriminates, derivedDiscriminates)
	}

	// price_desc 只反转类 0：类 1/2 的片段必须与 price_asc 完全一致。
	ascTail := sort3047ClassTail(ascIDs, rowByID)
	descTail := sort3047ClassTail(descIDs, rowByID)
	tailEqual := equalStringSlices(ascTail, descTail)
	sort3047Emit(t, "STABLE_ORDER", sort3047Bool(classSplitOK && tailEqual))
	if !tailEqual {
		t.Errorf("price_desc 不得反转类 1/2（稳定序片段必须一致）asc=%v desc=%v", ascTail, descTail)
	}

	// ── 归档/丢失排除（EXCLUDED_OK）+ 分页自洽 ────────────────────────────
	excludedOK := true
	for _, mode := range []string{PublicInstrumentSortPriceAsc, PublicInstrumentSortPriceDesc} {
		resp := responses[mode]
		snSet := make(map[string]struct{}, len(resp.Data.List))
		for _, item := range resp.Data.List {
			sn, _ := item["sn"].(string)
			snSet[sn] = struct{}{}
		}
		for sn := range excludedSN {
			if _, present := snSet[sn]; present {
				excludedOK = false
			}
		}
		if resp.Data.Total != int64(len(fx.SortModes[mode])) {
			excludedOK = false
		}
	}
	// 分页：pageSize=5 逐页取回，拼接后必须与首屏口径一致（不重不漏）。
	paged := make([]string, 0, len(ascIDs))
	for page := 1; ; page++ {
		resp := sort3047Get(t, router, "sort="+PublicInstrumentSortPriceAsc+
			"&pageSize=5&page="+strconv.Itoa(page))
		if len(resp.Data.List) == 0 {
			break
		}
		paged = append(paged, sort3047IDs(resp)...)
	}
	if !equalStringSlices(paged, ascIDs) {
		excludedOK = false
	}
	sort3047Emit(t, "EXCLUDED_OK", sort3047Bool(excludedOK))
	if !excludedOK {
		t.Errorf("归档/丢失未被排除，或 total / 分页与序列不自洽")
	}

	// ── 坏 pricing 不 500（BAD_PRICING_OK）───────────────────────────────
	badPricingOK := true
	for _, id := range []string{
		"00000000-0000-4000-8000-000000003054", // pricing = jsonb null
		"00000000-0000-4000-8000-000000003050", // tiers 非数组
		"00000000-0000-4000-8000-000000003053", // daily_rate 非数字
	} {
		if _, ok := rowByID[id]; !ok {
			badPricingOK = false
			continue
		}
		found := false
		for _, item := range responses[PublicInstrumentSortPriceAsc].Data.List {
			if got, _ := item["id"].(string); got == id {
				found = true
			}
		}
		if !found {
			badPricingOK = false
		}
	}
	sort3047Emit(t, "BAD_PRICING_OK", sort3047Bool(badPricingOK))
	if !badPricingOK {
		t.Errorf("坏 pricing 行未能在排序结果中降级返回（疑似 500 或被误过滤）")
	}

	// ── 缺省 / 未知 sort 不回归（DEFAULT_ORDER_SAME / UNKNOWN_SORT_DEFAULT）──
	wantDefault := sort3047DefaultOrder(fx)
	defaultIDs := sort3047IDs(sort3047Get(t, router, "pageSize=100"))
	unknownIDs := sort3047IDs(sort3047Get(t, router, "sort=not-a-mode&pageSize=100"))
	upperIDs := sort3047IDs(sort3047Get(t, router, "sort=%20PRICE_ASC%20&pageSize=100"))
	blankIDs := sort3047IDs(sort3047Get(t, router, "sort=&pageSize=100"))

	defaultSame := equalStringSlices(defaultIDs, wantDefault)
	unknownSame := equalStringSlices(unknownIDs, wantDefault) &&
		equalStringSlices(blankIDs, wantDefault)
	sort3047Emit(t, "DEFAULT_ORDER_SAME", sort3047Bool(defaultSame))
	sort3047Emit(t, "UNKNOWN_SORT_DEFAULT", sort3047Bool(unknownSame))
	if !defaultSame {
		t.Errorf("缺省 sort 顺序不再是 created_at DESC\n got=%v\nwant=%v", defaultIDs, wantDefault)
	}
	if !unknownSame {
		t.Errorf("未知/空 sort 改变了缺省顺序")
	}
	if !equalStringSlices(upperIDs, fx.SortModes[PublicInstrumentSortPriceAsc]) {
		t.Errorf("sort 参数必须大小写不敏感且两端去空格")
	}
}

// sort3047SortKey 是稳定序的比较键：(sn, id) 两列元组，sn 空值按空串参与比较。
func sort3047SortKey(item map[string]interface{}) string {
	sn, _ := item["sn"].(string)
	id, _ := item["id"].(string)
	return sn + "\x00" + id
}

// sort3047ClassTail 返回类 1/2 的 id 片段（按出现顺序），用于验证 desc 不反转它们。
func sort3047ClassTail(ids []string, rowByID map[string]sort3047Row) []string {
	tail := make([]string, 0, len(ids))
	for _, id := range ids {
		if row, ok := rowByID[id]; ok && row.Class >= 1 {
			tail = append(tail, id)
		}
	}
	return tail
}

// sort3047DefaultOrder 计算缺省模式的期望顺序：created_at DESC（同刻按 id 兜底），
// 且**不**过滤 archived/lost（#2451 现状）。
func sort3047DefaultOrder(fx sort3047Fixture) []string {
	type entry struct {
		id        string
		createdAt time.Time
	}
	entries := make([]entry, 0, len(fx.Rows))
	for _, row := range fx.Rows {
		parsed, err := time.Parse(time.RFC3339, row.CreatedAt)
		if err != nil {
			parsed = time.Time{}
		}
		entries = append(entries, entry{id: row.ID, createdAt: parsed})
	}
	sort.SliceStable(entries, func(i, j int) bool {
		if entries[i].createdAt.Equal(entries[j].createdAt) {
			return entries[i].id < entries[j].id
		}
		return entries[i].createdAt.After(entries[j].createdAt)
	})
	ids := make([]string, 0, len(entries))
	for _, e := range entries {
		ids = append(ids, e.id)
	}
	return ids
}

func equalStringSlices(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}
