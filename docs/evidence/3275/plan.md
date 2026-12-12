## Accepted Plan (Rev 2)

Issue: #3275 — fix(staff): 维修师能力回收（成员移除/账号停用）+ PC 技师邀请入口（#3258 Follow-up）
Checks-Index: v1

> - selector：`bash /home/coder/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract" --files "backend/handlers/technician_capability.go,backend/handlers/technician_profile.go,backend/handlers/merchant_member.go,backend/handlers/user_management.go,scripts/verify-3275.sh,docs/ops/technician-capability.md,docs/spec/permissions.md,docs/spec/api/api.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - selector 输出 `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md`：其中本单**手工执行并写入本计划**的模块 = `silent-error-check`（回收失败一律 fail-closed，禁止 log-and-continue）、`db-migration-check`（零 DDL / 零 `database/migrations/` 变更）、`core-update-audit`（见 `## Core Update`）、`reachability`（见 `## Reachability`）、`evidence-provenance`（见 `## Artifact Provenance`）、`golden-acceptance`（见 `## G0 Golden Acceptance`）。
> - **范围拆分**：本单只承接 Issue **问题 1（维修能力回收）**。问题 2（PC 技师邀请入口 / `kind=repair_technician` 去留）是**产品口径二选一**（Issue 原文「需 Owner 确认」），已拆到 **#3276**（`[Follow-up of #3275]`，`status:todo`）；两问题无共享文件、无共同证据。见 `## Out of Scope`。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `cat`；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## Rev 2 变更摘要（Round 1 audit 返工 + fixreview `plan_gap`）

本轮只改**计划文本**（不新增矩阵行、不新增合同行、不改已冻结的 R1–R7 编号），来源 = Round 1 Audit 的 4 条 Bug + Developer 的 `## Investigation Packet — plan_gap`：

| 变更 | 对应缺口 | 落点 |
|---|---|---|
| **新增 D8**：命名空间管理员创建的技师档案**不属于**商户成员能力域（选 (B)），成员移除不覆盖，回收走 `PUT /api/technician-profiles/:id/status`；`docs/spec/permissions.md §4.2.1` 增该归属句 | Audit Bug 4 / Gap A | `## Decision Lock` D8、`## Reachability` 新增行、R5 期望值 + 合同 token `PERM_HAS_NS_SCOPE=1` |
| **修正 G0 derived values**：`users.roles` 不由回收链路写（唯一 owner = `services.DeriveRoles`），本单只断言 `users.role` | Audit Bug 3 / Gap B | `## G0 Golden Acceptance` → `Assertions` |
| **R1/R2 期望列 + 合同期望值补齐**「fn 已缺失（404 `role not assigned`）→ 幂等成功」，token 已在 artifact 中（`*_FN_MISSING_*`） | Audit Bug 2 / Gap C（实现已落地，合同文本缺失） | `## Verification Matrix` R1/R2、`### Evidence Contract` R1/R2 |
| **provenance 收紧**：7 个 artifact 首行必须 `dirty=false`；本轮分支上 `R2/R3/R4/R6/R7` 生成时为 `dirty=true`（重跑前须先提交工作区，再统一重跑 R1–R7） | 本轮复核（G0 headers 既有要求，未被执行） | `## Artifact Provenance` / `Assertions` |
| **依赖口径更新**：`#3258` 满足条件只有 `status:done`（当前未满足），本单不在其合入前 `ready` | Gap D（时序，不改矩阵） | `## Dependencies` 说明 |

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 商户成员移除**不回收**技师能力 | `backend/handlers/merchant_member.go:716` `RemoveMember` | 顺序 = 守卫 → IAM unbind（`UnbindUserFromOrganizationWithToken`，`backend/services/iam_client.go:2219`）→ 删 `merchant_members` 行；全程不触碰 `technician_profiles`，无回收审计 |
| 账号停用**不回收**技师档案 | `backend/handlers/user_management.go:378` `MarkDeleted` | IAM `DeleteUser`（`backend/services/iam_client.go:2048`，beaconiam 侧 status→inactive + 全部关系 `is_active=false` + `token_version` bump）→ 本地 `users.status=inactive` + 删 `site_members`/`merchant_members`；**不触碰** `technician_profiles`（行仍 `active`） |
| 档案停用即撤销（回收的第三条路径，非本单实现） | `backend/handlers/technician_profile.go:340` `SetStatus` | `#3258` D-3 已在 `origin/issue-3258` 实现（未合入 `develop`；本单只回归，见 `## Dependencies`） |
| 档案行删除**无任何代码路径** | `backend/main.go:407-412` | `/technician-profiles` 只有 GET/POST/PUT/`:id/status`/`:id/photo`；行删除只能 DB/运维 → Issue 问题 1 第三条路径 |
| 回收后缓存不收敛 | `backend/handlers/user_cache.go:64` `resolveUserCache` / `:199` `reconcileUserCache` | 现状技师候选不看 `status`（#3258 R6 修）；本单回收后必须显式 `reconcileUserCache` 立即收敛 |
| 人员列表按档案过滤（#3258 R7 交付） | `backend/handlers/personnel.go:193` | 本单不重复改，只回归 |
| 审计单点 | `backend/handlers/technician_profile.go:30` `writeTechProfileAudit` → `writeAuditLog`（`backend/handlers/audit_helper.go:22`） | 复用同一审计入口，不新建审计表 |
| 现有 fn 写入/移除客户端 | `#3258` D-1（已实现于 `origin/issue-3258`，**未合入** `develop`）：`services.AssignFunctionalRoles*` / `services.RemoveFunctionalRole*`；逐码移除对 beaconiam 404 `role not assigned to user` 幂等 | 本单**只消费**；`develop` 上仍**零**逐码移除调用点（`grep -rn "RemoveRole" backend/services backend/handlers` 为空） |
| 逐码移除授权依赖 | beaconiam `permission_handler.go:40-50`（`hasRoleWrite` = `IsOwner` 或 fn `role:write`，模板无该码）→ 现状 CLIENT / 结构 `ADMIN` 均 403 | 由 **HiJohns/beaconiam#526**（accepted）D3 同批放开 CLIENT + 结构 ADMIN；未部署前真实环境回收 403，测试用 fake IAM |
| 存量技师多带成员行 | `backend/handlers/staff_invite.go:378-381`（#2405 旧口径：技师邀请写 `merchant_members(role=merchant_staff)`） | 成员移除路径对存量技师**可达**（见 `## Reachability`） |
| `users` 软删判定含档案行（任意 status） | `backend/handlers/member_invite_2114.go:47-65` `hasLocalTenantMembership` | 本单**不改**（Decision Lock D6） |

