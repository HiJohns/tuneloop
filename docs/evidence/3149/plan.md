## Accepted Plan (Rev 1)

Issue: #3149 — [Follow-up] `MerchantMemberHandler.AddMember` 的 `userResult.Conflict` 分支本地缓存恢复写被 JWT tenant 过滤吞掉
Checks-Index: v1

### 0. 结论与范围

#3149 是 #3136 的 `followup:acceptance` 收口项：`#3136` 把**登录名冲突续做**分支的恢复写改成「只按主键」（`merchant_member.go` 的 `UsernameConflictError` 分支），但**同一函数里另一条恢复写**仍保留 `tenant_id = <JWT tenant>` 过滤。

| 编号 | 缺陷 | 位置（实施基线 `origin/develop` = `6a3bc13ae`，含 #3136 合并） |
|------|------|--------------------------------------------------------------|
| C1 | `userResult.Conflict`（IAM 里已有同 email/phone 账号）分支的本地 `users` 缓存恢复写用 `Where("id = ? AND tenant_id = ?", existingLocal.ID, tenantID)`；本地行写锚是**商户 org**（`TenantID/OrgID: merchantAnchor`，#2274），`merchantAnchor != tenantID` 时命中 **0 行且 `err == nil`** → `status/deleted_at/name/email/phone` 全部静默不刷新（红线：不得静默吞错） | `backend/handlers/merchant_member.go:324-331` |

根因链（为什么必现且不可见）：

1. 路由 `POST /api/admin/merchants/:id/members` 挂 `middleware.ExplicitTenantScope()`（`backend/main.go:535`），`users` 查询**没有**自动 tenant 过滤 → `First(&existingLocal)` 能取到 org 锚行；
2. 取到行后，写法又叠了一次 `tenant_id = JWT tenant` 过滤，而该行的 `tenant_id` 是 `merchants.org_id`（`merchant_member.go:305-306`/`:365-366` 建行处） → `Updates` 命中 0 行；
3. `Updates` 对 0 行**不返回错误**，代码只判 `err != nil`，于是既无日志也无响应差异 → 请求照常 `201/20100`，成员也照常加上，只有本地缓存与 IAM 真值长期漂移（被软删/置 pending 的行不会恢复 active，姓名/邮箱/手机保持旧值）。

本单交付：

1. `backend/handlers/merchant_member.go` 的 `userResult.Conflict` 分支恢复写改为**只按主键定位**（与 #3136 续做分支同口径），并对 `RowsAffected == 0` 打一条显式 WARN（观察项，见 Decision Lock D3）；
2. 新增回归夹具 `backend/handlers/merchant_member_3149_test.go`（两个用例：C1 红→绿；不扩散/不重复的负例守卫），**复用** #3136 的 mock IAM 与 HTTP harness（`newIAM3136` / `addMember3136` / `memberCount3136`），不另写第二套；
3. 证据 runner `scripts/verify-3149.sh`（`source scripts/verify-lib.sh`，`-overlay` 修前红样）；
4. 同形态全仓扫描结论写入 Work Summary（`Model(&models.User{}).*tenant_id` 恢复写只剩已按锚过滤的 `RemoveMember` 软删一处，见 §1「邻居扫描」）。

**不做**（详见 Out of Scope）：`users.tenant_id` 写锚重构/存量回填；`err != nil` 分支的 API 语义（仍 log-and-continue，#3136 已确立）；`remove_member` 软删的锚过滤（锚与写锚一致，非同类）；前端改动；`docs/spec/api/api.md`（本单不改任何响应码/字段/文案）；`user_staff.go:1129` 的「网点迁移 org 更新」（未证明同类缺陷，见 Out of Scope）。

实施基线说明：本计划按 `origin/develop`（`6a3bc13ae`，含 #3136 合并）定位行号。`/work` 的 worktree 必须从 `origin/develop`（≥ `6a3bc13ae`）切出——#3136 提供的 `merchantResumeScopeAllowed`、`scanUserConflicts`、`merchant_member_3136_test.go` 复用助手都在该提交里，基线更旧会同时缺失被测代码与夹具助手。

### 1. Input Truth & Tool Preflight

