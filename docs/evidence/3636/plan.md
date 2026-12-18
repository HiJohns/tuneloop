## Accepted Plan (Rev 1)

Issue: #3636 — [Bug][PC] #3333 复测阻断：admin 分账配置任意商户 404；删除网络失败 toast 显示 Failed to fetch
Checks-Index: v1

Tags: bug, code:go, code:js

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js" --files "backend/handlers/billing.go,backend/handlers/billing_settlement_scope_3636_test.go,frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/tests/merchantDeleteFailure-3636.test.mjs,scripts/verify-3636.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> `WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）；无 `WARN:CHECK_UNKNOWN_TAG`。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与文档阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；Go 测试、node 测试、ESLint 与 PC build 证据由 `/work` 在 heavy 结点生成。

## 现状核对（只读，baseline `origin/develop` @ `f225f2344`）

| # | 事实 | 位置 / 依据 |
|---|---|---|
| 1 | 结算配置两条路由均挂在 `authRequired` 下（无角色/sys_perm 中间件）：`GET /api/admin/merchant/:id/settlement` → `GetSettlementConfig`；`PUT /api/admin/merchant/:id/settlement` → `UpsertSettlementConfig` | `backend/main.go:929-930`；`backend/handlers/billing.go:259-363` |
| 2 | 两个 handler 均先按 `id` 查商户（`IdentityCtx` 关闭自动租户 scope，失败即 404 `merchant not found`），再调用 `settlementConfigAllowed` | `backend/handlers/billing.go:268-275,310-318,368-376` |
| 3 | `settlementConfigAllowed` 的唯一判定是 `resolveOperatorMerchantConfig(ctx)`：若上下文解析到**任意**商户 `op` 且 `op.OrgID != target.OrgID` → 404 | `backend/handlers/billing.go:368-376` |
| 4 | `resolveOperatorMerchantConfig` 委托 `resolveOperatorMerchant2247`：先按 JWT `oid` 查 `merchants.org_id`，命中即返回该商户；再按 `tid` 仅在唯一商户时返回。**没有平台管理员前置短路** | `backend/handlers/merchant_config_anchor_2251.go:25-26`；`backend/handlers/merchant_scope_2247.go:22-37` |
| 5 | 预生产真实数据形态：`admin@tuneloop.com` 是 `namespace_admin`（`functional_roles` 含 `namespace_admin`，JWT `tid`/`oid` 为平台企业/命名空间 org `3cfa99da…`）；`merchants` 中存在 `org_id=3cfa99da…` 的平台商户行（#2687 只读查询列出 4 个商户根 org：`bfce6c6d…`/`bd6bfa4b…`/`3cfa99da…`/`04bfefad…`），且 3 个商户共享 `tenant_id=3cfa99da…` | `docs/evidence/2734/plan.md:12-13`；`docs/evidence/2687/plan.md:74`；`docs/evidence/2687/R5-relation-role-inventory.txt:14`；`docs/evidence/2927/role-model-20261210.txt:22` |
| 6 | 由此根因：平台管理员 `oid=3cfa99da…` 命中 `merchants.org_id=3cfa99da…` 的平台商户 → `resolveOperatorMerchantConfig` 返回该商户；当目标为其它商户（卡丹萨 / QA-3051-1207 等）时 `op.OrgID != target.OrgID` → 全部 404（与 #3636 现象一致）；`GET /api/merchants/:id` 不受该判定影响，故仍 200 | 根因链路：`billing.go:369` → `merchant_scope_2247.go:24-27` → `billing.go:370-372`；#3636 正文现象 |
| 7 | `middleware.GetBusinessRole` 已能识别平台管理员：`role == "NAMESPACE_ADMIN"` 或 `fn_roles` 含 `namespace_admin` 或 `tid == ""` → `system_admin`；`PLATFORM_ROOT_ORG_ID` 命中 → `platform_staff` | `backend/middleware/iam.go:624-668` |
| 8 | 既有测试约束（不得回归）：#2261 测试平台管理员用空 `tenant/org` 调 settlement 期望 200；商户管理员本商户 200 / 跨商户 404；#2260 测试平台管理员（`tid=shared`）跨**其他 tenant** 的商户期望 404 | `backend/handlers/merchant_settlement_scope_2261_test.go:76-94`；`backend/handlers/write_attribution_2260_test.go:129-162` |
| 9 | 删除失败 toast 根因：`handleDelete` 的 `catch` 分支 `failureText` 为 `isBusinessCorrectableConflict(error) ? conflictText(error, '删除商户失败') : (error?.message 兜底 '删除商户失败')`；断网时浏览器 `TypeError('Failed to fetch')` 直接作为 toast 文案传入 `reportDeleteFailure` | `frontend-pc/src/pages/MerchantManagement.jsx:281-284`；`frontend-pc/src/services/operationOutcome.js:1-26`（`reportDeleteFailure` 在 `frontend-pc/src/pages/MerchantManagement.jsx:232-258`） |
| 10 | 唯一正确文案出口 `userFacingErrorMessage(error, fallback)` 已存在：仅 `name === 'ApiError'` 透传已中文化 message，其余异常（含 `TypeError`）回落中文 fallback | `frontend-pc/src/services/apiError.js:61-71` |
| 11 | 核心文档已规定正确行为（实现与文档冲突，修实现即对齐文档，无需改文档）：断网/网络错误必须经 `userFacingErrorMessage`，禁止页面内联 `err?.message` ASCII 兜底写法；删除仍 active 时既有 30 秒 toast 文案不变（即「删除商户失败」） | `docs/spec/api/api.md:65`；`docs/spec/ui/ui.md:3737-3740` |
| 12 | 既有前端守卫：`catchGuardWiring-2700` 仅检查 `handleSubmit` 的 catch；`operationOutcomeWiring-3330` 仅检查删除/分账接线与成功判定计数；`merchantCreateSuccess-2841` 检查同页 `resp.code !== 20000` 恰 2 处；`scan-catch-guard-2609.sh` 只扫含 `message.error(` 的行，漏掉经 `failureText` 变量传入的 `error?.message` | `frontend-pc/tests/catchGuardWiring-2700.test.mjs:57-88`；`frontend-pc/tests/operationOutcomeWiring-3330.test.mjs:49-110`；`frontend-pc/tests/merchantCreateSuccess-2841.test.mjs:137`；`scripts/scan-catch-guard-2609.sh:9-21` |

## 变更设计

### B1 后端：`settlementConfigAllowed` 显式区分平台管理员 / 商户管理员 / 未解析非管理员（`backend/handlers/billing.go`）

在 `billing.go` 新增/收敛唯一判定（仅改 `settlementConfigAllowed` 及其小 helper，不动 handler 主体成功路径）：

1. **平台管理员短路（先于商户解析）**
   - 判据（复用共享谓词，不新写第二份角色字符串判定）：
     - `middleware.GetBusinessRole(ctx)` ∈ `{BusinessRoleSystemAdmin, BusinessRolePlatformStaff}`；**或**
     - 上下文已有 `middleware.ContextKeyIAMClient` 的 `*services.IAMClient` 时，`isPlatformOrg2247(client, middleware.GetOrgID(ctx))`（IAM 组织 `is_primary=true`）；
   - 范围：平台管理员**不是某单一商户**，按 `tenant` 校验目标商户：`tid := middleware.GetTenantID(ctx)`；当 `tid == ""`（兼容 #2261 合成平台管理员用例）**或** `merchant.TenantID == tid` **或** `merchant.OrgID == tid` 时放行；否则 404（保持 #2260 跨 tenant 404 断言不翻转）。
   - 关键：平台管理员**不得**再进入 `resolveOperatorMerchantConfig`，避免命中 `org_id=3cfa99da…` 的平台商户后把其他商户全部 404。
2. **商户管理员/已解析商户**
   - 非平台管理员：`op, ok := resolveOperatorMerchantConfig(ctx)`；仅 `ok && op.OrgID != "" && op.OrgID == merchant.OrgID` 放行；跨商户 404 不变。
3. **未解析的非平台身份**
   - 不再沿用旧「无法解析（平台管理员）不限制」的兜底；一律 404（关闭 `site_admin`/`site_member` 等未解析身份可读写任意商户结算配置的越权面）。错误响应沿用既有单一 404 文案 `"merchant not found"`（保持 `billing.go` 的 ASCII 文案计数不变，不新增 `scan-ascii-messages` 基线条目）。
4. 不改 `GetSettlementConfig` / `UpsertSettlementConfig` 的查询、写入锚（`merchant.OrgID`）、成功响应结构；不新增/修改路由与中间件；不改迁移。

### B2 前端：删除网络失败文案走唯一出口（`frontend-pc/src/pages/MerchantManagement.jsx`）

- `handleDelete` 的 `catch` 分支将
  `isBusinessCorrectableConflict(error) ? conflictText(error, '删除商户失败') : (error?.message || '删除商户失败')`
  改为
  `isBusinessCorrectableConflict(error) ? conflictText(error, '删除商户失败') : userFacingErrorMessage(error, '删除商户失败')`。
- 保留 `reportDeleteFailure({ merchantId, failureText, ambiguous: isAmbiguousCreateFailure(error) })` 委托、`reportDeleteFailure` 里的核对/三态通知逻辑、`resp.code !== 20000` 成功判定（同页仍恰 2 处）、响应体分支 `resp.message || '删除商户失败'` 不变。
- 效果：DELETE 网络中断后 `error` 为 `TypeError('Failed to fetch')`，`userFacingErrorMessage` 回落「删除商户失败」；`reportDeleteFailure` 核对 `GET /api/merchants/:id` 确认商户仍 active → `createOperationNotice` 返回 `{status:'failed', text:'删除商户失败'}` → 30 秒 toast「删除商户失败」，不出现结果未知 Alert；已删除（`status=inactive`/40400）分支仍走既有「该商户已删除（上次操作已生效），列表已刷新」。

### B3 测试与证据 runner

- 新增 `backend/handlers/billing_settlement_scope_3636_test.go`（表驱动/多 actor，`testfixtures.SetupTestDB`，不建连接/不做 DDL）：
  - fixture：`sharedTenant`、`platformOrg`、`orgA`、`orgB`；商户 `platform`（`tenant_id=sharedTenant, org_id=platformOrg`，模拟 tuneloop 平台商户行）、商户 A（`tenant_id=sharedTenant, org_id=orgA`）、商户 B（`tenant_id=sharedTenant, org_id=orgB`）、跨 tenant 商户 X（`tenant_id=otherTenant, org_id=orgX`）。
  - 真实入口路由 `GET /api/admin/merchant/:id/settlement` 与 `PUT /api/admin/merchant/:id/settlement`，actor 中间件沿用 `testutil.TestActor.InjectContext`：
    1. 平台管理员（`TenantID=sharedTenant, OrgID=platformOrg, Role="OWNER", FunctionalRoles=["namespace_admin"]`，模拟生产 admin）：对 `platform`/A/B 的 GET 均 200；对 B 的 PUT 200 且配置行 `tenant_id=orgB`；对跨 tenant 商户 X 的 GET 仍 404（保持 #2260 语义）。
    2. 商户管理员 A（`TenantID=orgA, OrgID=orgA, Role="OWNER"`）：对 A GET 200；对 B GET/PUT 404。
    3. 未解析非管理员（`TenantID=orgA, OrgID=siteOrg, Role="ADMIN"`，`businessRole=site_admin`）：对 A GET 404（负例，修前因旧兜底返回 200）。
    4. 空 `tid/org` 平台管理员（`Role="NAMESPACE_ADMIN"`）对 B GET 200（保持 #2261 现有用例口径）。
  - 用例输出 `t.Logf` 语义 token（`R1_ADMIN_GET_TARGET=200`、`R1_ADMIN_PUT_TARGET=200`、`R1_ADMIN_GET_PLATFORM=200`、`R1_ADMIN_CROSS_TENANT=404`、`R1_MERCHANT_ADMIN_OWN=200`、`R1_MERCHANT_ADMIN_CROSS=404`、`R1_SITE_ADMIN_DENIED=404`、`R1_EMPTY_TID_ADMIN=200`），供 runner 归一为合同 token。
- 新增 `frontend-pc/tests/merchantDeleteFailure-3636.test.mjs`（Node `node --test`，源码结构断言 + 纯函数运行时模拟，Architect 豁免见 Decision Lock）：
  - 定位 `MerchantManagement.jsx` 的 `handleDelete` 函数块：其 catch 必须逐字包含 `userFacingErrorMessage(error, '删除商户失败')`；该块不得出现 `error?.message` / `error.message` 裸透传；仍调用 `reportDeleteFailure(` 且带 `isAmbiguousCreateFailure(error)`；响应分支仍保留 `resp.message || '删除商户失败'`。
  - 运行时模拟：`failureText = userFacingErrorMessage(new TypeError('Failed to fetch'), '删除商户失败')` + `createOperationNotice({state:'not_applied', ambiguous:true, failureText, appliedText:DELETE_APPLIED_NOTICE, unknownText:DELETE_UNKNOWN_NOTICE})` → `status==='failed'` 且 `text==='删除商户失败'`，不含 `Failed to fetch`，非 unknown；`ApiError('权限不足')` 仍透传中文；`applied` 分支仍返回 applied 文案。
  - 负例/可证伪：对旧表达式 `(error?.message || '删除商户失败')` 的朴素实现，同一 TypeError 得到 `Failed to fetch`，测试断言其被判红（`R2_NAIVE_BASELINE_RED=1`）。
  - 输出 token：`R2_SOURCE_GUARDED=1`、`R2_DELETE_FAILURE_TEXT_ZH=1`、`R2_NO_ASCII_LEAK=1`、`R2_UNKNOWN_ALERT_ABSENT=1`、`R2_NAIVE_BASELINE_RED=1`、`R2_APIERROR_PASSTHROUGH=1`。
- 新增 `scripts/verify-3636.sh`（`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3636`，末段 `verify_lib_finish 3636 --dir docs/evidence/3636`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测，缺 Node/PG 为 exit 2 不降级 PASS；`set -uo pipefail`）：
  - `r1`：Go 定向 `cd backend && go test ./handlers -run 'TestSettlementConfig_3636|TestSettlementConfig_ExplicitMerchantScope_2261|TestSettlementConfig_AnchoredToMerchantOrg_2260' -count=1 -v`，经 `scripts/go-test-guard.sh` 判真跑用例，提取 `R1_*` token 与 `R1_GO_TEST_EXIT=0`；产物 `docs/evidence/3636/R1-settlement-scope.txt`。
  - `r2`：Node 22 运行 `node --test tests/merchantDeleteFailure-3636.test.mjs tests/operationOutcomeWiring-3330.test.mjs tests/catchGuardWiring-2700.test.mjs tests/userFacingErrorMessage.test.mjs tests/merchantCreateSuccess-2841.test.mjs`（新用例 + #3330/#2700/#2841/#2609 回归），断言新 token 与三个回归 exit 0；产物 `docs/evidence/3636/R2-delete-toast.txt`。
  - `r3`：回归构建/静态检查：`cd backend && go build ./...`、`cd backend && go test ./... -run '^$' -count=1`（编译冒烟，不跑全量断言）、`cd frontend-pc && node node_modules/eslint/bin/eslint.js src/pages/MerchantManagement.jsx --format json`（`no-undef=0` 且 exit 0）、`cd frontend-pc && node node_modules/vite/bin/vite.js build`；产物 `docs/evidence/3636/R3-regression-build.txt`。
  - `red`（非合同模式，仅工作期红绿取证）：在基线 worktree（只回退 `billing.go`/`MerchantManagement.jsx`，保留新测试）运行 r1/r2 对应测试，保存失败输出到 `docs/evidence/3636/R1-red-defect.txt`（要求 r1 基线失败于 `R1_ADMIN_GET_TARGET`/`R1_SITE_ADMIN_DENIED`、r2 基线失败于 `R2_SOURCE_GUARDED`/`R2_DELETE_FAILURE_TEXT_ZH`）。

## 被翻转的既有断言

本计划**不翻转**任何既有断言：

- `backend/handlers/merchant_settlement_scope_2261_test.go`：商户管理员本商户 200 / 跨商户 404、空 tenant/org 平台管理员 200 全部保持；
- `backend/handlers/write_attribution_2260_test.go:156-162`：平台管理员跨 tenant 商户 404 保持（B1 用 `tid` 门控平台管理员范围）；
- `frontend-pc/tests/operationOutcomeWiring-3330.test.mjs`、`catchGuardWiring-2700.test.mjs`、`merchantCreateSuccess-2841.test.mjs`、`operationOutcome-3330.test.mjs`、`userFacingErrorMessage.test.mjs`：均保持通过；新用例仅补齐 `handleDelete` catch 文案守卫（此前无断言覆盖该表达式）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 结算配置作用域修复：平台管理员对任意同 tenant 商户 GET/PUT 均 200，跨 tenant 仍 404；商户管理员本商户 200/跨商户 404；未解析非管理员 404 | `backend/handlers/billing.go`、`backend/handlers/billing_settlement_scope_3636_test.go` | `bash scripts/verify-3636.sh r1`（路由 `GET /api/admin/merchant/:id/settlement`、`PUT /api/admin/merchant/:id/settlement`） | 平台管理员 `tid=sharedTenant, oid=platformOrg, fn_roles=[namespace_admin]`；商户管理员 A；未解析 site_admin；同 tenant 三商户 + 跨 tenant 商户 | Go（真实 handler + 测试 DB） | 平台管理员对平台商户/A/B GET=200，对 B PUT=200 且配置锚 `tenant_id=orgB`，跨 tenant X GET=404；商户管理员 A 本商户=200、B=404；未解析 site_admin GET=404；空 tid 平台管理员=200；既有 #2260/#2261 用例同跑通过；`R1_GO_TEST_EXIT=0`、`R1_TESTS_RAN=1`、`R1_ADMIN_GET_TARGET=200`、`R1_ADMIN_PUT_TARGET=200`、`R1_ADMIN_GET_PLATFORM=200`、`R1_ADMIN_CROSS_TENANT=404`、`R1_MERCHANT_ADMIN_OWN=200`、`R1_MERCHANT_ADMIN_CROSS=404`、`R1_SITE_ADMIN_DENIED=404`、`R1_EMPTY_TID_ADMIN=200` | `bash scripts/verify-3636.sh r1` → `docs/evidence/3636/R1-settlement-scope.txt` |
| R2 删除网络失败的错误文案回落中文「删除商户失败」，不裸露 `Failed to fetch`，未删除时不出现结果未知 Alert；接线与既有守卫回归 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/merchantDeleteFailure-3636.test.mjs` | `bash scripts/verify-3636.sh r2`（Node 22 `node --test` 源码结构断言 + 纯函数运行时） | DELETE 传输层 `TypeError('Failed to fetch')` → 核对 `GET /api/merchants/:id` 返回 active（not_applied）+ ambiguous=true；ApiError 中文透传；旧表达式负例 | PC Node 22（static，Architect 豁免见 D4） | `handleDelete` catch 使用 `userFacingErrorMessage(error, '删除商户失败')` 且无 `error?.message` 裸透传；`createOperationNotice` 输出 `status=failed, text=删除商户失败`，无 ASCII 技术串、非 unknown Alert；`ApiError` 中文仍透传；`R2_NODE_TEST_EXIT=0`、`R2_SOURCE_GUARDED=1`、`R2_DELETE_FAILURE_TEXT_ZH=1`、`R2_NO_ASCII_LEAK=1`、`R2_UNKNOWN_ALERT_ABSENT=1`、`R2_NAIVE_BASELINE_RED=1`、`R2_APIERROR_PASSTHROUGH=1`、`R2_REGRESSION_2700_EXIT=0`、`R2_REGRESSION_3330_EXIT=0`、`R2_REGRESSION_2841_EXIT=0` | `bash scripts/verify-3636.sh r2` → `docs/evidence/3636/R2-delete-toast.txt` |
| R3 后端编译/编译冒烟与 PC 构建 + 定向 ESLint 回归 | `backend/handlers/billing.go`、`backend/handlers/billing_settlement_scope_3636_test.go`、`frontend-pc/src/pages/MerchantManagement.jsx`、`scripts/verify-3636.sh` | `bash scripts/verify-3636.sh r3` | fix commit 后干净工作树；Go 与 Node 22 依赖可用 | 后端 Go + PC 前端 | `go build ./...` exit 0；Go 全包编译冒烟 exit 0（`-run '^$'` compile-smoke，零用例显式豁免）；ESLint `no-undef=0` 且 exit 0；PC `vite build` exit 0；`R3_GO_BUILD_EXIT=0`、`R3_GO_COMPILE_SMOKE_EXIT=0`、`R3_ESLINT_NO_UNDEF=0`、`R3_ESLINT_EXIT=0`、`R3_PC_BUILD_EXIT=0` | `bash scripts/verify-3636.sh r3` → `docs/evidence/3636/R3-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go 定向测试（真实 handler + 测试 DB，经 go-test-guard 判真跑用例） |
| R2 | static | 源码结构断言 + 纯函数运行时模拟（backend 无关；`frontend-pc` 无组件测试运行器，Architect 豁免见 D4） |
| R3 | build | Go build/编译冒烟 + ESLint + PC vite build |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 测试 DB seed：shared tenant S + platformOrg P；商户 platform(S,P)、A(S,orgA)、B(S,orgB)、跨 tenant X(otherTenant,orgX)；actor 平台管理员(TenantID=S,OrgID=P,Role=OWNER,fn=[namespace_admin])、商户管理员A(TenantID=orgA,OrgID=orgA,Role=OWNER)、site_admin(TenantID=orgA,OrgID=siteOrg,Role=ADMIN)、空 tid 平台管理员(Role=NAMESPACE_ADMIN) | `bash scripts/verify-3636.sh r1`（真实 `GetSettlementConfig`/`UpsertSettlementConfig` handler + gin 路由 + TestActor context） | `docs/evidence/3636/R1-settlement-scope.txt`（文本：provenance + token + RESULT） | `R1_GO_TEST_EXIT=0` `R1_TESTS_RAN=1` `R1_ADMIN_GET_TARGET=200` `R1_ADMIN_PUT_TARGET=200` `R1_ADMIN_GET_PLATFORM=200` `R1_ADMIN_CROSS_TENANT=404` `R1_MERCHANT_ADMIN_OWN=200` `R1_MERCHANT_ADMIN_CROSS=404` `R1_SITE_ADMIN_DENIED=404` `R1_EMPTY_TID_ADMIN=200`；末行 `RESULT: PASS`；PUT B 后 `merchant_settlement_configs.tenant_id=orgB` | 平台管理员仍走 `resolveOperatorMerchantConfig`（基线）→ `R1_ADMIN_GET_TARGET=404`；商户管理员跨商户放行 → `R1_MERCHANT_ADMIN_CROSS=200`；未解析 site_admin 放行 → `R1_SITE_ADMIN_DENIED=200`；跨 tenant 放行 → `R1_ADMIN_CROSS_TENANT=200`；零用例/全 skip → `R1_TESTS_RAN=0` 或非 0 exit |
| R2 | 真实 `MerchantManagement.jsx` 源码 + 纯函数 `userFacingErrorMessage`/`createOperationNotice`；TypeError('Failed to fetch') + state=not_applied + ambiguous=true；ApiError('权限不足')；applied 分支 | `bash scripts/verify-3636.sh r2`（Node 22 `node --test`） | `docs/evidence/3636/R2-delete-toast.txt`（文本） | `R2_NODE_TEST_EXIT=0` `R2_SOURCE_GUARDED=1` `R2_DELETE_FAILURE_TEXT_ZH=1` `R2_NO_ASCII_LEAK=1` `R2_UNKNOWN_ALERT_ABSENT=1` `R2_NAIVE_BASELINE_RED=1` `R2_APIERROR_PASSTHROUGH=1` `R2_REGRESSION_2700_EXIT=0` `R2_REGRESSION_3330_EXIT=0` `R2_REGRESSION_2841_EXIT=0`；末行 `RESULT: PASS` | 保留 `error?.message` 裸透传旧表达式 → `R2_SOURCE_GUARDED=0`、`R2_DELETE_FAILURE_TEXT_ZH=0`、`R2_NO_ASCII_LEAK=0`；not_applied+ambiguous 输出 unknown → `R2_UNKNOWN_ALERT_ABSENT=0`；负例朴素实现无法区分 → `R2_NAIVE_BASELINE_RED=0`；任一既有守卫失败 → 对应 `R2_REGRESSION_*_EXIT` 非 0 |
| R3 | fix commit 后干净工作树；Go 模块与 `frontend-pc/node_modules` 可用；Node 22 | `bash scripts/verify-3636.sh r3` | `docs/evidence/3636/R3-regression-build.txt` | `R3_GO_BUILD_EXIT=0` `R3_GO_COMPILE_SMOKE_EXIT=0` `R3_ESLINT_NO_UNDEF=0` `R3_ESLINT_EXIT=0` `R3_PC_BUILD_EXIT=0`；末行 `RESULT: PASS` | Go 编译错误 → `R3_GO_BUILD_EXIT` 非 0；包编译失败 → `R3_GO_COMPILE_SMOKE_EXIT` 非 0；新增未定义变量 → `R3_ESLINT_NO_UNDEF>0`；ESLint/PC build 失败 → 对应 `*_EXIT` 非 0 |

### Assertions

- **provenance**：三份合同产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3636`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3636 --dir docs/evidence/3636` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **用户面语义**：前端失败文案逐字「删除商户失败」，不得出现 `Failed to fetch`/`NetworkError`/`Load failed`；not_applied 时 `createOperationNotice().status=failed`（非 unknown）；平台管理员请求任意同 tenant 商户结算配置返回 HTTP 200/code 20000。
- **红绿实证**：`docs/evidence/3636/R1-red-defect.txt` 必须随 fix commit 提交，包含基线 r1 失败输出（`R1_ADMIN_GET_TARGET=404` 等）与基线 r2 失败输出（`R2_SOURCE_GUARDED=0` 等）；只有绿产物不得 ready。
- **既有断言保持**：#2260/#2261/#3330/#2700/#2841 全部回归通过；`resp.code !== 20000` 同页仍恰 2 处；`billing.go` 中 `"merchant not found"` 计数仍为 3（不改 ascii-message baseline）。
- **目标端范围**：只改后端 `billing.go` 与 PC `MerchantManagement.jsx`；不改 `frontend-mobile`/weapp（无 weapp 原生 HTML 探针行），不改 API 路由/响应结构/DB。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3636.sh r1` | `docs/evidence/3636/R1-settlement-scope.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_GO_TEST_EXIT=0` `R1_TESTS_RAN=1` `R1_ADMIN_GET_TARGET=200` `R1_ADMIN_PUT_TARGET=200` `R1_ADMIN_GET_PLATFORM=200` `R1_ADMIN_CROSS_TENANT=404` `R1_MERCHANT_ADMIN_OWN=200` `R1_MERCHANT_ADMIN_CROSS=404` `R1_SITE_ADMIN_DENIED=404` `R1_EMPTY_TID_ADMIN=200` | 10 个 token 取上述值 | 平台管理员仍被解析为单一商户（基线）→ `R1_ADMIN_GET_TARGET=404`；商户管理员跨商户放行 → `R1_MERCHANT_ADMIN_CROSS=200`；未解析 site_admin 放行 → `R1_SITE_ADMIN_DENIED=200`；跨 tenant 放行 → `R1_ADMIN_CROSS_TENANT=200`；零用例/全 skip → `R1_TESTS_RAN=0`；测试失败 → `R1_GO_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3636.sh r2` | `docs/evidence/3636/R2-delete-toast.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_NODE_TEST_EXIT=0` `R2_SOURCE_GUARDED=1` `R2_DELETE_FAILURE_TEXT_ZH=1` `R2_NO_ASCII_LEAK=1` `R2_UNKNOWN_ALERT_ABSENT=1` `R2_NAIVE_BASELINE_RED=1` `R2_APIERROR_PASSTHROUGH=1` `R2_REGRESSION_2700_EXIT=0` `R2_REGRESSION_3330_EXIT=0` `R2_REGRESSION_2841_EXIT=0` | 10 个 token 取上述值 | 保留 `error?.message` 裸透传旧表达式 → `R2_SOURCE_GUARDED=0`、`R2_DELETE_FAILURE_TEXT_ZH=0`、`R2_NO_ASCII_LEAK=0`；not_applied 输出 unknown → `R2_UNKNOWN_ALERT_ABSENT=0`；负例朴素实现未被区分 → `R2_NAIVE_BASELINE_RED=0`；既有守卫失败 → `R2_REGRESSION_*` 非 0 | dev |
| R3 | `bash scripts/verify-3636.sh r3` | `docs/evidence/3636/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_GO_BUILD_EXIT=0` `R3_GO_COMPILE_SMOKE_EXIT=0` `R3_ESLINT_NO_UNDEF=0` `R3_ESLINT_EXIT=0` `R3_PC_BUILD_EXIT=0` | 5 个 token 取上述值 | Go 编译失败 → `R3_GO_BUILD_EXIT` 非 0；包编译失败 → `R3_GO_COMPILE_SMOKE_EXIT` 非 0；未定义变量 → `R3_ESLINT_NO_UNDEF>0`；ESLint/PC build 失败 → 对应 `*_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3636/R1-settlement-scope.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3636/R2-delete-toast.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3636/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3636/pre-ready-3636.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| 维度 | 内容 |
|---|---|
| symptom | ① 预生产 PC 平台管理员打开任意商户「分账配置」：`GET /api/admin/merchant/:id/settlement` 均 404 `merchant not found`；② 删除请求网络失败且服务端未删时 toast 裸露英文 `Failed to fetch`，未显示既有中文「删除商户失败」 |
| trigger | ① admin@tuneloop.com（namespace_admin，JWT oid/tid=平台 org 3cfa99da…）访问非平台商户；② 浏览器拦截/断连 `DELETE /api/merchants/:id` 使 fetch reject 为 `TypeError('Failed to fetch')` |
| root cause | ① `settlementConfigAllowed` 仅按 `resolveOperatorMerchantConfig` 判定：平台管理员 oid 命中 `merchants.org_id=3cfa99da…` 平台商户行 → 被当成该单一商户，其他商户均 404；② `handleDelete` catch 表达式把 `error?.message` 直接作为兜底将浏览器 TypeError 的 ASCII 技术串当 toast 文案，绕过唯一出口 `userFacingErrorMessage` |
| test blind spot | ① #2261 平台管理员用例用空 tenant/org，未覆盖生产真实非空 tid/oid + `merchants.org_id` 命中平台 org；② `scan-catch-guard-2609.sh` 只扫含 `message.error(` 的行，而 `error?.message` 经 `failureText` 变量传入 `reportDeleteFailure`；`catchGuardWiring-2700` 只检查 `handleSubmit` 不检查 `handleDelete` |
| same-class paths | 检查并记录：`handleDelete` 是 `MerchantManagement.jsx` 唯一 `error?.message` 裸透传；`saveSettlement`/`handleSubmit` 已走 `userFacingErrorMessage`；`resolveOperatorMerchantConfig` 的其他调用方（`merchant_rebate`/`webhook_config`/`site`/`technician_profile` 等）按自身业务各有商户归属，本单只改结算配置作用域不扩散；未切换其他文件。 |
| fix layer | 后端：`billing.go` 的 `settlementConfigAllowed`（handler 作用域层）前置平台管理员判定 + 收紧未解析兜底；前端：`MerchantManagement.jsx` 的 `handleDelete` catch 改走共享错误文案出口 `userFacingErrorMessage`。不改文档（现有 api.md §1.3 / ui.md §3737 已是正确口径）。 |
| red-green | 后端：基线在平台管理员（fn namespace_admin, oid=platformOrg）+ 同 tenant 商户 fixture 下 `R1_ADMIN_GET_TARGET=404` 且 site_admin 越权=200 → 修后 200/404 断言全绿；前端：基线源码 `error?.message` 表达式被新守卫判红（`R2_SOURCE_GUARDED=0`、`R2_DELETE_FAILURE_TEXT_ZH=0`），修后全绿；红样存 `docs/evidence/3636/R1-red-defect.txt`。 |
| prevention | 新增 `billing_settlement_scope_3636_test.go` 固化生产拓扑（非空 tid/oid + org_id 命中平台商户 + 共享 tenant）与三类身份矩阵；新增 `merchantDeleteFailure-3636.test.mjs` 以函数块切片 + 纯函数运行时补齐 catch 文案守卫与朴素实现负例；既有 #2260/#2261/#3330/#2700/#2841 断言保持不翻转。 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 路由真值 | `backend/main.go:486,477,929-930` | 源码阅读确认：`DELETE /api/merchants/:id`、`GET /api/merchants/:id`、`GET /api/admin/merchant/:id/settlement`、`PUT /api/admin/merchant/:id/settlement` 均已注册；计划引用的端点均带完整 `/api` 前缀 |
| 结算作用域链路 | `backend/handlers/billing.go:259-376`；`backend/handlers/merchant_config_anchor_2251.go:25-26`；`backend/handlers/merchant_scope_2247.go:22-37` | 源码阅读：确认 404 来自 `settlementConfigAllowed` 的 `resolveOperatorMerchantConfig` 判定，且平台管理员在 `GetBusinessRole` 为 `system_admin` |
| 预生产数据拓扑 | `docs/evidence/2734/plan.md:12-15`；`docs/evidence/2687/plan.md:74`；`docs/evidence/2687/R5-relation-role-inventory.txt:14`；`docs/evidence/2927/role-model-20261210.txt:22` | 只读证据核对：共享 tenant `3cfa99da…` + `merchants.org_id` 含 `3cfa99da…`；admin 为 namespace_admin；据此构造 R1 红样 fixture |
| 既有作用域测试 | `backend/handlers/merchant_settlement_scope_2261_test.go:76-94`；`backend/handlers/write_attribution_2260_test.go:129-162` | 逐行核对：平台管理员空 tid/org 200、商户管理员跨商户 404、平台管理员跨 tenant 404 必须保持 |
| 前端错误文案链路 | `frontend-pc/src/pages/MerchantManagement.jsx:225-285,310-390`；`frontend-pc/src/services/apiError.js:61-71`；`frontend-pc/src/utils/operationOutcome.js:1-180` | 源码阅读：确认 catch 是唯一裸透传点；核对 `userFacingErrorMessage` / `createOperationNotice` 语义与既有的中文 fallback |
| 核心文档口径 | `docs/spec/api/api.md:65`；`docs/spec/ui/ui.md:3737-3740` | 只读核对：断网必须走 `userFacingErrorMessage`（禁止内联 `err?.message` 裸透传）；删除未生效时 30s toast 文案不变即「删除商户失败」；**现有文档已是正确口径，本单修实现偏差，无需 `## Core Update` 修改文档** |
| 既有前端守卫 | `frontend-pc/tests/operationOutcomeWiring-3330.test.mjs`、`catchGuardWiring-2700.test.mjs`、`merchantCreateSuccess-2841.test.mjs`、`userFacingErrorMessage.test.mjs` | 阅读确认本单不翻转任何断言；新用例与旧守卫兼容 |
| 端点校验 | `scripts/api-endpoint-check.sh` | 计划引用的 4 个 `METHOD /api/...` 均见 `backend/main.go`；`/work` 前可复跑 `bash scripts/api-endpoint-check.sh --check`（由 plan-lint 自动执行） |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/go-test-guard.sh`、`scripts/verify-3330.sh` | 复用 provenance / token / finish 对账与 go-test-guard 真跑判据；产物只写 `docs/evidence/3636/`，不以 `tmp/` 为证据 |

**差异核对与损坏输入拒绝**

- 开工先 `git fetch origin --prune`；确认 `backend/handlers/billing.go` 与 `frontend-pc/src/pages/MerchantManagement.jsx` 相对 `origin/develop` 无他人同改；若修复已落地则按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。
- 空/异常输入：merchant id 空 → handler 既有 400/40002 不变；商户不存在 → 既有 404 `merchant not found`；平台管理员 `tid` 为空仅保留既有合成契约用例兼容（生产 `authRequired` 会 40104）；网络 `TypeError`/非对象抛出值一律回落中文 fallback；`ApiError` 中文 message 仍透传；不把 `unknown` 状态误判为失败。
- 工具预检：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3636/plan.md --checklist` 抄 token；`bash -n scripts/verify-3636.sh`、`node --check frontend-pc/tests/merchantDeleteFailure-3636.test.mjs`；Go 测试需测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`），缺库不得 SKIP 冒充通过（走 heavy 环境变量），Node 22 缺失 exit 2；重命令逐条经 `heavy-run.sh --scope host`，不包整批。
- **静态扫描盲区与内联步骤**：
  - `frontend-diag`（选中）：无浏览器 JS runtime error 报告；属错误文案静态缺陷，直接按唯一出口修复，不新增诊断日志。
  - `enum-validation`（选中）：不新增业务枚举字符串；只复用既有 `businessRole` 常量、既有 HTTP code `40400` 与既有中文 fallback「删除商户失败」。
  - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：`userFacingErrorMessage` 不吞错，仅替换用户可见文案；`reportDeleteFailure` 仍 `console.error` 留痕并核对）。
  - `SKIP:CHECK_NOT_SELECTED api-path-check`（内联：无新增/修改 API 调用路径与参数；前端既有 `DELETE /api/merchants/:id`、`GET /api/merchants/:id`、`GET /api/admin/merchant/:id/settlement`、`PUT /api/admin/merchant/:id/settlement` 调用不变）。
  - `SKIP:CHECK_NOT_SELECTED contract-check`（内联：无模型/API 响应结构变更；仅路由作用域判定与前端错误文案）。
  - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：PC 端无原生 HTML/weapp 控件变更；仅修改 `handleDelete` catch 文案表达式，交互流程与按钮不变）。
  - `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：无 `frontend-mobile` 改动；PC 文案属错误处理纯函数 + 源码接线，R2 以静态结构 + 纯函数运行时断言取证，Architect 豁免见 D4）。
  - `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：角色=平台管理员/商户管理员；入口=PC `/merchants` 详情「分账配置」；状态=删除失败且核对确认未删、分账读取；控件=R1/R2 覆盖的既有路由与既有 `handleDelete`/`reportDeleteFailure` 行为；Verdict：REACHABLE）。
  - `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档已声明期望行为且与任务一致，无冲突，不需要 `## Core Update` 章节）。
  - `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/SQL/migration 改动）。
  - `SKIP:CHECK_NOT_SELECTED reachability`（内联：R1 通过真实 handler 路由覆盖新分支；R2 通过真实页面源码切片覆盖 catch 分支，红样证明修前不可达/错误路径）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 平台管理员范围 = 先于 `resolveOperatorMerchantConfig` 短路，按平台管理员自身 `tid` 允许同 tenant 商户（`merchant.TenantID == tid` 或 `merchant.OrgID == tid`），`tid==""` 兼容既有合成用例；跨 tenant 仍 404 | Architect（本单） | Issue #3636 期望 1（平台管理员可读写任意商户）+ 既有 #2260 跨 tenant 404 保持；语义权威为 `target_semantics`（Issue 验收口径优先于错误的单商户解析历史行为） | 若要求平台管理员跨 tenant 也放行 → 会翻转既有 #2260 断言且扩大数据面，需回 Architect 另开决策与报告 |
| D2 商户管理员仍只允许自身 `merchant.OrgID`；未解析非平台身份一律 404（移除旧的「无法解析不限制」兜底） | Architect（本单） | Issue #3636 期望 1 明示平台管理员/应具备商户管理权限的角色；未解析 `site_admin` 越权面必须关闭，且既有 #2261 商户管理员/平台管理员用例保持通过 | 若发现既有合法角色依赖未解析兜底 → 走 `root_cause: plan_gap` 回 Architect 调整矩阵，不自行放行 |
| D3 删除失败文案改用共享 `userFacingErrorMessage(error, '删除商户失败')`，保留 `conflictText` 分支与 `reportDeleteFailure`/`createOperationNotice` 三态逻辑 | Architect（本单） | Issue #3636 期望 2 + `docs/spec/api/api.md:65` 唯一出口 + `docs/spec/ui/ui.md:3737` 既有文案不变；网络失败 -> 中文兜底、未删除不出现结果未知 Alert | 若要求自定义其他中文文案 → 需 Owner 明确并同步改 R2 断言与文档，回 Architect |
| D4 R2 证据 = `static`（源码结构断言 + 纯函数运行时模拟），Architect 豁免（UI static exemption）：`frontend-pc` 无组件测试运行器（package.json 无 vitest/jsdom/@testing-library），沿用 #3330 D6/#3319 先例 | Architect（本单） | R2 改动仅 catch 文案表达式（无控件/布局/路由/文案表格变化），且以真实源码切片 + 真实 `userFacingErrorMessage`/`createOperationNotice` 运行时负例双重约束；真实浏览器复验归 #3333 Ops-Followup | 若审计要求真实 DOM 渲染证据 → 另立测试基础设施 Issue，不在本单夹带 |
| D5 不修改核心文档（`docs/spec/api/api.md` / `docs/spec/ui/ui.md`）：现有文档已规定网络错误唯一出口与删除失败文案，本单只修实现；无 `## Core Update` 需求 | Architect（本单） | 只读核对两条文档条款（§1.3 行 65、§UI 行 3737）；任务与文档无冲突 | 若实施中发现需补文档口径 → 按新 Issue 处理，不静默扩面 |
| D6 全量 gate 归属 | Architect（本单） | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 Go 测试/编译冒烟、Node 测试、ESLint、PC build | 若 #2450 关闭 → 重新确认看板后再 accept |
| D7 未知标签/选择器说明 | Architect（本单） | selector 仅返回 5 模块（baseline 3 + frontend-diag + enum-validation），无 `WARN:CHECK_UNKNOWN_TAG`；被 cap 丢弃的模块按 `## Input Truth & Tool Preflight` 内联最小步骤执行 | 不阻塞；后续新增标签按 selector 重选模块 |

## Out of Scope

- 不修改任何核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/spec/permissions.md` 等）：现有条款已是正确口径，本单只修实现偏差。
- 不新增/修改 API 路由、响应结构、请求字段、数据库表/列/migration；不改 `GetSettlementConfig`/`UpsertSettlementConfig` 的读写锚、成功响应和结算保存成功判定。
- 不改 `reportDeleteFailure` / `reconcileDelete` / `createOperationNotice` / `userFacingErrorMessage` 的既有语义与 `createOutcome` 逻辑；不改前端删除/分账页其他文案与 UI 目录/按钮权限。
- 不改 `frontend-mobile/` / weapp 任何页面（PC 专属缺陷，无跨端同步要求）。
- 不扫描/修改 `resolveOperatorMerchantConfig` 其他调用方（`merchant_rebate`/`webhook_config`/`site`/`technician_profile` 等）的商户归属逻辑（本单只限结算配置作用域；如后续发现同形越权另立 Issue）。
- 不跑全量 `go test ./...`（除 P5 baseline）/全量前端套件；全量回归由 Gate-Board #2450 批次 gate 与 pre-ready P5 承担。
- 不含预生产部署、真实浏览器人工复验（#3333 Ops-Followup 另行处理）。

## Dependencies

none

## Replay Availability

- 本单证据全部仓库内可复跑：R1 为真实 Go handler + 测试 DB 的定向测试（fixture 内联于 `billing_settlement_scope_3636_test.go`，Postgres 测试库配置由 heavy 环境提供）；R2 为 Node 22 `node --test`（真实页面源码切片 + 真实纯函数运行时模拟，fixture 内联）；R3 为 Go build/编译冒烟 + ESLint + PC vite build；R1 红绿基线取证为回退两个源文件后的同一 R1/R2 测试失败输出。无 session / `.rpt` / `.dat` / 真机 / 外部服务依赖；产物均为文本（每文件 < 1 MiB），无需 Seafile。
- 复跑命令：`for r in r1 r2 r3; do bash scripts/verify-3636.sh $r; done`（首遍若产物未落盘，`verify_lib_finish` 对账 MISS，落盘后复跑通过）。

### 证据来源

- 仅使用本计划与仓库源码/文档（`backend/handlers/billing.go`、`frontend-pc/src/pages/MerchantManagement.jsx`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、既有测试与预生产只读证据），无 AI 审计报告/`.rpt`/`.dat` 引用。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑 R1 定向 Go 测试、R2 Node 测试、R3 编译冒烟/ESLint/PC build；全量套件由 Gate-Board #2450 波次承担。

### Workload

- Size: S
- Basis: 2 个产品源文件（`backend/handlers/billing.go`、`frontend-pc/src/pages/MerchantManagement.jsx`）+ 1 个 Go 测试 + 1 个 Node 测试 + 1 个证据 runner + 3 条合同行（1 后端定向测试 + 1 前端 static + 1 构建/回归）；无迁移/路由/文档变更
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/billing.go`
- `backend/handlers/billing_settlement_scope_3636_test.go`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/tests/merchantDeleteFailure-3636.test.mjs`
- `scripts/verify-3636.sh`

证据产物与簿记：

- `docs/evidence/3636/plan.md`
- `docs/evidence/3636/R1-settlement-scope.txt`
- `docs/evidence/3636/R1-red-defect.txt`
- `docs/evidence/3636/R2-delete-toast.txt`
- `docs/evidence/3636/R3-regression-build.txt`
- `docs/evidence/3636/evidence.json`
- `docs/evidence/3636/pre-ready-3636.json`

*Model: DeepSeek V4.1 Flash 1214*

