## Accepted Plan (Rev 1)

Issue: #3602 — [Bug][P1] 定损补缴金额前后不一致（¥111/¥110 → ¥180）且支付页小票字段错位/单位错（¥30 显示 ¥0.30）
Checks-Index: v1

Tags: bug, code:go, code:js, api-contract

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js" --files "backend/handlers/damage_refund.go,backend/handlers/user_settlement.go,backend/handlers/order.go,backend/handlers/appeal.go,backend/handlers/payment_calculate.go,backend/handlers/wechatpay_prepay.go,frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/src/pages/MessageDetail.jsx" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> * `WARN:CHECK_CAP dropped=enum-validation,diag-feasibility,fn-contract-check,db-migration-check,frontend-ui-interaction-check,i18n-scan,render-smoke-check,rich-content-check,ux-walkthrough,reachability`（未选中模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED db-migration-check` 无模型/DDL/迁移；`SKIP:CHECK_NOT_SELECTED i18n-scan` 无新增用户可见硬编码文案键，仅文案数值占位改为后端金额；`SKIP:CHECK_NOT_SELECTED ux-walkthrough` 内联走查 4 个入口（通知确认框/订单详情/接受接口/支付页）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` 内联按 AGENTS 前端规范核对双端 JSX；`SKIP:CHECK_NOT_SELECTED render-smoke-check` 由 R3–R5 的 vitest render 行承担；`SKIP:CHECK_NOT_SELECTED reachability` 内联：生产入口 `POST /api/appeals/:id/agree`、`GET /api/orders/:id`、`GET /api/notifications/:id`、`POST /api/pay/calculate`、`POST /api/pay/prepay` 均在路由注册；`SKIP:CHECK_NOT_SELECTED enum-validation` 无新枚举；`SKIP:CHECK_NOT_SELECTED rich-content-check` 不涉富文本；`SKIP:CHECK_NOT_SELECTED diag-feasibility`/`fn-contract-check` 非诊断/函数契约类改动）。
> * `frontend-diag` 被标签选中但触发文本未命中：本单非 JS 运行时错误/Console/白屏，无前端异常堆栈需用户提供；不改 Console 日志。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector / plan-lint / contract-tokens；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R7）由 `/work` 在 heavy 结点生成。
> * `api-path-check`：本单不新增 API 路径/参数，仅修正既有响应的 fields/units（`POST /api/pay/calculate` 的 `details`、`GET /api/orders/:id` / `GET /api/notifications/:id` 的 `damage` 对象、`POST /api/appeals/:id/agree` 的 `amount`、`POST /api/pay/prepay` 的服务端定价）；端点已在 `backend/main.go` 注册。

## 0. 事实口径（只读核对，HEAD=develop ff7f830be）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 四套金额口径并存 | `backend/handlers/damage_refund.go:computeDamageRefund`（AgreeDamage/loadDamagePayment）、`backend/handlers/order.go:buildDamagePanelData`（GET /api/orders/:id + GET /api/notifications/:id 的 damage 面板）、`backend/handlers/appeal.go:AgreeDamage`、`backend/handlers/payment_calculate.go:loadDamagePayment` | 接受定损、面板预览、支付页各自手写公式；`computeDamageRefund` `sr.DiscountedRent > 0` 在优惠券把实际租金折为 0 时**不覆盖**（回退 bdr×days），且 `paidTotal` 又把租金券 `coupon_discount` 计为已付 → 券被重复减扣；`buildDamagePanelData` 的 `paidTotal` 只累加 `amount` 不计 `coupon_discount`，且 `actualRent` 未按段模型折后 → 预览 ¥111 |
| 支付页小票 key/单位错位 | `backend/handlers/payment_calculate.go:303-344` 返回 `paid_breakdown.{actual_rent,shipping,paid_total,refund}`（元 float）；`frontend-mobile/src/pages/Payment.jsx:646-663` 与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx:885-902` 读取 `pb.{rent_subtotal,deposit,shipping_fee,paid_total}` 并全部按分传入 `formatCents` | 前三 key 不存在恒 ¥0；`paid_total=30`（元）被当作 30 分显示 ¥0.30 |
| 前端确认框自算 `amt − rf` | `frontend-mobile/src/pages/OrderDetail.jsx:336-345`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:314-323`、`frontend-mobile/src/pages/MessageDetail.jsx:90-100` | 不用后端 `shortfall`；退款文案重复 `refund − damage` |
| 消息详情 key 错位与支付跳转错 | `frontend-mobile/src/pages/MessageDetail.jsx:309-328` 读 `shortfallAmt`/`refundAmt`（后端是 `shortfall`/`refund`）；`handlePayment` H5 跳 `/payment-complete` 且 `paymentAmount=damageAmount−deposit`；按钮文案 `damageAmount−deposit` | 结算方向行恒空；H5 从“支付”通知进入绕过支付页且显示旧押金差 |
| prepay 信任客户端金额 | `backend/handlers/wechatpay_prepay.go:270-330` 仅 rent/repair/membership 服务端定价；damage 用 `models.FromYuan(req.Amount)` | 过期/篡改客户端金额会生成与 `/api/pay/calculate` 不一致的 pending 记录（本单 18000 的来源形态之一） |
| `order_term_versions` 单位修复已在 develop | commit `765149538`（#3551 Rev 2）`LoadTermVersions` 读侧归一 `version=1` 旧 ×100 行；`git merge-base --is-ancestor 765149538 HEAD` 成功 | 本单不重复修 term_version；预生产 build `5cc399c36` 未含该 commit 属部署侧（见 Out of Scope / Decision Lock）。本单新增测试用 legacy inflated row 覆盖 #3551 归一后仍得 11000 |
| 面板口径保持“不扣逾期”（#3291 D-9 冻结） | `docs/evidence/3291/plan.md` D-9 与 `backend/handlers/settlement_dispute_3291_test.go:236-285` | 本单统一的是 damage 净缺口（damage + 折后租金 + 物流 − 已付，含押金），**不引入逾期**，不翻转 #3291 的 R6 期望值 |
| 订单 #3602 汇总推演（分） | `orders.cash_paid=0, deposit=0, shipping_fee=1000, coupon_discount=3000`；`rent record amount=0, coupon_discount=3000`；`damage_amount=10000`；实租 1 天 | `computeSettlement`：`totalRentPaid=0`、`paidTotal=0`（押金 0 + supplement 0）、`DiscountedRent=0`（券折后租金为 0）、`shippingFee=1000`、`DamageDeducted=10000` ⇒ 应收 11000；单一 source 期望全部 surface = `11000` 分（¥110.00）。旧值 18000（无 #3551）与 8100（有 #3551 但 `Discount>0` 守卫 + paid 含券）都为负例 |

## 1. 实现设计

### 1.1 单一计算函数：`computeDamageBreakdown`（分）

