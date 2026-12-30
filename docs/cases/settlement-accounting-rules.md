# 结算记账口径裁定（#2268 P1）

> 依据：`docs/ops/settlement-reconciliation-2268.md`（预生产快照只读对账，2026-10-23）与 develop 代码事实。
> 标记：**[已由代码事实确定]** = 与现有代码/数据一致；**[已确认 2026-10-24]** = 用户已书面确认，可直接作为执行口径；**[待用户确认]** = 尚未确认。
>
> **确认记录**：2026-10-24 用户确认 §1–§8 全部口径（净额、乐币不双扣、term_version、补缴含超收退款、Cents + dry-run 分批、返点五项、逾期费、P2a→P5 顺序），执行 Issue 见 §9（#2278–#2283）。

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端展示按 docs/spec/ui/ui.md §2.14a 四段式分账与渠道分组（现金退款 / 乐币退还 / 其他）分列，禁止跨账户混合「退款合计」（旧口径 superseded：见 §10.9）。

## 0. 统一符号

- `Paid` = `Σ order_payment_records(type='payment', status='paid').amount`
- `Refunded` = `Σ order_refund_records(status='refunded').amount`
- `CashPaid` = `orders.cash_paid`
- `RentPayable` = 应收租金（结算重算值）；`CashBasis` = 现金计费基数（元）
- 守恒式（P0 已用其判差异）：**`Paid − Refunded = CashPaid + 未回写项`**；目标状态为 `Paid − Refunded = CashPaid`。

## 1. `cash_paid` 语义

- **裁定**：`cash_paid` = **现金净实收**（含押金与运费；不含乐币/赠点；**扣除已退款**）。
- 依据：创建/回调路径均按「金额−乐币」写入；P0 发现 5 单退款未回写，说明目标语义应为净额。
- 状态：**[已确认 2026-10-24]**（采用净额；P2a 在退款成功路径同步扣减）。

## 2. `record.Amount` 与乐币

- **使用范围（#3578）**：仅 `rent`（初次付款）与 `renewal`（续期/续租）可使用乐币；押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；乐币基数为券后租金 `R_after_coupon`，比例为下单快照 `points_policy_snapshot` 的 `ratio_snapshot`，1 乐币 = 1 元、整点使用。
- **裁定**：prepay 时已扣乐币/优惠；回调**不得**再从 `cash_paid` 扣 gift。乐币只体现在 `gift_points_used` 与 `point_batch_consumptions`（FIFO 留痕）。
- **退还口径**：正常返还只退押金，押金不含乐币，不涉及退乐币（`gift_points_refunded = 0`）；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算 `p_cap`，`p_consumed = min(p_used, p_cap)`，`p_refund = p_used − p_consumed`（整点）；取消订单全额退还实际使用乐币为独立合法路径。
- 依据：`rent` 路径 `cash_paid = record.Amount` 覆盖写，实际未重复扣；但 `renewal/damage/shortfall/loss` 不覆盖，存在重复扣风险（C2）。
- 状态：**[已确认 2026-10-24]**：所有路径统一「预付/扣款时已扣乐币，支付回调不再重复扣减」；rent 路径为现状基线，renewal/damage/shortfall/loss 按 P2b 修复。

## 3. 续租计价版本

- **裁定**：`orders.pricing_breakdown` 视为**创建时快照，只读**；续租写**追加式** `term_version`（天数/档位/金额/支付记录 ID），结算按版本区间求和。
- 依据：当前续租重写 `pricing_breakdown`，导致历史区间不可复算。
- 状态：**[已确认 2026-10-24 / 已实现]**：
  - 续租仅追加 `order_term_versions`（`renewal.go` 不再改写 `pricing_breakdown`）；
  - `computeSettlement` 有版本时按版本合计覆盖天数/合同天数，日均 = Σtotal/Σdays；无版本回退只读快照；
  - 损失/定损日租读取同步版本加权日均；
  - 守卫：`TestOrderTermVersion_MultiRenewalImmutable_2282`（30+30+30，`pricing_breakdown` 逐字节不变）、`TestRenewal1997_*`。

