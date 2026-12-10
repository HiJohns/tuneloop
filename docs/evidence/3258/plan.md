## Accepted Plan (Rev 2)

Issue: #3258 — fix(staff): 维修师分配链路补写 functional role repair_technician（商户直属、去网点化）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract,permissions" --files "backend/handlers/staff_invite.go,backend/handlers/user_staff.go,backend/handlers/technician_profile.go,backend/handlers/user_cache.go,backend/handlers/personnel.go,backend/handlers/site_member.go,backend/services/iam_client.go,backend/services/technician_scope.go,backend/handlers/repair.go,docs/ops/user-cache-reconcile.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - selector 输出 `WARN:CHECK_UNKNOWN_TAG permissions`（`permissions` 不是 selector 已知标签）：本单按 `code:go` + `api-contract` 归类，权限面由 `docs/spec/permissions.md` 与 `services/technician_scope.go` 单点谓词覆盖，不额外引入标签。
> - `WARN:CHECK_CAP` 丢弃的模块中，本单**手工执行**并写入本计划：`silent-error-check`（能力写入失败一律 fail-closed，禁止 log-and-continue）、`db-migration-check`（本单零 DDL / 零 `database/migrations/` 变更，D-8）、`core-doc-check` / `core-update-audit`（本单不改核心文档，见「Core Document 一致性扫描」）、`evidence-provenance`（`## Artifact Provenance`）、`golden-acceptance`（`## G0 Golden Acceptance`）、`reachability`（`## 判定入口清点`）、`enum-validation`（新增能力码白名单，D-2）、`import-removal`（删除 `AssignRoleTemplateToUser` 单一调用点）。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `cat` 与只读代码阅读；未运行 `go build/test`、`make`、全量 pre-ready，未创建 worktree。运行期证据由 `/work` 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| 关系角色白名单与写侧 fail-closed 由 #3257 Rev 3 交付 | `backend/services/role_templates.go`（`ResolveIAMRelationRole`）、`origin/issue-3257@94ec616e1` | #3257 仍 `status:accepted`，D-12 未实现；本单以它为代码前置（`## Dependencies`） |
| 技师判定入口仍是**关系角色**判定 | `backend/services/technician_scope.go:34` `IsMerchantLevelTechnician(role, oid, tid)` | #3257 D-12 改为 fn 判定；本单全部新代码按「fn 含 `repair_technician` 且 `oid==tid`」编写，回归证据在 #3257 合并后生成 |
| 能力写入客户端**没有可用契约** | `backend/services/iam_client.go:2617` `AssignRoleTemplateToUser(userID, templateID)` → IAM 端点 `users/{id}/roles`（方法 POST，body 只有 `role_template_id`） | beaconiam 该端点实际契约是 `{role_ids:[code], org_id}`（`beaconiam internal/handler/permission_handler.go:174-215`），缺 `role_ids`/`org_id` → 400/403；唯一调用点 `staff_invite.go:496`，因此**无 token 的接受链路永远写不成 fn** |
| 邀请接受（无 token 分支）实际不写 fn | `backend/handlers/staff_invite.go:468-501` `assignInviteRoleTemplate` | 模板码取自业务码（`site_member`），beaconiam 模板码是 `user`/`organization_admin`/`tenant_admin`/`repair_technician`；命中 `repair_technician` 时会走上面那条坏契约 |
| 邀请接受（本人 token 分支）无权限写 fn | `assignInviteRoleTemplate` → `AssignRoleTemplateToUserWithToken`（`iam_client.go:2632`） | beaconiam `AssignRoles` 要求 `IsOwner` 或关系角色 `OWNER/ADMIN`；受邀人多为 `USER`/`STAFF` → 403。服务身份 `CLIENT` 同样 403（`permission_handler.go:187`），已由 **HiJohns/beaconiam#526**（accepted，size:M）承接 |
| 技师邀请本地落行**写成员工** | `backend/handlers/staff_invite.go:378-381`（`kind == "repair_technician"` → `role = "merchant_staff"`） | 与核心文档 `docs/spec/permissions.md:254`（「技师 → 功能角色 + 建 `technician_profiles`，**不写 `merchant_members`**」）相反；也把「技师不必然是员工」写成了员工 |
| 分配链路（关联已有账号为技师）**只写本地** | `backend/handlers/technician_profile.go:181-241` `Create` | 只 `db.Create(&TechnicianProfile{...})`，**零 IAM 调用** → fn 缺失，技师工作台/跨网点接手不生效 |
| 停用技师**不回收能力** | `backend/handlers/technician_profile.go:295-326` `SetStatus` | 只改本地 `status`；fn 残留 → 停用技师仍可被 `IsMerchantLevelTechnician` 判真 |
| 本地派生不看 status | `backend/handlers/user_cache.go:90-98`（`Where("user_id = ?")` + 追加 `repair_technician` 候选） | inactive 档案也产出技师候选 → `users.role` 派生成技师 |
| 角色回填不看 status | `backend/services/user_roles_backfill.go:138`（`SELECT DISTINCT user_id FROM technician_profiles`） | 同上，镜像回填会把停用技师写回 `users.roles` |
| 人员列表不看 status | `backend/handlers/personnel.go:190-194`（`Where("tenant_id = ?")`）→ `assemblePersonnel(..., techIDs, ...)` 置 `is_technician` | 停用技师仍出现在人员列表并被派单 |
| 网点级技师写入**已拒绝**（#2849 已交付） | `site_member.go:229`、`site_member_common.go:367`、`staff_invite.go:582`、`member_invite_2114.go:145`、`user_staff.go:387`、`user_staff.go:1628` | 本单只做回归（R9），不新增代码 |
| 维修请求域 5 处仍按 `site_members` 判定 | `repair_request.go:816`（完成）、`:1044/:1089`（重新报价 + 报价归属）、`:1321`（可见性）、`repair.go:501`（待接单列表） | 去网点化技师无 `site_members` 行 → 完成/重报/查看/发现工单全部不可用（`## 判定入口清点` E7–E10） |
| 维修请求域已有商户级兜底的 4 处 | `repair.go:154`（受理）、`repair.go:285`（接手）、`repair_request.go:673`（收货）、`quote.go:59-70`（报价） | 复用 `merchantTechnicianCoversSite`（`repair.go:619`），本单不改 |
| 既有断言：技师邀请落 `merchant_staff` | `backend/handlers/staff_invite_2405_test.go:78-86`（`assert.Equal(t, "merchant_staff", mm.Role, "审计 F2：与计划 R2 对齐")`） | 本单语义翻转（见 `## 语义变更`），同批修改 |
| 既有断言：技师邀请幂等靠 `merchant_members` 行 | `backend/handlers/staff_invite_2405_test.go:94-106`（`mmCount == 1`） | 目标态该行不存在 → 断言改为「`technician_profiles` 恰好 1 行 + `merchant_members` 0 行」 |
| 端点（本仓）全部已注册 | `backend/main.go:527`（`POST /api/users`）、`:407-410`（`/technician-profiles`）、`:488`（`/admin/merchants/:id/invites`）、`:747/:749`（接受邀请）、`:513-521`（网点成员/邀请）、`:381`（`/admin/personnel`）、`:602-616`（`/repair/*`）、`:669-688`（`/repair-requests/*`、`/repair-services/*`） | 见 `## Input Truth & Tool Preflight` 端点表 |

