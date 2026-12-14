## Accepted Plan (Rev 2)

Issue: #3291 — [Bug] 结算争议金额未接线：DisputedAmountCents 只在计算器实现，申诉金额不会隔离
Checks-Index: v1

> selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,api-contract,data-replay" --files "backend/handlers/user_settlement.go,backend/handlers/order.go,backend/handlers/settlement_dispute.go,backend/services/settlement_dispute.go,backend/handlers/settlement_dispute_3291_test.go,backend/services/settlement_calculator.go,docs/cases/settlement-refund-spec-v2.md,docs/spec/api/api.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（`WARN:CHECK_CAP` 为选择器截断，非错误）。
> * `api-path-check`：本单**不新增/不修改任何路由**（§0 表：3 个既有结算端点，路径/方法/参数均不变），只追加响应字段与一个 409 语义 → `SKIP:CHECK_NOT_APPLICABLE api-path-check`（矩阵无端点行）。
> * `contract-check`：适用 —— 触碰分账户契约（`RefundSpecInput.OtherFeeCents` 的定义是「本期**无争议**额外费用」），见 §1.3 与 Decision Lock D-5（**不改** `RefundSpecInput` 字段，改的是喂给它的输入）。
> * 轻/重边界：本轮 `/analyze` 全程只读（`gh` / `git` / `grep` / `sed` / `ls`），未跑 `go build`/`go test`/`npm`/`make`，未建 worktree，未连任何数据库。行为证据由 `/work` 在 heavy 结点生成。

### Rev 2 变更记录（Architect 复核 comment #2 Investigation Packet）

`/work` 按 Rev 1 实现后实测 3 个合同期望值与设计正文互斥（`root_cause: fixture_mismatch`，附实测 token）。Architect 逐项复核代码与夹具推演后确认**实现正确、合同错误**，Rev 2 只改验收期望与契约放置顺序，**不缩小实现范围**：

| # | 项 | Rev 1 | Rev 2 | 依据 |
|---|---|---|---|---|
| 1 | R2 `PROD_DAMAGE_DEDUCTED` | `10000` | **`0`** | §1.3 已把 breakdown `damage_deducted` 收窄为「实际扣款的定损额」= `split(30000, 30000) = 0`；同键在 R5 为 `30000`（无申诉全额）。`10000` 是 `undisputed_deductions_cents`（含逾期），两个量混成一个 token → 必改 |
| 2 | R3 `GUARD_CONFIRM_HTTP/CODE` | `409/40900`（guard 放在状态白名单**之后**） | **`409/40900` 保留，guard 前移到白名单之前**（Packet 选项 B） | `SubmitAppeal`（`appeal.go:511`）把 order 置为 `damage_appealing`，`ResolveAppeal`（`:344,363`）把 appeal 置 `resolved` 后才转 `deposit_refunding` → 「pending 申诉 ∧ 白名单状态」在既有流转中**不可达**；guard 放在白名单之后即成为不可达代码（审计 Step 3.5 直接 REJECT）。Rev 2 前移并新增「无申诉 → 仍 400/40002」控制断言，见 §1.4 |
| 3 | R6 `PANEL_REFUND` | `40000` | **`50000`** + 新增推导断言 `PANEL_REFUND − PANEL_PENDING_REFUND == PANEL_DISPUTED` | 面板公式（`order.go:317`）`paid_total − damage − actual_rent − shipping` **从不扣逾期**；夹具 `60000−0−10000−0=50000`，待回应期 `60000−30000−10000=20000`，差额恰为 `disputed=30000`。`40000` 需额外扣逾期 10000，与同行 `PANEL_PENDING_REFUND=20000` 不可能同时成立 |
| 4 | R7 token 语义 | `DOC_API_DISPUTE_KEYS` 期望 4、`DOC_CASES_HELD`（按行数计） | **`DOC_API_DISPUTE_KEYS` 期望 8（distinct 键数）、`DOC_CASES_3291` / `DOC_SPEC_3291`（按文件命中数 0/1 计）** | Rev 1 的 4 与 Core Update 列出的 8 个 §8.13 键不符；`DOC_CASES_HELD` 以「行数」计会随实现换行数漂移。Rev 2 改为「distinct 键出现数」与「包含 `#3291` 的文件数」，两者都与排版无关 |

每条期望值在 Rev 2 中均由 §1.8 夹具 + 代码公式重新推演（见 §1.3 数量表、§1.5 面板口径），不再手填。

### 0. 现状核对（只读，2026-12-10，develop）

