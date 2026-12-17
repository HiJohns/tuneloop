## Accepted Plan (Rev 3)

Issue: #3516 — [PC] 待支付订单金额修改：reserved 阶段可改租金/押金/物流费等（新增 order:amount_edit 权限）
Checks-Index: v1

Tags: code:go, frontend, ui, doc, api-contract, db-migration

### Rev 3 delta（本次重分析修正的计划缺口，不改变验收语义/token）

1. **迁移版本碰撞修正**：Rev 2 指定的 `20261215001` 已被 #3521 占用（`backend/database/migrations/20261215001_order_payment_records_gift_points_used.{up,down}.sql` 与 `db.go:442` 工件登记）；同号迁移会被 `TestMigrationVersionsUnique3299` 判 `ErrDuplicateMigration`，且已应用该版本的库不会执行新迁移。本版将 D3/迁移文件/`defaultMigrationArtifacts`/R3/`### Files`/Input Truth/selector 统一改为下一个未占用版本 **`20261217001_order_logs_detail.{up,down}.sql`** 与工件版本 `20261217001`。
2. **D5 测试路径统一**：D5 正文的 `frontend-pc/src/tests/orderAmountEdit-3516.test.mjs` 统一为仓库实际目录 `frontend-pc/tests/orderAmountEdit-3516.test.mjs`（与 R4/`### Files`/selector 一致）。
3. **基线刷新与现行代码适配说明**（不改变 D1–D6 语义）：现状核对 baseline 更新为 `origin/develop` `134ef4483`；#3515（`order_scope.go` / `OrderDetail.jsx`）已合入；#3521 乐币抵扣与 #3401 provider 判定已合入 `wechatpay_prepay.go` / `wechatpay_callback.go`，实现时按现行代码适配：
   - `PrepayOrder` 在优惠码/乐币抵扣之前完成 rent 权威 `baseAmount` 覆盖（忽略客户端 `req.Amount`）；
   - `req.GiftUsed > 0` 路径保留 #3521 的服务端一致性校验（`requestedAmountCents + giftUsedCents == grossCents`，其中 `grossCents` 由 `resolvePrepayGrossCents` → `loadRentPayment` 按订单最新应付重算），旧客户端金额将被 400 要求刷新；`GiftUsed == 0` 路径按新应付建单；
   - 押金档位覆盖仅当 `order.DepositTier != ""`（`PrepayOrder` 查询需同时 `Select("id","deposit_tier","deposit_full","deposit_reduced")`）。

### Rev 2 delta（上一轮重分析修正的计划缺口）

