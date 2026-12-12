## Accepted Plan (Rev 1)

Issue: #3343 — [Follow-up] `revokeTechnicianCapability` 只把 beaconiam 404 `role not assigned to user` 视为幂等
Checks-Index: v1

> - selector：`bash /home/coder/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract" --files "backend/services/functional_roles.go,backend/services/functional_roles_3343_test.go,backend/handlers/technician_capability.go,backend/handlers/technician_capability_3275_test.go,backend/handlers/technician_capability_3343_test.go,backend/handlers/technician_profile.go,docs/ops/technician-capability.md,docs/ops/technician-identity.md,docs/spec/permissions.md,docs/spec/api/api.md,scripts/verify-3343.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - selector 输出 `WARN:CHECK_CAP dropped=` 列表；其中本单**手工执行并写入本计划**的被丢弃模块 = `silent-error-check`（放宽只覆盖两类「前置缺失」404，其它非 2xx 一律 fail-closed，见 `## Decision Lock` D2）、`core-update-audit`（见 `## Core Update`）、`reachability`（见 `## Reachability`）、`db-migration-check`（零 DDL、零 `database/migrations/` 变更）、`evidence-provenance`（见 `## Artifact Provenance`）。无 `WARN:CHECK_UNKNOWN_TAG`。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `cat` / `plan-lint`；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 逐码回收客户端只认一种 404 | `backend/services/functional_roles.go:210`（`develop`） | `statusCode == 404 && strings.Contains(body,"role not assigned")` → nil；其余非 2xx → error。`user not found in organization` 落在 error 分支 |
| beaconiam RemoveRole 的两种 404 | beaconiam `internal/handler/permission_handler.go:269`（`First` 按 `is_active=true` 找关系失败）与 `:282`（关系在、`functional_roles` 不含该码） | 前者 = 该 org 无 active 关系（已解绑 / 已停用 / 账号已停用），后者 = 能力未分配。两者都表示「该 org 上不存在该能力」 |
| 回收单点逐 org 调客户端，任一 error 即 return | `backend/handlers/technician_capability.go:110`（`services.RemoveFunctionalRole`） | 因此「本地档案 active、IAM 关系已停用」的存量残差态下，成员移除与账号停用恒定 `500` |
| 两条生产入口的 500 面 | `backend/handlers/merchant_member.go`（`RemoveMember` 回收先于解绑）、`backend/handlers/user_management.go`（`MarkDeleted` 回收先于 `DeleteUser`） | 失败方向是安全的（本地零变更），但 Ops 纠偏入口在最需要它的数据集上不可用 |
| 第三条回收路径同样被卡 | `backend/handlers/technician_profile.go:417`（`SetStatus` → `RemoveFunctionalRoleWithToken`） | 关系已停用时 `PUT /api/technician-profiles/:id/status`（`inactive`）同样 500；客户端单点修复后一并解除 |
| 赋权（POST）路径语义**不同** | `backend/services/functional_roles.go:162`（`assignFunctionalRoles`） | IAM 赋权端点（beaconiam `AssignRoles`）的 404 `user not found in organization` 表示关系未生效（#2788 现象②），必须继续透出为错误；本单**不改**该分支 |
| ops runbook 镜像表述失真 | `docs/ops/technician-capability.md:19` | 写「单事务改档案 + 重算 `users.role/roles` 镜像」；实现只写 `users.role`（`reconcileUserCache`），`users.roles` 唯一 owner 是 `services.DeriveRoles`（#2647/#2657，与 `docs/spec/permissions.md:285-287` 口径冲突） |
| ops runbook 失败分类不完整 | `docs/ops/technician-capability.md:101-104` | 只列 `404 role not assigned` / `403` / 其它 5xx 三类，缺「关系不存在/已停用」的 404 |
| 同类镜像表述的其它落点 | `docs/ops/technician-identity.md:29`、`:71`、`backend/handlers/technician_profile.go:429` | 同样把停用效果写成 `users.role/roles` 双列镜像（`technician-capability.md:19` 的同类句） |
| 规格口径现状 | `docs/spec/permissions.md:285`、`docs/spec/api/api.md:128-133`、`:5923`、`:8468` | 只登记 `404 role not assigned` 为幂等成功，未登记第二种 404 |
| 既有断言中**无**「关系缺失 404 必须报错」的用例 | `grep -rn "user not found in organization" backend` → 命中全部是**赋权/绑定**路径用例（`create_user_invite_deferred_2800_test.go`、`member_role_change_pending_2815_test.go`、`merchant_create_atomic_3318_test.go`、`merchant_create_deferred_2819_test.go`、`pending_role_change_2816_test.go`、`site_create_admin_guard_2479_test.go`、`site_create_deferred_roles_2842_test.go`） | 回收路径零覆盖 → 本单**不需要翻转既有断言**，但要补红绿实证（见 `### 语义变更与断言翻转`） |
| fake IAM 现状 | `backend/handlers/technician_capability_3275_test.go:37-141`（`fakeCapIAM3275`） | 只模拟 `removeNotFound`（404 `role not assigned`）与 `failRemove`（403）；缺「关系缺失」与「其它 404」两种响应 |
| 服务端单测 fake 现状 | `backend/services/functional_roles_3258_test.go:30-127`（`fakeRoleIAM3258`） | `deleteStatus` + `deleteBody` 可注入任意 DELETE 响应 → 本单直接复用，不新增 fake |
| 端点注册表 | `bash scripts/api-endpoint-check.sh --extract` | 本单**不新增、不改**任何端点（只改客户端 404 判定与文档口径） |

