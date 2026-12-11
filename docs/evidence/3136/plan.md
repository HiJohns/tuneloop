## Accepted Plan (Rev 1)

Issue: #3136 — [Bug] 创建商户后添加新管理员必 409（新用户 tenant_id 锚商户 org 被跨租户校验误判）；重试 201 但未加成员
Checks-Index: v1

### 0. 结论与范围

预生产实测（1.0.111 / ab4b85642）的两段现象其实是**四个互锁缺陷**，本单一次收口：

| 编号 | 缺陷 | 位置（claim base `db9583d6c`） |
|------|------|-------------------------------|
| RC1 | 跨租户闸门把「同一请求刚创建的自家人」判成跨商户 → 首次必 `409/40911` | `backend/handlers/merchant_member.go:374-383` |
| RC2 | `CreateOrGetUser` 冲突预检只读 IAM 用户列表**第一页**（IAM 默认 `page_size=20`），第 21 个之后的账号永远扫不到 → 重试落到 `POST` → `/api/v1/users` 吃 IAM `409 {"error":"username already exists"}`，再被当成裸 error 塞进 `bind_errors` | `backend/services/iam_client.go:811-893`、`:900-910`、`:936-969` |
| RC3 | `directly_added` 为空 + `bind_errors` 非空仍返回 `201/20100` → 静默部分成功（红线） | `backend/handlers/merchant_member.go:458-487` |
| RC4 | 「已是本商户成员」在两条入口（`user_ids` / `new_users`）都不是幂等成功：前者 `400/40001`，后者 `409/40901` | `backend/handlers/merchant_member.go:202-247`、`:366-372` |

根因解释（RC1 为什么必现）：商户直属成员的本地缓存写锚是**商户 org**（`TenantID: merchantAnchor`，`merchant_member.go:258`/`:318`，源自 #2274），而闸门用 `targetUser.TenantID != tenantID`（JWT `tid` = 共享 tenant）比较；新商户 `org_id != tenant_id` → 刚建出来的用户立刻被自己人的闸门拦下。路由挂了 `middleware.ExplicitTenantScope()`（`backend/main.go:535`），`users` 查询没有自动 tenant 过滤，所以闸门确实能看到该行并返回 409。

本单交付：

1. 可信归属谓词 `merchantMemberScopeAllowed`（锚点集合 = JWT tenant / `merchants.tenant_id` / `merchants.org_id`），替换单值比较（RC1）；
2. IAM 用户列表分页读取 `ListAllUsers()` + 创建 409 的类型化冲突解析（RC2）；
3. 同商户范围的用户名冲突 → **幂等**（已是成员）或**续做**（本地有行、未建成员）而不是 409（RC4）；
4. 全部失败 → `502/50000` + 固定中文，部分成功保留 `201 + bind_errors`（RC3）；
5. `docs/spec/api/api.md` §12.3.5.2 补齐响应/失败/幂等契约（Core Update）；
6. 新增回归测试 `backend/handlers/merchant_member_3136_test.go` + 证据 runner `scripts/verify-3136.sh`（含 `-overlay` 修前红样）。

**不做**：网点 / 中转网点成员路径的同类缺陷（`site_member.go` / `transit_site_admin.go`，已另立 #3139）；`users.tenant_id` 写锚重构与存量回填；零/空 tenant 归属判定；前端改动。

### 1. Input Truth & Tool Preflight

| 项 | 事实（analyze 阶段实测） | 复现命令 / 依据 |
|----|--------------------------|-----------------|
| 闸门现状 | `targetUser.TenantID != tenantID` 单值比较，`errcode 40911` + `data.need_invite` | `sed -n '374,383p' backend/handlers/merchant_member.go` |
| 写锚现状 | 新建本地用户写 `TenantID: merchantAnchor`（= `merchants.org_id`）；`merchant_members.tenant_id` 同为 org | `sed -n '255,266p;315,329p;435,440p' backend/handlers/merchant_member.go` |
| 路由作用域 | `POST /api/admin/merchants/:id/members` 带 `middleware.ExplicitTenantScope()`（关闭自动 tenant 过滤） | `grep -n 'admin/merchants/:id/members' backend/main.go` → `:535` |
| IAM 列表默认分页 | 上游 `GET` → `/api/v1/users` 默认 `page=1&page_size=20`；本仓 §列表注释已确认会漏检 | `~/beaconiam/internal/handler/user_handler.go:68-83`；`backend/services/iam_client.go:1053-1055` |
| 预检失败形态 | 单页 `ListUsers()` 未命中 → `POST` → `/api/v1/users` 返回 409 且 body 无 `id` → `fmt.Errorf("user already exists: %s")`（非类型化） | `backend/services/iam_client.go:895-910` |
| 静默部分成功 | `directlyAdded==0 && bindErrors>0` 落到 `201/20100` + `data.bind_errors` | `sed -n '458,487p' backend/handlers/merchant_member.go` |
| 成员已存在 | `count>0 → continue`，全空后 `400/40001 "No valid users to add"`；`new_users` 冲突走 `40901` | `sed -n '366,372p;202,247p' backend/handlers/merchant_member.go` |
| admin_uid 语义 | 所有权指针只在创建商户（`merchant.go:395`）与转让（`merchant_member.go:961-970`）写入；AddMember 不写；`00000000-...`/空 = 未锚定 | `grep -n 'AdminUID\|admin_uid' backend/handlers/merchant_member.go backend/handlers/merchant.go` |
| 转让前置 | 目标必须已是本商户 active 成员（transfers 先查 `merchant_members`） | `backend/handlers/merchant_member.go:904-924` |
| 端点注册表 | `POST /api/admin/merchants/:id/members` 已注册（本单所有引用按注册表写法） | `bash scripts/api-endpoint-check.sh --check tmp/ep2.txt` → `OK=3 UNKNOWN=0` |
| 既有断言（保持，不翻转） | `TestMerchantMembers_AddAnchoredToMerchantOrg_2274`（写锚 = org）、`TestMerchantMembers_ListAnchoredToMerchantOrg_2274`、`TestMerchantAddMemberCrossTenantBlocked_2428`、`TestSiteAddMemberCrossTenantBlocked_2428` | `grep -rn 'TestMerchantAddMemberCrossTenantBlocked_2428\|TestMerchantMembers_AddAnchoredToMerchantOrg_2274' backend/handlers` |
| 夹具 | `testfixtures.SetupTestDB`、`SeedTenantFK`、`SeedUserFK`、`testutil.TestActor.InjectContext` 均可用 | `backend/handlers/merchant_members_anchor_2274_test.go:20-40`、`backend/handlers/user_check_conflict_2428_test.go:112-135` |
| 工具盲区 | `-overlay` 只替换声明过的文件（r1 只换 `merchant_member.go` 回 `FIX_REF^`）；mock IAM 不覆盖 IAM 真实分页上限（100 vs 20），故 r2 用「page_size=100 + 250 条 + 目标在第 2 页」自造分页压力 | 本计划 §2.7 |

