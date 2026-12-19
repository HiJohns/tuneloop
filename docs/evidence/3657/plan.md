## Accepted Plan (Rev 1)

Issue: #3657 — [Bug][H5/weapp] 维修师查看维修服务详情仍渲染顾客「接受报价并支付/拒绝报价」按钮
Checks-Index: v1

Tags: bug, code:js, scope:mobile

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,code:js,frontend,code:cross-platform" --files "frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/src/utils/role.js,frontend-mobile/scripts/page-smoke/repair-service-detail-3657.test.jsx,scripts/verify-3657.sh,docs/evidence/3657/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` / `frontend` / `code:cross-platform` 为流程/规模/宽泛标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` → `## Core Documents` 及 `docs/spec/ui/ui.md` §3.25（L3594-3620）、`docs/spec/features.md`、`docs/spec/api/api.md` §7.15、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md` 相关段落。`ui.md` §3.25（#2297）已定义顾客面板与员工面板按 `isStaffView` 分工（`paid` 顾客寄出、`done_repair`/`shipping`/`pending_repair`/`repairing` 员工操作、顾客不显示员工面板）；本单是把 `pending_payment` / `pending_quote` / `adjust_pending` / `paid` / `closed` 补缴等顾客动作块按同一角色划分补齐，未与核心文档冲突；`README.md` 无维修服务角色相关描述，无需同步；`docs/cases/repair-service.md` 的 #2050「角色互斥」为历史背景（#2293/#2297 已引入员工详情面板），不在核心文档清单内且本单不改，故不触发 `[Core Update Required]`。

## 0. 现状与根因（只读核对，baseline `origin/develop` `b5ee3126e`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | `RepairServiceDetail.jsx` 的 `pending_payment` 卡片内，`quote_status === 'pending'` 无条件渲染「接受报价并支付」「拒绝报价」按钮，`quote_status === 'accepted'` 无条件渲染「去支付」按钮；二者均未受 `!isStaffView` 门控 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:644-676` | Issue #3657 直接现象；维修师/员工视角同样渲染顾客 CTA |
| F2 | 本文件 `isStaffView` 是本地自写 JWT 判定：`parseJWT(token)?.role` 非空且非 `USER`/空串，未复用共享 `isStaffRole`（#2050/#2962 口径：`oid`/`tid` 非空 **或** 角色非 `USER`/`GUEST`） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:109`、`frontend-mobile/src/utils/role.js:1-16` | 与 `MyRepairs.jsx:30` 的 `isStaffRole(token)` 不一致；遗留员工 token（`role=USER` 且 `oid`/`tid` 非空）会看到工作台列表却在本页看到顾客按钮 |
| F3 | 同类顾客侧动作块均缺 `!isStaffView` 门控：① `pending_quote && !technician_id`「选择维修师」选择器（含 `加载可选择的维修师` 与技师列表）；② `paid`「寄出乐器」物流表单（`确认寄出`）；③ `adjust_pending` 加价响应（`继续修理并补差价` / `拒绝加价...`）；④ `closed && pending_shortfall > 0`「去补缴」按钮；⑤ 拒绝报价弹层 `showDecline` | `frontend-mobile/src/pages/RepairServiceDetail.jsx:610-634, 681-705, 709-751, 779-794, 986-1013` | Issue 要求「同时检查其他顾客侧动作块是否也有类似缺失门控」；当前员工可看到并点击顾客动作，服务端会按 `rr.UserID == userID` 返回 40300，但 UI 误导且影响顾客/员工流程可达性 |
| F4 | 现有员工侧动作面板已按 `isStaffView` 门控（`pending_quote && technician_id` 报价表单、`shipping`/`pending_repair`/`repairing`/`done_repair` 可执行操作卡、`closed` 评价只读/待评价区分） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:636-642, 804-816, 897-975` | 修复只需补顾客侧门控与员工只读提示，不改变员工既有动作 |
| F5 | 后端顾客动作端点均做本人归属校验（`rr.UserID != middleware.GetUserID(ctx)` → 40300），员工无法越权执行 | `backend/handlers/repair_service.go:1115-1160, 1225-1255, 1572-1640, 1902-1930`；路由 `backend/main.go:854-863` | 后端鉴权是权威，无需改后端；本单为前端显示/可达性缺陷 |
| F6 | 页面是 H5 与 weapp 共用同一 `.jsx`；weapp 薄壳 `pages-weapp/repair-service-detail/index.tsx` 直接转出该组件，`detail` 数据来自 `GET /api/user/repair-services/:id` | `frontend-mobile/src/pages-weapp/repair-service-detail/index.tsx:1-6`、`frontend-mobile/src/pages/repair-service-detail/index.tsx:1`、`frontend-mobile/src/App-H5.jsx:319`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:120-135` | 单点修复双端生效；仅使用 Taro 组件，无新增原生 HTML |
| F7 | 现有 page-smoke 测试 `repair-service-adjust-3622.test.jsx` 只以顾客 token 渲染 `RepairServiceDetail` 的 `adjust_pending` 卡片；无员工视角 `pending_payment`/`paid`/`pending_quote`/`closed` 补缴的渲染与负例测试 | `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx:150-260` | 测试盲区导致无门控代码落库；本单补 `repair-service-detail-3657.test.jsx` |
| F8 | `docs/spec/ui/ui.md` §3.25（#2293/#2297）已规定员工/顾客面板分工；`docs/spec/api/api.md` §7.15 路由与实现一致；本单不改接口/模型/迁移 | `docs/spec/ui/ui.md:3613-3620`、`docs/spec/api/api.md` §7.15 | 无需 Core Update、无需数据库迁移 |

