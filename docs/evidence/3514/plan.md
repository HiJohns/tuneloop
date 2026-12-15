## Accepted Plan (Rev 1)

Issue: #3514 — [Follow-up][UX] H5 终止态样式统一：/instrument「乐器不存在」风格与订单/内容终止态不一致
Checks-Index: v1

Tags: status:todo, size:S

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:S" --files "frontend-mobile/src/components/TerminalState.jsx,frontend-mobile/src/pages/Detail.jsx,frontend-mobile/src/pages-weapp/Detail.jsx,frontend-mobile/src/pages/ContentPage.jsx,frontend-mobile/src/pages/ReceiveConfirm.jsx,frontend-mobile/src/pages/ReturnConfirm.jsx,frontend-mobile/src/pages/StaffReceiveConfirm.jsx,frontend-mobile/src/pages/ReturnSettlement.jsx,frontend-mobile/scripts/page-smoke/terminal-state-3514.test.jsx,scripts/verify-3514.sh,scripts/verify-3514-layout.mjs" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S`：标签不在 `prompts/checks/index.tsv`，按 D10 登记，不静默忽略。
> - **已选中但触发器不匹配**：`SKIP:CHECK_TRIGGER_NOT_MATCHED frontend-diag`（模块触发词为 `ReferenceError`/`TypeError`/`Console` 报错/白屏；本单是纯样式统一，无运行时异常）、`SKIP:CHECK_TRIGGER_NOT_MATCHED api-path-check`（本单零请求/URL/参数改动，不新增 API 调用）。
> - `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：未选中即禁止打开，改为内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不新增/删除任何控件，只复用单一 `TerminalState` 组件；页面可达性与终止文案由 R1/R2 的 `render(` DOM 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：R1 新增页面级 `render(` 用例 + R3 全量 `npm run smoke`）、
>   `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：不改任何用户面文案，复用既有 `订单不存在` / `乐器不存在` / `暂无内容`，不新增 i18n key）、
>   `SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：非 section/label/locale/export/字段卡；单一共享组件只服务本单 7 个终止态）、
>   `SKIP:CHECK_NOT_SELECTED rich-content-check`（内联：不触碰富文本）、
>   `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：不改变跳转/操作流程，仅统一终止态样式）。
> - 本轮未执行 `npm run smoke` / `npm run build` / `npm run build:weapp` / `npx eslint` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `481bdce4c`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口为 Vite + `App-H5.jsx` 路由表；#3391/#3392/#3414/#3395 的终止态修复均已合入当前 HEAD | `frontend-mobile/src/main.jsx:3`；`git merge-base --is-ancestor f1ede618f HEAD` / `9bea07233` / `79e933440` / `46b6e675a` 均为真 |
| 2 | `/instrument`（H5 `pages/Detail.jsx`）缺参/乐器不存在终止态是裸 `<View className="p-4">乐器不存在</View>`，无全屏容器/居中/统一文字样式/背景 | `frontend-mobile/src/pages/Detail.jsx:194`（`if (!id)`）、`:202`（`if (!instrument)`） |
| 3 | weapp 详情独立实现（`pages-weapp/Detail.jsx`）同样为裸 `<View style={{ padding: 16 }}>乐器不存在</View>`；H5 与 weapp 不共享 Detail 实现 | `frontend-mobile/src/pages-weapp/Detail.jsx:196`、`:204`；`frontend-mobile/src/pages-weapp/detail/index.tsx:2` |
| 4 | #3391 的 `/receive` 终止态已是全屏居中样式：`backgroundColor: #FDFBF7` + `min-h-screen flex items-center justify-center` + `Text text-zinc-400 font-medium` | `frontend-mobile/src/pages/ReceiveConfirm.jsx:116-119` |
| 5 | #3391 的 `/content` 缺参分支目前是页内左上角 `暂无内容`，且 H5 保留返回 header；需要统一为全屏居中同时保留 H5 header 与 weapp 原生导航语义 | `frontend-mobile/src/pages/ContentPage.jsx:121-135`（H5 header 在 `:121-128`）、`:131-133`（`!key` 分支） |
| 6 | #3392/#3414 的 `/return`、`/staff/receive`、`/return-settlement` 终止态均各自内联重复 `min-h-screen flex items-center justify-center` + `text-zinc-400 font-medium`；`/return-settlement` 加载态文案无 `font-medium`，但本单不改加载态 | `frontend-mobile/src/pages/ReturnConfirm.jsx:156/162/170`；`frontend-mobile/src/pages/StaffReceiveConfirm.jsx:132/138/145`；`frontend-mobile/src/pages/ReturnSettlement.jsx:73/81/91` |
| 7 | 这些页面均为跨端共享 jsx，weapp 薄壳直接 import 同一组件（`ReceiveConfirm`/`ReturnConfirm`/`StaffReceiveConfirm`/`ReturnSettlement`/`ContentPage`）；修改终止态组件会同时作用于 H5 与 weapp，需保持两端都可用 | `frontend-mobile/src/pages-weapp/receive-confirm/index.tsx:2`、`return-confirm/index.tsx:2`、`staff-receive-confirm/index.tsx:2`、`return-settlement/index.tsx:2`、`content/index.tsx:2` |
| 8 | 既有终止态断言只断文本/无 spinner/请求数/不渲染表单，不断具体 class 或 DOM 结构 → 统一组件不会翻转既有断言 | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3391.test.jsx`、`missing-param-terminal-3392.test.jsx`、`detail-missing-param-3395.test.jsx`、`fetch-failure-terminal-3414.test.jsx` |
| 9 | 现有 `#root` 框架：`max-width:480px; margin:0 auto; background:#fff; min-height:100vh`；终止态根容器需自带 `#FDFBF7` 背景与 `min-h-screen` 才能覆盖全屏 | `frontend-mobile/src/index.css:24-29` |
| 10 | 测试档位：`vitest` include `scripts/page-smoke/**/*.test.jsx`；ESLint `no-undef: error` 且测试文件在 ignores；Taro v4 需 Node 22 | `frontend-mobile/vitest.config.js`、`frontend-mobile/eslint.config.mjs:70`、`AGENTS.md` §Node.js 版本要求 |
| 11 | 本机已有 Playwright Chromium，可沿用 `scripts/verify-3381-layout.mjs` 的 esbuild + Tailwind + Chromium 模式做真实布局与截图 | `~/.cache/ms-playwright/chromium_headless_shell-1255/chrome-headless-shell-linux64/chrome-headless-shell`；`scripts/verify-3381-layout.mjs:29-56` |
| 12 | 本单不涉及 API 调用改动；`api-path-check` 无触发点 | 改动仅终止态渲染/样式组件，`fetch`/`apiFetch` 调用行零改动 |
| 13 | 核心文档一致性：`AGENTS.md ## Core Documents` 中的 `docs/spec/ui/ui.md` 等均未规定「终止态「不得共用组件」」；`docs/spec/ui/ui.md` §2.1a 无与「全屏居中统一终止态」冲突的条款 → 无 Core Update Required，不改核心文档 | `docs/spec/ui/ui.md:137-160` |
| 14 | 跨端差异：若只改 H5 `Detail` 会让 `/instrument` 终止态与 weapp 不一致；本计划把 `pages-weapp/Detail.jsx` 同批改为同一 `TerminalState`，两端一致，不新增 `docs/cases/h5-weapp-differences.md` 条目 | 事实 #3/#7 |

## 同族扫描（终止态样式统一范围）

| 路由 / 页面 | 组件 | 终止分支 | 本单处置 |
|---|---|---|---|
| `/instrument`（H5） | `pages/Detail.jsx` | `!id`、`!instrument` | **改 `TerminalState`**（#3395 面） |
| `/pages-weapp/detail/index`（weapp） | `pages-weapp/Detail.jsx` | `!id`、`!instrument` | **同批改 `TerminalState`**（跨端对等，事实 #14） |
| `/receive` | `pages/ReceiveConfirm.jsx` | `!orderId` | **改 `TerminalState`**（#3391 面），`loading` 不变 |
| `/content` | `pages/ContentPage.jsx` | `!key` | **改 `TerminalState` + 保留 H5 header**（#3391 面） |
| `/return` | `pages/ReturnConfirm.jsx` | `!orderId`、`!order`（#3414） | **改 `TerminalState`** |
| `/staff/receive` | `pages/StaffReceiveConfirm.jsx` | `!orderId`、`!order`（#3414） | **改 `TerminalState`** |
| `/return-settlement` | `pages/ReturnSettlement.jsx` | `!orderId`、`!settlement`（#3414） | **改 `TerminalState`** |
| `/checkout`、`/renewal`、`/orders/:id`、`/staff/instrument`、`/payment`、`/repair-quote`、`/repair` 等 | 其他页面 | 其他终止态 | Out of Scope（非 #3395/#3391/#3392/#3414 范围，另行收敛） |

## 可达性（为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 浏览器打开 `/instrument`（无 `id` / `?id=` / `?id=null` / `?id=undefined`） | 缺参 | 裸 `p-4` 左上角「乐器不存在」 | 全屏 `#FDFBF7` 居中卡片式「乐器不存在」 |
| 浏览器打开 `/instrument?id=missing-id`（取数失败） | 有 `id` 但乐器为空 | 同上裸 `p-4` | 同上统一终止态 |
| 打开 `/receive`、`/return`、`/staff/receive`、`/return-settlement` 缺参或取数失败 | 缺参/伪 id | 已全屏居中但各页内联重复样式 | 同一 `TerminalState` 组件，视觉与 `/instrument` 一致 |
| 打开 `/content` 缺 `key` | 缺参 | 页内左上角「暂无内容」 | 全屏 `#FDFBF7` 居中「暂无内容」，H5 保留返回 header |
| weapp `pages-weapp/detail/index` 缺参 / 取数失败 | 缺参 | 裸 `padding:16` 左上角 | 同一 `TerminalState`（跨端对等） |

- 上游前置条件：无。全部为 React Router / Taro 直接可命中路由，缺参入口直接由地址栏/外链触发。

## 变更设计（实现前锁定）

### D1 单一共享组件 `frontend-mobile/src/components/TerminalState.jsx`

- 新增共享组件（单一 owner），导出默认 `TerminalState({ message, header = null })`：
  - 无 header：根 `<View data-testid="terminal-state" style={{ backgroundColor: '#FDFBF7' }} className="min-h-screen flex items-center justify-center">`，内含 `<Text className="text-zinc-400 font-medium">{message}</Text>`。
  - 有 header：根 `<View data-testid="terminal-state" style={{ backgroundColor: '#FDFBF7' }} className="min-h-screen flex flex-col">`，`{header}` + 内部 `<View className="flex-1 flex items-center justify-center">` 包同一 `<Text className="text-zinc-400 font-medium">{message}</Text>`。
- 仅使用 `<View>`/`<Text>` 与 weapp 允许的 Tailwind 类（`min-h-screen`/`flex`/`items-center`/`justify-center`/`text-zinc-400`/`font-medium`，无变体/透明度/任意值类）→ H5/weapp 两端通用。
- 组件不硬编码用户文案（`message` 由调用方传入），不改既有文案/i18n key。

### D2 覆盖文件（7 个页面 + 1 个组件）

- `frontend-mobile/src/pages/Detail.jsx`：`if (!id)` 与 `if (!instrument)` 两处 `return <TerminalState message="乐器不存在" />`；`if (loading)` 保持既有 `p-4` 不动（Out of Scope）。
- `frontend-mobile/src/pages-weapp/Detail.jsx`：同两处替换，`import TerminalState from '../components/TerminalState'`。
- `frontend-mobile/src/pages/ReceiveConfirm.jsx`：`if (!orderId)` 替换为 `<TerminalState message={t("订单不存在")} />`；`loading` 分支保持。
- `frontend-mobile/src/pages/ReturnConfirm.jsx`：`if (!orderId)` 与 `if (!order)` 两处替换为 `<TerminalState message={t("订单不存在")} />`。
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`：`if (!orderId)` 与 `if (!order)` 两处替换为 `<TerminalState message={t("订单不存在")} />`。
- `frontend-mobile/src/pages/ReturnSettlement.jsx`：`if (!orderId)` 与 `if (!settlement)` 两处替换为 `<TerminalState message="订单不存在" />`；`loading` 分支保持。
- `frontend-mobile/src/pages/ContentPage.jsx`：抽出 `const h5Header = !env.isMiniProgram ? (<View ...>返回 + 标题</View>) : null`；在 `!key` 时 `return <TerminalState message="暂无内容" header={h5Header} />`，主返回中复用同一 `h5Header`，保留 H5 返回 header 与 weapp 原生导航语义；`loading` 等分支不变。

### D3 既有行为与断言保持

- 所有终止文案原样：`乐器不存在`、`订单不存在`、`暂无内容`。
- 不改变请求时机/数量（缺参仍零请求；取数失败仍发出请求后进入终止态）。
- 不改变正常带参渲染、不新增/删除按钮/输入控件、不改路由/`App-H5.jsx`/`app.config.ts`。
- 既有 #3391/#3392/#3394/#3395/#3414 渲染断言文本/语义不变（R2 回归实证）。

### D4 新增 jsdom 渲染用例 `frontend-mobile/scripts/page-smoke/terminal-state-3514.test.jsx`

- 覆盖终止态入口：
  - H5 `/instrument`（无 `id`、`?id=null`、`?id=missing-id` 取数失败）、weapp `/pages-weapp/detail/index` 缺参；
  - `/receive` 缺 `order_id`；`/content` 缺 `key`；
  - `/return`、`/staff/receive`、`/return-settlement` 缺 `order_id` 且伪 `order_id` 取数失败（#3414 分支）；
- 对每个入口 `render(` 真实渲染（`@testing-library/react` + `MemoryRouter`；weapp 用 `taro-stub` 注入路由），断言：
  1. 出现预期终止文案；
  2. 存在 `[data-testid="terminal-state"]`，根容器具备 `min-h-screen`（有 header 时）+ 居中（`items-center`/`justify-center` 或在 `flex-1` 子容器上）且内联背景色为 `#FDFBF7`；
  3. 终止文案节点具备 `text-zinc-400` 与 `font-medium`；
  4. 缺参入口零业务请求且无「加载中...」；取数失败入口请求已发出后落终止态且不渲染表单/收据；
- 负例：同文件内联复刻修前裸样式组件 `<View className="p-4">乐器不存在</View>`（以及 `<View style={{ padding: 16 }}>乐器不存在</View>`），用同一 `assertUnifiedTerminal` 判定必须为 false（`R1_NAIVE_TERMINAL_RED=1`），证明判据可证伪。

### D5 真实 Chromium 布局 + 320/375 截图（`scripts/verify-3514-layout.mjs`）

- 沿用 `scripts/verify-3381-layout.mjs` 模式：esbuild 打包真实 `TerminalState` 组件（`src/components/TerminalState.jsx`）+ 真实 `src/taro-shim.js` + 生产 Tailwind CSS（`frontend-mobile/node_modules/.bin/tailwindcss -c tailwind.config.mjs -i src/index.css`），用本地 Chromium headless 打开页面。
- 在 `320x667` 与 `375x667` 两个窗口宽度各渲染一次（分别以 `乐器不存在` / `订单不存在` / `暂无内容` 文案验证，可选多次渲染同一组件），测量并输出：
  - 根容器宽 = 视口宽、文档无横向溢出；
  - 文案节点的水平中心与视口中心偏差 ≤ 2px，垂直中心与视口中心偏差 ≤ 2px；
  - 背景色 `#FDFBF7`（`rgb(253, 251, 247)`）、文字颜色为 zinc-400（`rgb(161, 161, 170)`）、字重 500；
  - 使用 Chromium `--screenshot` 分别落盘 `docs/evidence/3514/terminal-320.png` 与 `docs/evidence/3514/terminal-375.png`，并校验 PNG magic 与 IHDR 宽/高分别为 320/667 与 375/667。
- 负例：同一 harness 渲染裸 `p-4` 变体，测得其不满足居中/全屏背景判定（`R7_NAIVE_BARE_LAYOUT_RED=1`）。
- 说明：R1 已证明 7 个页面均渲染同一 `TerminalState`；R7 以真实生产组件 + 真实 Tailwind CSS 在 Chromium 证明其几何与配色，并产出 320/375 视觉对照截图。

### D6 不改核心文档 / 不改跨端差异文档

- `docs/spec/ui/ui.md`（核心文档）无冲突条款且本 Issue 正文无 `## Core Update` / `## 核心修改` → 不修改核心文档；核心文档一致性扫描结论见事实 #13。
- `docs/cases/h5-weapp-differences.md`：`pages-weapp/Detail.jsx` 同批统一，新行为两端一致；共享页面两端同组件，无新增差异 → 不改该文件（事实 #14）。

### D7 不改验收工具/规则

- `~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/tests/**` 零 diff。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 统一终止态组件接入 7 个页面（缺参 + 取数失败分支）：统一全屏容器/居中/文字样式，文案不变，负例裸样式判红 | `frontend-mobile/src/components/TerminalState.jsx`、`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/src/pages/ReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/terminal-state-3514.test.jsx` | `bash scripts/verify-3514.sh r1`（内部 `vitest run` 单文件 `-t '^R1'` + `render(` jsdom 多页面渲染） | 修后工作树；fetch 桩由 `setup.js` 安装，取数失败用例覆盖 404 响应 | H5 + weapp（jsdom 渲染共享源） | `R1_UNIFIED_TERMINAL=1`、`R1_TEXTS_PRESERVED=1`、`R1_ZERO_FETCH_MISSING_PARAM=1`、`R1_FETCH_FAILURE_TERMINAL=1`、`R1_WEAPP_DETAIL_PARITY=1`、`R1_NAIVE_TERMINAL_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3514/R1-terminal-unified.txt` |
| R2 既有终止态用例零回归（#3391/#3392/#3395/#3414 四个既有测试文件全部 PASS） | 既有测试文件：missing-param-terminal-3391 / missing-param-terminal-3392 / detail-missing-param-3395 / fetch-failure-terminal-3414（均不修改） | `bash scripts/verify-3514.sh r2`（`vitest run` 四个既有文件） | 修后工作树 | H5 + weapp（既有断言） | `R2_EXISTING_FILES_PASSED=4`、`R2_EXISTING_VITEST_EXIT=0` | `docs/evidence/3514/R2-existing-terminal-regression.txt` |
| R3 全量 page-smoke 回归通过（含本单新增用例） | `frontend-mobile/scripts/page-smoke/terminal-state-3514.test.jsx`、`scripts/verify-3514.sh` | `bash scripts/verify-3514.sh r3`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom） | `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3514/R3-smoke.txt` |
| R4 改动源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/components/TerminalState.jsx`、`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/src/pages/ReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnConfirm.jsx`、`frontend-mobile/src/pages/StaffReceiveConfirm.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx` | `bash scripts/verify-3514.sh r4`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共享源 | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=8` | `docs/evidence/3514/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3514.sh` | `bash scripts/verify-3514.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R5_H5_BUILD_EXIT=0` | `docs/evidence/3514/R5-h5-build.txt` |
| R6 weapp 构建通过、产物无原生 HTML 标签、详情页 bundle 存在 | `scripts/verify-3514.sh` | `bash scripts/verify-3514.sh r6`（`npm run build:weapp` + wxml 原生标签探针 + bundle 存在断言，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R6_WEAPP_BUILD_EXIT=0`、`R6_WEAPP_NATIVE_TAGS=0`、`R6_WEAPP_PAGE_BUNDLE=1` | `docs/evidence/3514/R6-weapp-probe.txt` |
| R7 真实 Chromium 320/375 布局测量 + 截图对照：共享终止态全屏、水平/垂直居中、背景与文字样式一致；裸 `p-4` 负例判红 | `frontend-mobile/src/components/TerminalState.jsx`、`scripts/verify-3514-layout.mjs` | `bash scripts/verify-3514.sh r7`（esbuild + Tailwind CSS + Chromium headless 两档视口） | 修后工作树；`313x667`/`375x667` 两档窗口 | H5（真实 Chromium 布局） | `R7_SCREENSHOT_320_OK=1`、`R7_SCREENSHOT_375_OK=1`、`R7_CENTER_320_OK=1`、`R7_CENTER_375_OK=1`、`R7_BG_TEXT_320_OK=1`、`R7_BG_TEXT_375_OK=1`、`R7_NAIVE_BARE_LAYOUT_RED=1`、`R7_LAYOUT_EXIT=0` | `docs/evidence/3514/R7-layout-screenshots.txt`（并生成 `docs/evidence/3514/terminal-320.png`、`docs/evidence/3514/terminal-375.png`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩（`setup.js`）默认返回 `fixtures.*`；取数失败用例覆盖 `/orders/missing-id`、`/user/settlements/missing-id/calculate`、`/public/instruments/missing-id` 为 404 `40400`；入口矩阵：H5 `/instrument`（无 id）、`/instrument?id=null`、`/instrument?id=missing-id`，weapp `/pages-weapp/detail/index`，`/receive`，`/content`，`/return?order_id=`，`/return?order_id=missing-id`，`/staff/receive?order_id=`，`/staff/receive?order_id=missing-id`，`/return-settlement?order_id=`，`/return-settlement?order_id=missing-id` | `render(<MemoryRouter initialEntries={[entry]}><Routes>...真实页面组件...</Routes></MemoryRouter>)`；weapp `render(<DetailWeapp />)`（Taro router stub） | `docs/evidence/3514/R1-terminal-unified.txt` | 每个入口命中预期终止文案；根 `[data-testid="terminal-state"]` 存在；根 `className` 含 `min-h-screen` + 居中类且背景为 `#FDFBF7`（有 header 时居中类在 `flex-1` 子容器）；终止文案节点 `className` 含 `text-zinc-400` 与 `font-medium`；缺参入口 `fetch` 调用数 0；取数失败入口请求已发且终止态可见；无提交表单/收据；负例裸样式判定 false | 任何页面终止态仍是 `<View className="p-4">` 或缺 `data-testid="terminal-state"`/背景/居中类/`text-zinc-400`/`font-medium` → `R1_UNIFIED_TERMINAL=0`；内联 `NaiveTerminal` 被同一判据判绿 → `R1_NAIVE_TERMINAL_RED=0`；改变任意既有终止文案 → `R1_TEXTS_PRESERVED=0` |
| R2 | 既有四个终止态测试文件 + `setup.js` 默认桩 | `npx vitest run` 四个文件（`missing-param-terminal-3391/3392`、`detail-missing-param-3395`、`fetch-failure-terminal-3414`） | `docs/evidence/3514/R2-existing-terminal-regression.txt` | 四个文件均通过，退出码 0 | 改动任一既有断言文本/行为导致文件失败 → `R2_EXISTING_FILES_PASSED<4` 或 `R2_EXISTING_VITEST_EXIT` 非 0 |
| R3 | 修后工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量 | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3514/R3-smoke.txt` | 全量 smoke 通过，汇总存在 passed 文件且无 failed 行 | 新用例未收录 → `R3_SMOKE_PASSED_FILES_POSITIVE=0`；任一用例失败 → `R3_SMOKE_EXIT` 非 0 或 `R3_SMOKE_FAILED_TOKENS` 非 0 |
| R4 | 修后 fix commit 工作树 + Node 22；8 个改动源文件 | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3514/R4-eslint.txt` | 退出码 0、`no-undef` 命中 0、文件数 8 | 漏 import 组件或未定义变量 → `R4_ESLINT_NO_UNDEF` 非 0；漏 lint 文件 → `R4_ESLINT_FILES<8` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3514/R5-h5-build.txt` | 退出码 0 | 语法/import 错误 → `R5_H5_BUILD_EXIT` 非 0 |
| R6 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + `dist-weapp/pages-weapp/detail/index.js` 存在断言 | `docs/evidence/3514/R6-weapp-probe.txt` | 构建 exit 0；wxml 不含原生 HTML 交互/媒体标签（`base.wxml` 除外）；detail bundle 存在 | Taro 编译失败或组件含原生标签 → `R6_WEAPP_BUILD_EXIT` 非 0 或 `R6_WEAPP_NATIVE_TAGS` 非 0；详情页未进产物 → `R6_WEAPP_PAGE_BUNDLE=0` |
| R7 | `TerminalState` 真实组件 + 真实 `src/taro-shim.js` + 生产 Tailwind CSS；两档视口 `320x667`、`375x667`；负例裸 `p-4` 变体 | `node scripts/verify-3514-layout.mjs`（由 `bash scripts/verify-3514.sh r7` 调用），Chromium headless `--screenshot` | `docs/evidence/3514/R7-layout-screenshots.txt`（截图 `terminal-320.png`、`terminal-375.png`） | 两档视口截图存在且 IHDR 尺寸正确；根宽 = 视口宽；文案水平/垂直中心误差 ≤2px；背景 `#FDFBF7`、文字 `zinc-400`、字重 500；负例裸 `p-4` 不满足居中/全屏背景判定 | 截图缺失/尺寸不符或布局从不居中 → 对应 `R7_SCREENSHOT_*` / `R7_CENTER_*` / `R7_BG_TEXT_*` 非 1；裸 `p-4` 被判为统一终止态 → `R7_NAIVE_BARE_LAYOUT_RED=0` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` 多页面 jsdom 渲染 + `data-testid`/class/背景/文案/请求断言 + 裸样式负例 |
| R2 | render | 四个既有终止态测试文件 vitest 回归 |
| R3 | render | 全量 page-smoke |
| R4 | build | ESLint 8 文件 |
| R5 | build | Vite H5 构建 |
| R6 | build | weapp 构建 + wxml 探针 + bundle 存在 |
| R7 | render | 真实 Chromium 布局测量 + PNG 截图（320/375） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3514/R1-terminal-unified.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3514/R2-existing-terminal-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3514/R3-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3514/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3514/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3514/R6-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3514/R7-layout-screenshots.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3514.sh r1` | `docs/evidence/3514/R1-terminal-unified.txt` | `R1_UNIFIED_TERMINAL=1`、`R1_TEXTS_PRESERVED=1`、`R1_ZERO_FETCH_MISSING_PARAM=1`、`R1_FETCH_FAILURE_TERMINAL=1`、`R1_WEAPP_DETAIL_PARITY=1`、`R1_NAIVE_TERMINAL_RED=1`、`R1_VITEST_EXIT=0` | 全部为 1，`R1_VITEST_EXIT=0` | 任一终止态仍为裸 `p-4`/`padding:16` 或缺统一类 → `R1_UNIFIED_TERMINAL=0`；内联负例被判绿 → `R1_NAIVE_TERMINAL_RED=0`；文案被改 → `R1_TEXTS_PRESERVED=0` | dev |
| R2 | `bash scripts/verify-3514.sh r2` | `docs/evidence/3514/R2-existing-terminal-regression.txt` | `R2_EXISTING_FILES_PASSED=4`、`R2_EXISTING_VITEST_EXIT=0` | `4` / `0` | 任一个既有测试文件失败 → `R2_EXISTING_FILES_PASSED` < 4 或 `R2_EXISTING_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3514.sh r3` | `docs/evidence/3514/R3-smoke.txt` | `R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0` | `0` / `1` / `0` | 新用例未收录 → `R3_SMOKE_PASSED_FILES_POSITIVE=0`；有失败汇总 → `R3_SMOKE_EXIT` 非 0 或 `R3_SMOKE_FAILED_TOKENS` 非 0 | dev |
| R4 | `bash scripts/verify-3514.sh r4` | `docs/evidence/3514/R4-eslint.txt` | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=8` | `0` / `0` / `8` | 漏 import/未定义标识符 → `R4_ESLINT_NO_UNDEF` 非 0；文件数不足 → `R4_ESLINT_FILES` 非 8 | dev |
| R5 | `bash scripts/verify-3514.sh r5` | `docs/evidence/3514/R5-h5-build.txt` | `R5_H5_BUILD_EXIT=0` | `0` | 构建失败 → `R5_H5_BUILD_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3514.sh r6` | `docs/evidence/3514/R6-weapp-probe.txt` | `R6_WEAPP_BUILD_EXIT=0`、`R6_WEAPP_NATIVE_TAGS=0`、`R6_WEAPP_PAGE_BUNDLE=1` | `0` / `0` / `1` | weapp 引入原生 HTML 标签 → `R6_WEAPP_NATIVE_TAGS` 非 0；详情页未进产物 → `R6_WEAPP_PAGE_BUNDLE=0` | dev |
| R7 | `bash scripts/verify-3514.sh r7` | `docs/evidence/3514/R7-layout-screenshots.txt` | `R7_SCREENSHOT_320_OK=1`、`R7_SCREENSHOT_375_OK=1`、`R7_CENTER_320_OK=1`、`R7_CENTER_375_OK=1`、`R7_BG_TEXT_320_OK=1`、`R7_BG_TEXT_375_OK=1`、`R7_NAIVE_BARE_LAYOUT_RED=1`、`R7_LAYOUT_EXIT=0` | 全部为 1，`R7_LAYOUT_EXIT=0` | 截图缺失/尺寸不符 → `R7_SCREENSHOT_*` 非 1；布局不居中/背景文字不符 → `R7_CENTER_*` 或 `R7_BG_TEXT_*` 非 1；裸 `p-4` 被判绿 → `R7_NAIVE_BARE_LAYOUT_RED=0` | dev |

### Assertions

- **R1**：`R1_UNIFIED_TERMINAL=1`、`R1_TEXTS_PRESERVED=1`、`R1_ZERO_FETCH_MISSING_PARAM=1`、`R1_FETCH_FAILURE_TERMINAL=1`、`R1_WEAPP_DETAIL_PARITY=1`、`R1_NAIVE_TERMINAL_RED=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出的 DOM**（终止文案、`[data-testid="terminal-state"]`、className、inline backgroundColor）与真实请求数，不是源码 grep。所有页面入口逐一 `render(`；缺参入口 `global.fetch.mock.calls.length===0` 且 `queryByText('加载中...')===null`；取数失败入口断言请求 URL 已出现、终止文案可见、不渲染表单/收据。
  - 统一样式判定 `assertUnifiedTerminal(root, textNode)`：`root` 存在；`root.style.backgroundColor` 等价 `#FDFBF7`；`root.className` 含 `min-h-screen` 与 `flex`，并且要么 `items-center`+`justify-center` 同时在 root，要么 root 含 `flex-col` 且内部存在 `flex-1` + `items-center` + `justify-center` 子容器；`textNode.className` 同时含 `text-zinc-400` 与 `font-medium`。
  - 负例：内联 `NaiveTerminal` 复刻修前裸样式，`assertUnifiedTerminal` 必须 false。
- **R2**：`R2_EXISTING_FILES_PASSED=4`、`R2_EXISTING_VITEST_EXIT=0`（四个既有测试文件各自 vitest 通过）。
- **R3**：`R3_SMOKE_EXIT=0`、`R3_SMOKE_PASSED_FILES_POSITIVE=1`、`R3_SMOKE_FAILED_TOKENS=0`。
- **R4**：`R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=8`。
- **R5**：`R5_H5_BUILD_EXIT=0`。
- **R6**：`R6_WEAPP_BUILD_EXIT=0`、`R6_WEAPP_NATIVE_TAGS=0`、`R6_WEAPP_PAGE_BUNDLE=1`。
- **R7**：`R7_SCREENSHOT_320_OK=1`、`R7_SCREENSHOT_375_OK=1`、`R7_CENTER_320_OK=1`、`R7_CENTER_375_OK=1`、`R7_BG_TEXT_320_OK=1`、`R7_BG_TEXT_375_OK=1`、`R7_NAIVE_BARE_LAYOUT_RED=1`、`R7_LAYOUT_EXIT=0`；PNG 尺寸分别 320x667 / 375x667；几何中心误差 ≤ 2px。
- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；runner `source scripts/verify-lib.sh` + `verify_lib_finish 3514`；token 唯一源 = 本计划合同。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3514/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|------|------|------------------|
| 终止态现状 | `frontend-mobile/src/pages/Detail.jsx:194/202`、`pages-weapp/Detail.jsx:196/204`、`ContentPage.jsx:131-133`、`ReceiveConfirm.jsx:116-119`、`ReturnConfirm.jsx:156-174`、`StaffReceiveConfirm.jsx:132-147`、`ReturnSettlement.jsx:73-93` | 见事实 #2–#6 |
| 共享页面与 weapp 薄壳 | `frontend-mobile/src/pages-weapp/{receive-confirm,return-confirm,staff-receive-confirm,return-settlement,content}/index.tsx` | 均 import 共享 jsx → 改动影响两端，组件只用 `<View>`/`<Text>` |
| 既有断言 | 四个 page-smoke 文件 | 只断言文本/无 spinner/请求数/不渲染表单；无 class 断言 → 无需翻转旧断言 |
| 路由与 H5 入口 | `App-H5.jsx`、`main.jsx` | 不新增/修改路由 |
| 布局工具先例 | `scripts/verify-3381-layout.mjs` | esbuild 打包真实组件 + 生产 Tailwind CSS + Chromium headless；本单沿用 |
| 视觉基线 | `frontend-mobile/src/index.css:24-29` | `#root` 宽 480 居中白底；终止态根容器需要 `#FDFBF7` + `min-h-screen` |
| 核心文档 | `AGENTS.md ## Core Documents`、`docs/spec/ui/ui.md` §2.1a | 无冲突；不改核心文档（事实 #13） |

**差异核对与损坏输入拒绝**

- Issue 正文所写「#3391/#3392/#3414 为居中卡片式」中，`ContentPage` 实际为页内左上角（事实 #5）→ 本计划按 Issue 期望的「全屏容器、居中、统一文案颜色/字号」统一，同时保留 H5 header（D2），不改变文案。
- 本单不修改任何 API 调用；如实现时发现需要改请求参数/新增端点 → 视为范围漂移，回 Architect。
- 若 R7 截图尺寸/布局判定失败（Chromium 缺失 → exit 2 基础设施错误不得当通过），按 `scripts/verify-3381-layout.mjs` 的 `CHROMIUM_NOT_FOUND` 处理并要求重跑，不写假 PASS。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git log/show/merge-base`、`grep`、`sed`、`ls`、`bash ~/.config/opencode/scripts/select-checks.sh`、`issue-context.sh`、`plan-lint.sh`（草稿自检）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `npx eslint` / Chromium）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）并 `nvm use 22`；Chromium 运行也纳入 heavy-run。
- 盲区：jsdom 不做布局计算，R1 只证明结构/样式类/文案/请求；布局与视觉由 R7 真实 Chromium + 生产 Tailwind CSS 证明；weapp 真机视觉不在本单，R6 只证明 weapp 构建与无原生 HTML 标签。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 新增单一共享组件 `TerminalState` 作为终止态样式唯一 owner（全屏 `#FDFBF7`、居中、`text-zinc-400 font-medium`），7 个页面统一复用 | Architect | Issue 期望「同一组件或同一套 class/style」；共享组件最不易漂移 | 若审计要求不新增组件只复制 class → 回 Architect（会重新产生多处重复） |
| **D2** 覆盖 `/instrument` + #3391/#3392/#3414 全部终止分支；`ContentPage` 通过 `header` 属性保留 H5 返回 header | Architect | Issue 明确范围；`ContentPage` 既有 H5 header 语义需保留（#3391） | 若审计要求 `ContentPage` 取消 header → 回 Architect（会改变返回导航） |
| **D3** weapp `pages-weapp/Detail.jsx` 与 H5 同批改为同一 `TerminalState`，避免新增 H5↔weapp 视觉差异 | Architect | 共享组件跨端可用；只改 H5 会产生未登记差异，触发 `docs/cases/h5-weapp-differences.md` 强制同步 | 若审计认为越界 → 回 Architect（需在差异文档登记或拆单） |
| **D4** 不改加载态（`加载中...`）、不改任何文案/i18n key、不改业务请求逻辑 | Architect | Issue 要求「保持现有终止文案不变、不改变业务行为与测试断言」 | 若审计要求加载态也统一 → 另立 Issue |
| **D5** R7 用 `TerminalState` 真实组件 + 生产 Tailwind CSS 在 Chromium 测量并截图 320/375；R1 证明 7 页面均挂载该组件 | Architect | 共享组件使页面视觉一致性由构造保证；避免 bundling antd/Detail 的脆弱性 | 若审计要求逐页截图 → 回 Architect 扩 R7（工作量大且非本单核心） |
| **D6** 不改核心文档 `docs/spec/ui/ui.md` 与 `docs/cases/h5-weapp-differences.md` | Architect | 核心文档无冲突且 Issue 无 `## Core Update`；两端 Detail 同步后无新增差异 | 若审计坚持登记 ui.md 口径 → 回 Architect 要求补 `## Core Update` |
| **D7** 证据 7 行由 `scripts/verify-3514.sh` 生成；R7 额外产出 `terminal-320.png` / `terminal-375.png` 列入 Files | Architect | #3046 token 唯一源 = 合同；Issue 验收要 320/375 截图对照 | 若审计要求每张截图单独合同行 → 回 Architect 拆分行 |
| **D8** 重命令经 `heavy-run.sh` + Node 22 + host 锁 | Architect | `AGENTS.md` §6.1 host 锁只覆盖单条命令；Taro v4 需 Node 22 | 若审计要求跳过锁 → 不得 |
| **D9** 语义权威 = `target_semantics`（统一终止态视觉口径） | Architect | 不引用历史基线；Issue 已明确期望 | 若审计按历史基线评 → 回 Architect（会让裸样式被放过） |
| **D10** `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` | Architect | 标签只标注状态/规模，不派生检查模块 | 已登记 |
| **D11** 不改验收工具/规则（plan-lint / pre-ready-check / scripts/tests / verify-lib / contract-tokens） | Architect | 验收规则独立性 | 任何工具改动 → REJECT |

## Out of Scope

- 不覆盖其他页面的终止态/加载态：`Checkout`、`Renewal`、`OrderDetail`、`StaffInstrumentDetail`、`Payment`、`RepairQuote`、`RepairWorkflow`、`Profile` 等（非 #3395/#3391/#3392/#3414 明确范围，另行收敛）；本单只统一 `/instrument` 与 #3391/#3392/#3414 涉及的 7 个页面终止态（+ weapp Detail 对等面）。
- 不改加载态 `加载中...` 样式、不改任何文案/i18n key、不增删页面/路由/控件。
- 不改后端、API、DB、migration；零请求改动。
- 不改 `docs/spec/ui/ui.md`、不改 `docs/cases/h5-weapp-differences.md`（D6）。
- 不新增依赖，不改 `package.json` / `package-lock.json`。
- 不做 weapp 真机视觉验收（R6 仅构建 + 无原生标签；真机不在本单）。
- 不改验收工具/规则（D11）。

## Files（变更文件清单）

- `frontend-mobile/src/components/TerminalState.jsx`
- `frontend-mobile/src/pages/Detail.jsx`
- `frontend-mobile/src/pages-weapp/Detail.jsx`
- `frontend-mobile/src/pages/ContentPage.jsx`
- `frontend-mobile/src/pages/ReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ReturnConfirm.jsx`
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ReturnSettlement.jsx`
- `frontend-mobile/scripts/page-smoke/terminal-state-3514.test.jsx`
- `scripts/verify-3514.sh`
- `scripts/verify-3514-layout.mjs`
- `docs/evidence/3514/plan.md`
- `docs/evidence/3514/evidence.json`
- `docs/evidence/3514/pre-ready-3514.json`
- `docs/evidence/3514/R1-terminal-unified.txt`
- `docs/evidence/3514/R2-existing-terminal-regression.txt`
- `docs/evidence/3514/R3-smoke.txt`
- `docs/evidence/3514/R4-eslint.txt`
- `docs/evidence/3514/R5-h5-build.txt`
- `docs/evidence/3514/R6-weapp-probe.txt`
- `docs/evidence/3514/R7-layout-screenshots.txt`
- `docs/evidence/3514/terminal-320.png`
- `docs/evidence/3514/terminal-375.png`

### Workload

- Size: S
- Basis: 1 个新共享组件 + 7 个页面替换终止态分支 + 1 个新增 jsdom 用例文件 + 1 个 runner + 1 个 Chromium 布局脚本；7 条证据行（2 渲染、1 全量 smoke、1 ESLint、1 H5 构建、1 weapp 构建、1 真实 Chromium 布局+截图）；无 API/DB/migration/路由/依赖变更
- Confidence: high

## Dependencies

无

*Model: deepseek/deepseek-flash*