| 项 | 事实（analyze 阶段实测，基线 `6a3bc13ae`） | 复现命令 / 依据 |
|----|--------------------------------------------|-----------------|
| C1 现状 | 恢复写 `db.Model(&models.User{}).Where("id = ? AND tenant_id = ?", existingLocal.ID, tenantID).Updates(updates)`；0 行时不报错 | `git show origin/develop:backend/handlers/merchant_member.go` → `:324-331` |
| 写锚现状 | 同分支新建本地行写 `TenantID: merchantAnchor, OrgID: merchantAnchor`；正常新建分支同 | `merchant_member.go:303-306`、`:363-366` |
| 分支可达性 | `CreateOrGetUser` 的冲突预检 `scanUserConflicts`：email 或 phone 命中 IAM 既有账号 → 返回 `CreateUserResult{Conflict: true, ExistingUsers: [...]}`（与 `UsernameConflictError` 是两条不同路径） | `backend/services/iam_client.go:682-760`、`:902-940` |
| 路由作用域 | `POST /api/admin/merchants/:id/members` 挂 `middleware.ExplicitTenantScope()`（关闭自动 tenant 过滤，org 锚行可见） | `backend/main.go:535` |
| 恢复字段 | `updates = {deleted_at: nil, name: <IAM name>, email: <IAM email>, status: "active"}`；`phone` 仅当本地为空时用请求值 | `merchant_member.go:313-322` |
| 对照（已修） | #3136 的续做分支已改为 `Where("id = ?", localConflict.ID)`，并在注释里写明「org 锚行不得用 `tenant_id = <JWT tenant>` 过滤（恒 0 行）」 | `merchant_member.go:225-239` |
| 邻居扫描（同形态） | 全仓 `Model(&models.User{})` + `tenant_id` 的写入只剩 `user_staff.go:1129`（网点迁移写 `org_id`，用的 `tenantID` 与可见性判定同源，未证明同类）；`merchant_member.go:790` 是 `RemoveMember` 软删，过滤键 = `anchor`（= 写锚），不同类；`user_cache.go:214` 已是 `Where("id = ?", userID)` | `git grep -n 'Model(&models.User{})' origin/develop -- backend/handlers | grep tenant_id` |
| 既有断言 | 全仓无任何用例覆盖 `userResult.Conflict` 分支的缓存恢复（`grep -n 'Conflict: true' backend/**/*_test.go` 无命中）；#3136 的 6 例与 #2274/#2428 用例期望不变 | `git grep -n 'ExistingUsers' origin/develop -- backend/**/*_test.go` 仅 `services/iam_client_test.go` |
| 夹具可复用 | `testfixtures.SetupTestDB` / `UniqueCode`、`testutil.TestActor.InjectContext`、`newIAM3136` / `addMember3136` / `memberCount3136` / `allBindsOK3136` / `merchant3136NilUUID` 均可直接复用（同 package） | `backend/handlers/merchant_member_3136_test.go:42-320`、`backend/handlers/testfixtures/db.go:140` |
| 模型事实 | `models.User.DeletedAt` 是 `*time.Time`（**不是** `gorm.DeletedAt`）→ 无软删自动过滤，`First` 能取到 `deleted_at` 非空的行，`Updates{"deleted_at": nil}` 可直接恢复；`Roles` 为 jsonb 非空（seed 时给 `[]string{"staff"}`） | `backend/models/models.go`（`type User struct`） |
| 端点注册表 | 本单只引用 `POST /api/admin/merchants/:id/members` | `bash scripts/api-endpoint-check.sh --check tmp/ep-3149.txt` → `OK=1 UNKNOWN=0 TOTAL=1` |
| 工具盲区 | `-overlay` 只替换声明的产品文件（`merchant_member.go` 换回 `PRE_REF`）；mock IAM 不校验真实 email 唯一性，C1 的红样必须先命中预检（email 匹配）才会进入 Conflict 分支，故夹具必须让**用户名不同、email 相同** | 本计划 §2.2 |

**Source of truth 优先级**：`docs/spec/api/api.md` §12.3.5.2（添加商户成员的响应/幂等契约）+ #3136 Accepted Plan（D2/D7 口径：写锚 = 商户 org，恢复写只按主键）> handler 实现 > 既有测试。本单不改变任何对外契约，只把实现对齐已锁定的 D7 口径。

**核心文档一致性（AGENTS.md `## Core Documents`）**：`docs/spec/api/api.md` 记录的是**响应契约**（`201/20100`、`already_member`、`bind_errors`、`502/50000` 等），本单只改本地 `users` 缓存刷新谓词，**不新增/不改动任何端点、字段、状态码或文案**，因此无 `## Core Update` 需要，也不改 `docs/spec/api/api.md`（见 Out of Scope）。

**损坏输入拒绝规则**：夹具必须让下列三种形态分别走到显式分支，禁止静默当「无冲突」——(a) email 命中 IAM 账号 → `Conflict` 分支（本单被测路径）；(b) 仅用户名命中而 email/phone 不同 → `UsernameConflictError`（#3136 已覆盖，本单 R3 邻居回归必须保持绿）；(c) 本地无 `iam_sub` 行 → 走「新建本地镜像」分支（本单不改）。

**冲突处理**：`/work` 若发现与计划矛盾的既有断言（例如某既有用例断言「Conflict 分支不刷新缓存」），按 `root_cause: plan_gap` + `plan_delta:` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不得就地改断言或放宽矩阵。

### 2. 变更点与实现

#### 2.1 `backend/handlers/merchant_member.go` — 恢复写只按主键（C1）

`userResult.Conflict` 分支的 `else` 块（`merchant_member.go:324-331`）改为：

