## Accepted Plan — #2677 [Follow-up of #2674] 中转网点改名 3 条新增分支的定向验证

> 来源：#2677（`followup:acceptance`，fingerprint=dcfea034c843；原单 #2674 已 `status:done` 且实现已合入 `origin/develop` `51685837a`）。
> 本单**只补可执行验证**：为 `UpdateAdminTransitSite` 的三条新增分支补定向集成用例与证据行；不改生产代码、不重开 #2674 的冻结合同（R1–R6 原样通过、零断言翻转）。

Tags: code:go

### 背景与缺口核对（代码为据，`origin/develop` `51685837a`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 冻结矩阵 R5 只覆盖空名 / 空白变体 / 未绑组织，R6 只覆盖 409 与 403（调用者**无** `organization_update` 位）——三条新增分支无任何证据行 | `docs/evidence/2674/R5-guards.txt`（7 token：EMPTY/VARIANT/NOORG）、`docs/evidence/2674/R6-iam-failure.txt`（6 token：409/403 无位）；`backend/handlers/transit_site_name_2674_test.go` 仅 6 个用例 |
| 2 | 平台锚点守卫：`strings.TrimSpace(org_id) == strings.TrimSpace(tenant_id)` → 400/40002「该中转网点是平台锚点组织，禁止改名」，位置在 IAM 调用之前 | `backend/handlers/transit_site_admin.go:232-238` |
| 3 | 403 降级：用户令牌 `ErrIAMForbidden` 且 `middleware.GetSysPerm` 含 `SysPermOrganizationUpdate`(bit13) → 服务凭据重试一次并留审计日志 | `backend/handlers/transit_site_admin.go:249-256` |
| 4 | 本地写失败且 IAM 已改名 → 500/50000「IAM 已改名，本地同步失败，请重试」 | `backend/handlers/transit_site_admin.go:289-293` |
| 5 | 同口径对称先例：普通网点侧已有锚点守卫与 403 降级用例（断言形态可对齐） | `backend/handlers/site_update_iam_first_2457_test.go:303`（`TestUpdateSite_ForbiddenEscalatesToServiceCredentials_2457`）、`:348`（`TestUpdateSite_AnchorGuard_2457`） |
| 6 | 现有夹具**无法表达**上述两条分支：fake 只能全局置 403/409（`renameMode` 不分令牌），router 固定 `SysPerm=0` | `backend/handlers/transit_site_name_2674_test.go:43-52`（fake 字段）、`:162-174`（router） |
| 7 | 本地失败注入已有仓内先例：GORM `Callback().Update().Before("gorm:update")` 按 `tx.Statement.Table` 定向注入错误，`t.Cleanup` 移除 | `backend/handlers/merchant_error_sanitize_2592_test.go:76-86` |

**结论**：缺口是「可执行验证」而非实现错误（三处代码逐行核对与冻结计划一致）。三条分支各补一个定向用例，共用一份 harness 产物；不新增生产代码。

### 变更点

1. **夹具增量（既有断言零改动）** `backend/handlers/transit_site_name_2674_test.go`：
   - `transitNameIAM2674` 新增 `userTokenStatus int`：仅当请求 `Authorization` 含 `test-user-token` 时把该状态码当作 PUT 结果（`0` = 不区分），用于「用户令牌 403 → 服务凭据 200」；
   - 新增 `transitNameRouterPerm2674(sysPerm int64)`，原 `transitNameRouter2674()` 改为等价委托 `transitNameRouterPerm2674(0)`（4 处既有调用点签名不变、行为不变）。
2. **新增用例** `backend/handlers/transit_site_name_2677_test.go`（复用 `seedTransitNameSite2674` / `doTransitNameJSON2674` / `codeOf2674` / `bit2674`）：
   - `TestUpdateTransitName2677_AnchorGuard`：夹具 `org_id == tenant_id`；(a) 提交新名 → 400/40002、IAM PUT 0、本地名不变；(b) 提交「现值 + 尾空格」→ 仍 400/40002、IAM PUT 仍 0（空白绕过被拦）；
   - `TestUpdateTransitName2677_ForbiddenEscalatesToServiceCredentials`：`userTokenStatus=403` + router sysperm 含 bit13 → 200、IAM PUT 恰好 2 次、首调用带用户令牌、次调用为服务凭据、本地名与 IAM 同串；
   - `TestUpdateTransitName2677_LocalWriteFailureAfterIAMRename`：IAM 改名成功后对 `sites` 表注入 UPDATE 失败 → 500/50000、message 含「请重试」、IAM 已记录新名、本地名保持旧值。
