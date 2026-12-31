## Accepted Plan (Rev 1)

Issue: #3302 — [Sub-task of #3297] S4 工作场景展示路径盘点与收敛到解析器
Checks-Index: v1

Tags: code:go, doc, api-contract

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,doc,api-contract" --files "backend/handlers/personnel.go,backend/handlers/user_staff.go,backend/handlers/repair_service.go,backend/handlers/order.go,docs/spec/api/api.md,docs/spec/ui/ui.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> 选择器触发 `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md`（cap=5）：被丢弃模块统一记 `SKIP:CHECK_NOT_SELECTED`，其硬要求由 `AGENTS.md` 既有规则承载（新逻辑必须可达、展示失败不得静默吞错、无迁移/无新枚举、核心文档单一口径）。
> 选择器未输出 `WARN:CHECK_UNKNOWN_TAG`（`code:go` / `doc` / `api-contract` 均在 `prompts/checks/index.tsv` 注册）。
> **light 边界**：本轮只读 `gh` / `git fetch|show|log|diff|grep` / `sed` / `awk` / `ls` / `bash scripts/work_deps.sh --lint-decl` / `bash scripts/api-endpoint-check.sh`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 在 heavy 节点生成。

## 0. 事实口径（origin/develop `7c04ac400`，只读核对）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 依赖的两个上游仍是待办 | `gh issue view 3299 --json labels` → `status:todo`；`gh issue view 3300 --json labels` → `status:todo` | 本单 plan 可锁定，但 `/work` 必须等 `#3299`、`#3300` 均 `status:done` 才开工（`## Dependencies`） |
| S1 契约（本单唯一消费面） | `#3299` 正文「单一解析 owner」 | `services.Audience`（`AudienceStaff` / `AudienceCustomer`）、`services.ResolveDisplayName(...)`、`services.LoadTenantNicknames(db, tenantID, userIDs)`；**S4 不重新实现解析优先级** |
| 组织昵称不是 `users` 行 | `#3299` 正文数据模型；`#3300` 非目标「不得改写 `users.name` / `users.nickname` / IAM 账户名」 | 展示必须读 `tenant_user_profiles(tenant_id, user_id, nickname)`，不能再从 `users` 推 |
| 唯一现存「昵称优先」自写拼接 | `backend/handlers/repair_service.go:424-434`（`n := u.Name; if n == "" { n = u.Nickname }`） | 与 Owner 口径**相反**（工作场合不得回退个人昵称）→ 必须删除并由解析器替代 |
| 第二处自写展示链 | `backend/handlers/api.go:324-347`（`resolveUserNamesByIAMSub`：name → username → phone） | 同样必须收敛（phone 兜底不在 Owner 口径内） |
| 人员管理「姓名」列读 `users.name` | `backend/handlers/personnel.go:312/370/454`；PC 列 `frontend-pc/src/pages/StaffManagement.jsx:530-536` | 同一条记录还被编辑页**回填**：`StaffEdit.jsx:73`（`name: editingUser.name`）+ `StaffEdit.jsx:110` 提交，`api.js:513` → `PUT /api/users/:id` |
| 编辑页权威数据源 | `frontend-pc/src/pages/StaffEdit.jsx:41-55`（`staffApi.getUser` → `/api/admin/staff/:id`）、`frontend-pc/src/services/api.js:506`；后端 `backend/handlers/user_staff.go:1428` | **写安全约束**：`GET /api/admin/staff/:id` 的 `name` 若改成组织昵称，编辑页保存会把组织昵称写进 `users.name`（违反 #3300）→ 该字段必须保持个人姓名 |
| 人员管理列表 ↑ 编辑页用同一记录做首屏回填 | `StaffManagement.jsx:613`（`navigate('/staff/:id/edit', { state: { user: record } })`）+ `StaffEdit.jsx:36`（`location.state?.user`） | 列表的 `name` 也不能直接改成组织昵称，否则刷新失败时会把组织昵称当姓名保存 → 列表新增 `display_name`，列渲染 `display_name or name` |
| 订单日志接口顾客可用 | `backend/main.go:760-762`（`userOptionalAuth` 下 `GET /api/orders/:id`、`GET /api/orders/:id/logs`）+ `backend/handlers/order.go:1504`（`GetOrderLogs`） | 同一 handler 同时服务 staff 与顾客 → 受众必须按请求判定，否则顾客会看到组织昵称 |
| 维修服务详情同样双入口 | `backend/main.go:826`（`GET /api/user/repair-services/:id`）与 `backend/main.go:483`（`GET /api/admin/repair-services`）共用 `repair_service.go` 的 `Get` | 同上：技师名按受众解析 |
| 维修工单记录接口顾客可用 | `backend/main.go:855`（`userOptionalAuth` 下 `GET /api/repair-requests/:id/records`）→ `backend/handlers/repair_request.go:412` | 同上 |
| 申诉列表双路由共用 handler | `backend/main.go:710`（`GET /api/appeals`，staff）与 `:713`（`GET /api/user/appeals`，顾客）→ `backend/handlers/appeal.go:26` | 同上；顾客侧应显示个人昵称 |
| 活动日志操作人当前是原始 UUID | `backend/handlers/activity_log.go:140-147`（`operator = *h.ChangedBy`）、`backend/models/models.go:1043`（`ChangedBy` 为 `uuid`） | 既有展示缺陷：员工工作台显示 36 位 UUID；本单一并收敛为展示名 |
| 审计日志 `actor_name` 是写入快照，历史行才回填 | `backend/handlers/audit_log.go:65-90`（`enrichAuditLogs` 只补空值）、`services.ExportAuditLogs`（导出快照列） | 回填值按解析器解析；已落库的快照与导出列保持不可变（审计完整性） |
| 人员管理与成员查询走多视图 | `backend/handlers/personnel.go:93-113`（merchant/site/system 三视图） | 三视图都要解析；`namespace_admin`（system view）按**目标租户**解析 |
| 前端无 DOM 测试运行时 | `frontend-pc/package.json:6-12` 无 `test` 脚本；无 `vitest` / `jsdom` / `@testing-library` | PC 接线证据沿用仓库既定做法：`node --test` 源码结构断言 + Decision Lock Architect 豁免（同 #3266 D7） |

