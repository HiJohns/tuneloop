## Accepted Plan — #2842 [Follow-up] 网点创建 `CreateSite`（`POST /api/merchant/sites`）级联负责人：pending 账号角色分配顺延 + 本地镜像状态取 IAM 真值

Tags: bug, code:go, code:test, code:doc

> **Architect 裁定摘要**：本单是 #2788 / #2800 / #2815 / #2819 已消除的同族缺陷（「有绑定无功能角色 + 本地状态谎报」）在**网点创建入口**的最后一个存活点。
>
> 1. `CreateSite` 通过 IAM `CreateOrganization` 的**级联建号**（`CallbackURL` 恒设、从不设 `SkipActivation`，见 `backend/handlers/site.go:378`）创建负责人 → 邀请分支的 IAM 账号是 `pending`；此时分配 `site_admin` 模板必然 `404 user not found in organization`。
> 2. 现状：`site.go:430-460` 对该 404 **重试 3 次后仅 `log.Printf`**（既无 `role_errors` 也无 `deferred_roles`），`site.go:462-507` 建本地 `users` 镜像时把 `status` **硬写 `active`** → 管理员以为负责人可用，实际激活后没有网点管理权限，全程零提示。
> 3. 修法与三成员端点 / 单用户创建 **逐字段同构**：pending ⇒ 复用 `deferredRoleEntry(userID, "site_admin")` + WARN，**不调用** assign、**不做** 404 重试；真实失败（非 pending）⇒ `role_errors` 透出（不再静默）；本地镜像 `users.status` 取 IAM 真值（`pending_activation_guard`），邀请 ⇒ `pending`。
> 4. 该入口**没有** bind 调用（组织关系与级联建号都在 beaconiam 内部完成），因此拿不到 #2819 的 `queued` 信号；IAM 真值的唯一可观测来源是**用户状态**（`services.IAMClient.IsUserPending`），判定入口统一走既有 `pendingActivationGuard`（#2815 的唯一判定，禁止在本单另写一份 `status == "pending"`）。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 网点创建入口的 IAM 建组织请求恒设 `CallbackURL`、从不设 `SkipActivation` → 级联建号走邀请（pending） | `backend/handlers/site.go:369-379`（`CallbackURL: os.Getenv("EXTERNAL_WEB_URL")`，请求结构体无 `SkipActivation` 赋值） |
| 2 | beaconiam 级联建号 `Status: "pending"`；pending bind 只入队；无 active 关系分配模板必 404 | beaconiam `internal/handler/org_handler.go:394-401`（`Status: "pending"`）、`org_handler.go:1103-1126`（queued）、`permission_handler.go:209-212`（404）；Issue #2842 evidence 段 |
| 3 | 当前 assign 只有 3 次重试 + `log.Printf`，**无 `role_errors`、无 `deferred_roles`** | `backend/handlers/site.go:430-460`（`if assignErr != nil { log.Printf(...) }` 之后无响应写入） |
| 4 | 本地镜像 `users.status` 两处硬写 `"active"` | `backend/handlers/site.go:479`（manager_id 分支）、`backend/handlers/site.go:498`（邀请分支） |
| 5 | 响应只回 `id`/`site`/`iam_org_id`/`iam_admin_id`，无失败/顺延信号 | `backend/handlers/site.go:590-598` |
| 6 | 同族既有正确范式：`deferredRoleEntry(user_id, template_code)`（`reason=pending_activation`）+ `pendingActivationGuard` | `backend/handlers/site_member_common.go:67-99`、`backend/handlers/merchant.go:447-475` 与 `:503-512`、`backend/handlers/user_staff.go:499-528`、`backend/handlers/merchant_member.go:398-420`、`backend/handlers/transit_site_admin.go:519` |
| 7 | 本地 `users.status` 是 `varchar(20) default 'pending'`，无 CHECK 约束 → `pending` 合法 | `backend/models/models.go:24` |
| 8 | api.md §4.5.1 创建网点的**响应示例与实现已不一致**（文档写 `site_id`/`created_at`，实现回 `id`/`site`/`iam_org_id`/`iam_admin_id`），且未登记 `deferred_roles`/`role_errors` | `docs/spec/api/api.md:1209-1216`（响应段）vs `backend/handlers/site.go:590-598` |
| 9 | 同族路径对称扫描（本单前置）：`AssignRoleTemplateToUserWithToken(` 的 14 个调用点中，仅 `site.go:443`（本单）与 `staff_invite.go:386`（激活后的接受邀请路径，账号已 active）没有 pending 判定；`merchant.go:472` 用 `bindQueued`、`user_staff.go:516` 用 `queued`、`site_member.go:240` / `site_member_common.go:403` / `merchant_member.go:565` / `transit_site_admin.go:519` 用 `pendingActivationGuard` | `grep -rn "AssignRoleTemplateToUserWithToken(" backend/handlers` + 各调用点上下文 |
| 10 | 既有 CreateSite 测试已覆盖 nil UUID / 空 admin / 正常 admin / 重试 / 重名 / 越权 / 补偿，可用作回归护栏 | `backend/handlers/site_create_admin_guard_2479_test.go`（6 例）、`site_create_conflict_2581_test.go`、`site_name_2477_test.go`、`site_name_unique_2455_test.go`、`site_create_forbidden_2602_test.go`、`site_create_anchor_2266_test.go`、`site_org_compensation_2649_test.go` |

