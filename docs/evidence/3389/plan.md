## Accepted Plan (Rev 1)

Issue: #3389 — [Bug] H5 /staff/instrument/:id（路径参数）永久停在加载中
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug,frontend,scope:mobile" --files "frontend-mobile/src/App-H5.jsx,frontend-mobile/src/pages/StaffInstrumentDetail.jsx,frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `scope:mobile`：三个标签不在 `prompts/checks/index.tsv`，按 **D4** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：按「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不改交互控件，只改路由参数解析层；可达性由 R1/R2/R3 的真实 `render(` 断言承担）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **D1/D7**，无冲突）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/label/locale/export 契约变更）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改 API/模型/`.rpt`，零 `backend/**` diff）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言直接判定）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | H5 生产入口是 **Vite + `App-H5.jsx` 路由表**（不是 Taro H5）：`main.jsx` 直接 import `App-H5.jsx` | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/index.html`（`/src/main.jsx`）、`Makefile:36`（`npm run build`） |
| 2 | 同一组件注册了两条路由：路径参数 `/staff/instrument/:id` 与 query 形态 `/staff/instrument`；静态段 `/staff/instrument/new` 另注册 | `frontend-mobile/src/App-H5.jsx:299-302` |
| 3 | 组件只读 query 参数：`import { useNavigate, useSearchParams }`，无 `useParams` | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:3`、`:49`（`const id = searchParams.get('id') || ''`） |
| 4 | 缺 id 时首个 effect 直接 return，`loading` 保持 `true` → 永久渲染「加载中...」 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:60`（`if (!id) return`）、`:210-214`（loading 分支） |
| 5 | 组件**已有**终止态：`!instrument` → 「乐器不存在」（本单复用它，不新增文案） | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:218-221` |
| 6 | 应用内唯一入口用 query 形态；不存在 `/staff/instrument/<id>` 形态的应用内跳转 | `frontend-mobile/src/pages/StaffInstruments.jsx:154`（`navigate('/staff/instrument?id=' + inst.id)`） |
| 7 | 同一共享 jsx 被 weapp 薄壳复用（weapp 侧参数来自 Taro router，不经路径参数） | `frontend-mobile/src/pages-weapp/staff-instrument-detail/index.tsx`、`frontend-mobile/src/app.config.ts:40`、`frontend-mobile/src/stubs/react-router-dom.js:34`（`useParams()` 返回 Taro router params） |
| 8 | 仓库已有「路径参数兼容读取」先例：`OrderDetail` 读 `useParams().id`、`Renewal` 读 `useParams().orderId`（说明保留 path 路由是本仓既有口径） | `frontend-mobile/src/pages/OrderDetail.jsx:96`、`frontend-mobile/src/pages/Renewal.jsx:14` |
| 9 | 核心文档把 `/staff/instrument/:id` 登记为该页路由（删除路由会与核心文档冲突，且 Issue body 无 `## Core Update`） | `docs/spec/ui/ui.md:191`、`:223` |
| 10 | `AGENTS.md` #1674 明确「H5 旧路由保留兼容老链接」，且禁止共享 `.jsx` 用 `useParams` 读取 | `AGENTS.md` §跨端页面参数统一约定 |
| 11 | 同类缺陷面共 8 条路由（本单 1 条 + 其余 7 条），已按 deferral-must-land 立 **#3390** | `frontend-mobile/src/App-H5.jsx`（`:…` 见 #3390 正文表） |
| 12 | 该页**无既有渲染用例**（`scripts/page-smoke/` 无 `StaffInstrumentDetail` 命中）→ 无需翻转既有断言 | `frontend-mobile/scripts/page-smoke/`、`frontend-mobile/vitest.config.js`（include `scripts/page-smoke/**/*.test.jsx`） |
| 13 | 已有路由表发现助手 `discoverH5Routes()`（解析 `App-H5.jsx`，返回 path + 组件名），用于本单接线断言 | `frontend-mobile/scripts/page-smoke/routes.js` |
| 14 | 既有 smoke 档位：`installFetchMock`（setup 自动安装）、`data-testid` 断言、`process.stdout` 发 token（`console.log` 被 mock） | `frontend-mobile/scripts/page-smoke/setup.js`、`mock-platform.js`、`staff-order-gate-2964.test.jsx` |
| 15 | ESLint 口径：`no-undef: error`；`*.test.jsx` 在 ignores 内 | `frontend-mobile/eslint.config.mjs:70` |
| 16 | 构建必须 Node 22（Taro v4 在 Node 24 下 `module is not defined in ES module scope`）；Vite H5 构建同样按 Node 22 执行 | `AGENTS.md` §Node.js 版本要求 |