## 变更设计

### D-1 回收单点（新增 `backend/handlers/technician_capability.go`）

一个文件承载「撤销技师能力」的唯一实现，handler 不得各自拼 IAM 调用或各自改档案状态：

```go
// technicianRevoke 描述一次回收请求。
type technicianRevoke struct {
    TenantID string // "" = 该用户全部租户（账号停用）
    UserID   string
    Source   string // member_remove | account_disable
}

// revokeTechnicianCapability 先回收 IAM 能力，再收敛本地档案与镜像。
// 返回回收的档案数；无 active 档案时为 (0, nil) 且零 IAM 调用。
func revokeTechnicianCapability(ctx context.Context, db *gorm.DB, iam *services.IAMClient, in technicianRevoke) (int, error)
```

执行顺序（**fail-closed 契约**）：

1. 查 `technician_profiles WHERE user_id = ? [AND tenant_id = ?] AND status = 'active'`；无行 → `(0, nil)`，**零 IAM**（幂等）。
2. 解析 `iamSub = resolveIAMSub(db, in.UserID)`（`backend/handlers/member_invite_2114.go:89`）；为空 → 返回错误（不得静默跳过）。
3. 按档案 `tenant_id` 去重后逐个调用 `iam.RemoveFunctionalRole(iamSub, orgID, services.RoleRepairTechnician)`（`backend/services/role_derive.go:36`）。**任一失败立即返回错误，本地零写入**（unbind/删行/停用都不得先发生）。
4. IAM 全部成功后单事务：`technician_profiles.status = 'inactive'`（仅本次命中的 active 行）→ `reconcileUserCache(tx, userID)` → 每个档案一条审计 `writeAuditLog(..., "revoke_technician_capability", "technician_profile", profileID, {source, org_id, code:"repair_technician"})`。
5. 事务失败 → 返回错误（IAM 已回收、本地未变；调用方 500，重试幂等）。
6. 只删 `repair_technician`；**不得**触碰 `merchant_staff` / `site_member` / `customer`（#3258 D-4 双能力并存的对称面）。

错误面：handler 一律 `500` + 固定中文文案「解除维修师能力失败，请稍后重试」，诊断只进 `log.Printf`（#2497 口径）；禁止 `log` 后继续返回 200。

### D-2 路径一：商户直属成员移除（双能力账号 / 存量技师）

`MerchantMemberHandler.RemoveMember`（`backend/handlers/merchant_member.go:716`）在**既有守卫之后、IAM unbind 之前**插入回收：

```
守卫（成员行存在 / 最后负责人 / OWNER 不可移除，均不变）
→ revokeTechnicianCapability{tenant: merchant.OrgID, user: uid, source: "member_remove"}   // 失败 → 500，未解绑、未删行
→ IAM unbind（不变）
→ 删 merchant_members 行（不变）
→ hasLocalTenantMembership 软删判定（不变）
```

理由：IAM 逐码移除要求目标在该 org 仍有 active 关系（beaconiam `permission_handler.go:239-289` 先按 `is_active=true` 找关系），**先回收再解绑**才能命中；反过来会被 404 掩盖成「无能力」。

### D-3 路径二：账号停用

`UserManagementHandler.MarkDeleted`（`backend/handlers/user_management.go:378`）：

```
载入用户（不变）
→ revokeTechnicianCapability{tenant: "", user: id, source: "account_disable"}   // 全租户；失败 → 500，不调 DeleteUser
→ iam.DeleteUser（不变）
→ users.status=inactive + 删 site/merchant 行（不变）
```

顺序理由（Decision Lock D4）：失败方向必须落在「能力已撤、账号仍活」（最小权限），不得落在「账号已停、fn 残留」。

### D-4 路径三：档案删除（人工 DB / 运维）——禁止 + 只读巡检 + 回收 runbook

现状系统没有行删除端点，人工 `DELETE FROM technician_profiles` 会留下「fn 有、本地无 active 档案」的残留。本单的交付是**把这条路径关掉并给出可执行恢复**，不新增行删除端点（`api-endpoint-check` 只允许引用已注册路由；新增档案行删除端点既无法在计划期登记，也与 #3258 的「停用即撤销」语义重复）：

