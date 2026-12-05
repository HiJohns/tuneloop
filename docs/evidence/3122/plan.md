## Accepted Plan (Rev 2)

Issue: #3122 — [UX] 网点管理员「申请加入」应改「添加成员」并补齐完整员工信息（与商户创建表单一致）

Checks-Index: v1

> 来源：Issue 正文（现象/期望/代码位置）+ Owner 2026-12-05 决策评论（审批人=商户管理员、字段清单不含照片、登录名由网点管理员指定且全站唯一）。
> [Core Update Required]：本单改变已文档化的成员申请/审批契约，`docs/spec/ui/ui.md` §3.31、`docs/spec/api/api.md` 的 `POST /api/sites/:id/members/apply` 与 `POST /api/admin/invites/:id/approve` 条目、`docs/cases/organization.md` O-06 必须同单同步（见 `## Core Update`）。
> **Rev 2（plan_gap 补充，来源：Issue 评论 `## Escalation Packet — plan_gap`）**：① 把 3 个钉死旧 `identifier` 口径的既有前端测试补登进 `### Files` 与矩阵 R5；② 裁定 `scripts/verify-2934.sh` 不回改（`## Out of Scope`）；③ 明确 R5 的 token/fixture 口径（全字段入参测 8 键、空可选入参测省略），并新增 `APPLY_BUILDER_OPTIONAL_OMITTED`；④ 把 `docs/cases/cases.md`、`docs/cases/user-management.md` 的入口文案纳入 R7；⑤ 补记 escalation 所称后端提交在本仓不可见时 `/work` 的处理（见 `## Input Truth & Tool Preflight`）。Rev 2 只增补验收与登记，不修改 Rev 1 的任何目标语义。

## 背景与缺口（本轮实测，可复现）

1. 入口语义错位：`frontend-pc/src/pages/StaffManagement.jsx:769` 按钮为「申请加入」、`frontend-pc/src/components/SiteMemberApplyModal.jsx:75` 弹窗标题同文案；对网点管理员而言该操作的真实语义是「为网点添加成员」，不是「本人加入」。
2. 表单字段缺失：`SiteMemberApplyModal.jsx` 只有 `identifier / role / note`；`frontend-pc/src/utils/siteMemberEntry.js::buildSiteApplyPayload` 与 `frontend-pc/src/utils/siteMemberApply.js::buildSiteApplyPayload` 两个构建器都只产出 `{identifier, role(, note)}`。商户管理员创建员工表单（`StaffManagement.jsx:923-980`）有姓名/登录名/邮箱/手机号/职位/简介/密码模式。
3. 后端无法承载：`backend/handlers/member_invite_2114.go:129-133` 的请求体只有 `{identifier, role, note}`，`:170-182` 只把 `note` 写进 `staff_invites.request_note`；`backend/models/models.go:1140` 只有 `RequestNote string`。商户管理员审批时没有结构化字段可用于建号。
4. 审批不建号：`ApproveInvite`（`member_invite_2114.go:296` 起）只把 `pending_approval` 改成 `pending` 并发通知，不创建员工；与 Owner 2026-12-05「审批通过应直接创建员工」冲突。
5. 现成可复用的建号核心：`backend/handlers/site_member_common.go:195 addMembersCore` 已支持 `new_users`（`username/name/email/phone/role/password/auto_generate/force_password_change`，密码模式由 `newUserCreateReq` 判定），且 `:231` 对非商户/系统管理员返回 `40311 need_apply`。审批人（`merchant_admin`）本就落在放行分支——因此**不需要新写建号逻辑，也不需要重构 `CreateUser`**。

## 变更点（实现步骤）

### 1. 数据承载：`staff_invites.request_payload` + `result_user_id`

- `backend/models/models.go` 的 `StaffInvite` 增加：
  - `RequestPayload string \`gorm:"type:jsonb" json:"request_payload,omitempty"\``（结构化员工信息；沿用 `PendingOrder.Payload` 的 string+jsonb 形态）
  - `ResultUserID *string \`gorm:"type:uuid;index" json:"result_user_id,omitempty"\``（审批建号后的本地 `users.id`，便于列表/追溯）
- 新增 `models.StaffInviteRequestPayload`：`{name, username, email, phone, position, bio, role, note}`。**不含任何密码字段**（见 Decision Lock D2）。
- migration：`backend/database/migrations/20261205001_staff_invite_request_payload_3122.up.sql` / `.down.sql`，`ALTER TABLE staff_invites ADD COLUMN IF NOT EXISTS request_payload jsonb` + `result_user_id uuid`（down 反向 `DROP COLUMN IF EXISTS`，幂等）。
- `backend/database/db.go` 的 `defaultMigrationArtifacts` 登记 `{20261205001, "staff_invites", "request_payload"}` 与 `{20261205001, "staff_invites", "result_user_id"}`（#1986 教训：不登记则快照库漂移静默通过）。

### 2. 申请契约：`POST /api/sites/:id/members/apply`

`ApplySiteMembership` 请求体改为结构化字段（保留 `identifier` 字段以维持 `bindmsg` 的字段级类型报错，见既有 `bind_scoped_2883` 用例）：

```
{ name, username, email, phone, position, bio, role, note, identifier? }
```

校验顺序（每一步失败都显式 4xx，不静默丢弃字段）：

1. `hasSiteAccess`（既有）；
2. `ShouldBindJSON` → 40002（字段类型错误沿用 `bindmsg.MessageScoped("member_invite", err)`）；
3. 技师角色拒绝（#2849，`services.ContainsTechnicianRole`）→ 40002；**保持在必填校验之前**，否则 `technician_scope_2849` 的申请负例会改判成「缺姓名」；
4. `name` / `username` / `phone` 必填（trim 后为空 → 40002，逐字段文案：`请填写成员姓名` / `请填写登录名` / `请填写手机号`）；
5. `username` 无空白且 ≤255（`users.username` 为 `varchar(255)`），`email` 若填则含 `@`；`role ∈ {site_member, site_admin}`（其它 → 40002）；
6. 全站唯一预检（IAM 为最终权威，这里只为提前给 40900）：`users` 表**不加 tenant 过滤**查 `username` / `phone` / `email`（`deleted_at IS NULL`），命中 → 40900 并在 `data.conflicts` 回字段名；
7. 去重：同 `tenant_id + site_id` 且 `status IN ('pending_approval','pending')`，按 `username OR phone OR email` 命中 → 40900（沿用「该用户已有待处理的邀请申请」）；
8. 落库：`Kind="site_member"`、`Role=normalizeRole(role)`、`Status="pending_approval"`、`InviteeName=name`、`InviteeIdentifier=phone`、`RequestPayload=<json.Marshal(payload)>`、`RequestedBy`。
9. 通知正文改用姓名/登录名（仍走唯一出口 `inviteRoleLabel`，不得透出业务码）。

