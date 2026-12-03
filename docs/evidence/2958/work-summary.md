# Work Summary — #2958 `POST /api/iam/users` 权限收口：业务角色 + `user:create` 严格判定

## 修改内容

- **B1 `backend/handlers/iam_proxy.go`**：新增唯一判定 `iamCreateUserDenied(ctx)`：
  `(GetBusinessRole(ctx) == site_admin) OR (GetSysPerm(ctx) & (1<<SysPermUserCreate) == 0)`。
- **B2 接线**：`CreateUser` 内、`tenantID == "" → 401` **之后**、唯一性查询 / IAM 调用 / 本地写入**之前**插入
  `if iamCreateUserDenied(c.Request.Context()) { respondSiteAdminDirectCreateDenied(c); return }`。
  复用 backend/handlers/user_role_2934.go 的 `respondSiteAdminDirectCreateDenied`（403 / 40301 / 固定中文 / data.need_apply=true），
  文案单一 owner，不新建常量、不改 #2934。
- **B3 测试 `backend/handlers/iam_create_user_2958_test.go`**（复用 `setupScene2766` 的 fake IAM + 一次性 PG）：
  - `TestIAMCreateUser2958_SiteAdminDenied`（红绿靶）：site_admin 持 bit17 → 403/40301/固定中文/need_apply=true/createCalls()==0；
  - `TestIAMCreateUser2958_RoleBitMatrix`（6 用例）：site_admin(bit17)、site_member(`SysPerm:0` legacy 直通面)、
    site_member(bit16)、merchant_admin(允许)、namespace_admin(允许)、无 tenant(401)。
- **B4 证据执行器 `scripts/verify-2958.sh`**：r1 红绿（工作树内删除门控 → 必须 FAIL → `git checkout` 还原并断言 clean）、
  r2 矩阵、r3 文档 token、r4 `go build`/编译冒烟/`gofmt`/端点注册。
- **B5 文档**：`docs/spec/api/api.md` §2.6.2 新增「权限与门控（#2958）」；§10.18.1 门控表新增
  `POST /api/iam/users` 行；`docs/spec/permissions.md` §4.3 登记「handler 内严格判定」例外并声明全局中间件语义不变。

## 涉及文件

