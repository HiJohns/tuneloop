## Accepted Plan — #2683 [Follow-up] 请求期 `database.GetDB()` 未初始化即 panic（100 文件 / 449 处收敛）

Tags: code:go

> **Revision R2（2026-11-29）**：按 `AGENTS.md` 当日新规「行级验收禁全量」，R6 证据**不再包含** `go test ./...`（含 `-run '^$'` 形式）：全包编译由 `go build ./...` + `go vet ./...` 覆盖，全量回归由 `pre-ready` 的 P5 baseline 差分承担；middleware 既有套件改为包级 `-run 'Test'`。其余矩阵/合同行不变。

### 缺陷（与 #2680 同族，不同分支）

| # | 事实 | 依据 |
|---|---|---|
| 1 | `database.GetDB()` 在全局连接未安装时 `panic("database not initialized, call InitDB first")` | `backend/database/db.go`（`GetDB`） |
| 2 | `backend/handlers` 非测试代码仍有 **449 处** / 100 文件直接调用（其中 `testfixtures/db.go` 1 处为测试机件，生产 448 处 / 99 文件） | `git grep -c 'database\.GetDB()' -- 'backend/handlers/*.go' ':(exclude)backend/handlers/*_test.go'` |
| 3 | 这些调用点全部落在 `/api` 路由组内，请求期一旦全局连接不可用即 panic；`gin.Default()` 的 Recovery 只会给出 **无 body 的 500**，客户端无法判定、日志无端点上下文 | `backend/main.go`（`api := r.Group("/api")`，`setupAPIRoutes` 无 `r.GET` 直挂）；`main_*` 见 Input Truth |
| 4 | 其中 **4 处** 在 goroutine / 后台服务里取连接，panic **不会被 Recovery 捕获**，会直接终止进程（崩溃循环风险，参见 #1913 停机教训） | `backend/handlers/reserved_order_scheduler.go:18`、`backend/handlers/logistics_monitor.go:44`、`backend/handlers/auto_confirm.go:26`、`backend/handlers/public.go:39` |
| 5 | #2680 已冻结「不改 `GetDB()` panic 语义、不逐个迁移调用点」，并把该 panic 面登记为另单收敛（D2/D7 + Out of Scope） | #2680 Accepted Plan（`issuecomment-7259351082`） |
| 6 | #2680 引入的 `GetDBOrNil()` 与 `handlerDB(c)` 已合入 `origin/develop`（`backend/handlers/handler_db.go` blob 与 `origin/issue-2680` 一致） | `git ls-tree origin/develop backend/handlers/handler_db.go` |

### 根因与修复策略

根因是**共享层缺失前置不变量**：没有任何一处保证「进入 handler 时全局连接已安装」，于是 449 个调用点各自承担 panic 风险。

按 `AGENTS.md`「根因下沉预判」与「>3 文件须拆分」，**不做 449 处逐点改写**（100 文件、无行为收益、冲突面极大），改为：

1. **请求期**：在 `/api` 路由组上安装**唯一**的数据库前置校验中间件。连接不可用 → 记结构化日志 + `500 / 50001 / "Database connection not available"` + `Abort`，**handler 不执行，因此不 panic**。两套 router（pc / mobile）共用 `setupAPIRoutes`，所以一处接线即全覆盖。
2. **异步/后台期**（4 处，中间件管不到）：改为 `GetDBOrNil()` + nil 短路 + 跳过日志，**禁止在 goroutine 内 panic**；同时修正 `Stop()` 在「未启动」时阻塞的隐患（否则改动会引入关机挂死）。
3. **迁移计数**：改后 `database.GetDB()` 剩 444 处 / 96 文件，**逐域声明保留理由**（域内全部落在受保护的 `/api` 组内，`scripts/inventory-2683.sh` 可机械复核），4 处异步点完成迁移。

### 变更点

