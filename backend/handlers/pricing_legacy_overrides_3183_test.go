package handlers

// #3183 R1/R2/R6：`batch-pricing` 的旧客户端 `overrides` 兼容层。
//
// 事故形态：旧前端包把逾期日租金放在 `overrides` 里提交，新请求结构没有该字段 →
// Gin 静默丢弃 → 但 `base_daily_rate` 仍写入成功 → 响应 `updated:1, failed:[]` →
// 旧包只判 `code===20000` → 提示「价格已更新」而目标字段从未落库。
//
// 本文件锁定三件事（金额口径：入参/`pricing` JSONB 为元，列与 pricing-v2 为分）：
//   R1 旧载荷（overrides）展开为显式字段并落库 + 产出 `WARN:LEGACY_OVERRIDES`；
//   R2 纯显式载荷行为不变，且**不**触发兼容层（无 WARN）；
//   R6 五种载荷矩阵的负例总括：响应成功 ⇒ 目标字段必须落库（SILENT_SUCCESS=0）。
//
// Evidence rows: R1 / R2 / R6（`scripts/verify-3183.sh`）。夹具与路由复用
// `pricing_overdue_2315_test.go` 的 `pricingRouter2519` / `seedPricedInstrument2519`。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// captureWarnLog3183 把标准 logger 的输出重定向到缓冲区（用例结束恢复）。
//
// 兼容层的可观测口径是 `log.Printf("WARN:LEGACY_OVERRIDES ...")`，因此断言必须读真实
// 日志输出，而不是依赖可变全局状态。
func captureWarnLog3183(t *testing.T) *bytes.Buffer {
	t.Helper()
	buf := &bytes.Buffer{}
	previous := log.Writer()
	log.SetOutput(buf)
	t.Cleanup(func() { log.SetOutput(previous) })
	return buf
}

// legacyWarnLines3183 返回包含 `WARN:LEGACY_OVERRIDES` 的日志行。
func legacyWarnLines3183(buf *bytes.Buffer) []string {
	lines := make([]string, 0, 2)
	for _, line := range strings.Split(buf.String(), "\n") {
		if strings.Contains(line, "WARN:LEGACY_OVERRIDES") {
			lines = append(lines, line)
		}
	}
	return lines
}

// pricingV2Full3183 读 pricing-v2 的金额字段（全部为分），含 shipping_fee。
func pricingV2Full3183(t *testing.T, r *gin.Engine, id string) map[string]float64 {
	t.Helper()
	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/instruments/"+id+"/pricing-v2", nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	out := map[string]float64{}
	for _, key := range []string{"base_daily_rate", "deposit", "overdue_daily_fee", "shipping_fee"} {
		if v, ok := resp.Data[key].(float64); ok {
			out[key] = v
		}
	}
	return out
}

