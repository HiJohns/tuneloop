## Accepted Plan (Rev 1)

Issue: #3816 — [UX][PC] 商户管理：商户详情/创建表单展示在列表下方，与网点管理/人员管理惯例不一致
Checks-Index: v1
Tags: enhancement

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement" --files "frontend-pc/src/pages/MerchantManagement.jsx,frontend-pc/src/utils/merchantView.js,frontend-pc/tests/merchantNavigation-3816.test.mjs,scripts/verify-3816-ui.mjs,scripts/verify-3816.sh,docs/spec/ui/ui.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`（非内置 tag，按增强类前端 UX 任务处理；不打开未选中模块）。`WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`；未选模块内联最小覆盖：前端流程可达性由 R1/R2 真实 headless Chromium DOM 断言（列表→详情/创建/编辑→返回）承担；i18n/文案沿用既有中文常量；无新增 section/locale/export，不触发 presentation-contract；core-doc-check 内联见 `## Core Update`。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `selector` / `plan-lint.sh`），未运行 `node` / `npm` / `eslint` / `vite build` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`；已按规则读取 `docs/blog.md`（及 `docs/en/blog.md`）以恢复近期上下文，无与 #3816 冲突的既有结论。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md`（商户管理信息架构：独立详情/创建/编辑视图、列表表格不残留、返回保留分页、深链加载；既有 CRUD/分账/成员语义不变），详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e2e160b8`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | 同一页面始终渲染列表 `Card` + `Table`，随后在 `marginTop: 24` 下渲染 `renderDetail()` 或 `renderForm()`；因此 `/merchants/:id` 与 `/merchants/new` 上列表表格仍留在页面上方 | `frontend-pc/src/pages/MerchantManagement.jsx:733-789` | 本 Issue 根因（详情/表单塞在表格下方） |
| F2 | 路由已注册：`/merchants`（列表）、`/merchants/:id`（详情/编辑 `?mode=edit`）、`/merchants/new`（创建）；`App.jsx` 已有面包屑与页标题 `/merchants/:id` = 商户详情、`/merchants/new` = 创建商户 | `frontend-pc/src/App.jsx:561-563,586-590,763-766` | URL 定位已存在，缺独立视图渲染 |
| F3 | 列表分页 `page`/`pageSize` 仅存于组件 `useState`，不写入 URL；从列表进入详情后返回 `/merchants` 会重置到第 1 页 | `frontend-pc/src/pages/MerchantManagement.jsx:52-54,61-63,262-271,742-779` | 返回列表不保留分页 |
| F4 | 详情/编辑仅从当前页 `merchants` 数组查找目标商户；深链 `/merchants/:id` 且目标不在当前页时会落到 `Empty description="请点击左侧商户查看详情"`（错误向导），未调用既有 `GET /api/merchants/:id` | `frontend-pc/src/pages/MerchantManagement.jsx:70-95,496-498`；`backend/main.go:477` | URL 可定位不完整（深链/跨页） |
| F5 | 其它管理页惯例：人员管理用弹窗详情，网点管理用独立详情/表单视图；Issue 明确允许路由/全屏卡片/抽屉，并建议 `/merchants/:id` 与 `/merchants/new` | Issue #3816 body；`frontend-pc/src/pages/System/UserManagement.jsx`、`frontend-pc/src/pages/SiteManagement.jsx:400-480` | Architect 定向：沿用既有路由做独立全屏视图（列表视图不残留） |
| F6 | 既有前端接线守卫锁定 #2841/#3319/#3330/#3636/#3781 行为：`resp.code !== 20000` 恰好 2 处、`reportSubmitFailure` 命中窗口含 `await fetchMerchants({ page: 1 })` 与 `setPage(1)`、提示节点跨 viewMode 常驻、分账控件接线等 | `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`、`createOutcomeWiring-3319.test.mjs`、`operationOutcomeWiring-3330.test.mjs`、`merchantDeleteFailure-3636.test.mjs`、`settlementWiring-3781.test.mjs` | 重构布局时不得破坏既有断言（须回归全绿） |
| F7 | `ui.md` 商户管理章节记录分账/成员/创建失败核对等功能，但未记录列表/详情/创建视图的信息架构与会话返回规则 | `docs/spec/ui/ui.md:3901-3943` | 核心文档需同步明确新 IA |
| F8 | 商户管理员（`businessRole=merchant_admin`）视角：列表隐藏「创建商户」，详情默认「所有人」Tab、隐藏删除/编辑基本信息/分账配置；`/merchants/new` 路由仍平台专属 | `frontend-pc/src/pages/MerchantManagement.jsx:42-46,510-511,580-590,634-636`；`frontend-pc/src/config/menuPermissions.test.js:42-49` | 独立视图迁移须保持权限/默认 Tab/写操作隐藏语义 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 点击商户/创建商户进入明确独立视图，不再把详情/表单塞在列表表格下方 | D1 路由驱动 `resolveMerchantView`：`/merchants` 只渲染列表 Card+Table；`/merchants/:id` 只渲染详情；`/merchants/new` 只渲染创建表单；`/merchants/:id?mode=edit` 只渲染编辑表单；非列表视图不渲染列表 Table（R1/R2 DOM 断言） |
| 返回列表后保留原分页/筛选（如适用） | D2 列表分页 `page`/`pageSize` 同步到 URL query（`/merchants?page=2&pageSize=20`）；进入详情/创建/编辑时转发分页 query；详情「返回列表」/创建「取消」导航回带分页 query 的列表并恢复分页；当前页面无筛选控件（如适用 = 不适用），不为本单新增筛选（R1/R2/R3） |
| 不改变现有商户 CRUD/分账/成员功能语义（#3781 等保持） | D4 保留全部既有 handler/状态/提示：#2841 成功码/提示、#3319/#3330 失败核对与持久提示、#3781 分账 InputNumber/开关、#2546/#3810 成员与权限门控、删除/创建/分账 API 与导航语义不变；R3 回归既有 5 个测试文件 + R1/R2 DOM 验证成员/删除入口（R3/R1） |
| URL 可定位（`/merchants/:id`、`/merchants/new`），列表不残留 | D1 独立视图 + D3 深链：详情/编辑目标不在当前页时调用既有 `GET /api/merchants/:id` 加载；不存在显示「未找到该商户」，不再显示「请点击左侧商户查看详情」；R1 DOM 含深链/未找到断言 |
| 与网点管理、人员管理等页面布局/返回交互一致 | D1 采用既有路由独立视图（面包屑已由 `App.jsx` 提供），详情顶栏与表单提供明确返回/取消按钮；列表未进入详情时保持现有分页/创建入口；R1/R2 DOM |
| 截图/录屏 + 路由断言 | R1/R2 使用真实 headless Chromium DOM（esbuild bundle 真实 `MerchantManagement.jsx` + mock API）断言 URL pathname+search、DOM 可见性（列表 Table、详情标题、表单标题、返回按钮）、无 JS 错误；不依赖人工截图 |

