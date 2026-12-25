## Accepted Plan (Rev 2)

Issue: #3678 — [Bug][PC] 人员管理编辑维修师：归属网点可选；角色单选切换丢失维修师身份，无法配置「维修师+直属员工/管理员」组合
Checks-Index: v1

Tags: bug, code:go, code:js, ui, frontend, backend, api-contract, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,ui,frontend,backend,api-contract" --files "backend/handlers/user_staff.go,backend/handlers/user_staff_technician_combo_3678_test.go,backend/handlers/wx_identity_display.go,frontend-pc/src/utils/staffForm.js,frontend-pc/src/pages/StaffEdit.jsx,frontend-pc/tests/staffEditTechnician-3678.test.mjs,scripts/verify-3678.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/permissions.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG frontend` / `WARN:CHECK_UNKNOWN_TAG backend`（宽泛标签非任务特征，登记于 Decision Lock D4）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED ...`（核心文档核对、端点登记、变更字段契约由本文与 R1–R4 证据覆盖）。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`；未运行 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`，未创建 worktree。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md` §10.18.6.2（Rev1 写入语义仍写 admin 组合 → IAM `OWNER`，与 IAM 单 OWNER 约束冲突）、`docs/spec/api/api.md` `GET /api/auth/wx-accounts` 的 `role_badges` D4（`ADMIN→site_admin` 未区分商户级 ADMIN + 功能角色 `merchant_admin`）、`docs/spec/ui/ui.md` §2.24 D4（同）、`docs/spec/permissions.md` 维修师兼任口径（未写关系角色映射/单 OWNER 约束/失败原子性）。Issue 正文与 Owner 复测评论无 `## Core Update` / `## 核心修改`，按 `[Core Update Required]` 处理：先更新 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`，再实现代码与测试；`docs/topics/iam/iam.md` 为外部 symlink 不改；`README.md` 无相关描述；`docs/cases/h5-weapp-differences.md` 不涉及 H5/weapp（PC-only）。

## 0. 本次修订：Owner 预生产复测缺口（2026-12-24）

Rev 1（`92baed78`）通过 Round 1 审计并部署预生产 1.0.145 后，Owner 复测（评论 #8/#9）发现：

| # | 事实（只读核对） | 位置 | 说明 |
|---|------------------|------|------|
| G1 | 步骤 2（兼任 `merchant_staff`）PASS；步骤 3（兼任 `merchant_admin`）`PUT /api/users/:id` 返回 HTTP 200 / code 20000 且本地 `users.roles` 已改，但前端弹「已保存，但部分角色权限同步失败」——响应的 `data.role_errors` 非空（`StaffEdit.jsx` 对 `role_errors` 的既有警告） | `frontend-pc/src/pages/StaffEdit.jsx:136-138`；`backend/handlers/user_staff.go:2002`（Rev1） | 根因：`merchant_admin` 经 `services.ToIAMRole` 映射为 IAM 关系角色 `OWNER`；卡丹萨商户组织已有唯一 OWNER（`明月my`），操作者 `linwx1978@yahoo.com` 在卡丹萨是 IAM `ADMIN`；beaconiam `UpdateUserRoleInOrg` 的 `authorizeOwnerGrant` 拒绝第二个 OWNER（409 `organization already has an owner`，提示改用 transfer-ownership 转移所有权），错误被写入 `role_errors` 非阻断，返回 200。 |
| G2 | beaconiam 已明确单 OWNER 不变量：OWNER 唯一且只能经 transfer-ownership 接口转移；`UpdateUserRoleInOrg` 对 `role=OWNER` 且目标当前非 OWNER 时先调 `authorizeOwnerGrant`（已有其他 active OWNER → 409）；对目标当前是 OWNER 且请求降级 → `authorizeOwnerRemoval` / 400；另有 "ADMIN cannot change OWNER's role" 403 | beaconiam `internal/handler/org_handler.go`（`UpdateUserRoleInOrg` / `authorizeOwnerGrant` / `authorizeOwnerRemoval`） | 向已有 OWNER 的商户授第二个 OWNER 永远非法；本单必须采用合法关系角色表达 `merchant_admin` 兼任。 |
| G3 | tuneloop 已有同源先例 `#2546 D2`：商户成员链路 `merchantMemberIAMRole` 将业务角色 `merchant_admin` 绑定到 IAM 关系角色 `ADMIN`（注释明确：IAM 每组织至多一个 OWNER、所有权只走 transfer-ownership）；业务层 `GetBusinessRole`（`tid==oid && role∈{OWNER,ADMIN}` → `merchant_admin`，#2687）与 `role_derive.go::deriveByRelation`（商户级 ADMIN → `merchant_admin`）都将商户级 ADMIN 识别为商户管理员；`resolveRepairCallerScope` 同样把商户级 relation `admin` 并入 `merchant_admin` | `backend/handlers/merchant_member.go:880-892`；`backend/middleware/iam.go:650-676`；`backend/services/role_derive.go:227-247`；`backend/handlers/repair_visibility.go:196-215` | 合法表达已存在：`repair_technician + merchant_admin` 组合的关系角色应为 `ADMIN`（目标已是 OWNER 时保持 OWNER），**不得**再传 `OWNER`。功能角色仍写 `["repair_technician","merchant_admin"]`（`AssignFunctionalRolesWithToken` 合并语义）；`merchant_admin` 功能角色模板授予 cus_perm/sys_perm（`CalcUserCusPerm`/`CalcUserSysPerm` 读取 `functional_roles`）。 |
| G4 | 失败语义：Rev1 `roles` 通道沿用单值 `role` 路径的 `#2375 D3`（IAM 失败进 `data.role_errors` 非阻断、仍写本地并返回 200）；Owner 目标：**不得留下半同步状态**，业务不允许时应在保存前明确拒绝/提示，不能只写本地后给含糊警告 | Rev1 计划 D3 / §1.1；`backend/handlers/user_staff.go:1990-2026`（Rev1） | Rev2 将 `roles` 通道 IAM 失败语义翻转为：IAM 同步先于本地写，任一 IAM 读/写失败 → 显式 `502 50200` 固定中文提示（"角色权限同步失败，未保存任何更改，请稍后重试"），零本地写入、零审计；IMM 部分写失败时尽力补偿回滚到同步前快照。单值 `role` 路径的 `#2375 D3` 语义保持不变。 |
| G5 | Rev1 测试盲区：fake IAM 的组织关系角色更新接口（`organizations/{org}/users/{sub}/role`）不校验单 OWNER 不变量，接受任意 `OWNER` 写入；Rev1 测试断言 `iamRole2 == "OWNER"` 且徽标/`repair_access` 夹具用 IAM `Role:"OWNER"`（生产真实路径走 `ADMIN` 操作者与非法第二 OWNER 永远不会被触发）；徽标断言只 `contains` 不排除误加的「网点管理员」 | `backend/handlers/user_staff_technician_combo_3678_test.go`（Rev1 step2 / `TestTechCombo3678_BadgesAndRepairAccess`）；`backend/handlers/wx_identity_display.go:49-56,284-311` | Rev2 fake IAM 强制单 OWNER 409 + OWNER 降级 400 + 写调用计数与失败注入；徽标归一修正商户级 `ADMIN + functional_roles[merchant_admin]` 不再追加 `site_admin`（避免「网点管理员 · 维修师傅 · 商户管理员」）；`role_badges` 精确为「维修师傅 · 商户管理员」。 |
| G6 | 徽标/业务角色/维修域一致性：`wxIdentityJWTRoleCodes` 与 `normalizeWxIdentityRoleCodes` 无条件把 `ADMIN` 归一到 `site_admin`；当商户级关系角色为 `ADMIN` 且功能角色含 `merchant_admin` 时，登录点会同时出现「网点管理员」与「商户管理员」；`role_derive` / `GetBusinessRole` / `resolveRepairCallerScope` 均按商户级 ADMIN → `merchant_admin` | `backend/handlers/wx_identity_display.go:49-56,284-335`；`backend/handlers/repair_visibility.go:160-230` | 仅当 `role=ADMIN` 且 `functional_roles` 含 `merchant_admin`（且不含 `site_admin`）时将关系角色归一为 `merchant_admin`（不追加 `site_admin`）；`ADMIN` + nil/其它功能角色（含既有 `site_admin`）保持原 `ADMIN→site_admin` 行为，#3243 既有断言不翻转。 |
| G7 | 步骤 4「清空保存」：前端 `buildStaffUpdatePayload` 对 `secondary_role` 为空（allowClear/undefined）产出 `roles:["repair_technician"]`；后端 Rev1 测试 step3 覆盖清空但未断言审计终态；Owner 核对当前预生产用户仍为 `repair_technician+merchant_staff` 且未见仅 `repair_technician` 审计 | `frontend-pc/src/utils/staffForm.js:94-102`；`backend/handlers/user_staff_technician_combo_3678_test.go` step3 | Rev2 在 R1 step3 增加清空后审计 `roles_to == ["repair_technician"]`、IAM 终态仅 `repair_technician`/`STAFF` 的断言（`TECH_COMBO_CLEAR=1`）；预生产测试账号重置为纯维修师基线由 Owner 复测前执行（AI 不写预生产数据，见 Decision Lock D9）。 |
| G8 | 半同步存量自愈：若本地 `users.roles` 已是期望 admin 组合而 IAM 关系仍是 `STAFF`（Rev1 失败留下的半同步态），仅按本地镜像对比的「集合未变化 no-op」会永远不修复 IAM | Rev1 `comboRolesChanged = !sameRoleSet(comboCurrentKnown, desiredComboRoles)` | Rev2 对 `roles` 通道读取 IAM 关系快照（`GetUserRelations`），`effectiveChange = localChanged || iamDrifted`（`iamDrifted` 检查关系角色与功能角色集合是否匹配期望），漂移时按 IAM 权威重新收敛并写审计（`TECH_COMBO_SELF_HEAL=1`）。 |