- `docs/ops/technician-capability.md`：**禁止**直接删档案行；撤销统一走 `PUT /api/technician-profiles/:id/status`（`inactive`，`backend/main.go:410`，#3258 D-3 同步删 fn）。
- 同一文档给出**只读**巡检 SQL（两库分查：IAM `user_org_relations.functional_roles` 含 `repair_technician` 且 `is_active=true` ↔ 本地 `technician_profiles.status='active'`，只 `SELECT`），以及残留的回收步骤（Ops 以命名空间管理员身份调 IAM 逐码移除；AI 不执行写库/写 IAM）。
- runbook 必须写清：责任人 = Ops、目标机、回评内容（回收前后 fn 集合）、以及「禁止裸 SQL 改 IAM 库」（`#3258` 存量纠偏同一纪律）。

### D-5 审计动作

新增审计动作名 `revoke_technician_capability`（resource=`technician_profile`），details 恒含 `source`（`member_remove` / `account_disable`）、`org_id`、`code=repair_technician`。审计写失败按 `writeAuditLog` 既有容错（仅日志）不阻塞回收（Decision Lock D5），但回收本身的失败必须阻塞。

## Reachability（新逻辑可达性）

| 入口 | 前置条件 | 本轮核对 |
|---|---|---|
| `MerchantMemberHandler.RemoveMember` → 回收 | 目标在本商户 `merchant_members` 有行，且存在 `technician_profiles(tenant=商户 org, status=active)` | ✅ 存量可达：`#2405` 的技师邀请写 `merchant_members(role=merchant_staff)`（`backend/handlers/staff_invite.go:378-381`）；双能力账号（员工+技师，#2482/#3258）同样有行。纯技师（#3258 后无成员行）不经此路径，撤销走档案状态端点 `PUT /api/technician-profiles/:id/status`（#3258 D-3） |
| `UserManagementHandler.MarkDeleted` → 回收 | 用户可被平台关停（`POST /api/admin/user-management/:id/mark-deleted`，`backend/main.go:498`）；`users.iam_sub` 非空 | ✅ 全量可达（PC 账户管理「标记删除」入口已存在） |
| `revokeTechnicianCapability` 幂等分支 | 无 active 档案 | ✅ 可达：重复关停 / 重复回收时触发，断言零 IAM |
| `MerchantMemberHandler.RemoveMember` → 回收（**命名空间管理员**创建的档案） | 该档案 `tenant_id` = 命名空间租户：`technician_profile.go:240-247` 在操作者**无商户上下文**时取 `profileTenant := middleware.GetTenantID`（`resolveOperatorMerchant2247` 返回 `hasMerchant=false`） | ❌ **不覆盖（D8-B，显式裁决）**：这类档案的能力落在**命名空间 org**，而 `IsMerchantLevelTechnician`（`backend/services/technician_scope.go`）要求 `oid == tid == 商户 org`，不构成商户级维修能力；成员移除按 `tenant_id = merchant.OrgID` 收窄、不命中属**预期**。其回收走档案状态端点 `PUT /api/technician-profiles/:id/status`（#3258 D-3），账号停用路径（`tenant=""`，全租户）同样覆盖 |
| 网点级移除**不得**回收 | `DELETE /api/sites/:id/members/:uid`（`backend/main.go:521`） | ✅ 负例：本单**不**改 `site_member.go:352`，R7 断言零回收调用 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户成员移除回收：先 IAM 回收、后解绑；档案 inactive；`merchant_staff` 保留；审计留痕；IAM 失败 fail-closed | `backend/handlers/technician_capability.go`、`backend/handlers/merchant_member.go`、`backend/handlers/technician_capability_3275_test.go` | `DELETE /api/admin/merchants/:id/members/:uid` | 目标 = 双能力账号（成员行 + active 档案）；变体 1 = fake IAM 对逐码移除返回 403；变体 2 = fake IAM 返回 404 `role not assigned to user`（能力本来就没分配） | linux（sqlite 测试库 + httptest fake IAM） | 逐码移除恰 1 次且 code=`repair_technician`；档案 `status=inactive`；`merchant_staff` 未出现在移除请求中；审计 1 行；IAM 403 → 500 且档案仍 `active`、unbind 调用 0；**fn 已缺失（404）→ 幂等成功：HTTP 200、档案转 `inactive`** | `bash scripts/verify-3275.sh r1` |
| R2 账号停用回收：全部租户档案；先回收后 `DeleteUser`；IAM 失败 fail-closed | `backend/handlers/technician_capability.go`、`backend/handlers/user_management.go`、`backend/handlers/technician_capability_3275_test.go` | `POST /api/admin/user-management/:id/mark-deleted` | 目标 = 1 个 active 档案；变体 1 = 逐码移除 403；变体 2 = 该 org 已无 fn（404 `role not assigned`） | linux（sqlite 测试库 + httptest fake IAM） | 回收调用 1 次且先于 `DeleteUser`；档案 `inactive`；IAM 403 → 500、`DeleteUser` 调用 0、档案仍 `active`；**org 已无 fn（404）→ 停用成功、档案 `inactive`** | `bash scripts/verify-3275.sh r2` |
| R3 幂等：无 active 档案 → 零 IAM 回收；审计动作与 details 形状 | `backend/handlers/technician_capability.go`、`backend/handlers/technician_capability_3275_test.go` | 同 R1（目标只有 inactive 档案） | 档案 `status=inactive` | linux（sqlite 测试库 + httptest fake IAM） | 逐码移除调用 0；成员移除仍成功（unbind 1）；审计表不新增 `revoke_technician_capability` 行 | `bash scripts/verify-3275.sh r3` |
| R4 构建 + 定向用例（handlers 包编译冒烟 + 本单 5 个用例） | `backend/`（整模块） | `go build ./...` + `go test ./handlers -run 'TestTechCapability3275'` | 干净 worktree / fix commit | linux | 两条命令 exit 0；5 个用例全 PASS（无 skip） | `bash scripts/verify-3275.sh r4` |
| R5 规格文档口径：`permissions.md` 回收节（含命名空间档案归属 D8）+ `api.md` 两个端点的回收副作用 | `docs/spec/permissions.md`、`docs/spec/api/api.md`、`scripts/verify-3275.sh` | 无（静态） | 当前 HEAD 文档 | linux | `permissions.md` 含「能力回收」节（三路径 + fail-closed + 只删 `repair_technician` + 审计动作名 + **命名空间管理员创建的档案不属于商户成员能力域**）；`api.md` 的 mark-deleted 与商户成员删除两节各含一句「回收失败 500 且零本地变更」 | `bash scripts/verify-3275.sh r5` |
| R6 Ops runbook：禁止行删除 + 只读巡检 SQL + 残留回收步骤 | `docs/ops/technician-capability.md`、`scripts/verify-3275.sh` | 无（静态，责任人 ops） | 当前 HEAD 文档 | linux | 文档含禁删硬规则 1 条、只读巡检（仅 `SELECT`）2 段（IAM/本地）、回收步骤与回评要求；文档内**无** `INSERT`/`UPDATE`/`DELETE FROM` 写语句 | `bash scripts/verify-3275.sh r6` |
| R7 网点级移除**不得**回收（负例，防止误撤技师能力） | `backend/handlers/site_member.go`、`backend/handlers/technician_capability_3275_test.go` | `DELETE /api/sites/:id/members/:uid` | 目标 = 网点成员 + 同商户 active 技师档案 | linux（sqlite 测试库 + httptest fake IAM） | 逐码移除调用 0；档案仍 `active`；成员行已删 | `bash scripts/verify-3275.sh r7` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 成员移除回收 | 商户 org + 用户（`merchant_members(role=merchant_staff)` + `technician_profiles(status=active)`）+ fake IAM（unbind 200 / 逐码移除 200；变体 1 = 403；变体 2 = 404 `role not assigned to user`） | `DELETE /api/admin/merchants/:id/members/:uid` | `docs/evidence/3275/R1-member-remove.txt` |
| R2 账号停用回收 | 用户（`iam_sub` 非空，1 个 active 档案）+ fake IAM（逐码移除 200／403／404 `role not assigned` + `DeleteUser` 200） | `POST /api/admin/user-management/:id/mark-deleted` | `docs/evidence/3275/R2-account-disable.txt` |
| R3 幂等 | 同 R1 但档案 `status=inactive` | 同 R1 | `docs/evidence/3275/R3-idempotent.txt` |
| R4 构建 | 干净 worktree / fix commit | `cd backend` 构建 + handlers 定向用例 | `docs/evidence/3275/R4-build.txt` |
| R5 规格文档 | 当前 HEAD 的 `docs/spec/permissions.md`（含 D8 命名空间档案归属句）、`docs/spec/api/api.md` | 静态 grep | `docs/evidence/3275/R5-spec-docs.txt` |
| R6 Ops runbook | 当前 HEAD 的 `docs/ops/technician-capability.md` | 静态 grep | `docs/evidence/3275/R6-ops-runbook.txt` |
| R7 网点级负例 | 网点 + 网点成员行 + 同商户 active 档案 + fake IAM | `DELETE /api/sites/:id/members/:uid` | `docs/evidence/3275/R7-site-negative.txt` |