## 变更设计（实现前锁定）

### D1 路由驱动独立视图（`frontend-pc/src/utils/merchantView.js` + `frontend-pc/src/pages/MerchantManagement.jsx`）

- 新增纯函数模块 `frontend-pc/src/utils/merchantView.js`（无 React 依赖，`node --test` 可测）：
  - `resolveMerchantView(pathname, search)`：返回 `'create'`（`/merchants/new`）、`'edit'`（`/merchants/:id` 且 `mode=edit`）、`'detail'`（`/merchants/:id`）、`'list'`（其余 `/merchants`）；未知路径按 `'list'` 兜底；
  - `parseListPagination(search)`：仅接受正整数 `page`/`pageSize`（非法/缺失/非数字回退 1 / 20，不抛错）；
  - `buildListSearch({ page, pageSize })`：默认 1/20 返回空串（列表 URL 保持 `/merchants`），否则返回规范化 `?page=N&pageSize=M`；
  - `merchantListPath(search)` → `/merchants` + 规范化分页 query；
  - `merchantDetailPath(id, search)` → `/merchants/<id>` + 规范化分页 query；
  - `merchantEditPath(id, search)` → `/merchants/<id>?mode=edit` + 分页参数（保留 `mode=edit`）；
  - `merchantCreatePath(search)` → `/merchants/new` + 规范化分页 query。
- `MerchantManagement.jsx` 以 `resolveMerchantView(location.pathname, location.search)` 派生视图：
  - 仅 `view === 'list'` 渲染列表 `Card title="商户管理"` + `Table`；
  - `view === 'detail'` 仅渲染详情（`renderDetail`），列表 Table 不渲染；
  - `view === 'create'` / `'edit'` 仅渲染表单（`renderForm`），列表 Table 不渲染；
  - 页面级持久提示（`merchant-create-outcome` / `merchant-operation-outcome`）保持跨视图常驻（现有测试锚点 `message={createOutcome.text}` 不变）；
  - 详情顶栏新增「返回列表」按钮（`data-testid="merchant-back-to-list"`），点击调用 `navigate(merchantListPath(location.search))`；表单保留「取消」按钮（create → 列表分页路径；edit → 详情路径 `merchantDetailPath(id, location.search)`）。
- 列表行点击/商户名按钮/「创建商户」/「编辑基本信息」改用上述路径构造函数转发当前列表分页 query（不再用裸 `'/merchants/' + id`）；`App.jsx` 路由/面包屑/权限门控不改。

