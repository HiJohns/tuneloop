## Accepted Plan (Rev 3)

Issue: #3709 — [Task] Unify settlement account split calculation and API fields
Checks-Index: v1

Tags: code:go, doc

> **Rev 3 变更（Plan Gap Escalation #6）**：将受时间漂移影响且被 D11 统一账户口径改变的 `backend/handlers/refund_flow_test.go` 纳入 `### Files` 与 `### 被翻转的既有断言`；把该文件 `scan_time` 固定到合同覆盖期内（`2026-07-30T12:00:00Z`，共享常量 `refundFlowScanTime`），恢复 #1607「接受定损 → deposit_refunding → 员工退款 → completed」测试意图；B7 R4 静态门与 G0/合同 R4 负例同步锁定该 fixture；不变更生产逻辑与既有 token 契约。

> **selector（唯一权威）**：`bash scripts/select-checks.sh --tags "code:go,doc" --files "backend/handlers/user_settlement.go,backend/handlers/damage_refund.go,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/cases.md,docs/cases/settlement-refund-spec-v2.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `enum-validation.md` / `import-removal.md`。
> * `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md`（逐项登记，不静默忽略）。
> * 未选中模块记录：`SKIP:CHECK_NOT_SELECTED reachability`（本单生产入口为既有 `GET /api/orders/:id`、`GET /api/user/settlements/:id/calculate`、定损/申诉/补缴链路，R1–R4 走真实 handler/DB 断言）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（新增计算/解析失败继续 fail-closed，不得静默返回部分字段）；`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（新增定向 handler 测试与 R1–R5 证据）；`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（已按 `AGENTS.md` 核心文档清单人工核对，`## Core Update` 登记 5 份文档同步）；`SKIP:CHECK_NOT_SELECTED db-migration-check`（无模型/DDL/migration 变更）；`SKIP:NOT_APPLICABLE import-removal`（无文件删除/模块合并/import 移除）。
> * `enum-validation`：新增 `net_cash_direction` 沿用既有 `net_block.direction` 的三个取值 `refund` / `shortfall` / `none`，由唯一 helper `netCashDirection(int64)` 产出，不新增其它状态字符串；计划与测试覆盖三值与非法 fallback（fail-closed 到 `none` 仅限零值）。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / `ls` / `selector` / `api-endpoint-check`；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

## 现状核对（只读，baseline `origin/main` @ `29e3f71f5`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | `fee_detail.payable_block` 只有 `actual_rent` / `overdue_fee` / `shipping_fee`，无损坏赔偿行；`subtotal = rentPayable + overdueFee + shippingFee`，不含损坏赔偿 | `backend/handlers/user_settlement.go:1475-1515` |
| 2 | `net_block` 用含乐币面值的 `totalRefund`（`p_refund*100 + cashRefundableGross`）判方向，`totalRefund > 0` 即 `refund`；unsettled 且 0 差额仍回退 `refund` | `backend/handlers/user_settlement.go:1525-1546` |
| 3 | `settlementResult` 仅有 legacy 浮点混合字段（`TotalRefund` / `CashRefundable` / `PayableShortfall`）与少量 spec 字段；无分账户结构（乐币点/面值、现金已收/退款/补缴/方向、应付分项） | `backend/handlers/user_settlement.go:702-742,1623-1653` |
| 4 | `computeDamageBreakdown` 用 `sr.PaidTotalCents`（含乐币面值的 `totalRentPaid`）减 `due` 产出单一 `pay/refund`，与分账户口径混账；`buildDamagePanelData`、`GetNotificationDetail`、`AgreeDamage`、`loadDamagePayment`、`/pay/prepay` 共用该混合结果 | `backend/handlers/damage_refund.go:15-85`；`backend/handlers/order.go:315-385`；`backend/handlers/appeal.go:658-800`；`backend/handlers/payment_calculate.go:322-355`；`backend/handlers/wechatpay_prepay.go:331-341`；`backend/handlers/notification.go:165-172` |
| 5 | 截图形状（纯乐币 10 点 / 合同租金 10 元 / 实租 1 天 / 实际租金 1 元 / 物流 1 元 / 定损 1 元 / 押金 0 / 比例 1/1）在现实现下：`p_used=10`、`cap=1`、`p_consumed=1`、`p_refund=9`、`cash_paid=0`、`net_cash_cents=-200`；但 `computeDamageBreakdown` 得 `paid_total=1000`、`due=300`、`refund=700`（“应退 ¥7”），`ResolveAppeal`/通知另有按押金差得出“应退款 ¥9” | `backend/services/settlement_refund_spec.go:90-183`（spec 口径）；`backend/handlers/damage_refund.go:53-64`（混合公式） |
| 6 | `buildRefundReceipt` 的“应付合计 = `TotalRefund + RentPayable + DamageDeducted + OverdueChargesTotal`”混入退款/漏物流费；“其中赠点抵扣”取 `order.GiftPointsUsed.ToYuan()`（使用点数非消耗点数）；“现金应付”取 `CashBasis`（不是现金补缴/实收）；“实际退款合计 = netRefund + GiftPointsRefunded”把现金与乐币混加 | `backend/handlers/user_settlement.go:1710-1752` |
| 7 | `buildShortfallBreakdownText` 已付总额含乐币面值；`executeRefund` 的 `shortfallAD.breakdown.paid_total` 用 `order.CashPaid + Prepaid + Gift`（含乐币）；`loadShortfallPayment` 以 `PayableShortfall > 0` 判补缴并输出 `paid_total` 含乐币；`loadCancelledOrderRefund` 输出混合 `total_paid/total_refund` | `backend/handlers/user_settlement.go:491-541,1829-1847`；`backend/handlers/payment_calculate.go:357-414,466-496` |
| 8 | `ResolveAppeal` 的 `adjust`/`confirm` 分支用 `finalAmount` 与 `order.Deposit` 比较决定状态/通知，文案为“将退还差额 ¥...”/“需支付差额 ¥...”，与租金/物流/乐币账户无关 | `backend/handlers/appeal.go:252-332,404` |
| 9 | `AgreeDamage` 用混合 `bd.PayCents`/`RefundCents` 分流并写通知/action_data/damage 支付记录；`executeRefund` 仅在 `damageYuan > refund` 调用 | `backend/handlers/appeal.go:658-800` |
| 10 | `payment_shortfall` 支付成功只更新订单/结算，不发送独立的补缴成功通知；既有补缴通知混用 `paid_total` 含乐币 | `backend/handlers/wechatpay_callback.go:467-502`；`backend/handlers/user_settlement.go:526-562` |
| 11 | `fee_detail` 的 settled 分支只透传 `paid_block` / `payable_block` / `net_block` / `segment_model` / `discounted_due`，不透传账户字段 | `backend/handlers/order.go:395-434` |
| 12 | 既有测试固化旧口径：`fee_summary_1756_test.go:142` 断言 unsettled 0 差额为 `refund`；`settlement_notify_net_2453_test.go:29-38` 断言混合“实际退款合计”；`refund_appeal_notify_test.go:308` 断言旧“应付合计 3530.00”；`damage_shortfall_3602_test.go:162-189,306-321` 断言旧 details 键集与 `paid_total` 混合结构；`shortfall_1746_test.go:275-296,415-421` 断言旧 action_data/details | `backend/handlers/fee_summary_1756_test.go`、`settlement_notify_net_2453_test.go`、`refund_appeal_notify_test.go`、`damage_shortfall_3602_test.go`、`shortfall_1746_test.go` |
| 13 | Rev 1 未登记 #3291 R6 面板断言：`TestDamagePanel_DisputeIsolation_3291` 冻结旧面板“不扣逾期”口径（`PANEL_REFUND=50000` / `PANEL_PENDING_REFUND=20000`），与 Rev 1 B2/D5 的 `buildDamagePanelData` 统一账户口径 `refund=bd.RefundCents`（`net_cash` 含逾期）冲突；`docs/cases/settlement-accounting-rules.md:55` 仍写“面板预览沿用 #3291 D-9 不扣逾期” | `backend/handlers/settlement_dispute_3291_test.go:266-279`；`docs/cases/settlement-accounting-rules.md:55`；`docs/evidence/3291/plan.md` D-9；`docs/evidence/3602/plan.md` D2 |
| 14 | Rev 2 未登记 `refund_flow_test.go` 时间漂移 fixture：`refundFlowSeed` 固定 `StartDate=2026-07-01` / `EndDate=2026-07-30` / `rent_days=30`，但 `TestRefundPath2_AcceptThenStaffRefund` 的 `scan_time` 取 `time.Now().UTC()`；在 2026-12-22 运行产生约 145 天逾期费，D11/B3 统一账户口径把逾期计入 `net_cash` → `NetCashCents < 0` → AgreeDamage 走现金补缴分支（`pending_damage_response`），旧断言 `deposit_refunding` 失败 | `backend/handlers/refund_flow_test.go:44-135`；`backend/handlers/warehouse.go:689-726`；escalation #6 复现 `cd backend && go test ./handlers -run '^TestRefundPath2_AcceptThenStaffRefund$' -count=1 -v`（expected `deposit_refunding`, actual `pending_damage_response`） |

## 变更设计（实现前锁定）

### 公共口径（所有文件共用，不允许各写第二份公式）

- **唯一计算源**：`computeSettlement`（内部扩展 `computeSettlementWithDamageOverride(order, db, overrideCents *int64)`）→ `services.ComputeRefundSpec`；所有下游只消费返回的 `settlementResult` 分账户字段，禁止再拼 `paid_total - due` 混合公式。
- **`settlementResult` 新增（全 int64，分/点分离）**：
  - 乐币：`PointsUsedPoints` / `PointsCapPoints` / `PointsConsumedPoints` / `PointsRefundPoints`（点）；`PointsUsedCents` / `PointsConsumedCents` / `PointsRefundedCents`（面值分，`= points*100`）。
  - 现金：`CashPaidCollectedCents`（支付时实收现金，取自 `OrderLedger.Paid`；无账本回退 ledger 覆盖前的 `order.CashPaid`，**不因退款回调归零**）、`CashPaidNetCents`（`specInput.CashPaidNetCents`）、`CashRefundableCents`（执行应退 = `max(0, NetCashCents)`）、`CashShortfallCents`（执行应补缴 = `max(0, -NetCashCents)`）、`NetCashCents`、`NetCashDirection`（`refund|shortfall|none`）、`CashRefundableGrossCents`（spec 毛额）、`PayableShortfallGrossCents`（spec 毛额）。
  - 应付：`AfterCouponRentCents`（券后实际租金 = `spec` 输入 `R_after_coupon_cents`，用同一 `afterCouponCents` 变量避免浮点二次取整）、`PayableTotalCents`（= `AfterCouponRentCents + c(overdueFee) + c(shippingFee) + c(undisputedDamage)`，与 `payable_block.subtotal` 逐分相等）。
  - `netCashDirection(n int64) string`：`n > 0 -> "refund"`、`n < 0 -> "shortfall"`、`n == 0 -> "none"`；`net_block` 与账户对象共用该 helper（唯一判定）。
