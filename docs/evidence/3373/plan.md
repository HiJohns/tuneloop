## Accepted Plan (Rev 1) — #3373 S1 购物车 / 我的：裁剪根层 + ScrollView 缺 overflowY（H5 内容不可达，P0）

Issue: #3373 — [Sub-task of #3370] S1 购物车 / 我的：裁剪根层 + ScrollView 缺 overflowY（H5 内容不可达，P0）
Checks-Index: v1

> **Architect 摘要（只读核对 `origin/develop` @ `63ea04f94`；本单 body 基线为 `54cdf0168`，两版代码在这 6 个锚点上逐字一致）**
>
> 1. **缺陷是「容器不可滚动」，不是内容缺失**：两页根层都是「固定视口高度 + `overflow:hidden`」，滚动容器都没有 `overflowY`。
>    H5 生产包由 Vite 打包（`frontend-mobile/vite.config.mjs:21` 把 `@tarojs/components` 别名到 `src/taro-shim.js`，
>    其中 `ScrollView = 'div'`，`src/taro-shim.js:5`），`scrollY` / `showScrollbar` 在 H5 **不生效** → 内容被裁在视口内，不可滚、不可达。
> 2. **`minHeight: 0` 不可省**：flex 列子项默认 `min-height: auto`，只加 `overflowY` 仍被内容撑高（#3369 已实证，本单沿用同一判定）。
> 3. **两端归属不同，改动风险已隔离**：
>    - `frontend-mobile/src/pages/Cart.jsx` 是 **H5/weapp 共用**（`frontend-mobile/src/pages-weapp/cart/index.tsx:2` 直接 `import Cart from '../../pages/Cart'`）→ 改动会进 weapp 产物，必须有中性证据（R3）。
>    - `frontend-mobile/src/pages/Profile.jsx` 是 **H5 专有**（`frontend-mobile/src/pages-weapp/profile/index.tsx:1` 引的是 `pages-weapp/Profile`）→ 本单**不碰** weapp 副本。
> 4. **写法有 weapp 侧同形态先例**（说明内联三件套在 weapp 端中性）：`frontend-mobile/src/pages-weapp/MyLeases.jsx:168`（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`）、`frontend-mobile/src/pages-weapp/Profile.jsx:395`（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'scroll'`）。
> 5. **修法唯一**：只在滚动容器自身补 `data-testid` + 三项内联样式。`className`（含 `pb-24` / `pb-36`）、结构、文案、字段、底栏逐字保留；不改根层、不改 weapp 副本、不引入 `dvh`/布局重构。
> 6. **无既有断言与本单冲突**：11 个需回归的 page-smoke 用例对 `overflow` / `h-screen` / `flex-1` / `pb-24` / `pb-36` / `100vh` / `cart-scroll` / `profile-scroll` 全部 **0 命中**（`grep` 见 §2），本单**不翻转任何既有断言**。
> 7. **行号勘误（以本计划为准）**：本单 body 把购物车底栏记为 `Cart.jsx:689`，实际在 **`Cart.jsx:637`**（`<View className="absolute bottom-0 left-0 right-0 … z-50 …">`，块范围 `:636-655`）；其余锚点（`Cart.jsx:433`/`:444`、`Profile.jsx:316`/`:317`/`:569`）与 body 一致。

### 0. 现状判定（逐条，`origin/develop` @ `63ea04f94`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Cart.jsx:433` | 根层 `<View style={{ backgroundColor:'#FDFBF7', height:'100vh', overflow:'hidden' }} className="container h-screen w-screen overflow-hidden flex flex-col relative antialiased">` | **成因之一**：固定视口高 + `overflow:hidden` → 页面级滚动被禁 |
| 2 | `frontend-mobile/src/pages/Cart.jsx:444` | `<ScrollView className="w-full flex-1 pb-24" scrollY showScrollbar={false}>`，`style={{ flex:'1 1 0%', minHeight:0, height:'100%' }}` | **主缺陷**：H5 下即 `div`，**缺 `overflowY`** → 不滚动 |
| 3 | `frontend-mobile/src/pages/Cart.jsx:636-655` | 底栏 `absolute bottom-0 left-0 right-0 … z-50 …`，含「合计总额 / ¥… / 去结算」 | 遮挡源；`pb-24`=96px 为既有留白 → **保留不动** |
| 4 | `frontend-mobile/src/pages/Cart.jsx:413` | 员工阻断态根层（同形 `h-screen overflow-hidden`，但**无 ScrollView**、内容居中不过高） | **负例**：本单不得顺手改（明确禁改） |
| 5 | `frontend-mobile/src/pages/Profile.jsx:316` | 根层 `className="h-screen w-screen bg-zinc-50 overflow-hidden flex flex-col relative antialiased"` | **成因之一** |
| 6 | `frontend-mobile/src/pages/Profile.jsx:317` | `<ScrollView className="w-full flex-1 min-h-0 pb-36" scrollY showScrollbar={false}>`，**无 `style`** | **主缺陷**：连 `flex`/`minHeight`/`overflowY` 全缺 |
| 7 | `frontend-mobile/src/pages/Profile.jsx:537-563` | 抽屉列表末段：「商务合作」(`:537`) → 「联系我们」(`:545`) → 「关于」(`:553`) → 版本号(`:561-563`) | 内容高度远超一屏；「关于」是滚动容器内**最后一个可交互行** |
| 8 | `frontend-mobile/src/pages/Profile.jsx:569` | `<BottomNav active="profile" …/>`（在 `</ScrollView>` 之后） | 常驻底栏 → 必须在容器**外** |
| 9 | `frontend-mobile/src/taro-shim.js:5` | `export const ScrollView = 'div'` | 平台事实 |
| 10 | `frontend-mobile/vite.config.mjs:21` | `'@tarojs/components': path.resolve(__dirname,'src/taro-shim.js')` | 平台事实：H5 生产链路走 shim |
| 11 | `frontend-mobile/src/index.css` / `src/app.css` | 无全局 `overflow` 兜底（本单不新增全局样式） | 无处补偿 |
| 12 | `frontend-mobile/src/pages-weapp/cart/index.tsx:2` | `import Cart from '../../pages/Cart'`（共享文件） | 共用 → R3 必须证明 weapp 侧中性 |
| 13 | `frontend-mobile/src/pages-weapp/profile/index.tsx:1` | `import Profile from '../Profile'`（= `pages-weapp/Profile`，非本单文件） | H5 专有 → 本单零改动 weapp 副本 |
| 14 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、`frontend-mobile/src/pages-weapp/Profile.jsx:395` | 原生 `ScrollView` 上已写 `flex:'1 1 0%'` + `minHeight:0` + `overflowY` | **先例**：内联三件套在 weapp 端中性 |
| 15 | `docs/spec/ui/ui.md:69`（§1.5「常驻功能绝对脱离」） | 只规定「底栏 `absolute bottom-0 z-50` + 外层 `h-screen overflow-hidden`」，**未规定内部滚动容器必须显式可滚动** | 规格缺口 → 本单补（Core Update） |
| 16 | `docs/spec/ui/ui.md:131`（§2.1a 表格「`min-h-0` 防止 flex-1 溢出」行） | 只给 Tailwind 口诀 `flex-1 min-h-0 overflow-y-auto`，未说明 **H5 `ScrollView` = `div`、`scrollY` 失效** | 口径不足 → §1.5 新条款补平台成因 |
| 17 | `docs/cases/h5-weapp-differences.md` | §6（`:83`）为最后一节，全文 92 行；无「内部滚动容器」条目 | 按 AGENTS 强制同步要求补 **§7**（§2 的 A 行表格**不动**，#3369 认领 A25） |