```go
} else {
	existingUser := userResult.ExistingUsers[0]
	updates := map[string]interface{}{
		"deleted_at": nil,
		"name":       existingUser.Name,
		"email":      existingUser.Email,
		"status":     "active",
	}
	if existingLocal.Phone == "" {
		updates["phone"] = createReq.Phone
	}
	// #3149：本地缓存行的写锚是商户 org（#2274），JWT tenant 可能与之不同
	// （新商户 org_id != tenant_id）。恢复写只按主键定位（与 #3136 续做分支同口径），
	// 不得再叠 `tenant_id = <JWT tenant>` —— 对 org 锚行恒 0 行且 err == nil，
	// 表现为「201 但缓存不刷新」的静默失败。
	res := db.Model(&models.User{}).
		Where("id = ?", existingLocal.ID).
		Updates(updates)
	if res.Error != nil {
		log.Printf("[MerchantAddMember] Failed to restore local user cache %s: %v", existingLocal.ID, res.Error)
	} else if res.RowsAffected == 0 {
		// 观察项（D3）：行在 First 与 Updates 之间被并发硬删。不改响应语义，
		// 只保证不再静默（契约不为此设 token，确定性夹具无法构造）。
		log.Printf("[MerchantAddMember] WARN local user cache row vanished during restore %s", existingLocal.ID)
	}
}
```

- 写入字段集合、顺序、`phone` 的空值条件**逐字不变**；只改 WHERE 谓词 + 0 行可观测性。
- 不改 `err != nil` 的 log-and-continue 语义（后续 IAM 绑定已发生，硬失败会造成半态；#3136 已定口径）。
- 不改 `Updates` 的字段锚（不写 `tenant_id`/`org_id`/`role`/`roles`），写锚仍为商户 org。

#### 2.2 `backend/handlers/merchant_member_3149_test.go`（新，仅走 HTTP，复用 #3136 助手）

统一写法：每个观测值先 `t.Logf("#3149 <TOKEN>=<int>", v)`（`tok3149` 助手，签名同 `tok3136`），再做 `require`/`assert`——红样运行靠日志取值。

**用例 A：`TestMerchantAddMemberConflictCacheRestore3149`（C1 红→绿）**

| 项 | 精确夹具 |
|----|----------|
| IAM stub | `newIAM3136(t, allBindsOK3136, services.User{ID: iamSub, Username: "qa-3149-existing", Name: "IAM-3149-真名", Email: "iam-3149@example.test", Phone: "", Status: "active"})` |
| 商户 | `models.Merchant{ID: merchantID, Code: testfixtures.UniqueCode("M"), TenantID: shared, OrgID: orgA, Name: "QA-3149", Address: "x", ContactName: "c", ContactPhone: "1", Status: "active", AdminUID: merchant3136NilUUID}`（`shared != orgA`，即新商户形态） |
| 本地陈旧行 | `models.User{ID: iamSub, IAMSub: iamSub, TenantID: orgA, OrgID: orgA, Username: "qa-3149-existing", Name: "旧名字", Email: "stale-3149@example.test", Phone: "", Status: "pending", Role: "staff", Roles: []string{"staff"}, DeletedAt: &deletedAt}`（`deletedAt = time.Now().Add(-time.Hour)`，写锚 = 商户 org） |
| actor | `testutil.TestActor{TenantID: shared, OrgID: nsOrg, UserID: uuid.NewString(), Role: "NAMESPACE_ADMIN", SysPerm: -1}` |
| 请求 | `addMember3136(t, actor, merchantID, `{"new_users":[{"username":"qa-3149-new-login","name":"新成员","email":"iam-3149@example.test","phone":"13900003149","auto_generate":true,"role":"merchant_staff"}]}`)`（**用户名不同、email 相同** → 预检走 email 命中 → `Conflict=true`） |
| 断言源 | 读 DB 真值：`db.Where("id = ?", iamSub).First(&after)`、`memberCount3136` |

token（runner 侧红样加 `RED_`、绿样加 `GREEN_` 前缀）：`ADD_STATUS`、`ADD_CODE`、`MEMBERS`、`USER_STATUS_ACTIVE`、`USER_DELETED_NULL`、`USER_NAME_OK`（`after.Name == "IAM-3149-真名"`）、`USER_EMAIL_OK`（`after.Email == "iam-3149@example.test"`）、`USER_PHONE_OK`（`after.Phone == "13900003149"`）。

期望：修前 `USER_*` 全为 0（0 行命中）；修后 `ADD_STATUS=201`、`ADD_CODE=20100`、`MEMBERS=1`、`USER_STATUS_ACTIVE=1`、`USER_DELETED_NULL=1`、`USER_NAME_OK=1`、`USER_EMAIL_OK=1`、`USER_PHONE_OK=1`。

**用例 B：`TestMerchantAddMemberConflictNoBleed3149`（负例守卫）**

