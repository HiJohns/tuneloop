## Accepted Plan — #2703 [Bug] users.roles 镜像几乎全空 + 编辑页只显示单角色

Tags: bug code:go code:frontend-pc

来源：`#2647` 预生产复测（1.0.106 / `302b8942b`）发现 `users.roles` 镜像 66/67 为空；`#2647`（Round 2 增量验收）已 `status:done`，本单承接其遗留的数据层缺口。**前端多选编辑**（`Select mode="multiple"` + IAM 集合同步）已由 `#2580`（`status:holdon`，等 `#2506` 合入）承载，本单不重复实现，只补「展示全部角色」。

**Rev.2（2026-11-30，needMore 补计划）**：R4 的 `USERS_MIRROR_PRIMARY` 期望由 `repair_technician` **修正为 `site_admin`**（Verification Matrix、G0 Golden Acceptance、Evidence Contract 三处同源行同步）。依据：`DeriveRoles` 的 D4 优先级 `merchant_admin > site_admin > repair_technician > merchant_staff > site_member`（`backend/services/role_derive.go:56-62`）+ `#2647 R8` 既有断言 `require.Equal("site_admin", role)`（`backend/handlers/user_roles_mirror_2647_test.go:112`）——新角色 `site_admin` 进入 baseline 后必然成为主角色，原期望与唯一派生点互斥。R4 其余 token 不变；R4 的判据强度由 `USERS_MIRROR_ROLES=repair_technician,site_member,site_admin` / `USERS_MIRROR_COUNT=3` / `OLD_SINGLE_MIRROR=0` 承担（证明基线含既有集合、不降级）。

### 根因（代码为据，`origin/develop` `643b40f50`，2026-11-30）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 本地**多角色事实**在 `site_members.roles`（jsonb，`#2034`/`#2482` 的集合语义，`BeforeCreate` 保证非 NULL），预生产 11 条 active 行**全部**非空 | `backend/models/models.go:1086,1093-1104`；预生产只读盘点 `SM_ACTIVE_ROWS=11 / SM_ROLES_NONEMPTY=11` |
| 2 | 员工详情**从不读** `site_members.roles`：membership 查询只 `Select("sm.site_id, s.name AS site_name, sm.role, s.org_id")`（单值 `role`） | `backend/handlers/user_staff.go:1152` |
| 3 | 详情响应 `roles` 由 `mirrorRolesForRead(user.Roles, user.Role, primary.Role, mm.Role)` 产出：镜像空时**逐个单值回退**，只能得到 1 个角色 | `backend/handlers/user_staff.go:1206,1223-1249` |
| 4 | 前端 `StaffEdit.jsx` 角色是**单选** `Select`，初值 `resolveInitialRole(user)` = `primaryRole(roleSet(user))` → 只显示主角色 | `frontend-pc/src/pages/StaffEdit.jsx:201-208`；`frontend-pc/src/utils/staffForm.js:38-52` |
| 5 | 迁移 `20261128001_users_roles_mirror_2626` **只加列**（`DEFAULT '[]'`），存量行按设计不回填（跨库属部署侧）；镜像写点只在**建号**与**改角色**时触发 → 存量行永久 `[]` | `backend/database/migrations/20261128001_users_roles_mirror_2626.up.sql:10-12`；`grep -rn setUserRolesMirror backend` |
| 6 | 改角色时镜像基线 = `appendUniqueRoles(existingUser.Roles, newRole)`；存量行镜像为空 → 基线为空，IAM 是 ADD-only（不清旧模板），**镜像会把既有功能角色丢掉**（`#2647 R8` 只覆盖「镜像非空」的行） | `backend/handlers/user_staff.go:1425-1426` |
| 7 | 仓库**不存在**任何 `users.roles` 回填工具（`grep -rn "backfill.*roles" backend scripts` 无命中；`backend/tools/` 仅有 `backfill_transit_site_orgs`/`merge_duplicate_accounts`） | `ls backend/tools/` |

**结论**：`users.roles` 空不是「写错」，而是**存量从未回填 + 读路径不消费 `site_members.roles` + 写路径基线在空镜像时退化**三件事叠加。修复 = ①读路径接上本地集合 → ②写基线纳入既有集合 → ③幂等可回滚回填（生成 SQL，由 ops 授权执行）→ ④编辑页展示全部角色。

### 变更点

