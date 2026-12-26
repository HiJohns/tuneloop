## Accepted Plan (Rev 1)

Issue: #3748 — [Sub-task of #3711] 移动端支付/归还结算/消息页分账展示改版
Checks-Index: v1
Tags: code:js, ui, scope:mobile

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:js,ui,scope:mobile" --files "frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,frontend-mobile/src/pages/ReturnSettlement.jsx,frontend-mobile/src/pages/MessageDetail.jsx,frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx,frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx,frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx,frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx,scripts/verify-3748.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG scope:mobile`（不在 checks index 的流程标签，登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`：未选中模块不打开，按内联最小步骤执行并登记 `SKIP:CHECK_NOT_SELECTED`（`frontend-ui-interaction-check` / `render-smoke-check`：R1–R5 以 vitest jsdom 真实 `render(` + `screen`/`fireEvent` 覆盖 H5/weapp 可点击控件与文案，R7 做 weapp 构建/原生 HTML 探针；`i18n-scan`：只改中文源串并复用既有 `t()` 入口，不新增 locale 分支；`presentation-contract`：共享展示契约由 #3747 的 `settlementPresentation.mjs` 单点拥有，下游消费不复制；`core-doc-check` / `contract-check` / `migration-audit` / `api-path-check`：无核心文档/后端契约/迁移/新增端点变更，只读核对见 Input Truth；`diag-feasibility`：无新增诊断日志；`fn-contract-check`：不改 async 函数返回类型/调用约定）。
> **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go build/test`、`npm build/test`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> **端点核对**：本单不新增/不修改 API 路由；涉及既有端点 `GET /api/user/settlements/:id/calculate`、`POST /api/pay/calculate`、`GET /api/orders/:id`、`GET /api/notifications/:id`、`POST /api/appeals/:id/agree` 均已由 `bash scripts/api-endpoint-check.sh --check` 与 `--extract` 确认为真实注册（UNKNOWN=0）。

## 现状核对（只读，baseline `origin/develop` @ `98aaa8a65`，行号开工后复核）

| # | 事实 | 位置（origin/develop，可复现） | 说明 |
|---|------|--------------------------------|------|
| F1 | #3709/#3710 已 `status:done` 并合入 develop，后端已输出统一分账字段与状态机 | `docs/spec/api/api.md:5853-5858,6617-6622,6965`；`backend/handlers/payment_calculate.go:336-365,493-529`；`backend/handlers/user_settlement.go:1200-1250,1360-1490`；`backend/handlers/settlement_lifecycle.go:123-135,181-220` | 本单只消费既有接口字段，不改后端计算规则/状态机 |
| F2 | 共享展示模块 `frontend-mobile/src/utils/settlementPresentation.mjs` 尚不存在（依赖 #3747 建立） | `test ! -e frontend-mobile/src/utils/settlementPresentation.mjs`；`rg -n "settlementPresentation" frontend-mobile/src` 为空 | 本单必须消费 #3747 的模块（标签/颜色语义/格式化单一 owner），禁止自写第二套映射；开工前置见 `## Dependencies` |
| F3 | Payment H5/weapp 当前对 damage/refund/cancel-refund/appeal 仍用旧混合展示：damage 显示「损失评估/押金抵扣/需补付」，cancel refund 读取 deprecated `total_paid`/`total_refund` 与原支付总额，appeal 只读 `cash_refundable` + 旧「损坏扣款/逾期费用/退款金额」；未按 `net_cash_direction` 互斥 | `frontend-mobile/src/pages/Payment.jsx:103-110,229-268,630-693,700-720`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:166-178,630-650,810-901`；`backend/handlers/payment_calculate.go:349-365,400-447,496-529` | 需改为分账户只读展示；`refund`/`deposit-refund`/取消退款不混加；现金退款/零方向不显示付款动作 |
| F4 | ReturnSettlement 当前用 `fee_items` 逐项方向并显示「待退租金」/「费用更新（预估）」，未展示 `points_account`/`cash_account`/`payable_account`、损坏赔偿行与唯一现金方向 | `frontend-mobile/src/pages/ReturnSettlement.jsx:58-77,102-146`；`backend/handlers/user_settlement.go:1460-1490`；`docs/spec/ui/ui.md:1620-1622,3228-3229` | 需用 calculate 响应的分账户字段展示实际应付合计/损坏赔偿/乐币消耗与退还（点+面值）/现金唯一方向；锁定预估/定稿阶段语义；保留既有缺参/失败终止态与返回导航 |
| F5 | MessageDetail 当前定损方向读 `damagePreview.shortfall`/`refund` 并直接用 `需补缴 ¥X`/`应退 ¥X`，确认框拼接旧混合文案；payment_shortfall 通知读取旧 `breakdown.rent/shipping_fee/...`；接受定损 deposit_refunding toast 用旧「3-5 个工作日原路退回」；`action_type=payment` 未按现金方向拦截 | `frontend-mobile/src/pages/MessageDetail.jsx:86-131,186-233,294-341,366-390,470-526` | 需按 `ref.damage`/`action_data` 分账户字段与 `net_cash_direction` 展示；确认框只列实际存在项；补缴通知只围绕补缴义务；现金退款/零方向不得引导付款；状态文案与 #3710 一致且不写「仅」字 |
| F6 | 既有 page-smoke 存在将被新语义翻转的断言/夹具：`damage-receipt-3602.test.jsx` 的旧 damage 小票行与 MessageDetail `需补缴 ¥110.00`；`payment-repair-success-3405.test.jsx` 对 damage 零方向仍要求「无需支付 ¥0」付款按钮；`shortfall-payment-param-3399.test.jsx` 的补缴通知使用旧 `breakdown.rent` | `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx:88-99,249-312,358-404`；`frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx:112-125`；`frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx:110-154` | 计划 §既有旧断言翻转清单逐条登记；`missing-param-terminal-3392` / `fetch-failure-terminal-3414` / `terminal-state-3514` 对 ReturnSettlement 的 `暂无差额`/`实际租期`/`¥300.00` 与终止态断言通过 legacy 无账户字段时的最小回退保持不翻转 |
| F7 | 既有 ReturnSettlement 终止态测试依赖旧文案为负例/正例，需保持行为不变 | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx:247-345`；`fetch-failure-terminal-3414.test.jsx:278-368`；`terminal-state-3514.test.jsx:176-185`；`h5-path-param-routes-3390.test.jsx:116-123` | R7 定向回归必须覆盖；不改缺参零请求、失败「订单不存在」、返回导航 |
| F8 | 现有测试工具链与夹具：vitest jsdom + `@testing-library/react` 真实 render；weapp 独立支付页用 `@tarojs/components` shim，weapp 平台 mock 已有先例；`mock-platform.js` 的 settlement stub 仅含 `actual_rent_days/actual_rent_amount/fee_items:[]` | `frontend-mobile/vitest.config.js:1-22`；`frontend-mobile/scripts/page-smoke/mock-platform.js:35-45`；`frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx:1-14`；`frontend-mobile/scripts/page-smoke/back-nav-2434.test.jsx:10-13` | 新测试独立 stub 覆盖分账户夹具；R7 不跑全量 `npm run smoke` |
| F9 | 当前 docs/spec/ui/ui.md §2.14a 已锁定 #3709/#3710 的分账户展示口径，和本单目标一致；文档同步归父单文档子任务，本单不改核心文档 | `docs/spec/ui/ui.md:1609-1623`；父单 #3711 子任务表（#3745 文档） | 本单无 `## Core Update`；Out of Scope 明确不改 `docs/spec/ui/ui.md` |

