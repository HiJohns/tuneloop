## Accepted Plan (Rev 1)

Issue: #3108 — [Bug] 购物车批量结算忽略勾选：只选 1 件仍按全部商品结算
Checks-Index: v1
Tags: bug, code:js, scope:mobile

> **Architect 裁定摘要（只读核对 `origin/develop` @ `cc1d6ef94`）**
>
> 1. **根因唯一且已定位到具体行**：weapp 的批量结算页 `frontend-mobile/src/pages-weapp/Checkout.jsx:863` 直接读**整个购物车**（`storage.getJSON(getCartKey(), …)`），**从不读取**购物车页写入的结算快照 `cart_checkout`（写入点 `frontend-mobile/src/pages/Cart.jsx:322`）。因此 weapp 上「勾选」只影响购物车合计，不影响结算页取数——正文「勾选状态看起来对结算没有影响」正是该现象的直述。H5 的 `frontend-mobile/src/pages/Checkout.jsx:867` 读的是 `cart_checkout`，故 H5 不复现，这是 **weapp 单端取数分叉**，不是与 `selected` 状态/点击命中相关的问题。
> 2. **正文的「可能与会话快照复用有关」成立，但只在 H5 侧成立**：H5 `cart_checkout` 仅在批量下单成功后删除（`:1095`），weapp 侧**从不删除**；快照内容又是点击时刻的条目副本（价格/租期是旧值），且未与「当前购物车」做一致性核对。本单按「快照 = 勾选意图」重定义：存 `selected_ids` + 全量购物车指纹 `cart_sig`，结算页用**当前购物车行**还原被勾选项；指纹不匹配（购物车在勾选后变过）即视为过期，**整体退回全量**（绝不部分结算），下单成功后两副本都清快照。
> 3. **唯一判定 = `frontend-mobile/src/utils/checkoutSelection.mjs`**（纯函数、零依赖、无平台分支）：`buildCheckoutSnapshot` / `resolveCheckoutItems` / `cartSignature` / `itemKey`。两端 `BatchCheckout` 与购物车页只 import 复用，**禁止**各自复制判定（#2774 `addressFlow.mjs` 已确立同形态先例：两副本共用一份判断逻辑）。
> 4. **向后兼容必须保留「无快照 → 全量」**：未登录点「去结算」会 `post_auth_redirect=/checkout`（`Cart.jsx:316`），登录回跳时**没有**快照；深链/历史链接同理。既有 9 个 cart/checkout 渲染用例全部在「无快照 + 默认 1 件购物车」下渲染批量结算页，该分支不变是它们保持全绿的充要条件（R4）。
> 5. **证据形态**：R1 = jsdom 真实 `render(` + `fireEvent`（购物车页写入快照 / weapp 批量结算页 / H5 批量结算页 / 过期快照负例 / 无快照兼容负例 / 修前规则自证伪）；R2 = `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp` 的产物签名窗口探针 + 原生标签 0 + 新增禁区类 0（本单改的是 weapp 可达页，必须证明新模块进了 weapp 产物）；R3 = 三份文档口径；R4 = 既有 9 个 cart/checkout 用例回归且文件未被改动；R5 = 变更文件 ESLint。
> 6. **零后端、零 API、零 DB、零 migration、零 i18n 键、零新增控件**：只改前端取数判定 + 核心文档。

### 0. 现状判定（逐条，`origin/develop` @ `cc1d6ef94`）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages-weapp/Checkout.jsx` 的 `BatchCheckout` 取数（`const data = storage.getJSON(getCartKey(), { items: [] })`）→ `setCartItems(data.items)` | **读整个购物车**，全文无 `cart_checkout`（`grep -c cart_checkout` = 0） | **本单改**：读快照 + `resolveCheckoutItems` |
| 2 | `frontend-mobile/src/pages/Checkout.jsx` 的 `BatchCheckout` 取数（`storage.getJSON('cart_checkout', storage.getJSON(getCartKey(), { items: [] }))`） | 读快照但**不校验时效**、不回流当前购物车行；快照过期会按旧条目结算 | **本单改**：`resolveCheckoutItems(cart.items, snapshot)` |
| 3 | `frontend-mobile/src/pages/Cart.jsx` `handleCheckout`（`storage.setJSON('cart_checkout', { items: selItems })`） | 只写 `items`，无 `selected_ids` / `cart_sig` | **本单改**：`buildCheckoutSnapshot(cartItems, [...selected])` |
| 4 | `frontend-mobile/src/pages-weapp/Checkout.jsx` 批量下单成功分支（移除已下单项 + `eventBus.emit('cartUpdated')` + `redirectTo` 评测页） | **不删快照**（H5 同名分支有 `storage.removeItem('cart_checkout')`） | **本单改**：同分支补 `storage.removeItem` |
| 5 | `frontend-mobile/src/utils/checkoutSelection.mjs` | **不存在** | **新增**（唯一判定） |
| 6 | `frontend-mobile/scripts/page-smoke/`（cart/checkout 相关 9 个 `*.test.jsx`） | 无任何用例断言「结算页只含勾选项」或 `cart_checkout` 形状 | **无被翻转断言**；本单新增用例，R4 证明既有 9 个未回归 |
| 7 | `docs/spec/ui/ui.md` §2.7 购物车页「下单校验」条 | 只写「已登录 → 选中乐器进入结算页」，**未写结算页取数口径** | **本单改**：补结算取数契约（含快照与过期规则） |
| 8 | `docs/cases/cart.md`「去结算（跨端导航）」节 | 只写导航路径与登录分流，未写「结算内容 = 勾选项」 | **本单改**：新增「批量结算取数（#3108）」节 + 验收项 |
| 9 | `docs/cases/cases.md` 购物车用例「4. 复选框选择」/「7. 费用明细」 | 只写「仅选中项计入合计」，未写结算页包含范围 | **本单改**：两处各补一句「结算页只包含勾选项」 |
| 10 | `docs/cases/h5-weapp-differences.md` | 无本缺陷条目（C5 是 #2299 物流费提示，已收敛） | **不新增条目**：本单方向是消除分叉（两端同一判定），不是登记可接受差异 |