`backend/handlers/user_settlement.go`（只读扩展，不改既有预算语义）：
- `settlementResult` 新增两字段并在现有返回结构赋值：
  - `PaidTotalCents int64` = `cash(paidTotal)`（已有内部 `paidTotal = totalRentPaid + order.Deposit + supplementPaid`，含押金；`totalRentPaid` 已剔除 supplement 现金；租金侧优惠券已折进折后租金，不进入 paidTotal）；
  - `ShippingFeeCents int64` = `cash(shippingFee)`（`order.ShippingFee + 最新 damage_report.additional_shipping_fee`，与现有净额计算同一 `shippingFee` 变量）。
- 不修改 `NetCash`/`PayableShortfall`/`CashRefundable` 及既有权衡逻辑，避免触碰 #3551/#3291/#2268 的冻结断言。

`backend/handlers/damage_refund.go`：
- 定义纯数据 `damageBreakdown`（全部 `int64` 分）：
  `RentCents`、`ShippingCents`、`DamageCents`、`DepositCents`、`PaidTotalCents`、`DepositDeductionCents`、`PayCents`、`RefundCents`。
- 删除旧手写公式，新增单一入口：
  ```go
  func computeDamageBreakdown(db *gorm.DB, order models.Order, damageOverrideCents *int64) damageBreakdown
  ```
  1. `sr := computeSettlement(order, db)`（单一权威，含段模型折后、优惠券、term_version、争议隔离）；
  2. `rentCents`：`sr.SegmentModel` 时 `round(sr.DiscountedRent*100)`（**允许 0**，删除 `> 0` 守卫）；否则 `round(sr.RentPayable*100)`（旧单回退）；
  3. `damageCents`：`damageOverrideCents != nil` 用覆盖值（AgreeDamage 传入报告金额；ResolveAppeal 不接入），否则 `round(sr.DamageDeducted*100)`（已按 #3291 争议隔离，未争议实际扣款）；
  4. `shippingCents = sr.ShippingFeeCents`；`paidTotalCents = sr.PaidTotalCents`；`depositCents = int64(order.Deposit)`；
  5. `due = rentCents + shippingCents + damageCents`；`net = paidTotalCents - due`；`net < 0 → PayCents = -net`，否则 `RefundCents = net`；
  6. `DepositDeductionCents = clamp(due - (paidTotalCents - depositCents), 0, depositCents)`（押金实际抵扣；仅信息项，已含在 `paidTotalCents` 内，不重复参与现金净额）。
- `computeDamageRefund(db, order, damageYuan)` 保留签名，改为 `computeDamageBreakdown` 的薄包装（`override = FromYuan(damageYuan)`，返回 `RefundCents/100, RentCents/100, PaidTotalCents/100`），供既有测试/未迁移调用点兼容，禁止在包装内再写第二套公式。

推演（分，全部现有测试均保持）：
- #3602：`rent=0, shipping=1000, damage=10000, paidTotal=0, deposit=0` → `due=11000, net=-11000` → `Pay=11000, Refund=0, DepositDeduction=0`。
- #1854（16fdfb81）：`rent=36, shipping=1, damage=100, paidTotal=72` → `Pay=65`。
- #1724：`rent=2000, shipping=0, damage=300/1000, paidTotal=3500, deposit=500` → refund `1200/500`、pay `0`、`DepositDeduction=0`。
- #3291 fxB：`rent=10000, damage=30000, paid=60000, deposit=50000` → `Refund=20000, DepositDeduction=30000`；fxA（申诉挂起 damage=0）：`Refund=50000`。
- #1858：paid 300/damage 100 → `Refund=200, PaidTotal=300`；paid 0 → `Pay=100`。
- `order_test` 面板：`rent=0, shipping=5000, damage=20000, paid=150000, deposit=100000` → `Refund=125000, PaidTotal=150000`。

### 1.2 后端四入口统一消费 `computeDamageBreakdown`

1. **面板预览** `backend/handlers/order.go:buildDamagePanelData`（`GET /api/orders/:id` 与 `GET /api/notifications/:id` 的 `ref.damage` 共用）：
   - `actual_rent_days` 仍由 `deriveActualRent` 提供展示天数；`actual_rent_amount`、`shipping_fee`、`paid_total`、`refund`、`shortfall` 全部取自 `bd := computeDamageBreakdown(db, *order, nil)`（分）。
   - `damage_amount` 保持报告全额（用于展示/争议对象）；`disputed_amount`/`undisputed_damage_amount`/`dispute_status`/`dispute_reference_id`/`settlement_hold` 保留现有 #3291 逻辑；新增断言二者与 `bd.DamageCents` 同口径（未争议）。
2. **接受定损** `backend/handlers/appeal.go:AgreeDamage`（`POST /api/appeals/:id/agree`）：
   - `bd := computeDamageBreakdown(db, order, &damageCents)`（`damageCents = int64(damageAmount)`，沿用 `damageReport.DamageAmount`，不依赖 order 状态）。
   - 方向判定改为 `bd.PayCents > 0`：payment 路径写 `order_payment_records.amount = models.Cents(bd.PayCents)`（不再由 `damage+rent+shipping-paid` 手算）；响应 `data.amount = bd.PayCents / 100`（元 float，兼容现有 API 与测试）；消息文案用 `bd.PayCents/100`、`bd.RentCents/100`。
   - 非 payment 路径（refund / 0）统一走 `deposit_refunding` 退款分支，`refund = bd.RefundCents/100`；通知文案改为 `定损金额 ¥X，应退 ¥Y`（删除 `refund - damage` 二次减扣；`refund=0` 时写 `无额外补缴或退还`）；`damageReport.DepositDeducted = damageAmount` 保持。
   - 既有幂等守卫（40900）、状态历史、instrument 回退、申诉通知等逻辑不动。
3. **支付页计算** `backend/handlers/payment_calculate.go:loadDamagePayment`（`POST /api/pay/calculate`）：
   - `bd := computeDamageBreakdown(db, order, nil)`；
   - `resp.Amount = float64(bd.PayCents)`（分；`pay_amount` 同值）；
   - `resp.Details` 改为**扁平、分、与前端 key 一一对应**（全部 `models.Cents`，移除旧 `paid_breakdown` 元单位结构）：
     `rent_subtotal`、`deposit`、`shipping_fee`、`paid_total`、`damage_amount`、`deposit_deduction`、`pay_amount`、`refund_amount`。
   - 保留 `id=report.id` 与 `id=order_id` 双兼容（`lease_id` 回退）；未知 id 保持空响应 amount=0。
4. **预支付服务端定价** `backend/handlers/wechatpay_prepay.go:PrepayOrder`（`POST /api/pay/prepay`）：
   - 在 rent 服务端定价块之后、优惠码/乐币重算之前，新增 damage 服务端定价：`loadDamagePayment(db, effectiveOrderID, &resp)` → `resp.Amount <= 0` 返回 `40900`「没有待支付的定损金额」；否则 `baseAmount = models.Cents(math.Round(resp.Amount))`，忽略客户端 `req.Amount`（与 rent #3516 / repair #1942 同模式）。优惠码/乐币后续仍按服务端 baseAmount 重算，新 pending 记录金额不得再出现 18000 等错误值。

### 1.3 前端双端小票与确认框统一