**测试/证据形态**：R1 后端定向测试（严格 fake IAM）、R2 PC SSR render 与 payload 纯函数回归（不改前端，保留既有断言）、R3 回归构建（加入 `TestWxIdentityMergeBadges3243`）、R4 核心文档同步 + 端点登记检查。

## 1. 实现设计（实现前锁定）

### 1.1 后端：`PUT /api/users/:id` 的 `roles` 通道（`backend/handlers/user_staff.go`）

**输入校验（保持 Rev1，全部在任何 IAM/DB 写之前，400 `40002` 零写入）**：
- `role` 与 `roles` 互斥；`roles` 与 `site_id` 互斥；`roles` 归一化后必须恰为 `["repair_technician"]` / `["repair_technician","merchant_staff"]` / `["repair_technician","merchant_admin"]`（`normalizeTechnicianComboRoles` 不变）；目标必须是既有技师（`ContainsTechnicianRole` 或同租户 active `technician_profiles`）；目标组织非网点域（`services.IsSiteDomainOrg` + `SiteScopeTechnicianMessage`）。
- 既有单值 `role` 白名单/守卫不变：`{site_member, site_admin, merchant_staff, repair_technician}`，`role=merchant_admin` 仍 403 `40301` 零 IAM；网点域写技师仍 400 `SiteScopeTechnicianMessage`。

**新增纯函数（`user_staff.go`，可表驱动单测）**：
- `technicianComboRelationRole(primary, currentRelationRole string) (role string, errMsg string)`：
  - `primary == services.RoleMerchantAdmin`：`currentRelationRole == services.IAMRoleOwner` → 保持 `OWNER`（绝不降级负责人）；否则 → `services.IAMRoleAdmin`（#2546 D2 先例；不再返回 `OWNER`）。
  - `primary == services.RoleRepairTechnician`：`currentRelationRole == services.IAMRoleOwner` → 返回错误文案 `负责人不能通过兼任角色降级，请先使用转让所有权`（handler 400 `40002` 零写）；否则 → `services.IAMRoleStaff`。
  - 其它 → 错误（不可达，fail-closed）。
- `technicianComboFuncsMatch(current, desired []string) bool`：`desired` 全部存在于 `current`（大小写不敏感），且 `current` 中不含「不再在 desired 中的 `merchant_staff`/`merchant_admin`」；其它历史功能角色码（非这两个兼任码）忽略、不删除。
- `technicianComboStaleFuncs(current, desired []string) []string`：仅返回 `current ∩ {merchant_staff, merchant_admin}` 且不在 `desired` 的码（永不返回 `repair_technician` / `site_*` / 平台码）。

**IAM 关系快照与同步（`user_staff.go`，复用既有唯一入口，不新增 IAM payload）**：
- 仅当 `req.Roles != nil && existingUser.IAMSub != ""` 且非 pending（`pendingActivationGuard` 先判；pending 保持 Rev1 语义：不调 IAM、按 `desired` 写 `deferred_roles`，本地写仅当 `localComboChanged`）：
  1. `iamClient.GetUserRelations(existingUser.IAMSub)` 读取目标当前 active 关系（`UserOrgRelation{Role, FunctionalRoles}`），取出 `OrgID == orgID` 的一条；读失败/缺该 org 关系：
     - 若 `localComboChanged` 为 true → 显式 `502 50200`（固定中文提示，见下），**零本地写、零审计**并返回；
     - 若 `localComboChanged` 为 false → `log.Printf` WARN 并按 roles 通道 no-op（不阻断仅改姓名/电话等的保存）；其它字段仍按既有路径更新。
  2. 计算 `desiredMirror := services.DeriveRoles(services.OrgLevelMerchant, "", desiredComboRoles)`（primary：staff 组合/纯技师 = `repair_technician`；admin 组合 = `merchant_admin`）。
  3. `desiredRelationRole, errMsg := technicianComboRelationRole(desiredMirror.Primary, relation.Role)`：
     - `errMsg != ""` 且 `localComboChanged` 为 true → HTTP 400 `40002` + 固定中文提示，**零 IAM 写、零本地写**；
     - 目标当前关系为 `OWNER` 且 `desiredMirror.Primary != merchant_admin` 且 `localComboChanged == false`（例如负责人兼技师仅改姓名，前端仍回传当前 `roles:["repair_technician"]`）→ roles 通道 no-op（不降级、不报错），仅更新其它字段（Decision Lock D2）。
  4. `iamDrifted := !strings.EqualFold(relation.Role, desiredRelationRole) || !technicianComboFuncsMatch(relation.FunctionalRoles, desiredComboRoles)`；
     `effectiveComboChange := localComboChanged || iamDrifted`（自愈半同步存量）。
  5. `effectiveComboChange == true` 时调用 `syncTechnicianComboIAM(iamClient, userToken, sub, orgID, relation.Role, relation.FunctionalRoles, desiredRelationRole, desiredComboRoles)`（返回 error）：
     - 顺序：① 若 `desiredRelationRole != relation.Role` 则 `UpdateUserRoleInOrgWithToken(token, orgID, sub, desiredRelationRole)`；② `services.AssignFunctionalRolesWithToken(token, sub, orgID, desiredComboRoles)`（合并语义，始终含 `repair_technician`）；③ 对 `technicianComboStaleFuncs(relation.FunctionalRoles, desiredComboRoles)` 逐码 `services.RemoveFunctionalRoleWithToken`（永不回收 `repair_technician`，不动 `site_*`/平台码）。
     - 任一步失败：尝试补偿回滚到同步前快照（若①已成功则恢复原关系角色；若②已成功则回收本次新增且原快照没有的功能角色；恢复已回收的 stale 码），补偿自身失败仅 `log.Printf`，最终返回原始错误。
     - 返回错误 → handler 立即 `c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": "角色权限同步失败，未保存任何更改，请稍后重试"})` 并 `return`（固定中文 `message` 不含 `err.Error()`，技术细节只进日志；**不写 DB、不写审计、不返回 200+role_errors**）。
  6. 仅当 IAM 同步成功（或 pending/无 iam_sub 的本地路径）后，才把 `updates["role"] = desiredMirror.Primary`、`setUserRolesMirror(updates, desiredMirror.All)` 写入本地并写审计 `user.role_update`（details 含 `from`/`to`/`roles_from`/`roles_to`；`roles_to = desiredMirror.All`）。
- 单值 `role` 路径完全保持 Rev1/基线行为（含 `roleErrors` 非阻断、`site_members`/`merchant_members` 同步、审计仅 `from/to`）；`roles` 路径仍**不改** `site_members`/`merchant_members` 行（#3258 D-3）。
- 响应：成功仍 `200 20000 data:{id}`（pending 时保留 `data.deferred_roles`）；`roles` 通道不再产生 `data.role_errors`。单值路径的 `role_errors` 不变。

### 1.2 后端：登录点徽标归一（`backend/handlers/wx_identity_display.go`）

