## Accepted Plan (Rev 3)

Issue: #3656 — [Bug][PC] 维修师后台维修工单列表为空（服务单 Tab 无权限/接口 403）+ repair_svc_quote 消息点击无响应
Checks-Index: v1

Tags: bug, code:go, code:js, ui, mobile, notification

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,ui,mobile,notification" --files "backend/handlers/repair_visibility.go,backend/handlers/repair_claim.go,backend/handlers/repair_request.go,backend/handlers/repair_admin.go,backend/handlers/repair_service.go,backend/handlers/repair_service_admin_2129.go,backend/handlers/repair.go,backend/handlers/role.go,backend/handlers/technician_profile.go,backend/handlers/iam_proxy.go,backend/handlers/repair_visibility_3656_test.go,backend/handlers/repair_service_receive_2116_test.go,backend/handlers/repair_service_reassign_2229_test.go,backend/handlers/repair_service_2513_test.go,backend/handlers/repair_service_test.go,backend/handlers/repair_service_tenant_2134_test.go,backend/handlers/repair_service_2248_test.go,backend/handlers/repair_domain_explicit_scope_2261_test.go,backend/handlers/repair_request_merchant_tech_3613_test.go,backend/models/models.go,backend/database/db.go,backend/database/migrations/20261220001_repair_request_created_by.up.sql,backend/database/migrations/20261220001_repair_request_created_by.down.sql,backend/database/db_artifacts_3656_test.go,backend/main.go,frontend-pc/src/App.jsx,frontend-pc/src/config/menuPermissions.js,frontend-pc/src/components/ProtectedRoute.jsx,frontend-pc/src/utils/businessRole.js,frontend-pc/src/utils/repairAccess.js,frontend-pc/src/utils/notificationRoute.js,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-pc/src/components/NotificationCenter.jsx,frontend-pc/tests/repairAccess-3656.test.mjs,frontend-pc/tests/notificationRoute-3656.test.mjs,frontend-pc/src/config/menuPermissions.test.js,frontend-mobile/src/pages/MyRepairs.jsx,frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx,frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx,scripts/verify-3656.sh,scripts/verify-3656-ui.mjs,scripts/verify-3613.sh,scripts/audit-site-technician-3656.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/spec/permissions.md,docs/cases/repair-service.md,docs/cases/repair.md,docs/ops/repair-3656-163-account-fix.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> `WARN:CHECK_UNKNOWN_TAG mobile` / `WARN:CHECK_UNKNOWN_TAG notification`（宽泛标签非任务特征，登记于 Decision Lock D10）；`WARN:CHECK_CAP dropped=...` 未选中模块不打开，按内联最小步骤执行并记录：`SKIP:CHECK_NOT_SELECTED frontend-diag`（本单根因已由 Owner 预生产复测、接口响应与 Owner 2026-12-20 口径锁定，无 JS 运行时异常待诊断；前端以 R2/R6 真实 DOM 渲染兜底）、`SKIP:CHECK_NOT_SELECTED api-path-check`（端点由 `scripts/api-endpoint-check.sh --check` 核验，见 Input Truth）、`SKIP:CHECK_NOT_SELECTED contract-check`（新增 `created_by` 列与端点为加法性变更，无旧形式判别/迁移），`SKIP:CHECK_NOT_SELECTED migration-audit`（仅新增可空列，无替代型迁移）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（由 §1.6 角色×页面矩阵与 R2/R6 真实渲染覆盖）。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / selector / `api-endpoint-check.sh --check`；未运行 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`，未创建 worktree。
> **核心文档一致性**：已读 `AGENTS.md` `## Core Documents`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/cases/repair-service.md`、`docs/cases/repair.md`。上述文档当前写的是 Rev 2 旧口径（双 Tab 对所有角色、`scope=site`、JWT fn_roles 并集本地 site_members、服务单无默认优先级、无分配范围按钮/25-50 分页/时间标签/认领/创建人），与 Owner 2026-12-20 定稿口径冲突；计划标记 `[Core Update Required]`，先按 `## Core Update` 修订 5 篇核心文档与新增 runbook，再改实现与测试。`docs/topics/iam/iam.md` 为外部 symlink 不改。

## 0. 背景与现状（Rev 3 重写；baseline `origin/develop @ eabd03201`）

Owner 2026-12-19 ~ 2026-12-20 的复测与定稿口径是本单唯一目标口径。Rev 2 已合并（merge commit `41c2f39c3`，fix `929a15658`）但在预生产 1.0.140 复测后由 Owner 于 2026-12-20 以 `confirm fail-reopen policy=needMore` 退回并给出全量新口径（#3656 最新 Owner 评论，来源 #3667 / 人工复测反馈）。本 Rev 3 以 Owner 2026-12-20 评论为唯一 `target_semantics`；Rev 2 实现/断言/文档为 `historical_baseline`，冲突项在「语义变更与被翻转的既有断言」逐条翻转。

| # | 事实（可复现） | 位置 | 说明 |
|---|----------------|------|------|
| F1 | Owner 2026-12-20 定稿：菜单 `交易管理 → 维修管理`；面包屑 `TuneLoop / 交易管理 / 维修管理`；去掉页面内重复总标题；路由 `/repair/requests` 与通知深链保留；平台/系统管理员不在维修管理入口与接口放行范围 | Issue #3656 最新 Owner 评论（2026-12-20T03:08:43Z） | 本单唯一需求源 |
| F2 | Owner 角色矩阵：角色只按**当前登录组织关系**判定，不合并其它组织角色；商户级 `merchant_admin/merchant_staff/repair_technician`；网点级 `site_admin/site_member`；不得再用「JWT fn_roles ∪ 本地 site_members 角色」混合放大；商户员工非维修师=服务单/工单，工单按钮 全部/未分配；仅维修师=服务单/工单，工单 我的/未分配，服务单 我的；维修师+商户管理/员工=工单 全部/我的/未分配、服务单 全部/我的；网点管理员/网点员工=仅维修工单，按钮 全部（本网点）/我的（本人创建），无服务单 Tab 且服务单接口拒绝；服务单优先默认 Tab | Issue #3656 最新 Owner 评论 §2/§3/§6 | 覆盖 Rev 2 的「所有店员双 Tab + 服务单默认近 30 天」旧口径 |
| F3 | Owner 筛选/排序/分页/时间口径：两个 Tab 列表接口接收 `all|mine|unassigned`，服务端按当前登录组织角色返回允许范围，越权 scope 必须 403；服务端过滤 + `created_at DESC` + 分页 + `page_size` 白名单 25/50 默认 25 + 时间范围；前端不得拉全量再筛；时间筛选无常驻「全部（时间）」，默认全部时间，设置后显示可移除标签（×）取消；筛选/时间/按钮组变更回第 1 页；状态筛选默认文案「全部状态」；按钮组同一 Tab 内单选 | Issue #3656 最新 Owner 评论 §1/§3/§4/§6 | 当前实现无 scope 参数、page_size 20、服务单按 updated_at、默认近 30 天、无按钮组/标签/认领 |
| F4 | Owner 工单口径：全部=本商户全部工单（各网点 + 无网点归属；网点级=严格本网点）；我的=维修师（含组合身份）`worker_id` 匹配本人且**不含本人创建**，网点员工/管理员=`created_by` 匹配本人；未分配=本商户范围 `worker_id` 为空且状态排除 `closed/cancelled`；维修师可在 PC 认领未分配工单，认领并发安全、被他人认领返回明确错误；开始/结束维修仍在微信小程序 | Issue #3656 最新 Owner 评论 §3 | 当前 `repair_requests` 无 `created_by` 字段；无认领端点 |
| F5 | Owner 服务单口径：全部=本商户全部服务单；我的=`technician_id` 匹配当前维修师（兼容 IAM sub 与本地 users.id）；无未分配；商户管理员/直属员工仅全部；纯维修师仅我的；组合身份全部/我的；通知深链 `/repair/requests?tab=service&order_id=...` 在权限允许时直接打开详情，不受默认筛选限制 | Issue #3656 最新 Owner 评论 §3/§4 | Rev 2 站点员工可见服务单的旧口径作废 |
| F6 | Owner 数据前提：`repair_requests` 需新增/明确工单创建人字段（`created_by` 或等价）及迁移/回填策略；无创建人历史数据仅出现在「全部」，不进入任何人的「我的」 | Issue #3656 最新 Owner 评论 §4 | 迁移为加法可空列，历史行不回填 |
| F7 | Owner 账号修正：预生产 `linwx1978@163.com`（163）从 IAM「卡丹萨西铁营」网点组织关系移除 `repair_technician`（仅保留网点角色，本地 `site_members` 与 IAM 角色不一致一并核对/修正）；在 IAM「卡丹萨」商户组织关系迁入纯 `repair_technician` 身份（不加 `merchant_staff`）；刷新 token/缓存并验证；增加守卫/清理：网点组织不得绑定 `repair_technician`（预生产扫描当前仅 163 一条历史异常绑定，生产同步排查） | Issue #3656 最新 Owner 评论 §5；#3601 表格（163 当前 5 个登录点） | 预生产真实数据写操作属 Ops Follow-up（红线：AI 不得自行改预生产/生产数据）；本单交付守卫、只读巡检脚本与 runbook |
| F8 | 现有实现：`backend/handlers/repair_visibility.go` 合并 JWT fn_roles + 本地 site_members 做能力；`resolveRepairCallerScope` 无 context 维度；`role.go GetMyRoles` 无 `repair_access`；`repair_admin.go ListMerchantRepairRequests` 无 scope 参数、page_size 20；`repair_service_admin_2129.go` 无 scope、按 updated_at 排序、page_size 20；`repair_service.go ListTasks` 仅 `mine|site` 且 `site` 允许店员本商户；`repair_request.go Get` 先按 `repairServiceTenantScope` 过滤 | `backend/handlers/repair_visibility.go:1-406`、`repair_admin.go:18-80`、`repair_service_admin_2129.go:1-155`、`repair_service.go:1996-2169`、`repair_request.go:250-360`、`role.go:16-120`、`backend/main.go:494,709,883-896,912` | 需整体替换为当前登录组织上下文 + scope 参数 |
| F9 | 现有 PC：`App.jsx` 菜单/路由标题 `维修工单列表`；`MerchantRepairList.jsx` 有 `Card title="维修管理"` 重复标题、`WarrantyList` 无 scope 按钮/时间标签、`pageSize=20`、服务单默认近 30 天、`resolveRepairListAccess` 本地角色推导、`isSystemLevelRole` 在 `ProtectedRoute` 全放行 | `frontend-pc/src/App.jsx:429,539`、`MerchantRepairList.jsx:59-180`、`protectedRoute`、`repairAccess.js`、`menuPermissions.js:128-137` | 需按新口径重写；`NotificationCenter` 的 Bug 2 路由保留回归 |
| F10 | 现有移动端：`MyRepairs.jsx` 以 `/site-members/me` 的 `roles` 合并集判定角色（staff 双 Tab、服务单 `scope=site`、tech 默认服务）；无 repair_access 消费；站点员工会拉服务单；组合角色会继承维修师 | `frontend-mobile/src/pages/MyRepairs.jsx:60-310,320-661` | 需按 `repair_access` 重写角色矩阵与接口调用；仅用 Taro 组件 |
| F11 | 现有守卫缺口：`technician_profile.go` 的 `grantTechnicianCapabilityByToken/Service` 与 `SetStatus active` 未校验目标 org 为商户 org；`iam_proxy.go ensureSiteMember` 用 `mergeSiteMemberRoles` 保留 `repair_technician`（Rev 2 行为）；`repair.go resolveOperatorSiteMemberships` 把 JWT fn_roles 并入本地 memberships（Rev 2 放大） | `technician_profile.go:180-240,280-450`、`iam_proxy.go:1331-1390`、`repair.go:624-660` | 需加商户 org 守卫、站点成员剥离 repair_technician、撤销读侧 fn_roles 放大；已有 site-domain 拒绝见 `staff_invite.go:424`、`user_staff.go:390,1625-1655` |
| F12 | 现有测试/文档固化 Rev 2 口径：`repair_service_receive_2116_test.go`、`repair_service_reassign_2229_test.go`、`repair_service_2513_test.go`、`repair_service_test.go`、`repair_visibility_3656_test.go`、`repair_request_merchant_tech_3613_test.go`、PC `repairAccess-3656.test.mjs`、`verify-3656-ui.mjs`、移动 `repair-visibility-3656.test.jsx`、`ui.md`/`api.md`/`permissions.md`/`cases` | 见「语义变更」表 | 必须同批翻转；不得保留旧断言 |

## 1. 实现设计

### 1.1 唯一角色上下文与范围判定（`backend/handlers/repair_visibility.go` 重写）

定义 `repairCallerScope`（所有列表/详情/认领/`repair_access` 复用，fail-closed）：

- 身份：`Sub`（JWT sub）、`LocalUserID`（本地 `users.id` 双键）、`OrgID`（JWT oid = 当前登录组织）、`TenantID`（JWT tid）、`RelationRole`（归一化小写）。
- 平台/系统管理员拒绝：`middleware.GetRole` 为 `NAMESPACE_ADMIN`/`SYS_ADMIN`，或 `fn_roles` 含 `namespace_admin`/`sys_admin`，或 `middleware.GetBusinessRole` 为 `system_admin`/`platform_staff` → `IsPlatformAdmin=true`，无任何维修能力（入口权限与接口均拒绝）。
- 当前登录组织上下文（**只看当前 org，不读 `site_members.roles` / `users.roles` 做能力放大，不跨 org 合并**）：
  - 先按 `merchants.org_id = oid` 查活跃商户 → `ContextKind=merchant`（若同一 oid 也被某站点复用，商户优先，避免旧夹具/脏数据的双匹配歧义；生产组织唯一）。
  - 否则按 `sites.org_id = oid` 或 `sites.id = oid`（兼容历史夹具 `sites.id` 域）查活跃站点 → `ContextKind=site`，记录 `SiteID`。
  - 都不匹配 → `ContextKind=none`（顾客路径由调用方单独按 `user_id` 处理）。