- **Breakdown 新增对象（单位在键名显式，分/点不混）**：
  - `points_account`: `used_points`、`cap_points`、`consumed_points`、`refund_points`（点）；`used_cents`、`consumed_cents`、`refund_cents`（面值分）。
  - `cash_account`: `cash_paid_collected_cents`、`cash_paid_net_cents`、`cash_refundable_cents`、`cash_shortfall_cents`、`net_cash_cents`、`net_cash_direction`（string）、`cash_refundable_gross_cents`、`payable_shortfall_gross_cents`。
  - `payable_account`: `rent_list_cents`、`coupon_discount_cents`、`rent_after_coupon_cents`、`overdue_fee_cents`、`shipping_fee_cents`、`damage_fee_cents`（未争议/已裁决扣款）、`disputed_amount_cents`（#3291 隔离）、`payable_total_cents`。
- **旧字段兼容语义（保留但不作为新逻辑输入）**：`total_refund` = 乐币退还面值 + 现金退款毛额（混合展示-only，deprecated，不得用于方向/通知/收据）；`cash_refundable` / `payable_shortfall` 保持毛额（deprecated，执行看 `cash_account` / `net_cash_cents`）；`net_block.direction` / `net_block.amount` 改用 `netCashDirection(NetCashCents)` 与 `abs(NetCashCents)`（不再用 `totalRefund > 0`，unsettled 0 差额也返回 `none`）；`fee_items` 保留既有展示结构但不再是方向判定源；`docs/spec/api/api.md` 注明旧字段语义与替代字段。

### B1 `backend/handlers/user_settlement.go`（核心计算 + 收据/补缴文本 + action_data）

1. 在 `computeSettlement` 入口先读取 ledger 后保留支付期实收：`if l, err := LoadOrderLedger(...); err == nil && l.HasLedger { cashPaidCollectedCents = int64(l.Paid); order.CashPaid = l.Net } else { cashPaidCollectedCents = int64(order.CashPaid) }`。
2. 拆出 `computeSettlementWithDamageOverride(order, db, damageOverrideCents *int64)`：`computeSettlement` 以 `nil` 调用；override 非 nil 时强制 `damageDeducted = float64(*override)/100` 且不把该金额视作待裁决争议（用于 `AgreeDamage` / `ResolveAppeal` 的已裁决/待确认金额），其余计算走同一 `ComputeRefundSpec`；任何 error 保持零值结果 + error（fail-closed）。
3. `settlementResult` 与 Breakdown 按公共口径填充 `points_account` / `cash_account` / `payable_account` 及字段；`cash_paid` legacy 键仍保留（现有 shortfall 结算 due 计算依赖），另增 `cash_paid_collected` 及账户对象。
4. `payable_block`：
   - 新增 `damage_fee: {"amount": c(undisputedDamage)}`（争议金额不进入；`damage_fee_cents` 仍保留全额+`disputed_amount_cents`）。
   - `subtotal` 改为 `AfterCouponRentCents + c(overdueFee) + c(shippingFee) + c(undisputedDamage)`（与 `payable_account.payable_total_cents` 逐分相等）；`actual_rent.amount` 保持 `c(rentPayable)`（阶梯/标价展示），`discount_amount = max(0, c(rentPayable) - c(afterCouponYuan))`（券抵扣，复用既有 `discount_amount` 键，不再用含乐币的 discountedRent 差值）。
5. `net_block`：`direction = netCashDirection(NetCashCents)`；`amount = c(abs(NetCashCents)/100)`（即 `abs(NetCashCents)` 分）；删除 unsettled 0 差额回退 `refund` 的旧分支。
6. `buildRefundReceipt`：
   - 应付合计 = `s.PayableTotalCents / 100`（无账户字段的旧客户端兼容从 `Breakdown.payable_account.payable_total_cents` 取；手写测试必须填账户字段或设置 `Breakdown` 账户对象），列出租金（券后）/物流/逾期/损坏分项；
   - “乐币消耗：%d 点（面值 ¥%.2f）”（`PointsConsumedPoints` / `PointsConsumedCents`，禁止用 `order.GiftPointsUsed` 顶替）；“乐币退还：%d 点（面值 ¥%.2f）”（`PointsRefundPoints > 0`）；“退回微信：¥%.2f”（仅 `NetCash > 0` 时）或“应补缴现金：¥%.2f”（仅 `NetCash < 0` 时），两者互斥；删除“其中赠点抵扣”“现金应付”“实际退款合计”混合行；
   - “押金退还”沿用 `RemainingDeposit`；保留感谢语与收支明细；任何分支不出现“仅”字，也不混加乐币+现金合计。
7. `buildRefundActionData` 保留 `refund_cents` / `shortfall_cents` / `gift_refund_cents`（net 执行口径），新增 `points_refunded_points`、`cash_refundable_gross_cents`、`payable_shortfall_gross_cents`、`net_cash_direction`（由 accounts 产出）。
8. `buildShortfallBreakdownText`：逐项用账户口径（租金=券后实际租金、物流/逾期/损坏=未争议）；“已收现金”= `CashPaidCollectedCents`（不含乐币）；“乐币消耗：X 点（面值 ¥Y）”单列；结论“需补缴：¥(-NetCash)”（保持 #2453 净额）；不出现退款进度/“退款”字样。
9. `executeRefund` 补缴分支的 `shortfallAD.breakdown`：改为账户字段（`rent_after_coupon_cents`、`overdue_fee_cents`、`shipping_fee_cents`、`damage_amount_cents`、`payable_total_cents`、`cash_paid_cents`、`points_used`、`points_consumed`、`points_refund`、`cash_shortfall_cents`、`net_cash_cents`）；`shortfall_amount` = `CashShortfallCents`；补缴通知正文只围绕补缴义务（不引用退款）。
10. `loadShortfallPayment` 见 B4；`ConfirmSettlement` / `StaffRefundOrder` / `CalculateSettlement` 响应沿用 net 口径并可选附带账户字段（`CalculateSettlement` 直接返回 Breakdown，自带新对象）。

### B2 `backend/handlers/damage_refund.go`（定损单一权威分账户化）

- `damageBreakdown` 改为分账户字段：`RentCents`（券后实际租金）、`ShippingCents`、`DamageCents`（override 或未争议）、`DepositCents`、`PaidTotalCents`（**现金**支付期实收，不含乐币面值；保留字段名但修正语义）、`CashPaidNetCents`、`PointsUsed` / `PointsCap` / `PointsConsumed` / `PointsRefund`（点）、`PointsConsumedCents` / `PointsRefundCents`、`NetCashCents`、`NetDirection`、`PayCents`（= `CashShortfallCents`，仅现金补缴）、`RefundCents`（= `CashRefundableCents`，仅现金退款，绝不含乐币）、`CashRefundableGrossCents`、`PayableShortfallGrossCents`、`PayableTotalCents`、`DepositDeductionCents`。
- `computeDamageBreakdown(db, order, damageOverrideCents)`：调用 `computeSettlementWithDamageOverride`；所有字段直接映射 `settlementResult` 的账户字段，删除 `due = rent+shipping+damage; net = paidTotal - due` 旧混合公式。
- `computeDamageRefund` 保持薄包装（测试用），直接映射分账户值；不写第二套公式。
- `buildDamagePanelData`（`order.go`）：输出 `actual_rent_amount`=bd.RentCents、`shipping_fee`、`deposit`、`paid_total`=bd.PaidTotalCents（现金）、`refund`=bd.RefundCents（现金）、`shortfall`=bd.PayCents（现金）、`payable_total`=bd.PayableTotalCents；新增 `points_used` / `points_cap` / `points_consumed` / `points_refund` / `points_refund_cents` / `net_cash` / `net_cash_direction` / `cash_refundable_gross` / `payable_shortfall_gross`；`disputed_amount`/`undisputed_damage_amount`/`settlement_hold` 保留不变。`GetNotificationDetail` 经同一 `buildDamagePanelData` 自动同源（不另写公式）。
- **面板口径 supersede（Rev 2，D11）**：#3709 统一账户执行口径优先于 #3291 D-9 / #3602 D2 的“面板预览不扣逾期”旧口径——`buildDamagePanelData` 的 `refund`/`shortfall` 直接取统一账户 `CashRefundableCents`/`CashShortfallCents`（由 `net_cash` 决定，含逾期费/物流费/未争议损坏），`net_cash_direction` 同步；不再在面板内拼 `paid_total - damage - rent - shipping` 旧公式。按 #3291 R6 夹具（`deposit=50000`、`cash_paid=60000`、`rent=10000`、`overdue=10000`、`shipping=0`、`disputed damage=30000`）：申诉期 `net_cash=40000` → `PANEL_REFUND=40000`，待回应期 `net_cash=10000` → `PANEL_PENDING_REFUND=10000`，两态差额仍为 `30000 = disputed_amount`；`settlement_hold` 断言不变。同步翻转 `settlement_dispute_3291_test.go` 并在 `docs/cases/settlement-accounting-rules.md` / `docs/cases/cases.md` / `docs/cases/settlement-refund-spec-v2.md` 记录 supersede 旧值（历史 `docs/evidence/3291/R6-damage-panel.txt` 不重写）。

### B3 `backend/handlers/appeal.go`（AgreeDamage / ResolveAppeal 统一账户分流）

- `AgreeDamage`：
  - `bd` 来自 `computeDamageBreakdown(db, order, &damageCents)`；分流只看现金执行方向：`bd.NetCashCents < 0` → 需补缴现金（`nextOrderStatus` 保持当前、建 pending `damage` 记录金额 = `bd.PayCents`、通知 `action_data.pay_amount = bd.PayCents`）；否则进入 `deposit_refunding` 退款流程（`bd.NetCashCents >= 0`，即使现金为 0 但有乐币退还也走退款流程）。
  - 通知正文/action_data 使用分账户：`pay_amount`=bd.PayCents、`refund_amount`=bd.RefundCents、`net_cash`=bd.NetCashCents、`net_cash_direction`=bd.NetDirection、`points_refund`=bd.PointsRefund、`points_refund_cents`=bd.PointsRefundCents；若乐币退还 >0 追加“乐币退还 X 点（面值 ¥Y）”，若现金补缴 >0 写“需补缴 ¥X”，若现金退款 >0 写“应退现金 ¥X”，无任何混合“应退/应退款”合计，且不出现“仅”字。
  - 最终结算触发：当 `bd.NetCashCents >= 0`（无需现金补缴）时调用 `executeRefund`（不再用 `damageYuan > refund` 旧判定），使乐币退还/押金退还闭环；若 `bd.PayCents > 0` 则与既有支付回调路径保持一致（不提前结算）。