- 修改 `normalizeWxIdentityRoleCodes(role string, functionalRoles []string)`：先归一 `functional_roles` 入集合；新增关系角色时，若 `strings.EqualFold(trim(role), "ADMIN")` 且功能角色集合含 `merchant_admin` 且不含 `site_admin` → 归一为 `merchant_admin`（与已存在的 `merchant_admin` 去重，**不追加** `site_admin`）；其它情形保持既有 `wxIdentityJWTRoleCodes` 映射（`ADMIN→site_admin`、`OWNER→merchant_admin`、`STAFF/WORKER→site_member`、`repair_technician` 原样）。
- `wxIdentityRoleBadges` 固定展示序不变；组合 `ADMIN + [repair_technician, merchant_admin]` 产出 `["维修师傅","商户管理员"]`（无「网点管理员」）；`ADMIN` + nil 功能角色仍产出 `["网点管理员"]`（#3243 `TestWxIdentityMergeBadges3243` 断言保持）。
- 修复后 `role=ADMIN` 商户级上下文经 `middleware.GetBusinessRole` → `merchant_admin`、`resolveRepairCallerScope` → 组合 `merchant_admin` + `repair_technician`（`repair_access` 组合 scope），登录点徽标 → `["维修师傅","商户管理员"]`，三处一致；新增测试用 `Role:"ADMIN"`（不再用 `OWNER`）。

### 1.3 前置核心文档（`[Core Update Required]`，先文档后代码）

1. `docs/spec/api/api.md` §10.18.6.2：
   - 关系角色映射改为：`repair_technician + merchant_admin` → IAM 关系角色 `ADMIN`（**不得**向已有 OWNER 的商户授第二个 OWNER；目标已是 OWNER 时保持 `OWNER`，不降级）；staff 组合/纯技师 → `STAFF`；负责人降级请求 → 400 `40002`「负责人不能通过兼任角色降级，请先使用转让所有权」。
   - 失败语义改为：`roles` 通道 IAM 读/写失败 → HTTP `502` `code=50200` 固定中文提示「角色权限同步失败，未保存任何更改，请稍后重试」，本地零写入、零审计、无 `data.role_errors`；单值 `role` 路径仍保留 `#2375 D3` 非阻断语义；pending 仍走 `deferred_roles`。
   - 漂移自愈：保存时若本地镜像与 IAM 关系角色/功能角色不一致，按 IAM 权威收敛并记审计；集合与 IAM 均一致时仍 no-op。
   - 读侧保持要求：`GET /api/admin/staff/:id` `roles[]` 组合、登录上下文 `role_badges`（`ADMIN + merchant_admin` →「维修师傅 · 商户管理员」，不追加「网点管理员」）、`GET /api/site-members/me` `repair_access` 组合 scope 与业务角色 `merchant_admin`。
2. `docs/spec/api/api.md` `GET /api/auth/wx-accounts` 的 `role_badges（D4）` 与 `docs/spec/ui/ui.md` §2.24 D4：
   - 补充归一规则：`codes = 归一(role) ∪ 归一(functional_roles)`；`role=ADMIN` 且 `functional_roles` 含 `merchant_admin`（且不含 `site_admin`）时归一到 `merchant_admin`（不追加 `site_admin` 徽标）；其它 `ADMIN` 仍 `site_admin`。
3. `docs/spec/permissions.md` 维修师兼任口径段：
   - 补充：`merchant_admin` 兼任对应的 IAM 关系角色为 `ADMIN`（`#2546 D2` 同源；单 OWNER 不变量），目标已是 OWNER 保持不变、不允许经兼任通道降级；`roles` 通道 IAM 失败显式中断（无半同步）；组合身份在业务角色（`merchant_admin`）、登录点徽标（维修师傅 + 商户管理员）与 `repair_access` 中一致体现。

### 1.4 测试与证据设计

- 更新 `backend/handlers/user_staff_technician_combo_3678_test.go`（包 `handlers`，沿用 `testfixtures.SetupTestDB`/`SeedTenantFK`，自包含 fake IAM 仅覆盖本单外部端点，`t.Cleanup` 恢复 `SetIAMInternalURLForTesting`）：
  - **fake IAM 增强**：组织关系角色更新接口（`organizations/{org}/users/{sub}/role`）强制 beaconiam 不变量——`role=OWNER` 且目标当前非 OWNER 且该 org 已有其它 active OWNER → 409 `{"error":"organization already has an owner"}`（提示 transfer-ownership）；目标当前 OWNER 且请求非 OWNER → 400 `{"error":"cannot change the owner's role; transfer ownership instead"}`；非法角色码 → 400；分别计数 `roleWrites` / `assignCalls` / `removeCalls`（`writes()` 汇总），支持 `failNextAssign` / `failNextRemove` 失败注入（失败调用不修改 fake 状态，返回 500）；IAM 用户详情/关系读接口（`users/{sub}`）同时服务 `IsUserPending`（`data.status=active`）与 `GetUserRelations`（`organizations[]`）。
  - **fixture**：tenant FK + 商户级技师用户（`role=repair_technician`, `roles=["repair_technician"]`, active `technician_profiles`）；fake IAM 同 org 预置既有 OWNER `ownerSub`（`role=OWNER`）与技师关系（`role=STAFF`, `functional_roles=["repair_technician"]`）；操作者 actor 用商户级 `ADMIN` + `functional_roles:["merchant_admin"]`（对应 `linwx1978` 场景）。
  - **`TestTechCombo3678_RolesUpdate`**（顺序断言；新增/更新 token 见 Evidence Contract）：
    1. `{"roles":["repair_technician","merchant_staff"]}` → 200 无 `role_errors`；DB `role=repair_technician`、`roles` 恰含两码；fake 关系 `STAFF`、functional 含两码；审计 1 行；`TECH_COMBO_STAFF_SET=1`。
    2. `{"roles":["repair_technician","merchant_admin"]}` → 200 无 `role_errors`；DB `role=merchant_admin`、`roles` 恰含 `repair_technician,merchant_admin`；fake 关系角色 **`ADMIN`（非 `OWNER`）**、functional 恰含两码（`merchant_staff` 已回收、`repair_technician` 未被 remove）；预置 OWNER 用户仍为 `OWNER` 且 fake 未发起针对技师的 OWNER 写入；`TECH_COMBO_ADMIN_SWITCH=1`、`TECH_COMBO_ADMIN_RELATION_ADMIN=1`、`TECH_COMBO_NO_SECOND_OWNER=1`、`TECH_COMBO_LOCAL_MIRROR=1`。
    3. `{"roles":["repair_technician"]}` → 200；DB `role=repair_technician`、`roles=["repair_technician"]`；fake 关系 `STAFF`、functional 仅 `repair_technician`（`merchant_admin` 已回收）；最新审计 `roles_to` 仅含 `repair_technician`；`TECH_COMBO_CLEAR=1`。
    4. 半同步自愈：直接设置本地 DB `role=merchant_admin`、`roles=[repair_technician,merchant_admin]` 与 fake IAM 关系 `STAFF` + functional `[repair_technician]`（模拟 Rev1 失败残留）→ PUT 同 roles → 200；fake 关系收敛为 `ADMIN` + functional `[repair_technician,merchant_admin]`；`TECH_COMBO_SELF_HEAL=1`；随后 PUT `["repair_technician"]` 复位。
    5. 目标已是 OWNER 的技师 user（local roles `[repair_technician]`，fake 关系 `OWNER` + functional `[repair_technician]`）：PUT admin 组合 → 200；关系保持 `OWNER`（不降级）、functional 含两码；`TECH_COMBO_OWNER_PRESERVED=1`；再 PUT `["repair_technician"]`（local 已含 merchant_admin 的降级请求）→ 400 `40002` 含「负责人」/「转让所有权」，零 IAM 写、DB 不变；`TECH_COMBO_OWNER_DEMOTE_REJECTED=1`。
    6. IAM 失败原子性：复位技师为纯 `STAFF` + `[repair_technician]`；设置 `failNextAssign=true` 后 PUT admin 组合 → HTTP 502、`code=50200`、`message` 含「未保存任何更改」；DB 行逐字段（`role`/`roles`/`UpdatedAt`）不变、审计不增、fake 关系恢复 `STAFF` + `[repair_technician]`（关系角色已回滚）；`TECH_COMBO_IAM_FAIL_ATOMIC=1`。
    7. 负例（互斥组合、含 `site_member`、非技师目标、网点域目标）→ 400 `40002`；单值 `role=merchant_admin` → 403 `40301`；汇总：所有拒绝路径 fake `writes()` 零增量、DB 行/审计不变；`TECH_COMBO_BOTH_REJECTED=1`、`TECH_COMBO_SITE_ROLE_REJECTED=1`、`TECH_COMBO_NON_TECH_REJECTED=1`、`TECH_COMBO_SITE_DOMAIN_REJECTED=1`、`TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1`、`TECH_COMBO_ROLE_STILL_FORBIDDEN=1`。
  - **`TestTechCombo3678_BadgesAndRepairAccess`**（改为真实关系角色 `ADMIN`）：
    - admin 组合 `services.WxContext{Type:"org", OrgID:tenantID, Role:"ADMIN", FunctionalRoles:["repair_technician","merchant_admin"]}` → `role_badges` 精确等于 `["维修师傅","商户管理员"]`（**不含**「网点管理员」）；staff 组合（`Role:"STAFF"` + `[repair_technician,merchant_staff]`）含「维修师傅」「商户员工」；`TECH_COMBO_LOGIN_BADGE=1`。
    - `middleware.GetBusinessRole`：admin actor（`TestActor{Role:"ADMIN", TenantID=OrgID=tenantID, FunctionalRoles:[repair_technician,merchant_admin]}` 注入 context）→ `merchant_admin`；`TECH_COMBO_BUSINESS_ROLE=1`。
    - `resolveRepairCallerScope` + `repairAccessPayload`：admin actor（`Role:"ADMIN"`）与 staff actor（`Role:"STAFF"`）均 `context=merchant`、`tabs=["service","warranty"]`、`work_scopes=["all","mine","unassigned"]`、`service_scopes=["all","mine"]`、`can_claim=true`；`TECH_COMBO_REPAIR_ACCESS=1`。
  - **`TestTechCombo3678_RelationRoleMapping`**：`technicianComboRelationRole` 表驱动（merchant_admin + STAFF → ADMIN；merchant_admin + OWNER → OWNER；repair_technician + OWNER → 错误文案；repair_technician + STAFF/ADMIN → STAFF）与 `technicianComboFuncsMatch`/`technicianComboStaleFuncs` 正反例（不删 `repair_technician`）。