| 事实 | 位置 / 可复现证据 |
|---|---|
| 计算器已实现争议隔离（含守恒式改用 undisputed） | `backend/services/settlement_calculator.go:116-118`（输入）、`:245-247`（透传）、`:298-310`（`deductions = overdue+damage+logistics`；`undisputed = deductions − disputed`；`deposit_deductions = min(held, undisputed)`）、`:455-483`（守恒式右侧用 `UndisputedDeductionsCents`，注释明确「§8/P6 要求争议金额挂起」） |
| **生产 handler 从未给争议字段赋值** | `grep -rn "DisputedAmountCents\|DisputeStatus\|DisputeReferenceID" backend/handlers/` → 0 命中；三个字段只在 `backend/services/settlement_calculator.go` 与 `backend/services/settlement_calculator_2359_test.go` 出现 |
| 计算器/执行器**没有任何生产调用点** | `grep -rn "NewSettlementExecutor\|SettlementExecutionRequest{" backend --include=*.go` → 仅 `settlement_executor_2361.go`（定义）与 `settlement_executor_2361_test.go`；`calc.Calculate(` 仅 `settlement_executor_2361.go:249,563`。即 #2359/#2360/#2361 目前是「库 + 测试」，未接线到 handler |
| 生产结算权威仍是 `computeSettlement` | `backend/handlers/user_settlement.go:793`；被 `CalculateSettlement:59`、`ConfirmSettlement:141`、`executeRefund:414`、`order.go:292`、`payment_calculate.go:465`、`damage_refund` 相关路径调用 |
| 生产退款金额的权威公式是 spec v2.3 的 `ComputeRefundSpec` | `deriveRefundSpecInput`（`user_settlement.go:710-789`）→ `services.ComputeRefundSpec`；`RefundSpecInput.OtherFeeCents` 明确注释「本期**无争议**额外费用合计」（`backend/services/settlement_refund_spec.go:38`）——争议金额应由**调用方**排除，而不是新增字段 |
| 申诉中订单按**全额**定损扣款 | `user_settlement.go:995-1003`：`pending_damage_response` / `damage_appealing` 取 `report.DamageAmount`；随后 `:1016`（`totalDepositDeducted`）、`:1163`（段模型 `netYuan`）、`:1181`（#1743 兜底 `dueTotal`）、`:1289`（`OtherFeeYuan`）、`:1343-1351`（`fee_items` 的 deposit/damage 行）、`:1508-1530`（breakdown `damage_deducted`）全部使用该全额 |
| `remaining_deposit` 最终以 spec 押金退额为准 | `user_settlement.go:1303-1311`：`specErr == nil` 时 `remainingDeposit = spec.DepositRefundCents / 100`（覆盖 `:1018` 的 `deposit − totalDepositDeducted` 早期值）；因此 `OtherFeeCents`（`:1289`）是否已排除争议金额，直接决定 `remaining_deposit` / `net_cash` |
| 客户可见预览同样按全额 | `backend/handlers/order.go:317` `net := paidTotal - damageAmount - actualRentCents - shipping`；该面板由 `GET /api/orders/:id` 与定损通知详情共用（`order.go:260-264`），在 `pending_damage_response` **与** `damage_appealing` 都返回 |
| **面板口径不含逾期**（既有，本单不改） | `order.go:317` 只减 `damage + actual_rent + shipping`；`overdue` 不在面板公式内。故面板退款 ≠ 结算 breakdown（差 1 个逾期额），R6 断言「两态差额 = disputed」而非「面板 = 结算」 |
| 申诉行的真实形状（issue 正文写的 `object_type=damage/order` 与代码不符） | `backend/handlers/appeal.go:543-556`：`Category="damage"`、`ObjectType="damage_report"`、`ObjectID=damageReportID`、`DamageReportID=&damageReportID`、`Status="pending"`、`SubmittedAt=now`；`ResolveAppeal`（`:229-345`）写 `appeal.Status="resolved"` + `damageReport.DepositDeducted`（裁决后最终值）；`AgreeDamage`（`:661-701`）走 `deposit_deducted=DamageAmount` 且**不产生**申诉行 |
| **pending 申诉与「白名单可结算状态」在既有流转中不可达**（Rev 2 R3 依据） | `SubmitAppeal`（`appeal.go:511`）固定把 order 置 `damage_appealing`；`ResolveAppeal`（`:344`）先把 `appeal.Status="resolved"` 落库，`:363` 才把 order 转 `deposit_refunding`/`completed`，且 `:382` 的 `executeRefund` 发生在其后。⇒ 只要 order 处于 `in_lease|returning|deposit_refunding`，就不存在 pending 定损申诉；把 `holdForDispute` 放在状态白名单**之后**会得到不可达 guard |
| 既有 `ConfirmSettlement` 非白名单状态返回 400/40002，`StaffRefundOrder` 返回 409/40900 | `user_settlement.go:163-166`（`400 / 40002 / 订单不在可结算状态`）、`:1886-1889`（`409 / 40900 / 订单不在退款中状态`）；`ConfirmSettlement` 的「结算单已存在」也复用 `409 / 40900`（`:179`） |
| 争议期**没有**任何资金路径真的执行退款 | `executeRefund` 的三个生产调用点：`ConfirmSettlement`（`:185` 仅 in_lease/returning/deposit_refunding）、`StaffRefundOrder`（`:1806` 仅 deposit_refunding）、`ResolveAppeal`/`InspectReturn`/damage 支付回调（均要求对应单据已裁决/验收完成）。因此本单的资金语义修复 = **把已错在「计算/预览」层面的金额纠正 + 显式挂起**，不是修补一条会真实退款的错误路径 |
| 既有测试不会因本单改动而翻红 | `settlement_1836_test.go:543-620` 的 `damage_appealing` 夹具**没有** appeal 行（只断言段模型与应付段）；`state_machine_e2e_test.go:729` 用 handler 造真实申诉但不断言金额、且其后不调用 `ConfirmSettlement`；`settlement_1855_test.go`/`rental_settlement_matrix_2268_test.go` 均为 `agreed`（`DepositDeducted` 已落库、无 pending 申诉） |
| 结算表 1:1（无版本列），版本化只在审计表 | `models.Settlement`（`models/models.go:302-317`，无 version 字段，`ConfirmSettlement:179` 以「结算单已存在」409 阻止第二行）；版本/冲正在 `models.SettlementCalculation`（`:323-348`）由未接线的 executor 使用 |
| 前端只读 `damage_deducted` 渲染「损坏扣款」行 | `frontend-mobile/src/pages/Payment.jsx:606-607`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx:921-922`：`> 0` 才渲染；语义收窄为「实际扣款」后，争议期该行自动隐藏（本单不改 UI，见 D-7） |

### 1. 变更设计

#### 1.1 `backend/services/settlement_dispute.go`（新增，纯函数单一出口）

```go
const (
    DisputeStatusPending     = "pending"      // 申诉待裁决
    DisputeStatusLookupError = "lookup_error" // 查询失败 → fail-closed 挂起
)

// SplitDisputedDeductions 返回本期实际扣款 = total − disputed。
// 0 <= disputed <= total；负数/越界返回 ErrSettlementInvalidInput（不 clamp、不静默）。
func SplitDisputedDeductions(totalCents, disputedCents int64) (int64, error)
```

`backend/services/settlement_calculator.go:298-310` 改为调用该函数（错误消息保留原文案），使「计算器 / 生产 handler」共用同一减法出口（避免第二套公式；与 `CalcPointsCap` 的单出口惯例一致）。

#### 1.2 `backend/handlers/settlement_dispute.go`（新增，争议读取与挂起判定）

```go
type orderDispute struct {
    AppealID      string
    Status        string // "" | pending | lookup_error
    DisputedCents int64
    LookupErr     error
}

var ErrSettlementDisputePending = errors.New("settlement: damage dispute pending")

// loadOrderDispute 读取该订单**待裁决**的定损申诉（无则零值，不报错）。
func loadOrderDispute(db *gorm.DB, orderID string) (orderDispute, error)

// holdForDispute：争议待裁决 → 返回包裹 ErrSettlementDisputePending 的错误；
// 查询失败 → 返回原始错误（fail-closed，禁止当作「无争议」继续）。
func holdForDispute(db *gorm.DB, orderID string) error
```

查询（GORM raw，`damage_report_id` 优先、兼容只写 `object_id` 的历史行）：

```sql
SELECT a.id, a.status, dr.damage_amount
FROM appeals a
JOIN damage_reports dr
  ON dr.lease_id = ?
 AND (a.damage_report_id = dr.id
      OR (a.damage_report_id IS NULL AND a.object_id = dr.id))
