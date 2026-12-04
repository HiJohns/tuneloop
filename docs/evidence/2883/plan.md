## Accepted Plan — #2883 Rev 2 bindmsg 称呼缺口收口：28 行称呼表（23 全局 + 5 作用域）+ 8 个调用方改用 `MessageScoped` + 2 处下游期望翻转

Tags: code:go, code:test

> **Rev 2 摘要（回应 `## Escalation Packet — #2883`，root_cause: fixture_mismatch）**
>
> 1. **R2 计数口径锁定为「代码站点数 = 8」**（不再是「5 个调用方 / 6」）：上一版 B3 把 `BatchUpdateInstrumentStatus` 列入作用域调用方并不成立（其请求只有 `ids` / `status`，乐器语境下全局「乐器列表 / 库存状态」本就正确，加了作用域也不会命中任何覆盖键）；同时漏掉了 `staff_invite.go` `SendStaffInvite`（邀请族 `identifier` 必须走作用域）。路由清单补全为 8 条，含上一版缺的 `PUT /api/instruments/:id` 与 `POST /api/sites/:id/invites/send`。
> 2. **R3 翻转集合收敛为 2 行（F1 `code` / F2 `ids`）**：F3 `identifier`、F4 `level_id` 在 #2878 / #2879 的下游套件里**不存在**可翻转的绑定失败用例（`identifier` 三处请求结构体无 `binding:"required"`；`level_id` 在 #2878 的既有用例是被计划锁定「不翻转」的业务支 40001）。改为在**新增文件** `backend/handlers/bind_scoped_2883_test.go` 里补两条**类型错误**用例（请求体 `level_id` / `identifier` 传数字 → `*json.UnmarshalTypeError`）覆盖作用域文案，因此下游文件只改期望构造、不改用例结构。
> 3. **Issue 正文「追加范围」并入 R1 固定表**：S4 rev2 的 9 个字段计入 R1（S2/S5 追加表 9 行已全部落在 §0 行内），R1 固定为 **28 行**（23 全局 + 5 作用域），`LABELS_CHECKED=28`；机器盘点 `label-audit.txt` 仍须覆盖全族，新增字段只受 `AUDIT_ROWS>=28` + `AUDIT_COVERS_R1=28` 约束，不再改变 R1 计数。
> 4. 依赖已满足：#2878、#2879 均 `CLOSED` + `status:done`；`work_deps.sh 2883` 返回 `PROCEED`；`plan-source.sh --issue 2883 --fresh` 在本 Rev 2 发布后须重新 `REFRESH:`（属本地状态，不转 analysis）。
> 5. 本单**不改任何** `code` / HTTP 状态，**不改** `bindmsg` 文案模板，**不改**前端码表。

### 0. 现状核对（`develop` @ `9ee342495`，`grep` 实测）

**全局表 `bindFieldLabels` 待补 23 条**（排序与调用无关）：

