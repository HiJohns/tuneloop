## Accepted Plan — #2788 新增网点员工：`auto_generate` 被邮箱静默降级为邀请（无初始密码）+ pending 用户角色分配被报成失败

### 0. 结论与范围（含现场实证）

**现象（Owner 报告）**：preweb 商户管理员 `2625482780@qq.com` 在「网点管理 → 成员 → 添加成员」新建 `武测试 / 手机 20261201`：① 没有出现自动生成的登录密码，无法登录；② 弹出「用户创建成功，但部分角色权限分配失败。」

**根因（已在预生产实测确认，非推断）**：

1. `backend/handlers/site_member_common.go:newUserCreateReq` 的 `switch` 把 **`auto_generate=true` 且邮箱非空** 的场景落到默认分支（`direct=false`）→ 走「邀请」：不生成密码、不下发 `initial_passwords`、IAM 建 `pending` 账号。但表单（`PasswordSettingFields`）在 `自动生成` 模式下承诺「12 位随机密码，创建后仅展示一次」。承诺与实际相反 ⇒ 现象①。
2. pending 用户绑定被 IAM 排队（未生效），紧接着仍调用 `AssignRoleTemplateToUserWithToken` → IAM `POST /api/v1/users/:id/roles` 返回 `404 user not found in organization` → `role_errors` → 前端「部分角色权限分配失败」⇒ 现象②。
3. 同一 helper 写本地缓存 `users` 行时丢掉 `username`、硬写 `status=active`（IAM 真值 `pending`）、丢掉 `force_password_change` ⇒ 「首次登录时强制修改密码」对成员创建静默失效，`GET /api/users/check?username=` 查不到成员用户名（同表单失焦查重失效）。

**预生产实证（2026-12-02）**：

| 证据 | 值 |
|------|-----|
| preweb 版本 | `GET /api/config` → `version=1.0.108`、`build=bdf6e0b8f`（`git merge-base --is-ancestor` 判定含 `a87156c74` #2373 密码模式） |
| 部署前端产物 | `assets/index-DoK6tWNw.js` 含「12 位随机密码」「已创建 · 初始密码仅显示一次」「用户创建成功，但部分角色权限分配失败」，**不含**「跳过邮箱验证」→ 部署=当前代码 |
| IAM `users` 行 | `wuceshi / 武测试 / status=pending / email=20261201@qq.com / phone=20261201 / created_at=2026-12-02 03:17:18Z` |
| IAM `user_org_relations` | 仅 `member`（平台组织），**无**网点组织关系 |
| IAM `user_task_queues` | `bind_org / pending`（网点组织 `a5eb38d4-…`） |
| tuneloop `site_members` | 行已写入（`site_member`）→ 管理员看到「已添加」 |
| tuneloop `users` | `status=active`（与 IAM `pending` 相反） |

**交付物（D1–D4 后端语义 + D5 文档口径）**

