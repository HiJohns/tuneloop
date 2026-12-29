## Accepted Plan (Rev 2)

Issue: #3760 — [Follow-up of #3739] [Bug][H5/weapp] 从订单详情返回我的租赁后 Tab 重置为进行中
Checks-Index: v1

Tags: bug, code:js, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui" --files "frontend-mobile/src/pages/MyLeases.jsx,frontend-mobile/src/pages-weapp/MyLeases.jsx,frontend-mobile/scripts/page-smoke/my-leases-filter-persist-3760.test.jsx,scripts/verify-3760.sh,docs/evidence/3760/plan.md,docs/evidence/3760/R1-h5-filter-persist.txt,docs/evidence/3760/R2-weapp-filter-persist.txt,docs/evidence/3760/R3-regression-build.txt,docs/evidence/3760/evidence.json,docs/evidence/3760/pre-ready-3760.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（`api-path-check` 未选中但 `plan-lint` 仍调用 `api-endpoint-check.sh`，已只读核对端点表；`frontend-ui-interaction-check` / `render-smoke-check`：R1/R2 用真实 `render(` + `fireEvent` + `screen` 证据覆盖 H5/weapp 交互；`core-doc-check` / `core-update-audit`：已只读核对核心文档，无冲突、无 Core Update；`presentation-contract` / `i18n-scan`：只复用现有中文文案与共享 `LeaseFilterBar` 样式，不新增 locale/section/export；`contract-check`：无后端/接口契约变更，只读消费既有 `GET /api/orders` 的 `status`/`page`/`page_size` 查询参数）。
> **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `git grep` / `rg` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `go build/test`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work`（fixreview）在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> `[Core Update Required]`：无（Issue 正文无 `## Core Update` / `## 核心修改`；`docs/spec/ui/ui.md` §2.1a 仅列 `/my-leases` 路由与入口，无与本单冲突的状态保持口径；`docs/cases/h5-weapp-differences.md` 第 78 行已由 #3790 登记两端筛选交互/选项/文案一致，本单只补内部状态保持机制且不新增端间可见差异；本单不改核心文档）。

## 现状与根因（只读核对，baseline `origin/develop` @ `9035ed304`，含已合入的 #3790）

> **Rev 2 说明（supersedes Rev 1）**：Rev 1 基于旧基线 `0e80b5bdd`（weapp 单 Picker + 独立筛选实现）。`origin/develop` 已合入 #3790（`2dedae79d feat(mobile): unify MyLeases filters across H5 and weapp (#3790)`），新增共享 `LeaseFilterBar.jsx` 与 `leaseFilters.mjs`，两端都改为「主 Tab + 横向 chips」并移除 weapp Picker；旧分支 `origin/issue-3760` 的修复与 `origin/develop` 在两个 `MyLeases.jsx` 上均冲突（`git merge-tree` CONFLICT）。本 Rev 2 以最新 `origin/develop` 为唯一基线，在共享筛选栏之上做持久化，不回退 #3790。

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | #3790 共享筛选模型：`LEASE_MAIN_TABS`（active/completed）、`LEASE_SUB_FILTERS`（active 6 子筛 + completed 5 子筛含 transferred）、`LEASE_COMPLETED_STATUSES`、`LEASE_MAIN_INCLUDE`、`leaseInitFilter(status)`、`filterLeaseOrders`；`LeaseFilterBar` 暴露 `data-testid="leases-main-tab-{active|completed}"` / `"leases-subfilter-{key|all}"` 与 `data-active="1|0"` | `frontend-mobile/src/utils/leaseFilters.mjs:1-49`；`frontend-mobile/src/components/LeaseFilterBar.jsx:7-97` | 本单持久化必须继续消费该共享模块与组件，不得复制筛选选项/文案或改回 Picker |
| F2 | H5 `MyLeases` 仅首次挂载用 `searchParams.get('status')` → `leaseInitFilter` 初始化 `useState`；Tab/子筛选切换只 `setMainTab`/`setSubFilter`，不写 URL | `frontend-mobile/src/pages/MyLeases.jsx:50-54,130-135` | 从 `/order/:id` 返回时页面重新挂载，`/my-leases` 无 query → `leaseInitFilter('')` 回到 active；`?status=in_lease` 后切 Tab 的旧 query 也会在返回时把状态拉回旧值 |
| F3 | H5 订单卡片点击 `navigate('/order/' + id)`；`OrderDetail` 返回按钮执行 `navigate(-1)`（history 回退） | `frontend-mobile/src/pages/MyLeases.jsx:174`；`frontend-mobile/src/pages/OrderDetail.jsx` 返回按钮 | Tab/子筛选以 `setSearchParams(..., {replace:true})` 写入当前 `/my-leases` 历史项后，返回即可恢复最后选择 |
| F4 | H5 既有入口带参：Profile「待支付/服务中」→ `/my-leases?status=reserved|in_lease`；会员中心「租赁历史」→ `/my-leases?status=completed`；#3790 另有 `?status=transferred` → completed/transferred | `frontend-mobile/src/pages/Profile.jsx:507,514`；`frontend-mobile/src/pages/MembershipCenter.jsx:185`；`frontend-mobile/src/pages/MyLeases.jsx:50-52` | 新增 `tab` 参数解析必须向后兼容这些 `?status=` 入口，并继续复用 `leaseInitFilter`（含 transferred） |
| F5 | weapp `MyLeases` 从 `Taro.getCurrentInstance().router.params.status` → `leaseInitFilter` 初始化 `useState`，无持久化；`useDidShow` 仅递增 `refreshKey` | `frontend-mobile/src/pages-weapp/MyLeases.jsx:56-61,69-72` | 页面栈返回（navigateBack）通常保活，但重挂载/刷新/重建后筛选丢失并回退 active/全部 |
| F6 | weapp 入口：Profile 金刚区 `goMyLeasesStatus('')/('reserved')/('in_lease')` 以 `navigateTo` 带 query；订单卡片 `nav('/pages-weapp/order-detail/index?id=...')` | `frontend-mobile/src/pages-weapp/Profile.jsx:386-388,562,574,581`；`frontend-mobile/src/pages-weapp/MyLeases.jsx:182` | 显式 `?status=` 入参必须优先于持久化值；无入参时用持久化值恢复筛选 |
| F7 | 数据源：`GET /api/orders` 支持 `page`/`page_size`/`status` query，H5/weapp 页面均只读消费 | `backend/main.go:784`；`frontend-mobile/src/pages/MyLeases.jsx:85-102`；`frontend-mobile/src/pages-weapp/MyLeases.jsx:89-106` | 缺陷仅在前端筛选状态保存，不改后端/接口/迁移；端点表见 Input Truth |
| F8 | 测试基建：vitest jsdom + `@testing-library/react`；#3790 真实渲染/交互测试先例 `my-leases-filter-unify-3790.test.jsx`（data-active + data-testid 断言）；纯契约 `src/utils/leaseFilters.test.mjs`；H5 `MemoryRouter` 路由测试先例 `h5-scroll-family-3376.test.jsx`、`scroll-pagination-3372.test.jsx`；weapp `@tarojs/taro` stub 提供 `getStorageSync/setStorageSync/getCurrentInstance/__fireDidShow` | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/taro-stub.js:45-100`；`frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx` | R1/R2 用真实 `render(` + `fireEvent` + `screen` 证明「完成 → 详情 → 返回」与 `?status=` 入口回归；断言复用 `data-active` 与 `data-testid`，不再使用已移除的 Picker 或旧 `bg-black` 假设 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. H5 返回列表后保留上次主 Tab（已完成） | `pages/MyLeases.jsx` 将 `mainTab`/`subFilter` 改为从 URL query（`tab` + `status`）派生（`leaseInitFilter` 兼容映射），Tab/子筛选切换用 `setSearchParams(..., {replace:true})` 同步 URL；R1 用真实 `MemoryRouter` 走「已完成 → 打开订单 → 返回」断言已完成 Tab（`leases-main-tab-completed` 的 `data-active=1`）与已完成后端请求保持 |
| 2. H5 返回列表后保留上次子筛选 | 子筛选切换同步写入 `status=<key>`（当前 tab=completed 同时写 `tab=completed`）；R1 断言返回后 `leases-subfilter-completed` 的 `data-active=1` 且请求携带 `status=completed` |
| 3. 从 `我的` 金刚区 `待支付/服务中` 等带 `?status=` 入口仍按入参初始化；移除切换后的陈旧 query 影响 | 解析兼容 `?status=` 并复用 `leaseInitFilter`（`in_lease`/`reserved`/`completed`/`transferred` 同一映射）；切 Tab 时清掉旧 `status` 并写 `tab=completed`；R1 回归 `?status=in_lease` 与 `?status=completed`，并断言从 `?status=in_lease` 切到已完成再进详情返回仍为已完成 |
| 4. weapp 返回/重挂载保留上次筛选（主 Tab + 子筛选对） | `pages-weapp/MyLeases.jsx` 将 `{mainTab, subFilter}` 持久化到 `Taro.setStorageSync('my_leases_filter', pair)`（合法对校验），挂载时无显式 `?status=` 则读取已存值（非法/损坏回退 `active`/`''`），显式 `?status=` 经 `leaseInitFilter` 优先；R2 真实 `render(` 覆盖栈返回 `onShow`、重挂载恢复、入参优先、默认全部与非法值回退 |
| 5. H5/weapp 同步 | 两端行为一致：返回/重挂载保留上次选择，显式 `?status=` 入口按入参初始化；共用 `LeaseFilterBar` + `leaseFilters.mjs`（#3790）不变，不新增端间可见差异，不改 `docs/cases/h5-weapp-differences.md`；R1/R2 分别覆盖两端 |
| 6. 补“已完成 → 打开订单 → 返回仍为已完成”的渲染/路由测试；回归 `?status=in_lease` 等入口 | 重写新增 `my-leases-filter-persist-3760.test.jsx`（R1 H5 路由测试 + R2 weapp 渲染测试），用 runner 分别产出 R1/R2 证据；R3 跑变更源 ESLint + 含 #3790 统一筛选/纯契约与既有 H5 scroll/分页回归 + 双端构建 |