## 3.1 结算幂等（#2282 P4b，2026-10-26 补齐）

- `settlement_calculations.ledger_version` = 账本条目数（paid + refunded）；唯一键 `(order_id, trigger, ledger_version)`。
- 重复 confirm/preview（账本未变）→ `ON CONFLICT DO NOTHING` 并返回既有 calculation，仅 1 次退款/返点；并发由唯一键兜底。
- 守卫：`TestSettlementCalculation_LedgerVersion_2282`（版本递增/既有行返回）、`TestSettlementCalculation_ConcurrentIdempotent_2282`（10 并发仅 1 行）。

## 4. 补缴闭环（`payment_shortfall`）

- **裁定**：到账 → `cash_paid += record.Amount`；关闭 pending 记录；触发结算重算与 `executeRefund`（含超收退款）；幂等键 `(order_id, order_type, out_trade_no)`。
- 依据：`wechatpay_callback.go:357-392` 已有分支但缺累加/退款触发；P0 实证 `YL20260914-003` 差 5 分。
- 状态：**[已确认 2026-10-24]**（P2a 执行；幂等键 + 超收退款）。
- **超收应结口径（#3551）**：超收应结现金只取落库结算快照 `cash_paid - net_cash`（单位分，`net_cash` 可为负；负数反转后应结仍不小于 0）；旧结算无该快照时按 `Breakdown` 字段回退（段模型 `discounted_rent`、`overdue_fee`、`damage_deducted`、`deposit_deducted_shipping`），无 `Breakdown` 时保留列口径回退。**补缴仅补齐应付时不得生成补缴超收退款**（`excess = 0`，无退款流水/无微信退款调用）；真实多收仍按既有幂等流程退回。
- **定损到账路径（#3551 Rev 2）**：定损到账（damage）仅补齐应付时不得生成「租赁结算退款」流水/微信退款调用；`net_cash = 0`、API `cash_refundable` = 0 且落库 `settlements.cash_refundable`（实际现金净退款）= 0、`refund_status = completed`、订单 completed，只有真实多收才退。`computeSettlement` 的租金实收（`total_rent_paid` / `contract_rent`）与 refund spec 的现金实收入参必须剔除已计入 `orders.cash_paid` 的 `damage`/`payment_shortfall` 现金（`supplementCashPaid`），同时该现金在 `paidTotal`/`supplement_paid` 中只计一次，避免补款被当成租金实收而误退。`order_term_versions` 初始版本 `total_amount` 与不可变 `pricing_breakdown.total_amount` 均为**分**单位；历史被 ×100 写入的 `version=1` 行由 `LoadTermVersions` 读侧按 `pricing_breakdown.total_amount` 精确归一，不改写快照、不新增 DML。
- **定稿即建补缴义务（#3710）**：金额定稿入口（`AgreeDamage` / `ResolveAppeal` / `InspectReturn(good)` / `ConfirmSettlement` / `StaffRefundOrder`）在同一链路 `finalizeSettlementTx` 落最终 `settlements` 快照；`net_cash<0` 立即幂等创建唯一 pending `payment_shortfall`（金额 = `-net_cash` 分；不再创建 pending `damage` 记录），订单直接 `completed`（补缴 pending 不阻塞完成，完成后仍可查看/支付补缴）。历史残留 pending 行（后续 paid/closed、结算 `net_cash_cents>=0` 或 cancelled/transferred）由统一 reaper 幂等关闭；补缴到账独立发送「补缴成功」（幂等，不依赖退款是否发起/完成）。
- **退款状态机与 deposit_refunded（#3710）**：`settlements.refund_status` 统一 `pending/refunding/completed/failed`；`net_cash>0` 发起现金退款后 `refunding`、订单 `deposit_refunding`（结算处理中）、`deposit_refunded=false`；`REFUND.SUCCESS` 回调置 `completed`/订单 `completed`/无真实 pending shortfall 时 `deposit_refunded=true` 并发送幂等「结算通知」；发起失败置 `failed` 并保留重试/独立失败通知。`net_cash<=0` 无现金退款，仅乐币恢复成功即 `completed`。`instrument_loss` diff>0 现金退款 pending 不提前置 true（diff=0 直接结清 true）；`order_terminate` 不无条件置 true；`deposit_refund_scheduler` 仅只读观察，不提前改订单/押金/库存/通知。
- **库存解耦与乐币 fail-closed（#3710）**：财务/结算路径（补缴回调、退款回调、ConfirmSettlement、StaffRefundOrder、AgreeDamage、ResolveAppeal、scheduler）不写 `instruments.stock_status`；仅物理生命周期写库存。乐币恢复校验实际恢复额 == 应退点数，不足/失败返回 error 并回滚整个事务（不落 settlement/退款/补缴/取消/状态变更）；取消订单与退款纳入同一事务。
- **统一义务谓词（#3710）**：仅 pending `payment_shortfall`（按 `orders.user_id` 关联）与 `overdue_order`（`expired` 或 `in_lease AND end_date < 今天`）；排除 damage/loss/repair/renewal/unpaid pending；查询失败 fail-closed。账号注销 40922 合并统一义务 + 保留 pending `settlement_refund`；新租/批量下单 409/40922 `{reason:"pending_obligations",count,items}` 零写入；续租仅提示不阻断，续租成功清逾期。
- **定损 pending 幂等收敛（#3586）**：定损到账（damage 回调）后幂等关闭同订单其余 pending damage 记录（已 paid 记录及金额不变）；重复 damage prepay 只保留最新 pending（旧 pending 置 closed），不产生多条悬空 pending；其它订单及其它 order_type 的 pending 记录不受影响。
- **定损净缺口口径（#3602）**：定损补缴/退还的单一权威为 `computeDamageBreakdown`（复用 `computeSettlement` 的折后租金、未争议定损、物流与已付合计含押金；`deposit_deduction` 为信息项；租金券已折入租金不重复计入）。四入口同源：面板预览（`buildDamagePanelData`）、接受定损（`POST /api/appeals/:id/agree`）、支付页计算（`POST /api/pay/calculate`）与预支付（`POST /api/pay/prepay`）。预支付对 `order_type=damage` 采用服务端定价并忽略客户端 `amount`，无待付金额返回 40900 不落 pending。支付页小票 `details` 全部为分（int64 分）且满足等式 `pay_amount = max(0, rent_subtotal + shipping_fee + damage_amount - paid_total)`。**面板口径 supersede（#3709）**：面板预览与结算同源，`refund` / `shortfall` 取统一账户 `net_cash` 执行口径（含逾期费/物流费/未争议损坏），方向由 `net_cash_direction` 决定；本条 supersede #3291 D-9 / #3602 D2 的面板预览不扣逾期旧口径（#3709 Decision Lock D11），不再在面板内使用 `paid_total - damage - rent - shipping` 旧公式，不产生 180/81 等错值。