## 1. 展示路径盘点（Owner 口径：staff = 组织昵称→个人姓名；customer = 个人昵称→个人姓名）

> 行号为 `origin/develop 7c04ac400` 的 `git show origin/develop:<file> | grep -n` 结果。受众 = 该响应/文档的**读者**，不是被展示的人。
> 「本单处理」为空表示**本单不改**，但已登记并在 R3/R4 中有回归断言。

| # | 位置 | 当前来源 | 受众 | 本单处理 |
|---|------|----------|------|----------|
| 1 | `backend/handlers/personnel.go:312/370/454`（`GET /api/admin/personnel` 三视图） | `users.name` | staff | 新增 `display_name`（`Name` 保持个人姓名）；三视图均按各自租户批量解析 |
| 2 | `frontend-pc/src/pages/StaffManagement.jsx:530-536`（人员管理「姓名」列） | 列表 `name` | staff | 列 render 改 `display_name or name`；编辑页首屏回填仍读 `name` |
| 3 | `backend/handlers/user_staff.go:147`（`GET /api/staff` 员工列表） | `users.name` | staff | `name` 就地解析（纯展示，无表单回填消费者） |
| 4 | `backend/handlers/user_staff.go:1428`（`GET /api/admin/staff/:id` 成员详情/编辑页回显） | `users.name` + `nickname` | staff | **`name` 保持个人姓名**（写安全）；新增只读 `display_name`；组织昵称回显由 #3301(S3) 字段承担 |
| 5 | `backend/handlers/user_staff.go:655`（`POST /api/users` 创建结果） | `users.name` | staff | 就地解析 |
| 6 | `backend/handlers/user_staff.go:2457/2480`（`GET /api/users/check` 冲突提示） | `users.name` | staff | 按目标用户租户解析 |
| 7 | `backend/handlers/staff_members.go:248`（`GET /api/staff/members`） | `users.name` | staff | 就地解析（批量一次） |
| 8 | `backend/handlers/platform_staff.go:106`（`GET /api/admin/platform-staff`） | `users.name` | staff | 按平台租户解析 |
| 9 | `backend/handlers/merchant.go:122`（商户列表 `admin_name`） | `users.name` | staff | 按商户租户解析 |
| 10 | `backend/handlers/site.go:194/1201`（网点成员名） | `users.name` | staff | 按网点租户解析 |
| 11 | `backend/handlers/user_management.go:300`（`GET /api/admin/user-management/:id`） | `users.name` | staff（namespace 跨租户） | 按**目标租户**解析；`nickname` 字段语义不变（个人昵称） |
| 12 | `backend/handlers/technician_profile.go:56-58`（列表/选项/公开详情） | `users.name` | staff + 顾客（`/common/repair-technicians`） | 按请求受众解析（`displayAudience(ctx)`） |
| 13 | `backend/handlers/property.go:73-75`（待核定属性值提交人） | `users.name` | staff | 就地解析 |
| 14 | `backend/handlers/audit_log.go:81-82`（审计 `actor_name` 空值回填） | `users.name` | staff | 回填值按日志租户解析；快照/导出不变 |
| 15 | `backend/handlers/activity_log.go:140-147`（`GET /api/instruments/:id/activity-log` 操作人） | 原始 `changed_by` UUID | staff | 解析为展示名（保留 `system` 语义） |
| 16 | `backend/handlers/repair_service.go:424-434`（`resolveUserNamesByAnyID`：任务行/时间线操作者） | name→nickname→username（**反口径**） | staff + 顾客 | 删除自写链，改解析器（按受众）；调用点 `:690/:703/:727/:737/:958/:1990` |
| 17 | `backend/handlers/repair_service_admin_2129.go:106/170` | 同上 helper | staff | 随 helper 收敛 |
| 18 | `backend/handlers/api.go:324-347`（`resolveUserNamesByIAMSub`；`:165 repair_worker_name`、`:206 booker_name`、`:339`） | name→username→phone | staff | 删除自写链，改解析器 |
| 19 | `backend/handlers/repair.go:458/559`（乐器维修记录 `worker_name`） | 同上 helper | staff | 随 helper 收敛 |
| 20 | `backend/handlers/repair_request.go:412`（工单记录 `worker_name`） | 同上 helper | staff + 顾客 | 随 helper 收敛（按受众） |
| 21 | `backend/handlers/repair_request.go:175/1271`（报修人） | `users.name` | staff | 就地解析 |
| 22 | `backend/handlers/order.go:153`（`GET /api/merchant/orders` 顾客姓名） | `users.name` | staff | 就地解析 |
| 23 | `backend/handlers/order.go:441`（商户订单详情顾客姓名） | `users.name` + IAM 兜底 | staff | 先保持 IAM 兜底，再解析 |
| 24 | `backend/handlers/order.go:1569-1610`（订单时间线操作人，`GetOrderLogs` 双入口） | `users.name` + IAM 兜底 | staff + 顾客 | 按受众解析；`system`/`顾客` 占位语义保留 |
| 25 | `backend/handlers/merchant_invoice.go:69/265`（`customer_name`） | `users.name` | staff | 就地解析 |
| 26 | `backend/handlers/report.go:67`（定损报告 PDF「用户」） | `users.name` | staff | 解析后写入 PDF |
| 27 | `backend/services/collection_reminder_scheduler.go:105-125`（催缴通知正文/附件） | `users.name` | staff（收件人=网点员工） | 显式 `AudienceStaff` + 订单租户解析 |
| 28 | `backend/handlers/appeal.go:130/194`（申诉人，双路由共用） | `users.name` | staff + 顾客 | 按受众解析（顾客侧=个人昵称） |
| 29 | `backend/handlers/user_staff.go:1949`（`GET/PUT /api/users/me` 本人） | `users.name` + `nickname` 双字段 | 本人/顾客 | **不变**（前端 `nickname or name`，`frontend-mobile/src/pages/Profile.jsx:240`、`pages-weapp/Profile.jsx:214`） |
| 30 | `backend/handlers/wechat_bind.go:272-279`（绑定合并确认页 `staff_name`） | 被废止员工 `users.name` | 顾客 | **不变**（#3300 明确保留该确认页口径） |
| 31 | `backend/handlers/auth.go:786`、`user_onboarding.go:51`（登录/引导返回本人 `name`） | 本人 | 本人 | 不变（本人视角，无第三方展示） |
| 32 | `backend/handlers/ownership.go:73`（所有权凭证 PDF `OwnerName`） | `users.name` | 顾客（法定文书） | 不变（文书用个人姓名；不属本子任务的展示名场景） |
| 33 | `backend/handlers/face_review.go:128/614`（实名审核队列/详情） | `users.name` | staff | 不变（`#3298` 专属，本单非目标） |
| 34 | `backend/handlers/iam_proxy.go` / `iam_orphan.go`（IAM 账户同步/孤儿面板） | IAM/本地账户名 | 平台管理员 | 不变（展示的是 IAM **账户名**，不是租户展示名；改口径需 S1 契约扩展，另立 Issue） |
| 35 | `backend/handlers/warehouse.go:287/456/665`、`services/payment_allocation.go:147`（写入 `operator_name` 快照） | `middleware.GetName(ctx)` | 审计快照 | 不变（写入快照，无展示读路径；展示侧走 #15/#24） |
| 36 | `backend/handlers/user_management.go:235-239`（用户导出列 `nickname`） | `users.nickname` | staff | 不变（列语义=个人昵称，不是展示名） |

