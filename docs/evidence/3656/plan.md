## Accepted Plan (Rev 2)

Issue: #3656 — [Bug][PC] 维修师后台维修工单列表为空（服务单 Tab 无权限/接口 403）+ repair_svc_quote 消息点击无响应
Checks-Index: v1

Tags: bug, code:go, code:js, ui, mobile, notification

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,ui,mobile,notification" --files "backend/handlers/repair_visibility.go,backend/handlers/repair_request.go,backend/handlers/repair_admin.go,backend/handlers/repair_service.go,backend/handlers/repair_service_admin_2129.go,backend/handlers/repair.go,backend/handlers/iam_proxy.go,backend/main.go,backend/handlers/repair_visibility_3656_test.go,backend/handlers/repair_service_receive_2116_test.go,backend/handlers/repair_service_reassign_2229_test.go,backend/handlers/repair_service_2513_test.go,frontend-pc/src/config/menuPermissions.js,frontend-pc/src/config/menuPermissions.test.js,frontend-pc/src/utils/businessRole.js,frontend-pc/src/utils/repairAccess.js,frontend-pc/src/utils/notificationRoute.js,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-pc/src/components/NotificationCenter.jsx,frontend-pc/tests/repairAccess-3656.test.mjs,frontend-pc/tests/notificationRoute-3656.test.mjs,frontend-mobile/src/pages/MyRepairs.jsx,frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx,scripts/verify-3656.sh,scripts/verify-3656-ui.mjs,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/spec/permissions.md,docs/cases/repair-service.md,docs/cases/repair.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> `WARN:CHECK_UNKNOWN_TAG mobile` / `WARN:CHECK_UNKNOWN_TAG notification`（宽泛标签非任务特征，登记于 Decision Lock D8）；`WARN:CHECK_CAP dropped=...` 未选中模块不打开，按内联最小步骤执行并记录：`SKIP:CHECK_NOT_SELECTED frontend-diag`（本单根因已由 Owner 预生产复测与代码核对锁定：权限门控/可见性谓词/角色同步缺失，无 JS ReferenceError/TypeError 待诊断；前端以 R2/R3/R6 真实 DOM 渲染兜底）、`SKIP:CHECK_NOT_SELECTED api-path-check`（端点由 `scripts/api-endpoint-check.sh --check` 核验，见 Input Truth）、`SKIP:CHECK_NOT_SELECTED contract-check`（无模型/迁移/结构性契约变更，无新权限码）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（由 §1.4 角色×状态沙盘与 R2/R6 真实渲染覆盖）。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / selector / `api-endpoint-check.sh --check`；未运行 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`，未创建 worktree。
> **核心文档一致性**：已读 `AGENTS.md` `## Core Documents`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/cases/repair-service.md`、`docs/cases/repair.md`。上述文档仍写 Rev 1 旧口径（维修工单 Tab 仅 OWNER、服务单 Tab 仅 `repair:read`、site_member 不可见、网点账号服务单天然不可见、消息中心/移动端未按店员/维修师新口径描述），与 Owner 2026-12-19 澄清冲突；计划标记 `[Core Update Required]`，先按 `## Core Update` 修订文档，再改实现与测试。`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/spec/features.md` 无功能清单冲突；`docs/spec/account-lifecycle.md` 不涉及。

## 0. 背景与现状（Rev 2 重写；baseline `origin/develop @ 3ff8c19f4`）

