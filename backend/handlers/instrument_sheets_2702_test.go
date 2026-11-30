package handlers

// #2702：导出 / 导入模板必须只含**一个**工作表。
//
// 缺陷形态：`excelize.NewFile()` 已自带默认工作表，代码又 `NewSheet(目标名)`，
// 工作簿变成「空默认表 + 数据表」，用户打开默认落在空表上（看起来像导不出数据）。
// 修复：改名复用默认表（`GetSheetList()[0]` → `SetSheetName`），不新建空表。
//
// 证据行（Accepted Plan R2/R3，负例 R1）：
//   EXPORT_SHEET_COUNT=1              导出工作簿只有 1 张表
//   EXPORT_SHEET_NAME=Instruments     表名即目标名（默认名 Sheet1 已不存在）
//   EXPORT_ACTIVE_SHEET_INDEX=0       打开文件落在唯一的数据表上
//   EXPORT_DATA_ROWS=2 / EXPORT_SNS=CVZ-104,CVZ-105  数据行未被「少写」凑数
//   TEMPLATE_SHEET_COUNT=1            导入模板同样只有 1 张表
//   NEG_OLD_PATTERN_SHEETS=2          旧写法（NewFile+NewSheet）必得 2 张表 → 断言器不盲

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"sort"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	"github.com/xuri/excelize/v2"
)

// TestOldPatternDoubleSheet2702 是**负例/断言器自检**：用缺陷前的写法构造工作簿，
// 断言确实得到 2 张表。若这里得到 1 张表，说明 R2/R3 的「表数 = 1」断言无法捕获本缺陷，
// 证据无效（Accepted Plan R1 `NEG_OLD_PATTERN_SHEETS=2`）。
func TestOldPatternDoubleSheet2702(t *testing.T) {
	f := excelize.NewFile()
	sheetName := "Instruments"
	index, err := f.NewSheet(sheetName)
	require.NoError(t, err)
	f.SetActiveSheet(index)
	defer func() { _ = f.Close() }()

	sheets := f.GetSheetList()
	sheetCount := len(sheets)

	// 旧写法的两个表征：默认空表残留 + 目标表不是唯一表。
	require.Equal(t, 2, sheetCount, "旧写法（NewFile+NewSheet）应产生 2 张表，实际 %v", sheets)
	require.NotEqual(t, []string{"Instruments"}, sheets)
	require.Equal(t, 2, f.GetActiveSheetIndex()+1, "活动表是第二张（默认表为空）")

	t.Logf("NEG_OLD_PATTERN_SHEETS=%d", sheetCount)
	t.Logf("NEG_OLD_PATTERN_SHEET_NAMES=%s", strings.Join(sheets, ","))
}

// TestExportSingleSheet2702 校验生产导出入口 `GET /api/instruments/export` 的
// 工作簿表集合：只有 1 张表、名 `Instruments`、活动表 0、表头/数据行与 fixture 一致。
func TestExportSingleSheet2702(t *testing.T) {
	testfixtures.SetupTestDB(t)
	fx := seedExportFixture2578(t)

	siteActor := testutil.TestActor{
		TenantID: fx.tenantID, OrgID: fx.siteAOrgID, UserID: fx.siteAdmin, Role: "ADMIN",
	}
	router := exportRouter2578(t, siteActor)

	const fields = "fields=sn,category_name,status"
	w := doGet2578(t, router, "/api/instruments/export?"+fields)
	exportHTTP := w.Code
	require.Equal(t, http.StatusOK, exportHTTP, "body=%s", w.Body.String())

	f, err := excelize.OpenReader(bytes.NewReader(w.Body.Bytes()))
	require.NoError(t, err)
	defer func() { _ = f.Close() }()

	sheets := f.GetSheetList()
	require.Len(t, sheets, 1, "导出工作簿只能有 1 张表，实际 %v", sheets)
	require.Equal(t, []string{"Instruments"}, sheets)
	activeIndex := f.GetActiveSheetIndex()
	require.Equal(t, 0, activeIndex, "打开文件应落在唯一的数据表上")

	rows, err := f.GetRows("Instruments")
	require.NoError(t, err)
	require.NotEmpty(t, rows, "导出必须至少含表头行")
	header := strings.Join(rows[0], ",")
	require.Equal(t, "识别码,分类名称,状态", header)

	sns := make([]string, 0, len(rows))
	for _, row := range rows[1:] {
		if len(row) > 0 {
			sns = append(sns, row[0])
		}
	}
	sort.Strings(sns)
	require.Equal(t, []string{"CVZ-104", "CVZ-105"}, sns, "site_admin 只应导出 siteA 的 A+B")

	t.Logf("EXPORT_HTTP=%d", exportHTTP)
	t.Logf("EXPORT_SHEET_COUNT=%d", len(sheets))
	t.Logf("EXPORT_SHEET_NAME=%s", sheets[0])
	t.Logf("EXPORT_ACTIVE_SHEET_INDEX=%d", activeIndex)
	t.Logf("EXPORT_HEADER=%s", header)
	t.Logf("EXPORT_DATA_ROWS=%d", len(sns))
	t.Logf("EXPORT_SNS=%s", strings.Join(sns, ","))
}

// TestImportTemplateSingleSheet2702 校验导入模板入口（当前未挂路由，按函数入口验证）
// 同样只有 1 张表、表名 `Template`、首格为「乐器名称」。
func TestImportTemplateSingleSheet2702(t *testing.T) {
	gin.SetMode(gin.TestMode)

	w := httptest.NewRecorder()
	ctx, _ := gin.CreateTestContext(w)
	ctx.Request = httptest.NewRequest(http.MethodGet, "/api/instruments/import/template", nil)

	DownloadImportTemplate(ctx)

	templateHTTP := w.Code
	contentType := w.Header().Get("Content-Type")
	require.Equal(t, http.StatusOK, templateHTTP, "body=%s", w.Body.String())
	require.Equal(t, "application/octet-stream", contentType)

	f, err := excelize.OpenReader(bytes.NewReader(w.Body.Bytes()))
	require.NoError(t, err, "模板必须是可解析的 xlsx")
	defer func() { _ = f.Close() }()

	sheets := f.GetSheetList()
	require.Len(t, sheets, 1, "导入模板只能有 1 张表，实际 %v", sheets)
	require.Equal(t, []string{"Template"}, sheets)

	firstCell, err := f.GetCellValue("Template", "A1")
	require.NoError(t, err)
	require.Equal(t, "乐器名称", firstCell)

	t.Logf("TEMPLATE_HTTP=%d", templateHTTP)
	t.Logf("TEMPLATE_SHEET_COUNT=%d", len(sheets))
	t.Logf("TEMPLATE_SHEET_NAME=%s", sheets[0])
	t.Logf("TEMPLATE_HEADER_FIRST=%s", firstCell)
	t.Logf("TEMPLATE_CONTENT_TYPE=%s", contentType)
}
