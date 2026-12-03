## Accepted Plan — #2962 【BUG】以员工身份登录不应该看到购物车

Rev r1（2026-12-03，首版计划）。

Tags: bug, code:js, code:cross-platform, role-multi, golden-acceptance

> **Architect 裁定摘要**：双身份账号（顾客 + 员工）切换员工上下文后，JWT 带 `oid`/`tid`（`utils/role.js` 的 `isStaffRole()` 为真），但首页与详情页的**浮动购物车入口无条件渲染**、`/cart` 页对任何身份全量可用 → 员工身份看得到、打得开、还能「去结算」。本单把购物车入口与页面按**身份**收敛为顾客专用：入口不渲染（`{!isStaff && …}`）、购物车页在员工身份下只渲染阻断视图（无条目 / 无勾选 / 无「删除所选」/ 无「去结算」），顾客与游客行为一律不变。判定口径统一走 `isStaffRole()`，不读 `/users/me` 的 role 快照。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 身份判定唯一口径 = `utils/role.js` 的 `isStaffRole()`（`oid`/`tid` 非空 **或** 角色非 `USER`/`GUEST`），与后端 `GetBusinessRole` 对齐 | `frontend-mobile/src/utils/role.js:10-17`；`docs/spec/ui/ui.md:3234` 已登记该口径 |
| 2 | H5 首页浮动购物车入口**无条件渲染**，点击直接进 `/cart`（登录校验后才 `navigate('/cart')`） | `frontend-mobile/src/pages/Home.jsx:127-135`（`handleCartClick`）、`:512-525`（入口节点） |
| 3 | weapp 首页同样无条件渲染 + 点击进 `pages-weapp/cart` | `frontend-mobile/src/pages-weapp/Home.jsx:246-255`、`:593-601` |
| 4 | H5 详情页「加入购物车 / 立即租赁」已按 `isCustomer` 门控，但**浮动购物车入口无条件渲染** | `frontend-mobile/src/pages/Detail.jsx:56`（`isCustomer`）、`:78`（`handleAddToCart`）、`:443-457`（入口）、`:460`（底部栏条件） |
| 5 | weapp 详情页同构（`isCustomer` 门控底部栏，入口无条件） | `frontend-mobile/src/pages-weapp/Detail.jsx:55`、`:415-424`、`:427` |
| 6 | 购物车页 H5/weapp 共用同一份 `.jsx`，对任何身份全量可用（条目 / 勾选 / 批量删除 / 去结算） | `frontend-mobile/src/pages/Cart.jsx:340`（主 return）、`:303-315`（`handleCheckout`）、`:539-542`（「去结算」）；weapp 薄壳 `frontend-mobile/src/pages-weapp/cart/index.tsx` |
| 7 | 购物车存储以**自然人**为键（`cart_{user_id}`），同一账号切换顾客/员工上下文指向同一份数据 | `frontend-mobile/src/services/api.js:364-373`（`getCartKey`） |
| 8 | 现有 page-smoke 默认 token 是**员工**（`role: STAFF` + `oid`/`tid`），购物车相关用例因此会在本单改动后命中阻断视图 | `frontend-mobile/scripts/page-smoke/mock-platform.js:43-54`；`frontend-mobile/scripts/page-smoke/setup.js:47` |
| 9 | UI 规格只在 §2.8 写过「乐器可租且用户为顾客时显示『加入购物车』」，没有「员工身份整体不可用购物车」条目，也没有首页浮动入口的身份条件 | `docs/spec/ui/ui.md:1029-1113`、`:313-393`（§2.2 无购物车入口条目） |

**结论**：可交付修复 = ①5 处实现把购物车入口/页面按 `isStaffRole()` 收敛（首页 H5+weapp、详情页 H5+weapp、购物车页）；②新增渲染用例锁住「员工不可见/顾客游客可见」，并含可证伪负例；③翻新 3 个既有购物车用例的 token 夹具（语义已翻转，断言不变）；④weapp 构建产物与原生标签探针；⑤ui.md 登记身份条件。

### 变更点

B1. `frontend-mobile/src/pages/Home.jsx`（H5 首页）

- 引入 `import { isStaffRole } from '../utils/role'`，在组件内取 `const isStaff = isStaffRole()`（渲染期按 JWT claims 判定；无 token → `false`，游客可见）；
- 浮动购物车入口改为 `{!isStaff && (…)}`（**不渲染**，不用 `opacity` / `display:none`：需要「不存在」而不是「不可见却占位」），节点加 `data-testid="home-cart-entry"`；
- `handleCartClick` 首行加 `if (isStaff) return`（防御：未来若有新入口误挂也不会跳转）；
- 该入口位于 `<ScrollView>` **之外**（page 层 fixed 子节点），条件渲染不改变 ScrollView 内容高度 → 不触发 #1540 的滚动回弹形态。

