# Work Summary — #2971 IAM 账户操作面收口：`PUT /api/iam/users/:id` 门控 + `search`/`lookup` 隔离

## 修改内容

- **写面判据**（backend/handlers/iam_proxy.go）：新增 `iamUpdateUserDenied(ctx)` = 系统级角色（system_admin / platform_staff）豁免 | site_admin 一律拒 | 其余按 `user:update`(bit18) fail-closed。
- **读面判据**（同文件）：`iamAccountReadDenied(ctx)` = 仅 merchant_admin + 系统级角色。
- **错误面**：新增 `iamAccountOpDenialMessage` 常量与 `respondIAMAccountOpDenied`（403 / 40301 / 固定中文「仅商户管理员可操作用户账户，请提交申请」/ data.need_apply=true），单一文案 owner。
- **接线**（均在 IAM 调用 / DB 读取之前）：
  - `UpdateIAMUser`：顺序 = body 绑定(40002) → `tid==""`(401/40100) → 角色/位图(403/40301) → IAM 调用；
  - `SearchUsers`：`tid==""` → 401 之后插入读面门控；并把 database.GetDB() 改为 database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx)) + 显式 `(tenant_id IN ? OR org_id IN ?)`（middleware.GetVisibleOrgIDs，nil = 系统级全量）；
  - `LookupUser`：`identifier==""`(40002) 之后插入读面门控；fmt.Sprintf 拼接改为 neturl.QueryEscape(identifier)。
- **测试**：新增 backend/handlers/iam_account_ops_2971_test.go（红绿靶 + 写面 6 用例矩阵 + 读面搜索隔离（真实 PG 跨租户种子）+ lookup 拒绝时机/转义/token 转发）。
- **既有测试适配（7 处，断言逐字不变，仅补合法 actor）**：iam_proxy_update_2249_test.go（补 bit18）、iam_integration_test.go 两处（补 OrgID/Role/SysPerm）、iam_proxy_test.go 四处 LookupUser（注入 merchant_admin actor）。
- **文档**：api.md §2.6.1 参数名纠正 + 「权限与门控（#2971）」；新增 §2.6.6（search）与 §2.6.7（update）；§10.18.1 门控表新增 2 行；permissions.md §4.3 追加例外登记。

## 涉及文件

