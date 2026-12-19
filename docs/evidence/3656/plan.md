## Accepted Plan (Rev 1)

Issue: #3656 — [Bug][PC] 维修师后台维修工单列表为空（服务单 Tab 无权限/接口 403）+ repair_svc_quote 消息点击无响应
Checks-Index: v1

Tags: bug, code:js, ui

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui,notification" --files "frontend-pc/src/config/menuPermissions.js,frontend-pc/src/App.jsx,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-pc/src/components/NotificationCenter.jsx,frontend-pc/src/utils/repairAccess.js,frontend-pc/src/utils/notificationRoute.js,frontend-pc/tests/repairAccess-3656.test.mjs,frontend-pc/tests/notificationRoute-3656.test.mjs,scripts/verify-3656.sh,scripts/verify-3656-ui.mjs,docs/spec/ui/ui.md,docs/cases/repair-service.md,docs/spec/api/api.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`。
> `WARN:CHECK_UNKNOWN_TAG notification`（宽泛标签，非任务特征，登记于 Decision Lock D8）；`WARN:CHECK_CAP dropped=...` 其余模块未选中不打开，按内联最小步骤并记录：`SKIP:CHECK_NOT_SELECTED frontend-diag`（本单根因为已定位的权限/接口/路由缺失，Owner 已提供接口响应码与页面现象，无需 Console 截图前置；前端改动以 R1–R3 headless Chromium 真实 DOM 验证兜底）、`SKIP:CHECK_NOT_SELECTED diag-feasibility`（不新增诊断 console/alert 日志）、`SKIP:CHECK_NOT_SELECTED api-path-check`（端点均由 `scripts/api-endpoint-check.sh --check` 核验，见 Input Truth）、`SKIP:CHECK_NOT_SELECTED contract-check`（不含结构性契约/迁移）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（由 §1.6 角色×状态表与 R1–R3 真实 DOM 覆盖）、`SKIP:CHECK_NOT_SELECTED render-smoke-check`（R1–R3 为 esbuild + headless Chromium 真实渲染）。
> **light 边界**：本轮 `/analyze` 只读 `gh` / `git` / `grep` / `sed` / selector / `api-endpoint-check.sh --check`；未运行 `go` / `npm` / `make` / 全量 pre-ready / 创建 worktree。
> **核心文档一致性**：已读 `AGENTS.md` `## Core Documents` 与 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/cases/repair-service.md`。`docs/spec/ui/ui.md` §3.29 / §3.28.5 / 附录 A 仍写「服务单 Tab 仅 `repair:read`」「消息中心仅 `invite_manage` 直达」，与本单目标口径不一致；计划标记 `[Core Update Required]`，先按 `## Core Update` 修订文档，再改实现与测试。`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/spec/features.md`、`docs/spec/permissions.md` 无权限位变更，不需改。

## 0. 现状与根因（只读核对，baseline `origin/develop @ b5ee3126e`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | PC 菜单与路由把 `/repair/requests` 交给 `cusPermCodes: ['instrument:price_config', 'instrument:read']`（OR）；`repair_technician` 模板含 `instrument:read` 但不含 `repair:read` / `instrument:price_config`，所以维修师能看到菜单与页面 | `frontend-pc/src/App.jsx:429,775`；`backend/services/role_templates.go:73-77` | 菜单可见但页面无可用 Tab |
| F2 | `/repair/requests` 默认 Tab「维修工单」无条件请求 `GET /api/merchant/repair-requests`；该路由后端 `RequireRole("OWNER")`，非商户所有人（含纯维修师 `role=STAFF`）返回 HTTP 403 / code 40300；`WarrantyList` 只处理 `code===20000`，403 被 `api.js` 抛 ApiError 且无 catch，最终静默显示空表 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:61-70,81-92`；`backend/main.go:912`；`frontend-pc/src/services/api.js:343-352` | 首屏即 403 空表；site_admin / merchant_staff 也受同一默认 Tab 影响 |
| F3 | 「服务单」Tab 只在 `canReadRepairServices()`（cus_perm `repair:read`）为真时渲染；纯维修师无 `repair:read` → Tab 不渲染。`GET /api/admin/repair-services` 路由挂 `RequireCusPerm("repair:read")`，维修师调用为 403 / 40305 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:47-65,182-188`；`backend/main.go:494` | 维修师既看不到服务单 Tab，也无法走商户服务单端点 |
| F4 | 后端已提供面向维修师的任务列表 `GET /api/repair-services`（`scope=mine` 按 `technician_id` 匹配当前本地用户；`isRepairStaffRole` 允许 `STAFF`，`repairServiceTenantScope` 覆盖商户 org）；#3613 R1 已锁定商户级技师可命中 `scope=mine` 且可报价 | `backend/main.go:709`；`backend/handlers/repair_service.go:1996-2075`；`docs/evidence/3613/plan.md` R1 | 后端服务单读取能力已存在，缺口只在 PC 前端入口/视图与通知跳转 |
| F5 | 服务单详情端点 `GET /api/user/repair-services/:id` 对员工放行（`isRepairStaffRole(role)` 且 `repairServiceStaffAllowed` 按商户范围）；PC 现有详情弹窗已消费该端点，且支持「维修编码/状态/时间线/费用/评价」等展示 | `backend/main.go:856`；`backend/handlers/repair_service.go:648-745`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:190-196,250-355` | 可复用现有详情 Modal 作为技师查看指派服务单的详情 |
| F6 | `NotificationCenter.jsx` 的 `ACTION_ROUTES` 只有 `invite_manage: '/staff/invites'`；`repair_svc_quote` / `repair_svc_receive` / `repair_svc_review` / `repair_svc_adjust` / `repair_svc_declined` / `repair_svc_reassign` 以及 `ref_type=repair_service` 均未命中，`handleClickItem` 只标已读不导航 | `frontend-pc/src/components/NotificationCenter.jsx:9-11,74-90,119-122`；`docs/cases/repair-service.md:200-211`；`backend/handlers/repair_service.go:562,1020-1025,1105,1218,1267,1547-1560` | 点击消息无响应（本单 Bug 2） |
| F7 | 维修服务单通知 `ref_id` 为 `repair_requests.id`；移动端已按 action 跳工作台/详情，PC 端无对应直达；PC 端也无 `order_id` 深链处理 | `frontend-mobile/src/pages/MessageDetail.jsx:184-205,389-421`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx` 无 `useSearchParams` | 需要 PC 侧解析通知动作并落到服务单列表 + 目标单详情 |
| F8 | `checkPermission` 只支持 `sysPermBits` / `cusPermCodes` / `businessRoles`，无 JWT 功能角色（`user_info.roles` = `fn_roles`）判据；商户级技师关系角色为 `STAFF`（`GetBusinessRole` 返回 `site_member`），不能靠 `businessRole === 'repair_technician'` 识别 | `frontend-pc/src/config/menuPermissions.js:50-85`；`backend/middleware/iam.go:624-677`；`docs/ops/technician-identity.md` | 菜单/路由必须按 `fn_roles` 识别维修师 |
| F9 | PC 无 vitest/jsdom 组件运行器；仓内 PC UI 证据惯例为 esbuild 打包真实组件 + headless Chromium（`scripts/verify-3623-ui.mjs` / `scripts/verify-3492-ui.mjs`），纯逻辑用 `node --test` | `frontend-pc/package.json`；`scripts/verify-3623-ui.mjs`；`scripts/verify-3623.sh` R6/R7 | UI 行必须走真实 DOM 渲染；R4 用纯函数 + 源码接线断言 |
| F10 | 当前 `site_member`（仅 `instrument:read`）也能看到 `/repair/requests` 菜单并进入默认 WarrantyList → 403 空表；#2129 文档附录要求网点员工隐藏服务单 Tab，但未收口菜单/路由 | `frontend-pc/src/App.jsx:429,775`；`docs/spec/ui/ui.md` 附录 A 维修管理行 | 同族「菜单可见但必 403」路径，本单同一判据一并收口 |

## 1. 实现设计

### 1.1 单一权限/能力判据（`repairAccess.js` + `menuPermissions.js`）

- `frontend-pc/src/config/menuPermissions.js`：
  - `checkPermission` 增补可选 `functionalRoles: string[]`（OR 语义，与既有 `businessRoles` 同样「命中即放行」）：读取 `userInfo.roles`（`App.jsx` 缓存 JWT `fn_roles`；若缺失回退 `userInfo.fn_roles`），任一角色码命中即返回 true；仅写 `functionalRoles` 且未命中时仍 fail-closed（不得因新增字段放行所有人）；既有 `sysPermBits` / `cusPermCodes` / `businessRoles` / `requireAll` 语义不变。
  - 导出唯一常量 `REPAIR_LIST_PERMISSION = { cusPermCodes: ['repair:read', 'instrument:price_config'], functionalRoles: ['repair_technician'] }`（`repair_technician` 字符串从 `utils/businessRole.js` 导出的 `REPAIR_TECHNICIAN_ROLE` 引用，禁止两处各写一份字面量）。
