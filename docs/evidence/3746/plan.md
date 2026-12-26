## Accepted Plan (Rev 1)

Issue: #3746 — [Sub-task of #3711] PC 订单详情四段式分账展示与收支分列改版
Checks-Index: v1
Tags: code:js, ui, frontend, status:todo

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:js,ui,frontend,status:todo" --files "frontend-pc/src/utils/settlementPresentation.js,frontend-pc/tests/settlementPresentation-3746.test.mjs,frontend-pc/src/pages/OrderDetail.jsx,frontend-pc/tests/orderDetail-3515.test.mjs,scripts/verify-3746-ui.mjs,scripts/verify-3746.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG status:todo`（流程/框架标签，登记于 Decision Lock D13，不静默忽略）。
> * `WARN:CHECK_CAP dropped=frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：`frontend-ui-interaction-check`/`render-smoke-check`/`frontend-diag` 由 R2/R3 真实 DOM 渲染断言承担；`i18n-scan` 不新增页面文案映射以外的硬编码诊断；`presentation-contract` 由本单 `settlementPresentation.js` PC 单一 owner 承担且仅消费 #3709/#3710 后端字段，不复制移动端模块；`ux-walkthrough` 由 R3 组合回归承担；`api-path-check` 本单不新增/不改端点；`contract-check`/`external-api-check` 无后端契约/外部 API 变更；`rich-content-check` 无富文本改动；其余未选模块不适用）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / `selector` / `api-endpoint-check` / `plan-lint`），未运行 `node --test` / `vitest` / `npm run build` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期证据由 `/work` 在 heavy 结点生成。

## 0. 现状核对（只读，baseline `origin/develop` @ `98aaa8a65`，已含 #3709/#3710）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | `GET /api/orders/:id` 已返回 `fee_detail`（`paid_block` / `payable_block` 含 `damage_fee`、`subtotal` 与 `payable_account.payable_total_cents` 同口径；`net_block` legacy；`points_account` / `cash_account` / `payable_account`）、`settlement`（`refund_status` / `refund_method` / `payable_shortfall` 任意订单状态真实 pending 义务 / `breakdown.prepaid_points_used_cents`）、`payment_records`、`refund_records`（按 `wechat_pay` / `prepaid` / `gift_points` 分渠道行） | `backend/handlers/order.go:405-470,619-641,727-800,850-870`；`backend/handlers/user_settlement.go:1228-1262,1327-1500`；`docs/spec/api/api.md:3998-4068` | PC 改版只读真实字段，不改后端/不新造字段 |
| F2 | PC `OrderDetail.jsx` 金额区仍为「实付部分 / 应付部分 / 净额」旧结构：`实付部分` 无支付构成、续费只渲染金额无阶梯/优惠；`应付部分` 无损坏赔偿、支付构成，仍有 `（折后）应付` 行；`净额` 消费 `fee_detail.net_block.direction` 显示「应退款/应补缴」；无「分账结算」乐币明细/现金明细 | `frontend-pc/src/pages/OrderDetail.jsx:515-560` | 与 #3711 四段式、损坏赔偿、无混合方向/合计要求冲突 |
| F3 | PC 结算状态区仅 `settlement.refund_method/refund_status` 与 `payable_shortfall > 0`（无状态徽标/任意状态延续/员工补缴提示），`refundStatusText` 在 `completed` 用 `cash_refundable/prepaid_refunded/gift_points_refunded` 判断「已退款/无需退款」，无「已完成」与「待补缴」徽标语义 | `frontend-pc/src/pages/OrderDetail.jsx:369-380,537-544` | 需按 #3710/#3711 状态契约改版并保留 legacy 兼容 |
| F4 | PC 收支明细仅在 `completed`/`returned` 且存在记录时渲染；`refund_records` 直接输出 `退款（${record.method}）` 原始渠道（如 `退款（wechat_pay）`），无渠道中文映射与渠道分组；无「退款合计/净支出」但存在混合行风险 | `frontend-pc/src/pages/OrderDetail.jsx:548-558` | 需按 `现金退款/乐币退还/其他` 分组映射，逐条渲染，禁用混合行 |
| F5 | PC 无退款操作按钮/接口调用，是只读详情页（唯一写入口为 #3516 的「修改金额」`PUT /api/orders/:id/amounts`）；因此「员工端不禁用退款按钮」在 PC 端为 N/A（无按钮可禁用），但员工侧「待顾客补缴 / 顾客已补缴 ¥X」提示必须落地 | `frontend-pc/src/pages/OrderDetail.jsx` 全文无 refund 按钮；`frontend-pc/tests/orderDetail-3515.test.mjs:77-80`（只读断言） | Decision Lock D7/D10 明确依据，不新增写入口/按钮 |
| F6 | 既有测试 `orderDetail-3515.test.mjs`：① `evaluateFeeBlocks` 仍要求 `paid_block/payable_block/net_block` 三段；② `evaluateReadOnly` 在 #3516 加入「修改金额」`api.put('/orders/' + order.id + '/amounts', body)` 后与 sanctioned 写入口冲突（当前正则把该行判为写操作）；③ `evaluateNoAmountRecompute` 金额行扫描未覆盖账户字段 | `frontend-pc/tests/orderDetail-3515.test.mjs:31-35,77-82,118-146,163-167` | 本单改版必须翻转 ①③、修正 ② 的白名单（仅放行既有 sanctioned 金额修改 PUT，其他写调用仍判红），保持 token 契约兼容 |
| F7 | 既有测试 `orderAmountEdit-3516.test.mjs` 依赖 OrderDetail 中「修改金额」按钮可见条件、3 个表单字段与日志 detail 渲染 | `frontend-pc/tests/orderAmountEdit-3516.test.mjs:25-45` | 改版只重排金额/结算展示，不破坏这些既有字符串与行为 |
| F8 | PC 无共享结算展示模块；PC 单独打包与移动端无代码依赖，需建立 PC 侧展示契约单一 owner | `frontend-pc/src/utils/` | 新增 `settlementPresentation.js`，页面不得内联重复标签/颜色/格式化/状态映射 |
| F9 | PC 展示证据已有成熟模式：`frontend-pc` 无 vitest/jsdom，纯函数用 `node --test`，真实 DOM 用 esbuild + headless Chromium (`--dump-dom`) | `frontend-pc/tests/orderAmountEdit-3516.test.mjs`；`scripts/verify-3733-ui.mjs`；`scripts/verify-3724-ui.mjs` | 复用既有模式，不新增测试框架/依赖 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 建立 PC 展示契约单一 owner（标签/颜色/格式化，仅读后端字段，不做金额合计/差额/方向推算） | 新增 `frontend-pc/src/utils/settlementPresentation.js`：导出 `SETTLEMENT_TEXT`、`SETTLEMENT_COLORS`、`formatMoney`、`formatPoints`、`formatPointFace`、`hasSettlementAccounts`、`readPaidComposition`、`readPayableComposition`、`readSplitAccounts`、`readPayableDamageCents`、`readPayableTotalCents`、`cashShortfallDetailRows`、`netCashDirectionLabel`、`settlementStatusBadge`、`refundStatusText`、`refundStatusColor`、`staffShortfallNotice`、`REFUND_CHANNEL_LABELS`、`REFUND_CHANNEL_ORDER`、`refundChannelOf`、`formatRefundMethodLabel`、`groupRefundRecords`、`PAY_METHOD_TEXT`/`formatPayMethod`（如沿用同步迁移，页面单点消费）；所有金额/点数直接读后端字段并格式化（统一 `formatCents`），模块内无 `reduce`/金额加减乘除/`/ 100`/`* 100`/`Math.abs`/方向符号推断，不读取 `total_refund`/`net_block`/`fee_items`/`discounted_due` |
| 1. 金额明细统一四段式：实付部分 / 实际应付部分 / 分账结算（乐币明细 + 现金明细）/ 结算状态与操作；只读真实字段，不依赖旧混合口径 | 改造 `frontend-pc/src/pages/OrderDetail.jsx`「金额明细」卡片：删除旧 `净额` 段与 `（折后）应付`；按顺序渲染 `实付部分`（`data-testid="settlement-section-paid"`）→ `实际应付部分`（`settlement-section-payable`）→ `分账结算`（`settlement-section-split`，内含 `乐币明细` 在 `现金明细` 前）→ 独立 `结算状态与操作` 卡片/区块（`settlement-section-status`）；只读 `fee_detail.paid_block/payable_block/points_account/cash_account/payable_account`、`settlement.refund_status/payable_shortfall`、`settlement.breakdown.prepaid_points_used_cents`、`payment_records`/`refund_records` |
| 2. 实付部分：合同租金（日期、阶梯）、优惠券抵扣、押金（0 免押金）、续费（阶梯与优惠）、合计实付、支付构成 | 保留合同租金/日期/阶梯与 `contract_rent.discount_amount` 优惠券抵扣（绿）；押金 0 显示 `免押金`（值 `¥0.00` 灰）否则黑；`paid_block.renewals` 每次续费展示 `续费 ¥amount` + 阶梯行（`第N阶梯 ¥rate/天 × days天 = ¥subtotal`）+ `discount_amount > 0` 时 `优惠券抵扣 −¥X`（绿）；`合计实付` 读 `paid_block.subtotal`（保留既有 `¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal)}` 表达式以兼容 #3515 变异负例）；`支付构成`（`settlement-paid-composition`）：`乐币消耗 ${used_points} 点（面值 ¥${used_cents}）`、`现金实付 ¥${cash_paid_collected_cents}`、`预付点 ¥X` 仅当 `settlement.breakdown.prepaid_points_used_cents > 0` |
| 3. 实际应付部分：实际租金（阶梯）、优惠券抵扣、逾期费、物流费、损坏赔偿、实际应付合计、支付构成；不重复「（折后）应付」 | 保留实际租金/阶梯/`payable_block.discount_amount`/逾期费/物流费（含 #1934 `logistics_fee_total` 既有覆盖）；新增 `损坏赔偿` 行（`readPayableDamageCents` = `payable_block.damage_fee.amount`，缺失回退 `payable_account.damage_fee_cents`，红）；`实际应付合计` 只读 `readPayableTotalCents`（`payable_block.subtotal`，缺失回退 `payable_account.payable_total_cents`，不做加法）；`支付构成`（`settlement-payable-composition`）：`乐币消耗 ${consumed_points} 点（面值 ¥${consumed_cents}）` + `现金应付 ¥${cash_shortfall_cents}`；移除 `（折后）应付` 行与 `net_block` 读取 |
| 4. 分账结算：乐币明细（不得「乐币账户」）、点数不写负号、点数+面值；现金明细（不得「现金账户」）、固定已收现金、唯一方向由 `net_cash_direction` 决定（应退现金/应补缴现金含逾期物流损坏明细/无需现金退补）、不允许两方向并存、不展示跨账户混合「退款合计/净额」 | `分账结算` 段：`乐币明细` 三行 `使用乐币 X 点`（`used_points`）、`本单消耗 X 点（面值 ¥Y）`（`consumed_points/consumed_cents`）、`退还乐币 X 点（面值 ¥Y）`（`refund_points/refund_cents`，点数值无负号，`退还>0` 绿/零灰）；`现金明细`：固定 `已收现金 ¥X`（`cash_paid_collected_cents`，>0 黑/0 灰）；`netCashDirectionLabel(net_cash_direction)` 单分支：`refund` → `应退现金 ¥${cash_refundable_cents}`（绿）；`shortfall` → `应补缴现金 ¥${cash_shortfall_cents}`（红）+ `其中：逾期费/其中：物流费/其中：损坏赔偿`（`cashShortfallDetailRows` 从 `payable_account` 分项 >0 渲染，不求和）；`none` → `无需现金退补`（灰）；未知/缺失不显示方向行；两方向互斥渲染 |
| 5. 退款区分列：现金退款 / 退回预付点 / 乐币退还；收支记录按 `refund_records`/`payment_records` 逐条渲染并按渠道中文映射（现金退款/乐币退还/其他），不得用「退款 · 微信」混合行 | 不新增旧「退款」三项相加块；`收支记录` 在 `payment_records`/`refund_records` 任一非空时渲染（不再仅限 completed/returned，保证 `deposit_refunding` 等真实流水可见）；支付记录逐条用既有中文支付方式映射；退款记录用 `groupRefundRecords` 按 `现金退款/乐币退还/其他` 分组（顺序固定），行标签 `formatRefundMethodLabel`（`wechat_pay→现金退款（微信）`、`cash_withdrawal→现金退款`、`gift_points→乐币退还`、`prepaid→预付点`、空/未知→`退款`）逐条渲染，不求和、不出现 `退款合计`/`净支出`/`退款 · 微信` |
| 6. 状态与操作：`deposit_refunding` →「结算处理中」；退款状态按 `refund_status`（refunding/pending → 处理中/退款处理中；completed → 已完成/已退款，仅退乐币同步完成显示已完成；failed → 退款失败）；`payable_shortfall > 0` 任意订单状态展示需补缴/待顾客补缴；员工端不禁用退款按钮（PC N/A 见 D7）；顾客补缴后提示「顾客已补缴 ¥X」（真实字段依据 D10）；不写「仅」字 | 结算状态与操作区：状态徽标 `settlementStatusBadge(order)`（`data-testid="settlement-status-badge"`，优先级与 #3747 D6 一致：待补缴/结算处理中/退款失败/已退款/已完成/处理中，颜色橙/红/绿）；保留 `退款方式` 与 `退款状态`（`refundStatusText`：refunding→退款处理中、failed→退款失败、completed+现金方向 refund→已退款、completed+仅退乐币→已完成、completed+无退补→无需退款、pending+shortfall→待补缴、pending→处理中、legacy 无账户以 `cash_refundable/prepaid_refunded/gift_points_refunded > 0 ? 已退款 : 无需退款` 兼容）；`payable_shortfall > 0` 任意状态显示 `需补缴 ¥X`（红）+ `待顾客补缴`（员工提示）；`staffShortfallNotice(order).state === 'paid'` 显示 `顾客已补缴 ¥X`（绿，取值 `cash_account.cash_shortfall_cents`，`cancelled`/`transferred` 不显示）；PC 无退款按钮（Decision Lock D7） |
| 7. 文案与颜色语义按 #3711 规范；复用现有 Ant Design 卡片/Descriptions 体系 | 颜色常量集中于 `SETTLEMENT_COLORS` 内联 `style.color`：black `#000000`（合同/实际租金、合计实付、实际应付合计、非零已收现金、消耗乐币）、gray `#71717a`（明细/面值/括号/零值）、green `#16a34a`（优惠券抵扣、退还乐币、应退现金、顾客已补缴）、red `#ef4444`（损坏赔偿、逾期费、应补缴现金、需补缴）、blue `#2563eb`（仅链接，不用于金额）、orange `#f59e0b`（状态徽标待补缴/结算处理中/处理中）；文案统一「损坏赔偿」，禁「乐币账户」「现金账户」「仅」「押金退款中」「退款 · 微信」；复用现有 Card/Descriptions/Tag/Space，不引入新样式体系/原型代码 |
| 8. 不改后端计算规则；不改 `docs/spec/ui/ui.md`（父单文档子任务） | 不改 `backend/**`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`；不改移动端文件；PC 组件仍只读详情（除既有「修改金额」模态外无新写操作） |
| 验收要点：PC 真实 DOM 渲染断言（esbuild + headless Chromium 沿用既有模式）以 #3711 截图订单形状 fixture 验证四段式内容、金额、文案、颜色语义与负例；回归纯现金/纯乐币/各退款补缴组合；`node --test` 纯函数单测 + ESLint + fresh `npm run build`；旧断言翻转；计划含 Matrix/Evidence Contract/G0/Files/Workload 并通过 plan-lint/pre-ready | R1 `node --test tests/settlementPresentation-3746.test.mjs`（纯函数/视图模型 + 源码静态守卫）；R2 `scripts/verify-3746-ui.mjs screenshot` 真实 DOM（四段顺序、截图形状金额/文案、颜色语义、负例、无客户端合计 `subtotal=999` 显示 ¥9.99、legacy 无账户降级、无 JS errors）；R3 `scripts/verify-3746-ui.mjs status` 真实 DOM（状态徽标/退款状态回调前后/completed+shortfall/员工待补缴与已补缴/收支渠道分组/7 组组合现金方向互斥/负例）；R4 `node --test tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs tests/settlementPresentation-3746.test.mjs`（翻转 3515 断言 + 3516 兼容 + 变异负例）；R5 PC ESLint(no-undef=0) + fresh `npm run build`；证据由 `scripts/verify-3746.sh r1..r5` 持久化 `docs/evidence/3746/` |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-pc/src/utils/settlementPresentation.js`（新增；PC 展示契约单一 owner）