## 变更设计

> 身份模型承接 Owner 2026-12-10 裁定（方案 A）与 `docs/spec/permissions.md:39-42,254`：
> **登录身份** = IAM 关系角色（`OWNER/ADMIN/STAFF/member`）；**能力** = IAM 功能角色
> （`merchant_staff` / `repair_technician` / …）；**业务开关** = 本地 `technician_profiles.status`。
> 技师 = 商户根组织 `STAFF` + fn `repair_technician`（**不需要** `merchant_staff`）；员工 = fn `merchant_staff`；两者可并存（fn 并集，互不覆盖）。

### D-1 能力写入单点（新增 `backend/services/functional_roles.go`）

同一个文件承载「写 IAM 功能角色」的唯一实现，handler 不得自拼 payload：

| 函数 | 形态 | 契约 |
|---|---|---|
| `AssignFunctionalRoles(userID, orgID string, codes []string) error` | 服务身份（`doRequest` → `client_credentials`，`role=CLIENT`） | `POST <iam>/api/v1/users/{id}/roles`，body `{"role_ids":[…],"org_id":"…"}` |
| `AssignFunctionalRolesWithToken(token, userID, orgID string, codes []string) error` | 人类管理员身份 | 同上（沿用现 `AssignRoleTemplateToUserWithToken` 已正确的 payload） |
| `RemoveFunctionalRole(userID, orgID, code string) error` | 服务身份 | `DELETE <iam>/api/v1/users/{id}/roles/{code}?org_id=…`（beaconiam#526 同批放开 `CLIENT`） |
| `RemoveFunctionalRoleWithToken(token, userID, orgID, code string) error` | 人类管理员身份 | 同上（用调用者 token；`?org_id=` 必带） |

- **fail-closed 校验在发出请求之前**：`orgID` 为空、`codes` 为空、任一 code 不是规范功能角色码（`services.KnownRoleCode`：`merchant_admin/site_admin/merchant_staff/site_member/repair_technician/namespace_admin/sys_admin`）→ 返回错误，**零 HTTP**。
- beaconiam 侧 `AssignRoles` 是**合并**语义（`permission_handler.go:220-232`），因此双能力只需追加、不需先读后写，不会覆盖 `merchant_staff`。
- 删除坏契约：`AssignRoleTemplateToUser`（`role_template_id`，无 org）整函数删除，唯一调用点改走 `AssignFunctionalRoles`；`SCAN_BROKEN_TEMPLATE_API=0`（R11 静态断言）。
- **通道选择（Rev 2 增量）**：有管理员上下文的入口（`POST /api/technician-profiles`、`PUT /api/technician-profiles/:id/status`，调用者持 `member:invite` = 仅 `merchant_admin`）一律用 **`*WithToken`**——beaconiam `AssignRoles` 要求 `IsOwner` 或关系角色 `OWNER/ADMIN`，商户管理员 token 满足，因此 **不依赖 beaconiam#526**；只有「无管理员上下文的邀请接受」才用服务身份。

### D-2 分配链路：`POST /api/technician-profiles` 建立技师能力

`TechnicianProfileHandler.Create`（`backend/handlers/technician_profile.go`）顺序改为：

1. 校验目标账号（`status=active`、属于本商户：`u.TenantID/OrgID == merchant.OrgID`）——**不变**；
2. 重复关联检查（`40900`）——**不变，且仍在任何 IAM 调用之前**；
3. **先** `services.AssignFunctionalRolesWithToken(services.ExtractUserToken(c), u.IAMSub, merchantOrg, []string{repair_technician})`（调用者是 `merchant_admin`，其 token 满足 beaconiam 授权；不需要服务身份）；
4. **后** `db.Create(&TechnicianProfile{Status:"active"})`；本地写失败 → 补偿 `RemoveFunctionalRoleWithToken` 并返回 500（不允许「IAM 有 fn、本地无档案」的半态）；
5. 响应 shape 不变（`{"code":20000,"data":{"id":…}}`）。

### D-3 停用/启用：`PUT /api/technician-profiles/:id/status` 双向同步能力

- `inactive` → `RemoveFunctionalRoleWithToken`（调用者 token；只删 `repair_technician`，**保留** `merchant_staff`）→ 本地 `status` 更新 → 事务内 `reconcileUserCache`（`users.role/roles` 立即收敛）。
- `active` → `AssignFunctionalRolesWithToken` → 本地 `status` → `reconcileUserCache`。
- IAM 调用失败 → 本地 `status` **不更新**，返回 500（fail-closed；不得出现「本地停用、IAM 仍有能力」）。
- 顺序：先 IAM、后本地；本地失败 → 反向补偿 + 500。

### D-4 邀请链路：商户级技师邀请接受

`backend/handlers/staff_invite.go`：

| 位置 | 现状 | 目标 |
|---|---|---|
| `ensureMerchantInviteRows`（`:349-411`）`kind == "repair_technician"` | `merchant_members(role=merchant_staff)` + `technician_profiles(active)` | **只建 `technician_profiles(active)`**；不写 `merchant_members`（`docs/spec/permissions.md:254`）。`merchant_member`/`merchant_staff` 分支不变 |
| `bindInvitee`（`:414-465`）商户级分支 | bind 后调 `assignInviteRoleTemplate`（坏契约/403） | bind（关系 `STAFF`@商户 org，已由 #3257 的 `ToIAMRole` 保证）→ 本地落行 → **`AssignFunctionalRoles(user.IAMSub, invite.OrgID, []string{repair_technician})`**（服务身份；受邀人本人 token 无该权限，beaconiam#526 已裁定放开 `CLIENT`） |
| `assignInviteRoleTemplate`（`:468-501`）技师 kind | 模板码取业务码 + 坏契约 | 技师 kind **不再走**该函数；其它 kind（`site_member`/`merchant_staff`/`platform_staff`）保持原行为（不在本单扩面） |
| 网点级技师邀请（`invite.SiteID != nil`） | `ErrSiteScopeTechnician` → 400/40002，零 IAM | 不变（R9 回归） |