### D2 列表分页与 URL 同步（`MerchantManagement.jsx`）

- 初始化 `page`/`pageSize` 从 `parseListPagination(location.search)` 读取；监听 `location.search`（当 `view === 'list'`）同步 state（浏览器前进/后退/直接打开 `/merchants?page=2` 恢复页码）。
- 分页 `Table.pagination.onChange`：`setPage(p)` / `setPageSize(ps)` 并 `navigate({ pathname: '/merchants', search: buildListSearch({ page: p, pageSize: ps }) }, { replace: true })`；`fetchMerchants` 的 `useEffect([page, pageSize])` 保持现有行为。
- 既有 `reportSubmitFailure` 命中同名时仍调用 `await fetchMerchants({ page: 1 })` 并 `setPage(1)`（保持 #3319 接线断言；同时将 URL 规范化回列表第 1 页：`navigate({ pathname: '/merchants', search: buildListSearch({ page: 1, pageSize }) }, { replace: true })`）。
- 进入详情/创建/编辑：`navigate(merchantDetailPath(record.id, location.search))` / `navigate(merchantCreatePath(location.search))` / `navigate(merchantEditPath(record.id, location.search))`；从详情点击编辑时转发分页 query；从编辑/创建返回后列表恢复对应页。
- 当前列表无搜索/筛选控件，故本单不新增筛选；未来新增筛选时沿用同一 URL query 规范化路径（在 `Out of Scope` 声明）。

### D3 深链加载与空态（`MerchantManagement.jsx`）

- 当 `view === 'detail'` 或 `'edit'` 且有 `id` 且当前 `merchants` 数组找不到目标商户时，调用既有 `GET /api/merchants/:id` 加载单条（复用 `api.get`，响应 `code === 20000` 且 `data` 有效）：
  - 加载中显示 `Spin`（或等价 loading，不渲染列表 Table）；
  - 命中：填充 `selectedMerchant`（edit 同时 `form.setFieldsValue(record)` + `setMerchantType(record.merchant_type || 'full')`）；
  - 失败/不存在（非 20000 或请求异常）：显示 `Empty`/`Result` 文案「未找到该商户」，`data-testid="merchant-detail-not-found"`；不再显示旧文案「请点击左侧商户查看详情」；
  - 请求错误不得静默吞错（`console.error` 留痕 + 页面可读提示；不改变既有 `userFacingErrorMessage` 语义）。
- 若当前页列表已包含目标商户（常规点击路径），保持同步填充，不额外发起多余请求（避免影响既有 mock 测试断言）。

### D4 既有功能语义保持（`MerchantManagement.jsx` 不回归）

- 不修改 API 端点、请求体/响应处理、成功/失败判定：`handleSubmit` 仍用 `isBusinessSuccess(resp)`；`handleDelete` 与 `saveSettlement` 的 `resp.code !== 20000` 仍恰好 2 处；`reportSubmitFailure`/`reportDeleteFailure`/`reportSettlementFailure` 及 `createOutcome`/`operationOutcome` 持久提示节点保留。
- 创建/编辑成功后的既有跳转语义保持（`setViewMode('detail')`、`fetchMerchants()`、`navigate('/merchants')` → 列表视图）；不改变 #2841/#3319/#3330/#3636/#3781 的验收合同。
- 商户管理员（`businessRole=merchant_admin`）：列表不显示「创建商户」；详情默认 `members` Tab、隐藏删除/编辑基本信息/分账配置；`/merchants/new` 仍由 `ProtectedRoute` 平台专属门控（菜单权限测试不变）。
- 不改变分账配置 Tab、成员管理组件、删除确认弹窗、消息文案与超时语义。

### D5 核心文档同步（Core Update，详见下节）

- `docs/spec/ui/ui.md` 商户管理章节补充「信息架构（#3816）」：独立视图路由、列表表格不残留、返回保留分页、深链加载与新空态文案、既有功能语义不变。

## Core Update

[Core Update Required] —— 同步核心文档 `docs/spec/ui/ui.md` 的商户管理信息架构。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 商户管理章节仅描述创建表单/分账/成员/创建失败核对等功能，未定义列表与详情/表单的信息架构、返回分页与深链行为 | 在「商户管理 (`/merchants`)」条目下新增 `#3816` 信息架构说明：① `/merchants` 仅展示列表表格，点击商户名/行进入独立详情视图 `/merchants/:id`，点击「创建商户」进入独立创建视图 `/merchants/new`，编辑进入 `/merchants/:id?mode=edit`，**不再将详情/创建表单置于列表表格下方**（列表表格不残留）；② 详情提供「返回列表」、创建/编辑提供「取消」，返回列表时保留 `page`/`pageSize` 分页 query；③ 深链 `/merchants/:id`（目标不在当前页）经 `GET /api/merchants/:id` 加载，不存在显示「未找到该商户」（不再显示「请点击左侧商户查看详情」）；④ 商户 CRUD/分账/成员权限与写操作语义不变 | 旧 UI 规格未覆盖布局惯例，历史实现把详情/表单塞在表格下方造成「点击无响应」误判；文档需锁定新 IA 供实现/审计一致验收 |

