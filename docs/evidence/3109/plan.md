## Accepted Plan (Rev 1)

Issue: #3109 — [Bug] 购物车 useDidShow 重选全部条目：已租出乐器被计入合计（勾选框显示未选）
Checks-Index: v1
Tags: bug, code:js, scope:mobile

> **Architect 裁定摘要（只读核对 `origin/develop` @ `cc1d6ef94`）**
>
> 1. **根因唯一且已定位到具体行**：`frontend-mobile/src/pages/Cart.jsx` 有两类「选中集合派生」入口，只有一处过滤库存状态：
>    - `useDidShow`（`:155-159`）→ `setSelected(new Set(data.items.map(i => getItemId(i))))`，**不过滤** `stock_status`；
>    - 挂载 effect（`:129-133`）与登录合并分支（`:147`）同样**不过滤**；
>    - 真正剔除已租出条目的库存检查 effect（`:191-227`，依赖数组 `[]`）**只在挂载时执行一次**，再次显示不会重跑。
>    结果就是正文描述的现象：已租出条目重新进入 `selected`，`grandTotal`（`:272-288`）与「网点小计」（`:449-457`）把它计入，而勾选框按 `rentedOut` 渲染为空灰框（`:501`）且点击被禁用（`:488`）——用户看到「未选」却无法取消，金额已计入。
> 2. **同一缺陷还有两个伴生面（本单同批收敛，均为同源入口，不是范围扩张）**：
>    - **挂载瞬时窗口**：挂载 effect 先把**全部**条目设为选中，再等异步库存检查剔除；在此之前「合计 / 删除所选(N)」会把已租出条目计入（首屏可见）。
>    - **「删除所选(N)」口径错了**：`:300-311` 以 `selected` 为删除范围。已租出条目虽显示为空框却曾被塞进 `selected`，因此「删除所选」会连带删除用户从未勾选的已租出条目。收敛后它只作用于可勾选条目；单行「删除」（`:531`）对已租出条目仍然可用，**用户能力无损失**。
>    - **再次显示不刷新库存**：`stock_status` 只在挂载时查询。用户离开购物车期间乐器被他人租走，返回后仍按旧的 `available` 显示并计入合计（与 #1659「已租出不可选、不计入」承诺相悖）。
> 3. **唯一判定 = 一个谓词「可勾选 = `!isRentedOut(item)`」**，由 `selectableIds()` 在所有选中集合派生点复用（挂载 / 合并 / 再次显示）。`isRentedOut` 已是既有勾选框/覆盖标签的判定（`ui.md` §2.7 #2735 / #2616 同源要求），本单只是把它从「组件内函数」提到模块作用域并**禁止各入口各写一份**。
> 4. **不在聚合处再加冗余守卫**：`selected` 收敛为「只含可勾选条目」后，合计天然正确；再在 `grandTotal` 里加 `!isRentedOut` 判断是**不可达代码**（修复后没有任何路径能把已租出条目放进 `selected`），会违反 review Step 3.5「新逻辑必须可达」。
> 5. **不新增控件、不改文案、不改视觉**：#2616 勾选框三态、#2735「已被租出」标签、#2834 热区、#2963 条目点击、#2962 身份阻断、#2042 批量删除全部不回退。
> 6. **证据形态**：R1 = weapp 形态（platform mock 取 `index.weapp` + `Taro.__fireDidShow()` 模拟 `onShow`）的 jsdom 真实 `render(` + `fireEvent`，覆盖「已租出不计入」「再次显示刷新库存」「全可租回归」「修前规则自证伪」；R2 = H5 形态（真实 `src/platform/browser.js` 的 `useDidShow`）以 `visibilitychange` / `pageshow(persisted)` 驱动同一断言 + 两处监听的静态断言；R3 = 既有 6 个 cart 用例回归且文件未被改动；R4 = `docs/cases/cart.md` 口径 + 变更源文件 ESLint。
> 7. **零后端、零 API、零 DB、零 migration、零 i18n 键、零新增控件**。