- `ResolveAppeal`：
  - 先按 decision 决定 `finalAmount`（no_damage=0、adjust=AdjustAmount、confirm=DamageAmount）；调用 `computeDamageBreakdown(db, order, &finalCents)` 得到统一账户结果（override 路径视为裁决额，不再受 pending appeal 争议隔离影响），用于**全部**状态判断与通知：
    - 现金补缴判定 `bd.NetCashCents < 0`（取代 `finalAmount` 与 `order.Deposit` 比较）；需补缴 → 保持既有 payment 分支的目标状态（adjust 保持 `order.Status`，confirm 沿用既有 `OrderStatusCompleted` 由 `executeRefund` 在缺额时回退 returning），通知金额=`bd.PayCents`，action_data 含 `pay_amount`/`shortfall_cents`/`points_refund`/`net_cash`/`direction`；不再写“需支付差额 ¥(finalAmount-deposit)”；
    - 其余情况 → 进入 `deposit_refunding`（现金退款/仅乐币退还/无资金动作均按账户结果），通知按实际存在项分列：乐币退还 X 点（面值 ¥Y）/ 应退现金 ¥Z / 无现金与乐币退补；不再写“将退还差额 ¥(deposit-finalAmount)”；
    - 删除所有 `order.Deposit` 差公式与混合金额；`nextOrderStatus == completed` 的 receipt/action_data 继续用 `buildRefundReceipt`/`buildRefundActionData`（其输出已按 B1 修正）；staff 通知沿用。
  - 状态机本身（哪些状态可进入结算/待补缴门禁/库存解耦）不在本单修改，仅替换判断金额源为分账户。

### B4 `backend/handlers/payment_calculate.go`（定损/补缴/退款/取消支付确认页数据）

- `loadDamagePayment`：`resp.Amount = float64(bd.PayCents)`（现金补缴；净额方向为退款/零时 0，prepay 现有 `<=0` 拒绝逻辑正确）；`Details` 保留/更新分账户键（`rent_subtotal`=券后租金、`deposit`、`shipping_fee`、`paid_total`=现金实收、`damage_amount`=生效定损、`deposit_deduction`、`pay_amount`=现金补缴、`refund_amount`=现金退款、`points_used`、`points_cap`、`points_consumed`、`points_refund`、`points_refund_cents`、`net_cash`、`net_cash_direction`）；金额全部分，乐币点数为点。
- `loadShortfallPayment`：改用 `result.NetCash < 0` 判补缴（非 `result.PayableShortfall > 0`）；`resp.Details` 输出 `shortfall_amount`（record.Amount）、`rent`（券后租金分）、`shipping_fee`、`overdue_fee`、`damage_amount`、`payable_total`、`paid_total`（现金实收，不含乐币）、`cash_paid_collected`、`points_consumed`、`points_refund`、`net_cash`；不再把乐币面值混入 `paid_total`。
- `loadRefundPayment`：`resp.Amount = settlement.CashRefundable`（净现金）；`Details` 增加 `cash_refundable`、`points_refunded`（点 = `gift_points_refunded/100`）、`points_refunded_cents`、`net_cash_direction`（从 breakdown `cash_account` 读取，旧记录回退 `refund`）；不再把 `gift_refunded` 与现金合计混为单一退款金额。
- `loadCancelledOrderRefund`：取消退款按分账户输出 `cash_paid`（账本净额）、`cash_refundable`（同现金）、`prepaid_used`/`prepaid_refunded`、`points_used`/`points_refunded`（点，由 `GiftPointsUsed` 分存储换算）、`points_refunded_cents`；`resp.Amount = cashPaid`（现金执行额）；旧混合 `total_paid/total_refund` 仅保留为 deprecated 兼容键并在 `docs/spec/api/api.md` 注明不得用于新逻辑/前端新口径（本单不删除旧键以免破坏既有页面解析）。
- `wechatpay_prepay.go` 定损/补缴定价保持经 `loadDamagePayment` / `loadShortfallPayment` 读取；因 `computeDamageBreakdown` 返回新分账户结果，无额外公式；错误继续显式返回 409/500，不静默。
- `backend/handlers/notification.go`：`GetNotificationDetail` 继续经 `buildDamagePanelData`；仅当 `buildDamagePanelData` 因新字段错误时保持 500 传播，不新增公式。

### B5 `backend/handlers/wechatpay_callback.go`（补缴成功通知独立发送）

- `applySideEffects` 的 `payment_shortfall` 分支：在关闭 pending 补缴记录后判断 `RowsAffected > 0`（仅首次闭环生效，回调重放幂等不重发）；`applyShortfallSettlement` 成功后，在同一 `tx` 内创建独立客户通知：`Title="补缴成功"`、`Content` 仅陈述补缴义务已完成/订单已结清（如“您的订单补缴已成功，订单已完成结算。”，不得引用退款进度/退款金额/“仅”字）、`Type="order"`、`RefType="order"`、`RefID=orderID`、`ActionType="order"`、`ActionData={"order_id":"..."}`（本地 user id 沿用既有 `order.UserID`/`applySideEffects` 约定）；创建失败显式返回 error（不得 `log` 后继续成功）。
- OREZ waived 路径经同一 `applySideEffects` 自动获得该通知。

### B6 测试（新增 + 翻转旧断言）

新增 `backend/handlers/settlement_accounts_3709_test.go`（复用 `testfixtures.SetupTestDB` / `SeedOrderParents` / `newCustomerRouter` / `setupTestRouter`，禁止局部 DDL/清表）：
1. `seedScreenshotOrder3709` 新增截图订单形状 fixture：合同 10 元（`base_daily_rent=1000` 分、`rent_days=1/10` 配置按实际租期 1 天产生实际租金 1 元；`tier_segments` 1 天 rate=1000），`GiftPointsUsed=1000` 分（10 点），`CashPaid=0`，`Deposit=0`，`ShippingFee=100` 分，`PointsPolicySnapshot={"ratio_num":1,"ratio_den":1}` 或 `{"pay_ratio":1}`，定损 `100` 分，实际租期 1 天（DeliveredAt/ReturnedAt 同小时或跨日按 `CalculateLeaseDays=1`）。
2. `TestSettlementAccounts_Screenshot_3709`：断言 `computeSettlement` 账户字段：`PointsUsedPoints=10`、`PointsCapPoints=1`、`PointsConsumedPoints=1`、`PointsRefundPoints=9`、`PointsConsumedCents=100`、`PointsRefundedCents=900`、`CashPaidCollectedCents=0`、`NetCashCents=-200`、`CashShortfallCents=200`、`CashRefundableCents=0`、`NetCashDirection="shortfall"`、`AfterCouponRentCents=100`、`PayableTotalCents=300`；Breakdown `payable_account` 与 `payable_block.subtotal` 均=300 且 `payable_block.damage_fee.amount=100`、`net_block.direction="shortfall"`、`net_block.amount=200`；通过真实 `GET /api/orders/:id`（`GetOrder`）与 `GET /api/user/settlements/:id/calculate`（`CalculateSettlement`）断言 `fee_detail.points_account/cash_account/payable_account` 与 calculate 响应同名对象逐字段相等。
3. `TestSettlementAccounts_Combinations_3709`：表驱动覆盖 7 组：退乐币+补现金、退乐币+退现金、仅退乐币、仅退现金、仅补现金、无资金动作、毛额两侧均非零但轧差单方向（如 cash gross 500 + payable gross 300 → net cash 200 refund）；对每组断言现金/乐币分列、`net_cash_direction` 与符号一致、`payable_total == rent_after_coupon+overdue+shipping+damage`、`net_block.direction/amount == abs/sign(net_cash)`、不出现混合“退款合计/净额”字段参与方向判断。
4. `TestDamageUnifiedAccounts_3709`：截图形状报告下 `buildDamagePanelData` 返回 `refund=0`、`shortfall=200`、`paid_total=0`、`actual_rent_amount=100`、`points_consumed=1`、`points_refund=9`、`net_cash=-200`、`payable_total=300`；`loadDamagePayment` `Amount=200` 且 Details 自洽（`pay_amount=200`、`refund_amount=0`、`points_refund=9`、`net_cash=-200`）；`GetNotificationDetail` 的 `ref.damage` 同值；`/pay/prepay` 用客户端伪造金额仍以 200 分服务端定价（通过现有 stub 测试模式或直接断言 `loadDamagePayment`）；`AgreeDamage` 返回 `payment_required=true`、`amount=200`、pending damage 记录=200 分、通知 action_data `pay_amount=200`/`refund_amount=0`/`points_refund=9`/`net_cash=-200`，通知正文不含“应退 ¥7”/“应退款 ¥9”/“¥7.00”/“¥9.00”退款表述且无“仅”字；`buildRefundReceipt` 输出应付合计 ¥3.00、乐币消耗 1 点（面值 ¥1.00）、乐币退还 9 点（面值 ¥9.00）、应补缴现金 ¥2.00，不含“退回微信：¥7.00”/“¥9.00”/混合“实际退款合计”。
5. `TestResolveAppeal_Accounts_3709`：截图形状/含押金差场景调用 `ResolveAppeal`（confirm/adjust/no_damage 子用例）：断言 notification `Content` 与 `action_data` 的 `pay_amount`/`points_refund`/`net_cash`/`direction` 来自账户结果，不再出现“将退还差额”/“需支付差额”公式；`no_damage` 等无押金差场景仍正确返回/通知。
6. `TestShortfallAndCancelAccounts_3709`：补缴场景调用 `executeRefund`：补缴通知 action_data breakdown 用账户字段且 `paid_total` 为现金（不含乐币），补缴正文不含“退款”进度；`loadShortfallPayment` 返回 `shortfall_amount=200`、`payable_total=300`、`paid_total=0`、`points_consumed=1`；`applySideEffects`（真实 `payment_shortfall` 记录）后产生 1 条 `Title="补缴成功"` 通知，正文不含退款进度/“仅”，重复调用不再新增（幂等）；`loadCancelledOrderRefund` 纯乐币/现金混合订单返回 `cash_refundable` 与 `points_refunded` 分列值；`loadRefundPayment` 返回现金与乐币分列。

修订既有测试（见 `### 被翻转的既有断言`）：`fee_summary_1756_test.go`、`settlement_notify_net_2453_test.go`、`refund_appeal_notify_test.go`、`damage_shortfall_3602_test.go`、`shortfall_1746_test.go`、`damage_notify_detail_1858_test.go`、`settlement_dispute_3291_test.go`（#3291 R6 面板断言按 D11 翻转：`PANEL_REFUND: 50000→40000`、`PANEL_PENDING_REFUND: 20000→10000`，保留 `PANEL_STATE_DIFF=30000`、`disputed_amount`、`settlement_hold` 断言与 `TOKEN=VALUE` stdout 输出；注释改为统一账户口径并引用 #3709）、`refund_flow_test.go`（Rev 3：新增共享常量 `refundFlowScanTime = time.Date(2026, 7, 30, 12, 0, 0, 0, time.UTC)`，`TestRefundPath2_AcceptThenStaffRefund` / `TestDamageNotificationRefID` / `TestAssessDamage_StatePreserved` 的 `scan_time` 改用该常量替换 `time.Now().UTC()`；在合同覆盖 30 天内逾期=0 → 接受定损走 `deposit_refunding` → 员工退款 → `completed`，保留 #1607 测试意图；不修改生产逻辑），并保持 `settlement_spec_preview_2424_test.go`、`damage_payment_3551_test.go`、`settlement_1836_test.go`、`damage_photos_3617_test.go` 等既有回归通过（改动仅限因新字段/新语义必须翻转的断言与时间漂移 fixture，逐条列入下表）。

