## Accepted Plan — #2702 [Bug] 导出 Excel 产生两个工作表，首个为空

Tags: bug code:go

来源：`#2585`（导出内容复核）预生产复测（1.0.106 / `302b8942b`）：「库存监控 → 导出 Excel」下载的 xlsx 含**两个工作表**，首个为空；用户打开默认落在空表上，看起来像「导出没数据」。

### 根因（代码为据，`origin/develop` `643b40f50`，2026-11-30）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `excelize.NewFile()` 自带默认工作表 `Sheet1`（excelize v2.10.1 行为，已核 `SetSheetName("Sheet1", …)` 为其官方改名入口） | `backend/go.mod:24`（`excelize/v2 v2.10.1`）；`$(go env GOMODCACHE)/github.com/xuri/excelize/v2@v2.10.1/sheet_test.go:474-483` |
| 2 | 导出先 `NewFile()` **再** `NewSheet("Instruments")` → 工作簿有 2 张表；`SetActiveSheet(index)` 只改默认打开位置，**不删空表** | `backend/service/instrument.go:405-408` |
| 3 | 导入模板同一模式（`NewFile()` + `NewSheet("Template")`）→ 同样 2 张表 | `backend/handlers/instrument_import.go:300-303` |
| 4 | 生产全仓仅这 2 处 xlsx 生成点（其余模板是 CSV：`bulk_import.go:100-113`、`DownloadCSVTemplate`） | `grep -rn "excelize.NewFile()" backend --include=*.go` → 4 命中（2 生产 + 2 测试 helper）；`grep -rn "NewSheet(" backend --include=*.go` → 2 生产命中 |
| 5 | `DownloadImportTemplate` 目前**未被路由**（`main.go:482-483` 的模板路由指向 `DownloadCSVTemplate`），但函数存在且被单测覆盖 —— 属同源缺陷，按 Issue 要求一并修正（不删除、不改路由） | `grep -rn "DownloadImportTemplate" backend --include=*.go`；`backend/handlers/instrument_import_test.go:211-235` |

**结论**：`NewFile()` 的默认空表没有被复用 → 多余空 Sheet。修复 = **改名复用**默认表（`SetSheetName(sheets[0], 目标名)`），不新建、不依赖「删表」补丁。

### 变更点

1. **导出改用默认表**（`backend/service/instrument.go` `ExportInstruments`）：
   ```go
   f := excelize.NewFile()
   sheetName := "Instruments"
   sheets := f.GetSheetList()
   if len(sheets) != 1 { return nil, fmt.Errorf("expected 1 default sheet, got %d", len(sheets)) }
   if err := f.SetSheetName(sheets[0], sheetName); err != nil {
       return nil, fmt.Errorf("rename default sheet to %s: %w", sheetName, err)
   }
   f.SetActiveSheet(0)
   ```
   错误**不得吞**（原 `index, _ :=` 被移除）；后续 `SetCellValue(sheetName, …)` 等路径不变。