1. **新增 `backend/middleware/database_guard.go`**
   - `func RequireDatabase() gin.HandlerFunc`：`database.GetDBOrNil() == nil` → `log.Printf("[ERROR] database connection unavailable: stage=api-middleware handler=%s path=%s method=%s", c.FullPath(), path, method)` → `c.AbortWithStatusJSON(500, {"code":50001,"message":"Database connection not available"})`；否则 `c.Next()`。
   - 包级常量 `DBUnavailableCode = 50001` / `DBUnavailableMessage = "Database connection not available"`，与 #2680 `handler_db.go` 的既有契约**逐字一致**（测试断言两条路径响应体完全相同，防止漂移）。
2. **`backend/main.go`**：新增 `func newAPIGroup(r *gin.Engine) *gin.RouterGroup { return r.Group("/api", middleware.RequireDatabase()) }`，`setupAPIRoutes` 内 `api := r.Group("/api")` 改为 `api := newAPIGroup(r)`（生产接线即被测函数，避免「测试自建链」）。
3. **`backend/handlers/reserved_order_scheduler.go`**：把 `db := database.GetDB()` 从 goroutine 内提到 goroutine 之前，改为 `GetDBOrNil()` + nil 短路日志 `[ReservedOrderScheduler] database unavailable; scheduler not started`，非 nil 才 `go func`。
4. **`backend/handlers/logistics_monitor.go`**：`Start()` 先 `GetDBOrNil()`；nil → 记 `[LogisticsMonitor] database unavailable; monitor not started` 并返回；非 nil 则缓存到结构体，`check()` 使用缓存连接；`Stop()` 未启动时立即返回（不阻塞）。
5. **`backend/handlers/auto_confirm.go`**：`Start()` 同上（nil → 日志 + 返回，`ticker` 保持 nil）；`Stop()` 在 `ticker == nil` 时直接返回，避免 `s.done <- true` 永久阻塞造成关机挂死。
6. **`backend/handlers/public.go`**：异步同步分支改为 `syncDB := database.GetDBOrNil()`，nil → 记 `[resolveTenantName] database unavailable; skip tenant sync` 并 return。
7. **新增 `backend/main_2683_test.go`**（`package main`，**不需要数据库**）：用 `newAPIGroup` 构造同生产路由链，覆盖
   - R1 契约（500/50001/message/日志 token/handler 未执行/与 `handlerDB` 契约一致）；
   - R2 非 `/api` 静态路径不受影响；
   - R3 12 个域各 1 个真实 handler 的负例（`SetDB(nil)` 下 500 + 50001 + 日志 + **0 panic**），并用无中间件红样本证明这些 handler 在无保护时**必然 panic**（`UNGUARDED_PANIC=12`）；
   - R4 三个后台服务 nil 下启动不 panic、`Stop()` 不挂死。