同一夹具，追加一行**同 tenant、另一 org 域**的诱饵用户：

| 项 | 精确夹具 |
|----|----------|
| 诱饵行 | `models.User{ID: decoyID, IAMSub: decoyID, TenantID: shared, OrgID: nsOrg, Username: "qa-3149-decoy", Name: "别动我", Email: "decoy-3149@example.test", Status: "active", Role: "staff", Roles: []string{"staff"}}` |
| 请求 | 同上（只命中 `iamSub` 那一行） |

token：`ADD_STATUS`、`MEMBERS`、`USER_ROWS`（`Model(&models.User{}).Where("iam_sub = ?", iamSub).Count()` = 1，不得重复建行）、`IAM_CREATE_CALLS`（`stub.createCount()` = 0，不得走创建）、`DECOY_NAME_UNCHANGED`、`DECOY_STATUS_UNCHANGED`、`ANCHOR_UNCHANGED`（刷新后 `iamSub` 行仍 `tenant_id = orgA && org_id = orgA`，不得改锚）。

#### 2.3 `scripts/verify-3149.sh`（新，`source scripts/verify-lib.sh`）

结构照 `scripts/verify-3136.sh`（`FIX_REF` = 最新 `fix(issue-3149)`；`PRE_REF` = 首个 `fix(issue-3149)` 的父提交；重命令经 `scripts/heavy-run.sh --scope host`；一次性测试库由 env 提供，默认 `127.0.0.1:15433 / tuneloop_test_3149`，不可达时 `go test` 非 0，禁 skip）。差异点：

- token 前缀 `#3149`（`pick` 助手 greps `#3149 NAME=`）；
- `r1` 红样 `-overlay` 只把 `backend/handlers/merchant_member.go` 换回 `${PRE_REF}`，跑 `^TestMerchantAddMemberConflictCacheRestore3149$`；红样允许 `go test` 非 0，但必须取到旧行为 token；
- `r2` 绿样跑 `^TestMerchantAddMemberConflictNoBleed3149$`；
- `r3` 跑 `cd backend && go build ./...`、`cd backend && go test ./... -run '^$' -count=1`（编译冒烟）、邻居 6 例 `-run '^(TestMerchantAddMemberAnchor3136|TestMerchantAddMemberRetry3136|TestMerchantAddMemberResumeScope3136|TestMerchantAddMemberFailure3136|TestMerchantMembers_AddAnchoredToMerchantOrg_2274|TestMerchantAddMemberCrossTenantBlocked_2428)$'`，并统计结构闸 `RESTORE_TENANT_FILTERS`（`backend/handlers/merchant_member.go` 中 `existingLocal.ID, tenantID` 命中行数，期望 0）；
- 每个模式只写自己的 artifact；产物 = 首行 provenance + token 行，末行由 `verify_lib_finish 3149` 对账决定；
- artifact 内**不得**出现裸 `go test` 行（P20），日志只保留 `--- PASS/FAIL`/`ok` 摘要行。

### 既有断言影响（翻转清单）

| 文件:行 / 用例 | 旧期望 | 新期望 | 理由 |
|----------------|--------|--------|------|
| — | — | — | **无翻转**：本单不改任何既有断言的期望值（`grep -n 'Conflict: true' backend/**/*_test.go` 无命中，Conflict 分支此前无覆盖）。 |

逐条核对（`/work` 必须复跑并写入 Work Summary）：

