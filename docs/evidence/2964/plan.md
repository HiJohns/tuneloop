## Accepted Plan — #2964 [Follow-up of #2962] 员工身份不得走顾客交易链路（/checkout、/payment 直链 + 服务端下单门控）（Rev 3）

Rev 3（2026-12-03，补计划：接管 #2963 冒烟用例的身份夹具缺失；plan_gap 响应；上一版为 Rev r2）。

Rev 3 对 Rev 2 的唯一更正：R7 原写 `BASE_CART_2963_EXIT=1`（要求 `base` 树上重跑该用例取红样），需为一条对照复制整棵前端依赖，成本不合理 → 改为**夹具行数断言** `CART_2963_FIXTURE_LINES=3`（该文件 3 个 `describe` 都必须显式设 `customerToken()`；漏设任一，`SMOKE_EXIT`/`CART_2963_EXIT` 同时变红），红样证据引用 escalation 评论中已记录的实测（`11 failed / 12`）。

Tags: bug, code:go, code:js, code:cross-platform, role-multi, api-contract, golden-acceptance

> **Architect 裁定摘要**：#2962 已把购物车链路按身份收敛（首页/详情页入口不渲染、`/cart` 只渲染阻断视图），但**直链 `/checkout`、`/payment` 与服务端下单接口仍是敞口**：员工身份（`isStaffRole()` 为真）手工输入 URL / 历史链接 / 登录回跳仍能看到下单与支付控件；`POST /api/user/orders`（`userOptionalAuth` 组）完全不校验身份，脚本或第三方客户端可直接下单。本单把同一「顾客域 = 顾客身份专用」规则补齐到确认订单页、支付页与**服务端下单入口**（单件 + 批量），并同步 UI / API 规格。
>
> **本单不引入新业务规则**：#2962 发布后员工身份在详情页已无「立即租赁」、购物车已阻断，说明「员工上下文不得走顾客下单链路」是已落地的决定；本单只是把**同一规则的执行一致性**补齐（直链与服务端）。同一自然人切回顾客上下文仍可正常下单/支付（订单归属 `user_id`，与身份上下文无关）。


### Rev 2 补丁（plan_gap 响应，2026-12-03）

`/work` 按 `root_cause: plan_gap` 上报：#2969（`Merge pull request #2969 from HiJohns/issue-2963`）把
`frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` 并入 develop 时，**该文件从未声明身份前提**，
而 `setup.js:44-50` 的默认 token 是员工（`makeToken()`：`role: STAFF` + `oid`/`tid`），`Cart.jsx:379` 自
#2962 起对员工只渲染 `cart-staff-blocked` → 该文件 11 条用例全红（`Expected 2 + Received 0`）。

**本 Rev 的裁定：方案 A（扩 Files 接管该夹具修复），不拆单、不改 R7 口径。**