## 1. 实现设计（实现前锁定）

### 1.1 H5 `frontend-mobile/src/pages/MyLeases.jsx`

1. **URL query 作为筛选唯一真源**（继续复用 #3790 的 `leaseInitFilter` / `filterLeaseOrders` / `LeaseFilterBar`）：
   - `const [searchParams, setSearchParams] = useSearchParams()`。
   - 解析函数 `parseLeaseQuery(searchParams)` 返回 `{ mainTab, subFilter }`：
     - `rawTab = (searchParams.get('tab') || '').trim()`；`rawStatus = (searchParams.get('status') || '').trim()`；`const init = leaseInitFilter(rawStatus)`；
     - `mainTab = (rawTab === 'completed' || rawTab === 'active') ? rawTab : init.mainTab`；`subFilter = init.subFilter`；
     - 无参数 → `{mainTab:'active', subFilter:''}`；`?status=in_lease` → `{active,'in_lease'}`；`?status=completed` / `?status=transferred` → `{completed,'completed'|'transferred'}`；`?tab=completed` → `{completed,''}`。
   - 组件内用派生值替代 `useState(initMainTab)` / `useState(initSubFilter)`：`const { mainTab, subFilter } = parseLeaseQuery(searchParams)`；现有 fetch effect 与 `useEffect([baseUrl, mainTab, subFilter])` 分页重置无需改语义。
   - 写 URL 函数 `applyLeaseFilter(nextTab, nextStatus)`：克隆当前 `new URLSearchParams(searchParams)`（保留其他 query 参数）：
     - `nextStatus` 非空 → `set('status', nextStatus)`，空 → `delete('status')`；
     - `nextTab === 'completed'` → `set('tab', 'completed')`；`nextTab === 'active'` → `delete('tab')`（默认 active 不产生冗余参数）；
     - 调用 `setSearchParams(next, { replace: true })`（替换当前历史项，避免列表内切换污染返回栈）。
   - Tab 点击：`applyLeaseFilter(tab.key, '')`（切换 Tab 重置子筛选并清除旧 `status` query，解决 `?status=in_lease` 切 Tab 后返回被旧 query 拉回）。
   - 子筛选点击：`applyLeaseFilter(mainTab, f.key)`。
   - `LeaseFilterBar` 的 `onMainTabChange` / `onSubFilterChange` 改为调用 `applyLeaseFilter`；不改变筛选选项/顺序/文案/`data-testid`/`data-active` 渲染（由共享组件继续提供）。
2. **稳定测试钩子（非视觉）**：订单卡片 `View` 增加 `data-testid={`lease-order-${order.id}`}`（便于 R1 点击打开详情）；不改文案、布局、className、滚动契约、样式与导航目标；主 Tab/子筛选用共享 `LeaseFilterBar` 既有 `data-testid` + `data-active`。
3. **不改**：`handleCancelFromList`、分页/触底、卡片操作按钮、`isStaff` 判断、i18n 文案、后端调用路径与参数、`LeaseFilterBar.jsx` / `leaseFilters.mjs` / #3790 断言。

### 1.2 weapp `frontend-mobile/src/pages-weapp/MyLeases.jsx`

1. **持久化契约**（#3790 已移除 Picker；继续渲染共享 `LeaseFilterBar`）：
   - 存储 key：`'my_leases_filter'`；值为 `{ mainTab, subFilter }` 合法对（`mainTab` ∈ `LEASE_MAIN_TABS` keys，且 `subFilter` ∈ `LEASE_SUB_FILTERS[mainTab]` keys）。
   - `readStoredLeaseFilter()`：`Taro.getStorageSync('my_leases_filter')`；若返回对象直接用，若为字符串尝试 `JSON.parse`；校验 `mainTab` 与 `subFilter` 同时合法（含 `active`/`completed` 与对应子筛集合，拒绝 `active+completed` 等跨 Tab 组合）；任何异常/解析失败/非法值回退 `{ mainTab: 'active', subFilter: '' }`（catch 不阻断渲染）。
   - `writeStoredLeaseFilter(pair)`：仅写入校验通过的合法对（`Taro.setStorageSync('my_leases_filter', pair)`）；存储失败仅忽略（不抛错、不改变当前 UI 状态）。
