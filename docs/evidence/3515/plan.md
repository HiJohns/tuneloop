## Accepted Plan (Rev 2)

Issue: #3515 — [PC] 订单管理 → 订单详情页：状态驱动的完整详情（金额/日期/状态/日志）
Checks-Index: v1

Tags: code:go, frontend, ui, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,code:go,frontend,ui,doc" --files "backend/handlers/order.go,backend/handlers/merchant_order.go,backend/handlers/order_scope.go,backend/handlers/order_events.go,backend/handlers/agreement.go,backend/handlers/order_detail_scope_3515_test.go,frontend-pc/src/pages/OrderDetail.jsx,frontend-pc/src/pages/OrderManagement.jsx,frontend-pc/src/App.jsx,frontend-pc/src/utils/orderStatus.js,frontend-pc/tests/orderDetail-3515.test.mjs,scripts/verify-3515.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/evidence/3515/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`（cap 后保留 5 个，baseline 三项齐全）。
> `WARN:CHECK_UNKNOWN_TAG status:accepted`、`WARN:CHECK_UNKNOWN_TAG frontend`（状态/框架标签非任务特征）；`WARN:CHECK_CAP dropped=24`（含 `frontend-ui-interaction-check` / `api-path-check` / `contract-check` / `db-migration-check` 等）—— 未选中即不读，改用内联最小步骤：UI 接线由 R2 源码结构断言 + 变异负例覆盖；端点均为既有路由（仅复用、不新增），`scripts/api-endpoint-check.sh --check` 自检；无 DB 迁移。
> 本轮只读：`gh` / `git` / `grep` / `sed` / `awk` / `wc` / 源码与文档阅读。未运行 `go build` / `go test` / `npm` / 全量 pre-ready，未创建 worktree。

## 现状核对（只读，baseline `origin/develop`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | PC 订单管理只有列表，无详情路由与行点击 | `frontend-pc/src/pages/OrderManagement.jsx:73-110`（Table 列、无 onClick）；`frontend-pc/src/App.jsx:784-785` 只有 `/orders/:id/payment` 与 `/orders`，没有 `/orders/:id` |
| 2 | 移动端已有完整状态驱动详情（可作区块/文案对齐基线） | `frontend-mobile/src/pages/OrderDetail.jsx`（1267 行）；`docs/spec/ui/ui.md:3092-3150`（§3.12 员工订单详情页展示项/状态按钮表） |
| 3 | `GET /api/orders/:id` 返回丰富字段，但**不含** `deposit_credit_path` / `credit_state` / `invoice_applied` / `invoice_applied_at` | `backend/handlers/order.go:414-760`（`orderData` 键 `order.go:670-712`）；模型已有列 `backend/models/models.go:246,252,282-283` |
| 4 | `GET /api/orders/:id/logs` 返回分页日志（默认 15、最大 100），`logEntry` 无 `event_label`；移动端 `EVENT_LABELS` 在 3 处重复 | `backend/handlers/order.go:1537,1583-1589,1742-1748`；`frontend-mobile/src/pages/OrderDetail.jsx:51-75`、`components/OrderTimeline.jsx:16-40`、`pages-weapp/order-detail/OrderDetail.jsx:41` |
| 5 | **可见性缺口**：详情/日志只按 `tenant_id` 过滤；`GET /api/orders/:id/agreement` 的员工分支同样只按 `tenant_id` 过滤 | `order.go:424-449`（`GetOrder`）；`order.go:1553-1585`（`GetOrderLogs`）；`agreement.go:701-730`（`loadAgreementOrder`）；对比列表 `merchant_order.go:21-29`：`site_admin`/`site_member` → `orders.org_id = orgID`；#2621 测试 `order_visibility_2621_test.go` 只锁了列表 |
| 6 | PC 状态标签仅 9 个，后端状态常量 15 个 | `OrderManagement.jsx:9-19`（`STATUS_MAP`）；`backend/models/models.go:157-173`（15 个 `OrderStatus*`） |
| 7 | PC 前端无 jsdom/vitest 测试栈；有 `node --test` 源码结构断言先例；PC 已有 `formatBeijingDateTimeShort` 与 `formatCents` | `frontend-pc/package.json`（scripts 无 test）；`frontend-pc/tests/agreementReviewWiring-3428.test.mjs`；`frontend-pc/src/utils/date.js:33`、`frontend-pc/src/utils/money.js:10-13` |
| 8 | 公共乐器详情接口已返回封面/媒体/类别/级别/商户/网点，可补齐乐器区块 | `backend/main.go:215`（`GET /api/public/instruments/:id`）；`backend/handlers/public.go:552-576`（`cover_image`/`images`/`category_name`/`level_name`/`tenant_name`/`site_name`） |
| 9 | PC 现有权限位 `order:read` 用于菜单/路由 | `frontend-pc/src/App.jsx:413`（菜单 `/orders` → `order:read`） |
| 10 | 订单详情「履约」数据源现状：`damage`/`guarantors`/`recommendation_letter`/`transit_info` 在 `GetOrder`；担保协议走 `GET /api/orders/:id/agreement` | `order.go:563-712`；`backend/main.go:777`；`handlers/agreement.go:231-280` |
| 11 | 移动端逾期费含客户端 `dailyRate * days` 估算，仅用于移动端提示；PC 不得复用该算法 | `frontend-mobile/src/pages/OrderDetail.jsx:444-451`；`docs/spec/api/api.md` §6.5 `fee_detail`（服务端单一口径） |

## 变更设计

### D1 后端：订单可见性单一谓词 + 日志事件文案单一来源 + 详情补齐字段

- 新增 `backend/handlers/order_scope.go` 的 `func applyOrderVisibilityScope(q *gorm.DB, ctx context.Context) *gorm.DB`（唯一判定）：
  - `role := middleware.GetBusinessRole(ctx)`；`tenantID := middleware.GetTenantID(ctx)`；`orgID := middleware.GetOrgID(ctx)`；
  - `site_admin` / `site_member`：`tenant_id = tenantID` **且** `org_id = orgID`；`orgID == ""` → fail-closed（`WHERE 1 = 0`，对齐 #2621 D6）；
  - 其他员工角色（`merchant_admin` / `platform_staff` / `system_admin`）：`tenant_id = tenantID`（与现列表一致）；
  - 顾客（`customer`/`USER`）分支不进本 helper（沿用各端点既有 `user_id` 归属过滤）。
- 接线四处，共享同一谓词（禁止各写一份）：
  - `ListMerchantOrders`（`merchant_order.go:21-29`）→ 用 helper 替换内联分支（行为不变，#2621 测试保持绿）；
  - `GetOrder`（`order.go:424-449`）→ staff 角色加 helper（跨 scope 由查询自然 miss → 返回 404，不泄露存在性）；顾客分支与匿名 401 保持；
  - `GetOrderLogs`（`order.go:1553-1585`）→ staff 角色同样按 helper 校验订单归属，跨 scope → 404；
  - `loadAgreementOrder`（`agreement.go:701-730`）→ staff 分支（`tenantID != ""`）改用 helper，避免跨网点员工读取同商户其它网点订单的担保协议；顾客分支保持既有 `user_id` 归属。
- 新增 `backend/handlers/order_events.go` 的 `func orderEventLabel(event string) string`（事件文案单一来源，后端提供 label）：
  - 映射覆盖移动端 `EVENT_LABELS` 的全部事件键：`created=下单`、`paid=已付款`、`pending_shipment=待发货`、`shipped=已发货`、`in_transit=运输中`、`delivered=已收货`、`in_lease=租赁中`、`returning=归还中`、`returned=已归还`、`completed=已完成`、`cancelled=已取消`、`expired=已超期`、`settlement_confirmed=结算确认`、`renewed=已续期`、`pickup_confirmed=已提货`、`damage_assessed=定损完成`、`return_inspected=验货完成`、`reserved=未支付`、`deposit_refunding=押金退款中`、`damage_appealing=定损申诉`、`pending_damage_response=待回应定损`、`transferred=已过户`；另含 #3516 预留事件 `amount_edited=修改金额`；未知事件（含已写入中文文案的 `order_logs.event`）原样返回事件文本。
  - `GetOrderLogs` 的 `logEntry` 新增 `EventLabel string \`json:"event_label"\``，每条 `logs` 记录填充 `EventLabel: orderEventLabel(event)`；PC 只消费 `event_label`，**不得**在 PC 复制 `EVENT_LABELS` 映射。
