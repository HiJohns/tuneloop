## Accepted Plan (Rev 2)

Issue: #3583 — [Follow-up of #3578] 结算 fail-closed 与 1.85 混账修复
Checks-Index: v1

Tags: code:go, bug

> **selector（唯一权威）**：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,bug" --files "backend/services/settlement_refund_spec.go,backend/services/settlement_calculator.go,backend/handlers/user_settlement.go,backend/handlers/order.go,backend/handlers/payment_calculate.go,backend/handlers/damage_refund.go,backend/handlers/appeal.go,backend/handlers/notification.go,backend/handlers/wechatpay_prepay.go,backend/testutil/gift_point_contract_fixture.go,backend/services/settlement_refund_spec_test.go,backend/services/settlement_failclosed_3583_test.go,backend/handlers/settlement_failclosed_3583_test.go,scripts/verify-3583.sh,docs/evidence/3583/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`（逐项登记，不静默忽略）。
> * 未选中模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（本单不改核心文档口径，仅修结算实现 fail-closed；输入真值已人工核对 `AGENTS.md` 核心文档清单）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（本单重点即消除结算链 fail-open/静默部分结果，R1–R4 以负例断言覆盖）；`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（本单新增定向服务层/处理器层测试与 R1–R5 证据）；`SKIP:CHECK_NOT_SELECTED reachability`（`computeSettlement` 由 `CalculateSettlement` / `ConfirmSettlement` / `executeRefund` / `GetOrder` / 定损链路等生产路由调用，R3 走真实 handler 与 DB 断言）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（`verify-3583.sh` 使用 `scripts/verify-lib.sh` provenance）；`SKIP:CHECK_NOT_SELECTED golden-acceptance`（本计划给出 G0 表与负例）；`SKIP:CHECK_NOT_SELECTED multi-node-collaboration`（不新增锁逻辑，重命令经 `heavy-run.sh --scope host`）；`SKIP:CHECK_NOT_SELECTED frontend-diag`（非前端 JS 运行时报错类任务，无前端代码改动）；`SKIP:CHECK_NOT_SELECTED import-removal`（无整文件删除）；`SKIP:CHECK_NOT_SELECTED contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence`（非结构性契约/外部 API/数据回放任务）；`SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（无模型/DDL/迁移变更）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / plan-lint；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单；本单不改 `docs/spec/api/api.md` / `docs/spec/features.md` / `docs/spec/ui/ui.md` / `docs/spec/permissions.md` / 账户生命周期 / H5-weapp 差异文档，不引入新的产品口径；结算守恒与分账户口径以 #3578 已合入文档及 `docs/cases/settlement-refund-spec-v2.md` 为准，现有文档描述与本修复一致，**不需要 `## Core Update`**。

### Rev 2 重写依据（#3578 实际合入产物）

- **背景**：Rev 1 依据 #3578 Rev 1–3 旧计划引用了 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`、`backend/testutil/gift_point_contract_fixture.go`。但 #3578 已按 Owner 2026-12-18 Rev 4 重新定性并合入（merge `285d94ac8`，`status:done`），它**明确废弃**上述旧产物，实际交付的是：
  - `backend/handlers/gift_points_policy.go`、`backend/handlers/gift_points_policy_3578_test.go`、`backend/services/gift_point_policy_3578_test.go`、`scripts/verify-3578.sh`；
  - 8 份文档口径收敛与运行时守卫，不建立 allowlist/通用 AST 守卫。
- **本单重写**：
  1. 删除一切对旧 `docs/cases/gift-points-contract.md` / `scripts/gift-points-guard.sh` / `scripts/gift-points-guard-allowlist.txt` / `scripts/tests/test_gift_point_policy_guard.sh` 的依赖与 token；Issue 正文「完成时清除 allowlist 对应条目」在本基线下为 **N/A**（不得重建 allowlist/guard/旧 contract）。
  2. **共享 fixture 由本单新建并拥有**：`backend/testutil/gift_point_contract_fixture.go`，明确符号 `GiftPointScreenshotParams` / `GiftPointScreenshotFixture()` / `(GiftPointScreenshotParams).ValidRefundSpecInput()`；截图参数基线来自 #3578 已合入测试 `backend/services/gift_point_policy_3578_test.go` 第 1 段（租金 5 分、押金 100 分、物流 10 分、乐币 1 点、ratio=1/1）与 #3578 正文冻结口径第 6 条。消费方为本单 R2（services）与 R3（handlers）测试；`#3582` / `#3584` 当前计划未定义/不依赖此共享文件，不冲突。
  3. R4 改为 **调用点静态 fail-closed 核对 + #3578 实际运行时守卫回归**；移除 `GIFT_GUARD_*` / `GIFT_GUARD_EXIT` / `ALLOWLIST_3583_REMAINING` 等旧 token。
  4. 基线更新为当前 `origin/develop` @ `6837bfdd7`：`damage_refund.go` 已由 #3602 收敛为 `computeDamageBreakdown`（`computeDamageRefund` 仅为薄包装），D3/R3/R5 按当前调用链修订；同时补齐 `wechatpay_prepay.go` 对 `loadDamagePayment` 错误传播的调用点。
  5. D1–D3/D6 范围不变：`ComputeRefundSpec` 错误即零值结果 + 限额不变量、`SettlementCalculator.Calculate` 限额补齐、`computeSettlement` 改 `(settlementResult, error)` 并删除 legacy 回退、全部生产入口 fail-closed、证据 runner 与守恒/限额不变量验证。

## Dependencies

- #3578