## 2. 实现设计

### 2.1 新增 `backend/handlers/display_name.go`（唯一适配层，不含解析优先级）

```go
// displayAudience 把请求角色映射为 S1 的 Audience（单一映射点）。
// 只做角色→受众映射，不做任何名称拼接。
func displayAudience(ctx context.Context) services.Audience {
    if middleware.GetBusinessRole(ctx) == middleware.BusinessRoleCustomer {
        return services.AudienceCustomer
    }
    return services.AudienceStaff
}

// displayTenantIDFor：租户归属以“被展示的人所在行”的租户为准，
// 行租户缺失时才回退请求租户（namespace_admin 跨租户查看时不得用 JWT 自有租户）。
func displayTenantIDFor(ctx context.Context, rowTenantID string) string

// loadDisplayNames：单租户批量解析（一次 LoadTenantNicknames，禁止 N+1）；
// 解析优先级完全交给 services.ResolveDisplayName。
func loadDisplayNames(ctx context.Context, db *gorm.DB, tenantID string, audience services.Audience, users []models.User) map[string]string

// loadDisplayNamesByIDs：按 id/iam_sub 批量取用户 → 按租户分组 → loadDisplayNames。
// 供 resolveUserNamesByAnyID / resolveUserNamesByIAMSub 复用。
func loadDisplayNamesByIDs(ctx context.Context, db *gorm.DB, ids []string) map[string]string
```

约束（评审逐条核）：

1. **零拼接**：本文件不得出现 `u.Name` / `u.Nickname` 的优先级判断，只能调用 `services.ResolveDisplayName`。
2. **零 N+1**：`LoadTenantNicknames` 每个涉及租户最多一次；用户行一次 `WHERE id IN ? OR iam_sub IN ?`（沿用 `repair_service.go:421-424` 的查询形态）。
3. **展示失败显式**：装载失败 `log.Printf("[DisplayName] WARN: ...")` 后回退 `users.name`（best-effort，与 #1873/#2120 既有口径一致），**不得**静默返回空串；该行在 R3 有可达性断言。
4. **受众/租户判定唯一**：所有调用方只能经 `displayAudience` / `displayTenantIDFor` 得到二者，禁止各 handler 自写 `if role == "USER"`。

### 2.2 人员管理 / 成员（staff）

- `personnel.go`：`personnelRow` 新增 `DisplayName string \`json:"display_name"\``；三视图（merchant/site/system）在行装配处按视图租户批量解析并填 `DisplayName`；`Name` 保持 `users.name`（编辑回填安全）。
- `StaffManagement.jsx`：姓名列改 `render: (_, record) => record.display_name or record.name`（不改 `dataIndex` 之外任何逻辑）。
- `user_staff.go`：`ListStaff`（`:147`）、`CreateUser`（`:655`）、`CheckUserExists`（`:2457/2480`）就地解析；`GetStaffUser`（`:1428`）`name` **不动**，新增 `display_name`；`GetCurrentUser`（`:1949`）不做任何改动。
- `staff_members.go:248`、`platform_staff.go:106`、`merchant.go:122`、`site.go:194/1201`、`user_management.go:300`：按行租户就地解析（namespace 跨租户用例在 R1）。
- `technician_profile.go`：`technicianNameByUserID` 增 `ctx` 参数，内部走 `loadDisplayNames`（受众按请求判定，公开路由=顾客）。

### 2.3 订单 / 工单 / 日志 / 导出 / 通知（staff，双入口处按受众）

- `order.go`：`:153`、`:441` 就地解析；`resolveOperatorName` 内所有返回点（`:1573/:1589/:1601/:1607`）改走 `loadDisplayNamesByIDs`，`system`/`顾客` 占位与 IAM 兜底保持。
- `repair_service.go`：删除 `:424-434` 的 `name→nickname→username`，`resolveUserNamesByAnyID` 改调 `loadDisplayNamesByIDs(ctx, ...)`；`Get` 的 technician/customer 行（`:690/:703/:727`）随同一 helper 收敛。
- `api.go`：`resolveUserNamesByIAMSub` 改调 `loadDisplayNamesByIDs`；`:206 booker_name`、`:339` 同步。
- `repair.go:458/559`、`repair_request.go:412/175/1271`、`repair_service_admin_2129.go:106/170`：调用 helper 后自动收敛（不新增第二套实现）。
- `merchant_invoice.go:69/265`、`audit_log.go:81`、`property.go:73`、`report.go:67`：就地解析。
- `activity_log.go:140-147`：`Old`/`New` 之外的 `operator` 由 `ChangedBy` 解析；空值或 `system` 保持原样。
- `services/collection_reminder_scheduler.go:105-125`：`AudienceStaff` + `order.TenantID` 解析（收件人是网点员工）。

