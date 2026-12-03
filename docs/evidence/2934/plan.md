## Accepted Plan — #2934 网点成员添加流程对齐设计：`site_admin` 直建收口 + 可达「申请加入 / 网点成员管理」入口（Rev.1）

### 0. 结论与范围

**Owner 在正文中裁定的目标设计**（本节即产品裁定，不再另求确认）：

1. **网点管理员（`site_admin`）不能直接创建员工/账户**，只能发起「加入申请」→ 商户管理员审批并发出邀请 → 用户接受 → 后台完成「绑定网点 + 分配角色」。
2. **商户管理员（`merchant_admin`）**保留「直接创建员工」（含商户直属员工与网点成员）。
3. 网点管理员必须有**可达的**「申请加入」入口（不依赖 `sysPerm bit10`，因为 `/organization/sites` 对其是死链，#2447）。

**逐行核对后的现状（与正文表格有两处需要修正的前提）**

| 编号 | 正文断言 | 代码事实（已核对） | 处理 |
|---|---|---|---|
| A | 网点管理员无「申请加入」入口（`SiteMemberManagement` 内的 40311 弹窗需 `/organization/sites`，而该路由需 `sysPerm[10]`，`haidian_admin` 的 `sys_perm=1015808` = bit15-19 无 bit10） | **成立**。`frontend-pc/src/App.jsx:732` 要求 `sysPermBits:[10]`；`/staff`（`App.jsx:746`）只需 `sysPerm[15]`+`instrument:create/read`；全仓 `grep -rn "申请加入"` 无入口 | 在 `/staff` 增加「网点成员管理」「申请加入」两个入口（§3.3/§3.4） |
| B | 后端 `POST /sites/:id/members` 不区分 business_role，`site_admin` 可直接创建用户 | **部分不成立**：`backend/handlers/site_member_common.go:230-232` 自 #2114 起对 `new_users`（P3 建号）在非管理级调用方返回 `403/40311 + need_apply`；`user_ids` 绑定已有人工须是本商户成员（P1，`:364-381`，判据 `p1IsTenantMember`，O-04 设计允许）。**真正的未收口路径在别处**：`POST /users`（`main.go:571`，`#2766` 引入 `site_admin → site_staff` 直建，`backend/handlers/user_staff.go:320-349`）、`POST /admin/bulk-import/accounts`（`main.go:960`）、`POST /sites/:id/invites/send`（`main.go:563`，O-06「网点不可直发」） | 统一按 `business_role` 收口（§3.1），`POST /sites/:id/members` 保留 P1 直绑 + P3 `40311`（§3.2） |
| C | 商户管理员两个「直接创建」入口并存，口径未裁定 | **裁定见 Decision Lock D3**：`/staff`「创建员工」= 商户直属员工（`merchant_direct`）；网点页「添加成员」= 该网点成员（`site_member`/`site_admin`，归属该网点）。两者语义不同，均保留 | 文档登记口径（`docs/spec/ui/ui.md` §3.30 + §3.28.2 补一句），代码不改 |

**本单不做**：不改 IAM（beaconiam）任何语义；不改 `middleware.GetVisibleOrgIDs`；不改 `#2766` 的可见组织前置守卫（保留为纵深防御）；不动邀请接受链路（`member_invite_2114.go`）；不动移动端。

