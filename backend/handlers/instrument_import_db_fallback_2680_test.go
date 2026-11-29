package handlers

// #2680 回归：导出/导入 handler 依赖 c.Get("db")，生产恒 500。
//
// 生产从不 c.Set("db", …)（main.go 只在启动期 database.SetDB(db) 安装全局连接），
// 而既有用例全部由中间件手工 c.Set("db", db) 注入 —— 单测全绿、生产恒 500。
// 本文件的 router **故意不注入 db**，与生产入口同形，用来锁死「未注入时必须 200」。
//
// 红绿口径（#2680 D5）：同一 fixture 下
//   - 旧门（仅 c.Get("db")）必然不命中 → 修复前返回 500（RED_LEGACY_GATE_500=1）；
//   - 新门 handlerDB（注入 → 全局兜底）返回 200 且真实读写库。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"github.com/xuri/excelize/v2"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// exportFields2680 与 issue 报告的 7 列一致（含三列价格，用于同时覆盖 canSeeExportPriceFields）。
const exportFields2680 = "sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status"

func boolToken2680(b bool) int {
	if b {
		return 1
	}
	return 0
}

// tok2680 把测量值打成行首 `KEY=VALUE`（scripts/verify-2680.sh 用 grep -qxF 精确断言，
// 与 #2674 证据口径一致：t.Logf 的缩进/文件前缀会被 -v 包装，不适合机械断言）。
func tok2680(format string, args ...interface{}) {
	fmt.Printf(format+"\n", args...)
}

// seedExport2680 在隔离测试库建 1 个租户 + 1 个分类 + 1 台乐器。
func seedExport2680(t *testing.T) string {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)

	cat := models.Category{ID: uuid.NewString(), TenantID: tenantID, Name: "大提琴2680"}
	require.NoError(t, db.Create(&cat).Error)

	inst := models.Instrument{
		ID:             uuid.NewString(),
		TenantID:       tenantID,
		CategoryID:     &cat.ID,
		CategoryName:   cat.Name,
		SN:             "EXP-2680-A",
		StockStatus:    "available",
		Pricing:        `{"daily_rent":100}`,
		Images:         "[]",
		Specifications: "{}",
		Properties:     "{}",
	}
	require.NoError(t, db.Create(&inst).Error)
	return tenantID
}

// productionLikeRouter2680 构造与生产同形的 router：只注入身份（租户/角色），
// **不注入** c.Set("db", …) —— 生产同样没有 db 注入中间件。
func productionLikeRouter2680(tenantID string, register func(*gin.Engine)) *gin.Engine {
	actor := testutil.TestActor{TenantID: tenantID, UserID: uuid.NewString(), Role: "ADMIN"}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	register(r)
	return r
}

func parseExportXlsx2680(t *testing.T, body []byte) ([]string, map[string]map[string]string) {
	t.Helper()
	f, err := excelize.OpenReader(bytes.NewReader(body))
	require.NoError(t, err)
	defer func() { _ = f.Close() }()

	sheet := f.GetSheetName(f.GetActiveSheetIndex())
	matrix, err := f.GetRows(sheet)
	require.NoError(t, err)
	require.NotEmpty(t, matrix, "导出必须含表头")

	fields := strings.Split(exportFields2680, ",")
	rows := map[string]map[string]string{}
	for _, row := range matrix[1:] {
		if len(row) == 0 {
			continue
		}
		rec := map[string]string{}
		for i, field := range fields {
			if i < len(row) {
				rec[field] = row[i]
			}
		}
		rows[rec["sn"]] = rec
	}
	return matrix[0], rows
}

