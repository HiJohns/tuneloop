## Accepted Plan (Rev 3) — #3369 [BUG][H5][确认支付页] 无法新建收货地址（详细地址 / 邮编 不可达）

Issue: #3369 — [BUG][H5][确认支付页]无法新建收货地址
Checks-Index: v1

### Plan Delta（Rev 2 → Rev 3，回应缺口包 comment #6）

| Δ | 变更 | 原因 | 落点 |
|---|---|---|---|
| Δ1 | **删除新模块 `frontend-mobile/src/utils/checkoutLayout.mjs`（含 `CHECKOUT_SCROLL_PAD_FLOOR` / `checkoutScrollPad`）**，改为复用已合并的 `frontend-mobile/src/utils/scrollLayout.js` 的 `computeBarClearance` + `CHECKOUT_BAR_MIN_CLEARANCE`（`fallback: batch = 144`） | #3371 已把同一算术合并为唯一判定，且 `ui.md` §2.22 明令「任何调用点禁止自行写常量或自行算余量」；Rev 2 的 B7 是第二份实现 → 与已合并规格冲突 | B3、§2 F9、§10 D11、§12 Files、R3 |
| Δ2 | **差异登记改为扩写 A28（不新增 A29、不触碰 A27）** | claim base 上 `A27` = #3377（定高滚动容器）、`A28` = #3371（下单页底栏留白，其 H5 列已写「同等缺陷归 #3369」）；Rev 2 的 A27 会覆盖 #3377 的行 | §0 第 13/14 条、B5、R4 |
| Δ3 | **B4 收窄 + 不另立算术**：`ui.md` 只补「H5 批量结算滚动容器」条款与 #3371 段的 **H5 测量分支**，留白公式引用 `computeBarClearance`（不再写 `checkoutScrollPad`）；并把 #3371 段「同等缺陷的 H5 副本归 #3369」改为「已由 #3369 收敛」 | Rev 2 的 B4 与已合并 §2.22 (#3371) 的「唯一判定」直接矛盾 | B4、R4 |
| Δ4 | **weapp 现状描述更新**：`pages-weapp/Checkout.jsx` 已实测联动（`useBottomBarClearance` → `computeBarClearance`，批量载体 = `data-testid="checkout-batch-bottom-spacer"`，`#3371` 已合并）；本单只收敛 H5 侧 | Rev 2 §0 第 11 条 / R2 说明 / D12 的「weapp 仍固定 144」已过期 | §0 第 11 条、§3 B2、D12 |
| Δ5 | **开工基线复核改写**：第 7 条改为 `^| A28` = 1 且 `^| A29` = 0；新增两条（`scrollLayout.js` 已含 `computeBarClearance`；`checkout-bottom-bar-3371.test.jsx` 已存在） | Rev 2 的 `^| A27` = 0 在 claim base 上恒假（`PRECONDITION_FAIL` 面） | §1 基线 1–13 条 |
| Δ6 | **R3 回归集从 5 个既有用例扩到 6 个**（新增 `checkout-bottom-bar-3371.test.jsx`） | 该用例覆盖 weapp 底栏/留白联动，是本单 H5 改动的同域回归面；Rev 2 写作时它尚不存在 | R3、§3 B8 |
| Δ7 | **H5 留白证据改为「接线级」token**：`H5_PAD_WIRED_156=172` / `H5_PAD_NO_SHRINK=1` / `H5_PADDING_FLOOR_144=1`（用 jsdom 注入 `offsetHeight` 走完整「测量 → `computeBarClearance` → 内联 `paddingBottom`」链路），删除 Rev 2 的 `H5_PAD_BAR136` / `H5_PAD_BAR156` / `H5_PAD_FALLBACK` / `H5_PAD_NO_SHRINK_RED` 四个纯函数直调 token | 直接断言共享纯函数的四个值属「测别人的函数」；本单新增的是接线，必须证明实测值真的落到 DOM | R1、B3、§3 B7 |
| Δ8 | **H5 留白载体写明差异**：H5 = 滚动容器自身 `paddingBottom`（`div` padding 参与 scrollHeight；`pb-36` 类名保留为下限/兜底，内联值覆盖），weapp = 滚动内容末尾 spacer（`scroll-view` 自身 padding 不参与滚动高度） | `ui.md` §2.22 (#3371) 的载体句只对微信原生 `scroll-view` 成立；不写清会让两端读者误判 H5 违反契约 | B1、B4、B5、D13 |

> **被翻转的仓库既有断言：无**（`checkout-bottom-bar-3371.test.jsx` 等 6 个既有用例一条不改，由 R3 的 `CHECKOUT_REGRESSION_UNCHANGED` 反向证明）。本单翻转的只有 Rev 2 **自身**的 token 形态（Δ7）与文件清单（Δ1）。

### Architect 裁定摘要（只读核对 `origin/develop` @ `03e49d6da`）

1. **缺陷主体不变：H5 批量结算的滚动容器不是滚动容器**。`frontend-mobile/src/pages/Checkout.jsx:1137` 是
   `<ScrollView className="w-full flex-1 pb-36" scrollY showScrollbar={false}>`，**无 `style`**。H5 生产走 Vite，
   `vite.config.mjs:21` 把 `@tarojs/components` alias 到 `src/taro-shim.js`，`ScrollView` 即普通 `div`（`src/taro-shim.js:5`）
   → `scrollY` / `showScrollbar` 不生效，根层 `:1130` 的 `h-screen … overflow-hidden` 把内容裁掉，底栏 `:1309` 再盖住末尾
   → 「详细地址 / 邮编」不可达（Issue 现场）。
2. **留白数字已由 #3371 收敛为唯一判定**：`frontend-mobile/src/utils/scrollLayout.js` 的 `computeBarClearance`
   （`{ measuredHeight, fallback, gap }`，`fallback` 取 `CHECKOUT_BAR_MIN_CLEARANCE.batch = 144`），`ui.md` §2.22 (#3371)
   已写「任何调用点禁止自行写常量或自行算余量」。因此 Rev 3 **不新增纯函数**，只补 H5 的**测量机制**与**载体**。
3. **H5 底栏必须被真实测量**（Owner comment #3）：底栏高 = `96 + 20×L`（`p-4` 16 + 协议提示 `lineHeight:20px` + `mb-2` 8 +
   CTA 48 + `pb-6` 24）。320px 宽时 41 个全角字符折 3 行 → 156 > `pb-36`(144) → 差 12px；403px（Issue 截图 806@2x）折 2 行 → 136，
   现场根因确实只是「不滚动」。H5 无 `Taro.createSelectorQuery`，故用 DOM 测量（`ref` + `offsetHeight`，`ResizeObserver` 可用时跟踪），
   算术仍交 `computeBarClearance`。
4. **单件结算不在本单**（Owner comment #3 要求「一起核对」，核对结论 = 无缺陷）：单件底栏 = `16 + 36 + 20×L + 48 + 16 = 116 + 20×L`；
   320px 时 L = 2（可用宽 `320−32−8 = 280`，每行 `floor(280/13) = 21` 字）→ 156 < `pb-44`(176) → 不遮挡。故 `SingleCheckout` 零改动（D4）。
5. **weapp 副本零改动**：`pages-weapp/Checkout.jsx` 已用原生 `ScrollView scrollY` + `useBottomBarClearance`
   （`:141` 单件 / `:849` 批量，内部 `computeBarClearance`）+ 批量 spacer（`:1297`）。本单只在 R2 证明它与 H5 结果等价、且不在 fix range 内。
6. **差异登记复用 A28**（Δ2）：`docs/cases/h5-weapp-differences.md` 现库 `A26`(#3313) / `A27`(#3377) / `A28`(#3371) 均已占用；
   A28 的 H5 列原本就写「同等缺陷归 #3369」，扩写它正是清单本意，新增 A29 会造成同一机制两行相邻重复。
7. **邻居面另立单**：其余 H5 页面的同类「固定高度根层 + `ScrollView` 无 `overflow`」登记 Follow-up #3370（§11）。

### 0. 现状判定（逐条，`origin/develop` @ `03e49d6da`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Checkout.jsx:1130` | 批量结算根层 `container h-screen w-screen bg-zinc-50 overflow-hidden flex flex-col relative antialiased` | **成因之一**：固定视口高 + `overflow:hidden` |
| 2 | `frontend-mobile/src/pages/Checkout.jsx:1137` | `<ScrollView className="w-full flex-1 pb-36" scrollY showScrollbar={false}>`，**无 `style`/`data-testid`** | **主缺陷**：H5 下即普通 `div`，无 `overflow`、无 `minHeight:0` |
| 3 | `frontend-mobile/src/pages/Checkout.jsx:1307` | `</ScrollView>` 结束于微信支付卡之后 | 内容总高远超一屏，被 `:1130` 裁掉、被 `:1309` 覆盖 |
| 4 | `frontend-mobile/src/pages/Checkout.jsx:1244-1284` | 新地址表单：收货人（`:1246`）、电话（`:1250`）、省/市/区 `<select>`（`:1254`/`:1258`/`:1265`）、详细地址（`:1276`）、邮编（`:1279`）、设为默认 checkbox（`:1282`） | 字段齐全，**只是不可达**；H5 实渲染 4 text input + 3 select + 1 checkbox |
| 5 | `frontend-mobile/src/pages/Checkout.jsx:1289` | `+ 使用新地址`（`Text onClick={() => setUseNewAddress(true)}`） | 用户实际入口 |
| 6 | `frontend-mobile/src/pages/Checkout.jsx:1309` | 底栏 `absolute bottom-0 left-0 right-0 bg-white p-4 pb-6 … z-50 flex flex-col items-center` + `NOTICE_LEGAL`（13px / `lineHeight:'20px'` / `marginBottom:8`）+ CTA `height:48` | 遮挡源；实高 `96 + 20×L`（§0.7） |
| 7 | `frontend-mobile/src/pages/Checkout.jsx:469` / `:821` | 单件结算根层 `min-h-screen pb-44`（body 滚动）+ 底栏 `fixed bottom-0`（116 + 20×L，320px → 156 < 176） | **无缺陷 → 不动**（D4，算术见裁定摘要 4） |
| 8 | `frontend-mobile/src/taro-shim.js:5` | `export const ScrollView = 'div'` | 平台事实：H5 无原生滚动能力 |
| 9 | `frontend-mobile/vite.config.mjs:21` | `alias: { '@tarojs/components': … 'src/taro-shim.js' }` | 平台事实：H5 生产链路确实走 shim |
| 10 | `frontend-mobile/src/index.css` / `src/app.css` | `grep -n overflow` → 0 命中 | 无全局 `overflow` 兜底 |
| 11 | `frontend-mobile/src/pages-weapp/Checkout.jsx:21` / `:25` / `:141` / `:849` / `:1133` / `:1297` / `:1300` | `import { CHECKOUT_BAR_MIN_CLEARANCE, computeBarClearance }`；`useBottomBarClearance`（`Taro.createSelectorQuery`）；批量 spacer `data-testid="checkout-batch-bottom-spacer"`；滚动容器 `data-testid="checkout-batch-scroll"`，`style={{ width:'100%', flex:'1 1 0%' }}`；底栏 `#checkout-batch-bar` | weapp **已实测联动**（`#3371` 已合并）→ 本单零改动，只作 R2 等价对照（Δ4） |
| 12 | `frontend-mobile/src/utils/scrollLayout.js:29-41` | `CHECKOUT_BAR_MIN_CLEARANCE = { single: 176, batch: 144 }`、`BAR_CLEARANCE_GAP = 16`、`computeBarClearance({measuredHeight, fallback, gap})` | **留白算术唯一判定**（#3371）→ 本单复用，禁止复制（Δ1） |
| 13 | `docs/cases/h5-weapp-differences.md:52-54` | `A26`(#3313) / `A27`(#3377 / 定高滚动容器必须显式 `overflowY`) / `A28`(#3371 / 下单页底栏留白，H5 列写「同等缺陷归 #3369」) | 条目已占用 → **扩写 A28**（Δ2），不得新增 A27 |
| 14 | `docs/spec/ui/ui.md:148`（§2.1a） | 已登记通用条款「定高 ScrollView 必须显式 `overflowY`（H5）」（#3377） | 通用规则已存在；本单只补 `/checkout` 批量结算的具体锚点 |
| 15 | `docs/spec/ui/ui.md:1714-1721`（§2.22 #3371） | 已登记留白口径 `max(实测 + 16, 176/144)`、唯一判定 `computeBarClearance`、载体（批量 spacer / 单件 `paddingBottom`）、**测量仅写 `Taro.createSelectorQuery`、无 API 时回落下限**、验收「同等缺陷的 H5 副本归 #3369」 | **规格缺口 2 处**：H5 测量机制未登记、H5 副本归口未收口 → B4 补齐 |
| 16 | `docs/spec/ui/ui.md:69` | 全站契约：底栏作独立 DOM 节点（`absolute bottom-0 z-50`）+ 外层 `h-screen overflow-hidden` | 底栏不改 in-flow（D2） |
| 17 | `frontend-mobile/scripts/page-smoke/` | 既有 6 个 checkout 用例：`checkout-batch-total-2436`、`checkout-address-save-2774`、`checkout-duplicate-address-2979`、`checkout-notice-styles-3081`、`checkout-selection-3108`、`checkout-selection-resolve-3110`；另有同域 `checkout-bottom-bar-3371`（weapp 底栏/留白联动，5 例） | **既有断言保持**（R3 回归面），本单不改一字 |
| 18 | `frontend-mobile/src/pages/Checkout.jsx` | `grep -c "checkout-batch-scroll\|overflowY\|useLayoutEffect\|scrollLayout"` = 0 / 0 / 0 / 0 | 本单落点：`data-testid` + 三项显式样式 + DOM 测高接线 |

**结论**：本单 = H5 批量结算**一个滚动容器**的三项显式样式 + **一个 DOM 测高接线**（算术复用 `computeBarClearance`）+ `data-testid`，
外加两处文档口径（`ui.md` §2.22、`h5-weapp-differences.md` A28）+ 可证伪的渲染/回归证据；零后端、零接口、零文案、零字段增删、零 weapp 副本改动、**零新增纯函数**。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS 强制首查项）

| 步骤 | 内容 |
|------|------|
| 1 谁能进 | 顾客（`customerToken()`；`isStaffRole()` 为假；员工态见 `:1335` 阻断视图）。入口：购物车 →「去结算」→ H5 路由 `/checkout` |
| 2 看到什么 | 「应付合计」+ 分组明细 + 物流费提醒 + 暖心提示 + 📍 收货地址（已有地址或新地址表单）+ 微信支付卡 + 底栏（协议提示 / 确认支付） |
| 3 能做什么（修前） | 选已有地址；`+ 使用新地址` 展开表单；填 收货人 / 电话 / 省 / 市 / 区；**✗ 详细地址**；**✗ 邮编**；设为我的收货地址；提交订单 |
| 4 哪个控件完成 | 地址 radio；`+ 使用新地址`（`:1289`）；3 个原生 `<select>`（`:1254/1258/1265`）；5 个原生 `<input>`（`:1246/1250/1276/1279/1282`，末位 checkbox）；`确认支付` `Button`（底栏内） |
| 5 **它可见可点吗（H5）** | **修前：不可达** —— 滚动容器无 `overflow`，`:1276`/`:1279` 落在视口外且被底栏覆盖（Issue 截图）；320px 屏即使可滚，144 留白仍短于 156 底栏（§0.7）。**修后**：容器可滚 + 留白 = `computeBarClearance({measuredHeight: 底栏 offsetHeight, fallback: 144})` → 整张表单可滚到并输入；「确认支付」仍在固定底栏、不被卷入滚动 |
| 6 另一端等价 | weapp 副本同交互（`+ 使用新地址` → 6 个字段：省/市 两个 `Picker`，`区` 需先选市；无 input 型 checkbox）→ R2 证明等价 |

> 判据取「控件可见可点」（AGENTS 前端流程可达性审计），不看「构建通过」或「文案在产物里」。

### 0.7 底栏高度 vs 底部留白的算术核对（Owner comment #3）

底栏结构固定：`p-4 pb-6`（上 16 / 下 24）+ `NOTICE_LEGAL`（13px / `lineHeight:'20px'` / `marginBottom:8`）+ CTA（内联 `height:48`）。

- 批量底栏高 = `16 + 20×L + 8 + 48 + 24` = **`96 + 20×L`**
- 单件底栏高 = `16 + (28 + 8) + 20×L + 48 + 16` = **`116 + 20×L`**（含「应付总额」行）
- 协议提示 = 41 个全角字符；批量可用宽 = `W − 32`（`p-4`）`− 16`（提示 `padding:'0 8px'`）；每行字数 = `floor((W−48)/13)`

| 视口宽 W | 每行字数 | 行数 L | 批量底栏 | `pb-36`=144 够否 | 单件底栏 | `pb-44`=176 够否 |
|---|---|---|---|---|---|---|
| 320（iPhone SE / 最小常见 H5） | 20 | 3 | **156** | **不够（差 12px）** | 176 | 恰好持平 |
| 321–354 | 21–23 | 2 | 136 | 够 | 156 | 够 |
| 375 / 390 / 403（截图 806@2x）/ 414 | 25–28 | 2 | 136 | 够 | 156 | 够 |

结论：
1. 批量：固定 144 在 320px 下差 12px → 必须实测（`computeBarClearance`），本单落地。
2. 单件：`pb-44`(176) ≥ 320px 下 176（持平，且 `safe-area-pb` 另计）→ 本单不动（D4）。
3. 固定数字无法自适应（行数随宽度变化）→ 留白 = `max(144, ceil(实测) + 16)`，由 `computeBarClearance` 提供；实测不可得（jsdom / 旧环境）回落下限 144。
4. **不把底栏改成 in-flow**：`docs/spec/ui/ui.md:69` 已把「结算面板 `absolute bottom-0 z-50` + 外层 `h-screen overflow-hidden`」定为全站契约。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/Checkout.jsx:1130`（根层）/ `:1137`（滚动容器）/ `:1244-1284`（表单）/ `:1289`（入口）/ `:1309-1327`（底栏）；
  2. 唯一判定：`frontend-mobile/src/utils/scrollLayout.js:29-41`（`computeBarClearance` / `CHECKOUT_BAR_MIN_CLEARANCE` / `BAR_CLEARANCE_GAP`）；
  3. 平台事实：`frontend-mobile/src/taro-shim.js:5`、`frontend-mobile/vite.config.mjs:21`、`src/index.css` + `src/app.css`（无全局 `overflow`）；
  4. weapp 对照：`frontend-mobile/src/pages-weapp/Checkout.jsx:21/25/141/849/1133/1297`；
  5. 规格：`docs/spec/ui/ui.md:69`（全站底栏契约）、`:148`（§2.1a 通用 `overflowY` 条款）、`:1714-1721`（§2.22 #3371 留白条款）；
  6. 差异清单：`docs/cases/h5-weapp-differences.md:52-54`（A26/A27/A28 现状）；
  7. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`）、
     `scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`（`setup.js` 会 mock `console.log` → token 必须走 `process.stdout.write`）、
     模板：`checkout-bottom-bar-3371.test.jsx`（`captureRender` + `data-testid` 断言 + `emit` 写法）、`checkout-address-save-2774.test.jsx`（顾客 token + `fireEvent`）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划；claim base 取 `origin/develop` @ `03e49d6da`）**
  1. `git show origin/develop:frontend-mobile/src/pages/Checkout.jsx | grep -c 'w-full flex-1 pb-36'` = 1；
  2. `… | grep -c 'checkout-batch-scroll'` = 0；
  3. `… | grep -c "overflowY"` = 0；
  4. `… | grep -c "useLayoutEffect"` = 0 **且** `… | grep -c "scrollLayout"` = 0（修前无接线）；
  5. `git show origin/develop:frontend-mobile/src/utils/scrollLayout.js | grep -c "export function computeBarClearance"` = 1
     **且** `… | grep -c "CHECKOUT_BAR_MIN_CLEARANCE"` ≥ 1；
  6. `git show origin/develop:frontend-mobile/src/taro-shim.js | grep -c "export const ScrollView = 'div'"` = 1；
  7. `git show origin/develop:frontend-mobile/vite.config.mjs | grep -c "'@tarojs/components'"` = 1；
  8. `git show origin/develop:docs/cases/h5-weapp-differences.md | grep -c '^| A28'` = 1 **且** `grep -c '^| A29'` = 0 **且**
     `grep -c '^| A27'` = 1（A27 = #3377，本单不得覆盖）；`grep '^| A28' | grep -c '#3369'` = 1（H5 列已指向本单）；
  9. `git show origin/develop:docs/spec/ui/ui.md | grep -c 'H5 批量结算滚动容器'` = 0（修前无该锚点）；
  10. `git show origin/develop:docs/spec/ui/ui.md | grep -c 'computeBarClearance'` ≥ 1（唯一判定已在册）；
  11. `git show origin/develop:frontend-mobile/src/pages-weapp/Checkout.jsx | grep -c 'checkout-batch-bottom-spacer'` = 1；
  12. `test ! -f frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx` **且** `test ! -f scripts/verify-3369.sh`
      **且** `test ! -f frontend-mobile/src/utils/checkoutLayout.mjs`（Rev 3 不再新建该模块）；
  13. 6 个既有 checkout 用例 + `checkout-bottom-bar-3371.test.jsx` 在 claim base 上全绿（7 files）：
      `cd frontend-mobile && npx vitest run --config vitest.config.js <7 个文件>` → 退出 0。基线已红 → `PRECONDITION_FAIL`（不得把既有失败算进本单）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 只补 `overflowY` 不补 `minHeight: 0` → flex 子项 `min-height:auto` 仍不收缩 → `H5_SCROLL_MIN_HEIGHT_0` / `H5_NO_MIN_HEIGHT_RED` 判 0；
  2. 把 `overflowY` 写到根层（`:1130`）→ 根层 `h-screen` 无法滚动 → `H5_DETAIL_IN_SCROLL` 判 0；
  3. 把底栏挪进滚动容器 → `H5_BAR_OUTSIDE_SCROLL` 判 0；
  4. 删 `pb-36` 类名 → `H5_PADDING_CLASS_PB36` 判 0；
  5. 留白退回固定 144 且不做实测 → `H5_PAD_WIRED_156` 失配（320px 场景无人覆盖）；
  6. 绕过 `computeBarClearance` 自写常量（如 `Math.min(144, h+16)`）→ `H5_PAD_NO_SHRINK` 判 0；
  7. 改文案 / 增删字段 / 改字段顺序 → 对应 `H5_FIELD_*` 判 0；
  8. 触碰 `pages-weapp/Checkout.jsx` → `WEAPP_COPY_UNTOUCHED` 判 0；
  9. 覆盖 `A27`（#3377）行或新增 A29 → `DOC_H5WEAPP_A27_UNCHANGED` / `DOC_H5WEAPP_A28_H5` 判 0。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：无法直接证明「出现滚动条」的像素事实。R1 断言的是**可滚动所需的显式契约**（容器位置、`overflowY:auto`、`flex-basis:0%`、`min-height:0`、字段是该容器后代、底栏在其外）、
     **接线算术**（注入 `offsetHeight=156` → 内联 `paddingBottom=172`；`100` → 保留 144）与**可输入行为**（`fireEvent.change` 后受控值变化），并用负例证明守卫可证伪；几何观感由验收阶段人力回执承接（D9）。
  2. **`offsetHeight` 在 jsdom 恒 0**：默认走 fallback 144；需要「实测生效」时由用例临时把 `HTMLElement.prototype.offsetHeight` 改写为按 `data-testid="checkout-batch-bar"` 返回注入值，`afterEach` 用保存的原始 descriptor 还原（不得直接 `delete`）。
  3. **weapp 副本在 jsdom 里也是 shim**：`Input` → `input`，但 weapp 源码用 `e.detail.value` 读值，jsdom 的 React 事件无 `detail` → **禁止**在 R2 里对 weapp 表单灌值（会抛错）。R2 只断言「点 `+ 使用新地址` 后各字段在场」+ 文件未被改动。
  4. `frontend-mobile` 依赖需 Node 22（report-v2 之外，Taro/`nvm use 22`）；本单不跑 `build:weapp`（weapp 副本零改动）。
  5. vitest reporter 会给输出加前缀 → token 采集按「任意非空行内出现 `TOKEN=VALUE`」匹配，不锚定行首。
  6. 真机/H5 视觉回执不在本单机器内产生（D9 已写明走验收人力清单，不再开跟踪单）。
  7. **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：`verify_lib_finish` 会校验合同全部 4 个 artifact；生成证据时按 `r1→r4` 跑一遍、再跑第二遍即可全绿（与 #3371 runner 同口径）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | H5 批量结算内容区滚动 | 容器无 `overflow` → 不滚动 | **钉死**：`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'` | §0 第 1/2/8/9/10 条 |
| F2 | 详细地址 / 邮编可达可输入 | 字段存在但落在视口外且被底栏覆盖 | **钉死**：两字段必须是滚动容器后代，且 `fireEvent.change` 后受控值更新 | §0 第 4 条 |
| F3 | 底栏（协议提示 / 确认支付）位置 | `absolute bottom-0 z-50`，固定不滚动 | **保持**（`ui.md:69` 全站契约）；只新增 `ref` + `data-testid`，不改样式 | §0 第 6/16 条 |
| F4 | 批量内容区底部留白 | 固定 `pb-36`(144) | **改为实测联动**，但类名逐字保留（下限/兜底）；内联 `paddingBottom = computeBarClearance(...) ≥ 144` | §0.7；Δ1/Δ8 |
| F5 | 地址字段集合 / 顺序 / 文案 | 收货人、电话、省/市/区、详细地址、邮编、设为我的收货地址 | **逐字保持**（H5 = 4 text input + 3 select + 1 checkbox） | Issue 只报可达性 |
| F6 | 单件结算 `SingleCheckout`（body 滚动 + `pb-44` + `fixed` 底栏） | 320px 下 156 < 176 | **不动**（算术见 §0.7） | D4 |
| F7 | weapp 副本 `pages-weapp/Checkout.jsx` | 原生 `ScrollView scrollY` + `computeBarClearance` + 批量 spacer（#3371） | **零改动**（本单）；R2 只作等价对照 | §0 第 11 条；D12 |
| F8 | 提交链路 / 地址校验 / 重复地址处理 | `addressValidationMessage` + `saveCheckoutAddress`（#2774/#2979） | **不动** | `ui.md` §2.22 #2774 段 |
| F9 | 底部留白算术 | `computeBarClearance` 为唯一判定（#3371） | **保持唯一实现**：本单只新增 H5 测量接线，禁止复制算术 | §0 第 12/15 条；Δ1 |
| F10 | 字段在场的断言形态 | Rev 2 已用逐字段布尔 | **保持**（不用计数） | 缺口包 comment #4 |

- **被翻转的仓库既有断言：无。** 6 个既有 checkout 用例 + `checkout-bottom-bar-3371` 断言的是文案/样式/取数/留白载体，均不断言 H5 批量容器的 `overflowY` 或内联 `paddingBottom`（§0 第 17 条），本单不改这些文件（R3 证明未回归）。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/Checkout.jsx:1137`（`BatchCheckout` 滚动容器）**：

```jsx
<ScrollView
  data-testid="checkout-batch-scroll"
  className="w-full flex-1 pb-36"
  scrollY
  showScrollbar={false}
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch', paddingBottom: scrollPad }}
>
```

`className`（含 `pb-36`）与 `scrollY` / `showScrollbar` 逐字保留；新增 `data-testid` 与 `style`；
`paddingBottom` 的内联值覆盖 `pb-36`（≥144），类名作为下限/兜底与规格锚点保留（D13）。
验证：R1（`H5_SCROLL_PRESENT` / `H5_SCROLL_OVERFLOW_AUTO` / `H5_SCROLL_FLEX_BASIS_0` / `H5_SCROLL_MIN_HEIGHT_0` / `H5_PADDING_CLASS_PB36` / `H5_PADDING_FLOOR_144`）。

**B2 无其他产品代码改动**：根层（`:1130`）、地址字段（`:1244-1284`）、单件结算（`:469`/`:821`）、weapp 副本 **一律不动**；
底栏（`:1309`）**只新增** `ref={barRef}` 与 `data-testid="checkout-batch-bar"`，样式/结构/文案不变。
验证：R1（结构断言 + 负例）、R2（`WEAPP_COPY_UNTOUCHED`）、R3（`CHECKOUT_REGRESSION_UNCHANGED`）。

**B3 `frontend-mobile/src/pages/Checkout.jsx` 的 H5 测高接线（算术复用 `utils/scrollLayout.js`）**：

- `import { useLayoutEffect, ... } from 'react'`（现有 `useState/useEffect/useMemo/useRef` 之外补 `useLayoutEffect`）；
- `import { computeBarClearance, CHECKOUT_BAR_MIN_CLEARANCE } from '../utils/scrollLayout'`；
- 新增页内 hook（只负责测量，不重复算术）：

```jsx
// #3369：H5 底栏高度运行时测量（DOM：ref + offsetHeight；ResizeObserver 可用时跟踪）。
// 算术唯一判定是 utils/scrollLayout.js 的 computeBarClearance（#3371）——此处只喂实测值。
function useBatchBarClearance(fallback) {
  const barRef = useRef(null)
  const [clearance, setClearance] = useState(fallback)
  useLayoutEffect(() => {
    const el = barRef.current
    if (!el) return undefined
    const measure = () => {
      const next = computeBarClearance({ measuredHeight: el.offsetHeight, fallback })
      setClearance(prev => (prev === next ? prev : next))
    }
    measure()
    const RO = typeof globalThis.ResizeObserver === 'function' ? globalThis.ResizeObserver : null
    if (!RO) return undefined
    const ro = new RO(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [fallback])
  return { barRef, clearance }
}
```

- `BatchCheckout` 函数体内：`const { barRef, clearance: scrollPad } = useBatchBarClearance(CHECKOUT_BAR_MIN_CLEARANCE.batch)`；B1 的 `paddingBottom: scrollPad` 即取值处。

验证：R1（`H5_PAD_WIRED_156=172` / `H5_PAD_NO_SHRINK=1` / `H5_PADDING_FLOOR_144=1`）、R3（lint）。

**B4 `docs/spec/ui/ui.md` §2.22（Core Update，两处）**：

1. `#3371` 段「**测量**」条追加 H5 分支句：
   > H5（Vite 打包，`ScrollView` = `div`）无 `Taro.createSelectorQuery` → 用 DOM 测量（元素 `ref` 的 `offsetHeight`，`ResizeObserver` 可用时跟踪变化），
   > 取值仍由 `computeBarClearance` 产出；无布局环境（jsdom）时回落下限。
2. 新增段落「**H5 批量结算滚动容器（#3369）**」：
   > 批量结算 `/checkout`（`BatchCheckout`）在 H5 走「固定底栏 + 内部滚动」布局（根层 `h-screen … overflow-hidden flex flex-col`，底栏 `absolute bottom-0 z-50`，见 §1 全站契约）。
   > H5 生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，`ScrollView` 即普通 `div`（`scrollY`/`showScrollbar` 不生效），
   > 因此滚动容器**必须**显式写明 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`（与 §2.1a #3377 同源），缺任一项都会导致「详细地址 / 邮编」不可达（#3369 现场）。
   > **留白载体**：H5 用滚动容器自身 `paddingBottom`（`div` 的 padding 参与 `scrollHeight`），值取 `computeBarClearance({ measuredHeight: 底栏 offsetHeight, fallback: 144 })`；
   > `pb-36`（144）类名保留为**下限与兜底**，内联值只增不减。weapp 批量用滚动内容末尾 spacer（`scroll-view` 自身 padding 不参与滚动高度），两端可见结果等价（`docs/cases/h5-weapp-differences.md` A28）。
3. `#3371` 段「验收」句的「同等缺陷的 H5 副本归 #3369（本段口径为 weapp）」→ 改为「H5 副本已由 #3369 收敛（批量滚动容器 + 实测留白；单件 320px 下 156 < 176 无需动态化）」。

验证：R4（`DOC_UI_H5_SCROLL_SPEC` / `DOC_UI_SCROLL_REASON` / `DOC_UI_H5_CARRIER` / `DOC_UI_H5_MEASURE` / `DOC_UI_PAD_AUTHORITY`）。

**B5 `docs/cases/h5-weapp-differences.md` 扩写 A28（不新增 A29、不改 A27）**：

- 第 1 列：`下单页固定底栏的内容区留白（#3371 weapp / #3369 H5）`
- H5 列（改为）：
  > 由固定 `pb-44`（单件）/ `pb-36`（批量）承担；**批量结算已由 #3369 收敛**为运行时测量（`computeBarClearance({ measuredHeight: 底栏 offsetHeight, fallback: 144 })`）并写入滚动容器 `paddingBottom`（`pb-36` 保留下限/兜底）；单件 `pb-44`(176) ≥ 320px 下底栏 156，保持固定。H5 批量滚动容器还须显式 `overflowY: 'auto'` + `flex: '1 1 0%'` + `minHeight: 0`（与 A27 同源）
- weapp 列（保持/补全）：
  > 运行时测量底栏实际高度，留白 = `max(实测 + 16, 176/144)`；单件载体 = 根容器 `paddingBottom`，批量载体 = 滚动内容末尾 spacer（`data-testid="checkout-batch-bottom-spacer"`）
- 说明列：末尾补「两端用户可见结果等价：从『收货地址』到『详细地址 / 邮编』整张表单均可滚动到达并输入；H5 侧差异仅为载体与测量机制（DOM vs `Taro.createSelectorQuery`）」。

验证：R4（`DOC_H5WEAPP_A28_H5` / `DOC_H5WEAPP_A27_UNCHANGED`）。

**B6 新增 `frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx`**（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM）：

- 夹具：`beforeEach` 把 `localStorage.token` 覆盖为 `customerToken()`（`setup.js` 默认员工 token 会命中 `checkout-staff-blocked`）；`cart_user-1` 沿用 `setup.js` 播种的 `fixtures.cartItem`（非空车 → `BatchCheckout`）；`/user/addresses` 由 `installFetchMock()` 返回 `fixtures.addresses`（≥1 条 → 先显示地址列表，`+ 使用新地址` 可见）；`afterEach` `cleanup()`。
- token 输出：`const emit = (line) => process.stdout.write(line + '\n')`（不得用 `console.log`）。
- 守卫 `isScrollableContainer(el)`：`getComputedStyle(el).overflowY === 'auto'` 且 `flex-basis` 解析为 0（`flexBasis` 空时取 `style.flex` 第三段）且 `min-height` 解析为 0 → 布尔转 1/0。
- 测高注入：`const ORIG = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'offsetHeight')`；`withBarHeight(h)` 用 `defineProperty` 让 `data-testid="checkout-batch-bar"` 元素返回 `h`，其余返回 0；`afterEach` 用 `ORIG` 还原。
- 断言组：
  1. `H5_SCROLL_PRESENT`（`[data-testid="checkout-batch-scroll"]` 存在）、`H5_SCROLL_OVERFLOW_AUTO` / `H5_SCROLL_FLEX_BASIS_0` / `H5_SCROLL_MIN_HEIGHT_0`（守卫）、`H5_PADDING_CLASS_PB36`（`className` 含 `pb-36`）、`H5_ROOT_BOUNDED`（父层含 `h-screen` 与 `overflow-hidden`）；
  2. `H5_PADDING_FLOOR_144`（无注入 → 内联 `paddingBottom` ≥ 144）；
  3. `H5_PAD_WIRED_156`（注入 156 → 内联 `paddingBottom` = 172）、`H5_PAD_NO_SHRINK`（注入 100 → 仍为 144，不下穿下限）；
  4. `H5_FIELD_RECIPIENT` / `PHONE` / `PROVINCE` / `CITY` / `DISTRICT` / `DETAIL` / `POSTAL`（点 `+ 使用新地址` 后逐字段在场：`姓名` / `手机号`，`select` 首项文案 `省`/`市`/`区`，`详细地址` / `邮编`）；
  5. `H5_DETAIL_IN_SCROLL` / `H5_POSTAL_IN_SCROLL`（两字段是滚动容器后代）、`H5_DETAIL_EDITABLE` / `H5_POSTAL_EDITABLE`（`fireEvent.change` 后受控值变化）；
  6. `H5_BAR_OUTSIDE_SCROLL`（`确认支付` 的最近 `[data-testid="checkout-batch-scroll"]` 祖先为 `null`）；
  7. 负例（可证伪）：渲染「只有 `flex` 无 `overflowY`」的等价容器 → 守卫判假 → `H5_NO_OVERFLOW_RED`；「有 `overflowY` 无 `minHeight:0`」→ 判假 → `H5_NO_MIN_HEIGHT_RED`；`queryByPlaceholderText('不存在的字段-3369')` 为 `null` → `H5_FIELD_GUARD_RED`。
- **weapp 等价块**（同文件，供 R2 用 `-t` 过滤）：渲染 `../../src/pages-weapp/Checkout`，`await screen.findByText('应付合计')` → `WEAPP_BATCH_SPACER`（`[data-testid="checkout-batch-bottom-spacer"]` 存在且为其滚动容器最后一个子节点）、`WEAPP_BAR_OUTSIDE_SCROLL`、点 `+ 使用新地址` 后 `WEAPP_FIELD_RECIPIENT/PHONE/PROVINCE/CITY/DETAIL/POSTAL`、未选市时 `select` 计数 = 2 → `WEAPP_DISTRICT_ABSENT_BEFORE_CITY`；**不灌值**（`e.detail` 盲区）。

**B7 新增 `scripts/verify-3369.sh`**（形态对齐 `scripts/verify-3371.sh`）：`r1`–`r4` 四个子命令；`source scripts/verify-lib.sh`；
每模式首行 `verify_lib_provenance 3369`、末行 `verify_lib_finish 3369`（自动对账合同 token）；重命令（vitest / eslint）经
`${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh} --scope host` 执行（该脚本不存在时直接执行，同 #3371 runner）；
Node 22 解析同 #3371（`NODE22_BIN` / `~/.nvm/versions/node/v22*/bin`）；`FIX_REF` 默认末次 `fix(issue-3369)` 提交。
`r1` 采样 H5 token（`-t 'h5-scroll-3369'`）；`r2` 采样 weapp token 并断言 `pages-weapp/Checkout.jsx` 不在 fix range；
`r3` 只 lint 源码文件 `src/pages/Checkout.jsx`（`eslint.config.mjs` 的 `ignores` 含 `**/*.test.jsx`，测试文件不列为目标）+ 跑 7 个既有/同域用例并断言未改写；
`r4` 静态断言两份文档与 weapp 副本零改动。

**B8 测试文件清单（既有，零改动）**：`checkout-batch-total-2436`、`checkout-address-save-2774`、`checkout-duplicate-address-2979`、
`checkout-notice-styles-3081`、`checkout-selection-3108`、`checkout-selection-resolve-3110`、`checkout-bottom-bar-3371`（7 个）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 批量结算滚动容器契约 + 新地址表单逐字段可达可输入 + 留白测量接线 + 三条自证伪负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/utils/scrollLayout.js`、`frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx` | `bash scripts/verify-3369.sh r1` | 顾客 token；`cart_user-1` = 1 件；`/user/addresses` = `fixtures.addresses`；点击 `+ 使用新地址` 展开表单；`offsetHeight` 注入 0 / 156 / 100 三次渲染 | H5（jsdom，`@tarojs/components` → `taro-shim`，与生产 Vite 链路同一别名） | `H5_SCROLL_PRESENT=1`、`H5_SCROLL_OVERFLOW_AUTO=1`、`H5_SCROLL_FLEX_BASIS_0=1`、`H5_SCROLL_MIN_HEIGHT_0=1`、`H5_PADDING_CLASS_PB36=1`、`H5_PADDING_FLOOR_144=1`、`H5_ROOT_BOUNDED=1`、`H5_PAD_WIRED_156=172`、`H5_PAD_NO_SHRINK=1`、`H5_FIELD_RECIPIENT=1`、`H5_FIELD_PHONE=1`、`H5_FIELD_PROVINCE=1`、`H5_FIELD_CITY=1`、`H5_FIELD_DISTRICT=1`、`H5_FIELD_DETAIL=1`、`H5_FIELD_POSTAL=1`、`H5_DETAIL_IN_SCROLL=1`、`H5_POSTAL_IN_SCROLL=1`、`H5_DETAIL_EDITABLE=1`、`H5_POSTAL_EDITABLE=1`、`H5_BAR_OUTSIDE_SCROLL=1`、`H5_NO_OVERFLOW_RED=1`、`H5_NO_MIN_HEIGHT_RED=1`、`H5_FIELD_GUARD_RED=1`、`VITEST_EXIT=0` | R1（`docs/evidence/3369/R1-h5-scroll.txt`） |
| R2 weapp 副本同交互等价（批量 spacer 在场且在滚动内容末尾、底栏在容器外、逐字段在场、未选市无「区」picker）+ 该副本零改动 | `frontend-mobile/src/pages-weapp/Checkout.jsx`（零改动，断言对象）、`frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx` | `bash scripts/verify-3369.sh r2` | 顾客 token；购物车 1 件；地址簿 1 条；点击 weapp 副本的 `+ 使用新地址`；不灌值 | weapp 源码副本（jsdom 渲染 `pages-weapp/Checkout.jsx`，`@tarojs/components` → `taro-shim`） | `WEAPP_RENDER_EXIT=0`、`WEAPP_BATCH_SPACER=1`、`WEAPP_BAR_OUTSIDE_SCROLL=1`、`WEAPP_FIELD_RECIPIENT=1`、`WEAPP_FIELD_PHONE=1`、`WEAPP_FIELD_PROVINCE=1`、`WEAPP_FIELD_CITY=1`、`WEAPP_FIELD_DETAIL=1`、`WEAPP_FIELD_POSTAL=1`、`WEAPP_DISTRICT_ABSENT_BEFORE_CITY=1`、`WEAPP_COPY_UNTOUCHED=1` | R2（`docs/evidence/3369/R2-weapp-parity.txt`） |
| R3 源码 ESLint（`no-undef` 0）+ 7 个既有/同域 checkout 渲染用例回归全绿且文件未被改动（jsdom `render(`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/` 下 7 个既有用例（本单不修改） | `bash scripts/verify-3369.sh r3` | 修后 HEAD；同一 vitest 配置；eslint 只跑源码文件 | H5（jsdom 渲染）+ 静态 lint | `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`CHECKOUT_REGRESSION_FILES=7`、`CHECKOUT_REGRESSION_EXIT=0`、`CHECKOUT_REGRESSION_UNCHANGED=1` | R3（`docs/evidence/3369/R3-lint-regression.txt`） |
| R4 规格口径：`ui.md` §2.22 H5 滚动容器条款 + H5 测量分支 + A28 扩写 + A27 未被覆盖 + weapp 副本零改动（`evidence_type: static`） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3369.sh r4` | 修后文档 | 文档（静态断言，非 UI 行为行） | `DOCS_EXIT=0`、`DOC_UI_H5_SCROLL_SPEC=1`、`DOC_UI_SCROLL_REASON=1`、`DOC_UI_H5_CARRIER=1`、`DOC_UI_H5_MEASURE=1`、`DOC_UI_PAD_AUTHORITY=1`、`DOC_H5WEAPP_A28_H5=1`、`DOC_H5WEAPP_A27_UNCHANGED=1`、`DOC_WEAPP_COPY_UNTOUCHED=1` | R4（`docs/evidence/3369/R4-docs.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3369.sh r1 > docs/evidence/3369/R1-h5-scroll.txt` | `docs/evidence/3369/R1-h5-scroll.txt` | exit 0；首行 provenance；正文含 `H5_SCROLL_PRESENT=1`、`H5_SCROLL_OVERFLOW_AUTO=1`、`H5_SCROLL_FLEX_BASIS_0=1`、`H5_SCROLL_MIN_HEIGHT_0=1`、`H5_PADDING_CLASS_PB36=1`、`H5_PADDING_FLOOR_144=1`、`H5_ROOT_BOUNDED=1`、`H5_PAD_WIRED_156=172`、`H5_PAD_NO_SHRINK=1`、`H5_FIELD_RECIPIENT=1`、`H5_FIELD_PHONE=1`、`H5_FIELD_PROVINCE=1`、`H5_FIELD_CITY=1`、`H5_FIELD_DISTRICT=1`、`H5_FIELD_DETAIL=1`、`H5_FIELD_POSTAL=1`、`H5_DETAIL_IN_SCROLL=1`、`H5_POSTAL_IN_SCROLL=1`、`H5_DETAIL_EDITABLE=1`、`H5_POSTAL_EDITABLE=1`、`H5_BAR_OUTSIDE_SCROLL=1`、`H5_NO_OVERFLOW_RED=1`、`H5_NO_MIN_HEIGHT_RED=1`、`H5_FIELD_GUARD_RED=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 25 个 token 全为期望值 | 滚动容器缺 `overflowY` → `H5_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight: 0` → `H5_SCROLL_MIN_HEIGHT_0` 与 `H5_NO_MIN_HEIGHT_RED` 变 0；样式写错层 → `H5_DETAIL_IN_SCROLL` / `H5_POSTAL_IN_SCROLL` 变 0；底栏移进滚动容器 → `H5_BAR_OUTSIDE_SCROLL` 变 0；删 `pb-36` 类名 → `H5_PADDING_CLASS_PB36` 变 0；留白不测量（写死 144）→ `H5_PAD_WIRED_156` 失配；绕过 `computeBarClearance` 用 `Math.min` → `H5_PAD_NO_SHRINK` 变 0；改名/删字段 → 对应 `H5_FIELD_*` 变 0；受控值不更新 → `H5_DETAIL_EDITABLE` / `H5_POSTAL_EDITABLE` 变 0；守卫恒真 → `H5_NO_OVERFLOW_RED` / `H5_NO_MIN_HEIGHT_RED` 变 0；字段守卫恒真 → `H5_FIELD_GUARD_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3369.sh r2 > docs/evidence/3369/R2-weapp-parity.txt` | `docs/evidence/3369/R2-weapp-parity.txt` | exit 0；首行 provenance；正文含 `WEAPP_RENDER_EXIT=0`、`WEAPP_BATCH_SPACER=1`、`WEAPP_BAR_OUTSIDE_SCROLL=1`、`WEAPP_FIELD_RECIPIENT=1`、`WEAPP_FIELD_PHONE=1`、`WEAPP_FIELD_PROVINCE=1`、`WEAPP_FIELD_CITY=1`、`WEAPP_FIELD_DETAIL=1`、`WEAPP_FIELD_POSTAL=1`、`WEAPP_DISTRICT_ABSENT_BEFORE_CITY=1`、`WEAPP_COPY_UNTOUCHED=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | weapp 副本渲染失败 → `WEAPP_RENDER_EXIT` 非 0；spacer 被删或不在末尾 → `WEAPP_BATCH_SPACER` 变 0；底栏被移进滚动容器 → `WEAPP_BAR_OUTSIDE_SCROLL` 变 0；字段缺失/改名 → 对应 `WEAPP_FIELD_*` 变 0；未选市就渲染「区」picker → `WEAPP_DISTRICT_ABSENT_BEFORE_CITY` 变 0；本单 diff 触碰 `pages-weapp/Checkout.jsx` → `WEAPP_COPY_UNTOUCHED` 变 0 | dev |
| R3 | `bash scripts/verify-3369.sh r3 > docs/evidence/3369/R3-lint-regression.txt` | `docs/evidence/3369/R3-lint-regression.txt` | exit 0；首行 provenance；正文含 `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`CHECKOUT_REGRESSION_FILES=7`、`CHECKOUT_REGRESSION_EXIT=0`、`CHECKOUT_REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | eslint 报 `no-undef` → `ESLINT_NOUNDEF` 大于 0；任一既有用例失败 → `CHECKOUT_REGRESSION_EXIT` 非 0；为「适配本单」改了既有用例 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0；删用例文件 → `CHECKOUT_REGRESSION_FILES` 小于 7 | dev |
| R4 | `bash scripts/verify-3369.sh r4 > docs/evidence/3369/R4-docs.txt` | `docs/evidence/3369/R4-docs.txt` | exit 0；首行 provenance；正文含 `DOCS_EXIT=0`、`DOC_UI_H5_SCROLL_SPEC=1`、`DOC_UI_SCROLL_REASON=1`、`DOC_UI_H5_CARRIER=1`、`DOC_UI_H5_MEASURE=1`、`DOC_UI_PAD_AUTHORITY=1`、`DOC_H5WEAPP_A28_H5=1`、`DOC_H5WEAPP_A27_UNCHANGED=1`、`DOC_WEAPP_COPY_UNTOUCHED=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | `ui.md` 无 H5 锚点 → `DOC_UI_H5_SCROLL_SPEC` 变 0；未写平台成因（`taro-shim` / `div` / `scrollY`）→ `DOC_UI_SCROLL_REASON` 变 0；未写 H5 载体（容器 `paddingBottom` 与 weapp spacer 的差异）→ `DOC_UI_H5_CARRIER` 变 0；未写 H5 测量机制（`offsetHeight` / `ResizeObserver`）→ `DOC_UI_H5_MEASURE` 变 0；留白口径未指向 `computeBarClearance` 唯一判定 → `DOC_UI_PAD_AUTHORITY` 变 0；A28 未含 `#3369` 或未含 `overflowY` → `DOC_H5WEAPP_A28_H5` 变 0；A27（#3377）行被覆盖/删除 → `DOC_H5WEAPP_A27_UNCHANGED` 变 0；文档声称动了 weapp 副本而 diff 未改（或反之）→ `DOC_WEAPP_COPY_UNTOUCHED` 变 0 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`（`role=USER`，无 `oid`/`tid`）；`cart_user-1 = { items: [fixtures.cartItem] }`（`setup.js` 播种）；`/user/addresses` → `fixtures.addresses`（≥1 条）；路由 `/checkout`（`MemoryRouter`）；`HTMLElement.prototype.offsetHeight` 注入 0 / 156 / 100 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/checkout-h5-scroll-3369.test.jsx -t 'h5-scroll-3369'`（包装于 `scripts/verify-3369.sh r1`） | `docs/evidence/3369/R1-h5-scroll.txt` | 出现「应付合计」；`[data-testid="checkout-batch-scroll"]` 存在且 `overflowY=auto` / `flex-basis=0%` / `min-height:0`，`className` 含 `pb-36`，`paddingBottom≥144`，父层含 `h-screen`+`overflow-hidden`；注入 156 → `paddingBottom=172`；注入 100 → 仍 144；点 `+ 使用新地址` 后逐字段在场（姓名/手机号/省/市/区/详细地址/邮编）；详细地址/邮编为容器后代且 `fireEvent.change` 生效；`确认支付` 不在容器内 | 回退为无 `overflowY` 的容器 → `H5_SCROLL_OVERFLOW_AUTO` 与 `H5_NO_OVERFLOW_RED` 失配；去掉 `minHeight: 0` → `H5_SCROLL_MIN_HEIGHT_0` 与 `H5_NO_MIN_HEIGHT_RED` 失配；样式挪到根层 → `H5_DETAIL_IN_SCROLL` 失配；留白写死 144 → `H5_PAD_WIRED_156` 失配；`Math.min` 下穿 → `H5_PAD_NO_SHRINK` 失配 |
| R2 | 同 R1 的 token/购物车/地址簿；路由渲染 `../../src/pages-weapp/Checkout`；点 `+ 使用新地址`；**不灌值** | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/checkout-h5-scroll-3369.test.jsx -t 'weapp-parity-3369'`（包装于 `scripts/verify-3369.sh r2`） | `docs/evidence/3369/R2-weapp-parity.txt` | weapp 副本渲染出「应付合计」；`[data-testid="checkout-batch-bottom-spacer"]` 存在且是其滚动容器最后一个子节点；底栏不在滚动容器内；点入口后 姓名/手机号/省/市/详细地址/邮编 在场；未选市时 `select` 计数 = 2；`git diff --name-only <base>..HEAD` 不含 `frontend-mobile/src/pages-weapp/Checkout.jsx` | 触碰 weapp 副本（哪怕加同一行 `overflowY`）→ `WEAPP_COPY_UNTOUCHED` 变 0；spacer 删掉或挪到末尾之前 → `WEAPP_BATCH_SPACER` 变 0；「区」picker 改成恒渲染 → `WEAPP_DISTRICT_ABSENT_BEFORE_CITY` 变 0 |
| R3 | fix commit 的源码变更文件（`src/pages/Checkout.jsx`）+ 7 个既有/同域 checkout 用例（未改动） | `cd frontend-mobile && npx eslint src/pages/Checkout.jsx` + `npx vitest run --config vitest.config.js <7 个用例>`（包装于 `scripts/verify-3369.sh r3`） | `docs/evidence/3369/R3-lint-regression.txt` | eslint `no-undef` 计数 0 且退出 0；7 个用例退出 0；`git diff --name-status <base>..HEAD` 对这 7 个文件无 `M/D/R` | 为通过而改既有断言 → `CHECKOUT_REGRESSION_UNCHANGED` 变 0；新增未定义变量 → `ESLINT_NOUNDEF` 大于 0 |
| R4 | 修后 `docs/spec/ui/ui.md` §2.22 + `docs/cases/h5-weapp-differences.md` §2 + `frontend-mobile/src/pages-weapp/Checkout.jsx`（零改动） | `bash scripts/verify-3369.sh r4` | `docs/evidence/3369/R4-docs.txt` | `ui.md` 含「H5 批量结算滚动容器」且含 `taro-shim` / `div` / `scrollY` 三者、含 `computeBarClearance` 与「底栏实测高」、含 `offsetHeight` 与 `ResizeObserver`、含「`paddingBottom`」与「spacer」对照；`h5-weapp-differences.md` A28 行含 `#3369` 与 `overflowY`；A27 行仍含 `#3377`；weapp 副本文件未出现在 fix range | 缺平台成因 → `DOC_UI_SCROLL_REASON` 变 0；缺 H5 载体 → `DOC_UI_H5_CARRIER` 变 0；缺 H5 测量 → `DOC_UI_H5_MEASURE` 变 0；另写一份算术 → `DOC_UI_PAD_AUTHORITY` 变 0；覆盖 A27 → `DOC_H5WEAPP_A27_UNCHANGED` 变 0；A28 缺 `#3369` → `DOC_H5WEAPP_A28_H5` 变 0 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3369`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3369` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **token 语义唯一（Δ7）**：H5 留白一行只断言**接线级**事实（注入实测 → DOM 内联值），不断言共享纯函数的内部数值表（那属 #3371 的 R1）；字段在场一律用**逐字段布尔**，禁止计数（缺口包 comment #4）。
- **算术唯一（Δ1）**：留白只由 `utils/scrollLayout.js` 的 `computeBarClearance` 产出；本单任何新文件/新函数若再写一份 `max(…, … + 16)` → 视为缺陷（`DOC_UI_PAD_AUTHORITY` 与 R3 审计兜底）。
- **行为断言归属**：滚动契约 + 表单可达可输入 + 留白接线只由 R1 承担（jsdom `render(`/`fireEvent`）；weapp 等价只由 R2 承担；lint + 既有用例回归只由 R3 承担；规格/差异口径只由 R4 承担。禁止用「构建通过」「源码 grep 到 `overflowY`」替代 R1。
- **用户面语义**：R1/R2 断言的对象是用户可见文案（`应付合计` / `+ 使用新地址` / `详细地址` / `邮编`）与其可输入行为，不是 `className` 拼写本身（样式只作为**可滚动所需契约**的结构证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上跑一次 R1 用例并保存失败日志到 `tmp/red-green-3369.log`（本地复核物，不入证据），确认 `H5_SCROLL_OVERFLOW_AUTO` / `H5_PAD_WIRED_156` / `H5_FIELD_*` 等 token 缺席或旧值；再落地 B1/B3 后重跑取得全绿。R1 自带的 `H5_NO_OVERFLOW_RED` / `H5_NO_MIN_HEIGHT_RED` / `H5_FIELD_GUARD_RED` / `H5_PAD_NO_SHRINK` 作为常驻可证伪守卫。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3369/R1-h5-scroll.txt | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| docs/evidence/3369/R2-weapp-parity.txt | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| docs/evidence/3369/R3-lint-regression.txt | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| docs/evidence/3369/R4-docs.txt | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| docs/evidence/3369/pre-ready-3369.json | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3369/evidence.json`：`schema_version=1`、`issue=3369`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（容器契约 / 逐字段在场 / 可输入 / 留白接线 / 三条负例） |
| R2 | render | jsdom 渲染 weapp 副本（`render(` + `fireEvent`，只断言在场） |
| R3 | render | eslint（静态）+ 7 个既有/同域 jsdom 渲染用例回归 |
| R4 | static | 文档口径静态断言（非 UI 行为行；由 D6 的 static exemption 承接） |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定（可滚动性）**：H5 批量结算的可滚动性由滚动容器上的三项显式契约表达（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`），三者缺一判红；不依赖全局 CSS、不依赖 `taro-shim` 变更 | Architect（平台事实见 §0 第 8/9/10 条） |
| D2 | **不改页面结构**：根层 `h-screen overflow-hidden`、底栏 `absolute bottom-0 z-50`（`ui.md:69` 全站契约）、`pb-36` 类名、字段集合/顺序/文案全部保持；底栏仅新增 `ref` + `data-testid`，滚动容器仅新增 `data-testid` + `style` | 最小变更 + `ui.md` §2.22 / `:69` |
| D3 | **weapp 副本零改动**：`pages-weapp/Checkout.jsx` 用原生 `ScrollView scrollY` + `useBottomBarClearance`（`#3371` 已合并），加 `overflowY` 无收益且会制造两端实现漂移 | §0 第 11 条；A28 登记口径 |
| D4 | **不动单件结算**：`SingleCheckout` 走 body 滚动；320px 下底栏 156 < `pb-44`(176) → 无缺陷（§0.7 算术） | §0 第 7 条；Owner comment #3「一起核对」的核对结论 |
| D5 | **不跑全量套件**：本单只跑 R1–R4 行级命令；`go test ./...`、全量 `npm run smoke` 由 Gate-Board #2450 批次承担（`npm run build:weapp` 非本单必要命令） | #2651 吞吐规则 |
| D6 | **UI static exemption（Owner 豁免）**：R4 断言文档（`evidence_type: static`），不适用 `render(` 形状要求；R1/R2/R3 仍是行为级证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D7 | **口径权威**：`historical_baseline` = 修前「滚动容器无 `style`、留白固定 144」；`target_semantics` = 修后「三项显式滚动契约 + 留白由 `computeBarClearance` 取 `max(下限, 实测 + 16)`」。本单**只允许** target 口径进入断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D8 | **邻居缺陷另立单**：其余 H5 页面（`Cart.jsx` / `MyLeases.jsx` / `Messages.jsx` / `MembershipCenter.jsx` / `Register.jsx` / `Search.jsx` / `Invoice.jsx` / `InstrumentLoss*` / `Tech*`）的同类滚动容器不在本单修，登记 Follow-up #3370 | AGENTS「Check the Neighbors」+ 单 Issue 边界 |
| D9 | **几何观感走人力回执**：H5 真机/浏览器的「能滚到并输入」像素级确认（含 320px 窄屏）在验收阶段由 Owner 复核（`/review` 收口时经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不在本单造跟踪 Issue，也不以「jsdom 不报错」冒充像素证据 | §1 工具盲区第 1/2 条 |
| D10 | **字段在场 token 用布尔不用计数**：`H5_FIELD_*`（7 个）/ `WEAPP_FIELD_*`（6 个）逐字段；weapp 少「区」picker（需先选市）与 input 型 checkbox，属已登记结构差异（`WEAPP_DISTRICT_ABSENT_BEFORE_CITY`） | 缺口包 comment #4 + #2334「断言与产物冲突以产物为准」 |
| D11 | **留白算术唯一实现是 `frontend-mobile/src/utils/scrollLayout.js` 的 `computeBarClearance`（#3371）**：本单只补 H5 的测量机制（DOM `offsetHeight` + `ResizeObserver`）与载体（容器 `paddingBottom`），**不得新增 `checkoutLayout.mjs` / `checkoutScrollPad` / 任何第二份 `max(... + 16)`** | Δ1 + `ui.md` §2.22 (#3371)「任何调用点禁止自行写常量或自行算余量」 |
| D12 | **weapp 侧已收敛**（`#3371` 已合并）：`useBottomBarClearance` + 批量 spacer 已在 `pages-weapp/Checkout.jsx` 落地；本单只收敛 H5 侧，并在 A28 记「两端等价、机制不同」 | Δ4 + §0 第 11 条 |
| D13 | **`pb-36` 不被删除**：H5 留白由内联 `paddingBottom` 覆盖，类名保留为下限（144）与 jsdom/无 JS 兜底，避免规格与实现脱钩；`ui.md` §2.22 同步登记「下限 + 实测」两层语义与两端载体差异（H5 padding / weapp spacer） | #2273 契约不破 + `H5_PADDING_CLASS_PB36` token |
| D14 | **未识别标签登记**：`select-checks.sh` 对本单标签/预估文件输出 `WARN:CHECK_UNKNOWN_TAG frontend` / `h5` / `size:S` —— 本仓 `index.tsv` 无这三个 tag；本计划按 selector 选中的 5 个模块（`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）执行，未选模块一律 `SKIP:CHECK_NOT_SELECTED` | checks selector 输出（不得静默忽略） |

### 11. Out of Scope

- 其余 H5 页面的同类「固定高度根层 + `ScrollView` 无 `overflow`」缺陷（邻居清单见 `## Out of Scope (split out)`）：本单只修 `/checkout` 批量结算，其余由 Follow-up #3370 统一收口。
- weapp 副本 `frontend-mobile/src/pages-weapp/Checkout.jsx`（原生 `ScrollView scrollY` + 已实测留白）：本单不新增任何样式（D3 / D12）。
- 单件结算 `SingleCheckout`（`pages/Checkout.jsx:469`/`:821`，body 滚动 + `pb-44`）：不动（D4，算术见 §0.7）。
- 不改地址字段（收货人/电话/省/市/区/详细地址/邮编/设为默认）的顺序、校验与文案；不改提交链路（`addressValidationMessage` / `saveCheckoutAddress`）。
- 不改底栏的结构、样式与文案（只加 `ref` / `data-testid`）；不改协议提示 `NOTICE_LEGAL` 的字号/行高/文案（#2273/#3081 契约）。
- 不引入 `overflow-y-auto` 之外的布局重构（不改 `h-screen`、不引入 `100dvh`、不把底栏改成 in-flow）。
- 不处理 iOS 安全区（`env(safe-area-inset-bottom)`）：属全站底栏话题，另行评估。
- 不改地址簿组件 `components/AddressManager.jsx`（会员中心/个人资料用，滚动由所在页面 body 承担）。
- **不新增任何留白纯函数/常量模块**（`checkoutLayout.mjs` 已从 Files 删除，D11）；不修改 `frontend-mobile/src/utils/scrollLayout.js`（复用即可，改动它属 #3371 的 owner 面）。
- 不做真机/H5 像素截图回执：由验收阶段人力清单承接（D9），不另开跟踪 Issue。
- 不跑 `go test ./...` / 全量 `npm run smoke`（Gate-Board #2450，D5）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/Checkout.jsx`（B1：`BatchCheckout` 滚动容器 `data-testid="checkout-batch-scroll"` + `style`（`flex`/`minHeight`/`overflowY`/`paddingBottom`）；B3：`useLayoutEffect` + `useBatchBarClearance` 测高接线、底栏 `ref` + `data-testid="checkout-batch-bar"`）
- `frontend-mobile/src/utils/scrollLayout.js`（**零改动**：复用 `computeBarClearance` / `CHECKOUT_BAR_MIN_CLEARANCE`；D11 明令不得改）
- `frontend-mobile/scripts/page-smoke/checkout-h5-scroll-3369.test.jsx`（新增：R1 H5 滚动契约/逐字段在场/可输入/留白接线/三条负例 + R2 weapp 等价块）
- `frontend-mobile/src/pages-weapp/Checkout.jsx`（**零改动**：R2 渲染它作等价断言、`WEAPP_COPY_UNTOUCHED` 断言其不在 fix range）
- `scripts/verify-3369.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.22：新增「H5 批量结算滚动容器（#3369）」段 + #3371 段补 H5 测量分支 + 验收句收口）
- `docs/cases/h5-weapp-differences.md`（§2：扩写 A28 H5/weapp 两列 + 说明列；A27 不动）
- `docs/evidence/3369/plan.md`（本计划存档）
- `docs/evidence/3369/R1-h5-scroll.txt`
- `docs/evidence/3369/R2-weapp-parity.txt`
- `docs/evidence/3369/R3-lint-regression.txt`
- `docs/evidence/3369/R4-docs.txt`
- `docs/evidence/3369/evidence.json`
- `docs/evidence/3369/changed-files.txt`
- `docs/evidence/3369/work-summary.md`
- `docs/evidence/3369/pre-ready-3369.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3369.sh r1`（H5 滚动契约 + 逐字段可达可输入 + 留白接线）/ `r2`（weapp 等价 + 零改动）/ `r3`（eslint 源码 + 7 个既有用例回归）/ `r4`（文档口径）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3369 --summary-file docs/evidence/3369/work-summary.md --changed-files docs/evidence/3369/changed-files.txt --evidence-file docs/evidence/3369/evidence.json --report docs/evidence/3369/pre-ready-3369.json`
- 全量：`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D5）；本单无 Go 改动。

### Workload

- Size: S
- Basis: 1 个产品文件（滚动容器样式 + 测高接线）+ 1 个新增渲染用例 + 1 个证据 runner + 2 处文档口径；4 条证据行，全部为 jsdom/静态，无后端、无 migration、无 API 契约、无 weapp 构建、无新增纯函数
- Confidence: high（缺陷可静态定位到单个滚动容器；留白算术已由 #3371 收敛并核对 `computeBarClearance` 取值表；320/375 两档底栏高度算术见 §0.7；平台链路 `Makefile → vite build → taro-shim` 与「无全局 `overflow`」均已核对；同域先例 `verify-3371.sh` 与 `checkout-bottom-bar-3371.test.jsx` 可直接对齐）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.22（`:1643-1721`） | 已登记 #3371 留白口径与唯一判定 `computeBarClearance`；**测量条只写 `Taro.createSelectorQuery`（无 API 时回落下限）**，验收句写「同等缺陷的 H5 副本归 #3369」 | 新增「H5 批量结算滚动容器（#3369）」段：H5 批量结算滚动容器必须 `flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`（与 §2.1a #3377 同源）；写明平台成因（Vite + `taro-shim` 把 `ScrollView` 渲染为 `div`，`scrollY` 不生效）；写明留白载体差异（H5 = 容器 `paddingBottom`，`pb-36` 保留下限/兜底；weapp = 滚动内容末尾 spacer）；#3371 段「测量」条补 H5 分支（`ref.offsetHeight` + `ResizeObserver`，取值仍由 `computeBarClearance`）；验收句改为「H5 副本已由 #3369 收敛」 | 规格缺 H5 测量与载体口径 → 实现只能写 `flex-1` 时「详细地址/邮编」不可达（本单现场）；固定 144 在 320px 屏仍差 12px（Owner comment #3） |
| `docs/cases/h5-weapp-differences.md` §2（可被接受差异清单，现最大 `A28`） | `A28`(#3371) 的 H5 列仍写「由固定 `pb-44`/`pb-36` 承担，同类缺陷归 #3369」；`A27`(#3377) 为定高滚动容器通用条款 | **扩写 A28**（不新增 A29、不改 A27）：第 1 列补 `#3369`；H5 列改为「批量已由 #3369 运行时测量 + 容器 `paddingBottom`（`pb-36` 保下限），单件 `pb-44`(176) 保持；H5 批量容器另需 `overflowY`/`flex`/`minHeight`」；说明列补「两端可见结果等价，差异仅在载体与测量机制」 | AGENTS「H5 ↔ weapp 强制同步要求」：实现差异若未登记 = 静默引入平台差异；且 A27/A28 已被 #3377/#3371 占用，覆盖会毁掉既有条目 |

### Out of Scope (split out)

- gap: H5 其余页面的同类滚动容器（固定高度根层 + `ScrollView` 无 `overflow`）——`Cart.jsx`、`MyLeases.jsx`、`Messages.jsx`、`MembershipCenter.jsx`、`Register.jsx`、`Search.jsx`、`Invoice.jsx`、`InstrumentLossDetail.jsx`、`InstrumentLossManage.jsx`、`InstrumentLossRegister.jsx`、`TechList.jsx`、`TechDetail.jsx`、`TechRepairWorkbench.jsx`
  evidence: 本单 §0 第 8/9/10 条的同一平台事实 + Issue 截图（同一裁剪/底栏现象）
  followup: #3370
- gap: weapp 结算页的新地址表单渲染与留白口径（已于 #3371 收敛，本单不再改动）
  evidence: `pages-weapp/Checkout.jsx:21/25/141/849/1133/1297` 现状 + `docs/spec/ui/ui.md` §2.22 (#3371) 条款
  followup: #3371

### Bug Reflection Matrix

| 维度 | 内容 |
|------|------|
| symptom（症状） | H5 确认支付页点「+ 使用新地址」后，填完省/市/区无法填写「详细地址」「邮编」——控件在源码里存在，但滚不到、被固定底栏盖住 |
| trigger（触发条件） | 顾客身份 + `/checkout` 批量结算 + 展开新地址表单；视口高不足一屏（Issue 截图 403×768）时必现；320px 宽下即使能滚，144 留白仍短于 156 底栏 |
| root cause（根因） | H5 生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，`ScrollView` 即普通 `div` → `scrollY`/`showScrollbar` 是死属性；根层 `h-screen overflow-hidden` + 滚动容器无 `overflowY`/`minHeight:0` → 内容被裁、底栏覆盖 |
| test blind spot（测试盲区） | 既有 checkout 用例断言文案/样式/取数，未断言容器可滚动性（`overflowY`/`flex-basis`/`min-height`）；`build` 通过 + 文案在产物里也不证明控件可达（AGENTS 前端流程可达性） |
| same-class paths（同类路径） | 其余 H5 页面的「固定高度根层 + `ScrollView` 无 `overflow`」（#3370 清单）；weapp 侧同一机制已于 #3371 收敛（原生 `scroll-view` + `computeBarClearance`） |
| fix layer（修复层） | H5 批量结算**页面层**（滚动容器显式样式 + DOM 测高接线），不动 `taro-shim`、不动全局 CSS、不动后端/接口 |
| red-green（红绿） | 修前 R1 用例红（`H5_SCROLL_OVERFLOW_AUTO` / `H5_PAD_WIRED_156` / `H5_FIELD_*` 缺席或旧值，日志存 `tmp/red-green-3369.log`）；修后全绿；常驻守卫 `H5_NO_OVERFLOW_RED` / `H5_NO_MIN_HEIGHT_RED` / `H5_FIELD_GUARD_RED` / `H5_PAD_NO_SHRINK` 证明断言可证伪 |
| prevention（防复发） | ① `ui.md` §2.22 登记 H5 批量滚动容器的三项显式契约与载体差异；② 差异清单 A28 记录两端机制差异（DOM vs selector query）；③ 回归集固定跑 7 个 checkout 用例，防止后续改底栏/留白时悄悄回退 |

Model: DeepSeek V4.1 Flash 1017