**结论**：本单 = 新增 1 个纯函数模块 + 3 个页面接线（weapp 批量取数 / H5 批量取数 / 购物车写快照+weapp 清快照）+ 1 个渲染用例 + 1 个证据 runner + 3 份文档口径。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 取数实现：`frontend-mobile/src/pages-weapp/Checkout.jsx`（weapp 批量）、`frontend-mobile/src/pages/Checkout.jsx`（H5 批量）、`frontend-mobile/src/pages/Cart.jsx`（唯一写入方），逐条见 §0；
  2. 购物车键：`frontend-mobile/src/services/api.js` 的 `getCartKey()`（登录 → `cart_<sub>`，游客 → `cart`）；
  3. 规格权威：`docs/spec/ui/ui.md` §2.7、`docs/cases/cart.md`、`docs/cases/cases.md` 购物车流程；
  4. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`、`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`，`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`；`setup.js` 的 `beforeEach` 已把 `cart_user-1` 播种为 `[fixtures.cartItem]`、`cart_checkout` 为空；
  5. 夹具：`fixtures.cartItem`（`instrument_id: 'inst-1'`、`sn: 'SN-SMOKE-1'`、`pricing_v2.tiers` 7d@1000 / 30d@800 / ∞@600、`pricing_v2.deposit: 10000`）；本单新增第二件 = 同结构 + `instrument_id: 'inst-2'` / `sn: 'SN-SMOKE-2'` / `pricing_v2.deposit: 0`（**就地派生，不新增 fixtures.js 行**）。
- **金额期望值推演（供 R1 断言，避免硬编码拍脑袋）**：`rent_qty = 30` → 7×1000 + 23×800 = **25400**；item1 应付 = 25400 + 10000 = **35400 → `¥354.00`**；item2 应付 = 25400 + 0 = **25400 → `¥254.00`**；两件合计 = 60800 → `¥608.00`。故「只结算 inst-1」的判别断言 = 出现 `¥354.00` 且**不出现** `¥608.00`。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c "cart_checkout" frontend-mobile/src/pages-weapp/Checkout.jsx` = 0（修前：weapp 批量不读快照 —— 本缺陷的存在证明）；
  2. `grep -c "cart_checkout" frontend-mobile/src/pages/Checkout.jsx` = 2（读 + 成功后删）；
  3. `grep -c "storage.setJSON('cart_checkout', { items: selItems })" frontend-mobile/src/pages/Cart.jsx` = 1；
  4. `test ! -f frontend-mobile/src/utils/checkoutSelection.mjs`、`test ! -f frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`、`test ! -f scripts/verify-3108.sh`；
  5. `grep -rn "cart_checkout" frontend-mobile/scripts/page-smoke/` 仅命中 `checkout-batch-total-2436.test.jsx` 的 `CART_KEYS` 清理数组（无用例断言其语义）；
  6. `gh issue view 2450 --json state -q .state` = `OPEN` 且含 `type:batch`（Gate Scope 绑定有效）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 快照里的条目**不得**直接当结算行：必须回流到当前购物车行（改快照里的 `rent_qty`/价格不得影响结算金额）；
  2. 快照存在但指纹不匹配 → **整体退回全量**，禁止「交集结算」（少结算用户勾选外商品之外的任何部分都算部分结算缺陷）；
  3. 无快照（登录回跳 / 深链）→ 全量，**不得**变成「购物车为空」；
  4. 勾选 0 件时「去结算」保持 disabled（`grandTotal <= 0`，既有行为，不回退）；
  5. 不得为了适配本单改动既有 9 个 cart/checkout 用例（验收规则不得随实现一起改）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom 无真实页面栈**：`taro-stub` 的 `navigateTo` 是 noop，无法证明 weapp 真实跳转；R1 断言的是「写入的快照形状」和「结算页渲染出的条目/金额」，跳转路径由既有 `cart-item-nav-2963` 与 `docs/cases/cart.md` 口径承担。
  2. **vitest reporter 会给 token 行加前缀/缩进**：runner 采集 token 用「任意行内出现 `NAME=VALUE`」匹配，不锚定行首（沿用 `scripts/verify-3073.sh` 的 `log_token`）。
  3. **weapp 产物模板化**：`dist-weapp/pages-weapp/checkout/index.wxml` 只有 `<import>`/`<template>`，逻辑在编译产物 **JS**；R2 的探针落在 `dist-weapp` 全量 JS 的**签名窗口**（`cart_sig` 与 `selected_ids` 在 ≤240 字符窗口内共现），不用单关键字整文件 grep。
  4. **`npm run build:weapp` 需 Node 22** 且 Taro v4 有 filesystem cache：R2 先 `rm -rf dist-weapp` 再构建（沿用 `verify-3073.sh` 的 `node22_env` / `ensure_frontend_deps`）。
  5. **真机回归无法在本单机器内产生**：见 Out of Scope（不写成已完成，需要时由 `/review` 走 `scripts/ops-followup.sh`）。