- `frontend-pc/src/utils/businessRole.js`：导出 `REPAIR_TECHNICIAN_ROLE = 'repair_technician'`（既有 `BUSINESS_ROLES` 不变）。
- 新增 `frontend-pc/src/utils/repairAccess.js`（纯函数、无 React/DOM 依赖，供 `node --test` 直测）：
  - `getUserRoleCodes(userInfo)`：合并 `userInfo.roles`（数组，大小写/空白归一）与 `userInfo.role`（单值；兼容历史 relation role 形态），去重返回。
  - `hasRepairTechnicianRole(userInfo)`：角色码集合包含 `repair_technician`。
  - `canReadMerchantRepairServices(sysPerm, cusPerm, mapping, userInfo)`：保留既有 `#2129` 口径——系统级角色（`isSystemLevelRole`）为 true，否则 `checkPermission({ cusPermCodes: ['repair:read'] }, ...)`。
  - `isWarrantyRepairViewer(userInfo)`：`String(userInfo.role || '').trim().toLowerCase() === 'owner'`（与后端 `RequireRole("OWNER")` 对偶；商户管理员 JWT `role=OWNER` 或网点级 OWNER 均可见，ADMIN/STAFF 不显示维修工单 Tab，避免 403 默认页）。
  - `resolveRepairListAccess({ userInfo, sysPerm, cusPerm, mapping })`：返回 `{ tabs, serviceMode, defaultTab }`：
    - `tabs` 顺序固定：`warranty`（仅 `isWarrantyRepairViewer`）、`service`（`canReadMerchantRepairServices` 为 admin 模式；否则 `hasRepairTechnicianRole` 为 mine 模式）；其他（如 `site_member`、无能力）返回 `{ tabs: [], serviceMode: null, defaultTab: '' }`。
    - `serviceMode`：`'admin'`（`GET /api/admin/repair-services`）或 `'mine'`（`GET /api/repair-services?scope=mine`）或 `null`。
    - `defaultTab`：有 `warranty` 时为 `warranty`，否则为 `service`，否则 `''`。
  - `sumRepairServiceQuoteCents(row)`：`quote_total_cents` 存在直接用；否则 `quote_repair_cents + quote_material_cents + quote_logistics_cents`（缺省按 0，输出整数分；技师 `scope=mine` 裸行展示合计用）。
  - `resolveRepairActiveTab(tabs, defaultTab, searchParams)`：`tab` 合法优先；存在 `order_id` 且 `service` 可用时落 `service`；否则 `defaultTab`（供深链逻辑测试）。

### 1.2 PC `/repair/requests` 页面（`MerchantRepairList.jsx`）

- 菜单/路由权限：`frontend-pc/src/App.jsx` 的 `/repair/requests` 菜单项与 `ProtectedRoute` 统一改为 `REPAIR_LIST_PERMISSION`（禁止在 App.jsx 另写一份权限对象）；`site_member` 等无能力账号菜单隐藏且直输 URL 显示「权限不足」；`repair_technician`（`fn_roles`）与 `repair:read` / `instrument:price_config` 持有者可见。App.jsx 从 `menuPermissions` 增加导入 `REPAIR_LIST_PERMISSION`。
- `MerchantRepairList` 读取 `localStorage` 的 `user_info`、`user_sys_perm`、`user_cus_perm`、`permission_mapping`，调用 `resolveRepairListAccess` 得到 `tabs/serviceMode/defaultTab`；`items` 仅由 `tabs` 生成：
  - `warranty` → 既有 `WarrantyList`（仅 owner 渲染；`order_id` 深链不默认请求该接口）；
  - `service` → `ServiceList mode={serviceMode}`。
  - 无可用 Tab 时渲染 `<Alert type="warning" showIcon message="当前账号暂无维修列表查看权限" />`（不静默空表）。
- 使用 `useSearchParams` 读取 `tab` 与 `order_id`；受控 `Tabs activeKey` + `onChange`；初始/查询变化时用 `resolveRepairActiveTab` 选 Tab；`order_id` 非空时自动打开服务单详情（即使列表未加载/该单不在当前页）：将 `activeOrderId={orderId}` 传给 `ServiceList`，`useEffect([activeOrderId])` 调 `openDetail(activeOrderId)`；「维修工单」Tab 不消费 `order_id`。
- `WarrantyList`：`useEffect` 中设 loading；`r.code === 20000` 才 setList/total；非 20000 调 `resolveErrorMessage(r, '加载维修工单失败')` 写入 `loadError`；`.catch(e)` 用 `userFacingErrorMessage(e, '加载维修工单失败')`；`.finally` 结束 loading；渲染 `loadError ? <Alert type="error" showIcon message={loadError} /> : loading ? <Spin /> : <Table .../>`。非 20000/403/网络错误绝不静默为空表。
- `ServiceList({ mode = 'admin', activeOrderId = '' })`：
  - 数据源：`admin` 模式保持 `GET /api/admin/repair-services`（`start/end` 默认近 30 天 + `status` + 分页）；`mine` 模式改为 `GET /api/repair-services`（`scope=mine` + `status` 可选，不传 `start/end`，展示所有指派给当前维修师的服务单；列表上限沿用后端 200、前端表格分页）。
  - 行归一：`mine` 模式列「维修编码/状态/描述/顾客(`user_name`)/报价合计(`sumRepairServiceQuoteCents`)/创建时间/更新时间/操作(详情)」；`admin` 模式沿用既有列。`status`/`created_at`/`updated_at`/`repair_code` 缺失显示 `-`。
  - 错误：同 `WarrantyList`，非 20000 与抛错均写入 `loadError` 并显示 `<Alert type="error" showIcon message={loadError} />`；`openDetail` 失败用 `message.error` 提示且不保留脏 detail。
  - 详情 Modal 沿用现有结构与 `GET /api/user/repair-services/:id`；`mode='mine'` 时详情字段展示不变（维修编码/状态/描述/报价/时间线/评价等）；不新增 PC 报价/加价/完成按钮（本单只读查看，报价等动作仍在移动端工作台，#3613 已覆盖）。
  - 复用现有 `date`/`money` utils；不删除任何既有展示字段/转派（`isSiteAdmin`）行为（转派仅 admin 模式 `pending_quote` 行保留）。

### 1.3 PC 消息中心动作路由（`notificationRoute.js` + `NotificationCenter.jsx`）

- 新增 `frontend-pc/src/utils/notificationRoute.js`（纯函数，`node --test` 可测）：
  - `parseActionData(raw)`（字符串 JSON 安全解析，失败返回 null）。
  - `REPAIR_SERVICE_ACTIONS = ['repair_svc_quote','repair_svc_receive','repair_svc_review','repair_svc_adjust','repair_svc_declined','repair_svc_reassign']`（与后端 `repair_service.go` 实际 action_type 及 `docs/cases/repair-service.md` RS-14 对齐）。
  - `resolveNotificationRoute(item)`：
    - `invite_manage` → `/staff/invites`（既有不变）；
    - `action_type` 命中 `REPAIR_SERVICE_ACTIONS` 或 `ref_type === 'repair_service'`（覆盖 `info` 的顾客已寄出/商户管理员通知）→ `repair_id = item.ref_id || parseActionData(item.action_data)?.repair_id || ''`；目标 `/repair/requests?tab=service` 且 `repair_id` 非空追加 `&order_id=<encodeURIComponent(repair_id)>`（缺失 id 仍跳服务单列表，禁止无响应）；
    - 其余（含 `staff_invite`）返回 `null`（既有移动端提示保持不变）。
- `NotificationCenter.jsx`：删除局部 `ACTION_ROUTES` / `parseActionData`，`handleClickItem` 与 `renderItem` 统一调用 `resolveNotificationRoute(item)`；点击仍先 `POST /api/notifications/:id/read` 标记已读，再 `setOpen(false); navigate(route)`；列表项「· 去处理」提示基于解析后的动态 route（含维修服务动作）。

### 1.4 角色 × 状态流程沙盘（前端可达性，先于代码实现）

| 角色 | 进入 `/repair/requests` 的 Tab | 数据源 | 能看到/能做什么 | 负例（应无） |
|------|-------------------------------|--------|------------------|--------------|
| 纯维修师（`fn_roles=[repair_technician]`、`repair:read` 无、`role=STAFF`） | 默认「服务单」（mine）；无「维修工单」Tab | `GET /api/repair-services?scope=mine`；详情 `GET /api/user/repair-services/:id` | 仅自己 `technician_id` 指派的服务单（如 `4A4100`），可开详情；空列表/接口错误显式提示 | 不显示「维修工单」Tab；不请求 `/api/merchant/repair-requests` 与 `/api/admin/repair-services`；不静默空表 |
| `site_member`（仅 `instrument:read`） | 无 Tab；菜单隐藏；直输显示权限不足 | 无 | — | 菜单不可见、不出现空表/403 页面 |
| `site_admin` / `merchant_staff`（`repair:read`） | 仅「服务单」（admin） | `GET /api/admin/repair-services` | 本商户服务单、转派（site_admin）等既有能力 | 不默认请求 `/api/merchant/repair-requests` |
| 商户管理员（`role=OWNER`、`repair:read`） | 「维修工单」+「服务单」，默认「维修工单」；`?tab=service` 或 `order_id` 切服务单 | 对应两个端点 | 既有商户全部能力；消息深链直达服务单详情 | 非 20000 不静默空表；缺 `order_id` 不报错 |
| 消息点击（维修师/管理员） | `/repair/requests?tab=service&order_id=<ref_id>` | 自动打开对应详情 Modal | 已读 + 跳转；`order_id` 直开详情 | 不得仅标已读无导航；缺 `ref_id` 也不得无响应 |