失败语义：fn 写入失败 → `bindInvitee` 返回错误 → 接受端点 500（`staff_invite.go:308-320`、`:689-700`、`iam_callback.go:190-205` 既有分支），**邀请保持 pending**，不写半态、不静默吞错。

### D-5 员工 + 技师并存（不新增字段/不新增 kind）

Owner 口径「两种能力并存」通过**两个既有生产入口**达成，不需要新列、新 kind、新 UI：

1. 员工入口：`POST /api/users`（`user_type=merchant_direct`）或 `POST /api/admin/merchants/:id/invites`（`kind=merchant_staff`）→ fn `merchant_staff`；
2. 技师入口：`POST /api/technician-profiles`（D-2）→ **追加** fn `repair_technician`（beaconiam 合并语义，`merchant_staff` 保留）；
3. 停用技师（D-3）只删 `repair_technician`，`merchant_staff` 保留。

### D-6 本地派生与人员列表：按 `status='active'` 过滤

| 位置 | 目标 |
|---|---|
| `backend/handlers/user_cache.go:90-98` | `Where("user_id = ? AND status = ?", userID, "active")`；无 active 档案 → 不追加 `repair_technician` 候选、`techTenant` 不填充（归属回落到 merchant/site 分支） |
| `backend/services/user_roles_backfill.go:136-146` | 同一过滤：`SELECT DISTINCT user_id FROM technician_profiles WHERE status='active'` |
| `backend/handlers/personnel.go:190-194` | `Where("tenant_id = ? AND status = ?", tid, "active")` → `techIDs` 不含停用技师，`assemblePersonnel` 的 `is_technician` 随之为 false |

### D-7 判定入口清点（`## 判定入口清点` 的落地）

| 入口 | 位置 | 处置 |
|---|---|---|
| E1 `IsMerchantLevelTechnician` | `services/technician_scope.go:34` | #3257 D-12 改按 fn；本单不改该函数，但**所有新代码只消费它** |
| E2 `GetVisibleOrgIDs` | `middleware/iam.go:708` | 依赖 E1，不改（#3257 R8 覆盖） |
| E3 `merchantTechnicianCoversSite` | `handlers/repair.go:619` | 依赖 E1，不改 |
| E4 `isRepairStaffRole` | `handlers/repair_service.go:131` | 关系角色含 `STAFF` → 商户技师通过；**不改**，R8 回归 |
| E5 `TakeoverRepair` | `handlers/repair.go:284` | 已有 fallback；不改，R8 回归 |
| E6 `ReassignRepair` 目标校验 | `handlers/repair.go:348` | 转派目标仍要求「本网点成员」（#1882 R5）；商户级技师经接管/待接单进入 → **不改**，写入 Decision Lock D-6 |
| E7 `CompleteRepairRequest` | `handlers/repair_request.go:816` | **改**：`hasSiteRole(...) \|\| merchantTechnicianCoversSite(...)` |
| E8 `Requote` + 报价归属 | `handlers/repair_request.go:1044,1089` | **改**：加同一 fallback；无 `site_members` 行时报价 `site_id` 取工单网点（`req.SiteID`/`ControlledSiteID`） |
| E9 `canViewRepairRequest` | `handlers/repair_request.go:1321` | **改**：各候选网点加同一 fallback |
| E10 `ListPendingRepairs` | `handlers/repair.go:501` | **改**：商户级技师（fn + `oid==tid`）可见本商户全部网点的 `repair_pending`（`sites.tenant_id = JWT tid`）；无该身份时保持 `site_members` 语义 |
| E11 `SubmitQuote` | `handlers/quote.go:59-70` | 已有 fallback；不改 |
| E12 `staff_members` identity=technician | `handlers/staff_members.go:78-85,175` | 依赖本地 `users.role` 镜像；D-6 收敛后自然命中 → 不改，R6 断言镜像正确 |
| E13 `repair_service` 租户闸门 | `handlers/repair_service.go:320-360` | 商户级可过；不改，R8 覆盖 repair-request 主链 |
| E14 网点级技师写入拒绝 | 6 处（见现状表） | 已实现；R9 回归 |

### D-8 零 DDL / 零迁移

- 不改 `models`、不改 `database/migrations/`、不改 `users`/`merchant_members`/`technician_profiles` 结构；
- 本地载体沿用：技师 = `technician_profiles`（不写 `merchant_members`），员工 = `merchant_members`；
- 因此不登记 `defaultMigrationArtifacts`、不改 `modelsToValidate`。

## 判定入口清点（承接 Issue 第 4 点）

| # | 入口 | 现判定依据 | 去网点化技师是否可达 | 本单处置 |
|---|---|---|---|---|
| E1 | 商户级技师谓词 | 关系角色 → fn（#3257） | 合并后可达 | 依赖 #3257 |
| E2 | 组织可见范围 | E1 | 可达（商户子树） | 不改 |
| E3 | 跨网点接管维修 | E1 | 可达 | 不改 |
| E4 | 维修服务动作白名单 | 关系角色 `STAFF` | 可达 | 不改 |
| E5 | 仪器维修接手 | `site_members` + E3 | 可达 | 不改 |
| E6 | 仪器维修转派目标 | `site_members` only | **不可达** | 记录（D-6），另单处理 |
| E7 | 维修请求完成 | `site_members` only | **不可达** | **修** |
| E8 | 维修请求重新报价/归属 | `site_members` only | **不可达** | **修** |
| E9 | 维修请求可见性 | `site_members` only | **不可达** | **修** |
| E10 | 待接单列表 | `site_members` only | **不可达** | **修** |
| E11 | 维修请求报价 | `site_members` + E3 | 可达 | 不改 |
| E12 | 人员视图 identity=technician | 本地镜像 | 收敛后可达 | 不改（R6） |
| E13 | 维修服务租户闸门 | JWT tenant/oid | 可达 | 不改 |
| E14 | 网点级技师写入 | `ContainsTechnicianRole` | 已拒绝 | 回归（R9） |

## 语义变更（被翻转的既有断言，强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/staff_invite_2405_test.go:78-86` | 技师邀请接受后存在 `merchant_members(role=merchant_staff)`，并断言「审计 F2：与计划 R2 对齐」 | 接受后**没有** `merchant_members` 行；存在 `technician_profiles(status=active)` | Owner 2026-12-10 裁定 A + 核心文档 `docs/spec/permissions.md:254`（技师不写 `merchant_members`）；旧断言把技师写成员工，与「技师不必然是员工」相反 |
| `backend/handlers/staff_invite_2405_test.go:94-106` | 幂等断言 `mmCount==1 && tpCount==1` | 幂等断言 `mmCount==0 && tpCount==1` | 同上 |
| `backend/handlers/staff_invite_2405_test.go:157-170` | 跨租户技师邀请只断言 profile 数量 | 追加断言：`merchant_members` 行数 0（跨租户同样不落员工行） | 同上 |