1. **已知角色码收敛**（`backend/services/role_derive.go`）：新增 `KnownRoleCode(code string) bool` 与 `FilterKnownRoleCodes(roles []string) []string`（trim + 小写 + 去重保序，只保留 7 个规范码：`merchant_admin/site_admin/repair_technician/merchant_staff/site_member/namespace_admin/sys_admin`）。`DeriveRoles` 行为**不变**（仍保序去重全部输入码，避免翻转 `#2626 R1` 表驱动）。
2. **读路径接上本地集合**（`backend/handlers/user_staff.go` `GetStaffUser`）：
   - membership 查询补 `sm.roles::text AS roles_json`（`siteMembership` 增 `RolesJSON`），解析为 `[]string`（trim/去重/去空）；
   - 新增 `resolveStaffRoleSet(mirror []string, siteRoles []string, fallbacks ...string)`：**镜像非空 → 镜像优先**（`#2626 D1` 权威不变）；镜像空 → 主 membership 的 `site_members.roles`（多值）→ 单值回退链（`users.role` → `sm.role` → `merchant_members.role`）；`USER` 等顾客哨兵值不进集合；
   - 响应 `roles` 改用 `resolveStaffRoleSet`；`role` / `site_role` / `site_memberships[]` 结构**不变**（per-site roles 由 `#2580` 消费）。
3. **写基线不退化**（`backend/handlers/user_staff.go` `UpdateUser`）：把现有 `site_members` 行查询（`id, roles::text`，`ORDER BY site_id`）上移到 `roleChanged` 判定之前，基线改为
   `FilterKnownRoleCodes(appendUniqueRoles(existingUser.Roles, existingUser.Role, <site_members.roles 逐行>, newRole))`，
   再经 `services.DeriveRoles("", services.ToIAMRole(newRole), baseline)` 派生 `role` + `roles`（唯一派生点不变，`#2647 R9` 静态登记不变）。
4. **幂等回填（读库 → 生成 SQL，不在 Go 里写库）**：
   - `backend/services/user_roles_backfill.go`（新）：`PlanUserRolesBackfill(db)`（只读聚合 `site_members.roles/role` + `merchant_members.role` + `technician_profiles`→`repair_technician` + `users.role`，经 `FilterKnownRoleCodes` + `DeriveRoles` 得 `desired.All/Primary`；`NeedsUpdate` 按**集合**比较；无员工身份 → `SkipNoStaff`；desired 为空 → 拒绝生成）+ `RenderUserRolesBackfillSQL(plan)`（纯函数，返回 `up`/`down` 两条**单语句** `UPDATE ... FROM (VALUES ...) WHERE (...) IS DISTINCT FROM (...)`，按 `user_id` 排序保证确定性；`down` 用 before-image 还原）。
   - `backend/tools/backfill_user_roles/main.go`（新，薄 CLI）：默认 dry-run（只读 + 打印计数），`-out <dir>` 写 `up.sql`/`down.sql`；**不挂任何启动路径**（与 `backfill_transit_site_orgs` 同形）。实际 `psql -f up.sql` 由 ops 在 Owner 授权后执行（DB 写红线，见 Out of Scope）。