**Source of truth 优先级**：`docs/spec/api/api.md` §12.3.5（所有权/成员契约）+ `#2546`（OWNER 只能转让）> handler 实现 > 既有测试。三源当前在「全部失败仍 201」「跨租户锚点」两处**不一致**，本单按 §12.3.5 的目标口径收敛。

**冲突处理**：任何一源在 `/work` 阶段与计划矛盾（例如既有 40901 用例被改坏、`go test` 现有用例因本改动转红）→ 按 `expiration_router` 口径写 `root_cause: plan_gap` + `plan_delta:` 走 `accepted + needMore`，不得就地改断言或放宽矩阵。

### 2. 变更点与实现

#### 2.1 `backend/handlers/merchant_member.go` — 可信归属谓词（RC1）

在 `hasMerchantAccess`（`:1049`）附近新增：

```go
// #3136: 商户直属成员的本地缓存写锚是商户 org（#2274），而闸门比较的是 JWT
// tenant；新商户 org_id != tenant_id 时，同一请求刚建出来的用户会被自己的闸门
// 判成「跨商户」。可信集合 = {JWT tenant, merchants.tenant_id, merchants.org_id}。
func merchantMemberScopeAllowed(u models.User, merchant models.Merchant, tenantID string) bool
```

`merchant_member.go:376` 的判定改为：

```go
if err := db.Where("id = ? AND deleted_at IS NULL", userID).First(&targetUser).Error; err == nil &&
    !merchantMemberScopeAllowed(targetUser, merchant, tenantID) {
```

- 真正跨商户（`users.tenant_id` = 另一商户 org / 另一 tenant）仍 `409/40911 + data.need_invite`，响应逐字不变。
- 零/空 tenant 用户仍按现有语义拦截（不在本单放宽）。

#### 2.2 `backend/services/iam_client.go` — 分页预检 + 409 类型化（RC2）

1. 新增 `ListAllUsers() ([]User, error)`：`GET` → `/api/v1/users?page_size=100&page=%d`，循环至短页（以**服务端返回的 `page_size`** 为准，上限 100 页 × 100 条）；非 200 → `*IAMClientHTTPError`（`services.ClassifyIAMFailure` 可分流）；响应同时接受 `{users|data}` 与裸数组（既有 mock 形态）。
2. `CreateOrGetUser` 的冲突预检改用它；把现有扫描逻辑抽成 `scanUserConflicts(all []User, req *CreateUserRequest) *CreateUserResult`（返回 `Conflict` 结果或 `*UsernameConflictError`），供「预检」与「409 重解析」共用，禁止两份实现。
3. `POST` → `/api/v1/users` 返回 409 时：先按 body 解析既有用户（既有行为）；解析不到 → 用 `scanUserConflicts` 重扫一遍；仍无 → 返回 `*UsernameConflictError{Username, Email, Phone}`（`UserID` 为空），不再以裸 `fmt.Errorf("user already exists: …")` 上抛。
4. 列表读取失败仍沿用「继续创建」，但只打一条显式 WARN（`[IAMClient] CreateOrGetUser: ListAllUsers failed, falling back to create: …`），且 409 分支必须重解析后才能上抛类型化错误。

#### 2.3 `backend/handlers/merchant_member.go` — 同商户范围：幂等 / 续做（RC4）

`UsernameConflictError` 分支（`:202-247`）改为：

1. `conflictErr.UserID != ""` 时按 `id = ? OR iam_sub = ?` 查本地 `users`（路由已是显式作用域，不受自动 tenant 过滤影响）；
2. 命中且 `merchantMemberScopeAllowed(local, merchant, tenantID)` → **续做**：刷新本地缓存（`status=active`、`deleted_at=NULL`；`email`/`name` 仅在本地为空时用 `conflictErr` 回填），写库条件改为 `Where("id = ?", local.ID)`（**不带** `tenant_id = JWT tenant`，否则 org 锚用户的恢复永远 0 行），然后把 `{"user_id": local.ID, "role": <nu.Role 或默认>}` 追加进 `usersToProcess` 并 `continue`；
3. `conflictErr.UserID == ""` → `409/40900` + 固定中文「该登录名已被占用，请换一个登录名」（不泄漏上游英文）；
4. 其余（命中但在别的商户范围 / 本地无行）→ 保持既有 `409/40901` + `data.conflicts`（`same_merchant`、masked 字段逐字不变）。

