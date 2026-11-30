package handlers

// #2711：批量设价补「差额押金」（`deposit_reduced_enabled` / `deposit_reduced`）。
//
// 语义（Accepted Plan Rev.2 B1 / D2 / D3 / D11）：
//   - 显式 `deposit_reduced_enabled=false` = **不改**（与单条 PUT 的 false=清空刻意不同），
//     且短路优先于所有 `deposit_reduced` 校验（负数/越界也不报错）；
//   - 缺省 `deposit_reduced` = 不改；`true` + 缺金额 → 请求级 400/40002；
//     `true`/缺省 + 金额 → 写入（元→分）；
//   - 上界基准：请求内 `deposit`（请求级 400，整批零写入）→ 库内 `instruments.deposit`
//     （逐项 `failed[]{reason:"invalid_deposit_reduced"}`）→ 库内 NULL
//     （`deposit_not_configured`，禁止当 0）；
//   - `no_fields` 守卫同时看 `updates` 与 `pricingFields`：只写列的差额押金不得被判
//     `no_fields`（B1）；reduced-only 条目不再重写 `pricing` / 不产生空的 override 减法（B3）。
//
// Evidence rows: R1（`scripts/verify-2711.sh r1`）。每个用例用 fmt.Printf 输出
// `R1 <TOKEN>=<value>` 行，供脚本 grep（沿用 #2519 的 token 风格）。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type batchPricingResp2711 struct {
	Status  int
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		Updated int `json:"updated"`
		Failed  []struct {
			ID     string `json:"id"`
			Reason string `json:"reason"`
		} `json:"failed"`
	} `json:"data"`
}

// batchPricingRouter2711 装配与生产同形的租户作用域中间件链（ExplicitTenantScope）。
func batchPricingRouter2711(tenantID string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: uuid.NewString(), Role: "ADMIN"}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	}, middleware.ExplicitTenantScope())
	r.PUT("/instruments/batch-pricing", BatchSetInstrumentPricing)
	return r
}

func putBatchPricing2711(t *testing.T, r *gin.Engine, items []map[string]interface{}) batchPricingResp2711 {
	t.Helper()
	raw, err := json.Marshal(map[string]interface{}{"items": items})
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPut, "/instruments/batch-pricing", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var out batchPricingResp2711
	out.Status = w.Code
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return out
}

// seedReduced2711 seeds one instrument with a pre-existing 300 元 差额押金 (30000 分).
// deposit == nil means the column must be NULL (fixture for `deposit_not_configured`).
func seedReduced2711(t *testing.T, db *gorm.DB, tenantID, sn string, deposit *models.Cents) string {
	t.Helper()
	rate := models.FromYuan(100)
	reduced := models.FromYuan(300)
	id := uuid.NewString()
	org := tenantID
	require.NoError(t, db.Create(&models.Instrument{
		ID: id, TenantID: tenantID, OrgID: &org, SN: sn, StockStatus: "available",
		BaseDailyRate: &rate, Deposit: deposit, DepositReduced: &reduced,
		Pricing:          `{"daily_rent":100}`,
		PricingOverrides: `{"shipping_fee":20}`,
	}).Error)
	if deposit == nil {
		// models.Instrument.Deposit carries `default:0`，nil 插入会落成 0；显式置 NULL。
		require.NoError(t, db.Exec("UPDATE instruments SET deposit = NULL WHERE id = ?", id).Error)
	}
	return id
}

func loadInstrument2711(t *testing.T, db *gorm.DB, id string) models.Instrument {
	t.Helper()
	var row models.Instrument
	require.NoError(t, db.Where("id = ?", id).First(&row).Error)
	return row
}

func centsOrNil2711(v *models.Cents) string {
	if v == nil {
		return "null"
	}
	return fmt.Sprintf("%d", int64(*v))
}

// A1：写入语义 —— 请求内 deposit=2000 元 + reduced=1000 元 → 列 200000 / 100000。
func TestBatchPricingReduced2711_Write(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-WRITE", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "deposit": 2000.0,
		"deposit_reduced_enabled": true, "deposit_reduced": 1000.0,
	}})
	require.Equal(t, http.StatusOK, resp.Status)
	require.EqualValues(t, 20000, resp.Code)
	require.Equal(t, 1, resp.Data.Updated)

	row := loadInstrument2711(t, db, id)
	require.NotNil(t, row.DepositReduced)
	require.NotNil(t, row.Deposit)
	fmt.Printf("R1 REDUCED_COL=%d FULL_COL=%d\n", int64(*row.DepositReduced), int64(*row.Deposit))
	require.EqualValues(t, 100000, int64(*row.DepositReduced))
	require.EqualValues(t, 200000, int64(*row.Deposit))
}