### 0. 现状判定（逐条，`origin/develop` @ `cc1d6ef94`）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `Cart.jsx` 的 `useDidShow`（`setSelected(new Set(data.items.map(i => getItemId(i))))`） | 再次显示时把 storage 里**全部**条目设为选中，不过滤 `stock_status` | **本单改**：`setSelected(selectableIds(data.items))` |
| 2 | `Cart.jsx` 挂载 effect 的首个选中集合（同上一行形态） | 同缺陷（首屏瞬时窗口：合计/删除所选先包含已租出，异步检查后才剔除） | **本单改**：`selectableIds(data.items)` |
| 3 | `Cart.jsx` 登录合并分支的选中集合（`setSelected(new Set(merged.map(...)))`） | 同缺陷 | **本单改**：`selectableIds(merged)` |
| 4 | `Cart.jsx` 库存检查 effect（`useEffect(() => { checkStockStatus() }, [])`） | 依赖 `[]`：只在挂载执行，再次显示不重跑 | **本单改**：提取 `refreshStockStatus`（`useCallback` + 单飞 ref），挂载 effect 与 `useDidShow` 都调用 |
| 5 | `Cart.jsx` 的 `getItemId` / `isRentedOut`（组件内 `const`） | 每次 render 重建；只能在组件内用 | **本单改**：提到模块作用域（同一实现），新增 `selectableIds` |
| 6 | `Cart.jsx` 的 `toggleSelect`（`if (item && isRentedOut(item)) return prev`） | 已正确拒绝已租出条目 | **保持** |
| 7 | `Cart.jsx` 的 `grandTotal` / 分组小计（`if (!selected.has(getItemId(item))) return`） | 只按 `selected` 聚合 | **保持**（`selected` 收敛后天然正确；不加不可达守卫，见裁定 4） |
| 8 | `Cart.jsx` 的 `handleCheckout`（`selItems = cartItems.filter(item => selected.has(...) && !isRentedOut(item))`） | 已过滤已租出 | **保持**（#3108 的结算快照改造另单，本单不动该段） |
| 9 | `Cart.jsx` 的 `handleBatchDelete`（以 `selected` 为删除范围）/ 单行「删除」（`:531`） | 批量删除曾被已租出条目污染；单行删除对已租出可用 | **行为随之收敛**：批量删除只作用于可勾选条目（单行删除保留，能力无损失） |
| 10 | `frontend-mobile/src/platform/browser.js` 的 `useDidShow`（`pageshow` + `persisted` / `visibilitychange` + `run()`） | H5 再次显示 = 挂载 + bfcache 返回 + 标签页切回 | **保持**（本单用它作为 H5 触发器，R2 断言其行为） |
| 11 | `frontend-mobile/src/platform/index.weapp.js` 的 `export const useDidShow = Taro.useDidShow` | weapp 再次显示 = 页面 `onShow` | **保持**（R1 用 `scripts/page-smoke/taro-stub.js` 的 `Taro.__fireDidShow()` 驱动） |
| 12 | `docs/cases/cart.md` §已租出乐器（#1659）：「购物车**挂载时**逐个查询…从选中集合剔除」 | 口径只写挂载时，与「再次显示」现实不符（该口径正是缺陷被当成"已实现"的原因） | **本单改**：补「再次显示（`useDidShow`）同样重查 + 选中集合只含可租条目 + 合计/网点小计/删除所选同口径」 |
| 13 | `frontend-mobile/scripts/page-smoke/` 的 cart 用例（`cart-checkbox-2616` / `cart-rented-out-label-2735` / `cart-header-2616` / `cart-item-nav-2963` / `cart-empty-state-3073` / `staff-cart-2962`） | `grep -rn "__fireDidShow" scripts/page-smoke/*.jsx` 只命中 `home-sort.test.jsx`；**无任何用例断言购物车再次显示的选中集合** | **不改**（R3 证明 6 个文件全绿且未被本单改动）；新增用例见 B2/B3 |
| 14 | `docs/spec/ui/ui.md` §2.7（#1659 勾选框禁用 / #2735 覆盖标签 / #2616 三态） | 已写「已租出禁用、点击不得改变选择」，与本单期望一致 | **不改核心文档**（实现向文档收敛；见「Core Update」节） |

**结论**：本单 = `Cart.jsx` 一个文件的判定收敛（`selectableIds` + 再次显示重查库存）+ 2 个渲染用例（weapp 形态 / H5 形态）+ 1 个证据 runner + 1 份用例文档口径。无后端、无 API、无 migration。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 实现：`frontend-mobile/src/pages/Cart.jsx`（逐条见 §0）、`frontend-mobile/src/platform/browser.js`、`frontend-mobile/src/platform/index.weapp.js`；
  2. 规格权威（只读核对，不改）：`docs/spec/ui/ui.md` §2.7（#1659 / #2616 / #2735 / #2042 / #2962 / #2963 / #3073 条目）、`docs/cases/cart.md` §已租出乐器（#1659）、`docs/cases/cases.md` 购物车「4. 复选框选择 / 7. 费用明细」；
  3. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`；`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,mock-platform.js,fixtures.js,taro-stub.js}`；
  4. 夹具：`fixtures.cartItem`（`instrument_id: 'inst-1'`、`sn: 'SN-SMOKE-1'`、`daily_rent: 1000`、`deposit: 10000`、`rent_qty: 30`、`pricing_v2.tiers` = 7d@1000 / 30d@800 / ∞@600、`stock_status: 'available'`）；已租出变体 = 同结构 + `instrument_id: 'inst-2'` / `sn: 'SN-SMOKE-2'` / `stock_status: 'rented'`（**就地派生，不新增 fixtures 行**，沿用 #2616 / #2735 / #2963 写法）；
  5. 再次显示触发器：weapp = `Taro.__fireDidShow()`（`taro-stub.js` 的 `didShowCallbacks` 注册表，#2993 为测试保留）；H5 = `document` 的 `visibilitychange`（`document.visibilityState === 'visible'`）/ `window` 的 `pageshow`（`event.persisted === true`）。
- **金额期望值推演（供 R1/R2 断言，避免拍脑袋）**：`rent_qty = 30` → `7 × 1000 + 23 × 800 = 25400` 分；单件应付 = `25400 + 10000 = 35400` 分 → **`¥354.00`**；两件都计入 = `70800` 分 → **`¥708.00`**。因此判别断言是整数 token：`35400` / `70800`。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c "setSelected(new Set(data.items.map(i => getItemId(i))))" frontend-mobile/src/pages/Cart.jsx` = 1（`useDidShow` 无过滤 —— 缺陷存在证明）；
  2. `grep -c "useEffect(() => {" -A0` 无关；改为内容锚定：库存检查 effect 的收尾为 `}, [])`，且 `checkStockStatus` 全文只出现 2 次（定义 1 + 调用 1）；
  3. `grep -c "isRentedOut" frontend-mobile/src/pages/Cart.jsx` ≥ 4（定义 + 勾选禁用 + 覆盖标签 + toggle 守卫）；
  4. `test ! -f frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx`、`test ! -f frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx`、`test ! -f scripts/verify-3109.sh`；
  5. `grep -rn "__fireDidShow" frontend-mobile/scripts/page-smoke/` 仅命中 `home-sort.test.jsx`（无既有断言固化缺陷行为 → 「被翻转的既有断言」为空）；
  6. `gh issue view 2450 --json state,labels` = `OPEN` + 含 `type:batch`（Gate Scope 绑定有效）。