5. **编辑页展示全部角色**（`frontend-pc/src/utils/staffForm.js` + `frontend-pc/src/pages/StaffEdit.jsx`）：新增 `ROLE_LABELS`（LabelPolicy 单一 owner）与 `describeRoleSet(user)`（`roleSet` → 中文标签 → 以 ui.md 既有约定 ` · ` 连接；空集合返回 `—`）；`StaffEdit.jsx` 角色项 `extra` 渲染 `当前角色集合：<describeRoleSet(editingUser)>`。编辑控件保持单值主角色（多选编辑归 `#2580`）。
6. **文档同步**（`docs/spec/ui/ui.md`）：在 `#2462 角色列与编辑页预填口径` 下补一行「编辑页角色项展示全部角色集合（来源成员关系多值集合，` · ` 连接；主角色 = 可编辑单值）」。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/user_staff_role_set_2482_test.go:159-198` | 改主角色后 `site_members.roles` = `["site_admin","repair_technician"]` | **保持** | 本单只改 `users.roles` 基线；`mergeSiteMemberRoles` 语义与写入不动 |
| `backend/handlers/user_roles_mirror_2647_test.go:101-150`（R8） | 镜像含 `site_admin` + `site_member`（fixture 无 `site_members` 行） | **保持** | 基线新增项为空集合，结果同旧 |
| `backend/handlers/personnel_detail_scope_2526_test.go:225-252` | 保存后 `users.name` 落库、跨租户 404 | **保持** | 不改写字段与可见性 |
| `frontend-pc/src/utils/staffForm.test.js` | `resolveStaffFormMode` / `resolveInitialRole` 既有用例 | **保持**（新增 `describeRoleSet` 用例） | 只新增纯函数，不改既有初值口径 |
| **合计翻转既有断言：0 处** | — | — | 新增合同行负责新语义 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 已知角色码收敛（顾客哨兵/历史码不入镜像） | `backend/services/role_derive.go` `backend/services/role_derive_2703_test.go` | `bash scripts/verify-2703.sh r1` | 6 组输入：规范多值 / 大小写+空白+去重 / `USER`+`user`+`customer` / `STAFF`+`Manager`+`Staff`+`WORKER` / 平台+商业模式 / 空集合 | backend（纯函数） | `CASE1_LEN=2`、`CASE2_LEN=1`、`CASE3_LEN=0`、`CASE4_LEN=0`、`CASE5_ORDER=1`、`CASE6_LEN=0`、`FILTER_FAIL=0` | R1 |
| R2 回填计划 + 生成 SQL 幂等/可回滚 | `backend/services/user_roles_backfill.go` `backend/services/user_roles_backfill_2703_test.go` `backend/tools/backfill_user_roles/main.go` | `bash scripts/verify-2703.sh r2` | 4 个 seed：多角色空镜像 / 直属+师傅空镜像 / 纯顾客 `USER` 无身份 / 已一致行 | backend（PG 一次性库） | `PLAN_ROWS=4`、`PLAN_NEEDS_UPDATE=2`、`PLAN_SKIP_NO_STAFF=1`、`PLAN_NOOP=1`、`U1_DESIRED=site_member,repair_technician`、`U2_DESIRED=merchant_staff,repair_technician`、`SQL_HAS_DISTINCT_WHERE=1`、`SQL_UP_SORTED=1`、`APPLY_FIRST_ROWS=2`、`APPLY_SECOND_ROWS=0`、`IDEMPOTENT=1`、`ROLLBACK_ROWS=2`、`ROLLBACK_IDEMPOTENT=1`、`U4_UNTOUCHED=1`、`NEG_EMPTY_DESIRED_WRITTEN=0` | R2 |
| R3 详情读路径返回成员关系多角色（镜像空也可得全集，且只读不回写） | `backend/handlers/user_staff.go` `backend/handlers/user_staff_roles_2703_test.go` | `bash scripts/verify-2703.sh r3` | 目标行 `users.roles=[]` + `site_members.roles=["site_member","repair_technician"]`；镜像非空对照组；纯顾客负例 | backend（router + PG） | `DETAIL_HTTP=200`、`DETAIL_ROLES_COUNT=2`、`DETAIL_HAS_SITE_MEMBER=1`、`DETAIL_HAS_REPAIR=1`、`DETAIL_PRIMARY=repair_technician`、`MIRROR_WINS_COUNT=1`、`MIRROR_WINS_VALUE=site_admin`、`READ_NO_WRITEBACK=1`、`NEG_CUSTOMER_ROLES_COUNT=0` | R3 |
| R4 改角色时镜像基线含既有集合（不降级） | `backend/handlers/user_staff.go` `backend/handlers/user_staff_roles_2703_test.go` | `bash scripts/verify-2703.sh r4` | 目标行 `users.roles=[]`、`users.role=repair_technician`、两个网点 membership（`[site_member,repair_technician]` / `[site_member]`）、`iam_sub` 为空；请求 `{"role":"site_admin"}` | backend（router + PG） | `UPDATE_HTTP=200`、`USERS_MIRROR_ROLES=repair_technician,site_member,site_admin`、`USERS_MIRROR_PRIMARY=site_admin`、`USERS_MIRROR_COUNT=3`、`SITE_A_ROLES=site_admin,repair_technician`、`SITE_B_ROLES=site_admin`、`OLD_SINGLE_MIRROR=0` | R4 |
| R5 编辑页展示全部角色（标签单一 owner + 构建 + 文档） | `frontend-pc/src/utils/staffForm.js` `frontend-pc/src/pages/StaffEdit.jsx` `docs/spec/ui/ui.md` | `bash scripts/verify-2703.sh r5` | `roles=["site_member","repair_technician"]` / 空集合 / 历史 `STAFF` 三组 fixture；PC 生产构建 | PC | `NODE_TEST_EXIT=0`、`NODE_TEST_FAIL=0`、`DESCRIBE_ROLE_MULTI=成员 · 维修师傅`、`DESCRIBE_ROLE_EMPTY=—`、`DESCRIBE_ROLE_LEGACY=成员`、`EDIT_USES_DESCRIBE=1`、`EDIT_INLINE_ROLEMAP=0`、`LINT_EXIT=0`、`LINT_ERRORS=0`、`PC_BUILD=0`、`UI_DOC_LINE=1` | R5 |
| R6 编译 / vet / 编译冒烟 / 既有镜像回归 | `backend/handlers/user_staff.go` `backend/services/user_roles_backfill.go` | `bash scripts/verify-2703.sh r6` | 修后干净树（fix commit） | backend | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`REGRESSION_EXIT=0` | R6 |

### G0 Golden Acceptance

| 行 | fixture（精确输入/seed） | entry（生产入口） | artifact | 断言（首行 provenance + token） |
|---|---|---|---|---|
| R1 | `TestRoleCodeFilter2703` 的 6 组字面量输入（见矩阵触发状态） | `services.FilterKnownRoleCodes` / `services.KnownRoleCode` | `docs/evidence/2703/R1-role-codes.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false`；`CASE1_LEN=2`、`CASE2_LEN=1`、`CASE3_LEN=0`、`CASE4_LEN=0`、`CASE5_ORDER=1`、`CASE6_LEN=0`、`FILTER_FAIL=0`；末行 `# RESULT=PASS`。负例：任一 `CASE*` 与期望不符（尤其 `CASE3_LEN>0` = 顾客哨兵被写进镜像；`CASE4_LEN>0` = 历史码 `STAFF`/`Manager` 被当规范码）→ FAIL |
| R2 | 一次性 PG（`127.0.0.1:15433`）+ 4 个 seed（U1 网点多角色 / U2 直属+师傅 / U3 纯顾客 / U4 已一致） | `services.PlanUserRolesBackfill` + `services.RenderUserRolesBackfillSQL` + `tools/backfill_user_roles` | `docs/evidence/2703/R2-backfill.txt` | `# build=…# dirty=false`；`PLAN_ROWS=4`、`PLAN_NEEDS_UPDATE=2`、`PLAN_SKIP_NO_STAFF=1`、`PLAN_NOOP=1`、`U1_DESIRED=site_member,repair_technician`、`U2_DESIRED=merchant_staff,repair_technician`、`U1_PRIMARY=repair_technician`、`U2_PRIMARY=repair_technician`、`SQL_HAS_DISTINCT_WHERE=1`、`SQL_UP_SORTED=1`、`APPLY_FIRST_ROWS=2`、`APPLY_SECOND_ROWS=0`、`IDEMPOTENT=1`、`ROLLBACK_ROWS=2`、`ROLLBACK_IDEMPOTENT=1`、`U4_UNTOUCHED=1`、`NEG_EMPTY_DESIRED_WRITTEN=0`；末行 `# RESULT=PASS`。负例：`APPLY_SECOND_ROWS>0`（不可重复执行）、`ROLLBACK_ROWS` 为 0（无回滚，替换占位）、`U3` 被写（纯顾客遭污染）、`PLAN_NOOP` 为 0（已一致行被重写）→ FAIL |
| R3 | PG + `staffRouter2526`/`serveStaff2526`；目标行 `users(role=repair_technician, roles=[])` + `site_members(role=site_member, roles=[site_member,repair_technician])`；对照组 `users.roles=[site_admin]`；负例纯顾客 `role=USER` 无 membership | `GET /admin/staff/:id`（`UserStaffHandler.GetStaffUser`） | `docs/evidence/2703/R3-detail-roles.txt` | `# build=…# dirty=false`；`DETAIL_HTTP=200`、`DETAIL_ROLES_COUNT=2`、`DETAIL_HAS_SITE_MEMBER=1`、`DETAIL_HAS_REPAIR=1`、`DETAIL_PRIMARY=repair_technician`、`MIRROR_WINS_COUNT=1`、`MIRROR_WINS_VALUE=site_admin`、`READ_NO_WRITEBACK=1`、`NEG_CUSTOMER_ROLES_COUNT=0`；末行 `# RESULT=PASS`。负例：角色计数为 1（仍只返回单角色）、`MIRROR_WINS_COUNT` 为 2（镜像优先级被本地集合覆盖）、`READ_NO_WRITEBACK` 为 0（读路径回写镜像）→ FAIL |
| R4 | PG + `PUT /users/:id`（merchant actor）；`users(role=repair_technician, roles=[], iam_sub="")` + 2 条 active membership | `PUT /users/:id`（`UserStaffHandler.UpdateUser`，`roleChanged=true`） | `docs/evidence/2703/R4-mirror-baseline.txt` | `# build=…# dirty=false`；`UPDATE_HTTP=200`、`USERS_MIRROR_ROLES=repair_technician,site_member,site_admin`、`USERS_MIRROR_PRIMARY=site_admin`、`USERS_MIRROR_COUNT=3`、`SITE_A_ROLES=site_admin,repair_technician`、`SITE_B_ROLES=site_admin`、`OLD_SINGLE_MIRROR=0`；末行 `# RESULT=PASS`。负例：镜像计数为 1 或 `OLD_SINGLE_MIRROR` 为 1（基线仍只看空镜像 → 丢既有功能角色）→ FAIL |
| R5 | 三组 `roles` 输入（多角色 / 空 / 历史 `STAFF`）+ `frontend-pc` 生产构建 + `docs/spec/ui/ui.md` 目标行 | `StaffEdit` 角色项（`describeRoleSet` 消费点）+ `npx eslint` + `npm run build` | `docs/evidence/2703/R5-frontend-roles.txt` | `# build=…# dirty=false`；`NODE_TEST_EXIT=0`、`NODE_TEST_FAIL=0`、`DESCRIBE_ROLE_MULTI=成员 · 维修师傅`、`DESCRIBE_ROLE_EMPTY=—`、`DESCRIBE_ROLE_LEGACY=成员`、`EDIT_USES_DESCRIBE=1`、`EDIT_INLINE_ROLEMAP=0`、`LINT_EXIT=0`、`LINT_ERRORS=0`、`PC_BUILD=0`、`UI_DOC_LINE=1`；末行 `# RESULT=PASS`。负例：`EDIT_INLINE_ROLEMAP>0`（页面自写标签映射，第二 owner）、`DESCRIBE_ROLE_MULTI` 少角色或分隔符非 ` · `、`PC_BUILD≠0`、`UI_DOC_LINE` 为 0 → FAIL |
| R6 | 修后干净树（`tmp/gobuild` + `tmp/gocache`） | `go build ./...` / `go vet` / 编译冒烟 / 既有镜像回归 | `docs/evidence/2703/R6-build.txt` | `# build=…# dirty=false`；`BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`REGRESSION_EXIT=0`；末行 `# RESULT=PASS`。负例：任一 `≠0` → FAIL |

