## Accepted Plan (Rev 1)

Issue: #3702 — 小程序端订单管理搜索框无法输入内容
Checks-Index: v1

Tags: bug, code:js, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:js,ui,bug" --files "frontend-mobile/src/pages/StaffOrders.jsx,frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx,scripts/verify-3702.sh,docs/spec/ui/ui.md,docs/evidence/3702/plan.md,docs/evidence/3702/R1-h5-search.txt,docs/evidence/3702/R2-weapp-search.txt,docs/evidence/3702/R3-regression-build.txt,docs/evidence/3702/R4-static-docs.txt,docs/evidence/3702/evidence.json,docs/evidence/3702/pre-ready-3702.json" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * `WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤处理并记录：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（本单同步核心文档 `docs/spec/ui/ui.md`，见 `## Core Update`，由 R4 静态断言）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` / `render-smoke-check`（R1/R2 用 vitest jsdom 真实 `render(` + `fireEvent` 验证 H5/weapp 两形态输入与搜索控件可达可点，R3 用 fresh `build:weapp` + wxml 探针）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（不新增 locale 分支，沿用既有中文文案）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无 section/locale/export 体系变更）；`SKIP:CHECK_NOT_SELECTED fn-contract-check`（不改 async 函数返回类型与调用约定）；`SKIP:CHECK_NOT_SELECTED api-path-check`（不新增/修改 API 路径，沿用 `GET /api/warehouse/orders`）；其余 dropped 模块与本单范围无关，均执行内联最小步骤。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / plan-lint；未运行 `go build/test`、`npm`、`vitest`、`make`、全量 pre-ready，未创建 worktree。
> * `[Core Update Required]`：本单同步更新核心文档 `docs/spec/ui/ui.md` §3.12 搜索栏口径，详见 `## Core Update`。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `68018f379`）

| # | 事实 | 位置（可复现） |
|---|------|----------------|
| F1 | 订单管理页搜索框使用原生 HTML `<input type="text">` + React `onChange` + `onKeyDown`，未使用 Taro `Input` 组件；`Input` 已从 `@tarojs/components` 导入但未使用 | `frontend-mobile/src/pages/StaffOrders.jsx:4,191-198` |
| F2 | `StaffOrders.jsx` 是 H5 与 weapp 共享唯一实现：H5 由 `App-H5.jsx` 路由 `/staff/orders` 挂载；weapp 由 `pages-weapp/staff-orders/index.tsx` 直接 import 并包 `PageShell` | `frontend-mobile/src/pages/StaffOrders.jsx`；`frontend-mobile/src/App-H5.jsx:313`；`frontend-mobile/src/pages-weapp/staff-orders/index.tsx:2`；`frontend-mobile/src/app.config.ts:34` |
| F3 | weapp 构建不 alias `@tarojs/components`（走 Taro 原生组件）；H5 由 `taro-shim.js` 把 Taro `Input` 映射为原生 `<input>`；平台 `getInputValue` 在 weapp 读 `e.detail?.value`、H5 读 `e.target?.value` | `frontend-mobile/config/index.js:33`；`frontend-mobile/src/taro-shim.js:107-113`；`frontend-mobile/src/platform/index.weapp.js:355`；`frontend-mobile/src/platform/browser.js:177` |
| F4 | 现有 `handleSearch` 只读 `searchInput` 状态并 trim 后跳转：weapp → `/pages-weapp/order-detail/index?id=<id>`，H5 → `/staff/orders/<id>`；空值直接返回；weapp 详情页路由已注册 | `frontend-mobile/src/pages/StaffOrders.jsx:114-122`；`frontend-mobile/src/app.config.ts:17`；`frontend-mobile/src/pages-weapp/order-detail/index.tsx` |
| F5 | 原生 `<input>` 在 weapp 可达路径违反 AGENTS 跨端规则；同页“扫码”按钮仅在 `env.isWechatBrowser` 显示（weapp 为 false），页面当前无显式可见搜索提交按钮，搜索只能依赖键盘事件 | `frontend-mobile/src/pages/StaffOrders.jsx:191-205`；`frontend-mobile/src/platform/index.weapp.js:311-312`；`frontend-mobile/src/platform/browser.js:280-281` |
| F6 | 同仓已有正确搜索输入先例：`TransitWorkbench.jsx` 使用 Taro `Input` + `getInputValue(e)`；`pages-weapp/search/Search.jsx` 使用 Taro `Input` + `confirmType="search"` + `onConfirm` | `frontend-mobile/src/pages/TransitWorkbench.jsx:72-78`；`frontend-mobile/src/pages-weapp/search/Search.jsx:42` |
| F7 | `docs/spec/ui/ui.md` §3.12 规定订单列表页有“顶部搜索栏：手动输入订单号 + 扫码按钮”，但未写明跨端 Taro `Input`、搜索按钮与空值不跳转；核心文档需同步 | `docs/spec/ui/ui.md:3183-3198`（搜索栏行 `:3195`） |
| F8 | 既有 page-smoke 未覆盖 `StaffOrders` 搜索框输入/提交；只覆盖 chips scrollX（#3476）与触底分页（#3372），本单不改既有测试文件 | `frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`；`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx` |
| F9 | 订单列表后端端点 `GET /api/warehouse/orders` 已存在（`backend/main.go:737`），本单不改后端/API/DB | `backend/main.go:737` |

