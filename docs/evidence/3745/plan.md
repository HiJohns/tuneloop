## Accepted Plan (Rev 1)

Issue: #3745 — [Sub-task of #3711] 同步 UI 规格文档（四段式分账展示/文案颜色/状态契约）
Checks-Index: v1
Tags: doc, ui, status:todo

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "doc,ui,status:todo" --files "docs/spec/ui/ui.md,docs/en/ui.md,docs/cases/settlement-refund-spec-v2.md,docs/cases/settlement-accounting-rules.md,scripts/verify-3745.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `core-doc-check.md` / `core-update-audit.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`（流程标签，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：本单是纯文档同步，无代码/无页面控件改动/无接口/无迁移/无外部 API/无 E2E/session 重放）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go` / `npm` / `make` / 全量 pre-ready、未创建 worktree、未修改任何业务文档或代码。文档改动与证据由 `/work` 在 worktree 完成。

## 0. 现状核对（只读，baseline `origin/develop` @ `98aaa8a65`，已含 #3709/#3710）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | 后端已输出统一分账户字段：`fee_detail.paid_block` / `payable_block`（含 `damage_fee`、`subtotal`） / `points_account` / `cash_account` / `payable_account`，`settlement.refund_status` / `payable_shortfall` / `breakdown.prepaid_points_used_cents`；`net_block`、`total_refund`、`cash_refundable`、`payable_shortfall` 等旧字段仅兼容/deprecated | `backend/handlers/order.go:405-470,619-641`；`backend/handlers/user_settlement.go:1228-1262,1327-1500`；`docs/spec/api/api.md:3998-4075,4131`；`docs/cases/settlement-refund-spec-v2.md:15-24` | 文档必须只引用真实字段名，不得自造字段或改后端口径 |
| F2 | `docs/spec/ui/ui.md` 已有 #3709 增量 §2.14a，但仍残留旧展示契约：§2.11 第 1502 行「退款合计」读写 `settlement.total_refund`；§2.14a 第 1624 行净额段仍以 `net_block.direction` 为展示方向；§3.12 第 3229-3234 行仍有 `net_block.direction`/「退款合计」；§3.33 第 4551 行仍写「直接渲染 `fee_detail` 三段（`paid_block` / `payable_block` / `net_block`）」 | `docs/spec/ui/ui.md:1501-1504,1616-1624,1762-1782,3228-3235,4538-4552` | 需同步为四段式分账展示，并把旧口径显式标注 superseded/deprecated |
| F3 | `docs/spec/ui/ui.md` 缺统一文案/颜色语义章节（黑/灰/绿/红/蓝/橙；禁「乐币账户」「现金账户」；乐币「消耗/退还」无负号并附面值；损坏赔偿统一；不写「仅」字）与移动端 MessageDetail 独立展示契约 | `docs/spec/ui/ui.md` 全文无 §1.8 / §2.14b；`grep -n "MessageDetail" docs/spec/ui/ui.md` 仅在路由表第 195 行出现 | 需新增 §1.8 与 §2.14b，并在 §2.14 Payment 补齐 damage/payment_shortfall/appeal/refund/取消退款展示 |
| F4 | `docs/spec/ui/ui.md` 顶部公共口径（第 8 行）与 `docs/cases/settlement-refund-spec-v2.md`（第 11/19/72/321 行）、`docs/cases/settlement-accounting-rules.md`（第 8/119/175 行）仍写「前端分列现金退款/乐币退还/退款合计」，与 #3711 禁止跨账户混合「退款合计」冲突；两份 cases 文档含大量定稿算法规格与 fenced 伪代码，不能改写算法 | `docs/spec/ui/ui.md:8`；`docs/cases/settlement-refund-spec-v2.md:11,19,72,321`；`docs/cases/settlement-accounting-rules.md:8,119,175` | 只更新/标注前端展示口径；算法 fenced 代码块与公式保持逐字不变 |
| F5 | `docs/en/ui.md` 为真实存在的英文 UI 文档（535 行，仅摘要式英文段落，历史上 #2334 等以追加英文小节同步）；当前无本单结算展示契约英文镜像 | `docs/en/ui.md`（无 settlement display / four-section / net_cash_direction 段落）；`git log --oneline -5 -- docs/en/ui.md`（#2334 等提交同步 en mirror） | 需在 `docs/en/ui.md` 追加英文展示契约摘要，保持双语同步约定 |
| F6 | 父单 #3711 与子任务 #3746/#3747/#3748 明确：文档子任务 #3745 单独负责 `docs/spec/ui/ui.md` 同步；前端实现由 #3747/#3746/#3748 承担，不在本单改代码 | `gh issue view 3711`（Sub-tasks 表）；`docs/evidence/3747/plan.md:39`；`docs/evidence/3746/plan.md`（第 8 项明确不改 `docs/spec/ui/ui.md`） | 本单不改任何 `frontend-*`/`backend/**`；文档契约作为前端三单的验收依据 |
| F7 | 现有文档证据运行器模式：`scripts/verify-lib.sh` + `scripts/contract-tokens.sh`（首行 provenance、末行 `RESULT: PASS|FAIL`、token 全由计划 Evidence Contract 唯一声明）；近期 #3718 有纯文档静态契约行（r5）先例 | `scripts/verify-3718.sh`（r5 文档 grep）；`scripts/verify-lib.sh`；`scripts/contract-tokens.sh` | 本单全部 3 行为静态断言 runner `scripts/verify-3745.sh`，不引入 Node/构建/浏览器依赖 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置 |
|---|---|
| 1. 统一四段式结构（实付部分 / 实际应付部分 / 分账结算[乐币明细 + 现金明细] / 结算状态与操作）并列出每段字段与数据来源 | `docs/spec/ui/ui.md` §2.14a 逐段定义四段式顺序、每行标签与后端字段来源（§1.1 明细）；§2.11/§2.14/§2.18/§2.14b/§3.12/§3.33 全部以 §2.14a 为单一契约引用并写页面差异（§1.3） |
| 2. 文案与颜色规范：标题「乐币明细」「现金明细」、乐币消耗/退还不带负号附面值、损坏赔偿统一、六色语义、不写「仅」字 | 新增 `docs/spec/ui/ui.md` §1.8（通用文案/颜色语义，含六色值表与禁词）；§2.14a 引用 §1.8 并给出 `消耗 1 点（面值 ¥1.00）`/`退还乐币 9 点（面值 ¥9.00）` 精确样例 |
| 3. 状态与操作契约：`net_cash` 唯一方向且互斥；`payable_shortfall > 0` 任意状态展示可补缴；员工不禁用退款按钮；顾客补缴后提示「顾客已补缴 ¥X」；`refund_status` 驱动退款中/已退款/退款失败；仅退乐币同步完成显示已完成；`deposit_refunding` 统一「结算处理中」 | §2.14a 第 4 段「结算状态与操作」逐条锁定；§2.11/§3.12/§3.33 分别写顾客/员工/PC 差异；旧文案「押金退款中」标 superseded |
| 4. 收支记录按渠道分列（现金退款 / 乐币退还 / 其他；渠道中文映射；禁止混合「退款 · 微信」行）；禁止跨账户混合「退款合计/净额」或乐币面值与现金相加 | §2.14a 新增「收支记录渠道分列」小节：固定分组顺序、完整 method 映射表、禁止混加/混合行；§2.11/§3.12/§3.33/§2.14b 同步 |
| 5. 前端只读后端分账户字段、不做金额合计/差额/方向推算；定损接受/验收后为最终金额不标「预估」 | §2.14a 新增「数据来源与只读边界」小节：列出允许读取字段、禁止读取的旧字段与禁止的客户端算术/方向推断；明确定损接受/验收后最终金额不标「预估」；§2.14/§2.18 同步 |
| 6. 覆盖页面清单：移动端 OrderDetail H5/weapp、Payment H5/weapp、ReturnSettlement、MessageDetail、PC OrderDetail | §2.14a 页面覆盖清单 + §2.11（OrderDetail）/§2.14（Payment）/§2.18（ReturnSettlement）/§2.14b（MessageDetail）/§3.12（员工 OrderDetail 共用 OrderDetail）/§3.33（PC OrderDetail）逐页更新（§1.3） |
| 验收要点：diff 覆盖全部章节；静态断言验证新契约关键词存在、旧契约更新/标注 supersede；不改无关章节；双语同步；计划含 Matrix/Contract/G0/Files/Workload 且 plan-lint/pre-ready 通过；证据持久化于 `docs/evidence/3745/` | R1（§1.8 + §2.14a 新契约静态断言 + 禁词检查负例）、R2（六处章节同步 + 旧口径 superseded + 无关章节与文件范围守卫 + 负例）、R3（cases 展示契约追加 + 算法 fenced 块不变 + EN mirror + 负例）；证据 runner `scripts/verify-3745.sh` 输出 `R1/R2/R3` 到 `docs/evidence/3745/`，`/work` 生成 `plan.md`/`evidence.json`/`pre-ready-3745.json` |

