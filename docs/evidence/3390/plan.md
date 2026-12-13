## Accepted Plan (Rev 1)

Issue: #3390 — [Bug] H5 其余 7 条路径参数路由未读取路径参数（#3389 同类，参数被静默丢弃）
Checks-Index: v1

Tags: bug, frontend, route-param

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug,frontend,scope:mobile" --files "frontend-mobile/src/App-H5.jsx,frontend-mobile/src/routes/PathParamRedirect.jsx,frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `scope:mobile`：三个标签不在 `prompts/checks/index.tsv`，按 **D9** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：按「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不改交互控件，只改 H5 路由参数解析层；可达性由 R1/R2/R3 的真实 `render(` 断言承担）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **D7**，无核心文档冲突、零核心文档改动）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/label/locale/export 契约变更）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改 API/模型/`.rpt`，零 `backend/**` diff）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言与请求 URL 断言直接判定）、`SKIP:CHECK_NOT_SELECTED rich-content-check`（内联：不新增/不修改富文本渲染，`ContentPage` 只被读取）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读，`origin/develop` @ `5b27cb76`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 **Vite + `App-H5.jsx` 路由表**（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`（`import App from './App-H5.jsx'`）；weapp 入口 `frontend-mobile/src/app.tsx` 不 import `App-H5.jsx` |
| 2 | `App-H5.jsx` 共注册 **65 条** `<Route>`，其中路径参数形态 **11 条** | `grep -c '<Route ' frontend-mobile/src/App-H5.jsx` → `65`；`grep -oE 'path="[^"]*:[^"]*"' … \| sort -u` → 11 条（见 #3/#5） |
| 3 | 本单承接的 **7 条**路径参数路由 | `App-H5.jsx:271`（`/content/:key`）、`:278`（`/checkout/:id`）、`:284`（`/receive/:orderId`）、`:286`（`/return/:orderId`）、`:293`（`/messages/:id`）、`:303`（`/staff/receiving/:orderId`）、`:328`（`/return-settlement/:orderId`） |
| 4 | 这 7 个页面组件**只读 query、不读路径参数**（`useParams` 零命中） | `ContentPage.jsx:14`、`Checkout.jsx:1350`、`ReceiveConfirm.jsx:28`、`ReturnConfirm.jsx:28`、`MessageDetail.jsx:35`、`StaffReceiveConfirm.jsx:17`、`ReturnSettlement.jsx:39`；`grep -rln useParams frontend-mobile/src/pages/*.jsx` → 仅 `OrderDetail` / `Renewal` / `RepairServiceDetail` |
| 5 | 其余 3 条路径参数路由已合规（对照组，勿动） | `/order/:id`、`/staff/orders/:id` → `OrderDetail.jsx:96`（`searchParams.get('id') \|\| pathId`）；`/renewal/:orderId` → `Renewal.jsx:14`（`order_id \|\| orderId \|\| pathOrderId`）；第 11 条 `/staff/instrument/:id` = **#3389**（本单依赖） |
| 6 | 5 条路径参数路由的 canonical query 目标与路径前缀**不同**（照抄路径当 target 会落到错误页面） | `/messages/:id` → canonical `/message-detail`（`Messages.jsx:97` `navigate('/message-detail?id=…')`；`/messages` 是列表页 `Messages.jsx`）；`/staff/receiving/:orderId` → canonical `/staff/receive`（`OrderDetail.jsx:1134`；`/staff/receiving` 是 `ReceivingInterface` 扫码页，`App-H5.jsx:306`） |
| 7 | `#1674` 之前应用**自身**就生成过带额外 query 的路径参数链接 → 收藏/外链可能同时带 `?instrument=` | `git grep -n 'navigate(`/receive/\|navigate(`/return/\|navigate(`/staff/receiving/' 53a8a84b0^ -- frontend-mobile/src` → `Detail.jsx:483/514/533/545`（`/return/<id>?instrument=<id>`、`/receive/<id>?instrument=<id>`）、`OrderDetail.jsx:862/876`、`MyLeases.jsx:272`、`StaffInstrumentDetail.jsx:139`（`/staff/receiving/<id>?instrument=<id>`）、`Messages.jsx:55`（`/messages/<id>`）、`Detail.jsx:399`/`Profile.jsx:283`（`/content/<key>`） |
| 8 | 未登录深链会把**路径形态（含 `?instrument=`）原样存进 `post_auth_redirect`**，登录后回到该 URL → 路径参数形态在真实链路中可达 | `platform/browser.js:167`（`getCurrentPath: pathname + search`）、`App-H5.jsx:136`（`session.setItem('post_auth_redirect', location)`）、`App-H5.jsx:228-229`（登录成功回跳） |
| 9 | React Router **不会**把空路径段匹配到 `:param`（因此「空参」不是路径参数形态，见 D4） | `react-router-dom@6.30.3` 实测：`matchPath({path:'/receive/:orderId'},'/receive/')` → `null`；`matchPath({path:'/receive'},'/receive/')` → `{params:{}}`；`/content/` 同构 |
| 10 | `PathParamRedirect` 是 **#3389** 的 foundation，当前 **develop 上不存在** | `ls frontend-mobile/src/routes` → 目录不存在；`git grep -n PathParamRedirect origin/develop -- frontend-mobile/src` → 0 命中；#3389 `status:accepted`（计划已落，实现未开始） |
| 11 | 路由表发现助手 `discoverH5Routes()` 解析真实 `App-H5.jsx`，对 `element={<ProtectedRoute><Xxx />…}` 取第一个内层组件名 | `frontend-mobile/scripts/page-smoke/routes.js:164-168`；本单接线后 `/receive/:orderId` 的组件名应为 `PathParamRedirect`，`/receive` 仍应为 `ReceiveConfirm` |
| 12 | 冒烟基建：`vitest` include `scripts/page-smoke/**/*.test.jsx`；`setup.js` 会装 fetch 桩并把默认身份设为 **STAFF**；`Checkout` 对 STAFF 渲染阻断视图（必须显式换顾客 token） | `frontend-mobile/vitest.config.js`、`setup.js:8/49`、`mock-platform.js`（`makeToken` / `customerToken`）、`Checkout.jsx:1326-1349`（`checkout-staff-blocked`）、`staff-order-gate-2964.test.jsx` 的 `setIdentity` 先例 |
| 13 | ESLint 口径：`no-undef: error`；`*.test.jsx` 在 ignores 内 | `frontend-mobile/eslint.config.mjs:70` |
| 14 | 构建必须 Node 22（Taro v4 不兼容 Node 24）；Vite H5 构建同样按 Node 22 执行 | `AGENTS.md` §Node.js 版本要求；`scripts/verify-3227.sh` 的 `NODE22_BIN` 先例 |
| 15 | 核心文档仍把 7 条路径参数路由登记为对应页面的路由（**保留路由**才与文档一致） | `docs/spec/ui/ui.md:173`（`/messages/:id`）、`:181`（`/receive/:orderId`）、`:188`（`/return/:orderId`）、`:196`（`/staff/receiving/:orderId`）、`:218`（`/receive/:orderId`）、`:219`（`/return/:orderId`）、`:227`（`/staff/receiving/:orderId`） |
| 16 | 缺参永久加载**不是**本单形态（`/receive`、`/content` 的 canonical 路由缺参转圈），已另立 **#3391** 承接 | 事实 #9 + `ReceiveConfirm.jsx:55`（`if (orderId) fetchData()`）、`ContentPage.jsx:104`（`if (key) fetchContent()`）；`gh issue view 3391` |
| 17 | 本单涉及的读接口均已注册（写计划时用 `--extract` 核对） | `GET /api/orders/:id`、`GET /api/public/instruments/:id`、`GET /api/public/settings/:id`、`GET /api/notifications/:id`、`GET /api/user/settlements/:id/calculate`、`GET /api/instruments/:id`、`GET /api/instruments/:id/activity-log`、`GET /api/orders/:id/outbound-photos`、`GET /api/instrument-photo-specs/:id`（`bash scripts/api-endpoint-check.sh --extract` 全部命中，`UNKNOWN=0`） |

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 打开路径参数形态的 H5 旧链接/收藏/外链（如 `/receive/<id>?instrument=<id>`、`/content/contact_us`、`/messages/<id>`、`/staff/receiving/<id>`），业务 id 被静默丢弃：页面按「无参」渲染（空数据 / 落错组件 / 发空 id 请求），`ReceiveConfirm`、`ContentPage` 甚至永久转圈 |
| trigger | 浏览器命中 `App-H5.jsx` 已注册的路径参数路由；组件只读 `searchParams.get(...)` → 参数为空 |
| root cause | `#1674` 把**跳转**统一为 query 形态后，历史路径参数路由被保留为「兼容老链接」，但组件参数读取已切到 query 且无路径参数分支 → 路由成为「能匹配、参数丢失」的死壳（7 条同类，`#3389` 已修第 8 条） |
| test blind spot | `scripts/page-smoke/` 对这 7 条路由**零渲染用例**；应用内入口全部走 query，常规点击路径不触发；构建通过 + 无 JS 报错，参数丢弃不进任何断言 |
| same-class paths | 11 条路径参数路由：本单 7 条 + `#3389` 1 条 + 已合规 3 条（`/order/:id`、`/staff/orders/:id`、`/renewal/:orderId`）；另 `docs/spec/ui/ui.md:170/214` 登记了 `Detail.jsx` 的 `/instrument/:id`，但 `App-H5.jsx` 未注册该路径（文档漂移，非「匹配后丢参」，见 Out of Scope） |
| fix layer | H5 路由层（`App-H5.jsx` 接线 + `routes/PathParamRedirect.jsx` 唯一转换 owner）；共享 `.jsx` **零改动**（禁止新增 `useParams`，weapp 无路径参数）；后端零改动 |
| red-green | 红：修前形态（`:param` 直接挂页面组件）在 7 条路径参数形态下**0 次**带目标 id 的请求（`R1_NAIVE_PATH_FORM_RED=7`）；修后同入口命中目标 id 请求与页面标记（`R1_ID_FETCH_HITS=7`）。搜索串保留有独立负例（`R2_NAIVE_DROP_SEARCH_RED=1`） |
| prevention | 7 条路由各一条 jsdom 渲染回归（路径形态 + query 形态 + 修前形态负例 + 接线 props 断言）；`#3389` 路由回归断言防 foundation 被改坏；同类剩余面无（11 条已全部有归属） |
| blast radius | 仅 H5 路由层 + 各路由既有 `ProtectedRoute` 包装保持不变（认证语义零变化）；应用内 query 跳转零改动；weapp 入口不引用被改文件（`R1_WEAPP_IMPORT_HITS=0`） |