### B7 `scripts/verify-3709.sh`（证据 runner，遵循 #3046）

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3709`（dirty 仅统计产品文件，排除 `docs/evidence/3709` 与 `tmp`）；末行 `verify_lib_finish 3709`；支持 `r1|r2|r3|r4|r5|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；测试库环境复用 `verify-3583.sh` 的 `POSTGRES_*` / `TUNELOOP_TEST_DB=tuneloop_test_3709` / `unset TUNELOOP_TEST_ALLOW_SKIP`（缺库判红，不允许 SKIP 冒充通过）。
- `r1` → `docs/evidence/3709/R1-accounts.txt`：`cd backend && go test ./handlers -run '^(TestSettlementAccounts_Screenshot_3709|TestSettlementAccounts_Combinations_3709)$' -count=1 -v`，采集 R1 tokens。
- `r2` → `docs/evidence/3709/R2-damage-unified.txt`：`cd backend && go test ./handlers -run '^(TestDamageUnifiedAccounts_3709|TestResolveAppeal_Accounts_3709)$' -count=1 -v`，采集 R2 tokens。
- `r3` → `docs/evidence/3709/R3-payment-notify.txt`：`cd backend && go test ./handlers -run '^(TestShortfallAndCancelAccounts_3709)$' -count=1 -v`，采集 R3 tokens。
- `r4` → `docs/evidence/3709/R4-regression.txt`：`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^(TestGetOrder_FeeDetail_Unsettled|TestGetOrder_FeeDetail_Settled|TestBuildRefundReceipt_NetCash_2453|TestBuildRefundActionData_NetCash_2453|TestBuildShortfallBreakdownText_NetCash_2453|TestBuildRefundReceipt_IncludesAllLines|TestResolveAppeal_Final_RefundReceiptAndStaffNotify|TestInspectReturn_Good_RefundReceiptNotification|TestDamageShortfall3602_SingleSource|TestDamageReceipt3602_DepositBreakdown|TestDamagePrepay3602_ServerPriced|TestDamagePayment3551_NoAutoRefund|TestShortfallNotification_Structured|TestCalculatePayment_Shortfall|TestRefundReceipt_ThankYouAndPayments|TestExecuteRefund_ShortfallCreatesPaymentRecord|TestExecuteRefund_ShortfallIdempotent|TestApplySideEffects_ShortfallClosesLoop|TestGetNotificationDetail_DamageRef_RefundShape|TestGetNotificationDetail_DamageRef_ShortfallShape|TestAgreeDamage_IdempotentGuard|TestSubmitAppeal_GuardPendingOnly|TestAgreeDamage_CustomerNoTenant|TestDamagePanel_DisputeIsolation_3291|TestComputeSettlement_DisputeIsolation_3291|TestComputeSettlement_NoAppealFullDeduction_3291|TestExecuteRefund_DisputePendingBlocked_3291|TestGetOrder_DamagePanel|TestGetOrder_DamagePanel_FromDamageReport|TestRefundPath2_AcceptThenStaffRefund|TestDamagePhotos3617_.*|TestSettlementSpecPreview_2424|TestSettlementSpecSwitch_2424|TestDeriveRefundSpecInput_2424|TestSettlement1836_.*)$' -count=1`（`-run` 定向，不跑全量），采集 R4 tokens；`R4_LEGACY_ASSERTIONS_UPDATED=1` 的静态校验纳入 `settlement_dispute_3291_test.go` 的 `40000`/`10000` 翻转断言与 `#3709` 注释（防止旧 50000/20000 断言回潮），以及 `refund_flow_test.go` 的固定 `scan_time` 锚点（含 `refundFlowScanTime` 与 `2026-07-30T12:00:00Z`，且不得含 `"scan_time": time.Now().UTC()`；防止时间漂移回潮）。Rev 3 修改后需在 fix commit 后干净工作树重生成 R1–R5 全部证据（至少 R4 必须重跑），不沿用旧 build/commit 证据。
- `r5` → `docs/evidence/3709/R5-docs.txt`：静态 `grep -F` 断言 5 份文档含账户字段/净额方向/应付损坏行/通知规则约定与原 #3291/#3602 面板口径 supersede 记录（`docs/cases/settlement-accounting-rules.md` 不得再含“面板预览沿用 #3291 D-9 不扣逾期”，须含 #3709 面板 supersede；`cases.md`/`settlement-refund-spec-v2.md` 须含面板口径 supersede 记录），并断言 `scripts/api-endpoint-check.sh --extract` 输出同时包含 `GET /api/orders/:id` 与 `GET /api/user/settlements/:id/calculate` 两条路由，采集 R5 tokens（含 `R5_DOC_PANEL`）。
- token 唯一源为本计划 `### Evidence Contract`；runner 用 `contract-tokens.sh --plan docs/evidence/3709/plan.md --checklist` 生成，不手打；产物只在 fix commit 后干净工作树生成。

### B8 文档同步（Core Update，先文档后代码）

见 `## Core Update`。

## Dependencies

