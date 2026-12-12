## Accepted Plan (Rev 1) — #3359 购物车条目：天数步进器移到封面图下，单项删除改为条目右上角 ×

Issue: #3359 — [Task] Cart item: days under cover image, delete as top-right X
Checks-Index: v1
Tags: code:jsx, scope:mobile, ui-layout

> **Architect 裁定摘要（只读核对 `origin/develop` @ `e7217e1f4`）**
>
> 1. **Issue 现象属实，根因是「同一行塞了两块不可压缩内容」**：`frontend-mobile/src/pages/Cart.jsx:569-593` 的条目首行是
>    `flex items-start justify-between`，左格为识别码块（`flex-1 min-w-0`，`:570-585`），右格为租期步进器（`flex-shrink-0 ml-2`，`:586-592`）。
>    卡片可用宽度被三块固定宽度吃掉：勾选热区 `40`（`:521`）+ 封面列 `80`（`:538`）+ 步进器实测约 `88`。
>    识别码块只剩约 `100px`，而识别码本身按 `whiteSpace: normal` + `wordBreak: break-all`（`:578-579`，`#2963` 口径）**允许折行**，因此必然折行。
>    修法只能是**把步进器移出该行**，不能靠压缩字号或截断识别码（截断会推翻 `#2963` 的「识别码全文」契约）。
> 2. **删除改为右上角 × 与既有规格一致**：`docs/spec/ui/ui.md:1144` 早就写明「每个乐器项右侧有删除按钮」，但实现从 `#2834` 起把「删除」放在封面图下方
>    （`Cart.jsx:563`）。Issue 要求的右上角 × 是把实现拉回规格方向，并顺带把左列让给步进器，因此**不是**规格冲突，而是规格补齐 + 实现纠偏。
> 3. **Issue 文本有两处读法，本计划取「右上角」口径并锁定**：原文同时写了「放在天数选择的右边」与「也就是整个项目的右上角」。本计划按后者落地：
>    左列 = 封面图 + 其正下方的天数步进器；右列首行 = 识别码块（占满剩余宽度）+ 行末右上角 `×`。
>    这一读法同时满足「识别码不再折行」的目标，因为右列首行只剩「识别码块 + 32px 的 ×」两块；
>    若按「× 紧贴步进器右侧」落地，× 会落到条目左下方，既不符合「右上角」，也没有为识别码让出宽度。该裁定登记在 Decision Lock D1。
> 4. **H5 与 weapp 同源，不存在跨端分叉**：weapp 走薄壳 `frontend-mobile/src/pages-weapp/cart/index.tsx`（`export { default } from '../../pages/Cart'`），
>    与本单改的 `frontend-mobile/src/pages/Cart.jsx` 是同一份业务组件；本单不新增 `pages-weapp` 专用实现，也不新增原生 HTML 标签。
> 5. **证据形态**：R1 = jsdom 真实 `render(` + `fireEvent` 的 DOM 结构/几何/行为断言（含旧布局自证伪）；R2 = weapp 构建产物锚点窗口探针（含原生标签 0、新增禁区类 0、修前形态不可命中）；
>    R3 = `docs/spec/ui/ui.md` §2.7 契约口径；R4 = 既有 7 个 cart 冒烟用例回归（其中 1 个按本单语义翻转「删除」断言，其余 6 个文件逐字不变）。真机像素观感不在本单证据面内（Out of Scope）。

### 0. 现状判定（逐条，`origin/develop` @ `e7217e1f4`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Cart.jsx:569-593` | 条目首行 `<View className="flex items-start justify-between">`，左格识别码块 `flex-1 min-w-0`，右格步进器 `flex-shrink-0 ml-2` | **本单主缺陷**：步进器与识别码抢同一行 |
| 2 | `frontend-mobile/src/pages/Cart.jsx:586-592` | 步进器：`border border-zinc-200 rounded-full h-7 px-1` + 三个 `Text`（`—` / `{days}天` / `+`），`!rentedOut` 时渲染 | **整体迁移**到封面图下方（左列），行为（`adjustRentDays`）不变 |
| 3 | `frontend-mobile/src/pages/Cart.jsx:538-564` | 左列 `flex flex-col items-center flex-shrink-0`，`width: 80`；子元素 = 封面（`:539-562`）+ 「删除」`Text`（`:563`） | 左列容器与封面**保持**；「删除」`Text` 由步进器替换 |
| 4 | `frontend-mobile/src/pages/Cart.jsx:563` | `<Text className="text-xs text-red-500 font-bold mt-1" onClick={() => handleRemove(itemId)}>删除</Text>` | **移除**（改为右列首行右上角 `×`） |
| 5 | `frontend-mobile/src/pages/Cart.jsx:317-325` | `handleRemove(itemId)`：`dialog.confirm('确定要删除该乐器吗？')` → 过滤 items → 写 storage → 清 selected → `eventBus.emit('cartUpdated')` | **逐行保持不变**（本单只改入口控件，不改删除语义与文案） |
| 6 | `frontend-mobile/src/pages/Cart.jsx:511` | `const days = item.rent_qty || item.days || 30` | 保持（步进器复用同一取值） |
| 7 | `frontend-mobile/src/pages/Cart.jsx:576-580` | 识别码 `whiteSpace: 'normal'` + `wordBreak: 'break-all'`（`#2963`「识别码全文」契约） | **保持**：本单靠让出行宽止血，不得改为 `truncate` / `nowrap` |
| 8 | `frontend-mobile/src/pages-weapp/cart/index.tsx` | 薄壳 `export { default } from '../../pages/Cart'` + `PageShell` + `useIdentityGuard` | 保持：H5 与 weapp 同一 `.jsx`，本单无跨端分叉 |
| 9 | `docs/spec/ui/ui.md:1144` | 「**单项删除**：每个乐器项右侧有删除按钮，点击从购物车移除」 | **改写**为右上角 `×` 口径，并新增条目布局契约条目 |
| 10 | `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx:219` | `fireEvent.click(deepestByText(container, '删除'))` | **被翻转的既有断言**：`删除` 文本不再存在，必须改为点 `[data-testid="cart-item-remove"]` |
| 11 | `frontend-mobile/scripts/page-smoke/` 其余 6 个 cart 用例 | `cart-checkbox-2616` / `cart-didshow-rented-3109` / `cart-empty-state-3073` / `cart-header-2616` / `cart-rented-out-label-2735` / `cart-reshow-h5-3109` | **逐字不改**，由 R4 证明未回归 |
| 12 | `frontend-mobile/src/pages/Cart.jsx:434-442` | 头部「删除所选(N)」批量删除（`#2042`） | 保持（与本单单项删除无关） |

