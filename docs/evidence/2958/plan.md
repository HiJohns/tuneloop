## Accepted Plan — #2958 `POST /api/iam/users` 权限收口：业务角色 + `user:create` 严格判定 (Rev 1)

**Tags**: code:go, api-contract, doc

### 0. 结论与范围

**Follow-up 事实核对（全部可复现，见 §1）**：#2934 收口的三个「直建账户」端点之外，同一认证组内仍有
`POST /api/iam/users`（`backend/main.go:315`，实现 `backend/handlers/iam_proxy.go:271 CreateUser`）**未挂任何门控**：

- 路由层无 `RequireSysPerm`（对照：同组 `backend/main.go:318` `POST /api/iam/users/sync` 有
  `RequireSysPerm(SysPermUserCreate)`；`backend/main.go:317` `POST /api/iam/organizations/sync` 有
  `RequireSysPerm(SysPermOrganizationCreate)`）。
- handler 内只校验 `middleware.GetTenantID(ctx) != ""`（`backend/handlers/iam_proxy.go:299-308`），
  之后即做唯一性查询、并在 `:413` 向 IAM 的 `api/v1/users` 发起建号请求 + `createLocalUserWithStatus` 落本地用户。
- `site_admin` 的 `tid` 非空 → 该守卫对其不生效；`docs/spec/permissions.md:52` 明确 `site_admin` 持
  `sys_perm bit 15-17`，因此**仅靠路由层 `RequireSysPerm(bit17)` 也拦不住它**。

**本单的收口判据（唯一判定，handler 内、任何 IAM 调用之前）**：

```
denied(ctx) = (GetBusinessRole(ctx) == site_admin) OR (GetSysPerm(ctx) & (1 << SysPermUserCreate) == 0)
```

命中 → `403` + code `40301` + 固定中文「仅商户管理员可创建/邀请，请提交申请」+ `data.need_apply=true`
（与 #2934 同一文案/同一 JSON 契约，复用 `respondSiteAdminDirectCreateDenied`，不新建消息常量）。

**为什么两condition都要（缺一即漏）**：

| 调用方（生产形态） | `sys_perm` | 仅业务角色谓词 | 仅 `RequireSysPerm(bit17)` | 本单判据 |
|---|---|---|---|---|
| `site_admin` | bit 15-17（含 17） | 拦 ✅ | 放行 ❌（持位） | 拦 ✅ |
| `site_member` | **无 sys_perm（=0）** | 放行 ❌ | **放行**（`sys_perm==0` legacy 直通） | 拦 ✅ |
| `merchant_admin` | bit 10-29（含 17） | 放行 | 放行 | 放行 |
| `namespace_admin` | bit 5-9、15-19（含 17） | 放行 | 放行 | 放行 |

`docs/spec/permissions.md:53` 表明 `site_member` **无 sys_perm**，而 `RequireSysPerm`
（`backend/middleware/permissions.go:136-142`）在 `sys_perm==0` 时**直通**（`docs/spec/permissions.md:272`
明确「保持不变」）。所以「只加路由层 `RequireSysPerm`」会让 `site_member` 继续绕过 —— 这正是 #2958 说的
「无 `sys_perm bit17` 的角色」漏口，必须在 handler 内严格判定（本端点 **不沿用** legacy 直通）。