**端点核对（Endpoint Table Rule，完整 `METHOD /api/path`）**

| 端点 | 注册位置 | 本单用途 |
|---|---|---|
| `DELETE /api/admin/merchants/:id/members/:uid` | `backend/main.go`（`RemoveMember` 路由） | R1 生产入口（成员移除） |
| `POST /api/admin/user-management/:id/mark-deleted` | `backend/main.go`（`MarkDeleted` 路由） | R2 生产入口（账号停用） |
| `PUT /api/technician-profiles/:id/status` | `backend/main.go`（`SetStatus` 路由） | 第三条回收路径（文档口径，本单不改 handler） |

## 变更设计

### D-1 客户端幂等谓词（`backend/services/functional_roles.go`，唯一单点）

`removeFunctionalRole` 的 404 判定从「单条文案」扩为「两类前置缺失」：

```go
// isIdempotentRemoveMiss 判定逐码回收的 404 是否属于「目标态已达成」：
//   role not assigned to user      —— 关系在、该能力本来就没分配；
//   user not found in organization —— 该 org 无 active 关系（已解绑/已停用），
//                                     关系级 fn 不存在，能力同样已不存在。
// 其它 404（未知端点、网关 404 页）不豁免，仍 fail-closed。
func isIdempotentRemoveMiss(respBody []byte) bool

// removeFunctionalRole 内：
if statusCode == http.StatusNotFound && isIdempotentRemoveMiss(respBody) {
    return nil
}
```

理由：回收语义是「**确保能力不存在**」，`RemoveRole` 的两种 404 都是「该 org 上本来就没有这个能力」的不同成因；按失败处理会让「本地档案 active、IAM 关系已停用」的存量残差态永久 500（本单的核心缺陷）。

边界（不放宽）：

- 只在 `statusCode == 404` 且 body 命中上述两类文案时生效；**403**（`HiJohns/beaconiam#526` 未部署，CLIENT / 结构 ADMIN 无 `role:write`）、**5xx**、超时、**其它 404**（未知端点/网关页）仍返回错误 → 调用方 500 且本地零变更（fail-closed 红线不变）。
- **赋权路径（`assignFunctionalRoles`，POST）不动**：那里的 404 表示关系未生效，必须继续报错（#2788）。
- 不新增第二套判定：`RemoveFunctionalRole` / `RemoveFunctionalRoleWithToken` 共用本单点（`docs/ops/technician-identity.md` 的「实现单点」纪律）。

### D-2 回归用例（两类 404 + 其它 404 负例，红绿可证）

`backend/handlers/technician_capability_3275_test.go`（只扩 fake，不改既有断言）：

- `fakeCapIAM3275` 增 `removeMissingMode string` 与 `setRemoveMissingMode(mode)`：
  - `relation` → `404 {"error":"user not found in organization"}`；
  - `unknown` → `404 {"error":"not found"}`（非幂等文案，必须仍 fail-closed）。
  - 默认 `""` → 既有 #3275 用例行为完全不变（零断言翻转）。
- 新增 `backend/handlers/technician_capability_3343_test.go`（复用 `technician_capability_3275_test.go` 的 fixture/调用辅助，不复制实现）：
  - `TestTechCapability3343MemberRemoveRelationMissing`：成员移除 + `relation` 变体 → 200 / 档案 inactive / 成员行删除 / 审计 1 行；`unknown` 变体 → 500 / 档案 active / 成员行保留。
  - `TestTechCapability3343AccountDisableRelationMissing`：账号停用 + `relation` 变体 → 200 / 档案 inactive / 账号 `inactive` / `DeleteUser` 1 次；`unknown` 变体 → 500 / 账号仍 active / `DeleteUser` 0 次。
- 新增 `backend/services/functional_roles_3343_test.go`（复用 `fakeRoleIAM3258` 的 `deleteStatus` / `deleteBody`）：
  - `TestFunctionalRoleRemoveIdempotent3343`，4 个子用例：`relation_missing`（404 关系缺失 → nil）、`role_not_assigned`（404 未分配 → nil，回归既有语义）、`unknown_404`（404 其它文案 → error）、`forbidden`（403 → error）。
