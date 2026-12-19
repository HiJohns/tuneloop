## Accepted Plan (Rev 2)

Issue: #3623 — [Enhancement][组织/人员] 网点成员移除收敛为转出申请→商户管理员审批：网点单动作，单/多身份由商户管理员处理
Checks-Index: v1

Tags: enhancement, code:go, code:js, api-contract, doc, migration, ui

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:go,code:js,api-contract,doc,migration,ui" --files "backend/handlers/site_member.go,backend/handlers/merchant_member.go,backend/handlers/site_member_transfer.go,backend/models/models.go,backend/database/db.go,backend/database/migrations/20261218002_site_member_transfer_requests_3623.up.sql,frontend-pc/src/components/SiteMemberManagement.jsx,frontend-pc/src/pages/InviteManagement.jsx,docs/cases/organization.md,docs/cases/user-management.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/permissions.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG enhancement`（Issue 宽泛标签，非任务特征，登记于 Decision Lock D10）；`WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,frontend-diag.md`。未选模块不打开，按内联最小步骤承担并记录：`SKIP:CHECK_NOT_SELECTED db-migration-check` 由 §1.1 迁移/模型/工件登记与 R5 fresh 测试库运行覆盖；`SKIP:CHECK_NOT_SELECTED migration-audit` 无替代迁移/旧调用方；`SKIP:CHECK_NOT_SELECTED enum-validation` 仅新增状态固定取值 `pending/approved/rejected` 与 `single/multi`、`site_only/merchant_dismiss`，全部在模型注释/迁移 CHECK/文档登记；`SKIP:CHECK_NOT_SELECTED reachability` 内联核对生产入口（本单新增路由将在 `backend/main.go` 注册，既有入口 `DELETE /api/sites/:id/members/:uid` / `DELETE /api/admin/merchants/:id/members/:uid` 保留）；`SKIP:CHECK_NOT_SELECTED silent-error-check` 由 R1–R5 的 IAM 失败显式断言覆盖；`SKIP:CHECK_NOT_SELECTED test-and-audit-card` 由 R1–R5 定向测试与 Work Summary 审计卡覆盖；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` 由 R6/R7 真实 DOM 渲染与角色×状态表覆盖；`SKIP:CHECK_NOT_SELECTED i18n-scan` 新增文案为中文且只经组件/唯一标签表；`SKIP:CHECK_NOT_SELECTED render-smoke-check` R6/R7 为 headless Chromium 真实 DOM 渲染；`SKIP:CHECK_NOT_SELECTED ux-walkthrough` 由 §1.5 角色×状态走查覆盖；`SKIP:CHECK_NOT_SELECTED core-doc-check` 已在下方核心文档一致性扫描覆盖；`SKIP:CHECK_NOT_SELECTED core-update-audit` 由 R9 与 Work Summary core-update 核对覆盖；其余未选模块不涉及。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / selector / `scripts/api-endpoint-check.sh --check` / `plan-lint`；未运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree、未连数据库。运行期/渲染/构建证据均由 `/work` 在 heavy 结点生成。
> **端点写法**：本计划中本单新增的端点一律写作「方法 X；路径 `/api/...`」形态（注册前不在 `backend/main.go` 路由表；不写 `METHOD /api/...` 触发 plan-lint 端点门禁的先验误报）；既有端点写完整 `METHOD /api/...`。实现时先在 `backend/main.go` 注册新路由，再在 `docs/spec/api/api.md` 写完整端点。
> **Rev 2 修订（plan_gap，2026-12-18）**：开工期间 `origin/develop` 合并 #3622（commit `8daf91b33`）占用迁移版本 `20261218001`（`20261218001_repair_service_adjust_type_3622.up/down.sql`），本单迁移版本由 `20261218001` 调整为 `20261218002`（Files/§1.1/D1/D8/selector `--files` 同步，文件名保持 `site_member_transfer_requests_3623`）；同批登记 `notifications.type` 宽度由 `VARCHAR(20)` 扩至 `VARCHAR(64)`（`member_transfer_application` 等新通知 type 长度 26 超旧列宽）与 down 回退，详见 §1.1/§1.4/D8。

> 核心文档一致性：已读 `AGENTS.md` `## Core Documents` 与 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、`docs/cases/organization.md`、`docs/cases/user-management.md`。Issue 正文已提供完整 `## 核心修改`（目标文档/修改内容/原因），与既有文档的「站点直接移除」「各级管各级」存在语义变更，本计划标记 `[Core Update Required]`，先按 `## Core Update` 修订文档，再改代码与测试。`docs/topics/iam/iam.md` 是外部 symlink 不改；H5/weapp 本单不改，`docs/cases/h5-weapp-differences.md` 无新增差异。

## 0. 事实口径（只读核对，baseline `HEAD=e0941e839`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 网点成员「移除」按钮直接调用 `DELETE /api/sites/:id/members/:uid`，确认文案为「仅解除本网点的员工身份」 | `frontend-pc/src/components/SiteMemberManagement.jsx:93-104,156-169` | 网点管理员可点击一次直接触发 IAM 解绑 + 本地删行，无审批、无身份展示 |
| F2 | 网点直接移除 handler 按 `site` 解绑 `site.OrgID` 并删除 `site_members`，无商户审批、无单/多身份分流；无商户成员时还会软删 `users.deleted_at` | `backend/handlers/site_member.go:361-437` | 网点管理员（site_admin）可直接调用；须收口为转出申请 |
| F3 | 商户直接移除仅解绑商户 org 并删除 `merchant_members`，未级联该商户下各网点成员关系/技师档案 | `backend/handlers/merchant_member.go:722-835` | 与 `docs/cases/organization.md:171`「商户开除 = 解绑商户级关系并级联解绑该商户全部网点」不一致；须抽出共享商户开除 helper |
| F4 | 既有「邀请/申请管理」使用 `staff_invites`（kind=site_member 等）与 `pending_approval` → `pending` 审批语义，且 `uniq_staff_invites_pending_2114` 按 (tenant, site, invitee) 部分唯一，不承载「网点转出」 | `backend/models/models.go:1121-1161`；`backend/handlers/member_invite_2114.go:130-410`；迁移 `20261002002_staff_invites_unique_2114.up.sql` | 复用会与邀请唯一索引/状态机混淆，决定新建专用表（D1） |
| F5 | 当前无转出申请实体/表/端点/前端审批详情；`frontend-pc/src/pages/InviteManagement.jsx` 仅有邀请申请列表，无转出 tab | `grep -rn "site_member_transfer\|member-transfer" backend frontend-pc docs` 0 命中；`InviteManagement.jsx:1-230` | 需新增模型/迁移/路由/审批页 |
| F6 | 成员身份本地缓存模型= `site_members`（网点，tenant_id=商户 org）/ `merchant_members`（直属角色见 `services.DirectMerchantRole`）/ `technician_profiles`（技师，tenant_id=商户 org）；IAM 解绑主体必须用 `users.iam_sub`（`resolveIAMSub`），技师能力回收唯一实现为 `revokeTechnicianCapability`（先回收后解绑） | `backend/handlers/user_cache.go:47-150`；`backend/handlers/site_member_common.go`；`backend/handlers/technician_capability.go:24-66`；`backend/handlers/merchant_member.go:763-800` | 身份判定/清理/审计必须复用这些单一实现，禁止另写角色映射/解绑顺序 |
| F7 | 商户归属唯一解析 `merchantForSite(db, site.OrgID, site.TenantID)`（org 锚优先，歧义 fail-closed）；用户/成员 API 的商户边界为 `merchants.org_id`（`merchant_members.tenant_id`/`site_members.tenant_id`/`technician_profiles.tenant_id`） | `backend/handlers/merchant_name_resolve.go:81-104`；`backend/handlers/cross_merchant_identity.go:1-36` | 转出申请须记录 merchant_id + merchant_org_id，审批按当前操作者商户严格隔离（跨商户拒绝） |
| F8 | 现有 `NOTIFY` 模式：`NotifyMerchantAdmins(db, tenantID, ntype, title, content, refID, refType, action...)` 用于网点申请→商户管理员；`Notify(db, tenantID, userID,...)` 用于结果通知；PC `NotificationCenter` 的类型标签为固定 `TYPE_TAG` | `backend/services/notification.go:18-170`；`backend/handlers/member_invite_2114.go:205-220`；`frontend-pc/src/components/NotificationCenter.jsx:10-18` | 转出申请通知沿用现有通知表与动作直达 `/staff/invites`，需补类型标签 |
| F9 | 前端 PC 无 jsdom/vitest，真实 DOM 证据沿用 esbuild + headless Chromium 夹具（`verify-3492-ui.mjs` 模式）；`SiteMemberManagement` 被 `/staff`（site_admin）、`/organization/sites`（merchant_admin）与中转中心（`/admin/transit-sites`，system_admin）共用，必须按 `membersBase`/business_role 分支避免误伤中转 | `frontend-pc/src/components/SiteMemberManagement.jsx:22-24`；`frontend-pc/src/pages/StaffManagement.jsx:1081-1089`；`frontend-pc/src/pages/SiteManagement.jsx:452-455`；`frontend-pc/src/pages/admin/transit/TransitCenter.jsx:266-273`；`scripts/verify-3492-ui.mjs` | 网点管理员视角=申请转出；商户/系统/中转保留受控直接移除；UI 行必须有真实 DOM 证据 |
| F10 | 现有测试夹具表清单 `testfixtures.allTables` 需加入新模型；启动 schema 校验 `modelsToValidate` 与 `defaultMigrationArtifacts` 需登记新表/列（#1716/#1986 纪律）；既有 `TestSitePlainMemberUnaffected3255` 断言 site_admin 直接删成员 200，需按新语义翻转 | `backend/handlers/testfixtures/db.go:22-111`；`backend/database/db.go:419-553,691-789`；`backend/handlers/site_member_owner_guard_3255_test.go:318-336` | 计划 Files 包含 fixture/迁移/工件登记与断言翻转声明 |
| F11 | 既有 IAM 客户端 `UnbindUserFromOrganizationWithToken` 对 404 返回普通 error，无法区分「已解绑可重试」与真实失败；`revokeTechnicianCapability` 已对 IAM 逐码 404 幂等 | `backend/services/iam_client.go:2232-2254`；`backend/handlers/technician_capability.go:15-35` | 新增可识别 not-found sentinel 的幂等解绑 helper，保证审批失败可重试且不静默吞错 |
| F12 | 文档现状：`organization.md:161-163` 写「移除成员=离职解绑」且 `:171` 写商户开除级联；`user-management.md:196-206` 写直接移除/审计 `OFFBOARD_MEMBER`；`api.md:539-549,8930` 写直接删除；`ui.md:2059-2060,4349-4354` 写移除文案与邀请管理；`permissions.md:135,245-246` 未写转出申请权限口径 | 对应文件行号 | 需按 `## Core Update` 同批更新五篇文档，并由 R9 静态断言 |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

先按 `## Core Update` 更新 `docs/cases/organization.md`、`docs/cases/user-management.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`（明确新口径与旧口径切换），再改后端/前端代码与测试。

### 1.1 数据模型与迁移（新表，不复用 staff_invites）

新增模型 `SiteMemberTransferRequest`（`backend/models/models.go`，表名 `site_member_transfer_requests`）：

