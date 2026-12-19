## Accepted Plan (Rev 1)

Issue: #3661 — [UX][维修服务] 支付成功页缺少返回维修列表入口；寄出成功弹窗后应直接回维修列表
Checks-Index: v1

Tags: enhancement, code:js, scope:mobile, code:cross-platform, frontend

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S,code:js,scope:mobile,code:cross-platform" --files "frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx,frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx,scripts/verify-3661.sh,docs/evidence/3661/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG`：`enhancement` / `status:todo` / `size:S` / `scope:mobile` / `code:cross-platform` 为流程/规模/宽泛标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` → `## Core Documents`，并核对 `docs/spec/ui/ui.md` §3.25（L3607-3632）、`docs/cases/h5-weapp-differences.md` 维修服务支付落点/参数行（L70-74）、`docs/spec/features.md`、`docs/spec/api/api.md`。`ui.md` §3.25 与 `h5-weapp-differences.md` L70 已定义「维修服务支付成功回详情页（#3405/#2115）」「`/my-repairs` 顾客仅渲染维修服务内容」；本单只在该详情页增加顾客「返回维修列表」入口与终态动作确认后回跳，不改支付落点、不改接口、不产生新的 H5/weapp 差异，未与核心文档冲突；Issue 正文无 `## Core Update`，不触发 `[Core Update Required]`。`README.md` 无维修服务返回路径描述，无需同步；`docs/cases/h5-weapp-differences.md` 无需新增条目（同一共享 `.jsx`）。

## 现状与根因（只读核对，baseline `origin/develop` `3ff8c19f4`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 维修服务支付成功落点：H5 落 `/repair-service-detail?order_id=<id>`（replace），weapp `redirectTo` 同页；#3405/#2115 明确不落通用 `/success` | `frontend-mobile/src/pages/Payment.jsx:436-446`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx:472-490`、`frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx` | 支付成功后的界面就是 `RepairServiceDetail`（`status=paid`，「已支付·待寄出」）；本单不改落点，在该页提供直达维修列表入口 |
| F2 | `RepairServiceDetail` 全页没有任何「返回维修列表」入口：H5 仅顶部 `‹` 返回上一页，weapp 仅原生导航返回；`submitShip` 成功后 `dialog.alert('寄出成功，等待维修师收货')` + `loadDetail()` 停留详情 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:353-369`、`:474-483`（H5 header 返回 `nav(-1)`） | 顾客完成支付/寄出/评价等关键动作后无直达列表路径，Issue 现象 1/2 |
| F3 | 同页其他动作成功后的处理：`acceptQuote`（payable=0 `loadDetail`；>0 进支付页，支付成功仍回详情）、`adjustAccept`（payable=0 `loadDetail`；>0 `payNow`）、`adjustDecline`（必选/可选均 alert 后 `loadDetail`）、`submitReview`（alert 后 `loadDetail`）、`submitDecline`（alert 后 `loadDetail`） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:300-411` | 终态动作（评价完成/拒绝报价关闭/必选加价终止）确认后仍停留详情，缺列表回跳；非终态动作（继续支付/继续维修/等待发回）停留详情合理，但同样需要可见的列表入口 |
| F4 | `dialog.alert` 在 H5（自绘 `showDialog` Promise / 原生回退 `Promise.resolve()`）与 weapp（`nativeShowDialog` Promise / 自绘 Promise）均返回 `Promise`，在用户点击确认后 resolve | `frontend-mobile/src/platform/browser.js:151-163`、`frontend-mobile/src/platform/index.weapp.js:146-199`、`frontend-mobile/src/components/AppDialog.jsx:76-100` | `await dialog.alert(...)` 后再 `nav('/my-repairs')` 可满足「弹窗确认后」语义（fn-contract-check：返回 Promise，不取 `.ok`/`.json()`） |
| F5 | 跨端导航映射已含 `/my-repairs` → `/pages-weapp/my-repairs/index`（`navigateTo`）；`nav()` 在 H5 用 react-router `navigate(to)`、weapp 用 `toWeappRoute(to)`；`/my-repairs` 已注册于 H5 与 weapp（`app.config.ts`），顾客默认渲染「维修服务」Tab | `frontend-mobile/src/platform/navigation.js:11`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:67-75`、`frontend-mobile/src/pages/MyRepairs.jsx:53`、`frontend-mobile/src/App-H5.jsx:315`、`frontend-mobile/src/app.config.ts:36,79` | 无需改路由/导航表/薄壳；`nav('/my-repairs')` 两端均可直达 |
| F6 | 角色分工：`isStaffView = isStaffRole(getToken())` 已由 #3657 统一；顾客 CTA 均在 `!isStaffView` 下渲染，员工只读 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:109,613-816`、`frontend-mobile/src/utils/role.js` | 新增「返回维修列表」只对顾客（`!isStaffView`）显示；员工保留既有返回与工作台路径，不回归 #3657 门控 |
| F7 | 既有测试 `repair-service-adjust-3622.test.jsx` 的 mandatory 用例断言：点击「拒绝加价，终止维修并安排发回」后等待 `state.gets >= 2` 且 DOM 出现「维修完成」（旧行为 = `loadDetail` 留在详情）；optional 用例断言拒绝后回到 `repairing`（`loadDetail`）并停留详情 | `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx:225-253`、`:185-223` | 必选 `adjustDecline` 改为确认后回列表将翻转该既有断言；计划显式列出（见「被翻转的既有断言」），optional 用例不变 |
| F8 | `RepairPaymentComplete.jsx` 已含「查看维修服务单 / 返回维修列表」按钮，但维修服务支付流（#3405/#2115）不经过该页；`RepairServiceComplete.jsx` 已有「返回维修列表」 | `frontend-mobile/src/pages/RepairPaymentComplete.jsx:34-38`、`frontend-mobile/src/pages/RepairServiceComplete.jsx:53-55` | 不在本单改这两页（不引入支付落点回归）；只需修实际落点 `RepairServiceDetail` |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 支付成功后的界面缺少直达「维修列表」的链接/按钮（当前回到详情或结果页） | `RepairServiceDetail.jsx` 在顾客视角（`!isStaffView`）所有状态下渲染「返回维修列表」按钮（置于基础信息卡之后，立即可见；点击 `nav('/my-repairs')`）；支付成功落点仍为详情 `status=paid`（#3405/#2115 不变），落在详情即看到该入口；R1 断言「payment 落点 paid 详情可见入口 + 点击直达 /my-repairs」并用 #3405 回归锁住落点 |
| 2. 「确认寄出」成功弹窗确认后应直接返回维修列表 | `submitShip` 成功分支改为 `await dialog.alert('寄出成功，等待维修师收货')` 后 `nav('/my-repairs')`，不再 `loadDetail()`；R1 用 deferred alert 断言「确认前停留详情、确认后才跳 /my-repairs」，Naive 旧行为负例判红 |
| 3. 同步检查其他维修服务动作成功后的回跳（报价接受/加价处理/评价等）是否同样缺少列表入口 | 逐动作审计 F3：终态动作 `submitReview`（评价成功）、`submitDecline`（拒绝报价/服务关闭）、必选 `adjustDecline`（终止维修并安排发回）统一 `await dialog.alert(...)` 后 `nav('/my-repairs')`；非终态动作 `acceptQuote`、`adjustAccept`、可选 `adjustDecline`（继续原报价维修）、`payNow` 支付成功保持停留详情（下一步仍需操作，如寄出/等发回），但全部状态均有「返回维修列表」入口；R1 逐动作正负断言；`#3622` 必选用例断言按语义翻转并记录 |