## 1. 实现设计（实现前锁定）

### 1.1 角色判定统一（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

- 从 `../utils/role` 引入共享 `isStaffRole`；移除本文件未再使用的 `parseJWT` 导入（`frontend-mobile/src/platform/init` 若仅此处使用则删除该 import；保留 `getToken` 用于 `isStaffRole(getToken())`）。
- 页面内保留变量名 `isStaffView = isStaffRole(getToken())`（避免大范围重命名；语义与 `MyRepairs.jsx` 的 `isStaff` 一致）。纯顾客（`role=USER` 且无 `oid`/`tid`）仍为 `false`；员工/维修师与遗留 `role=USER + oid/tid` 为 `true`。
- 不改 `frontend-mobile/src/utils/role.js`（共享谓词已存在且单一 owner）。

### 1.2 顾客侧动作块门控（同一文件，H5 + weapp 共享 `.jsx`）

所有顾客 CTA 仅在 `!isStaffView` 时进入 DOM（不是 `opacity`/`display` 隐藏）；员工视角提供只读状态卡/提示，不渲染任何会触发顾客动作的 Button/Input 表单项：

1. **选择维修师（`pending_quote && !rr.technician_id`）**
   - 顾客 `!isStaffView`：保留现有「选择维修师」卡（`加载可选择的维修师` / 技师列表 / `selectTechnician`）不变。
   - 员工 `isStaffView`：不渲染选择器/技师列表/加载按钮；渲染只读卡，标题「等待顾客选择维修师」，提示「顾客尚未选择维修师，暂无可执行操作。」
2. **待支付（`pending_payment`）**
   - 卡片保留标题「待支付」与「合计应付」金额（双端只读可见）。
   - 顾客 `!isStaffView`：`quote_status === 'pending'` 保留「接受报价并支付 ¥X」+「拒绝报价」；`quote_status === 'accepted'` 保留「去支付 ¥X」；拒绝报价弹层保持 `!isStaffView && showDecline` 门控，行为不变。
   - 员工 `isStaffView`：**不渲染**「接受报价并支付」「拒绝报价」「去支付」任何按钮；`quote_status === 'pending'` 显示只读提示「已报价，等待顾客确认报价并支付」；`quote_status === 'accepted'` 显示只读提示「顾客已接受报价，等待顾客支付」。
3. **寄出乐器（`paid`）**
   - 顾客 `!isStaffView`：保留现有「寄出乐器」卡（收件地址/维修师/编码/物流公司/物流单号/确认寄出）不变。
   - 员工 `isStaffView`：不渲染顾客物流表单与「确认寄出」；渲染只读卡标题「等待顾客寄出」，提示「顾客已支付，等待顾客填写物流信息并寄出乐器。」
4. **加价响应（`adjust_pending`）**
   - 顾客 `!isStaffView`：保留现有加价信息与「继续修理并补差价 ¥X」「拒绝加价...」按钮及 `adjustAccept`/`adjustDecline` 行为不变。
   - 员工 `isStaffView`：保留加价类型/说明/金额/后果只读信息，**不渲染**两个响应按钮；追加只读提示「等待顾客确认加价」。
5. **待补缴（`closed && detail.payments && pending_shortfall_cents > 0`）**
   - 顾客 `!isStaffView`：保留「去补缴 ¥X」按钮与 `nav('/payment?type=repair_service&id=' + orderId)` 行为不变。
   - 员工 `isStaffView`：保留补缴金额与说明只读展示，**不渲染**「去补缴」按钮；追加只读提示「等待顾客补缴」。
6. **拒绝报价弹层**：渲染条件改为 `!isStaffView && showDecline`，员工视角永不出现顾客拒绝理由弹层。
7. **员工既有面板不变**：`isStaffView && pending_quote && technician_id` 的「维修师报价」（`RepairServiceQuoteForm`）、`isStaffView && ['shipping','pending_repair','repairing','done_repair']` 的「可执行操作」、`closed` 的员工「待顾客评价」/顾客评价只读、`closed` 顾客评价表单（`(!isStaffView || detail.review)`）保持现有逻辑（仅角色判定改走 `isStaffRole`）。
8. **不改** `accepted`/`pending_payment` 之外的接口调用、`pending_payment` 顾客支付跳转参数（weapp `order_id`、H5 `id`，#3399）以及任何后端 handler。

