## Accepted Plan (Rev 2)

Issue: #3551 — 【bug】租赁订单最终核算完需补缴。顾客补缴成功后，款立马被自动退回了。订单状态也是已完成了。
Checks-Index: v1

Tags: bug, code:go, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,bug" --files "backend/handlers/user_settlement.go,backend/handlers/order_term_version.go,backend/handlers/order_term_version_2282_test.go,backend/handlers/order_term_version_renewal_2282_test.go,backend/handlers/damage_payment_3551_test.go,docs/cases/settlement-accounting-rules.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> * `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md`（未选中的模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED import-removal` 本单不改 import/死调用点；`SKIP:CHECK_NOT_SELECTED reachability` 内联：`case "damage"` → `executeRefund` → `computeSettlement` 为真实生产回调路径，R5 直接走 `applySideEffects(damage)`；`SKIP:CHECK_NOT_SELECTED silent-error-check` 内联：不改外部退款 API 错误处理；`SKIP:CHECK_NOT_SELECTED test-and-audit-card` 内联：新增 PG 测试覆盖正常/负例/兼容/回归；`SKIP:CHECK_NOT_SELECTED db-migration-check` 内联：无模型/DDL/迁移变更，历史 term_version 行用读侧权威兼容，不新增 DML；`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage` 内联：不改 API/UI/权限/账户生命周期规范，仅同步非核心记账规则文档）。
> * `frontend-diag` 被标签选中但触发文本未命中：本单为后端 Go 金额计算 bug，不涉及前端运行时 JS 报错/Console/白屏；未请求用户 Console 截图，不据前端猜测修改代码。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector / plan-lint；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R6）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，HEAD=origin/develop 875d456cf / 1d2893cb5）

> Rev 2 来源：预生产人工复测 FAIL（issue comment #7/#8，`confirm fail --reopen policy=needMore`，1.0.133 / 1d2893cb5）。Rev 1 已合入 `3938f340a` 但只覆盖 `payment_shortfall` 路径；真实触发是 `order_type=damage` → `executeRefund`。本 Rev 2 在保留 Rev 1 修复的前提下，修复实际触发链路与根因。

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 真实触发路径（复测 FAIL） | `backend/handlers/wechatpay_callback.go:393-439`（`applySideEffects` `case "damage"`）；`backend/handlers/wechatpay_callback.go:419` 调 `executeRefund(tx, completedOrder)` | 定损赔付到账：`addOrderCashPaid(+20)` → `orders.cash_paid=120` → `status=completed` → `executeRefund` 首次建 settlement |
| 根因 1：term_version 初始快照单位 ×100 | `backend/handlers/order_term_version.go:47`（`TotalAmount: models.FromYuan(pb.TotalAmount)`）；`backend/services/rent_calculator.go:323-331`（`FormatPricingBreakdownJSON` 已将 `total_amount` 转成分） | `pb.TotalAmount` 反序列化后已是**分**，再 `FromYuan` 再 ×100（¥1 → 10000 分）；`computeSettlement` 的 `contractListCents = int64(versionTotal)`（`user_settlement.go:1323-1325`）被放大 100 倍 |
| 根因 2：supplement 现金在结算中重复计入租金实收 | `backend/handlers/user_settlement.go:999`（`totalRentPaid = CashPaid + Prepaid + Gift - Deposit`）、`:1143-1152`（`supplementRecs` 再次累加 `paidTotal`）、`:1356`（`CashPaidCents: int64(order.CashPaid)`） | `CashPaid` 已含 damage/payment_shortfall 的 `addOrderCashPaid`；`totalRentPaid` 未剔除 → `contractRent=120c > 原价 100c` → 段模型 `makePaidSegments` 报 `segment paid exceeds original total`（`segment_settlement.go:211`）回退 #1743；且 `contractList` 被根因 1 放大为 10000 分 → `deriveRefundSpecInput` 的 `upfrontFees=0`、`rentCashPaidNet=120` → spec `net = 120 − 100 = 20` → `initiateCashRefund(..., "租赁结算退款")` 自动退 20 分 |
| 复测数据库证据（复现目标） | Issue comment #7（`YL20261217-002`, order `e44d2ff8-d2d2-4d9f-83f2-6bf18381732f`） | rent 100 分 paid；damage 20 分 paid（另 1 条 20 分 pending 同毫秒，客户端重复 prepay）；`orders.cash_paid=100`（退款后）；settlement `breakdown.cash_paid=120, net_cash=20, cash_refundable=20, damage_deducted=20`；`order_refund_records` 20 分 `租赁结算退款` |
| 原 bug 订单同形态 | Issue comment #7 指出 `cc4a2ed2-c64c-47e4-be94-8c0f1b37a3db` 也是 damage paid + 租赁结算退款 | 确认修复点必须在 `damage` 到账后的 `computeSettlement`/`executeRefund` |
| Rev 1 已修部分（保留） | `backend/handlers/user_settlement.go:2088-2250`（`shortfallSettlementDueCents` + `applyShortfallSettlement` 快照应结） | `payment_shortfall` 到账超收应结改为取落库 `Breakdown` 快照 `cash_paid - net_cash`；Rev 2 不删除、不破坏其 R1/R2 断言 |
| 既有测试错误锁定单位 | `backend/handlers/order_term_version_2282_test.go:31`（断言 `models.FromYuan(3000)=300000` 分）；`backend/handlers/order_term_version_renewal_2282_test.go:59`（夹具 `total_amount:3000` 与其 `subtotal:300000` 不一致） | 旧断言/夹具把 `pricing_breakdown.total_amount` 当元，与本仓 `#1728` 分语义冲突；Rev 2 同步翻转/修正并在计划登记 |
| 现有 damage 回归测试盲区 | `backend/handlers/settlement_1855_test.go:121`（新 damage 记录未落库 → ledger 只算 72 分，`l.Net` 覆盖了 `addOrderCashPaid`，掩盖了生产路径） | 真实回调记录先落库 paid → ledger 含 damage 20 分；需要持久化记录 + 断言退款 API 调用=0 的测试 |
| 用例口径 | `docs/cases/lease.md` L-04C；`docs/cases/settlement-accounting-rules.md` §4 | 补缴/定损到账后仅补齐应付时不得生成任何退款流水/退款调用；只有真实多收才退 |

