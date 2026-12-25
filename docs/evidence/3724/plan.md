## Accepted Plan (Rev 1)

Issue: #3724 — [Follow-up of #3623][Bug][PC] 转出申请通过/拒绝通知缺少目标成员与网点信息（且去处理未直达转出申请 Tab）
Checks-Index: v1

Tags: bug, code:go, code:js, api-contract, doc, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,api-contract,doc,ui" --files "backend/handlers/site_member_transfer.go,backend/handlers/site_member_transfer_3724_test.go,frontend-pc/src/utils/notificationRoute.js,frontend-pc/src/pages/InviteManagement.jsx,frontend-pc/src/components/NotificationCenter.jsx,frontend-pc/tests/notificationRoute-3724.test.mjs,scripts/verify-3724-ui.mjs,scripts/verify-3724.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/organization.md,docs/evidence/3724/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、迁移、前端诊断、呈现契约等由本文只读核对与 R1–R4 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go build`、`go test`、`npm`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点生成。
> **light 边界**：本单不改数据库结构/迁移，不改 API 路由注册；仅修改既有 handler 通知文案/action_type、PC 通知路由纯函数与邀请管理 Tab URL 同步，并补测试与文档。
> **端点写法**：本单不新增/不修改任何 API 路由；涉及既有端点一律写方法 + 路径（`POST /api/admin/member-transfer-requests/:id/approve` 等已在 `backend/main.go:504-505,540` 与 `bash scripts/api-endpoint-check.sh --extract` 确认注册）。实现不改路由表。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md`（§网点成员转出申请，L557-586：现写 `member_transfer_application` action_type=`invite_manage` 直达 `/staff/invites`，未规定审批结果通知内容/action_type）、`docs/spec/ui/ui.md`（§3.28.2 `/staff/invites` Tabs 默认加入申请未定义 `?tab=` 深链；§3.28.5 PC 消息中心 L4437-4439 现写 `action_type=invite_manage` → 跳 `/staff/invites` 且转出通知统一列在标签中）、`docs/cases/organization.md`（L318 写通知动作 `invite_manage` 可直达 `/staff/invites` 的转出申请 Tab，与实际未带 tab 不符）、`docs/spec/features.md`/`docs/spec/permissions.md`/`README.md`（无相关条目，不改）、`docs/topics/iam/iam.md`（外部 symlink，不改）、`docs/cases/h5-weapp-differences.md`（本单未改移动端，无新增差异）。现状与 Issue 期望冲突：Issue 正文无 `## Core Update` / `## 核心修改`，按既有先例（#3673/#3679/#3690）以 `[Core Update Required]` 处理：先按下方 `## Core Update` 修订 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/organization.md`，再改代码/测试。

## 0. 现状与根因（只读核对，baseline `main` `14d0839fb` / `VERSION=1.0.145`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 创建转出申请通知正文已含网点名 + 目标名（`网点「%s」申请将 %s ...`），目标通知仅含网点名 | `backend/handlers/site_member_transfer.go:455-460` | 对比基线：申请通知有主体，但目标 requested 通知未含目标名 |
| F2 | 通过通知 `notifyTransferApproved` 标题固定「转出申请已通过」，正文固定两句（商户级开除/仅解除网点），未拼入目标成员姓名与网点名；`action="invite_manage"` | `backend/handlers/site_member_transfer.go:935-952` | Issue 现象：多条审批结果无法区分是谁/哪个网点；PC `invite_manage` → `/staff/invites` |
| F3 | 拒绝通知标题固定「转出申请被拒绝」，正文固定「商户管理员已拒绝转出申请」+ reason，未拼入目标成员姓名与网点名；`action_type="invite_manage"` | `backend/handlers/site_member_transfer.go:1025-1036` | 同上；发给申请人（site_admin）与目标成员 |
| F4 | `resolveNotificationRoute` 把 `action_type==='invite_manage'` 无条件映射到 `/staff/invites`（不带 tab），未按 `type` 区分转出申请/审批结果/邀请申请 | `frontend-pc/src/utils/notificationRoute.js:33-41` | 商户管理员点转出申请通知落入「加入申请」Tab；site_admin/目标成员点结果通知落 `/staff/invites` 被 `ProtectedRoute`（`member:invite`）拦截 → 权限拒绝页 |
| F5 | `/staff/invites` 路由要求 `cusPermCodes: ['member:invite']`；`site_admin`/`site_member` 不含该权限（商户管理员默认持有）。`InviteManagement` 的 `activeTab` 本地 state 固定初始 `'invites'`，无 URL 参数读取/同步 | `frontend-pc/src/App.jsx:770`；`frontend-pc/src/config/menuPermissions.js:119-122`；`frontend-pc/src/pages/InviteManagement.jsx:44,211-213` | 无 `?tab=transfer` 深链；审批结果通知对申请人/目标无操作可做，展示「去处理」具有误导性 |
| F6 | PC 通知展示逻辑：仅 `route || action_type==='staff_invite'` 时展示「· 去处理」；点击先标已读再跳 `route` | `frontend-pc/src/components/NotificationCenter.jsx:73-82,136-141` | 若 `resolveNotificationRoute` 对结果通知返回 `null`，则不展示「去处理」且点击只标已读不跳转；需回归验证不清空 `staff_invite` 提示 |
| F7 | 既有 #3623 测试只统计通知行数，不断言通知标题/正文/action_type/路由；PC 既有 `notificationRoute-3656.test.mjs` 只覆盖 repair 与裸 `invite_manage`；#3623 UI 证据未覆盖消息中心点击 | `backend/handlers/site_member_transfer_3623_test.go:335-336,459-479`；`frontend-pc/tests/notificationRoute-3656.test.mjs`；`scripts/verify-3623-ui.mjs` | 需要后端内容/action/recipient 断言 + PC 路由纯函数测试 + 真实 DOM 渲染（通知中心点击 + 邀请管理 `?tab=transfer`） |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. `member_transfer_approved` / `member_transfer_rejected` 标题或正文必须包含目标成员姓名 + 申请网点名（如「张利 · 卡丹萨西铁营」）及审批结果/拒绝原因 | 后端新增 `transferNotificationSubject`（复用 `services.ResolveDisplayName` 工作场景口径：组织昵称 → 姓名 → 用户名，空则回退 phone/email/id）解析网点名与目标成员展示名；通过通知标题 `转出申请已通过：<目标> · <网点>`、正文 `商户管理员已同意「<网点>」成员 <目标> 的转出申请：<商户级开除/仅解除网点结果>`；拒绝通知标题 `转出申请被拒绝：<目标> · <网点>`、正文 `商户管理员已拒绝「<网点>」成员 <目标> 的转出申请` + `：<reason>`（有原因时）；R1 逐条断言标题/正文/原因 |
| 2. 通知对申请人（网点管理员）与目标成员均语义清晰，能从多条通知中区分具体是谁 | 同一文案发给申请人（`RequestedBy`）与目标（`UserID`），均以「网点 + 成员」第三人称主体描述；申请通知（商户管理员）与 requested 通知（目标）同样包含网点名 + 目标名；R1 断言两类收件人均收到且内容含主体 |
| 3. 核对「去处理」跳转：应直达 `/staff/invites?tab=transfer`（或有权限页面），不得落到「加入申请」Tab 或权限拒绝页；已完结通过/拒绝通知不展示误导性「去处理」 | `resolveNotificationRoute` 按 `type` 优先分流：`member_transfer_application` → `/staff/invites?tab=transfer`；`member_transfer_requested/approved/rejected` 为信息通知返回 `null`（不展示「去处理」、点击不跳转，避免 site_admin/目标成员进无权限页面）；其余 `invite_manage`（邀请申请）保持 `/staff/invites`；通过通知 `action_type` 改为 `info`（申请通知保持 `invite_manage`）。`InviteManagement` 读取/同步 `?tab=transfer`（缺省/非法回退 `invites`，切换 Tab 用 `replace` 更新 URL）；R2 DOM 覆盖商户管理员点击转出申请通知 → 转出 Tab、site_admin 点击结果通知不跳转无权限页、邀请通知保持直达、Tab 深链/默认/非法/切换同步 |
| 4. 补后端通知内容断言 + 前端路由/渲染测试 | R1 新增 `backend/handlers/site_member_transfer_3724_test.go`（真实 handler + PG + fake IAM，断言 application/requested/approved single/approved multi/rejected 的标题/正文/action_type/收件人/组织昵称口径）；R2 新增 `scripts/verify-3724-ui.mjs`（esbuild + headless Chromium 真实 DOM 渲染 NotificationCenter + InviteManagement，断言点击路由、无「去处理」、无权限页、`?tab=transfer` 深链/Tab 切换）；R3 新增 `frontend-pc/tests/notificationRoute-3724.test.mjs` 并跑 ESLint + fresh build + 既有 node 回归 |

