## Accepted Plan (Rev 1)

Issue: #3157 — [Enhancement] PC 顶栏补「当前网点/商户」：多组织员工登录后仅显示姓名+角色
Checks-Index: v1

Tags: enhancement, frontend, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,enhancement,frontend,doc" --files "frontend-pc/src/utils/identity.js,frontend-pc/src/utils/identity.test.js,frontend-pc/src/App.jsx,frontend-pc/tests/topbarIdentity-3157.test.mjs,scripts/verify-3157.sh,docs/spec/ui/ui.md,docs/evidence/3157/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`（cap 后保留 5 个，baseline 三项齐全）。
> `WARN:CHECK_UNKNOWN_TAG frontend`（非注册标签，登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=21`。
> 本轮只读：`gh` / `git` / `grep` / `sed` / `awk` / 代码与文档阅读。未运行 `go build` / `go test` / `npm` / 全量 pre-ready，未创建 worktree。

## 现状核对（只读，baseline `origin/develop`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 核心文档现状：顶栏显示 `👤 {name} ({role})`；数据来源「JWT payload 优先 + localStorage fallback」 | `docs/spec/ui/ui.md:3695-3712`（§三「右上角用户信息」） |
| 2 | 后端 `GET /api/users/me` 已按 JWT 组织上下文返回 `tenant_name` / `site_name`（`oid`→`sites`、`tid`→商户锚链），契约在 `docs/spec/api/api.md:726-727` | `backend/handlers/user_staff.go:1935-1987` |
| 3 | PC 启动时已无条件拉 `GET /api/users/me`，目前只消费 `business_role`（覆盖缓存）与回填姓名/邮箱 | `frontend-pc/src/App.jsx:297-322` |
| 4 | PC 顶栏身份区只渲染 `{name}` + `businessRoleLabel(businessRole)` | `frontend-pc/src/App.jsx:698-712`；文案 owner `frontend-pc/src/utils/businessRole.js:80-97` |
| 5 | 移动端口径 owner：`formatOrgIdentity()` / `identityBadgeText()`（分隔符 ` · `、缺段省略） | `frontend-mobile/src/utils/identity.js:53-86` |
| 6 | 切组织 = 重新走 IAM 登录（页面重载 → 启动 effect 重新拉 `/users/me`）；PC 无站内切换入口 | 全仓无 `switch-context` 调用 |
| 7 | 命中 `## Core Update`（Owner 2026-12-15 已在 Issue 正文补齐）；Owner 已裁定双段口径 `{商户名} · {网点名} · {身份标签}` | Issue #3157 正文 |

## Core Update

- `docs/spec/ui/ui.md` §三「右上角用户信息」（L3695-3712）
  - 当前状态：显示格式 `👤 **{name}** (**{role}**)`；数据来源「1. JWT token payload（优先）2. localStorage fallback」
  - 修改内容：显示格式改为 `👤 **{姓名} · {商户名} · {网点名} · {身份标签}**`（缺段自动省略，分隔符固定 ` · `，禁止前导/尾随 ` · `）；数据来源改为「展示名取 JWT/localStorage（不变）；**组织段**（商户名/网点名）取 `GET /api/users/me` 的 `tenant_name`/`site_name`（`oid`/`tid` 反查，口径同 §2.5a），身份标签取 `business_role`（`businessRoleLabel()`）；无组织上下文（平台管理员/顾客）时不显示组织段，行为不变」；纠正原文「JWT payload 优先」对 `role` 的过期描述
  - 原因：#3157 多组织员工切换网点后只看到姓名+角色，无法辨识当前网点/商户，易在成员/库存/订单跨网点误操作

## 变更设计

### D1 新增 `frontend-pc/src/utils/identity.js`（顶栏身份文案单一 owner，纯函数）

- `export const IDENTITY_SEPARATOR = ' · '`
- `export function buildTopbarIdentity({ name, email, tenantName, siteName, businessRole } = {})`
  - 展示名：`String(name || '').trim() || String(email || '').trim()`；
  - 组织段：`tenantName` / `siteName` 各自 `trim` 后为空即省略（缺一省一、全缺全省）；
  - 身份标签：`businessRoleLabel(businessRole)`（复用 `businessRole.js`，不复制映射）；
  - 结果：`[displayName, tenantName, siteName, roleLabel].filter(Boolean).join(' · ')` → 例：`林维训 · 卡丹萨 · 卡丹萨西铁营 · 员工`；平台管理员（无组织段）→ `姓名 · 命名空间管理员`；禁止前导/尾随 ` · `。