**结论**：本单 = 一个条目的两个控件换位（步进器进左列、删除改右上角 `×`）+ 一条规格口径 + 一条既有断言翻转 + 可证伪的结构/产物证据。
零后端、零接口、零新增接口调用、零跨端分叉、零文案改写（删除确认弹窗文案逐字不变）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面（唯一实现点）：`frontend-mobile/src/pages/Cart.jsx`，`grep -n 'flex items-start justify-between' frontend-mobile/src/pages/Cart.jsx` = 1（条目首行）；
     `grep -c 'adjustRentDays' frontend-mobile/src/pages/Cart.jsx` = 3（定义 `:266` + 原两处调用 `:588` / `:590`）。
  2. 规格权威：`docs/spec/ui/ui.md` §2.7「购物车页」（`:1102-1200`），其中 `:1144` 单项删除、`:1187-1193` 条目点击进详情与识别码全文。
  3. 跨端同一源：`frontend-mobile/src/pages-weapp/cart/index.tsx`（薄壳）+ `frontend-mobile/src/pages/cart/index.tsx`（H5 薄壳）都 `export { default } from '../Cart'`。
  4. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js` 别名）、`scripts/page-smoke/setup.js`（全局 `installFetchMock` + 顾客/员工 token 工具）、
     `scripts/page-smoke/fixtures.js` 的 `cartItem`（`instrument_id=inst-1`、`rent_qty=30`、`stock_status=available`）、`scripts/page-smoke/cart-item-nav-2963.test.jsx`（DOM 结构 + `fireEvent` + `useLocation` 探针手法）。
  5. 证据 runner 约定（`#3046`）：`scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`），token 唯一来源是本计划 `### Evidence Contract`。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c 'flex items-start justify-between' frontend-mobile/src/pages/Cart.jsx` = 1；
  2. `grep -c "onClick={() => handleRemove(itemId)}" frontend-mobile/src/pages/Cart.jsx` = 1（修前单项删除的唯一入口在封面图下方 `:563`；头部批量删除走 `handleBatchDelete`，不计入）；
  3. `grep -c "cart-item-days" frontend-mobile/src/pages/Cart.jsx` = 0 且 `grep -c "cart-item-remove" frontend-mobile/src/pages/Cart.jsx` = 0（修前无这两个 testid）；
  4. `grep -c "deepestByText(container, '删除')" frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` = 1（被翻转断言的精确位置，修前）；
  5. `test ! -f frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx` 且 `test ! -f scripts/verify-3359.sh`；
  6. `grep -c 'each rental item' docs/spec/ui/ui.md` = 0（无英文残留口径需要同步）。
- **损坏输入拒绝规则（负例设计的依据）**
  1. 删除确认文案 `确定要删除该乐器吗？` 与 `handleRemove` 的 storage/事件副作用必须逐字保留；任何「点了就删、不确认」的实现判红（R1 的 no-nav 与 confirm 两态）。
  2. 识别码块不得出现 `truncate` / `nowrap`；`#2963` 的「全文可见」判据 `fullCodeVisible` 必须仍然为真（R4 既有用例覆盖）。
  3. 已租出条目（`stock_status !== 'available'`）仍不得渲染步进器（`#1659` 语义），但删除入口必须仍在（修前后都可用删除）。
  4. 勾选热区、封面进详情、阶梯价格块进详情三处可点区域与「不导航」边界的划分不得变化。
  5. 步进器 `+` / `—` 仍必须触发 `adjustRentDays`（1..365 夹紧逻辑不变）。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：无法测像素位置。R1 断言的是**结构与显式几何契约**（DOM 父子/兄弟顺序、`style.width`/`style.height`/`boxSizing`/`borderStyle`、文本、点击行为），不是视觉像素；像素观感由 R2 产物 + `ui.md` 口径共同钉住，真机回执见 Out of Scope。
  2. **weapp 产物模板化**：`dist-weapp/pages-weapp/cart/index.wxml` 只有 `<import src="../../base.wxml"/><template is="taro_tmpl" .../>`，静态标记不在 wxml 里，探针必须落在编译产物 JS，且必须**锚点 + 窗口截断**（整文件 grep 会被「删除所选」「确定要删除该乐器吗」等同文件字符串污染而恒真）。
  3. 树内 `frontend-mobile/dist-weapp` 是旧构建（无 `cart-item-sn` / `cart-item-title` 等 `#2963` 起的 testid），R2 必须 `rm -rf dist-weapp` 后重建；Taro v4 在 Node 24 下报 `module is not defined`，必须 Node 22。
  4. `verify_lib_emit` 只接受 `TOKEN=<数字>` 形态，token 值一律用 0/1/32 这类整数，禁止字符串值。
  5. 重命令（vitest / `npm run build:weapp`）经 `heavy-run.sh` 走 host 锁；锁只包单条命令，不包整个 runner。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 租期步进器的位置 | 右列首行右侧（与识别码同行） | **迁移**到封面图正下方（左列第二个子元素） | Issue 主诉 + §0 第 1/2 条 |
