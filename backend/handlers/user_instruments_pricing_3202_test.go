package handlers

// #3202：顾客端（PC）乐器列表 / 详情读价改为读时计算（`instruments.pricing`
// 快照不再作为读源）。
//
// 契约（Accepted Plan Rev 1）：
//   - R1 列表 `daily_rent` = 最低档展示价（预生产 CB-117 / CB-71 形态：快照 135/205
//     必须被 base 2000 + 当前配置派生出的 1200 取代）；
//   - R2 顾客端列表 / 详情 / 公共列表 / 公共详情四条读路径 `pricing` 逐字节相同；
//   - R3 `sort=price` 排序价与展示价同源（快照序与计算序刻意相反）；
//   - R4 商户配置变更即时生效，且乐器行零写入；
//   - R5 手工值权威（deposit 列显式 0 / overrides 逾期 / pricing 运费），
//     周/月租按档位派生（删除硬编码 0.9 / 0.8）；
//   - R6 已创建订单价格冻结，读路径不写订单；
//   - R7 负例：无 base 不得借快照造价，响应不得回吐快照值。
//
// 断言 token 以 `USER3202_TOKEN <name>=<value>` 形式 t.Logf 输出，由
// scripts/verify-3202.sh 逐项对账（缺 token 视为失败）。

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

const userInstruments3202TokenPrefix = "USER3202_TOKEN "

func userInstruments3202Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", userInstruments3202TokenPrefix, name, value)
}

func userInstruments3202Bool(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

func userInstruments3202Yuan(v float64) string {
	if v == math.Trunc(v) {
		return strconv.FormatFloat(v, 'f', 0, 64)
	}
	return strconv.FormatFloat(v, 'f', -1, 64)
}

// 复用 #3181 的夹具形态（同租户播种 / 同 CB-117 CB-71 快照 / 同配置写入）。
const (
	userInstruments3202Tenant = "00000000-0000-4000-8000-000000003202"
	userInstruments3202CB117  = "00000000-0000-4000-8000-000000003212"
	userInstruments3202CB71   = "00000000-0000-4000-8000-000000003213"
	userInstruments3202SortA  = "00000000-0000-4000-8000-000000003214"
	userInstruments3202SortB  = "00000000-0000-4000-8000-000000003215"
	userInstruments3202SortN  = "00000000-0000-4000-8000-000000003216"
	userInstruments3202NoBase = "00000000-0000-4000-8000-000000003217"
)

// userInstruments3202Router 注册顾客端两条读路由，并把租户写进请求上下文
// （等价于 authRequired 中间件注入的 claim）。
func userInstruments3202Router(tenantID string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", handler.ListInstruments)
	router.GET("/api/user/instruments/:id", handler.GetInstrument)
	return router
}

// userInstruments3202Setup 换入干净测试库，返回 DB 与顾客端路由。
func userInstruments3202Setup(t *testing.T, tenantID string) (*gorm.DB, *gin.Engine) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	// R2 需要同进程内的公共路由读取同一个测试库。
	pricing3181SeedTenant(t, db, tenantID, "CB-3202")
	return db, userInstruments3202Router(tenantID)
}

func userInstruments3202GetList(t *testing.T, router *gin.Engine, query string) (pricing3181JSON, []byte) {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/user/instruments?"+query, nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp pricing3181JSON
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code, w.Body.String())
	return resp, w.Body.Bytes()
}

func userInstruments3202GetDetail(t *testing.T, router *gin.Engine, id string) pricing3181DetailJSON {
	t.Helper()
	w := httptest.NewRecorder()
	router.ServeHTTP(w, httptest.NewRequest("GET", "/api/user/instruments/"+id, nil))
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var resp pricing3181DetailJSON
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	require.Equal(t, 20000, resp.Code, w.Body.String())
	return resp
}

func userInstruments3202PublicRouter() *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.GET("/api/public/instruments", GetPublicInstruments)
	router.GET("/api/public/instruments/:id", GetPublicInstrumentByID)
	return router
}

