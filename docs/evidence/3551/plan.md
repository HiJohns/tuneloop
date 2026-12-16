## Accepted Plan (Rev 1)

Issue: #3551 — 【bug】租赁订单最终核算完需补缴。顾客补缴成功后，款立马被自动退回了。订单状态也是已完成了。
Checks-Index: v1

Tags: bug, code:go, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,bug" --files "backend/handlers/user_settlement.go,backend/handlers/wechatpay_callback.go,backend/handlers/user_settlement_shortfall_due_test.go" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> * `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,db-migration-check.md`（未选中的模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED import-removal` 本单不改 import/死调用点；`SKIP:CHECK_NOT_SELECTED reachability` 内联：`applyShortfallSettlement` 唯一生产调用为 `wechatpay_callback.go:471`，R1 走 `applySideEffects` 生产入口；`SKIP:CHECK_NOT_SELECTED silent-error-check` 内联：不改外部退款 API 错误处理，`initiateCashRefund` 错误继续返回；`SKIP:CHECK_NOT_SELECTED test-and-audit-card` 内联：新增 PG 测试覆盖正常/负例/幂等；`SKIP:CHECK_NOT_SELECTED db-migration-check` 内联：无模型/DDL/迁移变更）。
> * `frontend-diag` 被标签选中但触发文本未命中：本单为后端 Go 金额计算 bug，不涉及前端运行时 JS 报错/Console/白屏；未请求用户 Console 截图，不据前端猜测修改代码。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector / plan-lint；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R4）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，HEAD=origin/develop 01dd4cf3b）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 补缴到账副作用顺序 | `backend/handlers/wechatpay_callback.go:440-473`（`applySideEffects` `case "payment_shortfall"`） | 回调先把 `record.Status=paid`，调用 `addOrderCashPaid(+record.Amount)`，关闭 pending 补缴，置 `orders.status=completed`、乐器 `available`，最后调用 `applyShortfallSettlement(tx, orderID)` |
| 超收应结公式缺项（根因） | `backend/handlers/user_settlement.go:2087-2096` | `due := st.ActualRentAmount + st.OverdueChargesTotal + order.ShippingFee`；**未计定损扣款**（`settlement.Breakdown.damage_deducted` / `DamageReport.DepositDeducted`）、**未计归还追加物流费**（`AdditionalShippingFee`，`computeSettlement` 的 `shippingFee` 是 `order.ShippingFee + report.AdditionalShippingFee`）、**未计段模型折后租金**（`discounted_rent` 与列表价 `st.ActualRentAmount` 不同） |
| 应结权威来源 | `backend/handlers/user_settlement.go:1588-1618`（`computeSettlement` 写入 `settlement.Breakdown`） | Breakdown 落 `cash_paid`（分，结算前实收）、`net_cash`（分，执行净额 = 应退 − 应补）、`rent_payable`/`discounted_rent`/`overdue_fee`/`damage_deducted`（仅无争议 `#3291`）/`deposit_deducted_shipping`（含 `AdditionalShippingFee`）。无赠点/积分差异时现金侧守恒 `net_cash = cash_paid − (租金 + 逾期 + 定损 + 物流)`，故**应留现金 = `cash_paid − net_cash`** |
| 报错现象链（#3551 金额组合） | Issue 正文：租期 1 天 ¥1、0 押金、顾客已缴 ¥1、最终快递费 ¥0.1、有损费 ¥0.1、补缴 ¥0.2；截图显示补缴成功后被自动退回 | 首次结算：`rent=100c, shipping=10c, damage=10c, paid=100c` → 净额 `-20c`，创建 `payment_shortfall` 20c + settlement `Breakdown{cash_paid:100, net_cash:-20, damage_deducted:10, ...}`；补缴到账后 `orders.cash_paid=120c`。旧公式 `due=100c(+order.ShippingFee 10c 若在订单运费；若为追加物流费则 0)` → `excess = 120c − 110c/100c = 10c/20c`，`initiateCashRefund(..., "补缴超收退款")` 立即退款；`settlement.refund_status` 被写为 `pending`/`refunding`。订单 `completed` 是 `#1746 L-04C` 预期闭环状态，**错误在退款金额与退款流水，不在 completed 本身** |
| 超收退款幂等/现状 | `backend/handlers/user_settlement.go:2100-2150` | 已有 `补缴超收退款` 查询/状态映射/幂等分支；本单只修正应结来源，保留既有超收回调 API 调用与幂等行为 |
| 既有测试覆盖盲区 | `backend/handlers/rental_settlement_matrix_2268_test.go:515-620`、`backend/handlers/shortfall_no_rent_payment_2278_test.go` | 现有补缴超收测试构造的 Settlement **无 Breakdown**，只覆盖 `ActualRentAmount` 简单列；没有任何用例同时带定损/追加物流/折后租金，也没有断言“补缴到账不应触发退款 API” |
| 用例口径 | `docs/cases/lease.md` L-04C：补缴完成前订单不关单；补缴完成 → 订单自动 completed；`docs/cases/settlement-accounting-rules.md:44-48` §4：到账 → `cash_paid +=`、关闭 pending、触发结算重算/超收退款 | 修复后补缴仅补齐应付时不应产生任何超收退款；真实多收仍按既有幂等流程退 |