## Input Truth & Tool Preflight

- **Source of truth（代码为据）**：
  1. 页面实现与现有渲染结构：`frontend-pc/src/pages/MerchantManagement.jsx:1-791`（重点 38-95、239-283、420-500、600-791）；
  2. 路由/面包屑/权限：`frontend-pc/src/App.jsx:396,506-513,561-563,586-590,763-766`；`frontend-pc/src/config/menuPermissions.js:161`；`frontend-pc/src/config/menuPermissions.test.js:42-49`；
  3. 后端既有单条读取端点：`backend/main.go:477`（`GET /api/merchants/:id`，`RequireSysPermOrRole(SysPermTenantView, merchant_admin)`）；列表端点 `GET /api/merchants`（`backend/main.go:476`）；
  4. 既有前端测试/接线守卫：`frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`、`createOutcomeWiring-3319.test.mjs`、`operationOutcomeWiring-3330.test.mjs`、`merchantDeleteFailure-3636.test.mjs`、`settlementWiring-3781.test.mjs`；
  5. 文档口径：`docs/spec/ui/ui.md:3901-3943` 商户管理章节；Issue #3816 body（Owner 验收反馈 2026-12-30）。
- **差异/基线核对（只读）**：`rg -n "renderDetail|renderForm|viewMode|onRow|navigate\\('/merchants" frontend-pc/src/pages/MerchantManagement.jsx`；`rg -n "/merchants" frontend-pc/src/App.jsx`；`rg -n "请点击左侧商户查看详情" frontend-pc/src/pages/MerchantManagement.jsx`；已确认无其他 PC 页面复用 `MerchantManagement` 组件（`rg -n "MerchantManagement" frontend-pc/src` 仅 `App.jsx` 导入与路由）。
- **损坏输入拒绝规则**：
  1. 非法分页 query（`page=0` / `page=abc` / `pageSize=-5` 等）→ `parseListPagination` 回退默认 1/20，不抛错、不发起负页码请求；
  2. 深链目标不存在 / 接口失败 → 展示「未找到该商户」，不渲染空详情、不写任何本地存储、不静默吞错（控制台留痕）；
  3. 非列表视图若渲染出 `.ant-table`（列表 Table 残留）→ R1/R2 判红；
  4. 返回列表丢失 `page`/`pageSize` → R1/R2 判红；
  5. 既有 `resp.code !== 20000` 计数偏离 2、`setPage(1)` 缺失或 `createOutcome` 提示节点缺失 → R3 回归判红。
