## Accepted Plan (Rev 1)

Issue: #3697 — [Task] Fix stale repair service detail after quote acceptance
Checks-Index: v1

Tags: bug, code:js, ui, doc

> **selector（唯一权威）**：`bash scripts/select-checks.sh --tags "bug,code:js,ui,doc,status:todo" --files "frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx,frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx,scripts/verify-3697.sh,docs/spec/ui/ui.md,docs/cases/repair-service.md,docs/evidence/3697/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`eslint`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **frontend-diag 应用**：本单不是 Console 运行时错误（无 `ReferenceError`/`TypeError`/白屏），根因已由源码定位为「详情页仅挂载时拉取，返回页面栈不重新加载」；不新增 `console.log`/`alert` 诊断代码，`diag-feasibility` 仅按内联最小步骤核对（无 console 诊断改动）。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §3.25（维修服务页组；当前未写详情页再次显示刷新）、`docs/cases/repair-service.md` RS-03/RS-12（支付落地与详情动作；当前未写从支付页返回刷新）、`docs/spec/api/api.md`（本单不改 API 契约）、`docs/spec/features.md`（无相关条目）、`docs/cases/h5-weapp-differences.md` A5（生命周期刷新机制差异已登记：H5 `visibilitychange`/`pageshow`，weapp `useDidShow`，要求「何时刷新」语义等价）。本单按 `[Core Update Required]` 处理：先补 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md`，再改代码；不改 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）与 `docs/cases/h5-weapp-differences.md`（A5 已覆盖，无新增可接受差异）。

## 0. 现状与根因（只读核对，baseline `origin/develop` `1e0bdf96f`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `RepairServiceDetail` 只在组件挂载时拉取详情：`useEffect(() => { loadDetail() }, [])`；页面没有 `useDidShow` / 页面再次显示刷新 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:125-139,222` | weapp 从详情 `Taro.navigateTo` 支付页后，用户返回页面栈时旧页面实例不卸载，`useEffect(..., [])` 不重跑；H5 bfcache / 标签页切回同样可能保留旧状态。详情仍为 `pending_payment + quote_status=pending`，报价卡继续渲染「拒绝报价」 |
| F2 | 报价卡按 `rr.status === 'pending_payment'` 且 `rr.quote_status === 'pending'` 渲染「接受报价并支付 / 拒绝报价」；`quote_status === 'accepted'` 时渲染「去支付」，不再渲染「拒绝报价」 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:708-746` | 后端接受报价后 `quote_status` 已是 `accepted`，只要详情重新拉取，UI 即切换为已接受待支付；无需修改报价卡条件 |
| F3 | 后端 `AcceptQuote` 已把 `quote_status` 更新为 `accepted`；`DeclineQuote` 仅允许 `pending_payment + quote_status=pending`，否则返回 409「没有可拒绝的待处理报价」 | `backend/handlers/repair_service.go:1223-1251,1263-1297` | 预生产日志中 `/accept` 成功后 `/quote/decline` 409 属陈旧前端按钮触发；后端契约正确，本单不改后端/API |
| F4 | platform 已提供跨端 `useDidShow`：H5 `browser.js` = 首次挂载 + `pageshow(persisted)` + `visibilitychange(visible)`；weapp `index.weapp.js` = `Taro.useDidShow`（`onShow`） | `frontend-mobile/src/platform/browser.js:6-25`；`frontend-mobile/src/platform/index.weapp.js:14` | 复用 #2267/#3109/#3530 已沉淀的平台钩子；必须从 `../platform` 导入，禁止从 `@tarojs/taro` 命名导入（H5 运行时无该命名导出，#3530 教训） |
| F5 | 现有测试 `#3661` 的 `submitShip` 用例断言挂载后详情 GET 恰为 1 次（确认前不重新拉取） | `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx:157-197` | 用 `useDidShow` 替换挂载 `useEffect` 后首次挂载仍只发 1 次 GET（不能保留两个 effect 造成双请求）；既有 3661 回归必须保持通过 |
| F6 | 现有维修服务详情相关测试（3657/3661/3673/3677/3680/3689/3622/3662/3681）均未 mock platform（走真实 `browser.js`），也未触发页面再次显示事件 | `frontend-mobile/scripts/page-smoke/repair-service-*.test.jsx` | 新增 H5（真实 `browser.js` + `visibilitychange` / `pageshow persisted`）与 weapp（mock `platform/index.weapp` + `Taro.__fireDidShow()`）两类真实 render 回归；既有测试在 R2 全量回归 |
| F7 | 现有 `docs/spec/ui/ui.md` §3.25、`docs/cases/repair-service.md` RS-03 未记录「接受报价后从支付页返回详情刷新」口径 | `docs/spec/ui/ui.md:3626-3642`；`docs/cases/repair-service.md:101-118` | Core Update：补充详情页再次显示刷新与陈旧按钮不再出现的契约，避免文档与行为漂移 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 接受报价后返回详情页仍显示旧的「拒绝报价」，点击触发 409 | `RepairServiceDetail.jsx` 用 platform `useDidShow` 替换挂载-only `useEffect`：`useDidShow(() => { setLoading(true); loadDetail() })`；再次显示时重新 `GET /api/user/repair-services/:id`，刷新期间显示加载态（避免旧「拒绝报价」可点击），返回后按 `quote_status=accepted` 渲染「去支付」且不再显示「拒绝报价」 |
| 2. 从待处理报价页直接拒绝报价流程保持正常 | 不改 `submitDecline` / 后端 `DeclineQuote`；新增 H5 直接拒绝 render 用例（点「拒绝报价」→ 选理由 → 确认 → POST `/api/user/repair-services/:id/quote/decline` body 正确且跳 `/my-repairs`），并跑既有 `#3661` / `#3657` 回归 |
| 3. H5 与 weapp 两端都要覆盖（共享 `.jsx` + 平台生命周期语义等价） | 从 `../platform` 导入 `useDidShow`（H5 `visibilitychange`/`pageshow(persisted)`，weapp `Taro.useDidShow`/`onShow`）；新增 H5 与 weapp 两个 render 测试文件，均验证首次挂载仅 1 次 GET、再次显示触发第 2 次 GET 并切换状态 |
| 4. 补测试并防止旧实现回归 | R1 覆盖 H5 可见性/pageshow 刷新、weapp `__fireDidShow` 刷新、直接拒绝回归、源码导入来源检查与可证伪负例（dispatch/fire 前旧「拒绝报价」仍可见且 GET=1）；R2 跑 ESLint + 维修服务全量定向 render 回归 + fresh build:h5/build:weapp + wxml 原生 HTML 探针；R3 文档静态断言 |

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.25 | 只写详情页动作与报价/拒绝按钮，未写页面再次显示刷新 | 增加 #3697 条目：详情页通过 platform `useDidShow` 在首次挂载及每次再次显示（weapp `onShow`；H5 `visibilitychange` 可见 / `pageshow(persisted)`）重新拉取 `GET /api/user/repair-services/:id`；刷新期间加载态避免旧按钮可点击；接受报价后返回显示已接受/待支付（「去支付」），不再显示「拒绝报价」；初次挂载仅 1 次 GET；直接拒绝流程不变 | 核心 UI 文档必须记录详情页刷新语义，防止旧「拒绝报价」状态回退 |
| `docs/cases/repair-service.md` RS-03 | 记录接受报价/支付落地/拒绝报价，未写从支付页返回详情刷新 | 增加 #3697 条目：接受报价后从支付页返回维修服务详情页（weapp 返回栈 / H5 切回前台或 bfcache）必须重新拉取详情；`quote_status=accepted` 且待支付时显示「去支付」，不再显示「拒绝报价」，避免点击旧按钮触发 409「没有可拒绝的待处理报价」；直接拒绝待处理报价流程保持正常 | 用例文档与 UI/接口行为同步，避免陈旧按钮口径再次被当作已实现 |