## 1. 实现设计

### 1.1 抽取纯函数（可脱离 DB/外部 API 测试）

在 `backend/handlers/user_settlement.go` 新增未导出纯函数 `shortfallSettlementDueCents(st models.Settlement, order models.Order) models.Cents`（解析 JSON 不读 DB、不读时钟、不发外部请求）：

1. **首选：落库结算快照**：解析 `st.Breakdown`（JSON）。当同时存在数值键 `cash_paid` 与 `net_cash`（单位均为分）时：
   - `due = cents(cash_paid) - cents(net_cash)`；若 `due < 0` 钳为 0。
   - 该式直接复用 `computeSettlement` 的权威净额：自动覆盖折后租金、逾期费、无争议定损（`#3291` 争议隔离）、订单物流 + 归还追加物流、押金与乐币分账户影响；不再逐字段手拼。
2. **兼容：有 Breakdown 但无 `cash_paid`/`net_cash` 快照的旧结算**：
   - 租金 = 当 `segment_model == true` 且存在 `discounted_rent` 时取 `discounted_rent`，否则取 `st.ActualRentAmount`；
   - 逾期 = 存在 `overdue_fee` 时取该分值时，否则取 `st.OverdueChargesTotal`；
   - 定损 = 存在 `damage_deducted` 时取该分值时，否则取 0（旧 Breakdown 无该键不臆造）；
   - 物流 = 存在 `deposit_deducted_shipping` 时取该分值时，否则取 `order.ShippingFee`；
   - `due = 租金 + 逾期 + 定损 + 物流`。
3. **兼容：无 Breakdown（存量/人工 fixture）**：保持旧公式 `st.ActualRentAmount + st.OverdueChargesTotal + order.ShippingFee`，保证 `#2268/#2278` 既有超收退款语义不破坏。
4. **损坏输入拒绝**：Breakdown 非法 JSON / 非数值字段 → `log.Printf` 显式告警并退回下一级安全回退（不得 panic、不得把缺字段静默当 0 用于快照公式）；负数 `net_cash` 反转后 `due` 仍须 `>=0`。

### 1.2 接入 `applyShortfallSettlement`

`backend/handlers/user_settlement.go:2096` 改为：

```go
due := shortfallSettlementDueCents(st, order)
excess := order.CashPaid - due
if excess < 0 {
    excess = 0
}
```

- 其余幂等/退款状态分支（已有 `补缴超收退款` 记录复用、`initiateCashRefund`、`refund_status` 映射）**保持不变**；`excess <= 0` 时 settlement `refund_status=completed`、`cash_refundable=0`、无退款记录/无微信退款调用。
- `applySideEffects` 的 `payment_shortfall` 顺序（`addOrderCashPaid` → 关闭 pending → `completed` → `instrument available` → `applyShortfallSettlement`）不改；订单 completed 仍为用户支付成功后的预期终态。
- `initiateCashRefund`、`executeRefund`、`computeSettlement` 与 `wechatpay_callback.go` 其他分支不改。

### 1.3 测试（红绿实证，PG 测试夹具）

新增 `backend/handlers/shortfall_settlement_due_3551_test.go`（只用 `testfixtures.SetupTestDB(t)`，不 `gorm.Open`/不 DDL/不 TRUNCATE；退款 stub 用 `wechatpay.SetClientForTesting` + `t.Cleanup(ResetGlobalForTesting)` 并计数调用次数与参数）：