- 当前登录组织关系角色（唯一权威 = JWT 当前上下文的 relation role + `fn_roles`）：
  - 归一化候选 `fn_roles` 仅保留维修域 5 码 `{merchant_admin, merchant_staff, repair_technician, site_admin, site_member}`；若 JWT relation role 本身就是这 5 码之一（历史测试/旧 token 兼容）一并视为功能角色码。
  - `merchant` 上下文：保留 `fn_roles ∩ {merchant_admin, merchant_staff, repair_technician}`；若 relation role 为 `OWNER`/`ADMIN` → 并入 `merchant_admin`；若结果为空且 relation role 为 `STAFF`/`WORKER` → 回落 `merchant_staff`（仅无 fn_roles 的 legacy token）；**不得**把 `site_admin`/`site_member`/`repair_technician` 混入其它身份码。`repair_technician` 必须挂在商户 org 上下文才有效。
  - `site` 上下文：保留 `fn_roles ∩ {site_admin, site_member}`；relation role `OWNER`/`ADMIN` → `site_admin`，`STAFF`/`WORKER` → `site_member`；**显式丢弃 `repair_technician` 及商户角色**（`fn_roles=[site_member,repair_technician]` 的 163 形态只得到 `site_member`，不继承维修师/服务单/认领能力）。
- 能力与范围矩阵（与 Owner 2026-12-20 表逐项一致；顺序即 UI 默认按钮顺序）：

| 当前上下文身份 | tabs（顺序） | default_tab | work_scopes / default | service_scopes / default | can_claim |
|---|---|---|---|---|---|
| 商户管理员/直属员工（非维修师） | `["service","warranty"]` | `service` | `["all","unassigned"]` / `all` | `["all"]` / `all` | false |
| 仅维修师（merchant org） | `["service","warranty"]` | `service` | `["mine","unassigned"]` / `mine` | `["mine"]` / `mine` | true |
| 维修师 + 商户管理员/直属员工 | `["service","warranty"]` | `service` | `["all","mine","unassigned"]` / `all` | `["all","mine"]` / `all` | true |
| 网点管理员/网点员工 | `["warranty"]` | `warranty` | `["all","mine"]` / `all` | `[]` / `""` | false |
| 平台/系统管理员、顾客/未知 | `[]` | `""` | `[]` / `""` | `[]` / `""` | false |

- 范围解析 helper：`parseRepairScope(raw, allowed, defaultScope)`：空/缺省 → default；不在 `all|mine|unassigned` 枚举 → 400 `{code:40002}`；在枚举但不在 allowed → 403 `{code:40300,message:"当前账号无权查看该范围的维修工单"}` 或服务单 `{code:40305,message:"当前账号无权执行此操作"}`。
- 列表谓词（SQL）与详情单条谓词必须同义（列表 SQL ↔ Go 判定显式对照函数，避免 Rev 2 的 SQL/Go 漂移）：
  - 商户范围 `merchantRange`：`tenant_id IN merchantAnchors`（`merchantScopeIDs2247` 产生的 org + 唯一 tenant）且 `(site_id IS NULL OR site_id = '' OR site_id IN merchantSiteIDs)`；`merchantSiteIDs` = `sites` 中 `tenant_id IN anchors OR org_id IN anchors` 的站点 id。它排除「他商户站点 + 本商户 tenant」的误归属行（#3613 负例，列表/详情均不可见）。
  - 工单（`type <> 'service'`）：
    - `all`：merchant 上下文 = 商户范围全部；site 上下文 = 严格 `site_id = currentSiteID`（本网点，含历史 tenant 误归属按 site 严格归属；同时要求 `tenant_id` 在站点所属商户锚内，防他商户同 site_id 脏行）。
    - `mine`：merchant 维修师能力（仅维修师或组合身份）= `worker_id IN (Sub, LocalUserID)` 且商户范围（**不含** `created_by`；组合身份也用此 tech 规则）；site 上下文 = `site_id = currentSiteID AND created_by IN (Sub, LocalUserID)`（`created_by` 为 IAM sub；兼容本地 id 双键）；历史 `created_by IS NULL` 只出现在 `all`。
    - `unassigned`：仅 merchant 上下文且具备维修师/商户员工能力 = 商户范围 + `(worker_id IS NULL OR worker_id = '')` + `status NOT IN ('closed','cancelled')`；site 上下文 403。
  - 服务单（`type = 'service'`）：
    - `all`：merchant 上下文且商户员工能力（admin/staff；组合身份亦含）→ `tenant_id IN merchantAnchors`；site 上下文无服务能力 → 403；纯维修师请求 `all` → 403。
    - `mine`：merchant 上下文维修师能力（仅维修师或组合身份）→ `tenant_id IN merchantAnchors AND CAST(technician_id AS TEXT) IN (Sub, LocalUserID)`；商户员工非维修师请求 `mine` → 403。
    - `unassigned`：服务单无此范围（枚举值但不在 service allowed；任何角色请求 → 403；未知值 400）。
  - 详情：
    - 工单 `GET /api/repair-requests/:id`：先用 `IdentityCtx` 按 id 读取（不再先套 `repairServiceTenantScope`），顾客本人 `user_id==Sub` 可见；否则 `scope.allowsWorkOrder(req)`（商户员工=商户范围；维修师=商户范围内 `worker_id` 本人或 `(worker_id 空且非终态)`；组合=并集；site 角色=本站点内 `all`∪`mine`；跨商户/他网点/越权 404）；保留 #1880 controlled 脱敏。
    - 服务单 `GET /api/user/repair-services/:id`：顾客本人保持原逻辑；否则 `scope.allowsServiceOrder(req)`（商户员工=商户范围；维修师=商户范围内 `technician_id` 双键匹配；组合=并集；site/平台/未知 → 403 `40300`；跨商户/非本人 403）。
- `repairAccessPayload(scope)` 输出到 `GET /api/site-members/me` 的 `data.repair_access`（保留原 `roles`/`sites` 字段不变，供其它页面兼容）：
  `{context, roles, tabs, default_tab, work_scopes, default_work_scope, service_scopes, default_service_scope, can_claim}`，值严格来自上表；无能力时 `tabs=[]` 其余空数组/空串/false。PC 与移动端都只消费该字段做 UI 门控，不再本地推导角色上下文。

### 1.2 后端端点改造（PC/移动共用谓词）

- `GET /api/merchant/repair-requests`（`backend/handlers/repair_admin.go`，保留 authRequired + ExplicitTenantScope；不新增/移除权限位）：
  - handler 解析 `repairCallerScope`；无 `work_scopes` → 403 `40300`；`scope` 按 1.1 解析；固定 `type <> 'service'` + `applyWorkOrderScope`；支持 `status`/`start`/`end`（`created_at` ∈ [start,end)）/`page`/`page_size`（**仅 25 或 50，默认 25**；非法返回 400 `40002`「每页条数仅支持 25 或 50」）；固定 `ORDER BY created_at DESC`；响应 `{list,total,page,page_size}` 字段不变，行附带 `created_by`（模型 json 字段）；保留 sn/site_name 派生。
- `GET /api/admin/repair-services`（`repair_service_admin_2129.go`）：
  - 解析 scope；无 `service_scopes`（site 上下文/平台/顾客）→ 403 `40305`；`scope` 解析（allowed/ default）；固定 `type='service'` + `applyServiceOrderScope`；`status`/`start`/`end`（`created_at`）/`page`/`page_size` 25/50 默认 25；固定 `ORDER BY created_at DESC`；行字段保持（含 `description`、`created_at`、`updated_at`、报价/已付/待补缴等）；移除 `RequireCusPerm` 已在前版本完成，本次不改路由中间件。
- `GET /api/repair-requests`（`repair_request.go List`）：
  - 顾客路径不变（`role USER` → `user_id=Sub` + `type<>'service'` + status 过滤 + created_at DESC）；
  - 非顾客路径解析 scope：无 work 能力 → 403 `40300`；`scope` 解析（缺省为调用者 default）+ `applyWorkOrderScope`；保留 status 与响应 `enrichRepairRequestList`；不走分页（兼容 ReceivingRepairScan/RepairScan 等既有调用；PC 分页由 `/merchant/repair-requests` 承担）。
- `GET /api/repair-requests/:id`：见 1.1 详情统一判定。
- `GET /api/repair-services`（`repair_service.go ListTasks`）：
  - 解析 scope；site 上下文/平台无服务能力 → 403 `40300`；`scope` 仅接受 `all|mine`（`unassigned` 与未知值 → 403/400 规则同 1.1；旧 `scope=site` 移除并返回 400 `40002`「scope 仅支持 all 或 mine」）；按 allowed/default 过滤 `applyServiceOrderScope`；`mine` 仅维修师能力可用；保留 `status` CSV、`start/end`（保持既有 `updated_at` 窗口与 `sort` 参数以兼容移动工作台 #2128/#3613）、`user_name` 补充与 `list/total` 形状；移除 TEMP-DIAG 日志（可选）。
- `GET /api/user/repair-services/:id`：见 1.1 详情统一判定。
- `GET /api/site-members/me`（`backend/handlers/role.go`）：追加 `repair_access`（由 `resolveRepairCallerScope` 构造）；其它字段/既有行为不变。
- 新增认领端点（新路由在 `backend/main.go` 注册于 `authRequired.POST` 组 + `ExplicitTenantScope()`）：方法 `POST` + 路径 `/api/repair-requests/:id/claim`（按 #3565 D9「方法 + 路径分离」书写以通过 plan-lint 端点门，实现后由 R8 校验注册表）。Handler 放在 `backend/handlers/repair_claim.go`：
  - 解析 scope；要求 `Technician` 能力（仅维修师/组合身份，merchant 上下文）+ `can_claim`；否则 403 `40300`。
  - 读取请求（`type<>'service'`）：不存在或不在本商户范围 → 404 `40400`；`status IN ('closed','cancelled')` → 409 `40900`「工单已结束，无法认领」；`worker_id` 已为本人（sub/local 双键）→ 200 幂等；`worker_id` 非空且非本人 → 409 `40900`「工单已被其他维修师认领」；空 → 条件更新 `UPDATE repair_requests SET worker_id=?, updated_at=? WHERE id=? AND type<>'service' AND (worker_id IS NULL OR worker_id='') AND status NOT IN ('closed','cancelled')`；`RowsAffected==0` 重新读取，若已为本人 → 200，否则 409 `40900`（并发失败路径）；成功返回 `{code:20000,data:{id,worker_id,status}}`；不改变状态，不写时间线（最小改动）。
  - 并发安全由单条条件 UPDATE 保证；双 goroutine 测试只允许一个 200、一个 409。

### 1.3 `created_by` 字段与迁移（数据前提）

- `backend/models/models.go` `RepairRequest` 增加 `CreatedBy *string`：`gorm:"type:varchar(255);index" json:"created_by"`（可空，历史 NULL）。
- 迁移成对：`backend/database/migrations/20261220001_repair_request_created_by.up.sql`（`ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS created_by VARCHAR(255); CREATE INDEX IF NOT EXISTS idx_repair_requests_created_by ON repair_requests(created_by);`）与 `.down.sql`（drop index + drop column if exists）。
- `backend/database/db.go`：`defaultMigrationArtifacts` 增加 `{20261220001, "repair_requests", "created_by", "维修工单创建人列（#3656）"}`；`modelsToValidate` 已含 RepairRequest（确认无需新增模型）。
- 回填策略：**不回填**历史数据（旧行 `created_by` 为 NULL，只出现在 `all`，不进入任何人的 `mine`）；新创建路径写入创建人 IAM sub：`repair_service.go Create` 设置 `CreatedBy = &userID`（服务单亦保留字段一致性）；若存在其它 `models.RepairRequest` 新建路径（当前仓库仅 `repair_service.go`）统一设置。新增测试 `backend/database/db_artifacts_3656_test.go` 验证迁移文件存在、artifact 登记可被 `verifyArtifacts` 校验（scratch schema + 负例缺列应失败）。

### 1.4 守卫与网点异常绑定审计

- `backend/handlers/technician_profile.go`：`Create` 计算 `profileTenant` 后、`SetStatus` 的 `active` 分支写 `repair_technician` 前，统一调用 `services.IsSiteDomainOrg(db, orgID)`（或等价本地 `merchants.org_id`/`sites` 判定）确认目标为商户 org 且非网点域；命中网点域 → 在调用 IAM 之前拒绝，返回 HTTP 400 `{code:40002,message: services.SiteScopeTechnicianMessage}`；不影响 `inactive` 回收路径。`grantTechnicianCapabilityByToken/Service` 的错误向上返回（不静默）。
- `backend/handlers/iam_proxy.go ensureSiteMember`：在 `mergeSiteMemberRoles` 结果上过滤掉 `repair_technician`（网点成员角色只允许 `site_admin`/`site_member` 等网点身份；保留 `mergeSiteMemberRoles` 纯函数不变以不回归 #2482）；写回 role/roles；测试验证多角色行的 `repair_technician` 被剥离、`site_admin` 保留。
- `backend/handlers/repair.go resolveOperatorSiteMemberships`：移除 Rev 2 把 JWT `fn_roles` 并入每条 `site_members` membership 的逻辑（恢复仅本地成员关系角色，阻止跨组织放大）；`repair_visibility.go` 不再定义/使用 `effectiveSiteMemberships`；相关写操作仍由既有 `hasSiteRole`/`merchantTechnicianCoversSite`/`merchantScope` 门控，不扩大权限。
- 只读巡检脚本 `scripts/audit-site-technician-3656.sh`：
  - 支持 `--fixture FILE`（TSV：`site_id  site_org_id  user_id  roles(逗号分隔)`；`#` 注释/空行忽略）与实时只读库模式（psql + `SET default_transaction_read_only = on;`，无任何写 SQL）；
  - 检测 `roles` 含 `repair_technician` 的网点成员行（同时巡检 `site_members.role`）；输出 `SITE_TECH_ROWS=<n>`、`DETAIL site_id=... user_id=...`、`DB_WRITES=0`、`RESULT: PASS`；支持 `--expect-clean`（命中非 0 时 exit 1）。
  - 真实预生产/生产修复归 Ops Follow-up（见 `docs/ops/repair-3656-163-account-fix.md` 与 Ops Follow-up 节）。

