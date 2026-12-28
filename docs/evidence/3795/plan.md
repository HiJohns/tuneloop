## Accepted Plan (Rev 2)

Issue: #3795 — [Bug][H5] 发货页“输入乐器 SN 或扫码”输入框过宽导致“查询”按钮文字竖排
Checks-Index: v1
Tags: bug, status:todo, ui, frontend, code:js

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,ui,frontend,code:js" --files "frontend-mobile/src/pages/ShippingInterface.jsx,frontend-mobile/scripts/page-smoke/shipping-sn-layout-3795.test.jsx,scripts/verify-3795.sh,docs/evidence/3795/plan.md,docs/evidence/3795/R1-h5-layout-render.txt,docs/evidence/3795/R2-weapp-layout-render.txt,docs/evidence/3795/R3-regression.txt,docs/evidence/3795/R4-build.txt,docs/evidence/3795/evidence.json,docs/evidence/3795/pre-ready-3795.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend`（流程/框架标签，不是 checks 模块，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`（未选中模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` / `render-smoke-check` 由 R1/R2 真实 `render(` + `fireEvent` + `screen` 渲染断言承担；`frontend-diag` 本单是静态样式挤压而非 JS 运行时错误/白屏/Console 报错，不新增诊断日志；`diag-feasibility` 不添加 console 诊断；`i18n-scan` 复用既有中文文案常量，不新增 locale 分支；`presentation-contract` 不新增 section/locale/export 体系；`api-path-check` / `contract-check` 本单不改 API/请求/响应/后端文件；其余未选模块按不触发处理）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `node` / `vitest` / `npm run build` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。

## 0. 现状核对（只读，baseline `origin/develop` @ `75a0761a5`；Rev 2 增补 R4 构建语义与 R3 smoke 基线核对）

| # | 事实（可复现） | 位置（baseline） | 影响 |
|---|---|---|---|
| F1 | 发货页无 `order_id` 时顶部「扫描乐器识别码」区域为一行 `View.flex.gap-2`，包含 1 个 `Input`（`className="flex-1 ..."`）与 2 个 `Button`（查询、扫码）；查询按钮文案为 `lookupLoading ? '查询中...' : '查询'` | `frontend-mobile/src/pages/ShippingInterface.jsx:203-223` | 缺陷本体所在行：窄屏下输入框与两按钮同行，查询按钮被挤压成竖排 |
| F2 | H5 下 `@tarojs/components` 由 `src/taro-shim.js` 映射为原生 DOM：`Input` → `<input>`、`Button` → `<button>`、`View` → `<div>` | `frontend-mobile/src/taro-shim.js:5-7,96-103` | 浏览器 `<input>` 默认 `min-width:auto`（内容最小宽度）在 flex 行内不可收缩；`flex-1` 的 `flex-basis:0%` 无法覆盖它，剩余宽度由 `flex-shrink:1` 的按钮承担 |
| F3 | 查询/扫码 `Button` 仅 `px-4 py-2` 等 class，无 `flex-shrink:0` / `white-space:nowrap` / 显式 `min-width`；查询态 `查询中...` 比 `查询` 更宽，按钮宽度随文本变化 | `frontend-mobile/src/pages/ShippingInterface.jsx:204-222` | 按钮被压缩后中文字符逐个折行（`查询` 竖排）；加载态与常态切换时按钮宽度抖动 |
| F4 | 同一共享 `.jsx` 被 weapp 薄壳复用（`pages-weapp/shipping-interface/index.tsx` import 同一组件），H5/weapp 共用同一布局源 | `frontend-mobile/src/pages-weapp/shipping-interface/index.tsx:1-7`；`frontend-mobile/src/pages/shipping-interface/index.tsx:1-2` | 修复必须落在共享 `ShippingInterface.jsx`，且只能用 Taro 组件 + 跨端安全内联样式，不得破坏 weapp 布局 |
| F5 | 既有项目先例：`StaffOrders.jsx` 搜索栏已用显式内联样式锁定行/输入容器可收缩/按钮固定（#3732）；weapp 禁新增 `space-y`/分数类/`active:`/透明度/任意值类（#1831） | `frontend-mobile/src/pages/StaffOrders.jsx:251-282`；`frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx:346-402`；`AGENTS.md` §weapp 样式禁区 | 可复用同一布局契约模式：输入侧 `minWidth: 0` + 可收缩，按钮侧 `flexShrink: 0` + 固定宽度/不换行 |
| F6 | 既有测试基线：page-smoke 已有 `h5-page-header-3765.test.jsx` / `h5-page-header-pages-3765.test.jsx` / `profile-nav-layout-3764.test.jsx` 等 `render(` + `fireEvent` + `screen` 模式；无任何 ShippingInterface 布局/发货页查码区域测试 | `frontend-mobile/vitest.config.js:1-20`；`frontend-mobile/scripts/page-smoke/`（无 shipping 相关测试） | 既有测试盲区：按钮竖排/输入框挤压未被覆盖；需新增本单渲染测试并纳入全量 smoke 回归 |
| F7 | 核心文档核对：`docs/spec/ui/ui.md` 仅在页面路由表列出 `ShippingInterface.jsx`/`/staff/shipping`，未定义该查码行布局；`docs/cases/h5-weapp-differences.md` 无本单平台能力分歧（共享实现修复同等布局，无新差异） | `docs/spec/ui/ui.md:238,275`；`docs/cases/h5-weapp-differences.md` §2 | 无核心文档冲突，无 `## Core Update`；不改核心文档/README/后端 |
| F8 | 其它页面同类输入行（ReceivingInterface / ReceivingRepairScan / RepairScan / MyRepairs）均为单按钮行，无本缺陷触发条件（同排 2 按钮 + 动态加宽文案 `查询中...`）；发货页是唯一同时具备三者的行 | `git grep -n "<Input className=\"flex-1" -- frontend-mobile/src/pages`；`MyRepairs.jsx:553-558`；`ReceivingInterface.jsx:173-177`；`ReceivingRepairScan.jsx:142-146`；`RepairScan.jsx:121-125` | 本单修复范围锁定 `ShippingInterface.jsx`；不扩散改其它页面（见 Out of Scope） |
| F9 | **Rev 2 Plan Gap 修订（comment #2）**：Taro H5 的 `outputRoot` 为 `dist-h5`，本仓 Taro H5 构建只产出 `dist-h5/{js,chunk,css}`，**无 HTML 入口**（`dist-h5/index.html` 不存在）；发布用 H5 包由 vite `npm run build` 产出到 `dist/`（`dist/index.html`）。仓库先例 `scripts/verify-2502.sh:194-196` 已明确两条命令分别对应两个产物 | `frontend-mobile/config/index.js:15`（`outputRoot`）；`frontend-mobile/package.json`（`build` = `vite build`、`build:h5` = `taro build --type h5`、`build:weapp` = `taro build --type weapp`）；`Makefile:227`（发布 H5 用 `npm run build`）；`scripts/verify-2502.sh:194-196` | Rev 1 的 `R4_H5_INDEX=1` 指向 `dist-h5/index.html` 不可满足；Rev 2 扩展 R4 为三条 fresh 构建：Taro H5（断言 `dist-h5/js/app.js` 非空）+ vite H5（断言 `dist/index.html` 非空，保留 `R4_H5_INDEX=1`）+ weapp（page js + wxml 探针） |
| F10 | **Rev 2 R3 基线说明**：`npm run smoke` 在 `75a0761a5` 上失败于既有测试 `order-detail-error-3756.test.jsx`（`OrderDetail.jsx` 缺 `ArrowLeft` import，属 #3756，非本单改动）；修复已在 `origin/develop` 的 `42b6ae56e`（已确认是 `origin/develop` 祖先） | `frontend-mobile/src/pages/OrderDetail.jsx:33`（`origin/develop` 含 `ArrowLeft` import）；`git log --oneline origin/develop -- frontend-mobile/src/pages/OrderDetail.jsx` → `42b6ae56e` | `/work` 修改前必须先把 `origin/develop`（含 `42b6ae56e`）合入 `issue-3795` 分支再运行 R3，契约不变 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 「输入乐器 SN 或扫码」输入框过宽挤压查询按钮，`查询` 两字竖排 | `ShippingInterface.jsx` 查码行显式内联样式：行 `display:flex; alignItems:center; width:100%; gap:8px; boxSizing:border-box`；`Input` 显式 `flexGrow:1; flexShrink:1; flexBasis:'0%'; minWidth:0; boxSizing:'border-box'`；查询按钮显式 `flexShrink:0; whiteSpace:'nowrap'; minWidth:'92px'; boxSizing:'border-box'`；扫码按钮显式 `flexShrink:0; boxSizing:'border-box'` |
| H5 窄屏（375/390/430）下输入框与查询/扫码按钮同一行 | 行容器保持单行 flex（不换行）；输入框可收缩占剩余宽度，两按钮 `flexShrink:0` 不缩；R1 真实 jsdom `render(` 断言行/输入/两按钮 style 契约与三控件同行 DOM 结构 |
| 「查询」文字保持一行水平显示，按钮不缩成竖排 | 查询按钮 `whiteSpace:'nowrap'` + `flexShrink:0` + `minWidth:'92px'`；按钮内部 `<Text>` 文案保持中文原文；R1 断言 `whiteSpace=nowrap`、按钮文本单行且不被压缩所需字段齐全 |
| 输入框有明确最大/弹性宽度，仍可输入长 SN | 输入框 `flexGrow:1; flexShrink:1; flexBasis:'0%'; minWidth:0; boxSizing:'border-box'` 可收缩但占剩余空间；R1 用长 SN（≥60 字符）`fireEvent.input` 断言输入值完整、可清空并回到 disabled 状态 |
| 小程序布局不回归 | 共享页面继续只用 Taro `Input` / `Button` / `View`；仅内联跨端安全样式（无新增禁区 class）；R2 weapp env 渲染同一 style 契约 + R4 fresh `build:weapp` + wxml 原生 HTML 探针 |
| 输入/清空 SN、查询状态（`查询中...`）按钮宽度不抖动 | 查询按钮固定 `minWidth:'92px'` + `boxSizing:'border-box'` 覆盖常态与加载态；R1/R2 在 pending fetch 期间断言文案变为加载态且 style 不变（`R1_H5_BUTTON_WIDTH_STABLE=1` / `R2_WEAPP_QUERY_LOADING_STABLE=1`） |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/pages/ShippingInterface.jsx`（唯一产品源文件）

查码行（baseline `:203-223`）改为显式内联布局契约，业务逻辑/文案/事件/handler/API 全部不变：

- 行容器：`<View data-testid="shipping-scan-row" style={{ display: 'flex', alignItems: 'center', width: '100%', gap: 8, boxSizing: 'border-box' }}>`（去掉依赖 Tailwind `flex gap-2` 的布局；保持同一行输入+查询+扫码，不换行）。
- 输入框：`<Input data-testid="shipping-sn-input" value={codeInput} onInput={e => setCodeInput(getInputValue(e))} placeholder="输入乐器 SN 或扫码" className="flex-1 border rounded-lg px-3 py-2 text-sm" style={{ flexGrow: 1, flexShrink: 1, flexBasis: '0%', minWidth: 0, boxSizing: 'border-box' }} />`；保留 `className` 视觉样式，内联样式覆盖 flex 行为（`minWidth: 0` 解除 H5 `<input>` 不可收缩；`flexBasis: '0%'` 与 `flexGrow/FlexShrink` 三件套显式锁定）。
- 查询按钮：`<Button data-testid="shipping-query-btn" onClick={() => handleLookupByCode(codeInput)} disabled={lookupLoading || !codeInput.trim()} className="px-4 py-2 bg-black text-white rounded-lg text-sm font-black" style={{ flexShrink: 0, whiteSpace: 'nowrap', minWidth: '92px', boxSizing: 'border-box' }}>`；内部 `<Text className="text-sm">{lookupLoading ? '查询中...' : '查询'}</Text>` 不变。
- 扫码按钮：`<Button data-testid="shipping-scan-btn" onClick={handleScan} className="px-4 py-2 bg-black text-white rounded-lg text-sm font-black" style={{ flexShrink: 0, boxSizing: 'border-box' }}><Scan size={18} /></Button>`。
- 不改 `handleLookupByCode` / `handleScan` / `fetchOrder` / 提交/取消/拍照逻辑；不改页面其它区块（订单信息、物流信息、拍照、提交按钮）；不新增/修改任何 API 路径、参数、响应处理；不新增 weapp 禁区 class（仅内联样式）。

### 1.2 新增测试 `frontend-mobile/scripts/page-smoke/shipping-sn-layout-3795.test.jsx`

沿用 `staff-orders-search-prefix-3732.test.jsx` / `h5-page-header-3765.test.jsx` 的 vitest + jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor` 模式，默认 `MemoryRouter initialEntries={['/staff/shipping']}` 渲染真实 `ShippingInterface`（无 `order_id` 时直接渲染查码面板），`emit(line)` 写 `process.stdout`（每个用例在 `expect` 断言前用同一判据计算并 emit token，失败用例不通过 → runner 的 vitest 退出码/对账判红）；测试通过 `Object.defineProperty(env, 'isMiniProgram', ...)` 切换 H5/weapp（`env` 来自 `../../src/platform`），`afterEach` 恢复 descriptor、`cleanup()`、`vi.unstubAllGlobals()`。

公共判据 `layoutFlags(root)`（新/旧片段共用，负例复用）：
- `rowOk`: `shipping-scan-row` 为 `div`，style `display=flex`、`alignItems=center`、`width=100%`、`gap=8px`、`boxSizing=border-box`；子元素恰好 3 个且顺序为输入、查询、扫码。
- `inputOk`: `shipping-sn-input` 的 style `flexGrow=1`、`flexShrink=1`、`flexBasis=0%`、`minWidth` 为 `0` 或 `0px`、`boxSizing=border-box`。
- `queryOk`: `shipping-query-btn` 的 style `flexShrink=0`、`whiteSpace=nowrap`、`minWidth=92px`、`boxSizing=border-box`；`textContent` 为 `查询` 或加载态文案。
- `scanOk`: `shipping-scan-btn` 的 style `flexShrink=0`、`boxSizing=border-box`；内部含图标节点。

`#3795 H5` describe（`env.isMiniProgram=false`）：
1. 真实渲染后断言 `rowOk && inputOk && queryOk && scanOk`；输出 `R1_H5_ROW_CONTRACT`、`R1_H5_INPUT_FLEX_CONTRACT`、`R1_H5_QUERY_BUTTON_CONTRACT`、`R1_H5_SCAN_BUTTON_CONTRACT`。
2. `fireEvent.input(input, { target: { value: 'SN-3795-LONG-' + 'X'.repeat(60) } })`：断言 `input.value` 完整等于长 SN 且查询按钮启用 → `R1_H5_INPUT_ACCEPTS_SN=1`；清空输入后查询按钮回到 disabled → 该断言同 token（或并入后续断言）保持通过。
3. 用 `vi.stubGlobal('fetch', vi.fn())` 返回可控 deferred promise（响应对象 `{ ok:true, status:200, headers:{get:()=> 'application/json'}, json:async()=>({ code:20000, data:null }), text:async()=>'', clone(){return this} }`）；输入 SN 点击查询按钮：`await waitFor` 文案变为加载态（查询中）且按钮 style 仍满足 `queryOk`、`minWidth=92px` → `R1_H5_QUERY_LOADING_TEXT=1`、`R1_H5_BUTTON_WIDTH_STABLE=1`；在 `act(async () => deferred.resolve(resp))` 后断言按钮文案恢复 `查询`、fetch 调用 URL 含 `/orders/by-instrument-sn?sn=` 与编码后的 SN。
4. 负例：构造同判据会拒绝的旧布局片段（容器 flex；input `flexGrow:1/flexShrink:1/flexBasis:0%` 但无 `minWidth`；查询/扫码按钮无 `flexShrink`/`whiteSpace`）→ `layoutFlags` 必须返回 false → `R1_H5_NEGATIVE_OLD_LAYOUT_RED=1`。

`#3795 WEAPP` describe（`env.isMiniProgram=true`）：
1. 真实渲染后断言同样 `rowOk && inputOk && queryOk && scanOk` 与查询按钮文案 `查询`；输出 `R2_WEAPP_ROW_CONTRACT`、`R2_WEAPP_INPUT_FLEX_CONTRACT`、`R2_WEAPP_QUERY_BUTTON_CONTRACT`、`R2_WEAPP_SCAN_BUTTON_CONTRACT`。
2. 输入 SN 点击查询按钮（deferred fetch pending）：加载态文案下按钮 style 仍满足 `queryOk` 且 `minWidth=92px`、`whiteSpace=nowrap`、`flexShrink=0` → `R2_WEAPP_QUERY_LOADING_STABLE=1`；resolve 后恢复。
3. 负例：同一旧布局片段在 weapp env 下 `layoutFlags` 同样必须 false → `R2_WEAPP_NEGATIVE_OLD_LAYOUT_RED=1`。

### 1.3 新增证据 runner `scripts/verify-3795.sh`

遵循 #3046：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3795`（dirty 只统计 tracked 产品文件，排除 `docs/evidence/3795` 与 `tmp`）；末行 `verify_lib_finish 3795` 对账并输出 `RESULT: PASS|FAIL`；支持 `r1|r2|r3|r4|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测，缺失依赖 exit 2；产物只写 `docs/evidence/3795/R*.txt`；不运行任何后端命令（仅前端 ESLint/smoke/build）。

- `r1` → `docs/evidence/3795/R1-h5-layout-render.txt`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/shipping-sn-layout-3795.test.jsx -t "#3795 H5"`；采集并校验 `R1_H5_ROW_CONTRACT=1`、`R1_H5_INPUT_FLEX_CONTRACT=1`、`R1_H5_QUERY_BUTTON_CONTRACT=1`、`R1_H5_SCAN_BUTTON_CONTRACT=1`、`R1_H5_INPUT_ACCEPTS_SN=1`、`R1_H5_QUERY_LOADING_TEXT=1`、`R1_H5_BUTTON_WIDTH_STABLE=1`、`R1_H5_NEGATIVE_OLD_LAYOUT_RED=1`；记录 `R1_RENDER_EXIT=0`（vitest 非 0 时记 1 并使该行失败）。
- `r2` → `docs/evidence/3795/R2-weapp-layout-render.txt`：同测试文件 `-t "#3795 WEAPP"`；采集并校验 `R2_WEAPP_ROW_CONTRACT=1`、`R2_WEAPP_INPUT_FLEX_CONTRACT=1`、`R2_WEAPP_QUERY_BUTTON_CONTRACT=1`、`R2_WEAPP_SCAN_BUTTON_CONTRACT=1`、`R2_WEAPP_QUERY_LOADING_STABLE=1`、`R2_WEAPP_NEGATIVE_OLD_LAYOUT_RED=1`；记录 `R2_RENDER_EXIT=0`。
- `r3` → `docs/evidence/3795/R3-regression.txt`：Node 22 ESLint（`./node_modules/.bin/eslint --no-ignore -f json -o json src/pages/ShippingInterface.jsx scripts/page-smoke/shipping-sn-layout-3795.test.jsx`，统计 `no-undef` 数）→ `R3_ESLINT_UNDEF=0`、`R3_ESLINT_EXIT=0`；再 `npm run smoke -- --retry=2`（全量既有 page-smoke 渲染回归）→ `R3_SMOKE_EXIT=0`、`R3_SMOKE_TESTS_PASS=1`（退出码 0 且输出含 `[0-9]+ passed`、无 `[0-9]+ failed`）。
- `r4` → `docs/evidence/3795/R4-build.txt`：`rm -rf dist dist-h5 dist-weapp` 后 fresh 三构建（Taro H5 → vite H5 → weapp；均经 `heavy` 持锁与 Node 22）：
  - `npm run build:h5`（Taro H5）→ 退出码 0 记 `R4_H5_BUILD_EXIT=0`；断言 `frontend-mobile/dist-h5/js/app.js` 存在且非空 → `R4_H5_TARO_APP_JS=1`（本仓 Taro H5 产物无 HTML 入口，不得断言 `dist-h5/index.html`）；
  - `npm run build`（vite 发布 H5，`Makefile:227` / `scripts/verify-2502.sh:194-196` 先例）→ 退出码 0 记 `R4_H5_VITE_BUILD_EXIT=0`；断言 `frontend-mobile/dist/index.html` 存在且非空 → `R4_H5_INDEX=1`；
  - `npm run build:weapp` → 退出码 0 记 `R4_WEAPP_BUILD_EXIT=0`；断言 `frontend-mobile/dist-weapp/pages-weapp/shipping-interface/index.js` 存在 → `R4_WEAPP_PAGE_JS=1`；wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` = 0 → `R4_WEAPP_RAW_HTML=0`。
- `/work` 在 fix commit 后于干净树（且已合入含 `42b6ae56e` 的 `origin/develop`）运行 `bash scripts/verify-3795.sh all` 生成 R1–R4 产物、`docs/evidence/3795/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3795/pre-ready-3795.json`。

### 1.4 被翻转/保持的既有断言

| 文件 | 旧期望 | 处理 | 理由 |
|---|---|---|---|
| 既有 page-smoke 全量（`npm run smoke`） | 各自页面行为/布局断言 | 保持；本单不修改既有测试文件 | 本单仅新增 `shipping-sn-layout-3795.test.jsx`，不改写任何既有断言 |
| `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx` 等 | H5 标题栏/返回控制 | 保持；ShippingInterface 的 `H5PageHeader title="发货"` 与返回逻辑不动 | 不在缺陷根因范围内 |
| `frontend-mobile/src/pages/ShippingInterface.jsx` 现有文案/交互（发货成功/失败、取消订单、拍照、物流、核身提示） | 原行为 | 保持；仅查码行布局样式变化 | 不改变业务流程与文案 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5 发货页查询按钮「查询」竖排换行 | H5 窄屏 375/390/430 打开 `/staff/shipping`（无 order_id） | 行内 `<Input>` 在 H5 映射为原生 `<input>`，默认 `min-width:auto` 不可收缩；按钮无 `flexShrink:0`/`whiteSpace:nowrap`，被压缩到每字一行 | 无 ShippingInterface 布局测试；构建通过且 weapp 看起来正常 | 其它单按钮输入行（仅 1 按钮，无动态加宽文本，未触发） | `ShippingInterface.jsx` 查码行显式内联布局契约 | R1 修前 DOM 上按钮缺 `flexShrink:0`/`whiteSpace:nowrap` 且输入缺 `minWidth:0`，`layoutFlags` 判红；修后 token=1 | R1 真实 `render(` style 契约 + 内置旧布局负例 |
| 加载态「查询中...」按钮宽度抖动，挤压输入框 | 点击查询进入 `lookupLoading=true` | 按钮宽度由文本决定，无固定 `minWidth` 与 `boxSizing`；文本从 2 字变 4+ 字符时宽度突变 | 无加载态布局/宽度断言 | 其它带 loading 文案的按钮（不在同一行两按钮布局） | 查询按钮增加 `minWidth:'92px'` + `whiteSpace:'nowrap'` + `boxSizing:'border-box'` | R1/R2 在 pending fetch 期间断言加载态文案下 style 仍为固定契约；若缺 minWidth/nowrap 则 token=0 | R1_R2 加载态断言 + 固定宽度 token |
| 长 SN 无法输入或被输入框溢出挤压按钮 | 输入 60+ 字符乐器 SN | 输入框 flex 基线/最小宽度未锁定，长内容可能改变行宽分配 | 无长输入测试 | 其它 `flex-1` Input 行（单按钮不挤压） | 输入框 `flexGrow:1; flexShrink:1; flexBasis:'0%'; minWidth:0; boxSizing:'border-box'` | 修前输入框缺 `minWidth:0` 判红；修后长 SN 可完整输入且按钮契约保持（`R1_H5_INPUT_ACCEPTS_SN=1`） | R1 长 SN `fireEvent.input` 断言 |
| 扫码按钮被压缩/图标与按钮溢出 | 同排输入 + 查询 + 扫码 3 控件 | 扫码按钮无 `flexShrink:0`，图标按钮也被 flex 压缩 | 无扫码按钮布局断言 | 其它图标按钮行 | 扫码按钮显式 `flexShrink:0; boxSizing:'border-box'` | 修前 `scanOk=false`；修后 `R1_H5_SCAN_BUTTON_CONTRACT=1`/`R2_WEAPP_SCAN_BUTTON_CONTRACT=1` | R1/R2 布局契约断言 |
| weapp 布局因共享组件改动回归 | 同一 `ShippingInterface.jsx` 被 weapp 薄壳渲染 | 若只按 H5 浏览器特性硬编码可能引入 weapp 不兼容样式或原生 HTML | 无 weapp 渲染契约与构建探针覆盖该页 | 所有共享 `.jsx` 页面 | 仅用 Taro `Input`/`Button`/`View` + 跨端安全内联样式，无新增禁区 class | R2 weapp env 真实 render style 契约 + R4 fresh `build:weapp` + wxml 探针；任一回归 token=0 | R2 + R4 |
| 新增 weapp 禁用 Tailwind 类导致样式静默失效 | 修改时引入 `space-y`/分数类/`active:`/透明度/任意值类 | 未遵守 #1831 禁区 | 既有 `build:weapp` 不检查禁用 class 语义 | 所有共享 `.jsx` | 不新增任何 class（只改内联 style）；保留原有安全 class | R3 ESLint/Smoke + R4 wxml 探针；若引入原生标签/构建失败则 token 非期望值 | R4 构建与 wxml 探针 + 代码审查 |
| 输入/清空 SN 状态按钮 disabled 逻辑回归 | 输入 SN 后清空或初始为空 | 改布局时误改 `disabled`/`onInput` 绑定 | 无现有发货页交互断言 | 其它表单输入行 | 保留 `disabled={lookupLoading || !codeInput.trim()}` 与 `getInputValue`，只加 `data-testid` 与 style | R1 输入后启用、清空后禁用断言；若逻辑破坏则 token=0 | R1 交互断言 + R3 smoke |
| 没有真实渲染/新鲜构建证据导致假修复 | 仅 grep 源码或复用旧 dist 验证 | 静态文本存在不能证明控件可点/样式生效 | 旧构建产物可能掩盖改动 | 所有移动端页面改动 | R1/R2 真实 render + R3 全量 smoke + R4 清空 dist/dist-h5/dist-weapp 后 fresh 三构建（Taro H5 + vite H5 + weapp）+ wxml 探针 | R1/R2/R4 任一未通过则 runner exit 非 0，`RESULT: FAIL` | Runner 强制 provenance/RESULT 对账 + Decision Lock D5 禁止替代证据 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 发货页查码行布局契约：行 flex、输入框可收缩 `minWidth:0/flexBasis:0%`、查询按钮 `flexShrink:0/nowrap/minWidth:92px`、扫码按钮 `flexShrink:0`；长 SN 可输入；加载态文案下按钮宽度稳定；旧布局负例判红 | `frontend-mobile/src/pages/ShippingInterface.jsx`、`frontend-mobile/scripts/page-smoke/shipping-sn-layout-3795.test.jsx`、`scripts/verify-3795.sh` | `bash scripts/verify-3795.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`，`-t "#3795 H5"`） | H5 无 `order_id` 进入 `/staff/shipping`；输入长 SN；点击查询 pending deferred fetch；清空 SN | 移动端 H5（jsdom 渲染样式契约） | `R1_H5_ROW_CONTRACT=1`、`R1_H5_INPUT_FLEX_CONTRACT=1`、`R1_H5_QUERY_BUTTON_CONTRACT=1`、`R1_H5_SCAN_BUTTON_CONTRACT=1`、`R1_H5_INPUT_ACCEPTS_SN=1`、`R1_H5_QUERY_LOADING_TEXT=1`、`R1_H5_BUTTON_WIDTH_STABLE=1`、`R1_H5_NEGATIVE_OLD_LAYOUT_RED=1`、`R1_RENDER_EXIT=0` | `bash scripts/verify-3795.sh r1` → `docs/evidence/3795/R1-h5-layout-render.txt` |
| R2 weapp 发货页同一共享组件布局契约回归：行/输入/查询/扫码样式一致、加载态稳定、旧布局负例判红 | `frontend-mobile/src/pages/ShippingInterface.jsx`、`frontend-mobile/scripts/page-smoke/shipping-sn-layout-3795.test.jsx`、`scripts/verify-3795.sh` | `bash scripts/verify-3795.sh r2`（vitest jsdom + `env.isMiniProgram=true` 真实 `render(` + `fireEvent` + `screen` + `waitFor`，`-t "#3795 WEAPP"`） | weapp env 渲染 `/staff/shipping` 无 `order_id`；输入 SN 点击查询 pending；旧布局负例 | 移动端 weapp（jsdom 渲染样式契约） | `R2_WEAPP_ROW_CONTRACT=1`、`R2_WEAPP_INPUT_FLEX_CONTRACT=1`、`R2_WEAPP_QUERY_BUTTON_CONTRACT=1`、`R2_WEAPP_SCAN_BUTTON_CONTRACT=1`、`R2_WEAPP_QUERY_LOADING_STABLE=1`、`R2_WEAPP_NEGATIVE_OLD_LAYOUT_RED=1`、`R2_RENDER_EXIT=0` | `bash scripts/verify-3795.sh r2` → `docs/evidence/3795/R2-weapp-layout-render.txt` |
| R3 改动文件 ESLint 与全量既有 page-smoke 回归（`evidence_type: static`，无 UI 行为声称） | `frontend-mobile/src/pages/ShippingInterface.jsx`、`frontend-mobile/scripts/page-smoke/shipping-sn-layout-3795.test.jsx`、`scripts/verify-3795.sh` | `bash scripts/verify-3795.sh r3`（Node 22 ESLint JSON + `npm run smoke -- --retry=2`） | fix commit 后干净工作树且已合入 `origin/develop`（含 #3756 修复 `42b6ae56e`）；Node 22 与 frontend-mobile 依赖可用 | 移动端 H5/weapp（ESLint + 全量 smoke 回归） | `R3_ESLINT_UNDEF=0`、`R3_ESLINT_EXIT=0`、`R3_SMOKE_EXIT=0`、`R3_SMOKE_TESTS_PASS=1` | `bash scripts/verify-3795.sh r3` → `docs/evidence/3795/R3-regression.txt` |
| R4 fresh Taro H5 / vite H5 / weapp 三构建与 weapp 页面/wxml 原生 HTML 探针（`evidence_type: static`，无 UI 行为声称） | `frontend-mobile/src/pages/ShippingInterface.jsx`、`scripts/verify-3795.sh` | `bash scripts/verify-3795.sh r4`（Node 22 清空 `dist`/`dist-h5`/`dist-weapp` 后 `npm run build:h5` + `npm run build` + `npm run build:weapp` + 产物检查 + wxml grep 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | 移动端 H5（Taro + vite）构建 + weapp 构建/探针 | `R4_H5_BUILD_EXIT=0`、`R4_H5_TARO_APP_JS=1`、`R4_H5_VITE_BUILD_EXIT=0`、`R4_H5_INDEX=1`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_PAGE_JS=1`、`R4_WEAPP_RAW_HTML=0` | `bash scripts/verify-3795.sh r4` → `docs/evidence/3795/R4-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 布局 style 契约、长 SN、加载态宽度稳定、旧布局负例） |
| R2 | render | vitest jsdom + weapp env 真实 `render(` + `fireEvent` + `screen` + `waitFor`（共享组件 weapp 布局契约、加载态稳定、负例） |
| R3 | static | Node 22 ESLint `no-undef=0` + 全量既有 page-smoke 退出码/通过行（无 UI 新行为声称，UI static exemption 见 D5） |
| R4 | static | fresh Taro H5 / vite H5 / weapp 构建退出码 + 产物存在性（`dist-h5/js/app.js`、`dist/index.html`、`dist-weapp/pages-weapp/shipping-interface/index.js`）+ weapp wxml 原生 HTML 静态探针（无 UI 新行为声称，UI static exemption 见 D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter /staff/shipping`（无 `order_id`）= 真实 `ShippingInterface`；输入长 SN `SN-3795-LONG-X...`；点击查询使用 deferred fetch（pending 后 resolve `{code:20000,data:null}`）；清空输入；旧布局片段 | `bash scripts/verify-3795.sh r1`（vitest `shipping-sn-layout-3795.test.jsx -t "#3795 H5"`） | `docs/evidence/3795/R1-h5-layout-render.txt` | exit 0；首行 provenance；`R1_H5_ROW_CONTRACT=1`、`R1_H5_INPUT_FLEX_CONTRACT=1`、`R1_H5_QUERY_BUTTON_CONTRACT=1`、`R1_H5_SCAN_BUTTON_CONTRACT=1`、`R1_H5_INPUT_ACCEPTS_SN=1`、`R1_H5_QUERY_LOADING_TEXT=1`、`R1_H5_BUTTON_WIDTH_STABLE=1`、`R1_H5_NEGATIVE_OLD_LAYOUT_RED=1`、`R1_RENDER_EXIT=0`；末行 `RESULT: PASS` | 输入缺 `minWidth:0`/`flexBasis:0%`、查询按钮缺 `flexShrink:0`/`whiteSpace:nowrap`/`minWidth:92px`、扫码按钮缺 `flexShrink:0`、长 SN 无法输入、加载态文案下 style 变化、旧布局片段未判红 → 对应 token 为 0 或非期望值；vitest 失败 → `R1_RENDER_EXIT` 非 0 |
| R2 | jsdom + `env.isMiniProgram=true` + `MemoryRouter /staff/shipping` 同一组件；输入 SN 点击查询 deferred fetch；旧布局片段 | `bash scripts/verify-3795.sh r2`（vitest `shipping-sn-layout-3795.test.jsx -t "#3795 WEAPP"`） | `docs/evidence/3795/R2-weapp-layout-render.txt` | exit 0；首行 provenance；`R2_WEAPP_ROW_CONTRACT=1`、`R2_WEAPP_INPUT_FLEX_CONTRACT=1`、`R2_WEAPP_QUERY_BUTTON_CONTRACT=1`、`R2_WEAPP_SCAN_BUTTON_CONTRACT=1`、`R2_WEAPP_QUERY_LOADING_STABLE=1`、`R2_WEAPP_NEGATIVE_OLD_LAYOUT_RED=1`、`R2_RENDER_EXIT=0`；末行 `RESULT: PASS` | 任一 weapp style 契约缺失、加载态 style/宽度变化、旧布局负例未判红 → 对应 token 为 0；vitest 失败 → `R2_RENDER_EXIT` 非 0 |
| R3 | fix commit 后干净工作树 + 已合入 `origin/develop`（含 `42b6ae56e`）；Node 22 + frontend-mobile `node_modules`；ESLint 2 个改动文件；`npm run smoke -- --retry=2` 全量既有 page-smoke | `bash scripts/verify-3795.sh r3` | `docs/evidence/3795/R3-regression.txt` | exit 0；首行 provenance；`R3_ESLINT_UNDEF=0`、`R3_ESLINT_EXIT=0`、`R3_SMOKE_EXIT=0`、`R3_SMOKE_TESTS_PASS=1`；末行 `RESULT: PASS` | ESLint `no-undef>0` 或 exit 非 0、`npm run smoke` 任一测试失败或输出含 failed/无 passed → 对应 token 非期望值；脚本异常 → exit 非 0 |
| R4 | fix commit 后干净工作树；Node 22；清空 `dist`/`dist-h5`/`dist-weapp` 后 fresh 三构建（Taro H5 `npm run build:h5` → `dist-h5/js/app.js`；vite H5 `npm run build` → `dist/index.html`；weapp `npm run build:weapp` → `dist-weapp/pages-weapp/shipping-interface/index.js`）；wxml 原生 HTML 探针；产物文件检查 | `bash scripts/verify-3795.sh r4` | `docs/evidence/3795/R4-build.txt` | exit 0；首行 provenance；`R4_H5_BUILD_EXIT=0`、`R4_H5_TARO_APP_JS=1`、`R4_H5_VITE_BUILD_EXIT=0`、`R4_H5_INDEX=1`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_PAGE_JS=1`、`R4_WEAPP_RAW_HTML=0`；末行 `RESULT: PASS` | Taro H5/vite H5/weapp 任一构建失败或复用旧 dist、`dist-h5/js/app.js` 缺失、`dist/index.html` 缺失、`dist-weapp/pages-weapp/shipping-interface/index.js` 缺失、wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非期望值或 exit 非 0（不再断言不存在的 `dist-h5/index.html`） |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3795`，dirty 只统计 tracked 产品文件，排除 `docs/evidence/3795` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3795` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **derived values**：R1/R2 各 token 由真实 DOM inline style 判据与交互结果计算得出；R3 `R3_SMOKE_TESTS_PASS=1` 由退出码 0 且 vitest 输出含通过数、无 failed 判定；R4 `R4_H5_TARO_APP_JS=1` 由 `dist-h5/js/app.js` 存在且非空判定、`R4_H5_INDEX=1` 由 vite 构建产出 `dist/index.html` 存在且非空判定、`R4_WEAPP_RAW_HTML=0` 由 `dist-weapp` 下 wxml 排除 `base.wxml` 后命中原生 HTML 标签文件数计算得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不动后端；全量 Go gate 由批次 gate 承担）。
- **禁止替代证据**：R1/R2 必须真实 `render(` + `fireEvent`，不得用源码 grep/构建通过替代；R4 不得复用旧 dist；R3/R4 的 static 行不替代 R1/R2 的 UI 渲染证据。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3795/R1-h5-layout-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3795/R2-weapp-layout-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3795/R3-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3795/R4-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3795/pre-ready-3795.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3795.sh r1` | `docs/evidence/3795/R1-h5-layout-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_ROW_CONTRACT=1` `R1_H5_INPUT_FLEX_CONTRACT=1` `R1_H5_QUERY_BUTTON_CONTRACT=1` `R1_H5_SCAN_BUTTON_CONTRACT=1` `R1_H5_INPUT_ACCEPTS_SN=1` `R1_H5_QUERY_LOADING_TEXT=1` `R1_H5_BUTTON_WIDTH_STABLE=1` `R1_H5_NEGATIVE_OLD_LAYOUT_RED=1` `R1_RENDER_EXIT=0` | 9 个 token 取断言列值 | 行缺 flex/boxSizing、input 缺 `minWidth`/`flexBasis`、查询按钮缺 `flexShrink:0`/`whiteSpace:nowrap`/`minWidth:92px`、扫码按钮缺 `flexShrink:0`、长 SN 输入失败、加载态样式变化、旧布局负例未判红 → 对应 token 非期望值；vitest 失败 → `R1_RENDER_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3795.sh r2` | `docs/evidence/3795/R2-weapp-layout-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_WEAPP_ROW_CONTRACT=1` `R2_WEAPP_INPUT_FLEX_CONTRACT=1` `R2_WEAPP_QUERY_BUTTON_CONTRACT=1` `R2_WEAPP_SCAN_BUTTON_CONTRACT=1` `R2_WEAPP_QUERY_LOADING_STABLE=1` `R2_WEAPP_NEGATIVE_OLD_LAYOUT_RED=1` `R2_RENDER_EXIT=0` | 7 个 token 取断言列值 | weapp env style 契约任一缺失、加载态样式变化、旧布局负例未判红 → 对应 token 非期望值；vitest 失败 → `R2_RENDER_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3795.sh r3` | `docs/evidence/3795/R3-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_UNDEF=0` `R3_ESLINT_EXIT=0` `R3_SMOKE_EXIT=0` `R3_SMOKE_TESTS_PASS=1` | 4 个 token 取断言列值 | ESLint no-undef>0 或 exit 非 0、`npm run smoke` 失败/输出含 failed/无 passed → 对应 token 非期望值 | dev |
| R4 | `bash scripts/verify-3795.sh r4` | `docs/evidence/3795/R4-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_H5_BUILD_EXIT=0` `R4_H5_TARO_APP_JS=1` `R4_H5_VITE_BUILD_EXIT=0` `R4_H5_INDEX=1` `R4_WEAPP_BUILD_EXIT=0` `R4_WEAPP_PAGE_JS=1` `R4_WEAPP_RAW_HTML=0` | 7 个 token 取断言列值 | Taro H5/vite H5/weapp 任一构建失败或复用旧 dist、`dist-h5/js/app.js` 缺失、`dist/index.html` 缺失、`dist-weapp/pages-weapp/shipping-interface/index.js` 缺失、wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非期望值或 exit 非 0 | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3795 正文（Owner 2026-12-28 Block F 手动验收反馈） | 已读：H5 发货页查码输入框过宽挤压查询按钮致「查询」竖排；期望 375/390/430 同一行、查询文字单行、输入框可输入长 SN、weapp 不回归；验收建议含宽度不抖动 |
| 产品源码（唯一改动面） | `frontend-mobile/src/pages/ShippingInterface.jsx:203-223`（`git show origin/develop:...` 核对） | baseline 行容器 `flex gap-2`，Input `flex-1` 无 `minWidth`，两 Button 无 `flexShrink`/`nowrap`/`minWidth`；查询按钮文本 `lookupLoading ? '查询中...' : '查询'` |
| H5 渲染映射 | `frontend-mobile/src/taro-shim.js:5-7,96-103` | H5: `View`→`div`、`Text`→`span`、`Button`→`button`、`Input`→`input`；`Input` 为原生 `<input>`，其默认 `min-width:auto` 是挤压根因 |
| weapp 复用关系 | `frontend-mobile/src/pages-weapp/shipping-interface/index.tsx`；`frontend-mobile/src/pages/shipping-interface/index.tsx` | 两端共享同一 `ShippingInterface.jsx`，必须仅用跨端 Taro 组件与安全内联样式 |
| 测试基线 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/setup.js`；`frontend-mobile/scripts/page-smoke/staff-orders-search-prefix-3732.test.jsx` | jsdom + `@testing-library/react` 真实 `render(`/`fireEvent`/`screen`/`waitFor`；`@tarojs/components` alias 到 `taro-shim.js`；`env.isMiniProgram` 可切换（`Object.defineProperty`）；已有 layout style 断言先例 |
| 核心文档一致性 | `AGENTS.md` §核心文档；`docs/spec/ui/ui.md:238,275`；`docs/cases/h5-weapp-differences.md` §2 | 无核心文档冲突（UI 规格未定义该行布局）；无新增平台能力差异（共享同一样式修复）；本单无 Core Update，不改 README/后端/迁移 |
| 同类行排查 | `git grep -n "<Input className=\"flex-1" -- frontend-mobile/src/pages`；`ReceivingInterface.jsx:173-177`、`ReceivingRepairScan.jsx:142-146`、`RepairScan.jsx:121-125`、`MyRepairs.jsx:553-558` | 其余均为单按钮行（无 2 按钮 + 动态加宽文本组合），不满足本缺陷触发条件；本单不扩散修改（Out of Scope） |
| 构建产物语义（Rev 2 Plan Gap 修订） | `frontend-mobile/config/index.js:15`；`frontend-mobile/package.json`；`Makefile:227`；`scripts/verify-2502.sh:194-196` | Taro H5 `outputRoot=dist-h5`，实际产物为 `dist-h5/js/app.js`（无 HTML 入口，`dist-h5/index.html` 不存在）；vite 发布 H5 `npm run build` 产出 `dist/index.html`；weapp `npm run build:weapp` 产出 `dist-weapp/`；R4 三构建与三个产物断言一一对应 |
| R3 smoke 基线 | `frontend-mobile/scripts/page-smoke/order-detail-error-3756.test.jsx`；`frontend-mobile/src/pages/OrderDetail.jsx:33`；`git log origin/develop -- .../OrderDetail.jsx` | 基线 `75a0761a5` 缺 `ArrowLeft` import 导致既有测试失败；`origin/develop`（`42b6ae56e` 及其后）已修复；/work 先合入 `origin/develop` 再跑 R3，契约不变 |
| Tool Preflight / 盲区 | vitest jsdom + `@testing-library/react` 真实 `render(`；`MemoryRouter`；deferred fetch 桩；Node 22 ESLint JSON；`npm run smoke`；fresh 三构建（Taro H5 + vite H5 + weapp）+ wxml 探针 | 盲区 1：jsdom 无 CSS 布局引擎，R1/R2 断言渲染 DOM 的 inline style 契约与控件交互，不声称像素级截图；真机/浏览器像素观感归 acceptance 人工确认（Out of Scope）。盲区 2：weapp 原生渲染由 R2 env 渲染 + R4 fresh `build:weapp` + wxml 探针兜底。盲区 3：重命令（smoke/build/ESLint）必须经 `heavy-run.sh --scope host` 与 Node 22，analyze 阶段不执行；R4 构建命令与产物断言按 F9 三构建口径执行 |
| token 唯一源 | 本文 `## Evidence Contract` | 断言列 token 唯一源；runner `scripts/verify-3795.sh` 用 `scripts/verify-lib.sh` 对账并输出 `RESULT` |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 修复范围与层级 | Architect | 唯一产品改动文件 `frontend-mobile/src/pages/ShippingInterface.jsx` 的查码行（baseline `:203-223`）；不改业务 handler/API/文案/其它页面；不动 `docs/` 核心文档、后端、迁移、依赖 | 已锁定；若需改其它页面或 API → 回 Architect 另立 Issue |
| D2 布局契约（实现前锁定） | Architect | 行 `display:flex; alignItems:center; width:100%; gap:8px; boxSizing:border-box`；输入框 `flexGrow:1; flexShrink:1; flexBasis:'0%'; minWidth:0; boxSizing:border-box`；查询按钮 `flexShrink:0; whiteSpace:'nowrap'; minWidth:'92px'; boxSizing:border-box`；扫码按钮 `flexShrink:0; boxSizing:border-box`；三控件顺序输入→查询→扫码，不换行 | 已锁定；R1/R2 以真实 `render(` DOM style 契约断言；不得退化为仅改 class 或只改 H5 分支 |
| D3 文案与加载态 | Architect | 保持 `查询` / `查询中...` 文案与 `disabled={lookupLoading || !codeInput.trim()}` 逻辑；查询按钮 `minWidth:92px` 覆盖常态与加载态，按钮宽度不抖动；不改变查询/扫码业务逻辑 | 已锁定；R1/R2 加载态断言覆盖 |
| D4 weapp 兼容与禁区 | Architect | 共享页面继续只用 Taro `View`/`Input`/`Button`/`Text`；仅新增内联跨端安全样式，不新增 weapp 禁区类（`space-y`/分数类/`active:`/透明度/任意值类）；不改 `pages-weapp/shipping-interface/index.config.ts` | 已锁定；R2 + R4 wxml 探针覆盖 |
| D5 UI static exemption | Architect | R3（ESLint + smoke）与 R4（build + wxml 探针）标记 `evidence_type: static`，为回归/构建静态行、无 UI 行为声称；真实 UI 行为由 R1/R2 的 `render(`/`fireEvent`/`screen` 承担。给予 Architect 豁免（UI static exemption） | 已锁定，plan-lint 可验证 |
| D6 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend` 为流程/框架标签，非 checks 模块；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D7 真机/浏览器像素与验收 | Architect | jsdom 验证 DOM style 契约与交互；真机/浏览器窄屏像素观感由 acceptance 阶段人工确认（非代码未完成项）；R3/R4 不替代 R1/R2 | 记录于 Out of Scope，不阻塞代码验收 |
| D8 语义与两轮失败升级 | Architect | 本单无基线/目标口径混用；若 R1–R4 同一验收行连续两轮失败，按 `verification-matrix.md` §8 回 Architect 更新计划或输入，不叠局部补丁 | 已锁定 |
| D9 R4 构建语义（Rev 2 修订） | Architect | R4 同时执行三条 fresh 构建并分别断言产物：Taro H5 `npm run build:h5` → `dist-h5/js/app.js`（`R4_H5_TARO_APP_JS=1`）；vite H5 `npm run build` → `dist/index.html`（`R4_H5_INDEX=1`）；weapp `npm run build:weapp` → `dist-weapp/pages-weapp/shipping-interface/index.js` + wxml 探针。禁止再断言不存在的 `dist-h5/index.html` | 已锁定；R4 以三构建退出码与产物断言判定 |

## Out of Scope

- 不改 `frontend-mobile/src/pages/ReceivingInterface.jsx`、`ReceivingRepairScan.jsx`、`RepairScan.jsx`、`MyRepairs.jsx`、`Search.jsx` 等其它输入行（均非本缺陷触发形态；若后续复现按另立 Issue 处理，不在本单扩张）。
- 不改任何后端 handler/service/model/数据库迁移/API 端点/请求参数/响应结构；不改 `frontend-mobile/src/services/**`、`frontend-mobile/src/platform/**`、`frontend-mobile/src/taro-shim.js`。
- 不改 `frontend-mobile/src/pages-weapp/**` 独立副本（发货页共用共享 `.jsx`，无独立发货页实现）；不改 `pages-weapp/shipping-interface/index.config.ts`。
- 不改核心文档 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`、`docs/topics/h5-weapp-parity.md`、`README.md`（无冲突、无 Core Update）。
- 不新增/修改既有测试文件断言（只新增 `shipping-sn-layout-3795.test.jsx`）；不改 `H5PageHeader`/订单信息/物流/拍照/提交/取消/核身逻辑。
- 不在 `/work` 做真机截图/浏览器像素验收或预生产部署（acceptance 阶段人工确认）；不运行全量 `go test ./...` / 全量 Go gate（由批次 gate 承担）；analyze 阶段不运行任何重命令。

### Workload

- Size: S
- Basis: 1 个产品源文件（`ShippingInterface.jsx` 查码行内联样式）+ 1 个新增 page-smoke render 测试 + 1 个证据 runner（4 行合同/R1–R4 产物，R4 含 Taro H5 + vite H5 + weapp 三构建）+ 证据/预检文件；无后端/API/migration/外部依赖；按 `docs/ops/workload-sizing.md` 记为 S
- Confidence: high（根因、H5 映射、weapp 复用关系、既有测试模式均只读核对；仅真机/浏览器像素观感归 acceptance 人工）

### Files（变更文件清单）

- `frontend-mobile/src/pages/ShippingInterface.jsx`
- `frontend-mobile/scripts/page-smoke/shipping-sn-layout-3795.test.jsx`
- `scripts/verify-3795.sh`
- `docs/evidence/3795/plan.md`
- `docs/evidence/3795/R1-h5-layout-render.txt`
- `docs/evidence/3795/R2-weapp-layout-render.txt`
- `docs/evidence/3795/R3-regression.txt`
- `docs/evidence/3795/R4-build.txt`
- `docs/evidence/3795/evidence.json`
- `docs/evidence/3795/pre-ready-3795.json`

*Model: DeepSeek V4.1 Flash 1214*