Owner 2026-12-19 在 #3656 评论 5/7/8 明确口径，并将 #3663 作为重复单并入本单（#3663 已 CLOSED，评论「完整权限口径与返工范围已并入 #3656」）。Rev 1（commit `75bc699c4`）只做了前端 `repairAccess.js` 分流且把「维修工单」锁成仅 JWT `role=OWNER`、把服务单锁成 `repair:read`/mine 二选一，未满足新口径，已 `fail-reopen policy=needMore`。Rev 2 覆盖后端统一可见性判定、角色口径同步、PC 与移动端返工、文档与按角色测试；Bug 2（消息中心点击无响应）的 Rev 1 修复保留并纳入回归。

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | Owner 口径：店员（网点员工/网点管理员等）同时看到服务单（`repair_requests.type='service'`）与工单（非 service legacy/v3）；维修师（`functional_roles` 含 `repair_technician`）看到自己的服务单、自己的工单、未被认领的工单；后端按权限过滤，禁止仅前端隐藏不鉴权；PC `/repair/requests` 与移动端 `/my-repairs` 均展示对应 Tab 与数据，不得 403 静默空表 | Issue #3656 评论 5/7/8；#3663 正文与关闭评论 | Rev 2 的唯一需求源 |
| F2 | `GET /api/merchant/repair-requests` 路由仍挂 `RequireRole("OWNER")`，handler 仅 `tenant_id = JWT tid` 且未排除 `type='service'`；店员（STAFF）与维修师调用必 403/40300 | `backend/main.go:912`；`backend/handlers/repair_admin.go:18-80` | PC 「维修工单」Tab 请求；Rev 1 只改前端为仅 OWNER 渲染，未解决店员/维修师可见 |
| F3 | `GET /api/admin/repair-services` 路由挂 `RequireCusPerm("repair:read")`；handler 商户解析依赖 `oid` 或 `siteAdminMerchantTenants`（读本地 `site_members.roles` 是否含 `site_admin`）；纯维修师 403/40305，163 账号 JWT `fn_roles` 含 `site_admin` 但本地 row 仅 `site_member` → 返回空列表 | `backend/main.go:494`；`backend/handlers/repair_service_admin_2129.go:21-160`；`backend/handlers/repair_service.go:874-904`；`backend/services/role_templates.go:73-77` | 163 复测证据（Issue 评论 4/8） |
| F4 | `ensureSiteMember` 在角色不一致时把 `site_members.roles` 整体覆盖为单一 `mapIAMRoleToSiteRole(relationRole)`（STAFF→`site_member`），丢失 IAM 功能角色（`site_admin`/`repair_technician`）；IAM `ListUsersWithToken` 不返回 `functional_roles`（#2647 R9），同步无法自行恢复；读侧 `resolveOperatorSiteMemberships`/`siteAdminMerchantTenants` 只信本地 `site_members.roles` | `backend/handlers/iam_proxy.go:1331-1390`；`backend/handlers/repair.go:624-650`；`backend/handlers/repair_service.go:874-904`；`docs/spec/permissions.md:39,42` | 单源漂移：IAM JWT `fn_roles` 权威 vs 本地派生镜像不同步 |
| F5 | 工单可见性：`GET /api/repair-requests` 仅按 `site_members` 站点 + 商户级技师取本商户全部站点，不区分「自己的工单/未认领工单」，导致维修师可见他人已指派工单；`GET /api/merchant/repair-requests` 无统一谓词且不排除 service 单 | `backend/handlers/repair_request.go:30-90,92-107`；`backend/handlers/repair_request.go:1367-1381` | 工单列表/详情口径分裂 |
| F6 | 服务单可见性：`GET /api/repair-services` 的 `scope=mine` 仅本人指派、`scope=site` 受 `repairServiceMerchantLevel` 限制导致网点账号恒空（#2122 旧规则）、`GET /api/admin/repair-services` 仅商户/网点管理员可解析商户；无「店员看本商户服务单 / 维修师只看自己的服务单」统一谓词；`GET /api/user/repair-services/:id` 对任一 staff 按租户范围放行（纯维修师可知 ID 读他人服务单） | `backend/handlers/repair_service.go:1996-2120,337-361,648-680`；`backend/handlers/repair_service.receive` 等 | 列表与详情均需统一谓词 |
| F7 | PC 前端 Rev 1 判据编码旧口径：`isWarrantyRepairViewer` 仅 `role=OWNER`、`REPAIR_LIST_PERMISSION` 仅 `repair:read`/`instrument:price_config`/`repair_technician`（`site_member` 被隐藏）、`ServiceList mode=admin|mine` 双数据源；Warranty/Service 错误虽已显式化但 Tab 组合与新口径不符 | `frontend-pc/src/utils/repairAccess.js:1-94`；`frontend-pc/src/config/menuPermissions.js:129-137`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:60-260`；`frontend-pc/tests/repairAccess-3656.test.mjs:73-159`；`scripts/verify-3656-ui.mjs:480-556` | 需要按新权限矩阵重写 Tab 判据与端点消费 |
| F8 | 移动端 `MyRepairs.jsx`：`hasSiteRole` 只认 `site_admin`/`site_member`，`merchant_staff`/`merchant_admin` 不拉工单；纯维修师工单请求带固定 status 过滤（`pending_assessment,repairing,return_pending`）且无法区分本人/未认领；员工「服务单」Tab 无本商户服务单列表；拉取失败 `catch {}` + 非 20000 忽略导致静默空列表 | `frontend-mobile/src/pages/MyRepairs.jsx:70-155,225-520`；`frontend-mobile/src/components/TechRepairSections.jsx:70-120` | 移动端需展示服务单/工单并显式错误 |
| F9 | Bug 2 已修复且需保留：消息中心 `repair_svc_*`/`ref_type=repair_service` 点击先 `POST /api/notifications/:id/read` 再跳 `/repair/requests?tab=service&order_id=<ref_id>`（缺 id 回退列表）；Rev 2 沿用该路由合同并回归验证 | `frontend-pc/src/components/NotificationCenter.jsx`；`frontend-pc/src/utils/notificationRoute.js`；`frontend-pc/tests/notificationRoute-3656.test.mjs`；`scripts/verify-3656-ui.mjs` | 不变口径，仅回归 |
| F10 | 既有测试存在与 Owner 新口径相反的断言，必须同批翻转（见「语义变更/被翻转的既有断言」） | `backend/handlers/repair_service_receive_2116_test.go:331-365`；`backend/handlers/repair_service_reassign_2229_test.go:211-228`；`backend/handlers/repair_service_2513_test.go:285-330`；`frontend-pc/tests/repairAccess-3656.test.mjs:73-159`；`scripts/verify-3656-ui.mjs:480-556` | 历史基线 vs 新目标口径冲突，必须翻转并保留负例 |

## 1. 实现设计

### 1.1 后端统一可见性谓词（`backend/handlers/repair_visibility.go`，唯一判定）

新增 `repairCallerScope`（单点解析调用者能力与范围，所有维修工单/服务单列表与详情复用）：

- `Sub`（JWT sub）、`LocalUserID`（本地 `users.id`，`IdentityCtx` 双键查询）、`Role`（JWT 关系角色，归一化小写）、`EffectiveRoles`（归一化并集 = JWT `fn_roles` ∪ JWT 关系角色（仅角色码形态）∪ 调用者 active `site_members.EffectiveRoles()`）。
- 能力判定（全部大小写/空白归一；fail-closed）：
  - `IsOwner`：`Role == OWNER`（商户所有人）。
  - `IsTechnician`：`EffectiveRoles` 含 `repair_technician`。
  - `IsStaff`：`EffectiveRoles` 含任一 `site_member`/`site_admin`/`merchant_staff`/`merchant_admin`；或 `Role` 为 `OWNER`/`ADMIN`/`WORKER`；或 `Role == STAFF` 且 `!IsTechnician`（旧 token 无 `fn_roles` 兼容）。
  - `MerchantWideStaff`：`IsOwner` 或 `EffectiveRoles` 含 `merchant_admin`/`merchant_staff` 或业务角色 `merchant_admin`（`middleware.GetBusinessRole`）。
- 范围解析：
  - `MemberSiteIDs`：调用者 active `site_members` 的 `site_id` 集合（成员关系读取复用现有租户上下文约束，跨商户不混入）。
  - `MerchantScopes`：`repairServiceTenantScope(ctx)` 的结果 ∪ 成员站点归属商户锚（按 `member site -> sites.tenant_id/org_id -> merchants.org_id/tenant_id` 经 `merchantScopeIDs2247` 展开，多商户共享 tenant 仍排除）；覆盖 163 的 `oid=tid=商户组织` 与本地 row 仅 `site_member` 的情况。
  - `MerchantSiteIDs`：`sites` 中 `tenant_id IN MerchantScopes OR org_id IN MerchantScopes` 的站点 id 集合。
- 列表谓词（GORM scope，接受已限定 `type` 的 query）：
  - `applyServiceOrderVisibility(q)`：
    - 店员/OWNER（`IsStaff || IsOwner`）：`tenant_id IN MerchantScopes`（服务单无 site 维度，锚定商户 org；#2248 共享 tenant/跨商户隔离沿用）。
    - 仅维修师（`IsTechnician && !IsStaff && !IsOwner`）：`tenant_id IN MerchantScopes AND technician_id IN (Sub, LocalUserID)`（`technician_id` 双键匹配，兼容本地 id 与 IAM sub 历史行）。
    - 二者均无 → 无数据（handler 返回 403）。
  - `applyWorkOrderVisibility(q)`（调用方保证 `type <> 'service'`）：
    - 店员分支：`MerchantWideStaff` → `(tenant_id IN MerchantScopes OR site_id IN MerchantSiteIDs)`；否则（网点店員，如 site_member/site_admin 成员）→ `site_id IN MemberSiteIDs`；无成员站点且非 MerchantWide 的 staff → 空集（不回落全商户）。
    - 维修师分支：`((worker_id IN (Sub, LocalUserID)) OR ((worker_id IS NULL OR worker_id = '') AND status NOT IN ('closed','cancelled'))) AND (tenant_id IN MerchantScopes OR site_id IN MerchantSiteIDs)`；`自己的工单`= `worker_id` 命中本人（双键），`未被认领的工单`= `worker_id` 空且非终态。
    - 店员与维修师双重身份（如 163）取两分支并集（店员分支已覆盖本商户范围；OR 组装）。
    - 顾客（`Role == USER` 或 `businessRole == customer`）：维持 `user_id = Sub`（仅本人，见 `List`）。
  - Go 侧单条判定 `canViewWorkOrder(req)` / `canViewServiceOrder(rr)` 与上述谓词同义（详情端点及各操作鉴权复用，禁止另写一份过滤）。

### 1.2 后端端点接入（不新增端点）

- `GET /api/merchant/repair-requests`（`backend/main.go:912`）：
  - 移除 `RequireRole("OWNER")`，保留 `authRequired` + `ExplicitTenantScope()`；handler `ListMerchantRepairRequests` 解析 `repairCallerScope`，无 `IsStaff/IsOwner/IsTechnician` 返回 403 `{code:40300,message:"insufficient permissions"}`。
  - 查询固定 `type <> 'service'` + `applyWorkOrderVisibility`，保留 `status`/`site_id`/分页与 `sn`/`site_name` 派生；响应不变。
- `GET /api/repair-requests`（`RepairRequestHandler.List`）：
  - `Role == USER` 路径保持 `user_id = Sub` + `type <> 'service'` + status 过滤。
  - 非顾客路径改用 `applyWorkOrderVisibility`（替换现有 site_members/merchantSiteIDsForTechnician 独立拼装；保留 `status` 过滤与 `enrichRepairRequestList`）；跨商户与「维修师不看他人已指派工单」由谓词保证。
- `GET /api/repair-requests/:id` 与 `canViewRepairRequest`：
  - 属主（`user_id == Sub`）可见；其余用 `canViewWorkOrder`（店员按站点/商户范围；维修师本人已指派或商户范围内未认领工单；跨商户 404）。保留 #1880 受控单 PII 脱敏与 404 语义。
- `GET /api/admin/repair-services`（`backend/main.go:494`）：
  - 移除 `RequireCusPerm("repair:read")`，保留 `authRequired` + `ExplicitTenantScope()`；`ListMerchantRepairServices` 开头解析 `repairCallerScope`，无 `IsStaff/IsOwner/IsTechnician` → 403 `{code:40305,message:"当前账号无权执行此操作"}`。
  - 查询改用 `applyServiceOrderVisibility`（不再按 `siteAdminMerchantTenants` 单独解析商户），保留 status/start/end/page/page_size、`customer_name/customer_phone/technician_name/quote_total_cents/paid_cents/shortfall_cents/created_at/updated_at` 行字段并新增 `description`（PC/移动端列表展示与旧 mine 列对齐）；跨商户/共享 tenant 隔离沿用 `MerchantScopes`（#2248 回归）。
- `GET /api/repair-services`（`RepairServiceHandler.ListTasks`）：
  - 入口能力门控改为 `scope.IsStaff || scope.IsOwner || scope.IsTechnician`（保留 `isRepairStaffRole` 兼容），无能力 403 40300。
  - `scope=mine`：本人指派 + 原租户范围 + status/start/end/sort 不变（TechRepairSections 与 Profile 计数继续工作）。
  - `scope=site`：店员/OWNER → `applyServiceOrderVisibility`（本商户服务单；网点店员不再恒空，翻转 #2122 旧断言）；仅维修师 → 与 `scope=mine` 同口径（只看自己的服务单，不泄漏商户全量）。
  - 返回 `list` 行仍为 `RepairRequest` JSON + `user_name`，`total` 不变。
- `GET /api/user/repair-services/:id`（`RepairServiceHandler.Get`）：
  - 顾客本人 → 原逻辑；店员/OWNER → `MerchantScopes` 内可见（复用 `repairServiceStaffAllowed` 新 scope）；仅维修师 → 仅 `isAssignedTechnician(rr, Sub, db)`（双键）可见；无能力/跨商户 → 403 40300（不返回数据）。
- `GET /api/notifications` / `POST /api/notifications/:id/read`：不改，作为 Bug 2 契约保持。
- 其他维修写操作（Quote/Reassign 等）保持既有权限门控；`siteAdminMerchantTenants` 与 repair/quote 域 `hasSiteRole` 改用 1.3 的有效角色覆盖（使 IAM `fn_roles=site_admin` 的 163 也能被识别为本商户网点管理员）。

### 1.3 本地 `site_members` 与 IAM `fn_roles` 口径/同步修正

- 读侧（权威优先）：新增 `effectiveSiteMemberships(ctx, db, userID)`（`repair_visibility.go`）：基于现有 `resolveOperatorSiteMemberships` 的 active membership 列表，将 JWT `fn_roles`（`middleware.GetFunctionalRoles(ctx)`，归一化）并入每条 membership 的 `Roles`（去重保序）；维修域调用点（`repair_visibility.go`、`repair_admin.go`、`repair_request.go` 的 List/Get/canViewRepairRequest、`repair_service.go` 的 `siteAdminMerchantTenants`/`ListTasks`/`ListPendingDispatch`、`repair.go` 的 `resolveOperatorSiteMemberships` 在 `siteAdminMerchantTenants` 等调用处）改用它或共享同一 overlay helper；原有非维修域调用保持兼容（无 `fn_roles` 时行为不变）。
- 写侧（同步不降级）：`backend/handlers/iam_proxy.go::ensureSiteMember`：
  - 查询现有 row 时同时读取 `role` 与 `roles`（`site_members.roles::text` 或 GORM 读取）；
  - 当 `existingRole != siteRole` 时计算 `merged := mergeSiteMemberRoles(existingRoles, existingRole, siteRole)`（保留已有 `site_admin`/`repair_technician` 等多角色，更新主角色为派生值），写回 `role` + `site_role` 全量 jsonb；不得再把多值镜像覆盖成单值；
  - 若现有 row 已匹配且 `Roles` 缺少 IAM 已能证明的功能角色（当本次同步可取得 `functional_roles` 时）只做并集补全，不删除。
  - `users.roles` 镜像逻辑不变（#2626/#2647 口径保留）。
- `GET /api/site-members/me`（`GetMyRoles`）现有「JWT fn_roles ∪ 本地 memberships」已正确，前端得到并集；不改响应结构。

### 1.4 角色 × 状态流程沙盘（前端可达性，先于代码）

| 角色（真实 JWT/身份） | PC `/repair/requests` | 后端数据（PC/移动端共用谓词） | 移动端 `/my-repairs` | 负例（必须无） |
|---|---|---|---|---|
| OWNER（`role=OWNER`，商户） | 「维修工单」+「服务单」双 Tab，默认维修工单 | 工单：本商户全部（`MerchantWideStaff`）；服务单：本商户全部 | 员工视图双 Tab：工单 Tab 本商户工单；服务单 Tab 本商户服务单列表 | 不请求/不显示 403 空表；跨商户不可见 |
| 店员 `site_admin`/`site_member`（含 163：JWT `fn_roles` 含 `site_admin`/`site_member`/`repair_technician`，本地 `site_members.roles` 仅 `site_member`） | 双 Tab 均可见；菜单/路由 `REPAIR_LIST_PERMISSION` 放行；非 20000 显式错误 | 工单：本人成员站点（163 为其 site_members 站点；site_admin 可通过有效角色识别本商户）；服务单：本商户（`MerchantScopes` 经 membership site 锚定） | 双 Tab：工单 Tab 展示本网点/本商户工单；服务单 Tab 展示本商户服务单（`GET /api/repair-services?scope=site`） | 不出现菜单可见但必 403；不静默空表；不把维修师当商户级看全商户服务单 |
| 店员 `merchant_staff`/`merchant_admin`（无 site 挂靠） | 双 Tab；默认维修工单 | 工单：本商户全部（`MerchantWideStaff`）；服务单：本商户全部 | 双 Tab：工单本商户；服务单本商户 | 不因无 site_members 行返回空/403 |
| 维修师（`fn_roles` 含 `repair_technician`，如 `tech1218`，可能无 `repair:read`） | 双 Tab；仅维修师默认「服务单」（Tech 视角） | 工单：自己的（`worker_id`=本人）∪ 未被认领（`worker_id` 空且非终态）且本商户范围；服务单：`technician_id`=本人（列表与详情同谓词） | 默认「服务单」Tab 渲染工作台（`GET /api/repair-services?scope=mine`）；工单 Tab 展示本人 + 未认领工单（`GET /api/repair-requests` 后端过滤） | 不可见他人已指派工单；不可见他商户单据；服务单详情不可读非本人单；不出现 403 空表 |
| 顾客（`role=USER` 无组织） | 无菜单/路由权限（权限不足提示） | `/api/repair-requests` 仅本人历史单；服务单 `/api/user/repair-services` 本人 | 保持顾客视图（维修服务 + 历史维修工单只读） | 不出现内部工单 Tab / 不泄漏他人工单 |
| 消息点击（维修师/店员/管理员） | `/repair/requests?tab=service&order_id=<ref_id>` 直达详情 | 先 `POST /api/notifications/:id/read` 再导航 | 移动端既有 MessageDetail 跳转不变 | 不得仅标已读无导航；缺 `ref_id` 仍跳列表 |

### 1.5 PC 前端改动

- `frontend-pc/src/utils/businessRole.js`：补充维修域角色码常量（`REPAIR_TECHNICIAN_ROLE` 保持；新增 `REPAIR_STAFF_ROLE_CODES = ['site_member','site_admin','merchant_staff','merchant_admin']` 冻结合集，供权限常量与判据引用，禁止散写字面量）。
- `frontend-pc/src/config/menuPermissions.js`：
  - `REPAIR_LIST_PERMISSION = { cusPermCodes: ['repair:read','instrument:price_config'], functionalRoles: [REPAIR_TECHNICIAN_ROLE, ...REPAIR_STAFF_ROLE_CODES], businessRoles: ['merchant_admin','site_admin'] }`；`site_member` 通过 `functionalRoles`（真实 JWT `fn_roles`）可见，菜单与路由共用（`App.jsx` 不另写判据）。
- `frontend-pc/src/utils/repairAccess.js`（纯函数、`node --test` 直测）：
  - 保留 `getUserRoleCodes` / `hasRepairTechnicianRole` / `sumRepairServiceQuoteCents` / `resolveRepairActiveTab`；重写 `resolveRepairListAccess({ userInfo, sysPerm, cusPerm, mapping })`：
    - 能力集合来自 `userInfo.roles`/`fn_roles` 与 `role`/`businessRole`（归一）；`isStaff = hasAnyStaffRole || cusPermCodes 命中 repair:read/instrument:price_config || role in owner/admin || businessRole in merchant_admin/site_admin`；`isTechnician = 角色码含 repair_technician`；
    - 可访问 = `isStaff || isTechnician || 系统级角色`；否则 `tabs=[]`（仍渲染权限不足 Alert，不静默空表）；
    - 可访问时 `tabs=['warranty','service']`（两 Tab 对 owner/店员/维修师均可见）；`defaultTab`：仅维修师（`isTechnician && !isStaff`）为 `'service'`，其余为 `'warranty'`；移除 `serviceMode` 双数据源分支（统一使用后端统一端点；`serviceRangeMode` 可选：仅维修师不传 `start/end`，店员/OWNER 默认近 30 天）。
  - 保留 `resolveRepairActiveTab`（`tab` 合法优先、`order_id` 且 `service` 可用落 service、否则 default）；保留 `sumRepairServiceQuoteCents`（详情/列表展示仍用）。
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`：
  - 删除 `mode=admin|mine` 端点分支与「维修工单仅 OWNER」限制；`WarrantyList` 统一调用 `GET /api/merchant/repair-requests`（含 `status/page/page_size`），`ServiceList` 统一调用 `GET /api/admin/repair-services`（含 `status/page/page_size/start/end`；仅维修师默认不传 `start/end` 以展示其全部本人服务单）。
  - 双 Tab 由 `resolveRepairListAccess` 决定；`items` 顺序 `维修工单`、`服务单`；无能力仍显示 `当前账号暂无维修列表查看权限` Alert。
  - 错误显式化保持：两个列表非 20000 用 `resolveErrorMessage` 写 `loadError`，抛错用 `userFacingErrorMessage`，渲染 `<Alert type="error" showIcon message={...}/>`，不得在 403/500/网络错误时显示「暂无数据」空表；`openDetail` 失败 `message.error` 且清空 detail。
  - 详情 Modal、深链 `?tab=service&order_id=<id>`、状态筛选、分页、site_admin 转派入口（`isSiteAdmin && pending_quote`）保留；服务单列表列统一（维修编码/状态/顾客/维修师/报价合计/已付/待补缴/创建时间/更新时间/操作；维修师默认时间范围由后端数据决定且无 `start/end`）。