## Dependencies

- #3747

### Notes

> 前置子任务 #3747（移动端共享展示模块 `frontend-mobile/src/utils/settlementPresentation.mjs`）未 `status:done` 前 `/work` 必须经 `work_deps.sh` HOLD，不得以局部复制标签/颜色/格式化契约开工。若 #3747 已合入的模块导出缺少本单所需格式化/标签能力，Developer 按 `root_cause: plan_gap` 走 `scripts/escalation_router.sh` 回 Architect（不在本单自建第二份模块、不改 #3747 范围）。

## 变更设计（实现前锁定）

### D1 支付页（H5 + weapp）：按分账户字段展示，现金方向唯一

文件：`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`（两端逐字同语义；均从 `../utils/settlementPresentation.mjs` / `../../utils/settlementPresentation.mjs` 消费标签/颜色/格式化）。

1. **damage**（`POST /api/pay/calculate` → `details` 扁平分字段）：展示实际租金（`rent_subtotal`）、物流费（`shipping_fee`）、损坏赔偿（`damage_amount`，文案统一「损坏赔偿」）、乐币明细（`points_used` / `points_consumed` / `points_refund` / `points_refund_cents`）与现金明细（`cash_paid_collected` 对应 `paid_total` 显示「已收现金 ¥X」；方向唯一取 `net_cash_direction`：`shortfall` → `应补缴现金 ¥pay_amount`，`refund` → `应退现金 ¥refund_amount`，`none`/缺省 → `无需现金退补`）。不显示旧行「损失评估/押金抵扣/需补付/已付合计」；不把乐币面值与现金相加；`net_cash_direction` 为 `refund` 或 `none` 时底部**不显示付款动作**（不渲染「微信支付/确认支付/无需支付 ¥0」类支付按钮），`shortfall` 且 `pay_amount > 0` 时才显示支付按钮。
2. **appeal**：从 `GET /api/user/settlements/:id/calculate` 返回的分账户对象展示（`payable_account` 实际租金/逾期费/物流费/损坏赔偿/实际应付合计，`points_account` 使用/本单消耗/退还乐币（点+面值），`cash_account` 已收现金与 `net_cash_direction` 唯一现金方向）；不再读取/展示旧 `cash_refundable` 汇总行或「损坏扣款/逾期费用/退款金额」旧文案；保留「确认，查看订单详情」导航。
3. **payment_shortfall**（`details`）：展示实际应付构成：`rent`（券后租金）、`overdue_fee`（逾期费，>0 显示）、`shipping_fee`（物流费，>0 显示）、`damage_amount`（损坏赔偿，>0 显示）、`payable_total`（应付合计，直接读，不前端求和）、`cash_paid_collected`/`paid_total`（已收现金，不显示旧「已付总额」）、`points_consumed`（乐币消耗）与 `points_refund`（乐币退还）分列；补缴金额只显示服务端 `shortfall_amount`（缺省回退 `data.amount`），支付按钮/金额同源；不引用退款进度/退款状态（不出现「退款处理中/应退现金/退款金额」）。
4. **refund / deposit-refund / 取消退款**（`details`）：现金退款 `cash_refundable` 与乐币退还 `points_refunded`/`points_refunded_cents`（`退还乐币 X 点（面值 ¥Y）`）分列，只在对应金额 >0 时展示各自行；不把两者相加，不展示混合「退款金额/退款合计」；不读取或展示 deprecated `total_paid` / `total_refund`（取消退款 `cancel_refund` 的原支付明细改读 `cash_paid`/`prepaid_used`/`gift_used` 等分账户/分渠道字段）；`deposit-refund` 用 `deposit`/`refunded` 仅展示现金押金退款；现金退款为 0（仅退乐币/零）时不显示「确认退款 ¥0.00」类动作（保留页面信息与返回导航）。
5. 文案/颜色：`乐币明细`、`现金明细`、`实际应付合计`、`损坏赔偿`、`本单消耗 X 点（面值 ¥Y）`、`退还乐币 X 点（面值 ¥Y）`、`已收现金 ¥X`、`应退现金 ¥X`、`应补缴现金 ¥X`、`无需现金退补`；乐币点数不带负号；不写「仅」；不使用「乐币账户/现金账户」；颜色语义由共享模块导出（黑=中性事实与总额、灰=明细/面值/零值、绿=优惠/退还、红=收费/需补缴、蓝=仅链接、橙=状态），页面不自行定义色表。

### D2 ReturnSettlement（H5/weapp 共用 .jsx）：分账展示 + 预估/定稿阶段语义

文件：`frontend-mobile/src/pages/ReturnSettlement.jsx`（薄壳共用，不新增页面）。