// A2：显式零差额 —— 全额押金为 0 时 reduced=0 合法，列写入 0。
func TestBatchPricingReduced2711_ZeroValue(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-ZERO", centsPtr2711(0))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "deposit_reduced_enabled": true, "deposit_reduced": 0.0,
	}})
	require.Equal(t, http.StatusOK, resp.Status)
	require.Equal(t, 1, resp.Data.Updated)

	row := loadInstrument2711(t, db, id)
	zero := int64(*row.DepositReduced)
	fmt.Printf("R1 ZERO_COL=%d\n", zero)
	require.EqualValues(t, 0, zero)
}

// A3：字段缺省 = 不改（库内旧 300 元保持）。
func TestBatchPricingReduced2711_Absent(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-ABSENT", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{"id": id, "base_daily_rate": 120.0}})
	require.Equal(t, http.StatusOK, resp.Status)
	require.Equal(t, 1, resp.Data.Updated)

	row := loadInstrument2711(t, db, id)
	unchanged := int64(*row.DepositReduced)
	fmt.Printf("R1 ABSENT_UNCHANGED=%d\n", unchanged)
	require.EqualValues(t, 30000, unchanged)
}

// A4：显式 `false` = 不改，且短路优先 —— reduced=9999 越过全额押金 2000 也不报错。
func TestBatchPricingReduced2711_DisabledShortCircuit(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-DISABLED", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "base_daily_rate": 130.0,
		"deposit_reduced_enabled": false, "deposit_reduced": 9999.0,
	}})
	require.Equal(t, http.StatusOK, resp.Status, resp.Message)
	require.Equal(t, 1, resp.Data.Updated)

	row := loadInstrument2711(t, db, id)
	unchanged := int64(*row.DepositReduced)
	fmt.Printf("R1 DISABLED_UNCHANGED=%d\n", unchanged)
	require.EqualValues(t, 30000, unchanged, "批量 false 必须是「不改」，不得清空")
}

// B1（请求级）：`true` 但缺金额 → 400/40002，整批零写入。
func TestBatchPricingReduced2711_RequiresAmount(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-TRUE-NOVALUE", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "base_daily_rate": 150.0, "deposit_reduced_enabled": true,
	}})
	row := loadInstrument2711(t, db, id)
	msgPrefix := flagPrefix2711(resp.Message, "差额押金必须填写金额")
	fmt.Printf("R1 TRUE_WITHOUT_VALUE_STATUS=%d TRUE_WITHOUT_VALUE_CODE=%d TRUE_WITHOUT_VALUE_MSG_PREFIX=%d TRUE_WITHOUT_VALUE_DB_UNCHANGED=%d\n",
		resp.Status, resp.Code, msgPrefix, flagValue2711(int64(*row.DepositReduced) == 30000 && *row.BaseDailyRate == models.FromYuan(100)))
	require.Equal(t, http.StatusBadRequest, resp.Status)
	require.EqualValues(t, 40002, resp.Code)
	require.Equal(t, 1, msgPrefix)
	require.EqualValues(t, 30000, int64(*row.DepositReduced))
	require.Equal(t, models.FromYuan(100), *row.BaseDailyRate, "请求级失败必须整批零写入")
}

// B2（请求级）：负值 → 400/40002 中文点名字段。
func TestBatchPricingReduced2711_Negative(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-NEGATIVE", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "deposit_reduced_enabled": true, "deposit_reduced": -1.0,
	}})
	prefix := flagPrefix2711(resp.Message, "差额押金不能为负数")
	fmt.Printf("R1 NEGATIVE_STATUS=%d NEGATIVE_CODE=%d NEGATIVE_MSG_PREFIX=%d\n", resp.Status, resp.Code, prefix)
	require.Equal(t, http.StatusBadRequest, resp.Status)
	require.EqualValues(t, 40002, resp.Code)
	require.Equal(t, 1, prefix)
}

// B3（请求级）：越过请求内 deposit → 400/40002，整批零写入（含同批另一条）。
func TestBatchPricingReduced2711_ExceedsRequestDeposit(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-EXCEED", centsPtr2711(2000))
	otherID := seedReduced2711(t, db, tenantID, "RED-2711-EXCEED-OTHER", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{
		{"id": id, "deposit": 2000.0, "deposit_reduced_enabled": true, "deposit_reduced": 2500.0},
		{"id": otherID, "base_daily_rate": 160.0},
	})
	row := loadInstrument2711(t, db, id)
	other := loadInstrument2711(t, db, otherID)
	prefix := flagPrefix2711(resp.Message, "差额押金不能大于全额押金")
	field := flagValue2711(strings.Contains(resp.Message, "deposit_reduced"))
	dbUnchanged := flagValue2711(int64(*row.DepositReduced) == 30000 && int64(*row.Deposit) == 200000 && *other.BaseDailyRate == models.FromYuan(100))
	fmt.Printf("R1 EXCEED_STATUS=%d EXCEED_CODE=%d EXCEED_MSG_PREFIX=%d EXCEED_MSG_FIELD=%d EXCEED_DB_UNCHANGED=%d EXCEED_BATCH_UNWRITTEN=%d\n",
		resp.Status, resp.Code, prefix, field, dbUnchanged, flagValue2711(*other.BaseDailyRate == models.FromYuan(100)))
	require.Equal(t, http.StatusBadRequest, resp.Status)
	require.EqualValues(t, 40002, resp.Code)
	require.Equal(t, 1, prefix)
	require.Equal(t, 1, field)
	require.Equal(t, 1, dbUnchanged)
}