B2. `frontend-mobile/src/pages-weapp/Home.jsx`（weapp 首页，独立实现）

- 同 B1（import 路径同为 `'../utils/role'`；`data-testid="home-cart-entry"`；`handleCartClick` 加同一守卫）；
- 入口同样在 `</ScrollView>` 之后，不影响 ScrollView 内容高度。

B3. `frontend-mobile/src/pages/Detail.jsx`（H5 详情页）

- `const isStaff = isStaffRole()`；派生 `const canShop = isRentable && isCustomer && !isStaff`；
- 浮动购物车入口 `{!isStaff && (…)}` + `data-testid="detail-cart-entry"`；
- 底部操作栏条件 `isRentable && isCustomer` → `isRentable && canShop`，员工落回**既有**的「乐器可租赁 / 当前乐器可供租赁」分支（不新增文案）；
- **不动**「归还乐器」等其它 `isCustomer` 分支（本单只管购物车链路）。

B4. `frontend-mobile/src/pages-weapp/Detail.jsx`（weapp 详情页）

- 同 B3（`data-testid="detail-cart-entry"`）。

B5. `frontend-mobile/src/pages/Cart.jsx`（H5/weapp 共享购物车页）

- 引入 `isStaffRole`；在所有 hook（3 个 `useEffect`、`useDidShow`、`useMemo` 的 `navBar`）**之后**、主 `return (` 之前插入员工阻断分支：
  - 复用既有 `cart-header`（标题仍为「购物车」+ 左侧返回），下方渲染阻断区：`data-testid="cart-staff-blocked"`、文案「员工账户不支持购物车」「请切换到顾客身份后使用」、动作「去首页」（走既有 `handleGoHome`）；
  - 阻断视图**不渲染**条目、勾选框、「删除所选(N)」、「去结算」；
  - **不清空** `cart_{user_id}` 存储（数据属同一自然人，切回顾客身份应原样还在）；
  - **不自动跳转**（避免深链/回跳循环，也保证可断言）；
  - 新增节点一律内联 style，不新增 className（规避 weapp 禁区类）。

B6. 测试

- 新增 `frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx`（vitest + `@testing-library/react` 的 `render` / `waitFor`，沿用 `scripts/page-smoke/setup.js` 夹具与 `fixtures.js`），本地 `mkToken(payload)` 覆盖身份：
  - H5 首页：员工 → 无 `home-cart-entry`；游客（清 token）→ 有；顾客 → 有；
  - weapp 首页（`frontend-mobile/src/pages-weapp/Home.jsx`）：员工 → 无 `home-cart-entry`；
  - H5 详情页：员工 → 无 `detail-cart-entry` 且无「加入购物车」；顾客 → 两者都有；
  - weapp 详情页：员工 → 无 `detail-cart-entry`；
  - H5 购物车页：员工 → 有 `cart-staff-blocked`、无条目名 / 无「去结算」/ 无「删除所选」；顾客 → 有条目 +「去结算」；
  - weapp 购物车薄壳（`frontend-mobile/src/pages-weapp/cart`）：员工 → 阻断视图；
  - **可证伪负例**：文件内定义 `NaiveCartEntry`（修前形态：入口无条件渲染）并断言本单的判定器对它判「可见」→ `NAIVE_ENTRY_RED=1`，证明断言不是恒真/恒假。
- `frontend-mobile/scripts/page-smoke/mock-platform.js`：新增 `export function customerToken()`（`role: 'USER'`、无 `oid`/`tid`）；既有 `makeToken()` 与 `installFetchMock()` 不动。
- 翻转 3 个既有购物车用例的 token 夹具（`beforeEach` 增加 `window.localStorage.setItem('token', customerToken())`），**断言一行不改**：`frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`、`frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx`、`frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`。
- **前置自检 B0（实施前）**：先只加测试骨架、不改实现，跑一次 `npx vitest run --config vitest.config.js scripts/page-smoke/staff-cart-2962.test.jsx`，确认 weapp 首页/详情页在 jsdom 下**基线无 fatal render error**；若基线本身渲染失败（非本单引入），记录现象并按 `root_cause: plan_gap` 走 `scripts/escalation_router.sh`，不得用「静态 grep 替证据」自行降级。

B7. 文档 `docs/spec/ui/ui.md`（`[Core Update Required]`，见 `## Core Update`）

