## Accepted Plan (Rev 1)

Issue: #3808 — [Bug][Backend] 商户 AddMember new_users 对已存在 IAM 用户继续绑定：跨租户/跨商户守卫失效，merchant_members.user_id 写成 IAM sub
Checks-Index: v1
Tags: bug, status:todo, size:M, code:go, api-contract

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M,code:go,api-contract" --files "backend/handlers/merchant_member.go,backend/handlers/merchant_member_3808_test.go,docs/spec/api/api.md,scripts/verify-3808.sh" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:M`（流程/工作量类别标签，不是 checks 模块；登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED <module>`；`silent-error-check` / `db-migration-check` 由 R1–R3 行为断言覆盖；`core-doc-check` / `core-update-audit` 已只读核对核心文档并登记 Core Update；`reachability` 由真实 gin handler + 一次性测试库入口断言承担；`migration-audit` 无 schema 变更。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`）；未运行 `go build/test/vet` / 全量 pre-ready，未创建 worktree。运行期/测试证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（#3808 关联 #3809/#3810/#3811、#3233、#3136、#3149、#3175 均为同域记录）。

> `[Core Update Required]`：本单行为与核心文档 `docs/spec/api/api.md` 的「一人一号 / 不允许管理员挂接既有账户」口径一致，但商户 `POST /api/admin/merchants/:id/members` 章节需要补充 `new_users` 冲突分支的 409 语义、跨商户 40904 与本地 `users.id` 映射口径；先文档后代码，详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `9035ed304`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | `AddMember` 的 `new_users` 循环调用 `iamClient.CreateOrGetUser` 后，`userResult.Conflict == true` 时直接打印 `User already exists in IAM: ..., proceeding with binding` 并继续绑定 | `backend/handlers/merchant_member.go:111-112`（`userResult.Conflict` 分支起点） | 命中既有 IAM 账号时未拒绝、未走邀请/自助加入，继续本地写 + IAM bind |
| F2 | 该分支按 `iam_sub = userResult.UserID` 查本地；查不到时用 `ID: userResult.UserID, IAMSub: userResult.UserID` 直接创建本地 `users` 行；查到但 `users.id != iam_sub` 时刷新缓存后仍把 `userResult.UserID`（IAM sub）写入 `usersToProcess` | `backend/handlers/merchant_member.go:296-366`（`existingLocal` 查询/创建/刷新与 `usersToProcess` 追加）；`:358` 追加 `user_id: userResult.UserID` | 本地无行时伪造 `id=iam_sub` 行；本地有行且 `id != iam_sub` 时 `merchant_members.user_id` 写成 IAM sub，而不是本地 `users.id` |
| F3 | 跨商户守卫 `rejectCrossMerchantIdentity(c, db, merchant.OrgID, userID)` 与作用域闸门 `merchantMemberScopeAllowed(targetUser, merchant, tenantID)` 只在 `usersToProcess` 循环里执行；`targetUser` 用 `Where("id = ? AND deleted_at IS NULL", userID)` 查询，本地无行时 `err != nil` 导致 `if err == nil && !allowed` 直接跳过，反而继续 bind/写成员 | `backend/handlers/merchant_member.go:438-457` | IAM sub 作为 `userID` 时本地无行 → 跨商户守卫与作用域闸门都未拦截（fail-open）；本地无行路径也不 fail-closed |
| F4 | `UsernameConflictError` 分支的「同商户续做」已按 `localConflict.ID` 追加 `usersToProcess`（`id != iam_sub` 时正确），但本地缓存刷新发生在该分支内，早于 `usersToProcess` 循环的跨商户守卫 | `backend/handlers/merchant_member.go:196-250` | 跨商户命中时若走续做分支会先刷新本地缓存再过闸门 → 拒绝路径并非零本地写；需把 #3233 唯一谓词前移到刷新写之前 |
| F5 | IAM bind 使用 `resolveIAMSub(db, userID)`（正确），但同循环的 `AssignRoleTemplateToUserWithToken` 传入 `userID`（本地 ID），与 #3175「IAM 主体取 users.iam_sub」不一致 | `backend/handlers/merchant_member.go:474,492` | `users.id != iam_sub` 的同商户续做/直绑路径角色模板调用打错主体（潜在 502/role_errors） |
| F6 | 站点成员 `addMembersCore` 的 `new_users` 冲突分支已按 #2025/#2028 返回 `409/40902`（`registered=true`，不挂接既有账户），且跨商户守卫 #3233 W1 位于任何 IAM 调用前 | `backend/handlers/site_member_common.go:255-286,396-401` | 商户路径与站点/核心文档口径漂移；本单按同口径收敛商户 `AddMember`（站点路径已在正确分支，不改） |
| F7 | 既有测试 `#3136`（Retry/Scope/ResumeScope）、`#3149`（conflict 同商户缓存恢复）、`#3233` W2（商户成员跨商户 40904）已覆盖部分路径，但没有「IAM 既有账号 + 本地 `id != iam_sub` + 跨商户 → 409 零写」「IAM 既有账号本地无行 → 409/40902 零写」「同商户续做/直绑写本地 `users.id` 且 IAM 主体用 `iam_sub`」用例 | `backend/handlers/merchant_member_3136_test.go:389-640`；`backend/handlers/merchant_member_3149_test.go:120-200`；`backend/handlers/cross_merchant_identity_3233_test.go:208-249` | 缺陷由测试盲区漏过；需新增 `#3808` 用例且不翻转上述既有断言 |
| F8 | 核心文档 `docs/spec/api/api.md` §12.3.5.2 已写「归属判定（跨商户，40911）」「冲突（40901/40900）」「同商户范围登录名冲突按续做处理」，但未写 `new_users` 命中已有 IAM 账号（`Conflict`）时的 40902/40904 拒绝、零写、本地 ID 映射与 #3233 谓词前移 | `docs/spec/api/api.md:9175-9212` | 需按 `## Core Update` 补充文档口径，避免再次被实现偏移 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| `new_users` 遇到已存在 IAM/本地账号不得静默绑定：返回明确 409（如 40902 已注册 / 40901 冲突）或引导走邀请流程；拒绝路径零 IAM 写、零本地写 | D1/D2：`userResult.Conflict` 分支先解析本地 `users` 行；无行 → `409/40902`（`data.registered=true`，复用 `errAlreadyRegistered` 文案）；不创建 `id=iam_sub` 本地行；跨商户命中 → `409/40904`（仅允许 `audit_logs` 审计行）；不满足同商户续做作用域 → `409/40902`；全部校验在本地写之前完成，拒绝路径零 IAM 写与零业务表本地写。R1 断言 |
| 任何绑定路径必须把 IAM sub 映射到本地 `users.id` 后再写 `merchant_members.user_id` 与做跨商户守卫；本地无行/无归属必须 fail-closed | D2/D3：`usersToProcess` 循环先按 `id = ? OR iam_sub = ?` 解析本地行，不存在 → `409/40911` + `need_invite`（fail-closed，零 IAM bind/零成员写）；存在则以本地 `users.id` 做已成员幂等查询、跨商户守卫、作用域闸门与 `merchant_members.user_id`；IAM bind/角色模板主体统一用 `resolveIAMSub`（`iam_sub`）。R2 断言 |
| 跨商户账号走直接绑定路径必须被拒绝（复用 #3233 唯一谓词），不得新增 IAM 关系或本地成员行 | D1/D3：`new_users` 冲突续做分支前、`UsernameConflictError` 续做刷新前、`usersToProcess` 循环绑定前均调用 `rejectCrossMerchantIdentity(c, db, merchant.OrgID, localUsersID)`；命中即 `409/40904`、零 `merchant_members`/零 IAM 写（仅审计行）。R1/R2/R3 断言 |
| 补测试：`new_users` 命中已存在 IAM 用户（本地 id ≠ iam_sub）→ 409 零写；跨商户直绑拒绝零写；合法同商户续做/绑定成功且 `merchant_members.user_id` 始终是 local `users.id` | D4：新增 `backend/handlers/merchant_member_3808_test.go`（复用 `#3136`/`#3233` harness），覆盖 R1/R2 全部正负例；R3 回归既有 #3136/#3149/#3233 W2 断言并 `go build ./...` |
| 关联前端重复检测 #3809 / 权限倒置 #3810 / 数据清理 #3811 | 各自立单，不在本单修改（见 `## Out of Scope`）；本单仅负责后端 `POST /api/admin/merchants/:id/members` 的拒绝语义与 ID 映射 |

