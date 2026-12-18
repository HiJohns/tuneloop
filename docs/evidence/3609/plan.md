## Accepted Plan (Rev 1)

Issue: #3609 — [Bug][UX] 员工查看订单详情仍显示顾客『去补缴』按钮（H5 + weapp 结算状态区缺 isStaff 门控）
Checks-Index: v1

Tags: bug, code:js, frontend-ux, role-gate

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,frontend" --files "frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx,scripts/verify-3609.sh,docs/spec/ui/ui.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG size:S` / `WARN:CHECK_UNKNOWN_TAG frontend` 为流程/规模/宽泛标签，非任务特征（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块，记录 `SKIP:CHECK_NOT_SELECTED`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与测试阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md` §3.12 / §2.11。§3.12「员工订单管理 → 订单详情页（/staff/orders/:id）」第 3181 行仍写「需补缴金额 + 「去补缴」按钮」，与本单「员工侧不渲染顾客补缴按钮」期望冲突；本计划标记 `[Core Update Required]`，先按 `## Core Update` 修订 `docs/spec/ui/ui.md`，再改代码与测试。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `95bbe3dbf`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | H5 订单详情「结算状态」区在 `settlement.payable_shortfall > 0` 时无条件渲染红色全宽「去补缴 ¥xx」按钮并跳转 `/payment?type=payment_shortfall&id=...` | `frontend-mobile/src/pages/OrderDetail.jsx:979-990` | 缺 `isStaff` 门控，员工也会看到顾客支付 CTA（死路按钮） |
| F2 | weapp 独立副本同一结算区块同样无条件渲染「去补缴 ¥xx」并 `Taro.redirectTo('/pages-weapp/payment/index?type=payment_shortfall&id=...')` | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:717-727` | 与 H5 同源缺陷，需两端对称修复 |
| F3 | 两端 `isStaff` 判定已存在且口径一致（JWT 的 `oid`/`tid` 非空或 `role` 非空且非 `USER`） | `frontend-mobile/src/pages/OrderDetail.jsx:130-140`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:114-124` | 沿用现有 `isStaff`，不新增角色判定逻辑，不读 `/users/me` 快照 |
| F4 | 其余顾客 CTA 均已按 `!isStaff` 门控（`showPayButton` / `showCancelButton` / `showReceiveButton` / `damage` 支付按钮等），仅「去补缴」漏判 | `OrderDetail.jsx:477-494, 1128, 1169`；weapp `OrderDetail.jsx:420-438, 999, 1048` | 修复点收敛为该结算按钮与对应阻塞态文案 |
| F5 | 订单详情数据来源为 `GET /api/orders/:id`（响应已含 `settlement.payable_shortfall` / `refund_status`），本单不新增/不改 API、后端与数据库 | `bash scripts/api-endpoint-check.sh --extract`：`GET /api/orders/:id`、`GET /api/orders/:id/logs`、`GET /api/orders/:id/agreement` 均已注册 | 纯前端 role gate 修正 |
| F6 | 现有 page-smoke 无「订单详情结算状态区去补缴按钮角色门控」断言；#3399 只覆盖消息详情「去补缴」跳转键，#3602 只覆盖定损确认框/小票 | `rg -n "去补缴|payable_shortfall" frontend-mobile/scripts/page-smoke/*.test.jsx` 仅命中 3399/3602 注释与消息详情断言 | 新增页面渲染测试（双向：员工无 CTA + 顾客保留 CTA/跳转 + 可证伪负例），不翻转既有断言 |
| F7 | `docs/spec/ui/ui.md` §3.12 员工订单详情条目仍声明「需补缴金额 + 「去补缴」按钮」 | `docs/spec/ui/ui.md:3181` | 与本单期望冲突，需同批 Core Update，改后作为 R4 静态断言 |
| F8 | 两端 H5/weapp 使用各自的 JSX 文件（非单文件共享），weapp 端 `View`/`Text` 不能用原生 HTML 交互标签 | 文件路径见 F1/F2；AGENTS.md 跨端规则 | 需要双端同步改 + weapp 构建与 wxml 原生 HTML 探针回归 |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

先更新 `docs/spec/ui/ui.md` §3.12 员工订单详情「结算状态」条目（见 `## Core Update`），把「员工侧仅只读展示需补缴金额与『待顾客补缴』说明，不渲染顾客侧『去补缴』按钮；顾客侧保留『去补缴』→ 订单支付页」写成唯一口径，再改代码与测试。