### 2.4 顾客场合（个人昵称优先）

- `appeal.go`：`ListAppeals` 用 `displayAudience(ctx)` 决定受众；`/user/appeals`（顾客）→ 个人昵称；`/appeals`（staff）→ 组织昵称。
- `order.go` 的 `GetOrderLogs`（`:1504`）：顾客请求时操作人显示个人昵称；staff 请求时显示组织昵称。
- `repair_request.go:412`、`repair_service.go:690/703/727`、`technician_profile.go`：同上按受众。
- `user_staff.go:1949`、`wechat_bind.go:272`、移动端 Profile：**不改**，R3 有负例断言「顾客永远看不到组织昵称」。

### 2.5 测试（真实 PG 测试库，生产入口）

| 文件 | 覆盖 |
|---|---|
| `backend/handlers/display_name_personnel_3302_test.go` | 三视图 `display_name`、`/api/staff`、`/api/staff/members`、`/api/admin/staff/:id`（`name` 仍为个人姓名 + `display_name` 为组织昵称）、`/api/users/check`、`/api/admin/user-management/:id` 跨租户 |
| `backend/handlers/display_name_workbench_3302_test.go` | 商户订单列表/详情、订单时间线（staff）、乐器维修记录、工单记录、维修服务详情、发票、审计回填、活动日志、属性提交人、商户/网点人员名、技师名 |
| `backend/handlers/display_name_customer_3302_test.go` | 三类负例：①未设组织昵称→个人姓名（不是个人昵称）；②顾客场合→个人昵称（即使该商户设了组织昵称），覆盖 `/orders/:id/logs`、`/user/appeals`、`/user/repair-services/:id`；③多租户隔离（A 的昵称不出现在 B 的视图） |
| `backend/services/collection_reminder_3302_test.go` | 催缴通知正文/附件 `customer_name` 为组织昵称，未设则个人姓名 |
| `frontend-pc/tests/personnelDisplayName-3302.test.mjs` | `node --test`：人员列表列 render 取 `display_name`，缺失回退 `name`（源码接线 + 取值行为；static，见 D7） |

夹具复用既有 `testfixtures.SetupTestDB(t)` 与 `personnel_2065_test.go` 的 `setupPersonnel2065`；组织昵称行用 `tenant_user_profiles` 直接 seed（S1 表），断言 HTTP JSON 字段值。

### 2.6 证据 runner `scripts/verify-3302.sh`