8. **新增 `scripts/inventory-2683.sh`**：输出全量调用点清单（`file:line`）+ 12 域分组计数 + 保留理由 token + 迁移计数 + 接线断言（`GUARD_WIRED` / `API_ROUTES_OUTSIDE_API=0` / `UNCLASSIFIED=0`）。
9. **新增 `scripts/verify-2683.sh`**：`r1..r6` 子命令，产出 `docs/evidence/2683/` 六个产物（首行 provenance `# build=1.0.<短码> commit=<40位> dirty=false`）。
10. **证据落盘**：`docs/evidence/2683/{plan.md,evidence.json,summary.md,R1..R6,pre-ready-2683.json}`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| 请求期连接缺失 → 可判定 500 + 日志、handler 不执行 | `backend/middleware/database_guard.go`、`backend/main.go`、`backend/main_2683_test.go` | `newAPIGroup` 构造的 `/api/probe/guard`（生产同一接线函数） | `database.SetDB(nil)`，未注入 `c.Set("db")` | backend（单元，无需真库） | `GUARD_HTTP=500` `GUARD_CODE=50001` `GUARD_LOG_HIT=1` `HANDLER_NOT_CALLED=1` `CONTRACT_MATCH=1` | R1 |
| 非 `/api` 路径（静态/SPA）不被拦截 | `backend/middleware/database_guard.go`、`backend/main_2683_test.go` | 引擎级 `/uploads/probe.txt` 与 SPA fallback（不经 `/api` 组） | `database.SetDB(nil)` | backend（单元） | `NONAPI_HTTP=200` `NONAPI_BODY=ok` `GUARD_SCOPE_API_ONLY=1` | R2 |
| 12 个域端点负例：不 panic 且响应可判定；无保护红样本必 panic | `backend/main_2683_test.go`（12 域真实 handler 的代表性用例） | `/api/<domain>/probe`（12 条） | `database.SetDB(nil)` | backend（单元） | `DOMAINS_TOTAL=12` `DOMAINS_OK=12` `GUARDED_PANIC=0` `UNGUARDED_PANIC=12` `DOMAIN_CODE_50001=12` `DOMAIN_LOG_HITS_GE_12=1` | R3 |
| 后台/异步 4 点改 nil-safe，且不引入关机挂死 | `backend/handlers/reserved_order_scheduler.go`、`backend/handlers/logistics_monitor.go`、`backend/handlers/auto_confirm.go`、`backend/handlers/public.go` | `NewAutoConfirmService().Start()` / `NewLogisticsMonitor().Start()` / `StartReservedOrderScheduler()` | `database.SetDB(nil)` | backend（单元） | `AUTOCONFIRM_SKIP=1` `AUTOCONFIRM_STOP_OK=1` `LOGISTICS_SKIP=1` `LOGISTICS_STOP_OK=1` `RESERVED_SKIP=1` `START_PANIC=0` `BACKGROUND_GETDB=0` `BACKGROUND_GETDBOR_NIL=4` | R4 |
| 全仓调用点清单 + 逐域保留理由 + 迁移计数 + 接线证明 | `scripts/inventory-2683.sh` | 修后工作树（fix commit） | 工作树干净 | backend（静态扫描） | `FINAL_SITES=444` `FINAL_FILES=96` `MIGRATED=4` `UNCLASSIFIED=0` `DOMAIN_COUNT=12` `GUARD_WIRED=1` `API_ROUTES_OUTSIDE_API=0` | R5 |
| 构建 / 格式 / 全包类型检查 / 定向测试 / 既有 middleware 套件不回归 | `backend/main.go`、`backend/middleware/database_guard.go`、`backend/handlers/auto_confirm.go`、`backend/handlers/logistics_monitor.go`、`backend/handlers/reserved_order_scheduler.go`、`backend/handlers/public.go`、`backend/main_2683_test.go` | `scripts/verify-2683.sh r6` | 修后树（fix commit） | backend | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_COMPILE_SMOKE_OK=1` `TARGETED_TESTS_OK=1` `MIDDLEWARE_SUITE_OK=1` | R6 |

### Input Truth & Tool Preflight

- **source of truth**：`origin/develop`。开工前 `git fetch origin`，以 `origin/develop` 建 worktree；先确认 `backend/database/db.go` 同时存在 `GetDB()`（panic 语义冻结，#2680 D2）与 `GetDBOrNil()`（nil-safe）。若 `GetDBOrNil` 不存在 → 停止（#2680 未合入，说明基线异常）。
- **计数口径（可复核）**：`git grep -c 'database\.GetDB()' -- 'backend/handlers/*.go' ':(exclude)backend/handlers/*_test.go'` → 449 处 / 100 文件；其中 `backend/handlers/testfixtures/db.go` 是**测试机件**（仅 `*_test.go` 引用，`ResetTestDB`），生产口径 = 448 处 / 99 文件。12 域分组由 `scripts/inventory-2683.sh` 内固定清单定义，**未匹配到任何域的文件必须让脚本失败**（`UNCLASSIFIED>0` → exit 1），禁止静默吞掉。
- **路由覆盖面（静态前提）**：`backend/main.go` 的 `setupAPIRoutes` 内只有 `api := r.Group("/api")` 一个挂载点，无 `r.GET/POST/...` 直挂；`setupAPIRoutes` 被 pc/mobile 两套 router 各调用一次（:1297 / :1327）。因此「`/api` 组长装中间件」= 全部 handler 路由受保护；`Static`/`NoRoute`/SPA fallback 不在组内，天然不受影响。
- **中间件链顺序**：engine 级 `gin.Default()`（Logger→Recovery）→ `cors.Default()` → 组级 `RequireDatabase`（组构造器先于 `api.Use(CultureMiddleware())`）。即守卫早于鉴权与业务 handler，晚于 CORS（保证 500 也带 CORS 头）。
- **既有契约权威**：`500 / code 50001 / "Database connection not available"` 与日志 token `database connection unavailable` 来自 #2680 `handler_db.go`（D3/D4 冻结）。本单守卫输出必须与之一致，由 R1 的 `CONTRACT_MATCH=1` 直接对拍，**不允许改 #2680 的 `handler_db.go`**。
- **测试前置**：本单全部断言**不需要 PostgreSQL**（不建真库、不做 migration），因此证据不受 `TUNELOOP_TEST_ALLOW_SKIP` 影响；`go test .` 只跑 `package main` 的守卫/域扫描/后台用例，既有 `backend/middleware` 套件原样执行。
- **工具盲区（诚实标注）**：① 「某个 handler 是否只经 `/api` 暴露」是**静态**判定（`setupAPIRoutes` 无直挂 + 组挂载），不做调用图分析；② 域扫描用「每域 1 个代表性 handler」而非 444 个调用点逐个跑（中间件在路由层拦截，与具体 handler 无关）；③ `gofmt`/`go vet` 覆盖编译期问题，不覆盖语义。
- **基线风险**：`backend/main.go` 目前无 `*_test.go`；本单新增 `backend/main_2683_test.go` 后，`go test ./...` 会首次编译该测试包——若它触发了 main 包内不可测依赖，首选仍是**保持测试在 `package main` 内、只用 gin + handlers + database 三个包**，不回退到「只做静态断言」。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 收敛方式 | **共享层前置校验**（`/api` 组中间件），**不**逐个改写 448 个请求期调用点；理由：根因下沉（AGENTS「根因下沉预判」）、100 文件超出单 Issue 边界、逐点改写不产生额外可观测收益。保留理由逐域声明 + 机械复核（R5） |
| D2 | 中间件位置 | 装在 `newAPIGroup`（`/api` 组），**不**装 engine 级：静态资源/SPA fallback/`NoRoute` 在 DB 不可用时仍可加载页面，便于用户看到错误提示而非白屏 |
| D3 | 失败响应口径 | 沿用 #2680 `500 / 50001 / "Database connection not available"`（不改前端契约、不改错误码）；**不用** 503：前端与既有单测按 50001 分支处理，改码会引入跨端回归 |
| D4 | 日志 token | `[ERROR] database connection unavailable: stage=api-middleware handler=<FullPath> path=<url> method=<method>`；断言子串 `database connection unavailable` + `stage=api-middleware`（与 HTTP 码解耦，避免断言过脆） |
| D5 | `GetDB()` 语义 | **不改**（保持 panic）。#2680 D2 冻结，且改为返回 nil 会让 448 处调用点在 nil 上静默失败，风险更大 |
| D6 | `/api/health` 与 `/api/config` | 在受保护组内：全局连接缺失时返回 500（fail-fast 语义），**声明为有意行为**；正常态（连接已安装）行为与现状完全一致，0 处断言翻转 |
| D7 | 异步 4 点 | 必须迁移为 `GetDBOrNil()` + nil 短路 + 跳过日志；**禁止**在 goroutine 内 panic（Recovery 捕获不到 → 进程退出 → 崩溃循环） |
| D8 | `Stop()` 语义 | `Start()` 未真正启动时 `Stop()` 必须立即返回（不阻塞、不 panic）；否则「连接缺失」场景会从 panic 变成**关机挂死**，属更差缺陷。R4 用 `*_STOP_OK=1` + 超时护栏断言 |
| D9 | 逐域负例选取 | 12 域各取 1 个「首句 `db := database.GetDB()`」的导出 handler（清单见 R5 输出：D01 `(&handlers.UserRentalHandler{}).ListContracts`、D02 `handlers.GetInstrumentLevels`、D03 `handlers.ListMerchantRepairServices`、D04 `(&handlers.UserStaffHandler{}).ListStaff`、D05 `handlers.GetMyRoles`、D06 `(&handlers.MerchantHandler{}).ListMerchants`、D07 `(&handlers.BannerHandler{}).ListBanners`、D08 `handlers.ListWarnings`、D09 `handlers.ListMembershipLevels`、D10 `handlers.ListPayments`、D11 `(&handlers.WarehouseHandler{}).ListOrders`、D12 `handlers.ListTransitOrders`）；红样本必须实测 `UNGUARDED_PANIC=12`，任一 handler 不再 panic → 换同域另一 handler，**不得放宽为 11** |
| D10 | 既有断言翻转 | **0 处**：不修改任何既有测试期望；`backend/middleware` 既有套件原样绿（R6 `MIDDLEWARE_SUITE_OK=1`） |
| D11 | 不新增开关 | 无 feature flag / 环境变量；守卫恒生效。回退 = 回退本提交（一层中间件 + 4 处 nil 短路，无数据面变更） |
| D12 | 迁移计数口径 | 迁移指「该处的取连接方式不再可能 panic」：444 处保留（受 `/api` 守卫保护，逐域理由 `guarded-api-group`）+ 4 处迁移（`background-nilsafe`）= 448 全覆盖；`testfixtures/db.go` 1 处为测试机件，不计入生产分母（脚本显式 `TEST_FIXTURE_EXCLUDED=1`） |
| D13 | 证据里的全量测试 | 依「行级验收禁全量」：证据脚本**不跑** `go test ./...`（任何 `-timeout` 都不豁免）；R6 只跑 `go build ./...`、`go vet ./...`、定向 `-run` 测试、`go test ./middleware -run 'Test'`。全量回归归 P5 baseline 差分；若审计要求全量，走 `### Batch Gate Reference` 或 `evidence_type: batch`，不得塞进 R6 产物 |