> `docs/cases/h5-weapp-differences.md` A5 已登记生命周期刷新机制差异（H5 `visibilitychange`/路由/轮询 vs weapp `useDidShow`，要求「何时刷新」语义等价）；本单通过共享 platform `useDidShow` 达成两端等价，不新增差异条目，不改该文件。`docs/spec/api/api.md` 无 API 契约变更不改；`docs/spec/features.md`、`docs/spec/permissions.md` 无相关条目不改；`docs/topics/iam/iam.md` 为外部 symlink 不改。

## 1. 实现设计（实现前锁定）

### 1.1 共享详情页再次显示刷新（`frontend-mobile/src/pages/RepairServiceDetail.jsx`，H5 + weapp）

- 平台导入：将 `import { dialog, env, getInputValue, toWeappRoute, uploadFile as uploadFileApi } from '../platform'` 扩展为同时导入 `useDidShow`（保持从 `../platform` 导入，禁止从 `@tarojs/taro` 导入 `useDidShow`）。
- 将 `useEffect(() => { loadDetail() }, [])`（约 L222）替换为：
  ```jsx
  useDidShow(() => {
    setLoading(true)
    loadDetail()
  })
  ```
  - 初次挂载：`loading` 初始即为 `true`；`useDidShow` 的 H5 实现与 weapp `Taro.useDidShow` 都在首次显示时执行回调，因此仍只发 1 次 GET（满足既有 #3661 断言），不保留原挂载 `useEffect` 以免双请求。
  - 再次显示：weapp 从支付页 `navigateBack` 回到页面栈时触发 `onShow`；H5 `pageshow(persisted)` / `visibilitychange` 可见时触发；回调先 `setLoading(true)` 隐藏旧操作区（防止旧「拒绝报价」在请求期间可点击），再 `loadDetail()` 重新拉取 `GET /api/user/repair-services/:id`，成功后 `setDetail` 覆盖状态，`loading=false` 渲染最新报价卡。
  - `loadDetail` 的 `orderId` 冻结逻辑、`setLoading(false)` 收尾、错误 `dialog.alert` 行为保持不变；其他 action 成功后直接调用 `loadDetail()` 的路径保持不变（不改变它们的 loading 语义）。
  - 不改报价卡渲染条件（`rr.status === 'pending_payment' && rr.quote_status === 'pending'` 才显示「拒绝报价」；`quote_status === 'accepted'` 显示「去支付」），不改 `submitDecline` / 后端 / 路由 / 其他面板。
  - 不新增原生 HTML 标签、不改样式/布局、不改 `useEffect` 的其他调用点（retFeeYuan 初始化、orderId 同步等保留）。

### 1.2 测试：H5 真实平台层（新增 `frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx`）

