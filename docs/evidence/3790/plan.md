## Accepted Plan (Rev 1)

Issue: #3790 — [Follow-up of #3761] [Enhancement][H5/weapp] 我的租赁筛选交互与选项两端对齐
Checks-Index: v1
Tags: enhancement, status:todo, ui, frontend, code:js

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,ui,frontend,code:js" --files "frontend-mobile/src/utils/leaseFilters.mjs,frontend-mobile/src/components/LeaseFilterBar.jsx,frontend-mobile/src/pages/MyLeases.jsx,frontend-mobile/src/pages-weapp/MyLeases.jsx,frontend-mobile/src/utils/leaseFilters.test.mjs,frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx,docs/cases/h5-weapp-differences.md,scripts/verify-3790.sh,docs/evidence/3790/plan.md,docs/evidence/3790/R1-filter-options-unit.txt,docs/evidence/3790/R2-filter-ui-render.txt,docs/evidence/3790/R3-existing-tests-regression.txt,docs/evidence/3790/R4-lint-build-docs.txt,docs/evidence/3790/evidence.json,docs/evidence/3790/pre-ready-3790.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend`（流程/框架标签，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED <module>`；`frontend-ui-interaction-check` / `render-smoke-check` 由 R2/R3 真实 `render(` + `fireEvent` + `screen` + `waitFor` + 角色×状态沙盘承担；`i18n-scan` 仅复用既有中文文案、不新增 locale/导出；`api-path-check` / `contract-check` 无新增/修改接口与结构性契约；`core-doc-check` / `core-update-audit` 已只读核对核心文档并登记 Core Update；其余未选模块按不触发处理。
> * **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / `selector` / `api-endpoint-check` / `plan-lint`），未运行 `node --test` / `vitest` / `npm run build` / `eslint` / `make` / 全量 pre-ready，未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：本单按 Issue 约束同步核心文档 `docs/cases/h5-weapp-differences.md`（登记两端筛选收敛、更新 C3 状态）；先文档后代码，详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `75a0761a5`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | H5 `MyLeases` 顶部两级主 Tab（`进行中` / `已完成`）+ 二级 chips；`active` 子筛为 `全部/未支付/待发货/已发货/租赁中/已超期/归还中`，`completed` 子筛仅 `已完成/已取消`（缺 `全部`、`已归还`、`已过户`；进入已完成 Tab 重置 `subFilter=''` 后无任何子筛高亮）；`initTab` 的已完成集合仅 `returned/completed/cancelled`（缺 `transferred`）；`subFilter` 为空时客户端按 `MAIN_INCLUDE[mainTab]` 过滤 | `frontend-mobile/src/pages/MyLeases.jsx:13-32,68-79,119-121,157-187` | H5 与 weapp 选项集合/顺序/交互均不一致；已完成 Tab 的「全部」缺 chip 导致选中态缺失 |
| F2 | weapp `MyLeases` 为独立副本，仅单个 `Picker` 下拉，扁平 `FILTERS` 11 项（`全部订单/未支付/待发货/已发货/租赁中/已超期/归还中/已完成/已取消/已归还/已过户`），无主 Tab、无按组过滤；`selectedFilter` 直接作为 `status` 请求参数 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:11-23,69-72,108-118,151-166` | 与 H5 的两级「主 Tab + 横向 chips」交互/选项/文案不一致 |
| F3 | 既有带参入口：H5 `我的 → 待支付/服务中` → `/my-leases?status=reserved/in_lease`、会员中心「租赁历史」→ `/my-leases?status=completed`；weapp Profile `goMyLeasesStatus(''/'reserved'/'in_lease')` → `/pages-weapp/my-leases/index[?status=...]` | `frontend-mobile/src/pages/Profile.jsx:446,458,465`；`frontend-mobile/src/pages/MembershipCenter.jsx:218`；`frontend-mobile/src/pages-weapp/Profile.jsx:386-389,562,574,581` | 统一方案必须保留 `?status=reserved/in_lease/completed` 的初始化语义 |
| F4 | 横向 `ScrollView scrollX` 的 H5 overflow 契约已由 #3381 落在 `taro-shim.js`（`overflowX:'auto'` + `overflowY:'hidden'` + `maxWidth:'100%'` + `data-scroll-x="1"`），weapp 原生 `<scroll-view scroll-x>` 自带横滑；weapp 页面可复用共享组件（既有 `pages-weapp/*` 已 import `../components/*`）；weapp 样式禁区：新控件全用内联 style + Taro 组件、禁原生 HTML 交互/媒体标签、禁 Tailwind 硬禁区类 | `frontend-mobile/src/taro-shim.js:51-95`；`frontend-mobile/src/pages-weapp/Checkout.jsx:12`；`AGENTS.md` §前端流程可达性审计/weapp 样式禁区/#1831 | 统一筛选条可在 H5/weapp 共用同一组件，横向条两端都不撑宽页面 |
| F5 | 既有测试：`h5-scroll-family-3376.test.jsx` 渲染 H5 `MyLeases` 并断言 `进行中` 位于列表滚动容器之外、header 在外、`归还` 末控件与滚动三件套；`scroll-pagination-3372.test.jsx` 断言 `MyLeases` 触底请求 `page=2`；`profile-nav-layout-3764.test.jsx` 断言顾客「待支付」跳转 `/my-leases?status=reserved`；develop 上无 weapp `MyLeases` Picker 行为测试（`my-leases-filter-persist-3760.test.jsx` 仅在 `origin/issue-3760` 分支，非 baseline） | `frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx:111-180`；`scroll-pagination-3372.test.jsx:1-280`；`profile-nav-layout-3764.test.jsx:350-380` | 保留两级主 Tab 可让既有 H5 断言不改；新增统一后渲染测试覆盖两端选项/交互/入参 |
| F6 | 差异登记：`docs/cases/h5-weapp-differences.md` §4 C3「双实现页漂移（…MyLeases…）」未登记 MyLeases 筛选收敛；§2.1「已核对一致的行为」无 MyLeases 行；`docs/spec/ui/ui.md:794,798,1430` 记录 `/my-leases` 入口、`MyLeases「已完成」Tab` 与二级页语义（无一/二级筛选项细则，两级 Tab 方案与之保持兼容） | `docs/cases/h5-weapp-differences.md:84-97`；`docs/spec/ui/ui.md:225,794,798,1430` | 按 Issue 约束同步差异登记；`ui.md` 无冲突无需修改 |
| F7 | 列表数据源：`GET /api/orders` 仅支持单值 `status = ?` 精确过滤（无多状态参数）；H5/weapp 均只读消费 `page`/`page_size`/`status` | `backend/main.go:784`；`backend/handlers/order.go:42-114`；两页 fetch 逻辑 | 本单不改后端/请求参数；统一后两端均采用「`subFilter` 非空 → `status=<key>` 服务端过滤；`subFilter` 为空 → 无 status + 客户端按 Tab 组过滤」的同一语义 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 约束 / 验收建议 | 具体处置步骤 |
|---|---|
| H5/weapp 同选项、同顺序、同文案 | 新增 `frontend-mobile/src/utils/leaseFilters.mjs` 作为唯一 owner：`LEASE_MAIN_TABS`（`active: 进行中` / `completed: 已完成`）、`LEASE_SUB_FILTERS`（active 7 项、completed 5 项，含 `全部`/`已归还`/`已过户`）、`LEASE_MAIN_INCLUDE`、`leaseInitFilter`、`filterLeaseOrders`；新增共享 `LeaseFilterBar.jsx` 两端复用同一渲染；删除 weapp `Picker`/`FILTERS` 与 H5 页面内重复常量；R1 断言选项/顺序/文案精确相等，R2 断言两端 DOM 选项序列逐项相等 |
| H5/weapp 同交互预期 | `LeaseFilterBar` 统一两级交互：主 Tab 点击切换分组并重置子筛为 `全部`；二级横向 chips 点击设 `subFilter`；两端共用 `filterLeaseOrders` 与相同的 fetch 参数语义；R2 在 H5（`MemoryRouter`）与 weapp（Taro stub）各跑真实 `render(` + `fireEvent` 断言高亮/切换/请求/列表结果 |
| 保留既有 `?status=` 入参入口语义 | `leaseInitFilter(status)` 统一映射：`completed/returned/cancelled/transferred` → `completed` Tab，其余（含 `reserved`/`in_lease`）→ `active` Tab，`subFilter = status`；H5 从 `searchParams.get('status')`、weapp 从 `router.params.status` 初始化；R2 双端回归 `?status=in_lease`、`?status=completed`、`?status=reserved`（并验证 `transferred` 落已完成 Tab） |
| 与 #3760 协同，不引入新的端间差异 | 本单不实现返回后筛选持久化（#3760 独立、不合并/不依赖）；两端统一为同一状态模型 `{mainTab, subFilter}` + 同一 `leaseInitFilter`，后续 #3760 可在两端复用同一解析/持久化契约；`docs/cases/h5-weapp-differences.md` §2.1 新增「我的租赁筛选交互/选项/文案」一致行并更新 C3，明确无新增端间差异 |
| 横向筛选条不撑宽页面（#3381） | `LeaseFilterBar` 使用 `ScrollView scrollX enhanced showScrollbar={false}`（H5 走 #3381 既有 `overflowX:'auto'` 契约；weapp 原生 scroll-x），内层 `display:flex; whiteSpace:nowrap`，chips `flexShrink:0`，调用方不手写 `overflowX`；R2 断言 H5 筛选条 `data-scroll-x="1"` 且 `style.overflowX==='auto'`，R4 fresh weapp 构建 + wxml 原生 HTML 探针 |
| 不改后端/计算口径 | 仅前端页面与共享组件/常量 + 差异文档；不修改 `backend/**`、`database/**`、任何路由/响应字段；端点表仅列既有 `GET /api/orders` |
| 验收：双端渲染断言 + 回归 | R1 新纯函数单测 `frontend-mobile/src/utils/leaseFilters.test.mjs`；R2 新渲染测试 `my-leases-filter-unify-3790.test.jsx`（H5+weapp）；R3 回归既有 3 个 page-smoke 文件（不改语义）；R4 ESLint+build:h5/build:weapp+wxml 探针+文档/端点检查 |

## Core Update

[Core Update Required] —— 本单按 Issue 约束同步核心文档中的 H5↔weapp 差异登记，先文档后代码。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/cases/h5-weapp-differences.md` | §2.1「已核对一致的行为」无「我的租赁筛选」行；§4 C3 仅列「双实现页漂移（…MyLeases…）」未说明筛选已收敛 | ① §2.1 新增一行：「我的租赁筛选交互/选项/文案（#3790）」：H5/weapp 共用 `LeaseFilterBar` + `leaseFilters.mjs`，主 Tab `进行中/已完成` + 二级横向 chips（进行中：全部/未支付/待发货/已发货/租赁中/已超期/归还中；已完成：全部/已完成/已取消/已归还/已过户），`?status=` 入口同一映射，横向筛选条不撑宽页面（#3381 契约）；② §4 C3 行补充「MyLeases 筛选交互已收敛（#3790），其余页面漂移仍待 D1」 | 对应 Issue 约束「如需修改两端差异登记，同步 `docs/cases/h5-weapp-differences.md`」；登记收敛，避免新增未覆盖的端间差异；核心文档 `docs/spec/ui/ui.md` 已读：`/my-leases` 路由、入口与「MyLeases『已完成』Tab」描述在两级 Tab 方案下仍成立，无冲突、不改；`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`README.md` 不涉及筛选交互变化，不改 |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/utils/leaseFilters.mjs`（共享筛选契约唯一 owner）

导出以下常量与纯函数（H5/weapp/测试共用，避免两端漂移）：

- `LEASE_MAIN_TABS = [{ key: 'active', label: '进行中' }, { key: 'completed', label: '已完成' }]`
- `LEASE_SUB_FILTERS`：
  - `active`: `[ {key:'',label:'全部'}, {key:'reserved',label:'未支付'}, {key:'paid',label:'待发货'}, {key:'shipped',label:'已发货'}, {key:'in_lease',label:'租赁中'}, {key:'expired',label:'已超期'}, {key:'returning',label:'归还中'} ]`
  - `completed`: `[ {key:'',label:'全部'}, {key:'completed',label:'已完成'}, {key:'cancelled',label:'已取消'}, {key:'returned',label:'已归还'}, {key:'transferred',label:'已过户'} ]`
- `LEASE_COMPLETED_STATUSES = ['returned', 'completed', 'cancelled', 'transferred']`
- `LEASE_MAIN_INCLUDE = { active: ['reserved', 'paid', 'pending_shipment', 'shipped', 'in_lease', 'expired', 'returning'], completed: ['returned', 'completed', 'cancelled', 'transferred'] }`
- `leaseInitFilter(status = '')`：`normalized = typeof status === 'string' ? status.trim() : ''`；`mainTab = LEASE_COMPLETED_STATUSES.includes(normalized) ? 'completed' : 'active'`；返回 `{ mainTab, subFilter: normalized }`（保留未知状态原样，兼容既有行为）。
- `filterLeaseOrders(list = [], mainTab = 'active', subFilter = '')`：`subFilter` 非空 → 直接返回列表（服务端已按 `status` 精确过滤，不客户端二次过滤）；`subFilter` 为空 → 过滤 `o?.status ∈ LEASE_MAIN_INCLUDE[mainTab]`；非数组安全返回 `[]`。
- 不引入任何 `'全部订单'` 旧文案；不新增其他状态枚举/后端字段；不改 `STATUS_LABELS`/`STATUS_COLORS` 既有映射。

### 1.2 `frontend-mobile/src/components/LeaseFilterBar.jsx`（H5/weapp 共享控件）

- props：`{ mainTab, subFilter, onMainTabChange, onSubFilterChange }`。
- 仅使用 Taro `View` / `Text` / `ScrollView`（无原生 HTML 交互/媒体标签；不用 `Button`，避免 weapp 原生 button 默认 margin/padding；不新增 Tailwind weapp 禁区类，全部内联 style）。
- 根 `View data-testid="leases-filter-bar"` 渲染：
  1. 主 Tab 行（内联 `display:flex`、左右 `paddingLeft/Right:16`、`paddingTop:12`、`paddingBottom:4`）：按 `LEASE_MAIN_TABS` 顺序渲染可点击 `View`，`data-testid={`leases-main-tab-${tab.key}`}`、`data-active={active ? '1' : '0'}`；激活态黑底白字（`backgroundColor:'#000'`、`color:'#fff'`），非激活白底灰字（`backgroundColor:'#fff'`、`color:'#71717a'`）；`display:flex; alignItems:center; justifyContent:center; flexShrink:0` 确保文字居中（回应 #1411 对齐问题）；点击调用 `onMainTabChange(tab.key)`。
  2. 二级横向 `ScrollView scrollX enhanced showScrollbar={false} data-testid="leases-subfilter-scroll"`（style `paddingLeft/Right:16, paddingTop/Bottom:8, width:'100%', boxSizing:'border-box'`），内层 `View` `display:flex; whiteSpace:'nowrap'`，按 `LEASE_SUB_FILTERS[mainTab]` 顺序渲染 chips：`data-testid={`leases-subfilter-${f.key || 'all'}`}`、`data-active={subFilter === f.key ? '1' : '0'}`、`flexShrink:0`、`display:flex; alignItems:center; justifyContent:center`、`padding:'4px 12px'`、`borderRadius:999`、`fontSize:12`、`fontWeight:700`；激活黑底白字/非激活白底灰字；点击调用 `onSubFilterChange(f.key)`。chips 之间用 `marginRight:8`（最后一个 0），避免依赖 `gap` 平台差异。
- 横向条在 H5 由 `taro-shim.js` 注入 `overflowX:'auto'` + `overflowY:'hidden'` + `maxWidth:'100%'` + `data-scroll-x="1"`（#3381）；weapp 原生 `<scroll-view scroll-x>` 自带横滑；调用方不写 `overflowX`。

### 1.3 H5 `frontend-mobile/src/pages/MyLeases.jsx`

- import `LeaseFilterBar` 与 `{ leaseInitFilter, filterLeaseOrders } from '../utils/leaseFilters.mjs'`。
- 删除页面内 `MAIN_TABS`、`SUB_FILTERS`、`MAIN_INCLUDE` 常量（唯一 owner 迁到 `leaseFilters.mjs`）。
- 初始化：保留 `initStatus = searchParams.get('status') || ''`；`const { mainTab: initMainTab, subFilter: initSubFilter } = leaseInitFilter(initStatus)`；`useState(initMainTab)` / `useState(initSubFilter)`；不改 `useSearchParams` 用法，不新增 URL 持久化（#3760 范围）。
- fetch effect：`statusKey = subFilter || ''`；`if (statusKey) url += '&status=' + statusKey`；拿到 `list` 后 `list = filterLeaseOrders(list, mainTab, subFilter)`（替换原 `if (!subFilter) list = list.filter(...)`）；依赖保持 `[page, baseUrl, mainTab, subFilter]`；重置 effect 依赖保持 `[baseUrl, mainTab, subFilter]`。
- 渲染：用 `<LeaseFilterBar mainTab={mainTab} subFilter={subFilter} onMainTabChange={(tab) => { setMainTab(tab); setSubFilter('') }} onSubFilterChange={(key) => setSubFilter(key)} />` 替换原「Main Tabs + Sub Filters」两块；位置仍在 `H5PageHeader` 与纵向列表 `ScrollView data-testid="my-leases-scroll"` 之间（保持页首/Tab 在滚动容器外，满足 #3376）。
- 不改订单卡片、按钮、分页、取消、导航、`isStaff`、i18n 文案。

### 1.4 weapp `frontend-mobile/src/pages-weapp/MyLeases.jsx`

- import 移除 `Picker`，新增 `LeaseFilterBar` 与 `{ leaseInitFilter, filterLeaseOrders } from '../utils/leaseFilters.mjs'`；删除 `FILTERS` 常量。
- 初始化：`initStatus = routerParams.status || ''`；`const { mainTab: initMainTab, subFilter: initSubFilter } = leaseInitFilter(initStatus)`；`useState(initMainTab)` / `useState(initSubFilter)`。
- 重置 effect 依赖 `[baseUrl, mainTab, subFilter, refreshKey]`；fetch effect：`statusKey = subFilter || ''`、`if (statusKey) url += '&status=' + statusKey`、`list = filterLeaseOrders(list, mainTab, subFilter)`、依赖 `[page, baseUrl, mainTab, subFilter, refreshKey]`。
- 渲染：用 `<LeaseFilterBar mainTab={mainTab} subFilter={subFilter} onMainTabChange={(tab) => { setMainTab(tab); setSubFilter('') }} onSubFilterChange={(key) => setSubFilter(key)} />` 替换原 Picker Filter bar 块（位于纵向 ScrollView 之前）。
- 保留 `useDidShow` 刷新语义、`nav()`、卡片样式、订单按钮、取消、分页；不新增原生 HTML 标签、不改薄壳/路由配置/`app.config.ts`。

### 1.5 `docs/cases/h5-weapp-differences.md`

- 按 `## Core Update` 更新 §2.1 与 §4 C3；先改文档再改代码；不修改其他条目。

### 1.6 测试与证据 runner

- `frontend-mobile/src/utils/leaseFilters.test.mjs`（Node 22 `node --test`）：
  - 断言 `LEASE_MAIN_TABS` 精确等于 `[{key:'active',label:'进行中'},{key:'completed',label:'已完成'}]`。
  - 断言 `LEASE_SUB_FILTERS.active` keys/labels 精确序列 `[全部,未支付,待发货,已发货,租赁中,已超期,归还中]`；`completed` 精确序列 `[全部,已完成,已取消,已归还,已过户]`；断言所有 label 中不含旧 weapp 文案 `全部订单`（负例）。
  - 断言 `leaseInitFilter` 对 `''`、`reserved`、`in_lease`、`completed`、`cancelled`、`returned`、`transferred` 的映射（`reserved/in_lease/'' → active`，`completed/cancelled/returned/transferred → completed`）。
  - 断言 `filterLeaseOrders`：`active` + 空子筛仅保留 `reserved/paid/pending_shipment/shipped/in_lease/expired/returning`，排除 `completed/returned/cancelled/transferred`；`completed` + 空子筛仅保留 `returned/completed/cancelled/transferred`，排除 active；非空 `subFilter` 原样返回（不二次过滤）；非数组返回 `[]`（负例/边界）。
  - 每个 token 全文件仅 emit 一次：`FILTER_TABS_OK=1`、`FILTER_ACTIVE_OPTIONS_OK=1`、`FILTER_COMPLETED_OPTIONS_OK=1`、`FILTER_INIT_MAP_OK=1`、`FILTER_CLIENT_FILTER_OK=1`、`FILTER_LEGACY_LABEL_ABSENT=1`、`FILTER_UNIT_EXIT=0`。
- `frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor` + `cleanup`）：
  - 统一 fetch 桩（`apiFetch` 走 `globalThis.fetch`）：无 status 请求返回混合 fixture（`ord-reserved=reserved`、`ord-paid=paid`、`ord-lease=in_lease`、`ord-completed=completed`、`ord-returned=returned`、`ord-cancelled=cancelled`、`ord-transferred=transferred`，`{code:20000,data:{list,total}}`）；带 `status=<key>` 按 status 过滤返回对应子集；测试前后清理 localStorage 与 stub。
  - H5 `MemoryRouter`（`/my-leases`、`/my-leases?status=reserved|in_lease|completed`）：断言主 Tab 文本/顺序、各 Tab 子筛 chips 文本/顺序精确数组、`leases-filter-bar` 位于 `my-leases-scroll` 之外、`leases-subfilter-scroll` 具 `data-scroll-x="1"` 且 `style.overflowX === 'auto'`；点击 `leases-main-tab-completed` → 子筛变为已完成序列且 `leases-subfilter-all` `data-active="1"`；点击 `leases-subfilter-in_lease` → 请求 URL 含 `status=in_lease`、该 chip `data-active="1"`；切 Tab → 子筛重置 `全部` 且请求不再带旧 status；`?status=reserved/in_lease/completed` 初始化对应主 Tab/子筛高亮与请求参数，`?status=transferred` 落已完成 Tab + 已过户 chip；产出 `H5_FILTER_LAYOUT_OK=1`、`H5_FILTER_INTERACTION_OK=1`、`H5_ENTRY_STATUS_OK=1`。
  - weapp 渲染 `pages-weapp/MyLeases`（`window.history.replaceState` 设置 `/pages-weapp/my-leases/index[?status=...]`，Taro stub 提供 `getCurrentInstance().router.params`/`useDidShow`/导航；或按既有测试模式 mock platform）：断言相同主 Tab/子筛选项与顺序、无旧 `Picker`（`container.querySelector('select')` 为 null、无 `全部订单` 文案）、交互（Tab 切换/子筛点击/请求 status/列表按组过滤）与 `?status=in_lease|completed` 初始化一致；产出 `WEAPP_FILTER_LAYOUT_OK=1`、`WEAPP_FILTER_INTERACTION_OK=1`、`WEAPP_ENTRY_STATUS_OK=1`、`WEAPP_PICKER_REMOVED=1`。
  - 跨端逐项比对两端 DOM 选项文本序列（主 Tab + 两 Tab 子筛）相等，产出 `FILTER_OPTIONS_PARITY_OK=1`；全文件汇总 `FILTER_RENDER_EXIT=0`。
  - 负例/反例断言：任一 chip 缺失/顺序不同/文案不同、weapp 仍渲染 Picker/`全部订单`、`?status=` 落错 Tab/未发 status、切 Tab 未清旧子筛、横向条约无 overflowX 契约 → 对应断言失败或 token 反向。
- `scripts/verify-3790.sh`（证据 runner，遵循 #3046）：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3790`；末行 `verify_lib_finish 3790`；dirty 排除 `docs/evidence/3790` 与 `tmp`；支持 `r1|r2|r3|r4|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 缺失/依赖缺失 exit 2；产物只写 `docs/evidence/3790/`；不跑全量 `npm run smoke`。
  - `r1`：Node 22 `cd frontend-mobile && node --test src/utils/leaseFilters.test.mjs`；收集/校验 R1 tokens 与退出码。
  - `r2`：Node 22 `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/my-leases-filter-unify-3790.test.jsx`（不跑全量 smoke）；收集/校验 R2 tokens 与退出码。
  - `r3`：Node 22 定向 vitest 运行 `h5-scroll-family-3376.test.jsx`、`scroll-pagination-3372.test.jsx`、`profile-nav-layout-3764.test.jsx`（3 文件，捕获退出码与输出中的 `MYLEASES_HEADER_OUTSIDE=1`/`MYLEASES_TABS_OUTSIDE=1`/`MYLEASES_LAST_ACTION_IN_SCROLL=1`/`LEASES_PAGE2=1`/`LEASES_EARLY=0`/`R2_CUSTOMER_BADGE_PRESERVED=1` 并据此 emit R3 tokens）。
  - `r4`：Node 22 `./node_modules/.bin/eslint --no-ignore -f json` 检查 4 个改动源文件（`no-undef` 计数=0）；`rm -rf dist-h5 dist-weapp` 后 fresh `npm run build:h5` 与 `npm run build:weapp`；wxml 原生 HTML 探针（排除 `base.wxml`）计数；`grep -Fq '#3790' docs/cases/h5-weapp-differences.md` 与 `MyLeases` 收敛行检查；`bash scripts/api-endpoint-check.sh --check docs/evidence/3790/plan.md` 要求 `UNKNOWN=0` 且 `TOTAL>0`；按实际结果 emit R4 tokens。

## 被翻转的既有断言（语义变更强制清单）

无。本单保留 H5 现有两级主 Tab 与 active 子筛，仅扩展 completed 子筛（新增 `全部`/`已归还`/`已过户`，为加法变更，无既有断言断言其不存在）、统一 weapp 为同一两级 chips（develop 上无既有 weapp Picker 断言）；`h5-scroll-family-3376` / `scroll-pagination-3372` / `profile-nav-layout-3764` 全部语义与 token 保持不变，R3 回归全绿。`origin/issue-3760` 分支上的 `my-leases-filter-persist-3760.test.jsx` 不在 baseline，不纳入本单。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享筛选契约：主 Tab/子筛选项顺序与文案、`?status=` 初始化映射、按 Tab 组客户端过滤纯函数 | `frontend-mobile/src/utils/leaseFilters.mjs`、`frontend-mobile/src/utils/leaseFilters.test.mjs`、`scripts/verify-3790.sh` | `bash scripts/verify-3790.sh r1`（`cd frontend-mobile && node --test src/utils/leaseFilters.test.mjs`） | 纯模块单测：选项/顺序/文案精确断言 + init 映射 + 客户端过滤正负例 | mobile utils（Node 22 `node --test`） | 主 Tab/两级子筛选项与文案精确匹配；`reserved/in_lease/'' → active`、`completed/cancelled/returned/transferred → completed`；空子筛按组过滤、非空子筛原样返回；旧文案 `全部订单` 不存在；tokens `FILTER_TABS_OK=1` `FILTER_ACTIVE_OPTIONS_OK=1` `FILTER_COMPLETED_OPTIONS_OK=1` `FILTER_INIT_MAP_OK=1` `FILTER_CLIENT_FILTER_OK=1` `FILTER_LEGACY_LABEL_ABSENT=1` `FILTER_UNIT_EXIT=0` | `bash scripts/verify-3790.sh r1` → `docs/evidence/3790/R1-filter-options-unit.txt` |
| R2 H5/weapp 真实渲染与交互：统一主 Tab + 横向 chips 选项/顺序/激活态、Tab 切换重置、子筛请求 status、按组过滤、`?status=` 入参回归、weapp 旧 Picker 移除、H5 横向滚动契约（#3381） | `frontend-mobile/src/components/LeaseFilterBar.jsx`、`frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages-weapp/MyLeases.jsx`、`frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx`、`scripts/verify-3790.sh` | `bash scripts/verify-3790.sh r2`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`；H5 `MemoryRouter` + weapp Taro stub） | `/my-leases` 与 `/pages-weapp/my-leases/index` 初始/切 Tab/点子筛；`?status=reserved/in_lease/completed/transferred` 双端入口；weapp 旧 Picker 缺席负例 | mobile H5 + weapp 真实 DOM（render） | 两端主 Tab 与两 Tab 子筛选项/顺序/文案逐项一致；H5 筛选条在列表滚动容器外且 `data-scroll-x="1"`/`overflowX=='auto'`；切 Tab 重置 `全部` 且清旧 status；点子筛请求带 `status=<key>`、激活态 `data-active="1"`；无子筛时按 Tab 组过滤；`?status=` 落正确 Tab/子筛；weapp 无 `<select>`/`全部订单`；tokens `H5_FILTER_LAYOUT_OK=1` `WEAPP_FILTER_LAYOUT_OK=1` `FILTER_OPTIONS_PARITY_OK=1` `WEAPP_PICKER_REMOVED=1` `H5_FILTER_INTERACTION_OK=1` `WEAPP_FILTER_INTERACTION_OK=1` `H5_ENTRY_STATUS_OK=1` `WEAPP_ENTRY_STATUS_OK=1` `FILTER_RENDER_EXIT=0` | `bash scripts/verify-3790.sh r2` → `docs/evidence/3790/R2-filter-ui-render.txt` |
| R3 既有 MyLeases 相关 page-smoke 回归（H5 滚动三件套/Tab 外置、触底分页、Profile 带参入口跳转） | `frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`、`frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`、`scripts/verify-3790.sh` | `bash scripts/verify-3790.sh r3`（Node 22 vitest 真实 `render(` + `fireEvent` + `screen` + `waitFor` 运行 3 个既有 page-smoke 文件） | fix commit 后干净工作树；既有 H5 MyLeases 滚动/分页与 Profile 入口用例，不改语义 | mobile H5 真实 DOM（render） | 3 个既有测试文件全部通过（exit 0）；`MYLEASES_HEADER_OUTSIDE=1`/`MYLEASES_TABS_OUTSIDE=1`/`MYLEASES_LAST_ACTION_IN_SCROLL=1`/`LEASES_PAGE2=1`/`LEASES_EARLY=0`/`R2_CUSTOMER_BADGE_PRESERVED=1` 均保留；tokens `EXISTING_REGRESSION_FILES=3` `EXISTING_REGRESSION_EXIT=0` `MYLEASES_SCROLL_TOKENS_OK=1` `LEASES_PAGINATION_OK=1` `PROFILE_LEASES_ENTRY_OK=1` | `bash scripts/verify-3790.sh r3` → `docs/evidence/3790/R3-existing-tests-regression.txt` |
| R4 静态回归：变更源文件 ESLint、fresh H5/weapp 构建、weapp wxml 原生 HTML 探针、差异登记文档与端点检查（静态行 Owner 豁免见 Decision Lock D7） | `frontend-mobile/src/utils/leaseFilters.mjs`、`frontend-mobile/src/components/LeaseFilterBar.jsx`、`frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages-weapp/MyLeases.jsx`、`docs/cases/h5-weapp-differences.md`、`scripts/verify-3790.sh` | `bash scripts/verify-3790.sh r4`（Node 22 ESLint JSON + `rm -rf dist-h5 dist-weapp` 后 `npm run build:h5`/`npm run build:weapp` + wxml 探针 + 文档 grep + `api-endpoint-check.sh --check docs/evidence/3790/plan.md`） | fix commit 后干净工作树；Node 22；fresh 构建产物；差异文档已先更新 | mobile H5 + weapp 构建产物 + 文档/端点静态检查 | ESLint exit 0 且 `no-undef=0`；`build:h5`/`build:weapp` exit 0；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签文件数=0；差异文档含 `#3790` 与 MyLeases 收敛行；端点检查 `UNKNOWN=0`；tokens `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `DOC_DIFF_3790=1` `ENDPOINT_UNKNOWN=0` `LINT_BUILD_DOCS_EXIT=0` | `bash scripts/verify-3790.sh r4` → `docs/evidence/3790/R4-lint-build-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | command | Node 22 `node --test` 纯函数/常量/映射与正负例断言 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 MemoryRouter + weapp Taro stub）选项/交互/入参回归 |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor` 既有 3 个 page-smoke 回归 |
| R4 | static | Node 22 ESLint + fresh `npm run build:h5`/`build:weapp` + wxml 原生 HTML 探针 + 差异文档 grep + 端点检查（无 UI 行为声称；UI 行为由 R2/R3 承担；Owner 豁免见 Decision Lock D7） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 纯输入：`LEASE_MAIN_TABS`/`LEASE_SUB_FILTERS`/`leaseInitFilter`/`filterLeaseOrders` 常量与混合状态订单数组（含 `reserved/paid/pending_shipment/shipped/in_lease/expired/returning/completed/cancelled/returned/transferred`） | `bash scripts/verify-3790.sh r1`（`cd frontend-mobile && node --test src/utils/leaseFilters.test.mjs`） | `docs/evidence/3790/R1-filter-options-unit.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`FILTER_TABS_OK=1` `FILTER_ACTIVE_OPTIONS_OK=1` `FILTER_COMPLETED_OPTIONS_OK=1` `FILTER_INIT_MAP_OK=1` `FILTER_CLIENT_FILTER_OK=1` `FILTER_LEGACY_LABEL_ABSENT=1` `FILTER_UNIT_EXIT=0` | 任一项缺失/顺序或文案不符（如 `全部订单` 仍存在、completed 缺 `全部/已归还/已过户`）、`transferred` 映射到 active、空子筛未按组过滤、非空子筛被二次过滤、非数组崩溃 → 对应 token=0 或 `FILTER_UNIT_EXIT` 非 0 |
| R2 | jsdom + `MemoryRouter`（H5）与 weapp Taro stub；customer token；fetch 桩返回混合订单（`ord-reserved=reserved`、`ord-paid=paid`、`ord-lease=in_lease`、`ord-completed=completed`、`ord-returned=returned`、`ord-cancelled=cancelled`、`ord-transferred=transferred`）并按 URL `status` 返回子集；URL 分别初始 `/my-leases`、`?status=reserved/in_lease/completed/transferred` 与 `/pages-weapp/my-leases/index[?status=...]` | `bash scripts/verify-3790.sh r2`（真实 `render(` H5/weapp `MyLeases`，`fireEvent.click` Tab/chip，`screen`/`waitFor`） | `docs/evidence/3790/R2-filter-ui-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_FILTER_LAYOUT_OK=1` `WEAPP_FILTER_LAYOUT_OK=1` `FILTER_OPTIONS_PARITY_OK=1` `WEAPP_PICKER_REMOVED=1` `H5_FILTER_INTERACTION_OK=1` `WEAPP_FILTER_INTERACTION_OK=1` `H5_ENTRY_STATUS_OK=1` `WEAPP_ENTRY_STATUS_OK=1` `FILTER_RENDER_EXIT=0` | 任一选项/顺序/文案两端不一致；weapp 仍渲染 `<select>`/Picker/`全部订单`；Tab 切换未重置 `全部` 或未清旧 status；点子筛请求缺 `status=<key>` 或激活态非 `data-active="1"`；`?status=` 落错 Tab/子筛或请求缺 status；H5 筛选条无 `data-scroll-x="1"`/`overflowX!='auto'`；`?status=transferred` 落 active → 对应 token=0 或 `FILTER_RENDER_EXIT` 非 0 |
| R3 | fix commit 后干净工作树；既有 3 个 page-smoke 的原始 fixture（`h5-scroll-family-3376` MyLeases 单、`scroll-pagination-3372` 20 条 paid、`profile-nav-layout-3764` 顾客角标/入口） | `bash scripts/verify-3790.sh r3`（Node 22 vitest 真实 `render(` 运行 3 个既有文件） | `docs/evidence/3790/R3-existing-tests-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`EXISTING_REGRESSION_FILES=3` `EXISTING_REGRESSION_EXIT=0` `MYLEASES_SCROLL_TOKENS_OK=1` `LEASES_PAGINATION_OK=1` `PROFILE_LEASES_ENTRY_OK=1` | 任一既有测试失败或 token=0；回归文件数非 3；`MYLEASES_HEADER_OUTSIDE`/`MYLEASES_TABS_OUTSIDE`/`MYLEASES_LAST_ACTION_IN_SCROLL`/`LEASES_PAGE2=1`/`LEASES_EARLY=0`/`R2_CUSTOMER_BADGE_PRESERVED` 缺失；既有 H5 断言被弱化或删除高亮（如 `进行中` 不再存在）→ 对应 token 非期望值 |
| R4 | fix commit 后干净工作树；Node 22；4 个改动源文件；fresh `dist-h5`/`dist-weapp` 构建产物；`docs/cases/h5-weapp-differences.md` 已含 #3790 行；`docs/evidence/3790/plan.md` | `bash scripts/verify-3790.sh r4`（`eslint --no-ignore -f json` + `rm -rf dist-h5 dist-weapp` + `npm run build:h5` + `npm run build:weapp` + `grep -rlE` wxml 探针 + `grep -Fq '#3790'` + `api-endpoint-check.sh --check`） | `docs/evidence/3790/R4-lint-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `DOC_DIFF_3790=1` `ENDPOINT_UNKNOWN=0` `LINT_BUILD_DOCS_EXIT=0` | ESLint exit 非 0 或 `no-undef` 非 0；`build:h5`/`build:weapp` 非 0 或复用旧 dist；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签（计数>0）；差异文档缺 `#3790`/MyLeases 收敛行；端点检查 `UNKNOWN>0`；任一 token 反向 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3790`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 7 token；R2 9 token；R3 5 token；R4 8 token（与 Evidence Contract 逐字一致）。
- title/section order：两端主 Tab 顺序固定 `进行中` → `已完成`；`进行中` 子筛顺序固定 `全部` → `未支付` → `待发货` → `已发货` → `租赁中` → `已超期` → `归还中`；`已完成` 子筛顺序固定 `全部` → `已完成` → `已取消` → `已归还` → `已过户`；两端 DOM 文本序列逐项相等。
- language：仅复用既有中文文案；新增/复用的用户可见文案为上述精确标签；不新增 locale/导出字段；weapp 不出现原生 HTML 交互/媒体标签。
- derived values：`?status=` 映射由 `leaseInitFilter` 唯一决定；空子筛按 `LEASE_MAIN_INCLUDE[mainTab]` 过滤；非空子筛直接服务端过滤；布尔 token 由真实 DOM/URL/请求/退出码断言计算。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3790` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；pre-ready P5/P20 按既有规则。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3790/R1-filter-options-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3790/R2-filter-ui-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3790/R3-existing-tests-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3790/R4-lint-build-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3790/pre-ready-3790.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3790.sh r1` | `docs/evidence/3790/R1-filter-options-unit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`FILTER_TABS_OK=1` `FILTER_ACTIVE_OPTIONS_OK=1` `FILTER_COMPLETED_OPTIONS_OK=1` `FILTER_INIT_MAP_OK=1` `FILTER_CLIENT_FILTER_OK=1` `FILTER_LEGACY_LABEL_ABSENT=1` `FILTER_UNIT_EXIT=0` | 同左 | 主 Tab/子筛选项缺失、顺序或文案错误、旧 `全部订单` 存在、`?status=` 映射错误、空子筛未按组过滤、非空子筛被二次过滤、非数组崩溃 → 对应 token 反向；`node --test` 失败 → `FILTER_UNIT_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3790.sh r2` | `docs/evidence/3790/R2-filter-ui-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_FILTER_LAYOUT_OK=1` `WEAPP_FILTER_LAYOUT_OK=1` `FILTER_OPTIONS_PARITY_OK=1` `WEAPP_PICKER_REMOVED=1` `H5_FILTER_INTERACTION_OK=1` `WEAPP_FILTER_INTERACTION_OK=1` `H5_ENTRY_STATUS_OK=1` `WEAPP_ENTRY_STATUS_OK=1` `FILTER_RENDER_EXIT=0` | 同左 | 任一端选项/顺序/文案不一致、weapp 仍渲染 Picker/`全部订单`、Tab 切换未重置或未清 status、子筛请求缺 status、`?status=reserved/in_lease/completed/transferred` 落错 Tab/子筛、H5 横向条缺 `data-scroll-x`/`overflowX` 契约 → 对应 token 反向；vitest 失败 → `FILTER_RENDER_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3790.sh r3` | `docs/evidence/3790/R3-existing-tests-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`EXISTING_REGRESSION_FILES=3` `EXISTING_REGRESSION_EXIT=0` `MYLEASES_SCROLL_TOKENS_OK=1` `LEASES_PAGINATION_OK=1` `PROFILE_LEASES_ENTRY_OK=1` | 同左 | 任一既有测试失败或 token=0、回归文件数非 3、既有 H5 scroll/tab 外置/触底分页/Profile 入口 token 缺失、既有断言被弱化 → 对应 token 非期望值 | dev |
| R4 | `bash scripts/verify-3790.sh r4` | `docs/evidence/3790/R4-lint-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_NO_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `DOC_DIFF_3790=1` `ENDPOINT_UNKNOWN=0` `LINT_BUILD_DOCS_EXIT=0` | 同左 | ESLint/构建非 0 或 `no-undef` 非 0、`dist-weapp` 非 `base.wxml` 含原生 HTML 标签（计数>0）、差异文档缺 `#3790`/MyLeases 收敛行、端点检查 `UNKNOWN>0`、复用旧 dist 或跑全量 smoke → 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3790 正文（两端现状、期望、约束：保留 `?status=reserved|in_lease|completed` 入口、与 #3760 协同、差异登记同步、横向筛选条不撑宽页面）；② 当前实现真值：H5 `frontend-mobile/src/pages/MyLeases.jsx:13-32,68-131,157-187`；weapp `frontend-mobile/src/pages-weapp/MyLeases.jsx:11-23,69-126,151-166`；③ 跨端共享控件基线与约束：`frontend-mobile/src/taro-shim.js:51-95`（#3381 横向 overflow 契约）、`frontend-mobile/src/platform/index.js`、weapp 原生滚动/内联样式惯例（#1831）；④ 带参入口：`frontend-mobile/src/pages/Profile.jsx:446,458,465`、`frontend-mobile/src/pages/MembershipCenter.jsx:218`、`frontend-mobile/src/pages-weapp/Profile.jsx:386-389,562,574,581`；⑤ 数据源：`backend/main.go:784` + `backend/handlers/order.go:42-114`（既有 `GET /api/orders` 的 `status`/`page`/`page_size` 查询，仅单值精确匹配）；⑥ 既有测试真值：`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx:111-180`、`scroll-pagination-3372.test.jsx:1-280`、`profile-nav-layout-3764.test.jsx:350-380`；⑦ 文档：`docs/cases/h5-weapp-differences.md` §2.1/§4 C3、`docs/spec/ui/ui.md:225,794,798,1430`、`AGENTS.md` 核心文档与前端审计规则；⑧ 证据框架：`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`verify-3761.sh` 先例、`prompts/checks/verification-matrix.md`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`origin/develop` = `75a0761a5`；`git diff origin/develop -- frontend-mobile/src/pages/MyLeases.jsx frontend-mobile/src/pages-weapp/MyLeases.jsx frontend-mobile/src/components frontend-mobile/src/utils docs/cases/h5-weapp-differences.md docs/spec/ui/ui.md` 应与计划现状一致；若基线已漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` 仅列 `/my-leases` 路由、入口与「MyLeases『已完成』Tab」，两级 Tab + 子筛方案与之兼容，无需修改；`docs/cases/h5-weapp-differences.md` 需按 `## Core Update` 同步；`README.md` 无相关冲突。`#3760` 的 `origin/issue-3760` 分支不在 baseline、不作为依赖；本单仅统一两端筛选交互/选项/文案，持久化由 #3760 单独流转，后续可复用共享 `leaseInitFilter`/状态模型。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders` | `backend/main.go:784`；`handlers.GetOrders` | H5/weapp 我的租赁列表只读消费；既有 `status`/`page`/`page_size` query 用于筛选与分页；本单不改后端/请求参数/响应字段 |

  `bash scripts/api-endpoint-check.sh --check <plan>` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划仅引用注册表内既有端点。
- **工具预检**：analyze 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint` / `contract-tokens --lint-plan`），未运行 Node/vitest/build/eslint/全量 pre-ready/未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。工具盲区：jsdom 不执行真实微信原生渲染/页面栈/像素布局，weapp 以真实 `render(` + Taro stub 覆盖组件树/文本/点击/请求语义，并以 R4 fresh `build:weapp` + wxml 原生 HTML 探针兜底；H5 布局像素（横向筛选条不撑宽）由既有 #3381 `taro-shim` 契约与 R2 的 `data-scroll-x`/`overflowX` 断言兜底，真机观感归 acceptance 人工确认；mock fetch fixture 走与真实接口一致的 `{code:20000,data:{list,total}}` 形状。
- **执行顺序**：先更新 `docs/cases/h5-weapp-differences.md`（Core Update）→ 新增 `leaseFilters.mjs` 与 `LeaseFilterBar.jsx` → 改 H5/weapp `MyLeases.jsx` → 新增 `leaseFilters.test.mjs` 与 `my-leases-filter-unify-3790.test.jsx` → 新增 `scripts/verify-3790.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3790.sh all` 生成 R1–R4 产物 → 生成 `docs/evidence/3790/plan.md` / `evidence.json`（含 `plan_sha256`）/ `pre-ready-3790.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 统一交互方案：沿用 H5 两级「主 Tab（进行中/已完成）+ 横向子筛选 chips」并下沉为 H5/weapp 共享 `LeaseFilterBar` + `leaseFilters.mjs`；不采用 weapp 单 `Picker`（H5 无等效原生 Picker 且验收要求横向筛选条，picker 交互无法两端同构），不采用扁平单行 chips（会移除 `docs/spec/ui/ui.md` 与既有测试依赖的「已完成」Tab 分组语义）。两级方案同时满足 Issue「同选项、同顺序、同交互预期」与「横向筛选条不撑宽页面」 | Architect（Issue 约束 + 既有 H5/ui.md/测试兼容） | 已锁定：R1 选项精确断言；R2 双端渲染 `H5_FILTER_LAYOUT_OK=1` `WEAPP_FILTER_LAYOUT_OK=1` `FILTER_OPTIONS_PARITY_OK=1` `WEAPP_PICKER_REMOVED=1` | 无；若任一端选项/顺序/文案不一致或 weapp 仍保留 Picker 即 FAIL |
| D2 选项/顺序/文案 lock：主 Tab `进行中`/`已完成`；active 子筛 `全部`/`未支付`/`待发货`/`已发货`/`租赁中`/`已超期`/`归还中`；completed 子筛 `全部`/`已完成`/`已取消`/`已归还`/`已过户`（新增 `全部` 修复已完成 Tab 无选中态；补齐 `已归还`/`已过户` 覆盖 weapp 既有选项） | Architect（Issue 期望 + F1/F2） | 已锁定：R1 `FILTER_ACTIVE_OPTIONS_OK=1` `FILTER_COMPLETED_OPTIONS_OK=1` `FILTER_LEGACY_LABEL_ABSENT=1`；R2 `FILTER_OPTIONS_PARITY_OK=1` | 无 |
| D3 `?status=` 入参映射：`leaseInitFilter` 将 `returned/completed/cancelled/transferred` 映射 `completed` Tab，其余（含 `reserved`/`in_lease`/`''`）映射 `active` Tab，`subFilter = trimmed status`；保留既有 `?status=reserved/in_lease/completed` 入口语义并修复 `transferred` 误落 active | Architect（Issue 约束 + F3/F1） | 已锁定：R1 `FILTER_INIT_MAP_OK=1`；R2 `H5_ENTRY_STATUS_OK=1` `WEAPP_ENTRY_STATUS_OK=1` | 无 |
| D4 过滤语义：`subFilter` 非空 → 请求 `status=<key>` 服务端精确过滤、客户端不再二次过滤；`subFilter` 为空 → 请求无 status + `filterLeaseOrders` 按 `LEASE_MAIN_INCLUDE[mainTab]` 过滤（active 含 `pending_shipment`，completed 含 `returned/transferred`）；两端同一纯函数；不改后端 `GET /api/orders` | Architect（Issue 验收 + F7 数据源真值） | 已锁定：R1 `FILTER_CLIENT_FILTER_OK=1`；R2 交互场景双端断言 | 无 |
| D5 与 #3760 协同：本单不实现返回后保留筛选（H5 URL query / weapp storage 持久化不做）；统一两端状态模型 `{mainTab, subFilter}` 与 `leaseInitFilter`，可供 #3760 后续复用，不新增端间差异；不修改 Profile/MembershipCenter 既有入口链接 | Architect（Issue 约束 + #3760 未合并状态） | 已锁定：R2 双端 `?status=` 回归；D8 文档登记；Out of Scope 明确排除持久化 | 无；若实现自行引入单端持久化或新差异即 FAIL |
| D6 检查模块/标签登记：`WARN:CHECK_UNKNOWN_TAG enhancement`/`status:todo`/`frontend` 为流程/框架标签；selector 返回 5 模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`；`diag-feasibility` 结论：不新增 console 诊断日志；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |
| D7 证据形态与静态行豁免：R1 为 command 纯函数行；R2/R3 为 render 行（真实 `render(` + `fireEvent` + `screen` + `waitFor`）；R4 为 `evidence_type: static` 的 ESLint/构建/探针/文档/端点行（无 UI 行为声称，UI 行为由 R2/R3 承担），给予 Owner 豁免（UI static exemption） | Architect（验证矩阵规则） | 已锁定：Evidence Types 登记 `R4 | static`；Decision Lock 本行含 Owner 豁免；plan-lint `E_UI_EVIDENCE` 豁免依据本行 | 无 |
| D8 核心文档/差异登记/范围：Core Update 仅更新 `docs/cases/h5-weapp-differences.md`（§2.1 新增 MyLeases 筛选一致行、§4 C3 标注收敛）；`docs/spec/ui/ui.md` 既有「已完成」Tab/入口描述保持成立不改；`docs/spec/api/api.md`/`features.md`/`permissions.md`/`README.md` 无冲突不改；不改后端/数据库/其他页面/PC/#3760 | Architect（Core Document scan + Issue 约束） | 已锁定：R4 `DOC_DIFF_3790=1`；Out of Scope 登记；实现发现冲突走 `root_cause: plan_gap` 回 Architect | 无 |
| D9 工作量：4 个产品源/文档文件（2 共享 + 2 页面 + 差异文档）+ 2 个新测试 + 1 个证据 runner + 3 个既有测试回归 + 4 条证据 + plan/evidence/pre-ready；无后端/迁移/新端点/新页面/新依赖 | Architect | 已在 `### Workload` 写入 `Size: M` | 无 |

## Out of Scope

- 不修改后端任何代码/字段/路由/响应/查询语义；不改 `GET /api/orders` 的单值 `status` 精确过滤行为（不新增多状态服务端参数），不改数据库模型/迁移。
- 不实现 #3760 的「从订单详情返回后保留筛选」持久化（H5 URL query 同步/weapp storage 持久化均不做）；不改 `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages/MembershipCenter.jsx` 的入口链接与文案。
- 不改 `frontend-mobile/src/pages/MyLeases.jsx` / `frontend-mobile/src/pages-weapp/MyLeases.jsx` 的订单卡片、操作按钮、状态色/标签、分页、取消、导航、`isStaff`、`useDidShow` 刷新逻辑；不改 weapp 薄壳/`app.config.ts`/路由注册。
- 不改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`README.md`（除 `docs/cases/h5-weapp-differences.md` 登记外的核心/说明文档）；不改 `docs/cases/h5-weapp-differences.md` 其他条目。
- 不修改既有测试文件语义（R3 仅执行回归；不删/弱化既有断言）；不引入新页面/新路由/新依赖/新设计系统。
- 不把全量 `npm run smoke`/全量构建/后端测试放入行级 Evidence Contract（行级仅定向 `node --test`、定向 vitest 文件、eslint、fresh build:h5/build:weapp、wxml 探针、文档 grep 与端点检查；全量回归由父/批次 gate 承担）；真机像素/页面栈观感不属本单代码证据，归 acceptance 人工确认。

### Files（变更文件清单）

实现与文档：

- `frontend-mobile/src/utils/leaseFilters.mjs`
- `frontend-mobile/src/components/LeaseFilterBar.jsx`
- `frontend-mobile/src/pages/MyLeases.jsx`
- `frontend-mobile/src/pages-weapp/MyLeases.jsx`
- `docs/cases/h5-weapp-differences.md`

测试与证据 runner：

- `frontend-mobile/src/utils/leaseFilters.test.mjs`
- `frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx`
- `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`
- `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`
- `scripts/verify-3790.sh`

证据与报告：

- `docs/evidence/3790/R1-filter-options-unit.txt`
- `docs/evidence/3790/R2-filter-ui-render.txt`
- `docs/evidence/3790/R3-existing-tests-regression.txt`
- `docs/evidence/3790/R4-lint-build-docs.txt`
- `docs/evidence/3790/plan.md`
- `docs/evidence/3790/evidence.json`
- `docs/evidence/3790/pre-ready-3790.json`

### Workload

- Size: M
- Basis: 3 个前端产品源文件（共享筛选模块 + 共享筛选条组件 + H5/weapp 两页改动）+ 1 个差异文档 + 2 个新测试（Node 单测 + vitest 渲染）+ 1 个证据 runner + 3 个既有测试回归 + 4 条证据 + plan/evidence/pre-ready；无后端/迁移/新端点/新页面；涉及双端交互统一与既有 H5 语义保持
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*