### Out of Scope

- `GetDB()` 的 panic 语义改造（D5 冻结）；`backend/handlers/handler_db.go` 与 #2680 冻结合同的任何改动。
- 请求期调用点逐点改写为 `handlerDB(c)`（D1 放弃；若 Owner 后续要求逐点迁移，另立 Issue 并按域拆分约 10 个子任务）。
- `backend/services/**`、`backend/middleware/**`、`backend/internal/**` 后台调度器/中间件内的 37 处 `database.GetDB()`（`services/*_scheduler`、`audit_logger` 等）：它们只在 `main` 完成 `InitDB → SetDB` 之后启动，`dbInstance` 不可能为 nil；同类收敛另立 Issue，不在本单扩面。
- handler 内部对「连接存在但查询失败」的错误处理（属既有各 handler 语义，`瞬时不可用` 由各 handler 已有错误分支承担）。
- 前端提示文案与交互改造、预生产/生产部署与真机复核（属 ops/发布侧）。
- 12 域的**逐点** panic 面清单扩展到 444 个函数级调用图分析（本单只做路由层保护 + 文件级清单）。

### G0 Golden Acceptance

| 行 | fixture | 执行 | 产物 | 断言 | 负例 |
|---|---|---|---|---|---|
| R1 | `database.SetDB(nil)`；`newAPIGroup(gin.New()+CustomRecovery)` 上挂 `/api/probe/guard`（handler 计数自增后写 200） | `bash scripts/verify-2683.sh r1 > docs/evidence/2683/R1-guard-contract.txt` | `docs/evidence/2683/R1-guard-contract.txt` | `GUARD_HTTP=500` `GUARD_CODE=50001` `GUARD_MESSAGE_OK=1` `GUARD_LOG_HIT=1` `HANDLER_NOT_CALLED=1` `CONTRACT_MATCH=1` | handler 被执行（计数未保持 0）或码非 50001 或日志缺失 → FAIL |
| R2 | `database.SetDB(nil)`；引擎级 `/uploads/probe.txt` 与 SPA fallback 路由（不经 `/api` 组） | `bash scripts/verify-2683.sh r2 > docs/evidence/2683/R2-static-passthrough.txt` | `docs/evidence/2683/R2-static-passthrough.txt` | `NONAPI_HTTP=200` `NONAPI_BODY=ok` `GUARD_SCOPE_API_ONLY=1` | 非 API 路径被 500 拦截 → FAIL |
| R3 | `database.SetDB(nil)`；12 域 × 真实 handler 挂在同一 `/api` 组；对照组去掉守卫 | `bash scripts/verify-2683.sh r3 > docs/evidence/2683/R3-domain-sweep.txt` | `docs/evidence/2683/R3-domain-sweep.txt` | `DOMAINS_TOTAL=12` `DOMAINS_OK=12` `GUARDED_PANIC=0` `UNGUARDED_PANIC=12` `DOMAIN_HTTP_500=12` `DOMAIN_CODE_50001=12` `DOMAIN_LOG_HITS_GE_12=1` | 任域未返回 500/50001、或守卫组出现 panic、或红样本 panic 数 ≠ 12 → FAIL |
| R4 | `database.SetDB(nil)`；`AutoConfirmService.Start/Stop`、`LogisticsMonitor.Start/Stop`、`StartReservedOrderScheduler` | `bash scripts/verify-2683.sh r4 > docs/evidence/2683/R4-background-nilsafe.txt` | `docs/evidence/2683/R4-background-nilsafe.txt` | `AUTOCONFIRM_SKIP=1` `AUTOCONFIRM_STOP_OK=1` `LOGISTICS_SKIP=1` `LOGISTICS_STOP_OK=1` `RESERVED_SKIP=1` `START_PANIC=0` `BACKGROUND_GETDB=0` `BACKGROUND_GETDBOR_NIL=4` | 启动 panic / `Stop()` 超时挂死 / 4 文件中仍存在 `database.GetDB()` → FAIL |
| R5 | 修后工作树（fix commit，`git status --untracked-files=no` 为空） | `bash scripts/inventory-2683.sh > docs/evidence/2683/R5-inventory.txt` | `docs/evidence/2683/R5-inventory.txt` | `FINAL_SITES=444` `FINAL_FILES=96` `MIGRATED=4` `UNCLASSIFIED=0` `DOMAIN_COUNT=12` `GUARD_WIRED=1` `API_ROUTES_OUTSIDE_API=0` `TEST_FIXTURE_EXCLUDED=1` | 出现未归类文件、计数漂移、`newAPIGroup` 未接线、或 `/api` 之外出现 handler 直挂 → FAIL |
| R6 | 修后树（fix commit） | `bash scripts/verify-2683.sh r6 > docs/evidence/2683/R6-go-gate.txt` | `docs/evidence/2683/R6-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_COMPILE_SMOKE_OK=1` `TARGETED_TESTS_OK=1` `MIDDLEWARE_SUITE_OK=1` | 编译/格式/vet/定向测试/既有 middleware 套件任一失败 → FAIL |