## 1. 变更设计（实现前锁定）

### B1 `frontend-mobile/src/pages/StaffOrders.jsx`（唯一产品源文件改动）

文件：`frontend-mobile/src/pages/StaffOrders.jsx`。

1. **跨端输入控件**：将 `:191-198` 的原生 `<input type="text" ... onChange=... onKeyDown=...>` 替换为 `@tarojs/components` 的 `<Input>`（文件头部已导入，保持无新增依赖）：
   - `value={searchInput}` 受控；
   - `onInput={e => setSearchInput(getInputValue(e))}`；`getInputValue` 从 `../platform` 导入（weapp 读 `e.detail.value`，H5 读 `e.target.value`）；
   - placeholder 保持「输入订单号搜索」，样式保留既有 `className="w-full pl-9 pr-3 py-2 bg-zinc-50 rounded-lg text-sm"` 与左侧 `Search` 图标定位；不加 weapp 样式禁区类（无 `space-y` / 分数类 / `active:` / 透明度 / 任意值新增）。
2. **跨端提交语义**：
   - H5：保留 Enter 提交，使用 `onKeyDown={e => e.key === 'Enter' && handleSearch()}`；
   - weapp：传入 `confirmType="search"` 与 `onConfirm={e => handleSearch(getInputValue(e))}`（或以事件值调用统一 handler），键盘确认可直接触发搜索；
   - 条件 props 用 `env.isMiniProgram ? { confirmType: 'search', onConfirm: ... } : { onKeyDown: ... }` 展开，避免 H5 shim 透传未知 `onConfirm` 事件导致 React 告警。
3. **可见可点搜索按钮**：在输入框右侧（扫码按钮之前，weapp 下扫码按钮隐藏时仍可见）新增 Taro `View` + `Text`「搜索」按钮，`onClick={() => handleSearch()}`，样式 `px-3 py-2 bg-black rounded-lg flex items-center justify-center flex-shrink-0` + 文本 `text-xs font-bold text-white`；不依赖 className 固定高度（无需 weapp 按钮高度陷阱），不使用原生 `<button>`。
4. **统一搜索处理**：整理 `handleSearch` 支持可选值参数（`const handleSearch = (rawValue) => { const id = String(rawValue ?? searchInput).trim(); if (!id) return; ... }`），保持既有跳转目标不变：
   - H5：`navigate(`/staff/orders/${id}`)`；
   - weapp：`Taro.navigateTo({ url: `/pages-weapp/order-detail/index?id=${id}` })`；
   - 空串/纯空白不跳转；`handleQRScan` 保持原样。
5. **不改**：订单列表请求/分页/筛选/卡片渲染/BottomNav/扫码按钮逻辑、不新增 API、不改其他页面。

### B2 新增 `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`

复用 `scripts/page-smoke` vitest/jsdom 模式（`@testing-library/react` `render(` + `fireEvent` + `waitFor`，`MemoryRouter`，默认员工 token `makeToken()`），fetch 桩对 `/warehouse/orders` 返回 `{ code: 20000, data: { list: [], total: 0 } }`：

- **describe `#3702 H5`**（默认 `env.isMiniProgram=false`）：
  1. 渲染真实 `StaffOrders` 于 `/staff/orders`，等待搜索输入框（placeholder「输入订单号搜索」）出现；
  2. `fireEvent.input(input, { target: { value: 'order-3702' } })` 后断言输入框受控 value 为 `order-3702`（`H5_INPUT_ACCEPTS_TEXT=1`）；
  3. 点击「搜索」按钮，路由 `/staff/orders/:id` 的探针显示 `order-3702`（`H5_BUTTON_SEARCH_NAV=1`）；
  4. 单独用例：输入 `order-3702` 后 `fireEvent.keyDown(input, { key: 'Enter' })` 同样进入 H5 详情路由（`H5_ENTER_SEARCH_NAV=1`）；
  5. 负例：输入纯空白后点击搜索/Enter，仍停留在 `/staff/orders`，不渲染详情探针（`H5_BLANK_NO_NAV=1`）；
  6. 输出 `H5_VITEST_EXIT` 由 runner 记录。