## Core Update

[Core Update Required] —— 先文档后代码：同步核心文档商户成员章节的行为契约。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §12.3.5.2（约 9175-9212 行）写有成功/幂等/归属 40911/冲突 40901·40900，但未写 `new_users` 命中既有 IAM 账号冲突分支的 40902/40904 语义、零写边界与本地 ID 映射；跨商户段落只提 40911 未提 #3233 的 40904 前置谓词 | ① 在失败语义/冲突段新增（标注 `#3808`）：`new_users` 命中已存在 IAM 账号（含本地 `users.id != iam_sub`）仅当本地已有该行且写锚 = 本商户 org 时按同商户续做；否则跨商户命中先返回 `409/40904`（#3233 唯一谓词，仅写审计行），其余返回 `409/40902`（`data.registered=true`），拒绝路径零 IAM 写 / 零 `users`·`merchant_members` 写；不得创建 `id = iam_sub` 的本地用户；② 在归属判定段补充：用户 ID 解析先按 `id = ? OR iam_sub = ?` 解析到本地 `users.id`，本地无行 fail-closed `409/40911` + `need_invite=true`；跨商户唯一谓词（40904）先于绑定与作用域闸门；`merchant_members.user_id` 恒为本地 `users.id`；IAM bind/角色模板使用 `users.iam_sub`（`resolveIAMSub`）；③ 保留既有「同商户续做 `201/20100`」「已是成员幂等」「40901 conflicts」「40911 need_invite」口径与 `#3136`/`#3149` 锚点 | 核心 API 文档必须与修复后的拒绝语义/ID 契约一致；本单与「一人一号、不得管理员挂接既有账号」的既有核心口径对齐并补齐细节 |

## 1. 实现设计（实现前锁定）

### D1 `new_users` 冲突分支拒绝语义（`backend/handlers/merchant_member.go` `userResult.Conflict`）

- 在该分支入口先解析本地用户行（只读）：
  - `db.Where("iam_sub = ? OR id = ?", userResult.UserID, userResult.UserID).First(&existingLocal)`。
  - 查询错误非 `gorm.ErrRecordNotFound` → `500/50000`「无法校验账号归属，请稍后重试」（fail-closed）；`ErrRecordNotFound`（本地无行）→ `409/40902`（`message: errAlreadyRegistered`，`data: {registered: true}`），零业务表写、零 IAM 写，直接 `return`。
- 本地行存在时，在任何本地写之前依次执行：
  1. `rejectCrossMerchantIdentity(c, db, merchant.OrgID, existingLocal.ID)` → 命中即写响应 `409/40904` 并 `return`（仅 `audit_logs` 审计行允许，符合 #3233 语义）；
  2. `!merchantResumeScopeAllowed(existingLocal, merchant)` → `409/40902`（`message: errAlreadyRegistered`，`data: {registered: true}`），零写 `return`；
  3. 全部通过后才刷新本地缓存（按主键 `existingLocal.ID` 更新 `deleted_at/name/email/status/phone`，沿用 #3149 写锚口径），并把 `{user_id: existingLocal.ID, role: role}` 追加到 `usersToProcess`（**本地 `users.id`，绝不写 IAM sub**）。
- 删除原「本地无行则 `db.Create` 伪造 `id=iam_sub` 本地用户」与「打印 proceeding with binding」逻辑；日志改为明确的拒绝/续做路径日志（英文，不含敏感值）。

### D2 `UsernameConflictError` 同商户续做加固

- 在 `merchantResumeScopeAllowed(localConflict, merchant)` 成立后、刷新本地缓存前调用 `rejectCrossMerchantIdentity(c, db, merchant.OrgID, localConflict.ID)`；命中即 `return`（零本地写/IAM 写）。其余分支（冲突清单 40901、`40900`）保持既有行为与文案不变。

### D3 `usersToProcess` 循环 fail-closed 与本地 ID 统一

- 循环内取得 `userID` 后：
  1. 保留 `isOwnerRoleRequest(role)` 前置 `40002` 拦截（顺序不变）；
  2. 解析本地用户：`var targetUser models.User; err := db.Where("id = ? OR iam_sub = ?", userID, userID).First(&targetUser)`；`ErrRecordNotFound` → `409/40911` + `data.need_invite=true`（文案沿用「该用户属于其他商户，请发送加入邀请，由本人确认加入」或等价 fail-closed 中文），零 IAM 写/零成员写；其他错误 → `500/50000` fail-closed；
  3. `localUserID := targetUser.ID`（保证 `merchant_members.user_id` 恒为本地 `users.id`）；
  4. 已存在成员查询 `WHERE merchant_id = ? AND user_id = localUserID` 保持 #3152 幂等；
  5. `rejectCrossMerchantIdentity(c, db, merchant.OrgID, localUserID)` 命中 → `409/40904`；
  6. `merchantMemberScopeAllowed(targetUser, merchant, tenantID)` 为假 → `409/40911` + `need_invite=true`（保持 #3136 Scope 既有断言）；
  7. IAM bind 与模板分配统一使用 `iamUserID := resolveIAMSub(db, localUserID)`（修复 :492 传入本地 ID 的 #3175 漂移）；成员行 `UserID: localUserID`。
- 该循环改动只影响 `AddMember`，不改 `UpdateMemberRole`/`RemoveMember`/`ListMembers`。

### D4 测试（新增 `backend/handlers/merchant_member_3808_test.go`，复用 `#3136`/`#3233` harness）