1. `frontend-mobile/src/pages/Payment.jsx` 与 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 的 `renderDetailsBlock` damage 分支：
   - 直接读扁平 `details` 字段（全部分）：`rent_subtotal`、`deposit`、`shipping_fee`、`paid_total`、`damage_amount`、`deposit_deduction`、`pay_amount`；全部经 `formatCents` 显示；移除 `details.paid_breakdown` 读取。
   - 行顺序/文案保持：灰底「租金小计 / 押金 / 物流费 / 已付合计」+ 分隔后「损失评估 / 押金抵扣 -¥x / 需补付（红）」。
   - 金额等式（分）：`pay_amount = max(0, rent_subtotal + shipping_fee + damage_amount − paid_total)`（`paid_total` 已含押金与已核销补款券；租金券已折入 `rent_subtotal`，不重复计入；押金抵扣为 `paid_total` 内的信息项）。#3602 页面上行值为 ¥0.00 / ¥0.00 / ¥10.00 / ¥0.00 / ¥100.00 / -¥0.00 / ¥110.00，不再出现 ¥0.30 或 ¥180.00。
2. `frontend-mobile/src/pages/OrderDetail.jsx` 与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 的 `handleDamageAccept`：
   - 确认框改读后端 `damage.shortfall` / `damage.refund` / `damage.actual_rent_amount`（分）：`shortfall>0` → 「定损金额 ¥X，实际租期租金 ¥Y，需补缴 ¥Z」；否则 `refund>0` → 「定损金额 ¥X，应退 ¥Y」；否则「定损金额 ¥X，无额外补缴或退还」；删除 `amt - rf` / `rf - amt` 自算与重复减扣。
3. `frontend-mobile/src/pages/MessageDetail.jsx`：
   - 结算方向行改读 `damageInfo.shortfall` / `damageInfo.refund`（修复 `shortfallAmt`/`refundAmt` 错 key），显示「需补缴 ¥X / 应退 ¥X」；
   - `handleAccept` 确认框与上面同文案（删除 `refund - damageAmount` 二次减扣）；
   - `handlePayment`：H5 改为跳 `/payment?type=damage&id=<orderId>`（与 weapp 及 OrderDetail 一致，不再跳 `/payment-complete`）；支付按钮文案金额优先 `actionData.pay_amount`（分）→ `damagePreview.shortfall`（分）→ 旧回退 `max(0, damageAmount - deposit)`，不再把押金差当作应付额。

### 1.4 测试（红绿实证）

后端新增 `backend/handlers/damage_shortfall_3602_test.go`（只用 `testfixtures.SetupTestDB(t)`，不 `gorm.Open`/DDL/TRUNCATE；重命令由 runner 经 heavy-run 执行）：
- `TestDamageShortfall3602_SingleSource`（R1）：
  - 夹具按 #3602 精确构造：30 天合同、`base_daily_rent=100`（分/天）、`tier_segments=[{tier:1,days:30,rate:100,discount:1,subtotal:3000}]`、`total_amount=3000`、`deposit=0`、`shipping_fee=1000`、`cash_paid=0`、`coupon_discount=3000`、`rent` 支付记录 `amount=0, coupon_discount=3000, status=paid`、实租 1 天、`damage_report.damage_amount=10000, status=pending`、订单 `pending_damage_response`；子用例 `legacy_inflated_version` 额外把 `order_term_versions.version=1.total_amount` 写成 300000（#3551 读侧归一形态）。
  - 断言：`buildDamagePanelData` 的 `shortfall=11000, refund=0, paid_total=0, actual_rent_amount=0, shipping_fee=1000`；`loadDamagePayment` 的 `Amount=11000` 且 `details` 8 个 key 全为分（类型为 `models.Cents`；`rent_subtotal=0, deposit=0, shipping_fee=1000, paid_total=0, damage_amount=10000, deposit_deduction=0, pay_amount=11000, refund_amount=0`）；`POST /api/appeals/:id/agree` 返回 `code=20000, payment_required=true, amount=110.0`，落库 pending `order_payment_records.amount=11000`；三值相等且负例断言 !=18000 且 !=8100；等式 `pay_amount == rent_subtotal + shipping_fee + damage_amount - paid_total` 成立。
  - 输出 token：`D3602_PANEL_SHORTFALL=11000`、`D3602_PAYCALC_AMOUNT=11000`、`D3602_AGREE_PENDING=11000`、`D3602_SINGLE_SOURCE=1`、`D3602_RECEIPT_KEYS=1`、`D3602_RECEIPT_SUM_OK=1`、`D3602_OLD_AMOUNT_ABSENT=1`。
- `TestDamageReceipt3602_DepositBreakdown`（R1 同测或附加子断言）：押金夹具（#3291/pending 形态）断言 `paid_total` 含押金、`deposit_deduction = min(deposit, max(0, due-(paid_total-deposit)))`、等式仍成立；`legacy_inflated_version` 与 `fresh` 结果相同。
- `TestDamagePrepay3602_ServerPriced`（R2）：
  - 用 `wechatpay.SetClientForTesting` 记录 `CreateNativeOrder` 的 `NativeParams.TotalAmount`（H5 请求 `X-Client-Platform: h5`）；同一 #3602 夹具，客户端故意提交 `amount=1.80`（旧 180 分/过期金额），断言 `POST /api/pay/prepay` 返回 20000、微信下单 `TotalAmount=11000`、落库 pending damage 记录 `amount=11000`（≠18000）。
  - 输出 token：`D3602_PREPAY_AMOUNT=11000`、`D3602_PREPAY_STALE_IGNORED=1`。
- 既有测试回归（R2）：`go test ./handlers -run '^(TestAgreeDamage_CustomerNoTenant|TestAgreeDamage_ShortfallPositive|TestAgreeDamage_IdempotentGuard|TestGetNotificationDetail_DamageRef_RefundShape|TestGetNotificationDetail_DamageRef_ShortfallShape|TestLoadDamagePayment_IdCompat|TestDamagePanel_DisputeIsolation_3291|TestGetOrder_DamagePanel|TestGetOrder_DamagePanel_FromDamageReport|TestDamagePayment3551_NoAutoRefund|TestComputeSettlement_NoAppealFullDeduction_3291)$' -count=1`；`cd backend && go build ./...`。
  - 说明：现有断言不下调/flip；`computeDamageRefund` 语义变化（券不重复扣、折后租金允许 0）由新测试红绿锁定，旧测试保持绿。

