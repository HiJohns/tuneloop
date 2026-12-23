## Accepted Plan (Rev 1)

Issue: #3710 — [Task] Decouple settlement state and pending obligation gates
Checks-Index: v1
Tags: code:go, code:js, ui, doc, api-contract

> **selector（唯一权威）**：`bash scripts/select-checks.sh --tags "code:go,code:js,doc,ui,api-contract,status:todo" --files "<planned files>" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签（登记于 Decision Lock D12）；`WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,frontend-diag.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 `go build/test`、`npm`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **前置单**：Issue 正文声明的前置 #3709 已 `status:done` 并合入 `origin/develop`（merge `82c1f9ffb`），本计划只消费其统一分账户字段/`ComputeRefundSpec`/`computeSettlement` 结果，不重定义公式或字段。

## 0. 现状与根因（只读核对，baseline `origin/develop` `9f137a0b0`，已含 #3709）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | `ConfirmSettlement` / `StaffRefundOrder` 在结算后无条件把订单置 `completed`、把 `instruments.stock_status` 写 `available`；`executeRefund` 无条件 `deposit_refunded=true` | `backend/handlers/user_settlement.go:147-360,403-620,2293-2420` | 现金退款回调未到即显示完成；旧单/重租乐器库存被财务路径覆盖；补缴未付时 `deposit_refunded` 提前为真 |
| F2 | 现金退款仅在 `executeRefund`/`initiateCashRefund` 中发起；`REFUND.SUCCESS` 回调只更新退款流水与 `settlements.refund_status=completed`，不推进订单状态、不写 `deposit_refunded`、不发结算/失败通知 | `backend/handlers/user_settlement.go:2420-2500`；`backend/handlers/wechatpay_callback.go:65-130` | 退款成功/失败与订单展示不同步，无失败重试通知 |
| F3 | 金额定稿时 `AgreeDamage`/`ResolveAppeal`/`InspectReturn(good)` 仍要等员工退款/执行退款才创建 pending `payment_shortfall`；`AgreeDamage` 仍创建 pending `damage` 记录；`ResolveAppeal` 在 `deposit_refunding` 分支不落最终结算快照 | `backend/handlers/appeal.go:632-870,207-470`；`backend/handlers/warehouse.go:528-820`；`backend/handlers/user_settlement.go:255-285,490-575` | 补缴显示/支付被退款动作阻塞；`damage` 待支付不在统一义务谓词中；补缴与退款顺序耦合 |
| F4 | `GET /api/orders/:id` 仅当订单状态在 `returning/pending_damage_response/damage_appealing/deposit_refunding` 时才返回 pending `payment_shortfall`；#1838 历史残留 pending 行没有统一判定/reaper | `backend/handlers/order.go:623-641` | 完成后补缴被隐藏、无「去补缴」入口；历史 waived/已关闭残留可能被误暴露 |
| F5 | `order_payment_records` 的 `payment_shortfall` 查询分散在账号注销（含 `renewal` 旧欠款）、`CreateOrder`/`BatchCreateOrder` 无义务门禁；续租无待补缴提示；`expired` 订单不在账号注销 active 状态集内 | `backend/handlers/user_account_cancel.go:84-86,187-190,275-295,485-530`；`backend/handlers/user_rental.go:511-680,1111-1320`；`backend/handlers/renewal.go:29-40,134-230,227-430` | 新租/批量/注销未统一拦截；旧 `renewal` 欠款误拦；逾期未还漏拦；续租页面无提示 |
| F6 | 多个财务/结算路径写 `stock_status=available`：`wechatpay_callback.go` 补缴到账、`user_settlement.go` Confirm/StaffRefund、`deposit_refund_scheduler.go` 超时关单、`appeal.go` AgreeDamage/ResolveAppeal 按结算结果写 available | `backend/handlers/wechatpay_callback.go:467-500`；`backend/handlers/user_settlement.go:338-345,2405-2412`；`backend/services/deposit_refund_scheduler.go:130-145`；`backend/handlers/appeal.go:371,820` | 乐器已重租/维修中/预留时被财务路径覆盖为 available |
| F7 | `RestorePointsByTransaction` 返回实际恢复额，但 `ConfirmSettlement`/`executeRefund`/`refundOrderPoints` 忽略返回值，失败只 `log.Printf` 继续落 settlement/退款/取消订单；`refundOrderPoints` 无 error 返回且不在事务内 | `backend/handlers/user_settlement.go:235-245,474-485`；`backend/handlers/order.go:2013-2029`；`backend/services/point_batches.go:183-220` | 乐币未实际退还仍标记已退；取消订单/结算出现半成功 |
| F8 | 通知标题混用：「押金退还通知」「押金已退还」「租赁完成」「定损付款通知」；补缴通知在 AgreeDamage 中混合退款/退乐币内容；退款成功/失败无独立通知 | `backend/handlers/appeal.go:716`；`backend/handlers/warehouse.go:730-790`；`backend/services/deposit_refund_scheduler.go:145-160`；`backend/handlers/user_settlement.go:545-575`；`backend/handlers/wechatpay_callback.go:510-555` | 用户难以区分结算/补缴/退款；通知相互绑定 |
| F9 | 前端 `deposit_refunding` 标签均为「押金退款中/押金退还中」；员工退款成功 toast 后本地强制 `completed`（#3619）；`refund_status` 未区分 `refunding`/`failed`；完成态订单的待补缴 CTA 依赖后端字段 | `frontend-mobile/src/pages/OrderDetail.jsx:42,73,273-305,980-1006`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:39,52,271-292,713-733`；`frontend-pc/src/utils/orderStatus.js:14,32`；`frontend-pc/src/pages/OrderDetail.jsx:372-380`；`backend/handlers/order_events.go:44-45` | 用户可见文案仍「押金退款中」；员工端提前显示完成；完成后补缴不可见 |
| F10 | 既有测试固化了旧语义：#1767 库存恢复、good inspect/StaffRefund 立即 completed、`deposit_refunded` 立即 true、#1838 历史 pending、`damage` pending 记录、#3619 员工退款立即完成等 | 见下方「被翻转的既有断言」表 | 新语义下必须同步翻转/更新，否则测试绿灯掩盖旧语义 |
| F11 | `#3709` 已提供 `computeSettlementWithDamageOverride`/`ComputeRefundSpec` 分账户字段（`points_account`/`cash_account`/`payable_account`/`net_cash_cents`/`net_cash_direction`）与 `computeDamageBreakdown` 单源；现有 `settlement.refund_status` 为 varchar(20) 无 CHECK 约束，`orders.deposit_refunded` 为 bool，`order_payment_records` 已有 `order_type/status` 字段 | `backend/handlers/user_settlement.go:810-1180,1780-1960`；`backend/handlers/damage_refund.go:13-80`；`backend/models/models.go:272,302-315,426-460` | 本单无需新增列/迁移；可复用现有模型与状态值 `pending/refunding/completed/failed` |
| F12 | 新租订单入口经路由核对仅 `POST /api/user/orders` 与 `POST /api/user/orders/batch`；`POST /api/user/pending-orders` 只是未实名缓存，不发出乐器；续租 `loadOrderForRenewal` 已允许 `in_lease`/`expired`，`applyRenewalSideEffects` 将 `expired` 更新为 `in_lease` | `backend/main.go:765,779`；`backend/handlers/user_rental.go:511,1111`；`backend/handlers/pending_order.go:36`；`backend/handlers/renewal.go:65-90,460-490` | 硬拦截落在 CreateOrder/BatchCreateOrder；续租只提示不拦截；续租成功自然清除逾期义务 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 范围 | 具体修改步骤 |
|---|---|
| §1 金额定稿与补缴义务解耦 | 新增 `settlement_lifecycle.go`：在定损接受（AgreeDamage）/申诉终裁（ResolveAppeal）/good 验收（InspectReturn）等金额定稿入口同一事务内 `computeSettlement` 生成/复用最终结算快照；`net_cash<0` 立即幂等创建 pending `payment_shortfall`（金额 = `-net_cash`，写结构化通知），不再等员工点退款；订单完成与补缴到账解耦（无现金退款侧待处理即 completed，pending shortfall 保留）；`GetOrder` 去掉状态白名单，按真实义务暴露 `settlement.payable_shortfall`；历史残留 pending 行由统一 reaper 关闭（#1838 意图保留） |
| §2 退款状态与完成时点 | `settlement.refund_status` 统一 `pending/refunding/completed/failed`：现金退款提交后 `refunding`（等待 `REFUND.SUCCESS`），回调成功置 `completed`；发起失败置 `failed` 并保留重试；仅退乐币（无现金退款）在乐币恢复成功后直接 `completed`；`orders.deposit_refunded` 只在退款侧完成且无真实 pending shortfall 时置 true（移除无条件写入；含 scheduler/loss/terminate 同族守卫）；补缴到账只关闭 shortfall 记录/重算结算，退款回调只更新退款侧，互不覆盖；员工执行退款后按 `refund_status` 展示处理中/失败/已完成 |
| §3 待补缴义务定义与全平台门禁 | 新增 `backend/services/settlement_obligations.go` 唯一谓词/服务：仅 ①`order_payment_records.order_type='payment_shortfall' AND status='pending'`（按 `orders.user_id` 关联用户并做真实未结清判定）②`orders.status='expired'` 或 `in_lease AND end_date < 今天`；排除普通未支付/damage/loss/repair/renewal pending；查询失败 fail-closed；接入账号注销 40922（收敛旧 `payment_shortfall`+`renewal` 手写 SQL，保留既有 pending settlement_refund 退款在途保护）、CreateOrder、BatchCreateOrder；续租 CalculateRenewal 返回 `pending_obligations`/`has_pending_obligations` 提示但不阻止，ConfirmRenewal 不拦截，`expired→in_lease` 自然清除逾期义务 |
| §4 乐器库存与结算解耦 | 移除 `wechatpay_callback.go` 补缴分支、`user_settlement.go` ConfirmSettlement/StaffRefundOrder、`deposit_refund_scheduler.go` 的 `stock_status` 写入；移除 `appeal.go` AgreeDamage/ResolveAppeal 以结算结果写 `available` 的分支（维修完成/人工上架控制）；保留物理库存路径（InspectReturn/维修/取消/丢失/人工上下架）；新增回归断言财务路径在 `available/rented/maintenance/reserved` 任意状态下均不改 `stock_status` |
| §5 乐币恢复 fail-closed | `ConfirmSettlement`/`executeRefund`/`refundOrderPoints` 统一校验 `RestorePointsByTransaction` 返回的实际恢复额 == 应退点数；不足/失败返回 error 并回滚整个事务（不落 settlement/退款/取消/状态变更）；取消订单 `CancelOrder`/`CancelOrderByCustomer`/`StaffCancelOrder` 的积分恢复纳入事务；只有恢复成功才保留 `gift_points_refunded` 并展示已退 |
| §6 通知独立 | 结算/退款通知标题统一「结算通知」；正文按实际账户状态分列 `退乐币`/`退现金`/`补现金`（有几项写几项，不写「仅」）；补缴通知只围绕补缴义务（不提退款进度/自动完成），补缴到账独立发「补缴成功」且与退款是否发起/完成无关；退款成功/失败通知与补缴通知相互独立、可幂等去重 |
| §7 测试与文档 | 新增 5 个后端测试文件 + 1 个 scheduler 测试 + 1 个前端 page-smoke 测试，更新下方「被翻转的既有断言」；`scripts/verify-3710.sh` 产出 R1–R9 持久证据；同步 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/cases.md`、`docs/cases/settlement-accounting-rules.md`、`docs/cases/settlement-refund-spec-v2.md`、`docs/cases/lease.md`、`docs/cases/instrument-loss.md` |

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 账号注销 40922 旧两源含 `renewal`；订单详情只在未结清态返回 `payable_shortfall`；退款回调/结算完成语义未写；新租无 40922 | 更新 `POST /api/user/account/cancel` 40922 来源为统一义务（`payment_shortfall` + `overdue_order`）+ 保留 `settlement_refund`；`POST /api/user/orders`、`POST /api/user/orders/batch` 增加 409/40922 `{reason:"pending_obligations",count,items:[{type,order_id,order_no,amount,status}]}`；`GET /api/orders/:id` 完成后仍返回真实 `settlement.payable_shortfall`；`settlement.refund_status` 枚举 `pending/refunding/completed/failed` 与 `orders.deposit_refunded` 时机；`POST /api/appeals/:id/agree`、`PUT /api/appeals/:id/resolve`、`PUT /api/warehouse/orders/:id/return-inspect` 定稿即落快照/补缴；`POST /api/wechatpay/notify` REFUND.SUCCESS 更新结算/订单/通知；`POST /api/orders/:id/renewal/calculate` 返回 `pending_obligations`/`has_pending_obligations` 不阻断 | API 契约必须与统一义务/状态机/通知一致 |
| `docs/spec/ui/ui.md` | 状态表写 `deposit_refunding` = 押金退款中；#3619 写员工退款成功即完成；订单详情退款状态未列 refunding/failed；续租无提示 | 状态表改「结算处理中」；订单详情退款状态展示 `refunding=退款处理中`/`failed=退款失败`/`completed=已退款|无需退款`/`pending+shortfall=待补缴`；员工退款后按回调结果展示处理中/已完成（不本地强制 completed）；完成后仍展示需补缴/去补缴；续租页显示待补缴提示不阻断 | UI 文案与状态机/退款回调一致 |
| `docs/spec/features.md` | §订单完成结算写 `deposit_refunding` 超时兜底/完成结算语义与旧状态机耦合 | 更新「订单完成结算」：金额定稿即结算快照/补缴义务；completed 与补缴解耦；现金退款以 REFUND.SUCCESS 为准；库存只由物理生命周期控制；乐币恢复 fail-closed；通知独立 | 核心功能描述与实现一致 |
| `docs/cases/cases.md` | 状态图/表格写 `deposit_refunding` 员工点退款→completed、押金退款中；补缴流程写回退 returning 等补缴；#1838 残留语义 | 更新状态图与状态表：`deposit_refunding`=结算处理中，REFUND.SUCCESS→completed；补缴 pending 立即创建且不阻塞完成；无现金退款/仅乐币立即完成；通知/义务门禁/库存解耦用例口径 | 用例文档同步 |
| `docs/cases/settlement-accounting-rules.md` | §4 补缴闭环只写支付回调闭环，未写定稿即创建/完成后仍可补缴/历史残留 reaper；§10.7 状态机未含 refunding/failed/库存解耦 | 补充 §4 补缴义务定稿即建/幂等/reaper、完成后可见可付；§10.7 状态机、回调/失败重试、deposit_refunded 时机、库存解耦、乐币 fail-closed | 记账规则与状态机一致 |
| `docs/cases/settlement-refund-spec-v2.md` | §9 状态机/§20 资金执行写 `net_cash=0` 直接 completed，未区分现金退款 pending 与补缴 pending | 更新资金执行/状态机说明：net_cash>0 退款中（refunding）待回调 completed；net_cash<0 补缴 pending 不阻塞完成；仅乐币恢复成功即 completed；deposit_refunded 延迟置位 | 规格与实现一致 |
| `docs/cases/lease.md` | L-04/L-06 多处写 scheduler 自动退款/员工退款立即完成/押金退款中 | 更新 L-04/L-06 相关表格/流程：label 结算处理中、退款回调完成、scheduler 不提前改库存/完成、补缴不阻塞完成、通知独立 | 租赁用例同步 |
| `docs/cases/instrument-loss.md` | 押金 `deposit_refunded` 写「实际退押金或结清时置 true」但未写现金退款回调前 | 补充丢失退款 pending 时 `deposit_refunded=false`，REFUND.SUCCESS 后置 true（diff=0 可直接结清） | 丢失流程同族 deposit_refunded 语义 |

> 不改 `docs/topics/iam/iam.md`（symlink）、`docs/spec/permissions.md`（无相关权限变更）；不改 `README.md`（无运行命令/接口清单变化）；`docs/cases/h5-weapp-differences.md` 两端均改同一标签/状态展示，无新增可接受差异。

## 1. 实现设计（实现前锁定）

### 1.1 统一义务谓词/服务（新 `backend/services/settlement_obligations.go`）

- 导出：
  ```go
  type PendingObligation struct {
      Type    string `json:"type"`     // payment_shortfall | overdue_order
      OrderID string `json:"order_id"`
      OrderNo string `json:"order_no,omitempty"`
      Amount  int64  `json:"amount"`   // 分；overdue_order=0
      Status  string `json:"status"`   // pending | expired
      EndDate string `json:"end_date,omitempty"`
  }
  func ListPendingObligations(db *gorm.DB, localUserID string, now time.Time) ([]PendingObligation, error)
  func ReapStaleShortfallRecords(db *gorm.DB, localUserID string) (int64, error)
  ```
- **唯一查询口径**：短补缴必须 `JOIN orders o ON o.id = r.order_id WHERE o.user_id = ?`（绝不使用 `r.user_id`，覆盖历史 IAM-sub/local-id 混存）；`r.order_type='payment_shortfall' AND r.status='pending' AND r.type='payment'`；逾期必须 `o.user_id=? AND (o.status='expired' OR (o.status='in_lease' AND o.end_date < ? today))`。按 `order_id` 去重（同单多笔 prepay pending 只返回一条；金额取真实未结清结算快照的 `cash_shortfall` / 待补缴记录，不重复累加）。
- **真实未结清 vs 历史残留**：对每个 pending shortfall 候选加载订单最新 `settlements` 与 `order_payment_records`：①若存在同订单在 pending 行之后（`created_at >= pending.created_at`）的 `order_type IN ('payment_shortfall','damage') AND status IN ('paid','closed')` 记录 → 历史残留；②若 settlement 有分账户 breakdown 且 `cash_account.net_cash_cents >= 0`（或 legacy `net_cash >=0` 且 `payable_shortfall<=0`）→ 残留；③订单 `cancelled/transferred` → 残留。`ReapStaleShortfallRecords` 幂等把残留行 `status='closed'`（UPDATE WHERE status='pending'），`ListPendingObligations` 先调用 reaper（失败 fail-closed 返回 error），只返回真实义务；旧数据无 settlement/无分账户字段但无 paid/closed 记录时按真实处理（兼容历史 pending）。
- 查询任一错误（含 reaper、orders/records/settlement 读取）→ 返回 error；所有调用方 fail-closed（HTTP 500/50000，不执行写操作/不创建订单/不注销）。
- 统一响应数据（复用 40922）：`{"code":40922,"message":"存在待补缴或逾期未归还义务，请先处理","data":{"reason":"pending_obligations","count":N,"items":[PendingObligation...]}}`；账号注销保留 `reason:"unsettled_bills"` 并合并既有 pending `settlement_refund` 项（`{type:"settlement_refund",order_id,amount,status}`），保证前端/既有 #3168 契约兼容。
- 接入：
  - `CancelAccount`：40921 active orders 检查后，调用 `ListPendingObligations` + 既有 pending settlement_refund 查询；合并为 40922（`items` 含 `payment_shortfall`/`overdue_order`/`settlement_refund`）；删除 `accountCancelArrearsOrderTypes` 的 `renewal` 与手写 user_id 查询；查询失败 500。
  - `CreateOrder` / `BatchCreateOrder`：`EnsureLocalUser` 成功后、身份/库存/交易前调用 `ListPendingObligations(db, userID, now)`；有义务 → HTTP 409 code 40922 上述 data，零写入；无义务 → 原流程不变；查询失败 500。
  - `CalculateRenewal`：调用义务服务（`order.UserID`），响应 `RenewalCalculateResponse` 增加 `PendingObligations []services.PendingObligation` 与 `HasPendingObligations bool`；不拦截（不调用 gate）；查询失败 500 fail-closed。`ConfirmRenewal` 不加拦截；`applyRenewalSideEffects` 现有 `status=in_lease` + `end_date` 更新使逾期义务自动消失（测试覆盖）。
  - 不拦截路径保持：支付/补缴支付/订单详情/通知/发票/合同/取消/归还/维修售后；`GET /api/orders/:id` 仅读真实 shortfall 用于展示（见 1.2）。

### 1.2 结算定稿与补缴解耦（新 `backend/handlers/settlement_lifecycle.go`）

- 核心函数（事务内，所有定稿入口复用）：
  - `finalizeSettlementTx(tx *gorm.DB, order models.Order, damageOverrideCents *int64, trigger string) (*settlementResult, *models.Settlement, error)`：
    1. 调用 `computeSettlementWithDamageOverride(order, tx, damageOverrideCents)`（#3709 唯一计算源；失败返回 error 回滚）。
    2. 若该订单已有 settlement 且非 `failed` 则复用/保持（幂等）；否则创建 `settlements`（`CashRefundable=max(0,net_cash)`、`RefundStatus` 初始由下一步决定、`Breakdown` 存完整分账户快照）。
    3. 乐币恢复：`GiftPointsRefunded>0` 时按 rent paid 记录 transaction 调用 `RestorePointsByTransaction`，**校验实际恢复额 == 应退点数（分）**；不等/错误 → 返回 error（调用方事务回滚）；仅成功后才保留 settlement 的 `GiftPointsRefunded`；无 rent 记录且应退 >0 → error（不得静默跳过）。
    4. 若 `net_cash<0`：调用 `ensurePendingShortfallTx`（按订单幂等检查真实 pending；无则创建 `order_payment_shortfall` 记录金额 `-net_cash`，`status='pending'`，并创建只围绕义务的「订单需补缴」通知；有则复用）；不再创建/依赖 pending `damage` 记录。
    5. 退款侧：`net_cash>0` 调用 `initiateCashRefund`（若已有同订单同金额未失败 refund record/refunding 则幂等不重复）；成功提交 → `settlement.RefundStatus="refunding"`；失败 → `settlement.RefundStatus="failed"` 并记录失败退款流水 + 失败「结算通知」；`net_cash<=0` → `settlement.RefundStatus="completed"`（无现金退款；仅乐币恢复成功后即完成）。
    6. 订单/押金状态：`applyOrderSettlementStateTx(tx, order, settlement)`：
       - `refund_status IN ('pending','refunding','failed')` 且存在现金退款动作 → 订单 `deposit_refunding`（用户可见「结算处理中」），`deposit_refunded=false`；
       - `refund_status='completed'` → 订单 `completed`（补缴 pending 不阻塞完成）；`deposit_refunded=true` 仅当 `ListPendingObligations` 无该订单真实 pending shortfall（否则 false，待补缴到账后由回调/重算再置）；
       - 不写 `instruments.stock_status`。
    7. 失败时返回 error；调用方按入口决定是否回滚（乐币恢复失败必须回滚；现金退款 API 失败保留 failed 状态/退款流水与失败通知以便重试，不静默）。
- 各入口改造：
  - `AgreeDamage`：damage 状态更新、damageReport 保存、最终金额定稿在同一事务/同一链路调用 `finalizeSettlementTx`（`damageOverrideCents=damageAmount`）；`net_cash<0` 返回 `payment_required=true, amount=payYuan, payment_type:"payment_shortfall"`（不再创建 pending `damage` 记录，out_trade_no 可省略/空）；`net_cash>=0` 返回 order_status 为 `completed`（仅乐币/无退款）或 `deposit_refunding`（现金退款 pending）；移除 `stock_status=available` 写入；客户通知改「结算通知」（按账户分列）或补缴通知（仅义务）；员工通知按需保留「待退款」动作（标题/正文随状态）。
  - `ResolveAppeal`：终裁（no_damage/adjust/confirm）在同一链路 `finalizeSettlementTx`（`damageOverrideCents=finalCents`）；`net_cash<0` 立即创建 pending shortfall 且订单 completed；`net_cash>0` 订单 `deposit_refunding` 等待回调；仅乐币/无退款 completed；移除 `stock_status=available` 写入；通知按「结算通知」分列或补缴通知；action_data 保留分账户字段（`net_cash`/`points_refund`/`net_cash_direction`）并新增 `payment_type`/`pending_shortfall` 字段兼容前端。
  - `InspectReturn(good)`：验收写入 DamageReport/照片/overdue/物理 `stock_status=available`（物理验收允许）后，调用 `finalizeSettlementTx`（damageOverride=nil/0）；`net_cash<0` 创建 pending shortfall 且订单 completed；`net_cash>0` 订单 `deposit_refunding` 等回调；仅乐币/无退款 completed；移除 `#1799` 的「pending shortfall 阻止完成」逻辑（重复接收由状态 `returning` 校验拦截；完成后 pending shortfall 仍可见/可付）；good 完成通知标题「结算通知」并按账户分列（无退款项不写「仅」）；damaged 分支不变（物理 `stock_status=maintenance`）。
  - `ConfirmSettlement`：保留状态白名单/争议 guard/幂等 409；用 `finalizeSettlementTx` 替代手写 settlement 创建；不写 `stock_status`；`deposit_refunded` 走统一 helper；响应返回 `settlement_id/cash_refundable/gift_points_refunded/refund_status`（新增 `refund_status` 兼容前端）；现金退款 pending 时订单 `deposit_refunding` 而非 completed。
  - `StaffRefundOrder`：保留权限/站点桥/争议 guard/仅 `deposit_refunding`；若 settlement 已存在且 `refund_status='refunding'` → 幂等返回当前状态（不重复退款）；若 `failed`/无 settlement → 重试/首次 `finalizeSettlementTx`（现金退款成功提交保持 `deposit_refunding`，不提前 completed；`net_cash<=0` 则完成）；不写 `stock_status`；响应 `refund_status`/`receipt`；无 `deposit_refunded` 提前写。
  - `executeRefund`：保留函数签名供既有调用/测试，内部委托 `finalizeSettlementTx`（使用传入 tx；若外部 tx 为空则用 db），保持返回 `*settlementResult`；不再自行写 `deposit_refunded` 或 `stock_status`；shortfall 记录/通知由统一 helper 幂等创建；乐币恢复 fail-closed。
  - `GetOrder`：移除 `shortfallUnsettled` 状态白名单；调用 `services.ListPendingObligations`（或按 userID 查询）取本单真实 pending shortfall 并写入 `settlementData["payable_shortfall"]`（即使订单 completed）；`fee_detail`/refund_records 保持分账户字段；`GetOrder` 查询义务失败 → 500 fail-closed。
  - `payment_shortfall`/`damage` 支付回调：提取共享 `settleShortfallPaymentTx`：`addOrderCashPaid` 入账；关闭该单全部 pending `payment_shortfall`（`RowsAffected` 门控独立「补缴成功」通知）；`applyShortfallSettlement` 重算（超收退款走统一退款状态/通知）；订单状态若未 completed 且无现金退款待处理则 completed；**不写 stock_status**；不提前写 `deposit_refunded`；补缴成功通知不依赖退款是否发起/完成。
  - 历史残留 reaper：`GetOrder`/`ListPendingObligations`/`finalizeSettlementTx` 调用 `ReapStaleShortfallRecords`（幂等关闭 #1838 残留）；`ensurePendingShortfallTx` 先 reaper 再判断幂等，避免重复创建/重复暴露。

