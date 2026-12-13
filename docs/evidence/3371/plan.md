## Accepted Plan (Rev 1) — #3371 [BUG][weapp][确认支付页] 无法打开新建收货地址表单

Issue: #3371 — [BUG][weapp][确认支付页] 无法打开新建收货地址表单（#3369 的 weapp 变体）
Checks-Index: v1
Tags: bug, code:frontend, scope:mobile, weapp

> **Architect 裁定摘要（只读核对 `origin/develop @ 63ea04f94`；`v1.0.d3ad16a9c` 与本基线的 `frontend-mobile/src/pages-weapp/Checkout.jsx` 差分为 0，行号未漂移）**
>
> 1. **缺陷机制唯一：留白是常量，底栏高度是变量，两者之间没有任何不变量**。weapp 下单页两个分支各自把「内容区底部留白」写死为常量：
>    `SingleCheckout` 根容器 `paddingBottom: 176`（`:485`），`BatchCheckout` 的 `ScrollView` `paddingBottom: 144`（`:1144`）；
>    而底栏高度由**内容**决定——「合计行 + 协议文案换行行数 + 48px CTA」——协议文案 `NOTICE_LEGAL` 是 42 个汉字、13px（`utils/noticeStyles.mjs:5-14`），
>    320 宽时批量底栏内宽只有 272px（16+8 双侧内边距），每行约 20 字 → **3 行**（42 > 2×20），底栏高 ≈ 16+68+48+24 = **156 > 144**；
>    单件内宽 280px（约 21 字/行）恰好 2 行的临界，字体放大或更窄屏即转 3 行 → 底栏高 ≈ **184 > 176**。
>    → 内容末尾 12–8px 永久停在底栏**后面**：`ScrollView` 已滚到底也到不了，`+ 使用新地址`（`:1289`）与展开后的「详细地址 / 邮编」（`:1276-1294`）正好落在这条带里，用户看到的就是「点了没反应 / 表单不出现」。
> 2. **修法取「运行时测量 + 文档下限」，不取「再猜一个大一点的常量」**：留白 = `max(实测底栏高度 + 16, 176/144)`。
>    同仓已有完全同构的先例：`pages-weapp/Home.jsx:213-233` 用 `Taro.createSelectorQuery().select('#bottom-nav').boundingClientRect()` 运行时测底栏高度，
>    失效时回落到 `NAV_FALLBACK_HEIGHT`，纯计算收在 `utils/scrollLayout.js:9-17` 的 `computeBottomInset` 并有单测。本单沿用同一口径（纯函数 + fallback + 守卫），不发明新机制。
> 3. **结构不得改**：`docs/spec/ui/ui.md:69`（§1.5「常驻功能绝对脱离」）明确要求结算面板为独立 DOM 节点、`absolute bottom-0 z-50`、外层 `h-screen overflow-hidden`。
>    因此**不采用**「把底栏改成 flex 流内子节点」的重构（那会与规格冲突），也不动根层、底栏位置、字号、文案、字段集合与顺序。
> 4. **批量留白的实现载体必须是内容末尾的 spacer**：`padding` 挂在 `scroll-view` 自身上时，微信原生滚动容器把它当作**视口内边距**处理（内容滚到不了该区域）；
>    而内容末尾的 spacer 直接抬高 `scrollHeight`，两种解释下都必然可滚到最后一行。单件走页面级滚动（根层是普通 `View`），`paddingBottom` 语义确定，直接改成动态值。
> 5. **不引入 `env(safe-area-inset-bottom)`**：同仓先例 `pages/ContentPage.jsx:147` 的 weapp 分支用普通数值、只有 H5 分支用 `env(...)`；
>    本单保持现有取值域（Owner 的「保留 safe-area」= 不改变现行为），避免引入无法在本节点验证的视觉变更。
> 6. **H5 副本零改动**：`frontend-mobile/src/pages/Checkout.jsx`（H5）的同类缺陷由 **#3369** 承接（`status:accepted`），本单不碰、不抢 owner；
>    两端差异按 AGENTS 强制同步要求登记到 `docs/cases/h5-weapp-differences.md`。