**结论**：本单 = 两个滚动容器的内联三件套 + `data-testid`，外加两处文档口径（`ui.md` §1.5 条款、`h5-weapp-differences.md` §7）+ 可证伪的渲染/回归证据；
零后端、零接口、零文案、零字段增删、零 weapp 副本改动、零既有断言翻转。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS 强制首查项）

**页面 A：购物车 `/cart`（顾客态）**

| 步骤 | 内容 |
|------|------|
| 1 谁能进 | 顾客（`role=USER`，无 `oid`/`tid`）；员工走 `Cart.jsx:413` 阻断视图（无 ScrollView，本单不动）。入口：底部导航「租赁」→ `/cart` |
| 2 看到什么 | 头部（选择/批量删除）+ 按商户分组的条目卡（勾选框、封面、SN/类别/等级、天数步进、阶梯价、网点小计）+ 底栏「合计总额 / ¥… / 去结算」 |
| 3 能做什么（修前） | 勾选/取消、点封面或标题进详情、`—`/`+` 调天数、删除、批量删除、去结算；**✗ 条目多于视口时无法下滚** → 第 3 条起的条目、以及被底栏压住的区域不可见不可点 |
| 4 哪个控件完成 | 勾选热区 `data-testid="cart-select-hit"`(`:505`)；封面 `cart-item-cover`(`:538`) / 标题 `cart-item-title`(`:572`) / 价格块 `cart-item-price`(`:597`) 点击进详情；`—`/`+` 步进(`:588`/`:590`)；删除(`:564`)；去结算 `Button`(`:642`) |
| 5 **它可见可点吗（H5）** | **修前**：滚动容器无 `overflow` → 列表不滚，视口外条目不可达（本单 P0 现象）。**修后**：容器可滚，全部条目可滚动到达并可点（R1 断言容器三件套 + 容器内最后一个交互元素是其后代 + `+` 步进点击生效）；底栏「去结算」仍在容器外（不随滚动） |

**页面 B：我的 `/profile`（顾客态）**

| 步骤 | 内容 |
|------|------|
| 1 谁能进 | 所有已登录身份；入口：底部导航「我的」→ `/profile` |
| 2 看到什么 | 身份区（头像/姓名/电话/身份徽标）+ 订单入口金则区 + 权益卡 + 抽屉列表（平台规则/会员中心/个人资料/系统通知/申请发票/商务合作/联系我们/**关于**/**版本号**）+ `BottomNav` |
| 3 能做什么（修前） | 点各菜单行跳转、点头像编辑资料；**✗ 身份区之后的下半部分（商务合作 / 联系我们 / 关于 / 版本号）不可达** |
| 4 哪个控件完成 | 抽屉行 `View onClick`（`:475` 平台规则 … `:553` 关于）；`BottomNav`(`:569`) 在容器外 |
| 5 **它可见可点吗（H5）** | **修前**：`ScrollView` 无 `style`（连 `flex`/`minHeight`/`overflowY` 全缺）→ 不滚，下半部分不可达。**修后**：可滚到「关于」与「版本号」，点击「关于」跳 `/about`；`BottomNav` 仍在容器外（R2 断言） |