- **检查模块选择**：`select-checks.sh --tags "bug,code:js,scope:mobile" --files <本单 Files>` → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`；`frontend-diag` 与 `diag-feasibility` 的触发条件（Console JS 报错 / 加 console 诊断）本单不适用（缺陷由静态取数分叉直接定位，且不新增任何 console 诊断），按 `SKIP:CHECK_NOT_SELECTED` 之外的口径登记为 **不适用**，不做诊断轮次。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | weapp 批量结算取数 | 整个购物车 | **翻转**：只取 `cart_checkout` 勾选项（回流当前购物车行） | 正文期望 1 |
| F2 | H5 批量结算取数 | `cart_checkout` 原样条目 | **翻转**：只取勾选项，且用当前购物车行（价格/租期不取快照旧值） | 正文期望 1 + 3 |
| F3 | 无快照 / 快照过期 | H5 无快照 → 全量；weapp 恒全量 | **保持**：无快照 → 全量；**快照过期（`cart_sig` 不匹配）→ 全量** | 登录回跳/深链兼容 + 正文期望 3（不得复用上次快照） |
| F4 | 勾选 0 件 | 「去结算」disabled（`grandTotal <= 0`），`handleCheckout` 内 `selItems.length === 0` 直接 return | **保持** | 正文期望 2（既有逻辑，本单不回退） |
| F5 | 下单成功清理 | H5：删 `cart_checkout` + 移除已下单项；weapp：只移除已下单项 | **翻转**：weapp 同 H5 一并删快照 | 正文期望 3 |
| F6 | 购物车勾选交互 / 合计 / 勾选框视觉 | 不变 | **保持** | 非本单目标（#2616 / #2834 / #2735 语义不回退） |
| F7 | 单件结算 `?id=` 路径 | 不读购物车 | **保持** | 非本单目标 |

- **被翻转的既有断言：无。** 既有 9 个 cart/checkout 用例断言的是勾选框视觉、批量合计标签、地址流、空态、条目导航、已租出标签，均不涉及结算页的取数来源；它们在「无快照」分支下行为不变，由 R4 证明。

### 3. 变更点（逐文件，含验证方式）

**B1 新增 `frontend-mobile/src/utils/checkoutSelection.mjs`**（纯函数，零依赖、无平台分支、无 React）：

```js
// #3108: 批量结算「勾选 → 结算」的唯一判定（H5 pages/Checkout.jsx 与
// weapp pages-weapp/Checkout.jsx 共用；写入方只有 pages/Cart.jsx）。
export const CHECKOUT_SNAPSHOT_KEY = 'cart_checkout'

export const itemKey = (item) => (item && (item.instrument_id || item.id)) || ''

// 全量购物车指纹：键 + 租期。价格/押金的 enrich 不改指纹。
export const cartSignature = (items) => (Array.isArray(items) ? items : [])
  .map((item) => `${itemKey(item)}:${(item && (item.rent_qty || item.days)) || 30}`)
  .sort()
  .join('|')

export function buildCheckoutSnapshot(cartItems, selectedIds) {
  const cart = Array.isArray(cartItems) ? cartItems : []
  const wanted = new Set((selectedIds || []).map(String))
  const selected = cart.filter((item) => wanted.has(itemKey(item)))
  return { v: 1, items: selected, selected_ids: selected.map(itemKey), cart_sig: cartSignature(cart) }
}