func userInstruments3202Number(t *testing.T, value interface{}) float64 {
	t.Helper()
	return pricing3181Number(t, value)
}

// userInstruments3202Tiers 返回响应 `pricing` 的 tiers 日租（元，按出现顺序）。
func userInstruments3202Tiers(t *testing.T, item map[string]interface{}) []float64 {
	t.Helper()
	return pricing3181Rates(t, pricing3181Pricing(t, item))
}

func userInstruments3202Sorted(values []float64) []float64 {
	out := make([]float64, len(values))
	copy(out, values)
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j] < out[j-1]; j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out
}

func userInstruments3202IndexByID(t *testing.T, resp pricing3181JSON, id string) int {
	t.Helper()
	for i, item := range resp.Data.List {
		if got, _ := item["id"].(string); got == id {
			return i
		}
	}
	t.Fatalf("列表响应缺少乐器 %s", id)
	return -1
}

// R1：预生产 CB-117 / CB-71 形态——列表读时计算（base 2000 + 内置 0/20/40%）。
func TestUserInstrumentsPricingR1_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)

	base := int64(200000) // 2000 元
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB117, TenantID: userInstruments3202Tenant, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB71, TenantID: userInstruments3202Tenant, SN: "CB-71",
		BaseDailyRate: &base, Pricing: pricing3181CB71Snapshot,
	})

	resp, body := userInstruments3202GetList(t, router, "page=1&pageSize=10&sort=price")
	require.Equal(t, 2, len(resp.Data.List))

	cb117 := pricing3181ItemByID(t, resp, userInstruments3202CB117)
	cb71 := pricing3181ItemByID(t, resp, userInstruments3202CB71)

	daily117 := userInstruments3202Number(t, cb117["daily_rent"])
	daily71 := userInstruments3202Number(t, cb71["daily_rent"])
	require.Equal(t, 1200.0, daily117, "CB-117 daily_rent 必须是最低档展示价 1200（不是快照 135）")
	require.Equal(t, 1200.0, daily71, "CB-71 daily_rent 必须是最低档展示价 1200（不是快照 205）")

	tiers := userInstruments3202Sorted(userInstruments3202Tiers(t, cb117))
	require.Equal(t, []float64{1200, 1600, 2000}, tiers, "档位必须按 base 2000 × (1-40/20/0) 重算")
	require.Equal(t, []float64{1200, 1600, 2000}, userInstruments3202Sorted(userInstruments3202Tiers(t, cb71)))

	// 负例：响应体不得回吐存量快照值（精确 token，避免误命中时间戳等）。
	leaked := ""
	for _, token := range []string{
		`"daily_rate":135`, `"daily_rate":101.25`, `"daily_rate":114.75`,
		`"daily_rate":205`, `"daily_rate":184.5`, `"daily_rate":164`,
		`"base_daily_rate":135`, `"base_daily_rate":205`,
	} {
		if containsJSONToken(body, token) {
			leaked = token
			break
		}
	}
	require.Empty(t, leaked, "列表响应回吐了存量快照值：%s", leaked)

	userInstruments3202Emit(t, "LIST_CB117_DAILY", userInstruments3202Yuan(daily117))
	userInstruments3202Emit(t, "LIST_CB71_DAILY", userInstruments3202Yuan(daily71))
	userInstruments3202Emit(t, "LIST_TIER_MIN", userInstruments3202Yuan(tiers[0]))
	userInstruments3202Emit(t, "LIST_TIER_MID", userInstruments3202Yuan(tiers[1]))
	userInstruments3202Emit(t, "LIST_TIER_MAX", userInstruments3202Yuan(tiers[2]))
	userInstruments3202Emit(t, "LIST_SNAPSHOT_LEAK", userInstruments3202Bool(leaked != ""))
}