## 5. `total_spending` 单位

- **裁定**：统一写 **Cents**（`models.FromYuan(CashBasis)`）；存量修复须先 dry-run 报告并经用户书面授权。
- 依据：P0 实证 `user fe6fd4fa… total_spending=67` 而 `rent_sum=6,700` 分（¥67）→ 低 100 倍；前端 `/100` 展示。
- 状态：**[已确认 2026-10-24]**：单位统一 Cents；存量修复按「先 dry-run 评估 → 书面授权 → 分批执行」（P2c 出评估，P5 执行）。

## 6. 返点（介绍人 / 消费返点）

逐项裁定：

| 项 | 裁定 | 状态 |
|---|---|---|
| 基数 | 以**实收现金** `CashBasis` 为基数（与 `total_spending` 同源），而非应收 `RentPayable` | [已确认 2026-10-24] |
| 时点 | 结算成功时发放（非支付到账时） | [已确认 2026-10-24] |
| 幂等 | 同一订单结算重试不得重复发放（唯一键 `order_id + source`） | [已确认 2026-10-24] |
| 等级取值 | **下单时**会员等级（非结算时） | [已确认 2026-10-24] |
| 0 现金订单 | **不发/发 0**（乐币全额支付无现金毛利） | [已确认 2026-10-24 / 已实现] |

