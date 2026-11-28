## Accepted Plan — #2647（Rev.3：#2626 Round 2 增量验收：R2 role/roles 双登记集合 + 同源配对、R7 jsonb 写形状、R8 改角色同步镜像、R9 镜像来源、R10/R11 红绿与 token 溯源、R12 注入回归）

> **Rev.3 说明**（承接 Round 2 审计 Bug 1–5 的 `plan_delta` 与 Investigation Packet）：
> ① **D8** 定义 role/roles **写点唯一定义**（表范围 `users`；形态白名单 5 种，含内联 map 字面量直传 `Updates` 与 struct 字面量非字面量表达式）；公布 **ROLES 登记集合 8 点 + ROLE 登记集合 8 点**（`file` + `form` + 同 path/form 内 occurrence index，行号只作核对不作键），断言 `WRITE_SITES_ENUM=8` / `ROLE_SITES_ENUM=8` + `UNREGISTERED=0` + `STALE=0` 双向等值。
> ② **D9** 定义「同源」可判定谓词：role 写表达式必须是 `<sym>.Primary`，配对 roles 写必须是 `<sym>.All` 且 `<sym>` 相同；配对范围 = 同文件同函数同写目标 + 该目标**唯一最近**的 roles 写（≤15 行）；`iam_proxy.go` SyncUsers 的 delta-only 写点按 **registry `delta_only=1` + 守卫行**豁免（`DELTA_ONLY_EXEMPT=1`）；`MIRROR_SOURCE_DERIVE_ONLY` 口径限定在登记集合内（不再声称全仓唯一）。
> ③ **R12（新）** 把 Round 2 的 injA 固化为回归行：注入「同函数同 map 的第二处只写 role（`expr=newRole`）」→ 门禁必须 exit 1；移除后 exit 0。
> ④ **R8 契约 token 改为脚本计算**（禁止从测试日志取），并**删除测试中的常量 `t.Logf`**；**R11** 恢复 `HARDCODED_TOKEN_HITS=0` 与对应负例。
> ⑤ **R8 读回入口二选一**（审计 Bug 4）：本版取「改名 + 声明读路径不在本单」——`READBACK_PREFERS_MIRROR` → `MIRROR_COLUMN_CONTAINS_SITE_ADMIN` / `MIRROR_COLUMN_CONTAINS_SITE_MEMBER`（见 D10、D5）。
> ⑥ **登记缺口**（Bug 5）：`merchant_member.go` 在 Files 加注「无需改动」；`external:HiJohns/beaconiam#518` 回链落在 `### 依赖与关联说明`（plan-lint 的 `## Dependencies` 只接受纯数字形式，跨仓回链放该节不会被 holdon 计为硬依赖）；修正 Rev.2「#2626 未合入」的 stale 文本。

> **来源**：#2626 Round 2 审计（REJECTED，5 项失败）中的**新增验收面**在 Owner 2026-11-28「计划冻结」后另立本单。#2626 按其已接受合同（Rev.4，R1–R6）验收；本单不改其 Accepted Plan / `docs/evidence/2626/*` / `scripts/verify-2626.sh`（历史生成器）。
> **不改隔离/权威口径**：#2626 D1–D8 不变；本单只补镜像写入形态、改角色同步、来源判定与写点登记口径。

