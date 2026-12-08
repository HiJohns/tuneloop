package handlers

// #3193：#3183 拆出的验收缺口——`PUT /api/inventory/rent-setting/batch` 的
// 「按键合并」（D2，`remove=nil`）与既有「`overdue_daily_fee == 0` 回退日租」
// 写入口径叠加时冲突。
//
// 事故形态：只改日租、逾期留空时，回退值被写入 `pricing.overdue_daily_fee`
// （权威口径），但 `pricing_overrides` 的同名键被原样保留；读路径 override 优先
// （`services.CalculatePricing`），于是接口返回成功、`pricing` 已改，**生效值仍是
// 旧 override**，且租金设定列表（只读 `pricing`）与结算金额互相矛盾。
//
// 修法（D1）：回退分支把同名键交给既有 `remove` 参数（回退即清理），显式
// `overdue_daily_fee > 0` 仍写同名键，未提及（`daily_rent <= 0`）既不写也不删。
//
// 夹具复用 `inventory_deposit_2444_test.go` 的 `setupRentSetting2444` /
// `createRentSettingInstrument2444` 与 `pricing_overdue_2315_test.go` 的
// `pricingJSON2519` / `overrideKeys2519` / `pricingV2_2519`（同一测试库口径）。
//
// Evidence rows: R1–R4（`scripts/verify-3193.sh`）。

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

type rentSettingRow3193 struct {
	ID              string  `json:"id"`
	DailyRent       float64 `json:"daily_rent"`
	OverdueDailyFee float64 `json:"overdue_daily_fee"`
}

// rentSettingRowByID3193 经真实列表入口（`GET /inventory/rent-setting`）读回一行。
func rentSettingRowByID3193(t *testing.T, router *gin.Engine, id string) rentSettingRow3193 {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/inventory/rent-setting?page=1&pageSize=50", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp struct {
		Code int `json:"code"`
		Data struct {
			List []rentSettingRow3193 `json:"list"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.EqualValues(t, 20000, resp.Code)
	for _, row := range resp.Data.List {
		if row.ID == id {
			return row
		}
	}
	t.Fatalf("rent-setting list must contain instrument %s", id)
	return rentSettingRow3193{}
}

// TestRentBatchFallbackClearsOverride3193 — R1
//
// seed：`pricing={"daily_rent":120,"overdue_daily_fee":120}`、
//
//	`pricing_overrides={"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`
//
// 请求：`{id, daily_rent:150}`（不带 overdue → 回退日租）。
// 期望：回退值落 `pricing.overdue_daily_fee=150`，同名 override 被移除，
// 未提及键（deposit_reduced / legacy_key）保留。
func TestRentBatchFallbackClearsOverride3193(t *testing.T) {
	db, tenantID, router := setupRentSetting2444(t)

	id := createRentSettingInstrument2444(t, db, tenantID, "RENT-3193-FB", nil,
		`{"daily_rent":120,"overdue_daily_fee":120}`)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).
		Update("pricing_overrides", `{"overdue_daily_fee":33,"deposit_reduced":123,"legacy_key":7}`).Error)

	overridesBefore := overrideKeys2519(t, db, id)
	overrideBefore := int(overridesBefore["overdue_daily_fee"].(float64))

	resp := putRentBatch3183(t, router, []map[string]interface{}{
		{"id": id, "daily_rent": 150.0},
	})
	require.Equal(t, 1, resp.Data.Updated)
	require.Empty(t, resp.Data.Failed)

	pricingAfter := pricingJSON2519(t, db, id)
	overridesAfter := overrideKeys2519(t, db, id)

	_, overrideLeft := overridesAfter["overdue_daily_fee"]
	pricingOverdue := int(pricingAfter["overdue_daily_fee"].(float64))
	keepDepositReduced := flag3183(overridesAfter["deposit_reduced"] == float64(123))
	keepLegacyKey := flag3183(overridesAfter["legacy_key"] == float64(7))
	overrideLeftFlag := flag3183(overrideLeft)

	fmt.Printf("#3193 FB_UPDATED=%d FB_FAILED=%d FB_OVERRIDE_BEFORE=%d FB_OVERRIDE_LEFT=%d FB_PRICING_OVERDUE=%d FB_KEEP_DEPOSIT_REDUCED=%d FB_KEEP_LEGACY_KEY=%d\n",
		resp.Data.Updated, len(resp.Data.Failed), overrideBefore, overrideLeftFlag,
		pricingOverdue, keepDepositReduced, keepLegacyKey)

	require.Equal(t, 33, overrideBefore, "seed must carry the legacy override being cleared")
	require.Equal(t, 0, overrideLeftFlag, "fallback write must delete the same-name override")
	require.Equal(t, 150, pricingOverdue, "fallback value must land in pricing.overdue_daily_fee")
	require.Equal(t, 1, keepDepositReduced, "unmentioned override keys must survive")
	require.Equal(t, 1, keepLegacyKey, "unknown legacy override keys must survive")
}

// TestRentBatchExplicitOverdueKeepsOverride3193 — R2
//
// 显式 `overdue_daily_fee=20` 仍写同名 override，回退清理不得误伤显式写入。
func TestRentBatchExplicitOverdueKeepsOverride3193(t *testing.T) {
	db, tenantID, router := setupRentSetting2444(t)

	id := createRentSettingInstrument2444(t, db, tenantID, "RENT-3193-EX", nil, `{"daily_rent":120}`)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).
		Update("pricing_overrides", `{"overdue_daily_fee":33}`).Error)

	resp := putRentBatch3183(t, router, []map[string]interface{}{
		{"id": id, "daily_rent": 150.0, "overdue_daily_fee": 20.0},
	})
	require.Equal(t, 1, resp.Data.Updated)
	require.Empty(t, resp.Data.Failed)

	pricingAfter := pricingJSON2519(t, db, id)
	overridesAfter := overrideKeys2519(t, db, id)

	pricingOverdue := int(pricingAfter["overdue_daily_fee"].(float64))
	overrideValue, present := overridesAfter["overdue_daily_fee"]
	overrideOverdue := 0
	if present {
		overrideOverdue = int(overrideValue.(float64))
	}
	presentFlag := flag3183(present)

	fmt.Printf("#3193 EX_UPDATED=%d EX_PRICING_OVERDUE=%d EX_OVERRIDE_OVERDUE=%d EX_OVERRIDE_PRESENT=%d\n",
		resp.Data.Updated, pricingOverdue, overrideOverdue, presentFlag)

	require.Equal(t, 20, pricingOverdue)
	require.Equal(t, 1, presentFlag, "explicit write must keep the override key")
	require.Equal(t, 20, overrideOverdue, "explicit write must update the override value")
}

