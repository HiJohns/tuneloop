## Accepted Plan (Rev 1)

Issue: #3678 — [Bug][PC] 人员管理编辑维修师：归属网点可选；角色单选切换丢失维修师身份，无法配置「维修师+直属员工/管理员」组合
Checks-Index: v1

Tags: bug, code:go, code:js, ui, frontend, backend, api-contract, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,ui,frontend,backend,api-contract" --files "frontend-pc/src/utils/staffForm.js,frontend-pc/src/pages/StaffEdit.jsx,frontend-pc/tests/staffEditTechnician-3678.test.mjs,backend/handlers/user_staff.go,backend/handlers/user_staff_technician_combo_3678_test.go,scripts/verify-3678.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/permissions.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG frontend` / `WARN:CHECK_UNKNOWN_TAG backend`（宽泛标签非任务特征，登记于 Decision Lock D4）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED ...`（核心文档核对、端点登记、变更字段契约由本文与 R1–R4 证据覆盖）。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`；未运行 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`，未创建 worktree。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md` §10.18.6（`PUT /api/users/:id` 角色单值、§10.18.6.1 org_nickname）、`docs/spec/ui/ui.md`「人员管理三视图 / #2462 角色列与编辑页预填口径」、`docs/spec/permissions.md`（功能角色多值 / `#3656 Rev3` 当前登录组织上下文）。现状文档与 Issue 期望冲突：文档写编辑页主角色由单值 Select 编辑（多选归 `#2580`），API 只接受单值 `role` 白名单且不含 `merchant_admin`，UI 未定义维修师兼任组合与归属只读口径。Issue 正文无 `## Core Update` / `## 核心修改`，按 `[Core Update Required]` 处理：先更新核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`），再实现代码；`docs/topics/iam/iam.md` 为外部 symlink 不改；`README.md` 无相关描述；`docs/cases/h5-weapp-differences.md` 不涉及 H5/weapp（PC-only）。

## 0. 现状与根因（只读核对，baseline `origin/develop` `6bd782e16`）

| # | 事实（可复现） | 位置 | 说明 |
|---|----------------|------|------|
| F1 | 编辑页字段模式：`resolveStaffFormMode` 对 `is_technician` / `roles` 含 `repair_technician` 返回 `technician`；但 `staffFormRules` 仅 `mode === 'direct'` 设 `showMerchantReadonly: true`，`technician` 的 `showMerchantReadonly=false`、`showSite=false` → `StaffEdit` 走 else 分支渲染「归属网点」必填下拉 | `frontend-pc/src/utils/staffForm.js:31-45`；`frontend-pc/src/pages/StaffEdit.jsx:199-215` | Issue 现象 1：维修师编辑页出现归属网点可选控件；选网点会触发后端 `PUT /api/users/:id` 的 `site_id` 迁移并因 #2849 网点域守卫报错或误绑（`performSiteTransfer` 派生行也会拒绝技师落网点域） |
| F2 | 编辑页角色是单值 `<Select allowClear>`，4 个选项 `site_admin / site_member / merchant_staff / repair_technician`，表单初值 = `resolveInitialRole(editingUser)`（单值主角色）；提交 body 只有 `role` 单值 | `frontend-pc/src/pages/StaffEdit.jsx:71-82,217-228` | Issue 现象 2：无法表达「维修师 + 直属员工/管理员」；选「商户直属员工」会提交 `role=merchant_staff`，选择框不再显示维修师，且 UI 没有 `merchant_admin` 选项 |
| F3 | `PUT /api/users/:id` 请求体只有 `Role string`（无集合/兼任字段）；角色白名单 `{site_member, site_admin, merchant_staff, repair_technician}`，`merchant_admin` 被 40301 拒绝（#2375）；`roleChanged` 以 `newRole != existingUser.Role` 判定，本地镜像按「既有镜像 ∪ 新角色」并集（#2703），IAM 调 `UpdateUserRoleInOrgWithToken` + `AssignRoleTemplateToUserWithToken(newRole)`（ADD-only） | `backend/handlers/user_staff.go:1610-1616,1708-1716,1838-1895` | 无法把兼任从 `merchant_staff` 切换为 `merchant_admin`（403）；无法显式移除旧兼任角色（只能并集，可能出现 staff+admin 同时存在）；从组合切回纯维修师时若 primary 已是 `repair_technician` 则 `roleChanged=false` 形成 no-op |
| F4 | 本机角色仓库权威：IAM `user_org_relations.functional_roles[]`（可多个）是能力权威；`users.role` = `services.DeriveRoles` 派生主角色，`users.roles` = 多值镜像（`users.roles` 非空即权威）；`repair_technician` 是商户级功能角色，`merchant_admin > site_admin > repair_technician > merchant_staff > site_member` | `docs/spec/permissions.md:42`；`backend/services/role_derive.go:12-35,126-200`；`backend/services/technician_scope.go:13-45` | 组合身份本就被数据模型支持：`repair_technician + merchant_staff` 或 `repair_technician + merchant_admin` 均能经 `DeriveRoles` 与 `IsMerchantLevelTechnician` 识别；缺的是写入路径与编辑 UI |
| F5 | IAM 功能角色写入口已有唯一实现：`services.AssignFunctionalRolesWithToken`（合并语义）、`services.RemoveFunctionalRoleWithToken`（逐码回收，幂等 404 成功）；`services.ToIAMRole(merchant_admin)=OWNER`、`ToIAMRole(repair_technician/merchant_staff)=STAFF`；`ResolveIAMRelationRole` fail-closed 只认 OWNER/ADMIN/STAFF/member | `backend/services/functional_roles.go:58-118,189-236`；`backend/services/role_templates.go:149-200` | 后端可复用这两条唯一入口完成「保存组合 + 切换时回收旧兼任」，不得在 handler 自拼 IAM payload |
| F6 | 读侧：`GET /api/admin/staff/:id` 返回 `roles` = `resolveStaffRoleSet(user.Roles, ...)`（镜像非空即权威）与 `role` 单值主角色；`is_technician` 按 `technician_profiles` 行数 > 0；`merchant_role` 来自 `merchant_members`（纯技师无行时为空） | `backend/handlers/user_staff.go:1433-1500,1533-1565` | 保存组合后 `GET /api/admin/staff/:id` 的 `roles` 直接返回组合；编辑页只读归属不能依赖 `merchant_role` 字段，必须按 `technician` 模式显示固定文案 |
| F7 | 组合身份的能力消费：`GET /api/site-members/me` 的 `repair_access` 由 `resolveRepairCallerScope` 按**当前登录组织** relation role + `fn_roles` 判定（商户上下文组合身份 → tabs `["service","warranty"]`、work_scopes `["all","mine","unassigned"]`、service_scopes `["all","mine"]`、can_claim=true）；登录上下文徽标由 `wxIdentityRoleBadges(normalizeWxIdentityRoleCodes(role, functional_roles))` 派生（固定展示序 `维修师傅 → 商户管理员 → 商户员工`） | `backend/handlers/repair_visibility.go:160-330`；`backend/handlers/wx_identity_display.go:36-45,284-335`；`backend/handlers/auth_login_contexts_3565.go:24-46`；`backend/handlers/repair_visibility_3656_test.go:282,414,426` | 只要 IAM `functional_roles` 保持组合（且 relation role 与主角色一致：admin 组合=OWNER，staff/纯技师=STAFF），登录徽标与 `repair_access` 自动反映组合；本单需在保存后对本链路补可机判证据 |
| F8 | 既有测试/文档约束：`PUT /api/users/:id` 提交 `role=merchant_admin` 必须仍 403 且零 IAM 调用（`TestUpdateUserRoleForbidden_2375`）；`role=repair_technician -> STAFF` 关系角色（#3257）；`staffFormRules('direct')` deepEqual 断言；`technician` 仍隐藏职位（`showPosition=false`）；网点域写入技师必须 400 + `SiteScopeTechnicianMessage` 且零 IAM/本地写入（#2849） | `backend/handlers/user_role_assign_2375_test.go:131-200,283-302`；`frontend-pc/src/utils/staffForm.test.js:13-42`；`backend/handlers/user_staff.go:1718-1751` | 新增 `roles` 兼任字段必须保持以上既有断言不翻转：单值 `role=merchant_admin` 仍拒；只在「目标为既有维修师 + `roles` 显式集合」通道内允许 `merchant_admin` 兼任，并在任何写入前完成全部校验 |