### Evidence Types

| 行 | 类型 | 说明 |
|---|---|---|
| R1 | unit | 生产接线函数 `newAPIGroup` + 真实中间件；不需要数据库 |
| R2 | unit | 引擎级非 API 路由（不经 `/api` 组） |
| R3 | unit（域覆盖） | 12 域真实 handler + 有/无守卫对照（红绿同 fixture 可重放） |
| R4 | unit | 后台服务 nil 启动 + `Stop()` 超时护栏；静态断言 4 文件取连接方式 |
| R5 | static | `git grep` 清单 + 域分组 + 接线断言（标注为静态证据，不做运行时替代） |
| R6 | build | `go build ./...` + `gofmt` + `go vet ./...`（全包类型检查，含测试文件）+ 定向 `-run` 测试 + `go test ./middleware -run 'Test'`（包级既有套件，非全仓） |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2683.sh r1 > docs/evidence/2683/R1-guard-contract.txt` | `docs/evidence/2683/R1-guard-contract.txt` | exit 0 且含 `GUARD_HTTP=500` `GUARD_CODE=50001` `GUARD_MESSAGE_OK=1` `GUARD_LOG_HIT=1` `HANDLER_NOT_CALLED=1` `CONTRACT_MATCH=1` | PASS（6 token） | handler 被执行或码非 50001 或日志缺失 → FAIL | dev |
| R2 | `bash scripts/verify-2683.sh r2 > docs/evidence/2683/R2-static-passthrough.txt` | `docs/evidence/2683/R2-static-passthrough.txt` | exit 0 且含 `NONAPI_HTTP=200` `NONAPI_BODY=ok` `GUARD_SCOPE_API_ONLY=1` | PASS（3 token） | 非 API 路径被 500 拦截 → FAIL | dev |
| R3 | `bash scripts/verify-2683.sh r3 > docs/evidence/2683/R3-domain-sweep.txt` | `docs/evidence/2683/R3-domain-sweep.txt` | exit 0 且含 `DOMAINS_TOTAL=12` `DOMAINS_OK=12` `GUARDED_PANIC=0` `UNGUARDED_PANIC=12` `DOMAIN_HTTP_500=12` `DOMAIN_CODE_50001=12` `DOMAIN_LOG_HITS_GE_12=1` | PASS（7 token） | 任域缺 500/50001、守卫组出现 panic、红样本 panic 数 ≠ 12 → FAIL | dev |
| R4 | `bash scripts/verify-2683.sh r4 > docs/evidence/2683/R4-background-nilsafe.txt` | `docs/evidence/2683/R4-background-nilsafe.txt` | exit 0 且含 `AUTOCONFIRM_SKIP=1` `AUTOCONFIRM_STOP_OK=1` `LOGISTICS_SKIP=1` `LOGISTICS_STOP_OK=1` `RESERVED_SKIP=1` `START_PANIC=0` `BACKGROUND_GETDB=0` `BACKGROUND_GETDBOR_NIL=4` | PASS（8 token） | 启动 panic 或 `Stop()` 挂死或 4 文件仍含 `database.GetDB()` → FAIL | dev |
| R5 | `bash scripts/inventory-2683.sh > docs/evidence/2683/R5-inventory.txt` | `docs/evidence/2683/R5-inventory.txt` | exit 0 且含 `FINAL_SITES=444` `FINAL_FILES=96` `MIGRATED=4` `UNCLASSIFIED=0` `DOMAIN_COUNT=12` `GUARD_WIRED=1` `API_ROUTES_OUTSIDE_API=0` `TEST_FIXTURE_EXCLUDED=1` | PASS（8 token） | 未归类文件 / 计数漂移 / 接线缺失 → FAIL | dev |
| R6 | `bash scripts/verify-2683.sh r6 > docs/evidence/2683/R6-go-gate.txt` | `docs/evidence/2683/R6-go-gate.txt` | exit 0 且含 `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_COMPILE_SMOKE_OK=1` `TARGETED_TESTS_OK=1` `MIDDLEWARE_SUITE_OK=1` | PASS（6 token） | 编译/格式/vet/冒烟/定向/套件任一失败 → FAIL | dev |

### Artifact Provenance

- R1–R6 产物首行统一：`# build=1.0.<短码> commit=<40位> dirty=false`（三 token：`# build=1.0.` / `# commit=` / `# dirty=false`），由 `scripts/verify-2683.sh` / `scripts/inventory-2683.sh` 在 fix commit 之后、`git status --untracked-files=no` 为空时写入。
- `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`
- 产物（每行一个）：
  - `docs/evidence/2683/R1-guard-contract.txt`
  - `docs/evidence/2683/R2-static-passthrough.txt`
  - `docs/evidence/2683/R3-domain-sweep.txt`
  - `docs/evidence/2683/R4-background-nilsafe.txt`
  - `docs/evidence/2683/R5-inventory.txt`
  - `docs/evidence/2683/R6-go-gate.txt`
