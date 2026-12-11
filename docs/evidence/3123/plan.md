## Accepted Plan (Rev 1)

Issue: #3123 — [Bug] 网点管理员侧栏不应显示「维修师档案」，且直接访问应被拒绝
Checks-Index: v1

Tags: bug, code:go, code:js, permission, api-contract, doc

### 0. 现状判定（逐条，代码为据）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-pc/src/App.jsx:384` | 菜单项 `{ key: '/technician-profiles', permission: { cusPermCodes: ['instrument:read'] } }` | 权限归属错误：`site_admin`/`site_member` 均持 `instrument:read`（`backend/services/role_templates.go:45-57`、`:60-65`）→ 菜单可见 |
| 2 | `frontend-pc/src/App.jsx:755` | `<Route path="/technician-profiles" requiredPermission={{ cusPermCodes: ['instrument:read'] }}>` | 直接访问可进；`ProtectedRoute` 仅在 `checkPermission` 返回 false 时渲染「权限不足」（`frontend-pc/src/components/ProtectedRoute.jsx:139-175`） |
| 3 | `backend/main.go:462` | `GET /api/technician-profiles` = `middleware.RequireCusPerm("instrument:read")` | 后端读门控同样是乐器域权限 |
| 4 | `backend/main.go:463-465,467` | `POST /api/technician-profiles`、`PUT /api/technician-profiles/:id`、`PUT /api/technician-profiles/:id/status`、`POST /api/technician-profiles/:id/photo` = `middleware.RequireCusPerm("instrument:update")` | 写入门控同样是乐器域权限 |
| 5 | `backend/services/permission_registry.go:120` | `{Code: "member:invite", BitCode: 30}`；`repair:read` = `BitCode: 26`（`:117`） | 可复用既有 bit，**不新增 bit、不新增迁移**（Owner 决策 A） |
| 6 | `backend/services/role_templates.go:41` / `:45-57` / `:60-65` | `merchant_admin` 含 `member:invite`；`site_admin`、`site_member` 不含 | 重绑后 `merchant_admin` 仍可用，`site_admin`/`site_member` 被拒 |
| 7 | `backend/middleware/permissions.go:189-218` | `RequireCusPerm`：`cus_perm == 0` 直通（legacy）；`isSystemLevelRole`（`system_admin`/`platform_staff`）直通 | 平台角色可访问性不得回归（#1964） |
| 8 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:146` | `api.get('/technician-profiles', { params: { status: 'active', page: 1, page_size: 200 } })`；`:349` 下拉 `value: t.user_id` | 收紧档案端点后 #2229 转派下拉会变空 → 必须改走窄读选项端点 |
| 9 | `docs/spec/ui/ui.md:3317`（§3.25 / #2049） | 「商户/网点管理员若仅有 `instrument:read`，平台管理分组仅显示维修师档案」 | **文档缺陷**：把错误的权限绑定写进了文档（Owner 2026-12-06 裁定），随本单修正 |
| 10 | `docs/spec/permissions.md:280-311`（§5.1） | 菜单-权限表**无** `/technician-profiles` 行 | 缺行，需补 `cusPerm: member:invite` |
| 11 | `docs/spec/permissions.md:187-196`（§4.1） | `merchant_admin` 行注明 `member:invite（#2114）`，未说明其承载维修师档案 | 需注明复用范围 |
| 12 | `docs/spec/api/api.md:114-125`（§1.5.5） | 只写归属锚与读取范围，**未写** 5 个档案端点的角色门控，也无选项端点条目 | 需补门控 + 选项端点条目 |
| 13 | `docs/cases/repair-service.md:320`（RS-13） | 「管理员在 PC 维护维修师档案」未区分商户管理员/网点管理员 | 需明确为商户管理员 |
| 14 | `docs/cases/user-management.md:130-148`（P-08） | 只约束创建，未约束页面可见性 | 需补可见性口径 |

**结论**：本单是**权限归属缺陷 + 文档口径缺陷**（Owner 2026-12-06 裁定「维修师档案 = 人员管理域，不应要求 `instrument:read`」），不是产品规则变更；正文 `## Core Update` 与「决策（Owner 2026-12-06）」已锁定 A 方案。

### 0.1 正文端点写法规范化（analyze 期，语义零改动）

正文原有「方法 GET/POST/PUT + 空格 + 未带 `/api` 前缀的档案路径」与 `PUT`、`POST` 子路径简写，以及「方法 GET + 空格 + 未注册路径」形态的新端点引用，会让 `scripts/api-endpoint-check.sh --check`（plan-lint 端点门禁，`#2946`）把**正文与计划一起**判红（`BAD_PREFIX` / `E_ENDPOINT_UNKNOWN`）。analyze 期已把正文改为完整注册路径，并把**本单新增、注册表中尚不存在**的选项端点写成「方法 GET；路径 `/api/technician-options`」形态（先例：`docs/evidence/2955/plan.md`、`docs/evidence/2951/plan.md`）。需求文字、验收文字、`## Core Update`、Owner 决策表一字未改。