## 1. 实现设计（实现前锁定）

### 1.1 后端：`PUT /api/users/:id` 支持维修师兼任角色集合（`backend/handlers/user_staff.go`）

请求体新增可选字段（与既有 `role` 互斥）：

```go
Role  string   `json:"role"`  // 既有：单值角色（非技师编辑页 / 旧客户端保持）
Roles []string `json:"roles"` // #3678：维修师兼任完整集合（nil=未提交；[]=显式空集合→非法）
```

**校验（全部在任何 IAM 调用 / DB 写入之前，失败 400 + `code=40002`，零写入）**：

- `role` 与 `roles` 同时提交（`newRole != "" && req.Roles != nil`）→ 400 `40001` 或 `40002`「role 与 roles 不能同时提交」（计划锁定 `40002`）。
- `roles != nil` 时：
  - `req.SiteID != nil` → 400 `40002`「维修师兼任角色不支持同时修改归属网点」（前端对 technician 固定不提交 `site_id`；API 也不允许旁路迁移）。
  - 归一化（trim + 小写 + 去重保序），必须恰好构成以下三选一：
    - `["repair_technician"]`
    - `["repair_technician", "merchant_staff"]`
    - `["repair_technician", "merchant_admin"]`
  - 具体拒绝规则：
    - 空集合或缺少 `repair_technician` → 400 `40002`「维修师角色集合必须包含 repair_technician」；
    - 含 `merchant_staff` 且含 `merchant_admin` → 400 `40002`「商户直属员工与商户管理员不能同时兼任」；
    - 含 `site_admin` / `site_member` 或任何其它码 → 400 `40002`「只允许维修师兼任商户直属员工或商户管理员」；
    - 目标不是既有技师（`services.ContainsTechnicianRole(existingUser.Role, existingUser.Roles)` 为 false **且** 无该用户/本租户的 `technician_profiles` 行）→ 400 `40002`「仅维修师傅支持配置兼任角色」；
    - 目标组织为网点域（`effectiveOrgID` → `services.IsSiteDomainOrg(db, orgID)` 为 true）→ 400 `40002` + `services.SiteScopeTechnicianMessage`（复用 #2849 唯一谓词/文案，零 IAM）。
  - 校验 helper 放 `user_staff.go` 纯函数 `normalizeTechnicianComboRoles(roles []string) (desired []string, errMsg string)`（可单测，无 IO）；角色字面量使用 `services.Role*` 常量。
- 既有单值 `role` 路径完全保持：`allowed` 白名单仍不含 `merchant_admin`（40301）；#2849 网点域守卫保持；#2375 `role=repair_technician -> STAFF` 保持。

**写入（`roles` 路径，`rolesChanged = !sameRoleSet(currentKnown, desired)`）**：

- `currentKnown := services.FilterKnownRoleCodes(appendUniqueRoles(existingUser.Roles, existingUser.Role))`（本地镜像现状；`desired` 已是规范码集合）。
- 当 `rolesChanged`：
  - `mirror := services.DeriveRoles(services.OrgLevelMerchant, "", desired)`；`updates["role"] = mirror.Primary`；`setUserRolesMirror(updates, mirror.All)`（唯一派生/序列化入口，禁止手拼 jsonb）。预期：staff 组合 primary=`repair_technician`、admin 组合 primary=`merchant_admin`、纯技师 primary=`repair_technician`。
  - IAM 同步（`existingUser.IAMSub != ""`）：
    1. `orgID := effectiveOrgID(db, ctx, existingUser)`；错误/空串 → 进 `roleErrors`（#2375 D3 非阻断口径，与既有单值路径一致），不发 IAM。
    2. `pendingActivationGuard` 命中 → `deferredRoles` 中按 desired 每个码写 `deferredRoleEntry(userID, code)`（`reason=pending_activation`），不调 IAM、不写 `roleErrors`。
    3. 正常：`token := services.ExtractUserToken(c)`；`iamClient := services.NewIAMClient()`：
       - 关系角色：`iamClient.UpdateUserRoleInOrgWithToken(token, orgID, sub, services.ToIAMRole(mirror.Primary))`（admin 组合→`OWNER`；staff 组合/纯技师→`STAFF`）；错误进 `roleErrors`。
       - 追加/保留功能角色：`services.AssignFunctionalRolesWithToken(token, sub, orgID, desired)`（beaconiam AssignRoles 合并语义，必含 `repair_technician`）——这保证切换兼任时 `repair_technician` 永不被覆盖；错误进 `roleErrors`。
       - 回收旧兼任：遍历 `currentKnown`，对 `old ∈ {services.RoleMerchantStaff, services.RoleMerchantAdmin}` 且不在 desired 中 → `services.RemoveFunctionalRoleWithToken(token, sub, orgID, old)`（只回收这两个兼任码；**永不回收 `repair_technician`**，也不动 `site_*`/平台码）；错误进 `roleErrors`。顺序固定「先 assign desired、再 remove stale」，避免切换中途丢失目标组合；单条失败进入 `roleErrors`（响应 warning，与 #2375 既有语义一致）。
    4. 审计：`writeAuditLog(db, tenantID, actorID, "user.role_update", "user", userID, {"from": existingUser.Role, "to": mirror.Primary, "roles_from": currentKnown, "roles_to": mirror.All})`。
  - 该路径**不改** `site_members` / `merchant_members` 行（技师是商户级、无网点域；#3258 D-3 技师不写 `merchant_members`；本地角色缓存 = `users.role` / `users.roles` 镜像；组合身份可见性由 `technician_profiles` + `users.roles` + IAM fn 承担）。
- `rolesChanged == false` 时：沿用既有「角色未变化不写域记录、不调 IAM、无审计」语义，仅更新其余字段。
- 既有单值 `role` 分支保持原有基线并集/域表同步逻辑，仅把公共的 `roleChanged` 变量改名/隔离，确保不把 `roles` 路径的 `newRole=""` 传进 `mergeSiteMemberRoles` 或 `merchant_members.Update("role", "")`（防止写坏本地行）。

### 1.2 PC 前端：`staffForm.js` + `StaffEdit.jsx`

`frontend-pc/src/utils/staffForm.js`：