**结论**：缺陷属实且是**写口**缺口（不是 IAM 数据问题）：邀请分支永远拿不到 `site_admin`、本地状态谎报 active、失败零信号。可交付修复 = A：pending ⇒ `deferred_roles` + WARN（不 assign、不重试）；B：真实失败 ⇒ `role_errors`（不再静默）；C：本地 `users.status` 取 IAM 真值；D：响应透出 `deferred_roles`/`role_errors`；E：api.md §4.5.1 契约同步（含修正已漂移的响应示例）；F：定向测试 + base 树红绿实证 + 既有 CreateSite 用例回归。

### 变更点

B1. `backend/handlers/site.go`（角色分配段，现 `:430-460`）：

- 新增累计器：`var roleErrors []gin.H`、`var deferredRoles []gin.H`（形状与 `merchant.go` 同构，禁止新造 JSON 形状）。
- `hasAdmin` 分支开头计算一次 IAM 真值：`adminPending := pendingActivationGuard(iamClient, adminID)`（复用 `site_member_common.go:85` 的唯一判定；IAM 查询失败 → 该 helper 记 WARN 并返回 false，沿用既有写路径，不新增假告警）。
- `!hasAdmin` → 保持既有 `skip role template assignment` INFO 日志（行为不变）。
- `hasAdmin && adminPending` → **不调用** `ListRoleTemplates`、**不调用** assign、**不做** 3 次重试；记 `log.Printf("[CreateSite] WARN role assignment deferred: pending activation user=%s org=%s code=site_admin", adminID, siteOrgID)`，并 `deferredRoles = append(deferredRoles, deferredRoleEntry(deferredUserID, "site_admin"))`；`deferredUserID` 解析顺序与 #2819 B2 一致：`managerUUID != nil → managerUUID.String()`（本地 `users.id`），否则回退 `adminID`（该分支本地行以 `ID: adminID` 创建，二者相等）。
- `hasAdmin && !adminPending` → 保留既有模板查询与 3 次重试；重试耗尽后**除日志外**追加 `roleErrors = append(roleErrors, gin.H{"user_id": adminID, "template_code": "site_admin", "error": assignErr.Error()})`（与 `transit_site_admin.go:399-406` 同构）；`ListRoleTemplates` 失败同样追加 `{"error": "failed to list role templates: " + err.Error()}`（与 `merchant.go:480-487` 同构）。模板不存在时维持既有「静默跳过」语义（与 `merchant.go` 一致，不在本单扩围）。

B2. `backend/handlers/site.go`（本地镜像段，现 `:462-507`）：

- 计算一次 `localStatus := "active"`；`if hasAdmin && adminPending { localStatus = "pending" }`，两个建行分支（`:479` 与 `:498`）的 `Status` 均改用它。
- **不改变**既有其它字段语义：manager_id 分支 `Role: "site_admin"` / 邀请分支 `Role: "site_member"`、`IAMSub` 判空口径（#2479 D5）、`TenantID`/`OrgID` 取值一律不动；无 IAM 账号的占位行（`!hasAdmin`）保持 `active`（不发明未定义语义，见 D4）。
- 不改 `site_members` manager 行、`transit_route`、受控商户守卫、补偿逻辑、重名/越权分支。

B3. `backend/handlers/site.go`（响应段，现 `:590-598`）：`data` 内追加可选字段 `deferred_roles`（有则透出）、`role_errors`（有则透出）；`code` 仍 `20000`、`site` 对象与 `iam_org_id`/`iam_admin_id` 不变。**不新增** `400/500` 分支：pending 与角色失败都不是创建失败（网点与组织已建）。

B4. `backend/handlers/site_create_deferred_roles_2842_test.go`（新增，沿用 `site_create_admin_guard_2479_test.go` 的 fake IAM + `testfixtures` 落库 + `testutil.TestActor` 注入方式；fake IAM 增补用户状态查询）：

