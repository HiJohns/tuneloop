## Accepted Plan (Rev 1)

Issue: #3834 — [Bug][H5/weapp] 批量下单成功后立即清空购物车：支付前返回落入空白「购物车为空」页且无返回/底栏
Checks-Index: v1
Tags: bug, status:todo, size:M, code:js, ui

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M,code:js,ui" --files "frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-mobile/scripts/page-smoke/checkout-batch-return-3834.test.jsx,scripts/verify-3834.sh,docs/evidence/3834/plan.md,docs/evidence/3834/R1-batch-return-render.txt,docs/evidence/3834/R2-lint-regression-build-h5.txt,docs/evidence/3834/R3-build-weapp-probe.txt" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:M`（流程/工作量标签，不是 checks 模块名；登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` 由 R1 真实 `render(` + `fireEvent` + DOM 返回栈断言承担；`render-smoke-check` 由 R1 渲染 + R2/R3 fresh build 承担；`core-doc-check` 已只读核对 `docs/spec/ui/ui.md:1299-1305`、`docs/spec/features.md:58-69`、`AGENTS.md` 前端可达性红线，无冲突口径；`i18n-scan` 不新增 locale 依赖（新文案经 `t()` 源串回退）；`api-path-check` / `contract-check` / `external-api-check` 无 API/后端变更；`presentation-contract` 无 section/locale/export 体系变更；`frontend-diag` 已按源码根因直修（问题为历史栈与空态出口，无模糊 Console 错误，直接根因短路；不添加临时诊断日志，故 `diag-feasibility` 无诊断代码需求）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `node` / `npm` / `vitest` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（#3819/#3818 等，无与 #3834 冲突的既有结论）。
> * `[Core Update Required]`：无（`docs/spec/ui/ui.md:1305` 的「批量下单成功后删除 `cart_checkout`」与本方案保持一致；本单补充的是支付前返回栈与空态出口，不改核心文档）。