- 红绿实证：回退 D-1（判定恢复为只认 `role not assigned`）→ R1/R2 的 `*_REL404_HTTP` 变 500、R3 的 `SVC_RELATION_MISSING_OK` 变 0；恢复 D-1 → 全绿（`RESULT: PASS`）。
- **第三变体落点**：本单把「IAM 关系已停用 → 成员移除/账号停用仍成功」放在新文件 `technician_capability_3343_test.go`，而**不改写** #3275 的 `TestTechCapability3275MemberRemove` / `TestTechCapability3275AccountDisable`：fixture、fake IAM 与调用辅助全部复用，行为等价覆盖；#3275 已进入验收态（`status:waitForConfirm`），其矩阵/合同/证据按 Issue #183 冻结，改写会让两单的证据基线互相污染（见 `## Decision Lock` D10）。

### D-3 口径修正（文档 + 一处代码注释）

| 文件 | 改法 |
|---|---|
| `docs/ops/technician-capability.md:19` | 「单事务改档案 + 重算 `users.role/roles` 镜像 + 写审计」→「单事务改档案 + 重算 `users.role` 派生 + 写审计（`users.roles` 的唯一 owner 是 `services.DeriveRoles`，下一次派生收敛，#2647/#2657）」 |
| `docs/ops/technician-capability.md:99-105` | 失败分类补第 1 类：`404 user not found in organization`（该 org 无 active 关系：已解绑/已停用）= **回收已完成**，按成功处理，不是故障 |
| `docs/ops/technician-identity.md:29`、`:44`、`:71` | 载体列改「`technician_profiles.status` + `users.role` 派生（`users.roles` 由 `services.DeriveRoles` 收敛）」；幂等句补第二类 404；纠偏收敛句改「`users.role` 派生、IAM 关系角色、fn 能力三者一致；`users.roles` 在下次派生时收敛」 |
| `docs/spec/permissions.md:285` | §4.2.1 幂等句扩为两类 404（关系不存在/已停用 + 能力未分配），并注明三条回收路径共用 |
| `docs/spec/api/api.md:128-133`、`:5923`、`:8468` | 三处「回收副作用」各补同一句两类 404 口径（§1.5.5 摘要 + `POST /api/admin/user-management/:id/mark-deleted` + `DELETE /api/admin/merchants/:id/members/:uid`） |
| `backend/handlers/technician_capability.go:19-22` | 注释把幂等口径扩为两类 404（与实现同步） |
| `backend/handlers/technician_profile.go:429` | 注释「`users.role/roles` 镜像在同一事务内收敛」→「`users.role` 派生收敛（`users.roles` 由 `services.DeriveRoles` 收敛）」 |

`docs/ops/*` 与 `docs/spec/*` 均为**只读巡检 runbook / 规格口径**，本单不新增写语句（runbook 的 SQL 必须保持全 `SELECT`）。

## Reachability（新逻辑可达性）

