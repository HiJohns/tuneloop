## Accepted Plan (Rev 1) — #3377 [S5] 会员中心 / 注册 / 发票：定高 ScrollView 缺 overflowY

Issue: #3377 — [Sub-task of #3370] S5 会员中心 / 注册 / 发票：定高 ScrollView 缺 overflowY（H5/weapp 行为不等价）
Checks-Index: v1

[Core Update Required]

> **Architect 裁定摘要（只读核对 `origin/develop @ 54cdf0168`）**
>
> 1. **平台事实（不重复论证）**：H5 构建走 Vite（`frontend-mobile/vite.config.mjs:21` 把 `@tarojs/components`
>    alias 到 `src/taro-shim.js`），其中 `ScrollView = 'div'`（`src/taro-shim.js:5`）→ `scrollY` / `showScrollbar`
>    在 H5 **不生效**；`src/index.css` / `src/app.css` 无任何 `overflow` 兜底（`git show origin/develop:frontend-mobile/src/index.css | grep -n overflow` → 0 命中）。
> 2. **本单三页的容器自身就是定高元素**：会员中心 `MembershipCenter.jsx:159` 根即 `ScrollView`（`className="h-screen w-screen"`）、
>    注册 `Register.jsx:163` 根即 `ScrollView`（`className="h-screen"`）、发票 `Invoice.jsx:79` / `:113` 是
>    `style={{ height: 'calc(100vh - 120px)' }}` / `'calc(100vh - 60px)'` 的 `ScrollView`。三者都**没有 `overflowY`** →
>    H5 端容器不滚、内容溢出到框外，只能靠 **document 整页滚动**；weapp 端原生 `ScrollView` 在框内滚动 →
>    **两端行为不等价**（H5 上定高框的布局意图失效：`Invoice` 的 Tab 条与选中后 `position: fixed` 底条会被整页滚动带走相对关系，
>    `MembershipCenter` / `Register` 的页首 H5 导航条与标题随内容滚走）。这与 `docs/spec/ui/ui.md` §2.1a
>    「ScrollView 加 `flex-1 min-h-0 overflow-y-auto`」的既有约定冲突。
> 3. **修法取「补 `overflowY`」而非重排页面**：容器自身已定高，**不需要** `flex-1` / `minHeight: 0`（它们解决的是「flex 子项被内容撑高」，
>    本三页的容器不是 flex 子项）。只补 `overflowY: 'auto'`（+ `WebkitOverflowScrolling: 'touch'` 以保持 iOS 惯性滚动），
>    其余 `style` 键、`className`、`scrollY` 逐字保留。weapp 侧同形态先例：`pages-weapp/MyLeases.jsx:168`、`pages-weapp/Profile.jsx:395`
>    已在**原生** `ScrollView` 上写同样三项 → 该写法在 weapp 端中性（`data-testid` 亦已是共享页常例：`Cart.jsx` 20 处、`TechList.jsx` 7 处）。
> 4. **`Invoice` 的底条必须留在容器外**：`:100-112` 的「已选 N 项 / 提出申请」条是 `position: 'fixed'`，它现在是 `ScrollView` 的**兄弟节点**
>    （`:79` 的容器在 `:96` 闭合）；补 `overflowY` 后若把它挪进容器，`position: fixed` 会被滚动容器裁切/跟随滚动 → 本单显式把它写成负例断言。
> 5. **`Register` 已有既有用例（与本单同文件族）**：`frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`（渲染 H5 `/register`，
>    断言地址保存失败可见）与 `second-doc-retired-3162.test.jsx`（多处入口 render 断言）。本单**不改写**它们，并把「两文件零改动 + 全绿」纳入回归行。
> 6. **`MembershipCenter` / `Invoice` 目前无既有 page-smoke 用例**（`git grep -l -iE 'MembershipCenter|pages/Invoice' origin/develop -- frontend-mobile/scripts` → 0 命中，
>    仅 `routes.js` 的路由表引用 `../../src/pages/Register`）→ 本单新增渲染用例，不改写其它既有用例。

### 0. 现状判定（逐条，`origin/develop @ 54cdf0168`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/MembershipCenter.jsx:159` | `<ScrollView scrollY style={{ backgroundColor: "#FDFBF7" }} className="h-screen w-screen">`（`:288` 闭合） | **缺陷**：根即定高容器（`h-screen`），无 `overflowY` → H5 整页滚动 |
| 2 | `frontend-mobile/src/pages/Register.jsx:163` | `<ScrollView scrollY className="h-screen">`（`:281` 闭合，**无 `style`**） | **缺陷**：同上 |
| 3 | `frontend-mobile/src/pages/Invoice.jsx:79` | `<ScrollView scrollY style={{ height: 'calc(100vh - 120px)' }}>`（`:96` 闭合） | **缺陷**：定高但无 `overflowY` |
| 4 | `frontend-mobile/src/pages/Invoice.jsx:113` | `<ScrollView scrollY style={{ height: 'calc(100vh - 60px)' }}>`（`:147` 闭合） | **缺陷**：同上（已申请 Tab） |
| 5 | `frontend-mobile/src/pages/Invoice.jsx:61` | 根 `<View style={{ minHeight: '100vh', background: '#FDFBF7' }}>` | **不动**：内容根，走文档流；本单只给两个 `ScrollView` 补样式 |
| 6 | `frontend-mobile/src/pages/Invoice.jsx:63-72` | Tab 条（`未申请` / `已申请`，`View onClick`） | **不动**：文案/顺序/结构逐字保留 |
| 7 | `frontend-mobile/src/pages/Invoice.jsx:100-112` | 选中后 `position: 'fixed'` 底条（「已选 N 项」「提出申请」`Button`） | **不动**：必须保持在滚动容器**之外**（负例断言） |
| 8 | `frontend-mobile/src/pages/MembershipCenter.jsx:225-232` | 「获取推广二维码」`Button`（推广卡） | **不动**：DOM 上非最后一个交互控件，作为「容器后代且可点」锚点之一 |
| 9 | `frontend-mobile/src/pages/MembershipCenter.jsx:255-263` | 「会员规则与权益手册」折叠条（`View onClick` → `showHandbook`，展开渲染 `HANDBOOK_SECTIONS`） | **不动**：页面 **DOM 顺序最后一个交互控件**（其后只有非交互的 `loading` 块），作为底部可达锚点 |
| 10 | `frontend-mobile/src/pages/Register.jsx:277-280` | 「注  册」提交 `Button`（`disabled={saving || !agreed}`）+ 底部「登录 →」`Text onClick` | **不动**：页面 DOM 顺序最底部控件；提交按钮作为可点锚点（登录链接会触发 OAuth 重定向，不在 jsdom 里点） |
| 11 | `frontend-mobile/src/pages/Register.jsx:240-243` | 「详细地址」/「邮编（选填）」`Input`（页面最底部输入框） | **不动**：作为「最底部输入可编辑」锚点 |
| 12 | `frontend-mobile/src/pages-weapp/membership/index.tsx` / `pages-weapp/invoice/index.tsx` | 都 `import ... from '../../pages/MembershipCenter'` / `'../../pages/Invoice'` | **共用同一 `.jsx`**：本单改动自动作用于 weapp，但**禁止**改 `pages-weapp/**`（R4 断言 diff 不含） |
| 13 | `frontend-mobile/src/taro-shim.js:5` / `vite.config.mjs:21` | `ScrollView = 'div'` / alias → `src/taro-shim.js` | 平台事实（H5 无滚动能力） |
| 14 | `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`、`second-doc-retired-3162.test.jsx` | 已渲染 `/register` 并断言表单/入口 | **既有断言保持**（R2 回归面，零改动） |
| 15 | `docs/spec/ui/ui.md` §2.1a（`:136-160`，表 `min-h-0` 行在 `:146`） | 只写了「`flex-1` 子项加 `min-h-0 overflow-y-auto`」，**未覆盖「容器自身定高」形态** | 规格缺口 → 本单补一行（Core Update） |
| 16 | `docs/cases/h5-weapp-differences.md` §2（表尾当前 A26） | 未登记「H5 定高 `ScrollView` 需显式 `overflowY`、weapp 原生滚动」这一机制差异 | AGENTS 强制同步 → 本单补一行（编号取表尾 +1） |