### 1. 变更点（逐文件）

**C1 `backend/main.go`**（权限重绑 + 新增窄读端点）
- 5 个既有档案路由的 `RequireCusPerm` 由 `instrument:read`/`instrument:update` 统一改为 `member:invite`：
  `GET /api/technician-profiles`、`POST /api/technician-profiles`、`PUT /api/technician-profiles/:id`、`PUT /api/technician-profiles/:id/status`、`POST /api/technician-profiles/:id/photo`。
- 紧随其后新增一行：方法 GET；路径 `/api/technician-options`；装配 `middleware.ExplicitTenantScope()` + `middleware.RequireCusPerm("repair:read")`；handler `technicianProfileHandler.Options`；注释指向 `docs/spec/api/api.md` §1.5.5 与 #3123（说明为何用 `repair:read`：#2229 网点管理员转派只读选项，不是档案管理）。

**C2 `backend/handlers/technician_profile.go`**（选项端点 + 作用域复用）
- 抽出 `technicianProfileScope(c *gin.Context) (*gorm.DB, bool)`：把 `List`（`:85-116`）现有的「tenant 非空校验 → `resolveOperatorMerchant2247` → `merchantScopeIDs2247` / tenant 回退」原样搬入，`List` 改为调用它（行为零变化，`technician_profile_scope_2379_test.go` / `technician_profile_2247_test.go` 为回归网）。
- 新增 `func (h *TechnicianProfileHandler) Options(c *gin.Context)`：同作用域；`status` 参数缺省 `active`（只允许 `active`/`inactive`，其它 → `400 / 40002`）；`Order("created_at ASC")`；**只投影 `{"id": p.UserID, "name": technicianNameByUserID(db, p.UserID)}`**，不返回 `photo`/`bio`/`experience`/`tenant_id`/`user_id`；响应 `{"code":20000,"data":{"list":[...],"total":N}}`。
- `id` = `users.id`（与 `MerchantRepairList` 现有 `value: t.user_id` 及 `repair_service.go:141-155 resolveTechnicianTenant` 的 `id OR iam_sub` 口径一致）。

**C3 `frontend-pc/src/config/menuPermissions.js`**（唯一权限常量）
- 新增 `export const TECHNICIAN_PROFILES_PERMISSION = { cusPermCodes: ['member:invite'] }`，注释指向 #3123 与「商户级人员管理」。

**C4 `frontend-pc/src/App.jsx`**
- `:384` 菜单项 `permission: TECHNICIAN_PROFILES_PERMISSION`（菜单与路由共用同一常量，杜绝两处漂移）。
- `:755` 路由 `requiredPermission={TECHNICIAN_PROFILES_PERMISSION}`。

**C5 `frontend-pc/src/services/api.js`**
- `technicianApi` 新增 `options: (params = {}) => api.get('/technician-options', { params })`（`api` 已自带 `/api` baseURL，禁止二次前缀——`api-path-check` 红线）。

**C6 `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`**
- `:146` 改 `technicianApi.options({ status: 'active' })`（或等价 `api.get('/technician-options', ...)`）；`:349` 下拉改为 `options={reassignTechs.map(t => ({ value: t.id, label: t.name || t.id }))}`。
- 不再请求 `/technician-profiles`（否则非 `member:invite` 的 `site_admin` 拿到 403、下拉空）。

**C7 文档（`## Core Update` 六项，逐条落地）**

| 文档 | 现文 | 改为 |
|------|------|------|
| `docs/spec/ui/ui.md:3317`（§3.25 #2049） | 「商户/网点管理员若仅有 `instrument:read`，平台管理分组仅显示维修师档案」 | 「**维修师档案 = 商户级人员管理**：菜单与路由统一由 `member:invite`（bit 30）门控（商户管理员默认持有）；`site_admin`/`site_member` 不可见，直接访问 `/technician-profiles` 显示「权限不足」（#3123）」 |
| `docs/spec/ui/ui.md:3303`（§3.25 #2229 转派） | 「网点管理员在「待报价」行可转派…弹窗：目标师傅下拉 + 原因必填」 | 追加「目标师傅下拉走窄读选项端点（方法 GET；路径 `/api/technician-options`，守卫 `repair:read`，只返回 `id`/`name`），不依赖维修师档案页权限」 |
| `docs/spec/permissions.md` §5.1（`:280-311`） | 无 `/technician-profiles` 行 | 新增 `\| 组织管理 \| 维修师档案 \| /technician-profiles \| cusPerm: member:invite \|` |
| `docs/spec/permissions.md` §4.1（`:187-196`） | `merchant_admin` 行写 `member:invite（#2114）` | 改为 `member:invite（#2114；#3123 起同时承载维修师档案菜单/路由与 5 个档案端点）`；`site_admin` 行补「不含 `member:invite` → 维修师档案不可见；转派下拉走 `repair:read` 的选项端点」 |
| `docs/spec/api/api.md` §1.5.5（`:114-125`） | 只写归属锚与读取范围 | 新增「端点门控（#3123）」小节：5 个档案端点 = `member:invite`（`site_admin`/`site_member` → `403 / 40305`）；新增「维修师选项端点」条目：方法 GET；路径 `/api/technician-options`；守卫 `repair:read`；query `status` 缺省 `active`；响应 `data.list[]` 键集合恰为 `{id,name}`（`id` = users.id）；`total` = 行数 |
| `docs/cases/repair-service.md:320`（RS-13） | 「管理员在 PC 维护维修师档案（新增/编辑/停用）」 | 「**商户管理员**（`member:invite`）在 PC 维护维修师档案（新增/编辑/停用/照片）；网点管理员不可见该页，仅在转派弹窗读取选项端点（RS-15）」 |
| `docs/cases/user-management.md:130-148`（P-08） | 只约束创建 | 新增「页面可见性」条目：维修师档案菜单与路由仅 `member:invite`（商户管理员默认）；`site_admin`/`site_member` 不可见且直接访问被拒（#3123） |

