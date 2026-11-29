# Work Summary — #2677（Follow-up of #2674）中转网点改名 3 条新增分支的定向验证

## 修改内容

| 文件 | 变更 |
|---|---|
| `backend/handlers/transit_site_name_2677_test.go`（新增） | 3 个定向集成用例：`TestUpdateTransitName2677_AnchorGuard`（锚点守卫 + 空白绕过变体）、`TestUpdateTransitName2677_ForbiddenEscalatesToServiceCredentials`（用户令牌 403 → 服务凭据重试一次）、`TestUpdateTransitName2677_LocalWriteFailureAfterIAMRename`（IAM 已改名 + 本地写失败 → 500/50000 可重试） |
| `backend/handlers/transit_site_name_2674_test.go`（夹具增量） | fake IAM 新增 `userTokenStatus`（只对调用者令牌返回指定状态码，服务凭据仍走 `renameMode`）、新增 `transitNameRouterPerm2674(sysPerm)`，原 `transitNameRouter2674()` 改为等价委托 `sysperm=0`；调用者令牌字面量收拢为常量 `transitNameUserToken2674`。**R1–R6 断言零改动（D7）** |
| `scripts/verify-2677.sh`（新增） | Evidence Contract 执行器：`r10`（三组用例，token 累加 6+4+5=15）、`r11`（`go build ./...` + `gofmt` + handlers 定向回归）；重命令经 `scripts/heavy-run.sh`，产物首行为 provenance |
| `docs/evidence/2677/*` | `R10-rename-branches.txt`、`R11-go-gate.txt`、`evidence.json`、`plan.md`、`summary.md`、`pre-ready-2677.json` |

- **生产代码零改动**：`backend/handlers/transit_site_admin.go` 未修改一行（D1；`git diff` 无该文件）。
- Commit：`6594e932b`（fix）+ `docs(evidence): issue-2677`（证据）。

## 验证层级

- 本单为**子任务型 follow-up**（`Parent` 语义来自 #2674 的已 done 实现），只跑**受影响包定向测试** + `go build ./...`：
  - `bash scripts/verify-2677.sh r10`（handlers 三组定向用例）
  - `bash scripts/verify-2677.sh r11`（`go build ./...` + gofmt + handlers 定向回归 30.807s）
- **未跑全量 `go test ./...`**：按 #2651 吞吐规则与计划 `Out of Scope`（全量 gate 属批次职责）。

## Remote

`remote: origin/issue-2677@<push-sha>; fix=6594e932b pushed=yes; evidence=<evidence-sha> pushed=yes`

（push 于 gate 前完成；P13 校验见下。）

## Evidence Contract

| 行 | 命令 | 产物 | 结果 |
|---|---|---|---|
| R10 | `bash scripts/verify-2677.sh r10 > docs/evidence/2677/R10-rename-branches.txt` | `docs/evidence/2677/R10-rename-branches.txt` | **PASS**（`TOKENS_OK=15` + `R10_OK`） |
| R11 | `bash scripts/verify-2677.sh r11 > docs/evidence/2677/R11-go-gate.txt` | `docs/evidence/2677/R11-go-gate.txt` | **PASS**（`GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_REGRESSION_OK=1` + `R11_OK`） |

`docs/evidence/2677/evidence.json`：`commit=6594e932b`、`dirty=false`、`plan_sha256=74aca627e62071126ea2d16c135b8d426933ec5e1e228b854e9f70aeba759433`（与最新 Accepted Plan 评论字节一致）。

## G0 Golden Acceptance

| 行 | fixture | 执行 | 产物 | 断言（全中） | 负例（未触发） |
|---|---|---|---|---|---|
| R10 | (a) `org_id == tenant_id` 锚点中转网点 (b) 普通中转网点 + fake IAM 仅对用户令牌 403 + actor sysperm bit13 (c) 普通中转网点 + `sites` 表 UPDATE 回调注入失败 | `bash scripts/verify-2677.sh r10` | `docs/evidence/2677/R10-rename-branches.txt` | `ANCHOR_HTTP=400` `ANCHOR_CODE=40002` `ANCHOR_IAM_PUT_CALLS=0` `ANCHOR_LOCAL_UNCHANGED=1` `ANCHOR_BYPASS_HTTP=400` `ANCHOR_BYPASS_IAM_PUT_CALLS=0` `ESCALATED_HTTP=200` `ESCALATED_IAM_PUT_CALLS=2` `ESCALATED_SERVICE_CREDENTIAL=1` `ESCALATED_NAMES_EQUAL=1` `LOCALFAIL_HTTP=500` `LOCALFAIL_CODE=50000` `LOCALFAIL_MSG_RETRY=1` `LOCALFAIL_IAM_RENAMED=1` `LOCALFAIL_LOCAL_UNCHANGED=1` | 守卫被绕过（IAM 计数 1）、降级未发生（计数 1）或第二次仍用用户令牌、本地失败被吞成 200 |
| R11 | 修后树（fix commit `6594e932b` 之后，`git status --untracked-files=no` 除 evidence/tmp 为空） | `bash scripts/verify-2677.sh r11` | `docs/evidence/2677/R11-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_REGRESSION_OK=1` | 编译失败 / gofmt 差异 / R1–R6 断言漂移 |