## Core Update

`[Core Update Required]`（`AGENTS.md` → `## Core Documents` 列明 `docs/spec/ui/ui.md` 为核心文档；本单即是核心文档同步，无冲突但需正式记录）。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 已有 #3709/#3710 增量 §2.14a 与 §3.12/§3.33 状态片段，但无统一文案/颜色章节、无四段式完整字段矩阵、各页仍有「退款合计」/`net_block.direction`/旧退款区活跃口径、无 MessageDetail 契约 | 新增 §1.8；重写/扩展 §2.14a；新增 §2.14b；更新 §2.11、§2.14、§2.18、§3.12、§3.33；旧口径逐处替换或标 `superseded` | #3711 运营确认的四段式分账展示、文案颜色、状态/补缴/退款契约需成为前端 #3747/#3746/#3748 的统一验收依据 |
| `docs/en/ui.md` | 历史摘要式英文镜像，无本单结算展示契约 | 文末追加 `## Settlement display contract (#3711 / #3745)` 英文摘要 | 仓库 UI 文档有英文镜像，按既有 #2334 先例同步新增小节 |

> 非核心文档（仅追加前端展示口径，不改后端算法规格）：`docs/cases/settlement-refund-spec-v2.md` 新增 §17；`docs/cases/settlement-accounting-rules.md` 新增 §10.9；两文档中仅涉及「前端展示」的旧措辞原位标注 `superseded`，所有 fenced 代码块/公式逐字保持不变（R3 校验）。

## 1. 文档设计（实现前锁定）

### 1.1 `docs/spec/ui/ui.md` 新增 §1.8（通用文案与颜色语义）

在 §1.7 之后、`## 二、用户端` 之前新增：

- 标题锁定：`### 1.8 结算展示文案与颜色语义（#3711）`
- 标题/术语：结算分账标题固定为「乐币明细」「现金明细」；**不得使用**「乐币账户」「现金账户」；损坏赔偿统一写「损坏赔偿」；用户面页面/通知文案**不写「仅」字**，只描述实际存在的状态。
- 乐币文案：统一「消耗 / 退还」，点数**不带负号**并同时展示点数与面值，精确样例含 `消耗 1 点（面值 ¥1.00）`、`退还乐币 9 点（面值 ¥9.00）`；「乐币明细」行固定 `使用乐币` / `本单消耗` / `退还乐币`。
- 六色语义表（给出色值与用途）：黑色 `#000000`（中性事实与总额：合同租金/实际租金/实际应付合计/合计实付/非零已收现金/消耗乐币）；灰色 `#71717a`（明细/面值/括号说明/零值）；绿色 `#16a34a`（优惠/退还：优惠券抵扣/退还乐币/应退现金/已退现金）；红色 `#ef4444`（收费/扣款/需补缴：损坏赔偿/逾期费/应补缴现金）；蓝色 `#2563eb`（仅链接/可点击文案，不用于金额）；橙色 `#f59e0b`（状态：待补缴/结算处理中/处理中）。
- 禁止文案：不得把乐币面值与现金相加为「退款合计」「净额」；不得同时展示「应退现金」与「应补缴现金」；不得使用旧混合数字「应退 ¥7」「应退款 ¥9」。

### 1.2 `docs/spec/ui/ui.md` §2.14a（canonical 四段式分账展示契约）

将现有 `### 2.14a 结算/定损/补缴分账户展示契约（#3709）` 标题替换为：

`### 2.14a 结算四段式分账展示契约（#3709 / #3710 / #3711）`

保留并重写其下内容为以下锁定小节（顺序固定，供 R1 逐项断言）：

1. **适用范围与页面覆盖**：移动端 `OrderDetail.jsx`（H5 + `pages-weapp/order-detail/OrderDetail.jsx`）、`Payment.jsx`（H5 + `pages-weapp/payment/Payment.jsx` 的 `damage` / `payment_shortfall` / `appeal` / `refund` / 取消退款）、`ReturnSettlement.jsx`、`MessageDetail.jsx`、员工端订单详情（`StaffOrderDetail` 路由共用 `OrderDetail.jsx`，weapp 独立页面同口径）、`frontend-pc/src/pages/OrderDetail.jsx`。
2. **数据来源与只读边界**：
   - 只读 `fee_detail.paid_block` / `payable_block` / `points_account` / `cash_account` / `payable_account`，`settlement.refund_status` / `refund_method` / `payable_shortfall` / `breakdown.prepaid_points_used_cents`，`payment_records` / `refund_records`；结算预览页只读 `GET /api/user/settlements/:id/calculate` 的同名账户对象；支付确认页只读 `/pay/api` 计算 details；通知详情只读 `ref.damage` 分账户字段；
   - 复用字段：`payable_account.payable_total_cents`（与 `payable_block.subtotal` 逐分一致）、`points_account.used_points` / `consumed_points` / `refund_points` 及 `used_cents` / `consumed_cents` / `refund_cents`、`cash_account.cash_paid_collected_cents` / `cash_refundable_cents` / `cash_shortfall_cents` / `net_cash_cents` / `net_cash_direction`、`payable_account.overdue_fee_cents` / `shipping_fee_cents` / `damage_fee_cents`、`payable_block.damage_fee.amount`；
   - **前端不做任何金额合计、差额、方向推算**；方向只读 `net_cash_direction`（`refund|shortfall|none`），未知/缺失不显示方向行；旧字段 `net_block` / `total_refund` / `fee_items` / `discounted_due` 不再作为展示、合计或方向来源（`net_block` 标注 deprecated / superseded）；毛额 `*_gross_cents` 仅对账/明细，不得作为并存动作下发；
   - **金额定稿**：定损接受 / 申诉终裁 / 验收后为最终金额，不标「预估」；补缴展示与退款状态互不阻塞。