- 不引入任何本地推导（不根据 `tid`/`oid` 猜组织）；数据只来自调用方传入的 `/users/me` 字段。

### D2 `frontend-pc/src/App.jsx` 接线

- `/users/me` 响应消费处（`App.jsx:297-322`）同步保存 `tenant_name`/`site_name` 到 `userInfo`（`tenantName`/`siteName`，`trim` 后存；缺省为空串）；保留既有 `business_role` 权威逻辑与 JWT 缺名回填；
- 顶栏（`App.jsx:698-712`）：改为渲染 `buildTopbarIdentity({ name: userInfo.name, email: userInfo.email, tenantName: userInfo.tenantName, siteName: userInfo.siteName, businessRole: userInfo.businessRole })` 作为身份行，身份标签徽标保留（可省略重复或二者取一：计划取「文本行含全段（含身份标签）+ 不再重复渲染第二份角色徽标」，单一展示避免重复）；
- 其它页面/组件不改；`/users/me` 失败时组织段缺省 → 只显示姓名+角色（不回归）。

### D3 文档更新

- `docs/spec/ui/ui.md` §三「右上角用户信息」按 Core Update 改写（显示格式 + 数据来源）。

### D4 不改后端

- 无 API/表/迁移改动；复用既有 `GET /api/users/me`（`docs/spec/api/api.md:726-727` 契约已存在）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `buildTopbarIdentity` 纯函数：双段完整 / 缺网点 / 无组织 / 空名回退 email / 无前后分隔符 / 顺序 | `frontend-pc/src/utils/identity.js`、`frontend-pc/src/utils/identity.test.js` | `node --test src/utils/identity.test.js` | 纯函数用例 | linux（Node 22） | `ID_FULL=1`、`ID_NO_SITE=1`、`ID_NO_ORG=1`、`ID_EMAIL_FALLBACK=1`、`ID_NO_LEAD_TRAIL=1`、`ID_ORDER=1`，末行 `RESULT: PASS` | `docs/evidence/3157/R1-identity-unit.txt` |
| R2 PC 接线（源码结构断言 + 3 个注入负例：不消费 tenant_name / 不消费 site_name / 顶栏不用 identity）+ ESLint 无 no-undef | `frontend-pc/src/App.jsx`、`frontend-pc/src/utils/identity.js`、`frontend-pc/tests/topbarIdentity-3157.test.mjs` | `node --test tests/topbarIdentity-3157.test.mjs` + `npx eslint` | 静态源码结构断言 | linux（Node 22，无浏览器） | `PC_ME_TENANT=1`、`PC_ME_SITE=1`、`PC_TOPBAR_USES_IDENTITY=1`、`PC_WIRING_NEG_RED=1`、`PC_ESLINT_NOUNDEF=0`，末行 `RESULT: PASS` | `docs/evidence/3157/R2-pc-wiring.txt` |
| R3 PC 构建通过 | `frontend-pc` | `npm run build` | 干净工作树 | linux（Node 22） | `PC_BUILD_RC=0`，末行 `RESULT: PASS` | `docs/evidence/3157/R3-pc-build.txt` |
| R4 文档契约：ui.md §三 新格式 + 新数据来源 + 过期描述纠正 | `docs/spec/ui/ui.md` | `bash scripts/verify-3157.sh r4` | 干净工作树 | linux（静态 grep） | `DOC_UI_IDENTITY_FORMAT=1`、`DOC_UI_ORIGIN=1`、`DOC_UI_NO_STALE_JWT_ROLE=1`，末行 `RESULT: PASS` | `docs/evidence/3157/R4-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | `{name:'林维训', tenantName:'卡丹萨', siteName:'卡丹萨西铁营', businessRole:'site_member'}`；缺 site；无 org；空 name + email；带空白字符 | `bash scripts/verify-3157.sh r1` | `docs/evidence/3157/R1-identity-unit.txt` | 6 个 `ID_*` token 取期望值；末行 `RESULT: PASS` | 漏 siteName → `ID_NO_SITE` 变 0；无 org 仍输出分隔符 → `ID_NO_LEAD_TRAIL` 变 0；顺序颠倒 → `ID_ORDER` 变 0 |
| R2 | 真实 `frontend-pc/src/App.jsx` 源码 + 3 个注入变异 | `bash scripts/verify-3157.sh r2` | `docs/evidence/3157/R2-pc-wiring.txt` | 5 个 `PC_*` token 取期望值；末行 `RESULT: PASS` | 删 `tenant_name` 消费 → `PC_ME_TENANT` 变 0；删 `site_name` 消费 → `PC_ME_SITE` 变 0；顶栏改回旧渲染 → `PC_TOPBAR_USES_IDENTITY` 变 0 |
| R3 | `frontend-pc` 构建 | `bash scripts/verify-3157.sh r3` | `docs/evidence/3157/R3-pc-build.txt` | `PC_BUILD_RC=0`；末行 `RESULT: PASS` | 引入语法错误 → `PC_BUILD_RC` ≠ 0 |
| R4 | `docs/spec/ui/ui.md` §三 | `bash scripts/verify-3157.sh r4` | `docs/evidence/3157/R4-docs.txt` | 3 个 `DOC_UI_*` token 取期望值；末行 `RESULT: PASS` | 保留旧格式 `👤 **{name}** (**{role}**)` → `DOC_UI_IDENTITY_FORMAT` 变 0；缺 `tenant_name`/`site_name` 来源说明 → `DOC_UI_ORIGIN` 变 0 |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3157`），`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3157` 调 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **UI 行说明**：PC 无 jsdom/vitest；R2 采用**源码结构断言**（`node --test` + 变异负例）+ ESLint（先例 `frontend-pc/tests/agreementReviewWiring-3428.test.mjs`）；Decision Lock 记 Architect 静态豁免。
- **negative（全局）**：行级无 go test 全量行。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3157.sh r1 > docs/evidence/3157/R1-identity-unit.txt` | `docs/evidence/3157/R1-identity-unit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ID_FULL=1`、`ID_NO_SITE=1`、`ID_NO_ORG=1`、`ID_EMAIL_FALLBACK=1`、`ID_NO_LEAD_TRAIL=1`、`ID_ORDER=1` | 6 个 token 取期望值 | 漏 siteName → `ID_NO_SITE=0`；无 org 仍带分隔符 → `ID_NO_LEAD_TRAIL=0`；顺序错 → `ID_ORDER=0` | dev |
| R2 | `bash scripts/verify-3157.sh r2 > docs/evidence/3157/R2-pc-wiring.txt` | `docs/evidence/3157/R2-pc-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ME_TENANT=1`、`PC_ME_SITE=1`、`PC_TOPBAR_USES_IDENTITY=1`、`PC_WIRING_NEG_RED=1`、`PC_ESLINT_NOUNDEF=0` | 5 个 token 取期望值 | 删 tenant_name 消费 → `PC_ME_TENANT=0`；删 site_name → `PC_ME_SITE=0`；旧顶栏渲染 → `PC_TOPBAR_USES_IDENTITY=0` | dev |
| R3 | `bash scripts/verify-3157.sh r3 > docs/evidence/3157/R3-pc-build.txt` | `docs/evidence/3157/R3-pc-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_BUILD_RC=0` | 1 个 token 取期望值 | 语法错误 → `PC_BUILD_RC` ≠ 0 | dev |
| R4 | `bash scripts/verify-3157.sh r4 > docs/evidence/3157/R4-docs.txt` | `docs/evidence/3157/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_IDENTITY_FORMAT=1`、`DOC_UI_ORIGIN=1`、`DOC_UI_NO_STALE_JWT_ROLE=1` | 3 个 token 取期望值 | 保留旧格式 → `DOC_UI_IDENTITY_FORMAT=0`；缺来源说明 → `DOC_UI_ORIGIN=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3157/R1-identity-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3157/R2-pc-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3157/R3-pc-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3157/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3157/pre-ready-3157.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 纯函数单测（node --test） |
| R2 | static | 源码结构断言（node --test）+ ESLint |
| R3 | build | vite build |
| R4 | static | 文档契约 grep |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 核心文档现状 | `docs/spec/ui/ui.md:3695-3712` | 已读 |
| `/users/me` 组织段契约 | `backend/handlers/user_staff.go:1935-1987`；`docs/spec/api/api.md:726-727` | 已读（`tenant_name` 员工上下文恒输出、解析不到为 `""`；`site_name` 未命中且唯一 active 站点回退） |
| 移动端徽标口径 | `frontend-mobile/src/utils/identity.js:53-86`（`formatOrgIdentity` / `identityBadgeText`） | 已读（同分隔符 ` · `、缺段省略） |
| PC 现有身份渲染 | `frontend-pc/src/App.jsx:297-322,698-712`；`frontend-pc/src/utils/businessRole.js:80-97` | 已读 |
| 测试栈 | `frontend-pc/package.json`（无 test 脚本）；`frontend-pc/src/utils/businessRole.test.js`（node --test 先例） | 已读 |