**C8 测试与证据生成器**
- `backend/middleware/technician_guard_3123_test.go`：用 `services.NewPermissionRegistry()` + `services.AllRoleTemplates` 计算真实 `cus_perm` 位图，断言 `member:invite` 门控对 `site_admin`/`site_member` → `403 / 40305`、对 `merchant_admin` 与 `system_admin`（#1964 旁路）→ 非 403；并断言 `member:invite` 的 BitCode 仍为 30（无新增 bit）。
- `backend/handlers/technician_options_3123_test.go`：一次性测试库 + 真实 `Options` handler，断言默认 `status` 只返回 active、每行键集合恰为 `{id,name}`、`site_member` 位图 → 403。
- `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`：`node --test`，导入**生产常量** `TECHNICIAN_PROFILES_PERMISSION` 与 `checkPermission`，用 `verify-3123.sh` 从 Go 侧算出的真实位图（env `SITE_ADMIN_CUSPERM` / `SITE_MEMBER_CUSPERM` / `MERCHANT_ADMIN_CUSPERM`）断言菜单/路由判定。
- `scripts/verify-3123.sh` r1–r8：证据生成器（`source scripts/verify-lib.sh`，`verify_lib_provenance` 首行、`verify_lib_finish` 收尾对账）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 档案端点门控负例：`site_admin` / `site_member` 位图被 `member:invite` 守卫拒绝；角色位图真值（bit 30，两角色无该位，`merchant_admin` 有） | `backend/middleware/technician_guard_3123_test.go`（位图取自 `services.AllRoleTemplates` 与 `services.PermissionRegistry`，两者本单不改） | `bash scripts/verify-3123.sh r1` | 修后源码；位图由 `services.NewPermissionRegistry()` + `services.AllRoleTemplates` 计算；不连库 | backend middleware/services | `MEMBER_INVITE_BIT=30`、`SITE_ADMIN_HAS_MEMBER_INVITE=0`、`SITE_MEMBER_HAS_MEMBER_INVITE=0`、`MERCHANT_ADMIN_HAS_MEMBER_INVITE=1`、`ARCHIVE_DENIED_40305=2` | R1 |
| R2 档案端点门控正例：`merchant_admin` 与 `system_admin` 不被拒（#1964 旁路保留） | `backend/middleware/technician_guard_3123_test.go` | `bash scripts/verify-3123.sh r2` | 修后源码；同一组真实位图 | backend middleware | `ARCHIVE_ALLOWED_NON_403=2`、`ARCHIVE_ALLOWED_5XX=0` | R2 |
| R3 路由接线（生产入口）：5 个档案端点挂 `member:invite`，旧 `instrument:*` 守卫清零，选项端点挂 `repair:read` | `backend/main.go`；`scripts/verify-3123.sh` | `bash scripts/verify-3123.sh r3` | 修后 `backend/main.go`（逐行解析注册行） | backend route registry | `ARCHIVE_MEMBER_INVITE_GUARDED=5`、`ARCHIVE_INSTRUMENT_GUARD_LEFT=0`、`OPTIONS_REPAIR_READ_GUARDED=1` | R3 |
| R4 选项端点契约：`site_admin` 200 且只返回 `id`/`name`（默认 `status=active`）；无 `repair:read` 的 `site_member` → 403 | `backend/handlers/technician_options_3123_test.go`；`backend/handlers/technician_profile.go` | `bash scripts/verify-3123.sh r4` | 修后源码；一次性测试库；真实 `Options` handler | backend handlers 测试库 | `OPTIONS_STATUS=200`、`OPTIONS_KEY_SET_OK=1`、`OPTIONS_DEFAULT_ACTIVE_ONLY=1`、`OPTIONS_SITE_MEMBER_STATUS=403` | R4 |
| R5 前端菜单/路由判定：真实常量 + 真实位图（`site_admin`/`site_member` → 不可见/权限不足；`merchant_admin` → 可见）；`App.jsx` 菜单与路由共用该常量 | `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`；`frontend-pc/src/config/menuPermissions.js`；`frontend-pc/src/App.jsx` | `bash scripts/verify-3123.sh r5` | 修后源码；位图由 Go 侧算出经 env 注入 `node --test` | PC 前端 | `MENU_SITE_ADMIN_ALLOWED=0`、`MENU_SITE_MEMBER_ALLOWED=0`、`MENU_MERCHANT_ADMIN_ALLOWED=1`、`PROTECTED_ROUTE_WIRED=2` | R5 |
| R6 转派下拉数据源切换到选项端点（#2229 不回归）：只调用选项端点、`value` 取 `id`、档案端点调用清零 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`；`frontend-pc/src/services/api.js` | `bash scripts/verify-3123.sh r6` | 修后源码（源码结构断言 + 端点字符串唯一性） | PC 前端 | `REASSIGN_OPTIONS_CALLS=1`、`REASSIGN_ARCHIVE_CALLS=0`、`REASSIGN_VALUE_FIELD_OK=1` | R6 |
| R7 文档口径同步（`## Core Update` 六项，含旧口径清零） | `docs/spec/ui/ui.md`；`docs/spec/permissions.md`；`docs/spec/api/api.md`；`docs/cases/repair-service.md`；`docs/cases/user-management.md` | `bash scripts/verify-3123.sh r7` | 修后文档（`rg` 断言新旧口径） | 文档（仓库内，无运行时） | `UI_DOC_OLD_CLAUSE=0`、`UI_DOC_NEW_CLAUSE=1`、`PERM_MENU_ROW=1`、`API_GUARD_DOC=1`、`RS13_MERCHANT_ONLY=1`、`P08_VISIBILITY=1` | R7 |
| R8 编译与全包编译冒烟（不跑全量套件） | `scripts/verify-3123.sh` | `bash scripts/verify-3123.sh r8` | 修后源码；`-run '^$'` 只编译不执行用例 | backend 全模块 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R8 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `services.NewPermissionRegistry()` 真实注册表 + `services.AllRoleTemplates` 的 `site_admin` / `site_member` / `merchant_admin` 代码清单 → 计算位图（不手写魔法数） | `middleware.RequireCusPerm("member:invite")`（`backend/middleware/permissions.go:189`，5 个档案路由实际装配的同一个中间件） | `docs/evidence/3123/R1-archive-denied.txt` |
| R2 | 同一注册表 + `merchant_admin` 位图、`system_admin`（`BusinessRoleSystemAdmin`）上下文 | 同 R1 的 `RequireCusPerm("member:invite")` + `isSystemLevelRole` 旁路（`permissions.go:195`） | `docs/evidence/3123/R2-archive-allowed.txt` |
| R3 | 修后 `backend/main.go` 全文（6 条注册行） | `authRequired.GET/POST/PUT` 注册行（`backend/main.go:462-467` 区段） | `docs/evidence/3123/R3-route-wiring.txt` |
| R4 | 一次性测试库：1 个商户 org + 3 条 `technician_profiles`（2 active / 1 inactive，均绑定 active 用户） | `TechnicianProfileHandler.Options`（方法 GET；路径 `/api/technician-options`，经 `setupAPIRoutes` 装配的同一 handler） | `docs/evidence/3123/R4-options-contract.txt` |
| R5 | Go 侧算出的真实位图（`SITE_ADMIN_CUSPERM` / `SITE_MEMBER_CUSPERM` / `MERCHANT_ADMIN_CUSPERM`）+ 生产常量 `TECHNICIAN_PROFILES_PERMISSION` | `checkPermission`（菜单 `App.jsx:384` 与 `ProtectedRoute`（`App.jsx:755`）共同消费的判定函数） | `docs/evidence/3123/R5-frontend-access.txt` |
| R6 | 修后 `MerchantRepairList.jsx` + `api.js` 源码 | `openReassign` 下拉数据源（`/repair/requests` → 待报价 → 转派） | `docs/evidence/3123/R6-reassign-dropdown.txt` |
| R7 | 修后 5 份文档 | `rg` 文档断言（无运行时入口，静态口径行） | `docs/evidence/3123/R7-docs.txt` |
| R8 | 修后整仓 backend 源码 | `go build ./...` + `go test ./handlers ./services ./middleware -run '^$'` | `docs/evidence/3123/R8-build.txt` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit` 一致（P14）。
- **R1**：`MEMBER_INVITE_BIT=30` 证明未新增 bit（Owner 决策 A「不新增 bit、不新增迁移」）；`SITE_ADMIN_HAS_MEMBER_INVITE=0` / `SITE_MEMBER_HAS_MEMBER_INVITE=0` / `MERCHANT_ADMIN_HAS_MEMBER_INVITE=1` 是位图真值（不是手写常量）；`ARCHIVE_DENIED_40305=2` 是**负例正向证据**（正文「负例：site_admin 通过 URL 进入仍能读取技师档案 → FAIL」）。
- **R2**：`ARCHIVE_ALLOWED_NON_403=2` 且 `ARCHIVE_ALLOWED_5XX=0`；若 `merchant_admin` 或平台角色被误拒 → `<2` 即失败（正常管理员/平台角色不可用属回归）。
- **R3**：`ARCHIVE_MEMBER_INVITE_GUARDED=5`（正文「五个端点」逐一计数）；`ARCHIVE_INSTRUMENT_GUARD_LEFT=0` 是负例（任一残留 `instrument:read`/`instrument:update` → 失败）；`OPTIONS_REPAIR_READ_GUARDED=1`。
- **R4**：`OPTIONS_KEY_SET_OK=1` 断言 `data.list` 每行键集合**恰好** `{id,name}`（出现 `bio`/`photo`/`experience`/`tenant_id` → 0）；`OPTIONS_DEFAULT_ACTIVE_ONLY=1` 断言不带 `status` 时只返回 active 行（inactive 行不出现）；`OPTIONS_SITE_MEMBER_STATUS=403` 是负例（无 `repair:read` 的角色必须被拒）。
- **R5**：`MENU_SITE_ADMIN_ALLOWED=0` / `MENU_SITE_MEMBER_ALLOWED=0` 是正文两条期望；`MENU_MERCHANT_ADMIN_ALLOWED=1` 是正例；`PROTECTED_ROUTE_WIRED=2` 断言 `App.jsx` 的菜单项与路由都引用同一常量（任一写回字面量 → `<2`）。
- **R6**：`REASSIGN_ARCHIVE_CALLS=0` 是负例（`MerchantRepairList` 内不得再出现 `/technician-profiles`）；`REASSIGN_OPTIONS_CALLS=1`；`REASSIGN_VALUE_FIELD_OK=1` 断言下拉 `value` 取 `id`（取 `user_id` → 0）。
- **R7**：`UI_DOC_OLD_CLAUSE=0` 是负例（旧口径「若仅有 `instrument:read`…仅显示维修师档案」必须清零）；其余 5 项各自断言新口径落字。
- **R8**：`BUILD_EXIT=0` 且 `COMPILE_SMOKE_EXIT=0`。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=`，或无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量套件）。

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（端点） | `backend/main.go` 的 `authRequired.<METHOD>("/path")` 注册行（`scripts/api-endpoint-check.sh --extract` 为唯一抽取器） |
| Source of truth（权限位） | `backend/services/permission_registry.go`（`BitCode`）+ `backend/services/role_templates.go`（角色代码清单） |
| Source of truth（前端判定） | `frontend-pc/src/config/menuPermissions.js:checkPermission`（菜单与 `ProtectedRoute` 共用） |
| Source of truth（菜单/路由） | `frontend-pc/src/App.jsx` 的 `menuConfig` 与 `<Route>` 注册 |
| 差异核对 | 正文端点写法已在 analyze 期规范化（§0.1）；正文的 `## Core Update` 与 Owner 决策表已锁定 A 方案，不存在二次决策 |
| 冲突处理 | 若实现期发现 `member:invite` 还承载与「人员管理」冲突的其它语义，或 `role_templates.go` 与 `permission_registry.go` 不一致 → 停手上报 Architect（`root_cause: plan_gap`），不得自行换码 |
| 工具 preflight（端点抽取） | `bash scripts/api-endpoint-check.sh --extract` 只解析 `main.go` 的 `(GET\|POST\|PUT\|DELETE\|PATCH)\("…"` 字面量；**盲区**：动态注册、`Group` 前缀拼接、非字面量路径 → 本单新增路由必须写「方法 GET；路径 `/api/technician-options`」形态，注册后由 R3 逐行断言 |
| 工具 preflight（位图） | 位图由 Go 侧 `services.NewPermissionRegistry()` + `AllRoleTemplates` 计算（R1/R2），再经 env 注入 `node --test`（R5）；**盲区**：若某角色模板在 IAM 侧被自定义覆盖，本地位图不等于线上位图 → R4 用「无 `repair:read` 位图」而非角色名做负例 |
| 工具 preflight（前端） | `frontend-pc` 无组件测试运行器（`frontend-pc/src/config/menuPermissions.test.js:1` 原文「PC 无组件测试运行器」）→ 菜单/路由判定用 `node --test` 跑**生产常量 + 生产判定函数**，接线用源码结构断言（`evidence_type: static`，见 Evidence Types） |
| 手工步骤 | 无（无迁移、无部署侧动作、无生产数据变更） |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| 权限重绑走 A（复用 `member:invite`，bit 30） | Owner（2026-12-06 已裁定） | 正文「决策（Owner 2026-12-06）」表 + `## Core Update` 第 1 项 | **已锁定**；不新增 bit、不新增迁移（R1 断言 `MEMBER_INVITE_BIT=30`） |
| 转派下拉改走窄读选项端点（`repair:read`，仅 `id`/`name`） | Owner（2026-12-06 已裁定） | 正文「决策」表第 2 行 + `## Core Update` 第 3 项 | **已锁定**；R4/R6 验收 |
| `ui.md` §3.25 的「网点管理员可见」判为文档缺陷、随本单修正 | Owner（2026-12-06 已裁定） | 正文「决策」表第 3 行 | **已锁定**；R7 断言旧口径清零 |
| 选项端点 `id` 口径 = `users.id`（非 `iam_sub`） | Architect | `repair_service.go:141-170` 的 `resolveTechnicianTenant` / `localUserIDBySub` 同时接受两者；现有下拉已用 `users.id` 且线上可用 | **已锁定**（保持既有行为，不扩大变更面） |
| 不拆分为多个 Issue | Architect | 权限重绑是**一次原子变更**：只改前端 → 后端仍越权（负例仍 FAIL）；只改后端 → #2229 转派下拉空（用户可见回归）。任何拆分都会留下一个破损中间态 | **已锁定**；本单按 C1→C2→C3/C4/C5/C6→C7→C8 顺序实现，R1–R8 一次验收 |
| UI 静态豁免（UI static exemption） | Architect（登记 Owner 授权范围：仅「前端接线」断言） | `frontend-pc` 无组件测试运行器（`menuPermissions.test.js:1` 原文），先例 #2546 R16（`node --test` 跑 PC 纯函数）；R5/R6 的**语义**由 `node --test` 真实执行，只有「`App.jsx` 引用同一常量」「下拉 `value` 取 `id`」两条接线用源码结构断言 | **已锁定**；`## Evidence Types` 已声明 `evidence_type: static` |
| 正文端点写法规范化（§0.1） | Architect | 端点门禁（`#2946`）会把正文与计划一起判红；新端点注册前无法通过注册表校验，先例 `docs/evidence/2955/plan.md` / `2951/plan.md` | **已锁定**；需求文字零改动 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3123.sh r1 > docs/evidence/3123/R1-archive-denied.txt` | `docs/evidence/3123/R1-archive-denied.txt` | exit 0；首行 provenance；含 `MEMBER_INVITE_BIT=30`、`SITE_ADMIN_HAS_MEMBER_INVITE=0`、`SITE_MEMBER_HAS_MEMBER_INVITE=0`、`MERCHANT_ADMIN_HAS_MEMBER_INVITE=1`、`ARCHIVE_DENIED_40305=2`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | `site_admin` 或 `site_member` 未被 `403/40305` 拒绝（`ARCHIVE_DENIED_40305<2`）、或为通过用例新增 bit（`MEMBER_INVITE_BIT!=30`）→ 失败 | dev |
| R2 | `bash scripts/verify-3123.sh r2 > docs/evidence/3123/R2-archive-allowed.txt` | `docs/evidence/3123/R2-archive-allowed.txt` | exit 0；含 `ARCHIVE_ALLOWED_NON_403=2`、`ARCHIVE_ALLOWED_5XX=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | `merchant_admin` 或平台角色被拒（`<2`）、或请求落到 5xx → 失败 | dev |
| R3 | `bash scripts/verify-3123.sh r3 > docs/evidence/3123/R3-route-wiring.txt` | `docs/evidence/3123/R3-route-wiring.txt` | exit 0；含 `ARCHIVE_MEMBER_INVITE_GUARDED=5`、`ARCHIVE_INSTRUMENT_GUARD_LEFT=0`、`OPTIONS_REPAIR_READ_GUARDED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一档案路由仍挂 `instrument:read`/`instrument:update`（`ARCHIVE_INSTRUMENT_GUARD_LEFT>0`）或漏挂守卫（`<5`）→ 失败 | dev |
| R4 | `bash scripts/verify-3123.sh r4 > docs/evidence/3123/R4-options-contract.txt` | `docs/evidence/3123/R4-options-contract.txt` | exit 0；含 `OPTIONS_STATUS=200`、`OPTIONS_KEY_SET_OK=1`、`OPTIONS_DEFAULT_ACTIVE_ONLY=1`、`OPTIONS_SITE_MEMBER_STATUS=403`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 返回多余字段（`bio`/`photo`/`experience`/`tenant_id`）、或默认返回 inactive 行、或 `site_member` 拿到 200 → 失败 | dev |
| R5 | `bash scripts/verify-3123.sh r5 > docs/evidence/3123/R5-frontend-access.txt` | `docs/evidence/3123/R5-frontend-access.txt` | exit 0；含 `MENU_SITE_ADMIN_ALLOWED=0`、`MENU_SITE_MEMBER_ALLOWED=0`、`MENU_MERCHANT_ADMIN_ALLOWED=1`、`PROTECTED_ROUTE_WIRED=2`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 菜单对 `site_admin` 仍放行（`=1`）、或 `App.jsx` 菜单/路由任一未引用共享常量（`PROTECTED_ROUTE_WIRED<2`）→ 失败 | dev |
| R6 | `bash scripts/verify-3123.sh r6 > docs/evidence/3123/R6-reassign-dropdown.txt` | `docs/evidence/3123/R6-reassign-dropdown.txt` | exit 0；含 `REASSIGN_OPTIONS_CALLS=1`、`REASSIGN_ARCHIVE_CALLS=0`、`REASSIGN_VALUE_FIELD_OK=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 转派仍读档案端点（`REASSIGN_ARCHIVE_CALLS>0`）→ #2229 下拉空回归；`value` 仍取 `user_id` → 失败 | dev |
| R7 | `bash scripts/verify-3123.sh r7 > docs/evidence/3123/R7-docs.txt` | `docs/evidence/3123/R7-docs.txt` | exit 0；含 `UI_DOC_OLD_CLAUSE=0`、`UI_DOC_NEW_CLAUSE=1`、`PERM_MENU_ROW=1`、`API_GUARD_DOC=1`、`RS13_MERCHANT_ONLY=1`、`P08_VISIBILITY=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 旧口径文本仍存在（`UI_DOC_OLD_CLAUSE>0`）或任一文档未落字 → 失败 | dev |
| R8 | `bash scripts/verify-3123.sh r8 > docs/evidence/3123/R8-build.txt` | `docs/evidence/3123/R8-build.txt` | exit 0；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | 2 个 token 全为期望值 | 任一包编译失败（含未同步的调用点）→ 失败 | dev |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | test | 真实注册表 + 真实角色模板算出的位图，打真实 `RequireCusPerm("member:invite")`（不连库） |
| R2 | test | 同上，正例（含 #1964 平台角色旁路） |
| R3 | static | 生产 `backend/main.go` 注册行逐行解析（路由层接线；`#2586`/`#2587` 同口径先例） |
| R4 | test | 一次性测试库 + 真实 `Options` handler（生产入口） |
| R5 | static | `node --test` 真实执行生产常量与 `checkPermission` + `App.jsx` 引用计数（PC 无组件测试运行器，见 Decision Lock「UI 静态豁免」） |
| R6 | static | `MerchantRepairList.jsx` / `api.js` 源码结构断言（改动为数据源接线，无独立渲染路径；Decision Lock 已登记豁免） |
| R7 | static | 文档文本断言（口径行） |
| R8 | build | `go build ./...` + `-run '^$'` 编译冒烟 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3123/R1-archive-denied.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R2-archive-allowed.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R3-route-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R4-options-contract.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R5-frontend-access.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R6-reassign-dropdown.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R7-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3123/R8-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `site_admin` 侧栏出现「维修师档案」并可读写档案 | `site_admin`/`site_member` 持 `instrument:read`/`instrument:update` | 维修师档案（商户级人员管理）被错误绑定到乐器域权限 | 无「菜单权限码 == 域归属」断言 | `App.jsx:384`、`App.jsx:755`、`main.go:462-467` | 路由 + 菜单门控 | R1 `SITE_ADMIN_HAS_MEMBER_INVITE=0` + `ARCHIVE_DENIED_40305=2` | R1/R3/R5 三行固定位图真值与接线 |
| 仅隐藏菜单仍可直接访问 | URL 直输 `/technician-profiles` | 前端 `ProtectedRoute` 与后端 `RequireCusPerm` 都用同一错误权限码 | 只验证「菜单不可见」 | `App.jsx:755`、`main.go:462` | 路由守卫 + 后端门控 | R1 负例（403/40305）+ R5 `MENU_SITE_ADMIN_ALLOWED=0` | R3 断言 5 个端点逐个挂 `member:invite` |
| 收紧后端后 #2229 转派下拉变空 | 网点管理员打开「待报价 → 转派」 | 转派下拉复用档案列表端点（同一权限码） | 无「转派数据源独立于档案页权限」断言 | `MerchantRepairList.jsx:146`、`:349` | 数据源解耦（窄读选项端点） | R6 `REASSIGN_ARCHIVE_CALLS=0` + R4 `OPTIONS_STATUS=200` | R4/R6 两行固定选项端点契约与下取值 |
| 选项端点把档案字段一起吐出去 | 直接复用了 `List` 的返回投影 | 窄读端点未做字段裁剪 | 无「键集合恰好等于 {id,name}」断言 | `technician_profile.go:118-127`（`List` 投影） | handler 投影 | R4 `OPTIONS_KEY_SET_OK=1` | R4 断言键集合为集合相等而非「包含」 |
| 误判为「产品规则变更」而反复二选一 | 把 `ui.md:3317` 当既有口径 | 错误权限绑定被写进核心文档，形成自我确认 | 无「文档权限码 == 域归属」检查 | `ui.md:3317`、`permissions.md §5.1` | 文档口径 | R7 `UI_DOC_OLD_CLAUSE=0` | R7 断言旧口径文本清零 + 新口径落字 |
| 权限表与实际菜单漂移（缺行） | 新增菜单未同步 `permissions.md §5.1` | 菜单表是手工维护清单 | 无「菜单项必须在 §5.1 有行」断言 | `permissions.md:280-311` | 文档 | R7 `PERM_MENU_ROW=1` | R7 断言该菜单行存在 |
| 菜单与路由权限码各写一份、日后漂移 | 两处分别写字面量 | 同一语义两个字面量副本 | 无「菜单与路由共用同一常量」断言 | `App.jsx:384`、`App.jsx:755` | 前端配置 | R5 `PROTECTED_ROUTE_WIRED=2` | 抽出 `TECHNICIAN_PROFILES_PERMISSION` 单一常量 |
| 为「更干净」新增 `technician:manage` bit 而引入迁移 | 审美驱动重构 | 未复用既有语义位 | 无「不新增 bit」断言 | `permission_registry.go:120`（bit 30 已存在） | 权限位选择 | R1 `MEMBER_INVITE_BIT=30` | Decision Lock 锁定 A 方案 + R1 断言位码 |