### 3. 审批契约：`POST /api/admin/invites/:id/approve`

- 请求体（可选）：`{ auto_generate, password, force_password_change }`；`password` 与 `auto_generate` 互斥（复用 `newUserCreateReq` 的既有校验）。
- 分支：
  - `request_payload` 为空（部署前遗留的旧申请）→ **保持旧行为**（`pending_approval → pending` 发邀请），响应 `{status:"pending"}`；这是存量数据兼容分支，不是新语义。
  - `request_payload` 非空 → **审批即建号**：
    1. 原子抢占：`UPDATE staff_invites SET status='approving', approved_by=?, approved_at=? WHERE id=? AND tenant_id=? AND status='pending_approval'`；`RowsAffected=0` → 40910「该申请已被处理」（并发双击/双节点窗口）；
    2. 载入 site（`site_id` 为空 → 40002），构造 `addMemberInput{NewUsers: []addMemberUser{{...payload, Role: inv.Role, Password/AutoGenerate/ForcePasswordChange}}}`，调用 **`addMembersCore`**（单一建号实现：IAM `CreateOrGetUser` + 本地 `users` + `site_members` + 角色模板 + 初始密码 + 绑定错误分类）；
    3. `addMembersCore` 返回 `*addMemberFail` → 原样透传其 status/body（`40001/40311/40902/…`），**并把申请回滚为 `pending_approval`**（清 `approved_*`），让商户管理员修正后重试；
    4. 成功：`status='accepted'`、`result_user_id`、`accepted_by/at`；响应 `{status:"accepted", user_id, initial_passwords, bind_errors?, role_errors?, deferred_roles?}`（初始密码仅此一次回显，不落库、不写日志）；
    5. `DirectlyAdded` 为空且无 `BindErrors` → 50000「创建员工失败：未产生成员记录」（不得当成成功）。

### 4. 建号核心补两个字段 + 角色镜像

`backend/handlers/site_member_common.go`：

- `addMemberUser` 增加 `Position string \`json:"position"\``、`Bio string \`json:"bio"\``；`new_users` 落本地 `models.User` 时写入（IAM 契约不变，`bio` 仅本地缓存列，与 #2073 一致）。
- 角色镜像修正：当前 `new_users` 的本地用户硬编码 `Role: "site_member"`，与 `site_members.role`（`nu.Role`）不一致（#2626 三写侧口径）。改为先算 `role := nu.Role || "site_member"`，再 `mirror := services.DeriveRoles(services.OrgLevelSite, services.ToIAMRole(role), []string{role})`，写 `Role/Roles`。

### 5. PC 前端

- `frontend-pc/src/components/SiteMemberApplyModal.jsx`：标题/提交按钮 →「添加成员」；顶部 `Alert` 文案改为「根据规定，您不能直接创建成员。请填写成员基本信息与角色，提交后由商户管理员审批。」；表单字段：姓名（必填）/ 登录名（必填，extra「仅用于登录，全站唯一」）/ 邮箱（选填）/ 手机号（必填）/ 职位 / 简介（`ReactQuill`，与创建员工表单一致）/ 角色（网点员工/网点管理员）/ 备注（选填）；**无照片字段**（Owner 决策）；成功文案保持「已提交申请，等待商户管理员审批」，40900 保持表单内持久提示。原「手机号或邮箱」单输入框（`name="identifier"`）拆分为独立 `phone` / `email` / `username` 字段。
- `frontend-pc/src/utils/siteMemberEntry.js` 与 `frontend-pc/src/utils/siteMemberApply.js`：两个 `buildSiteApplyPayload` 都产出全字段 `{name, username, email, phone, position, bio, role, note}`（值 `trim` 一次；`email/position/bio/note` 空串省略；`role` 缺省 `DEFAULT_APPLY_ROLE`），**不再产出 `identifier`**，也不再读取 `values.identifier`。`siteMemberApply.js` 的签名保留 `formMode` 只为兼容现有 4 个调用点，结构化后两条分支产出同一集合（`existing` 分支不再把 `username` 当标识符——用户名现在有独立字段）。
- `frontend-pc/src/components/SiteMemberManagement.jsx`：**4 处** `promptApply(buildSiteApplyPayload({...}))`（L217 `same_tenant===false` 分支、L236 `40311/40911` 响应分支、L301 `new` 分支响应、L318 `catch` 的 `isNeedApplyError` 分支）都必须补传 `name`（组件已有 `const [name, setName] = useState('')`），否则结构化 payload 缺姓名 → 后端 40002。
- `frontend-pc/tests/siteMemberEntry.test.mjs`（既有，#2934 R3）：现断言 `phonePayload.identifier === '13800000000'`、`deepEqual(withNote, {identifier, role, note})`、显式「契约没有姓名」`hasOwnProperty('name') === false`，与新契约相反 → 翻转为结构化断言（全字段 8 键 / 空可选省略 / 无 `identifier` / `name` 被 trim / `role` 缺省 `site_member`）。`resolveSiteMemberEntries` 的入口派生断言**保持不变**。
- `frontend-pc/tests/siteMemberApply-2939.test.mjs`（既有，#2939 R1）：4 处 `deepEqual(..., {identifier, role})` 与 `IDENT_*` token 翻转为结构化口径；`resolveHttpFailure` / `isNeedApplyError` / `NEED_APPLY_CODES` 部分**语义未变，逐字保持**（#2939 判定不变）。
- `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`（既有，#2939 R2）：`CATCH.indexOf("promptApply(buildSiteApplyPayload({ formMode, phone, email, username, role: selectedRole }))")` 这条**精确字符串**必然变化 → 断言改为「catch 内存在 `promptApply(buildSiteApplyPayload({` 调用，且其参数行包含 `name`」，同时保留守卫顺序（`isNeedApplyError` → `promptApply` → `userFacingErrorMessage`）、`WIRING_*` token 与「`40311 || 40911` 响应分支保留 2 处」不变。
- `frontend-pc/tests/siteMemberApply-3122.test.mjs`（新增）：全字段/空可选两组 fixture → 8 键 / 4 键；`identifier` 不存在；`trim`；默认角色。
- `frontend-pc/src/pages/StaffManagement.jsx`：按钮「申请加入」→「添加成员」；无归属网点时的 `Alert` 文案同步（「网点成员管理」「添加成员」）；`siteMemberEntry.js` / `siteMemberApply.js` 头部注释里作为**用户可见文案**出现的「申请加入」同步为「添加成员（原「申请加入」）」。
- `frontend-pc/src/pages/InviteManagement.jsx` + 新增 `frontend-pc/src/components/ApproveInviteModal.jsx`：`request_payload` 非空的申请改用弹窗（只读展示姓名/登录名/邮箱/手机号/职位/简介/角色/备注/提交网点/提交人/时间 + 复用 `PasswordSettingFields` 的密码模式，默认自动生成 + 首次登录强制改密，按钮「同意并创建」）；成功后用现有 `InitialPasswordModal` 一次性展示初始密码并刷新列表。`request_payload` 为空的旧行保留现有「同意」确认框。
- `frontend-pc/src/services/api.js`：`approve: (id, data) => api.post(...)`。

