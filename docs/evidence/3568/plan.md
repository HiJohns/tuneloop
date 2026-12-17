## Accepted Plan (Rev 1)

Issue: #3568 — [Feature][Perm] 库存监控仅对网点管理员/商户管理员开放；库管工作台保留给网点员工，并修正 site_member 权限模板/文档漂移
Checks-Index: v1

Tags: code:go, code:js, api-contract, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:M,enhancement" --files "backend/services/role_templates.go,backend/middleware/inventory_role.go,backend/handlers/api.go,backend/handlers/instrument.go,backend/handlers/instrument_import.go,backend/main.go,backend/services/role_templates_3568_test.go,backend/middleware/inventory_role_3568_test.go,backend/handlers/inventory_access_3568_test.go,backend/inventory_routes_3568_test.go,backend/handlers/instrument_list_pricing_2528_test.go,backend/handlers/instrument_list_price_2537_test.go,backend/handlers/asset_detail_2529_test.go,frontend-pc/src/utils/businessRole.js,frontend-pc/src/config/menuPermissions.js,frontend-pc/src/App.jsx,frontend-pc/src/pages/InstrumentStock.jsx,frontend-pc/src/pages/admin/instrument/List.jsx,frontend-pc/src/pages/admin/instrument/Detail.jsx,frontend-pc/src/pages/admin/instrument/Form.jsx,frontend-pc/tests/inventoryAccessGate-3568.test.mjs,scripts/migrate-3568-site-member-cusperm.sh,scripts/tests/test_migrate_3568.sh,scripts/verify-3568.sh,docs/spec/permissions.md,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/spec/features.md,docs/cases/instrument.md,docs/cases/cases.md,docs/evidence/3568/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` / `enhancement` 为流程/规模标签，非任务特征（登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；构建与测试证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md` 与用例 `docs/cases/instrument.md`、`docs/cases/cases.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `5711ec142`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | 库存监控菜单 `/site/stock` 仅要 `cusPermCodes: ['instrument:read']`；路由 `/site/stock` 与 `/site/stock/:id` 的 `ProtectedRoute` 无任何 `requiredPermission`，只检查登录 | `frontend-pc/src/App.jsx:418,751-752`；`frontend-pc/src/components/ProtectedRoute.jsx:88-151` |
| 2 | 库管工作台 `/warehouse` 菜单/路由需要 `instrument:read`/`instrument:update`（`checkPermission` 对 cus 码为 OR），`site_member` 两码都有；仓库端点（`/api/warehouse` 下各路由）未加额外 cusPerm/角色守卫 | `frontend-pc/src/App.jsx:430,794`；`frontend-pc/src/config/menuPermissions.js:34-62`；`backend/main.go:726-731` |
| 3 | `role_templates.go` 的 `site_member` 实际含 `instrument:delete`（14 码：create/read/update/delete/maintain + repair:start/complete/accept + media upload/delete + order/create/read/update + audit_log）；`merchant_staff`（文档定义为员工集合 + repair:read）也含 `instrument:delete`；`site_admin`/`merchant_admin` 含 `instrument:delete` 与 `instrument:price` | `backend/services/role_templates.go:46-72` |
| 4 | 文档漂移：`docs/spec/permissions.md` §4.1 写 site_member「11 码、无 delete/price」，但 §4.1 的 11 码又含 delete/media_delete；§4.2 矩阵把 site_member/site_admin 的 delete、site_member/site_admin 的 media_delete、各角色 repair:* 与模板实际值不一致；`docs/spec/permissions.md:155-190` 的端点表未覆盖库存/丢失/租金/定价读端点 | `docs/spec/permissions.md:64-68,230-287,155-190`；实比对 `backend/services/role_templates.go` |
| 5 | 库存监控页 `isManagerLike = hasCusPerm('instrument:delete')` 决定价格列/空状态范围/导出字段裁剪；sitemember 持有 delete 位因而显示价格列与删除/丢失恢复动作；批量设价前端已按 businessRole `merchant_admin`/`site_admin` 隐藏（#2710），后端 `RequireRole("ADMIN","OWNER","site_admin")` | `frontend-pc/src/pages/InstrumentStock.jsx:56-82,167-200,220-232,495-503`；`frontend-pc/src/utils/businessRole.js:50-78`；`backend/main.go:577` |
| 6 | `GET /api/instruments` 不论角色都返回 `base_daily_rate`、`pricing`、`resolved_daily_rate`、`deposit`、`deposit_reduced`、`overdue_daily_fee`，且把 `instrument.Pricing` 合并进 `specifications[0]`；`GET /api/instruments/:id` 也返回 `base_daily_rate`/`total_price`/`pricing`；导出裁剪 `canSeeExportPriceFields` 依 `instrument:delete` 位（旧 token/关系快照仍可能带该位） | `backend/handlers/api.go:580-665`；`backend/handlers/api.go:140-165`；`backend/handlers/instrument_import.go:24-45,248-251` |
| 7 | 写路径：`POST /api/instruments`、`PUT /api/instruments/:id` 接受 `pricing`/`base_daily_rate`/`total_price`/`deposit`/`deposit_reduced_enabled`/`deposit_reduced`；导入族端点只要求 `instrument:create`（site_member 有）；`DELETE /api/instruments/:id`、`DELETE /api/instruments/batch` 只校验 `instrument:delete`；`POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore` 与 `/api/instrument-loss` 及其详情端点只用 `instrument:update`/`instrument:read`；库存管理端点组 `inventoryRequired` 无任何权限/角色中间件 | `backend/handlers/instrument.go:53-94,436-480,601-640,727-780`；`backend/main.go:400,404-408,424-426,442-448,563-570` |
| 8 | 业务角色唯一判据来自 JWT `GetBusinessRole`（`merchant_admin`/`site_admin`/`site_member`/`system_admin`/`platform_staff`/`customer`），前端业务角色只读缓存 `readCachedBusinessRole`（#2686）；系统级角色按 #1964/#2008 对 cusPerm 门控与路由有既有放行 | `backend/middleware/iam.go:624-677`；`frontend-pc/src/utils/businessRole.js:1-115`；`docs/spec/permissions.md:28-70,188-200` |
| 9 | 启动时会对全部 `AllRoleTemplates` 执行 `SyncRoleTemplateCusPerm` 同步角色模板 cus_perm；但创建/激活/网点调动等路径还会通过 `SetUserCustomerPermissions` 把模板位写入 `user_org_relations` 级 cus_perm，IAM 生效值 = org ∪ relation ∪ override ∪ role，仅改模板不能清除存量用户级快照中的 `instrument:delete` 位 | `backend/main.go:1319-1355`；`backend/handlers/user_staff.go:808-818,960-970,1164-1174`；`backend/handlers/confirmation_session.go:575-582`；`backend/services/bulk_import_accounts.go:322-327`；`scripts/migrate.sh:1-22,540-570` |
| 10 | 既有相关测试：`instrument_list_pricing_2528_test.go`、`instrument_list_price_2537_test.go`、`asset_detail_2529_test.go` 用无 role 的 `setupTestRouter`/直接 handler 断言价格字段存在（修后非管理角色应不可见，需夹具补管理角色上下文）；`instrument_export_fields_2579_test.go` 的 staff/admin 断言可沿用（改为业务角色判据后 actor 角色仍对应 false/true）；`instrument_read_guard_2587_test.go` 断言 pricing/pricing-v2 挂 `instrument:read`，本单在其上追加管理角色守卫 | `backend/handlers/order_test.go:26-40`；`backend/handlers/instrument_list_pricing_2528_test.go:71-110`；`backend/handlers/instrument_list_price_2537_test.go:20-50`；`backend/handlers/asset_detail_2529_test.go:82-115`；`backend/handlers/instrument_export_fields_2579_test.go:260-320`；`backend/instrument_read_guard_2587_test.go:25-75` |

## 变更设计（实现前锁定）

### D1 统一管理角色判据与角色模板修正（后端）

- `backend/services/role_templates.go`：
  - `site_member.CusPermCodes` 移除 `"instrument:delete"`；保留 `instrument:create/read/update/maintain`、`repair:start/complete/accept`、`instrument:media_upload/media_delete`、`order:create/read/update`、`audit_log:read`（13 码）。
  - `merchant_staff.CusPermCodes`（文档定义 = 网点员工集合 + `repair:read`）同步移除 `"instrument:delete"`（保留 `repair:read`，14 码）。
  - `site_admin` / `merchant_admin` 保持含 `instrument:delete` 与 `instrument:price`；`repair_technician` 不变。
  - 文档口径同步：`docs/spec/permissions.md` §4.1/§4.2 按上述实际模板修正数量、逐码矩阵（含 repair:start/complete/accept、repair:read、media_delete 等既有漂移行），并新增「库存监控能力仅 `merchant_admin`/`site_admin`」与「存量 IAM cus_perm 迁移」小节。
- 新增 `backend/middleware/inventory_role.go`（单一判据，不散落字符串比较）：
  - `InventoryManagerRoles = []string{merchant_admin, site_admin}`；`IsInventoryManager(ctx)` 用 `GetBusinessRole(ctx)` 白名单判定并 fail-closed（未知/空角色 → false）。
  - `CanViewInstrumentPrice(ctx)` = `IsInventoryManager(ctx)` 或业务角色为 `system_admin`/`platform_staff`（保留 #2579/#1964 既有系统级读口径；写入口仍走管理角色/既有路由守卫）。
  - 路由写守卫复用既有 `middleware.RequireRole("ADMIN", "OWNER", "site_admin")`（与 #2710 批量定价同一口径，基于 IAM 关系角色 `OWNER`/`ADMIN`；site_member=STAFF、merchant_staff=STAFF、技师=STAFF 均不通过；不依赖旧 JWT 里的 cus_perm 位）。
- 路由守卫（`backend/main.go`，保留既有 `RequireCusPerm` 作为第二层，不删除：
  - `DELETE /api/instruments/:id`、`DELETE /api/instruments/batch`：追加 `middleware.RequireRole("ADMIN", "OWNER", "site_admin")`。
  - `POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore`、`GET /api/instrument-loss`、`GET /api/instrument-loss/:id`：追加同一管理角色守卫。
  - `GET /api/instruments/:id/pricing`、`GET /api/instruments/:id/pricing-v2`：追加同一管理角色守卫（`instrument:read` 保留）。
  - 导入族 `POST /api/instruments/import`、`GET /api/instruments/import/template`、`GET /api/instruments/batch-import/template`、`POST /api/instruments/batch-import`、`POST /api/instruments/batch-import/preview`、`POST /api/instruments/batch-import/media`：追加同一管理角色守卫（保留 `instrument:create`）。
  - `inventoryRequired` 组（`GET /api/merchant/inventory`、`POST /api/merchant/inventory/transfer`、`GET /api/merchant/inventory/transfers`、`GET /api/inventory/rent-setting`、`PUT /api/inventory/rent-setting/batch`）：组级 `Use(middleware.RequireRole("ADMIN", "OWNER", "site_admin"))`。
  - `PUT /api/instruments/batch-pricing` 既有 `RequireRole("ADMIN", "OWNER", "site_admin")` 保持不变并以测试锁定。
  - `/api/warehouse/*` 路由**不改**（`GET /api/warehouse/orders`、`PUT /api/warehouse/orders/:id/shipping`、`PUT /api/warehouse/orders/:id/return-inspect` 等继续对登录用户开放，site_member 可用）。

### D2 库存监控读/写收口（后端 handler）

- `backend/handlers/api.go::GetInstruments`（`GET /api/instruments`）：请求级计算 `canViewPrice := middleware.CanViewInstrumentPrice(ctx)`。
  - `false` 时响应**不含**价格字段：`base_daily_rate`、`pricing`、`resolved_daily_rate`、`deposit`、`deposit_reduced`、`overdue_daily_fee`；同时**跳过**把 `instrument.Pricing` 合并进 `specifications[0]`（防止经 specs 泄漏价格）；非价格字段（id/sn/category_name/level/site_name/status/images/thumbnail/properties/stock/specifications 等）与分页/筛选/数据范围行为不变。
  - `true` 时响应字段与现有完全一致（含价格字段与既有 specs 兼容合并）；`system_admin`/`platform_staff` 属可读价格角色，保持既有全量读语义。
- `backend/handlers/api.go::GetInstrumentByID`（`GET /api/instruments/:id`）：`!CanViewInstrumentPrice(ctx)` 时不返回 `base_daily_rate`、`total_price`、`pricing`（也不计算 fallback pricing）；其余字段/媒体/关联订单摘要保持。
- `backend/handlers/instrument_import.go::canSeeExportPriceFields` 改为调用 `middleware.CanViewInstrumentPrice(ctx)`（删除对 `cusPerm` 位与 `instrument:delete` 的依赖）；`GET /api/instruments/export` 的非管理角色价格三列裁剪与前端选择器同口径，且旧 token 即使带 `instrument:delete` 位也被 role 判据裁剪。
- 写收口：`backend/handlers/instrument.go::CreateInstrument`（`POST /api/instruments`）与 `UpdateInstrument`（`PUT /api/instruments/:id`）在 `ShouldBindJSON` 之后、任何 DB 写入之前检查：若 `!middleware.IsInventoryManager(ctx)` 且请求任一价格字段非空（`Pricing != nil`、`BaseDailyRate != nil`、`TotalPrice != nil`、`Deposit != nil`、`DepositReducedEnabled != nil`、`DepositReduced != nil`）→ HTTP 403 `code=40300`、不落库；不带价格字段的普通编辑/创建仍允许（site_member 保留 `instrument:create/update` 的乐器档案能力）。免费字段兼容：非管理角色不传价格字段时不改变既有价格（Update 不触碰 price 列）。
- 不新增端点；不修改 DB 模型/迁移；不改 `/api/warehouse/*`、`/api/orders/*`、`/api/user/*`。

### D3 存量 IAM cus_perm 处理/迁移方案

- 角色模板更新由启动时的 `SyncRoleTemplateCusPerm` 自动写回 IAM role-template；但历史上经 `SetUserCustomerPermissions` 落到的用户-组织级 relation cus_perm 仍可能带 `instrument:delete`（IAM 生效值 OR 关系）。
- 新增 `scripts/migrate-3568-site-member-cusperm.sh`（幂等、默认 dry-run）：
  - 仅针对 `site_member`/`merchant_staff` 目标账号：清除位 3（`instrument:delete`，mask `1<<3`），**保留其余所有位**（按 `new = old & ~8` 计算）；已是清除态 → `ACTION=SKIP`。
  - 默认 dry-run（`DB_WRITES=0`）；`--fixture FILE|-` 离线模式（每行 `uid|email|cus_perm`，沿用 `scripts/migrate.sh` 的 `|` 分隔、空字段不折叠、字段数≠3 或非数字 cus_perm → `BAD_ROW=1`/exit 3、零写入；`--fixture` 与 `--yes` 互斥）；`--yes --confirm-rows N` 才写 IAM，`N` 必须等于计划更新数（否则 `APPLY_CONFIRM_MISMATCH=1`/exit 2/零写入）；I/O 失败逐条报错并 `RESULT: FAIL`。
  - 运行说明与清理命令写入 `docs/spec/permissions.md`「存量 IAM cus_perm 迁移」小节；该脚本不在部署/启动时自动执行（生产/预生产写 IAM 需 Owner 确认）。
- 双保险：即使存量 relation 位或旧 token 仍带 `instrument:delete`，所有库存监控能力已由 D1 角色守卫 + D2 `CanViewInstrumentPrice` 拦截，不产生越权（R2 token `STAFF_STALE_DELETE_BIT_INERT=1` 验证）。

### D4 前端入口与页面（PC）

- `frontend-pc/src/utils/businessRole.js`：新增导出 `INVENTORY_MANAGER_ROLES = Object.freeze(['merchant_admin', 'site_admin'])`、`isInventoryManagerRole(role)`（复用 `normalizeBusinessRole`，null/空/未知 → false）；`BATCH_PRICING_ROLES` 保持同集合（或指向同一 frozen 数组），`canBatchPriceRole` 复用新谓词，既有导出/测试不变。
- `frontend-pc/src/config/menuPermissions.js`：从 `businessRole.js` 引入 `INVENTORY_MANAGER_ROLES`，导出 `INVENTORY_STOCK_PERMISSION = { businessRoles: [...INVENTORY_MANAGER_ROLES] }`（菜单与路由共用同一常量，禁止两处各写一份）。
- `frontend-pc/src/App.jsx`：
  - `/site/stock` 菜单项 permission 改为 `INVENTORY_STOCK_PERMISSION`；`/site/stock` 与 legacy `/site/stock/:id` 路由 `ProtectedRoute` 加 `requiredPermission={INVENTORY_STOCK_PERMISSION}`。非管理角色菜单不可见、直输 URL 显示权限不足；`system_admin`/`platform_staff` 的系统级路由旁路（#2008）不在本单修改，但菜单治理集不含 `/site/stock`（`getNamespaceAdminMenuKeys` 不变）。
  - `/warehouse` 菜单与路由**不改**（继续 `instrument:read`/`instrument:update`，site_member 可见可用）。
- `frontend-pc/src/pages/InstrumentStock.jsx`：`isManagerLike` 改为 `isInventoryManagerRole(businessRole)`（复用 `readCachedBusinessRole()`，删除 `hasCusPerm('instrument:delete')` 代理）；价格列、非管理状态范围（`exclude_status`）、导出字段裁剪随该判据；页面在非管理角色不可进入，操作按钮保留既有 cusPerm 门控（管理员模板均持有）。
- `frontend-pc/src/pages/admin/instrument/List.jsx`：删除/批量删除/导入按钮增加 `isInventoryManagerRole` 条件（在既有 `PermissionGate` 外再包管理角色，旧 token 带 delete 位也不显示「可见必 403」）；编辑/上架/下架等站点员工能力保留 `instrument:update` 门控；`isSiteLevelRole` 既有语义不改。
- `frontend-pc/src/pages/admin/instrument/Detail.jsx`：非管理角色不调用 `GET /api/instruments/:id/pricing-v2`；页头摘要过滤掉价格相关项（`daily_rate`/`overdue_daily_fee`/`deposit`/`deposit_reduced`/`total_price`，保留「加入日期」）；不渲染「价格策略」tab/编辑控件；删除按钮仅管理角色渲染；其他 tab 保留。
- `frontend-pc/src/pages/admin/instrument/Form.jsx`：`hasPricePerm` 改为 `isInventoryManagerRole(businessRole)`（创建与编辑模式一致）；提交 `formData` 仅管理角色携带价格字段（`base_daily_rate`/`total_price`/`deposit`/`deposit_reduced_enabled`/`deposit_reduced`/`pricing`），非管理角色省略这些键，避免触发后端 403 且保留既有定价。
- `frontend-pc/src/pages/WarehouseManagement.jsx` 不改（库管工作台保留给 site_member）。

### D5 测试与证据

- 新增 `backend/services/role_templates_3568_test.go`：断言 `site_member`/`merchant_staff` 不含 `instrument:delete`、保留 13/14 码清单与 `instrument:create/read/update/maintain`、`site_admin`/`merchant_admin` 仍含 delete/price、`repair_technician` 不变；输出合同 token。
- 新增 `backend/middleware/inventory_role_3568_test.go`：`GetBusinessRole` 每种身份下 `IsInventoryManager`/`CanViewInstrumentPrice` 真值表、空/未知角色 fail-closed；`RequireRole` 对 staff/merchant_staff/repair_technician/merchant_admin/site_admin 的 HTTP 403/放行。
- 新增 `backend/handlers/inventory_access_3568_test.go`（`testfixtures.SetupTestDB(t)` + `seed*/setup*` + `t.Cleanup`；禁止自建连接/DDL/TRUNCATE）：
  1. 列表：`site_member`（并故意注入旧 `instrument:delete` cusPerm 位 + `Role: STAFF`）调用 `GET /api/instruments` → 价格六键不出现、非价格字段齐全；`site_admin`/`merchant_admin` 调用 → 六键与既有值一致。
  2. 详情：`site_member` `GET /api/instruments/:id` → `base_daily_rate`/`total_price`/`pricing` 不出现；管理员出现。
  3. 写：`site_member` `POST /api/instruments`/`PUT /api/instruments/:id` 带任一价格字段 → 403/40300 且 DB 价格不变；不带价格字段 → 200 且 DB 价格不变；管理员带价格 → 200 落库。
  4. 导出：`site_member`（含旧 delete 位）导出 → 表头无价格三列；管理员 → 有价格三列。
  5. 仓库/路由静态：管理角色守卫覆盖 D1 所列端点（允许保留既有守卫）；`/api/warehouse/*` 路由行未加管理角色守卫（site_member 保持可达）。
- 新增 `backend/inventory_routes_3568_test.go`（package main，读 `main.go` 源码静态断言，沿用 `instrument_route_guard_2586_test.go` 风格）：逐条断言上述路由含 `middleware.RequireRole("ADMIN", "OWNER", "site_admin")` 且 `inventoryRequired` 组有 `Use`；断言 `/warehouse` 端点行不含该管理角色守卫；断言 `PUT /api/instruments/batch-pricing` 行保留既有管理角色守卫。
- 更新既有测试夹具：`backend/handlers/instrument_list_pricing_2528_test.go`、`backend/handlers/instrument_list_price_2537_test.go`、`backend/handlers/asset_detail_2529_test.go` 的 list/detail 调用改为注入管理员业务角色上下文（`site_admin`），保持其价格字段断言针对库存监控管理页；`instrument_export_fields_2579_test.go` 沿用（staff/admin actor 角色映射仍为 site_member/site_admin，按角色判据结果不变）；`instrument_read_guard_2587_test.go` 的 `instrument:read` 断言保持并新增路由测试覆盖管理角色守卫；若其它既有测试因价格字段裁剪失败，只有测试上下文缺角色时补管理角色夹具，不改行为期望。
- 新增 `frontend-pc/tests/inventoryAccessGate-3568.test.mjs`（`node --test` 纯函数 + 源码静态接线）：
  - `INVENTORY_MANAGER_ROLES` 恰为 `merchant_admin`/`site_admin`；`isInventoryManagerRole` 对 merchant_admin/site_admin 为 true，对 site_member/repair_technician/merchant_staff/customer/platform_staff/system_admin/空/null/未知/大小写归一为期望；
  - `checkPermission(INVENTORY_STOCK_PERMISSION, ...)`：merchant_admin/site_admin 可见，site_member/repair_technician/merchant_staff/customer/platform_staff/system_admin 不可见；
  - `WAREHOUSE` 既有 `{cusPermCodes:['instrument:read','instrument:update']}`：site_member 与管理员均可见（保持）；
  - 源码断言：`App.jsx` 的 `/site/stock` 菜单与 `/site/stock`、`/site/stock/:id` 路由均使用 `INVENTORY_STOCK_PERMISSION`；`/warehouse` 菜单/路由保持既有权限；`menuPermissions.js` 导出常量且不复制角色字符串；朴素实现对照（`businessRoles` 放行全部角色）与真实实现可区分。
- 新增 `scripts/migrate-3568-site-member-cusperm.sh` 与 `scripts/tests/test_migrate_3568.sh`（离线 fixture 测试：正常清除/幂等 skip/坏行 exit 3/`--yes` 缺 `--confirm-rows`/`--fixture`+`--yes` 互斥；不连真实 IAM）。
- 新增 `scripts/verify-3568.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3568`，末行 `verify_lib_finish 3568`；r1–r6 逐行生成对应 `docs/evidence/3568/R*.txt`；Go 定向测试经 `go-test-guard.sh` 并用 `-run` 精确到本单测试，重命令经 `heavy-run.sh --scope host`，PC build/ESLint 经 heavy wrapper；不跑全量 `go test ./...`/`npm run smoke`。
- 文档：更新 `docs/spec/permissions.md`（§3.2.1 操作/端点权限、§4.1/§4.2 全角色实际模板与矩阵、§5.1 菜单 `/site/stock` 业务角色与 `/warehouse` 保留、存量迁移 runbook）、`docs/spec/ui/ui.md`（§2.20.1 库存监控角色范围/价格列与详情/表单隐藏规则/库管工作台保留）、`docs/spec/api/api.md`（`GET /api/instruments`、`GET /api/instruments/:id` 条件价格字段、价格写入口 403、管理角色端点守卫、导出角色裁剪）、`docs/spec/features.md`（库存监控角色职责）、`docs/cases/instrument.md`（I-00 角色/入口/操作表）、`docs/cases/cases.md`（菜单角色可见性注记）。

## Core Update

[Core Update Required] —— 以下核心文档与用例需与权限模型/接口/页面新口径同步（文档先行更新后落代码）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/permissions.md` | §3.2.1 写「丢失/恢复 instrument:update」「批量设价 RequireRole」「导出价格列需 instrument:delete」；§4.1 site_member 11 码含 delete/media_delete 与实际模板 14 码不符；§4.2 多行与模板不符；§5.1 无 `/site/stock` 菜单行；无存量 IAM 迁移说明 | §3.2.1 增加「库存监控仅 `merchant_admin`/`site_admin`」「删除/丢失恢复/库存管理/定价读取端点管理角色守卫」「价格字段条件输出」「warehouse 保留 site_member」；§4.1/§4.2 按 `role_templates.go` 实际模板修正（site_member/merchant_staff 移除 `instrument:delete`，列出完整码数与矩阵，补 repair:* / media_delete / repair:read 行）并补 merchant_staff 说明；新增 §4.4「`/site/stock` 管理角色白名单 + 存量 IAM cus_perm 迁移」runbook（启动模板同步 + 迁移脚本用法 + 角色守卫兜底）；§5.1 补 `/site/stock` 行与 `/warehouse` 保留说明 | 权限矩阵是权威；旧文与实际模板/新守卫/前端入口矛盾会产生再次漂移 |
| `docs/spec/ui/ui.md` | §2.20.1 仅写库存监控页列/操作，未写页面级角色门控；价格列可见性写 `hasCusPerm('instrument:delete')`；未写详情/表单非管理角色隐藏规则；未区分库存监控与库管工作台角色职责 | §2.20.1 增补：`/site/stock` 菜单/路由仅 `merchant_admin`/`site_admin` 可见（site_member/技工/直属员工/顾客隐藏，`system_admin`/`platform_staff` 走既有系统级旁路且不在治理菜单）；`/warehouse` 保持 site_member；价格列仅管理角色；详情页价格摘要/价格策略 tab/删除按钮与表单定价区仅管理角色可见；非管理角色列表接口不返回价格字段（前端防御性 fallback） | 页面权限/角色职责是 Owner 本次核心要求；避免「菜单可见但必 403」与文档再漂移 |
| `docs/spec/api/api.md` | 乐器列表/导出/详情/删除/丢失/批量设价 section 未写管理角色守卫与价格字段条件输出；库存/租金/导入族端点未标注角色守卫 | 在 `GET /api/instruments`、`GET /api/instruments/:id`、`GET /api/instruments/export`、`DELETE /api/instruments/:id`、`DELETE /api/instruments/batch`、`POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore`、`GET /api/instrument-loss`、`GET /api/instrument-loss/:id`、`GET /api/instruments/:id/pricing`、`GET /api/instruments/:id/pricing-v2`、导入族、`/api/merchant/inventory`、`/api/merchant/inventory/transfer`、`/api/merchant/inventory/transfers`、`/api/inventory/rent-setting`、`/api/inventory/rent-setting/batch` 章节或端点表补：价格字段仅管理角色/系统级角色返回（非管理者省略六键/详情三键）、非管理写价格 → 403/40300、管理角色守卫 `RequireRole("ADMIN","OWNER","site_admin")`、`/api/warehouse/*` 不变、存量迁移脚本说明 | 前端/接口契约唯一权威；审计按 api.md 核对字段与错误码 |
| `docs/spec/features.md` | 仅在「PC 管理端」概述库存监控，未写角色职责矩阵 | 「PC 管理端」库存监控条目补：库存监控属 `merchant_admin`/`site_admin`（价格/删除/丢失恢复/库存定价）；库管工作台属 `site_member`（发货/确认收货/归还验收）；乐器列表员工可用但价格字段/定价写入仅管理角色 | 功能规格明确角色职责边界 |
| `docs/cases/instrument.md` | I-00 写入口为 `/instruments/list` 与 `/site/stock` 同为商品管理入口，未标 `/site/stock` 角色；操作权限表写丢失/恢复 instrument:update、批量设价等 | I-00 入口区分：`/site/stock` 仅 `merchant_admin`/`site_admin`，`/warehouse` 保留 `site_member`；操作权限表更新为管理角色守卫（删除/丢失恢复/库存定价/导入/定价读取），价格字段按角色；记录存量迁移 runbook 指向 docs/spec/permissions.md | 用例与权限/UI 对齐，避免测试/验收按旧口径 |
| `docs/cases/cases.md` | 顶部菜单角色可见性只写「商品管理...库存监控 \| cusPerm」；§2.1 库存管理未标角色 | 菜单表注记 `/site/stock` 仅管理角色、`/warehouse` 保留员工；§2.1 开头写网点经理/管理员（`merchant_admin`/`site_admin`）操作库存监控，员工使用库管工作台 | 用例触发角色清晰 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 管理角色白名单 | Owner #3568 + Architect | `/site/stock` 页面/菜单仅 `merchant_admin`/`site_admin`；`system_admin`/`platform_staff` 不在业务菜单白名单，仅保留 #2008/#1964 既有系统级路由/API 旁路，不新增平台代操作 | 若要求系统级角色也隐藏直达路由 → 另立全局 #2008 变更 Issue，不本单改全局策略 |
| D-2 库管工作台保留 | Owner #3568 + Architect | `/warehouse` 菜单、路由与 `/api/warehouse/*` 端点保持现状，site_member 可继续使用；不新增仓库权限守卫，不改 WarehouseManagement | 若 Owner 要对仓库加权限收紧 → 另立 Issue 定义角色矩阵 |
| D-3 site_member 模板边界 | Architect（依据 Owner 期望） | 仅移除 `site_member` 与 `merchant_staff` 的 `instrument:delete`；保留 create/read/update/maintain/repair*/media*/order*/audit_log；`site_admin`/`merchant_admin` 保留 delete+price；price 从不在 site_member 模板。template 是实际能力源，文档矩阵按 template 修正 | 若要求同时回收 site_member 的 create/update/media/repair → 需 Owner 另定，超出库存监控范围 |
| D-4 价格字段保护边界 | Architect | 共享列表 `GET /api/instruments` 省略六价格键 + 跳过 pricing→specs 合并；详情 `GET /api/instruments/:id` 省略 base_daily_rate/total_price/pricing；导出按业务角色裁剪；`GET /api/instruments/:id/pricing`、`/pricing-v2` 需管理角色；写价格字段（create/update/导入族）需管理角色，写入其他字段仍按原 cusPerm | 若允许员工看详情价格或继续导入带价格 → 与 Owner「价格字段不能越权」相悖，需 Owner 明确豁免 |
| D-5 旧 token/存量 IAM | Architect | 所有库存监控能力用 JWT 关系/业务角色守卫，不依赖可能陈旧的 cus_perm 位；启动模板同步 + 迁移脚本清理 relation 位；旧位不产生越权；迁移脚本默认 dry-run、写需 Owner 显式确认 | 不自动对生产/预生产执行 IAM 写；未迁移期间由角色守卫兜底 |
| D-6 前端 UI 证据形态 | Architect | R3 用 `node --test` 纯函数表驱动 + 源码结构断言；R4 用源码结构断言 + PC `vite build`/ESLint；**Owner 豁免**沿用 #2710/#2519 前端静态证据惯例（PC 无浏览器组件测试运行器）；浏览器/真机像素级确认由 Owner 在 `/review` 人工核对 | 不能构建或结构断言失败的行不得 PASS；如需真实 DOM 渲染 → 补浏览器证据后重跑 |
| D-7 全量回归归属 | Architect | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向测试/构建/lint，不跑全量 `go test ./...`/`npm run smoke` | 若看板关闭 → 先确认看板后再 accept |
| D-8 语义权威 | Architect | 目标口径 = Owner 2026-12-17 角色边界（库存监控管理角色、库管工作台员工、site_member 无 delete/price、价格字段/写操作管理角色守卫）；历史 `docs/spec/permissions.md` 旧矩阵与 `instrument:delete` 导出判据仅作为被修正的历史基线，不做现行权威 | 任何冲突以本计划 `target_semantics` 为准 |
| D-9 selector 标签/模块上限 | Architect | 未识别标签为流程/规模标签（`status:todo`/`size:M`/`enhancement`），非任务特征；已选 5 模块为 baseline 3 + `api-path-check` + `contract-check`，其余按内联最小步骤处理 | 不阻塞；若后续改标签按 selector 重选 |
| D-10 迁移执行边界 | Architect | 迁移脚本只在 `/work` 离线 fixture 验证；生产/预生产 IAM 实际执行须 Owner 显式授权并写进验收人工清单，不在 CI/启动自动写 | 不自动执行；未执行时由 D-5 角色守卫保证不越权 |

