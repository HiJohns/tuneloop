package handlers

// #3396 契约测试：GET /api/user/instruments 的 Count/Find 查询错误必须 fail-closed。
//
// 修前形态（负例，legacy canary）：`Count` / `Find` 的 `.Error` 被丢弃 →
// 200 + 空列表 + total=0，把「数据源故障」伪装成「店里没有这个乐器」。
// 与 #3222 收口的「参数写错伪装成空列表」同型，本用例把 DB 错误路径锁死。
//
// 覆盖 Accepted Plan 矩阵行 R1–R3：
//   R1 Count 失败 → 500/50000「统计乐器数量失败」+ 日志含 tenant/查询参数；
//      同一 mock 上复刻修前两句得到 200 + total=0 + 空列表（canary）。
//   R2 Find 失败 → 500/50000「查询乐器列表失败」；Count 成功（ExpectationsWereMet
//      证明失败点确实在 Find，不是 Count）。
//   R3 正常路径不回归 → 200/20000 + list + total（真实一次性测试库）。
//
// R1/R2 用 sqlmock（与 instrument_import_test.go 同装配），R3 用 testfixtures
// 真实库；不可达时 GetTestDB 直接 Fatal（禁止 skip 假绿）。
//
// token 唯一源是 docs/evidence/3396/plan.md 的 `## Evidence Contract`；本文件只
// 输出 `USER3396_TOKEN <KEY>=<VALUE>`，runner 用 contract-tokens.sh --checklist 取。
//
// fixture-guard:allow-conn -- R1/R2 需要确定性注入 DB 读失败（sqlmock 的
// `sql.DB` 由内存 mock 驱动，不建立真实连接、不读 DSN/DNS），testfixtures 的
// 一次性真库句柄无法注入 error；全局 DB 仍经 testutil.SetDB 替换，R3 走
// testfixtures.SetupTestDB。故仅此文件允许直接 `sqlmock.New()` + `gorm.Open`。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/DATA-DOG/go-sqlmock"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/driver/postgres"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

const (
	userInstruments3396Path     = "/api/user/instruments?page=1&pageSize=10&sort=price&search=violin"
	userInstruments3396Happy    = "/api/user/instruments?page=1&pageSize=10&sort=price"
	userInstruments3396CountMsg = "统计乐器数量失败"
	userInstruments3396FindMsg  = "查询乐器列表失败"
)

type userInstruments3396Response struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		List  []map[string]interface{} `json:"list"`
		Total int64                    `json:"total"`
	} `json:"data"`
}

func emitUserInstruments3396(t *testing.T, key string, value interface{}) {
	t.Helper()
	t.Logf("USER3396_TOKEN %s=%v", key, value)
}

func boolToInt3396(v bool) int {
	if v {
		return 1
	}
	return 0
}

// setupUserInstruments3396Mock 挂载真实 GET /api/user/instruments 路由，DB 由 sqlmock
// 驱动（确定性注入 Count/Find 失败），租户上下文与生产 authRequired 组同装配。
func setupUserInstruments3396Mock(t *testing.T, tenantID string) (*gin.Engine, sqlmock.Sqlmock, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)

	sqlDB, mock, err := sqlmock.New()
	require.NoError(t, err)
	t.Cleanup(func() { _ = sqlDB.Close() })

	db, err := gorm.Open(postgres.New(postgres.Config{
		Conn:       sqlDB,
		DriverName: "postgres",
	}), &gorm.Config{})
	require.NoError(t, err)
	testutil.SetDB(t, db)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", NewUserRentalHandler().ListInstruments)
	return router, mock, db
}

// setupUserInstruments3396Real 挂载同一路由，DB 为一次性测试库（R3 成功路径）。
func setupUserInstruments3396Real(t *testing.T, tenantID string) (*gin.Engine, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)

	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	testfixtures.SeedTenantFK(t, db, tenantID)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", NewUserRentalHandler().ListInstruments)
	return router, db
}