### 1.1 后端/API/数据库：无改动

不改 `GET /api/orders/:id` 响应、支付页路由、结算计算或 migration；`docs/spec/api/api.md` 不变。

### 1.2 前端 H5：`frontend-mobile/src/pages/OrderDetail.jsx`

在结算状态区 `settlement.payable_shortfall > 0` 分支（约 L979-990）：
1. 始终保留「需补缴」金额行（`¥{formatCents(...)}`），员工与顾客都能看到金额。
2. 将红色主按钮包在 `!isStaff` 条件内，并加 `data-testid="shortfall-pay-cta"`；顾客点击行为保持 `navigate(`/payment?type=payment_shortfall&id=${orderId}`)` 与文案「去补缴 ¥xx」不变。
3. `isStaff` 为真时，不渲染任何 `onClick`/按钮/去支付跳转；改为渲染只读提示 `data-testid="shortfall-staff-hint"`，文案「待顾客补缴」（用 `Text`，非交互）。
4. 不修改其他结算字段（退款方式/退款状态/需补缴金额）和任何其它 CTA 门控。

### 1.3 前端 weapp：`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

对称修改结算状态区（约 L717-727）：
1. 保留「需补缴」`Row` 与金额。
2. 红色主按钮仅在 `!isStaff` 时渲染，`data-testid="shortfall-pay-cta"`，`Taro.redirectTo({ url: `/pages-weapp/payment/index?type=payment_shortfall&id=${id}` })` 与文案「去补缴 ¥xx」保持不变。
3. `isStaff` 为真时渲染只读 `Text data-testid="shortfall-staff-hint"`「待顾客补缴」（内联样式，Taro `Text`，不绑定 `onClick`）。
4. 不使用原生 HTML 交互/媒体标签；不改 weapp 其他分支。

### 1.4 新增渲染测试：`frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx`

- 复用 page-smoke vitest/jsdom `render(` + `fireEvent` + `waitFor` + `@testing-library/react` 模式；`installFetchMock()` 基础上覆写 `/orders/order-3609` 返回含 `settlement: { refund_status: 'pending', payable_shortfall: 2500, refund_method: '', cash_refundable: 0, prepaid_refunded: 0, gift_points_refunded: 0 }` 的订单（`status: 'returning'`），overall 数据来自 `fixtures.order` 扩展。
- 身份切换：员工 `makeToken()`（role=STAFF + oid/tid）；顾客 `customerToken()`（role=USER 无 oid/tid）；写入 localStorage `token` + `token_expiry`。
- `describe('OD3609 H5 ...')`：
  - 员工：`render(` H5 `OrderDetail`，等待「结算状态」出现；断言文本含「需补缴」「¥25.00」；`[data-testid="shortfall-pay-cta"]` 为 `null` 且 body 不含「去补缴」；`[data-testid="shortfall-staff-hint"]` 文本为「待顾客补缴」。
  - 顾客：`render(` H5 `OrderDetail`，`LocationProbe` 记录路由；断言存在 `[data-testid="shortfall-pay-cta"]` 且文本含「去补缴 ¥25.00」；`fireEvent.click` 后落点 `pathname === '/payment'` 且 `search` 含 `type=payment_shortfall` 与 `id=order-3609`。
  - 负例（可证伪）：同文件内联复刻修前形态 `NaiveShortfall`（员工上下文无条件渲染「去补缴」），断言其 `textContent` 命中「去补缴」→ 证明员工无 CTA 断言不是恒真。
- `describe('OD3609 WEAPP ...')`：
  - 员工：`window.history.replaceState` 设置 `/weapp-order-detail?id=order-3609`，`render(` weapp `OrderDetail`；断言含「需补缴」「¥25.00」、无 `[data-testid="shortfall-pay-cta"]` 且无「去补缴」、`[data-testid="shortfall-staff-hint"]` 为「待顾客补缴」。
  - 顾客：`vi.spyOn(Taro, 'redirectTo')` 记录调用；断言 `[data-testid="shortfall-pay-cta"]` 存在且文本「去补缴 ¥25.00」；`fireEvent.click` 后 `redirectTo` 被调用且参数 URL 为 `/pages-weapp/payment/index?type=payment_shortfall&id=order-3609`。
  - 负例（可证伪）：内联修前形态在 weapp 员工上下文渲染「去补缴」→ 断言命中，证明断言可判红。