- `GetOrder` 响应新增 4 个既有模型字段（向后兼容 additive，不新增端点）：`deposit_credit_path`、`credit_state`、`invoice_applied`、`invoice_applied_at`；供 PC 详情「信用免押 / 发票」履约区块只读展示。
- 不新增/不修改任何路由；不修改既有字段语义；响应仅作上述 additive 字段扩展（同步 docs/spec/api/api.md）。

### D2 PC：状态表单一 owner + 详情页 + 路由

- 新增 `frontend-pc/src/utils/orderStatus.js`：
  - `PC_ORDER_STATUS_MAP` 覆盖**全部 15 个状态**（`reserved/paid/pending_shipment/in_transit/shipped/in_lease/returning/returned/completed/cancelled/deposit_refunding/damage_appealing/pending_damage_response/expired/transferred`），每个 `{ color, text }`（文案与移动端 `OrderDetail.jsx` 的 `STATUS_LABELS` 对齐）；
  - `PC_ORDER_NEXT_STEP_MAP` 覆盖全部 15 个状态的只读「下一步提示」文案（如 reserved→等待用户支付、paid/pending_shipment→待发货、in_transit→运输中、shipped→已发货等待签收、in_lease→租赁中、returning→归还中待收货验收、returned→已归还待结算/完成、completed→已完成、cancelled→已取消、deposit_refunding→押金退款中、damage_appealing→定损申诉中、pending_damage_response→待回应定损、expired→已超期、transferred→已过户）；
  - `OrderManagement.jsx` 与 `OrderDetail.jsx` 共用状态表（替换现有 9 状态 `STATUS_MAP`）；PC 侧**不**定义任何 `EVENT_LABELS` 事件文案映射。
