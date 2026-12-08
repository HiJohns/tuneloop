## Accepted Plan (Rev 2)

Issue: #3178 — [Follow-up of #3176] PUT /api/admin/users/:id/permissions 以本地 users.id 写 IAM 客户权限位（#2826 同文件漏项）
Checks-Index: v1
Tags: bug, code:go

> 选择器：`bash scripts/select-checks.sh --tags "bug,backend,iam,code:go" --files "backend/handlers/permission_manage.go,backend/handlers/perm_iam_subject_3178_test.go,scripts/verify-3178.sh,docs/spec/api/api.md" --list`
> 返回 `light-heavy`、`verification-matrix`、`plan-completeness`、`frontend-diag`、`enum-validation`（baseline 全含）。
> `WARN:CHECK_UNKNOWN_TAG backend` / `WARN:CHECK_UNKNOWN_TAG iam`：本仓未登记这两个标签，本单不使用它们做任何门禁判定。
> `SKIP:CHECK_NOT_SELECTED frontend-diag`：本单零前端改动，Issue 正文不含 JS runtime error 关键词。
> `SKIP:CHECK_NOT_SELECTED enum-validation`：无新增/修改枚举、常量或命名约束。
> `SKIP:CHECK_NOT_SELECTED core-doc-check`：改为内联执行 —— `docs/spec/api/api.md` §10.5 只补一条既有口径的**显式声明**（见 `## Core Update`），无契约变更、无字段/端点增删。

## 现状核对（Analyze 只读扫描，无构建/测试）

| 能力 | 现状 | 位置 |
|---|---|---|
| 端点与守卫 | `permRequired.PUT("/admin/users/:id/permissions")`，组守卫 `RequireSysPerm(SysPermPermissionCreate)`（bit **27**） | `backend/main.go:941-946`、`backend/middleware/permissions.go:51` |
| 谁持有 bit 27 | 仅 `merchant_admin` 模板含 27（`site_admin` 只有 15/16/17，`namespace_admin`/`sys_admin` 只有 5-9/15-19）→ 该端点**只有商户级管理员**能调用 | `backend/services/role_templates.go:17-46` |
| 当前 IAM 主体 | `userID := c.Param("id")`（本地 `users.id` / 或历史 `iam_sub`），原样传给 `SetUserCustomerPermissions` | `backend/handlers/permission_manage.go:113-140` |
| 当前 IAM 组织 | `orgID := middleware.GetOrgID(ctx)` = **调用者** JWT `oid`（商户根组织） | `backend/handlers/permission_manage.go:115`、`backend/middleware/iam.go:476-481` |
| 同文件已修口径（对照） | `SetUserRole` 先按 `users.id` 取 `iam_sub`（含 `iam_sub` 反查与 `site_members` join 兜底），并用**目标用户** `users.OrgID` 覆盖 `orgID` | `backend/handlers/permission_manage.go:155-190`（#2826 / #690 v4） |
| 唯一主体 resolver | `resolveIAMSub(db, localUserID)`：命中 `users.iam_sub` 即用，查不到回退原值 | `backend/handlers/member_invite_2114.go:87-95`（4 个调用方） |
| 归属（组织）派生 | `effectiveOrgID(db, ctx, user)`：优先 `users.org_id`（nil UUID 视为缺失），否则按 `site_members → sites.org_id` 最早 active 行派生；派生不出返回空串 | `backend/handlers/user_staff.go:989-1022`（#2527 D3，4 个调用方） |
| 本地写入 | `UPDATE site_members SET cus_perm_codes = ? ... AND site_members.user_id = ?`（本地 id + 租户作用域；IAM 成功后才执行） | `backend/handlers/permission_manage.go:141-146` |
| IAM 侧语义 | `SetUserCustomerPermissions` 要求 `(user, org)` 存在 **active** `user_org_relations` 行，否则 `404 user-org relation not found`（pending 用户被排队 200） | beaconiam `internal/handler/customer_permission_handler.go:244-265` |
| IAM 侧生效口径 | 登录时 `cus_perm` 在**该用户的登录组织**计算：取唯一非 `member` 的关系组织；`role == "member"` 的关系直接返回 0（影子关系不承载权限） | beaconiam `internal/auth/handler.go:288-340`、`internal/service/permission_calc.go:19-23` |
| 数据形态（预生产快照，只读） | `site_members` 13 行；`u.id = sm.user_id` 命中 13；`u.iam_sub = sm.user_id` 命中 4；`iam_sub` 非空且 `id <> iam_sub` 的成员 **9** | 只读查询（见 `## Input Truth & Tool Preflight`） |

**缺陷闭环（为什么必须同时修主体与组织）**：