| JSON 字段 | 现状 | 期望称呼 | 说明 |
|---|---|---|---|
| `sub` | 未登记 | 用户主体标识 | `user.go` `SyncUser` |
| `tenant_id` | 未登记 | 租户 | `SyncUser` / `invoice.go` |
| `org_id` | 未登记 | 组织 | `SyncUser` / `user_staff.go` |
| `new_password` | 未登记 | 新密码 | `user_change_password.go` `ChangePasswordSelf` |
| `to` | 未登记 | 收件邮箱 | `smtp_config.go` `TestSMTPConfig` |
| `experience` | 未登记 | 工作经历 | `technician_profile.go`（`bio` 已登记，不改） |
| `direction` | 未登记 | 方向 | `instrument.go` `SortInstrument`、`repair_request.go`（in/out）→ 中性可共用 |
| `worker_id` | 未登记 | 维修师傅 | `repair.go` `AssignWorker` |
| `video_url` | 未登记 | 视频地址 | `repair_request.go` |
| `desensitized_description` | 未登记 | 脱敏描述 | `repair_admin.go` |
| `forwarded_to` | 未登记 | 转发对象 | `repair_admin.go` |
| `key` | 未登记 | 键名 | `repair_config.go`（配置键）与 `media_oss_backfill.go`（对象键）→ 中性可共用 |
| `property_resolutions` | 未登记 | 属性处理项 | `instrument_batch_import.go` `ExecuteBatchImport` |
| `sn` | 未登记 | 乐器序列号 | 全部出现点均在乐器域（`instrument.go`、`instrument_batch_import.go`）→ 可全局，不弯作用域 |
| `responsible_party` | 未登记 | 责任方 | `instrument_loss.go` `Register`（S4 rev2） |
| `controlled_site_id` | 未登记 | 受控网点 | `transit_route.go`（S4 rev2） |
| `tracking_company` | 未登记 | 物流公司 | `forwarding_session.go` / `repair_request.go`（S4 rev2） |
| `order_ids` | 未登记 | 订单列表 | `invoice.go` `Submit`（S4 rev2） |
| `groups` | 未登记 | 分组 | `invoice.go` `Submit`（S4 rev2） |
| `source_label_ids` | 未登记 | 来源标签 | `label.go` `MergeLabels`（S4 rev2） |
| `target_label_id` | 未登记 | 目标标签 | `label.go` `MergeLabels`（S4 rev2） |
| `token` | 未登记 | 令牌 | `confirmation_session.go` 与 `wechat_bind.go` 语义不同 → 取中性全局，不弯作用域 |
| `action` | 未登记 | 操作 | `face_review.go` / `instrument_batch_import.go` / `audit_log.go` 语义不同 → 取中性全局 |

**作用域表 `bindFieldLabelsScoped` 待补 5 条**（同名字段不同语义 → 必须作用域，禁止弯全局表，#2608 D6）：

| 作用域 | JSON 字段 | 全局现状 | 作用域称呼 | 依据 |
|---|---|---|---|---|
| `instrument` | `level_id` | 已登记为「会员等级」 | 乐器级别 | `instrument.go` `CreateInstrument` / `UpdateInstrument`（`gift_policies.go` 的 `level_id` 仍需「会员等级」） |
| `user_batch` | `ids` | 已登记为「乐器列表」 | 用户列表 | `user_staff.go` `BatchDeleteUsers`（`instrument.go` 两处 `ids` 仍需「乐器列表」） |
| `staff_invite` | `code` | 已登记为「优惠码」 | 邀请码 | `staff_invite.go` `AcceptInvite` |
| `staff_invite` | `identifier` | 已登记为「登录账号」 | 手机号或邮箱 | `staff_invite.go` `SendStaffInvite`（`auth.go` 登录仍需「登录账号」） |
| `member_invite` | `identifier` | 已登记为「登录账号」 | 手机号或邮箱 | `member_invite_2114.go` 三处邀请入口 |

`bio`（个人简介）、`user_ids`（用户列表）、`config`（配置项）已登记，不改。合计 **28 行 = 23 全局 + 5 作用域**。

