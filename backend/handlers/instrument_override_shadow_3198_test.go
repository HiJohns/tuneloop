package handlers

// #3198：#3193 拆出的验收缺口——单条 `PUT /api/instruments/:id`（UpdateInstrument）
// 把请求里的 `pricing`（以及 `deposit` / `base_daily_rate`）写到权威位置后，**不清理**
// `pricing_overrides` 的同名键。
//
// 事故形态：乐器已有 `pricing_overrides.overdue_daily_fee=33`，运营经单条编辑提交
// `pricing.overdue_daily_fee=150` → 接口 200、`pricing` 已改，但读路径 override 优先
// （`services.CalculatePricing`）继续取 33 元（3300 分）→ 与 #3193 修的批量端点同一类
// 「接口 200 + 已改 + 生效值不变」缺陷。
//
// 修法（D1）：写入权威位置即删除同名键，键集合 = 本次实际写入的键
// （`req.Pricing` 全键 + `deposit` + `base_daily_rate`→`daily_rent`），未提及的键一律
// 保留；历史 `pricing_overrides` 损坏时 fail-closed（500 / 50000）。
//
// 夹具复用 `instrument_deposit_2444_test.go` 的 `setupInstrument2444`（真实测试库 +
// 生产 handler/路由）与 `pricing_overdue_2315_test.go` 的 `pricingJSON2519` /
// `overrideKeys2519`；读入口用本文件的 `pricingV2_3198`（`/api` 前缀与线上一致）。
//
// Evidence rows: R1–R4（`scripts/verify-3198.sh`）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/models"
)