## 1. 实现设计

### 1.1 修正 term_version 初始快照金额单位 + 历史行读侧兼容

`backend/handlers/order_term_version.go`：

1. `insertInitialTermVersion`：`TotalAmount: models.Cents(math.Round(pb.TotalAmount))`（`pb` 来自 `FormatPricingBreakdownJSON`，金额已是分；引入 `math` 包）。新订单 version=1 落库分语义正确（¥1 → 100 分）。
2. `LoadTermVersions`（供 `termVersionTotals` / `computeSettlement` / `damage_refund` / `instrument_loss` 共用）读后兼容既有错误行：查 `orders.pricing_breakdown.total_amount`（不可变权威快照，分）。仅当 `version == 1` 且 `stored == models.FromYuan(pb.TotalAmount)`（即旧 bug 的精确 ×100 签名，`pb.TotalAmount > 0`）时，将内存值归一为 `models.Cents(math.Round(pb.TotalAmount))`；其它情况保持原值（不误改正常/历史夹具）。不新增 DML/DDL 迁移。
3. 既有断言翻转（语义变更强制登记）：
   - `backend/handlers/order_term_version_2282_test.go:31`：`models.FromYuan(3000)`（300000 分）→ `models.Cents(3000)`（3000 分），理由：JSONB `total_amount` 已是分，旧断言固化 ×100 缺陷。
   - `backend/handlers/order_term_version_renewal_2282_test.go:59`：夹具 `"total_amount":3000` → `"total_amount":300000`（与其 `rate:10000`/`subtotal:300000` 及分语义一致），断言不变。

### 1.2 修正 `computeSettlement` 对 damage/payment_shortfall 已付现金的重复计入

`backend/handlers/user_settlement.go`：

1. 合并/前置 supplement 查询：`supplementRecs`（`status IN ('paid','waived') AND order_type IN ('damage','payment_shortfall')`）同时计算：
   - `supplementPaid`（元，含 `amount + coupon_discount`，保持既有 Coupon 冲减口径）；
   - `supplementCashPaid`（`models.Cents`，仅 `Σ amount`，现金部分）。
2. `totalRentPaid` 改为扣除 supplement 现金（clamp ≥0）：
   ```go
   rentConsideration := order.CashPaid + order.PrepaidPointsUsed + order.GiftPointsUsed - order.Deposit - supplementCashPaid
   if rentConsideration < 0 { rentConsideration = 0 }
   totalRentPaid := rentConsideration.ToYuan()
   ```
   `paidTotal = totalRentPaid + Deposit + supplementPaid` 保持不变。效果：#3551 金额组合 `totalRentPaid=100c, paidTotal=120c, due=100c+20c=120c`，段模型 `makePaidSegments` 校验 `120c <= 100c?` 不再超原价拒绝，`SegmentModel=true`，`discountedRent=100c`，`netYuan=0`。
3. `deriveRefundSpecInput` 入参 `CashPaidCents` 改为 `int64(order.CashPaid - supplementCashPaid)`（clamp ≥0）；`SupplementPaidYuan` 仍传 `supplementPaid`；`ContractListCents` 随 1.1 恢复为真实分（100c）。效果：`upfrontFees=0, rentCashPaidNet=100c, feesDue=20c-0-20c=0, net_cash=0`；真实多收（如无 Breakdown 旧路径 R2）保持原样。同步更新 `refundSpecInputParams.CashPaidCents` 注释为「租金+押金现金净实收（已剔除非租金 supplement 现金）」。
4. `applyShortfallSettlement` 与 `shortfallSettlementDueCents`（Rev 1）保持既有实现与幂等分支不变；`wechatpay_callback.go` 不改（`case "damage"` 顺序保持：入账 → completed → executeRefund）。
5. `case "damage"` 下 `executeRefund` 既有的 `order_refund_records`（`租赁结算退款`）与 `initiateCashRefund` 仅在 `result.NetCash > 0` 触发；修复后 `NetCash=0` → `settlement.RefundStatus="completed"`、`CashRefundable=0`、零退款记录/零退款 API 调用。真实多收仍走既有退款/幂等流程。

### 1.3 测试（红绿实证，PG 测试夹具）

新增 `backend/handlers/damage_payment_3551_test.go`（只用 `testfixtures.SetupTestDB(t)`，不 `gorm.Open`/不 DDL/不 TRUNCATE；退款 stub 用 `wechatpay.SetClientForTesting` + `t.Cleanup(ResetGlobalForTesting)` 并计数调用次数与 `RefundParams.RefundAmount`）：