**本单不做**：不改 IAM（beaconiam）语义；不改全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0`
直通（`docs/spec/permissions.md:272` 口径保持）；不动 #2934 已收口的三个端点；不动前端（本端点无调用方）。

**为什么单 Issue、不拆分**：一条权限规则的同一处缺口（路由 + handler 两层），改动集中在 2 个 Go 文件，
证据 4 行，见 `### Workload`（M）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|------------------|
| 角色判定权威 | `middleware.GetBusinessRole`（`backend/middleware/iam.go:624`）：`role==ADMIN && tid!=oid` → `site_admin`；`tid==oid && OWNER/ADMIN` → `merchant_admin`；`STAFF/WORKER` → `site_member`；`NAMESPACE_ADMIN`/`tid==""` → `system_admin`；空 role → `customer` |
| sys_perm 权威 | `docs/spec/permissions.md:50-54`：`namespace_admin` bit 5-9/15-19、`merchant_admin` bit 10-29、`site_admin` bit 15-17、`site_member`/`repair_technician` **无 sys_perm**；`:272` 记录 `RequireSysPerm` 的 `sys_perm==0` 直通「保持不变」 |
| 端点注册权威（唯一） | `backend/main.go:315` `authRequired.POST("/iam/users", iamProxyHandler.CreateUser)`；同组对照 `:317` / `:318`；`middleware.GetSysPerm` 位定义 `backend/middleware/permissions.go:41`（`SysPermUserCreate = 17`） |
| 端点清单（Method 完整路径） | `POST /api/iam/users`（`main.go:315`，本单收口）；`POST /api/iam/users/sync`（`main.go:318`，已门控，仅作对照）；`POST /api/iam/organizations/sync`（`main.go:317`，已门控，仅作对照）；`POST /api/users`、`POST /api/admin/bulk-import/accounts`、`POST /api/sites/:id/invites/send`（#2934 已收口，本单不改）。`bash scripts/api-endpoint-check.sh --check tmp/plan-2958.md` → `UNKNOWN=0` |
| 前端调用点 | `grep -rn "iam/users" frontend-pc/src frontend-mobile/src` → 仅 `frontend-pc/src/services/api.js:487`（`POST /api/iam/users/sync`）与 `:511`（`PUT /api/iam/users/:id`）；**无** `POST /api/iam/users` 调用方 → 本单门控不会打断任何 UI 流程（「前端不可见 ≠ 权限已收口」） |
| 既有测试影响面 | `backend/handlers/iam_proxy_test.go:102`（`TestIAMProxyHandler_CreateUser_Success`）与 `:357`（`TestIAMProxyHandler_Issue340_IntegrationFlow` 的 `CreateNewUser`）断言 `200 || 401`。二者上下文没有 `middleware.GetTenantID`（用 `c.Set` 而非 context）→ 门控置于 tenant 401 **之后**时它们仍走 401，**无需翻转**（§2 登记） |
| 测试基建 | 复用 `backend/handlers/create_user_2766_test.go` 的 `setupScene2766`（`testfixtures.SetupTestDB` + fake IAM）/`fx.iam.createCalls()`；`backend/testutil/role_factory.go:9` 的 `TestActor` 支持 `SysPerm`（`InjectContext` 只在非 0 时写入 `ContextKeySysPerm`，故 `SysPerm:0` 即「无位图」） |
| 损坏输入拒绝 | 一次性 PG 不可用 → `testfixtures.SetupTestDB` 直接 `t.Fatalf`（不静默 skip、不连 dev 库）；fake IAM 未命中路由 → `createCalls()` 缺失 → token 缺失 → 证据 FAIL（不假绿） |
| 重命令 | `go build` / `go test` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep` / `gofmt -l` / `api-endpoint-check.sh` 为秒级轻命令 |
| 工具前置 | `PATH` 需含 `/usr/local/go/bin`；PG `127.0.0.1:15433`（`tuneloop_test_2958`，与 #2934/#2955 同口径）；`IAM_SECRET=test-secret-2958` |
| 盲区登记 | （1）fake IAM 只证明「是否发生建号调用」，不验证 IAM 侧真实授权语义；（2）本端点无 UI 调用方，故无真机/浏览器走查面，预生产验证退化为「403 契约在单测中固定」；（3）`PUT /api/iam/users/:id` 等相邻端点不在本单（见 `## Out of Scope`） |
| 文档现状 | `docs/spec/api/api.md:781` §2.6.2 已登记该端点但**无「权限」行**；`:7085` §10.18.1「业务角色门控（#2934）」表只列三个端点 → 本单按 Follow-up 的 `proposed_acceptance` 补登 `POST /api/iam/users` |
| Issue 元数据修复 | #2958 正文原用裸路径（`POST /api/users`、`POST /api/iam/users/sync` 等 5 处的未加前缀写法），`scripts/api-endpoint-check.sh --check` 报 `BAD_PREFIX`（`UNKNOWN=5`）→ 已按 AGENTS.md「Endpoint Table Rule」补 `/api` 前缀（正文语义与证据不变）；修后 `OK=7 UNKNOWN=0 TOTAL=7` |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| `backend/handlers/iam_proxy.go:271 CreateUser`（生产行为，无既有断言覆盖） | `site_admin`（持 bit17，`tid` 非空）、`site_member`（`sys_perm=0` 直通） → `200` + 调 IAM 建号 + 落本地用户 | 均 → `403` + `40301` + 固定中文 + `data.need_apply=true`，`iam_create_calls=0` | #2958 是 #2934「网点管理员只能申请加入」同一规则在 API 层的补齐 |
| `backend/handlers/iam_proxy_test.go:102` | `assert.True(t, w.Code == 200 \|\| 401, "Should not crash")` | **保持不变**（门控位于 tenant 401 之后，该用例无 role context 且 `tenant_id` 只写在 gin key 上 → 仍 401） | 无行为变化即不翻转；避免为了绿灯而放宽断言 |
| `backend/handlers/iam_proxy_test.go:357` | 同上（`200 \|\| 401`） | **保持不变** | 同上 |
| `git log -S"iam/users" --oneline -- backend/handlers/*_test.go` | 无任何用例断言「`site_admin` 可经 `POST /api/iam/users` 建号」 | 新增 `iam_create_user_2958_test.go` 固定拒绝语义 | 缺口从未被测——这正是它在 #2934 审计中隐身的原因 |
| 全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0` 直通（`docs/spec/permissions.md:272`） | 直通 | **保持不变**（本端点改由 handler 严格判定，不改中间件） | 改全局会让所有旧 token 面同时变色，超出本单 |

**结论**：本单**不翻转任何既有测试断言**（已在 §1 用两处 `:102` / `:357` 逐条核对）；被收紧的是生产权限语义，由新增用例固定。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 门控谓词（`backend/handlers/iam_proxy.go`，与 `CreateUser` 同文件）

```go
// #2958: POST /api/iam/users 是平台级「建号」端点（直接创建 IAM 账号 + 本地用户），
// 且当前前端无调用方。它的收口不沿用 RequireSysPerm 的 sys_perm==0 legacy 直通：
// 位图缺失时 fail-closed。业务角色判据与 #2934 同源（网点管理员只能申请加入）。
func iamCreateUserDenied(ctx context.Context) bool {
	if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleSiteAdmin {
		return true
	}
	return middleware.GetSysPerm(ctx)&(1<<middleware.SysPermUserCreate) == 0
}
```

#### 3.2 接线位置（`CreateUser` 内，**任何 IAM 调用 / DB 写之前**）

| 位置 | 行为 |
|------|------|
| `backend/handlers/iam_proxy.go:308` 之后（`tenantID == ""` → 401 之后、唯一性查询与 `:413` IAM 调用之前） | `if iamCreateUserDenied(c.Request.Context()) { respondSiteAdminDirectCreateDenied(c); return }` |

- 复用 `backend/handlers/user_role_2934.go` 的 `respondSiteAdminDirectCreateDenied`（`403` / `40301` / 固定中文 / `need_apply`）→ 文案单一 owner，不新建常量、不改 #2934 代码。
- 置 401 之后而非函数首行：保留 `tid==""` 的 401 语义（既有两处 smoke 用例不受影响，§2）。

#### 3.3 测试（新增 `backend/handlers/iam_create_user_2958_test.go`）

复用 `setupScene2766(t)`（fake IAM + 一次性 PG），router 只挂生产同款 `POST /api/iam/users → (*IAMProxyHandler).CreateUser`（门控在 handler 内，无需中间件）。

| 用例 | actor（`testutil.TestActor`） | 期望 |
|------|------------------------------|------|
| `TestIAMCreateUser2958_SiteAdminDenied`（红绿靶） | `{TenantID: merchantOrg, OrgID: siteOrg, Role: "ADMIN", SysPerm: 1<<15\|1<<16\|1<<17}`（=生产 site_admin 位图） | `403` / `40301` / 中文固定文案 / `need_apply=true` / `createCalls()==0` |
| `TestIAMCreateUser2958_RoleBitMatrix` CASE 1 | 同 site_admin（持 bit17） | `403`、`CREATES=0`（**证明持位不等于可用**） |
| CASE 2 | `{Role:"STAFF", SysPerm:0}`（site_member，无位图 → legacy 直通面） | `403`、`CREATES=0`（**本单核心漏口**） |
| CASE 3 | `{Role:"STAFF", SysPerm: 1<<16}`（有位图但缺 17） | `403`、`CREATES=0` |
| CASE 4 | `{TenantID: merchantOrg, OrgID: merchantOrg, Role:"ADMIN", SysPerm: 1<<17}`（merchant_admin） | `200`、`CREATES=1`（不误伤） |
| CASE 5 | `{Role:"NAMESPACE_ADMIN", SysPerm: 1<<17}`（system_admin） | `200`、`CREATES=1`（不误伤） |
| CASE 6 | `{Role:"NAMESPACE_ADMIN", SysPerm: 1<<17}` 且 tenant 为空 | `401`、`CREATES=0`（tenant 守卫语义保持） |

#### 3.4 证据执行器（新增 `scripts/verify-2958.sh`）

模式 `r1|r2|r3|r4`，产物写 `docs/evidence/2958/`；首行 provenance `# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=false`，次行 `GENERATED_AT_HEAD=<sha>`，末行 `# RESULT=PASS|FAIL`。