- `TestMerchantAddMemberAnchor3136` / `TestMerchantAddMemberRetry3136` / `TestMerchantAddMemberResumeScope3136` / `TestMerchantAddMemberFailure3136`：全部走新建 / 续做 / 失败分支，**不经过**本单修改的 `userResult.Conflict` 分支 → **保持**。
- `TestMerchantMembers_AddAnchoredToMerchantOrg_2274` / `TestMerchantAddMemberCrossTenantBlocked_2428`：写锚与跨租户闸门口径未改 → **保持**。
- 结构闸 `RESTORE_TENANT_FILTERS` 只统计本单被改的那一处谓词；`RemoveMember`（`:790`）保留锚过滤，不纳入统计（避免把「正确锚」误判为「同类缺陷」）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 Conflict 分支恢复写只按主键（C1 红→绿） | `backend/handlers/merchant_member.go`、`backend/handlers/merchant_member_3149_test.go` | `POST /api/admin/merchants/:id/members`（`new_users`，显式作用域路由） | 商户 `org_id(orgA) != tenant_id(shared)`；本地 `users` 行写锚 = orgA、`status=pending`、`deleted_at` 非空；请求 email 命中 IAM 既有账号（用户名不同）→ Conflict 分支 | 后端 | 修前：`201/20100` 但 5 个缓存字段全不变（0 行命中，静默）；修后：`201/20100` + `members=1` + `users.status='active'`、`deleted_at IS NULL`、`name`/`email` 取 IAM 真值、`phone` 由空补为请求值 | `bash scripts/verify-3149.sh r1` → `docs/evidence/3149/R1-conflict-cache-restore.txt` |
| R2 刷新不扩散、不重复建行、不改写锚（负例守卫） | `backend/handlers/merchant_member_3149_test.go` | 同上（同一请求，DB 内多一行同 tenant 诱饵用户） | 同 R1 + 诱饵行 `{tenant_id: shared, org_id: nsOrg, name: 别动我}` | 后端 | `201/20100`、`members=1`、`iam_sub` 行数 = 1（不重复建行）、IAM 侧「创建账号」调用 = 0（上游 IAM 建号端点，不在本仓注册表）、诱饵行 `name`/`status` 不变、目标行 `tenant_id`/`org_id` 仍为 orgA | `bash scripts/verify-3149.sh r2` → `docs/evidence/3149/R2-no-bleed.txt` |
| R3 编译 + 邻居回归 + 结构闸（恢复谓词不得含 tenant 过滤） | `backend/handlers/merchant_member.go`、`scripts/verify-3149.sh` | 静态源码 + 编译/测试 | 全量编译冒烟；#3136 的 4 例 + #2274/#2428 各 1 例；恢复谓词结构 | 后端 | `go build ./...` 与编译冒烟 exit 0；邻居 6 例全绿；`backend/handlers/merchant_member.go` 中 `existingLocal.ID, tenantID` 命中 0 行 | `bash scripts/verify-3149.sh r3` → `docs/evidence/3149/R3-build-neighbors.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 一次性测试库 + mock IAM（`newIAM3136`，账号 `{id: iamSub, username: qa-3149-existing, name: IAM-3149-真名, email: iam-3149@example.test, phone: "", status: active}`）；商户 `{tenant_id: shared, org_id: orgA, admin_uid: nil-uuid}`；本地 `users` 行 `{id/iam_sub: iamSub, tenant_id: orgA, org_id: orgA, name: 旧名字, email: stale-3149@example.test, phone: "", status: pending, deleted_at: now-1h}`；actor `{tid: shared, oid: nsOrg, role: NAMESPACE_ADMIN, sys_perm: -1}`；body `new_users[{username: qa-3149-new-login, email: iam-3149@example.test, phone: 13900003149, auto_generate: true, role: merchant_staff}]` | `MerchantMemberHandler.AddMember`（真实 gin handler + `ExplicitTenantScope` 路由 + 一次性测试库） | `docs/evidence/3149/R1-conflict-cache-restore.txt` | 首行 provenance；`RED_ADD_STATUS=201`、`RED_USER_STATUS_ACTIVE=0`、`RED_USER_DELETED_NULL=0`、`RED_USER_NAME_OK=0`、`RED_USER_EMAIL_OK=0`、`RED_USER_PHONE_OK=0`；`GREEN_ADD_STATUS=201`、`GREEN_ADD_CODE=20100`、`GREEN_MEMBERS=1`、`GREEN_USER_STATUS_ACTIVE=1`、`GREEN_USER_DELETED_NULL=1`、`GREEN_USER_NAME_OK=1`、`GREEN_USER_EMAIL_OK=1`、`GREEN_USER_PHONE_OK=1`；`R1_OK=1`；末行 `RESULT: PASS` | 修前（`-overlay` 换回 `PRE_REF`）若也刷新了缓存 → `RED_USER_STATUS_ACTIVE` 取 1，`R1_OK` 记 0；谓词只换成 `anchor` 但漏了改名/改邮箱 → `GREEN_USER_NAME_OK`/`GREEN_USER_EMAIL_OK` 取 0；`updates` 丢 `deleted_at`/`status` → 对应 token 取 0；红样未生效（`-overlay` 未换文件）→ `RED_USER_STATUS_ACTIVE` 取 1 |
| R2 | 同 R1 夹具 + 诱饵行 `{id/iam_sub: decoyID, tenant_id: shared, org_id: nsOrg, username: qa-3149-decoy, name: 别动我, status: active}` | 同上 | `docs/evidence/3149/R2-no-bleed.txt` | 首行 provenance；`ADD_STATUS=201`、`MEMBERS=1`、`USER_ROWS=1`、`IAM_CREATE_CALLS=0`、`DECOY_NAME_UNCHANGED=1`、`DECOY_STATUS_UNCHANGED=1`、`ANCHOR_UNCHANGED=1`；`R2_OK=1`；末行 `RESULT: PASS` | 恢复写改成「按 tenant 批量更新」→ `DECOY_NAME_UNCHANGED`/`DECOY_STATUS_UNCHANGED` 取 0；预检失效导致走创建分支 → `IAM_CREATE_CALLS` 取 1、`USER_ROWS` 可能 >1；顺手改写行锚 → `ANCHOR_UNCHANGED` 取 0；重复插成员 → `MEMBERS` 取 2 |
| R3 | 工作树（fix commit）；`backend/handlers/merchant_member.go` 的恢复谓词源码；邻居 6 个顶层用例 | `cd backend` 构建/测试 + 源码结构统计 | `docs/evidence/3149/R3-build-neighbors.txt` | 首行 provenance；`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`、`RESTORE_TENANT_FILTERS=0`；`R3_OK=1`；末行 `RESULT: PASS` | 修成「保留 tenant 过滤只加 anchor」→ `RESTORE_TENANT_FILTERS` 取 1；基线早于 `6a3bc13ae`（缺 #3136 助手/修复）→ 编译或邻居失败，`BUILD_EXIT`/`NEIGHBOR_PASS` 判红；把 `RemoveMember` 的锚过滤误删 → 邻居 `TestMerchantMembers_*` 转红 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3149/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 红/绿运行摘要行（`# ` 注释）→ 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **row count**：3 份产物；token 数 R1=15、R2=8、R3=6，与合同行逐字对齐。
- **ID set**：`users.status`/`deleted_at`/`name`/`email`/`phone`/`tenant_id`/`org_id`、`users` 行数、`merchant_members` 行数一律从一次性测试库直接读，不用响应体自证；`IAM_CREATE_CALLS` 取 mock 的「创建账号」请求计数（上游 IAM 端点，不在本仓注册表）。
- **derived values**：`RESTORE_TENANT_FILTERS` 由 `grep -c 'existingLocal.ID, tenantID' backend/handlers/merchant_member.go` 得出，不由响应推断。
- **negative**：见上表 negative 列（R1 四条、R2 四条、R3 三条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3149.sh r1` | `docs/evidence/3149/R1-conflict-cache-restore.txt` | exit 0；首行 provenance；含 `RED_ADD_STATUS=201`、`RED_USER_STATUS_ACTIVE=0`、`RED_USER_DELETED_NULL=0`、`RED_USER_NAME_OK=0`、`RED_USER_EMAIL_OK=0`、`RED_USER_PHONE_OK=0`、`GREEN_ADD_STATUS=201`、`GREEN_ADD_CODE=20100`、`GREEN_MEMBERS=1`、`GREEN_USER_STATUS_ACTIVE=1`、`GREEN_USER_DELETED_NULL=1`、`GREEN_USER_NAME_OK=1`、`GREEN_USER_EMAIL_OK=1`、`GREEN_USER_PHONE_OK=1`、`R1_OK=1`；末行 `RESULT: PASS` | 15 个 token 全为期望值且 `R1_OK` 为 1 | 红样也刷新了缓存（USER_STATUS_ACTIVE 取 1）或绿样仍 0 行（USER_STATUS_ACTIVE 取 0）→ `R1_OK` 取 0；姓名/邮箱未取 IAM 真值（USER_NAME_OK 或 USER_EMAIL_OK 取 0）→ `R1_OK` 取 0 | dev |
| R2 | `bash scripts/verify-3149.sh r2` | `docs/evidence/3149/R2-no-bleed.txt` | exit 0；首行 provenance；含 `ADD_STATUS=201`、`MEMBERS=1`、`USER_ROWS=1`、`IAM_CREATE_CALLS=0`、`DECOY_NAME_UNCHANGED=1`、`DECOY_STATUS_UNCHANGED=1`、`ANCHOR_UNCHANGED=1`、`R2_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R2_OK` 为 1 | 诱饵行被一并更新（DECOY_NAME_UNCHANGED 或 DECOY_STATUS_UNCHANGED 取 0）→ `R2_OK` 取 0；走创建分支（IAM_CREATE_CALLS 取 1）或重复建行（USER_ROWS 取 2）→ `R2_OK` 取 0；写锚被改写（ANCHOR_UNCHANGED 取 0）→ `R2_OK` 取 0 | dev |
| R3 | `bash scripts/verify-3149.sh r3` | `docs/evidence/3149/R3-build-neighbors.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_TOTAL=6`、`NEIGHBOR_PASS=6`、`RESTORE_TENANT_FILTERS=0`、`R3_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值且 `R3_OK` 为 1 | 恢复谓词仍带 tenant 过滤（RESTORE_TENANT_FILTERS 取 1）→ `R3_OK` 取 0；编译失败（BUILD_EXIT 或 COMPILE_SMOKE_EXIT 非 0）→ `R3_OK` 取 0；邻居任一转红（NEIGHBOR_PASS 小于 6）→ `R3_OK` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 gin handler + 一次性测试库；`-overlay` 修前红样与修后绿样跑**同一用例** |
| R2 | runtime | 同入口的负例/扩散守卫；DB 真值 + mock 调用计数为断言源 |
| R3 | runtime+build+static | `go build ./...` + 编译冒烟 + 邻居 6 例 + 谓词结构统计 |

