## Accepted Plan (Rev 1)

Issue: #3617 — 【bug】有损坏订单的定损确认图片混入其他照片 + 员工端回溯看不到照片记录
Checks-Index: v1

Tags: bug, code:go, api-contract, docs

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go" --files "backend/handlers/order.go,backend/handlers/warehouse.go,backend/handlers/activity_log.go,backend/handlers/damage_photos_3617_test.go,scripts/verify-3617.sh,docs/topics/media/media_directory.md,docs/spec/api/api.md,docs/cases/lease.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`；`WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`。
> 未选模块按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED db-migration-check` 无模型/DDL/migration（复用既有 `instrument_media.object_type/object_id` 列）；`SKIP:CHECK_NOT_SELECTED reachability` 内联核对生产入口 `GET /api/orders/:id`、`GET /api/notifications/:id`、`PUT /api/warehouse/orders/:id/return-inspect`、`GET /api/instruments/:id/activity-log` 均已注册（`backend/main.go`）；`SKIP:CHECK_NOT_SELECTED silent-error-check` 不新增静默吞错；`SKIP:CHECK_NOT_SELECTED core-doc-check` 已在下方核心文档一致性扫描覆盖；`SKIP:CHECK_NOT_SELECTED evidence-provenance` 由 `## Artifact Provenance` 承担；`SKIP:CHECK_NOT_SELECTED frontend-diag` 非 JS 运行时错误/Console 白屏（本单不改前端）；`SKIP:CHECK_NOT_SELECTED enum-validation` 无新业务枚举（仅既有状态字符串与既有 `object_type='order'` 关联）；其余未选模块不涉及。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `rg` / `sed` / selector / plan-lint / contract-tokens；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree、未连数据库。行为证据（R1–R4）由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` `## Core Documents` 与 `docs/topics/media/media_directory.md`、`docs/spec/api/api.md`。两篇核心文档的既有表述未定义「归还验收/归还提交照片与订单的绑定」及 `receiving` 批次的新状态迁移（`→ pending_damage_response`、`→ completed`），且活动日志只写「按订单分组」未写媒体按订单隔离；本计划标记 `[Core Update Required]`，先按 `## Core Update` 修订两篇核心文档，再改代码与测试。`docs/spec/features.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、IAM/微信/H5 差异文档不涉及。H5/weapp 无新增差异（本单不改前端，共用 `StaffInstrumentDetail.jsx` 已渲染 `event.media`）。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `0975fa26a`）

| # | 事实 | 位置（可复现） | 说明 |
|---|---|---|---|
| F1 | 顾客定损面板查询把该乐器**所有历史** `receiving` 图片都返回 | `backend/handlers/order.go:264-282`（`buildDamagePanelData` 查询 `instrument_id = ? AND batch_type = 'receiving' AND file_type = 'image'`，未按订单/报告过滤） | 同一乐器多次租赁/多次验收后，历史订单的验收照片全部混入当前损坏订单的定损确认面板（顾客看到「其他未知照片」）。`GET /api/orders/:id`（`order.go:586-595`）与 `GET /api/notifications/:id` 的 `ref.damage`（`notification.go:165`）共用此函数，两处同病 |
| F2 | `InspectReturn` 写 `receiving` 照片时未绑定订单/报告 | `backend/handlers/warehouse.go:617-643`（创建 `InstrumentMedia` 仅设 `InstrumentID`/`BatchID`/`BatchType`，`ObjectType`/`ObjectID` 留空） | 写入侧没有「本次验收属于哪个订单」的关联，读取侧只能按乐器聚合 → F1 根因。修复后可写 `ObjectType='order'` + `ObjectID=orderID`（列已存在，迁移 `20260702002_add_media_object_fields`） |
| F3 | `ReturnOrder` 写 `returning` 照片时同样未绑定订单 | `backend/handlers/order.go:1098-1121`（`BatchType='returning'`，`ObjectType`/`ObjectID` 留空） | 员工回溯时客户归还照片也无法按订单隔离；与 F2 同族写入路径，本单一并关联订单 |
| F4 | 员工端活动日志状态迁移缺少 returning / pending_damage_response / completed 映射 | `backend/handlers/activity_log.go:35-47`（`statusToBatchType` 只有 `→ returned` / `→ assessed` 指向 receiving，`→ returning` 为空，无 `→ pending_damage_response`，`→ completed` 为空） | 损坏订单验收写入历史 `returning → pending_damage_response`（`warehouse.go:790-799`），无损验收写入 `returning → completed`，客户提交归还写入 `in_lease/expired → returning`；均无 batch_type 命中 → 员工端操作记录显示「无照片」 |
| F5 | 活动日志媒体只按 `batch_type` 聚合，未按订单隔离 | `backend/handlers/activity_log.go:86-104,127-138`（`mediaByBatchType[m.BatchType]` 汇总整个乐器的图片，挂到每个匹配事件） | 即使补上映射，也会把**所有历史订单**的 receiving/returning 照片重复挂到每个订单事件上；需按订单关联优先、历史无关联数据按事件时间窗口回退 |
| F6 | 活动日志媒体 URL 对已带 `/uploads/` 的 `storage_key` 二次加前缀 | `backend/handlers/activity_log.go:98-102`（无条件 `storage.GetURL` → LocalStorage 返回 `/uploads/media/<key>`）；`order.go:275-278` 已有「已带 `/uploads/` 或 `http` 则原样保留」口径 | 新/旧验收照片 `storage_key` 常为 `/uploads/media/xxx.webp`，活动日志会生成 `/uploads/media//uploads/media/xxx.webp`，前端 `<Image src>` 加载失败；即使事件有 media 也看不到照片 |
| F7 | 前端员工详情已按 `event.media` 渲染图片/视频并已有对应事件标签 | `frontend-mobile/src/pages/StaffInstrumentDetail.jsx:15-20`（`in_lease → returning` / `returning → pending_damage_response` / `returning → completed` 标签）；同文件 `343-362` 渲染 `media` 图片/视频；weapp 复用同一 `.jsx`（`pages-weapp/staff-instrument-detail/index.tsx`） | 本单无需改前端/新增 UI 控件；微信与 H5 同步获得修复（仅后端返回数据修正） |
| F8 | 既有测试夹具用「无关联 + 同时间」的 receiving 图片；本单旧数据回退窗口不得翻转既有断言 | `backend/handlers/order_test.go:775-905`（报告 `now()`，媒体 `now()` 无 `object_type/object_id`）；`backend/handlers/state_machine_e2e_test.go` 等 | 采用「报告 `created_at` 前 1 分钟 ~ 后 5 分钟」的 legacy fallback，现有两个面板测试仍 PASS；不修改既有断言，仅新增测试锁定新关联口径与历史隔离 |
| F9 | `instrument_media` 已有 `object_type` / `object_id` 列与索引 | `backend/database/migrations/20260702002_add_media_object_fields.up.sql`、`backend/models/models.go:1249-1265` | 无需新迁移/模型变更；`object_type='order'` 与项目既有用法一致（申诉/审计亦使用 order 类型对象） |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