### 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/bindmsg/bindmsg.go` 的 `bindFieldLabels` / `bindFieldLabelsScoped` 是称呼的**唯一 owner**；本单是唯一允许改它的 Issue（#2863 族其余单 Out of Scope）。
- **字段盘点（开工第一步，机器化）**：`grep -rn "ShouldBind" backend/handlers` 取全部绑定站点 + 结构体 JSON tag，逐字段跑 `bindmsg.FieldLabel` / `FieldLabelScoped`；产物 `docs/evidence/2883/label-audit.txt`（字段 → 现状 → 处置 → 依据）必须覆盖 §0 的 28 行（`AUDIT_COVERS_R1=28`），并列出其它命中字段及其处置。
- **损坏输入拒绝**：盘点无法解析的结构体 / 同名字段语义冲突但无作用域归属 / 盘点行无「处置」→ 记 `UNRESOLVED` 并 FAIL（`AUDIT_UNRESOLVED>0`），不得静默跳过。
- **工具盲区**：`FieldLabel` 对未登记字段兜底 JSON 名是**设计行为**（`bindmsg.go` 文档），因此「没报错」不等于覆盖完整，必须逐字段断言；作用域只在**调用方显式传入**时生效，所以 B3–B6 与 B1 缺一不可。
- **改动边界（预检）**：`grep -c "MessageScoped" backend/handlers` 修前为 2（`instrument_batch_import.go`、`membership_benefits.go`），修后本单新增 8 处；`grep -n "40002" backend/handlers/{instrument,user_staff,staff_invite,member_invite_2114}.go` 的码值修前修后逐行一致。
- **禁止**：把作用域覆盖写进全局表；在 handler 内复制称呼表；改动任何 `code` / HTTP 状态；跑全量 `go test ./...`。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 既有断言（文件:行） | 旧期望 | 新期望 | 依据 |
|---|---|---|---|---|
| F1 | `backend/handlers/bind_migration_2879_test.go:190` `ACCEPT_INVITE`（期望由 `want()` 于 `:167` 派生） | `bindmsg.FieldLabel("Code")` → 优惠码 | `bindmsg.FieldLabelScoped("staff_invite", "Code")` → 邀请码 | B5 改 `MessageScoped("staff_invite", …)` |
| F2 | `backend/handlers/bind_migration_2879_test.go:208` `BATCH_DELETE` | `bindmsg.FieldLabel("IDs")` → 乐器列表 | `bindmsg.FieldLabelScoped("user_batch", "IDs")` → 用户列表 | B4 改 `MessageScoped("user_batch", …)` |
| F3 | `backend/handlers/bind_migration_2879_test.go` 无 `identifier` 绑定失败用例（三处结构体无 `binding:"required"`） | —（不存在，不翻转） | 新增类型错误用例：`{"identifier":123}` → 手机号或邮箱类型不正确 | 新增 `bind_scoped_2883_test.go`，B8 |
| F4 | `backend/handlers/bind_migration_2878_test.go` `F1_LEVEL_ID`（业务支，锁定「不翻转」） | 40001 + `level_id is required` | **保持不变**（不翻转） | 新增类型错误用例：`{"level_id":123}` → 乐器级别类型不正确，B8 |
| F5 | `bind_migration_2879_test.go` / `bind_migration_2878_test.go` 中 `NewPassword` / `To` / `SessionID` 等派生期望 | 由 `FieldLabel` 派生 | 代码不改，复跑仍绿 | 全局补登记不改变既有派生值 |
| F6 | 上述 4 个 handler 文件内所有 `code` / HTTP 状态 | `40002` / `400` | **不变** | 本单不动码 |

**翻转执行要求**：F1/F2 只改**期望构造**（给 `bind2879BindCase` 增加 `scope` 字段并在 `want()` 中按非空分支调 `FieldLabelScoped`），不得整文件替换断言、不得改动用例结构或 `require.Len` 计数。F3/F4 的新增用例放在新文件，避免触碰 #2878/#2879 的用例集合。

### 3. 变更点（逐项，含验证方式）

**B1 `backend/bindmsg/bindmsg.go`**：`bindFieldLabels` 补 §0 的 23 个全局条目（称呼不含 `[A-Za-z]`）；`bindFieldLabelsScoped` 补 4 个作用域键（`instrument` / `user_batch` / `staff_invite` / `member_invite`，共 5 个字段覆盖），每项注明「同名字段不同语义 + 来源 Issue」。验证：R1。