### Files（变更文件清单）

- `backend/handlers/merchant_member.go`
- `backend/handlers/merchant_member_3149_test.go`
- `scripts/verify-3149.sh`
- `docs/evidence/3149/plan.md`
- `docs/evidence/3149/claim-base.json`
- `docs/evidence/3149/R1-conflict-cache-restore.txt`
- `docs/evidence/3149/R2-no-bleed.txt`
- `docs/evidence/3149/R3-build-neighbors.txt`
- `docs/evidence/3149/evidence.json`
- `docs/evidence/3149/pre-ready-3149.json`

### Workload

- Size: S
- Basis: 1 个生产 handler 的 1 处谓词（+1 行 WARN）+ 1 个新测试文件（2 例，复用 #3136 助手）+ 1 个新证据 runner + 3 条证据行；无 migration、无前端、无跨仓依赖
- Confidence: high（根因按 `file:line` 定位，且有 #3136 同位置修复作为已验证模板；夹具助手已存在于同一 package）
- Checks（selector 输出）：`light-heavy`、`verification-matrix`、`plan-completeness`、`contract-check`、`external-api-check`；`WARN:CHECK_UNKNOWN_TAG` = `followup:acceptance`、`backend`（流水线/领域标签，非 check 模块）；`WARN:CHECK_CAP` 丢弃项按内联最小步骤处理（本单无 UI、无迁移、无 session/.rpt、无结构性契约变更，故未使用 `reachability` / `db-migration-check` / `e2e-replay-assertion` / `frontend-diag`，对应判断按 §1 与 §2.1 内联完成）

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 恢复写谓词 = **只按主键** `Where("id = ?", existingLocal.ID)`（`target_semantics`，与 #3136 续做分支同口径）；现状「`id + tenant_id = JWT tenant`」记作 `historical_baseline` | Architect（Owner 可改判） | 本计划接受即锁定 | 改成 `id AND (tenant_id = tid OR tenant_id = anchor)` 会把「锚集合」概念引入一条写入路径，且第三次换锚点时同样静默失效；放宽成「按 tenant 批量更新」会让同 tenant 其他商户缓存行被覆盖 → R2 判红 |
| D2 本地行定位键不变：`iam_sub = userResult.UserID`（IAM 账号 id），更新只改 `name/email/phone(空时)/status/deleted_at`，**不**改 `tenant_id`/`org_id`/`role`/`roles`/`username` | Architect | 本计划接受即锁定 | 顺带改锚会与 #2274 写锚口径和 `TestMerchantMembers_AddAnchoredToMerchantOrg_2274` 冲突，且需回填存量行；改 `role`/`roles` 会绕过 #2626 的派生唯一口径 |
| D3 `RowsAffected == 0` 只打 WARN，**不**改响应语义、不设合同 token | Architect | 本计划接受即锁定 | 该分支只能由「First 与 Updates 之间并发硬删」触发，无法构造确定性夹具；若要求断言，必须先有可注入的失败钩子（另立）。把 0 行改成 500 会让「IAM 已绑定、本地只是缓存」的请求失败，违背 #3136 D3 的半态纪律 |
| D4 `err != nil` 保持 log-and-continue（不上抛 5xx） | Architect | 本计划接受即锁定 | 该路径在 IAM 绑定之前发生但请求仍会继续绑定成员；改成硬失败会让「成员已加、缓存失败」变成「成员没加」，语义反转（另立 Issue 才可改） |
| D5 不改 `docs/spec/api/api.md`（对外契约零变化） | Architect | 本计划接受即锁定 | 若在 api.md 里补「缓存刷新按主键」属内部实现细节，会触发 P7「契约三向核对」并扩大 Files；对外可见行为（状态码/字段/文案）无一变化 |
| D6 `user_staff.go:1129`（网点迁移 `users.org_id` 更新带 tenant 过滤）不在本单 | Architect | 本计划接受即锁定 | 该路径的可见性判定（`loadVisibleStaffUser` → `personnelUserVisible`）先用 membership/tenant 口径筛行，未证明能取到「锚 ≠ tid」的行；需 heavy 侧 Probe 才能定性，先另立评估，不在本单猜修 |
| D7 全量回归不在本单行级执行（#2651） | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D8 实施基线必须是 `origin/develop` ≥ `6a3bc13ae`（含 #3136 合并） | Architect | worktree 创建时的 base 校验（`git merge-base --is-ancestor 6a3bc13ae HEAD`） | 基线更旧 → 被测代码、`merchantResumeScopeAllowed`、`merchant_member_3136_test.go` 助手全部缺失，R3 邻居与 R1 夹具必然失败；不得在本单重写助手 |