- `TestDamagePayment3551_NoAutoRefund`（R5，两个子用例共用顶层 token 汇总）：
  1. `fresh_version`（新订单）：1 天 ¥1 日租、0 押金、rent 支付记录 100 分 paid（写账本）、`PricingBreakdown` 为 `FormatPricingBreakdownJSON` 产物（`total_amount=100` 分）、调用 `insertInitialTermVersion`、`DamageReport{DepositDeducted: 20分, Status: "agreed"}`、**先持久化** damage 支付记录（`order_type="damage"`, `type="payment"`, `status="paid"`, `amount=20分`）再调 `applySideEffects(db, &rec, now)`（模拟真实回调：记录已 paid 后入账/结算）。
     - 修复前：version=1 TotalAmount=10000 → `net_cash=20`、会调退款 API 并落 1 条 `租赁结算退款` → 红。
     - 修复后：订单 `completed`；`orders.cash_paid=120`；settlement `refund_status="completed"`；breakdown `net_cash=0`、`cash_refundable=0`、`cash_refundable_gross=0`、`payable_shortfall=0`；`order_refund_records` 计数 0；退款 stub 调用 0；无新增 pending `payment_shortfall`（保留既有 pending damage 记录不计入本断言）。
  2. `legacy_inflated_version`（模拟历史已存在错误行）：同 `fresh_version`，但 `db.Create` 后将 version=1 的 `total_amount` 更新为 10000（旧 bug 形态），验证 `LoadTermVersions`/`termVersionTotals` 读侧按 `pricing_breakdown.total_amount=100` 归一 → 同样无退款、`net_cash=0`、`refund_status=completed`。
  - 顶层打印 token：`DAMAGE_FRESH_NET_CASH_CENTS`、`DAMAGE_FRESH_REFUND_RECORDS`、`DAMAGE_FRESH_REFUND_CALLS`、`DAMAGE_FRESH_REFUND_COMPLETED`、`DAMAGE_FRESH_ORDER_COMPLETED`、`DAMAGE_FRESH_CASH_REFUNDABLE_CENTS`、`DAMAGE_LEGACY_NET_CASH_CENTS`、`DAMAGE_LEGACY_REFUND_RECORDS`、`DAMAGE_LEGACY_REFUND_CALLS`（两子用例全通过才为期望值）。
- `TestTermVersion3551_Units`（R6）：
  1. 用 `PricingBreakdown{BaseDailyRent:1, RentDays:1, TotalAmount:1, TierSegments:[{...Subtotal:1}]}` + `FormatPricingBreakdownJSON` 建 order，调用 `insertInitialTermVersion`，断言 version=1 `TotalAmount == models.Cents(100)`（不是 10000）。
  2. 手工建同订单 + version=1 行 `TotalAmount=10000`（旧 bug 形态），调 `termVersionTotals(db, order.ID)`，断言 total=`models.Cents(100)`；且 `orders.pricing_breakdown.total_amount` 仍为 100（不改写快照）。
  - 打印 token：`TV3551_INSERT_TOTAL_CENTS`、`TV3551_LEGACY_READ_TOTAL_CENTS`。
- 既有测试回归（R3）：
  - `TestMatrix_ShortfallExcessRefund_2268`、`TestShortfallExcess_NoRentPayment_2278`（Rev 1 兼容旧 fallback）；
  - `TestApplySideEffects_DamageWaive_NoRollback`（damage waived 无回退 returning/无新 shortfall）；
  - `TestOrderTermVersion_InitialSnapshot_2282`（翻转后）、`TestOrderTermVersion_RenewalAppend_2282`、`TestOrderTermVersion_MultiRenewalImmutable_2282`（夹具修正后）；
  - `TestComputeSettlement_SupplementWaive_CancelsShortfall`（#1855 优惠冲减回归）。
- 文档同步：`docs/cases/settlement-accounting-rules.md` §4 追加 damage 支付路径口径（补款仅补齐应付不得退款；`computeSettlement` 租金实收须剔除 damage/payment_shortfall 现金且只计一次；`order_term_versions` 初始版本金额单位为分并与 `pricing_breakdown.total_amount` 一致）。

### 1.4 证据 runner 与文件

- 更新 `scripts/verify-3551.sh`：保留 r1–r4，新增 r5（`R5-damage-no-refund.txt`，跑 `go test ./handlers -run '^TestDamagePayment3551_NoAutoRefund$' -count=1 -v` 并 `token_of`/`expect` 9 个 token）、r6（`R6-term-version-units.txt`，跑 `-run '^TestTermVersion3551_Units$'` 并校验 2 个 token）；r3 追加运行 `TestApplySideEffects_DamageWaive_NoRollback`（token `EXISTING_DAMAGE_1855_EXIT=0`）与 3 条 term_version 测试（token `EXISTING_TERM_VERSION_TESTS_EXIT=0`），并在 r3 既有测试组加入 `TestComputeSettlement_SupplementWaive_CancelsShortfall`；r4 追加 grep 新文档规则（token `DOC_DAMAGE_PATH_RULE=1`）；所有模式保持 `source scripts/verify-lib.sh` + 末尾 `verify_lib_finish 3551`。
- 计划快照与证据：`docs/evidence/3551/plan.md`（Rev 2 全文快照）、`R1-shortfall-no-refund.txt`、`R2-due-resolver.txt`、`R3-build-regression.txt`、`R4-docs.txt`、`R5-damage-no-refund.txt`、`R6-term-version-units.txt`、`evidence.json`、`pre-ready-3551.json`（持久 gate 报告，由 `/work` 生成）。

## 2. 执行顺序（`/work`）