- 所有用例走真实 gin handler + `ExplicitTenantScope` + 一次性测试库（`testfixtures.SetupTestDB`），复用 `newIAM3136`/`addMember3136`/`memberCount3136`/`countRows3233`，并在断言前用 `tok3808(t, name, value)` 输出 `#3808 NAME=<int>`：
  - **R1** `TestMerchantAddMemberExistingIAMReject3808`：
    1. 跨商户命中：目标商户 A（`orgA`）与商户 B（`orgB`），本地 `users` 行 `id=localID != iam_sub=iamSub`、`tenant_id=orgB`，`merchant_members` 在商户 B active；IAM stub 含账号 `{ID: iamSub, Email: 请求 email, Status: active}`；`POST new_users[{username, email 同, ...}]` → 断言 `409/40904`、商户 A 成员数 0、IAM `writeCount=0`/`createCount=0`、本地用户行状态/字段不变（`untouched=1`）、审计行 1。输出 `R1_CROSS_MERCHANT_STATUS=409`、`R1_CROSS_MERCHANT_CODE=40904`、`R1_CROSS_MERCHANT_MEMBERS=0`、`R1_CROSS_MERCHANT_IAM_WRITES=0`、`R1_CROSS_MERCHANT_USER_UNTOUCHED=1`、`R1_CROSS_MERCHANT_AUDIT=1`。
    2. 本地无行：IAM stub 含既有账号（email 匹配请求），本地 `users` 无对应行；`POST new_users[{email 同, ...}]` → 断言 `409/40902`、`data.registered=true`、未创建任何本地 `users` 行（按 `iam_sub`/`username`/`email` 计数 0）、商户 A 成员 0、IAM `writeCount=0`/`createCount=0`。输出 `R1_NO_LOCAL_ROW_STATUS=409`、`R1_NO_LOCAL_ROW_CODE=40902`、`R1_NO_LOCAL_ROW_USERS=0`、`R1_NO_LOCAL_ROW_MEMBERS=0`、`R1_NO_LOCAL_ROW_IAM_WRITES=0`。
    - 负例：若修复前（自动绑定/伪造本地行）运行，状态 201 且成员非 0/IAM 写非 0 → 对应 token 归零；用例 `require` 失败使 go test exit 非 0，runner 输出 `R1_GO_TEST_EXIT=1`。
  - **R2** `TestMerchantAddMemberLocalIDMapping3808`：
    1. 同商户续做（`new_users` 命中 IAM 既有账号，本地 `id=localID != iam_sub=iamSub` 且写锚 `orgA`，`status=pending`）：断言 `201/20100`、`merchant_members.user_id == localID`（非 iamSub）、IAM bind 路径含 `iamSub`、本地行 `status=active`、成员数 1。输出 `R2_SAME_MERCHANT_STATUS=201`、`R2_SAME_MERCHANT_CODE=20100`、`R2_SAME_MERCHANT_MEMBERS=1`、`R2_SAME_MERCHANT_MEMBER_LOCAL_ID=1`、`R2_SAME_MERCHANT_BIND_IAM_SUB=1`、`R2_SAME_MERCHANT_LOCAL_ACTIVE=1`。
    2. 直绑 `user_ids` 传入 `iam_sub`（本地行 `id=localID != iamSub`、写锚 `orgA`、无成员行）：断言 `201/20100`、成员 `user_id == localID`、bind 主体 `iamSub`。输出 `R2_DIRECT_IAM_SUB_STATUS=201`、`R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID=1`。
    3. 直绑 `user_ids` 本地无行（未知 ID）：断言 `409/40911`、`data.need_invite=true`、成员 0、IAM `writeCount=0`。输出 `R2_MISSING_LOCAL_STATUS=409`、`R2_MISSING_LOCAL_MEMBERS=0`、`R2_MISSING_LOCAL_IAM_WRITES=0`。
  - 既有断言保持（不翻转）：`#3136` Retry/Scope/ResumeScope、`#3149` ConflictCacheRestore/NoBleed、`#3233` W2 商户成员 40904 均继续通过（R3）。
- 不修改既有测试文件；新增测试文件为 `backend/handlers/merchant_member_3808_test.go`。

### D5 证据 runner `scripts/verify-3808.sh`（新增）

- 沿用 `scripts/verify-3804.sh` 结构：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3808`、末行 `verify_lib_finish 3808`；`verify_lib_dirty` 排除 `docs/evidence/3808` 与 `tmp`；支持 `r1|r2|r3|r4|all`；重命令（`go build`/`go test`）经 `heavy-run.sh --scope host --timeout ...`。
- `r1` → `docs/evidence/3808/R1-existing-account-reject.txt`：`cd backend && go test ./handlers -run 'TestMerchantAddMemberExistingIAMReject3808' -count=1 -v`，提取 R1 token 并校验。
- `r2` → `docs/evidence/3808/R2-local-id-mapping-resume.txt`：`cd backend && go test ./handlers -run 'TestMerchantAddMemberLocalIDMapping3808' -count=1 -v`，提取 R2 token 并校验。
- `r3` → `docs/evidence/3808/R3-regression-build.txt`：`cd backend && go build ./...` + `cd backend && go test ./handlers -run 'TestMerchantAddMember.*(3136|3149)|TestCrossMerchant3233MerchantMembers' -count=1`；输出 `R3_GO_BUILD_EXIT=0`、`R3_REGRESSION_EXIT=0`。
- `r4` → `docs/evidence/3808/R4-doc-sync.txt`：只读 grep 静态断言 `docs/spec/api/api.md` 含 `#3808`、`40902`、`40904`、`users.id`、`iam_sub` 与「不允许管理员挂接/不得静默绑定」口径，输出 `R4_API_DOC_CONFLICT_REJECT=1`、`R4_API_DOC_LOCAL_ID=1`、`R4_API_DOC_CROSS_MERCHANT=1`、`R4_DOC_AUDIT_EXIT=0`。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3808.sh all` 生成 R1–R4 产物并写 `docs/evidence/3808/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）与 `docs/evidence/3808/pre-ready-3808.json`。

## 被翻转的既有断言（语义变更强制清单）

本单无既有断言翻转：`#3136`/`#3149` 的「同商户续做 201」「同商户冲突缓存恢复 201」「跨租户 40911/40901」均继续成立（D1 仅在未命中的缺失本地行/跨商户路径改为拒绝），`#3233` W2 仍为 40904。保持不变清单如下：