### Assertions

- headers：每个 artifact 首行 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance`），末行 `RESULT: PASS`。**7 个 artifact 全部必须 `dirty=false`**（`verify_lib_dirty` 只看 tracked 修改）：本轮分支上 `R2/R3/R4/R6/R7` 生成时为 `dirty=true` → 重跑前先提交代码与文档改动，再统一重跑 R1–R7，不得留 dirty 证据。
- title/section order：`docs/ops/technician-capability.md` 依次含「## 1. 适用范围」「## 2. 三条回收路径」「## 3. 只读巡检」「## 4. 残留回收步骤」。
- row/label counts：R1 审计行数恰 1；R3 审计行数 0；R1 逐码移除请求数恰 1（负例变体 0 本地变更）。
- ID set：`repair_technician` 是唯一被移除的 code；请求路径中不得出现 `merchant_staff`/`site_member`（R1/R2 断言）。
- derived values：`technician_profiles.status` ∈ {`active`,`inactive`}（不得出现其它值）；回收后 **`users.role`** 不含 `repair_technician`（`reconcileUserCache` 只重算该列）；**`users.roles` 不在本单断言范围** —— 该列唯一 owner 是 `services.DeriveRoles`，在下次派生（登录/角色变更）时才收敛（`backend/handlers/user_cache.go` 的 no-mirror 约定，#2647/#2657）。
- scope：成员移除回收只命中 `technician_profiles.tenant_id = 商户 org`；**命名空间管理员创建的档案（`tenant_id` = 命名空间租户）不在此路径范围**（D8-B），由 `PUT /api/technician-profiles/:id/status` 或账号停用（全租户）回收。
- provenance：artifact 的 commit 必须是本单 fix commit（`FIX_REF` 祖先校验）。
- negative：IAM 403 时本地必须零变更（R1/R2）；IAM 404 `role not assigned` 必须幂等成功而非 500（R1/R2）；网点级移除必须零回收（R7）；文档巡检 SQL 必须零写语句（R6）；`permissions.md` 缺 D8 归属句 → R5 判红。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 身份三层：登录身份 / 功能角色 / 业务开关 | `docs/spec/permissions.md:39-42,254` | 技师 = 功能角色 `repair_technician` + `technician_profiles`；业务开关 = 档案 `status` |
| 功能角色写入/移除客户端 | `#3258` D-1（`services.AssignFunctionalRoles*` / `RemoveFunctionalRole*`） | accepted、未实现 → 本单前置依赖 |
| 逐码移除的 IAM 授权 | beaconiam `permission_handler.go:40-50`（`hasRoleWrite`）与 `:239-289`（先按 `is_active=true` 找关系） | 现状 CLIENT/结构 ADMIN 403；由 beaconiam#526 D3 放开 |
| 商户成员移除现状 | `backend/handlers/merchant_member.go:716` 及 `backend/handlers/merchant_member_remove_2250_test.go` | 测试已具备 fake IAM mux（`services.SetIAMInternalURLForTesting`），本单沿用 |
| 账号停用现状 | `backend/handlers/user_management.go:378` | 本地删 `site_members`/`merchant_members`，无档案处理 |
| 档案状态与派生 | `backend/handlers/technician_profile.go:340`、`backend/handlers/user_cache.go:202` | 回收后必须显式 `reconcileUserCache` |
| 端点注册表 | `bash scripts/api-endpoint-check.sh --extract` | 见下方端点表（本单**不新增**端点） |

