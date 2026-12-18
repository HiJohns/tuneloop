---
id: M-00
domain: membership
flow: 会员与乐币总纲（手册口径 v2，#1939）
source: 平台会员规则与权益手册（9.14.docx，2026-09-01 起执行）
---

# M-00 会员与乐币总纲

> **权威口径**：本文档对齐《平台会员规则与权益手册》（2026-09-01 起执行）。凡本文与旧文档（features.md §5.2 / cases.md 会员段）冲突，以本文为准。
> **设计准则（#1939，写入 AGENTS.md）**：手册给出的所有数值（比例/上限/门槛/效期）均视为**可调整**——必须提供后台配置功能与调整用例，禁止硬编码。

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端必须分列现金退款/乐币退还/退款合计。

## 术语与单位

| 术语 | 定义 |
|------|------|
| 乐币 | 平台虚拟权益资产，**1 乐币 = 1 元人民币**；内部以分存储（`promo_points`），前端显示乐币 |
| 责任方 | 乐器丢失的责任归属：用户 / 物流公司 / 平台 / 网点 |
| 批次 | 一笔乐币获取的最小记账单元：`amount / remaining / acquired_at / expires_at` |

## 会员等级（M-01 晋升）

| 等级 | 晋升门槛 | 命名 |
|------|---------|------|
| 乐手会员 | 实名认证 + 手机绑定 + 会员费 99 元 | 默认（L1） |
| 首席会员 | 累计平台消费满 **5000 元** | L2 |
| 演奏家会员 | 累计平台消费满 **10000 元** | L3 |

## 页面边界（#2022）

- 会员中心（`MembershipCenter.jsx`）展示会员等级/权益/乐币/推广等，**不包含收货地址**
- 收货地址管理归属**个人资料**（见 `docs/cases/profile.md`）
- 注销账号入口（#3612）：会员中心 → 注销账号（H5 `/account-cancel` / weapp `pages-weapp/account-cancel/index`）；平台规则页不提供

## 关键规则

- **只升不降**：满足条件自动晋级，无降级机制
- **晋升违约校验**（M-08）：存在未结违约时**阻止晋升**（见 M-08 判定清单）
- **租金折扣**：首席 95 折 / 演奏家 9 折（定价引擎按会员等级折扣——**待立项**，见"未实现清单"）
- **累计消费口径**：`total_spending`（实付现金 C1，含租金/购物/购买乐币；**不含押金/物流费/维修费**）

## 乐币获取（M-02 批次获取）

| 途径 | 数额 | 到期日 |
|------|------|--------|
| 入会赠送 | 99 乐币 | 获取日 + **2 年** |
| 邀请奖励 | 按推荐人级别的 `gift_policies.referral_reg_points`（手册值 10 乐币/人，上不封顶） | 获取日 + 2 年 |
| 裂变奖励（M-04） | 被邀请人有效消费 × 推荐人等级比例 | 获取日 + 2 年 |
| 平台活动 | 运营配置 | 运营配置 |
| 购买乐币 | 用户自选数额 | 获取日 + 2 年 |

## 乐币使用（M-03 抵扣）

- 使用范围：**仅 `rent`（初次付款）与 `renewal`（续期/续租）可使用乐币**；押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止
- 基数与单位：抵扣基数为**券后租金 `R_after_coupon`**（`rent` 取券后租金；`renewal` 取续期租金），比例取下单快照 `points_policy_snapshot`；1 乐币 = 1 元，整点/整数元使用；押金、物流与其他费用不进基数
- 抵扣上限：`cap = floor(R_after_coupon × ratio_snapshot)`；**pay_ratio 手册值 = 100%（全额抵扣），后台可调**；超出上限或非整点拒绝
- 消费扣减顺序：**FIFO——先到期先扣**（同到期按获取时间）；每次扣减按批次留痕

## 乐币效期与过期（M-05）

- 每个批次：`acquired_at`（获取日）→ `expires_at`（获取日 + 2 年；**运营可调**）
- 余额 = **未过期批次 remaining 之和**（`users.promo_points` 快照已随 #1983 阶段 2 删除，读路径统一 `SUM(未过期批次)`）
- **过期清扫**：`remaining > 0 且 expires_at < now` → 清零留痕（`expired_cents`/`expired_at` + `points_transactions(type='expired')`）+ 余额扣减
- **到期提醒**：`expires_at - 30 天`推送提醒（复用 notifications + 小程序订阅消息）
- 找回/退回的乐币：**恢复原批次** remaining（保留原到期日）；原批次已清零部分不恢复（过期清零不可逆）