无前置依赖（Issue 明确：本单是后续状态机/前端改版的前置单）。本单不修改订单状态机、待补缴义务门禁、库存状态解耦、乐币恢复 fail-closed（由依赖的后续单处理）。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 在 `AGENTS.md` §Core Documents 清单内；`docs/cases/cases.md`、`docs/cases/settlement-refund-spec-v2.md` 与 `docs/cases/settlement-accounting-rules.md` 为结算/定损用例权威文档，一并同步（Rev 2 补入面板口径 supersede #3291/#3602）。先更新文档口径，再实现代码与测试。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §6.4 订单详情 `fee_detail` 无损坏赔偿行、无分账户对象、`net_block` 旧方向口径；§8.13 结算预览只列旧混合字段；定损 `damage` 字段只有 `refund/shortfall`；§8.11/支付计算未列分账户 details | 1) `fee_detail.payable_block` 增加 `damage_fee` 行并写明 `subtotal = 券后实际租金 + 逾期 + 物流 + 未争议损坏赔偿`；2) `net_block` 改为执行口径 `net_cash` 方向（refund/shortfall/none），注明旧 `total_refund`/`cash_refundable`/`payable_shortfall` 为 deprecated 展示毛额；3) `fee_detail` 与 §8.13 `GET /api/user/settlements/:id/calculate` 响应增加并说明 `points_account` / `cash_account` / `payable_account` 字段与单位（点 vs 分）；4) 定损 `damage` 对象与 `/pay/calculate`（damage/payment_shortfall/refund）details 更新为分账户字段（`points_refund`、`net_cash`、`net_cash_direction`、`payable_total`、`cash_refundable`/`cash_shortfall`）；5) 取消退款/退款确认页 details 分列现金与乐币，旧混合 `total_refund` 标注 deprecated 仅兼容 | 本单改变对外结算字段与方向判定，核心 API 文档必须与实现一致，前端后续改版依据此契约 |
| `docs/spec/ui/ui.md` | §订单详情费用信息与定损/补缴说明仍描述旧的混合 `net_block`/`应退/应补` 与收据合计口径，未说明损坏行与乐币/现金分列 | 补充：费用信息应付段新增“损坏赔偿（未争议金额）”行；净额段使用 `net_block` 执行方向（`net_cash`）；乐币消耗/退还（点+面值）与现金退款/补缴分列展示，禁止混加为单一“退款合计”；定损通知/确认框与收据/补缴页按 `points_account`/`cash_account` 分列，不出现旧“应退 ¥7/应退款 ¥9”混合数字；补缴通知只描述补缴义务，补缴成功独立通知 | UI 展示契约需与后端分账户口径一致，避免后续前端继续读旧混合字段 |
| `docs/cases/cases.md` | §2.7 归还退款结算仍以旧整单 `r` 与混合 `应退原价/补缴` 公式描述，定损/补缴/通知章节未写分账户规则 | 在 §2.7 补充分账户字段与执行方向规则（`net_cash` 唯一决定现金退补；乐币消耗/退还单独核算；`payable_total` 含未争议损坏赔偿；争议按 #3291 隔离）；§定损/归还验收通知补写：结算通知按实际存在项分列乐币/现金、不写“仅”字，补缴通知只围绕补缴义务，补缴成功独立通知；加入截图订单期望（10 点 → 消耗 1 点/退 9 点，现金补缴 2 元，应付合计 3 元）；补记面板口径 supersede #3291 D-9 / #3602 D2（面板 `refund`/`shortfall` 取统一账户 `net_cash` 执行口径，含逾期/物流/未争议定损） | 用例文档是验收权威，必须与统一计算口径同步 |
| `docs/cases/settlement-refund-spec-v2.md` | §0「对外字段」只列 `cash_refundable`/`payable_shortfall`/`net_cash`/`total_refund` 旧口径，未定义 `points_account`/`cash_account`/`payable_account` 与下游统一计算约束 | §0 增加对外分账户字段契约与单位、`net_block` 执行方向；明确所有下游（定损面板/通知/AgreeDamage/ResolveAppeal/收据/补缴/支付确认页/取消退款）统一消费 `computeSettlement`/`ComputeRefundSpec` 分账户结果，禁止混加乐币与现金；保留旧字段的兼容语义说明（deprecated，不作为执行/通知输入）；记录面板口径 supersede #3291 D-9 / #3602 D2（`net_cash` 含逾期） | 规格文档是计算权威；避免同一语义在两处定义漂移 |
| `docs/cases/settlement-accounting-rules.md` | §4 写“面板预览沿用 #3291 D-9 不扣逾期”，与 #3709 统一账户执行口径矛盾 | 将面板口径条目改为：面板预览与结算同源，`refund`/`shortfall` 取统一账户 `net_cash` 执行口径（含逾期费/物流费/未争议损坏），方向由 `net_cash_direction` 决定；明确 supersede #3291 D-9 / #3602 D2 的旧“不扣逾期”口径并指向 #3709 | 会计规则文档是定损/面板口径权威，不能保留与实现相反的旧公式 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 分账户字段与截图/组合 fixture：乐币点+面值、现金已收/退/补/net_cash 方向、应付合计含损坏行，`GET /api/orders/:id` 与 `GET /api/user/settlements/:id/calculate` 一致 | `backend/handlers/user_settlement.go`、`backend/handlers/order.go`、`backend/handlers/settlement_accounts_3709_test.go` | `bash scripts/verify-3709.sh r1`（`cd backend && go test ./handlers -run '^(TestSettlementAccounts_Screenshot_3709|TestSettlementAccounts_Combinations_3709)$' -count=1 -v`） | 截图订单形状（纯乐币 10 点、合同 10 元、实租 1 天、实租 1 元、物流 1 元、定损 1 元、押金 0、比例 1/1）与 7 组资金组合 | Go backend handlers（真实 PG 夹具 + handler） | `R1_PTS_USED=10`、`R1_PTS_CAP=1`、`R1_PTS_CONSUMED=1`、`R1_PTS_REFUND=9`、`R1_FACE_CONSUMED=100`、`R1_FACE_REFUND=900`、`R1_CASH_COLLECTED=0`、`R1_NET_SHORTFALL=200`、`R1_CASH_REFUND=0`、`R1_DIR_IS_SHORTFALL=1`、`R1_PAYABLE_SUBTOTAL=300`、`R1_PAYABLE_DAMAGE=100`、`R1_FEE_CALC_MATCH=1`、`R1_COMBO_CASES=7`、`R1_TEST_EXIT=0` | `docs/evidence/3709/R1-accounts.txt` |
| R2 定损/通知/接受/申诉统一分账户：面板/通知详情/pay calculate/prepay 金额=现金补缴 200、乐币退 9 点；收据无混合合计；ResolveAppeal 不按押金差公式 | `backend/handlers/damage_refund.go`、`backend/handlers/order.go`、`backend/handlers/appeal.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/settlement_accounts_3709_test.go` | `bash scripts/verify-3709.sh r2`（`cd backend && go test ./handlers -run '^(TestDamageUnifiedAccounts_3709|TestResolveAppeal_Accounts_3709)$' -count=1 -v`） | 截图订单 pending 定损 → buildDamagePanelData / GetNotificationDetail / loadDamagePayment / AgreeDamage / ResolveAppeal | Go backend handlers（真实 handler + DB） | `R2_PANEL_SHORTFALL=200`、`R2_PANEL_REFUND=0`、`R2_PANEL_PTS_REFUND=9`、`R2_PAYCALC_AMOUNT=200`、`R2_AGREE_PAYMENT=200`、`R2_AGREE_PTS_REFUND=9`、`R2_AGREE_NO_STALE=1`、`R2_RECEIPT_NO_MIX=1`、`R2_RECEIPT_PAYABLE=300`、`R2_RECEIPT_SHORTFALL=200`、`R2_APPEAL_NO_DEPOSIT_DIFF=1`、`R2_TEST_EXIT=0` | `docs/evidence/3709/R2-damage-unified.txt` |
| R3 补缴/退款/取消支付确认页分账户 + 补缴通知只写补缴义务 + 补缴成功独立幂等通知 | `backend/handlers/user_settlement.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/wechatpay_callback.go`、`backend/handlers/settlement_accounts_3709_test.go` | `bash scripts/verify-3709.sh r3`（`cd backend && go test ./handlers -run '^TestShortfallAndCancelAccounts_3709$' -count=1 -v`） | 截图单生成补缴记录 → loadShortfallPayment/executeRefund 通知/applySideEffects payment_shortfall/loadCancelledOrderRefund/loadRefundPayment | Go backend handlers（真实回调 side effects + DB） | `R3_SF_CALC_AMOUNT=200`、`R3_SF_DETAILS_OK=1`、`R3_REFUND_SPLIT_OK=1`、`R3_CANCEL_SPLIT_OK=1`、`R3_SF_SUCCESS_SENT=1`、`R3_SF_SUCCESS_ONCE=1`、`R3_SF_NO_REFUND_PROGRESS=1`、`R3_NOTIFY_NO_JIN=1`、`R3_TEST_EXIT=0` | `docs/evidence/3709/R3-payment-notify.txt` |
| R4 旧断言翻转后回归 + Go 编译/定向测试通过（含既有结算/定损/收据/补缴/#3291 面板/订单详情/退款流程回归用例） | `backend/handlers/user_settlement.go`、`backend/handlers/damage_refund.go`、`backend/handlers/order.go`、`backend/handlers/appeal.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/wechatpay_callback.go`、`backend/handlers/settlement_dispute_3291_test.go`、`backend/handlers/refund_flow_test.go` 及被修订测试文件 | `bash scripts/verify-3709.sh r4`（`cd backend && go build ./...` + 定向 `go test ./handlers -run '<B7 全量正则，含 TestDamagePanel_DisputeIsolation_3291|TestGetOrder_DamagePanel|TestRefundPath2_AcceptThenStaffRefund>' -count=1`） | fix commit 后干净工作树；既有结算/定损/收据/补缴/预览/#3291 面板/订单详情定损回归测试；`refund_flow_test.go` 固定 `scan_time` 在合同覆盖期内（逾期=0） | Go backend（build + targeted tests） | `R4_BUILD_EXIT=0`、`R4_TARGETED_OK=1`、`R4_LEGACY_ASSERTIONS_UPDATED=1`、`R4_TEST_EXIT=0` | `docs/evidence/3709/R4-regression.txt` |
| R5 5 份文档口径同步（账户字段、net_block 方向、应付损坏行、通知/收据规则、面板 supersede）与端点注册表静态核对 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/cases.md`、`docs/cases/settlement-refund-spec-v2.md`、`docs/cases/settlement-accounting-rules.md` | `bash scripts/verify-3709.sh r5`（`grep -F` + `bash scripts/api-endpoint-check.sh --extract`） | fix commit 后工作树（静态锚点） | docs（Markdown 静态断言）与路由注册表 | `R5_API_ACCOUNTS=1`、`R5_API_NETBLOCK=1`、`R5_API_PAYABLE=1`、`R5_UI_ACCOUNTS=1`、`R5_CASES_ACCOUNTS=1`、`R5_SPEC_ACCOUNTS=1`、`R5_DOC_PANEL=1`、`R5_ENDPOINTS_OK=1` | `docs/evidence/3709/R5-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go handler 定向测试（真实 PG 夹具 + HTTP handler）：截图 fixture、7 组合、fee_detail/calculate 一致性 |
| R2 | command | Go handler 定向测试：定损面板/通知详情/支付计算/prepay/AgreeDamage/ResolveAppeal 分账户 |
| R3 | command | Go handler 定向测试：补缴/退款/取消支付计算、补缴通知与补缴成功独立通知幂等 |
| R4 | command | `go build ./...` + 定向 `go test -run` 回归（不跑全量套件） |
| R5 | static | 5 份文档静态 `grep -F`（含 `R5_DOC_PANEL` 面板 supersede 锚点）+ `api-endpoint-check.sh --extract`（非 UI 交互行，UI 静态豁免见 Decision Lock D9） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `seedScreenshotOrder3709`：纯乐币 10 点（`GiftPointsUsed=1000` 分）、合同租金 10 元/实租 1 天/实际租金 1 元、物流 1 元、定损 1 元、押金 0、比例 1/1；另一组 7 组合 fixture（含 gross 两侧非零净单方向） | `bash scripts/verify-3709.sh r1`（内部 `go test ./handlers -run '^(TestSettlementAccounts_Screenshot_3709|TestSettlementAccounts_Combinations_3709)$'`；测试内走真实 `GetOrder`/`CalculateSettlement` handler） | `docs/evidence/3709/R1-accounts.txt`（文本：provenance + token + `RESULT:`） | exit 0；首行 provenance；15 个 R1 token 全部等于期望值；`R1_FEE_CALC_MATCH=1` 表示 `fee_detail` 三个账户对象与 calculate 响应逐字段一致；`R1_COMBO_CASES=7`；末行 `RESULT: PASS` | 仍用 `paidTotal - due` 混合公式 → `R1_PANEL`/`R1_NET_SHORTFALL` 失败、`R2` 也失败；`payable_block.subtotal` 不含损坏 → `R1_PAYABLE_SUBTOTAL=200` 非 300；`net_block` 用 `total_refund` 判方向 → `R1_DIR_IS_SHORTFALL=0`；乐币/现金混加 → `R1_PTS_REFUND`/`R1_NET_SHORTFALL` 断言失败 |
| R2 | 截图订单 pending 定损报告（`DamageAmount=100` 分），经 buildDamagePanelData / GetNotificationDetail / loadDamagePayment / AgreeDamage / ResolveAppeal | `bash scripts/verify-3709.sh r2`（内部 `go test ./handlers -run '^(TestDamageUnifiedAccounts_3709|TestResolveAppeal_Accounts_3709)$'`） | `docs/evidence/3709/R2-damage-unified.txt` | exit 0；首行 provenance；12 个 R2 token 等于期望值；面板 `refund=0/shortfall=200`、`points_refund=9`；AgreeDamage 待支付记录=200 分且通知 action_data 自洽；收据应付合计 300 分、现金补缴 200 分且无混合行；ResolveAppeal 通知/action_data 按账户且无押金差文案；末行 `RESULT: PASS` | 继续混合 `paid_total` → 面板 `shortfall=700/refund=700` 或出现“应退 ¥7”；通知/收据混加乐币 → `R2_RECEIPT_NO_MIX=0` 且 `R2_RECEIPT_PAYABLE` 非 300；`AgreeDamage` 仅按 `damageYuan > refund` 判定 → 不触发退款/点数闭环、`R2_AGREE_PTS_REFUND` 失败；`ResolveAppeal` 仍用押金差 → `R2_APPEAL_NO_DEPOSIT_DIFF=0` |
| R3 | 截图订单生成 pending `payment_shortfall` 记录（200 分）；`applySideEffects` 处理 `payment_shortfall` 记录；取消订单/退款结算 fixture | `bash scripts/verify-3709.sh r3`（内部 `go test ./handlers -run '^TestShortfallAndCancelAccounts_3709$'`） | `docs/evidence/3709/R3-payment-notify.txt` | exit 0；首行 provenance；9 个 R3 token 等于期望值；loadShortfallPayment 金额=200、details 现金/乐币分列；补缴通知 action_data 自洽且无退款进度；`applySideEffects` 后恰 1 条“补缴成功”通知且重放不新增；取消/退款详情分列；所有通知无“仅”字；末行 `RESULT: PASS` | 补缴判定仍用 `PayableShortfall > 0` 或 `paid_total` 含乐币 → `R3_SF_DETAILS_OK=0`；不发/重复发补缴成功通知 → `R3_SF_SUCCESS_SENT=0` 或 `R3_SF_SUCCESS_ONCE=0`；补缴通知引用退款 → `R3_SF_NO_REFUND_PROGRESS=0`；出现“仅” ─ `R3_NOTIFY_NO_JIN=0` |
| R4 | fix commit 后干净工作树；修订后的旧测试（含 #3291 R6 面板翻转与 `refund_flow_test.go` 固定 `scan_time=2026-07-30T12:00:00Z`）、#3291 争议夹具（`deposit=50000/cash_paid=60000/rent=10000/overdue=10000/disputed=30000` → 面板 `refund=40000/10000`）与全部既有结算/定损/补缴/订单详情定向回归 | `bash scripts/verify-3709.sh r4`（`cd backend && go build ./...` + 定向 `go test ./handlers -run '<B7 全量正则>'`；正则含 `TestDamagePanel_DisputeIsolation_3291`、`TestComputeSettlement_DisputeIsolation_3291`、`TestGetOrder_DamagePanel`、`TestRefundPath2_AcceptThenStaffRefund` 等） | `docs/evidence/3709/R4-regression.txt` | exit 0；首行 provenance；`R4_BUILD_EXIT=0`、`R4_TARGETED_OK=1`、`R4_LEGACY_ASSERTIONS_UPDATED=1`、`R4_TEST_EXIT=0`；旧断言翻转含 `settlement_dispute_3291_test.go` 的 `40000`/`10000` 断言与 `refund_flow_test.go` 的 `refundFlowScanTime`/`2026-07-30T12:00:00Z` 固定 `scan_time` 锚点（无 `"scan_time": time.Now().UTC()`）；末行 `RESULT: PASS` | 编不过或任何定向测试失败（含 `TestDamagePanel_DisputeIsolation_3291` 仍断言旧 50000/20000、或 `TestRefundPath2_AcceptThenStaffRefund` 仍因时间漂移逾期进入补缴） → `R4_BUILD_EXIT`/`R4_TARGETED_OK`/`R4_TEST_EXIT` 非期望值；旧断言（如 unsettled net_block=refund、混合“实际退款合计”、#3291 面板不扣逾期 50000/20000）未翻转或 `refund_flow_test.go` 仍用 `time.Now()` 作为 `scan_time` → 测试失败或 `R4_LEGACY_ASSERTIONS_UPDATED=0` |
| R5 | 仓库内 5 份 Markdown 真身 + `api-endpoint-check.sh --extract` 路由清单 | `bash scripts/verify-3709.sh r5`（`grep -F` + `scripts/api-endpoint-check.sh --extract`） | `docs/evidence/3709/R5-docs.txt` | exit 0；首行 provenance；8 个 R5 token 等于期望值：api.md 含账户字段/net_block 执行方向/payable damage 行，ui.md 含分账户展示口径，cases.md 与 settlement-refund-spec-v2.md 含分账户/通知规则与面板 supersede 记录，settlement-accounting-rules.md 不再写旧“面板预览沿用 #3291 D-9 不扣逾期”且含 #3709 面板 supersede，extract 含 `GET /api/orders/:id` 与 `GET /api/user/settlements/:id/calculate`；末行 `RESULT: PASS` | 任一份文档未更新/仍保留旧面板不扣逾期口径 → 对应 token（含 `R5_DOC_PANEL`）为 0；端点未注册 → `R5_ENDPOINTS_OK=0` |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3709`，dirty 只统计产品文件，排除 `docs/evidence/3709` 与 `tmp`）；`dirty=true` 无效，必须 fix commit 后干净树重跑。
- **row count / ID set**：每条产物恰好一条 `RESULT: PASS|FAIL` 尾行；每个合同 token 恰出现一次且取值等于期望值；R1 15 个、R2 12 个、R3 9 个、R4 4 个、R5 8 个 token，ID 集合与合同逐字一致，不得出现计划外 token。
- **derived values**：`R1_PAYABLE_SUBTOTAL=300` 与 `R1_PAYABLE_DAMAGE=100` 由 `payable_account.payable_total_cents` 与 `payable_block.damage_fee.amount` 导出；`R1_FEE_CALC_MATCH=1` 由 `fee_detail` 三个账户对象与 `CalculateSettlement` 响应同名对象 deep-equal 判定；`R2_RECEIPT_NO_MIX=1` 在收据不含混合“实际退款合计”且不含“退回微信：¥7.00/¥9.00”时成立；`R3_SF_SUCCESS_ONCE=1` 由重复调用 `applySideEffects` 后“补缴成功”通知数量仍为 1 判定；`R5_DOC_PANEL=1` 由 `settlement-accounting-rules.md` 不含“面板预览沿用 #3291 D-9 不扣逾期”且含 #3709 面板 supersede 记录、`cases.md` 与 `settlement-refund-spec-v2.md` 含面板 supersede 记录共同判定。
- **negative（全局）**：产物出现无 `-run` 的 `go test` 行、`FULL_SUITE_EXIT=` 或 `PANIC_COUNT=` 非 0 → P20/P5 判红（本单不跑全量；全量由批次 gate 承担）。
- **禁止替代证据**：R1–R4 必须真实 handler/DB 测试或定向测试，不得用纯静态 grep/README/Summary 替代；R2/R3 必须断言真实返回/通知/记录字段，不得只断言函数源码存在。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3709/R1-accounts.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3709/R2-damage-unified.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3709/R3-payment-notify.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3709/R4-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3709/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3709/pre-ready-3709.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3709/evidence.json`：`schema_version=1`、`issue=3709`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空且含 baseline 三个模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md`，另含实际读取的 `enum-validation.md`；`import-removal.md` 记为 `SKIP:NOT_APPLICABLE`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3709.sh r1` | `docs/evidence/3709/R1-accounts.txt` | exit 0；首行 provenance；含 `R1_PTS_USED=10`、`R1_PTS_CAP=1`、`R1_PTS_CONSUMED=1`、`R1_PTS_REFUND=9`、`R1_FACE_CONSUMED=100`、`R1_FACE_REFUND=900`、`R1_CASH_COLLECTED=0`、`R1_NET_SHORTFALL=200`、`R1_CASH_REFUND=0`、`R1_DIR_IS_SHORTFALL=1`、`R1_PAYABLE_SUBTOTAL=300`、`R1_PAYABLE_DAMAGE=100`、`R1_FEE_CALC_MATCH=1`、`R1_COMBO_CASES=7`、`R1_TEST_EXIT=0`；末行 `RESULT: PASS` | 15 项 token 全为期望值 | 乐币/现金混算 → 点数/面值/净额 token 偏离；subtotal 漏损坏 → `R1_PAYABLE_SUBTOTAL` 非 300；net_block 用 total_refund 判方向 → `R1_DIR_IS_SHORTFALL=0`；fee_detail 与 calculate 不一致 → `R1_FEE_CALC_MATCH=0`；组合缺项 → `R1_COMBO_CASES` 非 7 | dev |
| R2 | `bash scripts/verify-3709.sh r2` | `docs/evidence/3709/R2-damage-unified.txt` | exit 0；首行 provenance；含 `R2_PANEL_SHORTFALL=200`、`R2_PANEL_REFUND=0`、`R2_PANEL_PTS_REFUND=9`、`R2_PAYCALC_AMOUNT=200`、`R2_AGREE_PAYMENT=200`、`R2_AGREE_PTS_REFUND=9`、`R2_AGREE_NO_STALE=1`、`R2_RECEIPT_NO_MIX=1`、`R2_RECEIPT_PAYABLE=300`、`R2_RECEIPT_SHORTFALL=200`、`R2_APPEAL_NO_DEPOSIT_DIFF=1`、`R2_TEST_EXIT=0`；末行 `RESULT: PASS` | 12 项 token 全为期望值 | 面板/支付/通知沿用混合公式 → shortfall/refund/amount 非期望值或出现旧“应退 ¥7/应退款 ¥9”；收据混加合计 → `R2_RECEIPT_NO_MIX=0`；收据应付未含损坏 → `R2_RECEIPT_PAYABLE` 非 300；ResolveAppeal 用押金差 → `R2_APPEAL_NO_DEPOSIT_DIFF=0` | dev |
| R3 | `bash scripts/verify-3709.sh r3` | `docs/evidence/3709/R3-payment-notify.txt` | exit 0；首行 provenance；含 `R3_SF_CALC_AMOUNT=200`、`R3_SF_DETAILS_OK=1`、`R3_REFUND_SPLIT_OK=1`、`R3_CANCEL_SPLIT_OK=1`、`R3_SF_SUCCESS_SENT=1`、`R3_SF_SUCCESS_ONCE=1`、`R3_SF_NO_REFUND_PROGRESS=1`、`R3_NOTIFY_NO_JIN=1`、`R3_TEST_EXIT=0`；末行 `RESULT: PASS` | 9 项 token 全为期望值 | 补缴详情混入乐币/金额错 → `R3_SF_DETAILS_OK=0` 或 `R3_SF_CALC_AMOUNT` 非 200；未发/重复发补缴成功通知 → `R3_SF_SUCCESS_SENT=0`/`R3_SF_SUCCESS_ONCE=0`；补缴通知引用退款 → `R3_SF_NO_REFUND_PROGRESS=0`；出现“仅” → `R3_NOTIFY_NO_JIN=0`；取消/退款未分列 → `R3_CANCEL_SPLIT_OK=0`/`R3_REFUND_SPLIT_OK=0` | dev |
| R4 | `bash scripts/verify-3709.sh r4` | `docs/evidence/3709/R4-regression.txt` | exit 0；首行 provenance；含 `R4_BUILD_EXIT=0`、`R4_TARGETED_OK=1`、`R4_LEGACY_ASSERTIONS_UPDATED=1`、`R4_TEST_EXIT=0`；末行 `RESULT: PASS` | 4 项 token 全为期望值 | Go 编译/定向测试失败（含 `TestDamagePanel_DisputeIsolation_3291` 旧断言 50000/20000、`TestRefundPath2_AcceptThenStaffRefund` 因 `scan_time=time.Now()` 时间漂移逾期进入补缴） → `R4_BUILD_EXIT`/`R4_TARGETED_OK`/`R4_TEST_EXIT` 非期望值；旧断言未翻转（含 `settlement_dispute_3291_test.go` 未翻到 40000/10000、`refund_flow_test.go` 未固定 `refundFlowScanTime`/`2026-07-30T12:00:00Z` 或仍含 `"scan_time": time.Now().UTC()`） → `R4_LEGACY_ASSERTIONS_UPDATED=0` 或测试失败 | dev |
| R5 | `bash scripts/verify-3709.sh r5` | `docs/evidence/3709/R5-docs.txt` | exit 0；首行 provenance；含 `R5_API_ACCOUNTS=1`、`R5_API_NETBLOCK=1`、`R5_API_PAYABLE=1`、`R5_UI_ACCOUNTS=1`、`R5_CASES_ACCOUNTS=1`、`R5_SPEC_ACCOUNTS=1`、`R5_DOC_PANEL=1`、`R5_ENDPOINTS_OK=1`；末行 `RESULT: PASS` | 8 项 token 全为期望值 | 任一文档未同步/缺锚点或 `settlement-accounting-rules.md` 仍写“面板预览沿用 #3291 D-9 不扣逾期” → `R5_DOC_PANEL=0` 或对应 token 为 0；端点未注册 → `R5_ENDPOINTS_OK=0` | dev |

### 被翻转的既有断言（强制清单）

| 文件:位置 | 旧期望 | 新期望 | 理由 |
|-----------|--------|--------|------|
| `backend/handlers/fee_summary_1756_test.go:139-143`（`TestGetOrder_FeeDetail_Unsettled`） | `net_block.direction = "refund"`, amount=0；`payable_block.subtotal=400`（无 damage 行） | `net_block.direction = "none"`, amount=0（net_cash=0 执行口径）；`payable_block.damage_fee.amount=0`，subtotal 仍=400 | Issue §2：现金方向唯一由 `net_cash` 决定（0→无需现金退补），禁止 unsettled 回退 refund；§1 应付段增加损坏赔偿行 |
| `backend/handlers/settlement_notify_net_2453_test.go:29-38`（`TestBuildRefundReceipt_NetCash_2453`） | 收据含混合“实际退款合计：¥200.00”（net cash 40 + 赠点面值 160） | 收据分别含“退回微信：¥40.00”与“乐币退还：160 点（面值 ¥160.00）”，**不含**混合“实际退款合计”行 | Issue §1/§3：乐币与现金始终分开，不得混加为单一退款合计；收据口径修正 |
| `backend/handlers/refund_appeal_notify_test.go:227-320,442-600`（`TestBuildRefundReceipt_IncludesAllLines` / `TestResolveAppeal_Final_RefundReceiptAndStaffNotify`） | 手写 `settlementResult` 仅填旧字段；期望“应付合计：¥3530.00”（`TotalRefund+RentPayable+Damage+Overdue`）与“实际退款合计：¥400.00”；ResolveAppeal 断言“实际退款”文案 | 构造含新分账户字段的 `settlementResult`；期望应付合计=券后租金+物流+逾期+损坏（按 fixture 逐分计算，如 3000+0.5+30+100=3130.50）、无混合退款合计行；ResolveAppeal 断言分列现金/乐币与无押金差公式 | Issue §3 收据修正 + 替换/修正固化错误公式的旧断言；ResolveAppeal 统一分账户 |
| `backend/handlers/damage_shortfall_3602_test.go:145-189,306-321`（`runDamage3602Scenario` / `TestDamageReceipt3602_DepositBreakdown`） | `details` 恰 8 个旧键；`bd.PaidTotalCents` 语义含点数面值；`identity: refund - pay = paid_total - due` 混合守恒 | 断言新分账户键集合与值（仍 pay=11000、refund=0、rent=0、shipping=1000、damage=10000、points=0）；`PaidTotalCents` 仅现金实收；用 `net_cash_cents` / `points_refund_cents` 分账户恒等式替代混合恒等式 | Issue §3：`computeDamageBreakdown` 统一用分账户结果，不再混加乐币与现金；详情键需反映分账户 |
| `backend/handlers/shortfall_1746_test.go:270-296,405-422`（`TestShortfallNotification_Structured` / `TestCalculatePayment_Shortfall`） | `shortfallAD.breakdown` 使用 `rent`/`paid_total` 混合口径；`loadShortfallPayment` details `paid_total` 含乐币 | 断言新账户键（`rent_after_coupon_cents`、`payable_total_cents`、`cash_paid_cents`、`points_consumed`、`cash_shortfall_cents`、`net_cash_cents`）；`paid_total` 仅现金（原纯现金 fixture 值保持 20000 但语义锁定） | Issue §3：`shortfallAD`/`loadShortfallPayment` 统一复用分账户结果，禁止再写混合聚合 |
| `backend/handlers/damage_notify_detail_1858_test.go:120-140` | 按旧面板字段混合语义断言 `paid_total`/`refund`/`shortfall` | 按新分账户语义断言同名字段仅现金 + 新增乐币/净额字段（若 fixture 无乐币则数值不变，断言字段来源/分列成立） | Issue §3：GetNotificationDetail 与面板统一分账户结果 |
| `backend/handlers/settlement_dispute_3291_test.go:269-279`（`TestDamagePanel_DisputeIsolation_3291`） | `PANEL_REFUND=50000`（申诉期，不扣逾期）；`PANEL_PENDING_REFUND=20000`（待回应期，不扣逾期） | `PANEL_REFUND=40000`（60000−10000 逾期−10000 租金−0 未争议定损）；`PANEL_PENDING_REFUND=10000`（60000−10000 逾期−10000 租金−30000 定损）；保留 `PANEL_STATE_DIFF=30000`、`disputed_amount` 与 `settlement_hold` 断言 | D11：#3709 统一账户执行口径 `net_cash` 含逾期/物流/未争议损坏，supersede #3291 D-9 / #3602 D2 的“面板不扣逾期”旧口径 |
| `backend/handlers/refund_flow_test.go:88-135`（`TestRefundPath2_AcceptThenStaffRefund`，另有 `TestDamageNotificationRefID` / `TestAssessDamage_StatePreserved` 共用 fixture `scan_time`） | fixture 合同覆盖 2026-07-01..2026-07-30（30 天），但 `scan_time = time.Now().UTC()` 随执行日期漂移 → 2026-12-22 产生约 145 天逾期费；D11/B3 统一账户口径 `net_cash` 含逾期 → `NetCashCents < 0` → AgreeDamage 走现金补缴（`pending_damage_response`），断言 `deposit_refunding` 失败 | 新增 `refundFlowScanTime = time.Date(2026, 7, 30, 12, 0, 0, 0, time.UTC)`（合同覆盖期内 → `CalculateLeaseDays(2026-07-01, 2026-07-30T12:00Z)=30` 不超 30 天，逾期=0），`TestRefundPath2_AcceptThenStaffRefund` / `TestDamageNotificationRefID` / `TestAssessDamage_StatePreserved` 的 `scan_time` 改用该常量；保留 #1607 意图「damaged → 客户接受定损 → `deposit_refunding` → 员工退款 → `completed`」，不修改生产逻辑 | Issue #3709 D11/B3 统一账户口径 `net_cash` 含逾期（设计使然）；Rev 2 R4 回归阻断（escalation #6），固定测试时间消除日期漂移 |

### Decision Lock

| # | 决策 | 依据 / 责任 |
|---|------|-------------|
| D1 | **语义权威 = target_semantics**：以 Issue #3709 正文 + `docs/cases/settlement-refund-spec-v2.md` v2.3 分账户守恒为唯一口径；所有下游统一消费 `computeSettlement`/`ComputeRefundSpec` 结果，不再各写混合公式 | Issue 正文 + spec v2.3；Architect 锁定 |
| D2 | **字段契约锁定**：`fee_detail`（settled 与 live 分支）与 `GET /api/user/settlements/:id/calculate` 响应均含嵌套 `points_account` / `cash_account` / `payable_account`（键名/单位见「公共口径」）；`payable_block` 增加 `damage_fee.amount`（未争议/已裁决）且 `subtotal = 券后实际租金+逾期+物流+损坏`；`net_block` direction/amount 由 `netCashDirection(NetCashCents)` 唯一产出（refund/shortfall/none），amount=abs(net_cash) 分 | Issue §1/§2；Architect 锁定 |
| D3 | **旧字段兼容**：保留 `total_refund` / `cash_refundable` / `payable_shortfall` / `settlement.total_refund` 等旧键但文档标注 deprecated/展示毛额语义；任何方向判断、通知、收据、支付确认页、补缴/定损/申诉逻辑不得读取旧混合 `total_refund` 或旧混合 `paid_total` 计算；`fee_items` 保持 legacy 展示，不再作为方向源 | Issue §1 末条 + §2；兼容既有前端/详情字段（#3584）不破坏，新口径以账户字段为准 |
| D4 | **现金已收语义**：`cash_account.cash_paid_collected_cents` = 账本 `Paid`（无账本回退 ledger 覆盖前的 `order.CashPaid`），支付时实收，不因后续退款回调归零；`cash_paid_net_cents` = spec 输入现金净实收；现金执行方向只由 `net_cash` 决定（>0 退、<0 补、=0 无），毛额仅对账展示 | Issue §1/§2；`OrderLedger.Paid` 权威（`backend/handlers/financial_ledger.go:32-38`） |
| D5 | **定损/申诉统一**：`computeDamageBreakdown` 内部调用 `computeSettlementWithDamageOverride`（override 非空用于 AgreeDamage/ResolveAppeal 的裁决额并视为已裁决，不受 pending 争议隔离）；`damageBreakdown` 的 `PayCents` = 现金补缴、`RefundCents` = 现金退款、乐币退还单列；`buildDamagePanelData`/`GetNotificationDetail`/`loadDamagePayment`/`/pay/prepay`/`AgreeDamage`/`ResolveAppeal` 全部复用；ResolveAppeal 状态比较改为账户 `net_cash` 方向（不再比较 `finalAmount` 与 `Deposit`），但**状态机目标状态不变**（状态机解耦属 Out of Scope） | Issue §3；`appeal.go` / `damage_refund.go` 现状 |
| D6 | **收据/补缴/通知/支付确认页**：收据应付合计取 `payable_total`，乐币消耗用消耗点数（非使用点数），现金退/补互斥分列，取消/退款/补缴详情分列乐币与现金；结算通知按实际存在项分列、不写“仅”字；补缴通知只围绕补缴义务不引用退款进度；`payment_shortfall` 回调首次闭环发送独立“补缴成功”通知（幂等，重复回调不重发），失败显式返回错误 | Issue §3 + §2；`wechatpay_callback.go:467-502` 现状 |
| D7 | **checks 登记**：selector 输出与 `WARN:CHECK_CAP dropped=...` / 未选中模块登记见文首；`enum-validation` 约束 `net_cash_direction` 三值经唯一 helper；`import-removal` 判定 `SKIP:NOT_APPLICABLE` | selector 唯一权威 + #346 |
| D8 | **证据与 gate**：5 条行级证据；R1–R4 走真实 handler/DB 定向 `go test -run`（不跑全量套件，符合 P20/E_SUBTASK_GATE）；R5 静态文档+端点表；runner `scripts/verify-3709.sh` 使用 `verify-lib.sh` provenance/finish，重命令经 `heavy-run.sh --scope host`；`docs/evidence/3709/{plan.md,evidence.json,pre-ready-3709.json,work-summary.md,changed-files.txt}` 持久化并列入 Files | #3046 / #2651 / #3583 同口径 |
| D9 | **UI static exemption（Owner 豁免）**：R5 仅做文档静态 `grep` + 端点注册表核对（非前端源码/控件实现），不涉及前端 UI 交互证据；本单不改前端页面（前端改版另立后续单）；`E_UI_EVIDENCE` 由此豁免 | plan-lint `E_UI_EVIDENCE` 口径 + Issue 明确前端页面改版不在本单范围 |
| D10 | **两轮失败升级**：若 R1–R4 同一验收行连续两轮失败，按 `verification-matrix.md` §8 回 Architect 更新计划或输入，不叠局部补丁 | #115 防长返工 |
| D11 | **面板口径 supersede（Rev 2 裁定）**：#3709 统一账户执行口径优先于 #3291 D-9 / #3602 D2 的“面板预览不扣逾期”旧口径。`buildDamagePanelData` 的 `refund`/`shortfall` 分别取统一账户 `CashRefundableCents`/`CashShortfallCents`（`net_cash_direction` 决定方向；包含券后租金、逾期费、物流费、未争议损坏；争议部分按 #3291 隔离仍挂起），不再使用 `paid_total - damage - rent - shipping` 旧公式；#3291 R6 夹具断言翻转为 `PANEL_REFUND=40000` / `PANEL_PENDING_REFUND=10000`（差额 30000=争议额，`settlement_hold` 与 `disputed_amount` 断言保留），`settlement_dispute_3291_test.go` 纳入 Files/翻转清单/R4 定向正则；`docs/cases/settlement-accounting-rules.md` 删旧“面板预览沿用 #3291 D-9 不扣逾期”并记录 supersede，`docs/cases/cases.md` 与 `docs/cases/settlement-refund-spec-v2.md` 补记；历史证据 `docs/evidence/3291/R6-damage-panel.txt` 不重写（历史快照），由 R5 `R5_DOC_PANEL` 与 R4 回归锁住新口径 | 审计 Round 1 Bug 1 / Plan Gap Escalation（fixreview Round 1）；Architect 锁定 |
| D12 | **时间漂移 fixture 固定（Rev 3 裁定）**：`backend/handlers/refund_flow_test.go` 纳入 Files/翻转清单；新增共享常量 `refundFlowScanTime = time.Date(2026, 7, 30, 12, 0, 0, 0, time.UTC)` 替换该文件 `scan_time: time.Now().UTC()`（`TestRefundPath2_AcceptThenStaffRefund` / `TestDamageNotificationRefID` / `TestAssessDamage_StatePreserved`），保持 #1607「接受定损 → `deposit_refunding` → 员工退款 → `completed`」测试意图与 D11 统一账户口径不变；R4 静态门锁定 `refundFlowScanTime`/`2026-07-30T12:00:00Z` 并禁回潮 `"scan_time": time.Now().UTC()` | Plan Gap Escalation #6（Rev 2 R4 回归阻断）；Architect 锁定 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. 需求 = Issue #3709 正文（分账户字段、现金 `net_cash` 方向、下游统一复用、截图 fixture 与组合、文档同步）。
  2. 计算权威 = `backend/services/settlement_refund_spec.go`（`ComputeRefundSpec`）与 `backend/handlers/user_settlement.go:834-1653`（`computeSettlement`）；规格 = `docs/cases/settlement-refund-spec-v2.md` v2.3。
  3. 当前实现缺陷 = 文首「现状核对」表（行号可复现于 `origin/main` @ `29e3f71f5`）。
  4. 端点真值 = `backend/main.go` 路由注册；本单涉及端点见下表，`bash scripts/api-endpoint-check.sh --check docs/evidence/3709/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。