// C1（逐项）：库内 deposit=1000 而 reduced=1500 → 该条 invalid_deposit_reduced，同批其它条生效。
func TestBatchPricingReduced2711_PerItemExceed(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-PERITEM", centsPtr2711(1000))
	otherID := seedReduced2711(t, db, tenantID, "RED-2711-PERITEM-OK", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{
		{"id": id, "deposit_reduced_enabled": true, "deposit_reduced": 1500.0},
		{"id": otherID, "deposit_reduced_enabled": true, "deposit_reduced": 800.0},
	})
	require.Equal(t, http.StatusOK, resp.Status)
	reason := ""
	for _, f := range resp.Data.Failed {
		if f.ID == id {
			reason = f.Reason
		}
	}
	row := loadInstrument2711(t, db, id)
	other := loadInstrument2711(t, db, otherID)
	fmt.Printf("R1 PER_ITEM_EXCEED_REASON=%s PER_ITEM_EXCEED_DB_UNCHANGED=%d PER_ITEM_OTHER_UPDATED=%d\n",
		reason, flagValue2711(int64(*row.DepositReduced) == 30000), flagValue2711(int64(*other.DepositReduced) == 80000))
	require.Equal(t, "invalid_deposit_reduced", reason)
	require.EqualValues(t, 30000, int64(*row.DepositReduced))
	require.EqualValues(t, 80000, int64(*other.DepositReduced))
}

// C2（逐项）：库内 deposit 为 NULL → deposit_not_configured（禁止当 0 放行）。
func TestBatchPricingReduced2711_DepositNull(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-NULLDEP", nil)
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "deposit_reduced_enabled": true, "deposit_reduced": 100.0,
	}})
	require.Equal(t, http.StatusOK, resp.Status)
	reason := ""
	for _, f := range resp.Data.Failed {
		if f.ID == id {
			reason = f.Reason
		}
	}
	row := loadInstrument2711(t, db, id)
	fmt.Printf("R1 DEPOSIT_NOT_CONFIGURED_REASON=%s DEPOSIT_NOT_CONFIGURED_DB_UNCHANGED=%d\n",
		reason, flagValue2711(int64(*row.DepositReduced) == 30000))
	require.Equal(t, "deposit_not_configured", reason)
	require.EqualValues(t, 30000, int64(*row.DepositReduced))
}

// C3（逐项）：reduced-only 不被判 no_fields；且不重写 pricing / 不产生空 override 减法（B3）。
func TestBatchPricingReduced2711_ReducedOnly(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	id := seedReduced2711(t, db, tenantID, "RED-2711-ONLY", centsPtr2711(2000))
	r := batchPricingRouter2711(tenantID)

	resp := putBatchPricing2711(t, r, []map[string]interface{}{{
		"id": id, "deposit_reduced_enabled": true, "deposit_reduced": 500.0,
	}})
	require.Equal(t, http.StatusOK, resp.Status)
	require.Empty(t, resp.Data.Failed, "reduced-only 不得被判 no_fields")
	row := loadInstrument2711(t, db, id)
	fmt.Printf("R1 REDUCED_ONLY_UPDATED=%d REDUCED_ONLY_PRICING_UNTOUCHED=%d REDUCED_ONLY_OVERRIDES_UNTOUCHED=%d\n",
		resp.Data.Updated, flagValue2711(jsonEqual2711(row.Pricing, `{"daily_rent":100}`)),
		flagValue2711(jsonEqual2711(row.PricingOverrides, `{"shipping_fee":20}`)))
	require.Equal(t, 1, resp.Data.Updated)
	require.EqualValues(t, 50000, int64(*row.DepositReduced))
	require.JSONEq(t, `{"daily_rent":100}`, row.Pricing)
	require.JSONEq(t, `{"shipping_fee":20}`, row.PricingOverrides)
}

// jsonEqual2711 compares two JSON documents by value (jsonb round-trip re-serializes
// with normalized spacing, so byte equality is not a valid "untouched" probe).
func jsonEqual2711(a, b string) bool {
	var left, right interface{}
	if err := json.Unmarshal([]byte(a), &left); err != nil {
		return false
	}
	if err := json.Unmarshal([]byte(b), &right); err != nil {
		return false
	}
	return reflect.DeepEqual(left, right)
}

func centsPtr2711(yuan float64) *models.Cents {
	cents := models.FromYuan(yuan)
	return &cents
}

func flagValue2711(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func flagPrefix2711(message, prefix string) int {
	return flagValue2711(strings.Contains(message, prefix))
}