- `staffFormRules(mode)`：`showMerchantReadonly: mode === 'direct' || mode === 'technician'`；`showPosition: mode !== 'technician'`、`showSite/requireSite` 不改（technician 既无网点选择也不要求网点）。
- 新增纯函数（全可 `node --test` 直测，单值 `users.role` 仍不作为判据）：
  - `TECHNICIAN_SECONDARY_ROLES = ['merchant_staff', 'merchant_admin']`；
  - `resolveTechnicianSecondaryRole(user)`：读 `roleSet(user)`，含 `merchant_admin` → `'merchant_admin'`，否则含 `merchant_staff` → `'merchant_staff'`，否则 `''`；
  - `buildTechnicianRoles(secondaryRole)`：返回 `['repair_technician']` 或 `['repair_technician', secondaryRole]`（secondary 不在白名单则回落仅 `repair_technician`）；
  - `validateTechnicianRoles(roles)`：返回中文错误串或 `''`；规则与后端一致（必须含 `repair_technician`；仅允许 `merchant_staff`/`merchant_admin` 且二者互斥；禁止 site/未知码）；
  - `merchantAffiliationLabel(user, mode)`：`mode === 'technician'` → 固定 `'直属商户（维修师傅）'`；其它保持既有显示 `user.merchant_role ? `直属商户（${user.merchant_role}）` : '直属商户'`；
  - `buildStaffUpdatePayload(values, editingUser, formMode)`：
    - `technician`：删除 `role` / `secondary_role` / `site_id`，设置 `roles = buildTechnicianRoles(values.secondary_role)`（完整集合，始终含 `repair_technician`）；
    - 非 `technician`：删除 `roles` / `secondary_role`；沿用 `!editingUser.site_id || values.site_id === editingUser.site_id` 时删除 `site_id`（#2429 不误触发迁移语义不变）。

`frontend-pc/src/pages/StaffEdit.jsx`：

- 导入新 helper；字段初值 effect 按 `formMode` 设置 `role`（非技术）或 `secondary_role`（technician：`resolveTechnicianSecondaryRole(editingUser) || undefined`），technician 不设 `site_id`。
- 归属区：`rules.showMerchantReadonly` 为 true 时渲染只读 `<Input disabled value={merchantAffiliationLabel(editingUser, formMode)} />`；technician 恒显示「直属商户（维修师傅）」，不渲染 `name="site_id"` 的 `Select` 与「归属网点」label；`dualIdentity` 提示逻辑不改。
- 角色区：
  - 非 `technician`：保持既有单值 `<Select>`（4 选项不变，旧行为/旧断言不变）；
  - `technician`：渲染只读「角色 = 维修师傅」（`<Input disabled value="维修师傅" />`）与「兼任角色」单选 `<Select allowClear placeholder="仅维修师傅">`，选项仅 `merchant_staff`「商户直属员工」、`merchant_admin`「商户管理员」（互斥由单值控件天然保证）；`extra` 显示 `当前角色集合：${describeRoleSet(editingUser)}（可兼任商户直属员工或商户管理员，二者互斥）`。
- `handleSubmit`：用 `buildStaffUpdatePayload(values, editingUser, formMode)` 生成 payload（保留既有 emailChanged / orgNickname 逻辑）；`message.warning` 对 `role_errors` 的既有提示保留。

### 1.3 核心文档（`[Core Update Required]`，先文档后代码）

1. `docs/spec/api/api.md` §10.18.6：新增 `#### 10.18.6.2 PUT /api/users/:id 的 roles（维修师兼任，#3678）`：
   - 入参字段 `roles`（string[]，可选；与 `role` 互斥）；仅目标为既有维修师时允许；合法集合恰为 `{repair_technician}` / `{repair_technician, merchant_staff}` / `{repair_technician, merchant_admin}`；`merchant_staff` 与 `merchant_admin` 互斥；含 `site_admin/site_member`/未知码/缺 `repair_technician`/`roles`+`site_id` → `400 40002`；网点域归一律 400 + `维修师傅为商户级角色，请由商户管理员创建`；`role=merchant_admin` 单值仍 40301（#2375 白名单不变）。
   - 写入语义：`users.role`/`users.roles` 经 `DeriveRoles` 派生并写镜像；IAM 同一组织关系角色按主角色映射（admin 组合 OWNER；staff/纯技师 STAFF），`AssignFunctionalRolesWithToken` 合并 desired（保留 `repair_technician`），`RemoveFunctionalRoleWithToken` 仅回收不再在 desired 中的 `merchant_staff`/`merchant_admin`；pending → `deferred_roles`；IAM 失败进 `role_errors` 非阻断（#2375 D3）；不改 `site_members`/`merchant_members` 行。
   - 读侧：`GET /api/admin/staff/:id` 返回 `roles[]` 即组合集合；登录上下文徽标与 `GET /api/site-members/me` 的 `repair_access` 随 IAM 当前组织功能角色呈现组合（引用 `#3656 Rev3` 矩阵）。
2. `docs/spec/ui/ui.md`「人员管理三视图 / #2462 角色列与编辑页预填口径」：
   - 维修师编辑页「归属」显示只读 `直属商户（维修师傅）`，不显示/不允许归属网点选择，保存不提交 `site_id`；
   - 维修师角色区：固定只读「维修师傅」+「兼任角色」单选（无/商户直属员工/商户管理员，二者互斥；网点级角色不出现在选项中）；保存提交 `roles` 完整集合（始终保留 `repair_technician`）；
   - 保留既有说明：其它类型编辑页主角色仍单值 Select；通用多角色多选（`site_members.roles`）仍归 `#2580`。
3. `docs/spec/permissions.md` 功能角色段（line ~39-42 附近）：补充「`repair_technician` 可兼任 `merchant_staff` **或** `merchant_admin`（二者互斥；`site_admin`/`site_member` 不参与商户级兼任）；IAM `functional_roles` 为权威，`PUT /api/users/:id` 的 `roles` 集合写入经 `DeriveRoles` 镜像且切换时回收旧兼任，组合身份在登录徽标与 `repair_access` 体现」。

### 1.4 测试与证据设计