- `NotificationCenter.jsx` / `notificationRoute.js`：不改逻辑（Bug 2 回归保留 `repair_svc_*` 与 `ref_type=repair_service` 跳 `/repair/requests?tab=service&order_id=<ref_id>`，缺 id 回退列表；先 POST read）。

### 1.6 移动端改动（`frontend-mobile/src/pages/MyRepairs.jsx`）

- 角色能力：`/site-members/me` 返回 `roles`（已是 JWT `fn_roles` ∪ 本地 roles）：`hasStaffRole = roles 含 site_member/site_admin/merchant_staff/merchant_admin`；`hasTech = roles 含 repair_technician`；`isPureTech = hasTech && !hasStaffRole`；保留 `isStaffRole(token)` 顾客/员工分流。
- 工单 Tab（staff/tech）：
  - 拉取 `GET /api/repair-requests`（不再按角色传固定 status 白名单，后端统一谓词过滤本人/未认领；保留 `status` 参数能力但不传）；任何员工/维修师均触发（含 merchant_staff/merchant_admin，不只是 site 角色）。
  - 员工视图（`hasStaffRole`）展示「维修工单」列表（本网点/本商户）；维修师视图展示「维修工单」区块（本人 + 未认领；保留现有 `/repair/mine`、`/repair/pending` 乐器区块与 `/repair/acceptance` 验收区块）；列表行沿用 Taro 组件（View/Text/Button），不新增原生 HTML 标签。
- 服务单 Tab：
  - 顾客：保持「我的维修服务」+ 历史维修工单（不变）。
  - 维修师：`TechRepairSections`（`GET /api/repair-services?scope=mine` 六组查询）保留。
  - 员工（`hasStaffRole`）：新增「服务单（本商户）」区块，调用 `GET /api/repair-services?scope=site`（分页/可滚动加载或首屏 20 条），行展示 `repair_code`/`repair_status`（状态文案）/`description`/`user_name`/创建时间；点击 `nav('/repair-service-detail?order_id=' + s.id)`（与现有路由/参数一致）；若 `hasTech` 同时成立则 TechRepairSections 与服务单区块同时显示。
- 错误显式化：`/repair-requests` 或 `/repair-services` 返回非 20000/抛错时设置 `workError` / `serviceError`，在对应 Tab 显示中文错误文案（如「加载维修工单失败」「加载维修服务单失败」）与重试按钮，不显示误导性空态；移除 `.catch {}` 吞错。
- 默认 Tab：#3613 既有规则保留（纯维修师默认 service；员工默认 legacy/工单；`?tab=` 显式优先），不破坏 `MYREPAIRS3613` 回归。

### 1.7 文档（`[Core Update Required]`）

先按 `## Core Update` 修订 5 篇文档，再改代码与测试。

### 1.8 测试与证据设计

- 新增 `backend/handlers/repair_visibility_3656_test.go`（同包，`testfixtures.SetupTestDB`，新 `seed*` 夹具；覆盖角色矩阵与同步修正）：
  - 夹具：商户 A/B（tenant+org）、站点 A1/A2（商户 A）、站点 F（商户 B）、用户（OWNER A、site_member A、site_admin 本地 roles 仅 `site_member` + JWT `fn_roles=['site_member','repair_technician','site_admin']`（163 形态）、merchant_staff A、纯维修师 A（fn_roles=['repair_technician']、无 site_members）、维修师 B、顾客 A）；工单行（`type='warranty'`）：A1 未认领、A1 维修师 A 已指派、A1 他人已指派、A2 未认领、B 未认领、B 维修师 A 误指派；服务单行（`type='service'`）：A 指派给维修师 A、A 指派给他人、B 指派给维修师 A、A 指派给维修师 B。
  - 断言输出 `B3656_*` tokens：`OWNER_WORK_ALL`（OWNER A 工单列表含 A1/A2 全部、不含 B）、`STAFF_SITE_WORK`（site_member A 见 A1 工单不含 A2/B）、`STAFF_SERVICE`（site_member A 与 163 见 A 服务单全部、不含 B）、`TECH_OWN_SERVICE`（纯维修师 A `GET /api/repair-services?scope=mine` 与 `GET /api/admin/repair-services` 仅见自己的 A 服务单）、`TECH_OWN_WORK`（见 A1 自己已指派工单）、`TECH_UNCLAIMED_WORK`（见 A1/A2 未认领工单）、`TECH_EXCLUDES_OTHER_ASSIGNED`（不含 A1 他人已指派）、`TECH_EXCLUDES_FOREIGN`（不含 B 任何单/误指派）、`STAFF_EXCLUDES_FOREIGN`、`STALE_SITE_ROLE_JWT_FN_RECOGNIZED`（163 本地 roles 仅 site_member 时，经 JWT fn_roles 仍识别 staff 且可见本商户服务单/工单，`GET /api/admin/repair-services` 200 非空且不 403/空列表）、`ENSURE_SITE_MEMBER_NO_DOWNGRADE`（直接调用 `ensureSiteMember` 或等价同步 helper 后本地 `site_members.roles` 仍含 `site_admin`/`repair_technician` 且 role 正确）、`CUSTOMER_OWN_WORK`（顾客仅见本人工单，不因员工逻辑泄漏）、`DETAIL_TECH_OWN_ONLY`（纯维修师可读自己服务单详情 `GET /api/user/repair-services/:id`，对他人服务单 403/404）、`ROUTE_CUSTOMER_DENIED`（无 staff/tech 能力调用两个列表 handler 返回 403/40300 或 40305）。
  - 同时覆盖 `Listing` 分页/status 过滤与 `canViewWorkOrder` 未认领详情可读；`GO_BUILD` 由脚本 r1 执行 `cd backend && heavy go build ./...`。
- 修改既有后端测试（翻转/补充，见「语义变更」）：`backend/handlers/repair_service_receive_2116_test.go`（`TestListMerchantRepairServices2129`：site 账号由 `total=0` 翻转为可见本商户服务单；`TestListTasks2122_SiteStaffInvisible`：site_staff `scope=site` 由 0 翻转为 ≥1 且保留 merchant 可见）、`backend/handlers/repair_service_reassign_2229_test.go`（case 2 店員/维修师成员由「不可见」翻转为按统一谓词可见；新增他人指派/跨商户负例）、`backend/handlers/repair_service_2513_test.go`（`TestRepairService2513_Negative`：siteStaffRows 由 0 翻转为 2，`sitePendingRows` 保持 0（pending-dispatch 不在本单扩面））。
- 更新 `scripts/verify-3656-ui.mjs`（PC headless Chromium，真实 DOM render/click，沿用 `findChrome`/mock fetch/MemoryRouter）：
  - `roles`：渲染 owner（`user_info.roles=['merchant_admin']` + role owner + repair:read+price_config）、staff（`site_member`/`site_admin`/`merchant_staff` 各场景，含 163 组合）、tech（`roles=['repair_technician']` 无 repair:read）；mock `GET /api/merchant/repair-requests` 返回工单 `W001/4A4100`，`GET /api/admin/repair-services` 返回服务单 `S001/4A4100`；断言每角色双 Tab 可见、默认 Tab 符合（owner/staff 维修工单、纯维修师服务单）、工单行与服务单行分别渲染、切换 Tab 触发对应端点、无 JS errors；负例：customer 角色无 Tab 显示权限提示且不请求两端点；另一场景工单端点 403 → 页面显示显式错误 Alert 且不出现「暂无数据」空表；site_member（无 repair:read）不再被隐藏。
  - `tech` 场景保留深链 `?tab=service&order_id=<id>` 自动开详情、详情 Modal 内容断言（服务端授权 mock 200）；输出 tokens 对齐 R2。
  - `notif`：保持原三场景（repair_svc_quote 带 ref_id、缺 ref_id、invite_manage）断言先 POST read 再导航与缺 id 回退。
- 更新 `frontend-pc/tests/repairAccess-3656.test.mjs`（覆盖新判据与源码接线）：`functionalRoles` 含全部员工码、`REPAIR_LIST_PERMISSION` 包含 `site_member`/`site_admin`/`merchant_staff`/`merchant_admin`/`repair_technician` 与 `cusPermCodes`；`resolveRepairListAccess` 矩阵：owner/staff（site_member/site_admin/merchant_staff/163）→ `['warranty','service']`、default warranty；纯维修师 → `['warranty','service']`、default service；customer/空 → `[]`；`resolveRepairActiveTab` 与 `order_id` 深链保持；源码断言：`App.jsx` 菜单与路由使用 `REPAIR_LIST_PERMISSION`、`MerchantRepairList.jsx` 不再有 `mode==='mine'` 分支且调用 `/merchant/repair-requests` 与 `/admin/repair-services`，`NotificationCenter.jsx` 仍引用 `resolveNotificationRoute` 且无 `ACTION_ROUTES`；输出 R4 tokens。
- 更新 `frontend-pc/src/config/menuPermissions.test.js`：新增/保留 `functionalRoles` 与 `REPAIR_LIST_PERMISSION` 对 staff 角色放行、仅功能角色未命中 fail-closed、`requireAll` 不误放行；既有 `businessRoles`/`sysPermBits`/`cusPermCodes` 用例不回归。
- 新增 `frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx`（vitest + @testing-library/react，真实 render/fireEvent/screen，沿用 `makeJwt`/mock fetch 模式）：
  - staff 场景（JWT `fn_roles=['site_member']`；`/site-members/me` 返回 `['site_member']`；mock `GET /api/repair-requests` 返回工单 S1；mock `GET /api/repair-services?scope=site` 返回服务单 `4A4100`）：MyRepairs 同时显示「维修工单」「维修服务」Tab；默认工单 Tab 显示 S1；切换到服务单 Tab 请求 `/api/repair-services?scope=site` 并显示维修编码 4A4100；另一场景 `GET /api/repair-services` 返回 403 → 页面出现中文错误文案且非空列表声明；
  - 纯维修师场景（`fn_roles=['repair_technician']`；`/repair-services?scope=mine...` 返回待报价单；`/repair-requests` 返回本人 W-OWN 与未认领 W-UNCLAIMED）：默认服务单 Tab 显示工作台待报价卡；切到工单 Tab 渲染 W-OWN 与 W-UNCLAIMED；不请求 `/api/merchant/repair-requests`/`/api/admin/repair-services`；
  - 163 组合场景（`fn_roles=['site_member','repair_technician','site_admin']`）：双 Tab 均渲染员工工单列表/服务单列表与维修工作台；
  - 顾客场景：保持既有顾客视图（不出现「维修工单」Tabs 泄漏内部工单，不请求 `/repair-requests` 员工列表行为变化）；输出 R6 tokens。