- 只做「标签 / 颜色 / 格式化 / 后端字段直读映射 / 状态映射 / 渠道分组」，**禁止金额合计、差额、方向推算**：
  - 不出现 `reduce(`、对金额/点数的 `+`/`-`/`*`/`/` 运算、`Math.abs`、`/ 100`、`* 100`、`total_refund`、`net_block`、`fee_items`、`discounted_due` 读取；金额格式化统一 import `formatCents` from `./money.js`。
- 导出（名称稳定，页面单点消费）：
  - `SETTLEMENT_TEXT`：`sections: { paid: '实付部分', payable: '实际应付部分', split: '分账结算', status: '结算状态与操作' }`；`split: { points: '乐币明细', cash: '现金明细' }`；行标签常量（`合同租金`、`押金`、`押金：免押金`、`续费`、`优惠券抵扣`、`合计实付`、`实际租金`、`逾期费`、`物流费`、`物流费（含各段）`、`损坏赔偿`、`实际应付合计`、`支付构成`、`乐币消耗`、`现金实付`、`现金应付`、`预付点`、`使用乐币`、`本单消耗`、`退还乐币`、`已收现金`、`应退现金`、`应补缴现金`、`无需现金退补`、`其中：逾期费`、`其中：物流费`、`其中：损坏赔偿`、`需补缴`、`待顾客补缴`、`顾客已补缴`、`退款处理中`、`退款失败`、`已退款`、`已完成`、`无需退款`、`待补缴`、`结算处理中`、`处理中`、`退款状态`、`退款方式`、`支付记录`、`退款记录`、`收支明细`）。
  - `SETTLEMENT_COLORS = { black: '#000000', gray: '#71717a', green: '#16a34a', red: '#ef4444', blue: '#2563eb', orange: '#f59e0b' }`（`blue` 仅链接，不用于金额）。
  - `formatMoney(cents)` → `¥${formatCents(cents)}`；`formatPoints(points)` → `${points === undefined || points === null ? 0 : points} 点`（无负号前缀；不取绝对值）；`formatPointFace(points, cents)` → `${formatPoints(points)}（面值 ${formatMoney(cents)}）`。
  - `hasSettlementAccounts(feeDetail)`：`feeDetail.points_account`、`feeDetail.cash_account`、`feeDetail.payable_account` 三者均为非空对象才 true。
  - `readPaidComposition(feeDetail, settlement)` → `{ pointsUsed, pointsUsedFaceCents, cashPaidCollectedCents, prepaidUsedCents }`（直读 `points_account.used_points/used_cents`、`cash_account.cash_paid_collected_cents`、`settlement.breakdown.prepaid_points_used_cents` 缺失为 0）。
  - `readPayableComposition(feeDetail)` → `{ pointsConsumed, pointsConsumedFaceCents, cashPayableCents }`（直读 `points_account.consumed_points/consumed_cents`、`cash_account.cash_shortfall_cents`）。
  - `readSplitAccounts(feeDetail)` → `{ points: { used, consumed, consumedCents, refund, refundCents }, cash: { collectedCents, direction, refundableCents, shortfallCents } }`（原样读取；`direction` 只读 `cash_account.net_cash_direction`，不做符号推测）。
  - `readPayableDamageCents(feeDetail)` → `payable_block.damage_fee.amount`，缺失时回退 `payable_account.damage_fee_cents`，再缺失 0（不求和）。
  - `readPayableTotalCents(feeDetail)` → `payable_block.subtotal` 若存在（含 0），否则回退 `payable_account.payable_total_cents`，再缺失 0（不求和）。
  - `cashShortfallDetailRows(feeDetail)` → 仅按 `payable_account` 的 `overdue_fee_cents` / `shipping_fee_cents` / `damage_fee_cents` > 0 返回 `[{ key:'overdue'|'shipping'|'damage', label, cents, color: red }]`（不求和）。
  - `netCashDirectionLabel(direction)` → `{ key, label, color }`：`refund`→应退现金/green、`shortfall`→应补缴现金/red、`none`→无需现金退补/gray；未知/空返回 `null`（不显示，不猜测）。
  - `settlementStatusBadge(order)` → `{ text, color }` 或 `null`：`Number(settlement.payable_shortfall) > 0` → 待补缴/orange；`order.status === 'deposit_refunding' || settlement.refund_status === 'refunding'` → 结算处理中/orange；`refund_status === 'failed'` → 退款失败/red；`refund_status === 'completed'` → （有账户时 `net_cash_direction === 'refund'` 或 `cash_refundable_cents > 0` → 已退款/green，否则已完成/green；legacy 无账户时 `cash_refundable/prepaid_refunded/gift_points_refunded > 0` → 已退款/green，否则已完成/green）；`refund_status === 'pending'` → 处理中/orange；否则 `null`。
  - `refundStatusText(settlement, feeDetail)` 与 `refundStatusColor(settlement, feeDetail)`：`refunding`→退款处理中/orange；`failed`→退款失败/red；`completed`→（有账户：`net_cash_direction === 'refund'` 或 `cash_refundable_cents > 0` → 已退款/green；否则 `points.refund > 0` → 已完成/green；否则 无需退款/gray；legacy 无账户：`cash_refundable/prepaid_refunded/gift_points_refunded > 0` → 已退款/green，否则 无需退款/gray）；`pending` + `payable_shortfall > 0` → 待补缴/orange；`pending`→处理中/orange；其他原样返回/gray。
  - `staffShortfallNotice(order)` → `{ state: 'pending'|'paid'|'none', amountCents }`（依据 D10）：订单 `cancelled`/`transferred` → `none`；`Number(settlement.payable_shortfall) > 0` → `pending`（amount=`payable_shortfall`）；否则 `fee_detail.cash_account && Number(cash_account.cash_shortfall_cents) > 0` → `paid`（amount=`cash_shortfall_cents`）；否则 `none`。
  - `REFUND_CHANNEL_LABELS = { cash: '现金退款', points: '乐币退还', other: '其他' }`；`REFUND_CHANNEL_ORDER = ['cash', 'points', 'other']`；`refundChannelOf(method)`：`wechat_pay`/`cash_withdrawal`→`cash`；`gift_points`→`points`；`prepaid`及其他/空→`other`；`formatRefundMethodLabel(method)`：`wechat_pay`→现金退款（微信）、`cash_withdrawal`→现金退款、`gift_points`→乐币退还、`prepaid`→预付点、空/未知→退款；`groupRefundRecords(records)` 返回按 `REFUND_CHANNEL_ORDER` 仅含非空分组 `[{ channel, label, records }]`（不修改/不汇总金额；逐条保留原始记录）。
  - `PAY_METHOD_TEXT` / `formatPayMethod(method)` 可保留在 OrderDetail 或迁入 util；若迁入则页面只通过 util 消费（既有映射 `jsapi→微信支付`、`native→扫码支付`、`waived→优惠码免付`、`mock→测试支付`、其他原样）。