3. **新增 harness** `scripts/verify-2677.sh`（`r10` / `r11`；provenance 首行锚定 `fix(issue-2677)` 提交；`TUNELOOP_TEST_DB=tuneloop_test_2677`；重命令经 `heavy-run.sh`）。
4. **证据产物**：`docs/evidence/2677/` 下 R10 / R11 产物 + `evidence.json` + `plan.md` + `summary.md` + `pre-ready-2677.json`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| 中转改名三条新增分支的定向复验（平台锚点守卫 / 403 降级服务凭据 / 本地失败可重试出口） | `backend/handlers/transit_site_name_2677_test.go`、`backend/handlers/transit_site_name_2674_test.go` | `PUT /api/admin/transit-sites/:id` | (a) `org_id == tenant_id`，含「现值 + 尾空格」绕过变体 (b) `org_id ≠ tenant_id` + IAM 用户令牌 403 + actor 持 `organization_update` 位 (c) IAM 改名成功 + `sites` 表 UPDATE 注入失败 | backend（集成，fake IAM） | `ANCHOR_HTTP=400` `ANCHOR_CODE=40002` `ANCHOR_IAM_PUT_CALLS=0` `ANCHOR_LOCAL_UNCHANGED=1` `ANCHOR_BYPASS_HTTP=400` `ANCHOR_BYPASS_IAM_PUT_CALLS=0`；`ESCALATED_HTTP=200` `ESCALATED_IAM_PUT_CALLS=2` `ESCALATED_SERVICE_CREDENTIAL=1` `ESCALATED_NAMES_EQUAL=1`；`LOCALFAIL_HTTP=500` `LOCALFAIL_CODE=50000` `LOCALFAIL_MSG_RETRY=1` `LOCALFAIL_IAM_RENAMED=1` `LOCALFAIL_LOCAL_UNCHANGED=1` | R10 |
| 新用例可编译、gofmt 干净、中转与归一化既有用例零回归 | `backend/handlers/transit_site_name_2677_test.go`、`scripts/verify-2677.sh` | `bash scripts/verify-2677.sh r11` | 修后树（fix commit 之后） | backend（构建 + 定向回归） | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_REGRESSION_OK=1` | R11 |

### Input Truth & Tool Preflight

- **source of truth**：`origin/develop` `51685837a`（含中转名称归一化 + IAM-first 改名的实现）。
- **起始核对（缺失即停止，不得本地重写实现）**：`git grep -n "平台锚点组织" -- backend/handlers/transit_site_admin.go`、`git grep -n "escalated to service credentials" -- backend/handlers/transit_site_admin.go`、`git grep -n "IAM 已改名，本地同步失败，请重试" -- backend/handlers/transit_site_admin.go` 三处必须各自命中（`51685837a` 上分别位于 235 / 253 / 292 行）。
- **口径权威**：#2674 冻结矩阵与 Decision Lock D3/D4/D7（IAM-first、锚点守卫、失败不落笔 + 可重试出口）；锚点判定与空白绕过口径同 #2457 `TestUpdateSite_AnchorGuard_2457`。
- **夹具真相**：fake IAM 的 `PUT /api/v1/organizations/{id}` 成功路径必须回 `{"id":...}`（缺 `id` 会被 `updateOrganizationName` 判为「IAM 假失败」→ 证据误红）；服务凭据路径经 `/api/v1/auth/token` 取 `mock-client-token`。
- **损坏输入拒绝**：测试库不可写（`POSTGRES_PORT=15433` 连不上）→ 停止并报告基础设施问题，禁止把「连不上」写成断言放宽或 `t.Skip` 后仍宣告 PASS。
- **工具盲区（显式登记）**：本地失败注入是**进程内 GORM 回调**，只证明 handler 的失败分支与文案，不覆盖真实 PostgreSQL 错误码/事务回滚形态；不使用 DB 级故障注入。本单无前端改动，故无渲染级证据行，也不新增 UI 断言。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 本单边界 | 只补验证与证据；`backend/handlers/transit_site_admin.go` 保持已合入形态，**一行不改** |
| D2 | 缺陷出口 | 若新用例暴露实现缺陷 → 禁止改断言/放宽期望适配实现；按 `root_cause: scope_change` 走 `scripts/escalation_router.sh` 并另立修复单（责任人 Owner），本单不得就地改 handler |
| D3 | token 口径 | 大写键 + 行首 `fmt.Printf` + harness `grep -qxF` 精确整行匹配，与 R1–R6 一致；不复用同一份证据行覆盖不同分支 |
| D4 | 锚点判定 | 守卫以 `org_id == tenant_id`（去首尾空白）为唯一判定；「现值 + 尾空格」也必须先过守卫（`rawChanged` 先于 IAM、先于 `nameChanged`） |
| D5 | 降级重试 | 只允许**一次**降级，且第二次必须使用服务凭据（`Bearer mock-client-token`）；用户令牌必须是首次调用；调用计数必须恰好 2 |
| D6 | 失败注入 | 仅用 GORM `Update` 回调（`gorm:update` 之前、限定 `tx.Statement.Table == "sites"`）+ `t.Cleanup` 移除；禁止给 handler 加测试钩子/环境开关 |
| D7 | 既有断言 | **0 处翻转**：`transit_site_name_2674_test.go` 的既有用例（R1–R6）断言不变，仅新增字段与 router 变体；R11 回归行必须以原断言重跑通过 |
| D8 | 未决项 | 无未决产品/运营/合规项；如审计要求真实 DB 故障注入 → 另立 Follow-up（责任人 Architect 记录），本单阻塞该扩展 |

### Out of Scope

- `backend/handlers/transit_site_admin.go` 任何改动（含「顺手加固」与文案调整）。
- 中转网点创建 / 成员 / 路由 / 停用删除端点的行为与错误码。
- 前端（PC / H5 / weapp）反馈接线与渲染级验证（历史单的静态接线守卫继续有效，本单不重复）。
- 真实 IAM 与预生产环境验证（本单只用进程内 fake IAM）。
- 全量 `go test ./...`（批次 gate 职责；本单只跑定向回归）。
- 真实数据库故障注入（连接中断 / 死锁 / 唯一索引冲突）。

### G0 Golden Acceptance

| 行 | fixture | 执行 | 产物 | 断言 | 负例 |
|---|---|---|---|---|---|
| R10 | 三个夹具：(a) `OrgID == TenantID` 的锚点中转网点 (b) 普通中转网点 + fake IAM 对用户令牌返回 403、actor sysperm 含 bit13 (c) 普通中转网点 + `sites` 表 UPDATE 注入失败 | `bash scripts/verify-2677.sh r10 > docs/evidence/2677/R10-rename-branches.txt` | `docs/evidence/2677/R10-rename-branches.txt` | 15 token 全中：`ANCHOR_HTTP=400` `ANCHOR_CODE=40002` `ANCHOR_IAM_PUT_CALLS=0` `ANCHOR_LOCAL_UNCHANGED=1` `ANCHOR_BYPASS_HTTP=400` `ANCHOR_BYPASS_IAM_PUT_CALLS=0` `ESCALATED_HTTP=200` `ESCALATED_IAM_PUT_CALLS=2` `ESCALATED_SERVICE_CREDENTIAL=1` `ESCALATED_NAMES_EQUAL=1` `LOCALFAIL_HTTP=500` `LOCALFAIL_CODE=50000` `LOCALFAIL_MSG_RETRY=1` `LOCALFAIL_IAM_RENAMED=1` `LOCALFAIL_LOCAL_UNCHANGED=1`（`TOKENS_OK=15` + `R10_OK`） | 锚点守卫被绕过（IAM PUT 计数为 1、或空白绕过变体返回成功）；降级未发生（IAM PUT 计数为 1）或第二次仍用用户令牌（服务凭据 token 未出现）；本地失败被吞成 200 或错误码退化成 50000 以外 → FAIL |
| R11 | 修后树（fix commit 之后） | `bash scripts/verify-2677.sh r11 > docs/evidence/2677/R11-go-gate.txt` | `docs/evidence/2677/R11-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_REGRESSION_OK=1`（`R11_OK`） | 编译失败、gofmt 有差异、或既有中转/归一化/网点改名用例（含 R1–R6 原断言）回归 → FAIL |

### Evidence Types

| 行 | 类型 | 说明 |
|---|---|---|
| R10 | integration | handler + fake IAM（记录 PUT 名与 Authorization，可按令牌注入 403）+ GORM 失败注入 |
| R11 | build | `go build ./...` + `gofmt -l` + 定向回归（不跑全量） |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R10 | `bash scripts/verify-2677.sh r10 > docs/evidence/2677/R10-rename-branches.txt` | `docs/evidence/2677/R10-rename-branches.txt` | exit 0 且含 `ANCHOR_HTTP=400` `ANCHOR_CODE=40002` `ANCHOR_IAM_PUT_CALLS=0` `ANCHOR_LOCAL_UNCHANGED=1` `ANCHOR_BYPASS_HTTP=400` `ANCHOR_BYPASS_IAM_PUT_CALLS=0` `ESCALATED_HTTP=200` `ESCALATED_IAM_PUT_CALLS=2` `ESCALATED_SERVICE_CREDENTIAL=1` `ESCALATED_NAMES_EQUAL=1` `LOCALFAIL_HTTP=500` `LOCALFAIL_CODE=50000` `LOCALFAIL_MSG_RETRY=1` `LOCALFAIL_IAM_RENAMED=1` `LOCALFAIL_LOCAL_UNCHANGED=1` | PASS（15 token） | 锚点守卫被空白变体绕过、403 未降级为服务凭据（计数 1）、或本地写失败被吞成 200 → FAIL | dev |
| R11 | `bash scripts/verify-2677.sh r11 > docs/evidence/2677/R11-go-gate.txt` | `docs/evidence/2677/R11-go-gate.txt` | exit 0 且含 `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_REGRESSION_OK=1` | PASS（3 token） | 编译失败 / gofmt 差异 / 定向回归失败（含 R1–R6 断言漂移）→ FAIL | dev |

### Artifact Provenance

- R10 / R11 首行：`# build=1.0.<短码> # commit=<40 位> # dirty=false`（三 token：`# build=1.0.`、`# commit=`、`# dirty=false`）
- `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`
- 产物：
  - `docs/evidence/2677/R10-rename-branches.txt`
  - `docs/evidence/2677/R11-go-gate.txt`
  - `docs/evidence/2677/evidence.json`
  - `docs/evidence/2677/pre-ready-2677.json`
  - `docs/evidence/2677/plan.md`
  - `docs/evidence/2677/summary.md`