- `TestShortfallSettlement3551_Flow`（R1，两个子用例）：
  1. `order_shipping`：1 天 ¥1 日租、0 押金、`orders.shipping_fee=10c`、定损报告 `deposit_deducted=10c`、`additional_shipping_fee=0`、rent 已付 100c；`executeRefund` 生成 settlement（`net_cash=-20c`、`cash_paid=100c`）与 pending `payment_shortfall` 20c；把该补缴记录置 `paid` 后调用 `applySideEffects(tx, rec, now)`。
  2. `additional_shipping`：同场景但 `orders.shipping_fee=0`、定损报告 `additional_shipping_fee=10c`（覆盖旧 `due` 同时漏定损 + 追加物流、整笔补缴被全额退回的形态）。
  - 两子用例断言：订单 `completed`；`orders.cash_paid=120c`；settlement `refund_status=completed`、`cash_refundable=0`；`order_refund_records` 中 `reason='补缴超收退款'` 计数 0；退款 stub 调用次数 0；pending `payment_shortfall` 计数 0；乐器 `stock_status=available`。修复前：`due=100c/110c` → `excess>0`，会调用退款并落 1 条 `补缴超收退款` → 红；修复后全 0/完成 → 绿。
  - 顶层测试末尾只打印一次合同 token（`SHORTFALL_REFUND_RECORDS=0`、`SHORTFALL_REFUND_CALLS=0`、`SETTLEMENT_REFUND_STATUS_COMPLETED=1`、`ORDER_STATUS_COMPLETED=1`、`CASH_REFUNDABLE_CENTS=0`、`PENDING_SHORTFALL_LEFT=0`、`INSTRUMENT_AVAILABLE=1`）。
- `TestShortfallSettlement3551_Due`（R2）：
  1. 纯函数 table：snapshot issue 场景（`cash_paid=100, net_cash=-20` → `due=120`、`excess=0`）；追加物流/定损 legacy Breakdown（`rent_payable=100` 字段 + `damage_deducted=10` + `deposit_deducted_shipping=10` → `due=120`）；折后 legacy Breakdown（`segment_model:true, discounted_rent=90, damage_deducted=10, deposit_deducted_shipping=0, overdue_fee=0` → `due=100`）；空 Breakdown 回退（`ActualRentAmount=300000, Overdue=0, order.ShippingFee=0` → `due=300000`）。
  2. 真超收正例回归：订单已付 350000c、settlement `ActualRentAmount=300000`（无 Breakdown）且补缴 20000c 到账 → `cash_paid=370000c`、`due=300000c`、`excess=70000c`，退款 stub 调用 1 次且落 1 条 `补缴超收退款`（证明修复不吞掉真实多收退款）。
  - 顶层测试打印合同 token（见 Evidence Contract R2）。
- 文档同步：`docs/cases/settlement-accounting-rules.md` §4 补写“超收应结现金只取落库结算快照 `cash_paid - net_cash`；旧结算回退列口径；补缴仅补齐应付时不得生成补缴超收退款”。

### 1.4 证据 runner 与文件

- 新增 `scripts/verify-3551.sh`（`source scripts/verify-lib.sh`，4 个模式 r1–r4，末尾 `verify_lib_finish 3551`；Go build/test 经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；按 `docs/evidence/3551/plan.md` 的 Evidence Contract 输出 token；`verify_lib_dirty` 对 `docs/evidence/3551` 与 `tmp` 的再生不判 dirty）。
- 计划快照与证据：`docs/evidence/3551/plan.md`、`R1-shortfall-no-refund.txt`、`R2-due-resolver.txt`、`R3-build-regression.txt`、`R4-docs.txt`、`evidence.json`、`pre-ready-3551.json`（持久 gate 报告，由 `/work` 生成）。

## 2. 执行顺序（`/work`）