1. 先核对 `origin/develop` 已含 Rev 1 的 `shortfallSettlementDueCents`/`applyShortfallSettlement`（`git grep -n`），不重复改其语义；先更新 `docs/cases/settlement-accounting-rules.md` §4。
2. 先写新测试（红）：`TestDamagePayment3551_NoAutoRefund` 在修复前必须失败（`fresh_version`/`legacy_inflated_version` 的 net_cash=20 且退款记录/调用非 0）；`TestTermVersion3551_Units` 在修复前必须失败（insert=10000 / legacy read=10000）。同时翻转 `order_term_version_2282_test.go` 断言与修正 renewal 夹具。
3. 实现 `order_term_version.go` 单位修复 + 读侧兼容，实现 `user_settlement.go` supplement 现金剔除与 spec 入参修正（绿）。
4. 运行 R5/R6 定向测试 + `cd backend && go build ./...` + R3 回归测试。
5. 生成 R1–R6 产物、`evidence.json` 与 `pre-ready-3551.json`，确保每条产物首行 provenance、末行 `RESULT: PASS`，且 `contract-tokens.sh --plan docs/evidence/3551/plan.md --verify` 通过。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 补缴到账闭环不再误产生「补缴超收退款」 | `backend/handlers/user_settlement.go`、`backend/handlers/shortfall_settlement_due_3551_test.go` | `applySideEffects(payment_shortfall)` → `applyShortfallSettlement` | 已缴 ¥1、0 押金、定损 ¥0.1、物流 ¥0.1、补缴 ¥0.2 已 paid | backend（Go + PG 测试库） | 订单 completed、cash_paid=120c、settlement refund_status=completed、cash_refundable=0、0 条超收退款记录、0 次退款 API 调用、无剩余 pending 补缴、乐器 available | `docs/evidence/3551/R1-shortfall-no-refund.txt`（R1） |
| M2 应结快照推导与真超收回归 | `backend/handlers/user_settlement.go`、`backend/handlers/shortfall_settlement_due_3551_test.go` | `shortfallSettlementDueCents`（纯函数）+ `applySideEffects(payment_shortfall)` | Breakdown 快照含定损/追加物流/折后租金；旧 Breakdown 无快照；空 Breakdown 回退；真超收 70000c 正例 | backend（Go + PG 测试库） | 快照 due=120c、excess=0；追加物流/定损 legacy due=120c；折后 legacy due=100c；空 breakdown due=300000c；真超收 excess=70000c 且退款 1 次/1 条记录 | `docs/evidence/3551/R2-due-resolver.txt`（R2） |
| M3 编译与既有回归测试 | `backend/handlers/user_settlement.go`、`backend/handlers/order_term_version.go`、`backend/handlers/order_term_version_2282_test.go`、`backend/handlers/order_term_version_renewal_2282_test.go` | `bash scripts/verify-3551.sh r3`（build + 既有补缴/定损/term_version 回归） | fix commit 后干净工作树 | backend（Go + PG 测试库） | `go build ./...` exit 0；既有补缴两条、damage waived 一条、term_version 三条、#1855 一条均 exit 0 | `docs/evidence/3551/R3-build-regression.txt`（R3） |
| M4 结算记账文档同步 | `docs/cases/settlement-accounting-rules.md` | `bash scripts/verify-3551.sh r4` | fix commit 后工作树 | docs（Markdown） | §4 保留 Rev 1 快照规则，并含 damage 到账不自动退款/租金实收剔除 supplement/term_version 分单位规则 | `docs/evidence/3551/R4-docs.txt`（R4） |
| M5 定损赔付到账（真实触发路径）不自动退款 | `backend/handlers/user_settlement.go`、`backend/handlers/damage_payment_3551_test.go` | `applySideEffects(damage)` → `executeRefund` → `computeSettlement` | 1 天 ¥1、0 押金、已缴 ¥1、定损 ¥0.2；`fresh_version` 与 `legacy_inflated_version` 两形态；damage 20 分已落库 paid | backend（Go + PG 测试库） | 订单 completed；`net_cash=0`、`cash_refundable=0`、`refund_status=completed`；0 条 `租赁结算退款` 记录；0 次退款 API 调用；两种形态一致 | `docs/evidence/3551/R5-damage-no-refund.txt`（R5） |
| M6 term_version 初始金额分单位与旧行读侧兼容 | `backend/handlers/order_term_version.go`、`backend/handlers/damage_payment_3551_test.go` | `insertInitialTermVersion` + `termVersionTotals` | 新建订单 ¥1/1 天（`pricing_breakdown.total_amount=100` 分）；旧错误行 stored=10000 分 | backend（Go + PG 测试库） | 新行 TotalAmount=100 分；旧行读侧归一 total=100 分；`pricing_breakdown` 不被改写 | `docs/evidence/3551/R6-term-version-units.txt`（R6） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| M1 | 1 天 ¥1 订单（租 100c、0 押金）；定损 `DepositDeducted=10c`；两变体：订单 `shipping_fee=10c` 与追加物流 `additional_shipping_fee=10c`；补缴 20c paid | `bash scripts/verify-3551.sh r1`（`go test ./handlers -run '^TestShortfallSettlement3551_Flow$' -count=1 -v`） | `docs/evidence/3551/R1-shortfall-no-refund.txt` |
| M2 | 见纯函数 table（snapshot/legacy/additional/discounted/empty）与真超收 350000c + 补缴 20000c + ActualRentAmount 300000c | `bash scripts/verify-3551.sh r2`（`go test ./handlers -run '^TestShortfallSettlement3551_Due$' -count=1 -v`） | `docs/evidence/3551/R2-due-resolver.txt` |
| M3 | 仓库工作树（fix commit 后、dirty=false） | `bash scripts/verify-3551.sh r3` | `docs/evidence/3551/R3-build-regression.txt` |
| M4 | 仓库内 `docs/cases/settlement-accounting-rules.md`（fix commit 后） | `bash scripts/verify-3551.sh r4` | `docs/evidence/3551/R4-docs.txt` |
| M5 | 1 天 ¥1、0 押金、rent paid 100c + damage 20c paid（先落库 paid 再回调）；`DamageReport.DepositDeducted=20c`；`fresh_version`（正确 v1=100c）与 `legacy_inflated_version`（v1=10000c） | `bash scripts/verify-3551.sh r5`（`go test ./handlers -run '^TestDamagePayment3551_NoAutoRefund$' -count=1 -v`） | `docs/evidence/3551/R5-damage-no-refund.txt` |
| M6 | `PricingBreakdown` `FormatPricingBreakdownJSON` 产物（`total_amount=100`）；新建 version=1 行；旧错误 version=1 行 stored=10000 | `bash scripts/verify-3551.sh r6`（`go test ./handlers -run '^TestTermVersion3551_Units$' -count=1 -v`） | `docs/evidence/3551/R6-term-version-units.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner 自检输出中不得出现 `FAIL`、`ERROR`、`MISMATCH`、`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 见合同；R2 见合同；R3 `{GO_BUILD_EXIT, EXISTING_SHORTFALL_TESTS_EXIT, EXISTING_DAMAGE_1855_EXIT, EXISTING_TERM_VERSION_TESTS_EXIT}`；R4 `{DOC_DUE_SNAPSHOT_RULE, DOC_NO_AUTO_REFUND_RULE, DOC_DAMAGE_PATH_RULE}`；R5 `{DAMAGE_FRESH_NET_CASH_CENTS, DAMAGE_FRESH_REFUND_RECORDS, DAMAGE_FRESH_REFUND_CALLS, DAMAGE_FRESH_REFUND_COMPLETED, DAMAGE_FRESH_ORDER_COMPLETED, DAMAGE_FRESH_CASH_REFUNDABLE_CENTS, DAMAGE_LEGACY_NET_CASH_CENTS, DAMAGE_LEGACY_REFUND_RECORDS, DAMAGE_LEGACY_REFUND_CALLS}`；R6 `{TV3551_INSERT_TOTAL_CENTS, TV3551_LEGACY_READ_TOTAL_CENTS}`；不得出现计划外合同 token。
- language：token 行由 `verify_lib_emit` / Go 测试 stdout 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1/R2 同 Rev 1；R3 四个 exit 全 0；R4 三个规则 token 全 1；R5 `NET_CASH=0`、`REFUND_RECORDS=0`、`REFUND_CALLS=0`、`REFUND_COMPLETED=1`、`ORDER_COMPLETED=1`、`CASH_REFUNDABLE_CENTS=0`（fresh/legacy 各自）；R6 `TV3551_INSERT_TOTAL_CENTS=100`、`TV3551_LEGACY_READ_TOTAL_CENTS=100`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 仅统计 tracked 产品/文档文件，排除 `docs/evidence/3551` 与 `tmp` 的再生）。
- negative：R1 任一退款记录/退款调用/剩余 pending 非 0 或完成态 token 非 1 即 FAIL；R2 任一 due/excess 不符或真超收退款调用/记录非 1 即 FAIL；R3 任一 exit 非 0 即 FAIL；R4 任一文档规则 token 为 0 即 FAIL；R5 任一形态退款记录/调用非 0 或 net_cash/refund_status/order_status/cash_refundable 非期望即 FAIL（修复前 fresh/legacy 必现退款）；R6 insert 或 legacy read 非 100 即 FAIL（修复前插入=10000、legacy read=10000）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3551.sh r1` | `docs/evidence/3551/R1-shortfall-no-refund.txt` | `SHORTFALL_REFUND_RECORDS=0` `SHORTFALL_REFUND_CALLS=0` `SETTLEMENT_REFUND_STATUS_COMPLETED=1` `ORDER_STATUS_COMPLETED=1` `CASH_REFUNDABLE_CENTS=0` `PENDING_SHORTFALL_LEFT=0` `INSTRUMENT_AVAILABLE=1` | 同左 | `SHORTFALL_REFUND_RECORDS>0` 或 `SHORTFALL_REFUND_CALLS>0` 或 `PENDING_SHORTFALL_LEFT>0` 或任一完成态 token 为 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3551.sh r2` | `docs/evidence/3551/R2-due-resolver.txt` | `DUE_ISSUE_CENTS=120` `EXCESS_ISSUE_CENTS=0` `DUE_ADDITIONAL_SHIPPING_CENTS=120` `DUE_DISCOUNTED_CENTS=100` `DUE_LEGACY_FALLBACK_CENTS=300000` `EXCESS_TRUE_OVERPAY_CENTS=70000` `TRUE_OVERPAY_REFUND_CALLS=1` `TRUE_OVERPAY_REFUND_RECORDS=1` | 同左 | `DUE_ISSUE_CENTS` 不等 120 或 `EXCESS_ISSUE_CENTS` 不为 0 或 `DUE_LEGACY_FALLBACK_CENTS` 不等 300000 或 `TRUE_OVERPAY_REFUND_CALLS` 不为 1 即 FAIL | dev |
| R3 | `bash scripts/verify-3551.sh r3` | `docs/evidence/3551/R3-build-regression.txt` | `GO_BUILD_EXIT=0` `EXISTING_SHORTFALL_TESTS_EXIT=0` `EXISTING_DAMAGE_1855_EXIT=0` `EXISTING_TERM_VERSION_TESTS_EXIT=0` | 同左 | 任一 exit 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3551.sh r4` | `docs/evidence/3551/R4-docs.txt` | `DOC_DUE_SNAPSHOT_RULE=1` `DOC_NO_AUTO_REFUND_RULE=1` `DOC_DAMAGE_PATH_RULE=1` | 同左 | `DOC_DUE_SNAPSHOT_RULE` 或 `DOC_NO_AUTO_REFUND_RULE` 或 `DOC_DAMAGE_PATH_RULE` 为 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3551.sh r5` | `docs/evidence/3551/R5-damage-no-refund.txt` | `DAMAGE_FRESH_NET_CASH_CENTS=0` `DAMAGE_FRESH_REFUND_RECORDS=0` `DAMAGE_FRESH_REFUND_CALLS=0` `DAMAGE_FRESH_REFUND_COMPLETED=1` `DAMAGE_FRESH_ORDER_COMPLETED=1` `DAMAGE_FRESH_CASH_REFUNDABLE_CENTS=0` `DAMAGE_LEGACY_NET_CASH_CENTS=0` `DAMAGE_LEGACY_REFUND_RECORDS=0` `DAMAGE_LEGACY_REFUND_CALLS=0` | 同左 | 任一 `REFUND_RECORDS` 或 `REFUND_CALLS` 或 `NET_CASH_CENTS` 非 0，或 `REFUND_COMPLETED` 或 `ORDER_COMPLETED` 非 1 即 FAIL（修复前必现 net_cash=20/退款） | dev |
| R6 | `bash scripts/verify-3551.sh r6` | `docs/evidence/3551/R6-term-version-units.txt` | `TV3551_INSERT_TOTAL_CENTS=100` `TV3551_LEGACY_READ_TOTAL_CENTS=100` | 同左 | `TV3551_INSERT_TOTAL_CENTS` 或 `TV3551_LEGACY_READ_TOTAL_CENTS` 非 100 即 FAIL（修复前为 10000） | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3551/R1-shortfall-no-refund.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R2-due-resolver.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R3-build-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R4-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R5-damage-no-refund.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R6-term-version-units.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 补缴/定损成功后款项立即被自动退回（真实复测路径） | `order_type=damage` 回调 `applySideEffects case "damage"` → `addOrderCashPaid(+20)` → `executeRefund` → `computeSettlement` | ① term_version v1 `TotalAmount` 被 `FromYuan(pb.TotalAmount)` 再 ×100（`order_term_version.go:47`）→ `contractListCents` 虚高 100 倍；② `totalRentPaid` 与 `CashPaidCents` 未剔除已入 `CashPaid` 的 damage/shortfall 现金 → 段模型 rejected、`net_cash = 120 - 100 = 20` → 自动退款 | `settlement_1855_test.go` 的 damage 记录未落库，`LoadOrderLedger` 用 72 分覆盖了 `addOrderCashPaid`，掩盖生产路径；没有任何测试断言 damage 到账 `refund API 调用=0` | `computeSettlement` 全部调用方（damage/shortfall/归还/申诉）；`termVersionTotals` 的 4 个消费方（settlement/`damage_refund`/`instrument_loss`/`renewal` offset） | 写侧修 `insertInitialTermVersion` 单位 + 读侧 `LoadTermVersions` 以不可变 `pricing_breakdown.total_amount` 归一旧错误行；`computeSettlement` 只把 supplement 现金从租金实收中剔除一次且剔除在段模型之前 | R5 修复前 fresh/legacy 均 net_cash=20 且落退款记录/调用 → 红；修复后全 0/完成 → 绿；R6 修复前 10000 → 红、修复后 100 → 绿 | R5 持久化 paid 记录 + 退款 stub 调用计数；R6 锁定分单位与旧行兼容；R3 跑既有损坏/续期/补缴回归 |
| 修复后旧订单仍可能自动退款 | 历史订单的 `order_term_versions.version=1.TotalAmount` 已被旧代码写成 ×100 分，之后发生 damage/shortfall 支付 | 单纯改写入只影响新订单；旧行读数仍 100× | 既有订单未覆盖 | `termVersionTotals` → `computeSettlement`/`damage_refund`/`instrument_loss` | `LoadTermVersions` 读侧按 `pricing_breakdown.total_amount` 精确归一旧 bug 签名，不改 DB、不误改正常夹具 | R5 `legacy_inflated_version` 子用例：手工写入 10000 分 → 修复后读 100 分且不退款 | R6 legacy read 断言 100；R3 term_version 既有回归 |
| 段模型被拒绝回退 #1743，费用明细错把 damage 当租金退 | `computeSettlement` 中 `totalRentPaid=120c` → `contractRent=120c` > `contractTiers` 原价 100c | `makePaidSegments` 校验 `p.paid > roundCents(p.original)` 返回 `segment paid exceeds original total`（`segment_settlement.go:211`），`SegmentModel=false` | 既有用例多数没有 term_version 或没有 supplement 记录，未覆盖真实组合 | `computeSettlement` 段模型入口、`makePaidSegments` | 1.2 先剔除 `supplementCashPaid`，contractRent 回到 100c 等于原价 | R5 fresh 路径 `SegmentModel` 为 true（测试可断言）、`net_cash=0`；修复前走 #1743 且退款 | R2/R5 断言净额与退款计数 |
| term_version 虚高同时污染定损预览/丢失日租/日均租金 | 读取 `termVersionTotals` 的 `damage_refund.go:53`、`instrument_loss.go:78`、`user_settlement.go:852` | 同一 v1 `TotalAmount` ×100 缺陷；`computeDamageRefund` fallback、`lossDailyRentCents`、`finalDailyRent` 都按分读取 versionTotal | 既有测试未把 v1 快照与 `pricing_breakdown.total_amount` 对账 | 全部 `termVersionTotals` 消费方 | `LoadTermVersions` 修复后统一返回归一值，4 个消费方同时恢复 | R6 `legacy_read=100`；R3 term_version 三测试/`damage` 回归 | D-2 明确单一读侧兼容点，不各自打补丁 |
| 历史旧单无 term_version 时的既有补缴修复被破坏 | `payment_shortfall` 旧结算/无 Breakdown 路径（Rev 1 R1/R2） | 修改 `computeSettlement` 若删掉 `supplementPaid`/旧 fallback 会回归 | R1/R2 覆盖 old breakdown 与 snapshot | `applyShortfallSettlement`、`deriveRefundSpecInput` | 保留 Rev 1 `shortfallSettlementDueCents` 与 `paidTotal` 结构；只新增 `supplementCashPaid` 剔除并传给 spec | R1/R2 保持期望值；R3 #2268/#2278 exit 0 | 合同保留 R1/R2 行，回归必跑 |
| 修复 term_version 单位后既有测试失败/掩盖回归 | `order_term_version_2282_test.go` 断言 300000 分、renewal 夹具 `total_amount:3000` 与 subtotal 300000 不一致 | 旧测试把 `pricing_breakdown.total_amount` 当元，固化了 ×100 缺陷 | 测试自身成缺陷保护伞 | `order_term_version_2282_test.go`、`order_term_version_renewal_2282_test.go` | 按 `#1728` 分语义翻转断言/修正夹具，并列入语义变更清单 | R3 三条 term_version 测试 exit 0 | 计划显式登记被翻转断言与理由，禁止静默改 |
| 真实多收/真实补缴语义不回归 | 无 Breakdown 旧结算真超收 70000c；#1855 OREZ waived damage 无回滚 | 若直接删 `supplementPaid` 或改旧 fallback 公式会吞真实退款/破坏 waived 冲减 | 原有测试只验旧口径 | `computeSettlement` 的 `paidTotal`/spec、`shortfallSettlementDueCents` 旧回退 | 保留 `supplementPaid` 计入 `paidTotal`；`CashPaidCents` 只减 `supplementCashPaid`（不含 coupon）；Rev 1 快照公式不动 | R2 真超收 70000c 退款 1 次/1 条 + R3 #1855/#2268/#2278 exit 0 | 合同 R2 + R3 双回归行 |
| 重复 damage pending 记录导致悬挂 | 客户端重复 prepay 产生第二条 damage pending | 非本单退款根因（`AgreeDamage` pending 与 prepay 新记录并存） | 未覆盖 | `applySideEffects case "damage"` 不关闭 pending damage | 本单不改该路径；`executeRefund` 仅在 net_cash>0 退款，pending 不参与 `supplementRecs`（status=pending 被排除） | R5 断言 0 退款、不依赖 pending 记录 | Out of Scope 明确另立 Issue 处理重复 damage pending |

