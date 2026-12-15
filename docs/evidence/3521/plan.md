## Accepted Plan (Rev 1)

Issue: #3521 — 【bug】下单时使用乐币付款，显示付款完成。实际订单还是待付款的状态。乐币也没有减少。
Checks-Index: v1

Tags: bug, backend, frontend, mobile, migration

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug" --files "backend/handlers/wechatpay_prepay.go,backend/handlers/wechatpay_callback.go,backend/models/models.go,backend/database/migrations/20261215001_order_payment_records_gift_points_used.up.sql,frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,docs/spec/api/api.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：状态标签不是任务特征标签；已在 `## Decision Lock` 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=…`：未选中模块按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`docs/spec/api/api.md` 属核心文档；本单补齐已实现契约的缺失说明，不改变既有规则口径，仍保留 `## Core Update` 章节）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：仅新增 `order_payment_records.gift_points_used` 一列 + 成对 up/down + `defaultMigrationArtifacts` 登记，无数据替换迁移）、
>   `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：M1 成对迁移 / M2 启动执行 / M3 `modelsToValidate` 已有 `OrderPaymentRecord` / M4 测试夹具模板重放迁移链）、
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不新增控件/标签/样式，只改支付按钮点击后的分支；可达性由 R5/R6 的 `render(` + `fireEvent.click` 承担）、
>   `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：仅复用既有 `t(...)` 标注支付方式，无新硬编码可见长文案）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：`POST /api/pay/prepay` 请求字段不变，`gift_used` 语义按既有契约补齐零现金分支）、
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：未新增页面/路由；渲染验证见 R5/R6）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非报表/数据链路任务）。
> - `frontend-diag` 已执行：Issue 无 JS 运行时异常报错（无报错截图/日志）；故障落在 0 元分支与支付记录字段持久化，判据由 Go 服务测试 + jsdom 渲染行为直接判定（见 `## Bug Reflection Matrix`）。
> - 本轮未执行 `go build/test` / `npm` / `pre-ready` / 未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`develop` @ `9ed00b7ad`）

| # | 事实 | 证据（可复现位置） |
|---|------|--------------------|
| 1 | weapp 支付页 `cashAmount <= 0` 且无优惠码时，不调用 `/pay/prepay`，直接 toast「支付成功」并跳成功页 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:534-565`（条件仅 `appliedCoupon \|\| (membership && pSessionId)`，否则 `:562-564`） |
| 2 | H5 支付页同样在 `payAmount <= 0` 且无优惠码时直接 `dialog.alert("支付成功")` + `afterPaySuccess`，不调用 prepay | `frontend-mobile/src/pages/Payment.jsx:446-475`（`:448` 仅 `if (appliedCoupon)` 才调 prepay；`:472-474` 直接成功） |
| 3 | 乐币抵扣后现金差额可降至 0（`pay_ratio` 可配置上限 1.0，或抵扣额等于本单应付），按钮文案即「确认支付 ¥0（使用点数）」 | `backend/handlers/gift_policies.go:148`（`pay_ratio_max` 默认 1.0）；`frontend-mobile/src/pages/Payment.jsx:378-388`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:795-796` |
| 4 | 后端零元分支只允许「有优惠码」为 0，纯乐币 0 元被 `40002 支付金额必须大于 0` 拒绝 | `backend/handlers/wechatpay_prepay.go:367-372`（`baseAmount == 0 && couponApplied == ""`） |
| 5 | prepay 把 `gift_used` 写入 `order_payment_records.raw_response`，没有独立列 | `backend/handlers/wechatpay_prepay.go:186-190` |
| 6 | 真实微信回调 `processPaymentCallback` 用回调 JSON **覆盖** `raw_response` | `backend/handlers/wechatpay_callback.go:215-231`（`:222 record.RawResponse = &rawStr`） |
| 7 | `deductPointsFromRecord` 只从 `raw_response` 读 `gift_used`；回调覆盖后值为 0 → 乐币永不扣减、订单 `gift_points_used` 不写 | `backend/handlers/wechatpay_callback.go:483-529`（`:484-496`）；`wechatpay_callback.go:290-292`（先扣点再按 order_type 生效） |
| 8 | 与 #1664 / #1802 同族：`session_id` / `days` 因 RawResponse 被覆盖已分别迁到独立列，`gift_used` 遗漏 | `backend/models/models.go:431`（SessionID）、`:445`（Days）；`backend/handlers/registration_session_test.go:530-560`；`backend/handlers/renewal_1802_test.go:18-25` |
| 9 | prepay 对 `repair_service` / `loss` 用服务端报价覆盖 `baseAmount` 时未扣除乐币，存在「现金全额 + 乐币重复」风险 | `backend/handlers/wechatpay_prepay.go:260-285`、`:307-317`（`baseAmount = amount/shortfall`） |
| 10 | prepay 未校验 `gift_used` 上限/余额/订单应付一致性；`gift_used` 负值未拒绝 | `backend/handlers/wechatpay_prepay.go:23-34`、`:186-190`；`#3397/#3419` plan 明确将扣减侧校验另立 Issue |
| 11 | 零元已支付路径（优惠码 waive）在 `baseAmount == 0` 分支同步 `status=paid` + `applySideEffects`，不调微信 | `backend/handlers/wechatpay_prepay.go:374-408` |
| 12 | 支付明细来源：`loadRentPayment` 等 loader 已是 `/pay/calculate` 的服务端金额权威 | `backend/handlers/payment_calculate.go:142-185`、`:191-230`、`:232-284`、`:286-332`、`:376-420`、`:436-460` |
| 13 | 乐币余额权威 = 未过期批次 `SUM(remaining_cents)`；扣减为 FIFO 且幂等留痕 | `backend/services/point_batches.go:373-387`、`:153-198` |
| 14 | `applySideEffects` 对 `rent` 会写 `orders.status=paid`、`cash_paid=record.Amount`、写订单日志、改乐器库存 | `backend/handlers/wechatpay_callback.go:294-326` |
| 15 | 数据库迁移工件必须在 `defaultMigrationArtifacts` 登记；`OrderPaymentRecord` 已在 `modelsToValidate` | `backend/database/db.go:411-460`（工件清单）、`:425`（`OrderPaymentRecord` 定义）与模型清单 `modelsToValidate` |
| 16 | 测试夹具模板按迁移链重放（新增迁移会进入测试 PG schema），handlers 测试须经 `testfixtures.SetupTestDB` | `backend/handlers/testfixtures/template.go:241`、`:280-320`；`AGENTS.md` 测试夹具契约 |
| 17 | `POST /api/wechatpay/notify` 与 `POST /api/pay/prepay` 已注册，契约路径无需新增端点 | `backend/main.go:202`、`:792`；`bash scripts/api-endpoint-check.sh --extract` 输出 `POST /api/pay/prepay`、`POST /api/wechatpay/notify` |
| 18 | 订单详情支付方式码表只含 `jsapi/native/waived/mock`；新增零现金属性需映射展示名 | `frontend-mobile/src/utils/format.js:63-75` |
| 19 | `/pay/calculate` 的 `wallet.max_gift_amount` 分契约与支付页 `min(promo_points, max_gift_amount)` 已在前序 Issue 收敛 | `backend/handlers/payment_calculate.go:104-107`；`frontend-mobile/src/pages/Payment.jsx:181-200`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:224-236` |
| 20 | `docs/spec/api/api.md` §8.11.2 只写「抵扣后仅支付现金差额」，未说明纯乐币 0 现金、服务端金额校验与独立列持久化；`docs/cases/cases.md` 第 4 步写 0 元也应调用 prepay，与现状矛盾 | `docs/spec/api/api.md:5480-5525`；`docs/cases/cases.md:758-772` |

## 根因与可达性（这缺陷为什么真实存在）

| 现象 | 可达路径 | 根因 |
|------|----------|------|
| 显示「付款完成/支付成功」，订单仍 `reserved`/未支付 | 支付页选择乐币使 `cashAmount = 0`（`pay_ratio` 可配置为 1.0 或抵扣额覆盖应付）→ 点击支付 → H5 `:472` / weapp `:562` 直接弹成功并跳 `/success` | 前端 0 元分支只把优惠码视为需记账，纯乐币 0 元被当成「无需支付」短路，既没建支付记录也没触发 `applySideEffects`；后端 prepay 亦拒绝纯乐币 0 元 |
| 乐币没有减少（部分抵扣同样中招） | 任意 `gift_used > 0` 的真实微信支付：prepay 写 `raw_response` → 回调把 `raw_response` 覆盖成回调 JSON → `deductPointsFromRecord` 读到 0 | `gift_used` 没有独立持久化列，重蹈 #1664 `session_id` / #1802 `days` 旧辙 |
| （附带风险）repair/loss 用乐币时可能现金全额 + 乐币双扣 | `req.OrderType=repair/loss` 且 `gift_used > 0` → prepay `:260-285/:307-317` 覆盖 `baseAmount` 为全额，前端 `amount` 是差额也没用 | 服务端重算金额后未减去 `gift_used` |

- 上游前置条件：支付页从订单详情/我的租赁「去支付」进入（`frontend-mobile/src/pages/OrderDetail.jsx:221`；`frontend-mobile/src/pages/MyLeases.jsx:271`），常规点击可达；无需外部依赖。
- 判据可假性：R1/R2/R5/R6 均内置修前形态负例（不调 prepay / 只读 RawResponse），修复前必须失败、修复后必须通过。

## 变更设计（实现前锁定）

### D1 新列 `order_payment_records.gift_points_used`（迁移 + 模型 + 工件登记）

1. 新建成对迁移：
   - `backend/database/migrations/20261215001_order_payment_records_gift_points_used.up.sql`：
     `ALTER TABLE order_payment_records ADD COLUMN IF NOT EXISTS gift_points_used BIGINT NOT NULL DEFAULT 0;`
     并 `COMMENT ON COLUMN` 写明单位为分（cents）、`#3521`。
   - `...down.sql`：`ALTER TABLE order_payment_records DROP COLUMN IF EXISTS gift_points_used;`
2. `backend/models/models.go` 的 `OrderPaymentRecord` 增加：
   `GiftPointsUsed Cents gorm:"type:bigint;not null;default:0" json:"gift_points_used"`。
3. `backend/database/db.go` 的 `defaultMigrationArtifacts` 增加：
   `{20261215001, "order_payment_records", "gift_points_used", "支付记录乐币抵扣列（#3521）"}`。
   `OrderPaymentRecord` 已在 `modelsToValidate`，无需重复添加。

### D2 后端 `POST /api/pay/prepay`：乐币校验 + 纯乐币 0 元记账

文件：`backend/handlers/wechatpay_prepay.go`

1. 入口校验：`giftUsedCents := models.FromYuan(req.GiftUsed)`；`req.GiftUsed < 0` → `40002`（文案：「乐币抵扣金额不合法」）；`gift_used > 0` 且带 `coupon_code` → `40002`「优惠码与乐币不可同时使用」；`membership` 不接受乐币（`gift_used > 0` → `40002`）。
2. 新增服务端应付额解析函数 `resolvePrepayGrossCents(db, userID, tenantID, orderType, orderID)`（同包内部函数），复用 `/pay/calculate` 的既有 loader，避免第二份金额口径：
   - `rent` → `loadRentPayment` 的 `Resp.Amount`（已含押金/物流，且发生在 deposit_tier 更新之后）；
   - `repair` → `repair_requests.type='service'` 走 `loadRepairServicePayment`，否则走 `loadRepairPayment(req.Type='repair')`；
   - `damage` → `loadDamagePayment`；`renewal` → `loadRenewalPayment`；`payment_shortfall` → `loadShortfallPayment`；
   - `loss` → 现有 pending loss 记录合计（与 prepay `:307-317` 同查询）；`membership` 返回不支持。
   返回 `grossCents > 0`，否则 `40002`「无法计算订单应付金额，请返回上一页重试」。
3. 当 `giftUsedCents > 0`：
   - 取本地用户（`database.IdentityCtx` + `iam_sub = userID`）；查不到 → `40002`「用户信息不存在，请重新登录」。
   - 校验 `models.FromYuan(req.Amount) + giftUsedCents == grossCents` 且 `giftUsedCents <= grossCents`，否则 `40002`「支付金额与订单金额不一致，请返回支付页刷新后重试」。
   - 校验余额：`balance, _ := services.GetUserPointsBalance(db, localUser.ID)`；`giftUsedCents > balance` → `40002`「乐币余额不足」。
   - 校验抵扣比例上限：`ratio := resolveGiftPayRatio(db, levelIDOrZero(localUser.MembershipLevelID), tenantID, "")`；`maxGift := models.Cents(math.Floor(float64(grossCents) * ratio))`；`giftUsedCents > maxGift` → `40002`「乐币抵扣超出本单上限」；`ratio == 0` 时任何 `giftUsedCents > 0` 被拒。
   - 通过后 `baseAmount = grossCents - giftUsedCents`（覆盖 repair/loss 原先忽略乐币的 `baseAmount`）；写 `record.GiftPointsUsed = giftUsedCents`（同时保留 `raw_response` 的 `gift_used` 审计副本，仅为兼容旧读取方）。
4. 零金额门禁与 0 元分支：
   - `:369` 条件改为 `baseAmount < 0 || (baseAmount == 0 && couponApplied == "" && giftUsedCents <= 0)`；
   - `baseAmount == 0` 分支：`record.Status = "paid"`；`record.Method` 在 `giftUsedCents > 0 && couponApplied == ""` 时为 `"points"`，否则保持 `"waived"`；`record.GiftPointsUsed` 已设；同事务 `tx.Create(&record)` + `applySideEffects`（由 `deductPointsFromRecord` 扣 FIFO 批次并回写 `orders.gift_points_used`，rent 分支同时置 `orders.status=paid`、`cash_paid=0`）→ 返回 `20000`（无 `prepay_id`/`code_url`，前端 0 元分支据此成功）。
   - 现金 > 0 的乐币支付：`record.Amount = baseAmount`（现金差额），`record.GiftPointsUsed` 落独立列；微信回调后由 D3 扣点。

### D3 后端回调扣点：优先读独立列，兼容旧记录

文件：`backend/handlers/wechatpay_callback.go`（`deductPointsFromRecord`）

- `giftUsedCents := int64(record.GiftPointsUsed)`；仅当 `giftUsedCents <= 0` 时回退解析 `record.RawResponse` 的 `gift_used`（兼容修复前已落库的旧记录与既有 #2279 夹具）。
- 其余逻辑不变：更新 `orders.gift_points_used`、`services.ConsumePointsFIFO(tx, localUserID, ...)`、写 `points_transactions(type=gift_used)`；因为 `GiftPointsUsed` 独立列不受 `processPaymentCallback` 覆盖 `RawResponse` 影响，真实回调与零元分支都能只扣一次；`processPaymentCallback` 对 `status=="paid"` 的幂等直接返回保持。
- 不改回调签名验证、不改 `applySideEffectsAndRecord` 失败语义、不新增重试任务。

### D4 前端零现金乐币分支必须调用 prepay（H5 + weapp）

1. `frontend-mobile/src/pages/Payment.jsx`（`doPay` 零元分支）：
   - 条件由 `if (appliedCoupon)` 扩展为 `if (appliedCoupon || giftUsed > 0)`；
   - 调用 `POST /api/pay/prepay` 时：`amount: (appliedCoupon ? amountCents : payAmount) / 100`（纯乐币 0 元传 0），`gift_used: appliedCoupon ? 0 : giftUsed`，`coupon_code` 仅 appliedCoupon 时发送；
   - `result.code === 20000` → toast 支付成功 + `afterPaySuccess(pId)`；非 20000 → 弹错误（`resolveErrorMessage`），不跳成功页；无优惠码/无乐币的 0 元保持既有行为（damage 无需支付）。
2. `frontend-mobile/src/pages-weapp/payment/Payment.jsx`（`handlePay` 零元分支）：
   - 条件扩展为 `if (appliedCoupon || giftUsed > 0 || (pType === 'membership' && pSessionId))`；
   - 走 `doPrepay()`（其内部已按 `gift_used`/`amount` 组装 0 元请求体）；`20000` → 既有成功/toast/`afterPaySuccess`；非 20000/异常 → 复位 `isPaying` 并显式报错，不跳成功页。
3. `frontend-mobile/src/utils/format.js`：`PAY_METHOD_LABEL` 增加 `points: t('乐币抵扣')`，避免订单详情展示 raw `points`。

### D5 文档口径同步

- `docs/spec/api/api.md` §8.11.2：补充「乐币零现金支付」：`POST /api/pay/prepay` 接受 `amount=0` + `gift_used>0`（与优惠码互斥），服务端按订单应付额校验 `amount+gift_used`，并校验余额/比例上限；成功返回 `20000`（仅 `out_trade_no`，无 `prepay_id`/`code_url`），同步记账 `status=paid`、`method=points` 并扣减 FIFO 乐币；`order_payment_records.gift_points_used`（分）为回调覆盖 `raw_response` 后的扣点权威列；错误码 `40002` 场景列出余额不足/超上限/金额不一致/优惠码与乐币同用。
- `docs/cases/cases.md` 支付页第 3/4 步：写明「乐币抵扣后现金差额 ≤ 0 仍调用 prepay（纯乐币 0 元同样记账扣币）」；保持「优惠码与乐币互斥」既有规则。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（核心文档） | §8.11.2 只写「抵扣后仅支付现金差额」，未说明 0 元纯乐币、服务端金额校验、独立列持久化与 `method=points` | 按 D5 增补 `POST /api/pay/prepay` 的零现金乐币语义、校验规则与错误码、`order_payment_records.gift_points_used` 权威列说明 | 核心 API 契约必须与修复后的服务端行为一致；#3397/#3419 已把「扣减侧校验」留待后续，本单落地时必须同步契约 |
| `docs/cases/cases.md` | 第 4 步写「现金差额 ≤ 0 调用 prepay」，但实现（H5/weapp）在纯乐币场景跳过 prepay | 明确纯乐币 0 元也调用 `POST /api/pay/prepay` 由服务端记账扣币，失败时不跳成功页 | 用例是支付流程验收口径，消除「用例说调用、代码却直接成功」的矛盾 |

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 选择乐币支付后页面显示「付款完成/支付成功」并跳成功页，但订单详情仍为未支付（`reserved`），乐币余额未减少 |
| trigger | 支付页填写乐币 → `cashAmount` 降至 0（`pay_ratio` 可配 1.0）→ 点击支付 → H5 `Payment.jsx:472` / weapp `Payment.jsx:562` 直接 toast 成功；或任意部分乐币支付经真实微信回调覆盖 `raw_response` |
| root cause | ① 前端 0 元分支只认 `appliedCoupon`，纯乐币被当「无需支付」短路，未调 `POST /api/pay/prepay`；② 后端目标 0 元分支拒绝纯乐币（`baseAmount == 0 && couponApplied == ""`）；③ `gift_used` 只存可被回调覆盖的 `raw_response`，`deductPointsFromRecord` 读不到 → 不扣币、不写 `orders.gift_points_used` |
| test blind spot | 既有 #2279/#1947 测试直接调 `applySideEffects` 并手工留 `raw_response={"gift_used":...}`，绕过 `processPaymentCallback` 覆盖步骤；page-smoke 无乐币 0 元支付、无 `prepay` 调用断言；构建/单测全绿 |
| same-class paths | #1664 `session_id`、#1802 `days` 已因回调覆盖 RawResponse 迁独立列；`deductPointsFromRecord` 是唯一扣点入口（零元分支 + 真实回调 + 调度器 `processPendingRecord` 共用）；repair/loss `baseAmount` 服务端重算也未减乐币 |
| fix layer | 后端：新列+迁移/工件+prepay 校验与 0 元记账+回调优先读列；前端：H5/weapp 0 元乐币分支调 prepay、展示码映射；文档契约同步 |
| red-green | 红：R1 删 0 元乐币放行 / R2 只从 RawResponse 读 gift_used / R5/R6 复刻旧短路分支，均必须失败；绿：同一夹具修复后 token 全为 1 |
| prevention | 新列独立于回调审计字段（不再往 RawResponse 塞业务状态）；prepay 统一服务端应付额校验；handler 测试走真实 `processPaymentCallback` 入口；page-smoke 断言 `prepay` 请求体与失败不跳转；文档契约写明 |
| blast radius | `POST /api/pay/prepay` 仅新增 `gift_used>0` 路径校验；`gift_used=0` 的优惠码/普通支付行为逐字不变；现有 `RawResponse` 旧记录保留回退读取 |
| semantics authority | **target_semantics**：乐币抵扣后 0 现金仍必须由服务端记账（订单 `paid`、乐币 FIFO 扣减）；**historical_baseline** 仅指当前错误的短路/覆盖行为，仅用于负例自证伪 |
| observability | 既有 `order_logs`「已支付」、`points_transactions(type=gift_used)`、`point_batch_consumptions` 留痕可作为对账信号；本单不新增埋点 |
| rollback | 回滚 = 还原 prepay/回调/前端分支 + 保留新列（默认 0，向后兼容）或执行 down migration；不影响既有支付记录 |
| follow-ups | 历史已受影响订单的乐币补扣与状态修复（存量数据人工核对）不在本单自动处理；若需批量修复另立 Issue |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 纯乐币 0 元支付：prepay 记账 `paid` + 订单 paid + 乐币 FIFO 扣减 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/payment_gift_3521_test.go` | `POST /api/pay/prepay`（测试内 `router.POST` 装配；`cd backend && go test ./handlers -run '^TestPrepayGiftZeroCash_3521$' -count=1`） | rent 订单 gross=10000 分、pay_ratio=1.0、乐币批次余额 10000 分；请求 `amount=0, gift_used=100` | Go 后端 + 测试 PG | HTTP 200 / code=20000；payment record `status=paid, method=points, amount=0, gift_points_used=10000`；order `status=paid, cash_paid=0, gift_points_used=10000`；批次 `remaining_cents=0`；`gift_used` 交易恰 1 条 | `docs/evidence/3521/R1-zero-cash-gift.txt` |
| R2 真实回调路径保留乐币抵扣（部分抵扣） | `backend/handlers/wechatpay_callback.go`、`backend/handlers/payment_gift_3521_test.go` | `POST /api/pay/prepay` + `processPaymentCallback`（`cd backend && go test ./handlers -run '^TestGiftCallbackPersist_3521$' -count=1`） | rent 订单 gross=10000 分、gift_used=3000 分、amount=70 元；prepay 建 pending 记录后触发真实 `processPaymentCallback`（覆盖 `raw_response`） | Go 后端 + 测试 PG | 回调后 record `status=paid` 且 `gift_points_used=3000`；order `status=paid, cash_paid=7000, gift_points_used=3000`；批次余额减 3000 分；`gift_used` 交易恰 1 条；重复回调不再扣 | `docs/evidence/3521/R2-callback-gift.txt` |
| R3 乐币请求服务端校验：余额/比例上限/金额一致性/优惠码互斥 | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/payment_gift_3521_test.go` | `POST /api/pay/prepay`（`cd backend && go test ./handlers -run '^TestPrepayGiftValidation_3521$' -count=1`） | 4 组非法输入：余额不足、gift 超 ratio 上限、`amount+gift != gross`、`coupon_code`+`gift_used` 同用；另含边界合法值 | Go 后端 + 测试 PG | 4 组均 40002、响应 message 为对应中文错误；每组均无 `order_payment_records` 新增（`count` 前后相等）；合法边界返回 20000 | `docs/evidence/3521/R3-gift-validation.txt` |
| R4 迁移工件与模型列登记 | `backend/models/models.go`、`backend/database/db.go`、`backend/database/migrations/20261215001_order_payment_records_gift_points_used.up.sql`、`...down.sql` | `cd backend && go test ./handlers -run '^TestPaymentGiftMigrationArtifact_3521$' -count=1` | 迁移 20261215001 成对 up/down 存在；`defaultMigrationArtifacts` 登记 `order_payment_records.gift_points_used`；模型字段可建列 | Go 后端 + 测试夹具 | `database.MigrationArtifactRegisteredForTest(20261215001,"order_payment_records","gift_points_used")==true`；`OrderPaymentRecord` 可读写该列；成对迁移文件均存在且非空 | `docs/evidence/3521/R4-migration-artifact.txt` |
| R5 H5 支付页纯乐币 0 元分支调用 prepay 并仅在成功后跳转 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx` | `bash scripts/verify-3521.sh r5`（单文件 `vitest run -t '^R5 '`；`render(` + `fireEvent.click` + `MemoryRouter`/路由探针） | `/pay/calculate` 返回 `amount=10000, wallet={promo_points:10000,max_gift_amount:10000,max_gift_ratio:1}`；输入乐币 100；分别 mock prepay 20000 与 40002；含旧短路组件负例 | H5（jsdom 渲染真实 `Payment.jsx`） | 点击后发出 `POST /api/pay/prepay` 且 body `{amount:0,gift_used:100}`；20000 才跳 `/success?order_id=…`；40002 不跳转并提示错误；旧短路负例不调 prepay → 负例判据为 1 | `docs/evidence/3521/R5-h5-zero-gift.txt` |
| R6 weapp 支付页纯乐币 0 元分支调用 prepay 并仅在成功后跳转 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx` | `bash scripts/verify-3521.sh r6`（单文件 `vitest run -t '^R6 '`；`render(` + `fireEvent.click` + Taro stub 断言） | 同 R5 的 calculate 桩；weapp 页面输入乐币 100；mock prepay 20000 / 40002；含旧短路负例 | weapp（jsdom + Taro shim） | 点击后 `apiFetch` 命中 `/pay/prepay` 且 body 含 `amount:0,gift_used:100`；20000 后调用 `Taro.redirectTo` 到成功页；40002 不跳转并提示；旧短路负例无 prepay 调用 | `docs/evidence/3521/R6-weapp-zero-gift.txt` |
| R7 改动前端源文件 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/utils/format.js`、`frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx` | `bash scripts/verify-3521.sh r7`（Node 22 `npx eslint` 逐文件） | 修后工作树 | H5 + weapp 源码 | `P3521_ESLINT_EXIT=0`、`P3521_ESLINT_NO_UNDEF=0`、`P3521_ESLINT_FILES=4` | `docs/evidence/3521/R7-eslint.txt` |
| R8 page-smoke 全量回归通过 | `frontend-mobile/scripts/page-smoke/` | `bash scripts/verify-3521.sh r8`（`npm run smoke`，Node 22） | 修后工作树（含本单新增用例与既有支付用例） | H5 + weapp（jsdom 全量） | `P3521_SMOKE_EXIT=0`、`P3521_SMOKE_FAILED=0`、`P3521_SMOKE_PASSED_POSITIVE=1` | `docs/evidence/3521/R8-smoke.txt` |
| R9 H5 生产构建通过 | `frontend-mobile/src/pages/Payment.jsx` 等 | `bash scripts/verify-3521.sh r9`（Node 22 `npm run build`） | 修后工作树 | H5（Vite 生产构建） | `P3521_H5_BUILD_EXIT=0`、`P3521_H5_BUILD_BUNDLE=1` | `docs/evidence/3521/R9-h5-build.txt` |
| R10 weapp 生产构建通过 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 等 | `bash scripts/verify-3521.sh r10`（Node 22 `npm run build:weapp`；跑后清理/不提交 `dist-weapp`） | 修后工作树 | weapp（Taro 构建） | `P3521_WEAPP_BUILD_EXIT=0`、`P3521_WEAPP_BUILD_DIST=1` | `docs/evidence/3521/R10-weapp-build.txt` |
| R11 核心 API 契约与用例文档同步（`evidence_type: static`） | `docs/spec/api/api.md`、`docs/cases/cases.md` | `bash scripts/verify-3521.sh r11`（`grep -c` 计数） | 修后工作树 | 文档 | `P3521_DOC_API_ZERO_GIFT=1`、`P3521_DOC_API_GIFT_COLUMN=1`、`P3521_DOC_CASES_PREPAY=1`、`P3521_DOC_METHOD_POINTS=1` | `docs/evidence/3521/R11-docs.txt` |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向测试（真实 handler + 测试 PG） |
| R2 | command | Go 定向测试（真实 `processPaymentCallback` 路径 + 测试 PG） |
| R3 | command | Go 定向测试（prepay 校验与零记录断言） |
| R4 | command | Go 定向测试（迁移工件/模型列登记） |
| R5 | render | jsdom `render(` + `fireEvent.click` + 路由探针（真实 H5 页面） |
| R6 | render | jsdom `render(` + `fireEvent.click` + Taro stub（真实 weapp 页面） |
| R7 | command | ESLint 退出码 + `no-undef` 计数 |
| R8 | batch | 全量 page-smoke 回归（`npm run smoke`） |
| R9 | command | Vite 生产构建退出码 + 产物存在 |
| R10 | command | Taro weapp 构建退出码 + 产物存在 |
| R11 | static | 文档 `grep -c` 计数（UI static exemption 不适用，纯契约文档） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | tenant/org/user/乐器/rent order（pricing_breakdown total_amount=10000 分、deposit=0、shipping=0）；PointBatch 10000 分；gift_policies level0 pay_ratio=1.0；customer claims | `POST /api/pay/prepay` `{order_id, order_type:"rent", amount:0, gift_used:100}` | `docs/evidence/3521/R1-zero-cash-gift.txt`（文本，go test -v stdout） | 见 Assertions R1 | 删掉 `giftUsedCents>0` 的零元放行 → 返回 40002 / 无 `paid` 记录 / 无扣点，`P3521_ZERO_GIFT_OK 变为 0`；`deductPointsFromRecord` 不扣批次 → `P3521_ZERO_GIFT_POINTS_DEDUCTED 变为 0` |
| R2 | 同 R1 订单但 gross=10000 分、pay_ratio=0.3；PointBatch 5000 分；prepay `{amount:70, gift_used:30}` 建 pending 记录；随后调用真实 `processPaymentCallback` 回调金额 7000 分 | `POST /api/pay/prepay` → `processPaymentCallback(httptest context, CallbackResult{Amount:7000,Success:true})` | `docs/evidence/3521/R2-callback-gift.txt`（文本，go test -v stdout） | 见 Assertions R2 | 回调前把 `record.RawResponse` 覆盖成回调 JSON 且仅从 RawResponse 读 gift → 扣 0，`P3521_CALLBACK_GIFT_DEDUCTED 变为 0`；重复回调再扣 → 交易数 != 1，`P3521_CALLBACK_GIFT_ONCE 变为 0` |
| R3 | 同 R1 用户/订单，PointBatch 5000 分、ratio=0.3；4 个请求分别：gift=60（超余额）、gift=40（超 ratio 3000 分上限）、gift=30 但 amount=0（金额不一致，gross=10000）、gift=30 + coupon_code=VALID；另有合法 gift=30+amount=70 | `POST /api/pay/prepay`（同一 router） | `docs/evidence/3521/R3-gift-validation.txt`（文本，go test -v stdout） | 见 Assertions R3 | 去掉任一校验 → 对应非法请求 20000/产生 payment record，`P3521_GIFT_VALIDATION_CASES` 降为 3 或 `P3521_GIFT_VALIDATION_NO_RECORD 变为 0` |
| R4 | 修后工作树；`database.MigrationArtifactRegisteredForTest` / `defaultMigrationArtifacts` / models 反射/字段检查 | `cd backend && go test ./handlers -run '^TestPaymentGiftMigrationArtifact_3521$' -count=1` | `docs/evidence/3521/R4-migration-artifact.txt`（文本，go test -v stdout） | 见 Assertions R4 | 不登记工件 → `P3521_MIGRATION_ARTIFACT 变为 0`；删 up/down 任一文件 → `P3521_MIGRATION_PAIR 变为 0`；模型漏字段 → `P3521_MODEL_COLUMN 变为 0` |
| R5 | fetch 桩 `/pay/calculate` 返回 rent amount=10000 分、wallet={promo_points:10000,max_gift_amount:10000,max_gift_ratio:1.0}；用户输入乐币 100；`/pay/prepay` 桩 20000/40002 各一例；内联旧短路负例组件 | `render(<MemoryRouter initialEntries={['/payment?type=rent&id=<uuid>']}><Routes><Route path="/payment" element={<Payment/>}/><Route path="*" element={<Probe/>}/></Routes></MemoryRouter>)` + `fireEvent.click(screen.getByRole('button', {name:/确认支付 ¥0/}))` | `docs/evidence/3521/R5-h5-zero-gift.txt`（文本，vitest stdout 回放） | 见 Assertions R5 | 恢复旧短路（0 元不调 prepay）→ `P3521_H5_NO_FALSE_SUCCESS 变为 0` / `P3521_H5_PREPAY_GIFT_OK 变为 0`；40002 仍跳转 → `P3521_H5_ERROR_BLOCKED 变为 0` |
| R6 | 同 R5 的 fetch 桩 + weapp Taro stub；内联旧短路负例组件 | `render(<MemoryRouter ...><Route path="/payment" element={<Payment/>}/>...)` + `fireEvent.click(...)`（weapp 页面经 shim） | `docs/evidence/3521/R6-weapp-zero-gift.txt`（文本，vitest stdout 回放） | 见 Assertions R6 | 旧短路不调 prepay → `P3521_WEAPP_PREPAY_GIFT_OK 变为 0`；40002 仍 redirectTo → `P3521_WEAPP_ERROR_BLOCKED 变为 0` |
| R7 | 修后 fix commit 工作树 + Node 22；4 个前端文件 | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3521/R7-eslint.txt`（文本） | 见 Assertions R7 | 漏 import/未定义变量 → `P3521_ESLINT_NO_UNDEF` 非 0；只 lint 3 文件 → `P3521_ESLINT_FILES` 变 3 |
| R8 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量 | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3521/R8-smoke.txt`（文本） | 见 Assertions R8 | 既有用例回归 → `P3521_SMOKE_EXIT` 非 0；出现 failed → `P3521_SMOKE_FAILED` 非 0 |
| R9 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3521/R9-h5-build.txt`（文本） | 见 Assertions R9 | 构建失败 → `P3521_H5_BUILD_EXIT` 非 0；`dist/assets/index-*.js` 缺失 → `P3521_H5_BUILD_BUNDLE 变为 0` |
| R10 | 修后 fix commit 工作树 + Node 22 | `npm run build:weapp`（`frontend-mobile/`，Taro） | `docs/evidence/3521/R10-weapp-build.txt`（文本） | 见 Assertions R10 | 构建失败 → `P3521_WEAPP_BUILD_EXIT` 非 0；`dist-weapp/app.js` 缺失 → `P3521_WEAPP_BUILD_DIST 变为 0` |
| R11 | 修后工作树的两份文档（新增 `#3521` 零现金乐币口径行） | `grep -c` 计数（api.md 零现金/gift_points_used 行；cases.md 乐币 0 元 prepay 行；api.md `method=points` 行） | `docs/evidence/3521/R11-docs.txt`（文本） | 见 Assertions R11 | 只改代码不改文档 → 4 个 token 均为 0 |

### Assertions

- **R1**：`P3521_ZERO_GIFT_OK=1`（HTTP 200/code 20000）、`P3521_ZERO_GIFT_POINTS_DEDUCTED=1`（批次 `remaining_cents=0`、`gift_used` 交易 1 条且 amount=10000）、`P3521_ZERO_GIFT_ORDER_PAID=1`（order `status=paid,cash_paid=0,gift_points_used=10000`；record `status=paid,method=points,amount=0,gift_points_used=10000`）、`P3521_R1_EXIT=0`。
- **R2**：`P3521_CALLBACK_GIFT_DEDUCTED=1`（回调后批次 5000→2000 分、`gift_used` 交易 1 条 3000 分、order `gift_points_used=3000,cash_paid=7000,status=paid`）、`P3521_CALLBACK_GIFT_ONCE=1`（重复回调不再新增交易/不再扣批次）、`P3521_CALLBACK_RED_PROOF=1`（用旧「只读 RawResponse」逻辑的断言副本必须得 0 扣点）、`P3521_R2_EXIT=0`。
- **R3**：`P3521_GIFT_VALIDATION_CASES=4`（4 组非法全部 40002 且 message 匹配余额不足/超上限/金额不一致/互斥）、`P3521_GIFT_VALIDATION_NO_RECORD=1`（每次非法请求前后 record count 相等，且合法请求 20000）、`P3521_GIFT_VALIDATION_RED_PROOF=1`（移除校验的负例分支会产生记录/20000，证明断言非恒真）、`P3521_R3_EXIT=0`。
- **R4**：`P3521_MIGRATION_ARTIFACT=1`、`P3521_MODEL_COLUMN=1`、`P3521_MIGRATION_PAIR=1`（up/down 文件均存在且 up 含 `ADD COLUMN IF NOT EXISTS gift_points_used`、down 含 `DROP COLUMN IF EXISTS gift_points_used`）、`P3521_R4_EXIT=0`。
- **R5**：`P3521_H5_PREPAY_GIFT_OK=1`（记录 `/pay/prepay` 请求体 `amount=0,gift_used=100` 且无 `coupon_code`）、`P3521_H5_NO_FALSE_SUCCESS=1`（20000 后路径 `/success` 且 `order_id` 保留）、`P3521_H5_ERROR_BLOCKED=1`（40002 时无成功 toast/不跳转并显示错误）、`P3521_H5_RED_PROOF=1`（旧短路组件不产生 prepay 请求）、`P3521_R5_EXIT=0`。
- **R6**：`P3521_WEAPP_PREPAY_GIFT_OK=1`（weapp 实发 `/pay/prepay` 且 `amount=0,gift_used=100`）、`P3521_WEAPP_NO_FALSE_SUCCESS=1`（20000 后 `Taro.redirectTo` 达 `/pages-weapp/success/index?order_id=`）、`P3521_WEAPP_ERROR_BLOCKED=1`（40002 不 redirectTo 且提示）、`P3521_WEAPP_RED_PROOF=1`（旧短路组件无 prepay 调用）、`P3521_R6_EXIT=0`。
- **R7**：`P3521_ESLINT_EXIT=0`、`P3521_ESLINT_NO_UNDEF=0`、`P3521_ESLINT_FILES=4`。
- **R8**：`P3521_SMOKE_EXIT=0`、`P3521_SMOKE_FAILED=0`、`P3521_SMOKE_PASSED_POSITIVE=1`。
- **R9**：`P3521_H5_BUILD_EXIT=0`、`P3521_H5_BUILD_BUNDLE=1`。
- **R10**：`P3521_WEAPP_BUILD_EXIT=0`、`P3521_WEAPP_BUILD_DIST=1`。
- **R11**：`P3521_DOC_API_ZERO_GIFT=1`（api.md 含 `amount=0` + `gift_used>0` 零现金乐币说明与 `#3521`）、`P3521_DOC_API_GIFT_COLUMN=1`（api.md 含 `order_payment_records.gift_points_used` 权威列说明）、`P3521_DOC_CASES_PREPAY=1`（cases.md 写明纯乐币 0 元仍调用 `POST /api/pay/prepay`）、`P3521_DOC_METHOD_POINTS=1`（api.md 含 `method=points`）。
- **provenance**：11 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner `scripts/verify-3521.sh` source `scripts/verify-lib.sh` 并用 `verify_lib_finish 3521` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3521/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3521/R1-zero-cash-gift.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R2-callback-gift.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R3-gift-validation.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R4-migration-artifact.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R5-h5-zero-gift.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R6-weapp-zero-gift.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R7-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R8-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R9-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R10-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3521/R11-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3521.sh r1` | `docs/evidence/3521/R1-zero-cash-gift.txt` | exit 0；首行 provenance；定向单测 `TestPrepayGiftZeroCash_3521` 输出 token `P3521_ZERO_GIFT_OK=1`、`P3521_ZERO_GIFT_POINTS_DEDUCTED=1`、`P3521_ZERO_GIFT_ORDER_PAID=1`、`P3521_R1_EXIT=0`；末行 `RESULT: PASS` | `P3521_ZERO_GIFT_OK=1`、`P3521_ZERO_GIFT_POINTS_DEDUCTED=1`、`P3521_ZERO_GIFT_ORDER_PAID=1`、`P3521_R1_EXIT=0` | 去掉纯乐币零元放行 → `P3521_ZERO_GIFT_OK`/`P3521_ZERO_GIFT_ORDER_PAID` 变 `0`；不扣批次 → `P3521_ZERO_GIFT_POINTS_DEDUCTED` 变 `0` | dev |
| R2 | `bash scripts/verify-3521.sh r2` | `docs/evidence/3521/R2-callback-gift.txt` | exit 0；首行 provenance；定向单测 `TestGiftCallbackPersist_3521` 输出 `P3521_CALLBACK_GIFT_DEDUCTED=1`、`P3521_CALLBACK_GIFT_ONCE=1`、`P3521_CALLBACK_RED_PROOF=1`、`P3521_R2_EXIT=0`；末行 `RESULT: PASS` | `P3521_CALLBACK_GIFT_DEDUCTED=1`、`P3521_CALLBACK_GIFT_ONCE=1`、`P3521_CALLBACK_RED_PROOF=1`、`P3521_R2_EXIT=0` | 回调后仅读 RawResponse → `P3521_CALLBACK_GIFT_DEDUCTED` 变 `0`；重复回调再扣 → `P3521_CALLBACK_GIFT_ONCE` 变 `0` | dev |
| R3 | `bash scripts/verify-3521.sh r3` | `docs/evidence/3521/R3-gift-validation.txt` | exit 0；首行 provenance；定向单测 `TestPrepayGiftValidation_3521` 输出 `P3521_GIFT_VALIDATION_CASES=4`、`P3521_GIFT_VALIDATION_NO_RECORD=1`、`P3521_GIFT_VALIDATION_RED_PROOF=1`、`P3521_R3_EXIT=0`；末行 `RESULT: PASS` | `P3521_GIFT_VALIDATION_CASES=4`、`P3521_GIFT_VALIDATION_NO_RECORD=1`、`P3521_GIFT_VALIDATION_RED_PROOF=1`、`P3521_R3_EXIT=0` | 去掉任一校验 → `P3521_GIFT_VALIDATION_CASES` 小于 `4` 或 `P3521_GIFT_VALIDATION_NO_RECORD` 变 `0` | dev |
| R4 | `bash scripts/verify-3521.sh r4` | `docs/evidence/3521/R4-migration-artifact.txt` | exit 0；首行 provenance；定向单测 `TestPaymentGiftMigrationArtifact_3521` 输出 `P3521_MIGRATION_ARTIFACT=1`、`P3521_MODEL_COLUMN=1`、`P3521_MIGRATION_PAIR=1`、`P3521_R4_EXIT=0`；末行 `RESULT: PASS` | `P3521_MIGRATION_ARTIFACT=1`、`P3521_MODEL_COLUMN=1`、`P3521_MIGRATION_PAIR=1`、`P3521_R4_EXIT=0` | 不登记工件 → `P3521_MIGRATION_ARTIFACT` 变 `0`；缺 down 文件 → `P3521_MIGRATION_PAIR` 变 `0`；漏模型字段 → `P3521_MODEL_COLUMN` 变 `0` | dev |
| R5 | `bash scripts/verify-3521.sh r5` | `docs/evidence/3521/R5-h5-zero-gift.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R5 '`（`render(` + `fireEvent.click` + 路由探针）输出 `P3521_H5_PREPAY_GIFT_OK=1`、`P3521_H5_NO_FALSE_SUCCESS=1`、`P3521_H5_ERROR_BLOCKED=1`、`P3521_H5_RED_PROOF=1`、`P3521_R5_EXIT=0`；末行 `RESULT: PASS` | `P3521_H5_PREPAY_GIFT_OK=1`、`P3521_H5_NO_FALSE_SUCCESS=1`、`P3521_H5_ERROR_BLOCKED=1`、`P3521_H5_RED_PROOF=1`、`P3521_R5_EXIT=0` | 恢复旧短路 → `P3521_H5_PREPAY_GIFT_OK`/`P3521_H5_NO_FALSE_SUCCESS` 变 `0`；40002 仍跳转 → `P3521_H5_ERROR_BLOCKED` 变 `0` | dev |
| R6 | `bash scripts/verify-3521.sh r6` | `docs/evidence/3521/R6-weapp-zero-gift.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R6 '`（`render(` + `fireEvent.click` + Taro stub）输出 `P3521_WEAPP_PREPAY_GIFT_OK=1`、`P3521_WEAPP_NO_FALSE_SUCCESS=1`、`P3521_WEAPP_ERROR_BLOCKED=1`、`P3521_WEAPP_RED_PROOF=1`、`P3521_R6_EXIT=0`；末行 `RESULT: PASS` | `P3521_WEAPP_PREPAY_GIFT_OK=1`、`P3521_WEAPP_NO_FALSE_SUCCESS=1`、`P3521_WEAPP_ERROR_BLOCKED=1`、`P3521_WEAPP_RED_PROOF=1`、`P3521_R6_EXIT=0` | 恢复旧短路 → `P3521_WEAPP_PREPAY_GIFT_OK`/`P3521_WEAPP_NO_FALSE_SUCCESS` 变 `0`；40002 仍 redirectTo → `P3521_WEAPP_ERROR_BLOCKED` 变 `0` | dev |
| R7 | `bash scripts/verify-3521.sh r7` | `docs/evidence/3521/R7-eslint.txt` | exit 0；首行 provenance；`npx eslint` 4 文件退出码与 `no-undef` 计数输出 `P3521_ESLINT_EXIT=0`、`P3521_ESLINT_NO_UNDEF=0`、`P3521_ESLINT_FILES=4`；末行 `RESULT: PASS` | `P3521_ESLINT_EXIT=0`、`P3521_ESLINT_NO_UNDEF=0`、`P3521_ESLINT_FILES=4` | 漏 import → `P3521_ESLINT_NO_UNDEF` 非 `0`；少 lint 文件 → `P3521_ESLINT_FILES` 变 `3` | dev |
| R8 | `bash scripts/verify-3521.sh r8` | `docs/evidence/3521/R8-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码与汇总输出 `P3521_SMOKE_EXIT=0`、`P3521_SMOKE_FAILED=0`、`P3521_SMOKE_PASSED_POSITIVE=1`；末行 `RESULT: PASS` | `P3521_SMOKE_EXIT=0`、`P3521_SMOKE_FAILED=0`、`P3521_SMOKE_PASSED_POSITIVE=1` | 既有用例回归 → `P3521_SMOKE_EXIT` 非 `0`；汇总出现 failed → `P3521_SMOKE_FAILED` 非 `0` | dev |
| R9 | `bash scripts/verify-3521.sh r9` | `docs/evidence/3521/R9-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码与产物存在 `P3521_H5_BUILD_EXIT=0`、`P3521_H5_BUILD_BUNDLE=1`；末行 `RESULT: PASS` | `P3521_H5_BUILD_EXIT=0`、`P3521_H5_BUILD_BUNDLE=1` | 构建失败 → `P3521_H5_BUILD_EXIT` 非 `0`；`dist/assets/index-*.js` 缺失 → `P3521_H5_BUILD_BUNDLE` 变 `0` | dev |
| R10 | `bash scripts/verify-3521.sh r10` | `docs/evidence/3521/R10-weapp-build.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码与产物存在 `P3521_WEAPP_BUILD_EXIT=0`、`P3521_WEAPP_BUILD_DIST=1`；末行 `RESULT: PASS` | `P3521_WEAPP_BUILD_EXIT=0`、`P3521_WEAPP_BUILD_DIST=1` | 构建失败 → `P3521_WEAPP_BUILD_EXIT` 非 `0`；`dist-weapp/app.js` 缺失 → `P3521_WEAPP_BUILD_DIST` 变 `0` | dev |
| R11 | `bash scripts/verify-3521.sh r11` | `docs/evidence/3521/R11-docs.txt` | exit 0；首行 provenance；`grep -c` 计数输出 `P3521_DOC_API_ZERO_GIFT=1`、`P3521_DOC_API_GIFT_COLUMN=1`、`P3521_DOC_CASES_PREPAY=1`、`P3521_DOC_METHOD_POINTS=1`；末行 `RESULT: PASS` | `P3521_DOC_API_ZERO_GIFT=1`、`P3521_DOC_API_GIFT_COLUMN=1`、`P3521_DOC_CASES_PREPAY=1`、`P3521_DOC_METHOD_POINTS=1` | 只改代码不改文档 → 4 个 token 均为 `0`；api.md 缺独立列说明 → `P3521_DOC_API_GIFT_COLUMN` 变 `0` | dev |

## Input Truth & Tool Preflight

- **Source of truth**：服务端支付/回调实现（`wechatpay_prepay.go`、`wechatpay_callback.go`）、模型与迁移登记（`models.go`、`db.go`、`migrations/`）、支付计算金额权威（`payment_calculate.go` 各 loader）、乐币批次账本（`services/point_batches.go`）、前端支付页两份实现（H5/weapp）与 `docs/spec/api/api.md` §8.11.2。
- **差异核对**：已比对本单 20 条事实（见上表）；确认只有纯乐币 0 元与回调 `raw_response` 覆盖两处主因，repair/loss `baseAmount` 重算未减乐币为同族附带缺口（纳入 D2 一并修）。
- **损坏输入拒绝**：`gift_used < 0`、`gift_used + amount != 服务端应付`、`gift_used > 余额`、`gift_used > ratio 上限`、`coupon_code + gift_used` 同用均返回 `40002` 且不落 payment record；`/pay/calculate` 已先拒绝非法 uuid。
- **工具 preflight**：`select-checks.sh` 已运行（baseline + `frontend-diag` + `api-path-check`）；`api-endpoint-check.sh --extract` 确认 `POST /api/pay/prepay` / `POST /api/wechatpay/notify` 已注册；前端测试沿用 `vitest + jsdom + taro-shim`（现有 page-smoke 配置），Go 测试沿用 `testfixtures.SetupTestDB`（迁移链重放）；工具盲区：jsdom 不能验证微信真机支付面板，但本单改的是「0 元分支是否调用 prepay」与「后端记账/扣币」，由请求体断言与后端测试覆盖；真机微信支付面板属既有路径未改。
- **边界**：analyze 阶段只读，未运行 go/npm/pre-ready，未创建 worktree。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 新列名 `order_payment_records.gift_points_used`（BIGINT NOT NULL DEFAULT 0，分） | Architect | 已锁定：沿用 `orders.gift_points_used` 语义与分契约，独立于可覆盖的 `raw_response` | 不阻塞（已锁定） |
| D2 零现金乐币 `method=points` + 同步 `applySideEffects` | Architect | 已锁定：复用现有 `baseAmount == 0` 分支，仅在 `giftUsedCents>0` 且无优惠码时方法为 `points` | 不阻塞 |
| D3 服务端校验 `amount + gift_used == 服务端应付`、余额、ratio 上限、优惠码互斥 | Architect | 已锁定：复用 `/pay/calculate` loader 作为唯一应付额口径（避免第二份价格）；覆盖 `#3397/#3419` 留待的扣减侧校验 | 不阻塞 |
| D4 前端 H5/weapp 同步修复 0 元分支 | Architect | 已锁定：两端条件均改为 `appliedCoupon \|\| giftUsed > 0`（weapp 保留 membership session 条件）；失败显式报错不跳转 | 不阻塞 |
| D5 旧支付记录兼容：`GiftPointsUsed<=0` 时回退 `RawResponse.gift_used` | Architect | 已锁定：不破坏 #2279 既有夹具与在途旧记录 | 不阻塞 |
| D6 `WARN:CHECK_UNKNOWN_TAG status:todo` | Architect | 状态标签不是任务特征标签，按 baseline 三模块 + 已选两模块执行，不打开被 cap 丢弃的模块 | 已登记，不阻塞 |
| D7 历史已受影响订单的补扣/状态修复 | Owner/Architect | 本单不自动改历史数据（禁止未授权 DB 修改）；如需批量修复另立 Issue | 记入 Out of Scope，不阻塞本单代码修复 |
| D8 `R11` 文档行证据形态 | Architect | 纯契约文档使用 `grep -c` 静态证据（无 UI 控件；UI static exemption 不适用） | 不阻塞 |

## Out of Scope

- 不自动补扣/修复历史已受影响的乐币余额、`orders.gift_points_used` 或存量 `reserved` 订单状态（DB 修改需 Owner 授权；如需批量修复另立 Issue）。
- 不改变 `pay_ratio` 默认值（0.3）、`pay_ratio_max` 配置入口或会员等级策略；不改变 `POST /api/pay/calculate` 的 `wallet` 字段与单位契约。
- 不新增/改名 API 端点；不修改微信回调验签、退款、结算、续租与会员注册逻辑（仅扩展 `deductPointsFromRecord` 读列与 prepay 乐币路径）。
- 不改动 H5/weapp 电子发票/优惠码/信用评测/押金档位选择；不为「订单详情支付记录展示」重做 UI（仅补 `points` 方式码中文名）。
- 不修正历史 `raw_response` 中旧格式 `gift_used` 的 cents 迁移脚本；不重跑 `cents_jsonb_migrate`。
- 不覆盖 `docs/en/` 英文镜像（经 `git grep -n 'gift_used' -- docs/en` 无该支付契约章节；如需英文化另立 Issue）。

### Files（变更文件清单）

- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20261215001_order_payment_records_gift_points_used.up.sql`
- `backend/database/migrations/20261215001_order_payment_records_gift_points_used.down.sql`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/wechatpay_callback.go`
- `backend/handlers/payment_gift_3521_test.go`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/utils/format.js`
- `frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx`
- `scripts/verify-3521.sh`
- `docs/spec/api/api.md`
- `docs/cases/cases.md`
- `docs/evidence/3521/plan.md`
- `docs/evidence/3521/evidence.json`
- `docs/evidence/3521/R1-zero-cash-gift.txt`
- `docs/evidence/3521/R2-callback-gift.txt`
- `docs/evidence/3521/R3-gift-validation.txt`
- `docs/evidence/3521/R4-migration-artifact.txt`
- `docs/evidence/3521/R5-h5-zero-gift.txt`
- `docs/evidence/3521/R6-weapp-zero-gift.txt`
- `docs/evidence/3521/R7-eslint.txt`
- `docs/evidence/3521/R8-smoke.txt`
- `docs/evidence/3521/R9-h5-build.txt`
- `docs/evidence/3521/R10-weapp-build.txt`
- `docs/evidence/3521/R11-docs.txt`
- `docs/evidence/3521/pre-ready-3521.json`

### Workload

- Size: M
- Basis: 6 个后端/模型/迁移文件 + 3 个前端源码文件 + 1 个 handler 测试文件 + 1 个 page-smoke 测试文件 + 1 个 evidence runner + 2 份文档 + 11 条证据行（含 1 个 migration pair、Go 定向测试与前后端构建，无外部依赖）。
- Confidence: high

*Model: deepseek-flash*