// R2：顾客端与公共读路径同源——同一乐器四个响应 `pricing` 逐字节相同。
func TestUserInstrumentsPricingR2_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)

	base := int64(200000)
	deposit := int64(30000) // 300 元
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB117, TenantID: userInstruments3202Tenant, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot, Deposit: &deposit,
	})

	listResp, _ := userInstruments3202GetList(t, router, "pageSize=100")
	listItem := pricing3181ItemByID(t, listResp, userInstruments3202CB117)
	userListRaw, ok := listItem["pricing"].(string)
	require.True(t, ok, "pricing 必须是 JSON 字符串（wire type 不改造）")

	userDetail := userInstruments3202GetDetail(t, router, userInstruments3202CB117)
	userDetailRaw, ok := userDetail.Data["pricing"].(string)
	require.True(t, ok)

	publicRouter := userInstruments3202PublicRouter()
	publicResp, _ := pricing3181GetList(t, publicRouter, "tenant="+userInstruments3202Tenant+"&pageSize=100")
	publicItem := pricing3181ItemByID(t, publicResp, userInstruments3202CB117)
	publicListRaw, ok := publicItem["pricing"].(string)
	require.True(t, ok)

	publicDetail := pricing3181GetDetail(t, publicRouter, userInstruments3202CB117)
	publicDetailRaw, ok := publicDetail.Data["pricing"].(string)
	require.True(t, ok)

	require.Equal(t, userDetailRaw, userListRaw, "顾客端列表与详情 pricing 必须逐字节相同")
	require.Equal(t, publicListRaw, userListRaw, "顾客端与公共列表 pricing 必须逐字节相同")
	require.Equal(t, publicDetailRaw, userListRaw, "顾客端与公共详情 pricing 必须逐字节相同")

	publicMin := math.Inf(1)
	for _, rate := range userInstruments3202Tiers(t, publicItem) {
		if rate > 0 && rate < publicMin {
			publicMin = rate
		}
	}
	require.False(t, math.IsInf(publicMin, 1), "公共列表必须给出档位价")

	userDaily := userInstruments3202Number(t, listItem["daily_rent"])
	require.Equal(t, 1200.0, publicMin, "公共列表最低档 = 1200")
	require.Equal(t, publicMin, userDaily, "顾客端 daily_rent 必须等于公共列表最低档")

	userInstruments3202Emit(t, "DETAIL_LIST_PRICING_EQUAL", userInstruments3202Bool(userDetailRaw == userListRaw))
	userInstruments3202Emit(t, "USER_PUBLIC_PRICING_EQUAL",
		userInstruments3202Bool(publicListRaw == userListRaw && publicDetailRaw == userListRaw))
	userInstruments3202Emit(t, "USER_DAILY_EQ_PUBLIC_MIN", userInstruments3202Bool(userDaily == publicMin))
	userInstruments3202Emit(t, "PUBLIC_MIN_TIER", userInstruments3202Yuan(publicMin))
}