## 变更设计（实现前锁定）

### D1 方向选择：**保留路径参数路由 + 在 H5 路由层补兼容**（不删路由、不改共享组件参数读取）

- `docs/spec/ui/ui.md:191/223`（核心文档）把 `/staff/instrument/:id` 登记为 `StaffInstrumentDetail` 的路由；删除路由属核心文档变更，需 Issue body 提供 `## Core Update`（本 Issue 无）→ **不可选**。
- `AGENTS.md` #1674 明确「H5 旧路由保留兼容老链接」→ 保留路由并让它真正可用。
- 应用内仍一律 query（`StaffInstruments.jsx:154` 不动），避免与 #1674 冲突。

### D2 兼容实现落在 **H5 路由层**（唯一 owner），共享 `.jsx` 不引入 `useParams`

新增 `frontend-mobile/src/routes/PathParamRedirect.jsx`（仅 H5 / Vite，`App-H5.jsx` 消费；weapp 构建不引用）：

```jsx
// #3389：H5「路径参数」旧链接 → 唯一 query 形态（#1674：跳转一律 query）。
// 只做读取兼容，不新增路径参数跳转；共享 .jsx 不引入 useParams（weapp 无路径参数）。
import { Navigate, useParams } from 'react-router-dom'

export default function PathParamRedirect({ to, pathParam = 'id', queryParam = 'id' }) {
  const params = useParams() || {}
  const raw = params[pathParam]
  const value = typeof raw === 'string' ? raw.trim() : ''
  if (!value) return <Navigate to={to} replace />
  return <Navigate to={`${to}?${queryParam}=${encodeURIComponent(value)}`} replace />
}
```

`frontend-mobile/src/App-H5.jsx` 只改两处（新增 1 行 import + 替换 `:301` 的 element）：

```jsx
import PathParamRedirect from './routes/PathParamRedirect'
// :301
<Route path="/staff/instrument/:id" element={<ProtectedRoute><PathParamRedirect to="/staff/instrument" /></ProtectedRoute>} />
```

- `to` 目标为空 id 时回落到 canonical 路由（`/staff/instrument`），由 D3 渲染终止态，不再空转。
- `discoverH5Routes()`（`scripts/page-smoke/routes.js`）对该标记解析出的组件名为 `PathParamRedirect` → R1/R3 用它断言接线。

### D3 缺 id 时给共享组件一个终止态（消除残余「永久加载中」）

```jsx
// frontend-mobile/src/pages/StaffInstrumentDetail.jsx:60（修前）
if (!id) return
// 修后
if (!id) {
  setLoading(false)
  return
}
```

- 复用它**已有**的 `!instrument` 分支（`:218-221`「乐器不存在」），不新增文案、不改样式。
- 影响面：`/staff/instrument`（无 `?id=`）、`/staff/instrument/`（空段）、weapp 页无参进入——三条路径从「永久加载」变为终止态；有 id 的主链路零行为变化。

### D4 证据形态（7 行，全部 `scripts/verify-3389.sh` 生成）