- **D1** `auto_generate` 一律直接激活并回显一次性密码；邮箱只作通知通道，**不再**改变激活方式（与既有单用户创建路径 `user_staff.go:410-428`、`platform_staff.go:155-182` 口径一致）。
- **D2** 真正的邀请分支（无密码模式 + 有邮箱）保持不变；凡 IAM 侧 bind 被**排队**（账号 pending）的用户——含 `new_users` 与已有 `user_ids` 两条路径——**不再**尝试模板分配（必然 404），改为 `deferred_roles` + WARN 日志；`role_errors` 不得包含这类用户。
- **D3** 本地 `users` 缓存三字段按请求写真值：`username`、`status`（direct→`active` / invite→`pending`）、`force_password_change`。
- **D4** 三处入口对称：`POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、`POST /api/admin/merchants/:id/members` 均透出 `deferred_roles`。
- **D5** 文档口径：`docs/spec/api/api.md`（成员管理契约）+ `docs/spec/ui/ui.md`（成员管理小节旧口径「邮箱* / 跳过邮箱验证」已与部署实现不符）。

**端点权威（`bash scripts/api-endpoint-check.sh --extract`，`TOTAL=482`）**：本单涉及的三个端点均在注册表中，逐字为 `POST /api/sites/:id/members`、`POST /api/admin/transit-sites/:id/members`、`POST /api/admin/merchants/:id/members`。beaconiam 侧端点（`POST /api/v1/users`、`PUT /api/v1/organizations/:id/users/:user_id/bind`、`POST /api/v1/users/:id/roles`）属**外部仓库契约**，不在 `backend/main.go` 注册表内，本单只按其现有行为做断言，不修改。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 缺陷代码位置 | `backend/handlers/site_member_common.go:100-118`（switch 顺序：`nu.AutoGenerate && email == ""` 才 direct） |
| 同类路径 | `backend/handlers/site_member_common.go:237-259`（本地缓存写入）、`backend/handlers/merchant_member.go:330-420`（商户直属成员自有 bind/assign 副本） |
| 既有约定 | `backend/handlers/user_staff.go:410-428`（`AutoGenerate` ⇒ 生成密码 + `SkipActivation=true`，邮箱非空时仅 `SendNotificationEmail`）；`platform_staff.go:155-182` 同口径 |
| 本地强制改密机制 | `backend/middleware/iam.go:748-763` 读本地 `users.force_password_change`；`user_change_password.go:72` 清除 → 该列有真实执行效果，必须写对 |
| 用户名查重 | `backend/handlers/user_staff.go:2100-2131` 的 `GET /api/users/check` 查本地 `users.username` → 成员行缺 `username` 时查重失效 |
| IAM bind 排队语义 | `~/beaconiam/internal/handler/org_handler.go:1103-1115`：`user.status=pending` 时 bind 只入队并返回 200；`permission_handler.go:209-212`：无 active 关系时 `AssignRoles` 返回 404 |
| 翻转面核对 | `grep -rn "auto_generate" backend/handlers/*_test.go`：**无**任何测试断言「群组成员创建 + auto_generate + 邮箱 → 邀请」；`member_password_modes_2366_test.go` R2 无邮箱、R4 无密码模式 → 本单翻转既有断言 **0 处** |
| 测试底座 | `backend/handlers` 套件需一次性 PostgreSQL（`POSTGRES_PORT=15433`、`TUNELOOP_TEST_DB=tuneloop_test_2788`，见 `scripts/verify-2764.sh` 同口径）；IAM 用 `httptest` mock；无需前端构建 |
| 重命令 | `go test ./handlers -run '…2788…'`、`go build ./...`、`gofmt`，均经 `scripts/heavy-run.sh`；全量回归不属本单（Gate Scope local + 看板 #2450） |
| 输入损坏拒绝 | `scripts/verify-2788.sh` 参数非法 → exit 2；测试库不可用 → 脚本非 0 且不产出伪 PASS |
| 证据形态 | 5 份 `docs/evidence/2788/R*.txt`，首行 provenance；`evidence.json` schema v1 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `newUserCreateReq`（`auto_generate` + 邮箱） | 落默认分支 → 邀请（pending、无密码） | `auto_generate` 恒直接激活 + 回显一次性密码 | 表单承诺「12 位随机密码，创建后仅展示一次」；Owner 实测拿不到密码无法登录 |
| pending 用户角色分配 | 调用模板分配（必然 404）→ `role_errors` → 前端「部分角色权限分配失败」 | 跳过模板分配，记 `deferred_roles` + WARN；`role_errors` 不含 pending | 失败告警是假信号（账号状态本身导致），且误导管理员认为权限配错 |
| 本地 `users` 缓存行 | `status` 硬写 `active`；无 `username`；无 `force_password_change` | 三者按请求写（active/pending、username、请求值） | 本地缓存不得谎报；强制改密与用户名查重依赖这三列 |
| 既有测试 `TestAddMemberNewUsersAutoGenerate_2366`（无邮箱） | 直接激活 + 12 位密码 | **保持** | 新语义是其超集 |
| 既有测试 `TestAddMemberNewUsersLegacyCompat_2366`（无密码模式 + 邮箱） | 邀请、无密码、`callback_url`、`skip_activation=false` | **保持** | 旧客户端兼容，不新增 400 |
| 既有测试 `TestAddMemberNewUsersManualPassword_2366` / `RejectNoChannel_2366` | 手动密码 direct；无通道 400 | **保持** | 与本单无关 |

**合计翻转既有测试断言：0 处**（仅新增断言；上表逐条列出「保持」项以证伪「静默改语义」）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 成员管理章节只写「一人一号 / 40902 / 多角色」，未登记群组 `new_users` 密码模式与 `deferred_roles` | 新增小节：`POST /api/sites/:id/members`（及 transit / merchant 同构）的 `new_users` 密码模式判定表（`password` ⇒ direct；`auto_generate` ⇒ direct + `initial_passwords`，**邮箱不再降级邀请**；无密码模式 + 邮箱 ⇒ 邀请 pending）；响应 `data` 增 `deferred_roles[{user_id,template_code,reason=pending_activation}]`；注明 `force_password_change` 落本地 `users.force_password_change` | 契约是本单验收对象，且 `deferred_roles` 为新字段，必须可被下游消费方查到 |
| `docs/spec/ui/ui.md` | 成员管理小节仍写「邮箱* / 手机*；复选『跳过邮箱验证（直接激活）』；`skip_activation` 且有 `initial_passwords` → `Modal.success`」——#2373 起实现已改为「密码设置：自动生成 / 手动设置 + 邮箱选填」 | 按现实现重写该小节的表单字段与提交语义（邮箱选填、密码模式、`initial_passwords` 一次性弹窗、`deferred_roles` 不产生失败告警） | 核心文档与部署实现不符会导致后续按旧口径评审/实现 |

### 3. 实现要点（逐项，含验证方式）

#### 3.1 D1 — `newUserCreateReq` 判定顺序（`backend/handlers/site_member_common.go`）

```
switch {
case nu.Password != "":                 // 手动密码 → 校验强度 → direct
case nu.AutoGenerate:                   // 自动生成 → direct（不再看 email）
case skipActivation:                    // 旧客户端 → direct
case email == "":                       // 无任何通道 → 400 40001
default:                                // 邀请（pending）
}
```
- direct 分支：`SkipActivation=true`、`Password=…`、`ForcePasswordChange=nu.ForcePasswordChange`、`SendNotificationEmail = email != ""`（对齐 `user_staff.go:415`，避免向空地址发通知）、`NotificationLang` 保留。
- 邀请分支：`CallbackURL`、`SkipActivation=false`、无密码 —— **不变**。
- 函数注释 `// 5. 有邮箱 + 自动生成 → 仍走邀请` 改为新口径（避免下一次按旧注释改回去）。

#### 3.2 D2 — pending 用户角色分配顺延（`services/iam_client.go` + `site_member_common.go` + `merchant_member.go`）

判定来源必须是 IAM 真值（本地缓存不可靠，见 D3）：beaconiam `BindUser` 对 `users.status=pending` 的账号**不建关系、只入队**，响应正文固定含 `queued`（`~/beaconiam/internal/handler/org_handler.go:1103-1126`，两条消息分别为 `bind already queued for pending user` / `user binding queued for pending user, will be applied after confirmation`）。

- `backend/services/iam_client.go` 新增 `BindUserToOrganizationWithTokenDetailed(token, userID, orgID, role, operatorID) (queued bool, err error)`：与既有函数同一请求/错误语义，仅多返回「响应正文含 `queued`」。既有 `BindUserToOrganizationWithToken` 改为委托它（其余 9 处调用点零改动）。
- `site_member_common.go` / `merchant_member.go` 的 bind 循环改用该变体：`queued=true` → 追加 `res.DeferredRoles`（`{user_id, template_code, reason:"pending_activation"}`）+ `log.Printf("[AddMember] WARN role assignment deferred: pending activation user=… org=… code=…")` 并 `continue`（**不**调 `ListRoleTemplates` / `AssignRoleTemplate`）。
- 覆盖两条路径：`new_users`（邀请分支）与 `user_ids`（已存在的 pending 账号被管理员挂接）。
- `role_errors` 语义不变（仅真实失败入列）。

**验证**：R2 的两个子用例（新用户邀请分支 / 已有 pending 用户）；`PENDING_ASSIGN_CALLS=0` 为硬断言。

#### 3.2.1 测试夹具要求（mock IAM）

mock 必须模拟 beaconiam 真实行为而非「恒成功」：pending 账号的 `PUT /api/v1/organizations/:org/users/:uid/bind` 返回 `{"success":true,"message":"user binding queued for pending user, will be applied after confirmation"}`；active 账号返回普通成功；`POST /api/v1/users/:id/roles` 对未建关系的用户返回 `404 {"error":"user not found in organization"}` 并计数。

#### 3.3 D3 — 本地缓存真值（`site_member_common.go` 的 `localUser`；`merchant_member.go` 同构处）

```go
localUser := models.User{
    ID: userResult.UserID, IAMSub: userResult.UserID,
    TenantID: tenantID, OrgID: site.OrgID,
    Username: createReq.Username,          // 新增（查重与展示依赖）
    Name: …, Email: …, Phone: …,
    Role: "site_member",                   // 不改（#2626 派生列，本单不碰）
    Status: statusFromDirect(createReq.SkipActivation), // active / pending
    ForcePasswordChange: createReq.ForcePasswordChange, // 新增
}
```

#### 3.4 D4 — 响应透出（三处对称）

`site_member.go`（`AddMember` 响应 `responseData`）、`transit_site_admin.go`、`merchant_member.go` 各增：`if len(res.DeferredRoles) > 0 { responseData["deferred_roles"] = res.DeferredRoles }`。

#### 3.5 测试（`backend/handlers/member_password_modes_2788_test.go`，新增；自带 `setupMemberCreate2788` 夹具，不复用他单 helper）

- `TestAddMember2788_AutoGenerateWithEmail`：`new_users[{username,name,email,phone,auto_generate:true,force_password_change:true}]` → 20100；`initial_passwords` 长度 1 且 `identifier==username`、密码 12 位且过 `validatePassword`；IAM 请求体 `skip_activation=true`、`password==回显`、无 `callback_url`、`send_notification_email=true`、`force_password_change=true`；本地 `users` 行 `status=active`、`username` 已写、`force_password_change=true`；`role_errors` 缺失。
- `TestAddMember2788_LegacyInviteDefersRoles`（子例 A，新用户邀请分支）：mock IAM bind 返回含 `queued` 的正文、`POST /api/v1/users/{id}/roles` 返回 404 并计数；请求 `new_users[{username,name,email}]`（无密码模式）→ 20100；`initial_passwords` 缺失；`deferred_roles` 长度 1 且 `reason=pending_activation`；`role_errors` 缺失；assign 调用计数 **0**；本地 `users.status=pending`。
- `TestAddMember2788_ExistingPendingUserDefersRoles`（子例 B，已有 pending 账号）：本地 `users` 既有行 + `user_ids=[{user_id,role}]` → 20100；`deferred_roles` 长度 1；`role_errors` 缺失；assign 调用计数 **0**（覆盖新用户之外的同类路径）。
- 负例内建：若实现回退到「auto_generate+email 走邀请」→ 第一个测试因 `initial_passwords` 缺失失败；若 pending 仍调 assign → 计数 >0 失败。

#### 3.6 证据执行器（`scripts/verify-2788.sh`，新增，`r1..r5`）

沿用 `scripts/verify-2764.sh` 骨架：provenance 头、`heavy-run` 包裹、测试库 `tuneloop_test_2788`、`RESULT: PASS/FAIL` + exit 0/1。
`r4` 红绿：`git archive <BASE_REF>` 到 `tmp/red-2788/`（**不建 worktree**），拷入新测试文件后跑同一 `-run` 用例，断言 `RED_EXIT=1`；当前树 `GREEN_EXIT=0`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `auto_generate` + 邮箱 ⇒ 直接激活并回显一次性密码 | `backend/handlers/site_member_common.go`、`backend/handlers/member_password_modes_2788_test.go` | `POST /api/sites/:id/members`（`new_users` 分支） | `auto_generate=true`、`email` 非空、`force_password_change=true` | backend | 20100；`initial_passwords[0].password` 12 位；IAM 请求 `skip_activation=true`、无 `callback_url`、`send_notification_email=true`；本地 `users.status=active` 且 `username`/`force_password_change` 已写；`role_errors` 缺失 | R1 |
| R2 pending 账号（两种来源）角色分配顺延、无失败告警 | `backend/services/iam_client.go`、`backend/handlers/site_member_common.go`、`backend/handlers/merchant_member.go`、`backend/handlers/member_password_modes_2788_test.go` | `POST /api/sites/:id/members`（`new_users` 邀请分支 + `user_ids` 已有 pending 账号） | IAM bind 响应含 `queued`；`POST /api/v1/users/:id/roles` 对无关系用户返回 404 | backend | 20100；`initial_passwords` 缺失；两次创建均 `deferred_roles` 长度 1、`reason=pending_activation`；`role_errors` 缺失；assign 调用计数 0；本地 `users.status=pending` | R2 |
| R3 编译与格式 | `backend/handlers/site_member_common.go`、`backend/handlers/site_member.go`、`backend/handlers/transit_site_admin.go`、`backend/handlers/merchant_member.go` | `bash scripts/verify-2788.sh r3` | 修后工作树 | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0` | R3 |
| R4 红绿实证（base 上旧语义必红） | `scripts/verify-2788.sh`、`backend/handlers/member_password_modes_2788_test.go` | `bash scripts/verify-2788.sh r4` | `BASE_REF`（merge-base origin/develop）树 vs 修后树 | backend | `RED_EXIT=1`（旧代码跑 R1 用例失败）、`GREEN_EXIT=0` | R4 |
| R5 文档口径同步（契约 + 表单口径） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2788.sh r5` | 修后文档 | 文档 | `API_AUTOGEN_SEMANTICS=1`、`API_DEFERRED_ROLES=1`、`UI_PASSWORD_MODES=1`、`UI_STALE_SKIP_ACTIVATION_REMOVED=1` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `new_users=[{username:"u2788",name:"成员2788",email:"u2788@example.com",phone:"13900002788",role:"site_member",auto_generate:true,force_password_change:true}]` + 商户管理员 actor + mock IAM | `SiteMemberHandler.AddMember`（`POST /api/sites/:id/members`） | `docs/evidence/2788/R1-autogenerate.txt` | `TESTS_EXIT=0`、`AUTOGEN_PASSWORD_RETURNED=1`、`AUTOGEN_SKIP_ACTIVATION=1`、`AUTOGEN_NO_CALLBACK=1`、`AUTOGEN_NOTIFY_EMAIL=1`、`AUTOGEN_LOCAL_STATUS=active`、`AUTOGEN_LOCAL_USERNAME=1`、`AUTOGEN_FORCE_CHANGE=1`、`AUTOGEN_ROLE_ERRORS=0` | `initial_passwords` 缺失 / `skip_activation=false` / 下发 `callback_url` / 本地 `status=pending` / `role_errors` 非空 → FAIL |
| R2 | 子例 A：`new_users=[{username:"u2788b",name:"受邀2788",email:"u2788b@example.com"}]`（无密码模式）；子例 B：本地已存在 pending 用户 + `user_ids=[{user_id,role:"site_member"}]`；mock IAM bind 返回含 `queued` 的正文、`POST /api/v1/users/:id/roles` → 404 且计数 | `SiteMemberHandler.AddMember`（`POST /api/sites/:id/members`） | `docs/evidence/2788/R2-pending-roles.txt` | `TESTS_EXIT=0`、`PENDING_CASES=2`、`LEGACY_NO_PASSWORD=1`、`PENDING_ASSIGN_CALLS=0`、`PENDING_ROLE_ERRORS=0`、`PENDING_DEFERRED_ROLES=2`、`PENDING_DEFERRED_REASON=pending_activation`、`PENDING_LOCAL_STATUS=pending` | assign 被调用（`PENDING_ASSIGN_CALLS>0`）/ `role_errors` 非空 / `deferred_roles` 缺失 / 本地 `status=active` → FAIL |
| R3 | 修后工作树（4 个 Go 文件改动） | `bash scripts/verify-2788.sh r3` | `docs/evidence/2788/R3-build.txt` | `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0` | 任一非 0 → FAIL |
| R4 | `BASE_REF=<git archive 出的旧树>` + 同一测试文件 | `bash scripts/verify-2788.sh r4` | `docs/evidence/2788/R4-redgreen.txt` | `BASE_REF` 行存在（40 位 sha）；`RED_EXIT=1`；`GREEN_EXIT=0`；`RED_TEST_CASES=1` | 旧树 exit 0（用例对该缺陷不敏感）/ 新树 exit≠0 → FAIL |
| R5 | 修后 `api.md` + `ui.md` | `bash scripts/verify-2788.sh r5` | `docs/evidence/2788/R5-docs.txt` | `API_AUTOGEN_SEMANTICS=1`、`API_DEFERRED_ROLES=1`、`API_ENDPOINTS=3`、`UI_PASSWORD_MODES=1`、`UI_STALE_SKIP_ACTIVATION_REMOVED=1` | 文档仍写「跳过邮箱验证（直接激活）」/ 缺 `deferred_roles` 契约 / 端点路径与 `api-endpoint-check --extract` 不一致 → FAIL |

### Assertions（G0 通用口径）

- **headers**：5 份 artifact 首行 `# build=1.0.<fix 短码> # commit=<40 位 fix 哈希> # dirty=false`；与 `evidence.json` 的 `build/commit/dirty` 一致（P14）。
- **title/section order**：R1 先打印 8 个 `AUTOGEN_*` token 再 `TESTS_EXIT`；R2 先打印 `PENDING_ASSIGN_CALLS` 再 `PENDING_*` 其余 token。
- **row count**：R4 `RED_TEST_CASES=1`（仅 1 个用例参与红绿）；R5 `API_ENDPOINTS=3`。
- **ID set**：`PENDING_DEFERRED_REASON` 必须恰为 `pending_activation`；`deferred_roles[].template_code` 必须等于请求 `role`。
- **language**：token 名全英文大写；`deferred_roles[].reason` 值英文小写下划线。
- **derived values**：`INITIAL_PASSWORD_LEN=12` 由实测断言，不由常量推断。
- **provenance**：artifact 首行 commit = 本单 `fix(issue-2788)` 提交（pre-fix 构建不算）。
- **negative**：见各行 negative 列；R2 的 assign 计数 0 是「不得再发无效 IAM 调用」的硬断言。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 创建成员后拿不到初始密码、无法登录 | 表单「自动生成」+ 填了邮箱 | `newUserCreateReq` switch 把 email 非空当邀请 | 既有测试只覆盖无邮箱自动生成 | merchant/transit 同一 helper | backend helper | R1 + R4（base 必红） | R1 常驻 + 注释改口径 |
| 提示「部分角色权限分配失败」 | 同一次创建（pending 账号） | pending 时 bind 仅入队，模板分配必然 404 | 无 pending 场景测试 | merchant 直属成员创建 | backend helper | R2 | R2 计数断言 |
| 本地 `users.status` 谎报 active | 邀请分支创建 | 写缓存时硬编码 `active` | 无断言 | merchant 同构写入 | backend helper | R2 `PENDING_LOCAL_STATUS=pending` | R2 |
| 「强制改密」勾选被静默丢弃 | 成员创建 | 本地行未写 `force_password_change` | 单用户路径有断言、成员路径无 | merchant 同构写入 | backend helper | R1 `AUTOGEN_FORCE_CHANGE=1` | R1 |
| 添加成员时用户名失焦查重不报「已注册」 | 成员由群组接口创建过 | 本地行未写 `username` | 无断言 | merchant 同构写入 | backend helper | R1 `AUTOGEN_LOCAL_USERNAME=1` | R1 |
| 文档仍写「跳过邮箱验证」 | 评审按 ui.md 复核 | #2373 改实现未同步 ui.md | 无文档探针 | transit/merchant 小节 | docs | R5 | R5 token |
| 契约无 `deferred_roles` | 下游消费 | 新字段未登记 | 无 | 三端点 | docs | R5 `API_DEFERRED_ROLES=1` | R5 |
| 同类路径漂移风险（site/transit/merchant） | 各写一份 bind/assign | 无唯一实现 | 无 | 三处 handler | backend | R3 编译 + 人工对称核对 | D4 三处同时改 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 `auto_generate=true` 恒直接激活（邮箱仅通知），不再降级邀请 | Architect + Owner | Owner 在本计划接受前无异议（报告即要求「出现自动生成的登录密码」） | 若不接受，则必须改为「有邮箱时隐藏自动生成模式」并前端禁用；本计划不采用该支线 |
| D2 pending 用户角色分配顺延为 `deferred_roles`（reason=`pending_activation`），不进 `role_errors` | Architect | 本计划接受即锁定 | 若沿用 `role_errors`，管理员会继续看到假失败信号（本 Issue 现象②） |
| D3 本地缓存 `username` / `status` / `force_password_change` 必须写请求值 | Architect | 本计划接受即锁定 | 不写则强制改密与用户名查重对成员创建永久失效 |
| D4 三端点（sites / transit-sites / merchants）同时透出 `deferred_roles` | Architect | 本计划接受即锁定 | 只改一处会留下同类路径漂移 |
| D5 R5 为文档口径行，采用 `evidence_type: static` 证据，Owner 豁免（无渲染证据） | Architect + Owner | 本计划接受即锁定（Owner 豁免） | 若要求渲染证据，则需另立前端用例单（本单不改前端） |
| D6 不改 `Role`/`Roles` 本地派生列（#2626 约束） | Architect | 本计划接受即锁定 | 触碰会违反 #2626 派生列禁令 |
| D7 全量回归由批次看板承担（#2651） | Architect + Owner | Gate Scope local 绑定看板 #2450（OPEN + `type:batch`） | 看板关闭/换波时 `/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2788 --summary-file tmp/pre-ready-2788-summary.md --changed-files tmp/pre-ready-2788-changed.txt --evidence-file docs/evidence/2788/evidence.json --report docs/evidence/2788/pre-ready-2788.json`
- 行级验证：`bash scripts/verify-2788.sh r1 r2 r3 r4 r5`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单只跑 `-run '…2788…'` 定向用例 + `go build ./...`）。
- 部署侧：修复后需在预生产复验（见「部署侧与数据修复」）。

## Out of Scope

- pending 用户激活后补发 functional role（IAM `user_task_queues` 不携带功能角色）→ 已由 **#2368**（pending bind + functional-role semantics wiring，OPEN）承载。
- 已产生的坏数据（预生产 `wuceshi / 武测试`：IAM `pending` + 排队 bind + 本地 `site_members` 行）清理：写库需 Owner 明确授权，列为部署侧待办，不写入本单代码。
- 前端 `SiteMemberManagement.jsx` 展示改造：修复后当前 UI 不再产生 pending 成员，`deferred_roles` 对现网入口不可达，新增提示分支属不可达代码（`scripts/eslint` 与可达性审计都会拒绝），故不改前端。
- 修改 beaconiam（IAM）侧契约：`POST /api/v1/users` 的 `force_password_change` 解析归 IAM 自身，本单以本地列为准。
- `users.Role/Roles` 派生列与 IAM `functional_roles` 的收敛（#2505/#2507 域）。
- 全量 `go test ./...`（Gate Scope local → 看板 #2450）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2788.sh r1` | `docs/evidence/2788/R1-autogenerate.txt` | exit 0 且含 `TESTS_EXIT=0`、`AUTOGEN_PASSWORD_RETURNED=1`、`AUTOGEN_PASSWORD_LEN=12`、`AUTOGEN_SKIP_ACTIVATION=1`、`AUTOGEN_NO_CALLBACK=1`、`AUTOGEN_NOTIFY_EMAIL=1`、`AUTOGEN_LOCAL_STATUS=active`、`AUTOGEN_LOCAL_USERNAME=1`、`AUTOGEN_FORCE_CHANGE=1`、`AUTOGEN_ROLE_ERRORS=0` | PASS（10 项 token 全为期望值） | 缺 `initial_passwords`、`skip_activation=false`、下发 `callback_url`、本地 `status=pending`、`role_errors` 非空 → FAIL | dev |
| R2 | `bash scripts/verify-2788.sh r2` | `docs/evidence/2788/R2-pending-roles.txt` | exit 0 且含 `TESTS_EXIT=0`、`PENDING_CASES=2`、`LEGACY_NO_PASSWORD=1`、`PENDING_ASSIGN_CALLS=0`、`PENDING_ROLE_ERRORS=0`、`PENDING_DEFERRED_ROLES=2`、`PENDING_DEFERRED_REASON=pending_activation`、`PENDING_LOCAL_STATUS=pending` | PASS（8 项 token 全为期望值） | `PENDING_ASSIGN_CALLS` 非 0、`role_errors` 非空、`deferred_roles` 缺失、本地 `status=active` → FAIL | dev |
| R3 | `bash scripts/verify-2788.sh r3` | `docs/evidence/2788/R3-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`VET_EXIT=0`、`GOFMT_DIFF=0` | PASS（3 项 token 全为期望值） | 编译/vet 非 0、gofmt 有差异 → FAIL | dev |
| R4 | `bash scripts/verify-2788.sh r4` | `docs/evidence/2788/R4-redgreen.txt` | exit 0 且含 `BASE_REF=` 40 位 sha、`RED_TEST_CASES=1`、`RED_EXIT=1`、`GREEN_EXIT=0` | PASS（红样 1 例失败、绿样通过） | 红样 exit 0（用例不敏感）、绿样非 0、`BASE_REF` 为空 → FAIL | dev |
| R5 | `bash scripts/verify-2788.sh r5` | `docs/evidence/2788/R5-docs.txt` | exit 0 且含 `API_AUTOGEN_SEMANTICS=1`、`API_DEFERRED_ROLES=1`、`API_ENDPOINTS=3`、`UI_PASSWORD_MODES=1`、`UI_STALE_SKIP_ACTIVATION_REMOVED=1` | PASS（5 项 token 全为期望值） | 文档残留「跳过邮箱验证」、缺 `deferred_roles` 契约、端点路径与注册表不一致 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/iam_client.go`
- `backend/handlers/site_member_common.go`
- `backend/handlers/site_member.go`
- `backend/handlers/transit_site_admin.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/member_password_modes_2788_test.go`
- `scripts/verify-2788.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2788/plan.md`
- `docs/evidence/2788/R1-autogenerate.txt`
- `docs/evidence/2788/R2-pending-roles.txt`
- `docs/evidence/2788/R3-build.txt`
- `docs/evidence/2788/R4-redgreen.txt`
- `docs/evidence/2788/R5-docs.txt`
- `docs/evidence/2788/evidence.json`
- `docs/evidence/2788/pre-ready-2788.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 handler 调用 + mock IAM 请求体与本地 DB 行断言 |
| R2 | runtime | pending 场景 assign 调用计数 + 响应字段 + 本地行断言 |
| R3 | runtime | `go build ./...` / `go vet` / `gofmt -l` |
| R4 | runtime | base 树（`git archive`）与修后树跑同一用例的 exit 差分 |
| R5 | static | 文档口径 token（api.md / ui.md 文本断言） |

### 部署侧与数据修复（需 Owner 授权，不在代码范围内）

1. 修复部署到 preweb 后，用同一路径新建一个测试成员，确认弹出一次性初始密码且无失败告警。
2. 预生产遗留账号 `武测试`（IAM `pending` + 排队 bind + 本地 `site_members` 行）需清理后重试；**写库/删除需 Owner 明确授权**，AI 不自行执行。
3. `/review` PASS 收口时由 `scripts/ops-followup.sh` 建 `waitForConfirm` 追踪单记录上述两步（含回执要求）；本单不预先建单。

### Workload

- Size: M
- Basis: 5 个后端文件（IAM client 变体 + 1 helper + 3 入口对称）+ 1 个新增测试文件（3 用例）+ 1 个证据执行器（r1–r5）+ 2 个核心文档 + 5 份证据产物 + evidence.json；零 migration、零前端改动
- Confidence: high（根因已在预生产 DB 与部署产物逐条实测；切换点集中在单一 helper；既有测试无翻转面）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2788/R1-autogenerate.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2788/R2-pending-roles.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2788/R3-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2788/R4-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2788/R5-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无。

*Model: DeepSeek V4.1 Flash 1017*

