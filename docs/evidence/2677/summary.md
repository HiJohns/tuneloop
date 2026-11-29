# Work Summary — #2677（Follow-up of #2674）中转网点改名 3 条新增分支的定向验证

## 修改内容

| 文件 | 变更 |
|---|---|
| `backend/handlers/transit_site_name_2677_test.go`（新增） | 3 个定向集成用例：TestUpdateTransitName2677_AnchorGuard（锚点守卫 + 空白绕过变体）、TestUpdateTransitName2677_ForbiddenEscalatesToServiceCredentials（用户令牌 403 → 服务凭据重试一次）、TestUpdateTransitName2677_LocalWriteFailureAfterIAMRename（IAM 已改名 + 本地写失败 → 500/50000 可重试） |
| `backend/handlers/transit_site_name_2674_test.go`（夹具增量） | fake IAM 新增 userTokenStatus（只对调用者令牌返回指定状态码，服务凭据仍走 renameMode）、新增 transitNameRouterPerm2674(sysPerm)，原 transitNameRouter2674() 改为等价委托 sysperm=0；调用者令牌字面量收拢为常量。**R1–R6 断言零改动（D7）** |
| `scripts/verify-2677.sh`（新增） | Evidence Contract 执行器：r10（三组用例，token 累加 6+4+5=15）、r11（go build ./... + gofmt + handlers 定向回归）；重命令经宿主锁包装脚本，产物首行为 provenance |
| `docs/evidence/2677/R10-rename-branches.txt` | R10 产物（15 token + R10_OK） |
| `docs/evidence/2677/R11-go-gate.txt` | R11 产物（3 token + R11_OK） |
| `docs/evidence/2677/evidence.json` | schema v1，commit=6594e932b，dirty=false |
| `docs/evidence/2677/plan.md` | Accepted Plan 快照（sha256=74aca627e62071126ea2d16c135b8d426933ec5e1e228b854e9f70aeba759433） |
| `docs/evidence/2677/summary.md` | 本文 |
| `docs/evidence/2677/pre-ready-2677.json` | pre-ready gate 报告 |

- **生产代码零改动**：`backend/handlers/transit_site_admin.go` 未修改一行（D1）。
- Commit：`6594e932b`（fix，测试+夹具+执行器）+ 证据提交（本目录）。

## 验证层级

- 本单是 #2674 已 done 实现的**补验证**单，只跑**受影响包定向测试** + `go build ./...`：
  - `scripts/verify-2677.sh` 的 r10 行（handlers 三组定向用例）
  - `scripts/verify-2677.sh` 的 r11 行（go build ./... + gofmt + handlers 定向回归 30.807s）
- **全量 go test ./... 未跑（no-full-gate）**：计划 Out of Scope 明确「全量 go test ./...（批次 gate 职责；本单只跑定向回归）」，符合 #2651 吞吐规则——全量 gate 跳过，由批次 gate 承担。

## Remote

remote: origin/issue-2677@2b6938a72（fix `6594e932b` 与证据均已 push；P13 PASS）

## Evidence Contract

| 行 | 命令 | 产物 | 结果 |
|---|---|---|---|
| R10 | `scripts/verify-2677.sh`（r10）→ `docs/evidence/2677/R10-rename-branches.txt` | `docs/evidence/2677/R10-rename-branches.txt` | PASS（TOKENS_OK=15 + R10_OK） |
| R11 | `scripts/verify-2677.sh`（r11）→ `docs/evidence/2677/R11-go-gate.txt` | `docs/evidence/2677/R11-go-gate.txt` | PASS（GO_BUILD_OK=1、GOFMT_DIFF=0、GO_TEST_REGRESSION_OK=1 + R11_OK） |

证据包：`docs/evidence/2677/evidence.json`（commit=6594e932b、dirty=false、plan_sha256 与最新 Accepted Plan 评论一致）。

## G0 Golden Acceptance

| 行 | fixture | 产物 | 断言（全中） | 负例（未触发） |
|---|---|---|---|---|
| R10 | (a) org_id == tenant_id 锚点中转网点 (b) 普通中转网点 + fake IAM 仅对用户令牌 403 + actor 持 organization_update 位 (c) 普通中转网点 + sites 表 UPDATE 回调注入失败 | `docs/evidence/2677/R10-rename-branches.txt` | ANCHOR_HTTP=400 / ANCHOR_CODE=40002 / ANCHOR_IAM_PUT_CALLS=0 / ANCHOR_LOCAL_UNCHANGED=1 / ANCHOR_BYPASS_HTTP=400 / ANCHOR_BYPASS_IAM_PUT_CALLS=0 / ESCALATED_HTTP=200 / ESCALATED_IAM_PUT_CALLS=2 / ESCALATED_SERVICE_CREDENTIAL=1 / ESCALATED_NAMES_EQUAL=1 / LOCALFAIL_HTTP=500 / LOCALFAIL_CODE=50000 / LOCALFAIL_MSG_RETRY=1 / LOCALFAIL_IAM_RENAMED=1 / LOCALFAIL_LOCAL_UNCHANGED=1 | 守卫被空白变体绕过（IAM 计数为 1 或变体成功）；降级未发生（计数 1）或第二次仍用用户令牌；本地失败被吞成 200 或码退化 |
| R11 | 修后树（fix commit 之后，工作区除 evidence/tmp 为空） | `docs/evidence/2677/R11-go-gate.txt` | GO_BUILD_OK=1 / GOFMT_DIFF=0 / GO_TEST_REGRESSION_OK=1 | 编译失败 / gofmt 差异 / R1–R6 断言漂移 |