### 6. 证据与脚本

- 新增 `scripts/verify-3122.sh`（r1–r7，`source scripts/verify-lib.sh`，首行 provenance、末行 `verify_lib_finish 3122`；重命令经 `heavy-run.sh`）。r5 除新增 `siteMemberApply-3122.test.mjs` 外，同批 `node --test` 跑 3 个已翻转的既有用例（`siteMemberEntry` / `siteMemberApply-2939` / `siteMemberApplyWiring-2939`），并断言 `StaffManagement.jsx` 入口文案；r7 覆盖 5 份文档（含 `cases.md` / `user-management.md` 的入口文案）。
- 新增 `scripts/verify-3122-ui.mjs`：复用 `scripts/verify-2404.mjs` 的 esbuild + headless Chromium 方案，真实渲染 `SiteMemberApplyModal`（open）与 `ApproveInviteModal`（带 fixture payload），断言 DOM 文案/字段/预填，负例断言旧标题「申请加入」不出现、照片字段不出现。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.31（L4048 起） | 入口「申请加入」；字段「手机号或邮箱/角色/备注」，明写「无姓名」 | 改为入口「添加成员」+ 商户管理员审批提示；字段改为姓名/登录名/邮箱/手机号/职位/简介/角色/备注（无照片、无密码）；补审批弹窗（只读字段 + 密码模式）说明 | 文档当前把旧契约写成硬规则，不改会让实现者按「无姓名」执行，与本单目标冲突 |
| `docs/spec/ui/ui.md` L2768-2773 | 网点管理员入口写「申请加入」 | 同步为「添加成员」，并说明「审批通过即建号」 | 入口文案与 §3.31 必须一致 |
| `docs/spec/api/api.md` L566 | `POST /api/sites/:id/members/apply` 只收 `{identifier, role, note}` | 改为结构化字段契约 + 校验/40900 口径 | API 契约变更必须落在唯一权威文档 |
| `docs/spec/api/api.md` L569 / L7268 / L8854 | `POST /api/admin/invites/:id/approve`「同意 → 发邀请」 | 改为「有结构化申请 → 审批即建号（复用 `addMembersCore`）；无 `request_payload` 的存量申请 → 发邀请」 | 同上 |
| `docs/cases/organization.md` O-06（L306） | 「审批发邀请」为唯一路径 | 补「审批通过 = 直接创建员工（角色/密码模式），邀请仅保留给存量申请」 | O-06 是成员域权威用例口径，不同步会与 API 文档互相矛盾 |
| `docs/cases/cases.md` L1852 | 用例写「只见『网点成员管理』『申请加入』」 | 入口文案改为「添加成员」（能力描述不变） | 用例是验收脚本口径，入口改名后必须以新文案描述，否则验收描述与实际 UI 不符 |
| `docs/cases/user-management.md` L173 | 「只保留『网点成员管理』与『申请加入』」 | 同步为「添加成员」，并保留「不得显示创建员工/批量导入/邀请」的约束 | 同上；该文件是人员管理域用例的权威描述 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|------|------|----------|
| 申请/审批路由 | `backend/main.go:536`、`:566` | 方法与路径存在（`POST /api/admin/invites/:id/approve`、`POST /api/sites/:id/members/apply`） |
| 建号核心 | `backend/handlers/site_member_common.go:195 addMembersCore`、`:115 newUserCreateReq` | 支持 `new_users` 的密码模式与 `40311` 门控；`merchant_admin` 命中放行分支 |
| 邀请模型 | `backend/models/models.go:1120-1146 StaffInvite` | 现有列不含 payload/结果用户 |
| 迁移工件断言 | `backend/database/db.go:430-455`、`defaultMigrationArtifacts` | 新增列必须登记，否则启动校验不覆盖 |
| PC 表单现状 | `SiteMemberApplyModal.jsx`、`siteMemberEntry.js`、`siteMemberApply.js`、`StaffManagement.jsx:769,923-980` | 三处 builder/入口与商户创建表单的差异已逐项列出 |
| 既有前端用例（钉死旧口径） | `frontend-pc/tests/siteMemberEntry.test.mjs`、`frontend-pc/tests/siteMemberApply-2939.test.mjs`、`frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs` | 逐行核对：`identifier` 断言 3 处、`IDENT_*` token 4 个、`promptApply(...)` 精确字符串 1 处 + `hasOwnProperty('name') === false` 1 处 → 全部必须同批翻转（见 D6 / §5） |
| 历史证据 runner | `scripts/verify-2934.sh` | r3 消费 `siteMemberEntry.test.mjs` 的 `APPLY_IDENTIFIER_PHONE` / `APPLY_ROLE_DEFAULT` / `APPLY_NOTE_OMITTED`；r4 断言页面含「申请加入」与「『网点成员管理』『申请加入』暂不可用」。入口改名 + builder 翻转后两者必然变红 → 本单**不回改**（见 `## Out of Scope`） |
| 存量后端提交（escalation 声称） | `git cat-file -e ea17c66dd`、`git branch --list '*3122*'` | 本轮在本仓**不可见**（无该对象、无 `issue-3122` 分支）；`/work` 必须先核验，缺失则按 §1–§4 重新实现（幂等），不得假定后端已完成 |
| UI/API 口径 | `docs/spec/ui/ui.md` §3.31、`docs/spec/api/api.md` L566/569/7268/8854、`docs/cases/organization.md` O-06、`docs/cases/cases.md` L1852、`docs/cases/user-management.md` L173 | 均描述旧「申请→发邀请」口径或旧入口文案，需同单更新 |