| 判据 | 事实（本机可复现） |
|------|--------------------|
| 时序 | `git log -- frontend-mobile/src/pages/Cart.jsx` → `2fc02e9a2 fix(issue-2962)`（14:11）早于 `0a3c4fbbc feat(issue-2963)`（14:35，含该用例文件）；`142201ad6 merge: origin/develop into issue-2963`（15:00）只解了 docs 冲突 |
| 未声明身份 | `grep -n "customerToken\|makeToken\|useToken" frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` → **0 命中**（对照 `staff-cart-2962.test.jsx:26-27` 显式声明两份 token） |
| 阻断点 | `frontend-mobile/src/pages/Cart.jsx:355,379` → `isStaff` 时 `return` 阻断视图（`cart-staff-blocked`），`cart-item-sn` / `cart-item-title` / `cart-item-cover` 不存在 |
| 为何不拆单（方案 B） | 该用例文件**正是本单 R7 的回归面**（R7 = `npm run smoke` 全量）；拆单会让本单 R7 的 `SMOKE_EXIT=0` 被一条与身份门控无关的外部 Issue 阻塞，违反「一次交付一个可验证契约」，并让 develop 在整批期间保持红灯 |
| 为何不改 R7 口径（方案 C） | baseline-diff 口径会永久降低本单回归强度（既存红可长期存在）；本单本来就是「身份夹具治理」Issue，把同源夹具缺陷一并收口才是根因闭合 |
| 边界（D11） | 只加**身份夹具**（1 行 import + `beforeEach` 内 `useToken(customerToken())`）；**不改任何断言**、不改 `Cart.jsx`、不回改 #2962/#2963 冻结合同 |

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 前端身份唯一口径 = `isStaffRole()`（`oid`/`tid` 非空 **或** 角色非 `USER`/`GUEST`） | `frontend-mobile/src/utils/role.js:10-17`；`docs/spec/ui/ui.md:3257` 已登记 |
| 2 | H5 确认订单页**无任何身份门控**：`Checkout()` 直接按 `?id=` 分派 `SingleCheckout` / `BatchCheckout` | `frontend-mobile/src/pages/Checkout.jsx:1270-1280`；明细渲染 `:68`、`:807` |
| 3 | weapp 确认订单页是**独立实现**，同样无门控（不是 H5 薄壳） | `frontend-mobile/src/pages-weapp/Checkout.jsx:1261-1268`；薄壳 `frontend-mobile/src/pages-weapp/checkout/index.tsx` |
| 4 | H5 支付页无门控：`Payment()` 挂载即拉 `/pay/calculate` 与 credit-status，随后渲染支付控件 | `frontend-mobile/src/pages/Payment.jsx:20-92`（两个 `useEffect` 在 `:41`、`:72`） |
| 5 | weapp 支付页是独立实现（`pages-weapp/payment/Payment.jsx`），同样无门控 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:21-140`；薄壳 `frontend-mobile/src/pages-weapp/payment/index.tsx` |
| 6 | 服务端下单入口**零身份校验**：`CreateOrder` / `BatchCreateOrder` 首行即 `ShouldBindJSON` | `backend/handlers/user_rental.go:395`（单件）、`:1004`（批量）；路由 `backend/main.go:791`、`:803`（`userOptionalAuth` 组） |
| 7 | 后端业务角色口径 `GetBusinessRole()`：`role == ""` 或 `USER` → customer（不因 `oid`/`tid` 判员工），与前端 claims 口径**不完全等价**（遗留 `USER + oid/tid` token） | `backend/middleware/iam.go:624-670`；判定顺序 #2681 / #2687 |
| 8 | 后端**不存在** staff-context 谓词（`grep -rn "IsStaffContext" backend` → 0 命中） | 本单实测 |
| 9 | 既有冒烟默认 token 是**员工**（`role: STAFF` + `oid`/`tid`），顾客域 6 条路由与 1 条支付用例因此在改动后命中阻断视图 | `frontend-mobile/scripts/page-smoke/setup.js:44-50`；`mock-platform.js:43-56`；`routes.js:11-27`、`:70-91`；`smoke.test.jsx:51-89` |
| 10 | 错误码表 §14.4 无 `40312`；全仓 `grep -rn "40312" backend frontend-pc/src frontend-mobile/src docs` → 0 命中（可占用） | `docs/spec/api/api.md:8555-8585` |
| 11 | 规格缺口：`ui.md` §2.7 只写购物车身份可用范围，§2.14（支付页）与 §2.22（下单页）无身份条目；`api.md` §6.2/§6.3 只写「游客支持」，无身份门控 | `docs/spec/ui/ui.md:1116-1121`、`:1372-1390`、`:1541-1550`；`docs/spec/api/api.md:2997-3010`、`:3047-3060` |
| 12 | 其它顾客域写入面（`/user/pending-orders`、`/pay/calculate`、支付回调）不在本单：它们不创建订单，且要保障**在途订单**可继续支付 | `backend/main.go:800-803`；Decision Lock D9 |

**结论**：可交付修复 = ①4 处页面按 `isStaffRole()` 收敛（H5/weapp × 确认订单/支付），员工态只渲染阻断视图；②新增后端 staff-context 谓词并在单件 + 批量下单入口前置拒绝（403 + `40312` + 中文可行动文案）；③身份夹具渲染用例（员工/顾客双向 + 可证伪负例）+ 请求级用例；④翻转既有顾客域用例的 token 夹具（断言不变）；⑤weapp 产物探针；⑥`ui.md` / `api.md` 规格同步。

### 变更点

B1. `frontend-mobile/src/pages/Checkout.jsx`（H5 确认订单页）

- `import { isStaffRole } from '../utils/role'`；
- `Checkout()`（`:1270`）在 `useSearchParams()` / `useNavigate()` 之后、`if (id)` 之前：`const isStaff = isStaffRole()`，为真时**直接 return 阻断视图**（`data-testid="checkout-staff-blocked"`）；
- 阻断视图内容：标题「员工账户不支持下单」+ 说明「请切换到顾客身份后使用」+ 动作「去首页」（`data-testid="checkout-staff-go-home"`，`onClick={() => navigate('/')}`）；**不渲染**「提交订单 / 确认支付 / 费用明细 / 地址表单」；
- 因为阻断在 `SingleCheckout` / `BatchCheckout` **挂载之前**返回，员工态不会发起地址/乐器/担保人请求；
- 新增节点只用内联 style，不新增 className（零禁区类）。

B2. `frontend-mobile/src/pages-weapp/Checkout.jsx`（weapp 确认订单页，独立实现）

- 同 B1（`import { isStaffRole } from '../utils/role'`；`Checkout()` 在 `:1261`，在 `Taro.getCurrentInstance()` 之后判定）；
- 动作「去首页」用 `Taro.switchTab({ url: '/pages-weapp/home/index' })`（Home 是 tabBar 页，`navigateTo` 会静默失败）；
- testid 与文案与 B1 逐字一致（两端同一契约）。

B3. `frontend-mobile/src/pages/Payment.jsx`（H5 支付页）

- `import { isStaffRole } from '../utils/role'`；`Payment()`（`:20`）在 `useSearchParams` / `useNavigate` / 两个 `useState` / 两个 `useEffect` 之后、`if (loading)` 之前判定 `isStaff` 并 return 阻断视图（`data-testid="payment-staff-blocked"`，标题「员工账户不支持支付」+「请切换到顾客身份后使用」+ 去首页 `data-testid="payment-staff-go-home"`）；
- 两个数据 effect 首行加 `if (isStaff) return`（员工态不发 `/pay/calculate`、`/orders/:id/credit-status`）；
- 阻断视图**不渲染**支付按钮、金额明细、优惠码、点数选择。

B4. `frontend-mobile/src/pages-weapp/payment/Payment.jsx`（weapp 支付页，独立实现）

- 同 B3（`Payment()` 在 `:21`；判定放在 `useLoad` / `useDidShow` / `useEffect` 等全部 hook 之后）；数据 effect 首行短路；「去首页」走 `Taro.switchTab({ url: '/pages-weapp/home/index' })`。

B5. `backend/middleware/iam.go`（新增 staff-context 谓词）

- 新增 `func IsStaffContext(ctx context.Context) bool`：角色非空且非 `USER`/`GUEST` **或** `oid`/`tid` 非空 → true（与 `frontend-mobile/src/utils/role.js` 的 `isStaffRole()` 同一口径）；
- 注释锁定：本谓词**仅用于顾客域端点的身份门控**；数据面 scoping 仍以 `GetBusinessRole()` 为准（#2681/#2687），**不修改** `GetBusinessRole()` 的既有判定（遗留 `USER + oid/tid` 在数据面仍是 customer）。

B6. `backend/handlers/user_rental.go`（服务端下单前置拒绝）

- `CreateOrder`（`:395`）与 `BatchCreateOrder`（`:1004`）**函数首行**（在 `ShouldBindJSON`、`EnsureLocalUser`、任何 DB/IAM 写之前）：
  `if middleware.IsStaffContext(c.Request.Context()) { c.JSON(http.StatusForbidden, gin.H{"code": 40312, "message": "员工账户不支持下单，请切换到顾客身份后使用"}); return }`
- 零副作用：员工请求不绑定、不建影子用户、不落订单（与 #2934「守卫早于绑定/IAM」同模式）。

B7. 前端错误码登记（两端同串，防漂移）

- `frontend-mobile/src/services/errorMessages.js` 的 `ERROR_CODE_MAP` 增 `40312: '员工账户不支持下单，请切换到顾客身份后使用'`；
- `frontend-pc/src/services/errorMessages.js` 的 `ERROR_CODE_MAP` 同串登记（PC 当前无该端点调用点，登记只为两端口径一致，见 D4）。

B8. 测试

- 新增 `frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx`（`render` + `@testing-library` 真实渲染，沿用 `setup.js` 夹具与 `installFetchMock()`，`customerToken()` 覆盖顾客身份）：
  - H5 确认订单（`src/pages/Checkout`）：员工 → 有 `checkout-staff-blocked`、无「提交订单」；顾客 → 无阻断、有「提交订单」；
  - weapp 确认订单（`src/pages-weapp/checkout` 薄壳）：员工 → 有 `checkout-staff-blocked`；顾客 → 有「提交订单」；
  - H5 支付（`src/pages/Payment`，stub `/pay/calculate`）：员工 → 有 `payment-staff-blocked`、无支付按钮；顾客 → 无阻断、有支付按钮；
  - weapp 支付（`src/pages-weapp/payment` 薄壳）：员工 → 有 `payment-staff-blocked`；顾客 → 有支付按钮；
  - **可证伪负例**：文件内定义 `NaiveCheckout` / `NaivePayment`（修前形态：无条件渲染「提交订单」/支付按钮）并断言判定器在其上判「可见/可提交」→ `NAIVE_CHECKOUT_RED=1`、`NAIVE_PAYMENT_RED=1`，证明断言不是恒真。
- 新增 `backend/middleware/staff_context_2964_test.go`（表驱动）：`STAFF+org` → true；`USER` 无组织 → false；`USER+oid/tid` → true；`""` + `tid` → true；`GUEST` 无组织 → false；全空 → false。
- 新增 `backend/handlers/user_rental_2964_test.go`（沿用 `user_rental_2512_test.go` 的 `testfixtures.SetupTestDB` + 中间件上下文注入模式）：
  - 员工上下文（`role=STAFF`、`tid`/`oid` 非空）+ 单件下单 → `403` + `40312` + 订单 0 条；
  - 员工上下文 + 批量下单 → `403` + `40312` + 订单 0 条；
  - 顾客上下文（`role=USER`、无 `tid`/`oid`，`testutil.SeedVerifiedCustomer` + 可用乐器）→ `201` + `20000`（不受影响正例）。
- 翻转既有顾客域用例的 token 夹具（断言一行不改）：
  - `frontend-mobile/scripts/page-smoke/routes.js`：条目新增可选 `token`（`'customer'` / `'staff'`），H5 `/checkout`×2、H5 `/payment`、weapp checkout×2、weapp payment 六行标 `token: 'customer'`；另新增 4 行 `token: 'staff'`（同名路由 + markers 为阻断文案）；
  - `frontend-mobile/scripts/page-smoke/smoke.test.jsx`：渲染前按 `route.token` 写入 token（`customerToken()` / `makeToken()`），并给「payment credit gate」用例设顾客 token；
  - `frontend-mobile/scripts/page-smoke/rent-days-input.test.jsx`、`checkout-address-save-2774.test.jsx`、`checkout-batch-total-2436.test.jsx`：新增/追加 `beforeEach` 设 `customerToken()`，既有断言不变。
- **B0 前置自检（实施前）**：先只加测试骨架 + 翻转夹具、不改实现，跑 `npx vitest run --config vitest.config.js scripts/page-smoke/staff-order-gate-2964.test.jsx`，确认基线渲染无 fatal error；若基线本身失败（非本单引入）→ 按 `root_cause: plan_gap` 走 `scripts/escalation_router.sh`，不得用静态 grep 替证据。

B9. 文档与证据脚本

- `docs/spec/ui/ui.md`：§2.7 补「同一身份规则继续适用于 `/checkout` 与 `/payment`」；§2.14 增「身份可用范围（#2964）」；§2.22 增「确认订单页身份可用范围（#2964）」（见 `## Core Update`）；
- `docs/spec/api/api.md`：§6.2 / §6.3 各增「员工上下文 → `403` + `40312` + 固定中文，且在任何绑定/IAM/落库之前」；§14.4 增 `40312` 行；
- `scripts/verify-2964.sh`：`r1`–`r9`（沿用 `scripts/verify-2962.sh` 结构：首行 provenance、node 22 探测、`FIX_REF` 锚点、重命令经 `~/.config/opencode/scripts/heavy-run.sh`、`tmp/` 不作证据；Go 行同样经 `heavy` 包装）。