- §2.2 首页新增「浮动购物车入口（#2962，用户可见契约）」：入口位置、顾客/游客可见、员工身份不渲染；
- §2.7 购物车页新增「身份可用范围（#2962）」：员工身份只渲染阻断视图（文案 + 去首页），不渲染条目/勾选/批量删除/去结算，且不清空本地 `cart_{user_id}`；
- §2.8 加入购物车条目补一句：按钮与浮动图标仅顾客身份显示（员工身份两者都不渲染）。

B8. 证据脚本 `scripts/verify-2962.sh`（沿用 `scripts/verify-2735.sh` 结构：`r1`–`r7`、首行 provenance、node 22 探测、`FIX_REF` 锚点、重命令经 `~/.config/opencode/scripts/heavy-run.sh`、`tmp/` 不作证据）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 首页浮动购物车入口按身份渲染（`render` + `@testing-library`，DOM 断言 `home-cart-entry`） | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx` | `bash scripts/verify-2962.sh r1` | 员工 token（`oid`/`tid` 非空）/ 顾客 token / 无 token（游客） | H5 与 weapp 源（jsdom 真实渲染） | 员工无 `home-cart-entry`；顾客与游客有；`NAIVE_ENTRY_RED=1`（可证伪） | R1 |
| R2 详情页浮动入口与「加入购物车」按身份渲染（`render` + DOM 断言） | `frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx` | `bash scripts/verify-2962.sh r2` | 员工 token / 顾客 token（`/users/me` 返回 `role=USER`） | H5 与 weapp 源（jsdom 真实渲染） | 员工无 `detail-cart-entry` 且无「加入购物车」；顾客两者都有 | R2 |
| R3 购物车页员工阻断视图（`render` + DOM 断言 `cart-staff-blocked`，H5 与 weapp 薄壳） | `frontend-mobile/src/pages/Cart.jsx`（经 weapp 薄壳 pages-weapp/cart 渲染）、`frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx` | `bash scripts/verify-2962.sh r3` | 员工 token（`cart_user-1` 内有 1 件乐器）/ 顾客 token 对照 | H5 与 weapp 薄壳（jsdom 真实渲染） | 员工：有 `cart-staff-blocked`、无条目名、无「去结算」、无「删除所选」；顾客：有条目 +「去结算」；阻断态仍含页头「购物车」 | R3 |
| R4 weapp 构建产物与静态探针（三份编译产物存在 / wxml 无原生 HTML 标签 / 新增行无禁区类） | `frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`、`frontend-mobile/src/pages/Cart.jsx`、产物 dist-weapp | `bash scripts/verify-2962.sh r4` | `npm run build:weapp`（node 22，先删旧产物）后检查 cart/home/detail 三份编译产物 JS | weapp | `WEAPP_BUILD_EXIT=0`、`WEAPP_CART_JS=1`、`WEAPP_HOME_JS=1`、`WEAPP_DETAIL_JS=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0` | R4 |
| R5 既有冒烟全量回归（含翻转 token 夹具后的 3 个购物车用例） | `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`、`frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx`、`frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`、`frontend-mobile/scripts/page-smoke/mock-platform.js` | `bash scripts/verify-2962.sh r5` | 全量 `npm run smoke`（vitest 全用例） | H5 与 weapp 源 | `SMOKE_EXIT=0`、`FLIPPED_FIXTURES=3`、`SKIPPED_CASES=0` | R5 |
| R6 H5 生产构建（构建冒烟） | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages/Cart.jsx` | `bash scripts/verify-2962.sh r6` | `npm run build`（node 22） | H5 | `H5_BUILD_EXIT=0` 且产物 `frontend-mobile/dist/index.html` 存在 | R6 |
| R7 ESLint（改动文件零 error，`no-undef` 零命中） | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx` | `bash scripts/verify-2962.sh r7` | `npx eslint`（node 22，scoped 到改动文件与新增用例） | H5 与 weapp 源 | `ESLINT_EXIT=0`，输出无 `no-undef` | R7 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 三份身份 seed：员工 `mkToken({sub:'user-1',role:'STAFF',oid:'org-1',tid:'tenant-1'})` / 顾客 `mkToken({sub:'user-1',role:'USER'})` / 游客（清 `token`）；`fetch` 走既有 `installFetchMock()` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/staff-cart-2962.test.jsx --reporter=verbose`（包装于 `scripts/verify-2962.sh r1`） | `docs/evidence/2962/R1-home-entry.txt` |
| R2 | 员工 token + `cart_user-1` 含 1 件 `fixtures.cartItem`；顾客 token + 同一份购物车（`/users/me` 打桩 `role=USER`） | 同上 vitest 入口，用例 `detail-entry-*`（包装于 `scripts/verify-2962.sh r2`） | `docs/evidence/2962/R2-detail-entry.txt` |
| R3 | 员工 token + `cart_user-1` 含 1 件乐器；顾客 token + 同一份；weapp 薄壳走 `src/pages-weapp/cart` | 同上 vitest 入口，用例 `cart-guard-*`（包装于 `scripts/verify-2962.sh r3`） | `docs/evidence/2962/R3-cart-guard.txt` |
| R4 | fix commit 的 weapp 三处源文件 + 全新 `dist-weapp` 产物（先 `rm -rf`） | `cd frontend-mobile && npm run build:weapp` 后由 `scripts/verify-2962.sh r4` 做「三产物存在 / wxml 原生标签 / 禁区类 / 页面内员工门控字面量」探针 | `docs/evidence/2962/R4-weapp-artifact.txt` |
| R5 | 既有全量 smoke 用例集（翻转后 3 个购物车用例显式 customer token） | `cd frontend-mobile && npm run smoke`（包装于 `scripts/verify-2962.sh r5`） | `docs/evidence/2962/R5-smoke-regression.txt` |
| R6 | fix commit 的前端源 + 全新构建 | `cd frontend-mobile && npm run build`（包装于 `scripts/verify-2962.sh r6`） | `docs/evidence/2962/R6-h5-build.txt` |
| R7 | fix commit 的 3 个改动源文件 + 新增用例文件 | `cd frontend-mobile && npx eslint <改动文件>`（包装于 `scripts/verify-2962.sh r7`） | `docs/evidence/2962/R7-eslint.txt` |