**B2 `backend/bindmsg/bindmsg_2883_test.go`（新增）**：
- `TestFieldLabelCoverageForMigrationFamily`：表驱动 28 行，`FieldLabel` / `FieldLabelScoped` 结果**不含 `[A-Za-z]`** 且等于 §0 约定称呼；输出 `LABELS_CHECKED=28` / `LABELS_ASCII=0` / `UNRESOLVED=0`。
- `TestScopedOverridesWin`：5 行作用域覆盖优先于全局（`SCOPED_WINS=5`）；未传作用域时 4 个冲突字段的全局称呼不变（`GLOBAL_UNCHANGED=4`：`code`=优惠码、`ids`=乐器列表、`level_id`=会员等级、`identifier`=登录账号）。
- `TestUnknownFieldStillFallsBack`：未登记字段仍兜底 JSON 名（既有设计不得回归）。

**B3 `backend/handlers/instrument.go`**：`CreateInstrument`（`:287`）、`UpdateInstrument`（`:550`）两处 `bindmsg.Message(err)` → `bindmsg.MessageScoped("instrument", err)`。其余 4 处乐器绑定站点（`:882` `BatchUpdateInstrumentStatus`、`:962` `UpdateInstrumentStatus`、`:1180` `BatchDeleteInstruments`、`:1229` `SortInstrument`）**不改**：其字段（`ids` / `status` / `stock_status` / `direction`）在乐器语境下全局称呼即正确。

**B4 `backend/handlers/user_staff.go`**：`BatchDeleteUsers`（`:2317`）→ `MessageScoped("user_batch", err)`。

**B5 `backend/handlers/staff_invite.go`**：`AcceptInvite`（`:184`）、`SendStaffInvite`（`:463`）→ `MessageScoped("staff_invite", err)`。

**B6 `backend/handlers/member_invite_2114.go`**：`ApplySiteMembership`（`:135`）、`InviteToMerchant`（`:384`）、`InvitePlatformStaff`（`:486`）→ `MessageScoped("member_invite", err)`。`RejectInvite`（`:339`）绑定的是 `token`（全局「令牌」），不改作用域。

**B7 下游期望翻转（仅 2 行）**：`backend/handlers/bind_migration_2879_test.go` 增加 `scope string` 字段与 `want()` 分支；`ACCEPT_INVITE` 填 `scope: "staff_invite"`、`BATCH_DELETE` 填 `scope: "user_batch"`。验证：R3。

**B8 `backend/handlers/bind_scoped_2883_test.go`（新增，8 个站点级用例）**：复用同包 `bind2879Fixture` / `bind2879Call`（actor 注入 + 直接挂载 handler）。
- `CreateInstrument`（`POST /api/instruments`，body `{"level_id":123}`）→ 40002 + 乐器级别类型不正确；
- `UpdateInstrument`（`PUT /api/instruments/:id`，body `{"level_id":123}`）→ 40002 + 乐器级别类型不正确；
- `BatchDeleteUsers`（`DELETE /api/users/batch`，body `{}`）→ 40002 + 用户列表不能为空；
- `AcceptInvite`（`POST /api/user/accept-invite`，body `{}`）→ 40002 + 邀请码不能为空；
- `SendStaffInvite`（`POST /api/sites/:id/invites/send`，body `{"identifier":123}`）→ 40002 + 手机号或邮箱类型不正确；
- `ApplySiteMembership`（`POST /api/sites/:id/members/apply`，body `{"identifier":123}`）→ 40002 + 手机号或邮箱类型不正确；
- `InviteToMerchant`（`POST /api/admin/merchants/:id/invites`，body `{"identifier":123}`）→ 40002 + 手机号或邮箱类型不正确；
- `InvitePlatformStaff`（`POST /api/admin/platform-staff/invites`，body `{"identifier":123}`）→ 40002 + 手机号或邮箱类型不正确。

八例均断言 `HTTP=400`、`code=40002`（`CASE_CODE_UNCHANGED=8`），且消息包含作用域称呼（`CASE_SCOPE_WORD_OK=8`）。期望文案由 `FieldLabelScoped(<scope>, <field>)` 派生，不写死字符串（除类型错误后缀 `类型不正确` 由 `bindmsg` 模板决定）。验证：R2。