**为什么单 Issue 不拆分**：这是一条用户可见规则（“谁可以直建”）的**同一次收口**——后端收口与前端入口必须同批落地，否则 `site_admin` 会停在「后端 403 但页面仍显示创建按钮」的中间态（同 #2766 D7 的判断）。工作量见 `### Workload`（L，>5 文件）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，均可在仓库内复现） |
|----|------------------|
| 角色判定权威 | `middleware.GetBusinessRole`（`backend/middleware/iam.go:624-676`）：`role == "ADMIN"` 且 `tid != oid` → `site_admin`；`tid == oid` 且 `OWNER/ADMIN` → `merchant_admin`；`STAFF/WORKER` → `site_member`。`RequireRole("ADMIN",...)`（`:421`）对 `site_admin` **放行**，因此“路由权限通过”不代表“业务角色允许”——本单收口点即在此 |
| 直建账户的四个入口 | `POST /users`（`main.go:571`，`RequireSysPerm(UserCreate)`）；`POST /admin/bulk-import/accounts`（`:960`，同一权限位）；`POST /sites/:id/invites/send`（`:563`）；`POST /sites/:id/members`（`:558`，`new_users` 分支已在 core 内 40311 拦截） |
| 网点管理员可达页面 | `/staff`（`App.jsx:746`，`sysPerm[15]`+`instrument:create/read`）；`/staff/bulk-import`（`App.jsx:796`，`sysPerm[17]`）；`/organization/sites*`（`App.jsx:732`，`sysPerm[10]`，`site_admin` 无此位 → 死链） |
| 现有申请端点 | `POST /api/sites/:id/members/apply`（`main.go:560`，`RequireRole(ADMIN,OWNER,NAMESPACE_ADMIN)` + `hasSiteAccess` 的 tenant 校验）→ `ApplySiteMembership`（`backend/handlers/member_invite_2114.go:114-196`），入参 `{identifier, role, note}`，落 `staff_invites.status=pending_approval` 并通知商户管理员 |
| 前端 API 封装 | `invitesApi.applySiteMembership(siteId, data)` 已存在（`frontend-pc/src/services/api.js:739`）；`staffApi.sendStaffInvite`（`:522`）仅被 `/staff` 创建撞库流程调用（`StaffManagement.jsx:290`） |
| 可复用组件 | `frontend-pc/src/components/SiteMemberManagement.jsx` 支持 `siteId` + 注入 `roles`（`admin/transit/TransitCenter.jsx:257-268` 已这样复用），因此网点管理员不需要 `sysPerm[10]` 也能管理本网点成员 |
| 角色来源（前端） | `/users/me` 的 `business_role`/`site_id`/`site_name`（`StaffManagement.jsx:68-82` 已落 `meContext`，为权威源；`readCachedBusinessRole()` 仅作兜底，#2686） |
| 损坏输入拒绝 | Go 定向用例依赖 `testfixtures.SetupTestDB`（不可达直接 `t.Fatalf`，未设 `TUNELOOP_TEST_ALLOW_SKIP`）与 fake IAM httptest；任一前置缺失 → 执行器 token 缺失 → FAIL（不会假绿） |
| 重命令 | `go build ./...` / `go test` / `npm run build` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`node --test`、`npx eslint`、`grep` 为秒级轻命令 |
| 工具前置 | `node` 需前置 `$HOME/.nvm/versions/node/v22.22.3/bin`；`frontend-pc/node_modules` 缺失时先 `npm ci`（经 heavy-run）；测试库 `127.0.0.1:15433/tuneloop_test_local` 既有 |
| 盲区登记 | （1）真实 IAM 的可见性/绑定行为在本仓单测中用 fake IAM 复现，不替代真机；（2）`frontend-pc` 无组件测试运行器（`devDependencies` 无 vitest/@testing-library），页面接线行用源码结构断言 + Owner 豁免（Decision Lock D6）；（3）真机（预生产 preweb）点击走查归部署侧回评 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧断言（来源） | 新断言 | 理由 |
|------|----------------|--------|------|
| `backend/handlers/create_user_2766_test.go:388-412`（CASE 3） | `site_admin × site_staff(本网点) → 200`，bind 目标 = 本网点 org，`site_members` 1 行 | `site_admin × site_staff(本网点) → 403 + 40301`，`create_calls=0`，`site_members=0` | Owner 裁定 #2934：网点管理员不得直接创建员工（O-06「邀请一律由商户管理员发出」）。#2766 的该分支是“为让网点管理员有可用路径”而做的局部放宽，现被裁定取代 |
| `backend/handlers/create_user_2766_test.go:362-387`（CASE 1/2） | `site_admin × merchant_direct / repair_technician → 403`（经可见组织守卫） | **保持 403/40301**，但改由角色守卫先短路（断言不变） | 结果口径不变，仅拦截点前移；用例需在注释中写明“已由 #2934 角色守卫接管” |
| `backend/handlers/create_user_2766_test.go:414-427`（CASE 4） | `site_admin × site_staff(兄弟网点) → 403` | **保持 403**（角色守卫短路，不再区分网点） | 同上 |
| `backend/handlers/create_user_2766_test.go:428-444`（CASE 5）/ `:445-473`（CASE 6） | 商户管理员正向 200 / bind 失败 500+中文 | **保持** | 与本次语义无关，回归保护 |
| `frontend-pc/src/utils/staffCreateMode.js:57-65`（`site_admin` 分支） | `site_admin → {userType:'site_staff', requiresSite:true, blockedReason: siteId ? '' : 'no-site'}` | `site_admin → {userType:'merchant_direct', requiresSite:false, blockedReason:'role'}`（与 `site_member` 同口径 fail-closed） | 创建入口对 `site_admin` 关闭后，`site_staff` 不再是 `/staff` 的产出；保留 `site_staff` 会留下“可提交但必被 403”的死路 |
| `frontend-pc/tests/staffCreateMode.test.mjs:25-46` | `MODE_SITE_ADMIN_TYPE=site_staff`、`MODE_SITE_ADMIN_LOCKED=1`、`MODE_SITE_ADMIN_NO_SITE_BLOCKED=no-site` | `MODE_SITE_ADMIN_BLOCKED=role`、`MODE_SITE_ADMIN_TYPE=merchant_direct`（`no-site` 断言删除并写明“#2934 取代 #2766 D5”） | 同上 |
| `scripts/verify-2766.sh`（r3/r4 的 token） | `MODE_SITE_ADMIN_TYPE=site_staff` 等 14 个 token | **不执行、不修改**（历史证据脚本，绑定已关闭的 #2766） | 历史 artifact 不可回改；新证据由 `scripts/verify-2934.sh` 承担，`scripts/verify-2766.sh` 在 `docs/evidence/2766/` 下作为历史件保留 |
| `docs/spec/ui/ui.md` §3.10「人员管理·创建用户」表（L2689-2699） | `site_admin` → 网点员工（`site_staff`），归属锁定 `/users/me.site_id` | `site_admin` → **不提供创建**（`blockedReason=role`）；入口改为「网点成员管理」「申请加入」（指向 §3.30） | 与 §3.30、`docs/cases/organization.md` O-06 对齐 |
| `docs/spec/ui/ui.md` §3.30（L4019-4026） | 已写「网点管理员 仅「网点成员管理」「申请加入」」 | **保持**，并补充入口落地位置（`/staff` 卡片右上）、申请弹窗字段（手机号或邮箱 / 角色 / 备注，**无姓名**）与 403 文案 | 现状与代码不符 → 本单实现它；`姓名` 在 `POST /members/apply` 契约中无字段，按实际契约修正 |

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.10「人员管理·创建用户」 | 表内 `site_admin` 行为“网点员工（`site_staff`），归属锁定 `site_id`”，并有两段 `site_admin` 提示文案（#2766 修订） | 该行改为 `site_admin` →「不提供创建入口（`blockedReason=role`），改为「网点成员管理」+「申请加入」（见 §3.30）」；删除两段 `site_staff` 提示，改为向导说明 | Owner 裁定 #2934 取代 #2766 的局部放宽；保持单一权威口径 |
| `docs/spec/ui/ui.md` §3.30 | 只写“网点管理员 仅「网点成员管理」「申请加入」”，未写入口位置与弹窗字段 | 补：入口在 `/staff` 卡片右上（`canManageOwnSite`/`canApplyJoin` 派生）；「网点成员管理」以 Modal 内嵌 `SiteMemberManagement`（归属网点锁 `/users/me.site_id`，`roles` 注入不外调 `/admin/roles`）；「申请加入」弹窗字段 = 手机号或邮箱 + 角色 + 备注（无姓名，与 `POST /members/apply` 契约一致）；403 文案固定「仅商户管理员可创建/邀请，请提交申请」 | 文档与实现同一提交落地，避免“文档说得到、页面点不到” |
| `docs/spec/api/api.md` §10.18.1「创建用户」与「邀请与成员申请」表 | 只有 `sys_perm bit17` 与 `#2766` 可见组织前置校验 | 新增「业务角色门控（#2934）」：`site_admin` 调 `POST /users`、`POST /admin/bulk-import/accounts`、`POST /sites/:id/invites/send` → `403/40301` + 固定中文，且在 IAM 创建之前拦截；`POST /sites/:id/members` 明确 `new_users`（P3）对 `site_admin` 返回 `40311/need_apply`、`user_ids` 仅限本商户成员（P1） | 新增 403 契约与错误面必须登记（同 #2766 的登记义务） |
| `docs/cases/organization.md` O-04/O-05 | O-06 已裁定「邀请一律由商户管理员发出」，但 O-04/O-05 未写“网点管理员不得直建账户” | O-04 关键规则补一条：网点管理员不得经 `/staff` 创建、批量导入或直发邀请；仅可「申请加入」（403 文案固定）；O-05 补“商户管理员两个直建入口的语义区分” | 用例层与规格层同口径，避免复测再次出现歧义 |

