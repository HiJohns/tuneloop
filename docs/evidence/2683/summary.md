# #2683 — 请求期/后台期数据库连接前置守卫（Work Summary）

Follow-up of #2680。根因：`database.GetDB()` 在全局连接未安装时 panic，`backend/handlers`
99 个生产文件 / 448 处请求期调用各自承担该风险；gin Recovery 只给无 body 的 500，运维与
客户端都无法判定。本单把「进入 handler 时连接已安装」收敛为 `/api` 组唯一守卫，并把 4 处
goroutine 内取连接改为 nil-safe（panic 不被 Recovery 捕获 → 进程退出）。

## 1. 变更内容

| 文件 | 变更 |
|---|---|
| `backend/middleware/database_guard.go`（新增） | `RequireDatabase()`：`GetDBOrNil()==nil` → 结构化日志 + `500 / 50001 / "Database connection not available"` + Abort；常量与 #2680 `handler_db.go` 逐字一致 |
| `backend/main.go` | 新增 `newAPIGroup(r *gin.Engine) *gin.RouterGroup`；`setupAPIRoutes` 的 `r.Group("/api")` → `newAPIGroup(r)`（pc/mobile 两套 router 共用，一处接线全覆盖） |
| `backend/handlers/reserved_order_scheduler.go` | `GetDBOrNil()` 在起 goroutine **之前**判定；nil → `[ReservedOrderScheduler] database unavailable; scheduler not started` 并返回 |
| `backend/handlers/logistics_monitor.go` | `Start()` 先 `GetDBOrNil()`，非 nil 缓存到结构体、`check()` 用缓存连接；`Stop()` 未启动立即返回 |
| `backend/handlers/auto_confirm.go` | `Start()` nil 短路（`ticker` 保持 nil）；`Stop()` 在 `ticker == nil` 时立即返回（避免 `s.done <- true` 永久阻塞 → 关机挂死） |
| `backend/handlers/public.go` | `resolveTenantName` 异步同步分支改 `GetDBOrNil()` + nil 跳过日志 |
| `backend/main_2683_test.go`（新增） | R1 守卫契约 + handlerDB 响应体对拍；R2 非 `/api` 直通；R3 12 域真实 handler 负例 + 无守卫红样本；R4 后台服务 nil 启动/Stop 不阻塞。全部走**生产接线函数** `newAPIGroup`，不需 PostgreSQL |
| `scripts/inventory-2683.sh`（新增） | 全量调用点清单 + 12 域分组（固定清单，未归类即失败）+ 迁移计数 + 接线断言 |
| `scripts/verify-2683.sh`（新增） | `r1..r6` 证据生成器（provenance 首行、重命令经 heavy-run 取锁） |

## 2. 迁移计数（D1/D12 口径）

- 收敛方式：共享层前置校验（D1），**不**逐点改写 448 处。
- 开始：449 处 / 100 文件（含 `handlers/testfixtures/db.go` 1 处测试机件）；生产口径 448 处 / 99 文件。
- 结束：`FINAL_SITES=444`（生产，受 `/api` 守卫保护，逐域理由 `guarded-api-group`）+ `MIGRATED=4`（`background-nilsafe`）= 448 全覆盖；`FINAL_FILES=96`。
- 机械复核：`scripts/inventory-2683.sh`（`UNCLASSIFIED=0` 否则 exit 1）。

## 3. 验证

- 定向测试（本单）：`go test . -run '2683'`（4 个测试，全部走生产接线；无需数据库）
- 全包：`go build ./...` + `go vet ./...`（D13：**不跑** `go test ./...`，全量回归由 pre-ready P5 baseline 差分承担）
- 既有套件：`go test ./middleware -run 'Test'`
- 证据：`docs/evidence/2683/R1..R6` + `evidence.json`

## 4. 证据形态