- 字段：`ID uuid PK`、`TenantID uuid not null`（申请时 JWT tenant）、`MerchantID uuid not null`、`MerchantOrgID uuid not null`、`SiteID uuid not null`、`SiteOrgID uuid not null`、`UserID uuid not null`、`Role varchar(20)`、`Roles jsonb not null default '[]'`（申请时网点角色快照）、`Status varchar(20) not null default 'pending'`（`pending|approved|rejected`）、`RequestedBy uuid`（本地 users.id）、`RequestedByName varchar(255)`、`RequestNote text`、`RequestedAt timestamptz not null default now()`、`DecidedBy uuid`、`DecidedAt timestamptz`、`DecisionScope varchar(20)`（`site_only|merchant_dismiss`，仅 approved 写入）、`IdentityResult varchar(20)`（`single|multi`，仅 approved 写入）、`IdentitySnapshot jsonb not null default '[]'`（审批时点身份快照）、`UnbindScope jsonb not null default '[]'`（审批时点解绑 org 集合快照）、`RejectReason text`、`CreatedAt/UpdatedAt timestamptz`。
- 迁移：`backend/database/migrations/20261218002_site_member_transfer_requests_3623.up.sql` / `.down.sql`（版本号取 `20261218002`：`20261218001` 已被并发合入的 #3622 占用，避免 golang-migrate `duplicate migration version`；up: `CREATE TABLE IF NOT EXISTS site_member_transfer_requests` + 索引 + 部分唯一索引 `uniq_site_member_transfer_pending_3623 ON site_member_transfer_requests(site_id, user_id) WHERE status='pending'` + `ALTER TABLE notifications ALTER COLUMN type TYPE VARCHAR(64)`；down: `DROP TABLE IF EXISTS site_member_transfer_requests` + `ALTER TABLE notifications ALTER COLUMN type TYPE VARCHAR(20) USING LEFT(type, 20)`；索引随表删除；不修改/回填历史表数据）。
- 通知类型宽度：`notifications.type` 历史列宽 `VARCHAR(20)` 装不下新通知 type（`member_transfer_application` 长度 26；另有 `member_transfer_requested`/`member_transfer_approved`/`member_transfer_rejected`），同批在迁移中扩为 `VARCHAR(64)`，并同步 `backend/models/models.go` 的 `Notification.Type` gorm tag `varchar(20)` → `varchar(64)`；down 回退 `VARCHAR(20)` 并用 `USING LEFT(type, 20)` 截断，避免回滚失败。
- 启动/落库登记：`backend/database/db.go` 的 `defaultMigrationArtifacts` 增加 `{20261218002, "site_member_transfer_requests", "", ...}`（及 `status`/`merchant_org_id` 列断言，共 3 条登记）；`modelsToValidate` 加入 `&models.SiteMemberTransferRequest{}`；`backend/handlers/testfixtures/db.go` 的 `allTables` 加入该模型（测试库 CreateTable 建表；部分唯一索引由迁移在正式库提供，handler 仍需应用层查重防并发）。
- 约束：同 `(site_id, user_id)` 仅允许 1 条 `pending`（handler 先查重返回 `409/40900`；并发唯一冲突同样映射 `409/40900`，不返回 500）。

### 1.2 后端 API、权限与路由

新增文件 `backend/handlers/site_member_transfer.go`（含模型 helpers 与 handlers），路由注册到 `backend/main.go`：

1. **网点管理员提交转出申请**：方法 POST；路径 `/api/sites/:id/members/:uid/transfer-requests`。路由放在 `siteRequired` 组，挂 `middleware.ExplicitTenantScope()` + `middleware.RequireRole("ADMIN","OWNER","NAMESPACE_ADMIN")`；handler 内业务门控：`middleware.GetBusinessRole(ctx) == site_admin` 且当前操作者本地用户存在、在目标 `site_id` 有 active `site_members` 行且 `roles/role` 含 `site_admin`（`site_admin` 本人不属于该网点 → `403/40303`；merchant_admin/system_admin 不走此端点 → `403/40301`「仅网点管理员可提交转出申请」）。校验：target 用户存在且当前是该网点 active 成员（否则 `404/40400` 或 `409/40910`）；解析唯一商户 `merchantForSite`（失败 `400/40002`，零写入）；同 `(site_id,user_id)` 已有 pending → `409/40900`「该成员已有待审批的转出申请」；落库 `status=pending` + 申请时网点角色快照，**零 IAM 调用、零解绑、零成员删除**；写审计 `SITE_MEMBER_TRANSFER_REQUESTED`（操作者/申请 id/site/user/merchant）；通知商户管理员（`NotifyMerchantAdmins` 沿用邀请申请 action_type `invite_manage`，type `member_transfer_application`），并通知目标用户「已提交转出申请，等待商户管理员审批」（type `member_transfer_requested`）。响应 `201/20100 {request_id,status:"pending",site_id,user_id,created_at}`。
2. **网点侧查看本网点转出申请状态**：方法 GET；路径 `/api/sites/:id/transfer-requests`（`siteRequired` 同路由组；handler 限定本网点 site_admin/商户管理员/系统管理员，本网点 site_admin 仅见本网点；分页 `page/page_size/status`；返回 `id,site_id,site_name,user_id,user_name,requested_by_name,requested_at,status,reject_reason,decided_at,decision_scope,identity_result`）。同时 `GET /api/sites/:id/members` 每行追加 `transfer_status`（`pending|rejected|approved|""`，取该 user 在本网点最新一条申请）、`transfer_request_id`、`transfer_reject_reason`、`transfer_requested_at`（供网点管理员/员工列表直接看到「转出审批中/转出被拒绝」结果提示）。
3. **商户管理员待办列表/详情/审批/拒绝**（`authRequired` 组，挂 `middleware.RequireCusPerm("member:invite")`）：
   - 方法 GET；路径 `/api/admin/member-transfer-requests`：列表（`status/page/page_size/site_id` 过滤）；handler 必须 `GetBusinessRole(ctx)==merchant_admin` 且用 `resolveOperatorMerchantConfig(ctx)` 解析操作者商户，按 `merchant_org_id = merchant.OrgID AND merchant_id = merchant.ID` 显式过滤（`database.IdentityCtx` 关闭自动 tenant scope，避免共享 tenant 串商户）；跨商户数据不可见；返回分页 `list/total/page/page_size`，行含 `id,site_id,site_name,user_id,user_name,user_phone,user_email,requested_by,requested_by_name,requested_at,status,decision_scope,identity_result,reject_reason`；默认列表按 `requested_at DESC`。
   - 方法 GET；路径 `/api/admin/member-transfer-requests/pending-count`：本商户 `status='pending'` 计数（徽标）。
   - 方法 GET；路径 `/api/admin/member-transfer-requests/:id`：本商户申请详情；拒绝跨商户（`403/40303`，零写入；不存在 `404/40404`）。实时计算并在响应返回：`identities[]`（见 §1.3：`kind`=`site_member|merchant_member|technician`、`site_id/site_name/role/roles/org_id/label` 中文标签）、`identity_count`、`predicted_action`（`site_only|merchant_dismiss|stale`）、`predicted_outcome_text`（multi：「审批通过后仅解除「{网点名}」身份，保留其余 {N} 个身份与权限」；single：「审批通过后将执行商户级开除：解除商户及该商户下全部网点关系，保留账号为顾客」；stale：「该成员已不在本网点，无法执行转出」）、`stale`、以及申请字段与快照。
   - 方法 POST；路径 `/api/admin/member-transfer-requests/:id/approve`：本商户商户管理员审批（`business_role=merchant_admin`；同商户校验；**禁止自批**：操作者本地 users.id == `requested_by` → `403/40303`「不能审批本人提交的转出申请」，零写入；状态非 pending → `409/40910`「该申请已被处理」；目标已不在申请网点 → `409/40910`「该成员已不在本网点，无法执行转出」，不调用 IAM、不改请求状态）。按 §1.3 审批时点重算并执行单/多身份分支；成功返回 `200/20000 {request_id,status:"approved",decision_scope,identity_result,identity_count,unbind_org_ids}`。
   - 方法 POST；路径 `/api/admin/member-transfer-requests/:id/reject`：本商户商户管理员拒绝（body `{reason?}`，可空；`ShouldBindJSON` 仅 `io.EOF` 视为空，解码失败 `400/40002`）；状态非 pending → `409/40910`；仅记录 `status=rejected`、`reject_reason`、`decided_by/at`（不调 IAM、不解绑、不删成员、不改 `users`）；同事务写审计 `SITE_MEMBER_TRANSFER_REJECTED`；通知申请人（type `member_transfer_rejected`）与目标用户，返回 `200/20000 {status:"rejected"}`。
4. **现有直接移除端点收口/级联**：
   - `DELETE /api/sites/:id/members/:uid`（`SiteMemberHandler.RemoveMember`）：先保留既有 #3255 owner 守卫（owner 目标仍 `403/40303` 固定文案）；随后若 `middleware.GetBusinessRole(ctx) == site_admin` → `403/40301`「网点管理员不能直接移除成员，请提交转出申请」，**零 IAM、零删除、零缓存写**（所有 IAM/删除之前）。`merchant_admin/system_admin` 直接调用保持既有受控路径（仅解绑该网点 org + 删该网点行；不改本单新审批语义）。
   - `DELETE /api/admin/merchants/:id/members/:uid`（`MerchantMemberHandler.RemoveMember`）：保留 owner/last-admin 前置守卫；把核心移除抽成共享 helper `dismissMerchantMember(ctx, db, merchant, userID, opts)`（见 §1.3），使其与审批单身份开除同源——解绑商户 org + 该商户下全部 active 网点 org（按 `site_members` 关联 `sites.org_id` 去重）+ 先回收本商户技师能力 + 单事务删除 `site_members`/`merchant_members`、`technician_profiles` inactive、`reconcileUserCache`、保留 `users` active/不软删、写审计 `OFFBOARD_MEMBER`。
   - 中转中心端点 `DELETE /api/admin/transit-sites/:id/members/:user_id` 不变（Out of Scope）。

### 1.3 身份判定、审批分流、失败语义与审计

**身份判定（审批时点唯一实现）** `loadMerchantMemberIdentities(db, merchantOrgID, merchantID, siteID, userID)`：

- 以转账/身份三表 + 商户 org 为边界（canonical：`site_members.tenant_id = sites.tenant_id = merchants.org_id`；`merchant_members.tenant_id`、`technician_profiles.tenant_id` 同锚）：
  - `site_members` JOIN `sites`：`sm.user_id=? AND sm.tenant_id=? AND (sm.status='active' OR sm.status='' OR sm.status IS NULL)`，返回每个网点的 `site_id/site_name/site_org_id/role/roles`（`roles` 优先，空回退 `role`；`label` 用中文映射：含 `site_admin`→网点管理员，否则网点员工）。
  - `merchant_members`：`user_id=? AND tenant_id=? AND merchant_id=? AND active`，仅 `services.IsDirectMerchantRole(role)` 计入身份（`merchant_staff`→商户直属员工、`merchant_admin`→商户管理员、`repair_technician`→维修师傅）；影子行不计身份（但开除清理时一并删除）。
  - `technician_profiles`：`user_id=? AND tenant_id=? AND status='active'`，`label`=维修师傅。
- 审批判定：以审批时点重查结果为准；目标在申请网点的 active 行必须存在，否则 `stale`（`409/40910`，零写入）。统计身份总数：总数 == 1（仅申请网点这一条）→ `single` → 商户级开除（`merchant_dismiss`）；总数 > 1（存在其它网点/商户直属/维修师任一身份）→ `multi` → 仅解除申请网点（`site_only`）。请求提交时的快照仅用于展示/审计对照，不用于最终分流（提交后身份变化由审批时点重判覆盖）。
- 详情接口复用同一 `loadMerchantMemberIdentities` + `predicted_action = len==1?"merchant_dismiss":len>1?"site_only":"stale"`，保证审批页看到的结果与批准动作同源。

**IAM 解绑幂等 helper**（`backend/services/iam_client.go` 加 sentinel，`site_member_transfer.go` 复用）：

- 定义 `ErrIAMUnbindNotFound`（或 `ErrIAMRelationNotFound`），在 `UnbindUserFromOrganizationWithToken` 的 404 分支用 `%w` 包装；新增 handler helper `unbindUserFromOrgForTransfer(ctx, token, iamSub, orgID, operatorID) error`：调用 unbind；`errors.Is(err, services.ErrIAMUnbindNotFound)` 视为「已解绑/关系不存在」幂等成功（log WARN 记录 org/user）；其它 error 原样返回（**禁止静默吞错**）。这样单个 org 解绑失败/本地事务失败后重试可安全跳过已解绑 org 并补齐剩余步骤；现有 fake 返回 200 的调用仍真实调 unbind（不改既有断言路径）。
- 解绑主体统一 `resolveIAMSub(db, userID)`（缺 `iam_sub` 沿用既有 fallback 行为，不另造实现）；operator 用 `middleware.GetUserID(ctx)` 或 `operatorID` 透传（与既有移除一致）。