**结论**：本单 = 4 处 `style` 补齐（3 个文件）+ 1 个新增 jsdom 渲染用例 + 1 个证据 runner + 2 处文档口径 + 可证伪证据；
零后端、零接口、零文案、零字段增删、零 weapp 副本改动。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS 强制首查项）

| 步骤 | 会员中心（顾客） | 注册（访客） | 发票（顾客） |
|------|------------------|--------------|--------------|
| 1 谁能进 | 顾客 `/membership`（`App-H5.jsx` 路由；weapp `pages-weapp/membership`） | 未登录访客 `/register`（H5 专有，无 `pages-weapp/register`） | 顾客 `/invoice`（weapp `pages-weapp/invoice`） |
| 2 看到什么 | 等级卡 / 消费总额·乐币 / 历史记录 / 推广卡 / 会员规则与权益手册 | 姓名·昵称·手机·邮箱·密码·确认密码 + 选填收货地址（省市区/详细地址/邮编）+ 证件照 + 审核提示 + 协议勾选 + 注册按钮 + 登录入口 | Tab（未申请/已申请）；列表项（商户/金额/SN/日期）；选中后固定底条 |
| 3 能做什么 | 查看（无写操作）；展开/收起手册；获取推广二维码 | 填表；上传证件照；勾选协议；提交注册；去登录 | 切换 Tab；勾选订单；进入「提出申请」确认页；查看已开票文件 |
| 4 哪个控件完成 | 手册折叠条（`:255` `View onClick`）；推广 `Button`（`:225`） | 9 个 `Input` + 3 个原生 `select`；提交 `Button`（`:277`）；登录 `Text`（`:278`） | Tab `View onClick`（`:65`）；列表项 `View onClick`（`:82`）；底条 `Button`（`:109`）；「查看发票」`Button`（`:140`） |
| 5 它可见可点吗（修前 / 修后） | 修前：内容超出 `h-screen` 的部分（推广卡、手册）在 H5 走整页滚动、容器裁剪语义失效。修后：容器 `overflowY:'auto'` → 与 weapp 等价（框内滚动）；手册折叠条可为 `fireEvent.click` 触发（`展开 ▼` → `收起 ▲`） | 修前：同上。修后：最底部「邮编」输入可 `fireEvent.change` 写入；「注  册」按钮在勾选协议后可点（点击触发既有校验 `请输入姓名`） | 修前：Tab 与固定底条在整页滚动中相对关系变化。修后：两个 Tab 容器各自框内滚动；列表项可点；底条仍在容器外且固定 |