WHERE a.category = 'damage' AND a.status IN ('pending', 'appealing')
ORDER BY a.submitted_at ASC
LIMIT 1
```

要点：只认 `category='damage'`（维修申诉 `object_type=repair_request` 不参与结算）；`damage_amount` 可为 NULL（按 0 处理，挂起仍生效）；多条 pending 取最早一条并把金额求和上限留给 §1.3 的 cap（多条时 `DisputedCents = Σ min(单条, 剩余 damage fee)`，实现按 `SUM` 後 cap）。

#### 1.3 `computeSettlement` 接线（`backend/handlers/user_settlement.go:793`）

在 `damageDeducted` 定型后（`:990-1004` 之后）插入：

```go
// #3291: P6/§8 争议金额隔离——申诉中的定损金额挂起，不进入本期扣款与退款。
dispute, derr := loadOrderDispute(db, order.ID)
if derr != nil {
    log.Printf("[computeSettlement] #3291 dispute lookup failed for order %s: %v — holding full damage fee", order.ID, derr)
    dispute = orderDispute{Status: services.DisputeStatusLookupError, DisputedCents: int64(math.Round(damageDeducted * 100))}
}
disputedYuan := float64(dispute.DisputedCents) / 100
if disputedYuan > damageDeducted { disputedYuan = damageDeducted }   // 也覆盖多条申诉求和后的封顶
undisputedDamage, splitErr := services.SplitDisputedDeductions(int64(math.Round(damageDeducted*100)), int64(math.Round(disputedYuan*100)))
```

`splitErr` 不会出现（上面已 cap）；仍然显式处理（`log.Printf` + 退回全额挂起），禁止静默。

扣款侧的所有消费者改用 `undisputedDamage`（**仅这 6 处**，全量 grep 结果见 §0）：

| 行 | 现状 | 改为 |
|---|---|---|
| `:1016` | `totalDepositDeducted := overdueFee + damageDeducted + shippingFee` | `… + undisputedDamage + …` |
| `:1163` | `netYuan := (discountedDue + overdueFee + damageDeducted) - paidTotal` | `… + undisputedDamage` |
| `:1181` | `dueTotal := rentPayable + overdueFee + damageDeducted + shippingFee` | `… + undisputedDamage` |
| `:1289` | `OtherFeeYuan: overdueFee + damageDeducted + shippingFee` | `… + undisputedDamage` |
| `:1347` | `feeItem("deposit", order.Deposit.ToYuan()-(overdueFee+damageDeducted))` | `…-(overdueFee+undisputedDamage)` |
| `:1349` | `feeItem("damage", -damageDeducted)` | `feeItem("damage", -undisputedDamage)` |

对外结果与 breakdown（`settlementResult` 位于 `:665-695`）：

* `settlementResult` 新增：`DeductionsTotalCents`、`DisputedAmountCents`、`UndisputedDeductionsCents`、`DisputeStatus`、`DisputeReferenceID`、`SettlementHold bool`；`DamageDeducted` 语义收窄为「**实际扣款**的定损额」（= `undisputedDamage`）——它是 `buildRefundReceipt:1657`、`loadShortfallPayment:465` 与前端「损坏扣款」行的唯一来源，语义必须与真实扣款一致。
* breakdown 新增键（分）：`damage_fee_cents`（定损**全额**，信息展示）、`deductions_total_cents`（全额合计）、`disputed_amount_cents`、`undisputed_deductions_cents`、`dispute_status`、`dispute_reference_id`、`settlement_hold`（`true|false`）、`settlement_hold_reason`（`dispute_pending|dispute_lookup_error`，无挂起时空串）。既有键 `damage_deducted` 保持「实际扣款」语义（改为 `undisputedDamage`），不新增第二套同义键。

**数量口径表（Rev 2 新增，用于消除 `damage_deducted` 与 `undisputed_deductions_cents` 的同名混淆）**：

| 量 | 定义（代码） | §1.8 夹具值（R2） | R5（无申诉） |
|---|---|---|---|
| `damage_fee_cents` | 定损**全额**（`report.DamageAmount`） | 30000 | 30000 |
| `disputed_amount_cents` | pending 申诉金额，cap 到 `damage_fee_cents` | 30000 | 0 |
| `damage_deducted` | **实际扣款的定损额** = `split(damage_fee, disputed)` | **0** | 30000 |
| `deductions_total_cents` | `overdue + damage_fee + shipping` | 40000 | 40000 |
| `undisputed_deductions_cents` | `deductions_total − disputed`（含逾期，**不是**定损额） | 10000 | 40000 |
| `deposit_deductions`（spec） | `min(deposit, undisputed_deductions)` | 10000 | 40000 |
| `remaining_deposit` | spec `DepositRefundCents` = `deposit − deposit_deductions` | 40000 | 10000 |
| `net_cash` | `rent_balance(0) + deposit_refund(40000)` | 40000 | 10000 |

`settlement_hold = disputed > 0`；`deductions_total_cents` / `undisputed_deductions_cents` / `disputed_amount_cents` 三者满足 `undisputed = total − disputed`。

#### 1.4 执行侧显式挂起（Rev 2：guard 前移，使其在真实流转中可达）

* `executeRefund`（`:379`）**首行**：`if err := holdForDispute(tx, order.ID); err != nil { return nil, err }` —— 争议未裁决**不创建** `settlements` 行、不发退款、不写 `order_refund_records`；错误向上抛（调用方已 `log.Printf`，不静默）。
* `ConfirmSettlement`（`:141`）：**在既有状态白名单（`:163`）之前**调用 `holdForDispute`：
  * `errors.Is(err, ErrSettlementDisputePending)` → `409` + `code: 40900` + `message: "定损申诉处理中，争议金额已挂起，申诉结案后可结算"`；
  * 其它（查询失败）→ `500` + `50000`（fail-closed），**不写任何行**。
* `StaffRefundOrder`（`:1806`）：同样**在 `deposit_refunding` 判定（`:1886`）之前**调用；pending → 409/40900（同一文案）；查询失败 → 500/50000。`executeRefund` 返回的 `ErrSettlementDisputePending` 也必须显式映射为 409/40900（当前错误分支一律 500，需区分，禁止把「争议挂起」当「系统错误」）。
* **顺序理由（Rev 2 决策 D-8）**：§0 已证「pending 申诉 ⇒ order 不是可结算状态」，guard 若放在白名单之后即不可达（审计 Step 3.5 会判死代码）。前移后对外行为：
  * 有 pending 申诉 + 任意状态 → 409「定损申诉处理中…」（可行动文案，替代原 400「订单不在可结算状态」）；
  * 无 pending 申诉 → 完全保持原行为（`ConfirmSettlement` 400/40002、`StaffRefundOrder` 409/40900 文案不变）。
  * 三种情况都**不写** `settlements` / `order_refund_records`，无终态副作用；R3 用两条对照（有申诉 / 无申诉）把「409 只在真争议时出现」钉住。
* 查询失败（DB 错误）在四处（`computeSettlement` / `executeRefund` / `ConfirmSettlement` / `StaffRefundOrder`）都走 fail-closed，不得当「无争议」放行。

#### 1.5 客户可见预览（`backend/handlers/order.go:264-340`）

`buildDamagePanelData` 内：

* `dispute, _ := loadOrderDispute(db, order.ID)`（失败时同 §1.3 fail-closed：按全额定损挂起 + `log.Printf`）。
* `settledDamageCents := damageAmount - min(dispute.DisputedCents, damageAmount)`，`net := paidTotal - settledDamageCents - actualRentCents - shipping`。
* 返回体新增：`disputed_amount`（分）、`undisputed_damage_amount`（分）、`dispute_status`、`dispute_reference_id`、`settlement_hold`；`damage_amount` **保持全额**（这是顾客被索赔/申辩的对象金额）。
* `pending_damage_response`（无 appeal）**不受影响**：`#1852 B2` 拍板的「若答应需补缴多少」仍按全额展示（R5 负例守护）。
* **口径说明（Rev 2）**：面板公式**不扣逾期**（既有，`order.go:317`），本单只把 `damage` 项替换为未争议部分。夹具（`paid_total=60000`、`actual_rent=10000`、`shipping=0`）⇒ 申诉期 `60000−0−10000=50000`、待回应期 `60000−30000−10000=20000`，**两态差额恰为 disputed=30000**。R6 因此断言该差额，而不是把面板与结算 breakdown 对齐（后者还要减逾期 10000）。不扩面板口径（见 Out of Scope）。

#### 1.6 文档

* `docs/cases/settlement-refund-spec-v2.md`：§0 增加「#3291 生产接线状态」4 条（来源表 = `appeals(status=pending|appealing, category=damage)` → `damage_reports.lease_id`；争议只从 `OtherFeeCents`/扣款侧排除；`damage_fee_cents` vs `damage_deducted` 口径；生产以「争议期挂起、结案后一次结算」实现 T24 的「补结算」）；§5 T24 行补一句生产映射。
* `docs/cases/cases.md`：§2.4 申诉增加 1 条（申诉中定损金额挂起、不进入结算扣款，结案后结算）；§2.7 阶段3 补一句（`computeSettlement` 对 pending 申诉做隔离）。
* `docs/spec/api/api.md`（**Core Update**）：§8.13 `GET /api/user/settlements/:orderId/calculate` 响应示例补 8 个字段与口径说明；`POST /api/user/settlements/:orderId` 补 409/40900 语义（含「定损申诉处理中」与「结算单已存在」两种 message 的区分）；订单详情 `damage` 块补 `disputed_amount` / `undisputed_damage_amount` / `dispute_status` / `dispute_reference_id` / `settlement_hold`。

#### 1.7 测试与证据 runner

* `backend/services/settlement_dispute_test.go`：`TestSplitDisputedDeductions_3291`（正常 / 负数拒绝 / 越界拒绝），`TestSettlementCalculatorDisputeIsolation_3291`（T24 夹具跑 `SettlementCalculator.Calculate`，守恒式必须通过）。
* `backend/handlers/settlement_dispute_3291_test.go`：`TestComputeSettlement_DisputeIsolation_3291`、`TestExecuteRefund_DisputePendingBlocked_3291`（含「无申诉 → 状态白名单 400/40002」控制断言）、`TestAppealResolved_SupplementarySettlement_3291`、`TestComputeSettlement_NoAppealFullDeduction_3291`、`TestDamagePanel_DisputeIsolation_3291`；每个用例把可 grep 的 `TOKEN=VALUE` 打到 stdout 行首（沿用 `transit_site_name_2674_test.go` 风格），否则断言不可判定。
* `scripts/verify-3291.sh`（遵循 #3046）：`source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3291`、末行 `verify_lib_finish 3291`；`r1..r8`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；**只跑 `-run` 定向用例**（禁止全量套件命令进入产物，P20）；handlers 侧 `POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 TUNELOOP_TEST_DB=tuneloop_test_3291`（`backend/handlers/main_test.go:136` 的白名单校验会拒绝其它库名）。