- 新增 `backend/handlers/user_staff_technician_combo_3678_test.go`（包 `handlers`，遵守夹具契约：`testfixtures.SetupTestDB`/`SeedTenantFK`，不自建连接/DDL；自包含 IAM fake 仅覆盖外部 IAM 的 auth token、用户关系读取（返回 `{"status":"active","organizations":[...]}`）、组织关系角色更新、功能角色 assign（合并）、单码 remove；记录调用序列/最终 `functional_roles`/`relation_role`，`t.Cleanup` 恢复 `services.SetIAMInternalURLForTesting` 前值；env `IAM_SECRET` / `IAM_NAMESPACE`）：
  - `TestTechCombo3678_RolesUpdate`：seed tenant + 商户级技师用户（`role=repair_technician`, `roles=["repair_technician"]`, `IAMSub`, active `technician_profiles` 行；无 `merchant_members` 行，验证 `effectiveOrgID` 回退 `users.org_id`）；路由 `PUT /api/users/:id` + actor（tenantID/userID/role）。依次：
    1. `{"roles":["repair_technician","merchant_staff"]}` → 200；DB `users.role=repair_technician`、`users.roles` 恰含两码；fake IAM 最终 `functional_roles` 含两码、relation role=`STAFF`；审计 1 行含 `roles_to`；输出 `TECH_COMBO_STAFF_SET=1`；
    2. `{"roles":["repair_technician","merchant_admin"]}` → 200；DB `users.role=merchant_admin`、`users.roles` 恰含 `repair_technician,merchant_admin`；fake IAM 最终 `functional_roles` 恰含两码（`merchant_staff` 已回收）、relation role=`OWNER`；`repair_technician` 从未被 remove；输出 `TECH_COMBO_ADMIN_SWITCH=1`、`TECH_COMBO_LOCAL_MIRROR=1`；
    3. `{"roles":["repair_technician"]}` → 200；DB `users.role=repair_technician`、`users.roles=["repair_technician"]`；fake IAM 最终只含 `repair_technician`（`merchant_admin` 已回收）、relation role=`STAFF`；输出 `TECH_COMBO_CLEAR=1`；
    4. 负例 `{"roles":["repair_technician","merchant_staff","merchant_admin"]}` → HTTP 400 `code=40002` 消息含「不能同时兼任」；IAM 调用数不增、DB 行与调用前逐字段一致；输出 `TECH_COMBO_BOTH_REJECTED=1`；
    5. 负例 `{"roles":["repair_technician","site_member"]}` → 400 `40002`，零 IAM、DB 不变；输出 `TECH_COMBO_SITE_ROLE_REJECTED=1`；
    6. 负例目标非技师（`role=merchant_staff` 用户）`{"roles":["repair_technician","merchant_staff"]}` → 400 `40002`，零 IAM、DB 不变；输出 `TECH_COMBO_NON_TECH_REJECTED=1`；
    7. 负例网点域目标（seed site `org_id=siteOrg`、用户 `org_id=siteOrg` 且 `roles` 含 technician）→ 400 `40002` 文案含 `维修师傅为商户级角色`，零 IAM、DB 不变；输出 `TECH_COMBO_SITE_DOMAIN_REJECTED=1`；
    8. 汇总所有拒绝后 DB 行/审计未新增、IAM 调用零增量；输出 `TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1`；
    9. 既有守卫回归：`{"role":"merchant_admin"}` → 403 `40301` 且零 IAM；输出 `TECH_COMBO_ROLE_STILL_FORBIDDEN=1`。
  - `TestTechCombo3678_BadgesAndRepairAccess`：seed tenant FK + `Merchant`（`org_id=tenantID`）+ 用户；对 admin 组合取 `services.WxContext{Type:"org", OrgID:tenantID, Role:"OWNER", FunctionalRoles:["repair_technician","merchant_admin"]}` 调 `loginContextsPayload3565(db, userID, ...)` 断言 `role_badges` 同时含「维修师傅」「商户管理员」；staff 组合（relation `STAFF`, fn 含 `repair_technician,merchant_staff`）同样含「维修师傅」；输出 `TECH_COMBO_LOGIN_BADGE=1`。用 `testutil.TestActor{TenantID:tenantID, OrgID:tenantID, UserID:user.IAMSub, Role:"OWNER", FunctionalRoles:["repair_technician","merchant_admin"]}` 注入 context 调 `resolveRepairCallerScope` + `repairAccessPayload` 断言 `context=merchant`、`tabs=["service","warranty"]`、`work_scopes=["all","mine","unassigned"]`、`service_scopes=["all","mine"]`、`can_claim=true`；staff 组合同样满足；输出 `TECH_COMBO_REPAIR_ACCESS=1`。
- 新增 `frontend-pc/tests/staffEditTechnician-3678.test.mjs`（`node --test`，参考 `tests/staffOrgNickname-3301.test.mjs`；Vite `createServer({middlewareMode:true})` + `ssrLoadModule('/src/pages/StaffEdit.jsx')` + `renderToStaticMarkup` 真实 SSR render（fixture 通过 `MemoryRouter` `state.user` 预置，不依赖 effect））：
  - fixture A：维修师 `{roles:['repair_technician'], is_technician:true, site_id:'site-legacy', merchant_role:''}`；fixture B：组合 `{roles:['repair_technician','merchant_admin'], is_technician:true}`；fixture C：非技师 `{roles:['merchant_staff'], is_direct_staff:true}`。
  - 纯函数断言：`staffFormRules('technician')` = `{showPosition:false, showSite:false, requireSite:false, showMerchantReadonly:true}`；`resolveTechnicianSecondaryRole` 对 A=`''`/B=`'merchant_admin'`/staff 组合=`'merchant_staff'`；`merchantAffiliationLabel(A,'technician')==='直属商户（维修师傅）'`；`buildStaffUpdatePayload({secondary_role:'merchant_staff', role:'merchant_staff', site_id:'site-legacy'}, A, 'technician')` 的 `roles` 含 `repair_technician,merchant_staff` 且无 `role`/`site_id`/`secondary_role`；切 admin 同；清空 `secondary_role` 得 `['repair_technician']`；`validateTechnicianRoles(['repair_technician','merchant_staff','merchant_admin'])` 非空且含「不能同时兼任」；非技师 payload 保留单值 `role`、site 未变化时删除 `site_id`。
  - SSR 渲染断言：A 渲染 HTML 含 `直属商户（维修师傅）`、`兼任角色`、`维修师傅`，**不含** `归属网点` / `请选择归属网点` / `site_id` 控件文案；B 同样只读归属且角色集合含组合文本（`describeRoleSet` = `维修师傅 · 商户管理员`）；C 渲染仍含既有单值角色 Select 文案且不含 `兼任角色`。
  - 输出 token（`VERIFY_TOKEN_FILE` 或 stdout）：`PC_TECH_AFFILIATION_READONLY=1`、`PC_TECH_NO_SITE_SELECT=1`、`PC_TECH_SECONDARY_UI=1`、`PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1`、`PC_TECH_PAYLOAD_SWITCH_ADMIN=1`、`PC_TECH_PAYLOAD_CLEAR=1`、`PC_TECH_BOTH_REJECTED=1`、`PC_TECH_NON_TECH_UNCHANGED=1`。
  - 负例：断言 helper `NaiveOldPayload`（旧逻辑只发 `role=merchant_staff` 无 `roles`）不满足「含 `repair_technician`」断言 → 证明断言可证伪。
- 新增 `scripts/verify-3678.sh`（继承 `scripts/verify-lib.sh`：首行 `verify_lib_provenance 3678`、末行 `verify_lib_finish 3678`；`verify_lib_dirty` 排除 `docs/evidence/3678`/`tmp`；模式 `r1|r2|r3|r4|all`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；PG 默认 `127.0.0.1:15433 tuneloop_user/trust` 与既有 runner 一致）：
  - `r1`：`cd backend && go build ./...` + 定向 `go test ./handlers -run '^TestTechCombo3678' -count=1 -v`（token 提取并校验 `TECH_COMBO_*`）；负例：任一 token 非 1/构建或测试非 0 即 FAIL。
  - `r2`：Node 22 `cd frontend-pc && node --test --test-reporter=tap tests/staffEditTechnician-3678.test.mjs` 收集 token；ESLint `npx eslint --no-ignore -f json src/utils/staffForm.js src/pages/StaffEdit.jsx` 统计 `no-undef` 数须 0；文档锚点由 r4 负责。
  - `r3`：回归与构建：`cd backend && go build ./...` + 定向回归 `go test ./handlers -run '^TestUpdateUserRole|^TestUpdateUserUnknownStatusKeepsRoleErrors_2375$|^TestUpdateUserRoleIAMPayload_2375$|^TestUpdateUserRoleForbidden_2375$|^TestUpdateUserRole_2375$' -count=1`；PC Node 22 既有测试 `node --test tests/staffForm.test.mjs tests/staffOrgNickname-3301.test.mjs`；PC `npm run build` fresh；ESLint 变更文件 `no-undef=0`（与 r2 同命令可复用，但 token 独立 `PC_BUILD_EXIT` / `PC_EXISTING_TESTS_EXIT`）。
  - `r4`：文档静态断言：`docs/spec/api/api.md` 含 `10.18.6.2`、`roles`、`repair_technician`、`merchant_staff`、`merchant_admin`、`不能同时兼任`、`维修师傅为商户级角色`；`docs/spec/ui/ui.md` 含 `直属商户（维修师傅）`、`兼任角色`、`商户直属员工`、`商户管理员`、`#2580`；`docs/spec/permissions.md` 含维修师兼任口径；`bash scripts/api-endpoint-check.sh --check docs/evidence/3678/plan.md` 输出 `UNKNOWN=0`；任一 grep 失败或 UNKNOWN!=0 → FAIL。