## 0. 现状核对（只读，baseline `origin/develop` @ `bcec60e3f`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | H5 批量下单成功后先删除已下单项与 `cart_checkout`，再 `navigate(route.path)`（push 语义），`/checkout` 仍留在历史栈；支付页返回（`navigate(-1)`）回到 `/checkout`，`BatchCheckout` 重新读到空购物车 | `frontend-mobile/src/pages/Checkout.jsx:950-965`；`frontend-mobile/src/pages/Payment.jsx:230-233` | 支付前返回落入空态页；`#1629` 的单据历史注释与批量场景冲突 |
| F2 | H5 批量结算空态只有裸 `View` 居中「购物车为空」，无 `H5PageHeader`（无标题/返回）、无任何操作入口、无底部导航 | `frontend-mobile/src/pages/Checkout.jsx:987-995` | 空态为死路，用户被困 |
| F3 | weapp 批量下单成功后调用 `Taro.redirectTo` 替换当前页（已具备 replace 语义），但空态同样是裸 `View` 居中「购物车为空」，无操作入口、无底部导航（依赖原生导航栏） | `frontend-mobile/src/pages-weapp/Checkout.jsx:879-891,944-950` | 空态无出口，H5/weapp 空态出口均缺失、行为未对齐 |
| F4 | 既有 #3108 口径：批量下单成功后两端都删除 `cart_checkout` 并从购物车移除已下单项；既有测试覆盖取数快照与下单后路由，但未覆盖「支付前返回栈」与「空态出口」 | `docs/spec/ui/ui.md:1300-1305`；`checkout-selection-3108.test.jsx`；`checkout-post-order-3172.test.jsx` | 测试盲区：只测跳转目标，不测返回栈与空态可达性 |
| F5 | H5 空态页无 `H5PageHeader` / `BottomNav` / 行动入口；weapp 无 `BottomNavWeapp` / 行动入口；`ts` 类测试尚不存在 | `frontend-mobile/src/pages/Checkout.jsx:987-995`；`frontend-mobile/src/pages-weapp/Checkout.jsx:944-950` | 缺失用户可见出口，需红绿渲染/路由测试 |
| F6 | 核心文档无冲突：`docs/spec/features.md:60-61`「下单后自动清空」与 `docs/spec/ui/ui.md:1305`「批量下单成功后删除 `cart_checkout`」保持；`AGENTS.md` 前端可达性红线要求核心流程控件可见可点，且 weapp 页面不得自绘页首/回退按钮（`docs/spec/ui/ui.md:187`） | `docs/spec/features.md:58-69`；`docs/spec/ui/ui.md:1300-1305,187` | 方案 B（replace 历史 + 空态出口）与既有核心文档一致，无新增跨端差异 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 批量下单后跳转支付前，返回行为必须可达且有意义 | D1：采用方案 B——H5 批量下单成功跳转（支付/评测）时 `navigate(route.path, { replace: true })`，使 `/checkout` 出栈，支付前返回直接落到购物车（或在评测页返回同样落购物车）；weapp 现有 `Taro.redirectTo` 已是 replace 语义，保持不变并纳入测试锁定 |
| 不得出现无任何操作的空白「购物车为空」页 | D2：H5 空态补齐 `H5PageHeader`（标题「确认订单」+ 返回）+ 行动入口（「去购物车」「去首页」）+ `BottomNav`；weapp 空态保留原生导航栏（不手绘页首，符合 `ui.md:187`）+ 行动入口（「去购物车」经 `Taro.redirectTo` 到购物车、`去首页` 经 `Taro.switchTab`）+ `BottomNavWeapp` |
| H5 与 weapp 行为一致 | D1/D2 两端批量成功后均不保留 `/checkout` 在返回栈；两端空态均具备可见可点的行动入口与底部导航（H5 额外有页内标题/返回，weapp 使用原生导航栏） |
| 补真实渲染/路由返回测试 | D3：新增 `checkout-batch-return-3834.test.jsx`（jsdom 真实 `render(` + `fireEvent` + MemoryRouter 返回栈探针 + DOM 断言，覆盖 H5/weapp 与旧 push 行为负例）；R1–R3 证据 runner |
| 保持 #3108 清理口径与既有测试 | 不改变批量下单成功后的购物车/`cart_checkout` 清理；不翻转 `checkout-selection-3108`、`checkout-post-order-3172`、`cart-empty-state-3073` 等既有断言；R2 定向回归 |
| 不引入 weapp 原生 HTML 交互/媒体标签 | D2 仅使用 Taro `View/Text/Button` 与既有 `BottomNav`/`BottomNavWeapp`；R3 fresh `build:weapp` + wxml 探针 `R3_WXML_NATIVE_TAGS=0` |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/pages/Checkout.jsx`：H5 批量下单改为替换历史

1. 在 `BatchCheckout.handleSubmit` 的成功分支（`orders.length > 0`）：保留现有购物车移除已下单项、删除 `CHECKOUT_SNAPSHOT_KEY`、`eventBus.emit('cartUpdated')` 的 #3108 语义不变；将 `navigate(route.path)` 改为 `navigate(route.path, { replace: true })`，并更新过时注释为 `#3834`（替换 `#1629` 的批量场景历史保留）。
2. 这样 H5 历史栈从 `[cart, checkout]` → 下单后 `[cart, payment?…]`（或 `[cart, credit-assessment?…]`）；支付/评测页返回（`navigate(-1)`）落到 `/cart`，不会重新进入 `/checkout`。
3. **不改单件结算**（`SingleCheckout`）的既有 `navigate(route.path)` push 行为（#1629 的单件历史保留，且单件页返回 `/checkout?id=` 不会渲染空态）；仅改批量分支，Out of Scope 中显式声明。

### D2 空态出口（H5 `Checkout.jsx` + weapp `pages-weapp/Checkout.jsx`）

1. **H5 `BatchCheckout` 空态**（`cartItems.length === 0`）：
   - 根容器 `data-testid="checkout-batch-empty"`，`min-h-screen` + `flex flex-col` + `relative`（为 `BottomNav` 留出位置）。
   - 顶部：`<H5PageHeader title={t("确认订单")} onBack={() => navigate(-1)} />`（保留可点击返回；深链/无历史仍有下方行动出口）。
   - 正文：居中空态图标/文案「购物车为空」（`data-testid="checkout-batch-empty-title"`）+ 两个行动按钮（`data-testid="checkout-batch-empty-cart"` / `checkout-batch-empty-home`）：「去购物车」→ `navigate('/cart', { replace: true })`；「去首页」→ `navigate('/')`。按钮沿用模板中已有的内联样式约束（高度 48、`margin:0`、Taro `Button`，不使用原生 HTML 标签）。
   - 底部：渲染既有 `BottomNav`（`active=""`，`navigate={navigate}`），提供 首页/商城/维修/我的 出口。
   - 不得恢复裸 `View` 居中文本形态；空态文案/交互、按钮均可见可点。