#### 2.4 `backend/handlers/merchant_member.go` — 已是成员 = 幂等成功（RC4）

`:366-372` 的 `count>0 → continue` 改为读取既有成员行并计入结果：

```go
directlyAdded = append(directlyAdded, gin.H{
    "user_id": userID, "role": existing.Role, "already_member": true,
})
```

这样 `user_ids`（`bindExistingUser` 重复点击）与 `new_users`（原样重试）都返回 `201/20100`，不重复插入、不调 IAM 写入。

#### 2.5 `backend/handlers/merchant_member.go` — 全部失败不得 2xx（RC3）

`:458-464` 扩展为：

```go
if len(directlyAdded) == 0 {
    if len(bindErrors) > 0 {
        log.Printf("[MerchantAddMember] all bind failed merchant=%s errors=%d", merchantID, len(bindErrors))
        c.JSON(http.StatusBadGateway, gin.H{
            "code": 50000, "message": "添加成员失败：身份服务暂时不可用，请稍后重试",
        })
        return
    }
    c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "No valid users to add"})
    return
}
```

`bind_errors` 仍只在**部分成功**（`201 + bind_errors`）时下发；上游原文只进日志（#2887/#2729 口径）。

#### 2.6 `docs/spec/api/api.md` — §12.3.5.2 契约补全（Core Update）

在 §12.3.5.2「添加商户成员」补：响应 `data` 字段（`merchant_id`、`directly_added[]`（含 `already_member`）、`bind_errors?`、`initial_passwords?`、`role_errors?`、`deferred_roles?`）；失败语义（全失败 `502/50000` + 固定中文；部分成功 `201 + bind_errors`）；幂等（重复提交同 identifier / 已是成员 → `201/20100` + `already_member=true`，不重复建成员）；冲突（其它账户占用登录名 → `409/40901`；无法解析 → `409/40900` + 中文）；跨商户（`409/40911` + `need_invite`，判定 = 锚点集合）。所有权指针口径不变（`admin_uid` 只能经转让/编辑商户变更）。

#### 2.7 测试与证据 runner

`backend/handlers/merchant_member_3136_test.go`（新，仅走 HTTP，便于用 `-overlay` 跑修前红样）：

| 用例 | 夹具（精确） | 断言（先 `t.Logf("#3136 TOKEN=%d")`，后 require） |
|------|--------------|---------------------------------------------------|
| `TestMerchantAddMemberAnchor3136` | merchant{TenantID=shared, OrgID=orgA, AdminUID=nil UUID}；actor{TenantID=shared, OrgID=nsOrg, Role=NAMESPACE_ADMIN, SysPerm=-1}；路由挂 `middleware.ExplicitTenantScope()`；`new_users[{username, name, auto_generate:true, role:merchant_admin}]`；mock IAM 记录 bind 的 org | `ADD_STATUS`、`ADD_CODE`、`MEMBERS`、`MEMBER_ANCHOR_OK`、`USER_ANCHOR_OK`、`ADMIN_UID_UNCHANGED`、`IAM_BIND_ORG_OK`；require：201 / 20100 / members=1 / 锚点=org / admin_uid 未被改写 / bind org = orgA |
| `TestMerchantAddMemberRetry3136` | 同上；mock 第 1 页 100 条无关用户、第 2 页含本次创建的账号，`page_size=100` | `FIRST_STATUS`、`FIRST_MEMBERS`、`RETRY_STATUS`、`RETRY_CODE`、`RETRY_ALREADY_MEMBER`、`RETRY_MEMBERS`、`RETRY_DUP_ROWS`、`RETRY_IAM_CREATE_CALLS`、`RETRY_LIST_PAGES`；require：两次都 201，第二次 `already_member=true`，成员仍 1 行，`POST` → `/api/v1/users` 总调用 = 1，列表页数 = 2 |
| `TestMerchantAddMemberScope3136` | (a) 同 tenant 另一商户锚用户 `user_ids`；(b) `new_users` 用户名属于**其他账号**（email 不同，非成员）；(c) 本地已锚 org 但未建成员 + IAM 已有同用户名账号 | (a) `OTHER_MERCHANT_*`； (b) `ACCOUNT_CONFLICT_*`； (c) `RESUME_*`；require：40911+need_invite / 40901+same_merchant=0 / 201+members=1+本地 status 刷新 |
| `TestMerchantAddMemberFailure3136` | (a) bind 500，单用户；(b) 两用户，一个 bind 成功一个 500 | (a) `ALLFAIL_*`； (b) `PARTIAL_*`；require：502/50000 + 正文含 CJK + 无 `bind_errors` 键；部分成功 201 + `directly_added[0].already_member` 缺省 + `bind_errors[1]` |

`scripts/verify-3136.sh`（新，`source scripts/verify-lib.sh`，重命令经 `scripts/heavy-run.sh`，一次性测试库 `127.0.0.1:15433 / tuneloop_test_3136`，不跑全量）：