## Out of Scope

- 不新增 `cus_perm` bit（不用 `technician:manage`）、不新增/修改数据库迁移与模型（Owner 决策 A）。
- 不改 `backend/handlers/technician_profile.go` 的 `Create`/`Update`/`SetStatus`/`UploadPhoto` 业务逻辑（只把 `List` 的作用域解析抽成共享函数，行为零变化）。
- 不改 `backend/handlers/repair_service.go` 的 `Reassign`（#2229 转派逻辑与授权不变）。
- 不改 `namespace_admin` / `system_admin` / `platform_staff` 的可访问性（`RequireCusPerm` 的 `isSystemLevelRole` 旁路与 `ProtectedRoute` 的 `isSystemLevelRole` 判定保持原样，R2 只做不回归断言）。
- 不改 `frontend-pc/src/pages/System/TechnicianProfiles.jsx` 页面内部逻辑（本次只改进入权限与转派数据源）。
- 不改移动端（`frontend-mobile`）任何文件：`/api/common/repair-technicians`（顾客侧列表）与档案管理权限无耦合。
- 不跑全量 `go test ./...` / `npm run build`：全量归 pre-ready P5 baseline 差分与批次 gate（R8 只做 `go build ./...` + `-run '^$'` 编译冒烟）。
- 不处理 `docs/spec/permissions.md` 其它菜单缺失行（§5.1 全表对齐另立 Issue），本单只补 `/technician-profiles` 一行。