- 新增 `frontend-pc/src/pages/OrderDetail.jsx`（路由 `/orders/:id`，只读）：
  1. 头部：返回按钮、订单号（`order_no || id`）、状态 Tag（15 状态表）、下一步提示、下单时间 `created_at`、支付时间 `paid_at`；
  2. 逾期提示（仅 `status ∈ {in_lease, expired}` 且 `end_date` 严格早于北京时间当日）：显示超期提示；天数/金额取 `fee_detail.payable_block.overdue_fee.days/amount`，**禁止**按移动端 `dailyRate * overdueDays` 自算逾期费；
  3. 乐器：调用既有 `GET /api/public/instruments/:id`（`instrument_id`）取封面/媒体/`category_name`/`level_name`/`tenant_name`/`site_name`，失败时回退订单字段 `instrument_sn`/`instrument_name`/`instrument_category`/`level`/`merchant_name`；只读展示 SN、类别、级别、商户、网点；
  4. 客户：`user_name`、`user_phone`、`user_email`、`delivery_address`（JSON 字符串解析为可读地址，不做金额处理）、`user_id_verify_status`；若响应含 `transit_info`（受控商户）展示中转网点信息；
  5. 租期：`lease_term`、`start_date`、`end_date`、`delivered_at`、`returned_at`、`actual_rent_days`（服务端派生值，不前端重算）；
  6. 金额明细：直接渲染 `fee_detail` 三段（`paid_block` / `payable_block` / `net_block`）：合同租金/阶梯明细/优惠券抵扣/押金/续费、实际租金/阶梯/优惠券/逾期费/物流费/小计/折后应付、应退款/应补缴；金额只用 `formatCents`（`utils/money.js`）做分→元两位小数格式化，**前端不做任何金额算术**（禁止 `reduce` 求和、禁止 `dailyRate * days`、禁止自行算净额/补缴额）；`fee_detail.settled` 控制结算块；另展示 `settlement`（退款方式/退款状态/需补缴 `payable_shortfall`）；`payment_records`/`refund_records` 在 `status ∈ {completed, returned}` 且存在记录时展示（对齐移动端），金额仅逐条 `formatCents`，不汇总；
  7. 履约（字段存在才显示）：
     - `damage`（`GetOrder` 在 `pending_damage_response`/`damage_appealing` 返回）：定损金额/说明/照片/状态只读展示，不渲染接受/拒绝按钮；
     - 担保人/推荐信：`deposit_waived` 时展示 `guarantors` + `recommendation_letter` 链接；
     - 担保协议：调用既有 `GET /api/orders/:id/agreement`，`required=true` 时展示只读协议卡片（状态徽标 5 态文案 + 后端 `message` + `rejected` 驳回原因），不提供上传/审核入口；
     - 信用免押：`deposit_credit_path === 'payscore'`（或 `credit_state` 非空）时展示 `deposit_credit_path` + `credit_state` 中文状态；
     - 发票：`invoice_applied` 为 true 显示「已申请发票」（附 `invoice_applied_at`），false 显示「未申请发票」；
  8. 日志时间线：循环分页调用既有 `GET /api/orders/:id/logs?page=N&pageSize=100` 直到累计达到 `total`，展示全量日志（不使用 `GetOrder` 内嵌截断 `order_logs`）；事件文案取后端 `log.event_label || log.event`（**PC 不显式维护事件映射表**）；时间使用 `formatBeijingDateTimeShort(log.time || log.created_at)`（与移动端同 helper 语义）；`operator === 'system'` 显示「系统」；`log.detail` 若存在必须原样渲染：字符串直接显示；对象优先渲染 `detail.items[]`（`label` + `formatCents(before_cents)` → `formatCents(after_cents)`，仅格式化不重算）及 `reason_text`/`total_before_cents`/`total_after_cents`，其余键回退 JSON 字符串展示，不得丢弃；
  - 只读页面：**无写操作按钮、无 POST/PUT/DELETE 调用**；仅展示状态与下一步提示。
  - 错误态：404 显示「订单不存在或无权查看」；401 由既有 `api` 拦截器跳登录；加载中 Skeleton；`/agreement` 请求失败按无协议卡片降级不阻塞主内容。
- `frontend-pc/src/pages/OrderManagement.jsx`：
  - 订单号列渲染为链接/按钮，行（或订单号链接）点击 `navigate('/orders/' + id)`；
  - 列表筛选态同步到 URL query（`status`/`sn`/`start_date`/`end_date`/`page`，`useSearchParams` 或 history replace），详情页返回按钮 `navigate(-1)` 或返回 `/orders` + 当前 query，保证返回不丢筛选；
  - 操作列保留（debug 模式「调试订单」Modal 与 `PUT /api/orders/:id/admin-update` 不变）。
