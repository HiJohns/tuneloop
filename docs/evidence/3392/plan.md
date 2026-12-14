## Accepted Plan (Rev 1)

Issue: #3392 — [Bug] H5 缺参直达：/return、/staff/receive、/return-settlement 无终止态（空 id 请求 / 空表单 / 空收据）
Checks-Index: v1

Tags: bug, frontend, scope:mobile

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,scope:mobile" --files "frontend-mobile/src/pages/ReturnConfirm.jsx,frontend-mobile/src/pages/StaffReceiveConfirm.jsx,frontend-mobile/src/pages/ReturnSettlement.jsx,frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx,scripts/verify-3392.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 **D11** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不修改任何控件**，只补「无数据可渲染」的终止分支；控件可达性由 R4 带参回归的 `render(` DOM 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：三页 effect 的 `if (!orderId)` 是**有意不取数**；本单把「不取数」的后果显式化为终止态，未新增 catch/吞错分支，既有 `catch` 与 `console.error` 不变）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：可达入口 = canonical 路由 `App-H5.jsx:287/304/329`，浏览器直接命中，无需上游数据前置，见「可达性」与 D1）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 API 契约、不改模型）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言与请求计数断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `587b6bd94`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 **Vite + `App-H5.jsx` 路由表**（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`（`import App from './App-H5.jsx'`）；`frontend-mobile/package.json` 的 `build` = `vite build` |
| 2 | 三条 canonical 路由**已注册**（路径参数形态另有 #3390 负责） | `frontend-mobile/src/App-H5.jsx:287`（`/return`）、`:304`（`/staff/receive`）、`:329`（`/return-settlement`）；路径形态 `:286` / `:303` / `:328` |
| 3 | `/return` 的取数 effect **无条件执行**，空 `order_id` 也发请求，随后仍渲染完整归还表单 | `frontend-mobile/src/pages/ReturnConfirm.jsx:28`（`orderId`）、`:34`（`loading=true`）、`:40`（effect）、`:45`（`apiFetch(\`${baseUrl}/orders/${orderId}\`)` 无条件）、`:61`（`setLoading(false)`）、`:63`（`fetchData()`）、`:64`（deps `[orderId, instrumentId]`）、`:148`（`if (loading)`） |
| 4 | `/staff/receive` 同构：`Promise.all` **两个请求都无条件**（订单 + 乐器），空 id 各发一次，随后仍渲染接收面板 | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx:17`（`orderId`）、`:18`（`instrumentId`）、`:23`（`loading=true`）、`:34`（effect）、`:37-40`（`Promise.all([/orders/${orderId}`, `/public/instruments/${instrumentId}`])`）、`:46`（`setLoading(false)`）、`:48`（`fetchData()`）、`:49`（deps） |
| 5 | `/return-settlement` 缺参**不发请求**，但把空对象当结算结果渲染空收据（`feeItems` 为空 → 「暂无差额」/`¥0.00`），用户无法区分「结算为 0」与「参数缺失」 | `frontend-mobile/src/pages/ReturnSettlement.jsx:12`（`orderId` state 初值 `''`）、`:13`（`loading=true`）、`:37-43`（effect：`:41 if (id) fetchSettlement(id)` / `:42 else setLoading(false)`）、`:67`（`if (loading)`）、`:103-107`（`feeItems` 空 → 「暂无差额」） |
| 6 | 三页的「缺参」入口是**真实可达**的：canonical 路由由 React Router 直接匹配，手输/外链/分享丢参即命中 | 事实 #2 的路由注册；`docs/ops/prerelease-acceptance.md` 无关；#3391 同样以「手输/外链截断」为可达性依据 |
| 7 | 项目内**已有可复用的终止文案** 「订单不存在」，且已进 i18n 字典（无需新 key） | `frontend-mobile/src/pages/ReceiveConfirm.jsx:79`（`t("订单不存在")`）、`OrderDetail.jsx:382`、`Renewal.jsx:95`、`pages-weapp/order-detail/OrderDetail.jsx:338`；`frontend-mobile/src/i18n/locales/zh-CN.json:203`（`"订单不存在": "订单不存在"`）；`src/i18n/index.js:17` 缺失回退原串 |
| 8 | 三页**没有任何既有渲染用例** → 无既有断言需要翻转；唯一渲染 `ReturnConfirm` 的既有用例走**带参主链路**（不受本单早退影响） | `grep -rln "ReturnConfirm\|StaffReceiveConfirm\|ReturnSettlement" frontend-mobile/scripts/page-smoke/` → 仅 `payment-return-notice-3084.test.jsx:126-129`（`/return?order_id=order-1&instrument=inst-1`） |
| 9 | 冒烟基建：`setup.js` 自动装 fetch 桩（默认 STAFF 身份 + token）；`installFetchMock()` 返回 `vi.fn`，可按 URL 断言请求；`fixtures.order` 带 `instrument_id: 'inst-1'` | `frontend-mobile/scripts/page-smoke/setup.js:8/49`、`mock-platform.js:16-57`、`fixtures.js`（`order.instrument_id`、`instrument.sn='SN-SMOKE-1'`） |
| 10 | 路由发现助手 `discoverH5Routes()` 解析真实 `App-H5.jsx`，可用于 canonical 接线断言 | `frontend-mobile/scripts/page-smoke/routes.js:164-168` |
| 11 | 测试档位：`vitest` include `scripts/page-smoke/**/*.test.jsx`；ESLint `no-undef: error` 且 `**/*.test.jsx` 在 ignores 内 | `frontend-mobile/vitest.config.js`（include / setupFiles）、`frontend-mobile/eslint.config.mjs:70` |
| 12 | 构建必须 Node 22（Taro v4 不兼容 Node 24）；H5 证据用 Vite `npm run build`，weapp 证据用 `npm run build:weapp` + wxml 探针 | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3227.sh:76-81`（`NODE22_BIN` 先例）、`:142-182`（weapp 探针先例） |
| 13 | 三页都是**跨端共享 jsx**：weapp 薄壳直接 import 同一组件，页面已注册 | `frontend-mobile/src/pages-weapp/return-confirm/index.tsx:2`、`pages-weapp/staff-receive-confirm/index.tsx:2`、`pages-weapp/return-settlement/index.tsx:2`；`app.config.ts:24`、`:29`、`:37` |
| 14 | 本单涉及的读接口**全部已注册**，本单**不改请求参数**、不改后端 | `bash scripts/api-endpoint-check.sh --extract`：`GET /api/orders/:id`、`GET /api/public/instruments/:id`、`GET /api/user/settlements/:id/calculate`、`GET /api/orders/:id/outbound-photos`、`GET /api/instrument-photo-specs/:id`、`PUT /api/warehouse/orders/:id/return-inspect` |
| 15 | Issue 正文行号与 `origin/develop` **一致**（`ReturnConfirm.jsx:63/61`、`StaffReceiveConfirm.jsx:48/46`、`ReturnSettlement.jsx:42`） | 事实 #3/#4/#5 的行号 |
| 16 | `/return` 与 `/staff/receive` 已有「instrument 缺参 → 从订单推导」的**同文件先例**（`ReturnConfirm`）与缺口（`StaffReceiveConfirm` 仍无条件请求） | `ReturnConfirm.jsx:49-56`（`instrumentId || orderResult.data.instrument_id`）；`StaffReceiveConfirm.jsx:37-40`（无推导、空 id 也请求） |
| 17 | 路径参数形态（`/return/:orderId` 等）与 canonical 形态**互不阻塞**：本单的终止态同时是路径形态在 #3390 落地前的 fail-closed 兜底 | `git grep -n PathParamRedirect origin/develop -- frontend-mobile/src` → 0 命中（#3389 foundation 未落地）；`docs/evidence/3390/plan.md` 事实 #16 |
| 18 | 同族扫描（Issue 要求）结论：`/receive`、`/content` 属 #3391（永久 spinner）；`/staff/instrument/:id` 属 #3389；7 条路径参数路由属 #3390；**剩余同类面**已立 Follow-up：#3394（`/payment`、`/repair-quote` 永久 spinner）、#3395（`/instrument` 空 id 请求 3 个） | `grep -rn "searchParams.get(" frontend-mobile/src/pages/*.jsx`；逐页核对结果见「同族扫描」表 |

## 同族扫描（Issue 正文「同族再扫描」的交付）

| 路由 | 组件 | 缺参形态 | 归属 |
|------|------|----------|------|
| `/return` | `ReturnConfirm` | 空 id 请求 + 渲染空表单 | **本单（#3392）** |
| `/staff/receive` | `StaffReceiveConfirm` | 空 id 请求（订单 + 乐器）+ 渲染接收面板 | **本单（#3392）** |
| `/return-settlement` | `ReturnSettlement` | 渲染空收据（金额全 0） | **本单（#3392）** |
| `/receive`、`/content` | `ReceiveConfirm`、`ContentPage` | 永久 spinner（无终止态） | #3391（已 accepted，合同冻结） |
| `/staff/instrument/:id`（含 canonical `/staff/instrument`） | `StaffInstrumentDetail` | 缺参终止态 | #3389 |
| 其余 7 条路径参数路由 | 见 #3390 | 路径参数被丢弃 | #3390 |
| `/payment`、`/repair-quote` | `Payment`、`RepairQuote` | **永久 spinner**（effect 无参直接 return，`loading` 恒 true） | **#3394**（本单分析期创建） |
| `/instrument` | `Detail` | **空 id 请求 3 个**（`/public/instruments/`、`/display-media`、`/pricing-v2`；staff 另加 audit-logs）后渲染「乐器不存在」 | **#3395**（本单分析期创建） |
| `/order/:id`、`/renewal/:orderId` | `OrderDetail`、`Renewal` | 仅有路径形态（无 canonical `/order`、`/renewal`），缺参不可达 | 非同类（#3390 落地后复核） |
| `/checkout`、`/my-leases`、`/invoice`、`/messages` 等 | — | 参数可选/有既有终止态（`MessageDetail`「消息不存在」、`InstrumentLossDetail` `notFound`、`RepairRequestDetail`「请选择维修工单」、`RepairWorkflow` 缺参终止） | 无需变更 |
| `/invoice-confirm` | `InvoiceConfirm` | 有终止文案「请从发票列表选择订单」（请求为合法列表接口，非空 id） | 无需变更 |

- 未覆盖的同类面已按「deferral must land」当日立项（#3394 / #3395），并在本单 Out of Scope 显式排除（D10）。

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 浏览器直接打开 `/return`（手输/外链/分享链接被截断） | 无 `order_id` | 请求订单接口（路径尾部为空）+ 渲染完整归还表单（物流输入 + 提交按钮），订单上下文为空 | 终止态「订单不存在」，**0 个业务请求**，不渲染表单 |
| `/return?order_id=` / `?order_id=null` / `?order_id=undefined` | 归一化后为空串 | 同上；`null`/`undefined` 字面量会被当作真值 → 请求 `/orders/null` → 渲染空表单 | 同上终止态 |
| 浏览器直接打开 `/staff/receive` | 无 `order_id` | 两个空 id 请求 + 渲染接收面板 | 终止态「订单不存在」，**0 个业务请求** |
| `/staff/receive?order_id=order-1`（缺 `instrument`） | `instrument` 为空 | 空 id 请求 `/public/instruments/` + 面板无乐器上下文（提交时 `instrument_sn` 为 undefined） | 从订单 `instrument_id` 推导（同 `ReturnConfirm`），不再发空 id 请求 |
| 浏览器直接打开 `/return-settlement` | 无 `order_id` | 不发请求，渲染「归还申请已提交」+ 空收据（`暂无差额` / `¥0.00`） | 终止态「订单不存在」，**0 个业务请求**，不渲染收据 |
| 路径形态 `/return/:orderId`、`/staff/receiving/:orderId`、`/return-settlement/:orderId`（无 query） | 组件读不到 query | 现状同「无参」 | 终止态（fail-closed；真值由 #3390 重定向补齐） |

- 上游前置条件：**无**。三条 canonical 路由由 React Router 直接匹配（事实 #2），不依赖登录态以外的数据，也不需要后端配合 → 不存在「新逻辑不可达」风险。

## 变更设计（实现前锁定）

### D1 方向：三页各补一条「缺参终止态」，不新增页面、不改路由、不改后端

- 判定量统一为 `order_id`（归一化 `'null'` / `'undefined'` → `''`，与 `ReceiveConfirm.jsx:29-30` 同口径）。
- 缺参时：**不发任何业务请求**、**不渲染可交互表单/接收面板/收据明细**、渲染居中一行终止文案。
- 有参主链路行为不变（R4 覆盖）。

### D2 `/return`（`ReturnConfirm.jsx`）实现

```jsx
const orderIdRaw = searchParams.get('order_id') || ''
const orderId = (orderIdRaw === 'null' || orderIdRaw === 'undefined') ? '' : orderIdRaw
const instrumentIdRaw = searchParams.get('instrument') || ''
const instrumentId = (instrumentIdRaw === 'null' || instrumentIdRaw === 'undefined') ? '' : instrumentIdRaw
```

- effect 内首行加前置（保证**零请求**，渲染早退拦不住 effect）：

```jsx
const fetchData = async () => {
  if (!orderId) { setLoading(false); return }
  ...
}
```

- `if (loading)` 之前加早退（`orderId` 同步派生，首帧即可判定，无 spinner 闪烁）：

```jsx
// #3392：缺参直达（手输/外链/截断分享）不渲染可交互但无上下文的归还表单。
if (!orderId) {
  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
      <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
    </View>
  )
}
```

- 文案复用 `t("订单不存在")`（事实 #7）；`instrumentId` 的既有「URL 优先、否则从订单推导」逻辑（`:49-56`）**不改**。
- 影响面：缺参入口（含 `null`/`undefined` 字面量、路径形态）→ 终止态；有 `order_id` 主链路零行为变化。

### D3 `/staff/receive`（`StaffReceiveConfirm.jsx`）实现

- 同样归一化 `order_id` / `instrument`；effect 内首行 `if (!orderId) { setLoading(false); return }`。
- **同文件空 id 请求收口**：把 `Promise.all` 两个无条件请求改为「先订单、再用 `instrumentId || order.instrument_id` 推导乐器」，与 `ReturnConfirm.jsx:49-56` 同一口径（消除 `/public/instruments/` 空 id 请求，并使缺 `instrument` 的直达链接可用）：

```jsx
const orderResp = await apiFetch(`${baseUrl}/orders/${orderId}`)
const orderResult = await orderResp.json()
if (orderResult.code === 20000) {
  setOrder(orderResult.data)
  const instId = instrumentId || orderResult.data.instrument_id
  if (instId) {
    const instResp = await apiFetch(`${baseUrl}/public/instruments/${instId}`)
    const instResult = await instResp.json()
    if (instResult.code === 20000) setInstrument(instResult.data)
  }
}
```

- `if (loading)` 之前加早退（同上视觉与文案）；`outbound-photos`（已有 `if (!orderId) return`）与 `instrument-photo-specs`（依赖 `instrument?.category_id`）两个 effect **零改动**、缺参时天然零请求。
- 提交逻辑（`PUT /api/warehouse/orders/:id/return-inspect`）**零改动**。

### D4 `/return-settlement`（`ReturnSettlement.jsx`）实现

- `orderId` 由 state 改为**同步派生**（现 state 初值 `''`，若直接 `if (!orderId)` 早退会让有参首帧误判为缺参并闪烁终止态）：

```jsx
const orderIdRaw = searchParams.get('order_id') || ''
const orderId = (orderIdRaw === 'null' || orderIdRaw === 'undefined') ? '' : orderIdRaw
```

- effect 改为 `if (orderId) fetchSettlement(orderId) else setLoading(false)`，deps `[orderId]`；删除 `setOrderId`。
- `if (loading)` 之前加早退，渲染居中「订单不存在」（该文件无 i18n import，保持文件内既有裸中文风格）：

```jsx
if (!orderId) {
  return (
    <View className="min-h-screen flex items-center justify-center" style={{ backgroundColor: '#FDFBF7' }}>
      <Text className="text-zinc-400 font-medium">订单不存在</Text>
    </View>
  )
}
```

- 收据主体（感谢语、费用更新、返回按钮）在有参主链路零改动；返回按钮用的是同一 `orderId`（`:146/149`），派生后语义不变。

### D5 文案：复用「订单不存在」，不新增 i18n key、不改 `docs/spec/ui/ui.md`

- 该串已是项目用户面文案（事实 #7，且 `zh-CN.json:203` 已收录）；本单不引入新设计口径、不新增路由/控件 → 不触发核心文档变更（`AGENTS.md ## Core Documents` 各项与本改动无冲突；weapp 与 H5 行为一致，不产生新的跨端可接受差异）。
- `ui.md` 目前用路径形态描述这三页（§2.16 `/return/:orderId`、§2.18 `/return-settlement/:orderId`）；canonical query 形态与路径兼容层属 **#3390** 的唯一面，本单不与其争同一文档口径。

### D6 weapp 仅做构建 + 产物探针，不做真机

- 三页均为共享 jsx，本单只改渲染分支与取数前置，无平台 API 差异；真机视觉属 Out of Scope（记录为 RISK 而非 PASS）。

### D7 本单**不改** `App-H5.jsx`

- 三条 canonical 路由已正确接线（事实 #2）；路径参数重定向是 #3390 的唯一 owner（避免同文件冲突）。本单终止态在 #3390 落地前提供 fail-closed 兜底。

### D8 证据形态（9 行，全部由 `scripts/verify-3392.sh` 生成）

- R1/R2/R3 = 三页缺参终止态 jsdom `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`），每行含**同文件内联复刻修前形态**的负例（可证伪）。
- R4 = 带参主链路回归（三页 + `discoverH5Routes()` 接线）。
- R5 = `/staff/receive` 缺 `instrument` 的推导收口（无空 id 请求 + 乐器上下文渲染）。
- R6 = 三个改动源文件 ESLint；R7 = H5 生产构建（Vite）；R8 = 全量 `npm run smoke`；R9 = weapp 构建 + wxml 原生标签探针 + 三页 bundle 存在。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3392`（#3046）。
- 用例实现约定：每个入口渲染前先 `cleanup()` + `global.fetch.mockClear()`（fetch 桩由 `setup.js` 安装，`installFetchMock()` 返回 `vi.fn`）；断言在 `waitFor` 稳定后读取 `screen.*` 与 `global.fetch.mock.calls`；请求判定一律用 **URL 尾部精确匹配**（`endsWith('/orders/')`、`endsWith('/public/instruments/')`），避免 `/public/instruments/inst-1` 被误判为空 id；负例组件在同文件内联定义（不 import 修复后组件），token 在断言全部通过后 `process.stdout.write` 输出。

### D9 H5 证据用 Vite `npm run build`，不跑 Taro `build:h5`

- `App-H5.jsx` 只在 Vite 产物中（`main.jsx:3`）；共享 jsx 的 Taro 侧由 R9 `build:weapp` 覆盖。

### D10 同族剩余面按类拆分并当日立项（deferral must land）

- `#3394`（`/payment`、`/repair-quote` 永久 spinner，属 #3391 类）与 `#3395`（`/instrument` 空 id 请求，属本单类）已在分析期创建（`status:todo` + `bug`），正文含文件:行、可达性、验收建议与 Out of Scope。
- 本单合同只覆盖 Issue 明列的 3 条路由；不静默扩张（5 页 × 9 行会超出单 Issue 面，且 spinner 类与空请求类判据不同）。

### D11 `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`

- 两个标签只标注领域/范围，不派生检查模块 → 登记，不静默忽略。

### D12 语义权威 = `target_semantics`

- 目标口径：缺参必须渲染终止态且**零业务请求**；不引用历史基线（现状即缺陷面）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | H5 直接打开 `/return`、`/staff/receive`、`/return-settlement`（无 `order_id`）时：前两页以空 id 发业务请求并渲染可交互但无上下文的归还表单/接收面板；第三页渲染金额全 `0.00` 的空收据，用户无法区分「结算为 0」与「参数缺失」 |
| trigger | 浏览器命中 `App-H5.jsx:287` / `:304` / `:329`；组件从 query 取参得空串 → `ReturnConfirm.jsx:45` 与 `StaffReceiveConfirm.jsx:37-40` 仍无条件取数；`ReturnSettlement.jsx:42` 以 `else setLoading(false)` 把空对象当结算结果 |
| root cause | 三页把「参数缺失」排除在渲染判定之外：前两页 effect 不设前置（空 id 也请求）且缺参后仍渲染完整界面；第三页有「不取数就停 loading」的分支但没有「缺参 → 终止态」的语义。终止态只覆盖「取数失败/对象为 null」，未覆盖「参数缺失」 |
| test blind spot | `scripts/page-smoke/` 对三页**零渲染用例**；应用内所有入口都带参数（`Detail.jsx:516/582`、`OrderDetail.jsx:1134/1194`、`MyLeases.jsx:288`、`StaffReceiveConfirm.jsx:111`、`ReturnConfirm.jsx:101/103`），常规点击不触发；构建通过 + Console 无报错 → 空请求/空表单/空收据不进任何断言 |
| same-class paths | 同族扫描 12 条（见「同族扫描」）：本单 3 条；`/receive`、`/content` → #3391；`/staff/instrument/:id` → #3389；7 条路径参数路由 → #3390；`/payment`、`/repair-quote` → #3394；`/instrument` → #3395 |
| fix layer | 仅三个共享页面组件的**取数前置 + 渲染分支**（`StaffReceiveConfirm` 另含「乐器从订单推导」的同文件口径统一）；路由层、后端、DB 全部零改动 |
| red-green | 红：同文件内联复刻修前形态（`NaiveReturnConfirm` 无条件请求 + 渲染表单；`NaiveStaffReceiveConfirm` 同构；`NaiveReturnSettlement` 直接渲染收据）→ 空 id 请求命中/金额 `¥0.00` 出现/终止文案缺失（`R1_NAIVE_PANEL_RED=1` 等）；修后同入口零业务请求、出现「订单不存在」、不渲染表单/收据（`R1_ZERO_BUSINESS_REQUESTS=1` 等） |
| rejection basis | 只删请求但保留空表单、或只加文案但 effect 仍发空 id 请求 → 判红（`R1_NO_SUBMIT_CONTROL` / `R1_ZERO_BUSINESS_REQUESTS` 变 0） |
| prevention | 三页各新增 jsdom 渲染回归（缺参 + `null` 字面量 + 零请求 + 带参回归），并断言 canonical 路由仍指向组件本体；负例组件保证「无终止分支 / 无条件取数」判据恒可证伪 |
| blast radius | 空参语义只在三页各一处改变（空请求/空表单/空收据 → 终止文案）；有参主链路（归还提交、接收提交、结算收据、返回按钮）零改动；weapp 两端同享同一修复（同一 jsx） |
| semantics authority | 本单为 `target_semantics`（目标口径 = 缺参必须终止态且零请求）；不引用历史基线口径 |
| observability | 前端无既有埋点通道，本单不新增日志/埋点；判定靠渲染断言与请求计数，不靠运行时观测 → 记录为已知边界 |
| rollback | 三个单文件小 hunk（取数前置 + 渲染早退 + 一处取数结构统一），无 schema/接口依赖 → revert 即回原行为 |
| follow-ups | #3394（`/payment`、`/repair-quote` 永久 spinner）；#3395（`/instrument` 空 id 请求）；#3390（路径参数形态，落地后本单终止态成为 fail-closed 兜底） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `/return` 缺参（无 `order_id`、`?order_id=`、`?order_id=null`）不再空转也不再渲染表单：业务请求 0 次、出现「订单不存在」、无提交控件；修前形态负例仍发空 id 请求并渲染表单 | `frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx` | `bash scripts/verify-3392.sh r1`（内部 `vitest run -t '^R1 '` 单文件 + `@testing-library/react` `render(` jsdom 渲染，`MemoryRouter` 三入口 + 负例组件） | 修后工作树；fetch 桩由 `setup.js` 安装；STAFF token | H5（jsdom 渲染同一共享 jsx） | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3392/R1-return-missing-param.txt` |
| R2 `/staff/receive` 缺参（无 `order_id`、`?order_id=`、`?order_id=null`）业务请求 0 次、出现「订单不存在」、无接收面板；修前形态负例仍发两个空 id 请求并渲染面板 | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx` | `bash scripts/verify-3392.sh r2`（内部 `vitest run -t '^R2 '` + `render(` jsdom 渲染，三入口 + 负例组件） | 修后工作树；STAFF token | H5（jsdom） | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_BUSINESS_REQUESTS=1`、`R2_NULL_LITERAL_TERMINAL=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3392/R2-staff-receive-missing-param.txt` |
| R3 `/return-settlement` 缺参（无 `order_id`、`?order_id=`、`?order_id=null`）业务请求 0 次、出现「订单不存在」、不渲染收据（无「归还申请已提交」/「暂无差额」/`¥0.00`）；修前形态负例仍渲染空收据 | `frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx` | `bash scripts/verify-3392.sh r3`（内部 `vitest run -t '^R3 '` + `render(` jsdom 渲染，三入口 + 负例组件） | 修后工作树；STAFF token | H5（jsdom） | `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_ZERO_SETTLEMENT_REQUESTS=1`、`R3_NULL_LITERAL_TERMINAL=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0` | `docs/evidence/3392/R3-return-settlement-missing-param.txt` |
| R4 带参主链路零回归 + canonical 接线不变：`/return?order_id=order-1&instrument=inst-1` 渲染归还页（「归还乐器」+「物流信息」）；`/staff/receive?order_id=order-1&instrument=inst-1` 渲染接收页（「接收确认」+「定损评估」）；`/return-settlement?order_id=order-1` 渲染收据（「归还申请已提交」+「暂无差额」）；`discoverH5Routes()` 三条 canonical 路由仍指向本组件 | `frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx` | `bash scripts/verify-3392.sh r4`（内部 `vitest run -t '^R4 '` + `render(` jsdom 渲染 + `discoverH5Routes()` 接线断言） | 修后工作树；fetch 桩返回 `fixtures.order` / `fixtures.instrument` | H5（jsdom） | `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_CANONICAL_ROUTES_WIRED=3`、`R4_VITEST_EXIT=0` | `docs/evidence/3392/R4-with-param-regression.txt` |
| R5 `/staff/receive` 缺 `instrument`（带合法 `order_id`）不再发空 id 乐器请求，改为从订单 `instrument_id` 推导并渲染乐器上下文 | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx` | `bash scripts/verify-3392.sh r5`（内部 `vitest run -t '^R5 '` + `render(` jsdom 渲染，单入口 `/staff/receive?order_id=order-1`） | 修后工作树；`fixtures.order.instrument_id='inst-1'` | H5（jsdom） | `R5_NO_EMPTY_INSTRUMENT_REQUEST=1`、`R5_DERIVED_INSTRUMENT_REQUEST=1`、`R5_INSTRUMENT_CONTEXT=1`、`R5_VITEST_EXIT=0` | `docs/evidence/3392/R5-staff-receive-instrument-fallback.txt` |
| R6 三个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3392.sh` | `bash scripts/verify-3392.sh r6`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R6_ESLINT_EXIT=0`、`R6_ESLINT_NO_UNDEF=0`、`R6_ESLINT_FILES=3` | `docs/evidence/3392/R6-eslint.txt` |
| R7 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3392.sh` | `bash scripts/verify-3392.sh r7`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R7_H5_BUILD_EXIT=0` | `docs/evidence/3392/R7-h5-build.txt` |
| R8 冒烟全量回归通过（含本单新增用例） | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx`、`scripts/verify-3392.sh` | `bash scripts/verify-3392.sh r8`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R8_SMOKE_EXIT=0`、`R8_SMOKE_PASSED_FILES_POSITIVE=1`、`R8_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3392/R8-smoke.txt` |
| R9 weapp 构建通过、产物无原生 HTML 交互标签、三页 bundle 存在（共享 jsx 的 Taro 编译不回退） | `scripts/verify-3392.sh` | `bash scripts/verify-3392.sh r9`（`npm run build:weapp` + wxml 探针，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R9_WEAPP_BUILD_EXIT=0`、`R9_WEAPP_NATIVE_TAGS=0`、`R9_WEAPP_PAGE_BUNDLE=3` | `docs/evidence/3392/R9-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩（`setup.js`）：`/orders/*` → `fixtures.order`、`/public/instruments/*` → `fixtures.instrument`；`localStorage.token=makeToken()`（STAFF）；三入口 `['/return', '/return?order_id=', '/return?order_id=null']`；负例 `NaiveReturnConfirm`（内联复刻 `:45` 无条件取数 + 渲染表单） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/return" element={<ReturnConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3392/R1-return-missing-param.txt` | 见 Assertions R1 | 恢复修前形态（无 `!orderId` 早退/无 effect 前置）→ `R1_TERMINAL_TEXT=0`、`R1_ZERO_BUSINESS_REQUESTS=0`、`R1_NO_SUBMIT_CONTROL=0`；负例不再发空请求或不再渲染表单 → `R1_NAIVE_PANEL_RED=0` |
| R2 | 同上 fetch 桩；三入口 `['/staff/receive', '/staff/receive?order_id=', '/staff/receive?order_id=null']`；负例 `NaiveStaffReceiveConfirm`（内联复刻 `:37-40` 两个无条件请求 + 渲染面板） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/staff/receive" element={<StaffReceiveConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3392/R2-staff-receive-missing-param.txt` | 见 Assertions R2 | 恢复修前形态 → `R2_TERMINAL_TEXT=0`、`R2_ZERO_BUSINESS_REQUESTS=0`、`R2_NO_RECEIVE_CONTROL=0`；负例请求数为 0 → `R2_NAIVE_PANEL_RED=0` |
| R3 | 同上 fetch 桩（`/user/settlements/*` 走 mock 兜底 `{list: []}`）；三入口 `['/return-settlement', '/return-settlement?order_id=', '/return-settlement?order_id=null']`；负例 `NaiveReturnSettlement`（内联复刻 `:42` 后直接渲染收据） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/return-settlement" element={<ReturnSettlement />} /></Routes></MemoryRouter>)` | `docs/evidence/3392/R3-return-settlement-missing-param.txt` | 见 Assertions R3 | 恢复修前形态（直接渲染空收据）→ `R3_TERMINAL_TEXT=0`、`R3_NO_RECEIPT=0`；负例不渲染「归还申请已提交」→ `R3_NAIVE_RECEIPT_RED=0`；保留 `else setLoading(false)` 但无终止分支 → `R3_NO_SPINNER=0` |
| R4 | fetch 桩：`/orders/order-1` → `fixtures.order`、`/public/instruments/inst-1` → `fixtures.instrument`、`/user/settlements/order-1/calculate` → mock 兜底 `{list: []}`；路由表由 `discoverH5Routes()` 解析真实 `App-H5.jsx` | 三条 `render(<MemoryRouter initialEntries={[...]}>…)` + `discoverH5Routes()` | `docs/evidence/3392/R4-with-param-regression.txt` | 见 Assertions R4 | 早退条件写成 `if (loading)` 或放到 `if (loading)` 之后 → 带参链路被误判为缺参（`R4_RETURN_WITH_PARAM=0` 等）；删除/改指 canonical 路由 → `R4_CANONICAL_ROUTES_WIRED` 变 `0/1/2` |
| R5 | fetch 桩：`/orders/order-1` → `fixtures.order`（`instrument_id='inst-1'`）、`/public/instruments/inst-1` → `fixtures.instrument`；入口 `/staff/receive?order_id=order-1`（无 `instrument`） | `render(<MemoryRouter initialEntries={['/staff/receive?order_id=order-1']}><Routes><Route path="/staff/receive" element={<StaffReceiveConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3392/R5-staff-receive-instrument-fallback.txt` | 见 Assertions R5 | 保留 `Promise.all` 无条件请求 → 出现尾部为空的 `/public/instruments/`（`R5_NO_EMPTY_INSTRUMENT_REQUEST=0`）；不推导 → 不请求 `inst-1` 且无乐器上下文（`R5_DERIVED_INSTRUMENT_REQUEST=0` / `R5_INSTRUMENT_CONTEXT=0`） |
| R6 | 修后 fix commit 工作树 + Node 22；`pages/ReturnConfirm.jsx`、`pages/StaffReceiveConfirm.jsx`、`pages/ReturnSettlement.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3392/R6-eslint.txt` | 见 Assertions R6 | 漏 import（如新增 `Text` 未引入）→ `R6_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `R6_ESLINT_FILES` 变 `1` |
| R7 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3392/R7-h5-build.txt` | 见 Assertions R7 | 构建失败 → `R7_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） |
| R8 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含本单新增用例与既有 `payment-return-notice-3084.test.jsx`） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3392/R8-smoke.txt` | 见 Assertions R8 | 既有用例回归（如 `ReturnConfirm` 带参渲染被早退拦截）→ `R8_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R8_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R8_SMOKE_FAILED_TOKENS` 非 `0` |
| R9 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + 三页 bundle 存在 | `docs/evidence/3392/R9-weapp-probe.txt` | 见 Assertions R9 | weapp 可达路径引入原生 `div/img/button` → `R9_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建（`dist-weapp/pages-weapp/{return-confirm,staff-receive-confirm,return-settlement}/index.js` 缺失）→ `R9_WEAPP_PAGE_BUNDLE` 非 `3` |

### Assertions

- **R1**：`R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的 DOM 文本 + 真实请求 URL**，不是源码变量名。三入口 `waitFor` 稳定后：`screen.queryByText('加载中...')` 为 `null`、`screen.getByText('订单不存在')` 命中；`global.fetch.mock.calls` 中**没有**以 `/orders/` 或 `/public/instruments/` 结尾的 URL（业务请求 0）；`screen.queryByText('物流信息')` 与 `screen.queryByText('提交归还')` 均为 `null`（不渲染可交互表单）。
  - `R1_NULL_LITERAL_TERMINAL`：`?order_id=null`（归一化分支）同样落到终止态，证明归一化与终止态协作正确（未归一化时会请求尾部为 `/null` 的订单路径并渲染表单）。
  - 可假性：同文件内联 `NaiveReturnConfirm`（复刻修前 `:45` 无条件取数 + 渲染「归还乐器/物流信息/提交归还」）在 `/return` 下必须命中尾部为 `/orders/` 的请求、渲染「物流信息」且**没有**「订单不存在」→ `R1_NAIVE_PANEL_RED=1` 证明判据不是恒真。
- **R2**：`R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_BUSINESS_REQUESTS=1`、`R2_NULL_LITERAL_TERMINAL=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0`。
  - 三入口：出现「订单不存在」、无「加载中...」；无尾部为 `/orders/` 或 `/public/instruments/` 的 URL；`screen.queryByText('接收确认')`、`screen.queryByText('定损评估')`、`screen.queryByText('请先拍照存档')` 均为 `null`。
  - 可假性：`NaiveStaffReceiveConfirm` 复刻修前两个无条件请求 → 至少 1 个尾部为 `/orders/`、1 个尾部为 `/public/instruments/` 的请求，且渲染「接收确认」+「定损评估」、无「订单不存在」。
- **R3**：`R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_ZERO_SETTLEMENT_REQUESTS=1`、`R3_NULL_LITERAL_TERMINAL=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0`。
  - 三入口：出现「订单不存在」、无「加载中...」；`global.fetch.mock.calls` 中**没有**包含 `/user/settlements/` 或 `/orders/` 的 URL；`screen.queryByText('归还申请已提交')`、`screen.queryByText('暂无差额')`、`screen.queryByText('实际租金')` 均为 `null`（空收据不再冒充结算结果）。
  - 可假性：`NaiveReturnSettlement` 复刻修前分支（不取数 + 直接渲染收据）→ 渲染「归还申请已提交」与「暂无差额」、无「订单不存在」。
- **R4**：`R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_CANONICAL_ROUTES_WIRED=3`、`R4_VITEST_EXIT=0`。
  - `/return?order_id=order-1&instrument=inst-1`：出现「归还乐器」与「物流信息」，请求命中 `/orders/order-1` 与 `/public/instruments/inst-1`。
  - `/staff/receive?order_id=order-1&instrument=inst-1`：出现「接收确认」与「定损评估」，请求命中 `/orders/order-1` 与 `/public/instruments/inst-1`。
  - `/return-settlement?order_id=order-1`：出现「归还申请已提交」与「暂无差额」，请求命中 `/user/settlements/order-1/calculate` 与 `/orders/order-1`。
  - `R4_CANONICAL_ROUTES_WIRED`：`discoverH5Routes()` 中 `path === '/return'` → `ReturnConfirm`、`'/staff/receive'` → `StaffReceiveConfirm`、`'/return-settlement'` → `ReturnSettlement`（命中 3 条记 `3`）。
- **R5**：`R5_NO_EMPTY_INSTRUMENT_REQUEST=1`、`R5_DERIVED_INSTRUMENT_REQUEST=1`、`R5_INSTRUMENT_CONTEXT=1`、`R5_VITEST_EXIT=0`。
  - `/staff/receive?order_id=order-1`：`global.fetch.mock.calls` 中无尾部为 `/public/instruments/` 的 URL；恰好 1 条尾部为 `/public/instruments/inst-1`；渲染 `InstrumentInfo` 的 `SN-SMOKE-1`（`fixtures.instrument.sn`）证明乐器上下文已推导。
- **R6**：`R6_ESLINT_EXIT=0`、`R6_ESLINT_NO_UNDEF=0`、`R6_ESLINT_FILES=3`。
- **R7**：`R7_H5_BUILD_EXIT=0`。
- **R8**：`R8_SMOKE_EXIT=0`、`R8_SMOKE_PASSED_FILES_POSITIVE=1`、`R8_SMOKE_FAILED_TOKENS=0`。
- **R9**：`R9_WEAPP_BUILD_EXIT=0`、`R9_WEAPP_NATIVE_TAGS=0`、`R9_WEAPP_PAGE_BUNDLE=3`。
- **provenance**：9 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3392` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3392/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3392/R1-return-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R2-staff-receive-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R3-return-settlement-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R4-with-param-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R5-staff-receive-instrument-fallback.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R6-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R7-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R8-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3392/R9-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3392.sh r1` | `docs/evidence/3392/R1-return-missing-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R1 '` + `@testing-library/react` `render(` DOM 断言 `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NO_SUBMIT_CONTROL=1`、`R1_NAIVE_PANEL_RED=1`、`R1_VITEST_EXIT=0` | 恢复修前无终止分支 → `R1_TERMINAL_TEXT` 变 `0`；effect 无条件取数 → `R1_ZERO_BUSINESS_REQUESTS` 变 `0`；负例不再渲染表单 → `R1_NAIVE_PANEL_RED` 变 `0` | dev |
| R2 | `bash scripts/verify-3392.sh r2` | `docs/evidence/3392/R2-staff-receive-missing-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R2 '` + `render(` DOM 断言 `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_BUSINESS_REQUESTS=1`、`R2_NULL_LITERAL_TERMINAL=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_BUSINESS_REQUESTS=1`、`R2_NULL_LITERAL_TERMINAL=1`、`R2_NO_RECEIVE_CONTROL=1`、`R2_NAIVE_PANEL_RED=1`、`R2_VITEST_EXIT=0` | 恢复修前形态 → `R2_TERMINAL_TEXT` 变 `0`；保留无条件两个请求 → `R2_ZERO_BUSINESS_REQUESTS` 变 `0`；负例请求数为 0 → `R2_NAIVE_PANEL_RED` 变 `0` | dev |
| R3 | `bash scripts/verify-3392.sh r3` | `docs/evidence/3392/R3-return-settlement-missing-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R3 '` + `render(` DOM 断言 `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_ZERO_SETTLEMENT_REQUESTS=1`、`R3_NULL_LITERAL_TERMINAL=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_TERMINAL_TEXT=1`、`R3_NO_SPINNER=1`、`R3_ZERO_SETTLEMENT_REQUESTS=1`、`R3_NULL_LITERAL_TERMINAL=1`、`R3_NO_RECEIPT=1`、`R3_NAIVE_RECEIPT_RED=1`、`R3_VITEST_EXIT=0` | 恢复修前直接渲染空收据 → `R3_NO_RECEIPT` 变 `0`；保留 `else setLoading(false)` 但无终止分支 → `R3_NO_SPINNER` 变 `0`；负例不渲染收据 → `R3_NAIVE_RECEIPT_RED` 变 `0` | dev |
| R4 | `bash scripts/verify-3392.sh r4` | `docs/evidence/3392/R4-with-param-regression.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R4 '` + `render(` DOM 断言 + `discoverH5Routes()` 接线断言 `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_CANONICAL_ROUTES_WIRED=3`、`R4_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R4_RETURN_WITH_PARAM=1`、`R4_STAFF_RECEIVE_WITH_PARAM=1`、`R4_SETTLEMENT_WITH_PARAM=1`、`R4_CANONICAL_ROUTES_WIRED=3`、`R4_VITEST_EXIT=0` | 早退顺序写反 → `R4_RETURN_WITH_PARAM` 变 `0`；canonical 路由被改 → `R4_CANONICAL_ROUTES_WIRED` 非 `3` | dev |
| R5 | `bash scripts/verify-3392.sh r5` | `docs/evidence/3392/R5-staff-receive-instrument-fallback.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R5 '` + `render(` DOM 断言 `R5_NO_EMPTY_INSTRUMENT_REQUEST=1`、`R5_DERIVED_INSTRUMENT_REQUEST=1`、`R5_INSTRUMENT_CONTEXT=1`、`R5_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R5_NO_EMPTY_INSTRUMENT_REQUEST=1`、`R5_DERIVED_INSTRUMENT_REQUEST=1`、`R5_INSTRUMENT_CONTEXT=1`、`R5_VITEST_EXIT=0` | 保留无条件乐器请求 → `R5_NO_EMPTY_INSTRUMENT_REQUEST` 变 `0`；不推导 → `R5_DERIVED_INSTRUMENT_REQUEST` 与 `R5_INSTRUMENT_CONTEXT` 变 `0` | dev |
| R6 | `bash scripts/verify-3392.sh r6` | `docs/evidence/3392/R6-eslint.txt` | exit 0；首行 provenance；三文件 ESLint 退出码与 `no-undef` 命中 `R6_ESLINT_EXIT=0`、`R6_ESLINT_NO_UNDEF=0`、`R6_ESLINT_FILES=3`；末行 `RESULT: PASS` | `R6_ESLINT_EXIT=0`、`R6_ESLINT_NO_UNDEF=0`、`R6_ESLINT_FILES=3` | 漏 import → `R6_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `R6_ESLINT_FILES` 变 `1` | dev |
| R7 | `bash scripts/verify-3392.sh r7` | `docs/evidence/3392/R7-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R7_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R7_H5_BUILD_EXIT=0` | 构建失败 → `R7_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R8 | `bash scripts/verify-3392.sh r8` | `docs/evidence/3392/R8-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数/失败计数 `R8_SMOKE_EXIT=0`、`R8_SMOKE_PASSED_FILES_POSITIVE=1`、`R8_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R8_SMOKE_EXIT=0`、`R8_SMOKE_PASSED_FILES_POSITIVE=1`、`R8_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R8_SMOKE_EXIT` 非 `0`；新用例未收录 → `R8_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `R8_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R9 | `bash scripts/verify-3392.sh r9` | `docs/evidence/3392/R9-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 三页 bundle 存在 `R9_WEAPP_BUILD_EXIT=0`、`R9_WEAPP_NATIVE_TAGS=0`、`R9_WEAPP_PAGE_BUNDLE=3`；末行 `RESULT: PASS` | `R9_WEAPP_BUILD_EXIT=0`、`R9_WEAPP_NATIVE_TAGS=0`、`R9_WEAPP_PAGE_BUNDLE=3` | 引入原生 `div/img/button` → `R9_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建 → `R9_WEAPP_PAGE_BUNDLE` 非 `3` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实路由渲染，断言 DOM 文本与请求计数 |
| R2 | render | 同上，含修前形态负例组件的对照渲染 |
| R3 | render | 同上，含空收据负例组件的对照渲染 |
| R4 | render | 同上，外加 `discoverH5Routes()` 接线断言 |
| R5 | render | 同上，单入口 + 请求 URL 精确断言 |
| R6 | build | 改动源文件 ESLint |
| R7 | build | Vite H5 生产构建 |
| R8 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R9 | build | weapp 构建 + wxml 探针 + 三页 bundle 存在 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build`（**不是** Taro `build:h5`） |
| 路由表 | `frontend-mobile/src/App-H5.jsx:286-287`、`:303-304`、`:328-329` | 三条 canonical 路由 + 三条路径参数路由均注册；本单不修改该文件（D7） |
| `/return` 组件 | `frontend-mobile/src/pages/ReturnConfirm.jsx:28-29/34/40/45/61/63/64/148` | 只读 query；effect 无前置；`loading` 初值 true；无缺参终止态 |
| `/staff/receive` 组件 | `frontend-mobile/src/pages/StaffReceiveConfirm.jsx:17-18/23/34/37-40/46/48/49` | 两个无条件请求；无乐器推导；无缺参终止态 |
| `/return-settlement` 组件 | `frontend-mobile/src/pages/ReturnSettlement.jsx:12-13/37-43/67/103-107` | `orderId` 为 state（初值空）；缺参 `else setLoading(false)`；空对象当收据渲染 |
| 可复用文案 | `ReceiveConfirm.jsx:79`、`OrderDetail.jsx:382`、`Renewal.jsx:95`、`zh-CN.json:203` | 「订单不存在」已存在且已入字典；`t()` 缺失回退原串（`src/i18n/index.js:17`） |
| 同文件先例 | `ReturnConfirm.jsx:49-56` | 「URL 参数优先，否则 `order.instrument_id` 推导」——`StaffReceiveConfirm` 将复用该口径（D3） |
| 既有测试面 | `frontend-mobile/scripts/page-smoke/` | 三页零用例；唯一 `ReturnConfirm` 渲染在 `payment-return-notice-3084.test.jsx:126-129`，走带参主链路（R8 回归） |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`routes.js` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装；`discoverH5Routes()` 可解析真实路由表 |
| weapp 侧 | `pages-weapp/return-confirm/index.tsx:2`、`pages-weapp/staff-receive-confirm/index.tsx:2`、`pages-weapp/return-settlement/index.tsx:2`、`app.config.ts:24/29/37` | 同一共享 jsx；本单分支纯渲染/取数前置，无平台 API |
| 接口注册 | `bash scripts/api-endpoint-check.sh --extract` | 本单涉及的 6 条端点全部 `OK`；本单不改请求参数 |

**差异核对与损坏输入拒绝**

- Issue 正文行号与 `origin/develop` 一致（事实 #15），无漂移。
- Issue 正文「文案优先复用文件内既有串（如 `ReturnConfirm` 已有 `订单不存在` 一类文案）」：`ReturnConfirm` 文件内**没有**该串（仅 `ReceiveConfirm`/`OrderDetail`/`Renewal`/weapp order-detail 有）。本单按「复用项目既有串」解释，使用同一 `订单不存在`，不新造设计口径（D5）；该文案与页面语义一致（缺参时订单确实未知/不存在）。
- Issue 正文「同族再扫描」交由 Architect 定范围：本单按缺陷形态切成「本单 3 页 / #3394 spinner / #3395 空请求」，不把 12 条路由塞进一个 Issue（D10）。
- 夹具必须让**终止文案**、**表单/收据文本**、**请求 URL** 三者唯一可辨：`screen.getByText('订单不存在')`、`queryByText('物流信息')`、`fetch.mock.calls` 尾部匹配；不接受「源码里出现某字符串」这类代理证据。
- 若实现时发现 `ReturnSettlement` 的 `orderId` 派生被并发改动（如 #3297 类改动进入本文件），以本计划 D4 的**同步派生 + 早退顺序**为准 rebase，不改判据。

**工具预检（light 边界）**

- 本轮只读：`gh issue view/create`、`git fetch/log/show`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash scripts/plan-lint.sh`（本地草稿自检）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1–R5 只证明分支/请求/文本语义，不证明视觉位置；weapp 真机与视觉不在本单（D6）；`discoverH5Routes()` 是正则解析（非 AST），因此接线断言与真实渲染断言成对使用。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 三页各补「缺参终止态」，判定量 = 归一化后的 `order_id`；不新增页面、不改路由、不改取数语义 | Architect | 缺参**本就不该**发请求；缺口在「不取数之后渲染什么」 | 若审计要求改判定量（如改用 `instrument` 或路径参数）→ 回 Architect（会与 #3390 冲突） |
| **D2** `/return` 在 effect 加前置 + `if (loading)` 之前早退，文案复用 `t("订单不存在")` | Architect | `orderId` 同步派生，首帧可判定；文案已存在于项目用户面（事实 #7） | 若审计要求新文案（如「缺少订单参数」）→ 需同步 `ui.md` + i18n 字典 + R1 断言（回 Architect） |
| **D3** `/staff/receive` 同时把「乐器取数」改为订单衍生（同 `ReturnConfirm`），消除尾部为空的乐器请求 | Architect | 同一 effect 内的同类空 id 请求；`ReturnConfirm` 已有同文件先例；缺 `instrument` 时页面本应可用 | 若审计认为越界 → 回 Architect（`R5` 行降级为 Follow-up，但 `R2` 的零请求判据不变） |
| **D4** `/return-settlement` 把 `orderId` 改为**同步派生**后再早退，避免有参首帧闪烁终止态 | Architect | 现 state 初值 `''`，若直接早退会把有参首帧误判为缺参 | 若审计要求保留 state → 必须新增「首帧不渲染终止态」的判定，否则主链路回归（回 Architect） |
| **D5** 文案复用「订单不存在」，不新增 i18n key、不改 `docs/spec/ui/ui.md` | Architect | 无新字符串语义、无新路由/控件；核心文档各项无冲突；weapp/H5 同行为 | 若审计认定需在 ui.md 记录「缺参终止态」口径 → 回 Architect 扩 Files（本 Issue body 无 `## Core Update`） |
| **D6** weapp 仅做构建 + 产物探针，不做真机 | Architect | 本单分支无平台 API；三页均为共享 jsx，Taro 编译由 R9 覆盖 | 记录为 RISK 而非 PASS：weapp 真机属 Out of Scope |
| **D7** 本单 **不改** `App-H5.jsx`（路径参数重定向归 #3390） | Architect | canonical 路由已正确接线；#3390 是 `App-H5.jsx` 的唯一 owner | 若审计要求顺手改路径参数 → 回 Architect（范围变更 + 与 #3390 冲突） |
| **D8** 证据 9 行全部由 `scripts/verify-3392.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3392` | 缺行/改名 → plan-lint / P12 判红 |
| **D9** H5 证据用 Vite `npm run build`，不跑 Taro `build:h5` | Architect | `App-H5.jsx` 只在 Vite 产出中；共享 jsx 的 Taro 侧由 R9 覆盖 | 若审计要求 `build:h5` → 回 Architect 追加行（不改 Files 结论） |
| **D10** 同族剩余面按类拆分：`/payment`、`/repair-quote` → #3394；`/instrument` → #3395 | Architect | 缺陷形态不同（spinner vs 空请求）、判据不同；一单 5 页会超出单 Issue 面；deferral 已当日立项 | 若审计要求本单一次修完 → 回 Architect 重新拆分/扩矩阵，Developer 不得静默扩面 |
| **D11** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |
| **D12** 语义权威 = `target_semantics`（缺参必须终止态 + 零请求） | Architect | 不涉及历史基线对比；`## Bug Reflection Matrix` 的 semantics authority 行声明 | 若审计要求按历史基线评 → 回 Architect（会让「空表单/空收据」被当作既有行为放过） |
| **D13** 不改验收工具/规则（`plan-lint` / `pre-ready-check` / `scripts/tests/**` / `verify-lib` / `contract-tokens`） | Architect | 本单只改产品代码 + 新增 runner/用例 | 任何工具改动 → REJECT（验收规则独立性） |

## Out of Scope

- **永久 spinner 类**：`/payment`、`/repair-quote` 由 **#3394** 承接（D10）；`/receive`、`/content` 由 **#3391** 承接，不重复。
- **空 id 请求同类面**：`/instrument`（`Detail.jsx`）由 **#3395** 承接（D10）。
- **路径参数形态**（`/return/:orderId`、`/staff/receiving/:orderId`、`/return-settlement/:orderId` 等的重定向兼容层）：由 **#3390** 承接（D7）；本单终止态在其落地前提供 fail-closed 兜底，不作为真值来源。
- **不改后端**：不改 `backend/**`、不改 `GET /api/orders/:id` / `GET /api/public/instruments/:id` / `GET /api/user/settlements/:id/calculate` / `PUT /api/warehouse/orders/:id/return-inspect` 契约、不改 DB/迁移。
- **不新增/不删除路由、不改 `App-H5.jsx`**（D7）。
- **不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`**（D5）。
- **不改交互控件**：无新增按钮/输入框/上传入口（`提交归还`、拍照、`确认接收`、`返回` 等既有控件零改动）。
- **weapp 真机视觉/手势**：R9 只证明构建通过 + 产物无原生 HTML 交互标签 + 三页 bundle 存在（D6）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff（D13）。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts`、`App-H5.jsx` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/ReturnConfirm.jsx`
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ReturnSettlement.jsx`
- `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx`
- `scripts/verify-3392.sh`
- `docs/evidence/3392/plan.md`
- `docs/evidence/3392/evidence.json`
- `docs/evidence/3392/pre-ready-3392.json`
- `docs/evidence/3392/R1-return-missing-param.txt`
- `docs/evidence/3392/R2-staff-receive-missing-param.txt`
- `docs/evidence/3392/R3-return-settlement-missing-param.txt`
- `docs/evidence/3392/R4-with-param-regression.txt`
- `docs/evidence/3392/R5-staff-receive-instrument-fallback.txt`
- `docs/evidence/3392/R6-eslint.txt`
- `docs/evidence/3392/R7-h5-build.txt`
- `docs/evidence/3392/R8-smoke.txt`
- `docs/evidence/3392/R9-weapp-probe.txt`

### Workload

- Size: M
- Basis: 3 个产品源文件（各 1–2 处取数/渲染分支）+ 1 个新增 jsdom 用例文件（5 个 `it`，含 3 个修前形态负例组件）+ 1 个证据 runner；9 条证据行（5 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建+探针）；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖 / 无新增依赖 / 无新增页面或路由
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