### 1.3 测试与证据

- 新增 `frontend-mobile/scripts/page-smoke/repair-service-detail-3657.test.jsx`（vitest + jsdom + `@testing-library/react`：真实 `render(` + `fireEvent` + `waitFor` + `screen`；stub `globalThis.fetch` 按 `GET /api/user/repair-services/:id` 返回夹具并捕获 `POST /api/user/repair-services/:id/accept` 等顾客动作；`dialog.alert` spy）：
  - token 构造：员工 token（`role: 'STAFF'`, `oid: 'org-1'`, `tid: 'tenant-1'`）、顾客 token（复用 `customerToken()`，`role: 'USER'` 无 `oid`/`tid`）、遗留员工 token（`role: 'USER'`, `oid: 'org-1'`, `tid: 'tenant-1'`）写入 `localStorage.token`。
  - 用例 A（Issue 直接场景）：员工渲染 `pending_payment + quote_status='pending'` → DOM 含「待支付」「合计应付」与员工只读提示「已报价，等待顾客确认报价并支付」；不含「接受报价并支付」「拒绝报价」「去支付」任何按钮（`screen.queryByText(...)===null`）；捕获无顾客动作请求。
  - 用例 B：员工 `pending_payment + quote_status='accepted'` → 显示「顾客已接受报价，等待顾客支付」，不含「去支付」。
  - 用例 C：顾客 `pending_payment + quote_status='pending'` → 显示「接受报价并支付 ¥280.00」「拒绝报价」；`fireEvent.click`「接受报价并支付」→ fetch 收到 `POST .../accept`（路径含 `/user/repair-services/<id>/accept`）且成功后刷新详情；顾客 `accepted` 分支仍显示「去支付」（weapp/H5 分支逻辑不改；jsdom 走 H5 提示）。
  - 用例 D（同类块，员工负例 + 顾客正例）：`pending_quote && !technician_id` 员工无「选择维修师」「加载可选择的维修师」/「选择」，顾客有；`paid` 员工无「寄出乐器」「确认寄出」/输入框，顾客有；`adjust_pending` 员工无「继续修理并补差价」「拒绝加价...」/「不继续增项...」，顾客有；`closed + pending_shortfall_cents>0` 员工无「去补缴」，顾客有。
  - 用例 E：遗留员工 token（`role=USER, oid/tid` 非空）在 `pending_payment` 仍按员工处理（无顾客按钮，有只读提示），锁定共享 `isStaffRole` 口径。
  - 可证伪负例：同文件内联 `NaiveUngatedPaymentCard`（复刻修复前仅 `rr.status==='pending_payment' && rr.quote_status==='pending'` 就渲染顾客双按钮的片段，无 `!isStaffView`）在新的渲染断言下被检出「员工 DOM 出现接受报价并支付」，证明该断言可捕获回退；同时员工用例的 `queryByText` 为空即直接负例。
  - 所有关键判定通过 `process.stdout.write` 输出合同 token（见 Evidence Contract R1）。
- 新增 `scripts/verify-3657.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3657`；末行 `verify_lib_finish 3657`；`dirty` 排除 `docs/evidence/3657` 与 `tmp`；支持 `r1`、`r2`、`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3657/R*.txt`；基础设施缺失 exit 2 不得 PASS）：
  - `r1`：Node 22（nvm v22.* 优先）执行 `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-detail-3657.test.jsx`，收集/校验 R1 token 写 `docs/evidence/3657/R1-repair-detail-role-gate.txt`。
  - `r2`：Node 22 变更源文件 `npx eslint src/pages/RepairServiceDetail.jsx`（统计 `no-undef`）；定向回归 vitest `repair-service-detail-3657.test.jsx` + `repair-service-adjust-3622.test.jsx` + `payment-repair-success-3405.test.jsx`（若该文件存在；不存在则仅跑前两者并记录）；fresh `npm run build:h5`、`npm run build:weapp`；wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数必须 0；写 `docs/evidence/3657/R2-mobile-build-regression.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3657/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3657/pre-ready-3657.json`。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 维修师在 H5 /my-repairs 进入 `4A4100` 维修服务详情，`pending_payment + quote_status=pending` 显示顾客「接受报价并支付 / 拒绝报价」按钮 | 员工/维修师 token 打开 `/repair-service-detail?order_id=...`（工单 `pending_payment`） | `pending_payment` 卡片 `rr.quote_status === 'pending'` 分支未加 `!isStaffView` 门控 | 既有 `repair-service-adjust-3622.test.jsx` 只用顾客 token；无员工 `pending_payment` 用例 | `pending_payment + quote_status=accepted` 的「去支付」同卡同样无条件渲染 | `RepairServiceDetail.jsx` 顾客按钮加 `!isStaffView`，员工显示只读提示 | R1 用例 A/B 员工渲染无按钮且有提示；用例 C 顾客仍见双按钮并能 POST accept；负例 Naive 片段可判红 | `scripts/verify-3657.sh` 渲染 token + 角色矩阵 page-smoke 回归 |