2. **导入模板同样修正**（`backend/handlers/instrument_import.go` `DownloadImportTemplate`）：同上；`SetSheetName` 失败 → `50002` + 原始错误（与既有写盘失败分支同码），不返回半成品文件。
3. **回归测试**（新 `backend/handlers/instrument_sheets_2702_test.go`）：
   - `TestExportSingleSheet2702`：复用 `#2578` 的 fixture/路由（`seedExportFixture2578` / `exportRouter2578` / `doGet2578`），`GET /api/instruments/export?fields=sn,category_name,status` → `GetSheetList()` 长度 1、名称 `Instruments`、活动表索引 0、表头 = `识别码/分类名称/状态`、数据行 = siteA 的 A+B（按 SN 排序比较集合）；
   - `TestImportTemplateSingleSheet2702`：直接调用 handler（沿用 `instrument_import_test.go:211` 的调用形态）→ 解析响应，1 张表、名 `Template`、首格 `乐器名称`；
   - `TestOldPatternDoubleSheet2702`（**负例/断言器不盲**）：用旧写法 `NewFile()+NewSheet("Instruments")` 构造工作簿，断言 `GetSheetList()` 长度 **2** —— 证明 R2/R3 的「表数 = 1」断言可以捕获本缺陷。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/instrument_export_scope_2578_test.go:181-240` | 导出 SN 集合 / 表头 / 行数 | **保持** | 只换表的创建方式，筛选与字段口径不动 |
| `backend/handlers/instrument_import_test.go:211-235` | 模板 `200` + `Content-Type` + 文件名 + 可被 `excelize.OpenReader` 解析 | **保持**（新增单独的表数断言，不改旧断言） | 改名后文件名/内容不变 |
| **合计翻转既有断言：0 处** | — | — | 新语义（单表）由新增用例覆盖 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 修前红样可复现（2 处旧写法）+ 断言器不盲（旧写法必得 2 张表） | `backend/service/instrument.go` `backend/handlers/instrument_import.go` | `bash scripts/verify-2702.sh r1` | `BASE_REF` = `#2702` 首个 fix 提交的父提交（`git show` 只读，不动工作树）+ 旧写法运行期探针 | backend | `RED_NEWFILE_NEWSHEET_SITES=2`、`RED_SET_SHEETNAME_SITES=0`、`NEG_OLD_PATTERN_SHEETS=2` | R1 |
| R2 导出 xlsx 单表、表头与数据行正确 | `backend/service/instrument.go` `backend/handlers/instrument_sheets_2702_test.go` | `bash scripts/verify-2702.sh r2` | fixture：siteA 2 台 `available`（CVZ-104/105）+ siteB 2 台；`fields=sn,category_name,status`；site_admin actor | backend（生产导出路由） | `EXPORT_HTTP=200`、`EXPORT_SHEET_COUNT=1`、`EXPORT_SHEET_NAME=Instruments`、`EXPORT_ACTIVE_SHEET_INDEX=0`、`EXPORT_HEADER=识别码,分类名称,状态`、`EXPORT_DATA_ROWS=2`、`EXPORT_SNS=CVZ-104,CVZ-105` | R2 |
| R3 导入模板单表、名称与首格正确 | `backend/handlers/instrument_import.go` `backend/handlers/instrument_sheets_2702_test.go` | `bash scripts/verify-2702.sh r3` | 直接调用 `DownloadImportTemplate`（当前未路由，按函数入口验证） | backend（handler） | `TEMPLATE_HTTP=200`、`TEMPLATE_SHEET_COUNT=1`、`TEMPLATE_SHEET_NAME=Template`、`TEMPLATE_HEADER_FIRST=乐器名称`、`TEMPLATE_CONTENT_TYPE=application/octet-stream` | R3 |
| R4 编译 / vet / 编译冒烟 / 导出与导入既有回归 | `backend/service/instrument.go` `backend/handlers/instrument_import.go` | `bash scripts/verify-2702.sh r4` | 修后干净树（fix commit） | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`EXPORT_2578_EXIT=0`、`IMPORT_EXIT=0` | R4 |

### G0 Golden Acceptance

| 行 | fixture（精确输入/seed） | entry（生产入口） | artifact | 断言（首行 provenance + token） |
|---|---|---|---|---|
| R1 | `BASE_REF` = 首个 `fix(issue-2702)` 提交的父提交；旧写法探针 = `excelize.NewFile()` + `NewSheet("Instruments")` | `git show <BASE_REF>:<file>`（只读）+ 旧写法运行期探针 | `docs/evidence/2702/R1-red.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false`；`RED_NEWFILE_NEWSHEET_SITES=2`、`RED_SET_SHEETNAME_SITES=0`、`NEG_OLD_PATTERN_SHEETS=2`；末行 `# RESULT=PASS`。负例：`RED_NEWFILE_NEWSHEET_SITES<2`（基线取错/已含修复）或 旧写法探针得到 1 张表（断言器不敏感，旧缺陷会被判 PASS）→ FAIL |
| R2 | `seedExportFixture2578` 的 4 台乐器；site_admin actor（`fx.siteAdmin`）；`GET /api/instruments/export?fields=sn,category_name,status` | `handlers.ExportInstruments`（`GET /instruments/export`） | `docs/evidence/2702/R2-export-sheets.txt` | `# build=…# dirty=false`；`EXPORT_HTTP=200`、`EXPORT_SHEET_COUNT=1`、`EXPORT_SHEET_NAME=Instruments`、`EXPORT_ACTIVE_SHEET_INDEX=0`、`EXPORT_HEADER=识别码,分类名称,状态`、`EXPORT_DATA_ROWS=2`、`EXPORT_SNS=CVZ-104,CVZ-105`；末行 `# RESULT=PASS`。负例：表数为 2（空 `Sheet1` 残留）或 `EXPORT_SHEET_NAME=Sheet1`（改名未生效）或数据行 ≠ 2 → FAIL |
| R3 | 无入参（模板固定内容） | `handlers.DownloadImportTemplate` | `docs/evidence/2702/R3-template-sheets.txt` | `# build=…# dirty=false`；`TEMPLATE_HTTP=200`、`TEMPLATE_SHEET_COUNT=1`、`TEMPLATE_SHEET_NAME=Template`、`TEMPLATE_HEADER_FIRST=乐器名称`、`TEMPLATE_CONTENT_TYPE=application/octet-stream`；末行 `# RESULT=PASS`。负例：表数为 2 或表名 `Sheet1`（未改名）→ FAIL |
| R4 | 修后干净树（`tmp/gobuild` + `tmp/gocache`） | `go build ./...` / `go vet` / 编译冒烟 / 既有导出与导入回归 | `docs/evidence/2702/R4-build.txt` | `# build=…# dirty=false`；`BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`EXPORT_2578_EXIT=0`、`IMPORT_EXIT=0`；末行 `# RESULT=PASS`。负例：任一 `≠0` → FAIL |