### 1.5 PC 前端改动

- `frontend-pc/src/config/menuPermissions.js`：
  - 新增导出常量 `REPAIR_MENU_LABEL = '维修管理'`、`REPAIR_ROUTE_TITLE = '维修管理'`；
  - `REPAIR_LIST_PERMISSION = { functionalRoles: [merchant_admin, merchant_staff, repair_technician, site_admin, site_member], businessRoles: ['merchant_admin','site_admin'], excludeSystemRoles: true }`（移除 `cusPermCodes`，角色矩阵唯一；5 码常量集中自 `businessRole.js` 的 `REPAIR_STAFF_ROLE_CODES` + `REPAIR_TECHNICIAN_ROLE`）；
  - `checkPermission` 支持 `excludeSystemRoles`：若 `perm.excludeSystemRoles===true` 且 `isSystemLevelRole(userInfo)` 或 `userInfo.roles` 含 `namespace_admin`/`sys_admin` → 直接返回 false。
- `frontend-pc/src/components/ProtectedRoute.jsx`：`requiredPermission && requiredPermission.excludeSystemRoles` 时跳过系统级角色全放行分支（其余路由行为不变）。
- `frontend-pc/src/App.jsx`：菜单项 `/repair/requests` label 使用 `REPAIR_MENU_LABEL`（`交易管理 → 维修管理`）；`routeMap['/repair/requests'] = { title: REPAIR_ROUTE_TITLE, parent: '交易管理' }`（面包屑 `TuneLoop / 交易管理 / 维修管理`）；路由保持 `/repair/requests` 兼容。
- `frontend-pc/src/utils/repairAccess.js`（纯函数、`node --test` 直测）：
  - 新增 `normalizeRepairAccess(payload)`：消费后端 `repair_access`（`tabs` 必须为 `service|warranty` 子集且保序、`default_tab` 在 tabs 内、scopes 必须为合法枚举且与 tabs 自洽）；缺失/非法 → fail-closed `{tabs:[],defaultTab:'',workScopes:[],defaultWorkScope:'',serviceScopes:[],defaultServiceScope:'',canClaim:false}`；
  - `resolveRepairListAccess({ repairAccess })` 返回规范化结果（保留旧函数名兼容测试，不再用 userInfo/cusPerm 推导角色）；
  - `resolveRepairActiveTab(tabs, defaultTab, searchParams)` 保留（`?tab=` 合法优先，`order_id` 且 service 可用落 service，否则 default；深链不受默认筛选影响）；
  - `resolveRepairListQuery({ tab, scope, page, pageSize, status, range })` 纯函数：`page_size` 仅允许 25/50（默认 25）、include `scope`、`start/end` 仅在 range 非空时发送、status 为空不发送；`PAGE_SIZE_OPTIONS=[25,50]`；
  - `sumRepairServiceQuoteCents`、`resolveScopeLabel` 保留/新增；删除旧角色猜测定参函数 `hasRepairStaffRole`/`isWarrantyRepairViewer`/`canReadMerchantRepairServices`（仅旧测试引用，同批更新）。
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`：
  - 挂载后调用 `GET /api/site-members/me` 取 `data.repair_access`；加载中显示 Spin；`repair_access.tabs` 为空（顾客/平台管理员/无能力）显示 `当前账号暂无维修列表查看权限`，不请求列表端点；
  - 移除 `Card title="维修管理"` 重复总标题，只保留 Tabs + 筛选栏 + 表格；无能力时仍用 Card 承载提示 Alert；
  - Tab 顺序按 `repair_access.tabs`（有服务单时服务单在前），默认 `default_tab`；`Tabs` 不改变深链 `?tab=service&order_id=` 解析；
  - 每个 Tab 渲染分配范围单选按钮组（`Radio.Group` buttonStyle solid；同一时刻单选；选项严格按 `work_scopes`/`service_scopes` 顺序，label `all→全部`、`mine→我的`、`unassigned→未分配`；服务单永不显示未分配；默认选中 `default_*_scope`）；按钮组/状态/时间范围变更 `setPage(1)`；
  - 工单 Tab：调用 `GET /api/merchant/repair-requests` 带 `scope/page/page_size/status/start/end`；状态 Select placeholder/空选文案「全部状态」，选项不含裸「全部」；显示认领按钮当 `can_claim && row.worker_id 为空 && status not in closed/cancelled`，点击调用新端点 `POST` + `/api/repair-requests/:id/claim`，成功 `message.success('认领成功')` 并刷新当前页，409/403 用 `resolveErrorMessage/userFacingErrorMessage` 显示明确错误（「工单已被其他维修师认领」等），不静默；
  - 服务单 Tab：调用 `GET /api/admin/repair-services` 带 `scope/page/page_size/status/start/end`；移除默认近 30 天范围与 `allTime` 分支；保留详情 Modal、深链打开详情（`openDetail` 不依赖当前 scope/筛选）、转派入口条件（不再以站点管理员为主入口，沿用现有 `user_business_role` 判断即可，站点上下文不会进入此 Tab）；
  - 分页：默认 `pageSize=25`，`showSizeChanger` options `['25','50']`，`page_size` 仅发送 25/50；排序由服务端 `created_at DESC`，前端不重排；
  - 时间筛选：两 Tab 共用 RangePicker（默认 `null`，空=全部时间）；选中后渲染可移除 `Tag`（显示范围 + `×` 关闭图标），点击 `×` 清空回到全部时间并回第 1 页；不存在常驻「全部（时间）」按钮/选项；
  - 错误显式化：任何非 20000/抛错渲染 `<Alert type="error" showIcon message={...}/>`，不得同时显示「暂无数据」空表；403/409 文案清晰中文；
  - 保留 `NotificationCenter` 跳转路由合同 `/repair/requests?tab=service&order_id=<ref_id>`；不修改 `NotificationCenter.jsx`/`notificationRoute.js` 逻辑（仅回归）。

### 1.6 移动端改动（`frontend-mobile/src/pages/MyRepairs.jsx`）

- 调用 `GET /api/site-members/me`，读取 `repair_access`（保留原 `roles`/`sites` 兼容其它逻辑）；顾客（`!isStaff`）保持既有「我的维修服务 + 历史维修工单」视图不变（不发内部列表请求）；
- 员工/技师按 `repair_access` 决定 Tab：只展示 `tabs` 中有的 Tab；`tabs=["service","warranty"]` 默认 service；仅 `["warranty"]`（网点级）默认 legacy 且不渲染服务单 Tab、不调用 `/admin/repair-services`/`/repair-services`；分段标签文案保持「维修服务」「维修工单」；
- 工单数据：
  - `work_scopes` 含 `all` → `GET /api/repair-requests?scope=all`；
  - 仅 `mine/unassigned`（纯维修师）→ 分别 `GET /api/repair-requests?scope=mine` 与 `GET /api/repair-requests?scope=unassigned`，合并去重（服务端过滤，前端仅合并两个已限定结果，不拉全量再筛）；展示「我的」「未分配」区块或合并标题，保留本人/未认领语义；
  - 任何非 20000/失败显式 `workError` + 中文错误文案 + 重试，不显示误导空态；
- 服务 Tab：
  - `service_scopes` 空 → 不显示、不请求；
  - 商户员工非维修师（`service_scopes` 含 `all`）→ `GET /api/admin/repair-services?scope=all&page=1&page_size=25` 展示本商户服务单列表（显示错误态）；
  - 纯维修师（`service_scopes=["mine"]`）→ 保留 `TechRepairSections`（`GET /api/repair-services?scope=mine`）工作台；
  - 组合身份（含 all + mine）→ 同时显示本商户服务单列表与 `TechRepairSections` 工作台；
  - 保留 `?tab=service|legacy` 显式参数优先；不再出现 `scope=site`；
  - 仅用 Taro 组件（View/Text/ScrollView/Button/Input），不新增原生 HTML 交互/媒体标签；
- 错误显式文案与重试沿用现有模式并覆盖新路径；不修改顾客创建/支付/详情流程与 `TechRepairSections` 内部交互。

### 1.7 文档（`[Core Update Required]`）

先按 `## Core Update` 修订 5 篇核心文档并新增 `docs/ops/repair-3656-163-account-fix.md`，再改实现与测试。`docs/ops/repair-3656-163-account-fix.md` 写明 163 在 IAM「卡丹萨西铁营」移除 `repair_technician`、在 IAM「卡丹萨」商户 org 设置 `STAFF + functional_roles=[repair_technician]`（不加 `merchant_staff`）、本地 `site_members` 核对/剥离 `repair_technician`、刷新登录态验证，以及生产只读扫描命令与回执字段（预生产/生产实际写操作归 Ops Follow-up）。

### 1.8 测试与证据设计

- 重写 `backend/handlers/repair_visibility_3656_test.go`（前缀 `TestRepair3656_`，`testfixtures.SetupTestDB`，新 `seed3656*` 夹具，覆盖：当前组织上下文矩阵/平台拒绝/跨 org 不放大/site 丢弃 technician、工单 all/mine/unassigned 与 `created_by`、服务单 all/mine 与 site 403、详情 parity、claim 规则与并发、scope/page_size 400/403、created_at 排序、时间范围、`/site-members/me` repair_access、`ensureSiteMember` 剥离 tech、`technician_profile` site org 守卫；token 见 R1）；
- 修改既有后端测试（翻转与清理，详见「语义变更」）：`repair_service_receive_2116_test.go`、`repair_service_reassign_2229_test.go`、`repair_service_2513_test.go`、`repair_service_test.go`、`repair_service_tenant_2134_test.go`、`repair_service_2248_test.go`、`repair_domain_explicit_scope_2261_test.go`、`repair_request_merchant_tech_3613_test.go`、`scripts/verify-3613.sh`（仅期望 token 同步新语义）；
- 新增 `backend/database/db_artifacts_3656_test.go`（迁移文件/默认工件登记/负例缺列校验）；
- 更新 `frontend-pc/tests/repairAccess-3656.test.mjs`、`frontend-pc/src/config/menuPermissions.test.js`、`frontend-pc/tests/notificationRoute-3656.test.mjs`（保留通知回归，新增 repair_access 规范化、scope/query、page_size 25/50、excludeSystemRoles、App 常量接线源码断言）；
- 重写 `scripts/verify-3656-ui.mjs` 的 `roles` 场景（mock `/api/site-members/me` 返回各角色 `repair_access`；真实 DOM render/click 验证 Tab 顺序/默认、按钮组显隐/单选取值、服务单无未分配、page_size 25/50 请求、时间标签 × 清除、全部状态、无重复总标题、认领成功+409 错误、403 错误 Alert、深链详情、顾客/平台无权限、无 JS 异常）；`notif` 场景保持不变并回归；
- 重写 `frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx`（真实 render/fireEvent/screen：merchant staff 服务优先+服务 scope=all、site 仅工单且不请求服务接口、纯技师服务 mine+工单 mine/unassigned、组合 both、403 显式错误、顾客不变），并更新 `repair-merchant-tech-3613.test.jsx` 的 `/site-members/me` stub 补 `repair_access` 字段（token 不变）；
- 更新 `scripts/verify-3656.sh`（source `verify-lib.sh`，首行 `verify_lib_provenance 3656`，末行 `verify_lib_finish 3656`；重命令经 `heavy-run.sh --scope host`；产物只写 `docs/evidence/3656/`；r1–r9 与合同 token 对齐；r8 额外断言 `api-endpoint-check.sh --extract` 包含新 claim 路由且 `--check docs/evidence/3656/plan.md` 为 `UNKNOWN=0`）；新增 r9 调用 `scripts/audit-site-technician-3656.sh` fixture 正负例；
- `/work` 在 fix commit 后刷新 `docs/evidence/3656/plan.md`（`plan-source.sh --issue 3656 --fresh` 对齐）、`docs/evidence/3656/evidence.json`、`docs/evidence/3656/pre-ready-3656.json`；旧 Rev 2 产物按同名覆盖（R1–R8），新增 R9。

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.29 / §3.28.5 / 附录 A / 角色矩阵 | 写 Rev 2 双 Tab 对所有角色、服务单默认近 30 天、`scope=site`、无分配范围按钮/25-50 分页/时间标签/认领；App 菜单/面包屑旧名 | 改为 Owner 2026-12-20 口径：`交易管理 → 维修管理` 菜单、`TuneLoop / 交易管理 / 维修管理` 面包屑、页面无重复总标题；角色上下文矩阵表（5 类身份 × 可见 Tab/按钮/默认 Tab/默认筛选）；分配范围按钮单选、服务单无未分配、`created_at DESC`、分页 25/50 默认 25、时间筛选可移除标签（无「全部（时间）」）、状态默认文案「全部状态」、认领按钮与并发错误、平台管理员无入口；PC `/repair/requests` 与移动端 `/my-repairs` 均按 `repair_access`；保留深链 `?tab=service&order_id=`；错误显式 Alert 不静默空表 | 旧文档与 Owner 新口径冲突 |
| `docs/spec/api/api.md` §7.12.2 / §7.15.2b / §7.15.2c / §7.15.3 / 通知 | 只写 `scope=mine/site`、无分配范围/分页 25-50/时间字段/认领/`created_by`；读侧写 JWT fn_roles 并集本地 | 记录统一当前组织上下文判定、4 个列表端点 `scope=all|mine|unassigned`（服务单 all/mine；越权 403；无能力 403/40300 或 40305）、`GET /api/merchant/repair-requests` 与 `GET /api/admin/repair-services` 的 `start/end`（created_at）、`page_size` 白名单 25/50 默认 25、`created_at DESC`、`repair_requests.created_by` 可空列与历史回填策略、新增认领端点（方法路径分离书写）并发 409 语义、`/api/site-members/me` 的 `repair_access` 字段、详情同谓词、site 上下文服务单 403、`/api/repair-services` scope 仅 all/mine | API 契约需与实现/前端一致 |
| `docs/spec/permissions.md` 权限矩阵备注 / 功能角色权威说明 | 写「JWT fn_roles 权威并集本地 site_members」「店员含 site_member 可见本商户服务单」；未写当前组织上下文与 163 修正 | 改写为：能力仅按当前登录组织关系（当前 org 的 relation role + `fn_roles`）判定，禁止合并其它组织/本地 `site_members`/`users.roles` 放大；商户级 `merchant_admin/merchant_staff/repair_technician`、网点级 `site_admin/site_member`；网点组织不得绑定 `repair_technician`（写入守卫 + `ensureSiteMember` 剥离 + 只读巡检）；平台/系统管理员不参与；列出角色范围矩阵与服务单接口拒绝；不改权限模板/不新增权限码 | 旧口径被 Owner 新口径取代 |
| `docs/cases/repair-service.md` 角色矩阵 / RS-14 | 角色矩阵写维修师/店员旧口径；RS-14 只写移动端跳转 | 角色矩阵按当前组织上下文列出 PC/移动端可见 Tab、默认、服务单/工单范围（商户员工/纯维修师/组合/网点级/平台管理员负例）；记录服务单默认优先、无未分配、`created_at DESC`、25/50 分页、时间标签、通知深链不受默认筛选限制；RS-14 保留 PC 消息中心直达 `/repair/requests?tab=service&order_id=<ref_id>` 且不得 403 静默空表 | 用例文档是验收与行为合同 |
| `docs/cases/repair.md` 可见性/入口章节 | 只写 Rev 2 统一可见性与旧角色 | 补充工单 `all/mine/unassigned` 语义：商户级全部（各网点+无网点）、网点级严格本网点、tech 我的=`worker_id` 本人不含本人创建、网点我的=`created_by` 本人、历史无创建人仅全部、未分配=非终态且 worker 空、PC 认领并发安全/明确错误、平台管理员不可见、PC/移动入口与排序分页时间筛选 | 工单口径变更需用例同步 |