## 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| #2626 R2（`WRITE_SITES=5` / `MIRROR_WRITE_DELEGATED=1` / `ALLOWLIST_HITS=0`） | 文件级 `derive_calls>0` 即算「写侧已收口」；`user_staff.go` 改角色点不写 `roles` 仍 PASS | #2647 R2：**双登记集合等值**（`WRITE_SITES_ENUM=8`、`ROLE_SITES_ENUM=8`、`UNREGISTERED=0`、`STALE=0`） + **同源配对**（`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`）；3 个建号初始化点显式 allowlist（`ALLOWLIST_ENTRIES=3`、`ALLOWLIST_UNLINKED=0`） | 文件级/函数级自证式断言不覆盖变量写（Round 1 Bug 1 + Round 2 Bug 1） |
| #2647 Rev.1 R2（`WRITE_SITES=6` 固定数字 + 文件级配对） | 计数式 + 同函数同 map 存在任一镜像写即算配对 | 改为 D8 登记集合等值 + D9 同源谓词（Round 2 实测写点 8 个、role 写点 8 个） | 固定数字与实测写点不符；同函数同 map 判定使 injA 逃逸（Round 2 Bug 1） |
| #2647 Rev.2 R8（`READBACK_PREFERS_MIRROR=1`） | 「读回镜像优先」由裸 SQL 直读列证明 | token 改名 `MIRROR_COLUMN_CONTAINS_SITE_ADMIN` / `MIRROR_COLUMN_CONTAINS_SITE_MEMBER`，只声明列事实；读侧解析（`GetStaffUser` / `resolveInitialRole`）**不在本单**（#2626 R4 覆盖） | 审计语义挑战 2 / Bug 4：旧 token 名超出实际证据能力（替代证据） |
| #2647 Rev.2 R8/R9（`ROLE_ASSIGN_WITHOUT_MIRROR` / `MIRROR_SOURCE_DERIVE_ONLY` / `WRITE_SIDE_SECOND_ASSIGNMENT`） | 由测试内常量 `t.Logf` 无条件打印，脚本仅 grep | 三个 token 全部由 `scripts/verify-2647.sh` **对真实代码扫描计算**；测试内禁止出现这 3 个 token 的常量化输出（`HARDCODED_TOKEN_HITS=0`） | Round 2 Bug 2：自证式证据不可追溯 |
| #2647 Rev.2 R11（`TOKEN_SOURCE_ENUM=8` / `UNREGISTERED=0` / `PROVENANCE_FILE=1`） | Round 1 要求的 `HARDCODED_TOKEN_HITS=0` 被删除 | 恢复 `HARDCODED_TOKEN_HITS=0` 并补负例（注入常量 → >0 → FAIL），同时增 role 侧 `TOKEN_ROLE_SOURCE_ENUM=8` | Round 2 Bug 2：删 token 等于放弃溯源 |
| #2647 Rev.2 R9（`WRITE_SIDE_SECOND_ASSIGNMENT` 正则形态） | 只匹配 `"roles": X.All` 字面量形态 | 改为「登记集合内 roles 写点 source_kind 必须为 `DeriveRoles`」，变量/内联切片/struct 字面量三类写形统一由扫描器判定 | Round 2 Bug 3：负例形态过窄 |
| #2647 Rev.2 R10（红样 = 删掉镜像写） | 只对「移除镜像」敏感（injB），对「新增第二处只写 role」免疫（injA） | R10 保留（移除镜像仍是有效红样）；**新增 R12** 承接 injA 形态注入回归 | Round 2 审计：R10 机制真实但覆盖不足 |
| #2647 Rev.2 R2（delta-only） | 守卫行 + 在册两条件 | 不变（`DELTA_ONLY_EXEMPT=1`），但豁免点必须在 ROLE registry 标 `delta_only=1` 且同一函数内存在 `<sym>.All` 的 roles 写 | 保持 R9「未知不改」最小写入原则，不把合法 delta-only 判红 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R2 role/roles 双登记集合等值 + 同源配对 + 变量形态负例 | `scripts/verify-2647.sh`（`r2`）、`backend/handlers/user_staff.go`、`backend/handlers/iam_callback.go`、`backend/handlers/merchant_member.go`、`backend/handlers/merchant.go`、`backend/handlers/iam_proxy.go` | `bash scripts/verify-2647.sh r2` | 修后树（静态扫描 + 合成负例） | 后端（静态） | `WRITE_SITES_ENUM=8`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`ROLE_SITES_ENUM=8`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_EXEMPT=1`、`UNRESOLVED_DERIVED=0`、`R2_NEGATIVE_CONTROL_VAR=1`、`ALLOWLIST_ENTRIES=3`、`ALLOWLIST_UNLINKED=0` | R2 |
| R7 `users.roles` jsonb 写入形态 | `backend/handlers/user_roles_jsonb.go`（唯一出口 helper）、`backend/handlers/user_roles_mirror_2647_test.go` | `bash scripts/verify-2647.sh r7` | 改角色/建商户/同步三条写路径经 helper 落库 | 后端（一次性 PG） | `USERS_MIRROR_JSONB_EXPR=4`（4 个 map 写点全部经 `?::jsonb`）、`USERS_MIRROR_RAW_SLICE=0`、`JSONB_TYPE_IS_ARRAY=1`、`JSONB_IS_NULL=0`、`RAW_SLICE_WRITE_ERROR=1`（负例：裸 `[]string` 真实报错） | R7 |
| R8 改角色同步镜像（写 → 列事实） | `backend/handlers/user_staff.go`（`UpdateUser`）、`backend/handlers/user_roles_mirror_2647_test.go` | `PUT /api/users/:id`（`StaffHandler.UpdateUser`） | 目标用户 `role=site_member`、`roles=["site_member"]`；请求 `{"role":"site_admin"}`；fake IAM 成功 | 后端（一次性 PG + fake IAM） | HTTP 200；`users.role=site_admin`；`users.roles` 含 `site_admin` 与旧 `site_member`（IAM ADD-only）；`ROLE_ASSIGN_WITHOUT_MIRROR=0` 由脚本扫描计算（`TOKEN_SOURCE=scan`） | R8 |
| R9 镜像来源可判定 + 同步不降级 | `backend/handlers/iam_proxy.go`（`SyncUsers`）、`scripts/verify-2647.sh`（`r9`）、`backend/handlers/user_roles_mirror_2647_test.go` | `POST /api/iam/users/sync`（`IAMProxyHandler.SyncUsers`） | IAM 列表返回关系角色 `STAFF` 且**无** `functional_roles`；本地镜像非空（`["repair_technician","site_member"]`） | 后端（一次性 PG + fake IAM） | 同步后镜像**不降级**（仍含 `repair_technician`），`SYNC_SKIPS_NONEMPTY_MIRROR_OVERWRITE=1`、`SYNC_DEGRADES_NONEMPTY_MIRROR=0`、`SYNC_CONFLICTS=0`、`SYNC_WRITES_SUCCEEDED=1`；静态：`MIRROR_SOURCE_DERIVE_ONLY=1`（限定登记集合）、`WRITE_SIDE_SECOND_ASSIGNMENT=0` | R9 |
| R10 R2 红绿实证（移除镜像 → 红） | `scripts/verify-2647.sh`（`r10`） | `bash scripts/verify-2647.sh r10` | 红样：删掉 `UpdateUser` 的 `setUserRolesMirror` 块；绿样：真实树 | 后端（静态 + 合成） | `RED_ROLE_WITHOUT_MIRROR>0`、`GREEN_ROLE_WITHOUT_MIRROR=0`、`REDGREEN_OK=1` | R10 |
| R11 token 来源可追溯（脚本计算，禁止测试常量） | `scripts/verify-2647.sh`（`r11`）、`backend/handlers/user_roles_mirror_2647_test.go` | `bash scripts/verify-2647.sh r11` | 修后树 + 常量注入负例 | 后端（静态） | `TOKEN_SOURCE_ENUM=8`、`TOKEN_ROLE_SOURCE_ENUM=8`、`TOKEN_SOURCE_UNREGISTERED=0`、`HARDCODED_TOKEN_HITS=0`、`PROVENANCE_FILE=1` | R11 |
| R12 injA 形态注入回归（第二处只写 role → 必须红） | `scripts/verify-2647.sh`（`r12`）、`backend/handlers/user_staff.go` | `bash scripts/verify-2647.sh r12` | 红样：在 `UpdateUser` 内 `setUserRolesMirror` 之后追加 `updates["role"] = newRole`（同函数同 map、无新镜像写）；绿样：未注入树 | 后端（静态 + 合成） | `R12_INJECT_EXIT=1`（注入后门禁 exit 1）、`R12_CLEAN_EXIT=0`（移除后 exit 0）、`INJECTION_CLEANED=1` | R12 |