## 现状核对（只读，baseline `origin/develop` @ `6837bfdd7`；行号开工后复核）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | `ComputeRefundSpec` 在守恒失败时先填充 `out`，再 `return out, ErrSettlementInvariantViolation`（返回部分结果）；非法输入/溢出路径返回零值但无统一“错误即零结果”保证 | `backend/services/settlement_refund_spec.go:89-184`（结果赋值在 135-164，守恒检查在 166-183） |
| 2 | `ComputeRefundSpec` 未显式校验限额不变量：现金退款 ≤ 实收现金、退款合计（现金毛额 + 乐币退还面值）≤ 实付总额（现金实收 + 乐币已用面值） | `backend/services/settlement_refund_spec.go:89-184` 仅有守恒式 `left==right` |
| 3 | `SettlementCalculator.Calculate` 对输入/溢出/守恒失败返回 `nil, err`（已有 fail-closed 形态），但只检查守恒式，未显式校验现金退款/退款合计限额不变量 | `backend/services/settlement_calculator.go:201-352`；`checkSettlementInvariant` 在 `:457-490` |
| 4 | `computeSettlement` 在 `specErr != nil` 时仅 `log.Printf` 后继续，并用零值/部分 `spec` 计算 `netCash` / `cashRefundableGross` / `payableShortfallGross`（err 分支外读取 `spec` 字段），随后仅 `specErr == nil` 时覆盖对外字段 → fail-open 混用旧字段与部分 spec 字段 | `backend/handlers/user_settlement.go:827-1700`（specErr 与 log 在 `:1373-1391`，部分字段读取在 `:1392-1395`，对外字段覆盖在 `:1396-1402`） |
| 5 | `giftCapForBreakdown` 在 spec 失败时回退旧 `a1`，`cashBasis` 在 spec 失败时回退旧 `RentPayable` → 同一 breakdown 同时含 spec 与 legacy 口径（1.85 混账来源） | `backend/handlers/user_settlement.go:817-821,1628,1663-1669` |
| 6 | 结算写库/退款路径在 `computeSettlement` 无 error 签名时直接继续：`CalculateSettlement` 写 preview audit；`ConfirmSettlement` 建 settlement 并恢复乐币/发退款/补缴；`executeRefund` 建 settlement、恢复乐币、建补缴记录并调 `initiateCashRefund` | `backend/handlers/user_settlement.go:71,197,434`（`CalculateSettlement` / `ConfirmSettlement` / `executeRefund`） |
| 7 | 其他 `computeSettlement` 生产调用方：`buildFeeDetail`（`GetOrder`）、`ReturnOrder` preview、`loadShortfallPayment`、`computeDamageBreakdown`（供 `buildDamagePanelData` / `AgreeDamage` / `loadDamagePayment` / prepay 服务端定价）；`notification.go` 经 `buildDamagePanelData` 间接受影响 | `backend/handlers/order.go:383-413,1196`；`backend/handlers/payment_calculate.go:306-329,440-456`；`backend/handlers/damage_refund.go:31-93`；`backend/handlers/appeal.go:658-665`；`backend/handlers/notification.go:165`；`backend/handlers/wechatpay_prepay.go:332-341,880-895` |
| 8 | `executeRefund` 的异步/回调调用方已检查 error 且不在 err 分支使用结果（`appeal.go:382,413,791`；`warehouse.go:776`；`wechatpay_callback.go:446`）；`StaffRefundOrder` 对 error 返回 HTTP 500（`user_settlement.go:2009`） | `backend/handlers/user_settlement.go:2009-2022` |
| 9 | 截图测试单参数（#3578 冻结）：租金 5 分 + 押金 100 分 + 物流 10 分 + 乐币 100 分（1 点）+ 现金 5 分 + `pay_ratio=1`；handler 侧 `deriveRefundSpecInput` 推演得到 `RentCashPaidNetCents=0`、`DepositCashCollectedNetCents=5`、`DepositHeldCents=100`、`OtherFeeCents=10`、`CashPaidNetCents=5`，`ComputeRefundSpec` 守恒 `left=185` / `right=90`（1.85 元混账）；当前 fail-open 路径会把部分值 `NetCashCents=85`、`ConservationLeftCents=185` 混入 breakdown | `backend/services/gift_point_policy_3578_test.go:11-25`（截图参数）；`backend/handlers/user_settlement.go:750-815` 推演；`backend/services/settlement_refund_spec.go:135-183` |
| 10 | 既有测试固化旧 fail-open 形态：`conservation_mismatch_is_error` 在报错后仍断言 `got.ConservationOK==false` 且 `got.ConservationLeftCents != got.ConservationRightCents`（即断言返回了部分结果）；本单按 fail-closed 翻转该断言 | `backend/services/settlement_refund_spec_test.go:288-315` |
| 11 | 现有 `SettlementCalculator` 测试仅断言 error，不校验 error 时返回 `nil` 与 limit 负例；既有 `ComputeRefundSpec` 合法样本（T23/2339/边界/200 组随机守恒）必须继续通过 | `backend/services/settlement_calculator_2359_test.go:209-283`；`backend/services/settlement_refund_spec_test.go:15-286` |
| 12 | #3578 实际守卫基线存在：`backend/handlers/gift_points_policy.go`（`giftPointsAllowedOrderType` / `orderRentBaseCents` / `resolvePrepayGiftBaseCents`）及对应测试；旧 guard/allowlist/contract 文档均不存在；当前仓库无共享截图 fixture 文件（需本单 D4 新建） | `git ls-tree -r --name-only origin/develop \| grep -E 'gift.points\\.go\|gift_point.*3578\|gift-points-guard\|gift-points-contract'`；`backend/handlers/gift_points_policy.go:1-71` |
| 13 | 测试夹具现状：`computeSettlement` 在 19 个 `backend/handlers/*_test.go` 有 67 处直接调用；`buildDamagePanelData` / `loadDamagePayment` / `computeDamageBreakdown` / `computeDamageRefund` 另有 4 个测试文件直接调用，需机械适配 error 返回 | `git grep -n 'computeSettlement(' -- 'backend/handlers/*_test.go'`；`git grep -n -E 'computeDamageRefund\|computeDamageBreakdown\|buildDamagePanelData\|loadDamagePayment' -- backend/handlers/*_test.go` |

## 变更设计（实现前锁定）

### D1 纯函数层 fail-closed：`ComputeRefundSpec` 错误即零结果 + 限额不变量

- `backend/services/settlement_refund_spec.go`：
  - 所有错误出口（输入校验、cap、点数换算、`pointsCash > R_after_coupon`、加减/求和溢出、守恒/限额失败）统一返回 `RefundSpec{}, err`（**零值结果，禁止返回部分字段**；保留 `errors.Is` 分类 `ErrSettlementInvalidInput` / `ErrSettlementOverflow` / `ErrSettlementInvariantViolation`）。
  - 在填充 `out` 后、返回前增加限额校验（使用 `sumInt64` 检查溢出）：
    1. `out.CashRefundableCents <= in.CashPaidNetCents`（现金退款 ≤ 实收现金净额）；
    2. `out.CashRefundableCents + StoredCentsFromPoints(out.PRefundPoints) <= in.CashPaidNetCents + StoredCentsFromPoints(in.PUsedPoints)`（退款合计 ≤ 实付总额）；
    违反任一 → 返回 `RefundSpec{}, fmt.Errorf("%w: ...", ErrSettlementInvariantViolation, ...)`（不得返回 `out`）。
  - 守恒校验失败同样返回 `RefundSpec{}`（不保留 `ConservationLeftCents` / `ConservationRightCents` / `ConservationOK=false` 的部分结构与诊断值），诊断信息只放 error 文本/日志。
  - 成功路径保持现有 T23/#2339/边界/200 组随机样本的全部字段与 `ConservationOK=true` 不变。
  - 注释同步：删除“同时返回 ConservationOK=false 的结果”旧说明，改为“任何失败返回零值结果，调用方不得消费部分字段”。

### D2 纯函数层限额补齐：`SettlementCalculator.Calculate`

- `backend/services/settlement_calculator.go`：
  - 新增 `checkSettlementLimits(res *SettlementResult, in SettlementInput) error`，在 `Calculate` 汇总后调用：
    1. `res.CashRefundableCents <= in.CashPaidCents`；
    2. `res.CashRefundableCents + StoredCentsFromPoints(res.GiftPointsRefunded) <= in.CashPaidCents + StoredCentsFromPoints(res.GiftPointsUsed)`（`sumInt64` 防溢出）；
    违反 → `return nil, fmt.Errorf("%w: ...", ErrSettlementInvariantViolation, ...)`（保持已返回 `nil` 的强 fail-closed 形态）。
  - 现有 `ErrSettlementInvalidInput` / `ErrSettlementOverflow` / `ErrSettlementInvariantViolation` 行为与 T1–T10/T23–T26 期望值不变。

### D3 `computeSettlement` 改为 error 返回、删除全部 legacy 回退、生产入口 fail-closed

- `backend/handlers/user_settlement.go`：
  - 签名改为 `func computeSettlement(order models.Order, db *gorm.DB) (settlementResult, error)`。
  - `deriveRefundSpecInput` 或 `services.ComputeRefundSpec` 失败时立即 `return settlementResult{}, fmt.Errorf("compute settlement order %s: %w", order.ID, err)`：不写日志后继续、不读取任何 `spec` 部分字段、不生成 `Breakdown`、不使用旧 `a1`/旧 `cashBasis`。
  - 删除 `giftCapForBreakdown`（成功路径直接使用 `spec.PCapPoints`）；`breakdown["net_cash"]` / `cash_refundable_gross` / `payable_shortfall_gross` / `gift_cap` / `cashBasis` 等全部只在 `spec` 成功后计算；`spec` 是唯一成功路径，删除 `specErr != nil` 分支和回退旧字段的代码。
  - 成功路径对外字段保持 #2424 Phase B 语义（`TotalRefund = p_refund 面值 + 现金毛额`、`CashRefundable` 为毛额、`NetCash` 为净额、`gift_points_refunded` 为退点）。
- 生产入口 fail-closed（全部在任何结算/退款/audit 写库前返回错误，不返回部分字段）：
  - `CalculateSettlement`（`user_settlement.go:60`）：`result, err := computeSettlement`；err → HTTP 500 `code=50000` 固定错误消息，不调用 `recordSettlementCalculation`，不返回 breakdown。
  - `ConfirmSettlement`（`:180`）：在 `db.Begin()` 与任何 `tx.Create(&settlement)` / `RestorePointsByTransaction` / 补缴记录 / `initiateCashRefund` 之前检查 error，err 直接 500 返回（订单状态查询/既有 settlement 检查保持现状）。
  - `executeRefund`（`:393`）：fresh 计算分支检查 error，err 立即 `return nil, err`，发生在 `tx.Create(settlement)`、乐币恢复、补缴记录、现金退款之前；已有 settlement 幂等分支保持原行为。
  - `StaffRefundOrder` 已对 `executeRefund` error 返回 500/50000，无需修改；`appeal.go`/`warehouse.go`/`wechatpay_callback.go` 调用 `executeRefund` 的既有 err 分支保持，不在 err 分支使用返回结果，且 executeRefund 在写入前返回 err → 不产生 `settlements` / `order_refund_records` / 补缴记录 / 退款调用。