| F2 | 单项删除入口 | 封面图下方红色文字「删除」 | **改为**条目首行右上角 `×`（`data-testid="cart-item-remove"`） | Issue 期望 + `ui.md:1144` 既有口径 |
| F3 | 删除行为与文案 | `dialog.confirm('确定要删除该乐器吗？')` → 过滤 → 写 storage → 清 selected → 广播 | **逐字保持** | §0 第 5 条 |
| F4 | 识别码排版 | `whiteSpace: normal` + `wordBreak: break-all`（允许折行、全文可见） | **保持**（本单靠加宽止血，不截断） | §0 第 7 条 + `#2963` |
| F5 | 识别码块宽度 | 约 `100px`（被步进器压缩） | **变宽**：右列首行只剩识别码块 + 32px `×` + 4px 间隔 | Issue 主诉 |
| F6 | 已租出条目的步进器 | 不渲染（`!rentedOut`） | **保持** | `#1659` 语义 |
| F7 | 已租出条目的删除入口 | 可用（红色「删除」） | **保持可用**（改为右上角 `×`） | 删除与库存状态无关 |
| F8 | 勾选热区 / 封面进详情 / 阶梯价格块进详情 | 可点且不误触删除 | **位置与语义保持** | `#2834` / `#2963` |
| F9 | 既有断言 `cart-item-nav-2963.test.jsx:219` 点「删除」不导航 | 依赖「删除」文本 | **翻转**：改为点 `[data-testid="cart-item-remove"]` 并保留 `H5_DELETE_NO_NAV=1` 断言 | 本单语义变更（文本已不存在） |
| F10 | 其余 6 个 cart 冒烟用例 | 全绿 | **不改文件**，R4 回归 | §0 第 11 条 |

- **被翻转的既有断言（强制登记）**
  - `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx:219`
    - 旧期望：`fireEvent.click(deepestByText(container, '删除'))` → 断言 `probe(container)` 为 `null`，`emit('H5_DELETE_NO_NAV=1')`。
    - 新期望：`fireEvent.click(container.querySelector('[data-testid="cart-item-remove"]'))` → 仍断言 `probe(container)` 为 `null`，`emit('H5_DELETE_NO_NAV=1')`（**语义不变，选择器随控件更新**）。
    - 理由：`删除` 文本节点在本单被 `×` 取代（F2），旧选择器必然 `expect(nodes.length).toBeGreaterThan(0)` 失败；不翻转即红，翻转后仍守「删除不导航」。
    - 同步更新该文件的三处注释（`:4`、`:104`、`:192`）以反映「删除（×）」与 testid 存在，注释不得残留「（步进器 +/— 与「删除」没有 testid）」的旧描述。
  - 无其他被翻转断言：`grep -rn "'删除'" frontend-mobile/scripts/page-smoke/` 只命中该文件 1 处（`cart-header-2616` 断言的是「删除所选(12)」复合文本，不受影响）。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/Cart.jsx:563`（左列）**：删除封面图下方的「删除」`Text`，改为条件渲染租期步进器（`!rentedOut`），并新增 `data-testid="cart-item-days"`：
- 容器：`width: 80`、`height: 30`、`marginTop: 6`、`boxSizing: 'border-box'`（weapp 无 preflight，`#1514`）、`borderWidth: 1` + `borderStyle: 'solid'`（weapp 只写 width/color 不渲染，`#2616` 教训）+ `borderColor: '#E4E4E7'` + `borderRadius: 15` + `backgroundColor: '#FFFFFF'` + `className="flex items-center"`；
- 左/右热区：两个 `View`（`data-testid="cart-days-minus"` / `data-testid="cart-days-plus"`）各 `width: 26`、`height: 28`、`display: flex` + 居中，`onClick` 分别调用 `adjustRentDays(itemId, -1)` / `adjustRentDays(itemId, 1)`；内部 `Text` 保持 `—` / `+` 字形与配色（`#A1A1AA` / `#3F3F46`，`fontSize: 14`、`fontWeight: 'bold'`）；
- 中间值：`View`（`flex: '1 1 0%'` + `minWidth: 0` + `textAlign: 'center'`）包一层 `Text`（`data-testid="cart-days-value"`，`fontSize: 11`、`fontWeight: 900`、`color: '#18181B'`，内容 `{days}天`）。
- 说明：`textAlign` 落在 `View` 块级盒上（`#2735` 口径：`Text` 是内联元素）；热区 26×28 略小于 32，是因为左列固定 80 且**不得再压缩识别码**（D2）。
- 验证：R1（`CART_DAYS_BELOW_COVER` / `CART_DAYS_NOT_IN_TITLE_ROW` / `CART_STEPPER_STILL_WORKS`）+ R2（`PRODUCT_DAYS_ANCHOR`）。