- **损坏输入拒绝规则（负例设计依据）**
  1. `stock_status` 缺失 / `undefined` / `null` → 视为**可勾选**（尚未查询过，不能凭缺失禁用；由库存刷新细化），**不得**把「未知」当「已租出」；
  2. `stock_status: 'rented' | 'sold' | ...`（任何 `!== 'available'` 的已定义值）→ 一律不可勾选、不计入合计；
  3. 再次显示后库存查询**失败**（网络错误）→ 保留既有 `stock_status`（禁止把失败当 available 覆盖，`catch {}` 保持原语义）；
  4. 全部条目都被租出 → `grandTotal = 0`、「去结算」保持 disabled（既有分支，不回退），头部「删除所选(N)」不出现；
  5. 不得为适配本单改动既有 6 个 cart 用例（验收规则独立性，R3 断言文件未被改动）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom 无真实页面栈**：weapp 的 `onShow` 由 `Taro.__fireDidShow()` 模拟（`taro-stub` 的注册表），不是真机生命周期；真机验证见 Out of Scope（不写成已完成）。
  2. **weapp 形态需模块级 mock**：`useDidShow` 在模块导入期决定（`platform/index.js` 按 `TARO_ENV` 分支），因此 weapp 形态用例必须 `vi.mock('../../src/platform')` 取 `index.weapp`（沿用 `cart-item-nav-2963` / `cart-header-2616` 写法），H5 形态用例**不 mock**（走真实 `browser.js`）。
  3. **vitest reporter 会给 token 行加前缀/缩进**：runner 用「整行 `NAME=<int>`」采集（`log_token` 锚定，沿用 `verify-3105.sh`），不用宽松 grep——否则失败报告里的源码片段会被误判为 token。
  4. **`frontend-mobile` 依赖需 Node 22**：runner 复用 `node22_env` / `ensure_frontend_deps`（干净 worktree 无 `node_modules` 时软链主工作树），缺失基础设施显式判红（不 skip 过绿）。
  5. **`npm run smoke` 是全量**：本单只跑点名文件（行级），全量由 Gate-Board #2450 承担（P20 禁止本地全量痕迹）。
- **检查模块选择**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug" --files "frontend-mobile/src/pages/Cart.jsx,frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx,frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx" --list` → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`，并输出 `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`。本单对其中两项的适用性登记为**不适用**（不静默忽略）：
  - `frontend-diag`：缺陷由静态状态机定位（选中集合派生点 + 依赖数组），不需要 Console 诊断轮次，也不新增任何 `console.*`；
  - `api-path-check`：无新增/修改 API 调用（`GET /api/public/instruments/:id` 既有路由不变）。
  - 未识别标签告警：selector 未输出 `WARN:CHECK_UNKNOWN_TAG`（`bug` 为已知标签）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 再次显示（weapp `useDidShow` / H5 `visibilitychange`·`pageshow`）的选中集合 | storage 全部条目 | **翻转**：只含可勾选（`!isRentedOut`）条目 | 正文期望「已租出条目不得进入 selected」 |
| F2 | 挂载首屏的选中集合 | 全部条目（异步检查后剔除） | **翻转**：挂载即只含可勾选条目（消除瞬时错误合计） | 正文「勾选框显示与合计口径一致」 |
| F3 | 库存检查执行时机 | 仅挂载一次（`[]`） | **翻转**：挂载 + 每次再次显示都重查（单飞，避免并发重复请求） | 正文「要么重跑库存清理 effect」+ #1659 展示当前可用性 |
| F4 | 「删除所选(N)」范围 | 曾包含已租出条目（显示为空框） | **翻转**：只含可勾选条目（单行「删除」仍可删已租出条目） | 口径一致性；#2042 语义不回退 |
| F5 | 已租出勾选框视觉 / 「已被租出」标签 / 热区 / 条目点击 / 身份阻断 | 既有 | **保持** | #2616 / #2735 / #2834 / #2963 / #2962 |
| F6 | 「去结算」过滤（`selItems = ... && !isRentedOut`）与 disabled 语义（`grandTotal <= 0`） | 既有 | **保持** | 本单不回退；结算快照改造属 #3108 |