- `r1`（红绿）：HEAD 跑 `TestIAMCreateUser2958_SiteAdminDenied` → `GREEN_TEST_EXIT=0`；随后在**工作树内**临时删除 `if iamCreateUserDenied(...) {...}` 三行（红样），重跑同一用例必须 **FAIL**（`RED_TEST_EXIT=1`），立即还原并断言 `git diff --quiet -- backend/handlers/iam_proxy.go`（`GATE_RESTORED=1`）。红样失败路径也必须还原（`trap`）。
- `r2`（矩阵）：跑 `TestIAMCreateUser2958_RoleBitMatrix`，采集 6 组 token。
- `r3`（文档）：对 `docs/spec/api/api.md`（§2.6.2 权限行、§10.18.1 表）与 `docs/spec/permissions.md`（§4.3 例外观测）做 token 断言。
- `r4`（构建）：`go build ./...`、`go test ./handlers -run '^$' -count=1`（编译冒烟）、`gofmt -l` 改动文件、`scripts/api-endpoint-check.sh --check`（临时文件只含 `POST /api/iam/users`）。
- 环境固定：`POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_2958 IAM_NAMESPACE=test-ns IAM_SECRET=test-secret-2958`；`GOCACHE`/`TMPDIR` 落 `tmp/`；重命令经 `scripts/heavy-run.sh`。产物只打印 `TOKEN=VALUE` 与 `--- PASS/FAIL`，不打印裸 `go test` 命令行（P20）。
- **提交约定**：实现 + 测试 + 执行器以 `fix(issue-2958): …` 开头；证据产物另用 `docs(evidence): issue-2958 …` 提交（不带 `fix(issue-2958)` 前缀，避免 `git log --grep` 取到证据提交导致红绿基线错位）。