## 1. 实现设计（实现前锁定）

### 1.1 顾客「返回维修列表」入口（`frontend-mobile/src/pages/RepairServiceDetail.jsx`，H5 + weapp 共享）

- 位置：`基础信息` 卡片之后、`费用明细` 之前（页面上部，支付成功/任意状态进入详情都能直接看到，无需滚动到底部）。
- 条件：`!isStaffView`（顾客视角全部状态可见：`pending_quote`/`pending_payment`/`paid`/`shipping`/`pending_repair`/`repairing`/`adjust_pending`/`done_repair`/`closed`/`cancelled`）；员工 `isStaffView` 不渲染该顾客导航按钮（保留 #3657 角色分工）。
- 控件：Taro `Button`（weapp 可渲染，无原生 HTML），复用 `btnSecondaryStyle`，`margin: 0` 已在样式内；文案逐字 `返回维修列表`；`onClick={() => nav('/my-repairs')}`。
- H5：`nav('/my-repairs')` → react-router `navigate('/my-repairs')` 落 `/my-repairs`；weapp：`toWeappRoute('/my-repairs')` → `Taro.navigateTo({ url: '/pages-weapp/my-repairs/index' })`（映射已存在，不改 `navigation.js`/`app.config.ts`/薄壳）。

### 1.2 「确认寄出」成功：弹窗确认后直达维修列表

- `submitShip` 成功分支（`result.code === 20000`）：
  - `await dialog.alert('寄出成功，等待维修师收货')`；
  - 确认 resolve 后重置 `busy=false`（避免返回列表瞬间按钮仍禁用），调用 `nav('/my-repairs')` 并 `return`；
  - 不再调用 `loadDetail()`（不再停留详情；后端 `Ship` 已把状态置 `shipping`，列表刷新即见）。
- 失败/异常分支保持原 `dialog.alert(resolveErrorMessage(...))`，不跳转；`setBusy(false)` 仍保证执行。
- 「确认前停留详情」：alert Promise 未 resolve 时不得提前 `nav`；R1 用 deferred alert 断言。

### 1.3 同页其他动作统一回跳/停留语义

- **终态动作（弹窗确认后回列表）**，均在成功分支 `await dialog.alert(...)` 后 `nav('/my-repairs')`（先重置各自 busy 标志再跳转，不再 `loadDetail()`）：
  1. `submitReview`：`await dialog.alert('评价成功，感谢反馈')` → `nav('/my-repairs')`。
  2. `submitDecline`：`setShowDecline(false)` → `await dialog.alert('已拒绝报价，维修服务已关闭')` → `nav('/my-repairs')`。
  3. `adjustDecline` 必选/历史空类型（`isOptional === false`）：`await dialog.alert('已拒绝必选加价，维修将终止并安排发回，结算时扣除已产生工时费')` → `nav('/my-repairs')`。