## Core Update（[Core Update Required]，先文档后代码）

1. `docs/spec/api/api.md`（§网点成员转出申请，L557-586）：
   - 提交转出申请副作用：`member_transfer_application`（发给商户管理员，`action_type=invite_manage`，`ref_type=site_member_transfer_request`，PC 消息中心直达 `/staff/invites?tab=transfer`）；`member_transfer_requested`（发给目标用户，`action_type=info`，不展示「去处理」）；通知标题/正文包含目标成员姓名与申请网点名。
   - 审批同意/拒绝：`member_transfer_approved` / `member_transfer_rejected` 通知申请人+目标，`action_type=info`（信息通知，不展示「去处理」/不跳转）；标题/正文必须包含目标成员姓名 + 申请网点名 + 审批结果（商户级开除/仅解除申请网点身份）或拒绝原因。
2. `docs/spec/ui/ui.md`（§3.28.2 申请/邀请管理子页与 §3.28.5 PC 消息中心，L4405-4407,4437-4439）：
   - §3.28.2 Tabs 补充：`/staff/invites?tab=transfer` 深链直达「转出申请」Tab（缺省/非法 `tab` 回退「加入申请」）；切换 Tab 同步 URL query（`replace`，不新增历史项）。
   - §3.28.5 下拉列表/动作直达补充：#3724 转出通知类型标签保留；通知文案须含目标成员姓名 + 申请网点名；`type=member_transfer_application` → 跳 `/staff/invites?tab=transfer`（转出申请 Tab）；`member_transfer_requested`/`member_transfer_approved`/`member_transfer_rejected` 不展示「去处理」、点击不跳转；`action_type=invite_manage` 的邀请申请仍跳 `/staff/invites`。
3. `docs/cases/organization.md`（L318 关键规则）：
   - 修正转出通知说明：`member_transfer_application` 直达 `/staff/invites?tab=transfer`；`member_transfer_requested`/`member_transfer_approved`/`member_transfer_rejected` 为信息通知（`action_type=info`，不展示「去处理」）；标题/正文包含目标成员姓名 + 申请网点名以及审批结果/拒绝原因。

## 1. 实现设计（实现前锁定）

### 1.1 后端通知主体/文案/action_type（`backend/handlers/site_member_transfer.go`）

- 新增 helper（文件内、紧邻通知函数）：
  ```go
  func transferNotificationSubject(idb *gorm.DB, req models.SiteMemberTransferRequest) (siteName, targetName string)
  ```
  - `siteName`：查 `sites.name WHERE id=req.SiteID`（空则回退 `req.SiteID`）；`targetName`：查 `users(id,name,username,nickname,phone,email) WHERE id=req.UserID`，经 `lookupTenantNickname(idb, req.TenantID, req.UserID)` 取组织昵称，调用 `services.ResolveDisplayName(user, orgNickname, services.AudienceStaff)`（唯一展示名解析，#3299），空时回退 `firstNonEmpty(user.Phone, user.Email, user.ID)`，仍空回退 `req.UserID`。查询失败只回退 ID，不因通知失败阻断审批主流程（与既有 `services.Notify` 失败仅日志一致）。
- `CreateSiteTransferRequest`（L455-460）：
  - 使用 `siteName, targetName := transferNotificationSubject(idb, req)` 生成 `content := fmt.Sprintf("网点「%s」申请将 %s 从本网点转出，等待审批", siteName, targetName)`；`NotifyMerchantAdmins(... type member_transfer_application ..., "invite_manage", &actionData)` 保持不变（actionData `{"request_id":"..."}`）。
  - 目标通知 `member_transfer_requested` 正文改为 `fmt.Sprintf("网点「%s」已提交成员 %s 的转出申请，等待商户管理员审批", siteName, targetName)`，`action_type` 由 `"invite_manage"` 改为 `"info"`（无需目标操作，避免其点击落权限拒绝页）。
- `notifyTransferApproved`（L935-952）：
  - `siteName, targetName := transferNotificationSubject(idb, req)`；`title := fmt.Sprintf("转出申请已通过：%s · %s", targetName, siteName)`。
  - `content`：`transferScopeMerchantDismiss` → `fmt.Sprintf("商户管理员已同意「%s」成员 %s 的转出申请：已执行商户级开除，账号保留为顾客", siteName, targetName)`；否则 → `fmt.Sprintf("商户管理员已同意「%s」成员 %s 的转出申请：已解除申请网点身份，其它身份保留", siteName, targetName)`。
  - 发给 `req.RequestedBy`（非空）与 `req.UserID`（非空），`type=member_transfer_approved`，`action_type="info"`（原 `invite_manage` 移除）。
- `RejectTransferRequest`（L1025-1036）：
  - `siteName, targetName := transferNotificationSubject(idb, req)`；`title := fmt.Sprintf("转出申请被拒绝：%s · %s", targetName, siteName)`；`content := fmt.Sprintf("商户管理员已拒绝「%s」成员 %s 的转出申请", siteName, targetName)`，`reason != ""` 时追加 `"：" + reason`。
  - 发给 `req.RequestedBy` 与 `req.UserID`，`type=member_transfer_rejected`，`action_type="info"`。
- 不改：审批/拒绝业务语义、审计、IAM 调用、路由、DB 字段；不新增通知类型；`member_transfer_application` action_type 保持 `invite_manage`。

### 1.2 PC 通知路由（`frontend-pc/src/utils/notificationRoute.js`）

- 新增常量 `export const TRANSFER_INFO_TYPES = Object.freeze(['member_transfer_requested', 'member_transfer_approved', 'member_transfer_rejected'])`。
- `resolveNotificationRoute(item)` 按顺序：
  1. `type = typeof item.type === 'string' ? item.type.trim() : ''`；
  2. `type === 'member_transfer_application'` → `/staff/invites?tab=transfer`（待商户管理员审批，直达转出申请 Tab）；
  3. `TRANSFER_INFO_TYPES.includes(type)` → `null`（信息通知：不展示「去处理」、点击只标已读不跳转；兼容修复前 DB 中旧 `action_type=invite_manage` 行）；
  4. `actionType === 'invite_manage'` → `/staff/invites`（邀请申请等保持 #2114/#3656 行为）；
  5. 既有 repair service 分支与 `null` 回退保持不变。
- 不改变 `parseActionData` / `REPAIR_SERVICE_ACTIONS` 语义；既有 `notificationRoute-3656.test.mjs` 断言全部保持通过。