### 3. 实现要点（逐项，含验证方式）

#### 3.1 后端角色收口（唯一判据）

新增 `backend/handlers/user_role_2934.go`：

```go
// siteAdminDirectCreateDenied 判定调用方是否为「只能申请、不能直建」的网点管理员。
// 唯一判据 = middleware.GetBusinessRole(ctx) == middleware.BusinessRoleSiteAdmin。
func siteAdminDirectCreateDenied(ctx context.Context) bool

// respondSiteAdminDirectCreateDenied 输出 403 / 40301 + 固定中文（与 ui.md §3.30 文案逐字一致）。
func respondSiteAdminDirectCreateDenied(c *gin.Context)
```

接线（三处，均在**任何 IAM 调用之前**）：

| 文件 | 位置 | 行为 |
|------|------|------|
| `backend/handlers/user_staff.go` | `CreateUser` 开头（`ctx := c.Request.Context()` 之后、`ShouldBindJSON` 之前） | `site_admin` → 403/40301「仅商户管理员可创建/邀请，请提交申请」 |
| `backend/handlers/bulk_import.go` | `ImportAccounts` 开头（`tenantID` 之前） | 同上（含 `dry_run`，避免“试运行通过、正式必失败”的误导） |
| `backend/handlers/staff_invite.go` | `SendStaffInvite` 开头（`hasSiteAccess` 之前） | 同上（O-06：网点不可直发邀请） |

- **不改** `addMembersCore` 的 P3/P1 门控（已正确）；仅新增回归用例（§3.2）。
- **保留** `#2766` 的 `createUserScopeViolation`（可见组织守卫）作为纵深防御：`site_admin` 被角色守卫短路后，该守卫仍覆盖商户管理员/异常 org 的越界绑定。
- **验证**：R1（红绿）、R2（角色×端点矩阵）。

#### 3.2 `POST /sites/:id/members` 的既有门控（保持 + 回归）

- `new_users`（P3 建号）→ `site_admin` 403/40311 + `data.need_apply=true`（`site_member_common.go:230-232`）。
- `user_ids`（P1 绑定本商户已有成员）→ 允许（O-04 P1 设计）；非本商户成员 → 40311（`:364-381`）。
- 新增 `backend/handlers/site_member_2934_test.go`：3 个用例（`site_admin + new_users → 40311`、`site_admin + 本商户成员 user_ids → 放行`、`merchant_admin + new_users → 放行`）。fake IAM 提供 `GetUserOrgIDs` 与 `BindUser`。
- **验证**：R2 的 `CASE_SITE_MEMBERS_*` token。

#### 3.3 前端入口派生（纯函数，可 `node --test` 覆盖）

新增 `frontend-pc/src/utils/siteMemberEntry.js`：

```js
export function resolveSiteMemberEntries(businessRole)
// → { canCreateStaff, canManageOwnSite, canApplyJoin }
//   merchant_admin | system_admin | platform_staff → { true, false, false }
//   site_admin                                     → { false, true, true }
//   site_member                                    → { false, false, false }
//   未知/空                                        → { true, false, false }（保持 #2390 既有 UI；后端守卫为权威）

export function buildSiteApplyPayload(values)
// → { identifier: trim(phone || email), role: role || 'site_member', note: trim(note) }；note 空则省略
```

新增 `frontend-pc/tests/siteMemberEntry.test.mjs`（`node --test`，打印大写 token）。
- **验证**：R3。

#### 3.4 页面接线（`frontend-pc/src/pages/StaffManagement.jsx`）

1. `const siteEntries = resolveSiteMemberEntries(meContext.businessRole || readCachedBusinessRole())`。
2. 「批量导入」（`:727-734`）与「创建员工」（`:735-740`）包 `siteEntries.canCreateStaff &&`；新增防御：`useEffect` 中若 `!canCreateStaff && viewMode === 'create'` → 回 `list`（截图/直链进入不留死表单）。
3. `siteEntries.canManageOwnSite` 时在卡片右上新增「网点成员管理」按钮 → `Modal`（`width={720}`，`destroyOnClose`）内嵌 `<SiteMemberManagement siteId={meContext.siteId} roles={SITE_ROLES} />`，`SITE_ROLES = [{code:'site_admin',name:'网点管理员'},{code:'site_member',name:'网点员工'}]`（注入后组件内 `fetchRoles` 不外调 `/admin/roles`）。
4. `siteEntries.canApplyJoin` 时新增「申请加入」按钮 → `<SiteMemberApplyModal siteId siteName open onClose onSubmitted />`（§3.5）。
5. `meContext.siteId` 为空（网点管理员无归属网点）时：两个入口 `disabled`，并按 `#2766` 既有 `no-site` 文案给 `Alert`（复用 `StaffManagement.jsx:865` 的提示词）。
- **验证**：R4（源码结构断言 + ESLint）。

#### 3.5 「申请加入」弹窗（新组件）