**B2 `frontend-mobile/src/pages/Cart.jsx:569-593`（右列首行）**：移除原步进器块（`:586-592`），在识别码块之后追加右上角删除控件：
`<View data-testid="cart-item-remove" onClick={() => handleRemove(itemId)} style={{ width: 32, height: 32, flexShrink: 0, marginLeft: 4, display: 'flex', alignItems: 'center', justifyContent: 'center' }}><Text style={{ fontSize: 22, lineHeight: '22px', color: '#A1A1AA' }}>×</Text></View>`
- 该 `View` 是首行的**最后一个子元素**、且首行是右列的**第一个子元素** → 结构上即「条目右上角」（D1）。
- `lineHeight` 用字符串 `'22px'`（AGENTS.md：数字 = 倍数陷阱）；控件不在识别码块/价格块的可点进详情区内，`×` 不会触发导航。
- 已租出条目同样渲染该控件（F7）。
- 验证：R1（`CART_TITLE_ROW_TWO_CELLS` / `CART_REMOVE_TOP_RIGHT` / `CART_REMOVE_GLYPH_X` / `CART_REMOVE_HIT_32` / `CART_REMOVE_NO_NAV` / `CART_REMOVE_CONFIRM_DELETE` / `CART_RENTED_ROW_KEEPS_X`）+ R2（`PRODUCT_REMOVE_ANCHOR` / `PRODUCT_REMOVE_GLYPH`）。

**B3 `docs/spec/ui/ui.md` §2.7（`:1144` 改写 + `:1200` 之后新增条目）**：
- 把「**单项删除**：每个乐器项右侧有删除按钮，点击从购物车移除」改写为「**单项删除**：每个乐器项**右上角**有 `×` 控件（`data-testid="cart-item-remove"`），点击弹出确认后从购物车移除」；
- 新增 `- **条目布局契约（#3359，用户可见契约；H5 与 weapp 同源，frontend-mobile/src/pages/Cart.jsx）**` 条目：租期步进器位于**封面图正下方**（左列，宽 80、高 30、`border-box`、热区 26×28）；识别码块独占首行剩余宽度，**禁止**再与步进器同行；单项删除为条目**右上角** `×`（32×32 热区，`lineHeight` 必须写像素字符串）；删除确认文案与副作用、识别码全文（#2963）、已租出标签（#2735）均不变；已租出条目只隐藏步进器，删除入口保留。
- 验证：R3。

**B4 新增 `frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx`**（jsdom 真实 `render(` + `@testing-library/react` + `fireEvent`）：
- 夹具：`beforeEach` 设顾客 token（`customerToken()`）+ `seedCart([fixtures.cartItem])`；`afterEach` `cleanup()` + `vi.unstubAllGlobals()` + `vi.restoreAllMocks()`；platform mock 沿用 `cart-item-nav-2963` 的 `vi.mock('../../src/platform', ...)` + `__envState.miniProgram = false` 写法；重复导航探针 `Probe`（`useLocation`）与 `MemoryRouter` 渲染。
- R1-1 结构：`leftCol = days.parentElement`，断言 `leftCol.children[0] === cover`、`leftCol.children[1] === days`（→ `CART_DAYS_BELOW_COVER`）；`titleRow.contains(days) === false`（→ `CART_DAYS_NOT_IN_TITLE_ROW`）；`days.style.width === '80px'`、`boxSizing === 'border-box'`、`borderStyle === 'solid'`。
- R1-2 首行两格：`titleRow.children.length === 2` 且 `titleRow.children[1] === remove`（→ `CART_TITLE_ROW_TWO_CELLS`）；`rightCol.children[0] === titleRow`、`remove === titleRow.children[titleRow.children.length - 1]`（→ `CART_REMOVE_TOP_RIGHT`）。
- R1-3 × 控件：文本 `.trim() === '×'`（→ `CART_REMOVE_GLYPH_X`）、`style.width === '32px'` 且 `style.height === '32px'`（→ `CART_REMOVE_HIT_32`）。
- R1-4 不导航 + 取消：`vi.spyOn(platformMock.dialog, 'confirm').mockResolvedValue(false)`，点 `×` 后 `probe` 为 `null` 且条目仍在（→ `CART_REMOVE_NO_NAV`）；再以 `mockResolvedValue(true)` 点击，条目移除且 `localStorage` 的 `cart_user-1` 条目数为 0（→ `CART_REMOVE_CONFIRM_DELETE`）。
- R1-5 步进器仍可用：点 `cart-days-plus` 后文本含 `31天`，再点 `cart-days-minus` 回到 `30天`（→ `CART_STEPPER_STILL_WORKS`）。
- R1-6 已租出形态：`seedCart([fixtures.cartItem, rentedItem])` + `stubRentedInstrument()`（沿用 `cart-item-nav-2963` 的 fetch 桩），等 `已被租出` 出现后断言该行无 `cart-item-days`、有 `cart-item-remove`（→ `CART_RENTED_ROW_KEEPS_X`）。
- R1-7 旧文本消失：`Array.from(container.querySelectorAll('*')).filter(el => el.textContent.trim() === '删除').length === 0`（→ `CART_OLD_DELETE_TEXT_GONE`；注意用**精确等于**，不得误伤「删除所选(1)」）。
- R1-8 自证伪：用旧形态静态片段（首行右侧步进器 + 封面下「删除」）跑同一组结构判据，断言判据为假（→ `CART_OLD_LAYOUT_RED`），证明 R1-1/R1-2/R1-7 不是恒真。
- 负例（全局）：`VITEST_EXIT=0` 由 runner 读取 vitest 退出码。
- 验证：R1。

