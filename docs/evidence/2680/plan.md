## Accepted Plan — #2680 [Bug] 导出/导入 handler 依赖 `c.Get("db")`，生产恒 500

Tags: code:go

### 现象（预生产实测，2026-11-30 00:12:25）

```text
GET /api/instruments/export?exclude_status=lost,archived,sold&fields=sn,category_name,level,status
→ HTTP 500（3.2ms，无任何错误日志）
```

前端表现为「导出失败」。同一会话 `GET /api/instruments`（列表）200 正常 → 不是权限/租户问题。

### 根因（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `ExportInstruments` 取连接只用 `db, exists := c.Get("db")`，`!exists` → `500 / 50001` 且**无日志** | `backend/handlers/instrument_import.go`（ExportInstruments） |
| 2 | `ImportInstruments` 同一写法 | `backend/handlers/instrument_import.go`（ImportInstruments） |
| 3 | 生产**从不** `c.Set("db", …)`：`grep -rn 'Set("db"' backend --include=*.go \| grep -v _test` 为空，`main.go` 只在启动时 `database.SetDB(db)` | `backend/main.go` |
| 4 | 只有测试手工注入：`instrument_import_test.go` / `instrument_export_*_2578/2579_test.go` 等用中间件 `c.Set("db", db)` | 同目录 `*_test.go` |
| 5 | 于是单测全绿、生产恒 500 —— 典型「测试注入掩盖生产缺陷」 | #1–#4 |

`database.GetDB()` 未初始化时 **panic**（`database/db.go`），所以「两者皆空 → 500 + 日志」需要一个 nil-safe 读取口，不能直接调 `GetDB()`。

### 变更点

1. **新增唯一取连接入口** `handlerDB(c)`（`backend/handlers/handler_db.go`）：
   - 优先级：`c.Get("db")`（仅测试/特定中间件注入时存在，保既有用例兼容）→ `database.GetDBOrNil()`（生产启动安装的全局连接）→ 两者皆无 → 返回 `errDBUnavailable`；
   - `database.GetDBOrNil()` 新增于 `backend/database/db.go`：未初始化返回 `nil`，**不 panic**；`GetDB()` 的既有 panic 语义与 803 个调用点**不动**。