| 文件 | 类型 |
|---|---|
| backend/handlers/iam_proxy.go | 实现（判据 + 三处接线 + 转义 + 范围过滤） |
| backend/handlers/iam_account_ops_2971_test.go | 新增用例 |
| backend/handlers/iam_proxy_test.go | 既有用例 actor 适配（4 处） |
| backend/handlers/iam_integration_test.go | 既有用例 actor 适配（2 处） |
| backend/handlers/iam_proxy_update_2249_test.go | 既有用例 actor 适配（1 处） |
| scripts/verify-2971.sh | 证据执行器 |
| docs/spec/api/api.md | 契约（§2.6.1 / §2.6.6 / §2.6.7 / §10.18.1） |
| docs/spec/permissions.md | 权限口径（§4.3 例外） |
| docs/evidence/2971/* | 证据 |

- **Commit（fix）**：ddc709d97

## Remote

- `remote: origin/issue-2971; fix=ddc709d97 pushed=yes; evidence pushed=yes`

## 验证层级（#70 / #2651 / Gate Scope）

- **Gate Scope: local**，`Gate-Board: #2450`（OPEN + `type:batch`）。
- 本地执行：`go build ./...` + 定向单测（TestIAMAccountOps2971 共 4 个用例）+ 编译冒烟（`go test ./handlers -run '^$'`）+ `go vet ./handlers`；全量 `go test ./...` 由批次看板承担（P5 采信）。

## 红绿实证

- 红样（R1 证据内实测）：工作树内删除 `if iamUpdateUserDenied(ctx) { … }` → 重跑 `TestIAMAccountOps2971_UpdateSiteAdminDenied` → `--- FAIL`，`RED_TEST_EXIT=1`；还原后 `git diff --quiet` → `GATE_RESTORED=1`。
- 绿：修复版 `--- PASS`，`CASE_SA_UPDATE_HTTP=403` / `CASE_SA_UPDATE_CODE=40301` / `CASE_SA_UPDATE_IAM_CALLS=0` / `CASE_SA_UPDATE_MSG_ZH=1`。

```
GREEN_TEST_EXIT=0
CASE_SA_UPDATE_HTTP=403
CASE_SA_UPDATE_CODE=40301
CASE_SA_UPDATE_NEED_APPLY=1
CASE_SA_UPDATE_IAM_CALLS=0
CASE_SA_UPDATE_MSG_ZH=1
RED_PATCH_APPLIED=1
RED_TEST_EXIT=1
--- FAIL: TestIAMAccountOps2971_UpdateSiteAdminDenied
GATE_RESTORED=1
```

## Accepted Plan 对照

| 计划项 | 状态 |
|---|---|
| 3.1 门控谓词与错误面 | PASS |
| 3.2 三处接线（UpdateIAMUser / SearchUsers / LookupUser） | PASS |
| 3.3 SearchUsers 租户隔离（ExplicitTenantScopeOnly + 双列范围） | PASS |
| 3.4 LookupUser identifier 转义 | PASS |
| 3.5 新增测试 4 个用例 | PASS |
| 3.6 scripts/verify-2971.sh r1–r6 | PASS |
| Core Update（api.md §2.6.1/§2.6.6/§2.6.7/§10.18.1 + permissions §4.3） | PASS |

## Evidence Contract（R1–R6 全部 PASS）

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | `bash scripts/verify-2971.sh r1` | PASS | `docs/evidence/2971/R1-redgreen.txt` |
| R2 | `bash scripts/verify-2971.sh r2` | PASS | `docs/evidence/2971/R2-role-matrix.txt` |
| R3 | `bash scripts/verify-2971.sh r3` | PASS | `docs/evidence/2971/R3-search-scope.txt` |
| R4 | `bash scripts/verify-2971.sh r4` | PASS | `docs/evidence/2971/R4-lookup-gate.txt` |
| R5 | `bash scripts/verify-2971.sh r5` | PASS | `docs/evidence/2971/R5-docs.txt` |
| R6 | `bash scripts/verify-2971.sh r6` | PASS | `docs/evidence/2971/R6-build.txt` |

- `docs/evidence/2971/evidence.json`：schema v1，6 行各一条记录、pass=true、dirty=false、build 前缀 1.0.ddc709d97、commit=ddc709d97、plan_sha256=ff34061b。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions（实测值） |
|---|---|---|---|---|
| R1 | site_admin actor（tid=商户 org、oid=网点 org、ADMIN、SysPerm=bit15-17）+ 本地 user 行 | PUT /api/iam/users/:id | `docs/evidence/2971/R1-redgreen.txt` | GREEN_TEST_EXIT=0、CASE_SA_UPDATE_HTTP=403、CASE_SA_UPDATE_CODE=40301、CASE_SA_UPDATE_NEED_APPLY=1、CASE_SA_UPDATE_IAM_CALLS=0、CASE_SA_UPDATE_MSG_ZH=1、RED_TEST_EXIT=1、GATE_RESTORED=1、R1_OK=1 |
| R2 | 6 组 actor × 位图 | PUT /api/iam/users/:id | `docs/evidence/2971/R2-role-matrix.txt` | MATRIX_CASES=6、MATRIX_FAIL=0、CASE_UPDATE_SA_HTTP=403、CASE_UPDATE_SA_CALLS=0、CASE_UPDATE_SM_LEGACY_HTTP=403、CASE_UPDATE_SM_LEGACY_CALLS=0、CASE_UPDATE_SM_OTHERBIT_HTTP=403、CASE_UPDATE_MA_HTTP=200、CASE_UPDATE_MA_CALLS=1、CASE_UPDATE_NSA_HTTP=200、CASE_UPDATE_NOTENANT_HTTP=401、R2_OK=1 |
| R3 | PG 种子 u1(本商户)/u2(其它商户)，q=样本2971，5 组 actor | GET /api/iam/users/search | `docs/evidence/2971/R3-search-scope.txt` | READ_MATRIX_CASES=5、READ_MATRIX_FAIL=0、CASE_SEARCH_SA_HTTP=403、CASE_SEARCH_SA_NEED_APPLY=1、CASE_SEARCH_SM_HTTP=403、CASE_SEARCH_CUSTOMER_HTTP=403、CASE_SEARCH_MA_ROWS=1、CASE_SEARCH_MA_CROSS_TENANT=0、CASE_SEARCH_NSA_ROWS=2、R3_OK=1 |
| R4 | fake IAM 记录 email/Authorization；identifier=a&b@example.com；cookie token=tok2971 | GET /api/iam/users/lookup | `docs/evidence/2971/R4-lookup-gate.txt` | CASE_LOOKUP_SA_HTTP=403、CASE_LOOKUP_SA_IAM_CALLS=0、CASE_LOOKUP_MA_HTTP=200、CASE_LOOKUP_MA_IAM_CALLS=1、CASE_LOOKUP_ESCAPE_OK=1、CASE_LOOKUP_TOKEN_FORWARDED=1、R4_OK=1 |
| R5 | 修后 api.md §2.6.1/§2.6.6/§2.6.7/§10.18.1 + permissions.md §4.3 | bash scripts/verify-2971.sh r5 | `docs/evidence/2971/R5-docs.txt` | DOC_API_LOOKUP_GATE=1、DOC_API_SEARCH_GATE=1、DOC_API_UPDATE_GATE=1、DOC_API_GATE_ROW=1、DOC_PERM_EXCEPTION=1、DOCS_EXIT=0、R5_OK=1 |
| R6 | 修后干净工作树；端点清单 4 条 | bash scripts/verify-2971.sh r6 | `docs/evidence/2971/R6-build.txt` | BUILD_EXIT=0、TARGETED_TEST_EXIT=0、COMPILE_SMOKE_EXIT=0、GOFMT_DIFF=0、VET_EXIT=0、ENDPOINT_OK=1、ENDPOINT_UNKNOWN=0、ENDPOINT_TOTAL=4、R6_OK=1 |

## 矩阵 n/n（6/6）

| 矩阵行 | 状态 | 证据 |
|---|---|---|
| R1 写面门控红绿：site_admin 持 bit15-17 仍被拒；去掉门控后用例必红 | PASS | `docs/evidence/2971/R1-redgreen.txt` |
| R2 写面角色 × 位图矩阵（6 用例：含 legacy 直通面、系统级豁免、401 优先） | PASS | `docs/evidence/2971/R2-role-matrix.txt` |
| R3 读面-搜索：角色门控 + 跨租户结果集排除 | PASS | `docs/evidence/2971/R3-search-scope.txt` |
| R4 读面-查询：拒绝早于 IAM 调用 + identifier 转义 + token 转发 | PASS | `docs/evidence/2971/R4-lookup-gate.txt` |
| R5 文档口径（§2.6.1 / §2.6.6 / §2.6.7 / §10.18.1 / permissions §4.3） | PASS | `docs/evidence/2971/R5-docs.txt` |
| R6 编译 / 定向测试 / 编译冒烟 / 格式化 / vet / 端点注册 | PASS | `docs/evidence/2971/R6-build.txt` |

## 被翻转 / 保持的既有断言（执行结果）

- 无翻转（语义期望未变）；7 处既有测试仅补合法 actor：
  - iam_proxy_update_2249_test.go：actor 补 `SysPerm: 1<<18`（仍断言 200 + 本地缓存被更新）；
  - iam_integration_test.go 两处：补 OrgID/Role/SysPerm（仍断言 `email_confirmation=pending` / `updateCalled`）；
  - iam_proxy_test.go 四处 LookupUser：注入 merchant_admin actor（仍断言 IAM 响应映射 20000 / 40400 / data.id）。
- bind_error_2603_test.go 的 40002 契约保持不变（门控在 ShouldBindJSON 之后）。
- 全局 RequireSysPerm / RequireCusPerm 的 sys_perm==0 直通保持不变（仅本三端点 handler 内严格）。

## 同类路径对称扫描

```
grep -rn "iamAccountReadDenied\|iamUpdateUserDenied\|respondIAMAccountOpDenied" backend/
  -> 仅 handlers/iam_proxy.go（定义 + 3 处调用），无死代码
grep -rn "iam/users" frontend-pc/src frontend-mobile/src
  -> 仅 api.js:487（POST /api/iam/users/sync）与 :511（PUT /api/iam/users/:id，StaffEdit 首步已 403）
grep -rn "RequireSysPerm" backend/main.go
  -> /iam/organizations/sync、/iam/users/sync 维持原状（本单不改路由层）
```

## Dependency Order / 验收规则

- Dependencies：无。
- 未修改任何验收工具/规则（未改 scan/leak 工具、未改 pre-ready 规则、未改 api-endpoint-check.sh）。
- out-of-scope 项（PUT /api/users/:id 的 legacy 直通面、IAM 侧授权语义、前端提示）已在计划 Out of Scope 显式排除，未口头延期。

### 契约三向核对

| 面向 | 权威位置 | 本次改动 | 一致性 |
|---|---|---|---|
| Plan / API 契约 | docs/spec/api/api.md §2.6.1（lookup 门控 + 参数名 identifier）、§2.6.6（search）、§2.6.7（update）、§10.18.1（门控表 2 行） | 三端点判据、错误码 40301、固定文案、拒绝时机、search 范围隔离 | 与 handler 实现逐字一致（R5 断言 DOC_* token） |
| 权限口径 | docs/spec/permissions.md §4.3 例外条目 | 写面 bit18 + site_admin 拒绝 + 系统级豁免；读面仅 merchant_admin + 系统级；全局直通不变 | 与实现一致（R5 断言 DOC_PERM_EXCEPTION） |
| Handler 实现 | backend/handlers/iam_proxy.go（判据 + 三处接线） | 见上 | 与 Plan D1–D7 一致（R1–R4 断言） |
| 前端 | 三端点无活跃调用方 | 不改 | 不适用（Out of Scope D7） |

- 端点清单来源：`bash scripts/api-endpoint-check.sh --check` → `OK=4 UNKNOWN=0 TOTAL=4`（R6）。

## 工具盲区（计划要求登记）

- fake IAM 只证明「是否发生 IAM 调用」与「转发/转义是否正确」，不验证 IAM 侧真实授权语义。
- lookup 的**数据面**隔离依赖转发 token 后的 IAM 侧 scope（D5 已登记残余面）；本单只断言「拒绝早于调用 + 转义 + token 原样转发」。
- 三端点无 UI 调用方 → 无真机/浏览器走查面；预生产退化为「带角色令牌调 API 的 403 契约」（部署侧）。

*Model: DeepSeek V4.1 Flash 1017*
