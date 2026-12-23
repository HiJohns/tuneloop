---
id: IL-00
domain: instrument-loss
flow: 乐器丢失与找回（#1939 派生，2026-09-17 用户定义）
source: 用户需求（任何状态下乐器都可能丢失：物流途中/天灾/被盗）
---

# IL-00 乐器丢失与找回

> **定位**：乐器生命周期的横切能力——租赁中/物流中/维修中/库存中均可能丢失。
> **原则**：员工**裁量制**——填写责任方与用户责任比例/金额，系统据此计算费用（不按责任方硬编码规则）。

## LS-01 丢失登记（网点员工，weapp 乐器管理）

- 入口：员工小程序 → **丢失记录列表**（`/instrument-loss-manage`）→ 页首唯一入口「**＋ 登记丢失**」→ 登记页（乐器用 **SN 检索选择**；列表行内不再有逐行「丢失」按钮，#2615）
- 表单：描述（必填）+ **责任方**（用户/物流公司/平台/网点）+ **用户责任比例**（0-100%，系统按责任方给出默认：用户=100%、其他=0%，可改）+ 赔偿金额（员工按乐器价值填写）
- 副作用（**状态落点见 LS-03a**）：
  - 乐器 `stock_status = 'lost'`（不可再租）
  - 有租约 → **租约中止**（`orders.status = 'cancelled'`，非正常终止）→ 触发 LS-03 结算
  - 维修会话中 → 维修会话终止（已付修理费全额退 + 用户承担赔偿），丢失记录留痕（财务线下与责任方处理）
  - 纯库存 → 仅丢失记录 + 库存状态
- ops: `POST /instruments/:id/lost {description, responsible_party, user_ratio, compensation_cents, user_burden_cents?}`

## LS-02 丢失登记（平台管理员，PC 后台）

- 入口：PC 后台乐器管理 → 同 LS-01 表单
- 与 LS-01 能力一致（双入口）

## LS-03 丢失结算（系统，登记时计算）

- **用户承担赔偿** = 赔偿金额 × 用户责任比例；**员工可直接覆盖该金额**（最终裁量权）
- **已付** = 已付租金 + **押金（全额计入）**
- **应付（用户）** = **租金（按场景，见下表）** + 用户承担赔偿
  - 租期中（场景②）等价形式：`应付 = 已付租金（全额不退）+ 用户承担赔偿` → 差额 = **押金 − 用户承担赔偿**（押金抵扣赔偿，余额退 / 不足补缴）
- 判定：应付 > 已付 → **补缴**（`order_payment_records(order_type='loss', status='pending')` + 系统通知 → **未支付阻止会员升级**，membership.md M-08）；应付 < 已付 → **退款**（微信原路 + 系统通知）
- **#3710 押金口径与回调**：丢失退款 `diff_cents>0` 发起微信原路退款后 `order_refund_records.status=refunding`、`orders.deposit_refunded=false`；`REFUND.SUCCESS` 回调置 `deposit_refunded=true`（无 pending shortfall）；`diff_cents=0` 直接结清 `true`；`order_terminate` 不再无条件写 `deposit_refunded=true`；财务路径不改 `instruments.stock_status`（丢失仍按物理生命周期置 `lost`）
- 无租约（纯库存/无会话）→ 无用户结算，仅记录留痕

### LS-03a 租金口径（按丢失所处阶段，用户 2026-09-17 决策）

| 场景 | 判定 | 租金 |
|------|------|------|
| **① 去程物流中丢失**（未签收，含中转） | `orders.status ∈ {reserved, paid, pending_shipment, shipped}`（签收后才转 `in_lease`） | **0**（用户未使用） |
| **② 租期中丢失** | `orders.status = 'in_lease'` | **已付租金全额（不退剩余天数）**——2026-09-18 决策：「无论剩余多少天，都不退租金」 |
| **③ 返程物流中丢失** | `orders.status = 'returning'` | `final_daily_rent × 租赁天数`（`StartDate` → **归还寄出日**；返程期不计租）⚠️ 寄出时间数据源待定（`order_status_history` 的 `→ returning` 时间戳，或新增字段） |

> **2026-09-18 复核（本次变更范围界定）**：场景①（去程，未签收）维持「租金 0、押金全退」；场景③（返程，归还中）维持「租金至归还寄出日」——**均不变**；本次仅变更**场景②（租期中）** 的租金口径。

- **押金处理统一口径**：押金**全额计入「已付」→ 抵扣应付 → 余额退回**（即"按责任比例退押金"的等价表述；避免双重扣与文案歧义）
- **去程丢失的默认结果**：非用户责任 → 租金 0 + 无赔偿 → 应付 0，押金**全额退回**（与现有 `cancelled` 的"无条件全额退"口径自然一致）；若员工判定用户有责（如提供错误地址致滞留丢失）→ 按裁量比例产生赔偿