实现：`referral_commissions` 唯一键 `(order_id)` 幂等；`orders.referral_level_id` 快照；`result.CashBasis <= 0` 直接跳过。守卫：`TestReferralCommission_Idempotent_2282` / `_LevelSnapshot_2282` / `TestMatrix_ReferralOnZeroCashOrder_2268`。

## 7. 逾期费口径

- **裁定**：以退库检查 `damage_reports.overdue_fee` 为准（一次性），不按日累加。
- 依据：`user_settlement.go:723-727` 读取 `DamageReport.OverdueFee`；P0 场景 5 逾期为 0。
- 状态：**[已由代码事实确定]**。

## 8. 确认清单（2026-10-24 已全部确认）

1. ✅ `cash_paid` 采用**净额**语义（§1）。
2. ✅ 非 rent 路径：回调不重复扣乐币（§2）。
3. ✅ 续租 `term_version` 追加式、快照不可变（§3）。
4. ✅ 补缴闭环含「超收退款」+ 幂等（§4）。
5. ✅ `total_spending` 统一 Cents；存量 dry-run → 书面授权 → 分批（§5）。
6. ✅ 返点五项口径（§6，见上表）。
7. ✅ 按 P2a→P2b→P2c→P3→P4→P5 顺序拆 Issue（§9）。

## 9. 后续执行 Issue（已建，Parent: #2268）

- **#2278** P2a 补缴入账 + 退款回写 + 结算重算/退款 + 幂等
- **#2279** P2b 乐币二次扣减（renewal/damage/shortfall/loss 端到端矩阵）
- **#2280** P2c `total_spending` 单位 + 存量修复评估
- **#2281** P3 单一账本（`order_payment_records` + `order_refund_records` 为唯一事实源，聚合可重算）
- **#2282** P4 快照不可变 / 续租 `term_version` / 结算纯函数 + 幂等
- **#2283** P5 历史数据回填（用户书面授权，先 dry-run）

每个执行 Issue 的验收：组合矩阵行级断言 `Paid − Refunded = CashPaid`（缺陷版 FAIL → 修复版 PASS）+ ≥3 笔真实订单 replay。

## 10. 结算退款分账户模型（2026-11 评审后）

> 详细算法与推演见 `docs/cases/settlement-refund-spec-v2.md`；本条是可执行口径的摘要，与 §1–§8 并列生效。

### 10.1 三条原则

| # | 原则 |
|---|---|
| P1 | **押金 ≠ 折扣**：押金独立账户，归还时退还（可扣逾期/定损/物流），不参与租金折算、不作乐币基数；押金不含乐币 |
| P2 | **应付租金按标价重算**：`R_actual = 标价日租 × 实际天数`（含阶梯），禁止用「实付 ÷ 标价」倒推日租；提前归还以券后租金 `R_after_coupon_actual` 计算上限 |
| P3 | **乐币只抵租金且有上限**：仅 `rent`/`renewal` 可使用乐币，比例为下单快照 `ratio_snapshot`（`points_policy_snapshot`），整点使用；`cap = floor(R_after_coupon_actual × ratio_snapshot)`；超额退点、少用不补、不折现；**正常返还只退押金**（不涉及退乐币，`p_refund = 0`）；取消订单全额退还实际使用乐币为独立合法路径 |
| P4 | **展示/账本分账**：API `cash_refundable` = 现金退款毛额（即 breakdown `cash_refundable_gross`）、`net_cash` = 执行口径；落库 `settlements.cash_refundable` = 实际现金净退款；`gift_points_refunded` = 乐币退还面值；`total_refund` = API `cash_refundable`（现金退款毛额）+ 乐币退还面值；`refund_records` 中 `method=wechat_pay` 仅包含实际微信现金退款，乐币退还单列 `method=gift_points`；前端按 docs/spec/ui/ui.md §2.14a 分账与渠道分组（现金退款 / 乐币退还 / 其他）展示，禁止跨账户混合「退款合计」（旧口径 superseded：见 §10.9）与混加为「退款·微信」 |