- r1：`-overlay` 把 `backend/handlers/merchant_member.go` 换回 `FIX_REF^` 跑绿用例 → 取修前观测 token（`RED_*`，预期 FAIL）；再跑修后 → `GREEN_*`；`R1_OK=1` 仅当红样确以「状态 409」失败且绿样全绿。
- r2：`TestMerchantAddMemberRetry3136` → `R2_OK`。
- r3：`TestMerchantAddMemberScope3136` → `R3_OK`。
- r4：`TestMerchantAddMemberFailure3136` + `cd backend && go build ./...` + `cd backend && go test ./handlers ./services -run '^$' -count=1`（编译冒烟）+ 邻居 4 例（`-run '^(TestMerchantMembers_ListAnchoredToMerchantOrg_2274|TestMerchantMembers_AddAnchoredToMerchantOrg_2274|TestMerchantAddMemberCrossTenantBlocked_2428|TestSiteAddMemberCrossTenantBlocked_2428)$'`）→ `R4_OK`。

### 既有断言影响（翻转清单）

| 文件:行 / 用例 | 旧期望 | 新期望 | 理由 |
|----------------|--------|--------|------|
| — | — | — | **无翻转**：本单不改任何既有断言的期望值。 |

逐条核对（`/work` 必须复跑并记录在 Work Summary）：