- vitest + jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `waitFor` / `screen`；**不 mock `../../src/platform`**（走真实 `src/platform/index.js → browser.js` 的 `useDidShow`）；stub `global.fetch` 返回可变详情夹具；`dialog.alert` mock resolved。
- 公共夹具：`REPAIR_ID='repair-3697-h5'`；`customerToken()`；初始详情 `repair_code='R3697H'`、`status='pending_payment'`、`quote_status='pending'`、`quote_repair_cents=20000`、`quote_material_cents=0`、`quote_logistics_cents=8000`、`payments` 默认 0；`GET /api/user/repair-services/:id`（测试按 REPAIR_ID 拼接）返回当前 `state.repair`；记录 `gets` 次数；`MemoryRouter` 路由 `/repair-service-detail?order_id=...` 与 `/my-repairs`（`LocationProbe` 记录 `pathname`）。
- 用例 1（`visibilitychange` 刷新）：render 后等待「拒绝报价」可见，断言 `gets === 1` → `H5_MOUNT_GET_ONCE=1`；断言初始旧状态仍可见且仅 1 次 GET（旧仅挂载实现不会自动刷新）→ `NEGATIVE_MOUNT_ONLY_STALE=1`；把 `state.repair.quote_status` 改为 `'accepted'`；确保 `document.visibilityState === 'visible'`（必要时 defineProperty 并在 finally 恢复），`act` 内 `document.dispatchEvent(new Event('visibilitychange'))`；等待 `gets >= 2`、`screen.queryByText('拒绝报价') === null`、`screen.queryByText('去支付')` 可见且页面含「待支付」→ 输出 `H5_VISIBILITY_REFRESH=1`、`H5_STALE_REJECT_GONE=1`、`H5_ACCEPTED_PAY_VISIBLE=1`。
- 用例 2（`pageshow(persisted=true)` 刷新）：同样从 pending 夹具开始，改为 `new Event('pageshow')` 并定义 `persisted=true` 后 dispatch；等待 `gets >= 2`、拒绝按钮消失、去支付可见 → 输出 `H5_PAGESHOW_REFRESH=1`。
- 用例 3（直接拒绝报价回归）：初始 pending 夹具；点击「拒绝报价」→ 弹层选择「太贵了」→ 点击「确认拒绝报价」；fetch stub 对 `POST /api/user/repair-services/:id/quote/decline` 记录 body 并返回 `{code:20000,data:{}}`；等待 POST 发生且 body `{reason:'too_expensive',note:''}`、`dialog.alert` 被调用、`landing.path === '/my-repairs'` → 输出 `H5_DIRECT_DECLINE_OK=1`、`H5_DIRECT_DECLINE_POST_OK=1`。
- `afterEach`：`cleanup()` + `vi.unstubAllGlobals()` + `vi.restoreAllMocks()`；所有 `getByText/queryByText` 用用户面中文文案，不读取实现内部变量。

### 1.3 测试：weapp 平台层（新增 `frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx`）

- 形态：`vi.mock('../../src/platform', async () => { const actual = await import('../../src/platform/index.weapp'); return { ...actual, dialog: { ...actual.dialog, alert: vi.fn().mockResolvedValue(undefined), toast: vi.fn() } } })`（与 #3109 weapp 用例同口径）；`@tarojs/taro` 由 `vitest.config.js` 别名指向 `scripts/page-smoke/taro-stub.js`，使用 `Taro.__fireDidShow()` 模拟原生 `onShow`；`Taro.request` 用 `vi.spyOn(Taro, 'request').mockImplementation(...)` 返回可变详情夹具（`GET /api/user/repair-services/:id`，测试按 REPAIR_ID 拼接），记录 `gets`；不依赖 `global.fetch`（weapp 请求走 `Taro.request`）。
- 夹具：`REPAIR_ID='repair-3697-weapp'`；`customerToken()` 写入 localStorage；初始 pending 详情；render `RepairServiceDetail`（`MemoryRouter` 路由同上）。
- 用例 1（onShow 刷新）：等待「拒绝报价」可见，断言 `gets === 1` → `WEAPP_MOUNT_GET_ONCE=1`；将夹具 `quote_status` 改为 `'accepted'`；调用 `Taro.__fireDidShow()`；等待 `gets >= 2`、拒绝按钮消失、`去支付` 可见 → 输出 `WEAPP_DIDSHOW_REFRESH=1`、`WEAPP_STALE_REJECT_GONE=1`、`WEAPP_ACCEPTED_PAY_VISIBLE=1`。
- 用例 2（源码导入来源静态断言）：读取 `frontend-mobile/src/pages/RepairServiceDetail.jsx`，断言 `from '../platform'` 导入行含 `useDidShow`（`PLATFORM_IMPORT_USE_DIDSHOW=1`），`from '@tarojs/taro'` 导入行不含 `useDidShow`（`TARO_IMPORT_NO_DIDSHOW=1`）；同时断言 `useDidShow(() =>` 与 `loadDetail()` 调用存在（可由文本匹配或行为测试覆盖，不引入死代码）。
- `afterEach`：`cleanup()` + `vi.restoreAllMocks()` + `vi.unstubAllGlobals()`；`Taro.__fireDidShow()` 只在测试中调用一次/用例。

### 1.4 文档（Core Update，先文档后代码）