func callUserInstruments3396(t *testing.T, router *gin.Engine, path string) (int, string, userInstruments3396Response) {
	t.Helper()
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	router.ServeHTTP(w, req)

	var resp userInstruments3396Response
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, w.Body.String(), resp
}

// captureLog3396 捕获 handler 的 log.Printf（诊断只进日志，不进响应体）。
func captureLog3396(t *testing.T) *bytes.Buffer {
	t.Helper()
	buf := &bytes.Buffer{}
	prevWriter := log.Writer()
	prevFlags := log.Flags()
	log.SetOutput(buf)
	log.SetFlags(0)
	t.Cleanup(func() {
		log.SetOutput(prevWriter)
		log.SetFlags(prevFlags)
	})
	return buf
}

// legacyListInstruments3396 复刻修前 ListInstruments 的两句（Count/Find 丢弃 error）：
// 同一 DB 故障下仍写出 200 + 空列表 + total=0。canary 只证明断言集能判别修前形态，
// 不替代正式路径（handler 经真实路由返回 500）的证据。
func legacyListInstruments3396(db *gorm.DB, tenantID string) (int, int64, int) {
	query := db.Model(&models.Instrument{}).
		Where("tenant_id = ? AND stock_status = ?", tenantID, "available")

	var total int64
	query.Session(&gorm.Session{}).Count(&total)

	var instruments []models.Instrument
	query.Offset(0).Limit(10).Find(&instruments)

	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": instruments, "total": total},
	})
	return w.Code, total, len(instruments)
}

// TestUserInstruments3396CountFail —— R1。
func TestUserInstruments3396CountFail(t *testing.T) {
	tenantID := uuid.New().String()
	router, mock, db := setupUserInstruments3396Mock(t, tenantID)
	logBuf := captureLog3396(t)

	// pricing config 读失败容忍（WARN 降级，Decision Lock D4 / #3202 D7），随后 Count 失败。
	mock.ExpectQuery(`SELECT (.+) FROM "merchant_pricing_configs"`).
		WillReturnError(errors.New("pricing config unavailable"))
	mock.ExpectQuery(`SELECT count\(\*\) FROM "instruments"`).
		WillReturnError(errors.New("db down: count instruments"))

	status, body, resp := callUserInstruments3396(t, router, userInstruments3396Path)

	emitUserInstruments3396(t, "R1_COUNT_HTTP", status)
	emitUserInstruments3396(t, "R1_COUNT_CODE", resp.Code)
	emitUserInstruments3396(t, "R1_COUNT_MSG_HIT", boolToInt3396(resp.Message == userInstruments3396CountMsg))
	listAbsent := !strings.Contains(body, `"list"`) && !strings.Contains(body, `"data"`)
	emitUserInstruments3396(t, "R1_COUNT_LIST_ABSENT", boolToInt3396(listAbsent))

	logged := logBuf.String()
	require.Contains(t, logged, "count instruments failed", "诊断日志必须写明失败的查询")
	require.Contains(t, logged, "tenant="+tenantID, "诊断日志必须含 tenant_id")
	require.Contains(t, logged, "pageSize=10", "诊断日志必须含查询参数")
	emitUserInstruments3396(t, "R1_COUNT_LOG_TENANT", boolToInt3396(
		strings.Contains(logged, "count instruments failed") && strings.Contains(logged, "tenant="+tenantID)))

	assert.Equal(t, http.StatusInternalServerError, status)
	assert.Equal(t, 50000, resp.Code)
	assert.Equal(t, userInstruments3396CountMsg, resp.Message)

	// legacy canary：同一 sqlmock DB 上复刻修前形态（丢弃 error）仍得到 200+空+total=0。
	mock.ExpectQuery(`SELECT count\(\*\) FROM "instruments"`).
		WillReturnError(errors.New("db down: count instruments"))
	mock.ExpectQuery(`SELECT \* FROM "instruments"`).
		WillReturnError(errors.New("db down: find instruments"))
	legacyStatus, legacyTotal, legacyLen := legacyListInstruments3396(db, tenantID)
	emitUserInstruments3396(t, "R1_COUNT_LEGACY_200_EMPTY", boolToInt3396(
		legacyStatus == http.StatusOK && legacyTotal == 0 && legacyLen == 0))
	assert.Equal(t, http.StatusOK, legacyStatus, "canary 必须复现修前的 200")
	assert.Equal(t, int64(0), legacyTotal, "canary 必须复现 total=0")
	assert.Equal(t, 0, legacyLen, "canary 必须复现空列表")

	require.NoError(t, mock.ExpectationsWereMet())
}