## Input Truth & Tool Preflight

- **Source of truth**：
  - 权威与镜像口径 = #2626 Decision Lock D1/D2/D4（IAM `user_org_relations` 的 `role` + `functional_roles[]` 权威；`users.roles` 为多值镜像；`users.role` 为派生主角色）。
  - 派生唯一实现 = `backend/services/role_derive.go` 的 `DeriveRoles(orgLevel, relationRole, functionalRoles) DerivedRoles`（`Primary` / `All`）。
  - jsonb 写约定 = 本单 `backend/handlers/user_roles_jsonb.go` 的 `userRolesExpr` / `setUserRolesMirror`（`gorm.Expr("?::jsonb", json)`，`nil → []`，去重保序）。
  - 写点事实（本版**实测复核**，`git archive origin/issue-2647` 后逐文件扫描；行号以该树为准，仅作核对，登记键用 path+form+index）：
    - ROLES 写点 8：`iam_callback.go:300`（map-assign）、`iam_proxy.go:982`（struct-literal）、`iam_proxy.go:1021`（map-assign，delta-only）、`merchant.go:475`（map-assign）、`merchant_member.go:258`（struct-literal #1）、`merchant_member.go:318`（struct-literal #2）、`user_staff.go:384`（field-assign）、`user_staff.go:1355`（map-assign）。
    - ROLE 写点 8：`iam_callback.go:298`（map-assign）、`iam_proxy.go:981`（struct-literal）、`iam_proxy.go:1013`（map-assign，delta-only）、`merchant.go:470`（map-literal-key）、`merchant_member.go:257`（struct-literal #1）、`merchant_member.go:317`（struct-literal #2）、`user_staff.go:383`（field-assign）、`user_staff.go:1353`（map-assign）。
    - 建号初始化 allowlist 3（业务角色字面量、无镜像）：`site.go:437`（`site_admin`）、`site.go:456`（`site_member`）、`site_member_common.go:245`（`site_member`）。
    - IAM 级 role 初始化 9（`USER` / `STAFF`，D1 不计，单独留痕）：`account_merge.go:86`、`auth.go:205`、`auth.go:524`、`auth.go:670`、`auth.go:774`、`iam_callback.go:245`、`platform_staff.go:216`、`registration_helpers.go:124`、`registration_session.go:248`。
    - 非 `users` 目标（`site_members` / `merchant_members` 等）与无法解析目标的响应/payload map 必须逐条进 `EXCLUDED` / `UNRESOLVED` 段留痕，不得静默丢弃。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rn 'updates\["role"\] =' backend/handlers` → 修前 4 处（`iam_callback` / `iam_proxy` / `user_staff`×? 以实测为准），且每处必须与同目标的 `<sym>.All` 写配对；
  - `grep -c '?::jsonb' backend/handlers/user_roles_jsonb.go` → 修前 ≥1；
  - `grep -n 'DeriveRoles(.*nil)' backend/handlers/iam_proxy.go` → 修前 ≥1；
  - `git merge-base --is-ancestor origin/issue-2626 origin/develop` → 必须 true（D6）。
- **损坏输入 / 边界拒绝规则**：
  - 改角色时 `existingUser.Roles` 为空（存量未回填）→ 镜像 = `DeriveRoles(level, iamRole, [newRole])`（不得写空集合，也不得写 `null`）；
  - IAM 角色同步失败（`roleErrors` 非空）→ 本地镜像仍按「已命令的 ADD-only 结果」写并保留 `role_errors`，不得静默跳过镜像写入；
  - 同步路径取不到 `functional_roles` 且本地镜像非空 → 不覆盖（保留旧镜像），只允许在镜像为空时按关系角色回填；
  - 镜像值为 `nil` 时序列化为 `[]`（禁止 `null`）；
  - 扫描器遇到无法解析写目标的 `<m>["role"]` / `<m>["roles"]` / map 字面量键 → 记入 `UNRESOLVED` 段；其中表达式为 `.Primary` / `.All` / 业务角色字面量者计入 `UNRESOLVED_DERIVED`（必须为 0），避免「解析不到 = 漏判」。
- **工具盲区（必须在 Work Summary 记录人工复核结论）**：
  - jsonb 形态必须运行期（`jsonb_typeof`）验证，静态只能证写法存在；
  - `TUNELOOP_DB_SIMPLE_PROTOCOL=1` 是裸切片负例（`22P02`）生效的前提；未启用时负例断言改为「裸切片写入未产生 array」；
  - 「同块」以 D9 的「同文件同函数同目标 + 唯一最近配对（≤15 行）」口径判定：Go 复合字面量的花括号使裸花括号深度不可靠（`merchant.go` 的 `"role":` 在字面量内、其镜像调用在字面量外的同一语句块），故不用裸 brace depth 作为判据；
  - 扫描面 = `backend/handlers/*.go`（排除 `_test.go`）；`backend/services` / `backend/models` / `backend/database` / `backend/middleware` / `backend/testutil` 不在扫描面，须用同形态 grep 人工复核（上轮结论：仅 `models.SiteMember` 钩子与测试 seed）；
  - `frontend-pc` 读侧不在本单（#2626 R4 已覆盖）。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | `WRITE_SITES` 口径 = **写点**（语句级），不是文件级；建号初始化 3 点入 allowlist（`ALLOWLIST_ENTRIES=3`），理由「建号初始化，值确定且读侧有回退链；镜像由后续 sync / 改角色刷新」，ref = #2626 D1/D7 | Architect | 本计划锁定 | 若审计要求一并收口 → 回 Architect（写点变 11，需重估 size） |
| D2 | R7 序列化实现 = `backend/handlers/user_roles_jsonb.go` 的 `userRolesExpr([]string)` + `setUserRolesMirror(map, []string)`（`gorm.Expr("?::jsonb", json)`，`nil → []`），4 个 map 写点全部走它；不复制 `siteMemberRolesExpr` 的第二份逻辑（同语义、不同表） | Architect | 本计划锁定 | 若要求共用同一 helper 覆盖 `site_members` → 回 Architect |
| D3 | R8 镜像来源 = **IAM ADD-only 结果集**（`UpdateUserRoleInOrgWithToken` + `AssignRoleTemplateToUserWithToken(newRole)`，无 unassign API）→ 镜像 = 本地既有镜像 ∪ {newRole}，主角色由 `DeriveRoles` 产出；不新增 IAM 读回依赖（`external:HiJohns/beaconiam#518` 落地前列表/详情无 `functional_roles`） | Architect | 本计划锁定 | 若要求「以 IAM 实时读回为唯一来源」→ 阻塞，需 beaconiam#518 先落地 |
| D4 | R9 采 `SYNC_SKIPS_NONEMPTY_MIRROR_OVERWRITE=1`（审计二选一中的第二项）：取不到 `functional_roles` 时不得用关系角色覆盖非空镜像；`SYNC_USES_FUNCTIONAL_ROLES=1` 待 `external:HiJohns/beaconiam#518` 落地后解冻，不在本单 | Architect | 本计划锁定 | 若 Owner 要求第一项 → 跨仓前置，回 Architect |
| D5 | 读侧回退链按**已实现口径**登记（`roles → role → site_role → merchant_role`），#2626 D1 文本里的「IAM 实时查询」段不在本单；本单只在 Work Summary 与本节登记该偏离，不改代码 | Architect | 本计划锁定 | 若审计要求实现 IAM 实时查询 → 回 Architect（跨仓前置） |
| D6 | 执行前置：#2626 **已合入 `origin/develop`**（`git merge-base --is-ancestor origin/issue-2626 origin/develop` = true）；未满足则 `/work` HOLD（禁止在 #2626 分支上叠加、禁止 cherry-pick） | Architect | 本计划锁定 | HOLD（不阻塞批次其余任务） |
| D7 | #2626 的 Accepted Plan / 证据 / `scripts/verify-2626.sh` **冻结**：本单以自己的 R2/R7/R8/R9/R10/R11/R12 承接修正口径 | Architect | 本计划锁定 | 若要求回改 #2626 产物 → 回 Architect |
| D8 | **写点唯一定义**：表范围 `users`；形态白名单 5 种 = ① field-assign（`<ident>.Role` / `<ident>.Roles`，`<ident>` 解析为 `models.User`）② map-assign（`<m>["role"]` / `<m>["roles"]` / `setUserRolesMirror(<m>, …)`，`<m>` 经 `db.Model(&models.User{}).Updates(<m>)` 解析）③ map-literal-key（`<m> := map[string]interface{}{…}` 内的 `"role"` / `"roles"` 键）④ inline-map-literal（`Updates(map[string]interface{}{…})` 内联字面量，含跨行）⑤ struct-literal-key（`models.User{…}` 内 `Role:` / `Roles:`，含非字面量表达式）。登记键 = `path` + `form` + 同 path/form 内 occurrence index（行号不入键）；登记集合 = **ROLES 8 + ROLE 8**（delta-only 点标 `delta_only=1`）；断言 `WRITE_SITES_ENUM=8`、`ROLE_SITES_ENUM=8`、`UNREGISTERED=0`、`STALE=0`（出现第 9 点或消失即红）；`UNRESOLVED_DERIVED=0`（解析不到目标的写点中不得出现派生表达式） | Architect | 本计划锁定 | 若审计要求把 `site_members.roles` 一并纳入 → 回 Architect（跨表口径另立） |
| D9 | **「同源」判定**：role 写表达式必须匹配 `<sym>.Primary`；配对 roles 写必须匹配 `<sym>.All`（或 `setUserRolesMirror(target, <sym>.All)`），两侧 `<sym>` 必须相同；配对范围 = 同文件 + 同函数 + 同写目标（map 变量 / struct 字面量实例 / 字段接收者）+ 该目标**唯一最近**的 roles 写且行距 ≤15（「同块」的操作化定义，理由见工具盲区）。`delta_only` 豁免 = ROLE registry 标 `delta_only=1` **且** 同函数存在守卫行 `if len(existingUser.Roles) == 0 {` **且** 同函数存在 `<sym>.All` 的 roles 写；豁免计入 `DELTA_ONLY_EXEMPT=1`。`MIRROR_SOURCE_DERIVE_ONLY` 口径 = 「登记集合内 8 个 roles 写点的 source_kind 均为 `DeriveRoles`」，不声称全仓唯一（`site.go` / `site_member_common.go` 内联字面量按 D1 allowlist 处理） | Architect | 本计划锁定 | 若审计要求裸花括号块级配对 → 回 Architect（`merchant.go` 合法配对会误红） |
| D10 | R8 读回**只断言列事实**：token = `MIRROR_COLUMN_CONTAINS_SITE_ADMIN` / `MIRROR_COLUMN_CONTAINS_SITE_MEMBER`；不再使用 `READBACK_PREFERS_MIRROR`；读路径解析（`GetStaffUser` / `resolveInitialRole`）明确不在本单（#2626 R4 覆盖，D5 已登记） | Architect | 本计划锁定 | 若审计要求必须经 `GetStaffUser` 读回 → 回 Architect（需扩面到读侧） |
| D11 | 契约 token 计算化：`ROLE_ASSIGN_WITHOUT_MIRROR` / `MIRROR_SOURCE_DERIVE_ONLY` / `WRITE_SIDE_SECOND_ASSIGNMENT` 只允许由 `scripts/verify-2647.sh` 扫描计算写入 artifact；`backend/handlers/user_roles_mirror_2647_test.go` 内删除这三项的常量 `t.Logf`；`HARDCODED_TOKEN_HITS` 统计 `_test.go` 中 `t.Logf("<TOKEN>=` 常量输出 | Architect | 本计划锁定 | 若审计要求保留测试输出 → 回 Architect |

## Out of Scope

- `site.go` / `site_member_common.go` 的 3 个建号初始化写点收口（allowlist，见 D1）。
- `site_members.roles` / `merchant_members.role` 写点（不在 D8 表范围；`siteMemberRolesExpr` 归 #2475 口径）。
- IAM 列表/详情接口补 `functional_roles`（跨仓 `external:HiJohns/beaconiam#518`；`SYNC_USES_FUNCTIONAL_ROLES` 由此解冻）。
- 读侧解析（`GetStaffUser` / `resolveInitialRole`）与 IAM 实时查询回退段（D5 / D10 登记，不改代码）。
- `users.role` 删列（#2626 D7 三步走）。
- 前端读侧改动（#2626 R4 已覆盖）。
- `users.tenant_id` / 角色历史脏值回填（#2527 族）。
- #2626 的 Accepted Plan、`docs/evidence/2626/*`、`scripts/verify-2626.sh`（冻结，D7）。
- 全量 `go test ./...` 作为合同行（由批次 gate / P5 baseline 差分承担）。
- 预生产真机复验（由 closing 时的 `[Ops-Followup of #2647]` 承接）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（机器可判定） | 负例 |
|---|---|---|---|---|---|
| R2 | 修后工作树 + 合成负例文件（`updates["role"] = roleVar` 变量形态、内联 `Updates(map[string]interface{}{"role": …})`） | `bash scripts/verify-2647.sh r2`（语句级写点扫描 + 双登记集合等值 + 同源配对 + allowlist 校验 + 负例自检） | `docs/evidence/2647/R2-write-sites.txt` | 13 个 token 全绿；每个 SITE/ROLE_SITE 行含 `file:line form=… expr=… source=…(<kind>) paired_with=… same_source=0/1` | 删掉改角色分支的镜像写、或追加第二处只写 role（`expr=newRole`）、或新增内联 `Updates(map…{"role": …})` → `ROLE_ASSIGN_WITHOUT_MIRROR>0` 或 `ROLE_SITES_UNREGISTERED>0` → FAIL |
| R7 | 一次性 PG + 目标用户（`roles=["site_member"]`）→ 改角色 `site_admin`；另一用例注入裸 `[]string` 写入作负例 | `PUT /api/users/:id`（`StaffHandler.UpdateUser`）+ `userRolesExpr` 直调 | `docs/evidence/2647/R7-users-roles-jsonb.txt` | `USERS_MIRROR_JSONB_EXPR=4`、`USERS_MIRROR_RAW_SLICE=0`、`JSONB_TYPE_IS_ARRAY=1`、`JSONB_IS_NULL=0`、`RAW_SLICE_WRITE_ERROR=1` | 任一 map 写点回到裸切片或 `jsonb_typeof` 非 `array` → FAIL |
| R8 | 一次性 PG + fake IAM；目标用户 `role=site_member`、`roles=["site_member"]` → 请求 `{"role":"site_admin"}` | `PUT /api/users/:id`（`StaffHandler.UpdateUser`） | `docs/evidence/2647/R8-role-change-mirror.txt` | `HTTP=200`、`MIRROR_PRIMARY=site_admin`、`MIRROR_COLUMN_CONTAINS_SITE_ADMIN=1`、`MIRROR_COLUMN_CONTAINS_SITE_MEMBER=1`、`IAM_ASSIGN_CALLS=1`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`（`TOKEN_SOURCE=scan`）、`TEST_EXIT=0` | 只写 role 不写 roles → `MIRROR_COLUMN_CONTAINS_SITE_ADMIN=0` → FAIL；token 从测试日志取（`TOKEN_SOURCE=test`）→ FAIL |
| R9 | 一次性 PG + fake IAM 列表（关系角色 `STAFF`、无 `functional_roles`）；本地镜像 `["repair_technician","site_member"]` | `POST /api/iam/users/sync`（`IAMProxyHandler.SyncUsers`）+ 静态来源扫描 | `docs/evidence/2647/R9-mirror-source.txt` | `MIRROR_SOURCE_DERIVE_ONLY=1`、`WRITE_SIDE_SECOND_ASSIGNMENT=0`、`SYNC_SKIPS_NONEMPTY_MIRROR_OVERWRITE=1`、`SYNC_DEGRADES_NONEMPTY_MIRROR=0`、`SYNC_CONFLICTS=0`、`SYNC_WRITES_SUCCEEDED=1` | 同步用关系角色覆盖非空镜像（`SYNC_DEGRADES_NONEMPTY_MIRROR=1`）或登记集合内出现非 `DeriveRoles` 来源 → FAIL |
| R10 | 红样：删掉 `UpdateUser` 的 `setUserRolesMirror` 块（临时树）；绿样：真实树 | `bash scripts/verify-2647.sh r10` | `docs/evidence/2647/R10-r2-redgreen.txt` | `RED_ROLE_WITHOUT_MIRROR>0`、`GREEN_ROLE_WITHOUT_MIRROR=0`、`REDGREEN_OK=1` | 红样不红 → FAIL |
| R11 | 修后树 + ROLE/ROLES 双登记清单 + 常量注入负例（临时树） | `bash scripts/verify-2647.sh r11` | `docs/evidence/2647/R11-token-provenance.txt` | `TOKEN_SOURCE_ENUM=8`、`TOKEN_ROLE_SOURCE_ENUM=8`、`TOKEN_SOURCE_UNREGISTERED=0`、`HARDCODED_TOKEN_HITS=0`、`PROVENANCE_FILE=1` | 任一写点无 source 行、或 `_test.go` 出现 `t.Logf("ROLE_ASSIGN_WITHOUT_MIRROR=` 常量 → FAIL |
| R12 | 红样：`user_staff.go` 在 `setUserRolesMirror` 之后追加 `updates["role"] = newRole`（同函数同 map）；绿样：未注入树 | `bash scripts/verify-2647.sh r12` | `docs/evidence/2647/R12-role-write-injection.txt` | `R12_INJECT_EXIT=1`、`R12_CLEAN_EXIT=0`、`INJECTION_CLEANED=1` | 注入后门禁仍 exit 0 → FAIL（谓词对 injA 形态免疫） |

### Assertions（token 明细）

- R2：`WRITE_SITES_ENUM=8`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`ROLE_SITES_ENUM=8`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_EXEMPT=1`、`UNRESOLVED_DERIVED=0`、`R2_NEGATIVE_CONTROL_VAR=1`、`ALLOWLIST_ENTRIES=3`、`ALLOWLIST_UNLINKED=0`；`WRITE_INLINE_LITERAL=0`（roles 侧不得出现内联数组/字符串表达式）。
- R8 的 `ROLE_ASSIGN_WITHOUT_MIRROR` 必须与 R2 同源同值（同一扫描函数、同一份登记集合），artifact 内标注 `TOKEN_SOURCE=scan`。
- R11 的 `HARDCODED_TOKEN_HITS` 统计 `_test.go` 中 `ROLE_ASSIGN_WITHOUT_MIRROR=` / `MIRROR_SOURCE_DERIVE_ONLY=` / `WRITE_SIDE_SECOND_ASSIGNMENT=` 三个 token 的常量 `t.Logf`；注入常量后必须 >0（负例在临时树自检）。
- 通用 provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`。
- 负例（跨行）：任何 artifact 出现「镜像为 null 视为空」「用关系角色覆盖非空镜像」「同函数同 map 存在镜像写即算配对」的语义 → FAIL。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2647/R2-write-sites.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2647/R7-users-roles-jsonb.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2647/R8-role-change-mirror.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2647/R9-mirror-source.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2647/R10-r2-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2647/R11-token-provenance.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2647/R12-role-write-injection.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 管理员改角色后编辑页仍显示旧角色 | `UpdateUser` 只写 `users.role`，不写 `users.roles` | 改角色点未纳入收口，文件级扫描算作已收口 | 文件级 `derive_calls>0`；无「写→读」一致用例 | `site.go` / `site_member_common.go` 建号初始化 | handler 写侧 + 运行期用例 | R8 先红（读回旧角色）后绿 | R2 双登记集合 + `ROLE_ASSIGN_WITHOUT_MIRROR=0` |
| 同一缺陷换到「函数级」载体继续逃逸 | 同函数同 map 追加第二处只写 role | 配对谓词只有「存在任一镜像写」 | 只测字面量形态，不测表达式来源 | 所有 map 写点 | 扫描器（D9） | R12 注入必红 | 同源符号 + 双登记集合等值 |
| `users.roles` map 写入报 `42804` 或写成字符串 | 裸 `[]string` 塞进 `map[string]interface{}` | GORM map 更新不经 serializer | 静态 grep 只证写法存在，不验落库形态 | `merchant.go` / `iam_callback.go` / `iam_proxy.go` | 统一 helper（`?::jsonb`） | R7 `JSONB_TYPE_IS_ARRAY` 红绿 | 单一 helper + 运行期 `jsonb_typeof` 断言 |
| 同步后多角色丢失（`repair_technician` 消失） | 列表接口无 `functional_roles`，同步以关系角色覆盖 | 输入缺失时仍整体覆盖 | 无「非空镜像 + 未知 functional_roles」用例 | 其它 IAM 拉取路径（回调/代理） | 同步写侧（不覆盖非空） | R9 `SYNC_DEGRADES_NONEMPTY_MIRROR` 红绿 | 未知不改 + D4 口径 |
| token 永远「正确」但门禁是盲的 | 测试内常量 `t.Logf` 打印契约 token | token 无计算来源 | 只 grep artifact 文本 | 所有静态验收 token | 扫描器 + 测试 | R11 `HARDCODED_TOKEN_HITS` 红绿 | D11 计算化 + 负例注入 |
| 负例不覆盖变量/内联/struct 写法 | 只注入字面量负例 | 断言器形态盲 | 只有字面量负例 | 扫描类验收全部 | 扫描器（`r2`） | `R2_NEGATIVE_CONTROL_VAR` 与 R12 红绿 | 5 形态穷举 + 注入回归 |
| 建号用户 `roles=[]` 靠读侧兜底掩盖 | CreateSite / addMembers 初始化只写 `role` | 建号点未收口 | 无初始化形态用例 | `merchant_member.go` 建缓存 | allowlist（D1）+ 读侧回退 | R2 `ALLOWLIST_ENTRIES=3` 登记 | allowlist 带理由与 ref |
| 归因错到前端 | 只改读侧集合优先 | 症状出现在 UI | 无服务端写→读用例 | 其它缓存镜像字段 | 写侧而非读侧 | R8 服务端列事实 | 写侧为唯一修复层 |
| 证据指向不存在的读路径 | 用裸 SQL 直读列却命名为「镜像优先读回」 | token 名超出证据能力 | 无人核对 token 语义与调用 | 所有读侧断言 | 计划口径（D10） | 改名后不可再误读 | token 名 = 实际证据粒度 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R2 | `bash scripts/verify-2647.sh r2` | `docs/evidence/2647/R2-write-sites.txt` | exit 0；grep `WRITE_SITES_ENUM=8`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`ROLE_SITES_ENUM=8`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_EXEMPT=1`、`UNRESOLVED_DERIVED=0`、`R2_NEGATIVE_CONTROL_VAR=1`、`ALLOWLIST_ENTRIES=3`、`ALLOWLIST_UNLINKED=0` | PASS | 追加第二处只写 role（`expr=newRole`）或新增内联 `Updates(map[string]interface{}{"role": …})` → `ROLE_SITES_ENUM=9` 且 `ROLE_ASSIGN_WITHOUT_MIRROR>0` → FAIL | dev |
| R7 | `bash scripts/verify-2647.sh r7` | `docs/evidence/2647/R7-users-roles-jsonb.txt` | exit 0；grep `USERS_MIRROR_JSONB_EXPR=4`、`USERS_MIRROR_RAW_SLICE=0`、`JSONB_TYPE_IS_ARRAY=1`、`JSONB_IS_NULL=0`、`RAW_SLICE_WRITE_ERROR=1` | PASS | 任一 map 写点回到裸切片（`USERS_MIRROR_RAW_SLICE>0`）或 `jsonb_typeof` 非 array → FAIL | dev |
| R8 | `bash scripts/verify-2647.sh r8` | `docs/evidence/2647/R8-role-change-mirror.txt` | exit 0；grep `HTTP=200`、`MIRROR_PRIMARY=site_admin`、`MIRROR_COLUMN_CONTAINS_SITE_ADMIN=1`、`MIRROR_COLUMN_CONTAINS_SITE_MEMBER=1`、`IAM_ASSIGN_CALLS=1`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`TOKEN_SOURCE=scan`、`TEST_EXIT=0` | PASS | 只写 role 不写 roles（`MIRROR_COLUMN_CONTAINS_SITE_ADMIN=0`）或 token 来自测试日志（`TOKEN_SOURCE=test`）→ FAIL | dev |
| R9 | `bash scripts/verify-2647.sh r9` | `docs/evidence/2647/R9-mirror-source.txt` | exit 0；grep `MIRROR_SOURCE_DERIVE_ONLY=1`、`WRITE_SIDE_SECOND_ASSIGNMENT=0`、`SYNC_SKIPS_NONEMPTY_MIRROR_OVERWRITE=1`、`SYNC_DEGRADES_NONEMPTY_MIRROR=0`、`SYNC_CONFLICTS=0`、`SYNC_WRITES_SUCCEEDED=1` | PASS | 同步覆盖非空镜像（`SYNC_DEGRADES_NONEMPTY_MIRROR=1`）或登记集合内出现非 `DeriveRoles` 来源 → FAIL | dev |
| R10 | `bash scripts/verify-2647.sh r10` | `docs/evidence/2647/R10-r2-redgreen.txt` | exit 0；grep `RED_ROLE_WITHOUT_MIRROR>0`、`GREEN_ROLE_WITHOUT_MIRROR=0`、`REDGREEN_OK=1` | PASS | 红样不红（`RED_ROLE_WITHOUT_MIRROR=0`）→ FAIL | dev |
| R11 | `bash scripts/verify-2647.sh r11` | `docs/evidence/2647/R11-token-provenance.txt` | exit 0；grep `TOKEN_SOURCE_ENUM=8`、`TOKEN_ROLE_SOURCE_ENUM=8`、`TOKEN_SOURCE_UNREGISTERED=0`、`HARDCODED_TOKEN_HITS=0`、`PROVENANCE_FILE=1` | PASS | 常量 `t.Logf` 残留（`HARDCODED_TOKEN_HITS>0`）或写点缺 source 行（`TOKEN_SOURCE_UNREGISTERED>0`）→ FAIL | dev |
| R12 | `bash scripts/verify-2647.sh r12` | `docs/evidence/2647/R12-role-write-injection.txt` | exit 0；grep `R12_INJECT_EXIT=1`、`R12_CLEAN_EXIT=0`、`INJECTION_CLEANED=1` | PASS | 注入后门禁仍 exit 0（`R12_INJECT_EXIT=0`）→ FAIL | dev |

### Workload

- Size: L
- Basis: 6 个 Go 实现/改造文件（`user_roles_jsonb.go` 新增 + `user_staff.go` / `iam_proxy.go` / `iam_callback.go` / `merchant.go` / `merchant_member.go`）+ 1 个测试文件 + 1 个证据脚本（r2 重写 + r9 扩形 + r10 保留 + r11 扩 token + r12 新增）+ 7 条证据行（R2/R7/R8/R9/R10/R11/R12）+ 前置依赖（#2626 合并）
- Confidence: medium（R7 负例依赖 `TUNELOOP_DB_SIMPLE_PROTOCOL=1`；R9 采「未知不改」口径，`functional_roles` 跨仓补齐另立 beaconiam#518）

### Files（变更文件清单）

- `backend/handlers/user_roles_jsonb.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/iam_proxy.go`
- `backend/handlers/iam_callback.go`
- `backend/handlers/merchant.go`
- `backend/handlers/merchant_member.go`（**无需改动**：`models.User` struct 字面量走 GORM serializer，已计入 D8 写点登记 struct-literal #1/#2；保留在清单仅为登记可追溯）
- `backend/handlers/user_roles_mirror_2647_test.go`
- `scripts/verify-2647.sh`
- `docs/evidence/2647/R2-write-sites.txt`
- `docs/evidence/2647/R7-users-roles-jsonb.txt`
- `docs/evidence/2647/R8-role-change-mirror.txt`
- `docs/evidence/2647/R9-mirror-source.txt`
- `docs/evidence/2647/R10-r2-redgreen.txt`
- `docs/evidence/2647/R11-token-provenance.txt`
- `docs/evidence/2647/R12-role-write-injection.txt`
- `docs/evidence/2647/evidence.json`
- `docs/evidence/2647/plan.md`
- `docs/evidence/2647/pre-ready-2647.json`

## Dependencies

- #2626

### 依赖与关联说明（非硬依赖）

- **硬前置 #2626**：已 `status:done` 且**已合入 `origin/develop`**（`git merge-base --is-ancestor origin/issue-2626 origin/develop` = true，`backend/services/role_derive.go` 与 `backend/database/migrations/20261128001_users_roles_mirror_2626.up.sql` 均在 develop）。Rev.2 该节残留的「#2626 未合入 → /work 必须 HOLD」为 stale 文本，本版已更正；D6 的开工校验仍保留（任一不满足 → HOLD 并在 Work Summary 记录）。
- **跨仓回链**：`external:HiJohns/beaconiam#518`（`GET /api/v1/users?include_orgs=true` 的 `organizations[].functional_roles` 字段已声明但恒未赋值 → tuneloop `SyncUsers` 取不到功能角色集合）。该单**不阻塞本单**（D4 采「未知不改」），落地后解冻 `SYNC_USES_FUNCTIONAL_ROLES=1`。放置在 `###` 小节而非 `## Dependencies` 的原因：plan-lint 的依赖块只接受纯数字形式（`E_DEPENDENCY_PARSE`），本单在 beaconiam#518 未落地时仍可执行，故不登记为硬依赖。
- **Round 2 失败项分工**：失败项 1（改角色不写镜像）→ R8；失败项 2（同步降级）→ R9；失败项 3（jsonb 形态 + 吞错）→ R7（吞错修复随 helper 落地：`merchant.go` / `iam_callback.go` 必须检查 `Updates` 返回值）；失败项 4（D1 回退链偏离）→ D5 登记；失败项 5（建号初始化）→ D1 allowlist。
- **Round 2 审计 Bug 映射**：Bug 1（配对粒度）→ D9 + R12；Bug 2（token 自证）→ D11 + R8/R11 修订；Bug 3（role 枚举面）→ D8 五形态 + `ROLE_SITES_ENUM`；Bug 4（读回入口）→ D10 改名；Bug 5（登记缺口）→ 本节 + Files 注记 + D8/D9。
- **关联**：`#2505`（`functional_roles` 集合端点 / unassign 缺失）、`#2580`（role 缓存多选）、`#2527`（缓存回填）。
- **部署侧**：无 DDL、无迁移、无 API 契约变更（`roles[]` 已在 #2626 的 `docs/spec/api/api.md` 登记）；预生产真机复验归 closing 时的 `[Ops-Followup of #2647]`。

*Model: DeepSeek V4.1 Flash 1017*