> 判据取「控件可见可点」的行为证据（`render(` + `fireEvent` + `screen`），不看「构建通过」或「文案在产物里」。
> jsdom 不做布局（`vitest.config.js` `css: false`），因此几何观感由验收阶段人力回执承接（D8），机器证据只证明**可滚动契约**与**交互可达性**。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/MembershipCenter.jsx:159` / `Register.jsx:163` / `Invoice.jsx:79`,`:113`；
  2. 平台事实：`frontend-mobile/src/taro-shim.js:5`（`ScrollView = 'div'`）、`frontend-mobile/vite.config.mjs:21`（H5 alias）、
     `frontend-mobile/src/index.css`（`#root` 在 `:24`，无 `overflow`）、`frontend-mobile/src/app.css`（无 `overflow`）；
  3. 规格/差异：`docs/spec/ui/ui.md` §2.1a（`:136-160`）、`docs/cases/h5-weapp-differences.md` §2（表尾 A26）、
     `docs/topics/frontpage.md:398`（`taro-shim` 把 `ScrollView` 映射为 `div`，H5 下该 prop 失效）；
  4. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`；
     `include: scripts/page-smoke/**/*.test.jsx`；`css: false`）、`scripts/page-smoke/{setup.js,mock-platform.js,fixtures.js,taro-stub.js}`、
     模板用例 `register-address-3313.test.jsx`（`render(` + `fireEvent` + token 输出）与 `checkout-batch-total-2436.test.jsx`（双端渲染写法）；
  5. 证据规则：`scripts/verify-lib.sh`（provenance / token / `verify_lib_finish`）、`scripts/contract-tokens.sh`（合同对账）、
     `scripts/heavy-run.sh`（重命令走 host 锁）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**
  1. `grep -c 'ScrollView scrollY style={{ backgroundColor: "#FDFBF7" }} className="h-screen w-screen"' frontend-mobile/src/pages/MembershipCenter.jsx` = 1；
  2. `grep -c '<ScrollView scrollY className="h-screen">' frontend-mobile/src/pages/Register.jsx` = 1；
  3. `grep -c "height: 'calc(100vh - 120px)'" frontend-mobile/src/pages/Invoice.jsx` = 1 且 `grep -c "height: 'calc(100vh - 60px)'" frontend-mobile/src/pages/Invoice.jsx` = 1；
  4. 三文件 `grep -c overflowY` 均为 0（修前无契约）；
  5. 三文件 `grep -c 'data-testid'` 均为 0；
  6. `grep -c "export const ScrollView = 'div'" frontend-mobile/src/taro-shim.js` = 1；
  7. `test ! -f frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx` 且 `test ! -f scripts/verify-3377.sh`；
  8. 既有 Register 用例在未改产品代码的 claim base 上全绿：
     `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/register-address-3313.test.jsx scripts/page-smoke/second-doc-retired-3162.test.jsx` → 退出 0。
     若基线已红 → `PRECONDITION_FAIL`（不得把既有失败算进本单）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 只加 `data-testid` 不加 `overflowY` → 守卫判假（R1/R2/R3 各自 `*_NO_OVERFLOW_RED` 必须仍为可证伪的 1）；
  2. `overflowY` 写成 `'scroll'` 之外的无效值（如 `true`）→ `getComputedStyle().overflowY` 非 `auto` → 契约 token 判 0；
  3. 改 `h-screen` / `calc(100vh - Npx)` → `*_HSCREEN_KEPT` / `*_HEIGHT_KEPT` 判 0；
  4. 把 `Invoice` 底条挪进滚动容器 → `INVOICE_BAR_OUTSIDE_SCROLL` 判 0（并触发 `INVOICE_BAR_INSIDE_RED` 的对照失配）；
  5. 改 Tab 文案/顺序、地址字段集合、寄存器字段集合、按钮文案 → 结构断言判 0；
  6. 触碰 `frontend-mobile/src/pages-weapp/**` → R4 `WEAPP_PAGES_UNTOUCHED` 判 0。
- **工具盲区（登记）**
  1. **jsdom 无 CSS 管线**（`vitest.config.js` `css: false`）：`h-screen` / `calc()` 不会产生真实尺寸。因此 `*_HSCREEN_KEPT` 断言 `classList` 含 `h-screen`，
     `*_HEIGHT_KEPT` 断言 `style.height === 'calc(100vh - 120px)'`（内联字面量），几何像素由验收人力回执承接（D8）。
  2. `getComputedStyle` 在 jsdom 中对内联 `overflowY` 有效（可返回 `auto`），这是本单「可滚动契约」唯一机器判据。
  3. `MembershipCenter` 点击「获取推广二维码」会打 `/users/me/promo-qrcode` 并读 `result.data.ref_code`（默认 mock 返回 `{list:[]}` → 会抛错），
     因此**禁止**在用例里点它；可点性锚点改用底部「会员规则与权益手册」折叠条（纯本地 state）。
  4. `Register` 的「登录 →」`goLogin` 会 `navigation.redirect(OAuth URL)`（jsdom 会报导航未实现）→ **禁止**在用例里点它。
  5. 真机/H5 视觉回执不在本单机器内产生（D8 走验收人力清单）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|----------|------|------|------|
| F1 | 会员中心容器可滚动（H5） | 无 `overflowY` → 页面级滚动 | **钉死**：根容器 `overflowY:'auto'` | §0 第 1/13 条 |
| F2 | 注册页容器可滚动（H5） | 无 `overflowY`（且无 `style`） | **钉死**：根容器 `overflowY:'auto'` | §0 第 2 条 |
| F3 | 发票两个 Tab 列表可滚动（H5） | 定高但无 `overflowY` | **钉死**：两容器各自 `overflowY:'auto'`，`height` 字面量保留 | §0 第 3/4 条 |
| F4 | 发票 Tab 条 / 固定底条 / 根 `View` | 结构不动 | **保持**（底条必须在滚动容器外） | §0 第 5/6/7 条 |
| F5 | 会员中心卡片结构/文案/顺序 | 等级卡/统计/历史/推广/手册 | **逐字保持** | Issue「禁止」清单 |
| F6 | 注册表单字段集合/顺序/文案/协议流 | 9 `Input` + 3 `select` + 协议 + 2 按钮/入口 | **逐字保持** | §0 第 10/11 条 |
| F7 | weapp 副本 / 共用页的 weapp 渲染 | 原生 `ScrollView` 自身滚动；共享 `.jsx` 的同名 `style` 在 weapp 端中性 | **零改动**（不触碰 `pages-weapp/**`） | §0 第 12 条、`pages-weapp/MyLeases.jsx:168` 先例 |
| F8 | 既有 Register 用例（2 个文件） | `register-address-3313` / `second-doc-retired-3162` | **零改动且全绿** | §0 第 14 条 |

- **被翻转的既有断言：无。** `git grep -n 'overflowY\|membership-scroll\|register-scroll\|invoice-eligible-scroll' origin/develop -- frontend-mobile/scripts/page-smoke` → 0 命中；
  既有 2 个 Register 用例断言的是地址保存可见性与证件入口，本单不改这些文件（R2 证明未回归）。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/MembershipCenter.jsx:159`（根 `ScrollView`）**

```jsx
<ScrollView data-testid="membership-scroll" scrollY
  style={{ backgroundColor: "#FDFBF7", overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
  className="h-screen w-screen">
```

`className`、`scrollY`、`backgroundColor` 逐字保留；只新增 `data-testid` 与两个 style 键。
验证：R1（`MEMBERSHIP_SCROLL_PRESENT` / `MEMBERSHIP_OVERFLOW_AUTO` / `MEMBERSHIP_ROOT_CONTAINER` / `MEMBERSHIP_HSCREEN_KEPT` / `MEMBERSHIP_BG_KEPT`）。

**B2 `frontend-mobile/src/pages/Register.jsx:163`（根 `ScrollView`）**

```jsx
<ScrollView data-testid="register-scroll" scrollY className="h-screen"
  style={{ overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

验证：R2（`REGISTER_SCROLL_PRESENT` / `REGISTER_OVERFLOW_AUTO` / `REGISTER_ROOT_CONTAINER` / `REGISTER_HSCREEN_KEPT`）。

**B3 `frontend-mobile/src/pages/Invoice.jsx:79` 与 `:113`（两个 Tab 容器，`height` 逐字保留）**

```jsx
// :79 未申请
<ScrollView data-testid="invoice-eligible-scroll" scrollY
  style={{ height: 'calc(100vh - 120px)', overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
// :113 已申请
<ScrollView data-testid="invoice-applied-scroll" scrollY
  style={{ height: 'calc(100vh - 60px)', overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

验证：R3（`INVOICE_ELIGIBLE_*` / `INVOICE_APPLIED_*`；两处必须给**不同** `data-testid`）。

**B4 无其它产品代码改动**：`Invoice` 根 `View`（`:61`）、Tab 条（`:63-72`）、固定底条（`:100-112`）、会员中心/注册页的卡片与字段、weapp 副本**一律不动**。

**B5 新增 `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx`**（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM）：

- 文件级夹具：
  - `import { installFetchMock } from './mock-platform'`；`beforeEach` 里 `const baseFetch = installFetchMock()` 再 `vi.stubGlobal('fetch', vi.fn(...))` 包装：
    `/user/invoices/eligible`（先判）返回 `{code:20000, data:[{order_id:'order-1', merchant_name:'测试商户', total_cents:10000, sn:'SN-3377-1', created_at:'2026-11-01T00:00:00Z'}, {order_id:'order-2', ...}]}`；
    `/user/invoices` 返回 `{code:20000, data:[{id:'inv-1', merchant_name:'测试商户', status:'replied', order_count:2, total_amount:20000, created_at:'2026-11-02T00:00:00Z', replied_at:'2026-11-03T00:00:00Z', reply:'已开票', invoice_file:'https://example.test/inv-3377.pdf'}]}`；
    其余委托 `baseFetch`（`/users/me` → `fixtures.user`，`membership_level_id` 空 → 权益卡不渲染）。
  - `afterEach` → `cleanup()` + `vi.restoreAllMocks()` + `vi.unstubAllGlobals()`；token 一律 `process.stdout.write`（`setup.js` 已 mock `console.log`）。
- 守卫函数（测试内唯一判定）：`isScrollContainer(el)` = `el != null` 且 `getComputedStyle(el).overflowY === 'auto'`；
  另两个小工具：`lastInteractiveIn(root)`（按 DOM 顺序取 `button,input,select,textarea,a` 最后一个）与 `outside(root, el)`（`!root.contains(el)`）。
- `describe('#3377-MEMBERSHIP 会员中心 H5 定高 ScrollView 契约')`（2 例，`afterAll` 输出 `MEMBERSHIP_CASES_PASS`）：
  - 例 1：`MemoryRouter` 渲染 `../../src/pages/MembershipCenter`；`await screen.findByText('消费总额')`；取 `[data-testid="membership-scroll"]` →
    存在（`MEMBERSHIP_SCROLL_PRESENT=1`）、`isScrollContainer` 真（`MEMBERSHIP_OVERFLOW_AUTO=1`）、
    `container.firstElementChild === el`（`MEMBERSHIP_ROOT_CONTAINER=1`）、`el.classList.contains('h-screen')`（`MEMBERSHIP_HSCREEN_KEPT=1`）、
    `el.style.backgroundColor` 保留 `#FDFBF7`（`MEMBERSHIP_BG_KEPT=1`）、`screen.getByText('获取推广二维码')` 为容器后代（`MEMBERSHIP_PROMO_BTN_IN_SCROLL=1`）、
    最后一个交互控件（`lastInteractiveIn`）为容器后代且其外层就是「会员规则与权益手册」折叠区（`MEMBERSHIP_BOTTOM_CARD_IN_SCROLL=1`）、
    `fireEvent.click(screen.getByText('会员规则与权益手册'))` 后 `await screen.findByText('收起 ▲')`（`MEMBERSHIP_HANDBOOK_CLICKABLE=1`）。
  - 例 2（负例）：把例 1 的真实容器 `cloneNode(false)`，复制后去掉 `data-testid` 并把 `style.overflowY` 置 `'visible'`，挂到 `container` →
    `isScrollContainer(clone)` 为假（`MEMBERSHIP_NO_OVERFLOW_RED=1`），同时真容器仍判真（守卫非恒真/恒假）。
- `describe('#3377-REGISTER 注册 H5 定高 ScrollView 契约')`（2 例，`afterAll` 输出 `REGISTER_CASES_PASS`）：
  - 例 1：`window.localStorage.setItem('agreement_consent_result','agree')`；`MemoryRouter initialEntries=['/register']` 渲染 `../../src/pages/Register`；
    断言容器存在/`overflowY=auto`/为根/`h-screen` 保留（`REGISTER_SCROLL_PRESENT` / `REGISTER_OVERFLOW_AUTO` / `REGISTER_ROOT_CONTAINER` / `REGISTER_HSCREEN_KEPT`）；
    `screen.getByPlaceholderText('邮编（选填）')` 为容器后代（`REGISTER_BOTTOM_INPUT_IN_SCROLL=1`）且 `fireEvent.change` 后 `value === '350000'`（`REGISTER_BOTTOM_INPUT_EDITABLE=1`）；
    「注  册」`button`（按 `textContent` 去空白 === `注册` 定位）为容器后代（`REGISTER_SUBMIT_IN_SCROLL=1`）且 `disabled === false`，
    `vi.spyOn(dialog,'alert')` 后 `fireEvent.click(submit)` → `dialog.alert` 收到「请输入姓名」（`REGISTER_SUBMIT_CLICKABLE=1`）。
  - 例 2（负例）：同 MEMBERSHIP 的 clone 派生等价容器去掉 `overflowY` → `isScrollContainer` 判假（`REGISTER_NO_OVERFLOW_RED=1`）。
- `describe('#3377-INVOICE 发票 H5 定高 ScrollView 契约（两个 Tab）')`（3 例，`afterAll` 输出 `INVOICE_CASES_PASS`）：
  - 例 1（未申请）：渲染 `../../src/pages/Invoice`；`await screen.findByText('测试商户')`；`[data-testid="invoice-eligible-scroll"]` →
    `INVOICE_ELIGIBLE_PRESENT=1`、`INVOICE_ELIGIBLE_OVERFLOW_AUTO=1`、`el.style.height === 'calc(100vh - 120px)'`（`INVOICE_ELIGIBLE_HEIGHT_KEPT=1`）；
    `fireEvent.click` 首个列表项 → 底条「提出申请」出现（`INVOICE_ITEM_CLICKABLE=1`）且该 `Button` **不在**容器内（`INVOICE_BAR_OUTSIDE_SCROLL=1`）。
  - 例 2（已申请）：`fireEvent.click(screen.getByText('已申请'))`；`await screen.findByText('查看发票')`；`[data-testid="invoice-applied-scroll"]` →
    `INVOICE_APPLIED_PRESENT=1`、`INVOICE_APPLIED_OVERFLOW_AUTO=1`、`el.style.height === 'calc(100vh - 60px)'`（`INVOICE_APPLIED_HEIGHT_KEPT=1`）；
    `vi.spyOn(window,'open').mockImplementation(() => null)` 后 `fireEvent.click('查看发票')` → `window.open` 被调用（`INVOICE_VIEW_INVOICE_CLICKABLE=1`）。
  - 例 3（负例两条）：`cloneNode(false)` 派生容器去掉 `overflowY` → 判假（`INVOICE_NO_OVERFLOW_RED=1`）；
    构造 `wrapper`（`overflowY:'auto'`）把真实底条 `cloneNode(true)` 挂进去 → `outside(wrapper, clonedBar)` 为假（`INVOICE_BAR_INSIDE_RED=1`）。
- 全部断言只依赖 DOM/样式字面量与用户可见文案；不依赖 `className` 全串相等（避免无关 class 调整误判）。

**B6 新增 `scripts/verify-3377.sh`**：`r1`–`r6` 六个子命令；`source scripts/verify-lib.sh`；
首行 `verify_lib_provenance 3377`、末行 `verify_lib_finish 3377`（自动按合同对账，失败必须 `RESULT: FAIL`）；
重命令（vitest / eslint）经 `heavy-run.sh` 走 host 锁（只包单条命令）；Node 22 解析沿用 `scripts/verify-3359.sh` 的 `NODE_BIN` 探测。

**B7 `docs/spec/ui/ui.md` §2.1a 表格新增一行**（紧随 `:146` 的 `min-h-0` 行）：

> `| **定高 ScrollView 必须显式 overflowY（H5）** | H5 端 ScrollView 即普通 div（src/taro-shim.js），scrollY 不生效；容器自身已限高（h-screen / calc(100vh - Npx)）时若只写 scrollY，内容会溢出框外、退化成整页（document）滚动，与 weapp 原生框内滚动不等价 | ScrollView scrollY className="h-screen"（无 overflowY） | ScrollView scrollY className="h-screen" style={{ overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}（#3377：会员中心 / 注册 / 发票） |`

验证：R6（`DOC_UI_3377` / `DOC_UI_SCROLL_CONTRACT`）。

**B8 `docs/cases/h5-weapp-differences.md` §2 表格新增一行**（表尾 +1；当前表尾 A26，实施时以 `grep -oE '^\| A[0-9]+' docs/cases/h5-weapp-differences.md | sort -V | tail -1` 为准，断言只锚 `#3377`）：

> `| A27 | 定高滚动容器（#3377） | 会员中心 / 注册 / 发票：根或内部 ScrollView 自身定高（h-screen / calc(100vh - Npx)），H5 由 Vite 打包后 ScrollView = div，必须显式 overflowY: 'auto' 才在框内滚动 | 原生 ScrollView scrollY 自带框内滚动（pages-weapp/MembershipCenter|Invoice 共用同一 .jsx；注册页 H5 专有） | 打包链路机制差异；两端用户可见结果须等价：内容在框内滚动、页首 Tab 与固定底条不随内容滚走；weapp 副本不加 overflowY |`

验证：R6（`DOC_H5WEAPP_3377`）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 会员中心根容器滚动契约 + 底部控件可达可点 + 一条等价容器负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/MembershipCenter.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx` | `bash scripts/verify-3377.sh r1` | 员工 token（`setup.js` 默认）；`/users/me` → `fixtures.user`（`membership_level_id` 空）；`MemoryRouter` 路由 `/membership` | H5（jsdom，`@tarojs/components` → `taro-shim`，与生产 Vite 同一 alias） | `MEMBERSHIP_SCROLL_PRESENT=1`、`MEMBERSHIP_OVERFLOW_AUTO=1`、`MEMBERSHIP_ROOT_CONTAINER=1`、`MEMBERSHIP_HSCREEN_KEPT=1`、`MEMBERSHIP_BG_KEPT=1`、`MEMBERSHIP_PROMO_BTN_IN_SCROLL=1`、`MEMBERSHIP_BOTTOM_CARD_IN_SCROLL=1`、`MEMBERSHIP_HANDBOOK_CLICKABLE=1`、`MEMBERSHIP_NO_OVERFLOW_RED=1`、`MEMBERSHIP_CASES_PASS=2`、`MEMBERSHIP_EXIT=0` | R1（`docs/evidence/3377/R1-membership.txt`） |
| R2 注册页根容器滚动契约 + 最底部输入可编辑 + 提交按钮可点 + 等价容器负例 + 既有 2 个 Register 用例零改动且全绿 | `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx` | `bash scripts/verify-3377.sh r2` | 协议同意前置（`localStorage.agreement_consent_result=agree`）；`MemoryRouter` 路由 `/register`；`dialog.alert` 打桩 | H5（jsdom） | `REGISTER_SCROLL_PRESENT=1`、`REGISTER_OVERFLOW_AUTO=1`、`REGISTER_ROOT_CONTAINER=1`、`REGISTER_HSCREEN_KEPT=1`、`REGISTER_BOTTOM_INPUT_IN_SCROLL=1`、`REGISTER_BOTTOM_INPUT_EDITABLE=1`、`REGISTER_SUBMIT_IN_SCROLL=1`、`REGISTER_SUBMIT_CLICKABLE=1`、`REGISTER_NO_OVERFLOW_RED=1`、`REGISTER_CASES_PASS=2`、`REGISTER_EXISTING_FILES=2`、`REGISTER_EXISTING_EXIT=0`、`REGISTER_EXISTING_UNCHANGED=1`、`REGISTER_EXIT=0` | R2（`docs/evidence/3377/R2-register.txt`） |
| R3 发票两个 Tab 容器滚动契约 + 列表项可点 + 底条在容器外 + 底条移入容器负例 + 等价容器负例（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/Invoice.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx` | `bash scripts/verify-3377.sh r3` | `/user/invoices/eligible` 2 条；`/user/invoices` 1 条（`invoice_file` 非空）；`MemoryRouter` 路由 `/invoice` | H5（jsdom） | `INVOICE_ELIGIBLE_PRESENT=1`、`INVOICE_ELIGIBLE_OVERFLOW_AUTO=1`、`INVOICE_ELIGIBLE_HEIGHT_KEPT=1`、`INVOICE_ITEM_CLICKABLE=1`、`INVOICE_BAR_OUTSIDE_SCROLL=1`、`INVOICE_APPLIED_PRESENT=1`、`INVOICE_APPLIED_OVERFLOW_AUTO=1`、`INVOICE_APPLIED_HEIGHT_KEPT=1`、`INVOICE_VIEW_INVOICE_CLICKABLE=1`、`INVOICE_NO_OVERFLOW_RED=1`、`INVOICE_BAR_INSIDE_RED=1`、`INVOICE_CASES_PASS=3`、`INVOICE_EXIT=0` | R3（`docs/evidence/3377/R3-invoice.txt`） |
| R4 weapp 中性：fix range 不含 `frontend-mobile/src/pages-weapp/**`，产品文件恰好 3 个，weapp 入口仍 import 共享 `.jsx` | `frontend-mobile/src/pages-weapp/membership/index.tsx`、`frontend-mobile/src/pages-weapp/invoice/index.tsx`（均零改动，断言对象） | `bash scripts/verify-3377.sh r4` | `git diff --name-only <merge-base>..<fix commit>` | 静态（diff 作用域） | `WEAPP_PAGES_UNTOUCHED=1`、`WEAPP_CHANGED_FILES=0`、`PRODUCT_FILES_CHANGED=3`、`TEST_FILE_CHANGED=1`、`WEAPP_MEMBERSHIP_IMPORTS_SHARED=1`、`WEAPP_INVOICE_IMPORTS_SHARED=1`、`SCOPE_DIFF_EXIT=0` | R4（`docs/evidence/3377/R4-weapp-neutral.txt`） |
| R5 变更文件 ESLint：`no-undef` 0、解析错误 0、文件数 4（`evidence_type: static`） | `frontend-mobile/src/pages/MembershipCenter.jsx`、`Register.jsx`、`Invoice.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx` | `bash scripts/verify-3377.sh r5` | 修后 HEAD | 静态（lint） | `ESLINT_FILES=4`、`ESLINT_NOUNDEF=0`、`ESLINT_PARSE_ERRORS=0`、`ESLINT_EXIT=0` | R5（`docs/evidence/3377/R5-eslint.txt`） |
| R6 规格与跨端差异口径：`ui.md` §2.1a 新增定高 ScrollView 行；`h5-weapp-differences.md` §2 新增 `#3377` 行（`evidence_type: static`） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3377.sh r6` | 修后文档 | 文档（静态断言，非 UI 行） | `DOC_UI_3377=1`、`DOC_UI_SCROLL_CONTRACT=1`、`DOC_H5WEAPP_3377=1`、`DOCS_EXIT=0` | R6（`docs/evidence/3377/R6-docs.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3377.sh r1 > docs/evidence/3377/R1-membership.txt` | `docs/evidence/3377/R1-membership.txt` | exit 0；首行 provenance；含 `MEMBERSHIP_SCROLL_PRESENT=1`、`MEMBERSHIP_OVERFLOW_AUTO=1`、`MEMBERSHIP_ROOT_CONTAINER=1`、`MEMBERSHIP_HSCREEN_KEPT=1`、`MEMBERSHIP_BG_KEPT=1`、`MEMBERSHIP_PROMO_BTN_IN_SCROLL=1`、`MEMBERSHIP_BOTTOM_CARD_IN_SCROLL=1`、`MEMBERSHIP_HANDBOOK_CLICKABLE=1`、`MEMBERSHIP_NO_OVERFLOW_RED=1`、`MEMBERSHIP_CASES_PASS=2`、`MEMBERSHIP_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 容器缺 `overflowY` → `MEMBERSHIP_OVERFLOW_AUTO` 变 0；把 `overflowY` 写到内层卡片而非根容器 → `MEMBERSHIP_ROOT_CONTAINER` 变 0；改 `h-screen` / 背景色 → `MEMBERSHIP_HSCREEN_KEPT` / `MEMBERSHIP_BG_KEPT` 变 0；折叠条移出容器 → `MEMBERSHIP_BOTTOM_CARD_IN_SCROLL` 变 0；折叠条不可点（受控 state 不切换）→ `MEMBERSHIP_HANDBOOK_CLICKABLE` 变 0；守卫恒真（对去 `overflowY` 的等价容器仍判真）→ `MEMBERSHIP_NO_OVERFLOW_RED` 变 0；用例未真正执行 → `MEMBERSHIP_CASES_PASS` 变 0 | dev |
| R2 | `bash scripts/verify-3377.sh r2 > docs/evidence/3377/R2-register.txt` | `docs/evidence/3377/R2-register.txt` | exit 0；首行 provenance；含 `REGISTER_SCROLL_PRESENT=1`、`REGISTER_OVERFLOW_AUTO=1`、`REGISTER_ROOT_CONTAINER=1`、`REGISTER_HSCREEN_KEPT=1`、`REGISTER_BOTTOM_INPUT_IN_SCROLL=1`、`REGISTER_BOTTOM_INPUT_EDITABLE=1`、`REGISTER_SUBMIT_IN_SCROLL=1`、`REGISTER_SUBMIT_CLICKABLE=1`、`REGISTER_NO_OVERFLOW_RED=1`、`REGISTER_CASES_PASS=2`、`REGISTER_EXISTING_FILES=2`、`REGISTER_EXISTING_EXIT=0`、`REGISTER_EXISTING_UNCHANGED=1`、`REGISTER_EXIT=0`；末行 `RESULT: PASS` | 14 个 token 全为期望值 | 容器缺 `overflowY` → `REGISTER_OVERFLOW_AUTO` 变 0；`style` 写到内层 `View` → `REGISTER_ROOT_CONTAINER` 变 0；删 `h-screen` → `REGISTER_HSCREEN_KEPT` 变 0；邮编输入移出容器 → `REGISTER_BOTTOM_INPUT_IN_SCROLL` 变 0；受控值不更新 → `REGISTER_BOTTOM_INPUT_EDITABLE` 变 0；协议前置被破坏导致按钮仍 `disabled` → `REGISTER_SUBMIT_CLICKABLE` 变 0；既有 2 个用例被删/改 → `REGISTER_EXISTING_FILES` 或 `REGISTER_EXISTING_UNCHANGED` 失配；任一既有用例失败 → `REGISTER_EXISTING_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3377.sh r3 > docs/evidence/3377/R3-invoice.txt` | `docs/evidence/3377/R3-invoice.txt` | exit 0；首行 provenance；含 `INVOICE_ELIGIBLE_PRESENT=1`、`INVOICE_ELIGIBLE_OVERFLOW_AUTO=1`、`INVOICE_ELIGIBLE_HEIGHT_KEPT=1`、`INVOICE_ITEM_CLICKABLE=1`、`INVOICE_BAR_OUTSIDE_SCROLL=1`、`INVOICE_APPLIED_PRESENT=1`、`INVOICE_APPLIED_OVERFLOW_AUTO=1`、`INVOICE_APPLIED_HEIGHT_KEPT=1`、`INVOICE_VIEW_INVOICE_CLICKABLE=1`、`INVOICE_NO_OVERFLOW_RED=1`、`INVOICE_BAR_INSIDE_RED=1`、`INVOICE_CASES_PASS=3`、`INVOICE_EXIT=0`；末行 `RESULT: PASS` | 13 个 token 全为期望值 | 任一 Tab 容器缺 `overflowY` → 对应 `*_OVERFLOW_AUTO` 变 0；改 `calc(100vh - Npx)` 字面量 → 对应 `*_HEIGHT_KEPT` 变 0；两个容器复用同一 `data-testid` → `INVOICE_APPLIED_PRESENT` 变 0 或证据混淆；列表项不可点（底条不出现）→ `INVOICE_ITEM_CLICKABLE` 变 0；底条移进滚动容器 → `INVOICE_BAR_OUTSIDE_SCROLL` 变 0 且 `INVOICE_BAR_INSIDE_RED` 失配；「查看发票」不触发 `window.open` → `INVOICE_VIEW_INVOICE_CLICKABLE` 变 0 | dev |
| R4 | `bash scripts/verify-3377.sh r4 > docs/evidence/3377/R4-weapp-neutral.txt` | `docs/evidence/3377/R4-weapp-neutral.txt` | exit 0；首行 provenance；含 `WEAPP_PAGES_UNTOUCHED=1`、`WEAPP_CHANGED_FILES=0`、`PRODUCT_FILES_CHANGED=3`、`TEST_FILE_CHANGED=1`、`WEAPP_MEMBERSHIP_IMPORTS_SHARED=1`、`WEAPP_INVOICE_IMPORTS_SHARED=1`、`SCOPE_DIFF_EXIT=0`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | diff 触碰 `frontend-mobile/src/pages-weapp/**` → `WEAPP_PAGES_UNTOUCHED` 变 0、`WEAPP_CHANGED_FILES` 非 0；改了本单外的产品页 → `PRODUCT_FILES_CHANGED` 不等于 3；测试文件未随 fix 提交 → `TEST_FILE_CHANGED` 变 0；weapp 入口改为独立实现（不再 import 共享 `.jsx`）→ 对应 `WEAPP_*_IMPORTS_SHARED` 变 0 | dev |
| R5 | `bash scripts/verify-3377.sh r5 > docs/evidence/3377/R5-eslint.txt` | `docs/evidence/3377/R5-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_FILES=4`、`ESLINT_NOUNDEF=0`、`ESLINT_PARSE_ERRORS=0`、`ESLINT_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 引入未定义变量 → `ESLINT_NOUNDEF` 大于 0；语法/配置错误 → `ESLINT_PARSE_ERRORS` 大于 0；漏跑某变更文件 → `ESLINT_FILES` 小于 4；eslint 非 0 退出 → `ESLINT_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3377.sh r6 > docs/evidence/3377/R6-docs.txt` | `docs/evidence/3377/R6-docs.txt` | exit 0；首行 provenance；含 `DOC_UI_3377=1`、`DOC_UI_SCROLL_CONTRACT=1`、`DOC_H5WEAPP_3377=1`、`DOCS_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | `ui.md` 未加行 → `DOC_UI_3377` 变 0；行内缺平台成因（`taro-shim` / 定高 / `overflowY` 任一）→ `DOC_UI_SCROLL_CONTRACT` 变 0；`h5-weapp-differences.md` 无 `#3377` 行 → `DOC_H5WEAPP_3377` 变 0 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `installFetchMock()` + `/users/me` → `fixtures.user`（`membership_level_id:''`）；路由 `/membership` | `cd frontend-mobile && node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/h5-scroll-contract-3377.test.jsx -t '#3377-MEMBERSHIP'`（包装于 `scripts/verify-3377.sh r1`） | `docs/evidence/3377/R1-membership.txt` | 出现「消费总额」；`[data-testid="membership-scroll"]` 存在且 `getComputedStyle().overflowY === 'auto'`；`container.firstElementChild` 即该容器；`classList` 含 `h-screen`；`style.backgroundColor` 为 `rgb(253, 251, 247)` 或 `#FDFBF7`；「获取推广二维码」与折叠条均为容器后代；`fireEvent.click('会员规则与权益手册')` 后出现「收起 ▲」；等价容器（去 `overflowY`）判假；`MEMBERSHIP_CASES_PASS=2` | 回退为无 `overflowY` 的容器 → `MEMBERSHIP_OVERFLOW_AUTO` 失配；样式挪到内层卡片 → `MEMBERSHIP_ROOT_CONTAINER` 失配；守卫恒真 → `MEMBERSHIP_NO_OVERFLOW_RED` 失配 |
| R2 | `localStorage.agreement_consent_result='agree'`；`/users/me` → `fixtures.user`；路由 `/register` | `cd frontend-mobile && node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/h5-scroll-contract-3377.test.jsx -t '#3377-REGISTER'`（包装于 `scripts/verify-3377.sh r2`） | `docs/evidence/3377/R2-register.txt` | 容器存在且 `overflowY=auto`、为渲染根、`h-screen` 保留；`邮编（选填）` 为容器后代且 `fireEvent.change` 后值为 `350000`；提交按钮为容器后代、`disabled=false`、点击后 `dialog.alert` 收到「请输入姓名」；等价容器去 `overflowY` 判假；`REGISTER_CASES_PASS=2` | 去掉 `overflowY` → `REGISTER_OVERFLOW_AUTO` 失配；移除 `h-screen` → `REGISTER_HSCREEN_KEPT` 失配；提交按钮被移出容器 → `REGISTER_SUBMIT_IN_SCROLL` 失配 |
| R3 | `/user/invoices/eligible` 2 条 + `/user/invoices` 1 条（含 `invoice_file`）；路由 `/invoice` | `cd frontend-mobile && node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/h5-scroll-contract-3377.test.jsx -t '#3377-INVOICE'`（包装于 `scripts/verify-3377.sh r3`） | `docs/evidence/3377/R3-invoice.txt` | 两个容器各自 `overflowY=auto` 且 `height` 字面量为 `calc(100vh - 120px)` / `calc(100vh - 60px)`；点首个列表项后「提出申请」出现且不在容器内；切「已申请」后「查看发票」可点并调用 `window.open`；等价容器去 `overflowY` 判假；底条移入容器后「在容器外」判定判假；`INVOICE_CASES_PASS=3` | 复用同一 `data-testid` → 证据混淆；底条移入容器 → `INVOICE_BAR_OUTSIDE_SCROLL` 失配；`height` 改成别的值 → 对应 `*_HEIGHT_KEPT` 失配 |
| R4 | fix commit 的 `git diff --name-only <merge-base>..<fix>` | `bash scripts/verify-3377.sh r4` | `docs/evidence/3377/R4-weapp-neutral.txt` | 产品文件恰 3 个（`MembershipCenter.jsx` / `Register.jsx` / `Invoice.jsx`）；`pages-weapp/**` 改动数 0；测试文件 1 个；两个 weapp 入口仍 `import` 共享 `.jsx` | 触碰 `pages-weapp/**`（哪怕加同一行 `overflowY`）→ `WEAPP_PAGES_UNTOUCHED` 失配；顺手改本单外页面 → `PRODUCT_FILES_CHANGED` 失配 |
| R5 | fix commit 的 4 个变更文件 | `cd frontend-mobile && node_modules/.bin/eslint src/pages/MembershipCenter.jsx src/pages/Register.jsx src/pages/Invoice.jsx scripts/page-smoke/h5-scroll-contract-3377.test.jsx`（包装于 `scripts/verify-3377.sh r5`） | `docs/evidence/3377/R5-eslint.txt` | eslint 输出的 `no-undef` 计数为 0；解析错误 0；文件数 4；exit 0 | 引入未定义变量 → `ESLINT_NOUNDEF` 失配；只跑 3 个文件 → `ESLINT_FILES` 失配 |
| R6 | 修后 `docs/spec/ui/ui.md` §2.1a 与 `docs/cases/h5-weapp-differences.md` §2 | `bash scripts/verify-3377.sh r6` | `docs/evidence/3377/R6-docs.txt` | 两文件各存在一行含 `#3377`；`ui.md` 行另含 `定高` / `overflowY` / `taro-shim`；差异行另含 `ScrollView` / `overflowY` / `会员中心` | 行内缺平台成因 → `DOC_UI_SCROLL_CONTRACT` 失配；差异行缺 `#3377` → `DOC_H5WEAPP_3377` 失配 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3377`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3377` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：三页的滚动契约与交互可达只由 R1/R2/R3 承担（jsdom `render(`/`fireEvent`）；weapp 中性只由 R4（diff 作用域）；lint 只由 R5；规格/差异口径只由 R6。禁止用「构建通过」「源码 grep 到 `overflowY`」替代 R1–R3。
- **用户面语义**：R1–R3 断言对象是用户可见文案（`消费总额` / `获取推广二维码` / `会员规则与权益手册` / `邮编（选填）` / `注  册` / `未申请` / `已申请` / `提出申请` / `查看发票`）与其可交互行为；样式只作为**可滚动所需契约**的结构证据。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上跑一次 R1/R2/R3 用例并把失败日志存到 `tmp/red-green-3377.log`（本地复核物，不入证据），确认因缺 `data-testid` / `overflowY` 而红；再落地 B1–B3 后重跑取得全绿。用例自带的 4 条负例（按页各 1 条 + Invoice 底条 1 条）作为常驻可证伪守卫。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3377/R1-membership.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3377/R2-register.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3377/R3-invoice.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3377/R4-weapp-neutral.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3377/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3377/R6-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3377/pre-ready-3377.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- `docs/evidence/3377/evidence.json`：`schema_version=1`、`issue=3377`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。

### 8. Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（契约 / 底部可达可点 / 等价容器负例） |
| R2 | render | jsdom 真实渲染 `/register`（契约 / 最底部输入可编辑 / 提交可点 / 负例） |
| R3 | render | jsdom 真实渲染 `/invoice` 两个 Tab（契约 / 列表项可点 / 底条在容器外 / 两条负例） |
| R4 | static | diff 作用域断言（非 UI 行） |
| R5 | static | eslint 静态断言（非 UI 行） |
| R6 | static | 文档条款静态断言（非 UI 行；由 D7 的 Owner static exemption 承接） |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定**：本三页的 H5 可滚动性由容器自身的 `overflowY: 'auto'` 表达；容器已定高，故**不引入** `flex-1` / `minHeight: 0`（那是 flex 子项形态的解法），也不引入全局 CSS | Architect（平台事实见 §0 第 13 条；形态见 §0 第 1–4 条） |
| D2 | **不改页面结构**：会员中心卡片/文案/顺序、注册字段集合与协议流、发票 Tab 条与固定底条、`h-screen` / `calc(100vh - Npx)` 字面量、`Invoice` 根 `View` 全部保持 | 最小变更 + Issue「禁止」清单 |
| D3 | **weapp 副本零改动**：三页中 `MembershipCenter` / `Invoice` 由 `pages-weapp/**` 直接 import 共享 `.jsx`，weapp 原生 `ScrollView` 自带滚动；`Register` 为 H5 专有。加 `overflowY` 对 weapp 中性（`pages-weapp/MyLeases.jsx:168` 先例），但不改 `pages-weapp/**` | §0 第 12 条；R4 断言 |
| D4 | **底条在滚动容器外**：`Invoice` 的 `position: fixed` 底条必须保持 `ScrollView` 的兄弟节点，任何把它移入容器的实现判红（`INVOICE_BAR_OUTSIDE_SCROLL` + `INVOICE_BAR_INSIDE_RED`） | §0 第 7 条 |
| D5 | **既有 Register 用例不改写**：`register-address-3313.test.jsx` / `second-doc-retired-3162.test.jsx` 逐字保持并全绿（R2 的 `REGISTER_EXISTING_*`） | §0 第 14 条；Issue「不得改写其它既有用例」 |
| D6 | **不跑全量套件**：本单只跑 R1–R6 行级命令 + `go build ./...` 编译冒烟；`go test ./...`、全量 `npm run smoke` / `build:weapp` 由 Gate-Board #2450 批次承担（weapp 副本零改动，无需重建产物） | #2651 吞吐规则 |
| D7 | **UI static exemption（Owner 豁免）**：R4/R5/R6 为 diff 作用域 / lint / 文档断言（`evidence_type: static`），不适用 `render(` 形状要求；R1–R3 必须是行为级 render 证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D8 | **几何观感走人力回执**：H5 真机/浏览器「能滚到底并点到」的像素级确认在验收阶段由 Owner 复核（经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不以「jsdom 不报错」冒充像素证据 | §1 工具盲区第 1 条 |
| D9 | `historical_baseline` = 修前「容器无 `overflowY`、H5 退化为整页滚动」；`target_semantics` = 修后「容器 `overflowY:'auto'` 框内滚动」。本单**只允许** target 口径进入正向断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D10 | **差异行编号不锚字母**：`h5-weapp-differences.md` 的新行编号取表尾 +1（当前 A27），断言只锚 `#3377`；若并行 Issue 先占用编号，实施时顺延，不改断言 | `#3369` 亦拟新增该表行，编号可能竞争 |

### 10. Out of Scope

- 同族其它子单：`#3373`（购物车 / 我的）、`#3374`（技师端 3 页）、`#3375`（乐器报损 3 页）、`#3376`（我的租赁 / 搜索 / 维修报价 / 维修工单详情）、`#3369`（批量结算 `/checkout`）——**不在本单实现**，各自独立验收。
- `#3372`（`onScrollToLower` 在 H5 无效）机制不同，另单处理。
- 不属本族的根层 `min-h-screen` / `minHeight:100vh` 页面（`Messages.jsx`、`ReceivingInterface.jsx`、`ShippingInterface.jsx`、`StaffReceiveConfirm.jsx`、`ReturnConfirm.jsx`、`Renewal.jsx`、`Setting.jsx` 等）走文档流滚动，**不改**。
- `Mall.jsx:56` 用 `<View style={{flex:1, overflow:'auto'}}>`（无 `ScrollView`）已满足，不改。
- 不改 `frontend-mobile/src/pages-weapp/**`（D3）；不改 `taro-shim.js` 的 `ScrollView` 映射（会波及全站，另立议题）；不改 `page-smoke` 既有用例。
- 不改三页的任何文案、字段、校验、跳转、Tab 顺序、按钮禁用条件、`Invoice` 申请提交链路（`/invoice-confirm`）。
- 不做真机/H5 像素截图回执：由验收阶段人力清单承接（D8），不另开跟踪 Issue。
- 不跑 `go test ./...` / 全量 `npm run smoke` / `build:weapp`（Gate-Board #2450，D6）。

### 11. Files（变更文件清单）

- `frontend-mobile/src/pages/MembershipCenter.jsx`（B1：根 `ScrollView` 加 `data-testid="membership-scroll"` + `overflowY:'auto'` + `WebkitOverflowScrolling:'touch'`）
- `frontend-mobile/src/pages/Register.jsx`（B2：根 `ScrollView` 加 `data-testid="register-scroll"` + 同上两项）
- `frontend-mobile/src/pages/Invoice.jsx`（B3：两处 `ScrollView` 各加独立 `data-testid` + `overflowY` + `WebkitOverflowScrolling`，`height` 字面量保留）
- `frontend-mobile/scripts/page-smoke/h5-scroll-contract-3377.test.jsx`（新增：R1/R2/R3 渲染契约 + 交互可达 + 4 条负例 + 用例计数 token）
- `frontend-mobile/src/pages-weapp/membership/index.tsx`（**零改动**：R4 断言其仍 `import` 共享 `.jsx`）
- `frontend-mobile/src/pages-weapp/invoice/index.tsx`（**零改动**：同上）
- `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx`（**零改动**：R2 回归面）
- `frontend-mobile/scripts/page-smoke/second-doc-retired-3162.test.jsx`（**零改动**：R2 回归面）
- `scripts/verify-3377.sh`（新增：`r1`–`r6` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.1a 新增定高 `ScrollView` 行）
- `docs/cases/h5-weapp-differences.md`（§2 新增 `#3377` 差异行）
- `docs/evidence/3377/plan.md`
- `docs/evidence/3377/R1-membership.txt`
- `docs/evidence/3377/R2-register.txt`
- `docs/evidence/3377/R3-invoice.txt`
- `docs/evidence/3377/R4-weapp-neutral.txt`
- `docs/evidence/3377/R5-eslint.txt`
- `docs/evidence/3377/R6-docs.txt`
- `docs/evidence/3377/evidence.json`
- `docs/evidence/3377/changed-files.txt`
- `docs/evidence/3377/work-summary.md`
- `docs/evidence/3377/pre-ready-3377.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3377.sh r1`（会员中心）/ `r2`（注册 + 既有 2 用例回归）/ `r3`（发票两个 Tab）/ `r4`（weapp 中性）/ `r5`（eslint）/ `r6`（文档口径）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3377 --summary-file docs/evidence/3377/work-summary.md --changed-files docs/evidence/3377/changed-files.txt --evidence-file docs/evidence/3377/evidence.json --report docs/evidence/3377/pre-ready-3377.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...`、全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D6）

### Workload

- Size: S
- Basis: 3 个产品文件（每文件 1–2 行 `style` 补齐）+ 1 个新增渲染用例 + 1 个证据 runner + 2 处文档口径；6 条证据行全部为 jsdom/静态，无 migration、无 API 契约、无 weapp 构建、无外部依赖
- Confidence: high（缺陷可静态定位到 4 个容器；平台链路 `vite alias → taro-shim → div` 与「无全局 overflow」均已核对；同仓先例 `#1424`/`#2042`/`#1895` 与 `pages-weapp/MyLeases.jsx:168` 一致）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.1a（跨端渲染基本准则表，`min-h-0` 行在 `:146`） | 只登记「`flex-1` 子项须加 `min-h-0 overflow-y-auto`」；**未覆盖「容器自身定高」形态** | 新增一行「定高 `ScrollView` 必须显式 `overflowY`（H5）」：写明 H5 `ScrollView = div`（`taro-shim`）→ `scrollY` 不生效；容器自身 `h-screen` / `calc(100vh - Npx)` 时必须补 `overflowY: 'auto'`（可加 `WebkitOverflowScrolling: 'touch'`）；反例/正例各一；标注 `#3377`（会员中心 / 注册 / 发票） | 规格缺该口径 → 实现只写 `scrollY` 时 H5 退化为整页滚动（本单现场），后续改动无据可依 |
| `docs/cases/h5-weapp-differences.md` §2（可接受差异清单，表尾 A26） | 未登记「H5 定高 `ScrollView` 需显式 `overflowY`、weapp 原生框内滚动」这一机制差异 | 新增一行（编号表尾 +1，当前 A27）：场景=会员中心/注册/发票；H5 机制=必须显式 `overflowY`；weapp 机制=原生 `ScrollView` 自带滚动（共用同一 `.jsx`，注册页 H5 专有）；判定=**两端用户可见结果须等价**（内容框内滚动、页首/底条不随内容滚走），weapp 副本不加 `overflowY` | AGENTS「H5 ↔ weapp 强制同步要求」：未登记即等于静默引入平台差异 |

### Bug Reflection Matrix

| 症状 | 触发条件 | 根因 | 测试盲区 | 同族路径 | 修复层 | 红绿实证 | 防复发 |
|------|----------|------|----------|----------|--------|----------|--------|
| 会员中心内容超出首屏后，H5 上定高框失效、页首随内容滚走 | 打开 `/membership`，内容高度 > 视口 | 根 `ScrollView`（`h-screen`）无 `overflowY`；H5 端 `ScrollView = div` | 无任何 page-smoke 用例覆盖该页滚动容器 | `MembershipCenter.jsx:159`（本单）；其余同族见 `#3373`–`#3376`/`#3369` | 页面容器 `style` 层（不碰 `taro-shim`） | 修前 R1 因缺 `data-testid`/`overflowY` 红；修后全绿（`tmp/red-green-3377.log`） | `ui.md` §2.1a 新增定高 `ScrollView` 行 + R1 常驻守卫 |
| 注册页最底部字段（详细地址/邮编）在 H5 上看不到或点不到 | 打开 `/register` 滚到底部 | 同上（`Register.jsx:163` 且无 `style`） | 既有 2 个用例只断言地址保存/证件入口，不覆盖滚动契约 | `Register.jsx:163` | 页面容器 `style` 层 | R2 修前红（无 `data-testid`）；修后 `REGISTER_BOTTOM_INPUT_*` 绿 | 新增行 + R2 常驻负例（去 `overflowY` 判假） |
| 发票页 Tab 与固定底条在 H5 整页滚动中失去固定关系 | 打开 `/invoice`，列表项多于一屏 | 两个 `ScrollView` 定高但无 `overflowY` | 无页面用例 | `Invoice.jsx:79`/`:113` | 页面容器 `style` 层 | R3 修前红；修后两个 Tab 均绿 | 新增行 + R3 的「底条在容器外」+「底条移入容器判假」双守卫 |
| 用户报「页面能滚动」但其实是整页滚动，滚动位置与底色错位（内容露出容器外） | 手指在内容区滑动 | 容器无 `overflow` 时溢出内容参与文档流 | 只测「页面可滚动」会假绿 | 同族全部定高容器 | 同上 | R1–R3 断言容器自身 `overflowY`，不以「页面能滚」为准 | `ui.md` 明确「容器自身 `overflowY`」是唯一判据 |
| weapp 侧行为被误改（共用 `.jsx` 顺手改到原生容器） | 开发在同文件里改 `pages-weapp/**` 或改 `taro-shim` | 共享 `.jsx` 与 weapp 副本边界不清 | 无 diff 作用域守卫 | `pages-weapp/membership|invoice/index.tsx` | 约束层（不在本单改） | R4 `WEAPP_PAGES_UNTOUCHED` / `WEAPP_CHANGED_FILES=0` | R4 常驻 diff 作用域断言 |
| 修「滚动」时顺手改文案/字段/Tab 顺序，引入无关回归 | 同一提交里做多余重构 | 缺少「禁止改动面」清单 | 文案类断言脆弱（改文案也能过） | 三页全部 | 变更面约束 | 结构断言（`h-screen`/`height`/字段锚点）+ 既有用例零改动 | 本计划 `## Out of Scope` + D2/D5 |
| 证据用「构建通过」或「源码里有 overflowY」冒充 | 赶进度跳过渲染证据 | 缺少可证伪证据形态 | 静态探针不触发真实组件 | 全部 | 证据层 | R1–R3 全是 jsdom `render(`/`fireEvent`；R4–R6 静态但非 UI 断言 | `Evidence Types` + D7 + plan-lint `E_UI_EVIDENCE` |
| 并行子单（`#3373`–`#3376`）重复改同一页面造成冲突 | 多个 `/work` 同时进行 | 拆分表与文件作用域未对齐 | 无跨单 diff 守卫 | 同族各页 | 协调层 | 本单 `PRODUCT_FILES_CHANGED=3` 仅限三页 | 父单 `#3370` Split Summary + 本单 R4 断言 |
| 差异清单编号冲突（`#3369` 亦拟新增该表行） | 两单并行合并 | 表尾编号是共享资源 | 无编号守卫 | `h5-weapp-differences.md` §2 | 文档层 | R6 只锚 `#3377`，不锚字母（D10） | 实施时按表尾 +1 取值，避免硬编码 |

Model: DeepSeek V4.1 Flash 1017