### 0. 现状判定（逐条，`origin/develop @ 63ea04f94`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages-weapp/Checkout.jsx:485` | `SingleCheckout` 根容器 `minHeight:'100vh'` + `paddingBottom:176`（**常量**） | 成因之一：留白与底栏高度无联动 |
| 2 | `frontend-mobile/src/pages-weapp/Checkout.jsx:802` | 单件底栏 `position:'fixed', bottom:0, left:0, right:0` + `padding:16` | 遮挡源；高度随协议文案行数变化 |
| 3 | `frontend-mobile/src/pages-weapp/Checkout.jsx:719-781` | 单件新地址表单：收货人（`:724`）/电话（`:729`）/省（`:736`）/市（`:745`）/区（`:755`）/「详细地址」（`:766`）/「邮编」（`:771`）/设为默认（`:774`） | 字段齐全，缺陷是**不可达** |
| 4 | `frontend-mobile/src/pages-weapp/Checkout.jsx:784` | `+ 使用新地址`（`Text onClick={() => setUseNewAddress(true)}`，唯一展开入口） | 被底栏覆盖时点击落到底栏 → 状态不变 → 「表单不出现」 |
| 5 | `frontend-mobile/src/pages-weapp/Checkout.jsx:1143` | `BatchCheckout` 根层 `height:'100vh'` + `overflow:'hidden'` + flex column | 符合 `ui.md:69`（§1.5），保留 |
| 6 | `frontend-mobile/src/pages-weapp/Checkout.jsx:1144` | `<ScrollView style={{ width:'100%', flex:'1 1 0%', paddingBottom:144 }} scrollY showScrollbar={false}>` | **主缺陷**：留白是常量，且挂在原生 `scroll-view` 自身上 |
| 7 | `frontend-mobile/src/pages-weapp/Checkout.jsx:1309` | 批量底栏 `position:'absolute', bottom:0, zIndex:50` + `padding:16` + `paddingBottom:24` | 遮挡源；`z-50` 在滚动容器之上 |
| 8 | `frontend-mobile/src/pages-weapp/Checkout.jsx:1239-1294` | 批量新地址表单（与单件同构）+ `:1289` `+ 使用新地址` | Issue 现场入口 |
| 9 | `frontend-mobile/src/utils/noticeStyles.mjs:5-14` | `NOTICE_BASE` = 13px / 500 / `lineHeight:'20px'`；`NOTICE_LEGAL` 追加 `textAlign:'center'` / `marginBottom:8` | 底栏高度的决定因素（换行行数） |
| 10 | `frontend-mobile/src/pages-weapp/Checkout.jsx:810, 1312` | 协议文案 42 字（「下单之前请您仔细阅读《租用服务协议》…细则」） | 320 宽批量 3 行、单件 2 行临界 → 156>144、184>176 |
| 11 | `frontend-mobile/src/pages-weapp/Home.jsx:213-233` | `#2343` 运行时测量底栏（`Taro.createSelectorQuery`，缺失即回落） | **同仓先例**：可测则测、不可测回落 |
| 12 | `frontend-mobile/src/utils/scrollLayout.js:9-17` | `NAV_FALLBACK_HEIGHT` + `computeBottomInset`（纯函数，越界/非法回落） | **同仓先例**：布局数学收敛到纯函数并单测 |
| 13 | `docs/spec/ui/ui.md:1672-1676`（#2273） | 协议提示 13px/500/20px；「为容纳该提示，内容区底部留白同步放大：单件 `pb-28 → pb-44`（weapp `112 → 176`）、批量 `pb-28 → pb-36`（weapp `112 → 144`）」 | 既有契约 = **下限**，本单不推翻，只补「不得小于实测底条高度」 |
| 14 | `docs/spec/ui/ui.md:69`（§1.5） | 「底部导航条/结算面板作为独立 DOM 节点（`absolute bottom-0 z-50`），锁定外层视口（`h-screen overflow-hidden`）」 | 结构约束：**禁止**改成流内子节点 |
| 15 | `docs/spec/ui/ui.md:131`（§2.1a） | 「`min-h-0` 防止 flex-1 溢出」正例 = `ScrollView 加 flex-1 min-h-0 overflow-y-auto` | 批量容器已有 `flex:'1 1 0%'`；weapp 原生 `scroll-view` 自带滚动 → 本单不追加 H5 专用 `overflowY` |
| 16 | `frontend-mobile/src/pages/checkout/index.tsx` / `pages-weapp/checkout/index.tsx` | H5 薄壳 → `pages/Checkout`；weapp 薄壳 → `pages-weapp/Checkout` | 两份独立实现：本单只改 weapp 副本（H5 归 #3369） |
| 17 | `frontend-mobile/scripts/page-smoke/taro-stub.js:22-60` | Taro stub **没有** `createSelectorQuery` | smoke/jsdom 下必须走 fallback（组件需 `Taro.createSelectorQuery &&` 守卫） |
| 18 | `frontend-mobile/src/pages/ContentPage.jsx:147` | `paddingBottom: env.isMiniProgram ? 20 : 'calc(20px + env(safe-area-inset-bottom))'` | 先例：weapp 分支不用 `env()`；本单不引入 |
| 19 | `frontend-mobile/scripts/page-smoke/checkout-*.test.jsx` | 既有 6 个 `.test.jsx`（`address-save-2774` / `batch-total-2436` / `duplicate-address-2979` / `notice-styles-3081` / `selection-3108` / `selection-resolve-3110`）；`grep -n 'paddingBottom\|position'` 0 命中 | 无断言依赖留白常量 → **不翻转任何既有断言** |

**结论**：本单 = 1 个纯函数 + 1 个测量 hook + 2 处留白载体（单件 `paddingBottom` / 批量内容末尾 spacer）+ 1 个渲染用例 + 1 个证据 runner + 2 处文档口径；
**零后端、零接口、零文案、零字段增删、零结构重构、零 H5 副本改动**。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS 强制首查项）

| 页面/分支 | 1 谁能进 | 2 看到什么 | 3 能做什么（修前 → 修后） | 4 哪个控件完成 | 5 修前可见可点吗（weapp） |
|---|---|---|---|---|---|
| 批量结算 `/checkout`（购物车 → 去结算） | 顾客（`role=USER`，无 `oid`/`tid`）；入口 购物车 → 去结算 | 「应付合计」分组明细 + 物流费提醒 + 暖心提示 + 📍收货地址（已有地址列表）+ 微信支付卡 + 底栏（协议提示 / `确认支付 ¥x`） | 选已有地址；点 `+ 使用新地址` 展开表单；填 收货人/电话/省/市/区/详细地址/邮编；设为我的收货地址；提交 → 修前：`+ 使用新地址` 与展开后的「详细地址 / 邮编」落在底栏后面（`scroll-view` 已到底仍不可达）→ 修后：留白 ≥ 实测底栏高 + 16，表单可滚到并可输入 | 地址 radio（`:1224`）；`+ 使用新地址`（`:1289`，`Text onClick`）；`Input`（`:1242-1290`）；`Picker`（省/市/区）；`确认支付` `Button`（`:1318`） | **修前不可达**（320 宽批量底栏 156 > 留白 144）；修后可达 |
| 单件结算 `/checkout?id=<instrument>` | 顾客（同上） | 乐器卡 + 租期 + 差额押金（可选）+ 收货地址 + 租赁须知 + 底栏（`应付总额` / 协议提示 / `提交订单`） | 同上（单件分支）→ 修前：留白 176 在协议文案转 3 行时（底栏 ≈184）不足 → 修后：留白 ≥ 实测底栏高 + 16 | `+ 使用新地址`（`:784`）；`Input`/`Picker`（`:724-772`）；`提交订单` `Button`（`:813`） | **修前临界不可达**（3 行时 184 > 176）；修后可达 |

> 判据取「控件可见可点」（AGENTS 前端流程可达性审计），不看「构建通过」或「文案在产物里」。jsdom 不做布局，本单机器证据证明的是**留白与底栏高度的联动契约**（`max(实测+16, 下限)`）、**载体归属**（批量 spacer 在滚动内容末尾 / 单件 padding 在根容器）、**控件归属与可点**；320/375 像素观感由验收阶段人力回执承接（D9）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages-weapp/Checkout.jsx:485`（单件留白）/`:802`（单件底栏）/`:719-784`（单件表单与入口）/`:1143-1144`（批量根层与滚动容器）/`:1239-1294`（批量表单与入口）/`:1309`（批量底栏）；
  2. 高度决定因素：`frontend-mobile/src/utils/noticeStyles.mjs:5-14`（13px / 500 / 20px）；
  3. 规格：`docs/spec/ui/ui.md:69`（§1.5 结构）、`:131`（§2.1a）、`:1672-1676`（#2273 留白下限）；
  4. 同仓先例：`frontend-mobile/src/pages-weapp/Home.jsx:213-233`（运行时测量 + 回落）、`frontend-mobile/src/utils/scrollLayout.js:9-17`（纯函数 + 单测）、`frontend-mobile/src/pages/ContentPage.jsx:147`（weapp 数值 padding、H5 `env()`）；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`；`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`、模型用例 `checkout-batch-total-2436.test.jsx`（weapp 渲染写法）与 `checkout-address-save-2774.test.jsx`（`installFetchMock` + `customerToken` 写法）；
  6. lint：`frontend-mobile/eslint.config.mjs:70`（`ignores` 含 `**/*.test.jsx` → 新增用例不参与 lint）。

- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**
  1. `grep -c "paddingBottom: 176" frontend-mobile/src/pages-weapp/Checkout.jsx` = 1；
  2. `grep -c "paddingBottom: 144" frontend-mobile/src/pages-weapp/Checkout.jsx` = 1；
  3. `grep -c "position: 'fixed', bottom: 0" frontend-mobile/src/pages-weapp/Checkout.jsx` = 1；
  4. `grep -c "position: 'absolute', bottom: 0" frontend-mobile/src/pages-weapp/Checkout.jsx` = 1；
  5. `grep -c "computeBarClearance" frontend-mobile/src/utils/scrollLayout.js` = 0；
  6. `grep -c "createSelectorQuery" frontend-mobile/src/pages-weapp/Checkout.jsx` = 0；
  7. `grep -c "createSelectorQuery" frontend-mobile/scripts/page-smoke/taro-stub.js` = 0；
  8. `grep -c "checkout-batch-bottom-spacer" frontend-mobile/src/pages-weapp/Checkout.jsx` = 0 且 `grep -c "checkout-single-root" frontend-mobile/src/pages-weapp/Checkout.jsx` = 0；
  9. `test ! -f frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx` 且 `test ! -f scripts/verify-3371.sh`；
  10. `grep -c "#3371" docs/spec/ui/ui.md` = 0 且 `grep -c "#3371" docs/cases/h5-weapp-differences.md` = 0；
  11. `grep -c "env(safe-area-inset-bottom)" frontend-mobile/src/pages-weapp/Checkout.jsx` = 0；
  12. 既有 6 个 checkout 用例在 claim base（未改代码）上全绿：`cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/checkout-address-save-2774.test.jsx scripts/page-smoke/checkout-batch-total-2436.test.jsx scripts/page-smoke/checkout-duplicate-address-2979.test.jsx scripts/page-smoke/checkout-notice-styles-3081.test.jsx scripts/page-smoke/checkout-selection-3108.test.jsx scripts/page-smoke/checkout-selection-resolve-3110.test.jsx` → 退出 0。基线已红 → `PRECONDITION_FAIL`（不得把既有失败算进本单）。

- **损坏输入拒绝规则（负例设计依据）**
  1. 继续写死常量（只把 144 调成 160）→ 换行行数变化即复发 → `BATCH_MEASURED_CLEARANCE` / `SINGLE_MEASURED_CLEARANCE` 判 0（未联动实测）；
  2. 只给 `paddingBottom` 加常量、批量仍挂在 `scroll-view` 上 → `BATCH_SPACER_LAST_IN_SCROLL` 判 0；
  3. spacer 放在滚动容器**外**（根层尾部）→ `BATCH_SPACER_LAST_IN_SCROLL` 判 0（不在滚动内容里，等于没加 `scrollHeight`）；
  4. 测量结果小于下限就照抄（例如实测 100 时用 116）→ 违反 #2273 下限 → `BATCH_ZERO_MEASURE_KEEPS_FLOOR` / `SINGLE_ZERO_MEASURE_KEEPS_FLOOR` 判 0；
  5. 直接调 `Taro.createSelectorQuery()` 不加守卫 → smoke/jsdom 抛 `TypeError` → `BATCH_VITEST_EXIT` / `SINGLE_VITEST_EXIT` 非 0；
  6. 把底栏改成流内子节点 / 去掉 `position` 与 `zIndex` → 与 `ui.md:69` 冲突 → `BATCH_BAR_OVERLAY_SPEC` / `SINGLE_BAR_FIXED_SPEC` 判 0；
  7. 顺手改 H5 副本 `frontend-mobile/src/pages/Checkout.jsx` → `H5_COPY_UNTOUCHED` 判 0（#3369 owner）；
  8. 改字段集合/顺序/文案/字号 → 与 §2 的「逐字保持」冲突，评审直接驳回。

- **工具盲区（登记）**
  1. **jsdom 不做布局**：无法证明「底栏实际多高 / 是否真的不再遮挡」。机器证据断言的是**联动契约**（留白 = `max(实测+16, 下限)`、载体归属、可点/可输入行为），并用「实测 0 / 缺失 / 小于下限」三条回落负例证明守卫**可证伪**；320/375 的像素确认走验收人力回执（D9）。
  2. **jsdom 里 `ScrollView` = `div`、`Input` = `input`**（`src/taro-shim.js`）：weapp 源码用 `e.detail.value` 读值，jsdom 事件无 `detail` → 本单**不对 weapp 表单灌值**（只断言字段在场、且是滚动容器的后代）。
  3. `Taro.createSelectorQuery` 在 smoke 环境不存在（`taro-stub.js`）→ 用例通过临时注入 `createSelectorQuery`（测完删除）分别覆盖「可测」「不可测」两态。
  4. 需要 Node 22（Taro/vitest 约定）；本单**不跑** `build:weapp`（纯布局数值 + 结构断言，产物重建由验收发布承担）。
  5. vitest 会 mock `console.log`（`setup.js`）→ 用例一律用 `process.stdout.write` 发 token，采集按「任意位置出现 `TOKEN=VALUE`」匹配。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 单件内容区底部留白 | `paddingBottom: 176` 常量 | **翻转**为 `max(实测底栏高 + 16, 176)` | §0 第 1/2/9/10 条 |
| F2 | 批量内容区底部留白 | `ScrollView paddingBottom: 144` 常量 | **翻转**为内容末尾 spacer，高度 = `max(实测底栏高 + 16, 144)` | §0 第 6/7/9/10 条 |
| F3 | 底栏结构与位置 | 单件 `fixed bottom:0`；批量 `absolute bottom:0 z-50` | **逐字保持**（§1.5） | `docs/spec/ui/ui.md:69` |
| F4 | 批量根层 `height:100vh` + `overflow:hidden` + flex column | 现状 | **逐字保持**（结构不改） | 第 5 条 + D2 |
| F5 | 地址字段集合 / 顺序 / 文案 / 字号 / 提示样式 | 收货人、电话、省、市、区、详细地址、邮编、设为我的收货地址 | **逐字保持** | Issue 只报可达性，未报字段 |
| F6 | 「设置为我的收货地址」/提交链路 / 地址校验 / 重复地址 | `addressFlow.mjs` + `POST /api/user/addresses`（#2774/#2979） | **不动** | 本单不碰提交分支 |
| F7 | H5 副本 `frontend-mobile/src/pages/Checkout.jsx` | 同类缺陷归 #3369 | **零改动** | §0 第 16 条；D5 |
| F8 | weapp 底栏 padding 取值域（无 `env()`） | 数值 padding | **保持**（不引入 safe-area 计算） | §0 第 18 条；D6 |

