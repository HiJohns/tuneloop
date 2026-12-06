## Accepted Plan — #2849 登录身份按组织域拆分（方案 A：维修师商户级落位，tuneloop 侧收敛）（rev 3：补齐网点级邀请生命周期 R8 + D7 + 写入路径全集）

Tags: code:go, code:test, code:frontend, doc

### 0. 结论摘要（Round 2 对 Round 1 前提的修正）

Round 1 判定「修复必须改 IAM 登录上下文的结构性契约（新增 `context_key`、改 `idx_user_org_unique_active`）」。**Round 2 逐层核实后该前提不成立**，Owner 选定的方案 A（数据落位 / 商户级技师）下 **beaconiam 无需任何代码或契约变更**：

| 已核实事实 | 代码证据 | 结论 |
|---|---|---|
| 每条非 `member` 活跃 relation 产出一条 context，`org_id` 即身份键 | `beaconiam/internal/auth/login_contexts.go:31-58` | 商户根组织上的 `repair_technician` relation **本来**会产出独立 context |
| 选中 `context` 后按 `org_id` 取 relation，`fn_roles` 只来自该 relation | `beaconiam/internal/auth/wx_context.go:193-209` | 选商户身份 → token 天然只含该 relation 的角色，无需域内过滤 |
| 身份 label 由 tuneloop 单一 owner 组合，缺网点名时回退 IAM 组织名 | `backend/handlers/auth.go:948-1013`（`wxIdentityLabel2455`） | 商户根 context → `卡丹萨`，加徽标职位 = Owner 期望的 `卡丹萨 · 维修师` |
| 契约文档已规定技师是「直属商户（绑定商户根组织，忽略 site_id）」 | `docs/spec/api/api.md:7177` | 网点级技师是**实现/UI 漂移**，不是文档目标口径 |
| 技师档案只有 `tenant_id`，无 site 维度 | `backend/models/models.go:1494-1504` | 商户级技师语义上覆盖商户子树 |
| 商户根 relation 的 JWT：`role=repair_technician`、`tid=ResolveRootOrg(oid)=oid` | `beaconiam/internal/auth/handler.go:319-342`、`fillOrgContext` | 域判定判据 = `role == repair_technician && oid != "" && tid == oid` |
| 该 JWT 经 `GetBusinessRole` 落到 `site_member`，`GetVisibleOrgIDs` 只返回 `[oid]`（不含网点） | `backend/middleware/iam.go:648-691` | **可见范围必须显式扩展**（rev 2 已登记为 `backend/middleware/iam.go` 变更 + R7 验收行），否则商户级技师看不到任何网点 |

因此本单 = **tuneloop 侧三项收敛**：① 判定单点 + 权限面 + **可见范围**（`backend/middleware/iam.go:673-691`）支持商户级技师；② 网点域写入路径不再产出技师；③ 身份文案单点收敛（`role` ∪ `functional_roles`）。存量 `user_org_relations` 的落位迁移属 beaconiam 库，按 D5 另立跨仓 Issue（本单上线后才可执行，顺序见 §14）。

> **rev 2 修订（plan_gap 补登）**：rev 1 在 §0 认定「可见范围是本单真正的代码缺口」，却把 `backend/middleware/iam.go` 漏在 `### Files` 之外、也没有对应矩阵行。rev 2 补：① `### Files` 登记 `backend/middleware/iam.go` + `backend/middleware/visible_org_2849_test.go`；② 新增 **R7**（商户技师可见范围）矩阵行 / G0 / 合同 / 证据；③ Decision Lock 新增 **D6**（`GetBusinessRole` 保持 `site_member` 的裁定与不外溢论证）。语义范围不变，仅补齐验收面。

> **rev 3 修订（plan_gap 补登 · 网点级邀请生命周期）**：rev 2 的 R3 只登记了 3 个网点域写入入口，遗漏**邀请生命周期**，逐层核实后实际有 6 条会落 `site_members.repair_technician` 的路径（4 创建 + 3 接受，其中 `POST /api/sites/:id/members` 走 `addMembersCore`，实现文件是 `site_member_common.go` 而非 `site_member.go`）。rev 3 补：① `### Files` 登记 `backend/handlers/staff_invite.go`、`backend/handlers/iam_callback.go`、`backend/handlers/site_member_common.go` 与新增接受侧用例文件；② R3 扩到 5 个创建侧断言（含 2 个商户级正例），新增 **R8**（邀请接受侧：`accept-invite` / `invitations/:id/accept` / IAM `user.activated` 三路）；③ 新增 **D7** 锁定「域判定谓词 + 哨兵错误 + IAM 回调只改本类错误码」；④ §9 补齐受影响的既有用例（`site_member_test.go`、`site_member_roles_jsonb_2475_test.go`、`member_role_change_pending_2815_test.go`、`iam_callback_2228_test.go` 的**重夹具**而非删测）与「保持」清单。语义范围不变，仅补齐验收面。

> **rev 3 方案取舍（escalation 两选项）**：采纳 **O1**（`### Files` 补齐实现文件 + 新增可执行验收行），**否决 O2**（缩小范围、把 §9 第 3 行改为「保持」）。理由：O2 下 `POST /api/sites/:id/invites/send` 仍可创建网点级技师邀请、`bindInvitee` 仍会写出 `site_members.repair_technician`，与 Owner 的「维修师傅是商户级角色」直接冲突，D4 无法闭合（负例：O2 会留下「新建入口收敛但存量邀请仍能落地网点级技师」的缺口，`/review` 需为每个「保持」逐条背书）。O1 的代价是在 `iam_callback.go` 引入 `400` 分支，已用「只对哨兵错误」+「依赖故障仍 500」的重夹具用例把风险收敛（§2 盲区 8）。

### 1. Decision Lock

