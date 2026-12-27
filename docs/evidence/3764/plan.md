## Accepted Plan (Rev 2)

Issue: #3764 — [Follow-up of #3601] [Enhancement][H5] 员工个人中心金刚区 4 项按 3 列换行，应与小程序一致单行均布
Checks-Index: v1
Tags: enhancement, status:todo, ui, frontend, code:js, scope:mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo" --files "frontend-mobile/src/pages/Profile.jsx,frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx,scripts/verify-3764.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`：Issue 标签/流程标签不是 checks 模块名，登记于 Decision Lock D6，不静默忽略。
> * `WARN:CHECK_CAP dropped=external-api-check.md,frontend-diag.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：未选模块不打开，按内联最小步骤执行（`frontend-ui-interaction-check` / `render-smoke-check`：R1/R2 以 vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `@testing-library/react` 覆盖 H5 角色布局、点击导航与角标，R3 做 fresh H5/weapp 构建 + wxml 探针；`frontend-diag` / `diag-feasibility`：本单不是 JS 运行时错误/白屏/Console 诊断，是确定性布局类名缺陷；`i18n-scan`：不改文案/locale；`presentation-contract`：仅页面内联 flex 布局，不涉及 section/locale/export/字段卡体系；`api-path-check` / `contract-check` / `external-api-check`：本单不改任何 API 端点/请求/响应结构/后端文件；`reachability`：页面入口为既有 `/profile` 路由，无新增路由；`core-doc-check` 已按 baseline 核对，见 D7）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `vitest` / `node` / `npm` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：无（`docs/spec/ui/ui.md` §2.5a 只定义金刚区入口/角色清单，未定义列数；本单不改核心文档）。


## Rev 2 修订说明（Plan Gap 解决，2026-12-27）

来源：comment #2 `root_cause: plan_gap`（R3 全量 `npm run smoke` 基线失败与本单无关）。采纳方案 A：

1. **R3 口径收敛**：全量 `npm run smoke` → 3 文件定向 page-smoke 回归（`profile-nav-layout-3764.test.jsx` + `profile-repair-group-3679.test.jsx` + `cart-profile-scroll-3373.test.jsx`），保留 Node 22 ESLint + fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针；token `R3_SMOKE_EXIT`/`R3_SMOKE_TESTS_PASSED` → `R3_TARGETED_SMOKE_EXIT`/`R3_TARGETED_SMOKE_PASSED`。
2. **基线既有失败登记**：`checkout-post-order-3172.test.jsx R4-1` 在 `origin/develop` @ `cf20d03f2` 既有失败（与 #3764 无关），另立 Issue **#3772** 跟踪，写入 Decision Lock D8 + Out of Scope；本单不修、不纳入 R3。
3. **#3373 选择器冲突规避**：`cart-profile-scroll-3373.test.jsx` 以 `.justify-around` 唯一 class 定位 BottomNav（F7），故 D1 明确 H5 金刚区容器 className 不含 `justify-around`，单行均布由内联 `justifyContent:'space-around'` 承担；R1 增加 `R1_NO_JUSTIFY_AROUND_CLASS=1` 与负例守卫，R3 定向回归包含 #3373 测试作为回归护栏。
4. **baseline 更新**：现状核对 baseline 更新为 `origin/develop` @ `cf20d03f2`（#3764 `/work` 发现的当前基线）。

## 0. 现状核对（只读，baseline `origin/develop` @ `cf20d03f2`）

