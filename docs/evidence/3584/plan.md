## Accepted Plan (Rev 2)

Issue: #3584 — [Follow-up of #3578] 退款展示与收支记录分账修复
Checks-Index: v1

Tags: code:go, code:js, doc, workflow

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,code:js,doc,workflow" --files "backend/handlers/order.go,backend/handlers/order_refund_split_3584_test.go,frontend-mobile/src/utils/refundDisplay.js,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx,scripts/verify-3584.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/evidence/3584/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> * `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,audit-report-template.md,delivery-self-proof.md,evidence-provenance.md,golden-acceptance.md,investigation-packet.md,multi-node-collaboration.md,plan-source.md,pre-ready.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,e2e-replay-assertion.md,replay-equivalence.md,db-migration-check.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`（逐项登记，不静默忽略）。
> * `WARN:CHECK_UNKNOWN_TAG`：无。
> * 未选中模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage`（本单变更核心文档 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`，见 `## Core Update`；文档断言由 R4 验证）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（不新增 handler 错误处理，仅调整既有查询结果组装）；`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（R1/R2 为新增定向 handler 测试）；`SKIP:CHECK_NOT_SELECTED reachability`（`GetOrder` 已由 `GET /api/orders/:id` 真实路由调用，R1 走 `setupTestRouter` + `httptest` 真实路由；`CancelOrderByCustomer` 走真实 handler）；`SKIP:CHECK_NOT_SELECTED evidence-provenance`（`verify-3584.sh` 使用 `verify-lib.sh` provenance）；`SKIP:CHECK_NOT_SELECTED golden-acceptance`（本计划给出 G0 表与负例）；`SKIP:CHECK_NOT_SELECTED multi-node-collaboration`（仅 `verify-3584.sh` 重命令经 `heavy-run.sh --scope host`，复用既有 host 锁）；`SKIP:CHECK_NOT_SELECTED frontend-diag`（非 JS 运行时报错类任务）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R3 用 vitest jsdom 真实 `render(` 验证 H5 + weapp；未新增原生 HTML 控件，标签沿用 `View/Text/Row`）；`SKIP:CHECK_NOT_SELECTED i18n-scan`（沿用 OrderDetail 既有中文行文本，不引入新 locale/响应语言分支）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无新增 section/locale/export 体系；仅拆分既有退款行并复用共享 util `refundDisplay.js`）；`SKIP:CHECK_NOT_SELECTED render-smoke-check`（R3 已做 jsdom render，R5 做 H5/weapp 构建与 wxml 原生 HTML 探针）；`SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（无模型/DDL/迁移变更）；`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion` / `replay-equivalence`（非数据回放/报表链路）。
> * **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / plan-lint；未运行 `go build/test`、`npm`、`make`、全量 pre-ready、不创建 worktree、不连库。重命令与证据在 `/work` 由 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md`；详见 `## Core Update`。

## 依赖与开工前置（#3578 已合入）

- `## 依赖`：`- #3578`（`status:done`，已合入 `origin/develop` 的 merge `285d94ac8`，依赖已满足；本计划 Rev 2 按 #3578 Accepted Plan Rev 4 的最终口径重写）。
- #3578 Rev 4 已废弃旧 Rev 1–3 的 `backend/tools/giftguard/**`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`、旧 `docs/cases/gift-points-contract.md`；`git ls-tree -r origin/develop --name-only | grep -i gift-points` 仅含 `docs/evidence/3402/R5-backend-gift-points.txt`。Issue 正文「完成时清除 allowlist 对应条目」随 #3578 Rev 4 废弃 allowlist 自动闭合（**N/A**：不得重建 allowlist/guard/旧 contract）。若开工核对发现旧产物或 #3578 口径与基准不符 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 回 Architect。
- #3578 已合入的最终语义（本计划直接消费，不重述/不改业务规则）：
  1. `settlement.breakdown.total_refund` / `GET|POST /api/user/settlements/:orderId*` 预览与确认响应保持毛额口径（API `cash_refundable` = 现金退款毛额；`total_refund` = 现金毛额 + 乐币面值）；
  2. `settlements.cash_refundable` 落库列 = 实际现金净退款（`math.Max(0, net_cash)`）；
  3. `refund_records` 中 `method=wechat_pay` 仅实际微信现金退款，乐币退还单列 `method=gift_points`，预付点单列 `method=prepaid`；
  4. 前端分列展示现金退款/乐币退还/退款合计，禁止混加为「退款·微信」；
  5. 取消订单全额退还实际使用乐币（整点）保持独立合法路径（不走上限差额法、不建 settlement）。
- `## 依赖` 已满足，`/work` 可直接开工；无外部阻塞。

## 现状核对（只读，baseline `origin/develop` @ `493844080`；行号开工后复核）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | `GetOrder` 的 `settlement` 字段返回 DB 列 `cash_refundable`（实际现金净退款）、`gift_points_refunded`、`prepaid_refunded`，**未返回 `total_refund`**；前端只能自行把三字段相加 | `backend/handlers/order.go:234-257`（`fetchSettlementData`）；`backend/handlers/user_settlement.go:436-452`；`backend/models/models.go:302-318` |
| 2 | `GetOrder` 的 `refund_records` 把每个 settlement 的 `CashRefundable + PrepaidRefunded + GiftPointsRefunded` 合成**一行**，`Amount` 为三者之和、`Method` 取 `settlement.RefundMethod`（`wechat_pay`）→ 乐币退还被计进「微信退款」 | `backend/handlers/order.go:670-705` |
| 3 | 前端 H5 订单详情「退款」区已分列现金/预付点/乐币，但标签为「赠送乐币退还」且「退款合计」用三项客户端相加；「结算状态」的已退款判定也用三项相加；「收支记录」只对 `prepaid`/`cash_withdrawal` 特判，其它一律显示「退款」 | `frontend-mobile/src/pages/OrderDetail.jsx:770-795,981-982,1045-1058` |
| 4 | 前端 weapp 订单详情同款：退款合计客户端三项加法；「收支记录」`rf.method === 'prepaid' ? '预付点' : rf.method === 'cash_withdrawal' ? '现金' : '微信'` → 乐币行被显示为「退款 · 微信」 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:683-696,710-714,753-758` |
| 5 | 取消订单合法独立路径：`POST /api/orders/:id/cancel-by-user` 与 `POST /api/warehouse/orders/:id/staff-cancel` 调用 `refundOrderPoints(db, &order)` 按 `order.GiftPointsUsed` 全额恢复原批次（不走 `ComputeRefundSpec`/上限差额法）；`refund_records` 只落实际现金退款 `order_refund_records` | `backend/handlers/order.go:1264,1331,1413,1489,1901-1916`；`backend/services/point_batches.go:181-220` |
| 6 | #3578 已同步文档：`docs/spec/api/api.md` §6.5 已有分账示例与 `method=gift_points`/`method=wechat_pay` 注释，但 `settlement.total_refund` 注释仍写「= API `cash_refundable`（现金退款毛额）+ 乐币退还面值」，与订单详情实际返回的 DB 净退款口径不一致；`refund_records` 两行示例 `id` 均为占位 `uuid`，未说明分项 id 规则/零分项省略/预付点行；`docs/spec/ui/ui.md` §2.11（`:1490`）与员工订单详情（`:3190-3192`）尚未写退款分列与渠道标签，§2.18（`:1756`）写预览口径 `total_refund` = 现金毛额 + 乐币面值 | `docs/spec/api/api.md:3928-3930,3975-3995`；`docs/spec/ui/ui.md:1490,1756,3190-3192` |
| 7 | 现有测试基线：`TestGetOrder_RefundRecords_OnlyNonZero` 仅覆盖现金 settlement（`CashRefundable=50, Gift=0` → 1 行 `wechat_pay` 50），拆分后仍保持通过；`TestGetOrder_PaymentRecordsCentsContract` 只断言 payment_records；无混合现金+乐币 GET 订单断言 | `backend/handlers/payment_records_waived_1856_test.go:143-231`；`backend/handlers/settlement_1743_test.go:236-280` |
| 8 | 旧 #3578 Rev1–3 产物（guard/allowlist/旧 contract）不在 `origin/develop`；#3578 已合入 `status:done`；`Gate-Board: #2450` 为 OPEN + `type:batch` | `git ls-tree -r origin/develop --name-only | grep -iE 'gift-points\|giftguard'`（仅 `docs/evidence/3402/R5-backend-gift-points.txt`）；`gh issue view 3578`；`gh issue view 2450` |

## 变更设计（实现前锁定）

### D1 后端 `GET /api/orders/:id`：`settlement.total_refund` 固定语义 + `refund_records` 分账

文件：`backend/handlers/order.go`（`fetchSettlementData` 与 `GetOrder` 的 refund records 组装）。

1. **`settlement` 对象**（`fetchSettlementData`）新增 `total_refund` 字段，并保持既有字段语义（API 单位分）：
   - `cash_refundable` = `settlement.CashRefundable`（DB 落库值：**实际现金净退款**，已按 `math.Max(0, NetCash)` 落库；不含乐币面值/预付点）；
   - `gift_points_refunded` = `settlement.GiftPointsRefunded`（乐币退还面值，Cents；1 点 = 100 分）；
   - `prepaid_refunded` = `settlement.PrepaidRefunded`（历史预付点退还，恒 0 兼容）；
   - `total_refund` = `settlementTotalRefundCents(settlement)` = `settlement.CashRefundable + settlement.PrepaidRefunded + settlement.GiftPointsRefunded`（**订单详情实际退还合计**，Cents；与前端退款区展示行逐项一致）；用单一 helper 集中计算，避免散落；不修改 `settlement.breakdown.total_refund`（保留 v2.3 记账毛额定义，见 Decision Lock D-8），也不改 `GET/POST /api/user/settlements/:orderId*` 预览/确认接口的毛额 `cash_refundable`/`total_refund`。
2. **`refund_records` 分账**（`GetOrder` 组装）：每个 settlement 按分项拆成最多 3 行，**零分项不生成行**，全部为零的 settlement 仍整条滤除（保持 #1856 语义；`totalRefund <= 0` 直接 continue 或等价分项判断）：
   - 现金分项（`s.CashRefundable > 0`）：`Amount = s.CashRefundable`、`Method = s.RefundMethod`（正常结算为 `wechat_pay`，仅承载现金；不改 method 语义）、`Breakdown = {"cash": 该分项, "prepaid": 0, "gift": 0}`（与 #3578 api.md §6.5 示例三键零填充一致）、`ID = s.ID`（保留既有单现金行的 id 兼容）、`Status = s.RefundStatus`、`CreatedAt = s.CreatedAt`；
   - 预付点分项（`s.PrepaidRefunded > 0`）：`Amount = s.PrepaidRefunded`、`Method = "prepaid"`、`Breakdown = {"cash": 0, "prepaid": 该分项, "gift": 0}`、`ID = s.ID + ":prepaid"`；
   - 乐币分项（`s.GiftPointsRefunded > 0`）：`Amount = s.GiftPointsRefunded`、`Method = "gift_points"`、`Breakdown = {"cash": 0, "prepaid": 0, "gift": 该分项}`、`ID = s.ID + ":gift"`；
   - 每行只承载自身单一方式，**禁止**任何 `method=wechat_pay` 行包含 `prepaid` 或 `gift` 金额；`method` 取值加入合法枚举核对（`wechat_pay` / `prepaid` / `gift_points` / `cash_withdrawal` 等既有值；新 `gift_points` 为本次新增的退款记录渠道枚举，仅用于 `refund_records[].method`，不进 DB 列/模型枚举）。
3. 保留取消订单独立路径不动（`refundOrderPoints` 全额恢复 `order.GiftPointsUsed` 原批次；不写 settlement）；只增加回归测试证明该路径不走上限差额法、不生成 settlement 行且乐币全额（整点）退还。
4. 不在本单改动 `computeSettlement` / `ComputeRefundSpec` / `executeRefund` / 预览接口 `total_refund` 毛额口径（归 #3583 与 v2.3 权威定义）；不改 `buildRefundRecordsJSON`（通知 action_data 读 `order_refund_records` 实际现金退款，不含乐币）。

### D2 前端移动端（H5 + weapp）：分列展示 现金退款 / 乐币退还 / 退款合计，收支记录按渠道分列

1. 新增共享纯函数模块 `frontend-mobile/src/utils/refundDisplay.js`（H5 与 weapp 订单详情唯一映射源，避免双端文案漂移）：
   - `REFUND_METHOD_LABELS`：`wechat_pay: '现金退款（微信）'`、`cash_withdrawal: '现金退款'`、`prepaid: '预付点'`、`gift_points: '乐币退还'`；
   - `formatRefundMethodLabel(method)`：`method` 为空返回 `'退款'`，命中白名单返回中文标签，未知返回 `'退款'`（fail-safe 不回退为「微信」；不得把未知渠道标成现金/微信）；
   - 不提供任何金额合计函数；退款区的「退款合计」只读后端 `settlement.total_refund`（禁止客户端把 `cash_refundable` 与 `gift_points_refunded` 相加）。
2. `frontend-mobile/src/pages/OrderDetail.jsx` 与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`：
   - 退款区显示条件：`Number(settlement.total_refund) > 0`（weapp 为 `Number(order.settlement.total_refund) > 0`）；行固定为：
     - `现金退款`：`settlement.cash_refundable`（`> 0` 时显示，金额 `formatCents`）；
     - `退回预付点`：`settlement.prepaid_refunded`（`> 0` 时显示，保持兼容）；
     - `乐币退还`：`settlement.gift_points_refunded`（`> 0` 时显示，金额 `formatCents`，H5 与 weapp 标签统一由旧「赠送乐币退还」改为「乐币退还」）；
     - `退款合计`：直接展示 `settlement.total_refund` 经 `formatCents`（不得再写三项求和）；
   - 结算状态「已退款/无需退款」判定用 `Number(settlement.total_refund) > 0`（禁止再用三项相加）；
   - 收支记录 refund 行标签改用共享 `formatRefundMethodLabel(rf.method)`：
     - weapp 不再使用 `退款 · ${... : '微信'}` 模板，改为直接渲染映射文案（`现金退款（微信）` / `乐币退还` / `预付点` / `现金退款`）；
     - H5 同步用同一映射（替换 `prepaid ? 退回预付点 : cash_withdrawal ? 退回现金 : 退款`）；
   - 收支记录列表继续逐条渲染后端拆分的 `refund_records`（现金行/乐币行两行），不合并成单行；收支记录中的退款合计/净支出行保持基于这些分项行求和（此为用户可见合计值，不是把乐币挪进微信行，且不改结构；退款区合计只读 `settlement.total_refund`）。
3. 不改 `Payment.jsx` 退款收据、不改 PC `frontend-pc/src/pages/OrderDetail.jsx`（其无客户端现金+乐币混算；后端拆分后其 `refund_records` 自然逐条呈现，中文标签本地化另立 Follow-up）。

### D3 文档同步（Core Update）

见 `## Core Update`：按当前 `origin/develop` 基线（#3578 已改部分）只补充/修订以下范围，不重复改写 #3578 已收敛的支付/乐币口径：
- `docs/spec/api/api.md` §6.5：把 `settlement.total_refund` 注释改为订单详情实际退还合计公式与预览毛额口径区分；补充 `refund_records` 分项 id 规则、三键零填充 breakdown、零分项省略、`method=prepaid` 行说明；保留既有分账示例结构。§8.13 预览/§8.11.1 公共口径不改。
- `docs/spec/ui/ui.md` §2.11 与员工订单详情（`/staff/orders/:id`）：补充退款区分列标签/只读合计与 `refund_records` 渠道标签映射（含共享 `utils/refundDisplay.js`）；§2.18 增加一句预览 `total_refund`（毛额）与订单详情 `settlement.total_refund`（实际退还合计）的区分说明。§2.19/§3.33 不改。

### D4 测试与证据

- **后端测试** `backend/handlers/order_refund_split_3584_test.go`（使用 `testfixtures.SetupTestDB(t)` + `setupTestRouter` + `testfixtures.SeedOrderParents` / `SeedTenantFK` / `SeedUserFK` / `SeedInstrumentFK`，禁止裸连接/DDL/TRUNCATE，遵守测试夹具契约）：
  - `TestGetOrder_RefundRecordsSplit_3584`：
    1. 混合 settlement：`CashRefundable=500`、`PrepaidRefunded=0`、`GiftPointsRefunded=160`、`RefundMethod="wechat_pay"`、`RefundStatus="completed"`；GET `/api/orders/:id` 后断言 `settlement.cash_refundable=500`、`gift_points_refunded=160`、`total_refund=660`；`refund_records` 恰 2 行：`wechat_pay` 行金额 500 且 `breakdown.cash=500`、`breakdown.gift=0`、`breakdown.prepaid=0`（无乐币），`gift_points` 行金额 160 且 `breakdown.gift=160`（`cash=0`、`prepaid=0`），两行 id 唯一且乐币行 id 以 `:gift` 结尾；断言**不存在** `wechat_pay` 行金额 660 或含 gift；断言现金行 id 等于 settlement id；
    2. 仅乐币 settlement：`CashRefundable=0`、`GiftPointsRefunded=250`、`RefundMethod="wechat_pay"` → `refund_records` 恰 1 行 `gift_points` 250（`breakdown.gift=250`），**没有** `wechat_pay` 零金额行；`total_refund=250`；
    3. 全零 settlement → `refund_records` 为空、`total_refund=0`（滤零保持）；
    4. 与 #1856 现金-only 兼容：cash 行仍 1 行 `wechat_pay` 且带原 settlement id；预付点分项（`PrepaidRefunded>0`）生成 `method=prepaid` 行且 id 以 `:prepaid` 结尾（可并入任一子夹具验证零分项省略与三种方法枚举）。
    测试 stdout 打印 R1 token（每 token 一次）。
  - `TestCancelOrder_FullGiftPointsRefund_3584`：构造 `status=paid` 订单（`GiftPointsUsed=300` 分=3 点整、`CashPaid=0`）、rent paid payment record（`Amount=0`，作为消费 `transaction_id`）、`PointBatch`（`RemainingCents=0`）+ `PointBatchConsumption(transaction_id=payID, amount_cents=300, batch_id=batchID)`、`SetupWechatPayMock`；经真实 handler `CancelOrderByCustomer`（`POST /api/orders/:id/cancel-by-user`，actor `testutil.MakeCustomer` 或 `MakeOrderingCustomer`）断言 200、响应 `breakdown.gift_used=300`、`gift_refund=300`、`total_refund=300`、`cash_paid=0`、`cash_refund=0`、批次 `remaining_cents` 恢复 300、`settlements` 该订单 0 行（证明全额退点是独立路径，不走提前退租 cap 差额法）。测试 stdout 打印 R2 token。
- **前端测试** `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`（vitest jsdom，真实 `render(` + `screen`/DOM，@testing-library/react）：
  - 夹具订单：`status=completed`，`settlement={cash_refundable:500, prepaid_refunded:0, gift_points_refunded:160, total_refund:660, refund_method:'wechat_pay', refund_status:'completed'}`，`refund_records=[{id:'s1', amount:500, method:'wechat_pay', status:'completed', created_at:...}, {id:'s1:gift', amount:160, method:'gift_points', status:'completed', created_at:...}]`；
  - H5 渲染（`frontend-mobile/src/pages/OrderDetail.jsx`）：DOM 中同时存在独立行「现金退款」金额 `¥5.00`、「乐币退还」`¥1.60`、「退款合计」`¥6.60`；收支记录行显示映射标签「现金退款（微信）」对应 `-¥5.00`、「乐币退还」对应 `-¥1.60`，且断言 DOM 中不存在把 6.60 标为微信/单行混合的文本、不存在 `退款 · 微信`；同时断言 `formatRefundMethodLabel` 负例（`gift_points` 不得返回「微信」，未知值返回「退款」）；
  - weapp 渲染（`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`，`vi.mock('../../src/platform')` 指向 `index.weapp.js` + `Taro.request` stub，参考既有 `agreement-download-weapp-3427.test.jsx`）：断言同上 weapp 别名 token；
  - 测试内内置可证伪负例检查（例如断言若某行文本同时包含 `6.60` 与 `退款 · 微信`/`微信` 标签则失败），并打印 R3 token。
- **证据 runner** `scripts/verify-3584.sh`（`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3584`，末行 `verify_lib_finish 3584`，支持 `r1`–`r5`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3584/R*.txt`）：
  - `r1`：`cd backend && go test ./handlers -run '^TestGetOrder_RefundRecordsSplit_3584$' -count=1 -v`，提取/断言 R1 token，验证 exit 0；产物 `docs/evidence/3584/R1-refund-records-split.txt`；
  - `r2`：`cd backend && go test ./handlers -run '^TestCancelOrder_FullGiftPointsRefund_3584$' -count=1 -v`，断言 R2 token；产物 `docs/evidence/3584/R2-cancel-full-refund.txt`；
  - `r3`：在 `frontend-mobile` 下 Node 22 运行 `npx vitest run --config vitest.config.js scripts/page-smoke/order-refund-split-3584.test.jsx`，断言 R3 token；产物 `docs/evidence/3584/R3-mobile-refund-display.txt`；
  - `r4`：**不依赖旧 guard/allowlist/contract 的静态断言**：`docs/spec/api/api.md` 含分账/`total_refund`/`wechat_pay` 仅现金/毛额区分标记；`docs/spec/ui/ui.md` 两处订单详情含 `退款区（#3584）按行分列「现金退款」` 且含 `现金退款（微信）`、`gift_points`、`utils/refundDisplay.js`；api/ui 中旧混合合计句已移除；`frontend-mobile/src/utils/refundDisplay.js` 存在且含四项映射与 `formatRefundMethodLabel`；两移动端页面无旧三项求和/旧条件/旧 `'微信'` 回退/旧标签「赠送乐币退还」且均读取 `settlement.total_refund`；产物 `docs/evidence/3584/R4-docs-source-static.txt`；
  - `r5`：重命令回归：`cd backend && go build ./...`；`cd backend && go test ./handlers -run '^(TestGetOrder_RefundRecords_OnlyNonZero|TestGetOrder_PaymentRecordsCentsContract|TestGetOrder_RefundRecordsSplit_3584|TestCancelOrder_FullGiftPointsRefund_3584)$' -count=1`；`frontend-mobile` 变更文件 ESLint（`no-undef=0`）；定向 vitest（新测试 + `agreement-download-3427.test.jsx` + `agreement-download-weapp-3427.test.jsx` + `verify-warning-bar-pending-3105.test.jsx`）；`npm run build:h5`；`npm run build:weapp` + weapp wxml 原生 HTML 交互/媒体标签探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数 0）；产物 `docs/evidence/3584/R5-build-lint-regression.txt`。
  - 所有模式 token 由 runner 用 `verify_lib_emit NAME=VALUE` 输出，`verify_lib_finish 3584` 对账失败必 `RESULT: FAIL`；缺失 node/go/docs/源码/verify-lib 等基础设施错误 exit 2，不得当 PASS。

### 被翻转的既有断言

- 无既有测试断言被翻转：`backend/handlers/payment_records_waived_1856_test.go` 的 `TestGetOrder_RefundRecords_OnlyNonZero` 只覆盖 `CashRefundable=50, Gift=0` 纯现金场景，拆分后仍为 1 行 `wechat_pay` 50（保留通过；该测试不断言 breakdown/id）；`TestGetOrder_PaymentRecordsCentsContract` 不断言 settlement/refund_records 混合行为。`docs/spec/api/api.md` 旧文档句（`"total_refund": 0, // 退款合计（分）= API cash_refundable（现金退款毛额）+ 乐币退还面值`）与旧 UI 描述属于待更新文档而非测试夹具，由 R4 检查清除。

## Core Update

[Core Update Required] —— 本单修复结果改变 `GET /api/orders/:id` 的 `settlement`/`refund_records` 可观察契约与移动端订单详情展示；按 #3584 范围与 #3578 Rev 4 最终口径同步核心文档；不修改 #3578 冻结业务规则与预览毛额公式。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §6.5（`#3578` 已改）`settlement` 已有 `total_refund` 但注释写「= 现金退款毛额 + 乐币退还面值」，与订单详情实际返回的 DB 净现金口径不一致；`refund_records` 示例两行 `id` 都是 `uuid`，缺分项 id 规则/零分项省略/预付点行说明；breakdown 三键零填充示例保持 | ① 将 `settlement.total_refund` 注释改为订单详情实际退还合计公式：`= settlements.cash_refundable（实际现金净退款）+ prepaid_refunded + gift_points_refunded`，并明确区别于归还结算预览/确认接口的毛额 `total_refund` 与 `breakdown.total_refund`（v2.3 记账毛额口径）；② `refund_records` 示例现金行 `id` 保留 settlement id、乐币行 `id` 改 `uuid:gift`（并说明预付点行 `id = "<settlement_id>:prepaid"`、`method=prepaid`，零分项不生成行、全零 settlement 整条滤除）；③ 在示例后补一段 `#3584` 分账规则说明（现金/预付点/乐币分项拆行、`method=wechat_pay` 仅现金）；保留 §6.5 既有 `gift_points` 示例与 §8.11/§8.13 支付/预览口径不改 | 代码拆账后文档必须与真实响应一致，且区分订单详情实际退还合计（净现金+预付点+乐币）与预览/确认/breakdown 毛额口径，防止「微信退款含乐币」口径回流 |
| `docs/spec/ui/ui.md` | §2.11 顾客订单详情（`:1490`）只写「可退现金、退款方式/状态」；员工订单详情（`:3190-3192`）只写退款方式/状态/需补缴；未规定退款分列与渠道标签；§2.18（`:1756`）写归还结算预览 `total_refund` = 现金退款毛额 + 乐币退还面值 | ① §2.11 与员工订单详情各补一条 `#3584` 展示项：退款区按行分列「现金退款」（`settlement.cash_refundable`，实际现金净退款）、「退回预付点」（仅 >0）、「乐币退还」（`settlement.gift_points_refunded`，仅 >0）、「退款合计」（`settlement.total_refund`，只读后端实际退还合计，禁止前端三项相加）；收支记录逐条渲染拆分后的 `refund_records` 并按 `method` 映射标签：`wechat_pay` →「现金退款（微信）」、`gift_points` →「乐币退还」、`cash_withdrawal` →「现金退款」、`prepaid` →「预付点」、空/未知 →「退款」，H5/weapp 共用 `utils/refundDisplay.js`；禁止「退款 · 微信」混合行；② §2.18 给预览 `total_refund` 补一句「归还结算预览口径（毛额）；订单详情 `settlement.total_refund` 为实际退还合计，见 §2.11」的区分说明（不改 #3578 预览公式） | UI 规格与 #3584 分列展示要求一致，双端标签与合计单一 owner 可验证 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端 `GET /api/orders/:id` 的 `settlement.total_refund` 固定（净现金+预付点+乐币）且 `refund_records` 按现金/乐币/预付点拆行，`method=wechat_pay` 仅现金、不给乐币 | `backend/handlers/order.go`、`backend/handlers/order_refund_split_3584_test.go` | `bash scripts/verify-3584.sh r1`（`go test ./handlers -run '^TestGetOrder_RefundRecordsSplit_3584$' -count=1 -v`，经 `setupTestRouter` 真实 `GET /api/orders/:id`） | 混合 cash=500 + gift=160、仅乐币 gift=250、全零 settlement、纯现金兼容、预付点分项 | backend（Go handler，testfixtures DB） | 混合：2 行（`wechat_pay` 500 仅 cash，`gift_points` 160），无 `wechat_pay` 660，id 唯一；仅乐币：1 行 `gift_points` 250 无 wechat 行；全零空；`settlement.total_refund=660`、`cash_refundable=500`、`gift_points_refunded=160`；负例：任一 wechat 行含 gift 或金额 660 即 FAIL | `bash scripts/verify-3584.sh r1` → `docs/evidence/3584/R1-refund-records-split.txt` |
| R2 取消订单全额退还实际使用乐币（整点）保持独立合法路径，不走上限差额法/不建 settlement | `backend/handlers/order.go`、`backend/handlers/order_refund_split_3584_test.go` | `bash scripts/verify-3584.sh r2`（`go test ./handlers -run '^TestCancelOrder_FullGiftPointsRefund_3584$' -count=1 -v`，真实 `POST /api/orders/:id/cancel-by-user`） | `status=paid`、`GiftPointsUsed=300`（3 点整）、批次已扣 300、现金 0 | backend（Go handler，testfixtures DB） | 200；响应 `gift_used=300`、`gift_refund=300`、`total_refund=300`；批次 `remaining_cents` +300；该订单 `settlements` 0 行；负例：走 settlement cap 差额法或只退部分点/少退即 FAIL | `bash scripts/verify-3584.sh r2` → `docs/evidence/3584/R2-cancel-full-refund.txt` |
| R3 移动端 H5 与 weapp 订单详情分列展示现金退款/乐币退还/退款合计，收支记录按渠道分列且不混加为「退款·微信」 | `frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx` | `bash scripts/verify-3584.sh r3`（vitest jsdom 真实 `render(` + `screen`/DOM 断言 H5 与 weapp 两页） | 夹具 settlement cash=500/gift=160/total_refund=660 + 拆分 refund_records 两行；H5 与 weapp 各自渲染 | 移动端 H5 + weapp（jsdom） | 两页均出现「现金退款 ¥5.00」「乐币退还 ¥1.60」「退款合计 ¥6.60」；收支记录两行「现金退款（微信） -¥5.00」「乐币退还 -¥1.60」；DOM 无单行 6.60 记微信、无 `退款 · 微信`；纯函数负例 `gift_points` 不映射微信；负例：任一页仍用客户端三项相加或未知渠道回退微信即 FAIL | `bash scripts/verify-3584.sh r3` → `docs/evidence/3584/R3-mobile-refund-display.txt` |
| R4 API/UI 核心文档同步（订单详情 `total_refund` 净/实际合计口径与预览毛额区分、分账规则/渠道标签）；两移动端页面旧三项求和与旧微信回退移除（静态结构断言，无旧 guard/allowlist） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`scripts/verify-3584.sh` | `bash scripts/verify-3584.sh r4`（grep 文档/源码静态模式；Evidence Types static + Owner 豁免见 D-5） | fix commit 后工作树；#3578 已合入（无旧 guard/allowlist/contract） | docs + 移动端源码（静态） | `DOC_API_REFUND_SPLIT=1`、`DOC_API_TOTAL_REFUND=1`、`DOC_API_WECHAT_CASH_ONLY=1`、`DOC_API_BREAKDOWN_DISTINCTION=1`、`DOC_UI_REFUND_SPLIT=1`、`DOC_UI_METHOD_LABELS=1`、`DOC_OLD_MIXED_TOTAL_REMOVED=1`、`SRC_OLD_MIXED_SUM_REMOVED=1`、`SRC_OLD_WECHAT_FALLBACK_REMOVED=1`、`SRC_SETTLEMENT_TOTAL_REFUND_READ=1`、`REFUND_DISPLAY_UTIL=1`、`R4_STATIC_EXIT=0`；负例：文档缺分项/口径区分标记或旧混合句残留；源码残留三项求和/旧微信回退/未读 total_refund；util 缺失任一映射 → 对应 token 0 且 exit 1 | `bash scripts/verify-3584.sh r4` → `docs/evidence/3584/R4-docs-source-static.txt` |
| R5 Go 构建 + 后端定向回归 + 移动端 ESLint/H5 构建/weapp 构建与原生 HTML 探针 + 既有订单详情回归 | `backend/handlers/order.go`、`frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`、`scripts/verify-3584.sh` | `bash scripts/verify-3584.sh r5`（`go build ./...` + 定向 `go test -run` + Node 22 ESLint + vitest 定向回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；移动依赖可用 | backend + 移动端 H5/weapp 构建 | `GO_BUILD_EXIT=0`、`BACKEND_TARGETED_REGRESSION_EXIT=0`、`MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`MOBILE_REGRESSION_VITEST_EXIT=0`；负例：任一步非 0 / weapp 产物含原生 HTML 交互标签 / ESLint `no-undef>0` 即 FAIL | `bash scripts/verify-3584.sh r5` → `docs/evidence/3584/R5-build-lint-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向 handler 测试（testfixtures DB + httptest 路由） |
| R2 | command | Go 定向 handler 测试（真实 cancel handler + 批次恢复断言） |
| R3 | render | vitest jsdom 真实 `render(` + `screen`/DOM 断言（H5 + weapp 两页） |
| R4 | static | 文档/源码静态结构断言（不含 UI 交互声称）；Owner 豁免 / UI static exemption（见 Decision Lock D-5） |
| R5 | command | Go build + 定向回归 + ESLint + H5/weapp 构建 + wxml 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `status=completed` 订单 + settlement(cash=500, prepaid=0, gift=160, method=wechat_pay, status=completed)；子 fixture 仅 gift=250、全零、纯现金 cash=50 gift=0、预付点>0 | `GET /api/orders/:id`（`setupTestRouter` + `GetOrder`；runner `bash scripts/verify-3584.sh r1`） | `docs/evidence/3584/R1-refund-records-split.txt` | `REFUND_RECORDS_SPLIT_COUNT=2`、`REFUND_RECORD_CASH_ONLY=1`、`REFUND_RECORD_WECHAT_AMOUNT=500`、`REFUND_RECORD_GIFT_AMOUNT=160`、`REFUND_RECORD_GIFT_METHOD=1`、`REFUND_RECORD_NO_MIXED_WECHAT=1`、`REFUND_RECORD_GIFT_ONLY_NO_WECHAT=1`、`SETTLEMENT_TOTAL_REFUND_CENTS=660`、`SETTLEMENT_CASH_REFUNDABLE_CENTS=500`、`SETTLEMENT_GIFT_REFUNDED_CENTS=160`、`R1_GO_TEST_EXIT=0`；首行 provenance；末行 `RESULT: PASS` | wechat_pay 行金额为 660 或 breakdown.gift>0；仅乐币时生成 wechat_pay 行；settlement.total_refund 缺失或非 660；全零生成行；任一 token 不符 |
| R2 | `status=paid` 订单 `GiftPointsUsed=300`、`CashPaid=0`、rent paid `OrderPaymentRecord`、`PointBatch` remaining=0 + `PointBatchConsumption(transaction_id=payID, amount_cents=300)`；actor `MakeCustomer`；`SetupWechatPayMock` | `POST /api/orders/:id/cancel-by-user`（`CancelOrderByCustomer`；runner `bash scripts/verify-3584.sh r2`） | `docs/evidence/3584/R2-cancel-full-refund.txt` | `CANCEL_GIFT_USED_CENTS=300`、`CANCEL_GIFT_REFUNDED_CENTS=300`、`CANCEL_BATCH_RESTORED_CENTS=300`、`CANCEL_SETTLEMENT_ROWS=0`、`CANCEL_RESPONSE_TOTAL_REFUND_CENTS=300`、`R2_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 批次未恢复 300；生成 settlement 行走 cap 差额；只退部分乐币；响应 gift_refund 非 300 |
| R3 | 订单夹具 `status=completed`，`settlement={cash_refundable:500,prepaid_refunded:0,gift_points_refunded:160,total_refund:660,refund_method:'wechat_pay',refund_status:'completed'}`，`refund_records=[{id:'s1',amount:500,method:'wechat_pay'},{id:'s1:gift',amount:160,method:'gift_points'}]`；H5 `OrderDetail` 与 weapp 独立副本；fetch/Taro.request stub | H5 `/order?id=order-1` 与 weapp `/weapp-order-detail?id=order-1` 真实组件 `render(`（runner `bash scripts/verify-3584.sh r3`） | `docs/evidence/3584/R3-mobile-refund-display.txt` | `H5_CASH_ROW=1`、`H5_GIFT_ROW=1`、`H5_TOTAL_ROW=1`、`H5_TOTAL_REFUND_CENTS=660`、`H5_REFUND_RECORD_ROWS=2`、`H5_NO_MIXED_WECHAT=1`、`WEAPP_CASH_ROW=1`、`WEAPP_GIFT_ROW=1`、`WEAPP_TOTAL_ROW=1`、`WEAPP_TOTAL_REFUND_CENTS=660`、`WEAPP_REFUND_RECORD_ROWS=2`、`WEAPP_NO_MIXED_WECHAT=1`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | 任一端仍出现 `Number(cash_refundable)+Number(gift_points_refunded)` 合计；weapp 出现 `退款 · 微信` 或把 -¥6.60 列在微信行；乐币行标签不是「乐币退还」；未知 method 显示「微信」；前端未用 `total_refund` |
| R4 | 改后 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`frontend-mobile/src/utils/refundDisplay.js`、两移动端页面；无旧 guard/allowlist/contract 依赖 | `bash scripts/verify-3584.sh r4`（grep 静态断言；Owner 豁免见 D-5） | `docs/evidence/3584/R4-docs-source-static.txt` | `DOC_API_REFUND_SPLIT=1`、`DOC_API_TOTAL_REFUND=1`、`DOC_API_WECHAT_CASH_ONLY=1`、`DOC_API_BREAKDOWN_DISTINCTION=1`、`DOC_UI_REFUND_SPLIT=1`、`DOC_UI_METHOD_LABELS=1`、`DOC_OLD_MIXED_TOTAL_REMOVED=1`、`SRC_OLD_MIXED_SUM_REMOVED=1`、`SRC_OLD_WECHAT_FALLBACK_REMOVED=1`、`SRC_SETTLEMENT_TOTAL_REFUND_READ=1`、`REFUND_DISPLAY_UTIL=1`、`R4_STATIC_EXIT=0`；末行 `RESULT: PASS` | api.md 仍写 `total_refund` 毛额公式作为订单详情字段或残留旧混合句；ui.md 两处订单详情缺分列或渠道映射；两页残留三项求和/旧 `: '微信'` 回退/旧标签；util 缺失；引用/重建已废弃 guard/allowlist |
| R5 | fix commit 后干净工作树、Node 22、`backend/go.mod`、`frontend-mobile` 依赖；变更移动端 js/jsx ESLint；新 vitest + 3 个既有订单详情测试；fresh dist-h5/dist-weapp | `bash scripts/verify-3584.sh r5`（`cd backend && go build ./...`；定向 `go test ./handlers -run ...`；`npx eslint ...`；`vitest run ...`；`npm run build:h5`；`npm run build:weapp` + wxml 探针） | `docs/evidence/3584/R5-build-lint-regression.txt` | `GO_BUILD_EXIT=0`、`BACKEND_TARGETED_REGRESSION_EXIT=0`、`MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`MOBILE_REGRESSION_VITEST_EXIT=0`、`R5_EXIT=0`；末行 `RESULT: PASS` | 任一 exit 非 0；ESLint `no-undef>0`；weapp wxml 命中原生 HTML 交互标签；既有订单详情测试回归失败；跑全量 `npm run smoke` / 全量 go suite（由 Gate-Board #2450 批次 gate 承担，行级出现即 P20 风险） |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3584.sh r1` | `docs/evidence/3584/R1-refund-records-split.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REFUND_RECORDS_SPLIT_COUNT=2` `REFUND_RECORD_CASH_ONLY=1` `REFUND_RECORD_WECHAT_AMOUNT=500` `REFUND_RECORD_GIFT_AMOUNT=160` `REFUND_RECORD_GIFT_METHOD=1` `REFUND_RECORD_NO_MIXED_WECHAT=1` `REFUND_RECORD_GIFT_ONLY_NO_WECHAT=1` `SETTLEMENT_TOTAL_REFUND_CENTS=660` `SETTLEMENT_CASH_REFUNDABLE_CENTS=500` `SETTLEMENT_GIFT_REFUNDED_CENTS=160` `R1_GO_TEST_EXIT=0` | 11 个 token 取上述值 | wechat_pay 行含 gift 金额或金额 660 → `REFUND_RECORD_NO_MIXED_WECHAT` 归零；仅乐币仍生成 wechat 行 → `REFUND_RECORD_GIFT_ONLY_NO_WECHAT` 归零；total_refund 非 660 → `SETTLEMENT_TOTAL_REFUND_CENTS` 失配；测试非 0 → `R1_GO_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3584.sh r2` | `docs/evidence/3584/R2-cancel-full-refund.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CANCEL_GIFT_USED_CENTS=300` `CANCEL_GIFT_REFUNDED_CENTS=300` `CANCEL_BATCH_RESTORED_CENTS=300` `CANCEL_SETTLEMENT_ROWS=0` `CANCEL_RESPONSE_TOTAL_REFUND_CENTS=300` `R2_GO_TEST_EXIT=0` | 6 个 token 取上述值 | 取消路径走 settlement cap 差额 → `CANCEL_SETTLEMENT_ROWS` 非 0 或 `CANCEL_GIFT_REFUNDED_CENTS` 非 300；批次未恢复 → `CANCEL_BATCH_RESTORED_CENTS` 非 300；测试失败 → `R2_GO_TEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3584.sh r3` | `docs/evidence/3584/R3-mobile-refund-display.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_CASH_ROW=1` `H5_GIFT_ROW=1` `H5_TOTAL_ROW=1` `H5_TOTAL_REFUND_CENTS=660` `H5_REFUND_RECORD_ROWS=2` `H5_NO_MIXED_WECHAT=1` `WEAPP_CASH_ROW=1` `WEAPP_GIFT_ROW=1` `WEAPP_TOTAL_ROW=1` `WEAPP_TOTAL_REFUND_CENTS=660` `WEAPP_REFUND_RECORD_ROWS=2` `WEAPP_NO_MIXED_WECHAT=1` `R3_VITEST_EXIT=0` | 13 个 token 取上述值 | 任一端仍混加现金+乐币为微信行或未分别渲染 → 对应 `*_NO_MIXED_WECHAT`/`*_ROW` 归零；合计非 660 → `*_TOTAL_REFUND_CENTS` 失配；测试失败 → `R3_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3584.sh r4` | `docs/evidence/3584/R4-docs-source-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_REFUND_SPLIT=1` `DOC_API_TOTAL_REFUND=1` `DOC_API_WECHAT_CASH_ONLY=1` `DOC_API_BREAKDOWN_DISTINCTION=1` `DOC_UI_REFUND_SPLIT=1` `DOC_UI_METHOD_LABELS=1` `DOC_OLD_MIXED_TOTAL_REMOVED=1` `SRC_OLD_MIXED_SUM_REMOVED=1` `SRC_OLD_WECHAT_FALLBACK_REMOVED=1` `SRC_SETTLEMENT_TOTAL_REFUND_READ=1` `REFUND_DISPLAY_UTIL=1` `R4_STATIC_EXIT=0` | 12 个 token 取上述值 | 文档缺分账/口径区分标记或旧混合合计句残留；两页残留旧三项求和/旧微信回退/未读取 `settlement.total_refund`；`refundDisplay.js` 缺失或映射不全 → 对应 token 归零且 exit 1 | dev |
| R5 | `bash scripts/verify-3584.sh r5` | `docs/evidence/3584/R5-build-lint-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `BACKEND_TARGETED_REGRESSION_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `MOBILE_REGRESSION_VITEST_EXIT=0` `R5_EXIT=0` | 9 个 token 取上述值 | 任一构建/lint/回归非 0 → 对应 token 非 0；weapp wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT` 非 0；ESLint `no-undef>0` → `MOBILE_ESLINT_UNDEF` 非 0；跑全量套件 → 不允许（由 Gate-Board #2450 承担） | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3584/R1-refund-records-split.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3584/R2-cancel-full-refund.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3584/R3-mobile-refund-display.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3584/R4-docs-source-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3584/R5-build-lint-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `493844080`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| 任务范围 | Issue #3584 正文（Parent/前置 #3578；5 条范围） | `gh issue view 3584`；已确认无 `## Core Update` 正文，但本计划补 `## Core Update` 同步核心文档；正文「清除 allowlist 条目」随 #3578 Rev4 废弃 allowlist 为 N/A |
| 冻结契约 | #3578 Issue 正文 + #3578 Accepted Plan Rev 4（`status:done`，merge `285d94ac8`）；#3578 已收敛的 `docs/cases/*.md`、`docs/spec/api/api.md` §8.11/§8.13、`docs/spec/ui/ui.md` §2.18/§2.19 | 只读 `docs/evidence/3578/plan.md` 与当前文档；本单不重述/不改写冻结业务规则，只对齐订单详情/UI 展示与文档澄清 |
| 业务权威文档 | `docs/cases/membership.md` M-03/M-06；`docs/cases/lease.md` L-06；`docs/cases/settlement-refund-spec-v2.md` P1/P3/P4/Q16/§0；`docs/cases/settlement-accounting-rules.md` §1/§2/§10 | 逐条读取；确认现金净额执行口径、乐币只退超额、展示/账本分列；`settlement.cash_refundable` 落库 net 与订单详情 `settlement.total_refund` 实际退还合计语义 |
| 代码事实 | `backend/handlers/order.go:234-257,670-705`；`frontend-mobile/src/pages/OrderDetail.jsx:770-795,981-982,1045-1058`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:683-696,710-714,753-758`；`backend/handlers/user_settlement.go:436-452`；`backend/models/models.go:302-318` | 读实际源码；行号开工后复核 |
| 端点权威 | `backend/main.go`；`GET /api/orders/:id`、`POST /api/orders/:id/cancel-by-user`、`POST /api/warehouse/orders/:id/staff-cancel` | 运行 `bash scripts/api-endpoint-check.sh --check docs/evidence/3584/plan.md` 应 `UNKNOWN=0` 且 `TOTAL>0`；本单不新增端点 |
| 废弃产物核对 | 旧 guard/allowlist/contract | `git ls-tree -r origin/develop --name-only | grep -iE 'gift-points\|giftguard'` 仅 `docs/evidence/3402/R5-backend-gift-points.txt`；不重建、不引用 |
| 核心文档一致性 | `AGENTS.md` `## Core Documents`；`docs/spec/api/api.md` §6.5；`docs/spec/ui/ui.md` §2.11/§2.18/员工订单详情；`docs/spec/features.md` 退款段 | 读全文对应段；确认需同步 api.md/ui.md（见 Core Update），features.md 无冲突；无 UI 样式禁区新增 |
| 测试夹具/栈 | `backend/handlers/testfixtures`（`SetupTestDB`/`SeedOrderParents`/`SetupWechatPayMock`）；`frontend-mobile/vitest.config.js`、`scripts/page-smoke/mock-platform.js`、`agreement-download-weapp-3427.test.jsx`、`order-detail-refund-staff-3619.test.jsx` | 新测试复用既有 vitest jsdom + fetch/Taro stub 模式；禁止裸连接/DDL/TRUNCATE（`scripts/check-test-fixtures.sh` 合规） |
| 全量 gate | `Gate-Board: #2450`（`gh issue view 2450` → OPEN + `type:batch`） | 行级只跑定向测试/构建/探针，全量套件与 batch gate 由 #2450 承担 |

**端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go`（userOptionalAuth 组注册，`handlers.GetOrder`） | 订单详情：返回 `settlement.total_refund` 与拆分后的 `refund_records` |
| `POST /api/orders/:id/cancel-by-user` | `backend/main.go`（userOptionalAuth 组，`handlers.CancelOrderByCustomer`） | 取消订单全额退乐币独立合法路径（R2 回归） |
| `POST /api/warehouse/orders/:id/staff-cancel` | `backend/main.go`（authRequired 组，`handlers.StaffCancelOrder`） | 员工取消订单全额退乐币独立路径（与顾客取消同 handler 辅助函数；不扩改） |

**差异核对与损坏输入拒绝**

- #3578 Rev 4 已废弃 guard/allowlist/旧 contract；本单不得重建或引用；若 #3578 已合入的 api/ui 文档被后续改动破坏（如分账示例缺失）→ `root_cause: plan_stale` 回 Architect 核实，不猜测；
- `settlement.total_refund` 语义漂移：若 `GetOrder` 返回缺 `total_refund`、用预览毛额公式而非 DB 净现金+预付点+乐币、或前端仍做客户端加法 → R1/R3/R4 FAIL；
- 拆分后 `refund_records` 任一行 `method=wechat_pay` 含 `prepaid`/`gift` 金额，或仅乐币时生成 `wechat_pay` 零金额行，或全零 settlement 生成行 → R1 FAIL；分项 id 不唯一（两行都用 settlement id）→ R1/R3 FAIL；
- 取消路径若被改为走 settlement cap 差额、生成 settlement 行或只退部分乐币 → R2 FAIL；
- 文档 `settlement.total_refund` 仍误写成毛额公式、未区分预览毛额/breakdown 毛额、旧混合句残留、核心文档未更新 → R4 FAIL；两页仍三项求和或未知 method 回退「微信」→ R3/R4 FAIL；
- 证据命令失败、token 缺失或取值不符、provenance 缺失/自检出现 FAIL/ERROR/MISMATCH 结论 → `RESULT: FAIL`；缺 Node 22/Go/依赖 → exit 2 基础设施错误，不得 PASS。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读：未运行 go build/test、npm/vitest/eslint、make、全量 pre-ready，未创建 worktree；所有证据由 `/work` 在 heavy 结点生成。`scripts/verify-3584.sh` 须 `source scripts/verify-lib.sh`、`bash -n` 语法通过、`bash scripts/contract-tokens.sh --plan docs/evidence/3584/plan.md --lint-plan` 在 accept 前/刷新 plan 时通过。
- 盲区：jsdom 只验证 React 组件真实渲染/条件分支/DOM 文本，不模拟微信真机布局；通过 R5 `build:weapp` + wxml 原生 HTML 探针与既有真机流程兜底（本次不新增原生 HTML 控件/样式禁区类）。Go 定向测试只覆盖 `GetOrder`/`CancelOrderByCustomer` 受影响路径与 `refund_records` 组装；全量回归由 `Gate-Board: #2450` 批次 gate 承担。
- 未选模块已逐项登记 `SKIP:CHECK_NOT_SELECTED`（见头部）；`docs/spec/ui/ui.md` 修改不引入 `space-y-*`/分数类/变体类等 weapp 样式禁区表述。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go 测试/构建、移动端 ESLint、vitest 定向回归、h5/weapp 构建与 wxml 探针；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: L
- Basis: 实现/测试/证据文件 >5（order.go、新后端测试、refundDisplay.js、H5/weapp 两页、新移动端测试、verify-3584.sh、api.md、ui.md）+ 5 条 Evidence Contract 行（R1–R5）；无 migration/DDL、无新端点、无外部网络/生产库依赖；#3578 已合入（依赖已满足）；按 rubric「>5 文件或 >4 evidence rows」为 L。
- Confidence: high（基线 `origin/develop` @ `493844080` 已核对；#3578 Rev4 口径与现有文档/代码一致，旧 guard/allowlist 依赖已移除）

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 #3578 已合入与废弃产物 | Architect（引用 #3578 Rev4 D1/D6） | #3578 `status:done`（merge `285d94ac8`）；旧 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`、`backend/tools/giftguard/**` 均废弃且不在 `origin/develop`；Issue 正文「清除 allowlist 条目」为 N/A；本单不重建/引用 | 若开工核对发现旧产物在树或 #3578 口径缺失/漂移 → 按 `root_cause: plan_stale` 走 `escalation_router.sh` 回 Architect；不得在实现中补建旧产物 |
| D-2 字段语义权威 | Architect（引用 #3578 冻结口径） | **target_semantics**：订单详情 `settlement.cash_refundable` = 落库 `settlements.cash_refundable`（实际现金净退款）；`settlement.gift_points_refunded` = 乐币退还面值 Cents（1 点=100 分）；`settlement.total_refund` = `cash_refundable + prepaid_refunded + gift_points_refunded`（结算记录实际退还合计）；`refund_records[].method=wechat_pay` 仅现金；预览/确认接口 `cash_refundable`/`total_refund` 与 `breakdown.total_refund` 保持毛额口径不变；**historical_baseline**：旧混合单行 refund_records/前端三项相加/`退款 · 微信`回退仅作为缺陷现状与负例，不作现行行为 | 任一行混用口径以 target_semantics 为准；若需统一 preview `total_refund` 毛额口径 → 归 #3583/新 Issue，不在本单改 |
| D-3 `refund_records` 分项协议 | Architect（对齐 #3578 api.md §6.5 示例） | 每个 settlement 最多 3 行：cash（`method=s.RefundMethod` 原值，正常 `wechat_pay`，`Amount=CashRefundable`，id=`s.ID`）、prepaid（`method=prepaid`，id=`s.ID+":prepaid"`）、gift（`method=gift_points`，id=`s.ID+":gift"`）；零分项不生成、全零滤除；`breakdown` 保留三键 `cash/prepaid/gift` 且仅本行分项非零（与 #3578 示例 `{"cash":5000,"prepaid":0,"gift":0}` 一致） | 若审计要求 breakdown 仅含本行键或改 method 名 → 回 Architect 更新计划后再实现，不静默改契约 |
| D-4 前端标签与单一映射源 | Architect | H5 与 weapp 共用 `frontend-mobile/src/utils/refundDisplay.js`：`wechat_pay→现金退款（微信）`、`cash_withdrawal→现金退款`、`prepaid→预付点`、`gift_points→乐币退还`、空/未知→退款；退款区固定标签「现金退款」「退回预付点」「乐币退还」「退款合计」，显示条件与合计只读 `settlement.total_refund`，禁止前端金额算术；`refund_records` 不再拼 `退款 · ` 前缀 | 若产品要求不同标签/「乐币」显示单位 → 更新契约文档与 R3 断言后另走 plan 变更，不在实现中私改 |
| D-5 R4 静态结构断言 Owner 豁免 | Architect + Owner 豁免（UI static exemption） | R4 仅做文档/源码模式静态断言（非 UI 交互行）；真实渲染证据由 R3 承担；R4 在 Evidence Types 标注 `static` | 若 R4 被用于声称 UI 交互已测 → E_UI_EVIDENCE 拒绝，必须移回 R3 render |
| D-6 不扩面：PC / Payment 收据 / settlement 计算逻辑 | Architect | 不修改 `frontend-pc/src/pages/OrderDetail.jsx`（无混合求和；后端拆行后自然逐条展示）、`Payment.jsx` 退款收据（已分行且归另一流程）、`ComputeRefundSpec`/`computeSettlement`/`executeRefund`（#3583）、取消订单逻辑本身（仅回归测试）；PC 渠道标签中文化如需要另立 Follow-up | 若审计认为 PC 也必须中文分列 → 另立 Follow-up Issue，本单不阻塞于新增 PC render 栈 |
| D-7 全量 gate 归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向测试/构建/探针，不跑全量 `go test ./...` / `npm run smoke` | 若 #2450 关闭 → 重新确认看板后再 accept/work |
| D-8 毛额/实际口径区分 | Architect（引用 settlement-refund-spec-v2 §0 与 #3578 最终口径） | `settlement.breakdown.total_refund` 与 `GET|POST /api/user/settlements/:orderId*` 预览/确认的 `cash_refundable`/`total_refund` 保持 v2.3 毛额口径（现金毛额 / 现金毛额+乐币面值）；新增的订单详情 `settlement.total_refund` 是记录实际退还合计（DB 净现金 + 预付点 + 乐币）；api.md §6.5 与 ui.md §2.11/§2.18 必须写明两者区别，前端 `退款合计` 只读订单详情 `settlement.total_refund` | 若审计认为订单详情 `settlement.total_refund` 应等于预览毛额 → 与 Issue #3584「`settlement.cash_refundable`（现金净退款）、`total_refund` 字段语义固定」及 #3578 收据实际退款口径冲突，回 Architect/Owner 裁定 |
| D-9 selector 未知标签与模块上限 | Architect | 派生 tags `code:go,code:js,doc,workflow` 均为已知；`WARN:CHECK_CAP` 丢弃项与 `SKIP:CHECK_NOT_SELECTED` 已逐项登记；共读 5 个模块（baseline 3 + enum-validation + import-removal） | 不阻塞；若后续标签变化按 selector 重选并登记 |
| D-10 证据合同 | Architect | 5 条合同行一一映射矩阵 R1–R5；产物仅 `docs/evidence/3584/R*.txt`，不落 `tmp/`；runner 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3584` 收尾；evidence.json 在 fix commit 后干净树生成并包含 `checks_applied` 5 模块 | 缺行/缺负例/产物落 tmp → P12/P6 FAIL，不得 accept |

## Out of Scope

- 不实施 #3582（乐币抵扣口径收口：cap 基数、类型/整点入口、前端乐币入口、`api.md`/`features.md` 乐币基数冲突修订）与 #3583（结算 fail-closed 与 1.85 混账修复）范围；不修改 `ComputeRefundSpec`、`computeSettlement` 的 `specErr` 处理、`executeRefund` 或预览/确认接口 `cash_refundable`/`total_refund` 毛额公式。
- 不重建、不修改 #3578 Rev4 已废弃的 `docs/cases/gift-points-contract.md`、`scripts/gift-points-guard.sh`、`scripts/gift-points-guard-allowlist.txt`、`backend/tools/giftguard/**`；不修改 #3578 已收敛的 `docs/cases/*.md`、`docs/spec/features.md`、`docs/spec/api/api.md` §8.11/§8.13 与 `docs/spec/ui/ui.md` §2.18 预览公式/§2.19 既有冻结业务规则。
- 不修改 PC `frontend-pc/src/pages/OrderDetail.jsx` 布局/标签（无现金+乐币混算；后端拆行后其逐条展示 refund_records）；不修改 `frontend-mobile/src/pages/Payment.jsx` / `pages-weapp/payment/Payment.jsx` 退款收据展示（已分开列示且非混加「退款·微信」）；如 PC 中文渠道标签或 Payment 收据「退款合计」需调整，另立 Follow-up Issue。
- 不改取消订单/员工取消/预约超时取消的后端业务逻辑（`refundOrderPoints` 全额退点保持；仅新增回归测试验证）。
- 不新增/修改数据库模型、迁移、DDL、DML；不清理 `prepaid_points`/`prepaid_points_max`；不新增 API 端点；不改 `order_refund_records` 表/写入语义；`gift_points` 仅作为 `refund_records[].method` 的 API 枚举值，不进 DB 模型枚举。
- 不引入真实微信支付/网络调用；不跑全量 `go test ./...` / `npm run smoke`（由 Gate-Board #2450 承担）；不执行预生产/生产部署与真机验收。
- 不修改 `docs/cases/h5-weapp-differences.md`（H5 与 weapp 通过共享 `refundDisplay.js` 保持同标签同展示语义，不引入新差异；若实现中发现既有未登记差异，先更新该文档并回 Architect）。

## Replay Availability

- 全部证据仓库内可复跑：R1/R2 为 `backend/handlers/order_refund_split_3584_test.go` 的 Go 定向 handler 测试（`testfixtures.SetupTestDB` + `httptest`，不依赖真实账号/外部网络）；R3 为 `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx` 的 vitest jsdom 真实 `render(` 断言（fetch/Taro stub 内联夹具）；R4 为仓库内文档/源码静态断言（grep，不依赖已废弃 guard/allowlist）；R5 为 Node 22 + Go 构建/定向回归/ESLint/vitest/H5/weapp 构建与 wxml 探针。不引用 session/`.rpt`/`.dat`/aiaudit，无需 Seafile，不触碰开发/预生产数据库。
- 产物均为文本（每个 < 1 MiB），首行 provenance，末行 `RESULT: PASS/FAIL`；`evidence.json` 的 `checks_applied` 写入本计划所读 selector 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`enum-validation.md`、`import-removal.md`）。

### Files（变更文件清单）

实现与测试：

- `backend/handlers/order.go`
- `backend/handlers/order_refund_split_3584_test.go`
- `frontend-mobile/src/utils/refundDisplay.js`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`
- `scripts/verify-3584.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

证据与簿记：

- `docs/evidence/3584/plan.md`
- `docs/evidence/3584/R1-refund-records-split.txt`
- `docs/evidence/3584/R2-cancel-full-refund.txt`
- `docs/evidence/3584/R3-mobile-refund-display.txt`
- `docs/evidence/3584/R4-docs-source-static.txt`
- `docs/evidence/3584/R5-build-lint-regression.txt`
- `docs/evidence/3584/evidence.json`
- `docs/evidence/3584/pre-ready-3584.json`

## 依赖

- #3578

*Model: DeepSeek V4.1 Flash 1214*