### 10.2 分账户公式（金额整数分 / 乐币整数点）

```text
# 单位：现金一律 _cents（int64），乐币一律 _points（int64，1 点 = 100 分）
# 比例：整型 ratio_num / ratio_den（30% → 3/10），禁止浮点
# 租金三层：R_actual_list_cents（券前标价）→ coupon_discount_cents → R_after_coupon_cents

# 乐币（仅 rent/renewal；支付侧基数为券后租金 R_after_coupon，结算退款按实际租期重算为 R_after_coupon_actual，即下文 R_after_coupon_cents；Q16：券在前；整点）
cap_points        = floor(R_after_coupon_cents * ratio_num / (100 * ratio_den))
p_consumed_points = min(p_used_points, cap_points)
p_refund_points   = p_used_points - p_consumed_points  # 正常返还只退押金 => 0；提前归还超额退点；取消订单全额退还为独立路径

# 租金账户（现金，分）
rent_cash_paid_net_cents = 分配账本读取（禁止用 cash_paid_net − deposit_held 反推）
rent_cash_due_cents   = R_after_coupon_cents - PointsToCashCents(p_consumed_points)
rent_refund_cents     = max(0, rent_cash_paid_net_cents - rent_cash_due_cents)
rent_shortfall_cents  = max(0, rent_cash_due_cents - rent_cash_paid_net_cents)

# 押金账户（争议隔离：仅无争议金额参与扣款）
deductions_total_cents      = overdue_penalty + damage + logistics
undisputed_deductions_cents = deductions_total_cents - disputed_amount_cents
deposit_deductions_cents    = min(deposit_held_cents, undisputed_deductions_cents)
deposit_refund_cents        = deposit_held_cents - deposit_deductions_cents
other_fee_shortfall_cents   = max(0, undisputed_deductions_cents - deposit_held_cents)

# 汇总（执行层）
cash_refundable_cents = rent_refund_cents + deposit_refund_cents   # 毛额（API cash_refundable）；落库 settlements.cash_refundable = max(0, net_cash_cents)
cash_payable_cents    = rent_shortfall_cents + other_fee_shortfall_cents
net_cash_cents        = cash_refundable_cents - cash_payable_cents
```

> 单位转换唯一出口：`PointsFromStoredCents` / `StoredCentsFromPoints` / `PointsToCashCents`
> （`orders.gift_points_used` 以 Cents 存储：900 点 = 90000 Cents）。

### 10.3 不变量（实现与测试必须校验）

```text
net_cash_cents + PointsToCashCents(p_refund_points)
  = cash_paid_cents + PointsToCashCents(p_used_points)
    − R_after_coupon_cents − deductions_total_cents
# 券不是支付，已体现在「实收减少」与「券后租金减少」两侧
```

> 实现中作为独立的 invariant 检查（`ErrSettlementInvariantViolation`），不得只写在文档里；
> 多次结算/冲正/争议挂起场景需按 v2.1 §9 的版本机制处理，不可直接套用该等式。

### 10.4 已确认决议（2026-11）