1. 先更新 `docs/cases/settlement-accounting-rules.md` §4（非核心文档，不改 API 契约）；
2. 先写新测试（红）：`TestShortfallSettlement3551_Flow` 在旧 `due` 下必须失败（断言 `SHORTFALL_REFUND_RECORDS=0` 等失败），`TestShortfallSettlement3551_Due` 的 snapshot 场景在旧实现下不可满足；
3. 实现纯函数与 `applyShortfallSettlement` 接线（绿）；
4. 运行定向测试 + `cd backend && go build ./...` + 既有 `#2268/#2278` 补缴测试；
5. 生成 R1–R4 产物、`evidence.json` 与 `pre-ready-3551.json`，确保每条产物首行 provenance、末行 `RESULT: PASS`，且 `contract-tokens.sh --plan docs/evidence/3551/plan.md --verify` 通过。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 补缴到账闭环不再误产生「补缴超收退款」 | `backend/handlers/user_settlement.go`、`backend/handlers/shortfall_settlement_due_3551_test.go` | `applySideEffects(payment_shortfall)` → `applyShortfallSettlement` | 已缴 ¥1、0 押金、定损 ¥0.1、物流 ¥0.1（订单运费或追加物流两种）、补缴 ¥0.2 已 paid | backend（Go + PG 测试库） | 订单 completed、cash_paid=120c、settlement refund_status=completed、cash_refundable=0、0 条超收退款记录、0 次退款 API 调用、无剩余 pending 补缴、乐器 available | `docs/evidence/3551/R1-shortfall-no-refund.txt`（R1） |
| M2 应结快照推导与真超收回归 | `backend/handlers/user_settlement.go`、`backend/handlers/shortfall_settlement_due_3551_test.go` | `shortfallSettlementDueCents`（纯函数）+ `applySideEffects(payment_shortfall)` | Breakdown 快照含定损/追加物流/折后租金；旧 Breakdown 无快照；空 Breakdown 回退；真超收 70000c 正例 | backend（Go + PG 测试库） | 快照 due=120c、excess=0；追加物流/定损 legacy due=120c；折后 legacy due=100c；空 breakdown due=300000c；真超收 excess=70000c 且退款 1 次/1 条记录 | `docs/evidence/3551/R2-due-resolver.txt`（R2） |
| M3 编译与既有补缴超收回归测试 | `backend/handlers/user_settlement.go`、`backend/handlers/shortfall_settlement_due_3551_test.go` | `go build ./...` + 既有 `TestMatrix_ShortfallExcessRefund_2268`、`TestShortfallExcess_NoRentPayment_2278` | fix commit 后干净工作树 | backend（Go） | `go build ./...` exit 0；既有两条补缴回归测试 exit 0（旧 fallback 70000c 退款与幂等行为保持） | `docs/evidence/3551/R3-build-regression.txt`（R3） |
| M4 结算记账文档同步 | `docs/cases/settlement-accounting-rules.md` | docs 静态断言（bash scripts/verify-3551.sh r4） | fix commit 后工作树 | docs（Markdown） | §4 含超收应结取快照 `cash_paid - net_cash` 规则与「补缴仅补齐应付不得生成补缴超收退款」规则 | `docs/evidence/3551/R4-docs.txt`（R4） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| M1 | 1 天 ¥1 订单（`pricing_breakdown` 1 天、rent 已付 100c、0 押金）；定损报告 `deposit_deducted=10c`；两变体：订单 `shipping_fee=10c, additional_shipping_fee=0` 与 `shipping_fee=0, additional_shipping_fee=10c`；补缴记录 20c paid | `bash scripts/verify-3551.sh r1`（`go test ./handlers -run '^TestShortfallSettlement3551_Flow$' -count=1 -v`） | `docs/evidence/3551/R1-shortfall-no-refund.txt` |
| M2 | 见 §1.3 纯函数 table（snapshot/legacy/additional/discounted/empty）与真超收 350000c + 补缴 20000c + ActualRentAmount 300000c | `bash scripts/verify-3551.sh r2`（`go test ./handlers -run '^TestShortfallSettlement3551_Due$' -count=1 -v`） | `docs/evidence/3551/R2-due-resolver.txt` |
| M3 | 仓库工作树（fix commit 后、dirty=false） | `bash scripts/verify-3551.sh r3`（`go build ./...` + 既有两条补缴测试） | `docs/evidence/3551/R3-build-regression.txt` |
| M4 | 仓库内 `docs/cases/settlement-accounting-rules.md`（fix commit 后） | `bash scripts/verify-3551.sh r4`（grep 静态断言） | `docs/evidence/3551/R4-docs.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner 自检输出中不得出现 `FAIL`、`ERROR`、`MISMATCH`、`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 `{SHORTFALL_REFUND_RECORDS, SHORTFALL_REFUND_CALLS, SETTLEMENT_REFUND_STATUS_COMPLETED, ORDER_STATUS_COMPLETED, CASH_REFUNDABLE_CENTS, PENDING_SHORTFALL_LEFT, INSTRUMENT_AVAILABLE}`；R2 `{DUE_ISSUE_CENTS, EXCESS_ISSUE_CENTS, DUE_ADDITIONAL_SHIPPING_CENTS, DUE_DISCOUNTED_CENTS, DUE_LEGACY_FALLBACK_CENTS, EXCESS_TRUE_OVERPAY_CENTS, TRUE_OVERPAY_REFUND_CALLS, TRUE_OVERPAY_REFUND_RECORDS}`；R3 `{GO_BUILD_EXIT, EXISTING_SHORTFALL_TESTS_EXIT}`；R4 `{DOC_DUE_SNAPSHOT_RULE, DOC_NO_AUTO_REFUND_RULE}`；不得出现计划外合同 token。
- language：token 行由 `verify_lib_emit` / Go 测试 stdout 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1 `SHORTFALL_REFUND_RECORDS=0`、`SHORTFALL_REFUND_CALLS=0`、`SETTLEMENT_REFUND_STATUS_COMPLETED=1`、`ORDER_STATUS_COMPLETED=1`、`CASH_REFUNDABLE_CENTS=0`、`PENDING_SHORTFALL_LEFT=0`、`INSTRUMENT_AVAILABLE=1`；R2 `DUE_ISSUE_CENTS=120`、`EXCESS_ISSUE_CENTS=0`、`DUE_ADDITIONAL_SHIPPING_CENTS=120`、`DUE_DISCOUNTED_CENTS=100`、`DUE_LEGACY_FALLBACK_CENTS=300000`、`EXCESS_TRUE_OVERPAY_CENTS=70000`、`TRUE_OVERPAY_REFUND_CALLS=1`、`TRUE_OVERPAY_REFUND_RECORDS=1`；R3 `GO_BUILD_EXIT=0`、`EXISTING_SHORTFALL_TESTS_EXIT=0`；R4 `DOC_DUE_SNAPSHOT_RULE=1`、`DOC_NO_AUTO_REFUND_RULE=1`。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 仅统计 tracked 产品/文档文件，排除 `docs/evidence/3551` 与 `tmp` 的再生）。
- negative：R1 任一退款记录/退款调用/剩余 pending 非 0 或完成态 token 非 1 即 FAIL（修复前缺定损/追加物流时必现退款调用）；R2 任一 due/excess 不符或真超收退款调用/记录非 1 即 FAIL；R3 任一 exit 非 0 即 FAIL；R4 任一文档规则 token 为 0 即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3551.sh r1` | `docs/evidence/3551/R1-shortfall-no-refund.txt` | `SHORTFALL_REFUND_RECORDS=0` `SHORTFALL_REFUND_CALLS=0` `SETTLEMENT_REFUND_STATUS_COMPLETED=1` `ORDER_STATUS_COMPLETED=1` `CASH_REFUNDABLE_CENTS=0` `PENDING_SHORTFALL_LEFT=0` `INSTRUMENT_AVAILABLE=1` | 同左 | `SHORTFALL_REFUND_RECORDS>0` 或 `SHORTFALL_REFUND_CALLS>0` 或 `PENDING_SHORTFALL_LEFT>0` 或任一完成态 token 为 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3551.sh r2` | `docs/evidence/3551/R2-due-resolver.txt` | `DUE_ISSUE_CENTS=120` `EXCESS_ISSUE_CENTS=0` `DUE_ADDITIONAL_SHIPPING_CENTS=120` `DUE_DISCOUNTED_CENTS=100` `DUE_LEGACY_FALLBACK_CENTS=300000` `EXCESS_TRUE_OVERPAY_CENTS=70000` `TRUE_OVERPAY_REFUND_CALLS=1` `TRUE_OVERPAY_REFUND_RECORDS=1` | 同左 | `DUE_ISSUE_CENTS` 不等 120 或 `EXCESS_ISSUE_CENTS` 不为 0 或 `DUE_LEGACY_FALLBACK_CENTS` 不等 300000 或 `TRUE_OVERPAY_REFUND_CALLS` 不为 1 即 FAIL | dev |
| R3 | `bash scripts/verify-3551.sh r3` | `docs/evidence/3551/R3-build-regression.txt` | `GO_BUILD_EXIT=0` `EXISTING_SHORTFALL_TESTS_EXIT=0` | 同左 | `GO_BUILD_EXIT` 非 0 或 `EXISTING_SHORTFALL_TESTS_EXIT` 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3551.sh r4` | `docs/evidence/3551/R4-docs.txt` | `DOC_DUE_SNAPSHOT_RULE=1` `DOC_NO_AUTO_REFUND_RULE=1` | 同左 | `DOC_DUE_SNAPSHOT_RULE` 为 0 或 `DOC_NO_AUTO_REFUND_RULE` 为 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3551/R1-shortfall-no-refund.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R2-due-resolver.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R3-build-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3551/R4-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 补缴成功后款项立即被自动退回 | `payment_shortfall` 到账回调执行 `applySideEffects` → `applyShortfallSettlement` | `due` 只加 `ActualRentAmount + OverdueChargesTotal + order.ShippingFee`，漏定损/追加物流/折后租金，导致 `excess = CashPaid - due` 虚高 | `#2268/#2278` 超收测试只用无 Breakdown 的 Settlement，无定损/追加物流组合；未断言“不退款时退款 API 调用=0” | `applyShortfallSettlement`（唯一生产调用 `wechatpay_callback.go:471`）；`executeRefund` 与 `ConfirmSettlement` 的短款判定 | 结算应结来源改为 `settlement.Breakdown` 权威快照公式 `cash_paid - net_cash` + 旧数据兼容回退 | R1 修复前触发退款调用/落超收退款记录 → 红；修复后全 0 且 settlement completed → 绿 | R1 合同 token + R2 纯函数 table 锁 snapshot/legacy/damaged 三形态 |
| 定损 ¥0.1 被当作超收退回 | 定损报告 `deposit_deducted=10c`；`customer` 补缴后 `cash_paid=120c`，旧 `due` 不含 damage | `computeSettlement` 的 `damage_deducted` 只进 `Breakdown`/`CashRefundable`，`applyShortfallSettlement` 未读 | 既有测试没有任何带 `damage_deducted` 的 Settlement 走补缴到账路径 | `executeRefund` 的 due 公式、`buildDamagePanelData` 展示公式（不改） | due 取快照（覆盖无争议 damage；争议金额仍由 `#3291` 排除） | R1 两子用例均断言 `SHORTFALL_REFUND_RECORDS=0`；R2 `DUE_ISSUE_CENTS=120` | 快照单一来源；不再在补缴路径复制费用拼装 |
| 归还追加物流费（AdditionalShippingFee）整笔被退回 | 归还检查录入 `additional_shipping_fee=10c`，订单 `shipping_fee=0`；短款含追加物流 | `computeSettlement` 用 `order.ShippingFee + report.AdditionalShippingFee`，但 `applyShortfallSettlement` 只加 `order.ShippingFee` | 既有矩阵 `addShipping` 场景只测 `computeSettlement`，未测补缴回调 | `computeSettlement` 的 `shippingFee`、`InspectReturn` 写报告、`applyShortfallSettlement` | 快照 `deposit_deducted_shipping`（或 `cash_paid - net_cash`）收口 | R1 `additional_shipping` 子用例修复前 `due` 少 20c→退款；修复后 0 | R1 覆盖订单运费与追加物流两写入来源 |
| 优惠/折后租金订单应结按列表价高估 | 段模型 `segment_model=true` 且 `discounted_rent < ActualRentAmount` | 旧 `due` 用 `st.ActualRentAmount`（列表价），与 `computeSettlement` 净额口径不一致 | 既有补缴超收测试无优惠码/段模型 Settlement | `computeSettlement` 的 `useDiscounted` / `Breakdown.discounted_rent`；`ConfirmSettlement` 同口径 | 首选 `cash_paid - net_cash`，legacy Breakdown 回退用 `discounted_rent` | R2 `DUE_DISCOUNTED_CENTS=100` | 快照优先 + legacy Breakdown 字段断言 |
| 旧结算无 Breakdown 时修复反向破坏既有超收退款 | `#2268` / `#2278` fixture 仅填 `ActualRentAmount` | 若直接改公式而不保留空 Breakdown 回退，旧 70000c 超收被吞 | 既有测试只验证旧路径，无法同时验证新快照路径 | `applyShortfallSettlement` 兼容分支 | 空 Breakdown 保留旧列公式，不改 `#2268/#2278` 期望 | R3 既有两条测试 exit 0；R2 真超收 `EXCESS_TRUE_OVERPAY_CENTS=70000` 且退款 1 次 | R2/R3 双路径合同行，禁止改冻结期望值 |
| 重复补缴回调造成重复退款 | 同一订单多次 `applyShortfallSettlement`/重复回调 | 若新 due 修复后仍先写 pending 再重复生成流水 | 现有幂等测试仅覆盖无 Breakdown 旧路径 | `applyShortfallSettlement` 的 `补缴超收退款` 查询与 `out_refund_no` 幂等 | 保留既有幂等分支不动，只换 `due` 来源 | R1 修复后 0 退款记录；R2 真超收仅 1 条记录/1 次调用 | 既有幂等断言 + 新增无退款断言 |
| 乐币/押金账户组合下超收公式失真 | 订单含 `gift_points_used`、`prepaid_points_used` 或押金 | 手拼租金/费用列无法完整表达 `ComputeRefundSpec` 的现金留存口径 | 补缴超收测试无乐币/押金混合 fixture | `deriveRefundSpecInput` / `ComputeRefundSpec` / `Breakdown.cash_paid` / `Breakdown.net_cash` | 快照 `cash_paid - net_cash` 直接复用 spec 结果，禁止在 `applyShortfallSettlement` 另写公式 | R2 snapshot 纯函数 table 覆盖现金守恒 | 合同断言快照 due 值，后续新费用类型自动进 `net_cash` |
| 争议定损金额被误计入应结或误退款 | 定损存在未裁决申诉（`#3291`） | 若回退逻辑直接读 `DamageReport.DamageAmount`/`DepositDeducted` 全额，会绕过争议隔离 | 争议测试只测 `computeSettlement`/`holdForDispute`，未测补缴到账 | `computeSettlement` 的 `undisputedDamage`、`Breakdown.damage_deducted`、`dispute_status` | 补缴路径只消费已落库 `Breakdown` 的 `damage_deducted` 或快照净额，不重新读原始定损额 | R2 snapshot 只用 `damage_deducted` 字段推导 due | Decision Lock 明确不复制 `#3291` 争议判定 |
| 修复后订单仍显示待补缴/退款处理中 | 前端读取 settlement `refund_status`/`payable_shortfall` | 若补缴到账未把结算状态正确闭环为 `completed` | 无 API/详情回归断言 | `fetchSettlementData`、`OrderDetail` 结算展示（只读既有字段） | `excess<=0` 保持置 `completed` 与 `cash_refundable=0`；不改前端 | R1 `SETTLEMENT_REFUND_STATUS_COMPLETED=1` 且 `PENDING_SHORTFALL_LEFT=0` | 合同显式断言结算闭环与 pending 清空 |