| METHOD /api/path | 来源（extract） | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go:785` | `fee_detail` 透传分账户对象、`payable_block` 损坏行、`net_block` 执行方向 |
| `GET /api/user/settlements/:id/calculate` | `backend/main.go` userSettlementHandler 路由 | 返回同一 Breakdown（含全部分账户对象） |
| `GET /api/notifications/:id` | `backend/main.go` | 经 `buildDamagePanelData` 透传分账户 `ref.damage`（无独立公式） |
| `POST /api/appeals/:id/agree` | `backend/main.go` | `AgreeDamage` 使用统一账户分流/通知/支付记录 |
| `PUT /api/appeals/:id/resolve` | `backend/main.go:733` | `ResolveAppeal` 状态判断/通知使用统一账户 |
| `POST /api/pay/calculate` | `backend/main.go:816` | 定损/补缴/退款/取消支付确认页 details 分账户 |
| `POST /api/pay/prepay` | `backend/main.go:813` | 定损/补缴服务端定价沿用 `loadDamagePayment`/`loadShortfallPayment` 结果 |

- **差异核对 / 损坏输入拒绝规则**
  1. 开工前 `git fetch origin --prune` 并核对 `origin/main` 是否已有等价分账户字段（`git grep -n 'points_account\|cash_account\|payable_account' origin/main -- backend docs/spec/api/api.md`）；若已有冲突实现 → 停手走 `plan_gap` 回 Architect，不猜测。
  2. 计算入口继续 fail-closed：`ComputeRefundSpec` / `computeSettlement` 的错误必须返回零值+error，不得返回部分字段；`GetOrder`/`CalculateSettlement`/`loadDamagePayment`/`AgreeDamage`/`ResolveAppeal` 的账户计算错误显式 500/409，不静默 `log` 后继续（红线）。
  3. 账户字段必须整数分/整数点；不接受负的 points/金额输入（复用 `validateRefundSpecInput`）；`net_cash_direction` 只允许 `refund|shortfall|none`，非法值不得出现；`net_block` 方向与 `cash_account.net_cash_direction` 必须一致。
  4. 争议场景按 #3291：`damage_fee_cents`/`disputed_amount_cents`/`undisputed` 隔离；`payable_account.damage_fee_cents` 只用未争议/已裁决金额；争议 pending 时 `settlement_hold=true` 且 `GetOrder`/`CalculateSettlement` 保持既有 500/409 行为（不因新字段绕过）。
  5. 所有通知/收据/补缴文本不得出现“仅”字；补缴通知不出现退款进度；旧“应退 ¥7/应退款 ¥9”不得在任何新测试输出/通知/收据中出现（R2 负例断言）。
- **Tool Preflight / 盲区**
  1. selector 输出与 `SKIP`/`WARN` 登记见文首与 D7；未选中模块不打开，按内联最小步骤执行。
  2. `plan-lint` 校验：所有合同命令为 `bash scripts/verify-3709.sh rN`（无 `...`、无 `|`、产物均在 `docs/evidence/3709/`）；矩阵/合同行禁止无 `-run` 的 `go test`；`### Files` 含全部实现/文档/证据路径与 `pre-ready-3709.json`；`evidence.json build schema` 行存在。
  3. `contract-tokens.sh --checklist` 生成 token 清单后再写 runner 与测试输出；`--verify` 对账失败必须使 `RESULT: FAIL`；R1–R4 测试输出 token 用 `fmt.Printf("TOKEN=值\n")` 或 runner 从测试输出归一，禁止手打与合同漂移。
  4. 工具/环境：heavy 经 `heavy-run.sh --scope host`；测试 PG 环境复用 `verify-3583.sh`（`POSTGRES_PORT=15433`、`TUNELOOP_TEST_DB=tuneloop_test_3709`、`unset TUNELOOP_TEST_ALLOW_SKIP`）；不跑全量 `go test ./...` / `npm` / `make` / pre-ready 之外的额外重命令。
  5. 盲区：`fee_detail` settled 分支对历史落库 breakdown 缺新账户字段时的回填仅用于展示（不改变历史 `paid_block`/`net_block` 落库值），需在实现用 `computeSettlement` 账户结果回填并记日志；不涉及 DB migration/schema 变更。