- **被翻转的既有断言：无。** 证据：`grep -rn "__fireDidShow" frontend-mobile/scripts/page-smoke/` 只命中 `home-sort.test.jsx`（首页列表），6 个既有 cart 用例均不断言「再次显示后的选中集合/合计」，也不断言「删除所选包含已租出条目」；它们在「全可租」或「挂载后已刷新」状态下行为不变，由 R3 证明。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/Cart.jsx`（唯一产品文件）**

1. **模块作用域统一判定**（放在 `getItemPricing` 之后、组件之前）：
   ```js
   // #3109: 可勾选判定只有一个实现。`stock_status` 缺失 = 尚未查询 → 可勾选，
   // 由 refreshStockStatus() 细化；只有明确的非 available 才算已租出（#1659）。
   const getItemId = (item) => item.instrument_id || item.id
   const isRentedOut = (item) => {
     const st = item?.stock_status
     return Boolean(st) && st !== 'available'
   }
   const selectableIds = (items) => new Set((items || []).filter((i) => !isRentedOut(i)).map(getItemId))
   ```
   删除组件内的同名 `const getItemId` / `const isRentedOut`（**禁止两份**）。
2. **三个选中集合派生点**（挂载 effect / 登录合并分支 / `useDidShow`）统一改为 `setSelected(selectableIds(<items>))`。
3. **库存检查提取为可重入的单飞函数**：
   ```js
   const stockRefreshInFlight = useRef(false)
   const refreshStockStatus = useCallback(async () => {
     if (stockRefreshInFlight.current) return
     stockRefreshInFlight.current = true
     try { /* 原 checkStockStatus 主体不变：读 storage → 逐个 `GET /api/public/instruments/:id`
              → setCartItems 合并 stock_status 并回写 storage → 从 selected 剔除已租出 */ }
     finally { stockRefreshInFlight.current = false }
   }, [])
   useEffect(() => { refreshStockStatus() }, [refreshStockStatus])
   ```
   删除原 `useEffect(() => { checkStockStatus() }, [])`。`import { useState, useEffect, useRef, useMemo, useCallback } from 'react'`。
4. **`useDidShow` 重新显示**：读 storage → `setCartItems` → `setSelected(selectableIds(data.items))` → `refreshStockStatus()`（注释写清：再次显示必须重查，否则离开期间被租走的乐器仍计入合计）。
5. 不改任何 JSX：勾选框仍以 `rentedOut = isRentedOut(item)` 渲染（同一谓词），视觉/文案/热区/点击全部不变。

验证：R1（weapp 形态再次显示）/ R2（H5 形态再次显示）/ R3（既有用例回归）。

**B2 新增 `frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx`（weapp 形态，R1）**

- 平台 mock（沿用 `cart-item-nav-2963` 写法）：`vi.mock('../../src/platform', async () => { const actual = await import('../../src/platform/index.weapp'); … env.isMiniProgram = true … })`；顾客 token（`customerToken()`）——员工 token 会渲染阻断视图（#2962）。
- fetch 桩：`inst-2` 返回卡片状态（`/pricing-v2` 路径单独排除），其余走 `setup.js` 的 `installFetchMock`。
- 用例：
  - **R1-1 已租出不计入**：seed `[item1(available), item2(rented)]`，渲染后等页面稳定，`await act(async () => { Taro.__fireDidShow(); await sleep(150) })` → 读「合计总额」「网点小计」「删除所选(N)」与已租出行勾选框：合计 `35400` 分、小计 `35400` 分、删除所选计数 `1`、已租出行无 `✓`。
  - **R1-2 再次显示刷新库存**：seed `[item1(available), item2(available)]`，`inst-2` 的 fetch 第 1 次返回 `available`、第 2 次起返回 `rented`；渲染稳定后合计 `70800`（两件都选中），`__fireDidShow()` 后 → 合计 `35400` 且出现「已被租出」标签。修前（库存检查只在挂载跑）该断言必红。
  - **R1-3 全可租回归**：seed `[item1, item2]` 两件都 `available` → 再次显示后合计 `70800`、删除所选计数 `2`（证明过滤没有误伤可租条目）。
  - **R1-4 修前规则自证伪**：用修前的朴素规则 `new Set(items.map(getItemId))`（不过滤）在同一夹具上派生选中集并聚合，断言得到 `70800` 分——证明 R1-1 的 `35400` 夹具具备红绿判别力，而不是恒真。
- 通过 `process.stdout` 输出 §5 的 `R1_*` token（每个 token 独占一行）。

**B3 新增 `frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx`（H5 真实平台层，R2）**

- **不 mock platform**（走真实 `src/platform/index.js` → `browser.js`）；顾客 token。
- 用例：
  - **R2-1 标签页切回**：seed `[item1(available), item2(rented)]`，渲染稳定后 `await act(async () => { document.dispatchEvent(new Event('visibilitychange')); await sleep(150) })` → 合计 `35400`、删除所选 `1`、已租出行无 `✓`。
  - **R2-2 bfcache 返回**：seed `[item1, item2(available)]` + `inst-2` 翻转桩（第 1 次 `available`，之后 `rented`），`window.dispatchEvent(new Event('pageshow'))`（`persisted=true`）→ 合计 `35400` 且出现「已被租出」。
  - **R2-3 hook 触发计数（`renderHook` 直测真实 `browser.js` 的 `useDidShow`）**：初始 1 次 → `visibilitychange` 后 2 次（`R2_H5_VISIBILITY_CALLBACKS=2`）；另一实例初始 1 次 → `pageshow`（`persisted=false`）**不触发** → `pageshow`（`persisted=true`）后 2 次（`R2_H5_PAGESHOW_CALLBACKS=2`，证明守卫未放宽）。
- runner 侧额外静态断言（同一产物）：`browser.js` 含 `visibilitychange` 与 `pageshow` 监听、`index.weapp.js` 为 `export const useDidShow = Taro.useDidShow`。

**B4 新增 `scripts/verify-3109.sh`（`r1`–`r4`）**

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3109`；末行 `verify_lib_finish 3109`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；照 `scripts/verify-3105.sh` 结构（含 `node22_env` / `ensure_frontend_deps` / `run_vitest` / `log_token` / `strip_ansi`）。
- `r1` = weapp 形态 vitest 单文件 + token 采集；`r2` = H5 形态 vitest 单文件 + 两处监听静态断言；`r3` = 既有 6 个 cart 用例一次 vitest + `git diff --name-only <fix>^ <fix>` 断言这 6 个文件未被改动；`r4` = `docs/cases/cart.md` 口径静态断言 + 3 个变更源文件 ESLint（`no-undef` 必须 0）。
- 不跑全量 `npm run smoke` / `go test ./...`（P20：全量由 Gate-Board #2450 承担）。

**B5 `docs/cases/cart.md`（非核心文档，口径修正）**

- §已租出乐器（#1659）：由「购物车**挂载时**逐个查询…」改为「购物车**挂载时与每次再次显示**（weapp `useDidShow` / H5 `visibilitychange`·`pageshow`）逐个查询 `GET /api/public/instruments/:id`…」；
- 新增两句口径：①选中集合 = **仅可勾选（`stock_status === 'available'` 或未查询）**条目，已租出条目不得进入选中集合；②合计 / 网点小计 / 「删除所选(N)」与勾选框显示必须**同口径**（不会出现「空框但被计入」）。
- 「## 验收」补一条：取消勾选/再次显示后，已租出乐器不在合计内、勾选框显示与合计一致。