### 1.3 退款回调与失败重试（`backend/handlers/wechatpay_callback.go` + `settlement_lifecycle.go`）

- `processRefundCallback`（REFUND.SUCCESS）：保留 out_refund_no 锁/幂等；更新 `OrderRefundRecord=refunded`；若关联 payment 且有 order：
  - `addOrderCashPaid(-amount)`（保持既有净额回调记账）；更新该订单所有 `settlements`：`refund_status='completed'`、`updated_at=now`（只更新退款侧，不关闭/创建 shortfall）；调用 `applyOrderSettlementStateTx`：若订单 `deposit_refunding` → `completed`；若订单已 completed（补缴后超收退款）保持 completed；`deposit_refunded=true` 仅当无真实 pending shortfall；**不写 stock_status**。
  - 发送/幂等「结算通知」成功通知（按账户状态分列：退乐币/退现金/补现金，只有实际存在项；不写「仅」；action_data 带 `event:"settlement_refund_success"`/order_id/refund_id 供去重）；失败通知在 `initiateCashRefund` 失败分支发送（`event:"settlement_refund_failed"`，同退款流水去重，内容含「退款失败」并保留重试提示）。
  - 若关联 payment 无 order（历史/孤儿退款）保持原有仅更新流水行为（兼容）。
- 失败重试：`StaffRefundOrder` 对 `refund_status='failed'` 可再次调用（新建/复用失败流水，新 out_refund_no；成功提交 → `refunding` 等回调）；`deposit_refund_scheduler.go` 不再直接按押金全额退款/不再提前 `completed`/`deposit_refunded=true`/不改 `stock_status`/不发「押金已退还」；仅扫描超时 `deposit_refunding` 并记录告警（或只重试既有 failed 流水时也必须走统一回调状态，不直接置完成），测试断言零提前写。
- 状态展示：`GET /api/orders/:id` 的 `settlement.refund_status` 原样返回 `pending/refunding/completed/failed`，前端按 1.7 映射。