| # | 决议 |
|---|---|
| Q8 | 新单**必须足额收款**：`cash_paid = R_after_coupon_cents − PointsToCashCents(p_used) + deposit_cents`（券在前，Q16）；历史少收单标 `legacy_underpaid` 不追溯 |
| Q11 | 乐币比例取**下单快照**（`points_policy_snapshot` 的 `ratio_snapshot`），不溯既往；缺快照 fallback 最新并标 `legacy_policy`；仅 `rent`/`renewal` 可用乐币，券后租金为基数、整点使用 |
| Q13 | **执行层净额结清**（多退少补一次完成）；核算仍分账户，账本保留两条以上分录 |
| Q16 | 优惠券在前、乐币在后；上限按 `R_after_coupon_actual`（券后实际租金）× `ratio_snapshot`，整点；正常返还只退押金，不涉及退乐币；取消订单全额退实际使用乐币为独立合法路径 |
| 展示/账本 | API `cash_refundable` = 现金退款毛额（`net_cash` = 执行口径）、落库 `settlements.cash_refundable` = 实际现金净退款、`gift_points_refunded` = 乐币退还面值、`total_refund` = 现金退款毛额 + 乐币退还面值；`refund_records` 的 `method=wechat_pay` 仅实际微信现金退款，乐币退还单列 `method=gift_points`；前端按 docs/spec/ui/ui.md §2.14a 分账与渠道分组（现金退款 / 乐币退还 / 其他）展示，禁止跨账户混合「退款合计」（旧口径 superseded：见 §10.9） |

### 10.5 净额结清的三条硬约束

1. **协议授权**：押金可扣项（逾期/定损/物流）须在《租用服务协议》中明示，账单逐项列明依据；
2. **争议不抵扣**：申诉进行中的争议金额挂起（`disputed_amount`），只结清无争议部分；
3. **账本分离**：现金按 `net_cash` 一次收/付，但账本保留「租金退款 / 押金退款 / 额外费用补缴」分账户分录与幂等键。

### 10.6 与既有条款的关系

- §1 `cash_paid` = 现金净实收（含押金）保持不变；
- §3 续租 `term_version` 快照不可变 → 作为 `R_actual` 的计算基础；
- §6 返点基数沿用 `CashBasis`（实收现金）；本模型明确其**不含押金**（押金为代收代付，非收入）；
- 历史已结算订单**不按本模型重算**，保留原 `algorithm_version`。

### 10.7 并发、状态机与执行边界（评审 P1）

- **订单级唯一最终结算**：`UNIQUE(order_id) WHERE status IN ('confirmed','processing','succeeded','partially_succeeded','failed_retryable')`；
  `failed_retryable` 未冲正/解除前不得创建新版本；计算与执行均在订单锁内。
- **幂等键**：每个资金动作预生成 `settlement_id + action_type + source_transaction_id`，不依赖渠道返回值。
- **租金/押金现金实收**：只能从支付分配账本读取（`rent_cash_paid_net` / `deposit_cash_collected_net` / `deposit_held`）；
  押金扣用后禁止用 `cash_paid_net − deposit_held` 反推。
- **状态机**：`calculated → confirmed → processing → succeeded | partially_succeeded | failed_retryable`；
  部分成功（如现金退款成功、乐币恢复失败）**禁止整单重放**，按子动作重试。
- **#3710 订单/退款执行状态机**：金额定稿即落最终 `settlements` 快照；`settlement.refund_status` 取值 `pending → refunding → completed | failed`（失败可重试）；`net_cash>0` 现金退款提交后订单 `deposit_refunding`（结算处理中）等待 `REFUND.SUCCESS` 回调置 `completed`；`net_cash<0` 立即创建 pending `payment_shortfall` 且订单 `completed`（补缴不阻塞完成）；`net_cash=0`/仅乐币恢复成功直接 `completed`；`orders.deposit_refunded` 仅在退款侧 `completed` 且无真实 pending shortfall 时置 true；财务路径不写 `instruments.stock_status`；乐币恢复不足/失败 fail-closed 回滚整个事务；结算/退款通知标题统一「结算通知」，补缴通知/补缴成功/退款成功/失败通知相互独立且幂等。
- **执行边界**：账务永远分账户；仅当支付渠道/资金来源/协议均允许时才做净额收付，否则按原交易分别执行，
  执行完毕后账务合计必须等于 `net_cash_cents`。