**端点核对（Endpoint Table Rule，完整 `METHOD /api/path`）**

| 端点 | 注册位置 | 本单用途 |
|---|---|---|
| `DELETE /api/admin/merchants/:id/members/:uid` | `backend/main.go:479` | R1 回收接入 |
| `POST /api/admin/user-management/:id/mark-deleted` | `backend/main.go:498` | R2 回收接入 |
| `PUT /api/technician-profiles/:id/status` | `backend/main.go:410` | 撤销的正规入口（#3258 D-3；runbook 引用） |
| `DELETE /api/sites/:id/members/:uid` | `backend/main.go:521` | R7 负例（**不回收**） |

**工具与损坏输入**

- `scripts/verify-3275.sh` 是新 runner：首行 provenance、末行 `RESULT:`，token 唯一源 = 本计划 `### Evidence Contract`（#3046）；重命令经 `heavy-run.sh` 单条持锁。Rev 2 要求 `r5` 增 `PERM_HAS_NS_SCOPE`（`grep -c '命名空间管理员创建的档案.*不属于商户成员能力域' docs/spec/permissions.md`），`r1`/`r2` 保留已落地的 `*_FN_MISSING_*` token（由用例输出，runner 不手写取值）。
- 测试用 `testfixtures.SetupTestDB(t)`（sqlite）+ `httptest` fake IAM；IAM 失败用注入 403，不用 sleep/轮询。fake IAM 的 DELETE 分支必须能返回 **404 `{"code":40404,"message":"role not assigned to user"}`**（对齐 beaconiam `permission_handler.go:281`），用于断言 fn 已缺失时幂等成功（R1/R2 变体 2）。
- 归档输入形态：`technician_profiles.tenant_id` 有两种来源 —— 商户上下文（= `merchant.OrgID`，本单回收范围）与命名空间管理员无商户上下文（= 命名空间租户，D8-B 不覆盖）；测试 fixture 必须显式指定其中一种，禁止依赖默认值。
- 损坏输入拒绝：`iam_sub` 为空 → 回收返回错误（不猜、不跳过）；`technician_profiles` 行指向不存在用户 → 错误（不静默）；IAM 返回非 200 → 错误（不吞）。

## Decision Lock