### Assertions（G0 语义项）

- 用户面语义：`DESCRIBE_ROLE_MULTI` 必须包含**用户可见中文名**（`成员`、`维修师傅`），不得输出裸码 `site_member`/`repair_technician`；分隔符逐字为 ` · `（`docs/spec/ui/ui.md:681` 既有约定）。
- 镜像优先级：`users.roles` 非空时详情必须返回镜像集合（`MIRROR_WINS_*`），本地集合只在镜像为空时兜底 —— 禁止把读侧兜底变成写侧来源。
- 回填口径：只处理**有员工身份**的行（`site_members`/`merchant_members`/`technician_profiles`/规范 `users.role` 任一）；纯顾客保持 `[]`（`PLAN_SKIP_NO_STAFF`）。
- 计数守恒：`PLAN_NEEDS_UPDATE + PLAN_NOOP + PLAN_SKIP_NO_STAFF = PLAN_ROWS`。
- provenance：每个 artifact 首行三 token 与 `evidence.json` 一致（P14）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R5 | static | 纯前端接线：`frontend-pc` 无测试运行器 → `node --test` 纯函数断言 + 源码结构断言 + PC 构建；Owner 豁免见 D6 |

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop`（`643b40f50`）。开工前 `git fetch origin --prune` 并确认 `git grep -n "resolveStaffRoleSet" origin/develop -- backend` 无命中（本单新增）。
- **预生产只读盘点**（2026-11-30，`tuneloop_pre_snapshot`，仅 `SELECT`）：`USERS_TOTAL=62`、`USERS_ROLES_EMPTY=61`、`USERS_ROLES_NONEMPTY=1`、`STAFF_COHORT=34`（其中 `STAFF_EMPTY_ROLES=33`）、`NON_STAFF=28`（纯顾客，全空）、`SM_ACTIVE_ROWS=11`（`SM_ROLES_NONEMPTY=11`）、`MM_ACTIVE_ROWS=17`、`TECH_PROFILES=8`（`TECH_NO_SITE=6`）、`MAX_MIGRATION=20261128002`。
  - 目标样本 `linwx1978@163.com`：`users.role=repair_technician`、`users.roles=[]`、`site_members.roles=["site_member","repair_technician"]`（另一网点 `["site_member"]`）→ 与 Issue 描述一致。
  - **回填后口径**：员工身份行非空（`33 → 0` 空），纯顾客保持空（`28`），因此 `USERS_ROLES_EMPTY` 期望 `61 → 28`。该值由 ops 执行后回评（见 Out of Scope）。
- **差异核对**：`site_members.roles` 中**无未知码**（`site` = `repair_technician,site_admin,site_member`；`merchant_members` = `merchant_admin,merchant_staff,repair_technician,site_member`），`sm`/`mm` 无空角色行 → 派生不会产生空集合。
- **工具盲区（披露）**：① 静态扫描不能证明未来新增写点仍走 `DeriveRoles`；保障来自 `#2647` 既有登记门 + 本单不新增 Go 写点（回填只生成 SQL）。② 回填 SQL 的「与 IAM 一致」只能由本地成员关系推导保证（IAM 的 `functional_roles` 当前**不对外暴露**，见 `iam_proxy.go:965-970`）；ops 回评时可用 `beaconiam` 库只读 SQL 抽样 3 个账号交叉核对。③ `frontend-pc` 无渲染测试运行器 → R5 用 static + 纯函数测试 + 构建（D6）。
- **重命令前置**：`go build ./...`、`go vet`、`go test`、`npm run build` 均经 `scripts/heavy-run.sh --scope host`（AGENTS #2651）；`scripts/verify-2703.sh` 内统一封装。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 读路径角色集合优先级 | Architect | `users.roles`（非空）→ 主 membership `site_members.roles`（多值）→ 单值回退链（`users.role` → `sm.role` → `merchant_members.role`）；`USER` 哨兵不入集合 | 若要求本地集合优先于镜像 → 回 Architect（会削弱 `#2626 D1` 权威口径） |
| D2 | 镜像集合语义（多网点） | Architect | 一个租户一列：取**所有 active membership 的并集**（按 `site_id` 排序），主角色按 `DeriveRoles` D4 优先级 | 若要求按主网点取单点集合 → 回 Architect |
| D3 | 回填执行方式 | Architect | Go 侧**只读**：计划 + 生成 `up.sql`/`down.sql`（幂等条件更新 + before-image 回滚）；**不在 Go 里写 `users.roles`**，实际执行由 ops 授权后 `psql -f` | 若要求在 Go 内置 `-apply` → 需另立（会新增 `#2647 R9` 写点登记） |
| D4 | 回填范围 | Architect | 只处理「有员工身份」的行；纯顾客/无身份行保持 `[]`；已一致行不重写（`PLAN_NOOP`） | 若要求全表强制重算 → 回 Architect（纯顾客会被写成 `USER`） |
| D5 | 编辑页多选边界 | Architect | 本单只做「展示全部角色」（只读文本）+ 保持单值主角色编辑；多选编辑 + IAM 集合覆盖 = `#2580` | 若要求本单直接多选 → 依赖 `#2506`（未合入），需另立/放行 |
| D6 | R5 证据形态 | Architect | `frontend-pc` 无渲染测试运行器 → `evidence_type: static`（源码结构断言 + `node --test` 纯函数 + 生产构建），**Owner 豁免**（UI static exemption，Architect 授予） | 若审计要求 render → 另立 PC 测试基建 Issue |
| D7 | LabelPolicy owner | Architect | `frontend-pc/src/utils/staffForm.js` 的 `ROLE_LABELS`/`describeRoleSet` 为角色标签唯一 owner；既有内联 `roleMap`（`StaffManagement.jsx:543,554`、`DirectMemberManagement.jsx:18`、`InviteManagement.jsx:25`）为**历史 per-page pin**，迁移随 `#2580` 列表口径改造，本单不静默清理 | 若要求本单统一全部页面标签 → 回 Architect（超出本缺陷范围） |

