## Accepted Plan (Rev 1)

Issue: #3110 — [Follow-up] `resolveCheckoutItems` 对「旧格式快照」（只有 `items`，无 `selected_ids`/`cart_sig`）解析为空时不回退
Checks-Index: v1
Tags: bug, code:js, scope:mobile

> **Architect 裁定摘要（只读核对 `origin/develop` @ `689e790729d8`）**
>
> 1. **缺陷已在本机用唯一判定直调复现（不是推测）**：`frontend-mobile/src/utils/checkoutSelection.mjs` 的 `resolveCheckoutItems` 末行是 `return cart.filter((item) => wanted.has(itemKey(item)))`，**没有空结果兜底**。旧格式快照（只有 `items`，无 `selected_ids`、无 `cart_sig`）走 `snapshot.items.map(itemKey)` 取 id，`snapshot.cart_sig` 为空 → 跳过过期判定 → 最终 `filter` 与当前购物车无交集即得 `[]`。实测（Node 22，命令见 §1）：`legacy_no_overlap_rows=0`、`legacy_overlap_rows=1`、`legacy_empty_items_rows=2`、`empty_cart_legacy_rows=0`、`no_snapshot_rows=2`、`v1_sig_mismatch_rows=2`。
> 2. **用户可见后果与 follow-up 描述一致**：结算页 `if (cartItems.length === 0)` 渲染「购物车为空」空态（H5 `frontend-mobile/src/pages/Checkout.jsx:1121`、weapp `frontend-mobile/src/pages-weapp/Checkout.jsx:1134`）。因此 `[]` 不是"少结算"，而是**把可结算的购物车判成空**。升级瞬间 localStorage 里仍是修前版本写入的 `{items:[…]}`（#3108 修后写入方已改为 `buildCheckoutSnapshot`，但旧值不会被自动重写），从历史链接/深链回 `/checkout` 即命中。
> 3. **本单只补一条既有口径的缺口，不引入新口径**：#3108 Decision Lock D3 已锁定「快照过期 → **整体退回全量**，绝不部分结算」。旧格式快照**没有 `cart_sig` 可校验**，其与当前购物车无交集在语义上就是"过期"，故应走同一条「整体退回全量」。这是 **D3 的补全**，不是新业务决定。
> 4. **改动落点是唯一判定，不是页面**：兜底写在 `resolveCheckoutItems` 内部（`return rows.length > 0 ? rows : cart`）。H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 的接线**一行不改**（它们只 `setCartItems(resolveCheckoutItems(cart.items, snapshot))`）——若在页面里各补一次 `if (items.length === 0)`，就是**两处复制判定**，正是 #3108 D1 明令禁止的形态（#2774 `addressFlow.mjs` 先例）。
> 5. **不扩范围**：把「任何无 `cart_sig` 的快照一律视为过期 → 全量」当成实施目标是**口径扩张**（会把"旧格式快照有交集"的既有交集语义一并翻转），follow-up 未观察到该形态的错误，故本单保持交集语义，登记在 Out of Scope 待 Owner 决定。
> 6. **证据形态**：R1 = jsdom 真实 `render(` + `fireEvent`（H5 与 weapp 两端 + 新增旧格式负例 + 修前规则自证伪）；R2 = 唯一判定的纯函数形态矩阵（8 种输入，含"购物车真空 → 仍为空"与"交集保持"）；R3 = 既有 12 个 cart/checkout 渲染用例回归且文件未被改动；R4 = 三份文档口径 + 变更源文件 ESLint。**不使用** `npm run build:weapp` 产物探针作为取数语义证据（本单不改页面接线，产物签名不承载该语义；weapp 可达性由 R1 的 weapp 形态 render 承担）。
> 7. **零后端、零 API、零 DB、零 migration、零 i18n 键、零新增控件、零文案变更**。

### 0. 现状判定（逐条，`origin/develop` @ `689e790729d8`）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/utils/checkoutSelection.mjs` 的 `resolveCheckoutItems` 末行 `return cart.filter((item) => wanted.has(itemKey(item)))` | 无空结果兜底（`grep -c "rows.length"` = 0） | **本单改**：`return rows.length > 0 ? rows : cart` |
| 2 | 同函数 `raw = Array.isArray(snapshot.selected_ids) && snapshot.selected_ids.length ? snapshot.selected_ids : (Array.isArray(snapshot.items) ? snapshot.items.map(itemKey) : [])` | 旧格式（只有 `items`）走 `map(itemKey)` 分支 | **保持**（id 提取口径不变） |
| 3 | 同函数 `if (snapshot.cart_sig && snapshot.cart_sig !== cartSignature(cart)) return cart` | 旧格式无 `cart_sig` → 整条过期判定被跳过 | **保持**（缺失指纹不能当作"匹配"以外的判断依据；兜底由第 1 条承担） |
| 4 | 同函数语义注释（文件头 `* 指纹存在且不匹配 … / * 无快照 … → 全量`） | 只列两条回退路径，第三条（旧格式无交集）未写 | **本单改**：注释补第三条，说明与 `cart_sig` 不匹配同口径 |
| 5 | `frontend-mobile/src/pages/Checkout.jsx` 与 `frontend-mobile/src/pages-weapp/Checkout.jsx` 的 `setCartItems(resolveCheckoutItems(cart.items, snapshot))` | 两端共用唯一判定，接线已正确 | **不改**（本单不动页面） |
| 6 | `frontend-mobile/src/pages/Checkout.jsx:1121` / `frontend-mobile/src/pages-weapp/Checkout.jsx:1134` 的 `if (cartItems.length === 0)` → `t("购物车为空")` | 空结果即用户可见空结算页（本缺陷的用户面形态） | **保持**（不改空态文案/样式，#3073 不回退） |
| 7 | `frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`（C1–C7，`grep -cE '^[[:space:]]*it\('` = 7） | **无**「旧格式快照」用例（`grep -c "旧格式"` = 0） | **本单加 C8**（旧格式无交集 → 两端全量） |
| 8 | `frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx` | **不存在** | **新增**（唯一判定的纯函数形态矩阵，R2） |
| 9 | `docs/cases/cart.md`「批量结算取数（#3108）」6 条 | 只写「`cart_sig` 不匹配 → 全量」「无快照 → 全量」，**无旧格式快照条目** | **本单改**：补一条旧格式回退口径 |
| 10 | `docs/spec/ui/ui.md` §2.7「批量结算取数（#3108…）」3 条回退 | 同上（只有 `cart_sig` 不匹配 / 无快照两条） | **本单改**（核心文档，见 Core Update）：补第三类回退 |
| 11 | `scripts/verify-3110.sh`、`docs/evidence/3110/` | **不存在** | **新增**（证据 runner + 产物目录） |