B10. `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（**Rev 2 新增**，身份夹具修复）

- import 追加 `customerToken`（同目录 `./mock-platform`，已在 `mock-platform.js:43-56` 导出）；
- 文件顶部新增与 `staff-cart-2962.test.jsx:30-38` 同款 `useToken(token)` 小工具（最多 6 行）；
- 三个 `describe` 的 `beforeEach` 内调用 `useToken(customerToken())`（购物车属顾客域；员工态另有
  `staff-cart-2962.test.jsx` 覆盖）；
- **断言、fixture、用例标题一行不改**（`H5_SN_NAV` / `WEAPP_SN_NAV` / `SN_FULL_TEXT` 等既有 token 语义不变）；
- 边界：不改 `Cart.jsx`、不改 `setup.js` 默认 token（#2962 D8：默认 token 全局不漂移）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 确认订单页按身份渲染（`render` + `@testing-library`，DOM 断言 `checkout-staff-blocked`） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx` | `bash scripts/verify-2964.sh r1` | 员工 token（`oid`/`tid` 非空） / 顾客 token（`role=USER`） | H5（jsdom 真实 render） | 员工有 `checkout-staff-blocked` 且无「提交订单」；顾客无阻断且有「提交订单」；`NAIVE_CHECKOUT_RED=1` | R1 |
| R2 weapp 确认订单页按身份渲染（`render` 薄壳 `pages-weapp/checkout`） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx` | `bash scripts/verify-2964.sh r2` | 员工 token / 顾客 token | weapp 源（jsdom 真实 render） | 员工有 `checkout-staff-blocked`；顾客有「提交订单」 | R2 |
| R3 H5 支付页按身份渲染（`render`，DOM 断言 `payment-staff-blocked`） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx` | `bash scripts/verify-2964.sh r3` | 员工 token / 顾客 token（`/pay/calculate` 打桩） | H5（jsdom 真实 render） | 员工有 `payment-staff-blocked` 且无支付按钮；顾客有支付按钮且无阻断；`NAIVE_PAYMENT_RED=1` | R3 |
| R4 weapp 支付页按身份渲染（`render` 薄壳 `pages-weapp/payment`） | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx` | `bash scripts/verify-2964.sh r4` | 员工 token / 顾客 token | weapp 源（jsdom 真实 render） | 员工有 `payment-staff-blocked`；顾客有支付按钮 | R4 |
| R5 服务端下单身份门控（单件 + 批量）与谓词单测（`go test` 定向） | `backend/middleware/iam.go`、`backend/handlers/user_rental.go`、`backend/middleware/staff_context_2964_test.go`、`backend/handlers/user_rental_2964_test.go` | `bash scripts/verify-2964.sh r5` | 员工上下文 / 顾客上下文；单件与批量 | 后端（Go 单测） | 员工：`403` + `40312` + 订单 0 条；顾客：`201` + `20000`；谓词 6 例全对 | R5 |
| R6 weapp 构建产物与静态探针（两份编译产物存在 / 门控字面量 / 原生标签 / 禁区类） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`（产物 dist-weapp 不入库） | `bash scripts/verify-2964.sh r6` | `npm run build:weapp`（node 22，先删旧产物） | weapp | 构建 0；两份产物 JS 存在；门控字面量在产物；`NATIVE_HTML_TAGS=0`；`FORBIDDEN_CLASS_ADDED=0` | R6 |
| R7 既有冒烟全量回归（含翻转后的顾客域 token 夹具、4 条 staff 路由行，与 **Rev 2 的 #2963 用例身份夹具**） | `frontend-mobile/scripts/page-smoke/routes.js`、`frontend-mobile/scripts/page-smoke/smoke.test.jsx`、`frontend-mobile/scripts/page-smoke/rent-days-input.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`、`frontend-mobile/scripts/page-smoke/checkout-batch-total-2436.test.jsx`、`frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` | `bash scripts/verify-2964.sh r7` | 全量 `npm run smoke`（vitest 全用例）+ `cart-item-nav-2963.test.jsx` 单独复跑 + 该文件身份夹具行数断言 | H5 与 weapp 源 | `SMOKE_EXIT=0`、`FLIPPED_FIXTURES=5`、`ROUTES_CUSTOMER=6`、`ROUTES_STAFF=4`、`SKIPPED_CASES=0`、`CART_2963_EXIT=0`、`CART_2963_FIXTURE_LINES=3` | R7 |
| R8 H5 生产构建（构建冒烟） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages/Payment.jsx` | `bash scripts/verify-2964.sh r8` | `npm run build`（node 22） | H5 | `H5_BUILD_EXIT=0` 且 `frontend-mobile/dist/index.html` 存在 | R8 |
| R9 ESLint（改动文件零 error，`no-undef` 零命中） | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx` | `bash scripts/verify-2964.sh r9` | `npx eslint`（node 22，scoped 到改动文件） | H5 与 weapp 源 | `ESLINT_EXIT=0`，无 `no-undef` | R9 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 员工 `makeToken()`（`role: STAFF` + `oid`/`tid`）/ 顾客 `customerToken()`（`role: USER`）；`fetch` 走既有 `installFetchMock()`，`cart_user-1` 含 1 件 `fixtures.cartItem` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/staff-order-gate-2964.test.jsx -t 'R1'`（包装于 `scripts/verify-2964.sh r1`） | `docs/evidence/2964/R1-checkout-h5.txt` |
| R2 | 同上两份 token；渲染 `src/pages-weapp/checkout` 薄壳（含 `PageShell` + `useIdentityGuard`） | 同 vitest 入口，用例 `R2-`（包装于 `scripts/verify-2964.sh r2`） | `docs/evidence/2964/R2-checkout-weapp.txt` |
| R3 | 同上两份 token；`/pay/calculate` 返回 `{code:20000, data:{type:'rent',title:'租赁支付',amount:35400,details:{},wallet:null}}`，`/credit-status` 返回 `{code:20000, data:{}}` | 同 vitest 入口，用例 `R3-`（包装于 `scripts/verify-2964.sh r3`） | `docs/evidence/2964/R3-payment-h5.txt` |
| R4 | 同上两份 token；渲染 `src/pages-weapp/payment` 薄壳 | 同 vitest 入口，用例 `R4-`（包装于 `scripts/verify-2964.sh r4`） | `docs/evidence/2964/R4-payment-weapp.txt` |
| R5 | `testfixtures.SetupTestDB` + 员工上下文（`ContextKeyRole=STAFF`、`ContextKeyTenantID`/`ContextKeyOrgID` 非空）与顾客上下文（`role=USER`、组织为空 + `testutil.SeedVerifiedCustomer` + 可用乐器） | `bash scripts/verify-2964.sh r5`（内部 `go test ./handlers ./middleware -run '^Test(CreateOrderStaffGate2964|IsStaffContext2964)' -count=1 -v` 经 `heavy-run.sh`） | `docs/evidence/2964/R5-server-gate.txt` |
| R6 | fix commit 的两处 weapp 源 + 全新 `dist-weapp`（先 `rm -rf`） | `cd frontend-mobile && npm run build:weapp` 后由 `scripts/verify-2964.sh r6` 做产物探针 | `docs/evidence/2964/R6-weapp-artifact.txt` |
| R7 | 既有全量 smoke 用例集（翻转后 4 个文件显式顾客 token；`routes.js` 6 行顾客 + 4 行员工；**Rev 2：`cart-item-nav-2963.test.jsx` 三个 `describe` 的 `beforeEach` 设 `customerToken()`**）；并断言该文件身份夹具行数 `CART_2963_FIXTURE_LINES=3` | `cd frontend-mobile && npm run smoke`（包装于 `scripts/verify-2964.sh r7`） | `docs/evidence/2964/R7-smoke-regression.txt` |
| R8 | fix commit 的前端源 + 全新构建 | `cd frontend-mobile && npm run build`（包装于 `scripts/verify-2964.sh r8`） | `docs/evidence/2964/R8-h5-build.txt` |
| R9 | fix commit 的 4 个改动源文件 + 新增用例文件 | `cd frontend-mobile && npx eslint <改动文件>`（包装于 `scripts/verify-2964.sh r9`） | `docs/evidence/2964/R9-eslint.txt` |

### Assertions

- R1：`VITEST_EXIT=0`、`CHECKOUT_H5_STAFF_BLOCKED=1`、`CHECKOUT_H5_STAFF_SUBMIT=0`、`CHECKOUT_H5_CUSTOMER_SUBMIT=1`、`CHECKOUT_H5_CUSTOMER_BLOCKED=0`、`NAIVE_CHECKOUT_RED=1`。
- R2：`VITEST_EXIT=0`、`CHECKOUT_WEAPP_STAFF_BLOCKED=1`、`CHECKOUT_WEAPP_STAFF_SUBMIT=0`、`CHECKOUT_WEAPP_CUSTOMER_SUBMIT=1`。
- R3：`VITEST_EXIT=0`、`PAYMENT_H5_STAFF_BLOCKED=1`、`PAYMENT_H5_STAFF_PAY_BTN=0`、`PAYMENT_H5_CUSTOMER_PAY_BTN=1`、`PAYMENT_H5_CUSTOMER_BLOCKED=0`、`NAIVE_PAYMENT_RED=1`。
- R4：`VITEST_EXIT=0`、`PAYMENT_WEAPP_STAFF_BLOCKED=1`、`PAYMENT_WEAPP_STAFF_PAY_BTN=0`、`PAYMENT_WEAPP_CUSTOMER_PAY_BTN=1`。
- R5：`GO_TEST_EXIT=0`、`GO_BUILD_EXIT=0`、`STAFF_SINGLE_HTTP=403`、`STAFF_SINGLE_CODE=40312`、`STAFF_SINGLE_ORDERS=0`、`STAFF_BATCH_HTTP=403`、`STAFF_BATCH_CODE=40312`、`STAFF_BATCH_ORDERS=0`、`CUSTOMER_SINGLE_HTTP=201`、`CUSTOMER_SINGLE_CODE=20000`、`STAFF_CONTEXT_CASES=6`、`STAFF_CONTEXT_MISMATCH=0`。
- R6：`WEAPP_BUILD_EXIT=0`、`WEAPP_CHECKOUT_JS=1`、`WEAPP_PAYMENT_JS=1`、`CHECKOUT_GUARD_IN_BUNDLE=1`、`PAYMENT_GUARD_IN_BUNDLE=1`、`PROBE_SELFTEST_STRIPPED=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`。
- R7：`SMOKE_EXIT=0`、`FLIPPED_FIXTURES=5`、`ROUTES_CUSTOMER=6`、`ROUTES_STAFF=4`、`SKIPPED_CASES=0`、`CART_2963_EXIT=0`（#2963 用例文件单独复跑全绿）、`CART_2963_FIXTURE_LINES=3`（`grep -c 'useToken(customerToken())'` = 3；漏设任一 `describe` 的身份即 FAIL）。
- R8：`H5_BUILD_EXIT=0`、`H5_DIST_INDEX=1`。
- R9：`ESLINT_EXIT=0`、`NO_UNDEF=0`。
- 负例（必须判红，不得恒真）：员工态出现「提交订单/支付按钮」→ 对应 `*_SUBMIT` / `*_PAY_BTN` 期望值翻转即 FAIL；顾客态出现阻断视图 → `*_CUSTOMER_BLOCKED=1` 即 FAIL；把 `NaiveCheckout` / `NaivePayment` 当判定对象时判不出「可提交/可支付」→ `NAIVE_*_RED=0` FAIL（断言恒真/恒假）；员工上下文下单返回 2xx 或落订单 → R5 FAIL；顾客上下文被误拒（非 201/20000）→ R5 FAIL；谓词表任一例不符 → `STAFF_CONTEXT_MISMATCH>0` FAIL；weapp 构建失败或页面产物缺失或门控字面量不在产物 → R6 FAIL；`dist-weapp` 出现原生 HTML 标签或新增禁区类 → R6 FAIL；用例靠 skip 通过 → `SKIPPED_CASES>0` FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2964.sh r1 > docs/evidence/2964/R1-checkout-h5.txt` | `docs/evidence/2964/R1-checkout-h5.txt` | exit 0 且含 `VITEST_EXIT=0` `CHECKOUT_H5_STAFF_BLOCKED=1` `CHECKOUT_H5_STAFF_SUBMIT=0` `CHECKOUT_H5_CUSTOMER_SUBMIT=1` `CHECKOUT_H5_CUSTOMER_BLOCKED=0` `NAIVE_CHECKOUT_RED=1` | PASS（6 项 token 全为期望值） | 员工确认页仍可提交、顾客被误阻断、可证伪负例未判红 → FAIL | dev |
| R2 | `bash scripts/verify-2964.sh r2 > docs/evidence/2964/R2-checkout-weapp.txt` | `docs/evidence/2964/R2-checkout-weapp.txt` | exit 0 且含 `VITEST_EXIT=0` `CHECKOUT_WEAPP_STAFF_BLOCKED=1` `CHECKOUT_WEAPP_STAFF_SUBMIT=0` `CHECKOUT_WEAPP_CUSTOMER_SUBMIT=1` | PASS（4 项 token 全为期望值） | weapp 确认页员工态仍渲染下单控件、顾客被误阻断 → FAIL | dev |
| R3 | `bash scripts/verify-2964.sh r3 > docs/evidence/2964/R3-payment-h5.txt` | `docs/evidence/2964/R3-payment-h5.txt` | exit 0 且含 `VITEST_EXIT=0` `PAYMENT_H5_STAFF_BLOCKED=1` `PAYMENT_H5_STAFF_PAY_BTN=0` `PAYMENT_H5_CUSTOMER_PAY_BTN=1` `PAYMENT_H5_CUSTOMER_BLOCKED=0` `NAIVE_PAYMENT_RED=1` | PASS（6 项 token 全为期望值） | 员工支付页仍渲染支付控件、顾客被误阻断、可证伪负例未判红 → FAIL | dev |
| R4 | `bash scripts/verify-2964.sh r4 > docs/evidence/2964/R4-payment-weapp.txt` | `docs/evidence/2964/R4-payment-weapp.txt` | exit 0 且含 `VITEST_EXIT=0` `PAYMENT_WEAPP_STAFF_BLOCKED=1` `PAYMENT_WEAPP_STAFF_PAY_BTN=0` `PAYMENT_WEAPP_CUSTOMER_PAY_BTN=1` | PASS（4 项 token 全为期望值） | weapp 支付页员工态仍渲染支付控件、顾客被误阻断 → FAIL | dev |
| R5 | `bash scripts/verify-2964.sh r5 > docs/evidence/2964/R5-server-gate.txt` | `docs/evidence/2964/R5-server-gate.txt` | exit 0 且含 `GO_TEST_EXIT=0` `GO_BUILD_EXIT=0` `STAFF_SINGLE_HTTP=403` `STAFF_SINGLE_CODE=40312` `STAFF_SINGLE_ORDERS=0` `STAFF_BATCH_HTTP=403` `STAFF_BATCH_CODE=40312` `STAFF_BATCH_ORDERS=0` `CUSTOMER_SINGLE_HTTP=201` `CUSTOMER_SINGLE_CODE=20000` `STAFF_CONTEXT_CASES=6` `STAFF_CONTEXT_MISMATCH=0` | PASS（12 项 token 全为期望值） | 员工下单 2xx 或落订单、批量漏改、顾客被误拒、谓词口径漂移 → FAIL | dev |
| R6 | `bash scripts/verify-2964.sh r6 > docs/evidence/2964/R6-weapp-artifact.txt` | `docs/evidence/2964/R6-weapp-artifact.txt` | exit 0 且含 `WEAPP_BUILD_EXIT=0` `WEAPP_CHECKOUT_JS=1` `WEAPP_PAYMENT_JS=1` `CHECKOUT_GUARD_IN_BUNDLE=1` `PAYMENT_GUARD_IN_BUNDLE=1` `PROBE_SELFTEST_STRIPPED=1` `NATIVE_HTML_TAGS=0` `FORBIDDEN_CLASS_ADDED=0` | PASS（8 项 token 全为期望值） | 构建失败、页面产物缺失、门控字面量不在产物、原生 HTML 标签、新增禁区类 → FAIL | dev |
| R7 | `bash scripts/verify-2964.sh r7 > docs/evidence/2964/R7-smoke-regression.txt` | `docs/evidence/2964/R7-smoke-regression.txt` | exit 0 且含 `SMOKE_EXIT=0` `FLIPPED_FIXTURES=5` `ROUTES_CUSTOMER=6` `ROUTES_STAFF=4` `SKIPPED_CASES=0` `CART_2963_EXIT=0` `CART_2963_FIXTURE_LINES=3` | PASS（7 项 token 全为期望值） | 既有用例退化为红（含 #2963 用例未修夹具）、夹具未翻转、路由行数不符、有用例被 skip、`CART_2963_FIXTURE_LINES` ≠ 3 → FAIL | dev |
| R8 | `bash scripts/verify-2964.sh r8 > docs/evidence/2964/R8-h5-build.txt` | `docs/evidence/2964/R8-h5-build.txt` | exit 0 且含 `H5_BUILD_EXIT=0` `H5_DIST_INDEX=1` | PASS（2 项 token 全为期望值） | 构建失败或产物缺失 → FAIL | dev |
| R9 | `bash scripts/verify-2964.sh r9 > docs/evidence/2964/R9-eslint.txt` | `docs/evidence/2964/R9-eslint.txt` | exit 0 且含 `ESLINT_EXIT=0` `NO_UNDEF=0` | PASS（2 项 token 全为期望值） | ESLint error 或出现 `no-undef` → FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2964.sh`（`r1`–`r9`；首行 provenance、node 22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点（默认 `git log --grep="^fix(issue-2964)"`）、vitest / Taro 构建 / vite 构建 / go test 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2964/`）：
  - `docs/evidence/2964/R1-checkout-h5.txt`
  - `docs/evidence/2964/R2-checkout-weapp.txt`
  - `docs/evidence/2964/R3-payment-h5.txt`
  - `docs/evidence/2964/R4-payment-weapp.txt`
  - `docs/evidence/2964/R5-server-gate.txt`
  - `docs/evidence/2964/R6-weapp-artifact.txt`
  - `docs/evidence/2964/R7-smoke-regression.txt`
  - `docs/evidence/2964/R8-h5-build.txt`
  - `docs/evidence/2964/R9-eslint.txt`