## Out of Scope

- 修改 `/warehouse` 菜单、路由、仓库 API 或 `WarehouseManagement.jsx`（D-2；#3566 的仓库按钮文案属另一单，不混入）。
- 给 `site_member` 增加新的权限码/新建自定义角色模板；修改 `namespace_admin`/`sys_admin` 模板或全局 #1964/#2008 系统级角色旁路；调整 `GetBusinessRole` 派生算法。
- 退款/支付/订单/维修流程、媒体管线、动态属性、库存调拨之外的 DB schema/模型/迁移/历史数据回填；删除/丢失恢复的结算语义不变。
- 移动端/H5 页面与 weapp 构建（本单只改 PC 管理后台入口/页面与后端共享 API；移动端无库存监控菜单）。
- 生产/预生产环境 IAM 实际 `--yes` 写入、部署/重启、真机/浏览器人眼确认（D-10；由验收人工清单承担）。
- 全量 `go test ./...`、全量 `npm run smoke`、预生产发布；由 `Gate-Board: #2450` 与验收流程承担。
- 平台侧（`system_admin`/`platform_staff`）代商户定价/导入/删除能力设计（保持既有系统级读旁路，不新增写语义）。

## Dependencies

- none（无前置 Issue；不拆分：角色模板/前端入口/后端守卫围绕同一角色边界合同，拆分会留下可见但 403 的中间态）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go 测试（`-run` 精确到本单测试）、PC build/ESLint 与静态结构断言、离线迁移脚本 fixture；全量套件由 Gate-Board #2450 批次 gate 承担。