| 行 | artifact | 关键断言 |
|---|---|---|
| R1 | `R1-guard-contract.txt` | `GUARD_HTTP=500` `GUARD_CODE=50001` `GUARD_MESSAGE_OK=1` `GUARD_LOG_HIT=1` `HANDLER_NOT_CALLED=1` `CONTRACT_MATCH=1` |
| R2 | `R2-static-passthrough.txt` | `NONAPI_HTTP=200` `NONAPI_BODY=ok` `GUARD_SCOPE_API_ONLY=1` |
| R3 | `R3-domain-sweep.txt` | `DOMAINS_TOTAL=12` `DOMAINS_OK=12` `GUARDED_PANIC=0` `UNGUARDED_PANIC=12` `DOMAIN_HTTP_500=12` `DOMAIN_CODE_50001=12` `DOMAIN_LOG_HITS_GE_12=1` |
| R4 | `R4-background-nilsafe.txt` | `AUTOCONFIRM_SKIP=1` `AUTOCONFIRM_STOP_OK=1` `LOGISTICS_SKIP=1` `LOGISTICS_STOP_OK=1` `RESERVED_SKIP=1` `START_PANIC=0` `BACKGROUND_GETDB=0` `BACKGROUND_GETDBOR_NIL=4` |
| R5 | `R5-inventory.txt` | `FINAL_SITES=444` `FINAL_FILES=96` `MIGRATED=4` `UNCLASSIFIED=0` `DOMAIN_COUNT=12` `GUARD_WIRED=1` `API_ROUTES_OUTSIDE_API=0` `TEST_FIXTURE_EXCLUDED=1` |
| R6 | `R6-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_VET_OK=1` `GO_COMPILE_SMOKE_OK=1` `TARGETED_TESTS_OK=1` `MIDDLEWARE_SUITE_OK=1` |

## 5. 红绿实证

- R1：守卫路径 500/50001/日志/`HANDLER_NOT_CALLED=1`；对拍 `handlerDB` 路径（`ExportInstruments`，无守卫直打 handler）响应体逐字一致 → `CONTRACT_MATCH=1`。
- R3：同一批 12 个真实 handler，挂守卫 `GUARDED_PANIC=0`；去掉守卫 `UNGUARDED_PANIC=12`（证明这些 handler 若无保护必然 panic，而非被 Recovery 兜底）。
- R4：`SetDB(nil)` 下 3 个服务启动不 panic（`START_PANIC=0`），`Stop()` ≤2s 返回（`*_STOP_OK=1`）；修复前 `AutoConfirmService.Stop()` 在未启动时阻塞在 `s.done <- true`。

## 6. Decision Lock 遵循

- D5 `GetDB()` panic 语义未改；D3/D4 契约与日志 token 未改；**未修改** `backend/handlers/handler_db.go`。
- D10：既有断言 0 处翻转（`go test ./middleware -run 'Test'` 原样绿）。
- D11：无 feature flag / 环境变量；回退 = 回退本提交。
- D13：证据脚本不跑 `go test ./...`。

*Model: DeepSeek V4.1 Flash 1017*

## 7. Pre-ready gate

RESULT: PASS（pre-ready-check.sh exit 0，报告 docs/evidence/2683/pre-ready-2683.json）

| 检查 | 结果 |
|---|---|
| P1 plan 四段 | PASS |
| P2 矩阵 6/6 | PASS |
| P3 证据路径持久化 | PASS |
| P4 affected-cmd（定向 + middleware 套件） | PASS |
| P6 变更文件均在计划内 | PASS |
| P11 fix commit 祖先 + 隔离 worktree | PASS |
| P12 Evidence Contract 6 行匹配 | PASS |
| P13 fix + 证据已在 origin/issue-2683 | PASS |
| P14 6 个 artifact provenance | PASS |
| P17 计划快照与评论一致 | PASS |
| P18 tooling_commit 一致 | PASS |
| P19 claim-base 祖先 | PASS |
| P5 | N/A（go.mod 在 backend/，仓库根无 go.mod；原因见 §3） |
| P15/P16 | N/A（无 Batch Gate Reference / 无 UI 行） |