> 保留不变：`merchant_staff` / `merchant_member` / `site_member` 三类邀请的本地落行断言（R4 负例覆盖）。
> 新增负例集中在**新文件** `backend/handlers/technician_invite_3258_test.go`，不改写历史一次性 runner（`verify-2849.sh` 等）的 token 值。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 能力写入客户端：服务身份/人类身份两条通道、合并语义、非法输入零 HTTP、删除坏契约 | `backend/services/functional_roles.go`、`backend/services/iam_client.go`、`backend/services/functional_roles_3258_test.go` | `POST /api/users`（调用方链路）与 `POST /api/technician-profiles` 共用的 service 层 | 能力码 = `repair_technician` / `merchant_staff`；非法场景 = 空 org / 空 codes / 未知码 | linux（httptest fake IAM） | 请求路径与方法正确、body 含 `role_ids`+`org_id`；非法输入在 HTTP 之前拒绝；`AssignRoleTemplateToUser` 已删除 | `bash scripts/verify-3258.sh r1` |
| R2 分配链路：把已有账号关联为技师时写 fn（IAM 先、本地后，本地失败补偿） | `backend/handlers/technician_profile.go`、`backend/handlers/technician_capability_3258_test.go` | `POST /api/technician-profiles` | 目标为用户本人商户的 active 账号 | linux（postgres 测试库 + fake IAM） | fn 请求恰 1 次且 code=`repair_technician`；本地档案 1 行；外商户用户 40003 且零 IAM；重复关联 40900 且零 IAM | `bash scripts/verify-3258.sh r2` |
| R3 停用/启用双向同步能力，并收敛本地镜像 | `backend/handlers/technician_profile.go`、`backend/handlers/user_cache.go`、`backend/handlers/technician_capability_3258_test.go` | `PUT /api/technician-profiles/:id/status` | `inactive`→`active` 双向；IAM 失败注入 | linux（postgres 测试库 + fake IAM） | inactive 删除 `repair_technician` 且保留 `merchant_staff`；active 重新追加；IAM 失败时本地 `status` 不变；`users.role` 随 `reconcileUserCache` 收敛 | `bash scripts/verify-3258.sh r3` |
| R4 商户级技师邀请接受：关系 `STAFF`@商户 org + fn `repair_technician`，不写网点关系/不写员工行 | `backend/handlers/staff_invite.go`、`backend/handlers/member_invite_2114.go`、`backend/handlers/staff_invite_2405_test.go`、`backend/handlers/technician_invite_3258_test.go` | `POST /api/admin/merchants/:id/invites` → `POST /api/user/accept-invite` / `POST /api/user/invitations/:id/accept` | `kind=repair_technician`、`SiteID IS NULL` | linux（postgres 测试库 + fake IAM） | bind 关系=`STAFF`@商户 org；fn 请求 1 次且 code 正确；`site_members=0`、`merchant_members=0`、`technician_profiles(active)=1`；网点级技师邀请仍 400/40002 且零 IAM | `bash scripts/verify-3258.sh r4` |
| R5 员工+技师并存（fn 并集，不互相覆盖） | `backend/services/functional_roles.go`、`backend/handlers/technician_capability_3258_test.go` | `POST /api/users`（员工）→ `POST /api/technician-profiles`（技师） | 账号已是 `merchant_staff` 后再建技师档案 | linux（postgres 测试库 + fake IAM） | fake IAM 最终 fn 集合恰为 `{merchant_staff, repair_technician}`；覆盖次数 0 | `bash scripts/verify-3258.sh r5` |
| R6 本地派生按 `status='active'` 过滤（`users.role/roles` 不再派生停用技师） | `backend/handlers/user_cache.go`、`backend/services/user_roles_backfill.go`、`backend/handlers/technician_readfilter_3258_test.go` | `PUT /api/technician-profiles/:id/status` 后的镜像重算；回填计划器 | `technician_profiles.status=inactive` vs `active` | linux（postgres 测试库） | active → 候选含技师且主角色=`repair_technician`；inactive → 候选不含技师、主角色≠技师；回填计划 inactive 行不产生技师 desired | `bash scripts/verify-3258.sh r6` |
| R7 人员列表按 `status='active'` 过滤（停用技师不得被派单） | `backend/handlers/personnel.go`、`backend/handlers/technician_readfilter_3258_test.go` | `GET /api/admin/personnel` | 同商户 1 个 active 技师 + 1 个 inactive 技师 | linux（postgres 测试库） | 列表只含 active 技师；inactive 行缺席且 `is_technician=false` | `bash scripts/verify-3258.sh r7` |
| R8 判定入口：去网点化技师的完成/重报/查看/待接单全部可达，跨商户被拒 | `backend/handlers/repair_request.go`、`backend/handlers/repair.go`、`backend/handlers/repair_technician_merchant_3258_test.go` | `POST /api/repair-requests/:id/complete`、`POST /api/repair-requests/:id/requote`、`GET /api/repair-requests/:id`、`GET /api/repair/pending` | JWT：`role=STAFF`、`fn_roles=[repair_technician]`、`oid==tid==商户根`；对照 = 他商户 | linux（postgres 测试库） | 本商户 200 / 可见 1 / 待接单含本商户网点；他商户 403；重报报价 `site_id` 归属工单网点 | `bash scripts/verify-3258.sh r8` |
| R9 网点级技师写入拒绝回归（5 条入口，零 IAM / 零本地行；生产代码零改动，仅回归用例） | `backend/handlers/technician_invite_3258_test.go`、`backend/handlers/staff_invite.go`、`backend/handlers/member_invite_2114.go` | `POST /api/sites/:id/members`、`PUT /api/sites/:id/members/:uid`、`POST /api/sites/:id/invites/send`、`POST /api/user/invitations/:id/accept`、`POST /api/users`（`site_staff`） | 网点域携带 `repair_technician` | linux（postgres 测试库 + fake IAM） | 5 例全部 400 + `40002`；IAM 调用 0；`site_members`/`technician_profiles` 新增 0 | `bash scripts/verify-3258.sh r9` |
| R10 编译冒烟 + 定向包测试（本单 5 个测试文件） | `backend/`（整模块） | 无（构建/测试） | 干净 worktree / fix commit | linux | `go build ./...` exit 0；`services`/`handlers`/`middleware` 三包定向用例 exit 0 | `bash scripts/verify-3258.sh r10` |
| R11 文档口径 + 静态清点（坏契约归零、写路径表落地） | `docs/ops/technician-identity.md`、`backend/services/iam_client.go`、`backend/handlers/staff_invite.go` | 无（静态） | 当前 HEAD 源码 + 文档 | linux | 文档含 5 条写路径与 3 个判定入口表；`AssignRoleTemplateToUser` 残留 0；handler 内联 fn 写入 0 | `bash scripts/verify-3258.sh r11` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 能力写入客户端 | fake IAM：`/api/v1/auth/token` 发 token；`/api/v1/users/{id}/roles` 记录 method/path/body；非法输入 = `orgID=""`、`codes=[]`、`codes=["customer"]` | `services.AssignFunctionalRoles` / `AssignFunctionalRolesWithToken` / `RemoveFunctionalRole` / `RemoveFunctionalRoleWithToken` | `docs/evidence/3258/R1-functional-role-client.txt` |
| R2 分配链路 | postgres 测试库 + 商户/用户/技师档案 seed（同商户 active 用户、他商户用户、已关联用户） | `POST /api/technician-profiles` | `docs/evidence/3258/R2-assign-technician.txt` |
| R3 停用/启用 | 同一技师档案 + fake IAM 计划（成功 / 注入 403） | `PUT /api/technician-profiles/:id/status` | `docs/evidence/3258/R3-status-sync.txt` |
| R4 技师邀请接受 | 商户 org + `StaffInvite{kind=repair_technician, SiteID=nil}` + fake IAM（template 列表含 `repair_technician`） | `POST /api/user/accept-invite`、`POST /api/user/invitations/:id/accept` | `docs/evidence/3258/R4-invite-accept.txt` |
| R5 双能力 | 员工账号（`merchant_members.role=merchant_staff` + fn `merchant_staff`）→ 建技师档案 | `POST /api/technician-profiles` | `docs/evidence/3258/R5-dual-capability.txt` |
| R6 本地派生 | 两用户：A=active 档案，B=inactive 档案 | `resolveUserCache`（经 `PUT /api/technician-profiles/:id/status` 触发）与回填计划器 | `docs/evidence/3258/R6-local-derivation.txt` |
| R7 人员列表 | 同商户 A(active)/B(inactive) 技师 | `GET /api/admin/personnel` | `docs/evidence/3258/R7-personnel.txt` |
| R8 判定入口 | 工单 seed：本商户网点 `repairing` 工单 + 他商户同状态工单；JWT 由 `testutil` 注入 fn | `POST /api/repair-requests/:id/complete`、`/requote`、`GET /api/repair-requests/:id`、`GET /api/repair/pending` | `docs/evidence/3258/R8-predicate-inventory.txt` |
| R9 网点级拒绝 | 5 组网点域请求（成员新增/改角色/网点邀请/接受网点邀请/site_staff 创建） | 上述 5 条路由 | `docs/evidence/3258/R9-site-reject.txt` |
| R10 构建 | 干净 worktree / fix commit | `go build ./...` + 三包定向测试 | `docs/evidence/3258/R10-build.txt` |
| R11 文档/静态 | 当前 HEAD 源码树 | 静态 grep | `docs/evidence/3258/R11-docs-static.txt` |