1. 使用 `GET /api/user/settlements/:id/calculate` 响应中的 `payable_account` / `points_account` / `cash_account` / `payable_block` / `net_cash_direction`；实际应付合计取后端 `payable_account.payable_total_cents`（缺省 `payable_block.subtotal`），**不前端求和**；展示券后租金、优惠券抵扣（>0 绿色）、逾期费（>0）、物流费（>0）、损坏赔偿行（`payable_account.damage_fee_cents` / `payable_block.damage_fee.amount`）、实际应付合计。
2. 分账区：标题 `乐币明细` / `现金明细`；乐币行读 `points_account`（`used_points` → `使用 X 点`，`consumed_points`/`consumed_cents` → `本单消耗 X 点（面值 ¥Y）`，`refund_points`/`refund_cents` → `退还乐币 X 点（面值 ¥Y）`）；现金行读 `cash_account.cash_paid_collected_cents` → `已收现金 ¥X`，方向唯一由 `net_cash_direction` 决定（`refund` → `应退现金 ¥cash_refundable_cents` 绿；`shortfall` → `应补缴现金 ¥cash_shortfall_cents` 红；`none` → `无需现金退补` 灰）；不出现「应退现金」与「应补缴现金」并存；不使用 `fee_items` 方向、不把乐币显示为「待退租金」/「待补缴租金」；不出现「乐币账户/现金账户/仅」。
3. **预估/定稿语义锁定**（Decision Lock D2）：当 `order.status === 'returning'`（验收前）卡片标题为 `费用更新（预估）`，提示「乐器尚未完成验收定损，最终结算以验收结果为准」；当订单处于验收/定损/结算/完成阶段（`pending_damage_response` / `damage_appealing` / `deposit_refunding` / `completed` 等其他非 `returning` 状态，或订单状态缺失但 `breakdown.settled === true`）卡片标题为 `费用更新`，**不出现「预估」**；金额在该阶段即为最终值。
4. 保留既有无参数/失败终止态（`TerminalState`「订单不存在」、零请求语义）与返回导航（H5/weapp 分支原样保留）。兼容旧测试无分账户夹具（无 accounts 字段且 `fee_items: []` 时保留 `暂无差额`/`实际租期`/`实际租金 ¥300.00` 最小回退展示，不新增方向推算）。
5. 不修改 `frontend-mobile/scripts/page-smoke/mock-platform.js` 的共享 settlement stub 形态；新分账户布局由本单新测试独立 stub 覆盖。

### D3 MessageDetail（H5/weapp 共用 .jsx）：定损方向/确认框/状态与补缴义务

文件：`frontend-mobile/src/pages/MessageDetail.jsx`。

1. **定损通知方向**：只读 `ref.damage`（`damage_amount` / `actual_rent_amount` / `shipping_fee` / `paid_total` / `payable_total` / `points_used` / `points_consumed` / `points_refund` / `points_refund_cents` / `net_cash_direction`）。展示损坏赔偿、实际租金（>0 或字段存在）、乐币明细（消耗/退还点+面值）、现金明细：方向唯一由 `net_cash_direction` 判 `shortfall` → `应补缴现金 ¥shortfall`、`refund` → `应退现金 ¥refund`、`none` → `无需现金退补`；不再用旧混合「应退 ¥7/应退款 ¥9」或「需补缴 ¥X」旧文案；乐币退还单独列示不混加。
2. **接受定损确认框**：按实际存在项拼接：损坏赔偿（`damage_amount`）必有；`actual_rent_amount > 0` 附实际租金；`points_refund > 0` 附 `退还乐币 X 点（面值 ¥Y）`；按方向附 `应补缴现金 ¥X` / `应退现金 ¥X` / `无需现金退补`；不出现旧混合文案/负数点数/「仅」。
3. **付款引导保护**：`action_type === 'payment'` 的付款按钮只在现金方向为 `shortfall` 且 `payAmount > 0` 时渲染；`damage` 通知若方向为 `refund`/`none` 或 `pay_amount <= 0` 不渲染付款按钮、不引导付款；接受定损响应沿用 `payment_required === true` 才跳支付、`payment_type === 'payment_shortfall' ? 'payment_shortfall' : 'damage'` 语义（H5 `/payment?type=...&id=`，weapp `/pages-weapp/payment/index?type=...&id=`）；`deposit_refunding` 等状态文案按 #3710 映射为「结算处理中」「退款处理中」「退款失败」「已完成/已退款」等，不写「仅」；不再用旧「3-5 个工作日原路退回」替代状态。
4. **补缴通知**（`action_type === 'payment_shortfall'`）：按 #3710 真实 `action_data` 形态读取 `shortfall_amount` 与 `breakdown.rent_after_coupon_cents` / `overdue_fee_cents` / `shipping_fee_cents` / `damage_amount_cents` / `payable_total_cents` / `cash_paid_cents` / `points_used` / `points_consumed` / `points_refund` / `cash_shortfall_cents` / `net_cash_cents`；展示实际应付构成与乐币消耗/退还分列，只围绕补缴义务，不引用退款进度/退款金额；`去补缴` 跳转保持 `repair_service` / `payment_shortfall` + `id` 语义（H5/weapp）。
5. 状态文案与展示标签/颜色统一从共享模块消费；通知内容区不写「仅」；不新增原生 HTML 交互/媒体标签（本页已有 Taro 组件结构保持）。

### D4 共享展示契约消费（#3747 单一 owner）

- 四个页面文件只从 #3747 建立的 `frontend-mobile/src/utils/settlementPresentation.mjs` 导入标签/颜色语义/格式化函数；页面内不得再定义第二套 `乐币明细/现金明细/损坏赔偿/应退现金/应补缴现金/无需现金退补` 文案映射或金额颜色常量表；也不新增与共享模块重复的格式化 helper。
- 面值格式化：接口提供 `*_cents` 时读取后端面值字段（`points_account.consumed_cents/refund_cents`、`points_refund_cents`、`points_refunded_cents`）；缺面值字段的旧详情（damage/payment_shortfall 的 points 点数字段）由共享模块按固定面值 `1 点 = ¥1.00` 格式化括号面值（纯格式化，不作为金额汇总/差额/退款方向推算依据；方向唯一读 `net_cash_direction`）。
- 金额合计/应付合计/补缴金额/现金方向一律读后端字段（`payable_total_cents`/`payable_total`/`subtotal`/`shortfall_amount`/`net_cash_direction` 等），禁止前端求和或推算；乐币面值与现金不混加。

### D5 证据与测试策略