- `/work` 在 fix commit 后生成 `docs/evidence/3678/plan.md`（与本计划评论一致）、`docs/evidence/3678/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` = 最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）、`docs/evidence/3678/pre-ready-3678.json` 与 R1–R4 产物。

### 被翻转的既有断言（语义变更）

> 权威：`target_semantics` = Issue #3678（维修师编辑页只读归属 + 兼任组合），`historical_baseline` = 旧单值角色 UI/API。经核对**无既有断言需要翻转**；以下既有断言必须保持不变（负例验证）：`PUT /api/users/:id {role:"merchant_admin"}` 仍 `40301` 且零 IAM（`user_role_assign_2375_test.go:179`）；`role="repair_technician"` 的 IAM 关系角色仍 `STAFF`（`user_role_assign_2375_test.go:283`）；`staffFormRules('direct')` deepEqual 不变（`staffForm.test.js:17`）；网点域技师写入仍 400 `SiteScopeTechnicianMessage`（`user_staff.go:1718-1751`）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 维修师编辑页「归属网点」显示必填下拉可选 | 商户管理员打开维修师编辑页（`resolveStaffFormMode` 返回 `technician`） | `staffFormRules` 只给 `direct` 设 `showMerchantReadonly=true`，`technician` 落 else 渲染 `site_id` Select | 旧单测只断言 technician `showPosition=false`，未断言 `showMerchantReadonly` 与渲染无 site 控件 | 其它 mode 分支（direct/site）；`StaffEdit` 归属只读分支 | 前端 `staffForm.js` rules + `StaffEdit.jsx` 条件渲染 | 新 SSR render 断言 tech 含 `直属商户（维修师傅）` 且无 `归属网点`；旧实现 FAIL | 把 `showMerchantReadonly` 规则纳入 `staffForm.test.js`/新测试，UI 行必须有 render 证据 |
| 维修师改「商户直属员工」后维修师身份丢失/无法展示组合 | 编辑页单选提交 `role=merchant_staff`，或切回 `repair_technician` | UI 单值角色无组合通道；后端 `roleChanged` 以单值比较 + ADD-only 并集，无法表达/清理兼任集合且 `merchant_admin` 被白名单拒绝 | 既有测试仅覆盖单值 role 更新，无组合集合/切换互斥/回收断言 | 其它角色编辑入口 `PUT /api/admin/merchants/:id/members/:uid`、`PUT /api/admin/users/:id/roles`（本单不改，但其角色互斥口径同源） | 后端 `UpdateUser` 新增 `roles` 集合校验与同步；前端新增兼任控件/payload | 新后端测试 `TECH_COMBO_STAFF_SET/ADMIN_SWITCH/CLEAR`；旧实现无 `roles` 字段必 FAIL | 后端唯一 `normalizeTechnicianComboRoles`；前端唯一 `buildTechnicianRoles`/`validateTechnicianRoles`；合同中列负例 |
| 同时兼任 `merchant_staff` 与 `merchant_admin` 未被拒绝 | 直接调 `PUT /api/users/:id` 传 `roles:["repair_technician","merchant_staff","merchant_admin"]` | 无集合校验；`role` 单值天然不能表达但集合通道新增后可能漏互斥 | 旧测试无 `roles` 入参；无越权/互斥负例 | `POST /api/users` 创建角色、商户成员更新角色（不涉及 combination，本单仅新增通道校验） | 后端校验层（写前拒绝）；前端单选 UI 直接互斥 | `TECH_COMBO_BOTH_REJECTED=1` + DB/IAM 零增量；去掉校验则 FAIL | 校验 helper 表驱动单测 + 负例 token 写入合同 |
| 兼任切换为 `merchant_admin` 时 IAM 残留旧 `merchant_staff` 或丢失 `repair_technician` | 先设 `repair_technician+merchant_staff` 再切 `repair_technician+merchant_admin` | 旧实现只有 assign（合并）无 remove，且切换比较单值；组合集合需 diff 回收旧兼任码 | 无 IAM functional_roles 终态断言；无切换序列测试 | `technician_profile.SetStatus`/`Create` 的 grant/revoke 链路（已用既有 helper） | 后端 IAM 同步：assign desired（保留 tech）+ remove 仅旧兼任码 | fake IAM 记录终态：切换后恰为 `[repair_technician, merchant_admin]`、无 `merchant_staff`、`repair_technician` 未被 remove；旧实现 FAIL | 复用 `services.AssignFunctionalRolesWithToken`/`RemoveFunctionalRoleWithToken` 唯一实现；token 断言终态 |
| 组合角色保存后本地 `users.roles` 与 `users.role` 不一致或前端回显丢失 | 保存组合后 `GET /api/admin/staff/:id` / 再打开编辑页 | 若不更新镜像/派生，前端 `roles[]` 仍单值；`DeriveRoles` 派生优先级须 admin 组合 primary=merchant_admin | 旧测试只断言单值 `users.role`，未断言 `users.roles` 恰为组合 | `GET /api/admin/staff/:id` roles 解析（`resolveStaffRoleSet`）消费镜像；其它读侧 | 后端本地写入走 `setUserRolesMirror` + `DeriveRoles`；前端只读 `roles[]` | `TECH_COMBO_LOCAL_MIRROR=1`（DB `users.roles` 恰为组合、`role` 派生正确） | 写侧唯一派生点；测试直接读回 DB 与 `roles[]` |
| 组合身份的登录徽标/`repair_access` 不体现组合 | 以组合账号登录或调用 `GET /api/site-members/me` | 能力权威在 IAM 当前组织 `functional_roles`；relation role 未随兼任 admin 更新为 OWNER 会降权/错徽标 | 旧 `#3656` 测试用静态 actor 断言 combo，但未覆盖「保存后 IAM 角色→徽标/repair_access」链路 | 登录上下文多 context 合并（`finalizeWxIdentityResponse`）；其它角色矩阵 | 后端保存 IAM relation role 映射 + functional_roles；复用既有徽标/repair_access 实现 | 新测试 `TECH_COMBO_LOGIN_BADGE=1` + `TECH_COMBO_REPAIR_ACCESS=1`；admin 组合 relation OWNER 徽标含「维修师傅」「商户管理员」，repair_access 含 all/mine/unassigned/all+mine/can_claim | 保存路径调 `ToIAMRole(Primary)`；合同固定徽标/矩阵断言 |
| 网点级角色被误选进维修师兼任集合 | 直接调 API `roles` 含 `site_admin`/`site_member`，或旧前端渲染含 site 选项 | 单值下拉原有 site 选项被直接复用；新集合通道未限定商户级码 | 旧负例只测网点域写技师，未测 technician 集合含网点角色 | 前端 technician 选项集合；后端白名单/校验 | 前端 tech 模式选项仅兼任两码；后端校验拒绝 site 码 | `TECH_COMBO_SITE_ROLE_REJECTED=1` + PC 渲染断言无 site 角色选项/无 site 控件 | 前后端共用同一合法集合说明；负例合同行 |
| 拒绝路径产生半成品（本地行/IAM 被部分写入） | 非技师目标、网点域目标、互斥/非法集合发起 `PUT` | 校验若放在写入之后会先改用户或调 IAM（既有 #2849/#2526 半态教训） | 旧测试未覆盖新增 `roles` 非法输入零写入；无 IAM 调用计数断言 | `PUT /api/users/:id` 既有 #2849 守卫、#2526 RowsAffected、#2375 白名单 | 后端把全部 `roles` 校验与目标/网点域判定放在 updates 与 IAM 调用之前 | `TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1` + 各负例零 IAM/DB 不变；把校验移到写后则 FAIL | 负例边界测试 + 拒绝 token；PR 自检“先校验后写” |
| 旧客户端单值 `role=merchant_admin` 借新通道提权 | 调用 `PUT /api/users/:id {"role":"merchant_admin"}` | 若允许 `roles` 时误把 `merchant_admin` 放入通用白名单会打开越权 | 旧测试有 403 断言但新改动可能误翻转 | 旧单值 `role` 路径与 `POST /api/users` 角色白名单 | 后端保持单值白名单集不含 merchant_admin；仅 `roles`+既有技师通道允许兼任 | `TECH_COMBO_ROLE_STILL_FORBIDDEN=1` 且零 IAM；翻转则 FAIL | 既有测试 + 新 token 双保险；计划明确保留旧断言 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端 `roles` 集合：维修师兼任 staff/admin 互斥、切换保留 `repair_technician`、切回清除兼任、非法/非技师/网点域拒绝零写入、单值 `role=merchant_admin` 仍 403；保存后本地镜像派生正确，登录徽标与 `repair_access` 反映组合 | `backend/handlers/user_staff.go`、`backend/handlers/user_staff_technician_combo_3678_test.go` | `bash scripts/verify-3678.sh r1`（`cd backend && go build ./...` + 定向 `go test ./handlers -run '^TestTechCombo3678' -count=1 -v`） | 商户级既有维修师（有 `technician_profiles`，`users.roles=["repair_technician"]`）；请求 `roles` 三组合、互斥负例、site 角色负例、非技师负例、网点域负例、单值 merchant_admin 负例；组合徽标/repair_access 静态 actor + 保存终态 | Go 后端（PostgreSQL 测试库 + fake IAM） | `TECH_COMBO_STAFF_SET=1`、`TECH_COMBO_ADMIN_SWITCH=1`、`TECH_COMBO_CLEAR=1`、`TECH_COMBO_BOTH_REJECTED=1`、`TECH_COMBO_SITE_ROLE_REJECTED=1`、`TECH_COMBO_NON_TECH_REJECTED=1`、`TECH_COMBO_SITE_DOMAIN_REJECTED=1`、`TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1`、`TECH_COMBO_ROLE_STILL_FORBIDDEN=1`、`TECH_COMBO_LOCAL_MIRROR=1`、`TECH_COMBO_LOGIN_BADGE=1`、`TECH_COMBO_REPAIR_ACCESS=1`；`BACKEND_BUILD_EXIT=0`、`BACKEND_TESTS_EXIT=0` | `bash scripts/verify-3678.sh r1` → `docs/evidence/3678/R1-backend-tech-combo.txt` |
| R2 PC 编辑页真实 render：维修师归属只读「直属商户（维修师傅）」且不渲染归属网点控件；角色显示固定维修师傅 + 兼任角色（商户直属员工/商户管理员互斥）；payload 始终保留 `repair_technician`、切兼任/清空正确、非技师旧行为不变、兼二者被拒；ESLint 无 undef | `frontend-pc/src/utils/staffForm.js`、`frontend-pc/src/pages/StaffEdit.jsx`、`frontend-pc/tests/staffEditTechnician-3678.test.mjs` | `bash scripts/verify-3678.sh r2`（Node 22 `node --test --test-reporter=tap tests/staffEditTechnician-3678.test.mjs` + Vite SSR 真实 `renderToStaticMarkup` + ESLint JSON） | 维修师 fixture（legacy `site_id` 仍不显示网点选择）、组合 fixture、非技师 fixture；提交 payload 三态（staff 组合/admin 组合/清空兼任）；互斥校验负例 | PC 浏览器/Node SSR（Vite SSR render + node:test） | HTML 含 `直属商户（维修师傅）`、`兼任角色`、`维修师傅` 且不含 `归属网点`/`请选择归属网点`；`roles` 始终含 `repair_technician`；`PC_TECH_AFFILIATION_READONLY=1`、`PC_TECH_NO_SITE_SELECT=1`、`PC_TECH_SECONDARY_UI=1`、`PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1`、`PC_TECH_PAYLOAD_SWITCH_ADMIN=1`、`PC_TECH_PAYLOAD_CLEAR=1`、`PC_TECH_BOTH_REJECTED=1`、`PC_TECH_NON_TECH_UNCHANGED=1`、`PC_ESLINT_EXIT=0`、`PC_ESLINT_UNDEF=0`、`PC_TEST_EXIT=0` | `bash scripts/verify-3678.sh r2` → `docs/evidence/3678/R2-pc-staff-edit-render.txt` |
| R3 回归与构建：后端编译 + 既有 `PUT /api/users/:id` 角色测试（#2375/#2816）通过；PC 既有 `staffForm`/`staffOrgNickname` 测试通过 + fresh `npm run build` 成功 | `backend/handlers/user_staff.go`、`frontend-pc/src/utils/staffForm.js`、`frontend-pc/src/pages/StaffEdit.jsx` | `bash scripts/verify-3678.sh r3`（`cd backend && go build ./...` + 定向 `go test ./handlers -run '^TestUpdateUser' -count=1`；Node 22 `node --test tests/staffForm.test.mjs tests/staffOrgNickname-3301.test.mjs`；`cd frontend-pc && npm run build`） | fix commit 后干净工作树；Node 22；前端依赖可用；PostgreSQL 测试库 | Go 后端 + PC 构建产物 | `BACKEND_BUILD_EXIT=0`、`BACKEND_REGRESSION_EXIT=0`、`PC_EXISTING_TESTS_EXIT=0`、`PC_BUILD_EXIT=0`；任一步非 0 即 FAIL | `bash scripts/verify-3678.sh r3` → `docs/evidence/3678/R3-build-regression.txt` |
| R4 核心文档同步（先文档后代码）：`docs/spec/api/api.md` §10.18.6.2 定义 `roles` 兼任契约/映射/回收；`docs/spec/ui/ui.md` 定义维修师只读归属与兼任角色规则；`docs/spec/permissions.md` 定义兼任互斥与组合身份消费；端点登记 `UNKNOWN=0` | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md` | `bash scripts/verify-3678.sh r4`（静态 `grep -q` 断言 + `bash scripts/api-endpoint-check.sh --check docs/evidence/3678/plan.md`） | fix commit 后文档工作树 | 文档（仓库文本） | API 文档含 `10.18.6.2` / `roles` / `repair_technician` / `merchant_staff` / `merchant_admin` / `不能同时兼任` / `维修师傅为商户级角色`；UI 文档含 `直属商户（维修师傅）` / `兼任角色` / `商户直属员工` / `商户管理员` / `#2580`；permissions 含兼任互斥口径；`API_DOC_ANCHOR=1`、`UI_DOC_ANCHOR=1`、`PERM_DOC_ANCHOR=1`、`ENDPOINT_UNKNOWN=0`、`DOCS_CHECK_EXIT=0` | `bash scripts/verify-3678.sh r4` → `docs/evidence/3678/R4-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端真实 PG 定向测试 + fake IAM 调用/终态断言 + 负例 token |
| R2 | render | Vite SSR 真实 `renderToStaticMarkup` 断言控件/文案 + node:test 纯函数/payload + ESLint |
| R3 | command | 后端编译/定向回归 + PC 既有测试 + fresh `npm run build` |
| R4 | command | 核心文档静态契约断言 + 端点登记检查 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 商户级技师用户（`role=repair_technician`, `roles=["repair_technician"]`, `iam_sub`, active `technician_profiles`）；fake IAM 存 relation role/functional_roles；请求序列：`{roles:[repair_technician,merchant_staff]}` → `{roles:[repair_technician,merchant_admin]}` → `{roles:[repair_technician]}` + 互斥/site 角色/非技师/网点域/单值 merchant_admin 负例；另造商户 org/组合 actor | `PUT /api/users/:id`（`UserStaffHandler.UpdateUser`）；徽标/repair_access 经 `loginContextsPayload3565` / `resolveRepairCallerScope`；runner `bash scripts/verify-3678.sh r1` | `docs/evidence/3678/R1-backend-tech-combo.txt`（provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_TESTS_EXIT=0` `TECH_COMBO_STAFF_SET=1` `TECH_COMBO_ADMIN_SWITCH=1` `TECH_COMBO_CLEAR=1` `TECH_COMBO_BOTH_REJECTED=1` `TECH_COMBO_SITE_ROLE_REJECTED=1` `TECH_COMBO_NON_TECH_REJECTED=1` `TECH_COMBO_SITE_DOMAIN_REJECTED=1` `TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1` `TECH_COMBO_ROLE_STILL_FORBIDDEN=1` `TECH_COMBO_LOCAL_MIRROR=1` `TECH_COMBO_LOGIN_BADGE=1` `TECH_COMBO_REPAIR_ACCESS=1` | 互斥组合被接受；切 admin 后 IAM 仍含 `merchant_staff` 或 `repair_technician` 被 remove；拒绝路径有 IAM 调用/DB 写入；单值 `role=merchant_admin` 返回 200；徽标缺「维修师傅」或 repair_access 缺组合 scope；任一 token 为 0 / 构建测试非 0 |
| R2 | 维修师 fixture（`roles:['repair_technician'], is_technician:true, site_id:'site-legacy'`）、组合 fixture（`roles:['repair_technician','merchant_admin']`）、非技师 fixture（`roles:['merchant_staff'], is_direct_staff:true`）；Vite SSR `MemoryRouter` state.user；payload 三态与互斥输入；Naive 旧 payload 负例 | 真实 `StaffEdit`（`ssrLoadModule('/src/pages/StaffEdit.jsx')` + `renderToStaticMarkup`）与 `staffForm.js` 纯函数；runner `bash scripts/verify-3678.sh r2` | `docs/evidence/3678/R2-pc-staff-edit-render.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_TEST_EXIT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_TECH_AFFILIATION_READONLY=1` `PC_TECH_NO_SITE_SELECT=1` `PC_TECH_SECONDARY_UI=1` `PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1` `PC_TECH_PAYLOAD_SWITCH_ADMIN=1` `PC_TECH_PAYLOAD_CLEAR=1` `PC_TECH_BOTH_REJECTED=1` `PC_TECH_NON_TECH_UNCHANGED=1` | 维修师 HTML 出现「归属网点」/`请选择归属网点`/site Select；无只读「直属商户（维修师傅）」；无「兼任角色」；payload 只发 `role` 不含 `roles` 或缺少 `repair_technician`；兼二者被允许；非技师 payload 回归；ESLint `no-undef>0`；React 渲染抛错导致 node 非 0 |
| R3 | fix commit 后工作树；既有 `TestUpdateUser*` 用例与 `staffForm.test.js`/`staffOrgNickname-3301.test.mjs`；Node 22；PG 测试库；PC 构建依赖 | `bash scripts/verify-3678.sh r3`（后端 build + 定向 `-run '^TestUpdateUser'`；PC node:test 既有两文件 + `npm run build`） | `docs/evidence/3678/R3-build-regression.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `PC_BUILD_EXIT=0` | 后端编译/既有角色测试失败；PC 既有测试或 fresh build 失败；provenance dirty=true |
| R4 | 已更新的 `docs/spec/api/api.md`（§10.18.6.2）、`docs/spec/ui/ui.md`（StaffEdit/Core Update 段）、`docs/spec/permissions.md`（功能角色段）；`docs/evidence/3678/plan.md` | `bash scripts/verify-3678.sh r4`（grep 静态断言 + `scripts/api-endpoint-check.sh --check`） | `docs/evidence/3678/R4-docs-sync.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`API_DOC_ANCHOR=1` `UI_DOC_ANCHOR=1` `PERM_DOC_ANCHOR=1` `ENDPOINT_UNKNOWN=0` `DOCS_CHECK_EXIT=0` | 任一核心文档锚点缺失；出现未知端点（`UNKNOWN>0`）；文档仍写角色只能单值/无兼任互斥口径；`RESULT: FAIL` |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3678/R1-backend-tech-combo.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3678/R2-pc-staff-edit-render.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3678/R3-build-regression.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3678/R4-docs-sync.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：Issue #3678 正文与 Owner 期望（design 口径：维修师可兼任 `merchant_staff` 或 `merchant_admin`，二者互斥；网点级角色不参与商户级兼任；编辑页归属只读「直属商户（维修师傅）」）；代码基线 `origin/develop` `6bd782e16`；角色权威 `docs/spec/permissions.md` / `backend/services/role_derive.go`；修复模板 #3258 D-3（技师不写 `merchant_members`）。
- **差异核对**：`PUT /api/users/:id` 已注册（`backend/main.go:550`，`/api/admin/staff/:id` 在 `:549`，`/api/site-members/me` 在 `:879`）；`bash scripts/api-endpoint-check.sh --extract` 可复现；本计划只引用已注册端点（文档更新不得新增/改写路由）。
- **损坏输入拒绝**：`roles` 非字符串数组/空/缺 `repair_technician`/含未知或 site 码/兼两个兼任码/非技师目标/网点域目标/`role`+`roles` 并存/`roles`+`site_id` 并存 → 400 `40002`（或既有 40301 单值白名单），任何拒绝在 IAM/DB 写之前完成。
- **工具预检与盲区**：
  - `select-checks.sh` 已输出模块列表（见头部）；未选模块按 `SKIP:CHECK_NOT_SELECTED` 处理，不打开。
  - 后端测试用进程内 fake IAM 验证调用形状（关系角色、assign 合并、逐码 remove）与终态，不证明真实 beaconiam 权限语义；真实互操作由既有 `iam_integration_test.go` 承担（不在本单范围）。
  - PC 无组件测试运行器（无 vitest/jsdom）：按 `#3301` 约定使用 Vite SSR `ssrLoadModule` + `renderToStaticMarkup`（真实 React 渲染）验证初始态控件/文案；交互提交语义通过纯函数 `buildStaffUpdatePayload` / `validateTechnicianRoles` 断言；SSR 不执行 effect，fixture 直接经 `MemoryRouter state.user` 注入。
  - 静态 grep 仅验文档锚点，不替代运行证据（R1/R2/R3 各有独立运行 token）。
  - `BLOG_RECENT_UNAVAILABLE`：`docs/blog.recent.md` 缺失，已读项目 `docs/blog.md` 尾部近 20 条替代（WARN 不阻塞）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 | Architect | `target_semantics` = Issue #3678 Owner 复测期望（只读归属/兼任互斥/保留 repair_technician）；`historical_baseline` = 旧单值 Select 与单值 `role` API（保留给非技师/旧客户端） | 已锁定，无 RISK |