### Assertions

- headers: 每个 artifact 首行 `# build=1.0.<short> # commit=<sha> # dirty=false`；末行 `RESULT: PASS`
- title/section order: `docs/ops/technician-identity.md` 依次含 `## 身份三层`、`## 写路径`、`## 判定入口`、`## 存量纠偏`
- row count: 写路径表恰 5 行；判定入口表恰 3 类（谓词 / 写侧拒绝 / 门店动作）
- ID set: 能力码集合恰 `{merchant_staff, repair_technician}`（R5）；网点域拒绝 5 例（R9）
- language: artifact 内无英文错误串冒充中文用户文案
- derived values: fn 请求次数 = 1（R2/R4）、`merchant_members` 行数 = 0（R4）、`site_members` 行数 = 0（R4）
- provenance: 每个 artifact 的 commit 必须是本单 fix commit（`FIX_REF` 祖先校验）
- negative: 不得出现 `role_template_id`；不得出现 `merchant_staff` 被写成技师无能力（R2/R4 负例）

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 身份三层与技师口径 | `docs/spec/permissions.md:39-42,254` | 技师 = 功能角色 + `technician_profiles`，**不写** `merchant_members` |
| 关系角色写侧白名单 | #3257 Rev 3（`backend/services/role_templates.go`） | `{OWNER, ADMIN, STAFF, member}`；技师映射 → `STAFF` |
| 能力（fn）写契约 | beaconiam `internal/handler/permission_handler.go:174-232`（IAM 端点 `users/{id}/roles`，方法 POST，body `{role_ids, org_id}`，合并语义） | tuneloop 现有 `role_template_id` payload 与该契约不符（R1/R11 断言删除） |
| 服务身份写 fn 的前置 | **HiJohns/beaconiam#526**（accepted, size:M） | 放开 `CLIENT`（限本命名空间），POST 与 DELETE 同批；未部署前邀请接受链路仍 403（与现状一致，无回归） |
| 能力码白名单 | `backend/services/role_derive.go:95-112`（`knownRoleCodes`） | 新客户端复用 `KnownRoleCode`，不另建清单 |
| 技师判定入口 | `backend/services/technician_scope.go`（#3257 D-12 后为 fn 判定） | 新代码只消费该谓词，不内联比较字符串 |
| 本地载体 | `models.TechnicianProfile`、`models.MerchantMember`、`models.SiteMember` | 零结构变更（D-8） |
| 存量账号事实 | Issue 正文（预生产 5 类账号） | 纠偏归 Ops（红线：AI 不改数据），见 `## 存量纠偏` |

**端点核对（Endpoint Table Rule）**

| 端点（完整 `METHOD /api/path`） | 注册位置 | 本单用途 |
|---|---|---|
| `POST /api/technician-profiles` | `backend/main.go:408` | 分配链路写 fn（R2/R5） |
| `PUT /api/technician-profiles/:id/status` | `backend/main.go:410` | 停用/启用双向同步（R3/R6） |
| `POST /api/users` | `backend/main.go:527` | 员工/技师创建链路（R5 前置） |
| `POST /api/admin/merchants/:id/invites` | `backend/main.go:488` | 商户级技师邀请创建（R4） |
| `POST /api/user/accept-invite` | `backend/main.go:747` | 邀请码接受（R4） |
| `POST /api/user/invitations/:id/accept` | `backend/main.go:749` | 邀请列表接受（R4/R9） |
| `POST /api/sites/:id/members` | `backend/main.go:514` | 网点级拒绝（R9） |
| `PUT /api/sites/:id/members/:uid` | `backend/main.go:520` | 网点级拒绝（R9） |
| `POST /api/sites/:id/invites/send` | `backend/main.go:519` | 网点级拒绝（R9） |
| `GET /api/admin/personnel` | `backend/main.go:381` | 人员列表过滤（R7） |
| `POST /api/repair-requests/:id/complete` | `backend/main.go:673` | 判定入口（R8） |
| `POST /api/repair-requests/:id/requote` | `backend/main.go:859` | 判定入口（R8） |
| `GET /api/repair-requests/:id` | `backend/main.go:854` | 判定入口（R8） |
| `GET /api/repair/pending` | `backend/main.go:615` | 判定入口（R8） |

