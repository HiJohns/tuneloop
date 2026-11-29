## Work Summary — #2680 [Bug] 导出/导入 handler 依赖 c.Get("db")，生产恒 500

- fix commit: 9c07e72e3（fix(issue-2680)）；evidence commits: 281c63f68（产物 + evidence.json）、7613b80ce（本 Summary）
- Remote: remote: origin/issue-2680@281c63f68; fix=9c07e72e3 pushed=yes; evidence=281c63f68 pushed=yes（本 Summary 提交随后 push 到同一分支）
- Plan 快照：`docs/evidence/2680/plan.md`，sha256=be46afcdb282f88ca3b50a777ccc065763e696c7b9b478b8f843ac0628197b7b（= 最新 `## Accepted Plan` 评论）
- 分支 issue-2680，base origin/develop@51685837a

### 根因（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | ExportInstruments / ImportInstruments 取连接只读 c.Get("db")，缺失即 500/50001 且**无日志** | `backend/handlers/instrument_import.go`（修复前 109 / 173 行） |
| 2 | 生产**从不** c.Set("db", …)；main.go 仅在启动期 database.SetDB(db) 装全局连接 | grep -rn 'Set("db"' backend --include=*.go 过滤 _test 后为空 |
| 3 | 只有测试用中间件 c.Set("db", db) 注入 → 单测全绿、生产恒 500 | `backend/handlers/instrument_import_test.go`、`backend/handlers/instrument_export_fields_2579_test.go` |
| 4 | 直接改用 database.GetDB() 不行：未初始化时它 panic，无法交回「可判定的 500 + 日志」 | `backend/database/db.go` 中 GetDB 的 panic 语义 |

### 修改内容

| 文件 | 变更 |
|---|---|
| `backend/handlers/handler_db.go`（新） | 新增唯一取连接入口 handlerDB(c)：c.Get("db")（测试/特定中间件注入）→ database.GetDBOrNil()（生产全局连接）→ 皆无返回 errDBUnavailable；新增 respondDBUnavailable(c, err)：**先 log.Printf**（[ERROR] database connection unavailable: handler=… path=… method=…）再返回既有契约 500 / 50001 / "Database connection not available" |
| `backend/handlers/instrument_import.go` | 两处 c.Get("db") 改为 handlerDB(c)；ExportInstruments 同时去掉多余的 db.(*gorm.DB) 二次断言（类型安全由 handlerDB 保证）；失败分支统一走 respondDBUnavailable（不再静默 500） |
| `backend/database/db.go` | 新增 GetDBOrNil()（未初始化返回 nil，**不 panic**）；GetDB() 既有 panic 语义与 803 个调用点**未改** |
| `backend/handlers/instrument_import_db_fallback_2680_test.go`（新） | 3 组回归用例：① 不注入 db 的导出（7 列）② 不注入 db 的导入（真写库）③ SetDB(nil) 下两 handler 的 500 + 日志；均在**不** c.Set("db") 的 router 上跑（与生产同形） |
| `scripts/verify-2680.sh`（新） | Evidence Contract 执行器（r1–r5），重命令走 heavy-run.sh host 锁，测试库为一次性 PostgreSQL 127.0.0.1:15433（#2341 口径，不碰 dev 库） |

### 验证层级（#70 / #2651）

- 定向：go test ./handlers（R1–R4 承载用例 + 既有导出/导入用例 13 个，全绿 0 SKIP）。
- 构建/静态：go build ./...、gofmt -l（4 个改动 Go 文件 0 差异）、go vet ./handlers ./database、go test ./... -run '^$'（全包编译冒烟）。
- 未跑全量 go test ./...：按 #2651 单 Issue 口径执行「build + 定向测试 + 编译冒烟」，全量批次 gate 由集成分支统一执行。

### 红绿实证

- R1（导出，未注入 db）：红线样本 RED_LEGACY_GATE_500=1 —— 同一 fixture（router 无 c.Set("db")）下旧门 db, exists := c.Get("db") 必不命中，即**修复前返回 500/50001**；修复后同 fixture EXPORT_HTTP=200 + HEADER_COLS=7，修复前后差异由同一测试文件内可重放的断言钉死。
- R2（导入，未注入 db）：修复前 !exists → 500/50001；修复后 IMPORT_HTTP=200 / IMPORT_CODE=20000 / IMPORT_SUCCESS=1，且 DB_ROW_SN=1（按 tenant+sn 计数）证明用的是全局连接、确实写库。
- R4（连接不可用）：修复前该分支**无日志**（预生产只能看到 3.2ms 的 500）；修复后 LOG_HIT=1、LOG_LINES_GE_2=1（两个 handler 各一行），同时 500/50001 契约不变。

