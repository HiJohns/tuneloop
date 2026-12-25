## Accepted Plan (Rev 1)

Issue: #3732 — [Follow-up of #3702][Bug] 员工订单管理搜索栏样式异常，搜索应按订单号头部前缀匹配列表
Checks-Index: v1

Tags: bug, code:js, code:go, ui, api

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui,api" --files "frontend-mobile/src/pages/StaffOrders.jsx,backend/handlers/warehouse.go,backend/handlers/warehouse_order_prefix_3732_test.go,frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx,frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx,scripts/verify-3732.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/evidence/3732/plan.md,docs/evidence/3732/R1-backend-order-prefix.txt,docs/evidence/3732/R2-h5-search-list.txt,docs/evidence/3732/R3-weapp-layout-search.txt,docs/evidence/3732/R4-prefix-pagination.txt,docs/evidence/3732/R5-regression-build.txt,docs/evidence/3732/R6-docs-static.txt,docs/evidence/3732/evidence.json,docs/evidence/3732/pre-ready-3732.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG api`（`api` 不是 checks 模块名；端点表规则按内联步骤执行并登记于 Decision Lock D8）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（本单触达两份核心文档，已读并按 `## Core Update` 同步，R6 静态断言）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` / `render-smoke-check`（R2/R3 用 vitest jsdom 真实 `render(` + `fireEvent` 验证 H5/weapp 搜索与控件样式契约，R5 fresh `build:weapp` + wxml 探针）；`SKIP:CHECK_NOT_SELECTED api-path-check`（沿用既有 `GET /api/warehouse/orders`，不新增路由）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无 section/locale/export 体系变更）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（无新 locale 分支，沿用中文文案）；其余 dropped 模块与本单范围无关，均执行内联最小步骤。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / plan-lint / contract-tokens / api-endpoint-check；未运行 `go build/test`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> * `[Core Update Required]`：本单同步更新核心文档 `docs/spec/ui/ui.md` §3.12 与 `docs/spec/api/api.md` §6.13，详见 `## Core Update`。

## 0. 现状与根因（只读核对，baseline `origin/develop` @ `3fb435d0e`）

| # | 事实 | 位置（可复现） |
|---|------|----------------|
| F1 | 搜索栏位于 `StaffOrders.jsx` Search Bar 区块：行容器 `flex gap-2`，左列 `flex-1 relative` 包 `Input`（`w-full pl-9 pr-3 py-2 bg-zinc-50 rounded-lg text-sm`），右侧「搜索」按钮为 `View`（`px-3 py-2 bg-black rounded-lg flex items-center justify-center flex-shrink-0`）。weapp flex/box-sizing 下左列 `flex-1` 不收缩且 `Input` 默认 content-box 叠加左右 padding 超宽，按钮被挤出/裁切，右侧仅剩黑色圆角弧线（截图中的「多余深色圆弧/阴影」） | `frontend-mobile/src/pages/StaffOrders.jsx:248-276` |
| F2 | `handleSearch` 当前把输入 trim 后直接拼接详情路由：weapp `Taro.navigateTo('/pages-weapp/order-detail/index?id=<输入>')`，H5 `navigate('/staff/orders/<输入>')`；没有触发列表查询（空值直接 return） | `frontend-mobile/src/pages/StaffOrders.jsx:181-189` |
| F3 | 列表请求 URL 由 `buildOrdersUrl(baseUrl, mainTab, subFilter, pageNum)` 生成，仅含 `page/pageSize/status`；`useEffect` 依赖 `[mainTab, subFilter, baseUrl]`，`loadMore` 依赖 `[baseUrl, mainTab, subFilter]`；无搜索关键字状态 | `frontend-mobile/src/pages/StaffOrders.jsx:78-81,112-151,153-179` |
| F4 | 搜索控件为 Taro `Input` + `getInputValue` + `confirmType="search"`/`onConfirm`（weapp）与 `onKeyDown Enter`（H5）；卡片显示 `#{order.id?.slice(0, 8)}`，点击卡片仍进入详情 | `frontend-mobile/src/pages/StaffOrders.jsx:253-268,293-301` |
| F5 | 后端 `GET /api/warehouse/orders` 已支持 `status` CSV（#3699），`keyword` 为 `%keyword%` 同时匹配 `order_no`/`id`/乐器 SN/客户姓名/电话（#1965，PC `WarehouseManagement.jsx` 扫码/搜索依赖该语义，不得改动）；无订单号前缀参数 | `backend/handlers/warehouse.go:73-132`；`frontend-pc/src/pages/WarehouseManagement.jsx:59-74,182` |
| F6 | 订单号可见形态为卡片 `#<id 前 8 位>`（UUID 前缀，例如 `5b...`）；数据库另有业务订单号 `order_no`（`YL<YYYYMMDD>-<NNN>`）；两者都属于订单标识，前缀匹配需覆盖 id 文本与 order_no | `frontend-mobile/src/pages/StaffOrders.jsx:298`；`backend/models/models.go:261,1560-1561` |
| F7 | 既有 #3702 测试断言搜索按钮/Enter/weapp 按钮「进入详情路由」或调用 `Taro.navigateTo`；该语义被本单 Owner 反馈推翻（应返回列表搜索结果，不跳详情） | `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx:107-135,163-175` |
| F8 | 既有员工订单回归测试存在且必须保持通过（不改断言语义）：`staff-orders-scrollx-3476.test.jsx`（chips scrollX）、`staff-orders-pagination-3699.test.jsx`（状态 CSV/分页/竞态/失败重试）、`scroll-pagination-3372.test.jsx`（触底分页） | `frontend-mobile/scripts/page-smoke/` |
| F9 | 核心文档口径冲突：`docs/spec/ui/ui.md` §3.12 写「点击搜索按钮或键盘确认进入详情，空值不跳转」，`docs/spec/api/api.md` §6.13 查询参数无 `order_prefix`，均与本单目标（前缀匹配列表）冲突 | `docs/spec/ui/ui.md:3211`；`docs/spec/api/api.md:4400-4412` |
| F10 | 端点注册：`GET /api/warehouse/orders` 已存在（`backend/main.go:737`），本单仅扩展查询参数，不新增/改路径、方法、权限组、响应包裹结构 | `backend/main.go:737`；`bash scripts/api-endpoint-check.sh --extract` |
| F11 | 既有测试基线：`frontend-mobile/vitest.config.js` 将 `@tarojs/components` alias 到 `src/taro-shim.js`，jsdom 使用 `@testing-library/react` `render(` + `fireEvent`；weapp 分支通过 `Object.defineProperty(env, 'isMiniProgram', ...)` 切换 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx:37-62` |

## 1. Input Truth & Tool Preflight

**Source of truth（唯一权威）**

1. 需求 = Issue #3732 正文两项：搜索栏 weapp/H5 排版正常（无多余深色圆弧/阴影、按钮完整可见可点、不回归空白不跳转）；搜索按订单号头部/前缀匹配列表（如 `5b` 返回全部以 `5b` 开头的订单），不把输入当完整 ID 跳详情，空输入不触发，清空搜索恢复原状态列表，状态筛选与分页协同。
2. 当前前端实现 = `frontend-mobile/src/pages/StaffOrders.jsx`（H5/weapp 共享唯一实现；H5 由 `App-H5.jsx` `/staff/orders` 挂载，weapp 由 `pages-weapp/staff-orders/index.tsx` import；全文件核对如上）。
3. 当前后端接口 = `backend/handlers/warehouse.go:73-132`，`status` CSV + `keyword` 多字段包含匹配；PC 搜索/扫码依赖 `keyword` 语义（`frontend-pc/src/pages/WarehouseManagement.jsx:68-69,182`），不得改动。
4. 订单标识真值 = 列表卡片显示 `orders.id` 前 8 位（UUID），业务订单号字段为 `orders.order_no`（`YL<YYYYMMDD>-<NNN>`）；`order_prefix` 同时匹配 `orders.id::text` 与 `orders.order_no` 的头部（不区分大小写、字面量转义 `%`/`_`/`\`），不匹配中间子串。
5. 既有测试与 runner 契约 = `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`（将被翻转，见 `### 被翻转的既有断言`）；`scripts/verify-3702.sh`、`scripts/verify-3699.sh`、`scripts/verify-lib.sh`（`#3046`：source verify-lib、首行 provenance、末行 `RESULT: PASS|FAIL`、token 唯一源为本文 `### Evidence Contract`）；`scripts/contract-tokens.sh --lint-plan` 校验合同形态。
6. 端点权威表（Endpoint Table Rule）：完整 `METHOD /api/path` 如下，`bash scripts/api-endpoint-check.sh --check docs/evidence/3732/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/warehouse/orders` | `backend/main.go:737`；`bash scripts/api-endpoint-check.sh --extract` 含该行 | 新增查询参数 `order_prefix`（订单号/ID 头部前缀），保留既有 `status`/`keyword` 语义与响应结构；不新增/修改路径、方法、权限组 |