- 交付前自查：`bash scripts/api-endpoint-check.sh --check docs/evidence/3258/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- beaconiam 侧路径（`users/{id}/roles`）**不登记**在此表：它不是 `backend/main.go` 的路由；契约以上表「Source of truth」行的 beaconiam 源码为权威。

**差异核对与损坏输入拒绝**

- 若 #3257 合并后的 `IsMerchantLevelTechnician` 仍按关系角色判定 → R8 全部判红（谓词未生效），停止实施并回 Architect。
- 若 beaconiam#526 未部署 → R4 的 fake IAM 断言仍绿（契约正确），但真实环境邀请接受返回 403；**不得**把该行改成「接受成功」的证据，走 `## Ops Follow-up`。
- `technician_profiles` 若出现同用户多行（跨租户）→ 写 fn 时以**目标 org** 为范围，不合并跨租户档案（R4/R2 断言按 org 计数）。
- 目标账号 `status != active` → 40003，不写 fn（R2 负例）。
- 能力码白名单外输入（如 `customer`）→ 错误且零 HTTP（R1 负例）。

**工具预检（light 边界）**

- 本轮只用只读命令与代码阅读；未运行 `go`、`make`、全量 pre-ready，未创建 worktree。
- `scripts/verify-3258.sh` 由 `/work` 首次实现；实现前 `bash -n scripts/verify-3258.sh` + `--help` 自检，盲区：fake IAM 只覆盖 HTTP 形态，真实 beaconiam 行为以 `## Ops Follow-up` 复核。
- `scripts/contract-tokens.sh --plan docs/evidence/3258/plan.md --checklist` 为 token 唯一来源，runner 不得手写 token。

**Core Document 一致性扫描**

- `AGENTS.md` 的 `## Core Documents` 中与本单相关者为 `docs/spec/permissions.md`（身份三层）与 `docs/topics/iam/iam-notes.md`（登录上下文）。
- 本单**不修改**核心文档：目标语义与 `docs/spec/permissions.md:39-42,254` 一致（技师=功能角色、建 `technician_profiles`、不写 `merchant_members`）；`api.md` 的旧关系角色口径漂移属 #3257 GAP-3（归 #3265）。
- 因此不声明 `[Core Update Required]`；新增文档为**非核心** `docs/ops/technician-identity.md`。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 能力写入通道 | 有管理员上下文的入口（`technician-profiles` 两个写端点，调用者 = `merchant_admin`）用 `*WithToken`，**不依赖 beaconiam#526**；无管理员上下文的邀请接受用服务身份 `AssignFunctionalRoles`，边界由 beaconiam#526 限定为本命名空间 | architect | 本计划 accept | 用受邀人 token 写 → 403（R4 判红）；管理员链路改用服务身份 → 未部署 #526 时 R2/R3 假红 |
| D-2 能力码白名单 | 复用 `services.KnownRoleCode`；白名单外 → 错误且零 HTTP | architect | 本计划 accept | 放行 `customer` 等 → R1 `ASSIGN_UNKNOWN_CODE_HTTP_CALLS>0` |
| D-3 本地身份载体 | 技师**不写** `merchant_members`，只用 `technician_profiles(active)`；员工写 `merchant_members(merchant_staff)` | architect | 本计划 accept | 写员工行 → 违反核心文档 + R4 `INVITE_MERCHANT_MEMBERS>0` |
| D-4 双能力表达 | 复用「员工创建 + 技师档案关联」两个既有入口，不新增列/kind/UI | architect | 本计划 accept | 新增 invite 字段 → 触发迁移（D-8 失效） |
| D-5 服务身份前置 | **仅邀请接受链路**的真实写入依赖 **beaconiam#526**（accepted）部署；管理员链路（R2/R3）不依赖。未部署时邀请接受 403（与现状一致） | ops | #526 部署完成 | 提前宣告邀请链路可用 → 与 `## Ops Follow-up` 冲突 |
| D-6 转派目标范围 | `POST /api/repair/:id/reassign` 目标仍限本网点成员（#1882 R5）；商户级技师经接管/待接单进入 | architect | 本计划 accept | 本单改转派 → 越过 Issue 范围（另单） |
| D-7 能力回收边界 | 本单只做「档案停用 → 删 fn」；成员移除/账号停用时的能力回收见 **#3275** | architect | #3275 已建（status:todo） | 不回收 → 越权残留（运维巡检可发现） |
| D-8 数据与迁移 | 零 DDL、零 `database/migrations/`、零模型字段变更 | architect | 已核对（`### Files` 无 models/migrations） | 触碰迁移 → `db-migration-check` 转强制并重写计划 |
| D-9 存量纠偏执行 | 预生产/生产写操作归 Ops（红线：AI 不改数据），本单只交付 runbook + 只读判据 | ops | 本计划 accept | 写回合同行 → 与 merge 互为前置（红线） |
| D-10 口径权威 | `target_semantics`：以 Owner 裁定 A + `docs/spec/permissions.md:254` 为唯一口径；`historical_baseline`（技师邀请写 `merchant_staff`）仅用于解释被翻转的旧断言 | architect | 本计划 accept | 混用两套口径 → R4 证据自相矛盾 |

## Out of Scope

- 关系角色白名单 / 写侧 fail-closed / `IsMerchantLevelTechnician` 改按 fn → **#3257**（本单 `## Dependencies`）。
- Owner/Admin 拆分 → #3255；跨商户身份守卫 → 另单。
- `POST /api/repair/:id/reassign` 目标范围扩展（D-6）。
- 能力回收（商户成员移除 / 账号停用 / 档案删除时删 fn）+ PC 邀请入口增加「维修师」类型 → **#3275**（Follow-up，见 `## Ops Follow-up`）。
- `docs/spec/api/api.md` 关系角色旧口径 → #3265；`scripts/reconcile-user-cache.sh` 口径 → #3259（done）。
- 前端（PC/H5/weapp）代码：本单仅后端链路与本地派生；PC 已有「创建维修师」「技师档案关联员工」两个入口，邀请 `kind=repair_technician` 的 UI 未接线（Follow-up）。