### 1.3 PC 邀请管理 Tab 深链（`frontend-pc/src/pages/InviteManagement.jsx`）

- 引入 `useSearchParams`（`react-router-dom`）；移除 `const [activeTab, setActiveTab] = useState('invites')`。
- `const [searchParams, setSearchParams] = useSearchParams()`；`const activeTab = searchParams.get('tab') === 'transfer' ? 'transfer' : 'invites'`（缺省/非法 `tab` 回退 `invites`）。
- 切换处理：
  ```js
  const handleTabChange = (key) => {
    const next = new URLSearchParams(searchParams)
    if (key === 'transfer') next.set('tab', 'transfer')
    else next.delete('tab')
    setSearchParams(next, { replace: true })
  }
  ```
  `<Tabs activeKey={activeTab} onChange={handleTabChange} ...>`；保留默认 `status='pending_approval'`、标题 `INVITE_MANAGE_LABEL`、Tabs label「加入申请」「转出申请」、列表请求逻辑不变。`NotificationCenter.jsx` 仅更新顶部注释记录 #3724 路由分流，保留展示/点击逻辑（route 非空显示「去处理」，`staff_invite` 提示保持）。

### 1.4 后端测试（新增 `backend/handlers/site_member_transfer_3724_test.go`）

- 夹具契约：`db := testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)`；复用同包既有 `seedTransferWorld3623` / `addTarget` / `transferRouter3623` / `submitTransfer3623` / `newTransferIAMFake3623`（不新建 `gorm.Open`/局部 DDL/TRUNCATE，满足 `scripts/check-test-fixtures.sh`）；将 `w.site1ID` 名称更新为 `卡丹萨西铁营`。
- `TestSiteTransferNotifyContent3724`（真实路由提交/审批/拒绝 + 查询 `notifications` 表）：
  - 子场景 A（单身份批准）：目标 `张利`（仅 site1）→ 提交申请 → 断言 `member_transfer_application`（给商户管理员，`action_type=invite_manage`，正文含 `卡丹萨西铁营` 与 `张利`）与 `member_transfer_requested`（给目标，正文含 `卡丹萨西铁营` 与 `张利`，`action_type=info`）→ 商户管理员 approve → 断言 `member_transfer_approved` 给申请人 `w.siteAdmin.ID` 与目标 `target.ID` 各 1 条，标题含 `张利` 与 `卡丹萨西铁营`，正文含 `商户级开除` 与 `账号保留为顾客`，`action_type=info`，`ref_type=site_member_transfer_request`。
  - 子场景 B（多身份批准）：目标 `李四`（site1+site2，加 `merchant_members` 行）→ 提交后 approve → 断言申请人+目标均收到 `member_transfer_approved`，标题含 `李四` 与 `卡丹萨西铁营`，正文含 `解除申请网点身份` 与 `其它身份保留`，`action_type=info`。
  - 子场景 C（拒绝）：目标 `王五`（仅 site1）→ 提交后 reject reason `业务调整` → 断言申请人+目标均收到 `member_transfer_rejected`，标题含 `王五` 与 `卡丹萨西铁营`，正文含 `王五`、`卡丹萨西铁营`、`业务调整`，`action_type=info`。
  - 子场景 D（组织昵称）：目标 `赵六`（仅 site1）+ `models.TenantUserProfile{TenantID: w.merchantOrg, UserID: target.ID, Nickname: "西铁营-赵师傅"}` → 提交申请 → 断言商户管理员通知正文含 `西铁营-赵师傅` 且不含 `赵六`（证明按 `AudienceStaff` 解析组织昵称优先，`services.ResolveDisplayName` 唯一实现）；`action_type=invite_manage`。
  - 输出 `t.Logf` tokens：`T3724_APPLY_SUBJECT_OK=1`、`T3724_REQUESTED_SUBJECT_OK=1`、`T3724_APPROVE_SINGLE_SUBJECT_OK=1`、`T3724_APPROVE_MULTI_SUBJECT_OK=1`、`T3724_REJECT_SUBJECT_OK=1`、`T3724_REJECT_REASON_IN_CONTENT=1`、`T3724_ACTION_OK=1`、`T3724_RECIPIENTS_OK=1`、`T3724_ORG_NICKNAME_USED=1`；失败路径用 `assert.True` 报错。
- 既有 #3623 测试不改断言（仅按通知行数断言，仍成立）。

### 1.5 前端测试

- `frontend-pc/tests/notificationRoute-3724.test.mjs`（node --test，import `resolveNotificationRoute` / `TRANSFER_INFO_TYPES`）：
  - `member_transfer_application`（`action_type=invite_manage` 或 `info`、`ref_type=site_member_transfer_request`）→ `/staff/invites?tab=transfer`；
  - `TRANSFER_INFO_TYPES` 精确含 3 类；`member_transfer_requested/approved/rejected` 在旧 `action_type=invite_manage` 与新 `info` 下均返回 `null`（负例：审批结果通知不得再跳 `/staff/invites`）；
  - `invite_application` + `invite_manage` 及裸 `{action_type:'invite_manage'}` → `/staff/invites`；
  - repair 通知（`repair_svc_quote`/`ref_type=repair_service`）路由保持不变、未知 action 返回 `null`；
  - 输出 `T3724_ROUTE_APP_TRANSFER=1`、`T3724_ROUTE_INFO_NULL=1`、`T3724_ROUTE_INVITE_LEGACY=1`、`T3724_ROUTE_REPAIR_REGRESSION=1`。
- `scripts/verify-3724-ui.mjs`（esbuild bundle + headless Chromium 真实 DOM 渲染，复用 `verify-3656-ui.mjs` 的 `findChrome`/`runChromium` 结构；Chromium 缺失 exit 2 不得 PASS）：
  - 场景 `notif_app`（merchant_admin 权限，mock `/api/notifications` 含 `member_transfer_application` + `action_type=invite_manage`，正文含 `张利 · 卡丹萨西铁营`）：打开铃铛 → 列表项显示「去处理」→ 点击 → location 变为 `/staff/invites?tab=transfer`、`/api/notifications/<id>/read` POST ≥1、无 JS 错误。
  - 场景 `notif_info`（site_admin 权限，无 `member:invite`，mock 列表含 `member_transfer_approved`/`member_transfer_rejected`/`member_transfer_requested` 且保留旧 `action_type=invite_manage` 三行）：打开铃铛 → 三项均不显示「去处理」→ 逐项点击 → location 保持 `/`（不跳 `/staff/invites` 权限拒绝页）、无 JS 错误。
  - 场景 `notif_invite`（merchant_admin，`invite_application` + `invite_manage`）：显示「去处理」→ 点击 → `/staff/invites`（#2114 回归）。
  - 场景 `tab_transfer`（merchant_admin，MemoryRouter initialEntries `['/staff/invites?tab=transfer']` 渲染 `InviteManagement`，mock invites/transfer APIs）：`.ant-tabs-tab-active` 文本为 `转出申请`、发起 `/admin/member-transfer-requests?status=pending` 请求。
  - 场景 `tab_default`（`/staff/invites`）：active tab `加入申请`、请求 `/admin/invites?status=pending_approval`。
  - 场景 `tab_invalid`（`/staff/invites?tab=bogus`）：active tab `加入申请`。
  - 场景 `tab_click`（`/staff/invites` 点击「转出申请」Tab）：location 变为 `/staff/invites?tab=transfer`、active tab `转出申请`。
  - 输出 tokens（全部为 1 才 exit 0）：`UI3724_NOTIF_APP_GO_HANDLE`、`UI3724_NOTIF_APP_ROUTE_TRANSFER`、`UI3724_NOTIF_INFO_NO_GO_HANDLE`、`UI3724_NOTIF_INFO_NO_NAV`、`UI3724_NOTIF_INVITE_ROUTE_STILL`、`UI3724_TAB_DEEPLINK_TRANSFER`、`UI3724_TAB_DEFAULT_INVITES`、`UI3724_TAB_INVALID_FALLBACK`、`UI3724_TAB_CLICK_SYNC_URL`、`UI3724_NO_JS_ERRORS`。