// TestExportInstrumentsWithoutDBInjection2680 = R1：未注入 db 时导出 7 列必须 200。
func TestExportInstrumentsWithoutDBInjection2680(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID := seedExport2680(t)
	// 前置：全局连接已由 testfixtures.GetTestDB 安装（等价生产 main.go 的 database.SetDB）
	require.NotNil(t, database.GetDBOrNil(), "全局连接必须已安装")

	r := productionLikeRouter2680(tenantID, func(r *gin.Engine) {
		r.GET("/api/instruments/export", ExportInstruments)
	})

	w := httptest.NewRecorder()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/instruments/export?fields="+exportFields2680, nil))
	body := w.Body.Bytes()

	tok2680("EXPORT_HTTP=%d", w.Code)
	tok2680("BODY_BYTES_GT_0=%d", boolToken2680(len(body) > 0))
	tok2680("NO_50001=%d", boolToken2680(!bytes.Contains(body, []byte("50001"))))
	require.Equal(t, http.StatusOK, w.Code, "未注入 db 时导出必须 200（修复前为 500/50001）; body=%s", string(body))
	require.Equal(t, "application/octet-stream", w.Header().Get("Content-Type"))

	headers, rows := parseExportXlsx2680(t, body)
	tok2680("HEADER_COLS=%d", len(headers))
	tok2680("HEADER_JOINED=%s", strings.Join(headers, "|"))
	tok2680("ROWS_GE_1=%d", boolToken2680(len(rows) >= 1))
	require.Len(t, headers, 7, "7 列导出：表头列数必须为 7")
	require.Equal(t, []string{"识别码", "分类名称", "级别", "日租金", "押金", "逾期租金", "状态"}, headers)
	require.Contains(t, rows, "EXP-2680-A", "导出行必须来自本租户 fixture")
	tok2680("ROW_SN=%s", "EXP-2680-A")
	tok2680("ROW_DAILY_RATE=%s", rows["EXP-2680-A"]["daily_rate"])

	// 红样本：同一 fixture 下旧门（仅 c.Get("db")）必然不命中 —— 即修复前的 500 分支。
	legacyCtx, _ := gin.CreateTestContext(httptest.NewRecorder())
	legacyCtx.Request = httptest.NewRequest(http.MethodGet, "/api/instruments/export", nil)
	_, legacyExists := legacyCtx.Get("db")
	tok2680("RED_LEGACY_GATE_500=%d", boolToken2680(!legacyExists))
	require.False(t, legacyExists, `反例前提：未注入 db 时旧门 c.Get("db") 必不命中（修复前此处返回 500）`)
}

// buildImportXlsx2680 生成 1 行合法导入文件（识别码必填）。
func buildImportXlsx2680(t *testing.T, sn string) []byte {
	t.Helper()
	f := excelize.NewFile()
	sheet := f.GetSheetName(0)
	headers := []string{"识别码", "分类名称", "级别", "状态"}
	for i, h := range headers {
		cell, err := excelize.CoordinatesToCellName(i+1, 1)
		require.NoError(t, err)
		require.NoError(t, f.SetCellValue(sheet, cell, h))
	}
	row := []interface{}{sn, "钢琴2680", "entry", "available"}
	for i, v := range row {
		cell, err := excelize.CoordinatesToCellName(i+1, 2)
		require.NoError(t, err)
		require.NoError(t, f.SetCellValue(sheet, cell, v))
	}
	var buf bytes.Buffer
	require.NoError(t, f.Write(&buf))
	return buf.Bytes()
}