- 红样对照：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:backend/handlers/user_rental.go` 与 `frontend-mobile/src/pages/Checkout.jsx`，断言基线「无 staff 门控」= `BASE_STAFF_GATE_ABSENT=1`，只作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2964 --summary-file tmp/pre-ready-2964-summary.md --changed-files tmp/pre-ready-2964-changed.txt --evidence-file docs/evidence/2964/evidence.json --report docs/evidence/2964/pre-ready-2964.json`（`--affected-cmd "cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/staff-order-gate-2964.test.jsx"`）。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | `render` + `@testing-library` 真实渲染 H5 确认订单页，两份身份 seed 的 DOM 断言 |
| R2 | render | `render` weapp 确认订单薄壳（含 PageShell），身份双向断言 |
| R3 | render | `render` + `waitFor` 渲染 H5 支付页（`/pay/calculate` 打桩） |
| R4 | render | `render` weapp 支付薄壳，身份双向断言 |
| R5 | test | Go 定向单测（谓词表 + 单件/批量请求级），非全量套件（`-run` 限定） |
| R6 | build | `npm run build:weapp` 产物 + 页面 JS 门控字面量 / wxml 原生标签 / 禁区类探针 |
| R7 | render | 既有全量 vitest 用例集（含翻转夹具后的顾客域用例与 staff 路由行） |
| R8 | build | `npm run build`（H5）构建冒烟 |
| R9 | static | scoped ESLint（`no-undef` 零命中）；不替代 R1–R4 的渲染证据 |

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 员工身份直链 `/checkout` 仍可下单 | 手工 URL / 历史链接 / 登录回跳 | 确认订单页无身份门控，入口隐藏只关掉了正常入口 | 确认页没有任何身份可见性用例 | weapp 独立实现同构 | 页面渲染层（`pages/Checkout.jsx`、`pages-weapp/Checkout.jsx`） | 修前「提交订单」可见 → 修后 `checkout-staff-blocked` | 身份用例双向 + staff 路由冒烟行 |
| 员工身份直链 `/payment` 仍可支付 | 同上 | 支付页无身份门控 | 支付页只用默认（员工）token 跑冒烟 | weapp 支付独立实现 | 页面渲染层（`pages/Payment.jsx`、`pages-weapp/payment/Payment.jsx`） | 修前支付按钮可见 → 修后 `payment-staff-blocked` | 同上 + 顾客态断言守住不误伤 |
| 绕过 UI 直连 `POST /api/user/orders` 下单 | 脚本 / 第三方客户端 | 服务端零身份校验，前端门控不是安全边界 | handler 只有顾客/游客用例，无员工负例 | 批量下单端点 | 服务端 handler 层 | 修前 `201` → 修后 `403` + `40312` 且订单 0 条 | handler 请求级用例 + 谓词单测 |
| 批量下单端点漏改 | 只改单件路径 | 邻里实现未同步（#1014 邻居检查） | 无批量负例 | `BatchCreateOrder` | 服务端 handler 层 | 批量同样 `403` + `40312` | 同一测试文件两用例 |
| 前后端身份口径漂移 | 遗留 `USER + oid/tid` token | 前端 claims 判定与后端 `GetBusinessRole` 语义不同 | 无谓词级单测 | 其它顾客域端点 | 中间件层（新增 `IsStaffContext`，不改 `GetBusinessRole`） | 谓词 6 例表驱动全对 | `api.md` §6.2/§6.3 写明口径，谓词注释锁定用途 |
| 员工收到不可行动的拒绝 | 直连 API | 复用通用 `40300` 或只打日志 | 断言只看 HTTP 状态 | — | 服务端 + 两端码表 | `403` + `40312` + 中文文案，码表同串 | R5 断言 code + 文案，`grep 40312` 三处一致 |
| 既有顾客域用例因默认员工 token 集体变红 | 默认 token = 员工 | 夹具与身份语义耦合 | 用例未声明身份前提 | 其它顾客域路由 | 测试夹具层 | 翻转后 `SMOKE_EXIT=0`、`FLIPPED_FIXTURES=5` | 需要顾客身份的用例显式 `customerToken()`；禁止 skip 过关 |
| 小程序仍是旧行为 | 只验 H5 | weapp 是独立实现（`pages-weapp/Checkout.jsx`、`pages-weapp/payment/Payment.jsx`） | 冒烟只渲染部分 weapp 页 | 其它 weapp 副本 | 页面层 + 产物探针 | `CHECKOUT_GUARD_IN_BUNDLE=1`、`PAYMENT_GUARD_IN_BUNDLE=1` | 单测覆盖 weapp 源 + R6 产物探针 |
| 门控误伤顾客/游客 | 条件写宽（如只判 `role !== ''`） | 判定未复用唯一口径 | 无顾客正例 | 所有顾客域入口 | 页面 + 服务端 | 顾客 `201`/正常页面、游客不受影响 | 每个身份用例都配顾客正例与可证伪负例 |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.7 只有购物车「身份可用范围」；§2.14（订单支付）无身份条目；§2.22（下单页）只讲物流费提醒 | §2.7 补一句「同一身份规则继续适用于 `/checkout` 与 `/payment`（见 §2.14 / §2.22）」；§2.14 新增「身份可用范围（#2964）」：员工身份（`isStaffRole()` 为真）只渲染阻断视图（`payment-staff-blocked` + 「员工账户不支持支付」+「去首页」），不渲染支付金额/优惠码/支付按钮；§2.22 新增「确认订单页身份可用范围（#2964）」：员工身份只渲染阻断视图（`checkout-staff-blocked` + 「员工账户不支持下单」+「去首页」），不渲染「提交订单」/地址表单/费用明细，且不自动跳转 | 用户可见契约：哪个身份能看到并操作下单与支付控件。不写进 spec，下一处直链入口会重复同一缺陷 |
| `docs/spec/api/api.md` | §6.2 / §6.3 只写「游客支持」与 `org_id` 派生，无身份门控；§14.4 错误码表无 `40312` | §6.2 / §6.3 各新增「员工上下文（`IsStaffContext` 为真）→ `403` + `40312` + 固定中文『员工账户不支持下单，请切换到顾客身份后使用』，且在任何绑定/IAM/落库之前」；§14.4 新增 `| 40312 | 员工上下文使用顾客域下单接口（员工账户不支持下单） |` | 服务端身份契约必须可被调用方（移动端 / 第三方）核对；与新码表登记同批落地 |