1. 主体：9/13 成员 `users.id != iam_sub`，把本地 id 当 IAM 主体 → `404` → handler 返回 `500/50000 failed to set permissions: ...`；
2. 组织：唯一能调用该端点的 `merchant_admin` 的 `oid` 是**商户根组织**（预生产实例：`bfce6c6d-...`），而成员的登录组织是**网点组织**（`a5eb38d4-...`）。IAM 覆盖写落在调用者组织时，要么没有关系行（404），要么落在 `role=member` 的影子关系上 —— 而登录计算对 `member` 关系直接返回 0（beaconiam `permission_calc.go:19-23`），即使写入成功，配到的权限**永远不会生效**（静默无效，比报错更难排查）；
3. 因此只改主体仍会让「给成员配数据权限」整体失败，本单把两者一并钉到目标成员身上（与 `SetUserRole` 的 #690 v4 口径一致）。

**本单不修（另立 Issue）**：`GET /api/admin/users` 列表用 `u.iam_sub = sm.user_id` join，导致以上 9 个成员在列表里根本不可见 → **#3179**（本单的 UI 可达性前置，已创建）。

## 变更设计（实现前锁定）

### D1 主体：复用 `resolveIAMSub`，不写第二处回退

```go
// #3178：IAM 主体 = users.iam_sub（本地 users.id 只用于本地写入）。
// 路径参数既可能是本地 users.id（新行），也可能是已是 iam_sub（历史行）；
// resolveIAMSub 命中 users.id 即返回 iam_sub，未命中回退原值 → 两种形态都正确。
iamUserID := resolveIAMSub(h.db, userID)
```

`resolveIAMSub` 是仓内唯一 resolver（`member_invite_2114.go:87`，4 个调用方）。禁止内联 `targetUser.IAMSub` 再写一段 fallback（那正是 #2826/#3175/#3176/#3178 反复出现的成因类型）。

### D2 组织：取**目标成员**的归属组织，不用调用者的 JWT org

```go
// 目标用户既可能按本地 id 命中，也可能是历史行（路径参数 = iam_sub）→ 反查一次。
var targetUser models.User
if err := h.db.Where("id = ? AND deleted_at IS NULL", userID).First(&targetUser).Error; err != nil {
    if err2 := h.db.Where("iam_sub = ? AND deleted_at IS NULL", userID).First(&targetUser).Error; err2 != nil {
        targetUser = models.User{} // 未知 id：保持现状（不做本地拒绝），由 IAM 报错
    }
}
if targetUser.ID != "" {
    resolvedOrg, orgErr := effectiveOrgID(h.db, c.Request.Context(), &targetUser)
    if orgErr != nil { /* 500/50000 failed to resolve user organization: ... */ }
    if resolvedOrg == "" { /* 400/40002 账号归属缺失，请先补全成员关系 */ }
    orgID = resolvedOrg
}
```

- 复用 `effectiveOrgID`（#2527 D3 唯一归属派生出口），不新写「users.org_id / site_members」推导；
- 优先 `users.org_id`（与登录组织一致：`merchant_staff` 的缓存 org 就是商户组织；`site_member` 的缓存 org 是网点组织，预生产实测 10/13 行 `users.org_id = sites.org_id`）；
- `users.org_id` 为 nil UUID 时按 membership 派生（`user_staff.go:989-1022` 既有语义）。

### D3 归属缺失 → 显式 `400/40002`，不用调用者组织兜底

`effectiveOrgID` 返回空串（无 `users.org_id` 且无 active `site_members` 行）时**不得**退回调用者 org：落在 `role=member` 影子关系上的覆盖写会被登录计算直接忽略（`permission_calc.go:19-23`），属静默无效。与 #2527 R6/R7 的既有处置一致：显式拒绝，文案可行动。

### D4 本地写入与响应形状不变

`site_members.cus_perm_codes` 仍按**本地** `users.id` + 租户作用域更新；响应 `20000 permissions updated, will take effect on next login`、失败码 `500/50000` 均不变（`docs/spec/api/api.md` §10.5 已冻结）。IAM 调用仍在本地写之前，失败即返回、不写本地。

### D5 历史形态（路径参数已是 `iam_sub`）

`site_members.user_id` 存在历史 `iam_sub` 形态（列表 join 按 `iam_sub` 命中 4 行可证）。此时：

- 主体：`resolveIAMSub` 未命中 `users.id` → 回退原值 = 正确的 IAM 主体；
- 组织：按 `users.iam_sub = 路径参数` 反查目标行再派生（D2 的 `err2` 分支）；
- 本地写：`WHERE site_members.user_id = <原值>` 与历史行一致（无需转换）。

### D6 无 schema / 无迁移 / 无端点变化