## Out of Scope

- 订单状态机调整、待补缴义务门禁、库存状态解耦、乐币恢复 fail-closed（由依赖的后续后端单处理）；本单 ResolveAppeal/AgreeDamage 仅替换金额来源与通知口径，不改变目标状态机集合。
- 前端页面改版（H5/weapp/PC 页面布局与渲染改动由后续前端单处理）；本单仅同步 `docs/spec/ui/ui.md` 口径，不改 `frontend-*` 源码。
- 不修改 `docs/cases/settlement-refund-spec-v2.md` 的 §3/§4 算法公式本身（只补 §0 对外字段与下游统一约束）。
- 不新增数据库表/列/迁移、不改 `models` 结构、不改 DB 中已落库 settlement breakdown 的历史数据（只对新计算/回填展示生效）。
- 不修改 #3291 争议隔离规则、#3584 refund_records 分账规则、#2424/3578/3582/3583 已冻结的 `ComputeRefundSpec` 纯函数算法与非分账户字段语义（保留兼容）；不改 `settlement.total_refund` 订单详情展示字段（#3584 已定义，文档注明与账户字段区分）。
- 不删除既有 legacy 混合字段（`total_refund`、`cash_refundable`、`payable_shortfall`、`fee_items`），仅在文档标注 deprecated/展示-only 并在新逻辑中停止消费；不破坏既有前端解析。
- 不修改维修服务（repair/repair_service）退款/补缴分账户逻辑（另属维修域，不在本单）；不新增端点路由；不改 IAM/外部支付通道。
- 不跑全量 `go test ./...` / `npm run smoke` / 全量 pre-ready（全量由批次 gate 承担）；analyze 阶段不运行任何重命令。