| ID | 决策 | 锁定者 | 锁定条件 | 未锁定/违反时 |
|----|------|--------|----------|----------------|
| D1 | 回收通道 = `#3258` 的 `services.RemoveFunctionalRole`（服务身份）；本单**不**新增第二个逐码移除实现，也**不**预判 #2506/#2507 的集合语义 | architect | `#3258` 合并（`## Dependencies`） | 前置未满足 → `/work` HOLD；出现第二套实现 → REJECT |
| D2 | 只有**商户级**成员移除回收能力；网点级成员移除**不**回收（技师是商户级身份） | architect | 本计划锁定（`docs/spec/permissions.md` 技师口径） | 网点移除回收 → R7 判红 |
| D3 | 「档案删除」不新增行删除端点：撤销 = `status=inactive`（#3258 D-3）；人工删行违规，由只读巡检 + runbook 回收 | architect | 本计划锁定 | 新增未注册端点 → `E_ENDPOINT_UNKNOWN`；`DELETE FROM` 出现 → R6 判红 |
| D4 | 账号停用顺序 = **先回收能力、后 `DeleteUser`** | architect | 本计划锁定 | 反序 → R2 顺序断言判红 |
| D5 | 审计写失败不阻塞回收（`writeAuditLog` 既有容错）；回收失败必须阻塞并 500 | architect | 本计划锁定 | 静默吞 IAM 错误 → 红线 REJECT |
| D6 | `hasLocalTenantMembership`（含 inactive 档案行）口径不改 | architect | 本单 Out of Scope | 顺手改 → 越界 |
| D7 | 授权前置：beaconiam#526（D3 放开 CLIENT + 结构 ADMIN 的逐码移除）未部署时，真实环境回收 403；本单证据用 fake IAM，不据此判失败 | ops | `#526` 部署完成 | 提前宣告生产可用 → 与 `## Ops Follow-up` 冲突 |
| D8 | **命名空间管理员创建的技师档案（`tenant_id` = 命名空间租户）不属于商户成员能力域**：商户成员移除按 `tenant_id = merchant.OrgID` 收窄，**不**按 `tenant_id IN (merchant.OrgID, tenantID)` 扩宽；其回收走 `PUT /api/technician-profiles/:id/status`（#3258 D-3），账号停用路径（`tenant=""`，全租户）亦覆盖。`docs/spec/permissions.md §4.2.1` 必须写明该归属 | architect | 本计划锁定（Round 1 audit Bug 4 / `plan_gap` Gap A） | 扩宽为 `IN (商户, 命名空间)` → 与 D2「技师是商户级身份」冲突且会误撤命名空间级能力，判越界；文档缺该句 → R5 判红 |

## Out of Scope

- **问题 2（PC 技师邀请入口 / `kind=repair_technician` 去留）→ #3276**（Follow-up，Owner 口径待定；本单不含前端改动）。
- 新增档案行删除端点（D3：不新增端点，撤销统一走 `PUT /api/technician-profiles/:id/status`）。
- `users` 软删判定口径（`hasLocalTenantMembership` 计 inactive 档案行，D6）。
- `#2506`/`#2507` 的功能角色集合语义收敛（GET→PUT 覆盖）——若 #2507 先合入，回收应改走其 `syncFunctionalRoles`，另立 Issue。
- 商户/组织停用（`backend/handlers/merchant.go:1062` `merchant.Status=inactive`）时的批量回收。
- 命名空间管理员创建档案的**成员移除**回收（D8-B：不属于商户成员能力域；走状态端点或账号停用）。
- 存量 fn 残留的实际清理（Ops 执行 runbook，AI 不写 IAM/DB）。
- `#3258` 自身的停用/启用双向同步与本地派生过滤（本单只回归）。

## Core Update

> 本单修改两个核心文档（`AGENTS.md` §核心文档：`docs/spec/permissions.md`、`docs/spec/api/api.md`），标记 `[Core Update Required]`。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/permissions.md` | §4.2 只定义 `users.role`/`users.roles` 的**写入**语义，无回收口径 | 新增 §4.2.1「能力回收（#3275）」：三条路径（商户成员移除 / 账号停用 / 档案 `status=inactive` 即撤销）+ fail-closed（IAM 失败 → 零本地变更 + 500）+ 只移除 `repair_technician`（`merchant_staff` 保留）+ 审计动作名 `revoke_technician_capability` + 禁止直接删档案行 + **D8：命名空间管理员创建的档案（`tenant_id` = 命名空间租户）不属于商户成员能力域，其回收走状态端点** | 回收是权限写入的对称面，必须与写入同权威，否则「降权不回收」会再次出现（#2505 同类）；命名空间档案归属必须显式裁决，否则「成员移除不回收」会被读成遗漏 |
| `docs/spec/api/api.md` | §1.5.5 只写档案归属/门控；`POST /api/admin/user-management/:id/mark-deleted`（§账户管理）与 `DELETE /api/admin/merchants/:id/members/:uid` 未写回收副作用 | §1.5.5 增「回收副作用」段；mark-deleted 节与商户成员删除节各增一句「停用/移除前先回收 `repair_technician` 功能角色，回收失败 → `500/50000` 且零本地变更」 | 客户端可见的错误面与副作用变化必须登记（契约维度 3） |

## Dependencies

- #3258

### 依赖与关联说明

- `#3258`（**唯一满足条件 = `status:done`**；当前未满足：Round 2 返工中，未合入 `develop`）：提供 `services.RemoveFunctionalRole`（D-1，404 幂等）与「停用即删 fn」（D-3）。未 done → `/work` HOLD；合入后在 `origin/develop` 上 rebase 并确认 `git log origin/develop..issue-3275` 只剩本单提交，再重跑 R1–R7 与 `pre-ready`。
- 跨仓 `external:HiJohns/beaconiam#526`（accepted）：真实环境逐码移除授权（Decision Lock D7）；本单证据用 fake IAM，故不登记为硬依赖（plan-lint 的依赖块只接受纯数字，跨仓回链落本节）。

## Bug Reflection Matrix