- 其他调用方 fail-closed 传播（按当前 #3602 基线）：
  - `order.go`：
    - `buildFeeDetail` 改为 `(map[string]interface{}, error)`；`computeSettlement` err → 返回 `nil, err`；`GetOrder` 在组装响应前处理 err → HTTP 500 `code=50000`（不返回半截 `fee_detail`）。
    - `buildDamagePanelData` 改为 `(map[string]interface{}, error)`；`computeDamageBreakdown` err → 返回 `nil, err`；`GetOrder` 与 `notification.go` `GetNotificationDetail` 处理 err → HTTP 500 `code=50000`（不返回半截 `damage`/无部分响应）。
    - `ReturnOrder` 的 `settlement_preview` 改为先 `result, err := computeSettlement`；err → HTTP 500 `code=50000` 且响应不含 `settlement_preview` 字段（不在 error 时返回半截 preview）。
  - `damage_refund.go`：
    - `computeDamageBreakdown` 改为 `(damageBreakdown, error)`；`computeSettlement` err → 返回零值 `damageBreakdown{}, err`（不继续用零值 sr 算 due/paid/refund）。
    - `computeDamageRefund` 改为 `(refund, actualRent, paidTotal float64, err error)`，err 时返回零值+err（仅测试使用，薄包装不另写公式）。
  - `appeal.go` `AgreeDamage`：`computeDamageBreakdown` 失败时在保存 `damageReport` / 修改订单状态 / 写通知 / 调用 `executeRefund` 之前返回 HTTP 500 `code=50000`（不产生结算/退款）。
  - `payment_calculate.go`：
    - `loadDamagePayment` 改为返回 `error`；`computeDamageBreakdown` err → 返回 err，不写 `resp.Amount`/`Details`。`CalculatePayment` case `"damage"` 在 err 时返回 HTTP 500 `code=50000`（不返回部分 `Details`）；`resolvePrepayGrossCents` 与 `wechatpay_prepay.go` 调用点将 err 转为非空错误消息，走既有 40002/40900 拒绝分支，不创建支付记录。
    - `loadShortfallPayment` 在 `computeSettlement` err 时返回非空错误消息（`"结算计算失败，请稍后重试"` 或既有用户可见文案），`CalculatePayment` 走既有 40002 分支，不返回 `Amount:0`/半截 Details；`wechatpay_prepay.go` 调用点同样处理 msg。
  - `wechatpay_prepay.go`：`resolvePrepayGrossCents` 的 `damage` / `payment_shortfall` loader 处理 error（返回明确错误消息）；`PrepayOrder` 对 `resolvePrepayGrossCents` 返回的错误继续走既有拒绝分支，不落 `order_payment_records`。
  - `notification.go` `GetNotificationDetail`：`buildDamagePanelData` err → HTTP 500 `code=50000`（不返回部分 ref/damage）。
- 机械更新全部 `computeSettlement` 现有测试调用点为 `result, err := computeSettlement(...)` + `require.NoError(t, err)`（不改断言业务期望，只适配 error 返回；若发现旧测试夹具本身违反守恒/限额，必须在 Work Summary 说明夹具缺陷并在保持不等弱验收的前提下修正夹具）；同时机械适配 `computeDamageRefund` / `buildDamagePanelData` / `loadDamagePayment` / `computeDamageBreakdown` 的测试调用点。
- 不修改 `backend/handlers/gift_points_policy.go` 与 #3578 已收敛的支付入口守卫（#3582 范围）；本单只处理结算/退款链路的 fail-closed 与 error 传播。

### D4 共享 fixture 锁定截图单与 1.85 混账消除（本单新建并拥有）

- **归属**：#3578 Rev4 未交付共享 fixture，本单新建 `backend/testutil/gift_point_contract_fixture.go`（`package testutil`）作为唯一共享基线；`backend/services/settlement_failclosed_3583_test.go` 与 `backend/handlers/settlement_failclosed_3583_test.go` 必须消费它，不得各自复制截图参数常量。
- **符号与字段（锁定）**：
  ```go
  type GiftPointScreenshotParams struct {
      RentCents     int64 // 5
      DepositCents  int64 // 100
      ShippingCents int64 // 10
      GiftPoints    int64 // 1 (1 点 = 100 分)
      RatioNum      int64 // 1
      RatioDen      int64 // 1
  }
  func GiftPointScreenshotFixture() GiftPointScreenshotParams
  func (f GiftPointScreenshotParams) ValidRefundSpecInput() services.RefundSpecInput
  ```
  `ValidRefundSpecInput()` 返回截图参数的合法结算输入：`RAfterCouponCents=5`、`PUsedPoints=1`、`RentCashPaidNetCents=5`、`DepositCashCollectedNetCents=0`、`DepositHeldCents=0`、`OtherFeeCents=10`、`CashPaidNetCents=5`、`RatioNum=1`、`RatioDen=1`。
- `backend/services/settlement_failclosed_3583_test.go`（`package services`）：
  - `TestComputeRefundSpecFailClosed3583`（R1）：非法输入、守恒破坏、现金退款限额破坏（如 `DepositHeldCents=1000`、`CashPaidNetCents=0`）、退款合计限额破坏（如 `PUsedPoints=100`、`RatioNum=0`、`DepositHeldCents=100`、`CashPaidNetCents=0`）均返回 `RefundSpec{}`（所有字段零值）+ 对应 `errors.Is` 分类；T23 合法输入保持 `PCapPoints=750`、`PRefundPoints=150`、`NetCashCents=35000`、`ConservationOK=true`；统计所有失败路径返回非零部分字段的次数（期望 0）。
  - `TestSettlementCalculatorFailClosed3583`（R2）：输入非法、守恒破坏、现金限额破坏、退款合计限额破坏均返回 `nil` result + 对应 error；合法 T23 夹具通过且新增限额成立（`CashRefundable <= CashPaid`、`CashRefundable + StoredCentsFromPoints(GiftPointsRefunded) <= CashPaid + StoredCentsFromPoints(GiftPointsUsed)`）。
  - `TestGiftPointScreenshotFixture3583`（R2）：断言 `GiftPointScreenshotFixture()` 字段严格等于 5/100/10/1/1/1；调用 `services.ComputeRefundSpec(fx.ValidRefundSpecInput())` 断言 `PCapPoints=0`、`PRefundPoints=1`、`PayableShortfallCents=10`、`CashRefundableCents=0`、`ConservationOK=true`；遍历/序列化结果确认**不存在 185 分 / 1.85 元混账值**（所有整数字段 !=185，JSON 文本不含 `"185"` / `"1.85"`）。
- `backend/handlers/settlement_failclosed_3583_test.go`（`package handlers`，`testfixtures.SetupTestDB` + `setupTestRouter` + `SeedOrderParents` + `testutil.SetDB`）：
  - 用共享 fixture 字段构造截图单形状订单：租金 5 分（`PricingBreakdown` 使实际租期折后租金=5 分）、押金 100 分、物流 10 分、`GiftPointsUsed=100`（1 点）、`CashPaid=5` 分、`PointsPolicySnapshot={"pay_ratio":1}`；断言 `deriveRefundSpecInput` 产出守恒失败的输入（`RentCashPaidNetCents=0`、`DepositHeldCents=100`、`CashPaidNetCents=5`、`OtherFeeCents=10`、`PUsedPoints=1`）。
  - `TestSettlementFailClosed3583`（R3）：
    - `computeSettlement(order, db)` 返回 error 且返回零值 `settlementResult{}`（`Breakdown == nil`，无部分字段，无 185/1.85）；
    - `executeRefund(db, order)` 返回 error 且结果 nil，断言 DB `settlements` 行数 0、`order_refund_records` 行数 0、`order_payment_records(order_type=payment_shortfall)` 行数 0、该订单 `points_transactions` 行数增量为 0、订单状态/`deposit_refunded` 未改；
    - `ConfirmSettlement` HTTP 响应非 200 且 `settlements` 行数 0；
    - `CalculateSettlement` HTTP 响应非 200 且 `settlement_calculations` 行数 0、响应体不含 `net_cash`/`breakdown` 结算字段。
  - 断言测试 stdout 输出 R3 合同 token（见 Evidence Contract），供 `verify-3583.sh r3` 采集。