- **非终态动作（保持停留详情，刷新详情；列表入口由 §1.1 按钮提供）**：
  1. `submitShip` 以外支付相关：`acceptQuote`（payable>0 进支付页，payable=0 `loadDetail`）、`adjustAccept`（payable=0 `loadDetail`，>0 `payNow`）、`payNow`（weapp 支付成功后 toast + `loadDetail`）；支付成功落点由 #3405/#2115 决定为详情，不改。
  2. `adjustDecline` 可选增项（`isOptional === true`）：`await dialog.alert('已拒绝可选增项，维修师将继续按原报价完成基础维修')` → `loadDetail()` 继续停留详情（`repairing`）。
- 不修改成功/失败提示文案（除顺序/await 与跳转）；失败路径不跳转。
- `RepairServiceDetail.jsx` 仅使用 Taro 组件（`View/Text/Button/Input/Textarea` 等），不新增原生 HTML 交互/媒体标签；不新增/修改 API 端点。

### 1.4 测试与证据

- 新增 `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`（vitest + jsdom + `@testing-library/react`：真实 `render(` + `fireEvent` + `waitFor` + `screen`；stub `globalThis.fetch` 拦截 `GET /api/user/repair-services/:id` 与各 `POST` 动作；`dialog.alert` 用 `vi.spyOn` 控制 deferred/resolved Promise；`MemoryRouter` 定义 `/repair-service-detail` 与 `/my-repairs` location probe）：
  - 夹具：`baseRepair(status, extra)` 含 `id`/`repair_code`/`description`/`quote_repair_cents=20000`/`quote_material_cents=0`/`quote_logistics_cents=8000`/`quote_status`；`buildDetail(repair, payments)` 含 `repair`/`logistics_fees: []`/`timeline`/`payments`；顾客 token 用 `customerToken()`（`role=USER` 无 `oid`/`tid`），员工 token 用 `makeToken()`（`role=STAFF`, `oid/tid` 非空）。
  - 用例 1（支付成功落点入口）：顾客 + `status=paid` + `timeline` 含 `record_type:'paid'`（模拟支付成功落点详情）→ DOM 可见「寄出乐器」与「返回维修列表」；点击「返回维修列表」→ 真实落点路径 `/my-repairs`；`emit(CUSTOMER_RETURN_ENTRY_VISIBLE=1)`、`emit(CUSTOMER_RETURN_ENTRY_NAV=1)`。
  - 用例 2（全状态入口 + 员工隐藏）：顾客 `pending_payment`（pending）与 `closed` + `settled` timeline 均可见「返回维修列表」；员工 token `paid` 不可见「返回维修列表」（`queryByText` 为 null）；`emit(CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1)`、`emit(STAFF_RETURN_ENTRY_HIDDEN=1)`。
  - 用例 3（寄出弹窗确认后回跳 + 确认前停留）：顾客 `paid`，填写物流公司/单号，点击「确认寄出」；stub `POST .../ship` 返回 `{id,status:'shipping'}`；`dialog.alert` 返回手工 deferred Promise（记录实参）；POST 记录后断言：`dialog.alert` 被以「寄出成功，等待维修师收货」调用、alert 未 resolve 前落点仍 `/repair-service-detail` 且未发生第二次 `GET`（`loadDetail` 未调用）；resolve 后落点变 `/my-repairs`；`emit(SHIP_BEFORE_CONFIRM_STAYS=1)`、`emit(SHIP_CONFIRM_LANDS_LIST=1)`。
  - 用例 4（评价确认后回跳）：顾客 `closed` + `settled` timeline + 无 review；点击 5 星与「提交评价」；stub `POST .../review` 返回 `{id:'rev-1'}`；`dialog.alert` resolve → 落点 `/my-repairs` 且 alert 文案「评价成功，感谢反馈」；`emit(REVIEW_CONFIRM_LANDS_LIST=1)`。
  - 用例 5（拒绝报价确认后回跳）：顾客 `pending_payment + quote_status=pending`；点击「拒绝报价」→ 点击「太贵了」→ 点击「确认拒绝报价」；stub `POST .../quote/decline` 返回 `{id,status:'cancelled'}`；`dialog.alert` resolve → 落点 `/my-repairs` 且文案「已拒绝报价，维修服务已关闭」；`emit(DECLINE_CONFIRM_LANDS_LIST=1)`。
  - 用例 6（加价拒绝双分支）：顾客 `adjust_pending`；
    - 必选（`adjust_type=mandatory`, `adjust_note=主板损坏`, `adjusted_quote_cents=30000`, `incurred_repair_cents=5000`）：点击「拒绝加价，终止维修并安排发回」；stub `POST .../adjust/decline` 返回 `{status:'done_repair',action:'stopped'}` 并更新 mock 状态；`dialog.alert` resolve → 落点 `/my-repairs`；`emit(ADJUST_MANDATORY_DECLINE_LANDS_LIST=1)`。
    - 可选（`adjust_type=optional`, `adjust_note=更换琴桥`）：点击「不继续增项，继续原报价维修」；stub 返回 `{status:'repairing',action:'continue'}` 且 mock 状态更新为 repairing；`dialog.alert` resolve → 落点仍 `/repair-service-detail`、再次 `GET` 后显示「维修进行中」；`emit(ADJUST_OPTIONAL_DECLINE_STAYS=1)`。
  - 用例 7（weapp 路由映射）：直接断言 `toWeappRoute('/my-repairs')` 深度等于 `{ type: 'navigateTo', url: '/pages-weapp/my-repairs/index' }`；`emit(WEAPP_MY_REPAIRS_ROUTE=1)`。
  - 可证伪负例：同文件内联 `NaiveOldShip`（复刻修复前「点击后仅 `dialog.alert(...)`、不导航」的旧行为），在 MemoryRouter `/repair-service-detail` 中点击并等待 alert resolve，断言落点仍为 `/repair-service-detail`（不满足「确认后落 /my-repairs」判据，证明新断言能捕获回退）；`emit(NEGATIVE_OLD_SHIP_STAYS=1)`。
  - 所有关键判定通过 `process.stdout.write` 输出合同 token（见 Evidence Contract R1）；`afterEach` 执行 `cleanup()` + `vi.unstubAllGlobals()` + `vi.restoreAllMocks()`。