**差异核对与损坏输入拒绝**

- `request_payload` 必须是**本次申请字段的完整快照**：缺失 `name` / `username` / `phone` 任一 → 40002，不得落库半成品。
- 全站唯一以 IAM 为最终权威；本地预检只用于提前 40900。若审批阶段 IAM 返回 `UsernameConflictError`（映射为 `40902`），按 `addMembersCore` 既有语义透出，**不得**回退成「发邀请」冒充成功。
- `addMemberFail` 必须原样透传（`40311 / 40902 / 40001`），并回滚 `approving` 抢占；禁止吞错后返回 20000。
- 审批并发：`pending_approval → approving` 必须走条件 UPDATE；`RowsAffected=0` 一律 40910，禁止第二次调用再建一个账号。
- 存量 `staff_invites`（`request_payload IS NULL/''`）必须走旧邀请分支；将其并入建号分支会让部署前已提交的申请丢失。
- **旧断言翻转是硬前置**：3 个既有前端用例若保持旧 `identifier` 口径，`node --test` 直接红，且审计按「旧断言固化」判 REJECT；翻转后 `isNeedApplyError` / `resolveHttpFailure` / `resolveSiteMemberEntries` 相关断言必须逐字保留（#2939 / #2934 语义未变）。
- **`verify-2934.sh` 不回改**：它是 #2934 的历史证据 runner（Issue 已 done、证据已入库），其 r3（`APPLY_IDENTIFIER_PHONE` 等）与 r4（入口文案）依赖本单必然改动的 token 与文案。在本单内改它的断言等于改另一个 Issue 的验收规则（审计 Step 6.5 §2 禁止），故列入 `## Out of Scope`；如需复跑，另立 Issue 刷新。
- **后端提交核验**：escalation 声称的 `ea17c66dd`（分支 `issue-3122`）在本仓 `git cat-file -e` / `git branch --list` 均不可见。`/work` 开始时必须先核验：存在则在其上继续 R5–R7；不存在则按本计划 §1–§4 重新实现（步骤幂等），并在 Work Summary 写明核验结果。

**Tool preflight（盲区）**