### Assertions

- R1：`VITEST_EXIT=0`、`HOME_STAFF_ENTRY=0`、`HOME_CUSTOMER_ENTRY=1`、`HOME_GUEST_ENTRY=1`、`WEAPP_HOME_STAFF_ENTRY=0`、`NAIVE_ENTRY_RED=1`。
- R2：`VITEST_EXIT=0`、`DETAIL_STAFF_CART=0`、`DETAIL_STAFF_ADDTOCART=0`、`DETAIL_CUSTOMER_CART=1`、`DETAIL_CUSTOMER_ADDTOCART=1`、`WEAPP_DETAIL_STAFF_CART=0`。
- R3：`VITEST_EXIT=0`、`CART_STAFF_BLOCKED=1`、`CART_STAFF_ITEMS=0`、`CART_STAFF_CHECKOUT=0`、`CART_STAFF_BATCH_DELETE=0`、`CART_STAFF_HEADER_TITLE=1`、`CART_CUSTOMER_ITEMS=1`、`CART_CUSTOMER_CHECKOUT=1`、`WEAPP_CART_STAFF_BLOCKED=1`。
- R4：`WEAPP_BUILD_EXIT=0`、`WEAPP_CART_JS=1`、`WEAPP_HOME_JS=1`、`WEAPP_DETAIL_JS=1`、`CART_STAFF_GUARD_IN_BUNDLE=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`。
- R5：`SMOKE_EXIT=0`、`FLIPPED_FIXTURES=3`、`SKIPPED_CASES=0`。
- R6：`H5_BUILD_EXIT=0`、`H5_DIST_INDEX=1`。
- R7：`ESLINT_EXIT=0`、`NO_UNDEF=0`。
- 负例（必须判红，不得恒真）：员工 token 下出现 `home-cart-entry` / `detail-cart-entry` → 对应 `*_ENTRY`/`*_CART` 期望值翻转即 FAIL；员工购物车页出现条目名或「去结算」→ 对应 token 取值翻转即 FAIL；把 `NaiveCartEntry`（修前形态）当成判定对象时可证伪 token 不为期望值 → 说明断言不可证伪，FAIL；weapp 构建失败或任一页面产物缺失 → FAIL；`dist-weapp` 出现原生 HTML 标签或新增行命中禁区类 → FAIL；购物车用例靠 skip 通过 → `SKIPPED_CASES>0` FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2962.sh r1 > docs/evidence/2962/R1-home-entry.txt` | `docs/evidence/2962/R1-home-entry.txt` | exit 0 且含 `VITEST_EXIT=0` `HOME_STAFF_ENTRY=0` `HOME_CUSTOMER_ENTRY=1` `HOME_GUEST_ENTRY=1` `WEAPP_HOME_STAFF_ENTRY=0` `NAIVE_ENTRY_RED=1` | PASS（6 项 token 全为期望值） | 员工身份仍见购物车入口、顾客/游客被误隐藏、可证伪负例未判红 → FAIL | dev |
| R2 | `bash scripts/verify-2962.sh r2 > docs/evidence/2962/R2-detail-entry.txt` | `docs/evidence/2962/R2-detail-entry.txt` | exit 0 且含 `VITEST_EXIT=0` `DETAIL_STAFF_CART=0` `DETAIL_STAFF_ADDTOCART=0` `DETAIL_CUSTOMER_CART=1` `DETAIL_CUSTOMER_ADDTOCART=1` `WEAPP_DETAIL_STAFF_CART=0` | PASS（6 项 token 全为期望值） | 员工身份仍见浮动入口或「加入购物车」、顾客被误隐藏 → FAIL | dev |
| R3 | `bash scripts/verify-2962.sh r3 > docs/evidence/2962/R3-cart-guard.txt` | `docs/evidence/2962/R3-cart-guard.txt` | exit 0 且含 `VITEST_EXIT=0` `CART_STAFF_BLOCKED=1` `CART_STAFF_ITEMS=0` `CART_STAFF_CHECKOUT=0` `CART_STAFF_BATCH_DELETE=0` `CART_STAFF_HEADER_TITLE=1` `CART_CUSTOMER_ITEMS=1` `CART_CUSTOMER_CHECKOUT=1` `WEAPP_CART_STAFF_BLOCKED=1` | PASS（9 项 token 全为期望值） | 员工阻断态仍渲染条目/「去结算」/「删除所选」、顾客购物车被误阻断、页头标题丢失 → FAIL | dev |
| R4 | `bash scripts/verify-2962.sh r4 > docs/evidence/2962/R4-weapp-artifact.txt` | `docs/evidence/2962/R4-weapp-artifact.txt` | exit 0 且含 `WEAPP_BUILD_EXIT=0` `WEAPP_CART_JS=1` `WEAPP_HOME_JS=1` `WEAPP_DETAIL_JS=1` `CART_STAFF_GUARD_IN_BUNDLE=1` `NATIVE_HTML_TAGS=0` `FORBIDDEN_CLASS_ADDED=0` | PASS（7 项 token 全为期望值） | 构建失败、页面产物缺失、门控字面量不在产物、出现原生 HTML 标签、新增禁区类 → FAIL | dev |
| R5 | `bash scripts/verify-2962.sh r5 > docs/evidence/2962/R5-smoke-regression.txt` | `docs/evidence/2962/R5-smoke-regression.txt` | exit 0 且含 `SMOKE_EXIT=0` `FLIPPED_FIXTURES=3` `SKIPPED_CASES=0` | PASS（3 项 token 全为期望值） | 既有用例退化为红、翻转夹具缺失（仍用默认员工 token）、有用例被 skip → FAIL | dev |
| R6 | `bash scripts/verify-2962.sh r6 > docs/evidence/2962/R6-h5-build.txt` | `docs/evidence/2962/R6-h5-build.txt` | exit 0 且含 `H5_BUILD_EXIT=0` `H5_DIST_INDEX=1` | PASS（2 项 token 全为期望值） | 构建失败或产物缺失 → FAIL | dev |
| R7 | `bash scripts/verify-2962.sh r7 > docs/evidence/2962/R7-eslint.txt` | `docs/evidence/2962/R7-eslint.txt` | exit 0 且含 `ESLINT_EXIT=0` `NO_UNDEF=0` | PASS（2 项 token 全为期望值） | ESLint error 或出现 `no-undef` → FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2962.sh`（`r1`–`r7`；首行 provenance、node 22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点（默认 `git log --grep="^fix(issue-2962)"`）、vitest / Taro 构建 / vite 构建经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2962/`）：
  - `docs/evidence/2962/R1-home-entry.txt`
  - `docs/evidence/2962/R2-detail-entry.txt`
  - `docs/evidence/2962/R3-cart-guard.txt`
  - `docs/evidence/2962/R4-weapp-artifact.txt`
  - `docs/evidence/2962/R5-smoke-regression.txt`
  - `docs/evidence/2962/R6-h5-build.txt`
  - `docs/evidence/2962/R7-eslint.txt`
- 红样对照：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:frontend-mobile/src/pages/Cart.jsx`，断言基线「无员工阻断分支」= `BASE_STAFF_BLOCKED_ABSENT=1`，只作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2962 --summary-file tmp/pre-ready-2962-summary.md --changed-files tmp/pre-ready-2962-changed.txt --evidence-file docs/evidence/2962/evidence.json --report docs/evidence/2962/pre-ready-2962.json`（`--affected-cmd "cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/staff-cart-2962.test.jsx"`）。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | `render` + `@testing-library` 真实渲染 H5/weapp 首页源，三个身份 seed 的 DOM 断言 |
| R2 | render | `render` + `waitFor` 渲染详情页，入口与按钮存在性断言 |
| R3 | render | `render` 渲染购物车页（H5 与 weapp 薄壳），阻断态/正常态 DOM 断言 |
| R4 | build | `npm run build:weapp` 产物 + 三份页面 JS 存在性 / wxml 原生标签 / 禁区类探针 |
| R5 | render | 既有全量 vitest 用例集（含翻转夹具后的购物车用例）回归 |
| R6 | build | `npm run build`（H5）构建冒烟 |
| R7 | static | scoped ESLint（`no-undef` 零命中）；不替代 R1–R3 的渲染证据 |

### Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 员工身份仍看到购物车入口 | 双身份账号切到员工上下文（JWT `oid`/`tid` 非空） | 首页入口无条件渲染，未接 `isStaffRole()` | 既有 smoke 默认 token 是员工，却没有「员工不应看到入口」的断言 | weapp 首页同构入口 | 页面渲染层（`pages/Home.jsx`、`pages-weapp/Home.jsx`） | 修前 `HOME_STAFF_ENTRY=1` → 修后 `0` | 入口存在性由身份驱动，且新增用例固定三个身份 seed |
| 员工身份进详情页仍能加购/看入口 | 直接进乐器详情页 | 浮动入口无条件；底部栏只看 `isCustomer`（依赖 `/users/me` 快照） | 详情页没有任何角色可见性用例 | weapp 详情页同构 | 页面渲染层（`pages/Detail.jsx`、`pages-weapp/Detail.jsx`） | 修前 `DETAIL_STAFF_ADDTOCART=1` → 修后 `0` | 身份判定统一走 `isStaffRole()`，不依赖接口快照 |
| 员工身份可直接打开购物车页并「去结算」 | 深链 / 历史记录 / 登录回跳 | 购物车页对任何身份全量渲染 | 购物车用例只测视觉，不测身份可用性 | `post_auth_redirect` 指向 `/cart` 的登录回跳 | 页面渲染层（`pages/Cart.jsx`） | 修前无 `cart-staff-blocked` → 修后 `CART_STAFF_BLOCKED=1` | 阻断视图作为唯一员工态渲染分支，且用例断言「无条目/无去结算/无批量删除」 |
| 员工身份污染同一份购物车数据 | 同一自然人两种上下文 | `cart_{user_id}` 以人为键，身份切换共享数据 | 无跨身份数据语义用例 | 游客 `cart` → 登录后合并 | 数据面（本单**不改**，仅确认不清空） | 修后切回顾客仍见原条目（`CART_CUSTOMER_ITEMS=1`） | Decision Lock D4 显式锁定不清空，防「隐藏=删除」的误修 |
| 改完 H5 小程序仍是旧行为 | 只验 H5 | weapp 是独立实现（`pages-weapp/Home.jsx`、`pages-weapp/Detail.jsx`） | 全量 smoke 只渲染部分 weapp 页 | 后续新增入口容易只改 H5 | 两处 weapp 源 + 产物探针 | `WEAPP_HOME_STAFF_ENTRY=0` + `CART_STAFF_GUARD_IN_BUNDLE=1` | 单测覆盖 weapp 源 + R4 产物探针 |
| 断言「恒真」导致回归漏检 | 用例只看「没崩」 | 无负例、无存在性对照 | 旧用例无 negative case | 所有 UI 可见性用例 | 测试层 | `NAIVE_ENTRY_RED=1`（修前形态必须判红） | 新增可证伪负例组件 |
| 既有购物车用例随语义翻转集体变红 | 默认 token 是员工 | 夹具与语义耦合 | 无「token 属于夹具」的显式约定 | 其它默认 token 的 UI 用例 | 测试夹具层 | 翻转后 `SMOKE_EXIT=0`、`FLIPPED_FIXTURES=3` | 需要身份的用例显式设 token；`SKIPPED_CASES=0` 禁止靠 skip 过关 |
| 规格缺身份条件，下一处入口重复缺陷 | 新加入口 | ui.md 只写「顾客显示加入购物车」，未写员工整体不可用 | 文档无该条目 | 首页入口 / 深链 | 文档层（`docs/spec/ui/ui.md` §2.2/§2.7/§2.8） | 三个小节均含身份条目 | Core Update 先行，实现后按条目核对 |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.2 首页无浮动购物车入口条目；§2.7 购物车页只写分组/勾选/批量删除/去结算，无身份可用范围；§2.8 只写「乐器可租且用户为顾客时显示『加入购物车』」 | §2.2 新增「浮动购物车入口（#2962）」：入口位置（右下、`home-cart-entry`）、顾客与游客可见、员工身份（`isStaffRole()` 为真）**不渲染**；§2.7 新增「身份可用范围」：员工身份只渲染阻断视图（`cart-staff-blocked`、「员工账户不支持购物车」+「去首页」），不渲染条目/勾选/「删除所选」/「去结算」，且不清空本地 `cart_{user_id}`；§2.8 补「按钮与浮动图标仅顾客身份显示」 | 三处都是用户可见契约（哪个身份能看到/操作什么）。不写进 spec，下一个新入口会重复「无条件渲染」的缺陷；本单实现与文档同批落地 |

### 被翻转的既有断言（语义变更清单）

| 位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/setup.js:47` + `frontend-mobile/scripts/page-smoke/mock-platform.js:43-54`（默认 token = `role: STAFF` + `oid`/`tid`） | 购物车渲染用例在默认（员工）token 下跑通 | 默认 token 不变；**购物车类用例必须显式设顾客 token** | 新语义：员工身份不进购物车。默认 token 全局不变可避免其它用例语义漂移 |
| `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`（`beforeEach`） | 依赖默认员工 token 渲染购物车 | `beforeEach` 设 `customerToken()`；勾选/禁用断言**逐字不变** | 同上；#2616 的验收面（勾选对比度/禁用）与身份无关 |
| `frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx`（`beforeEach`） | 依赖默认员工 token | 同上；页头胶囊/标题断言不变 | 同上 |
| `frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`（`beforeEach`） | 依赖默认员工 token | 同上；居中/字号断言不变 | 同上 |
| `frontend-mobile/scripts/page-smoke/routes.js` 的「H5 /cart」「weapp cart」路由冒烟（仍是默认员工 token） | 渲染的是完整购物车页 | 该行渲染**阻断视图**（页头标题仍为「购物车」，标记断言保持不变） | 不改冒烟框架本身的身份注入能力（避免在同一 Issue 内改验收工具）；真实购物车渲染由 R3 与 3 个显式顾客 token 用例覆盖 |