- 前端 `frontend-pc` **不改业务代码**：R2 既有 `staffEditTechnician-3678.test.mjs` 保持验证维修师只读归属/兼任控件/payload 三态（含清空 `secondary_role` → `roles:["repair_technician"]`）与 `NaiveOldPayload` 负例；后端返回非 200 时 `StaffEdit.jsx` 走 `userFacingErrorMessage` 显示后端固定中文错误（不再弹含糊 `role_errors` 警告）。
- 更新 `scripts/verify-3678.sh`：`r1` token 列表新增 `TECH_COMBO_ADMIN_RELATION_ADMIN`、`TECH_COMBO_NO_SECOND_OWNER`、`TECH_COMBO_SELF_HEAL`、`TECH_COMBO_OWNER_PRESERVED`、`TECH_COMBO_OWNER_DEMOTE_REJECTED`、`TECH_COMBO_IAM_FAIL_ATOMIC`、`TECH_COMBO_BUSINESS_ROLE`；`r3` 后端回归定向命令 regex 扩为 `-run '^TestUpdateUser|^TestWxIdentityMergeBadges3243$'`；`r4` 文档锚点新增 `文档同步新契约` 关键词（见 R4）；其余 runner 结构与 `verify-lib` 不变（首行 provenance、末行 `verify_lib_finish 3678`、`heavy-run.sh --scope host`）。
- `/work` 在 fix commit 后刷新并提交 `docs/evidence/3678/plan.md`（与 Rev2 Accepted Plan 评论逐字一致）、`docs/evidence/3678/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` = 最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）、`docs/evidence/3678/pre-ready-3678.json` 与 R1–R4 产物（全部按新 fix commit 重新生成 provenance）。

### 被翻转的既有断言（语义变更）

> 权威：`target_semantics` = Issue #3678 + Owner 2026-12-24 复测期望（单 OWNER 约束下 `merchant_admin` 兼任走合法关系角色、无半同步、徽标一致）；`historical_baseline` = Rev1（`92baed78`）把 admin 组合映射为 `OWNER`、IAM 失败进 `role_errors` 非阻断、徽标夹具用 `OWNER`。

| # | 文件:位置 | 旧期望（Rev1） | 新期望（Rev2） | 理由 |
|---|-----------|----------------|----------------|------|
| 1 | `backend/handlers/user_staff_technician_combo_3678_test.go`（Rev1 `TestTechCombo3678_RolesUpdate` step2） | `iamRole2 == "OWNER"` | `iamRole2 == "ADMIN"`；既有 OWNER 行不变；零 OWNER 写入 | beaconiam 单 OWNER 不变量（Owner 复测 409）；`#2546 D2` 先例 |
| 2 | 同文件 `TestTechCombo3678_BadgesAndRepairAccess` | admin 夹具 `Role:"OWNER"`，只断言含「维修师傅」「商户管理员」 | `Role:"ADMIN"`，`role_badges` 精确 `["维修师傅","商户管理员"]`（不含「网点管理员」） | 实际关系角色为 `ADMIN`；徽标与业务角色一致 |
| 3 | Rev1 计划/文档 §10.18.6.2 `roles` 通道 | IAM 失败进 `data.role_errors` 非阻断、返回 200、本地照写 | IAM 失败显式 `502 50200` 固定中文提示、零本地写/零审计、无 `role_errors` | Owner 要求不得留下半同步状态 |
| 4 | 同测试 fake IAM 关系角色更新路由 | 接受任意 `OWNER` 写入与 OWNER 降级 | 强制 409 第二 OWNER / 400 降级负责人；计数与失败注入 | 补齐测试盲区（G5） |
| 5 | 同测试 `TECH_COMBO_NO_HALF_WRITE_ON_REJECT` | 断言 IAM 总请求数零增量 | 断言 IAM **写**调用数零增量（读快照允许发生） | 漂移检测/owner 判定需要 IAM 读 |
| 6 | `docs/spec/api/api.md` `GET /api/auth/wx-accounts` + `docs/spec/ui/ui.md` §2.24 D4 | `ADMIN→site_admin` 无条件 | `ADMIN` 且功能角色含 `merchant_admin`（不含 `site_admin`）→ `merchant_admin`（不追加 `site_admin`） | 修复商户级 ADMIN 误显「网点管理员」 |