**结论**：本单 = 唯一判定模块的 1 处兜底 + 语义注释补第三条 + 1 个渲染负例（C8）+ 1 个纯函数形态矩阵用例 + 1 个证据 runner + 2 份文档口径。无页面接线改动、无后端、无 API 变更。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 取数判定：`frontend-mobile/src/utils/checkoutSelection.mjs`（`itemKey` / `cartSignature` / `buildCheckoutSnapshot` / `resolveCheckoutItems`，#3108 建立的唯一判定）；
  2. 消费方（只读核对，不改）：`frontend-mobile/src/pages/Checkout.jsx:868-872`（H5 `BatchCheckout`）、`frontend-mobile/src/pages-weapp/Checkout.jsx:864-868`（weapp `BatchCheckout`）、写入方 `frontend-mobile/src/pages/Cart.jsx` 的 `handleCheckout`；
  3. 空态渲染锚点：`frontend-mobile/src/pages/Checkout.jsx:1121`、`frontend-mobile/src/pages-weapp/Checkout.jsx:1134`（`t("购物车为空")`）；
  4. 规格权威：#3108 Accepted Plan 的 Decision Lock D2/D3/D4（`docs/evidence/3108/plan.md`）、`docs/spec/ui/ui.md` §2.7、`docs/cases/cart.md`「批量结算取数（#3108）」；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`、`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`，`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`；`setup.js` 的 `beforeEach` 播种 `cart_user-1 = [fixtures.cartItem]`、`cart_checkout` 为空；
  6. 夹具：`fixtures.cartItem`（`instrument_id: 'inst-1'`、`sn: 'SN-SMOKE-1'`、`rent_qty: 30`、`pricing_v2.tiers` 7d@1000 / 30d@800 / ∞@600、`pricing_v2.deposit: 10000`）；第二件沿用 #3108 用例内的就地派生 `item2`（`instrument_id: 'inst-2'`、`sn: 'SN-SMOKE-2'`、`deposit: 0`）。