### 1.2 `frontend-pc/src/pages/OrderDetail.jsx`

- 引入 `settlementPresentation` 导出函数；保留现有 `<Card title="订单详情">`、状态/下一步、逾期 Alert、乐器/客户/租期/履约/日志/修改金额 Modal 与权限逻辑不变（`canEditAmount`、`api.put('/orders/' + order.id + '/amounts', body)` 原样保留）。
- 「金额明细」卡片：
  1. `order.fee_detail &&`：
     - 若 `hasSettlementAccounts(order.fee_detail)` 为真：
       - **实付部分** `data-testid="settlement-section-paid"`：合同租金（金额/日期/阶梯，黑）+ `contract_rent.discount_amount > 0` 优惠券抵扣（绿）；押金（0 → 标签值 `免押金`，amount 值 `¥0.00` gray；>0 black）；续费逐条：`续费` + 金额 + 阶梯行 + `discount_amount > 0` 优惠券抵扣（绿）；`合计实付`（`data-testid="amount-total-paid"`，黑）保留精确表达式 `¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal)}`；`支付构成`（`data-testid="settlement-paid-composition"`）：`乐币消耗 ${formatPointFace(pointsUsed, pointsUsedFaceCents)}`（`data-testid="amount-points-used"`，黑；面值 span `data-testid="amount-paid-face"` gray）、`现金实付 ${formatMoney(cashPaidCollectedCents)}`（`data-testid="amount-cash-paid"`，>0 黑/0 gray）、`预付点 ${formatMoney(prepaidUsedCents)}`（`data-testid="amount-prepaid-used"`，仅 >0 时渲染）。
       - **实际应付部分** `data-testid="settlement-section-payable"`：实际租金（金额/阶梯，黑）；`payable_block.discount_amount > 0` 优惠券抵扣（绿）；逾期费 >0（红，含天数）；物流费 >0（保留 `logistics_fee_total` 覆盖行）；`损坏赔偿`（`data-testid="amount-damage"`，`readPayableDamageCents > 0` 时显示，红）；`实际应付合计`（`data-testid="amount-total-payable"`，`readPayableTotalCents`，黑）；`支付构成`（`data-testid="settlement-payable-composition"`）：`乐币消耗 ${formatPointFace(pointsConsumed, pointsConsumedFaceCents)}`（`data-testid="amount-points-consumed"`，黑；面值 span `data-testid="amount-payable-face"` gray）、`现金应付 ${formatMoney(cashPayableCents)}`（`data-testid="amount-cash-payable"`，>0 黑/0 gray）；不渲染 `（折后）应付`。
       - **分账结算** `data-testid="settlement-section-split"`：子标题 `乐币明细`（`data-testid="settlement-split-points"`）三行：`使用乐币 ${formatPoints(used)}`（`data-testid="amount-points-used-split"`，黑）、`本单消耗 ${formatPointFace(consumed, consumedCents)}`（`data-testid="amount-points-consumed-split"`，黑/面值 gray）、`退还乐币 ${formatPointFace(refund, refundCents)}`（`data-testid="amount-points-refunded"`，>0 green/0 gray）；子标题 `现金明细`（`data-testid="settlement-split-cash"`）：固定 `已收现金 ${formatMoney(collectedCents)}`（`data-testid="amount-cash-collected"`，>0 black/0 gray）；按 `netCashDirectionLabel(direction)`：`refund` → `应退现金 ${formatMoney(refundableCents)}`（`data-testid="amount-cash-refund"` green）；`shortfall` → `应补缴现金 ${formatMoney(shortfallCents)}`（`data-testid="amount-cash-shortfall"` red）+ `cashShortfallDetailRows` 逐行 `其中：*`（`data-testid="cash-detail-${key}"`，red）；`none` → `无需现金退补`（`data-testid="amount-cash-none"` gray）；未知/缺失不渲染方向行。
     - 若 `hasSettlementAccounts` 为假（legacy `fee_detail`）：降级渲染既有 `paid_block`（合同租金/日期/阶梯/优惠券/押金/续费/合计实付）与 `payable_block`（实际租金/阶梯/优惠券/逾期/物流/合计）行；不渲染支付构成/分账结算/损坏赔偿缺省行，不渲染旧 `net_block` 行，不崩溃；保留 `合计实付` 既有表达式以兼容 #3515 变异负例。`settlement` 仍可渲染状态区块（legacy 退款状态兼容）。
  2. 删除旧 `净额` 段（`net_block.direction` 应退款/应补缴）与 `（折后）应付` 行。
  3. **结算状态与操作** 区块 `data-testid="settlement-section-status"`（保留标题前缀 `结算状态` 以兼容既有文案）：若 `settlement` 或 `fee_detail` 存在则渲染：状态徽标 `<Tag data-testid="settlement-status-badge" style={{ color: badge.color, borderColor: badge.color }}>{badge.text}</Tag>`（badge 为 null 不渲染）；`退款方式`（`settlement.refund_method`，原样）；`退款状态`（`refundStatusText`，`data-testid="refund-status"`，`style.color = refundStatusColor`）；`staffShortfallNotice`：`pending` → `需补缴 ¥X`（`data-testid="shortfall-amount"`, red）+ `待顾客补缴`（`data-testid="shortfall-staff-hint"`, orange/red）；`paid` → `顾客已补缴 ¥X`（`data-testid="shortfall-staff-paid-hint"`, green）；`none` 不渲染提示；不写 `去补缴`（PC 员工端无顾客支付页入口）。
  4. **收支明细**：当 `payment_records` 或 `refund_records` 任一非空时渲染（不再限制 `completed`/`returned`）：小标题 `支付记录` 后逐条渲染 `formatPayMethod(record.method)` + `¥amount` + `formatBeijingDateTimeShort(created_at)`（`waived` → `优惠码抵扣`）；`退款记录` 用 `groupRefundRecords(refund_records)` 按 `现金退款`/`乐币退还`/`其他` 顺序渲染分组标题（`data-testid="refund-group-${channel}"`）与逐条 `formatRefundMethodLabel(record.method)` + `¥amount` + 时间（金额绿色）；不渲染任何跨账户合计/净额行（`退款合计`/`净支出` 永不出现）。