| 文件 | 类型 |
|---|---|
| backend/handlers/iam_proxy.go | 实现（判定 + 接线） |
| backend/handlers/iam_create_user_2958_test.go | 新增用例 |
| scripts/verify-2958.sh | 证据脚本 |
| docs/spec/api/api.md | 契约（§2.6.2 / §10.18.1） |
| docs/spec/permissions.md | 权限口径（§4.3 例外） |
| docs/evidence/2958/* | 证据 |

- **Commit（fix）**：3e5c22a94

## Remote

- `remote: origin/issue-2958; fix=3e5c22a94 pushed=yes; evidence pushed=yes`

## 验证层级（#70 / #2651 / Gate Scope）

- **Gate Scope: local**，`Gate-Board: #2450`（`state=OPEN`，label `type:batch` 已核验）。
- 本单本地执行：`go build ./...` + 定向单测（`TestIAMCreateUser2958_*`）+ 编译冒烟（`go test ./handlers -run '^$'`）。
- 全量 `go test ./...` **不在本单行级执行**，由 develop 批次看板 #2450 承担（P5 按 Gate Scope 采信）。

## 红绿实证

- **红样（已实测，随 R1 证据生成）**：工作树内删除 `if iamCreateUserDenied(ctx) { … }` 三行 → 重跑
  `TestIAMCreateUser2958_SiteAdminDenied` → `--- FAIL: TestIAMCreateUser2958_SiteAdminDenied`（`RED_TEST_EXIT=1`，
  `RED_SAMPLE_STILL_GREEN=0`）；还原后 `git diff --quiet -- backend/handlers/iam_proxy.go` → `GATE_RESTORED=1`。
- **绿**：修复版 → `--- PASS`，`CASE_SA_HTTP=403` / `CASE_SA_CODE=40301` / `CASE_SA_CREATES=0` / `CASE_SA_NEED_APPLY=1`。

```
GREEN_TEST_EXIT=0
CASE_SA_HTTP=403
CASE_SA_CODE=40301
CASE_SA_CREATES=0
CASE_SA_NEED_APPLY=1
RED_PATCH_APPLIED=1
RED_TEST_EXIT=1
--- FAIL: TestIAMCreateUser2958_SiteAdminDenied
GATE_RESTORED=1
```

## Accepted Plan 对照（5/5）

| 计划项 | 状态 |
|---|---|
| B1 门控谓词 `iamCreateUserDenied` | PASS |
| B2 接线位置（tenant 401 之后、IAM 调用之前） | PASS |
| B3 新增测试（红绿靶 + 6 用例矩阵） | PASS |
| B4 `scripts/verify-2958.sh` r1–r4 | PASS |
| B5 文档三处（api §2.6.2 / §10.18.1 / permissions §4.3） | PASS |

## Evidence Contract（R1–R4 全部 PASS）

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | `bash scripts/verify-2958.sh r1` | PASS | `docs/evidence/2958/R1-redgreen.txt` |
| R2 | `bash scripts/verify-2958.sh r2` | PASS | `docs/evidence/2958/R2-role-matrix.txt` |
| R3 | `bash scripts/verify-2958.sh r3` | PASS | `docs/evidence/2958/R3-docs.txt` |
| R4 | `bash scripts/verify-2958.sh r4` | PASS | `docs/evidence/2958/R4-build.txt` |

- `docs/evidence/2958/evidence.json`：schema v1，4 行各一条记录、`pass=true`、`dirty=false`、
  build=1.0.3e5c22a94、`commit=3e5c22a943b15faa5ac8998140084d8309e24e52`、
  `plan_sha256=475345c1629b2f1874965fab58b96b273672238b70005e5cdbc1b4ff2af84eab`。

## G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions（实测值） |
|---|---|---|---|---|
| R1 | `setupScene2766` site_admin 形态（tid=商户 org、oid=网点 org、Role=ADMIN、SysPerm=bit15-17；`GetBusinessRole` 断言 = site_admin） | `POST /api/iam/users`（生产注册 `backend/main.go`，handler 内门控） | `docs/evidence/2958/R1-redgreen.txt` | GREEN_TEST_EXIT=0、CASE_SA_HTTP=403、CASE_SA_CODE=40301、CASE_SA_CREATES=0、CASE_SA_NEED_APPLY=1、RED_TEST_EXIT=1、GATE_RESTORED=1、R1_OK=1 |
| R2 | 6 组 actor × 位图 | 同上 | `docs/evidence/2958/R2-role-matrix.txt` | MATRIX_CASES=6、MATRIX_FAIL=0、CASE_SA_BIT17_HTTP=403、CASE_SM_LEGACY_HTTP=403、CASE_SM_LEGACY_CREATES=0、CASE_SM_OTHERBIT_HTTP=403、CASE_MA_HTTP=200、CASE_MA_CREATES=1、CASE_NSA_HTTP=200、CASE_NOTENANT_HTTP=401、R2_OK=1 |
| R3 | 修后 api.md §2.6.2 / §10.18.1 与 permissions.md §4.3 | `bash scripts/verify-2958.sh r3` | `docs/evidence/2958/R3-docs.txt` | DOC_API_PERM_LINE=1、DOC_API_GATE_ROW=1、DOC_PERM_EXCEPTION=1、DOCS_EXIT=0、R3_OK=1 |
| R4 | 修后干净工作树（2 Go 文件 + 执行器） | `bash scripts/verify-2958.sh r4` | `docs/evidence/2958/R4-build.txt` | BUILD_EXIT=0、COMPILE_SMOKE_EXIT=0、GOFMT_DIFF=0、ENDPOINT_OK=1、ENDPOINT_UNKNOWN=0、ENDPOINT_TOTAL=1、R4_OK=1 |

## 矩阵 n/n（4/4）

| 矩阵行 | 状态 | 证据 |
|---|---|---|
| R1 门控红绿：site_admin 持 bit17 仍被拒；去掉门控后用例必红 | PASS | `docs/evidence/2958/R1-redgreen.txt` |
| R2 角色 × 位图矩阵（6 用例，含 legacy 直通面与两个不误伤正向） | PASS | `docs/evidence/2958/R2-role-matrix.txt` |
| R3 文档口径（API §2.6.2 权限行、§10.18.1 表行、permissions §4.3 例外） | PASS | `docs/evidence/2958/R3-docs.txt` |
| R4 编译 / 编译冒烟 / 格式化 / 端点注册 | PASS | `docs/evidence/2958/R4-build.txt` |

## 被翻转 / 保持的既有断言（执行结果）

- backend/handlers/iam_proxy_test.go:102 与 :357（`200 || 401`）：**未改动**——门控位于 tenant 401 之后，两例无 role context 且 `tenant_id` 只写在 gin key 上，仍走 401。
- 全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0` legacy 直通：**未改动**（本端点改由 handler 严格判定）。
- 无既有用例断言「site_admin 可经 `POST /api/iam/users` 建号」（缺口从未被测），由新增用例固定新语义。

## 同类路径对称扫描

```
grep -rn "respondSiteAdminDirectCreateDenied" backend/handlers/*.go
  -> bulk_import.go / staff_invite.go / user_staff.go / user_role_2934.go / iam_proxy.go（#2958 新增调用点，文案单一 owner）
grep -rn "RequireSysPerm" backend/main.go
  -> /iam/organizations/sync、/iam/users/sync 等维持原状（本单不改路由层）
grep -rn "iamCreateUserDenied" backend/
  -> 仅 handlers/iam_proxy.go 定义与调用（无死代码）
```

### 契约三向核对

| 面向 | 权威位置 | 本次改动 | 一致性 |
|---|---|---|---|
| Plan / API 契约 | `docs/spec/api/api.md` §2.6.2「权限与门控（#2958）」+ §10.18.1 门控表行 | 端点 `POST /api/iam/users` 的拒绝判据、错误码 40301、固定中文、`need_apply`、拦截时机（IAM 调用之前） | 与 handler 实现逐字一致（R3 断言 DOC_API_PERM_LINE / DOC_API_GATE_ROW） |
| 权限口径 | `docs/spec/permissions.md` §4.3 例外条目 | 本端点 handler 内严格判定；全局 `RequireSysPerm` 直通语义不变 | 与实现一致（R3 断言 DOC_PERM_EXCEPTION） |
| Handler 实现 | `backend/handlers/iam_proxy.go`（`iamCreateUserDenied` + `CreateUser` 接线） | 唯一判定 + 401 之后 / IAM 调用之前 | 与 Plan D1–D4 一致（R1/R2 断言 403/40301/creates=0） |
| 前端 | 无（本端点无调用方） | 不改 | 不适用（Out of Scope D7） |

- 端点清单来源：`bash scripts/api-endpoint-check.sh --check` → `OK=1 UNKNOWN=0 TOTAL=1`（R4）。
- 契约未新增/未改名端点，仅补充权限语义；无三向漂移。

## Dependency Order / 验收规则

- Dependencies：无。
- 未修改任何验收工具/规则（未改 `scripts/api-endpoint-check.sh`、未改 pre-ready 规则）。
- 无 out-of-scope 用户可见缺陷被口头延期：`PUT /api/iam/users/:id` 等相邻端点在 `## Out of Scope` 显式排除。

## 部署侧（不阻塞 ready）

- 本端点无 UI 调用方，预生产走查退化为「以 site_admin 令牌调用 `POST /api/iam/users` 应得 403/40301」；执行与回评归部署侧。

*Model: DeepSeek V4.1 Flash 1017*