2. **weapp `BatchCheckout` 空态**（`pages-weapp/Checkout.jsx:944-950`）：
   - 根容器 `data-testid="checkout-batch-empty"`，`minHeight:'100vh'` + `flex column` + `relative`；沿用 `pages-weapp/checkout/index.config.ts` 原生导航栏（标题「确认订单」+ 原生返回；**不手绘页首/回退按钮**，遵守 `ui.md:187`）。
   - 正文：同一中文文案「购物车为空」+ 行动按钮「去购物车」（`data-testid="weapp-checkout-empty-cart"`，`Taro.redirectTo({ url: '/pages-weapp/cart/index' })`）与「去首页」（`data-testid="weapp-checkout-empty-home"`，`Taro.switchTab({ url: '/pages-weapp/home/index' })`）。按钮使用 Taro `Button` 且 `style` 固定高度/`margin:0`（沿用 AGENTS weapp 按钮规范）。
   - 底部：import `BottomNavWeapp from '../components-weapp/BottomNav'` 并渲染 `<BottomNavWeapp active="" />`（weapp 自定义 tabBar 被系统隐藏，由该组件提供底部导航出口）。
   - 非空批量页的既有布局与测量/底栏逻辑（#3371）不变；单件空态不属于本 Issue 范围（单件由 `?id=` 直达并有自身加载/错误态）。

### D3 测试与证据（新增）

- **`frontend-mobile/scripts/page-smoke/checkout-batch-return-3834.test.jsx`**（vitest + jsdom，真实 `render(` / `fireEvent` / DOM / MemoryRouter）：
  - H5 R1-1：以 `MemoryRouter initialEntries={['/cart','/checkout']}` 渲染 `/cart` 探针、`/checkout` 批量页、`/payment` 返回探针；mock `POST /api/user/orders/batch` 成功返回 `{ orders:[{ order_id:'o-3834', requires_assessment:false }] }`，点击「确认支付」；等待路由含 `/payment`；断言购物车 storage 已移除已下单项且 `cart_checkout` 已删除；点击 `/payment` 探针的返回（`navigate(-1)`）后路由为 `/cart`（非 `/checkout`）。产出 `R1_H5_BATCH_REPLACE_BACK=1`、`R1_H5_BATCH_CART_CLEARED=1`。
  - H5 R1-2（空态出口）：清空 `cart_user-1` 与快照，渲染 `/checkout`（`initialEntries={['/cart','/checkout']}`），等待空态；断言 `[data-testid="h5-page-header"]`/标题「确认订单」/`h5-page-back` 存在；断言「去购物车」「去首页」两个可点控件存在，点击「去购物车」后路由为 `/cart`；断言 `BottomNav` 渲染了 首页/商城/维修/我的 四个 tab；断言空态不是旧裸态（存在可点击控件且不是只有「购物车为空」文本）。产出 `R1_H5_EMPTY_HEADER_BACK=1`、`R1_H5_EMPTY_ACTIONS=1`、`R1_H5_EMPTY_BOTTOM_NAV=1`。
  - weapp R1-3（批量 redirect 语义）：直接渲染 `pages-weapp/Checkout.jsx` 批量页（含 1 件购物车 + 快照），mock 批量下单成功，`vi.spyOn(Taro,'redirectTo')`；点击「确认支付」，断言调用 `Taro.redirectTo` 到 `/pages-weapp/payment/index?type=rent&id=o-3834`（replace 语义）且购物车/快照清理完成。产出 `R1_WEAPP_BATCH_REDIRECT=1`。
  - weapp R1-4（空态出口）：空购物车渲染 weapp 批量页，断言「购物车为空」可见；断言两个行动按钮存在；点击「去购物车」触发 `Taro.redirectTo` 到 `/pages-weapp/cart/index`；点击「去首页」触发 `Taro.switchTab` 到 `/pages-weapp/home/index`；断言 `#bottom-nav` 存在（`BottomNavWeapp`）。产出 `R1_WEAPP_EMPTY_ACTIONS=1`、`R1_WEAPP_EMPTY_BOTTOM_NAV=1`。
  - 负例/红绿 R1-5：用同一 MemoryRouter 夹具模拟旧实现路径（在 `/payment` 返回前先 `navigate(-1)` 走 push 栈），断言旧语义返回会落 `/checkout`（与 D1 的 replace 行为形成对照）；产出 `R1_LEGACY_PUSH_BACK_TO_CHECKOUT=1`，证明夹具能区分 push/replace。
  - 所有用例 `afterEach(cleanup)`，捕获渲染期致命错误（沿用 `captureRender` 或同等 console error 断言），输出 token 走 `process.stdout`。