- 更新 `scripts/verify-3656.sh`（source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3656`，末行 `verify_lib_finish 3656`，重命令逐条经 `heavy-run.sh --scope host`；产物只写 `docs/evidence/3656/`）：
  - `r1` 后端：`cd backend && heavy go build ./...` + `heavy go test ./handlers -run '^TestRepairVisibility3656_' -count=1 -v`（Python/Node 测试 DB env 同 verify-3613，唯一 `TUNELOOP_TEST_DB=tuneloop_test_3656`）→ `R1-backend-visibility.txt`，提取 `B3656_*` + `B3656_BACKEND_BUILD_EXIT=0` + `B3656_TEST_EXIT=0`。
  - `r2` PC 角色 UI：`node scripts/verify-3656-ui.mjs roles`（及 tech 场景并入同一 artifact/tokens）→ `R2-role-tabs-ui.txt`。
  - `r3` 消息中心 UI：`node scripts/verify-3656-ui.mjs notif` → `R3-notification-route-ui.txt`。
  - `r4` PC node 测试：`cd frontend-pc && node --test tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs src/config/menuPermissions.test.js` → `R4-node-tests.txt`（提取 `T3656_*` + `R4_NODE_TEST_EXIT=0`）。
  - `r5` PC ESLint（变更 PC 文件 no-undef=0）+ 既有 node tests（`src/config/menuPermissions.test.js`/`src/utils/businessRole.test.js`）+ fresh `npm run build`（heavy）→ `R5-pc-lint-build.txt`。
  - `r6` 移动 UI：Node22 + `heavy ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-visibility-3656.test.jsx --reporter=verbose` → `R6-mobile-ui.txt`。
  - `r7` 移动回归：ESLint（`src/pages/MyRepairs.jsx` 等改动文件，no-undef=0）+ `heavy npm run build:h5` + `heavy npm run build:weapp` + wxml 原生 HTML 探针 count=0 → `R7-mobile-build.txt`。
  - `r8` 文档静态断言（`grep -F` 5 篇文档关键口径）→ `R8-docs-sync.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3656/plan.md`（`plan-source.sh --issue 3656 --fresh` 对齐）、`docs/evidence/3656/evidence.json`、`docs/evidence/3656/pre-ready-3656.json`；旧 Rev1 产物 `docs/evidence/3656/R1-tech-repair-list-ui.txt` 与 `docs/evidence/3656/R6-docs-sync.txt` 删除（被新 R1/R8 取代，避免陈旧证据）。

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.29 / §3.28.5 / 附录 A / §2.9.1 角色矩阵 | §3.29 写「维修工单仅 JWT OWNER、服务单 admin/mine 分流、site_member 隐藏」；附录 A 同口径；§2.9.1 / PC 角色矩阵仅员工/维修师旧描述 | 改写为 Owner 2026-12-19 口径：菜单/路由 `REPAIR_LIST_PERMISSION` 含员工功能角色（site_member/site_admin/merchant_staff/merchant_admin/repair_technician）+ `repair:read`/`instrument:price_config`；所有店员/OWNER/维修师双 Tab「维修工单」「服务单」；默认 Tab（店员/OWNER 维修工单，纯维修师服务单）；PC 统一调用 `GET /api/merchant/repair-requests` 与 `GET /api/admin/repair-services`（后端统一谓词过滤）；非 20000/403 显式 Alert 不得静默空表；保留深链 `?tab=service&order_id=`；移动端 `/my-repairs` 店员双 Tab（服务单来自 `GET /api/repair-services?scope=site`）、维修师工作台 + 本人/未认领工单、错误显式化；附录 A 同步 | 旧文档与 Owner 新口径冲突，是本单行为合同 |
| `docs/spec/api/api.md` §7.12.2 / §7.15.2b / §7.15.2c / §7.15.3 / 通知 | §7.12.2 仅站点/商户技术旧描述；§7.15.2b 只写 scope=mine/site 且网点空；§7.15.2c 写 `repair:read` 门控且网点员工天然不可见；§7.15.3 详情只写本人 | 记录统一可见性判定（店员：本商户/本网点服务单与工单；维修师：自己的服务单 `technician_id` 本人、自己的工单 `worker_id` 本人、未认领工单 `worker_id` 空且非终态；`GET /api/admin/repair-services` 与 `GET /api/merchant/repair-requests` 门控改为 handler 级统一谓词，非 staff/tech 返回 403/40300 或 40305；`scope=site` 店员可见本商户服务单、纯维修师返回本人；详情同谓词；`site_members.roles` 与 JWT `fn_roles` 并集口径、同步不降级）并补行字段 `description` | API 契约需与后端实际授权和消费方对齐 |
| `docs/spec/permissions.md` §权限矩阵备注 / 功能角色权威说明 | 写「本地 users.roles 派生镜像」但未写 site_members 角色与 JWT fn_roles 并集；§315-316 写「网点员工 oid=网点组织天然不可见维修服务单；repair:read 仅操作谓词」 | 补充维修域可见性口径：能力以 IAM JWT `fn_roles` 为权威并与本地 `site_members.roles` 取并集，`ensureSiteMember` 同步不降级多角色；店员（含 site_member/site_admin/merchant_staff）可见本商户服务单与本网点/本商户工单；维修师本人服务单/工单与未认领工单；明确无权限模板位变更（不给 repair_technician 授予 repair:read，不改 `backend/services/role_templates.go`） | 旧备注与 Owner 新口径冲突；核心文档须单源一致 |
| `docs/cases/repair-service.md` 角色矩阵 / RS-14 | 角色矩阵只写维修师移动工作台；无店员 PC/移动服务单与工单双 Tab；RS-14 只写移动端跳转 | 角色矩阵新增：OWNER/店员/维修师在 PC `/repair/requests` 与移动端 `/my-repairs` 的服务单/工单可见范围与入口（含 163 场景 site_admin fn_roles）；RS-14 补 PC 消息中心 `repair_svc_*`/`ref_type=repair_service` 点击直达 `/repair/requests?tab=service&order_id=<ref_id>`；注明不得 403 静默空表 | 用例文档是验收与前端行为依据 |
| `docs/cases/repair.md` 可见性/入口章节 | 只写员工可见与 v3 创建废弃，未写店员/维修师工单可见范围 | 补充工单（`type<>'service'`）可见性：店员本网点/本商户、维修师本人负责/指派 + 未被认领（未终态），跨商户隔离；PC/移动端入口指向 `/repair/requests` 与 `/my-repairs` | 工单口径变更需用例同步 |

## 语义变更与被翻转的既有断言（强制）

target_semantics（Owner 2026-12-19）取代 Rev 1/historical_baseline；以下既有断言与新口径冲突，必须同批翻转或补充负例：

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/repair_service_receive_2116_test.go:331-365` | site_staff 调 `GET /api/repair-services?scope=site` 返回 0 | 店员 `scope=site` 返回本商户服务单 ≥1；merchant 仍 ≥1 | Owner「店员应看到本商户服务单」 |
| `backend/handlers/repair_service_receive_2116_test.go:428-468` | site 账号 `GET /api/admin/repair-services` total=0 | site 账号按统一谓词可见（own service 或 merchant service）total ≥1 | 移除 repair:read 门控 + 统一谓词 |
| `backend/handlers/repair_service_reassign_2229_test.go:211-228` | 网点普通成员（Role=repair_technician 且为该单技师）不可见服务单 | 作为指派维修师可见自己的服务单；非本人且非店员构造负例不可见 | Owner「维修师自己的服务单」 |
| `backend/handlers/repair_service_2513_test.go:285-330` | siteActor scope=site 返回 0（#2122） | siteActor 店员可见本商户服务单（2 行）；pending-dispatch 仍保持 0（不扩面） | Owner 新口径；pending-dispatch 不在本单范围 |
| `frontend-pc/tests/repairAccess-3656.test.mjs:73-159` | site_member 无权限；纯维修师仅 `['service']`；site_admin/merchant_staff 仅 `['service']`；merchant_admin 双 Tab | 店员/OWNER/维修师均双 Tab `['warranty','service']`；仅维修师默认 service，其余默认 warranty；customer/空无 Tab；site_member 菜单可见 | Owner 新权限矩阵 |
| `scripts/verify-3656-ui.mjs:480-556` | 维修师无维修工单 Tab、默认服务单、不请求 admin/merchant 端点；site_admin/merchant_staff 仅服务单 | 店员/维修师双 Tab 渲染各自数据；默认 Tab 按角色；工单与服务单各自端点按 mock 200 加载；403 显式错误；customer 无 Tab | 前端真实 DOM 验收对齐新口径 |
| `docs/spec/ui/ui.md:4328,4406-4420` | 维修工单 Tab 仅 OWNER、site_member 隐藏、服务单仅 repair:read/mine | 新双 Tab 权限矩阵与统一端点、移动端展示 | 核心文档同步（见 Core Update） |
| `docs/spec/permissions.md:315-316` | 网点员工服务单天然不可见；repair:read 仅操作谓词 | 店员本商户服务单可见；能力以 JWT fn_roles 权威并集本地镜像 | 核心文档同步（见 Core Update） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端统一可见性谓词 + 角色口径同步（工单/服务单列表与详情、店员/OWNER/维修师/顾客、跨商户负例、163 stale role、ensureSiteMember 不降级） | `backend/handlers/repair_visibility.go`、`backend/handlers/repair_request.go`、`backend/handlers/repair_admin.go`、`backend/handlers/repair_service_admin_2129.go`、`backend/handlers/repair_service.go`、`backend/handlers/repair.go`、`backend/handlers/iam_proxy.go`、`backend/main.go`、`backend/handlers/repair_visibility_3656_test.go` | handler 级统一谓词：`GET /api/merchant/repair-requests`、`GET /api/repair-requests`、`GET /api/admin/repair-services`、`GET /api/repair-services`、`GET /api/user/repair-services/:id` | 角色矩阵 fixture（OWNER/店员/维修师/163 stale role/顾客，跨商户与共享 tenant 负例） | Go 后端（定向测试 + `go build ./...`） | 店员见本商户/本网点服务单+工单；维修师见自己服务单、自己工单、未认领工单，不见他人已指派/跨商户；163 经 JWT fn_roles 识别 site_admin 且列表非空；ensureSiteMember 不降级多角色；无能力/跨商户返回 403/空；`B3656_*` 全 1 且 build/test exit 0 | `bash scripts/verify-3656.sh r1` → `docs/evidence/3656/R1-backend-visibility.txt` |
| R2 PC 角色 Tab 真实 DOM：OWNER/店员/维修师双 Tab、默认 Tab、工单/服务单行渲染、403 显式错误、customer 无权限提示 | `frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3656-ui.mjs` | PC 路由 `/repair/requests`（含 `?tab=service&order_id=<id>`）；mock `GET /api/merchant/repair-requests` 与 `GET /api/admin/repair-services` | 各角色 localStorage（owner/staff/site_member/site_admin/merchant_staff/技术员/customer）；工单 403 场景 | PC（headless Chromium 真实 DOM render/click） | 所有店员/OWNER/维修师双 Tab 可见，默认按角色（店员/OWNER 维修工单、纯维修师服务单）；各自数据行可见；`site_member` 不再隐藏；403 显示中文错误 Alert 非空表；`order_id` 深链自动弹详情；无 JS 异常；`UI3656_*` 全 1 | `bash scripts/verify-3656.sh r2` → `docs/evidence/3656/R2-role-tabs-ui.txt` |
| R3 PC 消息中心维修通知点击直达（保留 Bug 2 修复） | `frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/utils/notificationRoute.js`、`scripts/verify-3656-ui.mjs` | PC 顶栏消息中心；`GET /api/notifications`；`POST /api/notifications/:id/read`；跳转 `/repair/requests?tab=service&order_id=<ref_id>` | `repair_svc_quote` 带 ref_id、缺 ref_id、`invite_manage` | PC（headless Chromium 真实 DOM render/click） | 点击先标已读再跳转且 query 含 tab=service 与 order_id；缺 id 回退 `/repair/requests?tab=service`；invite 保持 `/staff/invites`；`UI3656_NOTIF_*` 全 1 | `bash scripts/verify-3656.sh r3` → `docs/evidence/3656/R3-notification-route-ui.txt` |
| R4 PC 纯函数与源码接线（新权限常量/能力矩阵/通知路由/既有 menuPermissions 测试；render 无关） | `frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/config/menuPermissions.test.js`、`frontend-pc/tests/repairAccess-3656.test.mjs`、`frontend-pc/tests/notificationRoute-3656.test.mjs`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/components/NotificationCenter.jsx` | `node --test` 三个测试文件；含正负例（仅 functionalRoles 未命中拒绝、customer 无 Tab、未知 action null、缺 ref_id 回退） | 纯函数输入矩阵 + 源码文件读取断言 | PC Node 测试 | 所有 `T3656_*` token 为 1；`R4_NODE_TEST_EXIT=0`；源码接线断言 App.jsx 共用常量、MerchantRepairList 调用统一两端点且无 mode=mine 分支、NotificationCenter 引用 resolveNotificationRoute | `bash scripts/verify-3656.sh r4` → `docs/evidence/3656/R4-node-tests.txt` |
| R5 PC 回归：ESLint no-undef=0、既有 node 测试、fresh 构建 | `frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/utils/notificationRoute.js` | `verify-3656.sh r5`（heavy-run host 锁） | fix commit 后干净工作树、Node 依赖已装 | PC 前端构建 | ESLint exit 0 且 no-undef=0；既有 `menuPermissions.test.js`/`businessRole.test.js` exit 0；`npm run build` exit 0；token 全 1 | `bash scripts/verify-3656.sh r5` → `docs/evidence/3656/R5-pc-lint-build.txt` |
| R6 移动端 `/my-repairs` 真实渲染：店员双 Tab（工单行 + `scope=site` 服务单行 + 403 错误显式）、纯维修师默认服务单 + 本人/未认领工单、163 组合、顾客不回归 | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx` | 移动路由 `/my-repairs`（`?tab=service`）；mock `GET /api/site-members/me`、`GET /api/repair-requests`、`GET /api/repair-services?scope=site`、`GET /api/repair-services?scope=mine` | staff（fn_roles site_member）、tech（fn_roles repair_technician）、163 组合（site_member+site_admin+repair_technician）、customer | 移动端（vitest + @testing-library/react 真实 render/fireEvent/screen） | 店员双 Tab、默认工单显示 S1、切服务单请求 scope=site 显示 4A4100；403 显示错误文案；纯维修师默认服务单显示工作台、工单 Tab 显示 W-OWN 与 W-UNCLAIMED 且不请求管理端点；163 双 Tab 均渲染；顾客不泄漏内部 Tab；`M3656_*` 全 1 且 vitest exit 0 | `bash scripts/verify-3656.sh r6` → `docs/evidence/3656/R6-mobile-ui.txt` |
| R7 移动端回归：ESLint no-undef=0、相关 vitest 回归、H5 与 weapp 构建、wxml 原生 HTML 探针 | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx` | `verify-3656.sh r7`（heavy-run host 锁，Node22） | fix commit 后干净工作树 | 移动端 H5/weapp 构建 | ESLint exit 0 且 no-undef=0；既有相关 vitest（含 `repair-merchant-tech-3613.test.jsx`）exit 0；`build:h5`/`build:weapp` exit 0；wxml 原生 HTML 探针 count=0；`M3656_*` 全 1 | `bash scripts/verify-3656.sh r7` → `docs/evidence/3656/R7-mobile-build.txt` |
| R8 核心/接口/权限/用例文档同步（ui/api/permissions/cases 含 repair-service 与 repair） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/cases/repair-service.md`、`docs/cases/repair.md` | `verify-3656.sh r8`（`grep -F` 静态断言，5 篇文档真身） | 修后树文档 | docs（Markdown 静态断言） | ui.md 含 `站点/商户/维修师双 Tab`、`scope=site`、`未认领`、`REPAIR_LIST_PERMISSION` 新角色；api.md 含 `统一可见性`、`worker_id 空`、`GET /api/merchant/repair-requests` 门控；permissions.md 含 `JWT fn_roles` 权威并集；cases（repair-service/repair）含店员/维修师 PC/移动口径与 PC 消息中心直达；`T3656_DOC_*=1` 与 `R8_CMD_EXIT=0` | `bash scripts/verify-3656.sh r8` → `docs/evidence/3656/R8-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | `go build ./...` + 定向 `go test ./handlers -run '^TestRepairVisibility3656_'`（无全量套件） |
| R2 | render | esbuild + headless Chromium 真实 DOM render/click（mock fetch，断言 Tab/行/错误态） |
| R3 | render | 同套 headless Chromium 真实 DOM 点击通知并断言 location 与已读 POST |
| R4 | command | `node --test` 纯函数矩阵 + 源码接线断言 |
| R5 | command | PC ESLint + 既有 node tests + `npm run build`（heavy-run） |
| R6 | render | vitest + `@testing-library/react` `render`/`fireEvent`/`screen` 渲染 `MyRepairs` |
| R7 | command | 移动 ESLint + 相关 vitest + `build:h5`/`build:weapp` + wxml 探针（heavy-run） |
| R8 | static | 5 篇文档关键规则 `grep -F` 断言（非 UI 证据；Owner 口径已写进文档） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 测试库种子：商户 A（tenant_id/org_id 双值 + Merchant 行）、商户 B、站点 A1/A2（商户 A）、站点 F（商户 B）；用户 OWNER A、site_member A、site_admin 本地 roles 仅 site_member 且 JWT fn_roles=[site_member,repair_technician,site_admin]（163）、merchant_staff A、纯维修师 A（fn_roles=[repair_technician] 无 site_members）、维修师 B、顾客 A；工单（type=warranty）：A1 未认领 worker_id 空、A1 维修师A 已指派、A1 他人已指派、A2 未认领、B 未认领、B 维修师A 误指派；服务单（type=service）：A 指派维修师A、A 指派他人、B 指派维修师A、A 指派维修师B；另 seed site_members 行 roles=[site_member,repair_technician,site_admin] 后调用 ensureSiteMember 测试不降级 | `bash scripts/verify-3656.sh r1`（`cd backend && go build ./...` + `go test ./handlers -run '^TestRepairVisibility3656_'`，经 heavy-run） | `docs/evidence/3656/R1-backend-visibility.txt` | 首行 provenance（`# build=1.0.<fix> # commit=<sha> # dirty=false`）；末行 `RESULT: PASS`；`B3656_BACKEND_BUILD_EXIT=0` `B3656_TEST_EXIT=0` `B3656_OWNER_WORK_ALL=1` `B3656_STAFF_SITE_WORK=1` `B3656_STAFF_SERVICE=1` `B3656_TECH_OWN_SERVICE=1` `B3656_TECH_OWN_WORK=1` `B3656_TECH_UNCLAIMED_WORK=1` `B3656_TECH_EXCLUDES_OTHER_ASSIGNED=1` `B3656_TECH_EXCLUDES_FOREIGN=1` `B3656_STAFF_EXCLUDES_FOREIGN=1` `B3656_STALE_SITE_ROLE_JWT_FN_RECOGNIZED=1` `B3656_ENSURE_SITE_MEMBER_NO_DOWNGRADE=1` `B3656_CUSTOMER_OWN_WORK=1` `B3656_DETAIL_TECH_OWN_ONLY=1` `B3656_ROUTE_CUSTOMER_DENIED=1`；derived：上述四个列表端点的返回 id 集合与角色矩阵一致（`GET /api/merchant/repair-requests` 与 `GET /api/repair-requests` 与 `GET /api/admin/repair-services` 与 `GET /api/repair-services`） | 任一角色越权看到他商户/他人已指派工单，或维修师看不到未认领/本人工单，或店员服务单为空，或 163 仍 403/空列表，或 ensureSiteMember 覆盖丢失多角色，或顾客看到内部工单，或详情越权读他人服务单，或 go build/test exit 非 0 → 对应 token 0 → FAIL |
| R2 | PC localStorage 场景：owner（roles=[merchant_admin], role=owner, cusPerm 含 repair:read+instrument:price_config）；staff（roles=[site_member]/[site_admin]/[merchant_staff] 分别，role=staff/admin）；163（roles=[site_member,repair_technician,site_admin], businessRole=site_admin）；tech（roles=[repair_technician], role=staff, cusPerm 仅 instrument:read）；customer（roles=[], role=USER, businessRole=customer）；mock GET /api/merchant/repair-requests 返回工单 W001（含 sn/status）或 403 错误场景；mock GET /api/admin/repair-services 返回服务单 S001（repair_code 4A4100）；mock GET /api/user/repair-services/<id> 详情；另认证页面 `?tab=service&order_id=6016c22e-97e5-4e29-86ef-0ab32c84ac0e` | `bash scripts/verify-3656.sh r2`（`node scripts/verify-3656-ui.mjs roles` 经 heavy-run） | `docs/evidence/3656/R2-role-tabs-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_OWNER_BOTH_TABS=1` `UI3656_OWNER_DEFAULT_WARRANTY=1` `UI3656_WARRANTY_ROW_VISIBLE=1` `UI3656_SERVICE_LOADS=1` `UI3656_WARRANTY_ERROR_VISIBLE=1` `UI3656_TECH_BOTH_TABS=1` `UI3656_TECH_DEFAULT_SERVICE=1` `UI3656_TECH_WORK_ROW_VISIBLE=1` `UI3656_TECH_SERVICE_ROW_VISIBLE=1` `UI3656_SITE_MEMBER_BOTH_TABS=1` `UI3656_STAFF_BOTH_TABS=1` `UI3656_CUSTOMER_NO_TABS=1` `UI3656_DETAIL_OPENS=1` `UI3656_QUERY_ORDER_OPENS=1` `UI3656_NO_JS_ERRORS=1` `R2_UI_EXIT=0`；derived：DOM `.ant-tabs-tab` 标签集合、表格行文本、Alert 文案、Modal 文本、fetch 调用 URL | 任一店员/维修师缺 Tab 或默认 Tab 错误；site_member 仍隐藏；customer 出现内部 Tab 或请求内部端点；403 仍显示「暂无数据」空表；深链不弹详情；JS 异常或 exit 非 0 → 对应 token 0 → FAIL |
| R3 | PC headless Chromium：NotificationCenter + MemoryRouter location probe；mock GET /api/notifications 返回 (a) repair_svc_quote + ref_id=6016c22e-97e5-4e29-86ef-0ab32c84ac0e；(b) 同 action 缺 ref_id；(c) invite_manage；mock POST `/api/notifications/:id/read` 200；记录 fetch 调用 | `bash scripts/verify-3656.sh r3`（`node scripts/verify-3656-ui.mjs notif` 经 heavy-run） | `docs/evidence/3656/R3-notification-route-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_NOTIF_NAVIGATE=1` `UI3656_NOTIF_ORDER_QUERY=1` `UI3656_NOTIF_READ_POST=1` `UI3656_NOTIF_MISSING_ID_BASE=1` `UI3656_NOTIF_INVITE_STILL=1` `R3_UI_EXIT=0`；derived：location path/search 与 read POST 次数 | 点击仅标已读无导航、缺 order_id、缺 id 不跳列表、invite 不再跳 /staff/invites、JS 异常/exit 非 0 → FAIL |
| R4 | 源码真身 + 纯函数输入：`checkPermission` functionalRoles 正负例与 requireAll；`resolveRepairListAccess` owner/staff（site_member/site_admin/merchant_staff/163）/纯维修师/customer/空输入；`resolveRepairActiveTab`、`sumRepairServiceQuoteCents`、`resolveNotificationRoute` 全分支；源码读取断言 App.jsx/MerchantRepairList.jsx/NotificationCenter.jsx/menuPermissions.js | `bash scripts/verify-3656.sh r4`（`cd frontend-pc && node --test tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs src/config/menuPermissions.test.js`） | `docs/evidence/3656/R4-node-tests.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_PERM_FUNCTIONAL_ROLE=1` `T3656_REPAIR_MENU_STAFF_VISIBLE=1` `T3656_ACCESS_STAFF_BOTH=1` `T3656_ACCESS_TECH_BOTH=1` `T3656_ACCESS_OWNER_BOTH=1` `T3656_ACCESS_CUSTOMER_NONE=1` `T3656_NOTIF_ROUTE_REPAIR=1` `T3656_NOTIF_ROUTE_MISSING_ID=1` `T3656_NOTIF_ROUTE_INVITE=1` `T3656_NOTIF_ROUTE_UNKNOWN=1` `R4_NODE_TEST_EXIT=0`；derived：stdout token 值全 1、node test exit 0 | 仅 functionalRoles 未命中被放行；staff/site_member 菜单不可见；访问矩阵任一角错；通知路由分支错；既有 menuPermissions 测试失败；exit 非 0 → FAIL |
| R5 | fix commit 后干净工作树；Node 可用；frontend-pc 依赖已装；ESLint 覆盖变更 PC 源文件；既有 node tests `src/config/menuPermissions.test.js`/`src/utils/businessRole.test.js`；fresh `npm run build` | `bash scripts/verify-3656.sh r5`（heavy-run host 锁） | `docs/evidence/3656/R5-pc-lint-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0`；derived：ESLint no-undef 计数 0、dist 构建产物存在 | ESLint 失败或 no-undef>0；既有 node tests 失败；build 失败；exit 非 0 → FAIL |
| R6 | 移动端 vitest 夹具：staff（JWT fn_roles=[site_member]，`/site-members/me` 返回 roles=[site_member]，mock GET /api/repair-requests 返回工单 S1，mock GET /api/repair-services?scope=site 返回服务单 4A4100 且记录 URL）；tech（JWT fn_roles=[repair_technician]，/site-members/me roles=[repair_technician]，/repair-services?scope=mine 返回待报价单 P1，/repair-requests 返回本人 W-OWN 与未认领 W-UNCLAIMED）；163（fn_roles=[site_member,repair_technician,site_admin]）；customer（role=USER）；另 staff 场景 `/repair-services?scope=site` 返回 403 code=40305 | `bash scripts/verify-3656.sh r6`（vitest `scripts/page-smoke/repair-visibility-3656.test.jsx` 经 heavy-run，Node22） | `docs/evidence/3656/R6-mobile-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`M3656_STAFF_BOTH_TABS=1` `M3656_STAFF_WORK_ROW=1` `M3656_STAFF_SERVICE_ROW=1` `M3656_STAFF_SERVICE_SCOPE_SITE=1` `M3656_STAFF_ERROR_VISIBLE=1` `M3656_TECH_DEFAULT_SERVICE=1` `M3656_TECH_WORK_OWN_UNCLAIMED=1` `M3656_TECH_SERVICE_MINE=1` `M3656_TECH_NO_ADMIN_CALL=1` `M3656_COMBINED_BOTH=1` `M3656_CUSTOMER_UNAFFECTED=1` `R6_VITEST_EXIT=0`；derived：渲染 DOM 文本含 4A4100/S1/W-OWN/W-UNCLAIMED/错误文案；fetch 调用 URL 列表 | staff 缺双 Tab 或服务单未用 scope=site；403 仍静默空列表；纯维修师默认非服务单或工单缺本人/未认领或请求管理端点；163 缺 Tab；customer 出现内部 Tab；vitest 失败/exit 非 0 → FAIL |
| R7 | fix commit 后干净工作树；Node22；移动依赖已装；ESLint 覆盖 `frontend-mobile/src/pages/MyRepairs.jsx` 等改动文件；vitest 相关回归 `repair-visibility-3656.test.jsx` 与 `repair-merchant-tech-3613.test.jsx`；fresh `npm run build:h5` 与 `npm run build:weapp`；wxml 原生 HTML 探针 | `bash scripts/verify-3656.sh r7`（heavy-run host 锁） | `docs/evidence/3656/R7-mobile-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`M3656_ESLINT_EXIT=0` `M3656_ESLINT_UNDEF=0` `M3656_REGRESSION_VITEST_EXIT=0` `M3656_H5_BUILD_EXIT=0` `M3656_WEAPP_BUILD_EXIT=0` `M3656_WXML_RAW_HTML=0`；derived：wxml 命中数 0、dist-weapp/dist-h5 产物存在 | ESLint no-undef>0；回归 vitest 失败；H5 或 weapp 构建失败；wxml 探针 count>0（原生 HTML 交互/媒体标签泄漏）；exit 非 0 → FAIL |
| R8 | 修后树 5 篇文档真身；`grep -F` 关键片段（每篇至少 1 组命中） | `bash scripts/verify-3656.sh r8`（静态 grep 断言） | `docs/evidence/3656/R8-docs-sync.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_DOC_UI=1` `T3656_DOC_API=1` `T3656_DOC_PERMS=1` `T3656_DOC_CASES=1` `T3656_DOC_REPAIR=1` `R8_CMD_EXIT=0`；derived：grep 命中片段含新口径关键句 | 任一文档缺关键片段（如 ui 缺双 Tab/scope=site、api 缺统一可见性/未认领/门控、permissions 缺 JWT fn_roles 并集、cases 缺店员/维修师双 Tab 或消息直达、repair.md 缺未认领口径）→ 对应 token 0 → FAIL |