### Accepted Plan 对照（5/5 变更点）

1. 新增唯一取连接入口 handlerDB + GetDBOrNil（nil-safe）→ 完成（`backend/handlers/handler_db.go`、`backend/database/db.go`）。
2. 统一失败输出先记日志、保持 500/50001 契约 → 完成（respondDBUnavailable，R4）。
3. 两个 handler 改用 handlerDB（含删掉导出侧的重复类型断言）→ 完成（R1/R2）。
4. 不注入 c.Set("db") 的回归用例（导出 7 列 200、导入写库、连接不可用 500+日志）→ 完成（R1/R2/R4）。
5. 证据脚本 + 5 行产物 → 完成（`scripts/verify-2680.sh`，R1–R5）。

### 矩阵 n/n

- 未注入 db 时导出走全局连接（7 列） → PASS → docs/evidence/2680/R1-export-no-inject.txt
- 未注入 db 时导入跑通并真实写库 → PASS → docs/evidence/2680/R2-import-no-inject.txt
- 既有「注入 db」用例不回归 → PASS → docs/evidence/2680/R3-injected-regression.txt
- 连接真不可用时 500 且**有日志** → PASS → docs/evidence/2680/R4-db-unavailable.txt
- 构建 / gofmt / 定向编译 → PASS → docs/evidence/2680/R5-go-gate.txt

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（6 token） | `docs/evidence/2680/R1-export-no-inject.txt` |
| R2 | PASS（6 token） | `docs/evidence/2680/R2-import-no-inject.txt` |
| R3 | PASS（1 token；EXISTING_PASS=13 / FAIL=0 / SKIP=0） | `docs/evidence/2680/R3-injected-regression.txt` |
| R4 | PASS（6 token） | `docs/evidence/2680/R4-db-unavailable.txt` |
| R5 | PASS（4 token） | `docs/evidence/2680/R5-go-gate.txt` |

`docs/evidence/2680/evidence.json`：5 行全部 pass=true、exit=0、dirty=false，build=1.0.9c07e72e3、commit=9c07e72e39f26fe896926b944cd2994f45bd1b38，artifact 路径真实存在（P12/P14）。

### G0 Golden Acceptance

| 行 | artifact | assertions |
|---|---|---|
| R1 | `docs/evidence/2680/R1-export-no-inject.txt` | EXPORT_HTTP=200、HEADER_COLS=7（识别码\|分类名称\|级别\|日租金\|押金\|逾期租金\|状态）、ROWS_GE_1=1、ROW_SN=EXP-2680-A、BODY_BYTES_GT_0=1、NO_50001=1；负例 RED_LEGACY_GATE_500=1 |
| R2 | `docs/evidence/2680/R2-import-no-inject.txt` | IMPORT_HTTP=200、IMPORT_CODE=20000、IMPORT_SUCCESS=1、IMPORT_FAILED=0、DB_ROW_SN=1、NO_50001=1 |
| R3 | `docs/evidence/2680/R3-injected-regression.txt` | EXISTING_INJECTED_OK=1（既有注入用例 13 PASS / 0 FAIL / 0 SKIP） |
| R4 | `docs/evidence/2680/R4-db-unavailable.txt` | EXPORT_500=1、EXPORT_CODE_50001=1、IMPORT_500=1、IMPORT_CODE_50001=1、LOG_HIT=1、LOG_LINES_GE_2=1 |
| R5 | `docs/evidence/2680/R5-go-gate.txt` | GO_BUILD_OK=1、GOFMT_DIFF=0、GO_VET_OK=1、GO_TEST_COMPILE_OK=1 |

### 证据来源

| artifact | build_version | 生成方式 |
|---|---|---|
| `docs/evidence/2680/R1-export-no-inject.txt` | 1.0.9c07e72e3 | go test ./handlers -run ^TestExportInstrumentsWithoutDBInjection2680$ -count=1 -v（一次性 PG 15433 / tuneloop_test_2680） |
| `docs/evidence/2680/R2-import-no-inject.txt` | 1.0.9c07e72e3 | go test ./handlers -run ^TestImportInstrumentsWithoutDBInjection2680$ -count=1 -v |
| `docs/evidence/2680/R3-injected-regression.txt` | 1.0.9c07e72e3 | go test ./handlers -run 既有导出/导入用例集合 -count=1 -v（13 PASS / 0 FAIL / 0 SKIP） |
| `docs/evidence/2680/R4-db-unavailable.txt` | 1.0.9c07e72e3 | go test ./handlers -run ^TestHandlerDBUnavailable500WithLog2680$ -count=1 -v |
| `docs/evidence/2680/R5-go-gate.txt` | 1.0.9c07e72e3 | go build ./... + gofmt -l + go vet ./handlers ./database + go test ./... -run '^$' |