**`site_only`（多身份）审批执行顺序**：
1. 校验/重算 → 仅目标 `site.OrgID` 一个解绑 org；
2. 调 IAM unbind（幂等 helper）该网点 org；失败 → `502/50000`（或 `500/50000` 固定中文「解除网点关系失败，请稍后重试」）显式返回，**本地零写入、申请保持 pending**（无静默吞错）；
3. 单 DB 事务：删除该 `(tenant/site/user)` 的 `site_members` 行 → 更新申请 `status=approved, decision_scope=site_only, identity_result=multi, decided_by/at, identity_snapshot=审批时 identities JSON, unbind_scope=[site.OrgID]` → `reconcileUserCache(tx,userID)`（保留其它身份派生）→ `writeAuditLog(tx, merchantOrgID, operatorID, "SITE_MEMBER_TRANSFER_APPROVED", "site_member", targetUserID, details)`；details 含 `operator_id,request_id,merchant_id,merchant_org_id,site_id,site_org_id,target_user_id,identity_result:"multi",identity_count,identities,unbind_scope:[site_org_id],local_removed:{site_members:1}`；事务失败 → `500/50000` 显式返回（IAM 已解绑但本地未改，可重试；重试时 IAM 404 幂等）。
4. 事务提交后通知申请人（type `member_transfer_approved`）与目标用户；不触发技师能力回收、不删 `merchant_members`/其它 `site_members`。

**`merchant_dismiss`（单身份）审批执行顺序（与共享 `dismissMerchantMember` 同一 helper）**：
1. 校验/重算 → 收集解绑 org 集合：`merchant.OrgID` + 目标在商户下全部 active `site_members` 对应 `sites.org_id`（含申请网点，去重、跳过空值）。
2. 先 `revokeTechnicianCapability(ctx, db, technicianRevoke{TenantID: merchantOrgID, UserID: userID, Source: source})`（#3275 顺序：回收能力先于解绑；失败 → `500/50000`「解除维修师能力失败，请稍后重试」，**未解绑/未删成员/申请保持 pending**）。
3. 逐个 org 调幂等 unbind helper（商户 org + 各网点 org；可传当前用户 token + operator）；任一非 notfound 错误 → `502/50000`「解除成员关系失败，请稍后重试」，本地成员行/申请状态不改（此前已解绑 org 由重试时 404 幂等跳过；audit 记录失败可由后续重试成功补齐）。
4. 单 DB 事务：删除该用户在本商户的 `site_members` 行（按 `user_id + tenant_id=merchantOrgID`，如存在多行一并清理）→ 删除本商户 `merchant_members` 行（`user_id + tenant_id=merchantOrgID AND merchant_id=?`）→ 确认 `technician_profiles` 本商户 active 已 inactive（若未被 revoke 命中则幂等更新）→ **保留 `users` 记录**（不写 `deleted_at`、不改 `status`；仅 `reconcileUserCache(tx,userID)` 收敛缓存为顾客：无成员行时派生 `USER`/nil 归属，账号仍 active 可登录/可重新加入）→ 若由审批触发：更新申请 `status=approved, decision_scope=merchant_dismiss, identity_result=single, decided_by/at, identity_snapshot, unbind_scope=全部 org`；写审计 `OFFBOARD_MEMBER`（审批触发与直接商户移除共用 action，details 含 `source:"site_transfer_request"|"merchant_member_remove", request_id, merchant_id, merchant_org_id, target_user_id, operator_id, identity_result:"single", identity_count, identities, unbind_scope, local_removed:{site_members,merchant_members,technician_profiles}, technician_revoked`）；事务失败 → `500/50000` 显式返回，重试幂等。
5. 事务提交后通知申请人/目标（审批触发）或直接移除仅审计；直接 `DELETE /api/admin/merchants/:id/members/:uid` 复用同一 helper（保留 owner/last-admin 校验与 403/40009 语义），成功后同样保留 users 账户为顾客。

**并发/竞态**：提交时同 site/user pending 唯一（应用查重+部分唯一索引）；审批/拒绝更新用条件 `WHERE id=? AND status='pending'` + `RowsAffected==1`，否则 `409/40910`（防重复审批/IH 双击）；审批事务内重算身份快照写入申请，审计与申请状态同事务。

### 1.4 通知与审计

- 通知 type：`member_transfer_application`（给商户管理员，action_type=`invite_manage`，actionData `{"request_id":"..."}`）、`member_transfer_requested`（给目标用户：申请已提交待审批）、`member_transfer_approved`（给申请人+目标：审批通过结果）、`member_transfer_rejected`（给申请人+目标：拒绝原因）。沿用 `services.Notify` / `NotifyMerchantAdmins`（`tenantID` 用申请的 JWT tenant；失败仅日志，不阻主流程；R1–R4 断言通知行存在）。上述 type 长度超过旧 `notifications.type VARCHAR(20)`，依赖 §1.1 迁移将 `notifications.type` 扩为 `VARCHAR(64)`（`models.Notification.Type` 同步 `varchar(64)`；down 回退 `VARCHAR(20)` + `USING LEFT(type, 20)`）。
- 审计 action 常量：`SITE_MEMBER_TRANSFER_REQUESTED`、`SITE_MEMBER_TRANSFER_APPROVED`、`SITE_MEMBER_TRANSFER_REJECTED`、`OFFBOARD_MEMBER`（单身份开除/商户直接移除）；`resource_type` 分别 `site_member_transfer_request` / `site_member`，`resource_id` 为请求 id 或目标用户。审计详情必须包含操作者、审批申请 id、身份判定结果（single/multi）、身份快照、解绑范围（unbind_scope 数组）、本地删除/回收计数。

### 1.5 前端（PC only，无 H5/weapp）

**角色×状态流程走查（前置沙盘）**：

| 角色 | 入口 | 看到什么 | 能做什么 | 控件 |
|---|---|---|---|---|
| site_admin | `/staff` → 网点成员管理（`SiteMemberManagement`，`membersBase=/sites`） | 成员列表；待审批行显示「转出审批中」；被拒行显示「转出被拒绝」+ 原因；不再有直接移除动作 | 对普通成员点「申请转出」→ 确认框（说明交由商户管理员审批、审批前不解除、审批后按身份分流）→ 提交申请；pending 时按钮禁用/不可重复提交 | Button「申请转出」+ Popconfirm；Tag「转出审批中/转出被拒绝」 |
| merchant_admin / system_admin | `/organization/sites` → 成员管理 / 中转中心 | 既有成员列表；中转/商户直接移除保留（受控直接路径，不出现申请转出入口） | 既有受控移除（`DELETE /api/sites/:id/members/:uid` / 中转 DELETE）保持 | Button「移除」+ Popconfirm（仅非 site_admin 路径） |
| merchant_admin | `/staff/invites` →「转出申请」Tab（`InviteManagement` + 新组件 `MemberTransferApproval`） | 待审批转出列表（提交网点/对象姓名+手机邮箱/申请时间/状态）；点「审批」弹详情 Modal：申请网点、目标、**当前全部关联身份列表**（各网点角色/商户直属/维修师）、**批准前的结果预告**（仅解除本网点 vs 商户级开除）、拒绝原因输入框；也可按状态筛选 | 「同意转出」→ 二次确认 → 审批端点；「拒绝」→ 填原因 → 拒绝端点；刷新列表与待审批徽标 | 表格行按钮「审批/拒绝」、详情 Modal「同意转出/拒绝」、Tabs「加入申请/转出申请」 |
| 目标员工 / 网点管理员 | PC 顶栏消息中心 / 网点成员列表 | 目标员工收到申请提交/通过/拒绝的系统消息；网点管理员收到通过/拒绝通知；成员列表显示审批中/被拒绝结果 | 查看状态/原因（无新操作） | NotificationCenter 类型标签「转出申请/转出通过/转出被拒」；成员列表 Tag |

**实现点**：

- `frontend-pc/src/components/SiteMemberManagement.jsx`：读 `readCachedBusinessRole()`（`utils/businessRole.js` 唯一业务角色来源）；`const canRequestTransfer = membersBase === '/sites' && businessRole === 'site_admin'`；`handleTransferRequest(userId)` 调新 `transferApi.create(siteId,userId,{})`（方法 POST；路径 `/api/sites/:id/members/:uid/transfer-requests`），成功 `message.success('转出申请已提交，等待商户管理员审批')` 并 `fetchMembers` + `onRefresh`；失败透出后端中文 message / `userFacingErrorMessage`。列渲染：`record.transfer_status==='pending'` 显示 `<Tag color="orange">转出审批中</Tag>` 且禁用/不渲染重复申请；`rejected` 显示 `<Tag color="red">转出被拒绝</Tag>` + `record.transfer_reject_reason`（可再次申请）；`canRequestTransfer` 显示「申请转出」Popconfirm（title「提交转出申请？」；description 明确「审批前不会解除该成员身份；审批通过后由商户管理员按当前身份处理：仅解除本网点身份或商户级开除」）；非 `canRequestTransfer` 保留既有「移除」Popconfirm/DELETE（中转中心 `membersBase=/admin/transit-sites` 不受影响）。不改添加/角色更新逻辑。
- `frontend-pc/src/services/api.js`：新增 `transferApi`：`create(siteId,userId,data={})` 调新端点（`/sites/:siteId/members/:userId/transfer-requests`）、`listSite(siteId,params)` 调新端点（`/sites/:siteId/transfer-requests`）、`list(params)` 调新端点（`/admin/member-transfer-requests`）、`pendingCount()` 调新端点（`/admin/member-transfer-requests/pending-count`）、`detail(id)`、`approve(id)`（新 approve 端点）、`reject(id,reason)`（新 reject 端点）；API baseURL 已含 `/api`，调用端不加 `/api` 前缀（`api-path-check`）。
- 新增 `frontend-pc/src/components/MemberTransferApproval.jsx`：独立审批子组件（列表 + 分页 + 状态筛选 + 详情 Modal + 拒绝 Modal）。进入默认 `status=pending`；行操作「审批」→ 调 `transferApi.detail(id)` 打开 Modal（loading/spinner），展示 `site_name`、目标姓名/手机/邮箱、`identities[]` 逐条身份（label + 网点名/角色）、`predicted_outcome_text` 醒目 Alert、`identity_count`；Modal 底部「同意转出」「拒绝」：同意二次 `Modal.confirm` 后调 `approve`，拒绝弹原因输入后调 `reject`；成功后关闭 Modal、刷新列表；失败展示后端中文 message。`stale=true` 时显示「该成员已不在本网点，无法执行转出」并禁用同意按钮（仍可拒绝）。
- `frontend-pc/src/pages/InviteManagement.jsx`：保持现有标题 `title={INVITE_MANAGE_LABEL}`、`useState('pending_approval')` 初值与邀请列表默认筛选（不破坏 `siteMemberIA-3492.test.mjs`）；外层卡片内加 `Tabs`（defaultActiveKey=`invites`）：Tab `加入申请` 承载现有邀请列表/操作；Tab `转出申请` 嵌入 `<MemberTransferApproval />`。顶部状态筛选仅在加入申请 tab 显示；刷新按当前 tab 执行。
- `frontend-pc/src/pages/StaffManagement.jsx`：待审批徽标总数改为 `invites pending + transferApi.pendingCount()`（并发请求，任一失败不阻塞另一项；保留 `invitePending` 语义）；入口路由/标签不变。
- `frontend-pc/src/components/NotificationCenter.jsx`：`TYPE_TAG` 增加 `member_transfer_application: {color:'orange', text:'转出申请'}`、`member_transfer_requested: {color:'blue', text:'转出申请已提交'}`、`member_transfer_approved: {color:'green', text:'转出通过'}`、`member_transfer_rejected: {color:'red', text:'转出被拒'}`；`member_transfer_application` 动作类型沿用 `invite_manage` 直达 `/staff/invites`（可再加 `action_type='member_transfer_manage'` 映射到 `/staff/invites`）。

### 1.6 后端测试（新增 `backend/handlers/site_member_transfer_3623_test.go`）

仅用 `testfixtures.SetupTestDB(t)` / 模型种子 / `httptest` fake IAM（不 `gorm.Open`、不局部 DDL/TRUNCATE）；全部测试函数通过 `t.Logf("T3623_...")` 输出机器 token（供 runner 抓取），先 print 后断言（RED 样也能观测）。fake IAM 记录 `RemoveFunctionalRole`（IAM 侧路径 `/api/v1/users/{sub}/roles/{code}`，按 `services.RemoveFunctionalRole` 实际契约 stub 方法/报文）与 unbind 调用路径/次数，并可注入 500/404。