## Files（变更文件清单）

- `backend/main.go`
- `backend/handlers/technician_profile.go`
- `backend/middleware/technician_guard_3123_test.go`
- `backend/handlers/technician_options_3123_test.go`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/tests/technicianProfilesAccess-3123.test.mjs`
- `scripts/verify-3123.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/permissions.md`
- `docs/spec/api/api.md`
- `docs/cases/repair-service.md`
- `docs/cases/user-management.md`
- `docs/evidence/3123/plan.md`
- `docs/evidence/3123/R1-archive-denied.txt`
- `docs/evidence/3123/R2-archive-allowed.txt`
- `docs/evidence/3123/R3-route-wiring.txt`
- `docs/evidence/3123/R4-options-contract.txt`
- `docs/evidence/3123/R5-frontend-access.txt`
- `docs/evidence/3123/R6-reassign-dropdown.txt`
- `docs/evidence/3123/R7-docs.txt`
- `docs/evidence/3123/R8-build.txt`
- `docs/evidence/3123/evidence.json`
- `docs/evidence/3123/pre-ready-3123.json`

### Dependencies

无

### Workload

- Size: L
- Basis: 实现/测试文件 9 个（后端 4 + 前端 5）+ 文档 5 份 + 证据生成器 1 个 + 8 条证据产物；跨后端路由/中间件/前端配置/文档 4 层；无 migration、无外部依赖
- Confidence: high

### 证据采集顺序（dev 注意）

每个 `rN` 模式的产物由命令自带的 `>` 重定向落盘；`verify_lib_finish` 会对账**全部**合同行，因此第一轮依次跑 r1→r8 时前面的产物会以 `RESULT: FAIL` 收尾（兄弟产物尚未落盘）。**产物齐备后按同一顺序再跑一整轮**，8 份产物才全部以 `RESULT: PASS` 收尾。全套 `go` 命令经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令），不跑全量套件。