### Workload

- Size: M
- Basis: 后端 6 个源文件 + 4 个新测试 + 3 个既有测试夹具更新 + 2 个路由/权限测试；PC 6 个源文件 + 1 个新测试；1 个迁移脚本 + 1 个离线测试脚本 + 1 个证据 runner；6 份文档 + 6 条合同行；无 DB 迁移/新端点/新依赖
- Confidence: high

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | Go 纯模板单测（无 DB）断言角色码集合 |
| R2 | static | Go handler + 路由静态测试（testfixtures 真实测试库；handler 定向） |
| R3 | static | PC 纯函数表驱动 + 源码结构断言（Owner 豁免见 D-6） |
| R4 | build | PC 源码结构断言 + `vite build` + ESLint（Owner 豁免见 D-6） |
| R5 | static | 迁移脚本离线 fixture（不连 IAM） |
| R6 | doc | 六份文档静态断言 + `go build ./...` + 受影响定向回归 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 角色模板去 delete：site_member/merchant_staff 不再含 instrument:delete，管理角色保留 delete/price，员工保留 create/read/update/maintain | `backend/services/role_templates.go`、`backend/services/role_templates_3568_test.go`、`scripts/verify-3568.sh` | `bash scripts/verify-3568.sh r1` | 修后工作树 | Go 单测（linux） | `site_member` 13 码无 delete、`merchant_staff` 14 码无 delete；`site_admin`/`merchant_admin` 仍含 delete/price；`site_member` 保留 create/read/update/maintain/price=无；`repair_technician` 不变；单测 exit 0 | `bash scripts/verify-3568.sh r1` → `docs/evidence/3568/R1-role-templates.txt` |
| R2 后端定价读/写与库存管理端点收口（列表/详情价格字段条件输出、非管理写价 403、导出按角色裁剪、删除/丢失/库存/定价/导入族管理角色守卫、warehouse 不变） | `backend/middleware/inventory_role.go`、`backend/handlers/api.go`、`backend/handlers/instrument.go`、`backend/handlers/instrument_import.go`、`backend/main.go`、`backend/handlers/inventory_access_3568_test.go`、`backend/inventory_routes_3568_test.go`、`backend/handlers/instrument_list_pricing_2528_test.go`、`backend/handlers/instrument_list_price_2537_test.go`、`backend/handlers/asset_detail_2529_test.go`、`scripts/verify-3568.sh` | `bash scripts/verify-3568.sh r2`（Go 定向测试 + `main.go` 静态路由断言） | 管理员（site_admin/merchant_admin）与员工（site_member/带旧 delete 位）对照；list/detail/create/update/export；路由守卫 | Go handler + 真实 testfixtures PostgreSQL；静态路由 | 员工列表无六价格键/非价格字段齐全；管理员列表有价格；员工详情无三价格键/管理员有；员工写价 403/40300 零写入、员工不带价可更新且价格不变、管理员写价 200；员工导出无价格三列/管理员有；旧 delete 位不改变结果；删除/丢失/丢失台账/定价读/导入/库存端点均含 `RequireRole("ADMIN","OWNER","site_admin")`；warehouse 端点不含该守卫；定向测试 exit 0 | `bash scripts/verify-3568.sh r2` → `docs/evidence/3568/R2-backend-inventory-guards.txt` |
| R3 前端角色判据与 `/site/stock` 菜单/路由共享白名单；`/warehouse` 对 site_member 保持可见 | `frontend-pc/src/utils/businessRole.js`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/src/App.jsx`、`frontend-pc/tests/inventoryAccessGate-3568.test.mjs`、`scripts/verify-3568.sh` | `bash scripts/verify-3568.sh r3`（node --test + 源码结构断言） | 修后工作树 | PC 浏览器（静态纯函数/接线证据，D-6 Owner 豁免） | 白名单恰为 2 个管理角色；site_member/repair_technician/merchant_staff/customer/platform_staff/system_admin 对库存监控菜单/权限为 false；merchant_admin/site_admin 为 true；warehouse 对 site_member 仍 true；App 菜单与两条 stock 路由共用 `INVENTORY_STOCK_PERMISSION`、warehouse 行未改；node --test exit 0 | `bash scripts/verify-3568.sh r3` → `docs/evidence/3568/R3-frontend-gate.txt` |
| R4 PC 页面/详情/表单接线（库存页角色判据、列表删除/导入按管理角色、详情隐藏价格/定价 tab/删除、表单隐藏定价且非管理省略价格字段）与构建/lint | `frontend-pc/src/pages/InstrumentStock.jsx`、`frontend-pc/src/pages/admin/instrument/List.jsx`、`frontend-pc/src/pages/admin/instrument/Detail.jsx`、`frontend-pc/src/pages/admin/instrument/Form.jsx`、`frontend-pc/tests/inventoryAccessGate-3568.test.mjs`、`scripts/verify-3568.sh` | `bash scripts/verify-3568.sh r4`（源码结构断言 + PC `vite build`/ESLint） | 修后工作树 | PC 构建/静态结构（D-6 Owner 豁免） | 库存页 `isInventoryManagerRole` 取代 cusPerm delete 代理；List 删除/批量删除/导入受管理角色条件；Detail 非管理不调 pricing-v2、过滤价格摘要、无价格 tab/删除按钮；Form 定价区按管理角色、非管理提交省略六价格键；`vite build` exit 0、变更前端文件 ESLint `no-undef=0` 且 exit 0 | `bash scripts/verify-3568.sh r4` → `docs/evidence/3568/R4-pc-wiring-build.txt` |
| R5 存量 IAM cus_perm 迁移脚本：默认 dry-run、清除 instrument:delete 保留其余位、幂等 skip、坏行 exit 3、写需确认 | `scripts/migrate-3568-site-member-cusperm.sh`、`scripts/tests/test_migrate_3568.sh`、`scripts/verify-3568.sh` | `bash scripts/verify-3568.sh r5`（离线 fixture 模式） | 多个 fixture 行（含 delete 位/无 delete 位/坏行/错误参数） | Shell + 离线 fixture（零 IAM 写） | 含 delete 行输出 `ACTION=UPDATE`、new_perm = old & ~8、`PLAN_UPDATES=1`；无 delete 行 `ACTION=SKIP`、`SKIPPED=1`、幂等；dry-run `DB_WRITES=0`；坏行 `BAD_ROW=1` exit 3 零写入；`--yes` 无 `--confirm-rows` exit 2 `APPLY_CONFIRM_MISMATCH=1`；`--fixture`+`--yes` 互斥 exit 2；离线测试全部通过 | `bash scripts/verify-3568.sh r5` → `docs/evidence/3568/R5-migration-script.txt` |
| R6 核心文档/用例口径同步 + Go 编译与受影响既有定向回归 | `docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/instrument.md`、`docs/cases/cases.md`、`scripts/verify-3568.sh` | `bash scripts/verify-3568.sh r6`（文档静态断言 + `go build ./...` + `-run` 定向回归） | 修后干净工作树 | Go 编译 + Markdown 静态断言 | 六份文档均含新角色/守卫/迁移/warehouse 保留/价格字段条件/用例角色分离关键词，旧矛盾表述（site_member 含 delete、库存监控对所有 instrument:read、价格列仅 instrument:delete 等）不再作为现行口径；`go build ./...` exit 0；受影响定向测试（#2528/#2537/#2579/#2587/#3241 + 本单测试）exit 0 | `bash scripts/verify-3568.sh r6` → `docs/evidence/3568/R6-docs-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `AllRoleTemplates` 实际 Go map（无 DB）；角色码集合逐项比对 | `bash scripts/verify-3568.sh r1`（`go test ./services -run 'TestRoleTemplates3568'`） | `docs/evidence/3568/R1-role-templates.txt` | `SITE_MEMBER_HAS_DELETE=0` `MERCHANT_STAFF_HAS_DELETE=0` `SITE_MEMBER_KEEPS_CREATE=1` `SITE_MEMBER_KEEPS_READ=1` `SITE_MEMBER_KEEPS_UPDATE=1` `SITE_MEMBER_KEEPS_MAINTAIN=1` `SITE_MEMBER_NO_PRICE=1` `SITE_ADMIN_HAS_DELETE=1` `MERCHANT_ADMIN_HAS_DELETE=1` `ROLE_TEMPLATE_TESTS_EXIT=0` | 任一员工模板仍含 instrument:delete、管理员缺 delete、员工缺 read/update、出现 price → 对应 token 为 0 |
| R2 | testfixtures 种子：一租户两乐器（基准价/押金/逾期费）；staff actor `Role=STAFF` + 故意带旧 `CusPerm instrument:delete` 位；admin actor `site_admin`；`GET /api/instruments`、`GET /api/instruments/:id`、`POST/PUT` 带/不带价格体、导出请求、`main.go` 源码 | `bash scripts/verify-3568.sh r2`（Go 定向测试 `TestInventoryAccess3568*` + `TestInventoryRoutes3568`） | `docs/evidence/3568/R2-backend-inventory-guards.txt` | `STAFF_LIST_PRICE_FIELDS_ABSENT=1` `STAFF_LIST_NONPRICE_FIELDS_PRESENT=1` `ADMIN_LIST_PRICE_FIELDS_PRESENT=1` `STAFF_DETAIL_PRICE_FIELDS_ABSENT=1` `ADMIN_DETAIL_PRICE_FIELDS_PRESENT=1` `STAFF_PRICE_WRITE_REJECTED=1` `ADMIN_PRICE_WRITE_ALLOWED=1` `STAFF_EXPORT_PRICE_TRIMMED=1` `ADMIN_EXPORT_PRICE_KEPT=1` `STAFF_STALE_DELETE_BIT_INERT=1` `ROUTE_MANAGER_GUARDS_PRESENT=1` `ROUTE_WAREHOUSE_UNCHANGED=1` `INVENTORY_HANDLER_TESTS_EXIT=0` `INVENTORY_ROUTE_TESTS_EXIT=0` | 员工响应含任一价格键、员工写价返回 200/改库、管理员无价格、员工导出含价格列、旧 delete 位改变结果、任一管理角色守卫缺失、warehouse 被加守卫 → 对应 token 为 0 |
| R3 | 纯函数输入全部业务角色 + 空/null/未知/大小写；`App.jsx`/`menuPermissions.js` 源码；朴素实现（businessRoles 恒 true） | `bash scripts/verify-3568.sh r3`（`node --test frontend-pc/tests/inventoryAccessGate-3568.test.mjs` + 源码 grep 断言） | `docs/evidence/3568/R3-frontend-gate.txt` | `ROLE_WHITELIST_SIZE=2` `ROLE_WHITELIST_HAS_MERCHANT_ADMIN=1` `ROLE_WHITELIST_HAS_SITE_ADMIN=1` `MENU_SITE_MEMBER_HIDDEN=1` `MENU_MERCHANT_ADMIN_VISIBLE=1` `MENU_SITE_ADMIN_VISIBLE=1` `MENU_REPAIR_TECH_HIDDEN=1` `MENU_MERCHANT_STAFF_HIDDEN=1` `MENU_CUSTOMER_HIDDEN=1` `WAREHOUSE_SITE_MEMBER_VISIBLE=1` `WAREHOUSE_SITE_ADMIN_VISIBLE=1` `STOCK_MENU_SHARED_CONSTANT=1` `STOCK_ROUTE_GATED=1` `STOCK_LEGACY_ROUTE_GATED=1` `WAREHOUSE_MENU_ROUTE_UNCHANGED=1` `NODE_TEST_EXIT=0` | 非管理任一角色 inventory 权限为 true、管理员被挡、warehouse 对 staff 不可见、菜单/路由未共用常量、路由缺 requiredPermission、朴素实现与真实实现不可区分 → 对应 token 为 0 |
| R4 | 修后 PC 源码结构断言（InstrumentStock/List/Detail/Form 与 businessRole 判据） | `bash scripts/verify-3568.sh r4`（源码断言 + heavy `npm run build` + `npx eslint` 变更文件） | `docs/evidence/3568/R4-pc-wiring-build.txt` | `STOCK_USES_INVENTORY_PREDICATE=1` `STOCK_NO_DELETE_CUSPERM_PROXY=1` `STOCK_HIDES_NON_MANAGER_ACTIONS=1` `DETAIL_SKIPS_PRICING_FOR_STAFF=1` `DETAIL_HIDES_PRICE_SUMMARY_FOR_STAFF=1` `DETAIL_HIDES_PRICE_TAB_FOR_STAFF=1` `DETAIL_HIDES_DELETE_FOR_STAFF=1` `FORM_PRICING_MANAGER_ONLY=1` `FORM_OMITS_PRICE_FIELDS_FOR_STAFF=1` `LIST_DELETE_MANAGER_ONLY=1` `LIST_IMPORT_MANAGER_ONLY=1` `PC_BUILD_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_ESLINT_EXIT=0` | 构造 `hasCusPerm('instrument:delete')` 代理、非管理仍请求 pricing-v2/显示价格或删除/导入、表单仍发送价格字段、构建/ESLint 非 0 或 no-undef 非 0 → 对应 token 为 0 |
| R5 | 离线 fixture 行：`u1|a@b|8`（仅 delete 位）、`u2|b@b|1024`（无 delete，仅 read）、`u3|c@c|1032`（含 delete+其他位）；坏行 2 列/非数字；参数组合 `--yes`（无 confirm）/`--confirm-rows` 错/`--fixture --yes` | `bash scripts/verify-3568.sh r5`（`bash scripts/tests/test_migrate_3568.sh` 离线 fixture；不连 IAM） | `docs/evidence/3568/R5-migration-script.txt` | `MIGRATE_PLAN_UPDATES=1` `MIGRATE_SKIPPED=1` `MIGRATE_BAD_ROW=0` `MIGRATE_MALFORMED_EXIT=3` `MIGRATE_DRY_RUN_WRITES=0` `MIGRATE_DELETE_BIT_CLEARED=1` `MIGRATE_OTHER_BITS_PRESERVED=1` `MIGRATE_IDEMPOTENT=1` `MIGRATE_CONFIRM_REQUIRED=1` `MIGRATE_FIXTURE_APPLY_REJECTED=1` `MIGRATE_RESULT_PASS=1` | 坏行未 exit 3、dry-run 写入数非 0、其他位被清、重复执行仍 update、无 confirm 允许写、fixture 与 apply 共存 → 对应 token 为 0 |
| R6 | 六份文档修后文本；Go 模块全量编译；既有受影响测试集合 | `bash scripts/verify-3568.sh r6`（文档 grep 断言 + `cd backend && go build ./...` + 定向 `-run` 回归） | `docs/evidence/3568/R6-docs-regression.txt` | `DOC_PERMISSIONS_STAFF_NO_DELETE=1` `DOC_PERMISSIONS_MATRIX_ALIGNED=1` `DOC_PERMISSIONS_STOCK_ROLE=1` `DOC_PERMISSIONS_WAREHOUSE_STAFF=1` `DOC_PERMISSIONS_MIGRATION=1` `DOC_UI_STOCK_ROLE=1` `DOC_UI_WAREHOUSE_ROLE=1` `DOC_UI_PRICE_VISIBILITY=1` `DOC_API_PRICE_FIELDS_CONDITIONAL=1` `DOC_API_MANAGER_GUARDS=1` `DOC_CASES_ROLE_SEPARATION=1` `DOC_CASES_MENU_TABLE=1` `DOC_FEATURES_ROLE_SEPARATION=1` `GO_BUILD_EXIT=0` `AFFECTED_REGRESSION_EXIT=0` | 任一文档缺新条款或仍将旧口径作为现行、`go build ./...` 非 0、受影响定向测试失败 → 对应 token 为 0 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3568.sh r1` | `docs/evidence/3568/R1-role-templates.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SITE_MEMBER_HAS_DELETE=0` `MERCHANT_STAFF_HAS_DELETE=0` `SITE_MEMBER_KEEPS_CREATE=1` `SITE_MEMBER_KEEPS_READ=1` `SITE_MEMBER_KEEPS_UPDATE=1` `SITE_MEMBER_KEEPS_MAINTAIN=1` `SITE_MEMBER_NO_PRICE=1` `SITE_ADMIN_HAS_DELETE=1` `MERCHANT_ADMIN_HAS_DELETE=1` `ROLE_TEMPLATE_TESTS_EXIT=0` | 10 个 token 取上述值 | 员工模板仍含 instrument:delete、管理员缺 delete、员工缺 read/update 或出现 price → 对应 token 为 0 | dev |
| R2 | `bash scripts/verify-3568.sh r2` | `docs/evidence/3568/R2-backend-inventory-guards.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STAFF_LIST_PRICE_FIELDS_ABSENT=1` `STAFF_LIST_NONPRICE_FIELDS_PRESENT=1` `ADMIN_LIST_PRICE_FIELDS_PRESENT=1` `STAFF_DETAIL_PRICE_FIELDS_ABSENT=1` `ADMIN_DETAIL_PRICE_FIELDS_PRESENT=1` `STAFF_PRICE_WRITE_REJECTED=1` `ADMIN_PRICE_WRITE_ALLOWED=1` `STAFF_EXPORT_PRICE_TRIMMED=1` `ADMIN_EXPORT_PRICE_KEPT=1` `STAFF_STALE_DELETE_BIT_INERT=1` `ROUTE_MANAGER_GUARDS_PRESENT=1` `ROUTE_WAREHOUSE_UNCHANGED=1` `INVENTORY_HANDLER_TESTS_EXIT=0` `INVENTORY_ROUTE_TESTS_EXIT=0` | 14 个 token 取上述值 | 员工响应含价格、员工写价成功、管理员无价格、员工导出含价格、旧 delete 位改变结果、管理角色守卫缺失或 warehouse 被误加守卫 → 对应 token 为 0 | dev |
| R3 | `bash scripts/verify-3568.sh r3` | `docs/evidence/3568/R3-frontend-gate.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ROLE_WHITELIST_SIZE=2` `ROLE_WHITELIST_HAS_MERCHANT_ADMIN=1` `ROLE_WHITELIST_HAS_SITE_ADMIN=1` `MENU_SITE_MEMBER_HIDDEN=1` `MENU_MERCHANT_ADMIN_VISIBLE=1` `MENU_SITE_ADMIN_VISIBLE=1` `MENU_REPAIR_TECH_HIDDEN=1` `MENU_MERCHANT_STAFF_HIDDEN=1` `MENU_CUSTOMER_HIDDEN=1` `WAREHOUSE_SITE_MEMBER_VISIBLE=1` `WAREHOUSE_SITE_ADMIN_VISIBLE=1` `STOCK_MENU_SHARED_CONSTANT=1` `STOCK_ROUTE_GATED=1` `STOCK_LEGACY_ROUTE_GATED=1` `WAREHOUSE_MENU_ROUTE_UNCHANGED=1` `NODE_TEST_EXIT=0` | 16 个 token 取上述值 | 非管理角色可见/warehouse 员工不可见/菜单路由未共享常量/路由缺门控/朴素实现不可区分 → 对应 token 为 0 | dev |
| R4 | `bash scripts/verify-3568.sh r4` | `docs/evidence/3568/R4-pc-wiring-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`STOCK_USES_INVENTORY_PREDICATE=1` `STOCK_NO_DELETE_CUSPERM_PROXY=1` `STOCK_HIDES_NON_MANAGER_ACTIONS=1` `DETAIL_SKIPS_PRICING_FOR_STAFF=1` `DETAIL_HIDES_PRICE_SUMMARY_FOR_STAFF=1` `DETAIL_HIDES_PRICE_TAB_FOR_STAFF=1` `DETAIL_HIDES_DELETE_FOR_STAFF=1` `FORM_PRICING_MANAGER_ONLY=1` `FORM_OMITS_PRICE_FIELDS_FOR_STAFF=1` `LIST_DELETE_MANAGER_ONLY=1` `LIST_IMPORT_MANAGER_ONLY=1` `PC_BUILD_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_ESLINT_EXIT=0` | 14 个 token 取上述值 | 旧 cusPerm delete 代理、非管理仍请求/显示价格或删除/导入、非管理提交价格字段、构建或 ESLint 失败/no-undef 非 0 → 对应 token 为 0 | dev |
| R5 | `bash scripts/verify-3568.sh r5` | `docs/evidence/3568/R5-migration-script.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MIGRATE_PLAN_UPDATES=1` `MIGRATE_SKIPPED=1` `MIGRATE_BAD_ROW=0` `MIGRATE_MALFORMED_EXIT=3` `MIGRATE_DRY_RUN_WRITES=0` `MIGRATE_DELETE_BIT_CLEARED=1` `MIGRATE_OTHER_BITS_PRESERVED=1` `MIGRATE_IDEMPOTENT=1` `MIGRATE_CONFIRM_REQUIRED=1` `MIGRATE_FIXTURE_APPLY_REJECTED=1` `MIGRATE_RESULT_PASS=1` | 11 个 token 取上述值 | 坏行未 exit 3、dry-run 有写入、其他位丢失、重复执行仍更新、缺 confirm 允许写、fixture 与 apply 共存 → 对应 token 为 0 | dev |
| R6 | `bash scripts/verify-3568.sh r6` | `docs/evidence/3568/R6-docs-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_PERMISSIONS_STAFF_NO_DELETE=1` `DOC_PERMISSIONS_MATRIX_ALIGNED=1` `DOC_PERMISSIONS_STOCK_ROLE=1` `DOC_PERMISSIONS_WAREHOUSE_STAFF=1` `DOC_PERMISSIONS_MIGRATION=1` `DOC_UI_STOCK_ROLE=1` `DOC_UI_WAREHOUSE_ROLE=1` `DOC_UI_PRICE_VISIBILITY=1` `DOC_API_PRICE_FIELDS_CONDITIONAL=1` `DOC_API_MANAGER_GUARDS=1` `DOC_CASES_ROLE_SEPARATION=1` `DOC_CASES_MENU_TABLE=1` `DOC_FEATURES_ROLE_SEPARATION=1` `GO_BUILD_EXIT=0` `AFFECTED_REGRESSION_EXIT=0` | 15 个 token 取上述值 | 任一文档缺条款或保留矛盾现行口径、编译失败或受影响定向测试失败 → 对应 token 为 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3568/R1-role-templates.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3568/R2-backend-inventory-guards.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3568/R3-frontend-gate.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3568/R4-pc-wiring-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3568/R5-migration-script.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3568/R6-docs-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3568/pre-ready-3568.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `5711ec142`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| Owner 角色边界（2026-12-17） | Issue #3568 正文「背景」「期望」 | `gh issue view 3568 --json title,body,labels`；本计划 Decision Lock D-1/D-2/D-3 |
| 权限模板权威 | `backend/services/role_templates.go:16-85` | 逐码 `CusPermCodes` 比对；`backend/services/role_templates_test.go` 现有测试沿用并新增 #3568 单测 |
| 业务角色判据 | `backend/middleware/iam.go:624-677`（`GetBusinessRole`）；`frontend-pc/src/utils/businessRole.js`（`normalizeBusinessRole`/`readCachedBusinessRole`） | 管理角色白名单 `merchant_admin`/`site_admin` 与 `GetBusinessRole` 输出对齐；前端复用 `normalizeBusinessRole` fail-closed |
| 菜单/路由判据 | `frontend-pc/src/App.jsx:390-450,740-815`；`frontend-pc/src/config/menuPermissions.js:34-105` | `checkPermission` 对纯 `businessRoles` 语义 = 命中才 true；`ProtectedRoute` system-level bypass 保持 #2008 注释口径 |
| 列表/详情/导出字段 | `backend/handlers/api.go:580-690`、`backend/handlers/instrument.go:35-165,567-900`、`backend/handlers/instrument_import.go:24-45,248-251` | 逐字段列出 `base_daily_rate`/`pricing`/`resolved_daily_rate`/`deposit`/`deposit_reduced`/`overdue_daily_fee` 与详情三键；pricing→specs 合并需跳过 |
| 路由端点权威 | `backend/main.go:367-470,563-577,726-731`；`bash scripts/api-endpoint-check.sh --extract` | 本计划端点表见下；`api-endpoint-check.sh --check` 必须 `TOTAL>0` 且 `UNKNOWN=0` |
| 迁移机制/模板同步 | `backend/main.go:1319-1355`；`backend/services/iam_client.go:2566-2594`；`backend/handlers/user_staff.go:808-818,960-970,1164-1174`；`scripts/migrate.sh` | 角色模板同步 + 用户级 relation cus_perm 快照需离线迁移脚本；脚本默认 dry-run |
| 文档权威 | `docs/spec/permissions.md`、`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/instrument.md`、`docs/cases/cases.md` | 逐段检查旧口径与新口径冲突；全部进入 `## Core Update` |
| 测试夹具 | `testfixtures.SetupTestDB(t)`、`testutil.TestActor.InjectContext`、`setupTestRouter`、`instrument_route_guard_2586_test.go` 模式 | 新测试必须统一夹具、`seed*/setup*` + `t.Cleanup`、禁止局部 DDL/裸连接/TRUNCATE；见 `scripts/check-test-fixtures.sh` |