先按 `## Core Update` 更新 `docs/topics/media/media_directory.md` 与 `docs/spec/api/api.md`（批次迁移与媒体归属口径），并在同批更新 `docs/cases/lease.md` 的定损照片数据源检查点；随后再改后端代码与测试。

### 1.1 写入侧：本次归还/验收照片绑定订单

1. `backend/handlers/warehouse.go`（`InspectReturn`，约 L617-643）：创建 `models.InstrumentMedia` 时写入 `ObjectType: "order"`、`ObjectID: stringPtr(orderID)`（保持 `InstrumentID`、`BatchID`、`BatchType: "receiving"`、`IsDisplay: false`、`SortOrder: i` 不变）。
2. `backend/handlers/order.go`（`ReturnOrder`，约 L1098-1121）：创建 `models.InstrumentMedia` 时写入 `ObjectType: "order"`、`ObjectID: stringPtr(orderID)`（保持 `BatchType: "returning"`、`IsDisplay: false`、`SortOrder: i` 不变）。
3. 不新增 DB 列/迁移/回填；历史行保留空 `object_type/object_id`，读取侧走兼容回退。

### 1.2 顾客定损确认面板：只显示本次验收上传的照片

`backend/handlers/order.go:buildDamagePanelData`（约 L264-282）替换为按订单关联优先的查询逻辑（可提取局部 helper，仅本文件使用）：

1. **主查询（新数据，唯一权威）**：`instrument_media` 中 `tenant_id = order.TenantID`、`object_type = 'order'`、`object_id = order.ID`、`batch_type = 'receiving'`、`file_type = 'image'`，按 `sort_order ASC, created_at ASC` 排序；命中即直接使用（即使同时存在其他订单/历史图片也不混入）。
2. **Legacy 回退（仅当主查询为空且 `damageReport != nil`）**：查询 `tenant_id = order.TenantID`、`instrument_id = order.InstrumentID`、`batch_type = 'receiving'`、`file_type = 'image'`、`(object_type IS NULL OR object_type = '' OR object_id IS NULL)` 且 `created_at >= damageReport.CreatedAt.Add(-1*time.Minute)` 且 `created_at <= damageReport.CreatedAt.Add(5*time.Minute)`，同样按 `sort_order ASC, created_at ASC` 排序。该窗口覆盖 `InspectReturn` 同请求内先建报告、随后写媒体的历史数据，同时排除其他订单/其他时间的 receiving 图片。
3. URL 归一保持既有规则：`storage_key` 已以 `/uploads/` 或 `http` 开头则原样返回，否则前缀 `/uploads/media/`；无照片返回空数组 `[]string{}`。
4. 覆盖入口：`GET /api/orders/:id` 的 `data.damage.photos` 与 `GET /api/notifications/:id` 的 `ref.damage.photos`（共用 `buildDamagePanelData`），响应 key/类型不变。

### 1.3 员工端回溯（活动日志）：展示对应订单照片

`backend/handlers/activity_log.go`：

1. **状态迁移 → batch_type**：新增精确迁移表，优先于既有目标状态后缀表（保留 `statusToBatchType` 作为其他既有迁移的回退；`" → completed"` 保持空串）：
   - `in_lease → returning` → `returning`（客户提交归还照片）
   - `expired → returning` → `returning`
   - `returning → pending_damage_response` → `receiving`（损坏验收定损照片）
   - `returning → completed` → `receiving`（无损坏验收照片）
   - `returning → returned` → `receiving`（历史验收迁移）
   - `returned → assessed` → `receiving`；`pending_damage_response → assessed` → `receiving`（历史定损确认迁移）
   - `deposit_refunding → completed` 等其它完成迁移不命中 `receiving`（避免押金自动关闭事件重复挂验收照片）。
2. **媒体按订单隔离**：查询该乐器媒体时按 `created_at ASC, sort_order ASC` 排序；建立：
   - 已关联媒体：`m.ObjectType == "order" && m.ObjectID != nil` 按 `*m.ObjectID` + `m.BatchType` 分组；
   - 未关联 legacy 媒体：按 `m.BatchType` 分组并保留 `CreatedAt`。
   对每个订单事件（orders 会话内）：
   - 若该订单 + 当前 `batchType` 有已关联媒体 → 只挂这些；
   - 否则挂 **未关联** 且 `|m.CreatedAt - h.ChangedAt| <= time.Hour` 的同 `batchType` 媒体（覆盖历史同请求写入数据）；
   - 属于其他订单的已关联媒体永不挂到当前订单事件；无 `batchType` 的事件不挂媒体。
3. **URL 归一**：若 `StorageKey` 以 `/uploads/` 或 `http` 开头直接使用；否则经 `storage.GetURL(ctx, key)`（返回空则回退 `/uploads/media/<key>`）。禁止对已带 `/uploads/media/` 的 key 二次加前缀。
4. 响应结构保持 `data.sessions[].events[].media[]{url,batch_type,file_type}` 不变；租户隔离查询（`instrument_id = ? AND tenant_id = ?`、orders `tenant_id` 过滤）保持不变。

### 1.4 新增后端测试（红绿实证）

新增 `backend/handlers/damage_photos_3617_test.go`（只用 `testfixtures.SetupTestDB(t)` / `testfixtures.Seed*`，不 `gorm.Open`/局部 DDL/TRUNCATE；所有夹具唯一 SN/ID，`t.Cleanup` 可用）：