### Files（变更文件清单）

实现与测试：

- `backend/handlers/user_settlement.go`（`computeSettlement` supplement 现金剔除 + spec 入参修正；保留 Rev 1 `shortfallSettlementDueCents`/`applyShortfallSettlement`）
- `backend/handlers/order_term_version.go`（初始版本 `TotalAmount` 分单位修复 + `LoadTermVersions` 旧错误行读侧兼容）
- `backend/handlers/damage_payment_3551_test.go`（新增 `TestDamagePayment3551_NoAutoRefund`、`TestTermVersion3551_Units`）
- `backend/handlers/shortfall_settlement_due_3551_test.go`（Rev 1 R1/R2 夹具保留，回归验证）
- `backend/handlers/order_term_version_2282_test.go`（翻转 TotalAmount 断言为分）
- `backend/handlers/order_term_version_renewal_2282_test.go`（修正 `pricing_breakdown.total_amount` 夹具为 300000 分）
- `scripts/verify-3551.sh`（新增 r5/r6，扩展 r3/r4）

文档：

- `docs/cases/settlement-accounting-rules.md`（§4 追加 damage 路径/supplement 现金/term_version 分单位规则）

证据产物：

- `docs/evidence/3551/plan.md`
- `docs/evidence/3551/R1-shortfall-no-refund.txt`
- `docs/evidence/3551/R2-due-resolver.txt`
- `docs/evidence/3551/R3-build-regression.txt`
- `docs/evidence/3551/R4-docs.txt`
- `docs/evidence/3551/R5-damage-no-refund.txt`
- `docs/evidence/3551/R6-term-version-units.txt`
- `docs/evidence/3551/evidence.json`
- `docs/evidence/3551/pre-ready-3551.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 用户可见缺陷 = Issue #3551 正文 + comment #7 预生产复测 DB 证据（damage 20 分 paid 后被 `租赁结算退款` 退回 20 分）；② 应结口径唯一源 = `computeSettlement` 落库 `settlement.Breakdown`（`cash_paid`/`net_cash`/`rent_payable`/`discounted_rent`/`overdue_fee`/`damage_deducted`/`deposit_deducted_shipping`）；③ 定损到账唯一生产入口 = `wechatpay_callback.go:393-439` `case "damage"` → `executeRefund`；④ 初始期限版本唯一源 = `orders.pricing_breakdown.total_amount`（不可变、分语义，`FormatPricingBreakdownJSON`）；⑤ 只读核对点 = `order_term_version.go:47`、`user_settlement.go:999/1143-1152/1323-1337/1356`、`segment_settlement.go:211`、`wechatpay_callback.go:393-439`。
- **差异核对（开工即做）**：`git fetch origin --prune` 后 `git grep -n -E 'shortfallSettlementDueCents|applyShortfallSettlement|supplementCashPaid|TotalAmount:  models' -- backend/handlers`；若他人已落地等价修复，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。核对 `order_term_version_2282_test.go` / `order_term_version_renewal_2282_test.go` 仍为旧断言/旧夹具。
- **损坏输入拒绝规则**：`pricing_breakdown` 非法 JSON / 无 `total_amount` / `total_amount<=0` 时 `LoadTermVersions` 不得 panic、不得把缺值当 0 参与归一（保持原 stored 值）；`applyShortfallSettlement` 的非法 Breakdown 仍按 Rev 1 层级回退并 `log.Printf` 告警；测试夹具必须 `dirty=false` 生成证据；R1–R6 任一命令非 0 或 runner 自检出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 即判该行失败（禁止跳过/伪造 token）。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3551/plan.md --checklist` 与 `--lint-plan`；`cd backend && go test ./handlers -list 'TestDamagePayment3551|TestTermVersion3551|TestShortfallSettlement3551'` 必须非空；`scripts/verify-3551.sh` 必须 `source scripts/verify-lib.sh` 并用 `verify_lib_finish 3551` 收尾；重命令（`go build ./...`、`go test`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`。
- **静态扫描盲区**：`term_version` 单位为快照 JSON 字段；`supplementCashPaid` 依赖持久化 payment records（真实回调在调用前已把记录置 paid）。测试用合成 PG fixture（`testfixtures.SetupTestDB`）覆盖，不依赖生产库/真实订单 id。若实现中需要读取其他 handler/模型字段，先核对 `backend/models/models.go` 的 `Settlement`/`Order`/`OrderPaymentRecord`/`OrderTermVersion` 定义与 strict schema FK（`testfixtures.SeedOrderParents`）。
- **核心文档一致性扫描**：按 `AGENTS.md` `## Core Documents` 核对 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md` 及 H5/weapp 差异文档——本单不改变 API 路径/字段、不改变页面/权限/账户生命周期、不引入 H5/weapp 差异，无冲突、无需 `## Core Update`；仅同步非核心记账规则文档 `docs/cases/settlement-accounting-rules.md`，并保持 `docs/cases/lease.md` L-04C 既有 completed 闭环语义不变。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`；未选中模块已逐条 `SKIP:CHECK_NOT_SELECTED` 内联（见头部）；`WARN:CHECK_CAP` 已记录，无 `WARN:CHECK_UNKNOWN_TAG`。
- **light/heavy 说明**：`/analyze` 未执行 go test/build；R1–R6 在 `/work` 由 heavy 结点运行 `go test`/`go build`（经 `heavy-run.sh --scope host`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 根因修复落 `computeSettlement`（supplement 现金只计一次）+ `order_term_version.go`（分单位），而不是只改 `applyShortfallSettlement` | Architect（本单） | 复测证据精确匹配：`contractList` 因 v1 ×100 虚高且 `totalRentPaid` 含 damage 20c → 段模型 rejected → `net_cash=20`；生产入口是 `case "damage"` → `executeRefund` | 若审计要求只改 damage 分支做 hack → 拒绝，费用口径统一在 `computeSettlement` 修正 |
| D-2 历史错误 term_version 行采用读侧兼容（`LoadTermVersions` 以不可变 `pricing_breakdown.total_amount` 精确归一签名），不新增 DML/DDL 迁移 | Architect（本单） | 读取不改变语义、不触碰生产数据；`pricing_breakdown` 自创建后只读（§3 已确认）；新增 DML 会触发 release-data-migration 独立治理/生产数据操作红线 | 若 Owner/审计要求库内物理修复 → 另立 Data Migration Issue，走 release-data-migration 合同与 Owner 授权 |
| D-3 历史已发生退款不自动回滚/补收 | Architect（本单） | 本单是代码修复；生产/测试库修改受红线约束；受影响历史订单需 Owner/ops 按金额对账另处理 | 若 Owner 要求批量补收/冲正 → 另立 Issue 并授权 dry-run |
| D-4 重复 pending damage 支付记录不并入本单修复 | Architect（本单） | 复测 DB 显示同毫秒有第二条 20 分 pending damage（客户端重复 prepay/AgreeDamage 旧 pending），不参与退款金额计算；本单只修自动退款 | 另立 Follow-up Issue 处理 damage pending 幂等/关闭（Out of Scope 明示） |
| D-5 测试证据用 PG 合成 fixture + Go 定向测试，不依赖生产订单 `cc4a2ed2-...` / `e44d2ff8-...` 实数据 | Architect（本单） | `/analyze` 为 light 只读、无生产库访问；Issue 金额组合已转为确定性 fixture（租金 100c、定损 20c、补缴 20c），R5 通过生产 `applySideEffects(damage)` 入口验证 | 若验收需要真实订单 replay → 由 ops 在预生产按复测步骤单独执行（预生产人工复测），不作为本单阻塞 |
| D-6 既有 #2268/#2278/#1855 语义保持；翻转 `order_term_version_2282_test.go` 单位断言与修正 renewal 夹具 | Architect（本单） | `#1728` 已定 JSONB 金额分语义；旧断言 300000 分与夹具 total_amount=3000 是 ×100 缺陷的镜像；其余既有补缴/超收/waive 期望不变 | 若审计发现其他既有断言矛盾 → 先以 `plan_gap` 回 Architect，不得静默改 |
| D-7 文档范围仅补 `docs/cases/settlement-accounting-rules.md` §4，不触碰核心 API/UI/权限/weapp 文档 | Architect（本单） | 无字段/路由/页面/规范变更；仅登记 damage 路径/租金实收剔除 supplement/term_version 分单位 | 若发现核心文档与该口径矛盾 → 回 Architect 补 `Core Update`，未锁定前不得实施 |
| D-8 不改 `wechatpay_callback.go` 的 `case "damage"` 顺序与 `executeRefund` 的幂等/退款状态分支 | Architect（本单） | 订单 completed 是 `#1746 L-04C` 预期终态；退款由 `NetCash>0` 驱动，`NetCash=0` 自然闭环 | 若审计要求抽纯函数改造回调顺序 → 另立 Follow-up，不在本单扩围 |