| 现象 | 触发入口 | 根因 | 同类位置 | 修复落点 | 回归行 |
|------|----------|------|----------|----------|--------|
| 成员移除后仍可接手本商户维修 | `DELETE /api/admin/merchants/:id/members/:uid` | 只解绑/删行，不回收 fn 与档案 | `merchant_member.go:716`（本单）+ 邀请旧口径 `staff_invite.go:378` | `technician_capability.go` + `merchant_member.go` | R1 |
| 账号停用后 fn 残留（JWT 未刷新前可继续操作） | `POST /api/admin/user-management/:id/mark-deleted` | 只停用账号/删成员行，档案仍 active | `user_management.go:378` | `technician_capability.go` + `user_management.go` | R2 |
| 停用档案后能力仍在 | `PUT /api/technician-profiles/:id/status` | 只改本地 status | `technician_profile.go:340` | #3258 D-3（本单回归） | R2/R3 |
| 停用技师仍出现在人员列表并被派单 | `GET /api/admin/personnel` | `is_technician` 不看 status | `personnel.go:190` | #3258 R7（本单回归） | R4 |
| 回收后 `users.role` 仍是技师 | 任一回收路径 | 派生不看 status | `user_cache.go:64` | #3258 R6 + 本单显式 `reconcileUserCache` | R1/R2 |
| 网点级移除误撤商户技师能力（过度回收） | `DELETE /api/sites/:id/members/:uid` | 若在共享 handler 里加回收 | `site_member.go:352` | 本单明确不接入 | R7 |
| IAM 回收失败被吞成 200 | 三条路径 | `log` 后继续 | 全仓红线 | `technician_capability.go` 返回错误 → 500 | R1/R2 |
| 回收成功但档案仍 active（半态） | 事务/顺序错误 | 先改本地后调 IAM | `technician_capability.go` | 顺序锁定（IAM → 本地事务） | R1/R2 |
| 存量 fn 残留（本地 active、IAM 无 fn）把成员移除/停用永久卡成 500 | 两条回收路径 | 404 `role not assigned` 被当失败 | `services.removeFunctionalRole`（#3258） | #3258 404 幂等 + R1/R2 变体 2 | R1/R2 |
| 命名空间管理员创建的档案被成员移除误纳入回收（跨域撤权） | `DELETE /api/admin/merchants/:id/members/:uid` | 过滤口径若扩宽到 `tenant IN (商户, 命名空间)` | `technician_capability.go` 查询 | D8-B：保持 `tenant_id = 商户 org`，文档写明归属 | R5 |
| 回收后 `users.roles` 仍含 `repair_technician` 被误报为缺陷 | 任一回收路径 | 该列唯一 owner 是 `services.DeriveRoles`，回收不写 | `user_cache.go`（no-mirror 约定） | 文档与 G0 口径对齐（Gap B） | R1/R2（只断言 `users.role`） |

### Workload