- `TestCreateSite2842_PendingAdminDefersRoleTemplate`：级联建号 + IAM 用户 `status=pending` → `201`；`CASE_PENDING_ASSIGN=0`、`CASE_PENDING_TEMPLATE_CALLS=0`；响应 `data.deferred_roles` 恰 1 条 `{user_id=<本地 users.id>, template_code=site_admin, reason=pending_activation}`；本地 `users.status=pending`；无 `role_errors`；日志含 `role assignment deferred` 且**不含** `AssignRoleTemplate attempt`。
- `TestCreateSite2842_ActiveAdminAssigns`：IAM 用户 `status=active` → `CASE_ACTIVE_ASSIGN=1`、模板 `site_admin`、无 `deferred_roles`、本地 `users.status=active`、无 `role_errors`。
- `TestCreateSite2842_ActiveAssignFailureSurfacesRoleErrors`：active 且 assign 连续 3 次 500 → `201`；`CASE_FAIL_ASSIGN=3`；`data.role_errors` 恰 1 条（`template_code=site_admin`、`error` 非空）；无 `deferred_roles`；本地 `status=active`。
- `TestCreateSite2842_ManagerIDPendingDefersWithLocalID`：请求带 `manager_id`（本地无镜像行）+ IAM `pending` → `201`；`CASE_MID_ASSIGN=0`；`deferred_roles[0].user_id == manager_id`；新建本地行 `status=pending`。
- 每条用例 `t.Logf` 输出大写 token（见 `### Assertions`），供 `scripts/verify-2842.sh` 提取。

B5. `scripts/verify-2842.sh`（新增，`r1`–`r7`，沿用 `scripts/verify-2819.sh` 结构：`ROOT` 解析、`FIX_REF` 锚点（`^fix(issue-2842)`）、provenance 首行、PG env（`127.0.0.1:15433` / `tuneloop_test_2842`）、`TMPDIR`/`GOTMPDIR` 落在 `$HOME/.cache`、重命令经 `heavy-run.sh`、`tmp/` 不作证据）。

B6. `docs/spec/api/api.md` §4.5.1（核心文档，见 `## Core Update`）：登记 `data.deferred_roles[]` / `data.role_errors[]` 形状与 pending 语义；修正已漂移的响应示例（`id`/`site`/`iam_org_id`/`iam_admin_id`）；补「本地 `users.status` 取 IAM 真值（邀请 ⇒ pending）」与「pending 不入 `role_errors`」两条约束。

B7. 证据：按 `### Evidence Contract` 生成 `docs/evidence/2842/` 下 7 个文本产物 + `evidence.json` + `pre-ready-2842.json`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 邀请（pending）负责人：角色分配顺延 + 本地 pending + 零 404 重试 | `backend/handlers/site.go`、`backend/handlers/site_create_deferred_roles_2842_test.go` | `bash scripts/verify-2842.sh r1` | `POST /api/merchant/sites`，级联建号，IAM 用户 `status=pending`（无 `manager_id`，`manager_name`/`manager_email` 走邀请） | Go（定向 `-run` 用例，真实 PG 测试库） | `201`；`CASE_PENDING_ASSIGN=0`、`CASE_PENDING_TEMPLATE_CALLS=0`；`data.deferred_roles` 恰 1 条 `{user_id=本地 users.id, template_code=site_admin, reason=pending_activation}`；本地 `users.status=pending`；无 `role_errors`；WARN 日志存在且无 `AssignRoleTemplate attempt` | R1 |
| R2 已激活负责人：normal assign 不回退 + 既有 CreateSite 用例零回归 | `backend/handlers/site.go`、`backend/handlers/site_create_deferred_roles_2842_test.go` | `bash scripts/verify-2842.sh r2` | IAM 用户 `status=active`；另跑既有 `TestCreateSite*`/`TestUpdateSite*`/`TestNormalizeSiteName2477` 等既有用例 | Go（定向 `-run` 用例） | `CASE_ACTIVE_ASSIGN=1`、`CASE_ACTIVE_TEMPLATE_CODE=site_admin`、无 `deferred_roles`、本地 `status=active`；既有用例 `REGRESSION_OK=1`（≥20 例全绿、0 fail） | R2 |
| R3 base 树红绿实证 | `backend/handlers/site_create_deferred_roles_2842_test.go` | `bash scripts/verify-2842.sh r3` | `git archive BASE_REF` 检出 base 树 + 仅覆盖新测试文件后跑 R1 用例；再在修后树跑同一用例 | Go（base 树 / 修后树对跑） | base 树 `RED_EXIT!=0` 且 `RED_CASE_PENDING_DEFERRED=0`；修后 `GREEN_EXIT=0` 且 `GREEN_CASE_PENDING_DEFERRED=1` | R3 |
| R4 非 pending 的真实分配失败：`role_errors` 透出（不再静默） | `backend/handlers/site.go`、`backend/handlers/site_create_deferred_roles_2842_test.go` | `bash scripts/verify-2842.sh r4` | active 负责人，IAM assign 连续 3 次 500 | Go（定向 `-run` 用例） | `201`；`CASE_FAIL_ASSIGN=3`；`data.role_errors` 恰 1 条（`template_code=site_admin`、`error` 非空）；无 `deferred_roles`；本地 `status=active` | R4 |
| R5 manager_id 路径：本地镜像缺失 + pending ⇒ 顺延且 `user_id` = 本地 `users.id` | `backend/handlers/site.go`、`backend/handlers/site_create_deferred_roles_2842_test.go` | `bash scripts/verify-2842.sh r5` | 请求带 `manager_id`（本地无该行）、IAM 用户 `status=pending` | Go（定向 `-run` 用例） | `201`；`CASE_MID_ASSIGN=0`；`deferred_roles[0].user_id == manager_id`；新建本地行 `status=pending`；`role_errors` 缺失 | R5 |
| R6 编译 / vet / gofmt / 编译冒烟 | `backend/handlers/site.go`、`backend/handlers/site_create_deferred_roles_2842_test.go` | `bash scripts/verify-2842.sh r6` | 修后树 | Go 工具链 | `GO_BUILD_EXIT=0`、`GO_VET_EXIT=0`、`GOFMT_DIRTY=0`、`COMPILE_SMOKE_EXIT=0` | R6 |
| R7 api.md 契约（deferred_roles/role_errors + pending 语义 + 响应示例纠偏） | `docs/spec/api/api.md` | `bash scripts/verify-2842.sh r7` | 修后 §4.5.1 片段（awk 只截取该节） | 文档 | 含 `deferred_roles`（`{user_id, template_code, reason}` 与 `reason=pending_activation`）、含 `role_errors`、含「pending 不入 `role_errors`」、含「本地 `users.status` 取 IAM 真值（邀请 ⇒ pending）」、响应示例含 `iam_org_id`/`iam_admin_id` | R7 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | fake IAM：`organizations` 回 `admin_id=<uuid>`；用户查询回 `status=pending`；`role-templates` 与 assign 计数打桩；seed 商户（`tenant_id`/`org_id`）与操作者 JWT（`TestActor` OWNER） | `bash scripts/verify-2842.sh r1`（内部 `go test ./handlers -run '^TestCreateSite2842_PendingAdminDefersRoleTemplate$' -count=1 -v`） | `docs/evidence/2842/R1-pending-deferred.txt` |
| R2 | fake IAM 用户 `status=active` + 既有 2479/2581/2602/2477/2455/2649/2266 用例原文 | `bash scripts/verify-2842.sh r2` | `docs/evidence/2842/R2-active-and-regression.txt` |
| R3 | `BASE_REF`（默认 `origin/develop` merge-base）整树 `git archive` + 新测试文件覆盖 | `bash scripts/verify-2842.sh r3` | `docs/evidence/2842/R3-redgreen.txt` |
| R4 | fake IAM 用户 `status=active` + assign 连续 3 次 500 | `bash scripts/verify-2842.sh r4` | `docs/evidence/2842/R4-role-errors.txt` |
| R5 | 请求体含 `manager_id=<uuid>`（本地无镜像行）+ IAM `status=pending` | `bash scripts/verify-2842.sh r5` | `docs/evidence/2842/R5-manager-id-pending.txt` |
| R6 | 修后树（`backend` 模块根） | `bash scripts/verify-2842.sh r6` | `docs/evidence/2842/R6-build.txt` |
| R7 | 修后 `docs/spec/api/api.md` §4.5.1（awk 截取「#### 4.5.1 创建网点」到「#### 4.5.2」之间） | `bash scripts/verify-2842.sh r7` | `docs/evidence/2842/R7-docs.txt` |