#### 3.5 文档（见 `## Core Update`）

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §2.6.2「创建 IAM 用户 (JIT)」（`:781`） | 只有接口/请求/响应示例，**无「权限」行** | 新增「权限与门控」小节：① 需 `sys_perm bit 17 (user:create)`，本端点**严格判定**（位图缺失 = 拒绝，不沿用 `sys_perm==0` 直通）；② `site_admin` → `403` + `40301` + 固定中文「仅商户管理员可创建/邀请，请提交申请」+ `data.need_apply=true`，在任何 IAM 调用之前；③ 标注 legacy 端点（当前前端无调用方，#2958） | 权限契约必须在 API 文档登记（同 #2766/#2934 的登记义务），否则「同一建号能力仍有无门控端点」在文档层不可见 |
| `docs/spec/api/api.md` §10.18.1「业务角色门控（#2934）」（`:7085`） | 表内仅 `POST /api/users`、`POST /api/admin/bulk-import/accounts`、`POST /api/sites/:id/invites/send` 三行 | 表内新增一行 `POST /api/iam/users`：`site_admin` 与「无 `user:create` 位」均 `403/40301` + 固定中文 + `need_apply`，在 IAM 调用之前 | Follow-up 的 `proposed_acceptance` 明确要求在该表登记 |
| `docs/spec/permissions.md` §4.3（`:272`） | 「`RequireSysPerm` 的 `sys_perm==0` 直通与 `RequireCusPerm` 的 `cus_perm==0` 直通（兼容旧 token）保持不变」 | 追加一条例外观测：`POST /api/iam/users` 在 handler 内按 `user:create` **严格**判定（位图缺失=拒绝），**全局中间件语义不变**；理由 = 该端点直接创建 IAM 账号且无 UI 调用方（#2958） | 权限总表若只写「直通不变」，会与本端点的严格判定冲突；显式登记例外避免下一位读者按错口径改代码 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 门控红绿：`site_admin` 持 bit17 仍被拒；去掉门控后用例必红 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_create_user_2958_test.go` | `bash scripts/verify-2958.sh r1` | actor = site_admin（`tid=merchantOrg`/`oid=siteOrg`/`Role=ADMIN`/`SysPerm=bit15-17`）；请求体 `{name,email,auto_generate:true}`；HEAD vs 红样（临时删除门控） | 后端 | `GREEN_TEST_EXIT=0`、`CASE_SA_HTTP=403`、`CASE_SA_CODE=40301`、`CASE_SA_CREATES=0`、`CASE_SA_NEED_APPLY=1`、`RED_TEST_EXIT=1`、`GATE_RESTORED=1`、`R1_OK=1` | R1 |
| R2 角色 × 位图矩阵（6 用例，含 legacy 直通面与两个不误伤正向） | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_create_user_2958_test.go` | `bash scripts/verify-2958.sh r2` | fake IAM httptest + 一次性 PG；`MATRIX_CASES=6` 的六组 actor/tenant 组合 | 后端 | `CASE_SA_BIT17_HTTP=403`、`CASE_SM_LEGACY_HTTP=403`、`CASE_SM_LEGACY_CREATES=0`、`CASE_SM_OTHERBIT_HTTP=403`、`CASE_MA_HTTP=200`、`CASE_MA_CREATES=1`、`CASE_NSA_HTTP=200`、`CASE_NOTENANT_HTTP=401`、`MATRIX_FAIL=0`、`R2_OK=1` | R2 |
| R3 文档口径（API §2.6.2 权限行、§10.18.1 表行、permissions §4.3 例外） | `docs/spec/api/api.md`、`docs/spec/permissions.md` | `bash scripts/verify-2958.sh r3` | 修后文档只读 token 断言 | 文档 | `DOC_API_PERM_LINE=1`、`DOC_API_GATE_ROW=1`、`DOC_PERM_EXCEPTION=1`、`DOCS_EXIT=0`、`R3_OK=1` | R3 |
| R4 编译 / 编译冒烟 / 格式化 / 端点注册 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_create_user_2958_test.go`、`scripts/verify-2958.sh` | `bash scripts/verify-2958.sh r4` | 修后干净工作树（重命令经 `scripts/heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=1`、`R4_OK=1` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `setupScene2766`：`Merchant{TenantID:merchantOrg, OrgID:merchantOrg}`、`Site{ID:s1, TenantID:merchantOrg, OrgID:siteOrg}`；actor `{TenantID:merchantOrg, OrgID:siteOrg, Role:"ADMIN", SysPerm:1<<15\|1<<16\|1<<17}`；body `{"name":"红绿样本2958","email":"redgreen_2958@example.com","auto_generate":true}`；fake IAM 对 `api/v1/users` 建号请求计数 | `POST /api/iam/users`（`IAMProxyHandler.CreateUser`，生产注册于 `backend/main.go:315`） | `docs/evidence/2958/R1-redgreen.txt` | 首行 provenance；`GREEN_TEST_EXIT=0`、`CASE_SA_HTTP=403`、`CASE_SA_CODE=40301`、`CASE_SA_CREATES=0`、`CASE_SA_NEED_APPLY=1`；红样段 `RED_TEST_EXIT=1`、`GATE_RESTORED=1`；`R1_OK=1`；末行 `# RESULT=PASS` | 红样仍绿（`RED_TEST_EXIT=0` = 断言测不到门控）；`GATE_RESTORED` 非 1（源码未还原）；`CASE_SA_CREATES` 非 0（先建号后拒绝）；403 文案非中文/非逐字固定值 → FAIL |
| R2 | 同 R1 现场，6 组 actor：site_admin(bit17) / site_member(`SysPerm:0`) / site_member(`SysPerm:1<<16`) / merchant_admin(`SysPerm:1<<17`) / namespace_admin(`SysPerm:1<<17`) / namespace_admin + 空 tenant | 同 R1 | `docs/evidence/2958/R2-role-matrix.txt` | `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_SA_BIT17_HTTP=403`、`CASE_SM_LEGACY_HTTP=403`、`CASE_SM_LEGACY_CREATES=0`、`CASE_SM_OTHERBIT_HTTP=403`、`CASE_MA_HTTP=200`、`CASE_MA_CREATES=1`、`CASE_NSA_HTTP=200`、`CASE_NOTENANT_HTTP=401`、`R2_OK=1` | `site_member`（`SysPerm:0`）仍 200（legacy 直通未收口）；`merchant_admin` 被误拒（`CASE_MA_HTTP` ≠ 200）；`namespace_admin` 被误拒；空 tenant 变 403（401 语义被门控吃掉）→ FAIL |
| R3 | 修后 `docs/spec/api/api.md`（§2.6.2 + §10.18.1）与 `docs/spec/permissions.md`（§4.3） | `bash scripts/verify-2958.sh r3` | `docs/evidence/2958/R3-docs.txt` | `DOC_API_PERM_LINE=1`（§2.6.2 含 `user:create` + 「严格」+ `40301`）、`DOC_API_GATE_ROW=1`（§10.18.1 表含 `POST /api/iam/users` 行 + 「仅商户管理员可创建/邀请，请提交申请」）、`DOC_PERM_EXCEPTION=1`（§4.3 含该端点 + 严格判定 + 全局语义不变）、`DOCS_EXIT=0`、`R3_OK=1` | §2.6.2 仍无权限行；§10.18.1 表缺该端点；§4.3 仍写「全局直通不变」而无例外 → FAIL |
| R4 | 修后干净工作树（2 个 Go 文件 + 1 个执行器）；`POST /api/iam/users` 单端点清单 | `bash scripts/verify-2958.sh r4` | `docs/evidence/2958/R4-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=1`、`R4_OK=1` | 编译失败；`gofmt` 有差异；`ENDPOINT_UNKNOWN` 非 0 或 `ENDPOINT_TOTAL=0`（端点门禁空转）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：4 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2958)` 提交；`docs/evidence/2958/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **section order**：R1 段序固定 `GREEN_*` → `RED_TEST_EXIT` → `GATE_RESTORED` → `R1_OK`；R2 段序固定 `CASE_SA_BIT17_*` → `CASE_SM_LEGACY_*` → `CASE_SM_OTHERBIT_*` → `CASE_MA_*` → `CASE_NSA_*` → `CASE_NOTENANT_*` → `MATRIX_*` → `R2_OK`。
- **row count**：R1 断言 token 行数 = 8；R2 = 11；R3 = 5；R4 = 7。
- **ID set**：`CASE_SA_CODE` 必须逐字 `40301`（不是 `40303`：本端点统一走「角色禁止 + 请申请」契约）。
- **language**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；403 文案必须 CJK 且逐字等于「仅商户管理员可创建/邀请，请提交申请」。
- **derived values**：`CASE_*_CREATES` 来自 fake IAM 对 `api/v1/users` 建号请求的计数，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，每条以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 收口判据 = `(business_role == site_admin) OR (sys_perm 缺 bit17)`，两条件任一命中即 `403/40301` | Architect（依据 `docs/spec/permissions.md:50-54` + #2934 裁定） | 本计划接受即锁定 | 只留业务角色谓词 → `site_member`（无位）仍可建号（本单核心漏口）；只留 `RequireSysPerm` → `site_admin`（持 bit17）仍可建号 |
| D2 门控放**handler 内**（不新增路由中间件） | Architect | 本计划接受即锁定 | 路由层 `RequireSysPerm` 的 `sys_perm==0` 直通（`docs/spec/permissions.md:272`）对 `site_member` 无效，且其错误面是 `40303`，会让「同一端点两种错误码」撕裂契约（D4） |
| D3 门控置于 `tenantID=="" → 401` **之后**、唯一性查询与 IAM 调用**之前** | Architect | 本计划接受即锁定 | 提前到函数首行会让 `iam_proxy_test.go:102` / `:357`（`200\|\|401`）变 403，需要翻转既有断言；401 语义属认证层，不属角色层 |
| D4 错误契约统一 `403` + `40301` + 固定中文「仅商户管理员可创建/邀请，请提交申请」+ `data.need_apply=true`，复用 `respondSiteAdminDirectCreateDenied` | Architect（依据 #2934 `docs/spec/ui/ui.md` §3.30 文案） | 本计划接受即锁定 | 若改用 `40303`，前端/运维将无法区分「角色禁止」与「权限位缺失」，与 #2934 三端点口径不一致 |
| D5 本端点**不沿用** `sys_perm==0` 的 legacy 直通（handler 内严格），但**不改**全局中间件语义（`docs/spec/permissions.md:272` 保持） | Architect + Owner（权限口径） | 本计划接受即锁定；退出条件 = Owner 书面要求对全部端点收紧 | 沿用直通 → 「无 bit17 角色」漏口不闭合，Follow-up 的验收无法满足；改全局 → 波及所有旧 token 面（另立 Issue） |
| D6 不删除/不重命名该端点（保留 legacy 能力），仅在文档标注「当前前端无调用方」 | Architect | 本计划接受即锁定 | 直接下线路由需确认外部集成方（仓库内不可证），风险高于加门控；Follow-up 给了「登记或标注下线」二选一，本单取登记 + 门控 |
| D7 不改 `frontend-pc` / `frontend-mobile`（无调用方，无 UI 面） | Architect | 本计划接受即锁定 | 若后续出现调用方，需按 `40301 + need_apply` 做前端提示（另立 Issue） |
| D8 全量 `go test ./...` 不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑 `go build ./...` + 定向单测 + 编译冒烟 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`，已核验） | 若 #2450 关闭/换波，`/work` 必须重新绑定后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2958 --summary-file docs/evidence/2958/work-summary.md --changed-files docs/evidence/2958/changed-files.txt --evidence-file docs/evidence/2958/evidence.json --report docs/evidence/2958/pre-ready-2958.json`
- 行级验证：`bash scripts/verify-2958.sh r1 r2 r3 r4`（逐行 PASS/FAIL，产物落 `docs/evidence/2958/`）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + 定向单测 + 编译冒烟在本单，全量由 develop 批次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧（不阻塞本单 ready）：本端点无 UI 调用方，预生产走查退化为「以 `site_admin` 令牌调 `POST /api/iam/users` 应得 `403/40301`」；执行与回评归部署侧。