不改表、不迁移、不新增路由；`docs/spec/api/api.md` 只补既有口径的显式声明（`## Core Update`）。

### D7 邻居检查（本单只修 `SetUserPermissions`）

| 调用点 | 主体/组织实参 | 判定 |
|---|---|---|
| `permission_manage.go:140`（本单） | 本地 id + 调用者 org | **本单修复** |
| `confirmation_session.go:533/538/545` | `session.UserID` | #3176（已出计划，`status:accepted`），本单不改 |
| `transit_site_admin.go:583`（`RemoveTransitSiteMember` unbind） | `member.UserID` | 同源，另立 #3177 范围，本单不改 |
| `site_member_common.go:422`、`merchant_member.go:466` | `userID` | #3175 已修（`5daef4c57` 在 `origin/develop`），本单不改 |
| `permission_manage.go:56-70`（`ListUsers` join） | `sm.user_id` 当 `iam_sub` | 同源，另立 **#3179**，本单不改 |
| `user_staff.go:812/965/1089`、`bulk_import_accounts.go:322` | IAM sub / IAM 返回值 | 正确，不动 |

## Input Truth & Tool Preflight

- **source of truth（三级区分，禁止混用）**：
  - 本地主键 = `users.id`（`site_members.user_id`、`site_members.cus_perm_codes`、响应/路径参数）；
  - IAM 主体 = `users.iam_sub`（beaconiam `users.id`；由 `resolveIAMSub` 唯一解析）；
  - IAM 组织 = 目标成员的登录组织（`effectiveOrgID` 派生；beaconiam 登录 `resolveUserOrg` 取值口径）。
- **差异核对（本次已执行，只读）**：
  - `site_members` 形态：`SELECT count(*) FILTER (...)` 按 `u.id` / `u.iam_sub` 两种 join 统计 → 预生产 13/13 vs 4/13，`id <> iam_sub` 9 行；开发库 2/2 vs 0/2；
  - IAM 语义：静态阅读 `~/beaconiam`（`customer_permission_handler.go:244-265`、`auth/handler.go:288-340`、`service/permission_calc.go:19-23`），本单不改 IAM 侧代码；
  - 端点存在性：`bash scripts/api-endpoint-check.sh --check` → `OK=2 UNKNOWN=0`（`PUT /api/admin/users/:id/permissions`、`GET /api/admin/users`）。
- **损坏输入拒绝规则**：
  - 未知 `users.id`（既非本地行也非 `iam_sub`）→ 本地不做新判定，主体原样传 IAM（今日行为不变，IAM 报错 → `500/50000`）；
  - `users.org_id` 为 nil UUID 且无 active membership → `400/40002`（D3），**不**把 nil UUID / 调用者 org 发给 IAM；
  - `effectiveOrgID` 查库错误 → `500/50000`，不继续调用 IAM。
