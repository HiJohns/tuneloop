## Accepted Plan (Rev 1)

Issue: #3747 — [Sub-task of #3711] 移动端分账户展示基础 + 订单详情 H5/weapp 四段式改版
Checks-Index: v1
Tags: code:js, ui, frontend, status:todo

> **selector（唯一权威）**：`bash scripts/select-checks.sh --tags "code:js,ui,frontend,status:todo" --files "frontend-mobile/src/utils/settlementPresentation.mjs,frontend-mobile/src/utils/settlementPresentation.test.mjs,frontend-mobile/src/utils/refundDisplay.js,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx,frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG status:todo`（流程/非业务标签，登记于 Decision Lock D13，不静默忽略）。
> * `WARN:CHECK_CAP dropped=frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,frontend-diag.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：`frontend-ui-interaction-check` / `render-smoke-check` / `frontend-diag` 由 R2/R3 的真实 `render(` + `fireEvent` + `screen` 断言承担；`i18n-scan` 不新增页面文案映射以外的硬编码诊断；`presentation-contract` 的共享展示契约由本单 `settlementPresentation.mjs` 单一 owner 承担，并由子任务 #3748/#3746 复用/继承；`ux-walkthrough` 由 R3 组合回归承担；`api-path-check` 本单不新增端点；`rich-content-check` 无富文本改动）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / `selector` / `api-endpoint-check` / `plan-lint`），未运行 `vitest` / `node --test` / `npm run build` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期证据由 `/work` 在 heavy 结点生成。
> * **上下文修正**：Issue body 原 `依赖:` 行带 prose `#3709/#3710` 导致 `work_deps.sh --lint-decl` 报 `E_DEPENDENCY_PARSE`；已将该行规范化为 `依赖: 无`，并把“前置 #3709/#3710 已 done 合入 develop（非阻塞）”移入独立说明段，不改变任何需求语义。

## 0. 现状核对（只读，baseline `origin/develop` @ `98aaa8a65`，已含 #3709/#3710）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | 订单详情 `fee_detail` 已返回 `paid_block` / `payable_block`（含 `damage_fee`、与 `payable_account.payable_total_cents` 逐分相等的 `subtotal`）/ `net_block` / `points_account` / `cash_account` / `payable_account`；`settlement` 返回 `refund_status`（`pending/refunding/completed/failed`）与真实 pending `payable_shortfall`（任意订单状态，含 completed） | `backend/handlers/order.go:405-470,619-641`；`backend/handlers/user_settlement.go:1228-1262,1327-1500`；`docs/spec/api/api.md:3998-4068` | 前端改版只消费这些真实字段即可，无需后端改动/新字段 |
| F2 | H5 `frontend-mobile/src/pages/OrderDetail.jsx` 仍按旧「实付段/应付段/结算差额（`net_block.direction` 应退款/应补缴）」渲染；`damage_fee` 无行；无「分账结算」乐币/现金明细；无支付构成行；仍渲染 `（折后）应付` | `frontend-mobile/src/pages/OrderDetail.jsx:605-716` | 与本单四段式、无混合方向/合计要求冲突 |
| F3 | weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 同旧结构，且每行用本地 `Row`；存在旧「退款合计」块读取 `settlement.total_refund/cash_refundable/gift_points_refunded` 混加口径 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:579-740`；`frontend-mobile/src/pages/OrderDetail.jsx:767-795` | 需改为四段式并去掉跨账户混合「退款合计」 |
| F4 | 收支记录：H5/weapp 使用 `utils/refundDisplay.js` 的 `formatRefundMethodLabel` 渲染 `refund_records`（#3584 已分渠道为 `cash_refundable` / `gift_points` / `prepaid` 行）；但下方仍输出跨账户混合 `退款合计`（filter 后求和的 `refund_records`）与 `净支出`（`paid - refunded` 混加乐币面值） | `frontend-mobile/src/pages/OrderDetail.jsx:1036-1075`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:742-775`；`frontend-mobile/src/utils/refundDisplay.js:1-14` | 违反「不展示跨账户混合退款合计/净额」；需扩展渠道分组并移除混合合计 |
| F5 | 结算状态区 H5/weapp 已按 #3710 将 `deposit_refunding` 文案映射为「结算处理中」，`refund_status` 映射「已退款/无需退款/退款处理中/退款失败/待补缴/处理中」；`payable_shortfall > 0` 已按任意状态展示「需补缴」+ 顾客「去补缴」/ 员工「待顾客补缴」；员工退款按钮仅由 `refund_status==='refunding'`/`actionLoading` 禁用，不由 shortfall 禁用 | `frontend-mobile/src/pages/OrderDetail.jsx:962-1006,1250`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:701-738,1111` | 保留既有语义并纳入四段式「结算状态与操作」；需补「员工侧顾客已补缴 ¥X」提示与状态徽标 |
| F6 | 「预付点（如有）」所需 `prepaid_points_used_cents` 已在 `settlement.breakdown`（#3709 顶层字段）存在；`fee_detail` 本身未透传该键 | `backend/handlers/user_settlement.go:103`；`backend/handlers/order.go:259-263`（`settlement.breakdown`） | 仅当 `settlement.breakdown.prepaid_points_used_cents > 0` 时展示预付点行；不新造后端字段 |
| F7 | 既有 page-smoke：`order-refund-split-3584.test.jsx` 断言旧「现金退款/乐币退还/退款合计 ¥6.60」settlement 区块；`order-detail-shortfall-staff-3609.test.jsx`、`order-detail-refund-staff-3619.test.jsx`、`order-detail-settlement-status-3710.test.jsx` 依赖「结算状态」子串/待顾客补缴/无去补缴/员工退款处理中/无需退款等既有文案；`damage-receipt-3602.test.jsx` 使用无分账户字段的旧 `fee_detail` 夹具 | `frontend-mobile/scripts/page-smoke/*.jsx` | 旧 3584 混合合计断言必须翻转；其余需保持兼容；旧 fee_detail 夹具需优雅降级不崩溃 |
| F8 | 移动端尚无共享结算展示模块（标签/颜色/格式化单一 owner） | `frontend-mobile/src/utils/` | 本单建立 `settlementPresentation.mjs` 供本单与 #3748 复用；禁止页面内重复定义标签/颜色/格式化 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 建立移动端共享展示单源模块（仅标签/颜色/格式化，禁止金额合计/差额/方向推算） | 新增 `frontend-mobile/src/utils/settlementPresentation.mjs`：导出 `SETTLEMENT_TEXT`、`SETTLEMENT_COLORS`、`formatMoney`、`formatPoints`、`formatPointFace`、`netCashDirectionLabel`、`settlementStatusBadge`、`refundStatusText`、`staffShortfallNotice`、`hasSettlementAccounts`、`readPaidComposition`、`readPayableComposition`、`readSplitAccounts`、`readPayableDamageCents`、`cashShortfallDetailRows`；所有金额/点数直接取后端字段并格式化，模块内无 `reduce`/加减乘除/`/100`/`*100`/`Math.abs`/方向符号推断；颜色常量仅供两端内联 `style.color` 消费 |
| 1. 订单详情金额区统一四段式顺序（实付部分 → 实际应付部分 → 分账结算[乐币明细+现金明细] → 结算状态与操作） | 改造 H5/weapp `OrderDetail`：费用卡片依次渲染 `实付部分`、`实际应付部分`、`分账结算`（内含 `乐币明细`、`现金明细`），随后「结算状态与操作」卡片；段落/关键行加 `data-testid`（`settlement-section-paid/payable/split/status`、`amount-*`、`settlement-status-badge` 等）供 R2/R3 真实渲染断言 |
| 2. 只读后端分账户字段；不依赖旧 `net_block`/`total_refund`；不做合计/差额/方向推算；不展示跨账户混合合计 | 四段式只读 `fee_detail.paid_block/payable_block/points_account/cash_account/payable_account`、`settlement.refund_status/payable_shortfall`、`settlement.breakdown.prepaid_points_used_cents`；删除旧 `net_block.direction` 结算差额行与旧 settlement `退款合计`/`净支出` 行；`（折后）应付` 行移除（实际应付合计已含券后口径且相同不重复展示）；现金方向唯一读 `cash_account.net_cash_direction`（缺失时完全不显示方向行，不按符号推算）；`实际应付合计` 只读 `payable_block.subtotal`（缺失才回退 `payable_account.payable_total_cents`，不做加法） |
| 3. 实付部分（合同租金含日期/阶梯、优惠券、押金 0 免押金、续费阶梯与优惠、合计实付、支付构成） | 保留既有 `paid_block` 行结构（含 tiers/renewals/discount）；`合计实付` 读 `paid_block.subtotal`；新增 `支付构成` 行（`data-testid="settlement-paid-composition"`）：`乐币消耗 ${used_points} 点（面值 ¥${formatCents(used_cents)}）`（`points_account`）、`现金实付 ¥${formatCents(cash_paid_collected_cents)}`（`cash_account`）；`预付点 ¥X` 仅当 `settlement.breakdown.prepaid_points_used_cents > 0` 时展示 |
| 4. 实际应付部分（实际租金阶梯、优惠券、逾期费、物流费、损坏赔偿、合计、支付构成、不重复折后应付） | 保留实际租金/阶梯/优惠券/逾期费/物流费（含 #1934 `logistics_fee_total` 既有覆盖）；新增 `损坏赔偿` 行（`payable_block.damage_fee.amount`，缺失回退 `payable_account.damage_fee_cents`，红色）；`实际应付合计` 读 `payable_block.subtotal`；新增 `支付构成` 行（`data-testid="settlement-payable-composition"`）：`乐币消耗 ${consumed_points} 点（面值 ¥${formatCents(consumed_cents)}）` + `现金应付 ¥${formatCents(cash_shortfall_cents)}`；移除 `（折后）应付` 行 |
| 5. 分账结算：乐币明细（使用/本单消耗/退还，点数不写负号，附面值）；现金明细（固定已收现金，唯一方向 refund/shortfall/none，shortfall 含逾期/物流/损坏赔偿明细）；不得「乐币账户/现金账户」；不得跨账户合计 | 新增 `分账结算` 段：`乐币明细` 三行 `使用乐币`=`used_points` 点、`本单消耗`=`consumed_points` 点（面值 `consumed_cents`）、`退还乐币`=`refund_points` 点（面值 `refund_cents`），点数直接展示无负号，列标题禁「账户」；`现金明细`：`已收现金`=`cash_paid_collected_cents`；按 `net_cash_direction` 单分支渲染 `应退现金`（`cash_refundable_cents`，绿）或 `应补缴现金`（`cash_shortfall_cents`，红；下方 indent 明细行取 `payable_account.overdue_fee_cents`/`shipping_fee_cents`/`damage_fee_cents`，仅 >0 时显示 `其中：逾期费`/`其中：物流费`/`其中：损坏赔偿`）或 `无需现金退补`（灰）；两方向绝不同时渲染 |
| 6. 结算状态与操作：状态徽标；退款状态按回调前后；`payable_shortfall > 0` 任意订单状态展示需补缴与顾客「去补缴」（weapp 路由对应）；员工只提示待补缴且不禁用退款按钮；顾客补缴后提示「顾客已补缴 ¥X」；收支记录按渠道分列（现金退款/乐币退还/其他） | 结算状态卡改名 `结算状态与操作`（`data-testid="settlement-section-status"`）：新增状态徽标（`settlementStatusBadge`：待补缴 > 结算处理中 > 退款失败 > 已退款/已完成 > 处理中，橙/红语义）；保留退款状态行（`refundStatusText`：`refunding`=退款处理中、`failed`=退款失败、`completed`+现金方向 refund=已退款、completed+仅退乐币=已完成、completed+无退补且无账户旧夹具=无需退款兼容、`pending`+shortfall=待补缴、`pending`=处理中）；`payable_shortfall > 0` 保持任意状态渲染顾客 `去补缴 ¥X`（H5 `/payment?type=payment_shortfall&id=...`；weapp `/pages-weapp/payment/index?type=payment_shortfall&id=...`）或员工 `待顾客补缴`；员工退款按钮保持仅 `refunding/actionLoading` 门控，不因 shortfall 禁用；员工已补缴提示由 `staffShortfallNotice` 判定（见 D10）显示 `顾客已补缴 ¥X`；扩展 `refundDisplay.js`（`REFUND_CHANNEL_LABELS`、`refundChannelOf`）并把收支记录的退款行按 `现金退款`/`乐币退还`/`其他` 分组标题渲染，行标签仍用 `formatRefundMethodLabel`（保持 `现金退款（微信）`/`乐币退还`/`预付点`/`退款` 既有映射），删除 `退款合计` 与 `净支出` 混合行 |
| 7. 文案与颜色语义严格按 #3711；复用现有样式体系，不引入独立样式/设计系统 | 新/改行统一用 `SETTLEMENT_COLORS` 内联 `color`（black `#000`、gray `#71717a`、green `#16a34a`、red `#ef4444`、blue `#2563eb` 仅链接、orange `#f59e0b` 状态），沿用现有卡片/字号/Tailwind 布局；文案禁「乐币账户」「现金账户」「仅」，损坏赔偿统一文案，颜色语义见 D8 |
| 8. H5 与 weapp 行为一致；weapp 不新增原生 HTML 交互/媒体标签；不改后端计算、不改 `docs/spec/ui/ui.md` | 两端共同 import `settlementPresentation.mjs` 与 `refundDisplay.js`；weapp 继续只用 Taro 组件（View/Text/Button/ScrollView/Image/Input/Textarea），R5 以 `npm run build:weapp` + wxml 原生 HTML 探针验收；不改任何 `backend/**`；不改 `docs/spec/ui/ui.md`（由 #3745 负责） |
| 验收：截图订单形状 fixture H5+weapp 真实渲染断言 + 负例 + 回归场景 + 旧断言翻转 + 证据/Files/Workload | 新增 `order-detail-settlement-3747.test.jsx`（R2/R3，含截图订单形状与 7 组回归/H5+weapp 双端真实 `render`/`screen`/`fireEvent`）；新增纯函数 `settlementPresentation.test.mjs`（R1）；翻转并更新 `order-refund-split-3584.test.jsx`（R4）；R5 跑 eslint + build:h5/weapp + wxml 探针；证据由 `scripts/verify-3747.sh r1..r5` 持久化于 `docs/evidence/3747/` |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/utils/settlementPresentation.mjs`（新增；移动端展示契约单一 owner）

- 只做「标签 / 颜色 / 格式化 / 后端字段读取映射」，**禁止金额合计、差额、方向推算**：
  - 不出现 `reduce(`、`+`/`-`/`*`/`/` 对金额/点数做运算、`Math.abs`、`/ 100`、`* 100`、`total_refund`、`net_block`、`fee_items` 读取；金额转换统一调用 `utils/money.js` 的 `formatCents`。
- 导出（供本单与 #3748 复用，名称稳定）：
  - `SETTLEMENT_TEXT`：`sections: { paid: '实付部分', payable: '实际应付部分', split: '分账结算', status: '结算状态与操作' }`；`split: { points: '乐币明细', cash: '现金明细' }`；行标签常量（`合同租金`、`押金`、`押金：免押金`、`续费`、`优惠券抵扣`、`合计实付`、`实际租金`、`逾期费`、`物流费`、`损坏赔偿`、`实际应付合计`、`支付构成`、`乐币消耗`、`现金实付`、`现金应付`、`预付点`、`使用乐币`、`本单消耗`、`退还乐币`、`已收现金`、`应退现金`、`应补缴现金`、`无需现金退补`、`其中：逾期费`、`其中：物流费`、`其中：损坏赔偿`、`需补缴`、`去补缴`、`待顾客补缴`、`顾客已补缴`、`退款处理中`、`退款失败`、`已退款`、`已完成`、`无需退款`、`待补缴`、`结算处理中`、`处理中`、`退款状态`）。
  - `SETTLEMENT_COLORS = { black: '#000000', gray: '#71717a', green: '#16a34a', red: '#ef4444', blue: '#2563eb', orange: '#f59e0b' }`（`blue` 仅链接，不用于金额）。
  - `formatMoney(cents)` → `¥${formatCents(cents)}`；`formatPoints(points)` → `${Number(points||0)} 点`（无负号前缀）；`formatPointFace(points, cents)` → `${points} 点（面值 ¥${formatCents(cents)}）`。
  - `hasSettlementAccounts(feeDetail)`：三个账户对象同时存在才 true。
  - `readPaidComposition(feeDetail, settlement)` → `{ pointsUsed, pointsUsedFaceCents, cashPaidCollectedCents, prepaidUsedCents }`（直接取 `points_account.used_*`、`cash_account.cash_paid_collected_cents`、`settlement.breakdown.prepaid_points_used_cents || 0`）。
  - `readPayableComposition(feeDetail)` → `{ pointsConsumed, pointsConsumedFaceCents, cashPayableCents }`（`points_account.consumed_*`、`cash_account.cash_shortfall_cents`）。
  - `readSplitAccounts(feeDetail)` → `{ points: { used, consumed, consumedCents, refund, refundCents }, cash: { collectedCents, direction, refundableCents, shortfallCents } }`（原样读取；`direction` 只读 `net_cash_direction`，不做符号推测）。
  - `readPayableDamageCents(feeDetail)` → `payable_block.damage_fee.amount`，缺失时回退 `payable_account.damage_fee_cents`，再缺省 0。
  - `cashShortfallDetailRows(feeDetail)` → 仅按 `payable_account` 各分项 >0 返回 `[{ key:'overdue'|'shipping'|'damage', label, cents }]`（不求和）。
  - `netCashDirectionLabel(direction)` → `{ key, label, color }`：`refund` → `应退现金`/green、`shortfall` → `应补缴现金`/red、`none` → `无需现金退补`/gray；未知值返回 `null`（不显示，不猜测）。
  - `settlementStatusBadge(order)` → `{ text, color }`：`settlement.payable_shortfall > 0` → `待补缴`(orange)；`order.status==='deposit_refunding' || settlement.refund_status==='refunding'` → `结算处理中`(orange)；`refund_status==='failed'` → `退款失败`(red)；`refund_status==='completed'` → 现金方向 `refund` ? `已退款`(green) : `已完成`(green)；`refund_status==='pending'` → `处理中`(orange)；否则 `null`（无 settlement 不渲染徽标）。
  - `refundStatusText(settlement, feeDetail)` 与 `refundStatusColor(...)`：按 D6 映射。
  - `staffShortfallNotice(order)` → `{ state:'pending'|'paid'|'none', amount }`（依据 D10）。
- `frontend-mobile/src/utils/refundDisplay.js`：
  - 新增 `REFUND_CHANNEL_LABELS = { cash: '现金退款', points: '乐币退还', other: '其他' }`；`refundChannelOf(method)`：`wechat_pay`/`cash_withdrawal` → `cash`；`gift_points` → `points`；`prepaid` 及其它/空 → `other`。
  - 保持 `formatRefundMethodLabel` 现有输出不变（`wechat_pay→现金退款（微信）`、`cash_withdrawal→现金退款`、`prepaid→预付点`、`gift_points→乐币退还`、未知/空→`退款`），保证 #3584 helper 断言兼容。

### 1.2 H5 `frontend-mobile/src/pages/OrderDetail.jsx`

- 引入 `settlementPresentation` 与 `refundDisplay` 新增 API；`fee_detail` 卡片按四段式重排（保留旧卡片 class/布局与 `formatBeijingDate`/`formatCents` 既有调用）：
  1. `实付部分`（`data-testid="settlement-section-paid"`）：合同租金（日期+阶梯）、优惠券抵扣（green）、押金（amount===0 → `押金：免押金`，值 `¥0.00` gray；否则 black）、续费（阶梯+优惠）、`合计实付`（black bold，`paid_block.subtotal`）、`支付构成`（`data-testid="settlement-paid-composition"`，内容如 D4，含 `data-testid="amount-points-used"/"amount-cash-paid"`）。
  2. `实际应付部分`（`settlement-section-payable`）：实际租金（阶梯）、优惠券抵扣（green）、逾期费（red，>0 显示）、物流费（>0，保留 `logistics_fee_total` 覆盖）、`损坏赔偿`（red，`readPayableDamageCents` >0 显示，`data-testid="amount-damage"`）、`实际应付合计`（black bold，`payable_block.subtotal` 回退 `payable_account.payable_total_cents`，`data-testid="amount-total-payable"`）、`支付构成`（`settlement-payable-composition`：`乐币消耗 N 点（面值 ¥X）` + `现金应付 ¥Y`，`data-testid="amount-points-consumed"/"amount-cash-payable"`）；删除 `（折后）应付` 与旧 `净额段/结算差额` 块。
  3. `分账结算`（`settlement-section-split`）：`乐币明细`（`使用乐币`=`amount-points-used-split`、`本单消耗`=`amount-points-consumed-split`、`退还乐币`=`amount-points-refunded`；退还>0 为 green，零值 gray）；`现金明细`（`已收现金`=`amount-cash-collected`（>0 black，0 gray）；方向唯一分支：refund → `应退现金`=`amount-cash-refund` green；shortfall → `应补缴现金`=`amount-cash-shortfall` red + indent `其中：逾期费/物流费/损坏赔偿`（取自 `cashShortfallDetailRows`，各 `data-testid="cash-detail-*"`）；none → `无需现金退补` gray）。
  4. `结算状态与操作`（`settlement-section-status`，替换原 `结算状态` 卡片标题，保留 `结算状态` 子串兼容 #3609）：状态徽标（`data-testid="settlement-status-badge"`，orange/red/green）；保留 `退款方式`、`退款状态`（`refundStatusText`，颜色 `refundStatusColor`）；`payable_shortfall > 0` 任意订单状态：`需补缴 ¥X`（red）+ 顾客 `去补缴 ¥X` CTA（保留 `data-testid="shortfall-pay-cta"` 与既有 H5 路由 `/payment?type=payment_shortfall&id=${orderId}`）/ 员工 `待顾客补缴`（保留 `data-testid="shortfall-staff-hint"`）；员工已补缴：`staffShortfallNotice(order).state==='paid'` 时显示 `顾客已补缴 ¥X`（`data-testid="shortfall-staff-paid-hint"`，green）；员工退款按钮 `data-testid="staff-refund-btn"` 保持仅 `refunding || refund_status==='refunding'` 禁用（不加 shortfall 条件）。
- 旧「退款」块（`settlement.total_refund > 0` 的 现金退款/退回预付点/乐币退还/退款合计）**删除**（由分账结算 + 收支记录承担）；旧 `!order.fee_detail && payment_records` fallback、实际租期等其它卡片保持不变。
- 收支记录：
  - 保留支付记录/支付合计；退款记录按 `refundChannelOf(rf.method)` 分组（顺序 `cash→points→other`，仅渲染存在行的分组），每组显示小标题 `REFUND_CHANNEL_LABELS[channel]`，行仍用 `formatRefundMethodLabel(rf.method)` + `-¥X`（green）；**删除**原 `退款合计` 混合行与 `净支出` 行（不展示任何跨账户混合合计）。
- 旧数据兼容：`fee_detail` 无三个账户对象时（历史夹具如 `damage-receipt-3602`），渲染既有 `paid_block`/`payable_block` 行（不渲染支付构成/分账结算/损坏赔偿缺省行），不渲染旧 `net_block` 结算差额行；不崩溃。`settlement` 存在但无账户时退款状态沿用 legacy `cash_refundable > 0 ? 已退款 : 无需退款` 兼容（保 #3710「无需退款」与 #3619 fixture）。

### 1.3 weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

- 与 H5 对等实现同一四段式、同一 `settlementPresentation`/`refundDisplay` 输出、同一 `data-testid` 集合与文案；沿用 weapp 本地 `Row` 组件并扩展其 `testId` 支持（`Row` 可接收 `testId`/`valueStyle`）；所有行仍为 Taro `View/Text`（不引入原生 HTML 标签）。
- 分账结算、结算状态与操作、收支记录渠道分组、员工已补缴提示、顾客补缴 `Taro.redirectTo('/pages-weapp/payment/index?type=payment_shortfall&id=...')`、员工退款按钮不禁用逻辑与 H5 逐字一致；删除旧 `退款合计` 块与旧 `net_block` 差额块；旧 `fee_detail` 无账户降级同 H5。

### 1.4 测试

- 新增 `frontend-mobile/src/utils/settlementPresentation.test.mjs`（`node --test`）：覆盖 `SETTLEMENT_TEXT`/`SETTLEMENT_COLORS`/格式化（`10 点（面值 ¥10.00）`、`9 点（面值 ¥9.00）`、无负号）、`netCashDirectionLabel` 三值互斥与未知返回 null、`settlementStatusBadge` 各状态、`refundStatusText` 回调前后/失败/仅乐币/无需退款、`staffShortfallNotice` pending/paid/none 与 cancelled 守卫、`readPaidComposition`/`readPayableComposition`/`readSplitAccounts`/`readPayableDamageCents`/`cashShortfallDetailRows` 原样读取（即使分项与合计故意不一致也不重算）、模块源码不含金额算术/旧混合字段（`total_refund`/`net_block`/`fee_items`）与禁词（`乐币账户`/`现金账户`/`仅`）、`refundChannelOf`/`formatRefundMethodLabel` 全映射；输出 R1 tokens。
- 新增 `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`（vitest jsdom，H5 真实 `render(`+`screen`+`fireEvent`+`waitFor`；weapp 经 `vi.doMock('../../src/platform')` 导向 `platform/index.weapp.js` + Taro request spy，沿用 #3584/#3609/#3710 模式）：
  - R2 截图订单形状 fixture（纯乐币 10 点、合同租金 ¥10.00、实付 10 点/¥10.00、现金实付 ¥0.00、实际租金 ¥1.00 + 物流费 ¥1.00 + 损坏赔偿 ¥1.00 = 实际应付合计 ¥3.00、实际应付支付构成乐币消耗 1 点（面值 ¥1.00）+ 现金应付 ¥2.00、分账结算 使用乐币 10 点 / 本单消耗 1 点（面值 ¥1.00）/ 退还乐币 9 点（面值 ¥9.00）/ 已收现金 ¥0.00 / 应补缴现金 ¥2.00 / 其中：物流费 ¥1.00 / 其中：损坏赔偿 ¥1.00、押金：免押金、徽标 待补缴）：H5 + weapp 断言四段顺序、全部金额/文案、负例（无 `应退款`/`应退 ¥9.00`/`乐币账户`/`现金账户`/`-1 点`/`退款合计`/`净额`/`应退现金`/`（折后）应付`/`仅`）、颜色语义（black 合计、gray 面值/零值、green 退还乐币/优惠券、red 损坏赔偿/应补缴现金/逾期费、orange 状态徽标，经 `data-testid` 读 `style.color`）、无客户端合计（不一致 fixture：分项 ¥1.00×3 但 `payable_block.subtotal=999` → 界面显示 `实际应付合计 ¥9.99` 而非 ¥3.00）。
  - R3 状态/操作与回归：徽标与退款状态映射（refunding→结算处理中+退款处理中；completed+refund→已退款；completed+仅乐币→已完成；failed→退款失败）；completed+payable_shortfall>0 顾客 `去补缴 ¥25.00`、员工 `待顾客补缴` 且退款按钮不被 shortfall 禁用（`status=deposit_refunding` + `refund_status=pending/failed` + `payable_shortfall=2500` 时点击 `staff-refund-btn` 触发 `POST /api/orders/:id/refund` 且 toast「退款已提交，处理中」，不因 shortfall 拦截）；员工 `顾客已补缴 ¥2.00`（pending 消失 + `cash_account.cash_shortfall_cents=200` + 非 cancelled/transferred；负例：仍 pending 时显示 `待顾客补缴` 非已补缴；cancelled 不显示已补缴）；收支记录分组（现金退款/乐币退还/其他 标题 + `现金退款（微信）`/`乐币退还`/`预付点`/`退款` 行，无 `退款合计`/`净支出`/混加微信 7.00）；7 组回归组合（纯现金、纯乐币取消退款、正常返还只退押金、提前归还退乐币+退现金、退乐币+补现金、仅补现金、仅退乐币）在 H5+weapp 双端渲染，断言每组合仅一个现金方向（`应退现金` XOR `应补缴现金` 或 `无需现金退补`）、无禁词/混合合计。
- 更新 `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`（翻转，见下方表）：fixture 补 `fee_detail` 分账户字段（direction refund、cash_refundable 500、points refund 2 点/200 分、refund_records wechat_pay 500 + gift_points 200）；断言不再有 `退款合计` 行、新增分账结算 `使用乐币 2 点`/`本单消耗 0 点（面值 ¥0.00）`/`退还乐币 2 点（面值 ¥2.00）`/`已收现金 ¥5.00`/`应退现金 ¥5.00`，收支记录按渠道标题分组且仍保留 `现金退款（微信） -¥5.00`/`乐币退还 -¥2.00` 行；保留 `formatRefundMethodLabel` helper 断言与 `detectsMixedWechat` 负例检测器；更新 tokens 为 `H5_REFUND_SPLIT_OK=1` / `WEAPP_REFUND_SPLIT_OK=1` 等（见 R4）。
- 保持 `order-detail-shortfall-staff-3609.test.jsx`、`order-detail-refund-staff-3619.test.jsx`、`order-detail-settlement-status-3710.test.jsx`、`damage-receipt-3602.test.jsx` 不改（若仅因实现差异需最小夹具适配须在 Work Summary 说明并在 R4 复跑）。

### 1.5 `scripts/verify-3747.sh`（证据 runner，遵循 #3046）

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3747`；末行 `verify_lib_finish 3747`；`verify_lib_dirty` 排除 `docs/evidence/3747` 与 `tmp`；支持 `r1|r2|r3|r4|r5|all`；重命令经 `heavy-run.sh --scope host` 单条持锁。
- Node 22 检查（缺 Node 22 或 `frontend-mobile/node_modules/.bin/vitest` → exit 2 不判 PASS）。
- 各行为：
  - `r1` → `docs/evidence/3747/R1-presentation-module.txt`：`cd frontend-mobile && heavy node --test src/utils/settlementPresentation.test.mjs`，收录 R1 tokens。
  - `r2` → `docs/evidence/3747/R2-orderdetail-screenshot-render.txt`：`cd frontend-mobile && heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/order-detail-settlement-3747.test.jsx -t "R2"`（或该文件 R2 describe；`-t` 可选），收录 R2 tokens。
  - `r3` → `docs/evidence/3747/R3-status-regression-render.txt`：同文件 R3/回归 tests 运行，收录 R3 tokens。
  - `r4` → `docs/evidence/3747/R4-existing-tests-regression.txt`：`vitest run` 运行 `order-refund-split-3584.test.jsx`、`order-detail-shortfall-staff-3609.test.jsx`、`order-detail-refund-staff-3619.test.jsx`、`order-detail-settlement-status-3710.test.jsx`、`damage-receipt-3602.test.jsx`，并解析各测试 emit 的翻转/兼容 token，收录 R4 tokens。
  - `r5` → `docs/evidence/3747/R5-lint-build-probe.txt`：`cd frontend-mobile && heavy ./node_modules/.bin/eslint src/utils/settlementPresentation.mjs src/utils/refundDisplay.js src/pages/OrderDetail.jsx src/pages-weapp/order-detail/OrderDetail.jsx`；`heavy npm run build:h5`；`heavy npm run build:weapp`；`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l`，收录 R5 tokens。
- `/work` fix commit 后在干净 worktree 运行 `bash scripts/verify-3747.sh all` 生成 R1–R5、`docs/evidence/3747/plan.md`、`evidence.json`（schema v1、`dirty=false`、每合同行恰好一条 `pass=true`、`commit`=最新 fix commit、`checks_applied` 含 selector 5 模块）与 `docs/evidence/3747/pre-ready-3747.json`。

### 被翻转的既有断言（语义变更强制清单）

| 文件:行（当前 baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx:145-190`（H5）与 `:215-260`（weapp） | settlement「退款」块渲染 `现金退款 ¥5.00` / `乐币退还 ¥1.60` / `退款合计 ¥6.60`，旧 tokens 断言总计行存在（H5/weapp）与总计 660 | 删除旧「退款」块；分账结算渲染 `退还乐币 2 点（面值 ¥2.00）` + `应退现金 ¥5.00`；断言不存在 `退款合计` 行/跨账户合计（新 tokens 断言总计行缺失），fixture 更新为分账户字段（cash 500 / gift 200）；收支记录仍分渠道 | #3711：禁止跨账户混合「退款合计/净额」，乐币与现金分列 |
| `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx` fixture `settlement.total_refund=660` 与 `gift_points_refunded=160` | 读取 `settlement.total_refund/cash_refundable/gift_points_refunded` 作为页面主数据 | 页面不再读取 `total_refund` 展示；fixture 补齐 `fee_detail` 账户，`gift_points_refunded=200` 与 `refund_records` 一致 | 同上；#3711 不依赖旧 `total_refund` 混合口径 |
| `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`（保留兼容，不翻转） | `completed + payable_shortfall` 含 `无需退款`/`需补缴`/`去补缴 ¥25.00`/`shortfall-pay-cta`；`deposit_refunding` 含 `结算处理中`/`退款处理中`/`退款失败` | 保持（新实现保留 `结算状态` 子串、`无需退款` legacy 映射、徽标橙/退款状态文案、CTA testid） | #3710 既有契约不得回归 |
| `frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx`（保留兼容，不翻转） | 员工 `待顾客补缴` 无 `去补缴`；顾客 `去补缴 ¥25.00` 跳转 `/payment?type=payment_shortfall&id=` | 保持（新实现仅新增 `顾客已补缴 ¥X` 在 pending 解除且 `cash_shortfall_cents>0` 时；保留 `shortfall-staff-hint`/`shortfall-pay-cta`） | #3609 既有契约不得回归 |
| `frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`（保留兼容，不翻转） | 员工退款 toast「退款已提交，处理中」、按钮处理中/回调后消失 | 保持（新实现不改 `handleStaffRefund` 与按钮门控） | #3710/#3619 |
| `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`（保留兼容，不翻转） | 旧 `fee_detail`（无 accounts）仍能渲染并保留定损确认框 `需补缴 ¥110.00` | 保持（旧 `fee_detail` 无账户时降级：不渲染支付构成/分账结算，不崩溃，不出现 `net_block` 差额行） | legacy 兼容；本单不改定损确认框 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享展示模块（标签/颜色/格式化/方向标签/状态映射/员工补缴提示/渠道映射，无金额合计与方向推算） | `frontend-mobile/src/utils/settlementPresentation.mjs`、`frontend-mobile/src/utils/settlementPresentation.test.mjs`、`frontend-mobile/src/utils/refundDisplay.js`、`scripts/verify-3747.sh` | `bash scripts/verify-3747.sh r1`（`cd frontend-mobile && node --test src/utils/settlementPresentation.test.mjs`） | 纯函数/视图模型测试：截图/退款/补缴组合与所有权重/禁词/源码静态扫描 | mobile utils（Node 22 `node --test`） | 四段标题/乐币明细/现金明细/损坏赔偿文案与颜色常量齐全；格式 `10 点（面值 ¥10.00）`/`9 点（面值 ¥9.00）` 无负号；方向 `refund/shortfall/none` 一一映射且互斥；徽标/退款状态/员工提示映射正确；`refundChannelOf` 分列 现金退款/乐币退还/其他；模块无金额算术/旧混合字段/禁词；`PRESENTATION_TEST_EXIT=0` | `bash scripts/verify-3747.sh r1` → `docs/evidence/3747/R1-presentation-module.txt` |
| R2 订单详情 H5/weapp 四段式真实渲染（截图账号形状） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`、`scripts/verify-3747.sh` | `bash scripts/verify-3747.sh r2`（Node 22 vitest 真实 `render(` + `screen` + `fireEvent` + `waitFor`；H5 真实 platform + weapp platform mock） | 截图订单形状：纯乐币 10 点/¥10.00、实付 现金实付 ¥0.00、实际应付 ¥3.00（租金 1+物流 1+损坏 1）、支付构成 乐币消耗 1 点（面值 ¥1.00）+ 现金应付 ¥2.00、分账结算 使用 10/本单消耗 1（¥1.00）/退还 9（¥9.00）、已收现金 ¥0.00/应补缴 ¥2.00（物流 1+损坏 1）、待补缴 | mobile H5 + weapp 真实 DOM（render） | 四段顺序正确、全部金额/文案逐字命中、押金免押金、负例（无应退款/乐币账户/现金账户/-1点/退款合计/净额/应退现金/折后应付/仅）、颜色语义（黑/灰/绿/红/橙）、无客户端合计（subtotal=999 显示 ¥9.99 非 ¥3.00）；`H5_FOUR_SECTIONS=1` `WEAPP_FOUR_SECTIONS=1` `SCREENSHOT_PAID_COMPOSITION=1` `SCREENSHOT_PAYABLE_COMPOSITION=1` `SCREENSHOT_SPLIT_POINTS=1` `SCREENSHOT_SPLIT_CASH=1` `SCREENSHOT_NEGATIVES=1` `COLOR_SEMANTICS=1` `NO_CLIENT_SUM=1` `SCREENSHOT_RENDER_EXIT=0` | `bash scripts/verify-3747.sh r2` → `docs/evidence/3747/R2-orderdetail-screenshot-render.txt` |
| R3 结算状态与操作 + 收支渠道分列 + H5/weapp 回归组合（回调前/后、完成后待补缴、员工提示/按钮、7 组资金组合） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`、`scripts/verify-3747.sh` | `bash scripts/verify-3747.sh r3`（Node 22 vitest 真实 `render(` + `screen` + `fireEvent` + `waitFor`，H5 + weapp） | refunding/completed(cash|points|failed)/completed+payable_shortfall；staff shortfall pending/paid；收支记录 refund_records 多渠；纯现金/纯乐币取消/只退押金/退乐币+退现金/退乐币+补现金/仅补现金/仅退乐币 | mobile H5 + weapp 真实 DOM（render） | 徽标与退款状态回调前后正确；completed+shortfall 仍显示 `需补缴`/顾客 `去补缴 ¥25.00`/员工 `待顾客补缴`；员工退款按钮不被 shortfall 禁用且可提交；员工已补缴显示 `顾客已补缴 ¥2.00`（pending 时/已取消不误显）；收支按 现金退款/乐币退还/其他 分组且保留渠道中文映射、无退款合计/净支出；7 组组合现金方向互斥；`STATUS_BADGE_MAP=1` `REFUND_STATUS_CALLBACK=1` `SHORTFALL_ANY_STATUS=1` `STAFF_REFUND_NOT_DISABLED=1` `STAFF_PAID_SHORTFALL_HINT=1` `REFUND_CHANNEL_GROUPS=1` `CASH_DIRECTION_EXCLUSIVE=1` `H5_REGRESSION_COMBOS=1` `WEAPP_REGRESSION_COMBOS=1` `STATUS_REGRESSION_EXIT=0` | `bash scripts/verify-3747.sh r3` → `docs/evidence/3747/R3-status-regression-render.txt` |
| R4 旧断言翻转 + 既有 OrderDetail page-smoke 回归（3584 翻转、3609/3619/3710/3602 兼容、旧 fee_detail 降级） | `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`、既有 page-smoke 3609/3619/3710/3602 四文件、`scripts/verify-3747.sh` | `bash scripts/verify-3747.sh r4`（Node 22 vitest 真实 `render(` + `screen` + `fireEvent` + `waitFor` 运行上述 5 个既有测试文件） | fix commit 后干净工作树；旧 3584 混合合计断言翻转；其余既有契约保持；legacy fee_detail 无 accounts 渲染 | mobile H5 + weapp 真实 DOM（render） | 3584 断言无 `退款合计` 行且分账户/渠道正确；3609/3619/3710/3602 全绿；`LEGACY_3584_FLIPPED=1` `EXISTING_DETAIL_TESTS=1` `LEGACY_FEE_DETAIL_DEGRADES=1` `EXISTING_TEST_EXIT=0` | `bash scripts/verify-3747.sh r4` → `docs/evidence/3747/R4-existing-tests-regression.txt` |
| R5 ESLint / H5+weapp 构建 / weapp wxml 原生 HTML 探针 | `frontend-mobile/src/utils/settlementPresentation.mjs`、`frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`scripts/verify-3747.sh` | `bash scripts/verify-3747.sh r5`（Node 22 `./node_modules/.bin/eslint` + `npm run build:h5` + `npm run build:weapp` + `grep -rlE` wxml 探针） | fix commit 后干净工作树；Node 22；weapp 产物 DOM 探针 | mobile H5 构建 + weapp 构建 + wxml DOM 探针 | eslint exit 0（0 个 error/no-undef）；build:h5 与 build:weapp exit 0；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签文件数=0；`MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LINT_BUILD_EXIT=0` | `bash scripts/verify-3747.sh r5` → `docs/evidence/3747/R5-lint-build-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | command | Node 22 `node --test` 纯函数/视图模型与源码静态断言 |
| R2 | render | vitest jsdom 真实 `render(` + `screen` + `fireEvent` + `waitFor`（H5 + weapp）截图订单形状四段式/颜色/负例/无客户端合计 |
| R3 | render | vitest jsdom 真实 `render(` + `screen` + `fireEvent` + `waitFor`（H5 + weapp）状态/补缴/渠道/7 组回归组合 |
| R4 | render | vitest jsdom 真实 `render(` + `screen` + `fireEvent` + `waitFor` 既有 page-smoke 5 文件回归与翻转 |
| R5 | command | Node 22 ESLint + fresh `npm run build:h5` + `npm run build:weapp` + wxml 原生 HTML DOM 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 纯展示输入：截图账户对象（`points_account` 10/1/9、`cash_account` collected 0 / net -200 / direction shortfall、`payable_account` 100/100/100/300）、refund/none 方向对象、`settlement` refund_status 各值、员工 pending/paid/cancelled 订单对象、refund methods wechat_pay/cash_withdrawal/gift_points/prepaid/unknown | `bash scripts/verify-3747.sh r1`（`cd frontend-mobile && node --test src/utils/settlementPresentation.test.mjs`） | `docs/evidence/3747/R1-presentation-module.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PRESENTATION_LABELS_OK=1` `PRESENTATION_COLORS_OK=1` `PRESENTATION_FORMAT_OK=1` `PRESENTATION_DIRECTION_OK=1` `PRESENTATION_STATUS_OK=1` `PRESENTATION_STAFF_NOTICE_OK=1` `REFUND_CHANNEL_MAP_OK=1` `PRESENTATION_TEST_EXIT=0` | 模块出现金额加减/合计、读取 `total_refund`/`net_block`/`fee_items`、标签含「乐币账户/现金账户/仅」、点数带负号、方向由符号推算或两方向同显、渠道映射把 `gift_points` 归到现金/微信 → 对应 token=0 或测试失败 |
| R2 | 截图订单形状 `fee_detail`（paid_block 合同租金 1000/押金 0/阶梯 1×10天，payable_block 实际租金 100/物流 100/损坏 100/subtotal 300/damage_fee 100，points_account 10/1/9 + 1000/100/900 分，cash_account collected 0 / net -200 / direction shortfall / shortfall 200，payable_account 100+0+100+100=300）与 `settlement`（refund_status pending、payable_shortfall 200）；另加不一致 fixture（subtotal=999 但分项 100×3） | 真实 `render(` OrderDetail（H5 真实 platform；weapp `vi.doMock` platform → `platform/index.weapp.js` + Taro request spy），`screen`/`fireEvent`/`waitFor`；runner `bash scripts/verify-3747.sh r2` | `docs/evidence/3747/R2-orderdetail-screenshot-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_FOUR_SECTIONS=1` `WEAPP_FOUR_SECTIONS=1` `SCREENSHOT_PAID_COMPOSITION=1` `SCREENSHOT_PAYABLE_COMPOSITION=1` `SCREENSHOT_SPLIT_POINTS=1` `SCREENSHOT_SPLIT_CASH=1` `SCREENSHOT_NEGATIVES=1` `COLOR_SEMANTICS=1` `NO_CLIENT_SUM=1` `SCREENSHOT_RENDER_EXIT=0` | 渲染旧 `net_block` 应退款/应补缴；出现「应退款」「乐币账户」「现金账户」「-1 点」「退款合计」「（折后）应付」「仅」；同时出现应退现金与应补缴现金；颜色语义错误（损坏赔偿非红/退还非绿/合计非黑/面值非灰/徽标非橙）；前端用分项求和覆盖 subtotal 显示 ¥3.00 而非 ¥9.99 → 对应 token=0 |
| R3 | 订单对象集合：refunding(deposit_refunding)、completed+cash refund、completed+points-only、failed；completed+payable_shortfall 2500；staff deposit_refunding+refund_status failed/pending+payable_shortfall 2500（点击退款拦截断言）；staff completed+payable_shortfall 0+cash_shortfall_cents 200（已补缴）与 pending 2500（待顾客补缴）、cancelled+cash_shortfall 200（不误显）；收支记录 fixture（payment_records + refund_records 现金 500 / 乐币 200 / 预付 100 / 未知渠道 10）；7 组组合 fixture（纯现金/纯乐币取消/只退押金/退乐币+退现金/退乐币+补现金/仅补现金/仅退乐币） | 真实 `render(` OrderDetail H5+weapp + `fireEvent.click` 员工退款按钮 + `screen`/`waitFor`；runner `bash scripts/verify-3747.sh r3` | `docs/evidence/3747/R3-status-regression-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STATUS_BADGE_MAP=1` `REFUND_STATUS_CALLBACK=1` `SHORTFALL_ANY_STATUS=1` `STAFF_REFUND_NOT_DISABLED=1` `STAFF_PAID_SHORTFALL_HINT=1` `REFUND_CHANNEL_GROUPS=1` `CASH_DIRECTION_EXCLUSIVE=1` `H5_REGRESSION_COMBOS=1` `WEAPP_REGRESSION_COMBOS=1` `STATUS_REGRESSION_EXIT=0` | refunding 不显示「退款处理中」/failed 不显示「退款失败」；completed+shortfall 不显示「去补缴」或员工被禁用退款按钮（未触发 POST）；已补缴仍显示「待顾客补缴」或 cancelled 误显「顾客已补缴」；收支出现「退款合计」「净支出」或把礼券并进微信行；某组合同时出现应退现金与应补缴现金或出现混合合计/禁词 → 对应 token=0 |
| R4 | fix commit 后干净工作树；更新后的 `order-refund-split-3584.test.jsx` 分账户 fixture（cash 500 / gift 200 / direction refund）与未改的 3609/3619/3710/3602 既有 fixture（含 legacy `fee_detail` 无 accounts） | `bash scripts/verify-3747.sh r4`（Node 22 vitest 运行 5 个既有 page-smoke 文件，真实 `render(` + `screen` + `fireEvent` + `waitFor`） | `docs/evidence/3747/R4-existing-tests-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LEGACY_3584_FLIPPED=1` `EXISTING_DETAIL_TESTS=1` `LEGACY_FEE_DETAIL_DEGRADES=1` `EXISTING_TEST_EXIT=0` | 3584 仍断言「退款合计 ¥6.60」/fixture 未补分账户；3609/3619/3710/3602 任一失败；legacy fee_detail 崩溃/仍渲染 `net_block` 差额 → 对应 token=0 |
| R5 | fix commit 后干净工作树；Node 22；4 个变更移动端源文件；fresh `dist-h5` / `dist-weapp` 构建产物 | `bash scripts/verify-3747.sh r5`（`eslint` + `npm run build:h5` + `npm run build:weapp` + `grep -rlE` wxml 探针） | `docs/evidence/3747/R5-lint-build-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LINT_BUILD_EXIT=0` | eslint 有 error/no-undef；build:h5 或 build:weapp exit 非 0；`dist-weapp` 非 base.wxml 含原生 HTML 交互/媒体标签（计数>0）→ 对应 token 非 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3747`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 8 token；R2 10 token；R3 10 token；R4 4 token；R5 5 token（与 Evidence Contract 逐字一致）。
- title/section order：H5/weapp DOM 中 `settlement-section-paid` → `settlement-section-payable` → `settlement-section-split` → `settlement-section-status` 顺序；`分账结算` 下 `乐币明细` 在 `现金明细` 之前；文案逐字：`实付部分`、`实际应付部分`、`分账结算`、`结算状态与操作`、`乐币明细`、`现金明细`、`损坏赔偿`、`合计实付`、`实际应付合计`、`使用乐币`、`本单消耗`、`退还乐币`、`已收现金`、`应退现金`、`应补缴现金`、`无需现金退补`、`需补缴`、`去补缴`、`待顾客补缴`、`顾客已补缴`、`待补缴`、`结算处理中`、`退款处理中`、`退款失败`、`已退款`、`已完成`、`无需退款`。
- language / forbidden：用户面禁止「应退款」「乐币账户」「现金账户」「-1 点」「退款合计」「净额」「（折后）应付」「仅」「押金退款中」「押金退还中」；`退还乐币`/`本单消耗` 点数不带负号。
- derived values：验证「不推算」——`payable_block.subtotal=999` 时显示 `实际应付合计 ¥9.99`（非分项 100+100+100 的 ¥3.00）；方向标签只由 `net_cash_direction` 映射（未知不显示）；员工 `顾客已补缴 ¥X` 的 X = `fee_detail.cash_account.cash_shortfall_cents`（`payable_shortfall` 不再存在且订单非 cancelled/transferred）。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3747` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；pre-ready P5/P20 按既有规则。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3747/R1-presentation-module.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3747/R2-orderdetail-screenshot-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3747/R3-status-regression-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3747/R4-existing-tests-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3747/R5-lint-build-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3747.sh r1` | `docs/evidence/3747/R1-presentation-module.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PRESENTATION_LABELS_OK=1` `PRESENTATION_COLORS_OK=1` `PRESENTATION_FORMAT_OK=1` `PRESENTATION_DIRECTION_OK=1` `PRESENTATION_STATUS_OK=1` `PRESENTATION_STAFF_NOTICE_OK=1` `REFUND_CHANNEL_MAP_OK=1` `PRESENTATION_TEST_EXIT=0` | 同左 | 模块含金额算术/读取旧混合字段/禁词/负号点数/方向两显或符号推算/渠道映射归错类；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3747.sh r2` | `docs/evidence/3747/R2-orderdetail-screenshot-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_FOUR_SECTIONS=1` `WEAPP_FOUR_SECTIONS=1` `SCREENSHOT_PAID_COMPOSITION=1` `SCREENSHOT_PAYABLE_COMPOSITION=1` `SCREENSHOT_SPLIT_POINTS=1` `SCREENSHOT_SPLIT_CASH=1` `SCREENSHOT_NEGATIVES=1` `COLOR_SEMANTICS=1` `NO_CLIENT_SUM=1` `SCREENSHOT_RENDER_EXIT=0` | 同左 | 四段结构/金额/文案缺失；渲染旧 net_block/混合方向；出现应退款/乐币账户/现金账户/-1 点/退款合计/折后应付/仅；颜色语义反；客户端求和覆盖 subtotal；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3747.sh r3` | `docs/evidence/3747/R3-status-regression-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STATUS_BADGE_MAP=1` `REFUND_STATUS_CALLBACK=1` `SHORTFALL_ANY_STATUS=1` `STAFF_REFUND_NOT_DISABLED=1` `STAFF_PAID_SHORTFALL_HINT=1` `REFUND_CHANNEL_GROUPS=1` `CASH_DIRECTION_EXCLUSIVE=1` `H5_REGRESSION_COMBOS=1` `WEAPP_REGRESSION_COMBOS=1` `STATUS_REGRESSION_EXIT=0` | 同左 | 状态徽标/退款状态回调前后错；completed+shortfall 隐藏 CTA 或员工退款按钮被 shortfall 禁用；已补缴提示错误/未守卫 cancelled；收支出现退款合计/净支出/混加渠道；任一组合双方向或禁词；任一 token 反向 | dev |
| R4 | `bash scripts/verify-3747.sh r4` | `docs/evidence/3747/R4-existing-tests-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LEGACY_3584_FLIPPED=1` `EXISTING_DETAIL_TESTS=1` `LEGACY_FEE_DETAIL_DEGRADES=1` `EXISTING_TEST_EXIT=0` | 同左 | 3584 仍断言混合退款合计或未补分账户 fixture；3609/3619/3710/3602 任一失败；legacy fee_detail 崩溃或渲染 net_block 差额；任一 token 反向 | dev |
| R5 | `bash scripts/verify-3747.sh r5` | `docs/evidence/3747/R5-lint-build-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LINT_BUILD_EXIT=0` | 同左 | eslint error/no-undef；build:h5/weapp 非 0；wxml 原生 HTML 标签计数 >0；任一 token 反向 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3747 正文（范围/功能要求 1–8/验收要点）；② 父单 #3711 正文与评论原型（仅信息结构/视觉参考，禁止照搬代码）；③ 前置 #3709/#3710 已 `status:done` 并合入 `origin/develop@98aaa8a65`，字段口径以 `backend/handlers/user_settlement.go` / `backend/handlers/order.go` / `docs/spec/api/api.md:3998-4068` / `docs/spec/ui/ui.md:2.14a` / `docs/cases/cases.md:1030-1075` 为准；④ 现有页面/测试真值：§0 F2–F7（`OrderDetail.jsx` 两副本、`refundDisplay.js`、5 个 page-smoke 文件）；⑤ 共享契约 owner 归属：`settlementPresentation.mjs` 由本单创建并单一持有，子任务 #3748 消费不得复制。
- **差异核对**：`git fetch origin --prune`；`origin/develop`=`98aaa8a654d9651d81f0de84867b505310c356b3` 已含 #3709/#3710；本单不改后端。若 `/work` 发现基线已漂移/同文件存在冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改后端路由，仅消费既有字段）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go:785`；`handlers.GetOrder` | 读取 `fee_detail`（`paid_block`/`payable_block`/`points_account`/`cash_account`/`payable_account`）、`settlement`（`refund_status`/`payable_shortfall`/`breakdown.prepaid_points_used_cents`）、`payment_records`、`refund_records` |
| `POST /api/orders/:id/refund` | `backend/main.go:597`；`UserSettlementHandler.StaffRefundOrder` | 员工退款按钮既有调用（测试断言 shortfall 不阻断点击，响应 20000 后 toast 处理中并刷新） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3747/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Node/vitest/build/eslint/全量 pre-ready/未创建 worktree；运行期证据由 `/work` 在 heavy 结点执行。盲区：jsdom 不执行微信真机页面栈/触摸与渲染引擎，但可验证 Taro 组件树/文本/颜色/事件；weapp 原生 HTML 不在 jsdom 暴露，由 R5 编译产物 wxml DOM 探针兜底；`settlement.breakdown.prepaid_points_used_cents` 仅 settled 订单存在，未结算缺失时不展示预付点构成行（Decision Lock D4）；ESLint 忽略 `*.test.jsx`，测试文件由 vitest 执行验证。
- **执行顺序**：先建 `settlementPresentation.mjs` + `refundDisplay.js` 扩展 → 改 H5 `OrderDetail.jsx` → 改 weapp `OrderDetail.jsx` → 新增 `settlementPresentation.test.mjs` 与 `order-detail-settlement-3747.test.jsx` → 翻转 `order-refund-split-3584.test.jsx` → 新增 `scripts/verify-3747.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3747.sh all` → 生成 `docs/evidence/3747/plan.md`/`evidence.json`/`pre-ready-3747.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 展示契约单一 owner：`frontend-mobile/src/utils/settlementPresentation.mjs` + `refundDisplay.js`；只用标签/颜色/格式化/后端字段直读；禁止金额合计/差额/方向推算（无 `reduce`/算术/`/100`/`*100`/`Math.abs`，统一 `formatCents`） | Architect（Issue 正文 + #3711） | 已锁定：R1 `PRESENTATION_LABELS_OK/COLORS_OK/FORMAT_OK/DIRECTION_OK/STATUS_OK/STAFF_NOTICE_OK/REFUND_CHANNEL_MAP_OK=1`；R2 `NO_CLIENT_SUM=1` | 无 |
| D2 四段顺序与数据源：实付部分 → 实际应付部分 → 分账结算（乐币明细+现金明细）→ 结算状态与操作；只读 `fee_detail.*` + `settlement` 真实字段，删除旧 `net_block.direction` 结算差额与旧 settlement 混合退款块 | Architect（Issue 功能 1/2/5 + #3711） | 已锁定：R2 四段/截图/负例 tokens=1；R1 源码扫描无旧字段 | 无 |
| D3 实际应付合计/损坏赔偿/（折后）应付：合计取 `payable_block.subtotal`（缺失回退 `payable_account.payable_total_cents`，不加法）；损坏赔偿取 `payable_block.damage_fee.amount`（缺失回退 `payable_account.damage_fee_cents`）；移除 `（折后）应付` 行（实际应付合计已含券后口径且相同不重复） | Architect（Issue 功能 2/4） | 已锁定：R2 `SCREENSHOT_PAYABLE_COMPOSITION=1` `NO_CLIENT_SUM=1`；负例无「（折后）应付」 | 无 |
| D4 支付构成口径：实付 → 乐币消耗 `points_account.used_points/used_cents` + 现金实付 `cash_account.cash_paid_collected_cents`；实际应付 → 乐币消耗 `points_account.consumed_points/consumed_cents` + 现金应付 `cash_account.cash_shortfall_cents`（执行应补缴；无补缴时显示 ¥0.00，不推算差额/合计）；预付点仅当 `settlement.breakdown.prepaid_points_used_cents > 0` 时显示 `预付点 ¥X`；零值以灰色展示 | Architect（Issue 功能 3/4 + #3709 字段） | 已锁定：R2 `SCREENSHOT_PAID_COMPOSITION=1` `SCREENSHOT_PAYABLE_COMPOSITION=1`；D2 不推算 | 无 |
| D5 现金方向唯一判定：只读 `cash_account.net_cash_direction`（`refund`/`shortfall`/`none`），缺失/未知时不显示方向行；不按 `net_cash_cents` 符号或 `total_refund` 推算；`shortfall` 明细只展示 `payable_account` 的 >0 逾期/物流/损坏分项；两方向互斥 | Architect（Issue 功能 5 + #3709/#3711） | 已锁定：R1 `PRESENTATION_DIRECTION_OK=1`；R2 `SCREENSHOT_SPLIT_CASH=1`；R3 `CASH_DIRECTION_EXCLUSIVE=1` | 无 |
| D6 状态与退款文案：徽标 `settlementStatusBadge`（待补缴 orange > 结算处理中 orange > 退款失败 red > 已退款/已完成 green > 处理中 orange）；退款状态 `refunding`→退款处理中、`failed`→退款失败、`completed`+现金方向 refund→已退款、completed+仅退乐币→已完成、completed+无退补（legacy 无账户夹具按 `cash_refundable>0?已退款:无需退款` 兼容）→无需退款/已完成、`pending`+shortfall→待补缴、`pending`→处理中；不写「仅」 | Architect（Issue 功能 6 + #3710 兼容） | 已锁定：R3 `STATUS_BADGE_MAP=1` `REFUND_STATUS_CALLBACK=1`；R4 `EXISTING_DETAIL_TESTS=1` | 无 |
| D7 补缴与员工交互：`payable_shortfall > 0` 任意订单状态（含 completed）展示需补缴；顾客 `去补缴 ¥X`（H5 `/payment?type=payment_shortfall&id=`，weapp `/pages-weapp/payment/index?type=payment_shortfall&id=`）；员工显示 `待顾客补缴` 且退款按钮不因 shortfall 禁用（仅 `refunding/actionLoading` 门控）；保留 3609/3619 既有 testid/行为 | Architect（Issue 功能 6 + #3609/#3619 兼容） | 已锁定：R3 `SHORTFALL_ANY_STATUS=1` `STAFF_REFUND_NOT_DISABLED=1`；R4 3609/3619 回归 | 无 |
| D8 颜色语义（统一 `SETTLEMENT_COLORS` 内联 `style.color`，复用现有卡片/字号/Tailwind 布局）：black `#000000` 中性事实与总额（合同/实际租金、实际应付合计、合计实付、非零已收现金、消耗乐币）；gray `#71717a` 明细/面值/括号/零值；green `#16a34a` 优惠/退还（优惠券抵扣、退还乐币、应退现金、顾客已补缴）；red `#ef4444` 收费/扣款/需补缴（损坏赔偿、逾期费、应补缴现金、需补缴）；blue `#2563eb` 仅链接不用于金额；orange `#f59e0b` 状态（待补缴、结算处理中） | Architect（Issue 功能 7 + #3711） | 已锁定：R1 `PRESENTATION_COLORS_OK=1`；R2 `COLOR_SEMANTICS=1` | 无 |
| D9 收支记录渠道分列：`refundDisplay.js` 新增 `REFUND_CHANNEL_LABELS`/`refundChannelOf`（cash=wechat_pay/cash_withdrawal；points=gift_points；prepaid 及其他=other）；收支记录按 现金退款/乐币退还/其他 分组标题渲染，行保留 `formatRefundMethodLabel` 输出；删除 `退款合计` 与 `净支出` 混合行；保留支付记录/支付合计 | Architect（Issue 功能 6 + #3584 兼容） | 已锁定：R1 `REFUND_CHANNEL_MAP_OK=1`；R3 `REFUND_CHANNEL_GROUPS=1`；R4 `LEGACY_3584_FLIPPED=1` | 无 |
| D10 员工「顾客已补缴 ¥X」取值依据（不新造后端字段/不计算）：当 `settlement.payable_shortfall` 不再 >0（真实 pending 义务已消失），且 `fee_detail.cash_account.cash_shortfall_cents > 0`（最终结算快照记录的应补缴金额，即原 pending 义务金额），且订单状态非 `cancelled`/`transferred` → 员工显示 `顾客已补缴 ¥${formatCents(cash_shortfall_cents)}`；仍处于 pending 时显示 `待顾客补缴`；无 shortfall 快照或已取消/已过户不显示 | Architect（Issue 功能 6 + #3710 真实字段） | 已锁定：R1 `PRESENTATION_STAFF_NOTICE_OK=1`；R3 `STAFF_PAID_SHORTFALL_HINT=1` | 无 |
| D11 Legacy 降级：`fee_detail` 缺 `points_account`/`cash_account`/`payable_account`（历史夹具/旧订单）时渲染既有 `paid_block`/`payable_block`（不渲染支付构成/分账结算/缺省损坏行），不渲染 `net_block` 差额行；不崩溃 | Architect（既有 3602 夹具 + 渐进降级） | 已锁定：R4 `LEGACY_FEE_DETAIL_DEGRADES=1` | 无 |
| D12 范围边界：不改后端计算/字段/路由；不改 `docs/spec/ui/ui.md`（#3745 负责）；不改 Payment/ReturnSettlement/MessageDetail/PC（#3748/#3746 负责）；不引入新设计系统或原型代码；weapp 不新增原生 HTML 标签 | Architect（父单拆分 + 子单范围） | 已锁定：R5 `WEAPP_RAW_HTML_COUNT=0`；Files 不含范围外文件 | 无 |
| D13 检查模块/标签登记：`WARN:CHECK_UNKNOWN_TAG frontend`/`status:todo` 为流程/框架标签；selector 返回 5 模块（baseline 3 + diag-feasibility + fn-contract-check）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |

## Out of Scope

- 不修改后端任何代码/字段/路由/计算（#3709/#3710 已定稿）；不新造后端字段（含「顾客已补缴」字段）；不改数据库模型/迁移。
- 不改 `frontend-mobile/src/pages/Payment.jsx`、`pages-weapp/payment/Payment.jsx`、`ReturnSettlement.jsx`、`MessageDetail.jsx`（子任务 #3748）；不改 `frontend-pc/**`（子任务 #3746）；不改 `docs/spec/ui/ui.md` 或其它规格/用例文档（子任务 #3745）。
- 不复制/照搬原型 HTML/CSS/JS；不引入新设计系统/新页面/新路由/新 weapp 薄壳；不重构无关卡片/组件（除 §1.2/§1.3 四段式、状态与收支渠道分组必要改动）。
- 不把全量 `npm run smoke`/全量构建放入行级 Evidence Contract；行级只跑定向 vitest 文件、`node --test`、eslint、fresh build:h5/build:weapp 与 wxml 探针（全量回归由父/批次 gate 承担）。
- 不改既有 3609/3619/3710/3602 测试语义；仅在实现与既有断言冲突时先回 Architect（本计划已锁定兼容策略）。

### Workload

- Size: M
- Basis: 3 个实现/工具文件（新增 1 共享模块 + 修改 2 个 OrderDetail + 扩展 1 个工具，共 4 文件）+ 2 个新测试文件 + 1 个既有测试翻转 + `scripts/verify-3747.sh` + 5 行证据与 pre-ready/evidence 产物；无后端/迁移/新端点/新页面；涉及展示契约、双端 UI 渲染与组合回归
- Confidence: high

### Files（变更文件清单）

实现与工具：

- `frontend-mobile/src/utils/settlementPresentation.mjs`
- `frontend-mobile/src/utils/refundDisplay.js`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

测试与证据 runner：

- `frontend-mobile/src/utils/settlementPresentation.test.mjs`
- `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`
- `scripts/verify-3747.sh`

证据与报告：

- `docs/evidence/3747/R1-presentation-module.txt`
- `docs/evidence/3747/R2-orderdetail-screenshot-render.txt`
- `docs/evidence/3747/R3-status-regression-render.txt`
- `docs/evidence/3747/R4-existing-tests-regression.txt`
- `docs/evidence/3747/R5-lint-build-probe.txt`
- `docs/evidence/3747/plan.md`
- `docs/evidence/3747/evidence.json`
- `docs/evidence/3747/pre-ready-3747.json`

*Model: deepseek-v4.1-flash*