// TestImportInstrumentsWithoutDBInjection2680 = R2：未注入 db 时导入必须跑通并真实写库。
func TestImportInstrumentsWithoutDBInjection2680(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID := seedExport2680(t)
	db := testfixtures.GetTestDB(t)

	const sn = "IMP-2680-A"
	body, contentType := createMultipartFormFile(t, "import-2680.xlsx", buildImportXlsx2680(t, sn))

	r := productionLikeRouter2680(tenantID, func(r *gin.Engine) {
		r.POST("/api/instruments/import", ImportInstruments)
	})

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/instruments/import", body)
	req.Header.Set("Content-Type", contentType)
	r.ServeHTTP(w, req)

	respBody := w.Body.Bytes()
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(respBody, &resp))

	tok2680("IMPORT_HTTP=%d", w.Code)
	tok2680("IMPORT_CODE=%v", resp["code"])
	tok2680("NO_50001=%d", boolToken2680(!bytes.Contains(respBody, []byte("50001"))))
	data, _ := resp["data"].(map[string]interface{})
	if data != nil {
		tok2680("IMPORT_SUCCESS=%v", data["success"])
		tok2680("IMPORT_FAILED=%v", data["failed"])
	}
	require.Equal(t, http.StatusOK, w.Code, "未注入 db 时导入必须 200（修复前为 500/50001）; body=%s", string(respBody))
	require.Equal(t, float64(20000), resp["code"])
	require.NotNil(t, data, "导入响应必须含 data")
	require.Equal(t, float64(1), data["success"], "1 行必须成功导入")
	require.Equal(t, float64(0), data["failed"])

	// 真实写库 = 证明用的确实是全局连接（不是空连接/被吞掉）
	var count int64
	require.NoError(t, db.Model(&models.Instrument{}).
		Where("tenant_id = ? AND sn = ?", tenantID, sn).Count(&count).Error)
	tok2680("DB_ROW_SN=%d", boolToken2680(count == 1))
	require.EqualValues(t, 1, count, "导入必须真实落库")
}

// TestHandlerDBUnavailable500WithLog2680 = R4：连接真不可用时必须 500/50001 且**有日志**。
func TestHandlerDBUnavailable500WithLog2680(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID := seedExport2680(t)

	prev := database.GetDBOrNil()
	t.Cleanup(func() { database.SetDB(prev) })
	database.SetDB(nil)

	var buf bytes.Buffer
	prevWriter := log.Writer()
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(prevWriter) })

	// (a) 导出
	exportRouter := productionLikeRouter2680(tenantID, func(r *gin.Engine) {
		r.GET("/api/instruments/export", ExportInstruments)
	})
	w := httptest.NewRecorder()
	exportRouter.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/api/instruments/export?fields="+exportFields2680, nil))
	tok2680("EXPORT_500=%d", boolToken2680(w.Code == http.StatusInternalServerError))
	tok2680("EXPORT_CODE_50001=%d", boolToken2680(bytes.Contains(w.Body.Bytes(), []byte("50001"))))
	require.Equal(t, http.StatusInternalServerError, w.Code)
	require.Contains(t, w.Body.String(), "50001")

	// (b) 导入（带上合法文件与租户，才能走到取连接分支）
	importBody, contentType := createMultipartFormFile(t, "import-2680-nodb.xlsx", buildImportXlsx2680(t, "IMP-2680-NODB"))
	importRouter := productionLikeRouter2680(tenantID, func(r *gin.Engine) {
		r.POST("/api/instruments/import", ImportInstruments)
	})
	w2 := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/instruments/import", importBody)
	req.Header.Set("Content-Type", contentType)
	importRouter.ServeHTTP(w2, req)
	tok2680("IMPORT_500=%d", boolToken2680(w2.Code == http.StatusInternalServerError))
	tok2680("IMPORT_CODE_50001=%d", boolToken2680(bytes.Contains(w2.Body.Bytes(), []byte("50001"))))
	require.Equal(t, http.StatusInternalServerError, w2.Code)
	require.Contains(t, w2.Body.String(), "50001")

	logged := buf.String()
	tok2680("LOG_HIT=%d", boolToken2680(strings.Contains(logged, "database connection unavailable")))
	tok2680("LOG_LINES_GE_2=%d", boolToken2680(strings.Count(logged, "database connection unavailable") >= 2))
	require.Contains(t, logged, "database connection unavailable", "禁止无日志 500")
	require.GreaterOrEqual(t, strings.Count(logged, "database connection unavailable"), 2,
		"两个 handler 都必须记日志")
}
