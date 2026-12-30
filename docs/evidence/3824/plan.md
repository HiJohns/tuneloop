## Accepted Plan (Rev 1)

Issue: #3824 — [Enhancement][Notification] 系统消息/小铃铛未按登录身份/组织隔离：员工后台可见顾客侧通知；个人中心全量视图与来源标注待设计
Checks-Index: v1
Tags: enhancement, api-contract, ui, code:go, code:js, migration, doc

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:L,code:go,code:js,ui,api-contract,migration,doc" --files "backend/models/models.go,backend/database/db.go,backend/handlers/notification.go,backend/services/notification.go,frontend-mobile/src/pages/Messages.jsx,frontend-mobile/src/pages/Profile.jsx,frontend-pc/src/components/NotificationCenter.jsx,frontend-mobile/scripts/page-smoke/notification-context-3824.test.jsx,scripts/verify-3824.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`status:todo`、`size:L` 为流程/规模标签（非 checks 模块，登记于 Decision Lock D11）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` / `render-smoke-check` 由 R3/R4 真实 render/DOM 承担；`core-doc-check` / `core-update-audit` 由本文 Core Update 与 R6 静态审计承担；`db-migration-check` 由 R5 迁移工件测试与 `go build` 承担；`silent-error-check` 由本计划显式错误处理边界与既有错误路径测试覆盖；`reachability` 由 R1–R3 的生产入口调用覆盖；`api-contract` 已选并核对既有端点与新增查询参数。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`）；未运行 `go build/test`、`node` / `npm` / `vitest` / `eslint` / `vite build` / 全量 pre-ready，未创建 worktree、未连数据库。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（无与 #3824 冲突结论）。

> `[Core Update Required]`：本单按 Owner 在 Issue #3824 的建议与需求同步核心文档 `docs/spec/features.md`（通知受众/上下文规范）、`docs/spec/api/api.md`（通知端点查询参数/来源字段/兼容规则）、`docs/spec/ui/ui.md`（个人中心消息页、Profile 角标、PC 消息中心）；先文档后代码，详见 `## Core Update`。

## 0. Owner 裁定与问题定稿（唯一权威）

Issue #3824 给出 A/B/C 三选项，并推荐 **B + C 混合方案**。本计划采纳 **B + C 混合方案**，并把它落为可机器判定的服务端契约：

- **B（工作台上下文默认隔离）**：小铃铛 / 工作台 / PC 消息中心默认只展示**当前登录上下文**的通知：顾客上下文只看顾客通知；组织上下文只看当前登录组织（`org_id`）的工作通知；不把顾客身份通知混入员工后台。
- **C（个人中心全量视图）**：个人中心的「系统通知」提供「当前身份」与「全部消息」两个视图；「全部消息」仅返回当前账号本人的全部通知（跨组织与顾客身份），每条带来源标注（顾客 / 某网点 / 商户 / 历史通知），可按来源分组/筛选。
- **服务端强制**：隔离、全量范围、未读数、全部已读、详情归属都由服务端 `user_id + 当前 context/audience/org` 约束，不依赖前端隐藏。
- **不静默丢失旧通知**：升级前没有上下文标记的历史通知不在当前上下文铃铛/未读数中展示（避免继续泄漏到员工后台），但仍完整出现在「全部消息」中，来源标注为「历史通知」，并有独立全量未读数。
- **跨端一致**：H5、weapp 共用 `Messages.jsx` 的消息页语义，PC `NotificationCenter` 同步当前上下文/全部消息与来源标注；Profile 未读角标只跟当前上下文。

## 1. 现状核对（只读，baseline `origin/develop` @ `bcec60e3f`）