2. **统一失败输出** `respondDBUnavailable(c, err)`：**先 `log.Printf`**（`[ERROR] database connection unavailable: handler=… path=… method=…`）再返回既有契约 `500 / 50001 / "Database connection not available"` —— 禁止无日志 500，且不改前端错误码契约。
3. **两个 handler 改用它**：`ExportInstruments`（替换 `c.Get("db")` + `db.(*gorm.DB)` 双重判定）、`ImportInstruments`（替换 `c.Get("db")`）。
4. **回归用例**（`backend/handlers/instrument_import_db_fallback_2680_test.go`）：用**不注入 `c.Set("db")`** 的 router（与生产同形）断言导出 7 列 200、导入真实写库、以及「两者皆空」500 + 日志；并在同一 fixture 上断言旧门（仅 `c.Get("db")`）必不命中（红样本）。
5. **证据脚本** `scripts/verify-2680.sh`：产出 `docs/evidence/2680/R1..R5`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| 未注入 db 时导出走全局连接（7 列） | `backend/handlers/handler_db.go` `backend/handlers/instrument_import.go` `backend/handlers/instrument_import_db_fallback_2680_test.go` | `GET /api/instruments/export`（router **不** `c.Set("db")`） | 真库 fixture 1 台乐器 + `fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status` | backend（集成，真测试库） | `EXPORT_HTTP=200` `HEADER_COLS=7` `ROWS_GE_1=1` `BODY_BYTES_GT_0=1` `NO_50001=1` `RED_LEGACY_GATE_500=1` | R1 |
| 未注入 db 时导入跑通并真实写库 | `backend/handlers/instrument_import_db_fallback_2680_test.go` | `POST /api/instruments/import`（router **不** `c.Set("db")`） | xlsx：识别码 `IMP-2680-A` + 分类名称 + 级别 + 状态（1 数据行） | backend（集成，真测试库） | `IMPORT_HTTP=200` `IMPORT_CODE=20000` `IMPORT_SUCCESS=1` `IMPORT_FAILED=0` `DB_ROW_SN=1` `NO_50001=1` | R2 |
| 既有「注入 db」用例不回归 | 同目录既有注入用例（#2578/#2579/import 三个测试文件） | `bash scripts/verify-2680.sh r3` | 注入 `c.Set("db")` 的既有用例 | backend（定向回归） | `EXISTING_INJECTED_OK=1`（`TestExportInstruments` / `TestImportInstruments` / `#2578` / `#2579` 全绿，0 处断言翻转） | R3 |
| 连接真不可用时 500 且**有日志** | `backend/handlers/handler_db.go` `backend/handlers/instrument_import.go` `backend/handlers/instrument_import_db_fallback_2680_test.go` | 两个 handler 均在 `database.SetDB(nil)` + 无 `c.Set("db")` 下调用 | 全局连接置空 | backend（单元） | `EXPORT_500=1` `EXPORT_CODE_50001=1` `IMPORT_500=1` `IMPORT_CODE_50001=1` `LOG_HIT=1` `LOG_LINES_GE_2=1` | R4 |
| 构建 / gofmt / 定向编译 | `backend/database/db.go` `backend/handlers/handler_db.go` `backend/handlers/instrument_import.go` `backend/handlers/instrument_import_db_fallback_2680_test.go` | `bash scripts/verify-2680.sh r5` | 修后树（fix commit） | backend | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_TEST_COMPILE_OK=1` | R5 |

### Input Truth & Tool Preflight

- **source of truth**：`origin/develop`。开工前 `git fetch origin` 并以 `origin/develop` 建 worktree；确认 `backend/handlers/instrument_import.go` 存在 `c.Get("db")` 两处（本单修的就是它们）。base 若无该写法 → 停止（说明缺陷已被别单修掉，回 Architect）。
- **生产取连接事实**：`grep -rn 'Set("db"' backend --include=*.go | grep -v _test` 必须为空；`main.go` 启动期 `database.SetDB(db)` 是唯一安装点。这就是「生产恒 500」的判据。
- **`database.GetDB()` 语义**：`backend/database/db.go` → `dbInstance == nil` 时 `panic("database not initialized, call InitDB first")`。故本单新增 `GetDBOrNil()`（nil-safe），**不修改** `GetDB()`。
- **契约码权威**：`50001 / "Database connection not available"` 是既有响应口径（导出/导入两处已存在），本单沿用，不改前端契约。
- **测试库**：`backend/handlers` 包的 `TestMain` 会建立隔离测试库（`testfixtures.GetTestDB`），`GetTestDB` 自身执行 `database.SetDB(instance)` —— 与生产「只有全局连接、无逐请求注入」同形，正是 R1/R2 的复现条件。
- **工具盲区**：`go test ./handlers` 依赖本机 PostgreSQL 测试库与模板库（首次运行需建模板，耗时数分钟）；测试库不可用时用例按 `TUNELOOP_TEST_ALLOW_SKIP` 语义处理，本单**不**允许 skip 交付（R1/R2 若 skip 视为 FAIL）。
- **红样本可行性**：旧门（仅 `c.Get("db")`）在同一 fixture（不注入 db）上必然 `!exists` → 修复前返回 500，可确定性复现（R1 `RED_LEGACY_GATE_500=1`）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 取连接优先级 | `c.Get("db")` 优先（保既有注入用例）→ `database.GetDBOrNil()` 兜底 → 皆空错误。单一入口 `handlerDB(c)`，两个 handler 都必须经它，禁止各自再写 `c.Get("db")` |
| D2 | nil-safe 读取 | 新增 `database.GetDBOrNil()`（未初始化返回 nil）；**不**修改 `GetDB()` 的 panic 语义，**不**迁移其它 803 个调用点 |
| D3 | 失败响应口径 | 沿用 `500 / code 50001 / "Database connection not available"`（前端与既有单测契约不变）；**必须**先记日志，禁止无日志 500 |
| D4 | 日志字段 | `[ERROR] database connection unavailable: handler=<fullpath> path=<url> method=<method>: <err>`；断言子串 `database connection unavailable`（与 HTTP 500 解耦，避免断言过脆） |
| D5 | 红绿口径 | 同一 fixture（不注入 db）下：旧门 `c.Get("db")` 命中失败（`RED_LEGACY_GATE_500=1`，即修复前 500）↔ 新门 200。红绿在同一测试文件内可重放，不依赖历史态 |
| D6 | 不扩面 | #2578/#2579 的可见性/字段/金额口径**全冻结**，本单只换取连接方式；导出字段白名单、`status/stock_status` 双读、价格列裁剪一律不动 |
| D7 | 其它端点 | 当前**非测试代码**仅本文件两处 `c.Get("db")`；同族写法（`c.MustGet("db")` / `c.Get("DB")`）grep 亦为空。其余「请求期缺连接」隐患（如直接 `database.GetDB()` 的 panic 面）**本单不修**，只记录清单，另单收敛 |
| D8 | 既有断言翻转 | **0 处翻转**：既有用例都注入 `c.Get("db")`，走 D1 第一条分支，行为与断言不变 |
| D9 | R2 成功判定 | 导入 1 行必须 `success=1 / failed=0`（真写库才证明用的是全局连接）；「部分失败也算过」不采纳 |
| D10 | 不新增环境变量/配置 | 无开关、无 feature flag；兜底恒生效 |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 测试替身 | 既有用例自建 router 并 `c.Set("db")`，等于替生产补了缺失的接线 | R1/R2 的 router **不注入** db，与生产同形 |
| 断言形态 | 只断言「注入成功路径 200」，从未断言「未注入时是否 200」 | R1 断言 200 + 7 列；R2 断言 200 + 真写库 |
| 可观测性 | `!exists` 分支静默 500，预生产只能看到 3.2ms 500 无日志 | 统一 `respondDBUnavailable` 强制记日志；R4 断言日志命中 |
| 全局单例语义 | `GetDB()` panic 让「连接不可用」无法转成可测 500 | 新增 `GetDBOrNil()`；R4 用 `SetDB(nil)` 确定性复现 |
| 同类扫描 | 修一处不扫同族 → 另一处继续 500 | 两处同批修；`grep` 全仓核对（D7） |
| 生产入口 | 「单测全绿」被当成可上线依据 | R1/R2 直接用生产入口形态（无注入中间件）复现 |
| 证据形态 | 「有日志」这类要求易写成不可机械判定的口语 | R4 用 `LOG_HIT=1` + `LOG_LINES_GE_2=1` 双 token |
| 范围纪律 | 顺手把 803 个 `GetDB()` 调用点一起改，扩大风险面 | D2/D7 明确冻结，只加 nil-safe 只读口 |
| 契约稳定 | 改错误码会让前端提示/既有断言一起漂移 | D3 沿用 `50001` |

### Out of Scope

- 其它端点/其它文件里「请求期取连接」的隐患（含直接 `database.GetDB()` 的 panic 面、`c.MustGet`/`c.Get("DB")` 等价写法）：本单只 grep 记录清单，**另单批量收敛**。
- 导出字段语义、可见性/价格列裁剪（#2578/#2579 合同）、导入解析规则与模板内容。
- 前端提示文案与交互（预生产「导出失败」提示改造）。
- 预生产/生产部署与真机/真环境复核（属 ops/发布侧，本单只交付代码与本地证据）。
- `GetDB()` 的 panic 语义改造（D2：不改）。

### G0 Golden Acceptance

| 行 | fixture | 执行 | 产物 | 断言 | 负例 |
|---|---|---|---|---|---|
| R1 | 真测试库 + 1 台乐器（`EXP-2680-A`）+ 分类；router 不 `c.Set("db")` | `bash scripts/verify-2680.sh r1 > docs/evidence/2680/R1-export-no-inject.txt` | `docs/evidence/2680/R1-export-no-inject.txt` | `EXPORT_HTTP=200` `HEADER_COLS=7` `ROWS_GE_1=1` `BODY_BYTES_GT_0=1` `NO_50001=1` `RED_LEGACY_GATE_500=1` | 未注入 db 仍 500/50001（即修复前），或表头列数 ≠ 7 → FAIL |
| R2 | 真测试库 + xlsx（识别码 `IMP-2680-A`）；router 不 `c.Set("db")` | `bash scripts/verify-2680.sh r2 > docs/evidence/2680/R2-import-no-inject.txt` | `docs/evidence/2680/R2-import-no-inject.txt` | `IMPORT_HTTP=200` `IMPORT_CODE=20000` `IMPORT_SUCCESS=1` `IMPORT_FAILED=0` `DB_ROW_SN=1` `NO_50001=1` | 返回 500/50001（修复前）或 success=0 且未落库 → FAIL |
| R3 | 既有注入用例（`TestExportInstruments` / `TestImportInstruments` / `#2578` / `#2579`） | `bash scripts/verify-2680.sh r3 > docs/evidence/2680/R3-injected-regression.txt` | `docs/evidence/2680/R3-injected-regression.txt` | `EXISTING_INJECTED_OK=1` | 任一既有注入用例失败（行为回归）→ FAIL |
| R4 | `database.SetDB(nil)` + 不注入 db（导出 + 导入各一次） | `bash scripts/verify-2680.sh r4 > docs/evidence/2680/R4-db-unavailable.txt` | `docs/evidence/2680/R4-db-unavailable.txt` | `EXPORT_500=1` `EXPORT_CODE_50001=1` `IMPORT_500=1` `IMPORT_CODE_50001=1` `LOG_HIT=1` `LOG_LINES_GE_2=1` | 无日志的 500（`LOG_HIT=0`）或返回 200/panic → FAIL |
| R5 | 修后树（fix commit） | `bash scripts/verify-2680.sh r5 > docs/evidence/2680/R5-go-gate.txt` | `docs/evidence/2680/R5-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_TEST_COMPILE_OK=1` | 编译失败、gofmt 有差异、vet 报错、全包编译冒烟失败 → FAIL |