## Out of Scope

- **`users.tenant_id` 写锚重构与存量回填**（把 org 锚统一改回 tenant 锚）：DDL 级回填 + 多处读取面核查，另立。
- **`userResult.Conflict` 的 `err != nil`（本地行不存在）创建分支**：仍按 `TenantID/OrgID: merchantAnchor` 建镜像行，`Create` 失败只记日志；多商户共享同一 IAM 账号时的重复建行属另一设计问题，另立。
- **`user_staff.go:1129` 网点迁移的 `users.org_id` 更新**（携带 `tenant_id = tid` 过滤）：**未证明**同类缺陷（可见性判定可能已保证行锚一致），需 heavy 侧 Probe 定性后另立；本单不做「顺手加固」。
- **`RemoveMember` 的本地软删（`merchant_member.go:790`）**：过滤键 `anchor` = 写锚，非同类缺陷。
- **前端（`frontend-pc`）改动**：本单不改任何响应形状/状态码，前端无感。
- **IAM（beaconiam）侧改动**：`scanUserConflicts` / `CreateOrGetUser` 行为不变。
- **`docs/spec/api/api.md`**：对外契约零变化（D5），不新增/修改条目；因此也不需要 Issue 正文的 `## Core Update` 章节。
- **不翻转任何既有断言**（见「既有断言影响」表）。