- 所有证据 token 通过 `process.stdout.write`（`emit(...)`）输出，由 `scripts/verify-3609.sh` 提取。

### 1.5 证据 runner：`scripts/verify-3609.sh`

- source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3609`，末行 `verify_lib_finish 3609`；支持 `r1..r4`；重命令逐条经 `heavy-run.sh --scope host`；产物只写 `docs/evidence/3609/R*.txt`。
- `r1`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx -t OD3609-H5`（或同一标题前缀分流），提取 `H5_*` tokens + `H5_VITEST_EXIT`。
- `r2`：同测试文件 `-t OD3609-WEAPP`，提取 `WEAPP_*` tokens + `WEAPP_VITEST_EXIT`。
- `r3`：Node 22 + 变更源文件 ESLint（`src/pages/OrderDetail.jsx`、`src/pages-weapp/order-detail/OrderDetail.jsx`，`no-undef=0`）+ 定向 vitest（新测试 + `agreement-download-3427`、`agreement-download-weapp-3427`、`agreement-sign-3428`、`verify-warning-bar-pending-3105`、`damage-receipt-3602`、`shortfall-payment-param-3399`）+ fresh `build:h5` + fresh `build:weapp` + wxml 原生 HTML 探针。
- `r4`：`docs/spec/ui/ui.md` 静态 grep 断言（含员工只读/无去补缴 CTA 新口径）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.12 员工订单详情页（`/staff/orders/:id`）→ 结算状态条目（L3181） | 写「需补缴金额 + 「去补缴」按钮」，未按角色限定 | 改为：退款方式、退款状态（已退款/无需退款/待补缴/处理中）、需补缴金额；员工侧仅只读展示需补缴金额与「待顾客补缴」说明，不渲染顾客侧「去补缴」按钮；顾客侧保持「去补缴」→ 订单支付页（`/payment?type=payment_shortfall&id=:order_id`） | #3609 期望：员工是验收/查看角色，不应出现顾客补缴 CTA（死路按钮）；核心 UI 文档须与代码/测试同批对齐 |

## 被翻转的既有断言