- 盲区 1：`plan-lint` 只校验 token 文本，不校验业务语义；R1–R3 的红绿必须由 Go 用例（含负例）承担。
- 盲区 2：`frontend-pc` 没有 jsdom / `@testing-library` 运行时（`src/components/ImportResultModal.test.jsx` 引用了不存在的依赖，属不可运行死测试）；UI 证据改用 `scripts/verify-2404.mjs` 的 esbuild + headless Chromium 方案（真实 DOM 渲染）。Chromium 缺失时脚本必须 **fail**（不得 SKIP 充 PASS）。
- 盲区 3：`ReactQuill` 依赖浏览器 `document`，Node 侧不可导入；渲染探针只 bundle 组件、不 mock quill（Chromium 里正常执行）。
- 盲区 4：`api-endpoint-check.sh` 只认 `backend/main.go` 注册；本单不新增路由，只改请求体/语义，端点表口径以 `docs/spec/api/api.md` 为准。
- 盲区 5：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG enhancement` 与 `WARN:CHECK_CAP dropped=...`（见 Decision Lock D8），未选中模块按 `SKIP:CHECK_NOT_SELECTED` 处理。
- 盲区 6：合同 token 只接受整数（`NAME=[0-9]+`）。字符串期望（标题「添加成员」、角色 `site_admin`、状态 `accepted`）由 runner 断言字面量后压缩为 `*_OK=1` 标志，token 不承载字符串。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 申请契约（结构化字段 + 必填/唯一/去重负例 + payload 无密码） | `backend/handlers/member_invite_2114.go`、`backend/models/models.go` | `bash scripts/verify-3122.sh r1` | 修后干净工作树 + 测试库可连 | Backend | 建单 20100 且 `request_payload` 的 name/username/position/role 与入参一致；缺 name/username/phone、非法 role 均 40002；登录名全站冲突与同网点待处理重复均 40900；payload 不含任何密码键 | R1（`docs/evidence/3122/R1-apply-contract.txt`） |
| R2 审批即建号（初始密码、状态、并发、失败回滚、存量兼容） | `backend/handlers/member_invite_2114.go` | `bash scripts/verify-3122.sh r2` | 修后 + R1 已产出的申请行 | Backend | 审批 20000 且新建 `users`+`site_members`、状态 `accepted`、结果用户非空、初始密码 12 位；二次审批 40910；建号失败回滚为待审批；未选密码模式 40002；`request_payload` 为空仍发邀请 | R2（`docs/evidence/3122/R2-approve-create.txt`） |
| R3 新成员角色镜像（`users.role/roles` 与 `site_members.role` 一致） | `backend/handlers/site_member_common.go` | `bash scripts/verify-3122.sh r3` | 修后 | Backend | 申请网点管理员 → `users.role` 与 `site_members.role` 均为 `site_admin`；未指定角色默认 `site_member` | R3（`docs/evidence/3122/R3-role-mirror.txt`） |
| R4 迁移与启动工件断言 | `backend/database/migrations/20261205001_staff_invite_request_payload_3122.up.sql`、`backend/database/migrations/20261205001_staff_invite_request_payload_3122.down.sql`、`backend/database/db.go` | `bash scripts/verify-3122.sh r4` | 修后 | Backend | up/down 存在且各增/删 2 列；`defaultMigrationArtifacts` 登记 2 条（`request_payload`、`result_user_id`） | R4（`docs/evidence/3122/R4-migration.txt`） |
| R5 前端请求体构建与入口文案（含 3 个既有用例翻转） | `frontend-pc/src/utils/siteMemberEntry.js`、`frontend-pc/src/utils/siteMemberApply.js`、`frontend-pc/src/components/SiteMemberManagement.jsx`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/tests/siteMemberApply-3122.test.mjs`、`frontend-pc/tests/siteMemberEntry.test.mjs`、`frontend-pc/tests/siteMemberApply-2939.test.mjs`、`frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs` | `bash scripts/verify-3122.sh r5` | 修后 + `frontend-pc` 依赖已安装 | PC | 全字段入参产出 8 个结构化键、空可选入参省略为 4 键、无 `identifier`、值被 `trim`、默认角色 `site_member`；入口文案为「添加成员」且旧文案 0 处；`node --test` 同时跑通新增用例与 3 个已翻转的既有用例 | R5（`docs/evidence/3122/R5-builder-entry.txt`） |
| R6 弹窗真实渲染（标题/字段/提示/审批预填） | `frontend-pc/src/components/SiteMemberApplyModal.jsx`、`frontend-pc/src/components/ApproveInviteModal.jsx` | `bash scripts/verify-3122.sh r6` | 修后 + headless Chromium 可用 | PC（浏览器） | Chromium 渲染出标题「添加成员」、8 个字段标签、审批提示；旧标题「申请加入」与照片字段均不出现；审批弹窗预填申请字段且密码模式 2 项、按钮「同意并创建」 | R6（`docs/evidence/3122/R6-ui-render.txt`） |
| R7 文档口径同步 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/organization.md`、`docs/cases/cases.md`、`docs/cases/user-management.md` | `bash scripts/verify-3122.sh r7` | 修后 | 文档 | ui.md 出现「添加成员」与完整字段表；api.md 申请/审批条目改为结构化 + 建号；O-06 写明审批即建号；cases.md / user-management.md 的入口文案为「添加成员」；不得残留「只发邀请」旧口径 | R7（`docs/evidence/3122/R7-docs.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | tenant+org+site 种子；申请体 `{name:张三, username:zhangsan3122, phone:13800003122, email:z@example.com, position:店员, bio:<p>x</p>, role:site_admin}`；负例：缺 name / 缺 username / 缺 phone / role=repair_technician / 预置同名 users 行 / 预置同 site 待处理申请 | `ApplySiteMembership`（`POST /api/sites/:id/members/apply`） | `docs/evidence/3122/R1-apply-contract.txt`（逐行 `NAME=VALUE`） |
| R2 | 由 R1 fixture 产出的 `pending_approval` 行；审批体 `{auto_generate:true, force_password_change:true}` / `{password:"Abcd1234Wxyz"}` / `{}`；IAM 失败注入（假服务器返回 500）；并发：先置 `status='approving'` 再审批；存量：`request_payload=''` | `ApproveInvite`（`POST /api/admin/invites/:id/approve`） | `docs/evidence/3122/R2-approve-create.txt` |
| R3 | `addMembersCore` 直调 fixture：`new_users=[{username,name,role:site_admin}]` 与 `role` 省略两态 | `addMembersCore`（`POST /api/sites/:id/members` 的 `new_users` 分支） | `docs/evidence/3122/R3-role-mirror.txt` |
| R4 | `git ls-files` 的 migration 对 + `db.go` 文本 | `grep` + 工件登记断言 | `docs/evidence/3122/R4-migration.txt` |
| R5 | 用例 A（全字段）：`{name:' 张三 ', username:' zhangsan ', phone:' 13800003122 ', email:' z@example.com ', position:'店员', bio:'<p>x</p>', role:'site_admin', note:' 补人 '}` → 期望 8 键且值已 trim；用例 B（空可选）：`{name:'张三', username:'zhangsan', phone:'13800003122', position:'', bio:'', role:'', note:'  '}` → 期望 4 键（`name/username/phone/role`）且 `APPLY_BUILDER_OPTIONAL_OMITTED=1`；用例 C（无 `identifier`）：两者 `hasOwnProperty('identifier') === false`；`StaffManagement.jsx` 源文本；3 个既有用例翻转后与新增用例同批 `node --test` 全绿 | `node --test frontend-pc/tests/siteMemberApply-3122.test.mjs frontend-pc/tests/siteMemberEntry.test.mjs frontend-pc/tests/siteMemberApply-2939.test.mjs frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs` + 源码断言 | `docs/evidence/3122/R5-builder-entry.txt` |
| R6 | `SiteMemberApplyModal({open:true, siteId, siteName:'海淀门店'})`；`ApproveInviteModal({open:true, invite:{request_payload:{...}}})` | esbuild bundle + headless Chromium（`scripts/verify-3122-ui.mjs`） | `docs/evidence/3122/R6-ui-render.txt` |
| R7 | 五份文档的现状文本（ui.md §3.31 + L2768-2773、api.md L566/569/7268/8854、organization.md O-06、cases.md L1852、user-management.md L173） | `grep -n` 契约断言 | `docs/evidence/3122/R7-docs.txt` |

### Assertions

