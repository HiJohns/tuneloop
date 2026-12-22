## Accepted Plan (Rev 2)

Issue: #3700 — [Task] Exclude classic navigation bar from screen height calculations
Checks-Index: v1

Tags: bug, code:js, ui, frontend, status:accepted, needMore

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui,frontend,status:accepted,needMore" --files "frontend-mobile/src/utils/safeArea.js,frontend-mobile/src/platform/index.weapp.js,frontend-mobile/src/platform/browser.js,frontend-mobile/src/components/PageShell.jsx,frontend-mobile/src/components-weapp/BottomNav.jsx,frontend-mobile/src/components/BottomNav.jsx,frontend-mobile/src/pages/Cart.jsx,frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/src/pages-weapp/Detail.jsx,frontend-mobile/src/pages-weapp/Home.jsx,frontend-mobile/src/pages-weapp/Profile.jsx,frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,frontend-mobile/src/pages/TechDetail.jsx,frontend-mobile/src/pages/Invoice.jsx,frontend-mobile/src/pages/ContentPage.jsx,frontend-mobile/src/pages/CreditAssessment.jsx,frontend-mobile/src/pages/StaffInstrumentForm.jsx,frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/app.css,frontend-mobile/src/index.css,frontend-mobile/index.html,frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx,scripts/verify-3700.sh,docs/spec/ui/ui.md,docs/cases/h5-weapp-differences.md,docs/evidence/3700/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> `WARN:CHECK_UNKNOWN_TAG frontend`（前端域习惯标签，非模块名）与 `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore`（流程标签）登记于 Decision Lock D8；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint`），未运行 `npm`、`vitest`、`eslint`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **frontend-diag 应用**：本单不是 Console 运行时错误（无 `ReferenceError`/`TypeError`/白屏），根因由源码定位为「底部安全区未进入布局计算：自定义 TabBar/固定底栏/高度计算未扣减 bottom safe area」；不新增 `console.log`/`alert` 诊断代码，`diag-feasibility` 仅按内联最小步骤核对。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §1.5（常驻底部绝对定位约定）与 §2.9.1（底部导航统一约定）、`docs/cases/h5-weapp-differences.md`（A15 平台层能力分支 / A10 样式渲染差异）、`docs/spec/api/api.md`（本单不改 API 契约）、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）。本单按 `[Core Update Required]` 处理：先补 `docs/spec/ui/ui.md` 的底部安全区布局规范与 `docs/cases/h5-weapp-differences.md` 的 A36 安全区平台差异条目，再改代码；不改 API/features/permissions/iam 文档。

## Rev 2 变更说明（Round 1 audit plan_gap → accepted + needMore）

Rev 1 已由 `/work` 实现并审计（fix commit `c2e167ef29fd`，分支 `origin/issue-3700` @ `1a115a39e`）。Round 1 审计 REJECT，5 个阻塞项全部属于计划覆盖缺口（`root_cause: plan_gap`）：

| 审计 Bug | 缺陷 | 本 Rev 2 计划处置 |
|---|---|---|
| Bug 1 | 共享 `pages/Cart.jsx:692` 底部「去结算」栏（`absolute bottom-0 p-4 pb-6`）无安全区 padding；根容器 `height: 100vh`（:413/:433），weapp 经 `pages-weapp/cart/index.tsx` + `PageShell` 渲染 | 新增 R4：`Cart.jsx` 底栏 `paddingBottom: safeBottomPadding(24)`；ScrollView 内容底部留白 `paddingBottom: safeBottomPadding(96)`（替代固定 `pb-24`，避免增高底栏遮挡最后条目）；真实 `render(` 经典/手势两态断言 |
| Bug 2 | 共享 `pages/Checkout.jsx:1413` `data-testid="checkout-batch-bar"` 的 BatchCheckout 底栏无 `safe-area-pb`（SingleCheckout :862 已有） | 新增 R5：`Checkout.jsx` Batch 底栏 `paddingBottom: safeBottomPadding(24)`；`useBatchBarClearance` 以 `el.offsetHeight` 实测（含新增 padding）驱动 spacer；真实 `render(` 断言底栏 padding 与 spacer 高度 > 底栏 |
| Bug 3 | weapp `pages-weapp/Detail.jsx:216` 根 `height: '100vh'`，:451 底部 CTA 面板（「加入购物车」/「立即租赁」）仅 `padding: 16`，无安全区补偿；悬浮购物车 `bottom: 96`（:440） | 新增 R6：`Detail.jsx` 导入 `getSafeAreaBottomInset`，底栏 `padding: 16, paddingBottom: 16 + safeBottom`，悬浮购物车 `bottom: 96 + safeBottom`；底栏加 `data-testid="detail-bottom-panel"`；真实 `render(` 断言 padding/cart/CTA 可见可点 |
| Bug 4 | weapp `pages-weapp/Profile.jsx:58-59` `EditProfileModal` 底部弹层（`alignItems: 'flex-end'`，内层 `padding: 24`）未叠加安全区（同文件待提交订单弹层 :703 已用 `16 + safeBottom`） | 新增 R7：`EditProfileModal` 内层 `padding: 24, paddingBottom: 24 + safeBottom`（读取 `getSafeAreaBottomInset()`）+ `data-testid="edit-profile-sheet"`；真实 `render(` 断言经典/手势 padding 与取消/保存可点 |
| Bug 5 (High) | `platform/index.weapp.js:340-350` `getWindowInfoCached()` 在 `Taro.getWindowInfo()` throws 时 catch 缓存 `{}`，未按 §1.1 回退 `getSystemInfoSync()`，整个会话 inset=0 | 新增 R8：嵌套 try/catch `getWindowInfo() → getSystemInfoSync() → {}`；测试 getWindowInfo throws 时仍读到 48，两者都 throws 时返回 0 |

> R1–R3 保留（在 Rev 1 基础上补充 ESLint 文件清单与静态断言覆盖新增文件）；fix commit 后必须 `bash scripts/verify-3700.sh all` 重新生成全部 R1–R8 产物（新 provenance），`evidence.json` / `pre-ready-3700.json` 同步重生成。

## 0. 现状与根因（只读核对；Rev 1 baseline `origin/develop` `f2085b7b7`；Rev 2 行为核对基于 `origin/issue-3700` @ `1a115a39e`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | weapp 平台层只读取 `windowWidth`/`windowHeight`/`statusBarHeight`，没有任何 `safeArea` / `safeAreaInsets` 计算 | `frontend-mobile/src/platform/index.weapp.js:317-336` | `getSystemInfoCached()` 仅缓存 `Taro.getSystemInfoSync()`；未读取 `getWindowInfo`，未计算底部系统安全区 inset；`getWindowSize().height` 直接用 `windowHeight` |
| F2 | weapp 自定义 TabBar（`custom:true` 空壳）实际 UI 由 `components-weapp/BottomNav.jsx` 在页面内以 `position:absolute; bottom:0` 渲染，固定 `paddingTop:6 / paddingBottom:6`，没有底部安全区扣减 | `frontend-mobile/src/app.config.ts:118-140`、`frontend-mobile/src/custom-tab-bar/index.jsx:1-10`、`frontend-mobile/src/components-weapp/BottomNav.jsx:57-74` | 在 Android 经典三键导航模式下 TabBar 背景/图标延伸到系统导航栏区域；底部图标与文字被三键遮挡或重叠 |
| F3 | 首页 weapp 高度/底部定位未扣除底部安全区：`viewportHeight = getWindowSize().height - contentTop`，购物车按钮 `position:fixed; bottom:96`，`bannerBottom` 用完整 `getWindowSize().height`；底部 inset 测量依赖 `#bottom-nav` 的 rect | `frontend-mobile/src/pages-weapp/Home.jsx:56,210-226,255-256,587,628,678,694` | 首页 `100vh` 根容器 + `fixed` 裁剪层 + 悬浮购物车 + 自定义 TabBar 全部以完整窗口高度计算；系统底部导航栏区域未排除 |
| F4 | 共享固定底栏已有 `safe-area-pb` 类名但全仓没有定义该 CSS 规则；仅部分页面有零散 env 写法 | `frontend-mobile/src/pages/{ShippingInterface,ReceiveConfirm,StaffReceiveConfirm,ReceivingInterface,StaffInstrumentDetail,Checkout,ReturnConfirm,OrderDetail,StaffDeliverConfirm}.jsx`；`frontend-mobile/src/pages/ContentPage.jsx:155`；`frontend-mobile/src/app.css`、`frontend-mobile/src/index.css` | `safe-area-pb` 是空类名 → 所有固定底部操作栏实际 `padding-bottom` 只有 `p-4` 的 16px；`ContentPage` weapp 分支固定 `paddingBottom:20`；`TechDetail`/`Invoice` 固定 `padding:16`；`CreditAssessment`/`StaffInstrumentForm`/`Payment` 固定底栏也无安全区处理 |
| F5 | weapp 独立实现页存在多处固定底部操作栏未处理安全区：Checkout 单件/批量底栏、OrderDetail 底部动作栏、Payment 底部支付栏；Profile 底部 `BottomNav` 与待提交订单底部弹层 | `frontend-mobile/src/pages-weapp/Checkout.jsx:848,1369`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:471,1082`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:754`；`frontend-mobile/src/pages-weapp/Profile.jsx:395,693-700` | 底部固定操作区/底部弹层覆盖到系统导航栏区域；Checkout 虽有 `useBottomBarClearance` 但底栏自身无安全区 padding |
| F6 | 所有 weapp 页面（除 `credentials` 外）统一经 `PageShell` 包一层；共享页 H5 走 `main.jsx`/`App-H5.jsx`，weapp 走 Taro 入口 | `frontend-mobile/src/components/PageShell.jsx:1-12`；`frontend-mobile/src/pages-weapp/*/index.tsx` | `PageShell` 是 weapp 页面唯一公共外壳：可在此下发 CSS 变量 `--safe-area-bottom`，供共享页固定底栏的 `.safe-area-pb` 类与内联 helper 消费，无需逐页重建布局 |
| F7 | 仓库已有 H5/weapp 平台能力对称约定（A15）与共享页 UI 规范；`docs/spec/ui/ui.md` §1.5 只写「绝对定位 bottom-0」，未写底部安全区；`h5-weapp-differences.md` 尚无安全区条目 | `docs/spec/ui/ui.md:71,1390-1398`；`docs/cases/h5-weapp-differences.md:30-31`（A15/A10） | 文档未记录底部安全区口径，需 Core Update 同步 |
| F8 | Rev 1 实现后共享购物车底部「去结算」栏仍无安全区 padding；根容器 `100vh`，ScrollView 固定 `pb-24`（96px）未随底栏增高补偿 | `frontend-mobile/src/pages/Cart.jsx:413,433,448,692`（`origin/issue-3700`） | Android 经典三键导航下购物车结算栏被系统三键覆盖/重叠，最后条目可能被增高底栏遮挡 |
| F9 | Rev 1 实现后共享批量结算页 `checkout-batch-bar` 仍无安全区；SingleCheckout 底栏已有 `safe-area-pb` | `frontend-mobile/src/pages/Checkout.jsx:862,1413`（`origin/issue-3700`） | 共享 H5 / weapp `pages/checkout` 批量「确认支付」栏位于系统导航栏区域；`useBatchBarClearance` 需以实测 offsetHeight 跟随增高底栏 |
| F10 | Rev 1 实现后 weapp 乐器详情页底部 CTA 面板（100vh 根 + `padding:16`）与悬浮购物车（`bottom:96`）均无安全区补偿 | `frontend-mobile/src/pages-weapp/Detail.jsx:216,440,451`（`origin/issue-3700`） | 详情页「加入购物车 / 立即租赁」主购买 CTA 在经典三键导航下被系统导航栏遮挡 |
| F11 | Rev 1 实现后 `EditProfileModal` 底部弹层（`alignItems: 'flex-end'`，内层 `padding:24`）无安全区，与同文件待提交订单弹层不一致 | `frontend-mobile/src/pages-weapp/Profile.jsx:58-59,86,701-703`（`origin/issue-3700`） | 编辑资料弹层「取消 / 保存」按钮贴底，被三键导航栏覆盖 |
| F12 | Rev 1 实现的 `getWindowInfoCached()` catch 仅缓存 `{}`，`Taro.getWindowInfo()` throws 时不会回退 `getSystemInfoSync()` | `frontend-mobile/src/platform/index.weapp.js:340-350`（`origin/issue-3700`） | 旧/异常基础库下整个会话 safe inset 为 0，原缺陷复现（与 §1.1 锁定的 fallback 链不符） |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 计算可用高度、底部固定栏位置或底部安全区时必须排除经典导航栏区域 | 新增纯函数 `computeBottomSafeInset`（`src/utils/safeArea.js`）：优先 `safeAreaInsets.bottom`，否则 `screenHeight - safeArea.bottom`；非负、有限、合理范围校验，异常值返回 0。平台层新增 `getSafeAreaBottomInset()` 与 `getViewportHeight()`（`platform/index.weapp.js` 用 `Taro.getWindowInfo()` 优先、`getSystemInfoSync()` 兜底；`platform/browser.js` 对称导出 `getSafeAreaBottomInset=0` / `getViewportHeight=innerHeight`）。Home 的 `viewportHeight`/banner 计算改用 `getViewportHeight()`；PageShell 把运行时 inset 写入 CSS 变量 `--safe-area-bottom` 下发给所有固定底栏 |
| 2. 底部 TabBar / 固定底部按钮完整显示在系统三键导航栏上方，不被遮挡/不重叠，各 Tab 可见可点 | `components-weapp/BottomNav.jsx` 底部 `paddingBottom = 6 + getSafeAreaBottomInset()`（背景延伸到底部、图标/文字位于安全区上方；结构/tab 构造/点击逻辑不动）；共享固定底栏通过 `.safe-area-pb` CSS 规则叠加 `16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px))`；内联 padding 的底栏（`TechDetail`/`Invoice`/`ContentPage`/共享 Cart/共享 BatchCheckout/weapp Checkout/OrderDetail/Payment/Profile 弹层/weapp Detail）改用 `safeBottomPadding(base)` 或 `paddingBottom: base + getSafeAreaBottomInset()`；`CreditAssessment`/`StaffInstrumentForm`/`pages/Payment.jsx` 固定底栏补 `safe-area-pb` 类。R1/R4/R5/R6/R7 用真实 `render(` 验证 BottomNav/Home/Cart/BatchCheckout/Detail/Profile 弹层布局与点击，R2 验证双端构建与 wxml/CSS 探针 |
| 3. 手势导航模式（无三键导航栏）不额外增加空白高度 | `computeBottomSafeInset` 对 `safeAreaInsets.bottom=0` 或 `safeArea.bottom === screenHeight` 返回 0；`BottomNav` 在 inset=0 时 `paddingBottom` 保持 6px；固定底栏 `safeBottomPadding(16)` 在变量为 0 时等于 `16px + env(...)`，Android 手势模式返回基础 padding；R1 断言 `GESTURE_NAV_ZERO=0`、`BOTTOMNAV_GESTURE_PADDING=6`、`HOME_CART_BOTTOM_GESTURE=96`、`PAGESHELL_VAR_GESTURE=0`，并以旧硬编码/错误留白负例反驳 |
| 4. 不硬编码机型像素；按运行时可获得的窗口/安全区信息计算 | 所有尺寸从 `getWindowInfo`/`getSystemInfoSync` 的 `screenHeight`/`windowHeight`/`safeArea`/`safeAreaInsets` 运行时计算；新 util 无设备像素常量；R1 用两组不同屏幕尺寸（如 screenHeight 900→48、800→60）和经典/手势/非法输入证明公式随运行时信息变化（`NO_HARDCODED_PIXEL=1`、`INVALID_INFO_ZERO=0`） |
| 5. 使用 `100vh`、固定高度容器、底部定位或自定义 TabBar 的页面同步适配，避免页面底部内容不可达 | 自定义 TabBar（BottomNav weapp/H5）加安全区 padding；weapp Home 用 `getViewportHeight()` 计算 scroll 内容最小高度/触底阈值，并提高购物车 `bottom`；weapp Profile 底部垫片与待提交弹层 padding 叠加 inset，且 `EditProfileModal` 弹层 `paddingBottom: 24 + safeBottom`；weapp Checkout/OrderDetail/Payment 底栏 padding 与内容底部留白叠加 inset（Checkout 测量自动包含新底栏高度）；共享 `pages/Cart.jsx`（100vh 根）底栏 `safeBottomPadding(24)` + ScrollView `safeBottomPadding(96)`；共享 `pages/Checkout.jsx` Batch 底栏 `safeBottomPadding(24)` 且 spacer 实测跟随；weapp `Detail.jsx`（100vh 根）底栏 `paddingBottom: 16 + safeBottom`、悬浮购物车 `bottom: 96 + safeBottom`；共享固定底栏 CSS 类与 `safeBottomPadding` helper 统一覆盖；H5 `viewport-fit=cover` + `env(safe-area-inset-bottom)` 兜底。R1/R2/R4/R5/R6/R7 覆盖 |
| 6. 验收：经典导航真机 TabBar 位于系统导航栏上方、图标文字可点、页面内容无异常空白/滚动死区；手势导航贴底无多余空白；其他页面布局不回归 | R1 通过纯函数 + 真实 `render(`（BottomNav/PageShell/Home，经典与手势两态）锁定布局数值与点击交互；R2 跑 ESLint（`no-undef=0`）+ 前端回归定向 vitest（含既有首页滚动/排序/profile/scroll 测试）+ fresh `build:h5`/`build:weapp` + weapp wxml 原生 HTML 探针 + 构建产物 CSS 断言。真机复测作为部署/人工侧项由 accept 阶段人工验收清单承接（不在 `/work` 执行） |

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §1.5 | 「常驻功能绝对脱离」只规定 `absolute bottom-0 z-50` 锁外层视口，未定义底部安全区；§2.9.1 底部导航约定未提安全区 | 新增「底部安全区（#3700）」规范：底部自定义 TabBar/固定操作区必须避开运行时底部安全区（Android 经典三键导航栏/iOS home indicator）；weapp 由 platform 运行时 `safeArea`/`safeAreaInsets` 计算 bottom inset，经 `PageShell` CSS 变量 `--safe-area-bottom` 下发到 `.safe-area-pb` 底栏与 `BottomNav` padding；H5 使用 `env(safe-area-inset-bottom)`（`viewport-fit=cover`）；手势导航 inset=0 时不得额外留白；禁止硬编码机型像素；使用 `100vh`/固定高度/底部定位/自定义 TabBar 的页面必须同步扣除/补偿安全区，保证底部控件可见可点、内容可达 | 核心 UI 文档必须记录底部安全区布局契约，防止后续新增底栏再次遗漏 |
| `docs/cases/h5-weapp-differences.md` §2 可接受差异清单 | 只有 A15 平台层分支/A10 样式渲染差异，无底部安全区条目 | 新增 A36「底部系统安全区（#3700）」：H5 用 CSS `env(safe-area-inset-bottom)` + `viewport-fit=cover`；weapp 用 `getWindowInfo`/`getSystemInfoSync` 的 `safeArea`/`safeAreaInsets` 运行时计算，经 `PageShell` CSS 变量与平台 helper 下发；判定依据：机制不同（可接受），两端用户可见结果等价——经典三键导航时 TabBar/固定操作区在系统导航栏上方、图标文字可见可点，手势导航无多余空白，禁止硬编码机型像素 | AGENTS.md 强制同步：发现 H5↔weapp 表现差异必须登记权威清单，禁止静默引入差异 |

> `docs/spec/api/api.md` 无 API 契约变更不改；`docs/spec/features.md`、`docs/spec/permissions.md` 无相关条目不改；`docs/topics/iam/iam.md` 为外部 symlink 不改；`README.md` 无相关描述不改。

## 1. 实现设计（实现前锁定）

### 1.1 纯函数与平台 API（`frontend-mobile/src/utils/safeArea.js`、`platform/index.weapp.js`、`platform/browser.js`）

新增 `frontend-mobile/src/utils/safeArea.js`：

- 导出常量 `SAFE_BOTTOM_VAR = 'var(--safe-area-bottom, env(safe-area-inset-bottom, 0px))'`。
- `computeBottomSafeInset({ screenHeight, windowHeight, safeArea, safeAreaInsets } = {})`：
  - 输入全部经 `Number()` 归一，非有限数视为缺失；
  - 优先取 `safeAreaInsets.bottom`（`getWindowInfo` 直接给 inset），若有限且 `>= 0` 采用；
  - 否则若 `safeArea.bottom` 有限：以 `screenHeight - safeArea.bottom` 计算（WeChat `safeArea` 为屏幕坐标系；`screenHeight` 缺失时回退 `windowHeight - safeArea.bottom`，若为负则忽略）；
  - 结果必须 `>= 0`；当参考高度（`screenHeight` 或 `windowHeight`）可用且结果 `> 参考高度 * 0.5` 时判为异常 API 值返回 0（防止伪造/错误信息撑出巨大空白；不硬编码任何机型像素）；
  - 其余缺失/`NaN`/负数/越界一律返回 `0`；合法值 `Math.round` 取整。
- `safeBottomPadding(basePx)`：`basePx` 经有限/非负归一（非法按 0），返回 `calc(<base>px + ${SAFE_BOTTOM_VAR})`。供共享页固定底栏内联样式使用，CSS var 未定义时自动回退 `env(safe-area-inset-bottom, 0px)`。

平台层：

- `platform/index.weapp.js` 新增 `getWindowInfoCached()`：优先调用 `Taro.getWindowInfo()`（存在且为函数时；throws 时回退 `Taro.getSystemInfoSync()`；两者都 throws 时缓存 `{}`），`getWindowInfo` 不存在时直接 `getSystemInfoSync()`；保留原有 `getWindowSize()`/`getStatusBarHeight()` 行为不变。**Rev 2 修正（Bug 5）**：禁止在 `getWindowInfo()` throws 时直接缓存 `{}`，必须走 fallback 链 `getWindowInfo() → getSystemInfoSync() → {}`（嵌套 try/catch 或显式先失败再 fallback）。
- 导出 `getSafeAreaBottomInset()` = `computeBottomSafeInset(getWindowInfoCached())`。
- 导出 `getViewportHeight()` = `Math.max(0, (Number(info.windowHeight) || 667) - getSafeAreaBottomInset())`。
- `platform/browser.js` 对称导出 `getSafeAreaBottomInset = () => 0` 与 `getViewportHeight = () => (window.innerHeight || 667)`（A15 平台层对称；H5 安全区由 CSS env 承担）。

### 1.2 全局 CSS 变量与 `.safe-area-pb`（`components/PageShell.jsx`、`app.css`、`index.css`、`index.html`）

- `components/PageShell.jsx`（weapp 页面唯一外壳）：导入 `View` 与 `getSafeAreaBottomInset`（从 `../platform`）；渲染 `<View style={{ '--safe-area-bottom': `${getSafeAreaBottomInset()}px` }}>{children}<DialogHost /></View>`。保留 `useDidShow(() => notifyDialogHosts())` 与 `DialogHost` 位置；外层 View 无定位/宽高样式，不改变现有页面根布局（`100vh` 根仍撑满，fixed/absolute 子元素定位基准不变）；CSS 自定义属性通过 React/Taro style 以 inline 方式下发，weapp 子元素继承。
- `frontend-mobile/src/app.css` 与 `frontend-mobile/src/index.css` 末尾各追加：
  ```css
  .safe-area-pb {
    padding-bottom: 16px;
    padding-bottom: calc(16px + env(safe-area-inset-bottom, 0px));
    padding-bottom: calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)));
  }
  ```
  位于 `@tailwind utilities` 之后以覆盖 `p-4` 的 `padding-bottom`；weapp 由 `PageShell` 提供 `--safe-area-bottom`，H5 回退 `env(...)`（`index.html` viewport meta 增加 `viewport-fit=cover`）。
- 共享页已带 `safe-area-pb` 的 9 个固定底栏（ShippingInterface/ReceiveConfirm/StaffReceiveConfirm/ReceivingInterface/StaffInstrumentDetail/Checkout/ReturnConfirm/OrderDetail/StaffDeliverConfirm）自动生效，无需逐页改样式；`CreditAssessment`/`StaffInstrumentForm`/`pages/Payment.jsx` 固定底栏补 `safe-area-pb` 类。

### 1.3 自定义 TabBar 与 H5 底栏（`components-weapp/BottomNav.jsx`、`components/BottomNav.jsx`）

- `components-weapp/BottomNav.jsx`：从 `../platform` 额外导入 `getSafeAreaBottomInset`；渲染时 `const safeBottom = getSafeAreaBottomInset()`；底栏 style 的 `paddingBottom` 由 `6` 改为 `6 + safeBottom`，其余（`position:'absolute'`、`bottom:0`、配色、tabs、onClick）保持不变。背景仍铺到底部、图标文字随 padding 抬到安全区上方；inset=0 时仍为 6px 不新增空白。
- `components/BottomNav.jsx`（H5）：在底栏 inline style 增加 `paddingBottom: 'calc(8px + env(safe-area-inset-bottom, 0px))'`（覆盖 `py-2` 的 bottom，top 保持 8px）；其余不变。

### 1.4 weapp 页面高度/底部定位（Home/Profile/Checkout/OrderDetail/Payment）

- `pages-weapp/Home.jsx`：
  - 平台导入追加 `getSafeAreaBottomInset, getViewportHeight`；`const safeBottom = useMemo(() => getSafeAreaBottomInset(), [])`；
  - `viewportHeight = useMemo(() => Math.max(0, getViewportHeight() - contentTop), [contentTop])`（`shouldLoadMore` 与 `computeContentMinHeight` 基于可用视口）；
  - `BannerImage` 的 `scrH` 与 `bannerBottom` 的 `bh` 改用 `getViewportHeight()`；
  - 购物车入口 `bottom: 96 + safeBottom`；`measureBottomInset` 仍用 `getWindowSize().height` 与 `#bottom-nav` 的 `rect.top`（BottomNav padding 增高后 rect.top 自然上移，测量包含安全区，滚到底内容 padding 自动覆盖）；
  - 不改滚动/架构/主题/菜单逻辑。
- `pages-weapp/Profile.jsx`：导入 `getSafeAreaBottomInset`；底部垫片 `height: 120 + safeBottom`；待提交订单底部弹层内层 `padding: 16, paddingBottom: 16 + safeBottom`；**Rev 2（Bug 4）** `EditProfileModal` 内调用 `const safeBottom = getSafeAreaBottomInset()`，底部弹层内层 style 改为 `padding: 24, paddingBottom: 24 + safeBottom` 并加 `data-testid="edit-profile-sheet"`（`取消`/`保存` 按钮与点击逻辑不变）。
- `pages-weapp/Checkout.jsx`：导入 `getSafeAreaBottomInset`；`SingleCheckout` 与 `BatchCheckout` 各自 `const safeBottom = getSafeAreaBottomInset()`；单件底栏 `padding:16, paddingBottom: 16 + safeBottom`；批量底栏 `padding:16, paddingBottom: 24 + safeBottom`；`useBottomBarClearance` 测量到的底栏高度自然增高，内容留白自动跟随。
- `pages-weapp/order-detail/OrderDetail.jsx`：导入 `getSafeAreaBottomInset`；主内容 `paddingBottom: 120 + safeBottom`；底部动作栏 `padding:16, paddingBottom: 16 + safeBottom`。
- `pages-weapp/payment/Payment.jsx`：导入 `getSafeAreaBottomInset`；底部支付栏 `padding:16, paddingBottom: 16 + safeBottom`；ScrollView 底部占位 `<View style={{ height: 80 + safeBottom }} />`。
- **Rev 2（Bug 3）`pages-weapp/Detail.jsx`**：平台导入追加 `getSafeAreaBottomInset`；组件内 `const safeBottom = getSafeAreaBottomInset()`；底部 CTA 面板（`:451`）style 改为 `padding: 16, paddingBottom: 16 + safeBottom` 并加 `data-testid="detail-bottom-panel"`；悬浮购物车 `detail-cart-entry`（`:440`）`bottom: 96 + safeBottom`；根 `100vh` flex 结构、CTA 按钮点击逻辑/文案「加入购物车」「立即租赁」不变。
- **Rev 2（Bug 1）`pages/Cart.jsx`（共享 H5/weapp）**：导入 `safeBottomPadding`（`../utils/safeArea`）；底部「去结算」栏（`:692`）加 inline `style={{ paddingBottom: safeBottomPadding(24) }}`（基础 `pb-6`=24px，叠加 `var(--safe-area-bottom, env(safe-area-inset-bottom, 0px))`；H5 由 env 生效、weapp 由 `PageShell` CSS var 生效）；`ScrollView data-testid="cart-scroll"`（`:448`）加 inline `paddingBottom: safeBottomPadding(96)`（基础 `pb-24`=96px 叠加同一安全区变量），保证底栏增高后最后条目仍可滚到；`height:'100vh'` 根结构与结算逻辑不变。
- **Rev 2（Bug 2）`pages/Checkout.jsx`（共享 H5/weapp）**：导入 `safeBottomPadding`；`BatchCheckout` 底栏 `data-testid="checkout-batch-bar"`（`:1413`）加 inline `style={{ paddingBottom: safeBottomPadding(24) }}`（基础 `pb-6`=24px + 安全区）；`useBatchBarClearance` 已通过 `ref={barRef}` 读取 `el.offsetHeight` 并用 `computeBarClearance({ measuredHeight, fallback })` 更新 `checkout-batch-bottom-spacer` 高度，padding 增高后实测值自然包含安全区，spacer 随之增大；不改 `SingleCheckout`（`:862` 已有 `safe-area-pb`）与算术唯一判定 `computeBarClearance`。

### 1.5 共享页固定底栏（`TechDetail`/`Invoice`/`ContentPage`/`CreditAssessment`/`StaffInstrumentForm`/`pages/Payment.jsx`）

- `pages/TechDetail.jsx`：导入 `safeBottomPadding`；底部固定栏 `padding:16, paddingBottom: safeBottomPadding(16)`；ScrollView 内容 `paddingBottom: safeBottomPadding(120)`。
- `pages/Invoice.jsx`：导入 `safeBottomPadding`；底部固定栏 `padding:16, paddingBottom: safeBottomPadding(16)`。
- `pages/ContentPage.jsx`：导入 `safeBottomPadding`；同意流底部操作区 `paddingBottom: safeBottomPadding(20)`（替换 `env.isMiniProgram ? 20 : calc(...)` 分支，两端统一走 CSS var/env 回退）。
- `pages/CreditAssessment.jsx`、`pages/StaffInstrumentForm.jsx`、`pages/Payment.jsx`：固定底栏 className 追加 `safe-area-pb`。

### 1.6 测试（新增 `frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`）

vitest + jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `waitFor` / `screen`；用 `vi.hoisted` 可变状态 + `vi.mock('../../src/platform', ...)`（基于 `platform/index.weapp` 实际模块，覆盖 `getSafeAreaBottomInset` / `getViewportHeight`，保留 `env.isMiniProgram=true` 与其他导出）按需切换 inset；每个断言向 stdout 输出 `KEY=value` 合同 token。用例：

1. 纯函数（不依赖平台）：`computeBottomSafeInset` 经典三键（`screenHeight:900, windowHeight:850, safeArea:{bottom:852}` → `48`）、另一机型（`screenHeight:800, safeArea:{bottom:740}` → `60`）、`safeAreaInsets:{bottom:34}` 优先（→`34`）、手势（`safeArea.bottom===screenHeight` → `0`）、缺失/非法（`NaN`/负数/空对象/越界 >50% → `0`）；`safeBottomPadding(16)` 含 `calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`，非法 base 归 0。输出 `CLASSIC_NAV_INSET=48`、`DIFFERENT_DEVICE_INSET=60`、`GESTURE_NAV_ZERO=0`、`INVALID_INFO_ZERO=0`、`NO_HARDCODED_PIXEL=1`、`SAFE_PADDING_HELPER=1`。
2. 平台读取：`vi.resetModules()` 后用 `vi.spyOn(Taro, 'getSystemInfoSync')` 返回经典三键 info（无 `getWindowInfo` 或 spy `getWindowInfo`），动态 import `platform/index.weapp.js`，断言 `getSafeAreaBottomInset()===48`、`getViewportHeight()===852`；输出 `PLATFORM_WEAPP_INSET=48`。
3. `components-weapp/BottomNav.jsx` 真实 `render(`：经典 inset=48 → `#bottom-nav` style `paddingBottom=54px`，4 个 tab 文案「首页/商城/维修/我的」可见，点击「商城」触发 `Taro.switchTab({url:'/pages-weapp/mall/index'})`；手势 inset=0 → `paddingBottom=6px`；输出 `BOTTOMNAV_CLASSIC_PADDING=54`、`BOTTOMNAV_GESTURE_PADDING=6`、`BOTTOMNAV_TABS_CLICKABLE=1`。
4. `components/PageShell.jsx` 真实 `render(`：经典 inset → 外层 View `style.getPropertyValue('--safe-area-bottom')==='48px'` 且子页面内容渲染；手势 → `'0px'`；输出 `PAGESHELL_VAR_CLASSIC=48`、`PAGESHELL_VAR_GESTURE=0`。
5. `pages-weapp/Home.jsx` 真实 `render(`（stub `fetch` 返回 categories/banners/instruments 空列表，`Taro.getSystemInfoSync` 固定 `windowWidth:375, windowHeight:667, statusBarHeight:20`，配合 mock `getViewportHeight=900-inset`）：经典 inset=48 → `[data-testid="home-cart-entry"]` style `bottom='144px'`，列表内容容器 minHeight 体现 `getViewportHeight()-contentTop`；手势 inset=0 → `bottom='96px'`；输出 `HOME_CART_BOTTOM_CLASSIC=144`、`HOME_CART_BOTTOM_GESTURE=96`、`HOME_VIEWPORT_EXCLUDES_NAV=1`。
6. 可证伪负例：内联旧形态判定函数（BottomNav 固定 `paddingBottom:6`、Home 购物车固定 `bottom:96`、无安全区变量）在经典 inset=48 下被同一判定拒绝（`false`）；输出 `NEGATIVE_OLD_LAYOUT_REJECTED=1`。
7. 静态断言（同测试文件读取源文件）：`TechDetail.jsx`/`Invoice.jsx`/`ContentPage.jsx` 使用 `safeBottomPadding`，weapp Checkout/OrderDetail/Payment 使用 `getSafeAreaBottomInset` 且底栏 paddingBottom 叠加 safeBottom，`CreditAssessment.jsx`/`StaffInstrumentForm.jsx`/`pages/Payment.jsx` 固定底栏含 `safe-area-pb`，`app.css`/`index.css` 含 `.safe-area-pb` 与 `--safe-area-bottom` 规则，`index.html` 含 `viewport-fit=cover`；**Rev 2 追加静态断言**：`pages/Cart.jsx` 含 `safeBottomPadding(24)` 与 `safeBottomPadding(96)`、`pages/Checkout.jsx` 含 `safeBottomPadding(24)`、`pages-weapp/Detail.jsx` 含 `getSafeAreaBottomInset` 与 `paddingBottom: 16 + safeBottom`、`pages-weapp/Profile.jsx` 含 `paddingBottom: 24 + safeBottom`；任一缺失对应判定为 false 并使测试失败。
8. **R4（Rev 2）Cart 真实 `render(`**（MemoryRouter + `cart-profile-scroll-3373` 同款顾客 token/种子购物车 fixture + `PageShell` 包裹 + mock platform inset 48/0）：查询 `[data-testid="cart-scroll"]` 与底部「去结算」栏；底栏 style `paddingBottom` 为 `calc(24px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`，结合 PageShell 下发的 `--safe-area-bottom`（48px/0px）解析出经典总底距 `24+48=72`、手势 `24`；`cart-scroll` style `paddingBottom` 为 `calc(96px + var(...))`；「去结算」按钮可见可点；输出 `CART_BAR_CLASSIC_TOTAL=72`、`CART_BAR_GESTURE_TOTAL=24`、`CART_SCROLL_SAFE_PADDING=1`、`CART_BAR_VISIBLE_CLICKABLE=1`。
9. **R5（Rev 2）共享 BatchCheckout 真实 `render(`**（`/checkout` 无 id + 顾客 token + 非空购物车 fixture，`PageShell` 包裹 + mock platform inset 48/0；按需 stub `HTMLElement.prototype.offsetHeight` 使 `checkout-batch-bar` 返回 156）：断言 `[data-testid="checkout-batch-bar"]` style `paddingBottom` 为 `calc(24px + var(...))`，解析经典总底距 `72`/手势 `24`；`useBatchBarClearance` 读取 `offsetHeight=156` 后 `[data-testid="checkout-batch-bottom-spacer"]` 高度 = `156+16=172` 且 > 底栏高度（证明 spacer 随 padding 增高跟随）；「确认支付」按钮可见；输出 `CHECKOUT_BATCH_BAR_CLASSIC_TOTAL=72`、`CHECKOUT_BATCH_BAR_GESTURE_TOTAL=24`、`CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR=1`、`CHECKOUT_BATCH_CTA_VISIBLE=1`。
10. **R6（Rev 2）weapp Detail 真实 `render(`**（`/?id=inst-long` + 顾客 token + `detail-sn-fulltext-2967` 同款 fetch fixture，mock platform inset 48/0）：等待 `[data-testid="detail-bottom-panel"]` 与 `加入购物车`/`立即租赁` 渲染；经典 `panel.style.paddingBottom='64px'`、手势 `'16px'`；`[data-testid="detail-cart-entry"]` style.bottom 经典 `'144px'`、手势 `'96px'`；`fireEvent.click` 加入购物车后文案变「已加入购物车」（或触发加购状态），证明 CTA 可点；输出 `DETAIL_PANEL_CLASSIC_PADDING=64`、`DETAIL_PANEL_GESTURE_PADDING=16`、`DETAIL_CART_BOTTOM_CLASSIC=144`、`DETAIL_CTA_CLICKABLE=1`。
11. **R7（Rev 2）weapp Profile `EditProfileModal` 真实 `render(`**（`weapp-profile-badge-3087` 同款顾客/员工 fetch fixture + mock platform inset 48/0）：点击「编辑资料」打开弹层，等待 `[data-testid="edit-profile-sheet"]`；经典 `paddingBottom='72px'`、手势 `'24px'`；`取消`/`保存` 按钮可见且点击取消关闭弹层；输出 `EDIT_SHEET_CLASSIC_PADDING=72`、`EDIT_SHEET_GESTURE_PADDING=24`、`EDIT_SHEET_ACTIONS_CLICKABLE=1`。
12. **R8（Rev 2）平台 fallback**（`vi.resetModules()` 后动态 import `platform/index.weapp.js`）：spy `Taro.getWindowInfo` throws + `Taro.getSystemInfoSync` 返回经典 info（`screenHeight:900, safeArea:{bottom:852}`）→ `getSafeAreaBottomInset()===48`；两者均 throws（或 getWindowInfo throws 且 getSystemInfoSync throws）→ `0`；输出 `PLATFORM_WEAPP_FALLBACK_INSET=48`、`PLATFORM_WEAPP_BOTH_THROW_ZERO=0`。

### 1.7 证据 runner（新增 `scripts/verify-3700.sh`）

结构复用 `scripts/verify-3697.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3700`；末行 `verify_lib_finish 3700`；`verify_lib_dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3700` 与 `tmp`；**Rev 2 扩展支持 `r1`–`r8` / `all`（`all` 顺序 r1..r8，`artifact_for`/`all_artifacts_exist`/`finalize` 覆盖 R1–R8 八个产物）**；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 缺失/依赖缺失 exit 2 不得 PASS；每个合同 token 做 `expect`，不符则该行失败并最终输出 `RESULT: FAIL`。R4–R8 各自以 `vitest run --config vitest.config.js scripts/page-smoke/safe-area-3700.test.jsx -t '#3700 R4'`（同理 R5–R8）只跑对应 describe 并提取该行 token，写各自产物。

- `r1`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/safe-area-3700.test.jsx`；提取并逐个 `expect`：`CLASSIC_NAV_INSET=48`、`DIFFERENT_DEVICE_INSET=60`、`GESTURE_NAV_ZERO=0`、`INVALID_INFO_ZERO=0`、`NO_HARDCODED_PIXEL=1`、`SAFE_PADDING_HELPER=1`、`PLATFORM_WEAPP_INSET=48`、`BOTTOMNAV_CLASSIC_PADDING=54`、`BOTTOMNAV_GESTURE_PADDING=6`、`BOTTOMNAV_TABS_CLICKABLE=1`、`PAGESHELL_VAR_CLASSIC=48`、`PAGESHELL_VAR_GESTURE=0`、`HOME_CART_BOTTOM_CLASSIC=144`、`HOME_CART_BOTTOM_GESTURE=96`、`HOME_VIEWPORT_EXCLUDES_NAV=1`、`NEGATIVE_OLD_LAYOUT_REJECTED=1`；按 vitest 退出码输出 `SAFE_AREA_RENDER_EXIT=0`；写 `docs/evidence/3700/R1-safe-area-render.txt`。
- `r2`：Node 22：
  - ESLint 变更源文件（`--no-ignore -f json -o <tmp>`）：统计 `no-undef` 总数为 0；输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`；
  - 定向 vitest 回归（真实 `render(`）：`scripts/page-smoke/safe-area-3700.test.jsx`、`home-scroll-layout.test.jsx`、`home-sort.test.jsx`、`h5-scroll-contract-3377.test.jsx`、`scroll-bridge-3372.test.jsx`、`scroll-prefix-3372.test.jsx`、`weapp-profile-badge-3087.test.jsx`、`h5-scroll-loss-3375.test.jsx`；输出 `MOBILE_REGRESSION_EXIT=0`；
  - `rm -rf dist-h5 dist-weapp` 后 `npm run build:h5`（`MOBILE_H5_BUILD_EXIT=0`）、`npm run build:weapp`（`MOBILE_WEAPP_BUILD_EXIT=0`）；
  - 构建产物断言：`dist-weapp/app.wxss` 含 `.safe-area-pb` 且含 `var(--safe-area-bottom` → `WEAPP_SAFE_AREA_CSS=1`；`dist-h5` CSS 产物含 `.safe-area-pb` 且含 `safe-area-inset-bottom` → `H5_SAFE_AREA_CSS=1`；
  - wxml 原生 HTML 探针：`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` 必须为 0 → `WEAPP_RAW_HTML_COUNT=0`；
  - 写 `docs/evidence/3700/R2-regression-build.txt`。
- `r3`：文档静态断言（`grep -Fq`）：`docs/spec/ui/ui.md` 含 `#3700`、`--safe-area-bottom`、`safe-area-inset-bottom`、`经典三键导航`、`手势导航`、`禁止硬编码`（`DOC_UI_SAFE_AREA=1`）；`docs/cases/h5-weapp-differences.md` 含 `A36`、`#3700`、`safe-area-inset-bottom`、`safeArea`、`PageShell`（`DOC_H5_WEAPP_SAFE_AREA=1`）；`DOCS_CHECK_EXIT=0`；写 `docs/evidence/3700/R3-docs-sync.txt`。
- **Rev 2 `r4`**：Node 22 vitest `safe-area-3700.test.jsx -t '#3700 R4'`；提取并 `expect`：`CART_BAR_CLASSIC_TOTAL=72`、`CART_BAR_GESTURE_TOTAL=24`、`CART_SCROLL_SAFE_PADDING=1`、`CART_BAR_VISIBLE_CLICKABLE=1`；按 vitest 退出码输出 `CART_RENDER_EXIT=0`；写 `docs/evidence/3700/R4-cart-bottom-bar.txt`。
- **Rev 2 `r5`**：Node 22 vitest `safe-area-3700.test.jsx -t '#3700 R5'`；提取并 `expect`：`CHECKOUT_BATCH_BAR_CLASSIC_TOTAL=72`、`CHECKOUT_BATCH_BAR_GESTURE_TOTAL=24`、`CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR=1`、`CHECKOUT_BATCH_CTA_VISIBLE=1`；按 vitest 退出码输出 `CHECKOUT_BATCH_RENDER_EXIT=0`；写 `docs/evidence/3700/R5-checkout-batch-bar.txt`。
- **Rev 2 `r6`**：Node 22 vitest `safe-area-3700.test.jsx -t '#3700 R6'`；提取并 `expect`：`DETAIL_PANEL_CLASSIC_PADDING=64`、`DETAIL_PANEL_GESTURE_PADDING=16`、`DETAIL_CART_BOTTOM_CLASSIC=144`、`DETAIL_CTA_CLICKABLE=1`；按 vitest 退出码输出 `DETAIL_RENDER_EXIT=0`；写 `docs/evidence/3700/R6-detail-bottom-panel.txt`。
- **Rev 2 `r7`**：Node 22 vitest `safe-area-3700.test.jsx -t '#3700 R7'`；提取并 `expect`：`EDIT_SHEET_CLASSIC_PADDING=72`、`EDIT_SHEET_GESTURE_PADDING=24`、`EDIT_SHEET_ACTIONS_CLICKABLE=1`；按 vitest 退出码输出 `EDIT_SHEET_RENDER_EXIT=0`；写 `docs/evidence/3700/R7-profile-edit-sheet.txt`。
- **Rev 2 `r8`**：Node 22 vitest `safe-area-3700.test.jsx -t '#3700 R8'`；提取并 `expect`：`PLATFORM_WEAPP_FALLBACK_INSET=48`、`PLATFORM_WEAPP_BOTH_THROW_ZERO=0`；按 vitest 退出码输出 `PLATFORM_FALLBACK_EXIT=0`；写 `docs/evidence/3700/R8-platform-fallback.txt`。
- **Rev 2 R2 更新**：`eslint_files` 追加 `src/pages/Cart.jsx`、`src/pages/Checkout.jsx`、`src/pages-weapp/Detail.jsx`（Profile 已在列）；定向回归列表已含 `safe-area-3700.test.jsx`、`cart-profile-scroll-3373.test.jsx`、`checkout-bottom-bar-3371.test.jsx`（追加 `checkout-bottom-bar-3371.test.jsx` 作为批量/单件底栏留白回归）。
- `/work` 在 fix commit 后于干净 worktree 运行 `bash scripts/verify-3700.sh all` 刷新 R1–R8，生成 `docs/evidence/3700/plan.md`、`docs/evidence/3700/evidence.json`（schema v1，`dirty=false`，`commit` 等于最新 fix commit，`build` 含该 commit 短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3700/pre-ready-3700.json`（经 `pre-ready-check.sh` 生成）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 底部安全区运行时计算（纯函数+平台读取）与自定义 TabBar/PageShell/Home 布局渲染：经典三键 inset=48 作用于 BottomNav padding、PageShell CSS var、Home 购物车 offset/可用视口；手势 inset=0 无额外留白；平台对称 API；共享页 helper/类/CSS/viewport 静态接线（含 Cart/BatchCheckout/Detail/Profile 弹层）；旧硬编码形态负例 | `frontend-mobile/src/utils/safeArea.js`、`frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/src/platform/browser.js`、`frontend-mobile/src/components/PageShell.jsx`、`frontend-mobile/src/components-weapp/BottomNav.jsx`、`frontend-mobile/src/components/BottomNav.jsx`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/TechDetail.jsx`、`frontend-mobile/src/pages/Invoice.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/src/pages/CreditAssessment.jsx`、`frontend-mobile/src/pages/StaffInstrumentForm.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/app.css`、`frontend-mobile/src/index.css`、`frontend-mobile/index.html`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r1`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `screen` 渲染 BottomNav/PageShell/WeappHome；纯函数与平台读取断言；静态接线断言；可证伪负例） | 经典三键导航（`screenHeight:900, windowHeight:850, safeArea.bottom:852` → inset 48）与手势导航（`safeArea.bottom:900` → inset 0）；另一机型 `800/740` → 60；`safeAreaInsets.bottom:34` 优先；非法/缺失/越界 → 0；Home 渲染返回空分类/列表；BottomNav 点击「商城」 | mobile weapp（运行时 safeArea）+ H5（平台对称 export / CSS env，jsdom 真实 DOM 渲染） | 纯函数输出 `CLASSIC_NAV_INSET=48`、`DIFFERENT_DEVICE_INSET=60`、`GESTURE_NAV_ZERO=0`、`INVALID_INFO_ZERO=0`、`NO_HARDCODED_PIXEL=1`、`SAFE_PADDING_HELPER=1`；平台 `PLATFORM_WEAPP_INSET=48`；BottomNav 经典/手势 padding `54px`/`6px` 且 4 个 tab 可见点击 `BOTTOMNAV_TABS_CLICKABLE=1`；PageShell CSS var `48px`/`0px`；Home 购物车 bottom `144px`/`96px` 且可用视口扣除安全区 `HOME_VIEWPORT_EXCLUDES_NAV=1`；共享页 helper/类/CSS/`viewport-fit=cover` 接线齐全；旧形态被拒 `NEGATIVE_OLD_LAYOUT_REJECTED=1`；`SAFE_AREA_RENDER_EXIT=0` | `bash scripts/verify-3700.sh r1` → `docs/evidence/3700/R1-safe-area-render.txt` |
| R2 移动端回归与双端构建：变更源文件 ESLint `no-undef=0`（含 Cart/Checkout/Detail）；安全区新测试 + 首页滚动/排序/滚动契约/profile/滚动桥接/结账底栏留白定向 vitest 回归全部通过；fresh `build:h5`/`build:weapp` 通过；构建 CSS 含 `.safe-area-pb` 与安全区变量/env；weapp wxml 不含原生 HTML 交互/媒体标签 | 上述产品源文件（含 Cart/Checkout/Detail）+ 测试 + `scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r2`（Node 22：ESLint JSON 统计 `no-undef` + 9 个定向 vitest 回归 + fresh `npm run build:h5` + `npm run build:weapp` + 构建 CSS 断言 + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用；无原生 HTML 新增 | mobile H5 构建产物 + weapp 构建产物（DOM render 回归） | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_SAFE_AREA_CSS=1` `H5_SAFE_AREA_CSS=1` `WEAPP_RAW_HTML_COUNT=0`；负例：任一 ESLint/回归/构建非 0、`no-undef>0`、构建 CSS 缺 `.safe-area-pb` 或 `var(--safe-area-bottom` / `safe-area-inset-bottom`、`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签即 FAIL | `bash scripts/verify-3700.sh r2` → `docs/evidence/3700/R2-regression-build.txt` |
| R3 核心/差异文档同步：`docs/spec/ui/ui.md` 底部安全区规范、`docs/cases/h5-weapp-differences.md` A36 平台差异条目 | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r3`（grep 静态断言） | fix commit 后文档文本 | docs 静态 | `DOC_UI_SAFE_AREA=1` `DOC_H5_WEAPP_SAFE_AREA=1` `DOCS_CHECK_EXIT=0` | `bash scripts/verify-3700.sh r3` → `docs/evidence/3700/R3-docs-sync.txt` |
| R4（Rev 2）共享购物车底栏与内容留白安全区：经典 24+48=72 / 手势 24；ScrollView 留白 `calc(96px + var(--safe-area-bottom, env(...)))`；「去结算」可见可点 | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r4`（Node 22 vitest jsdom 真实 `render(` Cart + PageShell，经典/手势两态） | 经典 inset=48 与手势 inset=0；顾客 token + 种子购物车 | mobile H5/weapp 共享页（PageShell CSS var / H5 env） | `CART_BAR_CLASSIC_TOTAL=72` `CART_BAR_GESTURE_TOTAL=24` `CART_SCROLL_SAFE_PADDING=1` `CART_BAR_VISIBLE_CLICKABLE=1` `CART_RENDER_EXIT=0`；负例：仍固定 `pb-6` 无 `safeBottomPadding(24)` 或留白未叠加变量 → 对应 token 0/不符、vitest 非 0 即 FAIL | `bash scripts/verify-3700.sh r4` → `docs/evidence/3700/R4-cart-bottom-bar.txt` |
| R5（Rev 2）共享 BatchCheckout 底栏安全区：经典 24+48=72 / 手势 24；`useBatchBarClearance` 实测 offsetHeight=156 → spacer 172 > 底栏；「确认支付」可见 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r5`（Node 22 vitest jsdom 真实 `render(` BatchCheckout + PageShell，经典/手势 + offsetHeight 夹具） | 经典 inset=48 与手势 inset=0；`/checkout` 无 id + 顾客 token + 非空购物车；底栏 offsetHeight=156 | mobile H5/weapp 共享页 | `CHECKOUT_BATCH_BAR_CLASSIC_TOTAL=72` `CHECKOUT_BATCH_BAR_GESTURE_TOTAL=24` `CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR=1` `CHECKOUT_BATCH_CTA_VISIBLE=1` `CHECKOUT_BATCH_RENDER_EXIT=0`；负例：batch 底栏未加 safe padding 或 spacer 未随实测底栏高度增长 → token 0/不符、vitest 非 0 即 FAIL | `bash scripts/verify-3700.sh r5` → `docs/evidence/3700/R5-checkout-batch-bar.txt` |
| R6（Rev 2）weapp 乐器详情页 100vh 底栏安全区：经典 paddingBottom 64 / 手势 16；悬浮购物车 bottom 144 / 96；「加入购物车」可点 | `frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r6`（Node 22 vitest jsdom 真实 `render(` WeappDetail，经典/手势两态 + 点击 CTA） | 经典 inset=48 与手势 inset=0；`/?id=inst-long` + 顾客 token + 详情 fetch fixture | mobile weapp（runtime safeArea + 100vh flex） | `DETAIL_PANEL_CLASSIC_PADDING=64` `DETAIL_PANEL_GESTURE_PADDING=16` `DETAIL_CART_BOTTOM_CLASSIC=144` `DETAIL_CTA_CLICKABLE=1` `DETAIL_RENDER_EXIT=0`；负例：底栏仍 `padding:16` 未叠加或购物车仍固定 bottom=96 → token 不符、vitest 非 0 即 FAIL | `bash scripts/verify-3700.sh r6` → `docs/evidence/3700/R6-detail-bottom-panel.txt` |
| R7（Rev 2）weapp Profile 编辑资料底部弹层安全区：经典 paddingBottom 72 / 手势 24；取消/保存可见可点 | `frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r7`（Node 22 vitest jsdom 真实 `render(` WeappProfile + 点击编辑资料打开弹层，经典/手势两态） | 经典 inset=48 与手势 inset=0；顾客/员工 fetch fixture | mobile weapp（bottom sheet `alignItems:flex-end`） | `EDIT_SHEET_CLASSIC_PADDING=72` `EDIT_SHEET_GESTURE_PADDING=24` `EDIT_SHEET_ACTIONS_CLICKABLE=1` `EDIT_SHEET_RENDER_EXIT=0`；负例：EditProfileModal 仍固定 `padding:24` 无 safeBottom → token 不符、vitest 非 0 即 FAIL | `bash scripts/verify-3700.sh r7` → `docs/evidence/3700/R7-profile-edit-sheet.txt` |
| R8（Rev 2）weapp 平台 fallback：`getWindowInfo` throws → `getSystemInfoSync` 仍得 inset=48；两者都 throws → 0 | `frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`、`scripts/verify-3700.sh` | `bash scripts/verify-3700.sh r8`（Node 22 vitest：`vi.resetModules()` + spy `getWindowInfo`/`getSystemInfoSync` + 动态 import 实际模块） | getWindowInfo throws + getSystemInfoSync 经典 info（`screenHeight:900, safeArea:{bottom:852}`）；两者皆 throws | mobile weapp 平台层 | `PLATFORM_WEAPP_FALLBACK_INSET=48` `PLATFORM_WEAPP_BOTH_THROW_ZERO=0` `PLATFORM_FALLBACK_EXIT=0`；负例：catch 直接缓存 `{}` 不回退 → `PLATFORM_WEAPP_FALLBACK_INSET=0`、vitest 非 0 即 FAIL | `bash scripts/verify-3700.sh r8` → `docs/evidence/3700/R8-platform-fallback.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render+static | vitest jsdom 真实 `render(` + `fireEvent` + `screen` 渲染 BottomNav/PageShell/WeappHome，纯函数与平台读取断言，共享页接线静态断言 + 可证伪负例 |
| R2 | command+render | ESLint 变更源文件 + 8 个定向 vitest render 回归 + fresh H5/weapp 构建 + 构建 CSS 安全区断言 + wxml 原生标签探针 |
| R3 | static+command | 两份文档静态契约断言（`ui.md`/`h5-weapp-differences.md`） |
| R4 | render+command | vitest jsdom 真实 `render(` 共享 Cart + PageShell（经典/手势两态）+ 底栏/ScrollView padding 断言 + 结算按钮可见可点 |
| R5 | render+command | vitest jsdom 真实 `render(` 共享 BatchCheckout + PageShell（经典/手势两态）+ offsetHeight 夹具 + spacer 跟随断言 |
| R6 | render+command | vitest jsdom 真实 `render(` weapp Detail（经典/手势两态）+ 底栏 padding/购物车 bottom 断言 + CTA 点击 |
| R7 | render+command | vitest jsdom 真实 `render(` weapp Profile + 打开编辑资料弹层（经典/手势两态）+ 弹层 padding/按钮点击 |
| R8 | command+render | vitest 平台层 fallback 动态 import：getWindowInfo throws → getSystemInfoSync 回退；两者皆 throws → 0 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 运行时窗口信息夹具：经典三键 `screenHeight:900, windowHeight:850, safeArea:{bottom:852}`（inset 48）；另一机型 `screenHeight:800, windowHeight:760, safeArea:{bottom:740}`（inset 60）；`safeAreaInsets:{bottom:34}`；手势 `safeArea.{bottom:900}`（inset 0）；非法/缺失/负数/越界；`safeBottomPadding(16)`；BottomNav/PageShell/WeappHome 渲染使用 mock platform inset 48/0；Home fetch 返回 categories/banners/instruments 空列表 | `bash scripts/verify-3700.sh r1`（vitest run `scripts/page-smoke/safe-area-3700.test.jsx`；真实 `render(` BottomNav/PageShell/WeappHome；纯函数与动态 import 平台实际模块；静态源文件断言） | `docs/evidence/3700/R1-safe-area-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`SAFE_AREA_RENDER_EXIT=0` `CLASSIC_NAV_INSET=48` `DIFFERENT_DEVICE_INSET=60` `GESTURE_NAV_ZERO=0` `INVALID_INFO_ZERO=0` `NO_HARDCODED_PIXEL=1` `SAFE_PADDING_HELPER=1` `PLATFORM_WEAPP_INSET=48` `BOTTOMNAV_CLASSIC_PADDING=54` `BOTTOMNAV_GESTURE_PADDING=6` `BOTTOMNAV_TABS_CLICKABLE=1` `PAGESHELL_VAR_CLASSIC=48` `PAGESHELL_VAR_GESTURE=0` `HOME_CART_BOTTOM_CLASSIC=144` `HOME_CART_BOTTOM_GESTURE=96` `HOME_VIEWPORT_EXCLUDES_NAV=1` `NEGATIVE_OLD_LAYOUT_REJECTED=1` | BottomNav 仍固定 `paddingBottom:6` → `BOTTOMNAV_CLASSIC_PADDING` 非 54；Home 购物车仍固定 `bottom:96` 或未用可用视口 → `HOME_CART_BOTTOM_CLASSIC`/`HOME_VIEWPORT_EXCLUDES_NAV` 非 1；PageShell 未下发 `--safe-area-bottom` → `PAGESHELL_VAR_*` 非期望；手势 inset 仍加固定 48px 空白 → `GESTURE_NAV_ZERO`/`BOTTOMNAV_GESTURE_PADDING`/`HOME_CART_BOTTOM_GESTURE` 偏移；硬编码某机型像素（两组设备返回同一 inset）→ `NO_HARDCODED_PIXEL=0`；非法输入抛错或返回非 0 → `INVALID_INFO_ZERO` 非 0；共享页未接线 helper/类/CSS/`viewport-fit` → 静态断言失败；旧形态未被拒 → `NEGATIVE_OLD_LAYOUT_REJECTED=0`；vitest 非 0 → `SAFE_AREA_RENDER_EXIT=1` |
| R2 | fix commit 后干净工作树；Node 22；变更源文件清单 + 8 个定向 page-smoke 测试；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3700.sh r2`（ESLint JSON 统计 `no-undef` + 定向 vitest render 回归 + `npm run build:h5` + `npm run build:weapp` + 构建 CSS grep + wxml 原生标签 grep） | `docs/evidence/3700/R2-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_SAFE_AREA_CSS=1` `H5_SAFE_AREA_CSS=1` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；构建 CSS 缺 `.safe-area-pb` 或 `var(--safe-area-bottom` / `safe-area-inset-bottom`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 |
| R3 | fix commit 后两份文档文本；ui.md §1.5/§2.9.1、h5-weapp-differences.md §2 A36 | `bash scripts/verify-3700.sh r3`（grep 静态断言） | `docs/evidence/3700/R3-docs-sync.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_SAFE_AREA=1` `DOC_H5_WEAPP_SAFE_AREA=1` `DOCS_CHECK_EXIT=0` | ui.md 缺 `#3700`/`--safe-area-bottom`/`safe-area-inset-bottom`/`经典三键导航`/`手势导航`/`禁止硬编码`；h5-weapp-differences.md 缺 `A36`/`#3700`/`safeArea`/`PageShell`；任一 token 0 |
| R4 | 共享 Cart fixture：顾客 token + `cart_user-1` 种子购物车条目；PageShell mock platform inset 48/0 | `bash scripts/verify-3700.sh r4`（vitest run `safe-area-3700.test.jsx -t '#3700 R4'`；真实 `render(` MemoryRouter Cart 包裹 PageShell） | `docs/evidence/3700/R4-cart-bottom-bar.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`CART_BAR_CLASSIC_TOTAL=72` `CART_BAR_GESTURE_TOTAL=24` `CART_SCROLL_SAFE_PADDING=1` `CART_BAR_VISIBLE_CLICKABLE=1` `CART_RENDER_EXIT=0` | 底栏无 `safeBottomPadding(24)` 或仍固定 `pb-6` → classic total 非 72；手势仍加固定空白 → 非 24；cart-scroll 未叠加 `safeBottomPadding(96)` → 0；按钮被隐藏/不可点 → 0；vitest 非 0 → exit 非 0 |
| R5 | 共享 BatchCheckout fixture：`/checkout` 无 id + 顾客 token + 非空购物车；PageShell mock inset 48/0；`checkout-batch-bar` offsetHeight=156 | `bash scripts/verify-3700.sh r5`（vitest run `safe-area-3700.test.jsx -t '#3700 R5'`；真实 `render(` Checkout 包裹 PageShell） | `docs/evidence/3700/R5-checkout-batch-bar.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`CHECKOUT_BATCH_BAR_CLASSIC_TOTAL=72` `CHECKOUT_BATCH_BAR_GESTURE_TOTAL=24` `CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR=1` `CHECKOUT_BATCH_CTA_VISIBLE=1` `CHECKOUT_BATCH_RENDER_EXIT=0` | batch 底栏未叠 `safeBottomPadding(24)` → classic/gesture total 不符；spacer 未随实测底栏 156 增至 172 或未 > 底栏 → 0；「确认支付」不可见 → 0；vitest 非 0 → exit 非 0 |
| R6 | weapp Detail fixture：`/?id=inst-long` + 顾客 token + 详情三段 fetch；mock platform inset 48/0 | `bash scripts/verify-3700.sh r6`（vitest run `safe-area-3700.test.jsx -t '#3700 R6'`；真实 `render(` WeappDetail + fireEvent CTA） | `docs/evidence/3700/R6-detail-bottom-panel.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_PANEL_CLASSIC_PADDING=64` `DETAIL_PANEL_GESTURE_PADDING=16` `DETAIL_CART_BOTTOM_CLASSIC=144` `DETAIL_CTA_CLICKABLE=1` `DETAIL_RENDER_EXIT=0` | 底栏仍 `padding:16` → classic 非 64 / gesture 非 16；购物车仍 `bottom:96` → classic 非 144；CTA 不可见/不可点 → 0；vitest 非 0 → exit 非 0 |
| R7 | weapp Profile fixture：顾客/员工 token + profile fetch fixture；点击「编辑资料」打开弹层；mock platform inset 48/0 | `bash scripts/verify-3700.sh r7`（vitest run `safe-area-3700.test.jsx -t '#3700 R7'`；真实 `render(` WeappProfile + fireEvent 打开/取消弹层） | `docs/evidence/3700/R7-profile-edit-sheet.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`EDIT_SHEET_CLASSIC_PADDING=72` `EDIT_SHEET_GESTURE_PADDING=24` `EDIT_SHEET_ACTIONS_CLICKABLE=1` `EDIT_SHEET_RENDER_EXIT=0` | EditProfileModal 仍固定 `padding:24` → classic 非 72 / gesture 非 24；取消/保存不可点或取消不关闭 → 0；vitest 非 0 → exit 非 0 |
| R8 | 平台 fallback fixture：`getWindowInfo` throws + `getSystemInfoSync` 返回经典 info（`screenHeight:900, safeArea:{bottom:852}`）；以及两者皆 throws | `bash scripts/verify-3700.sh r8`（vitest run `safe-area-3700.test.jsx -t '#3700 R8'`；`vi.resetModules()` + spy + 动态 import `platform/index.weapp.js`） | `docs/evidence/3700/R8-platform-fallback.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PLATFORM_WEAPP_FALLBACK_INSET=48` `PLATFORM_WEAPP_BOTH_THROW_ZERO=0` `PLATFORM_FALLBACK_EXIT=0` | catch 直接缓存 `{}` 不回退 `getSystemInfoSync` → fallback inset 非 48（0）；两者 throws 抛错或返回非 0 → 非 0；vitest 非 0 → exit 非 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3700`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 17 个 token；R2 8 个 token；R3 3 个 token；R4 5 个 token；R5 5 个 token；R6 5 个 token；R7 4 个 token；R8 3 个 token）。
- ID set：R1 tokens = `SAFE_AREA_RENDER_EXIT`、`CLASSIC_NAV_INSET`、`DIFFERENT_DEVICE_INSET`、`GESTURE_NAV_ZERO`、`INVALID_INFO_ZERO`、`NO_HARDCODED_PIXEL`、`SAFE_PADDING_HELPER`、`PLATFORM_WEAPP_INSET`、`BOTTOMNAV_CLASSIC_PADDING`、`BOTTOMNAV_GESTURE_PADDING`、`BOTTOMNAV_TABS_CLICKABLE`、`PAGESHELL_VAR_CLASSIC`、`PAGESHELL_VAR_GESTURE`、`HOME_CART_BOTTOM_CLASSIC`、`HOME_CART_BOTTOM_GESTURE`、`HOME_VIEWPORT_EXCLUDES_NAV`、`NEGATIVE_OLD_LAYOUT_REJECTED`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_SAFE_AREA_CSS`、`H5_SAFE_AREA_CSS`、`WEAPP_RAW_HTML_COUNT`；R3 tokens = `DOC_UI_SAFE_AREA`、`DOC_H5_WEAPP_SAFE_AREA`、`DOCS_CHECK_EXIT`；R4 tokens = `CART_RENDER_EXIT`、`CART_BAR_CLASSIC_TOTAL`、`CART_BAR_GESTURE_TOTAL`、`CART_SCROLL_SAFE_PADDING`、`CART_BAR_VISIBLE_CLICKABLE`；R5 tokens = `CHECKOUT_BATCH_RENDER_EXIT`、`CHECKOUT_BATCH_BAR_CLASSIC_TOTAL`、`CHECKOUT_BATCH_BAR_GESTURE_TOTAL`、`CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR`、`CHECKOUT_BATCH_CTA_VISIBLE`；R6 tokens = `DETAIL_RENDER_EXIT`、`DETAIL_PANEL_CLASSIC_PADDING`、`DETAIL_PANEL_GESTURE_PADDING`、`DETAIL_CART_BOTTOM_CLASSIC`、`DETAIL_CTA_CLICKABLE`；R7 tokens = `EDIT_SHEET_RENDER_EXIT`、`EDIT_SHEET_CLASSIC_PADDING`、`EDIT_SHEET_GESTURE_PADDING`、`EDIT_SHEET_ACTIONS_CLICKABLE`；R8 tokens = `PLATFORM_FALLBACK_EXIT`、`PLATFORM_WEAPP_FALLBACK_INSET`、`PLATFORM_WEAPP_BOTH_THROW_ZERO`。
- language：用户面中文文案逐字断言「首页」「商城」「维修」「我的」「去结算」「确认支付」「加入购物车」「立即租赁」「编辑资料」「取消」「保存」；类名/CSS 断言使用 `.safe-area-pb`、`--safe-area-bottom`、`safe-area-inset-bottom`；文档断言使用原词 `#3700`、`经典三键导航`、`手势导航`、`禁止硬编码`、`A36`、`safeArea`、`PageShell`。
- derived values：经典 `900-852=48`、另一机型 `800-740=60`、`safeAreaInsets.bottom=34` 优先；手势 0；BottomNav padding `6+48=54px` / `6+0=6px`；PageShell var `48px`/`0px`；Home cart bottom `96+48=144px`/`96+0=96px`；Cart bar `24+48=72px`/`24+0=24px`；BatchCheckout bar 同 72/24 且 spacer `156+16=172` > 156；Detail panel `16+48=64px`/`16+0=16px`、cart `96+48=144px`/`96+0=96px`；EditProfileModal sheet `24+48=72px`/`24+0=24px`；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 先断言纯函数/平台（经典→手势→非法），再渲染 BottomNav/PageShell/Home（经典→手势）并静态断言共享页接线；R2 先 ESLint 后定向 vitest 回归再 fresh H5/weapp 构建与 CSS/wxml 探针；R3 文档静态断言；R4–R7 先渲染经典 inset=48 断言布局/交互，再切换手势 inset=0 断言无额外留白；R8 先 getWindowInfo throws 回退经典、再两者皆 throws 归 0。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3700` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3700/R1-safe-area-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R3-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R4-cart-bottom-bar.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R5-checkout-batch-bar.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R6-detail-bottom-panel.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R7-profile-edit-sheet.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3700/R8-platform-fallback.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3700.sh r1` | `docs/evidence/3700/R1-safe-area-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SAFE_AREA_RENDER_EXIT=0` `CLASSIC_NAV_INSET=48` `DIFFERENT_DEVICE_INSET=60` `GESTURE_NAV_ZERO=0` `INVALID_INFO_ZERO=0` `NO_HARDCODED_PIXEL=1` `SAFE_PADDING_HELPER=1` `PLATFORM_WEAPP_INSET=48` `BOTTOMNAV_CLASSIC_PADDING=54` `BOTTOMNAV_GESTURE_PADDING=6` `BOTTOMNAV_TABS_CLICKABLE=1` `PAGESHELL_VAR_CLASSIC=48` `PAGESHELL_VAR_GESTURE=0` `HOME_CART_BOTTOM_CLASSIC=144` `HOME_CART_BOTTOM_GESTURE=96` `HOME_VIEWPORT_EXCLUDES_NAV=1` `NEGATIVE_OLD_LAYOUT_REJECTED=1` | 同左 | BottomNav 仍固定 `paddingBottom:6`；Home 购物车仍固定 `bottom:96` 或未扣安全区视口；PageShell 未下发 CSS var；手势 inset 仍加空白；硬编码机型像素导致两机型同值；非法输入抛错或非 0；共享页 helper/类/CSS/`viewport-fit` 缺失；旧形态未被拒；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3700.sh r2` | `docs/evidence/3700/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_SAFE_AREA_CSS=1` `H5_SAFE_AREA_CSS=1` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；构建 CSS 缺 `.safe-area-pb` 或安全区变量/env；dist-weapp 非 base.wxml 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 | dev |
| R3 | `bash scripts/verify-3700.sh r3` | `docs/evidence/3700/R3-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_SAFE_AREA=1` `DOC_H5_WEAPP_SAFE_AREA=1` `DOCS_CHECK_EXIT=0` | 同左 | ui.md 缺 `#3700`/`--safe-area-bottom`/`safe-area-inset-bottom`/`经典三键导航`/`手势导航`/`禁止硬编码`；h5-weapp-differences.md 缺 `A36`/`#3700`/`safeArea`/`PageShell`；任一 token 0 | dev |
| R4 | `bash scripts/verify-3700.sh r4` | `docs/evidence/3700/R4-cart-bottom-bar.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CART_RENDER_EXIT=0` `CART_BAR_CLASSIC_TOTAL=72` `CART_BAR_GESTURE_TOTAL=24` `CART_SCROLL_SAFE_PADDING=1` `CART_BAR_VISIBLE_CLICKABLE=1` | 同左 | Cart 底栏仍固定 `pb-6` 无 `safeBottomPadding(24)`；手势仍加固定空白；cart-scroll 留白未叠加安全区变量；「去结算」不可见/不可点；vitest 非 0 → 对应 token 反向 | dev |
| R5 | `bash scripts/verify-3700.sh r5` | `docs/evidence/3700/R5-checkout-batch-bar.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CHECKOUT_BATCH_RENDER_EXIT=0` `CHECKOUT_BATCH_BAR_CLASSIC_TOTAL=72` `CHECKOUT_BATCH_BAR_GESTURE_TOTAL=24` `CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR=1` `CHECKOUT_BATCH_CTA_VISIBLE=1` | 同左 | Batch 底栏未加 `safeBottomPadding(24)`；spacer 未随实测 offsetHeight=156 增至 172 且 > 底栏；「确认支付」不可见；vitest 非 0 → 对应 token 反向 | dev |
| R6 | `bash scripts/verify-3700.sh r6` | `docs/evidence/3700/R6-detail-bottom-panel.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_RENDER_EXIT=0` `DETAIL_PANEL_CLASSIC_PADDING=64` `DETAIL_PANEL_GESTURE_PADDING=16` `DETAIL_CART_BOTTOM_CLASSIC=144` `DETAIL_CTA_CLICKABLE=1` | 同左 | Detail 底栏仍 `padding:16` 无 safeBottom；购物车仍固定 `bottom:96`；「加入购物车」不可见/不可点；vitest 非 0 → 对应 token 反向 | dev |
| R7 | `bash scripts/verify-3700.sh r7` | `docs/evidence/3700/R7-profile-edit-sheet.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`EDIT_SHEET_RENDER_EXIT=0` `EDIT_SHEET_CLASSIC_PADDING=72` `EDIT_SHEET_GESTURE_PADDING=24` `EDIT_SHEET_ACTIONS_CLICKABLE=1` | 同左 | EditProfileModal 仍固定 `padding:24` 无 safeBottom；取消/保存不可点或取消不关闭；vitest 非 0 → 对应 token 反向 | dev |
| R8 | `bash scripts/verify-3700.sh r8` | `docs/evidence/3700/R8-platform-fallback.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PLATFORM_FALLBACK_EXIT=0` `PLATFORM_WEAPP_FALLBACK_INSET=48` `PLATFORM_WEAPP_BOTH_THROW_ZERO=0` | 同左 | getWindowInfo throws 未回退 getSystemInfoSync（缓存 `{}`）→ fallback inset 0；两者都 throws 抛错或返回非 0；vitest 非 0 → 对应 token 反向 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3700 现象/期望/验收要点（Android 经典三键导航模式下底部自定义 TabBar/固定操作区被系统导航栏遮挡；手势导航无额外空白；禁止硬编码像素；`100vh`/固定高度/底部定位/自定义 TabBar 同步适配）；② weapp 平台层 = `frontend-mobile/src/platform/index.weapp.js:317-336`（仅 `getSystemInfoSync` 缓存 windowWidth/windowHeight/statusBarHeight，无 safeArea）；③ 自定义 TabBar = `frontend-mobile/src/app.config.ts:118-140`（`custom:true` 空壳）+ `frontend-mobile/src/components-weapp/BottomNav.jsx:57-74`（`position:absolute; bottom:0; paddingTop:6; paddingBottom:6`）；④ Home 高度/底部定位 = `frontend-mobile/src/pages-weapp/Home.jsx:56,210-226,255-256,587,628,678,694`；⑤ 共享底栏 `safe-area-pb` 9 处与空类名 = `frontend-mobile/src/pages/*.jsx`、`app.css`/`index.css`；⑥ weapp 独立底栏 = `pages-weapp/Checkout.jsx:848,1369`、`pages-weapp/order-detail/OrderDetail.jsx:471,1082`、`pages-weapp/payment/Payment.jsx:754`、`pages-weapp/Profile.jsx:693-700`；⑦ PageShell = `frontend-mobile/src/components/PageShell.jsx:1-12`（除 credentials 外全部 weapp 页面经其包裹）；⑧ H5 入口 = `frontend-mobile/src/main.jsx`（Vite `index.css`）+ `frontend-mobile/index.html:5`（viewport meta，无 `viewport-fit=cover`）；⑨ 测试框架 = `frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`）；⑩ 证据框架 = `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3697.sh` runner 结构；⑪ 规范 = `docs/spec/ui/ui.md:71,1390-1398`、`docs/cases/h5-weapp-differences.md:26-45`、`AGENTS.md` 跨端 UI/可达性/样式禁区/布局方法论；**Rev 2 追加（Round 1 audit 实测 `origin/issue-3700` @ `1a115a39e`）**：⑫ 共享 Cart 底栏/根 = `frontend-mobile/src/pages/Cart.jsx:413,433,448,692`（`pb-6` / `pb-24` / `height:100vh`；weapp 经 `pages-weapp/cart/index.tsx` + `PageShell`）；⑬ 共享 Checkout = `frontend-mobile/src/pages/Checkout.jsx:862`（Single `safe-area-pb`）、`:1413`（Batch bar `p-4 pb-6`）、`:887-905`（`useBatchBarClearance` 量 `el.offsetHeight`）；⑭ weapp Detail = `frontend-mobile/src/pages-weapp/Detail.jsx:216,440,451`；⑮ Profile 编辑资料弹层 = `frontend-mobile/src/pages-weapp/Profile.jsx:58-59,86,701-703`；⑯ platform `getWindowInfoCached` = `frontend-mobile/src/platform/index.weapp.js:340-350`。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对 HEAD 与 `origin/develop`（Rev 1 基线 `f2085b7b7`）；Rev 2 修复在 `origin/issue-3700` @ `1a115a39e`（fix commit `c2e167ef29fd`）之上继续，核对上述 ⑫–⑯ 行号/结构仍成立；`git grep -n "safeArea\|safeAreaInsets\|safe-area-pb" origin/issue-3700 -- frontend-mobile/src` 与 `git grep -nE "bottom-0|alignItems: 'flex-end'"` 确认仅剩本计划列出的缺口（其它 `flex-end`/`bottom-0` 命中为居中模态/卡片内标签/全屏遮罩，不在底部固定操作区范围，见 Out of Scope）。若同区域已被他人改动或基线与上述行号/结构不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` §1.5/§2.9.1 未记录底部安全区口径（本单 R3 补）；`docs/cases/h5-weapp-differences.md` 无安全区条目（本单 R3 补 A36）；不改 `docs/spec/api/api.md`（无 API 契约变化）、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`README.md`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint`），未运行 `npm`/`vitest`/`eslint`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 无微信原生渲染/真机触摸；weapp 用 mock platform inset 驱动真实 `render(` 断言内联样式与点击行为，平台真实读取用 spy `Taro.getSystemInfoSync` 动态 import 验证；R2 用 fresh `build:h5`/`build:weapp` + 构建 CSS 探针 + wxml 原生 HTML 探针兜底；Android 经典三键真机复测（设备/系统/微信版本待测试补充，见 Issue 正文）属部署/人工侧项，由 accept 阶段人工验收清单承接，不在 `/work` 运行。
- **工具说明**：`Taro.getWindowInfo` 在旧基础库可能不存在，platform 层已设计 `getSystemInfoSync()` 兜底；`safeArea` 坐标按微信文档为屏幕坐标系，`screenHeight - safeArea.bottom` 计算；`safeAreaInsets.bottom` 存在时优先。无数据库迁移、无新增 API 端点、无后端修改。
- **数据初始化/执行顺序**：Rev 1 已交付文件保持；Rev 2 顺序：先文档（`docs/spec/ui/ui.md` → `docs/cases/h5-weapp-differences.md`，如措辞需同步底部弹层/共享底栏可一并补充，id 断言不变）→ 修正 `platform/index.weapp.js` fallback 链（R8）→ `pages/Cart.jsx` 底栏/滚动留白（R4）→ `pages/Checkout.jsx` Batch 底栏（R5）→ `pages-weapp/Detail.jsx` 底栏/悬浮购物车（R6）→ `pages-weapp/Profile.jsx` EditProfileModal 弹层（R7）→ 扩展 `safe-area-3700.test.jsx`（R4–R8 断言 + R1 静态断言追加）→ 扩展 `scripts/verify-3700.sh`（r4–r8/all/finalize，R2 ESLint/回归清单追加）→ fix commit 后在干净 worktree 运行 `bash scripts/verify-3700.sh all` 生成 R1–R8 产物 → 生成 `docs/evidence/3700/plan.md` / `evidence.json` / `pre-ready-3700.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 运行时安全区计算：新增纯函数 `computeBottomSafeInset`，优先 `safeAreaInsets.bottom`，否则 `screenHeight - safeArea.bottom`（`windowHeight` 仅兜底），非负/有限/合理范围校验，异常/缺失返回 0；weapp platform 读取 `getWindowInfo` 优先 `getSystemInfoSync` 兜底；H5 平台对称导出 `getSafeAreaBottomInset=0`/`getViewportHeight=innerHeight`；不硬编码机型像素 | Architect（依据 Issue 期望 1/3/4 与 A15 平台层对称要求） | 已锁定：R1 `CLASSIC_NAV_INSET=48`、`DIFFERENT_DEVICE_INSET=60`、`GESTURE_NAV_ZERO=0`、`INVALID_INFO_ZERO=0`、`NO_HARDCODED_PIXEL=1`、`PLATFORM_WEAPP_INSET=48` | 无 |
| D2 下发机制：weapp 页面统一由 `PageShell` 渲染外层 View 写入 CSS 变量 `--safe-area-bottom`；`app.css`/`index.css` 定义 `.safe-area-pb` 叠加 `calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`；H5 `index.html` 增加 `viewport-fit=cover`；不改页面根 `100vh` 结构，避免破坏现有 fixed/absolute 定位基准 | Architect（依据 F4/F6 与共享页 9 处既有 `safe-area-pb` 类、H5/weapp 机制差异登记 A36） | 已锁定：R1 `SAFE_PADDING_HELPER=1`、`PAGESHELL_VAR_CLASSIC=48`、`PAGESHELL_VAR_GESTURE=0`；静态接线断言全绿；R2 `WEAPP_SAFE_AREA_CSS=1`、`H5_SAFE_AREA_CSS=1` | 无 |
| D3 自定义 TabBar 与首页：weapp `BottomNav` 底栏 `paddingBottom = 6 + getSafeAreaBottomInset()`（背景铺底、图标文字位于安全区上方，tabs/点击逻辑不变）；H5 `BottomNav` `paddingBottom = calc(8px + env(safe-area-inset-bottom, 0px))`；Home `viewportHeight`/banner 改用 `getViewportHeight()`，购物车 `bottom = 96 + safeBottom`，`measureBottomInset` 保持 `getWindowSize().height - rect.top` 自然包含增高后的 TabBar | Architect（依据 F2/F3 与 Issue 期望 2/3/5、既有 #2343 测量口径） | 已锁定：R1 `BOTTOMNAV_CLASSIC_PADDING=54`、`BOTTOMNAV_GESTURE_PADDING=6`、`BOTTOMNAV_TABS_CLICKABLE=1`、`HOME_CART_BOTTOM_CLASSIC=144`、`HOME_CART_BOTTOM_GESTURE=96`、`HOME_VIEWPORT_EXCLUDES_NAV=1` | 无 |
| D4 固定底部操作区覆盖范围：共享 9 处 `safe-area-pb` 类由 CSS 统一生效；`CreditAssessment`/`StaffInstrumentForm`/`pages/Payment.jsx` 固定底栏补类；`TechDetail`/`Invoice`/`ContentPage` 内联 padding 改用 `safeBottomPadding`；weapp `Profile`/`Checkout`/`OrderDetail`/`Payment` 内联底栏与内容留白叠加 `getSafeAreaBottomInset()`（Checkout 留白测量自动跟随）；不修改非底部固定元素的滚动/表单逻辑 | Architect（依据 F4/F5 与 Issue 期望 5「固定高度容器/底部定位同步适配」） | 已锁定：R1 静态接线断言、R2 `MOBILE_REGRESSION_EXIT=0`/双端构建/CSS 探针；Out of Scope 列明不触碰非底部区域 | 无 |
| D5 验收与验证边界：R1 用 jsdom 真实 `render(` 验证 BottomNav/PageShell/Home 经典/手势两态 + 纯函数/平台读取 + 负例 + 共享页静态接线；R2 用 ESLint + 9 个定向 vitest 回归 + fresh `build:h5`/`build:weapp` + 构建 CSS/wxml 探针；R3 文档静态；**R4–R8 用 jsdom 真实 `render(`/动态 import 覆盖 Cart、BatchCheckout、Detail、Profile 编辑弹层、platform fallback 的经典/手势/异常路径**；全量 `npm run smoke` 与后端测试不在行级命令（父/批次 gate 承担）；Android 经典三键真机复测属人工/部署侧项由 accept 阶段人工验收清单承接 | Architect（依据 Issue 验收要点与 `verification-matrix.md` / #70 验证层级） | 已锁定：R1 17 token、R2 8 token、R3 3 token、R4 5 token、R5 5 token、R6 5 token、R7 4 token、R8 3 token；Evidence Types 八行登记 | 无 |
| D6 核心文档/跨端差异：`docs/spec/ui/ui.md` §1.5/§2.9.1 新增底部安全区规范；`docs/cases/h5-weapp-differences.md` 新增 A36（机制不同、用户可见结果等价）；不改 API/features/permissions/iam symlink/README | Architect（依据 AGENTS `## Core Documents` 与强制同步要求） | 已锁定：R3 `DOC_UI_SAFE_AREA=1`、`DOC_H5_WEAPP_SAFE_AREA=1` | 无 |
| D7 计划工作量：本单跨平台 util/platform/PageShell/CSS 基础层 + 自定义 TabBar/首页 + weapp 独立页 + 共享页固定底栏 + 测试 + 证据 runner + 2 份文档，按 rubric 标 L（无 migration/API/后端改动） | Architect（依据 `docs/ops/workload-sizing.md`） | 已在 `### Workload` 写入 `Size: L` | 无 |
| D8 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG frontend`（前端域习惯标签）与 `status:accepted`/`needMore`（流程标签）登记于此；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；被 cap 丢弃模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务模块标签 | 无 |
| D9（Rev 2）Round 1 audit 缺口收口：① Cart 共享底栏 `safeBottomPadding(24)` + 滚动留白 `safeBottomPadding(96)`；② Checkout 共享 Batch 底栏 `safeBottomPadding(24)` + `useBatchBarClearance` 实测跟随；③ weapp Detail 底栏 `paddingBottom: 16 + safeBottom` + 悬浮购物车 `bottom: 96 + safeBottom`；④ Profile EditProfileModal 弹层 `paddingBottom: 24 + safeBottom`；⑤ platform fallback 链 `getWindowInfo → getSystemInfoSync → {}`；新增 R4–R8 矩阵行/合同行/产物（`docs/evidence/3700/R4..R8-*.txt`） | Architect（依据 Round 1 Audit Bug 1–5 与 Investigation Packet） | 已锁定：R4–R8 全部 token（`CART_BAR_CLASSIC_TOTAL=72` 等）与 G0 negative；旧形态/漏接线必判 FAIL | 无 |
| D10（Rev 2）覆盖边界复核：全仓 `git grep` 检查底部固定栏/底部弹层（`bottom-0` / `position` + fixed/absolute + bottom / `alignItems:'flex-end'`）后，除已列 13 个实现文件外仅剩：`components/AppDialog.jsx`（全屏居中对话框）、`pages/Home.jsx:468`/`pages-weapp/Home.jsx:111`（卡片内文字叠层）、`Cart.jsx:556`（卡片内标签叠层）、`FaceVerify.jsx`（全屏遮罩/底部次级控件）、居中模态（`Profile.jsx:44`、`MessageDetail.jsx:530`、`RepairServiceDetail.jsx:1132`）——非页面底部固定操作区，按 Out of Scope 保持不改 | Architect（依据审计 Round 1 + 实测 grep） | 已锁定：Out of Scope 记录；如审计发现漏项回 Architect 再补行 | 无 |

## Out of Scope

- 不修改任何后端 handler/service/model/数据库迁移/API 路由或响应契约；不新增 API 端点；不改 `docs/spec/api/api.md`。
- 不修改 PC 管理后台（`frontend-pc`）与后端；不改微信原生 `custom-tab-bar` 空壳协议、`app.config.ts` tabBar 配置；不改 BottomNav 的 tabs 角色构造/active/badges/navigation 语义。
- 不重构页面根 `100vh` 结构、不替换全局布局/滚动架构；不调整非底部固定操作区的弹窗/遮罩/表单/列表逻辑（`fixed inset-0` 全屏弹层、非底部居中的模态框、卡片内叠层标签不在本单改动范围；详见 Decision Lock D10）。
- 不修改既有测试断言（除新增/扩展 `safe-area-3700.test.jsx` 外，既有 9 个相关测试原样运行回归）；不运行全量 `npm run smoke` 或后端 `go test ./...` 作为行级证据（全量回归由父/批次 gate 承担）。
- 不执行真机测试/预生产部署（Android 经典导航设备/系统/微信版本待测试补充，见 Issue 正文；由 accept 阶段人工验收清单承接）。
- 不改 `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`README.md`。

### Workload

- Size: L
- Basis: 平台安全区基础层（新 util + weapp/browser platform + PageShell CSS var + 双 CSS + viewport meta）+ 自定义 TabBar（weapp/H5）+ weapp Home/Profile/Checkout/OrderDetail/Payment + 共享页 TechDetail/Invoice/ContentPage/CreditAssessment/StaffInstrumentForm/Payment 固定底栏 + **Rev 2 追加共享 Cart/Checkout(Batch)/weapp Detail/Profile 编辑弹层/platform fallback** + 1 个 page-smoke render/纯函数测试（扩展 R4–R8）+ 1 个证据 runner（8 行合同：R1–R3 + R4–R8 render/static/command）+ 2 份文档 Core Update + 8 个证据产物 + plan/evidence/pre-ready 文件；无 migration、无后端/API、无新增页面/路由
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-mobile/src/utils/safeArea.js`
- `frontend-mobile/src/platform/index.weapp.js`
- `frontend-mobile/src/platform/browser.js`
- `frontend-mobile/src/components/PageShell.jsx`
- `frontend-mobile/src/app.css`
- `frontend-mobile/src/index.css`
- `frontend-mobile/index.html`
- `frontend-mobile/src/components-weapp/BottomNav.jsx`
- `frontend-mobile/src/components/BottomNav.jsx`
- `frontend-mobile/src/pages/Cart.jsx`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Detail.jsx`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/pages/TechDetail.jsx`
- `frontend-mobile/src/pages/Invoice.jsx`
- `frontend-mobile/src/pages/ContentPage.jsx`
- `frontend-mobile/src/pages/CreditAssessment.jsx`
- `frontend-mobile/src/pages/StaffInstrumentForm.jsx`
- `frontend-mobile/src/pages/Payment.jsx`

测试与证据 runner：

- `frontend-mobile/scripts/page-smoke/safe-area-3700.test.jsx`
- `scripts/verify-3700.sh`

文档（Core Update）：

- `docs/spec/ui/ui.md`
- `docs/cases/h5-weapp-differences.md`

证据产物：

- `docs/evidence/3700/plan.md`
- `docs/evidence/3700/R1-safe-area-render.txt`
- `docs/evidence/3700/R2-regression-build.txt`
- `docs/evidence/3700/R3-docs-sync.txt`
- `docs/evidence/3700/R4-cart-bottom-bar.txt`
- `docs/evidence/3700/R5-checkout-batch-bar.txt`
- `docs/evidence/3700/R6-detail-bottom-panel.txt`
- `docs/evidence/3700/R7-profile-edit-sheet.txt`
- `docs/evidence/3700/R8-platform-fallback.txt`
- `docs/evidence/3700/evidence.json`
- `docs/evidence/3700/pre-ready-3700.json`

## Dependencies

none

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| Android 经典三键导航模式底部自定义 TabBar 与系统导航栏重叠/图标被遮挡 | 系统三键导航 + 首页/其他 tab 页 | weapp 平台层只读 windowHeight，`BottomNav` 固定 `paddingBottom:6` 无安全区；无运行时 safeArea 计算 | 既有首页/滚动测试未 mock 系统 safeArea，也未断言底栏 padding | `BottomNav`（weapp/H5）、所有 tab 页 | 纯函数 `computeBottomSafeInset` + platform `getSafeAreaBottomInset` + BottomNav 动态 padding | 旧固定 6px 在经典 inset=48 下 `BOTTOMNAV_CLASSIC_PADDING!=54`；新实现 54px 且 tab 可点 | R1 经典/手势两态断言 + 负例 |
| 首页底部悬浮购物车/列表滚动区域延伸到系统导航栏 | 首页 `100vh` + fixed 层 + 悬浮购物车 | Home 用完整 `getWindowSize().height` 计算 viewport/banner，购物车固定 bottom 96 | 既有 home-scroll-layout 只测纯函数，未测 Home 在安全区下布局 | 首页、其他使用 `getWindowSize().height`/固定 bottom 的页面 | Home 改用 `getViewportHeight()`；购物车 bottom 叠加 safeBottom；`measureBottomInset` 自然包含 TabBar 增高 | 旧布局 `bottom=96` 被负例拒绝；新实现 144px/96px 两态 | R1 Home 真实 `render(` 经典/手势断言 |
| 共享页固定底栏 `safe-area-pb` 是空类名，所有固定操作栏无底部安全区 padding | 任何带 `p-4 safe-area-pb` 的共享页（下单/订单/收货/发货/归还/乐器详情等） | 类名从未在 CSS 定义；H5 缺 `viewport-fit=cover`；weapp 无 CSS 变量来源 | 既有页面测试未断言安全区 padding/构建 CSS | 9 个共享底栏 + CreditAssessment/StaffInstrumentForm/Payment | `PageShell` 下发 `--safe-area-bottom` + `app.css`/`index.css` 定义 `.safe-area-pb` + H5 viewport-fit | 旧 CSS 无 `.safe-area-pb` 规则 → R2 `WEAPP_SAFE_AREA_CSS=0`/`H5_SAFE_AREA_CSS=0`；新构建为 1 | R1 静态接线 + R2 构建 CSS 断言 |
| weapp 独立实现页（Checkout/OrderDetail/Payment/Profile）底部固定栏/弹层覆盖系统导航栏，底部内容不可达 | weapp 独立页固定底栏 + 内容留白 | 内联 `padding:16`、固定 spacer 高度未叠加运行时 inset | 既有 Checkout/订单/支付测试在 jsdom 无安全区场景，未覆盖经典导航 | weapp Checkout 单件/批量、OrderDetail、Payment、Profile 弹层 | 这些页导入 `getSafeAreaBottomInset()`，底栏 paddingBottom/内容留白叠加 inset（Checkout 测量自动跟随） | 旧页面 paddingBottom=16 未叠加；新实现随 inset 变化 | R1 静态接线断言 + R2 定向回归/双端构建 |
| 硬编码机型像素或错误 API 值导致手势模式多出空白/经典模式仍遮挡 | 开发者按某机型写死 48px，或 safeArea 缺失/异常 | 无统一纯函数与校验 | 未对多机型/手势/非法输入做表驱动断言 | 所有消费安全区的页面/组件 | `computeBottomSafeInset` 表驱动校验 + 手势返回 0 + 异常归 0；H5 平台返回 0 走 CSS env | 固定常数在两机型测试下 `DIFFERENT_DEVICE_INSET`/`NO_HARDCODED_PIXEL` 失败；手势固定 48px 使 `GESTURE_NAV_ZERO`/padding/cart token 失败 | R1 纯函数多机型/手势/非法/优先级用例 + 负例 |
| H5 与 weapp 安全区实现分叉未登记 | 仅改 weapp/仅改 H5 | 平台能力不同但未按 A36 登记 | 文档无静态断言 | `docs/cases/h5-weapp-differences.md` | 先文档后代码补 A36 机制差异与等价结果 | 旧文档缺 A36 → R3 `DOC_H5_WEAPP_SAFE_AREA=0`；新文档为 1 | R3 文档静态断言 |

| 共享页固定底栏内容底部留白未随安全区增大导致最后内容被底栏遮挡 | 带较长内容 + 固定底栏的页面在经典三键导航下滚动到底 | 固定底栏 padding 增加安全区后底栏总高度增加，旧静态内容留白不足 | 既有测试未在安全区场景测滚动可达性 | weapp Checkout（已用 `useBottomBarClearance` 实测）/ Home（已用 `measureBottomInset` 实测）/ Profile/OrderDetail/Payment 及共享底栏页 | Checkout/Home 留白测量自动包含增高底栏；Profile/OrderDetail/Payment 内容底部留白叠加 safeBottom；共享底栏 `.safe-area-pb` 为固定底栏自身提供安全区 padding | 旧固定 `bottom`/固定 spacer 在经典 inset=48 下内容不可达；新实现 `HOME_VIEWPORT_EXCLUDES_NAV=1` 且静态接线断言覆盖内容留白叠加 | R1 Home 视口/购物车断言 + R1 静态接线断言 + R2 定向回归 |
| 页面/组件新增原生 HTML 标签导致 weapp 控件不渲染或布局回归 | 修改底部栏/样式时误用 `<div>`/`<img>`/`<button>` 或 Tailwind 禁区类 | 前端跨端规则（Taro 组件、weapp 样式禁区）易被忽略 | 仅跑构建通过无法发现原生 HTML 控件在 weapp 不渲染 | 所有新增/修改的 weapp 可达 JSX 与 CSS | 均使用 Taro `View`/`Text`/`Button` 与内联样式/CSS 变量，不新增原生 HTML 或 weapp 禁区类 | 旧原生 HTML 形态被 R2 产物探针拒绝（`WEAPP_RAW_HTML_COUNT` 非 0）；新构建为 0 | R2 fresh `build:weapp` + wxml 原生 HTML 探针 + R1 真实 `render(` 断言 |
| （Rev 2）共享购物车底栏/批量结算底栏仍被系统三键导航遮挡（Round 1 Bug 1/2） | 共享 `pages/Cart.jsx` 100vh + 底栏固定 `pb-6`；共享 `pages/Checkout.jsx` Batch 底栏固定 `pb-6`（Single 已有 safe-area-pb） | 计划 F4/F5 只列了 weapp 独立页，漏了共享页；`safe-area-pb` 类清单未覆盖 Cart/Batch，且内联底栏需 `safeBottomPadding` | 既有 cart/checkout 测试未在安全区 inset 下断言底栏 padding 与内容留白 | 共享 `pages/Cart.jsx`、`pages/Checkout.jsx`（Single+Batch）、`pages-weapp/cart`、`pages-weapp/checkout` 薄壳 | `safeBottomPadding(24)`（Cart 底栏/Batch 底栏）+ Cart ScrollView `safeBottomPadding(96)` + Batch `useBatchBarClearance` 实测跟随 | 旧 `pb-6` 使 `CART_BAR_CLASSIC_TOTAL`/`CHECKOUT_BATCH_BAR_CLASSIC_TOTAL` 非 72；新实现 72/24 两态且 spacer 172>156 | R4/R5 真实 `render(` 经典/手势 + 静态断言 + R2 ESLint/build |
| （Rev 2）weapp 乐器详情 100vh 底栏 CTA 被系统三键导航遮挡（Round 1 Bug 3） | weapp Detail 根 `100vh` flex + 底栏 `padding:16` + 固定悬浮购物车 `bottom:96` | 计划只列共享/其它 weapp 页，漏了 `pages-weapp/Detail.jsx`；无 `getSafeAreaBottomInset` 接线 | 既有 detail 测试只测识别码全文，未断言底栏 padding/cart bottom | `pages-weapp/Detail.jsx`（详情购买主路径） | 底栏 `paddingBottom: 16 + safeBottom`，悬浮购物车 `bottom: 96 + safeBottom` | 旧固定 `padding:16`/`bottom:96` 使 `DETAIL_PANEL_CLASSIC_PADDING`/`DETAIL_CART_BOTTOM_CLASSIC` 非 64/144 | R6 真实 `render(` 经典/手势 + CTA 点击 + R1 静态接线 + R2 weapp 构建/探针 |
| （Rev 2）Profile 编辑资料底部弹层漏安全区（Round 1 Bug 4） | `EditProfileModal` `alignItems:'flex-end'` 内层固定 `padding:24`（同文件待提交弹层已修复） | 计划只列待提交订单弹层，同类底部弹层未对称覆盖 | 既有 profile 测试未打开编辑弹层断言 padding | `pages-weapp/Profile.jsx` 内全部底部弹层 | `EditProfileModal` 读取 `getSafeAreaBottomInset`，内层 `paddingBottom: 24 + safeBottom` | 旧固定 24 使 `EDIT_SHEET_CLASSIC_PADDING` 非 72 / gesture 非 24 | R7 真实 `render(` 打开弹层经典/手势 + 按钮点击 |
| （Rev 2）`getWindowInfo()` throws 时未回退导致整会话 inset=0（Round 1 Bug 5） | 旧/异常基础库 `Taro.getWindowInfo` 存在但抛错 | `getWindowInfoCached()` catch 直接缓存 `{}`，未按计划 §1.1 回退 `getSystemInfoSync()` | R1 只测 getWindowInfo 缺失分支，未测 throw 分支 | `platform/index.weapp.js` 所有 inset 消费方 | 嵌套 try/catch fallback 链 `getWindowInfo → getSystemInfoSync → {}` | 旧 catch 缓存 `{}` 使 `PLATFORM_WEAPP_FALLBACK_INSET` 非 48（0）；修复后 48 | R8 动态 import + spy throw 回退测试 + 两者皆 throws 归 0 |

*Model: DeepSeek V4.1 Flash 1214*