| 入口 | 前置条件 | 本轮核对 |
|---|---|---|
| `DELETE /api/admin/merchants/:id/members/:uid` → 回收 → 客户端 404 | 目标在本商户 org 有 `technician_profiles(status=active)`，且 beaconiam 该 (user, org) 关系不存在或 `is_active=false` | ✅ 可达：这正是 issue 正文描述的存量残差态（本地 active、IAM 关系已停用）；IAM 侧 `permission_handler.go:266-269` 的 `First(... is_active=true)` 命中失败即 404 |
| `POST /api/admin/user-management/:id/mark-deleted` → 回收 → 客户端 404 | 同上（全租户扫描时至少一个 org 关系已停用） | ✅ 可达：账号停用会遍历该用户全部租户档案；任一 org 关系已停用即触发 |
| `PUT /api/technician-profiles/:id/status`（`inactive`）→ 客户端 404 | 该档案 tenant 上关系已停用 | ✅ 可达（第三条路径共用同一客户端单点）；本单只回归口径，不改该 handler |
| 关系存在且能力已分配（正常回收） | 关系 active、`functional_roles` 含 `repair_technician` | ✅ 不变：删除成功返回 200，`isIdempotentRemoveMiss` 不参与 |
| 其它 404（未知端点 / 网关页） | 端点错误或上游异常 | ✅ 负例：`unknown` 变体走 fail-closed 分支（R1/R2/R3），证明放宽不是「任何 404 都成功」 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户成员移除：IAM 关系缺失 404 视为回收完成（幂等），其它 404 仍 fail-closed | `backend/services/functional_roles.go`、`backend/handlers/technician_capability_3343_test.go`、`backend/handlers/technician_capability_3275_test.go` | `DELETE /api/admin/merchants/:id/members/:uid` | 目标 = 成员行 + `technician_profiles(active)` + fake IAM 逐码回收返回 404 `user not found in organization`；负例 = fake IAM 返回 404 `{"error":"not found"}` | linux（sqlite 测试库 + httptest fake IAM） | 目标：HTTP 200、档案 `inactive`、成员行删除、审计 1 行；负例：HTTP 500、档案仍 `active`、成员行保留 | `bash scripts/verify-3343.sh r1` |
| R2 账号停用：关系缺失 404 视为回收完成，其它 404 仍 fail-closed 且不停用账号 | `backend/services/functional_roles.go`、`backend/handlers/technician_capability_3343_test.go` | `POST /api/admin/user-management/:id/mark-deleted` | 目标 = 1 个 active 档案 + fake IAM 404 `user not found in organization`；负例 = fake IAM 404 `{"error":"not found"}` | linux（sqlite 测试库 + httptest fake IAM） | 目标：HTTP 200、档案 `inactive`、`users.status=inactive`、`DeleteUser` 1 次；负例：HTTP 500、账号仍 `active`、`DeleteUser` 0 次 | `bash scripts/verify-3343.sh r2` |
| R3 客户端谓词单测：两类 404 成功，其它 404 / 403 仍报错 | `backend/services/functional_roles.go`、`backend/services/functional_roles_3343_test.go` | `services.RemoveFunctionalRole` / `RemoveFunctionalRoleWithToken`（IAM 逐码回收端点，beaconiam `RemoveRole`） | 4 个子用例：404 关系缺失、404 能力未分配、404 其它文案、403 forbidden | linux（httptest fake IAM，复用 #3258 fake 的 DELETE 注入） | 前两者 nil；后两者必须返回 error（不放宽） | `bash scripts/verify-3343.sh r3` |
| R4 规格文档：两类 404 幂等口径登记（§4.2.1 + api.md 三处） | `docs/spec/permissions.md`、`docs/spec/api/api.md` | 静态（当前 HEAD 文档） | 回收副作用三节 + 权限回收节 | linux（静态 grep） | 四处均含「关系不存在/已停用」404 = 回收完成；不得只写 `role not assigned` | `bash scripts/verify-3343.sh r4` |
| R5 Ops 口径：镜像只写 `users.role`、失败分类覆盖两类 404、runbook 零写语句 | `docs/ops/technician-capability.md`、`docs/ops/technician-identity.md`、`backend/handlers/technician_profile.go` | 静态（当前 HEAD 文档与注释） | runbook §1 顺序固定行 + §4 分类 + identity 幂等/镜像句 | linux（静态 grep） | 顺序固定行不再出现 `users.role/roles`；runbook 含两类 404 分类与 `DeriveRoles` 单一 owner；identity 幂等句含第二类 404；代码注释含 `DeriveRoles`；runbook 无 INSERT/UPDATE/DELETE 写语句 | `bash scripts/verify-3343.sh r5` |
| R6 构建 + 定向用例（handlers + services 两包） | `backend/services/functional_roles.go`、`backend/services/functional_roles_3343_test.go`、`backend/handlers/technician_capability_3343_test.go`、`scripts/verify-3343.sh` | `cd backend && go build ./...`；定向 `go test ./handlers -run 'TestTechCapability3343' -count=1` 与 `go test ./services -run 'TestFunctionalRoleRemoveIdempotent3343' -count=1` | 干净 worktree / fix commit | linux | 构建 exit 0；两包定向用例 exit 0；`--- PASS` 行数下限 7（2 个 handler 用例 + 1 个顶层 services 用例 + 4 个子用例） | `bash scripts/verify-3343.sh r6` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 成员移除关系缺失 404 | 商户 org + 用户（`merchant_members(role=merchant_staff)` + `technician_profiles(status=active)`）+ fake IAM（unbind 200；逐码回收 404 `user not found in organization`；负例 404 `{"error":"not found"}`） | `DELETE /api/admin/merchants/:id/members/:uid` | `docs/evidence/3343/R1-member-remove-relation-missing.txt` |
| R2 账号停用关系缺失 404 | 用户（`iam_sub` 非空 + 1 个 active 档案）+ fake IAM（逐码回收两种 404 + `DeleteUser` 200） | `POST /api/admin/user-management/:id/mark-deleted` | `docs/evidence/3343/R2-account-disable-relation-missing.txt` |
| R3 客户端谓词 | `fakeRoleIAM3258` 注入 DELETE 响应：`{"error":"user not found in organization"}` / `{"error":"role not assigned to user"}` / `{"error":"not found"}` / 403 | `services.RemoveFunctionalRole`（IAM 逐码回收端点） | `docs/evidence/3343/R3-client-predicate.txt` |
| R4 规格文档 | 当前 HEAD 的 `docs/spec/permissions.md` §4.2.1、`docs/spec/api/api.md` §1.5.5 + §8.11.4a + §12.3.5.4 | 静态 grep | `docs/evidence/3343/R4-spec-docs.txt` |
| R5 Ops 口径 | 当前 HEAD 的 `docs/ops/technician-capability.md`、`docs/ops/technician-identity.md`、`backend/handlers/technician_profile.go` | 静态 grep | `docs/evidence/3343/R5-ops-docs.txt` |
| R6 构建与定向用例 | 干净 worktree / fix commit；一次性测试库（环境变量提供） | `cd backend` 构建 + handlers/services 定向用例 | `docs/evidence/3343/R6-build.txt` |

### Assertions