3. **四段式结构（固定顺序）**：
   - **实付部分**：合同租金（日期、阶梯明细）、优惠券抵扣、押金（0 显示「免押金」）、续费（各次阶梯与优惠）、合计实付（`paid_block.subtotal`）、支付构成（`乐币消耗 X 点（面值 ¥Y）` 取 `points_account.used_points`/`used_cents`；`现金实付 ¥Z` 取 `cash_account.cash_paid_collected_cents`；`预付点` 仅 `settlement.breakdown.prepaid_points_used_cents > 0` 时显示）。
   - **实际应付部分**：实际租金（按实际租期阶梯明细）、优惠券抵扣、逾期费、物流费、**损坏赔偿**（`payable_block.damage_fee.amount`，缺失回退 `payable_account.damage_fee_cents`，红色）、实际应付合计（只读 `payable_block.subtotal`，缺失回退 `payable_account.payable_total_cents`，不做加法）、支付构成（`乐币消耗 X 点（面值 ¥Y）` 取 `points_account.consumed_points`/`consumed_cents`；`现金应付 ¥Z` 取 `cash_account.cash_shortfall_cents`）；与实际应付金额相同的「（折后）应付」不重复展示（旧行 superseded）。
   - **分账结算**：
     - **乐币明细**（不得「乐币账户」）：`使用乐币 X 点`（`used_points`）、`本单消耗 X 点（面值 ¥Y）`（`consumed_points`/`consumed_cents`）、`退还乐币 X 点（面值 ¥Y）`（`refund_points`/`refund_cents`，点数不带负号，退还 >0 绿色、零值灰色）。
     - **现金明细**（不得「现金账户」）：固定显示 `已收现金 ¥X`（`cash_paid_collected_cents`，非零黑/零灰）；只显示唯一方向：`net_cash_direction=refund` → `应退现金 ¥X`（`cash_refundable_cents`，绿）；`net_cash_direction=shortfall` → `应补缴现金 ¥X`（`cash_shortfall_cents`，红）并附明细 `其中：逾期费` / `其中：物流费` / `其中：损坏赔偿`（取 `payable_account.overdue_fee_cents` / `shipping_fee_cents` / `damage_fee_cents`，仅 >0 显示，不求和）；`net_cash_direction=none` → `无需现金退补`（灰）；两方向**不得同时出现**；不展示跨账户混合「退款合计」「净额」，不将乐币面值与现金相加。
   - **结算状态与操作**：状态徽标（`待补缴` / `结算处理中` / `退款失败` / `已退款` / `已完成` / `处理中`，橙/红/绿语义）；`refund_status` 驱动退款状态：`pending` → 待补缴（有 `payable_shortfall > 0`）或处理中，`refunding` → 退款处理中，`completed` → 有现金退款显示已退款、仅退乐币同步完成显示已完成、无资金动作显示无需退款，`failed` → 退款失败并允许重试；`deposit_refunding` 状态标签统一为「结算处理中」；`payable_shortfall > 0` 在**任意订单状态（含 completed）**均显示需补缴金额与「去补缴」（顾客侧）或「待顾客补缴」（员工侧）；员工退款按钮**不得因待补缴而禁用**，仅按退款处理中/加载态门控；顾客补缴后员工侧提示「顾客已补缴 ¥X」（取 `cash_account.cash_shortfall_cents`，取消/过户订单不误显）；仅退乐币同步完成显示「已完成」。
4. **收支记录按渠道分列**：支付记录/退款记录逐条展示，退款记录按渠道分组，固定顺序「现金退款」→「乐币退还」→「其他」（仅渲染存在的分组）；渠道中文映射：`wechat_pay` → `现金退款（微信）`、`cash_withdrawal` → `现金退款`、`gift_points` → `乐币退还`、`prepaid` → `预付点`、空/未知 → `退款`（fail-safe，不得回退「微信」）；禁止「退款 · 微信」混合行；禁止跨账户「退款合计」「净支出」「净额」。
5. **定损 / 补缴 / 退款确认页与通知**：定损通知/确认框/消息详情（`ref.damage`）的 `refund`/`shortfall` 仅表示现金应退/应补缴且按 `net_cash_direction` 互斥，乐币退还由 `points_refund`（点）/`points_refund_cents`（面值分）单列；按实际存在项分列展示，不得出现「应退 ¥7」「应退款 ¥9」；接受定损后 `amount`/`pay_amount` = 现金补缴 `shortfall`，现金方向为退款/零时不得引导付款；补缴页按 `payment_shortfall` details 展示券后租金/物流/逾期/损坏/应付合计/已收现金/乐币消耗/乐币退还分列；补缴通知只围绕补缴义务不引用退款进度，补缴成功通知独立幂等；通知标题统一「结算通知」，文案不写「仅」字。
6. **Superseded 旧口径表**：显式列出旧口径 ↔ 新契约（`退款合计`/`settlement.total_refund` 驱动退款区 → 分账结算 + 渠道分列；`net_block.direction` 展示方向 → `cash_account.net_cash_direction`；乐币显示「待退租金」 → 乐币明细「退还乐币」；`deposit_refunding` 旧文案「押金退款中」 → 「结算处理中」；重复的「（折后）应付」 → 实际应付合计；前端混算/客户端合计 → 只读字段）。表内旧词行必须带 `superseded / deprecated / 已废弃` 标记。

### 1.3 逐页同步（`docs/spec/ui/ui.md` 既有章节）