## Out of Scope

- 前端页面/文案/渲染改动（无前端行为变更；订单详情继续读既有 settlement 字段）。
- 数据库 schema/模型/DDL/迁移变更（不新增 `order_term_versions` 物理修复 DML；靠读侧兼容）。
- `order_type=payment_shortfall` 之外的补缴渠道（如 `loss`）结算口径改造。
- `computeDamageRefund` / `buildDamagePanelData` 等展示预览公式重写（仅沿用其经 `termVersionTotals` 修复后的数值）。
- 重复 damage pending 支付记录的幂等/关闭（见 D-4，另立 Issue）。
- 历史已退款金额的自动补收/冲正或生产库修复（需 Owner 授权与单独 ops 流程）。
- 真实微信退款回调/预生产部署验收（本地 PG 测试覆盖；复测由 Owner 在预生产人工执行）。
- 不修改 `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 等核心文档（无契约变化）；不新增依赖。

### Workload

- Size: L
- Basis: 2 个后端实现文件（`user_settlement.go`、`order_term_version.go`）+ 1 个新增测试文件 + 2 个既有测试翻转/夹具修正 + 1 个证据 runner + 1 份记账规则文档；6 条 Evidence Contract 行；无 migration/DDL、无外部依赖、无前端改动；按 rubric「>5 文件或 >4 evidence rows」为 L。
- Confidence: high

## Dependencies

Dependencies: none


*Model: deepseek/deepseek-flash*