| 文件:行 | 期望 | 理由 |
|---|---|---|
| `backend/handlers/merchant_member_3136_test.go:389-458` | Retry 幂等 `201/20100` + `already_member=true`；Scope 跨商户 `40911`、登录名冲突 `40901`、同商户续做 `201` | 同商户续做与直绑仍走 `local users.id`（D1/D3），无行为翻转 |
| `backend/handlers/merchant_member_3136_test.go:565-633` | 同租户其它 org 账号 `40901` + `same_merchant=0` + 零写 | `UsernameConflictError` 续做仍要求 `merchantResumeScopeAllowed` |
| `backend/handlers/merchant_member_3149_test.go:120-200` | 冲突分支同商户缓存恢复 `201/20100`、成员 1、不扩散 | 本地行写锚 = `orgA` 时仍走同商户续做（D1），仅追加本地 ID |
| `backend/handlers/cross_merchant_identity_3233_test.go:208-249` | 跨商户直绑 `409/40904`、零成员写、零 IAM bind、审计 1 | 谓词前移后语义不变（D3） |

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `new_users` 命中已存在 IAM 账号时打印 proceeding with binding 并 201 挂接跨商户账号 | 管理员在商户 A「添加管理员」的新建用户表单填写已有账号的邮箱，本地 `users.id != iam_sub` 且归属商户 B | `userResult.Conflict` 分支无条件继续绑定，未调用 #3233 跨商户唯一谓词，未按同商户作用域拒绝 | 既有 #3136/#3149 只覆盖同商户续做，没有跨商户既有 IAM 账号冲突用例 | 商户 `AddMember` 的 `user_ids`/`user_id` 直绑路径与 `UsernameConflictError` 续做分支 | `backend/handlers/merchant_member.go` AddMember 冲突/续做/循环三层守卫 | R1 跨商户用例 fix 前 201/成员 1 → fix 后 409/40904/成员 0；R1 本地无行用例 fix 前伪造行 201 → fix 后 409/40902/零行零写；R3 既有 #3136/#3149/#3233 回归 | 冲突分支强制先解析本地行，拒绝路径零 IAM/本地业务写；#3233 唯一谓词必须早于任何写与 IAM bind |
| 本地无行时伪造 `id=iam_sub` 的本地 `users` 行并写成员 | 请求 `new_users` 命中 IAM 既有账号，本地无对应 `users` 行 | 冲突分支 `db.Create(&models.User{ID: userResult.UserID...})` 把 IAM sub 当本地主键 | 无本地无行用例 | 任意 `new_users` 走 `CreateOrGetUser` 的冲突路径 | 冲突分支删除伪造本地行逻辑，改 40902 拒绝 | R1 本地无行用例修复前 users 行 1/成员 1 → 修复后 users 行 0/成员 0 | 禁止以 IAM sub 创建本地 `users` 行；本地无行 fail-closed 40902 |
| `merchant_members.user_id` 写成 IAM sub 导致后续守卫查不到本地行 | 本地 `users.id != iam_sub` 的账号走冲突分支 | `usersToProcess` 追加 `user_id: userResult.UserID`（IAM sub）而不是 `existingLocal.ID` | #3149 fixture 中 `users.id == iam_sub`，掩盖了 ID 空间差异 | `user_ids` 直绑传入 IAM sub；`AssignRoleTemplateToUserWithToken` 传本地 ID | 冲突分支追加 `existingLocal.ID`；循环统一解析本地行并用 `resolveIAMSub` 调 IAM | R2 同商户续做/直绑断言成员 `user_id == localID` 且 bind 主体 == `iamSub`；修复前成员行 == iamSub → token 0 | 所有绑定路径先把 IAM sub 映射到本地 `users.id`（`id = ? OR iam_sub = ?`），写成员只用本地 ID |
| 跨商户直绑的守卫因本地无行被跳过（fail-open） | `user_ids`/`user_id` 传入 IAM sub 或未知 ID，本地 `users` 无行 | 循环 `Where("id = ?").First(&targetUser)` 失败时 `err == nil` 条件短路，既不做作用域闸门也不拒绝 | 既有 #3233 用例总是先 seed 本地用户行 | `new_users` 冲突分支；`UsernameConflictError` 续做分支 | `usersToProcess` 循环解析失败 fail-closed `409/40911`+need_invite；冲突/续做分支前置跨商户守卫 | R2 本地无行直绑用例修复前 201/成员 1 → 修复后 409/40911/成员 0；R1 修前跨商户守卫未触发 → 修复后 40904 | 守卫失败必须显式 500/409，禁止 `err == nil &&` 短路放行；#3233 谓词位于任何 IAM 调用与本地写之前 |
| 跨商户命中时仍先刷新本地 `users` 缓存（拒绝路径有本地写） | `UsernameConflictError` 续做分支或冲突分支在守卫前 `Updates(users)` | 守卫只放在 `usersToProcess` 循环，晚于 `new_users` 内本地缓存刷新 | 既有 #3149 只断言成功路径刷新，无拒绝路径零写断言 | 冲突分支缓存刷新、续做分支缓存刷新、循环成员创建 | 在刷新缓存前调用 `rejectCrossMerchantIdentity`；冲突分支先校验后刷新 | R1 断言 `USER_UNTOUCHED=1` 且成员 0/IAM 写 0；修复前缓存被刷新/成员写入 → token 0 | 拒绝路径必须在所有写之前完成校验；测试同时断言业务表与 IAM 写计数为 0 |
| 同商户合法续做被误伤（过度收紧） | 本地行写锚 = 本商户 org、账号 pending/deleted、IAM 已有同邮箱账号 | 若直接对 `userResult.Conflict` 一律 409 会破坏 #3136/#3149 的同商户续做 | 如果只加拒绝不做正向回归，会误杀合法续做 | `new_users` 重试幂等、`UsernameConflictError` 续做 | 冲突分支保留 `merchantResumeScopeAllowed` 正向路径并写本地 ID | R2 同商户续做 201/20100、成员 1；R3 #3136/#3149 回归全绿；若误伤则 R2 status !=201 | 拒绝与续做共用同一本地行解析与作用域谓词，新增正负例成对断言 |
| IAM 主体传错（本地 id 当 IAM sub）导致角色模板/绑定失败 | `users.id != iam_sub` 的账号走同商户续做/直绑 | `AssignRoleTemplateToUserWithToken` 用 `userID` 而非 `resolveIAMSub` 结果 | 既有测试 stub 不校验用户 ID 或 fixture 中 id == iam_sub | 商户 `AddMember` 的 bind 与模板分配 | `iamUserID := resolveIAMSub(db, localUserID)` 统一用于 bind 与模板分配 | R2 断言 bind 路径包含 `iamSub`；修复前路径含 `localID` → token 0 | IAM 调用统一经 `resolveIAMSub`；测试对路径断言主体 ID |
| 核心文档未写明冲突分支 409 语义导致口径再次漂移 | 后续实现/前端处理 `new_users` 冲突响应 | `docs/spec/api/api.md` 商户章节只写 40901/40911，缺 40902/40904 与本地 ID 映射 | 文档静态审计未覆盖商户冲突拒绝口径 | 站点成员文档已有 40902 口径，商户文档缺失 | Core Update 先更新 `docs/spec/api/api.md` §12.3.5.2 | R4 静态断言文档含 `#3808`/`40902`/`40904`/`users.id`/`iam_sub`；修复前缺失 → token 0 | 行为变更同步核心 API 文档；R4 作为验收合同行 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `new_users` 命中既有 IAM 账号拒绝：跨商户 40904 / 本地无行 40902，零 IAM 写、零本地业务写（仅审计行） | `backend/handlers/merchant_member.go`、`backend/handlers/merchant_member_3808_test.go`、`scripts/verify-3808.sh` | `bash scripts/verify-3808.sh r1`（真实 gin handler `AddMember` + `ExplicitTenantScope` + 一次性测试库 + IAM stub） | IAM 既有账号 email 与请求一致；本地 `users.id != iam_sub` 且归属他商户（含 active 成员行）/ 本地无行 | backend Go（handlers） | 跨商户：HTTP 409 / code 40904 / 成员 0 / IAM 写 0 / 本地用户未改 / 审计 1；本地无行：HTTP 409 / code 40902 / registered=true / 本地用户行 0 / 成员 0 / IAM 写 0；`R1_CROSS_MERCHANT_STATUS=409` `R1_CROSS_MERCHANT_CODE=40904` `R1_CROSS_MERCHANT_MEMBERS=0` `R1_CROSS_MERCHANT_IAM_WRITES=0` `R1_CROSS_MERCHANT_USER_UNTOUCHED=1` `R1_CROSS_MERCHANT_AUDIT=1` `R1_NO_LOCAL_ROW_STATUS=409` `R1_NO_LOCAL_ROW_CODE=40902` `R1_NO_LOCAL_ROW_USERS=0` `R1_NO_LOCAL_ROW_MEMBERS=0` `R1_NO_LOCAL_ROW_IAM_WRITES=0` `R1_GO_TEST_EXIT=0` | `bash scripts/verify-3808.sh r1` → `docs/evidence/3808/R1-existing-account-reject.txt` |
| R2 同商户续做与直绑：`merchant_members.user_id` 恒为本地 `users.id`、IAM 主体取 `iam_sub`；本地无行直绑 fail-closed 40911 | `backend/handlers/merchant_member.go`、`backend/handlers/merchant_member_3808_test.go`、`scripts/verify-3808.sh` | `bash scripts/verify-3808.sh r2`（真实 gin handler + 一次性测试库 + IAM stub） | 本地行 `id=localID != iam_sub` 且写锚商户 org；`new_users` 命中既有 IAM 账号；`user_ids` 传 `iam_sub`；`user_ids` 未知 ID 本地无行 | backend Go（handlers） | 同商户续做 `201/20100`、成员 1、`member.user_id==localID`、bind 路径含 `iamSub`、本地 active；直绑 iam_sub → 成员 `user_id==localID`；未知 ID → 409/40911 + `need_invite=true`、成员 0、IAM 写 0；`R2_SAME_MERCHANT_STATUS=201` `R2_SAME_MERCHANT_CODE=20100` `R2_SAME_MERCHANT_MEMBERS=1` `R2_SAME_MERCHANT_MEMBER_LOCAL_ID=1` `R2_SAME_MERCHANT_BIND_IAM_SUB=1` `R2_SAME_MERCHANT_LOCAL_ACTIVE=1` `R2_DIRECT_IAM_SUB_STATUS=201` `R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID=1` `R2_MISSING_LOCAL_STATUS=409` `R2_MISSING_LOCAL_MEMBERS=0` `R2_MISSING_LOCAL_IAM_WRITES=0` `R2_GO_TEST_EXIT=0` | `bash scripts/verify-3808.sh r2` → `docs/evidence/3808/R2-local-id-mapping-resume.txt` |
| R3 回归与编译：既有 #3136/#3149/#3233 W2 断言保持，`go build ./...` 通过 | `backend/handlers/merchant_member.go`、`scripts/verify-3808.sh`（回归既有 #3136/#3149/#3233 测试） | `bash scripts/verify-3808.sh r3`（`cd backend && go build ./...` + `cd backend && go test ./handlers -run ... -count=1`） | fix commit 后干净工作树；依赖测试库可用 | backend Go（handlers） | `R3_GO_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` | `bash scripts/verify-3808.sh r3` → `docs/evidence/3808/R3-regression-build.txt` |
| R4 核心文档同步：`docs/spec/api/api.md` §12.3.5.2 写清 40902/40904 拒绝语义、本地 `users.id` 映射与 `iam_sub` IAM 主体 | `docs/spec/api/api.md`、`scripts/verify-3808.sh` | `bash scripts/verify-3808.sh r4`（只读 grep/静态文档断言） | 修后工作树；先文档后代码 | 文档（静态） | `R4_API_DOC_CONFLICT_REJECT=1` `R4_API_DOC_LOCAL_ID=1` `R4_API_DOC_CROSS_MERCHANT=1` `R4_DOC_AUDIT_EXIT=0` | `bash scripts/verify-3808.sh r4` → `docs/evidence/3808/R4-doc-sync.txt` |

### Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | behavior | 真实 gin handler + 测试库断言 HTTP/code/DB/IAM 写计数 |
| R2 | behavior | 真实 gin handler + 测试库断言本地 ID 映射与 IAM 主体 |
| R3 | static | `go build ./...` + 定向既有回归测试（无 UI 行） |
| R4 | static | 只读文档静态断言（非 UI） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 一次性测试库：商户 A（`orgA`）+ 商户 B（`orgB`）；本地用户 `id=localID`、`iam_sub=iamSub`、`tenant_id=orgB`，商户 B 有 active `merchant_members`；IAM stub 既有账号 `{ID: iamSub, Email: 请求 email}`；请求 `POST /api/admin/merchants/:id/members` body `{"new_users":[{"username":"...","email":"同请求","role":"merchant_admin"}]}`；另组：IAM 既有账号但本地无 `users` 行 | `bash scripts/verify-3808.sh r1`（`go test ./handlers -run 'TestMerchantAddMemberExistingIAMReject3808'`，handler `AddMember`） | `docs/evidence/3808/R1-existing-account-reject.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_CROSS_MERCHANT_STATUS=409` `R1_CROSS_MERCHANT_CODE=40904` `R1_CROSS_MERCHANT_MEMBERS=0` `R1_CROSS_MERCHANT_IAM_WRITES=0` `R1_CROSS_MERCHANT_USER_UNTOUCHED=1` `R1_CROSS_MERCHANT_AUDIT=1` `R1_NO_LOCAL_ROW_STATUS=409` `R1_NO_LOCAL_ROW_CODE=40902` `R1_NO_LOCAL_ROW_USERS=0` `R1_NO_LOCAL_ROW_MEMBERS=0` `R1_NO_LOCAL_ROW_IAM_WRITES=0` `R1_GO_TEST_EXIT=0` | 修复前冲突分支继续绑定 → 状态 201 或成员 `>0`；未调用 #3233 谓词 → `R1_CROSS_MERCHANT_CODE!=40904` 或缺审计；伪造本地 `users` 行/以 IAM sub 写成员 → `R1_NO_LOCAL_ROW_USERS!=0` 或 `R1_NO_LOCAL_ROW_MEMBERS!=0`；拒绝路径仍写 IAM/本地 → `R1_*_IAM_WRITES!=0` 或 `USER_UNTOUCHED!=1` |
| R2 | 一次性测试库：商户 A（`orgA`）本地用户 `id=localID != iam_sub=iamSub`、写锚 `orgA`、`status=pending`；IAM stub 既有账号 `{ID: iamSub, Email: 请求 email}`；`new_users` 同邮箱请求；另组 `user_ids:[{"user_id": iamSub,...}]` 同本地行；另组 `user_ids` 传未知 UUID（本地无行） | `bash scripts/verify-3808.sh r2`（`go test ./handlers -run 'TestMerchantAddMemberLocalIDMapping3808'`，handler `AddMember`） | `docs/evidence/3808/R2-local-id-mapping-resume.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_SAME_MERCHANT_STATUS=201` `R2_SAME_MERCHANT_CODE=20100` `R2_SAME_MERCHANT_MEMBERS=1` `R2_SAME_MERCHANT_MEMBER_LOCAL_ID=1` `R2_SAME_MERCHANT_BIND_IAM_SUB=1` `R2_SAME_MERCHANT_LOCAL_ACTIVE=1` `R2_DIRECT_IAM_SUB_STATUS=201` `R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID=1` `R2_MISSING_LOCAL_STATUS=409` `R2_MISSING_LOCAL_MEMBERS=0` `R2_MISSING_LOCAL_IAM_WRITES=0` `R2_GO_TEST_EXIT=0` | 成员行 `user_id` 仍写 IAM sub → `MEMBER_LOCAL_ID=0`；IAM bind 主体传本地 ID → `BIND_IAM_SUB=0`；本地无行直绑仍 201/写成员 → `MISSING_LOCAL_STATUS!=409` 或 `MISSING_LOCAL_MEMBERS!=0`；同商户合法续做被误拒 → `SAME_MERCHANT_STATUS!=201` 或 `MEMBERS!=1` |
| R3 | fix commit 后干净工作树；`backend` Go module 依赖可用；保留既有 #3136/#3149/#3233 测试文件 | `bash scripts/verify-3808.sh r3`（`go build ./...` + 定向 `go test ./handlers -run ... -count=1`） | `docs/evidence/3808/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_GO_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` | 编译失败 → `R3_GO_BUILD_EXIT=1`；#3136 重试/续做、#3149 缓存恢复或 #3233 W2 任一失败 → `R3_REGRESSION_EXIT=1` |
| R4 | 修后 `docs/spec/api/api.md` §12.3.5.2 文档含 #3808 新增口径；先文档后代码 | `bash scripts/verify-3808.sh r4`（只读 grep/静态审计） | `docs/evidence/3808/R4-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_API_DOC_CONFLICT_REJECT=1` `R4_API_DOC_LOCAL_ID=1` `R4_API_DOC_CROSS_MERCHANT=1` `R4_DOC_AUDIT_EXIT=0` | api.md 缺 `#3808`/40902/40904 拒绝语义、缺 `users.id` 映射或 `iam_sub` 主体口径、或仍写冲突后继续绑定 → 对应 token 0 且 `R4_DOC_AUDIT_EXIT=1` |