### 1.5 文档（`[Core Update Required]`）

先按 `## Core Update` 修订 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/repair-service.md`，再改代码与测试。

### 1.6 测试与证据设计

- 新增 `frontend-pc/tests/repairAccess-3656.test.mjs`（`node --test`，无 DOM）：
  - `checkPermission` 的 `functionalRoles` 正/负例（roles 命中 → true；仅有 functionalRoles 且未命中 → false；含 `requireAll` 的记录不因 functionalRoles 误放行；既有 `businessRoles` / `sysPermBits` / `cusPermCodes` 用例保持）。
  - `resolveRepairListAccess` 矩阵：纯维修师 → tabs `['service']`、serviceMode `mine`、default `service`；site_member（仅 instrument:read）→ tabs `[]`；merchant_staff/site_admin（repair:read）→ tabs `['service']`、admin；merchant_admin（role owner + repair:read）→ tabs `['warranty','service']`、default `warranty`；维修师兼 merchant_staff（roles 含 repair_technician 且 repair:read）→ admin 模式；role=ADMIN 的 merchant_admin → 仅 service（不误显 warranty）；`resolveRepairActiveTab` 的 `tab=service` / `order_id` / 非法 tab 回退；`sumRepairServiceQuoteCents` 空/全 0/三值合计；`hasRepairTechnicianRole` 大小写/数组/缺省。
  - 源码接线断言（`fs.readFileSync`）：`App.jsx` 菜单与路由均使用 `REPAIR_LIST_PERMISSION`；`menuPermissions.js` 导出该常量且引用 `REPAIR_TECHNICIAN_ROLE`；`MerchantRepairList.jsx` 引用 `resolveRepairListAccess` / `useSearchParams` / `/repair-services` 与 `scope=mine`；`NotificationCenter.jsx` 引用 `resolveNotificationRoute` 且无旧 `ACTION_ROUTES` 残留。
  - 打印合同 token：`T3656_PERM_FUNCTIONAL_ROLE=1`、`T3656_REPAIR_MENU_TECH_VISIBLE=1`、`T3656_REPAIR_MENU_SITE_MEMBER_HIDDEN=1`、`T3656_ACCESS_TECH_MINE=1`、`T3656_ACCESS_ADMIN_SERVICE=1`、`T3656_ACCESS_MERCHANT_ADMIN_BOTH=1`、`T3656_ACCESS_SITE_ADMIN_SERVICE_ONLY=1`。
- 新增 `frontend-pc/tests/notificationRoute-3656.test.mjs`（`node --test`）：
  - `repair_svc_quote` + `ref_id` → `/repair/requests?tab=service&order_id=<id>`；`action_data` JSON 含 `repair_id` 回退；6 个 `repair_svc_*` action 与 `ref_type=repair_service`/`info` 均命中；缺 `ref_id`/`action_data` 缺失 → `/repair/requests?tab=service`；`invite_manage` → `/staff/invites`；`staff_invite`/未知/null → null；XSS 字符正确 encode。
  - 打印：`T3656_NOTIF_ROUTE_REPAIR=1`、`T3656_NOTIF_ROUTE_MISSING_ID=1`、`T3656_NOTIF_ROUTE_INVITE=1`、`T3656_NOTIF_ROUTE_UNKNOWN=1`。
- 新增 `scripts/verify-3656-ui.mjs`（esbuild 打包真实 `MerchantRepairList` / `NotificationCenter` + headless Chromium，沿用 `scripts/verify-3623-ui.mjs` 的 `findChrome`、mock fetch、`MemoryRouter`、`publish`；Chromium 缺失 exit 2 判 FAIL 不得 SKIP）：
  - `tech`：localStorage 纯维修师（`roles:['repair_technician']`、`businessRole:'site_member'`、`role:'staff'`、cus_perm 仅 instrument:read 位）；mock `/repair-services` 返回 `4A4100` 待报价单、`/user/repair-services/<id>` 返回详情、`/merchant/repair-requests` 与 `/admin/repair-services` 记录调用次数；渲染 `/repair/requests`，断言仅有「服务单」Tab、默认服务单、列表含 `4A4100`、两受限端点调用 0、点「详情」打开 Modal 含维修编码与描述；再用 `?tab=service&order_id=<id>` 直入断言自动打开详情；再 mock `/repair-services` 403/40305 → 断言页面出现显式错误文案且非「暂无数据」空表。输出 `UI3656_TECH_SERVICE_TAB=1`、`UI3656_TECH_NO_WARRANTY_TAB=1`、`UI3656_TECH_DEFAULT_SERVICE=1`、`UI3656_TECH_ORDER_VISIBLE=1`、`UI3656_TECH_NO_WARRANTY_CALL=1`、`UI3656_TECH_NO_ADMIN_CALL=1`、`UI3656_TECH_DETAIL_OPENS=1`、`UI3656_TECH_QUERY_ORDER_OPENS=1`、`UI3656_TECH_ERROR_VISIBLE=1`。
  - `roles`：分别渲染 merchant_admin（role=owner、repair:read+price_config）、site_admin（role=admin、repair:read）、merchant_staff（role=staff、repair:read）；断言 merchant_admin Tabs 含「维修工单」「服务单」且默认「维修工单」请求 `/merchant/repair-requests`、点击「服务单」后请求 `/admin/repair-services` 并显示行；site_admin/merchant_staff 仅「服务单」且不请求 `/merchant/repair-requests`；另 merchant_admin 场景 mock `/merchant/repair-requests` 返回 403/40300 → 断言页面显示显式错误（`ERROR_CODE_MAP[40300]`）而非静默空表。输出 `UI3656_ADMIN_WARRANTY_TAB=1`、`UI3656_ADMIN_SERVICE_TAB=1`、`UI3656_ADMIN_WARRANTY_DEFAULT=1`、`UI3656_ADMIN_SERVICE_LOADS=1`、`UI3656_ADMIN_WARRANTY_ERROR_VISIBLE=1`、`UI3656_SITEADMIN_SERVICE_ONLY=1`、`UI3656_MERCHANTSTAFF_SERVICE_ONLY=1`。
  - `notif`：渲染 `NotificationCenter` + `MemoryRouter` + location probe；mock `/notifications` 返回 `repair_svc_quote`（ref_id=`6016c22e-97e5-4e29-86ef-0ab32c84ac0e`）、缺 ref_id 的 `repair_svc_quote`、`invite_manage` 三条（分场景页面）；点击铃铛开列表后点击首项，断言 `POST /api/notifications/:id/read`（n1）发生且 location 到 `/repair/requests` 带 `tab=service` 与 `order_id=6016...`；缺 id 场景到 `/repair/requests?tab=service`；invite 场景到 `/staff/invites`。输出 `UI3656_NOTIF_NAVIGATE=1`、`UI3656_NOTIF_ORDER_QUERY=1`、`UI3656_NOTIF_READ_POST=1`、`UI3656_NOTIF_MISSING_ID_BASE=1`、`UI3656_NOTIF_INVITE_STILL=1`。
- 新增 `scripts/verify-3656.sh`（source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3656`，末行 `verify_lib_finish 3656`；重命令经 `scripts/heavy-run.sh --scope host`；产物只写 `docs/evidence/3656/R*.txt`）：
  - `r1`：`node scripts/verify-3656-ui.mjs tech` → `docs/evidence/3656/R1-tech-repair-list-ui.txt`（tokens `UI3656_TECH_*` + `R1_UI_EXIT=0`）。
  - `r2`：`node scripts/verify-3656-ui.mjs roles` → `docs/evidence/3656/R2-role-tabs-ui.txt`（tokens `UI3656_ADMIN_*` / `UI3656_SITEADMIN_SERVICE_ONLY` / `UI3656_MERCHANTSTAFF_SERVICE_ONLY` + `R2_UI_EXIT=0`）。
  - `r3`：`node scripts/verify-3656-ui.mjs notif` → `docs/evidence/3656/R3-notification-route-ui.txt`（tokens `UI3656_NOTIF_*` + `R3_UI_EXIT=0`）。
  - `r4`：`cd frontend-pc && node --test tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs` + 既有 `src/config/menuPermissions.test.js` → `docs/evidence/3656/R4-node-tests.txt`（提取 node test stdout 的 `T3656_*` + `R4_NODE_TEST_EXIT=0`）。
  - `r5`：PC ESLint（变更文件：`src/config/menuPermissions.js`、`src/App.jsx`、`src/pages/admin/repair/MerchantRepairList.jsx`、`src/components/NotificationCenter.jsx`、`src/utils/repairAccess.js`、`src/utils/notificationRoute.js`，no-undef=0）+ 既有 `src/config/menuPermissions.test.js` + `src/utils/businessRole.test.js` `node --test` + fresh `npm run build` → `docs/evidence/3656/R5-pc-lint-build.txt`（`T3656_PC_ESLINT_EXIT=0`、`T3656_PC_ESLINT_UNDEF=0`、`T3656_PC_EXISTING_TESTS_EXIT=0`、`T3656_PC_BUILD_EXIT=0`）。
  - `r6`：文档静态断言（`grep -F`）→ `docs/evidence/3656/R6-docs-sync.txt`（`T3656_DOC_UI=1`、`T3656_DOC_API=1`、`T3656_DOC_CASES=1`、`R6_CMD_EXIT=0`）。