- 不改变 `api.get`/`api.put` 调用集合；不新增 `api.post`/`api.delete`/退款按钮；保持 `orderDetail-3516` 依赖字符串（`order.status === 'reserved' && canEditOrderAmount()`、`canEditAmount && (<Button ... onClick={openEditModal}>修改金额</Button>)`、Modal `value={editForm.rent|deposit|shipping}`、日志 `renderLogDetail(log.detail)`、`log.event_label || log.event`）。

### 1.3 测试与证据

- 新增 `frontend-pc/tests/settlementPresentation-3746.test.mjs`（`node --test`）：
  - R1 纯函数/源码静态断言：`SETTLEMENT_TEXT` 标题/行标签/禁词、`SETTLEMENT_COLORS` 六色、`formatMoney/formatPoints/formatPointFace`（`10 点（面值 ¥10.00）`、`9 点（面值 ¥9.00）`、无负号）、`hasSettlementAccounts`、各 reader 直读原值（故意构造分项与合计不一致 fixture 验证不重算：`payable_block.subtotal=999` 返回 999；`cashShortfallDetailRows` 只返回 >0 项不求 sum）、方向三值互斥/未知 null、`settlementStatusBadge` 各状态、`refundStatusText/Color` 回调前后/failed/仅乐币/无退补/legacy、`staffShortfallNotice` pending/paid/none/cancelled/transferred、`refundChannelOf/formatRefundMethodLabel/groupRefundRecords` 全映射与顺序、模块源码静态扫描不含 `reduce(`/金额算术/`Math.abs`/`/ 100`/`* 100`/`total_refund`/`net_block`/`fee_items`/`discounted_due`/禁词（`乐币账户`/`现金账户`/`仅`），并输出 R1 tokens；另加 R4 翻转标记断言（读取 `tests/orderDetail-3515.test.mjs` 确认 allowed write 白名单与新的 fee blocks 判定存在、旧 `net_block` 三段判定已移除），输出 `R4_LEGACY_3515_FLIPPED=1`。
  - 输出 token 以 `#3746 <TOKEN>=<value>` 形式，由 `scripts/verify-3746.sh` 解析。
- 新增 `scripts/verify-3746-ui.mjs`（复刻 `verify-3724-ui.mjs`/`verify-3733-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式，不新增框架依赖）：
  - 用法 `node scripts/verify-3746-ui.mjs screenshot|status`；Chromium 缺失 → `CHROMIUM_NOT_FOUND` exit 2（FAIL，不 SKIP）。
  - bundle `frontend-pc/src/pages/OrderDetail.jsx`（React + `MemoryRouter`/`Routes`/`Route path="/orders/:id"`），`installFetch` 处理 `/api/orders/o-3746`、`/api/orders/o-3746/logs`、`/api/public/instruments/:id`、`/api/orders/o-3746/agreement`，捕获 JS errors；`setTestStorage()` 设 token/权限；逐场景 mount/unmount 并 `waitFor`。
  - `screenshot` 场景（R2）：#3711 截图订单形状 fixture（合同租金 1000 分/10 天阶梯 100×10、押金 0、实付 10 点（1000 分）现金 0；实际租金 100 分 1 天、物流 100、损坏赔偿 100、`payable_block.subtotal=300`、`payable_account` 100/0/100/100/300、`points_account` 10/1/9 与 1000/100/900、`cash_account` collected 0 / net -200 / direction shortfall / shortfall 200、`settlement` status completed/refund_status pending/payable_shortfall 200/`breakdown.prepaid_points_used_cents=0`、`net_block` shortfall 200 存在但页面不读取）——断言四段顺序、逐字文案与金额（含免押金、支付构成、损坏赔偿、分账结算三行/已收/应补缴/其中物流+损坏、合计实付 ¥10.00、实际应付合计 ¥3.00）、负例（无 `应退款`/`乐币账户`/`现金账户`/`-1 点`/`-9 点`/`退款合计`/`净额`/`应退现金`/`（折后）应付`/`仅`/`押金退款中`/`退款 · 微信`）、颜色语义（black 合计/损坏 red/退还乐币 green/零值现金 gray/面值 gray/徽标 orange）、无客户端合计（另渲染 `subtotal:999` 分项 100×3 的 fixture 断言显示 `¥9.99` 非 `¥3.00`）、legacy 无账户降级（不崩溃、无 `分账结算`/`net_block` 应退款）、无 JS errors；输出 R2 tokens。
  - `status` 场景（R3）：顺序渲染/断言 ① `deposit_refunding` + `refund_status=refunding` → 徽标 `结算处理中`、退款状态 `退款处理中`；② `completed` + `refund_status=completed` + token 方向 refund/cash_refundable 500 → 徽标 `已退款`、退款状态 `已退款`；③ `completed` + `completed` + direction none + refund_points 2 → 徽标 `已完成`、退款状态 `已完成`；④ `completed` + `completed` + none 无退 → 徽标 `已完成`、退款状态 `无需退款`；⑤ `completed` + `refund_status=failed` → 退款状态 `退款失败`；⑥ `completed` + `payable_shortfall=2500` → 徽标 `待补缴`、`需补缴 ¥25.00`、`待顾客补缴`、无 `去补缴`；⑦ `completed` + 无 `payable_shortfall` + `cash_account.cash_shortfall_cents=200` → `顾客已补缴 ¥2.00`、无 `待顾客补缴`；⑧ `cancelled` + 同字段 → 无 `顾客已补缴`；收支渠道 fixture（`payment_records` jsapi 1000/waived 100；`refund_records` wechat_pay 500/cash_withdrawal 100/gift_points 200/prepaid 100/unknown 10）→ 分组标题 `现金退款`/`乐币退还`/`其他`、行标签中文映射、无 `退款 · 微信`/`退款（wechat_pay）`/`退款合计`/`净支出`；7 组组合（纯现金/纯乐币取消退款/正常返还只退押金/提前归还退乐币+退现金/退乐币+补现金/仅补现金/仅退乐币）逐组断言方向互斥（`应退现金` 与 `应补缴现金` 不同时出现、`none` 显示 `无需现金退补`）、无禁词；输出 R3 tokens。
- 更新 `frontend-pc/tests/orderDetail-3515.test.mjs`（翻转既有断言，见下表）：`evaluateFeeBlocks` 改为「`paid_block`/`payable_block` + 账户展示 reader（存在且不再读取 `fee_detail.net_block`）」计 3；`evaluateReadOnly` 先剥离唯一 sanctioned 金额修改调用 `api.put('/orders/' + order.id + '/amounts', body)` 再判定无其他写调用（保留 `api.put('/orders/x', {})` 负例判红）；`evaluateNoAmountRecompute` 金额字段集合补 `points_account|cash_account|payable_account`，保留 paid subtotal 变异 `* 2` 判红；保持所有既有 token 名与期望值不变，保证旧 runner 兼容。
- 新增 `scripts/verify-3746.sh`（`source scripts/verify-lib.sh`；`verify_lib_dirty` 排除 `docs/evidence/3746`/`tmp`；首行 `verify_lib_provenance 3746`；末行 `verify_lib_finish 3746`；重命令经 `heavy-run.sh --scope host`；Node 22 缺失 exit 2；esbuild/Chromium 缺失 exit 2 不判 PASS）：
  - `r1`：`cd frontend-pc && node --test tests/settlementPresentation-3746.test.mjs`，解析 R1 tokens → `docs/evidence/3746/R1-presentation-unit.txt`。
  - `r2`：`node scripts/verify-3746-ui.mjs screenshot`，解析 R2 tokens + `R2_UI_EXIT=0` → `docs/evidence/3746/R2-screenshot-dom.txt`。
  - `r3`：`node scripts/verify-3746-ui.mjs status`，解析 R3 tokens + `R3_UI_EXIT=0` → `docs/evidence/3746/R3-status-regression-dom.txt`。
  - `r4`：`cd frontend-pc && node --test tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs tests/settlementPresentation-3746.test.mjs`，解析 `PC_READONLY=1`/`PC_NO_AMOUNT_RECOMPUTE=1`/`PC_MUTATION_RED=1`/`#3516 PC_OK=1`/`R4_LEGACY_3515_FLIPPED=1` 并汇总为 R4 tokens → `docs/evidence/3746/R4-existing-tests.txt`。
  - `r5`：`cd frontend-pc && ./node_modules/.bin/eslint src/utils/settlementPresentation.js src/pages/OrderDetail.jsx tests/settlementPresentation-3746.test.mjs tests/orderDetail-3515.test.mjs -f json`（`no-undef` 计数必须 0）+ `npm run build`（fresh）→ `docs/evidence/3746/R5-eslint-build.txt`。