// TestRentBatchUnmentionedOverdueKept3193 — R3
//
// 未提及（request 既无 `daily_rent` 也无 `overdue_daily_fee`）→ 不写不删，
// 既有 override 保留，`pricing` 不得凭空多出 `overdue_daily_fee`。
func TestRentBatchUnmentionedOverdueKept3193(t *testing.T) {
	db, tenantID, router := setupRentSetting2444(t)

	id := createRentSettingInstrument2444(t, db, tenantID, "RENT-3193-UNM", nil, `{"daily_rent":120}`)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).
		Update("pricing_overrides", `{"overdue_daily_fee":33,"daily_rent":120}`).Error)

	resp := putRentBatch3183(t, router, []map[string]interface{}{
		{"id": id, "shipping_fee": 12.0},
	})
	require.Equal(t, 1, resp.Data.Updated)
	require.Empty(t, resp.Data.Failed)

	pricingAfter := pricingJSON2519(t, db, id)
	overridesAfter := overrideKeys2519(t, db, id)

	overrideOverdue := int(overridesAfter["overdue_daily_fee"].(float64))
	_, pricingHasOverdue := pricingAfter["overdue_daily_fee"]
	pricingAbsent := flag3183(!pricingHasOverdue)

	fmt.Printf("#3193 UNM_UPDATED=%d UNM_OVERRIDE_OVERDUE=%d UNM_PRICING_OVERDUE_ABSENT=%d\n",
		resp.Data.Updated, overrideOverdue, pricingAbsent)

	require.Equal(t, 33, overrideOverdue, "unmentioned overdue must not be deleted")
	require.Equal(t, 1, pricingAbsent, "unmentioned overdue must not be written to pricing")
}

// TestRentBatchFallbackReadPathParity3193 — R4
//
// 写前：生产计算链（override 优先）=33 元（3300 分）、租金设定列表=120 元 → 分裂基线。
// 写后：两处都给出 150 元（15000 分），且不再出现旧 override 的 3300 分。
func TestRentBatchFallbackReadPathParity3193(t *testing.T) {
	db, tenantID, router := setupRentSetting2444(t)
	router.GET("/instruments/:id/pricing-v2", GetInstrumentPricingV2)

	id := createRentSettingInstrument2444(t, db, tenantID, "RENT-3193-READ", nil,
		`{"daily_rent":120,"overdue_daily_fee":120}`)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).
		Update("pricing_overrides", `{"overdue_daily_fee":33}`).Error)

	beforeV2 := pricingV2_2519(t, router, id)
	beforeList := rentSettingRowByID3193(t, router, id)

	resp := putRentBatch3183(t, router, []map[string]interface{}{
		{"id": id, "daily_rent": 150.0},
	})
	require.Equal(t, 1, resp.Data.Updated)
	require.Empty(t, resp.Data.Failed)

	afterV2 := pricingV2_2519(t, router, id)
	afterList := rentSettingRowByID3193(t, router, id)

	beforeOverdueCents := int(beforeV2["overdue_daily_fee"])
	beforeYuan := int(beforeList.OverdueDailyFee)
	afterOverdueCents := int(afterV2["overdue_daily_fee"])
	afterBaseCents := int(afterV2["base_daily_rate"])
	afterYuan := int(afterList.OverdueDailyFee)
	staleAfter := flag3183(afterOverdueCents == 3300)

	fmt.Printf("#3193 READ_BEFORE_OVERDUE_CENTS=%d LIST_BEFORE_YUAN=%d READ_AFTER_OVERDUE_CENTS=%d READ_AFTER_BASE_CENTS=%d LIST_AFTER_YUAN=%d STALE_READ_AFTER=%d\n",
		beforeOverdueCents, beforeYuan, afterOverdueCents, afterBaseCents, afterYuan, staleAfter)

	require.Equal(t, 3300, beforeOverdueCents, "pre-write split baseline: override wins in production calc")
	require.Equal(t, 120, beforeYuan, "pre-write split baseline: list only reads pricing")
	require.Equal(t, 15000, afterOverdueCents, "post-write production calc must use the fallback value")
	require.Equal(t, 15000, afterBaseCents, "post-write base daily rate must be the new daily_rent")
	require.Equal(t, 150, afterYuan, "post-write list must agree with production calc")
	require.Equal(t, 0, staleAfter, "the stale override value must be gone after write")
}