| # | 事实（可复现） | 位置 | 与目标的差距 |
|---|---|---|---|
| F1 | `GetNotifications` / `GetUnreadCount` / `MarkAllNotificationsRead` 仅按 `user_id` 过滤；`Notification` 模型只有 `tenant_id` / `org_id`，没有 audience/上下文标记 | `backend/handlers/notification.go:15-114`；`backend/models/models.go:206-224`；`backend/database/migrations/049_create_notifications.up.sql:1-18` | 无法区分顾客通知与组织工作通知；多身份账号的顾客 `id_verify` 通知会出现在员工后台 |
| F2 | `GetNotificationDetail` / `MarkNotificationRead` 也只按 `user_id`；且使用带租户自动 scope 的 `db.WithContext(ctx)` | `backend/handlers/notification.go:118-233`；`backend/database/db.go:103-128` | 全量消息页跨组织/顾客读取时会被自动租户 scope 误过滤；详情/已读需显式 owner 查询 |
| F3 | 当前登录上下文来自 JWT：顾客上下文 `tid`/`oid` 为空且 `role=USER`（IAM D1 专用签发）；组织上下文 `oid` 非空；`OptionalIAMInterceptor` 将 `orgID` 写入 context | `docs/cases/account-select.md:221-222`；`backend/middleware/iam.go:304-375`；`frontend-mobile/src/utils/role.js:8-16` | 后端可以稳定区分「顾客上下文」与「组织上下文（当前 org）」；不需要前端传 org |
| F4 | 现有创建点大量使用 `services.Notify`（31 个调用）与直接 `models.Notification{...}`（约 16 个生产点）；`Notify` 不设置 audience，`NotifyUsersBySiteWithAction` 设置 site org，`NotifyMerchantAdmins` 设置管理员 org，`Notify` 客户通知多数 `org_id` 为空或业务 org | `backend/services/notification.go:18-167`；`backend/services/point_batches.go:300,347`；`backend/services/return_reminder_scheduler.go:63`；`backend/services/warning_notification.go:82`；`backend/handlers/{settlement_lifecycle,renewal,repair_request,repair_service,appeal,invoice,merchant_invoice,warehouse,repair_service,face_review,identity_lifecycle,staff_invite,member_invite_2114,site_member_transfer,logistics_monitor}.go` | 必须为所有生产创建点显式写入 audience/org；不能靠 `type` 或 `org_id` 猜受众 |
| F5 | 报告中的第二证件通知由 `face_review.go` 调用 `services.Notify` 创建 | `backend/handlers/face_review.go:689-706`；`backend/handlers/face_review_notify_3545_test.go:59-70`；`backend/handlers/face_review_second_doc_3604_test.go:82-88` | 第二证件通知必须标为 `customer`，员工组织上下文不可见；个人中心「全部消息」可见 |
| F6 | 移动端 `/messages` 直接 `notificationApi.list()`，列表无 tab/来源/筛选，未读由列表客户端计数；Profile H5 与 weapp 各自维护 `unreadCount`；weapp 与 H5 共用 `pages/Messages.jsx` | `frontend-mobile/src/pages/Messages.jsx:23-180`；`frontend-mobile/src/pages/Profile.jsx:254-276`；`frontend-mobile/src/pages-weapp/Profile.jsx:143-165`；`frontend-mobile/src/services/api.js:692-698` | 需要双视图、来源标注/分组筛选、当前/全量各自计数、登录点切换后角标刷新 |
| F7 | PC `NotificationCenter` 默认直接调 `/notifications` / `/notifications/unread-count` / `/notifications/mark-all-read`，无上下文/来源视图 | `frontend-pc/src/components/NotificationCenter.jsx:25-110`；`frontend-pc/src/services/api.js:781-786` | 需要默认当前组织视图 + 全部消息切换，来源标注与同口径 mark-all |
| F8 | 服务端通知列表/详情使用自动租户 scope：`database.addTenantScope` 会按 JWT `tid` 注入 `tenant_id=?`；`database.IdentityCtx(ctx)` 可绕过该自动 scope 用于已由 `user_id` 显式限定的自查询 | `backend/database/db.go:103-128,216-227`；`backend/handlers/notification.go:17,56,88` | 通知查询必须切到 `IdentityCtx`，否则 `scope=all` 会漏掉其它租户/零租户顾客行；来源名称查询也须绕过自动 scope |
| F9 | 既有 `notification_test.go` 仅种 `user_id` 行且中间件未设置 OrgID/Role；`setupNotificationTest` 没有 OrgID，`GetBusinessRole`/`GetOrgID` 视为顾客上下文 | `backend/handlers/notification_test.go:18-175` | 默认 current 过滤后旧的「无 audience 行」不再出现在当前上下文，需按语义变更同批更新种子（`Audience: customer`）并新增隔离用例；这是预期断言翻转 |
| F10 | 相关核心文档明确写了现状：`api.md` 说明通知 handler 按 `user_id` 过滤；`ui.md` 的 Profile 角标与 PC 消息中心没有上下文/来源口径；`features.md` §7 只有通知 4 项规范 | `docs/spec/api/api.md:6984`；`docs/spec/ui/ui.md:1950-1956,4593-4599`；`docs/spec/features.md:268-294` | 需要先同步目标口径，避免旧文档继续固化「仅按 user_id」 |
| F11 | 最新迁移版本为 `20261225001`（`backend/database/migrations/`）；`defaultMigrationArtifacts` 已要求新增列登记启动工件断言 | `backend/database/db.go:419-560`；最近迁移文件名 | 新列迁移版本用 `20261230001`；必须同步 up/down 与 `defaultMigrationArtifacts` |
| F12 | 已有 H5/weapp 页面渲染测试与 PC Chromium DOM 测试基础设施（vitest + jsdom + `@testing-library/react`；`scripts/verify-3492-ui.mjs` 可参考） | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/`；`scripts/verify-3492-ui.mjs`；`frontend-pc/tests/` | R3/R4 必须用真实 render/DOM，不用静态 grep 代替 UI 证据 |

## 2. 实现设计（实现前锁定）

### D1 数据模型与迁移（audience 单一权威）

1. `backend/models/models.go` 的 `Notification` 新增：
   - `Audience string`（`gorm:"type:varchar(16);index" json:"audience"`）；常量 `NotificationAudienceCustomer = "customer"`、`NotificationAudienceStaff = "staff"`；空值/NULL 仅用于新旧兼容的 `legacy`。
   - 响应计算字段 `SourceGroup` / `SourceType` / `SourceName` / `SourceID`（`gorm:"-" json:"source_group,omitempty"` 等）；不改变现有通知字段与 `data.list` 外壳，旧客户端继续可用。
2. 新增迁移 `backend/database/migrations/20261230001_notification_audience_3824.up.sql` / `.down.sql`：
   - up：`ALTER TABLE notifications ADD COLUMN IF NOT EXISTS audience VARCHAR(16);` 与 `CREATE INDEX IF NOT EXISTS idx_notifications_user_audience_org_status ON notifications(user_id, audience, org_id, status);`
   - down：`DROP INDEX IF EXISTS idx_notifications_user_audience_org_status; ALTER TABLE notifications DROP COLUMN IF EXISTS audience;`
   - **不猜测性回填**：存量行 `audience` 保持 NULL（legacy），由 D5 兼容规则展示；禁止按 type/关键字猜顾客/员工造成新泄漏。
3. `backend/database/db.go` 的 `defaultMigrationArtifacts` 登记 `{20261230001, "notifications", "audience", "通知受众上下文列（#3824）"}`。
4. `Audience` 语义：
   - `customer`：顾客身份/个人业务通知（`id_verify`、订单、定损、结算、退款、积分、续租、发票回复等）。
   - `staff`：当前组织工作通知，`OrgID` 必须是接收人可登录的目标组织（`sites.org_id` 或 `merchants.org_id`；`tenant_id` 保留业务租户）。
   - `legacy`（DB NULL/空串）：升级前未标记的通知，只进入全量消息。

### D2 服务端上下文谓词（唯一判定，所有读写共用）

在 `backend/handlers/notification.go` 内集中定义唯一函数（不复制到各端）：

```go
// scope=current: 顾客上下文 -> audience=customer
//               组织上下文 -> audience=staff AND org_id=currentOrgID
// scope=all:     user_id=self，可选 group=all|customer|org|legacy
func notificationQuery(ctx context.Context, db *gorm.DB, userID, scope, group string) *gorm.DB
```

- 上下文判定：`orgID := middleware.GetOrgID(ctx)`；`orgID == ""` 为顾客上下文（顾客 JWT `tid/oid` 空），`orgID != ""` 为组织上下文（以 JWT `oid` 为唯一当前组织，不做跨网点/租户放宽）。
- 查询句柄统一使用 `database.GetDB().WithContext(database.IdentityCtx(ctx))`；`user_id` 必须显式等于 `middleware.LocalUserID` 解析出的本地 id。禁止依赖 GORM 自动 `tenant_id` scope（会漏跨组织/零租户顾客行，见 F8）。
- `scope` 默认 `current`；非法值返回 `400/40002`。`group` 默认 `all`，仅 `scope=all` 允许 `customer|org|legacy`；非法/在 `scope=current` 携带非 `all` 返回 `400/40002`。
- **current 谓词**：
  - 顾客上下文：`audience = 'customer'`
  - 组织上下文：`audience = 'staff' AND org_id = ?`（当前 JWT org）
  - legacy（NULL/空）永不进入 current。
- **all 谓词**：仅 `user_id = ?`；`group=customer` → `audience='customer'`；`group=org` → `audience='staff'`；`group=legacy` → `audience IS NULL OR audience=''`；`group=all` 不加 audience 过滤。
- `GetUnreadCount` 与 `MarkAllNotificationsRead` 复用同一 `notificationQuery` + `status='unread'`；`mark-all-read` 默认 `scope=current`，只更新该上下文匹配行，**绝不触碰其它上下文**；`scope=all` 是显式全量操作。
- `GetNotificationDetail` / `MarkNotificationRead` 用 `IdentityCtx` 查 `id + user_id=self`（保留仅本人可读，不因当前上下文切换丢失全量消息入口）；不得按 notification id 越权读取他人行。
- 来源标注（列表响应逐项返回；按 org 批量查询避免 N+1）：
  - `audience=customer` → `source_group=customer`、`source_type=customer`、`source_name=顾客`、`source_id=""`。
  - `audience=staff` → `source_group=org`；若 `org_id` 命中 `sites.org_id` → `source_type=site`、`source_name=sites.name`；否则命中 `merchants.org_id` → `source_type=merchant`、`source_name=merchants.name`；否则 `source_type=org`、`source_name=组织`（不静默崩溃）。
  - `legacy` → `source_group=legacy`、`source_type=legacy`、`source_name=历史通知`。
  - 来源查询使用 `IdentityCtx` 并批量按 `org_id IN (...)` 读取 `sites` / `merchants`；查询失败返回 500（不静默降级为错误文案/泄漏全部）。

### D3 API 契约（复用既有 5 个端点，不新增路由）

现有端点完整路径来自 `backend/main.go`：

| 端点 | 新增/明确参数 | 响应/行为 |
|---|---|---|
| `GET /api/notifications` | `scope=current\|all`（默认 current）；`group=all\|customer\|org\|legacy`（仅 all） | `data.list` 保持数组；每项保留原字段并新增 `audience`（`customer\|staff\|legacy`）、`source_group`/`source_type`/`source_name`/`source_id` |
| `GET /api/notifications/unread-count` | 同 scope/group | `data.count` 与列表使用同一谓词 |
| `POST /api/notifications/mark-all-read` | 同 scope/group | 仅更新匹配谓词的本人未读行；默认 current |
| `GET /api/notifications/:id` | 无新增 | 本人任意上下文通知可读；详情 ref/damage 逻辑保持 |
| `POST /api/notifications/:id/read` | 无新增 | 仅本人该行置 read；不改变其他行状态 |

- 兼容：无参数调用 = 当前登录上下文模式；未带 audience 的旧行不出现在 current、出现在 `scope=all`（`legacy` 标签），未读数同理（current 与 all 分开）。
- 不新增通知表、不改 action_type/ref 链路；`notificationApi` 请求保持 URL 兼容（默认无参数）。

### D4 创建侧 audience 映射（所有生产创建点必须显式写入）

1. `backend/services/notification.go` 收敛为显式构造函数：
   - `NotifyCustomer(db, tenantID, userID, ntype, title, content, refID, refType, action...)`
   - `NotifyStaff(db, tenantID, orgID, userID, ntype, title, content, refID, refType, action...)`
   - 移除模糊的旧 `Notify` 调用面（编译期强制所有调用点选择受众）；`notifyCreate` 对空 `org_id` 仍 `Omit("org_id")`，但对 `staff` 要求非空真实 org。
   - `NotifyUsersBySiteWithAction`：写入 `Audience=staff` + 已解析 `sites.org_id`；`NotifyUsersBySite` / `NotifyTechniciansOfSite` 解析 site org 后调用 `NotifyStaff`；`NotifyMerchantAdmins` 写入 `Audience=staff` + 管理员 `users.org_id`（空时回落 `tenantID`，并记录真实 org）。
2. 直接创建点（`models.Notification{...}`）：
   - `customer`：`backend/services/point_batches.go`（2 处）、`backend/services/return_reminder_scheduler.go`、`backend/handlers/settlement_lifecycle.go`（3 处）、`backend/handlers/renewal.go`、`backend/handlers/repair_request.go`（requote）、`backend/handlers/repair_service.go`（dispatch 补缴）、`backend/handlers/appeal.go`（顾客侧 2 处）、`backend/handlers/merchant_invoice.go`（回复顾客）、`backend/handlers/warehouse.go`（2 处）。
   - `staff`：`backend/handlers/invoice.go`（发票申请通知商户管理员，org=anchor/商户 org）、`backend/services/warning_notification.go`（解析 warning.SiteID 的 site.org_id，回落 warning.MerchantID）、`backend/handlers/logistics_monitor.go`（用 s.OrgID；该处当前 user_id 为空，保持无用户收件人的既有行为但不再产生可被当前铃铛误读的 legacy 行）。
3. `services.Notify` 调用点按业务语境迁移：
   - **customer（`NotifyCustomer`）**：`repair_request.go:926`、`quote.go:104`、`user_management_idcard.go:107,184`、`repair_service.go` 的顾客分支（`quote`/`adjust`/`complete`/`dispatch info`）、`face_review.go:695-705`（含第二证件通过/驳回）、`identity_lifecycle.go:134,141`（实名/第二证件失效）。
   - **staff（`NotifyStaff` + 目标 org）**：`member_invite_2114.go`（`inv.OrgID`）、`site_member_transfer.go`（`req.SiteOrgID`）、`repair_service.go` 的员工分支（`rr.TenantID`，即商户 org 归属锚）、`staff_invite.go`（`site.OrgID`）。
   - **staff 广播**：`repair_request.go:658` 与 `quote.go:341` 经 `NotifyTechniciansOfSite`；`appeal.go` / `collection_reminder_scheduler.go` 经 `NotifyUsersBySiteWithAction`；`NotifyMerchantAdmins` 经商户管理员 org。
   - **`id_verify` 特例锁定**：所有 `id_verify`（含 `face_review.go` 第二证件文案）一律 `customer`，无论 recipient 是否同时具备员工身份；这直接修复 Issue 报告的员工后台可见顾客侧通知问题。
4. 禁止新增不设置 `Audience` 的生产通知创建点；新增测试必须断言 `Audience` 与 `OrgID`。旧 `legacy` 仅用于存量，不作为新写入的默认值。

### D5 旧通知兼容与安全边界

- 存量 `audience IS NULL/''`：
  - 不在 `scope=current` 列表/未读数/上下文 mark-all 中出现（防止历史顾客通知泄漏到员工工作台）。
  - 在 `scope=all` 出现，`audience=legacy`、`source_group=legacy`、`source_name=历史通知`；`scope=all` 未读数包含它，独立展示。
- 不新增按 type/org 的猜测式回填；不删除历史行；不改变 `status` 值。
- 所有查询保持 `user_id=self`；`IdentityCtx` 只用于已由 `user_id` 限定的通知自查询与来源名解析，不能扩大到他人通知或未过滤业务对象。
- 出错处理：参数错误返回 400/40002；DB/LocalUserID 错误返回既有 500/50000 文案并记录日志；不使用静默 fallback 返回 200 空数据（无本地用户仍按既有约定返回 200 空列表）。

### D6 移动端（H5 + weapp 共用 `pages/Messages.jsx`）

1. `frontend-mobile/src/services/api.js`：`notificationApi.list(params)`、`unreadCount(params)`、`markAllRead(params)` 支持可选 `scope/group`，无参数时保持原 URL（回归兼容）；`detail`/`markRead` 不变。
2. `frontend-mobile/src/pages/Messages.jsx`（H5/weapp 共用）：
   - 顶部增加两个 Taro `View/Text` tab：**「当前身份」**（默认，请求 `scope=current`）与 **「全部消息」**（请求 `scope=all`）；tab 上显示各自未读数（由 `unread-count` 请求或列表状态一致计算）。
   - 「全部消息」顶部提供来源筛选 chips：`全部 / 顾客 / 组织 / 历史`（映射 `group=customer|org|legacy`，请求服务端参数）；列表按来源分组/渲染 `source_name` 徽标（顾客 / 某网点 / 商户 / 历史通知）；保留现有 `staff_invite` 接受/拒绝按钮与卡片点击。
   - 「全部已读」按当前视图发 `markAllRead({scope:'current'})` 或 `{scope:'all', group}`；当前视图绝不标记其它上下文；成功后 `eventBus.emit('unreadSync')`。
   - `useDidShow` 刷新当前视图；不改变 `MessageDetail` 自动已读与跳转逻辑；不引入原生 HTML 交互/媒体标签（weapp 必须使用 Taro `View/Text/ScrollView`），继续走共享 `H5PageHeader`/Taro 兼容模式。
3. `frontend-mobile/src/pages/Profile.jsx` 与 `frontend-mobile/src/pages-weapp/Profile.jsx`：未读数继续调用默认 current 的 `notificationApi.unreadCount()`；在 `loginSuccess`（登录点切换）与页面显示时刷新未读数，确保切换顾客/组织身份后角标立即按新上下文变化；不把「全部消息未读」混入个人中心当前上下文角标。
4. 错误/空态：加载失败保留现有失败处理，不把旧列表当新上下文；无本地用户按既有空列表；全部消息为空显示「暂无消息」，历史分组空不渲染分组头。

### D7 PC `NotificationCenter`

- `frontend-pc/src/services/api.js` 的 `notificationsApi` 支持可选 `scope/group` 查询参数（无参数兼容旧调用）。
- `frontend-pc/src/components/NotificationCenter.jsx`：
  - 铃铛默认展示「当前组织」：`notificationsApi.list()` / `unreadCount()` 默认 current；标题或 tab 显示「当前组织」与「全部消息」切换。
  - 「全部消息」调用 `scope=all`，每条显示 `source_name`（顾客/网点/商户/历史通知），并保留现有 `resolveNotificationRoute` 动作直达；不改变 `TYPE_TAG` 与转出/维修通知路由。
  - 「全部已读」按当前 scope 调用 `notificationsApi.markAllRead({scope})`；轮询未读数始终按当前 scope 逻辑，避免把全量未读当工作台 badge。
  - Popover 内容使用 antd DOM；不引入新页面/路由；错误保持非阻塞 best-effort（与现有风格一致但不得吞掉业务数据请求错误为错误成功）。

### D8 测试与证据策略

- 后端定向测试（真实 PostgreSQL testfixtures，禁止局部 DDL/自建连接，按 `scripts/check-test-fixtures.sh` 契约）：
  - 更新 `backend/handlers/notification_test.go` 既有种子，为「当前上下文可见」的行加 `Audience: models.NotificationAudienceCustomer`（保留原映射 JWT sub → local id、空用户、已读归属断言）；新增 `backend/handlers/notification_context_3824_test.go` 覆盖 R1/R2。
  - `backend/database/db_artifacts_3824_test.go` 断言 `defaultMigrationArtifacts` 登记 `20261230001 notifications.audience` 与 `verifyArtifacts` 正/负例。
- 移动端渲染测试：新增 `frontend-mobile/scripts/page-smoke/notification-context-3824.test.jsx`（vitest jsdom + `render(` + `fireEvent` + `screen` + `waitFor`），使用 fetch 桩断言 API 参数、tab、来源标注、mark-all scope、Profile 角标刷新，覆盖 H5 与 weapp Profile/共用 Messages。
- PC 真实 DOM：新增 `scripts/verify-3824-ui.mjs`（esbuild + `@testing-library` 不适用 PC，沿用 `scripts/verify-3492-ui.mjs` 的 esbuild + headless Chromium 模式），渲染真实 `NotificationCenter` 并断言当前默认/全部切换/来源标注/mark-all 查询参数；Chromium 缺失输出 `CHROMIUM_NOT_FOUND` exit 2，不 SKIP。
- 证据 runner：新增 `scripts/verify-3824.sh`（`r1`–`r6`），source `scripts/verify-lib.sh`，每条 `verify_lib_provenance` 首行 + `verify_lib_finish 3824` 末行；不修改任何既有共享验收工具/规则；token 唯一源为本计划 `## Evidence Contract`。
- 全量后端套件不放行级行；由 `/work` pre-ready P5 baseline 差分/父批次 gate 承担；行级为定向 `-run` Go 用例、ESLint、定向 vitest、Chromium DOM、fresh build。

### D9 文档（先文档后代码）

见 `## Core Update`；R6 静态断言文档包含 `#3824`、新参数/字段名、当前/全部/legacy 口径，且不再残留「handler 仅按 user_id 过滤」。

## Core Update

[Core Update Required]

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/features.md` | §7 通知设计规范只写 Title/Content/ActionType/RefID，未定义受众/上下文/来源 | §7 增加 `#3824` 通知受众与上下文隔离规范：`audience=customer\|staff`、`org_id` 目标组织、`legacy` 兼容、当前上下文与全部消息、未读/全部已读同口径、来源标注与测试要求 | 核心功能口径必须先于实现更新，避免后续按旧 4 项规范继续创建无上下文通知 |
| `docs/spec/api/api.md` | §8.18 通知接口表写「handler 按 user_id 过滤」，未定义查询参数/来源字段 | §8.18 通知接口表与说明补：`GET /api/notifications`、`GET /api/notifications/unread-count`、`POST /api/notifications/mark-all-read` 的 `scope=current\|all`、`group=all\|customer\|org\|legacy`；列表新增 `audience` / `source_group` / `source_type` / `source_name` / `source_id`；未带上下文旧行只在 all 显示为 legacy；详情/单条已读仅本人；不新增路由 | API 契约是实现的单一权威，必须明确默认行为与兼容规则 |
| `docs/spec/ui/ui.md` | §2.20 Profile 角标只写未读求和；§3.28.5 PC 消息中心只写列表/全部已读；移动端消息页无上下文/来源视图 | §2.20 标注未读角标为「当前登录上下文未读」，切换登录点后刷新；新增/更新消息列表口径：`/messages` 的「当前身份」默认视图 +「全部消息」+来源筛选/徽标/分组；§3.28.5 PC 铃铛默认当前组织，提供全部消息切换与来源标注，mark-all 同 scope | 核心 UI 规格与跨端一致性要求；原 UI 规格没有对应设计 |

## 被翻转的既有断言（语义变更强制清单）

| 文件:位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/notification_test.go:58-139`（`TestGetNotifications_MapsJWTSubToLocalID`、`TestGetUnreadCount_MapsJWTSubToLocalID`、`TestMarkNotificationRead_ScopedToLocalUser`） | 种下无 `audience` 的 Notification 后，在默认 `GET /api/notifications` / `unread-count` 中可见 | 种子行显式 `Audience: models.NotificationAudienceCustomer`（当前测试上下文无 org → 顾客上下文）；新增 legacy 行断言其不出现在 current、只出现在 `scope=all` | #3824 默认「当前上下文」过滤；无 audience 旧行按 legacy 规则处理，不能继续泄漏到 current |
| `backend/handlers/notification_test.go` 现有 `MarkAllNotificationsRead` 测试 | 无参 mark-all 仅按 user_id 更新全部未读 | 无参 mark-all 只更新当前上下文（customer）匹配行；先种一条 staff/org 或 legacy 行，断言其保持 unread；`scope=all` 才更新全量 | 「标记已读不得影响其他上下文未读」 |
| `frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx` 等 Profile 未读桩 | 可继续 mock `/notifications/unread-count` 子串，默认 URL 不变，无需改断言 | 若 Profile 新增加 `loginSuccess` 刷新，断言刷新后仍只读默认 current 未读；不改变 3805 既有入口断言 | 保持既有测试语义，不反向修改 3805 行为 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 服务端上下文隔离/全量/来源/未读与 mark-all | `backend/handlers/notification.go`、`backend/handlers/notification_context_3824_test.go`、`backend/handlers/notification_test.go` | `GET /api/notifications`、`GET /api/notifications/unread-count`、`POST /api/notifications/mark-all-read`、`GET /api/notifications/:id`、`POST /api/notifications/:id/read` | 同一账号拥有顾客 + 组织 A + 组织 B；种子 customer/staffA/staffB/legacy/other-user；分别以顾客/orgA/orgB context 调用 | backend（H5/weapp/PC 共用 API） | 当前 customer=仅 customer；orgA=仅 staff A；orgB=仅 staff B；legacy 仅在 all；all 仅本人 4 条；来源标注为顾客/网点/历史；未读 current/all/group 同口径；orgA mark-all 不影响 customer/B/legacy；显式 all mark-all 才全量 | `bash scripts/verify-3824.sh r1` → `docs/evidence/3824/R1-backend-context.txt` |
| R2 所有生产创建点写入 audience/目标 org；报告场景第二证件通知为 customer | `backend/services/notification.go`、`backend/handlers/face_review.go`、`backend/handlers/repair_request.go`、`backend/handlers/quote.go`、`backend/handlers/repair_service.go`、`backend/handlers/appeal.go`、`backend/handlers/invoice.go`、`backend/handlers/merchant_invoice.go`、`backend/handlers/warehouse.go`、`backend/handlers/renewal.go`、`backend/handlers/settlement_lifecycle.go`、`backend/handlers/identity_lifecycle.go`、`backend/handlers/user_management_idcard.go`、`backend/handlers/staff_invite.go`、`backend/handlers/member_invite_2114.go`、`backend/handlers/site_member_transfer.go`、`backend/handlers/logistics_monitor.go`、`backend/services/point_batches.go`、`backend/services/return_reminder_scheduler.go`、`backend/services/warning_notification.go`、`backend/handlers/notification_context_3824_test.go` | 各通知创建入口（含 `services.NotifyCustomer/NotifyStaff`、`NotifyUsersBySiteWithAction`、`NotifyMerchantAdmins`、`face_review` 第二证件 reject） | 创建通知后查询 DB 字段；以同一账号 staff context 调用列表 | backend | 每个创建点 `Audience` 与 `OrgID` 符合映射表；customer 通知不被 staff current 看到；第二证件 reject 通知 audience=`customer` 且 `R2_SECOND_DOC_HIDDEN_FROM_STAFF=1` | `bash scripts/verify-3824.sh r2` → `docs/evidence/3824/R2-backend-audience-create.txt` |
| R3 移动端 H5/weapp 消息页双视图/来源/筛选/标记已读 + Profile 当前上下文角标 | `frontend-mobile/src/pages/Messages.jsx`、`frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/services/api.js`、`frontend-mobile/scripts/page-smoke/notification-context-3824.test.jsx` | `/messages`、个人中心未读入口；`GET /api/notifications`、`GET /api/notifications/unread-count`、`POST /api/notifications/mark-all-read` | 真实 `render(` + `fireEvent` + `screen` + `waitFor`：customer/org token、fetch 桩返回 source 字段；切 tab、切来源 group、mark-all、登录点切换 `loginSuccess` | H5 + weapp（共享 messages，两 Profile） | 默认 current 请求；点全部消息请求 `scope=all`；渲染「顾客/卡丹萨西铁营/历史通知」来源；来源筛选发 `group=customer/org/legacy`；current mark-all 仅 `scope=current`、all 显式 `scope=all`；Profile 角标刷新且不混入全量未读 | `bash scripts/verify-3824.sh r3` → `docs/evidence/3824/R3-mobile-render.txt` |
| R4 PC 消息中心当前组织/全部消息 + 来源 + mark-all | `frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/services/api.js`、`scripts/verify-3824-ui.mjs` | PC 顶栏铃铛 / 消息中心 | 真实 Chromium DOM render；fetch 桩返回 current/全部列表及 source 字段；点击「全部消息」与「全部已读」 | PC | 初始只请求当前组织；切全部消息请求 `scope=all` 并显示来源标注；current/all mark-all 参数分别为 `scope=current`/`scope=all`；DOM 无 JS 异常 | `bash scripts/verify-3824.sh r4` → `docs/evidence/3824/R4-pc-message-center.txt` |
| R5 编译/迁移工件/ESLint/双端构建与 weapp 原生 HTML 探针 | `backend/database/db.go`、`backend/database/migrations/20261230001_notification_audience_3824.up.sql`、`backend/database/migrations/20261230001_notification_audience_3824.down.sql`、`backend/database/db_artifacts_3824_test.go`、`scripts/verify-3824.sh` | 迁移启动校验 + Go build + 前端 lint/build | 修后干净工作树，DB 迁移工件测试 + 6 个前端源文件 ESLint + fresh build | backend + H5/weapp + PC | `go build ./...` 成功；迁移工件测试通过且 up/down/登记存在；ESLint no-undef=0 且 6 源文件 exit 0；H5/weapp/PC build exit 0；weapp wxml 非 `base.wxml` 原生 HTML 标签命中 0 | `bash scripts/verify-3824.sh r5` → `docs/evidence/3824/R5-build-migration-lint.txt` |
| R6 核心文档与全量/当前/legacy 口径同步 | `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3824.sh` | 只读静态文档审计 | 修后文档（先文档后代码） | docs（静态，非 UI 声明） | 三份核心文档含 `#3824`、`scope`/`group`/`audience`/`source_*`、`current` 与 `all`、legacy、当前上下文未读与全量分开；无旧「仅按 user_id」残留断言 | `bash scripts/verify-3824.sh r6` → `docs/evidence/3824/R6-doc-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | command | Go 真实 PostgreSQL 定向测试（`go test ./handlers -run 'TestNotificationContext3824'`），覆盖上下文隔离/全量/来源/mark-all |
| R2 | command | Go 真实 PostgreSQL 定向测试（`go test ./handlers -run 'TestNotificationAudienceCreate3824'`），覆盖创建侧 audience/org 与报告场景 |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `@testing-library/react`，覆盖 H5/weapp 移动端与 Profile 角标 |
| R4 | render | esbuild + headless Chromium 真实 DOM render 覆盖 PC `NotificationCenter` 交互与请求参数 |
| R5 | static | Go build + 迁移工件测试 + ESLint + fresh H5/weapp/PC build + wxml 原生 HTML 探针（无新 UI 行为声明） |
| R6 | static | 只读文档静态锚点与旧口径负例（非 UI） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 真实测试 PG：同一用户 U（iam_sub）+ 4 条本人通知（customer C、staff ORG_A A、staff ORG_B B、legacy NULL L）与 1 条他人通知 O；种子 sites/merchants 名称；分别以顾客、orgA、orgB context 请求 | `bash scripts/verify-3824.sh r1` | `docs/evidence/3824/R1-backend-context.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_CUSTOMER_CURRENT=1` `R1_STAFF_A_CURRENT=1` `R1_STAFF_B_CURRENT=1` `R1_LEGACY_HIDDEN_CURRENT=1` `R1_ALL_SELF_COUNT=4` `R1_OTHER_USER_HIDDEN=1` `R1_SOURCE_LABELS=1` `R1_UNREAD_CURRENT=1` `R1_MARK_ALL_A_ISOLATED=1` `R1_MARK_ALL_ALL_EXPLICIT=1` `R1_GROUP_LEGACY=1` `R1_GO_TEST_EXIT=0` | 仍按 user_id 全量返回 → `R1_STAFF_A_CURRENT=0`/`R1_LEGACY_HIDDEN_CURRENT=0`；orgB 看到 A 或顾客 C → `R1_STAFF_B_CURRENT=0`；all 出现他人 O 或漏本人 legacy → `R1_ALL_SELF_COUNT!=4`/`R1_OTHER_USER_HIDDEN=0`；来源错配 → `R1_SOURCE_LABELS=0`；orgA mark-all 改动 customer/B/legacy → `R1_MARK_ALL_A_ISOLATED=0` |
| R2 | 真实测试 PG/服务 helper：`NotifyCustomer`、`NotifyStaff`、`NotifyUsersBySiteWithAction`、`NotifyMerchantAdmins`、`NotifyUsersBySite`；`face_review` 第二证件 reject 路径；同账号 staff context 查询列表 | `bash scripts/verify-3824.sh r2` | `docs/evidence/3824/R2-backend-audience-create.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_CREATE_CUSTOMER=1` `R2_CREATE_STAFF=1` `R2_CREATE_SITE_BROADCAST=1` `R2_CREATE_MERCHANT_ADMIN=1` `R2_SECOND_DOC_CUSTOMER=1` `R2_SECOND_DOC_HIDDEN_FROM_STAFF=1` `R2_GO_TEST_EXIT=0` | 任一创建点 audience 为空或 staff org 错 → 对应 token 归零；第二证件通知进入 staff current 列表 → `R2_SECOND_DOC_HIDDEN_FROM_STAFF=0`/`R2_SECOND_DOC_CUSTOMER=0` |
| R3 | vitest jsdom；fetch 桩：customer/org token、list current/all 含 customer/staff/legacy 与 source_name、unread-count current/all、mark-all；H5 Profile + weapp Profile + 共享 Messages；`loginSuccess` 事件 | `bash scripts/verify-3824.sh r3`（vitest `notification-context-3824.test.jsx`，真实 `render(`/`fireEvent`/`screen`） | `docs/evidence/3824/R3-mobile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_CURRENT_DEFAULT=1` `R3_ALL_TAB_SCOPE=1` `R3_SOURCE_GROUP_RENDER=1` `R3_GROUP_FILTER=1` `R3_MARK_ALL_CURRENT=1` `R3_MARK_ALL_ALL=1` `R3_H5_AND_WEAPP=1` `R3_PROFILE_BADGE_REFRESH=1` `R3_VITEST_EXIT=0` | 默认请求 all/展示 legacy 于 current → `R3_CURRENT_DEFAULT=0`；全部 tab 不带 `scope=all` 或不显示来源 → `R3_ALL_TAB_SCOPE=0`/`R3_SOURCE_GROUP_RENDER=0`；current mark-all 传 all → `R3_MARK_ALL_CURRENT=0`；Profile 未在登录点切换后刷新 → `R3_PROFILE_BADGE_REFRESH=0` |
| R4 | `scripts/verify-3824-ui.mjs pc`：esbuild 打包真实 `NotificationCenter` + headless Chromium；fetch 桩返回 current/all 列表与 source_name；点击全部消息/全部已读 | `bash scripts/verify-3824.sh r4` | `docs/evidence/3824/R4-pc-message-center.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；Chromium DOM render；`R4_PC_CURRENT_DEFAULT=1` `R4_PC_ALL_SWITCH=1` `R4_PC_SOURCE_LABEL=1` `R4_PC_MARK_ALL_CURRENT=1` `R4_PC_MARK_ALL_ALL=1` `R4_PC_DOM_ERRORS=0` `R4_UI_EXIT=0` | 初始就请求 all → `R4_PC_CURRENT_DEFAULT=0`；无全部切换/来源不渲染 → `R4_PC_ALL_SWITCH=0`/`R4_PC_SOURCE_LABEL=0`；mark-all scope 错 → `R4_PC_MARK_ALL_CURRENT=0`/`R4_PC_MARK_ALL_ALL=0`；DOM 抛异常 → `R4_PC_DOM_ERRORS!=0`；Chromium 缺失 exit 2 判 FAIL |
| R5 | 修后干净工作树；迁移文件与 `defaultMigrationArtifacts`；6 源文件 ESLint；fresh H5/weapp/PC build；wxml 探针 | `bash scripts/verify-3824.sh r5` | `docs/evidence/3824/R5-build-migration-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_GO_BUILD_EXIT=0` `R5_MIGRATION_TEST_EXIT=0` `R5_MIGRATION_ARTIFACT=1` `R5_ESLINT_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_ESLINT_FILES=6` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML=0` `R5_PC_BUILD_EXIT=0` | build 非 0；迁移工件测试失败/缺 up 或 down/未登记 artifact → 对应 token 归零；ESLint 有 `no-undef` 或文件数非 6；H5/weapp/PC build 失败；wxml 原生 HTML 命中非 0 |
| R6 | 修后 3 份核心文档（先文档后代码） | `bash scripts/verify-3824.sh r6`（只读文档静态审计） | `docs/evidence/3824/R6-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_FEATURES_CONTRACT=1` `R6_API_CONTRACT=1` `R6_UI_CONTRACT=1` `R6_DOC_AUDIT_EXIT=0` | 任一文档缺 `#3824`/新参数/字段/legacy 口径，或仍保留旧「仅按 user_id」断言 → 对应 token 归零；审计脚本异常 → `R6_DOC_AUDIT_EXIT` 非 0 |

### Assertions

- **R1**：`R1_CUSTOMER_CURRENT=1`、`R1_STAFF_A_CURRENT=1`、`R1_STAFF_B_CURRENT=1`、`R1_LEGACY_HIDDEN_CURRENT=1`、`R1_ALL_SELF_COUNT=4`、`R1_OTHER_USER_HIDDEN=1`、`R1_SOURCE_LABELS=1`、`R1_UNREAD_CURRENT=1`、`R1_MARK_ALL_A_ISOLATED=1`、`R1_MARK_ALL_ALL_EXPLICIT=1`、`R1_GROUP_LEGACY=1`、`R1_GO_TEST_EXIT=0`。用户面语义：顾客/组织 A/组织 B 三个上下文互不泄漏，legacy 仅全量可见；来源与未读/mark-all 同源。
- **R2**：`R2_CREATE_CUSTOMER=1`、`R2_CREATE_STAFF=1`、`R2_CREATE_SITE_BROADCAST=1`、`R2_CREATE_MERCHANT_ADMIN=1`、`R2_SECOND_DOC_CUSTOMER=1`、`R2_SECOND_DOC_HIDDEN_FROM_STAFF=1`、`R2_GO_TEST_EXIT=0`。用户面语义：每个生产通知创建点显式写入受众；报告中的第二证件顾客通知不再出现在员工工作台。
- **R3**：`R3_CURRENT_DEFAULT=1`、`R3_ALL_TAB_SCOPE=1`、`R3_SOURCE_GROUP_RENDER=1`、`R3_GROUP_FILTER=1`、`R3_MARK_ALL_CURRENT=1`、`R3_MARK_ALL_ALL=1`、`R3_H5_AND_WEAPP=1`、`R3_PROFILE_BADGE_REFRESH=1`、`R3_VITEST_EXIT=0`。用户面语义：H5/weapp 消息页默认当前身份、个人中心可切全部消息并看来源/筛选；当前视图 mark-all 不动其他上下文；登录点切换更新角标。
- **R4**：`R4_PC_CURRENT_DEFAULT=1`、`R4_PC_ALL_SWITCH=1`、`R4_PC_SOURCE_LABEL=1`、`R4_PC_MARK_ALL_CURRENT=1`、`R4_PC_MARK_ALL_ALL=1`、`R4_PC_DOM_ERRORS=0`、`R4_UI_EXIT=0`。用户面语义：PC 铃铛默认当前组织，可切全部消息并显示来源；mark-all 参数与当前视图一致。
- **R5**：`R5_GO_BUILD_EXIT=0`、`R5_MIGRATION_TEST_EXIT=0`、`R5_MIGRATION_ARTIFACT=1`、`R5_ESLINT_EXIT=0`、`R5_ESLINT_UNDEF=0`、`R5_ESLINT_FILES=6`、`R5_H5_BUILD_EXIT=0`、`R5_WEAPP_BUILD_EXIT=0`、`R5_WEAPP_RAW_HTML=0`、`R5_PC_BUILD_EXIT=0`。
- **R6**：`R6_FEATURES_CONTRACT=1`、`R6_API_CONTRACT=1`、`R6_UI_CONTRACT=1`、`R6_DOC_AUDIT_EXIT=0`。
- **provenance**：6 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3824` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 Go 全量 suite 行；不得使用 `tmp/` 或仓库外路径作为产物；不得以构建通过/静态 grep 替代 R3/R4 的真实 render/DOM 证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3824/R1-backend-context.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3824/R2-backend-audience-create.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3824/R3-mobile-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3824/R4-pc-message-center.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3824/R5-build-migration-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3824/R6-doc-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3824.sh r1` | `docs/evidence/3824/R1-backend-context.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；定向 Go 用例 `-run 'TestNotificationContext3824'`；输出 `R1_CUSTOMER_CURRENT=1` `R1_STAFF_A_CURRENT=1` `R1_STAFF_B_CURRENT=1` `R1_LEGACY_HIDDEN_CURRENT=1` `R1_ALL_SELF_COUNT=4` `R1_OTHER_USER_HIDDEN=1` `R1_SOURCE_LABELS=1` `R1_UNREAD_CURRENT=1` `R1_MARK_ALL_A_ISOLATED=1` `R1_MARK_ALL_ALL_EXPLICIT=1` `R1_GROUP_LEGACY=1` `R1_GO_TEST_EXIT=0` | `R1_CUSTOMER_CURRENT=1` `R1_STAFF_A_CURRENT=1` `R1_STAFF_B_CURRENT=1` `R1_LEGACY_HIDDEN_CURRENT=1` `R1_ALL_SELF_COUNT=4` `R1_OTHER_USER_HIDDEN=1` `R1_SOURCE_LABELS=1` `R1_UNREAD_CURRENT=1` `R1_MARK_ALL_A_ISOLATED=1` `R1_MARK_ALL_ALL_EXPLICIT=1` `R1_GROUP_LEGACY=1` `R1_GO_TEST_EXIT=0` | 仍按 user_id 全量返回或 legacy 进入 current → 对应 token 0；org B 看见 A/C 或 all 看见他人 → `R1_STAFF_B_CURRENT=0` / `R1_OTHER_USER_HIDDEN=0`；来源错配 → `R1_SOURCE_LABELS=0`；orgA mark-all 改动其他上下文 → `R1_MARK_ALL_A_ISOLATED=0`；all 不包含本人 legacy → `R1_ALL_SELF_COUNT!=4` | dev |
| R2 | `bash scripts/verify-3824.sh r2` | `docs/evidence/3824/R2-backend-audience-create.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；定向 Go 用例 `-run 'TestNotificationAudienceCreate3824'`；输出 `R2_CREATE_CUSTOMER=1` `R2_CREATE_STAFF=1` `R2_CREATE_SITE_BROADCAST=1` `R2_CREATE_MERCHANT_ADMIN=1` `R2_SECOND_DOC_CUSTOMER=1` `R2_SECOND_DOC_HIDDEN_FROM_STAFF=1` `R2_GO_TEST_EXIT=0` | `R2_CREATE_CUSTOMER=1` `R2_CREATE_STAFF=1` `R2_CREATE_SITE_BROADCAST=1` `R2_CREATE_MERCHANT_ADMIN=1` `R2_SECOND_DOC_CUSTOMER=1` `R2_SECOND_DOC_HIDDEN_FROM_STAFF=1` `R2_GO_TEST_EXIT=0` | 任一创建点 audience/org 缺失或错误 → 对应 token 0；第二证件通知进入 staff current 或 audience!=customer → `R2_SECOND_DOC_HIDDEN_FROM_STAFF=0` / `R2_SECOND_DOC_CUSTOMER=0` | dev |
| R3 | `bash scripts/verify-3824.sh r3` | `docs/evidence/3824/R3-mobile-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；单文件 vitest jsdom + 真实 `render(` + `fireEvent` + `screen` + `waitFor`；输出 `R3_CURRENT_DEFAULT=1` `R3_ALL_TAB_SCOPE=1` `R3_SOURCE_GROUP_RENDER=1` `R3_GROUP_FILTER=1` `R3_MARK_ALL_CURRENT=1` `R3_MARK_ALL_ALL=1` `R3_H5_AND_WEAPP=1` `R3_PROFILE_BADGE_REFRESH=1` `R3_VITEST_EXIT=0` | `R3_CURRENT_DEFAULT=1` `R3_ALL_TAB_SCOPE=1` `R3_SOURCE_GROUP_RENDER=1` `R3_GROUP_FILTER=1` `R3_MARK_ALL_CURRENT=1` `R3_MARK_ALL_ALL=1` `R3_H5_AND_WEAPP=1` `R3_PROFILE_BADGE_REFRESH=1` `R3_VITEST_EXIT=0` | 默认请求 all/legacy 进入 current → `R3_CURRENT_DEFAULT=0`；全部 tab 不带 scope=all/不渲染来源 → `R3_ALL_TAB_SCOPE=0`/`R3_SOURCE_GROUP_RENDER=0`；来源筛选参数错 → `R3_GROUP_FILTER=0`；current mark-all 传 all → `R3_MARK_ALL_CURRENT=0`；Profile 切换后不刷新 → `R3_PROFILE_BADGE_REFRESH=0` | dev |
| R4 | `bash scripts/verify-3824.sh r4` | `docs/evidence/3824/R4-pc-message-center.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；Chromium DOM render `scripts/verify-3824-ui.mjs`；输出 `R4_PC_CURRENT_DEFAULT=1` `R4_PC_ALL_SWITCH=1` `R4_PC_SOURCE_LABEL=1` `R4_PC_MARK_ALL_CURRENT=1` `R4_PC_MARK_ALL_ALL=1` `R4_PC_DOM_ERRORS=0` `R4_UI_EXIT=0` | `R4_PC_CURRENT_DEFAULT=1` `R4_PC_ALL_SWITCH=1` `R4_PC_SOURCE_LABEL=1` `R4_PC_MARK_ALL_CURRENT=1` `R4_PC_MARK_ALL_ALL=1` `R4_PC_DOM_ERRORS=0` `R4_UI_EXIT=0` | 初始请求 all → `R4_PC_CURRENT_DEFAULT=0`；无全部切换/来源不显示 → `R4_PC_ALL_SWITCH=0`/`R4_PC_SOURCE_LABEL=0`；mark-all scope 错 → `R4_PC_MARK_ALL_CURRENT=0`/`R4_PC_MARK_ALL_ALL=0`；DOM 异常 → `R4_PC_DOM_ERRORS!=0`；Chromium 缺失 exit 2 判 FAIL | dev |
| R5 | `bash scripts/verify-3824.sh r5` | `docs/evidence/3824/R5-build-migration-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；Go build + 迁移工件定向测试 + 6 文件 ESLint + fresh 三端 build + wxml 探针；输出 `R5_GO_BUILD_EXIT=0` `R5_MIGRATION_TEST_EXIT=0` `R5_MIGRATION_ARTIFACT=1` `R5_ESLINT_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_ESLINT_FILES=6` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML=0` `R5_PC_BUILD_EXIT=0` | `R5_GO_BUILD_EXIT=0` `R5_MIGRATION_TEST_EXIT=0` `R5_MIGRATION_ARTIFACT=1` `R5_ESLINT_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_ESLINT_FILES=6` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML=0` `R5_PC_BUILD_EXIT=0` | Go build 失败；迁移工件行缺失/up/down 缺失或测试失败 → `R5_MIGRATION_ARTIFACT=0`/`R5_MIGRATION_TEST_EXIT!=0`；ESLint `no-undef` 或文件数≠6；任一 build 失败；wxml 原生 HTML 命中非 0 | dev |
| R6 | `bash scripts/verify-3824.sh r6` | `docs/evidence/3824/R6-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；只读文档静态审计；输出 `R6_FEATURES_CONTRACT=1` `R6_API_CONTRACT=1` `R6_UI_CONTRACT=1` `R6_DOC_AUDIT_EXIT=0` | `R6_FEATURES_CONTRACT=1` `R6_API_CONTRACT=1` `R6_UI_CONTRACT=1` `R6_DOC_AUDIT_EXIT=0` | 任一核心文档缺 `#3824`/新参数/字段/legacy 口径或仍保留旧「仅按 user_id」断言 → 对应 token 0；审计脚本异常 → `R6_DOC_AUDIT_EXIT` 非 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth**
  1. Issue #3824 正文的 Owner 验收现象、A/B/C 选项、推荐 B+C 混合方案及 5 条建议（服务端过滤、全量来源、未读/mark-all、跨端、测试）。
  2. 实现真值（baseline `origin/develop` @ `bcec60e3f`）：`backend/handlers/notification.go`、`backend/models/models.go`、`backend/services/notification.go`、`backend/middleware/iam.go`、`backend/database/db.go`、`frontend-mobile/src/pages/{Messages,Profile}.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`。
  3. 端点权威：`backend/main.go` 注册表；`bash scripts/api-endpoint-check.sh --extract` 已确认本计划引用的全部通知端点存在且均属既有路由，本单不新增路由。
  4. 文档权威：`AGENTS.md` `## Core Documents`；`docs/spec/features.md` §7；`docs/spec/api/api.md` §8.18；`docs/spec/ui/ui.md` §2.20 / §3.28.5；登录上下文模型见 `docs/cases/account-select.md:221-222`。
  5. 测试基线：`backend/handlers/notification_test.go`（现有 JWT sub→local id 映射）、`backend/database/db_artifacts_3720_test.go`（迁移工件测试模式）、`frontend-mobile/vitest.config.js`、`frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx`（render/fetch/Taro 桩模式）、`scripts/verify-3492-ui.mjs`（PC esbuild + headless Chromium 模式）。

- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/notifications` | `backend/main.go:874`；`handlers.GetNotifications` | 新增 `scope/group` 查询参数与来源字段；默认 current |
| `GET /api/notifications/unread-count` | `backend/main.go:873`；`handlers.GetUnreadCount` | 与列表同谓词；支持 `scope/group` |
| `POST /api/notifications/mark-all-read` | `backend/main.go:875`；`handlers.MarkAllNotificationsRead` | 与列表同谓词；默认只标当前上下文 |
| `GET /api/notifications/:id` | `backend/main.go:876`；`handlers.GetNotificationDetail` | 仅本人可读；改用 IdentityCtx 保持 owner 查询 |
| `POST /api/notifications/:id/read` | `backend/main.go:877`；`handlers.MarkNotificationRead` | 仅本人该行；改用 IdentityCtx 保持 owner 查询 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3824/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。

- **工具预检 / 盲区**
  1. 本轮 `/analyze` 只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint` / `contract-tokens --lint-plan`），未运行 Go/node/npm/vitest/ESLint/Vite、未连接数据库、未创建 worktree；R1–R6 证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
  2. 后端测试使用真实 PostgreSQL testfixtures（`backend/handlers/testfixtures`），遵守 `scripts/check-test-fixtures.sh`：测试数据用 `SetupTestDB`/`ResetTestDB`，不得新建连接或局部 DDL；`notification_test.go` 现有 `setupMockIAMAndDB` 夹具保持最小修改。
  3. R3 使用 jsdom 不是微信原生容器，R4 使用 headless Chromium 不是真实 PC 浏览器；R5 fresh H5/weapp/PC build + wxml 原生 HTML 探针兜底；真机/预生产视觉与账号回评属于验收阶段人工清单，不伪造证据。
  4. 迁移版本 `20261230001` 严格大于 baseline 最新 `20261225001`；若开工前 `origin/develop` 出现更高版本或同号迁移，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不得覆盖或悄悄改版本。
  5. 现有未跟踪文件（如其他编号 `docs/evidence/3816/` 等）不触碰、不纳入本单 Files；本单只新增/修改下列文件。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|---|---|
| D1 | 采用 B+C 混合：当前上下文默认隔离 + 个人中心全量消息（本人所有 audience，带来源/分组/筛选）；服务端强制，不依赖前端隐藏 | Architect 已锁定（Issue #3824 推荐方案 + Owner 验收反馈） |
| D2 | 受众模型仅 `customer` / `staff` + 存量 `legacy`（NULL/空）；`staff` 必须带目标 `org_id`（site/merchant org）；不引入共享已读的跨上下文 global 通知，避免破坏「mark-all 不影响其他上下文」；未来平台公告另立扩展 | Architect 已锁定（最小可解释模型；D2/D3 唯一谓词） |
| D3 | 当前上下文判定：`middleware.GetOrgID(ctx)==""` 为顾客（`audience=customer`）；`orgID!=""` 为组织（`audience=staff AND org_id=orgID`）；不按 `GetBusinessRole` 放宽，不按 tenant 放开跨 org | Architect 已锁定（复用 JWT 登录点模型，`GetOrgID` 来自 `OptionalIAMInterceptor`） |
| D4 | 通知查询/详情/已读使用 `database.IdentityCtx(ctx)` + 显式 `user_id=self`，绕过 GORM 自动租户 scope；来源名查询使用 IdentityCtx 批量查 sites/merchants；禁止扩大到他人/未过滤业务对象 | Architect 已锁定（F8 + 隔离安全边界） |
| D5 | **不猜测性回填**存量 audience；存量 NULL 为 legacy，不进 current 铃铛/未读/mark-all，只在 `scope=all` 以「历史通知」展示；无参数旧客户端默认 current，行为改变有文档和无泄漏保证 | Architect 已锁定（不静默丢失、不泄漏） |
| D6 | 所有生产通知创建点显式写 audience/org：`NotifyCustomer`/`NotifyStaff` 替代模糊 `Notify`；`NotifyUsersBySite*`/`NotifyMerchantAdmins` 内部统一种类；`id_verify` 永远 customer；所有点见 D4 映射表 | Architect 已锁定（编译期强制受众 + F4/F5） |
| D7 | 未读数/mark-all 与列表共用 `notificationQuery`；current 默认只作用当前上下文；`scope=all` 显式全量；单条详情/已读仅本人，跨上下文全量入口可打开本人通知 | Architect 已锁定（Issue 建议 4 + 5） |
| D8 | 移动端复用 `Messages.jsx` 双端共享，新增「当前身份/全部消息」tab、来源 badges/分组筛选、同 scope mark-all；Profile 未读只显示当前上下文并在 `loginSuccess`/页面显示刷新；不新增页面/路由/原生 HTML 控件 | Architect 已锁定（F6 + 跨端规则） |
| D9 | PC `NotificationCenter` 默认当前组织，增加全部消息切换/来源标注/同 scope mark-all；不改既有通知路由解析（`resolveNotificationRoute`）与动作直达语义 | Architect 已锁定（F7 + 回归保护） |
| D10 | 验证边界：R1/R2 为定向 Go 测试（真实 PG）；R3 为 vitest jsdom 真实 `render(`/`fireEvent`/`screen`；R4 为 esbuild + Chromium 真实 DOM；R5 为 build/迁移工件/ESLint/weapp 探针；R6 文档静态；全量后端 suite 与真机/预生产验收不在行级命令 | Architect 已锁定（#70 验证层级 + `verification-matrix.md`） |
| D11 | 选择器/标签登记：`WARN:CHECK_UNKNOWN_TAG enhancement/status:todo/size:L` 为流程/规模标签；selector 返回 5 模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）；`checks_applied` 按此写入；未选模块以最小步骤/`SKIP:CHECK_NOT_SELECTED` 记录 | Architect 已锁定 |
| D12 | 文档与断言：Core Update 先改 3 份核心文档；`notification_test.go` 既有断言按语义变更同批更新（见「被翻转的既有断言」）；不修改共享验收工具/规则；`scripts/verify-3824.sh` 是新增单 issue runner，不改既有 `verify-*` | Architect 已锁定 |

## Out of Scope

- 不新增通知表、归档/分页/游标接口或通知中心独立页面/路由；复用既有 5 个通知端点。
- 不做存量 audience 的猜测式回填、不按 type/org 重写历史行；不删除/归档历史通知。
- 不引入平台级 `global` 公告模型、不新增跨上下文共享已读状态表；未来平台公告或按通知审计需要另立 Issue。
- 不改变通知的 `action_type`/`ref_type`/`action_data` 业务跳转链路（`MessageDetail.jsx`、PC `resolveNotificationRoute`、维修/转出/发票/定损动作直达保持）。
- 不改变 `GetNotificationDetail` 的 `ref.damage` 分账户计算与展示契约，不改结算/退款/维修业务逻辑。
- 不改 PC 顶栏布局/权限、不新增 PC 通知页面；不引入新依赖。
- 不在 `/analyze` 执行 Go/npm/build/DB，不运行全量 `go test ./...` / `npm run smoke` 作为行级证据；不在本单发布预生产/生产或做真机人工验收（验收阶段人工清单承接）。
- 不修改既有 `scripts/verify-3492-ui.mjs`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`plan-lint` 等共享验收规则/脚本；不触碰其它未跟踪证据目录。

### Workload

- Size: L
- Basis: 约 24 个后端产品文件（模型/迁移/db 工件/通知服务/全部创建点）+ 6 个前端源文件 + 3 个测试/渲染脚本 + 3 份核心文档 + 1 个 verify runner（6 行合同/R1–R6 产物）+ plan/evidence/pre-ready 元数据；含 migration/API 契约变化与跨 H5/weapp/PC 验证，按 `docs/ops/workload-sizing.md` rubric 标 L。
- Confidence: high（基线源码、JWT 上下文模型、创建点清单、通知测试/渲染基础设施与核心文档锚点均已只读核对；`api-endpoint-check` 与 `plan-lint` 在 accept 前复核）。

### Files（变更文件清单）

- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20261230001_notification_audience_3824.up.sql`
- `backend/database/migrations/20261230001_notification_audience_3824.down.sql`
- `backend/services/notification.go`
- `backend/services/point_batches.go`
- `backend/services/return_reminder_scheduler.go`
- `backend/services/warning_notification.go`
- `backend/handlers/notification.go`
- `backend/handlers/logistics_monitor.go`
- `backend/handlers/settlement_lifecycle.go`
- `backend/handlers/renewal.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/quote.go`
- `backend/handlers/user_management_idcard.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/face_review.go`
- `backend/handlers/identity_lifecycle.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/member_invite_2114.go`
- `backend/handlers/site_member_transfer.go`
- `backend/handlers/invoice.go`
- `backend/handlers/merchant_invoice.go`
- `backend/handlers/appeal.go`
- `backend/handlers/warehouse.go`
- `backend/handlers/notification_test.go`
- `backend/handlers/notification_context_3824_test.go`
- `backend/database/db_artifacts_3824_test.go`
- `frontend-mobile/src/pages/Messages.jsx`
- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/services/api.js`
- `frontend-pc/src/components/NotificationCenter.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-mobile/scripts/page-smoke/notification-context-3824.test.jsx`
- `scripts/verify-3824-ui.mjs`
- `scripts/verify-3824.sh`
- `docs/spec/features.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/3824/plan.md`
- `docs/evidence/3824/R1-backend-context.txt`
- `docs/evidence/3824/R2-backend-audience-create.txt`
- `docs/evidence/3824/R3-mobile-render.txt`
- `docs/evidence/3824/R4-pc-message-center.txt`
- `docs/evidence/3824/R5-build-migration-lint.txt`
- `docs/evidence/3824/R6-doc-sync.txt`
- `docs/evidence/3824/evidence.json`
- `docs/evidence/3824/pre-ready-3824.json`

Model: DeepSeek V4.1 Flash 1214