- headers：每个 artifact 首行 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance`），末行 `RESULT: PASS`；6 个 artifact 全部 `dirty=false`（重跑前先提交代码与文档，禁止留 `dirty=true` 证据）。
- title/section order：`docs/ops/technician-capability.md` 依次含「## 1. 适用范围」「## 2. 三条回收路径」「## 3. 只读巡检」「## 4. 残留回收步骤」（#3275 R6 已锁定，本单不得破坏）。
- row count：R1 审计行恰 1；`--- PASS` 行数下限 7（R6）。
- ID set：`repair_technician` 仍是唯一被移除的 code；负例变体不得触碰 `merchant_staff`（沿用 #3275 既有断言，本单不新增 `merchant_staff` 变体）。
- derived values：回收后 `users.role` 不含 `repair_technician`；`technician_profiles.status ∈ {active, inactive}`；`users.roles` **不在**断言范围（唯一 owner `services.DeriveRoles`）。
- provenance：artifact 的 commit 必须是本单 fix commit（`FIX_REF` 祖先校验，`verify_lib_commit`）。
- negative：其它 404（`{"error":"not found"}`）必须 500 且本地零变更（R1/R2）；403 必须 error（R3）；ops runbook 必须零 `INSERT`/`UPDATE`/`DELETE FROM`（R5）；规格文档若仍只写单类 404 → R4 判红。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 回收语义 = 确保能力不存在 | `backend/handlers/technician_capability.go:1-33`（契约注释）、`docs/spec/permissions.md:275-295` | fail-closed 顺序（IAM → 本地事务）不变；本单只扩 404 判定 |
| beaconiam `RemoveRole` 的两种 404 | beaconiam `internal/handler/permission_handler.go:266-282`（`origin/main`） | 关系查询带 `is_active=true`；两种 404 均为「该 org 上无此能力」 |
| 逐码回收客户端 | `backend/services/functional_roles.go:187-216`（`develop`） | 唯一请求构造点；`RemoveFunctionalRole` / `RemoveFunctionalRoleWithToken` 共用 |
| 赋权（POST）分支 | `backend/services/functional_roles.go:162-186` | 404 语义不同（关系未生效）→ 本单不动，靠 R3 的 `unknown_404` 负例守边界 |
| fake IAM（handlers） | `backend/handlers/technician_capability_3275_test.go:37-141` | 现只有 `removeNotFound`（role not assigned）与 `failRemove`（403）；扩两个模式，默认不改变既有用例 |
| fake IAM（services） | `backend/services/functional_roles_3258_test.go:30-127` | `deleteStatus` / `deleteBody` 可注入任意 DELETE 响应，直接复用 |
| 文档口径现状 | `docs/ops/technician-capability.md:19,101-104`、`docs/ops/technician-identity.md:29,44,71`、`docs/spec/permissions.md:285`、`docs/spec/api/api.md:128-133,5923,8468`、`backend/handlers/technician_profile.go:429` | 全部只登记单类 404，或写 `users.role/roles` 双列镜像 |
| 端点注册表 | `bash scripts/api-endpoint-check.sh --extract` | 本单零端点变更；矩阵引用的三个端点均已在册 |

**工具与损坏输入**

- `scripts/verify-3343.sh` 是新 runner：首行 provenance、末行 `RESULT:`，token 唯一源 = 本计划 `### Evidence Contract`（#3046）；重命令经 `heavy-run.sh` 单条持锁；不透传 `-timeout`、不跑包级全量套件（P20）。
- 测试库由**环境变量**提供（`POSTGRES_HOST` / `POSTGRES_PORT` / `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TUNELOOP_TEST_DB`），脚本不写死主机名；数据库不可达时 `go test` 直接非 0（禁 skip），不静默判绿。
- 损坏输入拒绝：`iam_sub` 为空 → 回收报错（不猜不跳）；`technician_profiles` 行 tenant 为空 → 报错；IAM 403/5xx/未知 404 → 报错（本单不放宽）。
- 盲区声明：本单不引入 AST/代码生成工具；文档行用定段 `awk`/`grep` 断言（按标题切段），不做全文存在性判断，避免「别处也写了」造成假绿。

## Decision Lock