### 被翻转的既有断言（语义变更清单）

| 位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/setup.js:44-50`（默认 token = 员工） | 顾客域页面在默认 token 下渲染真实页面 | **默认 token 不变**；顾客域用例必须显式设 `customerToken()` | 与 #2962 D8 同策略：默认 token 全局不漂移，避免其它用例语义变化 |
| `frontend-mobile/scripts/page-smoke/routes.js` 的 H5 `/checkout`×2、H5 `/payment`、weapp checkout×2、weapp payment | 默认员工 token 渲染真实页面，markers 为「费用明细/提交订单/应付总额/支付确认」 | 6 行显式 `token: 'customer'`，**markers 与断言不变** | 这些路由是顾客域，身份前提必须显式 |
| `frontend-mobile/scripts/page-smoke/routes.js`（新增 4 行 `token: 'staff'`） | —（无该行） | 员工 token 渲染阻断视图，markers 为「员工账户不支持下单」/「员工账户不支持支付」 | 直链阻断需要路由级证据，且不削弱既有的顾客态覆盖 |
| `frontend-mobile/scripts/page-smoke/smoke.test.jsx`「payment credit gate」用例 | 依赖默认员工 token 渲染支付页 | 用例内设 `customerToken()`，断言不变 | 同上 |
| `frontend-mobile/scripts/page-smoke/rent-days-input.test.jsx` | 依赖默认员工 token 渲染 H5 Checkout | 新增 `beforeEach` 设 `customerToken()`；天数字段断言不变 | 同上 |
| `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx` | 依赖默认员工 token | `beforeEach` 增 `customerToken()`；四个地址场景断言不变 | 同上 |
| `frontend-mobile/scripts/page-smoke/checkout-batch-total-2436.test.jsx` | 依赖默认员工 token（H5 + weapp） | 新增 `beforeEach` 设 `customerToken()`；「应付合计」断言不变 | 同上 |

| `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（Rev 2） | 无身份声明 → 沿用默认员工 token → 渲染 `cart-staff-blocked`，11 条用例全红（`Expected 2 + Received 0`） | 三个 `describe` 的 `beforeEach` 设 `customerToken()`，**断言与 fixture 一行不改** | 购物车属顾客域；#2969 合入时 develop 已含 #2962 的员工阻断，用例缺身份前提（本 Rev 接管）|