**必须保持不变的既有断言**：`PUT /api/users/:id {role:"merchant_admin"}` 仍 403 `40301` 零 IAM；`role="repair_technician"` 关系 `STAFF`；`TestWxIdentityMergeBadges3243`（`ADMIN` + nil 功能角色仍「网点管理员」）；`staffFormRules('direct')` / `staffForm.test.js` 既有断言；网点域写技师 400 `SiteScopeTechnicianMessage`；Rev1 `TECH_COMBO_STAFF_SET/CLEAR/BOTH_REJECTED/SITE_ROLE_REJECTED/NON_TECH_REJECTED/SITE_DOMAIN_REJECTED/LOCAL_MIRROR` 语义保留（admin 关系期望按上表更新）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 兼任商户管理员保存后 200 但弹「部分角色权限同步失败」，卡丹萨已有 OWNER 时无法授予 | 商户级技师选「兼任角色=商户管理员」保存；IAM 商户组织已有唯一 OWNER，操作者为 ADMIN | `ToIAMRole(merchant_admin)=OWNER`，beaconiam `authorizeOwnerGrant` 拒绝第二 OWNER（409） | Rev1 fake IAM 不校验单 OWNER 且断言 `OWNER`；测试夹具用 `Role:"OWNER"` | `merchant_member.go::merchantMemberIAMRole` 已用 ADMIN（#2546 D2）；其它 `ToIAMRole` 调用点不得用于兼任通道 | handler 用 `technicianComboRelationRole`：merchant_admin 组合写 `ADMIN`（目标已 OWNER 保持 OWNER） | fake IAM 强制单 OWNER 409；`TECH_COMBO_ADMIN_RELATION_ADMIN=1`、`TECH_COMBO_NO_SECOND_OWNER=1`；去掉映射则旧 fake FAIL | fake 模拟 beaconiam 不变量 + 预置既有 OWNER + 断言零 OWNER 写入 |
| IAM 失败仍写本地并返回 200+`role_errors`（半同步） | 兼任切换时任一 IAM 调用失败（权限/网络/不变量） | Rev1 复用单值路径 `#2375 D3` 非阻断语义，先收 updates 后照写本地 | 无 IAM 失败注入用例；只测 happy path 与校验拒绝 | 单值 `role` 路径的 `role_errors`（保留）；tech 身份授予/回收链路 | `roles` 通道 IAM 同步先于本地写；失败显式 502 固定中文、零本地写/审计、尽力补偿回滚 IAM | `failNextAssign` 注入 → `TECH_COMBO_IAM_FAIL_ATOMIC=1`（HTTP 502、DB/审计零变、IAM 快照恢复）；不做则 FAIL | 显式失败语义 + 补偿 helper + 负例 token 写入合同 |
| 本地镜像与 IAM 不一致（半同步存量）再保存相同组合永远 no-op | 本地 `users.roles` 已是 admin 组合但 IAM 关系仍 `STAFF`（Rev1 失败残留），重存相同 `roles` | 变更判定只比本地 `comboCurrentKnown` 与 desired | 无漂移用例 | 其它只按本地镜像判 no-op 的写路径 | `roles` 通道读 `GetUserRelations` 快照，`effectiveChange = localChanged or iamDrifted` 并收敛 | 构造漂移 fixture → 保存后 fake 收敛 `ADMIN`；`TECH_COMBO_SELF_HEAL=1`；仅比本地则 FAIL | IAM 快照参与变更判定；`technicianComboFuncsMatch` 唯一匹配谓词 |
| 负责人技师保存兼任角色时被降级或被拒保存无关字段 | 目标 IAM 关系为 `OWNER`：兼任 admin 组合应保持 OWNER；主动清空/降级应明确拒绝 | 若统一写 `ADMIN` 会被 IAM 400；若降级被 IAM 400 但可能先写本地 | Rev1 无 OWNER 目标夹具 | 其它 `Put/Update` 角色入口的 owner 守卫（#3255/#2546） | `technicianComboRelationRole`：OWNER + merchant_admin → 保持 OWNER；OWNER + 非 merchant_admin 且本地变更 → 400 `40002` 固定中文、零写；本地未变 → no-op | `TECH_COMBO_OWNER_PRESERVED=1`、`TECH_COMBO_OWNER_DEMOTE_REJECTED=1`（零 IAM 写/DB 不变） | 单 OWNER 不变量在 mock 与业务映射双层表达 + 两个 token 正负例 |
| 登录点徽标误显示「网点管理员」 | 组合 `repair_technician + merchant_admin` 关系角色 `ADMIN` + 功能角色 `merchant_admin` | `wxIdentityJWTRoleCodes` 无条件 `ADMIN→site_admin`，未结合功能角色消歧 | Rev1 徽标只用 `contains` 且夹具 `Role:"OWNER"` | 移动端/后端共享 D4 归一（`wx_identity_display.go`） | 归一函数对 ADMIN+`merchant_admin` 消歧为 `merchant_admin`，不追加 `site_admin` | `TECH_COMBO_LOGIN_BADGE=1` 断言精确 `["维修师傅","商户管理员"]` 且不含「网点管理员」；不改则 FAIL | 精确数组断言 + 既有 `TestWxIdentityMergeBadges3243` 回归（R3） |
| 保存后业务角色/`repair_access` 不反映组合 | 关系角色改为 ADMIN 后未验证 `GetBusinessRole` 与维修域 scope | 只测 static actor `OWNER`，未测实际 `ADMIN` 关系与业务角色派生 | `TECH_COMBO_BUSINESS_ROLE`/`REPAIR_ACCESS` 夹具与实际关系角色漂移 | 其它依赖 `GetBusinessRole` 的入口（`#2687`） | 复用既有 `GetBusinessRole`/`resolveRepairCallerScope`（不改逻辑），用真实 `ADMIN` 夹具验证 | `TECH_COMBO_BUSINESS_ROLE=1`、`TECH_COMBO_REPAIR_ACCESS=1`（ADMIN actor 与 STAFF actor 均组合 scope） | 夹具角色与生产映射一致（ADMIN），组合断言 `all/mine/unassigned` + `can_claim` |
| 清空兼任保存后审计/落库无法确认 | 选「仅维修师傅」保存（allowClear） | Rev1 step3 只断言 DB/IAM，未断言审计 `roles_to` | 无清空审计断言；Owner 复测见到残留旧值 | 其它 `user.role_update` 审计断言 | R1 step3 增 `roles_to` 仅 `repair_technician` 断言；R2 保持 payload 清空测试 | `TECH_COMBO_CLEAR=1` 含审计终态；缺审计则 FAIL | 审计字段纳入 token 断言；preprod 基线重置由 Owner 复测前执行（D9） |
| 单值 `role=merchant_admin` 借新通道提权 | 调 `PUT /api/users/:id {"role":"merchant_admin"}` | 若新映射误把单值白名单放宽即提权 | 既有 #2375 测试 + 新 token | 旧单值 `role` 路径与 `POST /api/users` | 单值白名单不变；仅 `roles` + 既有技师 + 非负责人降级通道可用 merchant_admin | `TECH_COMBO_ROLE_STILL_FORBIDDEN=1` + 零 IAM 写；翻转则 FAIL | 双重断言（既有测试 + token） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端 `roles` 通道：`merchant_admin` 兼任写 IAM `ADMIN`（既有 OWNER 不被触碰，目标 OWNER 保持、降级拒绝）；`merchant_staff`/纯技师写 `STAFF`；半同步漂移自愈；IAM 失败显式 502 零本地写并回滚 IAM 快照；互斥/非法/非技师/网点域拒绝零写；单值 `role=merchant_admin` 仍 403；`role_badges`（无网点管理员）、业务角色 `merchant_admin`、`repair_access` 组合一致 | `backend/handlers/user_staff.go`、`backend/handlers/user_staff_technician_combo_3678_test.go`、`backend/handlers/wx_identity_display.go` | `bash scripts/verify-3678.sh r1`（`cd backend && go build ./...` + 定向 `go test ./handlers -run '^TestTechCombo3678' -count=1 -v`） | 商户级技师 fixture（local `roles=["repair_technician"]`、active `technician_profiles`）+ fake IAM 预置既有 OWNER + 严格单 OWNER 409/降级 400；请求 sequence：staff 组合 → admin 组合 → 清空 → 自愈 → OWNER 目标保持/降级拒绝 → 注入 assign 失败 → 互斥/site 角色/非技师/网点域/单值 merchant_admin 负例；徽标/业务角色/repair_access 用 `Role:"ADMIN"` 与 `Role:"STAFF"` 夹具 | Go 后端（PostgreSQL 测试库 + 严格 fake IAM） | `BACKEND_BUILD_EXIT=0`、`BACKEND_TESTS_EXIT=0`、`TECH_COMBO_STAFF_SET=1`、`TECH_COMBO_ADMIN_SWITCH=1`、`TECH_COMBO_ADMIN_RELATION_ADMIN=1`、`TECH_COMBO_NO_SECOND_OWNER=1`、`TECH_COMBO_CLEAR=1`、`TECH_COMBO_SELF_HEAL=1`、`TECH_COMBO_OWNER_PRESERVED=1`、`TECH_COMBO_OWNER_DEMOTE_REJECTED=1`、`TECH_COMBO_IAM_FAIL_ATOMIC=1`、`TECH_COMBO_BOTH_REJECTED=1`、`TECH_COMBO_SITE_ROLE_REJECTED=1`、`TECH_COMBO_NON_TECH_REJECTED=1`、`TECH_COMBO_SITE_DOMAIN_REJECTED=1`、`TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1`、`TECH_COMBO_ROLE_STILL_FORBIDDEN=1`、`TECH_COMBO_LOCAL_MIRROR=1`、`TECH_COMBO_LOGIN_BADGE=1`、`TECH_COMBO_BUSINESS_ROLE=1`、`TECH_COMBO_REPAIR_ACCESS=1` | `bash scripts/verify-3678.sh r1` → `docs/evidence/3678/R1-backend-tech-combo.txt` |
| R2 PC 编辑页回归（前端不改）：维修师归属只读「直属商户（维修师傅）」且不渲染归属网点控件；角色固定维修师傅 + 兼任角色（商户直属员工/商户管理员互斥）；payload 三态始终保留 `repair_technician`、清空正确、非技师旧行为不变、兼二者被拒；ESLint 无 undef | `frontend-pc/src/utils/staffForm.js`、`frontend-pc/src/pages/StaffEdit.jsx`、`frontend-pc/tests/staffEditTechnician-3678.test.mjs` | `bash scripts/verify-3678.sh r2`（Node 22 `node --test --test-reporter=tap tests/staffEditTechnician-3678.test.mjs` + Vite SSR 真实 `renderToStaticMarkup` + ESLint JSON） | 维修师 fixture（legacy `site_id` 仍不显示网点选择）、组合 fixture、非技师 fixture；payload 三态（staff 组合/admin 组合/清空兼任）；互斥校验负例 | PC 浏览器/Node SSR（Vite SSR render + node:test） | HTML 含 `直属商户（维修师傅）`、`兼任角色`、`维修师傅` 且不含 `归属网点`/`请选择归属网点`；`roles` 始终含 `repair_technician`；`PC_TEST_EXIT=0`、`PC_ESLINT_EXIT=0`、`PC_ESLINT_UNDEF=0`、`PC_TECH_AFFILIATION_READONLY=1`、`PC_TECH_NO_SITE_SELECT=1`、`PC_TECH_SECONDARY_UI=1`、`PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1`、`PC_TECH_PAYLOAD_SWITCH_ADMIN=1`、`PC_TECH_PAYLOAD_CLEAR=1`、`PC_TECH_BOTH_REJECTED=1`、`PC_TECH_NON_TECH_UNCHANGED=1` | `bash scripts/verify-3678.sh r2` → `docs/evidence/3678/R2-pc-staff-edit-render.txt` |
| R3 回归与构建：后端编译 + 既有 `PUT /api/users/:id` 角色测试（#2375/#2816）与 `TestWxIdentityMergeBadges3243` 通过；PC 既有 `staffForm`/`staffOrgNickname` 测试通过 + fresh `npm run build` 成功 | `backend/handlers/user_staff.go`、`backend/handlers/wx_identity_display.go`、`frontend-pc/src/utils/staffForm.js`、`frontend-pc/src/pages/StaffEdit.jsx` | `bash scripts/verify-3678.sh r3`（`cd backend && go build ./...` + `cd backend && go test ./handlers -run '^TestUpdateUser|^TestWxIdentityMergeBadges3243$' -count=1`；Node 22 `node --test tests/staffForm.test.mjs tests/staffOrgNickname-3301.test.mjs`；`cd frontend-pc && npm run build`） | fix commit 后干净工作树；Node 22；前端依赖可用；PostgreSQL 测试库 | Go 后端 + PC 构建产物 | `BACKEND_BUILD_EXIT=0`、`BACKEND_REGRESSION_EXIT=0`、`PC_EXISTING_TESTS_EXIT=0`、`PC_BUILD_EXIT=0`；任一步非 0 即 FAIL | `bash scripts/verify-3678.sh r3` → `docs/evidence/3678/R3-build-regression.txt` |
| R4 核心文档同步（先文档后代码）：`docs/spec/api/api.md` §10.18.6.2 更新 `roles` 关系角色映射（`ADMIN`/保持 `OWNER`/降级拒绝）/失败 502 零写/漂移自愈、`GET /api/auth/wx-accounts` D4 更新；`docs/spec/ui/ui.md` §2.24 D4 更新；`docs/spec/permissions.md` 兼任口径更新；端点登记 `UNKNOWN=0` | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md` | `bash scripts/verify-3678.sh r4`（静态 `grep -q` 断言 + `bash scripts/api-endpoint-check.sh --check docs/evidence/3678/plan.md`） | fix commit 后文档工作树 | 文档（仓库文本） | API 文档含 `10.18.6.2`、`roles`、`repair_technician`、`merchant_staff`、`merchant_admin`、`不能同时兼任`、`维修师傅为商户级角色`、`未保存任何更改`、`保持 OWNER`；UI 文档含 `直属商户（维修师傅）`、`兼任角色`、`商户直属员工`、`商户管理员`、`#2580`、`不追加`；permissions 含兼任互斥、`ADMIN` 映射与单 OWNER 口径；`API_DOC_ANCHOR=1`、`UI_DOC_ANCHOR=1`、`PERM_DOC_ANCHOR=1`、`ENDPOINT_UNKNOWN=0`、`DOCS_CHECK_EXIT=0` | `bash scripts/verify-3678.sh r4` → `docs/evidence/3678/R4-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端真实 PG 定向测试 + 严格单 OWNER fake IAM（写入/终态/失败注入）+ 负例 token |
| R2 | render | Vite SSR 真实 `renderToStaticMarkup` 断言控件/文案 + node:test 纯函数/payload + ESLint |
| R3 | command | 后端编译/定向回归 + PC 既有测试 + fresh `npm run build` |
| R4 | command | 核心文档静态契约断言 + 端点登记检查 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 商户级技师（`role=repair_technician`、`roles=["repair_technician"]`、`iam_sub`、active `technician_profiles`）；fake IAM 同 org 预置另一 OWNER；严格单 OWNER fake（第二 OWNER→409、OWNER 降级→400、写计数、`failNextAssign` 注入）；请求：staff 组合 → admin 组合 → 清空 → 半同步自愈 → OWNER 目标保持/降级 → IAM 失败注入 → 互斥/site 角色/非技师/网点域/单值 `role=merchant_admin`；徽标/业务角色/repair_access actor `Role:"ADMIN"`/`"STAFF"` | `PUT /api/users/:id`（`UserStaffHandler.UpdateUser`）；徽标经 `loginContextsPayload3565`；业务角色经 `middleware.GetBusinessRole`；维修域经 `resolveRepairCallerScope`/`repairAccessPayload`；runner `bash scripts/verify-3678.sh r1` | `docs/evidence/3678/R1-backend-tech-combo.txt`（provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `TECH_COMBO_STAFF_SET=1` `TECH_COMBO_ADMIN_SWITCH=1` `TECH_COMBO_ADMIN_RELATION_ADMIN=1` `TECH_COMBO_NO_SECOND_OWNER=1` `TECH_COMBO_CLEAR=1` `TECH_COMBO_SELF_HEAL=1` `TECH_COMBO_OWNER_PRESERVED=1` `TECH_COMBO_OWNER_DEMOTE_REJECTED=1` `TECH_COMBO_IAM_FAIL_ATOMIC=1` `TECH_COMBO_BOTH_REJECTED=1` `TECH_COMBO_SITE_ROLE_REJECTED=1` `TECH_COMBO_NON_TECH_REJECTED=1` `TECH_COMBO_SITE_DOMAIN_REJECTED=1` `TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1` `TECH_COMBO_ROLE_STILL_FORBIDDEN=1` `TECH_COMBO_LOCAL_MIRROR=1` `TECH_COMBO_LOGIN_BADGE=1` `TECH_COMBO_BUSINESS_ROLE=1` `TECH_COMBO_REPAIR_ACCESS=1` | admin 组合仍写 IAM `OWNER` 或触发第二 OWNER；既有 OWNER 行被改；owner 降级请求返回 200/写本地；IAM 失败仍 200+`role_errors` 或写本地/不审计；清空后审计/IAM 残留旧兼任；互斥/site 角色/非技师/网点域被接受或有 IAM 写；单值 `role=merchant_admin` 返回 200；`role_badges` 含「网点管理员」或缺「维修师傅/商户管理员」；业务角色非 `merchant_admin`；`repair_access` 缺组合 scope；任一 token 非期望值 |
| R2 | 维修师 fixture（`roles:['repair_technician'], is_technician:true, site_id:'site-legacy'`）、组合 fixture（`roles:['repair_technician','merchant_admin']`）、非技师 fixture（`roles:['merchant_staff'], is_direct_staff:true`）；Vite SSR `MemoryRouter` state.user；payload 三态与互斥输入；Naive 旧 payload 负例 | 真实 `StaffEdit`（`ssrLoadModule('/src/pages/StaffEdit.jsx')` + `renderToStaticMarkup`）与 `staffForm.js` 纯函数；runner `bash scripts/verify-3678.sh r2` | `docs/evidence/3678/R2-pc-staff-edit-render.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_TEST_EXIT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_TECH_AFFILIATION_READONLY=1` `PC_TECH_NO_SITE_SELECT=1` `PC_TECH_SECONDARY_UI=1` `PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1` `PC_TECH_PAYLOAD_SWITCH_ADMIN=1` `PC_TECH_PAYLOAD_CLEAR=1` `PC_TECH_BOTH_REJECTED=1` `PC_TECH_NON_TECH_UNCHANGED=1` | 维修师 HTML 出现「归属网点」/`请选择归属网点`/site Select；无只读「直属商户（维修师傅）」；无「兼任角色」；payload 只发 `role` 不含 `roles` 或缺少 `repair_technician`；兼二者被允许；非技师 payload 回归；ESLint `no-undef>0`；React 渲染抛错导致 node 非 0 |
| R3 | fix commit 后工作树；既有 `TestUpdateUser*` 与 `TestWxIdentityMergeBadges3243`、PC `staffForm.test.js`/`staffOrgNickname-3301.test.mjs`；Node 22；PG 测试库；PC 构建依赖 | `bash scripts/verify-3678.sh r3`（后端 build + 定向 `-run '^TestUpdateUser\|^TestWxIdentityMergeBadges3243$'`；PC node:test 既有两文件 + `npm run build`） | `docs/evidence/3678/R3-build-regression.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `PC_BUILD_EXIT=0` | 后端编译/既有角色或徽标测试失败；PC 既有测试或 fresh build 失败；provenance `dirty=true` 或 commit 非最新 fix commit |
| R4 | 已更新的 `docs/spec/api/api.md`（§10.18.6.2 + wx-accounts D4）、`docs/spec/ui/ui.md`（§2.24 D4）、`docs/spec/permissions.md`（兼任口径）；`docs/evidence/3678/plan.md` | `bash scripts/verify-3678.sh r4`（grep 静态断言 + `scripts/api-endpoint-check.sh --check`） | `docs/evidence/3678/R4-docs-sync.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`API_DOC_ANCHOR=1` `UI_DOC_ANCHOR=1` `PERM_DOC_ANCHOR=1` `ENDPOINT_UNKNOWN=0` `DOCS_CHECK_EXIT=0` | 任一核心文档锚点缺失；文档仍写 admin 组合 → `OWNER` 或 `role_errors` 非阻断；缺少 `ADMIN` 映射/单 OWNER/不追加 `site_admin` 口径；出现未知端点（`UNKNOWN>0`）；`RESULT: FAIL` |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3678/R1-backend-tech-combo.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3678/R2-pc-staff-edit-render.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3678/R3-build-regression.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3678/R4-docs-sync.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：Issue #3678 正文与 Owner 2026-12-24 预生产复测评论 #8/#9（`repair_technician + merchant_admin` 保存被 IAM 409 拒绝、本地已写但 `role_errors` 警告、需合法关系角色表达、无半同步、清理测试遗留基线）；代码基线 `origin/develop` `31db6c676`（含 Rev1 `92baed78`）；IAM 权威 = beaconiam `internal/handler/org_handler.go`（`UpdateUserRoleInOrg` / `authorizeOwnerGrant` / `authorizeOwnerRemoval`：单 OWNER、OWNER 仅 transfer-ownership）与 `internal/handler/permission_handler.go`（`AssignRoles` 合并语义 / `RemoveRole`）；tuneloop 既有同源决策 = `#2546 D2`（`merchantMemberIAMRole`: merchant_admin → IAM ADMIN）、`#2687`（商户级 ADMIN → business role merchant_admin）、`#3258`（功能角色唯一写入口）、`#3656 Rev3`（组合身份维修域）。
- **差异核对**：本计划引用的端点均已注册——`PUT /api/users/:id`（`backend/main.go:550`）、`GET /api/admin/staff/:id`（`:549`）、`GET /api/auth/wx-accounts`（`:190`）、`GET /api/auth/login-contexts`（`:762`）、`GET /api/site-members/me`（`:879`）；`bash scripts/api-endpoint-check.sh --extract` 可复现；本修订不新增/改写路由。
- **三层契约核对**：
  - Contract C（前端提交 ≡ API 入口）：`StaffEdit.jsx` 提交 `roles: string[]`（与单值 `role` 互斥），对应 `UpdateUser` 请求结构 `Roles []string`；既有前端不改。
  - Contract B（响应 ≡ 消费者）：`PUT /api/users/:id` 成功仍 `{code:20000,data:{id, role?, deferred_roles?}}`；`roles` 通道失败改为非 2xx（`502 50200` 固定中文 `message`，PC `apiError.js` 透传），前端 `catch` 显示明确错误；单值路径 `role_errors` 保留。
  - Contract A（写格式 ≡ 读侧）：`users.role`/`users.roles` 仍经 `DeriveRoles` + `setUserRolesMirror` 写 jsonb；读侧 `GET /api/admin/staff/:id` `resolveStaffRoleSet` 消费镜像；`role_badges` 由 `wx_identity_display.go` 唯一产出；`repair_access` 读 JWT 关系角色 + `fn_roles`。无 schema/migration 变更。
  - Contract D（外部 API 请求体 ≡ beaconiam handler）：复用 `services.UpdateUserRoleInOrgWithToken`（body `{role}`，值仅 `OWNER/ADMIN/STAFF/member`）、`services.AssignFunctionalRolesWithToken`（body `{role_ids, org_id}`）、`services.RemoveFunctionalRoleWithToken`（`DELETE .../roles/{code}?org_id=`）；不新增自拼 IAM payload。`GetUserRelations` 复用 beaconiam 用户关系读接口（`users/{id}`，`organizations[]` 含 `role` + `functional_roles`）；beaconiam 单 OWNER 规则与测试 fake 对齐。