- headers: 每个产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`。
- row count: R1 = 12 个整数 token；R2 = 10；R3 = 3；R4 = 5；R5 = 7；R6 = 8；R7 = 7（逐行 `NAME=VALUE`，值取合同「期望值」列）。
- ID set: `APPLY_CREATE_CODE`、`APPLY_PAYLOAD_NAME_OK`、`APPLY_PAYLOAD_USERNAME_OK`、`APPLY_PAYLOAD_POSITION_OK`、`APPLY_PAYLOAD_ROLE_OK`、`APPLY_PAYLOAD_HAS_PASSWORD`、`APPLY_MISSING_NAME`、`APPLY_MISSING_USERNAME`、`APPLY_MISSING_PHONE`、`APPLY_BAD_ROLE`、`APPLY_DUP_GLOBAL`、`APPLY_DUP_PENDING`、`APPROVE_CREATE_CODE`、`APPROVE_STATUS_OK`、`APPROVE_RESULT_USER_ID_OK`、`APPROVE_INITIAL_PASSWORD_LEN`、`APPROVE_SITE_MEMBER_ROLE_OK`、`APPROVE_MANUAL_PASSWORD`、`APPROVE_NO_PASSWORD`、`APPROVE_SECOND_APPROVE`、`APPROVE_FAIL_KEEPS_PENDING`、`APPROVE_LEGACY_STATUS_OK`、`ROLE_MIRROR_PRIMARY_OK`、`ROLE_MIRROR_SITE_MEMBER_OK`、`ROLE_MIRROR_DEFAULT_OK`、`MIG_UP_EXISTS`、`MIG_DOWN_EXISTS`、`MIG_UP_ADD_COLUMNS`、`MIG_DOWN_DROP_COLUMNS`、`MIG_ARTIFACT_REGISTERED`、`APPLY_BUILDER_FIELDS`、`APPLY_BUILDER_OPTIONAL_OMITTED`、`APPLY_BUILDER_IDENTIFIER`、`APPLY_BUILDER_TRIM`、`APPLY_BUILDER_DEFAULT_ROLE_OK`、`STAFF_ENTRY_ADD_MEMBER_LABEL`、`STAFF_ENTRY_OLD_LABEL`、`UI_APPLY_TITLE_OK`、`UI_APPLY_OLD_TITLE`、`UI_APPLY_FIELD_LABELS`、`UI_APPLY_PHOTO_LABEL`、`UI_APPLY_HINT`、`UI_APPROVE_PREFILL`、`UI_APPROVE_PASSWORD_MODES`、`UI_APPROVE_OK_TEXT_OK`、`DOC_UI_SECTION`、`DOC_API_APPLY_BODY`、`DOC_API_APPROVE_CREATE`、`DOC_CASES_O06`、`DOC_CASES_ENTRY_LABEL`、`DOC_USER_MGMT_ENTRY_LABEL`、`DOC_LEGACY_APPLY_SAYS_INVITE`。
- language: `.go`/`.jsx` 注释与常量英文；用户可见文案中文（与既有页面一致）。
- derived values: `APPROVE_INITIAL_PASSWORD_LEN = len(initial_passwords[0].password)`；`APPLY_BUILDER_FIELDS = len(Object.keys(payload))`（全字段入参）；`APPLY_BUILDER_OPTIONAL_OMITTED = 空可选入参 payload 恰为 {name,username,phone,role} 时 1`；`MIG_ARTIFACT_REGISTERED = 登记条数`。
- provenance: `# commit=` 取本单 `fix(issue-3122)` 提交；`dirty=false`。
- negative（必须出现的「不该发生」证据）：
  - 缺姓名 / 缺登录名 / 缺手机号 / 非法角色四种申请都必须被判 40002，而不是落库成功；
  - `APPLY_PAYLOAD_HAS_PASSWORD=0`——证明密码未落 `request_payload`；
  - `APPROVE_SECOND_APPROVE=40910`——证明并发窗口被抢占而非重复建号；
  - `APPROVE_FAIL_KEEPS_PENDING=1`——证明建号失败不会把申请留在 `approving` / 直接判 `accepted`；
  - `APPROVE_NO_PASSWORD=40002`——证明未选密码模式不会被静默降级为邀请；
  - `ROLE_MIRROR_PRIMARY_OK=1`——证明不再硬编码 `site_member`；
  - `UI_APPLY_OLD_TITLE=0`、`UI_APPLY_PHOTO_LABEL=0`——证明旧文案/照片字段未回归；
  - `APPLY_BUILDER_OPTIONAL_OMITTED=1`——证明空可选字段被省略（不是把空串保留成 8 键）；
  - `DOC_CASES_ENTRY_LABEL=1`、`DOC_USER_MGMT_ENTRY_LABEL=1`——证明用例文档入口文案已同步为「添加成员」；
  - `DOC_LEGACY_APPLY_SAYS_INVITE=0`——证明文档未残留旧口径。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3122.sh r1` | `docs/evidence/3122/R1-apply-contract.txt` | exit 0 + token 值相等（`verify_lib_finish` 对账） | `APPLY_CREATE_CODE=20100`、`APPLY_PAYLOAD_NAME_OK=1`、`APPLY_PAYLOAD_USERNAME_OK=1`、`APPLY_PAYLOAD_POSITION_OK=1`、`APPLY_PAYLOAD_ROLE_OK=1`、`APPLY_PAYLOAD_HAS_PASSWORD=0`、`APPLY_MISSING_NAME=40002`、`APPLY_MISSING_USERNAME=40002`、`APPLY_MISSING_PHONE=40002`、`APPLY_BAD_ROLE=40002`、`APPLY_DUP_GLOBAL=40900`、`APPLY_DUP_PENDING=40900` | 去掉姓名必填校验 → 缺姓名的申请返回 20100（非 40002）→ 本行 FAIL | dev |
| R2 | `bash scripts/verify-3122.sh r2` | `docs/evidence/3122/R2-approve-create.txt` | exit 0 + token 值相等 | `APPROVE_CREATE_CODE=20000`、`APPROVE_STATUS_OK=1`、`APPROVE_RESULT_USER_ID_OK=1`、`APPROVE_INITIAL_PASSWORD_LEN=12`、`APPROVE_SITE_MEMBER_ROLE_OK=1`、`APPROVE_MANUAL_PASSWORD=1`、`APPROVE_NO_PASSWORD=40002`、`APPROVE_SECOND_APPROVE=40910`、`APPROVE_FAIL_KEEPS_PENDING=1`、`APPROVE_LEGACY_STATUS_OK=1` | 审批不写状态 → 申请仍为待审批 → 本行 FAIL；IAM 失败不回滚 → 申请卡在抢占态 → 本行 FAIL | dev |
| R3 | `bash scripts/verify-3122.sh r3` | `docs/evidence/3122/R3-role-mirror.txt` | exit 0 + token 值相等 | `ROLE_MIRROR_PRIMARY_OK=1`、`ROLE_MIRROR_SITE_MEMBER_OK=1`、`ROLE_MIRROR_DEFAULT_OK=1` | 回退硬编码本地角色 `site_member` → 申请人角色与成员行不一致 → 本行 FAIL | dev |
| R4 | `bash scripts/verify-3122.sh r4` | `docs/evidence/3122/R4-migration.txt` | exit 0 + token 值相等 | `MIG_UP_EXISTS=1`、`MIG_DOWN_EXISTS=1`、`MIG_UP_ADD_COLUMNS=2`、`MIG_DOWN_DROP_COLUMNS=2`、`MIG_ARTIFACT_REGISTERED=2` | 删掉 db.go 中 1 条工件登记 → 登记数变为 1 → 本行 FAIL | dev |
| R5 | `bash scripts/verify-3122.sh r5` | `docs/evidence/3122/R5-builder-entry.txt` | exit 0 + token 值相等 | `APPLY_BUILDER_FIELDS=8`、`APPLY_BUILDER_OPTIONAL_OMITTED=1`、`APPLY_BUILDER_IDENTIFIER=0`、`APPLY_BUILDER_TRIM=1`、`APPLY_BUILDER_DEFAULT_ROLE_OK=1`、`STAFF_ENTRY_ADD_MEMBER_LABEL=1`、`STAFF_ENTRY_OLD_LABEL=0` | builder 回退到只产 `identifier`+`role` → 字段数 2 且 identifier 计数 1 → 本行 FAIL；空可选入参仍产出 8 键 → 省略断言失败 → 本行 FAIL；3 个既有用例未翻转 → `node --test` 红 → 本行 FAIL | dev |
| R6 | `bash scripts/verify-3122.sh r6` | `docs/evidence/3122/R6-ui-render.txt` | exit 0 + token 值相等 | `UI_APPLY_TITLE_OK=1`、`UI_APPLY_OLD_TITLE=0`、`UI_APPLY_FIELD_LABELS=8`、`UI_APPLY_PHOTO_LABEL=0`、`UI_APPLY_HINT=1`、`UI_APPROVE_PREFILL=1`、`UI_APPROVE_PASSWORD_MODES=2`、`UI_APPROVE_OK_TEXT_OK=1` | 标题回退为「申请加入」→ 旧标题计数 1 且标题断言失败 → 本行 FAIL；加回照片字段 → 照片标签计数 1 → 本行 FAIL | dev |
| R7 | `bash scripts/verify-3122.sh r7` | `docs/evidence/3122/R7-docs.txt` | exit 0 + token 值相等 | `DOC_UI_SECTION=1`、`DOC_API_APPLY_BODY=1`、`DOC_API_APPROVE_CREATE=1`、`DOC_CASES_O06=1`、`DOC_CASES_ENTRY_LABEL=1`、`DOC_USER_MGMT_ENTRY_LABEL=1`、`DOC_LEGACY_APPLY_SAYS_INVITE=0` | api.md 审批条目回退为「同意 → 发邀请」→ 建号口径断言失败 → 本行 FAIL；`cases.md` / `user-management.md` 未同步入口文案 → 对应 token 断言失败 → 本行 FAIL | architect |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | Go handler 集成用例（真实 gin 路由 + 测试库 + IAM 假服务器），含 40002/40900 负例 |
| R2 | render | Go handler 集成用例（真实路由 + 测试库 + IAM 假服务器），含并发/失败回滚/存量分支 |
| R3 | render | Go 集成用例直调 `addMembersCore`，断言 `users` 与 `site_members` 两侧角色 |
| R4 | static | 迁移文件与 `db.go` 工件登记的静态断言（无 UI 行为） |
| R5 | static | `node --test` 纯函数断言 + 入口文案源码断言（无 UI 行为） |
| R6 | render | headless Chromium 真实 DOM 渲染（esbuild bundle 后断言节点文本） |
| R7 | static | 文档契约 grep 断言（无 UI 行为） |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 审批即建号 | Owner（2026-12-05 评论「审批通过应直接创建员工」） | 建号复用 `addMembersCore`，不新增第二套建号实现、不重构 `CreateUser`；存量 `request_payload` 为空的申请保留旧邀请分支 | 已锁定；若 Owner 改为「仅发邀请」，R1/R4/R5/R6/R7 仍成立，R2 需回 Architect 重写 |
| D2 密码不随申请传输 | Architect | IAM `CreateUser` 需要明文，bcrypt 不可逆（Owner 评论中的「bcrypt 存储」不可实现）；可逆存储用户密码属安全反模式。故申请表不含密码字段，审批时由商户管理员用 `PasswordSettingFields` 设置（默认自动生成 + 首次登录强制改密），初始密码仅一次性回显 | 已锁定。若 Owner 坚持申请表填密码，必须先批准「服务端可逆加密存储」方案（`services.EncryptSecret`）并单列 Issue |
| D3 全站唯一判定 | Architect | 以 IAM 为最终权威；apply 阶段对本地 `users` 做**不带 tenant 过滤**的预检以提前 40900，审批阶段由 IAM 把冲突映射为 40902 | 已锁定 |
| D4 角色枚举 | Architect | 申请只允许 `site_member` / `site_admin`（技师是商户级，#2849 已在更早分支拦截） | 已锁定 |
| D5 存量申请兼容 | Architect | `staff_invites.request_payload IS NULL/''` 的 `pending_approval` 行继续走「发邀请」，避免线上在途申请丢失；新申请一律建号 | 已锁定 |
| D6 旧断言翻转清单 | Architect | 语义变更必须同批翻转（后端）：`backend/handlers/member_invite_2114_test.go`（2 处申请体补全字段）、`backend/handlers/bind_migration_2879_test.go:322`（空 body 的 `wantMsg` 由「请填写被邀请人的手机号或邮箱」改为「请填写成员姓名」）、`backend/handlers/invite_role_label_3061_test.go:305`（申请体补全字段）。`bind_scoped_2883_test.go` 的 `{"identifier":123}` 字段类型报错**保持**（请求结构仍保留 `identifier` 字段）。（前端）`frontend-pc/tests/siteMemberEntry.test.mjs`（`identifier` / 「契约没有姓名」→ 结构化 8/4 键）、`frontend-pc/tests/siteMemberApply-2939.test.mjs`（4 处 `deepEqual({identifier, role})` + `IDENT_*` → 结构化；`isNeedApplyError` 部分保持）、`frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`（精确 `promptApply(...)` 字符串 → 允许/要求 `name`，守卫顺序与 `40911` 分支计数保持） | 未按清单翻转 → 审计 Step 6 按「旧断言固化」REJECT；保持 `bind_scoped_2883_test.go` 与 #2939 判定断言不动 |
| D7 UI 证据形态 | Architect | 弹窗/审批 UI 用 headless Chromium 真实渲染（`scripts/verify-3122-ui.mjs`）；`StaffManagement.jsx` 入口文案因页面依赖路由/权限/接口无法组件级渲染，改由 R5 的源码断言覆盖，并在 `## Out of Scope` 说明真实入口留给预生产回评 | 已锁定；Chromium 不可用时 R6 必须 FAIL，不得 SKIP 充 PASS |
| D8 检查模块告警登记 | Architect | `select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG enhancement` 与 `WARN:CHECK_CAP dropped=enum-validation.md,diag-feasibility.md,fn-contract-check.md,db-migration-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`；未选中模块按 `SKIP:CHECK_NOT_SELECTED` 处理，已选中模块为 `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag` | 已登记，不静默忽略 |
| D9 交付粒度 | Architect | 申请表单与审批建号是同一用户流程的两半：只做表单会让「已收集字段无人消费」，只做审批会让旧表单无结构化输入。故按单 Issue 交付（文件数超过 5 个启发式）；若 Owner 要求拆分，切分边界 = 后端契约/存储/建号（R1–R4）与前端表单/审批 UI（R5–R6），拓扑序前者为 foundation | 已锁定（非交互 /analyze 运行，Owner 未答复拆分问题，按可交付整体推进） |
| D10 合同 token 只承载整数 | Architect | 字符串期望（标题/角色/状态）由 runner 断言字面量后压缩成 `*_OK=1`；`contract-tokens.sh` 只认 `NAME=[0-9]+` | 已锁定；若改用字符串 token，`contract-tokens --lint-plan` 会判 NO_TOKENS |
| D11 只改用户可见文案，不改内部符号 | Architect | 用户可见文案统一为「添加成员」；导出符号 `canApplyJoin`、`buildSiteApplyPayload`、`DEFAULT_APPLY_ROLE`、`isNeedApplyError`、`NEED_APPLY_CODES` 及其 token 名**不改名**（改名会扩散到 4 个调用点、3 个既有用例与 #2939 判定面，属无关重构）。注释里作为文案的「申请加入」改为「添加成员（原「申请加入」）」 | 已锁定；若要求连符号一起改名，需另立 Issue（跨多文件 + 影响 #2934/#2939 证据面） |
| D12 `verify-2934.sh` 不回改 | Architect | `scripts/verify-2934.sh` 是 #2934 的历史证据 runner（Issue 已 `done`、证据已入库）。其 r3 消费 `utils` 用例的 `APPLY_IDENTIFIER_PHONE` / `APPLY_ROLE_DEFAULT` / `APPLY_NOTE_OMITTED`，r4 断言页面含「申请加入」文案；本单改名 + payload 翻转后二者必然变红。在本单内改它等于修改另一个 Issue 的验收规则（审计 Step 6.5 §2 禁止） | 已锁定（选 plan_gap 选项 b）；如需复跑，另立 Issue 刷新该 runner 的 r3/r4 断言 |