#### 1.8 Fixture（T24 生产化，R2/R3/R4/R6 共用同一形状）

`tuneloop_test_3291` 一次性库，`testfixtures.SetupTestDB(t)` 建表 + 逐用例清表。

| 项 | 值 |
|---|---|
| order | `status=damage_appealing`，`start_date=2026-12-01`，`delivered_at=2026-12-01T10:00Z`，`returned_at=2026-12-01T16:00Z`（同日 → `actualDays=1`），`lease_term=1`，`deposit=50000`，`cash_paid=60000`，`shipping_fee=0`，`coupon_discount=0` |
| pricing_breakdown | `{"base_daily_rent":10000,"rent_days":1,"deposit":50000,"total_amount":60000,"pricing_tiers":[{"days_max":30,"daily_rate":10000,"discount_percent":0}],"tier_segments":[{"tier":1,"days":1,"rate":10000,"discount":1,"subtotal":10000}]}` |
| paid 支付流水 | 1 条 `order_type=rent, type=payment, status=paid, amount=60000`（账本 `Net=60000`，`totalRentPaid=10000`；`buildDamagePanelData` 的 `paid_total` 也取自该流水） |
| damage_report | `lease_id=order`, `damage_amount=30000`, `overdue_fee=10000`, `status=appealed` |
| appeal | `category=damage`, `object_type=damage_report`, `object_id=damage_report.id`, `damage_report_id=damage_report.id`, `status=pending`, `submitted_at=now` |

推演（分，与 §1.3 数量表一致）：`deductions_total=40000`（逾期 10000 + 定损 30000）；`disputed=30000`；`damage_deducted=split(30000,30000)=0`；`undisputed_deductions=40000−30000=10000`；`deposit_deductions=min(50000,10000)=10000`；`deposit_refund=40000`；租金实收 10000 = 应收 10000（券 0、乐币 0）→ 租金差额 0；`net_cash=40000`。
结案后（`ResolveAppeal decision=no_damage`）：`DepositDeducted=0`、order→`deposit_refunding`、无 pending 申诉 → 结算 `disputed=0`、仍扣逾期 10000 → `net_cash=40000`、`settlements` 1 行。
面板（仅 R6）：`paid_total=60000`、`actual_rent=10000` ⇒ 申诉期 50000 / 待回应期 20000（差额 30000 = disputed；面板不扣逾期）。