- `source scripts/verify-lib.sh` + `source scripts/go-test-guard.sh`；每模式首行 `verify_lib_provenance 3302`，末段 `verify_lib_finish 3302 --dir docs/evidence/3302`。
- 模式 `r1|r2|r3|r4`：`r1`–`r3` 经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host --` 跑 `cd backend && go test ./handlers -run '<sel>' -count=1 -v`（`collection_reminder` 行加 `./services -run ...`）；`gtg_verify_log` 判「用例真的跑了」（零匹配/全 skip 即红）。
- 环境：`TUNELOOP_TEST_DB=tuneloop_test_3302`、`POSTGRES_*` 默认 127.0.0.1:15433、`unset TUNELOOP_TEST_ALLOW_SKIP`（缺库必须红）、`PATH` 补 `/usr/local/go/bin` 与 Node 22。
- `r4` 静态：文档锚点计数 + 全仓 `git grep -c` 自写拼接残留 + helper 委托点 + PC 接线 `node --test`。
- **对账两遍**：`verify_lib_finish` 校验整张合同，首遍兄弟产物未齐时先红；四模式各跑两遍后四条产物均 `RESULT: PASS`（同 #3265/#3297 口径）。

### 2.7 文档

- `docs/spec/api/api.md`：新增「#3302 展示名字段注册表」节 —— 列 `METHOD /api/path` + 字段 + 受众 + 来源（组织昵称→个人姓名 / 个人昵称→个人姓名）；并声明 `name`（个人姓名、可写）与 `display_name`（只读展示名）的区别。
- `docs/spec/ui/ui.md`：人员管理三视图/成员列表/工单/订单/日志/通知各视图标注「已按解析器（#3299+#3302）」，并写明编辑页「姓名」=个人姓名、「组织昵称」=本商户（S3）两字段互不影响。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 人员管理/订单/维修各响应只列字段名，未声明姓名来源；无「展示名 vs 个人姓名」区分 | 新增「#3302 展示名字段注册表」：端点/字段/受众/来源；声明 `display_name` 只读、`name` 为个人姓名（可写） | 字段语义发生变化（列表展示名不再等于 `users.name`），不写文档会让前端继续把 `display_name` 当可写字段 |
| `docs/spec/ui/ui.md` | 人员管理三视图（`:2820` 区间）、订单/工单/日志视图未标注姓名口径 | 各视图标注「已按解析器」；编辑页姓名/组织昵称两字段说明 | UI 需覆盖用户可见行为变化，否则「姓名列显示谁的名字」没有权威口径 |

> 与核心文档**无冲突**：不新增页面/路由，不改字段集合（仅新增只读 `display_name`），不改 `users` 表。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 人员管理三视图 + 员工列表 + 成员列表 + namespace 跨租户：staff 受众显示组织昵称，未设则个人姓名；成员详情 `name` 仍为个人姓名（防写污染） | `backend/handlers/personnel.go`、`backend/handlers/user_staff.go`、`backend/handlers/staff_members.go`、`backend/handlers/user_management.go` | `bash scripts/verify-3302.sh r1` | 修后干净树 + 真实 PG 测试库；fixture 同时含「有组织昵称」「无组织昵称」两类员工 | backend（Go test，真实 PG） | `R1_PERSONNEL_MERCHANT_ORG_NAME=1`、`R1_PERSONNEL_SITE_ORG_NAME=1`、`R1_PERSONNEL_SYSTEM_ORG_NAME=1`、`R1_PERSONNEL_FALLBACK_PERSONAL_NAME=1`、`R1_STAFF_LIST_ORG_NAME=1`、`R1_STAFF_DETAIL_NAME_IS_PERSONAL=1`、`R1_STAFF_DETAIL_DISPLAY_NAME_IS_ORG=1`、`R1_MEMBERS_LIST_ORG_NAME=1`、`R1_NAMESPACE_TARGET_TENANT_ORG_NAME=1`、`R1_NAMESPACE_OTHER_TENANT_ISOLATED=1`、`R1_CASES_PASSED=4` | `docs/evidence/3302/R1-staff-personnel.txt` |
| R2 订单/工单/维修/日志/通知/导出：staff 受众统一显示组织昵称；活动日志不再是 UUID | `backend/handlers/order.go`、`backend/handlers/repair_service.go`、`backend/handlers/api.go`、`backend/handlers/repair.go`、`backend/handlers/repair_request.go`、`backend/handlers/merchant_invoice.go`、`backend/handlers/audit_log.go`、`backend/handlers/activity_log.go`、`backend/handlers/property.go`、`backend/handlers/technician_profile.go`、`backend/handlers/merchant.go`、`backend/handlers/site.go`、`backend/services/collection_reminder_scheduler.go` | `bash scripts/verify-3302.sh r2` | 修后干净树 + 真实 PG 测试库；fixture 订单/工单/发票/审计/活动/通知各一条 | backend（Go test，真实 PG） | `R2_ORDER_LIST_CUSTOMER_ORG=1`、`R2_ORDER_LOG_OPERATOR_ORG=1`、`R2_REPAIR_WORKER_ORG=1`、`R2_REPAIR_SERVICE_TECH_ORG=1`、`R2_INVOICE_CUSTOMER_ORG=1`、`R2_AUDIT_ACTOR_ORG=1`、`R2_ACTIVITY_OPERATOR_NAME=1`、`R2_NOTIFICATION_CUSTOMER_ORG=1`、`R2_PROPERTY_SUBMITTER_ORG=1`、`R2_MERCHANT_ADMIN_ORG=1`、`R2_CASES_PASSED=5` | `docs/evidence/3302/R2-staff-workbench.txt` |
| R3 受众负例：未设组织昵称→个人姓名（非个人昵称）；顾客场合→个人昵称（即使有组织昵称）；多租户不串号 | `backend/handlers/display_name.go`、`backend/handlers/order.go`、`backend/handlers/appeal.go`、`backend/handlers/repair_service.go`、`backend/handlers/repair_request.go`、`backend/handlers/technician_profile.go` | `bash scripts/verify-3302.sh r3` | 修后干净树 +真实 PG 测试库；三组负例 fixture | backend（Go test，真实 PG） | `R3_NO_ORG_NICKNAME_IS_PERSONAL_NAME=1`、`R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME=1`、`R3_CUSTOMER_ORDER_LOG_IS_PERSONAL_NICKNAME=1`、`R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME=1`、`R3_CUSTOMER_APPEAL_IS_PERSONAL_NICKNAME=1`、`R3_CUSTOMER_REPAIR_TECH_IS_PERSONAL_NICKNAME=1`、`R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B=1`、`R3_CASES_PASSED=3` | `docs/evidence/3302/R3-audience-negative.txt` |
| R4 文档口径 + 前端列接线 + 无自写拼接残留（静态） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/tests/personnelDisplayName-3302.test.mjs` | `bash scripts/verify-3302.sh r4` | 修后干净树（静态锚点 + `node --test`） | 文档 + PC（static，见 D7） | `R4_API_DISPLAY_SECTION=1`、`R4_UI_DISPLAY_ANNOTATION=1`、`R4_PC_COLUMN_WIRING=1`、`R4_SELF_CONCAT_REMAINING=0`、`R4_HELPERS_DELEGATE=2`、`R4_RESOLVER_CALLSITES_AT_LEAST_15=1`、`R4_CASES_PASSED=1` | `docs/evidence/3302/R4-docs-static.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setupPersonnel2065` 世界 + `tenant_user_profiles` 两行：员工 E1(tenant A) 组织昵称 `组织甲`、员工 E2 无组织昵称；另一租户 B 的员工 E3 组织昵称 `组织乙`；`users.nickname` 全部设为 `个人昵称X` 以区分回退 | `GET /api/admin/personnel`（三 business_role）、`GET /api/staff`、`GET /api/staff/members`、`GET /api/admin/staff/:id`、`GET /api/admin/user-management/:id` | `docs/evidence/3302/R1-staff-personnel.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 同一世界 + 订单/工单/维修服务/发票/审计/活动/属性/通知各一条 seed，均指向带组织昵称的员工或顾客 | `GET /api/merchant/orders`、`GET /api/orders/:id/logs`（staff 上下文）、`GET /api/instruments/:id/activity-log`、`GET /api/admin/audit-logs`、维修/工单/发票 handler 直调（`testutil.TestActor` 注入 merchant_admin） | `docs/evidence/3302/R2-staff-workbench.txt` |
| R3 | 同 R1/R2 世界 + 顾客上下文（`role=USER`、tenant/org 为空） | `GET /api/orders/:id/logs`、`GET /api/user/appeals`、`GET /api/user/repair-services/:id`（顾客）；staff 同端点对照 | `docs/evidence/3302/R3-audience-negative.txt` |
| R4 | 仓库内两份 Markdown 真身 + `StaffManagement.jsx` + 全仓 `backend` 源码 | `bash scripts/verify-3302.sh r4`（grep 锚点 + `node --test`，无 DB） | `docs/evidence/3302/R4-docs-static.txt` |

### Assertions

- headers：四条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- title/section order：R4 断言 api.md 存在「#3302 展示名字段注册表」且位于人员管理章之前；ui.md 三视图段落均含 `#3302` 标注（锚点计数，不比对全文）。
- row count：R1 恰 4 个顶层用例 `--- PASS`；R2 恰 5 个；R3 恰 3 个；R4 `node --test` 恰 1 个 `pass`（`gtg_verify_log` 计数，零匹配/全 skip 即 FAIL）。
- ID set：R1 `{R1_PERSONNEL_MERCHANT_ORG_NAME, R1_PERSONNEL_SITE_ORG_NAME, R1_PERSONNEL_SYSTEM_ORG_NAME, R1_PERSONNEL_FALLBACK_PERSONAL_NAME, R1_STAFF_LIST_ORG_NAME, R1_STAFF_DETAIL_NAME_IS_PERSONAL, R1_STAFF_DETAIL_DISPLAY_NAME_IS_ORG, R1_MEMBERS_LIST_ORG_NAME, R1_NAMESPACE_TARGET_TENANT_ORG_NAME, R1_NAMESPACE_OTHER_TENANT_ISOLATED, R1_CASES_PASSED}`；R2 `{R2_ORDER_LIST_CUSTOMER_ORG, R2_ORDER_LOG_OPERATOR_ORG, R2_REPAIR_WORKER_ORG, R2_REPAIR_SERVICE_TECH_ORG, R2_INVOICE_CUSTOMER_ORG, R2_AUDIT_ACTOR_ORG, R2_ACTIVITY_OPERATOR_NAME, R2_NOTIFICATION_CUSTOMER_ORG, R2_PROPERTY_SUBMITTER_ORG, R2_MERCHANT_ADMIN_ORG, R2_CASES_PASSED}`；R3 `{R3_NO_ORG_NICKNAME_IS_PERSONAL_NAME, R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME, R3_CUSTOMER_ORDER_LOG_IS_PERSONAL_NICKNAME, R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME, R3_CUSTOMER_APPEAL_IS_PERSONAL_NICKNAME, R3_CUSTOMER_REPAIR_TECH_IS_PERSONAL_NICKNAME, R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B, R3_CASES_PASSED}`；R4 `{R4_API_DISPLAY_SECTION, R4_UI_DISPLAY_ANNOTATION, R4_PC_COLUMN_WIRING, R4_SELF_CONCAT_REMAINING, R4_HELPERS_DELEGATE, R4_RESOLVER_CALLSITES_AT_LEAST_15, R4_CASES_PASSED}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R2_CASES_PASSED` = `--- PASS` 顶层用例数（5）；`R1_CASES_PASSED` = 4；`R3_CASES_PASSED` = 3；`R4_SELF_CONCAT_REMAINING` = `git grep -c 'n := u.Name'`（0）；`R4_HELPERS_DELEGATE` = 两个 helper 均含 `loadDisplayNamesByIDs` 的次数（2）。
- provenance：四条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R3 三条负例任一失效 → 对 token 变 0（未设昵称若回退个人昵称 → `R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME` 变 0；顾客若读到组织昵称 → `R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME` 变 0；跨租户串号 → `R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B` 变 0）；R1 若把详情 `name` 改成组织昵称 → `R1_STAFF_DETAIL_NAME_IS_PERSONAL` 变 0；R4 若残留自写链 → `R4_SELF_CONCAT_REMAINING` 变非 0。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3302.sh r1 > docs/evidence/3302/R1-staff-personnel.txt 2>&1` | `docs/evidence/3302/R1-staff-personnel.txt` | `R1_PERSONNEL_MERCHANT_ORG_NAME=1`、`R1_PERSONNEL_SITE_ORG_NAME=1`、`R1_PERSONNEL_SYSTEM_ORG_NAME=1`、`R1_PERSONNEL_FALLBACK_PERSONAL_NAME=1`、`R1_STAFF_LIST_ORG_NAME=1`、`R1_STAFF_DETAIL_NAME_IS_PERSONAL=1`、`R1_STAFF_DETAIL_DISPLAY_NAME_IS_ORG=1`、`R1_MEMBERS_LIST_ORG_NAME=1`、`R1_NAMESPACE_TARGET_TENANT_ORG_NAME=1`、`R1_NAMESPACE_OTHER_TENANT_ISOLATED=1`、`R1_CASES_PASSED=4` | 全 `1`，`R1_CASES_PASSED=4` | 未设组织昵称未回退个人姓名 → `R1_PERSONNEL_FALLBACK_PERSONAL_NAME` 变 0；详情 `name` 被改成组织昵称 → `R1_STAFF_DETAIL_NAME_IS_PERSONAL` 变 0；跨租户用 JWT 租户解析 → `R1_NAMESPACE_OTHER_TENANT_ISOLATED` 变 0 | dev |
| R2 | `bash scripts/verify-3302.sh r2 > docs/evidence/3302/R2-staff-workbench.txt 2>&1` | `docs/evidence/3302/R2-staff-workbench.txt` | `R2_ORDER_LIST_CUSTOMER_ORG=1`、`R2_ORDER_LOG_OPERATOR_ORG=1`、`R2_REPAIR_WORKER_ORG=1`、`R2_REPAIR_SERVICE_TECH_ORG=1`、`R2_INVOICE_CUSTOMER_ORG=1`、`R2_AUDIT_ACTOR_ORG=1`、`R2_ACTIVITY_OPERATOR_NAME=1`、`R2_NOTIFICATION_CUSTOMER_ORG=1`、`R2_PROPERTY_SUBMITTER_ORG=1`、`R2_MERCHANT_ADMIN_ORG=1`、`R2_CASES_PASSED=5` | 全 `1`，`R2_CASES_PASSED=5` | 任一改点仍读 `users.name` → 对应 token 变 0；活动日志仍返回 UUID → `R2_ACTIVITY_OPERATOR_NAME` 变 0 | dev |
| R3 | `bash scripts/verify-3302.sh r3 > docs/evidence/3302/R3-audience-negative.txt 2>&1` | `docs/evidence/3302/R3-audience-negative.txt` | `R3_NO_ORG_NICKNAME_IS_PERSONAL_NAME=1`、`R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME=1`、`R3_CUSTOMER_ORDER_LOG_IS_PERSONAL_NICKNAME=1`、`R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME=1`、`R3_CUSTOMER_APPEAL_IS_PERSONAL_NICKNAME=1`、`R3_CUSTOMER_REPAIR_TECH_IS_PERSONAL_NICKNAME=1`、`R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B=1`、`R3_CASES_PASSED=3` | 全 `1`，`R3_CASES_PASSED=3` | 顾客读到组织昵称 → `R3_CUSTOMER_NEVER_SEES_ORG_NICKNAME` 变 0；未设昵称回退个人昵称 → `R3_NO_ORG_NICKNAME_NOT_PERSONAL_NICKNAME` 变 0；跨租户串号 → `R3_TENANT_A_NICKNAME_NOT_IN_TENANT_B` 变 0 | dev |
| R4 | `bash scripts/verify-3302.sh r4 > docs/evidence/3302/R4-docs-static.txt 2>&1` | `docs/evidence/3302/R4-docs-static.txt` | `R4_API_DISPLAY_SECTION=1`、`R4_UI_DISPLAY_ANNOTATION=1`、`R4_PC_COLUMN_WIRING=1`、`R4_SELF_CONCAT_REMAINING=0`、`R4_HELPERS_DELEGATE=2`、`R4_RESOLVER_CALLSITES_AT_LEAST_15=1`、`R4_CASES_PASSED=1` | 全 `1`，`R4_SELF_CONCAT_REMAINING=0`、`R4_HELPERS_DELEGATE=2` | 删任一文档锚点 → 对应 token 变 0；残留 `n := u.Name` 自写链 → `R4_SELF_CONCAT_REMAINING` 变非 0；列表列未接 `display_name` → `R4_PC_COLUMN_WIRING` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3302/R1-staff-personnel.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3302/R2-staff-workbench.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3302/R3-audience-negative.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3302/R4-docs-static.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：① 展示口径以 #3297 comment #3/#4（Owner 表）与 `#3299` 的解析契约唯一；② 代码现状以 `origin/develop` 真身 + 本计划 §1 行号为准；③ `tenant_user_profiles` 是组织昵称唯一存储（`#3299`），不得从 `users` 推导。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n 'ResolveDisplayName\|LoadTenantNicknames\|tenant_user_profiles' origin/develop -- backend` 确认 S1 已落地；若 `#3299`/`#3300` 未 `status:done` → `/work` HOLD（`scripts/work_deps.sh`），不得先做局部补丁。
- **签名适配**：本计划假设 `ResolveDisplayName(user models.User, orgNickname string, audience Audience) string`、`LoadTenantNicknames(db *gorm.DB, tenantID string, userIDs []string) (map[string]string, error)`。若 #3299 实际签名不同，仅在 `backend/handlers/display_name.go` 调用点机械适配；语义（优先级/回退）不一致 → `plan_gap` 回 Architect。
- **损坏输入拒绝**：R1–R3 用例若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判定 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3302/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认非空（R1 期望 4 个顶层用例、R2 5 个、R3 3 个）。
- **端点口径**：本单不改路由、不改请求结构；只新增只读字段 `display_name` 与内部调用。计划引用的端点已用 `bash scripts/api-endpoint-check.sh --check docs/evidence/3302/plan.md` 核对（`OK` 且 `UNKNOWN=0`）。
- **核心文档一致性**：命中 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` → 已在 `## Core Update` 登记。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**（Owner 口径表：staff=组织昵称→个人姓名；customer=个人昵称→个人姓名） | Architect（本单） | #3297 comment #3/#4 + #3299 契约；不得出现任何 handler 自写优先级 | 若发现某入口无法判定受众 → 记 RISK 并回 Architect，不得默认 staff |
| D2 `name` 语义不变（个人姓名、可写）；展示名一律经解析器写入**只读**字段或纯展示字段 | Architect（本单） | 编辑页 `StaffEdit.jsx:73` 用 `name` 回填并 `PUT /api/users/:id` 写回；列表首屏也用同一 `record.name` 回填 | 若实现把 `name` 改成组织昵称 → 保存会污染 `users.name`（违反 #3300），属 REJECT 级缺陷 |
| D3 人员管理列表新增 `display_name`，PC 列渲染 `display_name or name` | Architect（本单） | 列表与编辑回填共用记录（D2）；直接改 `name` 不可接受 | 若 Owner 要求「列表只保留一个 name 字段」→ 需与 #3301 一起改编辑页回填源，回 Architect 改合同 |
| D4 组织昵称按**被展示人所在租户**解析；仅行租户缺失时回退请求租户 | Architect（本单） | namespace_admin 跨租户场景（`user_management`）必须用目标租户；同一用户多租户并发不得串号 | 若某查询行不带租户（如平台员工）→ 用请求租户；无请求租户则跳过组织昵称（回退个人姓名），不得猜 |
| D5 展示名装载失败 = 显式 WARN + 回退个人姓名（不 500、不空串、不静默） | Architect（本单） | 与既有 #1873/#2120 展示 helper 口径一致；展示失败不得阻断业务请求 | 若审计要求 500 → 需另立 Issue 统一展示失败语义，本单不改 |
| D6 审计日志：已落库 `actor_name` 快照与导出列不可变；仅空值回填按解析器解析 | Architect（本单） | 审计完整性与 `services.ExportAuditLogs` 现状 | 若要求改写历史快照 → 另立合规 Issue |
| D7 PC 接线证据形态 = `evidence_type: static`（`frontend-pc` 无 vitest/jsdom/@testing-library；运行时展示值由 R1 的后端生产入口断言证明）—— **Architect 豁免**（同 #3266 D7） | Architect（豁免） | `frontend-pc/package.json:6-12` 无测试运行时；新增依赖超出本子任务 | static 断言不得替代 R1 的行为证据；若审计要求 render，需另立前端测试基建 Issue |
| D8 不新增第二份展示实现：`resolveUserNamesByAnyID` / `resolveUserNamesByIAMSub` 保留函数名但内部委托 `loadDisplayNamesByIDs` | Architect（本单） | 调用点 8 处，逐个改签名成本高；函数名是既有测试锚点 | 若实现复制优先级逻辑 → REJECT（#3299 单一 owner 被破坏） |
| D9 本单只做“展示”，不做组织昵称写入/管理入口/合并链路/搜索扩展 | Architect（本单） | S2/S3 已各自拥有写入口；`keyword` 仍按个人姓名/手机/邮箱（身份检索语义） | 若需要按组织昵称搜索 → 另立 Issue（跨表 join + 多租户索引设计） |