- **describe `#3702 WEAPP`**（用 `Object.defineProperty(env, 'isMiniProgram', { get: () => true, configurable: true })` 切到 weapp 分支；`vi.spyOn(Taro, 'navigateTo')`）：
  1. 渲染真实 `StaffOrders`，输入 `order-3702`，断言 value 受控更新（`WEAPP_INPUT_ACCEPTS_TEXT=1`）；
  2. 点击可见「搜索」按钮，断言 `Taro.navigateTo` 被调用且目标为 `/pages-weapp/order-detail/index?id=order-3702`（`WEAPP_BUTTON_SEARCH_NAV=1`）；
  3. 负例：空白输入不调用 `Taro.navigateTo`（`WEAPP_BLANK_NO_NAV=1`）；
  4. 测试结束时恢复 `env.isMiniProgram` 原 descriptor / 清理 spy。
- 测试只新增文件，不修改既有 `staff-orders-scrollx-3476.test.jsx` / `scroll-pagination-3372.test.jsx`。

### B3 更新核心文档 `docs/spec/ui/ui.md`

`§3.12` 订单列表页搜索栏行（`:3195`）由「顶部搜索栏：手动输入订单号 + 扫码按钮（调用 `BarcodeDetector` API 识别二维码）」更新为明确跨端口径：手动输入订单号（H5/weapp 共用 Taro `Input` + `getInputValue`，支持搜索按钮与键盘确认，空值不跳转）+ 扫码按钮（H5 微信浏览器调用 `scanQRCode` 识别二维码）。见 `## Core Update`。