### Out of Scope

- **编辑页多选编辑 + 保存 `roles[]` + IAM 功能角色集合覆盖** → `#2580`（`status:holdon`，依赖 `#2506` 代码合入）；本单不改编辑控件语义。
- **人员列表「角色」列多角色展示**（需 `personnel.go` 输出集合字段）→ `#2580`；本单不改列表数据源。
- **`users.roles` 与 IAM `functional_roles` 的持续自动对账/自动修复** → `#2622`/`#2623`/`#2624` 族；本单只做一次性回填工具。
- **预生产/生产库真实写入执行**（`psql -f up.sql`）→ 部署侧；DB 写属红线，需 Owner 授权，关闭本单时另建 `[Ops-Followup of #2703]`（`waitForConfirm`）并回评 `USERS_ROLES_EMPTY` 前后计数。
- **历史内联 `roleMap` 迁移**（`StaffManagement`/`DirectMemberManagement`/`InviteManagement`）→ 见 D7，随 `#2580`。
- `beaconiam` 暴露 `functional_roles` 的跨仓改动 → 另立（`iam_proxy.go:965` 已记录）。

### Bug Reflection Matrix

| 维度 | 内容 |
|---|---|
| 症状 | 预生产双角色员工（`site_member + repair_technician`）编辑页只显示「维修师傅」；`users.roles` 镜像 66/67（现 61/62）为空 |
| 触发条件 | 打开存量员工编辑页（`users.roles=[]`）+ 该员工 `site_members.roles` 多于 1 项 |
| 根因 | 读路径只取 `sm.role` 单值（`user_staff.go:1152`）+ 镜像从未回填（迁移只加列）+ 改角色基线在空镜像时退化（`user_staff.go:1425`） |
| 测试盲点 | `#2647 R8` 只覆盖「镜像非空」的改角色；`#2626` 只验证派生函数与写点形状，无「存量空镜像 + 本地多角色」的读/写用例；无任何回填工具测试 |
| 同类路径 | 其余读 `users.role` 单值作展示/回退的点（`resolveUserCache`、`siteTransferRoles`、列表 `assemblePersonnel` 的单值 join）——本单只收紧详情与写基线，其余列 `#2580`/D5 |
| 修复层 | 读（`GetStaffUser`）+ 写基线（`UpdateUser`）+ 数据（只读回填工具生成 SQL）+ 展示（`StaffEdit`）；不动 IAM 侧 |
| 红绿证据 | R3/R4 在修后工作树给 `DETAIL_ROLES_COUNT=2`/`USERS_MIRROR_COUNT=3`；修前基线（`git show 643b40f50:backend/handlers/user_staff.go`）可复现单值与单角色基线，作为红样 |
| 防复发 | ① R3/R4 断言固定在「空镜像 + 本地多角色」形态；② 回填工具 dry-run/幂等/回滚进 verify-2703.sh；③ `resolveStaffRoleSet` 有镜像优先负例（`MIRROR_WINS_*`），防止读侧兜底被当成写侧来源 |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2703/R1-role-codes.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2703/R2-backfill.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2703/R3-detail-roles.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2703/R4-mirror-baseline.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2703/R5-frontend-roles.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2703/R6-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2703.sh r1` | `docs/evidence/2703/R1-role-codes.txt` | exit 0；grep `CASE1_LEN=2`、`CASE2_LEN=1`、`CASE3_LEN=0`、`CASE4_LEN=0`、`CASE5_ORDER=1`、`CASE6_LEN=0`、`FILTER_FAIL=0`、`# RESULT=PASS` | PASS | `CASE3_LEN>0`（顾客哨兵入镜像）或 `CASE4_LEN>0`（历史码被当规范码）→ FAIL | dev |
| R2 | `bash scripts/verify-2703.sh r2` | `docs/evidence/2703/R2-backfill.txt` | exit 0；grep `PLAN_ROWS=4`、`PLAN_NEEDS_UPDATE=2`、`PLAN_SKIP_NO_STAFF=1`、`PLAN_NOOP=1`、`U1_DESIRED=site_member,repair_technician`、`U2_DESIRED=merchant_staff,repair_technician`、`U1_PRIMARY=repair_technician`、`U2_PRIMARY=repair_technician`、`SQL_HAS_DISTINCT_WHERE=1`、`SQL_UP_SORTED=1`、`APPLY_FIRST_ROWS=2`、`APPLY_SECOND_ROWS=0`、`IDEMPOTENT=1`、`ROLLBACK_ROWS=2`、`ROLLBACK_IDEMPOTENT=1`、`U4_UNTOUCHED=1`、`NEG_EMPTY_DESIRED_WRITTEN=0`、`# RESULT=PASS` | PASS | `APPLY_SECOND_ROWS>0`（不幂等）或 `ROLLBACK_ROWS` 为 0（无回滚）或 `U4_UNTOUCHED` 为 0（已一致行被重写）→ FAIL | dev |
| R3 | `bash scripts/verify-2703.sh r3` | `docs/evidence/2703/R3-detail-roles.txt` | exit 0；grep `DETAIL_HTTP=200`、`DETAIL_ROLES_COUNT=2`、`DETAIL_HAS_SITE_MEMBER=1`、`DETAIL_HAS_REPAIR=1`、`DETAIL_PRIMARY=repair_technician`、`MIRROR_WINS_COUNT=1`、`MIRROR_WINS_VALUE=site_admin`、`READ_NO_WRITEBACK=1`、`NEG_CUSTOMER_ROLES_COUNT=0`、`# RESULT=PASS` | PASS | 角色计数为 1（仍单角色）或 `MIRROR_WINS_COUNT` 为 2（镜像优先级被本地集合覆盖）或 `READ_NO_WRITEBACK` 为 0（读路径回写）→ FAIL | dev |
| R4 | `bash scripts/verify-2703.sh r4` | `docs/evidence/2703/R4-mirror-baseline.txt` | exit 0；grep `UPDATE_HTTP=200`、`USERS_MIRROR_ROLES=repair_technician,site_member,site_admin`、`USERS_MIRROR_PRIMARY=site_admin`、`USERS_MIRROR_COUNT=3`、`SITE_A_ROLES=site_admin,repair_technician`、`SITE_B_ROLES=site_admin`、`OLD_SINGLE_MIRROR=0`、`# RESULT=PASS` | PASS | 镜像计数为 1 或 `OLD_SINGLE_MIRROR` 为 1（基线只读空镜像 → 丢既有功能角色）→ FAIL | dev |
| R5 | `bash scripts/verify-2703.sh r5` | `docs/evidence/2703/R5-frontend-roles.txt` | exit 0；grep `NODE_TEST_EXIT=0`、`NODE_TEST_FAIL=0`、`DESCRIBE_ROLE_MULTI=成员 · 维修师傅`、`DESCRIBE_ROLE_EMPTY=—`、`DESCRIBE_ROLE_LEGACY=成员`、`EDIT_USES_DESCRIBE=1`、`EDIT_INLINE_ROLEMAP=0`、`LINT_EXIT=0`、`LINT_ERRORS=0`、`PC_BUILD=0`、`UI_DOC_LINE=1`、`# RESULT=PASS` | PASS | `EDIT_INLINE_ROLEMAP>0`（页面自写标签映射，第二 owner）或 `PC_BUILD≠0` 或 `UI_DOC_LINE` 为 0 → FAIL | dev |
| R6 | `bash scripts/verify-2703.sh r6` | `docs/evidence/2703/R6-build.txt` | exit 0；grep `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`REGRESSION_EXIT=0`、`# RESULT=PASS` | PASS | 任一 `≠0` → FAIL | dev |