### Assertions

- headers：每条产物首行严格 provenance `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3656`；`contract-tokens.sh --verify` 校验）。
- row count：每条产物恰好 1 个 `RESULT: PASS` 尾行；合同 token 全部出现且值等于期望；runner 自检不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论。
- ID set：R1–R8 token 名称逐字一致，禁止改名/增删；负例 token 必须为 1（对应反向场景被正确拒绝）。
- language：用户可见文案中文（维修工单/服务单/暂无权限执行此操作/当前账号无权执行此操作/加载维修工单失败/加载维修服务单失败/加载失败），不得回显英文业务码作标签。
- provenance：全部产物在 fix commit 之后干净 worktree 生成；`evidence.json` 的 `commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`enum-validation.md`。
- negative：见各 G0 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3656.sh r1` | `docs/evidence/3656/R1-backend-visibility.txt` | `B3656_BACKEND_BUILD_EXIT=0` `B3656_TEST_EXIT=0` `B3656_OWNER_WORK_ALL=1` `B3656_STAFF_SITE_WORK=1` `B3656_STAFF_SERVICE=1` `B3656_TECH_OWN_SERVICE=1` `B3656_TECH_OWN_WORK=1` `B3656_TECH_UNCLAIMED_WORK=1` `B3656_TECH_EXCLUDES_OTHER_ASSIGNED=1` `B3656_TECH_EXCLUDES_FOREIGN=1` `B3656_STAFF_EXCLUDES_FOREIGN=1` `B3656_STALE_SITE_ROLE_JWT_FN_RECOGNIZED=1` `B3656_ENSURE_SITE_MEMBER_NO_DOWNGRADE=1` `B3656_CUSTOMER_OWN_WORK=1` `B3656_DETAIL_TECH_OWN_ONLY=1` `B3656_ROUTE_CUSTOMER_DENIED=1` | 同左，末行 `RESULT: PASS` | 维修师看到他人已指派/跨商户工单或看不到本人/未认领工单；店员看不到本商户服务单/本网点工单；163 仍 403 空列表；ensureSiteMember 丢失多角色；顾客看到内部工单；维修师详情读他人服务单；build/test exit 非 0；任一为 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3656.sh r2` | `docs/evidence/3656/R2-role-tabs-ui.txt` | `UI3656_OWNER_BOTH_TABS=1` `UI3656_OWNER_DEFAULT_WARRANTY=1` `UI3656_WARRANTY_ROW_VISIBLE=1` `UI3656_SERVICE_LOADS=1` `UI3656_WARRANTY_ERROR_VISIBLE=1` `UI3656_TECH_BOTH_TABS=1` `UI3656_TECH_DEFAULT_SERVICE=1` `UI3656_TECH_WORK_ROW_VISIBLE=1` `UI3656_TECH_SERVICE_ROW_VISIBLE=1` `UI3656_SITE_MEMBER_BOTH_TABS=1` `UI3656_STAFF_BOTH_TABS=1` `UI3656_CUSTOMER_NO_TABS=1` `UI3656_DETAIL_OPENS=1` `UI3656_QUERY_ORDER_OPENS=1` `UI3656_NO_JS_ERRORS=1` `R2_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | 任一店员/维修师缺双 Tab 或默认 Tab 错误；site_member 仍隐藏；customer 出现内部 Tab 或请求内部端点；403/40305 静默空表；深链不弹详情；Chromium 缺失/JS 异常/exit 非 0；任一 token 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3656.sh r3` | `docs/evidence/3656/R3-notification-route-ui.txt` | `UI3656_NOTIF_NAVIGATE=1` `UI3656_NOTIF_ORDER_QUERY=1` `UI3656_NOTIF_READ_POST=1` `UI3656_NOTIF_MISSING_ID_BASE=1` `UI3656_NOTIF_INVITE_STILL=1` `R3_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | 点击只标已读无导航或未 POST read；location 缺 `order_id` 或值错；缺 ref_id 不跳列表；invite_manage 不再跳 `/staff/invites`；JS 异常/exit 非 0；任一 token 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3656.sh r4` | `docs/evidence/3656/R4-node-tests.txt` | `T3656_PERM_FUNCTIONAL_ROLE=1` `T3656_REPAIR_MENU_STAFF_VISIBLE=1` `T3656_ACCESS_STAFF_BOTH=1` `T3656_ACCESS_TECH_BOTH=1` `T3656_ACCESS_OWNER_BOTH=1` `T3656_ACCESS_CUSTOMER_NONE=1` `T3656_NOTIF_ROUTE_REPAIR=1` `T3656_NOTIF_ROUTE_MISSING_ID=1` `T3656_NOTIF_ROUTE_INVITE=1` `T3656_NOTIF_ROUTE_UNKNOWN=1` `R4_NODE_TEST_EXIT=0` | 同左，末行 `RESULT: PASS` | 仅 functionalRoles 未命中被放行；staff/site_member 菜单不可见；访问矩阵任一角错；通知路由任一分支错；既有 menuPermissions 测试失败或 node test exit 非 0；任一 token 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3656.sh r5` | `docs/evidence/3656/R5-pc-lint-build.txt` | `T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0` | 同左，末行 `RESULT: PASS` | ESLint 失败或 no-undef>0；既有 node tests 失败；npm run build 失败；任一 exit 非 0 即 FAIL | dev |
| R6 | `bash scripts/verify-3656.sh r6` | `docs/evidence/3656/R6-mobile-ui.txt` | `M3656_STAFF_BOTH_TABS=1` `M3656_STAFF_WORK_ROW=1` `M3656_STAFF_SERVICE_ROW=1` `M3656_STAFF_SERVICE_SCOPE_SITE=1` `M3656_STAFF_ERROR_VISIBLE=1` `M3656_TECH_DEFAULT_SERVICE=1` `M3656_TECH_WORK_OWN_UNCLAIMED=1` `M3656_TECH_SERVICE_MINE=1` `M3656_TECH_NO_ADMIN_CALL=1` `M3656_COMBINED_BOTH=1` `M3656_CUSTOMER_UNAFFECTED=1` `R6_VITEST_EXIT=0` | 同左，末行 `RESULT: PASS` | staff 缺双 Tab 或服务单未用 scope=site；403 静默空列表；纯维修师默认非服务单或缺本人/未认领工单或请求管理端点；163 缺 Tab；customer 出现内部 Tab；vitest 失败/exit 非 0；任一 token 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3656.sh r7` | `docs/evidence/3656/R7-mobile-build.txt` | `M3656_ESLINT_EXIT=0` `M3656_ESLINT_UNDEF=0` `M3656_REGRESSION_VITEST_EXIT=0` `M3656_H5_BUILD_EXIT=0` `M3656_WEAPP_BUILD_EXIT=0` `M3656_WXML_RAW_HTML=0` | 同左，末行 `RESULT: PASS` | ESLint no-undef>0；相关回归 vitest 失败；H5/weapp 构建失败；wxml 原生 HTML 探针 count>0；任一 exit/值非 0 即 FAIL | dev |
| R8 | `bash scripts/verify-3656.sh r8` | `docs/evidence/3656/R8-docs-sync.txt` | `T3656_DOC_UI=1` `T3656_DOC_API=1` `T3656_DOC_PERMS=1` `T3656_DOC_CASES=1` `T3656_DOC_REPAIR=1` `R8_CMD_EXIT=0` | 同左，末行 `RESULT: PASS` | 任一文档缺关键片段（ui 缺双 Tab/scope=site/REPAIR_LIST_PERMISSION、api 缺统一可见性/未认领/门控、permissions 缺 JWT fn_roles 权威并集、cases 缺店员/维修师口径或消息直达、repair.md 缺未认领）→ 对应 token 0 → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3656/R1-backend-visibility.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R2-role-tabs-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R3-notification-route-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R4-node-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R5-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R6-mobile-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R7-mobile-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R8-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  - 需求口径：Issue #3656 评论 5/7/8（Owner 2026-12-19 明确口径）与 #3663 正文（已并入本单）。
  - 后端路由/门控：`backend/main.go:883-896`（`GET /api/repair-requests`、`GET /api/repair-requests/:id`）、`:912`（`GET /api/merchant/repair-requests` + `RequireRole("OWNER")`）、`:494`（`GET /api/admin/repair-services` + `RequireCusPerm("repair:read")`）、`:707-710`（`GET /api/repair-services` → `ListTasks`）、`:856`（`GET /api/user/repair-services/:id`）。
  - 后端实现：`backend/handlers/repair_request.go:30-90`（List staff/merchant tech 旧范围）、`backend/handlers/repair_admin.go:18-80`（merchant 列表旧范围）、`backend/handlers/repair_service_admin_2129.go:21-160`（商户解析 + 旧门控）、`backend/handlers/repair_service.go:337-361`（staff allowed）、`:648-680`（Get 可见性）、`:874-904`（siteAdminMerchantTenants 读本地 roles）、`:1996-2120`（ListTasks scope=mine/site + repairServiceMerchantLevel）、`backend/handlers/repair.go:624-650`（resolveOperatorSiteMemberships）、`backend/handlers/iam_proxy.go:1142-1167`（ListUsersWithToken 无 functional_roles）、`:1331-1390`（ensureSiteMember 单值覆盖）。
  - 后端角色/同步事实：`backend/services/role_derive.go:1-160`（DeriveRoles/功能角色码）、`backend/services/role_templates.go:28-82`（模板权限：site_member 无 repair:read、repair_technician 仅 instrument:read/maintain/repair:start/complete）、`backend/services/iam_client.go:1520-1579`（GetUserRelations 返回 functional_roles）、`backend/middleware/iam.go:624-677`（GetBusinessRole 派生）、`:511`（GetFunctionalRoles）。
  - 前端既有实现：`frontend-pc/src/App.jsx:240-335`（JWT `fn_roles` 写入 `user_info.roles`）、`frontend-pc/src/config/menuPermissions.js:50-137`（checkPermission functionalRoles/REPAIR_LIST_PERMISSION）、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx:70-155,225-520`、`frontend-mobile/src/utils/role.js`。
  - 文档权威：`docs/spec/ui/ui.md:4328,4406-4420`（3.29/3.28.5/附录 A）、`docs/spec/api/api.md` §7.12/§7.15、`docs/spec/permissions.md:39,42,315-316`、`docs/cases/repair-service.md` RS-14/角色矩阵、`docs/cases/repair.md`。