## Out of Scope

- 照片/头像字段：Owner 2026-12-05 决策「不要照片（照片仅维修师需要）」，本单不加；`PhotoUploader` 与 `user/id-photo` 媒体管线不动。
- 技师（`repair_technician`）申请：仍由商户级创建路径承担（#2849），申请表单不提供该角色。
- 申请表内的密码输入：见 D2（申请表不收集密码明文）。
- `SiteMemberManagement` 的成员直加（P1 `user_ids`）与跨租户 `40311` 分支：语义不变，仅补传 `name`。
- `frontend-pc` 引入 jsdom / `@testing-library` 运行时：属独立测试基建扩面，本单用 Chromium 渲染探针替代。
- `StaffManagement.jsx` 真实入口的浏览器走查：页面依赖 `/users/me`、权限与多个接口，组件级渲染不可行；由 R5 源码断言 + 预生产回评覆盖（回评动作属部署侧待办，审计收口时按需登记）。
- 其余网点级邀请入口（`POST /api/sites/:id/invites/send`）与 `InviteToMerchant` 的请求体：本单不改。
- **`scripts/verify-2934.sh` 不回改（plan_gap 选项 b）**：#2934 的历史证据 runner（Issue 已 `done`、证据已入库）。其 r3 依赖 `frontend-pc/tests/siteMemberEntry.test.mjs` 的 `APPLY_IDENTIFIER_PHONE` / `APPLY_ROLE_DEFAULT` / `APPLY_NOTE_OMITTED`，r4 断言页面含「申请加入」/「『网点成员管理』『申请加入』暂不可用」。本单改名 + 结构化 payload 后二者必然变红；在本单内改它断言＝修改另一个 Issue 的验收规则（审计 Step 6.5 §2）。如需复跑，另立 Issue 刷新该 runner（见 D12）。

