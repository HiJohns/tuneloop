## Accepted Plan (Rev 1)

Issue: #3391 — [Bug] H5 /receive 与 /content 缺参直达时永久停在加载中（缺参终止态缺失）
Checks-Index: v1

Tags: bug, frontend

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend" --files "frontend-mobile/src/pages/ReceiveConfirm.jsx,frontend-mobile/src/pages/ContentPage.jsx,frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx,scripts/verify-3391.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 **D10** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不修改任何控件**，只补「无数据可渲染」的终止文案；控件可达性由 R3 带参回归的 `render(` 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：两页 effect 的 `if (orderId)` / `if (key)` 是**有意不取数**，本单把「不取数」的后果显式化为终止态，不新增吞错分支；`catch` 分支未改动）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：可达入口 = canonical 路由 `App-H5.jsx:272/285`，由浏览器直接命中，无需上游数据前置，见「可达性」与 D1）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 API 契约、不改模型）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言与请求计数断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `5b27cb76`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 **Vite + `App-H5.jsx` 路由表**（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`（`import App from './App-H5.jsx'`）；`frontend-mobile/package.json`（`build` = `vite build`） |
| 2 | 两条 canonical 路由**已注册**（路径参数形态另有 #3390 负责） | `frontend-mobile/src/App-H5.jsx:272`（`/content`）、`:285`（`/receive`）；路径形态 `:271`（`/content/:key`）、`:284`（`/receive/:orderId`） |
| 3 | `/receive` 组件只读 query，缺参时**不取数**且 `loading` 恒 `true` → 永久 spinner | `frontend-mobile/src/pages/ReceiveConfirm.jsx:28-30`（`searchParams.get('order_id')` + `'null'/'undefined'` 归一化）、`:35`（`useState(true)`）、`:56`（`if (orderId) fetchData()`）、`:113-117`（loading 分支「加载中...」） |
| 4 | `/content` 组件同样「有 key 才取数 + 永久 spinner」；spinner 在**布局内部**（不是早退） | `frontend-mobile/src/pages/ContentPage.jsx:14`（`searchParams.get('key')`）、`:18`（`useState(true)`）、`:117`（`if (key) fetchContent()`）、`:130-131`（`{loading ? 「加载中...」`，位于 `<View>` 布局内，header 已渲染） |
| 5 | 两页**已有可复用文案**（本单不新造设计口径） | `ReceiveConfirm.jsx:79`（`t("订单不存在")`）；`ContentPage.jsx:47-49`（`DEFAULT_CONTENT` 的 `'暂无内容'`） |
| 6 | 仓库既有「缺参/无数据 → 居中一行终止文案」先例（早退形态） | `frontend-mobile/src/pages/Checkout.jsx:466`、`OrderDetail.jsx:382`、`Renewal.jsx:95`、`StaffInstrumentDetail.jsx:218-221`（#3389） |
| 7 | 两页都是**跨端共享 jsx**：weapp 薄壳直接 import 同一组件 | `frontend-mobile/src/pages-weapp/receive-confirm/index.tsx:2`（`import ReceiveConfirm from '../../pages/ReceiveConfirm'`）、`frontend-mobile/src/pages-weapp/content/index.tsx:2`（`import ContentPage from '../../pages/ContentPage'`）、`frontend-mobile/src/app.config.ts:22`（`pages-weapp/content/index`）、`:36`（`pages-weapp/receive-confirm/index`） |
| 8 | 两页**无任何既有渲染用例** → 无既有断言需翻转 | `grep -rln "ReceiveConfirm\|ContentPage" frontend-mobile/scripts/page-smoke/` → 0 命中；`frontend-mobile/vitest.config.js` include `scripts/page-smoke/**/*.test.jsx` |
| 9 | 路由表发现助手 `discoverH5Routes()` 解析真实 `App-H5.jsx`，可用于 canonical 接线断言 | `frontend-mobile/scripts/page-smoke/routes.js:164-168` |
| 10 | 冒烟基建：`setup.js` 自动装 fetch 桩（默认 STAFF 身份）、`apiFetch` 走 `fetch`、`console.log` 被 mock（token 走 `process.stdout`） | `frontend-mobile/scripts/page-smoke/setup.js:8/49`、`mock-platform.js:16-41`、`3170` 之后的 `process.stdout.write` 先例（如 `tech-list-3227.test.jsx:22`） |
| 11 | 兄弟路由**不是**本缺陷形态（有终止渲染，无永久 spinner），归 **#3392** | `/return`：`ReturnConfirm.jsx:63` 无条件 `fetchData()`（空 id 请求 `/orders/`）后 `:61 setLoading(false)` → 渲染空表单；`/staff/receive`：`StaffReceiveConfirm.jsx:48` 同构；`/return-settlement`：`ReturnSettlement.jsx:42`（`else setLoading(false)`）→ 渲染空收据 |
| 12 | Issue 正文的行号有轻微漂移（正文 `:55` / `:104` / `:128-129`），当前 `origin/develop` 实为 `:56` / `:117` / `:130-131`；**控制流与缺陷形态不变** | 事实 #3/#4 的行号；`git show origin/develop:frontend-mobile/src/pages/ContentPage.jsx \| grep -n "if (key) fetchContent"` → `117` |
| 13 | `useEffect` 依赖里 `orderId` 已是空串时不会发任何请求 → 修复只需**终止态**，不需要改动取数逻辑 | `ReceiveConfirm.jsx:56`、`:58`（deps `[orderId, instrumentId, baseUrl]`）；`ContentPage.jsx:117`、`:118`（deps `[key]`） |
| 14 | ESLint 口径 `no-undef: error`；`*.test.jsx` 在 ignores 内 | `frontend-mobile/eslint.config.mjs:70` 附近 |
| 15 | 构建必须 Node 22（Taro v4 不兼容 Node 24）；Vite H5 构建同样按 Node 22 执行 | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3227.sh:76-81` 的 `NODE22_BIN` 先例 |
| 16 | 本单涉及的读接口均已注册 | `bash scripts/api-endpoint-check.sh --extract`：`GET /api/orders/:id`、`GET /api/public/instruments/:id`、`GET /api/public/settings/:key`（`backend/main.go:225` 注册 `publicGroup.GET("/public/settings/:key")`），本单**不改请求参数** |
| 17 | 路径参数形态（#3390）与本单**互不阻塞**：本单不改 `App-H5.jsx`，且本单的终止态正是路径形态在 #3390 落地前的 fail-closed 兜底 | `git grep -n PathParamRedirect origin/develop -- frontend-mobile/src` → 0 命中（#3389 foundation 未落地）；`docs/evidence/3390/plan.md` 事实 #16 把「缺参永久加载」显式划给本单 |

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 浏览器直接打开 `/receive`（手输/外链/分享链接被截断） | 无 `order_id` | 永久「加载中...」，**0 个请求** | 终止态「订单不存在」，**0 个请求** |
| `/receive?order_id=` / `?order_id=null` / `?order_id=undefined` | 归一化后为空串 | 同上（`:29-30` 已归一化） | 同上终止态 |
| `/content`（无 `key`） | 无 `key` | 永久「加载中...」，**0 个 `/public/settings/` 请求** | 终止态「暂无内容」，**0 个请求** |
| `/receive/:orderId`、`/content/:key`（路径形态，无 query） | 组件读不到 query | 永久「加载中...」 | 终止态（fail-closed；真值由 #3390 重定向补齐） |

- 上游前置条件：**无**。canonical 路由由 React Router 直接匹配（`/receive`、`/content` 均在 `App-H5.jsx:272/285` 注册），不依赖登录态以外的数据，也不需要后端配合 → 不存在「新逻辑不可达」风险。

## 变更设计（实现前锁定）

### D1 方向：两页各补一条「缺参终止态」（不新增页面、不改路由、不改取数逻辑）

- 两页的 `if (orderId) fetchData()` / `if (key) fetchContent()` 是**正确的**（空 id 不发请求，见事实 #13）；缺的是「不取数之后渲染什么」→ 只补终止态，不动 effect 取数条件。
- **不新增路由/不删路由**（`App-H5.jsx` 零 diff）：canonical 路由已存在且是真实入口；删除/改造属核心文档与 #3390 的面。

### D2 `/receive`（`ReceiveConfirm.jsx`）实现

在 `:113` 的 loading 早退**之前**加一条缺参早退（`orderId` 由 `:28-30` 同步派生，首帧即可判定，不产生 spinner 闪烁）：

```jsx
// #3391：缺参直达（手输/外链/截断分享）不得永久停留在「加载中...」。
// orderId 为同步派生值；空值时不取数（:56），直接渲染终止态。
if (!orderId) {
  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen flex items-center justify-center">
      <Text className="text-zinc-400 font-medium">{t("订单不存在")}</Text>
    </View>
  )
}
```

- 文案复用 `:79` 已存在的 `t("订单不存在")`（恒等回退，见 `src/i18n/index.js:17`）→ **不新增 i18n key、不改 `docs/spec/ui/ui.md`**（D8）。
- 视觉与 `Checkout.jsx:466` / `Renewal.jsx:95` 的既有终止态一致（同一底色 + `text-zinc-400` 居中一行），不新增控件。
- 影响面：`/receive` 无参、`?order_id=`、`?order_id=null|undefined`、路径形态无 query（#3390 前）→ 从「永久加载」变终止态；**有 `order_id` 的主链路零行为变化**（早退不触发）。

### D3 `/content`（`ContentPage.jsx`）实现

spinner 在布局内部（`:130-131`），因此改为**布局内分支**（保留 H5 返回 header 与 weapp 原生导航语义）：

```jsx
{!key ? (
  // #3391：缺参直达不得永久停留在「加载中...」；复用既有「暂无内容」口径。
  <Text className="text-zinc-400">暂无内容</Text>
) : loading ? (
  <Text className="text-zinc-400">加载中...</Text>
) : key === 'related_agreements' ? (
  ...既有 sections 渲染...
) : (
  <RichContent html={content} />
)}
```

- 文案复用 `:47-49` 已存在的 `'暂无内容'`（该页整体不走 i18n，保持文件内一致）→ 不新增字符串。
- `consentMode`（`:20`）要求 `key === 'related_agreements'`，`!key` 时恒 `false` → 底部同意区不会出现（无额外分支）。
- header 标题 `titles[key] || '内容'`（`:127`）在缺参时显示「内容」，保留返回能力（`goBack`）。
- 影响面：`/content` 无参、`?key=`、`/content/:key`（#3390 前）→ 从「永久加载」变终止态；**带 `key` 的主链路零行为变化**（含 `related_agreements` 合并页与 `consent=1` 同意流）。

### D4 证据形态（7 行，全部由 `scripts/verify-3391.sh` 生成）

- R1/R2/R3 = jsdom `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`），每行带**可证伪负例**（同文件内联复刻修前形态）。
- R4 = 改动源文件 ESLint；R5 = H5 生产构建（Vite `npm run build`）；R6 = 全量 `npm run smoke`。
- R7 = weapp 构建 + wxml 原生标签探针 + 两页产物存在（覆盖共享 jsx 的 Taro 编译）。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3391`（#3046）。

### D5 兄弟路由（`/return`、`/staff/receive`、`/return-settlement`）**不在本单**，已立 **#3392**

- 三者的缺陷形态不同（**有**终止渲染，无永久 spinner：空 id 请求 / 空表单 / 空收据，事实 #11），需要各自的 fixture 与判据 → 与本单同批会变成 5 页 × 5 行矩阵，超出单 Issue 面。
- 按 deferral-must-land：本单分析期已创建 **#3392**（`status:todo` + `bug`）承接，正文含证据（文件:行）、验收判据与 Out of Scope，并与 #3391 / #3390 交叉引用。

### D6 weapp 仅做构建 + 产物探针，不做真机

- 本单只改「渲染分支」，无平台 API 差异；真机视觉属 Out of Scope（记录为 RISK，而不是 PASS）。

### D7 本单**不改** `App-H5.jsx`

- canonical 路由已正确接线（事实 #2）；路径参数重定向是 #3390 的唯一 owner（避免两个 Issue 争同一文件）。

### D8 本单**不改** `docs/spec/ui/ui.md`（核心文档扫描结论）

- 复用既有文案（事实 #5），无新设计口径；路由集合零增删；`AGENTS.md` `## Core Documents` 各项（`features.md` / `api.md` / `permissions.md` / `account-lifecycle.md` / `weapp.md` / `wechat-login.md` / `media_directory.md` / `wechat-pay-integration.md` / `h5-weapp-differences.md`）与本改动无冲突：weapp 侧参数来源与页面行为同步变化，**不产生新的 H5↔weapp 可接受差异**（两端口径一致，都是缺参终止态）。

### D9 H5 证据用 Vite `npm run build`，不跑 Taro `build:h5`

- `App-H5.jsx` 只在 Vite 产物中（`main.jsx:3`）；共享 jsx 的 Taro 侧由 R7 `build:weapp` 覆盖。

### D10 `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`

- 两个标签只标注领域/范围，不派生检查模块 → 登记，不静默忽略。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | H5 直接打开 `/receive`（无 `order_id`）或 `/content`（无 `key`）后，页面**永久停在「加载中...」**，不发任何请求、也没有任何终止文案 |
| trigger | 浏览器命中 `App-H5.jsx:285`（`/receive`）或 `:272`（`/content`）；组件从 query 取参得空串 → `ReceiveConfirm.jsx:56` / `ContentPage.jsx:117` 的「有参才取数」不执行 → `loading` 保持初值 `true`（`:35` / `:18`） |
| root cause | 两页把「首屏取数」写成「有参才取数，无参直接 return」，但 `loading` 初值为 `true` 且**缺少「无参」终止态分支** → 无参形态与「加载中」不可区分；终止态只覆盖了「取数失败/对象为空」，未覆盖「参数缺失」 |
| test blind spot | `scripts/page-smoke/` 对这两页**零渲染用例**；应用内所有入口都带参数（`OrderDetail.jsx` → `/receive?order_id=…`、`Setting.jsx`/`Profile.jsx` → `/content?key=…`），常规点击路径不触发；构建通过 + Console 无报错 → 永久 spinner 不进任何断言 |
| same-class paths | 同族 5 条 canonical 路由中，本单 2 条（`/receive`、`/content`）为「永久 spinner」形态；另 3 条（`/return`、`/staff/receive`、`/return-settlement`）为「有终止渲染但空 id 请求/空表单/空收据」形态 → 已立 #3392；路径参数形态（7 条）由 #3390 承接、`/staff/instrument/:id` 由 #3389 承接 |
| fix layer | 仅两个共享页面组件的**渲染分支**（早退/布局内分支）；路由层、取数逻辑、后端、DB 全部零改动 |
| red-green | 红：同文件内联复刻修前形态（无终止分支）在 `/receive`、`/content` 缺参下必然出现「加载中...」（`R1_NAIVE_SPINNER_RED=1` / `R2_NAIVE_SPINNER_RED=1`）；修后同入口无「加载中...」、出现终止文案、业务请求数为 0（`R1_NO_SPINNER=1` / `R1_ZERO_BUSINESS_REQUESTS=1`） |
| prevention | 两页各新增 jsdom 渲染回归（缺参终止态 + `null` 字面量 + 零请求 + 带参回归），并断言 canonical 路由仍指向组件本体（防止未来改成重定向后残缺）；负例组件保证「无终止分支 → 必然转圈」这一判据恒可证伪 |
| blast radius | 空参语义只在两页各一处改变（转圈 → 终止文案）；有参主链路（含 `related_agreements` 合并页、`consent=1` 同意流、`确认收货` 提交）零改动；weapp 两端同享同一修复（同一 jsx） |
| semantics authority | 本单为 `target_semantics`（目标口径 = 缺参必须渲染终止态且零请求）；不引用历史基线口径 |
| observability | 骨架期问不出「用户卡住」：本单不新增日志/埋点（前端无既有埋点通道），判定靠渲染断言而非运行时观测 → 记录为已知边界 |
| rollback | 单文件单分支改动、无 schema/接口依赖 → 直接 revert 两个 hunk 即回到原行为 |
| follow-ups | #3392（兄弟路由空 id 请求/空收据）；#3390（路径参数形态，落地后本单终止态成为 fail-closed 兜底） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `/receive` 缺参（无 `order_id`、`?order_id=`、`?order_id=null`）不再永久加载：无「加载中...」、出现「订单不存在」、业务请求 0 次；修前形态负例仍转圈 | `frontend-mobile/src/pages/ReceiveConfirm.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx` | `bash scripts/verify-3391.sh r1`（内部 `vitest run -t R1` 单文件 + `@testing-library/react` `render(` jsdom 渲染，`MemoryRouter` 三入口） | 修后工作树；fetch 桩由 `setup.js` 安装；STAFF token | H5（jsdom 渲染同一共享 jsx） | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3391/R1-receive-missing-param.txt` |
| R2 `/content` 缺参（无 `key`、`?key=`）不再永久加载：无「加载中...」、出现「暂无内容」、`/public/settings/` 请求 0 次；修前形态负例仍转圈 | `frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx` | `bash scripts/verify-3391.sh r2`（内部 `vitest run -t R2` + `render(` jsdom 渲染，两入口 + 负例） | 修后工作树；STAFF token | H5（jsdom） | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_SETTINGS_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3391/R2-content-missing-param.txt` |
| R3 带参主链路零回归 + canonical 接线不变：`/receive?order_id=order-1&instrument=inst-1` 加载订单费用块；`/content?key=contact_us` 渲染默认正文；`discoverH5Routes()` 中 `/receive` → `ReceiveConfirm`、`/content` → `ContentPage` | `frontend-mobile/src/pages/ReceiveConfirm.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx` | `bash scripts/verify-3391.sh r3`（内部 `vitest run -t R3` + `render(` jsdom 渲染 + `discoverH5Routes()` 接线断言） | 修后工作树；fetch 桩返回 `fixtures.order` / `fixtures.instrument` | H5（jsdom） | `R3_RECEIVE_WITH_PARAM=1`、`R3_CONTENT_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0` | `docs/evidence/3391/R3-with-param-regression.txt` |
| R4 两个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3391.sh` | `bash scripts/verify-3391.sh r4`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | `docs/evidence/3391/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3391.sh` | `bash scripts/verify-3391.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R5_H5_BUILD_EXIT=0` | `docs/evidence/3391/R5-h5-build.txt` |
| R6 冒烟全量回归通过（含本单新增用例） | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx`、`scripts/verify-3391.sh` | `bash scripts/verify-3391.sh r6`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3391/R6-smoke.txt` |
| R7 weapp 构建通过、产物无原生 HTML 交互标签、两页产物存在（共享 jsx 的 Taro 编译不回退） | `scripts/verify-3391.sh` | `bash scripts/verify-3391.sh r7`（`npm run build:weapp` + wxml 探针，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2` | `docs/evidence/3391/R7-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩（`setup.js`）：`/orders/*` → `fixtures.order`、`/public/instruments/*` → `fixtures.instrument`；`localStorage.token=makeToken()`（STAFF）；三入口 `['/receive', '/receive?order_id=', '/receive?order_id=null']`；负例组件 `NaiveReceiveConfirm`（内联复刻 `:56` 无终止分支） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/receive" element={<ReceiveConfirm />} /></Routes></MemoryRouter>)` | `docs/evidence/3391/R1-receive-missing-param.txt` | 见 Assertions R1 | 恢复修前形态（`:113` 前无 `if (!orderId)` 早退）→ `R1_NO_SPINNER=0`、`R1_TERMINAL_TEXT=0`；effect 改成无条件 `fetchData()` → `R1_ZERO_BUSINESS_REQUESTS=0`；负例组件不再转圈 → `R1_NAIVE_SPINNER_RED=0` |
| R2 | 同上 fetch 桩；两入口 `['/content', '/content?key=']`；负例组件 `NaiveContentPage`（内联复刻 `:117` 无终止分支） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/content" element={<ContentPage />} /></Routes></MemoryRouter>)` | `docs/evidence/3391/R2-content-missing-param.txt` | 见 Assertions R2 | 恢复修前形态（`{loading ? ...}` 无 `!key` 分支）→ `R2_NO_SPINNER=0`、`R2_TERMINAL_TEXT=0`；无条件取数 → `R2_ZERO_SETTINGS_REQUESTS=0`；负例不再转圈 → `R2_NAIVE_SPINNER_RED=0` |
| R3 | fetch 桩：`/orders/order-1` → `fixtures.order`、`/public/instruments/inst-1` → `fixtures.instrument`、`/public/settings/contact_us` → `{list:[]}`（落 `DEFAULT_CONTENT.contact_us`）；路由表由 `discoverH5Routes()` 解析真实 `App-H5.jsx` | `render(<MemoryRouter initialEntries={['/receive?order_id=order-1&instrument=inst-1']}>…)`、`render(<MemoryRouter initialEntries={['/content?key=contact_us']}>…)` + `discoverH5Routes()` | `docs/evidence/3391/R3-with-param-regression.txt` | 见 Assertions R3 | 早退条件写成 `if (loading)` 或把 `!orderId` 判断放到 loading 之后 → 带参链路被误判为缺参（`R3_RECEIVE_WITH_PARAM=0`）；`!key` 分支误吞带 `key` 请求 → `R3_CONTENT_WITH_PARAM=0`；canonical 路由被改成重定向/换组件 → `R3_CANONICAL_ROUTES_WIRED` 变 `0/1` |
| R4 | 修后 fix commit 工作树 + Node 22；`pages/ReceiveConfirm.jsx`、`pages/ContentPage.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3391/R4-eslint.txt` | 见 Assertions R4 | 漏 import（如新增 `View`/`Text` 未引入）→ `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `R4_ESLINT_FILES` 变 `1` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3391/R5-h5-build.txt` | 见 Assertions R5 | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） |
| R6 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含本单新增用例） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3391/R6-smoke.txt` | 见 Assertions R6 | 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` |
| R7 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + 两页产物存在 | `docs/evidence/3391/R7-weapp-probe.txt` | 见 Assertions R7 | weapp 可达路径引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建（`dist-weapp/pages-weapp/{receive-confirm,content}/index.js` 缺失）→ `R7_WEAPP_PAGE_BUNDLE` 变 `0/1` |

### Assertions

- **R1**：`R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的 DOM 文本 + 真实请求 URL**，不是源码变量名。三入口 `waitFor` 稳定后：`screen.queryByText('加载中...')` 为 `null`、`screen.getByText('订单不存在')` 命中；`fetch` 桩的调用参数**不含** `/orders/`、`/public/instruments/`（业务请求计数 0）。
  - `R1_NULL_LITERAL_TERMINAL`：`?order_id=null`（`:29-30` 归一化分支）同样落到终止态，证明归一化与终止态协作正确。
  - 可假性：同文件内联复刻修前形态（`useState(true)` + `if (orderId) fetchData()` + 无终止分支）在 `/receive` 下必须出现「加载中...」且业务请求 0 次 → 证明 R1 不是恒真断言。
- **R2**：`R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_SETTINGS_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0`。
  - 两入口：无「加载中...」、出现「暂无内容」；`fetch` 桩调用参数**不含** `/public/settings/`。
  - 可假性：负例组件复刻修前形态 → 必然出现「加载中...」（`R2_NAIVE_SPINNER_RED=1`）。
- **R3**：`R3_RECEIVE_WITH_PARAM=1`、`R3_CONTENT_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0`。
  - `/receive?order_id=order-1&instrument=inst-1`：`fetch` 桩收到 `/orders/order-1` 与 `/public/instruments/inst-1`，DOM 出现「费用信息」（订单费用块，`:163`）。
  - `/content?key=contact_us`：DOM 出现 `DEFAULT_CONTENT.contact_us` 的稳定子串 `service@cadenzayueqi.com`，且不再出现「暂无内容」。
  - `R3_CANONICAL_ROUTES_WIRED`：`discoverH5Routes()` 中 `path === '/receive'` 的组件名 = `ReceiveConfirm`、`path === '/content'` 的组件名 = `ContentPage`（两处都命中记 `2`）。
- **R4**：`R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`。
- **R5**：`R5_H5_BUILD_EXIT=0`。
- **R6**：`R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`。
- **R7**：`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2`。
- **provenance**：7 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3391` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3391/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3391/R1-receive-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3391/R2-content-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3391/R3-with-param-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3391/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3391/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3391/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3391/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3391.sh r1` | `docs/evidence/3391/R1-receive-missing-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t R1` + `@testing-library/react` `render(` DOM 断言 `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_NULL_LITERAL_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0` | 恢复修前无终止分支 → `R1_NO_SPINNER` 变 `0`；effect 无条件取数 → `R1_ZERO_BUSINESS_REQUESTS` 变 `0`；负例不再转圈 → `R1_NAIVE_SPINNER_RED` 变 `0` | dev |
| R2 | `bash scripts/verify-3391.sh r2` | `docs/evidence/3391/R2-content-missing-param.txt` | exit 0；首行 provenance；`vitest run -t R2` + `render(` DOM 断言 `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_SETTINGS_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_SETTINGS_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0` | 恢复修前 spinner 分支 → `R2_NO_SPINNER` 变 `0`；无条件取数 → `R2_ZERO_SETTINGS_REQUESTS` 变 `0`；负例不再转圈 → `R2_NAIVE_SPINNER_RED` 变 `0` | dev |
| R3 | `bash scripts/verify-3391.sh r3` | `docs/evidence/3391/R3-with-param-regression.txt` | exit 0；首行 provenance；`vitest run -t R3` + `render(` DOM 断言 + `discoverH5Routes()` 接线断言 `R3_RECEIVE_WITH_PARAM=1`、`R3_CONTENT_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_RECEIVE_WITH_PARAM=1`、`R3_CONTENT_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0` | 早退顺序写反 → `R3_RECEIVE_WITH_PARAM` 变 `0`；`!key` 分支误吞带参 → `R3_CONTENT_WITH_PARAM` 变 `0`；canonical 路由被改 → `R3_CANONICAL_ROUTES_WIRED` 非 `2` | dev |
| R4 | `bash scripts/verify-3391.sh r4` | `docs/evidence/3391/R4-eslint.txt` | exit 0；首行 provenance；两文件 ESLint 退出码与 `no-undef` 命中 `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`；末行 `RESULT: PASS` | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | 漏 import → `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `R4_ESLINT_FILES` 变 `1` | dev |
| R5 | `bash scripts/verify-3391.sh r5` | `docs/evidence/3391/R5-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R5_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R5_H5_BUILD_EXIT=0` | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R6 | `bash scripts/verify-3391.sh r6` | `docs/evidence/3391/R6-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数/失败计数 `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R7 | `bash scripts/verify-3391.sh r7` | `docs/evidence/3391/R7-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 两页产物存在 `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2`；末行 `RESULT: PASS` | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2` | 引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建 → `R7_WEAPP_PAGE_BUNDLE` 非 `2` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实路由渲染，断言 DOM 文本与请求计数 |
| R2 | render | 同上，含修前形态负例组件的对照渲染 |
| R3 | render | 同上，外加 `discoverH5Routes()` 接线断言 |
| R4 | build | 改动源文件 ESLint |
| R5 | build | Vite H5 生产构建 |
| R6 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R7 | build | weapp 构建 + wxml 探针 + 页面产物存在 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build`（**不是** Taro `build:h5`） |
| 路由表 | `frontend-mobile/src/App-H5.jsx:271-272`、`:284-285` | 两条 canonical 路由 + 两条路径参数路由均注册；本单不修改该文件（D7） |
| `/receive` 组件 | `frontend-mobile/src/pages/ReceiveConfirm.jsx:28-30/35/56/113-117` | 只读 query；缺参不取数；`loading` 初值 true；无缺参终止态 |
| `/content` 组件 | `frontend-mobile/src/pages/ContentPage.jsx:14/18/117/130-131` | 只读 query；缺参不取数；spinner 在布局内 |
| 可复用文案 | `ReceiveConfirm.jsx:79`（`t("订单不存在")`）、`ContentPage.jsx:47-49`（`'暂无内容'`） | 文案已存在，本单不新增字符串；`t()` 缺失回退原串（`src/i18n/index.js:17`） |
| 既有终止态先例 | `Checkout.jsx:466`、`OrderDetail.jsx:382`、`Renewal.jsx:95`、`StaffInstrumentDetail.jsx:218-221` | 同构写法（居中一行 `text-zinc-400`），不新增组件 |
| weapp 侧 | `frontend-mobile/src/pages-weapp/receive-confirm/index.tsx:2`、`pages-weapp/content/index.tsx:2`、`app.config.ts:22/36` | 同一共享 jsx；本单分支纯渲染，无平台 API |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`routes.js` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装；`discoverH5Routes()` 可解析真实路由表 |
| 既有测试面 | `frontend-mobile/scripts/page-smoke/` | 两页零用例 → 无既有断言需翻转（事实 #8） |
| 兄弟路由 | `ReturnConfirm.jsx:61/63`、`StaffReceiveConfirm.jsx:46/48`、`ReturnSettlement.jsx:42` | 有终止渲染、无永久 spinner → #3392（D5） |
| 接口注册 | `bash scripts/api-endpoint-check.sh --extract` | `GET /api/orders/:id`、`GET /api/public/instruments/:id`、`GET /api/public/settings/:key` 全部 `OK`；本单不改请求 |

**差异核对与损坏输入拒绝**

- Issue 正文行号（`:55` / `:104` / `:128-129`）与 `origin/develop` 实际行号（`:56` / `:117` / `:130-131`）有漂移，**控制流一致**（事实 #12）；计划以实际行号为准，不因此改范围。
- Issue 正文「文案优先复用」与「若需新文案先更新 `ui.md`」：本单全程复用既有文案 → 不触发 `ui.md` 变更（D8）。
- Issue 正文把「同族扫描」交由 Architect 定范围：本单按「是否有永久 spinner」切成两单（D5），不把 5 条路由塞进一个 Issue。
- 夹具必须让**终止文案**与「加载中」都唯一可辨（`screen.getByText('订单不存在')` / `queryByText('加载中...')`）；不接受「源码里出现某字符串」这类代理证据。
- 若实现时发现 `ContentPage` 已被并发改动（如 #3229 类改动进入本文件），以本计划 D3 的**分支语义**为准 rebase，不改判据。

**工具预检（light 边界）**

- 本轮只读：`gh issue view/create`、`git fetch/log/show`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash scripts/plan-lint.sh`（本地草稿自检）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1–R3 只证明分支/请求/文本语义，不证明视觉位置；weapp 真机与视觉不在本单（D6）；`discoverH5Routes()` 是正则解析（非 AST），因此接线断言与真实渲染断言成对使用。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 两页各补「缺参终止态」，不新增页面、不改路由、不改取数逻辑 | Architect | 空 id **本就不该**发请求（`if (orderId)` 是正确防线）；缺口只在「不取数之后渲染什么」 | 若审计要求改取数逻辑（如无条件取数）→ 回 Architect（会产生无效请求，违反本单 R1/R2 的零请求判据） |
| **D2** `/receive` 缺参在 `if (loading)` **之前**早退，文案复用 `t("订单不存在")` | Architect | `orderId` 由 `:28-30` 同步派生，首帧可判定；文案已存在于 `:79`，`t()` 恒等回退 | 若审计要求文案改为新句（如「缺少订单参数」）→ 需同步 `ui.md` + i18n 字典 + R1 断言（回 Architect） |
| **D3** `/content` 缺参在**布局内**分支（保留 header/返回），文案复用 `'暂无内容'` | Architect | spinner 在布局内（`:130-131`），早退会丢 H5 返回 header 与 weapp 原生导航语义；`consentMode` 恒 false 无副作用 | 若审计要求改为早退 → 回 Architect（会破坏返回入口，属可达性回退） |
| **D4** 证据 7 行全部由 `scripts/verify-3391.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3391` | 缺行/改名 → plan-lint / P12 判红 |
| **D5** 兄弟路由（`/return`、`/staff/receive`、`/return-settlement`）不在本单，已立 #3392 | Architect | 缺陷形态不同（无永久 spinner：空 id 请求 / 空表单 / 空收据）；一单 5 页 = 5 行矩阵，超出单 Issue 面；deferral-must-land 要求同日立项 | 若审计要求本单一次修完 → 回 Architect 重新拆分/扩矩阵，Developer 不得静默扩面 |
| **D6** weapp 仅做构建 + 产物探针，不做真机 | Architect | 本单分支无平台 API；两页均为共享 jsx，Taro 编译由 R7 覆盖 | 记录为 RISK 而非 PASS：weapp 真机属 Out of Scope |
| **D7** 本单 **不改** `App-H5.jsx`（路径参数重定向归 #3390） | Architect | canonical 路由已正确接线（事实 #2）；#3390 是 `App-H5.jsx` 的唯一 owner，避免同文件冲突 | 若审计要求本单顺手改路径参数 → 回 Architect（范围变更 + 与 #3390 冲突） |
| **D8** 本单 **不改** `docs/spec/ui/ui.md`，复用既有文案 | Architect | 无新字符串、无新路由、无新交互控件；`AGENTS.md ## Core Documents` 各项无冲突（D8 正文含逐项结论） | 若审计认定需在 ui.md 记录「缺参终止态」口径 → 回 Architect 扩 Files（本 Issue body 无 `## Core Update`） |
| **D9** H5 证据用 Vite `npm run build`，不跑 Taro `build:h5` | Architect | `App-H5.jsx` 只在 Vite 产出中（`main.jsx:3`）；共享 jsx 的 Taro 侧由 R7 覆盖 | 若审计要求 `build:h5` → 回 Architect 追加行（不改 Files 结论） |
| **D10** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |
| **D11** 语义权威 = `target_semantics`（缺参必须终止态 + 零请求） | Architect | 本单不涉及历史基线口径对比；`## Bug Reflection Matrix` 的 semantics authority 行声明 | 若审计要求按历史基线评 → 回 Architect（会让「永久转圈」被当作既有行为放过） |

## Out of Scope

- **兄弟路由缺参形态**：`/return`、`/staff/receive`、`/return-settlement` 的「空 id 请求 / 空表单 / 空收据」由 **#3392** 承接（D5）。
- **路径参数形态**（`/content/:key`、`/receive/:orderId` 等的重定向兼容层）：由 **#3390** 承接（D7）；本单的终止态在其落地前提供 fail-closed 兜底，不作为真值来源。
- **不改后端**：不改 `backend/**`、不改 `GET /api/orders/:id` / `GET /api/public/instruments/:id` / `GET /api/public/settings/:key` 契约、不改 DB/迁移。
- **不新增/不删除路由、不改 `App-H5.jsx`**（D7）。
- **不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`**（D8）。
- **不改交互控件**：无新增按钮/输入框/上传入口（`确认收货`、拍照、`同意/不同意` 等既有控件零改动）。
- **weapp 真机视觉/手势**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 两页产物存在（D6）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts`、`App-H5.jsx` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/ReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ContentPage.jsx`
- `frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx`
- `scripts/verify-3391.sh`
- `docs/evidence/3391/plan.md`
- `docs/evidence/3391/evidence.json`
- `docs/evidence/3391/pre-ready-3391.json`
- `docs/evidence/3391/R1-receive-missing-param.txt`
- `docs/evidence/3391/R2-content-missing-param.txt`
- `docs/evidence/3391/R3-with-param-regression.txt`
- `docs/evidence/3391/R4-eslint.txt`
- `docs/evidence/3391/R5-h5-build.txt`
- `docs/evidence/3391/R6-smoke.txt`
- `docs/evidence/3391/R7-weapp-probe.txt`

### Workload

- Size: S
- Basis: 2 个产品源文件（各 1 处渲染分支）+ 1 个新增 jsdom 用例文件 + 1 个证据 runner；7 条证据行（3 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建+探针）；无 migration / 无 API / 无 DB / 无跨仓依赖 / 无新增依赖
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