**B9 `scripts/verify-2883.sh`（新增）**：`r1`..`r5`；首行 provenance（`# build=… # commit=… # dirty=false`）、KEY=VALUE 断言、末行 `RESULT: PASS|FAIL`；重命令经 `scripts/heavy-run.sh --scope host`。验证：R1–R5。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 称呼表 28 行（23 全局 + 5 作用域）全无 ASCII、作用域优先、全局不漂移 | `backend/bindmsg/bindmsg.go`、`backend/bindmsg/bindmsg_2883_test.go` | `go test ./bindmsg -run '^TestFieldLabelCoverageForMigrationFamily$' -count=1` | 修后 HEAD | Go 单测（无 DB） | `LABELS_CHECKED=28`、`LABELS_ASCII=0`、`SCOPED_WINS=5`、`GLOBAL_UNCHANGED=4`、`UNRESOLVED=0` | `docs/evidence/2883/R1-label-table.txt` |
| R2 8 个调用方站点走 `MessageScoped`，文案为作用域称呼且码不变 | `backend/handlers/instrument.go`、`backend/handlers/user_staff.go`、`backend/handlers/staff_invite.go`、`backend/handlers/member_invite_2114.go`、`backend/handlers/bind_scoped_2883_test.go` | `go test ./handlers -run '^TestBindScoped2883Callsites$' -count=1` | 修后 HEAD + 隔离 PG | Go handler（gin） | `SCOPED_CALLSITES=8`、`CASE_SCOPE_WORD_OK=8`、`CASE_CODE_UNCHANGED=8` | `docs/evidence/2883/R2-scoped-callsites.txt` |
| R3 下游 2 处期望翻转后仍绿，且未触碰用例结构 | `backend/handlers/bind_migration_2879_test.go` | `go test ./handlers -run '^TestBindMigration2879' -count=1` | 修后 HEAD + 隔离 PG | Go test | `DOWNSTREAM_EXIT=0`、`FLIPPED_CASES=2`、`DOWNSTREAM_FAILS=0` | `docs/evidence/2883/R3-downstream.txt` |
| R4 ASCII 文案闸 + 绑定出口闸不回归 | S1 绑定出口闸与 ASCII 文案闸（既有脚本，本单不改） | `bash scripts/verify-2883.sh r4` | 修后 HEAD | 仓库脚本 | `ASCII_NEW=0`、`BIND_VIOLATION=0`、`BIND_UNRESOLVED=0` | `docs/evidence/2883/R4-gates.txt` |
| R5 编译冒烟 + 全族称呼盘点覆盖 R1 28 行 | 后端全包编译 + `docs/evidence/2883/label-audit.txt` | `go build ./...` | 修后 HEAD | Go 工具链 + 文本 | `BUILD_EXIT=0`、`AUDIT_ROWS>=28`、`AUDIT_COVERS_R1=28`、`AUDIT_UNRESOLVED=0` | `docs/evidence/2883/R5-build-audit.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 固定 28 行字段表（§0）：23 个全局（`sub`/`tenant_id`/`org_id`/`new_password`/`to`/`experience`/`direction`/`worker_id`/`video_url`/`desensitized_description`/`forwarded_to`/`key`/`property_resolutions`/`sn`/`responsible_party`/`controlled_site_id`/`tracking_company`/`order_ids`/`groups`/`source_label_ids`/`target_label_id`/`token`/`action`）+ 5 个作用域（`instrument:level_id`/`user_batch:ids`/`staff_invite:code`/`staff_invite:identifier`/`member_invite:identifier`） | `go test ./bindmsg -run '^TestFieldLabelCoverageForMigrationFamily$' -count=1 -v` | `docs/evidence/2883/R1-label-table.txt` | provenance 首行；`LABELS_CHECKED=28`、`LABELS_ASCII=0`、`SCOPED_WINS=5`、`GLOBAL_UNCHANGED=4`、`UNRESOLVED=0`、`RESULT: PASS` | 任一称呼含 `[A-Za-z]`（`LABELS_ASCII>0`）→ FAIL；作用域未覆盖全局（`SCOPED_WINS<5`）→ FAIL；全局 `code`/`ids`/`level_id`/`identifier` 被弯改（`GLOBAL_UNCHANGED<4`）→ FAIL |
| R2 | `bind2879Fixture`（tenant/org/site/user 已 seed）+ `bind2879Call` actor 注入；8 条请求：`{"level_id":123}` ×2、`{}` ×2、`{"identifier":123}` ×4 | 8 个 handler 入口：`POST /api/instruments`、`PUT /api/instruments/:id`、`DELETE /api/users/batch`、`POST /api/user/accept-invite`、`POST /api/sites/:id/invites/send`、`POST /api/sites/:id/members/apply`、`POST /api/admin/merchants/:id/invites`、`POST /api/admin/platform-staff/invites` | `docs/evidence/2883/R2-scoped-callsites.txt` | `SCOPED_CALLSITES=8`、`CASE_SCOPE_WORD_OK=8`、`CASE_CODE_UNCHANGED=8`、`RESULT: PASS` | 文案仍是旧称呼（`CASE_SCOPE_WORD_OK<8`）→ FAIL；`code`/HTTP 被改动（`CASE_CODE_UNCHANGED<8`）→ FAIL；只改表未改调用方（`SCOPED_CALLSITES<8`）→ FAIL |
| R3 | 修后 HEAD + `bind_migration_2879_test.go`（`scope` 字段 2 处赋值） | `go test ./handlers -run '^TestBindMigration2879' -count=1` | `docs/evidence/2883/R3-downstream.txt` | `DOWNSTREAM_EXIT=0`、`FLIPPED_CASES=2`、`DOWNSTREAM_FAILS=0`、`RESULT: PASS` | 下游未翻转导致红（`DOWNSTREAM_EXIT!=0`）→ FAIL；翻转行数不是 2（含整文件替换或漏翻）→ `FLIPPED_CASES!=2` FAIL |
| R4 | 修后 HEAD | `bash scripts/verify-2883.sh r4` | `docs/evidence/2883/R4-gates.txt` | `ASCII_NEW=0`、`BIND_VIOLATION=0`、`BIND_UNRESOLVED=0`、`RESULT: PASS` | ASCII 闸新增纯 ASCII 文案（`ASCII_NEW>0`）→ FAIL；绑定出口闸回归（`BIND_VIOLATION>0`）→ FAIL |
| R5 | 修后 HEAD + `label-audit.txt`（`docs/evidence/2883/label-audit.txt`） | `bash scripts/verify-2883.sh r5` | `docs/evidence/2883/R5-build-audit.txt` | `BUILD_EXIT=0`、`AUDIT_ROWS>=28`、`AUDIT_COVERS_R1=28`、`AUDIT_UNRESOLVED=0`、`RESULT: PASS` | 编译失败 → FAIL；盘点缺 §0 行或无「处置」列（`AUDIT_COVERS_R1<28` / `AUDIT_UNRESOLVED>0`）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix> # commit=<40 位 sha> # dirty=false`；`dirty=true` 判失败。
- **title/section order**：provenance 起、KEY=VALUE 断言居中、`RESULT: PASS|FAIL` 收尾。
- **ID set**：R1 的 28 行与 §0 逐行对应；R2 的 8 例与 B3–B6 的 8 个站点一一对应；R3 的 2 行与 F1/F2 对应。
- **language**：所有称呼纯中文（无 `[A-Za-z]`）；token 全大写英文。
- **derived values**：R2/R3 期望文案由 `FieldLabelScoped` 派生，不得写死称呼字符串。
- **negative**：见各行 negative 列。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 称呼边界：语义唯一/中性字段走全局；`level_id`/`ids`/`code`/`identifier` 走作用域 | Architect | Rev 2 接受即锁定 | 弯改全局表会让其它端点串味（全局 `code` 改邀请码会让优惠券提示错）→ 审计 REJECT |
| D2 `sn` 走全局「乐器序列号」，不建 `instrument` 作用域 | Architect | Rev 2 接受即锁定 | 若只登作用域，`instrument_batch_import.go` 等未传 scope 的乐器站点会继续兜底 ASCII `sn` → R1/R5 判红 |
| D3 `token` / `action` / `key` 取中性全局（令牌 / 操作 / 键名），不为 `confirmation_session` / `face_review` / `repair_config` 再开作用域 | Architect | Rev 2 接受即锁定 | 三者在多个域复用（`wechat_bind`、`instrument_batch_import`、`media_oss_backfill`），按 Rule of Three 用中性词即可；若后续出现「中性词也不对」的实证，另立 Follow-up |
| D4 作用域只在**调用方显式传入**才生效 → B3–B6 的 8 个站点必须改 | Architect | Rev 2 接受即锁定 | 只改表不改调用方 = 缺陷未修（R2 判红） |
| D5 R2 计数 = 代码站点数 = 8；不纳入 `BatchUpdateInstrumentStatus` / `UpdateInstrumentStatus` / `BatchDeleteInstruments` / `SortInstrument` / `RejectInvite` | Architect | Rev 2 接受即锁定 | 纳入无覆盖键的站点会让 `SCOPED_CALLSITES` 与「作用域文案命中」脱节 → 证据自相矛盾 |
| D6 F3/F4 改走新增**类型错误**用例（新文件），下游只翻 F1/F2 两行 | Architect | Rev 2 接受即锁定 | 强行翻 #2878 的 `F1_LEVEL_ID` 会破坏 #2878 已冻结的「业务支不翻转」口径 → 审计 REJECT；整文件替换 → 越界 |
| D7 不改任何 `code` / HTTP 状态、不改 `bindmsg` 模板、不改前端码表 | Architect | Rev 2 接受即锁定 | 改码属 #2863 族口径变更 → REJECT |
| D8 依赖 #2878 / #2879 已 `status:done` | Architect | 已满足（两单 `CLOSED`） | 若分支基线缺失其改动 → `/work` 以 `root_cause: dependency_blocked` 停放 |

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2883 --summary-file tmp/pre-ready-2883-summary.md --changed-files tmp/pre-ready-2883-changed.txt --evidence-file docs/evidence/2883/evidence.json --report docs/evidence/2883/pre-ready-2883.json`
- 行级验证：`bash scripts/verify-2883.sh r1 r2 r3 r4 r5`（逐行执行，一次一行）
- 编译冒烟：`go build ./...`
- 部署侧：无（纯后端称呼表 + 调用方 + 测试）。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2883.sh r1` | `docs/evidence/2883/R1-label-table.txt` | exit 0 且含 `LABELS_CHECKED=28`、`LABELS_ASCII=0`、`SCOPED_WINS=5`、`GLOBAL_UNCHANGED=4`、`UNRESOLVED=0` | PASS（5 token） | 称呼含 ASCII / 作用域失效 / 全局表被弯改 → FAIL | dev |
| R2 | `bash scripts/verify-2883.sh r2` | `docs/evidence/2883/R2-scoped-callsites.txt` | exit 0 且含 `SCOPED_CALLSITES=8`、`CASE_SCOPE_WORD_OK=8`、`CASE_CODE_UNCHANGED=8` | PASS（3 token） | 文案仍旧称呼 / 码被改动 / 调用方未改 → FAIL | dev |
| R3 | `bash scripts/verify-2883.sh r3` | `docs/evidence/2883/R3-downstream.txt` | exit 0 且含 `DOWNSTREAM_EXIT=0`、`FLIPPED_CASES=2`、`DOWNSTREAM_FAILS=0` | PASS（3 token） | 下游用例红 / 翻转行数不为 2 → FAIL | dev |
| R4 | `bash scripts/verify-2883.sh r4` | `docs/evidence/2883/R4-gates.txt` | exit 0 且含 `ASCII_NEW=0`、`BIND_VIOLATION=0`、`BIND_UNRESOLVED=0` | PASS（3 token） | ASCII 新增 / 绑定闸回归 → FAIL | dev |
| R5 | `bash scripts/verify-2883.sh r5` | `docs/evidence/2883/R5-build-audit.txt` | exit 0 且含 `BUILD_EXIT=0`、`AUDIT_ROWS>=28`、`AUDIT_COVERS_R1=28`、`AUDIT_UNRESOLVED=0` | PASS（4 token） | 编译失败 / 盘点缺行或无处置 → FAIL | dev |