### Assertions（G0 语义项）

- 用户面语义：打开导出文件时**不存在空表** —— 工作簿表集合逐字为 `[Instruments]`（模板为 `[Template]`），活动表索引 0。
- 数据语义：`EXPORT_DATA_ROWS` 与 `EXPORT_SNS` 必须与同 actor 的列表口径一致（`#2578` 的 `EXPORT_ROWS_EQ_LIST` 断言保持），不得靠「少写行」达成单表。
- 错误语义：`SetSheetName` 失败必须显式返回错误（service → `error`；handler → `50002` + 原始信息），禁止 `_` 吞错。
- provenance：每个 artifact 首行三 token 与 `evidence.json` 一致（P14）。

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop` `643b40f50`。开工前 `git fetch origin --prune`。
- **xlsx 生成点全量**：`grep -rn "excelize.NewFile()" backend --include=*.go` = 4（`service/instrument.go:405`、`handlers/instrument_import.go:300`、`handlers/instrument_import_test.go:243`、`handlers/instrument_import_db_fallback_2680_test.go:159`）；`grep -rn "NewSheet(" backend --include=*.go` = 2（前两处）。测试 helper 生成的是**导入输入**，不参与导出/模板，不在本单范围。
- **excelize 默认表行为**：v2.10.1 `NewFile()` 生成单张 `Sheet1`；`SetSheetName("Sheet1", 目标)` 为官方改名路径（`sheet_test.go:474-505` 佐证）；`GetSheetList()` 返回全部表名（含空表）。
- **路由事实**：`/instruments/export` → `handlers.ExportInstruments` → `service.ExportInstruments`；`/instruments/import/template` 当前指向 `DownloadCSVTemplate`（CSV），`DownloadImportTemplate` **未路由** —— 本单只修函数本身（不改路由、不删除），并在 Work Summary 标注。
- **测试前置**：`testfixtures.SetupTestDB`（一次性 PG `127.0.0.1:15433`）+ `#2578` 的 fixture/路由 helper 复用；重命令经 `scripts/heavy-run.sh --scope host`（AGENTS #2651）。
- **工具盲区（披露）**：① 静态扫描不能证明未来新增导出会用同一模式 → 由 R2/R3 的行为断言（表数 = 1）覆盖当前生产入口，新增入口另立扫描（未在本单）；② `DownloadImportTemplate` 未路由，其行为只能由函数级测试证明（部署侧若恢复路由，需另立复核）。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 修复手法 | Architect | **改名复用**默认表（`GetSheetList()[0]` → `SetSheetName`），不 `NewSheet`、不 `DeleteSheet` 补丁（后者仍会先产生空表，且删表 API 会改变索引语义） | 若要求保留 `NewSheet` + `DeleteSheet` → 回 Architect |
| D2 | 未路由的模板函数 | Architect | 保留并修正（不删除、不改路由）；Issue 明确要求「一并核对」 | 若要求删除死代码 → 另立（涉及路由/兼容） |
| D3 | 红样形态 | Architect | R1 = base 提交静态红样（2 处旧写法）+ 旧写法运行期探针（`NEG_OLD_PATTERN_SHEETS=2`）证明断言器不盲；行为断言在 R2/R3 | 若要求「切回旧代码跑行为红」→ 需 worktree 回滚流程，另议 |

### Out of Scope

- **导出内容/筛选口径复核**（表头字段集、金额列、行数与列表一致）→ `#2578`/`#2585` 已交付并被 R4 回归覆盖，本单不改。
- **CSV 模板**（`DownloadCSVTemplate` / `bulk_import.go` 的站点与账户模板）→ 无工作表概念，不受影响。
- **`DownloadImportTemplate` 的路由恢复/删除** → 另立（见 D2）。
- **其他导出入口**（若后续新增 xlsx 导出）→ 本单不做全仓扫描门；新增入口时应复用同一建表 helper（若届时需要，另立）。

### Bug Reflection Matrix