## 变更设计（实现前锁定）

### D1 方向：保留 7 条路径参数路由 + 在 **H5 路由层**补兼容（不删路由、不改页面组件参数读取）

- 核心文档仍把这些路径登记为对应页面路由（事实 #15）；删除路由属核心文档变更（本 Issue body 无 `## Core Update`）→ 不可选。
- `AGENTS.md` §跨端页面参数统一约定：**跳转一律 query**、**禁止在共享 `.jsx` 用 `useParams`** → 兼容只能落在 H5 路由层。

### D2 唯一转换 owner = `frontend-mobile/src/routes/PathParamRedirect.jsx`（#3389 foundation），本单只接线 + 一处增量

本单**不新写第二套转换逻辑**。在 #3389 合入后读取其实际实现，按下列行为契约使用（若与其计划一致则只做增量）：

```jsx
// 输入：pathParam（路径参数名）、queryParam（canonical query 名）、to（canonical 路径）
// 行为：值 trim 后为空 → <Navigate to={to} replace />（回落到 canonical，不空转）
//       否则 → 合并「既有 search」后 set(queryParam, value) → <Navigate to={`${to}?${merged}`} replace />
```

**增量点（本单必须满足）**：重定向**保留既有 query 串**（不能只用 `${to}?${queryParam}=${value}` 覆盖）。理由：`#1674` 之前的路径参数链接**本身**带 `?instrument=`（事实 #7），且登录回跳会原样保留 search（事实 #8）；`ReceiveConfirm` / `StaffReceiveConfirm` 的乐器信息只来自 `instrument` 参数（不从订单推导），丢弃它会让目标页信息缺失。若 #3389 合入版已满足该行为 → 该文件零 diff（以 R2 行为断言为准）；若未满足 → 只补这两行合并逻辑，不改变其空值回落语义。