// TestUserInstruments3396FindFail —— R2。
func TestUserInstruments3396FindFail(t *testing.T) {
	tenantID := uuid.New().String()
	router, mock, _ := setupUserInstruments3396Mock(t, tenantID)
	logBuf := captureLog3396(t)

	mock.ExpectQuery(`SELECT (.+) FROM "merchant_pricing_configs"`).
		WillReturnError(errors.New("pricing config unavailable"))
	mock.ExpectQuery(`SELECT count\(\*\) FROM "instruments"`).
		WillReturnRows(sqlmock.NewRows([]string{"count"}).AddRow(3))
	mock.ExpectQuery(`SELECT \* FROM "instruments"`).
		WillReturnError(errors.New("db down: query instruments"))

	status, body, resp := callUserInstruments3396(t, router, userInstruments3396Path)

	emitUserInstruments3396(t, "R2_FIND_HTTP", status)
	emitUserInstruments3396(t, "R2_FIND_CODE", resp.Code)
	emitUserInstruments3396(t, "R2_FIND_MSG_HIT", boolToInt3396(resp.Message == userInstruments3396FindMsg))
	listAbsent := !strings.Contains(body, `"list"`) && !strings.Contains(body, `"data"`)
	emitUserInstruments3396(t, "R2_FIND_LIST_ABSENT", boolToInt3396(listAbsent))

	logged := logBuf.String()
	require.Contains(t, logged, "query instruments failed")
	require.Contains(t, logged, "tenant="+tenantID)
	emitUserInstruments3396(t, "R2_FIND_LOG_TENANT", boolToInt3396(
		strings.Contains(logged, "query instruments failed") && strings.Contains(logged, "tenant="+tenantID)))

	assert.Equal(t, http.StatusInternalServerError, status)
	assert.Equal(t, 50000, resp.Code)
	assert.Equal(t, userInstruments3396FindMsg, resp.Message)

	// Count 期望已被消费（total=3）→ 证明失败点定位在 Find，不是 Count。
	err := mock.ExpectationsWereMet()
	emitUserInstruments3396(t, "R2_COUNT_OK", boolToInt3396(err == nil))
	require.NoError(t, err)
}

// TestUserInstruments3396HappyPath —— R3。
func TestUserInstruments3396HappyPath(t *testing.T) {
	tenantID := uuid.New().String()
	router, db := setupUserInstruments3396Real(t, tenantID)

	require.NoError(t, db.Create(&models.Instrument{
		ID:          uuid.New().String(),
		TenantID:    tenantID,
		SN:          "SN-3396-HAPPY",
		StockStatus: "available",
		Pricing:     "{}",
	}).Error)

	status, _, resp := callUserInstruments3396(t, router, userInstruments3396Happy)

	emitUserInstruments3396(t, "R3_HAPPY_HTTP", status)
	emitUserInstruments3396(t, "R3_HAPPY_CODE", resp.Code)
	emitUserInstruments3396(t, "R3_HAPPY_LIST_LEN", len(resp.Data.List))
	emitUserInstruments3396(t, "R3_HAPPY_TOTAL", resp.Data.Total)

	assert.Equal(t, http.StatusOK, status)
	assert.Equal(t, 20000, resp.Code)
	require.Len(t, resp.Data.List, 1)
	assert.Equal(t, int64(1), resp.Data.Total)
}