### 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3291 --fresh`（`docs/evidence/3291/plan.md` 已按 Rev 2 更新）；
1. `backend/services/settlement_dispute.go` + calculator 改调 + 单测（R1）；
2. `backend/handlers/settlement_dispute.go` + `computeSettlement` 接线（R2/R5）、`executeRefund`/`ConfirmSettlement`/`StaffRefundOrder` 挂起（R3，**guard 在白名单之前** + `executeRefund` 错误映射 409）、`buildDamagePanelData`（R6）；
3. handlers 测试（R2–R6，含 R3 的「无申诉 → 400/40002」控制用例）、文档（R7）；
4. `bash scripts/contract-tokens.sh --plan docs/evidence/3291/plan.md --checklist` 后写 `scripts/verify-3291.sh`，逐模式生成 `docs/evidence/3291/R*.txt`；
5. 写 `docs/evidence/3291/evidence.json`（8 行 `pass=true`，`dirty=false`）；
6. fix commit 后**重新**生成全部产物（证据必须 post-fix）；`~/.config/opencode/scripts/pre-ready-check.sh`（独立 Issue，P5 承担全量）→ `exit 0` 才 `status:ready`。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 属 `AGENTS.md` §Core Documents 的 API 接口文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §8.13「归还结算」只列 `total_refund` / `cash_refundable` / `payable_shortfall` / `fee_items`，无争议字段；`POST /api/user/settlements/:orderId` 只写成功体；订单详情 `damage` 块只有 `damage_amount`/`refund`/`shortfall` | 追加 `damage_fee_cents`、`deductions_total_cents`、`disputed_amount_cents`、`undisputed_deductions_cents`、`dispute_status`、`dispute_reference_id`、`settlement_hold`、`settlement_hold_reason` 的字段说明；`POST` 追加 409/40900「定损申诉处理中」；`damage` 块追加 `disputed_amount` / `undisputed_damage_amount` / `dispute_status` / `dispute_reference_id` / `settlement_hold` | 本单让争议金额真正从扣款中隔离并对外可见；不登记会让前端按「全额扣款」理解新数字，且 409 属于新增可观察行为 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 `SplitDisputedDeductions` 单一公式 + 计算器 T24 守恒 | `backend/services/settlement_dispute.go`、`backend/services/settlement_calculator.go` | `bash scripts/verify-3291.sh r1` | 纯函数，无 DB | backend / Go test | 合法输入返回 `total−disputed`；负数/越界报错；T24 计算器结果 `disputed=30000/undisputed=10000/deposit_refund=40000/net=40000` 且守恒通过 | `docs/evidence/3291/R1-services-dispute.txt` |
| M2 生产结算隔离（申诉中只扣未争议） | `backend/handlers/user_settlement.go`、`backend/handlers/settlement_dispute.go` | `bash scripts/verify-3291.sh r2` | orders.status=damage_appealing + appeals.status=pending | backend / Go test（`tuneloop_test_3291`） | breakdown `damage_fee_cents=30000`、`disputed_amount_cents=30000`、`undisputed_deductions_cents=10000`、`damage_deducted=0`（实际扣款的定损额）、`remaining_deposit`/`net_cash=40000`、`settlement_hold=true`、`dispute_reference_id` 非空 | `docs/evidence/3291/R2-compute-dispute.txt` |
| M3 争议未裁决时拒绝执行资金动作（guard 前移，可达） | `backend/handlers/user_settlement.go`（`executeRefund` / `ConfirmSettlement` / `StaffRefundOrder`） | `bash scripts/verify-3291.sh r3` | 同一 fixture + 直接调用退款/确认结算；另跑「同状态但无申诉」控制 | backend / Go test（`tuneloop_test_3291`） | `executeRefund` 返回 `ErrSettlementDisputePending`；`settlements` 0 行、`order_refund_records` 0 行；有申诉时 `ConfirmSettlement` 409 + code 40900；**无申诉时仍 400 + 40002**（白名单未被遮蔽） | `docs/evidence/3291/R3-exec-guard.txt` |
| M4 申诉结案后一次性结算（补结算语义） | `backend/handlers/user_settlement.go`、`backend/handlers/settlement_dispute.go`（触发入口为既有 `ResolveAppeal`，不改其代码） | `bash scripts/verify-3291.sh r4` | `ResolveAppeal decision=no_damage` 之后 | backend / Go test（`tuneloop_test_3291`） | order→`deposit_refunding`；结案后 `disputed_amount_cents=0`；`settlements` 1 行、`cash_refundable=40000`；`net_cash=40000` | `docs/evidence/3291/R4-supplement.txt` |
| M5 无申诉订单不放松扣款（回归负例） | `backend/handlers/user_settlement.go` | `bash scripts/verify-3291.sh r5` | orders.status=pending_damage_response 且**无** appeal 行 | backend / Go test（`tuneloop_test_3291`） | `disputed_amount_cents=0`；`damage_deducted=30000`（全额，`#1852 B2` 口径不变）；`net_cash=10000` | `docs/evidence/3291/R5-no-dispute-regression.txt` |
| M6 客户定损面板在申诉期按未争议口径预览 | `backend/handlers/order.go` | `bash scripts/verify-3291.sh r6` | damage_appealing（有 pending 申诉）对比 pending_damage_response（无申诉） | backend / Go test（`tuneloop_test_3291`） | 申诉期 `refund=50000` + `disputed_amount=30000`；待回应期 `refund=20000` + `disputed_amount=0`；两态差额=30000=disputed（面板口径不扣逾期，见 §1.5） | `docs/evidence/3291/R6-damage-panel.txt` |
| M7 api.md / cases / 规格文档口径登记 | `docs/spec/api/api.md`、`docs/cases/cases.md`、`docs/cases/settlement-refund-spec-v2.md` | `bash scripts/verify-3291.sh r7` | 仓库工作树（fix commit 后） | docs（Markdown） | api.md 含 8 个结算争议字段键（distinct）；cases.md 含 `#3291`；规格文档含 `#3291` 生产接线说明 | `docs/evidence/3291/R7-docs.txt` |
| M8 编译冒烟 | 全仓后端模块（root go.mod） | `bash scripts/verify-3291.sh r8` | — | backend / Go build | `go build ./...` exit 0 | `docs/evidence/3291/R8-build.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| G0-1 | 纯函数表驱动（`total=40000, disputed=0/30000/40000`、负数、`disputed>total`）；T24 计算器夹具（§1.8 金额，`RatioNum=3/RatioDen=10`、`RentCashPaidNet=10000`） | `bash scripts/verify-3291.sh r1`（`go test ./services -run 'TestSplitDisputedDeductions_3291\|TestSettlementCalculatorDisputeIsolation_3291'`） | `docs/evidence/3291/R1-services-dispute.txt`（文本：provenance + token + RESULT） |
| G0-2 | §1.8 T24 生产夹具（order + paid 流水 + damage_report + pending appeal） | `bash scripts/verify-3291.sh r2`（`go test ./backend/handlers -run TestComputeSettlement_DisputeIsolation_3291`） | `docs/evidence/3291/R2-compute-dispute.txt` |
| G0-3 | §1.8 夹具 + 直接 `executeRefund` + `ConfirmSettlement`（gin 路由 `POST /api/user/settlements/:orderId`）+ 同状态**删 appeal 行**的控制夹具 | `bash scripts/verify-3291.sh r3` | `docs/evidence/3291/R3-exec-guard.txt` |
| G0-4 | §1.8 夹具 → `ResolveAppeal(no_damage)` → `executeRefund` | `bash scripts/verify-3291.sh r4` | `docs/evidence/3291/R4-supplement.txt` |
| G0-5 | 同形状夹具但 `status=pending_damage_response` 且删除 appeal 行 | `bash scripts/verify-3291.sh r5` | `docs/evidence/3291/R5-no-dispute-regression.txt` |
| G0-6 | 两态对照（appealing 有申诉 / pending 无申诉）直接调用 `buildDamagePanelData` | `bash scripts/verify-3291.sh r6` | `docs/evidence/3291/R6-damage-panel.txt` |
| G0-7 | 仓库内三份真身文档 | `bash scripts/verify-3291.sh r7`（`grep` 键存在计数 + 文件命中数，无网络/无 DB） | `docs/evidence/3291/R7-docs.txt` |
| G0-8 | 仓库工作树（fix commit 后、`dirty=false`） | `bash scripts/verify-3291.sh r8` | `docs/evidence/3291/R8-build.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（由 `verify_lib_provenance` + `contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；R2 的 breakdown token 每行只出现 1 次（`grep -c` 断言）。
- ID set：R1 `{SPLIT_OK, SPLIT_NEG_REJECT, SPLIT_OVER_REJECT, CALC_DISPUTED, CALC_UNDISPUTED, CALC_DEPOSIT_REFUND, CALC_NET_CASH}`；R2 `{PROD_DAMAGE_FEE, PROD_DISPUTED, PROD_UNDISPUTED, PROD_DAMAGE_DEDUCTED, PROD_REMAINING_DEPOSIT, PROD_NET_CASH, PROD_HOLD_FLAG, PROD_STATUS_PENDING, PROD_REF_PRESENT}`；R3 `{GUARD_REFUND_BLOCKED, GUARD_SETTLEMENT_ROWS, GUARD_REFUND_RECORDS, GUARD_CONFIRM_HTTP, GUARD_CONFIRM_CODE, GUARD_WHITELIST_HTTP, GUARD_WHITELIST_CODE}`；R4 `{SUPP_ORDER_STATUS_REFUNDING, SUPP_DISPUTED_AFTER, SUPP_SETTLEMENT_ROWS, SUPP_NET_CASH, SUPP_CASH_REFUNDABLE_CENTS}`；R5 `{NODISP_DISPUTED, NODISP_DAMAGE_DEDUCTED, NODISP_NET_CASH}`；R6 `{PANEL_REFUND, PANEL_DISPUTED, PANEL_PENDING_REFUND, PANEL_PENDING_DISPUTED, PANEL_STATE_DIFF}`；R7 `{DOC_API_DISPUTE_KEYS, DOC_CASES_3291, DOC_SPEC_3291}`；R8 `{BUILD_OK}`；不得出现计划外 token。
- token 语义（Rev 2 钉死，避免同名混淆）：`PROD_DAMAGE_DEDUCTED` / `NODISP_DAMAGE_DEDUCTED` = breakdown `damage_deducted`（**实际扣款的定损额**）；`PROD_UNDISPUTED` / `CALC_UNDISPUTED` = `undisputed_deductions_cents`（全额合计 − 争议，含逾期）；`PROD_DAMAGE_FEE` = `damage_fee_cents`（定损全额）。三者不得互相替代。
- language：token 行与 `RESULT:` 行逐字一致（`verify_lib_emit` 只接受 `NAME=<整数|->`）；产物内说明行中英文均可。
- derived values：`damage_deducted = damage_fee − disputed`（R2 `30000−30000=0`）；`undisputed_deductions = deductions_total − disputed`（`40000−30000=10000`）；`remaining_deposit = deposit − min(deposit, undisputed_deductions)`（`50000−10000=40000`）；`net_cash = rent_balance(0) + deposit_refund(40000)`；`PANEL_STATE_DIFF = PANEL_REFUND − PANEL_PENDING_REFUND = PANEL_DISPUTED`（`50000−20000=30000`）。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 文件）。
- negative：R1 `SPLIT_OVER_REJECT` 必须为 1（证明越界被拒、未 clamp）；R2 出现 `PROD_DISPUTED` 为 0 / `PROD_UNDISPUTED` 为 40000 / `PROD_DAMAGE_DEDUCTED` 非 0 / `PROD_HOLD_FLAG` 为 0 任一即 FAIL；R3 `GUARD_SETTLEMENT_ROWS`/`GUARD_REFUND_RECORDS` 任一非 0 即 FAIL，`GUARD_CONFIRM_HTTP` 非 409 即 FAIL，且 `GUARD_WHITELIST_HTTP` 必须为 400（证明无申诉时白名单未被 guard 遮蔽）；R5 `NODISP_DAMAGE_DEDUCTED` 必须为 30000（证明没有把「无申诉」也误挂起）；R6 `PANEL_PENDING_REFUND` 必须为 20000、`PANEL_STATE_DIFF` 必须为 30000（证明两态未混同且差额等于争议金额）；R7 任一为 0 即 FAIL。
- 文档计数口径（R7，Rev 2）：`DOC_API_DISPUTE_KEYS` = `docs/spec/api/api.md` 中 `{damage_fee_cents, deductions_total_cents, disputed_amount_cents, undisputed_deductions_cents, dispute_status, dispute_reference_id, settlement_hold, settlement_hold_reason}` 中**出现至少 1 次**的键数（distinct，与排版/行数无关）；`DOC_CASES_3291` / `DOC_SPEC_3291` = 对应文件中出现 `#3291` 的文件数（0 或 1）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3291.sh r1` | `docs/evidence/3291/R1-services-dispute.txt` | `SPLIT_OK=1` `SPLIT_NEG_REJECT=1` `SPLIT_OVER_REJECT=1` `CALC_DISPUTED=30000` `CALC_UNDISPUTED=10000` `CALC_DEPOSIT_REFUND=40000` `CALC_NET_CASH=40000` | 同左 | `SPLIT_OVER_REJECT` 为 0（越界被静默 clamp）或 `CALC_UNDISPUTED` 为 40000（计算器未隔离）即 FAIL | dev |
| R2 | `bash scripts/verify-3291.sh r2` | `docs/evidence/3291/R2-compute-dispute.txt` | `PROD_DAMAGE_FEE=30000` `PROD_DISPUTED=30000` `PROD_UNDISPUTED=10000` `PROD_DAMAGE_DEDUCTED=0` `PROD_REMAINING_DEPOSIT=40000` `PROD_NET_CASH=40000` `PROD_HOLD_FLAG=1` `PROD_STATUS_PENDING=1` `PROD_REF_PRESENT=1` | 同左 | `PROD_DISPUTED` 为 0（handler 未接线）或 `PROD_UNDISPUTED` 为 40000（仍全额扣）或 `PROD_DAMAGE_DEDUCTED` 非 0（争议金额仍被扣）或 `PROD_HOLD_FLAG` 为 0（未挂起）即 FAIL | dev |
| R3 | `bash scripts/verify-3291.sh r3` | `docs/evidence/3291/R3-exec-guard.txt` | `GUARD_REFUND_BLOCKED=1` `GUARD_SETTLEMENT_ROWS=0` `GUARD_REFUND_RECORDS=0` `GUARD_CONFIRM_HTTP=409` `GUARD_CONFIRM_CODE=40900` `GUARD_WHITELIST_HTTP=400` `GUARD_WHITELIST_CODE=40002` | 同左 | `GUARD_SETTLEMENT_ROWS` 或 `GUARD_REFUND_RECORDS` 非 0（挂起仍落库/退款）或 `GUARD_CONFIRM_HTTP` 非 409（静默成功）或 `GUARD_WHITELIST_HTTP` 非 400（guard 遮蔽了无申诉路径的状态白名单）即 FAIL | dev |
| R4 | `bash scripts/verify-3291.sh r4` | `docs/evidence/3291/R4-supplement.txt` | `SUPP_ORDER_STATUS_REFUNDING=1` `SUPP_DISPUTED_AFTER=0` `SUPP_SETTLEMENT_ROWS=1` `SUPP_NET_CASH=40000` `SUPP_CASH_REFUNDABLE_CENTS=40000` | 同左 | `SUPP_DISPUTED_AFTER` 非 0（结案后仍挂起）或 `SUPP_SETTLEMENT_ROWS` 不等于 1（无法补结算或重复结算）即 FAIL | dev |
| R5 | `bash scripts/verify-3291.sh r5` | `docs/evidence/3291/R5-no-dispute-regression.txt` | `NODISP_DISPUTED=0` `NODISP_DAMAGE_DEDUCTED=30000` `NODISP_NET_CASH=10000` | 同左 | `NODISP_DISPUTED` 非 0（无申诉被误挂起）或 `NODISP_DAMAGE_DEDUCTED` 非 30000（回归为少扣）即 FAIL | dev |
| R6 | `bash scripts/verify-3291.sh r6` | `docs/evidence/3291/R6-damage-panel.txt` | `PANEL_REFUND=50000` `PANEL_DISPUTED=30000` `PANEL_PENDING_REFUND=20000` `PANEL_PENDING_DISPUTED=0` `PANEL_STATE_DIFF=30000` | 同左 | `PANEL_PENDING_REFUND` 非 20000（两态混同）或 `PANEL_REFUND` 非 50000（面板未隔离）或 `PANEL_STATE_DIFF` 非 30000（两态差额 ≠ 争议金额）即 FAIL | dev |
| R7 | `bash scripts/verify-3291.sh r7` | `docs/evidence/3291/R7-docs.txt` | `DOC_API_DISPUTE_KEYS=8` `DOC_CASES_3291=1` `DOC_SPEC_3291=1` | 同左 | 任一为 0（文档未同步，Core Update 未落地）或 `DOC_API_DISPUTE_KEYS` 小于 8（字段说明缺项）即 FAIL | dev |
| R8 | `bash scripts/verify-3291.sh r8` | `docs/evidence/3291/R8-build.txt` | `BUILD_OK=1` | 同左 | `go build ./...` 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/3291/R1-services-dispute.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R2-compute-dispute.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R3-exec-guard.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R4-supplement.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R5-no-dispute-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R6-damage-panel.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R7-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3291/R8-build.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客发起定损申诉后，结算预览仍显示定损全额被扣、押金退额偏小 | 订单 `damage_appealing` + `appeals.status=pending` | `computeSettlement` 在 `:995-1003` 直接取 `DamageAmount` 全额，从未读取申诉行 | 计算器 `#2359` 有 T24 单测，但**没有** handler 级「申诉中只扣未争议」用例（`settlement_1836_test.go` 的 damage_appealing 夹具无 appeal 行） | `#1743` 兜底、段模型 `netYuan`、`OtherFeeYuan`、`fee_items`、`payscore_deduct` 全部经 `damageDeducted` | `backend/handlers/user_settlement.go`（computeSettlement） | R2：先断言争议 30000 / 未争议 10000 / 实际扣款 0（旧实现得 0 / 40000 / 30000 → FAIL），接线后 PASS；R5 负例保证无申诉不变 | 争议金额只经 `SplitDisputedDeductions` 单一出口；R2 合同 token 固化 |
| 计算器与 handler 两套口径长期分叉 | 有人只改 `services` 或只改 handler | 争议减法在两处各写一遍（calculator 内联 vs handler 无） | 无跨层 parity 用例 | 未来 executor 接线（#2268 P4/P5）若另写一套 | `services` 纯函数 + calculator 改调 | R1 同时断言 helper 与 calculator（同一夹具） | 单一公式出口 + 跨层同夹具 token |
| 争议未裁决时若触发退款，会按未争议部分先行退款并落 `settlements` | 手工「确认结算」/员工退款入口在异常状态可达 | `executeRefund` 无争议前置检查（只靠订单状态挡） | 无「争议期执行退款」用例 | `ConfirmSettlement`、`StaffRefundOrder`、支付回调 `applySideEffects`、`ResolveAppeal` | `backend/handlers/user_settlement.go`（三处 entry，guard 在白名单前） | R3：旧实现会落 1 行 settlement → FAIL；接线后 0 行 + 409，且无申诉时仍 400/40002 | 三入口共用 `holdForDispute`，错误显式；R3 双态对照 |
| 申诉结案后无法结算（或重复结算） | `ResolveAppeal` → `executeRefund` | `settlements` 1:1 且 `ConfirmSettlement` 409；若争议期已落行则结案后卡死 | 无「争议→结案→结算」端到端用例 | 补缴闭环 `#1746`、damage 支付回调 | 争议期不落行（D-3） | R4：恰好 1 行 settlement + 结案后争议为 0 | 争议期挂起、结案后一次结算；R4 断言行数 |
| 订单详情「退款/需补缴」在申诉期与待回应期显示同一数字 | `buildDamagePanelData` 两态共用 | `net` 直接用全额 `damageAmount` | 无两态对照用例 | 定损通知详情（`ref.damage`，与订单详情共用函数） | `backend/handlers/order.go` | R6：申诉期退款 50000 vs 待回应期 20000（旧实现两态都是 20000 → FAIL），差额 30000 = disputed | 两态对照 + 差额推导 token 固化 |
| 改为「只扣未争议」后，无申诉订单被误少扣（过度退款） | 只要读到 damaging report 就假设有争议 | 判定若按 `order.status` 而非申诉行做，则 pending_damage_response 也会被挂起 | 无「无申诉仍全额」负例 | 所有 `pending_damage_response` 预览 | handler 判定依据 = **appeals 行**（不是 status） | R5：无申诉时定损扣款仍为 30000（误挂起则为 0 → FAIL） | 数据驱动判定 + R5 负例 |
| 查询申诉失败时静默按「无争议」扣款 | DB 抖动 / 表缺失 | 忽略 error 继续计算（`if err != nil { continue }` 类） | 无错误路径用例 | 其它 `computeSettlement` 内的 best-effort 查询 | handler（fail-closed）+ 执行侧显式错误 | R2/R3 的负例要求「不得静默」；实现期 `derr != nil` 走全额挂起 + log + 执行侧 500 | 禁止静默吞错（红线）；Decision Lock D-4 |
| 文档继续教「结算按全额定损扣款」 | 只改代码不改文档 | api.md `damage` 块/§8.13 无争议字段；cases.md 只写申诉流程 | 无文档口径断言 | 其它结算字段（`net_cash` 等）的登记方式 | docs | R7 键存在计数（旧文档争议字段键为 0 → FAIL） | Core Update + R7 合同行 |
| 争议金额进入 `payscore` 扣款动作（错收担保金） | 支付分档位订单申诉中 | `totalDepositDeducted` 全额传入 `ResolveSettlementAction` | 无支付分 + 争议组合用例 | `payscore_settlement_2332_test.go` 覆盖非争议态 | `computeSettlement`（同一 `totalDepositDeducted` 改未争议） | R2 间接覆盖（`settlement_hold` 时 `payscore_deduct_cents` 不因争议金额放大；R3 拒绝执行） | 争议不进入本期扣款（P6） |
| **验收期望值靠手算填写、与设计正文/同组 token 不自洽（本单 Rev 1 → Rev 2）** | 计划正文改了公式，合同表未同步重算 | 同一语义的两个量（`damage_deducted` vs `undisputed_deductions`）被写成一个 token；guard 放置位置与断言互相排斥；面板口径（不扣逾期）被当成结算口径 | 合同行只写期望值、不写「该值由哪个公式/夹具推演」 | 其它结算/退款类计划的矩阵与合同 | 计划层（§1.3 数量表 + §1.5 口径说明 + Assertions derived values） | R2/R3/R6/R7 每个期望值均给出 `= A − B` 的推演式；任一不自洽即 FAIL | 合同期望值必须写推导式（derived values 段）；实现前 `/work` 先按夹具推演一次，冲突回 Architect（本次机制生效） |