| 决策项 | 结论 | 依据 / 责任人 | 未锁定时的处理 |
|---|---|---|---|
| **D1** 技师身份作用域 | **商户根组织**（`oid = tid = merchants.org_id`） | Owner 2026-12-03 回复「A」（`方案 A — 数据落位（商户级技师）`）；`api.md:7177` 既有契约；`TechnicianProfile` 无 site 维度 | 已锁定 |
| **D2** 同 org 多域表达 | **不改**：不加 `context_key`，不改 `idx_user_org_unique_active` | Architect 裁定（§0 表 1-3 行，Contract S 推导：`contexts[]` 字段与判别规则零变更，旧客户端行为等价） | 已锁定（若 Owner 反悔改走 B′，本单作废重开） |
| **D3** 存量关系落位 | 本单**不写任何存量数据**（红线）；落位迁移由 beaconiam Issue 承载，Owner 授权 + Ops 预生产回执 | Architect + Owner | 未执行前报障账号仍为合并形态，属落位单验收面（见 §14） |
| **D4** 网点级技师能力 | **取消**：网点域不再接受 `repair_technician`；商户级技师可受理**本商户子树**内网点 | Owner 在 Issue 正文的断言「维修师傅是商户级角色」+ D1 | **Owner 可见影响（RISK-D4）**：① 存量网点级技师权限由「单网点」扩到「商户全网点」（随落位单生效）；② 网点管理员不再能创建/邀请技师，须由商户管理员创建（与 #2934「仅商户管理员可创建/邀请」一致）。D4 若被否决，本单停在 `/work` 前即可，无需返工计划 |
| **D5** 跨仓交付形态 | 另立 `HiJohns/beaconiam` Issue（`status:todo`）承载落位迁移；**本单不依赖它**（顺序：本单上线 → 落位单执行） | Architect 裁定；依赖方向见 §14 | 已锁定 |
| **D6** 商户级技师的 `business_role` | **保持不变 = `site_member`**（`GetBusinessRole` 一行不改）；只把 `GetVisibleOrgIDs` 对「商户级技师」这一种身份扩到「商户根 + 商户子树网点」。判据复用 `backend/services/technician_scope.go` 单点，不在 middleware 另写角色比较 | Architect 裁定。依据：① `#2687`/`#2681` 已锁定「商户根组织非白名单角色一律 `site_member`」，改判定会推翻该单断言；② `BusinessRoleSiteMember` 在 13 处 handler 分支（`staff_members.go:127,157`、`warehouse.go:358`、`admin.go:99`、`api.go:357`、`user_settlement.go:1807,1826`、`instrument_loss.go:445` 等）作为**范围分类器**使用，新增角色值需同批改全部站点并重跑各自回归 → 超出本单 | 已锁定。**不外溢论证（对 `/review` 的第一问）**：`site_member` 不授予管理入口——① `POST /api/users` 与 `PUT /api/users/:id` 走 `RequireSysPerm(SysPermUserCreate/Update)`，技师无该 sys_perm；② `POST /api/iam/users` 由 `iamCreateUserDenied`（`iam_proxy.go:348-353`，`site_admin` 直接拒 + 非 `user:create` 位拒）fail-closed 拦截；③ `GET /api/staff/members`（`staff_members.go:127-140`）对 `site_member` 还要 `site_members` 行，商户级技师**没有该行** → `40300`「你不在任何网点中」；④ 徽标/身份文案由 R5 单点按域渲染，技师显示「维修师傅」而非「员工」。**代价（Owner 可见）**：见 RISK-D4 ①，可见数据面（乐器/订单/维修工单/用户检索 `iam_proxy.go:236`）由「单网点」扩到「商户子树」，跨商户仍被排除（R7 负例） |
| **D7** 网点域技师写入/邀请生命周期的判定与错误契约 | **谓词唯一**：`services` 单点新增 `IsSiteDomainOrg(db, orgID)`（`sites` 表存在 `org_id = orgID` 的记录 = 网点域；否则商户/命名空间域）。**拒绝集合** = 主角色或 `roles` 集合中任一项为 `repair_technician` 的网点域写入（`hasSiteRole`（`repair.go:596-614`）按 `Roles` 集合判定，保留集合项 = 保留能力）。**创建侧**一律 `400` + `40002` + 中文「维修师傅为商户级角色，请由商户管理员创建」，且**不调用 IAM**；**接受侧**由 `bindInvitee` 先于任何 IAM 调用返回哨兵 `services.ErrSiteScopeTechnician`，三个接受入口用 `errors.Is` 映射为 `400` + `40002`（不写 `site_members`、不改邀请状态、不调 IAM）。`iam_callback.go` **只**把该哨兵映射为 `400`+`40002`，其余 bind 错误保持 `500`+`50000`（保留 #2228 的 IAM 重试语义）。混合批次先处理完全部邀请，命中的保持 `pending` 并计数，最后按命中数返回 `400`+`40002`（不因首个命中就中断其余邀请的绑定，也不静默吞错） | Architect 裁定（D4 的落地契约）。依据：#2849 plan_gap（work 2026-12-04）；`grep -rn "SiteMember{" backend` 实测 6 条写入站点与 3 条接受站点；端点表已按 `backend/main.go` 核对（`POST /api/sites/:id/invites/send`，不是 `/invites`） | 已锁定。**边界（保持，不在本单）**：`iam_proxy.go` `ensureSiteMember` 是 IAM 权威状态的本地镜像，本单不改——存量网点级技师因此仍以镜像形式存在并可继续工作，直到 C2 落位单迁移（与 R2 `LEGACY_SITE_TECH_ALLOW=1` 一致） |

> `historical_baseline` / `target_semantics` 标注：本单所有矩阵行均为 **`target_semantics`**（目标口径 = 方案 A 落位后的行为）；`historical_baseline` 只用于 §9「被翻转的既有断言」的旧值列。

### 2. Input Truth & Tool Preflight

- **Source of truth（唯一）**：`backend/services` 新增判定单点 `technician_scope.go`；`docs/spec/api/api.md:7177`（技师归属）+ §7112/§7368（关系角色映射）；`docs/spec/ui/ui.md:697`（徽标职位）+ §2790（网点角色下拉）。
- **开工基线**：`origin/develop`（rev 3 实测 `21fd2f231`）。开工前 `git fetch origin --prune` 并重跑 `grep -rn "SiteMember{" backend --include="*.go" | grep -v _test` 与 `grep -rn "repair_technician" backend/handlers backend/services` 复核站点清单，任一站点与 §3 矩阵或 §2 写入清单不一致 → 以实测为准并先回写计划（`root_cause: plan_gap`）。
- **写入路径全集（rev 3 实测，D4/D7 的收敛对象）**：

  | 域 | 入口（`METHOD /api/path`） | 实现落点 | 状态 |
  |---|---|---|---|
  | 网点 | `POST /api/users`（`user_type=site_staff` + `role=repair_technician`） | `user_staff.go` `CreateUser` | R3 拒绝 |
  | 网点 | `PUT /api/users/:id`（目标/派生 org 为网点域） | `user_staff.go` `UpdateUser`（含 `performSiteTransfer` 派生行） | R3 拒绝 |
  | 网点 | `POST /api/sites/:id/members` | `site_member.go` `AddMember` → `site_member_common.go` `addMembersCore` | R3 拒绝 |
  | 网点 | `PUT /api/sites/:id/members/:uid` | `site_member.go` `UpdateMemberRole` | R3 拒绝 |
  | 网点 | `POST /api/sites/:id/members/apply` | `member_invite_2114.go` `ApplySiteMembership` | R3 拒绝 |
  | 网点 | `POST /api/sites/:id/invites/send` | `staff_invite.go` `SendStaffInvite` | R3 拒绝 |
  | 网点 | `POST /api/user/accept-invite` | `staff_invite.go` `AcceptInvite` → `bindInvitee` | R8 拒绝 |
  | 网点 | `POST /api/user/invitations/:id/accept` | `staff_invite.go` `AcceptInvitation` → `bindInvitee` | R8 拒绝 |
  | 网点 | IAM 回调 `user.activated` | `iam_callback.go` → `bindInvitee` | R8 拒绝 |
  | 商户 | `POST /api/users`（`user_type=repair_technician`） | `user_staff.go` `CreateUser` | R3 正例放行 |
  | 商户 | `POST /api/admin/merchants/:id/invites`（`kind=repair_technician`） | `member_invite_2114.go` `InviteToMerchant` | R3 正例放行 |
  | 商户 | 商户级邀请接受（`SiteID IS NULL`，`Role=repair_technician`） | `staff_invite.go` `bindInvitee` | R8 正例放行 |
  | 镜像 | IAM `SyncUsers` → `ensureSiteMember` | `iam_proxy.go` | **保持**（D7 边界；由 C2 落位单收敛） |
  | 已收敛 | 中转网点 `POST /api/admin/transit-sites/:id/members` | `transit_site_admin.go` | 既有 `40001` 已拒技师，不改 |