### Evidence Types

| 行 | 类型 | 说明 |
|---|---|---|
| R1 | integration | handler + 真测试库（sqlmock 不参与），router 与生产同形（无 `c.Set("db")`） |
| R2 | integration | handler multipart 上传 + 真测试库写库断言 |
| R3 | regression | 既有注入用例原样执行（0 处断言改动） |
| R4 | unit | 全局连接置空后的失败分支 + 标准库日志捕获 |
| R5 | build | `go build ./...` + `gofmt` + `go vet` + `go test ./... -run '^$'`（全包编译冒烟） |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2680.sh r1 > docs/evidence/2680/R1-export-no-inject.txt` | `docs/evidence/2680/R1-export-no-inject.txt` | exit 0 且含 `EXPORT_HTTP=200` `HEADER_COLS=7` `ROWS_GE_1=1` `BODY_BYTES_GT_0=1` `NO_50001=1` `RED_LEGACY_GATE_500=1` | PASS（6 token） | 未注入 db 仍 500/50001 → FAIL | dev |
| R2 | `bash scripts/verify-2680.sh r2 > docs/evidence/2680/R2-import-no-inject.txt` | `docs/evidence/2680/R2-import-no-inject.txt` | exit 0 且含 `IMPORT_HTTP=200` `IMPORT_CODE=20000` `IMPORT_SUCCESS=1` `IMPORT_FAILED=0` `DB_ROW_SN=1` `NO_50001=1` | PASS（6 token） | 500/50001 或未落库 → FAIL | dev |
| R3 | `bash scripts/verify-2680.sh r3 > docs/evidence/2680/R3-injected-regression.txt` | `docs/evidence/2680/R3-injected-regression.txt` | exit 0 且含 `EXISTING_INJECTED_OK=1` | PASS（1 token） | 既有注入用例回归 → FAIL | dev |
| R4 | `bash scripts/verify-2680.sh r4 > docs/evidence/2680/R4-db-unavailable.txt` | `docs/evidence/2680/R4-db-unavailable.txt` | exit 0 且含 `EXPORT_500=1` `EXPORT_CODE_50001=1` `IMPORT_500=1` `IMPORT_CODE_50001=1` `LOG_HIT=1` `LOG_LINES_GE_2=1` | PASS（6 token） | 无日志 500 / 200 / panic → FAIL | dev |
| R5 | `bash scripts/verify-2680.sh r5 > docs/evidence/2680/R5-go-gate.txt` | `docs/evidence/2680/R5-go-gate.txt` | exit 0 且含 `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_TEST_COMPILE_OK=1` | PASS（4 token） | 构建/格式化/vet/编译冒烟失败 → FAIL | dev |

### Artifact Provenance

- R1–R5 首行：`# build=1.0.<短码> commit=<40位> dirty=false`（三 token：`# build=1.0.` / `# commit=` / `# dirty=false`）
- `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`
- 产物：
  - `docs/evidence/2680/R1-export-no-inject.txt`
  - `docs/evidence/2680/R2-import-no-inject.txt`
  - `docs/evidence/2680/R3-injected-regression.txt`
  - `docs/evidence/2680/R4-db-unavailable.txt`
  - `docs/evidence/2680/R5-go-gate.txt`