### D3 逐路由接线（`App-H5.jsx`，唯一改动点 + 1 行 import）

| # | 现路由（`origin/develop`） | 接线后的 `element` 内层 | `to` | `pathParam` | `queryParam` |
|---|---|---|---|---|---|
| 1 | `:271` `/content/:key` | `PathParamRedirect` | `/content` | `key` | `key` |
| 2 | `:278` `/checkout/:id` | `PathParamRedirect` | `/checkout` | `id` | `id` |
| 3 | `:284` `/receive/:orderId` | `PathParamRedirect` | `/receive` | `orderId` | `order_id` |
| 4 | `:286` `/return/:orderId` | `PathParamRedirect` | `/return` | `orderId` | `order_id` |
| 5 | `:293` `/messages/:id` | `PathParamRedirect` | `/message-detail` | `id` | `id` |
| 6 | `:303` `/staff/receiving/:orderId` | `PathParamRedirect` | `/staff/receive` | `orderId` | `order_id` |
| 7 | `:328` `/return-settlement/:orderId` | `PathParamRedirect` | `/return-settlement` | `orderId` | `order_id` |

- **`to` 必须用 canonical query 路由**（事实 #6）：第 5 行目标 `/message-detail`（不是 `/messages`），第 6 行目标 `/staff/receive`（不是 `/staff/receiving`）。
- 每条路由**保留原有 `ProtectedRoute` 包装与参数**（`/content/:key` 仍是 `requireAuth={false}`，其余不变）→ 认证语义零变化。
- 新增 `import PathParamRedirect from './routes/PathParamRedirect'`（与其它页面 import 同组）。
- 应用内跳转**零改动**（仍一律 query，`#1674` 不变）；**禁止**新增路径参数跳转。

### D4 空路径段不在本单（与路径参数无关，另立 #3391）