**差异核对与损坏输入拒绝**

- 缺组织段时输出前导/尾随 ` · ` → R1 `ID_NO_LEAD_TRAIL=0` 红；
- 组织段不是来自 `/users/me`（本地猜）→ R2 `PC_ME_TENANT`/`PC_ME_SITE` 红；
- 文档保留旧格式 → R4 红。

**工具预检**

- R1/R2 需 Node 22（`node --test`）；R3 `npm run build`（`frontend-pc`）；R4 `grep/awk`。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 组织段双段 | `{姓名} · {商户名} · {网点名} · {身份标签}`（与 §2.5a 一致；Owner 2026-12-15 裁定） | architect | 本计划 accept | 只显示网点段 → 与「我的」页口径漂移 |
| D-2 PC 文案 owner | 新增 `frontend-pc/src/utils/identity.js` 纯函数，`App.jsx` 只消费 | architect | 本计划 accept | 页面里散落拼接 → 审计判漂移 |
| D-3 后端零改动 | 复用 `GET /api/users/me` 的 `tenant_name`/`site_name`/`business_role`；不加字段 | architect | 本计划 accept | 若要求后端组合 label → API 契约变更，回 Architect |
| D-4 切组织刷新假设 | 切组织 = 重新登录 → App 重新挂载并拉 `/users/me`；不加订阅/刷新逻辑 | architect | 本计划 accept | 若出现站内切换入口 → 另立 |
| D-5 单组织/平台管理员 | 单组织照常显示组织段；无组织上下文省略组织段，仅 `姓名 · 身份标签` | architect | 本计划 accept | 不省略 → 出现多余 ` · ` 即 R1 红 |
| D-6 **UI 静态豁免** | PC 无 jsdom/vitest；R2 用源码结构断言 + ESLint，Architect 豁免（owner static exemption，沿用 #3428 先例） | architect | 本计划 accept | 要求 render 证据 → 另立 PC 测试栈 |
| D-7 全量 gate 归属 | `Gate Scope: local` + `Gate-Board: #2450`；行级只跑定向检查 | architect | 本计划 accept | #2450 关闭 → 重确认看板 |
| D-8 核心文档 | 含 `## Core Update`（`docs/spec/ui/ui.md` §三）；实现前先改文档 | architect | 本计划 accept | 文档未同步 → R4 红 |
| D-9 未识别标签 | selector `WARN:CHECK_UNKNOWN_TAG frontend` 已登记 | architect | 本计划 accept | — |