func flag3183(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// TestBatchPricingLegacyOverridesCompat3183 — R1
//
// 旧客户端载荷 `{id, base_daily_rate:120, overrides:{overdue_daily_fee:33}}`：
// 逾期值必须真的落库（`pricing.overdue_daily_fee=33` 元 → pricing-v2 3300 分），
// 同名 override 键被清除，并留下带乐器 id 与键名的 WARN。
func TestBatchPricingLegacyOverridesCompat3183(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedPricedInstrument2519(t, db, tenantID, "PRC-3183-LEGACY", `{"daily_rent":100}`, `{}`)
	r := pricingRouter2519(tenantID)

	warnLog := captureWarnLog3183(t)

	resp := putBatchPricing2519(t, r, []map[string]interface{}{
		{"id": id, "base_daily_rate": 120.0, "overrides": map[string]interface{}{"overdue_daily_fee": 33}},
	})
	require.EqualValues(t, 20000, resp.Code)

	var row models.Instrument
	require.NoError(t, db.Where("id = ?", id).First(&row).Error)
	pricing := pricingJSON2519(t, db, id)
	overrides := overrideKeys2519(t, db, id)
	v2 := pricingV2Full3183(t, r, id)
	_, overrideLeft := overrides["overdue_daily_fee"]

	warnLines := legacyWarnLines3183(warnLog)
	warnHasID := 0
	warnHasKey := 0
	for _, line := range warnLines {
		if strings.Contains(line, id) {
			warnHasID = 1
		}
		if strings.Contains(line, "overdue_daily_fee") {
			warnHasKey = 1
		}
	}
	overdueYuan, _ := pricing["overdue_daily_fee"].(float64)

	fmt.Printf("#3183 LEGACY_UPDATED=%d LEGACY_FAILED=%d LEGACY_BASE_CENTS=%d LEGACY_OVERDUE_CENTS=%.0f LEGACY_OVERDUE_YUAN=%.0f LEGACY_WARN_ID=%d LEGACY_WARN_KEY=%d LEGACY_OVERRIDE_KEY_LEFT=%d\n",
		resp.Data.Updated, len(resp.Data.Failed), *row.BaseDailyRate, v2["overdue_daily_fee"], overdueYuan,
		warnHasID, warnHasKey, flag3183(overrideLeft))

	require.Equal(t, 1, resp.Data.Updated, "legacy payload must not be silently ignored")
	require.Empty(t, resp.Data.Failed)
	require.Equal(t, models.FromYuan(120), *row.BaseDailyRate)
	require.EqualValues(t, 33, overdueYuan, "pricing.overdue_daily_fee must be expanded from overrides")
	require.EqualValues(t, 3300, v2["overdue_daily_fee"], "pricing-v2 returns cents")
	require.Equal(t, 1, warnHasID, "WARN:LEGACY_OVERRIDES must carry the instrument id")
	require.Equal(t, 1, warnHasKey, "WARN:LEGACY_OVERRIDES must carry the expanded key")
	require.False(t, overrideLeft, "expanded keys must not linger in pricing_overrides")
}

// TestBatchPricingExplicitNoLegacyWarn3183 — R2
//
// 新客户端载荷（显式 `overdue_daily_fee`，不带 `overrides`）行为不变，且不得被兼容层
// 误命中（否则旧客户端占统计就失去意义）。
func TestBatchPricingExplicitNoLegacyWarn3183(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedPricedInstrument2519(t, db, tenantID, "PRC-3183-EXPLICIT", `{"daily_rent":100}`, `{}`)
	r := pricingRouter2519(tenantID)

	warnLog := captureWarnLog3183(t)

	resp := putBatchPricing2519(t, r, []map[string]interface{}{
		{"id": id, "overdue_daily_fee": 45.0},
	})
	require.EqualValues(t, 20000, resp.Code)

	pricing := pricingJSON2519(t, db, id)
	overrides := overrideKeys2519(t, db, id)
	v2 := pricingV2Full3183(t, r, id)
	_, overrideLeft := overrides["overdue_daily_fee"]

	fmt.Printf("#3183 EXPLICIT_UPDATED=%d EXPLICIT_OVERDUE_CENTS=%.0f EXPLICIT_WARN_LINES=%d EXPLICIT_OVERRIDE_LEFT=%d\n",
		resp.Data.Updated, v2["overdue_daily_fee"], len(legacyWarnLines3183(warnLog)), flag3183(overrideLeft))

	require.Equal(t, 1, resp.Data.Updated)
	require.Empty(t, resp.Data.Failed)
	require.EqualValues(t, 45, pricing["overdue_daily_fee"])
	require.EqualValues(t, 4500, v2["overdue_daily_fee"])
	require.Equal(t, 0, len(legacyWarnLines3183(warnLog)), "explicit payload must not hit the compat layer")
	require.False(t, overrideLeft)
}

// TestPricingWriteNoSilentSuccess3183 — R6
//
// 负例总括：4 种成功载荷 + 1 条非法载荷。成功的每一条都必须能在读路径（pricing-v2）
// 看到精确值；非法条目必须进 failed[] 且列值零变化。SILENT_SUCCESS 必须为 0。
func TestPricingWriteNoSilentSuccess3183(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	r := pricingRouter2519(tenantID)

	type matrixCase struct {
		name        string
		payload     map[string]interface{}
		wantUpdated int
		wantReason  string
		wantCents   map[string]float64
	}
	cases := []matrixCase{
		{
			name:        "legacy_only",
			payload:     map[string]interface{}{"overrides": map[string]interface{}{"overdue_daily_fee": 33}},
			wantUpdated: 1,
			wantCents:   map[string]float64{"overdue_daily_fee": 3300},
		},
		{
			name: "legacy_plus_explicit",
			payload: map[string]interface{}{
				"base_daily_rate": 120.0,
				"overrides":       map[string]interface{}{"overdue_daily_fee": 33},
			},
			wantUpdated: 1,
			wantCents:   map[string]float64{"base_daily_rate": 12000, "overdue_daily_fee": 3300},
		},
		{
			name:        "explicit_only",
			payload:     map[string]interface{}{"overdue_daily_fee": 45.0},
			wantUpdated: 1,
			wantCents:   map[string]float64{"overdue_daily_fee": 4500},
		},
		{
			name:        "legacy_residual_key",
			payload:     map[string]interface{}{"overrides": map[string]interface{}{"shipping_fee": 9}},
			wantUpdated: 1,
			wantCents:   map[string]float64{"shipping_fee": 900},
		},
		{
			name:        "invalid_explicit",
			payload:     map[string]interface{}{"base_daily_rate": -1.0},
			wantUpdated: 0,
			wantReason:  "invalid_base_daily_rate",
		},
	}

	before := models.FromYuan(100)
	silentSuccess := 0
	negFailedReported := 0
	negColumnUnchanged := 0

	for idx, tc := range cases {
		id := seedPricedInstrument2519(t, db, tenantID, fmt.Sprintf("PRC-3183-M%02d", idx), `{"daily_rent":100}`, `{}`)
		item := map[string]interface{}{"id": id}
		for key, value := range tc.payload {
			item[key] = value
		}

		resp := putBatchPricing2519(t, r, []map[string]interface{}{item})
		require.EqualValues(t, 20000, resp.Code, "%s: HTTP level must stay 200", tc.name)
		require.Equal(t, tc.wantUpdated, resp.Data.Updated, "%s: updated count", tc.name)

		var row models.Instrument
		require.NoError(t, db.Where("id = ?", id).First(&row).Error)
		v2 := pricingV2Full3183(t, r, id)

		if tc.wantUpdated == 1 {
			for key, want := range tc.wantCents {
				if v2[key] != want {
					silentSuccess++
					t.Logf("%s: %s expected %.0f cents, read path returned %.0f", tc.name, key, want, v2[key])
				}
				require.EqualValues(t, want, v2[key], "%s: %s must be persisted", tc.name, key)
			}
			continue
		}

		// 负例：非法载荷必须显式上报且零写入。
		require.Len(t, resp.Data.Failed, 1, "%s: failure must be reported", tc.name)
		if resp.Data.Failed[0].Reason == tc.wantReason && resp.Data.Failed[0].ID == id {
			negFailedReported = 1
		}
		if row.BaseDailyRate != nil && *row.BaseDailyRate == before {
			negColumnUnchanged = 1
		}
	}

	fmt.Printf("#3183 MATRIX_CASES=%d SILENT_SUCCESS=%d NEG_FAILED_REPORTED=%d NEG_COLUMN_UNCHANGED=%d\n",
		len(cases), silentSuccess, negFailedReported, negColumnUnchanged)

	require.Equal(t, 0, silentSuccess, "no success response may leave the target field unchanged")
	require.Equal(t, 1, negFailedReported)
	require.Equal(t, 1, negColumnUnchanged)
}