- 既有断言翻转（语义变更）：`backend/services/settlement_refund_spec_test.go:288-315` `conservation_mismatch_is_error` 改为断言 `got == RefundSpec{}`（零值结果）且 `errors.Is(err, ErrSettlementInvariantViolation)`；删除“返回部分 left/right 用于诊断”的断言。

### D5 #3578 运行时守卫回归与 allowlist N/A

- 本单完成 `status:seed done` 前置核对：`scripts/gift-points-guard.sh` / `scripts/gift-points-guard-allowlist.txt` / `docs/cases/gift-points-contract.md` 均不存在（#3578 Rev4 废弃），**不得创建或恢复**；Issue 正文「完成时清除 allowlist 对应条目」在本基线为 N/A，R4 以 token `ALLOWLIST_3583_N_A=1` + `LEGACY_GUARD_ABSENT=1` 记录该事实。
- R4 运行 #3578 实际守卫测试作为回归（不修改 #3578 文件）：
  - `cd backend && go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1`（`backend/handlers/gift_points_policy_3578_test.go`）；
  - `cd backend && go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1`（`backend/services/gift_point_policy_3578_test.go`）。
- 若 #3582 在开工前/期间合入并改变 #3578 测试期望（如整点 cap 50→0），本单只按开工时 `origin/develop` 实际测试结果执行并在 Work Summary 记录（不得修改 #3578/#3582 文件来迁就本单）；若 #3578 守卫文件缺失或行为与冻结口径冲突 → 按 `root_cause: plan_stale` 回 Architect，不猜测、不修改 #3578 产物。

### D6 证据 runner `scripts/verify-3583.sh`