### 1.4 库存解耦（`user_settlement.go`/`wechatpay_callback.go`/`appeal.go`/`deposit_refund_scheduler.go`）

- 删除所有财务/结算路径 `instruments.stock_status` 写入：`ConfirmSettlement`、`StaffRefundOrder`、`wechatpay_callback` payment_shortfall 分支、`deposit_refund_scheduler`、`AgreeDamage`/`ResolveAppeal` 的 available 回写。
- 保留物理生命周期写：`InspectReturn`（good→available / damaged→maintenance）、维修完成/人工上下架/取消释放/丢失→lost/找回→available 等；不做条件式「已重租才保留」的特判，直接不写。
- 测试覆盖 `available/rented/maintenance/reserved` 四种 `stock_status`，财务路径执行前后完全相同；定损接受/申诉裁决不再把维修中乐器写 available。

### 1.5 乐币恢复 fail-closed（`user_settlement.go`/`order.go`/`settlement_lifecycle.go`）

- 新增 helper `restoreGiftPointsFailClosedTx(tx, order, expectedCents) error`：找到 rent paid 支付记录；调用 `RestorePointsByTransaction`；`err != nil` 或 `restored != expectedCents` → 返回显式 error（含 expected/actual）；禁止仅日志继续。
- `finalizeSettlementTx` 在创建 settlement/退款/补缴前执行该 helper；失败整个事务回滚（无 settlement、无 pending shortfall、无退款流水、订单状态/押金不变）。
- `refundOrderPoints(db, order) error`：prepaid 更新与 gift 恢复均返回 error；gift 恢复同样精确校验；调用方 `CancelOrder`/`CancelOrderByCustomer`/`StaffCancelOrder` 将订单取消、库存释放、状态历史、退款记录/积分恢复放入同一事务；失败回滚并返回 HTTP 500（中文文案「取消失败，请稍后重试」/「退款失败，请稍后重试」），不落半成功。
- 只有恢复成功才保留 `settlement.GiftPointsRefunded` 并在响应/通知展示已退乐币；失败时 `gift_points_refunded` 不展示为已退。

### 1.6 通知独立（`settlement_lifecycle.go` + 各调用点）

- 新增 helper：
  - `settlementNotificationTitle = "结算通知"`（替代「押金退还通知」「押金已退还」「租赁完成」等结算/退款类混用标题；损坏/申诉结果非结算通知可保留具体业务标题但不得出现「押金退还通知」）。
  - `buildSettlementNotificationContent(order, result, status)`：仅按实际账户状态输出行：`退乐币：X 点（面值 ¥Y）`（仅当 points refund>0）、`退现金：¥X`（仅当 net_cash>0）、`补现金：¥X`（仅当 net_cash<0）；有几项写几项；不写「仅」；可附带订单号/状态说明。
  - `buildShortfallObligationNotification(order, result)`：标题「订单需补缴」，内容只围绕补缴义务（金额/构成/补缴入口提示），**不出现「退款」「退回微信」「自动完成结算」等退款进度/完成绑定**；action_type=`payment_shortfall`，action_data 含 `shortfall_amount/order_id/breakdown`（保留 #3709 分账户字段）。
  - `buildShortfallSuccessNotification`：标题「补缴成功」，仅在 `pending` 补缴记录首次关闭（`RowsAffected>0`）时创建，幂等（按 order_id+title 或 event 去重），不依赖退款是否发起/完成。
  - 退款成功/失败通知使用「结算通知」标题与 `event` 区分；与补缴通知互不覆盖、互不阻塞。
- 接入点：`AgreeDamage`/`ResolveAppeal` 结算通知（标题「结算通知」+ 分列）；`InspectReturn(good)` 结算通知；`ConfirmSettlement`/`StaffRefundOrder` 可复用结算通知（按需）；`wechatpay_callback` 补缴成功/退款成功；`initiateCashRefund` 失败分支退款失败通知；`deposit_refund_scheduler` 不再发「押金已退还」。
- 既有 `buildShortfallBreakdownText`/`buildRefundReceipt`/`buildRefundActionData` 保持 #3709 分账户字段兼容；收据标题/行不改公式，只改通知标题/组合文案。

### 1.7 前端最小改动（不布局改版）

- 状态标签：所有 `deposit_refunding` 映射由「押金退款中/押金退还中」改「结算处理中」：`frontend-mobile/src/pages/OrderDetail.jsx`、`pages-weapp/order-detail/OrderDetail.jsx`、`MyLeases.jsx`、`pages-weapp/MyLeases.jsx`、`components/OrderTimeline.jsx`、`pages/StaffOrders.jsx`、`pages/AccountCancel.jsx`、`frontend-pc/src/utils/orderStatus.js`、`frontend-pc/src/pages/WarehouseManagement.jsx`；后端 `order_events.go` 标签同步「结算处理中」。
- 订单详情结算状态显示（H5/weapp/PC）：
  - `refund_status==='completed'` → total_refund>0 ? `已退款` : `无需退款`；
  - `refunding` → `退款处理中`；`failed` → `退款失败`（保留员工重试入口/按钮）；
  - `pending` + `payable_shortfall>0` → `待补缴`；`pending` 其他 → `处理中`；
  - `payable_shortfall>0` 在任意订单状态（含 `completed`）均显示「需补缴」+ 顾客「去补缴」/员工「待顾客补缴」，不再受状态门控。
- 员工退款交互（H5/weapp）：`handleStaffRefund` 成功后 toast「退款已提交，处理中」；不再本地强制 `status='completed'`；重新 GET `/api/orders/:id` 展示服务端 `deposit_refunding`/`settlement.refund_status`；若 `refunding` 禁用重复点击（显示处理中），`failed` 可重试；员工端不跳顾客支付页（保持 #3619 不回退）。
- 续租页面（H5/weapp）：`CalculateRenewal` 响应含 `pending_obligations`/`has_pending_obligations` 时显示非阻断提示（如「存在待补缴/逾期义务，建议先处理；不影响续租」），仍允许提交续租；不因义务阻断按钮。
- 通知/接受定损分流：`MessageDetail.jsx` 接受定损响应若 `payment_type==='payment_shortfall'` 跳 `type=payment_shortfall`，否则保留 `type=damage` 兼容旧响应；不新增页面/路由/布局改版。
- 账号注销账单列表：`AccountCancel.jsx` 增加 `overdue_order: '逾期未还'`、状态 `expired: '已逾期'` 标签；保留 40922 现有渲染/跳转。

### 1.8 测试与证据 runner