- 按 `## Core Update` 表格更新 `docs/spec/ui/ui.md` §3.25 与 `docs/cases/repair-service.md` RS-03；不改 `docs/cases/h5-weapp-differences.md`（A5 已覆盖）、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`。

### 1.5 证据 runner（新增 `scripts/verify-3697.sh`）

- 结构复用 `scripts/verify-3689.sh` / `scripts/verify-3679.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3697`；末行 `verify_lib_finish 3697`；`verify_lib_dirty` 排除 `docs/evidence/3697` 与 `tmp`；支持 `r1` / `r2` / `r3` / `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 缺失/依赖缺失 exit 2 不得 PASS；每个合同 token 做 `expect`，不符则该行失败并最终输出 `RESULT: FAIL`。
  - `r1`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx`；提取并校验 `H5_VISIBILITY_REFRESH`、`H5_PAGESHOW_REFRESH`、`H5_MOUNT_GET_ONCE`、`H5_STALE_REJECT_GONE`、`H5_ACCEPTED_PAY_VISIBLE`、`H5_DIRECT_DECLINE_OK`、`H5_DIRECT_DECLINE_POST_OK`、`WEAPP_DIDSHOW_REFRESH`、`WEAPP_MOUNT_GET_ONCE`、`WEAPP_STALE_REJECT_GONE`、`WEAPP_ACCEPTED_PAY_VISIBLE`、`PLATFORM_IMPORT_USE_DIDSHOW`、`TARO_IMPORT_NO_DIDSHOW`、`NEGATIVE_MOUNT_ONLY_STALE` 均期望 `1`；按 vitest 退出码输出 `REFRESH_RENDER_TEST_EXIT=0`；写 `docs/evidence/3697/R1-mobile-detail-refresh-render.txt`。
  - `r2`：Node 22 `cd frontend-mobile && ./node_modules/.bin/eslint --no-ignore -f json -o <tmp-json> src/pages/RepairServiceDetail.jsx`，统计 `no-undef` 数；输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`；定向 vitest 回归（真实 `render(`）：`repair-service-detail-refresh-h5-3697.test.jsx`、`repair-service-detail-refresh-weapp-3697.test.jsx`、`repair-service-detail-3661.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-return-entry-3689.test.jsx`、`repair-service-complete-photo-3673.test.jsx`、`repair-service-paid-coupon-3677.test.jsx`、`repair-service-timeline-labels-3680.test.jsx`、`repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx`、`repair-service-adjust-baseline-3681.test.jsx`；输出 `MOBILE_REGRESSION_EXIT=0`；`rm -rf dist-h5 dist-weapp` 后 `npm run build:h5`（`MOBILE_H5_BUILD_EXIT=0`）、`npm run build:weapp`（`MOBILE_WEAPP_BUILD_EXIT=0`）；wxml 原生 HTML 探针计数必须 0（`WEAPP_RAW_HTML_COUNT=0`）；写 `docs/evidence/3697/R2-regression-build.txt`。
  - `r3`：文档静态断言（`grep -Fq`）：`docs/spec/ui/ui.md` 含 `#3697`、`useDidShow`、`去支付`、`拒绝报价`、`再次显示`（`DOC_UI_DETAIL_RESUME_REFRESH=1`）；`docs/cases/repair-service.md` 含 `#3697`、`再次显示`、`重新拉取`、`拒绝报价`、`去支付`（`DOC_CASE_REPAIR_ACCEPT_REFRESH=1`）；`DOCS_CHECK_EXIT=0`；写 `docs/evidence/3697/R3-docs-sync.txt`。