## Out of Scope

- `PUT /api/iam/users/:id`（`backend/main.go:319`，`UpdateIAMUser`）与 `GET /api/iam/users/search` 等相邻代理端点：本单只收口「建号」，其余端点权限面另立 Issue（观察到无 `sys_perm` 门控，但无 `create` 语义）。
- `api.POST("/iam/users/:user_id/invite", ...)`（`backend/main.go:265`）：实现为桩（`iam_proxy.go:649-672` 直接返回 20000，无 IAM 调用、不建号），不构成本单的建号旁路。
- 全局 `RequireSysPerm` / `RequireCusPerm` 的 `sys_perm==0`、`cus_perm==0` 直通语义（`docs/spec/permissions.md:272`）：保持，不在本单统一收紧。
- beaconiam（IAM）侧授权语义与 IAM `api/v1/users` 的命名空间可见性：不改、不跨仓。
- 前端 PC/移动端与 weapp：本端点无调用方，无 UI 改动、无真机走查。
- #2934 已收口的三个端点与其证据（`docs/evidence/2934/`）：不回改。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2958.sh r1` | `docs/evidence/2958/R1-redgreen.txt` | exit 0 且含 `GREEN_TEST_EXIT=0`、`CASE_SA_HTTP=403`、`CASE_SA_CODE=40301`、`CASE_SA_CREATES=0`、`CASE_SA_NEED_APPLY=1`、`RED_TEST_EXIT=1`、`GATE_RESTORED=1`、`R1_OK=1` | PASS（8 项 token 全为期望值） | 红样仍绿（`RED_TEST_EXIT=0`）、源码未还原（`GATE_RESTORED` 非 1）、仍先建 IAM 账号（`CASE_SA_CREATES` 非 0）→ FAIL | dev |
| R2 | `bash scripts/verify-2958.sh r2` | `docs/evidence/2958/R2-role-matrix.txt` | exit 0 且含 `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_SA_BIT17_HTTP=403`、`CASE_SM_LEGACY_HTTP=403`、`CASE_SM_LEGACY_CREATES=0`、`CASE_SM_OTHERBIT_HTTP=403`、`CASE_MA_HTTP=200`、`CASE_MA_CREATES=1`、`CASE_NSA_HTTP=200`、`CASE_NOTENANT_HTTP=401`、`R2_OK=1` | PASS（11 项 token 全为期望值） | `site_member`（`SysPerm:0`）仍 200、`merchant_admin` 或 `namespace_admin` 被误拒、空 tenant 变 403 → FAIL | dev |
| R3 | `bash scripts/verify-2958.sh r3` | `docs/evidence/2958/R3-docs.txt` | exit 0 且含 `DOC_API_PERM_LINE=1`、`DOC_API_GATE_ROW=1`、`DOC_PERM_EXCEPTION=1`、`DOCS_EXIT=0`、`R3_OK=1` | PASS（5 项 token 全为期望值） | §2.6.2 缺权限行、§10.18.1 缺该端点行、§4.3 缺例外登记 → FAIL | dev |
| R4 | `bash scripts/verify-2958.sh r4` | `docs/evidence/2958/R4-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`ENDPOINT_OK=1`、`ENDPOINT_UNKNOWN=0`、`ENDPOINT_TOTAL=1`、`R4_OK=1` | PASS（7 项 token 全为期望值） | 编译失败、`gofmt` 差异、端点 registry 缺该路径或门禁空转 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/iam_proxy.go`
- `backend/handlers/iam_create_user_2958_test.go`
- `scripts/verify-2958.sh`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `docs/evidence/2958/plan.md`
- `docs/evidence/2958/R1-redgreen.txt`
- `docs/evidence/2958/R2-role-matrix.txt`
- `docs/evidence/2958/R3-docs.txt`
- `docs/evidence/2958/R4-build.txt`
- `docs/evidence/2958/evidence.json`
- `docs/evidence/2958/changed-files.txt`
- `docs/evidence/2958/work-summary.md`
- `docs/evidence/2958/pre-ready-2958.json`

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | Go 定向单测（HEAD 绿 + 工作树红样必红） |
| R2 | runtime | Go 定向单测（角色 × 位图矩阵 + legacy 直通面） |
| R3 | static | 文档口径 token |
| R4 | runtime | `go build` / 编译冒烟 / `gofmt` / 端点 registry |

### Workload

- Size: M
- Basis: 5 个文件（2 Go 源/测试 + 1 证据执行器 + 2 文档），4 条证据行，无 migration、无 IAM 改动、无跨仓依赖、无前端改动；契约面 1 处（`POST /api/iam/users` 权限行）
- Confidence: high（判据与 fake IAM/一次性 PG 基建均已存在于 #2766/#2934；风险集中在「门控位置」与既有 smoke 断言的相互作用，已在 §2/D3 固定）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2958/R1-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2958/R2-role-matrix.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2958/R3-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2958/R4-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*

