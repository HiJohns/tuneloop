package handlers

// #3183 R3/R4：`PUT /api/inventory/rent-setting/batch` 的逐条失败可见性与
// `pricing_overrides` 按键合并。
//
// 事故形态（同一写路径的两次静默）：
//   R3 部分条目失败时响应只有 `{updated}`，失败仅 `log.Printf` → 运营看不到哪一条没存；
//   R4 `pricing_overrides` 从空 map **整体重建** → 未提及的键（`deposit_reduced`、历史
//      未知键）被清除，且金额边界（负数）会被静默写入脏值。
//
// 夹具与路由复用 `inventory_deposit_2444_test.go` 的 `setupRentSetting2444` /
// `createRentSettingInstrument2444`（同一测试库口径）。
//
// Evidence rows: R3 / R4（`scripts/verify-3183.sh`）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

type rentBatchResp3183 struct {
	Code int `json:"code"`
	Data struct {
		Updated int `json:"updated"`
		Failed  []struct {
			ID     string `json:"id"`
			Reason string `json:"reason"`
		} `json:"failed"`
	} `json:"data"`
}

func putRentBatch3183(t *testing.T, router http.Handler, items []map[string]interface{}) rentBatchResp3183 {
	t.Helper()
	body, err := json.Marshal(map[string]interface{}{"items": items})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/inventory/rent-setting/batch", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var out rentBatchResp3183
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &out))
	require.EqualValues(t, 20000, out.Code)
	return out
}

// TestRentSettingBatchFailedVisible3183 — R3
//
// 一批 3 条：A 合法（daily_rent=150）、B 逾期费 -5（非法）、C 不存在 id。
// 期望：A 落库；B/C 进 failed[] 且 reason 明确；B 的 pricing / pricing_overrides 零变化。
func TestRentSettingBatchFailedVisible3183(t *testing.T) {
	db, tenantID, router := setupRentSetting2444(t)

	idA := createRentSettingInstrument2444(t, db, tenantID, "RENT-3183-A", nil, `{"daily_rent":100}`)
	idB := createRentSettingInstrument2444(t, db, tenantID, "RENT-3183-B", nil, `{"daily_rent":100}`)
	missingID := uuid.NewString()

	beforeBPricing := pricingJSON2519(t, db, idB)
	beforeBOverrides := overrideKeys2519(t, db, idB)

	resp := putRentBatch3183(t, router, []map[string]interface{}{
		{"id": idA, "daily_rent": 150.0},
		{"id": idB, "overdue_daily_fee": -5.0},
		{"id": missingID, "daily_rent": 90.0},
	})

	afterAPricing := pricingJSON2519(t, db, idA)
	afterBPricing := pricingJSON2519(t, db, idB)
	afterBOverrides := overrideKeys2519(t, db, idB)

	reasonByID := map[string]string{}
	for _, item := range resp.Data.Failed {
		reasonByID[item.ID] = item.Reason
	}
	failedIDs := make(map[string]bool, len(resp.Data.Failed))
	for id := range reasonByID {
		failedIDs[id] = true
	}

	validRowWritten := flag3183(afterAPricing["daily_rent"] == float64(150))
	invalidRowUntouched := flag3183(
		len(beforeBPricing) == len(afterBPricing) &&
			beforeBPricing["daily_rent"] == afterBPricing["daily_rent"] &&
			len(beforeBOverrides) == len(afterBOverrides) &&
			beforeBOverrides["daily_rent"] == afterBOverrides["daily_rent"],
	)
	reasonInvalidOverdue := flag3183(reasonByID[idB] == "invalid_overdue_daily_fee")
	reasonNotFound := flag3183(reasonByID[missingID] == "not_found_or_forbidden")

	fmt.Printf("#3183 RENT_UPDATED=%d RENT_FAILED_COUNT=%d RENT_REASON_INVALID_OVERDUE=%d RENT_REASON_NOT_FOUND=%d RENT_VALID_ROW_WRITTEN=%d RENT_INVALID_ROW_UNTOUCHED=%d\n",
		resp.Data.Updated, len(resp.Data.Failed), reasonInvalidOverdue, reasonNotFound,
		validRowWritten, invalidRowUntouched)

	require.Equal(t, 1, resp.Data.Updated)
	require.Len(t, resp.Data.Failed, 2, "failed[] must report both rejected rows")
	require.True(t, failedIDs[idB], "invalid overdue row must be reported")
	require.True(t, failedIDs[missingID], "missing row must be reported")
	require.Equal(t, 1, reasonInvalidOverdue)
	require.Equal(t, 1, reasonNotFound)
	require.Equal(t, 1, validRowWritten)
	require.Equal(t, 1, invalidRowUntouched, "rejected row must be zero-write")
}

// TestRentSettingBatchPreservesOverrides3183 — R4
//
// 已存在 overrides `{deposit_reduced:123, daily_rent:150, legacy_key:7}` 的乐器，
// 只提交 `overdue_daily_fee=20`：四个键必须同时存在（新增 overdue，其余保留）。
func TestRentSettingBatchPreservesOverrides3183(t *testing.T) {
	db, tenantID, router := setupRentSetting2444(t)

	seedOverrides := `{"deposit_reduced":123,"daily_rent":150,"legacy_key":7}`
	id := createRentSettingInstrument2444(t, db, tenantID, "RENT-3183-KEEP", nil, `{"daily_rent":100}`)
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", id).
		Update("pricing_overrides", seedOverrides).Error)

	resp := putRentBatch3183(t, router, []map[string]interface{}{
		{"id": id, "overdue_daily_fee": 20.0},
	})
	require.Equal(t, 1, resp.Data.Updated)
	require.Empty(t, resp.Data.Failed)

	overrides := overrideKeys2519(t, db, id)
	seeded := []string{"deposit_reduced", "daily_rent", "legacy_key"}
	lost := 0
	for _, key := range seeded {
		if _, ok := overrides[key]; !ok {
			lost++
		}
	}

	keepDepositReduced := flag3183(overrides["deposit_reduced"] == float64(123))
	keepDailyRent := flag3183(overrides["daily_rent"] == float64(150))
	keepUnknownKey := flag3183(overrides["legacy_key"] == float64(7))
	setOverdue := flag3183(overrides["overdue_daily_fee"] == float64(20))

	fmt.Printf("#3183 KEEP_DEPOSIT_REDUCED=%d KEEP_DAILY_RENT=%d KEEP_UNKNOWN_KEY=%d SET_OVERDUE=%d LOST_KEYS=%d\n",
		keepDepositReduced, keepDailyRent, keepUnknownKey, setOverdue, lost)

	require.Equal(t, 1, keepDepositReduced, "deposit_reduced must survive a partial update")
	require.Equal(t, 1, keepDailyRent)
	require.Equal(t, 1, keepUnknownKey, "unknown legacy keys must not be dropped")
	require.Equal(t, 1, setOverdue)
	require.Equal(t, 0, lost, "merge must not rebuild pricing_overrides from an empty map")
}