### Files（变更文件清单）

实现与测试：

- `backend/handlers/user_settlement.go`（新增纯函数 `shortfallSettlementDueCents`，修 `applyShortfallSettlement` 应结来源）
- `backend/handlers/shortfall_settlement_due_3551_test.go`（新增 R1/R2 测试与 token）
- `scripts/verify-3551.sh`（新增证据 runner，`source scripts/verify-lib.sh` + `verify_lib_finish 3551`）

文档：

- `docs/cases/settlement-accounting-rules.md`（§4 补写超收应结快照口径与不自动退款规则）

证据产物：

- `docs/evidence/3551/plan.md`
- `docs/evidence/3551/R1-shortfall-no-refund.txt`
- `docs/evidence/3551/R2-due-resolver.txt`
- `docs/evidence/3551/R3-build-regression.txt`
- `docs/evidence/3551/R4-docs.txt`
- `docs/evidence/3551/evidence.json`
- `docs/evidence/3551/pre-ready-3551.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 用户可见缺陷 = Issue #3551 正文（租期 1 天 ¥1、0 押金、已缴 ¥1、快递费 ¥0.1、有损费 ¥0.1、补缴 ¥0.2、补缴成功后被自动退回、订单 completed）；② 应结口径唯一源 = `computeSettlement` 落库 `settlement.Breakdown`（`cash_paid`/`net_cash`/`rent_payable`/`discounted_rent`/`overdue_fee`/`damage_deducted`/`deposit_deducted_shipping`）；③ 补缴到账链唯一生产入口 = `wechatpay_callback.go:440-473` `applySideEffects` → `applyShortfallSettlement`；④ 只读核对点 = `backend/handlers/user_settlement.go:2087-2150`、`backend/handlers/user_settlement.go:1588-1618`、`backend/handlers/wechatpay_callback.go:440-473`。
- **差异核对（开工即做）**：`git fetch origin --prune` 后 `git grep -n -E 'applyShortfallSettlement|shortfallSettlementDueCents' -- backend/handlers` 与 `git show origin/develop:backend/handlers/user_settlement.go` 核对；若他人已落地等价修复，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。核对 `git show origin/develop:backend/handlers/rental_settlement_matrix_2268_test.go` 的 `#2268/#2278` 期望仍为旧 fallback 70000c 退款与幂等。
- **损坏输入拒绝规则**：`st.Breakdown` 非法 JSON/缺 `cash_paid`/`net_cash` 时不得 panic、不得把缺字段值当 0 参与快照公式；按层级回退并 `log.Printf` 告警。测试夹具必须 `dirty=false` 生成证据；R1–R4 任一命令非 0 或 runner 自检出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 即判该行失败（禁止跳过/伪造 token）。退款 stub 声称调用次数 >0 直接在测试失败。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3551/plan.md --checklist` 与 `--lint-plan`；`cd backend && go test ./handlers -list 'TestShortfallSettlement3551'` 必须非空；`scripts/verify-3551.sh` 必须 `source scripts/verify-lib.sh` 并用 `verify_lib_finish 3551` 收尾；重命令（`go build ./...`、`go test`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`。
- **静态扫描盲区**：`applyShortfallSettlement` 的 `due` 直接算术关联 `models.Settlement` 字段与 `Breakdown` JSON；测试用合成 PG fixture（`testfixtures.SetupTestDB`）覆盖，不依赖生产库/真实订单 id。若实现中需要读取其他 handler/模型字段，先核对 `backend/models/models.go` 的 `Settlement` 定义与 strict schema FK（`testfixtures.SeedOrderParents`）。
- **核心文档一致性扫描**：按 `AGENTS.md` `## Core Documents` 核对 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md` 及 H5/weapp 差异文档——本单不改变 API 路径/字段、不改变页面/权限/账户生命周期、不引入 H5/weapp 差异，无冲突、无需 `## Core Update`；仅同步非核心记账规则文档 `docs/cases/settlement-accounting-rules.md`，并保持 `docs/cases/lease.md` L-04C 既有 completed 闭环语义不变。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`；未选中模块已逐条 `SKIP:CHECK_NOT_SELECTED` 内联（见头部）；`WARN:CHECK_CAP` 已记录，无 `WARN:CHECK_UNKNOWN_TAG`。
- **light/heavy 说明**：`/analyze` 未执行 go test/build；R1–R4 在 `/work` 由 heavy 结点运行 `go test`/`go build`（经 `heavy-run.sh --scope host`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 应结来源选落库结算快照 `cash_paid - net_cash` 为主，而非在 `applyShortfallSettlement` 逐项补 damage/shipping | Architect（本单） | `computeSettlement` 已把全部费用/折扣/乐币/押金净额写入 `Breakdown`；快照公式与 `#2424` spec 守恒一致，新增费用类型自动覆盖；旧结算以三层回退兼容 `#2268/#2278` | 若审计要求逐字段拼装或改 `computeSettlement` 口径 → 另立 Follow-up，不在本单改已冻结结算 spec |
| D-2 补缴支付成功后订单置 `completed` 保持现状 | Architect（本单） | `docs/cases/lease.md` L-04C 与 `wechatpay_callback.go:440-473` 明确补缴完成后订单自动完成；Issue 的“订单状态也是已完成了”不作为独立需求改状态机 | 若 Owner 要求补缴后退款/风控再定终态 → 另立产品 Issue |
| D-3 历史已发生退款不自动回滚/补收 | Architect（本单） | 本单是代码修复；生产/测试库修改受红线约束；受影响历史订单需 Owner/ops 按金额对账另处理，代码不写生产数据 | 若 Owner 要求批量补收/冲正 → 需 Owner 授权并对目标环境报价单 dry-run，另立 Issue |
| D-4 仅修 `payment_shortfall` 补缴到账路径；不改 `order_type=damage` 定损支付、前端展示与既有 `computeDamageRefund` | Architect（本单） | Issue 现象为“最终核算需补缴（payment_shortfall）后自动退回”；`damage` 支付路径经 `applySideEffects case "damage"` → `executeRefund` 不具备本单 `due` 拼装缺陷；前端字段不变 | 若审计发现 `damage` 路径同类缺陷 → 记录独立 Follow-up，不在本单静默扩围 |
| D-5 测试证据用 PG 合成 fixture + Go 定向测试，不依赖生产订单 `cc4a2ed2-...` 实数据 | Architect（本单） | `/analyze` 为 light 只读、无生产库访问；Issue 金额组合已转为确定性 fixture（租金 100c、物流 10c、定损 10c、补缴 20c），R1 通过生产 `applySideEffects` 入口验证 | 若验收需要真实订单 replay → 由 ops 在预生产按 `#2268` 口径单独执行，不作为本单阻塞 |
| D-6 测试语义（`#2268/#2278` 空 Breakdown 旧路径）保持不变 | Architect（本单） | 既有测试已冻结并通过；修复必须保留空 Breakdown 回退才能不翻转既有期望 | 若发现必须改既有断言 → 先以 `plan_gap` 回 Architect 更新计划，不得静默改断言 |
| D-7 文档范围仅补 `docs/cases/settlement-accounting-rules.md` §4，不触碰核心 API/UI/权限/weapp 文档 | Architect（本单） | 无字段/路由/页面/规范变更；仅在记账规则文档登记快照公式与不自动退款约束 | 若发现核心文档与该口径矛盾 → 回 Architect 补 `Core Update`，未锁定前不得实施 |