**差异核对 / 损坏输入拒绝规则**

1. 空/纯空白输入：前端不发起搜索请求、不跳转详情；已有激活关键字时清空输入（或空值触发搜索）恢复当前 Tab/子筛原始列表（请求不再带 `order_prefix`）。
2. 前缀匹配严格性：`order_prefix=5b` 不得返回 `a5b...` 这类仅中间包含 `5b` 的订单；`%`/`_`/`\` 作为字面量转义，`order_prefix=%` 不得匹配全量。
3. 大小写：`5B` 与 `5b` 等价（`ILIKE`）；`order_prefix` 同时匹配 `orders.id::text` 前缀与 `orders.order_no` 前缀。
4. `keyword` 兼容：既有 `keyword` 仍为 `%keyword%` 多字段包含匹配（PC 搜索/扫码不变），新增 `order_prefix` 与之独立（同时出现时 AND）。
5. 状态与分页协同：`order_prefix` 与 `status` 同时作用于 `total` 与分页 `list`；前端切换主 Tab/子筛时保留当前激活关键字并携带两者请求；触底加载后续页持续携带同一 `order_prefix`，按 id 去重、不遗漏不重复、页码仅在成功后推进（沿用 #3699 分页状态机）。
6. 不回归：卡片点击仍进入订单详情；扫码 `handleQRScan` 行为不变；空白输入不产生详情导航；搜索不再产生 `Taro.navigateTo` / `/staff/orders/:id` 导航。
7. 布局契约：搜索行/输入容器/输入框/按钮使用显式内联样式：行 `display:flex; alignItems:center; boxSizing:border-box`；输入容器 `flexGrow:1; flexShrink:1; flexBasis:'0%'; minWidth:0; boxSizing:border-box`；输入框 `width:'100%'; height:'40px'; boxSizing:'border-box'`；按钮 `flexShrink:0; height:'40px'; boxSizing:'border-box'; display:flex; alignItems:center; justifyContent:center; 黑底圆角`，避免 weapp content-box/不收缩导致裁切；不新增 weapp 样式禁区类（无 `space-y`/分数类/`active:`/透明度/任意值）。

**Tool Preflight / 盲区**

1. `select-checks.sh --tags "bug,code:js,ui,api"` 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；`WARN:CHECK_UNKNOWN_TAG api` 与 `WARN:CHECK_CAP dropped=...` 登记在 Decision Lock D8；未选中模块不打开，执行内联最小步骤。
2. `frontend-diag`：本单不是 JS 运行时错误/白屏/Console 报错（Issue 为搜索样式与检索语义缺陷），不添加 console 诊断代码；直接以源码定位根因并用真实 `render(` 验证。
3. 布局盲区：jsdom 无 CSS 布局引擎，R3 对实际渲染 DOM 的 inline style 契约做 `render(` + `screen` 断言（输入容器可收缩、输入框 box-sizing、按钮固定高度/不收缩/内联内边距），不主张像素级截图；weapp 真机视觉由验收阶段人工确认（见 Out of Scope）；R5 fresh `build:weapp` + wxml 原生 HTML 探针保证产物无原生标签。
4. R5 构建/ESLint/回归为 heavy 命令（Node 22 + `heavy-run.sh --scope host`）；R1 Go 定向测试与 `go build ./...` 同为 heavy；analyze 阶段不运行。
5. token 唯一源：`### Evidence Contract` 的断言列；runner 以 `scripts/verify-lib.sh` 对账并输出 `RESULT`；新增 `scripts/verify-3732.sh` 列入 Files。

## 2. 变更设计（实现前锁定）

### B1 后端 `backend/handlers/warehouse.go`（`ListOrders`，`GET /api/warehouse/orders`）

- 在 `keyword` 过滤之后、`Count(&total)` 之前新增 `order_prefix` 过滤：
  - 读取 `strings.TrimSpace(c.Query("order_prefix"))`，空串忽略（不改变无参行为）。
  - 对输入做 LIKE 字面量转义：`\` → `\\`、`%` → `\%`、`_` → `\_`（`strings.NewReplacer`），拼接 `like := escaped + "%"`。
  - 条件：`query = query.Where("orders.id::text ILIKE ? OR orders.order_no ILIKE ?", like, like)`（前缀匹配、不区分大小写、id 文本与 order_no 双覆盖）。
- 该条件位于 `Count` 与 `Offset/Limit/Order` 之前，确保 `data.total` 与分页 `list` 同口径；既有 `status` CSV 与 `keyword` 逻辑、排序 `updated_at DESC, id DESC`、响应结构、权限组、路径方法全部不变。
- 验证：R1 定向 Go 测试。

### B2 前端 `frontend-mobile/src/pages/StaffOrders.jsx`（唯一产品源文件）

1. **搜索状态与 URL**：
   - 新增 `const [activeKeyword, setActiveKeyword] = useState('')`（已生效的订单号前缀）。
   - `buildOrdersUrl(baseUrl, mainTab, subFilter, pageNum, keyword)` 返回 `...&status=...` 并在 `keyword.trim()` 非空时追加 `&order_prefix=${encodeURIComponent(keyword.trim())}`；`useEffect` 依赖 `[mainTab, subFilter, activeKeyword, baseUrl]`，`loadMore` 依赖 `[baseUrl, mainTab, subFilter, activeKeyword]`，首屏/追加均使用同一 `activeKeyword`（状态与分页协同 + 竞态 seq 逻辑保持 #3699 实现）。
   - 保持 `mergeUniqueOrders` 按 id 去重与既有 pageRef/hasMoreRef/loadingRef 逻辑不变。
2. **搜索交互语义（不跳详情）**：
   - `handleSearch(rawValue)`：`const next = String(rawValue ?? searchInput).trim()`；若 `next === ''`：若当前 `activeKeyword` 非空则 `setActiveKeyword('')`（恢复原状态列表），否则不触发任何请求/导航；若 `next !== ''`：`setActiveKeyword(next)`（触发列表按前缀重新请求，page=1；不调用 `navigate`/`Taro.navigateTo`）。若输入值与当前 `activeKeyword` 相同，允许不重复请求（保持幂等）。
   - `onInput`：`const value = getInputValue(e); setSearchInput(value)`；当 `value.trim() === ''` 且 `activeKeyword` 非空时 `setActiveKeyword('')`，清空输入即恢复当前 Tab/子筛列表。
   - 保留 weapp `confirmType: 'search'` + `onConfirm={e => handleSearch(getInputValue(e))}`，H5 保留 `onKeyDown={e => e.key === 'Enter' && handleSearch()}`；空输入不触发；搜索按钮 `onClick={() => handleSearch()}`。
   - 卡片点击跳转详情与 `handleQRScan` 行为保持不变；不把搜索输入拼入详情路由。
3. **搜索栏样式修复**：
   - 行容器加 `data-testid="staff-orders-search-row"`，style `{ display: 'flex', alignItems: 'center', width: '100%', boxSizing: 'border-box' }`（去掉依赖 `gap` 的不确定布局，按钮用 `marginLeft` 留距）。
   - 输入容器加 `data-testid="staff-orders-search-input-wrap"`，style `{ flexGrow: 1, flexShrink: 1, flexBasis: '0%', minWidth: 0, position: 'relative', boxSizing: 'border-box' }`；保留 `Search` 图标绝对定位（`left:12, top:12`，与 40px 高输入框垂直居中）。
   - `Input` 加 `data-testid="staff-orders-search-input"`，style `{ width: '100%', height: '40px', boxSizing: 'border-box', paddingLeft: '36px', paddingRight: '12px', fontSize: '14px', backgroundColor: '#FAFAFA', borderRadius: '8px' }`（H5/weapp 一致；不新增 weapp 样式禁区类）。
   - 「搜索」按钮 `View` 加 `data-testid="staff-orders-search-submit"`，style `{ marginLeft: '8px', height: '40px', paddingLeft: '14px', paddingRight: '14px', backgroundColor: '#000000', borderRadius: '8px', flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', boxSizing: 'border-box' }`；内部 `Text` 保持 `text-white` 白色加粗（weapp 端按钮完整可见可点，不再被输入容器挤压裁切）。
   - 不改卡片渲染/排序/底部导航/扫码按钮逻辑/API 调用路径。
- 验证：R2/R3/R4 jsdom 真实 `render(` + `fireEvent`；R5 回归/构建/lint。

### B3 后端测试 `backend/handlers/warehouse_order_prefix_3732_test.go`（新增）

- 新增 `TestListWarehouseOrdersOrderPrefix`，遵循测试夹具契约：仅使用 `testfixtures.SetupTestDB(t)` + `testfixtures.SeedOrderParents(t, db, &order)` 建夹具，不写局部 DDL/连接，不改表；沿用 `TestListWarehouseOrdersStatusCSV` 的 tenant context 中间件 + `router.GET("/api/warehouse/orders", handler.ListOrders)` 模式。
- fixture（同 tenant，唯一 ID）：
  1. id `5b000000-0000-4000-8000-000000000001`，order_no `YL20261220-001`，status `in_lease`
  2. id `5b111111-1111-4111-8111-111111111111`，order_no `YL20261220-002`，status `paid`
  3. id `a5b22222-2222-4222-8222-222222222222`，order_no `YL20261220-003`，status `paid`（仅中间含 `5b`）
  4. id `99999999-9999-4999-8999-999999999999`，order_no `YL20261220-004`，status `paid`
- 断言（同/不同 `updated_at` 以验证分页稳定）：
  - `?order_prefix=5b`：`total=2`，只返回 1、2（不含 3 的 `a5b...`）；`5B` 大小写不敏感同样 `total=2`；
  - `?order_prefix=YL20261220-003` 与 `?order_prefix=yl20261220-003`：只返回 3（order_no 前缀匹配 + 大小写不敏感）；
  - 负例：`?order_prefix=1120-003`（order_no 中间子串）`total=0`；`?order_prefix=%` 与 `%25`（URL 编码 `%`）`total=0`（通配符按字面量转义，不得匹配全量）；
  - 分页：`?order_prefix=5b&page=1&pageSize=1` 与 `page=2&pageSize=1` 各 1 条、`total=2`、两页 id 不重复；
  - 状态协同：`?status=in_lease&order_prefix=5b` 只返回 1（`total=1`）；
  - 空参数兼容：`?order_prefix=%20` 返回全部 4（忽略空值）；
  - 既有 `keyword` 语义不变：`?keyword=5b` 返回 3 条（1、2、3，包含匹配），与 `order_prefix` 的 2 条形成对照；`?keyword=YL20261220-003` 只返回 3。
- 红绿意图：修前 `order_prefix` 未实现 → 上述前缀用例返回全量或被忽略而失败；修后全通过。

### B4 前端测试 `frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx`（新增）

复用 `staff-orders-search-3702.test.jsx` / `staff-orders-pagination-3699.test.jsx` 的 vitest + jsdom + `@testing-library/react`（`render(`、`fireEvent`、`waitFor`、`screen`、`cleanup`、`act`）模式，默认员工 token，`MemoryRouter` 挂 `/staff/orders` 与 `/staff/orders/:id` 探针，`fetch` 桩解析 URL query 并按 `status`/`order_prefix`/`page`/`pageSize` 返回真实子集，记录全部请求；`emit(line)` 输出合同 token。四个 describe：

1. **`#3732 H5`**（`env.isMiniProgram=false`）：
   - stub 数据集 4 条（id `5b-a...`、`5b-b...`、`a5b-c...`、`ffff-d...`）；无 prefix 返回 4 条，prefix `5b` 返回 id 以 `5b` 开头的 2 条。
   - 挂载后等待初始无 prefix 请求完成；输入 `5b` 点击「搜索」：断言出现 URL 含 `order_prefix=5b` 且含 active `status` 的请求、DOM 只显示 2 条 `5b...` 卡片且不含 `a5b...`、详情探针不存在（`H5_PREFIX_REQUEST=1`、`H5_PREFIX_RESULTS_FILTERED=1`、`H5_SEARCH_NO_DETAIL_NAV=1`）。
   - 新挂载输入 `5b` 按 Enter：同样触发 `order_prefix=5b` 请求且不导航详情（`H5_ENTER_PREFIX_REQUEST=1`）。
   - 负例：新挂载输入纯空白后点击「搜索」与 Enter：`/warehouse/orders` 请求数不增加、无 `order_prefix`、无详情探针（`H5_EMPTY_NO_SEARCH=1`）。
   - 清空恢复：在 `5b` 搜索结果态清空输入：触发无 `order_prefix` 请求并恢复 4 条卡片（`H5_CLEAR_RESTORES=1`）。
   - 状态协同：`5b` 搜索结果态点击子筛「租赁中」：断言新请求同时含 `status` 含 `in_lease` 与 `order_prefix=5b`，且仍无详情导航（`H5_STATUS_PREFIX_COMBINED=1`）。
   - 负例：捕获 window error/rejection/console.error 为 0；输出 `H5_VITEST_EXIT=0` 由 runner 记录。
2. **`#3732 WEAPP`**（`Object.defineProperty(env, 'isMiniProgram', { get: () => true, configurable: true })`；`vi.spyOn(Taro, 'navigateTo')`）：
   - 渲染后按 `data-testid` 检查样式契约：`staff-orders-search-row` style `display=flex`、`alignItems=center`、`boxSizing=border-box`；`staff-orders-search-input-wrap` style `flexGrow=1`、`flexShrink=1`、`flexBasis=0%`、`minWidth=0`、`boxSizing=border-box`；`staff-orders-search-input` style `width=100%`、`height=40px`、`boxSizing=border-box`；`staff-orders-search-submit` style `flexShrink=0`、`height=40px`、`boxSizing=border-box`、`backgroundColor` 为黑色、`paddingLeft`/`paddingRight` 非 0、`display=flex` — 输出 `WEAPP_LAYOUT_ROW_CONTRACT=1`、`WEAPP_LAYOUT_INPUT_SHRINKABLE=1`、`WEAPP_LAYOUT_BUTTON_INTACT=1`。
   - 输入 `5b` 点击可见「搜索」按钮：断言发出 `order_prefix=5b` 列表请求、`Taro.navigateTo` 未被调用（`WEAPP_BUTTON_PREFIX_REQUEST=1`、`WEAPP_NO_DETAIL_NAV=1`）。
   - 负例：空白输入点击搜索 `Taro.navigateTo` 未调用且无新增 `order_prefix` 请求（`WEAPP_EMPTY_NO_SEARCH=1`）。
   - 恢复原 descriptor/spy；输出 `WEAPP_VITEST_EXIT=0` 由 runner 记录。
3. **`#3732 PREFIX PAGINATION`**（H5 渲染共享组件）：
   - stub 数据集：45 条 id 以 `5b` 开头的 active 订单（`5b-p-0001`..`5b-p-0045`，轮转 active 状态）+ 5 条 `a5b-x-...` 非前缀订单；按 `order_prefix` + `status` + page 切片，`total` 为过滤后总数。
   - 搜索 `5b` 后首屏仅 1 次 page=1 请求含 `order_prefix=5b`；在 `[data-scroll-y]` 注入 `scrollTop/clientHeight/scrollHeight` 触发两次触底：依次加载 page2/page3，每次请求都携带 `order_prefix=5b` 与 active 状态集合；DOM 中 `#5b-p-xxxx` 唯一计数 45、重复渲染 0、无非前缀 `#a5b-x-` 卡片 — 输出 `PREFIX_PAGINATION_FIRST_REQUESTS=1`、`PREFIX_PAGINATION_REQUESTS=3`、`PREFIX_PAGINATION_UNIQUE=45`、`PREFIX_PAGINATION_DUP=0`、`PREFIX_PAGINATION_STATUS_KEPT=1`、`PREFIX_PAGINATION_VITEST_EXIT=0`。
4. **`#3732 FLIPPED 3702`**：不新增行为测试（由改写的既有 `staff-orders-search-3702.test.jsx` 承担），新测试文件仅输出上述 token；runner R5 运行改写的既有测试并记录退出码。

### B5 改写既有测试 `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`（被翻转断言）

- 保留 H5/weapp 输入框受控输入断言（`H5_INPUT_ACCEPTS_TEXT=1`、`WEAPP_INPUT_ACCEPTS_TEXT=1`）与空白输入负例；将旧「搜索按钮/Enter/weapp 按钮进入详情路由 / 调用 `Taro.navigateTo` 到 order-detail」的断言改为新语义：点击搜索/Enter 触发含 `order_prefix=<输入>` 的 `/warehouse/orders` 列表请求、不出现详情探针、weapp 不调用 `Taro.navigateTo`；token 改为 `H5_BUTTON_SEARCH_REQUEST=1`、`H5_ENTER_SEARCH_REQUEST=1`、`H5_BLANK_NO_SEARCH=1`、`WEAPP_BUTTON_SEARCH_REQUEST=1`、`WEAPP_BLANK_NO_SEARCH=1`（不再发出 `*_SEARCH_NAV` token）。
- 该文件作为「被翻转断言」产物，必须纳入 R5 回归集合；旧断言清除由 R5 静态断言 `FLIPPED_3702_DETAIL_NAV=0` 验证（grep 旧 `H5_BUTTON_SEARCH_NAV`/`H5_ENTER_SEARCH_NAV`/`WEAPP_BUTTON_SEARCH_NAV`/`order-detail/index?id=order-3702` 断言计数为 0）。

### B6 证据 runner `scripts/verify-3732.sh`（新增）

- 结构复用 `scripts/verify-3699.sh` / `scripts/verify-3702.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3732`（dirty 只统计 tracked 产品文件，排除 `docs/evidence/3732` 与 `tmp`）；末行 `verify_lib_finish 3732` 对账并输出 `RESULT: PASS|FAIL`；支持 `r1`–`r6` / `all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测（缺失 → exit 2，不得 PASS）；产物只写 `docs/evidence/3732/R*.txt`；不跑全量 `go test ./...` / `npm run smoke`。
- `r1` → `docs/evidence/3732/R1-backend-order-prefix.txt`：`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^TestListWarehouseOrdersOrderPrefix$' -count=1 -v`；采集 `BACKEND_BUILD_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_PASS=1`（`--- PASS: TestListWarehouseOrdersOrderPrefix`）。
- `r2` → `docs/evidence/3732/R2-h5-search-list.txt`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx -t "#3732 H5"`；采集 `H5_PREFIX_REQUEST=1`、`H5_PREFIX_RESULTS_FILTERED=1`、`H5_ENTER_PREFIX_REQUEST=1`、`H5_SEARCH_NO_DETAIL_NAV=1`、`H5_EMPTY_NO_SEARCH=1`、`H5_CLEAR_RESTORES=1`、`H5_STATUS_PREFIX_COMBINED=1`、`H5_VITEST_EXIT=0`。
- `r3` → `docs/evidence/3732/R3-weapp-layout-search.txt`：Node 22 同测试文件 `-t "#3732 WEAPP"`；采集 `WEAPP_LAYOUT_ROW_CONTRACT=1`、`WEAPP_LAYOUT_INPUT_SHRINKABLE=1`、`WEAPP_LAYOUT_BUTTON_INTACT=1`、`WEAPP_BUTTON_PREFIX_REQUEST=1`、`WEAPP_NO_DETAIL_NAV=1`、`WEAPP_EMPTY_NO_SEARCH=1`、`WEAPP_VITEST_EXIT=0`。
- `r4` → `docs/evidence/3732/R4-prefix-pagination.txt`：Node 22 同测试文件 `-t "#3732 PREFIX PAGINATION"`；采集 `PREFIX_PAGINATION_FIRST_REQUESTS=1`、`PREFIX_PAGINATION_REQUESTS=3`、`PREFIX_PAGINATION_UNIQUE=45`、`PREFIX_PAGINATION_DUP=0`、`PREFIX_PAGINATION_STATUS_KEPT=1`、`PREFIX_PAGINATION_VITEST_EXIT=0`。
- `r5` → `docs/evidence/3732/R5-regression-build.txt`：Node 22 ESLint（`src/pages/StaffOrders.jsx`、新测试 `staff-orders-search-prefix-3732.test.jsx`、改写测试 `staff-orders-search-3702.test.jsx`；统计 `no-undef=0`，输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`）+ 定向 vitest 回归 5 文件（新 3732 测试、改写 3702 测试、`staff-orders-scrollx-3476.test.jsx`、`staff-orders-pagination-3699.test.jsx`、`scroll-pagination-3372.test.jsx`；输出 `MOBILE_REGRESSION_TESTS=5`、`MOBILE_REGRESSION_EXIT=0`）+ fresh `rm -rf dist-h5 dist-weapp` 后 `npm run build:h5` / `npm run build:weapp`（`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`）+ 产物检查 `dist-weapp/pages-weapp/staff-orders/index.js` 存在（`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`）+ wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` 为 0（`WEAPP_RAW_HTML_COUNT=0`）+ 静态断言旧 3702 详情导航断言已清除（`FLIPPED_3702_DETAIL_NAV=0`）与 weapp 键盘确认仍接线（src 含 `confirmType: 'search'` 与 `onConfirm`，`WEAPP_CONFIRM_WIRED=1`）。
- `r6` → `docs/evidence/3732/R6-docs-static.txt`：静态断言（`grep`/`git show`，无网络/DB）：`docs/spec/ui/ui.md` §3.12 含「前缀匹配」「不跳转详情」「清空」「可收缩」「按钮完整可见」口径与 `order_prefix`（`DOC_UI_STAFF_ORDERS_SEARCH=1`）；`docs/spec/api/api.md` §6.13 含 `order_prefix` 参数、前缀匹配/字面量转义/`keyword` 语义不变说明（`DOC_API_ORDER_PREFIX=1`）；基线 `git show origin/develop:docs/spec/ui/ui.md` 仍为「进入详情」旧口径且无「前缀匹配」（红样，证明文档与可判红探针有效，`DOC_BASELINE_OLD_UI_RED=1`）；`bash scripts/api-endpoint-check.sh --extract` 含 `GET /api/warehouse/orders`（`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1`）。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3732.sh all` 生成 R1–R6 产物，生成 `docs/evidence/3732/evidence.json`（schema v1，`dirty=false`，`commit` 等于最新 fix commit，`build` 含该 commit 短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3732/pre-ready-3732.json`。

### B7 文档同步（Core Update，先文档后代码）

见 `## Core Update`：`docs/spec/ui/ui.md` §3.12 搜索栏与样式契约；`docs/spec/api/api.md` §6.13 新增 `order_prefix` 查询参数说明。

## 3. Core Update

[Core Update Required]（先更新两份核心文档，再实现代码与测试）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.12（`:3211` 搜索栏行） | 「手动输入订单号…点击搜索按钮或键盘确认进入详情，空值不跳转」，未描述前缀搜索列表、清空恢复与搜索栏布局契约 | 更新为：顶部搜索栏手动输入订单号前缀（H5/weapp 共用 Taro `Input` + 平台 `getInputValue`；weapp `confirmType="search"`/`onConfirm`，H5 Enter；可见「搜索」按钮）；搜索触发列表按订单号头部前缀（`order_prefix`，匹配订单 ID 前缀或 `order_no` 前缀）过滤，**不跳转详情**；空输入不触发搜索；清空输入/空值搜索恢复当前 Tab/子筛列表；搜索与状态筛选/触底分页协同（请求同时携带 `status` 与 `order_prefix`，追加按 id 去重）；搜索栏布局：输入容器可收缩（`flexGrow:1/flexShrink:1/flexBasis:0%/minWidth:0/boxSizing:border-box`）、输入框 `width:100%`+`boxSizing:border-box`、搜索按钮 `flexShrink:0` 固定高度与内边距、无多余阴影/裁切；卡片点击仍进详情；扫码按钮不变 | 修复后核心 UI 规格必须与跨端控件、前缀列表搜索与布局契约一致，防止再次回归「搜索即跳详情」或 weapp 裁切 |
| `docs/spec/api/api.md` §6.13（`GET /api/warehouse/orders` 查询参数表） | 参数表只有 `status`/`site_id`/`page`/`pageSize`；无订单号前缀参数，`keyword` 语义也未说明 | 新增 `order_prefix` 行：string；订单号前缀匹配，对 `orders.id::text` 与 `orders.order_no` 做不区分大小写的头部匹配（`prefix%`），`%`/`_`/`\` 按字面量转义；空/纯空白忽略；与 `status`/`site_id` 同时作用于 `data.total` 与分页 `data.list`；并补充说明既有 `keyword` 保持 `%keyword%` 多字段包含匹配不变（PC 搜索/扫码兼容） | 本单扩展接口查询参数，核心 API 文档必须与实现一致并明确不改变 PC 既有 `keyword` 语义 |

> `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（外部 symlink）、`docs/cases/h5-weapp-differences.md`（两端共用同一共享组件、未引入平台能力分歧）不在本单修改范围。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端 `GET /api/warehouse/orders` 新增 `order_prefix` 头部前缀匹配（id/order_no、大小写不敏感、通配符转义）、total 与分页同口径、状态协同、既有 `keyword` 语义不变 | `backend/handlers/warehouse.go`、`backend/handlers/warehouse_order_prefix_3732_test.go`、`scripts/verify-3732.sh` | `bash scripts/verify-3732.sh r1`（`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^TestListWarehouseOrdersOrderPrefix$' -count=1 -v`） | 前缀 `5b`/`5B`、order_no 前缀 `YL20261220-003`/小写、中间子串负例、`%` 转义负例、page1/page2、`status=in_lease&order_prefix=5b`、空参数、`keyword=5b` 对照 | Go backend handlers | `BACKEND_BUILD_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_PASS=1`；只返回头部匹配订单、total 为过滤后数量、分页不重复、通配符不过度匹配、`keyword` 仍包含匹配 | `docs/evidence/3732/R1-backend-order-prefix.txt` |
| R2 H5 搜索按 `order_prefix` 请求列表且不跳详情：按钮/Enter 均触发、结果仅显示匹配订单、空白不触发、清空恢复原状态列表、状态子筛与关键字协同 | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx`、`scripts/verify-3732.sh` | `bash scripts/verify-3732.sh r2`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`，`/staff/orders` 与详情探针路由） | 输入 `5b` 点击搜索；输入 `5b` 按 Enter；空白点击/Enter；清空输入；搜索态点击租赁中 chip | H5（jsdom，共用 weapp 源） | 输出 `H5_PREFIX_REQUEST=1`、`H5_PREFIX_RESULTS_FILTERED=1`、`H5_ENTER_PREFIX_REQUEST=1`、`H5_SEARCH_NO_DETAIL_NAV=1`、`H5_EMPTY_NO_SEARCH=1`、`H5_CLEAR_RESTORES=1`、`H5_STATUS_PREFIX_COMBINED=1`、`H5_VITEST_EXIT=0`；列表只显示前缀匹配卡片、无详情路由/探针 | `docs/evidence/3732/R2-h5-search-list.txt` |
| R3 weapp 搜索栏布局契约（行 flex/输入容器可收缩/输入框 border-box/按钮固定高度不收缩黑底完整）+ 按钮搜索前缀请求且不 navigateTo + 空白不触发 | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx`、`scripts/verify-3732.sh` | `bash scripts/verify-3732.sh r3`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `screen`，weapp 分支 `env.isMiniProgram=true`） | weapp 渲染检查搜索栏 DOM inline style；输入 `5b` 点击可见「搜索」按钮；空白点击搜索 | weapp（jsdom 渲染契约） | 输出 `WEAPP_LAYOUT_ROW_CONTRACT=1`、`WEAPP_LAYOUT_INPUT_SHRINKABLE=1`、`WEAPP_LAYOUT_BUTTON_INTACT=1`、`WEAPP_BUTTON_PREFIX_REQUEST=1`、`WEAPP_NO_DETAIL_NAV=1`、`WEAPP_EMPTY_NO_SEARCH=1`、`WEAPP_VITEST_EXIT=0`；按钮完整可见可点、无 `Taro.navigateTo` 调用 | `docs/evidence/3732/R3-weapp-layout-search.txt` |
| R4 前缀搜索结果触底分页协同：首屏单发、page1→page2→page3 均携带同一 `order_prefix` 与 active 状态集合、45 条唯一不重复、无子串混入 | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx`、`scripts/verify-3732.sh` | `bash scripts/verify-3732.sh r4`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`，`[data-scroll-y]` 注入滚动指标触底） | 搜索 `5b` 后首屏 20 条→触底 40 条→再触底 45 条（stub total=45 prefix 匹配 + 5 条 `a5b-` 非匹配） | H5（jsdom，共用 weapp 源） | 输出 `PREFIX_PAGINATION_FIRST_REQUESTS=1`、`PREFIX_PAGINATION_REQUESTS=3`、`PREFIX_PAGINATION_UNIQUE=45`、`PREFIX_PAGINATION_DUP=0`、`PREFIX_PAGINATION_STATUS_KEPT=1`、`PREFIX_PAGINATION_VITEST_EXIT=0`；每次请求含 `order_prefix=5b` 与 active 状态 CSV、无重复/遗漏/非前缀卡片 | `docs/evidence/3732/R4-prefix-pagination.txt` |
| R5 回归与构建：变更文件 ESLint `no-undef=0`；新测试+被翻转 3702 测试+既有 3 个员工订单测试全部通过；旧 3702 详情导航断言清除；weapp confirm 接线保留；fresh build:h5/build:weapp 成功；weapp 页面产物存在且 wxml 无原生 HTML 标签 | `scripts/verify-3732.sh`、`frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx` | `bash scripts/verify-3732.sh r5`（Node 22：ESLint JSON + 5 文件定向 vitest + 清空 dist 后 `npm run build:h5` + `npm run build:weapp` + wxml 探针 + 静态断言） | fix commit 后干净工作树；既有 3 个测试文件零改动；改写 3702 测试按新语义断言 | H5 + weapp 构建产物与 jsdom 回归 | 输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_TESTS=5`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`、`WEAPP_RAW_HTML_COUNT=0`、`FLIPPED_3702_DETAIL_NAV=0`、`WEAPP_CONFIRM_WIRED=1`；旧 `*_SEARCH_NAV` 断言计数 0 | `docs/evidence/3732/R5-regression-build.txt` |
| R6 核心文档同步：ui.md 搜索栏/样式契约、api.md `order_prefix` 参数与 `keyword` 兼容说明；基线旧口径红样与端点注册表断言 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`scripts/verify-3732.sh` | `bash scripts/verify-3732.sh r6`（`grep -F` + `git show origin/develop:docs/spec/ui/ui.md` 红样 + `scripts/api-endpoint-check.sh --extract`） | fix commit 后工作树；基线 `origin/develop` 旧 ui.md 对照 | docs（Markdown 静态断言）与路由注册表 | 输出 `DOC_UI_STAFF_ORDERS_SEARCH=1`、`DOC_API_ORDER_PREFIX=1`、`DOC_BASELINE_OLD_UI_RED=1`、`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1`；文档含新口径且端点注册存在 | `docs/evidence/3732/R6-docs-static.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 编译 + 定向测试（前缀/大小写/转义/分页/状态/`keyword` 兼容断言） |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen`：H5 搜索前缀列表、空值、清空、状态协同 |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen`：weapp 搜索栏样式契约与按钮搜索请求（非跳转） |
| R4 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`：前缀搜索结果触底分页去重 |
| R5 | static | fresh H5/weapp 构建 + wxml 原生 HTML 静态探针 + ESLint/回归退出码（UI static exemption，Owner 豁免见 D7） |
| R6 | static | 核心文档静态 `grep -F` + 基线红样 + 端点注册表校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `testfixtures.SetupTestDB` + `SeedOrderParents` 种子 4 单：id `5b000...01`/`5b111...11`/`a5b222...22`/`9999...99`，order_no `YL20261220-001..004`，status `in_lease`/`paid`×3 | `bash scripts/verify-3732.sh r1`（`cd backend && go test ./handlers -run '^TestListWarehouseOrdersOrderPrefix$' -count=1 -v`） | `docs/evidence/3732/R1-backend-order-prefix.txt` | exit 0；首行 provenance；`BACKEND_BUILD_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_PASS=1`；`order_prefix=5b` total=2 且不含 `a5b222...`；`5B` 同；`order_prefix=YL20261220-003`/小写只返回 3；page1/page2 total=2 且 id 不重复；`status=in_lease&order_prefix=5b` total=1；`keyword=5b` total=3 对照；空参数 total=4 | 前缀被当子串/忽略 → 返回 `a5b...` 或全量而测试失败；`%`/`_` 未转义 → 负例 `order_prefix=%` 返回全部而测试失败；order_no 前缀未匹配或大小写错误 → 对应断言失败；`keyword` 语义被改 → `keyword=5b` 不为 3 而失败 |
| R2 | jsdom + `MemoryRouter /staff/orders` + 详情探针路由 + 员工 token + fetch 桩（4 单：`5b-a`、`5b-b`、`a5b-c`、`ffff-d`，按 `order_prefix`/`status` 过滤；记录请求） | `bash scripts/verify-3732.sh r2`（vitest `staff-orders-search-prefix-3732.test.jsx -t "#3732 H5"`） | `docs/evidence/3732/R2-h5-search-list.txt` | exit 0；首行 provenance；`H5_PREFIX_REQUEST=1`、`H5_PREFIX_RESULTS_FILTERED=1`、`H5_ENTER_PREFIX_REQUEST=1`、`H5_SEARCH_NO_DETAIL_NAV=1`、`H5_EMPTY_NO_SEARCH=1`、`H5_CLEAR_RESTORES=1`、`H5_STATUS_PREFIX_COMBINED=1`、`H5_VITEST_EXIT=0`；列表仅 2 条前缀卡片、无 `#a5b-c`、无详情探针；清空后恢复 4 条；租赁中请求同时含 status 与 order_prefix | 搜索仍跳详情或调用 navigate → 详情探针出现/导航记录非 0 而失败；输入被忽略或当完整 ID → 无 `order_prefix=5b` 请求或结果未过滤而失败；空值产生请求 → 请求计数增加而失败；清空未恢复 → 仍只显示 2 条而失败；状态筛选丢失前缀 → 请求缺 `order_prefix=5b` 而失败 |
| R3 | jsdom weapp 分支（`env.isMiniProgram=true`）+ `Taro.navigateTo` spy + 同 R2 fetch 桩；输入 `5b` 点击 `staff-orders-search-submit`；空白负例 | `bash scripts/verify-3732.sh r3`（vitest `staff-orders-search-prefix-3732.test.jsx -t "#3732 WEAPP"`） | `docs/evidence/3732/R3-weapp-layout-search.txt` | exit 0；首行 provenance；`WEAPP_LAYOUT_ROW_CONTRACT=1`、`WEAPP_LAYOUT_INPUT_SHRINKABLE=1`、`WEAPP_LAYOUT_BUTTON_INTACT=1`、`WEAPP_BUTTON_PREFIX_REQUEST=1`、`WEAPP_NO_DETAIL_NAV=1`、`WEAPP_EMPTY_NO_SEARCH=1`、`WEAPP_VITEST_EXIT=0`；行/输入容器/输入框/按钮 inline style 全部匹配契约；`Taro.navigateTo` 调用 0 次 | 行缺 flex/boxSizing、输入容器缺 `flexShrink:1`/`minWidth:0`/`flexBasis:0%`、输入框缺 `boxSizing:border-box`、按钮缺 `flexShrink:0`/固定高度/内边距 → 对应 layout token 为 0 而失败；weapp 点击搜索调用 `Taro.navigateTo` 或未发 `order_prefix` 请求 → 对应 token 失败；空白触发请求 → 失败 |
| R4 | jsdom H5 + `MemoryRouter /staff/orders` + 45 条 `5b-p-0001..0045` 匹配订单（轮转 active 状态）+ 5 条 `a5b-x` 非匹配；按 prefix/status/page 切片；`[data-scroll-y]` 注入滚动指标触发 | `bash scripts/verify-3732.sh r4`（vitest `staff-orders-search-prefix-3732.test.jsx -t "#3732 PREFIX PAGINATION"`） | `docs/evidence/3732/R4-prefix-pagination.txt` | exit 0；首行 provenance；`PREFIX_PAGINATION_FIRST_REQUESTS=1`、`PREFIX_PAGINATION_REQUESTS=3`、`PREFIX_PAGINATION_UNIQUE=45`、`PREFIX_PAGINATION_DUP=0`、`PREFIX_PAGINATION_STATUS_KEPT=1`、`PREFIX_PAGINATION_VITEST_EXIT=0`；DOM 唯一 `#5b-p-xxxx` 45 个、重复 0、无 `#a5b-x`；3 个请求均含 `order_prefix=5b` 与 active 状态 CSV | 后续页丢 `order_prefix` 或 `status` → 对应 token 失败；首屏双发 → `FIRST_REQUESTS` 非 1；分页重复或漏项 → `UNIQUE` 非 45 或 `DUP` 非 0；非前缀混入 → 断言失败 |
| R5 | fix commit 后干净工作树；Node 22 + frontend-mobile 依赖；ESLint 3 文件；定向 vitest 5 文件；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建；weapp wxml 探针；静态旧断言与 confirm 接线检查 | `bash scripts/verify-3732.sh r5` | `docs/evidence/3732/R5-regression-build.txt` | exit 0；首行 provenance；`MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_TESTS=5`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`、`WEAPP_RAW_HTML_COUNT=0`、`FLIPPED_3702_DETAIL_NAV=0`、`WEAPP_CONFIRM_WIRED=1` | ESLint/no-undef 非 0、任一回归测试失败或少于 5 文件、任一构建失败、复用旧 dist、页面 JS 缺失、wxml 命中原生 HTML、旧 `*_SEARCH_NAV` 断言残留、weapp confirm 接线缺失 → 对应 token 非期望值或 exit 非 0 即失败 |
| R6 | 仓库内 `docs/spec/ui/ui.md` §3.12、`docs/spec/api/api.md` §6.13；基线 `origin/develop:docs/spec/ui/ui.md` 旧口径红样；`scripts/api-endpoint-check.sh --extract` | `bash scripts/verify-3732.sh r6` | `docs/evidence/3732/R6-docs-static.txt` | exit 0；首行 provenance；`DOC_UI_STAFF_ORDERS_SEARCH=1`、`DOC_API_ORDER_PREFIX=1`、`DOC_BASELINE_OLD_UI_RED=1`、`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1`；ui.md 含前缀匹配/不跳转详情/清空恢复/可收缩布局口径，api.md 含 `order_prefix` 与 `keyword` 不变说明，基线旧 ui.md 含「进入详情」且无「前缀匹配」 | 任一文档缺新口径 → 对应 DOC token 为 0；基线红样不成立（旧文档已含新口径或不再含旧进入详情口径）→ `DOC_BASELINE_OLD_UI_RED` 为 0；端点未注册 → `ENDPOINT_WAREHOUSE_ORDERS_REGISTERED` 为 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3732`，dirty 只统计产品文件，排除 `docs/evidence/3732` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3732` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **row count / ID set**：每条产物恰好一条 `RESULT: PASS|FAIL` 尾行，每个合同 token 恰出现一次且值等于期望值；R1 3 个 token、R2 8 个、R3 7 个、R4 6 个、R5 10 个、R6 4 个。
- **derived values**：R4 `PREFIX_PAGINATION_UNIQUE=45` 由 DOM 中 `#5b-p-xxxx` 唯一集合计数得出，`PREFIX_PAGINATION_DUP=0` 由重复渲染计数得出；R1 `BACKEND_ORDER_PREFIX_TEST_PASS=1` 由 `--- PASS: TestListWarehouseOrdersOrderPrefix` 行判定；R5 `FLIPPED_3702_DETAIL_NAV=0` 由 grep 旧断言 token/详情 URL 计数得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由批次 gate 承担）。
- **禁止替代证据**：R2/R3/R4 必须真实 `render(` + `fireEvent`，不得用 build 通过/源码 grep 替代；R5 不得复用旧 `dist-weapp`；R1 不得只跑编译不跑定向测试。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3732/R1-backend-order-prefix.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3732/R2-h5-search-list.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3732/R3-weapp-layout-search.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3732/R4-prefix-pagination.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3732/R5-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3732/R6-docs-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3732/pre-ready-3732.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3732/evidence.json`：`schema_version=1`、`issue=3732`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空且含 baseline 三个模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md`，另含实际读取的 `frontend-diag.md` / `diag-feasibility.md`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3732.sh r1` | `docs/evidence/3732/R1-backend-order-prefix.txt` | exit 0；首行 provenance；含 `BACKEND_BUILD_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_EXIT=0`、`BACKEND_ORDER_PREFIX_TEST_PASS=1`；末行 `RESULT: PASS` | 3 项 token 全为期望值 | 前缀被忽略/当子串返回中间匹配、通配符未转义匹配全量、order_no 前缀失效、page 重复/漏项、`status` 与 prefix 不协同、`keyword` 语义被改、go build 或测试非 0 → 对应 token 非期望值即 FAIL | dev |
| R2 | `bash scripts/verify-3732.sh r2` | `docs/evidence/3732/R2-h5-search-list.txt` | exit 0；首行 provenance；含 `H5_PREFIX_REQUEST=1`、`H5_PREFIX_RESULTS_FILTERED=1`、`H5_ENTER_PREFIX_REQUEST=1`、`H5_SEARCH_NO_DETAIL_NAV=1`、`H5_EMPTY_NO_SEARCH=1`、`H5_CLEAR_RESTORES=1`、`H5_STATUS_PREFIX_COMBINED=1`、`H5_VITEST_EXIT=0`；末行 `RESULT: PASS` | 8 项 token 全为期望值 | 搜索仍跳详情/详情探针出现、未发 order_prefix 请求、未过滤子串卡片、空输入发请求、清空未恢复列表、状态筛选丢失 order_prefix、vitest 非 0 → 对应 token 非期望值即 FAIL | dev |
| R3 | `bash scripts/verify-3732.sh r3` | `docs/evidence/3732/R3-weapp-layout-search.txt` | exit 0；首行 provenance；含 `WEAPP_LAYOUT_ROW_CONTRACT=1`、`WEAPP_LAYOUT_INPUT_SHRINKABLE=1`、`WEAPP_LAYOUT_BUTTON_INTACT=1`、`WEAPP_BUTTON_PREFIX_REQUEST=1`、`WEAPP_NO_DETAIL_NAV=1`、`WEAPP_EMPTY_NO_SEARCH=1`、`WEAPP_VITEST_EXIT=0`；末行 `RESULT: PASS` | 7 项 token 全为期望值 | 搜索栏行/输入容器/输入框/按钮 style 契约任一缺失（缺 flexShrink/minWidth/boxSizing/固定高度/内边距/黑底）、weapp 搜索调用 navigateTo 或未发 order_prefix 请求、空白触发请求、vitest 非 0 → 对应 token 非期望值即 FAIL | dev |
| R4 | `bash scripts/verify-3732.sh r4` | `docs/evidence/3732/R4-prefix-pagination.txt` | exit 0；首行 provenance；含 `PREFIX_PAGINATION_FIRST_REQUESTS=1`、`PREFIX_PAGINATION_REQUESTS=3`、`PREFIX_PAGINATION_UNIQUE=45`、`PREFIX_PAGINATION_DUP=0`、`PREFIX_PAGINATION_STATUS_KEPT=1`、`PREFIX_PAGINATION_VITEST_EXIT=0`；末行 `RESULT: PASS` | 6 项 token 全为期望值 | 首屏双发、后续页丢 order_prefix/status、分页重复或漏项、混入非前缀订单、vitest 非 0 → 对应 token 非期望值即 FAIL | dev |
| R5 | `bash scripts/verify-3732.sh r5` | `docs/evidence/3732/R5-regression-build.txt` | exit 0；首行 provenance；含 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_TESTS=5`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`STAFF_ORDERS_WEAPP_PAGE_JS_PRESENT=1`、`WEAPP_RAW_HTML_COUNT=0`、`FLIPPED_3702_DETAIL_NAV=0`、`WEAPP_CONFIRM_WIRED=1`；末行 `RESULT: PASS` | 10 项 token 全为期望值 | ESLint/no-undef 非 0、回归失败或少于 5 文件、H5/weapp 构建失败或复用旧 dist、页面 JS 缺失、wxml 含原生 HTML、旧 3702 详情导航断言残留、weapp confirm 接线缺失 → 对应 token 非期望值即 FAIL | dev |
| R6 | `bash scripts/verify-3732.sh r6` | `docs/evidence/3732/R6-docs-static.txt` | exit 0；首行 provenance；含 `DOC_UI_STAFF_ORDERS_SEARCH=1`、`DOC_API_ORDER_PREFIX=1`、`DOC_BASELINE_OLD_UI_RED=1`、`ENDPOINT_WAREHOUSE_ORDERS_REGISTERED=1`；末行 `RESULT: PASS` | 4 项 token 全为期望值 | 任一核心文档未同步（缺前缀匹配/不跳转详情/清空恢复/可收缩布局/order_prefix/keyword 兼容说明）、基线红样不成立、端点未注册 → 对应 token 非期望值即 FAIL | dev |

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| weapp 搜索栏内出现多余深色圆弧/阴影，右侧搜索按钮被挤压裁切 | 真机打开 `/pages-weapp/staff-orders/index`，搜索栏一行 | 行 `flex gap-2` 下左列仅 `flex-1`（weapp 默认不收缩/flex-basis 未归零），`Input` `w-full` + padding 在 content-box 下超宽，把 `flex-shrink-0` 黑色按钮挤出卡片/视口，仅剩圆角黑弧 | #3702 只断言输入值与跳转，无搜索栏布局/box-sizing 断言；构建通过且按钮在 H5 正常 | 其他共享 `.jsx` 中 `flex-1`+`w-full`+padding 的搜索行/输入行（如 `TransitWorkbench` 等，另案） | `StaffOrders.jsx` 搜索栏行/容器/输入框/按钮全部显式 inline style（boxSizing border-box、输入容器 flexGrow/flexShrink/flexBasis 0%/minWidth 0、按钮 flexShrink 0 固定高度） | R3 修前旧 style 缺少收缩/box-sizing 字段而被判红；修后 `WEAPP_LAYOUT_*` 三个 token 为 1 | R3 样式契约 render 断言 + R5 fresh `build:weapp` + wxml 探针 |
| 点击搜索/键盘确认后跳进不存在的详情页（加载失败/空白） | 输入 `5b` 等订单号前缀后点击搜索或确认 | `handleSearch` 把输入直接当完整订单 ID 拼详情路由，未调用列表搜索接口 | #3702 测试反而锁定「搜索跳详情」目标，未覆盖前缀列表搜索 | 其他把搜索框当 ID 跳详情入口（本单不改扫码） | 前端改为维护 `activeKeyword` 触发 `GET /api/warehouse/orders?order_prefix=...`；后端新增 `order_prefix` | R2 修前仍出现详情探针/无 prefix 请求判红；修后前缀请求 + 列表过滤通过 | 被翻转断言清单 + R5 静态检查旧 nav 断言为 0 + R2/R3/R4 行为断言 |
| 搜索返回全部/错误订单，或 `5b` 匹配到中间含 `5b` 的订单 | 输入前缀执行搜索 | 无 `order_prefix` 专用参数，若复用 `keyword` 的 `%...%` 会包含匹配并改 PC 语义 | 后端既有测试只覆盖 status/keyword 基本列表，无前缀/转义/order_no 用例 | PC `WarehouseManagement.jsx` 继续用 `keyword`，需与之隔离 | 后端新增 `order_prefix`（`orders.id::text ILIKE prefix% OR orders.order_no ILIKE prefix%`，转义 `%`/`_`/`\`），保留 `keyword` 原样 | R1 修前 `order_prefix` 无效/子串命中判红；修后 `5b` total=2 不含 `a5b...`、`%` 返回 0、`keyword=5b` 仍 3 | R1 定向 Go 测试覆盖大小写/转义/双字段/状态/分页/`keyword` 对照 |
| 空输入或清理搜索条件后列表状态错乱 | 未输入点击搜索；或在搜索态删空输入框 | 旧实现空值仅 return，不支持清空恢复；若引入关键字状态未同步清空会把原状态列表留在过滤态或空列表 | 旧测试只断言空白不跳详情，没有「空输入不发请求 + 清空恢复原列表」 | 其他带关键字+分页列表 | 前端 `handleSearch` 空值不请求（有 activeKeyword 则清空恢复），`onInput` 清空即 `setActiveKeyword('')` 重置列表 | R2 空白请求计数不增、清空后 4 条恢复（修前无前缀请求/仍过滤判红） | R2 空值负例 + 清空恢复断言 |
| 前缀搜索结果分页丢关键字/丢状态、重复或漏单 | 搜索 `5b` 后列表 45 条触底加载 page2/page3 | `buildOrdersUrl`/`loadMore` 未把搜索关键字纳入 URL 与依赖；若只首屏带关键字后续页会返回全量 | 既有 #3699 分页测试只覆盖无关键字；#3702 无分页 | 任何「查询条件 + 触底分页」列表 | `buildOrdersUrl` 接收 keyword，`useEffect`/`loadMore` 依赖 `activeKeyword`，复用 #3699 seq/pageRef/mergeUnique 去重 | R4 首屏单发 + 3 次请求均带 `order_prefix=5b`/active 状态 + 唯一 45 且无重复（修前丢关键字/重复判红） | R4 分页 token + `PREFIX_PAGINATION_STATUS_KEPT` 断言 |
| 状态筛选与搜索结果不能协同（切 Tab/子筛重置或忽略关键字） | 搜索 `5b` 后点击「租赁中」子筛 | 关键字与 status 生成割裂，或切筛 effect 重置关键字导致结果跳回全量 | 旧测试未组合搜索+状态筛选 | 带 tab/子筛与搜索的共享列表页 | `activeKeyword` 与 `mainTab/subFilter` 同属 `buildOrdersUrl` 参数与 effect 依赖，切换子筛保留关键字并同时发送两者 | R2 `H5_STATUS_PREFIX_COMBINED=1` 断言新请求同时含 `status` 与 `order_prefix=5b` | R2 组合请求断言 |
| 文档仍写「点击搜索或键盘确认进入详情」，API 文档缺 `order_prefix`，后续回归被误导 | 阅读 `docs/spec/ui/ui.md` §3.12 / `docs/spec/api/api.md` §6.13 | #3702 的 D2 锁定「搜索跳转详情」且未记录前缀参数，本单语义变更未同步核心文档 | 文档无静态一致性检查；旧测试按旧文档锁定行为 | 同页搜索/订单列表规格文档 | 先更新两份核心文档（`[Core Update Required]`），再改代码与测试 | R6 修前 ui.md 仍含「进入详情」且缺「前缀匹配」判红；修后 `DOC_UI_STAFF_ORDERS_SEARCH=1`、`DOC_API_ORDER_PREFIX=1`、基线红样 `DOC_BASELINE_OLD_UI_RED=1` | Core Update 表 + R6 静态文档断言 + 基线红样 |
| 修复引入原生 HTML 交互控件或 weapp 重建缓存旧产物，导致控件在 weapp 静默失效 | 改搜索栏时写成原生 `<input>`/`<button>` 或复用旧 dist 验证 | 违反 AGENTS 跨端可达控件规则；weapp Taro 不渲染原生 HTML 标签；构建缓存可提供旧产物 | 仅 jsdom render 通过不能发现 weapp 产物问题 | 所有 weapp 可达共享页 | 搜索栏继续只用 Taro `Input`/`View`/`Text`；R5 清空 dist fresh build + wxml 原生 HTML 探针 | R5 `WEAPP_RAW_HTML_COUNT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`，旧产物/原生标签则判红 | R5 fresh 构建 + wxml 探针 + R3 render 断言 |

### Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定时的处理 |
|---|------|--------|----------------------------|
| D1 | **前缀匹配双覆盖**：`order_prefix` 对 `orders.id::text` 与 `orders.order_no` 均做头部匹配（`ILIKE prefix%`，转义 `%`/`_`/`\`，大小写不敏感）；不改既有 `keyword` 语义，不新增路由/不改响应结构 | Architect（依据 Issue #3732：卡片显示 `#id` 前 8 位、如 `5b`；业务订单号 `order_no` 也是订单标识；F4–F6/F10） | 已锁定；若 Owner 要求仅匹配显示用 id 前缀或仅 order_no → 回 Architect 修订 R1 与 api.md 后再改 |
| D2 | **搜索行为**：搜索按钮/键盘确认只触发列表 `GET /api/warehouse/orders`（带 `status` + `order_prefix`）并按结果渲染，不跳详情；空输入不触发搜索；清空输入/空值搜索恢复当前 Tab/子筛原列表；卡片点击仍跳详情；扫码行为不变 | Architect（Issue 期望 2 + F2–F4） | 已锁定；若要求保留「输入完整 ID 直接跳详情」快捷方式 → 需另立 Issue 并回 Architect（与新语义冲突） |
| D3 | **分页与状态协同**：`order_prefix` 与 `status` 同时进入首屏与触底分页 URL；切主 Tab/子筛保留当前关键字并重置 page=1；沿用 #3699 seq 竞态保护、失败不推进页码、按 id 去重 | Architect（Issue 建议验收口径；F3/F8） | 已锁定；不得退化为仅客户端过滤或首屏过滤 |
| D4 | **搜索栏布局修复**：显式 inline style 锁定行 flex/boxSizing、输入容器 `flexGrow:1/flexShrink:1/flexBasis:'0%'/minWidth:0/boxSizing:border-box`、输入框 `width:100%/height:40px/boxSizing:border-box`、按钮 `flexShrink:0/height:40px/黑色圆角/内边距/居中`；不新增 weapp 样式禁区类 | Architect（Issue 现象 1 + AGENTS #1514 小程序默认 box-sizing/flex-shrink 差异） | 已锁定；R3 以 DOM style 契约断言，真机视觉细节由验收阶段人工确认 |
| D5 | **被翻转断言清单**：`frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx` 中 H5-2/H5-3/WEAPP-2（:107-135,163-175）旧期望「搜索跳详情 / 调 `Taro.navigateTo` 到 order-detail」翻转为「搜索触发 `order_prefix` 列表请求、无详情导航/无 navigateTo」；既有 `staff-orders-scrollx-3476.test.jsx`、`staff-orders-pagination-3699.test.jsx`、`scroll-pagination-3372.test.jsx` 断言保持不变 | Architect（Issue 明确「以 Owner 新反馈（前缀匹配列表）为准」；F7/F8） | 已锁定；R5 同时运行 5 个测试文件并断言旧 nav 断言计数 0；不得静默保留旧断言 |
| D6 | **证据与 gate**：6 条行级证据；R2/R3/R4 真实 jsdom `render(` + `fireEvent`；R5 fresh H5/weapp 构建 + wxml 探针 + ESLint/回归；R1 Go 定向测试；不跑全量套件（P20 约束）；`docs/evidence/3732/plan.md`、`evidence.json`、`pre-ready-3732.json`、`work-summary.md`、`changed-files.txt` 持久化并列入 Files；重命令经 `heavy-run.sh --scope host`、Node 22 | Architect（#3046/#2651/#3702 同口径） | 已锁定 |
| D7 | **UI static exemption（Owner 豁免）**：R5 的构建/wxml/ESLint/回归为构建与静态探针，不替代 R2/R3/R4 的真实 `render(` 交互证据；R3 的 jsdom style 契约不声称真机像素截图，weapp 真机视觉由验收阶段人工确认（见 Out of Scope） | Architect（plan-lint `E_UI_EVIDENCE` 口径） | 已锁定 |
| D8 | **Check index 登记**：selector 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；`WARN:CHECK_UNKNOWN_TAG api` 与 `WARN:CHECK_CAP dropped=...` 为选择器诊断（未选中模块不打开，执行内联最小步骤；`api` 标签按端点表内联校验） | Architect（checks selector 唯一权威 + #346） | 已锁定；若后续标签变化按 selector 重选并在 Work Summary 记录 |
| D9 | **语义权威**：`target_semantics` = Issue #3732 新口径（搜索按订单号头部前缀匹配列表、不跳详情）；`historical_baseline` = #3702 D2「搜索跳转详情」与旧 ui.md 口径，仅作为被替换基线和负例说明，不作为现行契约 | Architect | 已锁定；矩阵/文档出现旧基线仅限负例/历史说明 |
| D10 | **两轮失败升级**：若 R1–R4 同一验收行连续两轮失败，按 `verification-matrix.md` §8 回 Architect 更新计划或输入，不叠局部补丁 | Architect（#115 防长返工） | 已锁定 |

### 被翻转的既有断言

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx:107-120`（H5-2） | 点击「搜索」按钮进入 `/staff/orders/:id` 详情路由，探针文本为 `order-3702`，输出 `H5_BUTTON_SEARCH_NAV=1` | 点击「搜索」按钮触发含 `order_prefix=order-3702` 的 `/warehouse/orders` 列表请求，不出现详情探针，输出 `H5_BUTTON_SEARCH_REQUEST=1` | Issue #3732 期望 2：搜索返回订单列表搜索结果，不把输入当完整 ID 跳详情 |
| `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx:122-135`（H5-3） | 按 Enter 进入详情路由，输出 `H5_ENTER_SEARCH_NAV=1` | 按 Enter 触发含 `order_prefix=order-3702` 的列表请求，不导航详情，输出 `H5_ENTER_SEARCH_REQUEST=1` | 同上 |
| `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx:163-175`（WEAPP-2） | 点击「搜索」调用 `Taro.navigateTo({ url: '/pages-weapp/order-detail/index?id=order-3702' })`，输出 `WEAPP_BUTTON_SEARCH_NAV=1` | 点击「搜索」触发含 `order_prefix=order-3702` 的列表请求，`Taro.navigateTo` 未被调用，输出 `WEAPP_BUTTON_SEARCH_REQUEST=1` | 同上 |
| `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx:137-150,177-187`（空白负例） | 空白不跳转详情（`*_BLANK_NO_NAV`） | 空白不发起 `order_prefix` 请求且不导航（`H5_BLANK_NO_SEARCH=1`、`WEAPP_BLANK_NO_SEARCH=1`） | 空输入不触发搜索，同时保持不导航 |
| `docs/spec/ui/ui.md:3211` | 「点击搜索按钮或键盘确认进入详情，空值不跳转」 | 「触发列表按订单号头部前缀（`order_prefix`）过滤，不跳转详情；空输入不触发；清空恢复；与状态筛选分页协同」 | 核心文档与目标语义一致（见 `## Core Update`） |

- 既有 `frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx` 无断言语义翻转，保持零改动并纳入 R5 回归。
- 后端既有 `TestListWarehouseOrders`、`TestListWarehouseOrdersStatusCSV` 断言保持不变并随 R1 `go test -run` 的同包编译/运行保持通过（本单新增独立测试 `TestListWarehouseOrdersOrderPrefix`）。

### Out of Scope

- 不改 `frontend-pc/src/pages/WarehouseManagement.jsx` 的 `keyword` 搜索/扫码验收语义（仍 `%keyword%` 多字段包含匹配）；不改 `frontend-mobile/src/pages-weapp/**` 独立副本或其他订单列表页。
- 不改订单详情页、扫码 `handleQRScan`、订单卡片渲染/排序/底部导航、状态 Tab/子筛集合（沿用 #3699 口径）；不新增状态 chip 或 i18n 文案。
- 不改 `GET /api/warehouse/orders` 的路径/方法/权限组/响应 JSON 字段/分页默认上限；不改数据库模型/migration/数据（无 schema 变更）；不改既有 `keyword` 实现。
- 不改 `docs/cases/h5-weapp-differences.md`（本单为共享组件同一实现，无平台能力分歧）；不改 `docs/spec/features.md` / `docs/spec/permissions.md` / `docs/topics/iam/iam.md`。
- 不在 `/work` 执行 weapp 真机截图/人工视觉回执；R3 以 jsdom 真实 render 的 inline style 契约断言、R5 fresh `build:weapp` + wxml 探针兜底；真机最终视觉体验由 acceptance 阶段人工确认。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready；analyze 阶段不运行任何重命令。

### Workload

- Size: M
- Basis: 2 个产品源文件（`StaffOrders.jsx` + `warehouse.go`）+ 3 个测试文件（新增后端 1 + 新增前端 render 1 + 改写既有 3702 测试 1）+ 1 个证据 runner + 2 份核心文档同步；6 条证据行；无 DB/migration/外部依赖；按 rubric 计 M；不拆分：后端 `order_prefix` 与前端搜索/布局修复天然同一交付闭环
- Confidence: high（根因、调用链、既有测试与文档冲突均已只读核对；仅 weapp 真机像素级视觉由验收阶段人工确认）

### Files（变更文件清单）

- `frontend-mobile/src/pages/StaffOrders.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-pagination-3699.test.jsx`
- `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`
- `backend/handlers/warehouse.go`
- `backend/handlers/warehouse_order_prefix_3732_test.go`
- `scripts/verify-3732.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/evidence/3732/plan.md`
- `docs/evidence/3732/R1-backend-order-prefix.txt`
- `docs/evidence/3732/R2-h5-search-list.txt`
- `docs/evidence/3732/R3-weapp-layout-search.txt`
- `docs/evidence/3732/R4-prefix-pagination.txt`
- `docs/evidence/3732/R5-regression-build.txt`
- `docs/evidence/3732/R6-docs-static.txt`
- `docs/evidence/3732/evidence.json`
- `docs/evidence/3732/pre-ready-3732.json`
- `docs/evidence/3732/work-summary.md`
- `docs/evidence/3732/changed-files.txt`

*Model: DeepSeek V4.1 Flash 1214*