- `TestDamagePhotos3617_CustomerPanelScopedToOrder`（R1）：
  - 子用例 A（写入侧 + 新数据读取）：用 `InspectReturn`（损坏 `damage_amount=200`、`photos=[]string{"/uploads/media/3617-new-a.webp","/uploads/media/3617-new-b.webp"}`）走真实 handler 生成 damage_report + media；断言该订单写入的 2 条 `instrument_media` 均为 `object_type='order'`、`object_id=order.ID`、`batch_type='receiving'`、`is_display=false`（`D3617_ORDER_LINK_OK=1`）；再插入同一乐器另一订单的已关联 receiving 图片（`/uploads/media/3617-other.webp`）与一条早期无关联历史 receiving 图片（`/uploads/media/3617-old.webp`，`created_at = report.CreatedAt - 24h`）；通过 `setupTestRouter` + `GET /api/orders/:id` 调用 `GetOrder`：断言 `damage.photos` 恰为本次上传的 2 张且顺序为 `new-a`, `new-b`（`D3617_CURRENT_ONLY=1`），不含 `3617-old.webp`（`D3617_HISTORY_EXCLUDED=1`）与 `3617-other.webp`（`D3617_OTHER_ORDER_EXCLUDED=1`）。
  - 子用例 B（legacy 回退）：新建订单 + `damage_reports`（`CreatedAt=T`），仅插入无关联 receiving 媒体：一张 `T+1s`（`/uploads/media/3617-legacy-near.webp`）与一张 `T-24h`（`/uploads/media/3617-legacy-old.webp`）；调用 `buildDamagePanelData`：断言 `photos` 只含 `3617-legacy-near.webp`（`D3617_LEGACY_WINDOW_OK=1`），负例旧图不出现；并断言报告为 nil 时无关联媒体返回空数组（不泄露全乐器历史）。
- `TestDamagePhotos3617_ActivityLogPerOrder`（R2）：构造同一乐器 3 个订单与 `order_status_history`/`instrument_media`：
  - 订单 A（损坏验收）：关联 `returning` 媒体 1 张（`/uploads/media/3617-ret-a.webp`）到历史 `in_lease → returning`；关联 `receiving` 媒体 2 张（`/uploads/media/3617-recv-a.webp` 等）到历史 `returning → pending_damage_response`；另加订单 B 的已关联 receiving 媒体（`/uploads/media/3617-other-order.webp`）与远端 legacy receiving（`created_at = event.ChangedAt - 24h`）作为负例；再加历史 `deposit_refunding → completed` 事件验证不挂 receiving。
  - 订单 B（无损坏验收）：历史 `returning → completed` + 关联 receiving 1 张。
  - 订单 C（legacy 无关联数据）：历史 `returning → pending_damage_response`，媒体无 `object_type/object_id`，一张 `ChangedAt+30s`、一张 `ChangedAt-24h`。
  - 通过带租户/用户上下文的路由调用 `GET /api/instruments/:id/activity-log`（`GetInstrumentActivityLog`），断言：订单 A `in_lease → returning` 含 `3617-ret-a.webp`（`A3617_RETURN_PHOTOS=1`）；`returning → pending_damage_response` 恰含本次 2 张且不含订单 B/旧图（`A3617_INSPECT_PHOTOS=1`、`A3617_CROSS_ORDER_EXCLUDED=1`）；`deposit_refunding → completed` 的 `media` 为空（`A3617_CLOSURE_NO_RECEIVING=1`）；订单 B `returning → completed` 含其 receiving 图（`A3617_GOOD_INSPECT_PHOTOS=1`）；订单 C legacy 近时图显示、旧图不显示（`A3617_LEGACY_FALLBACK_OK=1`）；返回 URL 为单前缀 `/uploads/media/3617-recv-a.webp` 而非 `/uploads/media//uploads/media/...`（`A3617_URL_NORMALIZED=1`）。
  - 负例：删除关联/回退逻辑的旧实现会让 `returning → pending_damage_response` `media` 为空或拿到 3617-other-order/旧图，任一断言失败。
- 既有回归（R3）：不翻转既有测试；`cd backend && go build ./...` 与定向 `go test ./handlers -run '^TestGetOrder_DamagePanel'`、`^TestInspectReturn_`、`^TestInstrumentMisc_ExplicitScope_2276`、`^TestGetNotificationDetail_DamageRef_` 等由 `scripts/verify-3617.sh r3` 执行；依赖 legacy 窗口的 `TestGetOrder_DamagePanel` / `TestGetOrder_DamagePanel_FromDamageReport` 保持 PASS。

### 1.5 证据 runner：`scripts/verify-3617.sh`

- `source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3617`，末行 `verify_lib_finish 3617`；支持 `r1|r2|r3|r4|all`；`dirty` 统计排除 `docs/evidence/3617` 与 `tmp`（与既有 runner 一致）；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3617/`。
- `r1`：`cd backend && go test ./handlers -run '^TestDamagePhotos3617_CustomerPanelScopedToOrder$' -count=1 -v` → 提取 R1 tokens + `R1_GO_TEST_EXIT=0`，写入 `docs/evidence/3617/R1-damage-photos.txt`。
- `r2`：`cd backend && go test ./handlers -run '^TestDamagePhotos3617_ActivityLogPerOrder$' -count=1 -v` → 提取 R2 tokens + `R2_GO_TEST_EXIT=0`，写入 `docs/evidence/3617/R2-activity-log.txt`。
- `r3`：`cd backend && go build ./...` + 定向回归 `go test ./handlers -run '^TestGetOrder_DamagePanel'`、`-run '^TestGetOrder_DamagePanel_FromDamageReport$'`、`-run '^TestInspectReturn_'`、`-run '^TestInstrumentMisc_ExplicitScope_2276$'`、`-run '^TestGetNotificationDetail_DamageRef_'`，写 `D3617_GO_BUILD_EXIT` / `D3617_REGRESSION_EXIT` 到 `docs/evidence/3617/R3-build-regression.txt`。
- `r4`：对 `docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/cases/lease.md` 做 `grep -F` 静态规则断言（新关联口径、批次迁移、legacy 窗口、只显示本次照片），写 `DOC3617_*` tokens 到 `docs/evidence/3617/R4-docs.txt`。
- 约定：`EXIT 2` 仅用于非法参数/基础设施；任何测试/构建失败发出 `FAIL` 并 `RESULT: FAIL`，不得伪造 token；产物首行为 provenance。

### 1.6 文档同步

- `docs/topics/media/media_directory.md`：批次表 `returning` 行补 `→ returning`；`receiving` 行补 `→ pending_damage_response`、`→ completed`；Two-tier linking 表补 `orders`（`object_type='order'` + `object_id=orders.id` 用于归还/验收照片）；补 data scope 说明「定损面板/活动日志按订单关联优先，legacy 无关联数据按事件/报告时间窗口回退，不再按乐器全量聚合」。
- `docs/spec/api/api.md` §5.10.8：`GET /api/instruments/:id/activity-log` 数据来源补「媒体按订单 `object_type='order'`+`object_id` 隔离；迁移 `in_lease/expired → returning` 显示 `returning`，`returning → pending_damage_response` / `returning → completed` / `returned → assessed` 显示 `receiving`；legacy 无关联媒体按事件 ±1h 回退；URL 统一 `/uploads/media/...`」；并补 `GET /api/orders/:id` / `GET /api/notifications/:id` 的 `damage.photos` 仅本次验收照片口径（详见 lease.md）。
- `docs/cases/lease.md`（#1707/#1708 静态检查点，约 L641-642）：把「order.damage.photos 来自 instrument_media batch_type=receiving」更新为「仅当前订单本次验收：`object_type='order' AND object_id=<order_id>`（legacy 无关联则在 damage_report.CreatedAt 窗口内）」，并增加员工端活动日志照片回溯断言（returning/pending_damage_response/completed 迁移均显示对应订单照片）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/topics/media/media_directory.md` 批次表 / Two-tier linking / 文件归属说明 | `receiving` 仅列 `→ returned, → assessed`；`returning` 列 `→ returned`；Entity-linked 仅列 repair_requests/transit_orders/appeals，未写订单归还/验收照片关联与读取隔离 | `receiving` 增列 `→ pending_damage_response, → completed`；`returning` 的迁移列改为 `→ returning`（+保留历史 `→ returned`）；Entity-linked 表增 `orders`（`object_type='order'` + `object_id=orders.id`）；新增「损坏定损面板与活动日志按订单关联优先，legacy 无关联在时间窗口回退」口径 | #3617 要求定损照片只显示本次上传、员工回溯按订单显示照片；媒体架构核心文档需与实现/测试同批对齐 |
| `docs/spec/api/api.md` §5.10.8 乐器活动日志 + 定损面板照片说明 | 只写「数据来源: order_status_history + instrument_media，按订单分组，按时间排序」，未定义批次迁移映射、按订单隔离与 URL 归一 | 补充 activity-log 的迁移→batch_type（returning / receiving 与新增状态）、媒体按 `object_type='order'/object_id` 隔离、legacy ±1h 回退、URL `/uploads/media/` 归一；补充 `GET /api/orders/:id` / `GET /api/notifications/:id` `damage.photos` 仅本次验收（订单关联优先 + legacy 窗口） | API 契约需与后端可观察行为一致，避免后续实现/前端按旧「全乐器 receiving」口径回归 |