1. **补齐「用户实际支付 = 新金额」链路（Rev 1 只验了 payment-calculate，未覆盖真实扣款来源）**：现状 `PrepayOrder`（rent）以客户端 `req.Amount` 为记账基数，且 `order_payment_records` 可存在旧金额 `pending` 记录与二维码；Rev 2 新增 R6：rent prepay 按订单权威应付重算（忽略旧客户端金额）、改价时关闭旧 `pending` 记录并尽力调用微信 `CloseOrder`、回调拒绝 closed/金额不匹配的旧记录；并定义 `deposit_tier` 人工改价后不被支付页档位覆盖。
2. **明确 `pricing_breakdown` 同步算法（Rev 1 只写「同口径重写」）**：给出 `total_amount` / `final_daily_rent` / `base_daily_rent` / `tier_segments` / `deposit` / `shipping_fee` 的确定性重写规则，保证 `fee_detail`（`computeSettlement`）与 `payment-calculate` 逐分一致。
3. **收窄可编辑金额项**：`coupon_discount` 不纳入 v1 人工改价（当前 `loadRentPayment` 不计入应付、prepay 优惠码会覆盖该字段；显式列入 Out of Scope），v1 可改字段为租金/押金/物流费。
4. **日志/审计契约细化为可机读结构**：`order_logs.detail` 与 `audit_logs.details` 统一 JSON 结构；API 返回 `detail` 为 JSON 对象（非转义字符串）；审计写入与业务同事务，失败回滚；补齐操作人/租户/组织/原因/request_id。
5. **幂等与校验顺序锁定**：请求校验 → 行锁（`FOR UPDATE`）→ 按 `request_id` 查重返回原结果 → 状态 409 → 无变化 400 → 写入；`request_id` 长度/必填、`reason_text` 必填/长度、金额非负/整分、空白/未知 reason_code 处理全部显式化。
6. **测试夹具与守卫契约**：新增 handler 测试必须使用 `testfixtures.SetupTestDB` / `setupMockIAMAndDB` / `testutil.TestActor`，禁止自建连接或局部 DDL；R3 增加 `scripts/check-test-fixtures.sh` 断言。
7. **权限文档计数对齐**：`docs/spec/permissions.md` 更新 bit 32 行、订单域数量、角色矩阵及实际模板计数；不改既有历史行。

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,code:go,frontend,ui,doc,api-contract,db-migration" --files "backend/services/permission_registry.go,backend/services/role_templates.go,backend/middleware/permissions.go,backend/models/models.go,backend/main.go,backend/handlers/order_amount_3516.go,backend/handlers/order_amount_3516_test.go,backend/handlers/order.go,backend/handlers/payment_calculate.go,backend/handlers/wechatpay_prepay.go,backend/handlers/wechatpay_callback.go,backend/database/db.go,backend/database/migrations/20261217001_order_logs_detail.up.sql,backend/database/migrations/20261217001_order_logs_detail.down.sql,frontend-pc/src/config/menuPermissions.js,frontend-pc/src/pages/OrderDetail.jsx,frontend-pc/tests/orderAmountEdit-3516.test.mjs,scripts/verify-3516.sh,docs/spec/permissions.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/lease.md,docs/evidence/3516/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:accepted / frontend / db-migration`（状态标签与项目自定义标签，非注册任务特征）；`WARN:CHECK_CAP dropped=25`（含 `db-migration-check` / `frontend-ui-interaction-check` / `contract-check` 以外的模块；改用内联最小步骤：迁移 up/down 成对 + `defaultMigrationArtifacts` 登记 + `validateModelColumns` 覆盖，R3；新端点按「方法 + 路径分离」书写，`scripts/api-endpoint-check.sh --check` 对既有端点零未知，新端点登记于 D2 与 R5 文档契约；PC 接线由 R4 源码结构断言 + ESLint 覆盖）。
> 本轮只读：`gh` / `git` / `grep` / `sed` / `awk` / `wc` / 代码与文档阅读。未运行 `go build` / `go test` / `npm` / 全量 pre-ready，未创建 worktree。

## 现状核对（只读，baseline `origin/develop` `134ef4483`；局部行号以 Rev 2 baseline `481bdce4c` 为参考，语义经 Rev 3 复核一致）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 订单金额无任何人工编辑入口；`admin-update` 只能改 status/dates 且 `RequireDebugMode()` | `backend/handlers/order.go:1770 AdminUpdateOrder`；`backend/main.go:424` |
| 2 | 待支付应付口径 = `pricing_breakdown.total_amount`（分）+ `order.Deposit` + `order.ShippingFee` | `backend/handlers/payment_calculate.go:149-182 loadRentPayment`；`backend/handlers/payment_calculate_1758_test.go` |
| 3 | **真实扣款来源缺口**：`PrepayOrder` 的 `rent` 分支以 `models.FromYuan(req.Amount)` 为 `baseAmount`（未按订单重算），`record.Amount` 直接写入 `order_payment_records`；真实付款会话载体是 `order_payment_records`（`order_type='rent'`, `type='payment'`, `status='pending'`），`payment_sessions` / `orders.current_payment_session_id` 仅有模型/迁移、无写入路径（grep 0 处写入） | `backend/handlers/wechatpay_prepay.go:23-34,244-320,400-520`；`backend/handlers/wechatpay_callback.go:188-244`；`backend/models/models.go:284,398-416` |
| 4 | `processPaymentCallback` 仅校验 `record.Amount == result.Amount` 与 `status == paid`；不识别已关闭记录，也不与订单最新应付比对；`applySideEffects` 会将 `orders.status=paid` 且 `cash_paid=record.Amount` | `backend/handlers/wechatpay_callback.go:207-210,295-315` |
| 5 | `PrepayOrder` 收到 `req.DepositTier` 时会按 `orders.deposit_full/deposit_reduced` 覆盖 `orders.deposit`；订单创建时 `orders.monthly_rent=0`（合同租金权威在 `pricing_breakdown.total_amount`） | `backend/handlers/wechatpay_prepay.go:136-157`；`backend/handlers/user_rental.go:914,928-935`；`backend/models/models.go:243` |
| 6 | `fee_detail` 由 `computeSettlement(order, db)` 实时计算：读 `pricing_breakdown.final_daily_rent` / `base_daily_rent` / `rent_days` / `tier_segments`（rate/subtotal 为分）与 `order.Deposit` / `order.ShippingFee` / `order.CouponDiscount`；无支付记录时合同租金 fallback 取 `pricing_breakdown.total_amount`（分） | `backend/handlers/order.go:375-412 buildFeeDetail`；`backend/handlers/user_settlement.go:829-871,1005-1020,1070-1218,1480-1630` |
| 7 | 订单日志表 `order_logs` 无结构化明细列；`GetOrder` 内嵌 `orderLogs` 模型，`GetOrderLogs` 的 `logEntry` 仅有 event/time/operator/created_at | `backend/models/models.go:389-396`；`backend/handlers/order.go:543-555,1537-1735` |
| 8 | cus_perm 注册表 bit 0–31 已占用（共 32 个码，最大 `mall_image:manage` bit 31），前端从 `/api/config/permissions` 获取 `cus_perm_mapping`（自动包含新增注册码） | `backend/services/permission_registry.go:90-122`；`backend/main.go:170-180`；`frontend-pc/src/config/menuPermissions.js:39-70` |
| 9 | 角色模板：`site_admin`、`site_member` 的 `CusPermCodes` 在 `AllRoleTemplates`；启动同步到 IAM（`SyncRoleTemplateCusPerm` 支持 bit<64 的 int64 位图） | `backend/services/role_templates.go:52-76,221-243`；`backend/main.go:1312-1345` |
| 10 | `RequireCusPerm` 在 `cus_perm==0` / bit<0 / 系统级角色时会放行；`GetCusPerm` 返回 `int64`，`RequireCusPermStrict` 需独立实现 fail-closed | `backend/middleware/permissions.go:189-217`；`backend/middleware/iam.go:532-537` |
| 11 | 订单可见性谓词 `applyOrderVisibilityScope`（`backend/handlers/order_scope.go`）与 PC 订单详情页 `frontend-pc/src/pages/OrderDetail.jsx` 由 #3515 交付；当前 `origin/develop` 尚无这两文件 | #3515 Accepted Plan D1/D2；`git ls-files` 实测缺失 |
| 12 | PC 权限判定 `checkPermission` 读 `cusPermMapping[code]` 位（`permission_mapping` 来自 `/api/config/permissions`） | `frontend-pc/src/config/menuPermissions.js:39-70`；`frontend-pc/src/services/api.js:677` |
| 13 | 最新迁移号 `20261215001`（#3521 `order_payment_records_gift_points_used`），本单取下一个未占用版本 `20261217001` | `backend/database/migrations/`；`backend/database/db.go:442` |
| 14 | `modelsToValidate` 含 `&models.OrderLog{}`，启动 `validateModelColumns` 逐列校验；`defaultMigrationArtifacts` 需登记新增列 | `backend/database/db.go:418-445,689-706,806-816` |
| 15 | 测试库契约：handler 测试统一走 `testfixtures.SetupTestDB` / `setupMockIAMAndDB` / `testutil.TestActor`（`InjectContext` 同时注入 middleware 与 database key）；守卫 `scripts/check-test-fixtures.sh` | `backend/handlers/testfixtures/db.go:298-355`；`backend/handlers/order_visibility_2621_test.go:1-60`；`AGENTS.md` 测试夹具契约 |

## 变更设计

### D1 新权限 `order:amount_edit`（bit 32），仅授予 `site_admin` + `site_member`

- `backend/services/permission_registry.go`：新增 `{Code: "order:amount_edit", Name: "修改订单金额", BitCode: 32}`。
- `backend/services/role_templates.go`：`site_admin` 与 `site_member` 的 `CusPermCodes` 各追加 `"order:amount_edit"`；`namespace_admin` / `merchant_admin` / `merchant_staff` / `repair_technician` / `customer` **不追加**。
- 生效方式：启动 `SyncRoleTemplateCusPerm` 走 `ComputeCusPermBitmapExt`（bit 32 < 64 → int64 位 32）；已签发旧 token 位图不含 bit 32，需重新登录（D-3）。
- 新增严格门禁 `backend/middleware/permissions.go`：`RequireCusPermStrict(name string)`：
  - `bit := PermissionRegistry.GetCusPermBit(name)`；`bit < 0 || bit >= 64` → `403` + `40305`（fail-closed，不 `Next()`；当前新码 bit 32 落在 0..63）；
  - 不调用 `isSystemLevelRole` 旁路；`cusPerm == 0` 不放行；
  - `cusPerm & (1 << uint(bit)) == 0` → `403` + `40305`；仅位图命中放行；
  - 与 `ExplicitTenantScope()` + #3515 的 `applyOrderVisibilityScope` 组合使用。
- 文档：`docs/spec/permissions.md` 新增 bit 32 行；3.3 权限域「订单」数量 4 → 5 并列入 `order:amount_edit`；4.1 角色计数 `site_admin` / `site_member` 各 +1（以实际 `CusPermCodes` 长度为准）；4.2 矩阵新增 `order:amount_edit` 行：namespace_admin ❌ / merchant_admin ❌ / site_admin ✅ / site_member ✅ / repair_technician ❌ / customer ❌；表头计数更新为 33 个业务权限（bits 0-32）。

### D2 端点：新端点 `PUT` `/api/orders/:id/amounts`（新 `backend/handlers/order_amount_3516.go`）

- 路由注册（`backend/main.go`，`authRequired` 组）：`middleware.ExplicitTenantScope()` + `middleware.RequireCusPermStrict("order:amount_edit")` + `handlers.UpdateOrderAmounts`。路由放于 `/orders/:id/...` 既有注册附近；`authRequired` 对匿名返回 401。
- 请求体（JSON，未知字段忽略；金额字段用指针区分缺省与 0）：
  `{ "monthly_rent_cents": *int64, "deposit_cents": *int64, "shipping_fee_cents": *int64, "reason_code": string, "reason_text": string, "request_id": string }`
  - 可编辑字段仅 3 项：租金（合同总租金，对应 `pricing_breakdown.total_amount` 与 `orders.monthly_rent`）、押金（`orders.deposit`）、物流费（`orders.shipping_fee`）；`coupon_discount` 不在 body、不可改（Out of Scope）。
  - 校验：`reason_text` trim 后非空且 ≤200 字符；`reason_code` 为空按 `other`，非空必须在 `negotiation_discount / fee_waiver / shipping_adjust / compensation / other` 内；`request_id` 非空且长度 1..64；至少一个金额字段出现；出现的金额字段 ≥ 0 且 ≤ 100000000000（防溢出）；校验失败 → `400` + `40002`（message 为中文可行动文案）。
- 行为（单事务）：
  1. `db := database.GetDB().WithContext(ctx)`；`SELECT ... FOR UPDATE`（`clause.Locking{Strength: "UPDATE"}`）并用 `applyOrderVisibilityScope(db.Model(&models.Order{}).Where("id = ?", id), ctx)` 限定：跨租户/跨网点由查询 miss → `404` + `40400`（不泄露存在性）。
  2. **幂等优先**：按 `order_id` + `event='amount_edited'` + `detail->>'request_id' = req.request_id` 查询既有 `order_logs`；存在则解析其 `detail` 原样返回 `200` + 同一 `data`（不更新、不重复写日志/审计）。幂等键按订单作用域。
  3. 仅 `order.Status == "reserved"` 可改；否则 `409` + `40904`（message 中文，例如「仅待支付订单可修改金额」）。
  4. 解析 `order.PricingBreakdown`，要求为合法 JSON 对象且含数值型 `total_amount`（分）与 `rent_days` > 0；缺失/损坏 → `409` + `40904`（message「订单金额基准缺失，无法修改」；reserved 订单由下单流程必然生成该快照）。
  5. 计算 before：`rentBefore = round(pb.total_amount)`（分）、`depositBefore = order.Deposit`、`shippingBefore = order.ShippingFee`；`total_before_cents = rentBefore + depositBefore + shippingBefore`（即 `loadRentPayment` 口径）。
  6. 逐字段对比出现且不同的项：生成 `items`（仅发生变化的项；中文 `label`：`monthly_rent`→租金、`deposit`→押金、`shipping_fee`→物流费；`delta_cents = after_cents - before_cents`）。无任何变化 → `400` + `40002`（「金额未发生变化」），不写任何记录。
  7. 写入：
     - 租金：`order.MonthlyRent = newRent`；重写 `pricing_breakdown`：`total_amount = newRent`；`final_daily_rent = round(newRent / rentDays)`、`base_daily_rent = round(newRent / rentDays)`；`tier_segments = [{tier:1, days:rentDays, rate:newRent/rentDays, discount:1, subtotal:newRent}]`（`rate` 为分，允许小数以精确表达；`computeSettlement` 以 `rentDays * (rate/100)` 计算后按分取整，恰等于 `newRent/100` 元）；保留 `pricing_tiers` 等其它键；同步 `deposit`/`shipping_fee` 分值与 `total_price = rent+deposit+shipping`（分）；写回 `orders.monthly_rent` 与 `pricing_breakdown`。
     - 押金：`order.Deposit = newDeposit`；清空 `order.DepositTier = ""`（人工改价后禁用支付页档位覆盖，见 D4）；保留 `deposit_full`/`deposit_reduced` 快照不变；同步 `pricing_breakdown.deposit`。
     - 物流费：`order.ShippingFee = newShipping`；同步 `pricing_breakdown.shipping_fee`。
     - 对 `order_payment_records` 中 `order_id=order.ID AND order_type='rent' AND type='payment' AND status='pending'` 的记录：更新 `status='closed'`、`fail_reason='order_amount_edited'`、`updated_at=now`；收集其 `out_trade_no` 列表用于提交后尽力 `CloseOrder`。
  8. 写 `order_logs`：`event='amount_edited'`、`operator_id=<本地操作人 users.id>`、`operator_name=<操作人姓名>`、`detail` = JSON 对象 `{ "items": [{field,label,before_cents,after_cents,delta_cents}], "total_before_cents": n, "total_after_cents": n, "reason_text": "...", "reason_code": "...", "request_id": "...", "operator": { "id": "...", "name": "...", "role": "...", "org_id": "..." } }`。
  9. 同事务写 `audit_logs`：`tenant_id=order.TenantID`、`org_id=order.OrgID`、`user_id=<本地操作人 users.id>`、`actor_name=<name>`、`actor_role=<business role>`、`action='order.amount_edited'`、`resource_type='order'`、`resource_id=order.ID`、`status_code=200`、`status='success'`、`details` = 与 `order_logs.detail` 相同的 JSON（含 items/totals/reason/operator/request_id）。`Create` 失败 → 返回 `500` + `50000` 并回滚事务（不静默吞错）。
  10. 提交事务后：对步骤 7 收集的 `out_trade_no` 尽力调用 `wechatpay.GetClient().CloseOrder(ctx, outTradeNo)`；client 为 nil 或报错仅记日志（支付记录已在事务内置 closed，回调侧有 D4 防护）。
  11. 返回 `{ "code": 20000, "data": { "order_id": "...", "items": [...], "total_before_cents": n, "total_after_cents": n, "reason_code": "...", "reason_text": "...", "request_id": "..." } }`。
- 日志读取契约：
  - `OrderLog` 模型新增 `Detail *string`（`gorm:"type:jsonb" json:"detail"`）。
  - `GetOrder` 的 `order_logs[]` 与 `GetOrderLogs` 的 `logs[]` 均包含 `detail` 字段：响应中为解析后的 JSON 对象（`json.RawMessage`；无明细时为 `null`），不得返回转义字符串；`GetOrderLogs` 分页/排序/去重逻辑不变。
  - `order_logs.detail` 写入必须是合法 JSON（`detail` 列 jsonb；非法 JSON 会导致 DB 22P02，由单测负例覆盖）。

### D3 迁移与工件登记

- `backend/database/migrations/20261217001_order_logs_detail.up.sql`：`ALTER TABLE order_logs ADD COLUMN IF NOT EXISTS detail JSONB;`
- `backend/database/migrations/20261217001_order_logs_detail.down.sql`：`ALTER TABLE order_logs DROP COLUMN IF EXISTS detail;`
- `backend/database/db.go` `defaultMigrationArtifacts` 追加 `{20261217001, "order_logs", "detail", "订单日志结构化明细列（#3516）"}`。
- 版本唯一性：`20261215001` 已被 #3521 占用（`order_payment_records_gift_points_used`），本单取下一个未占用版本 `20261217001`；`TestMigrationVersionsUnique3299` 覆盖目录内版本唯一。
- `modelsToValidate` 已含 `models.OrderLog`，新增字段由 `validateModelColumns` 自动校验；测试夹具 `SetupTestDB` 用模型建表自动含新列。

### D4 支付金额一致性与旧会话失效（`payment_calculate.go` / `wechatpay_prepay.go` / `wechatpay_callback.go`）

- 新增共享纯函数（放 `backend/handlers/payment_calculate.go`）：`rentOrderPayableCents(order models.Order) (models.Cents, bool)`：解析 `order.PricingBreakdown`，存在数值型 `total_amount` 时返回 `round(total_amount) + order.Deposit + order.ShippingFee`（分），否则返回 `false`（表示无 PB 的历史/测试兜底）。
- `loadRentPayment` 改为复用该函数得到 `Amount`（行为与现状一致）；`Pay/Calculate` 对新改价订单返回新应付。
- `PrepayOrder`（`wechatpay_prepay.go`）：
  - `rent` 分支在押金档位处理后、优惠码/乐币抵扣之前读取订单最新字段；若 `rentOrderPayableCents(order)` 为 `true`，以该金额覆盖 `baseAmount`（**忽略客户端 `req.Amount`**），保证改价后旧页面/旧金额请求也按新金额建单；无 PB（历史/测试夹具）保持既有 `req.Amount` 行为（兼容既有 prepay 单测）。`req.GiftUsed > 0` 时 `resolvePrepayGrossCents` 已按最新订单应付计算 `grossCents`，#3521 的 `requestedAmountCents + giftUsedCents == grossCents` 校验保留（旧客户端金额返回 400 提示刷新）。
  - 优惠码快照的「优惠前原价」使用覆盖后的优惠前 `baseAmount` 而非 `models.FromYuan(req.Amount)`，避免服务端价与客户端价不一致时写错 `coupon_discount`。
  - 押金档位覆盖：仅在 `order.DepositTier != ""` 时按 `req.DepositTier` 更新 `deposit_tier`/`deposit`；D2 改价清空 `deposit_tier` 后，支付页再传 `deposit_tier` 不会覆盖人工押金（D-12）。
- `processPaymentCallback`（`wechatpay_callback.go`）：
  - `record.Status == "closed"` → 记录日志并返回 `false`，不置 paid、不应用 side effects；
  - `record.OrderType == "rent"` 且订单存在且有 PB：若 `int64(record.Amount) != int64(rentOrderPayableCents(order))` → 记录日志并返回 `false`，不接受旧金额支付（即便闭单竞态下旧二维码已扣款）。
- 明确不修改 `payment_sessions` / `current_payment_session_id`（当前无写入路径的遗留模型）。

### D5 PC：详情页「修改金额」入口（依赖 #3515 的 `OrderDetail.jsx`）

- `frontend-pc/src/config/menuPermissions.js`：导出 `ORDER_AMOUNT_EDIT_PERMISSION = { cusPermCodes: ['order:amount_edit'] }`（单一常量，组件不得散写字面量）。
- `frontend-pc/src/pages/OrderDetail.jsx`：
  - 显示条件：`order.status === 'reserved'` **且** `checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, sysPerm, cusPerm, cusPermMapping, userInfo)` 为真；否则不渲染「修改金额」按钮（后端强制门禁）。
  - 按钮「修改金额」→ antd Modal：租金（元，2 位小数字符串→分，整数校验）、押金、物流费 3 个输入框（留空=不改）、原因必填（≤200）、原因分类下拉（5 项，默认 other）；实时展示各字段「修改前 → 修改后」与应付预览（总应付=租金+押金+物流费，仅用接口返回值/输入值，不重算服务端 `fee_detail`）；提交调用 `api.put('/orders/' + order.id + '/amounts', body)`，`request_id` 用 crypto.randomUUID/降级生成，同一次弹窗会话重试复用同一 `request_id`，成功后更新并重置；成功后提示、关闭弹窗、重新拉取详情与日志。
  - 日志时间线：解析 `detail`（对象，若字符串则 JSON.parse 兼容）并渲染 `items` 为逐项中文行「租金：¥100.00 → ¥80.00」，含原因/操作人；`amount_edited` 事件文案为「修改订单金额」。未改动项不显示。
- `frontend-pc/tests/orderAmountEdit-3516.test.mjs`：源码结构断言 + 变异负例（去除 `reserved` 条件、移除权限判定、移除 detail 渲染时断言失败）；ESLint 对改动 PC 文件 0 个 `no-undef` 错误。

### D6 文档同步

- `docs/spec/api/api.md`：新端点（方法 + 路径分离书写为 `PUT` 与 `/api/orders/:id/amounts`）的请求/响应/错误码（40002 / 40305 / 40400 / 40904）、幂等/状态/权限口径；`order_logs.detail` 结构（`items[].{field,label,before_cents,after_cents,delta_cents}`、totals、reason、operator、request_id）；`GET /api/orders/:id` 与 `GET /api/orders/:id/logs` 返回 `detail` 对象。
- `docs/spec/permissions.md`：bit 32 行 + 订单域数量/角色计数 + 矩阵行（见 D1）。
- `docs/spec/ui/ui.md`：PC 订单详情「修改金额」按钮可见条件、Modal 字段/预览/原因、日志逐项明细展示。
- `docs/cases/lease.md`：新增「待支付订单金额修改」用例（reserved 可改、非 reserved 409、权限 403、跨 scope 404、日志逐项明细、幂等、负金额/空原因 400、改价后支付新金额）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 权限与 scope 门禁：site_admin/site_member 位命中 200；merchant_admin/customer/system_admin/无位角色 403；跨 org 404；匿名 401 | `backend/middleware/permissions.go`、`backend/services/permission_registry.go`、`backend/services/role_templates.go`、`backend/handlers/order_amount_3516.go`、`backend/handlers/order_amount_3516_test.go` | 新端点（方法 + 路径分离书写） | reserved 订单；8 类 token | linux（Go handler 定向测试 + 真实测试库） | `AUTHZ_SITE_ADMIN_200=1`、`AUTHZ_SITE_MEMBER_200=1`、`AUTHZ_MERCHANT_ADMIN_403=1`、`AUTHZ_CUSTOMER_403=1`、`AUTHZ_SYSTEM_ADMIN_403=1`、`AUTHZ_NO_BIT_403=1`、`AUTHZ_CROSS_ORG_404=1`、`AUTHZ_ANON_401=1`、`GO_BUILD_RC=0`，末行 `RESULT: PASS` | `docs/evidence/3516/R1-authz.txt` |
| R2 金额修改、快照一致、日志/审计明细：3 字段一次修改后 fee_detail 与 payment-calculate 逐分一致；非 reserved 409；负值/空原因/无变化 400；重复 request_id 幂等；日志 items 仅变项且接口返回 detail 对象 | `backend/handlers/order_amount_3516.go`、`backend/handlers/order_amount_3516_test.go`、`backend/handlers/order.go`、`backend/handlers/payment_calculate.go`、`backend/models/models.go` | 新端点（方法 + 路径分离书写）+ `GET /api/orders/:id` + `GET /api/orders/:id/logs` + `POST /api/pay/calculate` | reserved 订单 fixture；paid/cancelled；负值/空原因/重复 request_id | linux（Go handler 定向测试 + 真实测试库） | `EDIT_RENT_OK=1`、`EDIT_DEPOSIT_OK=1`、`EDIT_SHIPPING_OK=1`、`EDIT_PAYABLE_MATCH=1`、`EDIT_FEE_DETAIL_MATCH=1`、`EDIT_RESERVED_ONLY_409=1`、`EDIT_NEGATIVE_400=1`、`EDIT_EMPTY_REASON_400=1`、`EDIT_NO_CHANGE_400=1`、`EDIT_IDEMPOTENT=1`、`EDIT_LOG_ITEMS=3`、`EDIT_UNCHANGED_NONE=1`、`EDIT_AUDIT_ROW=1`、`EDIT_LOG_DETAIL_OBJECT=1`，末行 `RESULT: PASS` | `docs/evidence/3516/R2-apply.txt` |
| R3 迁移/模型/工件/夹具守卫：up+down 成对、defaultMigrationArtifacts 登记、OrderLog.Detail 存在、check-test-fixtures 通过 | `backend/database/migrations/20261217001_order_logs_detail.up.sql`、`backend/database/migrations/20261217001_order_logs_detail.down.sql`、`backend/database/db.go`、`backend/models/models.go`、`backend/handlers/order_amount_3516_test.go` | `bash scripts/verify-3516.sh r3` | 干净工作树 | linux（静态检查） | `MIG_UP_EXISTS=1`、`MIG_DOWN_EXISTS=1`、`ARTIFACT_REGISTERED=1`、`MODEL_DETAIL_FIELD=1`、`FIXTURE_GUARD_PASS=1`，末行 `RESULT: PASS` | `docs/evidence/3516/R3-migration.txt` |
| R4 PC 接线：按钮仅 reserved + 权限位可见；Modal 3 个金额字段 + 原因；日志逐项明细渲染；变异负例；ESLint 无 no-undef | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/tests/orderAmountEdit-3516.test.mjs` | `bash scripts/verify-3516.sh r4`（node --test + eslint） | 源码结构断言 + 注入负例（UI Modal/按钮） | linux（Node 22，无浏览器；源码结构断言） | `PC_RESERVED_ONLY=1`、`PC_PERM_CODE=1`、`PC_MODAL_FIELDS=3`、`PC_LOG_DETAIL_RENDER=1`、`PC_NEGATIVE_RED=1`、`PC_ESLINT_NOUNDEF=0`，末行 `RESULT: PASS` | `docs/evidence/3516/R4-pc-wiring.txt` |
| R5 文档同步：api.md 端点/错误码/detail 结构、permissions.md bit32+矩阵、ui.md 弹窗、cases/lease.md 用例 | `docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md` | `bash scripts/verify-3516.sh r5` | 干净工作树 | linux（静态 grep） | `DOC_API_ENDPOINT=1`、`DOC_API_DETAIL=1`、`DOC_API_ERROR=1`、`DOC_PERM_BIT32=1`、`DOC_PERM_ROLE=1`、`DOC_UI_EDIT=1`、`DOC_CASES_EDIT=1`，末行 `RESULT: PASS` | `docs/evidence/3516/R5-docs.txt` |
| R6 支付链路：改价后 payment-calculate 为新值；旧 pending 支付记录被关闭并调 CloseOrder；旧金额 prepay 请求按服务端新应付建单；押金档位不覆盖人工押金；旧金额/已关闭回调被拒绝且订单仍 reserved | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/wechatpay_callback.go`、`backend/handlers/payment_calculate.go`、`backend/handlers/order_amount_3516.go`、`backend/handlers/order_amount_3516_test.go` | 新端点（方法 + 路径分离书写）+ `POST /api/pay/prepay` + `POST /api/pay/calculate` + 回调处理 | reserved 订单 + 旧 pending rent 记录 + 押金档位请求 | linux（Go handler 定向测试 + 真实测试库 + 微信支付 stub） | `PAY_PREPAY_NEW_AMOUNT=1`、`PAY_OLD_PENDING_CLOSED=1`、`PAY_STALE_CALLBACK_REJECTED=1`、`PAY_DEPOSIT_TIER_NO_OVERRIDE=1`、`PAY_CALC_NEW_AMOUNT=1`，末行 `RESULT: PASS` | `docs/evidence/3516/R6-payment.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 租户 T / 网点 orgA、orgB（各 1 张 reserved 单，PB total_amount=10000）；token：site_admin(bit32, oid=orgA)、site_member(bit32, oid=orgA)、merchant_admin(无 bit32)、customer(cus_perm=0)、system_admin、自建 site_member 无 bit32、跨 org site_admin(bit32, oid=orgB)、匿名 | `bash scripts/verify-3516.sh r1` | `docs/evidence/3516/R1-authz.txt` | 8 个 `AUTHZ_*` token 取期望值；`GO_BUILD_RC=0`；末行 `RESULT: PASS` | `RequireCusPermStrict` 退化为 `RequireCusPerm`（cus_perm==0 放行）→ `AUTHZ_CUSTOMER_403` 变 0；去掉位图检查 → `AUTHZ_MERCHANT_ADMIN_403` 变 0；去掉 scope → `AUTHZ_CROSS_ORG_404` 变 0 |
| R2 | reserved 订单 PB `{base_daily_rent:1000,final_daily_rent:1000,rent_days:10,total_amount:10000,deposit:2000,shipping_fee:500,tier_segments:[{tier:1,days:10,rate:1000,discount:1,subtotal:10000}]}`，order deposit=2000 shipping=500；一次 PUT 改 rent=8000/deposit=3000/shipping=1000；再 PUT 无变化；再 PUT 仅 rent=7500；重放首次 request_id；paid 订单 PUT；负 rent；空 reason | `bash scripts/verify-3516.sh r2` | `docs/evidence/3516/R2-apply.txt` | 14 个 `EDIT_*` token 取期望值；末行 `RESULT: PASS` | 不校验状态 → `EDIT_RESERVED_ONLY_409` 变 0；不重写 pricing_breakdown/tier_segments → `EDIT_PAYABLE_MATCH` / `EDIT_FEE_DETAIL_MATCH` 变 0；不去重 → `EDIT_IDEMPOTENT` 变 0；不写 detail → `EDIT_LOG_ITEMS` 变 0；detail 返回转义字符串 → `EDIT_LOG_DETAIL_OBJECT` 变 0 |
| R3 | 仓库工作树 | `bash scripts/verify-3516.sh r3` | `docs/evidence/3516/R3-migration.txt` | 5 个 `MIG_*` / `ARTIFACT_REGISTERED` / `MODEL_DETAIL_FIELD` / `FIXTURE_GUARD_PASS` token 取期望值；末行 `RESULT: PASS` | 删 down.sql → `MIG_DOWN_EXISTS` 变 0；删 db.go 工件登记 → `ARTIFACT_REGISTERED` 变 0；删模型字段 → `MODEL_DETAIL_FIELD` 变 0 |
| R4 | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/config/menuPermissions.js` 源码 + 3 个注入变异（去掉 reserved 条件 / 去掉权限判定 / 删 detail 渲染） | `bash scripts/verify-3516.sh r4` | `docs/evidence/3516/R4-pc-wiring.txt` | 6 个 `PC_*` token 取期望值；末行 `RESULT: PASS` | 按钮不看状态 → `PC_RESERVED_ONLY` 变 0；不查权限位 → `PC_PERM_CODE` 变 0；不渲染 detail → `PC_LOG_DETAIL_RENDER` 变 0 |
| R5 | 四份文档 | `bash scripts/verify-3516.sh r5` | `docs/evidence/3516/R5-docs.txt` | 7 个 `DOC_*` token 取期望值；末行 `RESULT: PASS` | 删 api.md 端点表 → `DOC_API_ENDPOINT` 变 0；删 permissions.md bit32 行 → `DOC_PERM_BIT32` 变 0 |
| R6 | reserved 订单 PB total_amount=10000/deposit=2000/shipping=500，deposit_tier=full/deposit_full=2000；旧 pending rent 记录 amount=12500/out_trade_no=rent-old；改价为 8000/3000/1000；prepay 传 order_type=rent/amount=100/deposit_tier=full；旧记录回调 amount=12500 | `bash scripts/verify-3516.sh r6` | `docs/evidence/3516/R6-payment.txt` | 5 个 `PAY_*` token 取期望值；末行 `RESULT: PASS` | 改价不关闭旧 pending 记录 → `PAY_OLD_PENDING_CLOSED` 变 0；prepay 仍用客户端 100 元 → `PAY_PREPAY_NEW_AMOUNT` 变 0；回调不检查 closed/金额 → `PAY_STALE_CALLBACK_REJECTED` 变 0；押金档位仍覆盖人工押金 → `PAY_DEPOSIT_TIER_NO_OVERRIDE` 变 0 |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3516`），`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3516` 调 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **UI 行说明**：PC 无 jsdom/vitest；R4 采用**源码结构断言**（`node --test` + 变异负例）+ ESLint（先例 `frontend-pc/tests/agreementReviewWiring-3428.test.mjs`）；Decision Lock 记 Architect 静态豁免（Owner static exemption）。
- **negative（全局）**：行级 go test 均带 `-run`；产品代码无全量套件实弹；R2/R6 单测通过 `backend/handlers` 包内直接调用 handler/回调并用真实测试库断言。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3516.sh r1 > docs/evidence/3516/R1-authz.txt` | `docs/evidence/3516/R1-authz.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`AUTHZ_SITE_ADMIN_200=1`、`AUTHZ_SITE_MEMBER_200=1`、`AUTHZ_MERCHANT_ADMIN_403=1`、`AUTHZ_CUSTOMER_403=1`、`AUTHZ_SYSTEM_ADMIN_403=1`、`AUTHZ_NO_BIT_403=1`、`AUTHZ_CROSS_ORG_404=1`、`AUTHZ_ANON_401=1`、`GO_BUILD_RC=0` | 9 个 token 取期望值 | 门禁退化为非严格（cus_perm==0 放行）→ AUTHZ_CUSTOMER_403 变 0；去掉位图检查 → AUTHZ_MERCHANT_ADMIN_403 变 0；去掉 scope → AUTHZ_CROSS_ORG_404 变 0 | dev |
| R2 | `bash scripts/verify-3516.sh r2 > docs/evidence/3516/R2-apply.txt` | `docs/evidence/3516/R2-apply.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`EDIT_RENT_OK=1`、`EDIT_DEPOSIT_OK=1`、`EDIT_SHIPPING_OK=1`、`EDIT_PAYABLE_MATCH=1`、`EDIT_FEE_DETAIL_MATCH=1`、`EDIT_RESERVED_ONLY_409=1`、`EDIT_NEGATIVE_400=1`、`EDIT_EMPTY_REASON_400=1`、`EDIT_NO_CHANGE_400=1`、`EDIT_IDEMPOTENT=1`、`EDIT_LOG_ITEMS=3`、`EDIT_UNCHANGED_NONE=1`、`EDIT_AUDIT_ROW=1`、`EDIT_LOG_DETAIL_OBJECT=1` | 14 个 token 取期望值 | 不校验状态 → EDIT_RESERVED_ONLY_409 变 0；不重写 pricing_breakdown → EDIT_PAYABLE_MATCH / EDIT_FEE_DETAIL_MATCH 变 0；不去重 → EDIT_IDEMPOTENT 变 0；不写 detail → EDIT_LOG_ITEMS 变 0 | dev |
| R3 | `bash scripts/verify-3516.sh r3 > docs/evidence/3516/R3-migration.txt` | `docs/evidence/3516/R3-migration.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MIG_UP_EXISTS=1`、`MIG_DOWN_EXISTS=1`、`ARTIFACT_REGISTERED=1`、`MODEL_DETAIL_FIELD=1`、`FIXTURE_GUARD_PASS=1` | 5 个 token 取期望值 | 删 down.sql → MIG_DOWN_EXISTS 变 0；删 db.go 工件 → ARTIFACT_REGISTERED 变 0；夹具新增裸连接 → FIXTURE_GUARD_PASS 变 0 | dev |
| R4 | `bash scripts/verify-3516.sh r4 > docs/evidence/3516/R4-pc-wiring.txt` | `docs/evidence/3516/R4-pc-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_RESERVED_ONLY=1`、`PC_PERM_CODE=1`、`PC_MODAL_FIELDS=3`、`PC_LOG_DETAIL_RENDER=1`、`PC_NEGATIVE_RED=1`、`PC_ESLINT_NOUNDEF=0` | 6 个 token 取期望值 | 按钮不看状态 → PC_RESERVED_ONLY 变 0；不查权限 → PC_PERM_CODE 变 0；不渲染 detail → PC_LOG_DETAIL_RENDER 变 0 | dev |
| R5 | `bash scripts/verify-3516.sh r5 > docs/evidence/3516/R5-docs.txt` | `docs/evidence/3516/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_ENDPOINT=1`、`DOC_API_DETAIL=1`、`DOC_API_ERROR=1`、`DOC_PERM_BIT32=1`、`DOC_PERM_ROLE=1`、`DOC_UI_EDIT=1`、`DOC_CASES_EDIT=1` | 7 个 token 取期望值 | 删 api.md 端点表 → DOC_API_ENDPOINT 变 0；删 permissions.md bit32 → DOC_PERM_BIT32 变 0 | dev |
| R6 | `bash scripts/verify-3516.sh r6 > docs/evidence/3516/R6-payment.txt` | `docs/evidence/3516/R6-payment.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PAY_PREPAY_NEW_AMOUNT=1`、`PAY_OLD_PENDING_CLOSED=1`、`PAY_STALE_CALLBACK_REJECTED=1`、`PAY_DEPOSIT_TIER_NO_OVERRIDE=1`、`PAY_CALC_NEW_AMOUNT=1` | 5 个 token 取期望值 | 改价不关闭旧 pending 记录 → PAY_OLD_PENDING_CLOSED 变 0；prepay 仍用客户端金额 → PAY_PREPAY_NEW_AMOUNT 变 0；回调不检查 closed/金额 → PAY_STALE_CALLBACK_REJECTED 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3516/R1-authz.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3516/R2-apply.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3516/R3-migration.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3516/R4-pc-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3516/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3516/R6-payment.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3516/pre-ready-3516.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go handler 定向测试（权限位严格门禁 + scope） |
| R2 | test | Go handler 定向测试（金额/状态/幂等/日志与审计明细/fee_detail） |
| R3 | static | 迁移文件/工件登记/模型字段静态检查 + 夹具守卫 |
| R4 | static | PC 源码结构断言（node --test）+ 变异负例 + ESLint（Owner static exemption） |
| R5 | static | 文档契约 grep |
| R6 | test | Go handler/payment 定向测试（prepay 权威金额/旧记录关闭/回调拒绝/押金档位） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 待支付应付金额来源 | `payment_calculate.go:149-182 loadRentPayment`：`round(pb.total_amount) + order.Deposit + order.ShippingFee`（分） | 读源码；抽纯函数 `rentOrderPayableCents` 为唯一口径 |
| 真实扣款金额来源 | `wechatpay_prepay.go:244-320`（rent 现取 `req.Amount`）；`wechatpay_callback.go:207-244`（按 record.Amount 校验） | 读源码；R6 锁服务端金额与旧记录拒绝 |
| 预创建支付载体 | `order_payment_records`（`status='pending'`）；`payment_sessions` 无写入路径 | `grep` 全 backend 非测试代码 |
| `fee_detail` 计算 | `order.go:375 buildFeeDetail` → `user_settlement.go:821 computeSettlement`（读 PB `final_daily_rent`/`base_daily_rent`/`tier_segments`/`total_amount` 与 order 字段） | 读源码；R2 断言 payable_block 与 payment-calculate 一致 |
| `pricing_breakdown` 字段与单位 | `services/rent_calculator.go:307-333 FormatPricingBreakdownJSON`（分）；`user_rental.go:785-812` | 读源码；D2 重写规则 |
| 权限注册表/角色模板 | `permission_registry.go:90-122`（0–31 已占，新码 32）；`role_templates.go:52-76` | 读源码；R1 断言 |
| 门禁实现现状 | `middleware/permissions.go:189-217`（3 个 `Next()` 放行口） | 读源码；`RequireCusPermStrict` 不复用放行口 |
| 日志模型/响应 | `models.go:389-396`；`order.go:543-555,1537-1735` | 读源码；R2 断言 detail JSON 对象 |
| 测试库夹具 | `testfixtures/db.go:298-355`；`scripts/check-test-fixtures.sh` | 读源码；R3 断言 |
| 迁移编号 | `backend/database/migrations/` 最新 `20261215001`（#3521 已占用）→ 本单 `20261217001` | `ls` 实测 + `TestMigrationVersionsUnique3299` 版本唯一约束 |
| 新端点登记 | 新端点按「方法 + 路径分离」书写，`scripts/api-endpoint-check.sh --check` 对既有端点 0 未知 | 自检输出记录于 Work Summary |

**差异核对与损坏输入拒绝**

- 用户实际支付金额以 `rentOrderPayableCents` 为唯一口径；改后 `payment-calculate`、prepay 新建记录金额与订单应付不一致 → R2/R6 红；
- `fee_detail` payable_block 租金/物流费与订单/PB 不一致 → R2 红；
- 非 reserved 状态 → 409；负金额/空原因/无变化 → 400；跨 scope → 404；无权限 → 403；
- 旧 pending 记录未关闭、旧金额回调被接受 → R6 红；
- 非法 JSON detail 写入失败/接口返回字符串 → R2 红；
- 迁移缺 up/down、未登记 `defaultMigrationArtifacts`、模型缺字段或夹具走裸连接/DDL → R3 红。

**工具预检**

- R1/R2/R6 需测试库（`backend/.env` 的 `POSTGRES_*`）经 `heavy-run.sh` 单条命令锁；R6 需微信支付 stub（`wechatpay.SetClientForTesting`，参照 `payscore_gate_2332_test.go`）。
- R4 需 Node 22；R3/R5 仅静态。
- `scripts/verify-3516.sh` 必须 source `scripts/verify-lib.sh`，用 `verify_lib_provenance 3516` 与 `verify_lib_finish 3516`；所有 token 由 `scripts/contract-tokens.sh --plan docs/evidence/3516/plan.md --verify` 对上本计划合同。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 仅 `reserved` 可改 | `paid` 及之后、`cancelled` 等一律 409/40904；不做支付后调整 | architect | 本计划 accept | 放开其它状态 → R2 负例红 |
| D-2 新权限 `order:amount_edit`（bit 32）仅授 `site_admin`/`site_member` | 其他模板默认不授；可后续经权限管理授予 | architect | 本计划 accept | 加到 merchant_admin 等 → R1 `AUTHZ_MERCHANT_ADMIN_403` 变 0 |
| D-3 新权限生效时机 | 启动同步角色模板到 IAM（`main.go:1312`）；旧 token 不含 bit 32，需重新登录 | architect | 本计划 accept | 旧 token 访问 403 属预期 |
| D-4 严格门禁 `RequireCusPermStrict` | 不复用 `RequireCusPerm` 的 `cus_perm==0`/系统级/bit<0 放行口；未知码或 bit 越界 → 403 | architect | 本计划 accept | 用 `RequireCusPerm` → R1 负例红 |
| D-5 直接编辑金额字段（非调整行） | 改 `orders.deposit/shipping_fee/monthly_rent` + 重写 `pricing_breakdown`（D2 第 7 步算法）；仅 reserved | architect | 本计划 accept | 保留旧 PB → R2 `EDIT_PAYABLE_MATCH` / `EDIT_FEE_DETAIL_MATCH` 变 0 |
| D-6 可编辑字段仅租金/押金/物流费 | `coupon_discount` 不提供人工编辑（保持优惠码支付流程维护；manual coupon/point changes 另立） | architect | 本计划 accept | 加入 coupon_discount 而不重定义支付语义 → 审计风险，须回 Architect |
| D-7 日志逐项明细 | `order_logs.detail` JSONB 对象（items/totals/reason/operator/request_id）+ `audit_logs.details` 同份；未变化项不出现；API 返回 detail 为对象 | architect | 本计划 accept | 缺 detail 或返回字符串 → R2 红 |
| D-8 幂等 | 行锁后按 `order_logs.detail->>'request_id'` 查重；命中返回原结果不重复写入 | architect | 本计划 accept | 不去重 → R2 `EDIT_IDEMPOTENT` 变 0 |
| D-9 支付权威金额与旧会话 | rent prepay 在有 PB 时按 `rentOrderPayableCents` 服务端价建单（忽略客户端金额）；改价关闭旧 pending `order_payment_records` 并尽力 CloseOrder；回调拒绝 closed/旧金额记录；无 PB 历史/测试夹具保留客户端金额兜底 | architect | 本计划 accept | prepay 仍用客户端金额 → R6 红 |
| D-10 押金人工改价与档位 | 改押金时清空 `orders.deposit_tier`；prepay 仅在 `deposit_tier != ''` 时应用 `req.DepositTier` 覆盖；`deposit_full/reduced` 快照保留 | architect | 本计划 accept | 档位仍覆盖 → R6 `PAY_DEPOSIT_TIER_NO_OVERRIDE` 变 0 |
| D-11 **UI static exemption（Owner 豁免）** | PC 无 jsdom/vitest；R4 用源码结构断言（`node --test`）+ ESLint，Architect/Owner 静态豁免，沿用 #3428 先例 | architect | 本计划 accept | 要求 render 证据 → 先引入 PC 测试栈（另立） |
| D-12 依赖 #3515 | `order_scope.go`（可见性谓词）与 `OrderDetail.jsx`（页面）来自 #3515；未满足前 `/work` HOLD，不局部补丁 | architect | 本计划 accept | 前置未合入 → HOLD |
| D-13 全量 gate 归属 | `Gate Scope: local` + `Gate-Board: #2450`；行级只跑定向测试 | architect | 本计划 accept | #2450 关闭 → 重确认看板 |
| D-14 未识别标签 | selector `WARN:CHECK_UNKNOWN_TAG status:accepted/frontend/db-migration` 已登记，不涉及额外检查模块 | architect | 本计划 accept | — |