## Out of Scope

- 后端任何接口/模型/迁移改动；
- 移动端（H5/weapp）顶栏或身份徽标改动；
- PC 顶栏增加组织切换器/站内切换入口；
- 修改 `docs/spec/ui/ui.md` 其它章节；`docs/spec/api/api.md` 契约已存在无需改。

### Workload

- Size: S
- Basis: 2 个新 PC 文件（`utils/identity.js` + 单测）+ `App.jsx` 2 处小改 + 1 个 PC 接线测试 + 1 个 verify 脚本 + 1 份文档章节 + 4 条证据行；无后端/迁移/API
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-pc/src/utils/identity.js`
- `frontend-pc/src/utils/identity.test.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/tests/topbarIdentity-3157.test.mjs`
- `scripts/verify-3157.sh`
- `docs/spec/ui/ui.md`

证据与簿记：

- `docs/evidence/3157/plan.md`
- `docs/evidence/3157/R1-identity-unit.txt`
- `docs/evidence/3157/R2-pc-wiring.txt`
- `docs/evidence/3157/R3-pc-build.txt`
- `docs/evidence/3157/R4-docs.txt`
- `docs/evidence/3157/evidence.json`
- `docs/evidence/3157/pre-ready-3157.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3157.sh r1`（纯函数）/ `r2`（PC 接线+ESLint）/ `r3`（PC 构建）/ `r4`（文档）。
- 受影响命令（P4）：`bash scripts/verify-3157.sh r1`、`bash scripts/verify-3157.sh r2`、`bash scripts/verify-3157.sh r3`、`bash scripts/verify-3157.sh r4`。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3157 --summary-file tmp/pre-ready-3157-summary.md --changed-files tmp/pre-ready-3157-changed.txt --evidence-file docs/evidence/3157/evidence.json --report docs/evidence/3157/pre-ready-3157.json`
- 全量：本单零 Go 改动；全量前端构建由 Gate-Board #2450 波次承担（D-7），本单行级执行一次 `frontend-pc` 构建作验收（R3）。

*Model: DeepSeek V4.1 Flash 1214*