**端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/instruments` | `backend/main.go:367` | 条件输出价格六键；保留 `instrument:read` |
| `GET /api/instruments/:id` | `backend/main.go:371` | 非管理省略价格三键；保留 `instrument:read` |
| `POST /api/instruments` | `backend/main.go:400` | 非管理带价格字段 → 403/40300；保留 `instrument:create` |
| `PUT /api/instruments/:id` | `backend/main.go:372` | 非管理带价格字段 → 403/40300；保留 `instrument:update` |
| `GET /api/instruments/export` | `backend/main.go:443` | 按 `CanViewInstrumentPrice` 裁价格三列；保留 `instrument:read` |
| `DELETE /api/instruments/:id` | `backend/main.go:424` | 追加 `RequireRole("ADMIN","OWNER","site_admin")` + 既有 delete |
| `DELETE /api/instruments/batch` | `backend/main.go:426` | 追加管理角色守卫 + 既有 delete |
| `POST /api/instruments/:id/lost` | `backend/main.go:404` | 追加管理角色守卫 + 既有 update |
| `POST /api/instruments/:id/restore` | `backend/main.go:405` | 追加管理角色守卫 + 既有 update |
| `GET /api/instrument-loss` | `backend/main.go:406` | 追加管理角色守卫 + 既有 read |
| `GET /api/instrument-loss/:id` | `backend/main.go:408` | 追加管理角色守卫 + 既有 read |
| `GET /api/instruments/:id/pricing` | `backend/main.go:441` | 追加管理角色守卫 + 既有 read |
| `GET /api/instruments/:id/pricing-v2` | `backend/main.go:576` | 追加管理角色守卫 + 既有 read |
| `PUT /api/instruments/batch-pricing` | `backend/main.go:577` | 保持既有 `RequireRole("ADMIN","OWNER","site_admin")` |
| `POST /api/instruments/import` | `backend/main.go:442` | 追加管理角色守卫 + 既有 create |
| `GET /api/instruments/import/template` | `backend/main.go:444` | 追加管理角色守卫 + 既有 create |
| `GET /api/instruments/batch-import/template` | `backend/main.go:445` | 追加管理角色守卫 + 既有 create |
| `POST /api/instruments/batch-import` | `backend/main.go:446` | 追加管理角色守卫 + 既有 create |
| `POST /api/instruments/batch-import/preview` | `backend/main.go:447` | 追加管理角色守卫 + 既有 create |
| `POST /api/instruments/batch-import/media` | `backend/main.go:448` | 追加管理角色守卫 + 既有 create |
| `GET /api/merchant/inventory` | `backend/main.go:565` | `inventoryRequired` 组级管理角色守卫 |
| `POST /api/merchant/inventory/transfer` | `backend/main.go:566` | 同上 |
| `GET /api/merchant/inventory/transfers` | `backend/main.go:567` | 同上 |
| `GET /api/inventory/rent-setting` | `backend/main.go:568` | 同上 |
| `PUT /api/inventory/rent-setting/batch` | `backend/main.go:569` | 同上 |
| `GET /api/warehouse/orders` | `backend/main.go:726` | 不改（site_member 可用） |
| `PUT /api/warehouse/orders/:id/shipping` | `backend/main.go:727` | 不改（site_member 可用） |
| `PUT /api/warehouse/orders/:id/return-inspect` | `backend/main.go:729` | 不改（site_member 可用） |

`bash scripts/api-endpoint-check.sh --check` 对本计划及 #3568 正文全部端点必须 `UNKNOWN=0` 且 `TOTAL>0`；任何未注册端点先改计划，不得实现阶段补路由。

**差异核对与损坏输入拒绝**

- 角色判据唯一性：后端 `middleware.IsInventoryManager`/`CanViewInstrumentPrice` 与前端 `INVENTORY_MANAGER_ROLES`/`isInventoryManagerRole` 必须同为 `['merchant_admin','site_admin']`；`GetBusinessRole` 对空/未知/大小写归一为 `site_member`（或 `customer`）→ 全部 fail-closed。
- 组合矩阵：`site_member` 即使带旧 `instrument:delete` 位（token/relation 快照）也必须被列表/详情/导出/写价格/删除/丢失/库存/导入管理守卫挡住；`merchant_staff` 同理且不是管理角色；`repair_technician`/`customer` 不可见且不可调用；`site_admin`/`merchant_admin` 正常通过；`system_admin`/`platform_staff` 保留只读价格字段与系统级旁路（写操作由 `RequireRole` 拒绝，维持 #2710 D3）。
- 损坏输入拒绝：接口价格写入字段 `Pricing` 对象/数值为 null/空/负数等按既有 `40002` 规则处理；非管理角色只要出现任一价格字段（包括显式 null 对象/空对象？仅非 nil 判定；JSON `null` 反序列化为 nil 不触发）→ 403/40300 零写入；迁移脚本坏行（字段数≠3/空 uid/非数字 cus_perm）→ `BAD_ROW=1` exit 3 零写入；`--yes` 无/错 `--confirm-rows` → exit 2 零写入；`--fixture`+`--yes` → exit 2；fixture 模式永不触网。
- 契约兼容：`GET /api/instruments` / `GET /api/instruments/:id` 对非管理角色是**字段省略**（非 null、非改动类型）；管理角色/系统级响应与旧版本逐字段相同；前端对条件字段已有 `??`/fallback（`InstrumentStock` 角色门控、`List.jsx` 不读价格、`Detail` 角色过滤、`Form` 角色隐藏）；`/api/warehouse` 下各端点请求/响应不变；不涉及 DDL/模型迁移。
- API 路径单前缀：前端 `frontend-pc/src/services/api.js` 的 `instrumentsApi`/`pricingApi`/`lossApi` 均用相对 `/instruments...`，由 `api` 统一拼 `/api`；本单不改调用方式，只校验无 `/api/api` 双前缀（R3/R4 静态断言）。

**工具预检（盲区与手工步骤）**

- 本轮 `/analyze` 只读，未运行 go/npm/make/全量 pre-ready、未创建 worktree；R1–R6 证据全部由 `/work` 在 heavy 结点生成。
- `scripts/verify-3568.sh` 的 r1 为 `go test ./services -run '^TestRoleTemplates3568$'`；r2 为 `go test ./handlers ./middleware -run '3568'` + `go test . -run '3568'`（路由静态测试）；r3 为 `node --test frontend-pc/tests/inventoryAccessGate-3568.test.mjs` + 源码断言；r4 为源码断言 + heavy `npm run build` + `npx eslint` 变更文件；r5 为离线 fixture；r6 为文档静态断言 + `go build ./...` + 受影响定向 `-run` 测试（不跑全量 `go test ./...`/`npm run smoke`/批次门禁；全量由 Gate-Board #2450 承担）。
- 写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3568/plan.md --checklist` / `--lint-plan`；`bash -n scripts/verify-3568.sh`、`bash -n scripts/migrate-3568-site-member-cusperm.sh`、`bash -n scripts/tests/test_migrate_3568.sh` 预检；重命令经 `heavy-run.sh --scope host`（仅包单条命令）。
- Go 夹具盲区：handler 测试必须走 `testfixtures.SetupTestDB(t)` / `GetTestDB(t)`，禁止自建连接/局部 DDL/TRUNCATE；`setupTestRouter` 无角色上下文时按 customer 判（新测试显式注入 `site_admin`/`site_member` actor）；既有 #2528/#2537/#2529 测试夹具补管理员角色，确保价格断言在管理页语义下继续成立。
- 前端证据盲区（D-6）：PC 无浏览器组件测试运行器，R3/R4 用纯函数表驱动 + 源码结构断言 + Vite build/ESLint（`evidence_type: static`，Owner 豁免沿用 #2710 惯例）；真实浏览器截图/人眼确认由 Owner `/review` 人工核对；无 Chromium/Node 依赖缺失不算失败但 R4 构建/ESLint 必须 exit 0。weapp 未改（无需 `build:weapp`）。
- 未选模块内联最小步骤：`SKIP:CHECK_NOT_SELECTED i18n-scan`（无新增用户可见英文文案；错误沿用既有中文/403 文案）；`SKIP:CHECK_NOT_SELECTED enum-validation`（无新枚举/DB 字符串；角色集合复用既有业务角色码）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（新增价格拒绝 403 显式返回、不吞错；迁移脚本失败显式 `RESULT: FAIL`）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（R3/R4 源码/纯函数证据 + Owner 豁免；不新增 weapp/H5 控件）；`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（角色矩阵 R3/R4：员工不可见库存监控、管理员可见、员工可见库管工作台）；`SKIP:CHECK_NOT_SELECTED db-migration-check`/`migration-audit`（无模型/DDL/迁移；存量 IAM 位清理走离线脚本）；`SKIP:CHECK_NOT_SELECTED reachability`（路由与后端 handler 均为既有入口，入口/返回路径在 R2/R3/R4 断言）；`SKIP:CHECK_NOT_SELECTED presentation-contract`（无新增 section/label/locale/export contract；导出字段集合不变仅按角色裁剪）。

## Decision Log（补充执行细节）

- 实施前先 `git fetch origin --prune` 并以 `origin/develop` 为基线；若相关文件已被其他合并/Issue 同改（例如 #3566 WarehouseManagement 不冲突，本单不改该文件），出现冲突走 `scripts/escalation_router.sh` 的 `plan_stale`/`plan_gap`，不覆盖他人改动。
- 所有新文件路径必须在 `### Files` 清单内；证据落 `docs/evidence/3568/`，不提交 `node_modules/`、构建产物、日志、本机脚本。