### Input Truth & Tool Preflight

- **Source of truth**：
  - 前端身份 = `frontend-mobile/src/utils/role.js:10-17` 的 `isStaffRole()`（唯一口径，`ui.md:3257` 已登记）；
  - 后端身份 = 本单新增的 `middleware.IsStaffContext`（镜像前端口径）+ 既有 `middleware.GetBusinessRole`（数据面口径，不改动）；
  - 端点 = `backend/main.go` 的路由注册（`POST /api/user/orders`、`POST /api/user/orders/batch`，均在 `userOptionalAuth` 组）；
  - 页面实现 = H5 `frontend-mobile/src/pages/Checkout.jsx` / `Payment.jsx`，weapp `frontend-mobile/src/pages-weapp/Checkout.jsx` / `pages-weapp/payment/Payment.jsx`（各自独立实现，不是薄壳）；样式禁区清单 = `AGENTS.md` §weapp 样式禁区（新增节点一律内联 style）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rn "isStaffRole" frontend-mobile/src/pages/Checkout.jsx frontend-mobile/src/pages-weapp/Checkout.jsx frontend-mobile/src/pages/Payment.jsx frontend-mobile/src/pages-weapp/payment/Payment.jsx` → 修前 0 命中；
  - `grep -rn "checkout-staff-blocked\|payment-staff-blocked" frontend-mobile/src` → 修前 0 命中；
  - `grep -rn "IsStaffContext" backend` → 修前 0 命中；
  - `grep -rn "40312" backend frontend-pc/src frontend-mobile/src docs` → 修前 0 命中（确认码未占用）；
  - `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-item-nav-2963.test.jsx` → 修后必须全绿（`CART_2963_EXIT=0`）；修前红样已由 escalation 评论记录（`11 failed / 12`，`Expected 2 + Received 0`），本单不复制 base 树重跑；
  - `bash scripts/api-endpoint-check.sh --check docs/evidence/2964/plan.md` → `UNKNOWN=0`；
  - `git diff --stat <fix>` 只应出现实现 6 文件 + 测试 8 文件 + 两端码表 2 文件 + 证据脚本 1 + 规格 2 + 证据目录。
- **损坏输入拒绝规则**：
  - `dist-weapp` 不存在或构建失败 → R6 判红（不得复用旧产物；r6 先 `rm -rf dist-weapp`）；
  - 两份页面产物 JS 任一缺失、或门控字面量不在产物 → R6 判红；
  - wxml 原生 HTML 标签探针非空 / 新增行命中禁区类 → R6 判红；
  - `go test` 未打印任一 token（说明测试没跑到断言）→ R5 判红；
  - 用例被 `skip` / `only` 或删除以迁就实现 → R7 判红（`SKIPPED_CASES>0`）；
  - R1–R4 若改为源码 grep 而非 `render` 实际渲染 → 自检判红（不得静态替代）。
- **工具盲区（必须由 Work Summary 记录）**：
  - jsdom 只能断言 DOM 存在性，**不能**证明真机像素/观感；真机确认属部署侧（D7）；
  - `npm run build:weapp` / `npm run build` / `npm run smoke` 必须 node 22（Taro v4 在 v24 报 `module is not defined in ES module scope`）；脚本内探测 `$HOME/.nvm/versions/node/v22.*`；
  - weapp 产物中文为 `\uXXXX` 转义，R6 探针同时接受明文与转义形态，并做 `PROBE_SELFTEST_STRIPPED` 自证伪；
  - `pages-weapp/payment` 的 `useLoad` / `useDidShow` 在 jsdom 下由 `taro-stub.js` 提供；该页冒烟行既有通过记录，新增用例沿用同一 stub；
  - Go 证据只跑定向 `-run`（谓词表 + 两个 handler 用例），全量回归由批次 gate 承担。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 前端身份口径 | 统一 `utils/role.js` 的 `isStaffRole()`（JWT `oid`/`tid`/`role`），**不读** `/users/me` role 快照（缓存滞后正是 #2962 的放大因素）。本计划锁定 |
| D2 | 后端身份口径 | 新增 `middleware.IsStaffContext`（镜像 D1），**不修改** `GetBusinessRole`（数据面 scoping 口径，遗留 `USER + oid/tid` 在数据面仍是 customer）。授权门控与数据面口径分离，`api.md` §6.2 写明。本计划锁定 |
| D3 | 阻断方式 | 页面**不渲染**下单/支付控件，改为页内阻断视图（同 #2962 D2/D3）：不自动跳转（避免深链/回跳循环），保留可断言形态；顾客与游客行为不变。本计划锁定 |
| D4 | 服务端拒绝形态 | `403` + 专用码 `40312` + 中文文案「员工账户不支持下单，请切换到顾客身份后使用」；移动端与 PC 的 `ERROR_CODE_MAP[40312]` 同串登记（#2597 防漂移）。不复用 `40301`（押金资格语义）与 `40300`（通用权限不足，文案不可行动）。本计划锁定 |
| D5 | 批量端点 | `POST /api/user/orders/batch` 同规则（#1014 邻居检查），不得只改单件。本计划锁定 |
| D6 | 冒烟框架身份夹具 | 允许对 `routes.js` / `smoke.test.jsx` 做**追加式**改动：新增可选 `token` 字段与 4 条 staff 行；**既有断言语义一行不改**（markers 不变）。Architect 授权，同 Issue 内不修改评分/断言规则。本计划锁定 |
| D7 | 真机（iOS/Android）截图确认 | 属部署侧：收口时创建 `[Ops-Followup of #2964]`（`waitForConfirm`，无 `status:*`），**不作为合同行**。Architect / ops |
| D8 | 文档范围 | 只改 `docs/spec/ui/ui.md`（§2.7 / §2.14 / §2.22）与 `docs/spec/api/api.md`（§6.2 / §6.3 / §14.4）；不改 `docs/cases/h5-weapp-differences.md`（两端规则一致，无新增 H5↔weapp 差异）。本计划锁定 |
| D9 | 在途订单与支付链路 | 服务端**只拦「创建订单」**（单件 + 批量）。`/pay/calculate`、prepay、支付回调、`/user/pending-orders` 一律不加身份门控：历史/在途订单必须可继续支付；同一自然人切回顾客身份后仍可正常下单与支付（订单归属 `user_id`，与身份上下文无关）。本计划锁定 |
| D10 | 证据生成 | R1–R9 全部由 `scripts/verify-2964.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据。本计划锁定 |
| D11 | Rev 2：接管 `cart-item-nav-2963.test.jsx` 的身份夹具修复 | **Architect 授权（2026-12-03）**：该文件由 #2969 合入时缺身份前提（默认员工 token + #2962 的购物车员工阻断 → 11 红），而它正是本单 R7 的回归面。**只加身份夹具**（`customerToken()` + `beforeEach`，共 3 处，`CART_2963_FIXTURE_LINES=3`），断言/fixture 一行不改；不改 `Cart.jsx`、不改 `setup.js` 默认 token、不回改 #2962/#2963 冻结合同。本计划锁定 |

### Out of Scope

- 服务端对支付链路（`POST /api/pay/calculate`、prepay、支付回调）与 `/user/pending-orders` 的身份门控：与「在途订单必须可支付」冲突，属产品决策，需 Owner 裁定后另立 Issue（本单不做，见 D9）。
- 会员中心 / 发票 / 实名 / 信用评测 / 维修工单 / 退还等**其它**顾客域入口的身份收敛：发现差异先报告，另立 Issue。
- PC 端员工视角的下单入口（PC 无该端点调用点，本单只登记码表文案）。
- 刷新/退避语义、登录回跳 `post_auth_redirect` 目标路由调整（`/checkout` 保留可直达，员工态由阻断视图承接）。
- 真机像素级确认（D7 部署侧 Follow-up）。
- 不改 `middleware.GetBusinessRole`，不改既有购物车身份规则（#2962 冻结合同）。

### Dependencies

- 无（前置 Issue 已 `status:done` 合入，本单复用其 `isStaffRole()` 口径与 `customerToken()` 夹具，不构成阻塞依赖）。

### Workload

- Size: L
- Basis: 实现 6 文件（4 页面 + 中间件 + handler）+ 测试 9 文件（新 3 + 翻转 6，含 Rev 2 的 `cart-item-nav-2963.test.jsx` 身份夹具）+ 两端码表 2 + 证据脚本 1 + 规格 2；9 条证据行（含 weapp 构建、H5 构建、全量 smoke、ESLint、Go 定向）；无迁移与跨仓依赖
- Confidence: high（Rev 3 已把「develop 上 smoke 基线红」收敛为合同内夹具修复，并用 `CART_2963_FIXTURE_LINES=3` 做可证伪断言，避免为红样复制一棵前端依赖树）

### Files（变更文件清单）

- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/services/errorMessages.js`
- `frontend-pc/src/services/errorMessages.js`
- `backend/middleware/iam.go`
- `backend/handlers/user_rental.go`
- `backend/middleware/staff_context_2964_test.go`
- `backend/handlers/user_rental_2964_test.go`
- `frontend-mobile/scripts/page-smoke/staff-order-gate-2964.test.jsx`
- `frontend-mobile/scripts/page-smoke/routes.js`
- `frontend-mobile/scripts/page-smoke/smoke.test.jsx`
- `frontend-mobile/scripts/page-smoke/rent-days-input.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`
- `frontend-mobile/scripts/page-smoke/checkout-batch-total-2436.test.jsx`
- `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（Rev 2 新增：身份夹具修复）
- `scripts/verify-2964.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/evidence/2964/plan.md`
- `docs/evidence/2964/R1-checkout-h5.txt`
- `docs/evidence/2964/R2-checkout-weapp.txt`
- `docs/evidence/2964/R3-payment-h5.txt`
- `docs/evidence/2964/R4-payment-weapp.txt`
- `docs/evidence/2964/R5-server-gate.txt`
- `docs/evidence/2964/R6-weapp-artifact.txt`
- `docs/evidence/2964/R7-smoke-regression.txt`
- `docs/evidence/2964/R8-h5-build.txt`
- `docs/evidence/2964/R9-eslint.txt`
- `docs/evidence/2964/evidence.json`
- `docs/evidence/2964/pre-ready-2964.json`

Model: DeepSeek V4.1 Flash 1017