- 新增 `frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx`（vitest jsdom；H5 与 weapp 平台形态均真实 `render(` + `screen`/`queryByText`/`fireEvent`；按 `^R1 ` … `^R5 ` 命名测试，输出 Evidence Contract token）覆盖：
  - R1：Payment damage 截图订单形状（实际租金 ¥1.00 + 物流费 ¥1.00 + 损坏赔偿 ¥1.00；乐币消耗 1 点（面值 ¥1.00）/ 退还乐币 9 点（面值 ¥9.00）；已收现金 ¥0.00 / 应补缴现金 ¥2.00）、方向互斥（refund/none 隐藏付款动作）、appeal 分账户；H5/weapp；负例旧标签与混合文案不出现。
  - R2：Payment payment_shortfall 行（券后租金/逾期费/物流费/损坏赔偿/应付合计/已收现金/乐币消耗/乐币退还）、服务端 `shortfall_amount` 与 `amount` 原样显示（fixture 使自算值 ≠ 服务端值，证明只读）、无退款进度文案；H5/weapp。
  - R3：Payment refund/deposit-refund/取消退款分列现金与乐币；纯现金、纯乐币、退乐币+退现金、取消退款 deprecated sentinel 不被显示、无零现金与补缴并存；H5/weapp。
  - R4：ReturnSettlement H5/weapp 分账布局、实际应付合计后端字段、损坏赔偿行、乐币消耗/退还（点+面值）、现金唯一方向；`returning` = 预估 vs 非 returning = 定稿无「预估」；负例无「待退租金/乐币账户/现金账户/仅」与 fee_items 方向数字；保留 legacy fallback。
  - R5：MessageDetail H5/weapp 定损方向分列（refund/shortfall/none + 乐币退还）、确认框只列存在项、refund/none 不引导付款、`deposit_refunding`/refunding/failed 状态文案、补缴通知仅补缴义务与新 breakdown 字段、无「仅」。