### Files（变更文件清单）

实现（后端）：

- `backend/services/role_templates.go`
- `backend/middleware/inventory_role.go`
- `backend/handlers/api.go`
- `backend/handlers/instrument.go`
- `backend/handlers/instrument_import.go`
- `backend/main.go`

实现（前端 PC）：

- `frontend-pc/src/utils/businessRole.js`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/pages/InstrumentStock.jsx`
- `frontend-pc/src/pages/admin/instrument/List.jsx`
- `frontend-pc/src/pages/admin/instrument/Detail.jsx`
- `frontend-pc/src/pages/admin/instrument/Form.jsx`

测试：

- `backend/services/role_templates_3568_test.go`
- `backend/middleware/inventory_role_3568_test.go`
- `backend/handlers/inventory_access_3568_test.go`
- `backend/inventory_routes_3568_test.go`
- `backend/handlers/instrument_list_pricing_2528_test.go`
- `backend/handlers/instrument_list_price_2537_test.go`
- `backend/handlers/asset_detail_2529_test.go`
- `frontend-pc/tests/inventoryAccessGate-3568.test.mjs`
- `scripts/tests/test_migrate_3568.sh`

脚本与证据：

- `scripts/migrate-3568-site-member-cusperm.sh`
- `scripts/verify-3568.sh`
- `docs/evidence/3568/plan.md`
- `docs/evidence/3568/R1-role-templates.txt`
- `docs/evidence/3568/R2-backend-inventory-guards.txt`
- `docs/evidence/3568/R3-frontend-gate.txt`
- `docs/evidence/3568/R4-pc-wiring-build.txt`
- `docs/evidence/3568/R5-migration-script.txt`
- `docs/evidence/3568/R6-docs-regression.txt`
- `docs/evidence/3568/evidence.json`
- `docs/evidence/3568/pre-ready-3568.json`

文档：

- `docs/spec/permissions.md`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/spec/features.md`
- `docs/cases/instrument.md`
- `docs/cases/cases.md`