- **损坏/非法输入拒绝**：`roles` 非 string[]/空/缺 `repair_technician`/含 `site_*` 或未知码/两个兼任码并存/非技师目标/网点域目标/`role`+`roles` 并存/`roles`+`site_id` 并存 → 400 `40002`（零写）；负责人降级 → 400 `40002` 固定中文（零写）；单值 `role=merchant_admin` → 403 `40301`（零 IAM 写）；IAM 读/写失败 → 502 `50200` 固定中文（零本地写/审计、补偿 IAM，单值路径不受影响）。
- **工具预检与盲区**：
  - `select-checks.sh` 已输出模块列表（见头部）；未选模块按 `SKIP:CHECK_NOT_SELECTED` 处理，不打开。
  - fake IAM 验证调用形状（关系角色、assign 合并、逐码 remove、严格单 OWNER 409/降级 400、失败注入与快照恢复）与终态；不证明真实 beaconiam 授权细节（真实互操作由既有 IAM 集成测试/预生产复测承担）；fake 不校验操作者 token 权限（production operator ADMIN 的 `UpdateUserRoleInOrg`/`AssignRoles`/`RemoveRole` 授权按 beaconiam 代码核对：同级 ADMIN 可写，不修改 OWNER 角色）。
  - 真实修复/回归需重登录或切换上下文获取新 JWT 才能看到 `sys_perm`/`cus_perm`/`role` 变化（IAM 签发现状，非本单改动）；R1 用新 actor 夹具模拟新 JWT。
  - 静态 grep 仅验文档锚点，不替代运行证据（R1/R2/R3 各有独立运行 token）；`BLOG_RECENT_UNAVAILABLE`：`docs/blog.recent.md` 缺失，不阻塞（未读全量 blog）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 | Architect | `target_semantics` = Issue #3678 + Owner 2026-12-24 复测期望（单 OWNER 约束下 `merchant_admin` 兼任合法关系角色/无半同步/徽标业务角色一致）；`historical_baseline` = Rev1（`92baed78`）的 `OWNER` 映射、`role_errors` 非阻断与旧 fake 不变量 | 已锁定，无 RISK |