## 语义变更与被翻转的既有断言（强制）

`target_semantics` = Owner 2026-12-20 最新评论；`historical_baseline` = Rev 2 已合并实现（`929a15658`）与旧断言。冲突项必须同批翻转或补充负例：

| 文件:行 | 旧期望（historical_baseline） | 新期望（target_semantics） | 理由 |
|---|---|---|---|
| `backend/handlers/repair_service_receive_2116_test.go:334-360` | site staff `GET /api/repair-services?scope=site` 200 且 ≥1 | site 上下文调服务单接口 → 403 `40300`；merchant staff `GET /api/repair-services?scope=all` → 200 ≥1；`scope=site` → 400 `40002` | Owner §2 网点级无服务单接口 |
| `backend/handlers/repair_service_receive_2116_test.go:433-468` | site admin `GET /api/admin/repair-services` 200 可见；page_size=20 | site 上下文 → 403 `40305`；merchant staff 200 可见且仅允许 `scope=all`、`page_size=25 or 50`（请求 20 → 400） | Owner §2/§4 |
| `backend/handlers/repair_service_reassign_2229_test.go:169-240` | site_admin 服务单可见+不脱敏；member tech site 上下文可见本人单 | site 上下文访问服务单列表 → 403/40305；merchant 上下文 merchant_staff 见本商户服务单且不脱敏；merchant 上下文纯维修师（oid=merchant org, fn_roles=repair_technician）见本人单、不见他人单；page_size 改 25 | Owner §2/§3/§4 |
| `backend/handlers/repair_service_2513_test.go:200-340` | merchant actor `scope=site` 可见；siteActor `scope=site` 见 2 行 | merchant staff/`merchant_admin` 改请求 `scope=all` 可见 2 行；siteActor 服务单列表 → 403 `40300`；`pending-dispatch` 保持 Out of Scope 现状（0 行） | `scope=site` 移除；网点级无服务单能力 |
| `backend/handlers/repair_service_test.go:418-480` | staff（site 成员）`scope=site` 见 2 行；merchant `scope=site` 见本商户；otherStaff `scope=site` 空；tech `scope=mine` | staff site 上下文服务单 → 403；merchant staff `scope=all` 可见含无 site 单；otherStaff site 上下文 → 403；pure tech `scope=mine` 保持可见本人；customer 403 | Owner §2/§3 |
| `backend/handlers/repair_service_tenant_2134_test.go:66-90` | tech actor `scope=site` 可见本商户叶组织行 | ③ `scope=site` → 400；pure tech 的合法范围为 `mine`（可见本人单）与 `unassigned` 403，`all` 403；商户员工 `all` 可见该行 | 新 scope 枚举与角色矩阵 |
| `backend/handlers/repair_service_2248_test.go`、`backend/handlers/repair_domain_explicit_scope_2261_test.go` | `page_size=20` 请求 | 改 `page_size=25`；其余隔离断言不变；site 上下文/无能力负例按新表 | page_size 白名单 25/50 |
| `backend/handlers/repair_request_merchant_tech_3613_test.go:250-430` + `scripts/verify-3613.sh:173-193` | tech 默认列表含未认领 S1/S2；`noSiteStaff`（STAFF@merchant org 无 site_members）列表为空 `NO_SITE_STAFF_LIST_EMPTY=1` | tech 显式 `scope=unassigned` 含 S1/S2 且排除 foreign；tech `scope=mine` 仅本人指派；`noSiteStaff` 按当前 org STAFF → merchant_staff 见本商户全部（token 改为 `NO_SITE_STAFF_SEES_MERCHANT_ALL=1` 并同步 verify-3613.sh 期望）；其余报价/租约断言保留 | Owner 当前登录组织角色 + 分配范围 |
| `backend/handlers/repair_visibility_3656_test.go` 全文 | 旧 `B3656_*`（JWT fn_roles 并集本地、店员双 Tab、scope 无参数、ensureSiteMember 保留 tech） | 重写为 Rev 3 新 token 与矩阵（见 R1）；`wideA` 他商户站点+本商户 tenant 误归属行由 Rev 2 的 visible 翻转为不可见（商户范围要求站点属于本商户或空）；`TestRepairVisibility3656_ListDetailParity` 保留 list/详情同义并锁定负例 | Owner 新口径 |
| `frontend-pc/tests/repairAccess-3656.test.mjs:73-203` + `menuPermissions.test.js` | 本地角色推导双 Tab 默认维修工单；site_member 双 Tab；repairAccess 依赖 cusPerm/roles；REPAIR_LIST_PERMISSION 含 cusPermCodes | 消费 server `repair_access` 规范化；角色矩阵由后端 payload 决定；`REPAIR_LIST_PERMISSION` 仅功能角色/业务角色且 `excludeSystemRoles`；删除旧本地推导辅助断言；源码接线断言新 App 常量/页面端点/page_size/无默认范围 | Owner 服务端范围 + 平台管理员排除 |
| `scripts/verify-3656-ui.mjs:1-526` | 所有店员双 Tab、site_member 双 Tab、tech 无范围按钮、30 天默认范围、page_size 20 | 重写为 mock `/site-members/me` + `repair_access` 的 5 类身份真实 DOM 场景；site 仅工单、服务单无未分配、范围按钮单选、分页 25/50、时间标签 ×、认领 200/409、深链、平台/顾客无权限、无重复标题 | Owner 新 UI 口径 |
| `frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx` 全部；`repair-merchant-tech-3613.test.jsx` stub | 依据 `/site-members/me.roles`，staff 双 Tab 调 `scope=site`，163 组合继承 tech | 依据 `repair_access`：merchant staff 服务优先+`/admin/repair-services?scope=all`；site 仅工单不请求服务；pure tech service mine + 工单 mine/unassigned；组合 both；403 显式错误；顾客不变；旧 3613 stub 补 `repair_access` | Owner 移动端共用口径 |
| `docs/spec/ui/ui.md:1374-1375,4413-4423`、`docs/spec/api/api.md` §7.12/§7.15、`docs/spec/permissions.md:315-321`、`docs/cases/*` | Rev 2 旧口径 | 按 `## Core Update` 改写 | 核心文档同步 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端当前组织角色上下文 + scope 过滤 + 认领 + created_by 迁移 + 守卫（角色矩阵/平台拒绝/跨 org 不放大/site 丢弃 tech/工单 all·mine·unassigned/服务单 all·mine/site 403/详情 parity/认领并发/page_size 25·50/时间范围/迁移工件/站点守卫） | `backend/handlers/repair_visibility.go`、`backend/handlers/repair_claim.go`、`backend/handlers/repair_request.go`、`backend/handlers/repair_admin.go`、`backend/handlers/repair_service.go`、`backend/handlers/repair_service_admin_2129.go`、`backend/handlers/repair.go`、`backend/handlers/role.go`、`backend/handlers/technician_profile.go`、`backend/handlers/iam_proxy.go`、`backend/models/models.go`、`backend/database/db.go`、`backend/database/migrations/20261220001_repair_request_created_by.up.sql`、`backend/database/migrations/20261220001_repair_request_created_by.down.sql`、`backend/database/db_artifacts_3656_test.go`、`backend/handlers/repair_visibility_3656_test.go`、`backend/main.go` | `GET /api/site-members/me`、`GET /api/merchant/repair-requests`、`GET /api/repair-requests`、`GET /api/repair-requests/:id`、`GET /api/admin/repair-services`、`GET /api/repair-services`、`GET /api/user/repair-services/:id`；新增认领端点（方法路径分离） | 角色矩阵 fixture（merchant admin/staff、纯技师、组合、site_admin/site_member、平台管理员、顾客；跨 org fn_roles；163 形态 site+tech；历史 created_by NULL；跨商户脏行）；scope 越权/非法值/page_size 非法；认领并发双 goroutine | Go 后端（定向测试 + `go build ./...`） | `B3656_*` 全 1 且 `B3656_BACKEND_BUILD_EXIT=0` `B3656_HANDLERS_TEST_EXIT=0` `B3656_DATABASE_TEST_EXIT=0` `B3656_EXISTING_TESTS_EXIT=0`；角色矩阵/范围/详情/认领/迁移/守卫全部符合 Owner 2026-12-20 口径；无能力/越权 400·403·404·409 显式 | `bash scripts/verify-3656.sh r1` → `docs/evidence/3656/R1-backend-visibility.txt` |
| R2 PC 角色矩阵真实 DOM：merchant staff/纯技师/组合/site/平台/顾客的 Tab 顺序与默认、范围按钮显隐与单选、服务单无未分配、分页 25/50、时间标签 ×、全部状态、无重复总标题、认领成功/409、403 显式错误、深链详情、无 JS 异常 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/utils/repairAccess.js`、`scripts/verify-3656-ui.mjs` | PC 路由 `/repair/requests`（含 `?tab=service&order_id=<id>`）；mock `GET /api/site-members/me`、`GET /api/merchant/repair-requests`、`GET /api/admin/repair-services`、`GET /api/user/repair-services/:id`、认领端点 | 各角色 `repair_access` payload（merchant staff、tech、combined、site、platform、customer）；认领 200/409；403 错误场景 | PC（headless Chromium 真实 DOM render/click） | 所有 `UI3656_*` token 为 1 且 `R2_UI_EXIT=0`；按 Owner 矩阵展示 Tab/默认/按钮/分页/时间标签；403/409 显式中文错误无空表；深链打开详情；无 JS 错误 | `bash scripts/verify-3656.sh r2` → `docs/evidence/3656/R2-role-tabs-ui.txt` |
| R3 PC 消息中心维修通知点击直达（保留 Bug 2 修复回归） | `frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/utils/notificationRoute.js`、`scripts/verify-3656-ui.mjs`、`frontend-pc/tests/notificationRoute-3656.test.mjs` | PC 顶栏消息中心；`GET /api/notifications`；`POST /api/notifications/:id/read`；跳转 `/repair/requests?tab=service&order_id=<ref_id>` | `repair_svc_quote` 带 ref_id、缺 ref_id、`invite_manage` | PC（headless Chromium 真实 DOM render/click） | `UI3656_NOTIF_*` 全 1 且 `R3_UI_EXIT=0`：点击先已读后跳转 query 含 tab=service 与 order_id；缺 id 回退 `/repair/requests?tab=service`；invite 保持 `/staff/invites` | `bash scripts/verify-3656.sh r3` → `docs/evidence/3656/R3-notification-route-ui.txt` |
| R4 PC 纯函数与源码接线（repair_access 规范化、scope/query 分页 25/50、菜单角色常量与平台排除、App 标题/面包屑常量、页面无本地角色推导/无默认时间范围、通知路由回归） | `frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/components/ProtectedRoute.jsx`、`frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/App.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/config/menuPermissions.test.js`、`frontend-pc/tests/repairAccess-3656.test.mjs`、`frontend-pc/tests/notificationRoute-3656.test.mjs` | `node --test` 三个测试文件；含正负例（缺失/非法 repair_access fail-closed、越界 tab/scope、系统角色排除、顾客拒绝、未知通知 action、缺 ref_id 回退） | 纯函数输入矩阵 + 前端源码结构断言 | PC Node 测试 | `T3656_*` 全 1 且 `R4_NODE_TEST_EXIT=0`；源码断言 App 使用 `REPAIR_MENU_LABEL`/`REPAIR_ROUTE_TITLE`，MerchantRepairList 调 `/site-members/me` 与五端点/参数且无默认 30 天/无本地角色推断，NotificationCenter 仍引用 `resolveNotificationRoute` | `bash scripts/verify-3656.sh r4` → `docs/evidence/3656/R4-node-tests.txt` |
| R5 PC 回归：ESLint no-undef=0、既有 node 测试、fresh 构建 | `frontend-pc/src/App.jsx`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/components/ProtectedRoute.jsx`、`frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/components/NotificationCenter.jsx` | `verify-3656.sh r5`（heavy-run host 锁） | fix commit 后干净工作树、Node 依赖已装 | PC 前端构建 | `T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0` | `bash scripts/verify-3656.sh r5` → `docs/evidence/3656/R5-pc-lint-build.txt` |
| R6 移动端 `/my-repairs` 真实 render：merchant staff 服务优先+scope=all、site 仅工单且不请求服务接口、纯技师 service mine + 工单 mine/unassigned、组合 both、403 显式错误、顾客不变 | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx` | 移动路由 `/my-repairs`（`?tab=service`）；mock `GET /api/site-members/me`（含 `repair_access`）、`GET /api/repair-requests`、`GET /api/admin/repair-services`、`GET /api/repair-services` | 5 类身份 payload；403 场景；顾客场景 | 移动端（vitest + @testing-library/react 真实 render/fireEvent/screen） | `M3656_*` 全 1 且 `R6_VITEST_EXIT=0`；Tab/默认/请求 URL（scope、page_size=25）与错误态符合矩阵；无原生 HTML 交互泄漏 | `bash scripts/verify-3656.sh r6` → `docs/evidence/3656/R6-mobile-ui.txt` |
| R7 移动端回归：ESLint no-undef=0、相关 vitest 回归（含 3613）、H5 与 weapp 构建、wxml 原生 HTML 探针 | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx` | `verify-3656.sh r7`（heavy-run host 锁，Node22） | fix commit 后干净工作树 | 移动端 H5/weapp 构建 | `M3656_ESLINT_EXIT=0` `M3656_ESLINT_UNDEF=0` `M3656_REGRESSION_VITEST_EXIT=0` `M3656_H5_BUILD_EXIT=0` `M3656_WEAPP_BUILD_EXIT=0` `M3656_WXML_RAW_HTML=0` | `bash scripts/verify-3656.sh r7` → `docs/evidence/3656/R7-mobile-build.txt` |
| R8 核心/接口/权限/用例文档同步 + 新认领路由注册 + 计划端点门 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/cases/repair-service.md`、`docs/cases/repair.md`、`docs/ops/repair-3656-163-account-fix.md` | `verify-3656.sh r8`（grep 静态断言 + `scripts/api-endpoint-check.sh`） | 修后树文档 + `backend/main.go` 注册表 | docs + registry（Markdown 静态断言与脚本检查） | `T3656_DOC_UI_MENU=1` `T3656_DOC_UI_ROLE_MATRIX=1` `T3656_DOC_API_SCOPE=1` `T3656_DOC_API_CLAIM=1` `T3656_DOC_API_CREATED_BY=1` `T3656_DOC_PERMS_CURRENT_ORG=1` `T3656_DOC_CASES_SERVICE=1` `T3656_DOC_CASES_REPAIR=1` `T3656_ROUTE_CLAIM=1` `T3656_PLAN_ENDPOINT_UNKNOWN=0` `R8_CMD_EXIT=0` | `bash scripts/verify-3656.sh r8` → `docs/evidence/3656/R8-docs-sync.txt` |
| R9 网点技师绑定只读巡检脚本：163 历史异常命中、干净 fixture 0、只读无写 token、runbook 就绪 | `scripts/audit-site-technician-3656.sh`、`docs/ops/repair-3656-163-account-fix.md` | `verify-3656.sh r9`（fixture 正负例 + grep runbook） | fixture：1 行 `site_member` 角色含 `repair_technician`（模拟 163 西铁营）+ 1 行干净网点成员；`--expect-clean` 对异常 fixture 应 exit 1、对干净 fixture exit 0 | 脚本（bash） | `SITE_TECH_ANOMALY_ROWS=1` `SITE_TECH_ANOMALY_HAS_163=1` `SITE_TECH_CLEAN_ROWS=0` `SITE_TECH_DB_WRITES=0` `SITE_TECH_RUNBOOK_READY=1` `R9_CMD_EXIT=0` | `bash scripts/verify-3656.sh r9` → `docs/evidence/3656/R9-site-tech-audit.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | `cd backend && go build ./...` + 定向 `go test ./handlers -run '^TestRepair3656_'` + 指定既有测试 + `go test ./database -run '^TestRepair3656_'`（无全量套件） |
| R2 | render | esbuild + headless Chromium 真实 DOM render/click（mock fetch 含 `/site-members/me` repair_access、列表与 claim） |
| R3 | render | 同套 headless Chromium 点击通知并断言 location、已读 POST 与回退 |
| R4 | command | `node --test` 纯函数矩阵 + 源码断言 |
| R5 | command | ESLint + 既有 node tests + fresh build |
| R6 | render | vitest + @testing-library/react 真实 render/fireEvent/screen |
| R7 | command | ESLint + 回归 vitest + build:h5/build:weapp + wxml 探针 |
| R8 | static | 文档静态断言 + endpoint registry 检查（Owner 复核口径表） |
| R9 | command | fixture 正负例执行只读巡检脚本 + runbook grep |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `testfixtures.SetupTestDB`：商户 A/B（Merchant org/tenant + 独立站点 org）；站点 A1/A2（tenant/org 属 A）、站点 F（B）；用户 merchant_admin A、merchant_staff A、纯技师 A（fn_roles=[repair_technician]）、组合 A（fn_roles=[merchant_admin,repair_technician]）、site_member A（oid=siteOrgA1，fn_roles=[site_member,repair_technician] 模拟 163 异常）、site_admin A、平台管理员、顾客；工单（type=warranty）：A1 未认领(worker空, created_by 空)、A1 他人已指派、A1 本人指派、A1 他人创建 worker空、A2 未认领、A2 closed 未认领、A 无站点未认领、B 未认领、B 他商户站点+本商户 tenant 误归属行、A1 created_by=site_member 本人工单、A1 created_by 为 NULL 历史工单；服务单（type=service）：A 指派技师 A、A 指派他人、A 指派本地 id、B 指派技师 A、A 指派技师 B；另 seed 多角色 site_members 行 [site_member,repair_technician,site_admin] 调 ensureSiteMember；technician_profile 目标 org 为 site org 守卫；claim 双 goroutine 并发 | `bash scripts/verify-3656.sh r1`（`cd backend && go build ./...` + 定向 `go test ./handlers -run '^TestRepair3656_'` + 既有翻转测试定向 `-run` + `go test ./database -run '^TestRepair3656_'`，经 heavy-run） | `docs/evidence/3656/R1-backend-visibility.txt` | 首行 provenance；末行 `RESULT: PASS`；`B3656_BACKEND_BUILD_EXIT=0` `B3656_HANDLERS_TEST_EXIT=0` `B3656_DATABASE_TEST_EXIT=0` `B3656_EXISTING_TESTS_EXIT=0` `B3656_MERCHANT_STAFF_TABS=1` `B3656_PURE_TECH_TABS=1` `B3656_COMBINED_TABS=1` `B3656_SITE_TABS=1` `B3656_PLATFORM_DENIED=1` `B3656_CROSS_ORG_NO_AMPLIFY=1` `B3656_SITE_ORG_TECH_GUARD=1` `B3656_ENSURE_SITE_MEMBER_DROPS_TECH=1` `B3656_MERCHANT_ALL_SCOPE=1` `B3656_SITE_ALL_SCOPE=1` `B3656_SITE_MINE_CREATED_BY=1` `B3656_TECH_MINE_WORKER=1` `B3656_TECH_UNASSIGNED_NONTERMINAL=1` `B3656_COMBINED_MINE_TECH=1` `B3656_SERVICE_ALL_SCOPE=1` `B3656_SERVICE_TECH_MINE=1` `B3656_SERVICE_COMBINED=1` `B3656_SITE_SERVICE_DENIED=1` `B3656_SCOPE_FORBIDDEN_403=1` `B3656_INVALID_SCOPE_400=1` `B3656_PAGE_SIZE_WHITELIST=1` `B3656_ORDER_CREATED_DESC=1` `B3656_TIME_RANGE=1` `B3656_CLAIM_CONCURRENCY=1` `B3656_CLAIM_RULES=1` `B3656_WORK_DETAIL_PARITY=1` `B3656_SERVICE_DETAIL_PARITY=1` `B3656_CUSTOMER_PATH=1` `B3656_ME_REPAIR_ACCESS=1` `B3656_CREATED_BY_ARTIFACT=1` `B3656_CROSS_MERCHANT=1`；derived：四列表端点返回 id 集合与角色矩阵/scope 一致，详情与列表一致，认领后 worker_id 变化只发生一次 | 任一角色越权（site 请求服务单/平台管理员进接口/跨 org 继承 tech/跨商户/他人已指派）；工单/服务单 scope 返回集合错误；历史 created_by NULL 进入 mine；page_size 非 25/50 未 400；越权 scope 未 403；认领非并发安全（双 200）；迁移/守卫/ensureSiteMember 剥离失败；详情与列表不一致；既有翻转测试失败；exit 非 0 → 对应 token 0 → FAIL |
| R2 | PC headless Chromium：mock `GET /api/site-members/me` 按场景返回 `repair_access`（merchant_staff: tabs [service,warranty], default service, work [all,unassigned], service [all]；pure tech: work [mine,unassigned] default mine, service [mine] default mine, can_claim true；combined: work [all,mine,unassigned], service [all,mine]；site: tabs [warranty], work [all,mine], service []；platform/customer: tabs []）；列表 mock 返回工单 W001/W-CLAIM、服务单 S001/4A4100；claim mock 200 与 409；深链 `?tab=service&order_id=...` | `bash scripts/verify-3656.sh r2`（`node scripts/verify-3656-ui.mjs roles` 经 heavy-run） | `docs/evidence/3656/R2-role-tabs-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_MERCHANT_DEFAULT_SERVICE=1` `UI3656_MERCHANT_WORK_BUTTONS=1` `UI3656_TECH_DEFAULT_SERVICE_MINE=1` `UI3656_TECH_WORK_BUTTONS=1` `UI3656_COMBINED_BUTTONS=1` `UI3656_SITE_ONLY_WORK=1` `UI3656_SITE_WORK_BUTTONS=1` `UI3656_SERVICE_NO_UNASSIGNED=1` `UI3656_SCOPE_SINGLE_SELECT=1` `UI3656_PAGE_SIZE_25_50=1` `UI3656_TIME_RANGE_TAG_REMOVABLE=1` `UI3656_STATUS_PLACEHOLDER=1` `UI3656_PAGE_NO_DUPLICATE_TITLE=1` `UI3656_CLAIM_BUTTON_FLOW=1` `UI3656_SCOPE_FORBIDDEN_ALERT=1` `UI3656_CUSTOMER_NO_ACCESS=1` `UI3656_PLATFORM_ADMIN_DENIED=1` `UI3656_DEEPLINK_OPENS_DETAIL=1` `UI3656_NO_JS_ERRORS=1` `R2_UI_EXIT=0`；derived：DOM tab 文本/顺序、按钮文本与选中值、请求 URL 参数（scope/page_size/start/end）、Alert/Modal 文本 | 任一角色 Tab/默认/按钮集合错误；服务单出现未分配按钮；按钮组可多选；默认请求 page_size 非 25 或超过 25/50；时间筛选有常驻全部或 × 不清空；状态下拉出现第二个裸「全部」；页面仍有重复总标题；认领不调用端点或 409 无错误提示；403 仍显示空表；平台管理员/顾客出现 Tab 或调内部端点；深链不弹详情；JS 异常/exit 非 0 → FAIL |
| R3 | PC headless Chromium：同 Rev 2 三场景（repair_svc_quote 带 ref_id、缺 ref_id、invite_manage；mock 读取与 POST read） | `bash scripts/verify-3656.sh r3`（`node scripts/verify-3656-ui.mjs notif` 经 heavy-run） | `docs/evidence/3656/R3-notification-route-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_NOTIF_NAVIGATE=1` `UI3656_NOTIF_ORDER_QUERY=1` `UI3656_NOTIF_READ_POST=1` `UI3656_NOTIF_MISSING_ID_BASE=1` `UI3656_NOTIF_INVITE_STILL=1` `R3_UI_EXIT=0`；derived：location path/search、read POST 次数 | 点击只标已读无导航；缺 order_id；缺 ref_id 不跳列表；invite 路由回归；JS 异常/exit 非 0 → FAIL |
| R4 | 源码真身 + 纯函数：`normalizeRepairAccess`/`resolveRepairListAccess` 合法与非法 payload（缺字段/非法 tab/scope 越界 fail-closed、default 不在 tabs、服务单 unassigned）；`resolveRepairListQuery` page_size 默认 25/允许 25·50；`checkPermission` 5 角色/平台角色 exclude/顾客拒绝/requireAll 不误放行；`resolveNotificationRoute` 全分支；源码读取 App.jsx/MerchantRepairList.jsx/NotificationCenter.jsx/menuPermissions.js/ProtectedRoute.jsx | `bash scripts/verify-3656.sh r4`（`cd frontend-pc && node --test tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs src/config/menuPermissions.test.js`） | `docs/evidence/3656/R4-node-tests.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_ACCESS_NORMALIZE=1` `T3656_ACCESS_SCOPES=1` `T3656_ACCESS_INVALID_NONE=1` `T3656_MENU_ROLE_MATRIX=1` `T3656_MENU_EXCLUDES_PLATFORM=1` `T3656_MENU_CUSTOMER_DENIED=1` `T3656_SOURCE_MENU_LABEL=1` `T3656_SOURCE_BREADCRUMB_TITLE=1` `T3656_SOURCE_NO_CARD_TITLE=1` `T3656_SOURCE_SERVER_ACCESS=1` `T3656_SOURCE_PAGE_SIZE=1` `T3656_SOURCE_NO_DEFAULT_RANGE=1` `T3656_NOTIF_ROUTE=1` `R4_NODE_TEST_EXIT=0`；derived：stdout token 全 1、exit 0、源码含 `REPAIR_MENU_LABEL`/`REPAIR_ROUTE_TITLE`/`/site-members/me`/五端点与 scope/page_size、无 `recent30` 默认范围 | 非法 payload 未 fail-closed；service scopes 仍允许 unassigned；平台/顾客被 REPAIR_LIST_PERMISSION 放行；App 菜单/面包屑仍为旧标题；页面仍本地推导角色或带默认 30 天范围/旧 `mode=mine` 分支；通知路由回归；exit 非 0 → FAIL |
| R5 | fix commit 后干净工作树；Node 可用；frontend-pc 依赖已装；ESLint 覆盖变更 PC 源文件；既有 node tests；fresh `npm run build` | `bash scripts/verify-3656.sh r5`（heavy-run host 锁） | `docs/evidence/3656/R5-pc-lint-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0` | ESLint 失败或 no-undef>0；既有 node tests 失败；build 失败；exit 非 0 → FAIL |
| R6 | 移动端 vitest：mock `/site-members/me` 返回 `repair_access` 各场景（merchant_staff：tabs [service,warranty]、work all、service all；site_member：tabs [warranty]、work [all,mine]、service []；pure tech：tabs [service,warranty]、service mine、work [mine,unassigned]、can_claim true；combined：tabs [service,warranty]、service [all,mine]；customer token）；mock `GET /api/repair-requests?scope=...`、`GET /api/admin/repair-services?scope=...`、`GET /api/repair-services?scope=mine`；403 场景 | `bash scripts/verify-3656.sh r6`（vitest `scripts/page-smoke/repair-visibility-3656.test.jsx` 经 heavy-run，Node22） | `docs/evidence/3656/R6-mobile-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`M3656_MERCHANT_STAFF_SERVICE_DEFAULT=1` `M3656_MERCHANT_STAFF_WORK_SCOPE_ALL=1` `M3656_SITE_ONLY_WORK=1` `M3656_SITE_NO_SERVICE_CALL=1` `M3656_TECH_SERVICE_MINE=1` `M3656_TECH_WORK_MINE_AND_UNASSIGNED=1` `M3656_COMBINED_SERVICE_ALL=1` `M3656_SCOPE_403_EXPLICIT_ERROR=1` `M3656_CUSTOMER_UNCHANGED=1` `R6_VITEST_EXIT=0`；derived：DOM 文本包含各角色 Tab/行/错误文案，fetch URL 含 scope 且 site 场景无服务单请求 | merchant staff 默认非服务或服务未用 `scope=all`/page_size=25；site 出现服务 Tab 或请求服务接口；纯技师默认非服务、工单未同时取 mine/unassigned、误请求管理端点；组合缺工作台或服务列表；403 静默空列表；顾客视图变化；vitest 失败/exit 非 0 → FAIL |
| R7 | fix commit 后干净工作树；Node22；移动依赖已装；ESLint 覆盖 `frontend-mobile/src/pages/MyRepairs.jsx`；回归 vitest `repair-visibility-3656.test.jsx` 与 `repair-merchant-tech-3613.test.jsx`；fresh `npm run build:h5` 与 `npm run build:weapp`；wxml 原生 HTML 探针 | `bash scripts/verify-3656.sh r7`（heavy-run host 锁） | `docs/evidence/3656/R7-mobile-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`M3656_ESLINT_EXIT=0` `M3656_ESLINT_UNDEF=0` `M3656_REGRESSION_VITEST_EXIT=0` `M3656_H5_BUILD_EXIT=0` `M3656_WEAPP_BUILD_EXIT=0` `M3656_WXML_RAW_HTML=0`；derived：wxml 命中数 0、dist-weapp/dist-h5 产物存在 | ESLint no-undef>0；回归 vitest 失败；H5/weapp 构建失败；wxml 探针 count>0（原生 HTML 泄漏）；exit 非 0 → FAIL |
| R8 | 修后树 5 篇核心文档 + runbook 真身；`grep -F` 关键片段；`scripts/api-endpoint-check.sh --extract` 含方法 `POST` 与路径 `/api/repair-requests/:id/claim`；`--check docs/evidence/3656/plan.md`（计划文本中新增端点按方法路径分离，已注册端点全部已知） | `bash scripts/verify-3656.sh r8`（静态 grep + endpoint 检查） | `docs/evidence/3656/R8-docs-sync.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_DOC_UI_MENU=1` `T3656_DOC_UI_ROLE_MATRIX=1` `T3656_DOC_API_SCOPE=1` `T3656_DOC_API_CLAIM=1` `T3656_DOC_API_CREATED_BY=1` `T3656_DOC_PERMS_CURRENT_ORG=1` `T3656_DOC_CASES_SERVICE=1` `T3656_DOC_CASES_REPAIR=1` `T3656_ROUTE_CLAIM=1` `T3656_PLAN_ENDPOINT_UNKNOWN=0` `R8_CMD_EXIT=0`；derived：文档含菜单/面包屑/角色矩阵/scope/claim/created_by/当前组织角色/用例口径；registry 含 claim 路由；check UNKNOWN=0 | 任一文档缺新口径关键片段；新认领路由未注册；计划端点检查 UNKNOWN>0 或 TOTAL=0；runbook 缺失/无 163 修正步骤；exit 非 0 → FAIL |
| R9 | fixture TSV：异常文件含 1 行 `site-xty  org-xty  3332ac1f-sim  site_member,repair_technician` 与 1 行干净 `site-a1 org-a1 user-clean site_member`；干净文件只含干净行；另 `--expect-clean` 双向检查；runbook 文件存在 | `bash scripts/verify-3656.sh r9`（`bash scripts/audit-site-technician-3656.sh --fixture <file>` + grep runbook） | `docs/evidence/3656/R9-site-tech-audit.txt` | 首行 provenance；末行 `RESULT: PASS`；`SITE_TECH_ANOMALY_ROWS=1` `SITE_TECH_ANOMALY_HAS_163=1` `SITE_TECH_CLEAN_ROWS=0` `SITE_TECH_DB_WRITES=0` `SITE_TECH_RUNBOOK_READY=1` `R9_CMD_EXIT=0`；derived：异常 fixture 输出行含 user_id 与 repair_technician；干净 fixture 行数 0；`--expect-clean` 对异常 exit 1 对干净 exit 0；脚本无写 SQL | 异常行未命中或计数错误；干净 fixture 误报；`--expect-clean` 不判红；脚本含写语句或 DB_WRITES 非 0；runbook 缺 IAM 西铁营移除/卡丹萨商户迁入纯技师/本地 site_members 核对步骤；exit 非 0 → FAIL |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3656.sh r1` | `docs/evidence/3656/R1-backend-visibility.txt` | `B3656_BACKEND_BUILD_EXIT=0` `B3656_HANDLERS_TEST_EXIT=0` `B3656_DATABASE_TEST_EXIT=0` `B3656_EXISTING_TESTS_EXIT=0` `B3656_MERCHANT_STAFF_TABS=1` `B3656_PURE_TECH_TABS=1` `B3656_COMBINED_TABS=1` `B3656_SITE_TABS=1` `B3656_PLATFORM_DENIED=1` `B3656_CROSS_ORG_NO_AMPLIFY=1` `B3656_SITE_ORG_TECH_GUARD=1` `B3656_ENSURE_SITE_MEMBER_DROPS_TECH=1` `B3656_MERCHANT_ALL_SCOPE=1` `B3656_SITE_ALL_SCOPE=1` `B3656_SITE_MINE_CREATED_BY=1` `B3656_TECH_MINE_WORKER=1` `B3656_TECH_UNASSIGNED_NONTERMINAL=1` `B3656_COMBINED_MINE_TECH=1` `B3656_SERVICE_ALL_SCOPE=1` `B3656_SERVICE_TECH_MINE=1` `B3656_SERVICE_COMBINED=1` `B3656_SITE_SERVICE_DENIED=1` `B3656_SCOPE_FORBIDDEN_403=1` `B3656_INVALID_SCOPE_400=1` `B3656_PAGE_SIZE_WHITELIST=1` `B3656_ORDER_CREATED_DESC=1` `B3656_TIME_RANGE=1` `B3656_CLAIM_CONCURRENCY=1` `B3656_CLAIM_RULES=1` `B3656_WORK_DETAIL_PARITY=1` `B3656_SERVICE_DETAIL_PARITY=1` `B3656_CUSTOMER_PATH=1` `B3656_ME_REPAIR_ACCESS=1` `B3656_CREATED_BY_ARTIFACT=1` `B3656_CROSS_MERCHANT=1` | 同左，末行 `RESULT: PASS` | 任一角色越权/漏权；scope 返回集合错误；历史 NULL 进入 mine；page_size 非 25/50 未 400；越权 scope 未 403；claim 双 200；site org 守卫失效；ensureSiteMember 仍保留 tech；详情/列表不一致；既有测试失败；exit 非 0；任一 token 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3656.sh r2` | `docs/evidence/3656/R2-role-tabs-ui.txt` | `UI3656_MERCHANT_DEFAULT_SERVICE=1` `UI3656_MERCHANT_WORK_BUTTONS=1` `UI3656_TECH_DEFAULT_SERVICE_MINE=1` `UI3656_TECH_WORK_BUTTONS=1` `UI3656_COMBINED_BUTTONS=1` `UI3656_SITE_ONLY_WORK=1` `UI3656_SITE_WORK_BUTTONS=1` `UI3656_SERVICE_NO_UNASSIGNED=1` `UI3656_SCOPE_SINGLE_SELECT=1` `UI3656_PAGE_SIZE_25_50=1` `UI3656_TIME_RANGE_TAG_REMOVABLE=1` `UI3656_STATUS_PLACEHOLDER=1` `UI3656_PAGE_NO_DUPLICATE_TITLE=1` `UI3656_CLAIM_BUTTON_FLOW=1` `UI3656_SCOPE_FORBIDDEN_ALERT=1` `UI3656_CUSTOMER_NO_ACCESS=1` `UI3656_PLATFORM_ADMIN_DENIED=1` `UI3656_DEEPLINK_OPENS_DETAIL=1` `UI3656_NO_JS_ERRORS=1` `R2_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | 任一角色 Tab/默认/按钮错；服务单显示未分配；按钮组可多选；page_size 非 25 或选项缺 25/50；时间标签不可移除或有常驻全部；状态下拉重复全部；重复总标题；认领/409 无反馈；403 显示空表；平台/顾客可见或请求内部接口；深链失效；JS 异常/exit 非 0；任一 token 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3656.sh r3` | `docs/evidence/3656/R3-notification-route-ui.txt` | `UI3656_NOTIF_NAVIGATE=1` `UI3656_NOTIF_ORDER_QUERY=1` `UI3656_NOTIF_READ_POST=1` `UI3656_NOTIF_MISSING_ID_BASE=1` `UI3656_NOTIF_INVITE_STILL=1` `R3_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | 点击只标已读无导航或未 POST read；location 缺 order_id 或值错；缺 ref_id 不跳列表；invite 不再跳 `/staff/invites`；JS 异常/exit 非 0；任一 token 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3656.sh r4` | `docs/evidence/3656/R4-node-tests.txt` | `T3656_ACCESS_NORMALIZE=1` `T3656_ACCESS_SCOPES=1` `T3656_ACCESS_INVALID_NONE=1` `T3656_MENU_ROLE_MATRIX=1` `T3656_MENU_EXCLUDES_PLATFORM=1` `T3656_MENU_CUSTOMER_DENIED=1` `T3656_SOURCE_MENU_LABEL=1` `T3656_SOURCE_BREADCRUMB_TITLE=1` `T3656_SOURCE_NO_CARD_TITLE=1` `T3656_SOURCE_SERVER_ACCESS=1` `T3656_SOURCE_PAGE_SIZE=1` `T3656_SOURCE_NO_DEFAULT_RANGE=1` `T3656_NOTIF_ROUTE=1` `R4_NODE_TEST_EXIT=0` | 同左，末行 `RESULT: PASS` | 非法 payload 未 fail-closed；service 允许 unassigned；平台/顾客被放行；App 菜单/面包屑旧标题；页面仍有本地推导/默认范围/旧 mode 分支；通知回归；exit 非 0；任一 token 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3656.sh r5` | `docs/evidence/3656/R5-pc-lint-build.txt` | `T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0` | 同左，末行 `RESULT: PASS` | ESLint 失败或 no-undef>0；既有 node tests 失败；npm run build 失败；任一 exit 非 0 即 FAIL | dev |
| R6 | `bash scripts/verify-3656.sh r6` | `docs/evidence/3656/R6-mobile-ui.txt` | `M3656_MERCHANT_STAFF_SERVICE_DEFAULT=1` `M3656_MERCHANT_STAFF_WORK_SCOPE_ALL=1` `M3656_SITE_ONLY_WORK=1` `M3656_SITE_NO_SERVICE_CALL=1` `M3656_TECH_SERVICE_MINE=1` `M3656_TECH_WORK_MINE_AND_UNASSIGNED=1` `M3656_COMBINED_SERVICE_ALL=1` `M3656_SCOPE_403_EXPLICIT_ERROR=1` `M3656_CUSTOMER_UNCHANGED=1` `R6_VITEST_EXIT=0` | 同左，末行 `RESULT: PASS` | merchant staff 默认非服务或服务未用 scope=all/page_size=25；site 出现服务 Tab 或调用服务接口；纯技师默认非服务或工单缺 mine/unassigned 或请求管理端点；组合缺列表或工作台；403 静默空列表；顾客视图变化；vitest 失败/exit 非 0；任一 token 0 即 FAIL | dev |
| R7 | `bash scripts/verify-3656.sh r7` | `docs/evidence/3656/R7-mobile-build.txt` | `M3656_ESLINT_EXIT=0` `M3656_ESLINT_UNDEF=0` `M3656_REGRESSION_VITEST_EXIT=0` `M3656_H5_BUILD_EXIT=0` `M3656_WEAPP_BUILD_EXIT=0` `M3656_WXML_RAW_HTML=0` | 同左，末行 `RESULT: PASS` | ESLint no-undef>0；相关回归 vitest 失败（含 3613）；H5/weapp 构建失败；wxml 原生 HTML 探针 count>0；任一 exit/值非 0 即 FAIL | dev |
| R8 | `bash scripts/verify-3656.sh r8` | `docs/evidence/3656/R8-docs-sync.txt` | `T3656_DOC_UI_MENU=1` `T3656_DOC_UI_ROLE_MATRIX=1` `T3656_DOC_API_SCOPE=1` `T3656_DOC_API_CLAIM=1` `T3656_DOC_API_CREATED_BY=1` `T3656_DOC_PERMS_CURRENT_ORG=1` `T3656_DOC_CASES_SERVICE=1` `T3656_DOC_CASES_REPAIR=1` `T3656_ROUTE_CLAIM=1` `T3656_PLAN_ENDPOINT_UNKNOWN=0` `R8_CMD_EXIT=0` | 同左，末行 `RESULT: PASS` | 任一文档缺关键片段（ui 缺维修管理/角色矩阵/分配范围/25-50；api 缺 scope/claim/created_by/repair_access；permissions 缺当前组织上下文与网点禁 tech；cases 缺服务单优先/工单范围/认领/深链；runbook 缺 163 修正步骤）；claim 路由未注册；plan endpoint check UNKNOWN>0 或 TOTAL=0；exit 非 0；任一 token 0 即 FAIL | dev |
| R9 | `bash scripts/verify-3656.sh r9` | `docs/evidence/3656/R9-site-tech-audit.txt` | `SITE_TECH_ANOMALY_ROWS=1` `SITE_TECH_ANOMALY_HAS_163=1` `SITE_TECH_CLEAN_ROWS=0` `SITE_TECH_DB_WRITES=0` `SITE_TECH_RUNBOOK_READY=1` `R9_CMD_EXIT=0` | 同左，末行 `RESULT: PASS` | 异常 fixture 未命中或计数错；干净 fixture 误报；`--expect-clean` 不判红；脚本写 SQL 或 DB_WRITES 非 0；runbook 缺步骤；exit 非 0；任一 token 0 即 FAIL | dev |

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
| `docs/evidence/3656/R9-site-tech-audit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  - 需求：Issue #3656 最新 Owner 评论（2026-12-20T03:08:43Z，含 §1–§6 全部口径）与 `confirm fail-reopen policy=needMore`；#3667 复测记录（2026-12-20）确认返工范围。
  - 后端现状：`backend/handlers/repair_visibility.go:1-406`（旧并集谓词）、`repair_admin.go:18-80`、`repair_service_admin_2129.go:1-155`、`repair_service.go:1996-2169`、`repair_request.go:30-90,250-360`、`role.go:16-120`、`repair.go:624-660`、`iam_proxy.go:1331-1390`、`technician_profile.go:180-240,280-450`、`backend/main.go:494,709,883-896,912`、`backend/models/models.go:675-740`、`backend/database/db.go:418-530,700-830`、`backend/services/role_derive.go`、`backend/services/technician_scope.go`（`IsSiteDomainOrg`/`ErrSiteScopeTechnician`）。
  - 前端现状：`frontend-pc/src/App.jsx:429,539,775`、`frontend-pc/src/config/menuPermissions.js:55-137`、`frontend-pc/src/components/ProtectedRoute.jsx:132-175`、`frontend-pc/src/utils/repairAccess.js:1-111`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:1-437`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/utils/notificationRoute.js`、`frontend-mobile/src/pages/MyRepairs.jsx:1-661`、`frontend-mobile/src/utils/role.js`。
  - 文档权威：`docs/spec/ui/ui.md:1374-1375,4410-4425`、`docs/spec/api/api.md:4986-4995,5125-5150`、`docs/spec/permissions.md:300-330`、`docs/cases/repair-service.md`、`docs/cases/repair.md`；#3601 记录 163 的 5 个登录点与 IAM 组织关系。
  - 数据库访问：`docker exec jobmaster-postgres psql -U tuneloop_user -d tuneloop_debug`（开发）与预生产 `.env` 确认的 `tuneloop_pre_snapshot`；本单不执行任何预生产/生产写入。