## 矩阵 n/n

| 变更点（Accepted Plan） | 状态 | 证据 |
|---|---|---|
| 中转改名三条新增分支的定向复验（锚点守卫 / 403 降级服务凭据 / 本地失败可重试出口） | **PASS** | `docs/evidence/2677/R10-rename-branches.txt` |
| 新用例可编译、gofmt 干净、中转与归一化既有用例零回归 | **PASS** | `docs/evidence/2677/R11-go-gate.txt` |

2/2 行 PASS，**无 RISK**。

## 逐分支可执行证据（reachability）

| 分支（`transit_site_admin.go`） | 观测证据 | 说明 |
|---|---|---|
| `:232-238` 锚点守卫 → 400/40002 | `ANCHOR_HTTP=400` `ANCHOR_CODE=40002` `ANCHOR_IAM_PUT_CALLS=0`，且绕过变体 `ANCHOR_BYPASS_HTTP=400` `ANCHOR_BYPASS_IAM_PUT_CALLS=0` | 守卫在 IAM 调用之前（计数为 0 即证明顺序） |
| `:249-256` 403 → 服务凭据降级 | `ESCALATED_IAM_PUT_CALLS=2` `ESCALATED_SERVICE_CREDENTIAL=1` | 两次 PUT 只能由降级块产生；第二次 `Authorization` 含 `mock-client-token`（服务凭据），首次为用户令牌 |
| `:289-293` 本地失败可重试出口 | `LOCALFAIL_HTTP=500` `LOCALFAIL_CODE=50000` `LOCALFAIL_MSG_RETRY=1` `LOCALFAIL_IAM_RENAMED=1` `LOCALFAIL_LOCAL_UNCHANGED=1` | 该文案只在此分支出现；IAM 侧新名已记录而本地保持旧值 |

## 测试保真

- fake IAM 的 `PUT /api/v1/organizations/{id}` 成功路径返回 `{"id":...}`（计划 Input Truth：缺 `id` 会被判「IAM 假失败」→ 证据误红）；服务凭据经 `/api/v1/auth/token` 取 `mock-client-token`。
- sysperm 位经 `testutil.TestActor{SysPerm: 1<<middleware.SysPermOrganizationUpdate}.InjectContext` 显式注入（`backend/testutil/role_factory.go:67-68`），断言依赖的机制在测试链路确实执行。
- 本地失败注入为**进程内 GORM `Update` 回调**（`Before("gorm:update")`，限定 `tx.Statement.Table == "sites"`，`t.Cleanup` 移除），只证明 handler 失败分支与文案；真实 PostgreSQL 错误码/事务回滚形态不在本单范围（计划「工具盲区」已登记，未使用 DB 级故障注入）。

## 同根扫描

- `grep -rn "userTokenStatus\|transitNameRouterPerm2674" backend/handlers/` → 仅 `transit_site_name_2674_test.go`（定义）与 `transit_site_name_2677_test.go`（使用），无其他夹具受影响。
- `grep -rn "renameMode" backend/handlers/` → 仅 `transit_site_name_2674_test.go`；`mergeMode`/`forbidden` 既有分支未改动。
- `git diff --stat` 确认无 `transit_site_admin.go`（D1）与其他页面/端点改动。

## 依赖顺序 / 验收规则

- 前置：#2674 已 `status:done`，其实现已合入 `origin/develop` `51685837a`（本 worktree base）。
- 本单**未修改任何验收工具/规则**（未改 `pre-ready-check.sh`、`scripts/evidence-artifacts.sh`、`verify-2674.sh`）；`scripts/verify-2677.sh` 为本单新增的执行器，不改既有行判定。
- 无代码/测试/渲染未完成项；无 out-of-scope 用户可见缺陷需延期。

## 人工/部署侧

无（本单全部为本地可执行验证；只用进程内 fake IAM，不触真实环境）。

## Pre-ready Gate

（见下方 gate 结论与 `docs/evidence/2677/pre-ready-2677.json`）

*Model: DeepSeek V4.1 Flash 1017*