- `/work` 在同分支 fix commit 之后生成 `docs/evidence/3656/evidence.json` 与 `docs/evidence/3656/pre-ready-3656.json`（`plan-source.sh --issue 3656` 四源一致）。

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.29（维修管理「服务单」Tab） | 仅写「服务单 Tab 仅 `repair:read` 可见、网点员工隐藏、数据源 `/api/admin/repair-services`」；无维修师/维修工单 Tab 能力分流、无错误提示与深链 | 改写为「维修工单 / 服务单」双 Tab 能力表：菜单/路由统一 `REPAIR_LIST_PERMISSION`（`repair:read` 或 `instrument:price_config` 或 `functionalRoles: repair_technician`）；「维修工单」仅 JWT `OWNER` 可见（`GET /api/merchant/repair-requests`），非 20000 显示显式错误不得静默空表；「服务单」`repair:read` 持有者走 `GET /api/admin/repair-services`，纯维修师走 `GET /api/repair-services?scope=mine`；详情统一 `GET /api/user/repair-services/:id`；默认激活首个可用 Tab（无维修工单权限时不请求该端点）；支持 `/repair/requests?tab=service&order_id=<id>` 自动切 Tab 并打开详情 | 页面权限/入口行为是本单核心；旧文只覆盖 `repair:read` 管理员路径，与维修师/深链/错误态目标口径冲突 |
| `docs/spec/ui/ui.md` §3.28.5（PC 消息中心）+ 附录 A 维修管理行 | §3.28.5 只写 `invite_manage → /staff/invites`；附录 A 只写「服务单 Tab `repair:read`」 | §3.28.5 增补维修服务动作直达规则（6 个 `repair_svc_*` action 与 `ref_type=repair_service` 均跳 `/repair/requests?tab=service&order_id=<ref_id>`；`ref_id` 缺失回退列表 `tab=service`；先标已读）；附录 A 行改为 `REPAIR_LIST_PERMISSION` 口径与 Tab 分流说明（`site_member` 隐藏） | 消息点击无响应与菜单可见但 403 均需在 UI 契约中收口 |
| `docs/spec/api/api.md` §7.15.2b / §7.15.2c | §7.15.2b 写 `scope=mine` 为技师任务列表但未写 PC 消费方；§7.15.2c 仅写商户服务单列表门控 `repair:read` | §7.15.2b 增补「PC 技师列表（#3656）：PC `/repair/requests` 服务单 Tab 对无 `repair:read` 的维修师使用 `GET /api/repair-services?scope=mine`」；§7.15.2c 增补「维修师不调用 `/api/admin/repair-services`（403/40305），改用 7.15.2b」 | API 契约需与 PC 实际消费入口对齐，避免后续审计按旧口径把维修师 403 当正确 |
| `docs/cases/repair-service.md` RS-14 通知表与「角色矩阵」 | RS-14 只写移动端按钮跳转；角色矩阵只写维修师 weapp 工作台 | RS-14 补「PC 消息中心点击 `repair_svc_*` / `ref_type=repair_service` 跳 `/repair/requests?tab=service&order_id=<ref_id>`」；角色矩阵新增「维修师（PC 服务单 Tab，#3656）：只读查看指派给本人的服务单（`GET /api/repair-services?scope=mine`）与详情，报价/加价/完成仍在移动端工作台」 | 用例文档同步新行为，供测试与验收按目标口径执行 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 PC 维修师服务单列表：默认服务单 Tab、仅显示指派的 `4A4100`、可开详情、深链直开、错误显式提示，不请求商户/管理员端点 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/utils/repairAccess.js`、`scripts/verify-3656-ui.mjs` | `/repair/requests` 与 `/repair/requests?tab=service&order_id=6016c22e-97e5-4e29-86ef-0ab32c84ac0e`；`GET /api/repair-services?scope=mine`；`GET /api/user/repair-services/:id` | 纯维修师（`fn_roles=[repair_technician]`、`repair:read` 无、`role=STAFF`）登录；mock `4A4100` 待报价单；另 mock 403/40305 | PC（headless Chromium DOM） | 页面仅有「服务单」Tab 且默认选中；表格可见 `4A4100`；点「详情」打开 Modal 含维修编码/描述；`order_id` 直入自动打开详情；403 显示显式错误文案而非「暂无数据」；对 `/api/merchant/repair-requests` 与 `/api/admin/repair-services` 请求次数为 0 | `bash scripts/verify-3656.sh r1` → `docs/evidence/3656/R1-tech-repair-list-ui.txt` |
| R2 PC 角色 Tab 分流与错误显式化（商户管理员双 Tab/默认维修工单；site_admin 与 merchant_staff 仅服务单；warranty 403 显式错误） | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3656-ui.mjs` | `/repair/requests`；`GET /api/merchant/repair-requests`；`GET /api/admin/repair-services` | merchant_admin（`role=owner`、`repair:read`+`instrument:price_config`）；site_admin / merchant_staff（`repair:read`）；merchant_admin 遇 `/merchant/repair-requests` 403/40300 | PC（headless Chromium DOM） | merchant_admin Tabs 含「维修工单」「服务单」且默认维修工单、点击服务单后加载管理员端点并显示行；site_admin/merchant_staff 仅「服务单」且不请求 `/api/merchant/repair-requests`；warranty 403 显示 `暂无权限执行此操作` 显式 Alert，非空表 | `bash scripts/verify-3656.sh r2` → `docs/evidence/3656/R2-role-tabs-ui.txt` |
| R3 PC 消息中心维修服务通知点击直达对应服务单（含缺 `ref_id` 回退与既有 invite 保留） | `frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/utils/notificationRoute.js`、`scripts/verify-3656-ui.mjs` | 顶栏消息中心；`GET /api/notifications`；`POST /api/notifications/:id/read`；路由 `/repair/requests?tab=service&order_id=<ref_id>` | `repair_svc_quote`（`ref_id=6016c22e-...`）；`repair_svc_quote` 缺 `ref_id`；`invite_manage` | PC（headless Chromium DOM） | 点击维修消息先 POST 已读，再跳转 `/repair/requests` 且 query 含 `tab=service` 与 `order_id=6016...`；缺 id 跳 `/repair/requests?tab=service`；`invite_manage` 仍跳 `/staff/invites`；全程无 JS 异常 | `bash scripts/verify-3656.sh r3` → `docs/evidence/3656/R3-notification-route-ui.txt` |
| R4 权限/能力/通知纯函数与源码接线（`functionalRoles` 判据、四角色访问矩阵、通知路由全分支、App/消息组件接线；Node 测试，不依赖 DOM 渲染） | `frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/utils/notificationRoute.js`、`frontend-pc/src/App.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/tests/repairAccess-3656.test.mjs`、`frontend-pc/tests/notificationRoute-3656.test.mjs` | `bash scripts/verify-3656.sh r4`（`node --test` 三个文件） | 纯函数矩阵与源码接线断言；含负例：site_member 无 Tab、仅 functionalRoles 未命中拒绝、缺 ref_id 回退、未知 action null | PC（Node 测试） | 全部断言 PASS 且输出合同 `T3656_*` 全为 1；`checkPermission` 既有 `businessRoles`/`sysPermBits`/`cusPermCodes` 用例不回归；`R4_NODE_TEST_EXIT=0` | `bash scripts/verify-3656.sh r4` → `docs/evidence/3656/R4-node-tests.txt` |
| R5 PC ESLint（no-undef=0）、既有 node 测试与 fresh 生产构建通过 | `frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/App.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/src/components/NotificationCenter.jsx`、`frontend-pc/src/utils/repairAccess.js`、`frontend-pc/src/utils/notificationRoute.js` | `bash scripts/verify-3656.sh r5`（heavy-run host 锁：ESLint + node --test + `npm run build`） | fix commit 后干净工作树；Node 可用；frontend-pc 依赖已装 | PC 前端构建 | ESLint exit 0 且 no-undef 0；既有 `src/config/menuPermissions.test.js` 与 `src/utils/businessRole.test.js` exit 0；`npm run build` exit 0 | `bash scripts/verify-3656.sh r5` → `docs/evidence/3656/R5-pc-lint-build.txt` |
| R6 核心/接口/用例文档同步（UI 权限与深链、API 消费方、RS-14 通知与角色矩阵） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/repair-service.md` | `bash scripts/verify-3656.sh r6`（`grep -F` 静态断言） | 修后树三篇文档真身 | docs（Markdown 静态断言） | ui.md 含 `REPAIR_LIST_PERMISSION`、`scope=mine`、`tab=service&order_id=`、不得静默显示空表等口径；api.md 含「PC 技师列表（#3656）」、`403/40305`、`scope=mine`；cases 含 PC 消息中心直达与维修师 PC 只读查看说明 | `bash scripts/verify-3656.sh r6` → `docs/evidence/3656/R6-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | esbuild 打包真实 `MerchantRepairList` + headless Chromium 真实 DOM 渲染/点击/深链/错误态（mock fetch，断言调用 URL） |
| R2 | render | 同套 harness 渲染 merchant_admin/site_admin/merchant_staff 与 warranty 403 错误态 |
| R3 | render | 同套 harness 渲染 `NotificationCenter` + `MemoryRouter` 真实点击跳转与已读 POST |
| R4 | command | `node --test` 纯函数表驱动 + 源码接线断言（含负例） |
| R5 | command | PC ESLint + 既有 node tests + fresh `npm run build`（heavy） |
| R6 | static | 三篇文档关键规则 `grep -F` 静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PC headless Chromium：localStorage `token` 测试 JWT、`user_info` `{roles:['repair_technician'], businessRole:'site_member', role:'staff'}`、`user_sys_perm='0'`、`user_cus_perm` 仅 `instrument:read` 位、`permission_mapping`（instrument:read/repair:read/instrument:price_config/instrument:maintain）；mock `/repair-services?scope=mine` 返回 `{list:[{id:'6016c22e-97e5-4e29-86ef-0ab32c84ac0e', repair_code:'4A4100', status:'pending_quote', description:'琴键不起', user_name:'顾客甲', created_at:'2026-12-19T01:00:00Z', updated_at:'2026-12-19T01:05:00Z'}], total:1}`；mock `/user/repair-services/<id>` 返回详情 `{repair:{repair_code:'4A4100',status:'pending_quote',description:'琴键不起'}, logistics_fees:[], timeline:[], payments:{made_cents:0,pending_shortfall_cents:0,refund_cents:0}}`；mock `/merchant/repair-requests` 与 `/admin/repair-services` 记录调用并返回 403；另页面 `?tab=service&order_id=<id>`；另场景 `/repair-services` 返回 403 `{code:40305,message:'当前账号无权执行此操作'}` | `bash scripts/verify-3656.sh r1`（`node scripts/verify-3656-ui.mjs tech` 经 heavy-run） | `docs/evidence/3656/R1-tech-repair-list-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_TECH_SERVICE_TAB=1` `UI3656_TECH_NO_WARRANTY_TAB=1` `UI3656_TECH_DEFAULT_SERVICE=1` `UI3656_TECH_ORDER_VISIBLE=1` `UI3656_TECH_NO_WARRANTY_CALL=1` `UI3656_TECH_NO_ADMIN_CALL=1` `UI3656_TECH_DETAIL_OPENS=1` `UI3656_TECH_QUERY_ORDER_OPENS=1` `UI3656_TECH_ERROR_VISIBLE=1` `R1_UI_EXIT=0`；derived：DOM Tabs 仅含「服务单」；表格行文本含 `4A4100`；Modal 含 `4A4100` 与「琴键不起」；受限端点调用次数 0；403 页面文本含「当前账号无权执行此操作」且非空表 | 维修师仍显示「维修工单」Tab → NO_WARRANTY_TAB 0；默认 Tab 非服务单 → DEFAULT_SERVICE 0；表格不含 4A4100 → ORDER_VISIBLE 0；请求 `/api/merchant/repair-requests` 或 `/api/admin/repair-services` 次数 >0 → NO_*_CALL 0；点详情不弹 Modal 或 `order_id` 直入不弹 → DETAIL/QUERY_ORDER_OPENS 0；403 仍显示「暂无数据」/无错误 Alert → ERROR_VISIBLE 0；Chromium 缺失/JS 异常/exit 非 0 → FAIL |
| R2 | PC headless Chromium：分别置 localStorage（a）merchant_admin：`user_info {role:'owner', businessRole:'merchant_admin', roles:[]}`、cus_perm 含 repair:read 与 instrument:price_config；（b）site_admin：`{role:'admin', businessRole:'site_admin'}` cus_perm 含 repair:read；（c）merchant_staff：`{role:'staff', businessRole:'merchant_staff'}` cus_perm 含 repair:read；mock `/merchant/repair-requests` 返回 1 条工单 `W001`、`/admin/repair-services` 返回 1 条服务单 `S001`；另 merchant_admin 场景 mock `/merchant/repair-requests` 返回 403 `{code:40300,message:'insufficient permissions'}` | `bash scripts/verify-3656.sh r2`（`node scripts/verify-3656-ui.mjs roles` 经 heavy-run） | `docs/evidence/3656/R2-role-tabs-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_ADMIN_WARRANTY_TAB=1` `UI3656_ADMIN_SERVICE_TAB=1` `UI3656_ADMIN_WARRANTY_DEFAULT=1` `UI3656_ADMIN_SERVICE_LOADS=1` `UI3656_ADMIN_WARRANTY_ERROR_VISIBLE=1` `UI3656_SITEADMIN_SERVICE_ONLY=1` `UI3656_MERCHANTSTAFF_SERVICE_ONLY=1` `R2_UI_EXIT=0`；derived：merchant_admin 默认请求 `/merchant/repair-requests` 且显示 `W001`，切服务单后请求 `/admin/repair-services` 且显示 `S001`；site_admin/merchant_staff 仅「服务单」且 `/merchant/repair-requests` 调用 0；warranty 403 页面文本含「暂无权限执行此操作」 | merchant_admin 缺任一 Tab 或默认非维修工单 → 对应 0；切服务单未请求 `/api/admin/repair-services` 或未显示 S001 → SERVICE_LOADS 0；site_admin/merchant_staff 出现「维修工单」或请求 warranty 端点 → *_SERVICE_ONLY 0；403 未显示显式错误 → WARRANTY_ERROR_VISIBLE 0；exit 非 0/JS 异常 → FAIL |
| R3 | PC headless Chromium：渲染 `NotificationCenter` + `MemoryRouter`（location probe 元素显示 `pathname+search`）；localStorage 测试 token；mock `/notifications` 按场景返回（a）`[{id:'n1', title:'有新维修单待报价', content:'...4A4100...', ref_id:'6016c22e-97e5-4e29-86ef-0ab32c84ac0e', ref_type:'repair_service', action_type:'repair_svc_quote', status:'unread'}]`；（b）同 action 但 `ref_id:''`；（c）`invite_manage`；mock `/notifications/n1/read` 返回 200；记录 fetch 调用 | `bash scripts/verify-3656.sh r3`（`node scripts/verify-3656-ui.mjs notif` 经 heavy-run） | `docs/evidence/3656/R3-notification-route-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`UI3656_NOTIF_NAVIGATE=1` `UI3656_NOTIF_ORDER_QUERY=1` `UI3656_NOTIF_READ_POST=1` `UI3656_NOTIF_MISSING_ID_BASE=1` `UI3656_NOTIF_INVITE_STILL=1` `R3_UI_EXIT=0`；derived：点击铃铛出现列表项，点首项后 location path='/repair/requests' 且 search 含 `tab=service` 与 `order_id=6016c22e-97e5-4e29-86ef-0ab32c84ac0e`；`/api/notifications/n1/read` POST 恰 1 次；场景 b location search 为 `tab=service` 且无 order_id；场景 c path='/staff/invites' | 点消息仅标已读无导航或未 POST → NOTIF_NAVIGATE/READ_POST 0；location 缺 order_id 或值错 → ORDER_QUERY 0；缺 ref_id 不跳服务单列表 → MISSING_ID_BASE 0；invite_manage 不再跳 `/staff/invites` → INVITE_STILL 0；JS 异常/exit 非 0 → FAIL |
| R4 | 源码真身 + 纯函数输入：`checkPermission` 各种 permission 对象（含 functionalRoles 命中/未命中/requireAll 组合）；`resolveRepairListAccess` 四角色输入；`resolveNotificationRoute` 6 个 repair action + info/ref_type 组合 + 缺 ref_id + invite_manage + unknown；源码文件读取断言 `App.jsx`/`menuPermissions.js`/`MerchantRepairList.jsx`/`NotificationCenter.jsx` | `bash scripts/verify-3656.sh r4`（`cd frontend-pc && node --test tests/repairAccess-3656.test.mjs tests/notificationRoute-3656.test.mjs src/config/menuPermissions.test.js`） | `docs/evidence/3656/R4-node-tests.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_PERM_FUNCTIONAL_ROLE=1` `T3656_REPAIR_MENU_TECH_VISIBLE=1` `T3656_REPAIR_MENU_SITE_MEMBER_HIDDEN=1` `T3656_ACCESS_TECH_MINE=1` `T3656_ACCESS_ADMIN_SERVICE=1` `T3656_ACCESS_MERCHANT_ADMIN_BOTH=1` `T3656_ACCESS_SITE_ADMIN_SERVICE_ONLY=1` `T3656_NOTIF_ROUTE_REPAIR=1` `T3656_NOTIF_ROUTE_MISSING_ID=1` `T3656_NOTIF_ROUTE_INVITE=1` `T3656_NOTIF_ROUTE_UNKNOWN=1` `R4_NODE_TEST_EXIT=0`；derived：node test stdout 含全部 `T3656_*` 且值为 1；退出码 0 | 仅 functionalRoles 未命中被放行 → PERM_FUNCTIONAL_ROLE 0；维修师菜单不可见或 site_member 可见 → 对应 0；访问矩阵任一角错 → ACCESS_* 0；通知路由任一分支错 → NOTIF_ROUTE_* 0；既有 menuPermissions 测试失败或 node test exit 非 0 → R4_NODE_TEST_EXIT 非 0 → FAIL |
| R5 | fix commit 后干净工作树；Node 可用；frontend-pc 依赖已装；ESLint 覆盖 6 个变更源文件；既有 node tests `src/config/menuPermissions.test.js` / `src/utils/businessRole.test.js`；fresh `npm run build` | `bash scripts/verify-3656.sh r5`（heavy-run host 锁） | `docs/evidence/3656/R5-pc-lint-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0`；derived：ESLint 输出 no-undef 计数 0；`dist/` 构建产物生成 | ESLint 失败或 no-undef>0 → *_EXIT/UNDEF 非 0；既有 node tests 失败 → EXISTING_TESTS_EXIT 非 0；build 失败 → BUILD_EXIT 非 0；exit 非 0 即 FAIL |
| R6 | 修后树三篇文档真身；`grep -F` 固定片段（每篇至少 1 组命中） | `bash scripts/verify-3656.sh r6`（静态 grep 断言） | `docs/evidence/3656/R6-docs-sync.txt` | 首行 provenance；末行 `RESULT: PASS`；`T3656_DOC_UI=1` `T3656_DOC_API=1` `T3656_DOC_CASES=1` `R6_CMD_EXIT=0`；derived：ui.md 含 `REPAIR_LIST_PERMISSION`、`scope=mine`、`?tab=service&order_id=` 与错误提示口径；api.md 含「PC 技师列表（#3656）」、`403/40305`、`scope=mine`；cases 含 PC 消息中心直达与维修师 PC 只读查看行 | 任一文档缺关键片段 → 对应 DOC token 0；grep 失败/退出非 0 → R6_CMD_EXIT 非 0 → FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3656`；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 个 `RESULT: PASS` 尾行；合同 token 在对应产物中出现且值等于期望；runner 自检不得含 `FAIL` / `ERROR` / `MISMATCH` / `ANOMALY` 结论。
- ID set：R1 tokens 见合同 R1；R2 见 R2；R3 见 R3；R4 见 R4；R5 见 R5；R6 见 R6（名称逐字一致，禁止改名/增删）。
- language：用户可见文案为中文（「维修工单」「服务单」「暂无权限执行此操作」「当前账号无权执行此操作」「暂无数据」）；不得回显英文业务码作标签。
- title/section order：R1 先断言 Tabs 仅「服务单」且行含 `4A4100`，再点击「详情」断言 Modal；R2 先断言 merchant_admin 默认维修工单请求与行，再切服务单断言管理员端点；R3 先断言点击前未导航，再点击后断言 location 与已读 POST。
- derived values：fetch 调用 URL 与计数、DOM Tabs 标签集合、表格行文本、Modal 文本、location pathname/search、node test token 值、ESLint no-undef 计数、build exit。
- provenance：全部产物在 fix commit 之后、干净 worktree 生成；`evidence.json` 的 `commit` 等于本轮最新 fix commit，`checks_applied` 包含 `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3656.sh r1` | `docs/evidence/3656/R1-tech-repair-list-ui.txt` | `UI3656_TECH_SERVICE_TAB=1` `UI3656_TECH_NO_WARRANTY_TAB=1` `UI3656_TECH_DEFAULT_SERVICE=1` `UI3656_TECH_ORDER_VISIBLE=1` `UI3656_TECH_NO_WARRANTY_CALL=1` `UI3656_TECH_NO_ADMIN_CALL=1` `UI3656_TECH_DETAIL_OPENS=1` `UI3656_TECH_QUERY_ORDER_OPENS=1` `UI3656_TECH_ERROR_VISIBLE=1` `R1_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | 维修师出现维修工单 Tab 或默认非服务单，或列表不含 4A4100，或请求 `/api/merchant/repair-requests` / `/api/admin/repair-services` 次数 >0，或详情/深链不弹 Modal，或 403 静默空表，或 Chromium 异常/exit 非 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3656.sh r2` | `docs/evidence/3656/R2-role-tabs-ui.txt` | `UI3656_ADMIN_WARRANTY_TAB=1` `UI3656_ADMIN_SERVICE_TAB=1` `UI3656_ADMIN_WARRANTY_DEFAULT=1` `UI3656_ADMIN_SERVICE_LOADS=1` `UI3656_ADMIN_WARRANTY_ERROR_VISIBLE=1` `UI3656_SITEADMIN_SERVICE_ONLY=1` `UI3656_MERCHANTSTAFF_SERVICE_ONLY=1` `R2_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | merchant_admin 缺 Tab/默认非维修工单/服务单未加载；site_admin 或 merchant_staff 出现维修工单 Tab 或请求 warranty 端点；warranty 403 未显示显式错误；exit 非 0 即 FAIL | dev |
| R3 | `bash scripts/verify-3656.sh r3` | `docs/evidence/3656/R3-notification-route-ui.txt` | `UI3656_NOTIF_NAVIGATE=1` `UI3656_NOTIF_ORDER_QUERY=1` `UI3656_NOTIF_READ_POST=1` `UI3656_NOTIF_MISSING_ID_BASE=1` `UI3656_NOTIF_INVITE_STILL=1` `R3_UI_EXIT=0` | 同左，末行 `RESULT: PASS` | 点击只标已读不导航或未 POST read；location 缺 `order_id` 或值错；缺 ref_id 不跳服务单列表；invite_manage 不再跳 `/staff/invites`；JS 异常/exit 非 0 即 FAIL | dev |
| R4 | `bash scripts/verify-3656.sh r4` | `docs/evidence/3656/R4-node-tests.txt` | `T3656_PERM_FUNCTIONAL_ROLE=1` `T3656_REPAIR_MENU_TECH_VISIBLE=1` `T3656_REPAIR_MENU_SITE_MEMBER_HIDDEN=1` `T3656_ACCESS_TECH_MINE=1` `T3656_ACCESS_ADMIN_SERVICE=1` `T3656_ACCESS_MERCHANT_ADMIN_BOTH=1` `T3656_ACCESS_SITE_ADMIN_SERVICE_ONLY=1` `T3656_NOTIF_ROUTE_REPAIR=1` `T3656_NOTIF_ROUTE_MISSING_ID=1` `T3656_NOTIF_ROUTE_INVITE=1` `T3656_NOTIF_ROUTE_UNKNOWN=1` `R4_NODE_TEST_EXIT=0` | 同左，末行 `RESULT: PASS` | functionalRoles 未命中被放行；维修师菜单不可见或 site_member 可见；访问矩阵任一角错误；通知路由任一分支错；既有 menuPermissions 测试失败或退出码非 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3656.sh r5` | `docs/evidence/3656/R5-pc-lint-build.txt` | `T3656_PC_ESLINT_EXIT=0` `T3656_PC_ESLINT_UNDEF=0` `T3656_PC_EXISTING_TESTS_EXIT=0` `T3656_PC_BUILD_EXIT=0` | 同左，末行 `RESULT: PASS` | ESLint 失败或 no-undef>0；既有 node tests 失败；npm run build 失败；任一 exit 非 0 即 FAIL | dev |
| R6 | `bash scripts/verify-3656.sh r6` | `docs/evidence/3656/R6-docs-sync.txt` | `T3656_DOC_UI=1` `T3656_DOC_API=1` `T3656_DOC_CASES=1` `R6_CMD_EXIT=0` | 同左，末行 `RESULT: PASS` | ui.md 缺 `REPAIR_LIST_PERMISSION` 或 `scope=mine` 或 `tab=service&order_id=`；api.md 缺 `PC 技师列表（#3656）` 或 `403/40305`；cases 缺 PC 消息中心直达或维修师 PC 只读查看说明；exit 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3656/R1-tech-repair-list-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R2-role-tabs-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R3-notification-route-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R4-node-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R5-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3656/R6-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  - 后端访问能力：`backend/main.go:494`（`GET /api/admin/repair-services` + `RequireCusPerm("repair:read")`）、`:709`（`GET /api/repair-services` → `ListTasks`，`scope=mine` 按本地 users.id 匹配 `technician_id`）、`:856`（`GET /api/user/repair-services/:id`）、`:912`（`GET /api/merchant/repair-requests` + `RequireRole("OWNER")`）；role 模板 `backend/services/role_templates.go:73-77`（`repair_technician` 仅 `instrument:read`/`instrument:maintain`/`repair:start`/`repair:complete`，无 `repair:read`）。
  - 通知 action_type 集合（`backend/handlers/repair_service.go:562,1020-1025,1105,1218,1267,1547-1560`）：`repair_svc_quote`、`repair_svc_reassign`、`repair_svc_review`、`repair_svc_declined`、`repair_svc_receive`、`repair_svc_adjust`，以及 `ref_type='repair_service'` 的 `info`；`ref_id` 均为 `repair_requests.id`。
  - 前端既有能力判据：`frontend-pc/src/config/menuPermissions.js:50-85`；`frontend-pc/src/utils/businessRole.js`；`frontend-pc/src/App.jsx:429,775`；`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:47-71,81-92,182-196`；`frontend-pc/src/components/NotificationCenter.jsx:9-11,74-90,119-122`。
  - 文档权威：`docs/spec/ui/ui.md` §3.28.5 / §3.29 / 附录 A；`docs/spec/api/api.md` §7.15.2b / §7.15.2c；`docs/cases/repair-service.md` RS-14 与角色矩阵。