// R3：排序价与展示价同源（快照序 b→a，计算序 a→b）。
func TestUserInstrumentsPricingR3_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)

	baseA := int64(100000) // 1000 元 → 展示 600
	baseB := int64(200000) // 2000 元 → 展示 1200
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202SortA, TenantID: userInstruments3202Tenant, SN: "SORT-A",
		BaseDailyRate: &baseA, Pricing: `{"daily_rent":900,"tiers":[{"days_max":30,"daily_rate":900}]}`,
	})
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202SortB, TenantID: userInstruments3202Tenant, SN: "SORT-B",
		BaseDailyRate: &baseB, Pricing: `{"daily_rent":205,"tiers":[{"days_max":30,"daily_rate":205}]}`,
	})
	// 无 base：只有快照 tiers，无法解析价格 → 必须排在末位。
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202SortN, TenantID: userInstruments3202Tenant, SN: "SORT-N",
		Pricing: `{"tiers":[{"days_max":30,"daily_rate":7}]}`,
	})

	resp, _ := userInstruments3202GetList(t, router, "sort=price&pageSize=100")
	require.Equal(t, 3, len(resp.Data.List))

	posA := userInstruments3202IndexByID(t, resp, userInstruments3202SortA)
	posB := userInstruments3202IndexByID(t, resp, userInstruments3202SortB)
	posN := userInstruments3202IndexByID(t, resp, userInstruments3202SortN)

	require.Equal(t, 0, posA, "计算序：600 元的 sort-a 必须第一（快照 900 会排后）")
	require.Equal(t, 1, posB, "计算序：1200 元的 sort-b 必须第二（快照 205 会排第一）")
	require.Equal(t, 2, posN, "无价乐器必须排末位")
	require.Equal(t, 600.0, userInstruments3202Number(t, pricing3181ItemByID(t, resp, userInstruments3202SortA)["daily_rent"]))
	require.Equal(t, 1200.0, userInstruments3202Number(t, pricing3181ItemByID(t, resp, userInstruments3202SortB)["daily_rent"]))
	require.Equal(t, 0.0, userInstruments3202Number(t, pricing3181ItemByID(t, resp, userInstruments3202SortN)["daily_rent"]))

	// 负例：若顺序由快照 daily_rent（205 → 900）决定，sort-b 会在位置 0。
	snapshotLeak := posB == 0
	require.False(t, snapshotLeak, "排序仍由快照 daily_rent 决定")

	userInstruments3202Emit(t, "SORT_POS_A", strconv.Itoa(posA))
	userInstruments3202Emit(t, "SORT_POS_B", strconv.Itoa(posB))
	userInstruments3202Emit(t, "SORT_POS_N", strconv.Itoa(posN))
	userInstruments3202Emit(t, "SNAPSHOT_SORT_LEAK", userInstruments3202Bool(snapshotLeak))
	userInstruments3202Emit(t, "NO_PRICE_LAST", userInstruments3202Bool(posN == len(resp.Data.List)-1))
}

// R4：商户配置变更即时生效（乐器行零写入，列表与详情同时生效）。
func TestUserInstrumentsPricingR4_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)
	pricing3181SeedConfig(t, db, userInstruments3202Tenant, `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":40}]}`)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB117, TenantID: userInstruments3202Tenant, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})

	rowBefore := pricing3181InstrumentRowSnapshot(t, db, userInstruments3202CB117)
	listBefore, _ := userInstruments3202GetList(t, router, "pageSize=100")
	before := userInstruments3202Number(t, pricing3181ItemByID(t, listBefore, userInstruments3202CB117)["daily_rent"])
	detailBefore := userInstruments3202Number(t, userInstruments3202GetDetail(t, router, userInstruments3202CB117).Data["daily_rent"])
	require.Equal(t, 1200.0, before)
	require.Equal(t, 1200.0, detailBefore)

	// 仅测试库：长期档 40% → 30%。
	require.NoError(t, db.Model(&models.MerchantPricingConfig{}).
		Where("tenant_id = ?", userInstruments3202Tenant).
		Update("config", `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":30}]}`).Error)

	listAfter, _ := userInstruments3202GetList(t, router, "pageSize=100")
	after := userInstruments3202Number(t, pricing3181ItemByID(t, listAfter, userInstruments3202CB117)["daily_rent"])
	detailAfter := userInstruments3202Number(t, userInstruments3202GetDetail(t, router, userInstruments3202CB117).Data["daily_rent"])
	require.Equal(t, 1400.0, after, "配置改动必须即时影响列表价")
	require.Equal(t, 1400.0, detailAfter, "配置改动必须即时影响详情价")

	rowAfter := pricing3181InstrumentRowSnapshot(t, db, userInstruments3202CB117)
	touched := rowAfter != rowBefore
	require.False(t, touched, "读路径不得写入乐器行")

	userInstruments3202Emit(t, "CONFIG_HOT_BEFORE", userInstruments3202Yuan(before))
	userInstruments3202Emit(t, "CONFIG_HOT_AFTER", userInstruments3202Yuan(after))
	userInstruments3202Emit(t, "INSTRUMENT_ROW_TOUCHED", userInstruments3202Bool(touched))
}