- **§2.11 用户订单详情**：费用信息/结算明细/退款区 bullets 替换为「四段式按 §2.14a」；保留页面数据源 `GET /api/orders/:id`、状态按钮表；更新 `退回`/退款说明，补充 `deposit_refunding`=「结算处理中」，删除活跃的「退款合计」/`settlement.total_refund > 0` 判定，注明旧退款区 superseded；收支记录改为渠道分组（现金退款/乐币退还/其他 + 渠道中文映射 + 禁「退款 · 微信」）。旧行需标 `superseded`。
- **§2.14 订单支付**：在现有身份门控段之后新增结算类支付子项，覆盖 `damage` / `payment_shortfall` / `appeal` / `refund` / 取消退款：只读服务端计算 details 分账户字段；按 `net_cash_direction` 互斥展示应退现金/应补缴现金/无需现金退补，乐币消耗/退还点数+面值分列，损坏赔偿统一文案；禁止旧混合「应退 ¥7」「应退款 ¥9」；现金方向为退款/零时不显示付款动作；补缴页不引用退款进度；文案颜色按 §1.8；weapp 仍 Taro 组件。
- **§2.18 移动端归还结算页**：保留布局/间距规范与乐币使用规则；第 4 条「退款明细」替换为按 §2.14a 四段式/分账语义（数据源 `GET /api/user/settlements/:id/calculate` 的 `points_account`/`cash_account`/`payable_account`，唯一方向 `net_cash_direction`，实际应付合计取后端字段，损坏赔偿行，乐币消耗/退还点数+面值）；删除「待退租金」旧口径（如有）并把旧「退款合计」/`total_refund` 预览公式标为 superseded/deprecated（不改后端公式）；说明金额定稿后不标「预估」。
- **§2.14b 新增 `### 2.14b 移动端消息详情结算展示（#3711）`**（置于 §2.14a 与 §2.15 之间）：覆盖 H5/weapp `MessageDetail.jsx`；定损通知/确认框只读 `ref.damage` 分账户字段（`refund`/`shortfall` 为现金互斥方向、`points_refund`/`points_refund_cents` 单列乐币退还，`net_cash_direction`），不得出现旧混合数字，现金退款/零方向不得引导付款并沿用 `payment_required`/`payment_type` 分流；补缴通知只围绕补缴义务 + 补缴明细（券后租金/物流/逾期/损坏/应付合计/已收现金/乐币分列）；状态文案 `deposit_refunding`=「结算处理中」、`refunding`=「退款处理中」、`failed`=「退款失败」；文案颜色按 §1.8，不写「仅」字。
- **§3.12 员工订单详情（移动端）**：费用信息下的「分账户段」「净额段」合并为「四段式按 §2.14a」（四段顺序、字段覆盖、无 `net_block`/「退款合计」）；结算状态更新为状态徽标 + `refund_status` 映射（含仅退乐币已完成）；`payable_shortfall > 0` 任意状态展示需补缴，员工只读「待顾客补缴」且退款按钮不被待补缴禁用，顾客补缴后显示「顾客已补缴 ¥X」；`deposit_refunding` 统一「结算处理中」；退款区改为渠道分组并标旧口径 superseded；现有员工退款说明保留但补「退款按钮仅在退款处理中/加载态禁用」。
- **§3.33 PC 订单详情**：第 6 项金额明细改为按 §2.14a 四段式展示 `fee_detail` 账户字段 + `settlement` 状态/补缴；补充状态与操作区（只读，无退款按钮；待补缴任意状态 + 员工侧「待顾客补缴」/「顾客已补缴 ¥X」；`deposit_refunding`「结算处理中」）；收支记录逐条按渠道分组「现金退款/乐币退还/其他」并保留中文映射，删除 PC 旧「退款（`method`）」原始渠道展示与混合合计口径；旧 `net_block` 三段/`退款合计` 标 superseded。保持 #3515 只读边界与 #3516 修改金额入口不受影响（文档说明）。

### 1.4 cases 文档（仅前端展示契约，算法不改）

- `docs/cases/settlement-refund-spec-v2.md`：在 §16 之后、末尾 footer 之前新增 `## 17. 前端展示契约（#3711 / #3745）`，内容为精简引用版：四段式顺序与字段来源、乐币明细/现金明细/文案颜色（引用 `docs/spec/ui/ui.md` §1.8/§2.14a）、状态/补缴/退款契约、渠道分列、只读后端字段与金额定稿、覆盖页面清单、旧口径 superseded；明确「本节仅定义前端展示，不改变 §0–§16 任何算法/计算/守恒式」。原位修改仅限第 11/19/72/321 行中含「退款合计」的前端展示措辞，追加 `（#3711 展示口径 superseded：见 §17）` 或替换为不混加表述，**不得改动任何 fenced 代码块、公式或算法数值**。
- `docs/cases/settlement-accounting-rules.md`：在 §10.8 之后新增 `### 10.9 前端展示契约（#3711 / #3745）`，同样仅引用展示契约并声明不改变 §10.2/§10.3 公式与 §1–§9 记账口径；原位修改仅限第 8/119/175 行中含「退款合计」的前端展示措辞并带 `superseded` 标记，不改 fenced 公式。
- 旧词标注规则（R2/R3 断言）：`docs/spec/ui/ui.md` 中任何仍含 `退款合计`、`net_block`、`total_refund`、`待退租金`、`押金退款中`、`乐币账户`、`现金账户`、`应退款` 的行必须同时含 `superseded`/`已废弃`/`deprecated`/`取代`/`禁止`/`不得`/`禁用` 之一；cases 文档中任何仍含 `退款合计` 的行必须含 `superseded`/`已废弃`/`deprecated`/`禁止`/`不得`/`取代` 之一。

### 1.5 `docs/en/ui.md` 英文镜像

文末追加 `## Settlement display contract (#3711 / #3745)`，英文摘要覆盖：four-section layout（Paid section / Actual payable section / Split settlement[Points details + Cash details] / Settlement status and actions）、copy/color semantics（black/gray/green/red/blue/orange，no 「乐币账户」「现金账户」, no negative point sign, face value shown, 「损坏赔偿」 unified, no「仅」）、`net_cash_direction` single direction exclusivity、`payable_shortfall > 0` any status（including completed）with customer pay CTA and staff notice「顾客已补缴 ¥X」/refund button not disabled by shortfall、`refund_status`/`deposit_refunding`=「结算处理中」/points-only refund=「已完成」、channel grouping（现金退款 / 乐币退还 / 其他；mapping wechat_pay/cash_withdrawal/gift_points/prepaid/unknown；no mixed「退款 · 微信」）、read-only backend account fields / no client totals or direction inference / no「预估」after final amount、page coverage list、legacy terms superseded。