## 被翻转的既有断言

- **既有自动化断言：无翻转**。`TestGetOrder_DamagePanel` 与 `TestGetOrder_DamagePanel_FromDamageReport`（`backend/handlers/order_test.go:775-905`）仍断言 receiving 图片出现；其夹具为「无关联媒体 + `report.CreatedAt` 同一时刻」，由 legacy `report.CreatedAt ± 窗口` 回退覆盖，期望值保持 2 张 / 1 张不变。`TestInstrumentMisc_ExplicitScope_2276` 仅断言 sessions 数量，不涉媒体过滤，保持 PASS。
- **文档化契约变更（需 Core Update）**：`docs/topics/media/media_directory.md` 的 receiving/returning 迁移表与 entity-linking 表、`docs/spec/api/api.md` §5.10.8 数据源口径、`docs/cases/lease.md` 定损照片数据源检查点 → 更新为「本次订单关联优先 + legacy 窗口回退 + 员工日志按订单显示」。依据 = #3617 用户反馈与既有 #1708/#1710「instrument_media 唯一权威」原则，不翻转任何既有业务规则。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客定损确认面板出现其他未知照片 | 同一乐器有多次租赁/验收，当前损坏订单进入 `pending_damage_response`，顾客打开订单详情/定损通知 | `buildDamagePanelData` 仅按 `instrument_id + batch_type=receiving` 查询，未按订单/报告过滤（`order.go:264-282`） | 既有 `TestGetOrder_DamagePanel*` 只放一台乐器的一批 receiving 图片，无历史订单数据 | `ReturnOrder` 写 `returning` 照片同样无订单关联；`GET /api/notifications/:id` 与 `GET /api/orders/:id` 共用同一函数 | 写入侧 `InspectReturn`/`ReturnOrder` 写 `object_type='order'`+`object_id=orderID`；读取侧主查询按订单关联，legacy 按 `report.CreatedAt` 窗口回退 | R1 夹具含本次关联图 + 其他订单关联图 + 24h 前旧图，断言只返本次 2 张；不修时返 3+ 张必红 | R1 独立 token（CURRENT_ONLY / HISTORY_EXCLUDED / OTHER_ORDER_EXCLUDED）+ R3 既有面板回归 |
| 员工端回溯看不到任何照片记录 | 损坏订单验收后员工打开乐器详情「操作记录」，`returning → pending_damage_response` 事件无 media | `statusToBatchType` 无 `→ pending_damage_response`（也无 `→ returning`/`→ completed`），事件 batchType 为空（`activity_log.go:35-47`） | 无 activity-log 媒体断言用例（仅 `TestInstrumentMisc_ExplicitScope_2276` 测 sessions 数） | `in_lease → returning` 客户归还照片；`returning → completed` 无损坏验收照片；历史 `returned → assessed` | `activity_log.go` 精确迁移表 + `statusToBatchType` 回退；`inspect_return` 与 `ReturnOrder` 写入订单关联 | R2 断言三类迁移均出现对应 media；不修时 media 为空必红 | R2 分迁移 token（RETURN/INSPECT/GOOD）+ 回归 `TestInstrumentMisc_ExplicitScope_2276` |
| 员工端活动日志照片重复挂到所有订单/所有事件 | 同一乐器有多个订单，每个 `→ received`/`→ pending_damage_response` 事件都挂整个乐器的 media | 媒体只按 `batch_type` 全局分组，不区分订单（`activity_log.go:97-103,127-138`） | 既有测试只有单订单单事件 | 历史 `returning → returned` / `returned → assessed`；同一 batch_type 跨订单 | 媒体索引改为「订单关联 map + legacy 按时间」，事件优先取本订单关联媒体，其他订单 media 永不挂入 | R2 构造订单 A/B 同乐器 receiving，断言 A 事件不含 B 图片（CROSS_ORDER_EXCLUDED=1）；旧实现必红 | R2 跨订单负例 + 关联字段写入测试 |
| 无损坏验收（`returning → completed`）员工回溯无照片 | 损坏金额=0 的归还验收完成订单 | `statusToBatchType[" → completed"]` 为空且新状态 `completed` 非 receiving 映射 | 同上无 completing 事件媒体断言 | `deposit_refunding → completed`（押金自动关闭）不应挂 receiving | 精确迁移表只映射 `returning → completed → receiving`；后缀表 `→ completed` 保持空 | R2 断言订单 B `returning → completed` 有 receiving media（GOOD_INSPECT_PHOTOS=1），且 `deposit_refunding → completed` 无 media（CLOSURE_NO_RECEIVING=1） | R2 双事件对照（验收完成有图 / 押金关闭无图） |
| 押金自动关闭事件错误显示验收照片 | 损坏订单同意后 `deposit_refunding` 24h 自动关闭写入 `deposit_refunding → completed` | 若只按目标状态把 `→ completed` 一律映射 receiving，则押金关闭事件重复显示验收图 | 同上无事件级断言 | 其他走向 `completed` 的状态机路径 | 使用 `from → to` 精确迁移表，仅 `returning → completed` 映射 receiving；保留后缀表 `→ completed` 为空 | R2 断言 `deposit_refunding → completed` media 数组为空；错误后缀映射会使 CLOSURE_NO_RECEIVING 判为 0 而红 | R2 明确负例 token 纳入合同 |
| 活动日志图片 URL 双重 `/uploads/media/` 前缀导致破裂无法显示 | `storage_key` 已是 `/uploads/media/x.webp`（`InspectReturn`/上传接口返回 URL），`activity_log.go` 仍调用 `storage.GetURL` 再拼前缀 | `activity_log.go:98-102` 未复用 order.go 的 URL 归一判断（`order.go:275-278`） | 既有测试/页面未断言 media URL 值；只看 media 非空会漏 | `buildDamagePanelData` 已有归一（作为正确参照）；其他活动日志媒体（shipping/repair） | 提取/复用 URL 归一：已以 `/uploads/` 或 `http` 开头原样使用，否则 `GetURL` 后回退 `/uploads/media/` | R2 断言返回 URL 等于 `/uploads/media/3617-recv-a.webp` 且不含 `/uploads/media//uploads`（URL_NORMALIZED=1） | R2 URL 负例断言 + 与 order.go 同口径 |
| 历史无关联数据修复后仍显示旧订单照片（回退过宽） | 已存在大量 `object_type/object_id` 为空的旧 `instrument_media`，同一乐器多次验收 | 若 legacy fallback 按乐器全量 receiving 查询，旧照片仍混入；若完全不回退，既有损坏订单现场完全无图 | 既有测试只有当前时刻一批媒体，无跨时间历史 | `ReturnOrder` 历史 returning 照片；活动日志 legacy 事件 | order 面板 legacy 仅取 `damageReport.CreatedAt -1m ~ +5m`；activity-log legacy 仅取事件 `ChangedAt ±1h` 的未关联媒体 | R1 legacy 子用例与 R2 订单 C 子用例：近时图出现、24h 前旧图不出现；过宽/过窄均判红 | R1/R2 legacy 对照夹具 + Decision Lock D4 声明不自动回填 |
| 无 damage_report 时返回全乐器历史照片 | 订单状态异常/报告缺失时顾客访问订单详情 | 若主查询为空后无条件按乐器回退，报告为 nil 时泄露所有历史 | 无报告缺失分支测试 | 其他调用 `buildDamagePanelData` 的通知详情 | `damageReport == nil` 时不执行 legacy 回退，返回空 photos 数组 | R1 子用例断言 report nil 时 photos 长度 0；旧实现泄露必红 | R1 report-nil 负例 + Input Truth 损坏输入规则 |
| 仅修订单详情但通知详情仍泄露旧照片 | 顾客从消息列表打开定损通知详情 | `GET /api/notifications/:id` 的 `ref.damage` 走 `buildDamagePanelData`（`notification.go:165`），若改在 GetOrder 内联另写查询会两处分叉 | 既有 `TestGetNotificationDetail_DamageRef_*` 不含多订单历史照片 | 所有 `damage` 面板消费方（订单详情/消息详情） | 修改共享 `buildDamagePanelData` 唯一入口，不复制查询到 GetOrder/notification | R1 直接通过 GetOrder 验证共享函数；R3 回归 notification 面板测试；架构上单一函数 | 单一数据函数 + R3 `TestGetNotificationDetail_DamageRef_` 回归 |
| 前端误改或新增 weapp 原生标签引入回归 | 若误以为看不到照片是前端问题而改 `StaffInstrumentDetail.jsx` | 前端已有 `event.media` 渲染与事件标签，真实缺陷在后端返回空/坏 URL | 后端活动日志无媒体断言会让故障被误判成前端 | 共用 `.jsx` 在 weapp/H5 同源 | 本单不改前端；只在后端补 media 与 URL 归一 | R2 后端返回正确 media + URL；R3 回归不涉前端构建 | Out of Scope 明确不改前端，Files 不含前端文件 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 顾客定损确认面板只显示本次验收上传照片（写入侧订单关联 + 读取侧主查询/legacy 窗口），并覆盖报告缺失返回空数组 | `backend/handlers/order.go`、`backend/handlers/warehouse.go`、`backend/handlers/damage_photos_3617_test.go` | `PUT /api/warehouse/orders/:id/return-inspect`（InspectReturn）→ `GET /api/orders/:id`（GetOrder 共享 `buildDamagePanelData`） | 同一乐器：当前损坏订单由 InspectReturn 上传 2 张（object_type=order/object_id=order.ID）+ 其他订单关联图 + 24h 前旧图；另 legacy 子用例（T+1s 与 T-24h 无关联图），以及 report=nil 子用例 | backend（Go + PG 测试库） | 当前订单 `damage.photos` 恰为本次 2 张（顺序按 sort_order/created_at），不含其他订单图与旧图；legacy 仅显示报告时间窗口内图片；report=nil 返回空数组 | `bash scripts/verify-3617.sh r1` → `docs/evidence/3617/R1-damage-photos.txt` |
| R2 员工端活动日志按订单显示 returning/receiving 照片（损坏/无损坏/客户归还/legacy 回退），跨订单隔离，押金关闭不挂 receiving，URL 单前缀 | `backend/handlers/activity_log.go`、`backend/handlers/order.go`、`backend/handlers/warehouse.go`、`backend/handlers/damage_photos_3617_test.go` | `GET /api/instruments/:id/activity-log`（GetInstrumentActivityLog） | 同乐器 3 订单：A 损坏（in_lease→returning、returning→pending_damage_response、deposit_refunding→completed）+ B 无损坏（returning→completed）+ C legacy 无关联（近时/24h 旧图）；含跨订单关联 receiving | backend（Go + PG 测试库） | A 归还事件含 returning 图；A 验收事件恰含本单 receiving 2 张不含 B/旧图；B 完成事件含其 receiving 图；C legacy 近时图出现旧图不出现；A 押金关闭事件 media 为空；URL 为 `/uploads/media/...` 单前缀 | `bash scripts/verify-3617.sh r2` → `docs/evidence/3617/R2-activity-log.txt` |
| R3 后端编译与既有回归（面板/收货验收/活动日志租户隔离/通知定损面板）保持 PASS | `backend/handlers/order.go`、`backend/handlers/warehouse.go`、`backend/handlers/activity_log.go`、`scripts/verify-3617.sh` | `cd backend && go build ./...` + 定向 `go test ./handlers -run`（既有测试） | 修后树（fix commit 后、干净工作树） | backend（Go + PG 测试库） | `go build ./...` exit 0；既有 `TestGetOrder_DamagePanel*`、`TestInspectReturn_*`、`TestInstrumentMisc_ExplicitScope_2276`、`TestGetNotificationDetail_DamageRef_*` 全部 PASS（legacy 窗口不翻转旧断言） | `bash scripts/verify-3617.sh r3` → `docs/evidence/3617/R3-build-regression.txt` |
| R4 核心/用例文档同步（媒体归属与批次迁移、activity-log 数据源、定损照片口径） | `docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/cases/lease.md` | `bash scripts/verify-3617.sh r4`（`grep -F` 静态规则断言） | 修后树 | docs（Markdown 静态断言） | media_directory 含 order 关联与 receiving 新迁移 `pending_damage_response/completed`；api.md §5.10.8 含按订单隔离/迁移/legacy ±1h/URL 归一；lease.md 含「仅本次验收照片（订单关联优先 + legacy 窗口）」 | `bash scripts/verify-3617.sh r4` → `docs/evidence/3617/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | handler+PG | 通过真实 `InspectReturn` handler 与 `GetOrder` 路由（`httptest`）执行，PG 测试库夹具含多订单与历史媒体 |
| R2 | handler+PG | 通过真实 `GetInstrumentActivityLog` 路由（`httptest`）执行，PG 测试库夹具含多订单/legacy 媒体与多种状态迁移 |
| R3 | command | `go build ./...` + 定向 `go test ./handlers -run` 既有回归 |
| R4 | static | 三篇文档关键规则 `grep -F` 静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PG 夹具：乐器 SN 唯一；订单 O1 `returning`（damage_amount=200、photos 2 张 `/uploads/media/3617-new-a.webp`、`/uploads/media/3617-new-b.webp`）调用 InspectReturn；同乐器订单 O2 关联 receiving `/uploads/media/3617-other.webp`；O1 早期无关联 receiving `/uploads/media/3617-old.webp`（report.CreatedAt-24h）；legacy 子用例订单 O3 报告 T，无关联媒体 T+1s 与 T-24h；report=nil 子用例 | `bash scripts/verify-3617.sh r1`（InspectReturn → GetOrder `GET /api/orders/:id` 共享 `buildDamagePanelData`） | `docs/evidence/3617/R1-damage-photos.txt` | headers: provenance 首行；row count: 1 个 RESULT 尾行；ID set: `D3617_ORDER_LINK_OK=1` `D3617_CURRENT_ONLY=1` `D3617_HISTORY_EXCLUDED=1` `D3617_OTHER_ORDER_EXCLUDED=1` `D3617_LEGACY_WINDOW_OK=1` `R1_GO_TEST_EXIT=0`；derived values: O1 photos == [new-a, new-b] 恰好 2 张；O3 photos == [legacy-near]；provenance: fix commit 后 dirty=false | O1 photos 含 3617-old/3617-other，或数量≠2，或 legacy 显示 T-24h，或 report=nil 返回非空，或 R1_GO_TEST_EXIT≠0 即 FAIL（修前必现） |
| R2 | PG 夹具：同一乐器订单 A（损坏：关联 returning 1 张 `3617-ret-a.webp` + 关联 receiving 2 张 `3617-recv-a.webp`/`3617-recv-a2.webp`，历史 in_lease→returning、returning→pending_damage_response、deposit_refunding→completed）；订单 B（关联 receiving `3617-recv-b.webp`，历史 returning→completed）；订单 C（legacy 无关联 receiving 在 ChangedAt+30s 与 -24h）；跨订单负例 `3617-other-order.webp` 关联到订单 B 或另一订单，其事件不得出现在 A | `bash scripts/verify-3617.sh r2`（GetInstrumentActivityLog `GET /api/instruments/:id/activity-log`） | `docs/evidence/3617/R2-activity-log.txt` | headers: provenance 首行；row count: 1 个 RESULT 尾行；ID set: `A3617_RETURN_PHOTOS=1` `A3617_INSPECT_PHOTOS=1` `A3617_GOOD_INSPECT_PHOTOS=1` `A3617_CROSS_ORDER_EXCLUDED=1` `A3617_CLOSURE_NO_RECEIVING=1` `A3617_LEGACY_FALLBACK_OK=1` `A3617_URL_NORMALIZED=1` `R2_GO_TEST_EXIT=0`；derived values: A `returning→pending_damage_response` media 集合恰为 2 张本次图；A `deposit_refunding→completed` media 长度 0；URL 以 `/uploads/media/` 开头且不含 `//uploads`；provenance: fix commit 后 dirty=false | A 验收事件为空或含 3617-other-order/旧图，或押金关闭事件出现 media，或 legacy 近时图缺失/旧图出现，或 URL 含 `/uploads/media//uploads`，或 R2_GO_TEST_EXIT≠0 即 FAIL（修前必现空 media/双前缀） |
| R3 | 修后树（fix commit 后、dirty=false）；既有测试夹具（`TestGetOrder_DamagePanel*` 无关联媒体 same-time、`TestInspectReturn_*`、`TestInstrumentMisc_ExplicitScope_2276`、`TestGetNotificationDetail_DamageRef_*`） | `bash scripts/verify-3617.sh r3`（`cd backend && go build ./...` + 定向 `go test ./handlers -run`） | `docs/evidence/3617/R3-build-regression.txt` | headers: provenance 首行；row count: 1 个 RESULT 尾行；ID set: `D3617_GO_BUILD_EXIT=0` `D3617_REGRESSION_EXIT=0`；provenance: fix commit 后 dirty=false | build 或任一既有回归 exit 非 0 即 FAIL |
| R4 | 修后树三篇文档：`docs/topics/media/media_directory.md`、`docs/spec/api/api.md`、`docs/cases/lease.md` | `bash scripts/verify-3617.sh r4`（`grep -F` 规则断言） | `docs/evidence/3617/R4-docs.txt` | headers: provenance 首行；row count: 1 个 RESULT 尾行；ID set: `DOC3617_MEDIA_LINKING_RULE=1` `DOC3617_ACTIVITY_RULE=1` `DOC3617_CASES_RULE=1`；provenance: fix commit 后 dirty=false | 任一文档规则 token 为 0（缺 order 关联/新迁移/按订单隔离/本次照片口径）即 FAIL |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3617` 生成）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；不得出现计划外合同 token；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（出现即该行失败）。
- language：token 统一 `NAME=<整数>`，由 Go 测试 `t.Log`/stdout 发射或 runner `verify_lib_emit` 输出；`RESULT:` 逐字一致。
- derived values：R1 O1 `photos` 恰 2 张本次图；R1 legacy 恰 1 张近时图；R2 A 验收事件恰 2 张本单图、关闭事件 0 张、B 完成事件 1 张、C legacy 恰 1 张近时图；R3 build/regression exit=0；R4 三规则=1。
- provenance：全部产物在 fix commit 之后、`dirty=false` 工作树生成（runner 排除 `docs/evidence/3617` 与 `tmp` 的跟踪文件变更后判定）。
- negative：R1 任一旧图/他单图混入、legacy 窗口失效、report nil 泄露即 FAIL（修前必现）；R2 事件空 media/跨订单混入/关闭事件挂图/URL 双前缀/legacy 失效即 FAIL（修前必现）；R3 build 或回归非 0 即 FAIL；R4 文档规则缺失即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3617.sh r1` | `docs/evidence/3617/R1-damage-photos.txt` | `D3617_ORDER_LINK_OK=1` `D3617_CURRENT_ONLY=1` `D3617_HISTORY_EXCLUDED=1` `D3617_OTHER_ORDER_EXCLUDED=1` `D3617_LEGACY_WINDOW_OK=1` `R1_GO_TEST_EXIT=0` | 同左 | 任一 token 非 1/0，或 O1 photos 含旧图/他单图/数量非 2，或 legacy 显示 T-24h，或 report=nil 非空即 FAIL | dev |
| R2 | `bash scripts/verify-3617.sh r2` | `docs/evidence/3617/R2-activity-log.txt` | `A3617_RETURN_PHOTOS=1` `A3617_INSPECT_PHOTOS=1` `A3617_GOOD_INSPECT_PHOTOS=1` `A3617_CROSS_ORDER_EXCLUDED=1` `A3617_CLOSURE_NO_RECEIVING=1` `A3617_LEGACY_FALLBACK_OK=1` `A3617_URL_NORMALIZED=1` `R2_GO_TEST_EXIT=0` | 同左 | 任一 token 非 1/0，或 A 验收事件为空/混入他单图、押金关闭挂 receiving、legacy 近时图缺失、URL 双前缀即 FAIL | dev |
| R3 | `bash scripts/verify-3617.sh r3` | `docs/evidence/3617/R3-build-regression.txt` | `D3617_GO_BUILD_EXIT=0` `D3617_REGRESSION_EXIT=0` | 同左 | build exit 非 0 或既有定向回归任一失败即 FAIL | dev |
| R4 | `bash scripts/verify-3617.sh r4` | `docs/evidence/3617/R4-docs.txt` | `DOC3617_MEDIA_LINKING_RULE=1` `DOC3617_ACTIVITY_RULE=1` `DOC3617_CASES_RULE=1` | 同左 | 任一文档规则缺失（grep 无命中）即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3617/R1-damage-photos.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3617/R2-activity-log.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3617/R3-build-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3617/R4-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 用户面缺陷 = Issue #3617 正文（损坏订单定损确认图片混入其他未知照片；员工端回溯看不到照片记录）；② 后端写入/读取实现 = `backend/handlers/warehouse.go:InspectReturn`（写 receiving）、`backend/handlers/order.go:ReturnOrder`（写 returning）、`backend/handlers/order.go:buildDamagePanelData`（顾客定损面板，`order.go:586-595` 与 `notification.go:165` 共用）、`backend/handlers/activity_log.go:GetInstrumentActivityLog`；③ 数据模型/迁移 = `InstrumentMedia`（`models.go:1249-1265`，`object_type/object_id` 已存在，迁移 `20260702002`）；④ 媒体架构文档 = `docs/topics/media/media_directory.md`；⑤ API 契约 = `docs/spec/api/api.md` §5.10.8；⑥ 用例 = `docs/cases/lease.md` #1707/#1708 静态检查点。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n -E 'buildDamagePanelData|statusToBatchType|BatchType: \"receiving\"|BatchType: \"returning\"' -- backend`；核对 `object_type/object_id` 列与迁移 `20260702002`；核对 `frontend-mobile/src/pages/StaffInstrumentDetail.jsx` 已渲染 `event.media`（无需前端改）；若发现他人已落地等价修复/语义冲突，停止并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不覆盖。
- **损坏输入拒绝规则**：`damageReport == nil` 时不执行 legacy 回退，`photos` 返回空数组（不泄露全乐器历史）；`instrument_media` 的 `storage_key` 为空或已带 `/uploads/`/`http` 时按既有归一规则处理，不 panic；`activity_log` 无订单/无历史/无媒体时返回空 sessions/events/media（不 500）；跨租户/跨订单媒体不得串入；所有测试夹具 `dirty=false`，任一命令非 0 或 runner 自检出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 即判该行失败（禁止跳过/伪造 token）。
- **工具预检**：实现前运行 `bash ~/.config/opencode/scripts/contract-tokens.sh --plan docs/evidence/3617/plan.md --checklist` 与 `--lint-plan`；`cd backend && go test ./handlers -list 'TestDamagePhotos3617'` 非空（由 work 在 heavy 运行）；`scripts/verify-3617.sh` 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3617`；重命令（`go build`/`go test`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；本单无迁移/DDL，不改 `models.go`。
- **静态扫描盲区**：`activity_log.go` 旧数据 legacy 时间窗口依赖 `created_at` 与 `changed_at` 的实际时钟（同请求秒级，窗口 ±1h 留足余量）；`buildDamagePanelData` legacy 窗口依赖 `damageReport.CreatedAt` 与媒体创建顺序（InspectReturn 先建报告后写媒体，窗口 -1m~+5m）；活动日志 URL 归一无法通过静态 grep 证明真实图片可加载，由 R2 断言 URL 值覆盖；前端不改故不新增页面渲染测试（R3 既有后端回归覆盖响应数据）。
- **核心文档一致性扫描**：按 `AGENTS.md` `## Core Documents` 核对；`docs/topics/media/media_directory.md` 与 `docs/spec/api/api.md` 需更新（见 `## Core Update`），先改文档再改代码；`docs/spec/ui/ui.md` 不涉及（无 UI/交互/控件变更）；`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、IAM/微信/H5-weapp 差异文档不涉及；本单不改前端，`docs/cases/h5-weapp-differences.md` 无新增差异。
- **检查模块执行**：selector 输出 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`enum-validation`，均已读取；未选中模块逐条 `SKIP:CHECK_NOT_SELECTED`（见头部）；`WARN:CHECK_CAP` 已记录，无 `WARN:CHECK_UNKNOWN_TAG`。
- **light/heavy 说明**：`/analyze` 未执行 go test/build/npm/make/pre-ready 或创建 worktree；R1–R4 由 `/work` 在 heavy 结点生成。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 定损面板照片唯一口径（target_semantics）：优先 `object_type='order'`+`object_id=order.ID`+`batch_type='receiving'`；仅主查询为空且报告存在时，legacy 回退 `instrument_id` + receiving + 无关联 + 报告 `created_at` 前 1 分钟至后 5 分钟；报告 nil 返回空数组 | Architect | 已锁定：R1 四类夹具（本次/他单/旧图/legacy/报告 nil）期望明确；修前必现旧图泄露 | 若 Owner 要求历史数据回填/放宽窗口 → 另立 Issue，不修改 R1 断言 |
| D2 | 员工端活动日志唯一口径：精确 `from → to` 迁移映射（`in_lease/expired → returning` 显示 returning；`returning → pending_damage_response` / `returning → completed` / `returning → returned` / `returned → assessed` / `pending_damage_response → assessed` 显示 receiving）；保留后缀表回退且 `→ completed` 为空；媒体按订单关联优先，legacy 未关联按事件 `ChangedAt ±1h` 回退；跨订单已关联媒体不串单；URL 单前缀 | Architect | 已锁定：R2 断言各迁移 media 集合、押金关闭无 media、跨订单隔离、URL 归一 | 若需显示更多迁移/更长 legacy 窗口 → 回 Architect 扩行，不得在 /work 改断言 |
| D3 | API/数据模型兼容：不新增/不修改路由、响应字段名或类型（`damage.photos []string`、`sessions[].events[].media[]` 保持）；不新增 DB 迁移/列（复用既有 `object_type/object_id`）；`object_type='order'` 为订单关联类型 | Architect | 已锁定：R1/R2 走既有路由与字段；R3 回归既有通知/面板测试保持 PASS | 若需新增字段/回填迁移 → 另立 Issue/走 Architect |
| D4 | 历史数据不做回填（不改写既有 `instrument_media` 行）：旧订单读取通过 legacy 时间窗口兼容；回填脚本/DB 写入需 Owner 授权，本单不执行 | Architect | 已锁定：Out of Scope 明列；R1/R2 legacy 子用例覆盖只读兼容 | 需要修复历史数据 → 运维/另立 Issue 执行，不影响本单代码验收 |
| D5 | 前端不改：`StaffInstrumentDetail.jsx`（H5/weapp 共用）已有事件标签与 `event.media` 渲染；本次仅后端返回正确 media/URL；不改 `ui.md` | Architect | 已锁定：Files 仅后端+文档+证据；R2 断言后端响应；R3 回归无需前端构建 | 若发现前端渲染缺陷 → 另立 Issue 并补 H5/weapp 渲染证据 |
| D6 | 核心文档先改后码：[Core Update Required] 先按 `## Core Update` 修订 `docs/topics/media/media_directory.md` 与 `docs/spec/api/api.md`，同批更新 `docs/cases/lease.md`；不修改既有冻结业务规则 | Architect | 已锁定：R4 静态断言三篇文档；R4 纳入 Files/合同 | 文档口径与实现冲突 → 回 Architect 更新计划 |
| D7 | 本单不引入新枚举/状态：仅使用既有订单状态字符串（`returning`、`pending_damage_response`、`completed` 等）与既有 `object_type='order'`；无需 enum 迁移 | Architect | 已锁定：`enum-validation` 无非存在值 | 若发现未知状态值 → 回 Architect 核对状态机 |