| D2 API 形态 | Architect / Backend | 复用 `PUT /api/users/:id` 新增可选 `roles []string` 完整集合，仅目标为既有维修师可用；合法恰三组合；单值 `role=merchant_admin` 仍 403；非法返回 400 `40002`；不新增路由/迁移 | 已锁定；若实现发现无法与既有 `UpdateUser` 角色分支隔离，回 Architect 不自行改合同 |
| D3 回收边界 | Architect / Backend | 仅回收 `merchant_staff` / `merchant_admin` 两个旧兼任码（`RemoveFunctionalRoleWithToken`），永不回收 `repair_technician`；其它角色码/域行不动；`roleErrors` 维持 #2375 D3 非阻断口径 | 已锁定；发现同族影响面先记录 Follow-up 不静默扩张 |
| D4 未知标签 | Architect | `WARN:CHECK_UNKNOWN_TAG frontend` / `backend` 为宽泛标签（非任务特征），不强求额外检查模块 | 记录于此，不静默忽略 |
| D5 未选检查模块 | Architect | `SKIP:CHECK_NOT_SELECTED`：`frontend-diag`（根因已由静态代码与 Issue 复测定性，无运行时堆栈待诊断；R2 SSR render 兜底）、`enum-validation`（不新增数据库枚举/列，仅复用规范角色码常量）、`migration-audit`/`db-migration-check`（无 schema/migration 改动）、`frontend-ui-interaction-check`（PC-only，R2 SSR render 覆盖目标控件）、`contract-check` 已选中执行（契约 C/A/B/D 见 Input Truth 与 R1）；其它未选模块一律不打开 | 未选模块不扩展范围 |
| D6 无外部/部署侧事项 | Architect | 无生产/预生产数据写操作；组合角色真实登录态验证由现有 IAM 行为与新测试覆盖；无 Ops Follow-up | 若 `/work` 发现需要生产写库 → 停止并按 escalation 走 human/Ops，不自行执行 |
| D7 文档同步顺序 | Architect | `[Core Update Required]`：先更新 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`，再改实现与测试（R4 验证锚点） | 未先改文档不得 ready |
| D8 并发/重复编辑 | Architect | 写入沿用现有单条 `UpdateUser` 事务性更新与 `RowsAffected` 校验；`roles` 与 `role` 互斥；不改其它编辑入口（`#2580` 通用多选另立） | 发现阻塞本项目标的问题回 Architect |

