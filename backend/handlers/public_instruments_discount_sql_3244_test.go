package handlers

// #3244：价格排序 SQL 的商户折扣绑定参数缺少显式类型。
//
// 缺陷形态：`(CASE instruments.tenant_id WHEN ? THEN ? ... ELSE ? END)::numeric`
// 的 `THEN ? / ELSE ?` 值槽没有类型上下文。预生产/生产走 pgx **extended protocol**
// （`default_query_exec_mode=cache_statement`），PG 把这两个槽推断成 `text`，绑定
// `int` 折扣时编码失败：
//
//	failed to encode args[1]: unable to encode 0 into text format for text (OID 25)
//
// 为什么既有测试看不见：`backend/handlers/main_test.go` 的 `TestMain` 全局设置
// `TUNELOOP_DB_SIMPLE_PROTOCOL=1`，参数按文本内联发送，类型推断问题不存在。测试
// 协议 harness 的通用改造由 #3245 跟踪，本文件只在用例内换入扩展协议连接。
//
// 断言 token 以 `DISC3244_TOKEN <name>=<value>` 形式 t.Logf 输出，由
// `scripts/verify-3244.sh` 逐项断言（缺 token 视为失败）。

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	gormPostgres "gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/testutil"
)

const (
	disc3244TokenPrefix = "DISC3244_TOKEN "
	// extendedQueryExecMode3244 是生产默认的 pgx 查询模式（= extended protocol，
	// 语句预编译后按 OID 编码参数）。pgx v5.6.0 没有 `extended` 字面值。
	extendedQueryExecMode3244 = "cache_statement"
	// encodeErrorFragment3244 是 pgx 在参数无法按推断类型编码时给出的稳定片段。
	encodeErrorFragment3244 = "unable to encode"
)

func disc3244Emit(t *testing.T, name, value string) {
	t.Helper()
	t.Logf("%s%s=%s", disc3244TokenPrefix, name, value)
}