- R1/R2/R3 = jsdom `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`），各自带可证伪负例（修前形态内联复现）。
- R4 = 改动源文件 ESLint；R5 = H5 生产构建（Vite `npm run build`，唯一包含 `App-H5.jsx` 的构建）。
- R6 = 页面冒烟全量（jsdom，含本单新用例）；R7 = weapp 构建 + wxml 原生标签探针 + 页面产物存在（覆盖共享 jsx 的 Taro 编译）。
- token 唯一源 = 本计划 `## Evidence Contract`；runner 用 `verify_lib_finish` 对账（#3046）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | H5 直接打开 `/staff/instrument/<id>`（收藏夹/外链/手输）后页面**永久停在「加载中...」**，不显示任何乐器数据 |
| trigger | 浏览器命中 `App-H5.jsx:301` 的路径参数路由；组件只读 `searchParams.get('id')`（`:49`）→ `id=''` → `:60` 的 `if (!id) return` 使 `loading` 永远为 `true` |
| root cause | `#1674` 把**跳转**统一为 query 形态后，历史路径参数路由被保留为「兼容老链接」，但组件参数读取已无路径参数分支 → 路由成为「能匹配、参数丢失」的死壳 |
| test blind spot | `scripts/page-smoke/` 无该页渲染用例；应用内入口全部走 query，常规点击路径不触发 → 构建通过 + 无 JS 报错，永久加载态不进任何断言 |
| same-class paths | 同类共 8 条路径参数路由：`/content/:key`、`/checkout/:id`、`/receive/:orderId`、`/return/:orderId`、`/messages/:id`、`/staff/instrument/:id`（本单）、`/staff/receiving/:orderId`、`/return-settlement/:orderId`；另 3 条已合规（`/order/:id`、`/staff/orders/:id`、`/renewal/:orderId`） |
| fix layer | H5 路由层（`App-H5.jsx` + 新增 `routes/PathParamRedirect.jsx`）+ 共享 jsx 的缺参终止态；**后端零改动**、不改 weapp 参数形态 |
| red-green | 红：修前形态（`:id` 直接挂 `StaffInstrumentDetail`）在 `/staff/instrument/inst-1` 下 0 次业务请求、无 SN 文本（`R1_NAIVE_PATH_FORM_RED=1`）；修后同路径加载出该乐器（`R1_DETAIL_RENDERED=1`） |
| prevention | 新增该页 jsdom 渲染回归（路径/query/缺参三种形态 + 接线断言）；缺参终止态有独立负例（修前 effect 形态仍转圈）；同类剩余路由由 #3390 承接 |
| blast radius | 空 id 语义只在 `StaffInstrumentDetail` 一处改变（转圈 → 「乐器不存在」）；有 id 主链路与 weapp 参数来源不变 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 路径参数形态 `/staff/instrument/<id>` 经路由层兼容后加载出该乐器详情；App-H5 接线指向 `PathParamRedirect` | `frontend-mobile/src/routes/PathParamRedirect.jsx`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx` | `bash scripts/verify-3389.sh r1`（内部 `vitest run -t R1` 单文件 + `@testing-library/react` `render(` jsdom 渲染；MemoryRouter 初始路径 `/staff/instrument/inst-1`） | 修后工作树；fetch 桩 `/api/instruments/inst-1` + `/activity-log`；STAFF token | H5（jsdom 渲染同一共享 jsx） | `R1_ROUTE_WIRED=1`、`R1_FETCH_USED_ID=1`、`R1_DETAIL_RENDERED=1`、`R1_NAIVE_PATH_FORM_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3389/R1-path-param-render.txt` |
| R2 缺 id 不再永久加载：`/staff/instrument`（无 query）与 `/staff/instrument/`（空段）落到终止态 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx` | `bash scripts/verify-3389.sh r2`（内部 `vitest run -t R2` + `render(` jsdom 渲染；含修前 effect 形态负例） | 修后工作树；无 id / 空段两种入口 | H5（jsdom） | `R2_EMPTY_ID_TERMINAL=1`、`R2_NO_SPINNER=1`、`R2_TRAILING_SLASH_TERMINAL=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3389/R2-missing-id.txt` |
| R3 唯一 query 形态不回退：`?id=` 仍加载详情；`/staff/instrument/new` 仍映射表单（静态段未被 `:id` 抢占）；canonical 路由仍是组件本体（不是重定向） | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`、`frontend-mobile/src/App-H5.jsx`、`frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx` | `bash scripts/verify-3389.sh r3`（内部 `vitest run -t R3` + `render(` jsdom 渲染 + `discoverH5Routes()` 接线断言） | 修后工作树；`/staff/instrument?id=inst-1` 与路由表发现 | H5（jsdom） | `R3_QUERY_FORM_LOADS=1`、`R3_CANONICAL_NOT_REDIRECT=1`、`R3_NEW_ROUTE_IS_FORM=1`、`R3_VITEST_EXIT=0` | `docs/evidence/3389/R3-query-form.txt` |
| R4 三个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3389.sh` | `bash scripts/verify-3389.sh r4`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=3` | `docs/evidence/3389/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过：`main.jsx` → `App-H5.jsx` 路由表可编译 | `scripts/verify-3389.sh` | `bash scripts/verify-3389.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R5_H5_BUILD_EXIT=0` | `docs/evidence/3389/R5-h5-build.txt` |
| R6 冒烟全量回归通过（jsdom `render(` 全量用例，含本单新增用例） | `frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx`、`scripts/verify-3389.sh` | `bash scripts/verify-3389.sh r6`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3389/R6-smoke.txt` |
| R7 weapp 构建通过、产物无原生 HTML 交互标签、staff-instrument-detail 产物存在（共享 jsx 的 Taro 编译不回退） | `scripts/verify-3389.sh` | `bash scripts/verify-3389.sh r7`（`npm run build:weapp` + wxml 探针，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1` | `docs/evidence/3389/R7-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩：`/api/instruments/inst-1` → `{code:20000,data:{id:'inst-1', sn:'32143124153', stock_status:'available', category_name:'小提琴', level_name:'专业', site_name:'朝阳网点', pricing:'[]', properties:{}, images:[]}}`；`/api/instruments/inst-1/activity-log` → `{sessions:[]}`；`localStorage.token=makeToken()`（STAFF） | `render(<MemoryRouter initialEntries={['/staff/instrument/inst-1']}><Routes><Route path="/staff/instrument/:id" element={<PathParamRedirect to="/staff/instrument" />} /><Route path="/staff/instrument" element={<StaffInstrumentDetail />} /></Routes></MemoryRouter>)` | `docs/evidence/3389/R1-path-param-render.txt` | 见 Assertions R1 | 把 `:id` 重新直接挂 `StaffInstrumentDetail`（修前形态）→ `R1_DETAIL_RENDERED` 变 `0`、`R1_FETCH_USED_ID` 变 `0`；App-H5 接线丢失（仍挂组件本体）→ `R1_ROUTE_WIRED` 变 `0`；`PathParamRedirect` 不拼 query → `R1_FETCH_USED_ID` 变 `0` |
| R2 | 同上 fetch 桩；入口 `/staff/instrument`（无 query）与 `/staff/instrument/`（空段）；负例组件复刻修前 effect（`if (!id) return` 且 loading 恒 true） | `render(<MemoryRouter initialEntries={['/staff/instrument']}>…)` 与 `render(<MemoryRouter initialEntries={['/staff/instrument/']}>…)` | `docs/evidence/3389/R2-missing-id.txt` | 见 Assertions R2 | 恢复修前 `if (!id) return` → `R2_NO_SPINNER` 变 `0`、`R2_EMPTY_ID_TERMINAL` 变 `0`；负例组件不再转圈（判据失效）→ `R2_NAIVE_SPINNER_RED` 变 `0` |
| R3 | 同上 fetch 桩；入口 `/staff/instrument?id=inst-1`；路由表由 `discoverH5Routes()` 解析真实 `App-H5.jsx` | `render(<MemoryRouter initialEntries={['/staff/instrument?id=inst-1']}>…)` + `discoverH5Routes()` | `docs/evidence/3389/R3-query-form.txt` | 见 Assertions R3 | canonical 路由被误改成 `PathParamRedirect`（会造成自跳循环）→ `R3_CANONICAL_NOT_REDIRECT` 变 `0`；`/staff/instrument/new` 接线被改/被 `:id` 抢占 → `R3_NEW_ROUTE_IS_FORM` 变 `0`；query 形态取不到 id → `R3_QUERY_FORM_LOADS` 变 `0` |
| R4 | 修后 fix commit 工作树 + Node 22；`App-H5.jsx`、`routes/PathParamRedirect.jsx`、`pages/StaffInstrumentDetail.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3389/R4-eslint.txt` | 见 Assertions R4 | 漏 import / 未定义变量 → `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 2 文件 → `R4_ESLINT_FILES` 变 `2` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3389/R5-h5-build.txt` | 见 Assertions R5 | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；用 Node 24 构建 → 失败（须 Node 22） |
| R6 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含新增 R1/R2/R3 用例） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3389/R6-smoke.txt` | 见 Assertions R6 | 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` |
| R7 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 | `docs/evidence/3389/R7-weapp-probe.txt` | 见 Assertions R7 | weapp 可达路径引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；页面未进构建（`dist-weapp/pages-weapp/staff-instrument-detail/index.js` 缺失）→ `R7_WEAPP_PAGE_BUNDLE` 变 `0` |

### Assertions

- **R1**：`R1_ROUTE_WIRED=1`、`R1_FETCH_USED_ID=1`、`R1_DETAIL_RENDERED=1`、`R1_NAIVE_PATH_FORM_RED=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的数据**——`/api/instruments/inst-1` 被真实请求且 DOM 中出现夹具 `sn`（`32143124153`），不是源码变量名。
  - `R1_ROUTE_WIRED`：`discoverH5Routes()` 中 `path === '/staff/instrument/:id'` 的组件名必须是 `PathParamRedirect`（接线来自真实 `App-H5.jsx`）。
  - 可假性：同文件内「修前形态」（`:id` 直接挂 `StaffInstrumentDetail`）在 `/staff/instrument/inst-1` 下必须 0 次业务请求且无 `sn` 文本 → 证明 R1 不是恒真断言。
- **R2**：`R2_EMPTY_ID_TERMINAL=1`、`R2_NO_SPINNER=1`、`R2_TRAILING_SLASH_TERMINAL=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0`。
  - `R2_NO_SPINNER`：两个入口在 `waitFor` 稳定后 DOM 内不得出现「加载中」。
  - `R2_EMPTY_ID_TERMINAL` / `R2_TRAILING_SLASH_TERMINAL`：分别断言两入口出现「乐器不存在」（复用 `:218-221` 既有终止态）。
  - 可假性：负例组件复刻修前 effect（`if (!id) return`）必须仍渲染「加载中」（`R2_NAIVE_SPINNER_RED=1`）。
- **R3**：`R3_QUERY_FORM_LOADS=1`、`R3_CANONICAL_NOT_REDIRECT=1`、`R3_NEW_ROUTE_IS_FORM=1`、`R3_VITEST_EXIT=0`。
  - `R3_CANONICAL_NOT_REDIRECT` / `R3_NEW_ROUTE_IS_FORM` 取 `discoverH5Routes()`：`/staff/instrument` → `StaffInstrumentDetail`，`/staff/instrument/new` → `StaffInstrumentForm`。
- **R4**：`R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=3`。
- **R5**：`R5_H5_BUILD_EXIT=0`。
- **R6**：`R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`。
- **R7**：`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1`。
- **provenance**：7 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3389/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3389/R1-path-param-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3389/R2-missing-id.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3389/R3-query-form.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3389/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3389/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3389/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3389/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3389.sh r1` | `docs/evidence/3389/R1-path-param-render.txt` | exit 0；首行 provenance；单文件 `vitest run -t R1` + `@testing-library/react` `render(` DOM 断言 `R1_ROUTE_WIRED=1`、`R1_FETCH_USED_ID=1`、`R1_DETAIL_RENDERED=1`、`R1_NAIVE_PATH_FORM_RED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_ROUTE_WIRED=1`、`R1_FETCH_USED_ID=1`、`R1_DETAIL_RENDERED=1`、`R1_NAIVE_PATH_FORM_RED=1`、`R1_VITEST_EXIT=0` | 修前形态（`:id` 直挂组件）→ `R1_DETAIL_RENDERED` 变 `0`；接线丢失 → `R1_ROUTE_WIRED` 变 `0`；负例不再判红 → `R1_NAIVE_PATH_FORM_RED` 变 `0` | dev |
| R2 | `bash scripts/verify-3389.sh r2` | `docs/evidence/3389/R2-missing-id.txt` | exit 0；首行 provenance；`vitest run -t R2` + `render(` DOM 断言 `R2_EMPTY_ID_TERMINAL=1`、`R2_NO_SPINNER=1`、`R2_TRAILING_SLASH_TERMINAL=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_EMPTY_ID_TERMINAL=1`、`R2_NO_SPINNER=1`、`R2_TRAILING_SLASH_TERMINAL=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0` | 恢复修前 `if (!id) return` → `R2_NO_SPINNER` 变 `0`；负例不再转圈 → `R2_NAIVE_SPINNER_RED` 变 `0` | dev |
| R3 | `bash scripts/verify-3389.sh r3` | `docs/evidence/3389/R3-query-form.txt` | exit 0；首行 provenance；`vitest run -t R3` + `render(` DOM 断言 + `discoverH5Routes()` 接线断言 `R3_QUERY_FORM_LOADS=1`、`R3_CANONICAL_NOT_REDIRECT=1`、`R3_NEW_ROUTE_IS_FORM=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_QUERY_FORM_LOADS=1`、`R3_CANONICAL_NOT_REDIRECT=1`、`R3_NEW_ROUTE_IS_FORM=1`、`R3_VITEST_EXIT=0` | canonical 路由被改成重定向 → `R3_CANONICAL_NOT_REDIRECT` 变 `0`；`/staff/instrument/new` 接线被改 → `R3_NEW_ROUTE_IS_FORM` 变 `0`；query 形态失效 → `R3_QUERY_FORM_LOADS` 变 `0` | dev |
| R4 | `bash scripts/verify-3389.sh r4` | `docs/evidence/3389/R4-eslint.txt` | exit 0；首行 provenance；三文件 ESLint 退出码与 `no-undef` 命中 `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=3`；末行 `RESULT: PASS` | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=3` | 漏 import → `R4_ESLINT_NO_UNDEF` 非 `0`；少 lint 一文件 → `R4_ESLINT_FILES` 变 `2` | dev |
| R5 | `bash scripts/verify-3389.sh r5` | `docs/evidence/3389/R5-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R5_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R5_H5_BUILD_EXIT=0` | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R6 | `bash scripts/verify-3389.sh r6` | `docs/evidence/3389/R6-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数/失败计数 `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R7 | `bash scripts/verify-3389.sh r7` | `docs/evidence/3389/R7-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 页面产物存在 `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1`；末行 `RESULT: PASS` | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=1` | 引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；页面未进构建 → `R7_WEAPP_PAGE_BUNDLE` 变 `0` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实路由渲染，断言请求与 DOM 文本 |
| R2 | render | 同上，含修前形态负例组件的对照渲染 |
| R3 | render | 同上，外加 `discoverH5Routes()` 接线断言 |
| R4 | build | 改动源文件 ESLint |
| R5 | build | Vite H5 生产构建 |
| R6 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R7 | build | weapp 构建 + wxml 探针 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/index.html`、`Makefile:36` | `main.jsx` import `App-H5.jsx`；`npm run build` 为 Vite 生产构建（**不是** Taro `build:h5`） |
| 路由表 | `frontend-mobile/src/App-H5.jsx:299-302` | `:299` `/staff/instrument/new`、`:301` `/staff/instrument/:id`、`:302` `/staff/instrument` |
| 组件参数读取 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:3`、`:49`、`:60` | 仅 `useSearchParams`；`if (!id) return` → `loading` 恒 true |
| 终止态 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:218-221` | 已有「乐器不存在」，本单复用 |
| 页面数据源 | `GET /api/instruments/:id`、`GET /api/instruments/:id/activity-log`（`bash scripts/api-endpoint-check.sh --extract` 口径：`OK=2 UNKNOWN=0`） | 组件 `:66`/`:96` 处请求；本单不改请求参数 |
| 应用内入口 | `frontend-mobile/src/pages/StaffInstruments.jsx:154` | query 形态，本单不改 |
| weapp 侧 | `frontend-mobile/src/pages-weapp/staff-instrument-detail/index.tsx`、`app.config.ts:40`、`src/stubs/react-router-dom.js:34` | 同一共享 jsx；weapp 参数来自 Taro router；`useParams()` 桩已存在（本单不使用它） |
| 核心文档 | `docs/spec/ui/ui.md:191`、`:223` | 已把 `/staff/instrument/:id` 登记为该页路由 → 保留路由与文档一致 |
| 同类先例 | `frontend-mobile/src/pages/OrderDetail.jsx:96`、`frontend-mobile/src/pages/Renewal.jsx:14` | 已合规的路径参数读取先例（本单不复制其 `useParams` 写法，改在路由层） |
| 同类缺陷面 | `frontend-mobile/src/App-H5.jsx`、#3390 | 其余 7 条路径参数路由已立 #3390（D5） |
| 测试档位 | `frontend-mobile/vitest.config.js`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`routes.js` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装；`discoverH5Routes()` 可解析真实路由表 |
| 既有测试面 | `frontend-mobile/scripts/page-smoke/` | 无 `StaffInstrumentDetail` 用例 → 无既有断言需翻转 |

**差异核对与损坏输入拒绝**

- Issue 正文称「缺陷面 = 直接输入 / 收藏夹 / 外部链接」：本轮 `grep` 复核一致（`frontend-mobile/src` 无 `/staff/instrument/<id>` 形态跳转，唯一入口 `StaffInstruments.jsx:154` 用 query）。
- Issue 正文给的两个方向里，方向 1（删路由）与核心文档 `docs/spec/ui/ui.md:191/223` 冲突且 Issue body 无 `## Core Update` → 按 D1 只走方向 2（保留 + 路由层兼容），并在 **Out of Scope** 明确不删任何路由。
- 夹具必须**有** `sn`，且断言取渲染后的 DOM 文本 + 真实请求 URL；不接受「源码里出现某字符串」这类代理证据。
- R1 必须同时 Stub `/api/instruments/inst-1` **与** `/activity-log`；缺后者会落到 `installFetchMock` 的通用桩 `{list:[]}`，使 `sessions` 分支失真。
- 若实现时发现 `App-H5.jsx` 已删除该路由（与 #3229 并发修改），以本计划 D1 为准回 Architect，不自行改方向。

**工具预检（light 边界）**

- 本轮只读：`gh issue view/create`、`git log/status`、`grep`、`sed`、`sed -n`、`node -e`（仅解析路由表）、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh --check`。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1–R3 只证明路由解析/请求/文本语义，不证明视觉位置；weapp 真机视觉与真机手势不在本单（Out of Scope），weapp 仅 R7 构建 + 产物探针；`discoverH5Routes()` 是正则解析（非 AST），因此接线断言与真实渲染断言成对使用。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 保留 `/staff/instrument/:id` 路由，改用「路由层兼容重定向」而非删除路由 | Architect | 核心文档 `docs/spec/ui/ui.md:191/223` 已登记该路由；Issue body 无 `## Core Update`，删除即核心文档变更；`AGENTS.md` #1674「H5 旧路由保留兼容老链接」 | 若 Owner 要求删除路由 → 需 Owner 在 Issue 补 `## Core Update` 并回 Architect 重写 R1/R3（Files 会变化），Developer 不得自行删 |
| **D2** 兼容实现只落在 H5 路由层（`routes/PathParamRedirect.jsx` + `App-H5.jsx`），共享 `.jsx` 不引入 `useParams` | Architect | `AGENTS.md` #1674 审计清单：共享 `.jsx` 出现 `useParams` → REJECT（weapp 无路径参数）；`App-H5.jsx` 为 H5-only 文件 | 若审计要求在共享 jsx 内读取路径参数 → 回 Architect（会与 #1674 冲突，需 Owner 裁定） |
| **D3** 缺 id 时给 `StaffInstrumentDetail` 终止态（复用既有「乐器不存在」） | Architect | 同一缺陷链（`:60` 早退 → `loading` 恒 true）在无参入口仍存在；复用既有分支，零新增文案 | 若审计认为属扩面 → 回 Architect 拆 Follow-up；不得把「永久加载」写成人工待办 |
| **D4** `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `scope:mobile` | Architect | 三标签只标注状态/领域，不派生检查模块 | 已登记 |
| **D5** 其余 7 条同类路径参数路由**不在本单修**，已立 #3390（`status:todo`）承接，复用本单 `PathParamRedirect` foundation | Architect | 修全部需逐路由 fixture（7 条矩阵行 + 7 份证据），超出单 Issue 面；deferral-must-land 要求同日立项 | 若审计要求本单一次修完 → 回 Architect 重新拆分/扩矩阵，Developer 不得静默扩面 |
| **D6** weapp 仅做构建 + 产物探针，不做真机 | Architect | 本单不改 weapp 参数形态；共享 jsx 只改 effect 早退（无平台 API） | 记录为 RISK 而非 PASS：weapp 真机属 Out of Scope |
| **D7** 不改 `docs/spec/ui/ui.md` | Architect | 路由集合零增删（保持 `:id` 与 query 双形态），文档描述在修复后成立；`## Core Documents` 其余项（`AGENTS.md`/`features.md`/`api.md`/`permissions.md`/`account-lifecycle.md`/`weapp.md`/`wechat-login.md`/`media_directory.md`/`wechat-pay-integration.md`/`h5-weapp-differences.md`）不涉及本改动的可接受差异判定（`h5-weapp-differences.md` 无需新增条目：weapp 侧参数形态与环境均未变化） | 若审计认定需在 ui.md 记录「路径参数兼容层」→ 回 Architect 扩 Files 并补 `## Core Update` |
| **D8** 7 行证据全部由 `scripts/verify-3389.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3389` | 缺行/改名 → plan-lint / P12 判红 |
| **D9** 不改 `#3229` 正在改的标题绑定行（`:245` 附近） | Architect | 本单只改 `:60`（effect 早退）；标题字段由 #3229 处理，避免同文件冲突 | 冲突时以先合入者为准 rebase，禁止把标题改造并入本单 |
| **D10** H5 证据用 Vite `npm run build`，不跑 Taro `build:h5` | Architect | `App-H5.jsx` 只在 Vite 产出中（`main.jsx` 入口）；共享 jsx 的 Taro 侧编译由 R7 `build:weapp` 覆盖 | 若审计要求 `build:h5` → 回 Architect 追加行（不改 Files 结论） |

## Out of Scope

- **其余 7 条同类路径参数路由**（`/content/:key`、`/checkout/:id`、`/receive/:orderId`、`/return/:orderId`、`/messages/:id`、`/staff/receiving/:orderId`、`/return-settlement/:orderId`）：由 **#3390** 承接（D5）。
- **不删除任何已注册路由**：与核心文档 `docs/spec/ui/ui.md:191/223` 一致（D1）；删除属核心文档变更，需另立单附 `## Core Update`。
- **不改应用内既有 query 跳转形态**：`StaffInstruments.jsx:154` 保持 `?id=`。
- **后端零改动**：不改 `backend/**`、不改 `GET /api/instruments/:id` 响应字段、不改 DB 结构/迁移。
- **weapp 真机视觉/手势**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 页面产物存在（D6）。
- **`docs/spec/ui/ui.md` 不改**（D7）。
- **不改验收工具/规则**：`scripts/plan-lint.sh`（opencode 侧）、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff。
- **不新增页面/依赖/页面注册**：`app.config.ts`、`package.json`、`pages-weapp/**` 零改动；新增的 `src/routes/PathParamRedirect.jsx` 是路由基础设施（非页面），只被 `App-H5.jsx` 引用。

## Files（变更文件清单）

- `frontend-mobile/src/routes/PathParamRedirect.jsx`
- `frontend-mobile/src/App-H5.jsx`
- `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`
- `frontend-mobile/scripts/page-smoke/staff-instrument-path-param-3389.test.jsx`
- `scripts/verify-3389.sh`
- `docs/evidence/3389/plan.md`
- `docs/evidence/3389/evidence.json`
- `docs/evidence/3389/pre-ready-3389.json`
- `docs/evidence/3389/R1-path-param-render.txt`
- `docs/evidence/3389/R2-missing-id.txt`
- `docs/evidence/3389/R3-query-form.txt`
- `docs/evidence/3389/R4-eslint.txt`
- `docs/evidence/3389/R5-h5-build.txt`
- `docs/evidence/3389/R6-smoke.txt`
- `docs/evidence/3389/R7-weapp-probe.txt`

### Workload

- Size: S
- Basis: 3 个产品源文件（1 个新增路由兼容组件 + 2 处接线/早退改动）+ 1 个新增 jsdom 用例文件 + 1 个证据 runner；7 条证据行（3 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建+探针）；无 migration / 无 API / 无 DB / 无跨仓依赖
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*