验证：R4。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 再次显示（weapp 形态）后已租出条目不计入合计 / 网点小计 / 删除所选，勾选框与合计同口径；再次显示重查库存；全可租回归；修前规则自证伪（jsdom 真实 `render(` + `fireEvent` + `act`） | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx` | `bash scripts/verify-3109.sh r1` | 顾客 token；购物车 2 件（1 件 `available` + 1 件 `stock_status: 'rented'`）；`Taro.__fireDidShow()`；另含「离开期间被租走」翻转桩 | weapp 形态（platform mock 取 `index.weapp` + `taro-stub` 的 `Taro.__fireDidShow`） | `R1_TOTAL_AFTER_SHOW_CENTS=35400`、`R1_GROUP_SUBTOTAL_AFTER_SHOW_CENTS=35400`、`R1_DELETE_SELECTED_COUNT=1`、`R1_RENTED_CHECKED=0`、`R1_STALE_FLIP_CENTS=35400`、`R1_STALE_FLIP_LABEL=1`、`R1_ALL_AVAILABLE_CENTS=70800`、`R1_ALL_AVAILABLE_SELECTED=2`、`R1_LEGACY_RESELECT_CENTS=70800`、`R1_RENDER_ERRORS=0`、`R1_VITEST_EXIT=0` | R1（`docs/evidence/3109/R1-weapp-didshow.txt`） |
| R2 再次显示（H5 真实平台层）后同一不变量；`visibilitychange` / `pageshow(persisted)` 两个触发器均执行回调，非 persisted 的 `pageshow` 不执行（`render(` + `fireEvent`/事件派发） | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx` | `bash scripts/verify-3109.sh r2` | 顾客 token；同 R1 夹具；派发 `visibilitychange` 与 `pageshow`（`persisted=true/false`）；`renderHook` 直测 `platform/browser.js` 的 `useDidShow` | H5（真实 `src/platform/browser.js`，不 mock） | `R2_TOTAL_AFTER_SHOW_CENTS=35400`、`R2_DELETE_SELECTED_COUNT=1`、`R2_RENTED_CHECKED=0`、`R2_H5_VISIBILITY_CALLBACKS=2`、`R2_H5_PAGESHOW_CALLBACKS=2`、`R2_BROWSER_LISTENS_VISIBILITY=1`、`R2_BROWSER_LISTENS_PAGESHOW=1`、`R2_WEAPP_HOOK_FROM_TARO=1`、`R2_RENDER_ERRORS=0`、`R2_VITEST_EXIT=0` | R2（`docs/evidence/3109/R2-h5-reshow.txt`） |
| R3 既有 6 个 cart 渲染用例回归且未被本单改动（#2616 / #2735 / #2834 / #2963 / #3073 / #2962 语义不回退） | `frontend-mobile/scripts/page-smoke/` 的 6 个既有用例（`cart-checkbox-2616` / `cart-rented-out-label-2735` / `cart-header-2616` / `cart-item-nav-2963` / `cart-empty-state-3073` / `staff-cart-2962`） | `bash scripts/verify-3109.sh r3` | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染）+ weapp 形态（用例自带） | `CART_REGRESSION_FILES=6`、`CART_REGRESSION_EXIT=0`、`CART_REGRESSION_UNCHANGED=1` | R3（`docs/evidence/3109/R3-cart-regression.txt`） |
| R4 用例文档口径（再次显示重查 + 选中集合只含可租条目 + 合计/删除所选同口径）+ 变更源文件 ESLint 无 `no-undef` | `docs/cases/cart.md`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx`、`frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx` | `bash scripts/verify-3109.sh r4` | 修后 HEAD | 文档 + 静态检查（非 UI 行） | `DOC_RESHOW_INVARIANT=1`、`DOC_SELECTED_SCOPE=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | R4（`docs/evidence/3109/R4-docs-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3109.sh r1 > docs/evidence/3109/R1-weapp-didshow.txt` | `docs/evidence/3109/R1-weapp-didshow.txt` | exit 0；首行 provenance；含 `R1_TOTAL_AFTER_SHOW_CENTS=35400`、`R1_GROUP_SUBTOTAL_AFTER_SHOW_CENTS=35400`、`R1_DELETE_SELECTED_COUNT=1`、`R1_RENTED_CHECKED=0`、`R1_STALE_FLIP_CENTS=35400`、`R1_STALE_FLIP_LABEL=1`、`R1_ALL_AVAILABLE_CENTS=70800`、`R1_ALL_AVAILABLE_SELECTED=2`、`R1_LEGACY_RESELECT_CENTS=70800`、`R1_RENDER_ERRORS=0`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 把 `useDidShow` 的选中集合退回「全量重选」→ 合计变 `70800` 分、删除所选变 `2`（`R1_TOTAL_AFTER_SHOW_CENTS` 与 `R1_DELETE_SELECTED_COUNT` 失配）；去掉再次显示的库存重查 → `R1_STALE_FLIP_CENTS` 变 `70800` 且 `R1_STALE_FLIP_LABEL` 变 `0`；过滤写成「误伤可租条目」→ `R1_ALL_AVAILABLE_CENTS` 不再为 `70800`；夹具失去判别力（两态同值）→ `R1_LEGACY_RESELECT_CENTS` 与正向 token 相等；渲染抛错 → `R1_RENDER_ERRORS` 大于 `0`；vitest 失败 → `R1_VITEST_EXIT` 非 `0` | dev |
| R2 | `bash scripts/verify-3109.sh r2 > docs/evidence/3109/R2-h5-reshow.txt` | `docs/evidence/3109/R2-h5-reshow.txt` | exit 0；首行 provenance；含 `R2_TOTAL_AFTER_SHOW_CENTS=35400`、`R2_DELETE_SELECTED_COUNT=1`、`R2_RENTED_CHECKED=0`、`R2_H5_VISIBILITY_CALLBACKS=2`、`R2_H5_PAGESHOW_CALLBACKS=2`、`R2_BROWSER_LISTENS_VISIBILITY=1`、`R2_BROWSER_LISTENS_PAGESHOW=1`、`R2_WEAPP_HOOK_FROM_TARO=1`、`R2_RENDER_ERRORS=0`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 只在 weapp 侧修、H5 走不同判定 → `R2_TOTAL_AFTER_SHOW_CENTS` 与 `R2_DELETE_SELECTED_COUNT` 失配；`browser.js` 丢了 `visibilitychange` 或 `pageshow` 监听 → 对应 `R2_BROWSER_LISTENS_*` 变 `0` 且 `R2_H5_*_CALLBACKS` 不达 `2`；放宽 `persisted` 守卫 → `R2_H5_PAGESHOW_CALLBACKS` 变 `3`；weapp 钩子改为自带实现 → `R2_WEAPP_HOOK_FROM_TARO` 变 `0`；渲染抛错 → `R2_RENDER_ERRORS` 大于 `0` | dev |
| R3 | `bash scripts/verify-3109.sh r3 > docs/evidence/3109/R3-cart-regression.txt` | `docs/evidence/3109/R3-cart-regression.txt` | exit 0；首行 provenance；含 `CART_REGRESSION_FILES=6`、`CART_REGRESSION_EXIT=0`、`CART_REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一既有用例失败 → `CART_REGRESSION_EXIT` 非 `0`；为适配本单改动这 6 个文件之一 → `CART_REGRESSION_UNCHANGED` 变 `0`（验收规则不得随实现一起改）；删掉某个用例文件 → `CART_REGRESSION_FILES` 小于 `6` | dev |
| R4 | `bash scripts/verify-3109.sh r4 > docs/evidence/3109/R4-docs-eslint.txt` | `docs/evidence/3109/R4-docs-eslint.txt` | exit 0；首行 provenance；含 `DOC_RESHOW_INVARIANT=1`、`DOC_SELECTED_SCOPE=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 文档仍写「仅挂载时查询」→ `DOC_RESHOW_INVARIANT` 变 `0`；未写「选中集合只含可租条目 / 同口径」→ `DOC_SELECTED_SCOPE` 变 `0`；漏 import `useCallback` 或 `selectableIds` → `LINT_NO_UNDEF` 大于 `0` 且 `ESLINT_EXIT` 非 `0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`；`cart_user-1 = { items:[item1, item2] }`（item1 = `fixtures.cartItem`；item2 = 同结构 + `instrument_id:'inst-2'`、`sn:'SN-SMOKE-2'`、按用例取 `stock_status: 'rented'` 或 `'available'`）；fetch 桩对 `inst-2` 返回卡片状态（R1-2 为「第 1 次 available / 之后 rented」） | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/cart-didshow-rented-3109.test.jsx`（包装于 `scripts/verify-3109.sh r1`） | `docs/evidence/3109/R1-weapp-didshow.txt` | R1-1 再次显示后「合计总额」为 `35400` 分、「网点小计」为 `35400` 分、「删除所选」计数 `1`、已租出行勾选框无 `✓`；R1-2 再次显示后合计 `35400` 分且页面出现「已被租出」；R1-3 两件可租 → 合计 `70800` 分、删除所选计数 `2`；R1-4 修前规则（全量重选）在同一夹具得 `70800` 分（与 R1-1 的 `35400` 不同 → 夹具具判别力） | 选中集合不过滤 `stock_status` → R1-1 合计与删除所选计数同时失配；再次显示不重查库存 → R1-2 合计仍 `70800` 且无「已被租出」；过滤误伤可租条目 → R1-3 合计不到 `70800` |
| R2 | 同 R1 夹具；H5：不 mock platform（真实 `browser.js`）；事件派发 `document` 的 `visibilitychange`、`window` 的 `pageshow`（先 `persisted=false` 再 `persisted=true`） | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/cart-reshow-h5-3109.test.jsx`（包装于 `scripts/verify-3109.sh r2`） | `docs/evidence/3109/R2-h5-reshow.txt` | R2-1 `visibilitychange` 后合计 `35400` 分、删除所选 `1`、已租出行无 `✓`；R2-2 `pageshow(persisted=true)` 后合计 `35400` 分且出现「已被租出」；R2-3 `renderHook` 直测：`visibilitychange` 后回调计数 `2`，`pageshow(persisted=false)` 不触发、`persisted=true` 后计数 `2`；静态：`browser.js` 含两处监听、`index.weapp.js` 复用 `Taro.useDidShow` | H5 与 weapp 走两套判定 → R2-1 合计失配；`persisted` 守卫被放宽 → 计数变 `3`；监听被删 → 回调计数不到 `2` 且静态 token 变 `0` |
| R3 | 修后 HEAD 的既有 6 个 cart 用例（未改动） | `bash scripts/verify-3109.sh r3`（一次 vitest 跑 6 个文件） | `docs/evidence/3109/R3-cart-regression.txt` | 6 个文件全部 exit 0；`git diff --name-only <fix>^ <fix>` 不含这 6 个文件 | 改动既有用例以适配本单 → `CART_REGRESSION_UNCHANGED` 变 `0` |
| R4 | 修后 `docs/cases/cart.md`（§已租出乐器 + ## 验收）+ 3 个变更源文件 | `bash scripts/verify-3109.sh r4` | `docs/evidence/3109/R4-docs-eslint.txt` | 文档该节含「再次显示」与「`useDidShow`」且不再只写挂载时；含「选中集合」+「可租」+「删除所选」同口径；ESLint 对 3 个文件 exit 0 且 `no-undef` 计数 0 | 文档保留「仅挂载时」→ `DOC_RESHOW_INVARIANT` 变 `0`；漏写同口径 → `DOC_SELECTED_SCOPE` 变 `0`；漏 import → `LINT_NO_UNDEF` 大于 `0` |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3109`）；`dirty=true` 视为证据无效（必须在 fix commit 后的干净树重跑）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3109` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r4 → r3 → r1 → r2`（`verify_lib_finish` 对账全部行），再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：weapp 形态的再次显示语义只由 R1 承担；H5 触发器与同一不变量只由 R2 承担；#2616/#2735/#2834/#2963/#3073/#2962 不回退只由 R3 承担；文档口径与 lint 只由 R4 承担。禁止用「源码里 grep 到 `selectableIds`」「构建通过」替代 R1/R2。
- **用户面语义**：断言对象是**渲染出来的合计金额 / 删除所选计数 / 勾选框勾选态 / 「已被租出」文案**，不是源码变量名；金额期望由 §1 的阶梯推演得出（`35400` / `70800` 分）。
- **token 采集**：测试经 `process.stdout` 输出独占一行的 `NAME=<int>`；runner 用**整行锚定**的 `log_token` 采集（避免失败报告里的源码片段被误判为 token）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3109/R1-weapp-didshow.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3109/R2-h5-reshow.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3109/R3-cart-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3109/R4-docs-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3109/pre-ready-3109.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3109/evidence.json`：`schema_version=1`、`issue=3109`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | weapp 形态 jsdom 真实 `render(` + `fireEvent` + `act` + `Taro.__fireDidShow()`：再次显示后的合计/删除所选/勾选态、「离开期间被租走」翻转、全可租回归、修前规则自证伪 |
| R2 | render | H5 真实平台层 jsdom `render(` + 事件派发 + `renderHook` 测 `useDidShow`；附两份平台文件的静态监听断言 |
| R3 | render | 既有 6 个 cart 用例的 jsdom 渲染回归（文件未被改动） |
| R4 | static | 文档口径静态断言 + ESLint（非 UI 行，由 Decision Lock D6 的 Owner 豁免承接） |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定 = `selectableIds()` / `isRentedOut()`（模块作用域，`Cart.jsx`）**；挂载 / 合并 / 再次显示三个派生点只复用它，禁止各写一份 | Architect（同一语义单一 owner；先例 `utils/money.js`、`utils/checkoutSelection.mjs`(#3108)） |
| D2 | **`stock_status` 缺失 = 可勾选**：只有明确 `!== 'available'` 才禁用；禁止凭缺失值禁用（否则首次加入购物车的条目会不可选） | Architect（§1 损坏输入规则 1） |
| D3 | **再次显示必须重查库存，单飞防并发**：`refreshStockStatus` 用 `useRef` 布尔守卫；H5 的 `useDidShow` 在挂载时会立即执行一次，与此前的挂载 effect 重复，单飞保证每次只发一轮请求 | Architect（避免重复请求与竞态；挂载行为与修前等价） |
| D4 | **不在聚合处加 `!isRentedOut` 冗余守卫**：`selected` 收敛后该分支不可达，加进去即为死代码（review Step 3.5） | Architect（裁定 4） |
| D5 | **「删除所选(N)」范围随 `selected` 收敛**：批量删除不再作用于已租出条目；单行「删除」仍可删（`:531`）→ 用户能力无损失，且与「空框 = 未选」的显示一致 | Architect（§0 第 9 条） |
| D6 | **UI static exemption（Owner 复核）**：R3/R4 断言的是既有渲染用例回归 / 文档口径 / ESLint（`evidence_type: static`），不适用新的 `render(` 形状要求；R1/R2 是行为级 `render(` 证据。selector 的 `WARN:CHECK_CAP dropped=...`（`diag-feasibility` / `fn-contract-check` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough`）与 `frontend-diag` / `api-path-check` 的不适用性已在 §1 显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D7 | **口径权威**：`historical_baseline` = 修前（再次显示全量重选、库存只在挂载查）；`target_semantics` = 修后（选中集合只含可勾选条目 + 每次再次显示重查 + 合计/删除所选同口径）。只允许 target 口径进入 R1/R2 正向断言，historical 仅用于 R1-4 自证伪 | 本计划锁定（避免两套口径混用） |
| D8 | **不改既有 6 个 cart 用例**：任何为适配实现而修改用例的行为判红（`CART_REGRESSION_UNCHANGED` 失配） | 验收规则独立性（review Step 6.5） |
| D9 | **不写本机专属状态**：计划只含仓库相对路径与内容锚点，基线可由 `git show` 复现 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |

### 11. Out of Scope

- 不改勾选框视觉三态、热区、已租出覆盖标签、条目点击进详情、身份阻断视图、空态样式（#2616 / #2735 / #2834 / #2963 / #2962 / #3073 不回退）。
- 不改结算取数与 `cart_checkout` 快照语义（#3108 的 `selected_ids` / `cart_sig` 改造另单；本单只保证 `selected` 不含已租出条目，与 #3108 的 `buildCheckoutSnapshot(cartItems, [...selected])` 天然兼容）。
- 不改再次显示「重选所有可租条目」这一产品行为（用户手动取消的勾选在再次显示后仍会被恢复，属既有语义 #1665；仅把范围从「全部」收敛为「可租」）。
- 不改后端批量下单/库存校验（服务端 `CreateOrder` 仍是硬边界）。
- 不新增控件、不新增 i18n 键、不改任何用户可见文案。
- `docs/cases/h5-weapp-differences.md` **不新增条目**：本单两端同一 `.jsx` + 同一判定，方向是消除差异而非登记新差异。
- `docs/spec/ui/ui.md` 不改（既有 §2.7 #1659/#2735 口径已正确，实现向其收敛）。
- **真机回执不作为矩阵行**：本机无法产生 weapp 真机证据（真机「从其它页面返回购物车」路径）。若 Owner 需要真机复核，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3109` 生成 `[Ops-Followup of #3109]`（仅 `waitForConfirm`，无 `status:*`，不进流水线），不得写成本单已完成。
- 不跑全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）。

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 返回购物车后合计把已租出乐器计入 | weapp 从其它页返回（`onShow`）/ H5 标签页切回或 bfcache 返回 | `useDidShow` 重选 storage 全部条目，不过滤 `stock_status` | 无任何用例断言「再次显示后的选中集合/合计」 | 挂载 effect、登录合并分支同形态不过滤 | 选中集合派生（`selectableIds`） | R1-1（修后 35400）/ R1-4（修前规则 70800） | 唯一判定 + R1/R2 断言 |
| 勾选框显示空框但金额已计入，且点不动 | 同上 | 渲染按 `rentedOut` 禁用勾选，但 `selected` 仍含该条目 | 既有用例只断言「已租出框是灰的」，不断言它与合计一致 | 任何「显示态与数据态分离」的列表（批量删除、结算快照） | 同一谓词同时供渲染与派生 | R1-1 的「勾选态 + 合计」成对断言 | 显示与数据共用 `isRentedOut` |
| 首屏瞬时合计偏高 | 购物车挂载 | 挂载先全选，异步检查后才剔除 | 用例 `waitFor` 到稳定态，看不到瞬时窗口 | 所有「先乐观选中、后异步校正」的页面 | 挂载派生点 | R1-1 在 `__fireDidShow` 前也断言合计 | 派生集合初始即正确 |
| 离开期间乐器被租走，返回后仍可选可计价 | 第二次进入购物车（`stock_status` 已过期） | 库存检查 effect 依赖 `[]`，只在挂载跑 | 无「离开期间状态变化」夹具 | 任何只在 mount 拉一次远端状态的页面（详情/列表） | 库存检查提取为可重入 | R1-2 / R2-2（翻转桩） | 再次显示重查（单飞） |
| 「删除所选(N)」删掉从未勾选的已租出条目 | 购物车含已租出条目 + 点批量删除 | 删除范围取 `selected`，而 `selected` 曾被污染 | 无用例断言批量删除的条目集合 | 批量操作共用 `selected` 的所有入口 | 同上（`selected` 收敛） | R1-1 删除所选计数 `1` | D5 + 文档同口径 |
| H5 与 weapp 两端只修一端 | 只改某平台的触发器路径 | 误以为两端的「再次显示」实现不同（实为同一 `.jsx` + 两个 hook 实现） | 无跨端同一夹具对照 | 所有共享 `.jsx` + 平台 hook 的功能 | 共享组件层 | R1（weapp 形态）+ R2（H5 真实平台层） | 两端同一谓词 + 双平台用例 |
| 未来新增第四个选中集合派生点再次不过滤 | 新增购物车入口/逻辑 | 判定可被复制 | 无用例禁止第二套派生 | `grep -n "setSelected(" frontend-mobile/src/pages/Cart.jsx` 必须全部是 `selectableIds(...)` | 架构约束 | R4 lint + review 清单 | D1 + 用例注释 |
| 修法退化为「在合计里再判一次」 | 图省事在 `grandTotal` 加 `!isRentedOut` | 未收敛数据源，只补显示 | 该分支不可达，用例无法覆盖 | 所有「在下游补救上游错误数据」的修法 | 数据源（`selected`） | review Step 3.5（死代码判定） | D4 明确禁止 |

### Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`（唯一产品文件：模块作用域 `getItemId` / `isRentedOut` / `selectableIds`；三个选中派生点复用；库存检查提取 `refreshStockStatus` 并在再次显示调用）
- `frontend-mobile/scripts/page-smoke/cart-didshow-rented-3109.test.jsx`（新增：weapp 形态再次显示渲染契约，R1）
- `frontend-mobile/scripts/page-smoke/cart-reshow-h5-3109.test.jsx`（新增：H5 触发器与同一不变量，R2）
- `scripts/verify-3109.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/cases/cart.md`（§已租出乐器口径修正 + ## 验收补项）
- `docs/evidence/3109/plan.md`（本计划存档）
- `docs/evidence/3109/R1-weapp-didshow.txt`
- `docs/evidence/3109/R2-h5-reshow.txt`
- `docs/evidence/3109/R3-cart-regression.txt`
- `docs/evidence/3109/R4-docs-eslint.txt`
- `docs/evidence/3109/evidence.json`
- `docs/evidence/3109/changed-files.txt`
- `docs/evidence/3109/work-summary.md`
- `docs/evidence/3109/pre-ready-3109.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3109.sh r1`（weapp 再次显示）/ `r2`（H5 触发器与不变量）/ `r3`（既有 6 用例回归）/ `r4`（文档口径 + ESLint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3109 --summary-file docs/evidence/3109/work-summary.md --changed-files docs/evidence/3109/changed-files.txt --evidence-file docs/evidence/3109/evidence.json --report docs/evidence/3109/pre-ready-3109.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担。
- 前端 lint：`cd frontend-mobile && npx eslint src/pages/Cart.jsx scripts/page-smoke/cart-didshow-rented-3109.test.jsx scripts/page-smoke/cart-reshow-h5-3109.test.jsx`（包在 `r4` 内）。

### Workload

- Size: S
- Basis: 1 个产品源文件（单文件判定收敛，无新增控件/文案/依赖）、2 个渲染用例、1 个证据 runner、1 份用例文档；4 条证据行；无后端、无 migration、无 API 契约、无 DB、无跨仓依赖。
- Confidence: high（缺陷与派生点静态可定位；weapp `Taro.__fireDidShow()` 与 H5 `visibilitychange`/`pageshow` 两个触发器在仓内均有用例先例 `home-sort.test.jsx` / `browser.js` #2267）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| 无（`docs/spec/ui/ui.md` §2.7 不改） | 已写「已租出禁用 + 点击不得改变选择」（#1659）、「已被租出覆盖标签」（#2735）、勾选框三态（#2616） | 不改 | 实现向既有核心文档口径收敛，不改变产品契约，故不触发 `## Core Update` |
| `docs/cases/cart.md` §已租出乐器（非核心文档） | 只写「购物车挂载时逐个查询…从选中集合剔除」 | 改为「挂载时与每次再次显示（weapp `useDidShow` / H5 `visibilitychange`·`pageshow`）都重查」+ 选中集合只含可租条目 + 合计/网点小计/删除所选同口径；## 验收补一条 | 旧口径把「只在挂载时」写成已实现，正是本缺陷被当成"已实现"的原因 |

*Model: DeepSeek V4.1 Flash 1017*