- **被翻转的既有断言：无。** `grep -rn 'paddingBottom\|checkout-batch-scroll\|checkout-single-root' frontend-mobile/scripts/page-smoke/` 修前 0 命中（§0 第 19 条）；6 个既有 checkout 用例断言的是文案/取数/样式 token，本单不改这些文件（R3 证明未回归）。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/utils/scrollLayout.js`（新增纯函数，唯一判定落点）**：

```js
// #3371：下单页底栏高度由内容（协议文案换行行数）决定，留白必须是「实测 + 余量」，
// 且不得低于 #2273 的文档下限（单件 176 / 批量 144）。
export const CHECKOUT_BAR_MIN_CLEARANCE = Object.freeze({ single: 176, batch: 144 })
export const BAR_CLEARANCE_GAP = 16

export function computeBarClearance({ measuredHeight, fallback, gap = BAR_CLEARANCE_GAP } = {}) {
  const floor = Number(fallback)
  const base = Number.isFinite(floor) && floor > 0 ? Math.round(floor) : 0
  const extra = Number.isFinite(Number(gap)) && Number(gap) >= 0 ? Number(gap) : BAR_CLEARANCE_GAP
  const measured = Number(measuredHeight)
  if (!Number.isFinite(measured) || measured <= 0) return base
  return Math.max(base, Math.ceil(measured) + extra)
}
```

验证：R1（`BATCH_FLOOR_CLEARANCE` / `BATCH_MEASURED_CLEARANCE` / `BATCH_CLEARANCE_EXCEEDS_BAR` / `BATCH_ZERO_MEASURE_KEEPS_FLOOR`）、R2（`SINGLE_*` 同构）。

**B2 `frontend-mobile/src/pages-weapp/Checkout.jsx` — 新增测量 hook（模块级，两分支共用）**：

```jsx
// #3371：底栏高度运行时测量（同 Home.jsx #2343 口径）；无 selector query（smoke/H5）回落下限。
function useBottomBarClearance(selector, fallback, ready) {
  const [clearance, setClearance] = useState(fallback)
  useEffect(() => {
    if (!ready) return
    const measure = () => {
      try {
        const query = Taro.createSelectorQuery && Taro.createSelectorQuery()
        if (!query || !query.select) return
        query.select(selector).boundingClientRect(rect => {
          const next = computeBarClearance({ measuredHeight: rect && rect.height, fallback })
          setClearance(prev => (prev === next ? prev : next))
        }).exec()
      } catch { /* 保持下限（smoke/H5 无 selector query） */ }
    }
    if (Taro.nextTick) Taro.nextTick(measure)
    else measure()
  }, [selector, fallback, ready])
  return clearance
}
```

验证：R1/R2 的 `*_MEASURED_CLEARANCE`（注入 200 → 216）、`*_ZERO_MEASURE_KEEPS_FLOOR`（注入 0 → 保下限）、`*_VITEST_EXIT`。

**B3 `frontend-mobile/src/pages-weapp/Checkout.jsx:485, 802`（`SingleCheckout`）**：根容器 `paddingBottom` 改为 `barClearance`（下限 176），并挂 `data-testid="checkout-single-root"`；底栏加 `id="checkout-single-bar"` + `data-testid="checkout-single-bar"`，其 `position/bottom/padding` **逐字保留**。
验证：R2（`SINGLE_ROOT_PADDING_APPLIED` / `SINGLE_BAR_FIXED_SPEC` / `SINGLE_FORM_FIELDS` / 两条回落负例）。

**B4 `frontend-mobile/src/pages-weapp/Checkout.jsx:1144, 1307`（`BatchCheckout`）**：`ScrollView` 去掉 `paddingBottom:144`、加 `data-testid="checkout-batch-scroll"`（`width/flex/scrollY/showScrollbar` 逐字保留），并在**滚动内容末尾**追加

```jsx
<View data-testid="checkout-batch-bottom-spacer" style={{ width: '100%', height: barClearance }} />
```

底栏加 `id="checkout-batch-bar"` + `data-testid="checkout-batch-bar"`，`position/bottom/zIndex/padding` **逐字保留**。
验证：R1（`BATCH_SPACER_LAST_IN_SCROLL` / `BATCH_BAR_OUTSIDE_SCROLL` / `BATCH_BAR_OVERLAY_SPEC` / `BATCH_NEW_ADDR_ENTRY` / `BATCH_FORM_FIELDS_IN_SCROLL`）。

**B5 无其他产品代码改动**：根层 flex 结构、底栏位置、协议文案与样式、字段集合与顺序、提交链路、`endpoints`、H5 副本、`pages-weapp/**` 其它页面**一律不动**。
验证：R3（`H5_COPY_UNTOUCHED` / `CHECKOUT_REGRESSION_UNCHANGED`）。

**B6 新增 `frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx`**（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM；两个 `describe` 供 `-t` 单选）：

- 公共：`beforeEach` 设 `customerToken()`；`installFetchMock()` 的 `/user/addresses` 回 `fixtures.addresses`（1 条默认地址 → 先出地址列表）。
- 守卫 `injectMeasure(heights)`：临时给 Taro stub 注入 `createSelectorQuery`，`select(sel).boundingClientRect(cb)` 回 `{ height: heights[sel] ?? 0 }`，返回的 `{ exec }` 立即执行；`afterEach` 删除注入。
- **`describe('bottom-bar-3371: batch')`**：
  - 基本：URL `/checkout` → `BatchCheckout`；`await screen.findByText('应付合计')`；`[data-testid="checkout-batch-scroll"]` 存在；其 **最后一个子节点** 是 `[data-testid="checkout-batch-bottom-spacer"]` → `BATCH_SPACER_LAST_IN_SCROLL=1`；spacer 高度 = 144（无注入）→ `BATCH_FLOOR_CLEARANCE=144`。
  - 测量：注入 `{'#checkout-batch-bar': 200}` → spacer 高度 = 216 → `BATCH_MEASURED_CLEARANCE=216`、`216 > 200` → `BATCH_CLEARANCE_EXCEEDS_BAR=1`。
  - 回落：注入 `{'#checkout-batch-bar': 0}` → spacer 高度 = 144 → `BATCH_ZERO_MEASURE_KEEPS_FLOOR=1`。
  - 入口与表单：`fireEvent.click(screen.getByText('+ 使用新地址'))` → `screen.getByPlaceholderText('详细地址')` / `('邮编')` 均存在且 `closest('[data-testid="checkout-batch-scroll"]')` 非空 → `BATCH_NEW_ADDR_ENTRY=1`、`BATCH_FORM_FIELDS_IN_SCROLL=1`。
  - 结构：`[data-testid="checkout-batch-bar"]` 的 `closest('[data-testid="checkout-batch-scroll"]')` 为 `null` → `BATCH_BAR_OUTSIDE_SCROLL=1`；其 inline `position` ∈ {`absolute`,`fixed`} 且 `zIndex` ≥ 50 → `BATCH_BAR_OVERLAY_SPEC=1`。
- **`describe('bottom-bar-3371: single')`**：
  - 基本：URL `/checkout?id=inst-1` → `SingleCheckout`；`await screen.findByText('应付总额')`；`[data-testid="checkout-single-root"]` 的 `paddingBottom` = 176 → `SINGLE_FLOOR_CLEARANCE=176`、`SINGLE_ROOT_PADDING_APPLIED=1`。
  - 测量：注入 `{'#checkout-single-bar': 200}` → `paddingBottom` = 216 → `SINGLE_MEASURED_CLEARANCE=216`、`SINGLE_CLEARANCE_EXCEEDS_BAR=1`。
  - 回落：注入 0 → 176 → `SINGLE_ZERO_MEASURE_KEEPS_FLOOR=1`。
  - 入口与表单：点击 `+ 使用新地址` 后「详细地址」「邮编」两个输入框在场 → `SINGLE_FORM_FIELDS=1`。
  - 结构：底栏 inline `position` = `fixed` 且 `bottom` 为 0 → `SINGLE_BAR_FIXED_SPEC=1`。
- 所有 token 用 `process.stdout.write('TOKEN=VALUE\n')` 输出。

**B7 新增 `scripts/verify-3371.sh`**：`r1`–`r4` 四个子命令；`source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3371`、末行 `verify_lib_finish 3371`（自动按合同对账）；重命令（vitest / eslint）经 `scripts/heavy-run.sh --scope host`（#2651 单条重命令持锁）；Node 22 经 `NODE22_BIN` 解析。兄弟行 artifact 未落盘时对账 FAIL 属预期，按 `r1→r4` 顺序跑两遍即全绿（同 #3227 口径）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 批量结算：内容末尾 spacer 高度 = `max(实测底栏高+16, 144)`；`+ 使用新地址` 可点、表单字段是滚动容器后代；底栏仍在容器外且保持 `absolute + zIndex≥50`（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/scrollLayout.js`、`frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx` | `bash scripts/verify-3371.sh r1` | 顾客 token；`/user/addresses` = 1 条默认地址（先出地址列表）；无 id → `BatchCheckout`；分别无注入 / 注入底栏 200 / 注入 0 | weapp 副本（jsdom，`@tarojs/components` → `taro-shim`；`Taro.createSelectorQuery` 由用例临时注入） | `BATCH_FLOOR_CLEARANCE=144`、`BATCH_MEASURED_CLEARANCE=216`、`BATCH_CLEARANCE_EXCEEDS_BAR=1`、`BATCH_ZERO_MEASURE_KEEPS_FLOOR=1`、`BATCH_SPACER_LAST_IN_SCROLL=1`、`BATCH_BAR_OUTSIDE_SCROLL=1`、`BATCH_BAR_OVERLAY_SPEC=1`、`BATCH_NEW_ADDR_ENTRY=1`、`BATCH_FORM_FIELDS_IN_SCROLL=1`、`BATCH_VITEST_EXIT=0` | R1（`docs/evidence/3371/R1-batch-clearance.txt`） |
| R2 单件结算：根容器 `paddingBottom` = `max(实测底栏高+16, 176)`；`+ 使用新地址` 后「详细地址」「邮编」在场；底栏保持 `fixed`（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/scrollLayout.js`、`frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx` | `bash scripts/verify-3371.sh r2` | 顾客 token；`?id=inst-1` → `SingleCheckout`；分别无注入 / 注入底栏 200 / 注入 0 | weapp 副本（jsdom，同上） | `SINGLE_FLOOR_CLEARANCE=176`、`SINGLE_MEASURED_CLEARANCE=216`、`SINGLE_CLEARANCE_EXCEEDS_BAR=1`、`SINGLE_ZERO_MEASURE_KEEPS_FLOOR=1`、`SINGLE_ROOT_PADDING_APPLIED=1`、`SINGLE_FORM_FIELDS=1`、`SINGLE_BAR_FIXED_SPEC=1`、`SINGLE_VITEST_EXIT=0` | R2（`docs/evidence/3371/R2-single-clearance.txt`） |
| R3 变更文件 ESLint `no-undef` 0 + 既有 6 个 checkout 用例全绿且零改写 + H5 副本零改动（`evidence_type: static`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/utils/scrollLayout.js`、`frontend-mobile/src/pages/Checkout.jsx`（断言对象，零改动） | `bash scripts/verify-3371.sh r3` | 修后 HEAD；`BASE=$(git merge-base origin/develop HEAD)`；eslint 只跑 2 个变更产品文件 | 静态 lint + 既有渲染用例回归（非 UI 行，D7 豁免） | `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`CHECKOUT_REGRESSION_FILES=6`、`CHECKOUT_REGRESSION_EXIT=0`、`CHECKOUT_REGRESSION_UNCHANGED=1`、`H5_COPY_UNTOUCHED=1` | R3（`docs/evidence/3371/R3-lint-regression.txt`） |
| R4 规格口径：`ui.md` §2.22 新增「留白 ≥ 实测底栏高 + 16、下限 176/144」+ `h5-weapp-differences.md` 登记 #3371 差异行（`evidence_type: static`） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3371.sh r4` | 修后文档 | 文档（静态断言，非 UI 行，D7 豁免） | `DOCS_EXIT=0`、`DOC_UI_CLEARANCE_SPEC=1`、`DOC_UI_MEASURED_FORMULA=1`、`DOC_H5WEAPP_3371=1` | R4（`docs/evidence/3371/R4-docs.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`（`role=USER`，无 `oid`/`tid`）；`/user/addresses` → `fixtures.addresses`（1 条，`is_default:true`）；`cart_user-1 = {items:[fixtures.cartItem]}`（`setup.js` 播种）；URL `/checkout`；注入序列 `none → 200 → 0` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/checkout-bottom-bar-3371.test.jsx -t 'bottom-bar-3371: batch'`（包装于 `scripts/verify-3371.sh r1`） | `docs/evidence/3371/R1-batch-clearance.txt` | 出现「应付合计」；`[data-testid="checkout-batch-scroll"]` 的最后一个子节点是 spacer（高度依次 144 / 216 / 144）；spacer 高度恒 > 实测底栏高；点击 `+ 使用新地址` 后「详细地址」「邮编」均为该容器后代；底栏不在该容器内且 `position∈{absolute,fixed}`、`zIndex≥50`；10 个 token 全为期望值 | 写死常量（不联动实测）→ `BATCH_MEASURED_CLEARANCE` 失配；spacer 移到容器外 → `BATCH_SPACER_LAST_IN_SCROLL` 失配；实测 0 时按 116 抄写 → `BATCH_ZERO_MEASURE_KEEPS_FLOOR` 失配；底栏改成流内 → `BATCH_BAR_OVERLAY_SPEC` 失配 |
| R2 | 同上 token/地址簿；URL `/checkout?id=inst-1`；注入序列 `none → 200 → 0` | `npx vitest run --config vitest.config.js scripts/page-smoke/checkout-bottom-bar-3371.test.jsx -t 'bottom-bar-3371: single'`（包装于 `scripts/verify-3371.sh r2`） | `docs/evidence/3371/R2-single-clearance.txt` | 出现「应付总额」；根容器 `paddingBottom` 依次 176 / 216 / 176；「详细地址」「邮编」两个输入框在场；底栏 `position=fixed` 且 `bottom=0`；8 个 token 全为期望值 | 继续写死 176 → `SINGLE_MEASURED_CLEARANCE` 失配；测量缺失时抛错 → `SINGLE_VITEST_EXIT` 非 0；底栏改 `static` → `SINGLE_BAR_FIXED_SPEC` 失配 |
| R3 | 修后 HEAD；`BASE=$(git merge-base origin/develop HEAD)`；既有 6 个 checkout `.test.jsx`（本单不改） | `bash scripts/verify-3371.sh r3` | `docs/evidence/3371/R3-lint-regression.txt` | `npx eslint` 退出 0 且 `no-undef` 计数 0；6 个既有用例退出 0；`git diff --name-status BASE..HEAD` 对既有用例的 `M|D|R` 计数 0；H5 副本 `frontend-mobile/src/pages/Checkout.jsx` 不在 fix range | 为通过而改写既有用例 → `CHECKOUT_REGRESSION_UNCHANGED` 失配；顺手改 H5 副本 → `H5_COPY_UNTOUCHED` 失配；漏 lint 变更文件 → `ESLINT_EXIT` 非 0 |
| R4 | 修后 `docs/spec/ui/ui.md`（§2.22 追加段）+ `docs/cases/h5-weapp-differences.md`（§2 追加行） | `bash scripts/verify-3371.sh r4` | `docs/evidence/3371/R4-docs.txt` | `ui.md` 含 `#3371` 且同时含 `实测` 与 `176` 与 `144` 与 `底部留白`；`h5-weapp-differences.md` 含 `#3371` 且该行含 `实测` 与 `底栏`；4 个 token 全为期望值 | 只改代码不写规格 → `DOC_UI_CLEARANCE_SPEC` 失配；公式缺下限 → `DOC_UI_MEASURED_FORMULA` 失配；差异未登记 → `DOC_H5WEAPP_3371` 失配 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3371.sh r1 > docs/evidence/3371/R1-batch-clearance.txt` | `docs/evidence/3371/R1-batch-clearance.txt` | exit 0；首行 provenance；含 `BATCH_FLOOR_CLEARANCE=144`、`BATCH_MEASURED_CLEARANCE=216`、`BATCH_CLEARANCE_EXCEEDS_BAR=1`、`BATCH_ZERO_MEASURE_KEEPS_FLOOR=1`、`BATCH_SPACER_LAST_IN_SCROLL=1`、`BATCH_BAR_OUTSIDE_SCROLL=1`、`BATCH_BAR_OVERLAY_SPEC=1`、`BATCH_NEW_ADDR_ENTRY=1`、`BATCH_FORM_FIELDS_IN_SCROLL=1`、`BATCH_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 留白写死常量 → `BATCH_MEASURED_CLEARANCE` 变 0；spacer 不在滚动容器末尾 → `BATCH_SPACER_LAST_IN_SCROLL` 变 0；实测 0 时低于下限 → `BATCH_ZERO_MEASURE_KEEPS_FLOOR` 变 0；底栏改流内/去掉 zIndex → `BATCH_BAR_OVERLAY_SPEC` 变 0；`+ 使用新地址` 失效 → `BATCH_NEW_ADDR_ENTRY` 变 0；字段不在滚动容器内 → `BATCH_FORM_FIELDS_IN_SCROLL` 变 0；vitest 失败 → `BATCH_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3371.sh r2 > docs/evidence/3371/R2-single-clearance.txt` | `docs/evidence/3371/R2-single-clearance.txt` | exit 0；首行 provenance；含 `SINGLE_FLOOR_CLEARANCE=176`、`SINGLE_MEASURED_CLEARANCE=216`、`SINGLE_CLEARANCE_EXCEEDS_BAR=1`、`SINGLE_ZERO_MEASURE_KEEPS_FLOOR=1`、`SINGLE_ROOT_PADDING_APPLIED=1`、`SINGLE_FORM_FIELDS=1`、`SINGLE_BAR_FIXED_SPEC=1`、`SINGLE_VITEST_EXIT=0`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | 根容器仍 176 → `SINGLE_MEASURED_CLEARANCE` 变 0；测量无守卫（stub 无 API）→ `SINGLE_VITEST_EXIT` 非 0；表单字段缺失 → `SINGLE_FORM_FIELDS` 变 0；底栏改 `static` → `SINGLE_BAR_FIXED_SPEC` 变 0 | dev |
| R3 | `bash scripts/verify-3371.sh r3 > docs/evidence/3371/R3-lint-regression.txt` | `docs/evidence/3371/R3-lint-regression.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`CHECKOUT_REGRESSION_FILES=6`、`CHECKOUT_REGRESSION_EXIT=0`、`CHECKOUT_REGRESSION_UNCHANGED=1`、`H5_COPY_UNTOUCHED=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0；既有用例红 → `CHECKOUT_REGRESSION_EXIT` 非 0；改写既有用例 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0；改 H5 副本 → `H5_COPY_UNTOUCHED` 变 0 | dev |
| R4 | `bash scripts/verify-3371.sh r4 > docs/evidence/3371/R4-docs.txt` | `docs/evidence/3371/R4-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`DOC_UI_CLEARANCE_SPEC=1`、`DOC_UI_MEASURED_FORMULA=1`、`DOC_H5WEAPP_3371=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 未写规格 → `DOC_UI_CLEARANCE_SPEC` 变 0；公式缺 `+16` 或下限 → `DOC_UI_MEASURED_FORMULA` 变 0；差异未登记 → `DOC_H5WEAPP_3371` 变 0 | dev |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3371`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3371` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：留白联动契约、载体归属、入口可点、字段归属只由 R1/R2（jsdom `render(` + `fireEvent` + `screen`）承担；lint / 既有用例零改写 / H5 副本零改动由 R3（静态）承担；文档口径由 R4（静态）承担。禁止用「构建通过」「源码 grep 到 `computeBarClearance`」替代 R1/R2。
- **用户面语义**：R1/R2 断言对象是用户可见文案（`应付合计` / `应付总额` / `+ 使用新地址` / `详细地址` / `邮编`）与其归属/可点性，不是 `className` 或内联样式拼写本身（样式只作为**留白契约**的结构证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上落地 B6 用例并跑一次，保存失败日志到 `tmp/red-green-3371.log`（本地复核物，不入证据），确认 `BATCH_*` / `SINGLE_*` token 缺席或为 0；再落地 B1–B4 后重跑取得全绿。三条回落负例（实测 0 / 接口缺失 / 小于下限）作为常驻可证伪守卫。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3371/R1-batch-clearance.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3371/R2-single-clearance.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3371/R3-lint-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3371/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3371/pre-ready-3371.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3371/evidence.json`：`schema_version=1`、`issue=3371`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（留白联动 / 载体归属 / 入口与字段归属 / 三条回落负例） |
| R2 | render | 同上（单件分支：根容器 padding + 字段在场 + 底栏位置） |
| R3 | static | eslint + 既有用例回归 + git diff 断言——非 UI 行，Owner 豁免见 D7 |
| R4 | static | 文档静态断言（`ui.md` / `h5-weapp-differences.md`）——非 UI 行，Owner 豁免见 D7 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定**：下单页底部留白 = `max(实测底栏高度 + 16, 176/144)` 由纯函数 `computeBarClearance` 表达；实测不可得/非法（0/NaN/负数）→ 保下限。禁止任何调用点自行写常量或自行算余量 | Architect（§0 第 9/10/11/12 条） |
| D2 | **结构不改**：底栏保持「单件 `fixed bottom:0` / 批量 `absolute bottom:0 z-50`」，批量根层保持 `height:100vh + overflow:hidden + flex column` | `docs/spec/ui/ui.md:69`（§1.5） |
| D3 | **批量载体是内容末尾 spacer**（不是 `scroll-view` 自身 padding）：微信原生滚动容器的自身 padding 不参与滚动内容高度，spacer 才必然抬高 `scrollHeight` | §0 第 6 条 + 微信 `scroll-view` 行为 |
| D4 | **必须守卫 `createSelectorQuery`**：`taro-stub.js` 无此 API，smoke/H5/jsdom 一律走 fallback；分支不得抛错 | §0 第 17 条；先例 `Home.jsx:217` |
| D5 | **H5 副本零改动**：`frontend-mobile/src/pages/Checkout.jsx` 归 #3369（`status:accepted`）；本单只改 weapp 副本，避免抢 owner 与制造合并冲突 | Issue「对照 H5 #3369」+ §0 第 16 条 |
| D6 | **不引入 `env(safe-area-inset-bottom)`**：weapp 分支沿用数值 padding（先例 `ContentPage.jsx:147`）；Owner 的「保留 safe-area」= 不改变现行为 | §0 第 18 条；避免不可验证的视觉扩散 |
| D7 | **UI static exemption（Owner 豁免）**：R3/R4 为静态证据行（eslint / git diff / 文档断言），不适用 `render(` 形状要求；R1/R2 仍是行为级证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D8 | `historical_baseline` = 修前「留白写死 176/144、与底栏高度无联动」；`target_semantics` = 修后「留白 = max(实测+16, 下限)」。本单只允许 target 口径进入断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D9 | **320/375 像素观感走人力回执**：真机「能滚到并能输入详细地址/邮编、底栏不遮挡」由验收阶段 Owner 复核（`/review` 收口时经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不在本单造跟踪 Issue，也不以「jsdom 不报错」冒充像素证据 | 工具盲区第 1 条 |
| D10 | **文档行 id 不写死**：`h5-weapp-differences.md` 的新增行使用当时最小的空闲 `A<n>`（当前 develop 为 A25；若 #3369 先落地 A25，则用 A26）→ R4 只断言 `#3371` + 关键词，不断言字母编号，避免与 #3369 抢同一行 | AGENTS「H5 ↔ weapp 强制同步要求」+ 合并顺序不确定 |

### 11. Out of Scope

- H5 副本 `frontend-mobile/src/pages/Checkout.jsx`（滚动容器 `:1137` / 底栏 `:1309`）：归 **#3369**；本单不改、不重算其 `pb-36`。
- H5/weapp 其它「固定底栏 + 固定留白」页面（`ContentPage.jsx` / `ShippingInterface.jsx` / `ReceiveConfirm.jsx` / `StaffReceiveConfirm.jsx` / `ReturnConfirm.jsx` 等）：不属本单缺陷现场，若确认同族问题按「单独立项」处理，本单不普查。
- `AddressManager.jsx`（个人中心地址管理，嵌入 `pages-weapp/profile/edit/EditProfile.jsx`）：该页无固定底栏，不属本单缺陷面；本单不改。
- 底栏改流内布局 / 根层改 `100dvh` / 抽出通用「底栏组件」：**不做**（与 `ui.md:69` 冲突或超出最小变更）。
- `env(safe-area-inset-bottom)` / 底栏 padding 取值调整：**不做**（D6）。
- 地址字段、文案、字号、校验、提交链路、重复地址处理：**不做**。
- 滚动到表单的自动定位（`scrollIntoView`）：**不做**（不是本单缺陷，且属交互变更，需单独设计）。
- 真机像素截图回执：由验收阶段人力清单承接（D9），不另开跟踪 Issue。
- 不跑 `go test ./...` / 全量 `npm run smoke` / `npm run build:weapp`（#2450 批次 / 无产物需求）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages-weapp/Checkout.jsx`（B2/B3/B4：测量 hook + 单件动态留白 + 批量内容末尾 spacer + 测试锚点）
- `frontend-mobile/src/utils/scrollLayout.js`（B1：`CHECKOUT_BAR_MIN_CLEARANCE` / `BAR_CLEARANCE_GAP` / `computeBarClearance`）
- `frontend-mobile/src/pages/Checkout.jsx`（**零改动**：仅作为 R3「H5 副本未被触碰」的断言对象，不产生任何 diff）
- `frontend-mobile/scripts/page-smoke/checkout-bottom-bar-3371.test.jsx`（新增：R1/R2 渲染用例 + 三条回落负例）
- `scripts/verify-3371.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（B5：§2.22 新增「下单页底栏留白与遮挡（#3371）」段）
- `docs/cases/h5-weapp-differences.md`（B5：§2 新增 #3371 差异行）
- `docs/evidence/3371/plan.md`（本计划存档，由 `/work` 的 `plan-source.sh --issue 3371 --fresh` 落盘）
- `docs/evidence/3371/R1-batch-clearance.txt`
- `docs/evidence/3371/R2-single-clearance.txt`
- `docs/evidence/3371/R3-lint-regression.txt`
- `docs/evidence/3371/R4-docs.txt`
- `docs/evidence/3371/evidence.json`
- `docs/evidence/3371/changed-files.txt`
- `docs/evidence/3371/work-summary.md`
- `docs/evidence/3371/pre-ready-3371.json`

## Bug Reflection Matrix

| 症状 | 触发 | 根因 | 测试盲区 | 同类路径 | 修复层 | 红绿 | 预防 |
|------|------|------|----------|----------|--------|------|------|
| 点 `+ 使用新地址` 后表单「不出现」 | weapp 批量结算，320 宽，协议文案换行 3 行 | 留白常量 144 < 底栏实际 156 → 内容末尾 12px 永久在底栏后，入口落在该带内，点击被底栏吞掉 | 既有 6 个 checkout 用例只断言文案/取数，无布局/留白断言 | 单件分支（176 在 3 行时同样不足）；H5 双副本（#3369） | 页面布局层（留白载体） | 修前：新用例 `BATCH_*` token 缺席/为 0（`tmp/red-green-3371.log`）；修后全为期望值 | 留白不再写死；渲染用例常驻 |
| 表单展开后「详细地址 / 邮编」看不到 | 同上，且有 1 条已有地址 | 同上（留白不足 + 入口被遮挡） | 无断言覆盖「字段是滚动容器后代」 | 单件同构表单 | 同上 | 修前 `BATCH_FORM_FIELDS_IN_SCROLL` 0；修后 1 | R1 断言字段归属而非「字段存在」 |
| 单件结算底部字段临界不可达 | 320/375 + 字体放大（协议文案 3 行） | 留白常量 176 < 底栏实际 184 | 同上 | 批量分支 | 同上 | 修前 `SINGLE_MEASURED_CLEARANCE` 0；修后 216 | R2 断言联动契约 |
| 只把 144 调成 160 的假修复 | 开发者按「再加一点」修 | 常量与内容高度无因果 | 无负例时单测「看着绿」 | 任何固定底栏页 | 同上 | `BATCH_MEASURED_CLEARANCE` 在实测 200 时判 0 | 计划把「联动实测」写成独立 token |
| spacer 加在滚动容器外 | 开发者把 spacer 放到根层尾部 | 不参与 `scrollHeight` | 只断言「有 spacer」会放过 | 任何 `scroll-view` + 固定底栏页 | 同上 | `BATCH_SPACER_LAST_IN_SCROLL` 判 0 | 断言「滚动容器的最后一个子节点」 |
| 测量无守卫 → smoke/生产异常 | 直接调 `Taro.createSelectorQuery()` | Taro stub 与部分环境无该 API | 既有 smoke 无底栏测量路径 | `Home.jsx:217` 已有守卫先例 | 组件层 | `BATCH_VITEST_EXIT` / `SINGLE_VITEST_EXIT` 非 0 | 用例覆盖「API 缺失」态 |
| 实测值小于文档下限时留白变小 | 设备/字体导致底栏偏矮 | 把实测当唯一真值 | 无 | #2273 下限契约 | 纯函数层 | `*_ZERO_MEASURE_KEEPS_FLOOR` 判 0 | `computeBarClearance` 用 `max(下限, …)` |
| 顺手改成流内底栏导致规格漂移 | 以「不遮挡」为名重构 | 忽略 §1.5 结构契约 | 无断言保护结构 | 其它固定底栏页 | 结构层（禁止） | `BATCH_BAR_OVERLAY_SPEC` / `SINGLE_BAR_FIXED_SPEC` 判 0 | 把结构写进合同 token |
| 顺手改 H5 副本与 #3369 冲突 | 认为两端同修更彻底 | 无视 owner 与合并顺序 | 无 | H5 `pages/Checkout.jsx` | 协作层 | `H5_COPY_UNTOUCHED` 判 0 | R3 断言 fix range 不含 H5 副本 |

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3371.sh r1`（批量）/ `r2`（单件）/ `r3`（eslint + 既有用例回归 + H5 副本零改动）/ `r4`（文档口径）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3371 --summary-file docs/evidence/3371/work-summary.md --changed-files docs/evidence/3371/changed-files.txt --evidence-file docs/evidence/3371/evidence.json --report docs/evidence/3371/pre-ready-3371.json`
- 编译冒烟：`go build ./...`（本地执行）
- 全量：`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担

### Workload

- Size: S
- Basis: 2 个产品文件（1 个新增纯函数 8 行 + 1 个页面 3 处小改）+ 1 个新增 jsdom 用例 + 1 个证据 runner + 2 处文档口径；4 条证据行（2 render + 2 static）；零后端、零 migration、零 API 契约、零 weapp 产物重建
- Confidence: high（缺陷可静态定位到两处常量留白；平台事实、同仓测量先例与 Taro stub 缺 API 均已核对；既有 6 个 checkout 用例不依赖留白常量，不翻转任何断言）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.22（`:1672-1676` 之后追加一段） | 只写了 #2273 的固定留白（weapp 单件 176 / 批量 144），未声明「留白必须覆盖底栏实际高度」 | 新增「**下单页底栏留白与遮挡（#3371）**」段：留白 = `max(实测底栏高度 + 16, 176/144)`；单件载体 = 根容器 `paddingBottom`，批量载体 = 滚动内容末尾 spacer（`data-testid="checkout-batch-bottom-spacer"`）；底栏结构按 §1.5 保持不变；实现走 `utils/scrollLayout.js` 的 `computeBarClearance` | 用户可见契约变化（留白不再写死）；不写规格会让后续页面继续用常量复制缺陷 |
| `docs/cases/h5-weapp-differences.md` §2（A24 之后追加一行） | 未登记「下单页固定底栏留白」这一机制差异 | 新增一行（编号取当时最小空闲 `A<n>`，正文含 `#3371`）：H5 由固定 `pb-44`/`pb-36` 承担（结算滚动容器归 #3369）；weapp 运行时测量底栏高度，留白 = `max(实测 + 16, 176/144)`；**两端用户可见结果须等价**：320/375 宽下「详细地址」「邮编」均可滚动到达并输入，底栏不遮挡 | AGENTS 强制同步要求：本单在 weapp 侧引入「实测」机制，属未被覆盖的两端机制差异；不登记即静默引入差异 |

> 与核心文档**无冲突**：`ui.md` §1.5（结构）与 §2.1a（`min-h-0`）逐条遵守；§2.22 既有 176/144 保留为**下限**，不推翻 #2273；`h5-weapp-differences.md` 只新增一行，不改既有条目。

Model: DeepSeek V4.1 Flash 1017