> 判据取「控件可见可点」（AGENTS 前端流程可达性审计），不看「构建通过」或「文案在产物里」。H5 与 weapp 结果须等价（差异登记见本计划 B6 的 §7）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/Cart.jsx:433`（根）/`:444`（滚动容器）/`:637`（底栏）/`:413`（员工阻断负例）；`frontend-mobile/src/pages/Profile.jsx:316`（根）/`:317`（滚动容器）/`:553`（关于）/`:561`（版本号）/`:569`（BottomNav）；
  2. 平台事实：`frontend-mobile/src/taro-shim.js:5`、`frontend-mobile/vite.config.mjs:21`、`frontend-mobile/src/index.css` + `src/app.css`（无全局 `overflow`）；
  3. 两端归属：`frontend-mobile/src/pages-weapp/cart/index.tsx:1-6`（共享 `pages/Cart`）、`frontend-mobile/src/pages-weapp/profile/index.tsx:1`（独立 `pages-weapp/Profile`）；
  4. weapp 先例：`frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、`frontend-mobile/src/pages-weapp/Profile.jsx:395`；
  5. 规格：`docs/spec/ui/ui.md:69`（§1.5）、`:131`（§2.1a）、`docs/cases/h5-weapp-differences.md:83-92`（§6 与文件末尾）；
  6. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`include` 仅 `scripts/page-smoke/**/*.test.jsx`；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`）、`scripts/page-smoke/setup.js`（**已 mock `console.log`，token 必须走 `process.stdout.write`**）、`scripts/page-smoke/mock-platform.js`（`customerToken()` / `installFetchMock()`）、`scripts/page-smoke/fixtures.js:159`（`cartItem`）、模板用例 `cart-empty-state-3073.test.jsx`（token + 可证伪写法）、`profile-identity-badge-2502.test.jsx`（H5 `Profile` 渲染与自备 fetch stub 写法）；
  7. 应用版本来源：`frontend-mobile/src/platform/init.js:70`（`getAppConfig()` 读 `app_config` 缓存）→ 测试用 `localStorage.app_config={version:'1.0.test3373'}` 让「版本号」显式渲染。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**
  1. `grep -c 'w-full flex-1 pb-24' frontend-mobile/src/pages/Cart.jsx` = 1；`grep -c 'w-full flex-1 min-h-0 pb-36' frontend-mobile/src/pages/Profile.jsx` = 1；
  2. `grep -c 'cart-scroll\|profile-scroll' frontend-mobile/src/pages/Cart.jsx frontend-mobile/src/pages/Profile.jsx` 两文件各 = 0；
  3. `grep -c 'overflowY' frontend-mobile/src/pages/Cart.jsx frontend-mobile/src/pages/Profile.jsx` 两文件各 = 0；
  4. `grep -c "export const ScrollView = 'div'" frontend-mobile/src/taro-shim.js` = 1；
  5. `grep -c "'@tarojs/components'" frontend-mobile/vite.config.mjs` = 1；
  6. `grep -c '内部滚动容器显式可滚动契约' docs/spec/ui/ui.md` = 0；`grep -c '^## 7\. 内部滚动容器' docs/cases/h5-weapp-differences.md` = 0；
  7. `test ! -f frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx` 且 `test ! -f scripts/verify-3373.sh`；
  8. R3 的 11 个既有用例在 **claim base（未改产品代码）** 上全绿：
     `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-checkbox-2616.test.jsx scripts/page-smoke/cart-didshow-rented-3109.test.jsx scripts/page-smoke/cart-empty-state-3073.test.jsx scripts/page-smoke/cart-header-2616.test.jsx scripts/page-smoke/cart-item-nav-2963.test.jsx scripts/page-smoke/cart-rented-out-label-2735.test.jsx scripts/page-smoke/cart-reshow-h5-3109.test.jsx scripts/page-smoke/checkout-selection-3108.test.jsx scripts/page-smoke/staff-cart-2962.test.jsx scripts/page-smoke/invite-merge-badge-3087.test.jsx scripts/page-smoke/profile-identity-badge-2502.test.jsx` → 退出 0。若基线已红 → `PRECONDITION_FAIL`（不得把既有失败算进本单）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 只补 `overflowY` 不补 `minHeight: 0` → 仍不可滚 → `R1_NO_MIN_HEIGHT_RED` / `R2_NO_MIN_HEIGHT_RED` 必须判红；
  2. 把 `overflowY` 写到根层（`Cart.jsx:433` / `Profile.jsx:316`）→ 根层 `h-screen` 不滚 → `R1_OVERFLOW_AUTO` / `R2_OVERFLOW_AUTO` 判 0（且 `R1_NOT_ON_ROOT` 判 0）；
  3. 把底栏搬进滚动容器 → `R1_BAR_OUTSIDE_SCROLL` / `R2_BOTTOMNAV_OUTSIDE` 判 0；
  4. 改 `pb-24` / `pb-36` → `R1_PADDING_KEPT` / `R2_PADDING_KEPT` 判 0；
  5. 触碰 `frontend-mobile/src/pages-weapp/**` → `R3_WEAPP_COPY_UNTOUCHED` 判 0；
  6. 删改 `scrollY` / `showScrollbar` → `R4_SCROLLY_KEPT` / `R4_SHOWSCROLLBAR_KEPT` 判 0；
  7. 改 §2 的 A 行表格（A25 由 #3369 认领）→ `R4_A25_UNTOUCHED` 判 0。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：不能直接证明「滚动条出现」的像素事实。R1/R2 断言的是**可滚动所需的显式契约**（容器三件套、最后一个交互元素是该容器后代、底栏在外）与**交互行为**（`fireEvent.click` 步进生效 / 点「关于」跳转），并用两条等价容器负例证明守卫**可证伪**；像素观感由验收阶段人力清单承接（D8）。
  2. **`flex` 简写在 jsdom 会被展开**：已实测 `el.style.flex='1 1 0%'` → `el.style.flexBasis==='0%'`、`el.style.minHeight` 数值为 `0`（React 数值样式注入等价 `0px`）→ 断言用 `flexBasis==='0%'` 或 `flex` 简写归一后等于 `1 1 0%`，`minHeight` 用 `parseFloat()===0`，不钉字面 `'0px'`。
  3. `setup.js` 在 `beforeAll` 里 `vi.spyOn(console,'log')` → **禁止**用 `console.log` 发 token，必须 `process.stdout.write`。
  4. weapp 副本在 jsdom 里也是 shim（`Input → input`），且 weapp 源码读 `e.detail.value` → **禁止**对 weapp 元素灌值；R3 只断言「外壳可渲染 + 共享组件仍被引用 + 文件未改」。
  5. `frontend-mobile` 依赖 Node 22（Taro）；本单**不跑** `build:weapp`（weapp 副本零改动，无需重建产物；全量构建由父/批次 gate 承担）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | H5 购物车列表可滚动 | 容器缺 `overflowY` → 不滚 | **钉死**：`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'` | §0 第 1/2/9/10 条 |
| F2 | H5 我的内容区可滚动 | 容器**无 `style`** → 不滚 | **钉死**：同上三件套 | §0 第 5/6 条 |
| F3 | 底栏 / `BottomNav` 固定不滚 | `absolute bottom-0` / `</ScrollView>` 之后 | **保持**（且必须在容器**外**） | §0 第 4/8 条 |
| F4 | 内容区底部留白 | `pb-24` / `pb-36`（Tailwind class） | **逐字保持** | 既有布局契约 |
| F5 | 条目/菜单文案、字段、顺序 | Cart 分组卡 + Profile 抽屉 8 行 | **逐字保持** | Issue 只报可达性 |
| F6 | 员工阻断态 `Cart.jsx:413` | 同形根层、无 ScrollView | **不动** | §0 第 5 条（负例） |
| F7 | weapp 副本 `pages-weapp/Profile.jsx` | 原生 `ScrollView` 三件套（`:395`） | **零改动** | §0 第 13/14 条 |
| F8 | weapp 侧 Cart（共享 `pages/Cart`） | 原生 `ScrollView` 自带滚动 | **结构不变**（只多 `data-testid` 与中性内联样式） | §0 第 12/14 条 |

- **被翻转的既有断言：无。**
  `grep -n 'overflow\|h-screen\|pb-2\|pb-3\|flex-1\|100vh' frontend-mobile/scripts/page-smoke/{cart-checkbox-2616,cart-didshow-rented-3109,cart-empty-state-3073,cart-header-2616,cart-item-nav-2963,cart-rented-out-label-2735,cart-reshow-h5-3109,checkout-selection-3108,staff-cart-2962,invite-merge-badge-3087,profile-identity-badge-2502}.test.jsx` → **0 命中**；`grep 'cart-scroll\|profile-scroll'` 同 11 文件 → **0 命中**。故本单不触碰、也不需翻转这 11 个文件。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/Cart.jsx:444`（滚动容器）** —— 保留既有 `flex/minHeight/height`，只补 `overflowY` + `WebkitOverflowScrolling` + `data-testid`：

```jsx
<ScrollView data-testid="cart-scroll" className="w-full flex-1 pb-24" scrollY showScrollbar={false}
  style={{ flex: '1 1 0%', minHeight: 0, height: '100%', overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

`className`（含 `pb-24`）、`scrollY`、`showScrollbar` 逐字保留。
验证：R1（`R1_SCROLL_PRESENT` / `R1_OVERFLOW_AUTO` / `R1_FLEX_BASIS_0` / `R1_MIN_HEIGHT_0` / `R1_PADDING_KEPT` / `R1_ROOT_BOUNDED` / `R1_LAST_ITEM_IN_SCROLL` / `R1_LAST_ITEM_CLICKABLE` / `R1_BAR_OUTSIDE_SCROLL` / `R1_NOT_ON_ROOT` + 2 条负例）。

**B2 `frontend-mobile/src/pages/Profile.jsx:317`（滚动容器）** —— 仅有 `className`，补整套（等效 Tailwind `flex-1 min-h-0 overflow-y-auto`）：

```jsx
<ScrollView data-testid="profile-scroll" className="w-full flex-1 min-h-0 pb-36" scrollY showScrollbar={false}
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

验证：R2（`R2_SCROLL_PRESENT` / `R2_OVERFLOW_AUTO` / `R2_FLEX_BASIS_0` / `R2_MIN_HEIGHT_0` / `R2_PADDING_KEPT` / `R2_ABOUT_IN_SCROLL` / `R2_VERSION_IN_SCROLL` / `R2_ABOUT_CLICKABLE` / `R2_BOTTOMNAV_OUTSIDE` + 2 条负例）。

**B3 无其他产品代码改动**：两页根层（`Cart.jsx:433` / `Profile.jsx:316`）、底栏（`Cart.jsx:637` / `Profile.jsx:569`）、员工阻断态（`Cart.jsx:413`）、抽屉列表、weapp 副本**一律不动**。
验证：R1/R2 结构断言与负例、R3（`R3_WEAPP_COPY_UNTOUCHED`）、R4（`R4_SCROLLY_KEPT` / `R4_SHOWSCROLLBAR_KEPT` / `R4_WEAPP_PROFILE_SCROLL_KEPT`）。

**B4 `frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx`（新增）** —— jsdom 真实 `render(` + `fireEvent` + `screen` + DOM：

- 守卫（测试内唯一判定）`isScrollableContainer(el)`：`(st.flexBasis==='0%' || st.flex 归一等值 '1 1 0%')` **且** `parseFloat(st.minHeight)===0` **且** `(st.overflowY||getComputedStyle(el).overflowY)==='auto'`；返回布尔，token 由布尔转 1/0。
- 交互元素并集选择器（Cart 的行内控件是 Taro `Text`/`View`+`onClick`，无 ARIA 角色，故必须含 testid 钩子）：
  `'button,input,textarea,select,a,[role="button"],[data-testid="cart-select-hit"],[data-testid="cart-item-cover"],[data-testid="cart-item-title"],[data-testid="cart-item-price"]'`。
- R1 用例（顾客 token；`cart_user-1` 播种 3 件不同 `instrument_id` 的条目，沿用 `fixtures.cartItem` 的字段形状）：
  `MemoryRouter initialEntries=['/cart']` 渲染 `../../src/pages/Cart`；`await screen.findByText('合计总额')` →
  `[data-testid="cart-scroll"]` 存在/三件套/`className` 含 `pb-24`/父层含 `h-screen`+`overflow-hidden` →
  并集选择器的**最后一个**元素 `closest('[data-testid="cart-scroll"]')` 非 null →
  `fireEvent.click` 容器内最后一个 `+` 步进后出现 `31天`（可点）→
  `合计总额` 与 `去结算` 的 `closest('[data-testid="cart-scroll"]')` 为 null（底栏在容器外）→
  根层内联 `overflow==='hidden'` 且无 `overflowY==='auto'`（`R1_NOT_ON_ROOT`）→
  两条合成等价容器负例（缺 `overflowY` / 缺 `minHeight`）守卫判否。
- R2 用例（顾客 token；`installFetch` 自备 stub：`/users/me`→`fixtures.user`、`/site-members/me`→`{roles:[],sites:[]}`、`/user/invitations/pending`、`/user/pending-orders`、`/notifications/unread-count`、`/user/orders/counts`、`/repair-services`；`localStorage.app_config={version:'1.0.test3373'}`）：
  渲染 `../../src/pages/Profile`；`await screen.findByText('关于')` →
  `[data-testid="profile-scroll"]` 存在/三件套/`className` 含 `pb-36` →
  「关于」行与「`v1.0.test3373`」均是该容器后代 →
  `fireEvent.click(关于)` 后路由探针显示 `/about`（可点）→
  `BottomNav` 的 `closest('[data-testid="profile-scroll"]')` 为 null →
  两条合成等价容器负例判否。
- R3-weapp 用例（中性证据）：渲染 `pages-weapp/cart/index.tsx` 薄壳（内含 `useIdentityGuard` + `PageShell` + 共享 `Cart`），断言出现「合计总额」→ `R3_WEAPP_SHELL_RENDERED=1`（证明共享改动没让 weapp 路径崩）。
- 输出：`process.stdout.write('#3373 NAME=<int>\n')`（**不用 `console.log`**）。

**B5 `docs/spec/ui/ui.md`（§1.5，Core Update）** —— 在 `:69` 的「常驻功能绝对脱离」之后新增一条用户可见契约：

> **内部滚动容器显式可滚动契约（#3370，用户可见契约；族清单单一来源见 #3370）**：凡在「固定视口高度 + `overflow:hidden`」根层（`h-screen` / `height:100vh`）内承载滚动内容的容器，必须在**容器自身**显式写明 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`，三项缺一即不可滚。H5 生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，`ScrollView` 即普通 `div`（`vite.config.mjs` 的 alias 生效），`scrollY` / `showScrollbar` 不生效；`minHeight: 0` 不可省（flex 列子项默认 `min-height: auto` 会被内容撑高）。weapp 侧用原生 `<ScrollView scrollY>` 自带滚动，**两端用户可见结果须等价**（内容区滚动、页首/底栏不动；差异登记见 `docs/cases/h5-weapp-differences.md` §7）。

验证：R4（`R4_UI_DOC_CONTRACT` / `R4_UI_DOC_REASON` / `R4_UI_DOC_FAMILY`）。

**B6 `docs/cases/h5-weapp-differences.md`（新增 §7，放在 §6 之后、文件末尾）**：

> ## 7. 内部滚动容器（#3370）
>
> | 维度 | H5 | weapp | 判定 |
> |---|---|---|---|
> | 滚动原语 | `@tarojs/components` → `src/taro-shim.js`，`ScrollView` = 普通 `div`（`vite.config.mjs` 的 alias 生效于生产构建） | 原生 `<ScrollView scrollY>` 自带滚动 | 机制差异（可接受） |
> | 必要写法 | 容器自身显式 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`，缺一不可滚 | 仅需 `scrollY`；同一内联样式在 weapp 端中性 | 机制差异（可接受） |
> | 用户可见结果 | 内容区可滚动，页首与常驻底栏不动 | 同左 | **必须等价** |
>
> - 族清单与逐页分诊的单一来源：父单 #3370；首个落地页 `/checkout` 见 #3369；购物车 `/cart` 与我的 `/profile` 见 #3373。
> - **不**改动 §2 的 A 行表格（A25 由 #3369 认领）。

验证：R4（`R4_H5WEAPP_S7_ROW` / `R4_H5WEAPP_S7_LAST` / `R4_A25_UNTOUCHED`）。

**B7 `scripts/verify-3373.sh`（新增）**：`source scripts/verify-lib.sh`；单入口 `all`（并保留 `r1|r2|r3|r4` 供逐个调试）：
  1. 一次 vitest 跑新增用例（采 R1/R2/R3-weapp token）；
  2. 定向 ESLint（2 个改动文件）+ 11 个既有用例回归（一次 vitest）+ `git diff --name-only` 三条断言 → R3 token；
  3. 静态文档/结构断言（grep + `git diff`）→ R4 token；
  4. **四份 artifact 全部写盘后**才调 `verify_lib_finish 3373` 做合同对账，并把同一行 `RESULT:` 追加到四份 artifact 末尾（避免「先跑的行因兄弟产物未落盘而恒判红」）。
  每份 artifact 首行 `verify_lib_provenance 3373`；重命令（vitest/eslint）经 `scripts/heavy-run.sh`（host 锁只包单条命令）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 购物车滚动容器契约 + 容器内最后交互元素可点 + 底栏在外 + 两条自证伪负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx` | `bash scripts/verify-3373.sh all` | 顾客 token；`cart_user-1` = 3 件（`fixtures.cartItem` 形状，`instrument_id` 互异） | H5（jsdom；`@tarojs/components` → `taro-shim`，与生产 Vite 同一 alias） | `R1_SCROLL_PRESENT=1`、`R1_OVERFLOW_AUTO=1`、`R1_FLEX_BASIS_0=1`、`R1_MIN_HEIGHT_0=1`、`R1_PADDING_KEPT=1`、`R1_ROOT_BOUNDED=1`、`R1_LAST_ITEM_IN_SCROLL=1`、`R1_LAST_ITEM_CLICKABLE=1`、`R1_BAR_OUTSIDE_SCROLL=1`、`R1_NOT_ON_ROOT=1`、`R1_NO_OVERFLOW_RED=1`、`R1_NO_MIN_HEIGHT_RED=1` | `bash scripts/verify-3373.sh all` → `docs/evidence/3373/R1-cart-h5-scroll.txt` |
| R2 H5「我的」滚动容器契约 + 「关于」/版本号在容器内且可点 + `BottomNav` 在外 + 两条自证伪负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx` | `bash scripts/verify-3373.sh all` | 顾客 token；`app_config={version:'1.0.test3373'}`；`/users/me` 等 6 个 stub | H5（jsdom，同上 alias） | `R2_SCROLL_PRESENT=1`、`R2_OVERFLOW_AUTO=1`、`R2_FLEX_BASIS_0=1`、`R2_MIN_HEIGHT_0=1`、`R2_PADDING_KEPT=1`、`R2_ABOUT_IN_SCROLL=1`、`R2_VERSION_IN_SCROLL=1`、`R2_ABOUT_CLICKABLE=1`、`R2_BOTTOMNAV_OUTSIDE=1`、`R2_NO_OVERFLOW_RED=1`、`R2_NO_MIN_HEIGHT_RED=1` | `bash scripts/verify-3373.sh all` → `docs/evidence/3373/R2-profile-h5-scroll.txt` |
| R3 变更文件 ESLint（`no-undef` 0）+ 11 个既有用例回归全绿且文件未被改动 + weapp 中性（共享 `Cart` 薄壳渲染成功、`pages-weapp/**` 零改动）（jsdom `render(`） | `frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx`、`frontend-mobile/scripts/page-smoke/` 下 11 个既有用例（本单不修改）、`frontend-mobile/src/pages-weapp/cart/index.tsx`（零改动，断言对象） | `bash scripts/verify-3373.sh all` | 修后 HEAD；同一 vitest 配置；eslint 只跑 2 个改动文件 | H5（jsdom 渲染）+ weapp 薄壳（jsdom）+ 静态 lint | `R3_ESLINT_EXIT=0`、`R3_ESLINT_NOUNDEF=0`、`R3_REGRESSION_FILES=11`、`R3_REGRESSION_EXIT=0`、`R3_REGRESSION_UNCHANGED=1`、`R3_WEAPP_COPY_UNTOUCHED=1`、`R3_WEAPP_SHELL_EXIT=0`、`R3_WEAPP_SHELL_RENDERED=1` | `bash scripts/verify-3373.sh all` → `docs/evidence/3373/R3-lint-regression.txt` |
| R4 规格口径：`ui.md` §1.5 新条款 + `h5-weapp-differences.md` §7 差异登记（含平台成因、族单一来源）+ 结构未回退（`scrollY`/`showScrollbar`/weapp 侧三件套/A 行表格）（`evidence_type: static`） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx` | `bash scripts/verify-3373.sh all` | 修后文档与源码（静态断言，非 UI 行） | 文档 + 静态结构 | `R4_UI_DOC_CONTRACT=1`、`R4_UI_DOC_REASON=1`、`R4_UI_DOC_FAMILY=1`、`R4_H5WEAPP_S7_ROW=1`、`R4_H5WEAPP_S7_LAST=1`、`R4_A25_UNTOUCHED=1`、`R4_SCROLLY_KEPT=1`、`R4_SHOWSCROLLBAR_KEPT=1`、`R4_WEAPP_PROFILE_SCROLL_KEPT=1` | `bash scripts/verify-3373.sh all` → `docs/evidence/3373/R4-docs.txt` |

### 5. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`（`role=USER`，无 `oid`/`tid`）；`cart_user-1 = {items:[3 件]}`（`setup.js` 的 `fixtures.cartItem` 形状，`instrument_id` 互异）；路由 `/cart`（`MemoryRouter`） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-profile-scroll-3373.test.jsx`（包装于 `scripts/verify-3373.sh all`） | `docs/evidence/3373/R1-cart-h5-scroll.txt` | 出现「合计总额」；`[data-testid="cart-scroll"]` 存在且 `flex-basis=0%` / `min-height=0` / `overflow-y=auto`，`className` 含 `pb-24`，父层含 `h-screen`+`overflow-hidden`；并集选择器最后一个元素是该容器后代；点最后一个 `+` 后出现「31天」；`合计总额` 与 `去结算` 不在该容器内；根层内联 `overflow:hidden` 且无 `overflowY:auto`；两条合成等价容器（缺 `overflowY` / 缺 `minHeight`）被判不可滚 | 回退为无 `overflowY` 的容器 → `R1_OVERFLOW_AUTO` 与 `R1_NO_OVERFLOW_RED` 失配；去掉 `minHeight: 0` → `R1_MIN_HEIGHT_0` 与 `R1_NO_MIN_HEIGHT_RED` 失配；样式挪到根层 → `R1_OVERFLOW_AUTO` 与 `R1_NOT_ON_ROOT` 失配；把底栏搬进容器 → `R1_BAR_OUTSIDE_SCROLL` 失配 |
| R2 | 顾客 token；`localStorage.app_config={version:'1.0.test3373'}`；`/users/me`→`fixtures.user`、`/site-members/me`→`{roles:[],sites:[]}`、`/user/invitations/pending` / `/user/pending-orders` / `/notifications/unread-count` / `/user/orders/counts` / `/repair-services` 全 stub；路由 `/profile`（`MemoryRouter`，另挂 `/about` 探针） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-profile-scroll-3373.test.jsx`（包装于 `scripts/verify-3373.sh all`） | `docs/evidence/3373/R2-profile-h5-scroll.txt` | 出现「关于」；`[data-testid="profile-scroll"]` 存在且三件套成立，`className` 含 `pb-36`；「关于」行与「v1.0.test3373」均在该容器内；点「关于」后探针路径为 `/about`；`BottomNav` 不在该容器内；两条合成等价容器负例被判不可滚 | 回退为无 `style` 的容器 → `R2_OVERFLOW_AUTO` / `R2_FLEX_BASIS_0` / `R2_MIN_HEIGHT_0` 失配；只加 `overflowY` → `R2_MIN_HEIGHT_0` 与 `R2_NO_MIN_HEIGHT_RED` 失配；把 `BottomNav` 搬进容器 → `R2_BOTTOMNAV_OUTSIDE` 失配；改 `pb-36` → `R2_PADDING_KEPT` 失配 |
| R3 | fix commit 的变更文件 + 11 个既有 page-smoke 用例（未改动）+ weapp 薄壳 `pages-weapp/cart/index.tsx` | `cd frontend-mobile && npx eslint src/pages/Cart.jsx src/pages/Profile.jsx` + `npx vitest run --config vitest.config.js <11 个既有用例>` + `git diff --name-only`（包装于 `scripts/verify-3373.sh all`） | `docs/evidence/3373/R3-lint-regression.txt` | eslint `no-undef` = 0 且退出 0；11 个既有用例退出 0；fix range 不含这 11 个文件；fix range 不含 `frontend-mobile/src/pages-weapp/`；weapp 薄壳渲染出现「合计总额」 | 为「适配本单」改既有用例 → `R3_REGRESSION_UNCHANGED` 失配；新增未定义变量 → `R3_ESLINT_NOUNDEF` 失配；顺手改 weapp 副本 → `R3_WEAPP_COPY_UNTOUCHED` 失配；weapp 薄壳渲染崩 → `R3_WEAPP_SHELL_EXIT` 失配 |
| R4 | 修后 `docs/spec/ui/ui.md` §1.5 + `docs/cases/h5-weapp-differences.md` §7 + 两个 H5 页源码 + `frontend-mobile/src/pages-weapp/Profile.jsx` | `bash scripts/verify-3373.sh all` | `docs/evidence/3373/R4-docs.txt` | `ui.md` 含「内部滚动容器显式可滚动契约」且同段含 `taro-shim` / `div` / `scrollY` / `#3370`；`h5-weapp-differences.md` 含 `## 7. 内部滚动容器` 且为**文件最后一节**；`git diff` 中无 `A25` 行增删；两个 H5 页仍保留 `scrollY` + `showScrollbar={false}`；`pages-weapp/Profile.jsx` 仍保留 `flex:'1 1 0%'` + `minHeight:0` + `overflowY` 三件套 | 条款缺平台成因 → `R4_UI_DOC_REASON` 失配；未指向 #3370 → `R4_UI_DOC_FAMILY` 失配；§7 插在 §6 之前/不唯一 → `R4_H5WEAPP_S7_LAST` 失配；改 A 行表格 → `R4_A25_UNTOUCHED` 失配；删 `scrollY`/`showScrollbar` → `R4_SCROLLY_KEPT` / `R4_SHOWSCROLLBAR_KEPT` 失配 |

### 6. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3373`）；`dirty=true` 视为证据无效（必须在 fix commit 之后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3373` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：购物车滚动契约只由 R1 承担；「我的」滚动契约只由 R2 承担；lint + 回归 + weapp 中性只由 R3 承担；规格/差异/结构不回退只由 R4 承担。禁止用「构建通过」「源码 grep 到 `overflowY`」替代 R1/R2。
- **用户面语义**：R1/R2 断言的对象是用户可见文案（`合计总额` / `去结算` / `关于` / `v…`）与交互行为（步进生效 / 跳转），不是 `className` 拼写本身（样式只作为**可滚动所需契约**的结构证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由父/批次 gate 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上跑一次新增用例并保存失败日志到 `tmp/red-green-3373.log`（本地复核物，不入证据），确认 `R1_OVERFLOW_AUTO` / `R2_OVERFLOW_AUTO` 等 token 缺席；再落地 B1/B2 后重跑取得全绿。R1/R2 自带的合成负例作为常驻可证伪守卫。

### 7. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3373.sh all` | `docs/evidence/3373/R1-cart-h5-scroll.txt` | exit 0；首行 provenance；含 `R1_SCROLL_PRESENT=1`、`R1_OVERFLOW_AUTO=1`、`R1_FLEX_BASIS_0=1`、`R1_MIN_HEIGHT_0=1`、`R1_PADDING_KEPT=1`、`R1_ROOT_BOUNDED=1`、`R1_LAST_ITEM_IN_SCROLL=1`、`R1_LAST_ITEM_CLICKABLE=1`、`R1_BAR_OUTSIDE_SCROLL=1`、`R1_NOT_ON_ROOT=1`、`R1_NO_OVERFLOW_RED=1`、`R1_NO_MIN_HEIGHT_RED=1`；末行 `RESULT: PASS` | 12 个 token 全为 1 | 容器缺 `overflowY` → `R1_OVERFLOW_AUTO` 变 0；缺 `minHeight: 0` → `R1_MIN_HEIGHT_0` 变 0；样式写到根层 → `R1_OVERFLOW_AUTO` 与 `R1_NOT_ON_ROOT` 变 0；底栏卷进容器 → `R1_BAR_OUTSIDE_SCROLL` 变 0；改 `pb-24` → `R1_PADDING_KEPT` 变 0；步进失效 → `R1_LAST_ITEM_CLICKABLE` 变 0；守卫恒真（对缺 `overflow`/缺 `minHeight` 的等价容器仍判可滚）→ `R1_NO_OVERFLOW_RED` / `R1_NO_MIN_HEIGHT_RED` 变 0 | dev |
| R2 | `bash scripts/verify-3373.sh all` | `docs/evidence/3373/R2-profile-h5-scroll.txt` | exit 0；首行 provenance；含 `R2_SCROLL_PRESENT=1`、`R2_OVERFLOW_AUTO=1`、`R2_FLEX_BASIS_0=1`、`R2_MIN_HEIGHT_0=1`、`R2_PADDING_KEPT=1`、`R2_ABOUT_IN_SCROLL=1`、`R2_VERSION_IN_SCROLL=1`、`R2_ABOUT_CLICKABLE=1`、`R2_BOTTOMNAV_OUTSIDE=1`、`R2_NO_OVERFLOW_RED=1`、`R2_NO_MIN_HEIGHT_RED=1`；末行 `RESULT: PASS` | 11 个 token 全为 1 | 容器仍无 `style` → `R2_OVERFLOW_AUTO` / `R2_FLEX_BASIS_0` / `R2_MIN_HEIGHT_0` 变 0；只加 `overflowY` → `R2_MIN_HEIGHT_0` 与 `R2_NO_MIN_HEIGHT_RED` 变 0；`BottomNav` 卷进容器 → `R2_BOTTOMNAV_OUTSIDE` 变 0；改 `pb-36` → `R2_PADDING_KEPT` 变 0；「关于」不进容器 → `R2_ABOUT_IN_SCROLL` 变 0；版本号未渲染 → `R2_VERSION_IN_SCROLL` 变 0 | dev |
| R3 | `bash scripts/verify-3373.sh all` | `docs/evidence/3373/R3-lint-regression.txt` | exit 0；首行 provenance；含 `R3_ESLINT_EXIT=0`、`R3_ESLINT_NOUNDEF=0`、`R3_REGRESSION_FILES=11`、`R3_REGRESSION_EXIT=0`、`R3_REGRESSION_UNCHANGED=1`、`R3_WEAPP_COPY_UNTOUCHED=1`、`R3_WEAPP_SHELL_EXIT=0`、`R3_WEAPP_SHELL_RENDERED=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | eslint 报 `no-undef` → `R3_ESLINT_NOUNDEF` 大于 0；任一既有用例失败 → `R3_REGRESSION_EXIT` 非 0；为「适配本单」改既有用例 → `R3_REGRESSION_UNCHANGED` 变 0；删用例文件 → `R3_REGRESSION_FILES` 小于 11；顺手改 `pages-weapp/**` → `R3_WEAPP_COPY_UNTOUCHED` 变 0；weapp 薄壳渲染崩 → `R3_WEAPP_SHELL_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3373.sh all` | `docs/evidence/3373/R4-docs.txt` | exit 0；首行 provenance；含 `R4_UI_DOC_CONTRACT=1`、`R4_UI_DOC_REASON=1`、`R4_UI_DOC_FAMILY=1`、`R4_H5WEAPP_S7_ROW=1`、`R4_H5WEAPP_S7_LAST=1`、`R4_A25_UNTOUCHED=1`、`R4_SCROLLY_KEPT=1`、`R4_SHOWSCROLLBAR_KEPT=1`、`R4_WEAPP_PROFILE_SCROLL_KEPT=1`；末行 `RESULT: PASS` | 9 个 token 全为 1 | `ui.md` 未加条款 → `R4_UI_DOC_CONTRACT` 变 0；条款未写平台成因（`taro-shim` / `div` / `scrollY`）→ `R4_UI_DOC_REASON` 变 0；未指向 #3370 → `R4_UI_DOC_FAMILY` 变 0；§7 缺失或非最后一节 → `R4_H5WEAPP_S7_ROW` / `R4_H5WEAPP_S7_LAST` 变 0；改了 A 行表格 → `R4_A25_UNTOUCHED` 变 0；删 `scrollY`/`showScrollbar`/weapp 三件套 → 对应 token 变 0 | dev |

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（三件套契约 / 最后交互元素可点 / 底栏在外 / 两条等价容器负例） |
| R2 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（「关于」/版本号在容器内且可点 / `BottomNav` 在外 / 两条负例） |
| R3 | render | eslint（静态）+ 11 个既有 jsdom 渲染用例回归 + weapp 薄壳 jsdom 渲染 + `git diff` 静态扫描 |
| R4 | static | 文档与源码结构静态断言（非 UI 行；由 Decision Lock D7 的 UI static exemption 承接） |

### 9. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3373/R1-cart-h5-scroll.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3373/R2-profile-h5-scroll.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3373/R3-lint-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3373/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3373/pre-ready-3373.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3373/evidence.json`：`schema_version=1`、`issue=3373`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `frontend-ui-interaction-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 10. Core Update

> **[Core Update Required]** —— `docs/spec/ui/ui.md` 属 `AGENTS.md`「核心文档」；`docs/cases/h5-weapp-differences.md` 属 AGENTS 强制同步清单。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | §1.5（`:69`）只规定「底栏绝对脱离 + 外层 `h-screen overflow-hidden`」 | 其后新增「内部滚动容器显式可滚动契约（#3370）」：`flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'` 缺一不可滚；写明 H5 `ScrollView` = `div` / `scrollY` 失效 / `minHeight:0` 不可省；族清单单一来源指向 #3370 | 规格缺口：既有条文只约束「底盘不动」，未约束「内容可滚」，导致同族页面反复踩坑（#1424/#1895/#2042/#3369/#3373） |
| `docs/cases/h5-weapp-differences.md` | §6 为最后一节（文件 92 行），无「内部滚动容器」条目 | 在 §6 之后、文件末尾新增 **§7 内部滚动容器（#3370）**：滚动原语 / 必要写法 / 用户可见结果三行表 + 族单一来源 + 明确「不改 §2 的 A 行表格」 | AGENTS「强制同步要求（H5 ↔ weapp）」：机制差异必须登记，且两端用户可见结果等价 |

### 11. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定**：H5 两页的可滚动性由滚动容器上的三项显式契约表达（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`），三者缺一判红；不依赖全局 CSS、不改 `taro-shim` | Architect（单一判定；平台事实见 §0 第 9/10/11 条） |
| D2 | **不改页面结构**：两页根层 `h-screen overflow-hidden`、底栏 / `BottomNav`、`pb-24` / `pb-36`、文案与字段顺序全部保持；只补内联样式与 `data-testid` | 最小变更 + 本单 body 的修法禁令 |
| D3 | **weapp 副本零改动**：`frontend-mobile/src/pages-weapp/**` 不进 fix range；Cart 是共享文件，改动仅限中性内联样式 + 属性 | §0 第 12/13/14 条；R3 `R3_WEAPP_COPY_UNTOUCHED` |
| D4 | **不动员工阻断态**：`Cart.jsx:413` 无 ScrollView、内容居中不过高，属负例 | 本单 body 明示禁改 |
| D5 | **不跑全量套件**：本单只跑行级证据命令（vitest 定向用例 + eslint + 静态断言）；`npm run build:weapp` / 全量 `npm run smoke` / `go test ./...` 由父单 #3370 或批次 gate 承担 | #2651 吞吐规则 |
| D6 | **单命令多产物**：R1–R4 四行共用 `bash scripts/verify-3373.sh all`，但**各自产物独立**（四份 artifact、四组 token）。原因：`verify_lib_finish` 对账要求**全部**合同产物同时落盘，若按行分命令逐条跑，先跑的行必然因兄弟产物缺失而恒判 `RESULT: FAIL`（#3270/#3048 已暴露该形态）。`all` 先写四份产物、再对账一次、把同一 `RESULT:` 追加到四份末尾 —— 单命令即可确定性 exit 0，且可重复执行 | Architect 显式裁定（非「同一份证据复用」：四份产物、四组断言、四个入口语义） |
| D7 | **UI static exemption**：R4 断言文档与源码结构（`evidence_type: static`），不适用 `render(` 形状要求；R1/R2/R3 仍是行为级证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D8 | **几何观感走人力回执**：H5 真机/浏览器的「能滚到并点」像素级确认在**验收阶段**由 Owner 复核（`/review` 收口时经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不在本单造跟踪 Issue，也不以「jsdom 不报错」冒充像素证据 | `docs/ops/prerelease-acceptance.md` 证据分层 |
| D9 | `historical_baseline` = 修前「Cart 缺 `overflowY`、Profile 无 `style`」；`target_semantics` = 修后「三件套齐备」。本单**只允许** target 口径进入断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D10 | **邻居缺陷另立单**：`Checkout.jsx:1137` → #3369；其余同族页面 → 父单 #3370 的其它子单（本单 body 已列清单），本单不扩大范围 | AGENTS「Check the Neighbors」+ 单 Issue 边界 |

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 购物车条目多时列表不滚，视口下方条目不可见 | H5 生产包 + 购物车 ≥ 4 条 | `ScrollView`→`div`，容器无 `overflowY`；根层 `overflow:hidden` 裁掉溢出 | 既有 7 个 `cart-*` 用例只断言文案/选中/跳转，无滚动容器契约 | `Profile.jsx:317`、`Checkout.jsx:1137`(#3369)、`MyLeases` / `Search` / `RepairQuote` / `MembershipCenter` / `Register` / `Invoice` / 技师端 3 页 / 报损 3 页（#3370 分诊表） | H5 渲染层：滚动容器内联样式 | R1 修前 `R1_OVERFLOW_AUTO` 缺席 → 修后全 1；`tmp/red-green-3373.log` 留存 | `ui.md` §1.5 契约 + `h5-weapp-differences.md` §7 + R1 常驻可证伪负例 |
| 「我的」下半部分（商务合作/联系我们/关于/版本号）不可达 | H5 + 任一身份进入 `/profile` | 同左，且该容器连 `style` 都没有 | 既有 `profile-*` / `invite-merge-badge` 只断言徽标与邀请文案 | 同上 | 同上 | R2 修前 `R2_SCROLL_PRESENT` 为 0 → 修后全 1 | 同上 |
| 只加 `overflowY` 仍不滚（「改了却没效果」返工） | flex 列子项默认 `min-height: auto` | 漏 `minHeight: 0` | 无负例断言 → 恒假守卫也能过 | #3369 同类返工风险 | 同上 | R1/R2 的 `*_NO_MIN_HEIGHT_RED` 常驻判否 | 负例必须存在于测试内，不靠人眼 |
| 把 `overflowY` 写到根层（`h-screen`）→ 仍不滚 | 误以为「滚动容器 = 页面根」 | 判定点错位（根层 `overflow:hidden` 才是裁剪源） | 无「样式不在根层」断言 | 同族任意页 | 同上 | `R1_NOT_ON_ROOT` / `R2_OVERFLOW_AUTO` | 计划把「唯一判定」写在滚动容器上（D1） |
| 底栏被卷入滚动容器 → 底盘随内容滚走 | 结构重构「顺手整合」 | 忽略 `absolute bottom-0 z-50` / `</ScrollView>` 边界 | 无「底栏在容器外」断言 | `Cart` / `Profile` / `Checkout` / `MyLeases` | 同上 | `R1_BAR_OUTSIDE_SCROLL` / `R2_BOTTOMNAV_OUTSIDE` | 计划 D2 逐字保留结构 |
| 共享 `Cart.jsx` 改动泄漏到 weapp 产物 | 该文件被 `pages-weapp/cart/index.tsx` 引用 | 单仓双端共用文件，改动天然进两端 | 无 weapp 侧中性断言 | 其他共享 `pages/*.jsx`（`Detail` / `Home`） | 同上（仅中性内联样式） | `R3_WEAPP_SHELL_RENDERED` / `R3_WEAPP_COPY_UNTOUCHED` | `pages-weapp/Profile.jsx:395` / `MyLeases.jsx:168` 先例 + §7 登记 |
| 用 Tailwind class 代替内联样式 → weapp 端样式被 postcss 清理 | 想在 `className` 里加 `overflow-y-auto` | weapp 无 preflight/清理链，class 与内联不等价 | 无产物级断言 | 同族任意页 | 同上 | 计划钉死内联三件套（B1/B2 示例逐字） | AGENTS「weapp 样式禁区」+ 先例写法 |
| 文档缺机制成因 → 后人再次踩坑 | 只登记「页面清单」不写平台原因 | 规格只写结果不写约束 | `ui.md` §2.1a 只有 Tailwind 口诀 | `docs/topics/frontpage.md:398` 等散落记录 | 文档层 | `R4_UI_DOC_REASON` / `R4_H5WEAPP_S7_ROW` | 本单把「族单一来源 = #3370」写进两条文档口径 |

### 13. Out of Scope

- `frontend-mobile/src/pages/Checkout.jsx:1137`（同族首个，已由 sibling #3369 认领）：本单不改。
- 其余同族页面（技师端 3 页、报损 3 页、`MyLeases` / `Search` / `RepairQuote` / `RepairRequestDetail` / `MembershipCenter` / `Register` / `Invoice` 等）：父单 #3370 的其它子单。
- **不属本族**（根层 `min-h-screen` / `minHeight:100vh`，走页面级滚动）：`Messages.jsx:104`、`ReceivingInterface.jsx:164`、`ShippingInterface.jsx:191`、`StaffReceiveConfirm.jsx:127`、`ReturnConfirm.jsx:155`、`Renewal.jsx:116`、`Setting.jsx:37`。
- 已有滚动契约的反例（不改）：`Home.jsx:551`、`MyRepairs.jsx:327` / `:335`、`StaffOrders.jsx:143`、`RepairWorkflow.jsx:170`、`OrderDetail.jsx:459`、`Detail.jsx:212`、`Mall.jsx:56`。
- `Success.jsx:16`（裁剪根层但内容单屏居中、无滚动容器）与 `Cart.jsx:413`（员工阻断态）→ 不改。
- `frontend-mobile/src/pages-weapp/**`（含 `pages-weapp/Profile.jsx:395` 已有三件套）→ 零改动。
- 不改 `frontend-mobile/src/taro-shim.js`、`vite.config.mjs`、全局 CSS；不引入 `100dvh`、不重排布局、不改底栏。
- 不跑 `build:weapp` / 全量 `npm run smoke` / `go test ./...`（D5）。
- 不做真机/H5 像素截图回执（D8 走验收人力清单，不另开跟踪 Issue）。

### 14. Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`（B1：滚动容器补 `data-testid="cart-scroll"` + `overflowY:'auto'` / `WebkitOverflowScrolling:'touch'`，保留既有 `flex/minHeight/height/pb-24`）
- `frontend-mobile/src/pages/Profile.jsx`（B2：滚动容器补 `data-testid="profile-scroll"` + 三件套 `flex:'1 1 0%'` / `minHeight:0` / `overflowY:'auto'`，保留 `min-h-0 pb-36`）
- `frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx`（新增：R1 Cart / R2 Profile / R3 weapp 薄壳渲染 + 两条合成负例）
- `frontend-mobile/src/pages-weapp/cart/index.tsx`（**零改动**：R3 渲染它作 weapp 中性断言；不产生 diff）
- `frontend-mobile/src/pages-weapp/Profile.jsx`（**零改动**：R4 断言其现有三件套仍在；不产生 diff）
- `scripts/verify-3373.sh`（新增：证据生成器，`source scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§1.5 新增「内部滚动容器显式可滚动契约（#3370）」）
- `docs/cases/h5-weapp-differences.md`（文件末尾新增 §7「内部滚动容器（#3370）」）
- `docs/evidence/3373/plan.md`（本计划存档）
- `docs/evidence/3373/R1-cart-h5-scroll.txt`
- `docs/evidence/3373/R2-profile-h5-scroll.txt`
- `docs/evidence/3373/R3-lint-regression.txt`
- `docs/evidence/3373/R4-docs.txt`
- `docs/evidence/3373/evidence.json`
- `docs/evidence/3373/changed-files.txt`
- `docs/evidence/3373/work-summary.md`
- `docs/evidence/3373/pre-ready-3373.json`

### Workload

- Size: M
- Basis: 2 个产品页面（`Cart.jsx` / `Profile.jsx`）+ 1 个新增渲染用例 + 1 个证据 runner + 2 处文档口径；4 条 evidence 行；无 migration、无 API 契约、无外部依赖、无跨仓依赖
- Confidence: high

### Dependencies

无