| D2 API 形态与关系角色映射 | Architect / Backend | 复用 `PUT /api/users/:id` 可选 `roles []string`；`merchant_admin` 组合 → IAM `ADMIN`（目标已 OWNER 保持 OWNER）；staff/纯技师 → `STAFF`；负责人降级且本地变更 → 400 `40002` 固定中文，本地未变 no-op；`roles` 通道 IAM 失败 → 502 `50200` 固定中文「角色权限同步失败，未保存任何更改，请稍后重试」、零本地写/审计、尽力回滚 IAM 快照；单值 `role` 路径与 `#2375 D3` 不变；不新增路由/迁移 | 已锁定；实现若发现无法与既有 `UpdateUser` 单值分支隔离，回 Architect 不自行改合同 |
| D3 回收与自愈边界 | Architect / Backend | 仅回收 `merchant_staff`/`merchant_admin` 及漂移检查；永不回收 `repair_technician`/`site_*`/平台码；漂移判定 `localChanged || iamDrifted`；本地未变且 IAM 读失败仅 WARN no-op（不阻断仅改资料） | 已锁定；发现同族影响面先记录 Follow-up 不静默扩张 |
| D4 未知标签 | Architect | `WARN:CHECK_UNKNOWN_TAG frontend`/`backend` 为宽泛标签（非任务特征），不强求额外检查模块 | 记录于此，不静默忽略 |
| D5 未选检查模块 | Architect | `SKIP:CHECK_NOT_SELECTED`：`frontend-diag`（前端不改、根因已定性）、`enum-validation`（不新增枚举/列）、`migration-audit`/`db-migration-check`（无 schema/migration 改动）、`frontend-ui-interaction-check`（PC-only，R2 SSR render 覆盖）、`silent-error-check`/`external-api-check` 未选中（Contract D/失败显式语义由 R1 + Input Truth 覆盖）；其它未选模块一律不打开 | 未选模块不扩展范围 |
| D6 徽标归一范围 | Architect | 仅修正 tuneloop 侧 `wx_identity_display.go` 的 `ADMIN + functional_roles[merchant_admin]` 消歧；不改 `beaconiam` 仓与 `frontend-mobile`（PC IAM 选择组织页副标题 `role_label` 与移动端 fallback 属另立范围，如 Owner 复测仍见误显另开 beaconiam Issue） | 已锁定；不静默扩张跨仓改动 |
| D7 文档同步顺序 | Architect | `[Core Update Required]`：先更新 `docs/spec/api/api.md`（§10.18.6.2 + wx-accounts D4）、`docs/spec/ui/ui.md`（§2.24 D4）、`docs/spec/permissions.md`，再改实现与测试（R4 验证锚点） | 未先改文档不得 ready |
| D8 预生产复测基线 | Owner / Ops | 预生产测试账号（`魏恺远`）当前 `users.roles=["repair_technician","merchant_staff"]`；Owner 复测前重置为纯 `repair_technician` 基线（AI 不写预生产 DB）；部署本次修复后按步骤 2/3/4 重新保存验证 | 未重置不影响代码/测试验收；验收结论需记录复测结果 |
| D9 权限生效时机 | Architect | JWT 的 `role`/`sys_perm`/`cus_perm` 由 IAM 登录/切换上下文签发；保存后需重新登录或切换登录上下文才反映新组合（现有 IAM 行为，不改） | 记录于验证说明，不视作缺陷 |