### Files

实现与测试：

- `backend/services/settlement_dispute.go`（新增：`SplitDisputedDeductions` + 争议状态常量）
- `backend/services/settlement_calculator.go`（`:298-310` 改调单一出口）
- `backend/services/settlement_dispute_test.go`（新增）
- `backend/handlers/settlement_dispute.go`（新增：`loadOrderDispute` / `holdForDispute` / `ErrSettlementDisputePending`）
- `backend/handlers/user_settlement.go`（`computeSettlement` 接线 + `executeRefund`/`ConfirmSettlement`/`StaffRefundOrder` 挂起 + breakdown/result 字段）
- `backend/handlers/order.go`（`buildDamagePanelData` 隔离 + 新字段）
- `backend/handlers/settlement_dispute_3291_test.go`（新增：R2–R6 用例 + token 打印）
- `scripts/verify-3291.sh`（新增证据 runner，`source scripts/verify-lib.sh`）

文档：

- `docs/spec/api/api.md`（Core Update）
- `docs/cases/cases.md`
- `docs/cases/settlement-refund-spec-v2.md`

证据产物：

- `docs/evidence/3291/plan.md`
- `docs/evidence/3291/R1-services-dispute.txt`
- `docs/evidence/3291/R2-compute-dispute.txt`
- `docs/evidence/3291/R3-exec-guard.txt`
- `docs/evidence/3291/R4-supplement.txt`
- `docs/evidence/3291/R5-no-dispute-regression.txt`
- `docs/evidence/3291/R6-damage-panel.txt`
- `docs/evidence/3291/R7-docs.txt`
- `docs/evidence/3291/R8-build.txt`
- `docs/evidence/3291/evidence.json`
- `docs/evidence/3291/pre-ready-3291.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 业务语义 = `docs/cases/settlement-refund-spec-v2.md` P6/§3/§8/T24（`target_semantics`）；② 申诉行形状与状态 = `backend/handlers/appeal.go:543-556`（submit）与 `:229-345`（resolve）实测代码；③ 生产扣款/退款权威 = `backend/handlers/user_settlement.go:793` 的 `computeSettlement` + `services.ComputeRefundSpec`（`#2424`）；④ 计算器 → 执行器链路（#2359/#2360/#2361）**当前无生产调用点**（§0 第 3 行 grep），本单不把它当权威。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'DisputedAmountCents\|loadOrderDispute\|settlement_hold' origin/develop -- 'backend/**/*.go'`；若 `origin/develop` 已出现其它实现（例如别人已接线 dispute），**停止**并写 `root_cause: plan_stale` → `escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。
- **期望值推演规则（Rev 2 新增，防止再次 `fixture_mismatch`）**：动手写测试前，先按 §1.3 数量表把 R2/R3/R4/R5/R6 的每个 token 用「夹具值 + 代码公式」推演一遍；任一 token 与本计划不符 → **停**并写 `root_cause: plan_gap` + `plan_delta:` 走 `escalation_router.sh`，不得改断言迁就实现，也不得改实现迁就断言。
- **损坏/缺失输入的拒绝规则**：`disputed > total deductions` → 报 `ErrSettlementInvalidInput`（**不 clamp**）；`appeals`/`damage_reports` 查询失败 → `computeSettlement` 按「定损全额挂起」并 `log.Printf`，执行侧三类入口（`executeRefund` / `ConfirmSettlement` / `StaffRefundOrder`）返回显式错误（409/500），**任何情况下不得把查询失败当「无争议」而扣款**；`damage_amount IS NULL` → 争议金额 0 但挂起状态仍为 pending。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3291/plan.md --checklist` 与 `--lint-plan`（token 只从合同表照抄）；`go test ./backend/handlers -list 'TestComputeSettlement_DisputeIsolation_3291|TestExecuteRefund_DisputePendingBlocked_3291|TestAppealResolved_SupplementarySettlement_3291|TestComputeSettlement_NoAppealFullDeduction_3291|TestDamagePanel_DisputeIsolation_3291'` 与 `go test ./backend/services -list 'TestSplitDisputedDeductions_3291|TestSettlementCalculatorDisputeIsolation_3291'` 必须非空（零匹配 → 判红，不得 skip）。
- **静态扫描盲区**：`damageDeducted` 的消费者靠 `grep -n 'damageDeducted' backend/handlers/user_settlement.go` 穷举（§0 已列 6 处扣款侧 + 2 处展示侧）；若实现时发现第 7 处（例如新分支），必须回本计划补行，不得私自扩大或遗漏。
- **核心文档一致性**：命中 `docs/spec/api/api.md` → 已登记 `## Core Update`；`docs/cases/cases.md`、`docs/cases/settlement-refund-spec-v2.md` 与 `AGENTS.md` 无冲突（`AGENTS.md` 未定义争议扣款口径）。
- **检查模块**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`；`api-path-check` 记录 `SKIP:NOT_APPLICABLE`（无路由变更），`contract-check` 适用（§1.3/Decision Lock D-5）；`WARN:CHECK_CAP` 为截断提示，不忽略：被截断模块中与本单可能相关的 `silent-error-check` / `reachability` 以**内联最小步骤**执行 —— 静默错误：三类执行入口与 `computeSettlement` 的查询失败路径均显式 log/返回错误（R2/R3 断言）；可达性：`loadOrderDispute` 的入参来自真实申诉行（R2 用 handler 同形夹具造行），`holdForDispute` 在 `ConfirmSettlement`/`StaffRefundOrder` 中位于白名单**之前**，故在 `damage_appealing + pending appeal`（`SubmitAppeal` 真实产生的状态）下可达，非死代码。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 语义权威 = `target_semantics`（v2.3 P6/§8/T24）：争议金额挂起、只扣未争议 | Architect（本单） | 规格 v2.3 已定稿（Q1–Q17 确认）；计算器 `checkSettlementInvariant` 注释同样引用 §8/P6 | 若 Owner 改判「争议期也全额扣」，本单 abort，另立合同 |
| D-2 接地点 = 生产 `computeSettlement`，**不**接线 `SettlementExecutor` | Architect（本单） | `#2359/#2360/#2361` 在生产零调用（§0 第 3 行）；生产退款权威是 `#2424` 的 `ComputeRefundSpec` 路径；接线 executor 属 `#2268` P4/P5 后续（见 Out of Scope） | 若审计要求「必须改成执行器路径」，回 Architect → 拆 foundation 单（executor 接线），本单降级为 calculator 侧 contracts |
| D-3 「补结算」生产实现 = **争议期挂起不落 settlement，结案后一次结算** | Architect（本单） | `settlements` 表 1:1（无版本列，`ConfirmSettlement` 409 阻止第二行）；版本化冲正只在 `settlement_calculations`（executor 专用） | 若要求「先结算未争议 + 结案后差额版本」，需 schema 变更（另立 Issue），本单不扩 schema |
| D-4 fail-closed：查询失败 → 定损全额挂起 + 执行侧显式错误 | Architect（本单） | Red line「禁止静默吞错」；争议金额不得「未确认即扣」 | 若 Owner 要求「查询失败按无争议处理」→ 需书面裁定并改 R2/R3 负例，否则不得实施 |
| D-5 **不改** `RefundSpecInput` 契约（不加争议字段） | Architect（本单） | `settlement_refund_spec.go:38` 已定义 `OtherFeeCents` 为「本期无争议额外费用」，正确做法是调用方排除 | 若实现期发现必须新增字段 → 回 Architect（会牵动 `#2424` 契约与 R2 场景回执），本单不擅自扩字段 |
| D-6 不新增 DB 列/migration（争议字段进 breakdown JSONB + 既有 result 结构） | Architect（本单） | `settlements.breakdown` 已是 JSONB 且是 preview/confirm 的持久化载体（`#1738 P2` 审计行）；本单无 schema 需求 | 若审计要求独立列（可查询/报表）→ 另立 Issue（含 migration up/down + 预生产验证），本单不扩 |
| D-7 前端展示不新增（Out of Scope），后端字段已提供 | Architect（本单） | 申诉结果页（`Payment.jsx type='appeal'`）只在**结案后**渲染；申诉期的错误金额来自后端 `damage_deducted`/`refund`，本单修正后前端自动正确（争议期「损坏扣款」行因 `damage_deducted=0` 自动隐藏）；H5/weapp 双端新增文案行属增强 | 若 Owner 要求显示「申诉中金额挂起」文案行 → 按 §7.2a 另立 Follow-up（含双端 render 证据），不改本单合同 |
| **D-8 执行侧 guard 放在状态白名单之前（Rev 2 采纳 Packet 选项 B）** | Architect（本单） | §0 已证「pending 申诉 ⇒ order 必为 damage_appealing」⇒ 白名单之后不可达；前移后 409 可达且文案可行动 | 若审计认为「不应改变非白名单状态的错误码」，回 Architect 改回选项 A（删除两处 handler guard，只保留 `executeRefund` 防线，并把 api.md 的 409 条目撤下），不得两边都要 |
| **D-9 面板口径保持「不扣逾期」（Rev 2）** | Architect（本单） | `order.go:317` 既有口径，且 `#1852 B2` 拍板的是「若答应需补缴多少」；本单只把 `damage` 项换成未争议部分 | 若 Owner 要求面板与结算对齐（扣逾期）→ 另立 Issue（影响订单详情与通知详情两个入口 + 双端渲染证据），本单不改 |