### Files（变更文件清单）

- `backend/services/role_derive.go`
- `backend/services/user_roles_backfill.go`
- `backend/tools/backfill_user_roles/main.go`
- `backend/handlers/user_staff.go`
- `backend/services/role_derive_2703_test.go`
- `backend/services/user_roles_backfill_2703_test.go`
- `backend/handlers/user_staff_roles_2703_test.go`
- `frontend-pc/src/utils/staffForm.js`
- `frontend-pc/src/utils/staffForm.test.js`
- `frontend-pc/src/pages/StaffEdit.jsx`
- `docs/spec/ui/ui.md`
- `scripts/verify-2703.sh`
- `docs/evidence/2703/plan.md`
- `docs/evidence/2703/R1-role-codes.txt`
- `docs/evidence/2703/R2-backfill.txt`
- `docs/evidence/2703/R3-detail-roles.txt`
- `docs/evidence/2703/R4-mirror-baseline.txt`
- `docs/evidence/2703/R5-frontend-roles.txt`
- `docs/evidence/2703/R6-build.txt`
- `docs/evidence/2703/evidence.json`
- `docs/evidence/2703/pre-ready-2703.json`

### Dependencies

无

### Workload

- Size: L
- Basis: 4 个 backend 实现文件（含新服务 + 新 CLI）+ 2 个 PC 文件 + 1 份 ui.md；3 个 Go 测试文件 + 1 个既有前端测试扩展；1 个证据脚本 + 6 个证据产物 + evidence.json + gate 报告；无 migration、无跨仓依赖；重命令为 1 次 `go build ./...` + 1 次编译冒烟 + 定向测试 + 1 次 PC 构建
- Confidence: medium（读/写路径定位确定、预生产只读盘点已完成；不确定项 = 前端 `node --test` 与 eslint/build 的耗时、回填 SQL 在 `db.Exec` 下的行数语义需在实现时以 R2 断言钉死）

*Model: DeepSeek V4.1 Flash 1017*