新增 `frontend-pc/src/components/SiteMemberApplyModal.jsx`：字段「手机号或邮箱（必填）」「角色（默认网点员工）」「备注（选填）」，提交调 `invitesApi.applySiteMembership(siteId, buildSiteApplyPayload(form))`；`20100` → `message.success('已提交申请，等待商户管理员审批')` + `onSubmitted()`；`40900`（已有待处理申请）→ 表单内持久提示「该手机号/邮箱已有待处理的邀请申请」；其它非 2xx → `message.error(resp.message)`（禁止静默）。
- 审批链不去重实现：复用 `ApplySiteMembership` 既有语义（`pending_approval` + 通知商户管理员）。
- **验证**：R3（payload 纯函数）+ R4（组件结构断言：仅调用 apply 端点、无 `POST /users`/`POST /members` 调用）。

#### 3.6 证据执行器 `scripts/verify-2934.sh`

模式 `r1|r2|r3|r4|r5|r6`，产物写 `docs/evidence/2934/`，首行 provenance `# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=<bool>`，末行 `# RESULT=PASS|FAIL`。

- `r1`：`git worktree add --detach tmp/wt-2934-red <FIX>^`（throwaway，结束 remove + prune）→ 拷入 `backend/handlers/create_user_2934_test.go` → 在 red 树跑 `go test ./handlers -run '^TestCreateUser2934_RoleGuardRedGreen$'`（预期 RED token + 用例 FAIL）→ HEAD 跑同一用例（GREEN）。
- `r2`：HEAD 跑 `go test ./handlers -run '^(TestCreateUser2934_|TestCreateUser2766_|TestSiteMember2934_)$'`（角色×端点矩阵 + #2766 语义翻转后的回归）。
- `r3`：`node --test frontend-pc/tests/siteMemberEntry.test.mjs frontend-pc/tests/staffCreateMode.test.mjs`。
- `r4`：对 `StaffManagement.jsx` / `SiteMemberApplyModal.jsx` 做只读结构断言 + `npx eslint` 三个改动前端文件。
- `r5`：`docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/organization.md` 口径 token。
- `r6`：`go build ./...` + `go test ./... -run '^$' -count=1`（编译冒烟）+ `gofmt -l` 改动 Go 文件 + `cd frontend-pc && npm run build`（重命令经 `scripts/heavy-run.sh`）。

环境固定：`POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_local IAM_SECRET=test-secret-1489`；`GOCACHE`/`TMPDIR` 落 `$HOME/.cache/ocbuild-2934`。产物只打印 `TOKEN=VALUE` 与 `--- PASS/FAIL`，不打印裸 `go test` 命令行（P20）。