- `frontend-pc/src/App.jsx`：新增 `<Route path="/orders/:id" element={<ProtectedRoute requiredPermission={{ cusPermCodes: ['order:read'] }}><OrderDetail /></ProtectedRoute>} />`，置于 `/orders` 与 `/orders/:id/payment` 附近。

### D3 文档同步

- `docs/spec/ui/ui.md`：新增「PC 订单详情（订单管理 → 详情）」小节：入口/路由 `/orders/:id`、7 个区块、15 状态表（状态标签 + 下一步提示 + 条件区块表）、只读边界、金额不重算口径、事件文案由后端 `event_label` 提供、结构化日志 `detail` 展示规则、协议卡片只读。
- `docs/spec/api/api.md`：`GET /api/orders/:id`、`GET /api/orders/:id/logs`、`GET /api/orders/:id/agreement` 增加可见性口径说明（`site_admin/site_member` 仅本 org 订单；`merchant_admin` 租户；顾客仅本人；跨 scope 404）；记录 `GetOrder` additive 字段（`deposit_credit_path`/`credit_state`/`invoice_applied`/`invoice_applied_at`）与 `GetOrderLogs` `event_label` 字段。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端可见性单一谓词与 additive 字段/事件文案：同 org 200、跨 org 详情/日志/协议 404、顾客他人 404、匿名 401、列表 #2621 回归、event_label 映射、credit/invoice 字段返回 | `backend/handlers/order_scope.go`、`backend/handlers/order_events.go`、`backend/handlers/order.go`、`backend/handlers/merchant_order.go`、`backend/handlers/agreement.go`、`backend/handlers/order_detail_scope_3515_test.go` | `GET /api/orders/:id`、`GET /api/orders/:id/logs`、`GET /api/orders/:id/agreement`、`GET /api/merchant/orders` | 双网点员工（site_member，oid=orgA）/ 商户管理员 / 顾客 / 匿名 | linux（Go handler 单测 + 真实测试库） | `SCOPE_DETAIL_SAME_ORG=200`、`SCOPE_DETAIL_CROSS_ORG=404`、`SCOPE_LOGS_SAME_ORG=200`、`SCOPE_LOGS_CROSS_ORG=404`、`SCOPE_AGREEMENT_CROSS_ORG=404`、`SCOPE_DETAIL_USER_OTHER=404`、`SCOPE_DETAIL_ANON=401`、`SCOPE_LIST_2621_OK=1`、`EVENT_LABEL_MAP_OK=1`、`DETAIL_CREDIT_INVOICE_FIELDS=1`、`GO_BUILD_RC=0`，末行 `RESULT: PASS` | `docs/evidence/3515/R1-order-scope.txt` |
| R2 PC 详情页接线、状态覆盖与只读/不重算断言（源码结构断言 + 注入负例：路由注册、15 状态表、fee_detail 三段、全量日志、event_label 来源、结构化明细、入口与筛选保留、只读、无金额重算） | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/pages/OrderManagement.jsx`、`frontend-pc/src/App.jsx`、`frontend-pc/src/utils/orderStatus.js`、`frontend-pc/tests/orderDetail-3515.test.mjs` | `node --test tests/orderDetail-3515.test.mjs` | 静态源码装配 + 负例片段（PC 无 jsdom/vitest，UI 静态豁免） | linux（Node 22，无浏览器） | `PC_ROUTE_ORDER_DETAIL=1`、`PC_STATUS_COUNT=15`、`PC_FEE_BLOCKS=3`、`PC_LOG_FETCH=1`、`PC_LOG_DETAIL_RENDER=1`、`PC_EVENT_LABEL_SOURCE=1`、`PC_LIST_ENTRY=1`、`PC_AGREEMENT_CARD=1`、`PC_INSTRUMENT_INFO=1`、`PC_READONLY=1`、`PC_NO_AMOUNT_RECOMPUTE=1`、`PC_MUTATION_RED=1`，末行 `RESULT: PASS` | `docs/evidence/3515/R2-pc-wiring.txt` |
| R3 PC 静态检查：变更文件 ESLint 无 `no-undef` 错误 + `npm run build` 成功 | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/pages/OrderManagement.jsx`、`frontend-pc/src/App.jsx`、`frontend-pc/src/utils/orderStatus.js` | `npx eslint <changed-files> -f json` + `npm run build` | 干净工作树 | linux（Node 22） | `PC_ESLINT_NOUNDEF=0`、`PC_BUILD_RC=0`，末行 `RESULT: PASS` | `docs/evidence/3515/R3-pc-build.txt` |
| R4 文档契约同步：ui.md 新增 PC 订单详情小节（15 状态 + 区块 + 只读 + 不重算）、api.md 可见性口径与 additive 字段/event_label | `docs/spec/ui/ui.md`、`docs/spec/api/api.md` | `bash scripts/verify-3515.sh r4` | 干净工作树 | linux（静态 grep） | `DOC_UI_PC_DETAIL=1`、`DOC_UI_STATUS_ROWS=15`、`DOC_API_SCOPE=1`、`DOC_API_FIELDS=1`，末行 `RESULT: PASS` | `docs/evidence/3515/R4-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 测试库：租户 T、网点 orgA/orgB 各 1 单（`orderA`/`orderB`），`orderA` 含 agreement 记录；`site_member` JWT `oid=orgA`；`merchant_admin` 同租户；`USER` 他人；匿名 | `bash scripts/verify-3515.sh r1` | `docs/evidence/3515/R1-order-scope.txt` | `SCOPE_DETAIL_SAME_ORG=200`；`SCOPE_DETAIL_CROSS_ORG=404`；`SCOPE_LOGS_SAME_ORG=200`；`SCOPE_LOGS_CROSS_ORG=404`；`SCOPE_AGREEMENT_CROSS_ORG=404`；`SCOPE_DETAIL_USER_OTHER=404`；`SCOPE_DETAIL_ANON=401`；`SCOPE_LIST_2621_OK=1`；`EVENT_LABEL_MAP_OK=1`；`DETAIL_CREDIT_INVOICE_FIELDS=1`；`GO_BUILD_RC=0`；末行 `RESULT: PASS` | 去掉 `applyOrderVisibilityScope` 的 org 条件 → `SCOPE_DETAIL_CROSS_ORG` 变 200；`GetOrderLogs` 不接 helper → `SCOPE_LOGS_CROSS_ORG` 变 200；agreement 不接 helper → `SCOPE_AGREEMENT_CROSS_ORG` 变 200；不返回新增字段 → `DETAIL_CREDIT_INVOICE_FIELDS` 变 0；不返回 event_label → `EVENT_LABEL_MAP_OK` 变 0 |
| R2 | 源码树（真实文件）+ 在内存中注入 6 个变异片段（删路由 / 删一个状态 / 金额前加 `*2` 计算 / 删 detail 渲染 / 在 PC 注入本地 EVENT_LABELS / 加 PUT 写调用） | `bash scripts/verify-3515.sh r2` | `docs/evidence/3515/R2-pc-wiring.txt` | `PC_ROUTE_ORDER_DETAIL=1`；`PC_STATUS_COUNT=15`；`PC_FEE_BLOCKS=3`；`PC_LOG_FETCH=1`；`PC_LOG_DETAIL_RENDER=1`；`PC_EVENT_LABEL_SOURCE=1`；`PC_LIST_ENTRY=1`；`PC_AGREEMENT_CARD=1`；`PC_INSTRUMENT_INFO=1`；`PC_READONLY=1`；`PC_NO_AMOUNT_RECOMPUTE=1`；`PC_MUTATION_RED=1`；末行 `RESULT: PASS` | 删除 App.jsx 路由行 → `PC_ROUTE_ORDER_DETAIL` 变 0；删状态表一行 → `PC_STATUS_COUNT` 变 14；引入金额重算（对 fee 值做 `*`/`/` 运算或 reduce 求和）→ `PC_NO_AMOUNT_RECOMPUTE` 变 0；删 `detail` 渲染 → `PC_LOG_DETAIL_RENDER` 变 0；PC 定义本地 `EVENT_LABELS` → `PC_EVENT_LABEL_SOURCE` 变 0 |
| R3 | 变更的 4 个 PC 源文件 | `bash scripts/verify-3515.sh r3` | `docs/evidence/3515/R3-pc-build.txt` | `PC_ESLINT_NOUNDEF=0`；`PC_BUILD_RC=0`；末行 `RESULT: PASS` | 引入未定义变量 → `PC_ESLINT_NOUNDEF` 大于 0；引入语法错误 → `PC_BUILD_RC` 非 0 |
| R4 | `docs/spec/ui/ui.md`（新增章节）+ `docs/spec/api/api.md`（可见性口径 + 字段说明） | `bash scripts/verify-3515.sh r4` | `docs/evidence/3515/R4-docs.txt` | `DOC_UI_PC_DETAIL=1`；`DOC_UI_STATUS_ROWS=15`；`DOC_API_SCOPE=1`；`DOC_API_FIELDS=1`；末行 `RESULT: PASS` | 删除 ui.md PC 小节 → `DOC_UI_PC_DETAIL` 变 0；删一个状态行 → `DOC_UI_STATUS_ROWS` 变 14；删 api.md 口径句 → `DOC_API_SCOPE` 变 0；删字段说明 → `DOC_API_FIELDS` 变 0 |

### Assertions

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3515`），`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3515` 调 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **UI 行说明**：PC 前端无 jsdom/vitest 测试栈（`frontend-pc/package.json` 无 test 依赖），R2 采用**源码结构断言**（`node --test` + 变异负例）+ R3 ESLint/build（先例 `frontend-pc/tests/agreementReviewWiring-3428.test.mjs`）；Decision Lock 记 Architect 静态豁免（Owner 豁免 / UI static exemption）。
- **negative（全局）**：产物出现未带 `-run` 的全量 `go test` 行或 `FULL_SUITE_EXIT=` → pre-ready P20 判红（本单行级只跑定向测试）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3515.sh r1 > docs/evidence/3515/R1-order-scope.txt` | `docs/evidence/3515/R1-order-scope.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SCOPE_DETAIL_SAME_ORG=200`、`SCOPE_DETAIL_CROSS_ORG=404`、`SCOPE_LOGS_SAME_ORG=200`、`SCOPE_LOGS_CROSS_ORG=404`、`SCOPE_AGREEMENT_CROSS_ORG=404`、`SCOPE_DETAIL_USER_OTHER=404`、`SCOPE_DETAIL_ANON=401`、`SCOPE_LIST_2621_OK=1`、`EVENT_LABEL_MAP_OK=1`、`DETAIL_CREDIT_INVOICE_FIELDS=1`、`GO_BUILD_RC=0` | 11 个 token 取上述值 | 去掉 org 过滤 → `SCOPE_DETAIL_CROSS_ORG=200`；日志不接 helper → `SCOPE_LOGS_CROSS_ORG=200`；协议不接 helper → `SCOPE_AGREEMENT_CROSS_ORG=200`；缺字段 → `DETAIL_CREDIT_INVOICE_FIELDS=0`；缺 event_label → `EVENT_LABEL_MAP_OK=0` | dev |
| R2 | `bash scripts/verify-3515.sh r2 > docs/evidence/3515/R2-pc-wiring.txt` | `docs/evidence/3515/R2-pc-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ROUTE_ORDER_DETAIL=1`、`PC_STATUS_COUNT=15`、`PC_FEE_BLOCKS=3`、`PC_LOG_FETCH=1`、`PC_LOG_DETAIL_RENDER=1`、`PC_EVENT_LABEL_SOURCE=1`、`PC_LIST_ENTRY=1`、`PC_AGREEMENT_CARD=1`、`PC_INSTRUMENT_INFO=1`、`PC_READONLY=1`、`PC_NO_AMOUNT_RECOMPUTE=1`、`PC_MUTATION_RED=1` | 12 个 token 取上述值 | 删路由 → `PC_ROUTE_ORDER_DETAIL=0`；删状态 → `PC_STATUS_COUNT=14`；金额重算 → `PC_NO_AMOUNT_RECOMPUTE=0`；删 detail 渲染 → `PC_LOG_DETAIL_RENDER=0`；本地 EVENT_LABELS → `PC_EVENT_LABEL_SOURCE=0`；加写操作 → `PC_READONLY=0` | dev |
| R3 | `bash scripts/verify-3515.sh r3 > docs/evidence/3515/R3-pc-build.txt` | `docs/evidence/3515/R3-pc-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_NOUNDEF=0`、`PC_BUILD_RC=0` | 2 个 token 取上述值 | 注入未定义变量 → `PC_ESLINT_NOUNDEF` 大于 0；语法错误 → `PC_BUILD_RC` 非 0 | dev |
| R4 | `bash scripts/verify-3515.sh r4 > docs/evidence/3515/R4-docs.txt` | `docs/evidence/3515/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_PC_DETAIL=1`、`DOC_UI_STATUS_ROWS=15`、`DOC_API_SCOPE=1`、`DOC_API_FIELDS=1` | 4 个 token 取上述值 | 删 ui.md 小节 → `DOC_UI_PC_DETAIL=0`；删状态行 → `DOC_UI_STATUS_ROWS=14`；删字段说明 → `DOC_API_FIELDS=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3515/R1-order-scope.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3515/R2-pc-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3515/R3-pc-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3515/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3515/pre-ready-3515.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go handler 定向测试（真实测试库 + IAM stub） |
| R2 | static | 源码结构断言（node --test）+ 变异负例（PC 无 jsdom/vitest） |
| R3 | build | ESLint + vite build |
| R4 | static | 文档契约 grep |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 订单状态全集 | `backend/models/models.go:157-173`（15 常量） | 逐条列出，PC 状态表必须 15 条 |
| 详情/日志响应字段 | `backend/handlers/order.go:414-760`（`orderData` 键）、`order.go:1537-1770`（`GetOrderLogs`） | 读源码；计划只引用已存在字段与明确 additive 字段 |
| 信用免押/发票模型列 | `backend/models/models.go:246,252,282-283`（`DepositCreditPath`/`CreditState`/`InvoiceApplied`/`InvoiceAppliedAt`） | 逐字段核对；无 migration |
| 可见性口径 | `merchant_order.go:21-29`（列表）+ `order_visibility_2621_test.go`（#2621 回归）+ `agreement.go:701-730` | 读源码 + 测试 |
| 日志事件文案基线 | `frontend-mobile/src/pages/OrderDetail.jsx:51-75`、`components/OrderTimeline.jsx:16-40` | 逐键列出；后端映射为唯一来源 |
| 移动端区块/条件 | `frontend-mobile/src/pages/OrderDetail.jsx`（状态条件、`fee_detail` 三段渲染、`EVENT_LABELS`） | 读源码作为区块对齐基线 |
| 乐器展示字段 | `backend/main.go:215` + `backend/handlers/public.go:552-576` + `frontend-mobile/src/components/InstrumentInfo.jsx` | 确认封面/媒体/级别/商户/网点字段 |
| 协议状态载荷 | `backend/main.go:777` + `backend/handlers/agreement.go:231-280` | 确认 `required/status/message/agreement.reject_reason` |
| PC 前端测试栈 | `frontend-pc/package.json`（无 test 脚本/vitest）+ `frontend-pc/tests/agreementReviewWiring-3428.test.mjs` | 确认 node --test 先例 |
| PC 路由/权限位/工具 | `frontend-pc/src/App.jsx:413,784-785`、`frontend-pc/src/utils/date.js:33`、`frontend-pc/src/utils/money.js:10-13` | 读源码 |
| 端点存在性 | `backend/main.go:215,451,765,766,777` | 运行 `bash scripts/api-endpoint-check.sh --check docs/evidence/3515/plan.md` |