- 新增标准 runner（`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3583`，末行 `verify_lib_finish 3583`），支持 `r1`–`r5` 与 `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；禁 `...`、禁 `tmp/` 产物；产物在 fix commit 后干净工作树生成（`dirty=false`）。
  - `r1`：`cd backend && go test ./services -run '^TestComputeRefundSpecFailClosed3583$' -count=1 -v`；采集 `REFUND_SPEC_*` token；产物 `docs/evidence/3583/R1-refund-spec-failclosed.txt`。
  - `r2`：`cd backend && go test ./services -run '^(TestSettlementCalculatorFailClosed3583|TestGiftPointScreenshotFixture3583)$' -count=1 -v`；采集 `CALC_*` + `SCREENSHOT_*` token；产物 `docs/evidence/3583/R2-calculator-limits.txt`。
  - `r3`：`cd backend && go test ./handlers -run '^TestSettlementFailClosed3583$' -count=1 -v`；采集 `PROD_*` token；产物 `docs/evidence/3583/R3-handler-failclosed.txt`。
  - `r4`：静态核对 + #3578 守卫回归：`git grep` 核对 `backend/handlers/user_settlement.go` 无 `giftCapForBreakdown` / `refund spec skipped` / `specErr`；核对全部非测试 `computeSettlement(` 调用点均以 `, err :=` / `, err =` 接收 error；核对旧 guard/allowlist/contract 文件不存在且 #3578 守卫文件存在；经 heavy-run 运行 `cd backend && go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1` 与 `cd backend && go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1`；采集 `COMPUTE_SETTLEMENT_*` / `GIFT_3578_GUARD_*` / `LEGACY_GUARD_ABSENT` / `ALLOWLIST_3583_N_A` token；产物 `docs/evidence/3583/R4-guard-callers-static.txt`。
  - `r5`：经 heavy-run 运行 `cd backend && go build ./...`、`cd backend && go test ./services -run '^(TestComputeRefundSpec|TestSettlementCalculator|TestGiftPointScreenshotFixture3583)' -count=1`、`cd backend && go test ./handlers -run '^(TestSettlementFailClosed3583|TestSettlementSpecPreview_2424|TestSettlementSpecSwitch_2424|TestExecuteRefundNet_2424|TestComputeSettlement_DisputeIsolation_3291|TestDamageShortfall3602_SingleSource|TestDamageReceipt3602_DepositBreakdown|TestDamagePrepay3602_ServerPriced|TestAgreeDamage_CustomerNoTenant|TestLoadDamagePayment_IdCompat|TestDamagePhotos3617_CustomerPanelScopedToOrder)' -count=1`；采集 `GO_BUILD_EXIT` / `SERVICES_TARGETED_TESTS_EXIT` / `HANDLERS_TARGETED_TESTS_EXIT`；产物 `docs/evidence/3583/R5-build-regression.txt`。
- `verify_lib_finish 3583` 对账失败必须使 `RESULT: FAIL`；基础设施缺失（go/heavy-run/docs 缺失）exit 2，不得当 PASS；runner 自检输出不得出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 自检结论。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `ComputeRefundSpec` 任何校验失败返回零值结果 + 限额不变量负例 | `backend/services/settlement_refund_spec.go`、`backend/services/settlement_refund_spec_test.go`、`backend/services/settlement_failclosed_3583_test.go` | `bash scripts/verify-3583.sh r1`（`cd backend && go test ./services -run '^TestComputeRefundSpecFailClosed3583$' -count=1 -v`） | 非法输入 / 守恒破坏 / 现金退款限额破坏 / 退款合计限额破坏 / 合法 T23 对照 | backend（Go services 包） | error 时结果为 `RefundSpec{}`（所有字段零值，无部分字段）；三类错误分别 `ErrSettlementInvalidInput` / `ErrSettlementInvariantViolation`；T23 合法输入保持原有字段且守恒通过；`REFUND_SPEC_PARTIAL_FIELDS=0` | `docs/evidence/3583/R1-refund-spec-failclosed.txt`（R1） |
| R2 `SettlementCalculator` fail-closed + 限额不变量 + 共享截图 fixture 合法输入无 1.85 混账 | `backend/services/settlement_calculator.go`、`backend/testutil/gift_point_contract_fixture.go`、`backend/services/settlement_failclosed_3583_test.go` | `bash scripts/verify-3583.sh r2`（`cd backend && go test ./services -run '^(TestSettlementCalculatorFailClosed3583\|TestGiftPointScreenshotFixture3583)$' -count=1 -v`） | 输入非法/守恒破坏/限额破坏 → nil result+err；截图 fixture 合法输入；T23 合法输入 | backend（Go services 包 + 本单共享 fixture） | 四类失败均返回 `nil, error`；T23 通过且限额成立；截图 fixture 字段匹配且 `PCapPoints=0`/`PRefundPoints=1`/`PayableShortfallCents=10`/`CashRefundableCents=0`/`ConservationOK=true`；任何结果不含 185 分/1.85 混账 | `docs/evidence/3583/R2-calculator-limits.txt`（R2） |
| R3 `computeSettlement`/`executeRefund`/`ConfirmSettlement`/`CalculateSettlement` 生产入口 fail-closed：零写库、零退款、零部分响应 | `backend/handlers/user_settlement.go`、`backend/testutil/gift_point_contract_fixture.go`、`backend/handlers/settlement_failclosed_3583_test.go` | `bash scripts/verify-3583.sh r3`（`cd backend && go test ./handlers -run '^TestSettlementFailClosed3583$' -count=1 -v`） | 截图单形状订单 + 不一致押金/现金 → `computeSettlement`/`executeRefund`/handler 入口 | backend（Go handlers 包 + DB 夹具） | `computeSettlement` 返回 error + 零值结果；`executeRefund` 返回 error 且 `settlements`/`order_refund_records`/`payment_shortfall` 均 0 行、points_transactions 增量为 0、无退款调用；`ConfirmSettlement`/`CalculateSettlement` 非 200 且无结算/audit 行；结果/响应无 185/1.85 | `docs/evidence/3583/R3-handler-failclosed.txt`（R3） |
| R4 调用点静态核对 + #3578 运行时守卫回归 + allowlist N/A/旧产物缺失 | `backend/handlers/user_settlement.go`、`backend/handlers/gift_points_policy.go`、`backend/handlers/gift_points_policy_3578_test.go`、`backend/services/gift_point_policy_3578_test.go` | `bash scripts/verify-3583.sh r4`（静态 grep + `cd backend && go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1` + `cd backend && go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1`） | 仓库基线（#3578 已合入）+ 本单修复后的 user_settlement 调用点 | scripts/backend（bash + 定向 Go 回归） | 无 `specErr`/`giftCapForBreakdown`/`refund spec skipped` legacy 回退；全部非测试 `computeSettlement` 调用点接收 error；#3578 守卫测试 exit 0；旧 guard/allowlist/contract 不存在（allowlist 清理 N/A） | `docs/evidence/3583/R4-guard-callers-static.txt`（R4） |
| R5 Go 编译 + 定向服务/处理器回归（含 error 签名适配与定损/预览链路） | `backend/services/settlement_refund_spec.go`、`backend/services/settlement_calculator.go`、`backend/handlers/user_settlement.go`、`backend/handlers/order.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/damage_refund.go`、`backend/handlers/appeal.go`、`backend/handlers/notification.go`、`backend/handlers/wechatpay_prepay.go` | `bash scripts/verify-3583.sh r5`（`cd backend && go build ./...` + 两条 `go test -run` 定向回归） | fix commit 后干净工作树 | backend（Go build + targeted tests） | `GO_BUILD_EXIT=0`；服务层定向测试 exit 0；处理器层定向回归 exit 0 | `docs/evidence/3583/R5-build-regression.txt`（R5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `RefundSpecInput` 非法（负值/ratio_den=0）、守恒破坏（CashPaidNet 与租金+押金不一致）、现金退款限额破坏、退款合计限额破坏；合法 T23 输入 | `bash scripts/verify-3583.sh r1`（内部 `go test ./services -run '^TestComputeRefundSpecFailClosed3583$'`） | `docs/evidence/3583/R1-refund-spec-failclosed.txt` |
| R2 | 四类错误 `SettlementInput`（输入非法/守恒破坏/现金限额破坏/退款合计限额破坏）+ 合法 T23 + `testutil.GiftPointScreenshotFixture()`（租金 5 分/押金 100 分/物流 10 分/乐币 1 点/ratio=1/1） | `bash scripts/verify-3583.sh r2`（内部 `go test ./services -run '^(TestSettlementCalculatorFailClosed3583\|TestGiftPointScreenshotFixture3583)$'`） | `docs/evidence/3583/R2-calculator-limits.txt` |
| R3 | handler DB 夹具：用共享 fixture 构造截图单形状订单（租金 5 分/押金 100 分/物流 10 分/乐币 1 点/现金 5 分/`pay_ratio=1`），`deriveRefundSpecInput` 进入守恒失败 | `bash scripts/verify-3583.sh r3`（内部 `go test ./handlers -run '^TestSettlementFailClosed3583$'`，真实 handler/DB） | `docs/evidence/3583/R3-handler-failclosed.txt` |
| R4 | #3578 已合入 guard 文件 + 本单修复后的 `user_settlement.go` 调用点 + 旧 guard/allowlist/contract 缺失基线 | `bash scripts/verify-3583.sh r4`（静态 grep + #3578 guard 定向回归） | `docs/evidence/3583/R4-guard-callers-static.txt` |
| R5 | backend 模块 HEAD（fix commit 后、dirty=false） | `bash scripts/verify-3583.sh r5`（内部 `cd backend && go build ./...` + 定向 `go test -run`） | `docs/evidence/3583/R5-build-regression.txt` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance`；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner 自检输出不得出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论。
- ID set：R1 `{REFUND_SPEC_INVALID_ZERO, REFUND_SPEC_CONSERVATION_ZERO, REFUND_SPEC_CASH_LIMIT_ERROR, REFUND_SPEC_TOTAL_LIMIT_ERROR, REFUND_SPEC_VALID_OK, REFUND_SPEC_PARTIAL_FIELDS}`；R2 `{CALC_INPUT_ERROR_NIL, CALC_CONSERVATION_ERROR_NIL, CALC_CASH_LIMIT_ERROR_NIL, CALC_TOTAL_LIMIT_ERROR_NIL, CALC_VALID_T23_OK, CALC_LIMIT_INVARIANT_OK, SCREENSHOT_FIXTURE_MATCH, SCREENSHOT_SPEC_CAP_POINTS, SCREENSHOT_SPEC_P_REFUND, SCREENSHOT_SPEC_PAYABLE_SHORTFALL, SCREENSHOT_SPEC_CASH_REFUNDABLE, SCREENSHOT_SPEC_CONSERVATION_OK}`；R3 `{PROD_SETTLEMENT_ERROR_RETURNED, PROD_SETTLEMENT_PARTIAL_FIELDS, PROD_EXECUTE_REFUND_SETTLEMENT_ROWS, PROD_EXECUTE_REFUND_REFUND_ROWS, PROD_EXECUTE_REFUND_SHORTFALL_ROWS, PROD_EXECUTE_REFUND_POINT_TX_DELTA, PROD_CONFIRM_HTTP_BLOCKED, PROD_CALCULATE_HTTP_BLOCKED, PROD_PARTIAL_185_PRESENT}`；R4 `{COMPUTE_SETTLEMENT_NO_LEGACY_FALLBACK, COMPUTE_SETTLEMENT_CALLERS_CHECKED, GIFT_3578_GUARD_FILES_PRESENT, GIFT_3578_GUARD_HANDLERS_EXIT, GIFT_3578_GUARD_SERVICES_EXIT, LEGACY_GUARD_ABSENT, ALLOWLIST_3583_N_A}`；R5 `{GO_BUILD_EXIT, SERVICES_TARGETED_TESTS_EXIT, HANDLERS_TARGETED_TESTS_EXIT}`。
- language：token 行由 Go 测试 stdout / verify runner 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1 前五项=1、`REFUND_SPEC_PARTIAL_FIELDS=0`；R2 四个 CALC error token=1、`CALC_VALID_T23_OK=1`、`CALC_LIMIT_INVARIANT_OK=1`、`SCREENSHOT_FIXTURE_MATCH=1`、`SCREENSHOT_SPEC_CAP_POINTS=0`、`SCREENSHOT_SPEC_P_REFUND=1`、`SCREENSHOT_SPEC_PAYABLE_SHORTFALL=10`、`SCREENSHOT_SPEC_CASH_REFUNDABLE=0`、`SCREENSHOT_SPEC_CONSERVATION_OK=1`；R3 `PROD_SETTLEMENT_ERROR_RETURNED=1`、`PROD_SETTLEMENT_PARTIAL_FIELDS=0`、`PROD_EXECUTE_REFUND_SETTLEMENT_ROWS=0`、`PROD_EXECUTE_REFUND_REFUND_ROWS=0`、`PROD_EXECUTE_REFUND_SHORTFALL_ROWS=0`、`PROD_EXECUTE_REFUND_POINT_TX_DELTA=0`、`PROD_CONFIRM_HTTP_BLOCKED=1`、`PROD_CALCULATE_HTTP_BLOCKED=1`、`PROD_PARTIAL_185_PRESENT=0`；R4 `COMPUTE_SETTLEMENT_NO_LEGACY_FALLBACK=1`、`COMPUTE_SETTLEMENT_CALLERS_CHECKED=1`、`GIFT_3578_GUARD_FILES_PRESENT=1`、`GIFT_3578_GUARD_HANDLERS_EXIT=0`、`GIFT_3578_GUARD_SERVICES_EXIT=0`、`LEGACY_GUARD_ABSENT=1`、`ALLOWLIST_3583_N_A=1`；R5 三个 exit=0。
- provenance：全部产物在 fix commit 之后的干净工作树生成（`dirty=false`；`docs/evidence/3583` 与 `tmp` 再生成不计）。
- negative：任一 `ComputeRefundSpec`/`SettlementCalculator` 失败仍返回非零部分字段 → R1/R2 FAIL；任一 handler 入口失败仍落库/退款/返回部分字段或出现 185/1.85 → R3 FAIL；任何 `computeSettlement` 调用点仍忽略 error、或 legacy 回退残留、或 #3578 守卫回归失败 → R4 FAIL；R5 任一 exit 非 0 → FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3583.sh r1` | `docs/evidence/3583/R1-refund-spec-failclosed.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REFUND_SPEC_INVALID_ZERO=1` `REFUND_SPEC_CONSERVATION_ZERO=1` `REFUND_SPEC_CASH_LIMIT_ERROR=1` `REFUND_SPEC_TOTAL_LIMIT_ERROR=1` `REFUND_SPEC_VALID_OK=1` `REFUND_SPEC_PARTIAL_FIELDS=0` | 同左 | 任一失败路径返回非零部分字段 → `REFUND_SPEC_PARTIAL_FIELDS=1` 或对应 token=0；合法 T23/2339 回归失败 → `REFUND_SPEC_VALID_OK=0` | dev |
| R2 | `bash scripts/verify-3583.sh r2` | `docs/evidence/3583/R2-calculator-limits.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CALC_INPUT_ERROR_NIL=1` `CALC_CONSERVATION_ERROR_NIL=1` `CALC_CASH_LIMIT_ERROR_NIL=1` `CALC_TOTAL_LIMIT_ERROR_NIL=1` `CALC_VALID_T23_OK=1` `CALC_LIMIT_INVARIANT_OK=1` `SCREENSHOT_FIXTURE_MATCH=1` `SCREENSHOT_SPEC_CAP_POINTS=0` `SCREENSHOT_SPEC_P_REFUND=1` `SCREENSHOT_SPEC_PAYABLE_SHORTFALL=10` `SCREENSHOT_SPEC_CASH_REFUNDABLE=0` `SCREENSHOT_SPEC_CONSERVATION_OK=1` | 同左 | 任一错误返回非 nil result → `*_ERROR_NIL=0`；T23/限额回归破坏 → `CALC_VALID_T23_OK=0` / `CALC_LIMIT_INVARIANT_OK=0`；截图 fixture 参数/字段漂移 → `SCREENSHOT_FIXTURE_MATCH=0` 或对应 `SCREENSHOT_SPEC_*` 不符 | dev |
| R3 | `bash scripts/verify-3583.sh r3` | `docs/evidence/3583/R3-handler-failclosed.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PROD_SETTLEMENT_ERROR_RETURNED=1` `PROD_SETTLEMENT_PARTIAL_FIELDS=0` `PROD_EXECUTE_REFUND_SETTLEMENT_ROWS=0` `PROD_EXECUTE_REFUND_REFUND_ROWS=0` `PROD_EXECUTE_REFUND_SHORTFALL_ROWS=0` `PROD_EXECUTE_REFUND_POINT_TX_DELTA=0` `PROD_CONFIRM_HTTP_BLOCKED=1` `PROD_CALCULATE_HTTP_BLOCKED=1` `PROD_PARTIAL_185_PRESENT=0` | 同左 | 截图参数/字段漂移 → 对应 `SCREENSHOT_*`/derived 输入断言失败；结果/响应含 185 分或 1.85 → `PROD_PARTIAL_185_PRESENT=1`；任一入口仍落库/退款/建补缴/写审计/扣点数或返回部分字段 → 对应 PROD_* token 反向；`computeSettlement` 仍成功 → `PROD_SETTLEMENT_ERROR_RETURNED=0` | dev |
| R4 | `bash scripts/verify-3583.sh r4` | `docs/evidence/3583/R4-guard-callers-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`COMPUTE_SETTLEMENT_NO_LEGACY_FALLBACK=1` `COMPUTE_SETTLEMENT_CALLERS_CHECKED=1` `GIFT_3578_GUARD_FILES_PRESENT=1` `GIFT_3578_GUARD_HANDLERS_EXIT=0` `GIFT_3578_GUARD_SERVICES_EXIT=0` `LEGACY_GUARD_ABSENT=1` `ALLOWLIST_3583_N_A=1` | 同左 | 仍存在 `specErr`/`giftCapForBreakdown`/`refund spec skipped` → `COMPUTE_SETTLEMENT_NO_LEGACY_FALLBACK=0`；任一非测试 `computeSettlement` 调用点未接收 error → `COMPUTE_SETTLEMENT_CALLERS_CHECKED=0`；#3578 守卫测试失败 → 对应 exit 非 0；旧 guard/allowlist/contract 被创建 → `LEGACY_GUARD_ABSENT=0` / `ALLOWLIST_3583_N_A=0` | dev |
| R5 | `bash scripts/verify-3583.sh r5` | `docs/evidence/3583/R5-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `SERVICES_TARGETED_TESTS_EXIT=0` `HANDLERS_TARGETED_TESTS_EXIT=0` | 同左 | 任一编译/定向测试非 0 → 对应 token 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3583/R1-refund-spec-failclosed.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3583/R2-calculator-limits.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3583/R3-handler-failclosed.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3583/R4-guard-callers-static.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3583/R5-build-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 本 Issue 正文范围与验收要点；② #3578 正文冻结口径第 6 条（结算 fail-closed、守恒/限额不变量）与 #3578 Rev4 合入的文档/守卫（`docs/cases/settlement-refund-spec-v2.md`、`backend/handlers/gift_points_policy.go`）；③ 只读源码事实（见 §现状核对，baseline `origin/develop` @ `6837bfdd7`）；④ 本单 D4 新建的共享 fixture `backend/testutil/gift_point_contract_fixture.go`（符号/字段已在本计划锁定）；⑤ 无生产库/真实订单依赖（handler 认证/数据均本地测试 DB 夹具）。
- **差异核对（开工核对）**：`git grep -n -E 'computeSettlement\(|specErr|giftCapForBreakdown|ComputeRefundSpec\(|computeDamageBreakdown|loadDamagePayment|loadShortfallPayment' -- backend` 核对当前行号与调用点；`git ls-tree -r --name-only origin/develop` 确认旧 guard/allowlist/contract 不存在且 #3578 的 `gift_points_policy.go` + 两个 3578 测试存在；若 #3582 合入导致支付入口/测试行号变化，只按当前 `origin/develop` 实际符号/行为适配，不改其范围；不一致走 `plan_stale` 回 Architect。
- **损坏输入拒绝规则**：`ComputeRefundSpec` / `SettlementCalculator` 非法输入、溢出、守恒/限额失败 → error + 零值/nil 结果；`computeSettlement` 失败 → 不返回 `Breakdown`、不写任何结算/退款/audit/补缴记录、不发起退款；handler 失败 → 非 200 响应且无部分字段；共享 fixture 缺失/字段漂移 → R2/R3 FAIL（先按 `plan_stale` 回 Architect）；#3578 守卫缺失 → R4 FAIL/plan_stale；旧 guard/allowlist 缺失是预期（`LEGACY_GUARD_ABSENT=1`），不得创建。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3583/plan.md --checklist` 与 `--lint-plan`（由 work 在 heavy 侧，plan snapshot 刷新后）；`scripts/verify-3583.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3583` 收尾；`bash -n` 检查新增脚本；重命令（`go build ./...`、`go test`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 并传锁目录变量（`$LOCK_DIR`）。
- **静态扫描盲区**：D 设计中的核心修复是 Go 运行时 fail-closed 行为，静态 grep 仅覆盖已知 legacy 回退串与调用点 error 接收形态；运行时行为由 R1–R3 单元/Handler DB 测试覆盖；Handler 测试无法覆盖每个异步回调分支（`appeal.go`/`warehouse.go`/`wechatpay_callback.go`）的完整事务回滚，只保证 `executeRefund` 在写入前返回 error 且调用方不消费结果；如需真实异步链路 E2E 由后续验证；前端无改动。
- **核心文档一致性扫描**：本单不改 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、H5/weapp 差异文档；不改变产品口径，只实现既有守恒/限额/fail-closed 约束；无 `Core Update` 需要。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D-1 本单只做结算 fail-closed 与守恒/限额不变量及 1.85 混账消除；不修乐币 cap 基数/入口类型/整点（#3582）与退款展示/账本分账（#3584） | Architect（本单 Rev 2） | Issue 范围与 #3578 三单边界（#3582/#3583/#3584）；#3582 已 wip 独立计划，本单不与其并行改同一支付入口语义；本单的 allowlist 清理为 N/A（#3578 Rev4 废弃 allowlist） | 若审计要求修 #3582/#3584 范围 → 拒绝，归对应 follow-up；若要求重建旧 allowlist/guard → 拒绝（#3578 Rev4 已废弃） |
| D-2 `ComputeRefundSpec` 语义变更：任何错误返回零值 `RefundSpec{}`（不再返回 `ConservationOK=false` 的部分结果），翻转既有 `conservation_mismatch_is_error` 断言 | Architect（本单 Rev 2） | 本 Issue 正文「禁止使用部分结果…或返回部分字段」；#3578 冻结口径第 6 条；旧断言固化 fail-open（`settlement_refund_spec_test.go:288-315`） | 若审计要求保留部分结果诊断 → 以 Issue 正文为准拒绝，改用 error 文本/日志携带 left/right，不返回部分结构 |
| D-3 `computeSettlement` 改为 `(settlementResult, error)`，所有生产调用点必须显式处理 error；测试调用点机械适配；`computeDamageBreakdown` / `computeDamageRefund` / `buildDamagePanelData` / `buildFeeDetail` / `loadDamagePayment` 同步 error 返回（按 #3602 当前基线） | Architect（本单 Rev 2） | Go 编译器强制调用方处理 error，避免“新增调用方忘记检查”回归；Issue 要求任何失败不得落库/退款/返回部分字段；当前 `origin/develop` @ `6837bfdd7` 实际调用链（现状事实 7–8、13） | 若要求保留旧签名 → 拒绝（旧签名无法在类型系统上强制 fail-closed）；若发现当前基线已有额外调用点 → 开工按 `plan_stale` 回 Architect 补清单，不静默遗漏 |
| D-4 共享 fixture 由本单新建并拥有：`backend/testutil/gift_point_contract_fixture.go`，锁定符号 `GiftPointScreenshotParams` / `GiftPointScreenshotFixture()` / `ValidRefundSpecInput()`；R2/R3 必须消费，不得复制参数常量 | Architect（本单 Rev 2） | Issue「用 #3578 共享 fixture（截图测试单参数）」；#3578 实际产物无共享 fixture 文件（仅测试内联参数），截图参数基线取 `backend/services/gift_point_policy_3578_test.go:11-25`；#3582/#3584 计划未占用该路径/符号 | #3578 参数基线不一致 → `plan_stale` 回 Architect；若实现时在别处新建第二份 fixture 或复制参数 → R2/R3 FAIL/审计 REJECT |
| D-5 #3578 allowlist 清理在本基线为 N/A：旧 `scripts/gift-points-guard.sh` / `scripts/gift-points-guard-allowlist.txt` / `docs/cases/gift-points-contract.md` 已被 #3578 Rev4 废弃且不存在；不得创建/恢复/引用；R4 以 `LEGACY_GUARD_ABSENT=1` / `ALLOWLIST_3583_N_A=1` 记录，并回归 #3578 实际守卫测试 | Architect（本单 Rev 2） | #3578 Rev4 重置声明与 `origin/develop` 事实（现状事实 12）；Issue 正文「清除 allowlist」在 #3578 交付物形态变化后自动闭合 | 若审计要求清除/修改不存在的旧 allowlist 或要求改 #3578 守卫 → 拒绝（#3578 Rev4 已废弃）；若 #3578 守卫实际行为与冻结口径冲突 → `root_cause: plan_stale` 回 Architect |
| D-6 证据 runner `verify-3583.sh` 使用 `verify-lib.sh` provenance + contract-tokens 对账；R1–R5 产物只在 fix commit 后生成 | Architect（本单 Rev 2） | #3046 证据 runner 采用约束与 plan-lint P12/P14 | 缺 provenance/token 不符/产物 dirty → 证据不通过，重新生成 |
| D-7 本单不修改核心文档；`docs/spec/api/api.md` 与 `features.md` 的乐币口径冲突及文档修订归 #3582，#3584 的展示/账本分账不混入本单 | Architect（本单 Rev 2） | #3578 三单边界与交付物 5（文档修正归属后续修复单） | 若审计要求同步改核心文档 → 回 Architect 另立/路由到 #3582/#3584 |
| D-8 测试夹具契约：新测试使用 `testfixtures.SetupTestDB` / `testutil.SetDB` / `SeedOrderParents` / `setupTestRouter`，禁止裸 `gorm.Open`/`sql.Open`/局部 DDL/TRUNCATE；共享 fixture 放 `backend/testutil`（非 `_test.go`）供 services 与 handlers 测试共同消费 | Architect（本单 Rev 2） | AGENTS.md 测试夹具契约与 `scripts/check-test-fixtures.sh` 规则 | 违反夹具契约 → R3/R5 FAIL；若 `backend/testutil` 引入循环依赖（`testutil -> services` 已核对无反向依赖）→ 改为纯数据结构方法返回并在测试内组装 `RefundSpecInput`，仍保持单一 fixture 源 |

### Workload

- Size: L
- Basis: 生产实现 9 个文件（`settlement_refund_spec.go` / `settlement_calculator.go` / `user_settlement.go` / `order.go` / `payment_calculate.go` / `damage_refund.go` / `appeal.go` / `notification.go` / `wechatpay_prepay.go`）+ 共享 fixture 1 个新文件 + 新增 2 个测试文件 + 既有 handler 测试调用点机械适配 22 个文件 + `verify-3583.sh` + 5 条 Evidence Contract 行（R1–R5）；无 migration/DDL、无新端点、无外部网络/生产库依赖；按 rubric「>5 文件或 >4 evidence rows」为 L。
- Confidence: medium（#3578 已合入且共享 fixture 由本单自建，降低旧计划阻塞；但 `computeSettlement`/定损/预览调用链与测试适配面较大，且 #3582 可能在本单开工前合入修改支付入口邻居文件）

## Out of Scope

- 不实施 #3582 乐币抵扣口径收口（cap 基数/统一入口/类型/整点/前端入口/`api.md`/`features.md`/membership 文档修订与 #3397/#3419 契约测试修正）。
- 不实施 #3584 退款展示与收支记录分账（`refund_records` 按现金/乐币拆分、前端分列展示、`settlement.cash_refundable`/`total_refund` 展示口径重构）。
- 不创建、不恢复、不修改已废弃的 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`、`scripts/tests/test_gift_point_policy_guard.sh`、`backend/tools/giftguard/**`；不修改 #3578 已合入的 `backend/handlers/gift_points_policy.go`、`backend/handlers/gift_points_policy_3578_test.go`、`backend/services/gift_point_policy_3578_test.go`、`scripts/verify-3578.sh`。
- 不新增/修改数据库模型、迁移、DDL、DML；不触碰生产/预生产数据。
- 不修改前端任何文件；不引入真实微信支付/网络调用。
- 不修改 host-local `~/.config/opencode/scripts/*`、selector cap 或 gate escape hatch；不修改共享校验器（plan-lint 等）。
- 不在本单清理 `prepaid_points` / `prepaid_points_max` 废弃字段；不处理异步回调的完整事务重构（只在 `executeRefund` 写入前 fail-closed 并验证无记录写入）；不改变 #3602 定损净缺口公式（只增加 error 传播）。
- 不跑全量 `go test ./...` / `npm run build`（由父/批次 gate 承担）；不执行预生产/生产部署或真机验收。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 结算失败仍返回部分 `net_cash`/legacy 字段并写入 breakdown | `ComputeRefundSpec` 返回 `ErrSettlementInvariantViolation` | `computeSettlement` 仅 `log.Printf` 后继续，且在 err 分支外读取 `spec` 部分字段 | 既有测试只测成功样本与单一错误断言，无 handler fail-closed 负例 | `CalculateSettlement` / `ConfirmSettlement` / `executeRefund` / `GetOrder` preview / 定损预览 | `services` 返回零值+error；`handlers` 传播 error 建写库前中止 | 修复前截图单产生 85/185 部分值；修复后 `PROD_SETTLEMENT_ERROR_RETURNED=1`、`PROD_SETTLEMENT_PARTIAL_FIELDS=0` | R3 handler 负例 + R4 静态核对 + R1/R2 零值断言 |
| 截图单参数出现 1.85 元混账（185 分） | 租金 5 分+押金 100 分+物流 10 分+乐币 100 分+现金 5 分+ratio=1 触发守恒失败 | 部分 result 的 `ConservationLeftCents=185` 被 fail-open 路径混入 breakdown | 无共享 fixture 句级断言，旧测试仅覆盖合法 T23 | `ComputeRefundSpec` 守恒出口、`computeSettlement` breakdown 构造 | `ComputeRefundSpec` 错误零结果；`computeSettlement` 不生成 Breakdown | 修复前存在 185/1.85；修复后 `PROD_PARTIAL_185_PRESENT=0`、`SCREENSHOT_SPEC_*` 匹配 | 本单新建 `backend/testutil/gift_point_contract_fixture.go` 共享 fixture + R2/R3 token |
| 守恒破坏的纯函数返回部分结构给上层消费 | 任意 `ComputeRefundSpec` error 路径 | 守恒失败前已填充 `out` 并 `return out, err` | 旧测试 `conservation_mismatch_is_error` 断言 left/right 非零（固化 fail-open） | `SettlementCalculator`（已 nil）、新增限额分支 | `ComputeRefundSpec` 所有 error 出口返回 `RefundSpec{}` | 旧断言翻转；R1 `REFUND_SPEC_CONSERVATION_ZERO=1`、`REFUND_SPEC_PARTIAL_FIELDS=0` | 契约测试断言零值；plan Decision Lock D-2 |
| 现金退款超过实收现金/退款合计超过实付总额仍成功 | 非法押金/账本输入通过守恒以外的路径 | 两个纯函数仅校验守恒式，未显式校验限额不变量 | 现有测试无现金/退款合计超限负例 | `ComputeRefundSpec`、`SettlementCalculator`、`deriveRefundSpecInput` | 两层纯函数增加显式限额校验并返回 `ErrSettlementInvariantViolation` | 新增负例：R1 `REFUND_SPEC_CASH_LIMIT_ERROR=1`/`REFUND_SPEC_TOTAL_LIMIT_ERROR=1`；R2 `CALC_CASH_LIMIT_ERROR_NIL=1`/`CALC_TOTAL_LIMIT_ERROR_NIL=1` | 计划矩阵 R1/R2 负例 + Decision Lock D-1/D-2 |
| `executeRefund` 在校验失败时仍创建 settlement/refund/shortfall 记录 | `computeSettlement` 失败后调用方忽略 error 或无 error 返回 | `computeSettlement` 返回单个值，调用方无强制 error 检查 | 既有 handler 测试均为成功结算，无失败零写库断言 | `ConfirmSettlement`、`executeRefund`、`CalculateSettlement`、`StaffRefundOrder` | `computeSettlement` 改 `(result,error)`；写库前检查并立即返回 | 修复前 `settlements/refund_records>0`；修复后 `PROD_EXECUTE_REFUND_*_ROWS=0`、`PROD_CONFIRM_HTTP_BLOCKED=1` / `PROD_CALCULATE_HTTP_BLOCKED=1` | R3 DB 零写库断言 + Go 编译强制 error 处理 |
| `GetOrder`/通知详情/补缴页返回半截结算字段 | `buildDamagePanelData`/`buildFeeDetail`/`computeDamageBreakdown`/`loadShortfallPayment` 忽略 error | 辅助函数返回值无 error，遇到 fail-closed 只能拿零值继续拼响应 | 既有预览测试均为合法订单，无失败响应断言 | `order.go`、`notification.go`、`payment_calculate.go`、`damage_refund.go`、`appeal.go`、`wechatpay_prepay.go` | 辅助函数改为 error 返回；handler 失败返回 500/40002 且不含部分字段 | 编译期强制调用方处理；R4 `COMPUTE_SETTLEMENT_CALLERS_CHECKED=1`；R5 预览/定损回归保持 | D3 调用点清单 + R4 静态 grep + R5 定向回归 |
| `giftCapForBreakdown` / `cashBasis` legacy 回退掩盖 spec 失败 | `specErr != nil` 时仍走旧 `a1`/旧 `RentPayable` | 历史 #2424 平滑切换保留了回退分支 | 无测试覆盖 spec 失败时的字段一致性 | `computeSettlement` breakdown、`giftCapForBreakdown`、`cashBasis` | 删除回退；spec 是唯一成功路径 | 修复前源码含 `giftCapForBreakdown` / `specErr`；修复后 R4 `COMPUTE_SETTLEMENT_NO_LEGACY_FALLBACK=1` | R4 静态核对 + R1/R3 零值断言 |
| 既有测试夹具编码旧 fail-open 行为导致“绿灯掩盖缺陷” | 修复后重跑旧测试 | 测试只断言 error 存在且断言部分字段非零 | 旧测试未断言 error 时结果零值/nil | `settlement_refund_spec_test.go`、calculator error tests、所有 handler 测试调用点 | 翻转旧断言并在 Work Summary 记录；调用点机械适配 error | 红绿：旧断言在新实现失败 → 更新为 `got==RefundSpec{}` / `nil` 后通过 | R1/R2/R5 + 计划明确“被翻转断言”清单 |
| 定损/预览路径仍用零值 damageBreakdown 继续算 due/paid/refund | `computeSettlement` 在 `computeDamageBreakdown` 内守恒失败 | `computeDamageBreakdown` 原先无 error 返回，只能拿零值继续 | 既有 #3602 定损测试均为合法夹具，无失败负例 | `buildDamagePanelData`、`AgreeDamage`、`loadDamagePayment`、prepay 服务端定价 | `computeDamageBreakdown` 返回 `(value,error)`；调用方写库/响应前中止 | 编译强制处理 error；`PROD_EXECUTE_REFUND_SETTLEMENT_ROWS=0` + R5 定损定向回归 | D3 调用链 + R5 `TestDamageShortfall3602_*` / `TestLoadDamagePayment_IdCompat` / `TestAgreeDamage_*` |

## Replay Availability

- 全部证据仓库内可复跑：R1/R2 为 `backend` Go services 定向单元测试（无 DB、无网络）；R3 为 `backend/handlers` 定向测试 + 本地测试 PostgreSQL 夹具（`testfixtures.SetupTestDB` / `testutil.SetDB`）；R4 为仓库静态 grep + #3578 运行时守卫定向测试；R5 为 `go build ./...` + 定向 services/handlers 回归。不引用 session/`.rpt`/`.dat`，无需 Seafile；不触碰生产/预生产数据。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`enum-validation.md`）。

### Files（变更文件清单）

实现：

- `backend/services/settlement_refund_spec.go`
- `backend/services/settlement_calculator.go`
- `backend/handlers/user_settlement.go`
- `backend/handlers/order.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/damage_refund.go`
- `backend/handlers/appeal.go`
- `backend/handlers/notification.go`
- `backend/handlers/wechatpay_prepay.go`

共享 fixture：

- `backend/testutil/gift_point_contract_fixture.go`

测试：

- `backend/services/settlement_refund_spec_test.go`
- `backend/services/settlement_failclosed_3583_test.go`
- `backend/handlers/settlement_failclosed_3583_test.go`
- `backend/handlers/appeal_test.go`
- `backend/handlers/damage_photos_3617_test.go`
- `backend/handlers/damage_shortfall_3602_test.go`
- `backend/handlers/inspect_return_1801_test.go`
- `backend/handlers/order_amount_3516_test.go`
- `backend/handlers/order_term_version_renewal_2282_test.go`
- `backend/handlers/renewal_settlement_1997_test.go`
- `backend/handlers/rental_settlement_matrix_2268_test.go`
- `backend/handlers/settlement_1743_test.go`
- `backend/handlers/settlement_1763_test.go`
- `backend/handlers/settlement_1764_test.go`
- `backend/handlers/settlement_1803_test.go`
- `backend/handlers/settlement_1836_test.go`
- `backend/handlers/settlement_1855_test.go`
- `backend/handlers/settlement_1918_test.go`
- `backend/handlers/settlement_diff_test.go`
- `backend/handlers/settlement_dispute_3291_test.go`
- `backend/handlers/settlement_flow_test.go`
- `backend/handlers/settlement_ledger_read_2281_test.go`
- `backend/handlers/settlement_spec_preview_2424_test.go`
- `backend/handlers/state_machine_e2e_test.go`
- `backend/handlers/user_settlement_test.go`

脚本：

- `scripts/verify-3583.sh`

只读回归基线（本单不修改，供 R4 引用）：

- `backend/handlers/gift_points_policy.go`
- `backend/handlers/gift_points_policy_3578_test.go`
- `backend/services/gift_point_policy_3578_test.go`

证据产物：

- `docs/evidence/3583/plan.md`
- `docs/evidence/3583/R1-refund-spec-failclosed.txt`
- `docs/evidence/3583/R2-calculator-limits.txt`
- `docs/evidence/3583/R3-handler-failclosed.txt`
- `docs/evidence/3583/R4-guard-callers-static.txt`
- `docs/evidence/3583/R5-build-regression.txt`
- `docs/evidence/3583/evidence.json`
- `docs/evidence/3583/pre-ready-3583.json`

*Model: DeepSeek V4.1 Flash 1214*