- `/work` 在 fix commit 后于干净 worktree 运行 `bash scripts/verify-3697.sh all` 刷新 R1–R3，生成 `docs/evidence/3697/plan.md`、`docs/evidence/3697/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3697/pre-ready-3697.json`（`pre-ready-check.sh` 持久 gate 报告）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 维修服务详情页再次显示刷新：H5 visibilitychange / pageshow persisted 与 weapp onShow 均重新拉取详情，旧「拒绝报价」消失并显示「去支付」；初次挂载仅 1 次 GET；直接拒绝报价回归；platform 导入来源与可证伪负例 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx`、`scripts/verify-3697.sh` | `bash scripts/verify-3697.sh r1`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen`；H5 真实 platform/browser.js；weapp mock platform/index.weapp + `Taro.__fireDidShow()`） | 初始详情 `pending_payment + quote_status=pending`；夹具切到 `quote_status=accepted` 后触发 visibilitychange / pageshow(persisted) / `Taro.__fireDidShow()`；直接拒绝 pending 报价 | mobile H5 + weapp 共享 `.jsx`（jsdom 真实 DOM 渲染） | 初始「拒绝报价」可见且 GET=1（`H5_MOUNT_GET_ONCE=1`、`WEAPP_MOUNT_GET_ONCE=1`、`NEGATIVE_MOUNT_ONLY_STALE=1`）；触发后 GET≥2、拒绝按钮消失、去支付可见（`H5_VISIBILITY_REFRESH=1`、`H5_PAGESHOW_REFRESH=1`、`H5_STALE_REJECT_GONE=1`、`H5_ACCEPTED_PAY_VISIBLE=1`、`WEAPP_DIDSHOW_REFRESH=1`、`WEAPP_STALE_REJECT_GONE=1`、`WEAPP_ACCEPTED_PAY_VISIBLE=1`）；直接拒绝 POST 正确并跳 `/my-repairs`（`H5_DIRECT_DECLINE_OK=1`、`H5_DIRECT_DECLINE_POST_OK=1`）；导入来源（`PLATFORM_IMPORT_USE_DIDSHOW=1`、`TARO_IMPORT_NO_DIDSHOW=1`）；`REFRESH_RENDER_TEST_EXIT=0` | `bash scripts/verify-3697.sh r1` → `docs/evidence/3697/R1-mobile-detail-refresh-render.txt` |
| R2 移动端回归与双端构建：变更源文件 ESLint `no-undef=0`；维修服务详情相关定向 vitest render 回归全部通过（含既有 #3661 挂载 GET=1、#3657/#3673/#3677/#3680/#3689/#3622/#3662/#3681）；fresh `build:h5`/`build:weapp` 通过；weapp wxml 不含原生 HTML 交互/媒体标签 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx`、`scripts/verify-3697.sh` | `bash scripts/verify-3697.sh r2`（Node 22：ESLint JSON 统计 `no-undef` + 11 个维修服务定向 vitest render 回归 + fresh `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用；无原生 HTML 新增 | mobile H5 构建产物 + weapp 构建产物（DOM render 回归） | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0`；负例：任一 ESLint/回归/构建非 0、`no-undef>0`、`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签即 FAIL | `bash scripts/verify-3697.sh r2` → `docs/evidence/3697/R2-regression-build.txt` |
| R3 核心/案例文档同步：ui.md 详情页再次显示刷新口径、repair-service.md 接受报价后返回详情刷新口径 | `docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`scripts/verify-3697.sh` | `bash scripts/verify-3697.sh r3`（grep 静态断言） | fix commit 后文档文本 | docs 静态 | `DOC_UI_DETAIL_RESUME_REFRESH=1` `DOC_CASE_REPAIR_ACCEPT_REFRESH=1` `DOCS_CHECK_EXIT=0` | `bash scripts/verify-3697.sh r3` → `docs/evidence/3697/R3-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 断言 H5 真实 platform/browser.js 与 weapp mock platform/index.weapp 的再次显示刷新、初始 GET=1、直接拒绝与源码导入来源 + 可证伪负例 |
| R2 | command+render | ESLint 变更源文件 + 11 个维修服务定向 vitest render 回归 + fresh H5/weapp 构建 + wxml 原生标签探针 |
| R3 | static+command | 两份文档静态契约断言（ui.md/repair-service.md） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 顾客 `customerToken()`；详情初始 `repair_code=R3697H/R3697W`、`status='pending_payment'`、`quote_status='pending'`、金额 20000/0/8000；随后夹具切为 `quote_status='accepted'`；H5 触发 `visibilitychange(visible)` / `pageshow(persisted=true)`；weapp 触发 `Taro.__fireDidShow()`；直接拒绝夹具选择理由「太贵了」 | H5 真实 `src/platform/browser.js` `useDidShow` + `RepairServiceDetail`（`MemoryRouter /repair-service-detail?order_id=...`）；weapp mock `src/platform/index.weapp` + `Taro.__fireDidShow()`；runner `bash scripts/verify-3697.sh r1` | `docs/evidence/3697/R1-mobile-detail-refresh-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`REFRESH_RENDER_TEST_EXIT=0` `H5_VISIBILITY_REFRESH=1` `H5_PAGESHOW_REFRESH=1` `H5_MOUNT_GET_ONCE=1` `H5_STALE_REJECT_GONE=1` `H5_ACCEPTED_PAY_VISIBLE=1` `H5_DIRECT_DECLINE_OK=1` `H5_DIRECT_DECLINE_POST_OK=1` `WEAPP_DIDSHOW_REFRESH=1` `WEAPP_MOUNT_GET_ONCE=1` `WEAPP_STALE_REJECT_GONE=1` `WEAPP_ACCEPTED_PAY_VISIBLE=1` `PLATFORM_IMPORT_USE_DIDSHOW=1` `TARO_IMPORT_NO_DIDSHOW=1` `NEGATIVE_MOUNT_ONLY_STALE=1` | 仍仅挂载拉取（未触发页面显示事件时/修复后无 useDidShow）→ GET 仍为 1、拒绝按钮仍在、`H5_VISIBILITY_REFRESH=0`/`WEAPP_DIDSHOW_REFRESH=0`；从 `@tarojs/taro` 导入 `useDidShow` → `PLATFORM_IMPORT_USE_DIDSHOW=0`/`TARO_IMPORT_NO_DIDSHOW=0`；初次挂载双请求 → `H5_MOUNT_GET_ONCE=0`；刷新后仍显示拒绝报价 → `*_STALE_REJECT_GONE=0`；去支付不可见 → `*_ACCEPTED_PAY_VISIBLE=0`；直接拒绝失败或 POST body 错 → `H5_DIRECT_DECLINE_*` 为 0；vitest 非 0 → `REFRESH_RENDER_TEST_EXIT=1` |
| R2 | fix commit 后干净工作树；Node 22；变更源文件 `RepairServiceDetail.jsx`；11 个维修服务定向 page-smoke 测试；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3697.sh r2`（ESLint JSON 统计 `no-undef` + 定向 vitest render 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep） | `docs/evidence/3697/R2-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 |
| R3 | fix commit 后两份文档文本；ui.md §3.25、repair-service.md RS-03 | `bash scripts/verify-3697.sh r3`（grep 静态断言） | `docs/evidence/3697/R3-docs-sync.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_DETAIL_RESUME_REFRESH=1` `DOC_CASE_REPAIR_ACCEPT_REFRESH=1` `DOCS_CHECK_EXIT=0` | ui.md/cases 缺 #3697 刷新口径或未说明旧拒绝按钮不再出现；任一 token 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3697`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 15 个 token；R2 6 个 token；R3 3 个 token）。
- ID set：R1 tokens = `REFRESH_RENDER_TEST_EXIT`、`H5_VISIBILITY_REFRESH`、`H5_PAGESHOW_REFRESH`、`H5_MOUNT_GET_ONCE`、`H5_STALE_REJECT_GONE`、`H5_ACCEPTED_PAY_VISIBLE`、`H5_DIRECT_DECLINE_OK`、`H5_DIRECT_DECLINE_POST_OK`、`WEAPP_DIDSHOW_REFRESH`、`WEAPP_MOUNT_GET_ONCE`、`WEAPP_STALE_REJECT_GONE`、`WEAPP_ACCEPTED_PAY_VISIBLE`、`PLATFORM_IMPORT_USE_DIDSHOW`、`TARO_IMPORT_NO_DIDSHOW`、`NEGATIVE_MOUNT_ONLY_STALE`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`；R3 tokens = `DOC_UI_DETAIL_RESUME_REFRESH`、`DOC_CASE_REPAIR_ACCEPT_REFRESH`、`DOCS_CHECK_EXIT`。
- language：用户面中文文案逐字断言「拒绝报价」「去支付」「待支付」「确认拒绝报价」「太贵了」；文档断言使用原词 `#3697`、`useDidShow`、`再次显示`、`重新拉取`、`去支付`、`拒绝报价`、`visibilitychange`。
- derived values：初始 GET 计数精确 1；再次显示后 GET 计数 `>=2`；`quote_status` 从 `pending` 切 `accepted` 后「拒绝报价」消失且「去支付」可见；直接拒绝 POST body `reason=too_expensive`、`note=''`；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：H5 与 weapp 用例均先断言旧 pending 状态（「拒绝报价」可见）再触发再次显示事件并断言刷新后的 accepted 状态（「去支付」可见）；直接拒绝用例先弹层再 POST 再跳 `/my-repairs`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3697` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3697/R1-mobile-detail-refresh-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3697/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3697/R3-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3697.sh r1` | `docs/evidence/3697/R1-mobile-detail-refresh-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REFRESH_RENDER_TEST_EXIT=0` `H5_VISIBILITY_REFRESH=1` `H5_PAGESHOW_REFRESH=1` `H5_MOUNT_GET_ONCE=1` `H5_STALE_REJECT_GONE=1` `H5_ACCEPTED_PAY_VISIBLE=1` `H5_DIRECT_DECLINE_OK=1` `H5_DIRECT_DECLINE_POST_OK=1` `WEAPP_DIDSHOW_REFRESH=1` `WEAPP_MOUNT_GET_ONCE=1` `WEAPP_STALE_REJECT_GONE=1` `WEAPP_ACCEPTED_PAY_VISIBLE=1` `PLATFORM_IMPORT_USE_DIDSHOW=1` `TARO_IMPORT_NO_DIDSHOW=1` `NEGATIVE_MOUNT_ONLY_STALE=1` | 同左 | 仍仅挂载拉取（未触发页面显示事件/修复后无 useDidShow）→ GET 仍为 1、拒绝按钮仍在；从 `@tarojs/taro` 导入 `useDidShow`；初次挂载双请求；刷新后仍显示拒绝报价；去支付不可见；直接拒绝失败或 POST body 错；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3697.sh r2` | `docs/evidence/3697/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 | dev |
| R3 | `bash scripts/verify-3697.sh r3` | `docs/evidence/3697/R3-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_DETAIL_RESUME_REFRESH=1` `DOC_CASE_REPAIR_ACCEPT_REFRESH=1` `DOCS_CHECK_EXIT=0` | 同左 | ui.md/cases 缺 #3697 刷新口径或未说明旧拒绝按钮不再出现；任一 token 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3697 正文与预生产日志现象（接受报价成功后返回详情仍显示「拒绝报价」，点击 `/quote/decline` 返回 409）；② 详情页实现 = `frontend-mobile/src/pages/RepairServiceDetail.jsx:7,125-139,222,708-746`；③ 后端契约 = `backend/handlers/repair_service.go:1223-1251`（AcceptQuote 置 `quote_status=accepted`）、`:1263-1297`（DeclineQuote 非 pending 409「没有可拒绝的待处理报价」）；④ 平台生命周期 = `frontend-mobile/src/platform/browser.js:6-25`（`useDidShow` = mount + `pageshow(persisted)` + `visibilitychange(visible)`）、`frontend-mobile/src/platform/index.weapp.js:14`（`Taro.useDidShow`）；⑤ 既有测试 = `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx:157-197`（挂载 GET=1 断言）与 `repair-service-*.test.jsx` 回归集合；⑥ 文档真值 = `docs/spec/ui/ui.md:3626-3642`、`docs/cases/repair-service.md:101-118`、`docs/cases/h5-weapp-differences.md:31`（A5）；⑦ 证据框架 = `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3689.sh` / `verify-3679.sh` 的 runner 结构；⑧ 测试框架 = `frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`）。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 HEAD 与 `origin/develop` 关系（本轮基线 `1e0bdf96f`）；`git grep -n "useEffect(() => { loadDetail() }, \\[\\])" frontend-mobile/src/pages/RepairServiceDetail.jsx` 确认仅挂载拉取仍存在；`git grep -n "useDidShow" frontend-mobile/src/platform frontend-mobile/src/pages` 确认平台钩子可用；若同区域已被他人改动或基线与上述行号/结构不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` §3.25 与 `docs/cases/repair-service.md` RS-03 当前未写详情页再次显示刷新（本单 R3 补）；`docs/cases/h5-weapp-differences.md` A5 已登记 H5/weapp 生命周期刷新机制差异（本单复用 platform `useDidShow` 达成语义等价，不改）；`docs/spec/api/api.md` 无 API 契约变化不改；`docs/spec/features.md`、`docs/spec/permissions.md` 无相关条目不改；`docs/topics/iam/iam.md`（symlink）不改。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册，本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`RepairServiceHandler.Get` | 详情页再次显示时重新拉取（既有读取入口，不改响应契约） |
| `POST /api/user/repair-services/:id/accept` | `backend/main.go:861`；`RepairServiceHandler.AcceptQuote` | 报价接受（既有；本单仅验证接受后详情状态刷新） |
| `POST /api/user/repair-services/:id/quote/decline` | `backend/main.go:860`；`RepairServiceHandler.DeclineQuote` | 直接拒绝报价回归（既有；非 pending 409 行为不变） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3697/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`eslint`、`make`、全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行微信原生页面栈/触摸；R1 用 H5 真实 `browser.js` `useDidShow`（`visibilitychange` / `pageshow(persisted)`）与 weapp `platform/index.weapp` + `taro-stub.__fireDidShow()` 双形态真实 `render(` 验证，R2 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/预生产复测归 accept 后人工验收清单（部署侧项，不在本单运行）。
- **数据初始化/执行顺序**：先更新文档（`docs/spec/ui/ui.md` → `docs/cases/repair-service.md`）→ 改 `RepairServiceDetail.jsx`（platform 导入 `useDidShow` + 替换挂载 effect）→ 新增 H5 刷新/直接拒绝测试 → 新增 weapp 刷新/导入来源测试 → 新增 `scripts/verify-3697.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3697.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3697/plan.md` / `evidence.json` / `pre-ready-3697.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 修复机制：用 platform `useDidShow` 替换 `RepairServiceDetail` 挂载-only `useEffect(() => { loadDetail() }, [])`；首次挂载及每次页面再次显示（weapp `onShow`；H5 `visibilitychange` 可见 / `pageshow(persisted)`）重新拉取 `GET /api/user/repair-services/:id`；必须从 `../platform` 导入，禁止从 `@tarojs/taro` 命名导入 | Architect（依据 Issue 期望 + #2267/#3530 平台钩子沉淀） | 已锁定：R1 `H5_VISIBILITY_REFRESH=1`、`H5_PAGESHOW_REFRESH=1`、`WEAPP_DIDSHOW_REFRESH=1`、`PLATFORM_IMPORT_USE_DIDSHOW=1`、`TARO_IMPORT_NO_DIDSHOW=1` | 无 |
| D2 刷新期间状态：`useDidShow` 回调先 `setLoading(true)` 再 `loadDetail()`，加载态避免旧「拒绝报价」在请求窗口可点击；初次挂载 loading 已 true，仍仅 1 次 GET（不保留旧 effect）；其他动作后的 `loadDetail()` 语义不变 | Architect（依据 Issue「不再显示或允许点击」+ 既有 #3661 GET=1 断言） | 已锁定：R1 `H5_MOUNT_GET_ONCE=1`、`WEAPP_MOUNT_GET_ONCE=1`、`NEGATIVE_MOUNT_ONLY_STALE=1`、`H5_STALE_REJECT_GONE=1`、`WEAPP_STALE_REJECT_GONE=1`、`H5_ACCEPTED_PAY_VISIBLE=1`、`WEAPP_ACCEPTED_PAY_VISIBLE=1` | 无 |
| D3 后端/API 边界：`AcceptQuote`/`DeclineQuote` 后端语义正确，不修改任何后端 handler/模型/路由/迁移/API 契约；直接拒绝待处理报价流程保持正常；不新增 `GET` 字段 | Architect（依据 Issue 根因 + 预生产 409 由陈旧前端按钮触发） | 已锁定：R1 `H5_DIRECT_DECLINE_OK=1`、`H5_DIRECT_DECLINE_POST_OK=1`；Out of Scope 列明不改后端 | 无 |
| D4 文档同步：Core Update `docs/spec/ui/ui.md` §3.25 与 `docs/cases/repair-service.md` RS-03 记录详情页再次显示刷新口径；`docs/cases/h5-weapp-differences.md` A5 已覆盖，不改；不改 API/features/permissions/iam symlink | Architect（依据 AGENTS `## Core Documents` 与 A5 语义等价） | 已锁定：R3 `DOC_UI_DETAIL_RESUME_REFRESH=1`、`DOC_CASE_REPAIR_ACCEPT_REFRESH=1` | 无 |
| D5 验证范围：R1 双端真实 render（H5 真实 browser.js + weapp mock index.weapp/Taro.__fireDidShow）+ 直接拒绝回归 + 导入来源；R2 ESLint 源文件 + 11 个维修服务定向回归 + fresh build:h5/build:weapp + wxml 探针；R3 文档静态；不把全量 `npm run smoke`/后端测试作为行级命令 | Architect（依据 `verification-matrix.md` 与 #70 验证层级） | 已锁定：R1 15 token、R2 6 token、R3 3 token；R2 回归清单固定 | 无 |
| D6 标签/检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签（登记于此）；selector 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；`checks_applied` 按此写入；被 cap 丢弃模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：只改 1 个产品源文件 + 2 个新测试 + 1 个证据 runner + 2 个文档 + 证据文件；不改报价卡条件、支付页、`submitDecline`、既有测试断言、后端、路由、样式/布局、其他页面 | Architect（依据 Issue 最小修复范围） | 已锁定：Out of Scope 逐项列出；Files 仅列受影响文件 | 无 |