## Out of Scope

- `#2580` 通用多角色多选（`site_members.roles` 站点成员角色多选/成员关系编辑）不在此单实现；保留文档既有指向说明。
- 非维修师的编辑页（网点员工/直属员工/平台角色）角色字段保持既有单值语义，不新增多选/兼任 UI。
- 不新增数据库迁移/模型字段/新 API 路由；不改 `site_members`/`merchant_members` 行结构与既有直邀流程；不改 beaconiam 服务端。
- 不修改权限模板/cus_perm 位图（遵循 #3656 Owner 口径「无权限模板位变更」）；不改登录上下文选择接口/JWT 签发实现。
- 不修改 `frontend-pc` 业务代码（Rev1 已满足 UI 口径；本修订只改后端/文档/测试/证据 runner）与 `frontend-mobile`；不改 `docs/topics/iam/iam.md`（外部 symlink）。
- 不处理预生产/生产 DB 数据修正（Owner 测试账号基线重置由 Owner 执行，见 D8）；不改 `beaconiam` 选择组织页 `role_label`（见 D6）。
- 不处理网点域技师/归属缺失存量脏数据修正（#2849/#3656 Ops Follow-up 范围）。

### Workload

- Size: M
- Basis: 3 个实现文件（`backend/handlers/user_staff.go`、`backend/handlers/wx_identity_display.go` + 回归涉及的既有前端组件不改）+ 1 个测试文件扩展 + 1 个 verify runner 更新 + 3 个核心文档 + 4 条证据行；无 migration、无外部依赖、无新路由
- Confidence: high

### Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/user_staff_technician_combo_3678_test.go`
- `backend/handlers/wx_identity_display.go`
- `frontend-pc/src/utils/staffForm.js`
- `frontend-pc/src/pages/StaffEdit.jsx`
- `frontend-pc/tests/staffEditTechnician-3678.test.mjs`
- `scripts/verify-3678.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/permissions.md`
- `docs/evidence/3678/plan.md`
- `docs/evidence/3678/evidence.json`
- `docs/evidence/3678/pre-ready-3678.json`
- `docs/evidence/3678/R1-backend-tech-combo.txt`
- `docs/evidence/3678/R2-pc-staff-edit-render.txt`
- `docs/evidence/3678/R3-build-regression.txt`
- `docs/evidence/3678/R4-docs-sync.txt`

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | bash scripts/verify-3678.sh r1 | `docs/evidence/3678/R1-backend-tech-combo.txt` | exit 0；`BACKEND_BUILD_EXIT=0`；`BACKEND_TESTS_EXIT=0`；`TECH_COMBO_STAFF_SET=1`；`TECH_COMBO_ADMIN_SWITCH=1`；`TECH_COMBO_ADMIN_RELATION_ADMIN=1`；`TECH_COMBO_NO_SECOND_OWNER=1`；`TECH_COMBO_CLEAR=1`；`TECH_COMBO_SELF_HEAL=1`；`TECH_COMBO_OWNER_PRESERVED=1`；`TECH_COMBO_OWNER_DEMOTE_REJECTED=1`；`TECH_COMBO_IAM_FAIL_ATOMIC=1`；`TECH_COMBO_BOTH_REJECTED=1`；`TECH_COMBO_SITE_ROLE_REJECTED=1`；`TECH_COMBO_NON_TECH_REJECTED=1`；`TECH_COMBO_SITE_DOMAIN_REJECTED=1`；`TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1`；`TECH_COMBO_ROLE_STILL_FORBIDDEN=1`；`TECH_COMBO_LOCAL_MIRROR=1`；`TECH_COMBO_LOGIN_BADGE=1`；`TECH_COMBO_BUSINESS_ROLE=1`；`TECH_COMBO_REPAIR_ACCESS=1`；末行 `RESULT: PASS` | 全部 token 均为 1（build/tests 为 0）且 `RESULT: PASS` | admin 组合写 IAM `OWNER` 或触发第二 OWNER、既有 OWNER 被改、owner 降级返回 200/写本地、IAM 失败仍 200+`role_errors`/写本地、清空后审计/IAM 残留旧兼任、互斥/site 角色/非技师/网点域被接受或有 IAM 写、单值 `role=merchant_admin` 非 403、`role_badges` 含「网点管理员」或业务角色非 `merchant_admin` 或 `repair_access` 缺组合 scope、任一 token 非期望值或构建/测试非 0 → FAIL | dev |
| R2 | bash scripts/verify-3678.sh r2 | `docs/evidence/3678/R2-pc-staff-edit-render.txt` | exit 0；`PC_TEST_EXIT=0`；`PC_ESLINT_EXIT=0`；`PC_ESLINT_UNDEF=0`；`PC_TECH_AFFILIATION_READONLY=1`；`PC_TECH_NO_SITE_SELECT=1`；`PC_TECH_SECONDARY_UI=1`；`PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1`；`PC_TECH_PAYLOAD_SWITCH_ADMIN=1`；`PC_TECH_PAYLOAD_CLEAR=1`；`PC_TECH_BOTH_REJECTED=1`；`PC_TECH_NON_TECH_UNCHANGED=1`；末行 `RESULT: PASS` | 上述全部 token 满足（exit/undef 为 0，其余为 1）且 `RESULT: PASS` | 维修师 SSR render 出现归属网点控件、无只读「直属商户（维修师傅）」、无兼任角色 UI、payload 缺 `repair_technician`、兼二者被接受、非技师 payload 变化、ESLint no-undef>0、node 非 0 → FAIL | dev |
| R3 | bash scripts/verify-3678.sh r3 | `docs/evidence/3678/R3-build-regression.txt` | exit 0；`BACKEND_BUILD_EXIT=0`；`BACKEND_REGRESSION_EXIT=0`；`PC_EXISTING_TESTS_EXIT=0`；`PC_BUILD_EXIT=0`；末行 `RESULT: PASS` | 全部 exit token 为 0 且 `RESULT: PASS` | 后端编译失败、既有角色/更新测试或 `TestWxIdentityMergeBadges3243` 失败、PC 既有测试失败、PC fresh build 失败或 provenance dirty=true → FAIL | dev |
| R4 | bash scripts/verify-3678.sh r4 | `docs/evidence/3678/R4-docs-sync.txt` | exit 0；`API_DOC_ANCHOR=1`；`UI_DOC_ANCHOR=1`；`PERM_DOC_ANCHOR=1`；`ENDPOINT_UNKNOWN=0`；`DOCS_CHECK_EXIT=0`；末行 `RESULT: PASS` | 全部 anchor 为 1、UNKNOWN 为 0、DOCS_CHECK_EXIT 为 0 且 `RESULT: PASS` | 任一核心文档锚点缺失、文档仍写 admin 组合→`OWNER` 或 `role_errors` 非阻断、缺少 `ADMIN`/单 OWNER/不追加 `site_admin` 口径、端点检查 UNKNOWN>0 → FAIL | dev |

*Model: DeepSeek V4.1 Flash 1214*