- **工具盲区 & preflight**：
  1. `frontend-pc` 无 jsdom/@testing-library/vitest：R1/R2 使用 headless Chromium 真实 DOM（esbuild bundle 真实 `MerchantManagement.jsx` + `merchantView.js` + mock fetch + MemoryRouter），不以 `build exit 0` 或源码 grep 代替；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2；Node v22 缺失 exit 2；
  2. R3 使用 Node 22 `node --test` 跑新纯函数/接线守卫测试 + 既有 5 个商户相关测试回归（无外部依赖）；R5 使用 Node 22 ESLint + `vite build`；
  3. 重命令（Chromium/ESLint/build）在 `/work` 经 `heavy-run.sh --scope host` 单条持锁；本轮 `/analyze` 未执行；
  4. 证据产物首行 provenance（`dirty=false`）由 `verify_lib_provenance` 生成，末行 `RESULT: PASS` 由 `verify_lib_finish` 对账生成；所有 token 唯一源为本计划 `## Evidence Contract`；
  5. 未选中的检查模块按头部 `WARN:CHECK_CAP dropped=...` 内联覆盖，不打开未选中文件；不涉及数据库迁移/模型/API 契约变更。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 独立详情视图 + 返回保留分页 + 深链加载 + 商户管理员视角 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/merchantView.js`、`scripts/verify-3816-ui.mjs` | `bash scripts/verify-3816.sh r1`（真实 DOM：MemoryRouter `/merchants?page=2&pageSize=20` → 点击商户行 → `/merchants/:id`；深链 `/merchants/m2`；不存在 `/merchants/missing`；`merchant_admin` 详情） | 平台管理员列表第 2 页点击商户；直接打开深链目标不在第 1 页；目标不存在；商户管理员打开详情 | PC（headless Chromium 真实 DOM） | 列表页可见表格；点击后 URL `/merchants/m1?page=2&pageSize=20` 且 DOM 无 `.ant-table`、详情商户名可见；点击「返回列表」URL 恢复 `/merchants?page=2&pageSize=20` 且表格可见并保持第 2 页；深链经单条读取接口 `GET /api/merchants/:id` 加载详情且无表格；不存在显示「未找到该商户」且无旧提示；商户管理员详情默认「所有人」Tab 且列表无「创建商户」；无 JS 错误 | `bash scripts/verify-3816.sh r1` → `docs/evidence/3816/R1-pc-detail-view.txt` |
| R2 独立创建/编辑表单视图 + 取消返回 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/merchantView.js`、`scripts/verify-3816-ui.mjs` | `bash scripts/verify-3816.sh r2`（真实 DOM：`/merchants?page=2&pageSize=20` 点击「创建商户」；创建表单取消；详情点击「编辑基本信息」；编辑取消） | 平台管理员点击创建商户；创建表单点击取消；详情点击编辑基本信息；编辑表单点击取消 | PC（headless Chromium 真实 DOM） | 点击创建后 URL `/merchants/new?page=2&pageSize=20` 且无 `.ant-table`、「创建商户」表单标题可见；取消后回到 `/merchants?page=2&pageSize=20` 且列表表格可见；点击编辑后 URL `/merchants/m1?mode=edit&page=2&pageSize=20` 且无 `.ant-table`、标题含「编辑商户：」；编辑取消回到 `/merchants/m1?page=2&pageSize=20` 独立详情且无表格；无 JS 错误 | `bash scripts/verify-3816.sh r2` → `docs/evidence/3816/R2-pc-form-view.txt` |
| R3 视图纯函数/接线守卫 + 既有商户测试回归 | `frontend-pc/src/utils/merchantView.js`、`frontend-pc/tests/merchantNavigation-3816.test.mjs`、`frontend-pc/src/pages/MerchantManagement.jsx` | `bash scripts/verify-3816.sh r3`（Node 22 `node --test`：新测试 + 既有 2841/3319/3330/3636/3781 回归） | `resolveMerchantView` 四态/未知路径；`parseListPagination` 合法/非法；`buildListSearch` 默认/非默认；路径构造保留分页 query；页面源码接线（非列表不渲染 Table、返回按钮、深链 GET、`resp.code !== 20000` 计数=2、`setPage(1)` 保留）；注入旧形态负例必须判红 | PC（Node 纯函数 + 源码接线守卫） | 四路由映射正确；非法分页回退 1/20；分页 query 规范化且详情/创建/编辑路径转发；接线守卫全真且旧形态负例判红；既有 5 个商户测试文件全部 exit 0 | `bash scripts/verify-3816.sh r3` → `docs/evidence/3816/R3-frontend-unit.txt` |
| R4 核心文档 ui.md 信息架构同步 | `docs/spec/ui/ui.md` | `bash scripts/verify-3816.sh r4`（只读静态断言） | 修后工作树 | 文档（静态） | ui.md 商户管理章节含 `#3816` 信息架构段落：`独立详情视图`/`独立创建视图`、`/merchants/:id`、`/merchants/new`、`/merchants/:id?mode=edit`、`返回列表`、`保留`分页、`不再将详情/创建表单置于列表表格下方`、`未找到该商户`、`GET /api/merchants/:id`；旧布局描述不存在 | `bash scripts/verify-3816.sh r4` → `docs/evidence/3816/R4-docs.txt` |
| R5 改动文件 ESLint + PC 生产构建 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/merchantView.js` | `bash scripts/verify-3816.sh r5`（Node 22 ESLint + `vite build`，经 heavy-run） | fix commit 后干净工作树 | PC（lint + build） | ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且 `frontend-pc/dist/index.html` 存在 | `bash scripts/verify-3816.sh r5` → `docs/evidence/3816/R5-lint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | e2e | 真实 headless Chromium DOM 渲染与点击/路由/可见性断言（含无 JS 错误） |
| R2 | e2e | 真实 headless Chromium DOM 渲染与创建/编辑/取消交互断言（含无 JS 错误） |
| R3 | static | Node 22 纯函数 `node --test` + 源码接线结构断言 + 既有商户测试回归 |
| R4 | static | 只读文档静态断言（核心文档 ui.md） |
| R5 | static | Node 22 ESLint + `frontend-pc` 生产构建（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | esbuild 真实页面 bundle + headless Chromium；mock 列表接口 `GET /api/merchants`（page=2 返回 m1，total 21）、单条接口 `GET /api/merchants/:id`（m2 返回 m2，missing 返回 40400）；`localStorage` 平台管理员 vs `merchant_admin`；交互序列：列表第 2 页→点击 m1→返回列表；深链 m2；深链 missing；商户管理员详情 | `bash scripts/verify-3816.sh r1` | `docs/evidence/3816/R1-pc-detail-view.txt`（文本：provenance + token + RESULT） |
| R2 | esbuild 真实页面 bundle + headless Chromium；mock 列表接口 `GET /api/merchants`（page=2 返回 m1）、单条接口 `GET /api/merchants/:id`（m1 返回 m1）；交互序列：列表→点击「创建商户」→取消；列表→点击 m1 详情→「编辑基本信息」→取消 | `bash scripts/verify-3816.sh r2` | `docs/evidence/3816/R2-pc-form-view.txt`（文本） |
| R3 | 真实 `merchantView.js` 边界用例（四态/非法分页/路径构造）、真实页面源码 + 注入旧布局负例、既有 5 个商户测试文件 | `bash scripts/verify-3816.sh r3` | `docs/evidence/3816/R3-frontend-unit.txt`（文本） |
| R4 | 修后 `docs/spec/ui/ui.md` 商户管理章节 | `bash scripts/verify-3816.sh r4` | `docs/evidence/3816/R4-docs.txt`（文本） |
| R5 | 修后 `MerchantManagement.jsx` / `merchantView.js` + Node 22 + frontend-pc 依赖 | `bash scripts/verify-3816.sh r5`（ESLint + vite build，经 heavy-run） | `docs/evidence/3816/R5-lint-build.txt`（文本） |