- **差异核对**：`git fetch origin --prune` 后本地 `develop` 基线为 `origin/develop @ eabd03201`（Rev 2 已合并 `41c2f39c3`）；工作树未修改业务文件；#3667 状态测试计划保持 OPEN 待复测，不在本单改动。
- **端点核对（Endpoint Table Rule）**：`bash scripts/api-endpoint-check.sh --check tmp/plan-3656-rev3.md` → `OK=n UNKNOWN=0 TOTAL=n`（所有已注册端点；新增认领端点按 #3565 D9 先例以「方法 `POST` + 路径 `/api/repair-requests/:id/claim` 分离」书写，避免 accept 期 E_ENDPOINT_UNKNOWN；实现后 R8 用 `--extract` 校验该路由已注册）。端点清单：`GET /api/site-members/me`、`GET /api/merchant/repair-requests`、`GET /api/repair-requests`、`GET /api/repair-requests/:id`、`GET /api/admin/repair-services`、`GET /api/repair-services`、`GET /api/user/repair-services/:id`、`GET /api/notifications`、`POST /api/notifications/:id/read`。
- **损坏输入拒绝**：
  - 后端：未知/空 scope → 400；越权 scope → 403；page_size 非 25/50 → 400；平台管理员/无能力/跨商户/未知 org → 无能力或 403/404；`created_by IS NULL` 不进入 `mine`；认领已结束/已认领 → 409；迁移文件缺失/工件未登记 → database test FAIL；site org 授予 repair_technician → 400 且零 IAM 调用；`ensureSiteMember` 剥离 tech 后保留 site_admin/site_member。
  - 前端：缺失/非法 `repair_access` → 无 Tab 提示，不发列表请求；非 20000/网络错误 → 显式中文 Alert，不渲染「暂无数据」空表；claim 409 显示明确错误；时间范围清除回到全部时间；page_size 仅 25/50。
  - 移动端：`repair_access` 缺失或 `tabs=[]` 不请求内部列表；403 显式文案+重试；不新增原生 HTML 交互/媒体标签。