**提交约定**：实现 + 测试 + 执行器提交必须以 `fix(issue-2934): …` 开头（`Model:` footer 照常）；证据产物另用 `docs(evidence): issue-2934 …` 提交，不得带 `fix(issue-2934)` 前缀（否则 `git log --grep` 取到证据提交，red 基线错位）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 角色守卫红绿（修前 200 建号 → 修后 403 且不建 IAM 账号） | `backend/handlers/user_role_2934.go`、`backend/handlers/user_staff.go`、`backend/handlers/create_user_2934_test.go` | `bash scripts/verify-2934.sh r1` | 修前 worktree（`<fix>^`，拷入新用例）vs 修后 HEAD；actor = `site_admin`（`tid=merchantOrg`、`oid=siteOrg`）；`POST /users` body `user_type=site_staff` + 本网点 `site_id` | 后端 | 修前：`RED_FORBID_HTTP=200`、`RED_IAM_CREATE_CALLS=1`、`RED_ROLE_GUARD=0`、`RED_FAIL=1`；修后：`GREEN_FORBID_HTTP=403`、`GREEN_FORBID_CODE=40301`、`GREEN_IAM_CREATE_CALLS=0`、`GREEN_ROLE_GUARD=1`、`GREEN_FAIL=0` | R1 |
| R2 角色 × 端点矩阵（3 条直建路径 + 网点成员 P1/P3 + 商户管理员正向） | `backend/handlers/user_role_2934.go`、`backend/handlers/user_staff.go`、`backend/handlers/bulk_import.go`、`backend/handlers/staff_invite.go`、`backend/handlers/create_user_2934_test.go`、`backend/handlers/site_member_2934_test.go` | `bash scripts/verify-2934.sh r2` | fake IAM httptest + 临时 PG schema（`testfixtures`）；6 组用例 | 后端 | `CASE_SA_USERS_HTTP=403`、`CASE_SA_USERS_CREATES=0`、`CASE_SA_BULK_HTTP=403`、`CASE_SA_INVITE_SEND_HTTP=403`、`CASE_SA_MEMBERS_NEW_USERS=40311`、`CASE_SA_MEMBERS_P1_HTTP` ∈ `200|201`、`CASE_MA_USERS_HTTP=200`、`MATRIX_CASES=6`、`MATRIX_FAIL=0`、`GO_TEST_EXIT=0` | R2 |
| R3 前端入口派生 + 申请 payload（纯函数运行时） | `frontend-pc/src/utils/siteMemberEntry.js`、`frontend-pc/tests/siteMemberEntry.test.mjs`、`frontend-pc/src/utils/staffCreateMode.js`、`frontend-pc/tests/staffCreateMode.test.mjs` | `bash scripts/verify-2934.sh r3` | 6 组角色输入 + 3 组申请 payload 输入；`staffCreateMode` 语义翻转后的 5 组 mode 输入 | PC（Node 运行时） | `ENTRY_SITE_ADMIN_CREATE=0`、`ENTRY_SITE_ADMIN_MANAGE=1`、`ENTRY_SITE_ADMIN_APPLY=1`、`ENTRY_MERCHANT_CREATE=1`、`ENTRY_SYSTEM_CREATE=1`、`ENTRY_SITE_MEMBER_NONE=1`、`ENTRY_UNKNOWN_CREATE=1`、`APPLY_IDENTIFIER_PHONE=1`、`APPLY_ROLE_DEFAULT=1`、`APPLY_NOTE_OMITTED=1`、`MODE_SITE_ADMIN_BLOCKED=role`、`MODE_SITE_ADMIN_TYPE=merchant_direct`、`MODE_MERCHANT_ADMIN_TYPE=merchant_direct`、`NODE_TEST_EXIT=0` | R3 |
| R4 页面与弹窗接线（创建入口按角色隐藏、两个入口可达、仅调 apply 端点） | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/components/SiteMemberApplyModal.jsx` | `bash scripts/verify-2934.sh r4` | 修后源码只读结构断言 + ESLint | PC（源码结构断言，`evidence_type: static`） | `IMPORT_ENTRY_HELPER=1`、`CREATE_BUTTON_GATED=1`、`BULK_BUTTON_GATED=1`、`MANAGE_ENTRY=1`、`APPLY_ENTRY=1`、`APPLY_MODAL_ENDPOINT=1`、`APPLY_MODAL_NO_CREATE_CALL=1`、`NO_SITE_DISABLED=1`、`ESLINT_EXIT=0` | R4 |
| R5 核心文档口径（角色门控 403 + §3.30 入口与弹窗字段） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/organization.md` | `bash scripts/verify-2934.sh r5` | 修后文档 | 文档 | `API_ROLE_GATE=1`、`API_THREE_ENDPOINTS=1`、`API_SITE_MEMBERS_P1P3=1`、`UI_SITE_ADMIN_NO_CREATE=1`、`UI_APPLY_MODAL_FIELDS=1`、`CASES_O06_APPLY_ONLY=1`、`DOCS_EXIT=0` | R5 |
| R6 构建 / 编译冒烟 / 格式化 | `backend/handlers/user_role_2934.go`、`backend/handlers/create_user_2934_test.go`、`frontend-pc/src/pages/StaffManagement.jsx` | `bash scripts/verify-2934.sh r6` | 修后干净工作树（重命令经 `scripts/heavy-run.sh`） | 后端 + PC | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`PC_BUILD=0`、`R6_OK=1` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `Merchant{TenantID:merchantOrg, OrgID:merchantOrg}`；`Site{ID:s1, TenantID:merchantOrg, OrgID:siteOrg}`；actor `{TenantID:merchantOrg, OrgID:siteOrg, Role:ADMIN}`（business_role=site_admin）；请求 `user_type=site_staff, site_id=s1, auto_generate=true`；fake IAM 计数 `POST /users` | `POST /users`（`UserStaffHandler.CreateUser`） | `docs/evidence/2934/R1-redgreen.txt` | 首行 provenance；`RED_*` 段来自 `<fix>^` worktree（`RED_FORBID_HTTP=200`、`RED_IAM_CREATE_CALLS=1`、`RED_ROLE_GUARD=0`、`RED_FAIL=1`）；`GREEN_*` 段来自 HEAD（`GREEN_FORBID_HTTP=403`、`GREEN_FORBID_CODE=40301`、`GREEN_IAM_CREATE_CALLS=0`、`GREEN_ROLE_GUARD=1`、`GREEN_FAIL=0`）；`R1_OK=1`；末行 `# RESULT=PASS` | 修前用例也 PASS（`RED_FAIL` 不为 1）；修后仍建 IAM 账号（`GREEN_IAM_CREATE_CALLS` 非 0）；`RED_FORBID_HTTP` 为 403（说明 red 树不是修前状态）→ FAIL |
| R2 | 6 用例：`site_admin+POST /users`、`site_admin+POST /admin/bulk-import/accounts`（无文件也应先 403）、`site_admin+POST /sites/s1/invites/send`、`site_admin+POST /sites/s1/members{new_users}`、`site_admin+POST /sites/s1/members{user_ids=本商户成员}`、`merchant_admin+POST /users{merchant_direct}` | 三个直建端点 + 网点成员端点 | `docs/evidence/2934/R2-role-matrix.txt` | `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_SA_USERS_HTTP=403`/`CASE_SA_USERS_CREATES=0`、`CASE_SA_BULK_HTTP=403`、`CASE_SA_INVITE_SEND_HTTP=403`、`CASE_SA_MEMBERS_NEW_USERS=40311`、`CASE_SA_MEMBERS_P1_HTTP` 为 200 或 201、`CASE_MA_USERS_HTTP=200`、`GO_TEST_EXIT=0`、`R2_OK=1` | 批量导入仍 200（漏收口）；直发邀请仍 201；P1 直绑被误拒（`CASE_SA_MEMBERS_P1_HTTP` 非 2xx）；商户管理员被误拒（`CASE_MA_USERS_HTTP` 非 200）→ FAIL |
| R3 | `resolveSiteMemberEntries`：`site_admin` / `merchant_admin` / `system_admin` / `platform_staff` / `site_member` / `''`；`buildSiteApplyPayload`：仅手机、手机+备注、email+空备注；`resolveStaffCreateMode`：`site_admin`/`site_member`/`merchant_admin`/`system_admin`/`''` | `node --test`（两个 utils） | `docs/evidence/2934/R3-frontend-pure.txt` | 见矩阵 R3 的 14 个 token 全为期望值；`NODE_TEST_EXIT=0`、`R3_OK=1` | `site_admin` 仍 `canCreateStaff=1`；`site_admin` 仍派生 `site_staff`；备注空时 payload 仍带 `note` 空串；角色缺省不是 `site_member` → FAIL |
| R4 | 修后 `StaffManagement.jsx` + `SiteMemberApplyModal.jsx`（只读扫描）：按钮条件、辅助函数调用点、Modal 内嵌组件、apply 端点、`disabled` 条件、`SITE_ROLES` 注入 | `bash scripts/verify-2934.sh r4`（静态结构断言，`evidence_type: static`） | `docs/evidence/2934/R4-wiring-static.txt` | 9 个结构 token 全为 1（含 `ESLINT_EXIT=0`）；`grep -c "user_type: 'site_staff'" StaffManagement.jsx` = 0；`grep -c "members/apply" SiteMemberApplyModal.jsx` ≥ 1 且 `grep -c "/users\|/members" SiteMemberApplyModal.jsx` 中仅 apply 一处 | 创建/批量导入按钮未加角色门控；申请弹窗直接调 `POST /users` 或 `POST /members`；无网点时入口未禁用；ESLint 报错 → FAIL |
| R5 | 修后三份文档 | `bash scripts/verify-2934.sh r5`（文档 token） | `docs/evidence/2934/R5-docs.txt` | `API_ROLE_GATE=1`（api.md 含「业务角色门控」+ `403/40301` + 固定中文）、`API_THREE_ENDPOINTS=1`（三个端点名列）、`API_SITE_MEMBERS_P1P3=1`（P1 允许 / P3 `40311`）、`UI_SITE_ADMIN_NO_CREATE=1`（§3.10 不再有 `site_admin → site_staff`）、`UI_APPLY_MODAL_FIELDS=1`（§3.30 含「手机号或邮箱」+「备注」且无「姓名」字段）、`CASES_O06_APPLY_ONLY=1`、`DOCS_EXIT=0`、`R5_OK=1` | ui.md §3.10 仍写 `site_admin → 网点员工`；api.md 缺 `40301` 契约；§3.30 仍写“姓名”字段（与后端契约不符）→ FAIL |
| R6 | 修后干净工作树（后端 5 文件 + 前端 5 文件 + 执行器 + 3 文档） | `bash scripts/verify-2934.sh r6` | `docs/evidence/2934/R6-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`PC_BUILD=0`、`R6_OK=1` | 编译失败、任一改动 Go 文件 gofmt 有差异、PC 构建非 0 → FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单 `fix(issue-2934)` 提交；`docs/evidence/2934/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **title/section order**：R1 段序固定 `RED_*` → `GREEN_*` → `R1_OK`；R2 段序固定 `CASE_SA_USERS_*` → `CASE_SA_BULK_*` → `CASE_SA_INVITE_SEND_*` → `CASE_SA_MEMBERS_*` → `CASE_MA_*` → `MATRIX_*` → `R2_OK`；乱序即读者口径失效 → FAIL。
- **row count**：R2 断言 token 行数 = 10；R3 token 行数 = 14；R4 token 行数 = 9。
- **ID set**：R2 的 `CASE_SA_MEMBERS_NEW_USERS` 必须逐字为 `40311`（不是 `403`），以区分“需申请”与“角色禁止”。
- **language**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；403 文案必须是 CJK 且逐字等于「仅商户管理员可创建/邀请，请提交申请」。
- **derived values**：`RED_IAM_CREATE_CALLS` / `GREEN_IAM_CREATE_CALLS` 来自 fake IAM 的 `POST /users` 计数，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列；每条以 token 形式固定，不写在散文里。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 网点管理员在 PC 上找不到「申请加入」，只能线下沟通 | 登录 `/staff`（有 bit15、无 bit10） | 申请入口只存在于 `/organization/sites` 内的 Modal，而该路由需 bit10 | 既有用例只覆盖“弹窗出现”，无“入口可达”断言 | 其它按 `sysPerm` 门控的入口 | 前端 `/staff` 新增两个入口（§3.4） | 结构断言“无入口” → “有入口”（R4 同一 token 由 0 变 1） | R4 常驻结构断言 |
| `site_admin` 令牌可直建账户（绕过审批链） | 直接调 `POST /users`（`site_staff`，`#2766` 放宽） | 收口只做了“可见组织范围”，未做“业务角色” | #2766 的矩阵把 `site_admin×site_staff(own)=200` 当正向 | `bulk-import/accounts`、`invites/send` | 后端角色守卫（§3.1） | `RED_FORBID_HTTP=200` → `GREEN_FORBID_HTTP=403` | R1/R2 |
| 批量导入成为直建后门 | `sysPerm bit17` 同时授予 `site_admin` | 权限位是“租户级”，不区分网点管理员 | 无角色维度用例 | 模板下载、`dry_run` | 同一守卫接线 | `CASE_SA_BULK_HTTP=403` | R2 |
| 网点可直发邀请（违反 O-06） | `POST /sites/:id/invites/send`（`RequireRole ADMIN` 放行 site_admin） | 邀请端点未按 business_role 收口 | 无 site_admin 直发用例 | `inviteToMerchant` 属商户级 | 同一守卫接线 | `CASE_SA_INVITE_SEND_HTTP=403` | R2 |
| 前端仍显示「创建员工」导致用户点进死表单 | `/staff` 卡片右上按钮未按角色门控 | 入口可见性与后端能力分叉 | 无“按钮可见性”断言 | 批量导入按钮、维修师入口 | 前端 `canCreateStaff` 派生 | 结构断言“按钮未门控” → “按钮已门控”（R4 同一 token 由 0 变 1） | R4 |
| 直链/截图进入 `viewMode='create'` 留下不可提交表单 | 旧 URL state 或页面内残留 | 只隐藏按钮，未处理已进入状态 | 无该状态用例 | `#2478` 一次性意图 | `useEffect` 回落 `list` | 修前 `NO_SITE_DISABLED`/回退缺失 → 修后成立 | R4 |
| 申请弹窗字段与后端契约不一致（姓名无字段） | 按 §3.30 原文做“姓名”输入 | 文档写了后端不接收的字段 | 无 payload 形态断言 | 其它表单 | 文档修正 + 纯函数只产出契约字段 | `APPLY_NOTE_OMITTED=1`、`UI_APPLY_MODAL_FIELDS=1` | R3/R5 |
| `#2766` 的 `site_staff` 语义残留（测试仍断言 200） | 只改代码不改断言 | 语义翻转未同步旧断言 | 旧断言会“绿灯掩盖” | `staffCreateMode.test.mjs` | 同批翻转（§2） | `MODE_SITE_ADMIN_BLOCKED=role` | R3 + `create_user_2766_test.go` CASE 3 |
| 未知/空 business_role 被误判为“可创建”或“全禁” | `/users/me` 未返回或 localStorage 为空 | 角色来源多处 | 无未知角色用例 | `staffCreateMode` 未知分支 | 明示策略（D5）并加用例 | `ENTRY_UNKNOWN_CREATE=1` | R3 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1（Owner 问题 1）「申请加入」入口放在 `/staff` 卡片右上（与「邀请管理」「直属成员管理」同一位置），不新增独立路由、不依赖 `sysPerm[10]` | Architect（依据 `ui.md` §3.30 原文） | 本计划接受即锁定 | 若独立页面更合适，需 Owner 另裁；本单按 §3.30 现状落地，避免新增页面与移动端同步面 |
| D2（Owner 问题 2）后端**不**对 `POST /sites/:id/members` 一律 403：`user_ids` 绑定本商户成员（P1）保持允许，`new_users`（P3）保持 `40311 + need_apply`；只收口三条“真直建”端点 | Architect（依据 `docs/cases/organization.md` O-04/O-06） | 本计划接受即锁定 | 若 Owner 要求连 P1 也禁止，则 `site_admin` 连“把已有商户成员加入本网点”都需审批，需另立 Issue 并改 O-04 |
| D3（Owner 问题 3）商户管理员两个直建入口都保留且语义区分：`/staff`「创建员工」= 商户直属员工（`merchant_direct`）；网点页「添加成员」= 该网点成员（`site_member`/`site_admin`，归属该网点） | Architect | 本计划接受即锁定；退出条件 = Owner 在评审中书面推翻 | 若合并为单一入口，需改 `#2390/#2401` 的既有裁定与 `§3.28.2`，属新需求 |
| D4 唯一判据 = `middleware.GetBusinessRole(ctx) == BusinessRoleSiteAdmin`；不新增 `sys_perm` 位、不改 IAM | Architect | 本计划接受即锁定 | 用权限位收口会波及商户管理员（同持有 bit17），R2 正向行必红 |
| D5 未知/空 `business_role` → 前端保持“可创建”（`canCreateStaff=true`），后端守卫为权威 | Architect | 本计划接受即锁定 | 改为 fail-closed 会让 `/users/me` 抖动时商户管理员也无法创建；两种都可接受，本单取“不劣化既有可用性” |
| D6 R4（页面/弹窗接线）采用源码结构断言（`evidence_type: static`）+ **Owner 豁免（UI static exemption）**：`frontend-pc` 无组件测试运行器；真实浏览器点击归部署侧回评 | Architect + Owner | 沿用 #2766 D6 的既有豁免口径 | 若无豁免则必须引入组件测试运行器（另立 Issue，不在本单扩张） |
| D7 **不拆分**本单：同一条“谁可以直建”规则的后端收口与前端入口必须同批；拆分会让 `site_admin` 停在“后端 403、页面仍显示按钮”的中间态 | Architect | 本计划接受即锁定 | 若审计要求拆分，需给出“后端先行 + 前端同批”以外的验收面 |
| D8 `#2766` 的可见组织守卫（`createUserScopeViolation`）保留为纵深防御，不删除 | Architect | 本计划接受即锁定 | 删除会丢失“异常 org 绑定前置拦截”，并与 `#2766` 的 40301 契约冲突 |
| D9 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单只跑 `go build ./...` + 定向单测 + 编译冒烟 + PC 构建 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`，已核验） | 若 #2450 关闭/换波，`/work` 必须重新绑定后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |
| D10 `scripts/verify-2766.sh` 不修改（历史证据脚本，绑定已关闭的 #2766）；其 R3/R4 token 描述的是 #2766 当时口径，已被本节 §2 取代 | Architect | 本计划接受即锁定 | 若审计要求“翻转历史脚本”，须保留 `docs/evidence/2766/` 原产物并新增 superseded 说明，不得改写历史证据 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2934 --summary-file tmp/pre-ready-2934-summary.md --changed-files tmp/pre-ready-2934-changed.txt --evidence-file docs/evidence/2934/evidence.json --report docs/evidence/2934/pre-ready-2934.json`
- 行级验证：`bash scripts/verify-2934.sh r1 r2 r3 r4 r5 r6`（逐行 PASS/FAIL，产物落 `docs/evidence/2934/`）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + 定向单测 + 编译冒烟在本单，全量由 develop 批次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧（不阻塞本单 ready）：合入后在预生产 preweb 用 `haidian_admin@tuneloop.com` 走查 `/staff` → 「申请加入」提交成功（`pending_approval`）+「网点成员管理」可列出本网点成员；商户管理员在「邀请管理」可审批。