前端新增 `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`（`vitest` + `@testing-library/react` 的 `render`/`screen`/`waitFor`/`fireEvent`/`cleanup`；`process.stdout.write` 输出 token；mock `/pay/calculate` 返回 #3602 canonical `details` 全分）：
- R3（H5）：渲染 `src/pages/Payment.jsx` at `/payment?type=damage&id=order-3602`，断言页面文本同时含「租金小计 ¥0.00」「物流费 ¥10.00」「已付合计 ¥0.00」「损失评估 ¥100.00」「押金抵扣 -¥0.00」「需补付 ¥110.00」，且不含 `0.30`、`180.00`；输出 `H3602_H5_RENDER=1`、`H3602_H5_ROWS_OK=1`、`H3602_H5_PAY_110=1`、`H3602_H5_NO_030=1`、`H3602_H5_NO_180=1`。
- R4（weapp）：渲染 `src/pages-weapp/payment/Payment.jsx` 同 fixture（Taro stub/默认 browser platform 同 `payment-gift-3521.test.jsx` 模式），断言同组文案；输出 `W3602_W_RENDER=1`、`W3602_W_ROWS_OK=1`、`W3602_W_PAY_110=1`、`W3602_W_NO_030=1`、`W3602_W_NO_180=1`。
- R5（确认框/消息详情）：① H5 `OrderDetail.jsx` 与 ② weapp `OrderDetail.jsx` 渲染 pending damage 订单（`damage.shortfall=11000, refund=0`），spy `dialog.confirm` 返回 false，点「接受」捕获确认框文本，断言包含「需补缴 ¥110.00」且不含「需补缴 ¥100.00」；③ `MessageDetail.jsx` 渲染 damage_accept_reject 通知（`ref.damage.shortfall=11000`），断言出现「需补缴 ¥110.00」（修 key），点接受断言确认框含 ¥110.00；④ 渲染 payment 通知（`action_type=payment, action_data={order_id, pay_amount:11000, damage_amount:10000, deposit:0}`），断言按钮「支付 ¥110.00」，点击后路由落在 `/payment?type=damage&id=order-3602`（不再 `/payment-complete`）。输出 `C3602_RENDER=1`、`C3602_ORDER_H5_CONFIRM_110=1`、`C3602_ORDER_W_CONFIRM_110=1`、`C3602_MSG_DIRECTION_110=1`、`C3602_MSG_CONFIRM_110=1`、`C3602_MSG_PAY_110=1`、`C3602_MSG_NAV_PAYMENT=1`。
- R6：对 5 个改动 JSX + 新测试文件跑 `npx eslint`（Node 22），0 error / `no-undef=0`；输出 `F3602_ESLINT_EXIT=0`、`F3602_NO_UNDEF=0`。

### 1.5 文档同步（非核心文档）

- `docs/cases/cases.md` §1.8 / §1.9：damage 明细与「需补付」改为后端 `computeDamageBreakdown` 单一口径（折后租金 + 物流 + 未争议损失 − 已付合计含押金；券折入租金不重复计入；金额全分；押金抵扣为已付合计内信息项），删除 `需补付 = max(0, 损失评估金额 - 押金)` 旧口径。
- `docs/cases/lease.md` L-04B/L-04C：记录四个入口同源（面板/AgreeDamage/pay calculate/prepay）与 `POST /api/pay/prepay` 服务端定价；优惠券/押金/物流净缺口口径。
- `docs/cases/settlement-accounting-rules.md` §4（或末尾新增小节）：补充 damage 定损净缺口口径（与 `computeSettlement` 折后租金/已付合计同源；面板沿用 #3291 D-9 不扣逾期；预支付服务端定价；不产生 180/81 等错值）。

### 1.6 证据 runner