### LS-03b 订单与资产状态落点（用户 2026-09-17 决策：不新增订单状态）

| 对象 | 落点 | 说明 |
|------|------|------|
| 订单 | `orders.status = 'cancelled'` | 强调**非正常终止**；**不得**用 `expired`（会触发 M-08 第 1 项误判且补缴清了仍阻塞） |
| 押金 | `orders.deposit_refunded` | **仅在实际退押金（或结清）时置 true**：#3710 起 `diff_cents=0`（无退款直接结清）可置 true；`diff_cents>0` 且现金退款走微信异步（`order_refund_records.status=refunding`/pending）时保持 `false`，待 `REFUND.SUCCESS` 回调后置 true；`order_terminate` 不再无条件置 true（同族守卫） |
| 租约会话 | `lease_sessions.status = 'cancelled'` | 现有 `order_terminate` 漏关会话（不一致），丢失流程必须显式关闭 |
| 乐器 | `instruments.stock_status = 'lost'` | 防再租 |
| 状态历史 | `order_status_history`：`in_lease`(或前置) → `cancelled` | 与现有取消路径一致，便于审计 |
| 结算 | 自算（**不复用** `ConfirmSettlement/executeRefund`——其入口仅允许 `in_lease`/`returning`/`deposit_refunding`），退款单号 `loss_re_*` | |
| 台账 | `instrument_loss_records`（责任方/比例/金额/描述/照片/恢复留痕） | **丢失原因的唯一权威来源**；前端/报表按"存在 loss 记录"显示「已终止·丢失」；恢复仅"上架"留痕，无冲正字段语义（`reversed_*` 停用） |

## LS-04 追偿（轻量）

- 丢失记录本身即台账：责任方/描述/金额/比例可查
- **可见范围**：网点员工只看**本网点归属站点**的台账（按 `instruments.site_id`，与乐器列表同源）；商户管理员看本商户全量；平台管理员看本租户全量（不按站点收敛；#2515）
- 平台向第三方（物流公司）追偿**不在第一版系统内**（线下处理；如需状态追踪，后续在丢失记录上加追偿状态字段）

## LS-05 找回 = **恢复上架**（员工在乐器管理操作）（2026-09-18 简化）

- 入口：**丢失记录列表** → 该记录**详情页**（`/instrument-loss-detail?id=`）→ 「**恢复上架**」（员工 weapp + H5；列表行内不再展开恢复表单，#2615）
- 恢复表单：**是否有损坏**（是/否）+ 描述 + 照片（≤6，走 /upload）——**此设计不变**
- 动作：乐器 `stock_status → 'available'`（恢复可租）；**有损/无损留痕于丢失记录**
- **不做结算重算/冲正**；**订单保持 `cancelled`（不复活）**
- **原「分支 A（结算前取消）/ 分支 B（结算后恢复+冲正）」取消**——统一为单一「恢复上架」
- ops: `POST /instruments/:id/restore {damaged, description, photos[]}`（语义简化为恢复上架）

## LS-05a 找回冲正 —— ⛔ **已作废**（2026-09-18 决策）

> **决策**：丢失结算**不考虑找回-恢复的场景**；找回仅「恢复上架」（LS-05）。
> 原方案 B（退还基数 `user_burden` / 追加租金扣除 / 定损扣除 / 差额退款 `loss_rv_*` / 幂等 `reversed_at`）**全部取消**。
> **已实现部分的处置**：#1958 的冲正链路（`reversed_at/reversed_amount_cents/deducted_damage_cents/追加租金/退款/hold 语义`）与 #1963 的定损差额钩子**需移除/关闭**（另立修改 Issue，见 #1974 同批）。

## LS-06 违约联动

- 丢失产生的**未支付补缴** → 阻止会员升级（membership.md M-08 统一判定，`order_type='loss'`）
- 非用户责任（用户无承担金额）→ 不产生补缴，不阻塞
- **`orders.status='cancelled'` 本身不触发任何违约判定**（M-08 仅认 `expired`）；「丢失」通过 loss 记录的 pending 补缴独立阻塞，与订单终态解耦

## 角色矩阵

| 角色 | 能力 |
|------|------|
| 网点员工（weapp） | 丢失登记 / 找回 / 台账（仅本网点归属站点） |
| 平台管理员（PC） | 丢失登记 / 找回 / 记录查看（本租户全量，不按站点收敛） |
| 师傅 | 无丢失入口（不离网点；维修中丢失由员工登记） |