## 依赖

无

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3149 --summary-file tmp/pre-ready-3149-summary.md --changed-files tmp/pre-ready-3149-changed.txt --evidence-file docs/evidence/3149/evidence.json --report docs/evidence/3149/pre-ready-3149.json`
- 受影响命令（P4）：`bash scripts/verify-3149.sh r1`、`bash scripts/verify-3149.sh r2`、`bash scripts/verify-3149.sh r3`（本单三条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 管理员用已存在 email/phone 加成员，返回 201 但该成员本地缓存仍是旧姓名/旧邮箱/`pending`/已软删 | 商户 `org_id != tenant_id`，请求 email 命中 IAM 既有账号 | 恢复写叠了 `tenant_id = <JWT tenant>` 过滤，而本地行写锚是商户 org → 0 行且 `err == nil` | 无任何用例覆盖 `userResult.Conflict` 分支（`grep -n 'Conflict: true' backend/**/*_test.go` 无命中） | 同函数的 `UsernameConflictError` 续做分支（#3136 已修） | handler 写条件 | 修前 `USER_STATUS_ACTIVE=0`/`USER_DELETED_NULL=0`；修后全为 1 | 夹具必须让 `merchants.tenant_id != merchants.org_id` 且本地行为 org 锚，否则过滤恒命中、缺陷被掩盖 |
| 同类缺陷在第 2 条恢复写上复现 | 只修了 #3136 点名的分支 | 同一函数内两条恢复写各写一份谓词 | #3136 的用例只断言续做分支的 `RESUME_USER_ACTIVE` | `merchant_member.go:790`（RemoveMember 软删，锚过滤，非同类） | handler 写条件 | R1 红→绿 | 结构闸 `RESTORE_TENANT_FILTERS=0` 常驻 R3，防止回退 |
| 静默失败（无日志、无告警） | `Updates` 命中 0 行不报错 | 只判 `err != nil` | 无 RowsAffected 断言 | 全仓其余 `Updates` 调用 | handler 可观测性 | 修后 0 行路径打 WARN；合同不设 token（D3） | 谓词与定位键同源（主键）后不再有「必然 0 行」的写法 |
| 修「漏刷新」时顺手污染别人的缓存 | 把谓词放宽成「按 tenant 批量更新」 | 弱谓词 | 无「同 tenant 另一用户」负例 | 任意按 tenant 批量写 `users` 的地方 | handler 写条件 | `DECOY_NAME_UNCHANGED=1` / `DECOY_STATUS_UNCHANGED=1` 恒断言 | 负例诱饵行常驻 R2 |
| 重复建行 / 二次创建 IAM 账号 | Conflict 分支被误判成「无冲突」 | 预检 email 匹配失败 | 无 `IAM_CREATE_CALLS` 断言 | `CreateOrGetUser` 其它调用点 | 预检（未改）/ 断言 | `IAM_CREATE_CALLS=0`、`USER_ROWS=1` | R2 断言 mock 计数而非响应体 |
| 写锚被顺手改写 | 改 `tenant_id`/`org_id` | 误把「刷新缓存」当「迁移归属」 | #2274 用例只覆盖新建写锚 | #2274 相关读写 | handler 写字段 | `ANCHOR_UNCHANGED=1` | 断言刷新前后 `tenant_id`/`org_id` 逐字不变 |
| 旧断言被悄悄放宽（把 `status` 断言删掉换绿） | 红样失败时改断言而非改实现 | 验收纪律 | — | — | 流程 | 红样必须先取到「旧行为」token 再判绿 | R1 的 `RED_*` 六个 token 与 `GREEN_*` 成对，删任一断言 → 合同 `MISS`/`R1_OK=0` |
| 基线错位（缺 #3136）导致假绿/假红 | worktree 从旧 base 切出 | 未固定 claim base | — | 其它 follow-up 单 | 流程 | R3 邻居含 #3136 四例，基线错位直接红 | Decision Lock D8 + `worktree` base 校验 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3149/R1-conflict-cache-restore.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3149/R2-no-bleed.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3149/R3-build-neighbors.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*