- **工具预检（light 边界）**：本轮只读执行 `gh` / `git` / `grep` / `sed` / `jq` / selector / `api-endpoint-check.sh` / `plan-lint.sh`；未运行 `go build/test`、`npm`、`vitest`、`make`、pre-ready、worktree。PC UI 用 esbuild + headless Chromium 真实 DOM（Chromium 缺失 exit 2 判 FAIL，不得 SKIP）；移动 UI 用既有 vitest + @testing-library/react；Go 定向测试经 `scripts/heavy-run.sh --scope host`；盲区：mock fetch 不覆盖真实预生产 token/真机与微信审核，真机/预生产 163 登录验证归 Ops Follow-up 与验收人工清单。

## Decision Lock

| 决策 | 责任人 | 锁定条件 | 未锁定时的处理 |
|------|--------|----------|----------------|
| D1 口径权威与语义边界 | Architect（依据 Owner 2026-12-20 评论） | `target_semantics` 为 Owner 2026-12-20 定稿口径唯一权威；`historical_baseline` 仅指 Rev 2 已合并实现与旧断言，逐条在「语义变更」翻转；角色只按当前登录组织关系判定，不合并其它组织/本地 site_members/users.roles；范围矩阵、默认 Tab/筛选、排序分页时间标签按 §1.1 锁定 | 任一方向越权/漏权或 UI 与矩阵不符 → R1/R2/R6 负例红，回 Architect |
| D2 服务单优先与默认筛选 | Architect | 有服务单 Tab 时 tabs 顺序 `["service","warranty"]`、默认 `service`；商户管理员/直属员工服务默认 all，纯维修师服务默认 mine，组合默认 all；工单默认 all（商户员工/网点/组合）、mine（纯维修师）；服务单永不显示未分配；同一 Tab 范围按钮单选 | 默认 Tab/筛选或按钮越界 → R2/R6 红 |
| D3 分页/排序/时间范围范围 | Architect | PC 列表端点 `GET /api/merchant/repair-requests` 与 `GET /api/admin/repair-services` 实现 `page_size` 白名单 25/50 默认 25、`created_at DESC`、`start/end` 过滤 `created_at`；移动兼容端点 `GET /api/repair-requests`/`GET /api/repair-services` 保持既有响应形状与调用方兼容，但共享同一角色上下文/scope 校验；旧 `scope=site` 移除 | 端点形状/参数与合同不符 → R1/R8 红；静默截断既有扫描调用 → REJECT |
| D4 `created_by` 字段与回填 | Architect | 新增可空列 `repair_requests.created_by`（varchar(255) index）；不回填历史（NULL 仅出现 all）；新创建路径写 IAM sub；迁移成对 + `defaultMigrationArtifacts` 登记 + database 测试 | 回填猜测创建人或历史 NULL 进入 mine → R1 负例红 |
| D5 认领端点范围与并发 | Architect | 新增路由方法 `POST` 与路径 `/api/repair-requests/:id/claim`（方法路径分离书写）；仅当前商户上下文的维修师/组合身份可认领未分配非终态工单；条件 UPDATE 保并发；已认领他人 → 409 `40900` 明确错误；不改变状态、不实现开始/结束维修（仍在微信小程序）；不新增其它端点 | 认领非并发安全或站点/普通员工可认领 → R1 红 |
| D6 网点技师守卫与 163 数据修正 | Architect + ops | 代码守卫（technician_profile 写前校验商户 org + ensureSiteMember 剥离 tech + 读侧撤销 fn_roles 并入 site_members）+ 只读巡检脚本；163 预生产/生产 IAM 与本地 site_members 实际修正、刷新登录验证属 Ops Follow-up（红线：AI 不改预生产/生产数据），runbook 交付于 `docs/ops/repair-3656-163-account-fix.md` | 在代码外执行生产/预生产写操作 → 红线违规；缺守卫 → R1/R9 红 |
| D7 163 西铁营登录语义与 Owner 评论第 5 节字面差异 | Architect + Owner 复测确认 | Owner 2026-12-20 口径表明确「网点管理员/网点员工：可见 Tab 仅维修工单，无服务单 Tab，服务单接口拒绝」；第 5 节 163 一句「登录西铁营网点时不显示/不可访问维修管理」与表格字面存在差异。本计划按**权威角色矩阵表**执行：西铁营上下文无 `repair_technician` 能力、无服务单 Tab/接口、无维修师工作台，仅保留网点级维修工单 Tab；卡丹萨商户上下文为纯维修师（服务单默认我的、工单我的/未分配）。Ops Follow-up 请 Owner 复测确认；若要求网点级完全无入口则需回 Architect 修改矩阵与 R1/R2/R6 | 未按矩阵实现 → R1/R2/R6 红；若 Owner 坚持完全无入口 → 重开计划，不静默绕过 |
| D8 平台/系统管理员排除 | Architect | 入口：`REPAIR_LIST_PERMISSION` 带 `excludeSystemRoles`，`checkPermission` 拒 platform/system 角色，`ProtectedRoute` 跳过系统角色全放行；后端平台判定拒绝且 `/site-members/me` 返回空 `repair_access`；不波及其它路由的系统角色放行 | 平台管理员可见入口或接口 200 → R1/R2/R4 红 |
| D9 核心文档与迁移同步 | Architect | 5 篇核心文档按 `## Core Update` 先改；新增 `docs/ops/repair-3656-163-account-fix.md`；`api.md` 记录新端点与字段；不改 `docs/topics/iam/iam.md` symlink；不改 `backend/services/role_templates.go` 权限模板与权限码 | 文档未同步/改权限模板 → R8 红或 REJECT |
| D10 selector 未识别标签与检查豁免 | Architect | `mobile`/`notification` 为未识别宽泛标签（`WARN:CHECK_UNKNOWN_TAG`），不阻塞；未选中模块记录 `SKIP:CHECK_NOT_SELECTED`；本单无 UI static 豁免（R2/R3/R6 全部真实 render），R8 为文档/registry 静态检查 | 不阻塞；新增标签后按 selector 重选 |
| D11 端点书写与验证边界 | Architect | 新端点按「方法 + 路径分离」书写通过 plan-lint 端点门（#3565 D9 先例），实现后 R8 用 `api-endpoint-check.sh --extract` 实证注册；重命令逐条 heavy-run host；不跑全量 `go test ./...`/全量 npm build；`### Gate Scope` 绑定 Gate-Board #2450 | 计划端点门失败直接修计划；未注册 claim 路由 → R8 红 |
| D12 范围边界 | Architect | 不修改维修服务写操作业务语义（报价/加价/支付/发回/评价/转派既有流程除角色上下文可见性与守卫外不改）；不改 `TechRepairSections` 内部交互与顾客创建/支付流程；不改 `NotificationCenter`/`notificationRoute` 语义；不改 `pending-dispatch` #2122 现状；不实现 PC 端报价/开始/结束维修；不改 IAM 仓库/权限模板 | 发现同族缺陷另立 Issue，不带病 PASS |