### Assertions

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3816`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3816 --dir docs/evidence/3816` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：列表第 2 页有表格；点击 m1 后 URL 为 `/merchants/m1?page=2&pageSize=20`、DOM 无 `.ant-table`、详情含 m1 名称；「返回列表」后 URL `/merchants?page=2&pageSize=20` 且列表表格恢复且 Table 当前页为 2；深链 `/merchants/m2` 触发单条读取接口 `GET /api/merchants/:id` 并显示 m2、无表格；`/merchants/missing` 显示「未找到该商户」且无「请点击左侧商户查看详情」；`merchant_admin` 详情默认「所有人」Tab 且列表无「创建商户」；无 JS 错误。
- **R2**：创建按钮后 URL `/merchants/new?page=2&pageSize=20`、DOM 无 `.ant-table`、表单标题「创建商户」可见；取消后回到 `/merchants?page=2&pageSize=20` 且列表表格可见；详情点击「编辑基本信息」后 URL 含 `mode=edit` 与 `page=2&pageSize=20`、无 `.ant-table`、标题含「编辑商户：」；取消后回到独立详情 `/merchants/m1?page=2&pageSize=20` 且无表格；无 JS 错误。
- **R3**：`resolveMerchantView` 四态与未知路径；`parseListPagination` 非法回退 1/20；`buildListSearch` 默认空串/非默认规范化；`merchantListPath`/`merchantDetailPath`/`merchantEditPath`/`merchantCreatePath` 保留分页；页面源码接线守卫全真，注入旧形态负例判红；既有 2841/3319/3330/3636/3781 测试全部 exit 0。
- **R4**：ui.md 含 `#3816` 与独立详情/创建/编辑路由、列表表格不残留、返回列表保留分页、深链 `GET /api/merchants/:id`、新空态「未找到该商户」；不含旧布局表述。
- **R5**：ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且 `frontend-pc/dist/index.html` 存在。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → pre-ready P20 判红（本单不跑全量套件；全量由批次 gate 承担）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3816.sh r1` | `docs/evidence/3816/R1-pc-detail-view.txt` | exit 0；首行 provenance；`R1_UI_EXIT=0` `R1_LIST_TABLE_PRESENT=1` `R1_DETAIL_URL=1` `R1_DETAIL_NO_LIST_TABLE=1` `R1_DETAIL_NAME_VISIBLE=1` `R1_BACK_RESTORES_PAGE=1` `R1_DEEP_LINK_FETCHED=1` `R1_NOT_FOUND_STATE=1` `R1_MA_DETAIL_MEMBERS_TAB=1` `R1_MA_CREATE_HIDDEN=1` `R1_NO_JS_ERRORS=1`；末行 `RESULT: PASS` | 11 个 token 取断言列值 | 详情仍在表格下方（`.ant-table` 存在）→ `R1_DETAIL_NO_LIST_TABLE=0`；未跳转 URL → `R1_DETAIL_URL=0`；返回丢分页 → `R1_BACK_RESTORES_PAGE=0`；深链未调 `GET /api/merchants/:id` 或仍显旧提示 → `R1_DEEP_LINK_FETCHED=0`/`R1_NOT_FOUND_STATE=0`；商户管理员可见创建按钮/未落所有人 Tab → 对应 token 归零；Chromium 缺失或 JS 错误 → `R1_UI_EXIT` 非 0/`R1_NO_JS_ERRORS=0` | dev |
| R2 | `bash scripts/verify-3816.sh r2` | `docs/evidence/3816/R2-pc-form-view.txt` | exit 0；首行 provenance；`R2_UI_EXIT=0` `R2_CREATE_URL=1` `R2_CREATE_NO_LIST_TABLE=1` `R2_CREATE_FORM_VISIBLE=1` `R2_CREATE_CANCEL_RESTORES_PAGE=1` `R2_EDIT_URL=1` `R2_EDIT_NO_LIST_TABLE=1` `R2_EDIT_FORM_VISIBLE=1` `R2_EDIT_CANCEL_TO_DETAIL=1` `R2_NO_JS_ERRORS=1`；末行 `RESULT: PASS` | 10 个 token 取断言列值 | 创建表单仍在表格下方 → `R2_CREATE_NO_LIST_TABLE=0`；未跳 `/merchants/new` → `R2_CREATE_URL=0`；取消丢分页 → `R2_CREATE_CANCEL_RESTORES_PAGE=0`；编辑未跳 `mode=edit` 或仍残留表格 → `R2_EDIT_URL=0`/`R2_EDIT_NO_LIST_TABLE=0`；编辑取消未回详情 → `R2_EDIT_CANCEL_TO_DETAIL=0`；Chromium 缺失或 JS 错误 → `R2_UI_EXIT` 非 0/`R2_NO_JS_ERRORS=0` | dev |
| R3 | `bash scripts/verify-3816.sh r3` | `docs/evidence/3816/R3-frontend-unit.txt` | exit 0；首行 provenance；`R3_NODE_TEST_EXIT=0` `R3_VIEW_RESOLVE=1` `R3_LIST_QUERY_PRESERVE=1` `R3_WIRING_GUARDS=1` `R3_NEGATIVE_GUARD=1` `R3_REGRESSION_2841_EXIT=0` `R3_REGRESSION_3319_EXIT=0` `R3_REGRESSION_3330_EXIT=0` `R3_REGRESSION_3636_EXIT=0` `R3_REGRESSION_3781_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 取断言列值 | 路由映射错误/非法分页不兜底 → `R3_VIEW_RESOLVE=0`/`R3_LIST_QUERY_PRESERVE=0`；页面未接独立视图或负例未判红 → `R3_WIRING_GUARDS=0`/`R3_NEGATIVE_GUARD=0`；既有 2841/3319/3330/3636/3781 任一回归失败 → 对应 `*_EXIT` 非 0；Node 测试失败 → `R3_NODE_TEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3816.sh r4` | `docs/evidence/3816/R4-docs.txt` | exit 0；首行 provenance；`R4_DOC_AUDIT_EXIT=0` `R4_UI_INDEPENDENT_VIEW=1` `R4_UI_ROUTES=1` `R4_UI_BACK_PRESERVE_PAGE=1` `R4_UI_OLD_LAYOUT_ABSENT=1`；末行 `RESULT: PASS` | 5 个 token 取断言列值 | ui.md 未写独立视图/路由/返回保留分页/旧布局禁止 → 对应 token 归零；文档审计异常 → `R4_DOC_AUDIT_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3816.sh r5` | `docs/evidence/3816/R5-lint-build.txt` | exit 0；首行 provenance；`R5_ESLINT_ERRORS=0` `R5_ESLINT_EXIT=0` `R5_BUILD_EXIT=0` `R5_BUILD_INDEX=1`；末行 `RESULT: PASS` | 4 个 token 取断言列值 | eslint errorCount>0 或 exit 非 0 → 对应 token 失配；vite build 非 0 或缺 `dist/index.html` → `R5_BUILD_EXIT`/`R5_BUILD_INDEX` 失配 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3816/R1-pc-detail-view.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3816/R2-pc-form-view.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3816/R3-frontend-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3816/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3816/R5-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | **独立视图形态 = 既有路由的全屏独立视图**（不是抽屉/弹窗）：`/merchants` 仅列表；`/merchants/:id` 仅详情；`/merchants/new` 仅创建表单；`/merchants/:id?mode=edit` 仅编辑表单。非列表视图不渲染列表 Table；复用 `App.jsx` 既有面包屑/页标题 | Architect 已锁定（Issue #3816 建议 `/merchants/:id` 与 `/merchants/new`） |
| D2 | **返回保留分页**：列表 `page`/`pageSize` 同步到 URL query（非默认才带 query），进入详情/创建/编辑时转发；详情「返回列表」/创建「取消」回到带分页 query 的列表；当前无筛选控件，不新增筛选（如适用不适用） | Architect 已锁定 |
| D3 | **深链加载**：目标不在当前页列表时调用既有无新增端点 `GET /api/merchants/:id`；不存在/失败展示「未找到该商户」+ `data-testid="merchant-detail-not-found"`，移除旧提示「请点击左侧商户查看详情」；不静默吞错 | Architect 已锁定 |
| D4 | **既有功能语义零变更**：#2841 成功码/提示、#3319/#3330 失败核对与持久提示、#3781 分账输入/开关、#3636 删除失败文案、#2546/#3810 权限/成员门控与 `resp.code !== 20000` 计数=2、`setPage(1)` 窗口全部保持；不改后端/API/数据库 | Architect 已锁定 |
| D5 | **UI 证据形态**：R1/R2 必须真实 headless Chromium DOM（esbuild bundle 真实页面 + mock API），不以 `build exit 0` 或源码 grep 代替；R3 为 Node 纯函数/接线 + 既有测试回归；Chromium/Node v22 缺失 exit 2 不降级 PASS；R4 为文档静态断言（`evidence_type: static`，UI static exemption：无运行期 UI 行为声称） | Architect 已锁定 |
| D6 | **工作量**：Size M（产品实现 2 文件 + 新测试 1 文件 + 证据脚本 2 文件 + 核心文档 1 文件 + 5 行证据产物/pre-ready gate；无 Go 改动/无迁移/无新端点/无新依赖） | Architect 已锁定 |
| D7 | **检查模块**：Selector 返回 `light-heavy`/`verification-matrix`/`plan-completeness`/`api-path-check`/`frontend-diag`；`WARN:CHECK_UNKNOWN_TAG enhancement` 与 `WARN:CHECK_CAP dropped=...` 已在头部登记，未选模块不打开并作内联最小覆盖 | Architect 已锁定 |
| D8 | **不做跨端**：仅 PC 管理端，不改 `frontend-mobile` / H5 / weapp，不触发 `docs/cases/h5-weapp-differences.md` | Architect 已锁定 |