## Dependencies

- #3257

## 存量纠偏（Owner 授权；Ops 执行，本单只出 runbook 与判据）

| 账号 | 目标态 | 建议 API（本仓已注册） | 复核判据 |
|---|---|---|---|
| 测试1 `8e9513ce` / 鸿波 `9b6a749c` | 员工：本地 `users.role=merchant_staff`、`roles` 不含 `repair_technician` | `PUT /api/technician-profiles/:id/status`（`inactive`；D-3 会删 fn 并触发 `reconcileUserCache`） | `bash scripts/reconcile-user-cache.sh --json` → `ROLE_MISMATCH=0`、`ROLE_UNVERIFIED=0` |
| 测试维修师1129 `f0707295` | 技师：IAM fn 补 `repair_technician` | `POST /api/technician-profiles`（无档案）或 `PUT /api/technician-profiles/:id/status`（`active`） | 关系 `STAFF`@商户 + fn 含 `repair_technician`；`technician_profiles.status=active` |
| 维修张师傅 `8278bc17` | 删除网点 `staff` 关系；商户级 `STAFF` + fn 技师 | `DELETE /api/sites/:id/members/:uid` → `PUT /api/admin/users/:id/roles`（目标 `merchant_staff`）→ `POST /api/technician-profiles` | 无网点关系；`user_org_relations` 商户级 `STAFF` + fn 技师 |
| 1207管理员 `a29f043a` | 本地 `users.role=merchant_admin` | `POST /api/iam/users/sync`（管理员身份）或下一次成员变更触发 `reconcileUserCache` | `users.role=merchant_admin`；`ROLE_MISMATCH=0` |

- 禁止裸 SQL 改 IAM 库（会漏 `cus_perm` / 模板关联）；每条写操作带 operator，执行后跑只读对账。
- 本单**不**提交 `--apply` 迁移脚本：真实写操作与 merge 互为前置（红线），runbook 由 Ops 在预生产先行、生产随后。

## Ops Follow-up

- `Ops: beaconiam#526`（accepted）必须先部署，真实环境的「邀请纯技师 → fn 写入」才可用；未部署前行为与现状一致（403），**不得**据此判本单失败。管理员链路（`POST /api/technician-profiles`、`PUT /api/technician-profiles/:id/status`）不受该前置影响（Rev 2 已改用调用者 token）。
- `Ops: 存量纠偏 4 类账号`（见上表）在预生产执行并留存 before/after；生产单独窗口。
- `Ops: 真实环境复核`：`bash scripts/reconcile-user-cache.sh --json`（`ROLE_MISMATCH=0`、`ROLE_UNVERIFIED=0`）+ `scripts/check-iam-relation-roles.sh --expect-none`（`ILLEGAL_RELATION_ROLES=0`、`TECH_MEMBER_RELATIONS=0`）。
- `Follow-up: #3275`（能力回收 + PC 邀请入口，见 `## Out of Scope`）。

## Reachability（新逻辑可达性）