// R5：手工值权威 + 周/月租按档位派生（删除硬编码 0.9 / 0.8）。
func TestUserInstrumentsPricingR5_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)
	pricing3181SeedConfig(t, db, userInstruments3202Tenant, defaultMerchantPricingConfigJSON)

	base := int64(200000)
	zeroDeposit := int64(0)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB117, TenantID: userInstruments3202Tenant, SN: "MANUAL",
		BaseDailyRate: &base, Deposit: &zeroDeposit,
		Pricing:         `{"shipping_fee":9,"overdue_daily_fee":7}`,
		PricingOverride: `{"overdue_daily_fee":33}`,
	})

	detail := userInstruments3202GetDetail(t, router, userInstruments3202CB117)
	pricing := pricing3181Pricing(t, detail.Data)

	deposit := userInstruments3202Number(t, pricing["deposit"])
	overdue := userInstruments3202Number(t, pricing["overdue_daily_fee"])
	shipping := userInstruments3202Number(t, pricing["shipping_fee"])
	weekly := userInstruments3202Number(t, detail.Data["weekly_rent"])
	monthly := userInstruments3202Number(t, detail.Data["monthly_rent"])

	require.Equal(t, 0.0, deposit, "显式零押金不得被派生值覆盖")
	require.Equal(t, 33.0, overdue, "pricing_overrides.overdue_daily_fee 优先于快照")
	require.Equal(t, 9.0, shipping, "pricing.shipping_fee 手工值保留")
	require.Equal(t, 14000.0, weekly, "7 天档日租 2000 × 7")
	require.Equal(t, 60000.0, monthly, "30 天档日租 2000 × 30")

	// 负例：旧口径 daily×7×0.9 = 12600 / daily×30×0.8 = 48000 都不得出现。
	require.NotEqual(t, 12600.0, weekly, "weekly_rent 仍按硬编码 0.9 派生")
	require.NotEqual(t, 48000.0, monthly, "monthly_rent 仍按硬编码 0.8 派生")

	userInstruments3202Emit(t, "MANUAL_DEPOSIT", userInstruments3202Yuan(deposit))
	userInstruments3202Emit(t, "MANUAL_OVERDUE", userInstruments3202Yuan(overdue))
	userInstruments3202Emit(t, "MANUAL_SHIPPING", userInstruments3202Yuan(shipping))
	userInstruments3202Emit(t, "TIER_WEEKLY", userInstruments3202Yuan(weekly))
	userInstruments3202Emit(t, "TIER_MONTHLY", userInstruments3202Yuan(monthly))
}