- **端点权威（Endpoint Table Rule）**：上表路径均取自 `backend/main.go`，用 `bash scripts/api-endpoint-check.sh --check <计划文件>` 核对（rev 3：`OK=13 UNKNOWN=0`）。特别地，网点邀请发送是 `POST /api/sites/:id/invites/send`，**不是** `/invites`；网点成员更新是 `PUT /api/sites/:id/members/:uid`。
- **损坏输入拒绝**：`scripts/verify-2849.sh` 任一步骤的工具缺失（`go` / `node` / `npx` 不可用）→ 输出 `INFRA_MISSING` 且 exit 2，不得打印 PASS；`npm` 依赖缺失（`node_modules` 不存在）→ 同上。
- **工具盲区（实现时必须手工覆盖）**：
  1. `grep` 只能证明字符串存在，不能证明「网点域写入被拒」；R3 必须用 handler 请求级断言（HTTP + code），不得只靠源码 grep。
  2. `resolveOperatorSiteMemberships`（`backend/handlers/repair.go:575-593`）只读本地 `site_members`，商户级技师**没有**该行；不得用「补一行 site_members 假数据」绕过，必须走新判定单点。
  3. `AccountSelect.jsx` 的副标题当前只读 `functional_roles`（`ROLE_LABELS` 本地表），商户根 relation 的 `fn_roles` 可能是空数组，`role` 字段才是权威职位 → 文案函数必须同时吃 `role`。
  4. 证据产物禁止出现全量套件痕迹（`ok  tuneloop-backend/...` 包级汇总），只输出 `KEY=VALUE` 夹具断言行（pre-ready P20 反向校验）。
  5. `GetVisibleOrgIDs` 依赖 `ContextKeyIAMClient` 取 IAM 组织树（`backend/middleware/iam.go:694-724` `getOrgDescendants`）：无客户端 / `ListOrganizations` 失败时**静默降级**为 `[orgID]`。R7 必须注入真实 `*services.IAMClient`（`services.SetIAMInternalURLForTesting(httptest srv.URL)` + `NewIAMClientWithCredentials`，参考 `backend/services/iam_client_list_orgs_pagination_2459_test.go:46-72`）并断言子树；**不得**用 `nil` 客户端跑 R7（那样只会得到 `[oid]`，用例恒真）。同时断言降级路径不被误当「全量可见」：`GetVisibleOrgIDs` 返回 `nil` 仅限 system_admin / platform_staff（`VIS_CUSTOMER_ORGS=0` 用空 `oid` 的顾客上下文覆盖）。
  6. `addMembersCore`（`backend/handlers/site_member_common.go:195`）被**普通网点**（`site_member.go` `AddMember`）与**中转网点**（`transit_site_admin.go` `AddTransitSiteMember`）共用；中转侧已在调用前用 `40001` 拦截非 `site_admin|site_member`。守卫必须加在 core 内（否则普通网点绕过），但**不得**改写中转侧既有的 `40001` 文案/码（R3 只断言普通网点入口为 `400` + `40002`）。
  7. `bindInvitee`（`staff_invite.go:315`）内部自己 `services.NewIAMClient()`，因此**哨兵判定必须在该调用之前**，否则「未调用 IAM」断言无法成立（R8 用 IAM mock 计数 0 判定）。
  8. `iam_callback.go` 的 `500` 语义被 #2228 的重试用例依赖（`failFirst` 注入依赖故障 → 首轮 500 → 重放 200）。rev 3 的翻转方式是**重夹具**（把该用例的网点级技师邀请改成 `site_member`），另加一条「技师 → 400 + 保持 pending」负例；**禁止**删除该重试用例或把 `500` 全量改成 `400`。