- `TestSiteTransfer3623_RequestValidation`（R1）：site_admin 提交（201/pending；site_members 行保留、users 未软删、IAM 写调用 0、商户管理员+目标通知存在）；重复提交 `409/40900` 且仅 1 条；站点 A 的 site_admin 对站点 B 成员提交 `403`（0 行）；非站点成员目标 `404`（0 行）；merchant_admin 提交 `403/40301`（0 行）；site_admin 直接调用既有 `DELETE /api/sites/:id/members/:uid`（非 owner 目标）返回 `403/40301`，IAM 写 0、成员行仍存在。
- `TestSiteTransfer3623_ApproveMultiAndReject`（R2）：目标拥有 S1+S2 两网点 + `merchant_members(role=merchant_staff)` + active `technician_profiles`；S1 site_admin 提交、商户管理员（同商户）批准：IAM unbind 仅 S1 的 `sites.org_id`（不调商户 org/S2 org；`RemoveFunctionalRole` 0 次）；本地仅 S1 `site_members` 删除，S2 行/merchant_members 行/technician profile 保持 active；申请 approved `decision_scope=site_only identity_result=multi`；审计 `SITE_MEMBER_TRANSFER_APPROVED` details 含 request_id/operator/identity_result=multi/identities/unbind_scope=[S1 org]；申请人+目标通知存在。另建独立目标/站点请求走拒绝：状态 rejected + reason、IAM 0、成员行不变、审计 `SITE_MEMBER_TRANSFER_REJECTED` + 通知申请人。
- `TestSiteTransfer3623_ApproveSingle`（R3）：目标仅 S1 一个 site 成员（无其它站点/直属/技师）；批准：IAM unbind 覆盖 `merchant.OrgID` + `site_org_id`（各 1 次，无第三 org）；`site_members` 0、`merchant_members` 0；`users` 行仍存在、`deleted_at IS NULL`、`status='active'`、`reconcileUserCache` 后 role=`USER`、无 IAM DeleteUser/停用调用；申请 approved `decision_scope=merchant_dismiss identity_result=single`；审计 `OFFBOARD_MEMBER` details 含 `source:"site_transfer_request"`、request_id、operator_id、identity_result=single、unbind_scope 含商户 org+网点 org、local_removed 计数；可重新加入条件（`deleted_at IS NULL AND status='active'`）成立。
- `TestSiteTransfer3623_ApprovalGuardsAndFailures`（R4）：① 提交时单身份→审批前新增 S2 成员→批准走 multi 仅解绑 S1、S2 保留；② 提交时多身份→审批前删除 S2 行→批准走 single 开除（unbind 商户+S1）；③ 审批前目标已不在申请网点→`409/40910`、IAM 0、请求仍 pending 不改；④ 操作者本地 id==requested_by→自批 `403/40303`、0 写；⑤ 商户 B 管理员审批商户 A 请求→`403/40303`、0 写；⑥ IAM unbind 返回 500→审批 `502/50000` 固定中文、本地成员行与请求状态不变、无成功审计；⑦ IAM unbind 返回 404（模拟上次已解绑的重试）→幂等成功完成本地清理/审批。
- `TestMerchantRemoveCascade3623`（R5 新用例）：商户管理员直接 `DELETE /api/admin/merchants/:id/members/:uid`，目标有 merchant_member + S1/S2 site_members + active technician：IAM 先 `RemoveFunctionalRole` 再解绑商户 org + S1/S2 org；本地三表清理/technician inactive；users 保留 active/role USER；审计 `OFFBOARD_MEMBER` details source=`merchant_member_remove` + unbind_scope 全量；既有 `TestTechCapability3275MemberRemove` 等定向回归通过。
- 既有测试翻转：`backend/handlers/site_member_owner_guard_3255_test.go:318-336` `TestSitePlainMemberUnaffected3255`：`PUT /api/sites/:id/members/:uid` 仍 200；`DELETE /api/sites/:id/members/:uid` 由 site_admin 调用改为断言 `403` + `40301` + 本地行保留 + 零 IAM 解绑（`SITE_PLAIN_REMOVE_STATUS` 期望 200→403；这是 #3623 目标语义翻转，见下节）。

### 1.7 证据 runner 与 UI harness

- `scripts/verify-3623.sh`：`set -uo pipefail`，source `scripts/verify-lib.sh`；首行 `verify_lib_provenance 3623`（dirty 统计排除 `docs/evidence/3623` 与 `tmp`），末行 `verify_lib_finish 3623` 对账 + `RESULT: PASS|FAIL`；支持 `r1..r9|all`；重命令（Go build/test、ESLint、PC build、node UI harness）逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3623/R*.txt`；`r1`–`r4` 跑对应 Go 定向测试（`go test ./handlers -run '^Test...$' -count=1 -v`），`r5` 跑 `TestMerchantRemoveCascade3623` + `cd backend && go build ./...` + 既有定向回归 `-run` 组合；`r6`/`r7` 调 `node scripts/verify-3623-ui.mjs` 场景；`r8` 跑 `cd frontend-pc && npx eslint ...` + `node --test tests/siteMemberIA-3492.test.mjs tests/siteMemberEntry.test.mjs tests/deferredRolesWiring-2801.test.mjs tests/siteMemberApplyWiring-2939.test.mjs` + `npm run build`；`r9` 对五篇文档做 `grep -F` 规则断言。runner 输出自检 token 失败/错误行必须使对应行 `pass=false`。
- `scripts/verify-3623-ui.mjs`：复用 `scripts/verify-3492-ui.mjs` 的 esbuild 打包 + headless Chromium `--dump-dom` + base64 result 模式，打包真实 PC 组件并 `installFetch` mock 后端：
  - `site_admin` 场景：localStorage `user_business_role=site_admin`，渲染 `SiteMemberManagement`（siteId=s-3623，mock 成员列表含普通成员/待审批/被拒绝 3 行），断言「申请转出」按钮存在、无直接删除按钮；点击「申请转出」+ Popconfirm 确认 → 捕获 1 次新 create 端点 POST 且 0 次既有 DELETE；mock 刷新后列表显示「转出审批中」Tag、pending 行无可再次申请；被拒行显示「转出被拒绝」+原因；另渲染 `membersBase=/admin/transit-sites` + `user_business_role=system_admin` 断言保留「移除」且无「申请转出」。
  - `merchant_admin` 场景：渲染 `InviteManagement`（mock `/admin/invites` 与 `/admin/member-transfer-requests`）：断言默认仍请求 `status=pending_approval` 的邀请列表、存在「加入申请」「转出申请」Tabs；切「转出申请」→ 行可见；点「审批」→ detail modal 显示目标、申请网点、全部 identities 文案、`predicted_outcome_text`；分别用 multi fixture（含 S2/商户直属/维修师 → 显示仅解除本网点/保留其余身份）与 single fixture（显示商户级开除）；点「同意转出」+ confirm → 捕获 1 次 approve POST；另 reject 场景输入原因点拒绝 → 捕获 reject POST body 含 reason；校验无直接 DELETE 成员调用；错误记录为空。
- 断言 token 由 Go `t.Logf` / UI harness JSON / runner `verify_lib_emit` 产生，名称见合同行。

### 1.8 文档同步

按 `## Core Update` 在实现前修订五篇文档；`docs/spec/api/api.md` 在 `backend/main.go` 注册新路由后把新端点写成完整 `METHOD /api/...` 契约并补请求/响应/错误码/权限，更新既有 `DELETE /api/sites/:id/members/:uid` 与 `DELETE /api/admin/merchants/:id/members/:uid` 口径；`docs/spec/ui/ui.md` 更新 §2.25 确认文案表、§3.28.2 邀请管理子页加「转出申请」Tab 与审批详情、§3.28.5 消息中心类型、§3.31 网点成员管理角色行为；`docs/cases/organization.md` O-02/O-04 与 `docs/cases/user-management.md` 移除口径；`docs/spec/permissions.md` 写清 site_admin 可在本网点提交转出申请（不新增 cus_perm 位）、商户管理员 `member:invite` 审批、直接 DELETE 对 site_admin 403。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/organization.md`（O-02/O-04） | O-02 流程 4「移除成员（最后一名管理员保护）」与关键规则写「移除成员=离职解绑=只解除组织 IAM 关系+删本地行」；controls 写「移除按钮」；O-04 只写邀请审批，无网点转出审批 | O-02：网点人员管理增加 site_admin「申请转出」单动作 → 商户管理员在 `申请/邀请管理 → 转出申请` 审批；审批前无解绑/删除；获批按审批时点身份重判：单身份=商户级开除（解绑商户及全部网点/技师能力清理），多身份=仅解绑申请网点；site_admin 直接 DELETE 被拒；商户管理员直接移除级联全部网点；保留 users 账户为顾客/可重新加入；补审计与通知。O-04 增加「转出申请不属于邀请申请，独立请求实体/审批入口，通知可直达 `/staff/invites`」说明。 | #3623 背景/核心修改：原「移除成员=离职解绑」与「网点管理员直接移除」冲突；必须改为转出申请审批口径 |
| `docs/cases/user-management.md`（移除成员/离职与删除账号、编辑员工切换归属网点段） | 写「移除成员（离职）= IAM unbind + 删本地行 + reconcileUserCache + 审计，谁能做=商户管理员」；未区分网点管理员提交转出申请与商户审批后单/多身份分流；未写商户直接移除级联 | 更新移除章节：网点管理员只能提交本网点转出申请（无法直接移除）；商户管理员审批：审批时点仅本网点一个身份→商户级开除（解绑商户+全部网点/技师能力，删除对应成员行，users 保留 active 可登录/可重新加入，审计 `OFFBOARD_MEMBER`），多身份→仅解除申请网点并保留其它网点/商户直属/维修师身份权限（审计 `SITE_MEMBER_TRANSFER_APPROVED`）；拒绝仅记录状态+通知；商户管理员直接 `DELETE /api/admin/merchants/:id/members/:uid` 同口径级联；`PUT /api/users/:id` 主动调岗流程不变仅注明与新流程无自动合并。 | 保持用例文档与实现/审计一致，避免旧「直接移除」口径被继续实现 |
| `docs/spec/api/api.md`（成员管理/邀请章节 + 商户移除 §12.3.5.4 + 网点成员角色段） | 仅写既有直接删除端点；无转出申请端点/状态机/错误码；商户直接移除未写级联；site_admin 直接删除未写 403 | 新增转出申请 API 契约（提交/网点列表/商户待办列表/待办数/详情/审批/拒绝；权限、请求响应字段、错误码、单/多身份判定、审计与通知）；更新 `DELETE /api/sites/:id/members/:uid`：site_admin → `403/40301` 固定文案，merchant_admin/system_admin 保留受控直接路径；更新 `DELETE /api/admin/merchants/:id/members/:uid`：级联商户 org + 全部网点 org + 技师回收、users 保留、`OFFBOARD_MEMBER`；`GET /api/sites/:id/members` 新增 transfer 状态字段；新增表 `site_member_transfer_requests` 字段/索引说明 | API 契约必须与实现一致；旧文档未覆盖转出申请，且商户移除级联口径缺失 |
| `docs/spec/ui/ui.md`（§2.25 删除/移除确认文案、§3.28.2 申请/邀请管理、§3.28.5 消息中心、§3.31 人员管理入口） | §2.25 网点移除成员文案「将移除其 {网点名} 员工身份，账户保留」；§3.28.2 仅邀请列表；§3.28.5 仅 3 类通知标签；§3.31 说内嵌 `SiteMemberManagement` 保留移除 | §2.25 增加网点管理员「申请转出」确认文案（审批前不解除、审批后按身份处理）与商户管理员审批结果预告文案；§3.28.2 增加「加入申请/转出申请」Tabs（默认加入申请 pending_approval 不变）、转出待办列表列与详情 Modal（当前身份列表+结果预告+同意转出/拒绝）、待审批徽标合计；§3.28.5 增加转出通知 4 类标签；§3.31 说明 `/staff` 网点成员管理对 site_admin 显示「申请转出/转出审批中/转出被拒绝」而非直接移除，中转中心/商户管理员直接移除保留 | UI 文档需描述新审批入口、按钮与身份展示，避免旧「移除」文案回归 |
| `docs/spec/permissions.md`（成员权限矩阵、member:invite 行、角色权限表） | 仅描述 `member:invite` 邀请审批与 `member:add` 免审批添加；未写网点转出申请权限边界；未写 site_admin 直接移除被禁 | 补充：site_admin 可在本网点对成员提交转出申请（无需新 cus_perm 位；仅限本网点且为 active site_admin），商户管理员持 `member:invite` 审批本商户转出申请且禁止自批/跨商户；网点直接 DELETE 对 site_admin 返回 `403/40301`；审计动作登记；不修改现有 bit 定义 | 权限矩阵与实现/文档一致，明确无新增权限位且越权拒绝 |