`react-router-dom@6.30.3` 实测空路径段不匹配 `:param`（事实 #9）→ `/receive/`、`/content/` 命中 canonical 路由，缺参转圈由 `ReceiveConfirm` / `ContentPage` 自身造成。本单接线**不引入**该形态，且不修改这两个页面组件（已在 **#3391** 立项承接）。

### D5 证据形态：6 条合同行

R1/R2/R3 = jsdom `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`），每条带可证伪负例；R4 = 改动源文件 ESLint；R5 = H5 生产构建（Vite `npm run build`）；R6 = 页面冒烟全量（含本单新用例）。token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish` 对账，见 #3046）。

### D6 weapp 构建不适用（静态排除 + 记录）

被改的两个文件**不在 weapp 入口图**：`src/app.tsx`（Taro 入口）不 import `App-H5.jsx`，`routes/PathParamRedirect.jsx` 全仓仅被 `App-H5.jsx` 引用 → 记录 `SKIP:NOT_APPLICABLE weapp-build`，改为在 R1 内断言 `R1_WEAPP_IMPORT_HITS=0`（weapp 入口图 0 命中被改文件）。若实现期发现任何 weapp 可达文件被改动 → 必须补 `npm run build:weapp` + wxml 原生标签探针，不得省略。

### D7 核心文档不改

7 条路由**保留**（与 `docs/spec/ui/ui.md` 一致），组件与路由语义不变 → 无核心文档改动，不需要 `## Core Update`。`AGENTS.md` 的 H5 ↔ weapp 差异清单不新增条目：本单不改 weapp 参数形态，也不引入新的两端行为差异（兼容层仅 H5 生效）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 7 条路径参数路由经路由层重定向后**加载目标对象**；`App-H5.jsx` 接线 props 与映射表一致；修前形态必须判红 | `frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/routes/PathParamRedirect.jsx`、`frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx` | `bash scripts/verify-3390.sh r1`（内部 `vitest run` 单文件 + `@testing-library/react` `render(` jsdom 渲染；`MemoryRouter` 初始路径为 7 条路径参数形态；接线由 `discoverH5Routes()` + 路由行 props 断言） | 修后工作树；各页 fetch 桩（`/orders/:id`、`/public/instruments/:id`、`/public/settings/:id`、`/notifications/:id`、`/user/settlements/:id/calculate`）；`/checkout` 用例显式用顾客 token | H5（jsdom 渲染同一共享 jsx） | `R1_CASES=7`、`R1_ID_FETCH_HITS=7`、`R1_WIRING_PROPS=7`、`R1_NAIVE_PATH_FORM_RED=7`、`R1_WEAPP_IMPORT_HITS=0`、`R1_VITEST_EXIT=0`；负例：修前形态（`:param` 直挂页面组件）在 7 条入口下 0 次带目标 id 请求 | `docs/evidence/3390/R1-path-param-routes.txt` |
| R2 路径参数形态下**既有 query 串保留**（`instrument` / `resume_pending` / `consent`），页面真的收到 `instrument`；把 search 丢掉的写法必须判红 | `frontend-mobile/src/routes/PathParamRedirect.jsx`、`frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx` | `bash scripts/verify-3390.sh r2`（内部 `vitest run` + `render(`；`useLocation()` 探针断言最终 URL search；`ReceiveConfirm` 用例断言 `/public/instruments/inst-1` 被真实请求） | 修后工作树；入口 `/receive/order-1?instrument=inst-1`、`/checkout/inst-1?resume_pending=p1`、`/content/contact_us?consent=1` | H5（jsdom） | `R2_SEARCH_PRESERVED=3`、`R2_PAGE_RECEIVES_INSTRUMENT=1`、`R2_NAIVE_DROP_SEARCH_RED=1`、`R2_VITEST_EXIT=0`；负例：naive 重定向（`<Navigate to={to} />` 丢 search）后探针无 `instrument=inst-1` | `docs/evidence/3390/R2-search-preserved.txt` |
| R3 **query 形态不回退**（7 条 canonical 入口仍加载目标对象）、canonical 路由仍指向页面本体（不是重定向，避免自跳循环）、`#3389` 的 `/staff/instrument/:id` 在扩展 owner 后仍可用 | `frontend-mobile/src/App-H5.jsx`、`frontend-mobile/src/routes/PathParamRedirect.jsx`、`frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx` | `bash scripts/verify-3390.sh r3`（内部 `vitest run` + `render(`；7 条 canonical query 入口 + `discoverH5Routes()` 身份断言 + `/staff/instrument/inst-1` 回归渲染） | 修后工作树；canonical query 入口（如 `/receive?order_id=order-1&instrument=inst-1`） | H5（jsdom） | `R3_QUERY_FETCH_HITS=7`、`R3_CANONICAL_IDENTITY=7`、`R3_3389_REGRESSION=1`、`R3_VITEST_EXIT=0`；负例：把 canonical 路由改成 `PathParamRedirect`（自跳循环）→ `R3_CANONICAL_IDENTITY` 变 `0` | `docs/evidence/3390/R3-query-form.txt` |
| R4 两个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3390.sh` | `bash scripts/verify-3390.sh r4`（`npx eslint src/App-H5.jsx src/routes/PathParamRedirect.jsx`，Node 22） | 修后工作树 | H5（源） | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`；负例：漏 import → `R4_ESLINT_NO_UNDEF` 非 0；少 lint 一文件 → `R4_ESLINT_FILES` 变 `1` | `docs/evidence/3390/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3390.sh` | `bash scripts/verify-3390.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R5_H5_BUILD_EXIT=0`；负例：路由表语法/import 错误 → 构建非 0 | `docs/evidence/3390/R5-h5-build.txt` |
| R6 冒烟全量回归通过（jsdom `render(` 全量用例，含本单新增用例） | `frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx`、`scripts/verify-3390.sh` | `bash scripts/verify-3390.sh r6`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`；负例：既有用例回归 → `R6_SMOKE_EXIT` 非 0；新用例未收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0` | `docs/evidence/3390/R6-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 7 条路径参数入口：`/content/contact_us`、`/checkout/inst-1`（顾客 token）、`/receive/order-1?instrument=inst-1`、`/return/order-1?instrument=inst-1`、`/messages/msg-1`、`/staff/receiving/order-1?instrument=inst-1`、`/return-settlement/order-1`；fetch 桩来自 `mock-platform`（`fixtures.order` / `fixtures.instrument`）+ 本用例显式桩（`/notifications/msg-1`）；`/content` 走 `DEFAULT_CONTENT` 兜底 | `render(<MemoryRouter initialEntries={[pathForm]}><Routes>…</Routes></MemoryRouter>)`，`:param` 路由挂真实 `PathParamRedirect`、canonical 路由挂真实页面组件 | `docs/evidence/3390/R1-path-param-routes.txt`（文本） |
| R2 | `/receive/order-1?instrument=inst-1`、`/checkout/inst-1?resume_pending=p1`、`/content/contact_us?consent=1` + `useLocation()` 探针 + `ReceiveConfirm` 真实渲染 | 同上（`MemoryRouter` + 真实 `PathParamRedirect`） | `docs/evidence/3390/R2-search-preserved.txt`（文本） |
| R3 | 7 条 canonical query 入口 + `discoverH5Routes()` 解析真实 `App-H5.jsx` + `/staff/instrument/inst-1` 回归入口（该用例显式桩 `/instruments/inst-1` 与 `/instruments/inst-1/activity-log`，复用 `fixtures.instrument`） | `render(` 7 条 canonical 路由 + 路由表发现 + `#3389` 路径形态渲染 | `docs/evidence/3390/R3-query-form.txt`（文本） |
| R4 | 修后 fix commit 工作树 + Node 22；`App-H5.jsx`、`routes/PathParamRedirect.jsx` | `npx eslint`（`frontend-mobile/`） | `docs/evidence/3390/R4-eslint.txt`（文本） |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3390/R5-h5-build.txt`（文本） |
| R6 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含新增 R1/R2/R3 用例） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3390/R6-smoke.txt`（文本） |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`（`contract-tokens.sh --verify` 断言的 provenance）。
- row count：6 条产物各恰好 1 条 `RESULT:` 尾行；R1 断言集 6 个 token、R2 4 个、R3 4 个、R4 3 个、R5 1 个、R6 3 个。
- ID set：R1 `{R1_CASES, R1_ID_FETCH_HITS, R1_WIRING_PROPS, R1_NAIVE_PATH_FORM_RED, R1_WEAPP_IMPORT_HITS, R1_VITEST_EXIT}`；R2 `{R2_SEARCH_PRESERVED, R2_PAGE_RECEIVES_INSTRUMENT, R2_NAIVE_DROP_SEARCH_RED, R2_VITEST_EXIT}`；R3 `{R3_QUERY_FETCH_HITS, R3_CANONICAL_IDENTITY, R3_3389_REGRESSION, R3_VITEST_EXIT}`；R4 `{R4_ESLINT_EXIT, R4_ESLINT_NO_UNDEF, R4_ESLINT_FILES}`；R5 `{R5_H5_BUILD_EXIT}`；R6 `{R6_SMOKE_EXIT, R6_SMOKE_PASSED_FILES_POSITIVE, R6_SMOKE_FAILED_TOKENS}`；不得出现计划外 token。
- language：产物内说明行中英均可；token 行与 `RESULT:` 行必须逐字一致。
- derived values：`R1_CASES` = 7 条被接线路由数；`R1_ID_FETCH_HITS` = 其中「带目标 id 的请求命中」条数；`R1_WIRING_PROPS` = 真实 `App-H5.jsx` 中同时含 `PathParamRedirect` + 正确 `to`/`pathParam`/`queryParam` 且经 `discoverH5Routes()` 解析为 `PathParamRedirect` 的路由数；`R3_CANONICAL_IDENTITY` = canonical 路由组件名等于页面本体的条数。
- provenance：产物必须由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 文件；未跟踪的 evidence 不计）。
- negative（全局）：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3390/` 内不得出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行（P20）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实路由渲染（路径形态），断言请求 URL 与 DOM 标记 |
| R2 | render | 同上；`useLocation()` 探针 DOM 断言 + 页面真实请求断言 |
| R3 | render | 同上（canonical query 形态）+ `discoverH5Routes()` 身份断言 + `#3389` 回归渲染 |
| R4 | build | 改动源文件 ESLint |
| R5 | build | Vite H5 生产构建 |
| R6 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |

## Input Truth & Tool Preflight

- **Source of truth**：① 路由表 = `frontend-mobile/src/App-H5.jsx`（`origin/develop` `5b27cb76`）；② 参数读取 = 7 个页面组件的 `useSearchParams` 行（事实 #4）；③ 转换 owner = `#3389` 合入后的 `frontend-mobile/src/routes/PathParamRedirect.jsx`（本单不另写实现）；④ canonical 目标 = 应用内既有 query 跳转点（事实 #6）。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n "PathParamRedirect" origin/develop -- frontend-mobile/src` 确认 #3389 已落地；若其 props/语义与 §D2 不一致，按 `plan_gap` 回 Architect，**不猜**、不写第二套转换。
- **空值/损坏输入**：`discoverH5Routes()` 对某条路由零匹配时不得当作「通过」，`R1_WIRING_PROPS`/`R3_CANONICAL_IDENTITY` 必须因缺项而少计 → 判红。
- **工具预检**：写 runner 前跑 `bash scripts/contract-tokens.sh --plan docs/evidence/3390/plan.md --checklist` 与 `--lint-plan`；节点用 Node 22（`NODE22_BIN` 探测，缺失即 `exit 2`）；`vitest` 选择器 `-t R1/R2/R3` 先在 heavy 上 `--list` 或试跑确认非空。
- **接口真值**：本单只读既有接口，计划写出现即 `bash scripts/api-endpoint-check.sh --check docs/evidence/3390/plan.md`（期望 `UNKNOWN=0`、`TOTAL>0`）；实现期不得新增接口。
- **检查模块选择**：见头部 selector 输出；未选中模块按 `SKIP:CHECK_NOT_SELECTED` 内联登记，不打开。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 修复方向 = 保留 7 条路径参数路由 + H5 路由层兼容（不删路由、不改共享组件读取） | Architect（本单） | 核心文档登记了这些路径（事实 #15）；`AGENTS.md` #1674 约定 + 禁止共享 `.jsx` 用 `useParams` | 若审计认为应删路由 → 属核心文档变更，本单 abort 并另立带 `## Core Update` 的合同 |
| D2 转换逻辑唯一 owner = `#3389` 的 `PathParamRedirect`；本单只接线 + 增量「保留既有 search」 | Architect（本单） | #3389 计划已锁定该组件为 H5 唯一转换层；本单不复制第二份实现 | 若 #3389 合入版与之语义冲突（例如它改成写 history push 或不再回落 canonical）→ `plan_gap` 回 Architect，禁止本地写第二套 |
| D3 两条 `to` 与路径前缀不同的映射：`/messages/:id` → `/message-detail`、`/staff/receiving/:orderId` → `/staff/receive` | Architect（本单） | 应用内 canonical 跳转点（事实 #6）；照抄路径会落到列表页/扫码页 | 若实现期发现别的 canonical 目标（例如产品要求 `/messages?id=`），回 Architect 改映射 |
| D4 空路径段（缺参永久加载）**不在本单** | Architect（本单） | React Router 空段不匹配 `:param`（事实 #9）；该缺陷由 canonical 路由暴露，已另立 **#3391** | 若审计要求并入本单 → 需回 Architect 追加行并重建合同（不得由 `/work` 静默扩面） |
| D5 「保留既有 search」是行为要求而非实现细节 | Architect（本单） | `#1674` 前的路径形态链接自带 `?instrument=`（事实 #7）；`post_auth_redirect` 保留 search（事实 #8）；两页乐器信息只来自 `instrument` | 若判定不需要保留 → R2 行必须由 Architect 删除并说明契约变更，不得实现期跳过该断言 |
| D6 weapp 构建 `SKIP:NOT_APPLICABLE` | Architect（本单） | 被改文件不在 weapp 入口图（事实 #1），并以 `R1_WEAPP_IMPORT_HITS=0` 断言 | 若实现期触碰任何 weapp 可达文件 → 该 SKIP 失效，必须补 `build:weapp` + wxml 探针行（回 Architect 加行） |
| D7 核心文档零改动（`docs/spec/ui/ui.md` / `api.md` / `cases/**` 均不改） | Architect（本单） | 路由保留、组件语义不变、无 API 契约变化（事实 #15，事实 #17） | 若实现期必须改核心文档 → 先回 Architect 加 `## Core Update`，不得边做边改 |
| D8 证据两轮生成（首轮兄弟产物缺失→合同对账必红） | Architect（本单） | `verify_lib_finish` 对整张合同对账（#3046） | `/work` 首轮 `RESULT: FAIL` 属预期：按 R1→R6 全跑一遍后整体复跑一次；仍红则按 `MISS:`/`VALUE_MISMATCH:` 定位，不得手改产物 |
| D9 `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `route-param` | Architect（本单） | 三个标签不在 `prompts/checks/index.tsv`；本单按 baseline 三模块 + `frontend-diag` / `api-path-check` 执行 | 若 Owner 要求新增标签登记 → 另立 opencode 侧 Issue，不在本单改检查索引 |

## Out of Scope

- **缺参永久加载**（`/receive`、`/content` canonical 路由缺参转圈，`/return`、`/staff/receive` 发空 id 请求）：与路径参数无关（事实 #9），已另立 **#3391** 承接（D4）。
- **第 8 条 `/staff/instrument/:id`**：属 **#3389**（本单依赖其 foundation），本单只做回归断言，不改该页组件。
- **已合规的 3 条路径参数路由**（`/order/:id`、`/staff/orders/:id`、`/renewal/:orderId`）：不动（事实 #5）。
- **不删除任何已注册路由**：与核心文档一致（D1）；删除需另立带 `## Core Update` 的单。
- **不新增路径参数跳转**：应用内仍一律 query（`#1674` 不变）。
- **不改共享页面 `.jsx`**：7 个页面组件零改动（禁止新增 `useParams`，weapp 无路径参数）。
- **`docs/spec/ui/ui.md` 的文档漂移不改**：`:170/:214` 把 `Detail.jsx` 登记为 `/instrument/:id`（`App-H5.jsx` 只注册 `/instrument`），`:750-751` 仍写「跳转 `/receive/:id` / `/return/:id`」（与 `#1674` 的「跳转一律 query」相反）。二者都**不是**「匹配后丢参」缺陷面，且属核心文档编辑（需 `## Core Update` + 独立验收）→ 不在本单扩张（D7）。
- **后端零改动**：不改 `backend/**`、不改任何接口路径/字段/状态码。
- **weapp 参数形态不改**：`pages-weapp/**`、`app.config.ts` 零改动。
- **不改验收工具/规则**：`scripts/plan-lint.sh`（opencode 侧）、`pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh`、`scripts/tests/**` 零 diff。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts` 零改动；`PathParamRedirect` 由 `#3389` 引入（非本单新增文件所有权）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3390.sh r1` | `docs/evidence/3390/R1-path-param-routes.txt` | exit 0；首行 provenance；单文件 `vitest run -t R1` + `@testing-library/react` `render(` 的 DOM/请求断言与接线断言 `R1_CASES=7`、`R1_ID_FETCH_HITS=7`、`R1_WIRING_PROPS=7`、`R1_NAIVE_PATH_FORM_RED=7`、`R1_WEAPP_IMPORT_HITS=0`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_CASES=7`、`R1_ID_FETCH_HITS=7`、`R1_WIRING_PROPS=7`、`R1_NAIVE_PATH_FORM_RED=7`、`R1_WEAPP_IMPORT_HITS=0`、`R1_VITEST_EXIT=0` | 修前形态（`:param` 直挂页面组件）→ `R1_NAIVE_PATH_FORM_RED` 变 `0`；接线丢 props/丢路由 → `R1_WIRING_PROPS` 小于 `7` | dev |
| R2 | `bash scripts/verify-3390.sh r2` | `docs/evidence/3390/R2-search-preserved.txt` | exit 0；首行 provenance；`vitest run -t R2` + `render(` 的 `useLocation()` 探针与页面请求断言 `R2_SEARCH_PRESERVED=3`、`R2_PAGE_RECEIVES_INSTRUMENT=1`、`R2_NAIVE_DROP_SEARCH_RED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_SEARCH_PRESERVED=3`、`R2_PAGE_RECEIVES_INSTRUMENT=1`、`R2_NAIVE_DROP_SEARCH_RED=1`、`R2_VITEST_EXIT=0` | naive 重定向丢 search → `R2_SEARCH_PRESERVED` 小于 `3`、`R2_NAIVE_DROP_SEARCH_RED` 变 `0`；`instrument` 未传到页面 → `R2_PAGE_RECEIVES_INSTRUMENT` 变 `0` | dev |
| R3 | `bash scripts/verify-3390.sh r3` | `docs/evidence/3390/R3-query-form.txt` | exit 0；首行 provenance；`vitest run -t R3` + `render(` 的 canonical 渲染、`discoverH5Routes()` 身份断言与 `#3389` 回归 `R3_QUERY_FETCH_HITS=7`、`R3_CANONICAL_IDENTITY=7`、`R3_3389_REGRESSION=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_QUERY_FETCH_HITS=7`、`R3_CANONICAL_IDENTITY=7`、`R3_3389_REGRESSION=1`、`R3_VITEST_EXIT=0` | canonical 路由被改成重定向（自跳循环）→ `R3_CANONICAL_IDENTITY` 小于 `7`；query 形态失效 → `R3_QUERY_FETCH_HITS` 小于 `7`；owner 被改坏 → `R3_3389_REGRESSION` 变 `0` | dev |
| R4 | `bash scripts/verify-3390.sh r4` | `docs/evidence/3390/R4-eslint.txt` | exit 0；首行 provenance；两文件 ESLint 退出码与 `no-undef` 命中 `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`；末行 `RESULT: PASS` | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | 漏 import/未定义变量 → `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `R4_ESLINT_FILES` 变 `1` | dev |
| R5 | `bash scripts/verify-3390.sh r5` | `docs/evidence/3390/R5-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R5_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R5_H5_BUILD_EXIT=0` | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0` | dev |
| R6 | `bash scripts/verify-3390.sh r6` | `docs/evidence/3390/R6-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数/失败计数 `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3390/R1-path-param-routes.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3390/R2-search-preserved.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3390/R3-query-form.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3390/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3390/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3390/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3390 --fresh`；确认 `#3389` 已 `done|ready`（未满足 → `bash ~/.config/opencode/scripts/holdon.sh hold 3390 --self-block --deps "#3389"`，**不得**提前在 develop 上实现）；读取 `#3389` 合入后的 `routes/PathParamRedirect.jsx` 实际实现。
1. `App-H5.jsx`：加 1 行 import + 按 §D3 表替换 7 条路由的 `element` 内层（保留原 `ProtectedRoute` 包装）。
2. `routes/PathParamRedirect.jsx`：仅在「未保留既有 search」时按 §D2 补合并逻辑（已满足则零 diff，Work Summary 记录）。
3. 新增 `frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx`（R1/R2/R3 三组，token 经 `process.stdout` 输出；token 名以本计划合同为准，写前先跑 `contract-tokens.sh --checklist`）。
4. 新增 `scripts/verify-3390.sh`（`source scripts/verify-lib.sh`；`r1..r6`；重命令经 `scripts/heavy-run.sh`；Node 22；`FIX_REF` 默认 `git log -1 --grep='^fix(issue-3390)'`）。
5. 改完先本地跑 R1/R2/R3 单文件三组 → 再跑 R4/R5/R6（确认判据非恒真）。
6. 提交 fix commit（`fix(issue-3390): …`）→ 在干净工作树生成 6 条产物（首轮按合同对账会 `RESULT: FAIL`，属预期）→ **整体复跑一次**使 6 条均 `RESULT: PASS` → 写 `docs/evidence/3390/evidence.json`（6 行 `pass=true`，`checks_applied` 至少含 baseline 三模块 + `frontend-diag.md` + `api-path-check.md`）。
7. `~/.config/opencode/scripts/pre-ready-check.sh 3390 --report docs/evidence/3390/pre-ready-3390.json` → `exit 0` 后 `status:ready`；提交证据与 gate 报告。

### Files（变更文件清单）

- `frontend-mobile/src/App-H5.jsx`
- `frontend-mobile/src/routes/PathParamRedirect.jsx`
- `frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx`
- `scripts/verify-3390.sh`
- `docs/evidence/3390/plan.md`
- `docs/evidence/3390/evidence.json`
- `docs/evidence/3390/pre-ready-3390.json`
- `docs/evidence/3390/R1-path-param-routes.txt`
- `docs/evidence/3390/R2-search-preserved.txt`
- `docs/evidence/3390/R3-query-form.txt`
- `docs/evidence/3390/R4-eslint.txt`
- `docs/evidence/3390/R5-h5-build.txt`
- `docs/evidence/3390/R6-smoke.txt`

### Workload

- Size: M
- Basis: 2 个产品源文件（`App-H5.jsx` 7 处接线 + 1 行 import；`PathParamRedirect.jsx` 仅增量「保留 search」）+ 1 个新增 jsdom 用例文件（3 组）+ 1 个证据 runner；6 条证据行（3 渲染 / 1 ESLint / 1 H5 构建 / 1 全量冒烟）；无 migration、无 API 契约变更、无新增依赖、跨仓零依赖（前置仅本仓 `#3389`）
- Confidence: high

## Dependencies

- #3389

*Model: deepseek-flash*