- `TestMerchantMembers_AddAnchoredToMerchantOrg_2274`（`backend/handlers/merchant_members_anchor_2274_test.go:118-160`）：仍 200/201 + 写锚 = org —— **保持**（写锚不变，只放宽读取侧谓词）。
- `TestMerchantAddMemberCrossTenantBlocked_2428`：target `TenantID=tenantB`，merchant `OrgID=tenantA` —— **保持 409**（新谓词可信集为 {tenantA}，tenantB 不在内）。
- `TestSiteAddMemberCrossTenantBlocked_2428`：site 路径未改 —— **保持 409**。
- `TestMerchantMembers_ListAnchoredToMerchantOrg_2274`：读路径未改 —— **保持**。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 跨租户闸门锚点（RC1 红→绿） | `backend/handlers/merchant_member.go`、`backend/services/iam_client.go` | `POST /api/admin/merchants/:id/members`（`new_users`，显式作用域路由） | 商户 `org_id != tenant_id`、操作者 JWT tid = 共享 tenant、`new_users` 新账号 | 后端 | 修前 `409/40911` + `merchant_members` 0 行；修后 `201/20100` + 成员 1 行（锚 org）+ 本地用户锚 org + `admin_uid` 未被改写 + IAM bind 目标 = 商户 org | `bash scripts/verify-3136.sh r1` → `docs/evidence/3136/R1-add-admin-redgreen.txt` |
| R2 原样重试幂等 + 冲突预检分页（RC2/RC4） | 同 R1 | 同上（同一 body 连发两次） | 第二次请求时同登录名账号在 IAM 列表**第 2 页** | 后端 | 两次都 `201/20100`；第二次 `already_member=true`；成员仍 1 行；`POST` → `/api/v1/users` 累计 1 次；列表页数 = 2 | `bash scripts/verify-3136.sh r2` → `docs/evidence/3136/R2-retry-idempotent.txt` |
| R3 范围判定：真跨商户仍拒、真冲突仍拒、同锚续做（RC1/RC4） | 同 R1 | 同上（`user_ids` 与 `new_users` 三种 body） | (a) 同 tenant 另一商户锚用户；(b) 登录名属于其他账号；(c) 本地有锚 org 行但未建成员 | 后端 | (a) `409/40911` + `need_invite` + 成员 0 + 无 IAM 写；(b) `409/40901` + `same_merchant=0` + 成员 0；(c) `201/20100` + 成员 1 + 本地缓存 status=active | `bash scripts/verify-3136.sh r3` → `docs/evidence/3136/R3-scope-conflict-resume.txt` |
| R4 全部失败不得 2xx、部分成功契约保持、编译与邻居回归（RC3） | `backend/handlers/merchant_member.go` | 同上（IAM bind 5xx / 一成功一失败） | 全部 bind 失败；部分 bind 失败 | 后端 | 全失败 `502/50000` + 中文正文 + 无 `bind_errors` 键 + 成员 0；部分成功 `201/20100` + `directly_added` 1 + `bind_errors` 1 + 成员 1；`go build ./...` 与编译冒烟通过；邻居 4 例通过 | `bash scripts/verify-3136.sh r4` → `docs/evidence/3136/R4-failure-semantics.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 商户 `{tenant_id: shared, org_id: orgA, admin_uid: 00000000-0000-0000-0000-000000000000}`；操作者 `{tid: shared, oid: nsOrg, role: NAMESPACE_ADMIN, sys_perm: -1}`；路由 `ExplicitTenantScope`；`{"new_users":[{"username":"qa-3136-admin","name":"新管理员","auto_generate":true,"role":"merchant_admin"}]}`；mock IAM：`GET` → `/api/v1/users` 空列表、`POST` → `/api/v1/users` 返回新 id、`PUT` → `/api/v1/organizations/{org}/users/{id}/bind` 200 | `MerchantMemberHandler.AddMember`（真实 gin handler + 一次性测试库 15433） | `docs/evidence/3136/R1-add-admin-redgreen.txt` | 首行 provenance；`RED_ADD_STATUS=409`、`RED_ADD_CODE=40911`、`RED_MEMBERS=0`；`GREEN_ADD_STATUS=201`、`GREEN_ADD_CODE=20100`、`GREEN_MEMBERS=1`、`GREEN_MEMBER_ANCHOR_OK=1`、`GREEN_USER_ANCHOR_OK=1`、`GREEN_ADMIN_UID_UNCHANGED=1`、`GREEN_IAM_BIND_ORG_OK=1`；`R1_OK=1`；末行 `RESULT: PASS` | 修前（`-overlay` 换回 `FIX_REF^` 的 handler）若也返回 201 → `RED_ADD_STATUS` 不是 409，`R1_OK` 记为 0；修后 `admin_uid` 被改成新用户 → `GREEN_ADMIN_UID_UNCHANGED` 为 0；bind 打到共享 tenant 而不是商户 org → `GREEN_IAM_BIND_ORG_OK` 为 0 |
| R2 | 同 R1 夹具；mock `GET` → `/api/v1/users`：第 1 页 100 条无关用户、第 2 页含本次账号（`username` 相同、`email` 空），`page_size=100`；同一 body 连发两次；记录 `POST` → `/api/v1/users` 次数与列表请求页数 | 同上 | `docs/evidence/3136/R2-retry-idempotent.txt` | 首行 provenance；`FIRST_STATUS=201`、`FIRST_MEMBERS=1`、`RETRY_STATUS=201`、`RETRY_CODE=20100`、`RETRY_ALREADY_MEMBER=1`、`RETRY_MEMBERS=1`、`RETRY_DUP_ROWS=0`、`RETRY_IAM_CREATE_CALLS=1`、`RETRY_LIST_PAGES=2`；`R2_OK=1`；末行 `RESULT: PASS` | 预检退回单页（列表页数 1）→ 第二次落到 `POST` → `/api/v1/users` → `RETRY_STATUS` 为 502、`RETRY_IAM_CREATE_CALLS` 为 2，`R2_OK` 记为 0；已是成员仍返回 400/409 → `RETRY_STATUS` 不是 201，`R2_OK` 记为 0 |
| R3 | (a) 目标用户 `{tenant_id: orgB(同 tenant 的另一商户 org), org_id: orgB}`，`{"user_ids":[{"user_id":"<目标>","role":"merchant_staff"}]}`；(b) mock `GET` → `/api/v1/users` 返回 `{username: 同, email: other@example.test}`，`{"new_users":[{"username": 同, "name":"X", "email":"qa-3136-new@example.test", "auto_generate":true}]}`；(c) 本地 `users` 行 `{id: <iam id>, iam_sub: 同, tenant_id: orgA, org_id: orgA, status: "pending"}` 且无成员行，`new_users[0].username` = 该账号 | 同上 | `docs/evidence/3136/R3-scope-conflict-resume.txt` | 首行 provenance；`OTHER_MERCHANT_STATUS=409`、`OTHER_MERCHANT_CODE=40911`、`OTHER_MERCHANT_NEED_INVITE=1`、`OTHER_MERCHANT_MEMBERS=0`、`OTHER_MERCHANT_IAM_WRITES=0`；`ACCOUNT_CONFLICT_STATUS=409`、`ACCOUNT_CONFLICT_CODE=40901`、`ACCOUNT_CONFLICT_SAME_MERCHANT=0`、`ACCOUNT_CONFLICT_MEMBERS=0`；`RESUME_STATUS=201`、`RESUME_CODE=20100`、`RESUME_MEMBERS=1`、`RESUME_USER_ACTIVE=1`；`R3_OK=1`；末行 `RESULT: PASS` | 谓词被放宽成「同 tenant 一律放行」→ `OTHER_MERCHANT_STATUS` 变 201，`R3_OK` 记为 0；续做分支漏刷新本地缓存 → `RESUME_USER_ACTIVE` 为 0；真冲突被当成同商户幂等 → `ACCOUNT_CONFLICT_STATUS` 变 201 |
| R4 | (a) 单用户 `new_users`，mock bind 返回 500；(b) 两个 `new_users`，第一个 bind 200、第二个 bind 500 | 同上 | `docs/evidence/3136/R4-failure-semantics.txt` | 首行 provenance；`ALLFAIL_STATUS=502`、`ALLFAIL_CODE=50000`、`ALLFAIL_MSG_CJK=1`、`ALLFAIL_BIND_ERRORS_FIELD=0`、`ALLFAIL_MEMBERS=0`；`PARTIAL_STATUS=201`、`PARTIAL_CODE=20100`、`PARTIAL_DIRECT=1`、`PARTIAL_BIND_ERRORS=1`、`PARTIAL_MEMBERS=1`；`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_PASS=4`；`R4_OK=1`；末行 `RESULT: PASS` | 只改 handler 判断而漏掉 `CreateOrGetUser` 的 409 类型化 → 全失败仍 201/20100，`ALLFAIL_STATUS` 不是 502；把部分成功也改成非 2xx → `PARTIAL_STATUS` 不是 201；邻居用例转红 → `NEIGHBOR_PASS` < 4 |

### Assertions（G0 通用口径）

- **headers**：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3136/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P12/P14）。
- **section order**：`provenance` → 修前/修后 go test 日志摘要 → 合同 token 行（按 R 行顺序）→ `R*_OK=1` → `RESULT: PASS`。
- **row count**：4 份产物、11/9/13/14 个 token（R1/R2/R3/R4），与合同行逐行对齐。
- **ID set**：`merchant_members` 行数、`users.tenant_id/org_id`、`merchants.admin_uid` 一律从一次性测试库直接读，不用响应体自证。
- **derived values**：`GREEN_IAM_BIND_ORG_OK` 由 mock 记录的 bind 路径解析得出（`/organizations/<org>/users/<uid>/bind`），不得由 handler 响应推断。
- **negative**：见上表 negative 列（R1 三条、R2 两条、R3 三条、R4 三条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3136.sh r1` | `docs/evidence/3136/R1-add-admin-redgreen.txt` | exit 0；首行 provenance；含 `RED_ADD_STATUS=409`、`RED_ADD_CODE=40911`、`RED_MEMBERS=0`、`GREEN_ADD_STATUS=201`、`GREEN_ADD_CODE=20100`、`GREEN_MEMBERS=1`、`GREEN_MEMBER_ANCHOR_OK=1`、`GREEN_USER_ANCHOR_OK=1`、`GREEN_ADMIN_UID_UNCHANGED=1`、`GREEN_IAM_BIND_ORG_OK=1`、`R1_OK=1`；末行 `RESULT: PASS` | 11 个 token 全为期望值且 `R1_OK` 为 1 | 红样不再是 409（`RED_ADD_STATUS` 取 201）或绿样仍 409 → `R1_OK` 取 0；`admin_uid` 被改写 → `GREEN_ADMIN_UID_UNCHANGED` 取 0 | dev |
| R2 | `bash scripts/verify-3136.sh r2` | `docs/evidence/3136/R2-retry-idempotent.txt` | exit 0；首行 provenance；含 `FIRST_STATUS=201`、`FIRST_MEMBERS=1`、`RETRY_STATUS=201`、`RETRY_CODE=20100`、`RETRY_ALREADY_MEMBER=1`、`RETRY_MEMBERS=1`、`RETRY_DUP_ROWS=0`、`RETRY_IAM_CREATE_CALLS=1`、`RETRY_LIST_PAGES=2`、`R2_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值且 `R2_OK` 为 1 | 列表只读 1 页（`RETRY_LIST_PAGES` 取 1）或第二次仍创建账号（`RETRY_IAM_CREATE_CALLS` 取 2）→ `R2_OK` 取 0；重复插入成员（`RETRY_DUP_ROWS` 取 1）→ `R2_OK` 取 0 | dev |
| R3 | `bash scripts/verify-3136.sh r3` | `docs/evidence/3136/R3-scope-conflict-resume.txt` | exit 0；首行 provenance；含 `OTHER_MERCHANT_STATUS=409`、`OTHER_MERCHANT_CODE=40911`、`OTHER_MERCHANT_NEED_INVITE=1`、`OTHER_MERCHANT_MEMBERS=0`、`OTHER_MERCHANT_IAM_WRITES=0`、`ACCOUNT_CONFLICT_STATUS=409`、`ACCOUNT_CONFLICT_CODE=40901`、`ACCOUNT_CONFLICT_SAME_MERCHANT=0`、`ACCOUNT_CONFLICT_MEMBERS=0`、`RESUME_STATUS=201`、`RESUME_CODE=20100`、`RESUME_MEMBERS=1`、`RESUME_USER_ACTIVE=1`、`R3_OK=1`；末行 `RESULT: PASS` | 14 个 token 全为期望值且 `R3_OK` 为 1 | 同 tenant 另一商户锚用户被放行（`OTHER_MERCHANT_STATUS` 取 201）→ `R3_OK` 取 0；真冲突被幂等化（`ACCOUNT_CONFLICT_STATUS` 取 201）→ `R3_OK` 取 0；续做未刷新缓存（`RESUME_USER_ACTIVE` 取 0）→ `R3_OK` 取 0 | dev |
| R4 | `bash scripts/verify-3136.sh r4` | `docs/evidence/3136/R4-failure-semantics.txt` | exit 0；首行 provenance；含 `ALLFAIL_STATUS=502`、`ALLFAIL_CODE=50000`、`ALLFAIL_MSG_CJK=1`、`ALLFAIL_BIND_ERRORS_FIELD=0`、`ALLFAIL_MEMBERS=0`、`PARTIAL_STATUS=201`、`PARTIAL_CODE=20100`、`PARTIAL_DIRECT=1`、`PARTIAL_BIND_ERRORS=1`、`PARTIAL_MEMBERS=1`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NEIGHBOR_PASS=4`、`R4_OK=1`；末行 `RESULT: PASS` | 14 个 token 全为期望值且 `R4_OK` 为 1 | 全失败仍 2xx（`ALLFAIL_STATUS` 取 201）→ `R4_OK` 取 0；部分成功被改成非 2xx（`PARTIAL_STATUS` 取 502）→ `R4_OK` 取 0；编译或邻居失败（`BUILD_EXIT`/`COMPILE_SMOKE_EXIT` 非 0、`NEIGHBOR_PASS` 小于 4）→ `R4_OK` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 gin handler + 一次性测试库 15433；`-overlay` 修前红样 + 修后绿（同一用例） |
| R2 | runtime | 分页压力（2 页 × 100）+ 幂等重放；DB 行数与 mock 调用计数为断言源 |
| R3 | runtime | 三种归属/冲突/续做夹具，全部走生产 handler |
| R4 | runtime+build | 失败语义 + 部分成功 + `go build ./...` + 编译冒烟 + 邻居 4 例 |