所有产物首行为 provenance（build=1.0.9c07e72e3、commit=9c07e72e39f26fe896926b944cd2994f45bd1b38、dirty=false），均在 fix commit 之后、tracked 树干净（排除 docs/evidence 与 tmp）时重新生成，无 -dirty 构建。

### 同类路径对称扫描（本单范围内）

- 非测试代码的 c.Get("db")：修复后**0 处**（修复前仅 instrument_import.go 两处，本单全部收口到 handlerDB）。
- 同族写法扫描：c.MustGet("db") / c.Get("DB") / c.Get("db") 在 backend 的 .go 文件中除 handler_db.go 外无命中。
- 测试注入点（不在本单修改范围）：`backend/handlers/instrument_import_test.go`、`backend/handlers/instrument_export_fields_2579_test.go`、`backend/handlers/instrument_export_scope_2578_test.go`、`backend/handlers/instrument_perm_2586_test.go`、`backend/handlers/instrument_read_perm_2587_test.go` 仍 c.Set("db", db) —— 属兼容注入（D1 第一条分支），不改。

### Dependency Order / 验收规则

- Dependencies：无。前置为 base origin/develop 已含的导出契约（#2578/#2579）与 database 全局连接安装点（`backend/main.go`）。
- 本单未修改任何验收工具或规则（pre-ready-check.sh、plan-lint.sh、matrix_parser.sh、sessionaudit/golden checklist/scanner 均未动）。

### 证据真实性 / 持久化

全部证据落 `docs/evidence/2680/`（非 tmp/），已随 evidence commit 推送到 origin/issue-2680；tmp/ 仅存原始日志（tmp/verify-2680-*.log）。

### 人工/部署侧（不得视为已完成）

| 行 | 内容 | 责任人 | 回执要求 |
|---|---|---|---|
| — | 预生产实测复核：部署含本 fix 的包后，GET /api/instruments/export?exclude_status=lost,archived,sold&fields=sn,category_name,level,status 返回 200 xlsx | ops/发布侧 | 预生产 journalctl 中该请求 200 且无 database connection unavailable |

### Pre-ready Gate

- 命令：bash ~/.config/opencode/scripts/pre-ready-check.sh 2680 --summary-file docs/evidence/2680/summary.md --changed-files tmp/changed-2680.txt --affected-cmd "cd backend && go build ./..." --affected-cmd "cd backend && go test ./handlers -run TestExport -count=1" --affected-cmd "cd backend && go test ./handlers -run TestImport -count=1" --affected-cmd "cd backend && go test ./handlers -run TestHandlerDBUnavailable500WithLog2680 -count=1" --affected-cmd "cd backend && go test ./... -run NOMATCH2680 -count=1" --fix-commit 9c07e72e39f26fe896926b944cd2994f45bd1b38 --evidence-file docs/evidence/2680/evidence.json --gate-adapter go --gate-lock-scope host --allow-file docs/evidence/2680/claim-base.json --allow-file scripts/escalation_router.sh --allow-file scripts/escalation_causes.sh --plan-hash be46afcdb282f88ca3b50a777ccc065763e696c7b9b478b8f843ac0628197b7b --report docs/evidence/2680/pre-ready-2680.json
- 结果：**RESULT: PASS** —— P1/P2/P3/P4/P6/P9/P11/P12/P13/P14/P17/P18/P19 全部 PASS；P5 N/A（仓库根无 go.mod / package.json，后端全包构建与定向测试由 P4 的 5 条 affected-cmd 覆盖：go build ./... + TestExport + TestImport + TestHandlerDBUnavailable500WithLog2680 + 全包编译冒烟）；P7/P8/P10 N/A（无契约文件、无 panel/clarify 改动、无第三方审计报告引用）；P15/P16 N/A（计划无 Batch Gate Reference、无 UI render 行）。
- 报告：`docs/evidence/2680/pre-ready-2680.json`（overall=PASS，plan_sha256=be46afcd…，provenance commit=9c07e72e3…，dirty=false）。
- 说明：--allow-file 三项都**不属于**本单变更 —— `docs/evidence/2680/claim-base.json` 是 claim-base.sh record 的认领基线元数据；`scripts/escalation_router.sh` 与 `scripts/escalation_causes.sh` 是 prepare.sh 为工作流生成的软链接（指向 ~/.config/opencode/scripts/ 下同名脚本），随 worktree 创建出现，未入库也非本单改动。

*Model: DeepSeek V4.1 Flash 1017*