- Size: L
- Basis: 8 个实现/文档文件（1 新 helper + 2 handler 接入 + 1 测试文件 + 1 evidence runner + 1 ops runbook + 2 核心文档）+ 7 条证据行 + 零 DDL/零迁移 + 1 个上游代码依赖（#3258）与 1 个授权依赖（beaconiam#526）；三条回收路径共用一个谓词，拆分会复制回收实现（`services/technician_scope.go:19` 明令禁止各自比较）。Rev 2 只补计划文本与 1 条文档归属句（D8）+ 2 组幂等 token，不新增矩阵行/合同行，不重估 Size。
- Confidence: medium（`services.RemoveFunctionalRole` 的最终签名由 #3258 决定；若其形态变化，只需调整 helper 的单点调用）

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3275.sh r1` | `docs/evidence/3275/R1-member-remove.txt` | runner exit 0；逐码移除来源/次数/code、档案状态、`merchant_staff` 保留、审计行、IAM 403 时本地零变更、fn 已缺失（404）幂等成功 | `MEMBER_REMOVE_FN_REMOVE_CALLS=1`、`MEMBER_REMOVE_CODE_OK=1`、`MEMBER_REMOVE_STAFF_PRESERVED=1`、`MEMBER_REMOVE_PROFILE_INACTIVE=1`、`MEMBER_REMOVE_AUDIT_ROWS=1`、`MEMBER_REMOVE_IAM_FAIL_HTTP=500`、`MEMBER_REMOVE_IAM_FAIL_PROFILE_ACTIVE=1`、`MEMBER_REMOVE_IAM_FAIL_UNBIND_CALLS=0`、`MEMBER_REMOVE_FN_MISSING_HTTP=200`、`MEMBER_REMOVE_FN_MISSING_PROFILE_INACTIVE=1` | 请求里出现 `merchant_staff` 移除、或 IAM 403 时档案变 inactive、或 404 `role not assigned` 被判 500 → 判红 | dev |
| R2 | `bash scripts/verify-3275.sh r2` | `docs/evidence/3275/R2-account-disable.txt` | 回收调用次数、先回收后停用的顺序、档案状态、IAM 403 时 `DeleteUser` 未调用、org 已无 fn（404）仍停用成功 | `DISABLE_FN_REMOVE_CALLS=1`、`DISABLE_REVOKE_BEFORE_DELETE=1`、`DISABLE_PROFILE_INACTIVE=1`、`DISABLE_IAM_FAIL_HTTP=500`、`DISABLE_IAM_FAIL_DELETE_USER_CALLS=0`、`DISABLE_IAM_FAIL_PROFILE_ACTIVE=1`、`DISABLE_FN_MISSING_HTTP=200`、`DISABLE_FN_MISSING_PROFILE_INACTIVE=1` | 先 `DeleteUser` 后回收、或 403 时档案被置 inactive、或 404 `role not assigned` 被判失败 → 判红 | dev |
| R3 | `bash scripts/verify-3275.sh r3` | `docs/evidence/3275/R3-idempotent.txt` | 无 active 档案时零 IAM 回收、成员移除仍成功、审计不新增 | `IDEMPOTENT_FN_REMOVE_CALLS=0`、`IDEMPOTENT_UNBIND_CALLS=1`、`IDEMPOTENT_AUDIT_ROWS=0`、`IDEMPOTENT_HTTP=200` | 无档案仍调用 IAM（浪费/误删风险）、或成员移除失败 → 判红 | dev |
| R4 | `bash scripts/verify-3275.sh r4` | `docs/evidence/3275/R4-build.txt` | 构建 exit 0；handlers 定向用例 exit 0；用例数下限 | `BUILD_RC=0`、`TEST_RC=0`、`TEST_CASES=5` | 任一用例失败或被跳过 0 例 → 判红 | dev |
| R5 | `bash scripts/verify-3275.sh r5` | `docs/evidence/3275/R5-spec-docs.txt` | 规格文档含回收节、D8 命名空间归属句与两个端点的副作用句 | `PERM_HAS_REVOKE_SECTION=1`、`PERM_HAS_FAIL_CLOSED=1`、`PERM_HAS_NS_SCOPE=1`、`API_HAS_MEMBER_REVOKE=1`、`API_HAS_DISABLE_REVOKE=1` | 任一文档缺该口径（尤其 §4.2.1 缺「命名空间管理员创建的档案不属于商户成员能力域」）→ 判红 | dev |
| R6 | `bash scripts/verify-3275.sh r6` | `docs/evidence/3275/R6-ops-runbook.txt` | runbook 四节齐备、巡检仅 `SELECT`、无写语句 | `OPS_SECTIONS=4`、`OPS_HAS_FORBID_DELETE=1`、`OPS_HAS_READONLY_SQL=2`、`OPS_WRITE_STATEMENTS=0` | 出现 `DELETE FROM`/`UPDATE`/`INSERT` → 判红 | ops |
| R7 | `bash scripts/verify-3275.sh r7` | `docs/evidence/3275/R7-site-negative.txt` | 网点级移除零回收、档案仍 active、成员行已删 | `SITE_REMOVE_FN_REMOVE_CALLS=0`、`SITE_REMOVE_PROFILE_ACTIVE=1`、`SITE_REMOVE_MEMBER_ROWS=0` | 网点移除触发回收 → 判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3275/R1-member-remove.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3275/R2-account-disable.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3275/R3-idempotent.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3275/R4-build.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3275/R5-spec-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3275/R6-ops-runbook.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3275/R7-site-negative.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- **`dirty` 必须为 `false`**：`verify_lib_dirty` 只统计 tracked 修改（`git status --porcelain --untracked-files=no`）。若重跑前工作区有未提交的代码/文档改动，artifact 首行会落 `dirty=true`（本轮 `R2/R3/R4/R6/R7` 即此情况）→ 先提交，再 `bash scripts/verify-3275.sh all` 统一重跑；不允许只重跑个别行。
- 每行 artifact 的 `commit` 必须是同一 fix commit（`FIX_REF`），跨行 hash 不一致 → 判红。

## Ops Follow-up

- `Ops: beaconiam#526` 必须先部署：真实环境的逐码移除（CLIENT / 结构 ADMIN）才可用；未部署时回收链路 403（本单证据为 fake IAM，不据此判失败）。
- `Ops: 存量 fn 残留巡检`：按 `docs/ops/technician-capability.md` §3 只读巡检（预生产先跑、生产随后），结果回评「回收前后 fn 集合」。
- 本单**不**提交任何 `--apply` 数据修复脚本（红线：AI 不改 DB/IAM 数据）。

### Files（变更文件清单）

实现：

- `backend/handlers/technician_capability.go`（新增：回收单点 + 审计）
- `backend/handlers/merchant_member.go`（成员移除接入回收）
- `backend/handlers/user_management.go`（账号停用接入回收）
- `backend/handlers/technician_capability_3275_test.go`（新增：R1/R2/R3/R7 用例）

回归参照（本单**不修改**，仅负例断言）：

- `backend/handlers/site_member.go`（网点级移除：必须保持「零回收」）

验证与证据：

- `scripts/verify-3275.sh`（新增：R1–R7 runner）
- `docs/evidence/3275/plan.md`
- `docs/evidence/3275/evidence.json`
- `docs/evidence/3275/pre-ready-3275.json`
- `docs/evidence/3275/R1-member-remove.txt`
- `docs/evidence/3275/R2-account-disable.txt`
- `docs/evidence/3275/R3-idempotent.txt`
- `docs/evidence/3275/R4-build.txt`
- `docs/evidence/3275/R5-spec-docs.txt`
- `docs/evidence/3275/R6-ops-runbook.txt`
- `docs/evidence/3275/R7-site-negative.txt`

文档：

- `docs/spec/permissions.md`（§4.2.1 能力回收）
- `docs/spec/api/api.md`（§1.5.5 回收副作用 + mark-deleted / 商户成员删除两句）
- `docs/ops/technician-capability.md`（新增：三路径 + 只读巡检 + 残留回收 runbook）

*Model: deepseek/deepseek-flash*