2. **初始化优先级（锁定）**：
   - 读取 `routerParams = Taro.getCurrentInstance().router?.params || {}`；`hasExplicitStatus = Object.prototype.hasOwnProperty.call(routerParams, 'status')`。
   - 显式 `?status=`：`initialPair = leaseInitFilter(String(routerParams.status || ''))`（`?status=in_lease` 覆盖已存值）。
   - 无显式参数：`initialPair = readStoredLeaseFilter()`（重挂载/刷新/重建恢复上次选择；storage 空或非法 → `active`/`''`）。
   - `useState(initialPair.mainTab)` / `useState(initialPair.subFilter)`。
3. **状态变化持久化**：
   - `useEffect(() => { writeStoredLeaseFilter({ mainTab, subFilter }) }, [mainTab, subFilter])` 同步当前合法对（含显式入参初始化后的值），保证选择最终落盘。
   - `LeaseFilterBar` `onMainTabChange={(tab) => { setMainTab(tab); setSubFilter('') }}`、`onSubFilterChange={(key) => setSubFilter(key)}` 保持不变。
   - 订单卡片 `View` 增加 `data-testid={`lease-order-${order.id}`}`（与 H5 同名钩子，测试按当前渲染文件使用）。
   - 保留 `useDidShow` 的 `refreshKey` 刷新语义、`nav()` 导航、分页、取消、按钮/样式/文案不变；不改 weapp 薄壳/路由注册/config；不恢复旧 Picker / 旧「全部订单」标签。
4. **H5/weapp 有效差异**：仅持久化机制不同（H5 URL query 与历史项绑定，weapp 无 setSearchParams 使用 `Taro` 同步存储），用户可见行为一致（返回/重挂载保留 Tab/筛选，显式 `?status=` 入口优先），不新增可接受差异条目。

### 1.3 测试（`frontend-mobile/scripts/page-smoke/my-leases-filter-persist-3760.test.jsx`）

- 沿用 vitest jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor` + `act` + `cleanup`；`emit` 同时写 `process.stdout` 与 `VERIFY_TOKEN_FILE`；默认 `customerToken()` 写入 `token`/`token_expiry`。
- 统一 fetch 桩（记录请求 URL）：`/orders?page=1&page_size=10`（无 status，`?#3790` UI 默认 active 主 Tab 的客户端分组会过滤掉 completed/cancelled，所以无 status 请求下断言 active 单可见即可）；URL 含 `status=in_lease` 返回 `in_lease` 单，含 `status=completed` 返回 `completed` 单，含 `status=reserved` 返回 `reserved` 单，含 `status=cancelled` 返回 `cancelled` 单；响应 `{code:20000,data:{list,total}}`。fixture 至少包含 `ord-h5-act=in_lease`、`ord-h5-cmp=completed`、`ord-h5-cnl=cancelled`、`ord-h5-rsv=reserved`。
- 每个 beforeEach 清理 localStorage（含 `my_leases_filter`）并重设 token/fetch 桩；`afterEach` cleanup + `vi.restoreAllMocks` + `vi.unstubAllGlobals`。
- **R1 H5 路由/渲染（describe 名含 `#3760 H5`）**：
  1. 场景「已完成 Tab + 已完成子筛选 → 打开订单 → 返回」：`MemoryRouter initialEntries=['/my-leases']`，路由 `/my-leases`（`<MyLeases /><LocationProbe/>`）与 `/order/:id`（详情 stub 含「返回」按钮 `navigate(-1)`）。
     - 初始：`leases-main-tab-active` 的 `data-active=1`、`ord-h5-act` 可见、`ord-h5-cmp` 不可见。
     - 点击 `leases-main-tab-completed`：断言 `data-active=1`、已完成单可见、进行中单消失、LocationProbe search 含 `tab=completed`；点击 `leases-subfilter-completed`：断言 LocationProbe search 含 `tab=completed` 与 `status=completed`、请求含 `status=completed`、仅已完成单可见。
     - 点击 `lease-order-ord-h5-cmp` 进入详情，点击返回；等待列表重新挂载：断言 LocationProbe search 仍含 `tab=completed` 与 `status=completed`，`leases-main-tab-completed` 与 `leases-subfilter-completed` 均 `data-active=1`，已完成单可见、进行中单不可见，返回后的请求含 `status=completed`；输出 `H5_RETURN_TAB_PERSISTED=1`、`H5_RETURN_SUBFILTER_PERSISTED=1`、`H5_RETURN_NOT_ACTIVE=1`。
  2. 场景「陈旧 status 清除」：`initialEntries=['/my-leases?status=in_lease']`；初始断言请求含 `status=in_lease`、`leases-main-tab-active` 与 `leases-subfilter-in_lease` 均 `data-active=1`（`H5_ENTRY_IN_LEASE=1`）；点击 `leases-main-tab-completed` 后断言 LocationProbe search 不再含 `status=in_lease`（不含 `in_lease`）且含 `tab=completed`；打开已完成订单再返回仍为已完成且无进行中单可见（`H5_STALE_STATUS_CLEARED=1`）。
  3. 场景「入口 `?status=completed`」：`initialEntries=['/my-leases?status=completed']`；断言 `leases-main-tab-completed` 与 `leases-subfilter-completed` 均 `data-active=1`、已完成单可见、请求含 `status=completed`（`H5_ENTRY_COMPLETED=1`）。
- **R2 weapp 渲染/持久化（describe 名含 `#3760 WEAPP`）**：导入 `../../src/pages-weapp/MyLeases`；用 `window.history.replaceState` 设置 `/pages-weapp/my-leases/index` 或带 `?status=` 的 URL；通过现有 `data-testid`（`leases-main-tab-*`、`leases-subfilter-*`、`lease-order-*`）真实 `fireEvent.click`，`data-active` 断言选中态；storage 预置通过 `window.localStorage.setItem('my_leases_filter', JSON.stringify({mainTab:'completed', subFilter:'completed'}))` 与非法值 `'bogus_status'`（或非法 JSON 字符串）。`Taro.navigateTo` 用 `vi.spyOn(Taro, 'navigateTo')` 断言。
  1. 「栈返回保留」：无 query、空 storage 渲染，断言 `leases-main-tab-active` 与 `leases-subfilter-all` 的 `data-active=1` 且请求无 `status=`（`WEAPP_FRESH_DEFAULT_ALL=1`）；点击 `leases-main-tab-completed` 再点击 `leases-subfilter-completed` → 请求含 `status=completed`、已完成单可见；点击 `lease-order-ord-h5-cmp` 断言 `Taro.navigateTo` 收到 `/pages-weapp/order-detail/index?id=ord-h5-cmp`；执行 `act(() => Taro.__fireDidShow())` 模拟页面栈返回后 `onShow` 刷新，断言 `leases-main-tab-completed` 与 `leases-subfilter-completed` 仍 `data-active=1`、刷新请求仍含 `status=completed`、进行中单不可见（`WEAPP_STACK_RETURN_KEEPS_FILTER=1`）。
  2. 「重挂载恢复」：`cleanup()` 后以无 query 同一 URL 重新渲染（localStorage 保留上次写入的 `my_leases_filter` 合法 pair）；断言 `leases-main-tab-completed` 与 `leases-subfilter-completed` 均 `data-active=1`、请求含 `status=completed`、已完成单可见（`WEAPP_REMOUNT_RESTORES_FILTER=1`）。
  3. 「入参优先 & 负例」：`cleanup()`；设置 `my_leases_filter` 为已完成 pair，URL 设 `/pages-weapp/my-leases/index?status=in_lease` 后渲染；断言 `leases-main-tab-active` 与 `leases-subfilter-in_lease` 的 `data-active=1`、请求含 `status=in_lease`、请求不含 `status=completed`、进行中单可见（`WEAPP_PARAM_OVERRIDES_STORED=1`、`WEAPP_STALE_FILTER_NOT_USED=1`）。
  4. 「非法存储回退」：`cleanup()`；写入 `my_leases_filter=bogus_status`，无 query 渲染；断言 `leases-main-tab-active` 与 `leases-subfilter-all` 的 `data-active=1`、请求无 `status=`、渲染无异常（`WEAPP_INVALID_STORAGE_FALLBACK=1`）。