## Dependencies

无（本单不依赖其他未完成 Issue；`addMembersCore`、`PasswordSettingFields`、`InitialPasswordModal`、`verify-lib.sh` 均已在 `develop`）。

### Workload

- Size: L
- Basis: 14 个实现文件（后端 6：2 handler + model + db.go + 2 份 migration；前端 8：3 页面 + 2 组件 + 2 utils + api.js）、8 个测试文件（后端 4 + 前端 4，其中 3 个既有前端测试必须同批翻转）、2 个新 runner 脚本、5 份文档、7 行证据合同；含 1 个 migration 与 IAM 依赖，无 E2E
- Confidence: medium（审批建号复用既有核心，但并发抢占与存量兼容分支需红绿实证；密码落盘方案受 D2 约束；前端既有断言翻转面已按 D6 逐文件列明）

### Files（变更文件清单）

- `backend/models/models.go`
- `backend/handlers/member_invite_2114.go`
- `backend/handlers/site_member_common.go`
- `backend/handlers/member_invite_3122_test.go`
- `backend/handlers/member_invite_2114_test.go`
- `backend/handlers/bind_migration_2879_test.go`
- `backend/handlers/invite_role_label_3061_test.go`
- `backend/database/migrations/20261205001_staff_invite_request_payload_3122.up.sql`
- `backend/database/migrations/20261205001_staff_invite_request_payload_3122.down.sql`
- `backend/database/db.go`
- `frontend-pc/src/components/SiteMemberApplyModal.jsx`
- `frontend-pc/src/components/ApproveInviteModal.jsx`
- `frontend-pc/src/components/SiteMemberManagement.jsx`
- `frontend-pc/src/pages/InviteManagement.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/utils/siteMemberEntry.js`
- `frontend-pc/src/utils/siteMemberApply.js`
- `frontend-pc/tests/siteMemberApply-3122.test.mjs`
- `frontend-pc/tests/siteMemberEntry.test.mjs`
- `frontend-pc/tests/siteMemberApply-2939.test.mjs`
- `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`
- `scripts/verify-3122.sh`
- `scripts/verify-3122-ui.mjs`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/organization.md`
- `docs/cases/cases.md`
- `docs/cases/user-management.md`
- `docs/evidence/3122/plan.md`
- `docs/evidence/3122/R1-apply-contract.txt`
- `docs/evidence/3122/R2-approve-create.txt`
- `docs/evidence/3122/R3-role-mirror.txt`
- `docs/evidence/3122/R4-migration.txt`
- `docs/evidence/3122/R5-builder-entry.txt`
- `docs/evidence/3122/R6-ui-render.txt`
- `docs/evidence/3122/R7-docs.txt`
- `docs/evidence/3122/evidence.json`
- `docs/evidence/3122/pre-ready-3122.json`

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3122/R1-apply-contract.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3122/R2-approve-create.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3122/R3-role-mirror.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3122/R4-migration.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3122/R5-builder-entry.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3122/R6-ui-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3122/R7-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*