- `docs/evidence/2683/evidence.json`（每行 `pass=true`、`dirty=false`、`commit` = 本单 fix commit、`plan_sha256` = plan.md 原文 hash）
- `docs/evidence/2683/plan.md`（= 本评论原文，`scripts/plan-source.sh --issue 2683 --fresh` 必须 FRESH 命中）

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 共享层不变量 | 449 个调用点各自假设「连接已安装」，无人负责该前置条件 | 把前置条件收敛为 `/api` 组唯一守卫（R1） |
| 逐点修补诱因 | 「哪里 panic 就改哪里」会变成 100 文件、无法对账 | 逐点改写被 D1 明确否决；改为逐域理由 + 机械计数（R5） |
| 后台崩溃面 | 中间件只保护请求链，goroutine 内 panic 会终止进程（#1913 停机教训） | 异步 4 点单独迁移 + nil 短路（R4） |
| 改动引入新缺陷 | nil 短路让 `Start()` 提前返回，原 `Stop()` 会永久阻塞 → 关机挂死 | D8 + `*_STOP_OK` 超时护栏（R4） |
| 测试替身 | #2680 教训：测试自建注入掩盖生产缺陷 | 守卫测试走**生产接线函数** `newAPIGroup`，不另建链（R1/R2/R3） |
| 断言形态 | 「不 panic」若只断言 500 就无法区分 Recovery 兜底与前置拦截 | 自定义 Recovery 计数：守卫组 `GUARDED_PANIC=0`、红样本 `UNGUARDED_PANIC=12`（R3） |
| 可观测性 | 原状是无 body 500 + 无端点上下文 | 统一日志 token `database connection unavailable` + `stage=api-middleware`（R1） |
| 契约漂移 | 守卫与 `handler_db.go` 各写一份 50001，容易分叉 | `CONTRACT_MATCH=1` 对拍两路响应体（R1） |
| 范围纪律 | 顺手把 448 处全改会扩大风险且无收益 | D1 + Out of Scope 显式排除；services 侧另单 |
| 计数可信度 | 「449 处」若不机械复核就无法验收 | `inventory-2683.sh` 固定域清单，未归类即失败（R5） |