| ID | 决策 | 锁定者 | 锁定条件 | 未锁定/违反时 |
|----|------|--------|----------|----------------|
| D1 | 放宽口径落在**客户端单点** `services.removeFunctionalRole`（而非在 `revokeTechnicianCapability` 先读关系状态再跳过）：请求方语义就是「确保能力不存在」，两条回收通道（`RemoveFunctionalRole` / `RemoveFunctionalRoleWithToken`）与三条生产路径共用同一谓词，避免第二套判定 | architect | 本计划锁定（issue 正文 `proposed_acceptance` 给出的第一个选项） | 在 handler 里另写关系预检 → 双判定，判越界；不动客户端 → R1/R2/R3 判红 |
| D2 | 只放宽「两类前置缺失 404」；403 / 5xx / 超时 / **其它 404** 仍 fail-closed（`unknown` 变体必须 500） | architect | 本计划锁定 | 任何 404 一律成功 → R3 `SVC_UNKNOWN_404_ERR` 与 R1/R2 负例判红（放宽红线） |
| D3 | **赋权路径（POST `assignFunctionalRoles`）不改**：404 `user not found in organization` 仍报错（#2788/#2800 的 deferred 语义依赖它） | architect | 本计划锁定 | 顺手改 POST → R3 新增边界断言缺失，review 直接 REJECT |
| D4 | `users.roles` 不是回收链路的写入目标：口径统一为「只重算 `users.role` 派生，`users.roles` 由 `services.DeriveRoles` 收敛」 | architect + Owner（#2647/#2657 既定口径） | 本计划锁定 | 文档再次写成 `users.role/roles` 镜像 → R5 判红 |
| D5 | 不新增端点、不改 `technician_profiles` 结构、零 DDL / 零迁移 | architect | 本计划锁定 | 出现 DDL/端点 → REJECT |
| D6 | 证据用 fake IAM；beaconiam#526（CLIENT / 结构 ADMIN 逐码移除授权）未部署时**真实环境**仍 403，属部署侧前置，不据此判本单失败 | ops | #526 部署完成（Ops 回评） | 提前宣告生产可用 → 与 `## Ops Follow-up` 冲突 |
| D7 | 文档口径同步范围 = `docs/spec/permissions.md`、`docs/spec/api/api.md`、`docs/ops/technician-capability.md`、`docs/ops/technician-identity.md` + 两处代码注释（`technician_capability.go` 幂等理由、`technician_profile.go` 镜像句）：同一语义不得只改一处（漏改即为下一轮 audit 的同类 Bug） | architect | 本计划锁定 | 任一落点遗漏 → R4/R5 判红 |
| D8 | 本单不拆分：一条谓词 + 其契约文档 + 证据，拆成「代码/文档」两个 Issue 会复制同一验收口径并制造依赖链 | architect | 本计划锁定 | 拆分 → 需重新 baseline，本计划作废 |
| D9 | issue 正文由 `ops-followup.sh`（`followup:v1`）机器生成，缺 `## Core Update` 章节；**计划内** `## Core Update` 表为权威（`/work`、`/review` 消费），不再为本单回填正文 | architect | 本计划锁定 | 计划缺 Core Update → 不得 accept |
| D10 | 第三变体写在新测试文件（`technician_capability_3343_test.go`），**不**改写 #3275 已验收态的 R1/R2 用例与证据；两者复用同一 fake/fixture，覆盖等价 | architect | 本计划锁定 | 改写 #3275 用例 → 两单证据基线互相污染，review REJECT |

## Out of Scope

- beaconiam 侧任何改动（`HiJohns/beaconiam` 仓）：本单只消费其 `RemoveRole` 的既有响应；401/403 授权放开由 #526 承担。
- IAM 赋权端点（beaconiam `AssignRoles`）与组织绑定端点（beaconiam bind）的 404 语义（D3）。
- `technician_profiles` 结构/索引/迁移、任何 `database/migrations/` 变更（D5）。
- 前端（`frontend-mobile` / `frontend-pc`）改动：两条入口的 500 文案与按钮无变化。
- 存量 fn 残留的**实际清理执行**（Ops 按 runbook 执行，AI 不写 IAM/DB）。
- #3258 / #3275 已验证过的回收顺序、审计形状、网点级负例（本单只回归，不重写）。
- `docs/ops/technician-identity.md` 之外的技师域文档（如 `docs/topics/iam/*`）不做全量口径重写。

## Core Update

> 本单修改两个核心文档（`AGENTS.md` §核心文档：`docs/spec/permissions.md`、`docs/spec/api/api.md`），标记 `[Core Update Required]`。文档改动先于代码改动落地（同一提交内，文档先行提交）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/permissions.md` | §4.2.1（`:285`）只写「404 `role not assigned to user` = 回收完成」 | 幂等句扩为两类 404：`role not assigned to user`（能力未分配）与 `user not found in organization`（该 org 无 active 关系：已解绑/已停用）；注明三条回收路径共用 | 客户端幂等集合变化属**契约面**；不登记会让实现与规格再次漂移 |
| `docs/spec/api/api.md` | §1.5.5（`:128-133`）只写回收失败 500 + 零本地变更；§8.11.4a（`:5923`）与 §12.3.5.4（`:8468`）只登记单类 404 | 三处各补同一句：404 `user not found in organization`（关系不存在/已停用）与 404 `role not assigned to user` 同样视为回收完成（幂等），不判失败；403/5xx 仍 500 且零本地变更 | 端点的错误面变化必须登记（契约维度 3）；否则接入方会把「500 才是异常」读错 |

## Dependencies

无

### 依赖与关联说明

- #3258（`status:done`，已合入 `develop`）：提供 `services.RemoveFunctionalRole*`（404 幂等单点）与「停用即删 fn」。已满足，非阻塞。
- 跨仓 `external:HiJohns/beaconiam#526`（`status:accepted`，未部署）：真实环境逐码移除授权（Decision Lock D6）。本单证据用 fake IAM，故不登记为硬依赖；上线验证归 Ops。

## 语义变更与断言翻转