- 新增 `scripts/verify-3602.sh`（必须 `source scripts/verify-lib.sh`，`verify_lib_finish 3602` 收尾；子命令 r1–r7；首行 provenance、末行 `RESULT: PASS|FAIL`；产物写入 `docs/evidence/3602/`；`EXIT 2` 用于非法参数）。r1/r2 经 heavy-run 执行定向 `go test` + `go build ./...`；r3–r5 经 Node 22 `npx vitest run --config vitest.config.js scripts/page-smoke/damage-receipt-3602.test.jsx -t '<pattern>'`，提取 `NAME=value` 并 `expect`；r6 跑 `npx eslint`；r7 grep 三个文档规则。
- 新增 `docs/evidence/3602/plan.md`（本计划快照）、`evidence.json`（R1–R7 逐行与合同逐字匹配、`dirty=false`、commit=fix commit、含 `checks_applied` 3 个 baseline + 选中模块）、`pre-ready-3602.json`（`pre-ready-check.sh` 持久报告）。产物生成必须在 fix commit 之后、干净工作树，不得只改 `evidence.json` 冒充新证据。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 单一计算函数：面板/接受接口/支付计算同源=¥110，小票全分 key 齐备且等式成立 | `backend/handlers/damage_refund.go`、`backend/handlers/user_settlement.go`、`backend/handlers/order.go`、`backend/handlers/appeal.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/damage_shortfall_3602_test.go` | `GET /api/orders/:id`、`GET /api/notifications/:id`、`POST /api/appeals/:id/agree`、`POST /api/pay/calculate` | #3602 夹具（券 3000、物流 1000、定损 10000、实租 1 天、deposit 0、pending damage），含 legacy ×100 term_version 子用例 | backend（Go + PG 测试库） | 三处金额均为 11000 分/¥110；`details` 8 键全分为 `models.Cents`；等式 `pay_amount == rent_subtotal + shipping_fee + damage_amount - paid_total` 成立；旧值 18000/8100 均不出现 | R1（`docs/evidence/3602/R1-backend-single-source.txt`） |
| R2 prepay 服务端定价（忽略过期客户端 180 分）+ 编译/既有回归 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/damage_shortfall_3602_test.go`、`backend/handlers/user_settlement.go` 等 | `POST /api/pay/prepay` + 既有 `AgreeDamage`/`LoadDamagePayment`/#3291/#1858/#3551 回归 | #3602 夹具；客户端提交 `amount=1.80` | backend（Go + PG 测试库） | 微信 Native 下单 `TotalAmount=11000`、pending damage 记录 `amount=11000`（≠18000）；`go build ./...` exit 0；11 个既有定向回归测试 exit 0 | R2（`docs/evidence/3602/R2-prepay-and-regression.txt`） |
| R3 H5 支付页 damage 小票渲染（全分/正确字段） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx` | H5 `/payment?type=damage&id=order-3602`（render + screen） | mock `/pay/calculate` 返回 canonical `details` 全分（amount=11000） | H5（jsdom + `@testing-library/react` render） | 页面文本含租金小计 ¥0.00、物流费 ¥10.00、已付合计 ¥0.00、损失评估 ¥100.00、押金抵扣 -¥0.00、需补付 ¥110.00；不含 0.30 / 180.00 | R3（`docs/evidence/3602/R3-h5-payment-receipt.txt`） |
| R4 weapp 支付页 damage 小票渲染与 H5 同口径 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx` | weapp payment 页面 `/pages-weapp/payment/index?type=damage&id=order-3602`（render + screen） | 同 R3 fixture | weapp（jsdom + `@testing-library/react` render） | 与 R3 逐项相同：¥0.00/¥10.00/¥0.00/¥100.00/-¥0.00/¥110.00，不含 0.30/180.00 | R4（`docs/evidence/3602/R4-weapp-payment-receipt.txt`） |
| R5 确认框/消息详情统一读 `shortfall`，退款不二次减扣，H5 支付跳支付页 | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx` | H5/weapp 订单详情接受确认框、`GET /api/notifications/:id` 消息详情与支付按钮跳转 | pending damage `shortfall=11000, refund=0`；通知 `ref.damage.shortfall=11000`；payment 通知 `action_data.pay_amount=11000` | H5 + weapp（jsdom render + dialog.confirm spy + MemoryRouter 路由断言） | 两端订单详情确认框含「需补缴 ¥110.00」不含 ¥100.00；消息详情结算方向行含「需补缴 ¥110.00」、接受确认框含 ¥110.00；payment 通知按钮「支付 ¥110.00」点击后落 `/payment?type=damage&id=order-3602` | R5（`docs/evidence/3602/R5-confirm-and-message.txt`） |
| R6 前端 ESLint no-undef=0 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx` | `npx eslint`（Node 22） | 修后树 | 前端（Node 22 eslint） | exit 0 且 `no-undef` 计数 0 | R6（`docs/evidence/3602/R6-eslint.txt`） |
| R7 用例/记账文档同步 | `docs/cases/cases.md`、`docs/cases/lease.md`、`docs/cases/settlement-accounting-rules.md` | `grep` 静态规则核对 | 修后树 | docs（Markdown） | 三条规则齐全：单一 source、全分小票/等式、prepay 服务端定价 | R7（`docs/evidence/3602/R7-docs.txt`） |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R3 | render | H5 Payment.jsx：`@testing-library/react` `render(` + `screen` 文本断言（jsdom） |
| R4 | render | weapp Payment.jsx：`render(` + `screen` 文本断言（jsdom） |
| R5 | render | OrderDetail H5/weapp + MessageDetail：`render(` + `fireEvent` + `dialog.confirm` spy + 路由断言 |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径/类型） |
|---|---|---|---|
| R1 | PG 夹具：30 天合同 `base_daily_rent=100`/`tier_segments` rate100 subtotal3000/`total_amount=3000`；`cash_paid=0`、`deposit=0`、`shipping_fee=1000`、`coupon_discount=3000`；rent paid 记录 amount=0 coupon=3000；delivered→returned 1 天；damage_report amount=10000 status=pending；order pending_damage_response；子用例 legacy term_version v1=300000 | `bash scripts/verify-3602.sh r1`（`computeDamageBreakdown` → `buildDamagePanelData` / `loadDamagePayment` / `AgreeDamage`） | `docs/evidence/3602/R1-backend-single-source.txt` |
| R2 | 同 R1 夹具（#3602，report 可支付形态） + `wechatpay.SetClientForTesting` 记录 NativeParams；客户端 prepay `amount=1.80`、`X-Client-Platform: h5`；另跑 11 个既有回归测试 + `go build ./...` | `bash scripts/verify-3602.sh r2`（`POST /api/pay/prepay` + `cd backend && go build ./...` + `go test ./handlers -run '...'`） | `docs/evidence/3602/R2-prepay-and-regression.txt` |
| R3 | mock `/pay/calculate`：`{type:"damage", amount:11000, details:{rent_subtotal:0, deposit:0, shipping_fee:1000, paid_total:0, damage_amount:10000, deposit_deduction:0, pay_amount:11000, refund_amount:0}}`；wallet null/0 | `bash scripts/verify-3602.sh r3`（H5 `render(<Payment/>)` at `/payment?type=damage&id=order-3602`） | `docs/evidence/3602/R3-h5-payment-receipt.txt` |
| R4 | 同 R3 mock；weapp Payment 组件 | `bash scripts/verify-3602.sh r4`（`render(<WeappPayment/>)`） | `docs/evidence/3602/R4-weapp-payment-receipt.txt` |
| R5 | ① H5/weapp OrderDetail：`/orders/order-3602` 返回 pending damage 订单 `damage={report_id, damage_amount:10000, shortfall:11000, refund:0, actual_rent_amount:0, status:'pending'}`；② MessageDetail damage_accept_reject：notification `action_type=damage_accept_reject, ref_type=damage_report` + `ref.damage.shortfall=11000`；③ MessageDetail payment：`action_type=payment, ref_type=order, action_data={order_id:'order-3602', pay_amount:11000, damage_amount:10000, deposit:0}` | `bash scripts/verify-3602.sh r5`（`render(` + `fireEvent` + `dialog.confirm` spy + MemoryRouter 路由） | `docs/evidence/3602/R5-confirm-and-message.txt` |
| R6 | 修后树（fix commit 后、dirty=false） | `bash scripts/verify-3602.sh r6`（Node 22 `npx eslint <6 files>`） | `docs/evidence/3602/R6-eslint.txt` |
| R7 | 修后树三篇文档 | `bash scripts/verify-3602.sh r7`（grep 规则 token） | `docs/evidence/3602/R7-docs.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；不得出现计划外合同 token；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 `{D3602_PANEL_SHORTFALL, D3602_PAYCALC_AMOUNT, D3602_AGREE_PENDING, D3602_SINGLE_SOURCE, D3602_RECEIPT_KEYS, D3602_RECEIPT_SUM_OK, D3602_OLD_AMOUNT_ABSENT}`；R2 `{D3602_PREPAY_AMOUNT, D3602_PREPAY_STALE_IGNORED, D3602_GO_BUILD_EXIT, D3602_REGRESSION_EXIT}`；R3 `{H3602_H5_RENDER, H3602_H5_ROWS_OK, H3602_H5_PAY_110, H3602_H5_NO_030, H3602_H5_NO_180}`；R4 `{W3602_W_RENDER, W3602_W_ROWS_OK, W3602_W_PAY_110, W3602_W_NO_030, W3602_W_NO_180}`；R5 `{C3602_RENDER, C3602_ORDER_H5_CONFIRM_110, C3602_ORDER_W_CONFIRM_110, C3602_MSG_DIRECTION_110, C3602_MSG_CONFIRM_110, C3602_MSG_PAY_110, C3602_MSG_NAV_PAYMENT}`；R6 `{F3602_ESLINT_EXIT, F3602_NO_UNDEF}`；R7 `{DOC3602_SINGLE_SOURCE_RULE, DOC3602_RECEIPT_RULE, DOC3602_PREPAY_RULE}`。
- language：token 行由 runner `verify_lib_emit` / Go 测试 / vitest `process.stdout.write` 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1 `11000 = 0(rent) + 1000(shipping) + 10000(damage) − 0(paid_total)`；三入口相等；R2 prepay `11000`（客户端 180 被忽略）；R3/R4 页面文本为整数分经 `/100` 格式化的 `¥110.00` 等；R5 确认框 `¥110.00`；R6 exit 0；R7 三规则=1。
- provenance：全部产物在 fix commit 之后、`dirty=false` 工作树生成。
- negative：R1 任一入口金额非 11000 或出现 18000/8100 或 receipt 键/类型/等式不符即 FAIL（修复前必现）；R2 prepay 金额非 11000 或 build/回归非 0 即 FAIL（修复前 prepay 采用 180/18000）；R3/R4 页面出现 `0.30`/`180.00` 或期望行缺失即 FAIL（修复前 H5/weapp 必现 0.00/0.30/180）；R5 确认框出现 `需补缴 ¥100.00`、退款二次减扣或跳 `/payment-complete` 即 FAIL（修复前必现）；R6 eslint/no-undef 非 0 即 FAIL；R7 任一文档规则缺失即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3602.sh r1` | `docs/evidence/3602/R1-backend-single-source.txt` | `D3602_PANEL_SHORTFALL=11000` `D3602_PAYCALC_AMOUNT=11000` `D3602_AGREE_PENDING=11000` `D3602_SINGLE_SOURCE=1` `D3602_RECEIPT_KEYS=1` `D3602_RECEIPT_SUM_OK=1` `D3602_OLD_AMOUNT_ABSENT=1` | 同左 | 任一入口非 11000，或 `receipt` 键/类型（全分）缺失，或等式不成立，或出现 18000/8100 旧值即 FAIL | dev |
| R2 | `bash scripts/verify-3602.sh r2` | `docs/evidence/3602/R2-prepay-and-regression.txt` | `D3602_PREPAY_AMOUNT=11000` `D3602_PREPAY_STALE_IGNORED=1` `D3602_GO_BUILD_EXIT=0` `D3602_REGRESSION_EXIT=0` | 同左 | prepay 金额非 11000 或采用客户端 180 分，或 build/既有回归 exit 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3602.sh r3` | `docs/evidence/3602/R3-h5-payment-receipt.txt` | `H3602_H5_RENDER=1` `H3602_H5_ROWS_OK=1` `H3602_H5_PAY_110=1` `H3602_H5_NO_030=1` `H3602_H5_NO_180=1` | 同左 | 任一 token 为 0，或页面文本出现 `0.30`/`180.00`，或任一票面行缺失即 FAIL | dev |
| R4 | `bash scripts/verify-3602.sh r4` | `docs/evidence/3602/R4-weapp-payment-receipt.txt` | `W3602_W_RENDER=1` `W3602_W_ROWS_OK=1` `W3602_W_PAY_110=1` `W3602_W_NO_030=1` `W3602_W_NO_180=1` | 同左 | 任一 token 为 0，或 weapp 页面文本出现 `0.30`/`180.00`，或任一票面行缺失即 FAIL | dev |
| R5 | `bash scripts/verify-3602.sh r5` | `docs/evidence/3602/R5-confirm-and-message.txt` | `C3602_RENDER=1` `C3602_ORDER_H5_CONFIRM_110=1` `C3602_ORDER_W_CONFIRM_110=1` `C3602_MSG_DIRECTION_110=1` `C3602_MSG_CONFIRM_110=1` `C3602_MSG_PAY_110=1` `C3602_MSG_NAV_PAYMENT=1` | 同左 | 任一 token 为 0，或确认框出现 `需补缴 ¥100.00`，或退款文本二次减扣，或 H5 跳 `/payment-complete` 即 FAIL | dev |
| R6 | `bash scripts/verify-3602.sh r6` | `docs/evidence/3602/R6-eslint.txt` | `F3602_ESLINT_EXIT=0` `F3602_NO_UNDEF=0` | 同左 | eslint exit 非 0 或 `no-undef` 计数非 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3602.sh r7` | `docs/evidence/3602/R7-docs.txt` | `DOC3602_SINGLE_SOURCE_RULE=1` `DOC3602_RECEIPT_RULE=1` `DOC3602_PREPAY_RULE=1` | 同左 | 任一文档规则 token 为 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3602/R1-backend-single-source.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3602/R2-prepay-and-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3602/R3-h5-payment-receipt.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3602/R4-weapp-payment-receipt.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3602/R5-confirm-and-message.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3602/R6-eslint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3602/R7-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 用户面缺陷 = Issue #3602 正文（预生产 1.0.136 build 5cc399c36 实测）；② 金额单一权威 = `backend/handlers/user_settlement.go:computeSettlement`（段级折后、券、term_version、押金抵扣、争议隔离）；③ 定损净缺口统一入口 `computeDamageBreakdown`（本单新增）；④ 用例口径 = `docs/cases/cases.md` §1.8/§1.9、`docs/cases/lease.md` L-04B/L-04C、`docs/cases/settlement-accounting-rules.md` §4 + #3291 D-9（面板不扣逾期）；⑤ 分契约 = `docs/spec/api/api.md` §8.11.1「响应 `amount` 及明细金额均为分」与前端 `formatCents`（÷100）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n -E 'computeDamageRefund|computeDamageBreakdown|paid_breakdown|shortfallAmt|refundAmt' -- backend frontend-mobile/src`；核对 `git merge-base --is-ancestor 765149538 HEAD`（#3551 源修复已在 develop）；若发现他人已落地等价修复/语义冲突，停止并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不覆盖。
- **损坏输入拒绝规则**：`pricing_breakdown` 非法 JSON/缺 tier_segments 或无 term_version 时 `computeSettlement` 走既有 #1743 回退（不 panic）；`loadDamagePayment` 未知/非法 id 返回空响应 amount=0（不伪造金额）；`AgreeDamage` 非 pending 报告保持 40900 幂等守卫；`PrepayOrder` 定损金额 ≤0 返回 40900 不落支付记录；所有测试夹具 `dirty=false`，任一命令非 0 或 runner 自检出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 即判该行失败（禁止跳过/伪造 token）。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3602/plan.md --checklist` 与 `--lint-plan`；`cd backend && go test ./handlers -list 'TestDamage.*3602|TestDamagePanel'` 非空；前端测试走 Node 22（`~/.npmrc` 无关，统一 `ls -d "$HOME"/.nvm/versions/node/v22*/bin`）；`scripts/verify-3602.sh` 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3602`；重命令（`go build`/`go test`/`npx vitest`/`npx eslint`）经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）。
- **静态扫描盲区**：`$`/`￥` 多语言文案、格式函数与平台差异；`formatCents` 行为由测试直接断言渲染文本覆盖；weapp 真机渲染由 `docs/ops/page-smoke.md` 页烟（jsdom + taro-shim）+ 预生产人工验收补足，jsdom 不证明真机；ESLint 仅静态规则不覆盖运行时；`api-endpoint-check.sh` 仅核对路由存在，不验证响应 schema，故 R1 直接断言 JSON/结构体字段。
- **核心文档一致性扫描**：按 `AGENTS.md` `## Core Documents` 核对；`docs/spec/api/api.md` §8.11.1 已声明 `/api/pay/calculate` 明细金额为分，本单修实现以符合既有契约（不修改核心文档，无需 `## Core Update`）；`docs/spec/ui/ui.md` 定损面板未定义与代码冲突的口径；`docs/spec/features.md`/`permissions`/`account-lifecycle` 不涉及；H5/weapp 保持对称，`docs/cases/h5-weapp-differences.md` 无新增差异；仅同步非核心用例/记账文档。
- **检查模块执行**：selector 输出 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`api-path-check`，均已读取；未选中模块逐条 `SKIP:CHECK_NOT_SELECTED`（见头部）；`WARN:CHECK_CAP` 已记录，无 `WARN:CHECK_UNKNOWN_TAG`。
- **light/heavy 说明**：`/analyze` 未执行 go test/build/npm/make/pre-ready 或创建 worktree；R1–R7 由 `/work` 在 heavy 结点生成。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 定损净缺口唯一公式（target_semantics，权威 = `computeDamageBreakdown`）：`due = 折后租金 + 物流 + 未争议定损`，`paid = 已付合计（含押金/补款，券折入租金不重复计）`，`pay = max(0, due − paid)`，`refund = max(0, paid − due)`；本单 #3602 期望 `pay=11000` 分 | Architect | 已锁定：R1 断言三入口均 11000 且等式成立；旧 18000/8100 为负例 | 需改公式/口径 → 回 Architect 更新计划，不得在 /work 改断言 |
| D2 | 面板口径保持 #3291 D-9「不扣逾期」（本单不把逾期并入 preview；`computeDamageBreakdown` 使用 `computeSettlement` 的租金/定损/物流/已付，不含 `OverdueChargesTotal`） | Architect | 已锁定：R2 既含 `TestDamagePanel_DisputeIsolation_3291` / `TestComputeSettlement_NoAppealFullDeduction_3291` 回归且不 flip 期望 | 若要求面板与结算（含逾期）对齐 → 另立 Follow-up，本单不做 |
| D3 | `paid_total` 语义（分）= 结算口径已付合计（含押金 `order.Deposit`、含已核销 supplement 金额+券；租金侧券已折入 `rent_subtotal` 不重复计入）；`deposit`/`deposit_deduction` 为票面信息项（已含在 `paid_total`，不重复参与现金差额）。#3602 中为 0 分：旧 `paid_breakdown.paid_total=30`（元）是租金券重复计付的缺陷值，修复后按 settlement 口径为 0，页面不再出现 ¥0.30 或 ¥30 错位 | Architect | 已锁定：R1 `paid_total=0`、`details` 全分；R3/R4 断言 `已付合计 ¥0.00` 且无 `0.30` | 若 Owner 要求票面另列优惠抵扣行 → 回 Architect 扩行（需新证据行） |
| D4 | 预支付 `POST /api/pay/prepay` 对 `order_type=damage` 采用服务端权威金额（`loadDamagePayment`），忽略客户端 `amount`；定损应付 ≤0 返回 40900 不落 pending | Architect | 已锁定：R2 客户端 1.80 必得 11000 且 pending=11000 | 若发现旧客户端/测试依赖客户端金额 → 回 Architect，不静默降级 |
| D5 | 退款文案/字段语义：后端 `refund`/`shortfall` 均为**最终净额**（不再二次减 damage）；前端确认框/消息详情/通知文案只展示净额 | Architect | 已锁定：R5 断言含 `¥110.00` 且不含旧二次减扣 | 需保留旧文案兼容 → 另立 Issue |
| D6 | #3551 发布属部署侧：`LoadTermVersions` 源修复已在 develop `765149538`；本单测试覆盖 legacy inflated row；预生产部署与新单/旧单复核由发布流程/验收阶段人工执行，不在 /work 里跑部署 | Architect | 已锁定：R1 含 legacy 子用例；部署命令不进合同行 | 未发布时预生产现场仍可能受旧 build 影响 → ops 验收清单记录，不回退代码 |
| D7 | 同族 `ResolveAppeal`（`PUT /api/appeals/:id/resolve` 的 adjust/confirm）仍使用押金差旧口径，本单四入口范围外 | Architect | 已锁定：Out of Scope 列出；若有验收需求另立 Issue | 不扩面修改申诉裁决状态机（避免破坏既有 `TestResolveAppeal_Final_RefundReceiptAndStaffNotify` 期望） |
| D8 | 面板接口兼容：`damage` 对象保留既有 key（`damage_amount/refund/shortfall/actual_rent_amount/paid_total/...`），只改数值来源与 `shipping_fee` 取结算同源；不新增 `## Core Update` | Architect | 已锁定：R2 既有 `TestGetOrder_DamagePanel*` / `TestGetNotificationDetail_DamageRef_*` 保持绿 | 需改接口字段名 → 另立 API 兼容 Issue |

## Out of Scope

- `ResolveAppeal` 申诉裁决（`PUT /api/appeals/:id/resolve` adjust/confirm）的支付金额与状态流转口径：沿用既有押金差逻辑，本单不改（D7）。
- 面板预览纳入逾期费（#3291 D-9 冻结）：本单保持 preview 不扣逾期，仅对齐 damage/rent/shipping/paid 口径（D2）。
- 预生产发布动作与 1.0.136 build `5cc399c36` 上订单 `YL20261218-001` 的现场数据修复/重开（pending `amount=18000` 清理、damage_report 重开、DB 写入）：部署/运维/人工验收阶段处理，需 Owner 明确授权；本单不执行任何 DB 写或部署命令（D6）。
- `POST /api/pay/calculate` 其它 type（rent/repair/requote/refund/deposit-refund/renewal/payment_shortfall）的字段/单位与 receipt 布局：本单只改 `type=damage`（D3）。
- PC 端管理后台页面：本单只改移动端 H5 + weapp 支付页/订单详情/消息详情（四入口同源）。
- 新增 H5↔weapp 差异：两端保持逐项同口径；若未来发现差异另立 Issue 并同步 `docs/cases/h5-weapp-differences.md`。

### Files（变更文件清单）

实现：

- `backend/handlers/user_settlement.go`
- `backend/handlers/damage_refund.go`
- `backend/handlers/order.go`
- `backend/handlers/appeal.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/wechatpay_prepay.go`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/src/pages/MessageDetail.jsx`

测试与证据脚本：

- `backend/handlers/damage_shortfall_3602_test.go`
- `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`
- `scripts/verify-3602.sh`

文档：

- `docs/cases/cases.md`
- `docs/cases/lease.md`
- `docs/cases/settlement-accounting-rules.md`

证据产物：

- `docs/evidence/3602/plan.md`
- `docs/evidence/3602/R1-backend-single-source.txt`
- `docs/evidence/3602/R2-prepay-and-regression.txt`
- `docs/evidence/3602/R3-h5-payment-receipt.txt`
- `docs/evidence/3602/R4-weapp-payment-receipt.txt`
- `docs/evidence/3602/R5-confirm-and-message.txt`
- `docs/evidence/3602/R6-eslint.txt`
- `docs/evidence/3602/R7-docs.txt`
- `docs/evidence/3602/evidence.json`
- `docs/evidence/3602/pre-ready-3602.json`

### Workload

- Size: L
- Basis: 后端 6 文件 + 前端 5 文件 + 2 测试文件 + runner + 3 文档；7 条 Evidence Contract 行；无 migration/外部依赖；跨后端与双端渲染验证
- Confidence: high

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 面板/通知预览 ¥111 vs 接受后 ¥180/¥81 | 优惠券订单 returned 1 天、logistics ¥10、damage ¥100，进定损面板/接受 | 预览 `buildDamagePanelData` 手写公式且 `paid_total` 不计券；接受 `computeDamageRefund` 在 `DiscountedRent=0` 时跳过覆盖并回退 bdr×days，又把券计入 paidTotal | 旧测试夹具无「券把实际租金折为 0」形态；#3551 只锁 term_version 单位 | 面板 + AgreeDamage + loadDamagePayment 三处公式 | `damage_refund.go` 单一 `computeDamageBreakdown` + 三入口复用 | 修复前 #3602 夹具 panel=11100、agree=18000/8100 → R1 红；修复后全 11000 → 绿 | 断言三入口相等 + `computeSettlement` 同源；R1 负例锁 18000/8100 |
| 优惠券被重复减扣（既减租金又计 paid_total） | 订单 coupon=3000、rent record amount=0 coupon=3000、`DiscountedRent=0` | `sr.DiscountedRent > 0` 守卫漏掉 0 元段折后租金；`paidTotal` 把租金券 `coupon_discount` 加到已付 | 既有 #1854 夹具券额小于租金（0.36>0）未覆盖 0 元 | `computeDamageRefund` / `paidTotal` 汇总 / `buildDamagePanelData` | 租金应收统一取 `computeSettlement` 段模型 `DiscountedRent/ RentPayable`（允许 0）；`paidTotal` 取结算口径（租金券不重复计） | R1 修复前 11100/8100 vs 11000 红；修复后 `rent_subtotal=0`、`paid_total=0`、`pay=11000` 绿 | 夹具固定券覆盖全租金形态；R1 记录推导式 `0+1000+10000−0=11000` |
| 支付页小票前三行恒 ¥0（后端 key 与前端 key 不同） | H5/weapp `/payment?type=damage&id=...` | 后端 `paid_breakdown.{actual_rent,shipping,paid_total}`，前端读 `rent_subtotal/deposit/shipping_fee/paid_total` | 无渲染测试断言 damage receipt 各行文本 | H5 `Payment.jsx` 与 weapp `payment/Payment.jsx` 双份实现 | 后端 `details` 改扁平固定 key；双端共享同一字段映射 | R3/R4 修复前 页面无 租金小计 ¥0/物流 ¥10 → 红；修复后 行值齐全 → 绿 | R3/R4 render + screen 断言 7 行文本；R1 `RECEIPT_KEYS` 断 8 键类型 |
| 同一 ¥30 显示为 ¥0.30（元/分单位错位） | `POST /api/pay/calculate` damage `details` 返回元 float，前端按分 `/100` | `loadDamagePayment` 用 `computeDamageRefund` 元浮点返回值直接透传 | 无单测断言 damage details 单位/类型 | `/api/pay/calculate` 其他 damage details 字段 / 前端 formatCents 调用点 | 后端 `loadDamagePayment` 全部 `models.Cents` 整数分；前端直接 `formatCents(details.x)` | R3/R4 修复前出现 `0.30` → 红；修复后无 `0.30`、显示 `¥0.00`（canonical）→ 绿 | R1 断言类型为 `models.Cents`/整数分；R3/R4 负例 grep `0.30`/`180.00` |
| 接受定损后 pending 金额与展示不一致（18000） | 点接受 -> `POST /api/appeals/:id/agree` 返回 `amount` 并落 pending `amount` | AgreeDamage 用另一套 `computeDamageRefund` 公式；prepay 还信任客户端金额 | `TestAgreeDamage_*` 用 16fdfb81 形态，未锁 #3602 券覆盖形态；无 prepay damage 服务端定价测试 | `AgreeDamage` / `prepay` / `loadDamagePayment` | 三处共用 `computeDamageBreakdown` 分；AgreeDamage 写 `bd.PayCents`；prepay 服务端定价 | R1 修复前 pending 18000/8100 → 红；修复后 11000 → 绿；R2 修复前 prepay 用 180 → 红、修复后 11000 → 绿 | R1 断 pending 记录；R2 客户端 1.80 必得 11000；负例 18000 |
| 订单详情/weapp 确认框用 `amt − rf` 自算（少显示 ¥10） | 订单详情 pending damage，点「接受」 | 前端未消费 `damage.shortfall`，仍用 `damage_amount − refund`（refund 已 clamp 为 0） | 无 render 断言确认框文案 | `OrderDetail.jsx` H5 + `pages-weapp/order-detail/OrderDetail.jsx` 两份 | 双端 `handleDamageAccept` 改读后端 `shortfall/refund/actual_rent_amount` | R5 修复前确认框含 `需补缴 ¥100.00` → 红；修复后 `Need ¥110.00` → 绿 | R5 spy dialog.confirm 捕获文本并断言两端 |
| 消息详情结算方向行恒空 + 支付按钮金额用押金差 + H5 跳 payment-complete | 打开定损/支付通知 | `MessageDetail` 读 `shortfallAmt/refundAmt` 错误 key；`handlePayment` 走旧 `damageAmount − deposit` 并跳 completion；退款文案二次减 damage | 无消息详情 render 测试覆盖结算方向/支付跳转 | `MessageDetail.jsx`（H5/weapp 共用） | 改读 `shortfall/refund`；确认/退款只展示净额；H5 支付跳 `/payment?type=damage&id=`；按钮金额用 `pay_amount/shortfall` | R5 修复前方向行缺失/跳 payment-complete → 红；修复后显示 ¥110、落 `/payment` → 绿 | R5 双通知形态 render + 路由断言 |
| 同族 ResolveAppeal 仍用押金差口径 | 申诉裁决 adjust/confirm 产生 payment 通知 | 该 handler 独立按 `finalAmount − deposit` 计算，未接 `computeDamageBreakdown` | 无题单覆盖「申诉裁决后支付页金额」 | `PUT /api/appeals/:id/resolve` 分支 | 本单 Out of Scope（D7）；不在本次修改，避免破坏既有 completed 退款断言 | 不在本单证据行；记录为已知范围边界 | Decision Lock D7 + Out of Scope 显式列出；后续需要另立 Issue |
| #3291 面板「不扣逾期」被误改回归 | 用 `computeSettlement` 全量字段替换面板时把 overdue 并入 | 若误把 `OverdueChargesTotal` 带入 preview，会翻转 #3291 R6 期望 | 既有 3291 R6 夹具只在 R2 回归中跑 | `buildDamagePanelData` / `computeDamageBreakdown` 的字段选择 | 明确只用 rent/shipping/damage/paid，不取 overdue；D2 锁定 | R2 既有 3291 回归 exit 0；若误加 overdue 则 R2 红 | D2 + R2 定向回归含 `TestDamagePanel_DisputeIsolation_3291` |
| 部署侧 #3551 未到预生产导致仍见旧金额 | 预生产 1.0.136 build 5cc399c36 无 `765149538` | 源修复已在 develop；预生产部署滞后属发布链路 | 不在本单代码测试范围（R1 用 legacy 行模拟归一） | 预生产发布/回评 | 本单不改 term_version；发布由验收流程操作 | R1 legacy 子用例证明 develop 上归一后=11000 | Decision Lock D6 + 部署侧验收清单记录，不动 DB/不部署 |

*Model: DeepSeek V4.1 Flash 1214*