- **差异核对**：`git fetch origin --prune` 后 `HEAD == origin/develop == b5ee3126e`；`git log -1 -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-pc/src/components/NotificationCenter.jsx frontend-pc/src/config/menuPermissions.js frontend-pc/src/App.jsx` 为 `487a649eb`（#3623 已合入），本单目标区域无其他并发修改；开工前如出现新改动按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。
- **端点核对（Endpoint Table Rule）**：`bash scripts/api-endpoint-check.sh --check tmp/endpoints-3656.txt` → `OK=6 UNKNOWN=0 TOTAL=6`；本计划涉及端点：`GET /api/repair-services`、`GET /api/admin/repair-services`、`GET /api/merchant/repair-requests`、`GET /api/user/repair-services/:id`、`GET /api/notifications`、`POST /api/notifications/:id/read`（全部在 `backend/main.go` 注册；不新增端点）。
- **损坏输入拒绝**：`resolveNotificationRoute` 对 `action_type`/`ref_type` 非字符串、`action_data` 非法 JSON、`ref_id` 为空必须安全回退（缺 id 回退列表、非维修动作返回 null）；`resolveRepairListAccess` 对未知/空 `roles`/`user_info` fail-closed（无 Tab）；`checkPermission` 的 `functionalRoles` 未命中不得放行；UI 渲染 `detail` 为 null 时必须安全解引用（沿用既有 #2235 修复）。
- **工具预检（light 边界）**：本轮只读命令；无新增诊断日志（`diag-feasibility` 不适用）；PC 无 vitest（`frontend-pc/package.json`），纯逻辑用 `node --test`，UI 用 esbuild + headless Chromium（`scripts/verify-3623-ui.mjs` 模式，Chromium 缺失 exit 2 判 FAIL）；`scripts/verify-3656.sh` 重命令逐条经 `heavy-run.sh --scope host`。盲区：headless mock fetch 无法覆盖真实预生产 token/账号，真机/预生产人工复核归验收清单。