| 语义 | 变更前 | 变更后 | 既有断言处理 |
|---|---|---|---|
| 逐码回收遇到 404 `user not found in organization` | error（调用方 500） | nil（回收完成） | **无既有断言需要翻转**：`grep -rn "user not found in organization" backend` 的命中全部是赋权/绑定路径用例（见 `## 现状核对` 对应行），回收路径零覆盖 |
| 逐码回收遇到 404 `role not assigned to user` | nil | nil（不变） | 保留 #3258/#3275 既有断言（R3 `role_not_assigned` 子用例回归） |
| 逐码回收遇到其它 404 / 403 / 5xx | error | error（不变） | R1/R2 负例 + R3 `unknown_404` / `forbidden` 子用例**新增**负例断言（证明放宽不是「任何 404 都成功」） |

## Bug Reflection Matrix

| 现象 | 触发入口 | 根因 | 同类位置 | 修复落点 | 回归行 |
|------|----------|------|----------|----------|--------|
| 本地档案 active、IAM 关系已停用时成员移除恒 500 | `DELETE /api/admin/merchants/:id/members/:uid` | 客户端只认一种 404 文案 | `services/functional_roles.go:210` | D-1 谓词扩展 | R1 |
| 同形态账号停用恒 500（Ops 纠偏入口不可用） | `POST /api/admin/user-management/:id/mark-deleted` | 同上 | 同上 | D-1 | R2 |
| 档案停用（第三条路径）同形态 500 | `PUT /api/technician-profiles/:id/status`（`inactive`） | 同上（`RemoveFunctionalRoleWithToken` 共用单点） | 同上 | D-1 | R3 |
| 放宽过度：未知 404（端点写错/网关页）被当成功 → 能力残留却本地停用 | 三条回收路径 | 只按状态码判定而忽略 body | `services/functional_roles.go:210-216` | D-2 负例（`unknown` 变体必须 500） | R1/R2/R3 |
| 赋权路径被顺手放宽 → 关系未生效被静默吞掉（#2788 复现） | `POST /api/admin/merchants/:id/invites` 等 | 两个方法共用函数体 | `services/functional_roles.go:162` | D3 明确不动 POST + R3 边界负例 | R3 |
| ops runbook 写「重算 `users.role/roles` 镜像」 | 人工按 runbook 执行回收 | 实现只写 `users.role`（`users.roles` owner = `DeriveRoles`） | `docs/ops/technician-capability.md:19`、`technician-identity.md:29,71`、`technician_profile.go:429` | D-3 口径修正 | R5 |
| runbook 失败分类缺「关系缺失」→ Ops 误判为故障并直连 DB 绕过 | 回收 500 后的处置 | 分类只列 3 类 | `docs/ops/technician-capability.md:99-105` | D-3 补分类 | R5 |
| 规格文档只登记单类 404 → 接入方按规格实现，重现同一缺陷 | 客户端接入 | 契约未覆盖第二种成因 | `permissions.md:285`、`api.md:128,5923,8468` | Core Update | R4 |

### Workload