- **逾期三变量**：`contract_rent_actual` / `overdue_rent` / `overdue_penalty`；**Q14 已确认：`overdue_rent` 计入乐币基数（属租金），`overdue_penalty` 不计入**。
- **续费**：按 `term_versions` 累计天数与金额；**Q15 已确认：沿用原押金，不重复收取**（档位调整仅收差额）。

### 10.8 待确认（不阻塞文档定稿）

Q1 乐币基数=券后租金（`R_after_coupon`；提前归还按券后实际租金 `R_after_coupon_actual` 重算）、Q2 floor、Q3 整数分、Q4 扣款顺序 逾期→定损→物流、Q5 押金不抵租金、
Q6 续费同合同累计、Q7 历史不重算、Q9 乐币原路冲正、Q10 取消三档、Q12 阶梯按实际天数重算；
**Q16 已确认：券在前、乐币上限按券后实际租金**；**Q17 已确认：支付分配账本列入本期**。


### 10.9 前端展示契约（#3711 / #3745）

> 本节只定义前端展示口径，不改变 §10.2 / §10.3 的公式与不变量，也不改变 §1–§9 的记账口径；完整展示契约见 `docs/spec/ui/ui.md` §1.8 与 §2.14a。

- 四段式固定顺序：实付部分 → 实际应付部分 → 分账结算（乐币明细 → 现金明细） → 结算状态与操作；只读 `fee_detail.paid_block` / `payable_block` / `points_account` / `cash_account` / `payable_account`、`settlement.refund_status` / `refund_method` / `payable_shortfall`、`payment_records` / `refund_records`，前端不做金额合计、差额或方向推算；现金方向只读 `cash_account.net_cash_direction`（`refund|shortfall|none`）。
- 文案颜色按 `docs/spec/ui/ui.md` §1.8：标题「乐币明细」「现金明细」（不得使用「乐币账户」「现金账户」）；损坏赔偿统一；乐币「消耗 / 退还」不带负号并附面值；用户面文案不写「仅」字；定损接受 / 申诉终裁 / 验收后金额为最终金额，不标「预估」。
- 状态与操作：`payable_shortfall > 0` 在任意状态（含 `completed`）展示需补缴，顾客侧「去补缴」、员工侧「待顾客补缴」，员工退款按钮不得因待补缴而禁用，顾客补缴后提示「顾客已补缴 ¥X」；`refund_status` 驱动退款中 / 已退款 / 退款失败；仅退乐币同步完成显示「已完成」；`deposit_refunding` 统一「结算处理中」。
- 收支记录按渠道分组固定顺序「现金退款」→「乐币退还」→「其他」：`wechat_pay` →「现金退款（微信）」、`cash_withdrawal` →「现金退款」、`gift_points` →「乐币退还」、`prepaid` →「预付点」、空/未知 →「退款」；禁止「退款 · 微信」混合行与跨账户「退款合计」「净额」或把乐币面值与现金相加。
- 覆盖页面：移动端 `OrderDetail.jsx` / `Payment.jsx`（H5 + weapp）、`ReturnSettlement.jsx`、`MessageDetail.jsx`、员工端订单详情（`StaffOrderDetail` 共用 `OrderDetail.jsx`）、PC `frontend-pc/src/pages/OrderDetail.jsx`。
- 旧展示口径（「退款合计」驱动退款区、`net_block.direction` 方向展示、乐币「待退租金」、`deposit_refunding` 旧文案「押金退款中」）均 superseded / deprecated，以 `docs/spec/ui/ui.md` §2.14a 为准。