### Dependencies

无

### Workload

- Size: L
- Basis: 9 个代码/脚本文件（2 新增 Go、4 改 handler、1 改 main、2 新增脚本）+ 1 个新增测试文件 + 6 条证据行 + 10 个证据产物；无 migration、无前端、无跨仓依赖，但涉及 12 域验收与后台服务语义（`Stop()`）变更
- Confidence: medium（D8/D9 的 `Stop()` 与红样本 panic 计数需实测校准；其余为确定性静态断言）

### Files（变更文件清单）

- `backend/middleware/database_guard.go`
- `backend/main.go`
- `backend/main_2683_test.go`
- `backend/handlers/auto_confirm.go`
- `backend/handlers/logistics_monitor.go`
- `backend/handlers/reserved_order_scheduler.go`
- `backend/handlers/public.go`
- `scripts/inventory-2683.sh`
- `scripts/verify-2683.sh`
- `docs/evidence/2683/plan.md`
- `docs/evidence/2683/evidence.json`
- `docs/evidence/2683/summary.md`
- `docs/evidence/2683/R1-guard-contract.txt`
- `docs/evidence/2683/R2-static-passthrough.txt`
- `docs/evidence/2683/R3-domain-sweep.txt`
- `docs/evidence/2683/R4-background-nilsafe.txt`
- `docs/evidence/2683/R5-inventory.txt`
- `docs/evidence/2683/R6-go-gate.txt`
- `docs/evidence/2683/pre-ready-2683.json`

*Model: DeepSeek V4.1 Flash 1017*