func disc3244BoolToken(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

// extendedDSN3244 复用测试库连接参数（`database.LoadConfig()` 读的是 TestMain
// 设置好的隔离测试库），显式追加 cache_statement，**不**继承全局 simple protocol。
func extendedDSN3244(t *testing.T) string {
	t.Helper()
	cfg := database.LoadConfig()
	require.NotEmpty(t, cfg.DBName, "测试库名不能为空")
	dsn := fmt.Sprintf("host=%s port=%s user=%s password=%s dbname=%s sslmode=%s default_query_exec_mode=%s",
		cfg.Host, cfg.Port, cfg.User, cfg.Password, cfg.DBName, cfg.SSLMode, extendedQueryExecMode3244)
	require.Contains(t, dsn, "default_query_exec_mode="+extendedQueryExecMode3244)
	// 生效性由「未 cast 表达式必须 encode 失败」功能证明：simple protocol 下
	// 参数按字面量内联，同一表达式不会失败，因此该断言只在扩展协议连接上成立。
	// TestMain 全局设置 TUNELOOP_DB_SIMPLE_PROTOCOL=1，本 DSN 从零拼装、不读取它。
	require.NotContains(t, dsn, "simple_protocol",
		"扩展协议 DSN 不得继承 TestMain 的 simple protocol 设置")
	return dsn
}

// openExtended3244 打开一条 cache_statement（extended protocol）连接，并在用例
// 结束时关闭；调用方负责用 testutil.SetDB 把它换入全局单例并在 Cleanup 还原。
func openExtended3244(t *testing.T) *gorm.DB {
	t.Helper()
	dsn := extendedDSN3244(t)
	db, err := gorm.Open(gormPostgres.Open(dsn), &gorm.Config{})
	require.NoError(t, err, "扩展协议连接失败（dbname 来自 database.LoadConfig）")
	sqlDB, err := db.DB()
	require.NoError(t, err)
	sqlDB.SetMaxOpenConns(2)
	sqlDB.SetMaxIdleConns(1)
	t.Cleanup(func() { _ = sqlDB.Close() })
	return db
}

// discountCase3244Uncast 复现 #3244 之前的表达式文本：去掉值槽的显式 cast，
// 其他 cast（`->>` 数值转换等）保持不变。
func discountCase3244Uncast(caseSQL string) string {
	uncast := strings.ReplaceAll(caseSQL, "?::uuid", "?")
	return strings.ReplaceAll(uncast, "?::numeric", "?")
}

// TestDiscountCaseSQLText3244：生成的 SQL 文本必须带显式类型；空折扣集不得生成
// 没有 WHEN 分支的非法 CASE。
func TestDiscountCaseSQLText3244(t *testing.T) {
	discounts := map[string]int{
		sort3181TenantIDs["TA"]: 0,
		sort3181TenantIDs["TB"]: 25,
	}
	caseSQL, vars := publicInstrumentDiscountCaseSQL(discounts)

	castOK := strings.Count(caseSQL, "WHEN ?::uuid THEN ?::numeric") == len(discounts) &&
		strings.HasSuffix(caseSQL, "ELSE ?::numeric END)::numeric") &&
		!strings.Contains(caseSQL, "WHEN ? THEN ?") &&
		!strings.Contains(caseSQL, "ELSE ? END")
	require.Len(t, vars, len(discounts)*2+1, "参数顺序/数量必须保持不变（tenant, discount ... default）")
	require.Equal(t, sort3181TenantIDs["TA"], vars[0], "租户参数按字典序稳定排列")
	require.Equal(t, sort3181TenantIDs["TB"], vars[2])
	disc3244Emit(t, "SQL_CAST_OK", disc3244BoolToken(castOK))
	require.True(t, castOK, "折扣 CASE 的值参数必须带显式 cast，实际 SQL：%s", caseSQL)

	emptySQL, emptyVars := publicInstrumentDiscountCaseSQL(map[string]int{})
	emptyOK := emptySQL == "(?::numeric)" &&
		len(emptyVars) == 1 &&
		!strings.Contains(emptySQL, "CASE")
	disc3244Emit(t, "SQL_EMPTY_OK", disc3244BoolToken(emptyOK))
	require.True(t, emptyOK, "空折扣集必须退化为单个默认档参数，实际 SQL：%s vars=%v", emptySQL, emptyVars)

	// 展示价 / 排序表达式必须嵌入同一份带 cast 的片段（两处调用方共用）。
	display, displayVars := publicInstrumentDisplayPriceYuanSQLWith(discounts)
	order, orderVars := publicInstrumentPriceSortOrderSQLWith(discounts, PublicInstrumentSortPriceDesc)
	embeddedOK := strings.Contains(display, caseSQL) && strings.Contains(order, caseSQL) &&
		len(displayVars) == len(vars) && len(orderVars) == len(vars)
	require.True(t, embeddedOK, "展示价/排序表达式未复用带 cast 的折扣片段")
}

// TestDiscountCaseSQLRuntime3244：在扩展协议连接上执行折扣表达式（空/非空 map），
// 并用未 cast 的旧表达式做红证明。
func TestDiscountCaseSQLRuntime3244(t *testing.T) {
	// 保证测试库 schema 就绪（instruments 表存在，LIMIT 0 也能触发参数编码）。
	_ = testfixtures.SetupTestDB(t)

	ext := openExtended3244(t)
	disc3244Emit(t, "TEST_PG_MODE", extendedQueryExecMode3244)

	var scratch *float64

	emptySQL, emptyVars := publicInstrumentDiscountCaseSQL(map[string]int{})
	err := ext.Raw("SELECT "+emptySQL+" FROM instruments LIMIT 0", emptyVars...).Scan(&scratch).Error
	emptyOK := err == nil
	disc3244Emit(t, "EXT_EMPTY_OK", disc3244BoolToken(emptyOK))
	require.NoError(t, err, "空折扣集表达式在扩展协议连接上执行失败")

	caseSQL, vars := publicInstrumentDiscountCaseSQL(sort3181DiscountsForRuntime3244())
	err = ext.Raw("SELECT "+caseSQL+" FROM instruments LIMIT 0", vars...).Scan(&scratch).Error
	nonEmptyOK := err == nil
	disc3244Emit(t, "EXT_NONEMPTY_OK", disc3244BoolToken(nonEmptyOK))
	require.NoError(t, err, "非空折扣集表达式在扩展协议连接上执行失败")

	// 红证明：同一条连接上，去掉 cast 的旧表达式必须 encode 失败。simple protocol
	// 下同一表达式不会失败，因此该断言同时证明连接确实是扩展协议。
	uncast := discountCase3244Uncast(caseSQL)
	err = ext.Raw("SELECT "+uncast+" FROM instruments LIMIT 0", vars...).Scan(&scratch).Error
	untypedFails := err != nil && strings.Contains(err.Error(), encodeErrorFragment3244)
	disc3244Emit(t, "EXT_UNTYPED_FAILS", disc3244BoolToken(untypedFails))
	if err == nil {
		t.Fatalf("未 cast 的旧表达式在扩展协议连接上竟然成功：%s", uncast)
	}
	require.True(t, untypedFails, "旧表达式的报错不是参数编码失败：%v", err)
}

// sort3181DiscountsForRuntime3244 用一个固定的两租户折扣集，避开共享夹具的依赖。
func sort3181DiscountsForRuntime3244() map[string]int {
	return map[string]int{
		sort3181TenantIDs["TA"]: 0,
		sort3181TenantIDs["TB"]: 25,
	}
}

// userInstrumentsRouter3244 挂载真实 `GET /api/user/instruments` 并注入租户上下文
// （与生产 authRequired 组一致；#3204 同款装配）。
func userInstrumentsRouter3244(tenantID string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", handler.ListInstruments)
	return router
}

// TestPublicInstrumentsPriceSort3244：扩展协议连接上走真实 handler —— public 两向
// 排序序列与夹具一致，用户端默认 sort=price 不再 500。
func TestPublicInstrumentsPriceSort3244(t *testing.T) {
	router, fx := sort3047Setup(t)

	// #3244 D-6：只在本用例内换入扩展协议连接（t.Cleanup 还原全局单例）。
	ext := openExtended3244(t)
	testutil.SetDB(t, ext)
	disc3244Emit(t, "TEST_PG_MODE", extendedQueryExecMode3244)

	responses := make(map[string]sort3047Response, 2)
	for _, mode := range []string{PublicInstrumentSortPriceAsc, PublicInstrumentSortPriceDesc} {
		responses[mode] = sort3047Get(t, router, "sort="+mode+"&pageSize=100")
	}

	ascIDs := sort3047IDs(responses[PublicInstrumentSortPriceAsc])
	descIDs := sort3047IDs(responses[PublicInstrumentSortPriceDesc])
	ascOK := equalStringSlices(ascIDs, fx.SortModes[PublicInstrumentSortPriceAsc])
	descOK := equalStringSlices(descIDs, fx.SortModes[PublicInstrumentSortPriceDesc])
	disc3244Emit(t, "HANDLER_ASC_OK", disc3244BoolToken(ascOK))
	disc3244Emit(t, "HANDLER_DESC_OK", disc3244BoolToken(descOK))
	require.True(t, ascOK, "price_asc 序列不符\n got=%v\nwant=%v", ascIDs, fx.SortModes[PublicInstrumentSortPriceAsc])
	require.True(t, descOK, "price_desc 序列不符\n got=%v\nwant=%v", descIDs, fx.SortModes[PublicInstrumentSortPriceDesc])

	// 用户端：默认 sort=price 走同一 ORDER BY 表达式（#3202），必须 20000。
	tenantID := sort3181TenantIDs["TA"]
	expectedAvailable := 0
	for _, row := range fx.Rows {
		if row.Tenant == "TA" && row.StockStatus == "available" {
			expectedAvailable++
		}
	}
	require.NotZero(t, expectedAvailable, "夹具缺少租户 TA 的可租行")

	userRouter := userInstrumentsRouter3244(tenantID)
	w := httptest.NewRecorder()
	userRouter.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/user/instruments", nil))
	require.Equal(t, http.StatusOK, w.Code, "用户端列表 HTTP 状态异常：%s", w.Body.String())
	var userResp userInstruments3204Response
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &userResp), "用户端响应不是合法 JSON：%s", w.Body.String())
	userOK := userResp.Code == 20000 && userResp.Data.Total >= int64(expectedAvailable)
	disc3244Emit(t, "HANDLER_USER_OK", disc3244BoolToken(userOK))
	disc3244Emit(t, "HANDLER_USER_TOTAL", strconv.FormatInt(userResp.Data.Total, 10))
	require.Equal(t, 20000, userResp.Code, "用户端默认 sort=price 仍然是 500：%s", w.Body.String())
	require.GreaterOrEqual(t, userResp.Data.Total, int64(expectedAvailable),
		"用户端 total 小于夹具该租户的 available 行数")

	// 红证明：handler 的 ORDER BY 去掉折扣值槽 cast 后，同一连接必须 encode 失败。
	discounts := sort3181Discounts(t, fx)
	orderSQL, orderVars := publicInstrumentPriceSortOrderSQLWith(discounts, PublicInstrumentSortPriceAsc)
	caseSQL, _ := publicInstrumentDiscountCaseSQL(discounts)
	uncastOrder := strings.Replace(orderSQL, caseSQL, discountCase3244Uncast(caseSQL), 1)
	require.NotEqual(t, orderSQL, uncastOrder, "ORDER BY 未包含折扣 CASE，红证明失效")

	var ids []string
	err := ext.Raw("SELECT instruments.id FROM instruments ORDER BY "+uncastOrder, orderVars...).Scan(&ids).Error
	untypedFails := err != nil && strings.Contains(err.Error(), encodeErrorFragment3244)
	disc3244Emit(t, "HANDLER_UNTYPED_FAILS", disc3244BoolToken(untypedFails))
	if err == nil {
		t.Fatalf("未 cast 的 ORDER BY 在扩展协议连接上竟然成功：%s", uncastOrder)
	}
	require.True(t, untypedFails, "未 cast 的 ORDER BY 报错不是参数编码失败：%v", err)
}