### Files（变更文件清单）

- `backend/bindmsg/bindmsg.go`
- `backend/bindmsg/bindmsg_2883_test.go`
- `backend/handlers/instrument.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/member_invite_2114.go`
- `backend/handlers/bind_migration_2879_test.go`
- `backend/handlers/bind_scoped_2883_test.go`
- `scripts/verify-2883.sh`
- `docs/evidence/2883/plan.md`
- `docs/evidence/2883/label-audit.txt`
- `docs/evidence/2883/R1-label-table.txt`
- `docs/evidence/2883/R2-scoped-callsites.txt`
- `docs/evidence/2883/R3-downstream.txt`
- `docs/evidence/2883/R4-gates.txt`
- `docs/evidence/2883/R5-build-audit.txt`
- `docs/evidence/2883/evidence.json`
- `docs/evidence/2883/pre-ready-2883.json`

### Workload

- Size: M
- Basis: 1 张共享称呼表（23 全局 + 5 作用域覆盖）+ 2 个新测试文件 + 4 个 handler 文件内 8 个站点改写 + 1 个下游文件 2 处期望翻转 + 1 个证据执行器 + 7 份证据产物；无 migration、无契约文档改动
- Confidence: high（28 行字段与 8 个站点均已 `grep` 实测到文件:行；R2/R3 计数口径已由 Rev 2 锁定）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2883/label-audit.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2883/R1-label-table.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2883/R2-scoped-callsites.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2883/R3-downstream.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2883/R4-gates.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2883/R5-build-audit.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 前置条件（开工自检）