## 被翻转的既有断言

- `backend/handlers/site_member_owner_guard_3255_test.go:329-333` `TestSitePlainMemberUnaffected3255`：旧断言 `DELETE /api/sites/:id/members/:uid` 由 `testutil.MakeSiteAdmin`（business_role=site_admin）调用返回 `200`；新期望 `403` + `40301`，本地成员行保留、零 IAM 写（`SITE_PLAIN_REMOVE_STATUS=403`）。理由：#3623 要求网点管理员不能直接移除，必须走转出申请审批；更新测试注释并保留 PUT 改角色 200 断言。
- 文档化契约翻转（需 Core Update）：`docs/cases/organization.md:161-163`（移除成员=离职解绑 → site_admin 转出申请+审批分流；商户开除级联保持一致）、`docs/cases/user-management.md:196-206`（移除动作权限/结果/审计细化）、`docs/spec/api/api.md:539-549,8930`（网点直接删除对 site_admin 403；商户删除级联全网点+保留 users；新增转出申请契约）、`docs/spec/ui/ui.md:2059-2060,4349-4354,4383,4426`（移除按钮/文案→申请转出/审批详情/通知标签；默认邀请 tab 保持 `pending_approval`）、`docs/spec/permissions.md:135,245-246`（转出申请权限边界）。
- 既有自动化邀请测试不翻转：`frontend-pc/tests/siteMemberIA-3492.test.mjs` 的 `InviteManagement` 初值 `useState('pending_approval')`、标题 `INVITE_MANAGE_LABEL` 必须保留；`siteMemberEntry`/`siteMemberApplyWiring`/`deferredRolesWiring` 断言保持通过。`TestTechCapability3275SiteRemoveNegative` actor 为 merchant_admin（tid==oid OWNER）仍走受控直接移除 200；`TestSiteOwnerGuard3255` owner 目标仍由 #3255 守卫先返回 `403/40303`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 网点管理员提交转出申请：仅目标网点 site_admin、当前成员、去重、禁止直接移除，提交零副作用并通知 | `backend/handlers/site_member_transfer.go`、`backend/handlers/site_member.go`、`backend/handlers/site_member_transfer_3623_test.go` | 方法 POST；路径 `/api/sites/:id/members/:uid/transfer-requests`（handler `CreateSiteTransferRequest`）+ 既有 `DELETE /api/sites/:id/members/:uid` | site_admin 提交（201/pending）、重复提交（409/40900）、跨网点（403）、非成员（404）、merchant_admin 提交（403/40301）、site_admin 直接 DELETE（403/40301） | backend（Go handler + PG 测试库） | 提交返回 201/20100 status=pending；请求行 1 条；site_members 保留、users 未软删、IAM 写调用 0；重复/跨网点/非成员/非 site_admin 均拒绝且零新增行；site_admin 直接 DELETE 403/40301 且成员行保留、IAM 写 0；商户管理员+目标通知各 1 条 | `bash scripts/verify-3623.sh r1` → `docs/evidence/3623/R1-transfer-request.txt` |
| R2 商户管理员批准多身份转出仅解除申请网点并保留其它身份/权限/技师；拒绝仅记录状态并通知 | `backend/handlers/site_member_transfer.go`、`backend/handlers/site_member_transfer_3623_test.go` | 方法 POST；路径 `/api/admin/member-transfer-requests/:id/approve` 与 `/reject` | 目标=S1+S2 网点成员+merchant_staff 直属+active 技师；商户管理员批准；另请求拒绝 | backend（Go handler + PG 测试库） | 批准 200/20000；IAM unbind 恰为 S1 的 site_org_id 1 次、不含商户 org/S2 org；RemoveFunctionalRole 0 次；仅 S1 site_members 删除，S2/merchant_members/technician 保持 active；申请 approved scope=site_only result=multi；审计 `SITE_MEMBER_TRANSFER_APPROVED` details 含 request/operator/identity_result/identities/unbind_scope；申请人+目标通知存在；拒绝请求 status=rejected+reason、IAM 0、成员不变、审计 `SITE_MEMBER_TRANSFER_REJECTED` | `bash scripts/verify-3623.sh r2` → `docs/evidence/3623/R2-approve-multi-reject.txt` |
| R3 商户管理员批准单身份转出执行商户级开除：解绑商户+全部网点、清理本地成员、保留 users 为顾客、审计完整 | `backend/handlers/site_member_transfer.go`、`backend/handlers/merchant_member.go`、`backend/handlers/site_member_transfer_3623_test.go` | 方法 POST；路径 `/api/admin/member-transfer-requests/:id/approve`（单身份分支） | 目标仅 S1 一个网点身份、无其它身份/技师；商户管理员批准 | backend（Go handler + PG 测试库） | IAM unbind 覆盖 merchant.OrgID + S1 site_org_id 各 1 次、无第三 org；site_members 0、merchant_members 0；users 行保留 deleted_at nil/status active/role USER，无 IAM DeleteUser/停用调用；申请 approved scope=merchant_dismiss result=single；审计 `OFFBOARD_MEMBER` details 含 source=site_transfer_request/request_id/operator_id/identity_result=single/unbind_scope 全量/local_removed 计数 | `bash scripts/verify-3623.sh r3` → `docs/evidence/3623/R3-approve-single.txt` |
| R4 审批时点重判身份、过期成员/自批/跨商户拒绝、IAM 失败显式无半态、已解绑 404 重试幂等 | `backend/handlers/site_member_transfer.go`、`backend/services/iam_client.go`、`backend/handlers/site_member_transfer_3623_test.go` | 方法 POST；路径 `/api/admin/member-transfer-requests/:id/approve`（守卫/失败/重试） | 提交后增/删第二网点；目标审批前被移出；操作者=申请人；商户B审批商户A；IAM unbind 500；IAM unbind 404 | backend（Go handler + PG 测试库 + fake IAM） | 单→多：仅解绑 S1、S2 保留；多→单：走开除解绑商户+S1；stale 409/40910 IAM 0 请求仍 pending；自批 403/40303 零写；跨商户 403/40303 零写；IAM 500 → 502/50000 固定中文、成员行与请求不变、无成功审计；IAM 404 → 幂等完成审批与本地清理 | `bash scripts/verify-3623.sh r4` → `docs/evidence/3623/R4-identity-race-failures.txt` |
| R5 商户直接移除级联全部网点+技师回收+保留 users；后端编译与既有回归通过（含翻转测试） | `backend/handlers/merchant_member.go`、`backend/handlers/site_member_transfer.go`、`backend/handlers/site_member_owner_guard_3255_test.go`、`backend/handlers/site_member_transfer_3623_test.go` | 既有 `DELETE /api/admin/merchants/:id/members/:uid` + 既有 `DELETE /api/sites/:id/members/:uid` + `cd backend && go build ./...` + 定向既有回归 | 目标=merchant_member+S1/S2 site_members+active 技师；既有 owner/root/tech 回归 | backend（Go handler + PG 测试库） | 直接商户移除：IAM 先 RemoveFunctionalRole 再解绑商户 org+S1/S2 org；本地三表清理、技师 inactive、users 保留 active/role USER；审计 `OFFBOARD_MEMBER` source=merchant_member_remove；`go build ./...` exit 0；`TestRemoveMember_SharedTenant_OrgAnchorAndIAMUnbind_2250`/`TestTechCapability3275MemberRemove`/`TestTechCapability3275SiteRemoveNegative`/`TestSiteOwnerGuard3255`/`TestSitePlainMemberUnaffected3255`（翻转后 403）等定向回归 PASS | `bash scripts/verify-3623.sh r5` → `docs/evidence/3623/R5-merchant-cascade-regression.txt` |
| R6 PC 网点成员管理：site_admin 只见「申请转出」，提交走新端点不直删，显示审批中/被拒状态；中转/商户直接移除保留（真实 DOM 渲染） | `frontend-pc/src/components/SiteMemberManagement.jsx`、`scripts/verify-3623-ui.mjs` | `bash scripts/verify-3623.sh r6`（esbuild + headless Chromium DOM 断言，mock fetch） | site_admin 渲染成员列表（普通/待审批/被拒 3 行），点击申请转出+确认；另渲染中转中心 membersBase=/admin/transit-sites + system_admin | PC（headless Chromium DOM） | site_admin 页面存在「申请转出」按钮、无直接删除按钮；点击确认后新 create 端点 POST 恰 1 次、既有 DELETE 0 次；刷新 mock 后显示「转出审批中」且 pending 行不可重复提交、「转出被拒绝」及原因可见；中转/系统管理员保留「移除」且无「申请转出」 | `bash scripts/verify-3623.sh r6` → `docs/evidence/3623/R6-site-member-ui.txt` |
| R7 PC 商户管理员审批：邀请管理新增转出申请 Tab（默认邀请仍 pending_approval）、列表、详情展示全部关联身份与批准结果预告、同意/拒绝调用正确端点（真实 DOM 渲染） | `frontend-pc/src/pages/InviteManagement.jsx`、`frontend-pc/src/components/MemberTransferApproval.jsx`、`frontend-pc/src/services/api.js`、`scripts/verify-3623-ui.mjs` | `bash scripts/verify-3623.sh r7`（esbuild + headless Chromium DOM 断言，mock fetch） | merchant_admin 渲染 InviteManagement：默认邀请请求 `status=pending_approval`；切转出 Tab；点审批加载 multi 详情（S2/商户直属/维修师身份）与 single 详情；分别点同意转出确认、拒绝填原因 | PC（headless Chromium DOM） | 页面标题「申请/邀请管理」；Tabs「加入申请/转出申请」存在；默认仍发邀请 pending_approval 请求；转出列表显示申请网点/对象/状态；详情 Modal 显示目标、申请网点、全部 identities 中文标签、结果预告（multi=仅解除本网点/保留其余身份；single=商户级开除）；同意触发 approve POST 1 次（无 DELETE 成员调用）；拒绝弹窗提交 reason 且 reject POST body 含 reason；控制台错误集合为空 | `bash scripts/verify-3623.sh r7` → `docs/evidence/3623/R7-merchant-approval-ui.txt` |
| R8 PC 前端 ESLint（no-undef=0）、既有入口/邀请静态回归、node 测试与 fresh PC 构建通过 | `frontend-pc/src/components/SiteMemberManagement.jsx`、`frontend-pc/src/pages/InviteManagement.jsx`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/services/api.js`、`scripts/verify-3623.sh` | `bash scripts/verify-3623.sh r8`（ESLint + node --test + `npm run build`，经 heavy-run host 锁） | fix commit 后干净工作树；Node 可用；frontend-pc 依赖可用 | PC 前端构建 | ESLint exit 0 且 no-undef=0；既有 `siteMemberIA-3492`/`siteMemberEntry`/`deferredRolesWiring-2801`/`siteMemberApplyWiring-2939` node tests exit 0；`npm run build` exit 0 | `bash scripts/verify-3623.sh r8` → `docs/evidence/3623/R8-frontend-lint-build.txt` |
| R9 五篇核心/用例文档同步（organization/user-management/api/ui/permissions 新口径静态断言） | `docs/cases/organization.md`、`docs/cases/user-management.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md` | `bash scripts/verify-3623.sh r9`（`grep -F` 静态规则断言） | 修后树 | docs（Markdown 静态断言） | 每篇文档命中约定规则 token：organization 含申请转出+单/多身份分流+审批；user-management 含 site_admin 不能直移+单身份商户级开除+users 保留+审计；api 含新端点契约（路径/权限/响应/错误码）与既有直接端点更新；ui 含申请转出按钮/审批详情身份展示/通知标签；permissions 含 site_admin 转出申请无新权限位+商户管理员 member:invite 审批+直接 DELETE 403 | `bash scripts/verify-3623.sh r9` → `docs/evidence/3623/R9-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | handler+PG | 真实 Gin handler + testfixtures PG 测试库 + fake IAM，断言 201/409/403/404 与 DB/通知行 |
| R2 | handler+PG | 真实 approve/reject handler + PG + fake IAM 调用计数/路径断言 |
| R3 | handler+PG | 真实 approve handler 单身份分支 + PG 三表/用户行/审计断言 |
| R4 | handler+PG | 真实 approve handler 守卫/失败/幂等重试分支 + PG + fake IAM 500/404 |
| R5 | command+handler+PG | 新级联用例 + `go build ./...` + 既有定向回归 `-run`（含翻转断言） |
| R6 | render | PC headless Chromium 真实 DOM 渲染 SiteMemberManagement 两角色/中转分支并点击交互 |
| R7 | render | PC headless Chromium 真实 DOM 渲染 InviteManagement + MemberTransferApproval 列表/详情/approve/reject |
| R8 | command | PC ESLint + node --test 既有回归 + fresh `npm run build` |
| R9 | static | 五篇文档关键规则 `grep -F` 静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PG：商户 M（org=mo3623,tid=mt3623）、网点 S1(org=so1)/S2(org=so2)、站点 S1 管理员用户 A（site_members site_admin，IAMSub=subA）、目标 U（仅 S1 active 成员，IAMSub=subU）；fake IAM 计数 unbind/role/token 调用；actor site_admin of S1；重复提交/跨网点/非成员/merchant_admin 子用例；另用 site_admin actor 调既有删除端点（路径 `/api/sites/:id/members/:uid`，目标 S1/U，非 owner 目标） | `bash scripts/verify-3623.sh r1`（真实 handler `CreateSiteTransferRequest`/`RemoveMember` 路由） | `docs/evidence/3623/R1-transfer-request.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3623_CREATE_OK=1` `T3623_CREATE_NO_SIDE_EFFECT=1` `T3623_CREATE_DUPLICATE_409=1` `T3623_CREATE_CROSS_SITE_403=1` `T3623_CREATE_NONMEMBER_404=1` `T3623_CREATE_NON_SITE_ADMIN_403=1` `T3623_DIRECT_REMOVE_BLOCKED=1` `R1_GO_TEST_EXIT=0`；derived：请求行 1、site_members S1 行 1、IAM 写 0、通知 2 | 提交后 site_members 被删或 users 被软删或 IAM 写 >0 → NO_SIDE_EFFECT 0；重复/跨网点/非成员/非 site_admin 任一返回 2xx 或新增行 → 对应 token 0；site_admin DELETE 返回 200 或成员被删 → DIRECT_REMOVE_BLOCKED 0；测试 exit 非 0 → FAIL |
| R2 | PG：商户 M+mo、S1/S2、目标 U 同时 active site_members(S1+S2, roles site_member)、merchant_members(tenant=mo,merchant=M,role=merchant_staff,active)、technician_profiles(tenant=mo,active)；S1 site_admin 提交请求；merchant_admin actor（tid=org=mo, role OWNER）批准；另目标 V 仅 S1 提交后 reject(reason=「业务调整」) | `bash scripts/verify-3623.sh r2`（真实 `ApproveTransferRequest`/`RejectTransferRequest` handler 路由 + fake IAM） | `docs/evidence/3623/R2-approve-multi-reject.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3623_MULTI_APPROVE_OK=1` `T3623_MULTI_ONLY_SITE_UNBOUND=1` `T3623_MULTI_OTHER_IDENTITIES_KEPT=1` `T3623_MULTI_NO_TECH_REVOKE=1` `T3623_MULTI_AUDIT_COMPLETE=1` `T3623_MULTI_NOTIFY=1` `T3623_REJECT_NO_SIDE_EFFECT=1` `T3623_REJECT_AUDIT_NOTIFY=1` `R2_GO_TEST_EXIT=0`；derived：unbind 调用恰 1 次且 org=so1；S2/merchant_members/technician 状态保持 active；申请 status=approved decision_scope=site_only identity_result=multi；审计 details.unbind_scope 只含 so1；拒绝请求 status=rejected reason 保存、成员行不变、IAM 写 0 | 解绑商户 org/S2 org 或 RemoveFunctionalRole 调用 >0 → ONLY_SITE_UNBOUND/NO_TECH_REVOKE 0；S2 或 merchant_members 或 technician 被删/停用 → OTHER_IDENTITIES_KEPT 0；审计缺 request_id/operator/identity_result/unbind_scope → AUDIT_COMPLETE 0；拒绝产生 IAM 写或成员变化 → REJECT_NO_SIDE_EFFECT 0；测试 exit 非 0 → FAIL |
| R3 | PG：商户 M+mo、网点 S1(org=so1)、目标 U 仅 active site_members(S1, role site_member)、无其它 site/merchant_member/technician；S1 site_admin A 提交；merchant_admin actor 批准；fake IAM 记录 unbind/delete/deactivate 路径 | `bash scripts/verify-3623.sh r3`（真实 `ApproveTransferRequest` 单身份分支） | `docs/evidence/3623/R3-approve-single.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3623_SINGLE_APPROVE_OK=1` `T3623_SINGLE_UNBIND_SCOPE=1` `T3623_SINGLE_LOCAL_CLEANED=1` `T3623_SINGLE_USER_PRESERVED=1` `T3623_SINGLE_AUDIT_COMPLETE=1` `T3623_SINGLE_REQUEST_APPROVED=1` `R3_GO_TEST_EXIT=0`；derived：unbind org 集合恰 {mo,so1} 各 1 次；site_members 0、merchant_members 0；users 行存在 deleted_at IS NULL status=active role=USER；无 IAM DeleteUser/停用；申请 approved scope=merchant_dismiss result=single；审计 action=OFFBOARD_MEMBER 且 details.source=site_transfer_request/identity_result=single/unbind_scope 含 mo+so1/operator_id 非空 | 只解绑网点未解绑商户 org 或漏解绑 so1 → UNBIND_SCOPE 0；成员行残留或技师/直属未清 → LOCAL_CLEANED 0；users 被软删/status 非 active/role 非 USER 或调 IAM DeleteUser → USER_PRESERVED 0；审计缺 action/字段或非 OFFBOARD_MEMBER → AUDIT_COMPLETE 0；申请状态/scope/result 错 → REQUEST_APPROVED 0；测试 exit 非 0 → FAIL |
| R4 | PG + fake IAM：同一商户 M+mo、S1/S2（多场景）：① 请求后加 S2 成员；② 请求后删 S2 成员；③ 审批前删 S1 成员；④ request.requested_by=操作者本地 id；⑤ 商户 B 管理员审批商户 A 请求；⑥ unbind 返回 500；⑦ unbind 返回 404；各子用例独立种子/独立请求 | `bash scripts/verify-3623.sh r4`（真实 `ApproveTransferRequest` 守卫/失败/幂等路径） | `docs/evidence/3623/R4-identity-race-failures.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3623_REEVAL_TO_MULTI=1` `T3623_REEVAL_TO_SINGLE=1` `T3623_STALE_MEMBER_409=1` `T3623_SELF_APPROVAL_403=1` `T3623_CROSS_MERCHANT_403=1` `T3623_IAM_FAIL_500=1` `T3623_IAM_FAIL_NO_HALF_STATE=1` `T3623_UNBIND_404_IDEMPOTENT=1` `R4_GO_TEST_EXIT=0`；derived：① 仅解绑 S1、S2 保留；② 解绑 {mo,so1}；③ ④ ⑤ IAM 写 0 且成员行不变/请求状态不变；⑥ HTTP/业务错误显式非 2xx 且成员行/请求 pending/无成功审计；⑦ 最终 approved 且本地清理完成 | 提交时快照替代审批时重判 → REEVAL_* 0；过期成员被放行或产 IAM 写 → STALE_MEMBER_409 0；自批/跨商户被放行或产生写 → 对应 0；IAM 500 被吞成 200 或本地已删/请求已 approved → IAM_FAIL_* 0；404 重试失败 → UNBIND_404_IDEMPOTENT 0；测试 exit 非 0 → FAIL |
| R5 | PG：商户 M+mo、S1/S2、目标 U 有 merchant_members(M,role merchant_staff)+site_members(S1+S2)+technician_profiles(active)；merchant_admin actor 调既有 DELETE `/api/admin/merchants/:id/members/:uid`；fake IAM 记录 RemoveFunctionalRole 与 unbind 调用顺序/路径；修后树 fresh 构建与既有定向测试夹具 | `bash scripts/verify-3623.sh r5`（真实 `MerchantMemberHandler.RemoveMember` + `go build ./...` + 定向回归） | `docs/evidence/3623/R5-merchant-cascade-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3623_MERCHANT_REMOVE_CASCADE=1` `T3623_MERCHANT_REMOVE_TECH=1` `T3623_MERCHANT_REMOVE_USER_PRESERVED=1` `T3623_GO_BUILD_EXIT=0` `T3623_REGRESSION_EXIT=0`；derived：RemoveFunctionalRole 调用在第一次 unbind 之前且 code=repair_technician；unbind org 集合含 {mo,so1,so2}；本地三表清空/technician inactive；users active/role USER；审计 OFFBOARD_MEMBER source=merchant_member_remove；build exit 0；定向回归测试（含翻转后 `TestSitePlainMemberUnaffected3255`）exit 0 | 只解绑商户 org 漏网点 → CASCADE 0；未先回收技师能力或 RemoveFunctionalRole 失败被吞 → TECH 0；users 被软删 → USER_PRESERVED 0；build/任一回归失败 → *_EXIT 非 0 即 FAIL |
| R6 | PC headless Chromium：localStorage `user_business_role=site_admin`；mock 成员列表 3 行（普通 u1、pending_transfer u2、rejected_transfer u3）+ mock create 端点 20100；另中转场景 localStorage system_admin + membersBase=/admin/transit-sites；记录所有 fetch 调用 | `bash scripts/verify-3623.sh r6`（`node scripts/verify-3623-ui.mjs site_admin` 经 heavy-run） | `docs/evidence/3623/R6-site-member-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3623_SITE_ADMIN_TRANSFER_BTN=1` `UI3623_SITE_ADMIN_NO_DIRECT_DELETE=1` `UI3623_SITE_ADMIN_PENDING_TAG=1` `UI3623_SITE_ADMIN_REJECTED_TAG=1` `UI3623_TRANSIT_KEEPS_REMOVE=1` `R6_UI_EXIT=0`；DOM 断言：site_admin 行出现「申请转出」且无直接移除按钮；点击确认产生新 create 端点 POST 1 次、既有 DELETE 0 次；刷新后「转出审批中」可见且 pending 行无重复申请；「转出被拒绝」+原因可见；中转场景保留「移除」且无「申请转出」 | site_admin 直接 DELETE 被调用 >0 或页面仍有直接移除按钮 → NO_DIRECT_DELETE 0；无申请转出按钮 → TRANSFER_BTN 0；pending/被拒标签不显示 → 对应 0；中转场景丢失移除或出现申请转出 → TRANSIT_KEEPS_REMOVE 0；Chromium 缺失/错误/非 0 → FAIL |
| R7 | PC headless Chromium：localStorage `user_business_role=merchant_admin`；mock `/admin/invites?status=pending_approval` 返回 1 条邀请；mock transfer list 返回 pending 请求；mock detail multi（S2 网点员工 + 商户直属员工 + 维修师傅，predicted_outcome_text 仅解除本网点/保留其余身份）与 single（仅 S1，predicted_outcome_text 商户级开除）；mock approve 20000/reject 20000；记录 fetch 调用与 body | `bash scripts/verify-3623.sh r7`（`node scripts/verify-3623-ui.mjs merchant_admin` 经 heavy-run） | `docs/evidence/3623/R7-merchant-approval-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3623_TRANSFER_TAB=1` `UI3623_TRANSFER_DETAIL_IDENTITIES=1` `UI3623_TRANSFER_PREDICTED_MULTI=1` `UI3623_TRANSFER_PREDICTED_SINGLE=1` `UI3623_TRANSFER_APPROVE_CALL=1` `UI3623_TRANSFER_REJECT_CALL=1` `UI3623_INVITE_DEFAULT_PENDING=1` `R7_UI_EXIT=0`；DOM 断言：标题申请/邀请管理；Tabs 加入申请/转出申请；默认请求含 `/admin/invites` + `status=pending_approval`；转出列表显示网点/对象；详情 Modal 显示全部 identities 中文标签 + 对应结果预告；同意触发 approve POST 1 次且无 DELETE 成员；拒绝 POST body 含 reason；错误集合空 | 默认邀请不再请求 pending_approval 或标题不符 → INVITE_DEFAULT_PENDING 0；无转出 Tab/详情缺身份/预告错 → 对应 token 0；同意走 DELETE 或不调用 approve → APPROVE_CALL 0；拒绝无 reason → REJECT_CALL 0；Chromium 错误/非 0 → FAIL |
| R8 | PC 修后干净工作树（fix commit 后）；Node 可用；frontend-pc 依赖；ESLint 覆盖变更 6 文件；node --test 既有 4 套件；fresh `npm run build` | `bash scripts/verify-3623.sh r8`（ESLint + node --test + npm run build 经 heavy-run） | `docs/evidence/3623/R8-frontend-lint-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3623_PC_ESLINT_EXIT=0` `T3623_PC_ESLINT_UNDEF=0` `T3623_PC_NODE_TEST_EXIT=0` `T3623_PC_BUILD_EXIT=0`；derived：ESLint no-undef 计数 0；4 个既有 node test 文件 exit 0；PC build 产物生成且 exit 0 | ESLint 失败或 no-undef>0 → 对应 token 非 0；任一既有 node test 失败 → NODE_TEST_EXIT 非 0；PC build 失败 → BUILD_EXIT 非 0；测试 exit 非 0 → FAIL |
| R9 | 修后树五篇文档真身；`grep -F` 固定规则片段（每篇 ≥1 命中） | `bash scripts/verify-3623.sh r9`（静态 grep 断言） | `docs/evidence/3623/R9-docs-sync.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOC3623_ORG=1` `DOC3623_USER_MGMT=1` `DOC3623_API=1` `DOC3623_UI=1` `DOC3623_PERM=1` `R9_CMD_EXIT=0`；derived：每篇文档均含新口径关键句（见合同行） | 任一文档缺少对应规则句 → 对应 DOC token 为 0；测试 exit 非 0 → FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3623`，`contract-tokens.sh --verify` 断言；dirty 统计排除 `docs/evidence/3623` 与 `tmp`）。
- row count：每条产物恰好 1 个 `RESULT: PASS|FAIL` 尾行；合同 token 在对应产物内出现且值等于期望值；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 tokens 见合同 R1；R2 见 R2；R3 见 R3；R4 见 R4；R5 见 R5；R6 见 R6；R7 见 R7；R8 见 R8；R9 见 R9（名称逐字一致，禁止增删/改名）。
- language：用户可见文案逐字中文（如「申请转出」「转出审批中」「转出被拒绝」「转出申请」「加入申请」「申请/邀请管理」「仅解除」「商户级开除」）；禁止回显英文业务码作标签。
- title/section order：R6 断言 site_admin 行操作控件为「申请转出」而非直接删除，pending/rejected 状态 Tag 可见；R7 断言 Modal 中 `identities` 列表与 `predicted_outcome_text` 在批准按钮前可见；R7 默认邀请请求 `status=pending_approval` 必须保留。
- derived values：IAM unbind 调用集合/次数、RemoveFunctionalRole 顺序、三表行计数、users 行字段（deleted_at/status/role）、申请 scope/result、审计 details 字段、通知行数、UI fetch 调用计数/body。
- provenance：全部产物在 fix commit 之后、干净工作树生成（`dirty=false`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit，`checks_applied` 包含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3623.sh r1` | `docs/evidence/3623/R1-transfer-request.txt` | `T3623_CREATE_OK=1` `T3623_CREATE_NO_SIDE_EFFECT=1` `T3623_CREATE_DUPLICATE_409=1` `T3623_CREATE_CROSS_SITE_403=1` `T3623_CREATE_NONMEMBER_404=1` `T3623_CREATE_NON_SITE_ADMIN_403=1` `T3623_DIRECT_REMOVE_BLOCKED=1` `R1_GO_TEST_EXIT=0` | 同左 | 提交后解绑/删成员/软删 users 或 IAM 写 >0；重复/跨网点/非成员/非 site_admin 任一 2xx 或新增行；site_admin 直接 DELETE 返回 200 或成员被删；测试 exit 非 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3623.sh r2` | `docs/evidence/3623/R2-approve-multi-reject.txt` | `T3623_MULTI_APPROVE_OK=1` `T3623_MULTI_ONLY_SITE_UNBOUND=1` `T3623_MULTI_OTHER_IDENTITIES_KEPT=1` `T3623_MULTI_NO_TECH_REVOKE=1` `T3623_MULTI_AUDIT_COMPLETE=1` `T3623_MULTI_NOTIFY=1` `T3623_REJECT_NO_SIDE_EFFECT=1` `T3623_REJECT_AUDIT_NOTIFY=1` `R2_GO_TEST_EXIT=0` | 同左 | 解绑商户/S2 org 或技师回收调用>0；S2/merchant_members/technician 被删或停用；审计缺 request/operator/identity_result/identities/unbind_scope；拒绝产生 IAM 写或成员变化；测试 exit 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3623.sh r3` | `docs/evidence/3623/R3-approve-single.txt` | `T3623_SINGLE_APPROVE_OK=1` `T3623_SINGLE_UNBIND_SCOPE=1` `T3623_SINGLE_LOCAL_CLEANED=1` `T3623_SINGLE_USER_PRESERVED=1` `T3623_SINGLE_AUDIT_COMPLETE=1` `T3623_SINGLE_REQUEST_APPROVED=1` `R3_GO_TEST_EXIT=0` | 同左 | 解绑范围不覆盖商户 org+S1 org；成员行残留或直属/技师未清；users 被软删或非 active/USER 或调 IAM DeleteUser；审计非 OFFBOARD_MEMBER 或缺 source/request_id/operator/identity_result/unbind_scope；申请状态或 scope/result 错；测试 exit 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3623.sh r4` | `docs/evidence/3623/R4-identity-race-failures.txt` | `T3623_REEVAL_TO_MULTI=1` `T3623_REEVAL_TO_SINGLE=1` `T3623_STALE_MEMBER_409=1` `T3623_SELF_APPROVAL_403=1` `T3623_CROSS_MERCHANT_403=1` `T3623_IAM_FAIL_500=1` `T3623_IAM_FAIL_NO_HALF_STATE=1` `T3623_UNBIND_404_IDEMPOTENT=1` `R4_GO_TEST_EXIT=0` | 同左 | 用提交时快照替代审批时重判；过期成员被放行或产 IAM 写；自批/跨商户放行或产生写；IAM 500 被吞为 200 或本地已删/请求已 approved；IAM 404 重试失败；测试 exit 非 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3623.sh r5` | `docs/evidence/3623/R5-merchant-cascade-regression.txt` | `T3623_MERCHANT_REMOVE_CASCADE=1` `T3623_MERCHANT_REMOVE_TECH=1` `T3623_MERCHANT_REMOVE_USER_PRESERVED=1` `T3623_GO_BUILD_EXIT=0` `T3623_REGRESSION_EXIT=0` | 同左 | 商户移除未级联全部网点；技师未先回收或 RemoveFunctionalRole 顺序错；users 被软删或 role 非 USER；`go build ./...` 或既有定向回归（含 `TestSitePlainMemberUnaffected3255` 翻转后）任一失败即 FAIL | dev |
| R6 | `bash scripts/verify-3623.sh r6` | `docs/evidence/3623/R6-site-member-ui.txt` | `UI3623_SITE_ADMIN_TRANSFER_BTN=1` `UI3623_SITE_ADMIN_NO_DIRECT_DELETE=1` `UI3623_SITE_ADMIN_PENDING_TAG=1` `UI3623_SITE_ADMIN_REJECTED_TAG=1` `UI3623_TRANSIT_KEEPS_REMOVE=1` `R6_UI_EXIT=0` | 同左 | 渲染后 site_admin 仍有直接移除按钮或点击触发既有 DELETE；无申请转出按钮；提交后不显示转出审批中或 pending 行可重复提交；被拒行不显示原因；中转场景丢失移除或出现申请转出；Chromium 缺失/页面错误/非 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3623.sh r7` | `docs/evidence/3623/R7-merchant-approval-ui.txt` | `UI3623_TRANSFER_TAB=1` `UI3623_TRANSFER_DETAIL_IDENTITIES=1` `UI3623_TRANSFER_PREDICTED_MULTI=1` `UI3623_TRANSFER_PREDICTED_SINGLE=1` `UI3623_TRANSFER_APPROVE_CALL=1` `UI3623_TRANSFER_REJECT_CALL=1` `UI3623_INVITE_DEFAULT_PENDING=1` `R7_UI_EXIT=0` | 同左 | 默认邀请不再请求 pending_approval 或标题不符；无转出 Tab/列表；详情未显示全部身份或结果预告错误（multi/single）；同意未调 approve POST 或调用 DELETE 成员；拒绝未带 reason 调 reject；Chromium 错误/非 0 即 FAIL | dev |
| R8 | `bash scripts/verify-3623.sh r8` | `docs/evidence/3623/R8-frontend-lint-build.txt` | `T3623_PC_ESLINT_EXIT=0` `T3623_PC_ESLINT_UNDEF=0` `T3623_PC_NODE_TEST_EXIT=0` `T3623_PC_BUILD_EXIT=0` | 同左 | ESLint 失败或 no-undef>0；任一既有 node test 失败；`npm run build` 失败；命令 exit 非 0 即 FAIL | dev |
| R9 | `bash scripts/verify-3623.sh r9` | `docs/evidence/3623/R9-docs-sync.txt` | `DOC3623_ORG=1` `DOC3623_USER_MGMT=1` `DOC3623_API=1` `DOC3623_UI=1` `DOC3623_PERM=1` `R9_CMD_EXIT=0` | 同左 | 任一文档缺新口径规则句（申请转出/单多身份分流/审批/保留 users/审计/权限/UI 控件/通知标签/新端点契约）→ 对应 DOC token 为 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3623/R1-transfer-request.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R2-approve-multi-reject.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R3-approve-single.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R4-identity-race-failures.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R5-merchant-cascade-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R6-site-member-ui.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R7-merchant-approval-ui.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R8-frontend-lint-build.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3623/R9-docs-sync.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3623 正文（已按 Endpoint Table Rule 将裸 PUT 路径修正为 `PUT /api/users/:id`，正文 `## 核心修改` 保留）；② 现有实现事实见 §0 F1–F12（`SiteMemberManagement`、`site_member.go`、`merchant_member.go`、`member_invite_2114.go`、`technician_capability.go`、`models.go`、`db.go`、`migrations`、docs 行号）；③ IAM 主体/解绑/能力回收 = `services.IAMClient.UnbindUserFromOrganizationWithToken` / `resolveIAMSub` / `revokeTechnicianCapability` / `services.RemoveFunctionalRole`；④ 商户解析唯一实现 = `merchantForSite`；⑤ 身份/角色口径 = `services.DirectMerchantRole` / `services.DeriveRoles` / `reconcileUserCache`；⑥ UI 角色来源 = `frontend-pc/src/utils/businessRole.js::readCachedBusinessRole`。
- **差异核对（开工即做）**：`git fetch origin --prune`（失败按 INFRA 记录不静默）；`git grep -n -E 'SiteMemberTransferRequest|site_member_transfer|member-transfer' -- backend frontend-pc docs` 应保持 0 命中（确认无他人先落地）；`git grep -n 'SiteMemberManagement' -- frontend-pc/src` 核对三处调用方；`git grep -n 'RemoveMember' -- backend/handlers/*_test.go` 核对既有断言/翻转范围；若发现语义冲突或他人已实现等价功能 → 写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入拒绝规则**：路径 `:id/:uid` 非 UUID → `400/40001`（沿用 `hasSiteAccess`/参数校验，不把原值拼进 uuid 查询）；请求 id 不存在 → `404/40404`；状态非 pending → `409/40910`；目标非本网点成员/已过期 → `409/40910`（创建时 `404/40400` 或 `409` 语义固定为测试期望）；商户解析 0 行/≥2 行歧义 → `400/40002` fail-closed；跨商户审批 → `403/40303`；无 `iam_sub` 按既有 `resolveIAMSub` 行为显式 IAM 错误（500/502）；任何 IAM 失败不得吞错/返回 200；通知失败仅日志不影响主流程；测试/证据命令非 0 或出现自检失败结论 → 对应行 FAIL，禁止伪造 token。
- **工具预检**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:go,code:js,api-contract,doc,migration,ui" --files "...（见头部）" --list` 已运行（结果见头部，含 WARN 处理）；`bash scripts/api-endpoint-check.sh --check docs/evidence/3623/plan.md` 应 `UNKNOWN=0 && TOTAL>0`（新端点采用「方法 X；路径」写法，既有端点全部已在 `backend/main.go`）；实现前运行 `bash ~/.config/opencode/scripts/contract-tokens.sh --plan docs/evidence/3623/plan.md --checklist` 与 `--lint-plan`；`bash ~/.config/opencode/scripts/plan-lint.sh --issue 3623 docs/evidence/3623/plan.md`；重命令由 `/work` 通过 `heavy-run.sh --scope host` 单条持锁执行；`scripts/verify-3623.sh` 必须 source `scripts/verify-lib.sh` + `verify_lib_finish 3623`，自检异常计入 failures；**light 边界**：本 analyze 未运行 go/npm/make/pre-ready/worktree。
- **工具/扫描盲区**：headless Chromium DOM 夹具不执行真实后端/数据库（由 R1–R5 fake IAM+PG 覆盖接口契约；R6/R7 mock fetch 覆盖 UI 交互与文案）；不覆盖中转中心其它页面、H5/weapp 页面（本单不改）；迁移部分唯一索引在 `testfixtures` CreateTable 不自动创建，测试以 handler 查重 + 正式库迁移索引兜底，R5 fresh PG 测试库运行验证模型/表可建；真实 IAM 404/403 细节由 fake IAM 覆盖两类路径（notfound 幂等 vs 500 显式失败）；通知微信通道 stub 不测真实投递。
- **核心文档一致性扫描**：按 `AGENTS.md` `## Core Documents` 核对；本单修改 `docs/cases/organization.md`、`docs/cases/user-management.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`（见 `## Core Update`），先改文档再改代码；`docs/spec/features.md` / `docs/topics/iam/iam.md`（外部 symlink）/微信与 H5 差异文档不涉及；`[Core Update Required]` 已在计划标注。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 实体选型：新建专用表 `site_member_transfer_requests` 与模型，不复用 `staff_invites`（避免邀请唯一索引/状态机/审批动作混用） | Architect | 已锁定：迁移 `20261218002`（含 `notifications.type` 扩至 `VARCHAR(64)`）+ model + 校验登记 + 测试夹具表；R1–R5 走新表 | 若 Owner 要求并入 staff_invites → 回 Architect 重写计划 |
| D2 | 身份判定口径：审批时点实时查询本商户 active 身份（site_members 全部网点 + DirectMerchantRole 的 merchant_members + active technician_profiles）；排除申请网点后无其它身份=single→商户级开除，有任一其它身份=multi→仅解绑申请网点；shadow merchant_members 不计身份但开除时清理 | Architect | 已锁定：R2 multi（S2/直属/技师保留）、R3 single（全开除）、R4 提交后身份变化重判；请求快照只作展示/审计 | 若产品要求 shadow/直属/技师不计多身份 → 回 Architect 改判定与测试 |
| D3 | IAM 失败/重试语义：技师回收先于解绑；unbind 404 sentinel 视为幂等已解绑，其余错误显式 500/502；本地成员/请求/审计单事务；重试跳过已解绑 org 并补齐本地；禁止静默吞错 | Architect | 已锁定：R4 ⑥⑦ 断言显式失败无半态 + 404 幂等重试；R2 确认 multi 不回收技师 | 若要求自动补偿日志/外部队列 → 另立 Follow-up，不扩大本单 |
| D4 | 既有直接移除端点：site_admin 调 `DELETE /api/sites/:id/members/:uid` → `403/40301` 零写（owner 目标仍保留 #3255 403/40303 前置）；merchant_admin/system_admin 直接路径保留受控；`DELETE /api/admin/merchants/:id/members/:uid` 改为共享 helper 级联全部网点+技师回收+保留 users；中转端点不变 | Architect | 已锁定：R1 直接移除被拒、R5 商户级联与既有回归、R6 中转保留移除；既有 `TestSitePlainMemberUnaffected3255` 断言翻转在本节声明 | 若要求所有直接路径删除 → 回 Architect 重定范围 |
| D5 | API/权限：新增 7 个端点（见 §1.2；严格写作「方法 X；路径」）；site_admin 申请人须为目标网点 active site_admin；商户管理员审批须同商户且 `business_role=merchant_admin`、禁止自批；不新增 cus_perm 位（审批沿用 `member:invite`）；跨商户/跨网点 `403/40303` | Architect | 已锁定：R1/R4 权限负例；`docs/spec/api/api.md` 与 `permissions.md` 按此写；现有 `member:invite` bit 30 不变 | 若需 system_admin 代批/新权限位 → 另立 Issue，按 Owner 决策 |
| D6 | 前端分支：`SiteMemberManagement` 仅在 `membersBase=/sites` 且 `business_role=site_admin` 显示「申请转出」/待审批/被拒状态；merchant_admin/system_admin/中转保留既有直接移除；`InviteManagement` 新增转出申请 Tab 且默认加入申请 `pending_approval` 不变；通知中心新增 4 类标签；StaffManagement 徽标合计两类待审批 | Architect | 已锁定：R6/R7 真实 DOM 断言 + R8 既有静态回归 | 若要求 merchant_admin 也从 SiteMemberManagement 提交申请（禁止自批冲突）→ 回 Architect |
| D7 | 文档先行：`[Core Update Required]` 按 `## Core Update` 五篇文档先改；`docs/spec/features.md`/IAM symlink/H5-weapp 差异文档不动；`api.md` 新端点完整写法在路由注册后同步 | Architect | 已锁定：R9 静态断言五篇；Work Summary 需列 core-update 核对 | 文档口径冲突 → 回 Architect 更新计划 |
| D8 | 迁移/启动登记：`20261218002` up/down（`20261218001` 已被并发合入的 #3622 `20261218001_repair_service_adjust_type_3622` 占用，本单使用 `20261218002`，大于当前最大 `20261218001`；不修改 #3622 迁移文件）、`defaultMigrationArtifacts`（3 条）、`modelsToValidate`、`testfixtures.allTables` 全登记；同批 `notifications.type` `VARCHAR(20)`→`VARCHAR(64)`（`models.Notification.Type` 同步，down 回退 `VARCHAR(20)` + `USING LEFT(type, 20)`）；不回填历史行、不改其它历史表结构 | Architect | 已锁定：R5 fresh 测试库建表/构建；Files 列迁移与 db.go/testfixtures | 需要历史数据回填 → 另立 ops Issue 且需 Owner 授权 |
| D9 | `target_semantics` 权威：本单以「网点管理员只能申请转出→商户管理员审批按审批时点身份分流」为目标口径；当前「网点直接移除/仅解除本网点」为 `historical_baseline`，仅作旧状态对照，不作为验收期望 | Architect | 已锁定：矩阵/合同全部写目标期望；`TestSitePlainMemberUnaffected3255` 显式翻转 | 若需保留旧行为分支 → 回 Architect 重新裁定 |
| D10 | `WARN:CHECK_UNKNOWN_TAG enhancement` 属 Issue 流程标签（非 code/api/doc 特征），无额外检查模块；`WARN:CHECK_CAP` 未选模块按头部 `SKIP:CHECK_NOT_SELECTED` 内联步骤承担；不修改 `~/.config/opencode` 脚本 | Architect | 已锁定：头部 selector 记录 + 无新检查模块 | 若需新增检查模块 → 另立 opencode Issue |