## Out of Scope

- 不修改 `backend/services/role_templates.go`（不新增/调整权限位、权限码、角色模板），不修改 IAM 仓库代码或跨仓同步协议。
- 不修改维修服务写操作端点（`quote`/`adjust`/`accept`/`ship`/`receive`/`start`/`complete`/`dispatch`/`reassign`/`review`）的业务状态机与既有权限门控（除 1.4 指定的 technician 授权守卫与站点成员剥离）；`GET /api/repair-services/pending-dispatch` 保持 #2122 现状。
- 不实现 PC 端维修师报价/开始/结束维修/转派新入口；开始/结束维修仍在微信小程序（Owner 明确「PC 全流程操作放下一期」）。
- 不修改 `NotificationCenter.jsx` / `notificationRoute.js` 既有动作路由语义（仅回归）；不修改顾客创建维修服务流程与 `TechRepairSections.jsx` 内部交互。
- 不执行预生产/生产真实数据写入（IAM 组织关系、`site_members` 修正、刷新 token 等归 Ops Follow-up 与 Owner 授权），不执行 `make release` / `weapp-upload-*` / 真机人工验收。
- 不修改 `docs/topics/iam/iam.md`（外部 symlink 禁改）、`docs/spec/features.md`、`docs/spec/account-lifecycle.md`；不修改其它项目历史证据产物（`docs/evidence/3613` 等）与既有 `scripts/verify-3613.sh` 除本次语义翻转所需的期望 token 同步外。
- 不处理其它通知动作（`order`/`damage_accept_reject` 等）与 `repair_svc_*` 以外的移动端通知跳转；不新增移动端页面或 weapp 薄壳；不修改 `scripts/plan-lint.sh` 等共享校验器。
- 不实现网点 owner（加盟店）穿透子网点能力（Owner 明确当前单层网点、后续议题）。