- 更新既有 page-smoke 用例（翻转清单见下节）：`damage-receipt-3602.test.jsx`、`shortfall-payment-param-3399.test.jsx`、`payment-repair-success-3405.test.jsx`。
- 新增 `scripts/verify-3748.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3748`，末行 `verify_lib_finish 3748`；支持 r1–r7；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3748/R*.txt`）：r1–r5 用 Node 22 `vitest run --config vitest.config.js scripts/page-smoke/settlement-pages-3748.test.jsx -t '^R<N> '` 并提取 token；r6 为四文件静态断言（共享模块 import、无本地标签映射、无 deprecated 显示字段、weapp 支付页无原生 HTML 标签）；r7 为 ESLint + weapp 构建/wxml 探针 + 定向既有测试回归。

### 既有旧断言翻转清单（强制）

| 文件:行 | 旧断言/夹具 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx:88-99,249-312` | damage Payment 断言旧行「租金小计/押金/物流费/已付合计/损失评估/押金抵扣/需补付」 | 改为分账户行「实际租金/物流费/损坏赔偿/乐币明细（本单消耗/退还乐币）/现金明细（已收现金/应补缴现金）」，并断言旧行与「应退款 ¥9.00」不出现；H5/weapp 同步 | #3711/#3748 分账户改版（D1） |
| `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx:358-404` | MessageDetail 方向/确认框断言旧 `需补缴 ¥110.00`；`/payment` 支付跳转夹具 | 方向/确认框改断言 `应补缴现金 ¥110.00` + `损坏赔偿 ¥100.00`，不出现旧混合 `应退 ¥7`/`应退款 ¥9`；保留 payment_required/payment_type 跳转语义 | #3711/#3748 定损方向口径（D3） |
| `frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx:112-125` | damage `details:{}` / `amount:0` 仍断言付款按钮 `无需支付 ¥0` 并点击落 `/success` | 改夹具为 `damage` 现金补缴形状（`net_cash_direction: 'shortfall'`, `pay_amount>0`）以保留 `/success` 落点回归；另断言 `refund`/`none` 方向无付款按钮 | #3748 D1「现金方向为退款/零时不显示付款动作」 |
| `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx:110-154` | 补缴通知夹具 `breakdown:{rent:8800}` 旧键 | 改为 #3710 真实键（`rent_after_coupon_cents`/`overdue_fee_cents`/`shipping_fee_cents`/`damage_amount_cents`/`payable_total_cents`/`cash_paid_cents`/`points_consumed`/`points_refund`/`cash_shortfall_cents`/`net_cash_cents`），保留 repair_service/payment_shortfall 跳转 `id` 断言，新增无退款进度断言 | #3710 真实接口字段（D3） |
| `frontend-mobile/scripts/page-smoke/missing-param-terminal-3392.test.jsx:247-345`、`fetch-failure-terminal-3414.test.jsx:278-368`、`terminal-state-3514.test.jsx:176-185` | ReturnSettlement 带参渲染依赖 `暂无差额`/`实际租期`/`实际租金 ¥300.00` 与缺参/失败终止态 | **不翻转**：保留旧无账户夹具最小回退与终止态零请求语义，R7 定向回归守护 | F7 兼容性要求（D2.4） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 Payment damage/appeal 分账户展示与现金唯一方向 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx` | `bash scripts/verify-3748.sh r1`（vitest jsdom 真实 `render(` + `screen`/`fireEvent`） | damage 截图订单形状/退款/零方向；appeal calculate 分账户夹具 | 移动端 H5 + weapp | 显示实际租金/物流费/损坏赔偿/乐币明细（点+面值）/现金明细唯一方向（应补缴现金 ¥2.00 或应退现金/无需现金退补）；退款/零方向无付款按钮；无旧行与混合「应退款 ¥9.00」 | `bash scripts/verify-3748.sh r1` → `docs/evidence/3748/R1-payment-damage-appeal.txt` |
| R2 Payment payment_shortfall 应付构成与只读服务端补缴额 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx` | `bash scripts/verify-3748.sh r2`（vitest jsdom 真实 `render(` + `screen`/`fireEvent`） | payment_shortfall details（券后租金/逾期/物流/损坏/应付合计/已收现金/乐币消耗/乐币退还；shortfall_amount ≠ 应付款合计） | 移动端 H5 + weapp | 行齐全且 `payable_total` 直读；补缴金额/按钮金额 = 服务端 `shortfall_amount`/`amount`；无「已付总额」与退款进度/退款金额文案 | `bash scripts/verify-3748.sh r2` → `docs/evidence/3748/R2-payment-shortfall.txt` |
| R3 Payment refund/deposit-refund/取消退款分列现金与乐币 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx` | `bash scripts/verify-3748.sh r3`（vitest jsdom 真实 `render(` + `screen`/`fireEvent`） | refund/deposit-refund/cancel_refund；纯现金、纯乐币、退乐币+退现金；deprecated total_paid/total_refund sentinel | 移动端 H5 + weapp | 现金退款 `cash_refundable` 与乐币退还 `points_refunded/points_refunded_cents`（点+面值）分列，只在 >0 时显示；不混加、不读 total_paid/total_refund、不出现零现金与补缴并存/确认退款 ¥0.00 | `bash scripts/verify-3748.sh r3` → `docs/evidence/3748/R3-payment-refund.txt` |
| R4 ReturnSettlement 分账布局与预估/定稿语义 | `frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx` | `bash scripts/verify-3748.sh r4`（vitest jsdom 真实 `render(` + `screen`/`fireEvent`） | calculate 分账户响应（`returning` 预估 vs 非 returning 定稿；refund/shortfall/none；含误导 `fee_items`） | 移动端 H5 + weapp（共用 .jsx） | 实际应付合计取后端字段、损坏赔偿行、乐币消耗/退还（点+面值）、现金唯一方向（应退现金/应补缴现金/无需现金退补）；`returning`=费用更新（预估）、非 returning=费用更新且无「预估」；无「待退租金/乐币账户/现金账户/仅」；legacy 无账户夹具保留 `暂无差额`/`实际租期`/`¥300.00` | `bash scripts/verify-3748.sh r4` → `docs/evidence/3748/R4-return-settlement.txt` |
| R5 MessageDetail 定损方向/确认框/状态与补缴义务 | `frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx` | `bash scripts/verify-3748.sh r5`（vitest jsdom 真实 `render(` + `screen`/`fireEvent`） | damage refund/shortfall/none + points_refund；确认框；同意响应 payment_required/payment_type；payment_shortfall 新 breakdown；deposit_refunding/refunding/failed | 移动端 H5 + weapp（共用 .jsx） | 定损方向唯一（应退现金/应补缴现金/无需现金退补）与乐币退还单列；确认框只列存在项、无旧混合「应退 ¥7/¥9」；refund/zero 无付款按钮；状态文案结算处理中/退款处理中/退款失败；补缴通知只列补缴义务且跳转 type/id 语义保持；全文无「仅」 | `bash scripts/verify-3748.sh r5` → `docs/evidence/3748/R5-message-detail.txt` |
| R6 共享展示契约与旧字段静态守卫（`evidence_type: static`，Owner 豁免见 D6） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/src/pages/MessageDetail.jsx` | `bash scripts/verify-3748.sh r6`（grep 静态结构断言，无 UI 行为声称） | fix commit 后干净工作树；#3747 模块已存在 | 移动端四源文件（静态） | 四文件均 import `settlementPresentation.mjs`；无本地重复标签/色表；无 `total_paid`/`total_refund`/`net_block` 显示读取；weapp 支付页源码无非注释原生 HTML 交互/媒体标签 | `bash scripts/verify-3748.sh r6` → `docs/evidence/3748/R6-shared-contract-static.txt` |
| R7 ESLint + weapp 构建/原生 HTML 探针 + 定向回归 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/ReturnSettlement.jsx`、`frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`、`frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx`、`frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx`、`frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx`、`scripts/verify-3748.sh` | `bash scripts/verify-3748.sh r7`（Node 22 ESLint + `npm run build:weapp` + wxml 探针 + 定向 vitest 回归） | fix commit 后干净工作树；Node 22；移动依赖可用 | 移动端 H5/weapp 构建与定向回归 | ESLint exit 0 且 `no-undef=0`；weapp 构建 exit 0；wxml 原生 HTML 交互/媒体标签计数 0；定向既有测试回归 exit 0（含翻转后 damage-receipt-3602、shortfall-payment-param-3399、payment-repair-success-3405 与 ReturnSettlement 终止态套件） | `bash scripts/verify-3748.sh r7` → `docs/evidence/3748/R7-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 render + screen/fireEvent（H5 + weapp 支付页） |
| R2 | render | vitest jsdom 真实 render + screen/fireEvent（H5 + weapp 支付页） |
| R3 | render | vitest jsdom 真实 render + screen/fireEvent（H5 + weapp 支付页） |
| R4 | render | vitest jsdom 真实 render + screen/fireEvent（H5 + weapp 共用结算页） |
| R5 | render | vitest jsdom 真实 render + screen/fireEvent（H5 + weapp 共用消息详情） |
| R6 | static | 源码静态结构断言（无 UI 行为声称，Owner 豁免 / UI static exemption 见 D6） |
| R7 | command | Node 22 ESLint + weapp 构建/wxml 探针 + 定向 vitest 回归 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | damage：`rent_subtotal=100,shipping_fee=100,damage_amount=100,deposit=0,deposit_deduction=0,paid_total=0,pay_amount=200,refund_amount=0,points_used=10,points_consumed=1,points_refund=9,points_refund_cents=900,net_cash=-200,net_cash_direction='shortfall'`；refund/none 方向子夹具；appeal：`payable_account={rent_after_coupon_cents:100,shipping_fee_cents:100,damage_fee_cents:100,payable_total_cents:300}` + `points_account={used_points:10,consumed_points:1,consumed_cents:100,refund_points:9,refund_cents:900}` + `cash_account={cash_paid_collected_cents:0,net_cash_cents:-200,net_cash_direction:'shortfall'}` | H5 `/payment?type=damage|appeal&id=...` 与 weapp `/weapp-payment?type=damage|appeal&id=...` 真实 `render(`（runner `bash scripts/verify-3748.sh r1`） | `docs/evidence/3748/R1-payment-damage-appeal.txt` | `R1_H5_DAMAGE_SPLIT=1` `R1_WEAPP_DAMAGE_SPLIT=1` `R1_H5_DIRECTION_MUTEX=1` `R1_WEAPP_DIRECTION_MUTEX=1` `R1_H5_APPEAL_SPLIT=1` `R1_WEAPP_APPEAL_SPLIT=1` `R1_NEGATIVE_COPY=1` `R1_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 仍出现「损失评估/押金抵扣/需补付/应退款 ¥9.00/乐币账户/现金账户/-1 点」；应退与应补缴并存；refund/none 仍显示付款按钮；appeal 仍显示旧「退款金额」混合行 |
| R2 | payment_shortfall：`shortfall_amount=200,amount=200,rent=100,shipping_fee=100,overdue_fee=0,damage_amount=100,payable_total=300,cash_paid_collected=0,paid_total=0,points_consumed=1,points_refund=9,net_cash=-200`（自算 300 ≠ 服务端 200） | H5 `/payment?type=payment_shortfall&id=...` 与 weapp 同型真实 `render(`（runner `bash scripts/verify-3748.sh r2`） | `docs/evidence/3748/R2-payment-shortfall.txt` | `R2_H5_SHORTFALL_ROWS=1` `R2_WEAPP_SHORTFALL_ROWS=1` `R2_SERVER_AMOUNT_ONLY=1` `R2_NO_REFUND_PROGRESS=1` `R2_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 页面/按钮显示前端自算「¥3.00」而非服务端「¥2.00」；出现旧「已付总额」或退款进度/退款金额文案；缺任何构成行 |
| R3 | 取消退款：`cancel_refund=true,cash_refundable=500,points_refunded=9,points_refunded_cents=900,total_paid=9999,total_refund=9999,cash_paid=500,points_used=9`；refund：纯现金/纯乐币/退乐币+退现金；deposit-refund：`deposit=500,refunded=true` | H5 `/payment?type=refund|deposit-refund|refund&id=...`（cancel_refund=true 与普通 settlement）及 weapp 同型真实 `render(`（runner `bash scripts/verify-3748.sh r3`） | `docs/evidence/3748/R3-payment-refund.txt` | `R3_H5_CANCEL_SPLIT=1` `R3_WEAPP_CANCEL_SPLIT=1` `R3_H5_COMBOS=1` `R3_WEAPP_COMBOS=1` `R3_NO_DEPRECATED_MIX=1` `R3_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 显示 deprecated sentinel ¥99.99 / `原支付总额` / 混合 `退款金额`；乐币与现金相加为单一合计；纯乐币仍出现「现金退款 ¥0.00」或「确认退款 ¥0.00」；纯现金仍出现「退还乐币 0 点」/负号点数 |
| R4 | calculate 响应：`payable_account={rent_after_coupon_cents:100,coupon_discount_cents:0,overdue_fee_cents:0,shipping_fee_cents:100,damage_fee_cents:100,payable_total_cents:300}`、`points_account={used_points:10,consumed_points:1,consumed_cents:100,refund_points:9,refund_cents:900}`、`cash_account={cash_paid_collected_cents:0,cash_refundable_cents:0,cash_shortfall_cents:200,net_cash_cents:-200,net_cash_direction:'shortfall'}`、误导 `fee_items=[{item:'rent',direction:'refund',amount:99900}]`、`actual_rent_days=1`；refund/none 子夹具；`returning` 与 `completed` 订单状态；legacy 无账户夹具 `{actual_rent_days:3,actual_rent_amount:30000,fee_items:[]}` | H5 `/return-settlement?order_id=...` 与 weapp 平台形态真实 `render(`（runner `bash scripts/verify-3748.sh r4`） | `docs/evidence/3748/R4-return-settlement.txt` | `R4_H5_LAYOUT=1` `R4_WEAPP_LAYOUT=1` `R4_ESTIMATE_FINAL=1` `R4_DIRECTION_MUTEX=1` `R4_NO_LEGACY_POINTS_LABEL=1` `R4_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 出现「待退租金/待补缴租金」或以 `fee_items` 数字替代分账户字段；乐币显示为待退租金；应退与应补缴并存；非 returning 仍出现「预估」；legacy 夹具丢失 `暂无差额`/`实际租期`/`¥300.00` |
| R5 | damage：`ref.damage={damage_amount:100,actual_rent_amount:100,shipping_fee:100,paid_total:0,payable_total:300,points_consumed:1,points_refund:9,points_refund_cents:900,refund:0,shortfall:200,net_cash:-200,net_cash_direction:'shortfall'}`；refund/none 子夹具；同意响应 `payment_required=false,order_status='deposit_refunding'` 与 `payment_required=true,payment_type='payment_shortfall'`；payment_shortfall 通知 `action_data={shortfall_amount:200,breakdown:{rent_after_coupon_cents:100,overdue_fee_cents:0,shipping_fee_cents:100,damage_amount_cents:100,payable_total_cents:300,cash_paid_cents:0,points_used:10,points_consumed:1,points_refund:9,cash_shortfall_cents:200,net_cash_cents:-200}}`；补缴/退款状态夹具 `status='refunding'|'failed'` | H5 `/message-detail?id=...` 与 weapp 平台形态真实 `render(` + `fireEvent` 确认/跳转（runner `bash scripts/verify-3748.sh r5`） | `docs/evidence/3748/R5-message-detail.txt` | `R5_H5_DAMAGE_SPLIT=1` `R5_WEAPP_DAMAGE_SPLIT=1` `R5_CONFIRM_ITEMS_ONLY=1` `R5_NO_PAY_ON_REFUND=1` `R5_STATUS_COPY=1` `R5_SHORTFALL_OBLIGATION_ONLY=1` `R5_NO_JIN_TEXT=1` `R5_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 出现旧混合「应退 ¥7」「应退款 ¥9」或乐币并入现金；refund/none 方向仍渲染付款按钮/跳支付；确认框列不存在项；补缴通知出现退款进度/退款金额；出现「仅」字；跳转丢 `payment_type`/`id` |
| R6 | 改后四源文件；#3747 `settlementPresentation.mjs` 已合入；无旧显示字段 | `bash scripts/verify-3748.sh r6`（grep 静态检查；Owner 豁免见 D6） | `docs/evidence/3748/R6-shared-contract-static.txt` | `R6_SHARED_MODULE_CONSUMED=1` `R6_NO_LOCAL_MAP=1` `R6_NO_DEPRECATED_FIELDS=1` `R6_NO_WEAPP_RAW_HTML_SRC=1` `R6_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 任一页面未 import 共享模块或仍有本地标签/颜色映射；四源文件仍读 `total_paid`/`total_refund`/`net_block` 展示；weapp 支付页源码新增非注释原生 HTML 交互/媒体标签 |
| R7 | fix commit 后干净工作树、Node 22、`frontend-mobile/node_modules`；变更源文件与新增/更新测试；fresh weapp 构建产物 | `bash scripts/verify-3748.sh r7`（`npx eslint` 变更文件；`npm run build:weapp` + wxml 探针；定向 vitest 回归；均经 heavy-run host 锁） | `docs/evidence/3748/R7-build-regression.txt` | `R7_ESLINT_EXIT=0` `R7_ESLINT_UNDEF=0` `R7_WEAPP_BUILD_EXIT=0` `R7_WEAPP_RAW_HTML=0` `R7_REGRESSION_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | 任一 ESLint/build/回归非 0；`no-undef>0`；wxml 探针命中交互/媒体标签；回归运行全量 `npm run smoke`（由父/批次 gate 承担） |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3748.sh r1` | `docs/evidence/3748/R1-payment-damage-appeal.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_DAMAGE_SPLIT=1` `R1_WEAPP_DAMAGE_SPLIT=1` `R1_H5_DIRECTION_MUTEX=1` `R1_WEAPP_DIRECTION_MUTEX=1` `R1_H5_APPEAL_SPLIT=1` `R1_WEAPP_APPEAL_SPLIT=1` `R1_NEGATIVE_COPY=1` `R1_TEST_EXIT=0` | 8 个 token 取断言列值 | 渲染仍含旧「损失评估/押金抵扣/需补付/应退款 ¥9.00/乐币账户/现金账户/-1 点」或方向并存或 refund/none 有付款按钮 → 对应 token 归零；vitest 失败 → `R1_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3748.sh r2` | `docs/evidence/3748/R2-payment-shortfall.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_H5_SHORTFALL_ROWS=1` `R2_WEAPP_SHORTFALL_ROWS=1` `R2_SERVER_AMOUNT_ONLY=1` `R2_NO_REFUND_PROGRESS=1` `R2_TEST_EXIT=0` | 5 个 token 取断言列值 | 显示自算金额而非服务端 shortfall；出现旧「已付总额」或退款进度/退款金额文案 → 对应 token 归零；vitest 失败 → `R2_TEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3748.sh r3` | `docs/evidence/3748/R3-payment-refund.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_H5_CANCEL_SPLIT=1` `R3_WEAPP_CANCEL_SPLIT=1` `R3_H5_COMBOS=1` `R3_WEAPP_COMBOS=1` `R3_NO_DEPRECATED_MIX=1` `R3_TEST_EXIT=0` | 6 个 token 取断言列值 | 显示 deprecated total_paid/total_refund 数字、混合退款金额、零现金+补缴并存或负号点数 → 对应 token 归零；vitest 失败 → `R3_TEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3748.sh r4` | `docs/evidence/3748/R4-return-settlement.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_H5_LAYOUT=1` `R4_WEAPP_LAYOUT=1` `R4_ESTIMATE_FINAL=1` `R4_DIRECTION_MUTEX=1` `R4_NO_LEGACY_POINTS_LABEL=1` `R4_TEST_EXIT=0` | 6 个 token 取断言列值 | 出现待退租金/待补缴租金/乐币账户/现金账户/「仅」；用 fee_items 代替分账户；方向并存；非 returning 仍写预估；legacy 夹具回归丢字 → 对应 token 归零；vitest 失败 → `R4_TEST_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3748.sh r5` | `docs/evidence/3748/R5-message-detail.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_H5_DAMAGE_SPLIT=1` `R5_WEAPP_DAMAGE_SPLIT=1` `R5_CONFIRM_ITEMS_ONLY=1` `R5_NO_PAY_ON_REFUND=1` `R5_STATUS_COPY=1` `R5_SHORTFALL_OBLIGATION_ONLY=1` `R5_NO_JIN_TEXT=1` `R5_TEST_EXIT=0` | 8 个 token 取断言列值 | 出现旧混合「应退 ¥7/应退款 ¥9」、refund/none 仍有付款按钮/引导、确认框列不存在项、补缴通知出现退款进度、出现「仅」、跳转丢 payment_type/id → 对应 token 归零；vitest 失败 → `R5_TEST_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3748.sh r6` | `docs/evidence/3748/R6-shared-contract-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_SHARED_MODULE_CONSUMED=1` `R6_NO_LOCAL_MAP=1` `R6_NO_DEPRECATED_FIELDS=1` `R6_NO_WEAPP_RAW_HTML_SRC=1` `R6_TEST_EXIT=0` | 5 个 token 取断言列值 | 任一页面未 import 共享模块/重复本标签色表；仍读 total_paid/total_refund/net_block 展示；weapp 支付页源码出现非注释原生 HTML 交互/媒体标签 → 对应 token 归零；静态命令失败 → `R6_TEST_EXIT` 非 0 | dev |
| R7 | `bash scripts/verify-3748.sh r7` | `docs/evidence/3748/R7-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R7_ESLINT_EXIT=0` `R7_ESLINT_UNDEF=0` `R7_WEAPP_BUILD_EXIT=0` `R7_WEAPP_RAW_HTML=0` `R7_REGRESSION_EXIT=0` | 5 个 token 取断言列值 | 任一 ESLint/build/回归非 0；`no-undef` 非 0；wxml 命中交互/媒体标签；跑全量 smoke（超范围）→ 对应 token 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3748/R1-payment-damage-appeal.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3748/R2-payment-shortfall.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3748/R3-payment-refund.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3748/R4-return-settlement.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3748/R5-message-detail.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3748/R6-shared-contract-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3748/R7-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 父单需求口径 | #3711 正文「页面结构 / 文案与颜色规范 / 数据口径 / 验收与回归」；`docs/spec/ui/ui.md:1609-1623` | 已读；四段式/分账户口径与本计划 D1–D3 一致；本单属于移动端非订单详情页面子任务 |
| 后端真实字段 | `backend/handlers/payment_calculate.go:336-365,400-447,496-529`；`backend/handlers/user_settlement.go:1200-1250,1360-1490`；`backend/handlers/appeal.go:335-345,680-702`；`backend/handlers/settlement_lifecycle.go:186-220` | 已核对 `net_cash_direction`、`points_account`/`cash_account`/`payable_account`、damage/payment_shortfall/refund/cancel 明细字段、通知 `ref.damage` 与 `action_data` 字段 |
| 端点真值 | `bash scripts/api-endpoint-check.sh --check` 与 `--extract` | 5 个引用端点 `GET /api/user/settlements/:id/calculate`、`POST /api/pay/calculate`、`GET /api/orders/:id`、`GET /api/notifications/:id`、`POST /api/appeals/:id/agree` 全部 OK（UNKNOWN=0） |
| 共享模块现状 | `test ! -e frontend-mobile/src/utils/settlementPresentation.mjs`；`rg -n "settlementPresentation" frontend-mobile/src` | 当前不存在；依赖 #3747 建立后消费（Dependencies） |
| 现有测试翻转面 | `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`、`payment-repair-success-3405.test.jsx`、`shortfall-payment-param-3399.test.jsx`、`missing-param-terminal-3392.test.jsx`、`fetch-failure-terminal-3414.test.jsx`、`terminal-state-3514.test.jsx` | 已在「既有旧断言翻转清单」逐条登记；R7 定向回归守护 |
| 工具能力/盲区 | vitest jsdom + `@testing-library/react` 真实 render；`taro-shim.js` 支持共享 Taro 组件；weapp 平台 mock 先例 `back-nav-2434.test.jsx` | 盲区：jsdom 无真实布局；weapp 原生 HTML 由 R6 源码静态 + R7 `build:weapp` + wxml 探针覆盖；动态字符串由真实 render 断言覆盖 |
| 重命令位置 | `heavy-run.sh --scope host`（`/work` heavy 结点） | 本轮 analyze 只读，不执行重命令 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 共享展示模块单一 owner（#3747） | Architect | 四页面只消费 `frontend-mobile/src/utils/settlementPresentation.mjs`，不自写标签/颜色/格式化映射；模块缺能力走 `root_cause: plan_gap` 回 Architect，不复制 | 本单等待依赖 #3747 `status:done`；`/work` HOLD |
| D2 ReturnSettlement 预估/定稿语义 | Architect | `order.status === 'returning'` → `费用更新（预估）`；非 returning（验收/定损/结算/完成）或 `breakdown.settled === true` → `费用更新` 无「预估」；金额后验即为最终 | 已锁定，按此实现与断言 |
| D3 面值格式化与金额只读边界 | Architect | 优先读后端 `*_cents` 面值字段；缺字段时由共享模块按 `1 点 = ¥1.00` 仅做括号面值格式化；应付合计/补缴额/现金方向/乐币与现金分列均只读后端字段，前端不求和/不推算/不混加 | 已锁定，R1–R5 断言 `R2_SERVER_AMOUNT_ONLY=1` |
| D4 现金方向唯一权威 | Architect | 一律按 `net_cash_direction`（`refund\|shortfall\|none`）展示唯一方向；缺省视为 `none`（不推导）；damage/appeal 方向为 refund/none 不显示付款动作；`deposit-refund` 按接口显式 `refunded` 字段展示 | 已锁定，R1/R4/R5 互斥断言 |
| D5 文案与颜色规范 | Architect | 使用 D1 文案表与共享模块语义色（黑/灰/绿/红/蓝/橙）；不写「仅」；乐币不写负号；不出现「乐币账户/现金账户」；不读 deprecated 混合字段作新展示 | 已锁定，R1–R5 负例断言 |
| D6 核心文档与静态豁免 | Architect | 本单不改 `docs/spec/ui/ui.md` / 核心文档（由 #3745 文档子任务负责，无 Core Update）；R6 为 `evidence_type: static` 的源码结构断言，给予 Owner 豁免 / UI static exemption（无 UI 行为声称；行为由 R1–R5 render 与 R7 探针承担） | 已锁定 |
| D7 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG scope:mobile` 为流程标签不在 index，登记不阻塞；`WARN:CHECK_CAP` 丢弃模块按内联最小步骤登记 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |

## Out of Scope

- 订单详情 H5/weapp（#3747 负责）与 PC 订单详情（#3746 负责）、UI 规格/文档同步（#3745 负责；本单不改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/**`，无 `## Core Update`）。
- 后端计算规则、后端字段、迁移、数据库、端点与状态机（#3709/#3710 已交付，只读消费）。
- 原型 HTML/CSS/JS 代码不复制；不引入新设计系统/独立样式；不改 `docs/spec/ui/ui.md` 视觉原型附件。
- 不改 weapp 路由/页面注册/薄壳，不新增页面；不新增原生 HTML 交互/媒体标签。
- 不跑全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready；全量 gate 由父/批次 gate 承担。

### Workload

- Size: L
- Basis: 4 个移动端实现文件 + 1 个新增 page-smoke 测试 + 3 个既有测试更新 + 1 个证据 runner + 7 行证据产物/持久 gate（>5 文件、>4 证据行、跨 4 页面/两端渲染/fixture 与断言翻转）；无后端/migration/新端点；依赖 #3747 共享模块。
- Confidence: high（#3709/#3710 字段与现有测试模式已在只读核对中确认；翻转断言与回归边界明确；#3747 模块接口在消费时按依赖锁与 plan_gap 协议处理）。

### Files（变更文件清单）

实现：

- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/pages/ReturnSettlement.jsx`
- `frontend-mobile/src/pages/MessageDetail.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/settlement-pages-3748.test.jsx`
- `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`
- `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx`
- `frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx`
- `scripts/verify-3748.sh`

证据产物：

- `docs/evidence/3748/plan.md`
- `docs/evidence/3748/R1-payment-damage-appeal.txt`
- `docs/evidence/3748/R2-payment-shortfall.txt`
- `docs/evidence/3748/R3-payment-refund.txt`
- `docs/evidence/3748/R4-return-settlement.txt`
- `docs/evidence/3748/R5-message-detail.txt`
- `docs/evidence/3748/R6-shared-contract-static.txt`
- `docs/evidence/3748/R7-build-regression.txt`
- `docs/evidence/3748/evidence.json`
- `docs/evidence/3748/pre-ready-3748.json`

*Model: deepseek-v4.1-flash*