- **禁止**：批量正则替换（9 个站点语义各不相同：创建 / 成员新增 / 成员角色 / 加入申请 / 邀请发送 / 三条接受路径 / 可见范围）；新增 allowlist；改动 `repair_service.go` 既有角色白名单语义（该处为 JWT 角色直判，保持不动）；在 `backend/services/technician_scope.go` 之外复制判定——`backend/middleware/iam.go` 的可见范围分支**必须**复用该单点（`services` 不依赖 `middleware`，无 import 环）。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 判定单点（商户级技师 + 商户子树站点范围，表驱动 8 例） | `backend/services/technician_scope.go`、`backend/services/technician_scope_test.go` | `bash scripts/verify-2849.sh r1` | 商户技师（`tid=oid`）/ 网点技师（`tid!=oid`）/ 无 org / 顾客 / 同商户网点 / 他商户网点 / 网点不存在 | 后端（Go 定向单测） | `BUILD_EXIT=0`、`SCOPE_CASES=8`、`SCOPE_MISMATCH=0` | R1 |
| R2 权限面：商户级技师可报价/接管/受理本商户网点，跨商户拒绝，网点级技师存量路径保持 | `backend/handlers/quote.go`、`backend/handlers/repair.go`、`backend/handlers/repair_request.go`、`backend/handlers/technician_scope_2849_test.go` | `bash scripts/verify-2849.sh r2` | 商户技师 + 同商户网点 / 商户技师 + 他商户网点 / 存量网点技师 | 后端（handler 请求级） | `QUOTE_SAME_MERCHANT_ALLOW=1`、`QUOTE_CROSS_MERCHANT_DENY=1`、`TAKEOVER_SAME_MERCHANT_ALLOW=1`、`TAKEOVER_CROSS_MERCHANT_DENY=1`、`REQ_ACCEPT_SAME_MERCHANT_ALLOW=1`、`LEGACY_SITE_TECH_ALLOW=1`、`R2_MISMATCH=0` | R2 |
| R3 网点域写入路径不再产出技师（6 个拒绝入口：创建 / 成员新增 / 成员角色 / 加入申请 / 邀请发送 / 用户改角色，成员角色含 `roles` 集合；2 个商户级正例放行） | `backend/handlers/user_staff.go`、`backend/handlers/site_member.go`、`backend/handlers/site_member_common.go`、`backend/handlers/member_invite_2114.go`、`backend/handlers/staff_invite.go`、`backend/handlers/technician_scope_2849_test.go` | `bash scripts/verify-2849.sh r3` | 拒绝：`POST /api/users`（`user_type=site_staff` + `role=repair_technician`）/ `POST /api/sites/:id/members`（主角色技师）/ `POST /api/sites/:id/members`（`roles` 集合含技师）/ `PUT /api/sites/:id/members/:uid`（技师）/ `POST /api/sites/:id/members/apply`（技师）/ `POST /api/sites/:id/invites/send`（技师）/ `PUT /api/users/:id`（目标 org 有 `sites` 行 + 技师）；放行：`POST /api/users`（`user_type=repair_technician`）/ `POST /api/admin/merchants/:id/invites`（`kind=repair_technician`） | 后端（handler 请求级） | `SITE_STAFF_TECH_DENY=1`、`SITE_ADD_MEMBER_TECH_DENY=1`、`SITE_ADD_MEMBER_ROLESET_TECH_DENY=1`、`SITE_ROLE_PUT_TECH_DENY=1`、`SITE_APPLY_TECH_DENY=1`、`SITE_INVITE_SEND_TECH_DENY=1`、`SITE_USER_PUT_TECH_DENY=1`、`MERCHANT_TECH_CREATE_ALLOW=1`、`MERCHANT_INVITE_TECH_ALLOW=1`、`R3_MISMATCH=0` | R3 |
| R4 登录身份列表按域渲染两条身份，副标题吃 `role` ∪ `functional_roles`（`render(` + `@testing-library`，DOM 断言） | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/utils/identity.js`、`frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx` | `bash scripts/verify-2849.sh r4` | 两份 context fixture：网点域（`org_id=site`、`role=ADMIN`、`functional_roles=[site_admin]`）+ 商户域（`org_id=merchant`、`role=repair_technician`、`functional_roles=[]`）；另加顾客 context | weapp 源（jsdom 真实 render） | `ITEMS=3`、`ITEM_SITE_LABEL=卡丹萨 · 卡丹萨西铁营`、`ITEM_MERCHANT_LABEL=卡丹萨`、`ITEM_MERCHANT_ROLE=维修师傅`、`ITEM_SITE_ROLE=网点管理员`、`MERGED_ITEM=0`、`CUSTOMER_ROLE=顾客身份` | R4 |
| R5 徽标文案单点（`role` ∪ 网点角色 ∪ `fn_roles`，`site_admin` 隐含 `site_member`），表驱动 6 例 | `frontend-mobile/src/utils/identity.js`、`frontend-mobile/scripts/page-smoke/identity-2849.test.js` | `bash scripts/verify-2849.sh r5` | 商户技师（仅 `role`）/ 网点管理员 / 管理员+员工 / 员工+技师 / 顾客 / 空 | H5 与 weapp 共享纯函数 | `BADGE_CASES=6`、`BADGE_MISMATCH=0` | R5 |
| R6 契约文档收口（`api.md` 网点角色不再含技师、`ui.md` 网点角色下拉移除技师、徽标口径含商户技师） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2849.sh r6` | 源码结构断言（文档口径） | 文档 | `DOC_API_MERCHANT_TECH=1`、`DOC_API_SITE_ROLE_TECH=0`、`DOC_UI_SITE_DROPDOWN_TECH=0`、`DOC_UI_BADGE_TECH=1` | R6 |
| R7 可见范围：商户级技师 → 商户根 + 商户子树网点；存量网点技师 / 网点员工 / 顾客边界不变；`GetBusinessRole` 不动（D6） | `backend/middleware/iam.go`、`backend/middleware/visible_org_2849_test.go` | `bash scripts/verify-2849.sh r7` | 商户技师（`role=repair_technician`、`tid=oid=M`）/ 存量网点技师（`tid=M`、`oid=S1`）/ 商户管理员（`ADMIN`、`tid=oid=M`）/ 网点员工（`STAFF`、`oid=S1`）/ 顾客（空 `oid`）；httptest IAM 组织树 = `M` + `S1,S2←M` + `S3←S1` + 他商户 `O` + `OS←O` | 后端（Go 定向单测 + httptest IAM 组织树） | `VIS_MERCHANT_TECH_ORGS=4`、`VIS_MERCHANT_TECH_CROSS_MERCHANT=0`、`VIS_SITE_TECH_ORGS=1`、`VIS_SITE_STAFF_ORGS=1`、`VIS_MERCHANT_ADMIN_ORGS=4`、`VIS_CUSTOMER_ORGS=0`、`TECH_BUSINESS_ROLE=site_member`、`VIS_MISMATCH=0` | R7 |
| R8 邀请接受侧不再落地网点级技师（`accept-invite` / `invitations/:id/accept` / IAM `user.activated` 三路统一 `400` + `40002`，邀请保持 `pending`，不写 `site_members`，不调 IAM）；商户级技师邀请仍正常绑定 | `backend/handlers/staff_invite.go`、`backend/handlers/iam_callback.go`、`backend/handlers/technician_invite_2849_test.go`、`backend/handlers/iam_callback_2228_test.go` | `bash scripts/verify-2849.sh r8` | 网点级技师邀请（`staff_invites.site_id != NULL`、`role=repair_technician`）各一条 pending 行，分别经三条接受路径；混合批次 = 网点级技师邀请 + 网点级 `site_member` 邀请各一条；商户级技师邀请（`site_id IS NULL`、`role=repair_technician`）一条 | 后端（handler 请求级 + IAM mock 计数） | `ACCEPT_INVITE_CODE_TECH_DENY=1`、`ACCEPT_INVITATION_CODE_TECH_DENY=1`、`ACCEPT_IAM_CALLBACK_TECH_DENY=1`、`ACCEPT_TECH_NO_SITE_MEMBER=1`、`ACCEPT_TECH_INVITE_PENDING=1`、`ACCEPT_TECH_NO_IAM_BIND=1`、`ACCEPT_MIXED_BOUND=1`、`ACCEPT_MERCHANT_TECH_ALLOW=1`、`ACCEPT_CALLBACK_FAULT_KEEPS_500=1`、`R8_MISMATCH=0` | R8 |

### 4. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 表驱动 8 例：`P_MERCHANT_TECH`（`role=repair_technician`、`oid=tid`）、`N_SITE_TECH`（`oid=site`、`tid=merchant`）、`N_SITE_ADMIN`、`N_EMPTY_ORG`、`N_CUSTOMER`、`P_SITE_IN_MERCHANT`（`sites.tenant_id=oid`）、`N_SITE_OTHER_MERCHANT`、`N_SITE_MISSING` | `cd backend && go test ./services -run '^TestTechnicianScope2849$' -count=1`（包装于 `scripts/verify-2849.sh r1`） | `docs/evidence/2849/R1-scope-predicate.txt` |
| R2 | `testutil.SetupTestDB` + `TestActor`：`{TenantID=merchant, OrgID=merchant, Role=repair_technician}`（商户技师）、`{TenantID=merchant, OrgID=site, Role=repair_technician}`（存量网点技师）、他商户 `{TenantID=other, OrgID=other}`、待报价 `repair_requests` + 带 `current_site_id` 的乐器 | `cd backend && go test ./handlers -run '^TestTechnicianScope2849Handlers$' -count=1 -v`（包装于 `scripts/verify-2849.sh r2`） | `docs/evidence/2849/R2-permission-surface.txt` |
| R3 | 同上 DB + `sites` 行（网点域判定依据）；7 个拒绝请求（含 `POST /api/sites/:id/members` 的 `role` 与 `roles` 集合两种形态、`POST /api/sites/:id/invites/send`）+ 2 个商户级正例（`user_type=repair_technician` 创建、`kind=repair_technician` 商户邀请） | `cd backend && go test ./handlers -run '^TestTechnicianWritePath2849$' -count=1 -v`（包装于 `scripts/verify-2849.sh r3`） | `docs/evidence/2849/R3-write-path.txt` |
| R4 | `installFetchMock()` + 账户 fixture：`contexts=[{org_id=site, label=卡丹萨 · 卡丹萨西铁营, role=ADMIN, functional_roles=[site_admin]}, {org_id=merchant, label=卡丹萨, role=repair_technician, functional_roles=[]}]` 加 `{type=customer, label=顾客}` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/account-select-2849.test.jsx`（包装于 `scripts/verify-2849.sh r4`） | `docs/evidence/2849/R4-identity-render.txt` |
| R5 | 6 组 `{jwtRole, siteRoles, fnRoles}` 输入（见 R5 触发状态列） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/identity-2849.test.js`（包装于 `scripts/verify-2849.sh r5`） | `docs/evidence/2849/R5-badge-owner.txt` |
| R6 | fix commit 的 `api.md` / `ui.md` 改动行 | `grep` 结构断言（包装于 `scripts/verify-2849.sh r6`）；不替代 R1–R8 | `docs/evidence/2849/R6-doc-contract.txt` |
| R7 | 5 组上下文（商户技师 / 存量网点技师 / 商户管理员 / 网点员工 / 空 `oid` 顾客）+ httptest IAM 组织树（`M`、`S1←M`、`S2←M`、`S3←S1`、`O`、`OS←O`，经 `services.SetIAMInternalURLForTesting` 注入真实 `*services.IAMClient`） | `cd backend && go test ./middleware -run '^TestVisibleOrgIDs2849$' -count=1 -v`（包装于 `scripts/verify-2849.sh r7`） | `docs/evidence/2849/R7-visible-orgs.txt` |
| R8 | `testfixtures.SetupTestDB` + 直落库 `staff_invites`（网点级技师 / 网点级 `site_member` / 商户级技师各一条，`invitee_identifier` 指向同一激活用户）+ IAM mock（`services.SetIAMInternalURLForTesting`，计数 bind 调用）；三条接受路径各自独立用例 | `cd backend && go test ./handlers -run '^TestTechnicianInviteAcceptance2849$' -count=1 -v`（包装于 `scripts/verify-2849.sh r8`） | `docs/evidence/2849/R8-invite-lifecycle.txt` |