### Assertions

- R1：`CASE_PENDING_STATUS=201`、`CASE_PENDING_ASSIGN=0`、`CASE_PENDING_TEMPLATE_CALLS=0`、`CASE_PENDING_DEFERRED=1`、`CASE_PENDING_DEFERRED_CODE=site_admin`、`CASE_PENDING_DEFERRED_REASON=pending_activation`、`CASE_PENDING_DEFERRED_USER=local`、`CASE_PENDING_LOCAL_STATUS=pending`、`CASE_PENDING_ROLE_ERRORS=0`、`CASE_PENDING_WARN=1`、`CASE_PENDING_RETRY_LOGS=0`。
- R2：`CASE_ACTIVE_STATUS=201`、`CASE_ACTIVE_ASSIGN=1`、`CASE_ACTIVE_TEMPLATE_CODE=site_admin`、`CASE_ACTIVE_DEFERRED=0`、`CASE_ACTIVE_LOCAL_STATUS=active`、`CASE_ACTIVE_ROLE_ERRORS=0`、`REGRESSION_EXIT=0`、`REGRESSION_OK=1`、`REGRESSION_FAILS=0`。
- R3：`RED_EXIT=nonezero`（非 0）、`RED_CASE_PENDING_DEFERRED=0`、`GREEN_EXIT=0`、`GREEN_CASE_PENDING_DEFERRED=1`。
- R4：`CASE_FAIL_STATUS=201`、`CASE_FAIL_ASSIGN=3`、`CASE_FAIL_ROLE_ERRORS=1`、`CASE_FAIL_ROLE_ERROR_CODE=site_admin`、`CASE_FAIL_ROLE_ERROR_NONEMPTY=1`、`CASE_FAIL_DEFERRED=0`。
- R5：`CASE_MID_STATUS=201`、`CASE_MID_ASSIGN=0`、`CASE_MID_DEFERRED_USER=manager_id`、`CASE_MID_LOCAL_STATUS=pending`、`CASE_MID_ROLE_ERRORS=0`。
- R6：`GO_BUILD_EXIT=0`、`GO_VET_EXIT=0`、`GOFMT_DIRTY=0`、`COMPILE_SMOKE_EXIT=0`。
- R7：`DOCS_EXIT=0`、`API_SITE_DEFERRED_ROLES=1`、`API_SITE_ROLE_ERRORS=1`、`API_SITE_PENDING_LOCAL_STATUS=1`、`API_SITE_RESPONSE_SHAPE=1`、`API_SITE_PENDING_NOT_IN_ROLE_ERRORS=1`。
- 负例（必须判红，不得恒真）：pending 分支仍调用 assign（或仍走 3 次 404 重试）→ R1 的 `CASE_PENDING_ASSIGN` / `CASE_PENDING_RETRY_LOGS` 判红；去掉 pending 判定直接 `deferred_roles` 顺延所有人 → R2 的 `CASE_ACTIVE_ASSIGN` 变为 0 且 `REGRESSION_OK` 判红；本地状态仍硬写 active → R1/R5 的 `CASE_*_LOCAL_STATUS` 判红；真实失败只 log 不写 `role_errors` → R4 的 `CASE_FAIL_ROLE_ERRORS` 判红；`deferred_roles.user_id` 用 IAM id 冒充本地 id（manager_id 路径）→ R5 的 `CASE_MID_DEFERRED_USER` 判红；只改实现不改 api.md → R7 判红；R1 用例在 base 树也通过（说明断言未钉住缺陷）→ R3 的 `RED_CASE_PENDING_DEFERRED` 判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2842.sh r1 > docs/evidence/2842/R1-pending-deferred.txt` | `docs/evidence/2842/R1-pending-deferred.txt` | exit 0 且含 `CASE_PENDING_STATUS=201` `CASE_PENDING_ASSIGN=0` `CASE_PENDING_TEMPLATE_CALLS=0` `CASE_PENDING_DEFERRED=1` `CASE_PENDING_DEFERRED_CODE=site_admin` `CASE_PENDING_DEFERRED_REASON=pending_activation` `CASE_PENDING_DEFERRED_USER=local` `CASE_PENDING_LOCAL_STATUS=pending` `CASE_PENDING_ROLE_ERRORS=0` `CASE_PENDING_WARN=1` `CASE_PENDING_RETRY_LOGS=0` | PASS（11 项 token 全为期望值） | 仍 assign / 仍重试 404 / 本地 active / 无 deferred / 塞进 role_errors → FAIL | dev |
| R2 | `bash scripts/verify-2842.sh r2 > docs/evidence/2842/R2-active-and-regression.txt` | `docs/evidence/2842/R2-active-and-regression.txt` | exit 0 且含 `CASE_ACTIVE_STATUS=201` `CASE_ACTIVE_ASSIGN=1` `CASE_ACTIVE_TEMPLATE_CODE=site_admin` `CASE_ACTIVE_DEFERRED=0` `CASE_ACTIVE_LOCAL_STATUS=active` `CASE_ACTIVE_ROLE_ERRORS=0` `REGRESSION_EXIT=0` `REGRESSION_OK=1` `REGRESSION_FAILS=0` | PASS（9 项 token 全为期望值） | active 被误顺延 / 既有 CreateSite 用例回归失败 / 回归集合匹配到 0 例 → FAIL | dev |
| R3 | `bash scripts/verify-2842.sh r3 > docs/evidence/2842/R3-redgreen.txt` | `docs/evidence/2842/R3-redgreen.txt` | exit 0 且含 `RED_CASE_PENDING_DEFERRED=0` `GREEN_CASE_PENDING_DEFERRED=1` `GREEN_EXIT=0`，且 `RED_EXIT` 非 0 | PASS（base 必红、修后必绿） | base 树也绿（断言未钉住缺陷）、或修后树红 → FAIL | dev |
| R4 | `bash scripts/verify-2842.sh r4 > docs/evidence/2842/R4-role-errors.txt` | `docs/evidence/2842/R4-role-errors.txt` | exit 0 且含 `CASE_FAIL_STATUS=201` `CASE_FAIL_ASSIGN=3` `CASE_FAIL_ROLE_ERRORS=1` `CASE_FAIL_ROLE_ERROR_CODE=site_admin` `CASE_FAIL_ROLE_ERROR_NONEMPTY=1` `CASE_FAIL_DEFERRED=0` | PASS（6 项 token 全为期望值） | 失败被静默吞掉 / 误记 deferred / 返回 5xx → FAIL | dev |
| R5 | `bash scripts/verify-2842.sh r5 > docs/evidence/2842/R5-manager-id-pending.txt` | `docs/evidence/2842/R5-manager-id-pending.txt` | exit 0 且含 `CASE_MID_STATUS=201` `CASE_MID_ASSIGN=0` `CASE_MID_DEFERRED_USER=manager_id` `CASE_MID_LOCAL_STATUS=pending` `CASE_MID_ROLE_ERRORS=0` | PASS（5 项 token 全为期望值） | user_id 用 IAM id 冒充本地 id / 本地 active / 仍 assign → FAIL | dev |
| R6 | `bash scripts/verify-2842.sh r6 > docs/evidence/2842/R6-build.txt` | `docs/evidence/2842/R6-build.txt` | exit 0 且含 `GO_BUILD_EXIT=0` `GO_VET_EXIT=0` `GOFMT_DIRTY=0` `COMPILE_SMOKE_EXIT=0` | PASS（4 项 token 全为期望值） | 编译失败 / vet 失败 / gofmt 未跑 / 编译冒烟失败 → FAIL | dev |
| R7 | `bash scripts/verify-2842.sh r7 > docs/evidence/2842/R7-docs.txt` | `docs/evidence/2842/R7-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `API_SITE_DEFERRED_ROLES=1` `API_SITE_ROLE_ERRORS=1` `API_SITE_PENDING_LOCAL_STATUS=1` `API_SITE_RESPONSE_SHAPE=1` `API_SITE_PENDING_NOT_IN_ROLE_ERRORS=1` | PASS（6 项 token 全为期望值） | 契约未登记 / 仍写「pending 记 role_errors」/ 响应示例仍漂移 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2842.sh`（`r1`–`r7`；首行 provenance、`FIX_REF` 锚点（默认 `git log --grep="^fix(issue-2842)"`）、PG env（`127.0.0.1:15433` / `tuneloop_test_2842`）、`TMPDIR`/`GOTMPDIR` 落在 `$HOME/.cache/gobuild-2842`、base 红样树落在 `$HOME/.cache/red-2842`（不进仓库）、重命令经 `~/.config/opencode/scripts/heavy-run.sh`、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2842/`）：
  - `docs/evidence/2842/R1-pending-deferred.txt`
  - `docs/evidence/2842/R2-active-and-regression.txt`
  - `docs/evidence/2842/R3-redgreen.txt`
  - `docs/evidence/2842/R4-role-errors.txt`
  - `docs/evidence/2842/R5-manager-id-pending.txt`
  - `docs/evidence/2842/R6-build.txt`
  - `docs/evidence/2842/R7-docs.txt`