## Out of Scope

- 已支付及之后状态的金额调整（退款/补缴走现有结算流程；另立）；
- `coupon_discount` 人工编辑、优惠码/积分体系改造、押金档位/免押/支付分规则改造（D-6/D-10 只保证人工改价后的支付一致性）；
- 审批流 / 金额上限 / 操作人双人复核（v1 仅审计，另议）；
- 将新权限授予其它角色（默认仅 `site_admin`/`site_member`；后续可经权限管理）；
- 移动端任何改动（只读取其支付/下单口径）；
- 修改 #3515 的可见性谓词本身（只消费 `applyOrderVisibilityScope`）；
- 修复 `payment_sessions` / `current_payment_session_id` 遗留模型（当前无写入路径，不属本单）。

### Workload

- Size: L
- Basis: 后端 12 文件（权限 registry/templates、middleware、模型、main.go、新 handler+测试、order.go、payment_calculate、wechatpay_prepay、wechatpay_callback、db.go 工件）+ 迁移 up/down 2 文件 + PC 3 文件 + verify 脚本 + 4 份文档 + 6 条证据行；1 个 migration（加列）；1 个新端点；依赖 #3515；R2/R6 需真实测试库与支付 stub
- Confidence: medium（`pricing_breakdown` 重写的 `tier_segments` 精度与 prepay/回调 stub 夹具需实现时以 R2/R6 断言逐分核对；口径已在 D2/D4 固定）