| 维度 | 内容 |
|---|---|
| 症状 | 导出 xlsx 有 2 张工作表，首张为空；打开默认落在空表 → 用户以为没有数据 |
| 触发条件 | 任意「导出 Excel」调用（`GET /instruments/export`）；导入模板同理 |
| 根因 | `excelize.NewFile()` 已建默认 `Sheet1`，代码又 `NewSheet(目标名)`，空表未复用/未删除；`SetActiveSheet` 不改变表集合 |
| 测试盲点 | `#2578`/`#2579` 的导出测试只解析 `GetRows("Instruments")`，从不校验 `GetSheetList()` 长度；`#2585` 是人工复核（非自动门） |
| 同类路径 | `handlers/instrument_import.go:300`（导入模板）；全仓 `NewSheet(` 仅此 2 处，其余模板是 CSV |
| 修复层 | 工作簿建表处（service 导出 + handler 模板），不改筛选/字段/写盘逻辑 |
| 红绿证据 | R1 在 base 提交静态红样 + 旧写法探针（2 张表）；R2/R3 修后行为断言（1 张表）；R4 既有导出/导入回归全绿 |
| 防复发 | ① 新增 `GetSheetList()` 长度 = 1 的行为断言（R2/R3）；② 旧写法探针常驻测试（`TestOldPatternDoubleSheet2702`）保证断言器不盲；③ 后续新增 xlsx 入口时须复用同一建表方式（Out of Scope 声明 + 该测试可复用） |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2702/R1-red.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2702/R2-export-sheets.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2702/R3-template-sheets.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2702/R4-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2702.sh r1` | `docs/evidence/2702/R1-red.txt` | exit 0；grep `RED_NEWFILE_NEWSHEET_SITES=2`、`RED_SET_SHEETNAME_SITES=0`、`NEG_OLD_PATTERN_SHEETS=2`、`# RESULT=PASS` | PASS | 红样站点数 < 2（基线取错/已含修复）或 旧写法探针得到 1 张表（断言器不敏感）→ FAIL | dev |
| R2 | `bash scripts/verify-2702.sh r2` | `docs/evidence/2702/R2-export-sheets.txt` | exit 0；grep `EXPORT_HTTP=200`、`EXPORT_SHEET_COUNT=1`、`EXPORT_SHEET_NAME=Instruments`、`EXPORT_ACTIVE_SHEET_INDEX=0`、`EXPORT_HEADER=识别码,分类名称,状态`、`EXPORT_DATA_ROWS=2`、`EXPORT_SNS=CVZ-104,CVZ-105`、`# RESULT=PASS` | PASS | `EXPORT_SHEET_COUNT>1`（空 `Sheet1` 残留）或表名为 `Sheet1` 或数据行 ≠ 2 → FAIL | dev |
| R3 | `bash scripts/verify-2702.sh r3` | `docs/evidence/2702/R3-template-sheets.txt` | exit 0；grep `TEMPLATE_HTTP=200`、`TEMPLATE_SHEET_COUNT=1`、`TEMPLATE_SHEET_NAME=Template`、`TEMPLATE_HEADER_FIRST=乐器名称`、`TEMPLATE_CONTENT_TYPE=application/octet-stream`、`# RESULT=PASS` | PASS | 模板表数为 2 或表名仍为 `Sheet1` → FAIL | dev |
| R4 | `bash scripts/verify-2702.sh r4` | `docs/evidence/2702/R4-build.txt` | exit 0；grep `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`EXPORT_2578_EXIT=0`、`IMPORT_EXIT=0`、`# RESULT=PASS` | PASS | 任一 `≠0` → FAIL | dev |

### Files（变更文件清单）

- `backend/service/instrument.go`
- `backend/handlers/instrument_import.go`
- `backend/handlers/instrument_sheets_2702_test.go`
- `scripts/verify-2702.sh`
- `docs/evidence/2702/plan.md`
- `docs/evidence/2702/R1-red.txt`
- `docs/evidence/2702/R2-export-sheets.txt`
- `docs/evidence/2702/R3-template-sheets.txt`
- `docs/evidence/2702/R4-build.txt`
- `docs/evidence/2702/evidence.json`
- `docs/evidence/2702/pre-ready-2702.json`

### Dependencies

无

### Workload

- Size: S
- Basis: 2 个实现文件（各 1 处建表逻辑）+ 1 个测试文件（3 个用例）+ 1 个证据脚本 + 4 个证据产物；无 migration、无前端、无跨仓依赖；重命令为 1 次 `go build ./...` + 1 次编译冒烟 + 2 组定向回归
- Confidence: high（根因与两处站点均已定位；fixture/路由 helper 可复用 `#2578`；excelize 默认表行为已核）

*Model: DeepSeek V4.1 Flash 1017*