- `/work` fix commit 后在干净 worktree 运行 `bash scripts/verify-3746.sh all` 生成 R1–R5、`docs/evidence/3746/plan.md`、`evidence.json`（schema v1、`dirty=false`、每合同行恰好一条 `pass=true`、`commit`=最新 fix commit、`checks_applied` 含 selector 5 模块：`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`diag-feasibility.md`/`fn-contract-check.md`）与 `docs/evidence/3746/pre-ready-3746.json`。

### 被翻转的既有断言（语义变更强制清单）

| 文件:位置（当前 baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-pc/tests/orderDetail-3515.test.mjs:31-35,138`（`evaluateFeeBlocks` / `PC_FEE_BLOCKS=3`） | `fee_detail.` 三段为 `paid_block` / `payable_block` / `net_block`，页面读取 `fee_detail.net_block` | 页面不再读取 `net_block`；`evaluateFeeBlocks` 计 `paid_block`/`payable_block` 两个直接段 + 账户展示 reader（`readPaidComposition`/`readSplitAccounts` 存在且页面无 `fee_detail.net_block`）为第三项，token `PC_FEE_BLOCKS=3` 保持既有契约值；注入回 `fee_detail.net_block` 使该检测项判红 | #3711/#3746：净额/混合方向段改为四段式分账户展示；旧 r2 契约 token 兼容 |
| `frontend-pc/tests/orderDetail-3515.test.mjs:77-80,117,145`（`evaluateReadOnly` / `PC_READONLY=1`） | 整页不得出现任何 `api.put(`；但 #3516 已在 OrderDetail 引入 sanctioned `api.put('/orders/' + order.id + '/amounts', body)`，使当前基线 `evaluateReadOnly` 对真实页面返回 false | `evaluateReadOnly` 先移除唯一精确的 sanctioned 金额修改调用（`api.put('/orders/' + order.id + '/amounts', body)`）再断言无 `post/put/delete` 与无 method 写标记；注入 `api.put('/orders/x', {})` 等额外写调用仍判红（变异负例保持）；`PC_READONLY=1` 不变 | 基线回归修复（#3516 合法写入口未被旧检测器纳入白名单），不引入本单新写操作；保持负例可证伪 |
| `frontend-pc/tests/orderDetail-3515.test.mjs:82-97`（`evaluateNoAmountRecompute`） | 金额行扫描仅覆盖 `fee_detail|paid_block|payable_block|net_block|formatCents|...` | 扫描集合补入 `points_account|cash_account|payable_account`（并保留 `formatCents`/金额字段与 `reduce` 禁止），仍对 `paid_block.subtotal * 2` 变异判红；页面新增账户展示不得出现算术 | #3711 扩展分账户字段后，旧守卫需覆盖新字段以防金额重算回潮 |
| `frontend-pc/tests/orderDetail-3515.test.mjs:163-168`（变异负例 3） | 精确替换 `¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal)}` 为 `* 2` | 新实现保留该精确表达式于合计实付行，变异负例继续用同一替换字符串且必须判红（若实现改变表达式须同步仅在测试变异替换处对齐，不弱化 `PC_NO_AMOUNT_RECOMPUTE` 语义） | 保证既有红绿负例继续有效；防止金额重算回潮 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 展示契约模块（标签/颜色/格式化/字段直读/状态与渠道映射，无金额合计与方向推算）+ R4 翻转标记 | `frontend-pc/src/utils/settlementPresentation.js`、`frontend-pc/tests/settlementPresentation-3746.test.mjs`、`scripts/verify-3746.sh` | `bash scripts/verify-3746.sh r1`（`cd frontend-pc && node --test tests/settlementPresentation-3746.test.mjs`） | 纯函数/视图模型测试：截图/退款/补缴组合、方向三值、状态/退款回调/渠道映射、错位 fixture 不重算、源码静态守卫 | linux（Node 22 `node --test`） | 四段标题/乐币明细/现金明细/损坏赔偿文案与六色常量齐全；`10 点（面值 ¥10.00）`/`9 点（面值 ¥9.00）` 无负号；方向 `refund/shortfall/none` 一一映射且未知 null；徽标/退款状态/员工提示/渠道分组映射正确；模块无金额算术/旧混合字段/禁词；`R1_PRESENTATION_EXIT=0` `R1_LABELS_OK=1` `R1_COLORS_OK=1` `R1_FORMAT_OK=1` `R1_READERS_RAW=1` `R1_DIRECTION_OK=1` `R1_STATUS_MAP_OK=1` `R1_STAFF_NOTICE_OK=1` `R1_REFUND_CHANNEL_MAP_OK=1` `R1_SOURCE_GUARD_OK=1` `R1_FLIP_MARKER_OK=1` | `bash scripts/verify-3746.sh r1` → `docs/evidence/3746/R1-presentation-unit.txt` |
| R2 PC 订单详情四段式真实 DOM（截图形状/颜色/负例/无客户端合计/legacy 降级） | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/settlementPresentation.js`、`scripts/verify-3746-ui.mjs`、`scripts/verify-3746.sh` | `bash scripts/verify-3746.sh r2`（esbuild + headless Chromium `--dump-dom` 真实 render OrderDetail） | 截图订单形状：纯乐币 10 点/¥10.00、现金实付 ¥0.00；实际应付 ¥3.00（租金 1+物流 1+损坏 1）；支付构成 乐币消耗 1 点（面值 ¥1.00）+ 现金应付 ¥2.00；分账结算 使用 10/本单消耗 1（¥1.00）/退还 9（¥9.00）；已收现金 ¥0.00/应补缴 ¥2.00（物流 1+损坏 1）；待补缴；另含 `subtotal=999` 错位 fixture 与 legacy 无账户 fixture | linux（Node 22 + headless Chromium 真实 DOM render） | 四段顺序正确、全部金额/文案逐字命中、押金免押金、负例（无应退款/乐币账户/现金账户/-1点/退款合计/净额/应退现金/折后应付/仅/押金退款中/退款·微信）、颜色语义（黑/灰/绿/红/橙）、无客户端合计（显示 ¥9.99 非 ¥3.00）、legacy 无账户不崩溃且无分账结算/无 net_block 应退款、无 JS errors；`R2_UI_EXIT=0` `R2_FOUR_SECTIONS=1` `R2_SCREENSHOT_PAID=1` `R2_SCREENSHOT_PAYABLE=1` `R2_SCREENSHOT_SPLIT_POINTS=1` `R2_SCREENSHOT_SPLIT_CASH=1` `R2_NEGATIVES=1` `R2_COLOR_SEMANTICS=1` `R2_NO_CLIENT_SUM=1` `R2_LEGACY_DEGRADE=1` `R2_NO_JS_ERRORS=1` | `bash scripts/verify-3746.sh r2` → `docs/evidence/3746/R2-screenshot-dom.txt` |
| R3 PC 结算状态与操作 + 收支渠道分列 + 7 组组合回归真实 DOM | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/settlementPresentation.js`、`scripts/verify-3746-ui.mjs`、`scripts/verify-3746.sh` | `bash scripts/verify-3746.sh r3`（esbuild + headless Chromium `--dump-dom` 真实 render 多场景） | refunding/deposit_refunding；completed(cash/points/none/failed)；completed+payable_shortfall 2500；completed+已补缴 cash_shortfall 200；cancelled+同字段；收支记录多渠（wechat_pay/cash_withdrawal/gift_points/prepaid/unknown + payment_records）；7 组资金组合（纯现金/纯乐币取消/只退押金/退乐币+退现金/退乐币+补现金/仅补现金/仅退乐币） | linux（Node 22 + headless Chromium 真实 DOM render） | 徽标与退款状态回调前后/失败/仅乐币/无需退款正确；`deposit_refunding` 显示 `结算处理中`；completed+shortfall 仍显示 `需补缴 ¥25.00`+`待顾客补缴`且无 `去补缴`；已补缴显示 `顾客已补缴 ¥2.00`（cancelled 不误显）；收支按 现金退款/乐币退还/其他 分组且行标签中文映射、无退款合计/净支出/退款·微信；7 组组合现金方向互斥且禁词为空；无 JS errors；`R3_UI_EXIT=0` `R3_STATUS_BADGE_MAP=1` `R3_REFUND_STATUS_CALLBACK=1` `R3_SHORTFALL_ANY_STATUS=1` `R3_STAFF_SHORTFALL_NOTICE=1` `R3_REFUND_CHANNEL_GROUPS=1` `R3_CASH_DIRECTION_EXCLUSIVE=1` `R3_REGRESSION_COMBOS=1` `R3_NO_JS_ERRORS=1` | `bash scripts/verify-3746.sh r3` → `docs/evidence/3746/R3-status-regression-dom.txt` |
| R4 旧断言翻转 + 既有 3515/3516 PC 测试回归 + 变异负例 | `frontend-pc/tests/orderDetail-3515.test.mjs`、`frontend-pc/tests/settlementPresentation-3746.test.mjs`、既有 #3516 测试（不改）、`scripts/verify-3746.sh` | `bash scripts/verify-3746.sh r4`（`cd frontend-pc && node --test tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs tests/settlementPresentation-3746.test.mjs`） | fix commit 后干净工作树；3515 翻转（账户展示三段取代 net_block、只读白名单仅放行 sanctioned 金额修改 PUT、金额重算守卫覆盖账户字段）、3516 兼容、变异负例保持判红 | linux（Node 22 `node --test`） | 三个测试文件全绿；`R4_NODE_TEST_EXIT=0` `R4_LEGACY_3515_FLIPPED=1` `R4_EXISTING_3516_COMPAT=1` `R4_MUTATION_RED=1` `R4_READONLY_OK=1` `R4_NO_RECOMPUTE_OK=1` | `bash scripts/verify-3746.sh r4` → `docs/evidence/3746/R4-existing-tests.txt` |
| R5 PC ESLint(no-undef=0) + fresh `npm run build` | `frontend-pc/src/utils/settlementPresentation.js`、`frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/tests/settlementPresentation-3746.test.mjs`、`frontend-pc/tests/orderDetail-3515.test.mjs`、`scripts/verify-3746.sh` | `bash scripts/verify-3746.sh r5`（Node 22 `./node_modules/.bin/eslint` + `npm run build`） | fix commit 后干净工作树；Node 22；fresh dist 构建 | linux（Node 22 PC lint/build） | eslint exit 0 且 `no-undef` 计数 0；`npm run build` exit 0；`R5_PC_ESLINT_EXIT=0` `R5_PC_ESLINT_NOUNDEF=0` `R5_PC_BUILD_EXIT=0` `R5_LINT_BUILD_EXIT=0` | `bash scripts/verify-3746.sh r5` → `docs/evidence/3746/R5-eslint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | command | Node 22 `node --test` 纯函数/视图模型与源码静态断言 |
| R2 | render | esbuild + headless Chromium `--dump-dom` 真实 DOM render（截图订单形状/颜色/负例/无客户端合计/legacy 降级） |
| R3 | render | esbuild + headless Chromium `--dump-dom` 真实 DOM render（状态/补缴/渠道/7 组组合回归） |
| R4 | command | Node 22 `node --test` 既有 3515 翻转 + 3516 兼容 + 纯函数单测 + 变异负例 |
| R5 | command | Node 22 PC ESLint（no-undef=0）+ fresh `npm run build` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 纯展示输入：截图账户对象（`points_account` 10/1/9 + 1000/100/900 分；`cash_account` collected 0 / net -200 / direction shortfall / shortfall 200；`payable_account` 100/0/100/100/300）、`payable_block.subtotal=999` 错位 fixture、refund/none 方向对象未知值、`settlement` refund_status 各值、员工 pending/paid/cancelled/transferred 订单、refund methods wechat_pay/cash_withdrawal/gift_points/prepaid/unknown，以及 `tests/orderDetail-3515.test.mjs` 翻转文本 | `bash scripts/verify-3746.sh r1`（`cd frontend-pc && node --test tests/settlementPresentation-3746.test.mjs`） | `docs/evidence/3746/R1-presentation-unit.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_PRESENTATION_EXIT=0` `R1_LABELS_OK=1` `R1_COLORS_OK=1` `R1_FORMAT_OK=1` `R1_READERS_RAW=1` `R1_DIRECTION_OK=1` `R1_STATUS_MAP_OK=1` `R1_STAFF_NOTICE_OK=1` `R1_REFUND_CHANNEL_MAP_OK=1` `R1_SOURCE_GUARD_OK=1` `R1_FLIP_MARKER_OK=1` | 模块出现金额加减/合计/`reduce`/`Math.abs`/`/ 100`/`* 100`、读取 `total_refund`/`net_block`/`fee_items`/`discounted_due`、标签含「乐币账户/现金账户/仅」、点数带负号、方向由符号推算或未知猜测、渠道映射把 `gift_points` 归到现金/微信、`readPayableTotalCents` 用分项求和 → 对应 token 非期望值或测试失败 |
| R2 | 截图订单形状 `fee_detail`（`paid_block` 合同租金 1000/押金 0/阶梯 1×10 天 ¥1.00 每天，`payable_block` 实际租金 100/物流 100/损坏 100/subtotal 300/damage_fee 100，`points_account` 10/1/9 与 1000/100/900 分，`cash_account` collected 0 / net -200 / direction shortfall / shortfall 200，`payable_account` 100+0+100+100=300）与 `settlement`（status completed、refund_status pending、payable_shortfall 200、breakdown prepaid 0）及不影响展示的 legacy `net_block`；另加 `payable_block.subtotal=999`（分项 100×3）错位 fixture 与 legacy 无账户 `fee_detail` fixture | 真实 esbuild + headless Chromium render `OrderDetail`（`MemoryRouter` `/orders/:id` + fetch stub）；runner `bash scripts/verify-3746.sh r2` | `docs/evidence/3746/R2-screenshot-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_UI_EXIT=0` `R2_FOUR_SECTIONS=1` `R2_SCREENSHOT_PAID=1` `R2_SCREENSHOT_PAYABLE=1` `R2_SCREENSHOT_SPLIT_POINTS=1` `R2_SCREENSHOT_SPLIT_CASH=1` `R2_NEGATIVES=1` `R2_COLOR_SEMANTICS=1` `R2_NO_CLIENT_SUM=1` `R2_LEGACY_DEGRADE=1` `R2_NO_JS_ERRORS=1` | 渲染旧 `net_block` 应退款/应补缴；出现「应退款」「乐币账户」「现金账户」「-1 点」「退款合计」「净额」「（折后）应付」「仅」「押金退款中」「退款 · 微信」；同时出现应退现金与应补缴现金；颜色语义错误（损坏赔偿非红/退还非绿/合计非黑/面值或零值非灰/徽标非橙）；前端用分项求和覆盖 subtotal 显示 ¥3.00 而非 ¥9.99；legacy 无账户崩溃或渲染 `net_block`；任一 JS error → 对应 token 非期望值 |
| R3 | 订单对象集合：`deposit_refunding`+`refunding`；`completed`+`completed`+cash direction refund（cash_refundable 500）；`completed`+`completed`+none+refund_points 2；`completed`+`completed`+none 无退；`completed`+`failed`；`completed`+`payable_shortfall` 2500；`completed`+无 `payable_shortfall`+`cash_shortfall_cents` 200（已补缴）；`cancelled`+同字段；收支记录 fixture（`payment_records` jsapi 1000/waived 100；`refund_records` wechat_pay 500/cash_withdrawal 100/gift_points 200/prepaid 100/unknown 10）；7 组组合 fixture（纯现金/纯乐币取消/只退押金/退乐币+退现金/退乐币+补现金/仅补现金/仅退乐币） | 真实 esbuild + headless Chromium render `OrderDetail` 多场景顺序 mount/unmount；runner `bash scripts/verify-3746.sh r3` | `docs/evidence/3746/R3-status-regression-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UI_EXIT=0` `R3_STATUS_BADGE_MAP=1` `R3_REFUND_STATUS_CALLBACK=1` `R3_SHORTFALL_ANY_STATUS=1` `R3_STAFF_SHORTFALL_NOTICE=1` `R3_REFUND_CHANNEL_GROUPS=1` `R3_CASH_DIRECTION_EXCLUSIVE=1` `R3_REGRESSION_COMBOS=1` `R3_NO_JS_ERRORS=1` | refunding 不显示 `结算处理中`/`退款处理中` 或 failed 不显示 `退款失败`；completed+shortfall 不显示 `需补缴`/`待顾客补缴`；已补缴不显示 `顾客已补缴 ¥2.00` 或 cancelled 误显；收支出现 `退款合计`/`净支出`/`退款 · 微信`/`退款（wechat_pay）` 或把渠道并错组；某组合同时出现应退现金与应补缴现金或出现禁词；任一 JS error → 对应 token 非期望值 |
| R4 | fix commit 后干净工作树；更新后的 `orderDetail-3515.test.mjs`（`evaluateFeeBlocks` 新账户展示判定、`evaluateReadOnly` 白名单精确放行 sanctioned 金额修改 PUT、`evaluateNoAmountRecompute` 覆盖账户字段与 `* 2` 变异）、`orderAmountEdit-3516.test.mjs`（既有 4 个断言 + 负例）、`settlementPresentation-3746.test.mjs` | `bash scripts/verify-3746.sh r4`（Node 22 `node --test` 运行三文件） | `docs/evidence/3746/R4-existing-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_NODE_TEST_EXIT=0` `R4_LEGACY_3515_FLIPPED=1` `R4_EXISTING_3516_COMPAT=1` `R4_MUTATION_RED=1` `R4_READONLY_OK=1` `R4_NO_RECOMPUTE_OK=1` | 3515 仍要求 `fee_detail.net_block` 三段或 `evaluateReadOnly` 误杀 sanctioned 金额修改 PUT；该白名单放宽为放行任意 `api.put(`；注入 `api.put('/orders/x', {})` 或 `paid_block.subtotal * 2` 未判红；3516 任一断言失败；翻转标记缺失 → 对应 token 非期望值 |
| R5 | fix commit 后干净工作树；Node 22；4 个变更 PC 源/测试文件；fresh `dist` 构建产物 | `bash scripts/verify-3746.sh r5`（`eslint` changed files `-f json` + `npm run build`） | `docs/evidence/3746/R5-eslint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_PC_ESLINT_EXIT=0` `R5_PC_ESLINT_NOUNDEF=0` `R5_PC_BUILD_EXIT=0` `R5_LINT_BUILD_EXIT=0` | eslint 有 error/no-undef；`npm run build` exit 非 0；任一 token 非期望值 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3746`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 11 token；R2 11 token；R3 9 token；R4 6 token；R5 4 token（与 Evidence Contract 逐字一致，无计划外 token 作为合同断言）。
- title/section order：真实 DOM 中 `settlement-section-paid` → `settlement-section-payable` → `settlement-section-split` → `settlement-section-status` 顺序；`分账结算` 下 `乐币明细` 在 `现金明细` 之前；文案逐字：`实付部分`、`实际应付部分`、`分账结算`、`乐币明细`、`现金明细`、`结算状态与操作`、`损坏赔偿`、`合计实付`、`实际应付合计`、`支付构成`、`乐币消耗`、`现金实付`、`现金应付`、`使用乐币`、`本单消耗`、`退还乐币`、`已收现金`、`应退现金`、`应补缴现金`、`无需现金退补`、`其中：逾期费`、`其中：物流费`、`其中：损坏赔偿`、`需补缴`、`待顾客补缴`、`顾客已补缴`、`待补缴`、`结算处理中`、`退款处理中`、`退款失败`、`已退款`、`已完成`、`无需退款`、`现金退款`、`乐币退还`、`其他`、`现金退款（微信）`、`预付点`。
- language / forbidden：用户面禁止「应退款」「乐币账户」「现金账户」「-1 点」「-9 点」「退款合计」「净支出」「净额」「（折后）应付」「仅」「押金退款中」「退款 · 微信」「退款（wechat_pay）」；`使用乐币`/`本单消耗`/`退还乐币` 点数不带负号。
- derived values：验证「不推算」——`payable_block.subtotal=999` 时显示 `实际应付合计 ¥9.99`（非分项 100+100+100 的 ¥3.00）；方向标签只由 `net_cash_direction` 映射（未知不显示）；员工已补缴 `¥X` 的 X = `fee_detail.cash_account.cash_shortfall_cents`（`payable_shortfall` 不再 >0 且订单非 cancelled/transferred）。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3746` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；pre-ready P5/P20 按既有规则。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3746/R1-presentation-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3746/R2-screenshot-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3746/R3-status-regression-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3746/R4-existing-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3746/R5-eslint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3746.sh r1` | `docs/evidence/3746/R1-presentation-unit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_PRESENTATION_EXIT=0` `R1_LABELS_OK=1` `R1_COLORS_OK=1` `R1_FORMAT_OK=1` `R1_READERS_RAW=1` `R1_DIRECTION_OK=1` `R1_STATUS_MAP_OK=1` `R1_STAFF_NOTICE_OK=1` `R1_REFUND_CHANNEL_MAP_OK=1` `R1_SOURCE_GUARD_OK=1` `R1_FLIP_MARKER_OK=1` | 同左 | 模块含金额算术/`reduce`/`Math.abs`/`/ 100`/`* 100`/读取旧混合字段/禁词/负号点数/方向两显或符号推算/渠道映射归错类/翻转标记缺失；任一 token 非期望值或测试失败 | dev |
| R2 | `bash scripts/verify-3746.sh r2` | `docs/evidence/3746/R2-screenshot-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_UI_EXIT=0` `R2_FOUR_SECTIONS=1` `R2_SCREENSHOT_PAID=1` `R2_SCREENSHOT_PAYABLE=1` `R2_SCREENSHOT_SPLIT_POINTS=1` `R2_SCREENSHOT_SPLIT_CASH=1` `R2_NEGATIVES=1` `R2_COLOR_SEMANTICS=1` `R2_NO_CLIENT_SUM=1` `R2_LEGACY_DEGRADE=1` `R2_NO_JS_ERRORS=1` | 同左 | 四段结构/金额/文案缺失；渲染旧 net_block/混合方向；出现应退款/乐币账户/现金账户/-1点/退款合计/净额/折后应付/仅/押金退款中/退款·微信；颜色语义反；客户端求和覆盖 subtotal 显示 ¥3.00；legacy 无账户崩溃或渲染 net_block；JS error；任一 token 非期望值 | dev |
| R3 | `bash scripts/verify-3746.sh r3` | `docs/evidence/3746/R3-status-regression-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UI_EXIT=0` `R3_STATUS_BADGE_MAP=1` `R3_REFUND_STATUS_CALLBACK=1` `R3_SHORTFALL_ANY_STATUS=1` `R3_STAFF_SHORTFALL_NOTICE=1` `R3_REFUND_CHANNEL_GROUPS=1` `R3_CASH_DIRECTION_EXCLUSIVE=1` `R3_REGRESSION_COMBOS=1` `R3_NO_JS_ERRORS=1` | 同左 | 状态徽标/退款状态回调前后错；completed+shortfall 隐藏需补缴/待顾客补缴；已补缴提示错误/cancelled 误显；收支出现退款合计/净支出/退款·微信/退款（wechat_pay）或渠道归错组；任一组合双方向或禁词；JS error；任一 token 非期望值 | dev |
| R4 | `bash scripts/verify-3746.sh r4` | `docs/evidence/3746/R4-existing-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_NODE_TEST_EXIT=0` `R4_LEGACY_3515_FLIPPED=1` `R4_EXISTING_3516_COMPAT=1` `R4_MUTATION_RED=1` `R4_READONLY_OK=1` `R4_NO_RECOMPUTE_OK=1` | 同左 | 3515 仍要求 net_block 三段或只读误杀 sanctioned 金额修改 PUT 或白名单放宽到任意 put；注入额外写调用/金额 *2 未判红；3516 任一断言失败；翻转标记缺失；任一 token 非期望值 | dev |
| R5 | `bash scripts/verify-3746.sh r5` | `docs/evidence/3746/R5-eslint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_PC_ESLINT_EXIT=0` `R5_PC_ESLINT_NOUNDEF=0` `R5_PC_BUILD_EXIT=0` `R5_LINT_BUILD_EXIT=0` | 同左 | eslint 有 error/no-undef；`npm run build` 非 0；任一 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3746 正文（范围/功能要求 1–7/验收要点）；② 父单 #3711 正文与评论原型（仅视觉/信息结构参考，禁止照搬 HTML/CSS/JS）；③ 前置 #3709/#3710 已 `status:done` 并合入 `origin/develop@98aaa8a65`，字段口径以 `backend/handlers/order.go:405-470,619-641,727-800,850-870`、`backend/handlers/user_settlement.go:1228-1262,1327-1500`、`docs/spec/api/api.md:3998-4068` 为准；④ 现有页面/测试真值：§0 F2–F9（`frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/tests/orderDetail-3515.test.mjs`、`frontend-pc/tests/orderAmountEdit-3516.test.mjs`）；⑤ 共享展示契约 owner 归属：`frontend-pc/src/utils/settlementPresentation.js` 由本单创建并单一持有；移动端 #3747 的 `settlementPresentation.mjs` 属独立包，不跨包引用/复制。
- **差异核对**：`git fetch origin --prune`；`origin/develop`=`98aaa8a654d9651d81f0de84867b505310c356b3` 已含 #3709/#3710；本单不改后端/文档/移动端。若 `/work` 发现基线已漂移/同文件存在冲突修改（例如 #3747 误触 PC），按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改后端路由，仅消费/保持既有端点）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go`；`handlers.GetOrder` | 读取 `fee_detail`（`paid_block`/`payable_block`/`points_account`/`cash_account`/`payable_account`）、`settlement`（`refund_status`/`payable_shortfall`/`breakdown.prepaid_points_used_cents`）、`payment_records`、`refund_records` |
| `GET /api/orders/:id/logs` | `backend/main.go`；`handlers.GetOrderLogs` | 既有分页日志拉取（不改） |
| `GET /api/public/instruments/:id` | `backend/main.go`；`handlers.GetPublicInstrument` | 既有乐器信息卡片（不改） |
| `GET /api/orders/:id/agreement` | `backend/main.go`；`handlers.GetOrderAgreement` | 既有担保协议只读卡片（不改） |
| `PUT /api/orders/:id/amounts` | `backend/main.go:431`；`handlers.UpdateOrderAmounts` | 既有 #3516「修改金额」唯一写入口（不改，仅在只读负例白名单精确放行） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3746/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Node/npm/build/eslint/全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点执行。盲区：headless Chromium DOM 验证文案/顺序/颜色/testid/事件，不证明真实浏览器字体与像素排版；Chromium 缺失由 runner exit 2 判 FAIL 不 SKIP；eslint 配置忽略 `**/*.test.js`/`jsx` 但显式指定 `.mjs` 测试文件仍可扫描（若配置忽略则至少保证源文件 no-undef=0）。
- **执行顺序**：先建 `settlementPresentation.js` + 纯函数单测 → 改 `OrderDetail.jsx` → 翻转 `orderDetail-3515.test.mjs` → 新增 `verify-3746-ui.mjs` 与 `verify-3746.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3746.sh all` → 生成 `docs/evidence/3746/plan.md`/`evidence.json`/`pre-ready-3746.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 展示契约单一 owner：`frontend-pc/src/utils/settlementPresentation.js`；只用标签/颜色/格式化/后端字段直读/状态与渠道映射；禁止金额合计/差额/方向推算（无 `reduce`/算术/`/ 100`/`* 100`/`Math.abs`，统一 `formatCents`） | Architect（Issue 正文 + #3711） | 已锁定：R1 `R1_LABELS_OK`/`R1_COLORS_OK`/`R1_FORMAT_OK`/`R1_READERS_RAW`/`R1_SOURCE_GUARD_OK`；R2 `R2_NO_CLIENT_SUM=1` | 无 |
| D2 四段顺序与数据源：实付部分 → 实际应付部分 → 分账结算（乐币明细+现金明细）→ 结算状态与操作；只读 `fee_detail.*` + `settlement` 真实字段，删除旧 `net_block.direction` 净额段与 `（折后）应付` 行 | Architect（Issue 功能 1/2/5 + #3711） | 已锁定：R2 四段/截图/负例 tokens；R1 源码扫描无旧混合字段 | 无 |
| D3 实际应付合计/损坏赔偿/（折后）应付：合计取 `payable_block.subtotal`（缺失回退 `payable_account.payable_total_cents`，不加法）；损坏赔偿取 `payable_block.damage_fee.amount`（缺失回退 `payable_account.damage_fee_cents`）；移除 `（折后）应付` 行 | Architect（Issue 功能 2/4） | 已锁定：R2 `R2_SCREENSHOT_PAYABLE=1` `R2_NO_CLIENT_SUM=1`；负例无 `（折后）应付` | 无 |
| D4 支付构成口径：实付 → 乐币消耗 `points_account.used_points/used_cents` + 现金实付 `cash_account.cash_paid_collected_cents`；实际应付 → 乐币消耗 `points_account.consumed_points/consumed_cents` + 现金应付 `cash_account.cash_shortfall_cents`（执行应补缴；无补缴时 ¥0.00，不推算）；预付点仅当 `settlement.breakdown.prepaid_points_used_cents > 0` 时显示 `预付点 ¥X`；零值灰 | Architect（Issue 功能 3/4 + #3709 字段） | 已锁定：R2 `R2_SCREENSHOT_PAID=1` `R2_SCREENSHOT_PAYABLE=1`；D2 不推算 | 无 |
| D5 现金方向唯一判定：只读 `cash_account.net_cash_direction`（`refund`/`shortfall`/`none`），缺失/未知时不显示方向行；不按 `net_cash_cents` 符号或 `total_refund` 推算；`shortfall` 明细只展示 `payable_account` 的 >0 逾期/物流/损坏分项；两方向互斥 | Architect（Issue 功能 5 + #3709/#3711） | 已锁定：R1 `R1_DIRECTION_OK=1`；R2 `R2_SCREENSHOT_SPLIT_CASH=1`；R3 `R3_CASH_DIRECTION_EXCLUSIVE=1` | 无 |
| D6 状态与退款文案：徽标 `settlementStatusBadge`（待补缴 orange > 结算处理中 orange > 退款失败 red > 已退款/已完成 green > 处理中 orange）；退款状态 `refunding`→退款处理中、`failed`→退款失败、`completed`+现金方向 refund→已退款、completed+仅退乐币→已完成、completed+无退补→无需退款、`pending`+shortfall→待补缴、`pending`→处理中、legacy 无账户按 `cash_refundable/prepaid_refunded/gift_points_refunded > 0` 兼容；不写「仅」；与 #3747 D6 保持一致 | Architect（Issue 功能 6 + #3710/#3711） | 已锁定：R3 `R3_STATUS_BADGE_MAP=1` `R3_REFUND_STATUS_CALLBACK=1`；R4 `R4_EXISTING_3516_COMPAT=1` | 无 |
| D7 补缴与员工交互：`payable_shortfall > 0` 任意订单状态（含 completed）展示 `需补缴 ¥X` + `待顾客补缴`；PC 只读详情页无退款按钮/退款 API（唯一写入口为 #3516 修改金额），故「员工端不禁用退款按钮」在 PC 为 N/A——不新增按钮/接口，不破坏既有只读边界；不显示 `去补缴`（PC 员工端无顾客支付页） | Architect（Issue 功能 6 + F5 现状） | 已锁定：R3 `R3_SHORTFALL_ANY_STATUS=1`；R4 `R4_READONLY_OK=1` | 无 |
| D8 颜色语义（统一 `SETTLEMENT_COLORS` 内联 `style.color`，复用现有 Card/Descriptions 布局）：black `#000000` 中性事实与总额（合同/实际租金、实际应付合计、合计实付、非零已收现金、消耗乐币）；gray `#71717a` 明细/面值/括号/零值；green `#16a34a` 优惠/退还（优惠券抵扣、退还乐币、应退现金、顾客已补缴）；red `#ef4444` 收费/扣款/需补缴（损坏赔偿、逾期费、应补缴现金、需补缴）；blue `#2563eb` 仅链接不用于金额；orange `#f59e0b` 状态（待补缴、结算处理中、处理中） | Architect（Issue 功能 7 + #3711） | 已锁定：R1 `R1_COLORS_OK=1`；R2 `R2_COLOR_SEMANTICS=1` | 无 |
| D9 收支记录渠道分列：`groupRefundRecords`/`refundChannelOf`（cash=wechat_pay/cash_withdrawal；points=gift_points；prepaid 及其他/空=other）按 `现金退款/乐币退还/其他` 分组标题渲染逐条退款记录（行标签 `现金退款（微信）`/`现金退款`/`乐币退还`/`预付点`/`退款`）；`payment_records` 逐条用既有中文支付方式映射；任意状态只要记录非空即渲染；删除/禁止 `退款合计`、`净支出`、`退款 · 微信`、`退款（wechat_pay）` | Architect（Issue 功能 5/6 + #3584 兼容） | 已锁定：R1 `R1_REFUND_CHANNEL_MAP_OK=1`；R3 `R3_REFUND_CHANNEL_GROUPS=1` | 无 |
| D10 员工「顾客已补缴 ¥X」取值依据（不新造后端字段/不计算）：#3710 `GetOrder` 在 `ListPendingObligations` 返回真实 pending 行时写入 `settlement.payable_shortfall`（`backend/handlers/order.go:619-641`）；补缴到账后 `settleShortfallPaymentTx` 关闭 pending 记录并 `applyShortfallSettlement` 更新 settlement 状态/现金属性但保留落库 breakdown 快照，`GetOrder` 的 `fee_detail` 从结算 breakdown 返回 `cash_account.cash_shortfall_cents`（`backend/handlers/user_settlement.go:2085-2250` 与 `order.go:405-470`）；`cancelled`/`transferred` 属 reaper 残留排除项（`backend/services/settlement_obligations.go:52-120`）。因此：当 `settlement.payable_shortfall` 不再 >0，且 `fee_detail.cash_account.cash_shortfall_cents > 0`，且订单非 `cancelled`/`transferred` → 员工侧显示 `顾客已补缴 ¥${formatCents(cash_shortfall_cents)}`；仍 pending 时显示 `待顾客补缴`；无 shortfall 快照或已取消/过户不显示 | Architect（Issue 功能 6 + #3710 真实字段） | 已锁定：R1 `R1_STAFF_NOTICE_OK=1`；R3 `R3_STAFF_SHORTFALL_NOTICE=1` | 无 |
| D11 Legacy 降级：`fee_detail` 缺 `points_account`/`cash_account`/`payable_account`（历史夹具/旧订单）时渲染既有 `paid_block`/`payable_block` 行（不渲染支付构成/分账结算/缺省损坏行），不渲染旧 `net_block` 差额行；settlement 仍按 legacy 退款状态兼容；不崩溃 | Architect（既有旧夹具 + 渐进降级） | 已锁定：R2 `R2_LEGACY_DEGRADE=1` | 无 |
| D12 范围边界：不改后端计算/字段/路由；不改 `docs/spec/ui/ui.md`（#3745 负责）或 `docs/spec/api/api.md`；不改移动端 Payment/ReturnSettlement/MessageDetail/OrderDetail（#3747/#3748 负责）；不改 PC 其他页面；不引入新设计系统/依赖/原型代码 | Architect（父单拆分 + 子单范围） | 已锁定：R5 `R5_PC_BUILD_EXIT=0`；Files 不含范围外文件 | 无 |
| D13 检查模块/标签登记：`WARN:CHECK_UNKNOWN_TAG frontend`/`status:todo` 为流程/框架标签；selector 返回 5 模块（baseline 3 + diag-feasibility + fn-contract-check）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |
| D14 既有 3515 测试基线修正与翻转：`evaluateReadOnly` 精确放行 #3516 sanctioned `api.put('/orders/' + order.id + '/amounts', body)`（其余写调用仍判红）；`evaluateFeeBlocks` 以账户展示 reader + 不读取 `net_block` 计第三项保持 `PC_FEE_BLOCKS=3`；`evaluateNoAmountRecompute` 覆盖账户字段并保留 `* 2` 变异红；不修改 #3516 任何断言 | Architect（§0 F6/F7 现状 + 语义变更强制翻转） | 已锁定：R4 `R4_LEGACY_3515_FLIPPED=1` `R4_EXISTING_3516_COMPAT=1` `R4_MUTATION_RED=1` `R4_READONLY_OK=1` `R4_NO_RECOMPUTE_OK=1` | 无 |
| D15 语义权威 = `target_semantics`：以 #3711 正文四段式分账口径 + #3709/#3710 真实后端字段为准；historical PC `fee_detail.net_block` 显示口径被本单 supersede（旧断言在 D14 翻转） | Architect（#3711 + #3709/#3710） | 已锁定：R2/R3 负例与 R4 翻转 | 无 |

## Out of Scope

- 不修改任何后端代码/字段/路由/计算（#3709/#3710 已定稿）；不新造后端字段（含「顾客已补缴」字段）；不改数据库模型/迁移。
- 不改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md` 或其它规格/用例文档（#3745 文档子任务负责）。
- 不改移动端 `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`Payment`、`ReturnSettlement`、`MessageDetail` 或移动端 `settlementPresentation.mjs`（#3747/#3748 负责）；不复制/跨包引用移动端模块。
- 不改 PC 其他页面（OrderManagement、WarehouseManagement 等）；不在 PC 详情页新增退款按钮、顾客支付跳转或任何新写接口/路由（保持只读边界，除既有 #3516 修改金额）。
- 不复制/照搬原型 HTML/CSS/JS；不引入新设计系统/测试框架/依赖；不重构无关卡片/组件/日志/履约区块（除金额明细与结算状态/收支展示必要改动）。
- 不把全量 `npm run build`/全量测试放入 R1–R4 行级命令；行级只跑定向 node --test、headless Chromium DOM、eslint 与 fresh PC build（全量回归由父/批次 gate 承担）。

### Workload

- Size: M
- Basis: 1 个新增 PC 展示契约 util + 1 个页面改版 + 1 个新纯函数测试 + 1 个既有测试翻转修正 + 1 个真实 DOM 证据脚本 + 1 个 evidence runner + 5 行证据与 pre-ready/evidence 产物；无后端/迁移/新端点/新页面；涉及展示契约、页面四段式改版、真实 DOM 渲染与既有测试兼容
- Confidence: high

### Files（变更文件清单）

实现与工具：

- `frontend-pc/src/utils/settlementPresentation.js`
- `frontend-pc/src/pages/OrderDetail.jsx`

测试与证据 runner：

- `frontend-pc/tests/settlementPresentation-3746.test.mjs`
- `frontend-pc/tests/orderDetail-3515.test.mjs`
- `scripts/verify-3746-ui.mjs`
- `scripts/verify-3746.sh`

证据与报告：

- `docs/evidence/3746/R1-presentation-unit.txt`
- `docs/evidence/3746/R2-screenshot-dom.txt`
- `docs/evidence/3746/R3-status-regression-dom.txt`
- `docs/evidence/3746/R4-existing-tests.txt`
- `docs/evidence/3746/R5-eslint-build.txt`
- `docs/evidence/3746/plan.md`
- `docs/evidence/3746/evidence.json`
- `docs/evidence/3746/pre-ready-3746.json`

*Model: deepseek-v4.1-flash*