## Out of Scope

- 历史 `instrument_media` 行的回填/更新（批量写入 `object_type='order'`/`object_id` 或重写 URL）：本单不做 DB 写/迁移，仅读取侧 legacy 窗口兼容（D4）；若验收要求修复存量数据需另立 Issue 并由 Owner 授权执行。
- 前端页面/组件/样式改动：`StaffInstrumentDetail.jsx` 已渲染 `event.media` 且 H5/weapp 共用；本单不新增控件、不改 UI 文档、不跑前端构建（D5）。
- 其他媒体接口（`GetAssessmentData`、`InstrumentMedia` CRUD、公共详情展示图等）的批量口径调整：本单只修 `buildDamagePanelData`（定损面板）与 `GetInstrumentActivityLog`（员工回溯）两条读取路径及 `InspectReturn`/`ReturnOrder` 两条写入路径。
- 其他 `batch_type`（`shipping`/`delivery`/`repair`/`repaired`/`relaying`/`face_capture`）的媒体归属改造：保留现有 `statusToBatchType` 回退行为，不扩大范围。
- 历史订单 `returned → assessed` / `pending_damage_response → assessed` 之外的新状态机设计或订单状态迁移修正：仅补活动日志迁移→媒体映射，不改状态机本身。
- 预生产/生产部署、线上历史数据修复（清理旧照片/重建报告）与真机验收：属部署/人工验收阶段，不在本单 `/work` 执行。

### Files（变更文件清单）

实现：

- `backend/handlers/order.go`
- `backend/handlers/warehouse.go`
- `backend/handlers/activity_log.go`

测试与证据脚本：

- `backend/handlers/damage_photos_3617_test.go`
- `scripts/verify-3617.sh`

文档：

- `docs/topics/media/media_directory.md`
- `docs/spec/api/api.md`
- `docs/cases/lease.md`

证据产物：

- `docs/evidence/3617/plan.md`
- `docs/evidence/3617/evidence.json`
- `docs/evidence/3617/pre-ready-3617.json`
- `docs/evidence/3617/R1-damage-photos.txt`
- `docs/evidence/3617/R2-activity-log.txt`
- `docs/evidence/3617/R3-build-regression.txt`
- `docs/evidence/3617/R4-docs.txt`

### Workload

- Size: M
- Basis: 3 个后端实现文件 + 1 个新 Go 测试文件 + 1 个证据 runner + 3 篇文档 + 4 条证据产物（无迁移、无前端改动）
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*