- **既有自动化断言**：无翻转。现有 page-smoke 没有对订单详情结算状态区「去补缴」按钮的员工/顾客断言（仅 #3399 消息详情与 #3602 定损确认框/小票，均不涉及本区域）。
- **文档化契约翻转（需 Core Update）**：`docs/spec/ui/ui.md:3181` 员工订单详情「需补缴金额 + 「去补缴」按钮」→「员工只读展示需补缴金额 + 「待顾客补缴」说明，不渲染「去补缴」按钮；顾客保留」。翻转依据 = #3609 期望（员工界面不应出现顾客支付 CTA，补缴是顾客侧动作）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 员工订单详情仍显示红色「去补缴」可点击按钮，点击进入员工被阻断的支付页 | 员工账号查看含 `settlement.payable_shortfall > 0` 的订单详情（H5） | 结算状态区 `payable_shortfall > 0` 分支未加 `!isStaff` 门控，仅渲染按钮 | 既有 page-smoke 未覆盖订单详情结算状态区角色门控（仅覆盖消息详情/定损确认框） | 订单详情 weapp 独立副本同一结算区块 | H5 `OrderDetail.jsx` 结算状态区：保留金额行，按钮仅 `!isStaff`，员工显示只读「待顾客补缴」 | R1：员工渲染断言无 CTA + 金额/提示存在；顾客断言 CTA 存在且点击落 `/payment?type=payment_shortfall&id=...`；Naive 负例可判红 | R1/R2 双向（员工无 + 顾客有）+ 负例 + R3 既有订单详情回归套件 |
| weapp 订单详情同样显示「去补缴」，且 H5 修复后两端漂移 | weapp 员工打开同一订单详情 | `pages-weapp/order-detail/OrderDetail.jsx` 是独立副本，同一处遗漏 `!isStaff` | 无 weapp 副本对应断言，仅看 H5 会漏 | 两端 OrderDetail 独立副本的结算区/CTA 门控 | weapp `OrderDetail.jsx` 对称门控，按钮用 Taro `View`、提示用 Taro `Text` | R2：weapp 员工无 CTA + 顾客点击触发 `Taro.redirectTo('/pages-weapp/payment/index?type=payment_shortfall&id=...')` | R2 独立 token + R3 fresh `build:weapp` + wxml 原生 HTML 探针 |
| 修复过宽把整个需补缴块隐藏，员工看不到欠款金额与等待状态 | 员工订单详情 `payable_shortfall > 0` | 若用 `!isStaff` 包住整块 `payable_shortfall > 0` 会连「需补缴」行一起消失 | 只断言「无去补缴」的测试无法发现金额缺失 | 顾客侧需补缴金额行、退款状态行 | 仅门控按钮，金额行与状态文案保留；员工追加只读「待顾客补缴」 | R1/R2：员工同时断言含「需补缴」「¥25.00」与「待顾客补缴」 | 测试 token 拆分 `STAFF_AMOUNT` / `STAFF_HINT` / `STAFF_NO_CTA` 三项独立断言 |
| 修复过严把顾客侧按钮也隐藏，顾客无法补缴 | 顾客订单详情 `payable_shortfall > 0` | 误将 `isStaff` 判定写成恒真/反向或删除按钮 | 员工无 CTA 的测试在按钮被全部删除时仍绿 | 顾客支付 CTA 全链路（消息详情 #3399、订单详情） | 分支 `isStaff ? hint : cta`，顾客行为与文案/跳转 URL 原样保留 | R1/R2：顾客断言 CTA 文案「去补缴 ¥25.00」与点击后支付路由/参数；`shortfall-payment-param-3399` 回归 | 顾客正向断言与员工负向断言成对；否定式测试附带顾客正例 |
| 员工提示文案误用「去补缴」字样（无按钮但仍让用户误认为可点） | 员工分支渲染提示 | 若直接复用按钮文案或保留原按钮节点仅加 `disabled` | 只断言无 `onClick` 仍可能文案含「去补缴」 | 其它员工只读提示文案 | 员工分支用独立 `Text` 文案「待顾客补缴」，按钮节点条件不挂载（非 hidden/disabled） | R1/R2：员工 body 断言不含「去补缴」，且 `[data-testid="shortfall-pay-cta"]` 为 null | 断言 DOM 不存在 + 文本不含双条件 |
| 核心 UI 文档仍声明员工订单详情有「去补缴」按钮，后续实现按文档回归 | 阅读 `docs/spec/ui/ui.md` §3.12 做后续改动 | 文档将顾客 CTA 写成员工订单详情展示项，未区分角色 | 文档断言未纳入既有套件 | §2.11 顾客订单详情与 §3.12 员工订单详情共享 OrderDetail 组件 | 先 Core Update 修订 ui.md §3.12 再改代码，R4 静态检查 | R4：`DOC_UI_3609=1` 命中新口径关键词 | R4 纳入合同行与 Files；计划显式 `[Core Update Required]` |
| 测试夹具订单缺少 settlement 字段导致断言永远看不到区块（假绿/误报） | 新测试使用默认 `fixtures.order`（`settlement: null`） | 若只打开页面不注入 `settlement.payable_shortfall`，`settlement &&` 分支不渲染，负向断言恒绿 | 既有 `fixtures.order` 的 `settlement` 为 null（`frontend-mobile/scripts/page-smoke/fixtures.js:103`） | 其它订单详情测试也需自定义 order 响应 | 测试显式覆写 `/orders/order-3609` 返回含 `settlement.payable_shortfall: 2500` 的订单，并断言金额/提示出现作为正向锚点 | R1/R2：员工与顾客均先断言「需补缴」「¥25.00」可见，再断言 CTA 有/无 | 每个 describe 先等「结算状态」与金额文本出现再断言按钮，避免分支未渲染假绿 |
| weapp 构建产物出现原生 HTML 交互标签或新控件不可见 | 修改共享/weapp 副本 JSX 时误用原生 `button`/`div` 或 `Text onClick` | Taro weapp 不渲染原生 HTML 且有 `View`/`Text` 事件约束 | jsdom shim 渲染通过不等于 weapp 产物合规 | 订单详情 weapp 可达控件 | 新/改控件使用 Taro `View`（按钮）与 `Text`（只读提示），`onClick` 绑在 `View` | R3：fresh `build:weapp` exit 0 + wxml 原生 HTML 探针命中 0 | R3 同时跑新测试与既有订单详情回归 + ESLint + H5/weapp 构建 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 订单详情结算状态区员工无「去补缴」按钮、保留需补缴金额与「待顾客补缴」提示；顾客保留按钮并跳转支付页（jsdom 真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx` | `bash scripts/verify-3609.sh r1`（vitest jsdom `render(` + `fireEvent` + `waitFor`，H5 路由 `/order?id=order-3609`） | `/orders/order-3609` 返回 `settlement.payable_shortfall=2500`、`refund_status=pending`；员工 `makeToken()` vs 顾客 `customerToken()` | mobile H5（jsdom shim 渲染验证） | 员工：可见「需补缴」与「¥25.00」+「待顾客补缴」，无 `shortfall-pay-cta` 且无「去补缴」；顾客：`shortfall-pay-cta` 文案「去补缴 ¥25.00」，点击后路由 `/payment` 且 query 含 `type=payment_shortfall&id=order-3609`；Naive 负例在员工上下文出现「去补缴」证明断言可判红 | `bash scripts/verify-3609.sh r1` → `docs/evidence/3609/R1-h5-order-detail.txt` |
| R2 weapp 订单详情结算状态区员工无「去补缴」按钮、保留金额与「待顾客补缴」提示；顾客保留按钮并触发支付页跳转（jsdom 真实 `render(` + `fireEvent` + Taro spy） | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx` | `bash scripts/verify-3609.sh r2`（vitest jsdom `render(` + `fireEvent` + `waitFor`，weapp `/weapp-order-detail?id=order-3609`） | 同一 `settlement.payable_shortfall=2500` 订单；员工 `makeToken()` vs 顾客 `customerToken()`；`Taro.redirectTo` spy | mobile weapp（jsdom shim 渲染验证） | 员工：可见「需补缴」与「¥25.00」+「待顾客补缴」，无 `shortfall-pay-cta` 且无「去补缴」；顾客：`shortfall-pay-cta` 文案「去补缴 ¥25.00」，点击后 `Taro.redirectTo` 调用 `/pages-weapp/payment/index?type=payment_shortfall&id=order-3609`；Naive 负例在 weapp 员工上下文出现「去补缴」证明断言可判红 | `bash scripts/verify-3609.sh r2` → `docs/evidence/3609/R2-weapp-order-detail.txt` |
| R3 变更源文件 ESLint + 订单详情/补缴 page-smoke 定向回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针（jsdom `render` + `fireEvent` 回归） | `scripts/verify-3609.sh`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx` | `bash scripts/verify-3609.sh r3`（Node 22：ESLint + 定向 vitest `render(`/`fireEvent` + `build:h5` + `build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5/weapp 构建与 mobile 回归 | 定向 vitest 集合（新 R1/R2 + `agreement-download-3427`、`agreement-download-weapp-3427`、`agreement-sign-3428`、`verify-warning-bar-pending-3105`、`damage-receipt-3602`、`shortfall-payment-param-3399`）exit 0；ESLint exit 0 且 `no-undef=0`；H5/weapp 构建 exit 0；weapp 产物 wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3609.sh r3` → `docs/evidence/3609/R3-regression-build.txt` |
| R4 核心 UI 文档同步修订（静态 grep 断言） | `docs/spec/ui/ui.md` | `bash scripts/verify-3609.sh r4`（`grep -F` 命中计数） | fix commit 后工作树 | docs（Markdown 静态断言） | ui.md §3.12 结算状态条目含「员工侧仅只读展示需补缴金额」与「不渲染顾客侧「去补缴」按钮」口径，并保留顾客侧「去补缴」→ 订单支付页说明 | `bash scripts/verify-3609.sh r4` → `docs/evidence/3609/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 H5 OrderDetail 员工/顾客及可证伪负例 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染 weapp OrderDetail 员工/顾客及可证伪负例 |
| R3 | render+command | 定向 vitest（`render`/`fireEvent` 回归）+ ESLint + H5/weapp 构建 + wxml 探针 |
| R4 | static | `docs/spec/ui/ui.md` 关键口径静态 grep 校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | H5 env；`/orders/order-3609` 返回 `status=returning`、`settlement={refund_status:'pending', payable_shortfall:2500, refund_method:'', cash_refundable:0, prepaid_refunded:0, gift_points_refunded:0}`；员工 `makeToken()`；顾客 `customerToken()`；Naive 负例为同文件内联修前形态 | `bash scripts/verify-3609.sh r1`（vitest `order-detail-shortfall-staff-3609.test.jsx -t OD3609-H5`） | `docs/evidence/3609/R1-h5-order-detail.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_STAFF_NO_CTA=1` `H5_STAFF_AMOUNT=1` `H5_STAFF_HINT=1` `H5_CUSTOMER_CTA=1` `H5_CUSTOMER_NAV=1` `H5_NEGATIVE_RED=1` `H5_VITEST_EXIT=0` | 员工仍渲染 `shortfall-pay-cta` 或 body 含「去补缴」 → `H5_STAFF_NO_CTA=0`；员工缺「需补缴」/金额 → `H5_STAFF_AMOUNT=0`；缺「待顾客补缴」→ `H5_STAFF_HINT=0`；顾客无 CTA → `H5_CUSTOMER_CTA=0`；顾客点击未落 `/payment?type=payment_shortfall&id=order-3609` → `H5_CUSTOMER_NAV=0`；Naive 未出现「去补缴」→ `H5_NEGATIVE_RED=0` |
| R2 | weapp env（`/weapp-order-detail?id=order-3609`）；同一 `settlement.payable_shortfall=2500` 订单；员工 `makeToken()`；顾客 `customerToken()`；`Taro.redirectTo` spy；Naive 负例为同文件内联修前形态 | `bash scripts/verify-3609.sh r2`（vitest `order-detail-shortfall-staff-3609.test.jsx -t OD3609-WEAPP`） | `docs/evidence/3609/R2-weapp-order-detail.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_STAFF_NO_CTA=1` `WEAPP_STAFF_AMOUNT=1` `WEAPP_STAFF_HINT=1` `WEAPP_CUSTOMER_CTA=1` `WEAPP_CUSTOMER_NAV=1` `WEAPP_NEGATIVE_RED=1` `WEAPP_VITEST_EXIT=0` | 员工仍渲染 `shortfall-pay-cta` 或 body 含「去补缴」 → `WEAPP_STAFF_NO_CTA=0`；员工缺「需补缴」/金额 → `WEAPP_STAFF_AMOUNT=0`；缺「待顾客补缴」→ `WEAPP_STAFF_HINT=0`；顾客无 CTA → `WEAPP_CUSTOMER_CTA=0`；顾客点击未调用 `Taro.redirectTo('/pages-weapp/payment/index?type=payment_shortfall&id=order-3609')` → `WEAPP_CUSTOMER_NAV=0`；Naive 未出现「去补缴」→ `WEAPP_NEGATIVE_RED=0` |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；变更源文件 ESLint；定向 vitest 集合（新测试 + 3427/3427-weapp/3428/3105/3602/3399）；fresh `dist-h5`/`dist-weapp` 构建与 wxml 探针 | `bash scripts/verify-3609.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3609/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一既有套件/新测试失败 → `MOBILE_VITEST_EXIT` 非 0；ESLint 失败或 `no-undef>0` → 对应 token 非 0；H5/weapp 构建失败 → 对应 token 非 0；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT>0`；跑全量 `npm run smoke`/`go test ./...` → P20 `E_LOCAL_FULL_SUITE` |
| R4 | 仓库内 `docs/spec/ui/ui.md` 真身文档 | `bash scripts/verify-3609.sh r4`（`grep -F` 命中计数，无网络无 DB） | `docs/evidence/3609/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_3609=1` | ui.md 缺「员工侧仅只读展示需补缴金额」或「不渲染顾客侧「去补缴」按钮」口径 → `DOC_UI_3609=0` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3609`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{H5_STAFF_NO_CTA, H5_STAFF_AMOUNT, H5_STAFF_HINT, H5_CUSTOMER_CTA, H5_CUSTOMER_NAV, H5_NEGATIVE_RED, H5_VITEST_EXIT}`；R2 `{WEAPP_STAFF_NO_CTA, WEAPP_STAFF_AMOUNT, WEAPP_STAFF_HINT, WEAPP_CUSTOMER_CTA, WEAPP_CUSTOMER_NAV, WEAPP_NEGATIVE_RED, WEAPP_VITEST_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{DOC_UI_3609}`。
- language：用户文案逐字断言（「去补缴 ¥25.00」「待顾客补缴」「需补缴」「¥25.00」「结算状态」）；员工渲染 body 不得含「去补缴」。
- derived values：H5/WEAPP/DOC 标志为布尔 1；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 断言 `[data-testid="shortfall-pay-cta"]` 顾客存在且为按钮形态，员工为 `null` 且 `[data-testid="shortfall-staff-hint"]` 存在文案「待顾客补缴」；R2 同样在 weapp `render(` 产物断言。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3609.sh r1` | `docs/evidence/3609/R1-h5-order-detail.txt` | `H5_STAFF_NO_CTA=1` `H5_STAFF_AMOUNT=1` `H5_STAFF_HINT=1` `H5_CUSTOMER_CTA=1` `H5_CUSTOMER_NAV=1` `H5_NEGATIVE_RED=1` `H5_VITEST_EXIT=0` | 同左 | 员工仍渲染 `shortfall-pay-cta` 或无金额/提示 `H5_STAFF_*=0`；顾客无 CTA 或点击未跳 `/payment?type=payment_shortfall&id=order-3609` `H5_CUSTOMER_*=0`；Naive 负例未出现去补缴 `H5_NEGATIVE_RED=0`；vitest 失败 `H5_VITEST_EXIT!=0` 即 FAIL | dev |
| R2 | `bash scripts/verify-3609.sh r2` | `docs/evidence/3609/R2-weapp-order-detail.txt` | `WEAPP_STAFF_NO_CTA=1` `WEAPP_STAFF_AMOUNT=1` `WEAPP_STAFF_HINT=1` `WEAPP_CUSTOMER_CTA=1` `WEAPP_CUSTOMER_NAV=1` `WEAPP_NEGATIVE_RED=1` `WEAPP_VITEST_EXIT=0` | 同左 | 员工仍渲染 `shortfall-pay-cta` 或无金额/提示 `WEAPP_STAFF_*=0`；顾客无 CTA 或点击未调用 `Taro.redirectTo('/pages-weapp/payment/index?type=payment_shortfall&id=order-3609')` `WEAPP_CUSTOMER_*=0`；Naive 负例未出现去补缴 `WEAPP_NEGATIVE_RED=0`；vitest 失败 `WEAPP_VITEST_EXIT!=0` 即 FAIL | dev |
| R3 | `bash scripts/verify-3609.sh r3` | `docs/evidence/3609/R3-regression-build.txt` | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | vitest 失败 `MOBILE_VITEST_EXIT!=0` 或 ESLint 失败 `MOBILE_ESLINT_EXIT!=0` 或 `no-undef>0` 或 H5/weapp 构建失败 `MOBILE_*_BUILD_EXIT!=0` 或 wxml 命中原生 HTML 标签 `WEAPP_RAW_HTML_COUNT>0` 即 FAIL | dev |
| R4 | `bash scripts/verify-3609.sh r4` | `docs/evidence/3609/R4-docs.txt` | `DOC_UI_3609=1` | 同左 | ui.md §3.12 未写入员工只读需补缴金额/不渲染去补缴按钮口径 `DOC_UI_3609=0` 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3609/R1-h5-order-detail.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3609/R2-weapp-order-detail.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3609/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3609/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 订单详情数据 = `GET /api/orders/:id` 响应中的 `settlement.payable_shortfall` / `refund_status`（只读消费，不改后端）；② 员工身份判定 = 两端现有 `isStaff`（JWT `oid`/`tid` 非空或 `role` 非空且非 `USER`，与 `frontend-mobile/src/utils/role.js::isStaffRole()` 同口径）；③ 结算状态区渲染 = `frontend-mobile/src/pages/OrderDetail.jsx:979-990` 与 weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:717-727`；④ 文档权威 = `docs/spec/ui/ui.md` §3.12（员工订单详情）/ §2.11（顾客订单详情）；⑤ 既有回归契约 = #3399（消息详情去补缴跳转键）与 #3602（订单详情定损确认框）page-smoke。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'shortfall-staff-hint\|shortfall-pay-cta' origin/develop -- frontend-mobile`（应 0 命中，确认无人先落地）；`git log -1 -- frontend-mobile/src/pages/OrderDetail.jsx frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx docs/spec/ui/ui.md`；若他人已改同区域，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go` 路由注册；两端 `OrderDetail` 既有调用 | 提供 `settlement.payable_shortfall` / `refund_status`（只读引用，不改） |
| `GET /api/orders/:id/logs` | `backend/main.go` 路由注册；两端 `OrderDetail` 既有分页日志调用 | 回归依赖（不改） |
| `GET /api/orders/:id/agreement` | `backend/main.go` 路由注册；两端 `OrderDetail` 既有协议卡片调用 | 回归依赖（不改） |

  `bash scripts/api-endpoint-check.sh --check`（上述三行端点文件）：`OK=3 UNKNOWN=0 TOTAL=3`。
- **工具预检**：页面 smoke 使用 vitest + jsdom shim（`@tarojs/components` → `src/taro-shim.js`），**盲区**：不执行真实微信 `Taro.redirectTo` 原生跳转与真实浏览器支付页；由 R1 断言 MemoryRouter 落点、R2 spy `Taro.redirectTo` 调用参数、R3 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针补充；真机体验/预生产复测不在本单范围。`select-checks.sh` 输出见头部；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块），记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。
- **数据初始化/执行顺序**：先 Core Update 文档（R4 可随后生成）→ 改 H5/weapp `OrderDetail.jsx` → 新增 page-smoke 测试 → 新增 `scripts/verify-3609.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3609.sh all` 生成 R1–R4 产物 → 生成 `docs/evidence/3609/evidence.json` 与 `pre-ready-3609.json`（`/work` 通过 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 员工身份门控沿用两端现有 `isStaff`（JWT claims），不新增角色判定；员工结算状态区保留「需补缴」金额行 + 只读「待顾客补缴」`Text`，不渲染 `shortfall-pay-cta` / 不含「去补缴」字样 | Architect（本计划锁定，依据 #3609 期望） | 已锁定：`shortfall-pay-cta` 仅 `!isStaff` 挂载，员工用 `shortfall-staff-hint` 文案「待顾客补缴」 | 无 |
| D2 顾客侧保持「去补缴 ¥xx」按钮与跳转目标不变：H5 `/payment?type=payment_shortfall&id=${orderId}`；weapp `Taro.redirectTo('/pages-weapp/payment/index?type=payment_shortfall&id=${id}')` | Architect（#3609 期望） | 已锁定：顾客正向断言与员工负向断言成对；不翻转 #3399 消息详情断言 | 无 |
| D3 按钮采用条件不挂载（`isStaff ? hint : button`）而非 `disabled`/`opacity`/`display:none`；员工 body 不得出现「去补缴」 | Architect | 已锁定：R1/R2 断言 `[data-testid="shortfall-pay-cta"]` 为 null 且文本不含「去补缴」 | 无 |
| D4 核心文档冲突处理：本计划 `[Core Update Required]`，先按 `## Core Update` 修订 `docs/spec/ui/ui.md` §3.12 再改代码；计划前置无外部依赖 | Architect | 已锁定，文档变更纳入 Files/矩阵 R4 | 无 |
| D5 不新增端点/不改后端/不建 migration；`docs/spec/api/api.md` 无需改动；`frontend-pc`、`StaffOrders` 列表页、消息详情、维修服务单补缴不在本单范围 | Architect | 已核对端点表 `OK=3 UNKNOWN=0 TOTAL=3` | 无 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG size:S` / `frontend` 为流程/规模/泛化标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤；已选并读取 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`api-path-check` | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不改后端（`backend/handlers/*.go`、后端订单响应 `settlement` 字段）、不改 API 路由/模型/DB/migration；`docs/spec/api/api.md` 不变。
- 不改 PC 管理后台 `frontend-pc/src/pages/OrderDetail.jsx`（本单为 H5 + weapp 移动端订单详情；PC 端结算区若存在独立按钮另立 Issue）。
- 不改员工订单列表 `/staff/orders`、消息详情（#3399）、维修服务单补缴、定损确认框与小票（#3602），不改变顾客支付页本身的员工阻断逻辑（#2964）。
- 不引入 H5↔weapp 新平台差异（两端同口径门控）；不修改 `docs/cases/h5-weapp-differences.md`（无新增平台差异，既有 A1-A33 不涉及本按钮角色门控）。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）。
- 不包含预生产真机复测/小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: S
- Basis: 2 个前端源码文件（H5 `OrderDetail.jsx` + weapp `OrderDetail.jsx`）+ 1 个新 page-smoke 测试 + 1 个证据 runner + 1 份文档；无后端/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx`
- `scripts/verify-3609.sh`

文档：

- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3609/plan.md`
- `docs/evidence/3609/R1-h5-order-detail.txt`
- `docs/evidence/3609/R2-weapp-order-detail.txt`
- `docs/evidence/3609/R3-regression-build.txt`
- `docs/evidence/3609/R4-docs.txt`
- `docs/evidence/3609/evidence.json`
- `docs/evidence/3609/pre-ready-3609.json`

*Model: DeepSeek V4.1 Flash 1214*