### 5. Assertions

- R1：`BUILD_EXIT=0`、`SCOPE_CASES=8`、`SCOPE_MISMATCH=0`；`N_SITE_TECH` 必须为「非商户级」（存量网点技师**不得**被判商户级，否则网点域身份会越权到商户子树）。
- R2：`QUOTE_SAME_MERCHANT_ALLOW=1`（`code=20000`）、`QUOTE_CROSS_MERCHANT_DENY=1`（`403` + `40300`）、`TAKEOVER_SAME_MERCHANT_ALLOW=1`、`TAKEOVER_CROSS_MERCHANT_DENY=1`、`REQ_ACCEPT_SAME_MERCHANT_ALLOW=1`、`LEGACY_SITE_TECH_ALLOW=1`（存量网点技师行为**保持**，不得回归）、`R2_MISMATCH=0`。
- R3：`SITE_STAFF_TECH_DENY=1`（`POST /api/users` → `400` + `40002` + 中文「维修师傅为商户级角色，请由商户管理员创建」）、`SITE_ADD_MEMBER_TECH_DENY=1`（`POST /api/sites/:id/members` 主角色技师 → `400` + `40002`）、`SITE_ADD_MEMBER_ROLESET_TECH_DENY=1`（同一入口 `roles` 集合含技师 → `400` + `40002`）、`SITE_ROLE_PUT_TECH_DENY=1`（`PUT /api/sites/:id/members/:uid` → `400` + `40002`）、`SITE_APPLY_TECH_DENY=1`（`POST /api/sites/:id/members/apply` → `400` + `40002`）、`SITE_INVITE_SEND_TECH_DENY=1`（`POST /api/sites/:id/invites/send` → `400` + `40002`）、`SITE_USER_PUT_TECH_DENY=1`（`PUT /api/users/:id` 且目标 org 有 `sites` 行 → `400` + `40002`）、`MERCHANT_TECH_CREATE_ALLOW=1`（`201` + `20000`）、`MERCHANT_INVITE_TECH_ALLOW=1`（`201` + `20100`，`kind=repair_technician`、`site_id IS NULL`）、`R3_MISMATCH=0`；6 个拒绝入口均须断言**未调用 IAM**（mock 计数 0），且 DB 中 `site_members` 与 `staff_invites` 均无新增技师行。
- R4：`ITEMS=3`、`ITEM_SITE_LABEL=卡丹萨 · 卡丹萨西铁营`、`ITEM_MERCHANT_LABEL=卡丹萨`、`ITEM_MERCHANT_ROLE=维修师傅`、`ITEM_SITE_ROLE=网点管理员`、`MERGED_ITEM=0`、`CUSTOMER_ROLE=顾客身份`。
- R5：`BADGE_CASES=6`、`BADGE_MISMATCH=0`。
- R6：`DOC_API_MERCHANT_TECH=1`、`DOC_API_SITE_ROLE_TECH=0`、`DOC_UI_SITE_DROPDOWN_TECH=0`、`DOC_UI_BADGE_TECH=1`。
- R7：`VIS_MERCHANT_TECH_ORGS=4`（商户根 `M` + `S1`/`S2`/`S3`，**不得**只含 `M`）、`VIS_MERCHANT_TECH_CROSS_MERCHANT=0`（他商户 `O`/`OS` 不在集合）、`VIS_SITE_TECH_ORGS=1`（存量网点技师**保持** `[oid]`，不得被扩到商户子树）、`VIS_SITE_STAFF_ORGS=1`（网点员工不扩）、`VIS_MERCHANT_ADMIN_ORGS=4`（商户管理员回归不变）、`VIS_CUSTOMER_ORGS=0`（空 `oid` 顾客 → `nil`，不产生过滤集）、`TECH_BUSINESS_ROLE=site_member`（D6：`GetBusinessRole` 不得被改成新角色值）、`VIS_MISMATCH=0`。
- R8：`ACCEPT_INVITE_CODE_TECH_DENY=1`（`POST /api/user/accept-invite` → `400` + `40002`）、`ACCEPT_INVITATION_CODE_TECH_DENY=1`（`POST /api/user/invitations/:id/accept` → `400` + `40002`）、`ACCEPT_IAM_CALLBACK_TECH_DENY=1`（`user.activated` → `400` + `40002`，不再是 `500`）、`ACCEPT_TECH_NO_SITE_MEMBER=1`（三路均未写 `site_members`）、`ACCEPT_TECH_INVITE_PENDING=1`（技师邀请仍为 `pending`）、`ACCEPT_TECH_NO_IAM_BIND=1`（IAM mock bind 计数 0）、`ACCEPT_MIXED_BOUND=1`（混合批次里的网点级 `site_member` 邀请仍被接受并绑定）、`ACCEPT_MERCHANT_TECH_ALLOW=1`（商户级技师邀请接受成功且产生 `technician_profiles`）、`ACCEPT_CALLBACK_FAULT_KEEPS_500=1`（依赖故障仍 `500`，`#2228` 重试语义未回归）、`R8_MISMATCH=0`。
- **负例（必须判红，不得恒真）**：R1 把 `N_SITE_TECH` 判成商户级 → `SCOPE_MISMATCH>0` FAIL；R2 跨商户技师拿到 `20000`、或存量网点技师被拒 → `R2_MISMATCH>0` FAIL；R3 任一网点域入口返回 2xx、或拒绝路径仍调用 IAM、或商户级创建/邀请被误拒 → FAIL；R4 商户域身份副标题回退成「员工身份」（即 `role` 未被消费）、或两条身份被并成一条（`MERGED_ITEM>0`）、或顾客 context 被加职位 → FAIL；R5 `site_admin` 并列「管理员 · 员工」或商户技师显示「员工」→ FAIL；R6 退回网点级技师写法 → FAIL；R7 商户技师只得到 `[M]`（可见数 = 1）、集合含 `O`/`OS`（越商户）、存量网点技师被扩到子树（`VIS_SITE_TECH_ORGS>1`）、`TECH_BUSINESS_ROLE≠site_member`（D6 被就地违反）、或用 `nil` IAM 客户端跑 R7（降级为 `[M]`，用例恒真）→ 均 FAIL；R8 任一接受路径返回 2xx、或技师邀请被改成 `accepted`、或写出了 `site_members` 行、或拒绝路径已调用 IAM、或商户级技师邀请被误拒、或依赖故障被误改成 `400`（`#2228` 重试语义回归）→ 均 FAIL。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2849.sh r1 > docs/evidence/2849/R1-scope-predicate.txt` | `docs/evidence/2849/R1-scope-predicate.txt` | exit 0 且含 `BUILD_EXIT=0` `SCOPE_CASES=8` `SCOPE_MISMATCH=0` | PASS（3 项 token 全为期望值） | 网点技师被判商户级、缺 org 被判真、用例数不足 → FAIL | dev |
| R2 | `bash scripts/verify-2849.sh r2 > docs/evidence/2849/R2-permission-surface.txt` | `docs/evidence/2849/R2-permission-surface.txt` | exit 0 且含 `QUOTE_SAME_MERCHANT_ALLOW=1` `QUOTE_CROSS_MERCHANT_DENY=1` `TAKEOVER_SAME_MERCHANT_ALLOW=1` `TAKEOVER_CROSS_MERCHANT_DENY=1` `REQ_ACCEPT_SAME_MERCHANT_ALLOW=1` `LEGACY_SITE_TECH_ALLOW=1` `R2_MISMATCH=0` | PASS（7 项 token 全为期望值） | 跨商户技师放行、存量网点技师被误拒、商户技师看不到网点 → FAIL | dev |
| R3 | `bash scripts/verify-2849.sh r3 > docs/evidence/2849/R3-write-path.txt` | `docs/evidence/2849/R3-write-path.txt` | exit 0 且含 `SITE_STAFF_TECH_DENY=1` `SITE_ADD_MEMBER_TECH_DENY=1` `SITE_ADD_MEMBER_ROLESET_TECH_DENY=1` `SITE_ROLE_PUT_TECH_DENY=1` `SITE_APPLY_TECH_DENY=1` `SITE_INVITE_SEND_TECH_DENY=1` `SITE_USER_PUT_TECH_DENY=1` `MERCHANT_TECH_CREATE_ALLOW=1` `MERCHANT_INVITE_TECH_ALLOW=1` `R3_MISMATCH=0` | PASS（10 项 token 全为期望值） | 任一网点域入口 2xx、拒绝仍打 IAM、商户级创建/邀请被误拒、`roles` 集合形态未拦 → FAIL | dev |
| R4 | `bash scripts/verify-2849.sh r4 > docs/evidence/2849/R4-identity-render.txt` | `docs/evidence/2849/R4-identity-render.txt` | exit 0 且含 `ITEMS=3` `ITEM_SITE_LABEL=卡丹萨 · 卡丹萨西铁营` `ITEM_MERCHANT_LABEL=卡丹萨` `ITEM_MERCHANT_ROLE=维修师傅` `ITEM_SITE_ROLE=网点管理员` `MERGED_ITEM=0` `CUSTOMER_ROLE=顾客身份` | PASS（7 项 token 全为期望值） | 副标题回退「员工身份」、两条身份合并、顾客被加职位 → FAIL | dev |
| R5 | `bash scripts/verify-2849.sh r5 > docs/evidence/2849/R5-badge-owner.txt` | `docs/evidence/2849/R5-badge-owner.txt` | exit 0 且含 `BADGE_CASES=6` `BADGE_MISMATCH=0` | PASS（2 项 token 全为期望值） | 商户技师显示「员工」、`site_admin` 并列「管理员 · 员工」 → FAIL | dev |
| R6 | `bash scripts/verify-2849.sh r6 > docs/evidence/2849/R6-doc-contract.txt` | `docs/evidence/2849/R6-doc-contract.txt` | exit 0 且含 `DOC_API_MERCHANT_TECH=1` `DOC_API_SITE_ROLE_TECH=0` `DOC_UI_SITE_DROPDOWN_TECH=0` `DOC_UI_BADGE_TECH=1` | PASS（4 项 token 全为期望值） | 文档仍写网点角色含技师 → FAIL | dev |
| R7 | `bash scripts/verify-2849.sh r7 > docs/evidence/2849/R7-visible-orgs.txt` | `docs/evidence/2849/R7-visible-orgs.txt` | exit 0 且含 `VIS_MERCHANT_TECH_ORGS=4` `VIS_MERCHANT_TECH_CROSS_MERCHANT=0` `VIS_SITE_TECH_ORGS=1` `VIS_SITE_STAFF_ORGS=1` `VIS_MERCHANT_ADMIN_ORGS=4` `VIS_CUSTOMER_ORGS=0` `TECH_BUSINESS_ROLE=site_member` `VIS_MISMATCH=0` | PASS（8 项 token 全为期望值） | 商户技师只返回 `[oid]`、集合含他商户 org、存量网点技师被扩到子树、`business_role` 被改成新值、`nil` IAM 客户端致降级 → FAIL | dev |
| R8 | `bash scripts/verify-2849.sh r8 > docs/evidence/2849/R8-invite-lifecycle.txt` | `docs/evidence/2849/R8-invite-lifecycle.txt` | exit 0 且含 `ACCEPT_INVITE_CODE_TECH_DENY=1` `ACCEPT_INVITATION_CODE_TECH_DENY=1` `ACCEPT_IAM_CALLBACK_TECH_DENY=1` `ACCEPT_TECH_NO_SITE_MEMBER=1` `ACCEPT_TECH_INVITE_PENDING=1` `ACCEPT_TECH_NO_IAM_BIND=1` `ACCEPT_MIXED_BOUND=1` `ACCEPT_MERCHANT_TECH_ALLOW=1` `ACCEPT_CALLBACK_FAULT_KEEPS_500=1` `R8_MISMATCH=0` | PASS（10 项 token 全为期望值） | 任一接受路径 2xx、技师邀请被置 `accepted`、写出 `site_members`、拒绝路径调了 IAM、商户级技师邀请被误拒、依赖故障被改成 400 → FAIL | dev |

### 7. Artifact Provenance

- 生成器：`scripts/verify-2849.sh`（`r1`–`r8`；首行 provenance；`FIX_REF` 可覆盖锚点，默认 `git log -1 --format=%H --grep='^fix(issue-2849)'`；go test / vitest 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁；`tmp/` 不作证据；每行只输出 `KEY=VALUE`，禁止输出包级汇总行）。`r7` 的组织树由脚本内 `httptest` 提供并注入 `services.SetIAMInternalURLForTesting`，不得连真实 IAM；`r3`/`r8` 的 IAM 依赖同样用 httptest mock（bind/role-template 计数），不得连真实 IAM。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2849/`）：
  - `docs/evidence/2849/R1-scope-predicate.txt`
  - `docs/evidence/2849/R2-permission-surface.txt`
  - `docs/evidence/2849/R3-write-path.txt`
  - `docs/evidence/2849/R4-identity-render.txt`
  - `docs/evidence/2849/R5-badge-owner.txt`
  - `docs/evidence/2849/R6-doc-contract.txt`
  - `docs/evidence/2849/R7-visible-orgs.txt`
  - `docs/evidence/2849/R8-invite-lifecycle.txt`