### Assertions

- **R1**：`R1_CROSS_MERCHANT_STATUS=409`、`R1_CROSS_MERCHANT_CODE=40904`、`R1_CROSS_MERCHANT_MEMBERS=0`、`R1_CROSS_MERCHANT_IAM_WRITES=0`、`R1_CROSS_MERCHANT_USER_UNTOUCHED=1`、`R1_CROSS_MERCHANT_AUDIT=1`、`R1_NO_LOCAL_ROW_STATUS=409`、`R1_NO_LOCAL_ROW_CODE=40902`、`R1_NO_LOCAL_ROW_USERS=0`、`R1_NO_LOCAL_ROW_MEMBERS=0`、`R1_NO_LOCAL_ROW_IAM_WRITES=0`、`R1_GO_TEST_EXIT=0`。用户面语义：`new_users` 命中已有 IAM 账号时不会静默挂接；跨商户返回 #3233 统一文案/40904，其余已注册返回 40902 `registered=true`，拒绝路径零 IAM/本地业务写。
- **R2**：`R2_SAME_MERCHANT_STATUS=201`、`R2_SAME_MERCHANT_CODE=20100`、`R2_SAME_MERCHANT_MEMBERS=1`、`R2_SAME_MERCHANT_MEMBER_LOCAL_ID=1`、`R2_SAME_MERCHANT_BIND_IAM_SUB=1`、`R2_SAME_MERCHANT_LOCAL_ACTIVE=1`、`R2_DIRECT_IAM_SUB_STATUS=201`、`R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID=1`、`R2_MISSING_LOCAL_STATUS=409`、`R2_MISSING_LOCAL_MEMBERS=0`、`R2_MISSING_LOCAL_IAM_WRITES=0`、`R2_GO_TEST_EXIT=0`。语义：合法同商户续做/绑定仍成功且 `merchant_members.user_id` 恒为本地 `users.id`，IAM 主体用 `iam_sub`；本地无行直绑 fail-closed。
- **R3**：`R3_GO_BUILD_EXIT=0`、`R3_REGRESSION_EXIT=0`。
- **R4**：`R4_API_DOC_CONFLICT_REJECT=1`、`R4_API_DOC_LOCAL_ID=1`、`R4_API_DOC_CROSS_MERCHANT=1`、`R4_DOC_AUDIT_EXIT=0`。
- **provenance**：4 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3808` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、无 `-run` 的 `go test` 行；不得使用 `tmp/` 或仓库外路径作为产物；不得以静态 grep 替代 R1/R2 的真实 handler/DB 行为断言。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3808/R1-existing-account-reject.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3808/R2-local-id-mapping-resume.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3808/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3808/R4-doc-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3808.sh r1` | `docs/evidence/3808/R1-existing-account-reject.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；定向用例 `-run TestMerchantAddMemberExistingIAMReject3808` 输出 `R1_CROSS_MERCHANT_STATUS=409` `R1_CROSS_MERCHANT_CODE=40904` `R1_CROSS_MERCHANT_MEMBERS=0` `R1_CROSS_MERCHANT_IAM_WRITES=0` `R1_CROSS_MERCHANT_USER_UNTOUCHED=1` `R1_CROSS_MERCHANT_AUDIT=1` `R1_NO_LOCAL_ROW_STATUS=409` `R1_NO_LOCAL_ROW_CODE=40902` `R1_NO_LOCAL_ROW_USERS=0` `R1_NO_LOCAL_ROW_MEMBERS=0` `R1_NO_LOCAL_ROW_IAM_WRITES=0` `R1_GO_TEST_EXIT=0` | `R1_CROSS_MERCHANT_STATUS=409` `R1_CROSS_MERCHANT_CODE=40904` `R1_CROSS_MERCHANT_MEMBERS=0` `R1_CROSS_MERCHANT_IAM_WRITES=0` `R1_CROSS_MERCHANT_USER_UNTOUCHED=1` `R1_CROSS_MERCHANT_AUDIT=1` `R1_NO_LOCAL_ROW_STATUS=409` `R1_NO_LOCAL_ROW_CODE=40902` `R1_NO_LOCAL_ROW_USERS=0` `R1_NO_LOCAL_ROW_MEMBERS=0` `R1_NO_LOCAL_ROW_IAM_WRITES=0` `R1_GO_TEST_EXIT=0` | 冲突分支继续绑定 → `R1_CROSS_MERCHANT_STATUS!=409` 或 `MEMBERS!=0`；未走 #3233 谓词 → `CODE!=40904` 或缺审计；本地无行仍伪造 `users` 行或写成员 → `R1_NO_LOCAL_ROW_USERS!=0` 或 `MEMBERS!=0`；拒绝路径写 IAM/本地缓存 → `IAM_WRITES!=0` 或 `USER_UNTOUCHED!=1` | dev |
| R2 | `bash scripts/verify-3808.sh r2` | `docs/evidence/3808/R2-local-id-mapping-resume.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；定向用例 `-run TestMerchantAddMemberLocalIDMapping3808` 输出 `R2_SAME_MERCHANT_STATUS=201` `R2_SAME_MERCHANT_CODE=20100` `R2_SAME_MERCHANT_MEMBERS=1` `R2_SAME_MERCHANT_MEMBER_LOCAL_ID=1` `R2_SAME_MERCHANT_BIND_IAM_SUB=1` `R2_SAME_MERCHANT_LOCAL_ACTIVE=1` `R2_DIRECT_IAM_SUB_STATUS=201` `R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID=1` `R2_MISSING_LOCAL_STATUS=409` `R2_MISSING_LOCAL_MEMBERS=0` `R2_MISSING_LOCAL_IAM_WRITES=0` `R2_GO_TEST_EXIT=0` | `R2_SAME_MERCHANT_STATUS=201` `R2_SAME_MERCHANT_CODE=20100` `R2_SAME_MERCHANT_MEMBERS=1` `R2_SAME_MERCHANT_MEMBER_LOCAL_ID=1` `R2_SAME_MERCHANT_BIND_IAM_SUB=1` `R2_SAME_MERCHANT_LOCAL_ACTIVE=1` `R2_DIRECT_IAM_SUB_STATUS=201` `R2_DIRECT_IAM_SUB_MEMBER_LOCAL_ID=1` `R2_MISSING_LOCAL_STATUS=409` `R2_MISSING_LOCAL_MEMBERS=0` `R2_MISSING_LOCAL_IAM_WRITES=0` `R2_GO_TEST_EXIT=0` | 成员 `user_id` 写 IAM sub → `MEMBER_LOCAL_ID=0`；IAM 主体传本地 ID → `BIND_IAM_SUB=0`；本地无行直绑未 fail-closed → `MISSING_LOCAL_STATUS!=409` 或 `MEMBERS!=0`；合法续做被误拒 → `SAME_MERCHANT_STATUS!=201` 或 `MEMBERS!=1` | dev |
| R3 | `bash scripts/verify-3808.sh r3` | `docs/evidence/3808/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`cd backend && go build ./...` 与定向回归 `-run TestMerchantAddMember` 及 `-run TestCrossMerchant3233MerchantMembers` 输出 `R3_GO_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` | `R3_GO_BUILD_EXIT=0` `R3_REGRESSION_EXIT=0` | 编译失败 → `R3_GO_BUILD_EXIT=1`；#3136/#3149/#3233 W2 任一回归失败 → `R3_REGRESSION_EXIT=1` | dev |
| R4 | `bash scripts/verify-3808.sh r4` | `docs/evidence/3808/R4-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；只读文档静态审计输出 `R4_API_DOC_CONFLICT_REJECT=1` `R4_API_DOC_LOCAL_ID=1` `R4_API_DOC_CROSS_MERCHANT=1` `R4_DOC_AUDIT_EXIT=0` | `R4_API_DOC_CONFLICT_REJECT=1` `R4_API_DOC_LOCAL_ID=1` `R4_API_DOC_CROSS_MERCHANT=1` `R4_DOC_AUDIT_EXIT=0` | api.md 缺 `#3808` 或 40902/40904 拒绝语义、缺 `users.id`/`iam_sub` 口径或残留「冲突继续绑定」→ 对应 token 0 且 `R4_DOC_AUDIT_EXIT=1` | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3808 正文与 Owner 期望：`new_users` 遇到已存在 IAM/本地账号不得静默绑定（40902/40901/40904 或引导邀请）；拒绝路径零 IAM 写、零本地业务写；IAM sub 必须映射到本地 `users.id` 后再写 `merchant_members.user_id` 与做跨商户守卫；本地无行/无归属 fail-closed；跨商户复用 #3233 唯一谓词；合法同商户续做/绑定仍成功。
  2. 实现真值（baseline `origin/develop` @ `9035ed304`）：`backend/handlers/merchant_member.go:111-366,438-502,1138-1186`；`backend/handlers/cross_merchant_identity.go:120-285`；`backend/handlers/site_member_common.go:255-286,396-401`；`backend/services/iam_client.go:928-990`。
  3. 端点权威：`backend/main.go` 注册表；本单仅修改已注册的 `POST /api/admin/merchants/:id/members`，不新增/修改路由。`bash scripts/api-endpoint-check.sh --extract` 可核对。
  4. 文档权威：`AGENTS.md` `## Core Documents`；`docs/spec/api/api.md:519-523,619-646,9175-9212`。
  5. 测试基线：`backend/handlers/merchant_member_3136_test.go`（`newIAM3136`/`addMember3136`/`memberCount3136`）、`backend/handlers/merchant_member_3149_test.go`、`backend/handlers/cross_merchant_identity_3233_test.go`（`countRows3233`/`auditCount3233`/`seedCrossMerchantFixture3233`）；`testfixtures.SetupTestDB` 统一夹具入口（禁止自建连接/局部 DDL）。