## Out of Scope

- 不修改任何后端 handler/service/model/数据库迁移/API 路由或响应契约（`GET /api/user/repair-services/:id`、`POST /api/user/repair-services/:id/accept`、`POST /api/user/repair-services/:id/quote/decline` 仅回归验证，不改后端；`AcceptQuote` 置 accepted 与 `DeclineQuote` 非 pending 409 语义保持）。
- 不修改支付页 `Payment.jsx` / `pages-weapp/payment/Payment.jsx` 的跳转逻辑、`RepairServiceDetail` 的报价卡渲染条件/按钮文案/`submitDecline` 请求、`RepairServiceDetail` 样式/布局/其他面板/其他 action。
- 不修改既有测试断言（`repair-service-detail-3661.test.jsx` 等既有 11 个维修服务测试保持通过，仅新增 2 个 3697 测试文件）；不运行全量 `npm run smoke` 或后端测试作为行级证据（全量回归由批次 gate 承担）。
- 不改 `docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（A5 已覆盖生命周期刷新差异）、`README.md`；不新增页面/路由/weapp 薄壳/迁移。
- 不执行预生产部署、真实微信真机/H5 浏览器人工复测（accept 后人工验收清单另行）；不清理/修改预生产任何数据。

### Workload

- Size: M
- Basis: 1 个前端产品源文件（`RepairServiceDetail.jsx` platform `useDidShow` 接线）+ 2 个新 page-smoke render 测试（H5 真实 platform + weapp platform mock）+ 1 个证据 runner（3 行合同：render、ESLint/回归/双端构建、文档）+ 2 份文档 Core Update + 3 个证据产物 + plan/evidence/pre-ready 文件；无后端/迁移/新增页面/端点
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-h5-3697.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-refresh-weapp-3697.test.jsx`
- `scripts/verify-3697.sh`