// R6：已创建订单价格冻结——读列表 / 详情不写订单。
func TestUserInstrumentsPricingR6_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)
	pricing3181SeedConfig(t, db, userInstruments3202Tenant, defaultMerchantPricingConfigJSON)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB117, TenantID: userInstruments3202Tenant, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})

	buyerID := uuid.New().String()
	require.NoError(t, db.Clauses(clause.OnConflict{DoNothing: true}).Create(&models.User{
		ID: buyerID, TenantID: userInstruments3202Tenant, OrgID: userInstruments3202Tenant, Status: "active",
	}).Error)

	breakdown := `{"base_daily_rent":200000,"final_daily_rent":120000,"total_rent":120000}`
	require.NoError(t, db.Create(&models.Order{
		ID:               uuid.New().String(),
		TenantID:         userInstruments3202Tenant,
		OrgID:            userInstruments3202Tenant,
		UserID:           buyerID,
		InstrumentID:     userInstruments3202CB117,
		Level:            "entry",
		LeaseTerm:        30,
		MonthlyRent:      models.FromYuan(1200),
		Status:           "reserved",
		PricingBreakdown: &breakdown,
	}).Error)

	snapshot := func() string {
		var order models.Order
		require.NoError(t, db.Where("instrument_id = ?", userInstruments3202CB117).First(&order).Error)
		value := ""
		if order.PricingBreakdown != nil {
			value = *order.PricingBreakdown
		}
		return fmt.Sprintf("%s|%s", value, order.UpdatedAt.UTC().Format(time.RFC3339Nano))
	}
	before := snapshot()

	require.NoError(t, db.Model(&models.MerchantPricingConfig{}).
		Where("tenant_id = ?", userInstruments3202Tenant).
		Update("config", `{"deposit_mode":"ratio","deposit_ratio":0.3,"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20},{"days_max":-1,"discount_percent":30}]}`).Error)
	userInstruments3202GetList(t, router, "pageSize=100")
	userInstruments3202GetList(t, router, "sort=price&pageSize=100")
	userInstruments3202GetDetail(t, router, userInstruments3202CB117)

	after := snapshot()
	var orders int64
	require.NoError(t, db.Model(&models.Order{}).Count(&orders).Error)

	require.Equal(t, before, after, "读路径改写了订单 pricing_breakdown")
	require.Equal(t, int64(1), orders, "读路径新增/删除了订单行")

	userInstruments3202Emit(t, "ORDER_SNAPSHOT_UNCHANGED", userInstruments3202Bool(before == after))
	userInstruments3202Emit(t, "ORDERS_WRITTEN", strconv.FormatInt(orders-1, 10))
}

// R7：负例——无 base 的乐器不得借存量快照造出价格，列表不得回吐快照值。
func TestUserInstrumentsPricingR7_3202(t *testing.T) {
	db, router := userInstruments3202Setup(t, userInstruments3202Tenant)

	base := int64(200000)
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202CB117, TenantID: userInstruments3202Tenant, SN: "CB-117",
		BaseDailyRate: &base, Pricing: pricing3181CB117Snapshot,
	})
	// 无 base_daily_rate，快照里仍有 tiers[0].daily_rate = 7（旧快照有价）。
	pricing3181SeedInstrument(t, db, pricing3181Instrument{
		ID: userInstruments3202NoBase, TenantID: userInstruments3202Tenant, SN: "NO-BASE",
		Pricing: `{"tiers":[{"days_max":30,"daily_rate":7}]}`,
	})

	resp, body := userInstruments3202GetList(t, router, "pageSize=100")
	noBase := pricing3181ItemByID(t, resp, userInstruments3202NoBase)
	noBasePricing := pricing3181Pricing(t, noBase)
	noBaseDaily := userInstruments3202Number(t, noBase["daily_rent"])

	require.Equal(t, 0.0, noBaseDaily, "无 base 不得借快照造出 7 元日租")
	require.Empty(t, noBasePricing, "无 base 时 pricing 必须是空对象")

	detail := userInstruments3202GetDetail(t, router, userInstruments3202NoBase)
	require.Equal(t, 0.0, userInstruments3202Number(t, detail.Data["daily_rent"]))
	require.Equal(t, 0.0, userInstruments3202Number(t, detail.Data["weekly_rent"]))
	require.Empty(t, pricing3181Pricing(t, detail.Data))

	leaked := ""
	for _, token := range []string{
		`"daily_rate":135`, `"daily_rate":101.25`, `"daily_rate":114.75`,
		`"tiers":[{"days_max":30,"daily_rate":7}]`,
	} {
		if containsJSONToken(body, token) {
			leaked = token
			break
		}
	}
	require.Empty(t, leaked, "响应体回吐了存量快照值：%s", leaked)

	userInstruments3202Emit(t, "NO_BASE_DAILY", userInstruments3202Yuan(noBaseDaily))
	userInstruments3202Emit(t, "NO_BASE_PRICING_EMPTY", userInstruments3202Bool(len(noBasePricing) == 0))
	userInstruments3202Emit(t, "SNAPSHOT_PRICE_LEAK", userInstruments3202Bool(leaked != ""))
}