### Input Truth & Tool Preflight

- **Source of truth**：
  - 身份判定 = `frontend-mobile/src/utils/role.js` 的 `isStaffRole()`（唯一口径，`docs/spec/ui/ui.md:3234` 已登记）；
  - 购物车入口三处实现 = `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`；页面唯一实现 = `frontend-mobile/src/pages/Cart.jsx`（weapp `pages-weapp/cart/index.tsx` 只是薄壳）；
  - 样式禁区清单 = `AGENTS.md` §weapp 样式禁区（新增 class 一律禁止，新增节点只用内联 style）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rn "isStaffRole" frontend-mobile/src/pages frontend-mobile/src/pages-weapp` → 修前为 0 命中（本单是首次在 Home/Detail/Cart 使用）；
  - `grep -rn "home-cart-entry\|detail-cart-entry\|cart-staff-blocked" frontend-mobile/src` → 修前 0；
  - `grep -rn "getCartKey()" frontend-mobile/src --include=*.jsx` → 确认只有 Home×2 / Detail×2 / Cart / Checkout / Success 消费，本单只改前五处；
  - `git diff --stat <fix>` 只应出现实现 5 文件 + 1 新用例 + 3 翻转用例 + 1 夹具导出 + 1 证据脚本 + `ui.md`。
- **损坏输入拒绝规则**：
  - `dist-weapp` 不存在或构建失败 → R4 判红（不得复用旧产物；r4 先 `rm -rf dist-weapp`）；
  - 三份页面产物 JS 任一缺失 → R4 判红；
  - wxml 原生 HTML 标签探针非空 → R4 判红（weapp 不渲染即流程/观感缺陷）；
  - 新增行命中禁区类 → R4 判红（weapp 静默失效）；
  - 用例被 `skip` / `only` 或删除以迁就实现 → R5 判红（`SKIPPED_CASES>0`）；
  - R1–R3 若无 `render` 实际渲染（改为源码 grep）→ 自检判红（不得静态替代）。
- **工具盲区（必须由 Work Summary 记录）**：
  - jsdom 只能断言 DOM 存在性，**不能**证明真机像素/观感；真机确认属部署侧（D5）；
  - `npm run build:weapp` / `npm run build` / `npm run smoke` 必须 node 22（仓库默认 `node -v` 为 v16，Taro v4 在 v24 报 `module is not defined in ES module scope`）；脚本内探测 `$HOME/.nvm/versions/node/v22.*`；
  - 本仓 weapp 产物是模板化渲染：文案与内联样式落页面 JS（中文 `\uXXXX` 转义），因此 R4 的「门控字面量」断言取**页面 JS**，并在 wxml 上只做原生标签探针；
  - weapp 首页/详情页此前无 jsdom 渲染用例，B0 基线自检必须先行；基线失败按 `plan_gap` 升级，不得自行降级为静态断言。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 身份判定口径 | 统一 `utils/role.js` 的 `isStaffRole()`（JWT `oid`/`tid`/`role`），**不**读 `/users/me` 的 role 快照（缓存可能滞后，正是本单「员工仍可见」的放大因素）。本计划锁定 |
| D2 | 入口隐藏方式 | **不渲染**（`{!isStaff && …}`），不用 `opacity:0` / `display:none`；断言以 DOM 存在性为准。本计划锁定 |
| D3 | 购物车页员工态 | 同页阻断视图（保留页头「购物车」+ 返回 + 提示 + 「去首页」），不自动跳转、不起草跳转循环。本计划锁定 |
| D4 | 员工身份下购物车数据 | **不清空** `cart_{user_id}`：数据属同一自然人，切回顾客上下文原样还在（`CART_CUSTOMER_ITEMS=1` 断言守住）。本计划锁定 |
| D5 | 真机（iOS/Android）截图确认 | 属部署侧：收口时创建 `[Ops-Followup of #2962]`（`waitForConfirm`，无 `status:*`），**不作为合同行**。Architect / ops |
| D6 | 确认页（`/checkout`）与支付页直链、以及服务端「员工身份不得下单」强校验 | **本单不做**（见 Out of Scope）。残留面 = 直链 URL 与服务端校验，属产品决策（是否允许员工身份租乐器），需 Owner 决定后另立 Issue。本计划锁定 |
| D7 | 文档范围 | 只改 `docs/spec/ui/ui.md` §2.2 / §2.7 / §2.8；不改 `docs/spec/api/api.md`（购物车为纯前端本地存储），不改 `docs/cases/h5-weapp-differences.md`（两端规则一致，无新差异）。本计划锁定 |
| D8 | 既有冒烟框架 | 不改 `routes.js` / `smoke.test.jsx` 的身份注入能力；只新增 `customerToken()` 导出并让购物车用例显式选用（避免在同一 Issue 内改验收工具）。本计划锁定 |
| D9 | 证据生成 | R1–R7 全部由 `scripts/verify-2962.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据。本计划锁定 |

### Out of Scope

- `/checkout` 与 `/payment` 的直链拦截、以及服务端对员工身份下单的强校验（D6）：需 Owner 先决定「员工身份是否允许租乐器」，本单只关闭前端入口与购物车页；若需要，另立 Issue（本单 accept 后由 Architect 创建，含服务端 4xx 与既有调用面盘点）。
- 购物车条目的其它视觉/交互（勾选、批量删除、阶梯计价、已租出标签）：既有 #2616 / #2735 / #2042 契约不动。
- 员工身份在其它顾客域入口（会员中心、发票、实名、信用评测）的可见性收敛：不在本单，发现差异先报告再评估。
- 真机像素级确认（D5，部署侧 Follow-up）。
- 后端 / API / 数据库变更（本单无）。

### Dependencies

- 无

### Workload

- Size: L
- Basis: 5 个实现文件（Home×2、Detail×2、Cart）+ 1 个新渲染用例 + 3 个既有用例夹具翻转 + 1 个夹具导出 + 1 个证据脚本 + 1 份规格文档；7 条证据行（含 weapp 构建、H5 构建、全量 smoke、ESLint）；无接口/迁移/跨仓依赖，但 weapp 首页/详情页首次纳入 jsdom 用例，存在渲染基线不确定性
- Confidence: medium

### Files（变更文件清单）

- `frontend-mobile/src/pages/Home.jsx`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/src/pages/Detail.jsx`
- `frontend-mobile/src/pages-weapp/Detail.jsx`
- `frontend-mobile/src/pages/Cart.jsx`
- `frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx`
- `frontend-mobile/scripts/page-smoke/mock-platform.js`
- `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`
- `frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx`
- `frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`
- `scripts/verify-2962.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2962/plan.md`
- `docs/evidence/2962/R1-home-entry.txt`
- `docs/evidence/2962/R2-detail-entry.txt`
- `docs/evidence/2962/R3-cart-guard.txt`
- `docs/evidence/2962/R4-weapp-artifact.txt`
- `docs/evidence/2962/R5-smoke-regression.txt`
- `docs/evidence/2962/R6-h5-build.txt`
- `docs/evidence/2962/R7-eslint.txt`
- `docs/evidence/2962/evidence.json`
- `docs/evidence/2962/pre-ready-2962.json`

Model: DeepSeek V4.1 Flash 1017