- 语义：`commit` 由 `scripts/verify-2677.sh` 取本单最新 `fix(issue-2677)` 提交（证据提交后重跑仍指向同一源码，不因 HEAD 后移失真）；`dirty=false` 要求除 `docs/evidence` 与 `tmp` 外工作区无改动。

### Dependencies

- #2674

说明：复验对象即前置单合入 `origin/develop` `51685837a` 的实现（前置单已 `status:done`）；除该前置外无其他依赖。

### Workload

- Size: M
- Basis: 3 个实现/测试文件（新增集成用例、既有夹具增量、证据 harness）+ 2 条证据行 + 6 个 evidence 产物；无 migration、无 API/DB 契约变更、无跨仓依赖
- Confidence: high

### Files（变更文件清单）

- `backend/handlers/transit_site_name_2677_test.go`
- `backend/handlers/transit_site_name_2674_test.go`
- `scripts/verify-2677.sh`
- `docs/evidence/2677/plan.md`
- `docs/evidence/2677/R10-rename-branches.txt`
- `docs/evidence/2677/R11-go-gate.txt`
- `docs/evidence/2677/evidence.json`
- `docs/evidence/2677/pre-ready-2677.json`
- `docs/evidence/2677/summary.md`

*Model: DeepSeek V4.1 Flash 1017*