- 新增后端测试：
  - `backend/handlers/settlement_lifecycle_3710_test.go`：`Test3710_FinalizeCreatesShortfallImmediately`（AgreeDamage/ResolveAppeal/InspectReturn good 三入口 + 幂等）、`Test3710_CompletedOrderExposesPendingShortfall`（完成后 GetOrder 返回 payable_shortfall 且可发起 payment_shortfall prepay）、`Test3710_StaleShortfallReaped`（#1838 残留关闭不暴露）、`Test3710_RefundLifecycleCallback`（refunding→REFUND.SUCCESS→completed/order completed/deposit_refunded true/通知；重复回调幂等）、`Test3710_RefundFailureRetry`（failed→StaffRefund retry→refunding→callback）、`Test3710_PointsOnlyCompletes`（无现金退款，乐币恢复成功即 completed）、`Test3710_DepositRefundedGuarded`（shortfall pending/refund pending 不置 true；loss diff>0 pending 不置 true；order terminate 不无条件 true）。
  - `backend/handlers/pending_obligations_3710_test.go`：`Test3710_ObligationPredicateOnlyTwoTypes`（排除 unpaid/damage/loss/repair/renewal；`expired` 与 `in_lease end_date<today` 纳入）、`Test3710_ObligationJoinsOrderUser`（record.user_id 混存仍命中）、`Test3710_ObligationQueryFailClosed`（GORM callback 注入查询错误返回 error/500）、`Test3710_AccountCancelObligationGate`（payment_shortfall/overdue 触发 40922，renewal pending 不触发，settlement_refund 保留）、`Test3710_CreateOrderAndBatchObligationGate`（409/40922 结构化 items/amount，零写入）、`Test3710_RenewalPromptDoesNotBlock`（Calculate 返回义务提示；Confirm 不拦截；expired→in_lease 清除逾期）。
  - `backend/handlers/stock_decoupling_3710_test.go`：`Test3710_FinancialPathsPreserveStockStatus`（shortfall/refund callback、ConfirmSettlement、StaffRefundOrder、AgreeDamage、ResolveAppeal 在 available/rented/maintenance/reserved 均不改 stock_status）、`Test3710_DamageAcceptAppealNoAvailableWrite`。
  - `backend/services/deposit_refund_scheduler_3710_test.go`：`Test3710_DepositRefundSchedulerNoPrematureMutation`（超时 deposit_refunding 不写 status/deposit_refunded/stock/通知）。
  - `backend/handlers/settlement_notifications_3710_test.go`：`Test3710_NotificationsIndependent`（标题「结算通知」、账户分列、无「仅」、补缴通知仅义务、补缴成功独立幂等、退款成功/失败独立）。
  - `backend/handlers/points_restore_failclosed_3710_test.go`：`Test3710_PointsRestoreFailClosedConfirmAndExecute`（Confirm/executeRefund 恢复不足 → error + 全事务回滚无 settlement/refund/shortfall）、`Test3710_CancelOrderPointsRestoreFailClosed`（CancelOrderByCustomer/StaffCancel 恢复失败回滚，订单不变/无退款流水）。
- 新增前端测试：`frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`（H5+weapp 真实 render：deposit_refunding 显示「结算处理中」；refunding/failed/completed 文案；员工退款 toast「退款已提交，处理中」且不本地完成；completed+payable_shortfall 仍显示「去补缴」；账号注销 overdue_order 标签；PC label 静态断言）。
- 更新既有测试（下方表）。
- 新增 `scripts/verify-3710.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3710`；末行 `verify_lib_finish 3710`；`verify_lib_dirty` 排除 `docs/evidence/3710`/`tmp`；支持 `r1..r9`/`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22/依赖缺失 exit 2 不判 PASS；每行 token 用 `expect` 对账，不符则 FAIL；各行为：
  - r1：`cd backend && go test ./handlers -run '^(Test3710_FinalizeCreatesShortfallImmediately|Test3710_CompletedOrderExposesPendingShortfall|Test3710_StaleShortfallReaped)$' -count=1` → `docs/evidence/3710/R1-finalize-shortfall.txt`
  - r2：`cd backend && go test ./handlers -run '^(Test3710_RefundLifecycleCallback|Test3710_RefundFailureRetry|Test3710_PointsOnlyCompletes|Test3710_DepositRefundedGuarded)$' -count=1` → `R2-refund-lifecycle.txt`
  - r3：`cd backend && go test ./handlers -run '^(Test3710_ObligationPredicateOnlyTwoTypes|Test3710_ObligationJoinsOrderUser|Test3710_ObligationQueryFailClosed|Test3710_AccountCancelObligationGate|Test3710_CreateOrderAndBatchObligationGate|Test3710_RenewalPromptDoesNotBlock)$' -count=1` → `R3-obligation-gates.txt`
  - r4：`cd backend && go test ./handlers -run '^(Test3710_FinancialPathsPreserveStockStatus|Test3710_DamageAcceptAppealNoAvailableWrite)$' -count=1` + `cd backend && go test ./services -run '^Test3710_DepositRefundSchedulerNoPrematureMutation$' -count=1` → `R4-stock-decoupling.txt`
  - r5：`cd backend && go test ./handlers -run '^(Test3710_PointsRestoreFailClosedConfirmAndExecute|Test3710_CancelOrderPointsRestoreFailClosed)$' -count=1` → `R5-points-failclosed.txt`
  - r6：`cd backend && go test ./handlers -run '^Test3710_NotificationsIndependent$' -count=1` → `R6-notifications.txt`
  - r7：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/order-detail-settlement-status-3710.test.jsx scripts/page-smoke/order-detail-refund-staff-3619.test.jsx scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx` + PC/backend label grep 断言 → `R7-mobile-settlement-ui.txt`
  - r8：文档 grep 静态断言（api.md/ui.md/features.md/cases.md/settlement-accounting-rules.md/settlement-refund-spec-v2.md/lease.md/instrument-loss.md）→ `R8-docs-sync.txt`
  - r9：Node 22/Go：`cd backend && go build ./...`；`cd backend && go test ./handlers -run '^(Test3710_|TestRefundPath2_AcceptThenStaffRefund|TestSettlementFlow|TestExecuteRefund_Shortfall|TestInspectReturn_BlocksDuplicateReceiveWhenShortfallPending|TestAgreeDamage_ShortfallPositive|TestOrderDetailScope3515|TestInstrumentLoss_InLease_Settlement|TestStaffRefundOrder_SiteBridgeAllowsTenantOrgOrder)$' -count=1`；`cd frontend-mobile && ./node_modules/.bin/eslint ...`；`cd frontend-mobile && npm run build:h5`；`cd frontend-mobile && npm run build:weapp`；wxml 原生 HTML 探针计数；→ `R9-regression-build.txt`（全量后端套件由 pre-ready P5 baseline 差分承担，不放入行级命令）
- `/work` fix commit 后在干净 worktree 运行 `bash scripts/verify-3710.sh all` 生成 R1–R9、`docs/evidence/3710/plan.md`、`evidence.json`（schema v1、dirty=false、每合同行恰好一条 pass=true、commit=最新 fix commit、`checks_applied` 含 selector 5 模块）与 `docs/evidence/3710/pre-ready-3710.json`（P5 full gate baseline subset PASS）。

### 被翻转的既有断言（语义变更强制清单）