## Out of Scope

- 不修改后端（Go handler/路由/IAM/数据库模型/migration）与 API 契约；`GET /api/merchants/:id` 已存在，不新增端点。
- 不新增列表搜索/筛选控件或调整查询接口；仅保留既有 `page`/`pageSize` 分页。
- 不改变商户 CRUD、分账配置（#3781）、成员管理/转让（#2546/#3810）、创建/删除/分账失败核对（#3319/#3330）、删除失败文案（#3636）、成功码兼容（#2841）的任何语义或文案。
- 不修改 `frontend-mobile` / H5 / weapp、不修改 `frontend-pc` 之外的前端构建配置、不新增 npm 依赖。
- 不运行全量 `npm run build:weapp` / `go test ./...`（由批次 gate 承担）；不改 `App.jsx` 路由结构/权限门控/面包屑（既有路由已满足）。
- 不修改既有测试文件中与本单无关的断言；不调整分账/成员/权限相关代码。

### Workload

- Size: M
- Basis: 产品实现 2 文件（`MerchantManagement.jsx`、`merchantView.js`）+ 新测试 1 文件 + 证据脚本 2 文件（`verify-3816-ui.mjs`/`verify-3816.sh`）+ 核心文档 1 文件（`ui.md`）+ 5 行证据产物与持久 pre-ready gate；无 migration、无新端点、无新依赖。
- Confidence: high（问题根因与现状 F1-F8 已由源码定位；独立视图形态与 URL 方案与既有路由/面包屑一致；纯函数 + DOM 取证与回归测试有 #3781/#3809 既有模式可复用；无外部依赖阻塞）。

### Files（变更文件清单）

实现：

- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/src/utils/merchantView.js`

文档：

- `docs/spec/ui/ui.md`

测试：

- `frontend-pc/tests/merchantNavigation-3816.test.mjs`
- `scripts/verify-3816-ui.mjs`
- `scripts/verify-3816.sh`

证据产物：

- `docs/evidence/3816/plan.md`
- `docs/evidence/3816/evidence.json`
- `docs/evidence/3816/pre-ready-3816.json`
- `docs/evidence/3816/R1-pc-detail-view.txt`
- `docs/evidence/3816/R2-pc-form-view.txt`
- `docs/evidence/3816/R3-frontend-unit.txt`
- `docs/evidence/3816/R4-docs.txt`
- `docs/evidence/3816/R5-lint-build.txt`

*Model: DeepSeek V4.1 Flash 1214*