### B4 新增证据 runner `scripts/verify-3702.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3702`；末行 `verify_lib_finish 3702`（产物只写 `docs/evidence/3702/R*.txt`）；支持 `r1`–`r4` / `all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测（缺失 → exit 2）；不跑全量 `npm run smoke` / `go test`。
- `r1` / `r2`：分别跑新测试文件 `-t "#3702 H5"` / `-t "#3702 WEAPP"`，从测试 stdout 提取对应 token，产出 `R1-h5-search.txt` / `R2-weapp-search.txt`；
- `r3`：Node 22 ESLint（`src/pages/StaffOrders.jsx` + 新测试文件，`no-undef=0`）+ 定向 vitest 回归（新测试 + `staff-orders-scrollx-3476.test.jsx` + `scroll-pagination-3372.test.jsx`，使用 `render`/`fireEvent`）+ fresh `npm run build:h5` + fresh `npm run build:weapp`（先 `rm -rf dist-h5 dist-weapp`）+ wxml 原生 HTML 探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` 期望 0），产出 `R3-regression-build.txt`；
- `r4`：静态断言（`grep`/`git show`，无网络/DB）：修后 `StaffOrders.jsx` 无原生 `<input` 标签、含 Taro `<Input>` 与 `getInputValue`/`onConfirm`/`confirmType`；基线 `git merge-base origin/develop HEAD` 的 `StaffOrders.jsx` 仍含原生 `<input`（红样，证明根因与探针可判红）；`docs/spec/ui/ui.md` 含新搜索栏口径，产出 `R4-static-docs.txt`。

## 被翻转的既有断言

- 无自动化断言翻转：既有 `staff-orders-scrollx-3476.test.jsx` 与 `scroll-pagination-3372.test.jsx` 均保持不变并纳入 R3 回归。
- 文档口径更新：`docs/spec/ui/ui.md:3195` 的搜索栏描述由纯手动输入+扫码更新为跨端 Taro `Input` + 搜索按钮/键盘确认 + 空值不跳转（依据 #3702 与 AGENTS 跨端规则），不改变业务语义，仅补齐可执行 UI 契约。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.12（`:3195`） | 「顶部搜索栏：手动输入订单号 + 扫码按钮（调用 `BarcodeDetector` API 识别二维码）」，未写跨端输入组件、搜索按钮与空值行为 | 更新为：顶部搜索栏手动输入订单号（H5/weapp 共用 Taro `Input` + 平台 `getInputValue`；weapp `confirmType=search`/`onConfirm`，H5 Enter；提供可见「搜索」按钮；空值不跳转）+ 扫码按钮（H5 微信浏览器调用 `scanQRCode`） | 修复小程序搜索框无法输入后，核心 UI 文档需与跨端控件及搜索提交行为一致，防止回归为原生 `<input>` |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 小程序订单管理搜索框无法输入内容，无法使用 | 员工在 weapp 打开订单管理页，点击「输入订单号搜索」输入订单号 | `StaffOrders.jsx` 使用原生 HTML `<input>` + React `onChange`/`onKeyDown`，在 Taro weapp 构建中不走 Taro `Input` 事件体系，输入/受控状态失效 | 既有 page-smoke 只测 chips scrollX 与触底分页，无搜索框输入/提交渲染断言；构建通过不等于控件可输入 | 共享 `.jsx` 中原生 `<input>` 于 weapp 页面的同类风险（如 `Checkout`/`Profile` 等，另案处理） | `StaffOrders.jsx` 改用 `@tarojs/components` `Input` + 平台 `getInputValue(e)` 的 `onInput` | R4 基线 `origin/develop:StaffOrders.jsx` 原生 `<input` 计数 1（红）→ 修后 0（绿）；R1/R2 `render(` 输入后 value 受控更新 | R1/R2 输入渲染断言 + R3 fresh `build:weapp` + wxml 探针 + R4 静态守卫 |
| weapp 输入后无可见提交入口，键盘事件不生效 | 员工输入订单号后寻找搜索动作 | 原实现依赖 H5 `onKeyDown` Enter，weapp 无该键盘事件；页面无可见搜索按钮（扫码按钮仅 `isWechatBrowser` 显示） | 未断言搜索按钮存在与点击跳转 | `pages-weapp/search/Search.jsx` 已有 Taro `Input onConfirm` + 搜索文案按钮先例 | 新增 Taro `View/Text`「搜索」按钮 + weapp `confirmType="search"`/`onConfirm` | R2 点击搜索按钮触发 `Taro.navigateTo` 到 `/pages-weapp/order-detail/index?id=order-3702`；R1 H5 Enter/按钮均跳转 | R1/R2 双形态 `fireEvent` 导航断言 + R2 负例空值不跳转 |
| H5 回归：桌面浏览器无法用 Enter 搜索 | 修复时只写成 weapp `onConfirm`，丢掉 H5 `onKeyDown` | 条件 props 未保留 H5 Enter 分支或 Taro shim 未知事件告警 | 只测 weapp 分支会漏 H5 键盘提交 | 其他共享搜索页 | `env.isMiniProgram ? { confirmType, onConfirm } : { onKeyDown }`；按钮同时覆盖两平台 | R1 `H5_ENTER_SEARCH_NAV=1` 与 `H5_BUTTON_SEARCH_NAV=1` | R1 独立 H5 用例 + R3 回归集合 |
| 空输入或纯空白误跳转详情页 | 用户未输入就点击搜索或按 Enter | 若把事件值/状态直接拼 URL，空串会请求 `/staff/orders/` 或详情空 id | 未覆盖空值负例 | 其他搜索/输入跳转 | `handleSearch(rawValue)` 统一 `String(...).trim()`，空值直接 `return` | R1/R2 空白输入后无详情路由/无 `Taro.navigateTo` 调用（`H5_BLANK_NO_NAV=1`、`WEAPP_BLANK_NO_NAV=1`） | G0 negative 显式断言空值不导航 |
| 修复引入原生 HTML 交互/媒体标签导致 weapp 控件静默不渲染 | 在共享 jsx 补按钮时写成 `<button>` 或残留 `<input>` | 违反 AGENTS 跨端可达控件规则；Taro weapp 不渲染原生 HTML 控件 | 仅 jsdom render 通过不能发现 weapp 产物问题 | 所有 weapp 可达共享页 | 搜索输入/按钮只用 Taro `Input`/`View`/`Text`；无原生标签 | R3 fresh `build:weapp` + wxml 原生 HTML 探针计数 0；R4 `STAFF_ORDERS_RAW_INPUT_TAGS=0` | R3 产物探针 + R4 源码静态断言 |
| 修复只改 weapp 专属副本导致 H5 仍用旧实现或双份漂移 | 误以为需复制 `pages-weapp/staff-orders` 页面 | `StaffOrders.jsx` 已是双端共享唯一源，单改副本会造成 H5/weapp 行为分歧 | 只检查单侧产物会漏另一平台 | `pages-weapp/staff-orders/index.tsx` 直接 import 共享 `StaffOrders` | 只改共享 `StaffOrders.jsx`，两端同时生效 | R1 H5 与 R2 weapp 共用同一组件双形态断言 | R4 静态确认共享源路径未被分叉，R3 双端构建 |
| 换成 Taro Input 后仍用错事件字段导致输入不更新 | weapp 用 `e.target.value` 或 H5 用 `e.detail.value` 读取输入值 | 两平台 Input 事件载体不同（weapp `e.detail.value`、H5 `e.target.value`），需统一走平台 `getInputValue(e)` | 只在单端手测/只断言元素存在无法发现另一平台值不更新 | 其它共享页面 Taro Input 输入（如 `TransitWorkbench`/`AddressManager`） | 统一 `onInput={e => setSearchInput(getInputValue(e))}` 并使用平台导出 | R1/R2 均通过 `fireEvent.input` 断言受控 value 更新为 `order-3702`；R4 静态断言 `getInputValue` 命中 | R1/R2 双平台受控值 token + R4 `STAFF_ORDERS_GET_INPUT_VALUE=1` |
| 文档仍写「手动输入订单号」而未限定跨端 Input，后续改动回退原生 `<input>` | 阅读 `docs/spec/ui/ui.md` §3.12 实现搜索框 | 文档缺少跨端控件与搜索提交口径 | 文档口径未纳入静态断言 | 其它 UI 规格条目 | 同步 `docs/spec/ui/ui.md` §3.12 搜索栏描述 | R4 `DOC_UI_3702=1` 命中 `Taro Input` / 搜索按钮 / 空值不跳转 | R4 静态断言纳入合同 + Files |

## 2. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 订单管理搜索框受控输入、搜索按钮与 Enter 跳转详情、空白不跳转（`render(` + `fireEvent`） | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx` | `bash scripts/verify-3702.sh r1`（MemoryRouter `/staff/orders`，H5 分支） | 输入 `order-3702` 后点击「搜索」/按 Enter；空白输入负例 | mobile H5（jsdom shim `render(`） | 输入框 value 变为 `order-3702`；点击搜索与 Enter 均进入 `/staff/orders/order-3702`；空白输入停留在 `/staff/orders` | `bash scripts/verify-3702.sh r1` → `docs/evidence/3702/R1-h5-search.txt` |
| R2 weapp 订单管理搜索框受控输入、点击可见搜索按钮调用 `Taro.navigateTo` 到 weapp 详情页、空白不跳转（`render(` + `fireEvent`） | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx` | `bash scripts/verify-3702.sh r2`（`env.isMiniProgram=true`，`Taro.navigateTo` spy） | 输入 `order-3702` 后点击「搜索」；空白输入负例 | mobile weapp（jsdom shim `render(` + Taro spy） | 输入框 value 受控更新；`Taro.navigateTo` 收到 `/pages-weapp/order-detail/index?id=order-3702`；空白输入 0 次调用 | `bash scripts/verify-3702.sh r2` → `docs/evidence/3702/R2-weapp-search.txt` |
| R3 变更源/测试 ESLint + 新增与既有 StaffOrders render 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`、`scripts/verify-3702.sh` | `bash scripts/verify-3702.sh r3`（Node 22 ESLint + 定向 vitest `render`/`fireEvent` + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；定向回归新测试 + `staff-orders-scrollx-3476` + `scroll-pagination-3372` | H5 + weapp 构建与移动端回归 | ESLint exit 0 且 `no-undef=0`；定向 vitest exit 0；双端 fresh 构建 exit 0；wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3702.sh r3` → `docs/evidence/3702/R3-regression-build.txt` |
| R4 源码静态结构断言（无原生 `<input>`、Taro `Input`/`getInputValue`/`onConfirm` 命中；基线红样存在原生 `<input>`）与 `docs/spec/ui/ui.md` 搜索栏口径断言（`evidence_type: static`，Owner 豁免见 D5） | `frontend-mobile/src/pages/StaffOrders.jsx`、`docs/spec/ui/ui.md`、`scripts/verify-3702.sh` | `bash scripts/verify-3702.sh r4`（`grep` / `git show` 静态断言） | fix commit 后工作树 + `origin/develop` merge-base 基线文件 | 源码与核心文档（静态） | 修后 `StaffOrders.jsx` 原生 `<input` 计数 0，含 Taro `<Input>` 导入/`getInputValue`/`onConfirm`/`confirmType`；基线文件原生 `<input` 计数 1；`docs/spec/ui/ui.md` 含 `Taro Input`、`搜索按钮`、`空值不跳转` | `bash scripts/verify-3702.sh r4` → `docs/evidence/3702/R4-static-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 断言 H5 输入、按钮/Enter 跳转与空值负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` 断言 weapp 分支受控输入、搜索按钮 `Taro.navigateTo` 与空值负例 |
| R3 | command | ESLint + 定向 vitest（含 `render`/`fireEvent` 回归）+ fresh H5/weapp 构建 + wxml 探针 |
| R4 | static | 源码/文档静态结构断言 + 基线红样（Owner 豁免：UI static exemption，见 Decision Lock D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `MemoryRouter` 初始 `/staff/orders`；默认员工 token `makeToken()`；fetch 桩 `/warehouse/orders` → `{code:20000,data:{list:[],total:0}}`；输入值 `order-3702`；空白值 `'   '`；路由 `/staff/orders/:id` 探针 | `bash scripts/verify-3702.sh r1`（vitest `staff-orders-search-3702.test.jsx -t "#3702 H5"`） | `docs/evidence/3702/R1-h5-search.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_INPUT_ACCEPTS_TEXT=1` `H5_BUTTON_SEARCH_NAV=1` `H5_ENTER_SEARCH_NAV=1` `H5_BLANK_NO_NAV=1` `H5_VITEST_EXIT=0` | 输入不能更新 value（受控失效）→ `H5_INPUT_ACCEPTS_TEXT=0`；按钮或 Enter 未跳转 `/staff/orders/order-3702` → 对应 token 0；空白仍导航 → `H5_BLANK_NO_NAV=0`；vitest 失败 → `H5_VITEST_EXIT!=0` |
| R2 | 同上 + `env.isMiniProgram=true` + `vi.spyOn(Taro,'navigateTo')`；输入 `order-3702`；空白负例 | `bash scripts/verify-3702.sh r2`（vitest `staff-orders-search-3702.test.jsx -t "#3702 WEAPP"`） | `docs/evidence/3702/R2-weapp-search.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_INPUT_ACCEPTS_TEXT=1` `WEAPP_BUTTON_SEARCH_NAV=1` `WEAPP_BLANK_NO_NAV=1` `WEAPP_VITEST_EXIT=0` | weapp 输入不更新 → `WEAPP_INPUT_ACCEPTS_TEXT=0`；未调用 `Taro.navigateTo` 或 URL 非 `/pages-weapp/order-detail/index?id=order-3702` → `WEAPP_BUTTON_SEARCH_NAV=0`；空白调用 navigateTo → `WEAPP_BLANK_NO_NAV=0`；vitest 失败 → `WEAPP_VITEST_EXIT!=0` |
| R3 | fix commit 后干净工作树；Node 22；`frontend-mobile` 依赖；变更文件 ESLint；定向 vitest（新测试 + `staff-orders-scrollx-3476` + `scroll-pagination-3372`）；fresh `dist-h5`/`dist-weapp` 与 wxml 探针 | `bash scripts/verify-3702.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3702/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/vitest/构建失败 → 对应 token 非 0；ESLint `no-undef>0` → `MOBILE_ESLINT_UNDEF>0`；wxml 命中原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT>0`；行级跑全量套件 → 由 P20 拒绝 |
| R4 | 修后 `frontend-mobile/src/pages/StaffOrders.jsx`；`git merge-base origin/develop HEAD` 的基线 `StaffOrders.jsx`；修后 `docs/spec/ui/ui.md` | `bash scripts/verify-3702.sh r4`（`grep` / `git show` 静态断言） | `docs/evidence/3702/R4-static-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STAFF_ORDERS_RAW_INPUT_TAGS=0` `STAFF_ORDERS_TARO_INPUT_IMPORT=1` `STAFF_ORDERS_GET_INPUT_VALUE=1` `STAFF_ORDERS_ON_CONFIRM=1` `BASELINE_RAW_INPUT_TAGS=1` `DOC_UI_3702=1` | 修后仍有原生 `<input` → `STAFF_ORDERS_RAW_INPUT_TAGS>0`；缺 Taro `Input`/`getInputValue`/`onConfirm` → 对应 token 0；基线不含原生 `<input`（红样失效）→ `BASELINE_RAW_INPUT_TAGS=0`；ui.md 缺新口径 → `DOC_UI_3702=0` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3702`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{H5_INPUT_ACCEPTS_TEXT, H5_BUTTON_SEARCH_NAV, H5_ENTER_SEARCH_NAV, H5_BLANK_NO_NAV, H5_VITEST_EXIT}`；R2 `{WEAPP_INPUT_ACCEPTS_TEXT, WEAPP_BUTTON_SEARCH_NAV, WEAPP_BLANK_NO_NAV, WEAPP_VITEST_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{STAFF_ORDERS_RAW_INPUT_TAGS, STAFF_ORDERS_TARO_INPUT_IMPORT, STAFF_ORDERS_GET_INPUT_VALUE, STAFF_ORDERS_ON_CONFIRM, BASELINE_RAW_INPUT_TAGS, DOC_UI_3702}`。
- language：用户面文案逐字「输入订单号搜索」「搜索」；weapp 路由逐字 `/pages-weapp/order-detail/index?id=order-3702`；H5 路由逐字 `/staff/orders/order-3702`。
- derived values：标志位为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`STAFF_ORDERS_RAW_INPUT_TAGS=0`、`BASELINE_RAW_INPUT_TAGS=1`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3702` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3702.sh r1` | `docs/evidence/3702/R1-h5-search.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_INPUT_ACCEPTS_TEXT=1` `H5_BUTTON_SEARCH_NAV=1` `H5_ENTER_SEARCH_NAV=1` `H5_BLANK_NO_NAV=1` `H5_VITEST_EXIT=0` | 5 个 token 取上述值 | H5 输入受控失效/按钮或 Enter 未跳转/空白仍导航/vitest 失败 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3702.sh r2` | `docs/evidence/3702/R2-weapp-search.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_INPUT_ACCEPTS_TEXT=1` `WEAPP_BUTTON_SEARCH_NAV=1` `WEAPP_BLANK_NO_NAV=1` `WEAPP_VITEST_EXIT=0` | 4 个 token 取上述值 | weapp 输入不更新/点击搜索未 `Taro.navigateTo` 到正确 URL/空白误导航/vitest 失败 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3702.sh r3` | `docs/evidence/3702/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 6 个 token 取上述值 | ESLint/no-undef/vitest/双端构建失败或 wxml 含原生 HTML 交互媒体标签 → 对应 token 非 0 | dev |
| R4 | `bash scripts/verify-3702.sh r4` | `docs/evidence/3702/R4-static-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STAFF_ORDERS_RAW_INPUT_TAGS=0` `STAFF_ORDERS_TARO_INPUT_IMPORT=1` `STAFF_ORDERS_GET_INPUT_VALUE=1` `STAFF_ORDERS_ON_CONFIRM=1` `BASELINE_RAW_INPUT_TAGS=1` `DOC_UI_3702=1` | 6 个 token 取上述值 | 修后残留原生 `<input>`/缺 Taro Input 或 getInputValue/onConfirm/基线红样失效/ui.md 未同步 → 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3702/R1-h5-search.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3702/R2-weapp-search.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3702/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3702/R4-static-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  1. 任务范围：Issue #3702 正文「小程序端。订单管理。输入订单号搜索。搜索框无法输入内容，无法使用。」
  2. 现有实现：`frontend-mobile/src/pages/StaffOrders.jsx:4,114-122,191-198`（原生 `<input>` + `onChange`/`onKeyDown`；`Input` 已导入未使用；`handleSearch` 跳转目标）。
  3. 两端挂载：H5 `App-H5.jsx:313` `/staff/orders`；weapp `app.config.ts:34` `pages-weapp/staff-orders/index` + `pages-weapp/staff-orders/index.tsx:2` 共享 import；详情页路由 `app.config.ts:17` `pages-weapp/order-detail/index` 与 H5 `/staff/orders/:id`。
  4. 跨端事件契约：`frontend-mobile/src/platform/index.weapp.js:355` `getInputValue = e.detail?.value ?? ''`；`platform/browser.js:177` `getInputValue = e.target?.value ?? ''`；H5 shim `taro-shim.js:107-113`；weapp 构建无 `@tarojs/components` alias（`config/index.js:33` 仅 alias `lucide-react`）。
  5. API 权威：`GET /api/warehouse/orders` 已注册 `backend/main.go:737`（本单不改），端点表仅此一条。
  6. 核心文档：`docs/spec/ui/ui.md:3183-3198` §3.12（本单同步 `:3195` 搜索栏行）。
  7. 回归基线：`frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`、`scroll-pagination-3372.test.jsx`；`frontend-mobile/vitest.config.js` 别名与 jsdom 配置；`scripts/verify-lib.sh` / `scripts/contract-tokens.sh` 证据契约。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/warehouse/orders` | `backend/main.go:737`（`handlers.ListOrders`）；`StaffOrders.jsx:84` 既有调用 | 订单列表既有读取端点（不改） |

- **差异核对与损坏输入拒绝**：
  - 开工先 `git fetch origin --prune` 并核对 `origin/develop:frontend-mobile/src/pages/StaffOrders.jsx` / `docs/spec/ui/ui.md` 是否已被他人修改；若与本文事实不符 → `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 回 Architect，不擅自覆盖。
  - R4 断言基线文件确有原生 `<input>`（`BASELINE_RAW_INPUT_TAGS=1`）；若基线不命中则红样失效判 FAIL。
  - R1/R2 必须真正输入/点击并断言导航；若找不到输入框/搜索按钮或路由未变化，token 失配判 FAIL，不得以“无元素即通过”。
  - R3 不得复用旧 `dist-h5`/`dist-weapp`，先删除再 fresh build；Node 22 缺失/依赖缺失 → exit 2（不得跳过）。
- **工具预检与盲区**：
  1. Vitest + jsdom + `@tarojs/components`→`src/taro-shim.js` + `@tarojs/taro`→`taro-stub.js`：验证真实 React 渲染与事件/导航调用；**盲区**：不执行微信原生运行时与真机键盘，weapp 端由 R3 fresh `build:weapp` + wxml 原生 HTML 探针 + R4 源码静态断言补足，不主张真机观感。
  2. 模拟 weapp 分支时 Taro `Input` 的 `onConfirm` 经 H5 shim 会作为未知 prop 被 React 忽略（可能输出告警）；测试不把该已知模拟告警当作失败，真实 weapp 构建走 Taro 原生 `Input`（R3 验证）。
  3. `select-checks.sh` 结果已在头部逐项登记（无未知标签；cap dropped 模块执行内联最小步骤）。
  4. 重命令（vitest / build）由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 单条持锁执行；`/analyze` 未运行任何重命令。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 共享 `StaffOrders.jsx` 改用 Taro `<Input>` + 平台 `getInputValue(e)` 的 `onInput`；weapp 条件传 `confirmType="search"` + `onConfirm`，H5 条件保留 `onKeyDown` Enter；新增可见 Taro `View/Text`「搜索」按钮 | Architect（依据 F1–F3/F6 与 AGENTS 跨端规则） | 已锁定：不复制 weapp 专属页面、不使用原生 `<input>`/`<button>`；两端共享同一实现 | 无 |
| D2 搜索跳转目标不变：H5 `/staff/orders/:id`，weapp `Taro.navigateTo('/pages-weapp/order-detail/index?id=:id')`；空串/纯空白 `trim()` 后不跳转 | Architect（依据 F4 既有行为） | 已锁定：R1/R2 断言两端跳转与空值负例 | 无 |
| D3 仅修 #3702 订单管理共享搜索框；其他页面原生输入控件、扫码按钮 `isWechatBrowser` 显示条件、后端/API/DB/PC 均不在本单范围 | Architect | 已锁定：Out of Scope 明列，不静默扩张 | 若发现同页其它阻断缺陷 → 另立 Follow-up，不在本单加补丁 |
| D4 核心文档 `docs/spec/ui/ui.md` §3.12 搜索栏行需同步跨端口径（`[Core Update Required]`） | Architect | 已锁定：`## Core Update` + R4 `DOC_UI_3702=1` | 无 |
| D5 R4 为源码/文档静态结构断言（`evidence_type: static`），Owner 豁免（UI static exemption）；R1/R2 用真实 `render(` + `fireEvent` 承担交互可达性验证 | Architect / Owner（静态豁免仅限 R4） | 已锁定：R1/R2 为 render 行；R4 仅断言源码结构、基线红样与文档口径 | 若 R1/R2 无法渲染真实入口 → 不得以静态替代，判红 |
| D6 不翻转既有断言：`staff-orders-scrollx-3476.test.jsx`、`scroll-pagination-3372.test.jsx` 保持原样并纳入 R3 回归；不修改既有测试文件 | Architect | 已锁定：R3 回归须全绿 | 若回归失败先核对是否本单引入，不修改既有断言 |
| D7 标签与检查模块：`Tags: bug, code:js, ui` 均在 selector 索引内；无 `WARN:CHECK_UNKNOWN_TAG`；`WARN:CHECK_CAP` dropped 模块按内联最小步骤处理并在头部登记；已读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility` | Architect | 已登记 | 无 |

## Out of Scope

- 不改后端（`backend/` 无 diff）、不改数据库/migration、不新增或修改 API 端点（`GET /api/warehouse/orders` 保持既有行为）；不改 PC 前端。
- 不改 `StaffOrders.jsx` 的订单列表请求/分页/筛选/订单卡片/BottomNav/扫码按钮逻辑；扫码按钮 `env.isWechatBrowser` 显示条件保持原样。
- 不改其他页面/组件中既有原生 `<input>`（如 `Checkout.jsx`、`Profile.jsx`、`Renewal.jsx`、`Payment.jsx`、`Search.jsx` 等）的跨端问题；若需收敛另立 Issue，不在本单扩张。
- 不修改 `pages-weapp/staff-orders/index.tsx` / `pages/staff-orders/index.tsx` 薄壳与 `app.config.ts` 路由（已存在）。
- 不修改 `docs/cases/h5-weapp-differences.md`（本单为向既有跨端规则收敛的缺陷修复，不新增可接受平台差异）。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；`/analyze` 阶段未运行任何重命令）。
- 不含真机微信输入法/键盘观感验证与小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: M
- Basis: 1 个共享产品源文件 + 1 个新增 page-smoke 测试 + 1 个证据 runner + 1 份核心文档 + 4 条证据行；无后端/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/StaffOrders.jsx`
- `frontend-mobile/scripts/page-smoke/staff-orders-search-3702.test.jsx`
- `scripts/verify-3702.sh`

文档：

- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3702/plan.md`
- `docs/evidence/3702/R1-h5-search.txt`
- `docs/evidence/3702/R2-weapp-search.txt`
- `docs/evidence/3702/R3-regression-build.txt`
- `docs/evidence/3702/R4-static-docs.txt`
- `docs/evidence/3702/evidence.json`
- `docs/evidence/3702/pre-ready-3702.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