## Out of Scope

- 不改造「删除账号」（IAM 全局删除/停用）与 `POST /api/admin/user-management/:id/mark-deleted` 的规则；仍仅系统管理员/平台管理路径可执行，本单只保证转出/开除保留 users 账户为顾客、不调用 IAM DeleteUser/停用。
- 不改造既有成员「添加/邀请」流程（`docs/cases/member-invitation-v2.md`、`staff_invites` 状态机/审批/二维码/合并），转出申请使用独立表与端点；不修改 `POST /api/sites/:id/members/apply`、既有邀请审批端点（如 `POST /api/admin/invites/:id/approve` 等）、`POST /api/admin/merchants/:id/invites` 行为。
- 不改主动调岗 `PUT /api/users/:id`（site_id 变更）流程本身，不增加与转出申请的自动去重/联动（审批时点重判已覆盖调岗导致的身份变化）；不新增 H5/weapp 页面/导航/文案。
- 不改中转中心成员端点 `DELETE /api/admin/transit-sites/:id/members/:user_id` 及对应改角色端点与中转页面既有管理动作；中转中心继续使用受控直接移除。
- 不改商户 owner 转让/所有权、最后负责人保护、#3255 owner 守卫、#3275 技师能力回收既有规则（仅复用/接入）；不改 `member:invite`/`member:add` 权限定义与新权限位；不实现 system_admin 代批。
- 不对历史 `site_members`/`merchant_members`/`technician_profiles`/`users` 做数据回填或批量修复；不删除/改写既有 `staff_invites` 数据；不处理遗留中转/平台员工移除流程。
- 不修改共享校验器（`plan-lint`/`api-endpoint-check`/`pre-ready-check` 等）与 `~/.config/opencode` 脚本；不做预生产/生产部署或真机验证（部署/人工验收阶段另记）。