- **工具与盲区**：本单为后端定向用例 + 静态扫描，无抽取/AST 工具。已知盲区：① 静态 `grep` 只能证明「调用式不再出现」，不能证明运行时主体（由 R1/R4 的真实 handler 入口 + fake IAM 路径记录覆盖）；② fake IAM 不实现 beaconiam 的关系校验，故「组织是否与成员登录组织一致」由测试断言 org，而非由 fake 拒绝；③ 预生产只读统计是**形态采样**（13 行），不是全量保证 —— 历史行形态由 D5 的兼容分支兜底。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 本地 id ≠ iam_sub 的成员配权：IAM 主体 = `iam_sub`、组织 = 该成员归属组织，本地缓存同时更新 | `backend/handlers/permission_manage.go`、`backend/handlers/perm_iam_subject_3178_test.go` | `PUT /api/admin/users/:id/permissions`；命令 `bash scripts/verify-3178.sh r1` | 商户级管理员（cus_perm 含 requested codes）+ 目标 `users{ID: localUUID, IAMSub: iamUUID, OrgID: siteOrg}` + `site_members{user_id: localUUID}` + 管理员 org = `merchantOrg ≠ siteOrg` | backend | `200/20000`；fake IAM 记录的主体命中 `iam_sub`、本地 id 命中 0；组织命中 `siteOrg`、`merchantOrg` 命中 0；`site_members.cus_perm_codes` 已写入两码 | `bash scripts/verify-3178.sh r1` 产出 `docs/evidence/3178/R1-subject-org.txt` |
| R2 IAM 写失败时本地缓存不得被写、错误必须透传（禁止先写本地再报错） | `backend/handlers/permission_manage.go`、`backend/handlers/perm_iam_subject_3178_test.go` | 同 R1；命令 `bash scripts/verify-3178.sh r2` | 同 R1，fake IAM 令 customer-permissions 返回 404 `user-org relation not found` | backend | `500/50000` 且 message 含 IAM 原文（不吞错）；`site_members.cus_perm_codes` 保持空；主体仍为 `iam_sub` | `bash scripts/verify-3178.sh r2` 产出 `docs/evidence/3178/R2-iam-failure.txt` |
| R3 回归：本地 id == iam_sub 且组织可解析的既有账号行为不变 | `backend/handlers/permission_manage.go`、`backend/handlers/perm_iam_subject_3178_test.go` | 同 R1；命令 `bash scripts/verify-3178.sh r3` | `users{ID: sameUUID, IAMSub: sameUUID, OrgID: callerOrg}` + 管理员 org = `callerOrg` | backend | `200/20000`；主体命中该 id（无额外 id）；组织命中 `callerOrg` | `bash scripts/verify-3178.sh r3` 产出 `docs/evidence/3178/R3-equal-id-org.txt` |
| R4 历史形态：路径参数已是 `iam_sub` 时主体原样、组织按 `iam_sub` 反查目标行派生 | `backend/handlers/permission_manage.go`、`backend/handlers/perm_iam_subject_3178_test.go` | 同 R1；命令 `bash scripts/verify-3178.sh r4` | `site_members{user_id: iamUUID}` + `users{ID: otherLocalUUID, IAMSub: iamUUID, OrgID: siteOrg}`，`users` 中无 ID = `iamUUID` 的行 | backend | `200/20000`；主体命中输入值本身；组织命中 `siteOrg` | `bash scripts/verify-3178.sh r4` 产出 `docs/evidence/3178/R4-legacy-iamsub-path.txt` |
| R5 既有用例族回归（绑定文案 2604 / 角色 fail-fast 2461 / pending 顺延 2816） | `backend/handlers/permission_manage.go`、`backend/handlers/perm_iam_subject_3178_test.go` | 定向用例族（`-run` 选择器在 runner 内）；命令 `bash scripts/verify-3178.sh r5` | 既有夹具（`TestBindErrorMessages2604`、`TestPermissionManageSetUserRoleFailFast_2461`、`TestSetUserRolePendingDefers2816`） | backend | 三个用例全 PASS（`R5_EXIT=0`、`R5_PASS_COUNT=3`）；`40002` 绑定文案与 #2816 顺延语义不变 | `bash scripts/verify-3178.sh r5` 产出 `docs/evidence/3178/R5-existing-suite.txt` |
| R6 静态残留扫描：handler 内不再把本地 id 当 IAM 主体，且本地写入仍用本地 id | `backend/handlers/permission_manage.go`、`scripts/verify-3178.sh` | 只读源码扫描；命令 `bash scripts/verify-3178.sh r6` | 修后 `permission_manage.go` | backend | `SetUserCustomerPermissions(orgID, userID` 命中 0；`resolveIAMSub(h.db, userID)` 命中 1；`UPDATE site_members SET cus_perm_codes` 命中 1（本地写入保留本地 id） | `bash scripts/verify-3178.sh r6` 产出 `docs/evidence/3178/R6-residual-scan.txt` |
| R7 编译与编译冒烟 | `backend/handlers/perm_iam_subject_3178_test.go` | 命令 `bash scripts/verify-3178.sh r7`（runner 内 `cd backend` 后执行全包构建 + `-run '^$'` 编译冒烟，经 host 锁） | 修后工作树 `backend` 模块 | backend | 两条命令退出码均为 0 | `bash scripts/verify-3178.sh r7` 产出 `docs/evidence/3178/R7-build-compile-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `testfixtures.SeedTenantFK` + `sites{tenant, org_id: siteOrg}` + `users{ID: localUUID, IAMSub: iamUUID, OrgID: siteOrg, Status: active}` + `site_members{tenant, site, user_id: localUUID, cus_perm_codes: NULL}`；fake IAM（记录 PUT 路径的 org/uid，恒 200） | `PermissionManageHandler.SetUserPermissions`（`PUT /api/admin/users/:id/permissions`） | `docs/evidence/3178/R1-subject-org.txt` |
| R2 | 同 R1，fake IAM 令 customer-permissions 返回 404 `{"error":"user-org relation not found"}` | 同 R1（失败分支） | `docs/evidence/3178/R2-iam-failure.txt` |
| R3 | `users{ID == IAMSub == sameUUID, OrgID: callerOrg}` + `site_members{user_id: sameUUID}`；管理员 ctx org = `callerOrg` | 同 R1 | `docs/evidence/3178/R3-equal-id-org.txt` |
| R4 | `users{ID: otherLocalUUID, IAMSub: iamUUID, OrgID: siteOrg}` + `site_members{user_id: iamUUID}`（历史形态：本地行 id 与 `iam_sub` 不同） | 同 R1（路径参数 = `iamUUID`） | `docs/evidence/3178/R4-legacy-iamsub-path.txt` |
| R5 | 既有夹具（#2604 绑定文案表、#2461 fail-fast、#2816 pending 顺延） | 既有用例入口（同一 handler 包） | `docs/evidence/3178/R5-existing-suite.txt` |
| R6 | 修后工作树的 `backend/handlers/permission_manage.go` | 源码扫描（无运行时入口） | `docs/evidence/3178/R6-residual-scan.txt` |
| R7 | 修后工作树 `backend` 模块 | `go build ./...` + 包级编译冒烟（`-run '^$'`） | `docs/evidence/3178/R7-build-compile-smoke.txt` |

### Assertions

- R1：`R1_STATUS=200`、`R1_CODE=20000`、`R1_SUBJECT_IS_IAMSUB=1`、`R1_SUBJECT_IS_LOCAL=0`、`R1_ORG_IS_USER=1`、`R1_ORG_IS_ADMIN=0`、`R1_LOCAL_UPDATED=1`、`R1_OK=1`。
  负例：customer-permissions 路径主体出现本地 id，或组织出现 `merchantOrg`，或 `site_members.cus_perm_codes` 未写入 → 本行判红。
- R2：`R2_STATUS=500`、`R2_CODE=50000`、`R2_SUBJECT_IS_IAMSUB=1`、`R2_LOCAL_UNCHANGED=1`、`R2_OK=1`。
  负例：返回 2xx，或本地 `cus_perm_codes` 被写入，或 message 丢失 IAM 原文 → 判红。
- R3：`R3_STATUS=200`、`R3_CODE=20000`、`R3_SUBJECT_IS_EXPECTED=1`、`R3_ORG_IS_EXPECTED=1`、`R3_OK=1`。
  负例：主体被解析成别的值，或组织不等于该账号归属组织 → 判红。
- R4：`R4_STATUS=200`、`R4_SUBJECT_IS_INPUT=1`、`R4_ORG_IS_USER=1`、`R4_OK=1`。
  负例：主体被改写（如回退成空串/`otherLocalUUID`），或组织退回管理员 org → 判红。
- R5：`R5_EXIT=0`、`R5_PASS_COUNT=3`、`R5_OK=1`。
  负例：#2604/#2461/#2816 任选用例被本次改动打断（非 0 或 PASS 计数 < 3）→ 判红。
- R6：`R6_LOCAL_SUBJECT_HITS=0`、`R6_RESOLVER_CALLS=1`、`R6_LOCAL_WRITE_HITS=1`、`R6_OK=1`。
  负例：仍有 `SetUserCustomerPermissions(orgID, userID`，或 resolver 调用缺失，或本地写入被改成 `iamUserID` → 判红。
- R7：`R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1`。
  负例：任一命令非 0 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）；证据须在 fix commit 之后生成，按 r1→r7 连跑两遍（首遍兄弟 artifact 未落盘时对账 FAIL 属预期，第二遍必须 PASS）。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20 反向校验）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3178/R1-subject-org.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3178/R2-iam-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3178/R3-equal-id-org.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3178/R4-legacy-iamsub-path.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3178/R5-existing-suite.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3178/R6-residual-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3178/R7-build-compile-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 商户管理员在「成员与权限」给成员配权 → `500/50000 failed to set permissions: ... user-org relation not found` | 目标成员 `users.id != users.iam_sub`（自注册/历史/pending） | `SetUserCustomerPermissions(orgID, userID)` 用本地 id 当 IAM 主体 | 该 handler 只有 #2604 的绑定文案用例（`{}` body → 40002），**从不到达 IAM 调用**；无任何用例断言 IAM 路径主体 | `permission_manage.go:140` | 调用点（`resolveIAMSub`） | R1 修前红（主体 = 本地 id）→ 修后绿 | R1 固定「本地 id ≠ iam_sub」形态；R6 静态残留扫描 |
| 主体改对了仍失败 / 写成功但权限不生效 | 调用者是 `merchant_admin`（org = 商户根），成员登录组织是网点组织 | 组织取调用者 JWT `oid`，不是目标成员归属 | 无组织断言；fake IAM 不会校验 org 语义 | `permission_manage.go:115` | 同一调用点（`effectiveOrgID`） | R1 修前红（org = merchantOrg）→ 修后绿 | G0/R1 断言 org；`## Decision Lock` D2 固化口径 |
| 覆盖写落在 `role=member` 影子关系 → 登录后权限仍为 0（静默无效） | 目标用户只在商户根组织有 `member` 关系 | 组织猜成调用者 org 时，IAM 允许写但登录计算对 `member` 关系直接返回 0 | 无「写入组织 == 登录组织」断言 | `confirmation_session.go`（#3176） | 目标成员组织派生 | R1/R4 断言 org；R3 覆盖等值场景 | api.md 显式声明（`## Core Update`） |
| 失败后本地缓存与 IAM 不一致 | IAM 写失败 | 若先写本地再调 IAM 会留下脏缓存 | 无失败路径用例 | `permission_manage.go:141-146` | 保持 IAM-first，失败即 return | R2 修前若先写本地则红 → 修后绿 | R2 断言 `cus_perm_codes` 未写 |
| 修复漂移成第二个 resolver / 第二套归属推导 | 后续再有人需要解析 iam_sub / org | 内联 fallback 会形成两套语义（#2826/#3175/#3176 的成因） | 无「单 resolver」断言 | `member_invite_2114.go:87`、`user_staff.go:989` | 复用既有两个 helper | R6 断言 `resolveIAMSub` 调用存在且无本地 id 直传 | 计划 D1/D2 锁定「单出口」 |
| 历史行（`site_members.user_id` = `iam_sub`）被改坏 | 早期数据形态 | 只按 `users.id` 解析会拿不到组织 | 无历史形态用例 | `permission_manage.go:56-70`（列表 join 可见 4 行此形态） | D5 的反查分支 | R4 修前若强依赖 `users.id` 则红 → 修后绿 | R4 固化兼容语义 |
| 归属缺失行把 nil UUID / 调用者 org 发给 IAM | `users.org_id` 为 nil UUID 且无 membership | 无归属判定，直接复用 `GetOrgID` | 无空归属用例 | `user_staff.go:989-1022`（#2527 同类） | D3 显式 40002 | 计划锁定；R2 覆盖 IAM 失败透传 | api.md 声明「归属缺失显式拒绝」 |
| 同类缺陷在第五/第六处继续复现 | 列表 join、中转移除 unbind | id 混用家族尚未清零 | 均无用例断言主体/join | `permission_manage.go:56-70`、`transit_site_admin.go:583` | **不在本单**（#3179 / #3177） | N/A（本单不修） | D7 邻居检查表逐条判定，禁止「只修一处」 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3178.sh r1` | `docs/evidence/3178/R1-subject-org.txt` | 退出码 0 + `verify_lib_finish` 对账 + 定向用例 PASS | `R1_STATUS=200`、`R1_CODE=20000`、`R1_SUBJECT_IS_IAMSUB=1`、`R1_SUBJECT_IS_LOCAL=0`、`R1_ORG_IS_USER=1`、`R1_ORG_IS_ADMIN=0`、`R1_LOCAL_UPDATED=1`、`R1_OK=1` | 主体出现本地 id，或组织出现管理员 org，或本地缓存未写入 → FAIL | dev |
| R2 | `bash scripts/verify-3178.sh r2` | `docs/evidence/3178/R2-iam-failure.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R2_STATUS=500`、`R2_CODE=50000`、`R2_SUBJECT_IS_IAMSUB=1`、`R2_LOCAL_UNCHANGED=1`、`R2_OK=1` | 返回 2xx，或本地缓存被写，或错误原文被吞 → FAIL | dev |
| R3 | `bash scripts/verify-3178.sh r3` | `docs/evidence/3178/R3-equal-id-org.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R3_STATUS=200`、`R3_CODE=20000`、`R3_SUBJECT_IS_EXPECTED=1`、`R3_ORG_IS_EXPECTED=1`、`R3_OK=1` | 主体或组织与既有账号归属不一致 → FAIL | dev |
| R4 | `bash scripts/verify-3178.sh r4` | `docs/evidence/3178/R4-legacy-iamsub-path.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R4_STATUS=200`、`R4_SUBJECT_IS_INPUT=1`、`R4_ORG_IS_USER=1`、`R4_OK=1` | 主体被改写，或组织退回管理员 org → FAIL | dev |
| R5 | `bash scripts/verify-3178.sh r5` | `docs/evidence/3178/R5-existing-suite.txt` | 退出码 0 + 用例族 PASS 计数 | `R5_EXIT=0`、`R5_PASS_COUNT=3`、`R5_OK=1` | 既有用例被打断（非 0 或 PASS < 3）→ FAIL | dev |
| R6 | `bash scripts/verify-3178.sh r6` | `docs/evidence/3178/R6-residual-scan.txt` | 退出码 0 + 三组命中计数相等 | `R6_LOCAL_SUBJECT_HITS=0`、`R6_RESOLVER_CALLS=1`、`R6_LOCAL_WRITE_HITS=1`、`R6_OK=1` | 任一命中数不符（仍直传本地 id / 本地写入被改）→ FAIL | dev |
| R7 | `bash scripts/verify-3178.sh r7` | `docs/evidence/3178/R7-build-compile-smoke.txt` | 退出码 0 + 两条命令退出码相等 | `R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1` | 编译或编译冒烟非 0 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库 + httptest fake IAM，生产 handler 入口 `SetUserPermissions`） |
| R2 | backend | 同 R1（IAM 404 注入 → 失败分支，本地不写） |
| R3 | backend | 同 R1（`id == iam_sub` 且组织可解析的回归形态） |
| R4 | backend | 同 R1（历史 `iam_sub` 路径形态） |
| R5 | backend | 既有用例族回归（`-run` 定向，builder 内） |
| R6 | static | 源码只读扫描（`grep -F` 命中计数）；非用户面行，不涉及 `E_UI_EVIDENCE` |
| R7 | backend | 全包构建 + 包级编译冒烟（`-run '^$'`） |

### 实现要点（供 /work 直接执行）

1. `backend/handlers/permission_manage.go`：`SetUserPermissions` 内按 D1/D2/D3 解析 `iamUserID` 与目标组织；`SetUserCustomerPermissions(orgID, iamUserID, ...)`；日志同时打印 `local=` 与 `iam=`、`org=` 与 `org_src=target|admin`；本地 `UPDATE site_members ... user_id = ?` 保持本地 `userID`。
2. `backend/handlers/perm_iam_subject_3178_test.go`（新文件）：httptest fake IAM（客户令牌、权限版本递增两个辅助路由 + beaconiam 客户权限位路由 `/api/v1/organizations/{org}/users/{uid}/customer-permissions`；记录 org/uid；可注入 404）；`services.SetIAMInternalURLForTesting` + `t.Cleanup` 复位；`services.NewIAMClient()` + `services.NewPermissionRegistry()`；`testfixtures.SetupTestDB` / `SeedTenantFK` / `UniqueIAMSub`；gin 路由 `PUT /api/admin/users/:id/permissions`，中间件注入 tenant / org（管理员）/ cus_perm（requested codes 的位图）；测试内 `fmt.Printf("#3178 NAME=<int>\n", ...)` 输出契约 token（runner 用 `grep -oE '#3178 NAME=[0-9]+'` 采集）。
3. `scripts/verify-3178.sh`（新文件）：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3178`、末行 `verify_lib_finish 3178`；模式 `r1..r7`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；只跑 `-run` 定向与 `-run '^$'` 编译冒烟（禁全量）；测试库由环境提供（`POSTGRES_*` / `TUNELOOP_TEST_DB`），不可达必须非 0（禁 skip）。
4. `docs/spec/api/api.md` §10.5：按 `## Core Update` 追加显式声明。

## Decision Lock

| ID | 决策 | 决策者 | 理由 | 状态 |
|---|---|---|---|---|
| **D1** 主体复用 `resolveIAMSub`，不内联第二套回退 | Architect | 仓内唯一 resolver（4 调用方）；内联 `targetUser.IAMSub` 会形成两套语义，重演 #2826/#3175/#3176 成因 | 已锁定：R1/R4/R6 断言 |
| **D2** 组织取目标成员归属（`effectiveOrgID`），不取调用者 JWT org | Architect | 唯一可调用角色 `merchant_admin` 的 org 是商户根，成员的登录组织是网点组织；IAM 覆盖写必须落在登录组织才会被 `CalcUserCusPerm` 读到（beaconiam `permission_calc.go:19-23`、`auth/handler.go:288-340`） | 已锁定：R1/R3/R4 断言 |
| **D3** 归属缺失（`effectiveOrgID` 返回空）→ `400/40002`，不回退调用者 org | Architect | 回退会写到 `role=member` 影子关系并静默无效；与 #2527 R6/R7「不把 nil UUID 当组织发出去」一致 | 已锁定：api.md 声明 + R2 覆盖失败透传 |
| **D4** 本地写入与响应形状不变（本地 id + 租户作用域；`20000` 文案不变） | Architect | `docs/spec/api/api.md` §10.5 已冻结响应；本地表主键是 `users.id` | 已锁定：R1/R2/R6 断言 |
| **D5** 历史 `iam_sub` 路径形态兼容：未命中 `users.id` 时按 `iam_sub` 反查目标行取组织 | Architect | 预生产列表 join 按 `iam_sub` 命中 4 行，说明该形态存在；不兼容会让历史成员继续 404 | 已锁定：R4 |
| **D6** 无 schema / 迁移 / 端点变更 | Architect | 缺陷是「取错主体与组织」，不涉及数据模型 | 已锁定：Files 无 migration |
| **D7** 邻居缺陷分单：`ListUsers` join → #3179；中转移除 unbind → #3177 | Architect | 逐单独立验收面；混修会让证据无法归因 | 已锁定：`## Out of Scope` |
| **D8** R6 为 `static` 源码扫描（非用户面行） | Architect | 扫描对象是 Go 调用式，不是界面控件；不涉及 `E_UI_EVIDENCE` | 已锁定：无需 Owner 静态豁免 |
| **D9** 合并顺序：无前置（`resolveIAMSub` / `effectiveOrgID` 均已在 `develop`） | Architect | 两个 helper 已存在于 `origin/develop`（`member_invite_2114.go:87`、`user_staff.go:989`） | 已锁定：见 `## Dependencies` |

## Out of Scope

- **列表 join 缺陷**（`permission_manage.go:56-70`，`u.iam_sub = sm.user_id` 使本地 id 成员不可见）→ 另立 **#3179**（本单 UI 可达性前置）。
- **中转移除成员 unbind 主体**（`transit_site_admin.go:583`）→ #3177 范围。
- **确认流 `executeAction`**（`confirmation_session.go:533/538/545`）→ #3176 范围。
- **网点/商户 AddMember 主体**（`site_member_common.go`、`merchant_member.go`）→ #3175 已修（`5daef4c57`）。
- **多网点成员的 per-site 区分**：本单一次写入落在该账号的归属/登录组织（`effectiveOrgID`）；按 `site_id` 分组织写需要端点新增参数，属契约变更，另立设计 Issue（不在本单扩张）。
- **IAM 错误文案分类**：`404 relation not found` 与真实故障分流属独立改进；本单保持 `500/50000` + IAM 原文透传。
- **`iam_sub` 为空历史行的数据回填**：本单只保证不回归（回退原值）。
- **前端**：PC/移动端零改动。
- **预生产真机验证**：需要真实商户管理员 + `users.id != iam_sub` 成员，属部署侧；`/review` 通过后按需另立 `waitForConfirm` 跟踪单，不写入本单矩阵。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §10.5「权限管理 — 设置个人权限」 | 只描述请求 body、守卫与响应，未声明 IAM 主体与组织的取值口径 | 追加一条显式声明：**写入 IAM 客户权限位时，主体取目标成员的 `users.iam_sub`（历史行已是 `iam_sub` 时原样使用），组织取该成员的归属/登录组织（`users.org_id`，缺失时按 `site_members → sites.org_id` 派生）；本地 `site_members.cus_perm_codes` 仍按本地 `users.id` 更新；归属无法解析时返回 `400/40002`，不得把调用者的组织或 nil UUID 发给 IAM** | 该取值是接口的隐含前提（取错表现为 `500/50000`，或写入落在 `role=member` 影子关系后静默无效），不写进契约会导致下一个调用点重复踩坑（本单就是 #2826 的邻居漏项，#3179 是同批残留） |

## Files（变更文件清单）

- `backend/handlers/permission_manage.go`
- `backend/handlers/perm_iam_subject_3178_test.go`
- `scripts/verify-3178.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3178/plan.md`
- `docs/evidence/3178/evidence.json`
- `docs/evidence/3178/pre-ready-3178.json`
- `docs/evidence/3178/R1-subject-org.txt`
- `docs/evidence/3178/R2-iam-failure.txt`
- `docs/evidence/3178/R3-equal-id-org.txt`
- `docs/evidence/3178/R4-legacy-iamsub-path.txt`
- `docs/evidence/3178/R5-existing-suite.txt`
- `docs/evidence/3178/R6-residual-scan.txt`
- `docs/evidence/3178/R7-build-compile-smoke.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| —（无） | — | — | 本单**不翻转**任何既有断言的期望值。`bind_error_2604_test.go:131` 只断言空 body → `40002`（在 IAM 调用之前，语义不变）；`role_failfast_regression_2461_test.go:86`、`pending_role_change_2816_test.go:303` 覆盖 `SetUserRole`（本单不改）。三者均由 R5 复跑证明。若 R5 暴露「顺带断言 IAM 请求主体/组织」的既有用例，必须在 Work Summary 逐条列出并补期望（禁止放松为不校验）。 |

### Workload

- Size: M
- Basis: 4 个实现/测试/脚本/文档文件（1 个 handler + 1 个新测试文件 + 1 个证据 runner + 1 份接口文档补注）+ 7 条证据行；
  无 migration、无 schema/端点变更；既有断言翻转 0 处；无外部依赖（beaconiam 只读引用，不改其代码）
- Confidence: high

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1017*