## Out of Scope

- `#2580` 通用多角色多选（`site_members.roles` 的站点成员角色多选/成员关系编辑）不在此单实现；保留文档既有指向说明。
- 非维修师的编辑页（网点员工/直属员工/平台角色）角色字段保持既有单值语义，不新增多选/兼任 UI。
- 不新增数据库迁移/模型字段/新 API 路由；不改 `site_members`/`merchant_members` 行结构与既有直邀流程；不改 IAM/beaconiam 服务端。
- 不修改权限模板/cus_perm 位图（遵循 #3656 Owner 口径「无权限模板位变更」）；不改登录上下文选择接口实现（仅验证保存后的 IAM 角色经既有徽标/repair_access 呈现组合）。
- 不处理网点域技师/归属缺失存量脏数据的生产修正（#2849/#3656 Ops Follow-up 范围，AI 不写预生产/生产数据）。
- 不修改 `frontend-mobile`（本单 PC 人员管理编辑页）与 `docs/topics/iam/iam.md`（外部 symlink）。

### Workload

- Size: M
- Basis: 2 个实现文件（`staffForm.js` / `StaffEdit.jsx` + `user_staff.go`）+ 2 个新测试文件 + 1 个 verify runner + 3 个核心文档 + 4 条证据行；无 migration、无外部依赖
- Confidence: high

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | bash scripts/verify-3678.sh r1 | `docs/evidence/3678/R1-backend-tech-combo.txt` | exit 0；`BACKEND_BUILD_EXIT=0`；`BACKEND_TESTS_EXIT=0`；`TECH_COMBO_STAFF_SET=1`；`TECH_COMBO_ADMIN_SWITCH=1`；`TECH_COMBO_CLEAR=1`；`TECH_COMBO_BOTH_REJECTED=1`；`TECH_COMBO_SITE_ROLE_REJECTED=1`；`TECH_COMBO_NON_TECH_REJECTED=1`；`TECH_COMBO_SITE_DOMAIN_REJECTED=1`；`TECH_COMBO_NO_HALF_WRITE_ON_REJECT=1`；`TECH_COMBO_ROLE_STILL_FORBIDDEN=1`；`TECH_COMBO_LOCAL_MIRROR=1`；`TECH_COMBO_LOGIN_BADGE=1`；`TECH_COMBO_REPAIR_ACCESS=1`；末行 `RESULT: PASS` | 全部 token 均为 1（exit/build/tests 为 0）且 `RESULT: PASS` | 互斥组合被接受、切换后丢失 repair_technician 或 IAM 残留旧兼任、拒绝路径有 IAM/DB 写入、单值 role=merchant_admin 非 403、组合徽标/repair_access 不成立、任一 token=0 或测试/构建非 0 → FAIL | dev |
| R2 | bash scripts/verify-3678.sh r2 | `docs/evidence/3678/R2-pc-staff-edit-render.txt` | exit 0；`PC_TEST_EXIT=0`；`PC_ESLINT_EXIT=0`；`PC_ESLINT_UNDEF=0`；`PC_TECH_AFFILIATION_READONLY=1`；`PC_TECH_NO_SITE_SELECT=1`；`PC_TECH_SECONDARY_UI=1`；`PC_TECH_PAYLOAD_STAFF_KEEPS_TECH=1`；`PC_TECH_PAYLOAD_SWITCH_ADMIN=1`；`PC_TECH_PAYLOAD_CLEAR=1`；`PC_TECH_BOTH_REJECTED=1`；`PC_TECH_NON_TECH_UNCHANGED=1`；末行 `RESULT: PASS` | 上述全部 token 满足（exit/undef 为 0，其余为 1）且 `RESULT: PASS` | 维修师 SSR render 出现归属网点控件、无只读「直属商户（维修师傅）」、无兼任角色 UI、payload 缺 `repair_technician`、兼二者被接受、非技师 payload 变化、ESLint no-undef>0、node 非 0 → FAIL | dev |
| R3 | bash scripts/verify-3678.sh r3 | `docs/evidence/3678/R3-build-regression.txt` | exit 0；`BACKEND_BUILD_EXIT=0`；`BACKEND_REGRESSION_EXIT=0`；`PC_EXISTING_TESTS_EXIT=0`；`PC_BUILD_EXIT=0`；末行 `RESULT: PASS` | 全部 exit token 为 0 且 `RESULT: PASS` | 后端编译失败、既有角色/更新测试失败、PC 既有测试失败、PC fresh build 失败或 provenance dirty=true → FAIL | dev |
| R4 | bash scripts/verify-3678.sh r4 | `docs/evidence/3678/R4-docs-sync.txt` | exit 0；`API_DOC_ANCHOR=1`；`UI_DOC_ANCHOR=1`；`PERM_DOC_ANCHOR=1`；`ENDPOINT_UNKNOWN=0`；`DOCS_CHECK_EXIT=0`；末行 `RESULT: PASS` | 全部 anchor 为 1、UNKNOWN 为 0、DOCS_CHECK_EXIT 为 0 且 `RESULT: PASS` | 任一核心文档锚点缺失、文档仍无兼任互斥/只读归属口径、端点检查 UNKNOWN>0 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/user_staff_technician_combo_3678_test.go`
- `frontend-pc/src/utils/staffForm.js`
- `frontend-pc/src/pages/StaffEdit.jsx`
- `frontend-pc/tests/staffEditTechnician-3678.test.mjs`
- `frontend-pc/src/utils/staffForm.test.js`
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


*Model: DeepSeek V4.1 Flash 1214*