- **差异核对（只读，baseline `origin/develop` @ `9035ed304`）**：F1–F8 为现状与 Issue 期望差异清单；差异仅落在 `AddMember` 后端 handler + 回归测试 + 核心 API 文档；无迁移/新端点/前端改动。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/admin/merchants/:id/members` | `backend/main.go`；`backend/handlers/merchant_member.go` `AddMember` | 本单修改的 handler 入口：`new_users` 冲突拒绝、跨商户谓词前移、本地 ID 解析与失败关闭 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3808/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **损坏输入拒绝**
  - `userResult.Conflict` 且本地无匹配 `users` 行 → `409/40902`（`registered=true`），不创建本地行、不写成员、不调 IAM 写。
  - 本地 `users` 行存在但 `merchantResumeScopeAllowed` 为假（他商户/共享 tenant 但不同 org）→ `409/40902`（若跨商户谓词命中则为 `409/40904`），零业务写。
  - `usersToProcess` 本地行查询非 NotFound 错误 → `500/50000` fail-closed；NotFound → `409/40911` + `need_invite=true`，零 IAM 写。
  - `CreateOrGetUser` 返回其他错误仍按既有 `bindErrors` 聚合/502 语义，不静默 201（`#3136 RC3` 保持）。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check --extract` / `plan-lint` / `contract-tokens --lint-plan`），未运行 Go 编译/测试/全量 pre-ready/未创建 worktree。
  2. 测试使用一次性测试库（`testfixtures.SetupTestDB`）+ 既有 IAM stub，覆盖真实 gin handler 路由、`ExplicitTenantScope`、GORM 查询与响应码；不模拟 handler 内部函数。盲区：不覆盖真实 IAM 服务（由既有 `iam_integration_test.go` 承担）；本单断言 stub 收到的写调用计数与路径主体 ID。
  3. 测试夹具严格复用 `testfixtures`（遵守测试夹具契约），新增测试文件不引入 `gorm.Open`/局部 DDL/TRUNCATE。
  4. `docs/spec/api/api.md` 为静态文档切片，R4 仅断言关键口径存在与旧「冲突继续绑定」表述消失；语义评审在 review 阶段人工核对。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|---|---|