### Files（变更文件清单）

- `backend/handlers/merchant_member.go`
- `backend/services/iam_client.go`
- `backend/handlers/merchant_member_3136_test.go`
- `scripts/verify-3136.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3136/plan.md`
- `docs/evidence/3136/R1-add-admin-redgreen.txt`
- `docs/evidence/3136/R2-retry-idempotent.txt`
- `docs/evidence/3136/R3-scope-conflict-resume.txt`
- `docs/evidence/3136/R4-failure-semantics.txt`
- `docs/evidence/3136/evidence.json`
- `docs/evidence/3136/pre-ready-3136.json`

### Workload

- Size: M
- Basis: 5 个产品/测试/脚本/文档文件（2 个生产代码 + 1 个新测试 + 1 个新 runner + 1 个 API 契约文档）+ 4 条证据行；无 migration；无跨仓依赖
- Confidence: high（四条根因均已按 `file:line` 定位并给出可执行夹具；端点按注册表写法已过 `api-endpoint-check`）

## Input Truth & Tool Preflight（摘要）

- **Source of truth**：`docs/spec/api/api.md` §12.3.5（所有权/成员契约）+ #2546（OWNER 只能转让）> handler 实现（`merchant_member.go` / `iam_client.go`）> 既有测试。三源在「全部失败仍 201」「跨租户锚点」两处不一致，本单按 §12.3.5 目标口径收敛，不改写任何既有断言的期望值。
- **差异核对**：Issue 正文手写的 `POST` 到 `/api/admin/merchants/03bbbf3f.../members` 不是注册表形态（`api-endpoint-check` 报 UNKNOWN），已在本轮把正文改为 `POST /api/admin/merchants/:id/members`（附带完整 id），`OK=1 UNKNOWN=0`。
- **损坏输入拒绝规则**：mock IAM 返回非 `{users|data}`/裸数组、`page_size` 缺失、`POST` → `/api/v1/users` 409 无 `id` 三种畸形输入必须分别走到「显式 WARN + 继续创建」「按 100 计」「类型化冲突」，禁止静默当作「无冲突」。
- **工具预检**：`-overlay` 只替换 `backend/handlers/merchant_member.go`（r1 红样），测试文件与 `iam_client.go` 保持修后版本；mock 不模拟 IAM 真实 20 条上限，故 r2 用「服务端返回 `page_size=100` + 250 条 + 目标在第 2 页」自造分页压力；盲区 = 若 `/work` 把 `ListAllUsers` 写成「只按 100 条一次取」会在 r2 的 `RETRY_LIST_PAGES=2` 上判红。
- **重命令边界**：runner 内只有 `go test`（`-run` 行级定向）与 `go build ./...` + `-run '^$'` 编译冒烟，经 `scripts/heavy-run.sh`；不跑全量 `go test ./...`（P20：产物不得含全量痕迹）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 `merchants.admin_uid` 口径 = **不 seed**（`target_semantics`：所有权只能经创建商户/转让写入，#2546 + api.md §12.3.5.5）；本单只保证「添加成员不改写 `admin_uid`」，未锚定商户需平台管理员在成员建好后走转让补锚 | Architect（Owner 可改判） | 本计划接受即锁定 | 若 Owner 要求「首个 `merchant_admin` 自动成为所有人」，会造出「本地所有人 = IAM ADMIN」的不一致（转让端 IAM 侧要求当前 OWNER），属产品口径变更 → 另立 Issue，不在本单追补 |
| D2 可信归属集合 = {JWT tenant, `merchants.tenant_id`, `merchants.org_id`}（`target_semantics`）；旧单值比较 `users.tenant_id != tenantID` 记作 `historical_baseline`，不作为验收口径 | Architect | 本计划接受即锁定 | 只列 `{tenantID, merchantAnchor}` 会漏「操作者 tid 与商户 tenant 不同」的入口；放宽到「同 tenant 一律放行」会让同租户其他商户成员被直接绑定（R3(a) 判红） |
| D3 全部失败 → `502/50000` + 固定中文；部分成功保留 `201 + bind_errors`（不改「统一 2xx」也不改「一律 4xx」） | Architect | 本计划接受即锁定 | 若把部分成功也改成非 2xx，会让既有 `bind_errors` 前端分支（`MerchantMemberManagement.jsx:302-307`）失效 → 需前端同批改动，超出本单 |
| D4 幂等语义 = 「已是本商户成员」计入 `directly_added[]` 且带 `already_member=true`（`target_semantics`），响应 `201/20100` | Architect | 本计划接受即锁定 | 另设独立字段（`already_members`）会让 PC 端「成功添加 N 个」计数退化为 0，产生「成功但 0 个」的误导 |
| D5 IAM 列表分页上限 100 页 × 100 条；列表失败沿用「继续创建」但必须显式 WARN，且 `POST` → `/api/v1/users` 409 必须重解析为类型化冲突 | Architect | 本计划接受即锁定 | 直接 fail-closed（列表失败即 502）会在 IAM 列表权限/抖动时阻断全部成员创建，风险高于收益 |
| D6 网点/中转网点路径同类缺陷（全失败仍 201、site 闸门锚点）不在本单，另立 #3139 | Architect | 本计划接受即锁定 | 在本单顺带改三处会突破 5 文件上限并把验收面扩到三个端点族（`addMembersCore` 共享），返工风险高 |
| D7 不改 `users.tenant_id` 写锚（保持 #2274 的 org 锚），只放宽读取侧谓词 | Architect | 本计划接受即锁定 | 改写锚会与 `TestMerchantMembers_AddAnchoredToMerchantOrg_2274` 冲突，且存量行仍需回填（本单无条件执行）→ 存量行继续 409 |
| D8 邻居回归集锁定为 4 例（两条 2274 锚点用例 + merchant/site 两条 #2428 用例） | Architect | 本计划接受即锁定 | 若这 4 例在 claim-base 上本就红，必须在 Work Summary 记录基线并把该行标 RISK 上报，不得删行或改期望值 |