- **`scripts/verify-3834.sh`**（新增，沿用 `scripts/verify-3819.sh` 结构）：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3834`；末行 `verify_lib_finish 3834`；支持 `r1/r2/r3/all`；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测；worktree 复用主树 `frontend-mobile/node_modules`；`verify_lib_dirty` 排除 `docs/evidence/3834` 与 `tmp`；不跑全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready。
  - `r1` → `docs/evidence/3834/R1-batch-return-render.txt`：vitest 运行新测试文件，校验 9 个行为 token 均为 1 与 `R1_VITEST_EXIT=0`。
  - `r2` → `docs/evidence/3834/R2-lint-regression-build-h5.txt`：Node 22 ESLint 针对两个 Checkout 源文件（`no-undef=0`，其它 warning 不阻塞）+ 3 个既有定向回归（`checkout-selection-3108.test.jsx`、`checkout-post-order-3172.test.jsx`、`cart-empty-state-3073.test.jsx`）+ 删除 `dist-h5` 后 fresh `npm run build:h5`。
  - `r3` → `docs/evidence/3834/R3-build-weapp-probe.txt`：删除 `dist-weapp` 后 fresh `npm run build:weapp` + `dist-weapp/**/*.wxml` 原生 HTML 标签探针（排除 `base.wxml`）+ `dist-weapp/app.json` 存在性校验。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3834.sh all` 生成 R1–R3 产物，并写 `docs/evidence/3834/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，`checks_applied` 记录本轮读取的 5 个模块）与 `docs/evidence/3834/pre-ready-3834.json`。

## 被翻转的既有断言（语义变更强制清单）

本单无既有断言翻转：

| 文件:行 | 期望（保持） | 理由 |
|---|---|---|
| `frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`（C1–C8） | 勾选快照写入/读取、旧格式回退全量、两端只渲染勾选项 | #3108 判定逻辑未改；R2 定向回归 |
| `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`（R4/R5） | H5/weapp 下单后路由仍到 `payment` 或 `credit-assessment`（只断言跳转目标，不约束 history 操作类型） | 本单只将 H5 批量目标导航改为 `replace`，location 结果不变；R2 定向回归 |
| `frontend-mobile/scripts/page-smoke/cart-empty-state-3073.test.jsx`（R1-1–R1-5） | 购物车空态文案/居中/去逛逛行为不变 | 本单不改 Cart.jsx；R2 定向回归 |

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 支付前返回落入空白「购物车为空」页，无标题/返回/底栏 | H5 购物车批量下单成功 → 支付页按返回 | H5 批量提交用 push `navigate(route.path)` 保留 `/checkout`；下单即清空购物车/快照 → 返回重新渲染空态 | 既有 `checkout-post-order-3172` 只断言前进目标，不测返回栈 | 批量下单 `requires_assessment=false`（支付页）与 `true/缺失`（评测页）两条跳转路径 | `frontend-mobile/src/pages/Checkout.jsx` 批量提交 `navigate(route.path,{replace:true})` | R1-1：旧 push 负例返回 `/checkout`，修复后返回 `/cart` | 新增 MemoryRouter 返回栈断言；锁定 replace |
| H5 空态页无返回/无操作/无底部导航，用户被困 | 直接访问 `/checkout` 且购物车为空（深链/历史/登录回跳） | `BatchCheckout` 空态仅渲染居中文本，没有 H5PageHeader/操作入口/BottomNav | 无空态可达性测试 | `pages/Checkout.jsx` 批量空态；所有购物车后置结算入口 | 空态补齐 `H5PageHeader` + 行动按钮 + `BottomNav` | R1-2：断言 header/back/action/nav 可见可点 | 空态三出口契约测试 + 真实 render |
| weapp 空态无操作入口、无底部导航 | 扫码/直达/空购物车进入 weapp 批量结算 | `pages-weapp/Checkout.jsx` 空态仅居中文本，无 `BottomNavWeapp`/行动按钮 | 既有 3108/3172 测试未覆盖空态 | `pages-weapp/Checkout.jsx` 批量空态；weapp 其余二级页空态 | weapp 空态补行动按钮 + `BottomNavWeapp`（原生导航栏提供返回，不手绘页首） | R1-4：断言点击去购物车/去首页触发对应 Taro 跳转与 `#bottom-nav` | 两端空态行为对齐测试 |
| H5 与 weapp 返回行为不一致 | H5 push vs weapp `redirectTo` | 两端独立实现，H5 批量漏掉 replace | 无跨端返回栈对照测试 | 批量下单后支付/评测两分支 | D1 对齐两端 replace 语义 | R1-1 + R1-3 同夹具验证 | 计划锁定 H5/weapp 同步 |
| 空态修复误用原生 HTML 标签导致 weapp 不可渲染 | 为补按钮/页头写 `<button>/<div>` | 忽略 weapp 前端可达性红线 | 若只跑 jsdom 渲染不查构建产物会漏 | 空态新按钮/容器、BottomNav 复用 | 仅用 Taro `View/Text/Button` 与既有 `BottomNav`/`BottomNavWeapp` | R3 fresh weapp build + `R3_WXML_NATIVE_TAGS=0`；R1-4 weapp 渲染 | 构建产物探针 + Taro 组件约束 |
| 空态修复导致初始化首帧闪现空态并触发额外请求 | BatchCheckout 初始 `cartItems=[]` 先渲染空态 | 既有渲染顺序（购物车异步加载前即空态） | 无首帧断言 | 批量/单件共用布局测量 | 不改加载时序（既有口径）；空态组件保持轻量，`BottomNav` 仅空态挂载 | R1-2 空态直接渲染验证；R2 fresh build 回归 | 保持既有加载时序，避免引入新闪烁风险 |
| 误删 `cart_checkout` 清理或改写 #3108 | 修返回栈时顺带调整下单成功清理逻辑 | 将「支付成功后才清」与「下单成功即清」混淆 | 3108 用例只测取数，不测清理后返回 | 批量 H5/weapp 两副本 | 保留现有清理逻辑不动；仅改导航与空态 | R1-1 断言下单后 cart/快照已清理；R2 定向回归 3108 | 计划锁定 #3108 语义不变 |
| 误改单件结算 #1629 行为 | 全局替换所有 `navigate(route.path)` | 未区分单件/批量 | 单件 checkout 测试 `checkout-post-order-3172` R5-1/R5-2 | `SingleCheckout` vs `BatchCheckout` | 只改 `BatchCheckout` 分支；单件保留 push | R2 中 `checkout-post-order-3172` 回归保持通过 | Out of Scope 明确单件不动 |
| 修复后支付页返回落到外部页面 | 深链直接进 `/checkout` 后 replace 历史 | 没有历史时 `navigate(-1)` 可能离开应用 | 无深链场景测试 | H5 支付页返回、批量结算空态 | 空态提供「去购物车/去首页」与 `BottomNav` 出口；批量 replace 后至少有空态兜底 | R1-2 覆盖无历史/空态出口；R1-1 覆盖正常 Cart→Checkout 历史 | 空态出口与返回栈断言 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 批量下单后返回栈为 `/cart`（replace）+ 购物车/快照清理 + H5 空态标题/返回/行动/底部导航；weapp 批量 `Taro.redirectTo` + weapp 空态行动按钮/底部导航；旧 push 返回 `/checkout` 负例 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-batch-return-3834.test.jsx` | `bash scripts/verify-3834.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + MemoryRouter 返回探针 + DOM） | H5 批量提交成功后点击支付页返回；H5 空购物车渲染 `/checkout`；weapp 批量提交/空购物车渲染；旧 push 负例 | 移动端 H5 + weapp（jsdom 渲染；真实 weapp 产物由 R3 覆盖） | `R1_H5_BATCH_REPLACE_BACK=1` `R1_H5_BATCH_CART_CLEARED=1` `R1_H5_EMPTY_HEADER_BACK=1` `R1_H5_EMPTY_ACTIONS=1` `R1_H5_EMPTY_BOTTOM_NAV=1` `R1_WEAPP_BATCH_REDIRECT=1` `R1_WEAPP_EMPTY_ACTIONS=1` `R1_WEAPP_EMPTY_BOTTOM_NAV=1` `R1_LEGACY_PUSH_BACK_TO_CHECKOUT=1` `R1_VITEST_EXIT=0` | `bash scripts/verify-3834.sh r1` → `docs/evidence/3834/R1-batch-return-render.txt` |
| R2 两源文件 ESLint（no-undef=0）+ 既有结算/购物车定向回归 + fresh H5 构建 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`scripts/verify-3834.sh` | `bash scripts/verify-3834.sh r2`（Node 22 ESLint + 3 文件定向 vitest + 删除 `dist-h5` 后 fresh `npm run build:h5`） | fix commit 后干净工作树；Node 22 + 依赖可用 | 移动端 H5（JS 构建与 jsdom 回归） | `R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_BUILD_H5_EXIT=0` | `bash scripts/verify-3834.sh r2` → `docs/evidence/3834/R2-lint-regression-build-h5.txt` |
| R3 fresh weapp 构建 + wxml 原生 HTML 交互/媒体标签探针 | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`scripts/verify-3834.sh` | `bash scripts/verify-3834.sh r3`（删除 `dist-weapp` 后 fresh `npm run build:weapp` + `dist-weapp/**/*.wxml` 探针） | fix commit 后干净工作树；构建成功且 `dist-weapp/app.json` 存在 | weapp（Taro 构建产物） | `R3_BUILD_WEAPP_EXIT=0` `R3_WXML_NATIVE_TAGS=0` | `bash scripts/verify-3834.sh r3` → `docs/evidence/3834/R3-build-weapp-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + `@testing-library/react`：真实 `render(` / `fireEvent` / DOM；MemoryRouter 回退栈探针；H5 与 weapp 组件真实渲染 |
| R2 | static | Node 22 ESLint（no-undef=0）+ 3 文件定向 vitest 回归 + fresh `build:h5` 退出码（UI 行为由 R1 render 承担） |
| R3 | static | fresh `build:weapp` 退出码 + `dist-weapp/**/*.wxml` 原生标签探针 + `app.json` 存在性 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `localStorage`：顾客 token；cart 含 1 件 `fixtures.cartItem`；`cart_checkout` 快照；mock `POST /api/user/orders/batch` 返回 `{ orders:[{ order_id:'o-3834', requires_assessment:false }] }`；H5 MemoryRouter 初始 `['/cart','/checkout']`，渲染 `/cart` 探针、`/checkout` 批量页、`/payment` 返回探针；空态场景清空 cart 后渲染 `/checkout`；weapp 场景直接渲染 `pages-weapp/Checkout.jsx`（有车/空车），spy `Taro.redirectTo` / `Taro.switchTab`；旧 push 负例在同一 MemoryRouter 先 push 再返回 | `bash scripts/verify-3834.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + DOM） | `docs/evidence/3834/R1-batch-return-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_BATCH_REPLACE_BACK=1` `R1_H5_BATCH_CART_CLEARED=1` `R1_H5_EMPTY_HEADER_BACK=1` `R1_H5_EMPTY_ACTIONS=1` `R1_H5_EMPTY_BOTTOM_NAV=1` `R1_WEAPP_BATCH_REDIRECT=1` `R1_WEAPP_EMPTY_ACTIONS=1` `R1_WEAPP_EMPTY_BOTTOM_NAV=1` `R1_LEGACY_PUSH_BACK_TO_CHECKOUT=1` `R1_VITEST_EXIT=0` | H5 批量仍用 push → 支付页返回落 `/checkout` → `R1_H5_BATCH_REPLACE_BACK` 归零；空态仍裸文本 → `R1_H5_EMPTY_HEADER_BACK` / `R1_H5_EMPTY_ACTIONS` / `R1_H5_EMPTY_BOTTOM_NAV` 归零；weapp 空态无出口 → `R1_WEAPP_EMPTY_ACTIONS` / `R1_WEAPP_EMPTY_BOTTOM_NAV` 归零；weapp 未 redirect → `R1_WEAPP_BATCH_REDIRECT` 归零；负例旧 push 夹具不能区分 → `R1_LEGACY_PUSH_BACK_TO_CHECKOUT` 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；改动 `Checkout.jsx` 与 `pages-weapp/Checkout.jsx`；3 个既有回归测试文件；清空 `dist-h5` 后 fresh `npm run build:h5` | `bash scripts/verify-3834.sh r2`（ESLint + 定向 vitest 3 文件 + fresh build:h5） | `docs/evidence/3834/R2-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_BUILD_H5_EXIT=0` | ESLint 非 0 或 `no-undef>0`；任一既有回归失败或回归文件数非 3；H5 构建失败或复用旧 dist；出现全量 `npm run smoke` / 全量 Go 测试痕迹 → 对应 token 非期望值 |
| R3 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；清空 `dist-weapp` 后 fresh `npm run build:weapp`；`dist-weapp/app.json` 存在；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`） | `bash scripts/verify-3834.sh r3`（fresh build:weapp + 原生标签探针） | `docs/evidence/3834/R3-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_BUILD_WEAPP_EXIT=0` `R3_WXML_NATIVE_TAGS=0` | weapp 构建失败/复用旧 dist/缺 app.json → `R3_BUILD_WEAPP_EXIT` 非 0 或探针计数非 0；wxml 命中 `<div|span|img|button|input|textarea|p|select|a>`（排除 base.wxml）→ `R3_WXML_NATIVE_TAGS` 非 0 |

### Assertions

- **R1**：9 个行为 token 均为 1 且 `R1_VITEST_EXIT=0`。用户面语义：H5 批量下单后从支付页返回落到 `/cart` 而非空白 `/checkout`；下单后购物车与 `cart_checkout` 已按 #3108 清理；H5 空态存在标题「确认订单」+ 可点击返回 + 「去购物车」「去首页」+ 底部导航；weapp 批量 `Taro.redirectTo` 替换历史；weapp 空态有「去购物车」「去首页」与底部导航；旧 push 负例能检出返回 `/checkout` 的旧行为。
- **R2**：5 个 token 取期望值；改动文件无 `no-undef`；3 个既有定向回归通过；fresh H5 构建成功。
- **R3**：2 个 token 取期望值；weapp fresh 构建成功且产物 wxml 无原生 HTML 交互/媒体标签（`base.wxml` 除外）。
- **provenance**：3 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3834` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R1 真实渲染证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3834/R1-batch-return-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3834/R2-lint-regression-build-h5.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3834/R3-build-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3834/pre-ready-3834.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3834.sh r1` | `docs/evidence/3834/R1-batch-return-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_BATCH_REPLACE_BACK=1` `R1_H5_BATCH_CART_CLEARED=1` `R1_H5_EMPTY_HEADER_BACK=1` `R1_H5_EMPTY_ACTIONS=1` `R1_H5_EMPTY_BOTTOM_NAV=1` `R1_WEAPP_BATCH_REDIRECT=1` `R1_WEAPP_EMPTY_ACTIONS=1` `R1_WEAPP_EMPTY_BOTTOM_NAV=1` `R1_LEGACY_PUSH_BACK_TO_CHECKOUT=1` `R1_VITEST_EXIT=0` | 10 个 token 取断言列值 | 旧 push 返回落 `/checkout` → `R1_H5_BATCH_REPLACE_BACK` 归零；空态裸文本无出口 → `R1_H5_EMPTY_HEADER_BACK`/`R1_H5_EMPTY_ACTIONS`/`R1_H5_EMPTY_BOTTOM_NAV` 归零；weapp 未 redirect → `R1_WEAPP_BATCH_REDIRECT` 归零；weapp 空态无出口 → `R1_WEAPP_EMPTY_ACTIONS`/`R1_WEAPP_EMPTY_BOTTOM_NAV` 归零；负例不能区分 push → `R1_LEGACY_PUSH_BACK_TO_CHECKOUT` 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3834.sh r2` | `docs/evidence/3834/R2-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_REGRESSION_TESTS=3` `R2_REGRESSION_EXIT=0` `R2_BUILD_H5_EXIT=0` | 5 个 token 取断言列值 | ESLint 非 0 或 `no-undef` 非 0；回归失败或回归文件数非 3；fresh H5 构建失败；跑全量 smoke/全量 Go 测试 → 对应 token 非期望值 | dev |
| R3 | `bash scripts/verify-3834.sh r3` | `docs/evidence/3834/R3-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_BUILD_WEAPP_EXIT=0` `R3_WXML_NATIVE_TAGS=0` | 2 个 token 取断言列值 | weapp 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 交互/媒体标签（排除 base.wxml）→ 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3834 正文：Owner 人工验收 #3038（2026-12-30，H5）从购物车提交批量订单进入支付确认页后返回：第一次落入空白「购物车是空的」页（无顶部标题/返回栏/底栏）；期望方案 A 或 B；选择 **方案 B**：进入支付页即替换 `/checkout` 历史，返回直接落到购物车，且空态页保留顶部返回/底部导航出口，H5 与 weapp 一致并补真实渲染/路由返回测试。
  2. 实现真值（baseline `origin/develop` @ `bcec60e3f`）：`frontend-mobile/src/pages/Checkout.jsx:745-1010`（`BatchCheckout` 加载、提交、空态）；`frontend-mobile/src/pages-weapp/Checkout.jsx:700-960`（weapp 批量页对应实现）；`frontend-mobile/src/pages/Payment.jsx:230-233`（返回 `navigate(-1)`）；`frontend-mobile/src/pages/Cart.jsx:390-490`（空态/头部/「去逛逛」既有样式可复用）；`frontend-mobile/src/components/BottomNav.jsx` / `components-weapp/BottomNav.jsx`（底部导航双端组件）；`frontend-mobile/src/components/H5PageHeader.jsx`（H5 标题/返回）。
  3. 核心文档/红线：`docs/spec/features.md:58-69`（购物车与批量下单，下单后自动清空）；`docs/spec/ui/ui.md:1300-1305`（#3108 批量结算取数与成功清理 `cart_checkout`）；`docs/spec/ui/ui.md:187`（weapp 页面不得自绘页首/回退按钮）；`AGENTS.md` 前端流程可达性红线（核心流程必须有可见可点控件，禁止原生 HTML 交互标签做 weapp 控件）。
  4. 测试基线：`frontend-mobile/vitest.config.js`（`scripts/page-smoke/**/*.test.jsx`、alias `@tarojs/components`→`taro-shim.js`、`@tarojs/taro`→`taro-stub.js`）；`frontend-mobile/scripts/page-smoke/setup.js`；`checkout-selection-3108.test.jsx`（快照取数/空态负例）；`checkout-post-order-3172.test.jsx`（下单后路由）；`cart-empty-state-3073.test.jsx`（空态居中/去逛逛）。
- **差异核对（只读）**：F1–F6 为现状与期望差异；差异仅落在 H5/weapp 两份批量结算页 + 新增渲染测试 + 证据 runner/产物；不改后端、API、数据库、路由表、平台层、核心文档或单件结算历史行为。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**
  - 空购物车：批量结算渲染有出口的空态（标题/返回/行动/底部导航或 weapp 行动/底部导航），不渲染旧裸 `View` 形态。
  - 非空购物车：不得渲染空态；既有加载/测量/底栏/提交逻辑不变。
  - `orders.length === 0`/无订单返回：保持既有「下单成功，但未生成订单」提示，不导航、不清空购物车。
  - 多节点/身份态：员工阻断视图先于 `BatchCheckout` 返回，不受本改动影响；渲染测试必须显式使用顾客 token（`customerToken()`）。
  - 缺失返回历史（深链）：顶部返回/行动按钮/BottomNav 仍提供可达出口，不依赖 `navigate(-1)` 成功。

## Decision Lock

- **D1（产品/交互，已锁定）**：采用方案 B——批量下单成功后替换 `/checkout` 历史（H5 `replace:true`，weapp 既有 `Taro.redirectTo`），不清空时机改动。理由：#3108 与 `docs/spec/features.md` 已约定下单后清空购物车；方案 A（支付成功前保留购物车/快照）会引入重复下单风险并需改 #3108 语义，超出本 Issue 且与既有核心文档冲突。锁定条件：无；本计划直接执行。
- **D2（空态出口，已锁定）**：H5 空态 = `H5PageHeader`（标题/返回）+ 空态文案 + 「去购物车」「去首页」行动按钮 + `BottomNav`；weapp 空态 = 原生导航栏（不手绘页首，遵守 `ui.md:187`）+ 同文案 + 「去购物车」「去首页」行动按钮 + `BottomNavWeapp`。锁定条件：无。
- **D3（历史与兼容，已锁定）**：不改单件结算 `SingleCheckout` 的 #1629 push 行为；不改 `cart_checkout` 清理时机；不翻转既有测试断言。若审计要求单件一并替换 → 另立 Follow-up，不在本单扩张。
- **D4（证据形态，已锁定）**：R1 必须是真实 `render(` + `fireEvent` + DOM/MemoryRouter 返回栈证据（禁止 grep/静态声明替代）；R2/R3 为静态与双端 fresh build 证据；`scripts/verify-3834.sh` 经 `verify-lib.sh` 对账 token。
- **D5（范围与拆分，已锁定）**：变更文件仅 2 个源文件（H5/weapp Checkout）+ 1 个测试文件 + 1 个 verify runner；未超过 5 个产品文件，无需 `/split`。
- **D6（标签提示）**：`WARN:CHECK_UNKNOWN_TAG status:todo` 与 `WARN:CHECK_UNKNOWN_TAG size:M` 为流程/工作量标签，非 checks 模块；已登记，不静默忽略。`WARN:CHECK_CAP` 未选模块按 `SKIP:CHECK_NOT_SELECTED` 执行内联最小步骤（见页首 Selector 说明）。
- **D7（资源/环境）**：本单无新增外部依赖、无数据库迁移、无 API 契约变化；仅前端 H5/weapp 代码与测试/证据脚本。

## Out of Scope

- 单件结算 `SingleCheckout`（`/checkout?id=`）的历史保留语义（#1629）与返回行为；本单只处理批量结算。
- 方案 A（支付成功前保留购物车/结算快照或待支付订单入口）与后端/订单状态机改动。
- 支付页/评测页自身的返回按钮样式或深链策略（本单只验证从支付页返回落到 `/cart`）。
- 购物车页（`Cart.jsx`）空态样式或底部导航改造（既有 #3073 契约保持）；仅复用其行为口径。
- 后端、API、数据库、locale 文案字典；`docs/spec/*` 核心文档不修改（无冲突）。
- 无真实设备像素级布局验收；本单以 jsdom 渲染 + 双端 fresh build 为机器证据，真机观感由后续常规验收覆盖。

### Workload

- Size: M
- Basis: 2 个源文件（H5/weapp 批量结算页各 1 处导航 + 空态出口）+ 1 个新增渲染测试 + 1 个 verify runner；3 条证据行（R1–R3）；无 migration、无 DB、无外部依赖。
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-batch-return-3834.test.jsx`
- `scripts/verify-3834.sh`
- `docs/evidence/3834/plan.md`
- `docs/evidence/3834/R1-batch-return-render.txt`
- `docs/evidence/3834/R2-lint-regression-build-h5.txt`
- `docs/evidence/3834/R3-build-weapp-probe.txt`
- `docs/evidence/3834/evidence.json`
- `docs/evidence/3834/pre-ready-3834.json`

*Model: DeepSeek V4.1 Flash 1214*