### 1.6 `scripts/verify-3745.sh`（证据 runner，遵循 #3046）

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3745`；末行 `verify_lib_finish 3745`；`verify_lib_dirty` 排除 `docs/evidence/3745` 与 `tmp`（只统计 tracked 产品文件）；支持 `r1|r2|r3|all`；产物只写 `docs/evidence/3745/R*.txt`；无 Node/构建/浏览器依赖（文档静态断言）。
- 定义 `BASE_REF="${BASE_REF:-origin/develop}"`，`BASE_SHA="$(git merge-base HEAD "$BASE_REF")"`（缺失则 exit 2 基础设施错误，不得 PASS）。
- `r1` → `docs/evidence/3745/R1-canonical-ui-contract.txt`：校验 `docs/spec/ui/ui.md` 存在 §1.8 与 §2.14a 标题、四段式/子标题、字段名、状态/补缴/退款/颜色/渠道/只读/定稿/页面覆盖关键词（逐项 `grep -F` 或等价）；禁词检查（`乐币账户`/`现金账户` 仅允许出现在含 `不得`/`禁止`/`禁用` 的行）；输出 tokens `UI_CANONICAL_CONTRACT_OK`、`UI_FOUR_SECTIONS_OK`、`UI_FIELD_SOURCES_OK`、`UI_COPY_COLOR_OK`、`UI_STATUS_OPS_OK`、`UI_CHANNEL_GROUPING_OK`、`UI_READONLY_FINALITY_OK`、`UI_PAGE_COVERAGE_OK`、`UI_FORBIDDEN_TERMS_FOUND`、`UI_NEG_FORBIDDEN_DETECTED`；其中 `UI_NEG_FORBIDDEN_DETECTED` 由对合成文本（含不允许的「乐币账户」）运行同一检查函数必须判失败来证明可证伪。
- `r2` → `docs/evidence/3745/R2-page-sections-supersede.txt`：逐节校验 §2.11、§2.14、§2.18、§2.14b、§3.12、§3.33 的关键词与 §2.14a 引用；校验 ui.md 旧词行标记规则（见 §1.4）；校验未改章节（从 `git show "$BASE_SHA":docs/spec/ui/ui.md` 与当前文件抽取 `### 2.15 电子合同`、`### 3.1 技术栈`、`### 1.5 路径与交互原则` 三节做逐字比较必须一致）；校验 `git diff --name-only "$BASE_SHA"` 仅允许 `docs/spec/ui/ui.md`、`docs/en/ui.md`、`docs/cases/settlement-refund-spec-v2.md`、`docs/cases/settlement-accounting-rules.md`、`scripts/verify-3745.sh` 及 `docs/evidence/3745/` 下路径；输出 tokens `PAGE_ORDER_DETAIL_OK`、`PAGE_PAYMENT_OK`、`PAGE_RETURN_SETTLEMENT_OK`、`PAGE_MESSAGE_DETAIL_OK`、`PAGE_STAFF_ORDER_DETAIL_OK`、`PAGE_PC_ORDER_DETAIL_OK`、`LEGACY_UI_TERMS_MARKED`、`UNRELATED_SECTIONS_UNCHANGED`、`SCOPE_FILES_ONLY`、`R2_NEG_LEGACY_DETECTED`（合成未标注旧词文本必须被同一检测判失败）。
- `r3` → `docs/evidence/3745/R3-cases-en-sync.txt`：校验 settlement-refund-spec-v2.md 含 `## 17. 前端展示契约（#3711 / #3745）` 关键内容、accounting-rules.md 含 `### 10.9 前端展示契约（#3711 / #3745）` 关键内容、cases 旧词 `退款合计` 行标记规则；抽取 base 与当前两文档的所有 fenced 代码块（三个反引号围栏内容）比较必须逐字一致（算法不变），并校验 base 的所有既有 `## ` 标题仍存在；校验 `docs/en/ui.md` 含英文镜像标题与关键词；输出 tokens `DISPLAY_REFUND_SPEC_OK`、`DISPLAY_ACCOUNTING_RULES_OK`、`ALGORITHM_FENCES_UNCHANGED`、`EN_MIRROR_SYNCED`、`LEGACY_CASES_TERMS_MARKED`、`R3_NEG_ALGORITHM_MUTATION`（对临时副本篡改一个 fenced 字符必须被检测判失败）、`R3_NEG_LEGACY_CASES`（合成未标注旧词必须被检测判失败）。
- `/work` fix commit 后在干净 worktree 运行 `bash scripts/verify-3745.sh all` 生成 R1–R3，另生成 `docs/evidence/3745/plan.md`（与本计划评论逐字一致）、`docs/evidence/3745/evidence.json`（schema v1、`dirty=false`、每合同行恰好一条 `pass=true`、`commit`=最新 fix commit、`checks_applied` 含 selector 5 模块 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `core-doc-check.md` / `core-update-audit.md`）与 `docs/evidence/3745/pre-ready-3745.json`。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `docs/spec/ui/ui.md` §1.8 文案颜色语义 + §2.14a 四段式分账展示契约（四段结构/字段来源/状态与补缴/渠道分列/只读与定稿/页面覆盖/禁词）静态断言 + 可证伪负例 | `docs/spec/ui/ui.md`、`scripts/verify-3745.sh` | `bash scripts/verify-3745.sh r1`（grep -F 静态契约断言 + 合成负例自检） | 文档同步后的 `docs/spec/ui/ui.md`；合成文本含不允许的「乐币账户」负例 | linux（docs 静态断言） | §1.8 与 §2.14a 标题存在；四段式/乐币明细/现金明细/损坏赔偿/六色值/字段名（`points_account`/`cash_account`/`payable_account`/`net_cash_direction`/`payable_block.damage_fee.amount` 等）/状态与补缴/退款文案/渠道映射/只读与金额定稿/覆盖页面全部命中；禁词检查正常文档通过、合成负例被检出；`UI_CANONICAL_CONTRACT_OK=1` `UI_FOUR_SECTIONS_OK=1` `UI_FIELD_SOURCES_OK=1` `UI_COPY_COLOR_OK=1` `UI_STATUS_OPS_OK=1` `UI_CHANNEL_GROUPING_OK=1` `UI_READONLY_FINALITY_OK=1` `UI_PAGE_COVERAGE_OK=1` `UI_FORBIDDEN_TERMS_FOUND=0` `UI_NEG_FORBIDDEN_DETECTED=1` | `bash scripts/verify-3745.sh r1` → `docs/evidence/3745/R1-canonical-ui-contract.txt` |
| R2 `docs/spec/ui/ui.md` 六处章节同步（§2.11/§2.14/§2.18/§2.14b/§3.12/§3.33）+ 旧口径 superseded 标记 + 无关章节与文件范围守卫 + 负例 | `docs/spec/ui/ui.md`、`scripts/verify-3745.sh` | `bash scripts/verify-3745.sh r2`（逐节 grep + base 节对比 + `git diff --name-only` 范围检查 + 合成负例自检） | 文档同步后工作树；base = `git merge-base HEAD origin/develop`；合成未标注「退款合计」文本负例 | linux（docs 静态断言） | 六节全部含 §2.14a 引用与各自关键契约（MessageDetail `ref.damage`/`points_refund`；员工端待顾客补缴/顾客已补缴 ¥X/不禁用退款按钮；PC 渠道分组等）；旧词行都被 superseded/deprecated/禁止/不得等标注；未改章节与 base 逐字一致；diff 文件范围仅允许文档/script/evidence；合成负例被检出；`PAGE_ORDER_DETAIL_OK=1` `PAGE_PAYMENT_OK=1` `PAGE_RETURN_SETTLEMENT_OK=1` `PAGE_MESSAGE_DETAIL_OK=1` `PAGE_STAFF_ORDER_DETAIL_OK=1` `PAGE_PC_ORDER_DETAIL_OK=1` `LEGACY_UI_TERMS_MARKED=1` `UNRELATED_SECTIONS_UNCHANGED=1` `SCOPE_FILES_ONLY=1` `R2_NEG_LEGACY_DETECTED=1` | `bash scripts/verify-3745.sh r2` → `docs/evidence/3745/R2-page-sections-supersede.txt` |
| R3 cases 文档展示契约追加（§17 / §10.9）+ 旧展示词 superseded + 算法 fenced 代码块不变 + EN mirror 同步 + 负例 | `docs/cases/settlement-refund-spec-v2.md`、`docs/cases/settlement-accounting-rules.md`、`docs/en/ui.md`、`scripts/verify-3745.sh` | `bash scripts/verify-3745.sh r3`（章节/关键词 grep + fenced 块 base/current 比较 + EN 关键词 + 合成负例自检） | 文档同步后工作树；base = `git merge-base HEAD origin/develop`；临时副本篡改 fenced 块与合成未标注「退款合计」负例 | linux（docs 静态断言） | 两 cases 文档新增展示契约章节且声明不改算法；所有 fenced 代码块与 base 逐字一致、既有标题保留；旧「退款合计」行带 superseded/禁止/不得等标记；`docs/en/ui.md` 含英文展示契约小节与关键词；两类负例均被检测；`DISPLAY_REFUND_SPEC_OK=1` `DISPLAY_ACCOUNTING_RULES_OK=1` `ALGORITHM_FENCES_UNCHANGED=1` `EN_MIRROR_SYNCED=1` `LEGACY_CASES_TERMS_MARKED=1` `R3_NEG_ALGORITHM_MUTATION=1` `R3_NEG_LEGACY_CASES=1` | `bash scripts/verify-3745.sh r3` → `docs/evidence/3745/R3-cases-en-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 文档静态契约断言（§1.8 + §2.14a 关键词/字段/禁词 + 合成负例） |
| R2 | static | 文档静态契约断言（六节同步 + 旧词 superseded + 无关章节/文件范围守卫 + 合成负例） |
| R3 | static | 文档静态契约断言（cases 展示契约 + 算法 fenced 不变 + EN mirror + 合成负例） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `docs/spec/ui/ui.md` 同步后文本；合成负例文本：一行含 `乐币账户` 且无禁止语；期望出现的 §1.8/§2.14a 关键词清单 | `bash scripts/verify-3745.sh r1`（静态契约断言） | `docs/evidence/3745/R1-canonical-ui-contract.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI_CANONICAL_CONTRACT_OK=1` `UI_FOUR_SECTIONS_OK=1` `UI_FIELD_SOURCES_OK=1` `UI_COPY_COLOR_OK=1` `UI_STATUS_OPS_OK=1` `UI_CHANNEL_GROUPING_OK=1` `UI_READONLY_FINALITY_OK=1` `UI_PAGE_COVERAGE_OK=1` `UI_FORBIDDEN_TERMS_FOUND=0` `UI_NEG_FORBIDDEN_DETECTED=1`；四段标题顺序 `实付部分 → 实际应付部分 → 分账结算（乐币明细 → 现金明细） → 结算状态与操作` 文本顺序在 §2.14a 中成立；色值 `#000000/#71717a/#16a34a/#ef4444/#2563eb/#f59e0b` 齐全；状态/文案样例 `消耗 1 点（面值 ¥1.00）`、`退还乐币 9 点（面值 ¥9.00）`、`损坏赔偿`、`顾客已补缴 ¥X`、`结算处理中`、`退款处理中`、`退款失败`、`已完成`、`已退款`、`待补缴` 齐全 | 缺 §1.8 或 §2.14a 标题/任一小节；缺任一账户字段名或六色值；文案出现「乐币账户/现金账户」且无禁止语；缺「不要「仅」字」/渠道映射/只读声明；四段顺序错乱；合成负例未被检出（对应 token 反向）；出现未禁止的「乐币账户/现金账户」→ 对应 token 反向或 FAIL |
| R2 | `docs/spec/ui/ui.md` 同步后文本；base `origin/develop` 的 §1.5/§2.15/§3.1 抽取文本；`git diff --name-only` 结果；合成未标注旧词文本（含「退款合计」无 superseded） | `bash scripts/verify-3745.sh r2`（静态契约断言） | `docs/evidence/3745/R2-page-sections-supersede.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PAGE_ORDER_DETAIL_OK=1` `PAGE_PAYMENT_OK=1` `PAGE_RETURN_SETTLEMENT_OK=1` `PAGE_MESSAGE_DETAIL_OK=1` `PAGE_STAFF_ORDER_DETAIL_OK=1` `PAGE_PC_ORDER_DETAIL_OK=1` `LEGACY_UI_TERMS_MARKED=1` `UNRELATED_SECTIONS_UNCHANGED=1` `SCOPE_FILES_ONLY=1` `R2_NEG_LEGACY_DETECTED=1`；六节各含 `§2.14a` 引用与规定关键词；ui.md 每个旧词行的标记规则成立；§1.5/§2.15/§3.1 sha 与 base 一致；diff 无 `backend/`/`frontend-*`/`docs/spec/api/api.md` 等范围外路径 | 任一页面章节未同步或仍以旧 `net_block`/`退款合计` 为活跃口径；旧词行无 superseded/禁止/不得等标记；改写无关章节；diff 触碰代码或越界文档；合成负例未被检出（对应 token 反向）；任一 token 不符 → FAIL |
| R3 | 两 cases 文档同步后文本与 base 抽取 fenced 代码块/标题；`docs/en/ui.md` 同步后文本；临时篡改 fenced 块副本与合成未标注「退款合计」负例 | `bash scripts/verify-3745.sh r3`（静态契约断言） | `docs/evidence/3745/R3-cases-en-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DISPLAY_REFUND_SPEC_OK=1` `DISPLAY_ACCOUNTING_RULES_OK=1` `ALGORITHM_FENCES_UNCHANGED=1` `EN_MIRROR_SYNCED=1` `LEGACY_CASES_TERMS_MARKED=1` `R3_NEG_ALGORITHM_MUTATION=1` `R3_NEG_LEGACY_CASES=1`；两文档新增 §17/§10.9 并声明展示口径；fenced 代码块与 base 逐字一致；base 既有标题仍在；cases 含 `退款合计` 行均标记 superseded/禁止/不得等；EN mirror 含 `## Settlement display contract (#3711 / #3745)` 与关键英文/中文术语 | cases 文档算法 fenced 代码块或公式被改动；新增展示章节缺失或未声明不改算法；旧「退款合计」行未标记；`docs/en/ui.md` 未同步；篡改检测或旧词检测负例未检出（token=0）；任一 token 不符 → FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3745`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 10 tokens；R2 10 tokens；R3 7 tokens（与 Evidence Contract 逐字一致）。
- language：文档正文为中文（EN mirror 为英文摘要 + 保留中文 UI 文案原词）；用户面文案禁止「乐币账户」「现金账户」「退款合计」「净额」「应退款」「退款 · 微信」「押金退款中」「仅」等（在禁止/旧口径/supersede 语境之外不得出现）。
- title/section order：`docs/spec/ui/ui.md` §1.8 在 §1.7 与 `## 二、用户端` 之间；§2.14a → §2.14b → §2.15；四段顺序 `实付部分 → 实际应付部分 → 分账结算 → 结算状态与操作`；分账内 `乐币明细` 在 `现金明细` 之前；cases 新增节位于原最后一节之后、footer 之前。
- derived values：无金额计算（文档任务）；静态断言字段/文案/顺序/标记，算法公式零变更（fenced 块 sha 对比）。
- provenance：全部产物由 fix commit 之后干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3745` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `core-doc-check.md` / `core-update-audit.md`。
- negative：见各 G0 negative 列；任一反例未被检出即对应 token 非期望值并 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3745.sh r1` | `docs/evidence/3745/R1-canonical-ui-contract.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI_CANONICAL_CONTRACT_OK=1` `UI_FOUR_SECTIONS_OK=1` `UI_FIELD_SOURCES_OK=1` `UI_COPY_COLOR_OK=1` `UI_STATUS_OPS_OK=1` `UI_CHANNEL_GROUPING_OK=1` `UI_READONLY_FINALITY_OK=1` `UI_PAGE_COVERAGE_OK=1` `UI_FORBIDDEN_TERMS_FOUND=0` `UI_NEG_FORBIDDEN_DETECTED=1` | 同左 | 缺 §1.8/§2.14a 标题、四段/子标题顺序错、缺账户字段/六色/文案样例/状态补缴契约/渠道映射/只读定稿声明/页面清单；出现禁止语境的「乐币账户/现金账户」；合成负例未检出；任一 token 不符 | dev |
| R2 | `bash scripts/verify-3745.sh r2` | `docs/evidence/3745/R2-page-sections-supersede.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PAGE_ORDER_DETAIL_OK=1` `PAGE_PAYMENT_OK=1` `PAGE_RETURN_SETTLEMENT_OK=1` `PAGE_MESSAGE_DETAIL_OK=1` `PAGE_STAFF_ORDER_DETAIL_OK=1` `PAGE_PC_ORDER_DETAIL_OK=1` `LEGACY_UI_TERMS_MARKED=1` `UNRELATED_SECTIONS_UNCHANGED=1` `SCOPE_FILES_ONLY=1` `R2_NEG_LEGACY_DETECTED=1` | 同左 | 六节任一处缺 §2.14a 引用/关键契约；旧词行无 superseded/deprecated/禁止/不得标记；无关章节被改；diff 越界改动代码或其他文档；合成负例未检出；任一 token 不符 | dev |
| R3 | `bash scripts/verify-3745.sh r3` | `docs/evidence/3745/R3-cases-en-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DISPLAY_REFUND_SPEC_OK=1` `DISPLAY_ACCOUNTING_RULES_OK=1` `ALGORITHM_FENCES_UNCHANGED=1` `EN_MIRROR_SYNCED=1` `LEGACY_CASES_TERMS_MARKED=1` `R3_NEG_ALGORITHM_MUTATION=1` `R3_NEG_LEGACY_CASES=1` | 同左 | cases 缺 §17/§10.9 或未声明不改算法；fenced 算法块与 base 不一致；旧「退款合计」行无标记；`docs/en/ui.md` 未同步关键术语；篡改/旧词合成负例未检出；任一 token 不符 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3745/R1-canonical-ui-contract.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3745/R2-page-sections-supersede.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3745/R3-cases-en-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3745 正文（范围/文档内容要求 1–6/覆盖页面清单/验收要点）；② 父单 #3711 正文（四段式结构、文案颜色规范、状态与操作契约、覆盖页面与入口、数据口径、验收与回归）；③ 已合入的 #3709/#3710 后端字段与状态机：`backend/handlers/order.go:405-470,619-641`、`backend/handlers/user_settlement.go:1228-1262,1327-1500`、`docs/spec/api/api.md:3998-4075,4131,5847-5858,6592-6620,6965`、`docs/cases/settlement-refund-spec-v2.md:15-24`、`docs/cases/settlement-accounting-rules.md:110-209`；④ 当前文档基线：`docs/spec/ui/ui.md:8,1481-1624,1762-1782,3199-3256,4538-4590`、`docs/en/ui.md`、`docs/cases/settlement-refund-spec-v2.md`、`docs/cases/settlement-accounting-rules.md`；⑤ 兄弟实现计划作为契约对齐参考（只读，不改其文件）：`docs/evidence/3747/plan.md`（移动端展示单源/六状态/四段式）、`docs/evidence/3746/plan.md`（PC 四段式与渠道分列）。
- **差异核对（开工即做）**：`git fetch origin --prune`（若网络失败保留现有 base 并标明）；`git rev-parse --short origin/develop` 应为 `98aaa8a65` 或记录新的 base；`git log --oneline -5 origin/develop -- docs/spec/ui/ui.md docs/en/ui.md docs/cases/settlement-refund-spec-v2.md docs/cases/settlement-accounting-rules.md`；`git grep -n 'net_block\|退款合计\|total_refund\|待退租金\|押金退款中' origin/develop -- docs/spec/ui/ui.md docs/cases/settlement-refund-spec-v2.md docs/cases/settlement-accounting-rules.md`；若同区域已被他人改动或与基线不同 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **冲突处理**：`docs/cases/settlement-refund-spec-v2.md` / `docs/cases/settlement-accounting-rules.md` 中算法 fenced 块与 #3711 展示要求若出现字面冲突，保算法不变，只在展示章节声明 supersede；若发现必须改算法 → 回 Architect 拆出另一 Issue，不在本单改动。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，本单不改端点，仅文档引用）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go` 注册；`GetOrder`（`fee_detail`/`settlement`/`damage`/`payment_records`/`refund_records`） | 文档字段来源引用 |
| `GET /api/user/settlements/:id/calculate` | `backend/main.go` 注册；结算预览（`points_account`/`cash_account`/`payable_account`） | ReturnSettlement 预览页文档字段来源引用 |
| `GET /api/notifications/:id` | `backend/main.go` 注册；`GetNotificationDetail`（`ref.damage` 分账户字段） | MessageDetail 文档字段来源引用 |
| `POST /api/orders/:id/refund` | `backend/main.go` 注册；`StaffRefundOrder` | 员工退款按钮现状说明引用（本单不改代码） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3745/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`（baseline 预检通过：`OK=4 UNKNOWN=0 TOTAL=4`；落库后仍须通过）。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Node/npm/go/make/全量 pre-ready、未创建 worktree；工作树 base 段由 `git merge-base HEAD origin/develop` 解析（worktree 从 origin/develop 创建，base 为当前 develop 提交）；静态 runner 只在 worktree 由 `/work` 执行，若 `origin/develop` 不存在或无 merge-base 则 runner exit 2（基础设施错误，不判 PASS）。工具盲区：静态 grep/fenced 对比不验证真实页面渲染与像素颜色，页面实现与真实渲染由兄弟 #3746/#3747/#3748 的测试/构建证据承担；本单只验收文档契约。
- **数据初始化/执行顺序**：先更新 `docs/spec/ui/ui.md` §1.8/§2.14a/§2.14b/§2.11/§2.14/§2.18/§3.12/§3.33 → 同步 `docs/en/ui.md` → 追加 `docs/cases/settlement-refund-spec-v2.md` §17 与 `docs/cases/settlement-accounting-rules.md` §10.9（含旧展示词 supersede 标记）→ 新增 `scripts/verify-3745.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3745.sh all` 生成 R1–R3 → 生成 `docs/evidence/3745/plan.md`/`evidence.json`/`pre-ready-3745.json`（经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 契约字段以 #3709/#3710 真实 API 字段为准（`fee_detail.*`/`settlement.*`/`ref.damage`/payment details），文档只读这些字段，不新造字段；方向唯一 `net_cash_direction`；旧 `net_block`/`total_refund`/`fee_items`/`discounted_due` 仅 deprecated/superseded | Architect（依据 Issue #3711/#3745 与 API 文档） | 已锁定：R1 12 个关键词组与字段清单、R2/R3 检查；`docs/spec/api/api.md` 不改 | 若后端字段与文档不一致 → 回 Architect `plan_gap`，不得自造字段 |
| D2 范围仅文档 + 静态证据 runner：不改 `backend/**`、`frontend-mobile/**`、`frontend-pc/**`、`docs/spec/api/api.md`、`docs/spec/features.md`、`README.md`、`docs/spec/ui/ui.md` 无关章节；不执行页面实现 | Architect（依据 #3745 子任务分工） | 已锁定：R2 `SCOPE_FILES_ONLY=1` 与无关章节不变；Out of Scope 明列 | 若发现必须改代码/接口 → 另立或交兄弟单，不回本单扩张 |
| D3 旧展示口径 `退款合计`/`net_block`/`total_refund`/`待退租金`/`押金退款中`/`乐币账户`/`现金账户`/`应退款` 在文档中只能出现在禁止或 superseded/deprecated 语境；任何仍出现的行必须带标记 | Architect（依据 Issue 验收要点「旧契约已按新契约更新/标注 supersede」） | 已锁定：R2/R3 逐行标记检测 + 合成负例 | 若发现旧口径必须保留为活跃语义 → 回 Architect 裁定 |
| D4 后端算法规格不动：`docs/cases/settlement-refund-spec-v2.md` 与 `docs/cases/settlement-accounting-rules.md` 的所有 fenced 代码块/公式与既有标题保持逐字不变，只追加展示契约与显示措辞 supersede | Architect（依据 Issue「不得改动后端计算规则文档中已定稿的算法规格，只更新展示契约」） | 已锁定：R3 `ALGORITHM_FENCES_UNCHANGED=1` + 篡改负例 | 若需改算法 → 另立后端 Issue，本单不改 |
| D5 英文镜像：因 `docs/en/ui.md` 存在，按 #2334 先例文末追加英文展示契约摘要（不重写整篇旧镜像，不引入新的中文规范未覆盖内容） | Architect（依据 Issue「文档双语同步要求按项目约定检查」与仓库先例） | 已锁定：R3 `EN_MIRROR_SYNCED=1` | 若审计要求全文重译 → 记 Follow-up，不阻塞本单新增小节的镜像 |
| D6 检查模块与静态豁免：selector 选中 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`core-doc-check.md`/`core-update-audit.md`；`WARN:CHECK_UNKNOWN_TAG status:todo` 登记为流程标签；被 cap 丢弃模块未打开并记录 `SKIP:CHECK_NOT_SELECTED`；**UI static exemption（Owner 豁免：本单为纯文档任务，R1–R3 均为 `evidence_type: static` 静态断言，无前端页面改动/无渲染要求）** | Architect | 已锁定：Evidence Types 全 static；`checks_applied` 含上述 5 模块 | 无 |
| D7 证据 runner 约定：`scripts/verify-3745.sh` source `scripts/verify-lib.sh`，token 唯一源为本计划 Evidence Contract；`BASE_REF` 默认 `origin/develop`，`git merge-base` 失败 exit 2；所有产物持久化 `docs/evidence/3745/`，不写 `tmp/` | Architect（依据 #3046 与仓库 verify runner 约束） | 已锁定：R1–R3 合同行与 Artifact Provenance | 无 |
| D8 超纲/冲突判断：本单文档与 #3711 正文不一致时以 #3711 为准；与后端真实字段不一致时以 `docs/spec/api/api.md`（#3709/#3710 已更新）为准并回 Architect；本单无未决产品/运营项 | Architect | 已锁定；无未决项 | 出现冲突 → `plan_gap` / `needs-owner`，不静默扩张 |

## Out of Scope

- 不改任何后端代码、模型、迁移、接口响应、公式或计算规则（`backend/**` 与 `docs/spec/api/api.md` 均不改；`docs/cases/settlement-refund-spec-v2.md` / `docs/cases/settlement-accounting-rules.md` 的算法 fenced 块零改动）。
- 不改任何前端代码或页面实现（`frontend-mobile/**`、`frontend-pc/**` 不改；四段式页面实现由兄弟子任务 #3746/#3747/#3748 承担，本单仅同步规格文档作其验收依据）；不改 `docs/spec/features.md`、`README.md`、`docs/cases/h5-weapp-differences.md`、`docs/topics/iam/iam.md`（symlink）。
- 不运行 `go build/test`、`npm`/`vitest`/`eslint`/`make`/全量 pre-ready、不创建/操作浏览器或真机；不执行预生产部署/人工验收；不修改无关章节（§1.5/§2.15/§3.1 等由 R2 守卫保持不变）；不在本单修复旧文档中与本契约无关的历史漂移。
- 不新增/修改页面路由、API 端点、字段名或状态机；不把文档中的示例当作后端行为承诺；无需 testcase Issue。

### Workload

- Size: M
- Basis: 文档 4 文件（`docs/spec/ui/ui.md` 多节同步、`docs/en/ui.md` 英文镜像、`docs/cases/settlement-refund-spec-v2.md` 展示节、`docs/cases/settlement-accounting-rules.md` 展示节）+ 1 个静态证据 runner（3 行合同）+ 3 个证据产物 + plan/evidence/pre-ready；无代码、无迁移、无 API 变更、无外部依赖
- Confidence: high

### Files（变更文件清单）

文档与脚本：

- `docs/spec/ui/ui.md`
- `docs/en/ui.md`
- `docs/cases/settlement-refund-spec-v2.md`
- `docs/cases/settlement-accounting-rules.md`
- `scripts/verify-3745.sh`

证据与计划产物：

- `docs/evidence/3745/plan.md`
- `docs/evidence/3745/R1-canonical-ui-contract.txt`
- `docs/evidence/3745/R2-page-sections-supersede.txt`
- `docs/evidence/3745/R3-cases-en-sync.txt`
- `docs/evidence/3745/evidence.json`
- `docs/evidence/3745/pre-ready-3745.json`

*Model: deepseek-v4.1-flash*