## Out of Scope

- **网点 / 中转网点成员创建路径**（`site_member.go`、`transit_site_admin.go`、`addMembersCore`）的「全失败仍 201」与 site 闸门锚点误判 → 已另立 #3139。
- **`users.tenant_id` 写锚重构与存量回填**（把 org 锚改回 tenant 锚）—— 需要 DDL 级回填 + 多处读取面核查，另立。
- **零/空 tenant（`00000000-…`）用户的归属判定**：本单维持现有拦截语义，不新增放行分支。
- **前端（`frontend-pc`）改动**：`409` 走既有 `response.code` 分支（`else` 分支直接显示 `response.message`，即本单的中文文案）；`502` 走 axios `catch` 的中文兜底「操作失败」。为 `502` 增加逐字段文案需要 render 级测试环境，另立。
- **IAM（beaconiam）侧改动**：上游 `GET` → `/api/v1/users` 已支持 `page/page_size`，无需变更。
- **不翻转任何既有断言**（见「既有断言影响」表）；不为 `40901`/`40911` 新增兼容别名。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3136 --summary-file tmp/pre-ready-3136-summary.md --changed-files tmp/pre-ready-3136-changed.txt --evidence-file docs/evidence/3136/evidence.json --report docs/evidence/3136/pre-ready-3136.json`
- 受影响命令（P4）：`bash scripts/verify-3136.sh r1`、`bash scripts/verify-3136.sh r2`、`bash scripts/verify-3136.sh r3`、`bash scripts/verify-3136.sh r4`（本单四条合同行）。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 新建商户后添加新管理员首次必 409/40911 | 新商户 `org_id != tenant_id`，操作者 tid = 共享 tenant | 闸门用 `users.tenant_id != tenantID` 单值比较，而本路径把 `users.tenant_id` 写成商户 org（#2274） | 既有 #2428 用例的 merchant `OrgID == tenantID`，写锚与 tid 相同 → 永远走不到「锚 = org ≠ tid」分支 | site / transit-site 闸门（#3139） | handler 谓词 | 修前 R1 红样 409/40911、members=0；修后 201/20100、members=1 | 夹具必须有 `org_id != tenant_id` 的商户 + ExplicitTenantScope 路由（否则自动 scope 掩盖缺陷） |
| 原样重试 201 但成员没加上 | 重试时用户名已存在 | `CreateOrGetUser` 预检只读 IAM 第一页（默认 20 条）；409 body 无 `id` → 裸 error → `bind_errors` | 既有 mock `GET` → `/api/v1/users` 返回 `[]` 且解析失败被当作「无冲突」，从未覆盖分页 | `bulk_import_accounts.go:107`、`registration_session.go:87`、`user_staff.go:2386` 的 `ListUsers()`（单页）| services 判据 | 修前第二次 `POST` → `/api/v1/users` 被打到（create calls=2）→ 502；修后 create calls=1、列表页数=2 | 分页夹具（250 条 / 第 2 页命中）常驻 r2 |
| 失败被伪装成成功 | `directly_added` 空 + `bind_errors` 非空 | 成功分支只看「两者都空」才 400，其余一律 201 | 无「全失败」用例（既有测试只覆盖全成功） | site / transit-site（#3139） | handler 响应 | 修前该 token 取 201；修后 502/50000 + 中文 | 断言 token 必须区分「全失败 / 部分成功」两态 |
| 已是成员重复提交报错 | `bindExistingUser` 重复点击 / 表单重试 | `count>0 → continue`，全空后 400/40001「No valid users to add」 | 无重复提交用例 | `UpdateMemberRole`（改角色端点，语义不同） | handler 幂等 | 修前该 token 取 400（user_ids）或 409（new_users）；修后 201 + already_member=1 | 幂等 token 独立于「新建成功」token |
| 冲突把同商户的人判成他人 | 用户名相同、email 为空 | 冲突分支只用 `(user_id, tenant_id=anchor)` 计成员，且 `UserID` 为空时无可解析路径 | 无「同锚但未建成员」用例 | 其它按 username 解析的挂接路径 | handler 冲突分支 | 修前 40901；修后 RESUME_STATUS=201 且本地 status 刷新 | RESUME_* 三个 token（status/code/members）+ 缓存 token |
| 本地缓存恢复写不进去 | org 锚用户走 Conflict 分支 | 恢复写入 `Where("id = ? AND tenant_id = ?", local.ID, tenantID)` 对 org 锚行恒 0 行 | 无断言 RowsAffected | 其它按 JWT tenant 过滤的 org 锚行写入 | handler 写条件 | 修后 RESUME_USER_ACTIVE=1（修前为 0） | 断言读 DB 真值而不是响应体 |
| 错误码语义漂移 | 40900/40901/40911 混用 | 无「无法解析的登录名冲突」专用分支 | 无负例 | #2729 双语义 40911 | handler | 新分支固定 40900 + 中文；R3 断言 40901 只用于真冲突 | 文案必须含 CJK（api.md §1.3） |
| 前端因非 2xx 变成「操作失败」 | 全失败改 502 | 前端 `catch` 兜底文案 | 无前端渲染测试环境 | 其它非 2xx 端点 | 响应码选择 | 409 走既有 `response.code` 分支（中文透传）；502 走中文兜底 | 只在「无可纠正输入」时用 502，登录名冲突用 409 |
| 同租户其他商户成员被误放行 | 放宽谓词过度 | 谓词若写成「同 tenant 即放行」 | 既有 2428 用例的组织恰好同值 | site 闸门（#3139） | handler 谓词 | R3(a) 断言 409/40911 保持 | 负例夹具必须与商户同 tenant、不同 org |
| 相邻端点族长期不一致 | 只修 merchant | 三端点共享 `addMembersCore` 但响应组装各自实现 | 无跨端点一致性守卫 | site / transit-site | follow-up | — | 已立 #3139 承接，避免本单文件数爆炸 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3136/R1-add-admin-redgreen.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3136/R2-retry-idempotent.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3136/R3-scope-conflict-resume.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3136/R4-failure-semantics.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*