- 红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）+ `git archive` 整树检出；base 树只作红绿对照，不复制旧实现进 `docs/`。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2842 --summary-file tmp/pre-ready-2842-summary.md --changed-files tmp/pre-ready-2842-changed.txt --evidence-file docs/evidence/2842/evidence.json --report docs/evidence/2842/pre-ready-2842.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - IAM 真值判定 = `backend/services/iam_client.go:1231`（`IsUserPending`，只认显式 `status=pending`）+ 唯一判定入口 `pendingActivationGuard`（`backend/handlers/site_member_common.go:85`，查询失败记 WARN 并返回 false，不静默降级为 pending）；
  - 顺延条目形状 = `deferredRoleEntry`（`site_member_common.go:70`，`{user_id, template_code, reason=pending_activation}`），与 #2788/#2800/#2819 **逐字段一致**，不得新造形状；
  - 本地状态口径 = `statusFromDirect`（`site_member_common.go:186`）：邀请 ⇒ `pending`、直接激活 ⇒ `active`；
  - 契约文本 = `docs/spec/api/api.md` §4.5.1（本单修正）与 §成员创建端点 `deferred_roles` 段落（`:474-521`、`:7032-7071`）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rn "AssignRoleTemplateToUserWithToken(" backend/handlers | grep -v _test` → 修前 14 处；修后 `site.go` 一处仍在，但其前置新增 `pendingActivationGuard`（同族对称：`merchant.go`/`user_staff.go` 用 `queued`，`site_member.go`/`merchant_member.go`/`transit_site_admin.go` 用 guard）；
  - `grep -n 'Status:   "active"' backend/handlers/site.go` → 修前 2 处（479/498），修后该两处改为 `localStatus`；
  - `grep -rn "deferred_roles" backend/handlers/site.go` → 修前 0，修后 ≥2（append + 响应透出）；
  - `grep -rn "role_errors" backend/handlers/site.go` → 修前 0，修后 ≥2；
  - `grep -n "site_id\|created_at" docs/spec/api/api.md | sed -n '1,5p'` → 确认 §4.5.1 响应示例漂移在本单修正（不是新增）；
  - `git diff --stat <fix>` 只应出现 `site.go` + 新测试文件 + `scripts/verify-2842.sh` + `api.md` + `docs/evidence/2842/*`。
- **损坏输入拒绝规则（R1–R7 必须覆盖）**：
  - fake IAM 未提供用户状态查询 → `IsUserPending` 报错 → `pendingActivationGuard` 返回 false（沿用写路径），R1 的 `CASE_PENDING_DEFERRED` 判红（说明夹具缺失，不得改成「查不到就顺延」）；
  - `deferred_roles[].user_id` 不是本地 `users.id` → R1 `CASE_PENDING_DEFERRED_USER` / R5 `CASE_MID_DEFERRED_USER` 判红；
  - 回归集合匹配到 0 例（`-run` 写错）→ `REGRESSION_OK` 判红（禁止以 exit 0 冒充全绿）；
  - base 树用例通过 → R3 `RED_CASE_PENDING_DEFERRED` 判红（断言未钉住缺陷）；
  - 证据在 fix commit 之前生成 / `dirty=true` → provenance 判红。
- **工具盲区（必须由 Work Summary 记录）**：
  - 单元/集成测试跑在真实 PG（`testfixtures.SetupTestDB`），与预生产行为一致，但**不覆盖** beaconiam 侧级联建号本身；本单只需证明 tuneloop 写口对 `pending` 的处理正确；
  - beaconiam `AcceptTasks` 只恢复组织关系、**不补功能角色模板**（Issue evidence）→ 顺延条目是「激活后需人工/后续流程补齐」的可观测凭据，本单不新增自动补齐机制；
  - `IsUserPending` 依赖服务凭据读取用户；fake IAM 必须按真实响应形状（`{id,status}` 或 `{data:{...}}`）返回，否则 `GetUser` 解析失败会走「无法判定」分支；
  - base 红样树检出到 `$HOME/.cache/red-2842`（仓库可能位于配额 tmpfs，不得落在 `tmp/`）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | pending 判定 = `pendingActivationGuard(iamClient, adminID)`（IAM 用户状态）；本入口无 bind 调用、拿不到 `queued`，不得自写 `status == "pending"` 第二份判定 | 本计划锁定 |
| D2 | pending ⇒ `deferred_roles[{user_id, template_code=site_admin, reason=pending_activation}]` + WARN，**不调用** assign、**不进入**重试循环；不得写入 `role_errors` | 本计划锁定 |
| D3 | 真实分配失败（非 pending）⇒ `role_errors[{user_id, template_code, error}]`，仍返回 `20000`（网点与组织已建，角色失败不改变创建成功语义） | 本计划锁定 |
| D4 | 本地 `users.status`：仅当 `hasAdmin && adminPending` 取 `pending`，其余保持 `active`（无 IAM 账号的占位行不发明未定义语义，见 #2479 D5） | 本计划锁定 |
| D5 | `deferred_roles.user_id` = 本地 `users.id` 优先（`manager_id` 路径即 managerUUID；邀请分支本地行以 `ID=adminID` 创建，二者相等），无镜像行才回退 IAM id（与 #2819 B2 同口径） | 本计划锁定 |
| D6 | 模板不存在（无 `site_admin`）维持既有「静默跳过」语义，不新增错误项（与 `merchant.go` 一致，避免本单扩围） | 本计划锁定 |
| D7 | 既有 CreateSite 用例（2479/2581/2602/2477/2455/2649/2266）**不修改**，仅复跑作回归护栏 | 本计划锁定 |
| D8 | 证据行 R1–R7 全部由 `scripts/verify-2842.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据 | 本计划锁定 |
| D9 | 本单不改前端：PC 对 `POST /api/merchant/sites` 的调用向后兼容（新增字段为可选附加），既有调用无需变更 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | `go test ./handlers -run` 定向用例（真实 PG），pending 顺延分支 |
| R2 | test | 同一定向套件 + 既有 CreateSite 用例回归（`-run` 过滤） |
| R3 | test | base 树（`git archive`）与修后树对跑同一用例（红绿实证） |
| R4 | test | 定向用例，真实失败透出 `role_errors` |
| R5 | test | 定向用例，`manager_id` + pending 路径的 `user_id` 解析 |
| R6 | build | `go build ./...` + `go vet` + `gofmt` + 编译冒烟（`-run '^$'`） |
| R7 | doc | api.md §4.5.1 契约断言 |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 修一处漏同类 | #2819 按 `BindUserToOrganizationWithToken` 调用点扫描，「不经过 bind」的网点创建入口被漏掉 | 本单先跑全仓 `AssignRoleTemplateToUserWithToken(` 扫描（14 处），逐点说明 pending 判定来源；结论写入 `### 背景与现状核对` 第 9 条 |
| 假失败被当成配置错误 | pending 账号分配模板必 404，旧实现重试 3 次后丢弃 | pending ⇒ `deferred_roles` + WARN，`role_errors` 只留真实失败（D2/D3） |
| 静默吞错 | 旧实现 `assignErr != nil` 后只 `log.Printf`，用户零信号 | R4 钉死 `role_errors` 透出（红线：外部 API 错误不得只 log） |
| 本地镜像谎报 | 邀请分支本地 `users.status` 硬写 `active` | R1/R5 断言 `pending`；D4 限定只在有 IAM 账号且 pending 时降级 |
| 字段形状分叉 | 若本入口自造 deferred 形状，前端/审计需多份解析 | 复用 `deferredRoleEntry`（D2），R1 三个字段逐项断言 |
| 只测 happy path | 无负例则无法证明测试真的测到缺陷 | R3 base 树必红 + R2 active 对照 + R4 失败对照 |
| 用测试迁就实现 | 改既有 2479/2581 断言最容易造成假绿 | D7 + R2 `REGRESSION_OK=1` |
| 契约滞后 | api.md §4.5.1 未登记 `deferred_roles`/`role_errors`，且响应示例已与实现漂移 | B6 + R7 六个 token（含响应示例纠偏） |
| 判定分裂 | 若本单自写 `status == "pending"`，与 #2815 的唯一判定并存会再次漂移 | D1 复用 `pendingActivationGuard` |
| 顺延变成永久黑洞 | 顺延后谁补齐？beaconiam `AcceptTasks` 只恢复组织关系 | WARN 日志 + `deferred_roles` 作为可观测凭据；自动补齐机制不在本单（`Out of Scope` 明示） |

### 既有断言/夹具变更清单（语义变更必备）

| 位置 | 旧期望/旧输入 | 新期望/新输入 | 理由 |
|---|---|---|---|
| `backend/handlers/site_create_admin_guard_2479_test.go`（6 例） | `TestCreateSite_WithAdminAssignsTemplate_2479` 断言 assign 恰好 1 次（fake IAM 未提供用户状态 → 判定「无法判定」→ 沿用写路径） | **保持原样并继续通过** | 判定失败即沿用既有写路径（D1），既有语义不翻转 |
| `backend/handlers/site_create_conflict_2581_test.go` / `site_name_*` / `site_create_forbidden_2602` / `site_org_compensation_2649` / `site_create_anchor_2266` | 重名/越权/补偿/锚点断言 | **保持原样并继续通过** | 本单不动这些分支 |
| `backend/handlers/site.go:479` / `:498`（`Status: "active"`） | 恒为 `active` | `localStatus`（pending 判定） | 本单语义变更点（AC2） |
| `backend/handlers/site.go:451-456`（失败仅日志） | 静默 | `role_errors` 透出 | 本单语义变更点（红线：静默吞错） |
| `docs/spec/api/api.md` §4.5.1 响应示例 | `{site_id, created_at}`（与实现不符） | `{id, site, iam_org_id, iam_admin_id, deferred_roles?, role_errors?}` | 契约纠偏（B6） |

### Out of Scope

- beaconiam 侧 `AcceptTasks` 补齐功能角色模板的自动机制（本单只保证 tuneloop 写口正确记录顺延；跨仓行为变更需另立 Issue）。
- 前端（PC）展示 `deferred_roles` 的提示文案/交互：本单后端契约为**向后兼容的附加字段**，PC 现调用无需变更，不构成缺陷。
- `users.role` 主角色派生口径（`site_admin` vs `site_member` 的既有差异，`site.go:474` / `:492`）：属 #2626 派生镜像议题，本单不动。
- 中转网点成员端点、成员创建端点、商户创建入口的 pending 口径（#2788/#2800/#2815/#2819 已收口，禁改）。
- 模板不存在（缺 `site_admin`）时是否报错（D6 维持既有静默跳过）。
- 真机/预生产端到端验证（本单为后端契约与本地写口，证据以真实 PG 集成测试 + base 红绿为准；部署冒烟由发布流程承担）。

### Dependencies

- 无

### Workload

- Size: M
- Basis: 1 个实现文件（`site.go`，两段改动）+ 1 个定向测试文件 + 1 个证据脚本 + 1 份 api.md + 7 条证据行；无 migration/模型变更；无跨仓阻塞
- Confidence: high

### Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §4.5.1「创建网点」响应段 | 只写 `{code:20000, data:{site_id, created_at}}`——与实现（`id`/`site`/`iam_org_id`/`iam_admin_id`）不符，且未登记 `deferred_roles`/`role_errors` | 响应示例改为实现真值并追加可选 `deferred_roles[]`（`{user_id, template_code, reason=pending_activation}`）与 `role_errors[]`（`{user_id, template_code, error}`）；补三条约束：① pending 账号**不进入** `role_errors`，改记 `deferred_roles` + WARN；② `deferred_roles.user_id` = 本地 `users.id`；③ 本地 `users.status` 取 IAM 真值（邀请 ⇒ `pending`），不得硬写 `active` | 契约缺失导致前端/审计按旧口径把顺延当失败、把 pending 当可用；响应示例漂移会让按文档实现的调用方取错字段（本单缺陷的可观测面） |

### Files（变更文件清单）

- `backend/handlers/site.go`
- `backend/handlers/site_create_deferred_roles_2842_test.go`
- `scripts/verify-2842.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2842/plan.md`
- `docs/evidence/2842/R1-pending-deferred.txt`
- `docs/evidence/2842/R2-active-and-regression.txt`
- `docs/evidence/2842/R3-redgreen.txt`
- `docs/evidence/2842/R4-role-errors.txt`
- `docs/evidence/2842/R5-manager-id-pending.txt`
- `docs/evidence/2842/R6-build.txt`
- `docs/evidence/2842/R7-docs.txt`
- `docs/evidence/2842/evidence.json`
- `docs/evidence/2842/pre-ready-2842.json`

Model: DeepSeek V4.1 Flash 1017