## 裂变奖励（M-04 推荐人返佣）

| 推荐人等级 | 比例（手册值，**可调**） |
|-----------|------------------------|
| 乐手 | **2%** |
| 首席 | **5%** |
| 演奏家 | **8%** |

- 基数：被邀请人的**有效消费**（租金；购物/购买乐币待商城/购买入口落地后纳入）
- **排除**：押金、物流费、维修费
- 触发：被邀请人订单**成功完结**时发放（完结后 15 天内有效即可，实现为完结即时）
- 受益人：**推荐人**（`referrals` 表回溯）
- 来源字段：`gift_policies.referral_ratio`（按推荐人级别，level-0 兜底）

## 退款差额结算（M-06，**取消"退款返点给自己"**）

- 付款 `R0 = C0 + A0`（现金 + 乐币抵扣）；退款时按实际租期重算券后租金 `R_after_coupon_actual`（`overdue_rent` 计入租金，`overdue_penalty` 不计入；不含押金/物流/定损）
- **提前归还**：`p_cap = floor(R_after_coupon_actual × ratio_snapshot)`（整点）；`p_consumed = min(p_used, p_cap)`；`p_refund = p_used − p_consumed`（整点），乐币超额退回原批次，少用不补、不折现
- **正常返还只退押金**：押金不含乐币，正常返还退还场景不涉及退乐币（`gift_points_refunded = 0`）
- **取消订单**全额退还该订单实际使用的乐币（整点）是独立合法路径，不套用提前归还的上限差额法
- 现金、押金、额外费用分别核算；守恒关系 `退乐币价值 + 退现金 = 实收 − 实付` 必须成立；成功结算须满足 `现金退款 ≤ 实收现金`、`退款合计 ≤ 实付总额`
- 展示/账本口径：API `cash_refundable` = 现金退款毛额、API `payable_shortfall` = 毛额缺口、`net_cash` = 执行口径（>0 退款、<0 补缴、=0 直接 completed）；落库 `settlements.cash_refundable` = 实际现金净退款；`gift_points_refunded` = 乐币退还面值；`total_refund` = API `cash_refundable`（现金退款毛额）+ 乐币退还面值；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端分列现金退款/乐币退还/退款合计，禁止混加为「退款·微信」
- **手册无"退款返点给自己"福利 → 已移除**（`refund_rebate`/`SelfSpendRatio` 分支废除）

## 乐币规则配置（M-07，数值可调）

`gift_policies` 按会员级别（level-0 兜底）配置，PC「系统管理 → 乐币规则」维护（原「赠点策略」，#1945 合并）：

| 列 | 手册默认 | 可调范围 |
|----|---------|---------|
| `pay_ratio` | **1.0（全额抵扣）** | 0 ~ `pay_ratio_max`（全局上限，默认 1.0） |
| `referral_ratio` | 乐手 0.02 / 首席 0.05 / 演奏家 0.08 | 0 ~ 1.0 |
| `referral_reg_points` | 10 | 0 ~ 100000 |

**全局参数**（`system_settings`，PC「乐币规则」页全局参数卡片）：

| 键 | 默认 | 可调范围 |
|----|------|---------|
| `pay_ratio_max` | 1.0 | 0 ~ 1.0 |
| `point_batch_validity_months` | 24 | 1 ~ 120 |
| `point_expiry_reminder_days` | 30 | 0 ~ 365 |

- ~~`refund_ratio`（退款返点）~~：**字段废弃**（M-06 决策）
- 旧表 `membership_gift_ratios`（SelfSpendRatio/ReferralSpendRatio）**退役**（代码引用清零，表保留）

## 违约判定（M-08，晋升阻塞）

存在以下**任一**未结状态 → 阻止晋升：

| # | 违约项 | 数据判定 |
|---|--------|---------|
| 1 | 逾期未归还 | `orders.status = 'expired'` |
| 2 | 补缴未支付 | `order_payment_records.status='pending' AND order_type IN ('damage','repair','loss')` |
| 3 | 损坏流程未结 | `orders.status IN ('pending_damage_response','damage_appealing')` |
| 4 | 申诉未决 | `appeals.status IN ('pending','reviewing','forwarded')` |

> 口径 = **当前未结**（结清/归还后解除，可恢复）；与手册"历史无记录"字面差异已在发布条款中明确为"无未结记录"。

## 未实现清单（手册已承诺，另行立项）

- 租金折扣（首席 95 折 / 演奏家 9 折）——定价引擎按会员等级
- 售后权益（免费调试维护 1/2 次/年）
- 商城兑换（首席/演奏家）
- 购买乐币入口/限额的产品化配置