| 入口 | 前置条件 | 本轮核对 |
|---|---|---|
| `TechnicianProfileHandler.Create` 写 fn | 调用者持 `member:invite`（PC 人员管理 / 技师档案页）；目标账号同商户 active | 路由 `backend/main.go:408`；PC 入口 `frontend-pc/src/pages/System/TechnicianProfiles.jsx:109` 已调用 |
| `SetStatus` 同步 fn | 同上 | PC 入口 `frontend-pc/src/pages/System/TechnicianProfiles.jsx:138` 已调用 |
| 邀请接受写 fn | `kind=repair_technician` 邀请存在；接受者已登录 | 路由 `backend/main.go:488` + `:747/:749`；PC 邀请 UI 目前只发 `merchant_staff`（`DirectMemberManagement.jsx:95`、`StaffManagement.jsx:295`）→ 后端 API 可达，UI 接线归 Follow-up |
| 判定入口 R8 | JWT `fn_roles` 含 `repair_technician` 且 `oid==tid`（#3257 D-12 后成立） | 依赖 #3257 合并 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3258.sh r1` | `docs/evidence/3258/R1-functional-role-client.txt` | runner exit 0；服务身份/人类身份各 1 次请求；路径与方法正确；body 含 `role_ids` 与 `org_id`；非法输入零 HTTP；删除能力路径正确 | `ASSIGN_RC=0`、`ASSIGN_SERVICE_TOKEN_CALLS=1`、`ASSIGN_USER_TOKEN_CALLS=1`、`ASSIGN_PATH_OK=1`、`ASSIGN_BODY_ROLE_IDS=1`、`ASSIGN_BODY_ORG_ID=1`、`ASSIGN_EMPTY_ORG_HTTP_CALLS=0`、`ASSIGN_UNKNOWN_CODE_HTTP_CALLS=0`、`REMOVE_RC=0`、`REMOVE_PATH_OK=1` | 空 org / 未知码必须零 HTTP；出现 `role_template_id` 即失败 | dev |
| R2 | `bash scripts/verify-3258.sh r2` | `docs/evidence/3258/R2-assign-technician.txt` | fn 请求恰 1 次且先于本地档案；本地档案 1 行；外商户/重复关联零 IAM | `TECH_CREATE_FN_CALLS=1`、`TECH_CREATE_FN_CODE_OK=1`、`TECH_CREATE_FN_BEFORE_PROFILE=1`、`TECH_CREATE_PROFILE_ROWS=1`、`TECH_CREATE_FOREIGN_USER_REJECTED=1`、`TECH_CREATE_FOREIGN_IAM_CALLS=0`、`TECH_CREATE_DUPLICATE_IAM_CALLS=0` | 外商户用户 40003 且零 IAM；重复关联 40900 且零 IAM | dev |
| R3 | `bash scripts/verify-3258.sh r3` | `docs/evidence/3258/R3-status-sync.txt` | inactive 删能力、active 加能力；`merchant_staff` 保留；IAM 失败本地不变；镜像收敛 | `TECH_STATUS_INACTIVE_REMOVE_CALLS=1`、`TECH_STATUS_INACTIVE_FN_AFTER=0`、`TECH_STATUS_STAFF_KEPT=1`、`TECH_STATUS_ACTIVE_ASSIGN_CALLS=1`、`TECH_STATUS_IAM_FAIL_LOCAL_UNCHANGED=1`、`TECH_STATUS_MIRROR_RECONCILED=1` | 注入 IAM 403 → 本地 `status` 必须仍是旧值 | dev |
| R4 | `bash scripts/verify-3258.sh r4` | `docs/evidence/3258/R4-invite-accept.txt` | bind 关系=`STAFF`@商户 org；fn 1 次；不写网点关系/员工行；profile active；网点级拒绝零 IAM | `INVITE_BIND_ROLE_IS_STAFF=1`、`INVITE_BIND_ORG_IS_MERCHANT=1`、`INVITE_FN_CALLS=1`、`INVITE_FN_CODE_OK=1`、`INVITE_SITE_MEMBERS=0`、`INVITE_MERCHANT_MEMBERS=0`、`INVITE_TECH_PROFILE_ACTIVE=1`、`INVITE_TECH_PROFILE_ROWS=1`、`INVITE_SITE_LEVEL_REJECTED=1`、`INVITE_SITE_LEVEL_IAM_CALLS=0` | 网点级技师邀请 → 400 + `40002` 且零 IAM；技师邀请不得产生 `merchant_members` 行 | dev |
| R5 | `bash scripts/verify-3258.sh r5` | `docs/evidence/3258/R5-dual-capability.txt` | 最终 fn 集合恰 2 项；覆盖次数 0 | `DUAL_FN_FINAL_COUNT=2`、`DUAL_HAS_MERCHANT_STAFF=1`、`DUAL_HAS_REPAIR_TECH=1`、`DUAL_OVERWRITE=0` | 追加技师后 `merchant_staff` 必须仍在（覆盖即失败） | dev |
| R6 | `bash scripts/verify-3258.sh r6` | `docs/evidence/3258/R6-local-derivation.txt` | active 产出候选、inactive 不产出；回填一致 | `CACHE_ACTIVE_CANDIDATE_TECH=1`、`CACHE_INACTIVE_CANDIDATE_TECH=0`、`CACHE_INACTIVE_PRIMARY_TECH=0`、`BACKFILL_INACTIVE_TECH_ROWS=0`、`BACKFILL_ACTIVE_TECH_ROWS=1` | inactive 档案不得让 `users.role` 变成 `repair_technician` | dev |
| R7 | `bash scripts/verify-3258.sh r7` | `docs/evidence/3258/R7-personnel.txt` | 列表只含 active 技师；inactive 缺席 | `PERSONNEL_ACTIVE_TECH_ROWS=1`、`PERSONNEL_INACTIVE_TECH_ROWS=0`、`PERSONNEL_ACTIVE_IS_TECHNICIAN=1`、`PERSONNEL_INACTIVE_IS_TECHNICIAN=0` | inactive 技师必须 `is_technician=false` 且不在列表 | dev |
| R8 | `bash scripts/verify-3258.sh r8` | `docs/evidence/3258/R8-predicate-inventory.txt` | 商户级技师完成/重报/查看/待接单可达；跨商户 403；报价归属工单网点 | `REQ_COMPLETE_MERCHANT_TECH_STATUS=200`、`REQ_REQUOTE_MERCHANT_TECH_STATUS=200`、`REQ_VIEW_MERCHANT_TECH=1`、`REQ_PENDING_LIST_HAS_SITE=1`、`REQ_CROSS_MERCHANT_COMPLETE_STATUS=403`、`REQ_CROSS_MERCHANT_REQUOTE_STATUS=403`、`REQ_REQUOTE_SITE_ATTRIBUTED=1` | 他商户同状态工单必须 403（不得因 fn 技师放大范围） | dev |
| R9 | `bash scripts/verify-3258.sh r9` | `docs/evidence/3258/R9-site-reject.txt` | 5 例网点级技师全部拒绝；零 IAM；零本地行 | `SITE_TECH_CASES=5`、`SITE_TECH_REJECTED_40002=5`、`SITE_TECH_IAM_CALLS=0`、`SITE_TECH_LOCAL_ROWS=0` | 任一网点级写入放行 → 计数不符即失败 | dev |
| R10 | `bash scripts/verify-3258.sh r10` | `docs/evidence/3258/R10-build.txt` | 构建 exit 0；三包定向测试 exit 0 | `BUILD_RC=0`、`TEST_RC=0`、`TEST_PKGS=3` | 任一包失败必须让 runner 非 0 退出（不得只跑一个包的 happy path） | dev |
| R11 | `bash scripts/verify-3258.sh r11` | `docs/evidence/3258/R11-docs-static.txt` | 文档四节齐备；写路径表 5 行；坏契约/内联写入归零 | `DOC_TECH_IDENTITY_SECTIONS=4`、`DOC_WRITE_PATH_ROWS=5`、`SCAN_BROKEN_TEMPLATE_API=0`、`SCAN_HANDLER_INLINE_TECH_WRITE=0` | 残留 `role_template_id` 或 handler 直接拼 fn payload → 非 0 即失败 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3258/R1-functional-role-client.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R2-assign-technician.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R3-status-sync.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R4-invite-accept.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R5-dual-capability.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R6-local-derivation.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R7-personnel.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R8-predicate-inventory.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R9-site-reject.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R10-build.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3258/R11-docs-static.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

实现：

- `backend/services/functional_roles.go`
- `backend/services/iam_client.go`
- `backend/handlers/technician_profile.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/member_invite_2114.go`
- `backend/handlers/user_cache.go`
- `backend/handlers/personnel.go`
- `backend/services/user_roles_backfill.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/repair.go`

测试：

- `backend/services/functional_roles_3258_test.go`
- `backend/handlers/technician_capability_3258_test.go`
- `backend/handlers/technician_invite_3258_test.go`
- `backend/handlers/technician_readfilter_3258_test.go`
- `backend/handlers/repair_technician_merchant_3258_test.go`
- `backend/handlers/staff_invite_2405_test.go`

脚本与文档：

- `scripts/verify-3258.sh`
- `docs/ops/technician-identity.md`

证据：

- `docs/evidence/3258/plan.md`
- `docs/evidence/3258/evidence.json`
- `docs/evidence/3258/pre-ready-3258.json`
- `docs/evidence/3258/R1-functional-role-client.txt`
- `docs/evidence/3258/R2-assign-technician.txt`
- `docs/evidence/3258/R3-status-sync.txt`
- `docs/evidence/3258/R4-invite-accept.txt`
- `docs/evidence/3258/R5-dual-capability.txt`
- `docs/evidence/3258/R6-local-derivation.txt`
- `docs/evidence/3258/R7-personnel.txt`
- `docs/evidence/3258/R8-predicate-inventory.txt`
- `docs/evidence/3258/R9-site-reject.txt`
- `docs/evidence/3258/R10-build.txt`
- `docs/evidence/3258/R11-docs-static.txt`

### Workload

- Size: L
- Basis: 10 个实现文件 + 6 个测试文件 + 1 个证据 runner + 1 篇文档；11 条证据行；跨仓前置（beaconiam#526）；无迁移
- Confidence: medium

*Model: deepseek/flash*