### 1.6 证据 runner（新增 `scripts/verify-3724.sh`）

- 结构复用 `scripts/verify-3679.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3724`；`verify_lib_dirty` 排除 `docs/evidence/3724` 与 `tmp`；支持 `r1|r2|r3|r4|all`；重命令经 `heavy-run.sh --scope host` 单条持锁；result 由 `verify_lib_finish 3724` 对账（token 唯一源 = `docs/evidence/3724/plan.md`）。
  - `r1`：`cd backend && heavy go build ./...`（`R1_GO_BUILD_EXIT=0`）+ `cd backend && heavy go test ./handlers -run '^TestSiteTransferNotifyContent3724$' -count=1 -v -timeout 10m`（`R1_GO_TEST_EXIT=0`），从日志提取 `T3724_*` 全 9 个 token=1；写 `docs/evidence/3724/R1-backend-notify-content.txt`。测试库 env 复用 `verify-3656.sh` 的 `go_env`（`TUNELOOP_TEST_DB=tuneloop_test_3724`，`POSTGRES_*` 默认 127.0.0.1:15433）。
  - `r2`：Node 运行 `heavy node scripts/verify-3724-ui.mjs`，从输出提取 `UI3724_*` 10 个 token=1 与 `R2_UI_EXIT=0`；写 `docs/evidence/3724/R2-pc-notif-tab-dom.txt`。
  - `r3`：`cd frontend-pc && heavy node --test tests/notificationRoute-3724.test.mjs tests/notificationRoute-3656.test.mjs tests/siteMemberIA-3492.test.mjs`（提取 `T3724_ROUTE_*` 4 个 token=1、`T3724_PC_NODE_TEST_EXIT=0`）→ `heavy ./node_modules/.bin/eslint src/utils/notificationRoute.js src/pages/InviteManagement.jsx src/components/NotificationCenter.jsx`（`T3724_PC_ESLINT_EXIT=0`、`T3724_PC_ESLINT_UNDEF=0`）→ `heavy npm run build`（`T3724_PC_BUILD_EXIT=0`）→ `R3_CMD_EXIT=0`；写 `docs/evidence/3724/R3-pc-route-tests-build.txt`。
  - `r4`：文档静态断言（`grep -F`）：`docs/spec/api/api.md` 含 `/staff/invites?tab=transfer` 与 `member_transfer_application`（`DOC3724_API_ROUTE=1`）、含 `action_type=info` 与 `不展示「去处理」`（`DOC3724_API_INFO_ACTION=1`）、含 `目标成员姓名` 与 `申请网点名`（`DOC3724_API_SUBJECT=1`）；`docs/spec/ui/ui.md` 含 `?tab=transfer`（`DOC3724_UI_TAB_QUERY=1`）、含 `不展示「去处理」`（`DOC3724_UI_INFO_NO_GO=1`）、含 `目标成员姓名` 与 `申请网点名`（`DOC3724_UI_SUBJECT=1`）；`docs/cases/organization.md` 含 `/staff/invites?tab=transfer`（`DOC3724_CASE_ROUTE=1`）、含 `目标成员姓名` 与 `申请网点名`（`DOC3724_CASE_SUBJECT=1`）；`R4_CMD_EXIT=0`；写 `docs/evidence/3724/R4-docs-sync.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3724/plan.md`（与本评论一致）、`evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `pre-ready-3724.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 转出通知标题/正文包含目标成员姓名 + 申请网点名 + 审批结果/原因；申请人+目标均收到；申请通知 action_type=invite_manage、requested/approved/rejected=info；组织昵称按工作场景口径 | `backend/handlers/site_member_transfer.go`、`backend/handlers/site_member_transfer_3724_test.go` | `bash scripts/verify-3724.sh r1`（真实 handler `CreateSiteTransferRequest`/`ApproveTransferRequest`/`RejectTransferRequest` 路由 + `cd backend && go build ./...` + `go test -run '^TestSiteTransferNotifyContent3724$'`） | 单身份批准（张利/卡丹萨西铁营）、多身份批准（李四）、拒绝含原因（王五/业务调整）、组织昵称（赵六→西铁营-赵师傅） | backend（Go handler + PG 测试库 + fake IAM） | 申请通知正文含网点名+目标名且 action_type=invite_manage；requested 通知含网点名+目标名且 action_type=info；approved single/multi 标题/正文含主体与对应结果文本、action_type=info；rejected 标题/正文含主体与 reason、action_type=info；申请人+目标各 1 条；组织昵称优先；编译 exit 0 | `bash scripts/verify-3724.sh r1` → `docs/evidence/3724/R1-backend-notify-content.txt` |