## Out of Scope

- **`SettlementExecutor` 生产接线**（#2359/#2360/#2361 → handler）：属 `#2268` P4/P5 分期；本单目标是让生产路径符合 P6/§8，而不是迁移执行器。
- **新增 `settlements` 列 / migration**（`disputed_amount_cents` 等落列）：需要 up/down 迁移 + 预生产验证，另立 Issue（Decision Lock D-6）。
- **前端新增「申诉中金额挂起」文案/样式**（`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`）：本单不改 UI；后端已提供 `disputed_amount_cents` / `settlement_hold`，文案与双端 render 证据另立 Follow-up（Decision Lock D-7）。
- **面板公式改为同时扣减逾期**（`backend/handlers/order.go:317`）：属口径扩张，见 D-9，另立 Issue。
- **申诉裁决状态机本身**（`SubmitAppeal`/`ResolveAppeal`/`AgreeDamage` 的流转与通知）：不改；本单只消费其结果。
- **`computeDamageRefund`（`backend/handlers/damage_refund.go`）**：服务于 `pending_damage_response` 的「若答应需补缴多少」口径（`#1852 B2` 产品拍板）与 `AgreeDamage`，无 pending 申诉参与，保持原样。
- **预生产 12 场景回执复跑**（`#2363` / `#2458` window gate）：不属本单；争议场景的生产化复验若需要，由 `/review` 按 §7.2a 另立 Follow-up。
- **其它申诉类型**（维修 `object_type=repair_request`，`repair_admin.go:148`）：不参与租赁结算，不做争议隔离。