- 红样对照：`BASE_REF`（默认 `origin/develop` merge-base）用于 `git show <base>:backend/handlers/quote.go`、`git show <base>:backend/middleware/iam.go`、`git show <base>:backend/handlers/staff_invite.go` 与 `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`，断言基线「网点域技师放行、网点级技师邀请可直接接受、副标题只吃 `functional_roles`、商户技师可见范围只有 `[oid]`」= `BASE_SITE_TECH_ALLOWED=1`、`BASE_SITE_INVITE_ACCEPT_TECH_ALLOWED=1`、`BASE_SUBTITLE_FN_ONLY=1`、`BASE_MERCHANT_TECH_ORGS=1`，只作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2849 --summary-file tmp/pre-ready-2849-summary.md --changed-files tmp/pre-ready-2849-changed.txt --evidence-file docs/evidence/2849/evidence.json --report docs/evidence/2849/pre-ready-2849.json`（`--affected-cmd "cd backend && go test ./services ./handlers ./middleware -run '^Test(TechnicianScope2849|VisibleOrgIDs2849|TechnicianWritePath2849|TechnicianInviteAcceptance2849)' -count=1"`）。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go 定向单测（判定单点表驱动），非全量套件（`-run` 限定） |
| R2 | test | Go 定向 handler 请求级用例（报价 / 接管 / 受理 + 跨商户负例），非全量套件 |
| R3 | test | Go 定向 handler 请求级用例（6 拒绝入口 + 2 商户级正例，含 IAM mock 计数与 DB 无新增技师行断言），非全量套件 |
| R4 | render | `render(` + `@testing-library` 真实渲染 weapp 身份选择页，DOM 断言两条身份 label 与副标题 |
| R5 | test | 共享纯函数表驱动单测（徽标文案单一 owner） |
| R6 | static | 文档契约结构断言；不替代 R1–R8 |
| R7 | test | Go 定向单测（`GetVisibleOrgIDs` + httptest IAM 组织树，覆盖商户技师/存量网点技师/商户管理员/网点员工/顾客），非全量套件 |
| R8 | test | Go 定向 handler 请求级用例（三条接受路径 + 混合批次 + 商户级正例 + 回调故障 500 回归），非全量套件 |

### 9. 被翻转的既有断言（语义变更清单）

| 位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/member_role_iam_fail_2461_test.go:230,244`（`PUT /api/sites/:id/members/:user_id {role:repair_technician}`） | 放行并把 `repair_technician` 透传给 IAM | `400` + `40002` + 中文，且**不调用** IAM | 网点域不再存在技师（D4） |
| `backend/handlers/pending_role_change_2816_test.go:251,346,393`（`PUT /api/users/:id {role:repair_technician}`，fixture `seedUser2816` 归属为**网点 org**） | 放行（deferred/同步两支） | `400` + `40002`（网点归属拒绝）；商户根归属路径另有用例保持放行 | 该 fixture 的派生 org 是网点组织，写入即产生网点级技师 |
| `backend/handlers/iam_callback_2228_test.go:94,189`（站点级邀请 `SiteID` + `Role=repair_technician`） | 接受后绑定到网点组织；重试用例依赖「bind 依赖故障 → 500」 | **重夹具**：重试用例的邀请角色改为 `site_member`（保留 `failFirst → 500 → 重放 200` 语义，不删测）；另加一条「站点级技师邀请 → `400` + `40002` 且保持 pending、不写 `site_members`」负例 | 网点级技师邀请下线（D4/D7）；`500` 只保留给真实依赖故障 |
| `backend/handlers/staff_invite.go:440`（`POST /api/sites/:id/invites/send` 的 `Role` 原样落库） | 任意角色（含 `repair_technician`）均可创建网点级技师邀请 | `400` + `40002` + 中文「维修师傅为商户级角色，请由商户管理员创建」，且**不调用** IAM、不建 `staff_invites` 行 | 网点域技师邀请创建入口必须与成员创建同口径（D4/D7） |
| `backend/handlers/site_member_common.go:404-430`（`addMembersCore` 的 `normalizeRole(role)` 与 `SiteMember{Role/Roles}`） | 普通网点 `POST /api/sites/:id/members` 可写主角色或 `roles` 集合含 `repair_technician` | `400` + `40002`（主角色与集合两种形态都拒）；中转网点既有 `40001` 口径保持 | `hasSiteRole`（`repair.go:596-614`）按 `Roles` 集合判定 → 保留集合项等于保留网点级技师能力 |
| `backend/handlers/site_member_test.go:90-97`（`PUT /api/sites/:id/members/:uid {role:repair_technician}`） | `200`，且 `m.Role == "repair_technician"` | `400` + `40002`；该文件的多角色回读用例改为 `site_admin`（验证 `roles` 集合回读语义仍成立） | 与 D4/D7 一致；集合回读能力仍被覆盖，不是删除覆盖 |
| `backend/handlers/site_member_roles_jsonb_2475_test.go:207-229`（R4「多角色路径行为不变」含 `repair_technician`） | `200` 且 `roles` 保留 `repair_technician` | 多角色回读改用 `site_admin` 保持 R4 原意；技师集合拒绝由 R3 `SITE_ADD_MEMBER_ROLESET_TECH_DENY` / `SITE_ROLE_PUT_TECH_DENY` 覆盖 | jsonb 编码语义不变，变的只是「网点域可写哪些角色」 |
| `backend/handlers/member_role_change_pending_2815_test.go:292-310`（pending 多角色顺延，`roles=["site_member","repair_technician"]`） | `200`，顺延 2 条 | 技师集合拒绝（`400` + `40002`）；顺延语义改用 `roles=["site_member","site_admin"]` 保持 2 条断言 | 与 D4/D7 一致；pending 顺延逻辑未被削弱 |
| `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:246`（副标题只读 `functional_roles`） | `fn_roles` 为空 → 显示「员工身份」 | 副标题 = `role` ∪ `functional_roles` 经共享 formatter → 商户技师显示「维修师傅」 | 商户根 relation 的 `fn_roles` 可为空，`role` 才是权威职位 |
| `docs/spec/ui/ui.md:2790`（网点角色下拉过滤 `repair_technician`） | 网点角色下拉含「维修工程师」 | 网点角色下拉只含 `site_admin` / `site_member` | 与 D4 一致（文档口径收敛） |
| `docs/spec/api/api.md:7167`（`POST /api/users` 的 `role` 参数允许 `repair_technician`） | `role ∈ {site_member, site_admin, repair_technician}` | 网点域 `role` 只允许 `site_member` / `site_admin`；技师必须经 `user_type=repair_technician` | 消除「site_staff + 技师角色」这一网点级泄漏 |
| `backend/middleware/business_role_2687_test.go:46`（`N_REPAIR_TECH_ROOT`：`role=repair_technician`、`tid==oid` → `site_member`） | `site_member` | **保持**（同值，不翻转） | D6 锁定 `GetBusinessRole` 不动；R7 以 `TECH_BUSINESS_ROLE=site_member` 再断言一次，防止实现侧顺手把商户技师改成新角色值 |
| `backend/middleware/iam.go:686-687`（`GetVisibleOrgIDs` 对 `BusinessRoleSiteMember` 返回 `[orgID]`） | 所有 `site_member` 一律 `[orgID]` | `site_member` **默认仍为 `[orgID]`**；仅当 `services` 单点判定为「商户级技师」时返回商户子树（`getOrgDescendants`） | 可见范围按域扩展（R7）；网点员工/存量网点技师路径不变 |
| `backend/handlers/staff_invite_2405_test.go:78,94,157`（商户级技师邀请 `SiteID` 为 nil） | 接受后落 `merchant_members` + `technician_profiles` | **保持**（商户级合法） | D7 只拒网点域（`site_id != NULL`）；商户级技师是该单的正向目标 |
| `backend/handlers/staff_invite_role_2687_test.go:35,76`（`bindInvitee` 的 `SiteID: nil` 角色归一表，含 `repair_technician`） | `repair_technician` → IAM `repair_technician` | **保持**（商户级邀请的角色归一语义不变） | 该用例 fixture 明确 `SiteID nil`（商户级），不受 D7 网点域守卫影响 |
| `backend/handlers/user_role_assign_2375_test.go:167-185`（`PUT /api/users/:id {role:repair_technician}`，fixture `OrgID = tenantID` 且无 `sites` 行） | `200`，本地 `role` 更新 | **保持**（目标 org 非网点域 → 商户级技师改角色合法） | D7 谓词是「org 有 `sites` 行」而非「有 tenant_id」；此用例正是「商户根不被误拒」的回归保护 |
| `backend/handlers/user_staff_role_set_2482_test.go:136-150`（`mergeSiteMemberRoles` 纯函数含 `repair_technician`） | 合并/去重语义 | **保持** | 纯函数服务于存量行与 `roles` 集合；本单只改「网点域可否写入」，不改集合合并算法 |
| `backend/handlers/user_staff_roles_2703_test.go:72-82`、`backend/handlers/my_roles_1884_test.go:43-77`、`backend/handlers/user_roles_mirror_2647_test.go:65-70,156`（直接落库的存量 `site_members.role=repair_technician` 读路径） | 读路径展示技师角色 | **保持** | 存量网点级技师在 C2 落位前必须仍可读取/工作（与 R2 `LEGACY_SITE_TECH_ALLOW=1` 一致）；本单不清理存量数据 |
| `backend/handlers/iam_proxy.go:1300-1350`（`ensureSiteMember` 把 IAM `repair_technician` 映射为本地站点角色） | 同步时镜像 IAM 关系 | **保持**（D7 边界） | 该路径是 IAM 权威状态的本地镜像，不是用户发起写入；拦截会导致本地缓存与 IAM 不一致。存量收敛由 C2 落位单负责 |

### 10. Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §7167 的 `role` 参数仍列 `repair_technician`；§7112/§7368 关系角色映射未写「网点域禁止技师」 | §7167 改为 `site_member` / `site_admin`，并注明「技师为商户级：必须用 `user_type=repair_technician`（绑定商户根组织）」；在 §7177 相邻补一句「网点域写入 `repair_technician`（创建 / 网点成员新增 / 网点成员角色 / 加入申请 / 网点级邀请发送 / 网点级邀请接受）一律 `400` + `40002`；IAM `user.activated` 回调命中网点级技师邀请同样 `400` + `40002` 且邀请保持 pending」；§7112/§7368 补「`repair_technician` 只出现在商户根组织关系」 | 服务端写入契约必须可被调用方核对；不写进 spec，下一个网点入口会重复同一泄漏 |
| `docs/spec/ui/ui.md` | §2790 网点角色下拉过滤 `site_admin`/`site_member`/`repair_technician`；§697 徽标职位口径未覆盖「商户级技师 `fn_roles` 为空、职位取 `role`」 | §2790 删除 `repair_technician`（下拉只剩网点管理员 / 网点员工），并注明技师由「人员管理 → 创建成员 → 维修师傅」创建；§697 补「徽标职位 = `role` ∪ 网点角色 ∪ `fn_roles`，`site_admin` 隐含 `site_member`；商户级技师显示「维修师傅」」 | 用户可见契约：谁能在哪个入口创建技师、徽标如何表达当前身份 |

### 11. Out of Scope

- **不改任何存量数据**：`user_org_relations` / `site_members.roles` 的清理与落位不在本单（红线 + D3），由 beaconiam 落位单承载。
- **不改 beaconiam 代码/契约**：不加 `context_key`、不改唯一索引、不改 `BuildLoginContexts`（D2）。
- **不重设计身份模型总体**：`#2025`（一人一记录 + 组织上下文切换）保持 `status:holdon`。
- **不动 `functional_roles` 集合/回收语义**（#2505/#2507）。
- **不改 `repair_service.go` 的 `isRepairStaffRole` 白名单**（JWT 角色直判路径，本单不扩面）。
- **不改前端「切换身份」落盘与 Profile 菜单结构**（仅收敛徽标文案 owner）。
- **报障账号的端到端两条身份**：需落位迁移后才成立，属 §14 的落位单验收面。
- **不改 `iam_proxy.go` 的 `ensureSiteMember` 同步镜像**（D7 边界）：它是 IAM 权威状态的本地镜像，不属用户发起写入；存量网点级技师由 C2 落位单收敛。
- **不改中转网点成员入口的既有 `40001` 口径**（`transit_site_admin.go` 已拒技师，本单不重写其文案/错误码）。

### 12. Files（变更文件清单）

- `backend/services/technician_scope.go`
- `backend/services/technician_scope_test.go`
- `backend/handlers/quote.go`
- `backend/handlers/repair.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/site_member.go`
- `backend/handlers/site_member_common.go`
- `backend/handlers/member_invite_2114.go`
- `backend/handlers/staff_invite.go`
- `backend/handlers/iam_callback.go`
- `backend/handlers/technician_scope_2849_test.go`
- `backend/handlers/technician_invite_2849_test.go`
- `backend/handlers/member_role_iam_fail_2461_test.go`
- `backend/handlers/pending_role_change_2816_test.go`
- `backend/handlers/iam_callback_2228_test.go`
- `backend/handlers/site_member_test.go`
- `backend/handlers/site_member_roles_jsonb_2475_test.go`
- `backend/handlers/member_role_change_pending_2815_test.go`
- `backend/middleware/iam.go`
- `backend/middleware/visible_org_2849_test.go`
- `frontend-mobile/src/utils/identity.js`
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`
- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx`
- `frontend-mobile/scripts/page-smoke/identity-2849.test.js`
- `scripts/verify-2849.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2849/plan.md`
- `docs/evidence/2849/R1-scope-predicate.txt`
- `docs/evidence/2849/R2-permission-surface.txt`
- `docs/evidence/2849/R3-write-path.txt`
- `docs/evidence/2849/R4-identity-render.txt`
- `docs/evidence/2849/R5-badge-owner.txt`
- `docs/evidence/2849/R6-doc-contract.txt`
- `docs/evidence/2849/R7-visible-orgs.txt`
- `docs/evidence/2849/R8-invite-lifecycle.txt`
- `docs/evidence/2849/evidence.json`
- `docs/evidence/2849/pre-ready-2849.json`

### Workload

- Size: L
- Basis: 12 个后端实现文件（1 新增判定单点 + 1 middleware 可见范围 + 3 权限站点 + 6 写入/接受路径含新增 `site_member_common.go`/`staff_invite.go`/`iam_callback.go` + 1 handler 路由）、7 个后端用例文件（6 个既有用例翻转/重夹具 + 1 个新增接受侧用例）、4 个前端文件（含 2 个新增用例）、2 个核心文档、1 个验证脚本、8 条证据产物 + gate 报告
- Confidence: medium（写入/接受站点由 `grep -rn "SiteMember{"` + `grep repair_technician` 实测得出并已按 `backend/main.go` 核对端点；`PUT /api/users/:id` 的归属派生分支需实现时逐例核实；`GetVisibleOrgIDs` 的组织树需 httptest 注入、无 migration、无外部依赖）

### 14. 后续落位序列（下游，不在本单依赖内）

| 序号 | 仓库 | 范围 | 前置 |
|---|---|---|---|
| C2 | `HiJohns/beaconiam` | `user_org_relations` 存量落位：网点 relation 上的 `repair_technician` 迁到商户根 relation（已有关系则并入 `functional_roles`，遵守 `idx_user_org_unique_active` upsert）；只读扫描（`SELECT`）分类 + 幂等迁移 + 预生产回执 | **本单上线之后**（否则迁移先于权限面支持，技师会失去受理能力） |

C2 的 Issue 由本单 accept 时在 `HiJohns/beaconiam` 建单（`status:todo`），body 写明：依赖 `HiJohns/tuneloop#2849` 上线、迁移必须幂等、只读扫描先出分类清单、回执留 Issue。本单不写 `external:` 依赖，因为它们的方向相反（C2 依赖本单）。

*Model: DeepSeek V4.1 Flash 1017*