| 文件:行（当前 baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/instrument_restore_1767_test.go:76-90,104-118,138-145` | ConfirmSettlement/StaffRefund/shortfall 后乐器 `available` | 财务路径不改 `stock_status`（原状态保持）；订单按新状态机 completed/deposit_refunding | #3710 §4 库存解耦 |
| `backend/handlers/settlement_flow_test.go:245,273-277` | good 验收后订单 `completed`、`deposit_refunded=true` | 现金退款 pending → 订单 `deposit_refunding`、`settlement.refund_status=refunding`、`deposit_refunded=false`；模拟 `REFUND.SUCCESS` 后 `completed`/`deposit_refunded=true` | #3710 §2 回调为准 |
| `backend/handlers/state_machine_e2e_test.go:170-176,557` | good 验收后 `completed`、`deposit_refunded=true` | 现金退款 pending → `deposit_refunding`/false；回调后 completed/true（若 fixture 无现金退款则保持 completed） | #3710 §2 |
| `backend/handlers/lease_early_return_test.go:180` | good 验收（提前归还，现金退款 700）后 `completed` | `deposit_refunding` 等回调；回调后 completed | #3710 §2 |
| `backend/handlers/weapp_staff_flow_test.go:202` | good 分支自动 `completed` | 按 `refund_status`：现金退款 pending → `deposit_refunding`；无现金退款/回调后 completed | #3710 §2 |
| `backend/handlers/weapp_staff_orders_test.go:155` | StaffRefund 后 `completed` | 现金退款提交后 `deposit_refunding`（refunding）；回调后 completed；无现金退款/仅乐币则 completed | #3710 §2 |
| `backend/handlers/staff_refund_1860_test.go:102,145` | StaffRefund 后 `completed` | 按净额/回调：cash refund pending → `deposit_refunding`；无现金退款 → completed；补回调断言 | #3710 §2 |
| `backend/handlers/refund_flow_test.go:140` | 接受定损→员工退款后 `completed` | 现金退款 pending → `deposit_refunding`/refunding；回调后 completed | #3710 §2 |
| `backend/handlers/settlement_calculation_1738_test.go:133` | ConfirmSettlement 后 `completed` | 现金退款 pending → `deposit_refunding`；无现金退款/回调后 completed | #3710 §2 |
| `backend/handlers/refund_appeal_notify_test.go:563-582` | net_cash=0 ResolveAppeal 后 `deposit_refunding` | 无现金退款（仅乐币/无退补）→ 订单 `completed`；退款侧 completed | #3710 §2「仅退乐币…即可显示已完成」 |
| `backend/handlers/damage_shortfall_3602_test.go:215-235` | AgreeDamage shortfall 创建 pending `damage` 记录、通知 type=payment/action_type=payment | 创建 pending `payment_shortfall` 记录；通知 action_type=`payment_shortfall`、标题「订单需补缴」、action_data 含 shortfall/breakdown | #3710 §1/§3/§6 |
| `backend/handlers/appeal_test.go:277-280` | AgreeDamage shortfall 创建 pending `damage` 记录 | 创建 pending `payment_shortfall` 记录 | #3710 §1/§3 |
| `backend/handlers/shortfall_1746_test.go:78-95` | executeRefund shortfall 后订单回退 `returning`、settlement `pending` | 订单 `completed`（补缴不阻塞完成）、settlement refund_status `completed`（无现金退款）、pending shortfall 保留 | #3710 §1/§2 |
| `backend/handlers/inspect_return_shortfall_test.go:52-84` | returning+pending shortfall 再次 InspectReturn 40002 且保持 returning | pending shortfall 不阻塞完成；InspectReturn good 正常完成（重复接收因状态非 returning 拒绝） | #3710 §1 |
| `backend/handlers/shortfall_settlement_due_3551_test.go:117-197` | shortfall 回调后乐器恢复 `available` | 回调不改 `stock_status`（保持原状态）；仅结算/订单/通知状态断言 | #3710 §4 |
| `backend/handlers/order_detail_scope_3515_test.go:194` | `orderEventLabel("deposit_refunding")=="押金退款中"` | `"结算处理中"` | #3710 §2 用户可见标签 |
| `frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx:120-145,194-220` | 员工退款 toast「退款成功」并刷新为 `completed`、按钮消失 | toast「退款已提交，处理中」；刷新后仍 `deposit_refunding`/refund_status refunding；按钮显示处理中/禁用；模拟回调后 completed 按钮消失；不跳支付页 | #3710 §2 员工端展示按回调结果 |
| `backend/handlers/instrument_loss_test.go:155` | diff=0 时 `deposit_refunded=true` | 保留（diff=0 无退款直接结清）；新增 diff>0 pending 时 false、回调后 true 断言 | #3710 §2 deposit_refunded 时机 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 定稿即落最终结算快照与 pending 补缴；完成后仍可见可付；历史残留 reaper | `backend/handlers/settlement_lifecycle.go`、`backend/handlers/appeal.go`、`backend/handlers/warehouse.go`、`backend/handlers/order.go`、`backend/handlers/settlement_lifecycle_3710_test.go`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r1`（`cd backend && go test ./handlers -run '^(Test3710_FinalizeCreatesShortfallImmediately|Test3710_CompletedOrderExposesPendingShortfall|Test3710_StaleShortfallReaped)$' -count=1`） | AgreeDamage/ResolveAppeal/InspectReturn(good) 定稿 `net_cash<0`；完成后 GetOrder；#1838 历史残留 pending | 后端 API + handler 单测（真实 handler/GORM） | 三入口定稿立即生成最终 settlement 快照与唯一 pending payment_shortfall（幂等）；订单 completed 且 GET `/api/orders/:id` 返回 `settlement.payable_shortfall`；残留 pending 被 reaper 关闭且不暴露；`SETTLEMENT_FINALIZE_TEST_EXIT=0` `IMMEDIATE_SHORTFALL=1` `COMPLETED_VISIBLE_SHORTFALL=1` `STALE_SHORTFALL_REAPED=1` `SHORTFALL_IDEMPOTENT=1` | `bash scripts/verify-3710.sh r1` → `docs/evidence/3710/R1-finalize-shortfall.txt` |
| R2 现金退款回调生命周期、失败重试、仅乐币完成、deposit_refunded 守卫 | `backend/handlers/settlement_lifecycle.go`、`backend/handlers/wechatpay_callback.go`、`backend/handlers/user_settlement.go`、`backend/handlers/instrument_loss.go`、`backend/handlers/order_terminate.go`、`backend/handlers/settlement_lifecycle_3710_test.go`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r2`（`cd backend && go test ./handlers -run '^(Test3710_RefundLifecycleCallback|Test3710_RefundFailureRetry|Test3710_PointsOnlyCompletes|Test3710_DepositRefundedGuarded)$' -count=1`） | net_cash>0 发起退款；REFUND.SUCCESS 回调；退款 API 失败重试；net_cash=0 仅乐币；shortfall/refund pending | 后端 API + handler 单测 | 发起后订单 `deposit_refunding`/`refund_status=refunding`/`deposit_refunded=false`；REFUND.SUCCESS 后 settlement completed、订单 completed、deposit_refunded=true（无 pending shortfall）、通知幂等；失败 `failed` 可重试；仅乐币恢复成功即 completed；shortfall/refund pending 不提前置 deposit_refunded；`REFUND_LIFECYCLE_TEST_EXIT=0` `REFUND_PENDING_UNTIL_CALLBACK=1` `REFUND_CALLBACK_COMPLETES=1` `REFUND_FAILURE_RETRY=1` `POINTS_ONLY_COMPLETED=1` `DEPOSIT_REFUNDED_NOT_PREMATURE=1` | `bash scripts/verify-3710.sh r2` → `docs/evidence/3710/R2-refund-lifecycle.txt` |
| R3 统一义务谓词/全平台门禁/续租提示/逾期清除 | `backend/services/settlement_obligations.go`、`backend/handlers/user_account_cancel.go`、`backend/handlers/user_rental.go`、`backend/handlers/renewal.go`、`backend/handlers/pending_obligations_3710_test.go`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r3`（`cd backend && go test ./handlers -run '^(Test3710_ObligationPredicateOnlyTwoTypes|Test3710_ObligationJoinsOrderUser|Test3710_ObligationQueryFailClosed|Test3710_AccountCancelObligationGate|Test3710_CreateOrderAndBatchObligationGate|Test3710_RenewalPromptDoesNotBlock)$' -count=1`） | 用户存在 pending payment_shortfall 或 expired/逾期 in_lease；账号注销；CreateOrder/BatchCreateOrder；CalculateRenewal/ConfirmRenewal | 后端 API + handler 单测 | 义务只含两类且按 orders.user_id 关联；damage/loss/repair/renewal/unpaid 不纳入；查询失败 fail-closed；注销 40922、新租/批量 409/40922 返回结构化 items/amount 且零写入；续租返回提示不阻断、expired→in_lease 清除逾期；`OBLIGATION_GATE_TEST_EXIT=0` `OBLIGATION_ONLY_TWO_TYPES=1` `OBLIGATION_JOIN_BY_ORDER_USER=1` `OBLIGATION_FAIL_CLOSED=1` `ACCOUNT_CANCEL_BLOCKS=1` `CREATE_ORDER_BLOCKS=1` `BATCH_CREATE_BLOCKS=1` `RENEWAL_PROMPT_NO_BLOCK=1` `RENEWAL_CLEARS_EXPIRED=1` | `bash scripts/verify-3710.sh r3` → `docs/evidence/3710/R3-obligation-gates.txt` |
| R4 财务/结算路径与 stock_status 解耦（含 scheduler/damage 路径） | `backend/handlers/user_settlement.go`、`backend/handlers/wechatpay_callback.go`、`backend/handlers/appeal.go`、`backend/services/deposit_refund_scheduler.go`、`backend/handlers/stock_decoupling_3710_test.go`、`backend/services/deposit_refund_scheduler_3710_test.go`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r4`（`cd backend && go test ./handlers -run '^(Test3710_FinancialPathsPreserveStockStatus|Test3710_DamageAcceptAppealNoAvailableWrite)$' -count=1` + `cd backend && go test ./services -run '^Test3710_DepositRefundSchedulerNoPrematureMutation$' -count=1`） | 补缴/退款回调、ConfirmSettlement、StaffRefundOrder、AgreeDamage/ResolveAppeal、scheduler 在 stock_status=available/rented/maintenance/reserved | 后端 API + handler/services 单测 | 所有财务路径执行前后 `stock_status` 完全不变；定损接受/申诉裁决不写 available；scheduler 不提前写 status/deposit_refunded/stock/通知；`STOCK_DECOUPLING_TEST_EXIT=0` `STOCK_UNCHANGED_ALL_PATHS=1` `DAMAGE_NO_STOCK_WRITE=1` `SCHEDULER_NO_PREMATURE_MUTATION=1` `DEPOSIT_REFUNDED_GUARDED=1` | `bash scripts/verify-3710.sh r4` → `docs/evidence/3710/R4-stock-decoupling.txt` |
| R5 乐币恢复 fail-closed 与取消订单事务回滚 | `backend/handlers/settlement_lifecycle.go`、`backend/handlers/user_settlement.go`、`backend/handlers/order.go`、`backend/handlers/points_restore_failclosed_3710_test.go`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r5`（`cd backend && go test ./handlers -run '^(Test3710_PointsRestoreFailClosedConfirmAndExecute|Test3710_CancelOrderPointsRestoreFailClosed)$' -count=1`） | 应退乐币恢复不足/失败（ConfirmSettlement、executeRefund、CancelOrderByCustomer/StaffCancel） | 后端 API + handler 单测 | 恢复额不足或错误 → 显式 error、整个事务回滚（无 settlement/refund/shortfall/订单状态变化）；仅恢复成功才展示已退乐币；`POINTS_FAILCLOSED_TEST_EXIT=0` `CONFIRM_POINTS_ROLLBACK=1` `EXECUTE_POINTS_ROLLBACK=1` `CANCEL_POINTS_ROLLBACK=1` `NO_PARTIAL_SETTLEMENT=1` | `bash scripts/verify-3710.sh r5` → `docs/evidence/3710/R5-points-failclosed.txt` |
| R6 通知标题/账户分列/补缴与退款通知独立 | `backend/handlers/settlement_lifecycle.go`、`backend/handlers/appeal.go`、`backend/handlers/warehouse.go`、`backend/handlers/wechatpay_callback.go`、`backend/handlers/settlement_notifications_3710_test.go`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r6`（`cd backend && go test ./handlers -run '^Test3710_NotificationsIndependent$' -count=1`） | 结算/退款成功/失败/补缴义务/补缴到账 | 后端通知记录单测 | 结算/退款通知标题「结算通知」；内容仅列实际存在的退乐币/退现金/补现金且无「仅」；补缴通知仅义务不引用退款进度；补缴成功独立幂等；退款成功/失败通知独立；`NOTIFICATIONS_TEST_EXIT=0` `SETTLEMENT_TITLE_UNIFIED=1` `ACCOUNT_LINES_PRESENT_ONLY=1` `NO_JIN_ONLY=1` `SHORTFALL_ONLY_OBLIGATION=1` `SHORTFALL_SUCCESS_INDEPENDENT=1` `REFUND_NOTIFY_INDEPENDENT=1` | `bash scripts/verify-3710.sh r6` → `docs/evidence/3710/R6-notifications.txt` |
| R7 前端标签/退款状态/员工退款交互/完成后补缴/续租提示/注销标签（H5+weapp+PC） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/src/pages/Renewal.jsx`、`frontend-mobile/src/pages-weapp/renewal/Renewal.jsx`、`frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages-weapp/MyLeases.jsx`、`frontend-mobile/src/components/OrderTimeline.jsx`、`frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-pc/src/utils/orderStatus.js`、`frontend-pc/src/pages/WarehouseManagement.jsx`、`frontend-pc/src/pages/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r7`（Node 22 vitest 真实 `render(` + `fireEvent` + `screen` + `waitFor`；`cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/order-detail-settlement-status-3710.test.jsx scripts/page-smoke/order-detail-refund-staff-3619.test.jsx scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx`；PC/后端标签 grep 断言） | 员工/顾客订单详情 `deposit_refunding` + refund_status refunding/failed/completed；员工点击退款；completed+pending shortfall；续租页有义务；账号注销 40922 overdue_order | mobile H5 + weapp 真实 DOM 渲染；PC 标签静态 | 标签显示「结算处理中」；退款状态 `退款处理中/退款失败/已退款/无需退款/待补缴`；员工退款 toast「退款已提交，处理中」且不本地 completed；完成后仍有「去补缴」；续租显示非阻断提示；PC/注销标签正确；`MOBILE_SETTLEMENT_UI_TEST_EXIT=0` `STATUS_LABEL_SETTLING=1` `REFUND_STATUS_PROCESSING=1` `REFUND_STATUS_FAILED=1` `STAFF_REFUND_PROCESSING=1` `SHORTFALL_VISIBLE_COMPLETED=1` `ACCOUNT_CANCEL_OVERDUE_LABEL=1` `PC_LABEL_SETTLING=1` | `bash scripts/verify-3710.sh r7` → `docs/evidence/3710/R7-mobile-settlement-ui.txt` |
| R8 核心/案例/规格文档同步 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/cases.md`、`docs/cases/settlement-accounting-rules.md`、`docs/cases/settlement-refund-spec-v2.md`、`docs/cases/lease.md`、`docs/cases/instrument-loss.md`、`scripts/verify-3710.sh` | `bash scripts/verify-3710.sh r8`（grep 静态断言） | fix commit 后文档文本 | docs 静态 | api.md 含统一义务/40922/回调/完成后短补缴；ui.md 含「结算处理中」/refund_status 文案；features/cases/rules/spec/lease/loss 关键口径更新；`DOC_API_OBLIGATION=1` `DOC_API_REFUND_LIFECYCLE=1` `DOC_UI_SETTLEMENT_LABEL=1` `DOC_FEATURES_SETTLEMENT=1` `DOC_CASES_OBLIGATION=1` `DOC_RULES_3710=1` `DOCS_CHECK_EXIT=0` | `bash scripts/verify-3710.sh r8` → `docs/evidence/3710/R8-docs-sync.txt` |
| R9 回归、编译与双端构建 | `scripts/verify-3710.sh`、受影响后端/前端源文件与更新后的既有测试 | `bash scripts/verify-3710.sh r9`（`cd backend && go build ./...`；定向回归 `go test ./handlers -run '^(Test3710_|TestRefundPath2_AcceptThenStaffRefund|TestSettlementFlow|TestExecuteRefund_Shortfall|TestInspectReturn_BlocksDuplicateReceiveWhenShortfallPending|TestAgreeDamage_ShortfallPositive|TestOrderDetailScope3515|TestInstrumentLoss_InLease_Settlement|TestStaffRefundOrder_SiteBridgeAllowsTenantOrgOrder)$' -count=1`；Node 22 ESLint 变更移动端文件；`npm run build:h5` + `npm run build:weapp` + wxml 原生 HTML 探针） | fix commit 后干净工作树；Node 22；无原生 HTML 新增 | 后端 + mobile H5/weapp 构建 | `BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `REGRESSION_BUILD_EXIT=0`；全量后端套件由 pre-ready P5 baseline 差分承担 | `bash scripts/verify-3710.sh r9` → `docs/evidence/3710/R9-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | command | Go handler 集成测试（真实 handler/GORM/事务） |
| R2 | command | Go handler 集成测试（退款 stub + REFUND.SUCCESS 回调） |
| R3 | command | Go handler/services 测试（义务服务 + gate + 续租） |
| R4 | command | Go handler/services 测试（库存状态矩阵 + scheduler） |
| R5 | command | Go handler 事务回滚测试 |
| R6 | command | Go 通知记录测试 |
| R7 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5/weapp）+ PC 静态 |
| R8 | static+command | 8 份文档 grep 断言 |
| R9 | command+render | 后端 build/定向回归 + 前端 ESLint/构建/wxml 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 三组订单：AgreeDamage damaged（净额<0）、ResolveAppeal（净额<0）、InspectReturn good（净额<0）；另设完成态订单 + pending shortfall；另设 #1838 残留 pending（后接 paid/waived 记录或 settlement net_cash>=0） | 真实 handler HTTP：`POST /api/appeals/:id/agree`、`PUT /api/appeals/:id/resolve`、`PUT /api/warehouse/orders/:id/return-inspect`、`GET /api/orders/:id`；runner `bash scripts/verify-3710.sh r1` | `docs/evidence/3710/R1-finalize-shortfall.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`SETTLEMENT_FINALIZE_TEST_EXIT=0` `IMMEDIATE_SHORTFALL=1` `COMPLETED_VISIBLE_SHORTFALL=1` `STALE_SHORTFALL_REAPED=1` `SHORTFALL_IDEMPOTENT=1` | 定稿不创建 settlement/pending shortfall → `IMMEDIATE_SHORTFALL=0`；重复调用生成两条 pending → `SHORTFALL_IDEMPOTENT=0`；完成后 GetOrder 隐藏 payable_shortfall → `COMPLETED_VISIBLE_SHORTFALL=0`；历史残留未关闭/仍暴露 → `STALE_SHORTFALL_REAPED=0` |
| R2 | 现金退款订单（rent paid 记录 + WeChat refund stub 成功/失败）；仅乐币订单（GiftPointsRefunded>0，无现金退款）；loss diff>0 订单；shortfall pending 订单 | 真实 handler/回调：`ConfirmSettlement`/`StaffRefundOrder`/`processRefundCallback`/`InstrumentLoss.Register`/`TerminateOrder`；runner `bash scripts/verify-3710.sh r2` | `docs/evidence/3710/R2-refund-lifecycle.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REFUND_LIFECYCLE_TEST_EXIT=0` `REFUND_PENDING_UNTIL_CALLBACK=1` `REFUND_CALLBACK_COMPLETES=1` `REFUND_FAILURE_RETRY=1` `POINTS_ONLY_COMPLETED=1` `DEPOSIT_REFUNDED_NOT_PREMATURE=1` | 发起退款即置 completed/deposit_refunded true → `REFUND_PENDING_UNTIL_CALLBACK=0`/`DEPOSIT_REFUNDED_NOT_PREMATURE=0`；回调不推进订单 → `REFUND_CALLBACK_COMPLETES=0`；失败不可重试 → `REFUND_FAILURE_RETRY=0`；仅乐币仍等回调/不完成 → `POINTS_ONLY_COMPLETED=0` |
| R3 | 用户 U：pending payment_shortfall（record.user_id 故意混存 IAM-sub/local-id）、expired 订单、in_lease 且 end_date<today、damage/loss/repair/renewal/unpaid pending 各一；另设查询失败 GORM callback；续租订单 expired | 真实 handler HTTP：`POST /api/user/account/cancel`、`POST /api/user/orders`、`POST /api/user/orders/batch`、`POST /api/orders/:id/renewal/calculate`、`POST /api/orders/:id/renewal/confirm`；runner `bash scripts/verify-3710.sh r3` | `docs/evidence/3710/R3-obligation-gates.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`OBLIGATION_GATE_TEST_EXIT=0` `OBLIGATION_ONLY_TWO_TYPES=1` `OBLIGATION_JOIN_BY_ORDER_USER=1` `OBLIGATION_FAIL_CLOSED=1` `ACCOUNT_CANCEL_BLOCKS=1` `CREATE_ORDER_BLOCKS=1` `BATCH_CREATE_BLOCKS=1` `RENEWAL_PROMPT_NO_BLOCK=1` `RENEWAL_CLEARS_EXPIRED=1` | 把 damage/loss/repair/renewal/unpaid 纳入义务或漏掉 expired → `OBLIGATION_ONLY_TWO_TYPES=0`；按 record.user_id 过滤漏检 → `OBLIGATION_JOIN_BY_ORDER_USER=0`；查询错误放行/写库 → `OBLIGATION_FAIL_CLOSED=0`；注销/新租/批量未 40922 → 对应 token=0；续租被拦截或续租后逾期仍在 → `RENEWAL_PROMPT_NO_BLOCK=0`/`RENEWAL_CLEARS_EXPIRED=0` |
| R4 | 订单+乐器分别置于 available/rented/maintenance/reserved；分别触发 payment_shortfall 回调、processRefundCallback、ConfirmSettlement、StaffRefundOrder、AgreeDamage、ResolveAppeal；scheduler fixture（超时 deposit_refunding + refund_status refunding/failed） | 真实 handler + `DepositRefundScheduler.process`；runner `bash scripts/verify-3710.sh r4` | `docs/evidence/3710/R4-stock-decoupling.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STOCK_DECOUPLING_TEST_EXIT=0` `STOCK_UNCHANGED_ALL_PATHS=1` `DAMAGE_NO_STOCK_WRITE=1` `SCHEDULER_NO_PREMATURE_MUTATION=1` `DEPOSIT_REFUNDED_GUARDED=1` | 任一财务路径改写 stock_status（如 rented→available）→ `STOCK_UNCHANGED_ALL_PATHS=0`；定损接受/申诉写 available → `DAMAGE_NO_STOCK_WRITE=0`；scheduler 提前 completed/deposit_refunded/stock/通知 → `SCHEDULER_NO_PREMATURE_MUTATION=0`/`DEPOSIT_REFUNDED_GUARDED=0` |
| R5 | 订单有 GiftPointsUsed>0 但 PointBatchConsumption 不足/缺失（恢复额<应退）或 PointBatch 更新失败；分别走 ConfirmSettlement、executeRefund、CancelOrderByCustomer、StaffCancelOrder | 真实 handler HTTP + `restoreGiftPointsFailClosedTx`/`refundOrderPoints`；runner `bash scripts/verify-3710.sh r5` | `docs/evidence/3710/R5-points-failclosed.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`POINTS_FAILCLOSED_TEST_EXIT=0` `CONFIRM_POINTS_ROLLBACK=1` `EXECUTE_POINTS_ROLLBACK=1` `CANCEL_POINTS_ROLLBACK=1` `NO_PARTIAL_SETTLEMENT=1` | 忽略恢复额/只 log 继续 → 对应 rollback token=0；失败后残留 settlement/refund/shortfall/取消状态 → `NO_PARTIAL_SETTLEMENT=0` |
| R6 | 订单有退乐币/退现金/补现金组合、仅一项、无资金动作；补缴 pending 且退款 pending/failed/completed；重复回调/重复支付回调 | 真实 handler 通知生成路径 + `processRefundCallback`；runner `bash scripts/verify-3710.sh r6` | `docs/evidence/3710/R6-notifications.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`NOTIFICATIONS_TEST_EXIT=0` `SETTLEMENT_TITLE_UNIFIED=1` `ACCOUNT_LINES_PRESENT_ONLY=1` `NO_JIN_ONLY=1` `SHORTFALL_ONLY_OBLIGATION=1` `SHORTFALL_SUCCESS_INDEPENDENT=1` `REFUND_NOTIFY_INDEPENDENT=1` | 仍用「押金退还通知」/「押金已退还」→ `SETTLEMENT_TITLE_UNIFIED=0`；出现未发生账户行或「仅」→ `ACCOUNT_LINES_PRESENT_ONLY=0`/`NO_JIN_ONLY=0`；补缴通知含退款进度 → `SHORTFALL_ONLY_OBLIGATION=0`；补缴成功依赖退款 → `SHORTFALL_SUCCESS_INDEPENDENT=0`；退款通知覆盖/缺失 → `REFUND_NOTIFY_INDEPENDENT=0` |
| R7 | H5/weapp 订单详情：员工 `deposit_refunding` + settlement refund_status refunding/failed/completed；员工点击退款（POST 返回 20000，随后 GET 返回 refunding 直到回调）；顾客 completed + payable_shortfall>0；续租 CalculateRenewal 含 pending_obligations；AccountCancel 40922 含 overdue_order；PC status map | 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 真实 platform + weapp platform mock），PC/后端标签 grep；runner `bash scripts/verify-3710.sh r7` | `docs/evidence/3710/R7-mobile-settlement-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_SETTLEMENT_UI_TEST_EXIT=0` `STATUS_LABEL_SETTLING=1` `REFUND_STATUS_PROCESSING=1` `REFUND_STATUS_FAILED=1` `STAFF_REFUND_PROCESSING=1` `SHORTFALL_VISIBLE_COMPLETED=1` `ACCOUNT_CANCEL_OVERDUE_LABEL=1` `PC_LABEL_SETTLING=1` | 仍显示「押金退款中」→ `STATUS_LABEL_SETTLING=0`/`PC_LABEL_SETTLING=0`；refunding 未显示「退款处理中」→ `REFUND_STATUS_PROCESSING=0`；failed 未显示「退款失败」→ `REFUND_STATUS_FAILED=0`；员工退款本地强制 completed/旧 toast → `STAFF_REFUND_PROCESSING=0`；completed 隐藏补缴 CTA → `SHORTFALL_VISIBLE_COMPLETED=0`；overdue_order 标签缺失 → `ACCOUNT_CANCEL_OVERDUE_LABEL=0` |
| R8 | fix commit 后 8 份文档文本 | `bash scripts/verify-3710.sh r8`（grep 断言） | `docs/evidence/3710/R8-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_OBLIGATION=1` `DOC_API_REFUND_LIFECYCLE=1` `DOC_UI_SETTLEMENT_LABEL=1` `DOC_FEATURES_SETTLEMENT=1` `DOC_CASES_OBLIGATION=1` `DOC_RULES_3710=1` `DOCS_CHECK_EXIT=0` | 任一文档缺少对应新口径/标签/枚举/40922 形状 → 对应 token=0/`DOCS_CHECK_EXIT=1` |
| R9 | fix commit 后干净工作树；Node 22；受影响后端/移动端文件与既有测试 | `bash scripts/verify-3710.sh r9`（`cd backend && go build ./...`；定向回归 go test -run；ESLint；fresh build:h5/build:weapp；wxml 探针） | `docs/evidence/3710/R9-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `REGRESSION_BUILD_EXIT=0` | 任一 build/test/lint 非 0；`no-undef>0`；dist-weapp 非 base.wxml 含原生 HTML 交互/媒体标签；以全量后端套件作为行级命令（不允许，由 P5 baseline 承担）→ 对应 token 非 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3710`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 5 token；R2 6 token；R3 9 token；R4 5 token；R5 5 token；R6 7 token；R7 8 token；R8 7 token；R9 8 token（全部见 Evidence Contract）。
- language：用户面中文文案逐字断言「结算处理中」「退款处理中」「退款失败」「已退款」「无需退款」「待补缴」「去补缴」「待顾客补缴」「退款已提交，处理中」「订单需补缴」「补缴成功」「结算通知」「退乐币」「退现金」「补现金」「逾期未还」；禁止「押金退款中」「押金退还中」「押金退还通知」「押金已退还」在用户面/结算通知中出现；通知内容禁止「仅」。
- derived values：`net_cash<0` → pending shortfall amount == -net_cash 分；`net_cash>0` → 订单 `deposit_refunding`/refund_status `refunding`/`deposit_refunded=false`；REFUND.SUCCESS → refund_status `completed`/订单 `completed`/deposit_refunded=true（无 pending shortfall）；`net_cash=0` → refund_status `completed`/订单 `completed`；`stock_status` 前后逐状态完全相等；义务 items 数量/类型/金额精确；`expired→in_lease` 后义务数量 0。
- title/section order：结算通知标题首行/字段固定「结算通知」；补缴通知标题「订单需补缴」；补缴成功标题「补缴成功」；退款成功/失败通知与补缴通知为不同记录且 action_data event 可区分。
- provenance：全部产物由 fix commit 之后干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3710` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 light-heavy.md / verification-matrix.md / plan-completeness.md / api-path-check.md / contract-check.md；pre-ready P5 full gate baseline subset PASS。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3710/R1-finalize-shortfall.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R2-refund-lifecycle.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R3-obligation-gates.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R4-stock-decoupling.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R5-points-failclosed.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R6-notifications.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R7-mobile-settlement-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R8-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3710/R9-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3710.sh r1` | `docs/evidence/3710/R1-finalize-shortfall.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SETTLEMENT_FINALIZE_TEST_EXIT=0` `IMMEDIATE_SHORTFALL=1` `COMPLETED_VISIBLE_SHORTFALL=1` `STALE_SHORTFALL_REAPED=1` `SHORTFALL_IDEMPOTENT=1` | 同左 | 定稿不建 settlement/shortfall；重复创建；完成后隐藏 payable_shortfall；#1838 残留未关闭/仍暴露；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3710.sh r2` | `docs/evidence/3710/R2-refund-lifecycle.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REFUND_LIFECYCLE_TEST_EXIT=0` `REFUND_PENDING_UNTIL_CALLBACK=1` `REFUND_CALLBACK_COMPLETES=1` `REFUND_FAILURE_RETRY=1` `POINTS_ONLY_COMPLETED=1` `DEPOSIT_REFUNDED_NOT_PREMATURE=1` | 同左 | 退款发起即 completed/deposit_refunded=true；回调不完成；失败不可重试；仅乐币不等恢复即完成/需现金回调；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3710.sh r3` | `docs/evidence/3710/R3-obligation-gates.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`OBLIGATION_GATE_TEST_EXIT=0` `OBLIGATION_ONLY_TWO_TYPES=1` `OBLIGATION_JOIN_BY_ORDER_USER=1` `OBLIGATION_FAIL_CLOSED=1` `ACCOUNT_CANCEL_BLOCKS=1` `CREATE_ORDER_BLOCKS=1` `BATCH_CREATE_BLOCKS=1` `RENEWAL_PROMPT_NO_BLOCK=1` `RENEWAL_CLEARS_EXPIRED=1` | 同左 | 纳入 damage/loss/repair/renewal/unpaid；漏 expired；按 record.user_id 过滤；查询错误放行/写库；注销/新租/批量未 40922；续租被拦/不清逾期；任一 token 反向 | dev |
| R4 | `bash scripts/verify-3710.sh r4` | `docs/evidence/3710/R4-stock-decoupling.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STOCK_DECOUPLING_TEST_EXIT=0` `STOCK_UNCHANGED_ALL_PATHS=1` `DAMAGE_NO_STOCK_WRITE=1` `SCHEDULER_NO_PREMATURE_MUTATION=1` `DEPOSIT_REFUNDED_GUARDED=1` | 同左 | 任一财务路径改写 stock_status；定损接受/申诉写 available；scheduler 提前 completed/deposit_refunded/stock/通知；任一 token 反向 | dev |
| R5 | `bash scripts/verify-3710.sh r5` | `docs/evidence/3710/R5-points-failclosed.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`POINTS_FAILCLOSED_TEST_EXIT=0` `CONFIRM_POINTS_ROLLBACK=1` `EXECUTE_POINTS_ROLLBACK=1` `CANCEL_POINTS_ROLLBACK=1` `NO_PARTIAL_SETTLEMENT=1` | 同左 | 恢复额不足/错误只 log 继续；失败后残留 settlement/refund/shortfall/取消状态；任一 token 反向 | dev |
| R6 | `bash scripts/verify-3710.sh r6` | `docs/evidence/3710/R6-notifications.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`NOTIFICATIONS_TEST_EXIT=0` `SETTLEMENT_TITLE_UNIFIED=1` `ACCOUNT_LINES_PRESENT_ONLY=1` `NO_JIN_ONLY=1` `SHORTFALL_ONLY_OBLIGATION=1` `SHORTFALL_SUCCESS_INDEPENDENT=1` `REFUND_NOTIFY_INDEPENDENT=1` | 同左 | 标题仍混用；账户行错误/出现「仅」；补缴通知引用退款进度；补缴成功依赖退款；退款通知缺失/覆盖；任一 token 反向 | dev |
| R7 | `bash scripts/verify-3710.sh r7` | `docs/evidence/3710/R7-mobile-settlement-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_SETTLEMENT_UI_TEST_EXIT=0` `STATUS_LABEL_SETTLING=1` `REFUND_STATUS_PROCESSING=1` `REFUND_STATUS_FAILED=1` `STAFF_REFUND_PROCESSING=1` `SHORTFALL_VISIBLE_COMPLETED=1` `ACCOUNT_CANCEL_OVERDUE_LABEL=1` `PC_LABEL_SETTLING=1` | 同左 | 仍显示押金退款中/押金退还中；refunding/failed 文案缺失；员工退款本地强制 completed/旧 toast；completed 隐藏去补缴；overdue_order 标签缺失；PC 标签未改；任一 token 反向 | dev |
| R8 | `bash scripts/verify-3710.sh r8` | `docs/evidence/3710/R8-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_OBLIGATION=1` `DOC_API_REFUND_LIFECYCLE=1` `DOC_UI_SETTLEMENT_LABEL=1` `DOC_FEATURES_SETTLEMENT=1` `DOC_CASES_OBLIGATION=1` `DOC_RULES_3710=1` `DOCS_CHECK_EXIT=0` | 同左 | 任一文档缺统一义务/40922/回调状态/结算处理中/通知/库存/乐币口径；任一 token 0 | dev |
| R9 | `bash scripts/verify-3710.sh r9` | `docs/evidence/3710/R9-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `REGRESSION_BUILD_EXIT=0` | 同左 | 任一 build/回归/lint 非 0；no-undef>0；dist-weapp 非 base.wxml 含原生 HTML 标签；全量后端套件作为行级命令；任一 token 反向 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3710 正文 7 个范围；② 依赖 #3709 已完成（`status:done`，merge `82c1f9ffb`；`computeSettlementWithDamageOverride`/`ComputeRefundSpec`/`computeDamageBreakdown` 已统一分账户）；③ 当前实现事实见 §0 F1–F12（`user_settlement.go`、`appeal.go`、`warehouse.go`、`wechatpay_callback.go`、`order.go`、`user_account_cancel.go`、`user_rental.go`、`renewal.go`、`order_events.go`、`deposit_refund_scheduler.go`、`point_batches.go`、前端状态映射）；④ 模型约束：`models.Order.DepositRefunded bool`、`models.Settlement.RefundStatus varchar(20)`、`models.OrderPaymentRecord.OrderType/Status` 已存在，无新增列/迁移；⑤ 既有测试清单（见「被翻转的既有断言」）；⑥ 文档真值：`docs/spec/api/api.md` §账号注销/订单详情/结算/通知、`docs/spec/ui/ui.md` 状态表/订单详情、`docs/spec/features.md` §订单完成结算、`docs/cases/cases.md` 状态机/§2.7、`docs/cases/settlement-accounting-rules.md` §4/§10.7、`docs/cases/settlement-refund-spec-v2.md` §9/§20、`docs/cases/lease.md` L-04/L-06、`docs/cases/instrument-loss.md`。
- **基线/差异核对**：`git fetch origin --prune`；`origin/develop`=`9f137a0b0` 已含 #3709 merge `82c1f9ffb`；本地 HEAD 仅 `VERSION` bump 差异，不改本单文件。`git grep` 核对路由：新租实际入口 `POST /api/user/orders`、`POST /api/user/orders/batch`；`POST /api/user/pending-orders` 仅缓存；续租 `loadOrderForRenewal` 已允许 `expired`。若工作树/基线已包含同区域冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；均来自 `backend/main.go`，本单不新增路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/orders` | `backend/main.go:765`；`UserRentalHandler.CreateOrder` | 新租硬门禁（409/40922 统一义务） |
| `POST /api/user/orders/batch` | `backend/main.go:779`；`UserRentalHandler.BatchCreateOrder` | 批量新租硬门禁（409/40922） |
| `POST /api/user/account/cancel` | `backend/main.go:769`；`AccountCancelHandler.CancelAccount` | 40922 收敛统一义务 + 保留 settlement_refund |
| `GET /api/orders/:id` | `backend/main.go:785`；`handlers.GetOrder` | 完成后仍返回真实 pending `settlement.payable_shortfall`；refund_status |
| `POST /api/orders/:id/refund` | `backend/main.go:597`；`UserSettlementHandler.StaffRefundOrder` | 员工退款/失败重试，不提前完成/不改库存 |
| `POST /api/orders/:id/renewal/calculate` | `backend/main.go:811`；`handlers.CalculateRenewal` | 返回 pending_obligations 提示，不拦截 |
| `POST /api/orders/:id/renewal/confirm` | `backend/main.go:812`；`handlers.ConfirmRenewal` | 不拦截；续租成功清逾期 |
| `POST /api/user/settlements/:id` | `backend/main.go:871`；`UserSettlementHandler.ConfirmSettlement` | 复用统一 finalize；不写库存/不提前 deposit_refunded |
| `GET /api/user/settlements/:id/calculate` | `backend/main.go:870`；`UserSettlementHandler.CalculateSettlement` | 预览口径不变（消费 #3709） |
| `POST /api/appeals/:id/agree` | `backend/main.go:882`；`AppealHandler.AgreeDamage` | 定损接受定稿即结算快照/补缴；移除库存写入 |
| `PUT /api/appeals/:id/resolve` | `backend/main.go:733`；`AppealHandler.ResolveAppeal` | 申诉终裁定稿即结算快照/补缴；移除库存写入 |
| `PUT /api/warehouse/orders/:id/return-inspect` | `backend/main.go:739`；`WarehouseHandler.InspectReturn` | good 验收定稿即结算/补缴；物理库存保留 |
| `POST /api/wechatpay/notify` | `backend/main.go:202`；`WechatPayCallback`/`processRefundCallback` | REFUND.SUCCESS 推进退款/订单/押金/通知；补缴到账独立闭环 |
| `GET /api/notifications/:id` | `backend/main.go:876`；`GetNotificationDetail` | 通知详情兼容分账户/补缴 action_data |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3710/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **Contract A/B/C 预检（contract-check）**：
  - Contract C（Entry）：前端新增/变更只消费既有 API 字段（`pending_obligations`/`has_pending_obligations`、`payment_type`、`refund_status`、`payable_shortfall`），无新请求字段；后端 `ShouldBindJSON` 结构不变；`AccountCancel` 40922 `data.items` 保持 `{type,order_id,amount,status}` 兼容既有前端，新 `order_no` 为 additive。
  - Contract B（Egress）：`GET /api/orders/:id` 的 `settlement.payable_shortfall/refund_status` 被 H5/weapp/PC 订单详情读取；`CalculateRenewal` 新字段被 Renewal 页面可选读取（缺失时旧前端不崩溃）；`AgreeDamage` 响应 `payment_type` 被 MessageDetail 可选读取（缺失回退 damage）；40922 `data.items` 被 AccountCancel/Checkout 读取（Checkout 仅用 message，items 为结构化扩展）。
  - Contract A（Persistence）：Notification `ActionData` 仍为 JSON object string，新增 `event` 为 additive；旧 reader（`GetNotificationDetail`/MessageDetail）只读已知键并容忍多余键；Settlement `Breakdown` 仍为完整 #3709 JSON，不改写旧键；`order_payment_records.status` 新使用 `closed`（既有值）与 `payment_shortfall`（既有类型）；无 JSON 布局/表结构变更。
  - Legacy 兼容：旧 `settlements` 无 `cash_account` 字段时按 #3709 `hasAccounts`/`legacyBreakdownDueCents` 回退；旧 `pending` shortfall 无 settlement 时按真实 pending（无 paid/closed 记录）处理；旧 `damage` pending 记录不再进入义务谓词但旧 damage 支付回调仍可闭环并关闭 pending shortfall；旧 `refund_status=pending` 视为待处理（可重试）。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Go/npm/make/全量 pre-ready/未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP` 未选模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`。盲区：WeChat refund 回调测试用 stub/直接 `processRefundCallback`，不请求真实微信；前端 jsdom 不执行微信真机页面栈/触摸；全量后端测试由 pre-ready P5 baseline 差分（本机 heavy）承担，不放入行级命令。