依赖 #2878、#2879 已 `status:done`（实测两单 `CLOSED` + `status:done`）且改动在分支基线（`git log -1 --format='%h %s' -- backend/handlers/instrument.go backend/handlers/user_staff.go`）。未满足 → `/work` 以 `root_cause: dependency_blocked` 停放。

## Dependencies

- #2878
- #2879

## Out of Scope

- **不改任何 `code` / HTTP 状态**（码收敛归 #2863 的 S2–S5，已完成）。
- **不改** `scripts/scan-bind-code.sh`（S1 唯一 owner）与 `scripts/scan-ascii-messages.sh`。
- **不改** `docs/spec/api/api.md`（归 S6 #2882）。
- **不改前端** `errorMessages.js` / `ERROR_CODE_MAP` / `formConflict.js`。
- **不改** `bindmsg` 的文案模板（`messagePrefix` / `SyntaxMessage` / `FallbackMessage`）。
- **不新增** `token` / `action` / `key` 的端点作用域（见 D3）；**不把** `sn` 弯成作用域（见 D2）。
- **不改** `BatchUpdateInstrumentStatus` / `UpdateInstrumentStatus` / `BatchDeleteInstruments` / `SortInstrument` / `RejectInvite` 的调用方式（见 D5）。
- **不翻转** #2878 的 `F1_LEVEL_ID` 业务支（保持 40001 + 原文案）。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担）。

*Model: DeepSeek V4.1 Flash 1017*