## Out of Scope

- 前端页面/文案/渲染改动（本次无前端行为变更，订单详情继续读既有 settlement 字段）。
- 数据库 schema/模型/迁移变更（`Settlement`/`OrderPaymentRecord` 字段不增删；不改 `settlement_calculations`）。
- `order_type=damage` 定损支付路径、`executeRefund`/`ConfirmSettlement` 既有净额算法与 `#3291` 争议隔离逻辑。
- `computeDamageRefund` / `buildDamagePanelData` 等展示预览公式调整（若另发现显示差异另立 Issue）。
- 历史订单已退款金额的自动补收/冲正或生产库修复（需 Owner 授权与单独 ops 流程）。
- 真实微信退款回调/预生产部署验收（本地 PG 测试覆盖；上线验证由既有发布流程承担）。
- 不修改 `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 等核心文档（无契约变化）；不新增依赖。

### Workload

- Size: S
- Basis: 1 个后端实现文件（`user_settlement.go`）+ 1 个新增测试文件 + 1 个证据 runner + 1 份记账规则文档；4 条 Evidence Contract 行；无 migration、无外部依赖、无前端改动；单一 Bug 的纯函数与接线修复。
- Confidence: high

## Dependencies

Dependencies: none


*Model: deepseek/deepseek-flash*