| D1 | `userResult.Conflict` 分支拒绝语义：本地无行 → `409/40902`（`data.registered=true`，复用 `errAlreadyRegistered`）；本地行存在但跨商户谓词命中 → `409/40904`（仅审计行）；不满足 `merchantResumeScopeAllowed` → `409/40902`；仅同商户行允许续做刷新并按本地 ID 追加 `usersToProcess`；删除以 IAM sub 创建本地 `users` 行 | Architect 已锁定（Issue 期望 + #2025/#2028/#3233 口径） |
| D2 | 拒绝路径零写边界：`users` 缓存刷新、`merchant_members` 写入、IAM bind/模板写一律发生在跨商户谓词与作用域校验之后；#3233 命中仅允许 `audit_logs` 审计行（`writeAuditLog`），与 #3233 既有契约一致（`#3233` 测试断言 `XC_MM_AUDIT=1`、成员/绑定 0） | Architect 已锁定（与 #3233 唯一谓词语义一致；Issue「零本地写」按业务表口径，审计行除外） |
| D3 | `usersToProcess` 循环 fail-closed 与 ID 统一：按 `id = ? OR iam_sub = ?` 解析本地行；本地无行 → `409/40911` + `need_invite=true`；`merchant_members.user_id` 恒为本地 `users.id`；已成员幂等/跨商户谓词/作用域闸门/成员写均使用该本地 ID；IAM bind 与 `AssignRoleTemplateToUserWithToken` 均使用 `resolveIAMSub`（`iam_sub`） | Architect 已锁定（Issue 期望 + #3175 口径） |
| D4 | 同商户续做与既有测试保持：`#3136` Retry/Scope/ResumeScope、`#3149` ConflictCacheRestore/NoBleed、`#3233` W2 断言不翻转；`UsernameConflictError` 同商户续做分支只在本地缓存刷新前补跨商户谓词，其余响应不变 | Architect 已锁定（回归基线与零翻转清单见上） |
| D5 | 测试范围与证据行：新增 `backend/handlers/merchant_member_3808_test.go` 覆盖 R1/R2；R3 只跑定向回归 `-run` 与 `go build ./...`（不做全量 `go test ./...`）；R4 只读文档静态审计；`scripts/verify-3808.sh` 严格 source `verify-lib.sh` + `verify_lib_finish 3808` | Architect 已锁定 |
| D6 | Core Update：先更新 `docs/spec/api/api.md` §12.3.5.2（40902/40904 拒绝、零写、本地 `users.id` 映射、`iam_sub` IAM 主体、#3233 谓词前移），再改代码；不修改 `docs/spec/features.md`/`permissions.md`/`ui/ui.md`/`README.md`/`AGENTS.md` | Architect 已锁定（行为与既有核心口径一致，仅补齐细节） |
| D7 | 选择器/标签登记：`WARN:CHECK_UNKNOWN_TAG status:todo`/`size:M` 为流程/工作量标签；selector 返回 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED` | Architect 已锁定 |
| D8 | 范围边界：不修改前端（#3809）、权限倒置（#3810）、预生产数据清理（#3811）、`site_member_common.go`（其冲突分支已 40902；其 `AssignRoleTemplate` 本地 ID 漂移记录为观察项不扩 scope）；不涉及 DB 迁移/新表/新端点 | Architect 已锁定（避免跨单扩张） |

## Out of Scope

- 不修改前端 `frontend-pc/src/components/MerchantMemberManagement.jsx` 的重复检测/按钮阻断（#3809）、权限倒置/菜单/路由权限矩阵（#3810）、预生产脏数据清理（#3811）；本单只保证后端拒绝语义正确，前端由对应单消费。
- 不修改 `backend/handlers/site_member_common.go` 与 `site_member.go`（站点成员冲突分支已返回 40902、#3233 W1 已在 core 内；站点路径的 `AssignRoleTemplate` 本地 ID 漂移不是本单核心，记录为观察项，另立跟进单前不在此修改）。
- 不修改 `backend/services/iam_client.go` 的 `CreateOrGetUser`/`scanUserConflicts` 语义；不在商品/订单/技师/邀请等其他 #3233 写入入口做扩展改动（复用既有 `rejectCrossMerchantIdentity`/`otherMerchantIdentities` 唯一谓词）。
- 不修改 `UpdateMemberRole`、`RemoveMember`、`ListMembers` 及 merchant transfer-ownership 流程；不新增/修改 API 路由、错误码编号、DB 模型/迁移/SQL。
- 不修改 `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`README.md`、`AGENTS.md` 与历史 `docs/evidence/**` 快照；不修改既有 `#3136`/`#3149`/`#3233` 测试文件。
- 不运行全量 `go test ./...` / 全量 pre-ready / 预生产部署；真机/预生产回评归 acceptance 阶段人工确认，不作为 `/work` 未完成项。

### Workload

- Size: M
- Basis: 1 个后端 handler 文件（`merchant_member.go`：冲突分支拒绝 + 续做/循环守卫与 ID 映射 + IAM sub 统一）+ 1 个新增 Go 测试文件（R1/R2 多场景）+ 1 个核心文档（api.md §12.3.5.2）+ 1 个 verify runner（4 行合同/R1–R4 产物）+ plan/evidence/pre-ready 元数据；无 DB 迁移/新端点/前端改动；重命令仅定向 `go test -run` 与 `go build ./...`。
- Confidence: high（缺陷路径、既有 #3136/#3149/#3233 夹具与核心文档口径均已只读核对；新增测试可复用现有 harness）。

### Files（变更文件清单）

- `backend/handlers/merchant_member.go`
- `backend/handlers/merchant_member_3808_test.go`
- `docs/spec/api/api.md`
- `scripts/verify-3808.sh`
- `docs/evidence/3808/plan.md`
- `docs/evidence/3808/R1-existing-account-reject.txt`
- `docs/evidence/3808/R2-local-id-mapping-resume.txt`
- `docs/evidence/3808/R3-regression-build.txt`
- `docs/evidence/3808/R4-doc-sync.txt`
- `docs/evidence/3808/evidence.json`
- `docs/evidence/3808/pre-ready-3808.json`

*Model: DeepSeek V4.1 Flash 1214*