| # | 事实（可复现） | 位置（baseline） | 影响 |
|---|---|---|---|
| F1 | H5 Profile 金刚区容器使用 CSS Grid 且列数按角色条件写死：`grid ${isPureTech \|\| (isStaff && transitMember) \|\| !isStaff ? 'grid-cols-4' : 'grid-cols-3'}`；普通员工（`isStaff`、非纯维修师、非中转成员）落到 `grid-cols-3`，但实际渲染 4 项（订单管理/乐器管理/接收/发货）→ `3 + 1` 两行 | `frontend-mobile/src/pages/Profile.jsx:365-474` | Owner #3601 验收反馈的直接缺陷；与 weapp 单行不一致 |
| F2 | 其他角色的项数也会超过写死列数：员工兼师傅 5 项（4 员工项 + 待报价）、中转员工 5 项（4 员工项 + 中转工作台）、员工兼师傅 + 中转 6 项（且此时容器为 `grid-cols-4`）；纯维修师 4 项用 `grid-cols-4`；顾客 4 项用 `grid-cols-4` | `frontend-mobile/src/pages/Profile.jsx:365-474`；角色判定 `:246-249` | 单纯把 `grid-cols-3` 改 `grid-cols-4` 会把员工 4 项修好但 5/6 项仍换行，必须按当前项数均布 |
| F3 | weapp 金刚区容器是单行 flex：`display: 'flex', justifyContent: 'space-around'`；每个入口是 `flexDirection: 'column'` 的 `View`，不按角色写死列数，4/5/6 项均在同一行 | `frontend-mobile/src/pages-weapp/Profile.jsx:466-590` | 目标口径：H5 与 weapp 一致单行均布，不改变 weapp |
| F4 | H5 与 weapp 的入口文案、onClick 目标、角标 `Badge`（待报价 / 待支付 / 服务中）分别由各自页面渲染；本单只改 H5 容器/入口项的布局类与内联 style，不改任何 onClick/Badge/角色分支 | `frontend-mobile/src/pages/Profile.jsx:365-474`；`frontend-mobile/src/pages-weapp/Profile.jsx:466-590` | 点击区域、角标、角色可见性必须保持不变（R2 回归） |
| F5 | H5 Profile 为独立文件（`pages/Profile.jsx`），weapp 使用独立文件 `pages-weapp/Profile.jsx`，互不复用；`pages/profile/index.tsx` 薄壳直接导出 H5 文件 | `frontend-mobile/src/App-H5.jsx:73`；`frontend-mobile/src/pages/profile/index.tsx`；`frontend-mobile/src/pages-weapp/profile/index.tsx` | 改动面限定为 H5 单文件，不会污染 weapp |
| F6 | 测试基线：`vitest` jsdom + `@testing-library/react`；既有 `profile-repair-group-3679.test.jsx` 以 fetch 桩渲染 H5/weapp Profile 并断言入口点击；jsdom 无布局像素，但可断言 DOM 结构与内联样式契约 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx`；`frontend-mobile/scripts/page-smoke/setup.js` | 新增 render 测试断言「单行 flex + 等分 + 可收缩」结构契约与交互；像素观感由 acceptance 人工确认（D3） |
| F7 | `cart-profile-scroll-3373.test.jsx` 以 `.justify-around` 唯一 class 定位 BottomNav（`bottomNavOf = root.querySelector('.justify-around')`）；若金刚区容器 className 也含 `justify-around`，该测试会误命中金刚区容器并失败（#3764 首版实测） | `frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx:114-115,264` | 容器 className 不得含 `justify-around`；单行均布仅用内联 `justifyContent: 'space-around'` 实现（D1） |
| F8 | 基线既有失败（与本单无关）：`checkout-post-order-3172.test.jsx` R4-1 `weapp requires_assessment=false → 直接进支付页` 失败；本单未修改该测试、`pages-weapp/Checkout.jsx`、`AddressSelector`（`git diff` 为空）；已另立 #3772 跟踪 | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:88-96`；`frontend-mobile/src/pages-weapp/Checkout.jsx:275-277`；Issue #3772 | R3 不全量跑 `npm run smoke`；改为 3 文件定向 page-smoke 回归，避开 #3772（D8） |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| H5 员工个人中心金刚区 4 项不再按 3 列换行，与小程序一致单行均布 | 将 H5 金刚区容器由 `grid`/`grid-cols-3\|4` 改为单行 flex：`display:flex; flexWrap:nowrap; justifyContent:space-around; alignItems:stretch; gap:8px`；每个入口项 `flex:'1 1 0%'; minWidth:0`，按当前项数自动等分（4 项一行 4 等分） |
| 4 项/5 项（以及 6 项）入口均不异常换行，窄屏不溢出 | 移除按角色写死的 `grid-cols-*` 分支；入口项 `flex:'1 1 0%'` + `minWidth:0` + 标签允许中文换行（不设 `whiteSpace:nowrap`），窄屏下等比收缩不横向溢出；R1 覆盖 4/5/6 项与收缩契约断言 |
| 不影响顾客/纯维修师等其他角色金刚区布局 | 顾客 4 项、纯维修师 4 项、员工兼师傅 5 项、中转员工 5 项、员工兼师傅+中转 6 项全部使用同一单行均布容器；保持入口文案/顺序/角色条件不变；R1 逐角色断言项集合与数量，R2 断言点击与角标不变 |
| 保持点击区域与角标显示 | 不修改任何入口的 `onClick`、`Badge`、文字；仅追加容器与入口项的布局 `className`/`style`；R2 真实点击 订单管理/待报付/待支付 并断言角标数字与跳转路由 |
| 验收建议：H5 员工、纯维修师、顾客三角色金刚区截图对照 | 代码侧结构/渲染由 R1/R2 的 jsdom 真实 `render(` 证据承担；真实浏览器/真机像素观感（含窄屏）归 acceptance 人工核对（Decision Lock D3，非代码未完成项） |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/pages/Profile.jsx`：金刚区单行等分布局（唯一产品文件）

1. **容器（原 `:365` 附近）**：
   - 替换 `className` 中 `grid ${isPureTech || (isStaff && transitMember) || !isStaff ? 'grid-cols-4' : 'grid-cols-3'} gap-2 text-center` 为 `flex items-stretch gap-2 text-center`（保留 `mx-4 bg-white rounded-2xl shadow-sm mt-3 p-4`）。**className 不得含 `justify-around`**——`cart-profile-scroll-3373.test.jsx` 以 `.justify-around` 唯一 class 定位 BottomNav（F7 / D1），写进 className 会误命中本容器。
   - 增加 `data-testid="profile-nav-grid"` 与内联 `style={{ display: 'flex', flexWrap: 'nowrap', alignItems: 'stretch', justifyContent: 'space-around' }}`，保证 H5 实际渲染为单行 flex（`justifyContent: 'space-around'` 由内联样式承担，不依赖 Tailwind class），且测试可稳定定位。
2. **入口项（`isPureTech` 4 项、员工分支 4 基项 + 可选 `待报价`/`中转工作台`、顾客 4 项，共 14 个直接子 `View`）**：
   - 每个直接子项 `View` 的 `className` 追加 `flex-1 min-w-0`（保留原 `flex flex-col items-center justify-center py-1 rounded-xl`）。
   - 每个直接子项 `View` 增加内联 `style={{ flex: '1 1 0%', minWidth: 0 }}`（列表项数 4/5/6 自动等分，窄屏按 `minWidth:0` 收缩而不横向溢出；中文标签保持默认可换行）。
   - 不改任何 `onClick`、导航 URL、`Badge`/`pendingQuoteCount`/`orderCounts` 渲染条件、角色判定（`isStaff`/`isPureTech`/`isTech`/`transitMember`）与入口顺序。
3. **不引入**：新的共享组件/工具函数、新依赖、Tailwind 配置改动、原生 HTML 标签、weapp 文件改动。

### 1.2 测试 `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`（新增）

- vitest jsdom + `@testing-library/react`（真实 `render(` + `fireEvent` + `screen` + `waitFor`），`MemoryRouter` 挂 `/profile` 与路由回声组件；fetch 桩复用的模式见 `profile-repair-group-3679.test.jsx`（`/site-members/me`、`/repair-services?scope=mine&status=pending_quote`、`/notifications/unread-count`、`/user/orders/counts`、`/user/invitations/pending`、`/users/me`、`/user/pending-orders`）。
- 纯函数守卫 `isSingleRowGrid(el, expectedCount)`：断言 `el.style.display === 'flex'`、`el.style.flexWrap === 'nowrap'`、`el.style.justifyContent === 'space-around'`、`el.children.length === expectedCount`、每个直接子项满足 `flex: '1 1 0%'`（兼容浏览器序列化为 `flexBasis === '0%'`）且 `minWidth === '0'`、容器 `className` 不含 `grid-cols-3`/`grid` 且不含 `justify-around`；同时提供负例合成节点（`className="grid grid-cols-3"`、`className` 含 `justify-around`、或缺 `minWidth:0` 的项）断言守卫返回 false，防止恒真断言。
- `describe('#3764 LAYOUT H5')`：
  - 普通员工（token `role:STAFF`，roles `['site_member']`，sites 普通）：4 项、单行契约通过、不含 `grid-cols-3`；输出 `R1_STAFF_4_ITEMS_SINGLE_ROW=1`。
  - 员工兼师傅（roles `['site_member','repair_technician']`，pending quote total=2）：5 项、单行契约通过；输出 `R1_STAFF_TECH_5_ITEMS_SINGLE_ROW=1`。
  - 中转员工（sites 含 `site_type:'transit'`）：5 项、单行契约通过；输出 `R1_STAFF_TRANSIT_5_ITEMS_SINGLE_ROW=1`。
  - 员工兼师傅 + 中转：6 项、单行契约通过；输出 `R1_STAFF_TECH_TRANSIT_6_ITEMS_SINGLE_ROW=1`。
  - 纯维修师（roles `['repair_technician']`，无 site 角色）：4 项文案/顺序保持、单行契约通过；输出 `R1_PURE_TECH_4_ITEMS_PRESERVED=1`。
  - 顾客（`customerToken()`，`isStaffRole` 为 false）：4 项文案/顺序保持、单行契约通过；输出 `R1_CUSTOMER_4_ITEMS_PRESERVED=1`。
  - 负例守卫：合成 `grid-cols-3` 节点、含 `justify-around` class 节点与缺 `minWidth:0` 节点均被 `isSingleRowGrid` 拒绝；输出 `R1_NEGATIVE_GRID3_GUARD_REJECTS=1`。
  - 汇总：`R1_NO_GRID3_CONTAINER=1`（六个角色渲染的容器均无 `grid-cols-3`/grid 换行类）、`R1_NO_JUSTIFY_AROUND_CLASS=1`（六个角色渲染的容器 className 均不含 `justify-around`，不破坏 #3373 的 BottomNav 定位）、`R1_NARROW_SHRINK_CONTRACT=1`（所有直接子项均具 `flex:'1 1 0%'` + `minWidth:0` 收缩契约）、`R1_VITEST_EXIT=0`（由 runner 输出退出码）。
- `describe('#3764 INTERACTION')`：
  - 员工点击「订单管理」→ 路由回声到达 `/staff/orders`；点击「乐器管理」→ `/staff/instruments`；输出 `R2_CLICK_NAV_PRESERVED=1`。
  - 员工兼师傅 `pendingQuoteCount=2`：待报价项角标文本为 `2`，点击待报价 → `/my-repairs?tab=service&group=pending_quote`；输出 `R2_STAFF_BADGE_PRESERVED=1`。
  - 顾客 `orderCounts={reserved:3,in_lease:1}`：待支付角标 `3`、服务中角标 `1`，点击待支付 → `/my-leases?status=reserved`；输出 `R2_CUSTOMER_BADGE_PRESERVED=1`。
  - 渲染 `WeappProfile` 员工态：通过「订单管理」文本向上定位入口项父容器，断言 `display:'flex'`、`justifyContent:'space-around'`、直接子项 4 个且无 `data-testid="profile-nav-grid"`（weapp 页面未改）；输出 `R2_WEAPP_SINGLE_ROW_UNCHANGED=1`。
  - 汇总：`R2_VITEST_EXIT=0`（由 runner 输出退出码）。

### 1.3 证据 runner `scripts/verify-3764.sh`（新增）

- 结构沿用 `scripts/verify-3762.sh`：`source scripts/verify-lib.sh`；`verify_lib_provenance 3764` 首行、`verify_lib_finish 3764` 末行；支持 `r1|r2|r3|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测 + `frontend-mobile/node_modules` 复用（缺失时按既有方式链接主树依赖）。
- `r1` → `docs/evidence/3764/R1-profile-nav-layout.txt`：vitest 过滤 `profile-nav-layout-3764.test.jsx -t "#3764 LAYOUT H5"`，采集 R1 tokens 与 `R1_VITEST_EXIT`。
- `r2` → `docs/evidence/3764/R2-profile-nav-interaction.txt`：vitest 过滤 `profile-nav-layout-3764.test.jsx -t "#3764 INTERACTION"`，采集 R2 tokens 与 `R2_VITEST_EXIT`。
- `r3` → `docs/evidence/3764/R3-regression-build.txt`：Node 22 ESLint `src/pages/Profile.jsx`（统计 `no-undef`）+ **定向 page-smoke 回归**（3 文件：`scripts/page-smoke/profile-nav-layout-3764.test.jsx`、`scripts/page-smoke/profile-repair-group-3679.test.jsx`、`scripts/page-smoke/cart-profile-scroll-3373.test.jsx`；命令 `./node_modules/.bin/vitest run --config vitest.config.js <3 files>`，输出含 `passed` 且 exit 0；**不跑全量 `npm run smoke`**，基线既有失败 `checkout-post-order-3172.test.jsx R4-1` 由 #3772 跟踪，见 D8）+ 清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5` 与 `npm run build:weapp` + wxml 原生 HTML 交互/媒体标签 grep 探针计数 0。
- 产物只写 `docs/evidence/3764/R*.txt`，不把全量 gate 当合同行。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 金刚区单行均布布局：员工 4 项不再 3 列换行、5/6 项自适应、纯维修师/顾客保持、窄屏收缩契约、负例守卫可证伪 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`、`scripts/verify-3764.sh` | `bash scripts/verify-3764.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `@testing-library/react`） | staff 4 项 / staff+tech 5 项 / staff+transit 5 项 / staff+tech+transit 6 项 / pure tech 4 项 / customer 4 项；窄屏收缩契约；合成 `grid-cols-3` / `justify-around` class / 缺 `minWidth:0` 负例 | 移动端 H5 | 六个角色容器均为 `display:flex; flexWrap:nowrap; justifyContent:space-around`，直接子项数=角色项数且每项 `flex:'1 1 0%'`+`minWidth:0`；无 `grid-cols-3`/grid 换行类且 className 不含 `justify-around`；纯维修师/顾客文案与顺序保持；负例守卫拒绝 `grid-cols-3` / `justify-around` class | `bash scripts/verify-3764.sh r1` → `docs/evidence/3764/R1-profile-nav-layout.txt` |
| R2 点击导航与角标保持 + weapp 金刚区单行 flex 未变 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx` | `bash scripts/verify-3764.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`） | 员工点击订单管理/乐器管理；员工兼师傅 pendingQuoteCount=2 角标与待报价跳转；顾客 reserved=3/in_lease=1 角标与待支付跳转；渲染 weapp Profile 员工态 | 移动端 H5 + weapp（仅验证 weapp 未变） | H5 点击跳到既有路由（`/staff/orders`、`/staff/instruments`、`/my-repairs?tab=service&group=pending_quote`、`/my-leases?status=reserved`）；角标数字 `2`/`3`/`1` 可见；weapp 容器仍 `display:flex; justifyContent:space-around` 且 4 项单行、无 H5 testid | `bash scripts/verify-3764.sh r2` → `docs/evidence/3764/R2-profile-nav-interaction.txt` |
| R3 ESLint + 3 文件定向 page-smoke 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`、`scripts/verify-3764.sh` | `bash scripts/verify-3764.sh r3`（Node 22 ESLint + 3 文件定向 `vitest run --config vitest.config.js` + 清空 dist 后 `npm run build:h5` / `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；依赖可用；定向回归含 `profile-nav-layout-3764` / `profile-repair-group-3679` / `cart-profile-scroll-3373` | 移动端 H5 构建 + weapp 构建/探针 + 定向 page-smoke 回归 | `R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、`R3_TARGETED_SMOKE_EXIT=0`、`R3_TARGETED_SMOKE_PASSED=1`、`R3_H5_BUILD_EXIT=0`、`R3_WEAPP_BUILD_EXIT=0`、`R3_WEAPP_RAW_HTML=0` | `bash scripts/verify-3764.sh r3` → `docs/evidence/3764/R3-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `@testing-library/react`：六种角色/项数布局结构、收缩契约与负例守卫 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`：H5 点击导航、角标与 weapp 单行未变 |
| R3 | static | ESLint / 3 文件定向 page-smoke 退出码 / fresh H5+weapp 构建 / wxml 原生 HTML 静态探针；无 UI 新行为声称，UI 行为由 R1/R2 真实 render 承担（UI static exemption，Decision Lock D5；全量 smoke 不适用，见 D8） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter /profile` + 六组角色 fixture：staff（roles `['site_member']`，sites normal）/ staff+tech（roles `['site_member','repair_technician']`，pending quote total=2）/ staff+transit（site_type transit）/ staff+tech+transit / pure tech（roles `['repair_technician']`）/ customer（`customerToken()`）；fetch 桩返回 `/site-members/me`、`/repair-services`、`/notifications/unread-count`、`/user/orders/counts`、`/user/invitations/pending`、`/users/me`、`/user/pending-orders`；合成 `grid-cols-3`、含 `justify-around` class 与缺 `minWidth:0` 节点作负例 | `bash scripts/verify-3764.sh r1`（vitest `profile-nav-layout-3764.test.jsx -t "#3764 LAYOUT H5"`） | `docs/evidence/3764/R1-profile-nav-layout.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_STAFF_4_ITEMS_SINGLE_ROW=1`、`R1_STAFF_TECH_5_ITEMS_SINGLE_ROW=1`、`R1_STAFF_TRANSIT_5_ITEMS_SINGLE_ROW=1`、`R1_STAFF_TECH_TRANSIT_6_ITEMS_SINGLE_ROW=1`、`R1_PURE_TECH_4_ITEMS_PRESERVED=1`、`R1_CUSTOMER_4_ITEMS_PRESERVED=1`、`R1_NO_GRID3_CONTAINER=1`、`R1_NO_JUSTIFY_AROUND_CLASS=1`、`R1_NARROW_SHRINK_CONTRACT=1`、`R1_NEGATIVE_GRID3_GUARD_REJECTS=1`、`R1_VITEST_EXIT=0` | 任一角色容器仍是 grid 或含 `grid-cols-3`；容器 className 含 `justify-around`；直接子项数不等于角色项数；子项缺 `flex:'1 1 0%'` 或 `minWidth:0`；纯维修师/顾客项缺失或顺序变化；合成 `grid-cols-3`/`justify-around` class 未被守卫拒绝；任一测试失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | jsdom + `MemoryRouter /profile` + fetch 桩：员工/员工兼师傅（pending quote total=2）/顾客（`/user/orders/counts` 返回 `{reserved:3,in_lease:1}`）；路由回声 `/staff/orders`、`/staff/instruments`、`/my-repairs`、`/my-leases`；weapp 渲染 `WeappProfile`（staff fixture，`Taro.navigateTo` spy） | `bash scripts/verify-3764.sh r2`（vitest `profile-nav-layout-3764.test.jsx -t "#3764 INTERACTION"`） | `docs/evidence/3764/R2-profile-nav-interaction.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_CLICK_NAV_PRESERVED=1`、`R2_STAFF_BADGE_PRESERVED=1`、`R2_CUSTOMER_BADGE_PRESERVED=1`、`R2_WEAPP_SINGLE_ROW_UNCHANGED=1`、`R2_VITEST_EXIT=0` | 点击入口不导航或路由错误；待报价/待支付/服务中角标缺失或数字错误；weapp 容器不再是 `flex` + `space-around` 或项数错；weapp 出现 H5 `profile-nav-grid` testid；任一测试失败 → `R2_VITEST_EXIT` 非 0 |
| R3 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；变更 1 个产品文件 `src/pages/Profile.jsx`；3 文件定向 page-smoke（`profile-nav-layout-3764.test.jsx` + `profile-repair-group-3679.test.jsx` + `cart-profile-scroll-3373.test.jsx`）；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建；weapp wxml 探针；全量 `npm run smoke` 因基线既有失败（#3772）不纳入本行（D8） | `bash scripts/verify-3764.sh r3` | `docs/evidence/3764/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、`R3_TARGETED_SMOKE_EXIT=0`、`R3_TARGETED_SMOKE_PASSED=1`、`R3_H5_BUILD_EXIT=0`、`R3_WEAPP_BUILD_EXIT=0`、`R3_WEAPP_RAW_HTML=0` | ESLint 非 0 或 `no-undef` 大于 0；3 文件定向 page-smoke 任一测试失败、输出无 `passed` 或含 `failed`；H5/weapp 构建失败或复用旧 dist；wxml 命中原生 HTML 交互/媒体标签 `<div|span|img|button|input|textarea|p|select|a>`（`base.wxml` 除外）→ 对应 token 非期望值或 exit 非 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3764`，`dirty` 必须为 false）；必须在 fix commit 之后的干净工作树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3764` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **derived values**：`R1_*_SINGLE_ROW` 由六组角色真实渲染通过计数得出；`R1_NEGATIVE_GRID3_GUARD_REJECTS` 由合成负例（`grid-cols-3` / `justify-around` class / 缺 `minWidth:0`）被守卫拒绝得出；`R3_TARGETED_SMOKE_PASSED` 由 3 文件定向 vitest exit 0 且输出含 `passed` 且不含 `failed` 判定；`R3_WEAPP_RAW_HTML` 由 wxml 探针命中文件数得出。
- **自检结论断言**：runner 输出任何 `FAIL` / `ERROR` / `MISMATCH` / `ANOMALY` 自检行（如 `CHECK:*=MISMATCH`）时，该 G0 行必须失败，不能只看末行结果。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不动后端；全量 Go gate 由批次 gate 承担）。
- **禁止替代证据**：R1/R2 必须真实 `render(` + `fireEvent` + `screen`，不得用源码 grep/构建通过替代；R3 只作静态构建/回归行，不替代 R1/R2 渲染证据。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3764/R1-profile-nav-layout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3764/R2-profile-nav-interaction.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3764/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3764/pre-ready-3764.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3764.sh r1` | `docs/evidence/3764/R1-profile-nav-layout.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_STAFF_4_ITEMS_SINGLE_ROW=1` `R1_STAFF_TECH_5_ITEMS_SINGLE_ROW=1` `R1_STAFF_TRANSIT_5_ITEMS_SINGLE_ROW=1` `R1_STAFF_TECH_TRANSIT_6_ITEMS_SINGLE_ROW=1` `R1_PURE_TECH_4_ITEMS_PRESERVED=1` `R1_CUSTOMER_4_ITEMS_PRESERVED=1` `R1_NO_GRID3_CONTAINER=1` `R1_NO_JUSTIFY_AROUND_CLASS=1` `R1_NARROW_SHRINK_CONTRACT=1` `R1_NEGATIVE_GRID3_GUARD_REJECTS=1` `R1_VITEST_EXIT=0` | 11 个 token 取断言列值 | 任一角色仍为 grid/`grid-cols-3`、容器 className 含 `justify-around`、子项数错、子项缺 `flex:'1 1 0%'` 或 `minWidth:0`、纯维修师/顾客项缺失或顺序变、负例守卫未拒绝；任一测试失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3764.sh r2` | `docs/evidence/3764/R2-profile-nav-interaction.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_CLICK_NAV_PRESERVED=1` `R2_STAFF_BADGE_PRESERVED=1` `R2_CUSTOMER_BADGE_PRESERVED=1` `R2_WEAPP_SINGLE_ROW_UNCHANGED=1` `R2_VITEST_EXIT=0` | 5 个 token 取断言列值 | 点击不导航/路由错误、角标数字错误或缺失、weapp 容器非 flex space-around/项数错/出现 H5 testid；任一测试失败 → `R2_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3764.sh r3` | `docs/evidence/3764/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_TARGETED_SMOKE_EXIT=0` `R3_TARGETED_SMOKE_PASSED=1` `R3_H5_BUILD_EXIT=0` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | 7 个 token 取断言列值 | ESLint 非 0/`no-undef` 大于 0；3 文件定向 page-smoke 失败、输出无 `passed` 或含 `failed`；H5/weapp 构建失败或复用旧 dist；wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非期望值或 exit 非 0 | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3764 正文（Owner 验收 #3601 反馈）+ 验收建议 | 已读：H5 员工金刚区 4 项按 3 列换行；期望与 weapp 一致单行均布（或按数量自适应列数）；不影响其他角色；保持点击区域与角标 |
| H5 现状真值 | `frontend-mobile/src/pages/Profile.jsx:246-249,365-474`（只读） | 已确认缺陷根因：容器 `grid-cols-3` 用于普通员工且渲染 4 项；5/6 项在 `grid-cols-4` 下同样换行 |
| weapp 现状真值 | `frontend-mobile/src/pages-weapp/Profile.jsx:466-590`（只读） | 已确认 weapp 容器为 `display:flex; justifyContent:space-around` 单行，4/5/6 项不写死列数 |
| 角色与入口清单 | `frontend-mobile/src/pages/Profile.jsx:366-474`；`docs/spec/ui/ui.md` §2.5a 金刚区 | 员工 4 基项（订单管理/乐器管理/接收/发货）、员工兼师傅 +待报价（5）、中转员工 +中转工作台（5）、员工兼师傅+中转（6）、纯维修师 4 项、顾客 4 项；文案/顺序/URL 必须保持 |
| 测试基线 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx`；`frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx`；`setup.js` | vitest jsdom + `@testing-library/react` 可用；`taro-shim.js` 渲染 View/Text；既有 Profile render 测试可复用 fetch 桩模式；`cart-profile-scroll-3373.test.jsx:114-115` 以 `.justify-around` 唯一 class 定位 BottomNav（F7） |
| Tool Preflight / 盲区 | vitest jsdom 真实 `render(`；`MemoryRouter`；fetch 桩；`vi.spyOn(Taro,'navigateTo')`；Node 22 ESLint；fresh build + wxml 探针 | 盲区：jsdom 不算真实像素布局（flex 收缩/换行视觉需真机/浏览器验收，D3）；R1 断言 DOM 结构与内联样式契约（display/flexWrap/justifyContent/flex/minWidth）以确定性覆盖单行均布前提；weapp 原生 HTML 由 fresh build:weapp + wxml 探针覆盖 |
| 重命令位置 | `/work` heavy 结点经 `heavy-run.sh --scope host` | 本轮 `/analyze` 只读，不执行重命令 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 单行均布布局契约 | Architect | H5 Profile 金刚区容器固定为内联 `display:flex; flexWrap:nowrap; alignItems:stretch; justifyContent:space-around`（className `flex items-stretch gap-2 text-center` 及原外观类，**不含 `justify-around`** 以保持 #3373 的 `.justify-around` BottomNav 定位唯一，F7），每个直接子项 `flex:'1 1 0%'; minWidth:0`；移除按角色写死的 `grid`/`grid-cols-3`/`grid-cols-4` 分支，列数随当前项数自适应（4/5/6 项均单行等比等分）；文案/顺序/onClick/Badge 不变 | 已锁定，R1/R2 断言 token（`R1_NO_JUSTIFY_AROUND_CLASS=1`） |
| D2 改动范围 | Architect | 仅改 `frontend-mobile/src/pages/Profile.jsx` 容器与入口项布局类/内联 style；不修改 weapp `pages-weapp/Profile.jsx`（已单行 flex，R2 验证未变）；不修改顾客/纯维修师入口集合、路由、角标条件与角色判定 | 已锁定，R1/R2 |
| D3 真机/浏览器像素验收 | Architect | jsdom 只验证结构/样式契约与交互；H5 员工/纯维修师/顾客三角色截图对照与窄屏真实像素观感在 acceptance 阶段人工核对（非代码未完成项，不阻塞 `/work`） | 记录于 Out of Scope；人工验收承接 |
| D4 证据粒度 | Architect | R1（布局结构/六角色/负例）、R2（点击/角标/weapp 未变）、R3（ESLint/smoke/fresh 双构建/wxml 探针）各用独立产物与 token，不复用同一证据行 | 已锁定，三条合同行独立 |
| D5 UI static exemption | Architect | R3 为构建/回归/静态探针行（`evidence_type: static`），无 UI 新行为声称；真实 UI 行为由 R1/R2 的 `render(`/`fireEvent`/`screen` 承担；给予 Architect 豁免（UI static exemption） | 已锁定，plan-lint 可验证 |
| D6 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo` 是 Issue/流程标签而非 checks 模块，登记于此不阻塞；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D7 核心文档一致性 | Architect | 已只读核对 `docs/spec/ui/ui.md` §2.5a：其定义金刚区入口/角色/文案，未定义列数/网格，与本单无冲突；本单是与 weapp 收敛而非新增差异，无需更新 `docs/cases/h5-weapp-differences.md`；无 Core Update | 已锁定，Out of Scope 登记 |
| D8 基线既有失败（全量 smoke 不可达） | Architect | `origin/develop` @ `cf20d03f2` 全量 `npm run smoke` 有基线既有失败 `checkout-post-order-3172.test.jsx R4-1`（weapp 确认订单 `selectedAddress` 为空，E1 与 #3764 无关，F8）；已另立 Issue #3772 跟踪；本单 R3 只跑 3 文件定向 page-smoke（`profile-nav-layout-3764` / `profile-repair-group-3679` / `cart-profile-scroll-3373`）+ ESLint + fresh 双构建 + wxml 探针，**不要求全量 smoke exit 0** | 已锁定（Plan Gap 解决）；#3772 独立处理 |

## Out of Scope

- 不修改 `frontend-mobile/src/pages-weapp/Profile.jsx` 或任何 weapp 文件；不改变 weapp 原生导航/布局/角标。
- 不修改任何后端 handler/service/model/数据库迁移/API 端点/请求与响应契约；不新增 API 调用。
- 不修改核心文档 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/**`、`docs/topics/h5-weapp-parity.md`（D7 无冲突、无 Core Update、不新增 h5/weapp 差异）。
- 不重构 Profile 页面其他区域（身份头部、抽屉列表、弹层、BottomNav），不改入口文案/顺序/URL/角色判定/角标数据源，不引入新依赖或全局 Tailwind 配置改动。
- 不在 `/work` 执行真实浏览器/真机截图或预生产部署；H5 三角色截图对照与窄屏视觉观感由 acceptance 阶段人工核对（D3）。
- 不运行全量 `go test ./...`（本单不动后端；批次 gate 不适用）。
- 不修复、不修改基线既有失败 `checkout-post-order-3172.test.jsx` R4-1 及相关 `pages-weapp/Checkout.jsx`/`AddressSelector` 代码（另立 #3772，D8）；不在本单要求全量 `npm run smoke` 通过。

### Workload

- Size: S
- Basis: 1 个产品文件 `frontend-mobile/src/pages/Profile.jsx` 的容器/入口项布局类与内联 style 修改 + 1 个新增 page-smoke 测试 + 1 个证据 runner（3 行合同/R1–R3 产物，R3 为 3 文件定向回归）+ 证据/预检文件；无后端/API/migration/新依赖/新路由。
- Confidence: high（缺陷位置、角色项数与 weapp 对照已只读逐项核对；#3373 `.justify-around` 选择器冲突已在 D1 规避；基线既有失败 #3772 已登记 D8；测试与构建模式沿用既有 #3762/#3765 先例；仅真机像素观感归 acceptance 人工）。

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`
- `scripts/verify-3764.sh`

证据与计划：

- `docs/evidence/3764/plan.md`
- `docs/evidence/3764/R1-profile-nav-layout.txt`
- `docs/evidence/3764/R2-profile-nav-interaction.txt`
- `docs/evidence/3764/R3-regression-build.txt`
- `docs/evidence/3764/evidence.json`
- `docs/evidence/3764/pre-ready-3764.json`

*Model: DeepSeek V4.1 Flash 1214*