- **差异核对**：`git fetch origin --prune` 后 `HEAD == origin/develop @ 3ff8c19f4`；Rev1 合并提交 `75bc699c4`（merge `64d36fa5d`）在树上；#3663 CLOSED 重复单；未发现并发修改本单目标文件的最新提交超出基线。
- **端点核对（Endpoint Table Rule）**：`bash scripts/api-endpoint-check.sh --check tmp/plan-3656-rev2.md` → `OK=n UNKNOWN=0 TOTAL=n`（本计划仅引用已注册端点，不新增端点；维修写操作端点在 Out of Scope 中排除）。
- **损坏输入拒绝**：
  - `resolveRepairCallerScope` 对未知/空 `roles`、缺失 local user、空 org/tenant fail-closed（不升权，不回落全商户）；
  - `applyWorkOrderVisibility` 对 `worker_id` NULL/空串与非终态处理兼容；`status`/`type` 特殊值不得绕过类型隔离（工单 `type <> 'service'`、服务单 `type = 'service'`）；
  - 前端 `resolveRepairListAccess` 对未知/损坏 userInfo 返回空 Tab（权限提示），不静默空表；通知解析对非法 JSON/非字符串安全返回/回退；
  - 移动端列表渲染对 `null`/缺字段安全解引用（既有 `detail` 空值防护延续）。