- **金额期望值推演（供 R1 断言，避免拍脑袋）**：`rent_qty = 30` → 7×1000 + 23×800 = 25400；item1 应付 = 25400 + 10000 = **35400 → `¥354.00`**；item2 应付 = 25400 + 0 = 25400；两件合计 = 60800 → **`¥608.00`**。故「退回全量」的判别断言 = 出现 `¥608.00` 且出现 `SN-SMOKE-2`；「只结算勾选项」的判别断言 = 出现 `¥354.00` 且**不出现** `¥608.00`。
- **本机复现记录（只读，Node 22，`origin/develop` @ `689e790729d8`）**：
  ```
  cd frontend-mobile && node --input-type=module -e "import { resolveCheckoutItems } from './src/utils/checkoutSelection.mjs'; ..."
  → legacy_no_overlap_rows=0      # 本缺陷：购物车 2 件，旧格式快照 1 件不在车内 → 返回空
  → legacy_overlap_rows=1         # 旧格式有交集 → 交集（本单保持）
  → legacy_empty_items_rows=2     # 旧格式 items 为空 → 已回退全量（既有分支）
  → empty_cart_legacy_rows=0      # 购物车真空 → 空（兜底不得改变）
  → no_snapshot_rows=2            # 无快照 → 全量（既有）
  → v1_sig_mismatch_rows=2        # v1 指纹不匹配 → 全量（既有）
  ```
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c "rows.length" frontend-mobile/src/utils/checkoutSelection.mjs` = 0（兜底不存在 —— 缺陷存在证明）；
  2. `grep -c "cart_sig" frontend-mobile/src/utils/checkoutSelection.mjs` = 3（写快照 1 + 过期判定 1 + 注释 1，函数形态未被他人改写）；
  3. `grep -cE '^[[:space:]]*it\(' frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` = 7（C1–C7 完整）；
  4. `grep -c "旧格式" frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` = 0（本单新增 C8 是该文件唯一的旧格式断言）；
  5. `test ! -f frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx`、`test ! -f scripts/verify-3110.sh`；
  6. `gh issue view 2450 --json state,labels` = `OPEN` 且含 `type:batch`（Gate Scope 绑定有效）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 旧格式快照（只有 `items`）与当前购物车**无交集** → **全量**，禁止渲染「购物车为空」（本单）；
  2. 旧格式快照与当前购物车**有交集** → 交集（**保持**，本单不翻转；口径扩张见 Out of Scope）；
  3. 快照的 `selected_ids` 与 `items` 都缺失/为空 → 全量（既有 `ids.length === 0 → cart`，本单不改）；
  4. **购物车本身为空** → 空态（兜底 `rows.length ? rows : cart` 在 cart 为空时返回空，不得凭空造行）；
  5. v1 快照 `cart_sig` 存在且不匹配 → 全量（#3108 D3，本单不改）；
  6. 禁止为适配本单改动既有 C1–C7 的断言，也禁止改动 R3 覆盖的 12 个既有用例文件（验收规则独立性）。
- **工具盲区（登记，逐条给替代）**
  1. **无真实"升级瞬间"localStorage**：jsdom 用例只能人工构造旧格式快照（`{items:[…]}`），不等价于真机升级瞬间；真机复核见 Out of Scope（不写成已完成）。
  2. **`node` 需 v22**（`~/.nvm/versions/node/v22.*`）；runner 用 `node22_env` + `ensure_frontend_deps`，缺基础设施显式判红（不 skip 过绿）。
  3. **vitest reporter 会给 token 行加前缀/缩进**：runner 用**整行锚定**的 `log_token` 采集 `NAME=<int>`（沿用 `scripts/verify-3109.sh`），否则失败报告里的源码片段会被误判为 token。
  4. **纯函数用例无 DOM**：R2 只证明判定分支，不证明页面渲染；页面取证只由 R1 承担，二者不可互换。
  5. **不跑 `npm run build:weapp`**：本单不改任何页面/样式，产物签名不承载"空结果的回退口径"；weapp 可达性由 R1 的 weapp 形态 `render(`（platform mock 取 `index.weapp`）承担。全量 frontend smoke 由 Gate-Board #2450 承担。
- **检查模块选择**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,scope:mobile" --files "frontend-mobile/src/utils/checkoutSelection.mjs,frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx,frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx" --list` → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`，并输出 `WARN:CHECK_CAP dropped=fn-contract-check.md,api-path-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md` 与 `WARN:CHECK_UNKNOWN_TAG scope:mobile`。两项适用性登记为**不适用**（不静默忽略）：
  - `frontend-diag`：无 Console 运行时错误（缺陷由唯一判定的静态分支 + 本机直调复现定位），不新增任何 `console.*` 诊断；
  - `diag-feasibility`：不插入任何诊断语句，故无需评估 Console 是否可读。
  - 未识别标签 `scope:mobile` 是既有非注册标签（不参与选择），由本行显式登记，不静默忽略。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 旧格式快照（只有 `items`）与当前购物车无交集 | 返回 `[]` → 结算页「购物车为空」 | **翻转**：整体退回全量 | follow-up finding + #3108 D3「过期 → 整体退回全量」同口径 |
| F2 | 旧格式快照与当前购物车有交集 | 返回交集 | **保持** | 用户当时的勾选意图仍成立；未观察到错误（口径扩张见 Out of Scope） |
| F3 | v1 快照 `cart_sig` 不匹配 | 全量 | **保持** | #3108 D3 |
| F4 | 无快照（登录回跳 / 深链） | 全量 | **保持** | #3108 R4 兼容口径；既有 9 个用例依赖该分支 |
| F5 | `selected_ids`/`items` 都为空 | 全量 | **保持** | 既有 `ids.length === 0 → cart`（去结算 disabled + `handleCheckout` 早退，故不可达） |
| F6 | **购物车本身为空** | 空态 | **保持** | 兜底不得凭空造行（`cart` 空时 `rows` 亦空） |
| F7 | 页面接线、空态文案/样式、勾选交互、快照形状（`v`/`items`/`selected_ids`/`cart_sig`）/ 指纹算法 | 既有 | **保持** | 非本单目标（#3108 / #3073 不回退） |

- **被翻转的既有断言：无。** 证据：`grep -c "旧格式" frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` = 0；`grep -rn "cart_checkout" frontend-mobile/scripts/page-smoke/` 的既有命中只做清理/写入，无任何用例断言"旧格式快照无交集 → 空"。既有 C1–C7 与 12 个 cart/checkout 用例断言的分支（勾选写入形状 / 只结算勾选项 / `cart_sig` 不匹配 / 无快照 / 已租出剔除 / 勾选框视觉 / 空态）**全部不在本单翻转范围内**，由 R1（C1–C7 同文件跑）+ R3（12 个文件）证明。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/utils/checkoutSelection.mjs`（唯一产品文件）**

```js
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
  const rows = cart.filter((item) => wanted.has(itemKey(item)))
  // #3110：旧格式快照（只有 items，无 selected_ids / cart_sig）无法校验时效；
  // 与当前购物车无交集即视为过期 —— 与 cart_sig 不匹配同口径，整体退回全量，
  // 绝不把可结算的购物车渲染成「购物车为空」。购物车本身为空时 rows 与 cart
  // 同为空，兜底不改变空态。
  return rows.length > 0 ? rows : cart
}
```
- 文件头语义注释补第三条：`* 旧格式快照（只有 items）与当前购物车无交集 → 全量（#3110，与指纹不匹配同口径）。`
- 签名、导出名、`CHECKOUT_SNAPSHOT_KEY`、`itemKey`、`cartSignature`、`buildCheckoutSnapshot` **一律不变**（两端 import 不变）。
- 禁止：平台判断、`storage` 访问、`Date`/随机量、在页面里另加兜底。

验证：R2（8 种输入形态）+ R1（页面行为）。

**B2 `frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` 追加 C8（R1）**

- 新增一个用例（**不动 C1–C7 任何断言**）：
  ```js
  it('C8 负例：旧格式快照（只有 items）与当前购物车无交集 → 两端整体退回全量', async () => {
    const legacy = { items: [{ instrument_id: 'inst-3', sn: 'SN-SMOKE-3', rent_qty: 30 }] }
    window.localStorage.setItem('cart_checkout', JSON.stringify(legacy))
    const weappText = await renderCheckout(WeappCheckout, '/weapp-checkout', '/weapp-checkout')
    expect(renderedRows(weappText)).toBe(2)
    expect(weappText).toContain('SN-SMOKE-2')
    expect(weappText).toContain('¥608.00')
    expect(weappText).not.toContain('购物车为空')
    cleanup()
    const h5Text = await renderCheckout(H5Checkout, '/checkout', '/checkout')
    ... 同组断言 ...
    emit(`LEGACY_SNAPSHOT_WEAPP_ROWS=${renderedRows(weappText)}`)
    emit(`LEGACY_SNAPSHOT_H5_ROWS=${renderedRows(h5Text)}`)
    emit(`LEGACY_SNAPSHOT_TOTAL=${h5Text.includes('¥608.00') && weappText.includes('¥608.00') ? 1 : 0}`)
    emit(`LEGACY_SNAPSHOT_EMPTY_STATE=${(countOf(weappText, '购物车为空') + countOf(h5Text, '购物车为空')) === 0 ? 0 : 1}`)
    // 修前规则自证伪：旧实现的 filter 无兜底 → 同一夹具得 0 行
    emit(`LEGACY_SNAPSHOT_PREFIX_ROWS=${legacy.items.map((i) => i.instrument_id).filter((k) => cart.some((c) => c.instrument_id === k)).length}`)
  })
  ```
- 判别力证明：`LEGACY_SNAPSHOT_PREFIX_ROWS=0` 与 `LEGACY_SNAPSHOT_WEAPP_ROWS=2` 成对出现 → 夹具能区分红绿，不是恒绿。

**B3 新增 `frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx`（R2，纯函数形态矩阵）**

- 直接 `import { resolveCheckoutItems } from '../../src/utils/checkoutSelection.mjs'`，逐个用例断言行数并用 `process.stdout` 发 token：
  1. 旧格式无交集 → `RESOLVE_LEGACY_NO_INTERSECTION=2`（**本单修复的核心**）
  2. 旧格式有交集 → `RESOLVE_LEGACY_OVERLAP=1`（保持交集，禁止被兜底放大成 2）
  3. 旧格式 `items: []` → `RESOLVE_LEGACY_EMPTY_ITEMS=2`（既有 `ids.length === 0 → cart`）
  4. 购物车为空 + 旧格式快照 → `RESOLVE_EMPTY_CART=0`（兜底不得造行）
  5. 无快照 → `RESOLVE_NO_SNAPSHOT=2`
  6. v1 `cart_sig` 不匹配 → `RESOLVE_SIG_MISMATCH=2`
  7. v1 `cart_sig` 匹配 + 只选 inst-1 → `RESOLVE_SIG_MATCH=1`
  8. 修前规则自证伪（复刻无兜底的旧表达式）→ `RESOLVE_PREFIX_RULE_LEGACY=0`
- 该文件不渲染、不 mock platform（纯函数无平台分支）。

**B4 新增 `scripts/verify-3110.sh`（`r1`–`r4`，source `scripts/verify-lib.sh`）**

- 首行 `verify_lib_provenance 3110`、末行 `verify_lib_finish 3110`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；照 `scripts/verify-3109.sh` 的结构（`node22_env` / `ensure_frontend_deps` / `run_vitest` / `strip_ansi` / `log_token` 整行锚定）。
- `r1` = `checkout-selection-3108.test.jsx` 单文件（C1–C8）→ 采集 `LEGACY_SNAPSHOT_*`、`WEAPP_ROWS`、`H5_ROWS`、`EXCLUDED_SN_ABSENT`、`TOTAL_SELECTED_ONLY`、`STALE_FALLBACK_ROWS`、`NO_SNAPSHOT_ROWS`、`R1_RENDER_ERRORS` + `R1_VITEST_EXIT`。
- `r2` = `checkout-selection-resolve-3110.test.jsx` 单文件 → 采集 8 个 `RESOLVE_*` + `R2_VITEST_EXIT`，并对模块源码做静态断言（`grep -c "rows.length"` ≥ 1 → `MODULE_HAS_EMPTY_FALLBACK=1`；`grep -c "cart.filter"` ≥ 1 → `MODULE_FILTERS_CURRENT_CART=1`）。
- `r3` = 12 个既有 cart/checkout 用例一次 vitest（`cart-checkbox-2616` / `cart-rented-out-label-2735` / `cart-header-2616` / `cart-item-nav-2963` / `cart-empty-state-3073` / `staff-cart-2962` / `cart-didshow-rented-3109` / `cart-reshow-h5-3109` / `checkout-address-save-2774` / `checkout-batch-total-2436` / `checkout-duplicate-address-2979` / `checkout-notice-styles-3081`）+ `git diff --name-only <fix>^ <fix>` 断言这 12 个文件未被本单改动 → `REGRESSION_FILES=12`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1`。
- `r4` = 文档口径静态断言（`docs/cases/cart.md` + `docs/spec/ui/ui.md` 各含「旧格式」回退条）+ 3 个变更前端文件 ESLint（`no-undef` 必须 0）→ `DOC_CART_LEGACY_FALLBACK=1`、`DOC_UI_LEGACY_FALLBACK=1`、`DOC_NO_EMPTY_STATE_PROMISE=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`。
- 不跑全量 `npm run smoke` / `go test ./...`（P20 禁止本地全量痕迹；全量由 Gate-Board #2450 承担）。

**B5 文档口径（两份，见 Core Update）**

- `docs/cases/cart.md`「批量结算取数（#3108）」补一条：
  `- **旧格式快照回退全量**：升级前的快照只有 items（无 selected_ids / cart_sig），与当前购物车无交集 → 视为过期，整体退回全量，不得渲染「购物车为空」`
  并在「## 验收」补一条：`- [ ] 旧格式快照（只有 items）与购物车无交集 → 结算页回落全量，不出现「购物车为空」`。
- `docs/spec/ui/ui.md` §2.7「批量结算取数（#3108…）」第三条回退后补：
  `- 旧格式快照（只有 items，无 selected_ids / cart_sig）与当前购物车无交集 → 整体退回全量（与指纹不匹配同口径；购物车本身为空时仍为空态）`

验证：R4。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 旧格式快照无交集 → 两端整体退回全量；同时 C1–C7 既有行为不回退（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/utils/checkoutSelection.mjs`、`frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx` | `bash scripts/verify-3110.sh r1` | 顾客 token；`cart_user-1` = 2 件（inst-1 / inst-2）；`cart_checkout` = `{items:[{instrument_id:'inst-3'}]}`（无 `selected_ids`/`cart_sig`）；另含 C2/C3（只选 inst-1）、C4（`cart_sig` 不匹配）、C5（无快照） | H5（`pages/Checkout.jsx` 真实渲染）+ weapp 形态（`pages-weapp/Checkout.jsx` + platform mock 取 `index.weapp`） | `LEGACY_SNAPSHOT_WEAPP_ROWS=2`、`LEGACY_SNAPSHOT_H5_ROWS=2`、`LEGACY_SNAPSHOT_TOTAL=1`、`LEGACY_SNAPSHOT_EMPTY_STATE=0`、`LEGACY_SNAPSHOT_PREFIX_ROWS=0`、`WEAPP_ROWS=1`、`H5_ROWS=1`、`EXCLUDED_SN_ABSENT=1`、`TOTAL_SELECTED_ONLY=1`、`STALE_FALLBACK_ROWS=2`、`NO_SNAPSHOT_ROWS=2`、`R1_RENDER_ERRORS=0`、`R1_VITEST_EXIT=0` | R1（`docs/evidence/3110/R1-render-legacy-snapshot.txt`） |
| R2 唯一判定的 8 种输入形态（纯函数单测，非 UI 行；`evidence_type: static` + Owner 豁免见 D8） | `frontend-mobile/src/utils/checkoutSelection.mjs`、`frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx` | `bash scripts/verify-3110.sh r2` | 直接调用 `resolveCheckoutItems(cart, snapshot)`：旧格式无交集 / 旧格式有交集 / 旧格式空 items / 购物车为空 / 无快照 / v1 指纹不匹配 / v1 指纹匹配 / 修前规则 | 两端共用的纯函数（无平台分支） | `RESOLVE_LEGACY_NO_INTERSECTION=2`、`RESOLVE_LEGACY_OVERLAP=1`、`RESOLVE_LEGACY_EMPTY_ITEMS=2`、`RESOLVE_EMPTY_CART=0`、`RESOLVE_NO_SNAPSHOT=2`、`RESOLVE_SIG_MISMATCH=2`、`RESOLVE_SIG_MATCH=1`、`RESOLVE_PREFIX_RULE_LEGACY=0`、`MODULE_HAS_EMPTY_FALLBACK=1`、`MODULE_FILTERS_CURRENT_CART=1`、`R2_VITEST_EXIT=0` | R2（`docs/evidence/3110/R2-resolve-matrix.txt`） |
| R3 既有 12 个 cart/checkout 渲染用例回归且未被本单改动（#3108 / #3109 / #3073 / #2962 / #2963 / #2735 / #2616 / #2774 / #2979 / #2436 / #3081 语义不回退） | `frontend-mobile/scripts/page-smoke/` 下 12 个既有 cart/checkout 用例文件（清单见 §3 B4） | `bash scripts/verify-3110.sh r3` | 修后 HEAD；同一 vitest 配置；`git diff --name-only <fix>^ <fix>` | H5 + weapp 形态（用例自带） | `REGRESSION_FILES=12`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1` | R3（`docs/evidence/3110/R3-cart-checkout-regression.txt`） |
| R4 文档口径（`docs/cases/cart.md` + `docs/spec/ui/ui.md` 的旧格式回退条）+ 变更源文件 ESLint 无 `no-undef` | `docs/cases/cart.md`、`docs/spec/ui/ui.md`、`frontend-mobile/src/utils/checkoutSelection.mjs`、`frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx` | `bash scripts/verify-3110.sh r4` | 修后 HEAD | 文档 + 静态检查（非 UI 行） | `DOC_CART_LEGACY_FALLBACK=1`、`DOC_UI_LEGACY_FALLBACK=1`、`DOC_NO_EMPTY_STATE_PROMISE=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0` | R4（`docs/evidence/3110/R4-docs-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3110.sh r1 > docs/evidence/3110/R1-render-legacy-snapshot.txt` | `docs/evidence/3110/R1-render-legacy-snapshot.txt` | exit 0；首行 provenance；含 `LEGACY_SNAPSHOT_WEAPP_ROWS=2`、`LEGACY_SNAPSHOT_H5_ROWS=2`、`LEGACY_SNAPSHOT_TOTAL=1`、`LEGACY_SNAPSHOT_EMPTY_STATE=0`、`LEGACY_SNAPSHOT_PREFIX_ROWS=0`、`WEAPP_ROWS=1`、`H5_ROWS=1`、`EXCLUDED_SN_ABSENT=1`、`TOTAL_SELECTED_ONLY=1`、`STALE_FALLBACK_ROWS=2`、`NO_SNAPSHOT_ROWS=2`、`R1_RENDER_ERRORS=0`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 13 个 token 全为期望值 | 去掉兜底（恢复 `return cart.filter(...)`）→ `LEGACY_SNAPSHOT_WEAPP_ROWS` 与 `LEGACY_SNAPSHOT_H5_ROWS` 变 `0` 且 `LEGACY_SNAPSHOT_EMPTY_STATE` 变 `1`；兜底写成"一律返回全量"→ C2/C3 的渲染行数变 2 行、`TOTAL_SELECTED_ONLY` 变 `0`；只在 H5 页面加兜底 → `LEGACY_SNAPSHOT_WEAPP_ROWS` 仍 `0`；夹具失去判别力 → `LEGACY_SNAPSHOT_PREFIX_ROWS` 与非零正向 token 相等；渲染抛错 → `R1_RENDER_ERRORS` 大于 `0` | dev |
| R2 | `bash scripts/verify-3110.sh r2 > docs/evidence/3110/R2-resolve-matrix.txt` | `docs/evidence/3110/R2-resolve-matrix.txt` | exit 0；首行 provenance；含 `RESOLVE_LEGACY_NO_INTERSECTION=2`、`RESOLVE_LEGACY_OVERLAP=1`、`RESOLVE_LEGACY_EMPTY_ITEMS=2`、`RESOLVE_EMPTY_CART=0`、`RESOLVE_NO_SNAPSHOT=2`、`RESOLVE_SIG_MISMATCH=2`、`RESOLVE_SIG_MATCH=1`、`RESOLVE_PREFIX_RULE_LEGACY=0`、`MODULE_HAS_EMPTY_FALLBACK=1`、`MODULE_FILTERS_CURRENT_CART=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 兜底让"购物车真空"也造假行 → `RESOLVE_EMPTY_CART` 大于 `0`；兜底顺带放大旧格式交集 → `RESOLVE_LEGACY_OVERLAP` 变 `2`；兜底覆盖 v1 指纹分支 → `RESOLVE_SIG_MISMATCH`/`RESOLVE_SIG_MATCH` 失配；兜底写在页面而非模块 → `MODULE_HAS_EMPTY_FALLBACK` 变 `0`；用快照内条目副本当结算行 → `MODULE_FILTERS_CURRENT_CART` 变 `0`；用例失败 → `R2_VITEST_EXIT` 非 `0` | dev |
| R3 | `bash scripts/verify-3110.sh r3 > docs/evidence/3110/R3-cart-checkout-regression.txt` | `docs/evidence/3110/R3-cart-checkout-regression.txt` | exit 0；首行 provenance；含 `REGRESSION_FILES=12`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一既有用例失败 → `REGRESSION_EXIT` 非 `0`；为适配本单改动这 12 个文件之一 → `REGRESSION_UNCHANGED` 变 `0`（验收规则不得随实现一起改）；删掉某用例文件 → `REGRESSION_FILES` 小于 `12` | dev |
| R4 | `bash scripts/verify-3110.sh r4 > docs/evidence/3110/R4-docs-eslint.txt` | `docs/evidence/3110/R4-docs-eslint.txt` | exit 0；首行 provenance；含 `DOC_CART_LEGACY_FALLBACK=1`、`DOC_UI_LEGACY_FALLBACK=1`、`DOC_NO_EMPTY_STATE_PROMISE=1`、`ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | 文档仍只写两条回退 → `DOC_CART_LEGACY_FALLBACK` 或 `DOC_UI_LEGACY_FALLBACK` 变 `0`；文档写成"旧格式一律全量"（口径扩张）→ `DOC_NO_EMPTY_STATE_PROMISE` 变 `0`；漏 import 或改坏模块 → `LINT_NO_UNDEF` 大于 `0` 且 `ESLINT_EXIT` 非 `0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`；`cart_user-1 = {items:[fixtures.cartItem, item2]}`（item2 = 同结构 + `instrument_id:'inst-2'`、`sn:'SN-SMOKE-2'`、`deposit:0`）；`cart_checkout = {"items":[{"instrument_id":"inst-3","sn":"SN-SMOKE-3","rent_qty":30}]}`（旧格式，无 `selected_ids`/`cart_sig`） | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-selection-3108.test.jsx`（包装于 `scripts/verify-3110.sh r1`） | `docs/evidence/3110/R1-render-legacy-snapshot.txt` | C8：weapp 与 H5 均渲染 2 行（`SN-SMOKE-1` + `SN-SMOKE-2` 各 1 次）、含 `¥608.00`、**不含**「购物车为空」；C2/C3 仍只渲染 1 行且含 `¥354.00`、不含 `¥608.00`；C4/C5 仍为 2 行；`LEGACY_SNAPSHOT_PREFIX_ROWS=0`（修前规则在同一夹具得 0 行 → 判别力成立） | 去掉模块兜底 → C8 得 0 行且出现「购物车为空」；兜底写成"旧格式一律全量"→ C2/C3 的 `TOTAL_SELECTED_ONLY` 变 `0`、渲染行数变 2 行 |
| R2 | 同 R1 的 `cart`；8 份快照输入（旧格式无交集 / 旧格式有交集 / 旧格式空 items / 空购物车 + 旧格式 / `null` / v1 指纹不匹配 / v1 指纹匹配只选 inst-1 / 修前表达式） | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-selection-resolve-3110.test.jsx`（包装于 `scripts/verify-3110.sh r2`） | `docs/evidence/3110/R2-resolve-matrix.txt` | 8 个形态返回行数分别为 `2 / 1 / 2 / 0 / 2 / 2 / 1 / 0`；模块源码含空结果兜底且仍按当前购物车过滤 | 兜底放大"购物车真空"→ 第 4 项不为 `0`；兜底吞掉旧格式交集 → 第 2 项不为 `1`；兜底覆盖 v1 分支 → 第 6/7 项失配 |
| R3 | 修后 HEAD 的 12 个既有 `*.test.jsx`（未改动） | `bash scripts/verify-3110.sh r3`（一次 vitest 跑 12 个文件） | `docs/evidence/3110/R3-cart-checkout-regression.txt` | 12 个文件全部 exit 0；`git diff --name-only <fix>^ <fix>` 不含这 12 个文件 | 改动任一既有用例以适配本单 → `REGRESSION_UNCHANGED` 变 `0` |
| R4 | 修后的 `docs/cases/cart.md`「批量结算取数」+ `docs/spec/ui/ui.md` §2.7 + 3 个变更前端文件 | `bash scripts/verify-3110.sh r4` | `docs/evidence/3110/R4-docs-eslint.txt` | 两份文档均含「旧格式」回退条（含"无交集 → 全量"与"购物车为空仍为空态"语义）；ESLint 对 3 个文件 exit 0、`no-undef` 计数 0 | 文档漏写旧格式条 → 对应 `DOC_*` 变 `0`；文档被写成"旧格式一律全量"→ `DOC_NO_EMPTY_STATE_PROMISE` 变 `0`；漏 import → `LINT_NO_UNDEF` 大于 `0` |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3110`）；`dirty=true` 视为证据无效（必须在 fix commit 后的干净树重跑）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3110` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r4 → r3 → r2 → r1`（`verify_lib_finish` 对账**全部**行），再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：旧格式快照的用户面回退只由 R1 承担；判定分支矩阵只由 R2 承担；既有用例不回退只由 R3 承担；文档口径与 lint 只由 R4 承担。禁止用「源码里 grep 到 `rows.length`」「构建通过」「R2 纯函数绿」替代 R1。
- **用户面语义**：断言对象是**渲染出来的条目（识别码）与应付合计金额（`¥608.00` / `¥354.00`）与「购物车为空」文案是否出现**，不是源码变量名。
- **token 采集**：测试经 `process.stdout` 输出独占一行的 `NAME=<int>`；runner 用**整行锚定**的 `log_token` 采集（避免失败报告里的源码片段被误判为 token）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3110/R1-render-legacy-snapshot.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3110/R2-resolve-matrix.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3110/R3-cart-checkout-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3110/R4-docs-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3110/pre-ready-3110.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3110/evidence.json`：`schema_version=1`、`issue=3110`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(` + `fireEvent`：旧格式快照（无交集）在 H5 与 weapp 两端均回落全量、不出现「购物车为空」；同文件 C1–C7 不回退；修前规则自证伪 |
| R2 | static | 唯一判定的纯函数形态矩阵（8 种输入）+ 模块源码静态断言（非 UI 行，Owner 豁免见 D8） |
| R3 | render | 既有 12 个 cart/checkout 用例的 jsdom 渲染回归（文件未被改动） |
| R4 | static | 两份文档口径静态断言 + ESLint（非 UI 行，Owner 豁免见 D8） |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **兜底唯一落点 = `resolveCheckoutItems`**；`pages/Checkout.jsx`、`pages-weapp/Checkout.jsx`、`pages/Cart.jsx` 一行不改。若在页面各补一次 `items.length === 0` 即两处复制判定，判红 | Architect（#3108 D1 唯一判定；`grep -c "rows.length"` 只允许出现在模块内） |
| D2 | **只翻转"旧格式无交集"这一形态**：旧格式**有交集**仍按交集结算，`cart_sig` 不匹配/无快照/空 `ids` 全部保持。任何"旧格式一律全量"的实现在 R2 第 2 项与 R1 的 C2/C3 上必红 | Architect（follow-up 只观察到空结算页；口径扩张需 Owner 决定，见 Out of Scope） |
| D3 | **兜底条件必须是"结果为空且购物车非空"**：`rows.length > 0 ? rows : cart` 天然满足（cart 空 → 两值皆空）。禁止写成 `snapshot` 为空即返回全量以外的任何早退，也禁止凭空造行 | Architect（§1 损坏输入规则 4） |
| D4 | **不引入平台分支/新依赖/新键**：模块保持纯函数、零 storage 访问、零 `Date`/随机量；两端 import 名称不变 | Architect（#3108 模块契约） |
| D5 | **不改既有用例**：C1–C7 与 R3 覆盖的 12 个文件不得改动（`REGRESSION_UNCHANGED` 为硬断言）；本单只**追加** C8 与新增 R2 用例文件 | 验收规则独立性（review Step 6.5） |
| D6 | **文档口径单一**：`docs/cases/cart.md` 与 `docs/spec/ui/ui.md` §2.7 必须写成同一句话（旧格式无交集 → 全量；购物车为空仍为空态），禁止只改一处 | Architect（#3108 Core Update 已确立双文档同源） |
| D7 | **口径权威**：`target_semantics` = 修后（旧格式无交集 → 整体退回全量）；`historical_baseline` = 修前（`return cart.filter(...)` → 0 行）。正向断言只允许 target，historical 仅用于 R1-C8 自证伪与 R2 第 8 项 | 本计划锁定（避免两套口径混用） |
| D8 | **UI static exemption（Owner 复核）**：R2/R4 是纯函数单测与文档/ESLint 静态断言（`evidence_type: static`），不适用 `render(` 形状要求；R1/R3 是行为级 `render(` 证据。selector 的 `WARN:CHECK_CAP dropped=...` 与 `WARN:CHECK_UNKNOWN_TAG scope:mobile`、以及 `frontend-diag` / `diag-feasibility` 的不适用性已在 §1 显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D9 | **不写本机专属状态**：计划只含仓库相对路径与内容锚点（`grep -c` / `git show` 可复现），不写某台机器的路径、进程或未入库文件 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |

### 11. Out of Scope

- **不把"任何无 `cart_sig` 的快照一律视为过期 → 全量"作为实施目标**：该口径会翻转"旧格式快照有交集"的既有语义（用户当时的勾选意图仍成立），本次未观察到该形态的错误；若 Owner 要求统一，另立 Issue 并在其中裁定旧格式交集语义（本单 R2 第 2 项锁定为 `1`，不受影响）。
- 不改 `buildCheckoutSnapshot` 的快照形状（`v` / `items` / `selected_ids` / `cart_sig`）、不改 `cartSignature` 指纹算法（键 + 租期）。
- 不改三个页面的接线、登录回跳/深链回退、下单成功后的快照清理（#3108 既有实现）。
- 不改结算页空态文案/样式（#3073「购物车为空」不回退），不新增控件、不改任何用户可见文案。
- 不改勾选框三态、已租出覆盖标签、热区、条目点击、身份阻断视图（#2616 / #2735 / #2834 / #2963 / #2962 不回退）。
- 不改后端批量下单与库存校验（服务端 `CreateOrder` 仍是硬边界），无 API / DB / migration 变更。
- `docs/cases/h5-weapp-differences.md` **不新增条目**：本单两端共用同一 `.jsx` + 同一判定，方向是消除差异而非登记差异。
- `docs/cases/cases.md` 购物车流程**不改**：该文档只写「结算页只包含勾选项（跨端一致，见 `docs/cases/cart.md`）」，细则已由 `docs/cases/cart.md` 承担，重复登记会制造第二口径。
- **不做 `npm run build:weapp` 产物探针**：本单不改页面/样式，产物不含该语义的判别信息；weapp 可达性由 R1 的 weapp 形态 `render(` 承担（#3108 的 R2 已证明该模块进入 weapp 产物，本单不改其导出/接线）。
- **真机回执不作为矩阵行**：本机无法产生"升级瞬间 localStorage 仍旧格式"的真机证据。若 Owner 需要真机复核，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3110` 生成 `[Ops-Followup of #3110]`（仅 `waitForConfirm`，无 `status:*`，不进流水线），不得写成本单已完成。
- 不跑全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）。

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 从历史链接/深链回 `/checkout` 看到「购物车为空」，而购物车明明有货 | 版本升级瞬间 localStorage 仍是修前写入的 `{items:[…]}`，且其中条目已不在当前购物车 | `resolveCheckoutItems` 末行 `return cart.filter(...)` 无空结果兜底；旧格式无 `cart_sig` → 过期判定被跳过 | #3108 冻结合同只枚举了「`cart_sig` 不匹配」与「无快照」两条回退，旧格式形态无用例 | 任何"外部/localStorage 输入缺字段"的解析器（`addressFlow.mjs`、购物车合并） | 唯一判定 `resolveCheckoutItems` | R1 C8（修后 2 行）/ `LEGACY_SNAPSHOT_PREFIX_ROWS=0`（修前 0 行） | 空结果兜底 + R2 8 形态矩阵 |
| 兜底写成"旧格式一律全量"，把用户只勾 1 件变成结算全部 | 图省事按"缺指纹即过期"一刀切 | 未区分"无交集"与"有交集"两种旧格式形态 | 无旧格式交集用例 | 所有"缺字段即降级"的宽松实现 | 判定条件（只对空结果兜底） | R2 `RESOLVE_LEGACY_OVERLAP=1` + R1 `TOTAL_SELECTED_ONLY=1` | D2 + R2 第 2 项 |
| 兜底在购物车真的为空时造出结算行 | 购物车已清空但残留旧格式快照 | 兜底条件写成"结果为空即返回全量"，未区分购物车是否为空 | 无"空购物车 + 快照"用例 | 任何"空集合兜底"逻辑 | 判定条件（`rows.length ? rows : cart`） | R2 `RESOLVE_EMPTY_CART=0` | D3 + R2 第 4 项 |
| 只在 H5 页面里修，weapp 仍空结算 | 两端各自实现兜底 | 判定被复制到页面层 | 无跨端同一夹具对照 | 所有共享 `.jsx` + 平台分叉的取数 | 共享模块 | R1 的 weapp 与 H5 旧格式回退 token 均为 2 行（成对断言） | D1 + `MODULE_HAS_EMPTY_FALLBACK=1` |
| 兜底后把快照内条目副本当结算行（旧价格/旧租期） | 用 `snapshot.items` 直接渲染 | 未回流当前购物车行 | 无"快照条目字段被篡改"用例 | #3108 D2 回流口径的所有消费点 | 唯一判定 | R2 `MODULE_FILTERS_CURRENT_CART=1` | 模块静态断言 |
| 证据只 grep 源码「有 rows.length」就宣告通过 | 图省事跳过渲染 | 把"代码存在"当"行为正确" | 无 | 所有前端缺陷 | 证据形态 | R1 真实 `render(` 两端 2 行 + `R1_RENDER_ERRORS=0` | R1/R2/R3 分工（§7 归属） |
| 夹具恒绿（正负两态同值）导致用例无判别力 | 只断言"页面没崩" | 缺修前规则自证伪 | 无 | 所有回归用例 | 用例设计 | `LEGACY_SNAPSHOT_PREFIX_ROWS=0` 与 `LEGACY_SNAPSHOT_WEAPP_ROWS=2` 并存；R2 `RESOLVE_PREFIX_RULE_LEGACY=0` | 每个新用例内嵌前缀规则断言 |
| 文档只补一处，`ui.md` 与 `cart.md` 口径分叉 | 只改用例文档 | 双文档同源要求被忽略 | 无文档断言 | #3108 已确立的双文档口径 | 文档 | R4 `DOC_CART_LEGACY_FALLBACK=1` 与 `DOC_UI_LEGACY_FALLBACK=1` 同时要求 | D6 + R4 |
| 为让用例过而改既有 C1–C7 或其他 12 个用例 | 实现与既有断言冲突 | 验收规则被实现牵着走 | 无文件改动断言 | 所有"改测试凑绿"的返工 | 流程 | R3 `REGRESSION_UNCHANGED=1` | D5 |

### Files（变更文件清单）

- `frontend-mobile/src/utils/checkoutSelection.mjs`（唯一产品文件：空结果兜底 + 语义注释补第三条）
- `frontend-mobile/scripts/page-smoke/checkout-selection-3108.test.jsx`（追加 C8 旧格式负例；C1–C7 不动）
- `frontend-mobile/scripts/page-smoke/checkout-selection-resolve-3110.test.jsx`（新增：纯函数 8 形态矩阵，R2）
- `scripts/verify-3110.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/cases/cart.md`（「批量结算取数」补旧格式回退 + 验收补项）
- `docs/spec/ui/ui.md`（§2.7 补旧格式回退，核心文档同步）
- `docs/evidence/3110/plan.md`（本计划存档）
- `docs/evidence/3110/R1-render-legacy-snapshot.txt`
- `docs/evidence/3110/R2-resolve-matrix.txt`
- `docs/evidence/3110/R3-cart-checkout-regression.txt`
- `docs/evidence/3110/R4-docs-eslint.txt`
- `docs/evidence/3110/evidence.json`
- `docs/evidence/3110/changed-files.txt`
- `docs/evidence/3110/work-summary.md`
- `docs/evidence/3110/pre-ready-3110.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3110.sh r1`（H5 + weapp 旧格式回退与 C1–C7 不回退）/ `r2`（纯函数 8 形态 + 模块静态断言）/ `r3`（12 个既有用例回归且文件未改动）/ `r4`（双文档口径 + ESLint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3110 --summary-file docs/evidence/3110/work-summary.md --changed-files docs/evidence/3110/changed-files.txt --evidence-file docs/evidence/3110/evidence.json --report docs/evidence/3110/pre-ready-3110.json`
- 全量：`go build ./...` 编译冒烟本地执行（本单无 Go 改动，仍按仓约定跑）；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担。
- 前端 lint：`cd frontend-mobile && npx eslint src/utils/checkoutSelection.mjs scripts/page-smoke/checkout-selection-3108.test.jsx scripts/page-smoke/checkout-selection-resolve-3110.test.jsx`（包在 `r4` 内）。

### Workload

- Size: S
- Basis: 1 个产品源文件（单函数 1 处兜底 + 注释）、1 个既有用例追加 1 个 case、1 个新纯函数用例文件、1 个证据 runner、2 份文档；4 条证据行；无后端、无 migration、无 API 契约、无 DB、无跨仓依赖。
- Confidence: high（缺陷已在唯一判定上以 Node 直调复现；两端消费点只调用该函数，修复面收敛；`#3108` 的 C1–C7 与 12 个既有用例提供回归护栏）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.7「批量结算取数（#3108…）」 | 三条回退：`cart_sig` 不匹配 → 全量；无快照 → 全量；跟勾选 0 件 disabled | 补第三条回退：「旧格式快照（只有 `items`，无 `selected_ids` / `cart_sig`）与当前购物车无交集 → 整体退回全量（与指纹不匹配同口径；购物车本身为空时仍为空态）」 | 该条是 #3108 D3「过期 → 整体退回全量」的**补全**（旧格式无指纹可校验），不是新业务口径；核心文档缺此条会让审计把"空结算页"当成合法行为 |
| `docs/cases/cart.md`「批量结算取数（#3108）」+「## 验收」 | 6 条口径，无旧格式条目；验收无对应项 | 补一条旧格式回退口径 + 验收项「旧格式快照与购物车无交集 → 结算页回落全量，不出现『购物车为空』」 | 用例文档是该行为的判据来源，缺条即无验收锚点（follow-up finding 正是在此缺口下产生） |

*Model: DeepSeek V4.1 Flash 1017*