## Dependencies

- #3299
- #3300

## Out of Scope

- **实名认证审核页**（`backend/handlers/face_review.go`）→ 已另立 #3298。
- **绑定合并确认页** `describeMergeTarget`（`backend/handlers/wechat_bind.go:272-279`）：顾客场合提示，`#3300` 明确保留现状。
- **顾客自身「我的」页**：`GET/PUT /api/users/me`、`frontend-mobile/src/pages/Profile.jsx:240`、`pages-weapp/Profile.jsx:214`（`nickname or name`）— 属既有正确行为，只做回归断言。
- **IAM 账户名视图**：`iam_proxy.go` / `iam_orphan.go`（平台 IAM 账户同步/孤儿面板）展示 IAM 账户名，非租户展示名。
- **审计快照与导出列**：`order_logs.operator_name`、`warehouse` 写入快照、`services.ExportAuditLogs` 的 `actor_name` 列（`user_management` 导出的 `nickname` 列）。
- **所有权凭证 PDF** `ownership.go:73`（法定文书用个人姓名）。
- **组织昵称写入与管理入口**：`POST /api/users` 初值写入、合并链路转移（#3300）、`PUT /api/users/:id` 的 `org_nickname`（#3301）。
- **按组织昵称搜索/导出**：`keyword` 语义保持个人姓名/手机/邮箱（D9）。
- **新的 UI 页面/组件**：仅改人员管理列表列取值来源，不改布局。
- **新增前端测试基建**（vitest/jsdom/@testing-library）：见 D7。