- **工具预检（light 边界）**：本轮只读命令；未运行重命令；PC 无 vitest → 纯逻辑 `node --test`，PC UI 用 esbuild + headless Chromium（`scripts/verify-3656-ui.mjs`，Chromium 缺失 exit 2 判 FAIL 不得 SKIP）；移动 UI 用既有 vitest + `@testing-library/react` page-smoke；Go 定向 `-run '^TestRepairVisibility3656_'` 经 `scripts/heavy-run.sh --scope host`；盲区：mock fetch/headless 无法覆盖真实预生产 token 与真机，真机/预生产人工复核归验收清单（不阻塞本单代码验收）；`ensureSiteMember` 同步对 IAM 用户列表缺 functional_roles 的现实盲区以「读侧并集 + 写侧不降级」双保险覆盖。

## Decision Lock

| 决策 | 责任人 | 锁定条件 | 未锁定时的处理 |
|------|--------|----------|----------------|
| D1 统一可见性语义与能力判定（target_semantics） | Architect（依据 Owner 2026-12-19 评论 5/8） | 目标口径 `target_semantics` 为唯一权威（`historical_baseline` 仅作被修正基线）：店员/OWNER 见本商户/本网点服务单与工单；维修师见本人服务单（`technician_id` 双键）、本人工单（`worker_id` 双键）、未认领工单（`worker_id` 空且 `status NOT IN ('closed','cancelled')`）；网点店员工单范围=其 active `site_members` 站点；`MerchantWideStaff`（OWNER/merchant_admin/merchant_staff）=本商户全部；服务单店员=本商户 `MerchantScopes`（含 membership site 商户锚，修复 163）；跨商户/共享 tenant 严格隔离；详情复用同一 Go 谓词 | 任一方向越权/漏权或角色矩阵与 Owner 口径不符 → R1/R2/R6 负例红，回 Architect 更新计划 |
| D2 本地 `site_members` 与 IAM `fn_roles` 口径/同步 | Architect | 能力以 IAM JWT `fn_roles` 为权威，读侧并集本地 `site_members.EffectiveRoles()`；`ensureSiteMember` 用 `mergeSiteMemberRoles` 保留多角色不降级；不修改 `backend/services/role_templates.go` 权限模板、不给 `repair_technician` 授予 `repair:read` | 若出现必须改权限模板/跨仓 IAM 同步协议 → 另立 Issue，不在本单绕过 |
| D3 路由门控迁移 | Architect | 移除 `GET /api/merchant/repair-requests` 的 `RequireRole("OWNER")` 与 `GET /api/admin/repair-services` 的 `RequireCusPerm("repair:read")`，两者改为 authRequired + 显式租户范围 + handler 内统一谓词门控（无能力：merchant list 403/40300，admin services 403/40305）；不新增端点、不改既有写操作门控 | 门控绕过或顾客可读内部单 → R1 `ROUTE_CUSTOMER_DENIED` 红 |
| D4 PC Tab/端点/默认 Tab | Architect | 店员/OWNER/维修师均双 Tab `['warranty','service']`；店员/OWNER 默认维修工单，纯维修师默认服务单；统一调用 `GET /api/merchant/repair-requests` 与 `GET /api/admin/repair-services`（纯维修师服务单不传 start/end，店员/OWNER 默认近 30 天）；`site_member` 通过 `functionalRoles` 可见；错误显式 Alert；深链与通知路由保留；PC 不新增报价表单 | 与旧测试/文档冲突按「语义变更」表翻转，不得保留旧断言 |
| D5 移动端展示 | Architect | 店员双 Tab（服务单走 `GET /api/repair-services?scope=site`）；维修师默认服务 Tab 工作台（`scope=mine`）+ 工单 Tab 本人/未认领（`GET /api/repair-requests`）；merchant_staff/merchant_admin 也拉取工单；顾客保持原视图；错误显式文案+重试；仅用 Taro 组件不新增原生 HTML 交互/媒体标签；不重写 `TechRepairSections` 既有行为 | 移动端 403 静默空表或缺 Tab/数据 → R6 红；原生 HTML 泄漏 → R7 wxml 探针红 |
| D6 文档权威 | Architect | 以 `## Core Update` 5 篇文档为目标口径；`docs/topics/iam/iam.md` symlink 不改；无权限位/模板变更不需改 `docs/spec/features.md` | 文档未同步或留旧口径 → R8 红 / 审计 REJECT |
| D7 验证边界与证据形态 | Architect | R1 定向 Go 测试 + `go build`；R2/R3 PC headless Chromium 真实 DOM；R4 PC `node --test`；R5 PC ESLint+node tests+build；R6 移动 vitest page-smoke 真实 render；R7 移动 ESLint+回归+build:h5+build:weapp+wxml 探针；R8 文档 grep；重命令逐条 heavy-run host；不跑全量 `go test ./...`、不跑全量 smoke；`### Gate Scope` 绑定 Gate-Board #2450 | 不得以 build/静态探针代替渲染证据；Chromium 缺失 exit 2 判 FAIL；全量回归归批次 gate |
| D8 selector 未识别标签 | Architect | `mobile`/`notification` 为未识别宽泛标签（`WARN:CHECK_UNKNOWN_TAG`），不阻塞；未选中模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED` | 不阻塞；后续若新增标签按 selector 重选 |
| D9 范围边界 | Architect | 不修改 `backend/services/role_templates.go` 权限模板、不新增权限码/DB 字段/迁移/端点；不实现 PC 报价/加价/完成；不重写 `NotificationCenter` 路由语义、移动端 MessageDetail 跳转；不修改 `frontend-mobile` 顾客创建/服务流程；`pending-dispatch` 不扩面（保持 #2122 现状）；不改 `docs/topics/iam/iam.md`；不回归 `docs/spec/features.md` | 发现同族缺陷记录/另立 Issue，不带病 PASS |
| D10 语义权威标记 | Architect | `target_semantics`（Owner 2026-12-19 口径）为唯一权威；`historical_baseline` 仅指 Rev1 已合并实现（75bc699c4）及 #2122/#2129/#3656 Rev1 旧断言，用于对照翻转 | 混用历史基线与目标口径导致歧义 → 回 Architect |

## Out of Scope

- 不修改 `backend/services/role_templates.go`（不授予 `repair_technician` `repair:read`，不调整 `site_member`/`site_admin`/`merchant_staff` 权限位）、不新增权限码、不修改 IAM 仓库或跨仓 IAM 同步协议。
- 不新增/修改 DB 模型、表、迁移、`defaultMigrationArtifacts`/`modelsToValidate`（无结构变更）；不新增 API 端点。
- 不实现 PC 维修师报价/加价/完成修理/收货表单；这些动作保持在移动端工作台（#3613 已覆盖）。
- 不修改 `GET /api/repair-services/pending-dispatch` 的 #2122 商户层级门控；不重写 `repairServiceTenantScope`/`merchantScopeIDs2247` 既有跨商户隔离语义（只复用并补 membership 商户锚）。
- 不修改顾客创建维修服务单/维修服务详情支付/评价流程；不修改 `frontend-mobile/src/pages/MessageDetail.jsx` 既有移动端通知跳转；不改 `frontend-mobile/src/components/TechRepairSections.jsx` 六组查询与报价/加价/完成交互；不改变 `NotificationCenter.jsx` 与 `notificationRoute.js` 的既有动作路由语义（仅回归）。
- 不修改 `docs/topics/iam/iam.md`（外部 symlink 禁改）、`docs/spec/features.md`、`docs/spec/account-lifecycle.md`；不修改 `docs/release-checklist.md` 等发布文档；不执行预生产部署、`make release`、`weapp-upload-*`、真机人工复核（验收清单承担）。
- 不重写既有 `scripts/verify-3623-ui.mjs` 与既有测试语义（除「语义变更」表中必须翻转的断言）；不处理 `repair_svc_*` 以外的通知动作（如 `order`/`damage_accept_reject`），如需扩展另立 Issue。
- 不删除旧 `docs/evidence/3656/` 之外的历史证据；不修改 `scripts/plan-lint.sh` 等共享校验器。

## Dependencies

none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑后端定向 Go 测试/构建、PC 定向 node 测试/ESLint/build/headless DOM、移动定向 vitest/ESLint/build:h5/build:weapp/wxml 探针与文档静态断言；全量回归由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: L
- Basis: 后端 8 个实现文件（1 新 + 7 改）+ 4 个测试文件；PC 6 个源文件/测试更新；移动 1 个页面 + 1 个新 vitest 页面烟雾测试；2 个验证脚本更新；5 篇文档；8 条证据合同行；无迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `backend/handlers/repair_visibility.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/repair_admin.go`
- `backend/handlers/repair_service_admin_2129.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/repair.go`
- `backend/handlers/iam_proxy.go`
- `backend/main.go`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/utils/businessRole.js`
- `frontend-pc/src/utils/repairAccess.js`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/src/components/NotificationCenter.jsx`
- `frontend-pc/src/utils/notificationRoute.js`
- `frontend-mobile/src/pages/MyRepairs.jsx`

测试与证据脚本：

- `backend/handlers/repair_visibility_3656_test.go`
- `backend/handlers/repair_service_receive_2116_test.go`
- `backend/handlers/repair_service_reassign_2229_test.go`
- `backend/handlers/repair_service_2513_test.go`
- `frontend-pc/tests/repairAccess-3656.test.mjs`
- `frontend-pc/tests/notificationRoute-3656.test.mjs`
- `frontend-pc/src/config/menuPermissions.test.js`
- `frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx`
- `scripts/verify-3656.sh`
- `scripts/verify-3656-ui.mjs`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `docs/cases/repair-service.md`
- `docs/cases/repair.md`

证据产物：

- `docs/evidence/3656/plan.md`
- `docs/evidence/3656/evidence.json`
- `docs/evidence/3656/pre-ready-3656.json`
- `docs/evidence/3656/R1-backend-visibility.txt`
- `docs/evidence/3656/R2-role-tabs-ui.txt`
- `docs/evidence/3656/R3-notification-route-ui.txt`
- `docs/evidence/3656/R4-node-tests.txt`
- `docs/evidence/3656/R5-pc-lint-build.txt`
- `docs/evidence/3656/R6-mobile-ui.txt`
- `docs/evidence/3656/R7-mobile-build.txt`
- `docs/evidence/3656/R8-docs-sync.txt`

旧 Rev1 证据产物清理（删除）：

- `docs/evidence/3656/R1-tech-repair-list-ui.txt`
- `docs/evidence/3656/R6-docs-sync.txt`

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 维修师/店员打开 PC `/repair/requests` 默认工单 Tab 空表且网络 403/40300 | 非 OWNER（STAFF 店员/维修师）调用 `GET /api/merchant/repair-requests`（路由 RequireRole OWNER） | 后端路由/处理器仍 OWNER-only；Rev1 仅前端隐藏/限制，未建统一鉴权谓词 | 无按角色后端可见性测试；无店员/维修师 PC 真实 DOM 用例 | `GET /api/repair-requests` 员工/技师范围同样硬编码；移动端同用该端点 | 后端统一 `repairCallerScope` + 路由移除 OWNER 门控 + handler 谓词；前端双 Tab | R1 按角色列表矩阵（OWNER/店员/维修师/跨商户）；R2 真实 DOM 双 Tab + 行渲染 | 单点谓词 `repair_visibility.go`；PC/移动端/接口共用；R1/R2/R6 角色矩阵锁定 |
| 店员（含 163）服务单列表为空或 403/40305 | 纯维修师无 repair:read（路由 RequireCusPerm）；163 JWT fn_roles 含 site_admin 但本地 site_members.roles 仅 site_member → merchant 解析失败 | 路由权限位与角色能力错配；`siteAdminMerchantTenants` 只读陈旧本地 roles；ensureSiteMember 覆盖多角色 | #2122/#2129 断言「网点账号不可见/空」固化旧口径；无 JWT fn_roles 与本地 roles 不一致用例 | `GET /api/repair-services?scope=site`、`GET /api/user/repair-services/:id`、`siteAdminMerchantTenants`、reassign 门控 | 统一服务单谓词（店员 MerchantScopes / 维修师本人）+ 读侧 JWT fn_roles 并集 + ensureSiteMember 不降级 | R1 `STALE_SITE_ROLE_JWT_FN_RECOGNIZED`/`STAFF_SERVICE`/`TECH_OWN_SERVICE`；翻转 2116/2229/2513 旧断言 | 单源 `EffectiveRoles` + `effectiveSiteMemberships`；权限文档明确 JWT 权威并集；R1 负例 |
| 维修师可见本商户全部工单（含他人已指派）或看不到未被认领工单 | 纯维修师调用工单列表/详情；`List` 取商户全部站点且无 worker 过滤；移动端还带固定 status 过滤 | 工单可见性没有「本人/未认领」语义，且 PC/移动端列表端点规则分裂 | 无「他人已指派不可见」「未认领可见」「本人已指派可见」三类断言 | `GET /api/merchant/repair-requests`、`GET /api/repair-requests/:id`、`canViewRepairRequest` | `applyWorkOrderVisibility` 统一带 worker 双键 + 未认领非终态 + 商户范围；详情同谓词 | R1 `TECH_OWN_WORK`/`TECH_UNCLAIMED_WORK`/`TECH_EXCLUDES_OTHER_ASSIGNED`/`TECH_EXCLUDES_FOREIGN`/`DETAIL_TECH_OWN_ONLY`；R6 移动工单 Tab 本人+未认领 | 单一谓词 + 负例测试；移动端不传角色固定 status 过滤；文档 §7.12 同步 |
| 纯维修师可凭 ID 读取他人服务单详情 | `GET /api/user/repair-services/:id` 对任意 staff 按租户放行 | 详情只用 `isRepairStaffRole` + 租户范围，未区分仅维修师应只看本人单 | 无「维修师读他人服务单 403/404」负例 | `Get` 详情、服务单列表、通知深链打开详情 | `canViewServiceOrder` 统一：店员商户范围、维修师仅 isAssignedTechnician 双键 | R1 `DETAIL_TECH_OWN_ONLY` 正负例；R2 深链详情仅对授权角色 mock 200 | 列表/详情同一 Go 谓词；R1 覆盖跨商户与跨人 |
| 移动端店员「服务单」Tab 空白 / 纯维修师工单 Tab 无本人或未认领单 | `MyRepairs` 仅 site 角色拉 `/repair-requests` 且带旧 status 白名单；员工服务单 Tab 无列表；员工角色未含 merchant_staff/merchant_admin | 前端按旧 #2050/#2122 角色互斥写成两套；后端 scope=site 对网点恒空 | #3613 只测纯技师默认服务 Tab 与 quote 表单，无店员服务单/工单与 403 错误用例 | `MyRepairs.jsx` fetchRepairs/服务区、`Profile.jsx` 入口、移动端 `GET /api/repair-services?scope=site` | 后端统一服务单/工单谓词；移动端双 Tab 按角色拉取并显式错误 | R6 真实 render/fireEvent：staff 双 Tab/4A4100/scope=site/403 错误；tech 默认服务单 + W-OWN/W-UNCLAIMED；163 组合；R7 回归 | R6 vitest 页面烟雾 + R7 wxml 探针；D5 明确移动展示与错误态；不新增原生 HTML |
| 403/500/网络失败显示成空表或静默空列表（「暂无数据」冒充无权限） | 前端列表请求非 20000/抛错未 catch 或忽略 | Rev1 只改 PC 部分错误态；移动端 `catch {}` 与非 20000 忽略；接口层权限错误与空数组混用 | 无不静默空表负例断言（旧 UI 用例只 happy path） | WarrantyList、ServiceList、MyRepairs 三个列表、详情 Modal | PC 已有 loadError Alert 模式保留并覆盖新端点；移动新增 workError/serviceError + 错误文案；后端跨权限返回 403 而非 200 空列表 | R2 `WARRANTY_ERROR_VISIBLE` + customer 无 Tab；R6 `STAFF_ERROR_VISIBLE`；R1 `ROUTE_CUSTOMER_DENIED` | 统一错误处理模式；G0 负例要求 403 页面不含「暂无数据」；文档写入错误态口径 |
| `site_members.roles` 被 IAM 同步覆盖丢多角色（site_admin/repair_technician 降级 site_member） | `ensureSiteMember` 角色不一致时写单值 roles；IAM 用户列表无 functional_roles 无法恢复 | 本地派生镜像写侧无并集保护，读侧只信本地 | 无「已有 site_admin+repair_technician 行经 ensureSiteMember 后仍保留」断言 | `ensureSiteMember`、`mapIAMRoleToSiteRole`、`site_members` 多角色 #2034/#2482 路径、GetMyRoles 读侧 | `ensureSiteMember` 使用 `mergeSiteMemberRoles` 保留多角色；读侧 JWT fn_roles 并集覆盖 | R1 `ENSURE_SITE_MEMBER_NO_DOWNGRADE` + `STALE_SITE_ROLE_JWT_FN_RECOGNIZED`；R2/R6 163 组合角色可见 | 角色码/JWT 单源合并；文档 permissions 记录权威并集；保留既有 #2482 merge 函数复用 |
| 通知点击维修消息只标已读不跳转（Bug 2 回归风险） | `repair_svc_*` 或 `ref_type=repair_service` 动作未命中路由；缺 ref_id 时无响应 | 旧 `ACTION_ROUTES` 仅 invite_manage；缺 id 无回退 | 无 NotificationCenter 点击与 location 断言（#2114/#3623 只测 invite） | `repair_svc_receive/review/adjust/declined/reassign`、`info` + ref_type=repair_service、缺 ref_id | 保留 `notificationRoute.js` 纯解析 + NotificationCenter 先读后跳 | R3 真实 DOM 三场景；R4 全分支 node test；R2 深链可打开详情 | 保留原修复并纳入每轮合同；R3 缺 id/invite 负例；文档 RS-14/§3.28.5 固化 |

*Model: DeepSeek V4.1 Flash 1214*