- 更新既有 `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`（仅按「被翻转的既有断言」修改 mandatory 用例）：
  - `renderDetail` 增加 `/my-repairs` 路由 location probe（记录 landing path），不影响 optional/工作台/表单用例。
  - mandatory 用例（原 :246-252）：点击「拒绝加价，终止维修并安排发回」后 `dialog.alert` resolve；断言 mock `state.repair.status === 'done_repair'` 且落点路径 `/my-repairs`（替代旧 `state.gets >= 2` + DOM「维修完成」）；原 token `USER_MANDATORY_DECLINE_DONE_REPAIR=1` 保留其含义为 mandatory 状态迁移正确且落列表。
  - optional 用例保持不变（仍断言 `state.gets >= 2` + DOM「维修进行中」）。
- 新增 `scripts/verify-3661.sh`（结构复用 `scripts/verify-3657.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3661`；末行 `verify_lib_finish 3661`；`dirty` 排除 `docs/evidence/3661` 与 `tmp`；支持 `r1`、`r2`、`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3661/R*.txt`；基础设施/Node 22 缺失 exit 2 不得 PASS）：
  - `r1`：Node 22 执行 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-detail-3661.test.jsx`，收集/校验 R1 token 写 `docs/evidence/3661/R1-return-entry-and-redirect.txt`。
  - `r2`：Node 22 变更源文件 `eslint --no-ignore -f json ... src/pages/RepairServiceDetail.jsx`（统计 `no-undef`）；定向回归 vitest `scripts/page-smoke/repair-service-detail-3661.test.jsx` + `repair-service-detail-3657.test.jsx` + `repair-service-adjust-3622.test.jsx` + `payment-repair-success-3405.test.jsx`；fresh `npm run build:h5`、`npm run build:weapp`；wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数必须 0；写 `docs/evidence/3661/R2-mobile-build-regression.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3661/plan.md`（与本计划评论一致）、`docs/evidence/3661/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）与 `docs/evidence/3661/pre-ready-3661.json`。

## 被翻转的既有断言（语义变更）