## Files（变更文件清单）

- `backend/handlers/display_name.go`（新增：受众/租户映射 + 批量装载适配，零优先级拼接）
- `backend/handlers/personnel.go`（三视图 `display_name` + 批量解析）
- `backend/handlers/user_staff.go`（ListStaff / CreateUser / CheckUserExists 解析；GetStaffUser 新增只读 `display_name`，`name` 不变）
- `backend/handlers/staff_members.go`
- `backend/handlers/platform_staff.go`
- `backend/handlers/merchant.go`
- `backend/handlers/site.go`
- `backend/handlers/user_management.go`（跨租户按目标租户解析）
- `backend/handlers/technician_profile.go`
- `backend/handlers/property.go`
- `backend/handlers/audit_log.go`
- `backend/handlers/activity_log.go`
- `backend/handlers/repair_service.go`（删除 `name→nickname→username`，helper 委托）
- `backend/handlers/repair_service_admin_2129.go`
- `backend/handlers/api.go`（helper 委托 + booker/worker 字段）
- `backend/handlers/repair.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/order.go`
- `backend/handlers/merchant_invoice.go`
- `backend/handlers/report.go`
- `backend/handlers/appeal.go`（双路由受众切分）
- `backend/services/collection_reminder_scheduler.go`（通知正文/附件，staff 受众）
- `frontend-pc/src/pages/StaffManagement.jsx`（姓名列 render `display_name or name`）
- `frontend-pc/tests/personnelDisplayName-3302.test.mjs`（新增：`node --test` 接线 + 取值）
- `backend/handlers/display_name_personnel_3302_test.go`（新增）
- `backend/handlers/display_name_workbench_3302_test.go`（新增）
- `backend/handlers/display_name_customer_3302_test.go`（新增）
- `backend/services/collection_reminder_3302_test.go`（新增）
- `scripts/verify-3302.sh`（新增证据 runner：r1/r2/r3/r4）
- `docs/spec/api/api.md`（#3302 展示名字段注册表）
- `docs/spec/ui/ui.md`（各视图「已按解析器」标注）
- `docs/evidence/3302/plan.md`（本计划）
- `docs/evidence/3302/R1-staff-personnel.txt`
- `docs/evidence/3302/R2-staff-workbench.txt`
- `docs/evidence/3302/R3-audience-negative.txt`
- `docs/evidence/3302/R4-docs-static.txt`
- `docs/evidence/3302/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3302/pre-ready-3302.json`（持久 gate 报告）