- **数据初始化/执行顺序**：先更新 8 份文档（Core Update）→ 新增 `services/settlement_obligations.go` → 新增 `handlers/settlement_lifecycle.go` → 改 `user_settlement.go`/`appeal.go`/`warehouse.go`/`wechatpay_callback.go`/`order.go`/`user_account_cancel.go`/`user_rental.go`/`renewal.go`/`instrument_loss.go`/`order_terminate.go`/`order_events.go`/`deposit_refund_scheduler.go` → 新增/更新后端测试 → 更新前端标签/交互/页面测试 → 新增 `scripts/verify-3710.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3710.sh all` → 生成 `docs/evidence/3710/plan.md`/`evidence.json`/`pre-ready-3710.json`（`/work` 经 `pre-ready-check.sh`，P5 full gate baseline subset）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 统一义务服务：仅两类（pending `payment_shortfall` + `expired`/逾期 `in_lease`）；按 `orders.user_id` 关联；真实未结清判定 + 幂等 reaper；查询失败 fail-closed | Architect（Issue §3 + #1838） | 已锁定：R3 `OBLIGATION_ONLY_TWO_TYPES=1`、`OBLIGATION_JOIN_BY_ORDER_USER=1`、`OBLIGATION_FAIL_CLOSED=1`、`STALE_SHORTFALL_REAPED=1` | 无 |
| D2 门禁入口与响应：CreateOrder/BatchCreateOrder 409/40922 `{reason:"pending_obligations",count,items}`；账号注销 40922 合并统一义务 + 保留既有 `settlement_refund`（`reason:"unsettled_bills"`），删除 `renewal` 旧欠款；续租只提示不阻断、expired→in_lease 清逾期 | Architect（Issue §3 + #3168 兼容） | 已锁定：R3 `ACCOUNT_CANCEL_BLOCKS=1`、`CREATE_ORDER_BLOCKS=1`、`BATCH_CREATE_BLOCKS=1`、`RENEWAL_PROMPT_NO_BLOCK=1`、`RENEWAL_CLEARS_EXPIRED=1` | 无 |
| D3 定稿即落最终结算快照与 pending shortfall；completed 与补缴到账解耦；完成后 GetOrder 仍暴露真实 `payable_shortfall`；AgreeDamage/ResolveAppeal/InspectReturn good 三入口统一 | Architect（Issue §1） | 已锁定：R1 `IMMEDIATE_SHORTFALL=1`、`COMPLETED_VISIBLE_SHORTFALL=1`、`SHORTFALL_IDEMPOTENT=1` | 无 |
| D4 退款状态机：`refund_status` 使用 `pending/refunding/completed/failed`；现金退款 pending/failed 时订单 `deposit_refunding`、`deposit_refunded=false`；REFUND.SUCCESS→completed/订单 completed/deposit_refunded=true（无 pending shortfall）；仅乐币恢复成功即 completed；失败可重试 | Architect（Issue §2） | 已锁定：R2 `REFUND_PENDING_UNTIL_CALLBACK=1`、`REFUND_CALLBACK_COMPLETES=1`、`REFUND_FAILURE_RETRY=1`、`POINTS_ONLY_COMPLETED=1`、`DEPOSIT_REFUNDED_NOT_PREMATURE=1` | 无 |
| D5 库存解耦：移除 wechatpay_callback 补缴分支、ConfirmSettlement、StaffRefundOrder、deposit_refund_scheduler、AgreeDamage/ResolveAppeal 的 `stock_status` 写入；仅物理生命周期写；财务路径任意状态不改库存 | Architect（Issue §4） | 已锁定：R4 `STOCK_UNCHANGED_ALL_PATHS=1`、`DAMAGE_NO_STOCK_WRITE=1`、`SCHEDULER_NO_PREMATURE_MUTATION=1` | 无 |
| D6 乐币恢复 fail-closed：ConfirmSettlement/executeRefund/refundOrderPoints 校验实际恢复额==应退点数；失败 error + 事务回滚；取消订单纳入事务 | Architect（Issue §5） | 已锁定：R5 `CONFIRM_POINTS_ROLLBACK=1`、`EXECUTE_POINTS_ROLLBACK=1`、`CANCEL_POINTS_ROLLBACK=1`、`NO_PARTIAL_SETTLEMENT=1` | 无 |
| D7 通知：结算/退款通知标题「结算通知」；按实际账户分列 `退乐币/退现金/补现金` 不写「仅」；补缴通知仅义务；补缴成功独立幂等；退款成功/失败独立 | Architect（Issue §6） | 已锁定：R6 `SETTLEMENT_TITLE_UNIFIED=1`、`ACCOUNT_LINES_PRESENT_ONLY=1`、`NO_JIN_ONLY=1`、`SHORTFALL_ONLY_OBLIGATION=1`、`SHORTFALL_SUCCESS_INDEPENDENT=1`、`REFUND_NOTIFY_INDEPENDENT=1` | 无 |
| D8 前端最小改动：`deposit_refunding` 标签改「结算处理中」；退款状态 refunding/failed/completed 文案；员工退款 toast「退款已提交，处理中」不本地完成；completed 仍显示补缴 CTA；续租提示；注销 overdue_order 标签；不做布局改版 | Architect（Issue §2/§3/§7 + Out of Scope） | 已锁定：R7 `STATUS_LABEL_SETTLING=1`、`REFUND_STATUS_PROCESSING=1`、`REFUND_STATUS_FAILED=1`、`STAFF_REFUND_PROCESSING=1`、`SHORTFALL_VISIBLE_COMPLETED=1`、`ACCOUNT_CANCEL_OVERDUE_LABEL=1`、`PC_LABEL_SETTLING=1` | 无 |
| D9 文档 Core Update：api.md/ui.md/features.md/cases.md/settlement-accounting-rules.md/settlement-refund-spec-v2.md/lease.md/instrument-loss.md；不改 iam symlink/permissions/README | Architect（AGENTS Core Documents + Issue §7） | 已锁定：R8 全 token=1/`DOCS_CHECK_EXIT=0` | 无 |
| D10 兼容/迁移：不新增列/迁移；复用 `settlement.refund_status varchar(20)`、`orders.deposit_refunded`、`order_payment_records` 现有列；旧 settlement 无分账户字段/旧 pending shortfall/旧 damage 支付按回退路径兼容；旧 `pending` refund_status 视为待处理可重试 | Architect（#3709 模型 + F11） | 已锁定：R1/R2/R3 负例与 legacy 兼容断言；无 migration 文件 | 无 |
| D11 deposit_refunded 同族守卫：除 settlement 路径外，`instrument_loss.go`（diff>0 现金退款 pending 不提前 true，diff=0 直接结清 true）与 `order_terminate.go`（不无条件 true）同步；`deposit_refund_scheduler` 不再提前改状态/押金/库存/通知 | Architect（Issue §2「不由未完成退款提前写死」+ 同族扫描） | 已锁定：R2 `DEPOSIT_REFUNDED_NOT_PREMATURE=1`、R4 `DEPOSIT_REFUNDED_GUARDED=1`、`SCHEDULER_NO_PREMATURE_MUTATION=1` | 无 |
| D12 标签/检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签；selector 返回 5 模块（baseline 3 + api-path-check + contract-check）；`checks_applied` 按此写入；cap 丢弃模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |

## Out of Scope

- 不修改 #3709 已定的结算分账户计算公式、`ComputeRefundSpec`、`computeSettlement` 数学口径、API 既有分账户字段名/单位（只消费其结果）；不新增/修改数据库迁移或模型列。
- 不做前端页面布局改版、新页面/路由/weapp 薄壳、组件重构；仅做本计划列出的状态标签、退款状态文案、员工退款提示、续租提示、账号注销标签、完成后补缴 CTA 的既有组件最小修改。
- 不修改真实微信支付/退款 API 客户端、签名/回调验签协议；测试使用现有 stub/直接 `processRefundCallback`；不执行生产/预生产部署、真实微信真机或真实数据库数据修复。
- 不把全量 `go test ./...` / 全量 `npm run smoke` 放入行级 Evidence Contract；全量后端回归由 `/work` 的 pre-ready P5 baseline 差分承担，前端构建/定向回归由 R9 承担。
- 不修改 `docs/topics/iam/iam.md`（symlink）、`docs/spec/permissions.md`、`README.md`；不新增可接受 H5/weapp 差异（两端同标签/同状态语义）。
- 不改 `backend/handlers/pending_order.go`（仅未实名缓存，不发出乐器）；不改 `backend/handlers/payment_calculate.go` 的 #3709 分账户公式（若仅复用现有 pending shortfall 查询；不重写计算）。