文档（Core Update）：

- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3697/plan.md`
- `docs/evidence/3697/R1-mobile-detail-refresh-render.txt`
- `docs/evidence/3697/R2-regression-build.txt`
- `docs/evidence/3697/R3-docs-sync.txt`
- `docs/evidence/3697/evidence.json`
- `docs/evidence/3697/pre-ready-3697.json`

## Dependencies

none

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 接受报价后返回维修服务详情页仍显示「拒绝报价」，点击报 409「没有可拒绝的待处理报价」 | 顾客点「接受报价并支付」进入支付页后返回详情页（weapp 页面栈返回 / H5 bfcache·切回前台） | `RepairServiceDetail` 仅用 `useEffect(..., [])` 挂载时拉取；页面再次显示不重新 GET，旧 `quote_status=pending` 状态保留 | 既有测试只测初始挂载与直接动作，未测再次显示后重新拉取 | 共享详情页 H5/weapp；其他依赖 `useDidShow` 的页面（#3109/#3530） | `RepairServiceDetail` platform `useDidShow` 再次显示 `setLoading(true) + loadDetail()` | R1 旧实现 GET=1 且拒绝按钮残留（`H5_VISIBILITY_REFRESH=0`/`WEAPP_DIDSHOW_REFRESH=0`），新实现刷新后拒绝消失且去支付可见 | 新增 H5/weapp 双形态 render 回归 + 源码导入来源断言 |
| 初次挂载后详情 GET 被重复调用（潜在回归） | 同时保留旧 `useEffect` 与新增 `useDidShow` | 两个入口都调用 `loadDetail` | 既有 #3661 断言 `state.gets===1` 但新用例未同时断言 | 同页 `loadDetail` 调用点 | 用 `useDidShow` 完全替换挂载 `useEffect` | R1 `H5_MOUNT_GET_ONCE=1`、`WEAPP_MOUNT_GET_ONCE=1`（保留旧 effect 时为 0） | 初始 GET=1 纳入 R1 合同 token |
| H5 运行时无 `@tarojs/taro` 命名 `useDidShow`，从错误模块导入导致 TypeError | 复制 weapp 页面导入方式到共享 `.jsx` | H5 平台抽象要求 `../platform`，`@tarojs/taro` 在 H5 无该命名导出（#3530） | 仅跑 weapp 测试或只看构建不会捕获 | 所有共享 `.jsx` 使用 `useDidShow` 的页面 | 从 `../platform` 导入 `useDidShow` | R1 `PLATFORM_IMPORT_USE_DIDSHOW=1`、`TARO_IMPORT_NO_DIDSHOW=1`（错误导入为 0） | 源码导入来源静态断言纳入 R1 |
| H5 bfcache / 标签页切回返回仍显示旧报价 | 浏览器离开支付页后 back/切回前台 | H5 `useDidShow` 需监听 `pageshow(persisted)` 与 `visibilitychange`；仅 `visibilitychange` 或仅路由重挂载不够 | 既有测试未触发 `pageshow`/`visibilitychange` | H5 共享页面生命周期 | 复用 platform `browser.js` 的 `useDidShow` 双监听 | R1 `H5_VISIBILITY_REFRESH=1`、`H5_PAGESHOW_REFRESH=1` | 两个事件均纳入 R1 真实 render 用例 |
| weapp 从支付页 `navigateBack` 返回后详情仍显示旧报价 | 微信原生页面栈保留详情页实例，`useEffect` 不重跑 | 未使用 `Taro.useDidShow`/platform `useDidShow` 监听页面 `onShow` | 既有 weapp 测试没有触发 `Taro.__fireDidShow()` | 共享组件在 weapp 页面栈保活的所有入口 | 复用 platform `index.weapp.js` 的 `Taro.useDidShow` | R1 `WEAPP_DIDSHOW_REFRESH=1`（旧实现为 0） | weapp 测试 mock platform/index.weapp + taro-stub `__fireDidShow` 纳入 R1 |
| 刷新窗口内旧「拒绝报价」仍可点击 | 页面显示后 `loadDetail()` 异步返回前旧 state 仍渲染 | 仅调用 `loadDetail` 不切换 loading，旧按钮短暂保留 | 只断言最终状态会漏掉瞬时可点击窗口 | 详情页所有状态动作按钮 | `useDidShow` 回调先 `setLoading(true)` 再 `loadDetail()` | R1 刷新后旧按钮消失、加载态期间不渲染旧操作；旧仅挂载实现 `NEGATIVE_MOUNT_ONLY_STALE=1` 仍残留 | 负例 token 与刷新后断言共同锁定 |
| 直接拒绝待处理报价流程被改坏 | 修改详情页 effect 或报价卡条件 | 误改 `submitDecline` 或渲染条件 | 仅有旧回归测试未覆盖新 effect 后直接拒绝 | 详情页 `submitDecline` / 后端 `DeclineQuote` | 不改 `submitDecline` / 后端；新增 H5 直接拒绝 render 回归 | R1 `H5_DIRECT_DECLINE_OK=1`、`H5_DIRECT_DECLINE_POST_OK=1`（回归失败为 0） | R1 直接拒绝用例 + R2 既有 #3661 回归 |
| 文档未记录详情页再次显示刷新导致旧行为被当作已实现 | 后续改动只读 ui.md/cases 未看到刷新口径 | 核心/案例文档缺少 #3697 语义 | 无文档静态断言 | `docs/spec/ui/ui.md` §3.25、`docs/cases/repair-service.md` RS-03 | Core Update 先文档后代码 | R3 `DOC_UI_DETAIL_RESUME_REFRESH=1`、`DOC_CASE_REPAIR_ACCEPT_REFRESH=1` | R3 文档静态断言纳入合同 |

*Model: DeepSeek V4.1 Flash 1214*