### Files（变更文件清单）

实现：

- `backend/services/permission_registry.go`
- `backend/services/role_templates.go`
- `backend/middleware/permissions.go`
- `backend/models/models.go`
- `backend/main.go`
- `backend/handlers/order_amount_3516.go`
- `backend/handlers/order_amount_3516_test.go`
- `backend/handlers/order.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/wechatpay_callback.go`
- `backend/database/db.go`
- `backend/database/migrations/20261217001_order_logs_detail.up.sql`
- `backend/database/migrations/20261217001_order_logs_detail.down.sql`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/pages/OrderDetail.jsx`
- `frontend-pc/tests/orderAmountEdit-3516.test.mjs`
- `scripts/verify-3516.sh`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `docs/spec/ui/ui.md`
- `docs/cases/lease.md`

证据与簿记：

- `docs/evidence/3516/plan.md`
- `docs/evidence/3516/R1-authz.txt`
- `docs/evidence/3516/R2-apply.txt`
- `docs/evidence/3516/R3-migration.txt`
- `docs/evidence/3516/R4-pc-wiring.txt`
- `docs/evidence/3516/R5-docs.txt`
- `docs/evidence/3516/R6-payment.txt`
- `docs/evidence/3516/evidence.json`
- `docs/evidence/3516/pre-ready-3516.json`

### Dependencies

- #3515

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3516.sh r1`（鉴权）/ `r2`（金额修改/日志/审计）/ `r3`（迁移与工件与夹具守卫）/ `r4`（PC 接线）/ `r5`（文档）/ `r6`（支付金额一致性/旧会话/回调）。
- 受影响命令（P4）：`bash scripts/verify-3516.sh r1`、`bash scripts/verify-3516.sh r2`、`bash scripts/verify-3516.sh r3`、`bash scripts/verify-3516.sh r4`、`bash scripts/verify-3516.sh r5`、`bash scripts/verify-3516.sh r6`、`cd backend && go build ./...`。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3516 --summary-file tmp/pre-ready-3516-summary.md --changed-files tmp/pre-ready-3516-changed.txt --evidence-file docs/evidence/3516/evidence.json --report docs/evidence/3516/pre-ready-3516.json`
- 编译冒烟：`cd backend && go test ./... -run '^$' -count=1`；全量 `go test ./...` 与全量前端构建由 Gate-Board #2450 波次承担（D-13）。

*Model: DeepSeek V4.1 Flash 1214*


