## Accepted Plan (Rev 1)

Issue: #3395 — [Bug] H5 /instrument 缺参直达以空 id 发 3 个请求（#3392 同类剩余面）
Checks-Index: v1

Tags: bug, frontend, scope:mobile

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,scope:mobile" --files "frontend-mobile/src/pages/Detail.jsx,frontend-mobile/src/pages-weapp/Detail.jsx,frontend-mobile/scripts/page-smoke/detail-missing-param-3395.test.jsx,scripts/verify-3395.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 D11 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不修改任何控件**，只补「无参数可取值」时的终止分支；控件可达性由 R2/R3 带参回归的 `render(` DOM 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：两个改动文件的 `if (!id)` 是**有意不取数**，把「不取数」的后果显式化为终止态；既有 `catch {}` 与请求分支一字不改）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：可达入口 = canonical 路由 `App-H5.jsx:275`，浏览器地址栏直接命中，无上游数据前置，见「可达性」）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 API 契约、不改模型）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，判定靠 DOM 文本与请求计数）。
> - 本轮未执行 `npm run smoke` / `npm run build` / `npm run build:weapp` / `npx eslint` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `e7217e1f4`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 **Vite + `App-H5.jsx` 路由表**（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`（`import App from './App-H5.jsx'`）；`frontend-mobile/package.json` 的 `build` = `vite build` |
| 2 | canonical 路由 `/instrument` **已注册**，可选鉴权 | `frontend-mobile/src/App-H5.jsx:275`（`<Route path="/instrument" element={<ProtectedRoute requireAuth={false}><Detail /></ProtectedRoute>} />`）；`discoverH5Routes()` 解析结果 `{ path: '/instrument', component: 'Detail' }` |
| 3 | `id` 从 query 同步派生，`null` / `undefined` 字面量**未归一化** | `frontend-mobile/src/pages/Detail.jsx:41`（`useSearchParams`）、`:42`（`const id = searchParams.get('id') || ''`） |
| 4 | 取数 effect **无条件执行**：`id` 为空也发 3 个请求；staff 身份再加 1 个审计日志请求 | `frontend-mobile/src/pages/Detail.jsx:129`（`useEffect`）、`:130`（`fetchData`）、`:132`（`setLoading(true)`）、`:137-139`（`/public/instruments/${id}`、`/display-media`、`/pricing-v2`）、`:152`（`/users/me`）、`:159`（`/orders/by-instrument-sn`）、`:167`（`/admin/audit-logs?...resource_id=${id}`）、`:174`（`setLoading(false)`）、`:177`（deps `[id]`） |
| 5 | 缺参时先发空 id 请求，再靠响应失败落到「乐器不存在」；`loading` 期间显示「加载中...」 | `frontend-mobile/src/pages/Detail.jsx:188-190`（`if (loading)` → 「加载中...」）、`:192-194`（`if (!instrument)` → 「乐器不存在」） |
| 6 | 详情可交互区块（加购/立即租赁/购物车入口）在 `!instrument` 时**不会**渲染，但 `!id` 时会先渲染「加载中...」再渲染终止态 | `frontend-mobile/src/pages/Detail.jsx:461`（`data-testid="detail-cart-entry"`）、`:485`（「加入购物车」）、`:492`（「立即租赁」）、`:208`（「乐器详情」） |
| 7 | weapp 端是**独立实现**（不是共享 jsx），`id` 取自 Taro router params，同样无前置 | `frontend-mobile/src/pages-weapp/Detail.jsx:40-41`（`getCurrentInstance().router?.params`）、`:121`（`useCallback`）、`:128-130`（3 个无条件请求）、`:165`（`setLoading(false)`）、`:169-171`（mount effect）、`:176-178`（`useDidShow` 二次取数）、`:189-191`（「加载中...」）、`:193-195`（「乐器不存在」） |
| 8 | weapp 页薄壳 + 注册存在（`pages-weapp/detail/index`） | `frontend-mobile/src/pages-weapp/detail/index.tsx:2`（`import Detail from '../Detail'`）；`frontend-mobile/src/app.config.ts:5`（`'pages-weapp/detail/index'`） |
| 9 | H5 与 weapp 的 `Detail` 是**两份独立业务实现**（不是 `.tsx` 薄壳共享），跨端对等必须两端各改一处 | 事实 #3/#4 与 #7 的路径不同；`frontend-mobile/src/pages/detail/index.tsx:2` 只薄壳到 H5 版 |
| 10 | 终止文案「乐器不存在」**已存在**于两个文件；本单不新造文案、不新增 i18n key | `frontend-mobile/src/pages/Detail.jsx:193`、`frontend-mobile/src/pages-weapp/Detail.jsx:194` |
| 11 | 详情页三段并行请求的接口全部已注册；本单**不改请求参数**、不改后端 | `bash scripts/api-endpoint-check.sh --extract`：`GET /api/public/instruments/:id`、`GET /api/public/instruments/:id/display-media`、`GET /api/public/instruments/:id/pricing-v2`、`GET /api/users/me`、`GET /api/orders/by-instrument-sn`、`GET /api/admin/audit-logs` |
| 12 | 现有渲染用例全部走**带参**主链路，无「缺参」断言需要翻转 | `frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx`（H5 `?id=inst-long`、weapp `/?id=inst-long`）、`staff-cart-2962.test.jsx:129/143`（`/detail?id=inst-1`）；`routes.js` 的 `criticalRoutes` 无 `/instrument` 行 |
| 13 | 冒烟基建可直接复用：`setup.js` 装 fetch 桩（默认 STAFF token）、`installFetchMock()` 返回 `vi.fn`、`customerToken()`、`taro-stub` 把 `window.location.search` 映射为 Taro router params | `frontend-mobile/scripts/page-smoke/setup.js:8/49`、`mock-platform.js:16-57`、`taro-stub.js:3-6/40`、`detail-sn-fulltext-2967.test.jsx:26-33/170-180` |
| 14 | 测试档位：`vitest` include `scripts/page-smoke/**/*.test.jsx`；ESLint `no-undef: error` 且 `**/*.test.jsx` 在 ignores 内 | `frontend-mobile/vitest.config.js`（include / setupFiles / alias `@tarojs/taro` → `taro-stub.js`）、`frontend-mobile/eslint.config.mjs:70` |
| 15 | 构建必须 Node 22（Taro v4 不兼容 Node 24）；H5 证据用 Vite `npm run build`，weapp 证据用 `npm run build:weapp` + wxml 探针 | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3227.sh:76-81`（`NODE22_BIN` 先例）、`scripts/verify-3227.sh:64-72`（`heavy-run.sh` 包装先例） |
| 16 | Issue 正文行号与 `origin/develop` **一致**（`Detail.jsx:42/129/137-139/167/174/192-194`） | 事实 #3/#4/#5 的行号 |
| 17 | Issue 正文原把详情端点写成「`GET` + `/api/public/instruments/` + 变量插值」形态，`scripts/api-endpoint-check.sh --check` 判 `UNKNOWN_ENDPOINT`（归一化只认 `{x}` / `<x>` / `:x` / `*` 段）；本单分析期已把正文改为 `GET /api/public/instruments/:id`，`OK=2 UNKNOWN=0` | `bash scripts/api-endpoint-check.sh --check <body>` 的前后对照（改前 `UNKNOWN=1`，改后 `UNKNOWN=0`） |

## 同族扫描（#3392 分析期「同族再扫描」的剩余面收敛）

| 路由 / 页面 | 组件 | 缺参形态 | 归属 |
|---|---|---|---|
| `/instrument`（canonical，query） | `pages/Detail.jsx` | **空 id 3 个请求**（staff 另加 audit-logs）+ 先「加载中...」后「乐器不存在」 | **本单（#3395）H5 面** |
| `/pages-weapp/detail/index`（weapp） | `pages-weapp/Detail.jsx` | 同构空 id 请求（3 个 + staff audit-logs；`useDidShow` 会二次触发） | **本单（#3395）weapp 对等面**（事实 #9：独立实现，不修则两端行为分叉，见 D2） |
| `/return`、`/staff/receive`、`/return-settlement` | 见 #3392 | 空 id 请求 / 空表单 / 空收据 | #3392（已 accepted，合同冻结，不重复） |
| `/receive`、`/content` | `ReceiveConfirm`、`ContentPage` | 永久 spinner | #3391（不重复） |
| `/payment`、`/repair-quote` | `Payment`、`RepairQuote` | 永久 spinner | #3394（不重复） |
| `/staff/instrument`、`/staff/instrument/:id` | `StaffInstrumentDetail` | 缺参终止态 | #3389（不重复） |
| 其余 7 条路径参数路由 | 见 #3390 | 路径参数被丢弃 | #3390（不重复） |
| `/checkout`、`/my-leases`、`/cart`、`/order-detail` 等 | — | 参数必填且入口恒带参；缺参有既有终止/阻断视图 | 无需变更 |

- 结论：本轮扫描后**没有**新的同类剩余面需要当日立项；#3392 分析期创建的 #3394 / #3395 已覆盖其余分支，本单是其中「空 id 请求」类的最后一个 H5+weapp 面。

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 浏览器直接打开 `/instrument`（手输 / 外链 / 分享链接被截断） | 无 `id` | 3 个空 id 请求（staff 身份 4 个），首帧「加载中...」→「乐器不存在」 | 终止态「乐器不存在」，**0 个请求**（含 audit-logs） |
| `/instrument?id=` / `?id=null` / `?id=undefined` | 归一化后为空串（`null`/`undefined` 字面量为真值，现状会请求 `/public/instruments/null`） | 同上（`null` 形态请求尾部为 `/null`） | 同上终止态，**0 个请求** |
| weapp 直接进入 `pages-weapp/detail/index`（无 query） | 无 `id` | 同构空 id 请求（mount + `useDidShow` 两次触发，`Promise.all` 每组 3 个） | 终止态「乐器不存在」，**0 个请求** |
| `/instrument?id=inst-1`（应用内正常入口：首页 / 搜索 / 订单卡片 / 归还接收页跳转） | 有 `id` | 正常渲染详情 | **零行为变化**（R2 回归） |
| weapp `pages-weapp/detail/index?id=inst-1` | 有 `id` | 正常渲染详情 | **零行为变化**（R3 带参回归） |

- 上游前置条件：**无**。canonical 路由由 React Router 直接匹配（事实 #2），weapp 页由 Taro 路由直接进入；不依赖登录态以外的数据，也不需要后端配合 → 不存在「新逻辑不可达」风险。

## 变更设计（实现前锁定）

### D1 方向：两个 `Detail` 实现各补一条「缺参终止态」，不新增页面、不改路由、不改后端

- 判定量统一为 `id`（归一化 `'null'` / `'undefined'` → `''`，与 #3392 对 `order_id` 的归一化同口径）。
- 缺参时：**不发任何业务请求**、**不渲染详情/可交互区块**、渲染既有终止文案「乐器不存在」。
- 有参主链路零行为变化（R2/R3 覆盖）。

### D2 weapp 对等面纳入本单（跨端一致性）

- `pages/Detail.jsx`（H5，Vite）与 `pages-weapp/Detail.jsx`（weapp）是**两份独立实现**（事实 #9），缺陷同构（事实 #4/#7）。
- 只修 H5 会让「同一页面、同一缺参入口」在两端行为分叉，而 `docs/cases/h5-weapp-differences.md` 未登记该差异（`grep` 无「缺参」条目）→ 按 `AGENTS.md` 的强制同步要求，两个实现必须同批收敛。
- Issue 的 Out of Scope 是「不改 weapp **参数形态**」：本单**不改** weapp 的参数读取方式（仍是 `Taro.getCurrentInstance().router?.params`），只加取数前置与渲染早退。

### D3 H5 `pages/Detail.jsx` 实现

```jsx
const [searchParams] = useSearchParams()
// #3395：缺参直达（手输/外链/截断分享）时把 null/undefined 字面量一并归一化为缺参。
const idRaw = searchParams.get('id') || ''
const id = (idRaw === 'null' || idRaw === 'undefined') ? '' : idRaw
```

- effect 内首行加前置（渲染早退拦不住 effect，必须双保险）：

```jsx
const fetchData = async () => {
  // #3395：缺参不发任何业务请求（详情 / 媒体 / 定价 / 审计日志）。
  if (!id) { setLoading(false); return }
  try {
```

- `if (loading)` 之前加早退（`id` 同步派生，首帧即可判定，无「加载中...」闪烁）：

```jsx
// #3395：缺参直达不渲染详情/可交互区块（复用既有终止文案）。
if (!id) {
  return <View className="p-4">乐器不存在</View>
}
```

- 影响面：缺参入口 → 终止态；`/instrument?id=<x>` 主链路（海报/媒体/定价/加购/订单状态）零改动。

### D4 weapp `pages-weapp/Detail.jsx` 实现

```jsx
const instance = Taro.getCurrentInstance()
const routerParams = instance.router?.params || {}
const idRaw = routerParams.id || ''
// #3395：与 H5 同口径归一化，缺参不取数。
const id = (idRaw === 'null' || idRaw === 'undefined') ? '' : idRaw
```

- `fetchData`（`useCallback`）首行加前置；deps 已含 `id`（`:167`），无需改依赖数组：`mount` 与 `useDidShow` 两条触发路径同时被拦住：

```jsx
const fetchData = useCallback(async () => {
  // #3395：缺参不发任何业务请求；mount 与 useDidShow 共用此守卫。
  if (!id) { setLoading(false); return }
  try {
```

- `if (loading)` 之前加早退，视觉与既有终止分支一致：

```jsx
if (!id) {
  return <View style={{ padding: 16 }}>乐器不存在</View>
}
```

### D5 文案：复用「乐器不存在」，不新增 i18n key、不改 `docs/spec/ui/ui.md`

- 两个文件内既有用户面文案（事实 #10），语义正确（缺参时乐器确实未知/不存在）。
- `ui.md` 的详情页路由行（`:170` `/instrument/:id`、`:214`）描述的是**路径参数形态**，#3390 是 `App-H5.jsx` 路径兼容层的唯一 owner；本单不与其争同一文档口径，也不新增页面/控件 → 不触发核心文档变更（`AGENTS.md ## Core Documents` 各项与本改动无冲突）。

### D6 证据形态（7 行，全部由 `scripts/verify-3395.sh` 生成）

- R1 = H5 缺参终止态 jsdom `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`，4 个入口）+ 同文件内联复刻修前形态的负例组件（可证伪）。
- R2 = H5 带参主链路回归 + `discoverH5Routes()` 接线断言。
- R3 = weapp 对等面（缺参终止 + 修前形态负例 + 带参回归；`taro-stub` 注入 router params）。
- R4 = 两个改动源文件 ESLint；R5 = H5 生产构建（Vite）；R6 = 全量 `npm run smoke`；R7 = weapp 构建 + wxml 原生标签探针 + 详情页 bundle 存在。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3395`（#3046）。
- 用例实现约定：每个入口渲染前先 `cleanup()` + `global.fetch.mockClear()`（fetch 桩由 `setup.js` 安装）；断言在 `waitFor` 稳定后读取 `screen.*` 与 `global.fetch.mock.calls`；请求判定一律用 **URL 精确后缀**（`endsWith('/public/instruments/')`、`endsWith('/public/instruments/inst-1')`、`endsWith('/display-media')`、`endsWith('/pricing-v2')`），避免 `/public/instruments/inst-1` 被误判为空 id；负例组件在同文件内联定义（不 import 修复后组件），token 在断言全部通过后 `process.stdout.write` 输出（`setup.js` 已 mock `console.log`）。

### D7 本单**不改** `App-H5.jsx` / `app.config.ts` / `platform/navigation.js`

- `/instrument` 已正确接线（事实 #2）；路径参数重定向是 #3390 的唯一 owner；weapp 路由映射已保留 query（`platform/navigation.js:76-82` 的 `toWeappRoute` 把 query 追加到目标 url），无需改动。

### D8 重命令一律经 host 锁包装 + Node 22

- runner 用 `NODE22_BIN` 探测 `~/.nvm/versions/node/v22*/bin`（先例 `scripts/verify-3227.sh:76-81`），`PATH` 前置后调用 `npm`/`npx`。
- `npm run build` / `npm run smoke` / `npm run build:weapp` / `npx eslint` 经 `HEAVY_RUN`（默认 `~/.config/opencode/scripts/heavy-run.sh`，缺省回退直接执行）包装（先例 `scripts/verify-3227.sh:64-72`）；锁只覆盖单条命令。

### D9 H5 证据用 Vite `npm run build`，不跑 Taro `build:h5`

- `App-H5.jsx` 只在 Vite 产物中（事实 #1）；共享 H5 源 `pages/Detail.jsx` 的 Taro 侧由 R4 ESLint 覆盖，weapp 侧由 R7 `build:weapp` 覆盖。

### D10 语义权威 = `target_semantics`

- 目标口径：缺参必须渲染终止态且**零业务请求**；不引用历史基线（现状即缺陷面）。

### D11 `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`

- 两个标签只标注领域/范围，不派生检查模块 → 登记，不静默忽略。

### D12 不改验收工具/规则

- `~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff（验收规则独立性）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 浏览器直接打开 `/instrument`（无 `id`）时，页面先以空 id 请求 `GET /api/public/instruments/`、`/display-media`、`/pricing-v2`（staff 身份再加 `/api/admin/audit-logs?...resource_id=`），随后才渲染「乐器不存在」；weapp 同页同构（mount + `useDidShow` 各触发一次） |
| trigger | `App-H5.jsx:275` 命中 `/instrument`；`Detail.jsx:42` 取参得空串 → `:129` effect 无前置 → `:137-139` 发空 id 请求；weapp `pages-weapp/Detail.jsx:41` 取到空 `id` → `:121` `fetchData` 无前置 → `:128-130` 同构 |
| root cause | 取数 effect 把「参数缺失」和「乐器不存在」混在同一路径：先发空 id 请求，再靠响应失败落到终止态。缺的是**取数前的参数前置**（与 #3392 同一判据） |
| test blind spot | `scripts/page-smoke/` 对两页只有**带参**渲染用例（`detail-sn-fulltext-2967`、`staff-cart-2962`）；应用内入口恒带 `id` → 空请求不进任何断言；构建通过 + Console 无报错无法暴露 |
| same-class paths | 同族扫描 8 类（见「同族扫描」）：本单 2 个 `Detail` 实现；其余由 #3392 / #3391 / #3394 / #3389 / #3390 承接 |
| fix layer | 仅两个 `Detail` 实现的**取数前置 + 渲染分支**（各 1 处派生归一化 + 1 处 effect 前置 + 1 处渲染早退）；路由层、后端、DB 零改动 |
| red-green | 红：同文件内联复刻修前形态（`NaiveH5Detail` 无条件 3 请求 + 渲染「乐器详情」；`NaiveWeappDetail` 同构）→ 空 id 请求命中 / 终止文案缺失（`R1_NAIVE_PANEL_RED=1`、`R3_WEAPP_NAIVE_PANEL_RED=1`）；修后同入口零请求、出现「乐器不存在」、无详情控件 |
| rejection basis | 只加终止文案但 effect 仍发空 id 请求，或只删请求但保留「加载中...」/详情区块 → 判红（`R1_ZERO_FETCH_CALLS` / `R1_NO_SPINNER` / `R1_NO_DETAIL_CONTROLS` 变 0） |
| prevention | 两个实现各新增 jsdom 渲染回归（缺参 + `null`/`undefined` 字面量 + 零请求 + 带参回归），负例组件保证「无终止分支 / 无条件取数」判据恒可证伪 |
| blast radius | 空参语义只在两个文件各一处改变（空请求 + spinner → 终止文案）；带参主链路（详情/海报/媒体/定价/加购/立即租赁/订单状态）零改动 |
| semantics authority | 本单为 `target_semantics`（目标口径 = 缺参必须终止态且零请求） |
| observability | 前端无既有埋点通道，本单不新增日志/埋点；判定靠渲染断言与请求计数（记录为已知边界） |
| rollback | 两个单文件小 hunk（派生归一化 + effect 前置 + 渲染早退），无 schema/接口依赖 → revert 即回原行为 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 `/instrument` 缺参（无 `id`、`?id=`、`?id=null`、`?id=undefined`）：不空转、不渲染详情区块；修前形态负例仍发空 id 请求并渲染详情 | `frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/scripts/page-smoke/detail-missing-param-3395.test.jsx` | `bash scripts/verify-3395.sh r1`（内部 `vitest run` 单文件 + `-t '^R1'` + `render(` jsdom 渲染，`MemoryRouter` 四入口 + 负例组件） | 修后工作树；fetch 桩由 `setup.js` 安装；STAFF token | H5（jsdom 渲染同一共享源） | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_NO_DETAIL_CONTROLS=1`、`R1_ZERO_FETCH_CALLS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_UNDEFINED_LITERAL_TERMINAL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3395/R1-detail-missing-param.txt` |
| R2 带参主链路零回归 + canonical 接线不变：`/instrument?id=inst-1` 渲染「乐器详情」+ `detail-title`，三段请求各命中一次；`discoverH5Routes()` 中 `/instrument` 仍指向 `Detail` | `frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/scripts/page-smoke/detail-missing-param-3395.test.jsx` | `bash scripts/verify-3395.sh r2`（内部 `vitest run` + `-t '^R2'` + `render(` jsdom 渲染 + `discoverH5Routes()` 接线断言） | 修后工作树；fetch 桩返回 `fixtures.instrument` / `fixtures.pricingV2` | H5（jsdom） | `R2_DETAIL_RENDERED=1`、`R2_INSTRUMENT_REQUEST=1`、`R2_DISPLAY_MEDIA_REQUEST=1`、`R2_PRICING_V2_REQUEST=1`、`R2_ROUTE_WIRED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3395/R2-detail-with-param-regression.txt` |
| R3 weapp 对等面：缺参终止（零请求、无详情控件）+ 修前形态负例仍发空 id 请求 + 带参回归渲染详情 | `frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/scripts/page-smoke/detail-missing-param-3395.test.jsx` | `bash scripts/verify-3395.sh r3`（内部 `vitest run` + `-t '^R3'` + `render(` jsdom 渲染，`window.location.search` 注入 Taro router params） | 修后工作树；platform mock 切到 weapp 形态；`fixtures.instrument` | weapp（jsdom 渲染 weapp 实现） | `R3_WEAPP_TERMINAL_TEXT=1`、`R3_WEAPP_NO_SPINNER=1`、`R3_WEAPP_NO_DETAIL_CONTROLS=1`、`R3_WEAPP_ZERO_FETCH_CALLS=1`、`R3_WEAPP_WITH_PARAM_DETAIL=1`、`R3_WEAPP_NAIVE_PANEL_RED=1`、`R3_VITEST_EXIT=0` | `docs/evidence/3395/R3-weapp-detail-parity.txt` |
| R4 两个改动源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx` | `bash scripts/verify-3395.sh r4`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | `docs/evidence/3395/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3395.sh` | `bash scripts/verify-3395.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R5_H5_BUILD_EXIT=0` | `docs/evidence/3395/R5-h5-build.txt` |
| R6 冒烟全量回归通过（含本单新增用例与既有详情页用例） | `frontend-mobile/scripts/page-smoke/detail-missing-param-3395.test.jsx`、`scripts/verify-3395.sh` | `bash scripts/verify-3395.sh r6`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3395/R6-smoke.txt` |
| R7 weapp 构建通过、产物无原生 HTML 交互标签、详情页 bundle 存在（weapp 实现对等改动不回退 Taro 编译） | `scripts/verify-3395.sh` | `bash scripts/verify-3395.sh r7`（`npm run build:weapp` + wxml 探针 + bundle 存在断言，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1` | `docs/evidence/3395/R7-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩（`setup.js`）：`/public/instruments/*` → `fixtures.instrument`、`/pricing-v2` → `fixtures.pricingV2`、`/users/me` → `fixtures.user`；`localStorage.token=makeToken()`（STAFF）；四入口 `['/instrument', '/instrument?id=', '/instrument?id=null', '/instrument?id=undefined']`；负例 `NaiveH5Detail`（内联复刻 `:137-139` 无条件 3 请求 + 渲染「乐器详情」） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/instrument" element={<Detail />} /></Routes></MemoryRouter>)` | `docs/evidence/3395/R1-detail-missing-param.txt` | 见 Assertions R1 | 恢复修前形态（无 effect 前置 / 无渲染早退）→ `R1_TERMINAL_TEXT=0`、`R1_ZERO_FETCH_CALLS=0`、`R1_NO_DETAIL_CONTROLS=0`；负例不再发空请求或不再渲染详情 → `R1_NAIVE_PANEL_RED=0` |
| R2 | fetch 桩返回 `fixtures.instrument` / `fixtures.pricingV2`；路由表由 `discoverH5Routes()` 解析真实 `App-H5.jsx` | `render(<MemoryRouter initialEntries={['/instrument?id=inst-1']}><Routes><Route path="/instrument" element={<Detail />} /></Routes></MemoryRouter>)` + `discoverH5Routes()` | `docs/evidence/3395/R2-detail-with-param-regression.txt` | 见 Assertions R2 | 早退条件写成 `if (loading)` 或放到 `if (loading)` 之后 → 带参链路被误判为缺参（`R2_DETAIL_RENDERED=0`）；删除/改指 canonical 路由 → `R2_ROUTE_WIRED=0` |
| R3 | 同 R1 的 fetch 桩；platform mock 取 weapp 形态（`__envState.miniProgram=true`，沿用 `detail-sn-fulltext-2967` 写法）；缺参入口 `window.history.replaceState({}, '', '/pages-weapp/detail/index')`，带参入口 `/?id=inst-1`；负例 `NaiveWeappDetail`（内联复刻 `:128-130` 无条件 3 请求 + 渲染「立即租赁」） | `render(<DetailWeapp />)`（Taro router params 经 `taro-stub` 从 `window.location.search` 解析） | `docs/evidence/3395/R3-weapp-detail-parity.txt` | 见 Assertions R3 | 保留无条件 `Promise.all` → 出现尾部为 `/public/instruments/` 的请求（`R3_WEAPP_ZERO_FETCH_CALLS=0`）；不早退 → 出现「加载中...」/详情控件（`R3_WEAPP_NO_SPINNER=0` / `R3_WEAPP_NO_DETAIL_CONTROLS=0`）；负例不发空请求 → `R3_WEAPP_NAIVE_PANEL_RED=0` |
| R4 | 修后 fix commit 工作树 + Node 22；两个改动源文件 | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3395/R4-eslint.txt` | 见 Assertions R4 | 漏 import（如新增 `Text`/`View` 未引入）→ `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `R4_ESLINT_FILES` 变 `1` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3395/R5-h5-build.txt` | 见 Assertions R5 | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） |
| R6 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含既有 `detail-sn-fulltext-2967`、`staff-cart-2962`） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3395/R6-smoke.txt` | 见 Assertions R6 | 既有带参用例被早退拦截 → `R6_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` |
| R7 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + `dist-weapp/pages-weapp/detail/index.js` 存在断言 | `docs/evidence/3395/R7-weapp-probe.txt` | 见 Assertions R7 | weapp 可达路径引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；详情页未进构建 → `R7_WEAPP_PAGE_BUNDLE=0` |

### Assertions

- **R1**：`R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_NO_DETAIL_CONTROLS=1`、`R1_ZERO_FETCH_CALLS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_UNDEFINED_LITERAL_TERMINAL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的 DOM 文本 + 真实请求 URL**，不是源码变量名。四入口 `waitFor` 稳定后：`screen.getByText('乐器不存在')` 命中、`screen.queryByText('加载中...')` 为 `null`、`screen.queryByText('乐器详情')` 与 `screen.queryByTestId('detail-title')`、`screen.queryByTestId('detail-cart-entry')` 均为 `null`（不渲染详情/可交互区块）；`global.fetch.mock.calls.length === 0`（含 `/admin/audit-logs`，因为 setup 默认 STAFF token 本会触发该请求）。
  - `R1_NULL_LITERAL_TERMINAL` / `R1_UNDEFINED_LITERAL_TERMINAL`：`?id=null` 与 `?id=undefined` 同样落到终止态，证明归一化与终止态协作正确（未归一化时会请求尾部为 `/null` / `/undefined` 的详情路径并渲染详情）。
  - 可假性：同文件内联 `NaiveH5Detail`（复刻修前 `:137-139` 无条件取数 + 渲染「乐器详情」）在 `/instrument` 下必须命中至少 3 个尾部为 `/public/instruments/...` 的空 id 请求、渲染「乐器详情」且**没有**「乐器不存在」→ `R1_NAIVE_PANEL_RED=1` 证明判据不是恒真。
- **R2**：`R2_DETAIL_RENDERED=1`、`R2_INSTRUMENT_REQUEST=1`、`R2_DISPLAY_MEDIA_REQUEST=1`、`R2_PRICING_V2_REQUEST=1`、`R2_ROUTE_WIRED=1`、`R2_VITEST_EXIT=0`。
  - `/instrument?id=inst-1`：出现「乐器详情」与 `data-testid="detail-title"`；`global.fetch.mock.calls` 中**恰好 1 条**以 `/public/instruments/inst-1` 结尾、**1 条**以 `/display-media` 结尾、**1 条**以 `/pricing-v2` 结尾（用后缀精确匹配，不接受 `includes` 粗匹配）。
  - `R2_ROUTE_WIRED`：`discoverH5Routes()` 中 `path === '/instrument'` 且 `component === 'Detail'` 的条目数 = `1`。
- **R3**：`R3_WEAPP_TERMINAL_TEXT=1`、`R3_WEAPP_NO_SPINNER=1`、`R3_WEAPP_NO_DETAIL_CONTROLS=1`、`R3_WEAPP_ZERO_FETCH_CALLS=1`、`R3_WEAPP_WITH_PARAM_DETAIL=1`、`R3_WEAPP_NAIVE_PANEL_RED=1`、`R3_VITEST_EXIT=0`。
  - 缺参入口：出现「乐器不存在」、无「加载中...」、`queryByTestId('detail-title')` 与 `queryByText('立即租赁')` 均为 `null`、`global.fetch.mock.calls.length === 0`（覆盖 mount 与 `useDidShow` 两条触发路径）。
  - 带参入口 `/?id=inst-1`：`getByTestId('detail-title')` 命中（带参主链路未被早退误伤）。
  - 可假性：`NaiveWeappDetail` 复刻修前 `:128-130` 无条件取数 → 至少 1 个尾部为 `/public/instruments/` 的请求，且渲染「立即租赁」、无「乐器不存在」。
- **R4**：`R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`。
- **R5**：`R5_H5_BUILD_EXIT=0`。
- **R6**：`R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`。
- **R7**：`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1`。
- **provenance**：7 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3395` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3395/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3395/R1-detail-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3395/R2-detail-with-param-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3395/R3-weapp-detail-parity.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3395/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3395/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3395/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3395/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3395.sh r1` | `docs/evidence/3395/R1-detail-missing-param.txt` | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_NO_DETAIL_CONTROLS=1`、`R1_ZERO_FETCH_CALLS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_UNDEFINED_LITERAL_TERMINAL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | 全部为 `1`，`R1_VITEST_EXIT=0` | 恢复修前「无条件取数」形态 → `R1_ZERO_FETCH_CALLS=0`、`R1_NO_SPINNER=0`、`R1_TERMINAL_TEXT=0`；负例不再发空 id 请求 → `R1_NAIVE_PANEL_RED=0` | dev |
| R2 | `bash scripts/verify-3395.sh r2` | `docs/evidence/3395/R2-detail-with-param-regression.txt` | `R2_DETAIL_RENDERED=1`、`R2_INSTRUMENT_REQUEST=1`、`R2_DISPLAY_MEDIA_REQUEST=1`、`R2_PRICING_V2_REQUEST=1`、`R2_ROUTE_WIRED=1`、`R2_VITEST_EXIT=0` | 全部为 `1`，`R2_VITEST_EXIT=0` | 早退条件写在 `if (loading)` 之后 → `R2_DETAIL_RENDERED=0`；路由被改指 → `R2_ROUTE_WIRED=0` | dev |
| R3 | `bash scripts/verify-3395.sh r3` | `docs/evidence/3395/R3-weapp-detail-parity.txt` | `R3_WEAPP_TERMINAL_TEXT=1`、`R3_WEAPP_NO_SPINNER=1`、`R3_WEAPP_NO_DETAIL_CONTROLS=1`、`R3_WEAPP_ZERO_FETCH_CALLS=1`、`R3_WEAPP_WITH_PARAM_DETAIL=1`、`R3_WEAPP_NAIVE_PANEL_RED=1`、`R3_VITEST_EXIT=0` | 全部为 `1`，`R3_VITEST_EXIT=0` | weapp 保留无条件 `Promise.all` → `R3_WEAPP_ZERO_FETCH_CALLS=0`；负例不发空请求 → `R3_WEAPP_NAIVE_PANEL_RED=0` | dev |
| R4 | `bash scripts/verify-3395.sh r4` | `docs/evidence/3395/R4-eslint.txt` | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | `0` / `0` / `2` | 漏 import → `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 一个文件 → `R4_ESLINT_FILES=1` | dev |
| R5 | `bash scripts/verify-3395.sh r5` | `docs/evidence/3395/R5-h5-build.txt` | `R5_H5_BUILD_EXIT=0` | `0` | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0` | dev |
| R6 | `bash scripts/verify-3395.sh r6` | `docs/evidence/3395/R6-smoke.txt` | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | `0` / `1` / `0` | 既有详情页用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未收录 → `R6_SMOKE_PASSED_FILES_POSITIVE=0`；汇总出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R7 | `bash scripts/verify-3395.sh r7` | `docs/evidence/3395/R7-weapp-probe.txt` | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1` | `0` / `0` / `1` | weapp 引入原生 HTML 交互标签 → `R7_WEAPP_NATIVE_TAGS` 非 `0`；详情页未进构建 → `R7_WEAPP_PAGE_BUNDLE=0` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实路由渲染，断言 DOM 文本与请求计数 |
| R2 | render | 同上，外加 `discoverH5Routes()` 接线断言 |
| R3 | render | 同上（weapp 实现），`taro-stub` 注入 router params + 修前形态负例对照渲染 |
| R4 | build | 两个改动源文件 ESLint |
| R5 | build | Vite H5 生产构建 |
| R6 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R7 | build | weapp 构建 + wxml 探针 + 详情页 bundle 存在 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build`（**不是** Taro `build:h5`） |
| 路由表 | `frontend-mobile/src/App-H5.jsx:275` | `/instrument` 已注册（`ProtectedRoute requireAuth={false}`）；`discoverH5Routes()` 实测 `{ path: '/instrument', component: 'Detail' }` |
| H5 组件 | `frontend-mobile/src/pages/Detail.jsx:41-42/129-139/152/159/167/174/177/188-194/208/295/461` | query 取参；effect 无前置；`loading` 初值 true；无缺参终止态 |
| weapp 组件 | `frontend-mobile/src/pages-weapp/Detail.jsx:40-41/121-130/143/150/158/165/169-178/189-195` | router params 取参；`fetchData` 无前置；`useDidShow` 二次触发；无缺参终止态 |
| 可复用文案 | `frontend-mobile/src/pages/Detail.jsx:193`、`frontend-mobile/src/pages-weapp/Detail.jsx:194` | 「乐器不存在」两个文件内均已存在，无需新 key |
| 既有测试面 | `frontend-mobile/scripts/page-smoke/detail-sn-fulltext-2967.test.jsx`、`staff-cart-2962.test.jsx:129/143`、`routes.js:8-...` | 两页现有用例全部带参；`criticalRoutes` 无 `/instrument` 行 → 无既有断言需要翻转 |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`taro-stub.js`、`routes.js:164-168` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装；`taro-stub` 提供 `getCurrentInstance().router.params`；`discoverH5Routes()` 可解析真实路由表 |
| 接口注册 | `bash scripts/api-endpoint-check.sh --extract` | 本单涉及的 6 条端点全部存在；本单不改请求参数 |
| 构建约束 | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3227.sh:64-81` | Node 22 + `heavy-run.sh` 包装先例 |

**差异核对与损坏输入拒绝**

- Issue 正文行号与 `origin/develop` 一致（事实 #16），无漂移。
- Issue 正文建议「缺参时不发任何业务请求、直接渲染终止文案（复用现有「乐器不存在」）」与本计划 D3/D4 一致。
- Issue 正文原把详情端点写成「`GET` + `/api/public/instruments/` + 变量插值」形态，在 `--check` 下判 `UNKNOWN_ENDPOINT`；分析期已把正文改为 `:id` 形态（事实 #17，改后 `OK=2 UNKNOWN=0`），本单不因此改代码。
- 夹具必须让**终止文案**、**详情标记**、**请求 URL** 三者唯一可辨：`getByText('乐器不存在')`、`queryByText('乐器详情')` / `queryByTestId('detail-title')`、`fetch.mock.calls` 后缀匹配；不接受「源码里出现某字符串」这类代理证据。
- 若实现时发现 `Detail.jsx` 的取数结构被并发改动（例如新增其他 effect 依赖 `id`），以本计划 D3/D4 的「派生归一化 + effect 首行前置 + 渲染早退」顺序为准 rebase，不改判据。

**工具预检（light 边界）**

- 本轮只读：`gh issue view/edit`、`git log/show`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash ~/.config/opencode/scripts/plan-lint.sh`（本地草稿自检）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `npx eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1–R3 只证明分支/请求/文本语义，不证明视觉位置；weapp 真机视觉不在本单；`discoverH5Routes()` 是正则解析（非 AST），因此接线断言与真实渲染断言成对使用。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 两个 `Detail` 实现各补「缺参终止态」，判定量 = 归一化后的 `id`；不新增页面、不改路由、不改取数语义 | Architect | 缺参**本就不该**发请求；缺口在「不取数之后渲染什么」 | 若审计要求改判定量（如改用路径参数或 from=stat）→ 回 Architect |
| **D2** weapp `pages-weapp/Detail.jsx` 与 H5 同批收敛（跨端对等） | Architect | 两份独立实现、缺陷同构；只修 H5 会产生未登记的 H5↔weapp 行为分叉（`docs/cases/h5-weapp-differences.md` 无「缺参」条目） | 若审计认为越界 → 回 Architect（需先把 weapp 面拆为独立 Issue 并在差异文档登记，H5 合同不变） |
| **D3** H5 在 effect 首行加前置 + `if (loading)` 之前早退，文案复用「乐器不存在」 | Architect | `id` 同步派生，首帧可判定；文案已存在于本文件 | 若审计要求新文案（如「缺少乐器参数」）→ 需同步 `ui.md` + i18n 字典 + R1 断言（回 Architect） |
| **D4** weapp 守卫放在 `fetchData`（`useCallback`）内部，同时覆盖 mount 与 `useDidShow` | Architect | 两条触发路径共用同一函数；改依赖数组会改变既有刷新语义 | 若审计要求在 `useDidShow` 内再加守卫 → 重复且无收益，回 Architect |
| **D5** 文案复用「乐器不存在」，不新增 i18n key、不改 `docs/spec/ui/ui.md` | Architect | 无新字符串语义、无新路由/控件；核心文档各项无冲突；`ui.md` 的路径形态口径归 #3390 | 若审计认定需在 ui.md 记录「缺参终止态」口径 → 回 Architect 扩 Files（本 Issue body 无 `## Core Update`） |
| **D6** 证据 7 行全部由 `scripts/verify-3395.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3395` | 缺行/改名 → plan-lint / P12 判红 |
| **D7** 本单**不改** `App-H5.jsx` / `app.config.ts` / `platform/navigation.js` | Architect | `/instrument` 接线正确；路径参数重定向归 #3390；weapp 路由已保留 query | 若审计要求顺手改路径参数 → 回 Architect（范围变更 + 与 #3390 冲突） |
| **D8** 重命令经 `heavy-run.sh` + Node 22 | Architect | `AGENTS.md` §6.1 host 锁只覆盖单条命令；Taro v4 只支持 Node 22 | 若审计要求跳过锁 → 不得（会与 pre-ready/gate 并发冲突） |
| **D9** H5 证据用 Vite `npm run build`，不跑 Taro `build:h5` | Architect | `App-H5.jsx` 只在 Vite 产出中；H5 源的 Taro 侧由 R4 覆盖，weapp 侧由 R7 覆盖 | 若审计要求 `build:h5` → 回 Architect 追加行（不改 Files 结论） |
| **D10** 语义权威 = `target_semantics`（缺参必须终止态 + 零请求） | Architect | 不涉及历史基线对比；`## Bug Reflection Matrix` 的 semantics authority 行声明 | 若审计要求按历史基线评 → 回 Architect（会让空 id 请求被当作既有行为放过） |
| **D11** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |
| **D12** 不改验收工具/规则（plan-lint / pre-ready-check / scripts/tests / verify-lib / contract-tokens / api-endpoint-check） | Architect | 本单只改产品代码 + 新增 runner/用例 | 任何工具改动 → REJECT（验收规则独立性） |

## Out of Scope

- **#3392 的三条路由**（`/return`、`/staff/receive`、`/return-settlement`）由 **#3392** 承接（合同冻结），本单不重复；**#3391**（`/receive`、`/content` 永久 spinner）、**#3394**（`/payment`、`/repair-quote` 永久 spinner）、**#3389**（`/staff/instrument` 缺参终止）、**#3390**（7 条路径参数路由）同样不重复。
- **不改后端**：不改 `backend/**`、不改 `GET /api/public/instruments/:id` / `/display-media` / `/pricing-v2` / `GET /api/users/me` / `GET /api/orders/by-instrument-sn` / `GET /api/admin/audit-logs` 契约、不改 DB/迁移。
- **不新增/不删除路由、不改 `App-H5.jsx`、不改 `app.config.ts`、不改 `platform/navigation.js`**（D7）。
- **不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`、不改 `docs/cases/h5-weapp-differences.md`**（D5 + D2：两端同行为，不产生新差异）。
- **不改展示结构与交互控件**：无新增/删除按钮、输入框、上传入口；`加入购物车`、`立即租赁`、购物车入口、订单状态操作等既有控件零改动。
- **weapp 真机视觉/手势**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 详情页 bundle 存在。
- **不改验收工具/规则**（D12）。
- **不新增依赖**：`package.json`、`package-lock.json` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/Detail.jsx`
- `frontend-mobile/src/pages-weapp/Detail.jsx`
- `frontend-mobile/scripts/page-smoke/detail-missing-param-3395.test.jsx`
- `scripts/verify-3395.sh`
- `docs/evidence/3395/plan.md`
- `docs/evidence/3395/evidence.json`
- `docs/evidence/3395/pre-ready-3395.json`
- `docs/evidence/3395/R1-detail-missing-param.txt`
- `docs/evidence/3395/R2-detail-with-param-regression.txt`
- `docs/evidence/3395/R3-weapp-detail-parity.txt`
- `docs/evidence/3395/R4-eslint.txt`
- `docs/evidence/3395/R5-h5-build.txt`
- `docs/evidence/3395/R6-smoke.txt`
- `docs/evidence/3395/R7-weapp-probe.txt`

### Workload

- Size: M
- Basis: 2 个产品源文件（各 3 处小 hunk：派生归一化 + effect 前置 + 渲染早退）+ 1 个新增 jsdom 用例文件（3 个 describe / 7 个 `it`，含 2 个修前形态负例组件）+ 1 个证据 runner；7 条证据行（3 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建+探针）；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖 / 无新增依赖 / 无新增页面或路由
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