**差异核对与损坏输入拒绝**

- 详情/日志/协议与列表的可见性谓词不一致（现状 #5）→ 本单以列表谓词为唯一权威，统一 helper 对齐；不一致 → R1 红。
- 状态表少于 15 / 下一步提示少于 15 → R2 `PC_STATUS_COUNT` 不等于 15 红。
- 前端出现金额算术（对 fee 字段 `*`/`/`/`reduce` 求和/`dailyRate * days` 估算逾期费）→ `PC_NO_AMOUNT_RECOMPUTE` 红（只允许纯格式化 `formatCents`，由共享 `formatCents` 承担；该函数属展示常量换算，列入白名单 token 判定）。
- PC 出现本地 `EVENT_LABELS` 映射或直接 `EVENT_LABELS[...]` → `PC_EVENT_LABEL_SOURCE` 红；PC 只消费后端 `event_label`。
- 日志 `detail` 被丢弃（仅渲染 event_label/time）→ `PC_LOG_DETAIL_RENDER` 红。
- 文档与实现漂移 / 缺 additive 字段说明 → R4 红。

**工具预检**

- R1 需要测试库（`backend/.env` 的 `POSTGRES_*`，与既有 handler 测试一致）；经 `heavy-run.sh` 单条命令锁；
- R2/R3 需要 Node 22（nvm）；`npx eslint` 用 `frontend-pc/eslint.config.mjs`；
- R4 仅 `grep`/`awk`。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 可见性单一谓词 | 列表/详情/日志/协议员工分支共用 `applyOrderVisibilityScope`；`site_admin/site_member` 仅本 `org_id`，`orgID` 空 fail-closed | architect | 本计划 accept | 任一入口自写过滤 → R1 负例红 |
| D-2 PC 详情只读 | 本单无写操作按钮、无 POST/PUT/DELETE（操作迁移另立单）；debug 调试按钮保留在列表 | architect | 本计划 accept | 若要求动作按钮 parity → 范围变更，回 `/analyze` |
| D-3 金额不重算 | PC 只渲染 `fee_detail` 与 `settlement` 服务端值（分→元两位小数纯格式化）；不做加减乘除、不 reduce 求和、不 `dailyRate * days` 估算逾期费 | architect | 本计划 accept | 出现重算 → R2 `PC_NO_AMOUNT_RECOMPUTE=0` |
| D-4 日志事件文案单一来源 | 后端 `orderEventLabel` 提供 `event_label`（覆盖移动端 EVENT_LABELS 全部键 + `amount_edited`）；PC 只消费 `event_label`，禁止在 PC 复制/另造 `EVENT_LABELS` | architect | 本计划 accept | PC 本地映射 → R2 `PC_EVENT_LABEL_SOURCE=0` |
| D-5 全量日志来源 | 详情页日志循环分页调用 `GET /api/orders/:id/logs`（pageSize=100）至 `total`；`order_logs`（`GetOrder` 内嵌截断）不用于 PC 时间线 | architect | 本计划 accept | 用 15 条截断日志 → R2 `PC_LOG_FETCH=0` |
| D-6 **UI 静态豁免（Owner 豁免 / UI static exemption）** | PC 无 jsdom/vitest；本单 UI 行采用源码结构断言 + 变异负例 + ESLint/build，Architect 豁免（owner static exemption，沿用 #3428 先例） | architect | 本计划 accept | 若审计要求 render 级证据 → 需先引入 PC 测试栈（另立） |
| D-7 全量 gate 归属 | 本单 `Gate Scope: local` + `Gate-Board: #2450`；行级只跑定向测试；全量产物体现在批次波次 | architect | 本计划 accept | 若 #2450 关闭 → 重新确认看板 |
| D-8 跨端差异 | PC 与移动端无功能差异需求（PC 只读镜像），不涉及 `docs/cases/h5-weapp-differences.md` | architect | 本计划 accept | 发现需登记的差异 → 回 Architect |
| D-9 Additive 响应字段 | `GetOrder` 追加 `deposit_credit_path`/`credit_state`/`invoice_applied`/`invoice_applied_at`；不新增端点、不改既有字段语义；同步 api.md | architect | 本计划 accept | 缺字段 → R1 `DETAIL_CREDIT_INVOICE_FIELDS=0`；破坏性变更 → 范围变更 |
| D-10 乐器卡片数据源 | `GET /api/public/instruments/:id` 取封面/媒体/级别/商户/网点，失败回退订单字段 | architect | 本计划 accept | 缺公共请求或字段回退 → R2 `PC_INSTRUMENT_INFO=0` |
| D-11 担保协议只读卡片 | `GET /api/orders/:id/agreement` 只读展示，`required=false` 不渲染；员工分支接可见性 helper | architect | 本计划 accept | 缺卡片或可写入口 → R2 `PC_AGREEMENT_CARD=0`/`PC_READONLY=0`；协议越权 → R1 `SCOPE_AGREEMENT_CROSS_ORG` 非 404 |
| D-12 状态驱动矩阵 | 15 状态均能打开详情；状态标签、下一步提示、条件区块（逾期提示、收支明细、定损、协议、信用免押、发票）以 ui.md 固化矩阵为准 | architect | 本计划 accept | 缺状态或区块条件不符 → R2 `PC_STATUS_COUNT` 红 |
| D-13 结构化日志明细 | `log.detail` 原样渲染：字符串直接显示；对象渲染 `items[]`（label + 前后金额格式化）与 `reason_text` 等；不得丢弃 | architect | 本计划 accept | 丢弃 detail → R2 `PC_LOG_DETAIL_RENDER=0` |
| D-14 无 DB 迁移 | credit/invoice 列已存在模型，无 migration/DDL | architect | 本计划 accept | 出现 migration → 回 Architect |