**B5 `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（翻转既有断言）**：按 §2 F9 改 `:219` 的点击目标为 `[data-testid="cart-item-remove"]`，保留 `expect(probe(container)).toBeNull()` 与 `H5_DELETE_NO_NAV=1`；同步 `:4` / `:104` / `:192` 注释。
- 验证：R4（`CART_FLIPPED_DELETE_ASSERT`）。

**B6 新增 `scripts/verify-3359.sh`**：`r1`–`r4` 四个子命令，`source scripts/verify-lib.sh`；产物首行 `verify_lib_provenance 3359`、末行 `verify_lib_finish 3359`（自动按合同对账，不一致即 `RESULT: FAIL`）。
- `r1`：`cd frontend-mobile` + Node 22 跑 `node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/cart-item-layout-3359.test.jsx --reporter=verbose`（经 `heavy-run.sh`），采集 13 个 `CART_*` token 与 `VITEST_EXIT`。
- `r2`：`rm -rf dist-weapp` + Node 22 `npm run build:weapp`（经 `heavy-run.sh`），解析唯一含 `cart-item-remove` 的产物 JS（要求命中文件数恰为 1），做锚点窗口断言；并对 `frontend-mobile/src/pages/Cart.jsx` 的 diff 新增行做禁区类扫描；再对 `git show <fix^>:frontend-mobile/src/pages/Cart.jsx` 断言修前无 `cart-item-remove` 锚点（自证伪）。
- `r3`：静态断言 `docs/spec/ui/ui.md` §2.7 的新口径（含「封面图正下方」「右上角」「`×`」「H5 与 weapp 同源」），并断言旧的「每个乐器项右侧有删除按钮」原句已不存在。
- `r4`：跑 7 个既有 cart 冒烟文件（含 B5 翻转后的那个），断言 `git diff --name-only <fix^> <fix>` 中这 7 个文件只有 `cart-item-nav-2963.test.jsx` 一个被改动（其余 6 个逐字不变），并断言翻转行在选择器上已更新。
- 验证：R1–R4 各自产物。

**B7 证据产物**：`docs/evidence/3359/{plan.md,R1-render-layout.txt,R2-weapp-artifact.txt,R3-docs.txt,R4-cart-regression.txt,evidence.json,changed-files.txt,work-summary.md,pre-ready-3359.json}`（`/work` 在 fix commit 之后生成并提交）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 条目布局结构/几何/行为（jsdom 真实 `render(` + `fireEvent`）：步进器在封面下、首行两格、右上角 ×、删除两态、步进器仍生效、已租出保留 ×、旧文本消失、旧布局自证伪 | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx` | `bash scripts/verify-3359.sh r1` | 顾客 token + `cart_user-1` 单条 `fixtures.cartItem`；对照 `rentedItem` 形态；对照旧布局片段 | H5/weapp 共用 `.jsx`（jsdom 渲染，`@tarojs/components` → `taro-shim`） | `CART_DAYS_BELOW_COVER=1`、`CART_DAYS_NOT_IN_TITLE_ROW=1`、`CART_TITLE_ROW_TWO_CELLS=1`、`CART_REMOVE_TOP_RIGHT=1`、`CART_REMOVE_GLYPH_X=1`、`CART_REMOVE_HIT_32=32`、`CART_REMOVE_NO_NAV=1`、`CART_REMOVE_CONFIRM_DELETE=1`、`CART_STEPPER_STILL_WORKS=1`、`CART_RENTED_ROW_KEEPS_X=1`、`CART_OLD_DELETE_TEXT_GONE=1`、`CART_OLD_LAYOUT_RED=1`、`VITEST_EXIT=0` | `docs/evidence/3359/R1-render-layout.txt` |
| R2 weapp 构建产物探针：两个新锚点存活、× 字形进产物、原生标签 0、新增禁区类 0、修前形态不可命中 | `frontend-mobile/src/pages/Cart.jsx`、`dist-weapp` 的购物车页面编译产物 | `bash scripts/verify-3359.sh r2` | `rm -rf dist-weapp` 后 Node 22 `npm run build:weapp`；锚点窗口断言 | weapp | `WEAPP_BUILD_EXIT=0`、`PRODUCT_ANCHOR_FILES=1`、`PRODUCT_DAYS_ANCHOR=1`、`PRODUCT_REMOVE_ANCHOR=1`、`PRODUCT_REMOVE_GLYPH=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`、`PRE_FIX_HAS_REMOVE_ANCHOR=0` | `docs/evidence/3359/R2-weapp-artifact.txt` |
| R3 规格口径：步进器在封面图下、删除为右上角 ×、删除行为/识别码全文不变、两端同源 | `docs/spec/ui/ui.md` | `bash scripts/verify-3359.sh r3` | 修后文档 §2.7 | 文档（`evidence_type: static`） | `DOCS_EXIT=0`、`UI_CART_DAYS_UNDER_COVER=1`、`UI_CART_REMOVE_TOP_RIGHT=1`、`UI_CART_DELETE_BEHAVIOR_KEPT=1`、`UI_CART_PARITY=1` | `docs/evidence/3359/R3-docs.txt` |
| R4 既有 cart 冒烟回归：7 个案例全绿、6 个文件逐字未改、被翻转断言已按新选择器更新 | `frontend-mobile/scripts/page-smoke/` 下 7 个 cart 用例（其中 `cart-item-nav-2963.test.jsx` 仅改删除控件选择器） | `bash scripts/verify-3359.sh r4` | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染） | `CART_REGRESSION_FILES=7`、`CART_REGRESSION_EXIT=0`、`CART_UNCHANGED_FILES=6`、`CART_FLIPPED_DELETE_ASSERT=1` | `docs/evidence/3359/R4-cart-regression.txt` |

### 5. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`；`cart_user-1 = {items:[fixtures.cartItem]}`（`rent_qty=30`、`stock_status=available`）；对照 `rentedItem`（`inst-2` + fetch 桩返回 `rented`）；对照旧布局静态片段 | `cd frontend-mobile` + `npx vitest run --config vitest.config.js scripts/page-smoke/cart-item-layout-3359.test.jsx`（包装于 `scripts/verify-3359.sh r1`） | `docs/evidence/3359/R1-render-layout.txt` | 左列子序 `[cover, days]`；`titleRow` 不含 days；`titleRow.children.length === 2` 且第 2 个是 remove；remove 是首行最后一个子元素且首行是右列第一个子元素；remove 文本 `×`、32×32；点 × 不导航；confirm=true 时条目消失且 storage 条目数 0；步进器 30→31→30；已租出行无 days 有 remove；容器内无精确等于 `删除` 的节点；旧布局片段上同一组判据为假 | 把步进器留在首行 → `CART_DAYS_NOT_IN_TITLE_ROW` / `CART_TITLE_ROW_TWO_CELLS` 变 0；把 `×` 放回封面下 → `CART_REMOVE_TOP_RIGHT` 变 0；去掉 32×32 尺寸 → `CART_REMOVE_HIT_32` 变 0；删除前不调 `dialog.confirm` → `CART_REMOVE_NO_NAV` 变 0；识别码块改为 truncate → R4 的 `SN_FULL_TEXT` 用例红 |
| R2 | fix commit 的 `Cart.jsx` + `rm -rf dist-weapp` 后重建产物 | `cd frontend-mobile && npm run build:weapp`（Node 22）后由 `scripts/verify-3359.sh r2` 做锚点窗口探针 | `docs/evidence/3359/R2-weapp-artifact.txt` | 恰好 1 个产物 JS 含 `cart-item-remove`；该文件含 `cart-item-days`；`cart-item-remove` 窗口内含 `×`；`dist-weapp/**/*.wxml`（除 `base.wxml`）原生 HTML 标签命中 0；diff 新增行禁区类命中 0；修前源码无 `cart-item-remove` 锚点 | 样式/控件未进产物 → `PRODUCT_REMOVE_ANCHOR` 变 0；新增 `space-y` / `w-1/2` / 任意值类 / 变体类 → `FORBIDDEN_CLASS_ADDED` 大于 0；新增原生 `div`/`span` → `NATIVE_HTML_TAGS` 大于 0；用整文件 grep 代替锚点窗口 → 探针自证伪项（`PRE_FIX_HAS_REMOVE_ANCHOR`）判红 |
| R3 | 修后 `docs/spec/ui/ui.md` §2.7 | `bash scripts/verify-3359.sh r3` | `docs/evidence/3359/R3-docs.txt` | §2.7 含「（#3359」条目；含「封面图正下方」/「右上角」/「`×`」/「32×32」；含 `border-box` 与 `26×28` 热区口径；含「H5 与 weapp 同源」与「删除确认文案与副作用不变」；旧句「每个乐器项右侧有删除按钮」不再存在 | 删掉位置口径 → `UI_CART_DAYS_UNDER_COVER` / `UI_CART_REMOVE_TOP_RIGHT` 变 0；删掉行为不变声明 → `UI_CART_DELETE_BEHAVIOR_KEPT` 变 0；删掉同源声明 → `UI_CART_PARITY` 变 0 |
| R4 | fix commit 的 7 个 cart 冒烟文件（6 个未改 + 1 个仅改删除选择器） | `cd frontend-mobile && npx vitest run --config vitest.config.js` 指定 7 个文件（包装于 `scripts/verify-3359.sh r4`） | `docs/evidence/3359/R4-cart-regression.txt` | 7 个文件退出码 0；`git diff --name-only <fix^> <fix>` 中这 7 个文件仅 1 个被改动；`cart-item-nav-2963.test.jsx` 内 `deepestByText(container, '删除')` 命中数为 0 且含 `cart-item-remove` | 改动其余 6 个文件之一以适配本单 → `CART_UNCHANGED_FILES` 小于 6；保留旧「删除」选择器 → `CART_REGRESSION_EXIT` 非 0 且 `CART_FLIPPED_DELETE_ASSERT` 变 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3359`）；`dirty=true` 视为证据无效（必须在 fix commit 之后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3359` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **归属**：结构与行为只由 R1（`render(` + `fireEvent`）承担；weapp 产物存活只由 R2 承担；规格口径只由 R3 承担；回归只由 R4 承担。禁止用「构建通过」「源码里 grep 到 `cart-item-remove`」替代 R1。
- **用户面语义**：断言对象是用户可见文案（`{days}天`、`×`、`已被租出`）与盒级契约，不是 `className` 拼写。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3359.sh r1 > docs/evidence/3359/R1-render-layout.txt` | `docs/evidence/3359/R1-render-layout.txt` | exit 0；首行 provenance；含 `VITEST_EXIT=0`、`CART_DAYS_BELOW_COVER=1`、`CART_DAYS_NOT_IN_TITLE_ROW=1`、`CART_TITLE_ROW_TWO_CELLS=1`、`CART_REMOVE_TOP_RIGHT=1`、`CART_REMOVE_GLYPH_X=1`、`CART_REMOVE_HIT_32=32`、`CART_REMOVE_NO_NAV=1`、`CART_REMOVE_CONFIRM_DELETE=1`、`CART_STEPPER_STILL_WORKS=1`、`CART_RENTED_ROW_KEEPS_X=1`、`CART_OLD_DELETE_TEXT_GONE=1`、`CART_OLD_LAYOUT_RED=1`；末行 `RESULT: PASS` | 13 个 token 全为期望值 | 步进器留在首行 → `CART_DAYS_NOT_IN_TITLE_ROW` 与 `CART_TITLE_ROW_TWO_CELLS` 变 0；× 放回封面下 → `CART_REMOVE_TOP_RIGHT` 变 0；尺寸不是 32 → `CART_REMOVE_HIT_32` 失配；删除前不弹确认 → `CART_REMOVE_NO_NAV` 变 0；确认后未移除 → `CART_REMOVE_CONFIRM_DELETE` 变 0；步骤器失效 → `CART_STEPPER_STILL_WORKS` 变 0；已租出行丢了删除入口 → `CART_RENTED_ROW_KEEPS_X` 变 0；旧「删除」文本仍在 → `CART_OLD_DELETE_TEXT_GONE` 变 0；旧布局片段也被判真 → `CART_OLD_LAYOUT_RED` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3359.sh r2 > docs/evidence/3359/R2-weapp-artifact.txt` | `docs/evidence/3359/R2-weapp-artifact.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`PRODUCT_ANCHOR_FILES=1`、`PRODUCT_DAYS_ANCHOR=1`、`PRODUCT_REMOVE_ANCHOR=1`、`PRODUCT_REMOVE_GLYPH=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`、`PRE_FIX_HAS_REMOVE_ANCHOR=0`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | `build:weapp` 失败 → `WEAPP_BUILD_EXIT` 非 0；控件未进产物 → `PRODUCT_REMOVE_ANCHOR` 变 0；`×` 未进窗口 → `PRODUCT_REMOVE_GLYPH` 变 0；锚点命中文件不唯一 → `PRODUCT_ANCHOR_FILES` 不等于 1；新增原生 HTML 标签 → `NATIVE_HTML_TAGS` 大于 0；新增禁区类 → `FORBIDDEN_CLASS_ADDED` 大于 0；修前源码也命中锚点（探针不可证伪）→ `PRE_FIX_HAS_REMOVE_ANCHOR` 变 1 | dev |
| R3 | `bash scripts/verify-3359.sh r3 > docs/evidence/3359/R3-docs.txt` | `docs/evidence/3359/R3-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`UI_CART_DAYS_UNDER_COVER=1`、`UI_CART_REMOVE_TOP_RIGHT=1`、`UI_CART_DELETE_BEHAVIOR_KEPT=1`、`UI_CART_PARITY=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | 未写步进器位置 → `UI_CART_DAYS_UNDER_COVER` 变 0；未写右上角 × → `UI_CART_REMOVE_TOP_RIGHT` 变 0；未写删除行为不变 → `UI_CART_DELETE_BEHAVIOR_KEPT` 变 0；未写两端同源 → `UI_CART_PARITY` 变 0；旧「每个乐器项右侧有删除按钮」仍在 → `DOCS_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3359.sh r4 > docs/evidence/3359/R4-cart-regression.txt` | `docs/evidence/3359/R4-cart-regression.txt` | exit 0；首行 provenance；含 `CART_REGRESSION_FILES=7`、`CART_REGRESSION_EXIT=0`、`CART_UNCHANGED_FILES=6`、`CART_FLIPPED_DELETE_ASSERT=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 任一 cart 用例失败 → `CART_REGRESSION_EXIT` 非 0；改了其余 6 个文件之一 → `CART_UNCHANGED_FILES` 小于 6；删除断言未翻转（仍用「删除」文本）→ `CART_FLIPPED_DELETE_ASSERT` 变 0 且 `CART_REGRESSION_EXIT` 非 0；删掉某个用例文件 → `CART_REGRESSION_FILES` 小于 7 | dev |

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3359/R1-render-layout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3359/R2-weapp-artifact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3359/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3359/R4-cart-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3359/pre-ready-3359.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3359/evidence.json`：`schema_version=1`、`issue=3359`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + DOM 结构/几何断言（含旧布局自证伪） |
| R2 | static | weapp 构建产物锚点窗口探针（非 `render(`；由 Decision Lock D6 的 UI static exemption 承接） |
| R3 | static | 文档口径静态断言（非 UI 行） |
| R4 | render | 既有 7 个 jsdom 渲染用例回归 |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **布局口径唯一**：左列 = 封面图 + 正下方步进器；右列首行 = 识别码块（占满剩余宽度）+ 行末 `×`（右上角）。Issue 文本中「放在天数选择的右边」与「整个项目的右上角」冲突时，以「右上角」为准 | Architect（Issue 主诉是识别码折行，只有把步进器移出首行才能让出宽度） |
| D2 | **左列宽度保持 80，不为了放大步进器热区而加宽**：加宽左列会直接压缩识别码块，与本单目标相反；步进器热区 26×28 与修前量级相当（修前 `—` / `+` 热区约 24×28） | Architect（AGENTS.md「先落地规格，再迭代」+ 本单目标函数） |
| D3 | **删除行为逐字保持**：`dialog.confirm('确定要删除该乐器吗？')`、过滤逻辑、storage 写入、`selected` 清理、`eventBus.emit('cartUpdated')` 全部不变；本单只换入口控件与位置 | `§0` 第 5 条 |
| D4 | **识别码全文不变**：不得为省宽度改 `truncate` / `nowrap`；`#2963` 的 `fullCodeVisible` 判据必须仍为真 | `§0` 第 7 条 + `#2963` |
| D5 | **已租出条目只隐藏步进器、保留删除入口**；勾选禁用与「已被租出」覆盖标签不变 | `#1659` / `#2735` |
| D6 | **UI static exemption**：R2/R3 的断言对象是构建产物/文档（`evidence_type: static`），不适用 `render(` 形状要求；本豁免由 Architect 在计划中显式给出（Owner 复核）。R1 是唯一的行为级 `render(` 证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D7 | **不跑全量套件**：本单只跑 R1–R4 行级命令；`go build ./...` 本地编译冒烟；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 承担（`npm run build:weapp` 是 R2 的必要证据命令，属本单执行） | `#2651` 吞吐规则 |
| D8 | `historical_baseline` = 修前「步进器在首行 + 封面下文字删除」；`target_semantics` = 修后「步进器在封面下 + 右上角 ×」。本单**只允许** target 口径进入断言；历史基线仅用于 R1-8 / R2 的负例自证伪 | 本计划锁定（避免两套口径混用） |
| D9 | selector 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `frontend` / `mobile` / `weapp`：这四者是 GitHub 分类/自定义标签，不映射任何检查模块；`CHECK_CAP` 丢弃项（`frontend-diag` / `reachability` / `core-doc-check` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough` 等）本单不适用：无新增接口调用、无新增交互组件类型、无富文本、无多语言新增、无 presentation contract 扩展。已在此显式登记，不静默忽略 | `scripts/select-checks.sh` 输出 |
| D10 | **不拆单**：虽然改动涉及 5 个文件，但产品实现只有 `Cart.jsx` 一个块；其余为新增用例、既有断言翻转、证据 runner 与规格条目，拆开会产生「控件已改、断言未改」的中间红状态 | AGENTS.md 拆单原则（>3 文件）在本单的例外理由 + Workload |
| D11 | 真机像素观感不在本单证据面内：本单只换两个控件的容器位置与删除文案，无新增控件类型；真机回执走在跑中的 weapp 真机测试计划 Issue（Out of Scope 已写明），本单不新开跟踪 Issue | Architect 裁定第 5 条 |

### 10. Out of Scope

- 不改 `Cart.jsx` 头部「删除所选(N)」批量删除（`:434-442`）与 `handleBatchDelete`（`:327-338`）：本单只动单项删除入口。
- 不改勾选热区（40×80 / 20×20 视觉框）、封面进详情、阶梯价格块进详情、识别码全文排版、已租出覆盖标签的既有契约（`#2834` / `#2963` / `#2735`），仅确认未回归。
- 不改 `Checkout.jsx` / 结算页任何条目渲染：本单只涉及购物车条目。
- 不改员工阻断视图（`cart-staff-blocked`）与页头胶囊约束（`#2616` / `#2962`）。
- 不新增 `pages-weapp` 专用实现或跨端差异；不改 `docs/cases/h5-weapp-differences.md`（本单两端同源，不产生新差异）。
- 不加 i18n 键：文案（`{days}天`、`×`）为内联中文/符号，沿用现状。
- 不做真机截图回执、不改真机测试计划 Issue（D11）。
- 不跑 `go test ./...` / 全量 `npm run smoke`（Gate-Board #2450，D7）。

### 11. Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`（B1 左列步进器 + B2 右上角 ×）
- `frontend-mobile/scripts/page-smoke/cart-item-layout-3359.test.jsx`（新增：R1 结构/几何/行为/负例/自证伪）
- `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（B5 翻转删除控件选择器 + 注释同步）
- `scripts/verify-3359.sh`（新增：`r1`–`r4` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.7 单项删除改写 + 新增条目布局契约）
- `docs/evidence/3359/plan.md`
- `docs/evidence/3359/R1-render-layout.txt`
- `docs/evidence/3359/R2-weapp-artifact.txt`
- `docs/evidence/3359/R3-docs.txt`
- `docs/evidence/3359/R4-cart-regression.txt`
- `docs/evidence/3359/evidence.json`
- `docs/evidence/3359/changed-files.txt`
- `docs/evidence/3359/work-summary.md`
- `docs/evidence/3359/pre-ready-3359.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3359.sh r1`（jsdom 结构/行为）/ `r2`（weapp 产物探针）/ `r3`（规格口径）/ `r4`（cart 冒烟回归）。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3359 --summary-file docs/evidence/3359/work-summary.md --changed-files docs/evidence/3359/changed-files.txt --evidence-file docs/evidence/3359/evidence.json --report docs/evidence/3359/pre-ready-3359.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D7）；`npm run build:weapp` 是 R2 的必要证据命令，在本单执行。

### Workload

- Size: M
- Basis: 5 个交付文件（1 个产品文件 `Cart.jsx`、1 个新增渲染用例、1 个既有用例翻转、1 个证据 runner、1 份核心文档 `ui.md`）+ 4 条证据行（含 1 次 weapp 构建）；无后端、无 migration、无 API 契约变更、无跨仓依赖
- Confidence: high（缺陷可静态定位到单个条目的两处控件；宽度挤压为算术事实；测试桩与产物探针手法均有同仓先例 `#2735` / `#2963` / `#3073`）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.7 购物车页契约（`:1102-1200`） | `:1144` 写「每个乐器项右侧有删除按钮」（与实现不一致：实现自 `#2834` 起把「删除」放在封面图下方）；未登记租期步进器的位置 | 改写单项删除为「右上角 `×`」；新增「条目布局契约（#3359）」：步进器在封面图正下方（宽 80 / 高 30 / `border-box` / 热区 26×28）、识别码块独占首行剩余宽度、右上角 `×` 32×32、删除确认与副作用不变、识别码全文与已租出标签不变、H5 与 weapp 同源 | 页面契约缺「步进器位置」与「删除入口位置」两条口径，导致实现与规格漂移；补齐后下次改动有据可依，且消除「识别码被步进器挤压」的结构性缺陷 |

*Model: DeepSeek V4.1 Flash 1017*