### Workload

- Size: M
- Basis: 6 个后端源文件（其中 3 个新增：services 纯函数 + handlers loader + 两个测试文件）+ 3 份文档 + 1 个证据 runner；8 条合同行（R3 增加 1 组对照断言、R6 增加 1 条差额推导）；无 migration、无外部依赖、无前端改动；全部围绕同一语义（P6 争议隔离）的跨层接线
- Confidence: high

## 执行顺序与依赖

无前置 Issue（`## Dependencies`：无）。不拆分：本单是**单一语义**（争议隔离）在生产路径的接线，拆分只能按层切（services / handlers / docs），会产生强制性前后依赖且每层都不可独立验收（§7.2a 冻结合同下反而增加返工）。

### 证据来源

- `docs/cases/settlement-refund-spec-v2.md` §3/§5（T24）/§8（争议隔离）/§9（版本与状态机）
- `docs/evidence/2363/R2-owner-receipt.md`（既有声明：「争议（T24）只能用计算器级 fixture，handler 未接线」——即本单要消除的缺口）
- Issue #3291 comment #2（`/work` 的 Investigation Packet：3 处期望值与设计冲突 + 实测 token）
- 代码实测：`backend/services/settlement_calculator.go:298-310,455-483`、`backend/handlers/user_settlement.go:163-166,179,379,793-1016,1163,1181,1289,1303-1311,1343-1351,1508-1530,1886-1889`、`backend/handlers/order.go:264-340`、`backend/handlers/appeal.go:229-345,511,543-556`、`backend/services/settlement_refund_spec.go:38,120-140`

## Replay Availability

- 本单证据为**仓库内可复跑的 Go 定向测试 + 静态计数**，无需 session / `.rpt` / `.dat` 回放：执行者与审计员共用同一仓库与同一测试库名（`tuneloop_test_3291`），产物以文本形式入库（每个文件 < 1 MiB），无需 Seafile。
- 复跑命令：`for r in r1 r2 r3 r4 r5 r6 r7 r8; do bash scripts/verify-3291.sh $r; done`（产物路径见 `### Evidence Contract`）；DB 为一次性测试库，不保留数据、不影响开发库。
- 上一轮（Rev 1）实现留在 `/work` 的 worktree 中未提交，Rev 2 只改期望值与 guard 位置；`/work` 重启时先用 `plan-source.sh --issue 3291 --fresh` 确认计划已更新为 Rev 2。

*Model: deepseek/deepseek-flash*