## Dependencies

none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑后端定向 Go 测试/构建、PC 定向 node 测试/ESLint/build/headless DOM、移动定向 vitest/ESLint/build:h5/build:weapp/wxml 探针、文档静态断言与巡检脚本 fixture；全量回归由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: L
- Basis: 后端 11 个实现文件（含新 `repair_claim.go`）+ 模型/迁移 3 文件 + 9 个测试/证据文件；PC 7 个源/测试文件；移动 3 个页面/测试文件；2 个验证脚本 + 1 个新巡检脚本 + verify-3613 期望同步；5 篇核心文档 + 1 篇 runbook；9 条证据合同行；1 个新增可空列迁移、1 个新端点、1 个新登记工件
- Confidence: high（角色/范围/迁移/守卫均可在测试库与 fixture 确定性验证；唯一外部不确定项是 163 预生产数据修正与 Owner 对 D7 的复测确认，已移入 Ops Follow-up）

### Files（变更文件清单）

实现：

- `backend/handlers/repair_visibility.go`
- `backend/handlers/repair_claim.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/repair_admin.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/repair_service_admin_2129.go`
- `backend/handlers/repair.go`
- `backend/handlers/role.go`
- `backend/handlers/technician_profile.go`
- `backend/handlers/iam_proxy.go`
- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20261220001_repair_request_created_by.up.sql`
- `backend/database/migrations/20261220001_repair_request_created_by.down.sql`
- `backend/main.go`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/components/ProtectedRoute.jsx`
- `frontend-pc/src/utils/businessRole.js`
- `frontend-pc/src/utils/repairAccess.js`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/src/components/NotificationCenter.jsx`
- `frontend-pc/src/utils/notificationRoute.js`
- `frontend-mobile/src/pages/MyRepairs.jsx`

测试与证据脚本：

- `backend/handlers/repair_visibility_3656_test.go`
- `backend/database/db_artifacts_3656_test.go`
- `backend/handlers/repair_service_receive_2116_test.go`
- `backend/handlers/repair_service_reassign_2229_test.go`
- `backend/handlers/repair_service_2513_test.go`
- `backend/handlers/repair_service_test.go`
- `backend/handlers/repair_service_tenant_2134_test.go`
- `backend/handlers/repair_service_2248_test.go`
- `backend/handlers/repair_domain_explicit_scope_2261_test.go`
- `backend/handlers/repair_request_merchant_tech_3613_test.go`
- `frontend-pc/tests/repairAccess-3656.test.mjs`
- `frontend-pc/tests/notificationRoute-3656.test.mjs`
- `frontend-pc/src/config/menuPermissions.test.js`
- `frontend-mobile/scripts/page-smoke/repair-visibility-3656.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx`
- `scripts/verify-3656.sh`
- `scripts/verify-3656-ui.mjs`
- `scripts/verify-3613.sh`
- `scripts/audit-site-technician-3656.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `docs/cases/repair-service.md`
- `docs/cases/repair.md`
- `docs/ops/repair-3656-163-account-fix.md`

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
- `docs/evidence/3656/R9-site-tech-audit.txt`

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 菜单/面包屑/页面标题不是「维修管理」且页面内重复总标题 | 打开 `/repair/requests` | App 文案仍为 `维修工单列表`，`MerchantRepairList` 用 Card title「维修管理」与页面结构重复 | 无菜单/面包屑命名断言与无重复标题 DOM 断言 | App 菜单配置、routeMap、其它维修入口 `/repair/settings` 不改 | 前端共享常量 `REPAIR_MENU_LABEL`/`REPAIR_ROUTE_TITLE` + 移除 Card title | R4 源码断言常量/App 接线 + R2 DOM 无重复标题 | 常量单点 + R4/R2 双向断言；文档 ui.md 固化 |
| 店员/维修师进入维修管理看到错误 Tab、默认 Tab 不是服务单、按钮组错位 | 角色上下文与矩阵不符；前端仍本地推断角色 | 旧实现按 `fn_roles ∪ site_members` 放大且默认工单、站点也有服务单 Tab | 无按 5 类当前组织上下文的 payload 驱动 DOM 场景 | `/repair/requests` PC、`/my-repairs` 移动端、`/site-members/me` 消费方 | 后端单一 `repairCallerScope` + `repair_access`；PC/移动只消费 payload | R1 矩阵/handler token；R2/R6 各角色真实 DOM 默认 Tab/按钮；R4 normalize 负例 | 服务端 scope 单一权威；前端 fail-closed；R1/R2/R4/R6 锁定 |
| 网点级员工选择「我的」看到全部工单或无工单；维修师「我的」含自己创建工单 | 工单 scope=mine / all / unassigned 语义错配；无 created_by | 旧谓词按站点/worker 粗分，未区分创建人与被指派人，无 created_by 列 | 无 created_by NULL/本人/site 我的/ tech worker_mine/未分配终态负例 | `GET /api/merchant/repair-requests`、`GET /api/repair-requests`、`GET /api/repair-requests/:id` | 新增 `created_by` 列与迁移；scope 谓词按角色/上下文分派；详情同义 | 数据库工件测试 + R1 `SITE_MINE_CREATED_BY`/`TECH_MINE_WORKER`/`TECH_UNASSIGNED_NONTERMINAL`/`CLAIM` 负例 | `created_by` 可空不回填；列表/详情同函数测试；文档 cases/repair.md |
| 服务单 Tab 在网点级出现或接口 403/空表；纯维修师看不到自己服务单 | 服务单 scope/上下文仍按旧 `scope=site`、`repair:read` 或并集角色 | 旧 `ListTasks`/`ListMerchantRepairServices` 允许网点店员本商户；`GetMyRoles` 并集放大 | 旧 #2122/#3656 断言固化网点可见服务单 | `/api/admin/repair-services`、`/api/repair-services`、`/api/user/repair-services/:id`、PC/移动服务 Tab | site 上下文无服务能力统一 403；商户员工 all/纯技师 mine；详情同谓词 | R1 `SITE_SERVICE_DENIED`/`SERVICE_ALL_SCOPE`/`SERVICE_TECH_MINE`/`SERVICE_DETAIL_PARITY`；R2/R6 无服务 Tab/接口拒绝 | 角色上下文单源；语义变更表翻转旧断言；R8 docs 同步 |
| 越权 scope 返回 200 而非 403；非法 scope/page_size 静默回落 | 客户端传 `scope=all/mine/unassigned` 或任意 page_size | 旧接口无 scope 参数、page_size 用 clamp 20 忽略非法值 | 无越权 scope 403 / 非法 scope 400 / page_size 20 负例 | 四个列表 handler、PC query builder、移动请求 | 后端 `parseRepairScope` 403/400、page_size 白名单 25/50 400、前端 query 仅发送合法值 | R1 `SCOPE_FORBIDDEN_403`/`INVALID_SCOPE_400`/`PAGE_SIZE_WHITELIST`；R2 请求 page_size 25/50；R4 query 测试 | 枚举与白名单单一 helper；正负例覆盖；文档 api.md |
| 工单不能认领或并发重复认领无明确错误 | 维修师点击认领 / 两端同时认领 | 无认领端点，无并发条件更新 | 无认领规则/并发/409 负例 | PC 工单列表行、`POST` claim、详情/更新路径 | 新增条件 UPDATE 端点 + PC 认领按钮/错误提示 | R1 `CLAIM_RULES`/`CLAIM_CONCURRENCY` 红绿；R2 认领 200/409 DOM | SQL 单条条件更新；R1 双 goroutine；文档写入 |
| 平台/系统管理员可进入维修管理或调用维修列表 | 系统管理员登录或直输 URL | Frontend `ProtectedRoute` 系统角色全放行 + `repairAccess` system 放行；后端 Role/业务角色未显式拒绝 | 无平台管理员负例（菜单/DOM/接口） | 菜单过滤、ProtectedRoute、`/api/site-members/me`、四列表端点 | 权限常量 `excludeSystemRoles` + ProtectedRoute 跳过 + 后端 `IsPlatformAdmin` 拒绝 | R1 `PLATFORM_DENIED`；R2 `PLATFORM_ADMIN_DENIED`；R4 `MENU_EXCLUDES_PLATFORM` | 权限常量与后端同口径；负例覆盖；文档 permissions.md |
| 时间筛选/分页/排序/状态文案不符合：常驻全部、不重置页码、两个「全部」 | 切换范围/状态/时间，翻页 | 旧页面默认近 30 天范围、无常驻标签、pageSize 20、placeholder 全部 | 无 DOM 断言时间标签 ×/页码重置/25-50 选项/状态 placeholder | PC 工单/服务单两 Tab、移动默认范围 | 共享筛选状态与纯函数 query；服务端 created_at DESC + 25/50；移除默认范围 | R1 `ORDER_CREATED_DESC`/`TIME_RANGE`；R2 `TIME_RANGE_TAG_REMOVABLE`/`PAGE_SIZE_25_50`/`STATUS_PLACEHOLDER`/`SCOPE_SINGLE_SELECT`；R4 query 测试 | 服务端排序/分页唯一；前端纯函数测试；文档 ui.md/api.md |
| 163 在网点上下文继承维修师能力或网点绑定 repair_technician 无守卫 | IAM 网点组织历史含 repair_technician；technician_profile 可写入 site org；ensureSiteMember 保留 tech | 旧并集放大 + 授权路径缺商户 org 校验 + 同步保留多角色技术身份 | 无 site 上下文丢弃 tech / 守卫拒绝 / ensureSiteMember 剥离 / 巡检脚本用例 | 登录上下文、repair_access、tech profile 授权、site_members 同步、IAM 组织关系写操作 | 上下文按当前 org 判定并丢弃 site tech；写前 IsSiteDomainOrg 守卫；ensureSiteMember 剥离；只读巡检脚本 + runbook | R1 `SITE_ORG_TECH_GUARD`/`ENSURE_SITE_MEMBER_DROPS_TECH`/`CROSS_ORG_NO_AMPLIFY`；R9 异常/干净 fixture；Ops Follow-up 163 修正 | 单点守卫 + 巡检脚本；文档 runbook/permissions.md；生产只读排查待办 |
| 通知点击维修消息只标已读不跳转（Rev 2 Bug 2 回归风险） | `repair_svc_*`/`ref_type=repair_service` 点击缺路由或缺 ref_id | 历史 `ACTION_ROUTES` 缺失；本次改动误删路由解析 | 无点击 DOM 与 location 断言 | `NotificationCenter.jsx`、`notificationRoute.js`、深链 `order_id` 详情 | 保留 `resolveNotificationRoute` + 先 read 后导航 + 深链直接详情（不受默认筛选限制） | R3 三场景 DOM + R2 `DEEPLINK_OPENS_DETAIL` + R4 路由分支 | 不改通知解析语义；每轮合同回归；文档 cases/repair-service.md |

## Ops Follow-up

- 待办（原文保留，Owner 2026-12-20 口径 §5）：预生产 `linwx1978@163.com`（163）账号修正与生产/预生产扫描，**AI 不执行预生产/生产写操作**（红线）：
  - IAM「卡丹萨西铁营」网点组织关系移除 `repair_technician`（仅保留网点角色 `site_member`/`site_admin`）；同步核对/修正本地 `site_members`（剥离 `repair_technician`；保留网点角色）。
  - IAM「卡丹萨」商户组织关系迁入纯 `repair_technician` 身份：关系角色 `STAFF` + `functional_roles=["repair_technician"]`，**不**加 `merchant_staff`。
  - 刷新登录 token/本地缓存后验证：登录西铁营网点 → 按 D7 矩阵无 `repair_technician` 能力（无服务单 Tab/接口/维修师工作台；仅网点级维修工单 Tab），登录卡丹萨商户 → 纯维修师（服务单默认我的；工单我的/未分配）。
  - 预生产与生产执行 `scripts/audit-site-technician-3656.sh` 只读扫描，确认网点绑定 `repair_technician` 归零（预生产当前预期仅 163 一条历史异常）。
- 验收口径：IAM 关系与本地 `site_members` 修正回执；`audit-site-technician-3656.sh --expect-clean` 输出 anomaly=0 / `DB_WRITES=0`；163 重新登录后两上下文行为符合矩阵（含 D7 Owner 确认）；不动其它账号/不残留脏数据。
- 承接方式：`/review` PASS 关闭分支执行 `bash ~/.config/opencode/scripts/ops-followup.sh --origin 3656 --action ... --target ... --acceptance ... --apply` 生成 `[Ops-Followup of #3656]` 跟踪单（仅 `waitForConfirm`，无 `status:*`）；本单 `status:ready` 与合并不依赖该待办。
- 不阻塞：代码/守卫/巡检脚本/runbook 由本单 R1/R8/R9 证据覆盖；真实数据修正与 Owner 复测由该跟踪单承接。