- `docs/evidence/2680/evidence.json`（每行 `pass=true`，`dirty=false`，`commit` = 本单 fix commit）

### Dependencies

无
（说明：base = `origin/develop` 已含导出字段/可见性冻结口径，本单无未完成前置，故不声明依赖。）

### Workload

- Size: S
- Basis: 5 条证据行；3 个 Go 源文件（1 新增 helper + 1 新增数据库只读口 + 1 handler 改写）+ 1 个回归测试文件 + 1 个证据脚本；无前端、无 migration、无跨仓依赖
- Confidence: high

### Files（变更文件清单）

- `backend/handlers/handler_db.go`
- `backend/handlers/instrument_import.go`
- `backend/database/db.go`
- `backend/handlers/instrument_import_db_fallback_2680_test.go`
- `scripts/verify-2680.sh`
- `docs/evidence/2680/plan.md`
- `docs/evidence/2680/R1-export-no-inject.txt`
- `docs/evidence/2680/R2-import-no-inject.txt`
- `docs/evidence/2680/R3-injected-regression.txt`
- `docs/evidence/2680/R4-db-unavailable.txt`
- `docs/evidence/2680/R5-go-gate.txt`
- `docs/evidence/2680/evidence.json`
- `docs/evidence/2680/pre-ready-2680.json`
- `docs/evidence/2680/summary.md`

*Model: DeepSeek V4.1 Flash 1017*