func flag3198(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

// seedInstrument3198 直接落一行乐器（pricing / pricing_overrides 按 seed 写入）。
func seedInstrument3198(t *testing.T, db *gorm.DB, tenantID, sn, pricing, overrides string, baseDailyRate *models.Cents) string {
	t.Helper()
	id := uuid.NewString()
	orgID := tenantID
	inst := models.Instrument{
		ID:               id,
		TenantID:         tenantID,
		OrgID:            &orgID,
		SN:               sn,
		Pricing:          pricing,
		PricingOverrides: overrides,
		BaseDailyRate:    baseDailyRate,
		StockStatus:      models.StockStatusAvailable,
	}
	require.NoError(t, db.Create(&inst).Error)
	return id
}

// putInstrument3198 经真实路由 `PUT /api/instruments/:id` 提交请求体，返回 HTTP 码。
func putInstrument3198(t *testing.T, router http.Handler, id string, body map[string]interface{}) int {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/api/instruments/"+id, bytes.NewReader(payload))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	return w.Code
}

// intToken3198 把 override 值（JSON number）读成整数 token；缺失时返回 0。
func intToken3198(overrides map[string]interface{}, key string) int {
	value, ok := overrides[key]
	if !ok {
		return 0
	}
	number, ok := value.(float64)
	if !ok {
		return -1
	}
	return int(number)
}

// pricingV2_3198 经生产读入口 `GET /api/instruments/:id/pricing-v2` 回读生效值（分）。
// 与 `pricingV2_2519` 的差别只是路由前缀（本夹具的路由挂在 `/api` 下，与线上一致）。
func pricingV2_3198(t *testing.T, router http.Handler, id string) map[string]float64 {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/instruments/"+id+"/pricing-v2", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	out := map[string]float64{}
	for _, key := range []string{"base_daily_rate", "deposit", "overdue_daily_fee"} {
		if value, ok := resp.Data[key].(float64); ok {
			out[key] = value
		}
	}
	return out
}

// TestUpdateInstrumentPricingClearsOverride3198 — R1
//
// seed：`pricing={"daily_rent":120,"overdue_daily_fee":120}`、
//
//	`pricing_overrides={"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`
//
// 请求：`{"pricing":{"daily_rent":120,"overdue_daily_fee":150}}`。
// 期望：HTTP 200；`pricing.overdue_daily_fee=150`；同名 override 被删除；
// `deposit_reduced` / `legacy_key` 保留。
func TestUpdateInstrumentPricingClearsOverride3198(t *testing.T) {
	db, tenantID, _, _, router := setupInstrument2444(t)

	id := seedInstrument3198(t, db, tenantID, "PUT-3198-PR",
		`{"daily_rent":120,"overdue_daily_fee":120}`,
		`{"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`, nil)

	overrideBefore := intToken3198(overrideKeys2519(t, db, id), "overdue_daily_fee")

	httpCode := putInstrument3198(t, router, id, map[string]interface{}{
		"pricing": map[string]interface{}{"daily_rent": 120, "overdue_daily_fee": 150},
	})

	pricingAfter := pricingJSON2519(t, db, id)
	overridesAfter := overrideKeys2519(t, db, id)

	_, overrideStillPresent := overridesAfter["overdue_daily_fee"]
	pricingOverdue := int(pricingAfter["overdue_daily_fee"].(float64))
	keepDepositReduced := flag3198(intToken3198(overridesAfter, "deposit_reduced") == 123)
	keepLegacy := flag3198(intToken3198(overridesAfter, "legacy_key") == 7)

	fmt.Printf("#3198 SH_HTTP=%d SH_OVERRIDE_BEFORE=%d SH_OVERRIDE_LEFT=%d SH_PRICING_OVERDUE=%d SH_KEEP_DEPOSIT_REDUCED=%d SH_KEEP_LEGACY=%d\n",
		httpCode, overrideBefore, flag3198(overrideStillPresent), pricingOverdue,
		keepDepositReduced, keepLegacy)

	require.Equal(t, http.StatusOK, httpCode, "single update must succeed")
	require.Equal(t, 33, overrideBefore, "seed must carry the legacy override being cleared")
	require.False(t, overrideStillPresent, "writing pricing.overdue_daily_fee must delete the same-name override")
	require.Equal(t, 150, pricingOverdue, "the written value must land in pricing.overdue_daily_fee")
	require.Equal(t, 1, keepDepositReduced, "unmentioned override keys must survive")
	require.Equal(t, 1, keepLegacy, "unknown legacy override keys must survive")
}

// TestUpdateInstrumentUnmentionedOverrideKept3198 — R2
//
// seed：`pricing={"daily_rent":120,"overdue_daily_fee":120}`、
//
//	`pricing_overrides={"overdue_daily_fee":33,"shipping_fee":20}`
//
// 请求：`{"pricing":{"daily_rent":130}}`（不含 overdue / shipping）。
// 期望：两个 override 键都保留（无隐式删除）；`pricing` 仍是整体覆盖语义
// （未提及的 pricing 键丢失，不能被擅自改成按键合并）。
func TestUpdateInstrumentUnmentionedOverrideKept3198(t *testing.T) {
	db, tenantID, _, _, router := setupInstrument2444(t)

	id := seedInstrument3198(t, db, tenantID, "PUT-3198-UNM",
		`{"daily_rent":120,"overdue_daily_fee":120}`,
		`{"overdue_daily_fee":33,"shipping_fee":20}`, nil)

	httpCode := putInstrument3198(t, router, id, map[string]interface{}{
		"pricing": map[string]interface{}{"daily_rent": 130},
	})

	pricingAfter := pricingJSON2519(t, db, id)
	overridesAfter := overrideKeys2519(t, db, id)

	overrideOverdue := intToken3198(overridesAfter, "overdue_daily_fee")
	overrideShipping := intToken3198(overridesAfter, "shipping_fee")
	_, pricingHasOverdue := pricingAfter["overdue_daily_fee"]
	pricingOverdueAbsent := flag3198(!pricingHasOverdue)

	fmt.Printf("#3198 UNM_OVERRIDE_OVERDUE=%d UNM_OVERRIDE_SHIPPING=%d UNM_PRICING_OVERDUE_ABSENT=%d\n",
		overrideOverdue, overrideShipping, pricingOverdueAbsent)

	require.Equal(t, http.StatusOK, httpCode, "single update must succeed")
	require.Equal(t, 33, overrideOverdue, "unmentioned overdue override must not be deleted")
	require.Equal(t, 20, overrideShipping, "unmentioned shipping override must not be deleted")
	require.Equal(t, 1, pricingOverdueAbsent, "pricing stays a full-overwrite object (no key merge)")
}

// TestUpdateInstrumentBaseRateAndDepositClearsOverride3198 — R3
//
// A（日租）：seed `base_daily_rate=12000` 分 + `pricing_overrides={"daily_rent":100,
// "deposit_reduced":123}`；请求 `{"base_daily_rate":150}` → 列=15000 分、`daily_rent`
// override 被删除、`deposit_reduced` 保留。
// B（押金）：seed `pricing={"daily_rent":120}` + `pricing_overrides={"deposit":300,
// "legacy_key":7}`；请求 `{"deposit":500}` → `deposit` override 被删除、`legacy_key`
// 保留、`pricing.deposit=500`（元）。
func TestUpdateInstrumentBaseRateAndDepositClearsOverride3198(t *testing.T) {
	db, tenantID, _, _, router := setupInstrument2444(t)

	baseRate := models.FromYuan(120)
	idA := seedInstrument3198(t, db, tenantID, "PUT-3198-BR", `{"daily_rent":120}`, `{"daily_rent":100,"deposit_reduced":123}`, &baseRate)
	httpCodeA := putInstrument3198(t, router, idA, map[string]interface{}{"base_daily_rate": 150})

	var rowA models.Instrument
	require.NoError(t, db.Where("id = ?", idA).First(&rowA).Error)
	overridesA := overrideKeys2519(t, db, idA)
	_, overrideDailyRentLeft := overridesA["daily_rent"]
	brBaseCents := 0
	if rowA.BaseDailyRate != nil {
		brBaseCents = int(*rowA.BaseDailyRate)
	}
	brKeepDepositReduced := flag3198(intToken3198(overridesA, "deposit_reduced") == 123)

	idB := seedInstrument3198(t, db, tenantID, "PUT-3198-DEP", `{"daily_rent":120}`, `{"deposit":300,"legacy_key":7}`, nil)
	httpCodeB := putInstrument3198(t, router, idB, map[string]interface{}{"deposit": 500})

	pricingB := pricingJSON2519(t, db, idB)
	overridesB := overrideKeys2519(t, db, idB)
	_, overrideDepositLeft := overridesB["deposit"]
	depKeepLegacy := flag3198(intToken3198(overridesB, "legacy_key") == 7)
	depPricingDeposit := int(pricingB["deposit"].(float64))

	fmt.Printf("#3198 BR_OVERRIDE_LEFT=%d BR_BASE_CENTS=%d BR_KEEP_DEPOSIT_REDUCED=%d DEP_OVERRIDE_LEFT=%d DEP_KEEP_LEGACY=%d DEP_PRICING_DEPOSIT=%d\n",
		flag3198(overrideDailyRentLeft), brBaseCents, brKeepDepositReduced,
		flag3198(overrideDepositLeft), depKeepLegacy, depPricingDeposit)

	require.Equal(t, http.StatusOK, httpCodeA, "base_daily_rate update must succeed")
	require.Equal(t, http.StatusOK, httpCodeB, "deposit update must succeed")
	require.False(t, overrideDailyRentLeft, "writing base_daily_rate must delete pricing_overrides.daily_rent")
	require.Equal(t, 15000, brBaseCents, "base_daily_rate column must be 150 yuan in cents")
	require.Equal(t, 1, brKeepDepositReduced, "unmentioned override keys must survive")
	require.False(t, overrideDepositLeft, "writing deposit must delete pricing_overrides.deposit")
	require.Equal(t, 1, depKeepLegacy, "unmentioned legacy override keys must survive")
	require.Equal(t, 500, depPricingDeposit, "deposit is mirrored into pricing.deposit (yuan)")
}

// TestUpdateInstrumentPricingReadPathParity3198 — R4
//
// 写前：生产读入口 `GET /api/instruments/:id/pricing-v2` 返回旧 override 值 3300 分
// （缺陷基线）；写后：同入口返回 15000 分，不再出现 3300 分。
func TestUpdateInstrumentPricingReadPathParity3198(t *testing.T) {
	db, tenantID, _, _, router := setupInstrument2444(t)

	id := seedInstrument3198(t, db, tenantID, "PUT-3198-READ",
		`{"daily_rent":120,"overdue_daily_fee":120}`, `{"overdue_daily_fee":33}`, nil)

	beforeV2 := pricingV2_3198(t, router, id)
	beforeCents := int(beforeV2["overdue_daily_fee"])

	httpCode := putInstrument3198(t, router, id, map[string]interface{}{
		"pricing": map[string]interface{}{"daily_rent": 120, "overdue_daily_fee": 150},
	})

	afterV2 := pricingV2_3198(t, router, id)
	afterCents := int(afterV2["overdue_daily_fee"])
	staleAfter := flag3198(afterCents == 3300)

	fmt.Printf("#3198 READ_BEFORE_CENTS=%d READ_AFTER_CENTS=%d STALE_AFTER=%d\n",
		beforeCents, afterCents, staleAfter)

	require.Equal(t, http.StatusOK, httpCode, "single update must succeed")
	require.Equal(t, 3300, beforeCents, "pre-write baseline: the stale override wins in production calc")
	require.Equal(t, 15000, afterCents, "post-write production calc must use the written value")
	require.Equal(t, 0, staleAfter, "the stale override value must be gone after write")
}