| R2 PC 消息中心转出申请通知 DOM 渲染点击直达 `/staff/invites?tab=transfer`；审批结果/requested 通知不显示「去处理」且不跳转（site_admin 无权限安全）；邀请通知保持 `/staff/invites`；邀请管理 `?tab=transfer` 深链/默认/非法/切换同步 URL | `frontend-pc/src/utils/notificationRoute.js`、`frontend-pc/src/pages/InviteManagement.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`scripts/verify-3724-ui.mjs` | `bash scripts/verify-3724.sh r2`（esbuild + headless Chromium 真实 DOM 渲染 NotificationCenter / InviteManagement，mock fetch） | merchant_admin 点击 `member_transfer_application`；site_admin 点击 legacy `action_type=invite_manage` 的 approved/rejected/requested；merchant_admin 点击 `invite_application`；InviteManagement 路径 `/staff/invites?tab=transfer`、`/staff/invites`、`?tab=bogus`、点击转出 Tab | PC（headless Chromium DOM） | 转出申请通知项显示「去处理」，点击后 location=`/staff/invites?tab=transfer` 且已读 POST；结果/requested 三项均无「去处理」，点击后 location 保持 `/`（无权限拒绝页）；邀请通知点击 `/staff/invites`；`?tab=transfer` active tab=转出申请并发 transfer list；默认/非法 active tab=加入申请并发 invites `status=pending_approval`；点击转出 Tab 后 URL 同步 `?tab=transfer`；无 JS 错误 | `bash scripts/verify-3724.sh r2` → `docs/evidence/3724/R2-pc-notif-tab-dom.txt` |
| R3 PC 通知路由纯函数测试回归（新 3724 + 既有 3656/3492 node tests）、ESLint（no-undef=0）与 fresh PC build | `frontend-pc/src/utils/notificationRoute.js`、`frontend-pc/src/pages/InviteManagement.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/tests/notificationRoute-3724.test.mjs` | `bash scripts/verify-3724.sh r3`（`node --test` + ESLint + `npm run build`，经 heavy-run host 锁） | fix commit 后干净工作树；Node 与 frontend-pc 依赖可用 | PC 前端（Node 测试 + 构建） | `notificationRoute-3724` 与既有 3656/3492 node tests exit 0；ESLint exit 0 且 no-undef=0；fresh `npm run build` exit 0 | `bash scripts/verify-3724.sh r3` → `docs/evidence/3724/R3-pc-route-tests-build.txt` |
| R4 核心/案例文档同步（API、UI、organization）静态断言 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/organization.md` | `bash scripts/verify-3724.sh r4`（`grep -F` 静态规则断言） | 修后树 | docs（Markdown 静态断言） | api.md 含转出通知 route/action_type=info/主体要求；ui.md 含 `?tab=transfer`、信息通知不展示「去处理」、主体要求；organization.md 含 `/staff/invites?tab=transfer` 与主体要求；全部 DOC token=1 | `bash scripts/verify-3724.sh r4` → `docs/evidence/3724/R4-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | handler+PG | 真实 Gin handler + testfixtures PG 测试库 + fake IAM，断言通知标题/正文/action_type/收件人/组织昵称口径 + `go build ./...` |
| R2 | render | PC headless Chromium DOM 真实渲染 NotificationCenter 与 InviteManagement，点击通知项与 Tab 切换，断言 location/active tab/无「去处理」/无权限页 |
| R3 | command | PC `node --test` 路由纯函数与既有回归 + ESLint（no-undef=0）+ fresh `npm run build` |
| R4 | static | 三篇文档关键规则 `grep -F` 静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PG：`seedTransferWorld3623` 商户+site1 改名 `卡丹萨西铁营`+site2；目标 A `张利` 仅 site1；目标 B `李四` site1+site2+merchant_members；目标 C `王五` 仅 site1；目标 D `赵六` 仅 site1 + `tenant_user_profiles(nickname=西铁营-赵师傅)`；fake IAM；actor site_admin/merchant_admin | `bash scripts/verify-3724.sh r1`（真实 `CreateSiteTransferRequest`/`ApproveTransferRequest`/`RejectTransferRequest` 路由 + `go build ./...`） | `docs/evidence/3724/R1-backend-notify-content.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3724_APPLY_SUBJECT_OK=1` `T3724_REQUESTED_SUBJECT_OK=1` `T3724_APPROVE_SINGLE_SUBJECT_OK=1` `T3724_APPROVE_MULTI_SUBJECT_OK=1` `T3724_REJECT_SUBJECT_OK=1` `T3724_REJECT_REASON_IN_CONTENT=1` `T3724_ACTION_OK=1` `T3724_RECIPIENTS_OK=1` `T3724_ORG_NICKNAME_USED=1` `R1_GO_BUILD_EXIT=0` `R1_GO_TEST_EXIT=0`；derived：两种审批结果正文/标题含 `张利`/`李四` + `卡丹萨西铁营` + 对应结果句；拒绝含 `王五` + `卡丹萨西铁营` + `业务调整`；D 正文含 `西铁营-赵师傅` 且不含 `赵六` | 标题/正文缺目标名或网点名（旧固定文案）→ 对应 `*_SUBJECT_OK=0`；拒绝原因丢失 → `REJECT_REASON_IN_CONTENT=0`；审批结果/requested action_type 仍 invite_manage → `ACTION_OK=0`；申请人或目标未收到通知 → `RECIPIENTS_OK=0`；组织昵称未优先 → `ORG_NICKNAME_USED=0`；编译/测试非 0 → `*_EXIT` 非 0 |
| R2 | Chromium headless DOM：merchant_admin/site_admin localStorage 权限；mock `/api/notifications` 列表（application + legacy info 三类 + invite_application）与 markRead；mock `/admin/invites`、`/admin/member-transfer-requests`、pending-count；MemoryRouter 路径 `/staff/invites?tab=transfer`、`/staff/invites`、`?tab=bogus` | `bash scripts/verify-3724.sh r2`（`node scripts/verify-3724-ui.mjs` 经 heavy-run） | `docs/evidence/3724/R2-pc-notif-tab-dom.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3724_NOTIF_APP_GO_HANDLE=1` `UI3724_NOTIF_APP_ROUTE_TRANSFER=1` `UI3724_NOTIF_INFO_NO_GO_HANDLE=1` `UI3724_NOTIF_INFO_NO_NAV=1` `UI3724_NOTIF_INVITE_ROUTE_STILL=1` `UI3724_TAB_DEEPLINK_TRANSFER=1` `UI3724_TAB_DEFAULT_INVITES=1` `UI3724_TAB_INVALID_FALLBACK=1` `UI3724_TAB_CLICK_SYNC_URL=1` `UI3724_NO_JS_ERRORS=1` `R2_UI_EXIT=0`；DOM 断言：转出通知项含「去处理」且点击后 location `/staff/invites?tab=transfer`；site_admin 三结果通知项均不含「去处理」且点击后 location 仍 `/`；邀请通知点击 `/staff/invites`；InviteManagement active tab 随 URL 正确且切换同步 query；错误集合空 | 结果通知仍显示「去处理」或跳 `/staff/invites` → `INFO_NO_GO_HANDLE`/`INFO_NO_NAV` 0；转出申请通知落 `/staff/invites` 或「加入申请」→ `APP_ROUTE_TRANSFER`/`TAB_DEEPLINK_TRANSFER` 0；邀请通知不再跳 `/staff/invites` → `INVITE_ROUTE_STILL` 0；默认/非法 tab 未回退 → 对应 0；点击 Tab URL 未同步 → `TAB_CLICK_SYNC_URL` 0；Chromium 缺失/JS 错误/非 0 → FAIL |
| R3 | PC 修后干净工作树；Node；frontend-pc 依赖；ESLint 覆盖 3 个变更源文件；node --test 新 3724 + 既有 3656/3492；fresh `npm run build` | `bash scripts/verify-3724.sh r3`（node --test + ESLint + npm run build 经 heavy-run） | `docs/evidence/3724/R3-pc-route-tests-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3724_ROUTE_APP_TRANSFER=1` `T3724_ROUTE_INFO_NULL=1` `T3724_ROUTE_INVITE_LEGACY=1` `T3724_ROUTE_REPAIR_REGRESSION=1` `T3724_PC_NODE_TEST_EXIT=0` `T3724_PC_ESLINT_EXIT=0` `T3724_PC_ESLINT_UNDEF=0` `T3724_PC_BUILD_EXIT=0` `R3_CMD_EXIT=0`；derived：4 个路由 token 全 1；no-undef 计数 0；build exit 0 | 路由旧行为（application 无 tab、info 仍跳 invites）→ 对应 ROUTE token 0；既有 node test 回归失败 → NODE_TEST_EXIT 非 0；ESLint 失败或 no-undef>0；PC build 失败；命令非 0 |
| R4 | 修后树三篇文档真身；`grep -F` 固定规则片段（每篇 ≥3 命中） | `bash scripts/verify-3724.sh r4`（静态 grep 断言） | `docs/evidence/3724/R4-docs-sync.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOC3724_API_ROUTE=1` `DOC3724_API_INFO_ACTION=1` `DOC3724_API_SUBJECT=1` `DOC3724_UI_TAB_QUERY=1` `DOC3724_UI_INFO_NO_GO=1` `DOC3724_UI_SUBJECT=1` `DOC3724_CASE_ROUTE=1` `DOC3724_CASE_SUBJECT=1` `R4_CMD_EXIT=0` | 任一文档缺转出通知 route/info action/主体要求或 `?tab=transfer` 说明 → 对应 DOC token 0；任一 grep 失败或命令非 0 即 FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3724`，`contract-tokens.sh --verify` 断言；dirty 统计排除 `docs/evidence/3724` 与 `tmp`）。
- row count：每条产物恰好 1 个 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 tokens 见合同 R1；R2 见 R2；R3 见 R3；R4 见 R4（名称逐字一致，禁止增删/改名）。
- language：用户可见文案逐字中文（「转出申请已通过」「转出申请被拒绝」「商户级开除」「账号保留为顾客」「已解除申请网点身份，其它身份保留」「去处理」「加入申请」「转出申请」）；文档断言使用原词 `目标成员姓名`、`申请网点名`、`action_type=info`、`不展示「去处理」`、`/staff/invites?tab=transfer`。
- title/section order：标题格式固定 `<标题>：<目标成员名> · <申请网点名>`；正文先「网点/成员」主体再结果/原因；拒绝原因以 `：` 分隔。
- derived values：通知收件人数量（申请→商户管理员≥1，requested→目标 1，approved/rejected→申请人与目标各 1）；`action_type` 值（application=`invite_manage`，其余=`info`）；UI location 精确字符串（`/staff/invites?tab=transfer`、`/staff/invites`、`/`）；active tab 文本精确中文；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`。
- provenance：全部产物在 fix commit 之后、干净工作树生成（`dirty=false`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit，`build` 含 commit 短码；`checks_applied` 含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`api-path-check.md`、`contract-check.md`；`docs/evidence/3724/plan.md` 与 Accepted Plan 评论一致。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3724.sh r1` | `docs/evidence/3724/R1-backend-notify-content.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3724_APPLY_SUBJECT_OK=1` `T3724_REQUESTED_SUBJECT_OK=1` `T3724_APPROVE_SINGLE_SUBJECT_OK=1` `T3724_APPROVE_MULTI_SUBJECT_OK=1` `T3724_REJECT_SUBJECT_OK=1` `T3724_REJECT_REASON_IN_CONTENT=1` `T3724_ACTION_OK=1` `T3724_RECIPIENTS_OK=1` `T3724_ORG_NICKNAME_USED=1` `R1_GO_BUILD_EXIT=0` `R1_GO_TEST_EXIT=0` | 同左 | 标题/正文缺目标名或网点名；拒绝原因丢失；审批结果/requested action_type 仍为 invite_manage；申请人或目标漏发；组织昵称未优先；编译或测试非 0 → 对应 token 反向即 FAIL | dev |
| R2 | `bash scripts/verify-3724.sh r2` | `docs/evidence/3724/R2-pc-notif-tab-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI3724_NOTIF_APP_GO_HANDLE=1` `UI3724_NOTIF_APP_ROUTE_TRANSFER=1` `UI3724_NOTIF_INFO_NO_GO_HANDLE=1` `UI3724_NOTIF_INFO_NO_NAV=1` `UI3724_NOTIF_INVITE_ROUTE_STILL=1` `UI3724_TAB_DEEPLINK_TRANSFER=1` `UI3724_TAB_DEFAULT_INVITES=1` `UI3724_TAB_INVALID_FALLBACK=1` `UI3724_TAB_CLICK_SYNC_URL=1` `UI3724_NO_JS_ERRORS=1` `R2_UI_EXIT=0` | 同左 | 结果通知仍显示「去处理」或跳转权限页；转出申请通知未带 tab；邀请通知跳转回归；Tab 深链/默认/非法/切换 URL 不正确；Chromium 缺失/JS 错误/非 0 → 对应 token 反向即 FAIL | dev |
| R3 | `bash scripts/verify-3724.sh r3` | `docs/evidence/3724/R3-pc-route-tests-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`T3724_ROUTE_APP_TRANSFER=1` `T3724_ROUTE_INFO_NULL=1` `T3724_ROUTE_INVITE_LEGACY=1` `T3724_ROUTE_REPAIR_REGRESSION=1` `T3724_PC_NODE_TEST_EXIT=0` `T3724_PC_ESLINT_EXIT=0` `T3724_PC_ESLINT_UNDEF=0` `T3724_PC_BUILD_EXIT=0` `R3_CMD_EXIT=0` | 同左 | 路由纯函数旧行为或回归失败；任一 node test 非 0；ESLint 失败或 no-undef>0；PC build 失败；命令非 0 → 对应 token 反向即 FAIL | dev |
| R4 | `bash scripts/verify-3724.sh r4` | `docs/evidence/3724/R4-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC3724_API_ROUTE=1` `DOC3724_API_INFO_ACTION=1` `DOC3724_API_SUBJECT=1` `DOC3724_UI_TAB_QUERY=1` `DOC3724_UI_INFO_NO_GO=1` `DOC3724_UI_SUBJECT=1` `DOC3724_CASE_ROUTE=1` `DOC3724_CASE_SUBJECT=1` `R4_CMD_EXIT=0` | 同左 | 任一文档缺转出通知 route/info/主体要求或 `?tab=transfer` 说明；任一 grep 失败 → 对应 token 反向即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3724/R1-backend-notify-content.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3724/R2-pc-notif-tab-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3724/R3-pc-route-tests-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3724/R4-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 审批通过通知只显示固定文案，收件人不知道转出谁/哪个网点 | 商户管理员 approve 单/多身份请求后，检查 `notifications` 表中 `member_transfer_approved` | `notifyTransferApproved` 用固定 `title`/`content`，未查目标用户/网点名，未用展示名解析 | #3623 测试只 Count 通知行数，不断言标题/正文内容 | 同一函数发给申请人与目标两份；`CreateSiteTransferRequest` 申请通知已有主体但 requested 通知仅网点名 | Handler 新增 `transferNotificationSubject`（复用 `services.ResolveDisplayName` 工作场景口径）+ 通过文案拼入 `<目标> · <网点>` 与结果句 | R1 `T3724_APPROVE_SINGLE_SUBJECT_OK=1`/`T3724_APPROVE_MULTI_SUBJECT_OK=1`（旧实现得 0，因为缺姓名/标题固定） | R1 断言标题/正文含主体与结果句；#3299 展示名解析复用避免个人昵称泄露 |
| 审批拒绝通知只显示固定文案 + 原因，无法区分多条拒绝 | 商户管理员 reject 时填写 reason | `RejectTransferRequest` 固定 `content := "商户管理员已拒绝转出申请"`，未拼目标/网点 | 同上，既有测试未读 `content` | 申请人与目标两份拒绝通知 | Handler 拼入 `网点和目标成员` 主体 + `：reason`；标题也带主体 | R1 `T3724_REJECT_SUBJECT_OK=1`、`T3724_REJECT_REASON_IN_CONTENT=1`（旧实现 0） | R1 断言拒绝标题/正文/原因三元组 |
| 商户管理员点击转出申请通知落到「加入申请」Tab | PC 消息中心点击 `member_transfer_application`（`action_type=invite_manage`） | `resolveNotificationRoute` 把 `invite_manage` 一律映射 `/staff/invites`，`InviteManagement` 默认 `activeTab='invites'` 且不读 query | `verify-3623-ui.mjs` 只覆盖审批页 Tab 手动点击，未覆盖消息中心通知点击与 `?tab=transfer` 深链 | 转出申请应用通知；邀请申请仍应落默认 Tab | `notificationRoute.js` 按 `type` 分流到 `/staff/invites?tab=transfer`；`InviteManagement` 读写 `?tab=` query | R2 `UI3724_NOTIF_APP_ROUTE_TRANSFER=1`、`UI3724_TAB_DEEPLINK_TRANSFER=1`（旧实现得 0） | R2 真实 DOM 点击通知验证 location + active tab；纯函数 R3 锁定路由 |
| 申请人或目标成员点击审批结果通知落 `/staff/invites` 被权限拦截（site_admin 无 `member:invite`） | PC 消息中心点击 `member_transfer_approved`/`rejected`/`requested`（旧数据 action_type=invite_manage） | 结果通知仍用 `invite_manage`，前端无条件跳 `/staff/invites`，而路由仅对 `member:invite` 开放 | 既有测试只测 `invite_manage → /staff/invites`，未覆盖 site_admin 权限与结果通知类型 | 三类信息通知均发给站点管理员/普通成员，均无操作可做 | 后端 action_type 改 `info`；前端 `TRANSFER_INFO_TYPES` 返回 `null`（不展示「去处理」、不导航），兼容旧库行 | R1 `T3724_ACTION_OK=1`；R2 `UI3724_NOTIF_INFO_NO_GO_HANDLE=1`、`UI3724_NOTIF_INFO_NO_NAV=1` | R2 用 site_admin 权限夹具验证点击后 location 不离开；R1 断言 action_type |
| 组织昵称（工作场景）被个人姓名/昵称覆盖或通知展示名不一致 | 目标成员已设置 `tenant_user_profiles.nickname` 时审批通知 | 若直接拼 `users.name` 或 `users.nickname`，违反 #3299 工作场景口径 | #3623 未断言展示名来源/优先级 | `member_transfer_application`/`requested`/`approved`/`rejected` 全部通知主体 | 统一走 `transferNotificationSubject` → `services.ResolveDisplayName(..., services.AudienceStaff)` | R1 `T3724_ORG_NICKNAME_USED=1`（旧实现/直取 name 得 0） | R1 构造昵称目标断言含组织昵称且不含个人姓名 |
| 邀请申请通知（`invite_application`）被转出特例误伤 | 修复 `invite_manage` 分流时改坏 #2114 路径 | 若把 `invite_manage` 全局改成 `?tab=transfer` 或空路由 | #2114/#3656 测试未与转出特例交叉覆盖 | 邀请申请、`staff_invite` 提示、维修服务通知 | 路由按 `type` 前置判断，`invite_manage` 默认仍 `/staff/invites`；repair 分支不动 | R2 `UI3724_NOTIF_INVITE_ROUTE_STILL=1`；R3 `T3724_ROUTE_INVITE_LEGACY=1`、`T3724_ROUTE_REPAIR_REGRESSION=1` | 既有 3656 node test 与 DOM 场景纳入 R3/R2 回归 |
| Tab 深链 `?tab=transfer` 未生效或刷新回默认 Tab | 用户点击通知进入 `/staff/invites?tab=transfer` 或刷新/切 Tab | `activeTab` 为本地 useState，完全忽略 URL query | 旧 UI 测试仅点击 Tab，不测 URL 深链/切换同步 | InviteManagement `加入申请/转出申请` 两个 Tab 的深链与切换 | 改由 `useSearchParams().get('tab')` 派生 activeTab，切换用 `replace` 同步 query，非法值回退 invites | R2 `UI3724_TAB_DEEPLINK_TRANSFER=1`、`UI3724_TAB_DEFAULT_INVITES=1`、`UI3724_TAB_INVALID_FALLBACK=1`、`UI3724_TAB_CLICK_SYNC_URL=1` | R2 四场景覆盖深链/默认/非法/点击同步 |
| 文档仍写 `invite_manage` 直达 `/staff/invites` 转出 Tab 或未定义结果通知 | 本单修改通知路由/文案后未同步核心/案例文档 | `docs/spec/api/api.md`/`ui.md`/`cases/organization.md` 旧口径与实现漂移 | 无文档静态断言 | 三篇文档 | Core Update 先改文档再改代码；R4 `grep -F` 断言新口径 | R4 `DOC3724_API_ROUTE=1` 等 8 token（旧文档得 0） | R4 文档静态断言纳入合同 |
| 审批拒绝/通过后通知写入失败被忽略或漏发收件人 | 通知创建失败或 `RequestedBy`/`UserID` 为空 | `services.Notify` 失败仅日志但收件人遍历条件需保留两份 | 旧测试只查申请人通知存在，未断言目标/两方同时 | `notifyTransferApproved` 与 `RejectTransferRequest` 两份通知 | 保留既有 `if req.RequestedBy != ""` / `if req.UserID != ""` 两路发送；R1 断言双方各自收到 | R1 `T3724_RECIPIENTS_OK=1` | R1 分别查询 applicant 与 target 通知行并断言内容一致 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3724 正文（Owner 2026-12-24 预生产 1.0.145 PC 复测 #3623、`tuneloop_pre_snapshot.notifications` 实测行与期望）；② 后端通知现状 `backend/handlers/site_member_transfer.go:455-460,935-952,1025-1036`；③ PC 路由现状 `frontend-pc/src/utils/notificationRoute.js:33-49`、展示 `frontend-pc/src/components/NotificationCenter.jsx:73-82,136-141`、Tab 默认 `frontend-pc/src/pages/InviteManagement.jsx:44,211-213`；④ 权限门控 `frontend-pc/src/App.jsx:770`、`frontend-pc/src/config/menuPermissions.js:119-122`、`backend/main.go:504-505,540`；⑤ 展示名唯一实现 `backend/services/display_name.go:34-53`、`backend/handlers/org_nickname.go:36-47`；⑥ 既有测试/夹具 `backend/handlers/site_member_transfer_3623_test.go:333-338,455-480`、`frontend-pc/tests/notificationRoute-3656.test.mjs`；⑦ 文档真值 `docs/spec/api/api.md:557-586`、`docs/spec/ui/ui.md:4405-4407,4437-4439`、`docs/cases/organization.md:318`；⑧ 证据框架 `scripts/verify-lib.sh`、`scripts/verify-3679.sh`、`scripts/verify-3656-ui.mjs`。
- **差异核对（开工即做）**：`git fetch origin --prune`；核对当前基线 `main` `14d0839fb`（已只读核对；`origin/develop` 存在并发合并提交，若工作基线与上述行号/结构不同 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖）。`git grep -n "member_transfer_approved\|member_transfer_rejected\|invite_manage" -- backend frontend-pc/src frontend-pc/tests` 确认调用点与计划一致。
- **Fixture → 状态 → 期望值推演**：R1 site1 改名 `卡丹萨西铁营`；目标 A `张利` 仅 site1 提交→approve(single/merchant_dismiss) 后通知标题/正文含 `张利`+`卡丹萨西铁营`+`商户级开除`；目标 B `李四` site1+site2+merchant_members 提交→approve(multi/site_only) 含主体+`解除申请网点身份`；目标 C `王五` 提交→reject(reason=业务调整) 含主体+原因；目标 D `赵六`+组织昵称 `西铁营-赵师傅` 提交后申请通知含 `西铁营-赵师傅` 且不含 `赵六`。R2 mock：`member_transfer_application` → `/staff/invites?tab=transfer`；legacy info 三类 → null/no nav（site_admin 权限）；`invite_application` → `/staff/invites`；InviteManagement `?tab=transfer`→转出申请、默认/非法→加入申请、点击转出→URL 同步。R3 纯函数测试 + ESLint + build。
- **损坏输入拒绝规则**：本单不新增 API 输入；`resolveNotificationRoute` 对 non-object/非字符串 `type`/`action_type` 保持既有安全返回；`InviteManagement` 非法 `tab` 值（非 `transfer`）安全回退 `invites`；通知主体查询失败回退 `req.SiteID`/`req.UserID`，不吞审批主流程错误（审批/IAM 失败语义不变）。
- **工具盲区与替代**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`）；Go 编译/定向测试/证据 runner 与 PC DOM/build 由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 执行；Chromium 缺失按 exit 2 判 FAIL 不 SKIP；jsdom/无头 Chromium 不替代真实微信端（本单 PC 专属，不涉及 weapp）。
- **测试夹具契约**：新增 `backend/handlers/site_member_transfer_3724_test.go` 只通过 `testfixtures.SetupTestDB(t)` + 同包 `seedTransferWorld3623` 取 DB，不新增 `gorm.Open`/`sql.Open`/局部 DDL/TRUNCATE；`bash scripts/check-test-fixtures.sh` 应 `VIOLATIONS=0`（由 `/work` pre-ready 复核）。
- **端点表与契约三向核对**：本单不新增/不修改 API 路由；既有端点 `POST /api/admin/member-transfer-requests/:id/approve`、`POST /api/admin/member-transfer-requests/:id/reject`、`POST /api/sites/:id/members/:uid/transfer-requests` 已在 `backend/main.go:504-505,540` 注册（`bash scripts/api-endpoint-check.sh --extract` 可复现）；`/work` Work Summary 必须包含 `### 契约三向核对`（docs/spec/api/api.md ↔ handler 通知 ↔ 前端路由/组件）。
- **执行顺序**：先改三篇文档（Core Update）→ 改 `backend/handlers/site_member_transfer.go` → 新增 `backend/handlers/site_member_transfer_3724_test.go` → 改 `frontend-pc/src/utils/notificationRoute.js` → 改 `frontend-pc/src/pages/InviteManagement.jsx` → 更新 `frontend-pc/src/components/NotificationCenter.jsx` 注释 → 新增 `frontend-pc/tests/notificationRoute-3724.test.mjs` → 新增 `scripts/verify-3724-ui.mjs` → 新增 `scripts/verify-3724.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3724.sh all` 生成 R1–R4 产物 → 生成 `docs/evidence/3724/plan.md` / `evidence.json` / `pre-ready-3724.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 通知主体：R1 约定 `member_transfer_approved` / `member_transfer_rejected` 标题/正文均包含目标成员展示名 + 申请网点名 + 审批结果/拒绝原因；目标/申请人均收到同一主体文案 | Architect（依据 Issue 期望） | 已锁定：R1 `T3724_*_SUBJECT_OK=1`、`T3724_REJECT_REASON_IN_CONTENT=1` | 阻塞实现；缺主体即 FAIL |
| D2 action_type 语义：`member_transfer_application` 保持 `invite_manage`（待审批动作直达）；`member_transfer_requested`/`approved`/`rejected` 统一 `info`（信息通知，无动作） | Architect（依据 Issue「对已完结的通过/拒绝通知不展示误导性去处理」与既有通知约定） | 已锁定：R1 `T3724_ACTION_OK=1` | 阻塞实现；审批结果仍 `invite_manage` 即 FAIL |
| D3 PC 路由分流：`type=member_transfer_application` 优先直达 `/staff/invites?tab=transfer`；三类转出信息通知返回 `null`（不展示「去处理」、不导航）；其余 `invite_manage` 仍 `/staff/invites`；repair 分支不变 | Architect（依据 Issue 根因定位/权限门控） | 已锁定：R2 DOM tokens + R3 `T3724_ROUTE_*=1` | 阻塞实现；结果通知落权限页或邀请通知回归即 FAIL |
| D4 邀请管理 Tab 深链：读取 `?tab=transfer`（缺省/非法回退 `invites`），切换 Tab 使用 `replace` 同步 URL；默认状态 `invites`、默认筛选 `pending_approval` 保持 | Architect（依据 Issue 期望「直达 /staff/invites?tab=transfer」与 #3492 既有行为） | 已锁定：R2 `UI3724_TAB_*=1` | 阻塞实现；深链不生效或默认筛选破坏即 FAIL |
| D5 展示名口径：通知目标成员名使用 `services.ResolveDisplayName(user, orgNickname, services.AudienceStaff)`（组织昵称 → 姓名 → 用户名 → phone/email/id），禁止直拼 `nickname || name` | Architect（依据 `docs/spec/ui/ui.md` §1.7 / #3299） | 已锁定：R1 `T3724_ORG_NICKNAME_USED=1` | 阻塞实现；绕过统一解析即 FAIL |
| D6 文档 Core Update：先更新 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/organization.md` 再改代码；三篇文档由 R4 静态断言 | Architect（依据 AGENTS `## Core Documents` 与先例 #3673/#3679） | 已锁定：R4 8 个 DOC token=1 | 阻塞实现；文档缺项即 FAIL |
| D7 证据/测试边界：R1 Go handler+PG 定向测试；R2 headless Chromium DOM（真实渲染 NotificationCenter/InviteManagement）；R3 node --test + ESLint + fresh build；R4 docs static；不跑全量套件/不写预生产数据 | Architect | 已锁定：Evidence Contract R1–R4 行 | 行命令漂移或替代证据即 FAIL |
| D8 测试夹具契约：R1 复用 `testfixtures.SetupTestDB` + `seedTransferWorld3623`，不新增直连/DDL/TRUNCATE | Architect | 已锁定：`check-test-fixtures.sh` 应 PASS | 新增违规即 FAIL |
| D9 大小与标签：Workload Size=S；selector 被 cap 丢弃模块按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`；`checks_applied` 含 5 个已选模块 | Architect | 已锁定 | `accept` 按 `size:S` 记录 |

## Out of Scope

- 不修改 `site_member_transfer_requests` 表/模型/迁移/路由/审批业务语义/IAM 调用/审计字段；不新增通知类型/通知表迁移。
- 不改移动端（H5/weapp）通知页面/`MessageDetail.jsx` 行为；不改 `docs/cases/h5-weapp-differences.md`（无新增差异）。
- 不改 `member_transfer_application` 给商户管理员的 action_data `request_id` 结构；不改商户管理员转出审批页 `MemberTransferApproval.jsx` 的列表/详情/同意/拒绝逻辑。
- 不改 `staff_invite`、`invite_application`、repair service 等其它通知的路由/展示；不改 `NotificationCenter.jsx` 的功能逻辑（仅更新注释，路由由 `notificationRoute.js` 决定）。
- 不改既有 #3623 测试断言（只新增 3724 测试；既有 `notificationRoute-3656.test.mjs`、`siteMemberIA-3492.test.mjs` 保持通过）。
- 不执行预生产发布/清理/数据修复（部署侧/回填另立；接受后人工验收清单处理）；不运行全量后端/前端测试套件作为行级证据（由批次 gate 承担）。

### Workload

- Size: S
- Basis: 1 个后端生产文件（`site_member_transfer.go` 通知 helper/文案/action_type）+ 1 个新 Go 定向测试 + 3 个 PC 源文件（`notificationRoute.js`、`InviteManagement.jsx`、`NotificationCenter.jsx` 注释）+ 1 个新 node 测试 + 1 个 headless Chromium UI 脚本 + 1 个证据 runner（4 行合同）+ 3 篇文档同步 + plan/evidence/pre-ready 文件；无迁移/新路由/新表
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/site_member_transfer.go`
- `backend/handlers/site_member_transfer_3724_test.go`
- `frontend-pc/src/utils/notificationRoute.js`
- `frontend-pc/src/pages/InviteManagement.jsx`
- `frontend-pc/src/components/NotificationCenter.jsx`
- `frontend-pc/tests/notificationRoute-3724.test.mjs`
- `scripts/verify-3724-ui.mjs`
- `scripts/verify-3724.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/organization.md`

证据产物：

- `docs/evidence/3724/plan.md`
- `docs/evidence/3724/R1-backend-notify-content.txt`
- `docs/evidence/3724/R2-pc-notif-tab-dom.txt`
- `docs/evidence/3724/R3-pc-route-tests-build.txt`
- `docs/evidence/3724/R4-docs-sync.txt`
- `docs/evidence/3724/evidence.json`
- `docs/evidence/3724/pre-ready-3724.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