### Workload

- Size: L
- Basis: 6 个 Go 产品源文件（`user_settlement.go`、`damage_refund.go`、`order.go`、`appeal.go`、`payment_calculate.go`、`wechatpay_callback.go`）+ 1 个新测试文件 + 8 个既有测试文件修订（含断言翻转/时间 fixture 固定，Rev 2 增加 `settlement_dispute_3291_test.go`，Rev 3 增加 `refund_flow_test.go`）+ 1 个新证据 runner + 5 份文档同步（Rev 2 增加 `docs/cases/settlement-accounting-rules.md`）；5 条证据行；无 DB migration/无外部依赖；按 rubric（>5 文件、跨多个 handler 与 API 契约、L 级）计 L；不拆分：Issue 明确本单是统一计算与接口的前置单，拆分会造成同一 `computeSettlement` 分账户字段与下游调用链分叉、无法独立验收
- Confidence: high（现状行号与截图 fixture 数值已按代码与 spec 推演；既有 #3583/#3602/#2453 夹具与测试模式可复用；Rev 2 已按审计 Bug 1 明确面板口径 supersede 与 #3291 R6 断言翻转，并补齐 R4 定向回归与 R5 面板文档锚点；Rev 3 按 escalation #6 固定 `refund_flow_test.go` 时间 fixture 以消除日期漂移回归阻断）

## Files（变更文件清单）

- `backend/handlers/user_settlement.go`
- `backend/handlers/damage_refund.go`
- `backend/handlers/order.go`
- `backend/handlers/appeal.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/wechatpay_callback.go`
- `backend/handlers/settlement_accounts_3709_test.go`
- `backend/handlers/fee_summary_1756_test.go`
- `backend/handlers/settlement_notify_net_2453_test.go`
- `backend/handlers/refund_appeal_notify_test.go`
- `backend/handlers/damage_shortfall_3602_test.go`
- `backend/handlers/shortfall_1746_test.go`
- `backend/handlers/damage_notify_detail_1858_test.go`
- `backend/handlers/settlement_dispute_3291_test.go`
- `backend/handlers/refund_flow_test.go`
- `scripts/verify-3709.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/cases.md`
- `docs/cases/settlement-refund-spec-v2.md`
- `docs/cases/settlement-accounting-rules.md`
- `docs/evidence/3709/plan.md`
- `docs/evidence/3709/R1-accounts.txt`
- `docs/evidence/3709/R2-damage-unified.txt`
- `docs/evidence/3709/R3-payment-notify.txt`
- `docs/evidence/3709/R4-regression.txt`
- `docs/evidence/3709/R5-docs.txt`
- `docs/evidence/3709/evidence.json`
- `docs/evidence/3709/pre-ready-3709.json`
- `docs/evidence/3709/work-summary.md`
- `docs/evidence/3709/changed-files.txt`

*Model: DeepSeek V4.1 Flash 1214*