## Out of Scope

- `docs/spec/permissions.md`：角色权限位不变（`site_admin` 仍持 bit15-19），本单只按 business_role 收口端点；矩阵不改。
- `POST /sites/:id/members` 的 P1 直绑（O-04 设计允许）与 `DELETE`/`PUT`（移除成员/改角色）：`site_admin` 经「网点成员管理」仍可操作本网点，不改语义。
- 移动端（`frontend-mobile`）：无创建员工/申请加入流程，不改。
- `staffCreateIntent`（#2478 一次性意图）的 `userType` 字段与其用例：页面只消费 `CREATE_INTENT_OPEN`，本单不改。
- 复核 `#2766` 遗留的 IAM 孤儿账号清理（ops）与「IAM 孤儿面板」（#2773）：不在本单。
- `transit`（中转网点）分支在 `addMembersCore` 中的 `site.Type == "transit"` 旁路：中转网点为平台侧维护（`/admin/transit-sites` 需 `SysPermTenantView`），商户 `site_admin` 无法通过 `hasSiteAccess` 的 tenant 校验；如观察到越权另立 Issue。
- `#2810`（预生产走查「已添加，激活后自动分配权限」提示）：其验收回执继续由该 `waitForConfirm` 单承担，本单不并入。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2934.sh r1` | `docs/evidence/2934/R1-redgreen.txt` | exit 0 且含 `RED_FORBID_HTTP=200`、`RED_IAM_CREATE_CALLS=1`、`RED_ROLE_GUARD=0`、`RED_FAIL=1`、`GREEN_FORBID_HTTP=403`、`GREEN_FORBID_CODE=40301`、`GREEN_IAM_CREATE_CALLS=0`、`GREEN_ROLE_GUARD=1`、`GREEN_FAIL=0`、`R1_OK=1`；red 段须来自 `<fix>^` worktree（`RED_TREE` 与 fix 父提交一致） | PASS（10 项 token 全为期望值） | 修前用例也 PASS（`RED_FAIL` 不为 1）、修后仍先建 IAM 账号、red 树不是 fix 父提交 → FAIL | dev |
| R2 | `bash scripts/verify-2934.sh r2` | `docs/evidence/2934/R2-role-matrix.txt` | exit 0 且含 `MATRIX_CASES=6`、`MATRIX_FAIL=0`、`CASE_SA_USERS_HTTP=403`、`CASE_SA_USERS_CREATES=0`、`CASE_SA_BULK_HTTP=403`、`CASE_SA_INVITE_SEND_HTTP=403`、`CASE_SA_MEMBERS_NEW_USERS=40311`、`CASE_SA_MEMBERS_P1_HTTP` 为 200 或 201、`CASE_MA_USERS_HTTP=200`、`GO_TEST_EXIT=0`、`R2_OK=1` | PASS（11 项 token 全为期望值） | 批量导入仍 200、直发邀请仍 201、P1 误拒、商户管理员被误拒、`CASE_SA_MEMBERS_NEW_USERS` 不是 40311 → FAIL | dev |
| R3 | `bash scripts/verify-2934.sh r3` | `docs/evidence/2934/R3-frontend-pure.txt` | exit 0 且含 `ENTRY_SITE_ADMIN_CREATE=0`、`ENTRY_SITE_ADMIN_MANAGE=1`、`ENTRY_SITE_ADMIN_APPLY=1`、`ENTRY_MERCHANT_CREATE=1`、`ENTRY_SYSTEM_CREATE=1`、`ENTRY_SITE_MEMBER_NONE=1`、`ENTRY_UNKNOWN_CREATE=1`、`APPLY_IDENTIFIER_PHONE=1`、`APPLY_ROLE_DEFAULT=1`、`APPLY_NOTE_OMITTED=1`、`MODE_SITE_ADMIN_BLOCKED=role`、`MODE_SITE_ADMIN_TYPE=merchant_direct`、`MODE_MERCHANT_ADMIN_TYPE=merchant_direct`、`NODE_TEST_EXIT=0`、`R3_OK=1` | PASS（15 项 token 全为期望值） | `site_admin` 仍可创建、仍派生 `site_staff`、备注空仍发空串、角色缺省非 `site_member` → FAIL | dev |
| R4 | `bash scripts/verify-2934.sh r4` | `docs/evidence/2934/R4-wiring-static.txt` | exit 0 且含 `IMPORT_ENTRY_HELPER=1`、`CREATE_BUTTON_GATED=1`、`BULK_BUTTON_GATED=1`、`MANAGE_ENTRY=1`、`APPLY_ENTRY=1`、`APPLY_MODAL_ENDPOINT=1`、`APPLY_MODAL_NO_CREATE_CALL=1`、`NO_SITE_DISABLED=1`、`ESLINT_EXIT=0`、`R4_OK=1` | PASS（10 项 token 全为期望值） | 按钮未门控、弹窗调用创建端点、无网点未禁用、ESLint 报错 → FAIL | dev |
| R5 | `bash scripts/verify-2934.sh r5` | `docs/evidence/2934/R5-docs.txt` | exit 0 且含 `API_ROLE_GATE=1`、`API_THREE_ENDPOINTS=1`、`API_SITE_MEMBERS_P1P3=1`、`UI_SITE_ADMIN_NO_CREATE=1`、`UI_APPLY_MODAL_FIELDS=1`、`CASES_O06_APPLY_ONLY=1`、`DOCS_EXIT=0`、`R5_OK=1` | PASS（8 项 token 全为期望值） | ui.md 仍写 `site_admin → 网点员工`、api.md 缺 40301 契约、§3.30 仍写“姓名” → FAIL | dev |
| R6 | `bash scripts/verify-2934.sh r6` | `docs/evidence/2934/R6-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_DIFF=0`、`PC_BUILD=0`、`R6_OK=1` | PASS（5 项 token 全为期望值） | 编译失败、gofmt 有差异、PC 构建非 0 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_role_2934.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/bulk_import.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/create_user_2766_test.go`
- `backend/handlers/create_user_2934_test.go`
- `backend/handlers/site_member_2934_test.go`
- `frontend-pc/src/utils/siteMemberEntry.js`
- `frontend-pc/tests/siteMemberEntry.test.mjs`
- `frontend-pc/src/utils/staffCreateMode.js`
- `frontend-pc/tests/staffCreateMode.test.mjs`
- `frontend-pc/src/components/SiteMemberApplyModal.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `scripts/verify-2934.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/organization.md`
- `docs/evidence/2934/plan.md`
- `docs/evidence/2934/R1-redgreen.txt`
- `docs/evidence/2934/R2-role-matrix.txt`
- `docs/evidence/2934/R3-frontend-pure.txt`
- `docs/evidence/2934/R4-wiring-static.txt`
- `docs/evidence/2934/R5-docs.txt`
- `docs/evidence/2934/R6-build.txt`
- `docs/evidence/2934/evidence.json`
- `docs/evidence/2934/pre-ready-2934.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`（口径见 `prompts/checks/verification-matrix.md`）。`frontend-pc` 无组件测试运行器，页面/弹窗接线行使用 `static` 并带 Owner 豁免（Decision Lock D6 → UI static exemption）。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | Go 定向单测（修前 worktree 红 / 修后绿） |
| R2 | runtime | Go 定向单测（角色 × 端点矩阵 + 网点成员 P1/P3） |
| R3 | runtime | `node --test` 纯函数（入口派生 + 申请 payload + 语义翻转） |
| R4 | static | 页面/弹窗源码结构断言 + ESLint（Owner UI static exemption，D6） |
| R5 | static | 文档口径 token |
| R6 | runtime | `go build` / 编译冒烟 / gofmt / PC 构建 |

### Workload

- Size: L
- Basis: 7 个 Go 文件（1 新守卫 + 3 处 handler 接线 + 1 处既有测试语义翻转 + 2 个新测试）+ 5 个前端文件（2 新 + 1 新测试 + 2 处语义翻转/接线）+ 1 个证据执行器 + 3 份文档 + 6 份证据产物 + evidence.json；无 migration、无 IAM 改动、无跨仓依赖；>5 文件且 6 条证据行 → L
- Confidence: medium（后端收口判据与 fake IAM 基建均已存在；风险集中在 `#2766` 语义翻转的连带断言与前端静态证据口径）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2934/R1-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2934/R2-role-matrix.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2934/R3-frontend-pure.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2934/R4-wiring-static.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2934/R5-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2934/R6-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无


*Model: DeepSeek V4.1 Flash 1017*