## Out of Scope

- 移动端（H5/weapp）任何改动（除复用其展示口径作为基线）与移动端操作按钮迁移到 PC（发货/收货/退款/取消/定损等）；
- 订单金额编辑（#3516 独立单；本单只为详情页金额区预留位置并通用渲染其 `detail` 日志明细）；
- 新增端点或破坏性 API 契约变更（仅允许 D-4/D-9 的向后兼容 additive 字段；不新增路由）；
- 数据库迁移、调试面板（`debug_mode` 下的 `admin-update`）行为变更；
- 引入 PC 端 jsdom/vitest 测试基础设施。

### Workload

- Size: M
- Basis: 后端 6 文件（可见性 helper + 事件文案 helper + order/merchant_order/agreement 接线 + 1 新测试）+ PC 4 文件（新详情页/状态表/列表/路由）+ 1 个 PC 测试 + 1 个 verify 脚本 + 2 份文档 + 4 条证据行；无 migration，无新端点，无跨仓依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `backend/handlers/order_scope.go`
- `backend/handlers/order_events.go`
- `backend/handlers/order.go`
- `backend/handlers/merchant_order.go`
- `backend/handlers/agreement.go`
- `backend/handlers/order_detail_scope_3515_test.go`
- `frontend-pc/src/utils/orderStatus.js`
- `frontend-pc/src/pages/OrderDetail.jsx`
- `frontend-pc/src/pages/OrderManagement.jsx`
- `frontend-pc/src/App.jsx`
- `frontend-pc/tests/orderDetail-3515.test.mjs`
- `scripts/verify-3515.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`