export function resolveCheckoutItems(cartItems, snapshot) {
  const cart = Array.isArray(cartItems) ? cartItems : []
  if (!snapshot || typeof snapshot !== 'object') return cart
  const raw = Array.isArray(snapshot.selected_ids) && snapshot.selected_ids.length
    ? snapshot.selected_ids
    : (Array.isArray(snapshot.items) ? snapshot.items.map(itemKey) : [])
  const ids = raw.map(String).filter(Boolean)
  if (ids.length === 0) return cart
  if (snapshot.cart_sig && snapshot.cart_sig !== cartSignature(cart)) return cart
  const wanted = new Set(ids)
  return cart.filter((item) => wanted.has(itemKey(item)))
}
```

验证：R1（`buildCheckoutSnapshot` / `resolveCheckoutItems` 的六种形态）+ R5。
**禁止**：平台判断、i18n、`storage` 访问（保持纯函数可在用例内直读）、`Date`/随机量。

**B2 `frontend-mobile/src/pages/Cart.jsx`（写入方，1 处）**：
- `handleCheckout` 的 `storage.setJSON('cart_checkout', { items: selItems })` → `storage.setJSON(CHECKOUT_SNAPSHOT_KEY, buildCheckoutSnapshot(cartItems, [...selected]))`；`selItems.length === 0` 的早退、登录分流、`nav('/checkout')` 均不变；
- 顶部增加 `import { CHECKOUT_SNAPSHOT_KEY, buildCheckoutSnapshot } from '../utils/checkoutSelection.mjs'`。
验证：R1（`SNAPSHOT_*`）。

**B3 `frontend-mobile/src/pages-weapp/Checkout.jsx`（`BatchCheckout`，2 处）**：
- 取数（`const data = storage.getJSON(getCartKey(), { items: [] })` 行）→
  `const cart = storage.getJSON(getCartKey(), { items: [] }) || { items: [] }` +
  `const snapshot = storage.getJSON(CHECKOUT_SNAPSHOT_KEY, null)` +
  `setCartItems(resolveCheckoutItems(cart.items, snapshot))`；
- 批量下单成功分支（移除已下单项 + `eventBus.emit('cartUpdated')` 之间）补 `storage.removeItem(CHECKOUT_SNAPSHOT_KEY)`；
- import 增加 resolver；订单 body（`items.map(...)`）与 `40310` 核身回跳、`cachePendingOrder` 逻辑不变。
验证：R1（`WEAPP_ROWS` / `TOTAL_SELECTED_ONLY`）+ R2（产物）。

**B4 `frontend-mobile/src/pages/Checkout.jsx`（`BatchCheckout`，1 处）**：
- 取数（`storage.getJSON('cart_checkout', storage.getJSON(getCartKey(), { items: [] }))` 行）→ 与 B3 同形态三行；
- 成功后既有的 `storage.removeItem('cart_checkout')` 改为 `storage.removeItem(CHECKOUT_SNAPSHOT_KEY)`（语义不变，键仍为 `cart_checkout`）。
验证：R1（`H5_ROWS` / `TOTAL_SELECTED_ONLY`）。

**B5 新增 `frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`**（jsdom 真实 `render(` + `fireEvent`）：
- 夹具：`cart = [fixtures.cartItem, { ...fixtures.cartItem, instrument_id: 'inst-2', sn: 'SN-SMOKE-2', pricing_v2: { ...fixtures.cartItem.pricing_v2, deposit: 0 } }]`，写入 `cart_user-1`；顾客 token（`customerToken()`）；`installFetchMock()` 已在 setup 安装；
- C1 购物车写入：渲染 `src/pages/Cart`（`MemoryRouter`），`fireEvent.click` 第 2 个 `data-testid="cart-select-hit"`（取消 inst-2），`fireEvent.click`「去结算」按钮 → 读 `localStorage.cart_checkout`：`items.length === 1`、`selected_ids == ['inst-1']`、`cart_sig == cartSignature(cart)`；
- C2 weapp 结算：把 `cart_checkout` 置为 `{ v:1, items:[item1], selected_ids:['inst-1'], cart_sig: cartSignature(cart) }`，渲染 `src/pages-weapp/Checkout`（URL `/weapp-checkout`）→ 文本含 `SN-SMOKE-1`、不含 `SN-SMOKE-2`、含 `¥354.00`、不含 `¥608.00`；
- C3 H5 结算：同 C2 夹具，渲染 `src/pages/Checkout`（URL `/checkout`）→ 同一组断言；
- C4 过期快照负例：`cart_sig` 置为「另一份购物车」的指纹 → 两端均渲染 **2 件**（`SN-SMOKE-2` 出现，金额 `¥608.00`）；
- C5 无快照兼容负例：删除 `cart_checkout` → 两端均渲染 **2 件**（登录回跳/深链口径）；
- C6 修前规则自证伪：用「忽略快照、直接取全量」的朴素实现跑同一夹具 → 断言得到 2 件（证明 C2/C3 的夹具能区分红绿，而不是恒定判绿）；
- 结束时通过 `process.stdout` 输出 §5 合同中的 token（每个 token 一次）。
验证：R1。

**B6 新增 `scripts/verify-3108.sh`**（`r1`–`r5`；`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3108`；末行 `verify_lib_finish 3108`；重命令经 `scripts/heavy-run.sh`；照 `scripts/verify-3073.sh` 结构，含 `node22_env` / `ensure_frontend_deps` / `log_token`）：
- `r1` vitest 单文件 + token 采集；`r2` `rm -rf dist-weapp` 后 Node 22 构建 + 产物签名窗口探针（`cart_sig` + `selected_ids`）+ 探针自证伪 + 原生标签 0 + 新增禁区类 0；`r3` 三份文档口径静态断言（只截取对应小节）；`r4` 既有 9 个 cart/checkout 用例回归 + 断言这 9 个文件未被本单改动；`r5` 5 个变更源文件 ESLint。
验证：R1–R5 各自产物。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 勾选→结算契约（写入 / weapp 渲染 / H5 渲染 / 过期负例 / 无快照兼容 / 修前规则自证伪；jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/utils/checkoutSelection.mjs`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` | `bash scripts/verify-3108.sh r1` | 顾客 token；购物车 2 件（inst-1 押金 10000 / inst-2 押金 0）；勾选 1 件 / 快照过期 / 无快照三态 | H5（jsdom，`@tarojs/components` → `taro-shim`）与 weapp 源实现（jsdom 直渲染 `pages-weapp/Checkout.jsx`） | `SNAPSHOT_ITEMS=1`、`SNAPSHOT_SELECTED_IDS=1`、`SNAPSHOT_SIG_MATCH=1`、`WEAPP_ROWS=1`、`H5_ROWS=1`、`EXCLUDED_SN_ABSENT=1`、`TOTAL_SELECTED_ONLY=1`、`STALE_FALLBACK_ROWS=2`、`NO_SNAPSHOT_ROWS=2`、`LEGACY_NAIVE_ROWS=2`、`VITEST_EXIT=0` | R1（`docs/evidence/3108/R1-render-selection.txt`） |
| R2 weapp 构建产物：唯一判定进了产物、原生标签 0、新增禁区类 0 | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/src/utils/checkoutSelection.mjs`、`dist-weapp` 编译产物 | `bash scripts/verify-3108.sh r2` | `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`；签名窗口探针 | weapp | `WEAPP_BUILD_EXIT=0`、`PRODUCT_RESOLVER=1`、`PROBE_SELFTEST=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0` | R2（`docs/evidence/3108/R2-weapp-artifact.txt`） |
| R3 规格口径：结算页只含勾选项 + 快照语义（`selected_ids` / `cart_sig` / 过期回退 / 成功后清理）+ 无快照兼容 | `docs/spec/ui/ui.md`、`docs/cases/cart.md`、`docs/cases/cases.md` | `bash scripts/verify-3108.sh r3` | 修后文档（内容锚定 §2.7「下单校验」、「去结算（跨端导航）」节、「4. 复选框选择」/「7. 费用明细」段） | 文档 | `DOCS_EXIT=0`、`UI_SELECTION_SPEC=1`、`CASE_SELECTION_SPEC=1`、`DOCS_CASE_CATALOG=1` | R3（`docs/evidence/3108/R3-docs.txt`） |
| R4 既有 cart/checkout 渲染用例回归（9 个文件全绿且未被本单改动） | `frontend-mobile/scripts/page-smoke/` 下 9 个既有用例（cart-checkbox-2616 / cart-empty-state-3073 / cart-header-2616 / cart-item-nav-2963 / cart-rented-out-label-2735 / checkout-address-save-2774 / checkout-batch-total-2436 / checkout-duplicate-address-2979 / checkout-notice-styles-3081） | `bash scripts/verify-3108.sh r4` | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染）+ weapp 源实现 | `CART_CHECKOUT_REGRESSION_FILES=9`、`CART_CHECKOUT_REGRESSION_EXIT=0`、`CART_CHECKOUT_REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3108/R4-cart-checkout-regression.txt`） |
| R5 变更文件 ESLint 无 `no-undef` | `frontend-mobile/src/utils/checkoutSelection.mjs`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` | `bash scripts/verify-3108.sh r5` | 修后 HEAD | H5 + weapp 共用源码 | `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | R5（`docs/evidence/3108/R5-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3108.sh r1 > docs/evidence/3108/R1-render-selection.txt` | `docs/evidence/3108/R1-render-selection.txt` | exit 0；首行 provenance；含 `SNAPSHOT_ITEMS=1`、`SNAPSHOT_SELECTED_IDS=1`、`SNAPSHOT_SIG_MATCH=1`、`WEAPP_ROWS=1`、`H5_ROWS=1`、`EXCLUDED_SN_ABSENT=1`、`TOTAL_SELECTED_ONLY=1`、`STALE_FALLBACK_ROWS=2`、`NO_SNAPSHOT_ROWS=2`、`LEGACY_NAIVE_ROWS=2`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 回退到修前 weapp 取数（整购物车）→ `WEAPP_ROWS` 变 2 且 `EXCLUDED_SN_ABSENT` 变 0、`TOTAL_SELECTED_ONLY` 变 0；H5 不回填当前购物车行 → 改快照内 `rent_qty` 后金额不随之变化，`TOTAL_SELECTED_ONLY` 变 0；把过期快照当有效 → `STALE_FALLBACK_ROWS` 变 1；把无快照当空车 → `NO_SNAPSHOT_ROWS` 变 0；`resolveCheckoutItems` 退化为「恒返回全量」→ `WEAPP_ROWS` 变 2 且 `LEGACY_NAIVE_ROWS` 与 `WEAPP_ROWS` 相等（自证伪失效）；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3108.sh r2 > docs/evidence/3108/R2-weapp-artifact.txt` | `docs/evidence/3108/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_RESOLVER=1`、`PROBE_SELFTEST=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | `build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；resolver 未进产物（例如 import 被裁）→ `PRODUCT_RESOLVER` 变 0；探针退化为单关键字整文件 grep（恒真）→ `PROBE_SELFTEST` 变 0；新增原生交互/媒体标签 → `NATIVE_HTML_TAGS` 大于 0；新增禁区类（`space-y-*` / `w-1/2` / `text-[..]` / `hover:` / `bg-zinc-50/80`）→ `FORBIDDEN_CLASS_ADDED` 大于 0 | dev |
| R3 | `bash scripts/verify-3108.sh r3 > docs/evidence/3108/R3-docs.txt` | `docs/evidence/3108/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_SELECTION_SPEC=1`、`CASE_SELECTION_SPEC=1`、`DOCS_CASE_CATALOG=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | `docs/spec/ui/ui.md` §2.7 未写结算取数契约 → `UI_SELECTION_SPEC` 变 0；`docs/cases/cart.md` 未写「批量结算取数」节 → `CASE_SELECTION_SPEC` 变 0；`docs/cases/cases.md` 两处未补「结算页只包含勾选项」→ `DOCS_CASE_CATALOG` 变 0 | dev |
| R4 | `bash scripts/verify-3108.sh r4 > docs/evidence/3108/R4-cart-checkout-regression.txt` | `docs/evidence/3108/R4-cart-checkout-regression.txt` | exit 0；首行 provenance；含 `CART_CHECKOUT_REGRESSION_FILES=9`、`CART_CHECKOUT_REGRESSION_EXIT=0`、`CART_CHECKOUT_REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一用例失败 → `CART_CHECKOUT_REGRESSION_EXIT` 非 0；改动这 9 个既有用例之一以适配本单 → `CART_CHECKOUT_REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个用例文件 → `CART_CHECKOUT_REGRESSION_FILES` 小于 9 | dev |
| R5 | `bash scripts/verify-3108.sh r5 > docs/evidence/3108/R5-eslint.txt` | `docs/evidence/3108/R5-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 漏 import `resolveCheckoutItems` / `CHECKOUT_SNAPSHOT_KEY` → `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；只 lint 部分文件 → 产物缺少文件路径行（按文件计数断言） | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`；`cart_user-1 = { items:[item1, item2] }`（item1 = `fixtures.cartItem`；item2 = 同结构 + `instrument_id:'inst-2'`、`sn:'SN-SMOKE-2'`、`pricing_v2.deposit:0`）；C2/C3 另置 `cart_checkout = {v:1, items:[item1], selected_ids:['inst-1'], cart_sig: cartSignature(cart)}`；C4 用另一份购物车指纹；C5 删除该键 | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-selection-3108.test.jsx`（包装于 `scripts/verify-3108.sh r1`） | `docs/evidence/3108/R1-render-selection.txt` | C1 写入的快照 `items` 恰 1 条、`selected_ids` 恰 `['inst-1']`、`cart_sig` 等于 `cartSignature(cart)`；C2/C3 渲染文本含 `SN-SMOKE-1` 1 次、含 `SN-SMOKE-2` 0 次、含 `¥354.00`、不含 `¥608.00`；C4/C5 两端各渲染 2 条（`SN-SMOKE-2` 1 次 + `¥608.00`）；C6 朴素实现（忽略快照）在同一夹具下得 2 条 | weapp 页仍读整购物车 → C2 出现 `SN-SMOKE-2` 且 `¥608.00`；H5 直接用快照旧条目（改 `rent_qty` 后金额不变）→ `¥354.00` 不出现；过期快照被当有效 → C4 只剩 1 条；无快照被当空车 → C5 渲染「购物车为空」 |
| R2 | fix commit 的 `pages-weapp/Checkout.jsx` + `Cart.jsx` + `utils/checkoutSelection.mjs` + `rm -rf dist-weapp` 后重建的产物 | `cd frontend-mobile && npm run build:weapp`（Node 22）后由 `scripts/verify-3108.sh r2` 做签名窗口探针 | `docs/evidence/3108/R2-weapp-artifact.txt` | `dist-weapp` 内存在 ≤240 字符窗口同时含 `cart_sig` 与 `selected_ids`（唯一判定进了 weapp 产物）；非 `base.wxml` 的 wxml 中原生 HTML 标签 0；fix commit 新增行禁区类 0；探针自证：把窗口截断掉其中一项则不命中 | 探针写成整文件单关键字 grep（恒真）→ `PROBE_SELFTEST` 变 0；resolver 被平台分支裁掉 → `PRODUCT_RESOLVER` 变 0 |
| R3 | 修后 `docs/spec/ui/ui.md`（§2.7「下单校验」条）、`docs/cases/cart.md`（「去结算（跨端导航）」后新增「批量结算取数（#3108）」节 + 「## 验收」补项）、`docs/cases/cases.md`（「4. 复选框选择」与「7. 费用明细」各一句） | `bash scripts/verify-3108.sh r3` | `docs/evidence/3108/R3-docs.txt` | ui.md 该条含「结算页只包含勾选项」与 `cart_checkout`；cart.md 新节含 `selected_ids`、`cart_sig`、过期回退全量、成功后清理、无快照回退全量；cases.md 两处含「结算页只包含勾选项」 | 只改一份文档 → 对应 token 为 0；把过期规则写成「交集结算」→ 静态断言（必须出现「整体退回全量」）失配 |
| R4 | fix commit 的 9 个既有 cart/checkout 用例（未改动） | `bash scripts/verify-3108.sh r4`（一次 vitest 跑 9 个文件） | `docs/evidence/3108/R4-cart-checkout-regression.txt` | 9 个文件均 exit 0；`git diff --name-only <fix>^ <fix>` 不含这 9 个文件 | 改动既有用例以适配本单 → `CART_CHECKOUT_REGRESSION_UNCHANGED` 变 0 |
| R5 | fix commit 的 5 个变更源文件 | `bash scripts/verify-3108.sh r5` | `docs/evidence/3108/R5-eslint.txt` | `eslint` 对 5 个文件 exit 0 且 `no-undef` 计数 0；产物列出 5 个文件路径 | 漏 import → `LINT_NO_UNDEF` 大于 0 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3108`）；`dirty=true` 视为证据无效（必须在 fix commit 后的干净树重跑）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3108` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r3 → r5 → r4 → r1 → r2`（r2 最慢且 `verify_lib_finish` 对账全部行），再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：取数语义只由 R1 承担；weapp 产物存活只由 R2；规格口径只由 R3；回归只由 R4；lint 只由 R5。禁止用「构建通过」「源码里 grep 到 cart_checkout」替代 R1。
- **用户面语义**：断言对象是**渲染出来的条目（识别码）与应付合计金额**，不是源码里的变量名；金额期望由 §1 的阶梯推演得出（`¥354.00` / `¥608.00`）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3108/R1-render-selection.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3108/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3108/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3108/R4-cart-checkout-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3108/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3108/pre-ready-3108.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3108/evidence.json`：`schema_version=1`、`issue=3108`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(` + `fireEvent`：购物车写入快照、两端批量结算渲染、过期/无快照负例、修前规则自证伪 |
| R2 | static | weapp 构建产物签名窗口探针 + 原生标签/禁区类扫描（由 D6 的 Owner 豁免承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 9 个 jsdom 渲染用例回归 |
| R5 | static | ESLint 静态断言（非 UI 行） |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定 = `frontend-mobile/src/utils/checkoutSelection.mjs`**（`itemKey` / `cartSignature` / `buildCheckoutSnapshot` / `resolveCheckoutItems`）；两端与写入方只 import，禁止各写一份 | Architect（同语义单一 owner；先例 `utils/addressFlow.mjs` #2774） |
| D2 | **快照 = 勾选意图，不是结算行来源**：结算页必须把 `selected_ids` 回流到**当前购物车行**（价格/租期取现值），禁止直接使用快照内的条目副本 | Architect（否则改租期/改价后仍按旧值结算） |
| D3 | **过期规则 = 整体退回全量**：`cart_sig` 存在且不匹配 → 全量；**禁止交集结算**（部分结算比全量更危险） | Architect（正文期望 3「不得复用上次快照」） |
| D4 | **无快照 → 全量**：登录回跳（`post_auth_redirect=/checkout`）、深链、历史链接均无快照；该分支同时是既有 9 个用例保持全绿的前提 | Architect + R4 |
| D5 | **成功后清理**：两副本在批量下单成功后都删 `cart_checkout`（weapp 补齐）；不清理「返回购物车/取消支付」（快照在下一次「去结算」被覆盖，且过期规则已挡住复用） | Architect（正文期望 3 的两条可验证路径；避免在支付链路新增副作用） |
| D6 | **UI static exemption（Owner 复核）**：R2/R3/R5 断言的是构建产物/文档/静态检查（`evidence_type: static`），不适用 `render(` 形状要求；R1 是唯一行为级 `render(` 证据。selector 告警 `WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP dropped=...`（`api-path-check` / `fn-contract-check` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough`）本单不适用：无新增控件/交互、无多 section/locale/export、无富文本、无 API 变更；已在此显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D7 | **口径权威**：`historical_baseline` = 修前（weapp 恒全量、H5 直接用快照副本）；`target_semantics` = 修后（勾选项回流当前购物车行 + 指纹过期回退全量）。只允许 target 口径进入 R1 正向断言，历史基线仅用于 C6 自证伪 | 本计划锁定（避免两套口径混用） |
| D8 | **不改既有 9 个用例**：任何为适配实现而修改用例的行为判红（`CART_CHECKOUT_REGRESSION_UNCHANGED` 失配） | 验收规则独立性（review Step 6.5） |
| D9 | **记录非本机状态**：本计划不写入任何单机路径/私有脚本；基线 commit 与内容锚点均可由 `git show` 复现 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |

### 11. Out of Scope

- 不改购物车勾选交互、勾选框视觉、合计计算、批量删除、已租出禁用（#1659 / #2616 / #2735 / #2042 语义不回退）。
- 不改单件结算 `?id=` 路径（不读购物车，与本缺陷无关）。
- 不改后端批量下单接口/参数/权限（服务端已按提交的 `items` 建单，本缺陷纯前端取数）。
- 不新增控件、不新增 i18n 键、不改文案。
- `docs/cases/h5-weapp-differences.md` **不新增条目**：本单方向是消除 H5/weapp 取数分叉（两端同一判定），不是登记新的可接受差异。
- **真机回执不作为矩阵行**：本单机器无法产生 weapp 真机证据。若 Owner 需要真机复核（勾选 1 件 → 结算页 1 件），由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3108` 生成 `[Ops-Followup of #3108]`（仅 `waitForConfirm`，无 `status:*`，不进流水线），不得写成本单已完成。
- 不跑全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）。

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| weapp 勾选 1 件 → 结算页仍 2 件 | 购物车勾选后点「去结算」（weapp） | weapp `BatchCheckout` 读 `getCartKey()` 整购物车，从不读 `cart_checkout` | 无任何用例断言「结算页条目 = 勾选项」；#2436 只断言合计标签文案 | `pages/Checkout.jsx` 与 `pages-weapp/Checkout.jsx` 是两份独立实现，取数口径各自漂移 | 前端取数层（新增共享纯函数 + 两端接线） | C2（修后 1 件）/ C6（修前规则得 2 件） | 单一判定模块 + R1 渲染断言 + R3 文档口径 |
| 勾选 2 件 → 结算 2 件（看似正常） | 同上 | 同上（整购物车恰为 2 件，掩盖缺陷） | 未覆盖「勾选数 < 购物车数」的判别性夹具 | 同族：任何「选择集 → 下游取数」的页面（批量删除已正确，结算未复用） | 同上 | C2 夹具必须让勾选数 ≠ 购物车数 | 夹具设计规则写入本计划 §1 与用例注释 |
| 结算页按旧价格/旧租期计价 | 点「去结算」后改租期或价格（另一标签页/返回重进） | 快照存条目副本，结算页直接使用 | 无用例断言「改租期后金额随之变化」 | H5 单件结算不读购物车（不受影响）；weapp 批量受影响 | 前端取数层（回流当前购物车行） | R1 的 `TOTAL_SELECTED_ONLY` + D2 | 快照只存 `selected_ids` 语义 + 指纹 |
| 上次结算的旧快照被复用 | 登录回跳 / 深链直接进 `/checkout` | 快照只在成功下单后删除，无时效校验 | 无「过期快照」负例 | 任何依赖 localStorage 跨页传参的流程（`cart_checkout` / `post_auth_redirect`） | 前端取数层（`cart_sig` 指纹） | C4（过期 → 2 件） | 指纹规则 + R3 文档口径 |
| 无快照时结算页变空车 | 未登录点「去结算」→ 登录回跳 | 若把快照当唯一来源，回跳路径无快照 | 既有 9 个用例正是「无快照」态，但没人把它写成契约 | 登录分流（`post_auth_redirect`）与结算取数耦合 | 前端取数层（无快照回退全量） | C5（无快照 → 2 件）+ R4 | D4 决策 + 文档显式口径 |
| weapp 下单成功后购物车快照残留 | 批量下单成功 | weapp 分支未删 `cart_checkout` | 无用例断言下单后的清理 | H5 已删（同一语义两副本不一致） | 前端成功分支 | R1 C1 + 文档 F5 | 两副本同分支对齐 + R3 |
| 两端行为不一致被当成「可接受差异」 | 只有一端修复 | 无共享判定，缺陷被登记为差异而非修复 | `docs/cases/h5-weapp-differences.md` 未覆盖，review 无判据 | 所有 `pages-*` 双副本页面 | 共享模块 | R1 同一夹具跑两端 | 先判定「真分歧」再决定收敛方向（本单：收敛） |
| 未来新增第三处取数点再次分叉 | 新增结算入口 | 判定可被复制 | 无用例禁止第二套实现 | `grep -rn "cart_checkout"` 只允许命中唯一模块 + 写入方 + 两端消费 | 架构约束 | R3 文档 + review 清单 | D1（唯一判定）+ 文档写明「禁止各写一份」 |

### Files（变更文件清单）

- `frontend-mobile/src/utils/checkoutSelection.mjs`（新增：唯一判定纯函数）
- `frontend-mobile/src/pages/Cart.jsx`（写入快照：`buildCheckoutSnapshot`）
- `frontend-mobile/src/pages/Checkout.jsx`（H5 批量取数：`resolveCheckoutItems`）
- `frontend-mobile/src/pages-weapp/Checkout.jsx`（weapp 批量取数：`resolveCheckoutItems` + 成功后删快照）
- `frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`（新增：R1 渲染契约）
- `scripts/verify-3108.sh`（新增：`r1`–`r5` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.7 购物车页「下单校验」条补结算取数契约）
- `docs/cases/cart.md`（新增「批量结算取数（#3108）」节 + 「## 验收」补项）
- `docs/cases/cases.md`（「4. 复选框选择」与「7. 费用明细」各补一句）
- `docs/evidence/3108/plan.md`（本计划存档）
- `docs/evidence/3108/R1-render-selection.txt`
- `docs/evidence/3108/R2-weapp-artifact.txt`
- `docs/evidence/3108/R3-docs.txt`
- `docs/evidence/3108/R4-cart-checkout-regression.txt`
- `docs/evidence/3108/R5-eslint.txt`
- `docs/evidence/3108/evidence.json`
- `docs/evidence/3108/changed-files.txt`
- `docs/evidence/3108/work-summary.md`
- `docs/evidence/3108/pre-ready-3108.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3108.sh r1`（渲染契约）/ `r2`（weapp 产物）/ `r3`（文档口径）/ `r4`（既有 9 用例回归）/ `r5`（ESLint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3108 --summary-file docs/evidence/3108/work-summary.md --changed-files docs/evidence/3108/changed-files.txt --evidence-file docs/evidence/3108/evidence.json --report docs/evidence/3108/pre-ready-3108.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行一次。
- 前端 lint：`cd frontend-mobile && npx eslint <5 个变更源文件>`（包在 `r5` 内）。

### Workload

- Size: L
- Basis: 9 个交付文件（5 个产品源文件：1 新增纯函数模块 + 3 个页面接线 + 1 个渲染用例；3 份文档；1 个证据 runner）+ 5 条证据行（含 1 次 weapp 构建，属本单必要证据）；无后端、无 migration、无 API 契约、无 DB、无跨仓依赖。产品实现面是「1 个模块 + 3 处接线」的单一缺陷修复，不存在可独立交付的切片，故不拆分（拆分只会把同一判定拆成两份计划，反而制造 D1 要防的分叉）。
- Confidence: high（缺陷与取数分叉静态可定位；jsdom 渲染桩、weapp 产物探针、verify runner 三条路径均有同仓先例 #3073 / #3081 / #2964）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.7 购物车页「下单校验」条 | 「已登录 → 选中乐器进入结算页，调用批量下单 API」 | 追加「批量结算取数（#3108）」：结算页只包含勾选项；快照 `cart_checkout` 由购物车页写入（`selected_ids` + `cart_sig`），结算页用当前购物车行还原；`cart_sig` 不匹配 → 整体退回全量；无快照（登录回跳/深链）→ 全量；下单成功后删除；H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 共用 `frontend-mobile/src/utils/checkoutSelection.mjs` | 与实现冲突：旧口径没有取数来源，导致 weapp 复刻「整购物车结算」时无从判据（本缺陷直接成因） |
| `docs/cases/cart.md`「去结算（跨端导航）」节 | 只写导航路径与登录分流 | 新增「批量结算取数（#3108）」小节（勾选集语义 / 指纹过期规则 / 无快照回退 / 成功后清理），并在「## 验收」补两条（只结算勾选项；过期快照不被复用） | 用例文档缺少该业务承诺，测试与审计都无判据 |
| `docs/cases/cases.md` 购物车流程「4. 复选框选择」与「7. 费用明细」 | 只写「仅选中项计入合计」 | 各补一句「结算页只包含勾选项（含跨端一致要求）」 | 产品用例与实现口径对齐（用户可感知的承诺） |

*Model: DeepSeek V4.1 Flash 1017*