## Decision Lock

| 决策 | 责任人 | 锁定条件 | 未锁定时的处理 |
|------|--------|----------|----------------|
| D1 维修师 PC 可见范围 | Architect（依据 Issue #3656 期望） | 纯维修师在 PC `/repair/requests` 的「服务单」Tab 使用既有 `GET /api/repair-services?scope=mine`，只显示 `technician_id` 指派给本人的服务单；详情用 `GET /api/user/repair-services/:id`；不授予 `repair:read`、不开放 `/api/admin/repair-services`（避免维修师看全商户服务单） | 若 Owner 要维修师看全商户服务单 → 另立权限 Issue，不放宽本单 |
| D2 维修工单 Tab 权限 | Architect（#1879 原 owner-only 意图 + 后端 RequireRole） | 仅 JWT `role=OWNER` 渲染「维修工单」Tab；无 owner 能力的角色不显示该 Tab 且不请求 `/api/merchant/repair-requests`；非 20000（含 403）显示显式错误 | 若要求 merchant_admin(ADMIN 关系) 也看维修工单 → 需先改后端路由权限并另立 Issue，不在前端绕过 |
| D3 菜单/路由权限常量 | Architect | 唯一常量 `REPAIR_LIST_PERMISSION = { cusPermCodes: ['repair:read','instrument:price_config'], functionalRoles: ['repair_technician'] }`；`checkPermission` 新增 `functionalRoles` 为 OR 语义、仅 role 未命中 fail-closed；`site_member` 不再可见；禁止在 App.jsx/MerchantRepairList 各自写字面量 | 任一处散写角色/权限字面量或 site_member 仍可见 → R4 接线/权限断言红 |
| D4 通知跳转语义 | Architect | 维修服务 6 类 action 与 `ref_type=repair_service`（含 info）统一跳 `/repair/requests?tab=service&order_id=<ref_id>`；`ref_id` 缺省取 `action_data.repair_id`，仍缺则跳 `/repair/requests?tab=service`（不得无响应）；`invite_manage` 保持 `/staff/invites`；点击先 `POST /api/notifications/:id/read` | 缺 id 静默无响应、或既有 invite 跳转回归 → R3 负例红 |
| D5 PC 报价动作边界 | Architect | 本单 PC 只读查看/详情弹窗，不新增 PC 报价/加价/完成表单（遵循 `docs/cases/repair-service.md` 角色矩阵：维修师报价在移动端工作台，#3613 已覆盖）；通知跳转直达服务单详情 | 若 Owner 要求 PC 也可报价 → 另立 Issue，不复用本单 |
| D6 文档权威 | Architect | 目标口径以本计划 `## Core Update` 为准（target_semantics）；同步 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/repair-service.md`；历史文档「仅 repair:read 服务单 Tab」「消息中心仅 invite_manage」仅作被修正基线 | 未改文档或仍留旧口径 → R6 红 / 审计 REJECT |
| D7 验证边界与证据形态 | Architect | R1–R3 用 esbuild + headless Chromium 真实 DOM（不靠 grep/build）；R4 纯函数 `node --test` + 源码接线；R5 ESLint + 既有 node tests + `npm run build`；不跑全量 `go test ./...`/`npm run smoke`；无后端改动故不跑 Go 构建（基线 `go build` 由批次 gate 承担） | 若需真实 DOM 但 Chromium 缺失 → exit 2 判 FAIL；不得降级为静态 grep 或 build 通过代替 |
| D8 selector 未识别标签 | Architect | `notification` 为未识别宽泛标签（`WARN:CHECK_UNKNOWN_TAG`），非任务特征，不阻塞；未选中模块不打开并已记录 `SKIP:CHECK_NOT_SELECTED` | 不阻塞；后续若新增标签按 selector 重选 |
| D9 检查作用域与既有行为 | Architect | 不修改 `docs/spec/permissions.md`（无权限位变更）、不改 `backend` 代码/模型/迁移、不改移动端/H5/weapp；不改变既有 `invite_manage` 与 `staff_invite` 提示、既有服务单转派（site_admin）行为 | 发现同族回归 → 记录并修复或另立 Issue，不带病 PASS |

## Out of Scope

- 不修改任何后端 Go 代码/路由/权限模板/模型/迁移：不给 `repair_technician` 授予 `repair:read`，不开放 `/api/admin/repair-services` 给维修师，不改变 `/api/merchant/repair-requests` 的 `RequireRole("OWNER")` 守卫。
- 不实现 PC 端维修师「报价/加价/完成修理/收货」表单（D5；这些动作保持在移动端工作台，由 #3613 负责；通知仅直达服务单详情）。
- 不修改移动端 `frontend-mobile`、H5/weapp 页面与构建；不修改 `MessageDetail.jsx` 既有移动端跳转。
- 不修改 `docs/spec/permissions.md`、`docs/spec/features.md`、`docs/topics/iam/iam.md`（symlink 禁改）；不新增权限码/角色模板/DB 字段。
- 不重写既有 `scripts/verify-3623-ui.mjs` / 既有 PC 测试语义；不跑全量 `go test ./...`、全量 `npm run smoke`、预生产部署/发布与真机人工确认（验收清单承担）。
- 不处理 `repair_svc_*` 以外的通知动作（如 `order`/`damage_accept_reject` 等 PC 消息中心未覆盖项）；如需扩展另立 Issue。

## Dependencies

- none（无前置 Issue；不拆分：菜单/路由权限、服务单双模式列表与详情深链、通知路由围绕同一服务单入口合同，拆分会留下可见但 403 或通知无跳转的中间态）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑前端定向测试/ESLint/build 与 headless DOM 证据；无后端改动；全量回归由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: L
- Basis: 前端 5 个产品文件（2 新 util + 3 修改）+ 2 个新测试文件 + 1 个既有权限测试扩展 + 1 个 UI harness + 1 个证据 runner + 3 篇文档 + 6 条合同行（>4 条证据行按 rubric 为 L）；无后端/迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/utils/businessRole.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/src/components/NotificationCenter.jsx`
- `frontend-pc/src/utils/repairAccess.js`
- `frontend-pc/src/utils/notificationRoute.js`