### Workload

- Size: L
- Basis: 14 个后端实现/服务文件（含 2 个新文件）+ 13 个前端实现文件（标签/交互最小改）+ 6 个新测试文件 + 1 个前端测试 + 18 个既有测试更新 + 8 份文档 + `scripts/verify-3710.sh` + 9 行证据/预检报告；无 migration/新页面/新端点；跨结算状态机、义务服务、库存解耦、乐币事务、通知与前端状态展示
- Confidence: high

### Files（变更文件清单）

后端实现：

- `backend/handlers/settlement_lifecycle.go`
- `backend/services/settlement_obligations.go`
- `backend/services/deposit_refund_scheduler.go`
- `backend/handlers/user_settlement.go`
- `backend/handlers/appeal.go`
- `backend/handlers/warehouse.go`
- `backend/handlers/wechatpay_callback.go`
- `backend/handlers/order.go`
- `backend/handlers/user_account_cancel.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/renewal.go`
- `backend/handlers/instrument_loss.go`
- `backend/handlers/order_terminate.go`
- `backend/handlers/order_events.go`

前端实现：

- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/src/pages/MessageDetail.jsx`
- `frontend-mobile/src/pages/Renewal.jsx`
- `frontend-mobile/src/pages-weapp/renewal/Renewal.jsx`
- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/src/pages/MyLeases.jsx`
- `frontend-mobile/src/pages-weapp/MyLeases.jsx`
- `frontend-mobile/src/components/OrderTimeline.jsx`
- `frontend-mobile/src/pages/StaffOrders.jsx`
- `frontend-pc/src/utils/orderStatus.js`
- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/pages/OrderDetail.jsx`

测试：

- `backend/handlers/settlement_lifecycle_3710_test.go`
- `backend/handlers/pending_obligations_3710_test.go`
- `backend/handlers/stock_decoupling_3710_test.go`
- `backend/handlers/settlement_notifications_3710_test.go`
- `backend/handlers/points_restore_failclosed_3710_test.go`
- `backend/services/deposit_refund_scheduler_3710_test.go`
- `backend/handlers/instrument_restore_1767_test.go`
- `backend/handlers/settlement_flow_test.go`
- `backend/handlers/state_machine_e2e_test.go`
- `backend/handlers/lease_early_return_test.go`
- `backend/handlers/weapp_staff_flow_test.go`
- `backend/handlers/weapp_staff_orders_test.go`
- `backend/handlers/staff_refund_1860_test.go`
- `backend/handlers/refund_flow_test.go`
- `backend/handlers/settlement_calculation_1738_test.go`
- `backend/handlers/refund_appeal_notify_test.go`
- `backend/handlers/damage_shortfall_3602_test.go`
- `backend/handlers/appeal_test.go`
- `backend/handlers/shortfall_1746_test.go`
- `backend/handlers/inspect_return_shortfall_test.go`
- `backend/handlers/shortfall_settlement_due_3551_test.go`
- `backend/handlers/order_detail_scope_3515_test.go`
- `backend/handlers/instrument_loss_test.go`
- `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`
- `scripts/verify-3710.sh`

文档（Core Update）：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/cases/cases.md`
- `docs/cases/settlement-accounting-rules.md`
- `docs/cases/settlement-refund-spec-v2.md`
- `docs/cases/lease.md`
- `docs/cases/instrument-loss.md`

证据产物：

- `docs/evidence/3710/plan.md`
- `docs/evidence/3710/R1-finalize-shortfall.txt`
- `docs/evidence/3710/R2-refund-lifecycle.txt`
- `docs/evidence/3710/R3-obligation-gates.txt`
- `docs/evidence/3710/R4-stock-decoupling.txt`
- `docs/evidence/3710/R5-points-failclosed.txt`
- `docs/evidence/3710/R6-notifications.txt`
- `docs/evidence/3710/R7-mobile-settlement-ui.txt`
- `docs/evidence/3710/R8-docs-sync.txt`
- `docs/evidence/3710/R9-regression-build.txt`
- `docs/evidence/3710/evidence.json`
- `docs/evidence/3710/pre-ready-3710.json`

## Dependencies

- #3709

*Model: DeepSeek V4.1 Flash 1214*