证据与簿记：

- `docs/evidence/3515/plan.md`
- `docs/evidence/3515/R1-order-scope.txt`
- `docs/evidence/3515/R2-pc-wiring.txt`
- `docs/evidence/3515/R3-pc-build.txt`
- `docs/evidence/3515/R4-docs.txt`
- `docs/evidence/3515/evidence.json`
- `docs/evidence/3515/pre-ready-3515.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3515.sh r1`（后端 scope/字段/事件文案）/ `r2`（PC 接线）/ `r3`（PC lint+build）/ `r4`（文档）。
- 受影响命令（P4）：`bash scripts/verify-3515.sh r1`、`bash scripts/verify-3515.sh r2`、`bash scripts/verify-3515.sh r3`、`bash scripts/verify-3515.sh r4`、`cd backend && go build ./...`。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3515 --summary-file tmp/pre-ready-3515-summary.md --changed-files tmp/pre-ready-3515-changed.txt --evidence-file docs/evidence/3515/evidence.json --report docs/evidence/3515/pre-ready-3515.json`
- 编译冒烟：`cd backend && go test ./... -run '^$' -count=1`（本单 Go 改动零回归编译检查）；全量 `go test ./...` 与全量前端构建由 Gate-Board #2450 波次承担（D-7）。

*Model: DeepSeek V4.1 Flash 1214*