### Files（变更文件清单）

实现：

- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20261218002_site_member_transfer_requests_3623.up.sql`
- `backend/database/migrations/20261218002_site_member_transfer_requests_3623.down.sql`
- `backend/main.go`
- `backend/services/iam_client.go`
- `backend/handlers/site_member_transfer.go`
- `backend/handlers/site_member.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/testfixtures/db.go`
- `backend/handlers/site_member_transfer_3623_test.go`
- `backend/handlers/site_member_owner_guard_3255_test.go`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/components/SiteMemberManagement.jsx`
- `frontend-pc/src/components/MemberTransferApproval.jsx`
- `frontend-pc/src/pages/InviteManagement.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/components/NotificationCenter.jsx`
- `scripts/verify-3623.sh`
- `scripts/verify-3623-ui.mjs`

文档：

- `docs/cases/organization.md`
- `docs/cases/user-management.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/permissions.md`

证据产物：

- `docs/evidence/3623/plan.md`
- `docs/evidence/3623/evidence.json`
- `docs/evidence/3623/pre-ready-3623.json`
- `docs/evidence/3623/R1-transfer-request.txt`
- `docs/evidence/3623/R2-approve-multi-reject.txt`
- `docs/evidence/3623/R3-approve-single.txt`
- `docs/evidence/3623/R4-identity-race-failures.txt`
- `docs/evidence/3623/R5-merchant-cascade-regression.txt`
- `docs/evidence/3623/R6-site-member-ui.txt`
- `docs/evidence/3623/R7-merchant-approval-ui.txt`
- `docs/evidence/3623/R8-frontend-lint-build.txt`
- `docs/evidence/3623/R9-docs-sync.txt`

### Workload

- Size: L
- Basis: 新增 1 模型 + 1 迁移（`20261218002` up/down，含 `notifications.type` VARCHAR(20)→VARCHAR(64) 宽度扩展）+ 1 新后端 handler 文件 + 修改 4 个既有后端文件/测试夹具 + 既有测试翻转 + 5 个前端文件（1 新组件）+ 1 个 UI harness + 1 个证据 runner + 5 篇文档 + 9 条证据产物（含 PG 测试库/fake IAM/headless Chromium 渲染/构建）
- Confidence: high

*Model: DeepSeek V4.1 Flash 1214*