| 员工视角 `pending_payment + quote_status=accepted` 出现「去支付」按钮 | 顾客已接受未支付，员工打开详情 | 同上，`rr.quote_status === 'accepted'` 未门控 | 无员工已接受未支付用例 | H5 提示「请在微信小程序内完成支付」对员工同样误导 | 同卡 `!isStaffView` 分支 + 只读提示「顾客已接受报价，等待顾客支付」 | R1 用例 B：员工无「去支付」且有等待支付提示 | 同一条件分支统一包 `!isStaffView`；用例 A/B 成对断言 |
| 员工在 `pending_quote` 未指派技师时看到「选择维修师」及技师列表/加载按钮 | 员工查看顾客待选技师维修单 | `pending_quote && !rr.technician_id` 分支为顾客操作，缺角色门控 | 无员工 `pending_quote` 未指派渲染用例 | `pending_quote && technician_id` 已有员工报价面板，未指派分支遗漏 | 同文件 `!isStaffView` 条件 + 员工只读「等待顾客选择维修师」 | R1 用例 D：员工无「选择维修师」/「加载可选择的维修师」，顾客可见选择器 | Issue 范围「其他顾客侧动作块」逐块审计；R1 同时覆盖员工负例与顾客正例 |
| 员工在 `paid` 状态看到顾客「寄出乐器」表单并可填写物流单号点「确认寄出」 | 顾客已支付待寄出，员工打开详情 | `rr.status === 'paid'` 卡片未按角色拆分 | 无员工 `paid` 渲染用例；UI spec 只写顾客显示寄出 | 员工侧物流面板在 `done_repair` 已按 `isStaffView` 门控，顾客寄出块遗漏 | `paid` 顾客表单包 `!isStaffView`，员工只读卡「等待顾客寄出」 | R1 用例 D：员工无「寄出乐器」/「确认寄出」，顾客有 | 顾客/员工面板按状态成对门控；R1 覆盖 `paid` 双向 |
| 员工在 `adjust_pending` 看到顾客「继续修理并补差价 / 拒绝加价」响应按钮 | 维修师发起加价后员工打开详情 | `adjust_pending` 卡片未按角色拆分按钮 | `#3622` 测试只覆盖顾客 token 的 `adjust_pending` | `closed + pending_shortfall` 顾客「去补缴」按钮同样无门控 | `adjust_pending` 按钮包 `!isStaffView`，保留只读加价信息 +「等待顾客确认加价」；`closed` 补缴按钮同样门控 | R1 用例 D：员工无响应按钮/有提示，顾客按钮与 `adjustDecline` 回归保持绿（既有 #3622 用例） | 同一文件所有顾客动作按钮统一角色门控；R1 + R2 既有 #3622 回归 |
| 员工在 `closed` 有待补缴时看到「去补缴」按钮 | 结算后有 `pending_shortfall_cents > 0` 且员工打开详情 | 补缴卡片未区分顾客/员工 | 无员工补缴渲染用例 | 同文件其它顾客支付/动作块 | 卡片保留金额只读，按钮仅 `!isStaffView`，员工显示「等待顾客补缴」 | R1 用例 D：员工无「去补缴」，顾客有 | 顾客支付入口统一 `!isStaffView`；R1 覆盖 |
| 遗留员工 token（`role=USER` 且 `oid`/`tid` 非空）在 `/my-repairs` 被视为员工，但详情页本地判定按 `role` 判为顾客，出现顾客按钮 | 老登录态或切换组织后的 JWT | 本文件自写 `isStaffView` 未复用 `utils/role.js::isStaffRole`（#2050 统一口径） | 无 `role=USER + oid/tid` 渲染用例；`MyRepairs` 与详情页判定分裂 | `Cart`/`Checkout`/`Payment`/`MyRepairs` 等已统一 `isStaffRole` | 改用共享 `isStaffRole(getToken())`，删除本地 `parseJWT` 判定 | R1 用例 E：遗留员工 token 在 `pending_payment` 不渲染顾客按钮且有只读提示 | 单一角色谓词 `utils/role.js`；R1 锁定遗留 token 形态 |
| 修复只在 H5 生效或引入 weapp 不渲染控件（原生 HTML 标签） | 共享 `.jsx` 改动后构建 weapp | 可能误加原生 HTML（如 `<div>/<button>`）或分端复制逻辑 | 既有单测不跑 weapp 产物探针 | 同文件历史上曾出现 H5/weapp 分叉风险 | 只用 Taro `View/Text/Button/Input/Textarea`；共享单一 `.jsx`；R2 生成 weapp 并扫 wxml | R2：`build:h5`、`build:weapp` exit 0 且 `WEAPP_RAW_HTML_COUNT=0`；ESLint `no-undef=0` | R2 双端构建 + wxml 原生 HTML 探针（每单必跑） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 顾客动作块角色门控：`pending_payment`（pending/accepted）、`pending_quote` 选技师、`paid` 寄出、`adjust_pending` 加价响应、`closed` 补缴、拒绝弹层仅在顾客视角渲染；员工只读提示；遗留员工 token 走共享 `isStaffRole`；可证伪负例 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-3657.test.jsx` | `bash scripts/verify-3657.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 渲染 `RepairServiceDetail`，stub fetch 拦截 `GET /api/user/repair-services/:id` 与 `POST /api/user/repair-services/:id/accept`） | 员工（`role=STAFF, oid/tid`）/ 顾客（`role=USER` 无 oid/tid）/ 遗留员工（`role=USER, oid/tid`）三类 token；状态矩阵 `pending_payment` pending/accepted、`pending_quote` 未指派、`paid`、`adjust_pending`、`closed` 补缴 | mobile H5 + weapp 共享 JSX（jsdom 渲染；同一 `.jsx` 供两端） | 员工 `pending_payment` pending 无「接受报价并支付」「拒绝报价」且显示「已报价，等待顾客确认报价并支付」；accepted 无「去支付」且显示等待支付提示；员工 `pending_quote` 无选技师/加载按钮；`paid` 无「寄出乐器」/「确认寄出」；`adjust_pending` 无加价响应按钮且显示「等待顾客确认加价」；补缴无「去补缴」且显示「等待顾客补缴」；顾客各状态保留原 CTA 且点击接受报价发出 `POST /api/user/repair-services/:id/accept`；遗留员工 token 同样隐藏顾客 CTA；Naive 未门控负例被判红 | `bash scripts/verify-3657.sh r1` → `docs/evidence/3657/R1-repair-detail-role-gate.txt` |
| R2 回归与双端构建：变更文件 ESLint（`no-undef=0`）+ 定向渲染回归（新测试 + #3622 加价详情测试 + 维修支付成功测试）+ fresh `build:h5` + fresh `build:weapp` + wxml 原生 HTML 探针 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-3657.test.jsx`、`scripts/verify-3657.sh` | `bash scripts/verify-3657.sh r2`（Node 22：`npx eslint src/pages/RepairServiceDetail.jsx` + `npx vitest run` 定向三测试 + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | mobile H5 + weapp 构建产物 | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`；负例：任一 ESLint/vitest/构建非 0、`no-undef>0`、weapp wxml（排除 `base.wxml`）含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 任一标签即 FAIL | `bash scripts/verify-3657.sh r2` → `docs/evidence/3657/R2-mobile-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `@testing-library/react` 断言员工/顾客/遗留员工各状态 DOM 与请求行为 + 可证伪负例 |
| R2 | render+command | 定向 vitest `render(` 回归 + ESLint 变更文件 + H5/weapp fresh 构建 + wxml 原生 HTML 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `RepairServiceDetail` 夹具：`pending_payment`（`quote_status=pending/accepted`、`quote_total` 28000）、`pending_quote` 未指派技师、`paid`、`adjust_pending`、`closed + pending_shortfall_cents=8000`；三类 token（员工 STAFF+oid/tid、顾客 USER 无 oid/tid、遗留员工 USER+oid/tid）；fetch stub 捕获 `GET /api/user/repair-services/:id` 与 `POST /api/user/repair-services/:id/accept`；内联 Naive 未门控片段负例 | `render(` `RepairServiceDetail`（MemoryRouter `/repair-service-detail?order_id=...`）+ `fireEvent.click` 顾客接受报价（runner `bash scripts/verify-3657.sh r1`） | `docs/evidence/3657/R1-repair-detail-role-gate.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix> # commit=<sha> # dirty=false`；末行 `RESULT: PASS`；`DETAIL_TEST_EXIT=0` `STAFF_PENDING_PAYMENT_NO_CTA=1` `STAFF_PENDING_PAYMENT_HINT=1` `STAFF_ACCEPTED_PAYMENT_NO_CTA=1` `CUSTOMER_PENDING_PAYMENT_CTA=1` `CUSTOMER_ACCEPT_POST=1` `STAFF_PENDING_QUOTE_NO_SELECTOR=1` `CUSTOMER_SELECT_TECH_VISIBLE=1` `STAFF_PAID_NO_SHIP=1` `CUSTOMER_SHIP_FORM=1` `STAFF_ADJUST_NO_DECISION=1` `CUSTOMER_ADJUST_DECISION=1` `STAFF_SHORTFALL_NO_PAY=1` `CUSTOMER_SHORTFALL_PAY=1` `LEGACY_STAFF_GATE=1` `NEGATIVE_UNGATED_RED=1` | 员工 `pending_payment` DOM 仍能查到「接受报价并支付」或「拒绝报价」或「去支付」；员工 `paid`/`adjust_pending`/`closed` 仍渲染顾客按钮/表单；顾客视角按钮消失或点接受未发 `POST`；遗留员工 token 仍显示顾客按钮；Naive 未门控负例未判红；vitest 非 0；任一 token 不符 |
| R2 | fix commit 后干净工作树；Node 22；变更源文件 `RepairServiceDetail.jsx`；新渲染测试 + `repair-service-adjust-3622.test.jsx` + `payment-repair-success-3405.test.jsx`（存在时）；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3657.sh r2`（Node 22 ESLint + vitest `render(` 定向回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3657/R2-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` 作为行级命令（由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3657`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 16 个 token；R2 6 个 token）。
- ID set：R1 tokens = `DETAIL_TEST_EXIT`、`STAFF_PENDING_PAYMENT_NO_CTA`、`STAFF_PENDING_PAYMENT_HINT`、`STAFF_ACCEPTED_PAYMENT_NO_CTA`、`CUSTOMER_PENDING_PAYMENT_CTA`、`CUSTOMER_ACCEPT_POST`、`STAFF_PENDING_QUOTE_NO_SELECTOR`、`CUSTOMER_SELECT_TECH_VISIBLE`、`STAFF_PAID_NO_SHIP`、`CUSTOMER_SHIP_FORM`、`STAFF_ADJUST_NO_DECISION`、`CUSTOMER_ADJUST_DECISION`、`STAFF_SHORTFALL_NO_PAY`、`CUSTOMER_SHORTFALL_PAY`、`LEGACY_STAFF_GATE`、`NEGATIVE_UNGATED_RED`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`。
- language：用户文案中文逐字断言「接受报价并支付」「拒绝报价」「去支付」「选择维修师」「加载可选择的维修师」「寄出乐器」「确认寄出」「继续修理并补差价」「等待顾客确认加价」「去补缴」「已报价，等待顾客确认报价并支付」「顾客已接受报价，等待顾客支付」「等待顾客选择维修师」「等待顾客寄出」「等待顾客补缴」。
- derived values：`quoteTotal = (quote_repair_cents 20000) + (quote_material_cents 0) + (quote_logistics_cents 8000) = 28000` 渲染为 `¥280.00`；布尔 token 为 1/0；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：员工视角无顾客 CTA 与顾客视角有 CTA 为成对正负断言；`pending_payment` 卡片仍保留「待支付」「合计应付」；员工只读提示出现在同卡。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3657` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3657.sh r1` | `docs/evidence/3657/R1-repair-detail-role-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DETAIL_TEST_EXIT=0` `STAFF_PENDING_PAYMENT_NO_CTA=1` `STAFF_PENDING_PAYMENT_HINT=1` `STAFF_ACCEPTED_PAYMENT_NO_CTA=1` `CUSTOMER_PENDING_PAYMENT_CTA=1` `CUSTOMER_ACCEPT_POST=1` `STAFF_PENDING_QUOTE_NO_SELECTOR=1` `CUSTOMER_SELECT_TECH_VISIBLE=1` `STAFF_PAID_NO_SHIP=1` `CUSTOMER_SHIP_FORM=1` `STAFF_ADJUST_NO_DECISION=1` `CUSTOMER_ADJUST_DECISION=1` `STAFF_SHORTFALL_NO_PAY=1` `CUSTOMER_SHORTFALL_PAY=1` `LEGACY_STAFF_GATE=1` `NEGATIVE_UNGATED_RED=1` | 同左 | 员工 `pending_payment` 仍出现「接受报价并支付」/「拒绝报价」/「去支付」；员工 `pending_quote`/`paid`/`adjust_pending`/`closed` 仍显示顾客控件；顾客 CTA 被误隐藏或接受报价未发 POST；遗留员工 token 仍显示顾客按钮；Naive 负例不红；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3657.sh r2` | `docs/evidence/3657/R2-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/vitest/构建非 0；ESLint `no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 作为行级命令 → 不允许（由批次 gate 承担） | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3657/R1-repair-detail-role-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3657/R2-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 页面实现 = `frontend-mobile/src/pages/RepairServiceDetail.jsx`（当前 `origin/develop:109, 610-676, 681-751, 779-794, 897-975, 986-1013`）；② 角色谓词 = `frontend-mobile/src/utils/role.js::isStaffRole`（#2050/#2962 口径，`MyRepairs.jsx:30` 等已复用）；③ 后端鉴权 = `backend/handlers/repair_service.go`（`AcceptQuote` / `DeclineQuote` / `Ship` / `AdjustAccept` / `AdjustDecline` 均按 `rr.UserID == middleware.GetUserID(ctx)` 校验，员工调用返回 40300）；④ 路由注册 = `backend/main.go:854-863`（`userOptionalAuth` 组），无新增/修改端点；⑤ 端到端入口 = `frontend-mobile/src/App-H5.jsx:319`（H5 `/repair-service-detail`）与 `frontend-mobile/src/pages-weapp/repair-service-detail/index.tsx:1-6`（weapp 共用同一 `.jsx`）；⑥ UI 契约 = `docs/spec/ui/ui.md` §3.25 L3613-3620；⑦ 既有测试模式 = `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`（`render(` + `fireEvent` + fetch stub + `process.stdout.write` token）；⑧ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-mobile/src/pages/RepairServiceDetail.jsx`；`git grep -n 'isStaffRole\|isStaffView' origin/develop -- frontend-mobile/src/pages/RepairServiceDetail.jsx`；若同区域已被他人改动或 `RepairServiceDetail.jsx` 与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` §3.25 已写 #2297 顾客/员工面板分工（paid 顾客寄出、shipping/pending_repair/repairing/done_repair 员工操作、顾客不显示员工面板），与本单一致；未发现核心文档与本单目标冲突，无需 Core Update；`docs/cases/repair-service.md` 的 #2050 角色互斥历史说明非核心文档且不在本单范围；不修改 `docs/cases/h5-weapp-differences.md`（同一共享 `.jsx`，无新增跨端差异）。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点，仅被门控的顾客动作仍调用既有端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`repairServiceHandler.Get` | 详情夹具加载（顾客本人或员工可见；驱动状态渲染） |
| `POST /api/user/repair-services/:id/accept` | `backend/main.go:858`；`repairServiceHandler.AcceptQuote` | 顾客「接受报价并支付」；员工 DOM 不渲染该按钮 |
| `POST /api/user/repair-services/:id/quote/decline` | `backend/main.go:859`；`repairServiceHandler.DeclineQuote` | 顾客「拒绝报价」及拒绝弹层；员工 DOM 不渲染按钮/弹层 |
| `POST /api/user/repair-services/:id/ship` | `backend/main.go:860`；`repairServiceHandler.Ship` | 顾客「确认寄出」；员工 `paid` 仅只读提示 |
| `POST /api/user/repair-services/:id/adjust/accept` | `backend/main.go:861`；`repairServiceHandler.AdjustAccept` | 顾客加价接受；员工 `adjust_pending` 仅只读信息 |
| `POST /api/user/repair-services/:id/adjust/decline` | `backend/main.go:862`；`repairServiceHandler.AdjustDecline` | 顾客加价拒绝；员工 `adjust_pending` 仅只读信息 |
| `POST /api/user/repair-services/:id/select-technician` | `backend/main.go:857`；`repairServiceHandler.SelectTechnician` | 顾客「选择维修师」；员工 `pending_quote` 仅只读提示 |
| `POST /api/user/repair-services/:id/review` | `backend/main.go:863`；`repairServiceHandler.Review` | 顾客评价（保持不变，既有门控已区分员工只读） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3657/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划与 Issue body 的端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 渲染不执行真实微信原生渲染/真机 WebView；R1 用真实 `render(`/`fireEvent` 验证共享 JSX 的 DOM 可见性与请求调用，R2 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/H5 浏览器复测归 accept 后人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序**：改 `RepairServiceDetail.jsx`（统一 `isStaffRole` + 顾客 CTA 门控 + 员工只读提示）→ 新增 page-smoke 测试 `repair-service-detail-3657.test.jsx` → 新增 `scripts/verify-3657.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3657.sh all` 生成 R1/R2 产物 → 生成 `docs/evidence/3657/evidence.json` 与 `docs/evidence/3657/pre-ready-3657.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 员工 `pending_payment` 展示：保留「待支付」「合计应付」只读信息；`quote_status=pending` 显示「已报价，等待顾客确认报价并支付」；`quote_status=accepted` 显示「顾客已接受报价，等待顾客支付」；不渲染任何顾客按钮 | Architect（依据 Issue「等顾客付款提示/只读摘要」与 UI 规格角色分工） | 已锁定：R1 `STAFF_PENDING_PAYMENT_HINT=1`、`STAFF_PENDING_PAYMENT_NO_CTA=1`、`STAFF_ACCEPTED_PAYMENT_NO_CTA=1` | 无 |
| D2 同类顾客动作块全部按 `!isStaffView` 门控并给员工只读提示：`pending_quote` 未指派（等待顾客选择维修师）、`paid`（等待顾客寄出）、`adjust_pending`（等待顾客确认加价）、`closed` 补缴（等待顾客补缴）、拒绝弹层 `!isStaffView && showDecline` | Architect（依据 Issue「同时检查其他顾客侧动作块是否也有类似缺失门控」与前端流程可达性审计） | 已锁定：R1 用例 D 逐块正负断言（员工无控件；顾客保留原控件） | 无 |
| D3 角色判定统一：`RepairServiceDetail` 改用 `utils/role.js::isStaffRole(getToken())`，删除本地 `parseJWT` 判定；不改 `role.js` 语义；不改后端鉴权（后端 `rr.UserID` 校验已是权威） | Architect（依据 #2050/#2962 单一角色谓词与 `MyRepairs` 一致性） | 已锁定：R1 用例 E `LEGACY_STAFF_GATE=1`；纯顾客仍为 false | 无 |
| D4 顾客视角行为不回归：`pending_quote` 选技师、`pending_payment` 接受报价并支付/拒绝报价/去支付、`paid` 寄出表单、`adjust_pending` 加价响应、`closed` 补缴按钮与 `r1` POST 捕获保持原逻辑与文案 | Architect（依据 Issue「顾客视角：保留…」） | 已锁定：R1 用例 C/D 顾客正例 + R2 既有 `repair-service-adjust-3622.test.jsx` 回归 | 无 |
| D5 双端共享：仅改 `frontend-mobile/src/pages/RepairServiceDetail.jsx`（H5 `/repair-service-detail` 与 weapp 薄壳共用），所有新增 UI 仅用 Taro `View/Text`（含现有 `Button/Input/Textarea`），无原生 HTML；不修改 weapp 薄壳/路由/`app.config.ts` | Architect（依据仓库跨端硬规则 #1989/前端流程可达性审计） | 已锁定：R2 `MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | 无 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` / `frontend` / `code:cross-platform` 为流程/规模/宽泛标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：不改后端/模型/迁移/端点；不新增页面/路由/薄壳；不改 PC 前端；不修改核心文档与 `docs/cases/h5-weapp-differences.md`；不运行全量 `npm run smoke`/`go test ./...` 作为行级证据（由批次 gate 承担）；不执行预生产发布或真机人工验收（accept 后人工清单另行） | Architect（依据 Issue 与最小修复范围） | 已锁定：Out of Scope 逐项列出；R2 仅定向回归 + 双端构建 | 无 |

## Out of Scope

- 不修改后端 handler / 模型 / 数据库迁移 / API 路由（后端本人归属校验已是权威；`GET /api/user/repair-services/:id` 与各顾客动作端点的契约不变）。
- 不修改 `frontend-mobile/src/utils/role.js` 的 `isStaffRole` 定义，不改 `MyRepairs.jsx`、`TechRepairSections.jsx`、`RepairServiceQuoteForm.jsx`、`RepairServiceAdjustForm.jsx`。
- 不修改 `pending_quote && technician_id` 的维修师报价面板、`shipping`/`pending_repair`/`repairing`/`done_repair` 员工「可执行操作」卡、`closed` 评价只读/待顾客评价逻辑（除角色谓词改为共享 `isStaffRole` 外行为不变）。
- 不新增/修改路由、页面、weapp 薄壳、`app.config.ts`；不改 PC 前端；不新增平台专属或本机专属文件。
- 不修改核心文档（`docs/spec/ui/ui.md` 等已与目标一致）与 `docs/cases/h5-weapp-differences.md`（同一共享 `.jsx`，无新增可接受差异）；`docs/cases/repair-service.md` 历史 #2050 角色互斥说明不在本单范围。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）；不执行预生产部署、真机/H5 人工浏览器复测（部署侧人工验收另走 accept 后清单）；不修改既有无关测试断言（`repair-service-adjust-3622.test.jsx` 仅作为回归运行，不改内容）。

### Workload

- Size: S
- Basis: 单文件前端修复（`RepairServiceDetail.jsx`：共享 `isStaffRole` + 5 处顾客 CTA 门控 + 拒绝弹层门控 + 员工只读提示）+ 1 个新 page-smoke 渲染测试 + 1 个证据 runner（2 行合同：render 与 ESLint/定向回归/双端构建）+ 2 个证据产物 + plan/evidence/pre-ready 文件；无后端、无迁移、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-3657.test.jsx`
- `scripts/verify-3657.sh`

证据产物：

- `docs/evidence/3657/plan.md`
- `docs/evidence/3657/R1-repair-detail-role-gate.txt`
- `docs/evidence/3657/R2-mobile-build-regression.txt`
- `docs/evidence/3657/evidence.json`
- `docs/evidence/3657/pre-ready-3657.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