- Size: L
- Basis: 11 个实现/文档文件（1 个客户端谓词 + 1 个 fake 扩展 + 2 个新测试文件 + 2 处代码注释 + 4 份文档 + 1 个 evidence runner）+ 6 条证据行 + 零 DDL/零迁移/零端点变更 + 无跨仓代码依赖（beaconiam#526 仅部署侧）；不拆分的理由见 Decision Lock D8（同一谓词 + 同一契约口径，拆分会复制验收与依赖链）。
- Confidence: high（改动集中在单点谓词，回归面由两个既有 fake 与三个生产入口覆盖）

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3343.sh r1` | `docs/evidence/3343/R1-member-remove-relation-missing.txt` | runner exit 0；关系缺失 404 变体的 HTTP/档案状态/成员行/审计行，以及其它 404 负例的零本地变更 | `MEMBER_REMOVE_REL404_HTTP=200`、`MEMBER_REMOVE_REL404_PROFILE_INACTIVE=1`、`MEMBER_REMOVE_REL404_MEMBER_ROWS=0`、`MEMBER_REMOVE_REL404_AUDIT_ROWS=1`、`MEMBER_REMOVE_UNKNOWN404_HTTP=500`、`MEMBER_REMOVE_UNKNOWN404_PROFILE_ACTIVE=1`、`MEMBER_REMOVE_UNKNOWN404_MEMBER_ROWS=1` | 关系缺失 404 被判 500、或其它 404 被判成功（档案变 inactive / 成员行被删）→ 判红 | dev |
| R2 | `bash scripts/verify-3343.sh r2` | `docs/evidence/3343/R2-account-disable-relation-missing.txt` | runner exit 0；关系缺失 404 变体的 HTTP/档案/账号状态与 DeleteUser 次数，以及其它 404 负例不停用账号 | `DISABLE_REL404_HTTP=200`、`DISABLE_REL404_PROFILE_INACTIVE=1`、`DISABLE_REL404_USER_INACTIVE=1`、`DISABLE_REL404_DELETE_USER_CALLS=1`、`DISABLE_UNKNOWN404_HTTP=500`、`DISABLE_UNKNOWN404_USER_ACTIVE=1`、`DISABLE_UNKNOWN404_DELETE_USER_CALLS=0` | 关系缺失 404 时账号未停用、或其它 404 时账号被停用 → 判红 | dev |
| R3 | `bash scripts/verify-3343.sh r3` | `docs/evidence/3343/R3-client-predicate.txt` | runner exit 0；两类 404 返回 nil，其它 404 与 403 返回 error | `SVC_RELATION_MISSING_OK=1`、`SVC_ROLE_NOT_ASSIGNED_OK=1`、`SVC_UNKNOWN_404_ERR=1`、`SVC_FORBIDDEN_ERR=1` | 其它 404 或 403 被当成功（放宽过度）→ 判红 | dev |
| R4 | `bash scripts/verify-3343.sh r4` | `docs/evidence/3343/R4-spec-docs.txt` | runner exit 0；回收节与 api.md 三处均登记第二类 404 | `PERM_SPEC_REL404=1`、`API_SUMMARY_REL404=1`、`API_DISABLE_REL404=1`、`API_MEMBER_REL404=1` | 任一处仍只写单类 404 → 判红 | dev |
| R5 | `bash scripts/verify-3343.sh r5` | `docs/evidence/3343/R5-ops-docs.txt` | runner exit 0；runbook 镜像口径修正、两类 404 分类、identity 幂等句、代码注释收敛、runbook 零写语句 | `OPS_MIRROR_SCOPE_OK=1`、`OPS_REL404_CLAUSE=1`、`IDENT_REL404_CLAUSE=1`、`CODE_COMMENT_MIRROR_OK=1`、`OPS_WRITE_STATEMENTS=0` | 顺序固定行仍写 `users.role/roles`、或 runbook 出现写语句 → 判红 | ops |
| R6 | `bash scripts/verify-3343.sh r6` | `docs/evidence/3343/R6-build.txt` | 构建 exit 0；两包定向用例 exit 0；`--- PASS` 行数下限 | `BUILD_RC=0`、`TEST_RC=0`、`TEST_CASES=7` | 任一用例失败/被跳过、或 PASS 行数 < 7 → 判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3343/R1-member-remove-relation-missing.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3343/R2-account-disable-relation-missing.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3343/R3-client-predicate.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3343/R4-spec-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3343/R5-ops-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3343/R6-build.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- `dirty` 必须为 `false`（`verify_lib_dirty` 只看 tracked 修改）：先提交代码与文档，再 `bash scripts/verify-3343.sh all` 统一重跑；不允许只重跑个别行。
- 每行 artifact 的 `commit` 必须是同一 fix commit（`FIX_REF`），跨行 hash 不一致 → 判红。

## Ops Follow-up

- `Ops: beaconiam#526` 部署后才能在生产/预生产真实调用逐码移除（当前 CLIENT / 结构 ADMIN 无 `role:write` → 403）；本单证据用 fake IAM，不据此判失败（D6）。
- `Ops: 存量残差巡检`：按 `docs/ops/technician-capability.md` §3 两段只读 SQL 求差，命中「本地 `status=active`、IAM 无 fn」或「IAM 有 fn、本地非 active」的账号，按 §4 走生产入口回收并回评回收前后 fn 集合。
- 本单**不**提交任何 `--apply` 数据修复脚本（红线：AI 不改 DB/IAM 数据）。

### Files（变更文件清单）

实现：

- `backend/services/functional_roles.go`（404 幂等谓词扩展：两类前置缺失）
- `backend/services/functional_roles_3343_test.go`（新增：客户端谓词 4 个子用例）
- `backend/handlers/technician_capability_3275_test.go`（扩展 fake IAM：关系缺失 / 其它 404 两种响应）
- `backend/handlers/technician_capability_3343_test.go`（新增：R1/R2 生产入口变体）
- `backend/handlers/technician_capability.go`（注释：幂等口径扩为两类 404）
- `backend/handlers/technician_profile.go`（注释：镜像口径改为 `users.role` 派生）

文档：

- `docs/spec/permissions.md`（§4.2.1 幂等句）
- `docs/spec/api/api.md`（§1.5.5 + §8.11.4a + §12.3.5.4）
- `docs/ops/technician-capability.md`（§1 镜像口径 + §4 失败分类）
- `docs/ops/technician-identity.md`（写路径载体列 + 幂等句 + 纠偏收敛句）

验证与证据：

- `scripts/verify-3343.sh`（新增：R1–R6 runner）
- `docs/evidence/3343/plan.md`
- `docs/evidence/3343/evidence.json`
- `docs/evidence/3343/pre-ready-3343.json`
- `docs/evidence/3343/R1-member-remove-relation-missing.txt`
- `docs/evidence/3343/R2-account-disable-relation-missing.txt`
- `docs/evidence/3343/R3-client-predicate.txt`
- `docs/evidence/3343/R4-spec-docs.txt`
- `docs/evidence/3343/R5-ops-docs.txt`
- `docs/evidence/3343/R6-build.txt`

*Model: deepseek/deepseek-flash*