## 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| 中转改名三条新增分支的定向复验（平台锚点守卫 / 403 降级服务凭据 / 本地失败可重试出口） | PASS | `docs/evidence/2677/R10-rename-branches.txt` |
| 新用例可编译、gofmt 干净、中转与归一化既有用例零回归 | PASS | `docs/evidence/2677/R11-go-gate.txt` |

2/2 行 PASS，无遗留未决行。

## 逐分支可执行证据（reachability）

| 分支（`backend/handlers/transit_site_admin.go`） | 观测证据 | 说明 |
|---|---|---|
| 232-238 锚点守卫 → 400/40002 | ANCHOR_HTTP=400、ANCHOR_CODE=40002、ANCHOR_IAM_PUT_CALLS=0，且绕过变体 ANCHOR_BYPASS_HTTP=400、ANCHOR_BYPASS_IAM_PUT_CALLS=0 | 守卫在 IAM 调用之前（计数为 0 即证明顺序） |
| 249-256 403 → 服务凭据降级 | ESCALATED_IAM_PUT_CALLS=2、ESCALATED_SERVICE_CREDENTIAL=1 | 两次 PUT 只能由降级块产生；第二次 Authorization 含 mock-client-token（服务凭据），首次为用户令牌 |
| 289-293 本地失败可重试出口 | LOCALFAIL_HTTP=500、LOCALFAIL_CODE=50000、LOCALFAIL_MSG_RETRY=1、LOCALFAIL_IAM_RENAMED=1、LOCALFAIL_LOCAL_UNCHANGED=1 | 该文案只在此分支出现；IAM 侧新名已记录而本地保持旧值 |

## 测试保真

- fake IAM 的 PUT /api/v1/organizations/{id} 成功路径返回含 id 字段的 JSON（计划 Input Truth：缺 id 会被判「IAM 假失败」→ 证据误红）；服务凭据经 /api/v1/auth/token 取 mock-client-token。
- sysperm 位经 `backend/testutil/role_factory.go` 的 TestActor 注入 ContextKeySysPerm 显式生效（第 67-68 行），断言依赖的机制在测试链路确实执行。
- 本地失败注入为进程内 GORM Update 回调（Before("gorm:update")，限定 sites 表，测试结束移除），只证明 handler 失败分支与文案；真实 PostgreSQL 错误码/事务回滚形态不在本单范围（计划「工具盲区」已登记，未使用 DB 级故障注入）。

## 同根扫描

- 在 backend/handlers 内 grep userTokenStatus 与 transitNameRouterPerm2674：仅夹具定义（`backend/handlers/transit_site_name_2674_test.go`）与新用例（`backend/handlers/transit_site_name_2677_test.go`），无其他夹具受影响。
- 在 backend/handlers 内 grep renameMode：仅 `backend/handlers/transit_site_name_2674_test.go`；既有 conflict/forbidden 分支未改动。
- git diff 确认 `backend/handlers/transit_site_admin.go` 零改动（D1），无其他端点/页面改动。

## 依赖顺序 / 验收规则

- 前置：#2674 已 status:done，实现已合入 origin/develop 51685837a（本 worktree base），与计划 Dependencies 一致。
- 本单未修改任何验收工具/规则：未改预检脚本、未改 `scripts/verify-2674.sh`；`scripts/verify-2677.sh` 为本单新增执行器。
- 无代码/测试/渲染未完成项；无 out-of-scope 用户可见缺陷需延期。

## 人工/部署侧

无（本单全部为本地可执行验证，只用进程内 fake IAM，不触真实环境）。

## Pre-ready Gate

RESULT: PASS（报告：`docs/evidence/2677/pre-ready-2677.json`）

- P1 PASS（计划四段齐备）/ P2 PASS（2 行矩阵全覆盖）/ P3 PASS（引用证据路径均存在且持久）/ P4 PASS（受影响包定向用例）
- P12 PASS（Evidence Contract 2 行与计划逐字一致，产物齐全）/ P14 PASS（产物 provenance 与 evidence 一致）/ P17 PASS（plan 快照与最新 Accepted Plan 评论一致）/ P19 PASS（claim-time base 是 HEAD 祖先）
- P5 N/A（no-full-gate：全量 gate 跳过，理由已登记在「验证层级」）/ P15 N/A（计划无批次 gate 引用）/ P16 N/A（无 UI 渲染行）/ P6 PASS（改动文件均在计划 Files 内）
- P13 PASS（fix commit 与证据产物已在 origin/issue-2677）
- P11 PASS（fix commit 是 HEAD 祖先；隔离 worktree）

受影响命令（定向）：在 backend 下以隔离测试库 tuneloop_test_2677（127.0.0.1:15433）运行 handlers 的 2674/2677 四组用例。

*Model: DeepSeek V4.1 Flash 1017*