测试与证据脚本：

- `frontend-pc/tests/repairAccess-3656.test.mjs`
- `frontend-pc/tests/notificationRoute-3656.test.mjs`
- `frontend-pc/src/config/menuPermissions.test.js`
- `scripts/verify-3656.sh`
- `scripts/verify-3656-ui.mjs`

文档：

- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3656/plan.md`
- `docs/evidence/3656/evidence.json`
- `docs/evidence/3656/pre-ready-3656.json`
- `docs/evidence/3656/R1-tech-repair-list-ui.txt`
- `docs/evidence/3656/R2-role-tabs-ui.txt`
- `docs/evidence/3656/R3-notification-route-ui.txt`
- `docs/evidence/3656/R4-node-tests.txt`
- `docs/evidence/3656/R5-pc-lint-build.txt`
- `docs/evidence/3656/R6-docs-sync.txt`

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 维修师打开 `/repair/requests` 只看到「暂无数据」且控制台 403 | 纯维修师（`fn_roles=[repair_technician]`，无 `repair:read`）点「交易管理 → 维修工单列表」 | 菜单/路由用 `instrument:read` 放行全员工，但默认 Tab 调 `/api/merchant/repair-requests`（`RequireRole("OWNER")`），且 `WarrantyList` 对非 20000/抛错静默显示空表 | 无维修师 PC `/repair/requests` 渲染用例；无 403 错误态断言 | `site_member`、`site_admin`、`merchant_staff` 同样默认落 WarrantyList（#1879/#2129 后菜单权限放宽残留）；`ServiceList` 也忽略非 20000 | `resolveRepairListAccess` 按能力生成 Tab/默认 Tab；无 owner 不渲染/不请求 Warranty；前端错误 Alert + `frontend-diag` | R1：维修师仅服务单 Tab/命中 `4A4100`/受限端点 0 调用/403 显式错误；R2：merchant_admin 双 Tab、site_admin/merchant_staff 仅服务单、warranty 403 显式错误 | 菜单与路由共用 `REPAIR_LIST_PERMISSION`；R4 源码接线 + 权限矩阵锁定；默认 Tab 由能力函数决定 |
| 维修师「服务单」Tab 不渲染，`/admin/repair-services` 403/40305 | 纯维修师无 `repair:read` | `canReadRepairServices()` 只认 `repair:read`；未消费既有 `GET /api/repair-services?scope=mine` | #2129 验收只覆盖 `repair:read` 管理员；无 pure technician PC 用例 | 维修师兼 `merchant_staff`（有 repair:read）与纯维修师行为分叉；`site_admin` 走 admin 端点 | 新增 `repairAccess` `serviceMode=admin|mine`；`ServiceList` 双数据源复用详情 Modal | R1：mine 模式请求 `/api/repair-services?scope=mine` 且不请求 admin；R4：tech→mine、admin/site_admin→admin 矩阵 | `resolveRepairListAccess` 单一判据；R4 四角色表驱动；文档 §3.29 锁定分流 |
| 点击「有新维修单待报价」消息仅标已读、不跳转 | PC 消息中心点击 `action_type=repair_svc_quote`（或 `repair_svc_*` / `ref_type=repair_service`） | `ACTION_ROUTES` 静态表仅 `invite_manage`，其他动作查表为空即无操作 | 无 `NotificationCenter` 交互/路由断言（#2114/#3623 只测 invite） | `repair_svc_receive`/`repair_svc_review`/`repair_svc_adjust`/`repair_svc_declined`/`repair_svc_reassign`、`info`+`ref_type=repair_service` 全部无路由；缺 `ref_id` 无声失败 | `notificationRoute.js` 纯函数统一解析；`NotificationCenter` 调用并 `navigate` | R3：点击维修消息跳 `/repair/requests?tab=service&order_id=<ref_id>`、先 POST read；缺 id 回退列表；invite 保持；R4 全分支 | `resolveNotificationRoute` 单一 owner；R3/R4 覆盖所有 action_type 与缺 id 负例 |
| 通知跳转到服务单列表后看不到目标单详情（旧单/时间范围外） | 点击通知时对应服务单不在列表默认时间范围/页 | `MerchantRepairList` 无 `order_id` 深链处理，`ServiceList` 仅列表内打开详情 | 无深链 `?tab=service&order_id=` 用例 | 维修工单列表/其他列表也无 query 深链约定 | `useSearchParams` + `resolveRepairActiveTab` + `ServiceList` 直接调 `/api/user/repair-services/:id` 打开 Modal | R1：`?tab=service&order_id=` 直入自动弹详情（不依赖列表命中） | 深链逻辑在 `resolveRepairActiveTab` 单测 + R1 DOM 直入断言；文档 §3.29 固化 URL 合同 |
| `site_member` 也能看到「维修工单列表」菜单，进入即 403 空表 | 仅 `instrument:read` 的网点员工 | 菜单/路由权限 `cusPermCodes` 含 `instrument:read`（OR），与页面可用能力不匹配 | #2129 只隐藏服务单 Tab，未收口菜单/路由权限 | `site_member`/无能力账号；`merchant_staff` 以外的 STAFF 账号 | `REPAIR_LIST_PERMISSION` 收紧为 `repair:read`/`instrument:price_config`/`functionalRoles:repair_technician`；移除 `instrument:read` 放行 | R4：`REPAIR_MENU_SITE_MEMBER_HIDDEN=1`、`REPAIR_MENU_TECH_VISIBLE=1`；R1 维修师仍可见 | `checkPermission` 新增 `functionalRoles` 且单测覆盖；菜单/路由共用常量；文档附录 A 同步 |
| 权限判据误用 `businessRole` 识别维修师失败 | 新模型维修师关系角色 STAFF → `GetBusinessRole=site_member`，仅 `fn_roles` 含 `repair_technician` | 前端 `checkPermission` 不支持功能角色，易误写 `businessRoles:['repair_technician']` | 既有 `menuPermissions.test.js` 无 functionalRoles 用例；无维修师 PC 菜单断言 | 其他功能角色（如 `merchant_staff`）也可能需按 fn 判定 | `checkPermission` 增补 `functionalRoles`（读 `userInfo.roles`，缺省 `fn_roles`），menu/route 共用；`resolveRepairListAccess` 用同一 role 集合 | R4：`PERM_FUNCTIONAL_ROLE=1` + 维修师可见/site_member 隐藏；R1/R2 真实 DOM 验证 | `REPAIR_TECHNICIAN_ROLE` 单一常量；R4 负例（仅 functionalRoles 未命中被拒）；Input Truth 记录 `GetBusinessRole` 事实 |
| 服务单详情/列表 403 或网络失败被当成空表 | 接口非 20000 或 `api.get` 抛 ApiError | `.then` 无 catch/else 分支；`apiError` 404/409 返回对象而非抛错，403 抛错均未处理 | 既有 #2129/#2229 未测错误态 | WarrantyList、ServiceList、openDetail 三处均静默失败 | 统一 `loadError` + `Alert`；catch 用 `userFacingErrorMessage`，非 20000 用 `resolveErrorMessage`；openDetail 失败 `message.error` | R1 403 错误 Alert；R2 warranty 403 Alert；R4 负例保留；R5 ESLint/build | 统一错误处理模式；R1/R2 显式断言错误文案且禁止「暂无数据」冒充；文档 §3.29 写入不静默空表 |
| 维修师兼 `merchant_staff` 或旧 token 造成 Tab/端点错配 | 用户同时有 `repair_technician` 与 `merchant_staff`/repair:read | 仅按 `businessRole` 或仅按 cus_perm 单一判据会走错列表（mine vs admin） | 无多角色矩阵用例 | `merchant_admin` 同时有 repair:read 与 owner 角色；`ADMIN` 关系商户管理员不应误见 warranty | `resolveRepairListAccess`：`canReadMerchantRepairServices` 优先 admin，否则按 technician mine；warranty 单独按 JWT role owner | R4：`ACCESS_ADMIN_SERVICE`/`ACCESS_MERCHANT_ADMIN_BOTH`/`ACCESS_SITE_ADMIN_SERVICE_ONLY`/`ACCESS_TECH_MINE`；R2 DOM 校验 | 四角色优先级表固化在 `repairAccess.js` 与 R4 单测；Input Truth 记录 `GetBusinessRole` 事实 |

*Model: DeepSeek V4.1 Flash 1214*