### Workload

- Size: L
- Basis: 21 个后端实现文件（其中 2 个 helper 收敛覆盖 8 处调用点）+ 1 个 PC 页面 + 4 个新增测试文件 + 1 个证据 runner + 2 份文档 + 4 条证据行；**无迁移**（`tenant_user_profiles` 由 #3299 提供）、无新端点、无请求结构变更；L 由文件数（>5）与跨 20+ 展示点的一致性要求决定，单点改动本身是机械替换
- Confidence: medium（依赖 #3299 的最终函数签名；签名差异只做调用点机械适配，语义差异走 plan_gap）

## 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3302 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`、`#3299`/`#3300` 均 `status:done`（否则 `work_deps.sh` HOLD）。
1. 新增 `backend/handlers/display_name.go`（§2.1），先跑 `cd backend && go build ./...`。
2. 按 §2.2 → §2.3 → §2.4 顺序改调用点（先 helper 收敛，再逐展示点替换），每完成一组跑对应新增测试选择器。
3. 新增四个测试文件（§2.5）；先 `go test -list` 确认选择器非空。
4. 改 PC 列 + 新增 `frontend-pc/tests/personnelDisplayName-3302.test.mjs`。
5. 改两份文档（§2.7）；写 `scripts/verify-3302.sh`；token 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3302/plan.md --checklist` 抄写，禁止手打。
6. 生成证据：`for r in r1 r2 r3 r4; do bash scripts/verify-3302.sh $r > docs/evidence/3302/<artifact> 2>&1; done`（首遍允许 FAIL）→ 整体再跑一遍，四条产物均 `RESULT: PASS`。
7. 写 `docs/evidence/3302/evidence.json`（4 行 `pass=true`、`dirty=false`、`commit`=本轮 fix commit）。
8. 提交 fix commit 后**重跑第 6 步**（证据必须 post-fix，产物首行 `# commit=<fix>`）。
9. `~/.config/opencode/scripts/pre-ready-check.sh 3302`（子任务：P5 由父/批次 gate 承担）→ `exit 0` 后 `status:ready`。

*Model: deepseek/deepseek-flash*