| 文件:行（baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx:246-252` | 必选 `adjustDecline` 成功后 `loadDetail()`：断言 `state.gets >= 2` 且 DOM 出现「维修完成」，停留详情页 | 必选 `adjustDecline` 成功 → `await dialog.alert(...)` 确认后 `nav('/my-repairs')`：断言 `state.repair.status === 'done_repair'` 且真实落点路径 `/my-repairs`（不要求第二次 GET/DOM「维修完成」）；optional 用例断言保持不变 | Issue #3661「请同步检查其他维修服务动作成功后的回跳（报价接受/加价处理/评价等）是否同样缺少列表入口」+ 终态动作确认后回列表语义；必选拒绝加价终止维修待发回，用户下一步是回列表跟进；R1 `ADJUST_MANDATORY_DECLINE_LANDS_LIST=1` / `ADJUST_OPTIONAL_DECLINE_STAYS=1` 成对锁定 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 顾客详情页「返回维修列表」入口（全状态、顾客可见/员工隐藏）+ 终态动作弹窗确认后回跳 `/my-repairs`（`submitShip` 确认前停留、确认后回跳；`submitReview`/`submitDecline`/必选 `adjustDecline` 确认后回跳；可选 `adjustDecline` 停留详情刷新）+ weapp 路由映射 + Naive 旧行为负例 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx` | `bash scripts/verify-3661.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 渲染 `RepairServiceDetail`，`MemoryRouter` 观测 `/my-repairs` 落点，stub fetch 拦截 GET 与各 POST，`dialog.alert` deferred/resolved spy） | 顾客（`customerToken()`）`paid`（timeline 含 `paid` 支付成功落点）、`pending_payment`、`closed`；员工（`makeToken()`）`paid`；动作：`确认寄出`、`提交评价`、`确认拒绝报价`、必选/可选加价拒绝 | mobile H5 + weapp 共享 JSX（jsdom 渲染；同一 `.jsx` 供两端） | 顾客 `paid` 显示「返回维修列表」且点击落点路径 `/my-repairs`；顾客 `pending_payment`/`closed` 同样可见；员工 `paid` 不显示；`submitShip` 在 `dialog.alert('寄出成功，等待维修师收货')` resolve 前仍停留 `/repair-service-detail` 且无第二次 GET，resolve 后落点 `/my-repairs`；`submitReview` 弹窗「评价成功，感谢反馈」确认后落点 `/my-repairs`；`submitDecline` 弹窗「已拒绝报价，维修服务已关闭」确认后落点 `/my-repairs`；必选 `adjustDecline` 确认后落点 `/my-repairs`；可选 `adjustDecline` 确认后停留详情并再次 GET 显示「维修进行中」；`toWeappRoute('/my-repairs')` = `{type:'navigateTo',url:'/pages-weapp/my-repairs/index'}`；Naive 旧行为（仅 alert 不导航）停留详情被判红 | `bash scripts/verify-3661.sh r1` → `docs/evidence/3661/R1-return-entry-and-redirect.txt` |
| R2 回归与双端构建：变更源文件 ESLint（`no-undef=0`）+ 定向渲染回归（新测试 + #3657 角色门控 + #3622 加价详情含翻转断言 + #3405 支付落点）+ fresh `build:h5` + fresh `build:weapp` + wxml 原生 HTML 探针 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`、`scripts/verify-3661.sh` | `bash scripts/verify-3661.sh r2`（Node 22：`eslint --no-ignore -f json ... src/pages/RepairServiceDetail.jsx` + `vitest run` 定向四测试 + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | mobile H5 + weapp 构建产物 | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`；负例：任一 ESLint/vitest/构建非 0、`no-undef>0`、weapp wxml（排除 `base.wxml`）含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 任一标签即 FAIL | `bash scripts/verify-3661.sh r2` → `docs/evidence/3661/R2-mobile-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 断言 DOM 入口/弹窗文案/落点路径/请求行为 + 可证伪负例 |
| R2 | render+command | 定向 vitest `render(` 回归（含 #3657/#3622/#3405）+ ESLint 变更源文件 + H5/weapp fresh 构建 + wxml 原生 HTML 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `RepairServiceDetail` 夹具：`paid`（timeline 含 `paid`、`quote_repair_cents=20000`、`quote_material_cents=0`、`quote_logistics_cents=8000`）、`pending_payment`（`quote_status=pending`）、`closed` + `settled` timeline；`adjust_pending` 必选（`adjust_type=mandatory`, `adjusted_quote_cents=30000`, `incurred_repair_cents=5000`）与可选（`adjust_type=optional`）；顾客 token（`customerToken()`）与员工 token（`makeToken()`）；fetch stub 捕获 GET/POST；deferred `dialog.alert`；内联 `NaiveOldShip` 负例；MemoryRouter `/my-repairs` location probe | `render(` `RepairServiceDetail`（MemoryRouter `/repair-service-detail?order_id=...`）+ `fireEvent.click`（返回维修列表/确认寄出/提交评价/确认拒绝报价/拒绝加价）+ `waitFor`（runner `bash scripts/verify-3661.sh r1`） | `docs/evidence/3661/R1-return-entry-and-redirect.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`DETAIL_RETURN_TEST_EXIT=0` `CUSTOMER_RETURN_ENTRY_VISIBLE=1` `CUSTOMER_RETURN_ENTRY_NAV=1` `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` `STAFF_RETURN_ENTRY_HIDDEN=1` `SHIP_BEFORE_CONFIRM_STAYS=1` `SHIP_CONFIRM_LANDS_LIST=1` `REVIEW_CONFIRM_LANDS_LIST=1` `DECLINE_CONFIRM_LANDS_LIST=1` `ADJUST_MANDATORY_DECLINE_LANDS_LIST=1` `ADJUST_OPTIONAL_DECLINE_STAYS=1` `WEAPP_MY_REPAIRS_ROUTE=1` `NEGATIVE_OLD_SHIP_STAYS=1` | 顾客 `paid`/`pending_payment`/`closed` 查不到「返回维修列表」或点击未落 `/my-repairs`；员工 `paid` 出现「返回维修列表」；`submitShip` 在 alert resolve 前已跳转，或 resolve 后仍停留详情；`submitReview`/`submitDecline`/必选 `adjustDecline` 确认后未落 `/my-repairs`；可选 `adjustDecline` 被误跳转或未重新 GET；`toWeappRoute('/my-repairs')` 不匹配；`NaiveOldShip` 负例未停留详情（判据不可假）；vitest 非 0；任一 token 不符 |
| R2 | fix commit 后干净工作树；Node 22；变更源文件 `RepairServiceDetail.jsx`；定向回归四测试（新 3661 + 3657 + 3622 + 3405）；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3661.sh r2`（Node 22 ESLint + vitest `render(` 定向回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3661/R2-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` 作为行级命令（由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3661`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 13 个 token；R2 6 个 token）。
- ID set：R1 tokens = `DETAIL_RETURN_TEST_EXIT`、`CUSTOMER_RETURN_ENTRY_VISIBLE`、`CUSTOMER_RETURN_ENTRY_NAV`、`CUSTOMER_RETURN_ENTRY_ALL_STATUSES`、`STAFF_RETURN_ENTRY_HIDDEN`、`SHIP_BEFORE_CONFIRM_STAYS`、`SHIP_CONFIRM_LANDS_LIST`、`REVIEW_CONFIRM_LANDS_LIST`、`DECLINE_CONFIRM_LANDS_LIST`、`ADJUST_MANDATORY_DECLINE_LANDS_LIST`、`ADJUST_OPTIONAL_DECLINE_STAYS`、`WEAPP_MY_REPAIRS_ROUTE`、`NEGATIVE_OLD_SHIP_STAYS`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`。
- language：用户文案中文逐字断言「返回维修列表」「寄出成功，等待维修师收货」「评价成功，感谢反馈」「已拒绝报价，维修服务已关闭」「已拒绝必选加价，维修将终止并安排发回，结算时扣除已产生工时费」「已拒绝可选增项，维修师将继续按原报价完成基础维修」「确认寄出」「提交评价」「确认拒绝报价」「拒绝加价，终止维修并安排发回」「不继续增项，继续原报价维修」「维修进行中」。
- derived values：`quoteTotal = (20000 + 0 + 8000) = 28000` 渲染为 `¥280.00`；布尔 token 为 1/0；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：顾客入口按钮在 `基础信息` 卡片之后、`费用明细` 之前（`screen` 可见）；弹窗确认前停留详情、确认后落列表为成对时序断言；必选 `adjustDecline` 回列表与可选 `adjustDecline` 留详情为成对正负断言。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3661` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3661.sh r1` | `docs/evidence/3661/R1-return-entry-and-redirect.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_RETURN_TEST_EXIT=0` `CUSTOMER_RETURN_ENTRY_VISIBLE=1` `CUSTOMER_RETURN_ENTRY_NAV=1` `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` `STAFF_RETURN_ENTRY_HIDDEN=1` `SHIP_BEFORE_CONFIRM_STAYS=1` `SHIP_CONFIRM_LANDS_LIST=1` `REVIEW_CONFIRM_LANDS_LIST=1` `DECLINE_CONFIRM_LANDS_LIST=1` `ADJUST_MANDATORY_DECLINE_LANDS_LIST=1` `ADJUST_OPTIONAL_DECLINE_STAYS=1` `WEAPP_MY_REPAIRS_ROUTE=1` `NEGATIVE_OLD_SHIP_STAYS=1` | 同左 | 顾客任一状态无「返回维修列表」或点击未落 `/my-repairs`；员工可见该顾客按钮；`submitShip` 确认前已跳转或确认后仍未回列表；`submitReview`/`submitDecline`/必选 `adjustDecline` 确认后未回列表；可选 `adjustDecline` 误跳转或未刷新；`toWeappRoute('/my-repairs')` 不匹配；Naive 旧行为负例不红；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3661.sh r2` | `docs/evidence/3661/R2-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3661/R1-return-entry-and-redirect.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3661/R2-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 页面实现 = `frontend-mobile/src/pages/RepairServiceDetail.jsx`（baseline `origin/develop:67-75, 109, 240-411, 474-483, 613-816`）；② 支付成功落点 = `frontend-mobile/src/pages/Payment.jsx:436-446`（#3405 落详情）与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx:472-490`（#2115 `redirectTo` 详情）；③ 弹窗返回类型 = `frontend-mobile/src/platform/browser.js:151-163`、`frontend-mobile/src/platform/index.weapp.js:146-199`（`dialog.alert` 返回 `Promise`；只 `await`，不取 Response `.ok`/`.json()`）；④ 导航映射 = `frontend-mobile/src/platform/navigation.js:11`（`/my-repairs` → `/pages-weapp/my-repairs/index`）与 `frontend-mobile/src/pages/MyRepairs.jsx:53`（顾客默认维修服务 Tab）；⑤ 路由注册 = `frontend-mobile/src/App-H5.jsx:315`、`frontend-mobile/src/app.config.ts:36,79`、`frontend-mobile/src/pages-weapp/repair-service-detail/index.tsx`（共享同一 `.jsx`）；⑥ 后端动作端点 = `backend/main.go:856-863`（`GET /api/user/repair-services/:id`、`POST .../ship`、`quote/decline`、`review`、`adjust/decline`、`accept`、`adjust/accept`，均既有，不新增/不修改）；⑦ 角色谓词 = `frontend-mobile/src/utils/role.js::isStaffRole`（#2050/#2962/#3657）；⑧ 既有测试模式 = `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`（`render(` + `fireEvent` + fetch stub + `process.stdout.write` token）与 `payment-repair-success-3405.test.jsx`（真实路由落点探针）；⑨ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`；`git grep -n 'dialog.alert\|submitShip\|adjustDecline\|submitReview\|submitDecline' origin/develop -- frontend-mobile/src/pages/RepairServiceDetail.jsx`；若同区域已被他人改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` §3.25 定义详情页动作与角色分工，未禁止列表入口；`docs/cases/h5-weapp-differences.md` L70 明确维修服务支付成功两端均回详情（本单保持）；本单新增按钮为共享 `.jsx` 单点实现，两端等价，无新增可接受差异，不修改核心文档与 `docs/cases/h5-weapp-differences.md`。`README.md` 无相关描述，无需同步；`docs/cases/repair-service.md` 为历史流程说明（非核心文档），不在本单范围。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go:856-863` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点，仅既有动作成功后前端导航）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`repairServiceHandler.Get` | 详情夹具加载（驱动状态渲染） |
| `POST /api/user/repair-services/:id/ship` | `backend/main.go:860`；`repairServiceHandler.Ship` | 顾客「确认寄出」→ alert 确认后回 `/my-repairs` |
| `POST /api/user/repair-services/:id/quote/decline` | `backend/main.go:859`；`repairServiceHandler.DeclineQuote` | 顾客「确认拒绝报价」→ alert 确认后回 `/my-repairs` |
| `POST /api/user/repair-services/:id/review` | `backend/main.go:863`；`repairServiceHandler.Review` | 顾客「提交评价」→ alert 确认后回 `/my-repairs` |
| `POST /api/user/repair-services/:id/adjust/decline` | `backend/main.go:862`；`repairServiceHandler.AdjustDecline` | 顾客必选拒绝 → alert 确认后回 `/my-repairs`；可选拒绝 → 停留详情刷新 |
| `POST /api/user/repair-services/:id/accept` | `backend/main.go:858`；`repairServiceHandler.AcceptQuote` | 顾客接受报价（保持不变：enters payment or loadDetail；由 R1 回归覆盖入口可见） |
| `POST /api/user/repair-services/:id/adjust/accept` | `backend/main.go:861`；`repairServiceHandler.AdjustAccept` | 顾客同意加价（保持不变：enters payment or loadDetail） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3661/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划与 Issue body 的端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（`frontend-diag`/`frontend-ui-interaction-check`/`core-doc-check` 等被 cap 丢弃，已在本文以只读 grep 与手工步骤覆盖）。工具盲区：jsdom 渲染不执行真实微信原生渲染/真机 WebView；R1 用真实 `render(`/`fireEvent` 验证共享 JSX 的 DOM 可见性、弹窗时序、路由落点与请求调用，R2 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/H5 浏览器复测归 accept 后人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序**：改 `RepairServiceDetail.jsx`（顾客返回入口 + 4 处终态动作 await alert 后 nav + 可选 adjustDecline 保持 loadDetail）→ 更新 `repair-service-adjust-3622.test.jsx` mandatory 用例 → 新增 page-smoke 测试 `repair-service-detail-3661.test.jsx` → 新增 `scripts/verify-3661.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3661.sh all` 生成 R1/R2 产物 → 生成 `docs/evidence/3661/plan.md` / `evidence.json` / `pre-ready-3661.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 顾客详情页「返回维修列表」入口：`!isStaffView` 全状态可见，位于基础信息卡之后，文案逐字「返回维修列表」，点击 `nav('/my-repairs')`；员工视角不显示（保留 #3657 角色分工） | Architect（依据 Issue 问题点 1 与 `ui.md` §3.25 角色分工） | 已锁定：R1 `CUSTOMER_RETURN_ENTRY_VISIBLE=1`、`CUSTOMER_RETURN_ENTRY_NAV=1`、`CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1`、`STAFF_RETURN_ENTRY_HIDDEN=1` | 无 |
| D2 `submitShip`：`await dialog.alert('寄出成功，等待维修师收货')` 确认后才 `nav('/my-repairs')`，确认前不得跳转，成功后不再 `loadDetail()` | Architect（依据 Issue 问题点 2「弹窗确认后应直接返回维修列表」） | 已锁定：R1 `SHIP_BEFORE_CONFIRM_STAYS=1`、`SHIP_CONFIRM_LANDS_LIST=1`；负例 `NEGATIVE_OLD_SHIP_STAYS=1` | 无 |
| D3 终态动作统一回跳：`submitReview`（评价成功）、`submitDecline`（服务关闭）、必选 `adjustDecline`（终止维修待发回）均 `await dialog.alert(...)` 后 `nav('/my-repairs')`；可选 `adjustDecline`（继续原报价维修）与 `acceptQuote`/`adjustAccept`/`payNow` 保持停留详情刷新（列表入口由 D1 按钮提供） | Architect（依据 Issue 问题点 3 逐动作审计；必选拒绝加价终止用户参与，可选拒绝/支付流程仍需下一步操作） | 已锁定：R1 `REVIEW_CONFIRM_LANDS_LIST=1`、`DECLINE_CONFIRM_LANDS_LIST=1`、`ADJUST_MANDATORY_DECLINE_LANDS_LIST=1`、`ADJUST_OPTIONAL_DECLINE_STAYS=1`；`#3622` 翻转断言见上表 | 无 |
| D4 双端共享：仅改 `RepairServiceDetail.jsx`（H5 `/repair-service-detail` 与 weapp 薄壳共用）；新增 UI 只用 Taro `Button`（无原生 HTML）；`nav('/my-repairs')` 复用现有 `toWeappRoute` 映射 `/pages-weapp/my-repairs/index`；不改 `navigation.js` / `app.config.ts` / 薄壳 | Architect（依据仓库跨端硬规则 #1989/前端流程可达性审计） | 已锁定：R1 `WEAPP_MY_REPAIRS_ROUTE=1`；R2 `MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | 无 |
| D5 支付落点不变：`Payment.jsx` 与 `pages-weapp/payment/Payment.jsx` 的 `repair_service` 支付成功仍落 `/repair-service-detail?order_id=...`（#3405/#2115），不改为 `/my-repairs` 或 `/success`；新增入口在详情页提供 | Architect（依据 `h5-weapp-differences.md` L70 与 #3405 锁定落点测试） | 已锁定：R2 `payment-repair-success-3405.test.jsx` 回归 `MOBILE_REGRESSION_EXIT=0`；R1 `CUSTOMER_RETURN_ENTRY_VISIBLE=1` in `paid` post-payment fixture | 无 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG` 对 `enhancement`/`status:todo`/`size:S`/`scope:mobile`/`code:cross-platform` 登记为流程/规模/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：不改后端/模型/迁移/端点/API 文档；不改 PC 前端；不改 `Payment.jsx`/weapp 支付落点/`RepairPaymentComplete.jsx`/`RepairServiceComplete.jsx`/`MyRepairs.jsx`/`navigation.js`/`app.config.ts`/薄壳；不改核心文档与 `docs/cases/h5-weapp-differences.md`；不运行全量 `npm run smoke`/`go test ./...` 作为行级证据（由批次 gate 承担）；不执行预生产发布或真机人工验收（accept 后人工清单另行） | Architect（依据 Issue 与最小修复范围） | 已锁定：Out of Scope 逐项列出；R2 仅定向回归 + 双端构建 | 无 |

## Out of Scope

- 不修改后端 handler / 模型 / 数据库迁移 / API 路由（`GET /api/user/repair-services/:id` 与各顾客动作端点契约不变）。
- 不修改 `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx` 的支付成功落点（保持 #3405/#2115 回详情），不改 `RepairPaymentComplete.jsx`、`RepairServiceComplete.jsx`。
- 不修改 `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/platform/navigation.js`、`frontend-mobile/src/app.config.ts`、`frontend-mobile/src/App-H5.jsx` 及 weapp 薄壳（`/my-repairs` 路由与映射已存在）。
- 不修改 `frontend-mobile/src/utils/role.js` 的 `isStaffRole` 定义，不改 `TechRepairSections.jsx`、`RepairServiceQuoteForm.jsx`、`RepairServiceAdjustForm.jsx`；不改 `repair-service-detail-3657.test.jsx` 与 `payment-repair-success-3405.test.jsx` 内容（仅作为回归运行）；`repair-service-adjust-3622.test.jsx` 只翻转 mandatory 用例断言（见「被翻转的既有断言」），不改 optional/工作台/表单用例语义。
- 不修改核心文档（`docs/spec/ui/ui.md` 等与本单一致，无 `## Core Update`）与 `docs/cases/h5-weapp-differences.md`（同一共享 `.jsx`，无新增跨端差异）；`docs/cases/repair-service.md` 历史说明不在本单范围。
- 不新增/修改路由、页面、weapp 薄壳；不改 PC 前端；不新增平台专属或本机专属文件。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）；不执行预生产部署、真机/H5 人工浏览器复测（部署侧人工验收另走 accept 后清单）；不实现其他维修页面（legacy `/repair-request`、PC 后台）的返回入口（本单对象为维修服务 `/repair-service-detail`）。

### Workload

- Size: S
- Basis: 单文件共享前端修复（`RepairServiceDetail.jsx`：顾客返回入口 + `submitShip`/`submitReview`/`submitDecline`/必选 `adjustDecline` 的 alert 确认后 `nav('/my-repairs')` + 可选 `adjustDecline` 保持刷新）+ 1 个新 page-smoke 渲染测试 + 1 个既有测试断言翻转（`repair-service-adjust-3622.test.jsx`）+ 1 个证据 runner（2 行合同：render 与 ESLint/定向回归/双端构建）+ 2 个证据产物 + plan/evidence/pre-ready 文件；无后端、无迁移、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`
- `scripts/verify-3661.sh`

证据产物：

- `docs/evidence/3661/plan.md`
- `docs/evidence/3661/R1-return-entry-and-redirect.txt`
- `docs/evidence/3661/R2-mobile-build-regression.txt`
- `docs/evidence/3661/evidence.json`
- `docs/evidence/3661/pre-ready-3661.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

