## Accepted Plan (Rev 4)

Issue: #3817 — [Feature][PC] 商户分账配置「个人 openid」不应要求手输，应改为扫码授权获取 openid
Checks-Index: v1
Tags: enhancement, code:go, code:js, code:cross-platform, doc, api-contract

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:go,code:js,code:cross-platform,doc,api-contract" --files "backend/main.go,backend/handlers/billing.go,backend/handlers/settlement_receiver_auth.go,backend/models/models.go,backend/models/settlement_receiver_auth.go,backend/database/db.go,backend/database/migrations/20261230002_settlement_receiver_auth.up.sql,backend/database/migrations/20261230002_settlement_receiver_auth.down.sql,backend/handlers/testfixtures/db.go,backend/handlers/main_test.go,frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/src/utils/settlementForm.js,frontend-mobile/src/app.config.ts,frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.tsx,frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.config.ts,frontend-mobile/src/pages-weapp/settlement-receiver-auth/SettlementReceiverAuth.jsx,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/permissions.md,docs/topics/wechat/wechat-pay-integration.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`（性质标签，非 checks 模块；登记于 Decision Lock D11，不静默忽略）。
> * `WARN:CHECK_UNKNOWN_TAG code:cross-platform`（本单新增 weapp-only 扫码页，按跨端约束内联核对；登记于 D11）。
> * `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-diag.md,db-migration-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`（未选模块不打开；本单内联最小覆盖：新端点契约/安全/幂等由 R1 真实 handler 用例承担；迁移/启动校验登记由 R2 静态核对 + R1 测试库表/列断言承担；PC 与小程序控件/状态由 R4 真实 DOM 与 R5 `render(`/`fireEvent` 组件测试承担；weapp 原生标签探针在 R7 承担；core-doc 同步见 `## Core Update` 与 R6）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `selector` / `api-endpoint-check.sh` / `plan-lint.sh`），未运行 `go` / `node` / `npm` / `eslint` / `vite build` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 与近期完成记录（包含 #3781/#3636/#3330 分账配置上下文），无与 #3817 冲突的既有结论。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`（分账配置端点新增个人接收方扫码授权契约与掩码返回口径）、`docs/spec/ui/ui.md`（PC 分账配置「个人微信（扫码授权）」表单交互与状态提示）、`docs/spec/permissions.md`（新端点沿用既有商户作用域与 token-only 公开端点边界）；详见 `## Core Update`。

## 0. 现状核对（只读，初版 baseline `origin/develop` @ `0e2e160b8`；Rev 2 补核 @ `bcec60e3f`；Rev 3 补核 @ `bd55b7e81`；Rev 4 补核 @ `48b61b944`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | PC「分账配置」Tab 接收方类型提供 `merchant` / `personal_openid`；`receiver_account` 为自由文本 `Input`，placeholder「商户号或个人 openid」，无扫码/授权/身份回显 | `frontend-pc/src/pages/MerchantManagement.jsx:570-581` | 个人接收方要求管理员手输 openid，不可用且易错 |
| F2 | 后端 `PUT /api/admin/merchant/:id/settlement` 直接接收 `receiver_type` + `receiver_account` 落库，无类型/授权校验；`GET` 直接返回模型（含原始 `receiver_account`） | `backend/handlers/billing.go:260-372` | 个人 openid 可按任意字符串写入，且响应未区分掩码/名称 |
| F3 | 分账配置模型只有 `receiver_type` / `receiver_account` / `profit_share_ratio` / `is_enabled` / `payment_timeout`；配置键 = 商户 `org_id` | `backend/models/models.go:290-300`；`backend/handlers/billing.go:282-288,330-338` | 无接收方名称、脱敏标识与授权会话承载 |
| F4 | 既有扫码授权范本：PC 生成小程序码（`wxacode.getunlimit`，scene 不超过 32 字符）+ 轮询 token，小程序页 `wx.login` → `GET /api/auth/wx-accounts?code=...` 取得 openid；但既有绑定确认把客户端回传 `wx_openid` 作为兼容字段（仅靠 exchange_token 权威） | `backend/handlers/wechat_bind.go:67-135`；`frontend-mobile/src/pages-weapp/bind/Bind.jsx:45-85`；`backend/services/wechat.go:104-149`；`backend/services/iam.go:600-623` | 可复用小程序码/`wx.login`/IAM 兑换链路，但本单必须由服务端直接兑换 `wx.login` code，禁止信任前端回传 openid |
| F5 | 分账配置保存/启用语义已有测试锁定：比例 0–100 校验、`is_enabled=false` 保留配置行；作用域/归属有 3 组既有测试；失败核对 #3330 依赖 `receiver_type`/`receiver_account`/`profit_share_ratio`/`is_enabled` | `backend/handlers/billing_settlement_ratio_3781_test.go:24-140`；`backend/handlers/merchant_settlement_scope_2261_test.go:24-92`；`backend/handlers/billing_settlement_scope_3636_test.go:27-150`；`frontend-pc/src/utils/operationOutcome.js:61-95` | 新流程必须保持这些语义与既有测试通过；不手工填写 openid 不等于删除「商户号」类型或清空关闭配置 |
| F6 | 现有分账配置读写路由在 `authRequired` 组，使用 `settlementConfigAllowed`（平台管理员本租户全部商户 / 商户管理员本商户 / 跨租户 404）；公开扫码确认范本为 token 凭证或公开路由 | `backend/main.go:235-241,938-942`；`backend/handlers/billing.go:374-410` | 新管理端点复用同一作用域；新公开端点仅以高熵 token 为凭证且响应不得包含原始 openid |
| F7 | 小程序页注册与薄壳约定：`app.config.ts` 的 `weappPages` 登记页面；页面文件位于 `pages-weapp/<kebab>/`，原生页面标题在 `pages-weapp/<kebab>/index.config.ts`；跨端页面禁止原生 HTML 交互/媒体标签 | `frontend-mobile/src/app.config.ts:4-70`；`frontend-mobile/src/pages-weapp/bind/index.tsx`；`frontend-mobile/src/pages-weapp/bind/index.config.ts`；`AGENTS.md` 前端流程可达性审计 | 新扫码页仅 weapp 提供（PC 展示小程序码），按既有一致结构实现并做构建产物标签探针 |
| F8 | 公开微信授权链路：`WxAccounts(code)` 由服务端调用 IAM 的 wx-accounts 接口（路径 `/api/v1/auth/wx-accounts`，仅在 IAM 内部）用微信 code 换 openid（服务端持有 IAM 凭据；前端不接触 appsecret）；`GetWxAccessToken`/`GetWxacodeUnlimited` 使用服务端 `WX_APPID/WX_APPSECRET` | `backend/services/iam.go:600-623`；`backend/services/wechat.go:47-149` | 扫码确认由服务端兑换 openid，满足「授权码不可前端伪造」；二维码生成失败必须显式 500，不得伪造成功 |
| F9 | 迁移/启动校验现状：`modelsToValidate` 与 `defaultMigrationArtifacts` 必须登记新表/新列；测试模板从 `allTables` + 迁移链构建 | `backend/database/db.go:418-470,707-725`；`backend/handlers/testfixtures/db.go:60-101`；`backend/handlers/main_test.go:106-245` | 新增授权会话表与 `merchant_settlement_configs` 两列必须同步 up/down 迁移、模型清单、工件断言与测试夹具清单 |
| F10 | 基线 smoke 陈旧断言（Rev 2 补核）：`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59` 的 AccountSelect 条目仍断言标题「选择账户」，而 #3792（`79a559a55`）已把 `frontend-mobile/src/pages/AccountSelect.jsx:127,174` 的 H5 页头/页面标题改为「选择登录点」；该 fixture 未随 #3792 同步，导致全量 `npm run smoke` 1 failed / 982 passed | `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59`；`frontend-mobile/src/pages/AccountSelect.jsx:127,174`；`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` | 与本单无关的基线 fixture 漂移；按 Rev 2 纳入本单测试文件修正为「选择登录点」，以恢复 R5 全量 smoke 强门禁 |
| F11 | 迁移版本号冲突（Rev 3 补核）：`origin/develop` @ `bd55b7e81` 已有 #3824 的 `backend/database/migrations/20261230001_notification_audience_3824.{up,down}.sql`，与本计划原指定的 `20261230001_settlement_receiver_auth.{up,down}.sql` 同版本；`golang-migrate` 的 `source/iofs` 对同版本同方向文件返回 `duplicate migration file`，`RunMigrationsWithLogging`/`RunMigrations` 启动即失败 | `backend/database/migrations/20261230001_notification_audience_3824.up.sql`；`backend/database/migrations/20261230001_notification_audience_3824.down.sql` | 本单迁移改名为 `20261230002_settlement_receiver_auth.{up,down}.sql`，同步 `defaultMigrationArtifacts` 三条工件版本与 R2/verify 脚本引用 |
| F12 | AccountSelect 后退断言同样陈旧（Rev 4 补核）：`origin/develop` @ `48b61b944` 的 `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59` AccountSelect 条目仍为 `back: { type: 'route', stub: HOME_STUB }`（点击 `h5-page-back` 后期望落到 `/`），但 #3792（`79a559a55`）已使 `frontend-mobile/src/pages/AccountSelect.jsx:127` 使用 `useNavigate()` 直接 `onBack={() => navigate('/profile')}`（非 `navigation.safeBack`），点击后实际进入 `/profile` 且测试未注册 `/profile` 路由，导致 `waitFor(...).toContain('HOME_STUB_3765')` 失败（1 failed / 1018 passed） | `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59,70-130`；`frontend-mobile/src/pages/AccountSelect.jsx:9,23,127` | 按 Rev 4 把 AccountSelect 条目 back 同步为路由 stub `to: '/profile'`（`PROFILE_STUB_3765`），保留 `R5_SMOKE_EXIT=0` 强门禁与 `R5_STALE_3765_FIX=1`；不改业务代码 |

## Rev 2 修订（fixture_mismatch 处置，2026-12-30）

**触发**：work 升级 `root_cause: fixture_mismatch`：R5 要求全量 `npm run smoke` exit 0（`R5_SMOKE_EXIT=0`），但 `origin/develop` 基线中 `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59` 仍断言 AccountSelect 标题为「选择账户」，而 #3792（`79a559a55`）已把 `frontend-mobile/src/pages/AccountSelect.jsx:127,174` 标题改为「选择登录点」；全量 smoke 为 1 failed / 982 passed，失败全部来自该无关用例。

**Architect 裁定（采用方案 1）**：把该陈旧 fixture 的一行断言修正（`选择账户` → `选择登录点`）纳入本单测试文件与 R5 验证；不采用「豁免已知基线失败」的方案 2（保留全量 smoke 强门禁，避免掩盖其他回归）。该修正只同步 #3792 已生效的页面标题，不改变任何业务代码或测试意图。R5 新增 `R5_STALE_3765_FIX=1`（断言该 fixture 的 AccountSelect 期望标题已为 `选择登录点` 且不再含 `选择账户`），其余 R5 既有 12 个 token 与 R1–R4/R6/R7 不变。

## Rev 3 修订（plan_gap 处置：迁移版本号冲突，2026-12-30）

**触发**：work 升级 `root_cause: plan_gap`：合并最新 `origin/develop`（`bd55b7e81`，含 #3824）后，`backend/database/migrations/20261230001_notification_audience_3824.{up,down}.sql` 与本计划原指定的 `20261230001_settlement_receiver_auth.{up,down}.sql` 使用同一版本号 `20261230001`；`golang-migrate` 的 `source/iofs`（`Init` → `source.Migrations.Append`）对同版本同方向文件返回 `duplicate migration file`，`RunMigrationsWithLogging`/`RunMigrations` 启动失败。

**Architect 裁定（Rev 3）**：本单迁移改名为 `20261230002_settlement_receiver_auth.{up,down}.sql`，并同步全部计划内引用：

- Header Selector `--files`：两条迁移路径改为 `20261230002_settlement_receiver_auth.{up,down}.sql`；
- D1：迁移文件名与 `defaultMigrationArtifacts` 三条本单工件断言版本 `20261230001` → `20261230002`；
- 现状核对 F11 与依赖/新增表行：迁移版本 `20261230001` → `20261230002`；
- R2 矩阵行/G0/Assertions：迁移路径与工件版本改为 `20261230002`；
- `### Files`：两条迁移路径改为 `20261230002_settlement_receiver_auth.{up,down}.sql`；
- 实现侧 `scripts/verify-3817.sh` 的 `r2` 子命令同步改为检查新迁移路径与 `grep '{20261230002, ...'` 工件断言（其余 R1–R7 token 与合同不变）；
- 新增 Decision Lock D14 记录本次改版。

其余 R1–R7 token、Evidence Contract、Out of Scope、既有断言翻转清单与 Workload 不变。

## Rev 4 修订（fixture_mismatch 处置：AccountSelect 后退断言陈旧，2026-12-30）

**触发**：work 升级 `root_cause: fixture_mismatch`：按 Rev 2 修正 AccountSelect 标题为「选择登录点」后，同用例的后退断言仍失败——fixture 期望点击 `h5-page-back` 后路由到 `/` 并显示 `HOME_STUB_3765`（`h5-page-header-pages-3765.test.jsx:127`），但 #3792 已生效的 `frontend-mobile/src/pages/AccountSelect.jsx:127` 实际 `onBack={() => navigate('/profile')}`；全量 `npm run smoke` 1 failed / 1018 passed，剩余失败仅来自该无关既有用例；本单 R1/R2/R3/R4/R5-page/R6/R7 证据均已通过。

**Architect 裁定（Rev 4，沿用方案 1 语义，修正 fixture 形态）**：把 AccountSelect 条目的后退断言同步到 #3792 当前行为并留在本单测试文件内，不拆 Issue、不做已知基线失败豁免，保持 `R5_SMOKE_EXIT=0` 强门禁。注意 #3792 的 `AccountSelect.jsx:127` 用的是 `useNavigate()` 直接 `navigate('/profile')`，**不是** `navigation.safeBack`，因此升级中建议的 `back: { type: 'safeBack', fallback: '/profile' }` 会断言 `safeBackSpy` 未被调用而再次失败；Rev 4 采用路由 stub 断言：

- `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（仅此测试文件，不改业务代码）：
  1. 新增 `const PROFILE_STUB = <div>PROFILE_STUB_3765</div>`（与既有 `HOME_STUB` 并列）；
  2. AccountSelect 条目（约 :59）改为 `{ name: 'AccountSelect', Component: AccountSelect, entry: '/account-select', path: '/account-select', title: '选择登录点', category: 'missing-title', back: { type: 'route', to: '/profile', stub: PROFILE_STUB, marker: 'PROFILE_STUB_3765' } }`；
  3. `withRouting` 的 `extraRoutes` 生成从 `[['/', page.back.stub]]` 改为 `[[page.back.to || '/', page.back.stub]]`（Success 保持默认 `/` + `HOME_STUB`；AccountSelect 注册 `/profile` + `PROFILE_STUB`）；
  4. `type === 'route'` 分支断言使用 `const marker = page.back.marker || 'HOME_STUB_3765'`：`expect(document.body.textContent).toContain(marker)` 与 `result.back = document.body.textContent.includes(marker)`；
  5. 其余页面条目、断言与覆盖范围不变（Success 仍验证回 `/`，AccountSelect 仍验证返回控件可见可点并到达其真实回退路由）。
- 实现侧 `scripts/verify-3817.sh` 的 `r5` 子命令更新 `R5_STALE_3765_FIX` 检查：AccountSelect 条目含标题 `选择登录点`、不含 `选择账户`，含 `to: '/profile'` 与 `PROFILE_STUB_3765`，且 AccountSelect 条目不再使用 `HOME_STUB`；`R5_SMOKE_EXIT=0` 保持全量 `npm run smoke` exit 0 强门禁；
- 其余 R5 既有 12 个 token 与 R1–R4/R6/R7 合同不变（仅 R5 证据需在修后重跑）；
- D13 保持有效（标题同步），新增 Decision Lock D15 记录 Rev 4 后退断言同步。

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 「个人 openid」接收方改为生成二维码由个人微信扫码授权/确认，不再手输 openid | PC 选择「个人微信（扫码授权）」后自动创建授权会话并展示小程序码（D3/D4）；小程序扫码页以 `wx.login` code 由服务端向 IAM 兑换 openid 后确认（D1/D2）；PC 表单移除个人 openid 文本输入并要求 `receiver_auth_id` 或既有已授权配置（D3/R4） |
| 扫码成功后回填/展示接收方身份（名称、脱敏账号/标识） | 授权会话保存 `receiver_name` 与服务端生成的 `receiver_account_masked`（规则唯一实现）；PC 授权成功态展示名称 + 掩码，`GET`/`PUT` 响应不回传原始 openid（D1/D2/R1/R4） |
| 失败/过期/取消有明确中文提示与重试二维码 | 会话状态机 `pending → authorized | cancelled | expired`；创建/轮询返回明确中文错误/状态；小程序页提供确认与取消；PC 在 expired/cancelled/查询失败时展示固定中文提示与「刷新二维码」重试（D1/D3/R1/R4/R5） |
| 保留「商户号」接收方类型并保持现有分账配置保存/启用语义不变 | `receiver_type=merchant`（及历史非 personal 类型）继续接收并保存 `receiver_account`；个人类型支持 `keep_existing_receiver=true` 保留已保存接收方仅修改比例/开关；比例 0–100、`is_enabled=false` 保留配置行不变（D2/R1/R3/R4） |
| 同步 API 契约/权限/安全（授权码不可前端伪造、回调幂等）与文档 | 新端点写入 `docs/spec/api/api.md`，UI/权限/微信支付文档同步（D5/R6）；确认接口忽略请求体 openid、服务端兑换 code、同 openid 重复确认幂等 200、不同 openid 409、跨商户授权凭证拒绝、过期/取消拒绝、二维码错误不落半成品会话（D1/D2/R1） |
| 验收建议：选择个人接收方 → 展示二维码 → 微信扫码确认 → 页面显示已授权接收方并可保存 | R4 真实 DOM 驱动 PC 表单；R5 `render(`/`fireEvent` 驱动小程序页；R1 覆盖确认→保存全链路（含响应掩码/无原始 openid） |
| 验收建议：二维码过期/拒绝/回调失败有可恢复提示；不再出现手输 openid 输入框（或只读/自动回填） | R4 断言个人类型下无可编辑 openid 输入框，expired/cancelled/poll 失败均显示中文提示与「刷新二维码」按钮并重新创建会话；R5 断言小程序过期/取消/失败中文态 |
| 验收建议：后端接口/回调与测试覆盖；H5/PC 前端不泄露密钥 | 服务端持有微信/ IAM 凭据；PC 仅拿到小程序码 base64 与状态，不接触 appsecret/token；R1 覆盖全部状态与安全负例；R4/R5/R7 覆盖前端与构建产物 |

## 变更设计（实现前锁定）

### D1 后端数据模型与迁移（`backend/models/settlement_receiver_auth.go`、`backend/models/models.go`、迁移、`backend/database/db.go`）

1. 新增模型 `SettlementReceiverAuth`（表 `settlement_receiver_auths`）：
   - `ID` uuid PK（`default:gen_random_uuid()`）
   - `TenantID` uuid not null（= 商户 `org_id`，与分账配置同锚点）
   - `MerchantID` uuid not null（发起会话的商户 ID，便于追溯/测试）
   - `Token` varchar(64) not null unique（前缀 `psr_` + 24 位 crypto/rand hex，总长 28 ≤ 32，scene 直接用该 token）
   - `Status` varchar(20) not null default `'pending'`（`pending|authorized|cancelled|expired`）
   - `ReceiverName` varchar(64) not null default `''`
   - `ReceiverOpenID` varchar(128) not null default `''`
   - `ReceiverAccountMasked` varchar(64) not null default `''`
   - `ExpiresAt` timestamptz not null
   - `AuthorizedAt` *timestamptz、`CancelledAt` *timestamptz
   - `CreatedBy` varchar(128) not null default `''`（发起管理员 IAM sub）
   - `CreatedAt` / `UpdatedAt`
   - 索引：`idx_sra_tenant_status (tenant_id, status)`；`token` 唯一索引。
   - `TableName() = "settlement_receiver_auths"`。
2. `MerchantSettlementConfig` 新增两列（`backend/models/models.go`）：
   - `ReceiverName string gorm:"type:varchar(64);not null;default:''" json:"receiver_name"`
   - `ReceiverAccountMasked string gorm:"type:varchar(64);not null;default:''" json:"receiver_account_masked"`
   - 现有列 `receiver_account` 保留（内部存储完整 openid 供后续消费）；API 响应按 D2 脱敏，不直接返回原始 openid。
3. 迁移 `20261230002_settlement_receiver_auth.up.sql` / `.down.sql`：
   - up：`CREATE TABLE IF NOT EXISTS settlement_receiver_auths (...)` + 两个索引 + `ALTER TABLE merchant_settlement_configs ADD COLUMN IF NOT EXISTS receiver_name varchar(64) NOT NULL DEFAULT '';` + 同法新增 `receiver_account_masked`；
   - down：`DROP INDEX IF EXISTS` + `DROP TABLE IF EXISTS settlement_receiver_auths` + 两列 `DROP COLUMN IF EXISTS`。
4. 启动校验登记（`backend/database/db.go`）：
   - `modelsToValidate` 增加 `&models.SettlementReceiverAuth{}`；
   - `defaultMigrationArtifacts` 增加 `{20261230002, "settlement_receiver_auths", "", "分账接收方扫码授权会话表"}`、`{20261230002, "merchant_settlement_configs", "receiver_name", "分账接收方名称列"}`、`{20261230002, "merchant_settlement_configs", "receiver_account_masked", "分账接收方脱敏标识列"}`。
5. 测试夹具登记：`backend/handlers/testfixtures/db.go` 与 `backend/handlers/main_test.go` 的模型清单加入 `&models.SettlementReceiverAuth{}`（模板重建后 R1 测试可直接使用表）。
6. 脱敏函数唯一实现（handler 包）：`maskSettlementOpenid(openid string) string`——长度 ≥10 保留前 4 + `****` + 后 4；长度 5–9 保留前 2 + `***` + 后 2；长度 ≤4 返回 `****`；空串返回 `''`。所有响应只使用掩码，不返回原始 openid；R1 断言掩码不含完整 openid。

### D2 后端 API 契约与状态机（`backend/handlers/settlement_receiver_auth.go`、`backend/handlers/billing.go`、`backend/main.go`）

**新增端点（本单实现后在 `backend/main.go` 注册；下表方法/路径分列以避免把未注册路由误当既有 registry 端点）**

| 操作（方法） | 路径（组前缀 `/api`，本单注册） | 认证/权限 | 行为 |
|---|---|---|---|
| 创建扫码授权会话（POST） | `/api/admin/merchant/:id/settlement/receiver-auth` | `authRequired` + 现有 `settlementConfigAllowed` | 为指定商户创建个人分账接收方扫码授权会话；先使同 `tenant_id` 现有 `pending` 会话置 `cancelled`（旧码失效）；生成 token 后调用 `services.GetWxAccessToken()` + `services.GetWxacodeUnlimited(accessToken, token, "pages-weapp/settlement-receiver-auth/index", services.GetWxEnvVersion())`（`check_path=false`）；成功后落库 `pending`、`expires_at = now+5m`；任一微信调用失败 → `500/50000`「生成授权二维码失败，请稍后重试」且不落库/清理半成品，日志只记诊断、不回传 secret |
| 轮询授权状态（GET） | `/api/admin/merchant/:id/settlement/receiver-auth/:auth_id` | 同上；要求会话 `tenant_id == merchant.OrgID`，否则 `404/40400` | 读取会话状态；`pending`/`authorized` 若 `now >= expires_at` 则落库 `expired` 并返回 `expired`；`authorized` 返回 `{status:"authorized", receiver_name, receiver_account_masked}`，绝不返回原始 openid 或 token |
| 小程序确认授权（POST） | `/api/public/settlement-receiver-auth/:token/confirm` | 公开（token 自身为凭证，高熵一次性会话；无 JWT） | 小程序确认：请求体 `{wx_code, receiver_name?}`；**不接受/忽略任何客户端 openid 字段**；服务端调用 `services.NewIAMService().WxAccounts(wxCode)` 兑换 openid；事务内行锁校验会话状态：pending 且未过期 → 写入 `receiver_openid`、`receiver_name`（空则回退 IAM `accounts[0].name/nickname`，仍空 → `400/40002`「请填写收款人姓名」；超 50 rune → `400/40002`「收款人姓名不能超过 50 个字符」）、`receiver_account_masked`、`status=authorized`、`authorized_at=now`、`expires_at=now+30m`，返回 `20000` + `{status:"authorized", receiver_name, receiver_account_masked}`；已 authorized 且同 openid → `20000` 幂等返回同一身份；已 authorized 但不同 openid → `409/40900`「该二维码已被使用，请重新生成」；expired/cancelled/无效 token → `400/40002` 固定中文（「授权二维码已过期，请重新生成」/「授权已取消，请重新生成二维码」/「授权二维码无效或已过期，请重新生成」）；IAM 兑换失败 → 日志记录详情，返回 `502/50200`「微信授权失败，请稍后重试」；响应均只含掩码 |
| 小程序取消授权（POST） | `/api/public/settlement-receiver-auth/:token/cancel` | 公开（token 自身为凭证） | 小程序取消：pending 且未过期 → 置 `cancelled` 返回 `20000` `{status:"cancelled"}`；已 cancelled → `20000` 幂等；已 authorized → `400/40002`「已完成授权，无法取消」；expired/无效 token → `400/40002` 固定中文 |

**既有端点变更（保持既有路由与权限不变）**

- `GET /api/admin/merchant/:id/settlement`（既有）：响应改为显式构建视图：
  - `receiver_type == "personal_openid"`：`receiver_account` 返回空串（不回传原始 openid），`receiver_name` 返回保存值（历史行为空时回退「微信用户」），`receiver_account_masked` 返回保存值（历史行为空时用 `maskSettlementOpenid(存库 receiver_account)` 现场推导；不写库）；其余字段原样返回；
  - 其他类型（`merchant` 及历史类型如 `bank`）：响应字段与现状一致（`receiver_account` 原样、`receiver_name`/`receiver_account_masked` 为空），确保 #3330/#3636/#2260 回归；
  - 无配置仍 `20000` + `data:null`。
- `PUT /api/admin/merchant/:id/settlement`（既有）：
  - 请求体新增 `receiver_auth_id`（string）与 `keep_existing_receiver`（bool）；`receiver_type`/`receiver_account`/`profit_share_ratio`/`is_enabled` 保持；
  - 比例有限数 0–100 校验与错误文案逐字不变（「分账比例必须在 0–100 之间」，`400/40002`，不落库）；
  - 非 `personal_openid` 类型（含 `merchant`/历史 `bank`）：沿用既有行为（保存 `receiver_type`、`receiver_account`，`receiver_name`/`receiver_account_masked` 置空），不新增拒绝面；
  - `personal_openid`：
    1. 请求带非空 `receiver_account` → `400/40002`「个人接收方账号须通过微信扫码授权获取，不支持手工填写」，不落库（禁止手工 openid 绕过）；
    2. 带 `receiver_auth_id`：按 id + `tenant_id == merchant.OrgID` 查询会话（无效/跨商户 → `400/40002`「授权凭证无效，请重新扫码」）；过期（pending/authorized 且 now≥expires_at）→ 置 expired 并 `400/40002`「授权已过期，请重新扫码」；pending → `400/40002`「请先完成微信扫码授权」；cancelled/expired → `400/40002`「授权已取消，请重新扫码」/「授权已过期，请重新扫码」；authorized 且有效 → 从会话取 `receiver_account=ReceiverOpenID`、`receiver_name`、`receiver_account_masked` 落库；
    3. 否则 `keep_existing_receiver=true` 且既有配置存在且既有 `receiver_type == "personal_openid"` 且既有 `receiver_account != ""` → 保留既有接收方三字段（缺失 mask 时按 D1 现场推导后保存），允许更新比例/启用开关（保存/启用语义不变）；不满足 → `400/40002`「个人接收方需先微信扫码授权」；
    4. 两者皆无 → `400/40002`「个人接收方需先微信扫码授权」，不落库；
  - 写库后响应同 GET 视图（personal 不返回原始 openid）；
  - 不改 `settlementConfigAllowed`、不改页面作用域；管理端所有新端点同样走 `settlementConfigAllowed`。

**幂等/并发**：confirm/cancel 在数据库事务内对会话行加 `SELECT ... FOR UPDATE` 行锁（GORM `clause.Locking`）后判状态再写；重复确认同一 openid 返回 20000，不同 openid 返回 409，重复取消返回 20000。二维码生成失败不留下 pending 会话；新会话创建会把同商户旧 pending 置 cancelled，旧码提交得到明确中文错误。

### D3 PC 分账配置表单（`frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/settlementForm.js`）

1. `frontend-pc/src/utils/settlementForm.js` 扩展（单一来源，纯函数可被 `node --test` 导入）：
   - 常量：`SETTLEMENT_RECEIVER_TYPE_MERCHANT = 'merchant'`、`SETTLEMENT_RECEIVER_TYPE_PERSONAL = 'personal_openid'`、`SETTLEMENT_RECEIVER_OPTION_LABELS`（`merchant`→「商户号」、`personal_openid`→「个人微信（扫码授权）」）、状态提示文案常量：
     - `SETTLEMENT_RECEIVER_AUTH_PENDING_HINT = '请使用微信扫一扫，在打开的小程序中确认授权'`
     - `SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE = '请先完成微信扫码授权'`
     - `SETTLEMENT_RECEIVER_AUTH_EXPIRED_MESSAGE = '二维码已过期，请点击「刷新二维码」重新获取'`
     - `SETTLEMENT_RECEIVER_AUTH_CANCELLED_MESSAGE = '授权已取消，请点击「刷新二维码」重新扫码'`
     - `SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE = '授权状态查询失败，请点击「刷新二维码」重试'`
     - `SETTLEMENT_RECEIVER_AUTH_CREATE_FAILED_MESSAGE = '生成授权二维码失败，请稍后重试'`
   - `settlementReceiverAuthStatusMessage(status)`：`pending|authorized|expired|cancelled|poll_failed|create_failed` 映射上述固定中文；未知状态回退 `SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE`。
   - `personalReceiverAuthError({ receiverType, receiverAuthId, keepExistingReceiver })`：非 personal 返回 null；personal 且（`receiverAuthId` 非空 或 `keepExistingReceiver === true`）返回 null；否则返回 `SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE`。
   - `buildSettlementPayload(values)`：只输出 `receiver_type`、`profit_share_ratio`、`is_enabled`；`merchant`/其他类型追加 `receiver_account = String(values.receiver_account || '').trim()`；`personal_openid` 绝不输出 `receiver_account`，有 `receiver_auth_id` 时输出 `receiver_auth_id`，否则在有 `keep_existing_receiver === true` 时输出 `keep_existing_receiver: true`。
2. `MerchantManagement.jsx` 分账表单：
   - `receiver_type` Select 选项文案改为「商户号」/「个人微信（扫码授权）」（值保持 `merchant` / `personal_openid`）。
   - `receiver_type === 'merchant'`（及历史其他值）：渲染 `receiver_account` 必填 Input，label「接收方账号」，placeholder「请输入商户号」；保存 payload 携带 `receiver_account`。
   - `receiver_type === 'personal_openid'`：**不渲染可编辑的 openid 输入框**；渲染授权面板：
     - 无既有已授权配置时，切换到该类型自动调用创建会话接口（`api.post('/admin/merchant/${id}/settlement/receiver-auth')`）并展示 `<img data-testid="settlement-receiver-qr" src={`data:image/png;base64,${...}`} />` + 提示文案 + 「刷新二维码」按钮（data-testid `settlement-receiver-auth-refresh`）；
     - 每 2 秒轮询状态接口（`api.get('/admin/merchant/${id}/settlement/receiver-auth/${authId}')`；组件卸载/切商户/切类型/成功/终态时清理 interval）；未授权态（pending）展示二维码与 `SETTLEMENT_RECEIVER_AUTH_PENDING_HINT`；
     - 终态/失败：`expired` 展示 `SETTLEMENT_RECEIVER_AUTH_EXPIRED_MESSAGE`；`cancelled` 展示 `SETTLEMENT_RECEIVER_AUTH_CANCELLED_MESSAGE`；创建/轮询失败展示对应固定中文（`settlement-receiver-auth-error`）；均保留「刷新二维码」按钮，点击重新 POST 创建新会话；
     - `authorized`：停止轮询，展示绿色「已授权」标签 + 收款人名称（`settlement-receiver-name`）+ 脱敏标识（`settlement-receiver-masked`，仅显示 `receiver_account_masked`，绝不渲染原始 openid）；表单隐藏字段记录 `receiver_auth_id = auth_id`；提供「重新扫码授权」按钮（点击清空 auth_id/keep_existing 并重新创建会话）；
     - 已保存个人配置回显（`openSettlement` GET 到 `receiver_type=personal_openid`）：设置 `receiver_type`/比例/开关，设置 `keep_existing_receiver=true`、`receiver_account=''`，展示已保存的 `receiver_name` + `receiver_account_masked`（不自动生成新二维码，不要求重扫；点击「重新扫码授权」才替换接收方）；若既有配置缺 mask 则展示后端回填的 `receiver_account_masked` / 「微信用户」；
     - 隐藏字段用 `Form.Item name="receiver_auth_id" hidden` 与 `name="keep_existing_receiver" hidden`（不渲染可见 openid 输入）；个人类型下自定义 validator 调 `personalReceiverAuthError` 在未授权且无既有接收方时阻止提交并展示 `SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE`（不发出 PUT）。
   - `saveSettlement`：`values = await settlementForm.validateFields()` 后 `payload = buildSettlementPayload(values)`，使用 `payload` 调用保存接口（`api.put('/admin/merchant/${id}/settlement', payload)`）与失败核对 `reportSettlementFailure({ values: payload, ... })`；成功/失败/结果未知核对（#3330）与成功判定 `resp.code !== 20000` 恰 2 处保持不变；`openSettlement` 按上述回显；不改 `operationOutcome.js` 与 `createOutcome.js`。

### D4 小程序扫码确认页（`frontend-mobile/src/app.config.ts` + `frontend-mobile/src/pages-weapp/settlement-receiver-auth/*`）

1. 注册：`frontend-mobile/src/app.config.ts` 的 `weappPages` 追加 `'pages-weapp/settlement-receiver-auth/index'`（仅 weapp；不添加 H5 页面路由，H5 无对应管理端分账配置入口）。
2. 页面文件：
   - `index.tsx` 薄壳：`import PageShell from '../../components/PageShell'; import SettlementReceiverAuth from './SettlementReceiverAuth'; export default function ...(){ return <PageShell><SettlementReceiverAuth /></PageShell> }`（不引入 `useIdentityGuard` 的登录/身份依赖；扫码人不要求已登录 tuneloop 账户）；
   - `index.config.ts`：`export default { navigationBarTitleText: "分账接收方授权" }`；
   - `SettlementReceiverAuth.jsx`：仅使用 Taro 组件（`View`/`Text`/`Button`/`Input`）与 `platform` 封装（`wxLogin`、`request`、`env`、`navigation`、`dialog`），禁止原生 HTML 交互/媒体标签；页面状态：
     - 读取 `Taro.getCurrentInstance().router?.params`：支持 `scene`（URL decode 后以 `psr_` 开头取 token）与直接 `token` 参数；缺失/非法前缀 → 展示「授权链接无效，请返回 PC 端重新生成二维码」；
     - 初始态：展示说明与「收款人姓名（用于对账展示）」`Input`（必填提示「请填写收款人姓名」）+「确认授权」按钮；
     - 点击确认：`wxLogin()` 取 code → `POST ${env.apiBaseUrl}/public/settlement-receiver-auth/${encodeURIComponent(token)}/confirm` with `{ wx_code: code, receiver_name }`（不发送 `wx_openid`）；成功 → 展示「授权成功」+ 收款人名称 + 脱敏标识（仅响应中的 `receiver_account_masked`），提示「请返回 PC 端保存分账配置」；失败按响应 message / 固定中文映射展示（过期「二维码已过期或已失效，请返回 PC 端重新生成二维码」、取消「授权已取消，请返回 PC 端重新生成二维码」、网络/上游失败「授权失败，请稍后重试」）并提供「返回」；
     - 「取消授权」按钮：调用 `POST ${env.apiBaseUrl}/public/settlement-receiver-auth/${encodeURIComponent(token)}/cancel`；成功展示「已取消授权，请返回 PC 端重新生成二维码」；失败展示明确中文；
     - 所有按钮/输入用内联 style 固定可见高度与 `margin: 0`（遵循 AGENTS weapp 按钮/样式约束），不新增 Tailwind 硬/软禁区类；不显示原始 openid。
3. 仅复用服务端二维码生成，无任何微信密钥/APP secret 下发至前端。

### D5 文档同步（Core Update，详见下节）

- `docs/spec/api/api.md`：在 §12.3.6 分账配置下补充个人接收方扫码授权流程、4 个新端点的请求/响应/错误码、`PUT` 新字段 `receiver_auth_id`/`keep_existing_receiver` 与手工 openid 拒绝规则、个人类型响应掩码/不返回原始 openid、公开 token 凭证与幂等语义；保留既有 `GET /api/admin/merchant/:id/settlement` / `PUT /api/admin/merchant/:id/settlement` 比例/启用口径。
- `docs/spec/ui/ui.md`：商户管理「分账配置表单」补充「个人微信（扫码授权）」控件/二维码/状态提示/重试/已授权回显/无手输 openid 输入框/保存载荷（不发送 receiver_account）。
- `docs/spec/permissions.md`：§5.3 或相邻权限表补充：新管理端授权端点沿用 `settlementConfigAllowed`（平台管理员/商户管理员本商户范围不变，不新增角色权限位）；公开确认/取消端点仅以高熵 token 为凭证、无 JWT、响应仅脱敏信息。
- `docs/topics/wechat/wechat-pay-integration.md`：补充「分账个人接收方扫码授权」链路（PC 小程序码 → 小程序 `wx.login` → IAM 兑换 openid → 服务端确认/幂等 → 配置保存），明确凭据只在服务端、前端不落地密钥。

### D6 测试/证据脚本与边界

- `backend/handlers/settlement_receiver_auth_3817_test.go`：真实 handler + gin 路由 + `testfixtures.SetupTestDB` + `testutil.TestActor`；用 `newWxAPIStub`（复用/扩展同包辅助）与 `iamStub`（`services.SetIAMInternalURLForTesting`）覆盖全部生命周期/安全负例/保存与掩码/既有商户类型/作用域；日志输出 R1_* token。
- `frontend-pc/tests/settlementForm-3817.test.mjs`：`node --test` 导入 `settlementForm.js` 验证常量/状态文案/payload（personal 不含 receiver_account、携带 receiver_auth_id / keep_existing；merchant 携带 receiver_account；无授权报错）+ 负例。
- `frontend-pc/tests/settlementWiring-3817.test.mjs`：源码结构断言页面接入二维码面板、无可见 openid Input、包含 data-testid/轮询/刷新/掩码展示/`buildSettlementPayload` 调用；含注入负例；回归运行 `operationOutcome-3330.test.mjs`、`operationOutcomeWiring-3330.test.mjs`、`settlementForm-3781.test.mjs`、`settlementWiring-3781.test.mjs`、`merchantDeleteFailure-3636.test.mjs`。
- `frontend-mobile/scripts/page-smoke/settlement-receiver-auth-3817.test.jsx`：Vitest jsdom + `render(`/`fireEvent`/`screen` mock 平台层/Taro router，覆盖 scene 解析、确认成功/过期/取消/失败、取消按钮、无原始 openid 展示、重试/返回可见；纳入 `npm run smoke`。
- `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（Rev 2 + Rev 4）：修正 AccountSelect 条目的陈旧期望标题（`选择账户` → `选择登录点`，对齐 #3792 已生效页面标题）与陈旧后退断言（`back` 改为路由 stub `to: '/profile'` + `PROFILE_STUB_3765`，`withRouting` 按 `page.back.to || '/'` 注册 stub 路由，route 分支断言用 `page.back.marker || 'HOME_STUB_3765'`），使基线全量 `npm run smoke` 通过；不改变该测试的其余页面/断言覆盖。
- `scripts/verify-3817-ui.mjs`：参考 `scripts/verify-3781-ui.mjs`，esbuild 打包真实 `MerchantManagement.jsx` + `settlementForm.js`，headless Chromium 真实 DOM 驱动 R4 场景并收集 JS 错误；Chromium/Node 缺失 exit 2 不降级。
- `scripts/verify-3817.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3817`，末行 `verify_lib_finish 3817 --dir docs/evidence/3817`；支持 `r1|r2|r3|r4|r5|r6|r7|all`；重命令（Go 测试/Chromium/ESLint/build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；Node 22/Go/Chromium 缺失 exit 2；不跑全量套件（R1 只跑 `-run` 定向用例 + 既有分账回归用例；全量由父/批次 gate 承担）。
- 证据产物只写入仓库可见 `docs/evidence/3817/`；`tmp/` 仅运行期缓存；固定 7 行 R1–R7 产物与 `evidence.json` / `pre-ready-3817.json`。

### D7 范围与排除

- 不实现真实微信支付分账执行（`profitsharing/receivers/add` / `profitsharing/orders` / 转账）——仓库当前只有直连商户支付配置且无服务商配置或分账消费方；本单只解决接收方身份授权与配置保存，实际分账执行另立 Issue。
- 不修改 `frontend-pc/src/utils/operationOutcome.js`、`createOutcome.js` 或 #3330/#3781 失败核对/成功判定语义；不翻转任何既有业务测试断言（唯一例外为 Rev 2/Rev 4 登记的 `h5-page-header-pages-3765.test.jsx:59,70-130` AccountSelect 条目的陈旧标题与后退 fixture，同步 #3792 已生效行为）。
- 不改 `wechat-bind` 既有绑定/合并流程；不复用 `users.wx_openid` 废弃缓存列；不修改 `docs/cases/h5-weapp-differences.md`（PC 管理端 + weapp 扫码页，无 H5 同功能入口，属 PC/移动端维度）。
- 不新增微信/ IAM 外部配置项，不改权限位与角色模板。

## Core Update

[Core Update Required] —— 同步四份文档，使 API/UI/权限/微信支付说明与实现一致。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §12.3.6 仅记录 `GET/PUT` 分账配置与 `receiver_type`/`receiver_account` 手输契约，无扫码授权端点/字段 | 新增个人接收方扫码授权小节：4 个新端点方法与路径、请求/响应字段、状态机、错误码（40002/40400/40900/50200/50000）、`receiver_auth_id`/`keep_existing_receiver`、个人类型 `receiver_account` 手输拒绝与响应掩码/不返回原始 openid、token-only 公开端点与幂等语义 | API 契约是前后端与安全审计唯一权威；否则实现/文档漂移 |
| `docs/spec/ui/ui.md` | 商户管理分账表单只有 `receiver_type` 下拉「个人 openid」与手输 `receiver_account` Input，无二维码/状态/重试说明 | 在「分账配置表单（#3781）」条目下补充个人微信扫码授权交互契约：选择「个人微信（扫码授权）」展示二维码、轮询 2s、pending/authorized/expired/cancelled/失败中文提示与「刷新二维码」、已授权展示名称+脱敏标识、无可见 openid 输入框、已保存个人配置回显与「重新扫码授权」、保存 payload 不含 `receiver_account` | UI 可观察行为必须有权威规格，避免手输 openid 回归 |
| `docs/spec/permissions.md` | §5.3 仅列 4 条商户管理员路由放行；未说明分账授权新端点与公开 token 端点 | 补充：管理端 `receiver-auth` 创建/轮询沿用既有 `settlementConfigAllowed`（平台管理员本租户/商户管理员本商户，跨租户 404，不新增权限位）；公开 confirm/cancel 无 JWT、仅高熵 token 凭证且响应仅脱敏身份；不改变现有角色模板 | 权限与公开面口径必须与路由一致 |
| `docs/topics/wechat/wechat-pay-integration.md` | 只描述支付/退款/支付分，无分账接收方扫码授权链路 | 增加「分账个人接收方扫码授权」小节：PC 生成小程序码、小程序 `wx.login`、服务端通过 IAM `wx-accounts` 兑换 openid、确认/取消/幂等/过期、配置保存与掩码；强调 appsecret/私钥只在服务端、前端不接触 | 微信集成文档需覆盖新增授权协议与安全边界 |

## 既有旧断言翻转清单（强制）

本计划除 Rev 2/Rev 4 登记的 1 个陈旧 smoke fixture 条目（AccountSelect 的标题与后退断言语义同步）外，**不翻转**任何既有业务测试断言：

- **翻转（Rev 2 + Rev 4 新增，唯一例外）**：`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59,70-130` AccountSelect 条目：
  - 期望标题 `选择账户` → `选择登录点`（Rev 2）；理由：#3792（`79a559a55`）已把 `frontend-mobile/src/pages/AccountSelect.jsx:127,174` 的 H5 页头/页面标题改为「选择登录点」，但未同步 #3765 的 page-smoke 断言，导致 `origin/develop` 基线全量 `npm run smoke` 1 failed / 982 passed；
  - 后退期望 `{ type: 'route', stub: HOME_STUB }`（回 `/`）→ `{ type: 'route', to: '/profile', stub: PROFILE_STUB, marker: 'PROFILE_STUB_3765' }`（回 `/profile`）（Rev 4）；理由：#3792 已把 `AccountSelect.jsx:127` 的 `onBack` 改为 `useNavigate()` 的 `navigate('/profile')`，点击后退实际进入 `/profile`；原 fixture 未注册 `/profile` 路由且断言 `HOME_STUB_3765`，导致全量 smoke 1 failed / 1018 passed。Rev 4 只改 fixture 的路由 stub 与断言文本（`withRouting` 按 `to || '/'` 注册 stub、route 分支用 `marker`），不改变任何页面行为或测试覆盖意图。
  - 该断言是陈旧 fixture 而非本单业务语义。验证：R5 的 `R5_STALE_3765_FIX=1` 断言标题与 `/profile` 后退 fixture 均已更新，且全量 smoke `R5_SMOKE_EXIT=0`。
- `backend/handlers/billing_settlement_ratio_3781_test.go`、`merchant_settlement_scope_2261_test.go`、`billing_settlement_scope_3636_test.go`、`write_attribution_2260_test.go`：全部保持通过（商户/历史类型与比例/开关/作用域语义不变；R1 回归运行）。
- `frontend-pc/tests/operationOutcome-3330.test.mjs`、`operationOutcomeWiring-3330.test.mjs`、`settlementForm-3781.test.mjs`、`settlementWiring-3781.test.mjs`、`merchantDeleteFailure-3636.test.mjs`：全部保持通过（#3330 失败核对与 #3781 表单语义不变；R3 回归运行）。

**生产行为变更登记（非测试断言，必须随单说明）**

| 行为 | 修改前 | 修改后 | 依据 |
|---|---|---|---|
| `personal_openid` 接收方保存 | 可手输任意 `receiver_account` 直接落库 | 必须带有效扫码授权 `receiver_auth_id`，或对既有 personal 配置带 `keep_existing_receiver=true`；带 `receiver_account` → 400/40002 拒绝且不落库 | Owner #3817 + 安全（授权码不可前端伪造） |
| `GET /api/admin/merchant/:id/settlement` 的个人接收方响应 | 返回原始 `receiver_account` | `receiver_account` 为空串（不返回原始 openid），返回 `receiver_name` 与 `receiver_account_masked` | 脱敏展示与最小暴露 |
| PC「个人 openid」接收方入口 | 下拉「个人 openid」+ 手输账号 Input | 下拉「个人微信（扫码授权）」+ 二维码授权面板 + 已授权名称/掩码展示，无可见 openid 输入框 | Owner #3817 |
| 新增公开确认/取消端点 | 无 | token-only 公开端点，服务端兑换 `wx_login` code 为 openid，幂等确认/取消 | 扫码授权链路 |
| 新增授权会话表与分账配置两列 | 无 | 迁移 `20261230002` 建立表/列并登记启动校验 | 持久化/幂等/审计 |

## Input Truth & Tool Preflight

- **Source of truth（代码为据）**：
  1. 分账配置读写与作用域 = `backend/handlers/billing.go:260-410`（`GetSettlementConfig` / `UpsertSettlementConfig` / `settlementConfigAllowed`），路由 `backend/main.go:938-942`；
  2. 配置模型 = `backend/models/models.go:290-300`；迁移现状 `backend/database/migrations/20260715002_add_merchant_settlement_configs.up.sql`；
  3. 小程序码与微信 token 服务 = `backend/services/wechat.go:33-149`；IAM `wx-accounts` 服务端兑换 = `backend/services/iam.go:600-623`；
  4. PC 分账表单与纯函数 = `frontend-pc/src/pages/MerchantManagement.jsx:290-380,555-594`、`frontend-pc/src/utils/settlementForm.js`；
  5. 小程序页面注册/薄壳/平台封装 = `frontend-mobile/src/app.config.ts:4-70`、`frontend-mobile/src/pages-weapp/bind/index.tsx`、`frontend-mobile/src/pages-weapp/bind/Bind.jsx`、`frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/src/platform/browser.js`；
  6. 启动校验/迁移登记 = `backend/database/db.go:418-470,707-725`；测试模板 = `backend/handlers/testfixtures/db.go:60-101`、`backend/handlers/main_test.go:106-245`；
  7. 证据 runner 范本 = `scripts/verify-3781.sh`、`scripts/verify-3781-ui.mjs`、`scripts/verify-lib.sh`。
- **差异/基线核对（只读命令，baseline `0e2e160b8`）**：
  - `rg -n "personal_openid|receiver_account|ReceiverAccount" backend frontend-pc/src --glob '*.go' --glob '*.jsx' --glob '*.js'`：个人 openid 仅有 PC 手输 Input 与后端直存，无授权表/掩码字段/扫码端点；
  - `bash scripts/api-endpoint-check.sh --extract`：既有 `GET /api/admin/merchant/:id/settlement`、`PUT /api/admin/merchant/:id/settlement` 在 registry；新增 4 条路由本单实现后登记，计划以「方法与路径分列表格」引用避免把未实现路由误判为既有端点；
  - `rg -n "wx.Openid|wx_openid|openid" frontend-mobile/src/pages-weapp/bind/Bind.jsx backend/handlers/wechat_bind.go`：既有绑定前端回传 openid 的兼容路径**不**复用；本单前端只回传 `wx_code`，openid 仅由服务端兑换；
  - `rg -n "merchant_settlement_configs|MerchantSettlementConfig" backend/database backend/handlers/testfixtures`：迁移/模型/夹具三处必须同步，R2 断言登记完整。
- **损坏输入拒绝规则**：
  1. 个人类型请求带 `receiver_account` 或未带 `receiver_auth_id`/`keep_existing_receiver` → 400/40002 且零写；伪造 `wx_openid`/`openid` 字段必须被忽略，落库 openid 只能来自服务端 IAM 兑换 → R1 判红；
  2. 授权会话不存在/跨商户/过期/取消/不同 openid 重放 → 4xx 固定中文且不改变既有配置；重复取消/同 openid 重复确认必须幂等 200 → R1；
  3. 微信 token/wxacode 失败 → 500/50000 且不落库/不返回假二维码；IAM 兑换失败 → 502/50200 且不回传上游原始串/密钥 → R1；
  4. PC 个人类型仍渲染可编辑 openid 输入框、PUT 仍发送 `receiver_account`、或直接展示原始 openid → R4 判红，实现应修正而非改断言；
  5. 小程序页出现原生 HTML 交互/媒体标签、缺中文过期/取消/失败提示、或展示原始 openid → R5/R7 判红；
  6. 迁移 up/down 不成对、模型/工件未登记、或表/列缺失 → R2/R1 判红；
  7. 基线 smoke fixture 未同步修正（AccountSelect 仍期望「选择账户」或后退仍期望 `/` + `HOME_STUB_3765`、未改为 `to: '/profile'` + `PROFILE_STUB_3765`）或修正后全量 smoke 未过 → R5 的 `R5_STALE_3765_FIX=0` / `R5_SMOKE_EXIT` 非 0 判红。
- **Contract A/B/C/D/S 核对**：
  - Contract C（前端提交 ≡ 后端入口）：PC `buildSettlementPayload` 输出字段 ≡ `UpsertSettlementConfig` 请求结构体 json tag（`receiver_type`/`receiver_account`/`receiver_auth_id`/`keep_existing_receiver`/`profit_share_ratio`/`is_enabled`）；小程序 confirm body `wx_code`/`receiver_name` ≡ `ConfirmSettlementReceiverAuth` 结构体（不接受 `wx_openid`/`openid`）。
  - Contract B（响应 ≡ 消费方）：管理端 GET/PUT/receiver-auth poll 响应字段 ≡ PC 页面读取（`receiver_type`/`receiver_name`/`receiver_account_masked`/`status`/`wxacode_base64`/`expires_at`/`auth_id`）；confirm 响应字段 ≡ 小程序页读取（`status`/`receiver_name`/`receiver_account_masked`）；公开确认不返回原始 openid。
  - Contract A（写 ≡ 读）：`SettlementReceiverAuth` 写字段 ≡ poll/confirm/PUT 读取；`merchant_settlement_configs.receiver_account` 存 openid（内部），`receiver_name`/`receiver_account_masked` 存展示值；全仓 `rg "receiver_account"` 确认仅 `billing.go`、PC 表单与 `operationOutcome.js` 读取，`operationOutcome.js` 对 personal 未提交 `receiver_account` 时不自比较。
  - Contract D（上游）：复用 IAM wx-accounts 接口（路径 `/api/v1/auth/wx-accounts?code=`；既有字段 `openid`/`accounts[].name|nickname`/`exchange_token`，不新增上游字段）与微信 `getwxacodeunlimit` 请求 `{scene, page, width, env_version, check_path:false}`；不调用未配置的微信支付服务商 API。
  - Contract S（结构兼容）：判别规则 = `receiver_type == "personal_openid"`；存量迁移性 = 新增表 + 两列默认空串；历史 personal 行不要求迁移，GET 现场推导掩码/名称回退「微信用户」，PUT 可用 `keep_existing_receiver=true` 保留（迁移不可逆点：down 删除两列/表，仅本单上线后回滚需接受授权会话与展示字段丢失，openid 主列仍在）；正向（旧行 → 新契约）可读、反向（新 → 旧）旧代码仍读 `receiver_account` 列不受新增列影响。
- **工具盲区与 preflight**：
  1. 计划文档中新增 4 条路由尚未存在于 `backend/main.go`，不写成 `METHOD /api/...` 形态（避免 plan-lint 端点校验误判）；既有端点按完整 `METHOD /api/...` 引用并通过 registry 核对；实现完成时在 `backend/main.go` 登记并在 `docs/spec/api/api.md` 落字；
  2. `frontend-mobile` 页面 smoke 使用 Vitest jsdom + Taro shim（不是真机，不能替代 weapp 真机扫码验收）；R5 组件测试覆盖交互与中文态，R7 `build:weapp` + wxml 原始 HTML 标签探针覆盖 weapp 可达性；真机扫码/生产环境回执属于部署/人工侧（Out of Scope，另立/验收阶段处理）；
  3. `go test`/Chromium/ESLint/`vite build`/`build:weapp` 均为重命令，`/work` 必须经 `heavy-run.sh --scope host` 单条持锁；本轮 `/analyze` 未执行；
  4. Node 22 缺失、Chromium 缺失、PG 测试库不可用均 exit 2 基础设施失败，不得降级 PASS；
  5. 证据产物首行 provenance（`dirty=false`）由 `verify_lib_provenance` 生成，末行 `RESULT: PASS` 由 `verify_lib_finish` 对账生成；fix commit 后于干净工作树运行。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端扫码授权生命周期 + 安全/幂等 + 个人接收方保存/掩码/作用域（Go 定向真实 handler 用例） | `backend/handlers/settlement_receiver_auth.go`、`backend/handlers/billing.go`、`backend/main.go`、`backend/handlers/settlement_receiver_auth_3817_test.go` | `bash scripts/verify-3817.sh r1`（管理端建码/轮询、公开确认/取消、既有分账配置读写） | 创建会话/二维码生成成功与失败、确认、同 openid 重放、不同 openid、过期、取消/重复取消、伪造 openid、personal 手输/无授权/有效授权/保留既有/跨商户授权、商户类型与既有作用域回归 | Go（真实 handler + `testfixtures.SetupTestDB` + IAM/微信 stub） | 创建 200 且 scene 前缀 `psr_`、路由目标正确；二维码失败 500 且无会话；确认/幂等/取消/过期/409/伪造忽略均符合 D2；PUT 个人手工 openid 400、有效授权 200、保存与响应掩码且无原始 openid、保留既有 200、跨商户授权/作用域拒绝；既有商户类型与既有分账回归通过；`R1_GO_BUILD_EXIT=0`、`R1_GO_TEST_EXIT=0`、`R1_TESTS_RAN=1`、`R1_AUTH_CREATE_OK=200`、`R1_SCENE_PREFIX_OK=1`、`R1_WXACODE_FAIL_SURFACED=500`、`R1_CONFIRM_PENDING_OK=200`、`R1_CONFIRM_IDEMPOTENT_SAME=200`、`R1_CONFIRM_DIFFERENT_OPENID_REJECTED=409`、`R1_CONFIRM_EXPIRED_REJECTED=400`、`R1_CANCEL_OK=200`、`R1_CANCEL_IDEMPOTENT=200`、`R1_CONFIRM_CANCELLED_REJECTED=400`、`R1_CONFIRM_FORGED_OPENID_IGNORED=1`、`R1_MASK_NO_RAW_OPENID=1`、`R1_PUT_PERSONAL_MANUAL_REJECTED=400`、`R1_PUT_PERSONAL_REQUIRES_AUTH=400`、`R1_PUT_PERSONAL_WITH_AUTH_OK=200`、`R1_PUT_PERSONAL_RESPONSE_MASKED=1`、`R1_GET_PERSONAL_NO_RAW_OPENID=1`、`R1_PUT_PERSONAL_KEEP_EXISTING_OK=200`、`R1_PUT_PERSONAL_KEEP_WITHOUT_EXISTING_REJECTED=400`、`R1_PUT_CROSS_MERCHANT_AUTH_REJECTED=400`、`R1_EXISTING_MERCHANT_TYPE_OK=200`、`R1_CROSS_MERCHANT_SCOPE=404`、`R1_MIGRATION_TABLE_OK=1`、`R1_EXISTING_SETTLEMENT_TESTS_EXIT=0` | `bash scripts/verify-3817.sh r1` → `docs/evidence/3817/R1-backend-auth.txt` |
| R2 授权会话迁移与启动校验/夹具登记 | `backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`、`backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`、`backend/database/db.go`、`backend/models/settlement_receiver_auth.go`、`backend/models/models.go`、`backend/handlers/testfixtures/db.go`、`backend/handlers/main_test.go` | `bash scripts/verify-3817.sh r2`（静态核对迁移/登记） | 修后工作树 | 迁移/启动校验静态 | up/down 成对且 up 建表/加两列、down 删表/删列；`SettlementReceiverAuth` 在 `modelsToValidate` 与测试夹具模型清单；三条工件断言（版本 20261230002）已登记；`R2_MIGRATION_PAIR_EXIT=0`、`R2_UP_HAS_TABLE=1`、`R2_UP_HAS_COLUMNS=1`、`R2_DOWN_DROPS=1`、`R2_MODEL_IN_MAIN_TEST_MODELS=1`、`R2_MODEL_IN_TESTFIXTURE_TABLES=1`、`R2_MODEL_IN_MODELS_TO_VALIDATE=1`、`R2_ARTIFACTS_REGISTERED=1` | `bash scripts/verify-3817.sh r2` → `docs/evidence/3817/R2-migration-registration.txt` |
| R3 PC 纯函数/接线守卫 + 既有分账回归（evidence_type: static） | `frontend-pc/src/utils/settlementForm.js`、`frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/settlementForm-3817.test.mjs`、`frontend-pc/tests/settlementWiring-3817.test.mjs` | `bash scripts/verify-3817.sh r3`（Node 22 `node --test`） | 纯函数文案/payload/校验边界；源码接线注入负例；既有 #3330/#3781/#3636 分账测试回归 | PC（Node 纯函数 + 源码静态） | 常量/状态文案/`personalReceiverAuthError`/`buildSettlementPayload` 断言正确（personal 无 `receiver_account`、带 auth/keep）；页面源码含二维码面板、无可见 openid Input、轮询/刷新/掩码/`buildSettlementPayload` 接线；注入负例判红；既有分账测试通过；`R3_NODE_TEST_EXIT=0`、`R3_PAYLOAD_PERSONAL_NO_OPENID=1`、`R3_PAYLOAD_PERSONAL_AUTH_ID=1`、`R3_PAYLOAD_KEEP_EXISTING=1`、`R3_PAYLOAD_MERCHANT_ACCOUNT=1`、`R3_STATUS_MESSAGES_CN=1`、`R3_NO_VISIBLE_OPENID_INPUT=1`、`R3_QR_PANEL_WIRED=1`、`R3_REGRESSION_3330_EXIT=0`、`R3_REGRESSION_3781_EXIT=0`、`R3_REGRESSION_3636_EXIT=0` | `bash scripts/verify-3817.sh r3` → `docs/evidence/3817/R3-frontend-unit.txt` |
| R4 PC 分账配置真实 DOM：个人扫码授权全状态/掩码/保存载荷/商户号保留 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/settlementForm.js`、`scripts/verify-3817-ui.mjs` | `bash scripts/verify-3817.sh r4`（真实 DOM：headless Chromium 渲染 `/merchants/m-1` → 分账配置 Tab） | 选择个人类型自动建码；pending→expired 刷新；cancelled 提示；pending→authorized 显示名称+掩码并保存；已保存个人配置回显仅改比例保留接收方；切商户号仍显账号输入并保存 | PC（headless Chromium 真实 DOM + mock API） | 个人类型无可见 openid 输入框；二维码 `<img>` 可见；过期/取消/轮询失败显示固定中文+「刷新二维码」；授权成功显示名称与掩码且无原始 openid；保存 PUT 含 `receiver_auth_id` 且不含 `receiver_account`；既有个人配置保存带 `keep_existing_receiver`；商户号仍可输入账号并 PUT `receiver_account`；比例/开关语义保持；无 JS 错误；`R4_UI_EXIT=0`、`R4_NO_MANUAL_OPENID_INPUT=1`、`R4_QR_VISIBLE=1`、`R4_EXPIRED_PROMPT=1`、`R4_CANCELLED_PROMPT=1`、`R4_POLL_FAILED_PROMPT=1`、`R4_AUTHORIZED_DISPLAY=1`、`R4_AUTHORIZED_MASKED_NO_RAW=1`、`R4_PUT_AUTH_ID_ONLY=1`、`R4_KEEP_EXISTING_PAYLOAD=1`、`R4_MERCHANT_INPUT_STILL_WORKS=1`、`R4_NO_JS_ERRORS=1` | `bash scripts/verify-3817.sh r4` → `docs/evidence/3817/R4-pc-dom.txt` |
| R5 小程序扫码授权页真实渲染/交互（`render(`/`fireEvent`/`screen`）+ 基线 smoke 陈旧断言修正 | `frontend-mobile/src/pages-weapp/settlement-receiver-auth/SettlementReceiverAuth.jsx`、`frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.tsx`、`frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.config.ts`、`frontend-mobile/src/app.config.ts`、`frontend-mobile/scripts/page-smoke/settlement-receiver-auth-3817.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx` | `bash scripts/verify-3817.sh r5`（Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen` + 全量 `npm run smoke`） | scene=`psr_<token>` 打开页、填写姓名确认成功、确认过期/取消/失败、取消授权、缺 token；`h5-page-header-pages-3765` 的 AccountSelect 标题 fixture 同步为「选择登录点」且后退 fixture 同步为 `/profile` 路由 stub（`PROFILE_STUB_3765`）后全量 smoke | weapp（jsdom 组件真实 render/interaction + 全量 `npm run smoke`） | 页面按 scene 解析 token；确认请求含 `wx_code`+`receiver_name` 且不含 `wx_openid`；成功展示名称+脱敏标识无原始 openid；过期/取消/失败有固定中文提示与返回；取消按钮调用 cancel 并显示已取消；缺 token 显示无效提示；页面已注册 `weappPages` 且标题配置存在；`h5-page-header-pages-3765.test.jsx` 的 AccountSelect 期望标题为「选择登录点」且点击 `h5-page-back` 后到达 `/profile` stub（`PROFILE_STUB_3765`）；全量 smoke 通过；`R5_PAGE_TEST_EXIT=0`、`R5_SMOKE_EXIT=0`、`R5_PAGE_REGISTERED=1`、`R5_SCENE_PARSED=1`、`R5_CONFIRM_OK=1`、`R5_CONFIRM_NO_FORGED_OPENID=1`、`R5_CANCEL_OK=1`、`R5_EXPIRED_CN=1`、`R5_FAILURE_CN=1`、`R5_INVALID_TOKEN_CN=1`、`R5_RETRY_OR_BACK_VISIBLE=1`、`R5_NO_RAW_OPENID=1`、`R5_STALE_3765_FIX=1` | `bash scripts/verify-3817.sh r5` → `docs/evidence/3817/R5-weapp-page.txt` |
| R6 文档同步（API/UI/权限/微信支付） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/topics/wechat/wechat-pay-integration.md` | `bash scripts/verify-3817.sh r6`（只读静态文档审计） | 修后工作树 | 文档（静态） | API 文档含扫码授权端点/字段/错误码/掩码/keep_existing_receiver；UI 文档含个人扫码授权表单/状态/无手输 openid；权限文档含作用域与公开 token 边界；微信文档含扫码授权链路与密钥边界；`R6_DOC_AUDIT_EXIT=0`、`R6_API_SPEC_ENDPOINTS=1`、`R6_API_SPEC_MASKING=1`、`R6_API_SPEC_KEEP_EXISTING=1`、`R6_UI_SPEC_QR_FLOW=1`、`R6_PERMISSION_SPEC=1`、`R6_WECHAT_DOC_SYNC=1` | `bash scripts/verify-3817.sh r6` → `docs/evidence/3817/R6-docs.txt` |
| R7 PC/小程序 lint + 生产构建 + weapp 原生 HTML 标签探针 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/settlementForm.js`、`frontend-mobile/src/pages-weapp/settlement-receiver-auth/SettlementReceiverAuth.jsx`、`frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.tsx`、`frontend-mobile/src/app.config.ts` | `bash scripts/verify-3817.sh r7`（Node 22 ESLint + `vite build` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树 | PC + weapp（lint/build/产物探针） | PC ESLint errorCount=0 且 exit 0、`vite build` exit 0；mobile 修改文件 ESLint 0 error；`build:weapp` exit 0；编译产物 wxml（排除 `base.wxml`）无原生 HTML 交互/媒体标签；`R7_PC_ESLINT_EXIT=0`、`R7_PC_ESLINT_ERRORS=0`、`R7_PC_BUILD_EXIT=0`、`R7_PC_BUILD_INDEX=1`、`R7_MOBILE_ESLINT_EXIT=0`、`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NO_RAW_HTML=1` | `bash scripts/verify-3817.sh r7` → `docs/evidence/3817/R7-build-lint.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go 定向真实 handler 用例（真实 `testfixtures.SetupTestDB` + IAM/微信 stub；`-run` 定向，含既有分账回归子命令） |
| R2 | static | 迁移/登记静态断言（up/down、模型清单、工件断言行） |
| R3 | static | Node 22 纯函数 `node --test` + 源码接线静态断言（含注入负例与既有回归；UI static exemption 见 Decision Lock D10） |
| R4 | e2e | 真实 headless Chromium DOM 渲染/交互（点击/选择/轮询/保存/切换），含负例与无 JS 错误断言 |
| R5 | render | Vitest jsdom + `@testing-library/react` `render(`/`fireEvent`/`screen` 组件真实渲染/交互 + 全量 `npm run smoke` |
| R6 | static | 只读文档静态断言 |
| R7 | static | Node 22 ESLint + `vite build` + `build:weapp` + wxml 产物探针（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 测试 DB seed：商户 A/B（不同 org）+ 平台/商户管理员 actor + 微信/IAM stub；`wx_code` 返回固定 openid 与不同 openid；伪造请求体 extra `wx_openid`/`openid`；过期会话由 DB `expires_at` 回拨；既有个人配置/无配置两态 | `bash scripts/verify-3817.sh r1`（真实 `CreateSettlementReceiverAuth` / `GetSettlementReceiverAuth` / `ConfirmSettlementReceiverAuth` / `CancelSettlementReceiverAuth` / `GetSettlementConfig` / `UpsertSettlementConfig` + gin 路由 + TestActor context） | `docs/evidence/3817/R1-backend-auth.txt`（文本：provenance + token + RESULT） |
| R2 | 修后迁移文件（`20261230002_settlement_receiver_auth.up.sql` / `.down.sql`）、`db.go`、`models/*.go`、`testfixtures/db.go`、`handlers/main_test.go` | `bash scripts/verify-3817.sh r2`（只读静态核对） | `docs/evidence/3817/R2-migration-registration.txt`（文本） |
| R3 | 真实 `settlementForm.js` 函数边界/文案/payload 用例、真实页面源码 + 注入负例片段；既有 #3330/#3781/#3636 分账测试 | `bash scripts/verify-3817.sh r3`（Node 22 `node --test`） | `docs/evidence/3817/R3-frontend-unit.txt`（文本） |
| R4 | 真实 `MerchantManagement.jsx` + `settlementForm.js` esbuild bundle；mock API：create 返回 base64 图，poll 序列 pending→expired、pending→cancelled、pending→authorized（name/mask），GET 已保存 personal 配置；实际点击/选择/输入/保存 | `bash scripts/verify-3817.sh r4`（headless Chromium `--dump-dom` 真实 DOM 交互） | `docs/evidence/3817/R4-pc-dom.txt`（文本） |
| R5 | 真实 `SettlementReceiverAuth.jsx` 经 `render(` 渲染；mock `platform.request`/`wxLogin`/Taro router `scene=psr_...`；mock 响应成功/过期/取消/失败/缺 token；`fireEvent` 点击确认/取消/返回；`h5-page-header-pages-3765.test.jsx` 的 AccountSelect 标题改为「选择登录点」且后退 stub 改为 `to: '/profile'`（`PROFILE_STUB_3765`） | `bash scripts/verify-3817.sh r5`（Vitest jsdom + `npm run smoke`） | `docs/evidence/3817/R5-weapp-page.txt`（文本） |
| R6 | 修后 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/topics/wechat/wechat-pay-integration.md` | `bash scripts/verify-3817.sh r6`（只读静态审计） | `docs/evidence/3817/R6-docs.txt`（文本） |
| R7 | 修后 PC/移动端源文件 + `frontend-pc/node_modules`、`frontend-mobile/node_modules` 可用 + Node 22 | `bash scripts/verify-3817.sh r7`（ESLint + vite build + build:weapp + wxml 探针，经 heavy-run） | `docs/evidence/3817/R7-build-lint.txt`（文本） |

### Assertions

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3817`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3817 --dir docs/evidence/3817` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：创建返回 200 且 scene 前缀 `psr_`、page `pages-weapp/settlement-receiver-auth/index`、`check_path=false`；wxacode 失败返回 500 且 `settlement_receiver_auths` 无该商户新行；确认仅使用 IAM stub 返回 openid（请求伪造 openid 不生效）；同 openid 重放 200 同身份、不同 openid 409、过期 400、取消后确认 400、重复取消 200；个人 PUT 手输/无授权 400、有效授权 200 且响应与 GET 无原始 openid、keep_existing 200 且 openid 不变、无既有配置 keep 400、跨商户 auth_id 400、商户类型 200、跨商户 scope 404；测试 DB `HasTable`/`HasColumn` 断言授权表与两列存在。
- **R2**：up/down 文件成对且关键字完整（建表/两列/删表/删列）；`modelsToValidate` 含 `SettlementReceiverAuth`；`defaultMigrationArtifacts` 含 3 条版本 20261230002 断言；`testfixtures/db.go` 与 `handlers/main_test.go` 模型清单含新模型。
- **R3**：`buildSettlementPayload` 对 personal 输出不含 `receiver_account`、带 `receiver_auth_id` 或 `keep_existing_receiver`；merchant 输出带 `receiver_account`；`personalReceiverAuthError`/状态文案固定中文；页面无可见 openid Input 且接线二维码/轮询/刷新/掩码/`buildSettlementPayload`；注入负例判红；既有 #3330/#3781/#3636 回归 exit 0。
- **R4**：真实 DOM 断言个人类型无可编辑 openid 输入框、二维码 `<img>` 可见、expired/cancelled/poll_failed 固定中文提示与「刷新二维码」可见可点、authorized 显示名称+掩码且 DOM 不含原始 openid、PUT 个人仅含 `receiver_auth_id`（不含 `receiver_account`）、已保存个人配置 PUT 含 `keep_existing_receiver`、商户号仍可输入并保存 `receiver_account`、比例/开关值保持、无 JS 错误。
- **R5**：`render(` 真实渲染页面；scene `psr_<token>` 解析并提交 `{wx_code, receiver_name}`（无 `wx_openid`）；成功/过期/取消/失败/缺 token 显示对应中文；取消按钮调用 cancel；显示名称+脱敏标识且无原始 openid；`app.config.ts` 已登记页面且标题配置正确；`h5-page-header-pages-3765.test.jsx` 的 AccountSelect 期望标题已修正为「选择登录点」且后退 fixture 改为路由 stub `to: '/profile'`/`PROFILE_STUB_3765`（`R5_STALE_3765_FIX=1`）；`npm run smoke` exit 0。
- **R6**：`docs/spec/api/api.md` 含 4 个新端点路径（表中方法与路径分列）与字段/错误码/掩码/keep_existing_receiver；`ui.md` 含个人扫码授权表单/状态/无手输 openid；`permissions.md` 含作用域与公开 token 说明；微信集成文档含扫码授权链路与密钥边界。
- **R7**：PC ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且 `frontend-pc/dist/index.html` 存在；mobile 修改文件 ESLint 0 error；`build:weapp` exit 0；`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 输出为空（脚本内记录 `R7_WEAPP_NO_RAW_HTML=1`）。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → pre-ready P20 判红（本单不跑全量套件）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3817.sh r1` | `docs/evidence/3817/R1-backend-auth.txt` | exit 0；首行 provenance；`R1_GO_BUILD_EXIT=0` `R1_GO_TEST_EXIT=0` `R1_TESTS_RAN=1` `R1_AUTH_CREATE_OK=200` `R1_SCENE_PREFIX_OK=1` `R1_WXACODE_FAIL_SURFACED=500` `R1_CONFIRM_PENDING_OK=200` `R1_CONFIRM_IDEMPOTENT_SAME=200` `R1_CONFIRM_DIFFERENT_OPENID_REJECTED=409` `R1_CONFIRM_EXPIRED_REJECTED=400` `R1_CANCEL_OK=200` `R1_CANCEL_IDEMPOTENT=200` `R1_CONFIRM_CANCELLED_REJECTED=400` `R1_CONFIRM_FORGED_OPENID_IGNORED=1` `R1_MASK_NO_RAW_OPENID=1` `R1_PUT_PERSONAL_MANUAL_REJECTED=400` `R1_PUT_PERSONAL_REQUIRES_AUTH=400` `R1_PUT_PERSONAL_WITH_AUTH_OK=200` `R1_PUT_PERSONAL_RESPONSE_MASKED=1` `R1_GET_PERSONAL_NO_RAW_OPENID=1` `R1_PUT_PERSONAL_KEEP_EXISTING_OK=200` `R1_PUT_PERSONAL_KEEP_WITHOUT_EXISTING_REJECTED=400` `R1_PUT_CROSS_MERCHANT_AUTH_REJECTED=400` `R1_EXISTING_MERCHANT_TYPE_OK=200` `R1_CROSS_MERCHANT_SCOPE=404` `R1_MIGRATION_TABLE_OK=1` `R1_EXISTING_SETTLEMENT_TESTS_EXIT=0`；末行 `RESULT: PASS` | 29 个 token 取断言列值 | 二维码失败仍 200/落库 → `R1_WXACODE_FAIL_SURFACED` 非 500；伪造 openid 生效 → `R1_CONFIRM_FORGED_OPENID_IGNORED=0`；响应含原始 openid → `R1_MASK_NO_RAW_OPENID=0`/`R1_GET_PERSONAL_NO_RAW_OPENID=0`；手工 openid 可保存 → `R1_PUT_PERSONAL_MANUAL_REJECTED` 非 400；不同 openid 覆盖 → `R1_CONFIRM_DIFFERENT_OPENID_REJECTED` 非 409；过期/取消可确认 → 对应 token 非 400；跨商户授权可写 → `R1_PUT_CROSS_MERCHANT_AUTH_REJECTED` 非 400；既有分账回归坏 → `R1_EXISTING_SETTLEMENT_TESTS_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3817.sh r2` | `docs/evidence/3817/R2-migration-registration.txt` | exit 0；首行 provenance；`R2_MIGRATION_PAIR_EXIT=0` `R2_UP_HAS_TABLE=1` `R2_UP_HAS_COLUMNS=1` `R2_DOWN_DROPS=1` `R2_MODEL_IN_MAIN_TEST_MODELS=1` `R2_MODEL_IN_TESTFIXTURE_TABLES=1` `R2_MODEL_IN_MODELS_TO_VALIDATE=1` `R2_ARTIFACTS_REGISTERED=1`；末行 `RESULT: PASS` | 8 个 token 取断言列值 | 缺 down 或删列 → `R2_DOWN_DROPS=0`/`R2_MIGRATION_PAIR_EXIT` 非 0；模型未登记任一清单 → 对应 token 0；工件断言缺一条 → `R2_ARTIFACTS_REGISTERED=0` | dev |
| R3 | `bash scripts/verify-3817.sh r3` | `docs/evidence/3817/R3-frontend-unit.txt` | exit 0；首行 provenance；`R3_NODE_TEST_EXIT=0` `R3_PAYLOAD_PERSONAL_NO_OPENID=1` `R3_PAYLOAD_PERSONAL_AUTH_ID=1` `R3_PAYLOAD_KEEP_EXISTING=1` `R3_PAYLOAD_MERCHANT_ACCOUNT=1` `R3_STATUS_MESSAGES_CN=1` `R3_NO_VISIBLE_OPENID_INPUT=1` `R3_QR_PANEL_WIRED=1` `R3_REGRESSION_3330_EXIT=0` `R3_REGRESSION_3781_EXIT=0` `R3_REGRESSION_3636_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 取断言列值 | payload 对 personal 带 receiver_account → `R3_PAYLOAD_PERSONAL_NO_OPENID=0`；缺 auth/keep → 对应 token 0；页面含可见 openid Input 或未接二维码面板 → 对应 token 0；注入负例未判红 → `R3_NODE_TEST_EXIT` 非 0；既有分账回归坏 → 对应 `*_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3817.sh r4` | `docs/evidence/3817/R4-pc-dom.txt` | exit 0；首行 provenance；`R4_UI_EXIT=0` `R4_NO_MANUAL_OPENID_INPUT=1` `R4_QR_VISIBLE=1` `R4_EXPIRED_PROMPT=1` `R4_CANCELLED_PROMPT=1` `R4_POLL_FAILED_PROMPT=1` `R4_AUTHORIZED_DISPLAY=1` `R4_AUTHORIZED_MASKED_NO_RAW=1` `R4_PUT_AUTH_ID_ONLY=1` `R4_KEEP_EXISTING_PAYLOAD=1` `R4_MERCHANT_INPUT_STILL_WORKS=1` `R4_NO_JS_ERRORS=1`；末行 `RESULT: PASS` | 12 个 token 取断言列值 | 页面仍渲染可编辑 openid 输入框 → `R4_NO_MANUAL_OPENID_INPUT=0`；二维码不可见/无状态提示 → 对应 token 0；保存仍发 receiver_account 或漏 auth_id → `R4_PUT_AUTH_ID_ONLY=0`；DOM 出现原始 openid → `R4_AUTHORIZED_MASKED_NO_RAW=0`；商户号输入被破坏 → `R4_MERCHANT_INPUT_STILL_WORKS=0`；Chromium 缺失或 JS 错误 → `R4_UI_EXIT` 非 0/`R4_NO_JS_ERRORS=0` | dev |
| R5 | `bash scripts/verify-3817.sh r5` | `docs/evidence/3817/R5-weapp-page.txt` | exit 0；首行 provenance；`R5_PAGE_TEST_EXIT=0` `R5_SMOKE_EXIT=0` `R5_PAGE_REGISTERED=1` `R5_SCENE_PARSED=1` `R5_CONFIRM_OK=1` `R5_CONFIRM_NO_FORGED_OPENID=1` `R5_CANCEL_OK=1` `R5_EXPIRED_CN=1` `R5_FAILURE_CN=1` `R5_INVALID_TOKEN_CN=1` `R5_RETRY_OR_BACK_VISIBLE=1` `R5_NO_RAW_OPENID=1` `R5_STALE_3765_FIX=1`；末行 `RESULT: PASS` | 13 个 token 取断言列值 | scene 未解析/确认请求带伪造 openid → 对应 token 0；缺中文过期/失败/无效提示或取消/返回控件不可见 → 对应 token 0；页面未注册 → `R5_PAGE_REGISTERED=0`；基线 fixture 未同步为「选择登录点」或后退仍为 `/`+`HOME_STUB_3765`/未改为 `to: '/profile'`+`PROFILE_STUB_3765` → `R5_STALE_3765_FIX=0`；全量 smoke 失败 → `R5_SMOKE_EXIT` 非 0；缺 token 崩溃/白屏 → `R5_PAGE_TEST_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3817.sh r6` | `docs/evidence/3817/R6-docs.txt` | exit 0；首行 provenance；`R6_DOC_AUDIT_EXIT=0` `R6_API_SPEC_ENDPOINTS=1` `R6_API_SPEC_MASKING=1` `R6_API_SPEC_KEEP_EXISTING=1` `R6_UI_SPEC_QR_FLOW=1` `R6_PERMISSION_SPEC=1` `R6_WECHAT_DOC_SYNC=1`；末行 `RESULT: PASS` | 7 个 token 取断言列值 | 任一份文档缺对应口径 → 对应 token 0；审计脚本异常 → `R6_DOC_AUDIT_EXIT` 非 0 | dev |
| R7 | `bash scripts/verify-3817.sh r7` | `docs/evidence/3817/R7-build-lint.txt` | exit 0；首行 provenance；`R7_PC_ESLINT_EXIT=0` `R7_PC_ESLINT_ERRORS=0` `R7_PC_BUILD_EXIT=0` `R7_PC_BUILD_INDEX=1` `R7_MOBILE_ESLINT_EXIT=0` `R7_WEAPP_BUILD_EXIT=0` `R7_WEAPP_NO_RAW_HTML=1`；末行 `RESULT: PASS` | 7 个 token 取断言列值 | PC ESLint 有 error 或 exit 非 0 → 对应 token 失配；vite build 非 0/缺 `dist/index.html` → `R7_PC_BUILD_EXIT`/`R7_PC_BUILD_INDEX`；mobile ESLint 非 0 → `R7_MOBILE_ESLINT_EXIT`；build:weapp 失败 → `R7_WEAPP_BUILD_EXIT`；wxml 含原生 HTML 标签 → `R7_WEAPP_NO_RAW_HTML=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3817/R1-backend-auth.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3817/R2-migration-registration.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3817/R3-frontend-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3817/R4-pc-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3817/R5-weapp-page.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3817/R6-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3817/R7-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 扫码授权走现有小程序 appid 的 `wxacode.getunlimit` + `wx.login` code 服务端经 IAM `wx-accounts` 兑换 openid；服务端持有凭据，前端不接触 appsecret/私钥/原始 openid；二维码生成失败 500 且不落半成品会话 | Architect 已锁定 |
| D2 | 会话状态机 `pending → authorized | cancelled | expired`；会话存 DB（新表 `settlement_receiver_auths`），token = `psr_` + 24 hex（28≤32 scene 上限），pending 5 分钟、authorized 保存窗口 30 分钟；新会话作废同商户旧 pending；confirm/cancel 事务行锁；同 openid 确认/重复取消幂等 200，不同 openid 409，过期/取消/无效 400 固定中文 | Architect 已锁定 |
| D3 | 管理端新端点沿用 `settlementConfigAllowed` 作用域（平台管理员本租户/商户管理员本商户，跨租户 404）；公开 confirm/cancel 仅 token 凭证无 JWT；不新增权限位/角色模板 | Architect 已锁定 |
| D4 | `PUT` 个人类型只接受 `receiver_auth_id`（有效授权）或 `keep_existing_receiver=true`（须既有 personal 配置且非空账号）；任何非空 `receiver_account` 一律 400/40002；非 personal 类型（含 `merchant`/历史类型）行为不变；比例 0–100 与 `is_enabled=false` 保留配置行语义不变 | Architect 已锁定 |
| D5 | 个人类型 API 响应（GET/PUT/poll/confirm）仅回传 `receiver_account_masked` 与 `receiver_name`，绝不回传原始 openid/token；历史 personal 行兼容读取（掩码现场推导、名称回退「微信用户」、`keep_existing_receiver` 可保留） | Architect 已锁定 |
| D6 | 不实现真实微信支付服务商分账执行（仓库无服务商配置与分账消费方），另立 Issue；不在本单新增微信支付配置项 | Architect 已锁定 |
| D7 | 不翻转既有测试断言；#3330 失败核对/成功判定与 #3781 表单语义零回退；`operationOutcome.js`/`createOutcome.js` 不改 | Architect 已锁定 |
| D8 | 新扫码页仅 weapp；不改 H5 页面与 `docs/cases/h5-weapp-differences.md`（PC 管理端 + weapp 扫码页，无 H5 同功能入口）；页面仅用 Taro 组件，遵循 weapp 样式/按钮约束与禁止原生 HTML 交互标签 | Architect 已锁定 |
| D9 | 工作量 Size L（后端模型/迁移/4 路由/2 handler 文件 + 测试夹具 2 文件 + PC 页面/纯函数 + weapp 3 文件/配置 + 4 份文档 + 4 个测试/脚本文件 + 7 行证据产物与持久 gate）；若实施发现需改服务商分账/外部配置 → 回 Architect | Architect 已锁定 |
| D10 | R3 为 static（Node 纯函数 + 源码接线断言 + 既有回归），UI 交互由 R4（真实 Chromium DOM）与 R5（`render(`/`fireEvent`/`screen`）承担；Owner 豁免：不将 R3 静态断言当 UI 交互证据 | Architect 已锁定（Owner 豁免/UI static exemption） |
| D11 | 未知标签 `enhancement` / `code:cross-platform` 不映射 checks 模块，按头部说明内联覆盖（weapp 页面组件/E2E/构建探针） | Architect 已锁定 |
| D12 | 单一权威：`target_semantics`（本单目标口径：personal_openid 必须扫码授权且响应脱敏）；历史 #3781/#3330 行为与既有测试为兼容保持项，不作为目标语义；不混用 historical_baseline 作为目标 | Architect 已锁定 |
| D13 | Rev 2（fixture_mismatch）：`h5-page-header-pages-3765.test.jsx:59` 的 AccountSelect 期望标题同步为 #3792 的「选择登录点」（`选择账户` → `选择登录点`）纳入本单测试文件；保持 R5 全量 `npm run smoke` exit 0 强门禁，不做已知基线失败豁免；R5 新增 `R5_STALE_3765_FIX=1` | Architect 已锁定（Rev 2） |
| D14 | Rev 3（plan_gap）：迁移改名为 `20261230002_settlement_receiver_auth.{up,down}.sql`（避开 #3824 已占用的 `20261230001`），同步 `defaultMigrationArtifacts` 三条工件版本 `20261230002`、R2/verify-3817.sh r2 断言与 Files；其余合同 token 不变 | Architect 已锁定（Rev 3） |
| D15 | Rev 4（fixture_mismatch）：`h5-page-header-pages-3765.test.jsx` 的 AccountSelect 后退 fixture 同步为 #3792 的 `onBack={() => navigate('/profile')}`：`back` 改为 `{ type: 'route', to: '/profile', stub: PROFILE_STUB, marker: 'PROFILE_STUB_3765' }`，`withRouting` 按 `page.back.to || '/'` 注册 stub 路由，route 分支断言用 `page.back.marker || 'HOME_STUB_3765'`；不采用 `safeBack` spy（AccountSelect 不用 `navigation.safeBack`）；保持 R5 全量 `npm run smoke` exit 0 强门禁与 `R5_STALE_3765_FIX=1`（断言扩展为同时覆盖标题与 `/profile` 后退 fixture）；其余 R5 token 与 R1–R4/R6/R7 合同不变 | Architect 已锁定（Rev 4） |

## Out of Scope

- 不实现真实微信支付服务商分账执行（添加分账接收方 API `/v3/profitsharing/receivers/add`、分账订单/转账、服务商 sp_mchid/sub_mchid 配置）；另立 Issue。
- 不修改 `frontend-pc/src/utils/operationOutcome.js`、`frontend-pc/src/utils/createOutcome.js` 与 #3330/#3781/#3636 既有失败核对/比例/开关/作用域语义；不翻转既有业务测试断言（仅修正 Rev 2/Rev 4 登记的 `h5-page-header-pages-3765.test.jsx` AccountSelect 条目陈旧标题与后退 fixture）。
- 不修改 `wechat-bind` 既有绑定/合并/邀请流程与路由；不复用废弃 `users.wx_openid` 缓存列。
- 不新增 H5 扫码页面/路由，不修改 `docs/cases/h5-weapp-differences.md`（PC 管理端 + weapp 扫码页，无 H5 同功能入口）；不改其他移动端页面。
- 不新增角色/权限位或 IAM 端点；不修改既有公开接口的鉴权中间件；不改 `merchant_settlement_configs` 既有列语义与索引。
- 不跑全量 `go test ./...` / 全量 `npm run build:weapp` 以外的批次 gate（R1 定向 + 既有分账回归；R7 只做本单相关 ESLint/build/weapp 探针；全量由父/批次 gate 承担）；不做真机扫码/生产环境部署回执（部署/人工侧，验收阶段处理）。

### Workload

- Size: L
- Basis: 后端 5 个实现文件（main.go/billing.go/新 handler/模型/迁移与 db.go）+ 2 个测试夹具登记 + PC 2 个实现文件 + weapp 3 个页面文件与 app.config + 4 份文档 + 3 个前端测试/脚本 + 1 个基线 smoke fixture 陈旧条目修正（Rev 2 标题 + Rev 4 后退路由 stub，同一文件）+ 7 行持久证据产物/pre-ready gate；含新表/新列迁移、4 个新端点（2 管理端 + 2 公开 token 端点）、全状态机与安全负例；无外部服务商分账实现、无新依赖。
- Confidence: medium（协议与安全边界在现状代码上可确定；weapp 真机扫码与微信授权失败分支依赖既有小程序/IAM 链路与 stub 测试，真机验收留人工侧；实现中若发现需服务商微信支付 API 配置 → 回 Architect）。

### Files（变更文件清单）

实现：

- `backend/main.go`
- `backend/handlers/billing.go`
- `backend/handlers/settlement_receiver_auth.go`
- `backend/models/models.go`
- `backend/models/settlement_receiver_auth.go`
- `backend/database/db.go`
- `backend/database/migrations/20261230002_settlement_receiver_auth.up.sql`
- `backend/database/migrations/20261230002_settlement_receiver_auth.down.sql`
- `backend/handlers/testfixtures/db.go`
- `backend/handlers/main_test.go`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/src/utils/settlementForm.js`
- `frontend-mobile/src/app.config.ts`
- `frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.tsx`
- `frontend-mobile/src/pages-weapp/settlement-receiver-auth/index.config.ts`
- `frontend-mobile/src/pages-weapp/settlement-receiver-auth/SettlementReceiverAuth.jsx`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/permissions.md`
- `docs/topics/wechat/wechat-pay-integration.md`

测试：

- `backend/handlers/settlement_receiver_auth_3817_test.go`
- `frontend-pc/tests/settlementForm-3817.test.mjs`
- `frontend-pc/tests/settlementWiring-3817.test.mjs`
- `frontend-mobile/scripts/page-smoke/settlement-receiver-auth-3817.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`
- `scripts/verify-3817-ui.mjs`
- `scripts/verify-3817.sh`

证据产物：

- `docs/evidence/3817/plan.md`
- `docs/evidence/3817/R1-backend-auth.txt`
- `docs/evidence/3817/R2-migration-registration.txt`
- `docs/evidence/3817/R3-frontend-unit.txt`
- `docs/evidence/3817/R4-pc-dom.txt`
- `docs/evidence/3817/R5-weapp-page.txt`
- `docs/evidence/3817/R6-docs.txt`
- `docs/evidence/3817/R7-build-lint.txt`
- `docs/evidence/3817/evidence.json`
- `docs/evidence/3817/pre-ready-3817.json`

*Model: DeepSeek V4.1 Flash 1214*