- 测试内负例/反例断言：返回后错误 Tab/错误订单不得出现；陈旧 `status` query 不得残留；显式入参场景不得发出 `status=completed`；非法存储值不得发出 `bogus_status` 请求；任一断言失败 vitest 非 0。

### 1.4 证据 runner（`scripts/verify-3760.sh`）

- 沿用 `scripts/verify-3739.sh` / `scripts/verify-3790.sh` / `scripts/verify-lib.sh` 约定：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3760`；末行 `verify_lib_finish 3760`；`verify_lib_dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3760` 与 `tmp`；支持 `r1` / `r2` / `r3` / `all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测失败 exit 2 不得 PASS；产物只写 `docs/evidence/3760/*.txt`；不跑全量 `npm run smoke`。
- `r1`：Node 22 vitest `scripts/page-smoke/my-leases-filter-persist-3760.test.jsx -t "#3760 H5"`；收集并校验 R1 tokens，按退出码 emit `R1_VITEST_EXIT`（0=通过）；写 `docs/evidence/3760/R1-h5-filter-persist.txt`。
- `r2`：Node 22 vitest 同文件 `-t "#3760 WEAPP"`；收集并校验 R2 tokens，按退出码 emit `R2_VITEST_EXIT`；写 `docs/evidence/3760/R2-weapp-filter-persist.txt`。
- `r3`：Node 22 ESLint `--no-ignore -f json` 检查 `src/pages/MyLeases.jsx` 与 `src/pages-weapp/MyLeases.jsx`（统计 `no-undef`）→ `R3_ESLINT_EXIT` / `R3_ESLINT_UNDEF`；定向 vitest 4 文件（新测试文件 + `my-leases-filter-unify-3790.test.jsx` + `h5-scroll-family-3376.test.jsx` + `scroll-pagination-3372.test.jsx`）→ `R3_REGRESSION_TESTS=4` / `R3_REGRESSION_EXIT`；Node 22 `node --test src/utils/leaseFilters.test.mjs` → `R3_FILTER_UNIT_EXIT=0`；清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5` 与 `npm run build:weapp` → `R3_H5_BUILD_EXIT` / `R3_WEAPP_BUILD_EXIT`；wxml 原生 HTML 探针（排除 `base.wxml`）→ `R3_WEAPP_RAW_HTML`；写 `docs/evidence/3760/R3-regression-build.txt`。
- **分支重构要求（fixreview / work 执行）**：修复分支必须基于最新 `origin/develop`（`9035ed304` 或其后续包含 `2dedae79d` 的提交）重新构建，冲突处理以保留 #3790 的共享 `LeaseFilterBar` + `leaseFilters.mjs` 架构为准（不回退为旧 Picker 实现）；`4bc13b440` 等旧 Rev 1 修复提交不直接合入；fix commit 后干净树运行 `bash scripts/verify-3760.sh all`，刷新 `docs/evidence/3760/plan.md` 为最新 Accepted Plan 评论正文（`plan-source.sh --issue 3760 --fresh` 自检通过），生成 R1–R3 产物、`docs/evidence/3760/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3760/pre-ready-3760.json`。

## 被翻转的既有断言（语义变更）

无。本单只新增筛选状态持久化与 URL 查询同步，不改变 #3790 统一的 H5/weapp 筛选选项/顺序/文案/`data-testid`/`data-active`、默认 active 行为、`?status=` 入口映射（含 transferred）、`MAIN_INCLUDE`/`filterLeaseOrders` 过滤语义、weapp 无 Picker 交互、导航/分页/取消行为或接口参数；既有 `my-leases-filter-unify-3790.test.jsx`、`src/utils/leaseFilters.test.mjs`、`h5-scroll-family-3376.test.jsx`、`scroll-pagination-3372.test.jsx` 断言保持成立（R3 定向回归）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5 从订单详情返回后主 Tab 重置为「进行中」 | `我的 → 租赁记录` 切到「已完成」→ 打开订单详情 → 返回 | `MyLeases.jsx:50-54` 的 `mainTab` 只在组件 state，切换 Tab 不写 URL；返回重新挂载时 `searchParams.get('status')` 为空，`leaseInitFilter('')` 默认 `active` | 既有 `my-leases-filter-unify-3790` / `h5-scroll-family-3376` / `scroll-pagination-3372` 只测筛选交互/选项/滚动/分页，没有「切换 Tab → 详情 → 返回」路由用例 | H5 子筛选 `subFilter`；weapp 共享筛选状态 `mainTab/subFilter` | 将 `mainTab`/`subFilter` 改为 URL query 派生，切换用 `setSearchParams(..., {replace:true})` 写回 | R1 修前：URL 不含 `tab=completed`，返回后 `in_lease` 单可见/已完成 Tab 非高亮，断言必红；修后 `H5_RETURN_TAB_PERSISTED=1` | R1 路由测试覆盖「已完成 → 订单 → 返回」+ `H5_RETURN_NOT_ACTIVE` 负例；R3 保留 #3790 统一测试 |
| H5 返回后子筛选「已完成」丢失/请求退回全量 | 已完成 Tab 下选「已完成」子筛选 → 打开订单 → 返回 | 同 F2：`subFilter` 只存 state，URL 只有入站 `?status=` 或被清空 | 无子筛选返回用例 | H5 `cancelled`/`in_lease`/`transferred` 等子筛选；返回后 fetch 参数 | 子筛选切换写 `status=<key>`（并写 `tab=completed`），返回由 URL 重新派生并驱动请求 | R1 修前返回后 URL 无 `status=completed`、请求无 status；修后 `H5_RETURN_SUBFILTER_PERSISTED=1` | R1 断言返回后 `data-active=1` + 请求 URL 携带 `status=completed` |
| H5 从 `?status=in_lease` 入口切换 Tab 后，返回被旧 query 拉回 | `服务中` 进入 `?status=in_lease` → 切「已完成」→ 打开订单 → 返回 | 切换 Tab 只改 state，URL 仍保留入站 `status=in_lease`；重新挂载按旧 query 初始化 | 无「带参入口后再切换」回归 | Profile/会员中心带参入口（含 `?status=completed`/`transferred`）、浏览器前进后退同路由 | Tab 切换时 `delete('status')` 并写 `tab=completed`；解析仍复用 `leaseInitFilter` 兼容入站 `?status=` | R1 场景 2 修前 URL 残留 `status=in_lease`、返回变回进行中；修后 `H5_STALE_STATUS_CLEARED=1` | R1 带参入口回归 + `H5_ENTRY_IN_LEASE=1` + URL 无旧 status 负例 |
| weapp 页面重挂载/刷新后筛选回退默认 | weapp 选「已完成」→ 离开重挂载或页面重建 | `pages-weapp/MyLeases.jsx:56-61` 仅 `useState(leaseInitFilter(routerParams.status))`，不持久化 | 既有 #3790 测试只验证交互与 `?status=` 初始化，无重挂载恢复用例 | weapp 页面栈 `onShow` 与重挂载两条路径；Profile 金刚区入口 | 将 `{mainTab, subFilter}` 写入 `Taro.setStorageSync('my_leases_filter', ...)`，挂载无显式 query 时读回并校验合法对 | R2 修前重挂载后回到 active/全部且请求无 status；修后 `WEAPP_REMOUNT_RESTORES_FILTER=1` | R2 渲染测试覆盖栈返回、重挂载恢复与 `WEAPP_STACK_RETURN_KEEPS_FILTER=1` |
| weapp 显式入口 `?status=in_lease` 被旧持久化值覆盖 | 曾选「已完成」后从金刚区点「服务中」进入 | 若简单优先 storage 会污染显式入口入参 | 无「入参 vs 持久化」优先级负例 | Profile `goMyLeasesStatus('reserved')/('in_lease')`；H5 `?status=` 入口 | 初始化 `hasExplicitStatus` 为真时用 `leaseInitFilter(routerParams.status)`，否则读 storage | R2 场景 3 修前/错误实现会发 `status=completed` 且显示已完成；修后 `WEAPP_PARAM_OVERRIDES_STORED=1` 且 `WEAPP_STALE_FILTER_NOT_USED=1` | R2 预置 `my_leases_filter` 已完成 + URL `?status=in_lease` 断言请求不含 completed |
| weapp 存储损坏/未知状态导致请求脏状态或筛选为空 | `my_leases_filter` 被写入非枚举值/损坏字符串/非法 pair 后重挂载 | 无允许集校验，直接作为 `status` 请求参数并用于筛选 | 无非法存储值用例 | H5 未知 `status` 原样保留（兼容旧行为，不扩展） | `readStoredLeaseFilter` 仅接受 `LEASE_MAIN_TABS`/`LEASE_SUB_FILTERS` 合法对，否则回退 `active`/`''` | R2 场景 4 修前发 `status=bogus_status`；修后 `WEAPP_INVALID_STORAGE_FALLBACK=1` 且请求无 status | R2 断言非法值回退 active/全部且不发未知 status 请求 |
| H5/weapp 同步修复出现端间可见行为漂移或回退 #3790 | 只修 H5（URL）或只修 weapp（storage），或重引入旧 Picker/独立选项 | 两端为独立实现（`pages/MyLeases.jsx` vs `pages-weapp/MyLeases.jsx`），无持久化共享状态真源 | 既有测试未同时断言两端返回保留，且 #3790 已统一 UI | `docs/cases/h5-weapp-differences.md` 双实现页漂移登记；共享 `LeaseFilterBar`/`leaseFilters.mjs` | 两端分别实现持久化但保持同一用户契约：返回/重挂载保留当前选择，显式 `?status=` 入口优先；不修改共享 UI 选项 | R1 + R2 分平台断言同一契约 token；R3 运行 #3790 统一筛选/纯契约测试 + `R3_FILTER_UNIT_EXIT=0` | 计划锁定 D1/D2/D3 与 R1/R2 双端证据；R3 回归 #3790；未新增可接受差异条目 |
| 修改后引入 ESLint/构建/weapp 原生标签或样式禁区回归 | 改动共享/weapp 页面后构建 | 无构建/lint 守卫时未定义变量、语法错误或原生 HTML 会在 H5/weapp 构建/渲染暴露 | 旧测试只做单页断言不跑 fresh 构建 | `pages/MyLeases.jsx`、`pages-weapp/MyLeases.jsx` 及既有 H5 回归 | 只改筛选状态与持久化逻辑，不新增原生 HTML 控件/样式禁区类，保留 Taro 组件与 `data-testid` | R3 修后 `R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、双端构建 0、wxml 原生标签 0；修前若语法/标签错必红 | R3 ESLint + 4 文件定向回归 + 纯契约单测 + fresh `build:h5`/`build:weapp` + wxml 探针 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 URL 筛选持久化：已完成 Tab/子筛选 → 打开订单 → 返回仍保留；`?status=in_lease` / `?status=completed` 入参初始化；切换 Tab 清除陈旧 status | `frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/scripts/page-smoke/my-leases-filter-persist-3760.test.jsx` | `bash scripts/verify-3760.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `MemoryRouter` 路由返回；`data-active` 断言共享筛选栏） | `/my-leases` 初始 → 点已完成 Tab/已完成子筛选 → 点订单 → 返回；`/my-leases?status=in_lease` 初始 → 切已完成 → 返回；`/my-leases?status=completed` 初始 | 移动端 H5 | URL 记录 `tab=completed`/`status=completed`；返回后已完成 Tab 与已完成子筛选 `data-active=1`、已完成订单可见、进行中订单不可见、返回后请求带 `status=completed`；`?status=in_lease` 与 `?status=completed` 入口按入参初始化；切 Tab 后旧 `status=in_lease` 不再存在 | `bash scripts/verify-3760.sh r1` → `docs/evidence/3760/R1-h5-filter-persist.txt` |
| R2 weapp 筛选持久化：栈返回保留、重挂载恢复、显式 `?status=` 入参优先、无参默认全部、非法存储值回退 | `frontend-mobile/src/pages-weapp/MyLeases.jsx`、`frontend-mobile/scripts/page-smoke/my-leases-filter-persist-3760.test.jsx` | `bash scripts/verify-3760.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + Taro stub `__fireDidShow`；复用共享 `LeaseFilterBar` 的 `data-testid`/`data-active`） | `/pages-weapp/my-leases/index` 无 query 默认 → 点已完成 Tab/已完成子筛选 → 点订单 → `__fireDidShow` 栈返回 → 卸载重挂载；storage=completed pair + `?status=in_lease`；storage=bogus_status 无 query | 移动端 weapp | 默认「进行中/全部」无 status 请求；选已完成请求 `status=completed`；栈返回仍为已完成/已完成；重挂载从 storage 恢复已完成并请求 `status=completed`；显式 `?status=in_lease` 覆盖 storage（不请求 completed）；非法存储回退 active/全部且无脏 status 请求 | `bash scripts/verify-3760.sh r2` → `docs/evidence/3760/R2-weapp-filter-persist.txt` |
| R3 回归与构建：变更源文件 ESLint `no-undef=0`、定向回归（新测试 + #3790 统一筛选测试 + 2 既有 H5 MyLeases 测试）、#3790 纯契约单测、fresh H5/weapp 构建与 wxml 原生 HTML 探针（静态行 Owner 豁免见 Decision Lock） | `frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages-weapp/MyLeases.jsx`、`frontend-mobile/scripts/page-smoke/my-leases-filter-persist-3760.test.jsx`、`scripts/verify-3760.sh` | `bash scripts/verify-3760.sh r3`（Node 22 ESLint JSON + 4 文件定向 vitest + `node --test` 纯契约 + `rm -rf dist-h5 dist-weapp` 后 `npm run build:h5` / `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；移动依赖可用；静态结构/构建回归（无 UI 行为声称） | 移动端 H5 + weapp 构建产物 | `R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、`R3_REGRESSION_TESTS=4`、`R3_REGRESSION_EXIT=0`、`R3_FILTER_UNIT_EXIT=0`、`R3_H5_BUILD_EXIT=0`、`R3_WEAPP_BUILD_EXIT=0`、`R3_WEAPP_RAW_HTML=0` | `bash scripts/verify-3760.sh r3` → `docs/evidence/3760/R3-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `MemoryRouter`：H5 筛选 Tab/子筛选往返详情与带参入口回归 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `__fireDidShow`：weapp 筛选持久化/重挂载/入参优先/非法值回退 |
| R3 | static | Node 22 ESLint + 定向回归退出码 + 纯契约单测 + fresh H5/weapp 构建 + wxml 原生 HTML 探针（UI static exemption，见 Decision Lock D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter`；`customerToken()`；fetch 桩返回 4 单 `ord-h5-act=in_lease`、`ord-h5-cmp=completed`、`ord-h5-cnl=cancelled`、`ord-h5-rsv=reserved`，按 URL `status` 过滤；路由 `/my-leases` 与 `/order/:id`（详情返回 `navigate(-1)`） | `bash scripts/verify-3760.sh r1`（vitest `my-leases-filter-persist-3760.test.jsx -t "#3760 H5"`，真实 `render(<MemoryRouter><Routes>/my-leases<MyLeases/>...`） | `docs/evidence/3760/R1-h5-filter-persist.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_RETURN_TAB_PERSISTED=1` `H5_RETURN_SUBFILTER_PERSISTED=1` `H5_RETURN_NOT_ACTIVE=1` `H5_STALE_STATUS_CLEARED=1` `H5_ENTRY_IN_LEASE=1` `H5_ENTRY_COMPLETED=1` `R1_VITEST_EXIT=0` | 返回后 URL 无 `tab=completed`/`status=completed`；已完成 Tab 或子筛选 `data-active!=1`；返回后仍显示进行中订单；切 Tab 后 URL 仍残留 `status=in_lease`；`?status=in_lease`/`?status=completed` 入口未按入参初始化或请求缺 status；任一测试失败 vitest 非 0 → 对应 token 反向 |
| R2 | jsdom；`customerToken()`；`window.history.replaceState` 设置 weapp 页面 URL；fetch 桩同上；`Taro` stub 提供 `getStorageSync/setStorageSync/getCurrentInstance/__fireDidShow`；storage key `my_leases_filter` 预置已完成 pair `{"mainTab":"completed","subFilter":"completed"}` / `bogus_status` / 空 | `bash scripts/verify-3760.sh r2`（vitest `my-leases-filter-persist-3760.test.jsx -t "#3760 WEAPP"`，真实 `render(<WeappMyLeases/>)`） | `docs/evidence/3760/R2-weapp-filter-persist.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_FRESH_DEFAULT_ALL=1` `WEAPP_STACK_RETURN_KEEPS_FILTER=1` `WEAPP_REMOUNT_RESTORES_FILTER=1` `WEAPP_PARAM_OVERRIDES_STORED=1` `WEAPP_STALE_FILTER_NOT_USED=1` `WEAPP_INVALID_STORAGE_FALLBACK=1` `R2_VITEST_EXIT=0` | 无 query/空 storage 仍发 status 请求或非 active/全部；栈返回后筛选回退或刷新请求丢 `status=completed`；重挂载后未恢复已完成；设置 storage=已完成 pair 且 `?status=in_lease` 时仍发 `status=completed` 或显示已完成；storage=bogus_status 发出非法 status 请求；任一测试失败 vitest 非 0 → 对应 token 反向 |
| R3 | fix commit 后干净工作树；Node 22；变更源文件 `frontend-mobile/src/pages/MyLeases.jsx` + `frontend-mobile/src/pages-weapp/MyLeases.jsx`；定向 vitest 4 文件（新测试 + #3790 统一筛选测试 + 既有 H5 Scroll/分页测试）；`node --test` 纯契约 `src/utils/leaseFilters.test.mjs`；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建；wxml 原生 HTML 探针 | `bash scripts/verify-3760.sh r3` | `docs/evidence/3760/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=4` `R3_REGRESSION_EXIT=0` `R3_FILTER_UNIT_EXIT=0` `R3_H5_BUILD_EXIT=0` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | ESLint 非 0 或 `no-undef` 非 0；回归测试文件数非 4 或任一失败；纯契约单测非 0；`build:h5`/`build:weapp` 非 0 或复用旧 dist；`dist-weapp` 除 `base.wxml` 外含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` / 后端测试作为行级命令 → 不允许；任一 token 不符 |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3760`，`dirty` 只统计 tracked 产品文件，排除 `docs/evidence/3760` 与 `tmp`）；`evidence.json` 的 `build` 符合 `^1\.0\.[0-9a-f]{7,40}$`、`commit` 等于本轮最新 fix commit、`dirty=false`。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3760` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` / `BAD_ARTIFACT` → 末行必须 `RESULT: FAIL`。
- **row count / ID set**：每条产物恰好一条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物恰出现一次且值等于期望值；R1 7 个 token、R2 7 个、R3 8 个。
- **derived values**：布尔 token 由真实 DOM/URL/请求断言计算（如 `returned URL.search.includes('tab=completed') && returned URL.search.includes('status=completed')`，选中态用 `data-active === '1'`）；R3 `R3_REGRESSION_TESTS=4` 由 runner 显式传入的 4 个测试文件计数；`*_EXIT` 由实际命令退出码映射；`R3_WEAPP_RAW_HTML` 由探测到的 wxml 文件行计数得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由批次 gate 承担）。
- **禁止替代证据**：R1/R2 必须真实 `render(` + `fireEvent` + `screen`，不得用 build 通过/源码 grep 替代；R3 不得复用旧 `dist-h5`/`dist-weapp`；R1/R2 不得只测静态源码。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3760.sh r1` | `docs/evidence/3760/R1-h5-filter-persist.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_RETURN_TAB_PERSISTED=1` `H5_RETURN_SUBFILTER_PERSISTED=1` `H5_RETURN_NOT_ACTIVE=1` `H5_STALE_STATUS_CLEARED=1` `H5_ENTRY_IN_LEASE=1` `H5_ENTRY_COMPLETED=1` `R1_VITEST_EXIT=0` | 7 个 token 取断言列值 | 返回后 URL/状态未保留已完成 Tab 或子筛选、仍显示进行中订单、切 Tab 未清陈旧 status、`?status=in_lease`/`?status=completed` 入口未按入参初始化 → 对应 token 反向；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3760.sh r2` | `docs/evidence/3760/R2-weapp-filter-persist.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_FRESH_DEFAULT_ALL=1` `WEAPP_STACK_RETURN_KEEPS_FILTER=1` `WEAPP_REMOUNT_RESTORES_FILTER=1` `WEAPP_PARAM_OVERRIDES_STORED=1` `WEAPP_STALE_FILTER_NOT_USED=1` `WEAPP_INVALID_STORAGE_FALLBACK=1` `R2_VITEST_EXIT=0` | 7 个 token 取断言列值 | 栈返回/重挂载丢失筛选、显式 `?status=` 被 storage 覆盖、默认/非法存储仍发脏 status 请求 → 对应 token 反向；vitest 失败 → `R2_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3760.sh r3` | `docs/evidence/3760/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=4` `R3_REGRESSION_EXIT=0` `R3_FILTER_UNIT_EXIT=0` `R3_H5_BUILD_EXIT=0` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | 8 个 token 取断言列值 | ESLint/回归/纯契约单测/任一构建非 0、`no-undef` 非 0、回归文件数非 4、wxml 原生标签命中、跑全量 smoke（超范围）→ 对应 token 非期望值 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3760/R1-h5-filter-persist.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3760/R2-weapp-filter-persist.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3760/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3760/pre-ready-3760.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威，基线 `origin/develop` @ `9035ed304`）**：① 共享筛选模型 = `frontend-mobile/src/utils/leaseFilters.mjs:1-49`（`LEASE_MAIN_TABS`、`LEASE_SUB_FILTERS`、`LEASE_COMPLETED_STATUSES`、`LEASE_MAIN_INCLUDE`、`leaseInitFilter`、`filterLeaseOrders`）；共享 UI = `frontend-mobile/src/components/LeaseFilterBar.jsx:7-97`（`data-testid="leases-main-tab-*"` / `"leases-subfilter-*"` + `data-active`，Taro 组件 + inline style）；② H5 页面 = `frontend-mobile/src/pages/MyLeases.jsx:50-54,130-135,174`（当前 `useSearchParams`/`useState` 初始化，Tab/子筛选回调，订单卡导航）；③ weapp 页面 = `frontend-mobile/src/pages-weapp/MyLeases.jsx:56-61,69-72,141-145,182`（router params/state、`useDidShow`、筛选回调、订单卡导航）；④ 入口 = `frontend-mobile/src/pages/Profile.jsx:507,514`、`frontend-mobile/src/pages/MembershipCenter.jsx:185`、`frontend-mobile/src/pages-weapp/Profile.jsx:386-388,562,574,581`；⑤ 返回机制 = `frontend-mobile/src/pages/OrderDetail.jsx`（H5 `navigate(-1)`）、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`（原生页面栈/返回）；⑥ 列表数据源 = `GET /api/orders`（`backend/main.go:784`，`handlers.GetOrders`，现有 query `status`/`page`/`page_size`）；⑦ 测试基建 = `frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/taro-stub.js:45-100`、`frontend-mobile/scripts/page-smoke/mock-platform.js`、`frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx`、`frontend-mobile/src/utils/leaseFilters.test.mjs`、`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx`、`scroll-pagination-3372.test.jsx`；⑧ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh` + `scripts/verify-3739.sh` + `scripts/verify-3790.sh`；⑨ 核心文档 = `docs/spec/ui/ui.md`（`/my-leases` 路由与入口）、`docs/cases/h5-weapp-differences.md:78`（#3790 已登记两端筛选交互/选项/文案一致）、`docs/spec/api/api.md`（`GET /api/orders` 既有接口）、`README.md`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-mobile/src/pages/MyLeases.jsx frontend-mobile/src/pages-weapp/MyLeases.jsx frontend-mobile/src/components/LeaseFilterBar.jsx frontend-mobile/src/utils/leaseFilters.mjs`；`git grep -n 'LeaseFilterBar\|leaseInitFilter\|my_leases_filter\|useSearchParams' origin/develop -- frontend-mobile/src/pages/MyLeases.jsx frontend-mobile/src/pages-weapp/MyLeases.jsx`；若同区域已被他人改动或基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。确认分支修复必须在包含 `2dedae79d` 的 `origin/develop` 上重做，冲突以保留共享筛选栏为唯一解法。
- **文档差异**：`docs/spec/ui/ui.md` 只规定路由与入口，不规定筛选保持细节，无冲突；本单不修改核心文档，`docs/cases/h5-weapp-differences.md` 第 78 行已覆盖 #3790 共享筛选一致性，本单持久化机制差异为内部实现且用户可见契约一致，无需新增条目；`README.md` 无相关描述。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders` | `backend/main.go:784`；`handlers.GetOrders` | H5/weapp 我的租赁列表只读消费，既有 `status`/`page`/`page_size` query 参数用于筛选与分页；本单不改后端/请求参数 |

  `bash scripts/api-endpoint-check.sh --check <plan>` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划引用可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `git grep` / `rg` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint` / `contract-tokens --lint-plan`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行真实微信原生页面栈/真机渲染，weapp 以真实 `render(` + `__fireDidShow` + storage 桩覆盖状态与重挂载，并以 R3 fresh `build:weapp` + wxml 原生 HTML 探针兜底；H5 `MemoryRouter` 真实路由跳转/返回覆盖组件重挂载，像素/真机观感不属本单代码缺陷，归 acceptance 人工确认；mock fetch 的 fixture 走与真实接口一致的响应形状 `{code:20000,data:{list,total}}`。
- **数据初始化/执行顺序**：先基于最新 `origin/develop` 重建 issue-3760 分支（保留 #3790 共享组件）→ 改两条页面实现 → 重写新增 `my-leases-filter-persist-3760.test.jsx` → 新增 `scripts/verify-3760.sh` → fix commit 后在干净工作树跑 `bash scripts/verify-3760.sh all` 生成 R1–R3 产物 → 刷新 `docs/evidence/3760/plan.md`（与最新 Accepted Plan 评论一致）→ 生成 `docs/evidence/3760/evidence.json` / `pre-ready-3760.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 H5 筛选 URL schema 与兼容 | Architect | `tab=completed|active` + `status=<subfilter>`；`mainTab`/`subFilter` 由 URL 派生（不再用独立 useState 覆盖）；无 query 默认 active/`''`；`?status=` 经 `leaseInitFilter` 映射（含 `completed`/`transferred` → completed）；写入使用 `setSearchParams(..., {replace:true})` 并保留其他 query 参数；不回退 #3790 共享筛选选项 | 已锁定：R1 断言 URL、`data-active` 与请求参数；R3 运行 #3790 统一筛选测试 |
| D2 H5 陈旧 query 清除与入口回归 | Architect | 点击主 Tab 重置子筛选并 `delete('status')`；`?status=in_lease`/`reserved` 入口仍按入参初始化；切换 Tab 后返回不被旧 `status` 拉回；不改 `LEASE_MAIN_INCLUDE`/`filterLeaseOrders`/fetch 语义 | 已锁定：R1 场景 2/3 断言 `H5_STALE_STATUS_CLEARED`、`H5_ENTRY_IN_LEASE`、`H5_ENTRY_COMPLETED` |
| D3 weapp 筛选持久化与入参优先级 | Architect | key `'my_leases_filter'`，值为合法对 `{mainTab, subFilter}`（`mainTab` ∈ `LEASE_MAIN_TABS` keys 且 `subFilter` ∈ `LEASE_SUB_FILTERS[mainTab]` keys）；非法/损坏/跨 Tab 组合回退 `{mainTab:'active', subFilter:''}`；显式 `router.params.status` 存在时经 `leaseInitFilter` 优先于 storage，无显式参数时读 storage；`useEffect([mainTab, subFilter])` 同步写入合法对；继续使用共享 `LeaseFilterBar`（无 Picker），不改 weapp 薄壳/路由注册 | 已锁定：R2 断言默认/栈返回/重挂载/入参优先/非法回退 5 组 token；R3 验证 #3790 `WEAPP_PICKER_REMOVED` 仍成立 |
| D4 稳定测试钩子（非视觉） | Architect | 复用共享 `LeaseFilterBar` 既有 `leases-main-tab-{active|completed}`、`leases-subfilter-{key|all}` 与 `data-active`；H5/weapp 订单卡新增 `data-testid={`lease-order-${order.id}`}`；只加 `data-testid`，不改文案/布局/样式/交互语义、不修改共享组件 | 已锁定：R1/R2 测试按此选择器交互；不改既有 #3790 测试依赖文本/角色断言 |
| D5 证据形态与静态行豁免 | Architect | R1/R2 为 render 行（真实 `render(` + `fireEvent` + `screen`；R2 含 Taro stub `__fireDidShow`）；R3 为 `evidence_type: static` 的 ESLint/定向回归/纯契约单测/构建/探针行（无 UI 行为声称，UI 行为由 R1/R2 承担），给予 Owner 豁免 / UI static exemption | 已锁定：Evidence Types 登记；plan-lint E_UI_EVIDENCE 豁免依据本行 |
| D6 selector 与运行边界 | Architect | selector 输出 5 模块（light-heavy、verification-matrix、plan-completeness、frontend-diag、diag-feasibility）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，内联最小步骤记录在头部；diag-feasibility 结论：不新增 console 诊断日志（仅保留既有 fetch/存储错误处理），jsdom 测试不依赖 Console 持久化；analyze 阶段保持 light 只读 | 已登记，不静默忽略 |
| D7 核心文档 / 跨端差异 / 范围 | Architect | 核心文档无冲突、无 Core Update（Issue 正文无 `## Core Update`）；不修改 `docs/spec/**`、`docs/cases/**`、`README.md`；H5 用 URL query、weapp 用 storage 为内部机制差异，用户可见契约一致，不新增 `docs/cases/h5-weapp-differences.md` 条目；不改后端/数据库/其他页面/PC；不回退 `LeaseFilterBar.jsx`/`leaseFilters.mjs` 已合入行为 | 已锁定：Out of Scope 登记；实现发现冲突走 `root_cause: plan_gap` 回 Architect |
| D8 工作量 | Architect | 2 个移动端产品源文件 + 1 个新渲染测试 + 1 个证据 runner + 3 行合同（R1/R2 render + R3 static 回归）+ 3 个证据产物 + plan/evidence/pre-ready；无迁移/无新增端点/无新增页面/无样式改动 | 已在 `### Workload` 写入 `Size: S` |

## Out of Scope

- 不修改后端 `handlers.GetOrders` / 路由 / 权限 / 响应结构 / 数据库模型 / migration / 数据。
- 不修改 H5/weapp 的页面结构与样式、文案（复用现有中文标签）、Pagination/触控/ScrollView 契约、订单操作按钮、取消订单/支付/归还/接收/发货导航逻辑与权限判断。
- 不修改共享 `frontend-mobile/src/components/LeaseFilterBar.jsx`、`frontend-mobile/src/utils/leaseFilters.mjs` 的筛选选项/顺序/文案/映射语义，不回退 #3790 已合入的共享筛选栏架构，不恢复 weapp 旧单 Picker。
- 不修改 weapp 薄壳（`pages-weapp/my-leases/index.tsx`）、路由注册、`app.config.ts`、页面 config 标题；不新增原生 HTML 交互/媒体标签或 weapp 样式禁区类。
- 不修改核心文档 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/**`、`docs/topics/h5-weapp-parity.md`、`docs/cases/h5-weapp-differences.md` 与 `README.md`。
- 不修改 PC 端页面、`OrderDetail.jsx`、`pages-weapp/order-detail/**`、Profile/Membership/AccountCancel/ReceiveConfirm 等入口页（入口 `?status=` 语义已兼容，无需改动）。
- 不实现跨会话/跨账号的筛选偏好同步或服务端持久化；不做 H5 URL 分享/书签兼容测试之外的通用路由框架改造。
- 不修改既有 `my-leases-filter-unify-3790.test.jsx`、`leaseFilters.test.mjs`、`h5-scroll-family-3376.test.jsx`、`scroll-pagination-3372.test.jsx` 的断言；不运行全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready 作为行级证据（由批次 gate 承担）；不执行预生产部署、真机/人工视觉复测。

### Workload

- Size: S
- Basis: 2 个移动端产品源文件（`MyLeases.jsx` H5 URL 同步、`pages-weapp/MyLeases.jsx` 存储持久化）+ 1 个新渲染/路由测试 + 1 个证据 runner（3 行合同：H5 render、weapp render、static 回归构建）+ 3 个证据产物 + plan/evidence/pre-ready；无迁移、无新增端点、无新增页面、无样式改动
- Confidence: high（根因与入口路径已在最新 `origin/develop` 只读基线核对，测试基建有 #3790 / MemoryRouter / Taro stub 先例）

### Files（变更文件清单）

实现：

- `frontend-mobile/src/pages/MyLeases.jsx`
- `frontend-mobile/src/pages-weapp/MyLeases.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/my-leases-filter-persist-3760.test.jsx`
- `scripts/verify-3760.sh`

证据产物：

- `docs/evidence/3760/plan.md`
- `docs/evidence/3760/R1-h5-filter-persist.txt`
- `docs/evidence/3760/R2-weapp-filter-persist.txt`
- `docs/evidence/3760/R3-regression-build.txt`
- `docs/evidence/3760/evidence.json`
- `docs/evidence/3760/pre-ready-3760.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

