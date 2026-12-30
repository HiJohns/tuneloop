# TuneLoop 权限-人员矩阵

> 版本: v2.1  
> 最后更新: 2026-07-26  
> 来源: 本文档汇总了 `backend/middleware/permissions.go`、`backend/services/permission_registry.go`、`backend/services/role_templates.go`、`frontend-pc/src/config/menuPermissions.js` 和 `docs/topics/iam/iam.md` 中的权限定义  
> 重大变更: cus_perm 当前 33 码（bits 0-32），含业务操作 19 码 + 平台配置 8 码 + 维修 4 码 + 成员 2 码（#660 后持续扩展；#3516 新增 `order:amount_edit` bit 32）

---

## 一、权限体系概述

TuneLoop 使用 BeaconIAM JWT 中的双层位图实现权限控制：

| 层级 | 来源 | 存储 | 用途 |
|------|------|------|------|
| sys_perm | IAM 内置位码 (0-29, 6组×5位 CRUDL) | IAM JWT | 控制结构操作：商户管理、网点管理、人员管理、角色配置、客户端管理、权限管理 |
| cus_perm | TuneLoop 注册 (33 码，bits 0-32) | IAM JWT (4 层 OR 运算) | 控制业务操作 + 平台配置 + 维修 + 成员 |

> **cus_perm OR 逻辑**（IAM 侧计算，4 层叠加）：  
> `effective = org.DefaultCusPerm | relation.CusPerm | override.CusPerm | role.CusPerm`  
> Tuneloop 不参与 OR 计算，由 IAM JWT 签发时自动完成。各层含义：  
> - `org.DefaultCusPerm` — 组织默认权限（极少使用）
> - `relation.CusPerm` — 用户个人直授权（fallback，Boss 特殊授予）
> - `override.CusPerm` — 用户权限覆写（极少使用）
> - `role.CusPerm` — **角色模板权限（主源）**，用户通过 `functional_roles` 继承角色模板的 cus_perm  
> 
> 详见 IAM `permission_calc.go:20-80`。

**权限管理页面**（`/system/permissions`）：
- 守卫：sys_perm bit 26 (`permission:manage`)
- 商户管理员可访问，含「成员权限」和「角色管理」两个 Tab
- 网点管理员无此权限，通过人员管理页面（`/staff`）分配角色

**角色术语（#2626，唯一口径）**：

| 概念 | 定义 | 存哪 |
|------|------|------|
| **组织角色** | `OWNER` / `ADMIN` / `STAFF` / `WORKER` / `member`，决定管理权层级 | IAM `user_org_relations.role` |
| **功能角色** | `merchant_admin` / `site_admin` / `merchant_staff` / `site_member` / `repair_technician` / `namespace_admin`，决定业务能力（模板码，**可多个**） | IAM `user_org_relations.functional_roles[]`；本地镜像 `users.roles jsonb` |
| **组织级别** | `namespace` / `merchant`(tenant) / `franchise` / `branch`(site) —— **是组织的属性，不是角色的属性** | IAM `organizations.type` / 派生 |

> **权威来源（#2626 D1/D2）**：IAM `user_org_relations`（`role` + `functional_roles[]`）是唯一权威；本地 `users.role` / `users.roles` 只是**派生镜像**，禁止独立赋值。一人可多角色：`users.roles` 存多值集合，`users.role` 存派生主角色（派生优先级 `merchant_admin > site_admin > repair_technician > merchant_staff > site_member`；`namespace_admin` / `sys_admin` 直接保留）。派生唯一实现 = `backend/services/role_derive.go::DeriveRoles`；`users.role` 仅用于兼容旧读路径（三步走：镜像多值 → 前端改读 → 删列）。
>
> 术语说明：「`site_admin`」的准确读法是「**级别 = site 的组织上的 ADMIN 组织角色**」，它是派生标签而非独立词汇；沟通中继续使用这些模板码，但**写库与判据只用**「组织角色 / 功能角色 / 组织级别」三词，禁止新增 `*_admin` / `*_staff` 形态的存储列。
>
> **维修师兼任口径（#3678）**：`repair_technician` 可兼任 `merchant_staff` **或** `merchant_admin`（二者互斥，不能同时兼任；`site_admin`/`site_member` 不参与商户级兼任）。IAM `functional_roles` 为权威；`merchant_admin` 兼任对应的 IAM 关系角色为 `ADMIN`（`#2546 D2` 同源；beaconiam 单 OWNER 不变量——不得向已有 OWNER 的商户授予第二个 OWNER，目标已是 OWNER 时**保持 OWNER**、不降级；负责人经兼任通道降级被 `400 40002` 拒绝）。`PUT /api/users/:id` 的 `roles` 集合写入经 `DeriveRoles` 写本地镜像；先在 IAM 侧完成同步（关系角色 + 合并功能角色 + 回收旧兼任码，任一失败显式 `502 50200`「角色权限同步失败，未保存任何更改，请稍后重试」并补偿回滚，**零本地写 / 零审计**）后写本地与审计；本地镜像未变但 IAM 关系/功能角色漂移时按 IAM 权威收敛（半同步存量自愈）。组合身份在业务角色（`merchant_admin`）、登录上下文徽标（`ADMIN + functional_roles[merchant_admin]` 归一为 `merchant_admin`，不追加 `site_admin`）与 `GET /api/site-members/me` 的 `repair_access` 中一致体现（#3656 Rev3）。

#### Owner 与 Admin 分层（#3255）

> 来源：#3255（Owner 与 Admin 拆分）。**`owner ⊃ admin`**：IAM 权限位 `PermissionOwner=3`（`11b`）已包含 `PermissionAdmin=2`（`10b`），因此 OWNER 必然具备 ADMIN 能力。tuneloop 侧把它实现为**不变量**，不新增 `owner` 业务角色返回值，也不新增 `owner` 功能角色模板（#3255 D-1）——否则前端菜单、`GetVisibleOrgIDs`、`RequireSysPermOrRole` 这些按 admin 值判定的面会断链。

| 组织级别 | 关系角色 `OWNER` 的派生 `businessRole` | 实现 |
|---|---|---|
| `merchant`（tenant）/ `namespace` | `merchant_admin`（平台组织 OWNER 语义另单） | `GetBusinessRole` 商户分支 |
| `site`（branch）/ `franchise` | `site_admin`（**不得**落到 `site_member`） | `GetBusinessRole` 的 OWNER 分支（D-2） |

- 镜像主角色派生同一口径：`DeriveRoles` 的 `OWNER` 分支按组织级别产出 `site_admin` / `merchant_admin`（D-5）。
- **owner-only 语义**（「只有负责人能做」）不由新的 `businessRole` 承载，而由谓词/守卫承载；`RequireOwner()` 的收口（当前是 `OWNER||ADMIN` 且 0 调用点）随 #3282 与网点级转让一起做。
- **target 侧 owner 守卫（D-2）**：网点成员改/删端点对**目标**判定——目标是本组织 OWNER → `403 / 40303` + 「该成员是本组织负责人，请先完成负责人移交」，且 0 次 IAM 写、0 次本地写；路由层 `RequireRole` 只管 caller。判据唯一权威 = IAM `user_org_relations.role`（`GetUserRelations`），不引入本地 owner 列，也不复用 `sites.manager_id`（那是网点管理员，见 #3260 D-1）。IAM 关系查询失败 → `502 / 50200`（fail-closed，禁止静默放行）。
- 存量巡检（只读，无 `--apply`）：`bash scripts/owner-compliance-report.sh --fixture <tsv> --report` 输出 `OWNER_ROWS` / `ADMIN_COMPLIANT` / `ADMIN_NON_COMPLIANT` / `PLATFORM_OWNER_ROWS` / `SITE_OWNER_ROWS`，不合格行逐行列出。

**角色层级结构**（IAM 定义）：

| 角色 | 功能角色代码 | 角色说明 |
|------|-------------|---------|
| 命名空间管理员 | `namespace_admin` | sys_perm (bit 5-9, 15-19) + cus_perm 8 码（category/attribute/banner/mall_image/rebate/promo/points/membership） |
| 商户管理员 | `merchant_admin` | sys_perm (bit 10-29) + cus_perm 25 码（全部业务操作 + repair 4 码 + media 3 码 + promo:manage + points:manage + member:invite） |
| 网点管理员 | `site_admin` | sys_perm (bit 15-17) + cus_perm 23 码（乐器 6 + repair 4 + 媒体 3 + 订单 5（含 `order:amount_edit`）+ appeal 2 + audit_log + promo:override + points:manage） |
| 网点员工 | `site_member` | 无 sys_perm + cus_perm 14 码（乐器 create/read/update/maintain + repair start/complete/accept + media upload/delete + order create/read/update/amount_edit + audit_log；**无 `instrument:delete`、无 `instrument:price`**） |
| 商户直属员工 | `merchant_staff` | 无 sys_perm + cus_perm 14 码（乐器 create/read/update/maintain + repair read/start/complete/accept + media upload/delete + order create/read/update + audit_log；**无 `instrument:delete`、无 `instrument:price`、无 `order:amount_edit`**） |
| 维修工程师 | `repair_technician` | 无 sys_perm + cus_perm 4 码（instrument:read, instrument:maintain, repair:start, repair:complete） |

**命名空间管理员规则**：
> `functional_roles` 包含 `"namespace_admin"` → 仪表盘 + 商户管理 + 操作日志 + 分类设置 + 属性管理 + 轮播图管理 + **经营策略整组菜单**（折扣政策/返点配置/会员级别管理等）。

> 注：namespace_admin 的前端菜单可见性部分走白名单绕过（见 §5.2），不依赖 cus_perm 位掩码判定。

---

## 二、sys_perm 系统权限

> 位定义和角色映射由 [BeaconIAM docs/permissions.md](https://github.com/HiJohns/beaconiam/blob/main/docs/permissions.md) v1.0 管理。
> Tuneloop 只消费以下位映射：

| Bit | 代码 | Tuneloop 用途 |
|-----|------|-------------|
| 0 | namespace:view | 客户端管理菜单/路由 |
| 5 | tenant:view | 商户管理菜单/路由 |
| 6 | tenant:list | GET /api/merchants |
| 7 | tenant:create | POST /api/merchants（创建商户） |
| 10 | organization:view | 网点管理菜单/路由 |
| 12 | organization:create | 新建网点 / 网点批量导入（商户 OWNER 与 ADMIN 均可；ADMIN 限本商户组织子树，见 §5.4） |
| 15 | user:view | 人员管理菜单/路由 |
| 17 | user:create | 人员批量导入 |
| 27 | permission:create | 权限管理菜单/路由及全部 API |

---

## 三、cus_perm 业务权限表

### 3.1 权限码定义

> 来源: `backend/services/permission_registry.go`，33 个业务权限（bits 0-32）

| Bit | 代码 | Name | 域 | 说明 |
|-----|------|------|-----|------|
| 0 | `instrument:create` | 创建乐器 | 乐器 | 含分类/属性/标签创建 |
| 1 | `instrument:read` | 查看乐器 | 乐器 | 含列表/详情/分类/属性/标签/库存/维修记录 |
| 2 | `instrument:update` | 编辑乐器 | 乐器 | 含分类/标签/库存/调拨、标记维修中 |
| 3 | `instrument:delete` | 删除乐器 | 乐器 | 含分类/属性/标签删除 |
| 4 | `instrument:price` | 乐器定价 | 乐器 | 租金设定，独立于编辑 |
| 5 | `instrument:maintain` | 维修管理 | 乐器 | 进入维修乐器列表，执行维修（开始/完成） |
| 6 | `order:create` | 创建订单 | 订单 | 含租赁/押金创建 |
| 7 | `order:read` | 查看订单 | 订单 | 含订单/租赁/押金查看 |
| 8 | `order:update` | 编辑订单 | 订单 | 含租赁/押金/定损/支付/取件/归还 |
| 9 | `order:cancel` | 取消订单 | 订单 | 含终止 |
| 10 | `appeal:create` | 提交申诉 | 申诉 | 顾客对定损提出申诉 |
| 11 | `appeal:read` | 查看申诉 | 申诉 | 查看申诉列表/详情 |
| 12 | `appeal:handle` | 处理申诉 | 申诉 | 答复/关闭申诉 |
| 13 | `audit_log:read` | 查看日志 | 日志 | 查看操作日志 |
| 14 | `instrument:price_config` | 定价策略配置 | 定价 | 定价策略模板配置 |
| 15 | `instrument:media_upload` | 上传媒体 | 媒体 | 上传图片/视频到乐器 |
| 16 | `instrument:media_display` | 设置展示批次 | 媒体 | 指定乐器展示媒体批次 |
| 17 | `instrument:media_delete` | 删除媒体批次 | 媒体 | 删除乐器的媒体批次 |
| 18 | `category:manage` | 分类管理 | 平台 | 乐器分类 CRUD |
| 19 | `attribute:manage` | 属性管理 | 平台 | 动态属性定义 CRUD |
| 20 | `banner:manage` | 轮播图管理 | 平台 | 首页轮播图 CRUD |
| 21 | `rebate:manage` | 返点管理 | 平台 | 会员返佣比例配置 |
| 22 | `promo:manage` | 折扣政策管理 | 平台 | 系统级折扣策略 CRUD |
| 23 | `promo:override` | 乐器促销覆盖 | 营销 | 单乐器促销覆盖开关 |
| 24 | `points:manage` | 点数政策管理 | 平台 | 积分/点数政策配置 |
| 25 | `membership:manage` | 会员级别管理 | 平台 | 会员等级 CRUD |
| 26 | `repair:read` | 查看维修 | 维修 | 查看维修工单/进度 |
| 27 | `repair:start` | 开始维修 | 维修 | 启动维修流程/指派师傅 |
| 28 | `repair:complete` | 完成维修 | 维修 | 标记维修完成 |
| 29 | `repair:accept` | 验收维修 | 维修 | 验收维修结果 |
| 30 | `member:invite` | 邀请成员 | 成员 | 邀请非本商户成员加入商户 + 审批网点提交的邀请申请（#2114）+ **审批本商户网点成员转出申请（#3623：`/api/admin/member-transfer-requests*` 列表/详情/审批/拒绝，禁止自批/跨商户）**；商户管理员默认，可授予商户直属 staff |
| 31 | `member:add` | 免审批添加成员 | 成员 | 网点管理员直接新建成员/邀请商户外成员，跳过商户审批（#3122；默认关闭，由商户管理员按商户授予 `site_admin`，可撤销、审计留痕） |
| 32 | `order:amount_edit` | 修改订单金额 | 订单 | 待支付（`reserved`）订单修改租金/押金/物流费（#3516；默认仅授予 `site_admin`/`site_member`；端点 `PUT /api/orders/:id/amounts` 使用严格门禁 `RequireCusPermStrict` fail-closed） |

### 3.1.1 网点成员转出申请权限（#3623）

- **不新增 cus_perm 位**：沿用现有 `member:invite`（bit 30）承载商户管理员对转出申请的审批。
- **网点管理员**：可对本网点 active 成员提交转出申请（`POST /api/sites/:id/members/:uid/transfer-requests`）并查看本网点列表（`GET /api/sites/:id/transfer-requests`）；仅限本网点且为 active `site_admin`，跨网点 `403/40303`；**不能直接移除**：`DELETE /api/sites/:id/members/:uid` 对 site_admin 返回 `403/40301`（零 IAM/零删除）。
- **商户管理员**：持 `member:invite`，按本商户（`merchant_org_id + merchant_id`）审批/拒绝转出申请；禁止自批（`403/40303`）、跨商户审批 `403/40303`；单身份批准 = 商户级开除（保留 `users` 为顾客），多身份批准 = 仅解除申请网点身份。
- **审计动作登记**：`SITE_MEMBER_TRANSFER_REQUESTED`、`SITE_MEMBER_TRANSFER_APPROVED`、`SITE_MEMBER_TRANSFER_REJECTED`、`OFFBOARD_MEMBER`（单身份开除/商户直接移除）。
- `member:add`（bit 31）与转出申请无关，不改变免审批添加口径。

### 3.2 旧码→新码迁移映射

| 旧码 | 新码 | 说明 |
|------|------|------|
| `instrument:list` / `instrument:view` | `instrument:read` | 合并 |
| `instrument:edit` | `instrument:update` | 重命名 |
| `instrument:create` / `instrument:delete` | 不变 | |
| `category:manage` | `namespace_admin` (cus_perm, bit 18) | #785 分类管理独立权限 |
| `attribute:manage` | `namespace_admin` (cus_perm, bit 19) | #785 属性管理独立权限 |
| `inventory:view` | `instrument:read` | 归入乐器查看 |
| `inventory:manage` | `instrument:update` | 归入乐器编辑 |
| `rent:setting` / `finance:config` | `instrument:price` | 归入定价 |
| `maintenance:view` | `instrument:read` | 查看维修记录=查看乐器 |
| `maintenance:assign` / `maintenance:complete` | `instrument:maintain` | 维修管理 |
| `order:list` / `order:view` | `order:read` | 合并 |
| `order:manage` | `order:update` + `order:cancel` | 拆为两个 |
| `order:pay` / `order:pickup` / `order:return` | `order:update` | 归入订单编辑 |

### 3.2.1 乐器管理页 操作-权限矩阵（#2043 / #3568）

| 操作 | 所需权限 | 备注 |
|------|---------|------|
| 查看列表/详情 | `instrument:read` | + 数据范围（本网点 / 本商户子树，见 §3.2.2）；同租户越权 → `403 / 40300`、跨租户 → `404 / 40400`（#3246）；价格字段仅管理角色/系统级角色可见（#3568） |
| 编辑（含动态属性） | `instrument:update` | + 数据范围（本网点 / 本商户子树）；超出范围 → `403 / 40300` 且零写库（#3241）；非管理角色带价格字段 → `403 / 40300` 且零写库（#3568）；更新 `site_id` 时同步 `org_id`（#3246） |
| 更新状态 / 批量状态 | `instrument:update` | + 数据范围（本网点 / 本商户子树）；同租户越权 → `403 / 40300`（批量进 `failed[].reason = access denied`）且零写库；跨租户 → `404 / 40400`（#3246） |
| 丢失 / 恢复 | `instrument:update` + `RequireRole("ADMIN","OWNER","site_admin")` | 库存监控能力仅管理角色（`merchant_admin` / `site_admin`，#3568）；+ 数据范围（本网点 / 本商户子树），未知/跨租户/越权统一 `403 / 40300`，NULL `current_site_id` 不再 fail-open（#3246） |
| 删除 / 批量删除 | `instrument:delete` + `RequireRole("ADMIN","OWNER","site_admin")` | + 数据范围（本网点 / 本商户子树）；超出范围 → `403 / 40300`（批量进 `failed[].reason = access denied`）且零写库（#3241）；仅管理角色（#3568） |
| 批量设价 | `RequireRole("ADMIN","OWNER","site_admin")` | 管理员专属（保持 #2710）；+ 数据范围（本网点 / 本商户子树），越权条目 `failed[].reason = access denied` 且零写库；超出范围 → `403 / 40300`（#3246） |
| 媒体写（绑定 / 展示 / 删除 / 展示图 / 封面图） | `instrument:media_upload` / `instrument:media_display` / `instrument:media_delete` | + 数据范围（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库；跨租户 → `404 / 40400`（#3246） |
| 报废 | `instrument:update` | + 数据范围（本网点 / 本商户子树）；同租户越权 → `403 / 40300` 且零写库；跨租户 → `404 / 40400`（#3246） |
| 照片批次上传 / 最新 / 活动日志 | `instrument:media_upload` / `instrument:read` | + 数据范围（本网点 / 本商户子树）；同租户越权 → `403 / 40300`，跨租户 → `404 / 40400`（#3246） |
| 导出 | `instrument:read` | 价格列（日租金 / 押金 / 逾期租金）按业务角色裁剪：仅 `merchant_admin`/`site_admin`（及系统级读旁路 `system_admin`/`platform_staff`）可见（`middleware.CanViewInstrumentPrice`，#3568；不再看 `instrument:delete` 位）；未知 `fields` → `400 40002`（#2579 D10） |
| 批量导入（导入族 6 端点） | `instrument:create` + `RequireRole("ADMIN","OWNER","site_admin")` | 导入族仅管理角色（#3568） |
| 定价读取（`/:id/pricing`、`/:id/pricing-v2`） | `instrument:read` + `RequireRole("ADMIN","OWNER","site_admin")` | 仅管理角色（#3568） |
| 库存管理端点（`/api/merchant/inventory`、`/api/merchant/inventory/transfer*`、`/api/inventory/rent-setting*`） | `RequireRole("ADMIN","OWNER","site_admin")` | `inventoryRequired` 组级守卫（#3568） |
| 库管工作台端点（`/api/warehouse/*`） | 登录用户（不改） | 保留给 `site_member`（#3568） |
| 字段「估值」可见 | 管理角色 / 系统级角色 | 非管理角色省略价格字段 |
| 状态范围可见增量（下架/已出售/丢失） | 管理角色 | 非管理角色默认 可用/在租/维护 |

**乐器数据进/出 端点-权限对照（#2586 / #3568，权威口径：一行一端点）**

| 端点 | 方法 | 所需权限 / 角色守卫 |
|------|------|---------------|
| `/api/instruments`（列表） | GET | `instrument:read`；非管理角色省略价格六键（`base_daily_rate`/`pricing`/`resolved_daily_rate`/`deposit`/`deposit_reduced`/`overdue_daily_fee`）并跳过 pricing→specs 合并 |
| `/api/instruments/export` | GET | `instrument:read`；按 `CanViewInstrumentPrice` 裁价格三列 |
| `/api/instruments/import` | POST | `instrument:create` + `RequireRole("ADMIN","OWNER","site_admin")` |
| `/api/instruments/import/template` | GET | `instrument:create` + 同一管理角色守卫 |
| `/api/instruments/batch-import` | POST | `instrument:create` + 同一管理角色守卫 |
| `/api/instruments/batch-import/template` | GET | `instrument:create` + 同一管理角色守卫 |
| `/api/instruments/batch-import/preview` | POST | `instrument:create` + 同一管理角色守卫 |
| `/api/instruments/batch-import/media` | POST | `instrument:create` + 同一管理角色守卫 |
| `/api/instruments/:id/lost`、`/:id/restore` | POST | `instrument:update` + `RequireRole("ADMIN","OWNER","site_admin")` |
| `/api/instrument-loss`、`/api/instrument-loss/:id` | GET | `instrument:read` + 同一管理角色守卫 |
| `/api/instruments/:id/pricing`、`/:id/pricing-v2` | GET | `instrument:read` + 同一管理角色守卫 |
| `/api/merchant/inventory`、`/api/merchant/inventory/transfer`、`/api/merchant/inventory/transfers`、`/api/inventory/rent-setting`、`PUT /api/inventory/rent-setting/batch` | 各方法 | `inventoryRequired` 组级 `RequireRole("ADMIN","OWNER","site_admin")` |
| `/api/warehouse/orders`、`/api/warehouse/orders/:id/shipping`、`/api/warehouse/orders/:id/return-inspect` | GET/PUT | **不改**（保留 `site_member` 可达） |

> 守卫统一挂在路由层（`backend/main.go`），handler 内不复制判定（单一 owner）。`cus_perm = 0`（legacy JWT）
> 沿用既有 pass-through；`system_admin` / `platform_staff` 由 #1964 放行，但库存监控**写/管理**能力仍按
> `RequireRole("ADMIN","OWNER","site_admin")` 拒绝（#3568，D-1）。乐器**只读子端点**
> （`filter-options` / `check` / `:id/photos/latest` / `:id/media` / `:id/activity-log` 等）的守卫另立 #2587。

### 3.2.2 数据可见范围口径（#3234）

数据可见范围**只有一个谓词**：`backend/middleware/iam.go` 的 `GetVisibleOrgIDs`（经
`middleware.ApplyOrgScope` 落到 SQL）。乐器、库存（`/api/inventory/rent-setting`）、订单
（#2621 D8/D9）、网点列表（`/api/common/sites`）与丢失台账（#2515）**同口径**；筛选选项的
`sites` 下拉候选也由同一集合产生（#3234 D3）。

| 身份 | 判据（JWT） | 可见组织范围 |
|------|------------|-------------|
| 商户管理员 / 平台角色 | `business_role = merchant_admin` / `system_admin` / `platform_staff` | 商户子树（`system_admin` / `platform_staff` 为全量，无组织过滤） |
| **商户直属员工 / 商户直属成员 / 商户直属技师** | `oid == tid == 商户根`（无 `site_members` 行） | **商户子树**（商户根 + 全部下级网点）。这是 #3234 D1 的修复点：旧实现只返回 `[oid]`，而乐器 `org_id` 落在网点组织 → 列表恒为空 |
| 网点管理员 | `business_role = site_admin`（`oid != tid`） | 本组织 + 下级网点 |
| 网点员工 / 网点级技师 | `business_role = site_member`（`oid != tid`） | **当前登录组织**（登录时选定的网点）——不再聚合 `site_members` 的全部站点（#3234 D2 撤销 #1911 特例） |
| 顾客 | `role = USER`（`oid` 为空） | 无组织范围（走顾客域接口，不受本谓词约束） |

> **订单可见性（#3757）**：订单读取（列表 `GET /api/warehouse/orders`、详情 `GET /api/orders/:id`、日志、担保协议、金额修改、PC 商户订单列表）共用唯一谓词 `applyOrderVisibilityScope`：商户直属员工（`business_role = site_member` 且 `oid == tid == 商户根`，无 `site_members` 行）按商户子树 `orders.tenant_id = tid`；网点级 `site_admin`/`site_member`（`oid != tid`）仅 `orders.tenant_id = tid AND orders.org_id = oid`；`site_admin`/`site_member` 空 `oid` fail-closed（`WHERE 1 = 0`）；`merchant_admin`/`platform_staff`/`system_admin` 按 `tenant_id`。列表可见的订单详情不 404。
>
> **唯一谓词纪律**：`oid == tid` 是「商户直属身份」的**结构判据**，不是管理员凭据
> （`merchant_admin` 仍是 IAM 关系角色 `OWNER`/`ADMIN` 白名单，见 §4.1）；技师能力由功能角色
> `repair_technician` 承载（#3257），可见范围不因技师身份分叉（#3234 D2）。新增消费者必须复用
> `ApplyOrgScope`，禁止在 handler 里另写一份 `site_id` / `org_id` 过滤。
>
> **读取口径 vs 按 ID 哨兵**：上表约束的是**列表/导出/台账/下拉的读取**可见范围（#3234）。
> 按 ID 的读写哨兵（`loadInstrumentForWrite` / `resolveInstrumentScope`，#3241 + #3246：
> `PUT/DELETE /api/instruments/:id`、`DELETE /api/instruments/batch`、状态/定价/媒体/报废/
> 丢失找回以及 `GET /api/instruments/:id` 等 by-ID 读取端点）按该账号的 `site_members`
> 站点集判定——多网点员工可访问其全部成员站点；同租户越权 `403 / 40300`，跨租户 `404`
> （lost/restore 统一 `403`）。两侧尚未统一，收敛列表读取不属于本组改动。

### 3.3 权限域分组

| 权限域 | cus_perm 数量 | 权限代码 |
|--------|-------------|---------|
| 乐器 | 6 | instrument:create, instrument:read, instrument:update, instrument:delete, instrument:price, instrument:maintain |
| 媒体 | 3 | instrument:media_upload, instrument:media_display, instrument:media_delete |
| 订单 | 5 | order:create, order:read, order:update, order:cancel, order:amount_edit |
| 申诉 | 3 | appeal:create, appeal:read, appeal:handle |
| 日志 | 1 | audit_log:read |
| 定价 | 1 | instrument:price_config |
| 平台配置 | 8 | category:manage, attribute:manage, banner:manage, rebate:manage, promo:manage, points:manage, membership:manage, promo:override |
| 维修 | 4 | repair:read, repair:start, repair:complete, repair:accept |

---

## 四、角色-权限分配矩阵

### 4.1 角色 cus_perm 分配

| 角色 | 功能角色代码 | cus_perm 数量 | 分配的权限（与 `backend/services/role_templates.go` 实际模板一致） |
|------|------------|-------------|----------|
| 命名空间管理员 | namespace_admin | 8 | category:manage, attribute:manage, banner:manage, mall_image:manage, rebate:manage, promo:manage, points:manage, membership:manage |
| 商户管理员 | merchant_admin | 25 | 乐器 create/read/update/delete/price/price_config/maintain（7）, repair read/start/complete/accept（4）, 媒体 upload/display/delete（3）, 订单 create/read/update/cancel（4）, 申诉 create/read/handle（3）, audit_log:read, promo:manage, points:manage, **member:invite（#2114；#3123 起同时承载维修师档案菜单/路由与 5 个档案端点）** |
| 网点管理员 | site_admin | 23（+可选 `member:add`） | 乐器 create/read/update/delete/price/maintain（6）, repair read/start/complete/accept（4）, 媒体 upload/display/delete（3）, 订单 create/read/update/cancel/amount_edit（5）, appeal:read/handle（2）, audit_log:read, promo:override, points:manage；`member:add` 仅当商户管理员显式授予时启用；**不含 `member:invite` → 维修师档案菜单/路由不可见（直接访问被拒）；转派下拉走 `repair:read` 的选项端点（#3123）** |
| 网点员工 | site_member | 14 | 乐器 **create/read/update/maintain（无 delete、无 price）**, repair start/complete/accept（3）, 媒体 upload/delete（2）, 订单 create/read/update/amount_edit（4）, audit_log:read；**无 `instrument:delete`** |
| 商户直属员工 | merchant_staff | 14 | 乐器 create/read/update/maintain + repair read/start/complete/accept + 媒体 upload/delete + 订单 create/read/update + audit_log；**无 `instrument:delete`、无 `instrument:price`、无 `order:amount_edit`** |
| 维修工程师 | repair_technician | 4 | instrument:read, instrument:maintain, repair:start, repair:complete |
| 顾客 | customer | 0 | 模板为空（所有权模型，不依赖 cus_perm；订单/申诉通过业务路由放行） |

### 4.1.1 平台员工（PlatformStaff，#1795 T6 / #1787）

> **管理入口（#1897，2026-09-13 决策）**：平台员工**管理**仅**系统管理员**可用（PC 菜单/路由与 API 双重门控）；成员列表以当前操作员 oid（其顶级组织）为过滤条件并按 role（staff/系统管理员）筛选，**不依赖** `PLATFORM_ROOT_ORG_ID`。本节下方的 env 识别仅用于请求态 PlatformStaff 业务角色（未配置时该分支不触发）。

**识别方式**: 由 `PLATFORM_ROOT_ORG_ID` 环境变量指定的 IAM 根组织成员，或 IAM 绑定平台员工角色模板。

| 属性 | 值 |
|------|-----|
| 权限基础 | **sys_perm 用户类**（`SysPermUserUpdate` = bit 18 / `SysPermUserList` = bit 16）——**非 cus_perm** |
| 数据可见性 | **全用户可见（非 org 隔离）**——实名审核队列等平台级操作；商户数据仍 tenant 隔离 |
| 核心职责 | 实名核身人工审核队列（`GET/POST /admin/face-review/*`）、平台级用户管理 |
| 边界 | 不可见顾客证件照之外的敏感字段（身份证号明文）；商户业务数据仍按 tenant 隔离 |
| 配置 | `PLATFORM_ROOT_ORG_ID=<根组织 UUID>`（.env，获取方式见 docs/topics/wechat/weapp.md） |
| 配错后果 | 平台员工识别失败 → 审核队列 403（不影响普通商户/顾客流程） |

### 4.2 完整对照矩阵

> 矩阵与 `backend/services/role_templates.go` 的 `AllRoleTemplates` 实际模板逐码一致（#3568 修正历史漂移：site_member / merchant_staff 不含 `instrument:delete`；site_admin 含 `instrument:delete`；补齐 `mall_image:manage`、`repair:start/complete/accept`、`repair:read`、`media_delete` 等行；#3516 增加 `order:amount_edit` 行，默认授予 `site_admin` / `site_member`）。

| 权限代码 | 命名空间管理员 | 商户管理员 | 网点管理员 | 网点员工 | 商户直属员工 | 维修工程师 | 顾客 |
|----------|:---------:|:--------:|:--------:|:------:|:----------:|:---------:|:---:|
| instrument:create | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| instrument:read | ❌ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| instrument:update | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| instrument:delete | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| instrument:price | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| instrument:price_config | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| instrument:maintain | ❌ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| repair:read | ❌ | ✅ | ✅ | ❌ | ✅ | ❌ | ❌ |
| repair:start | ❌ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| repair:complete | ❌ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌ |
| repair:accept | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| instrument:media_upload | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| instrument:media_display | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| instrument:media_delete | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| order:create | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| order:read | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| order:update | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| order:cancel | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| order:amount_edit | ❌ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ |
| appeal:create | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| appeal:read | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| appeal:handle | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| audit_log:read | ❌ | ✅ | ✅ | ✅ | ✅ | ❌ | ❌ |
| category:manage | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| attribute:manage | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| banner:manage | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| mall_image:manage | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| rebate:manage | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| promo:manage | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| promo:override | ❌ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ |
| points:manage | ✅ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| membership:manage | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| member:invite | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |

> **#2129 角色模板新增**：`merchant_staff`（**商户直属员工**，不挂靠网点）——cus_perm = 乐器 create/read/update/maintain + repair read/start/complete/accept + 媒体 upload/delete + 订单 create/read/update + audit_log（共 14 码；不含 `instrument:delete` / `instrument:price` / `order:amount_edit`）；用于区分商户直属与网点员工（前端据此对 `site_staff` 隐藏维修服务入口）。
> **维修域角色权威口径（#3656 Rev3，Owner 2026-12-20 定稿）**：
> - **当前登录组织上下文唯一权威**：能力只按当前登录组织（当前 org 的 relation role + `fn_roles`）判定——商户级 `merchant_admin`/`merchant_staff`/`repair_technician`，网点级 `site_admin`/`site_member`；**不合并其它组织**、本地 `site_members.roles` / `users.roles` 做能力放大；读侧 `resolveRepairCallerScope` 输出 `repair_access`，PC/移动端只消费它。
> - **网点上下文显式丢弃 `repair_technician`**（即使 IAM 历史/脏数据 `fn_roles` 含 tech）：网点级只有维修工单能力（`tabs=["warranty"]`，`work_scopes=["all","mine"]`），无服务单 Tab/工作台/认领；服务单接口 403（列表 40300/40305、详情 40300）。
> - **商户上下文矩阵**：商户员工（`merchant_admin`/`merchant_staff`）→ 服务单 `all`、工单 `all`/`unassigned`；纯维修师（`repair_technician`）→ 服务单 `mine`（`technician_id` Sub/本地 id 双键）、工单 `mine`（`worker_id` 本人，不含本人创建）/`unassigned`（`worker_id` 空且非终态），可认领；组合身份（维修师+管理/员工）→ 服务单 `all`/`mine`、工单 `all`/`mine`/`unassigned`，可认领；服务单无 `unassigned`；越权 scope 403，非法 scope 400。
> - **平台/系统管理员不参与**：`namespace_admin`/`sys_admin`/`system_admin`/`platform_staff` 不在维修管理入口与接口放行范围（`REPAIR_LIST_PERMISSION.excludeSystemRoles` + 后端 `IsPlatformAdmin` 拒绝），`/site-members/me` 返回空 `repair_access`。
> - **网点技师写入守卫**：网点组织不得绑定 `repair_technician`——`technician_profile` 创建/启用前校验 `IsSiteDomainOrg`（网点域 400/40002，调用 IAM 前拒绝）；`ensureSiteMember` 写回时剥离 `repair_technician`、保留 `site_admin`/`site_member`；只读巡检脚本 `scripts/audit-site-technician-3656.sh` + runbook `docs/ops/repair-3656-163-account-fix.md`（163 历史异常修正归 Ops Follow-up，AI 不改预生产/生产数据）。
> - **顾客**：保持按本人 `user_id` 只读；不得读取内部工单/服务单。
> - **无权限模板位变更**：不修改 `backend/services/role_templates.go`，不新增/调整权限模板或权限码；`GET /api/admin/repair-services`、`GET /api/merchant/repair-requests`、`POST /api/repair-requests/:id/claim` 门控均为 handler 内统一谓词（无能力 403/40300 或 40305）。
> - 旧「JWT fn_roles 权威并集本地 site_members」「店员/网点员工双 Tab 可见服务单」「`scope=site`」口径已由本节取代。

> **#2462 / #2626 `users.role` 与 `users.roles` 的写入语义（强制）**：两列都是 IAM 的派生镜像（`DeriveRoles` 产出），创建时按用户类型写入并与域表保持一致——
> - `merchant_direct`（商户直属员工）→ 功能角色 `merchant_staff`（`users.roles` 含该码，`users.role` 为其派生主角色），且 `merchant_members.role = merchant_staff`；
> - `site_staff`（网点员工）→ 功能角色 `site_member|site_admin`（`users.roles` 含该码），且 `site_members.role` 与之一致；
> - `repair_technician`（维修师傅）→ 功能角色 `repair_technician`（建 `technician_profiles`，不写 `merchant_members`）。
>
> 编辑时角色**未变化**（`role` 提交值等于现值）视为未变更：不写 `users.role` / `users.roles`、不写域表、不触发 IAM 角色同步。
> 存量脏数据（`merchant_members.role='site_member'` 且无 `site_members` 行）只出**只读清单**（`scripts/report-merchant-direct-role-drift-2462.sh`），回填需 Owner 显式授权（`OWNER_APPROVED_MERCHANT_DIRECT_ROLE=1`），禁止静默改名。

### 4.2.1 能力回收（#3275）

> 回收是写入的**对称面**：`users.role` / `users.roles` 只是 IAM 的派生镜像，能力本身必须由本节的链路撤销，
> 否则「降权不回收」会让前技师继续持有 `repair_technician`（#2505 同类缺陷）。

- **三条回收路径**（唯一实现 `backend/handlers/technician_capability.go::revokeTechnicianCapability`，handler 不得各自拼 IAM 调用）：
  1. 商户直属成员移除 `DELETE /api/admin/merchants/:id/members/:uid` → 只回收该商户 org 的 active 档案；
  2. 平台账号停用 `POST /api/admin/user-management/:id/mark-deleted` → 回收该用户**全部租户**的 active 档案；
  3. 档案停用 `PUT /api/technician-profiles/:id/status`（`inactive`）→ 回收该单条档案（#3258 D-3）。
- **顺序 fail-closed**：先 IAM 逐码移除 `repair_technician`，全部成功后才在**单事务**内把档案置 `inactive`、
  重算 `users.role` 派生并写审计；IAM 失败 → **本地零变更** + `500`（禁止 log 后继续返回 200）。
  IAM 返回 404 的两类「前置缺失」都 = 回收完成（幂等），不判失败：`user not found in organization`
  （该 org 无 active 关系：已解绑/已停用）与 `role not assigned to user`（能力本来就没分配）。
  其它 404（未知端点 / 网关页）与 403 / 5xx / 超时仍报错（fail-closed）。三条回收路径共用同一客户端判定。
- **镜像口径**：本链路只重算 `users.role`（`reconcileUserCache`）。`users.roles` 的唯一 owner 是
  `services.DeriveRoles`，回收**不写**该列，它在下一次派生（登录/角色变更）时才收敛（#2647/#2657）。
- **只移除 `repair_technician`**：`merchant_staff` / `site_member` / `customer` 一律保留（员工 + 技师的 fn 并集不得被覆盖）。
- **网点级移除不回收**（`DELETE /api/sites/:id/members/:uid`）：技师是**商户级**身份，网点解绑不得误撤商户能力。
- **命名空间管理员创建的档案不属于商户成员能力域**（D8）：此类档案的 `tenant_id` = 命名空间租户
  （`backend/handlers/technician_profile.go` 在操作者无商户上下文时取 `middleware.GetTenantID`），
  能力落在命名空间 org，不满足 `IsMerchantLevelTechnician` 的 `oid == tid == 商户 org`，因此
  商户成员移除只按 `tenant_id = merchant.OrgID` 收窄、不命中属**预期**；其回收走
  `PUT /api/technician-profiles/:id/status`（`inactive`），账号停用路径（`tenant=""`，全租户）同样覆盖。
- **审计动作**：`revoke_technician_capability`（`resource_type=technician_profile`，`details` 恒含
  `source = member_remove | account_disable`、`org_id`、`code=repair_technician`）。
- **禁止直接删档案行**：撤销只有 `status=inactive` 一条路；人工行删除留下的 fn 残留与回收 runbook 见
  `docs/ops/technician-capability.md`。

### 4.3 系统级角色对 cus_perm 门控路由的放行（#1964）

> `RequireCusPerm` / `RequireAnyCusPerm`（`backend/middleware/permissions.go`）在检查
> cus_perm 位图**之前**，对**系统级角色**直接放行：

| 业务角色 | 判定（`GetBusinessRole`） | 放行理由 |
|----------|--------------------------|---------|
| `system_admin` | `role=NAMESPACE_ADMIN` 或 `tid==""` 或 `functional_roles` 含 `namespace_admin` | 走 sys_perm 语义，cus_perm 位图不含商户/网点/员工权限位 |
| `platform_staff` | `oid == PLATFORM_ROOT_ORG_ID`（配置时，`#1795 T6`） | 同上（全平台可见） |

- **数据层一致性**：`GetVisibleOrgIDs`（`iam.go`）对上述两者返回 `nil`（全量可见）；本放行使**门控层**与数据层口径一致（此前仅门控层漏放行 → 40305，preweb 仪表盘/库存页报错）。
- **不削弱隔离**：`customer` / `merchant_admin` / `site_admin` / `site_member` / `repair_technician` 仍按下方位图严格校验。
- **前端一致性（#2008）**：前端 `ProtectedRoute` 与菜单亦按 `businessRole ∈ {system_admin, platform_staff}` 判定放行（`frontend-pc/src/config/menuPermissions.js:isSystemLevelRole`），与后端口径统一；system_admin 菜单仍为**治理集**（`getNamespaceAdminMenuKeys`，含 `/appeals`），不展示商户/网点经营菜单。
- `RequireSysPerm` 的 `sys_perm==0` 直通与 `RequireCusPerm` 的 `cus_perm==0` 直通（兼容旧 token）保持不变。
- **例外（#2958）**：`POST /api/iam/users`（IAM 直建账户 + 本地用户，当前前端无调用方）在 **handler 内**按 `user:create`(bit17) **严格**判定——位图缺失即拒绝（不沿用 `sys_perm==0` 直通），且 `site_admin` 一律拒绝；错误面为本表同款 `403`/`40301`/`need_apply`。**全局中间件语义不变**（`RequireSysPerm` / `RequireCusPerm` 的直通口径照旧），改动只作用于该单端点。
- **例外（#2971）**：`PUT /api/iam/users/:id` 在 handler 内按 `user:update`(bit18) **严格**判定（位图缺失 = 拒绝）且 `site_admin` 一律拒绝、`system_admin`/`platform_staff` 豁免；`GET /api/iam/users/search` 与 `GET /api/iam/users/lookup` 仅 `merchant_admin` + 系统级角色，且 `search` 结果集按 `GetVisibleOrgIDs` 过滤（`tenant_id`/`org_id` 双列）。错误面同为 `403`/`40301`/`need_apply`，拒绝早于 IAM 调用。**全局中间件语义不变**。

---

### 4.4 `/site/stock` 管理角色白名单与存量 IAM cus_perm 迁移（#3568）

- **管理角色唯一白名单**：`merchant_admin` / `site_admin`（后端 `middleware.InventoryManagerRoles` / `IsInventoryManager`；前端 `INVENTORY_MANAGER_ROLES` / `isInventoryManagerRole`）。`/site/stock` 菜单与 `/site/stock`、`/site/stock/:id` 路由共用 `INVENTORY_STOCK_PERMISSION`（仅 `businessRoles: [merchant_admin, site_admin]`），`site_member` / `merchant_staff` / `repair_technician` / `customer` 不可见且直输 URL 被拒。
- **库管工作台 `/warehouse` 保留给 `site_member`**：菜单/路由继续按 `instrument:read` + `instrument:update`，`/api/warehouse/*` 端点不加管理角色守卫，`site_member` 可继续发货/确认收货/归还验收。
- **双重兜底**：即使存量 token / relation 快照仍带 `instrument:delete` 位，价格字段读取（`CanViewInstrumentPrice`）、导出裁剪、写价格 403、删除/丢失/定价/导入/库存管理路由守卫全部按业务角色/`RequireRole("ADMIN","OWNER","site_admin")` 判定，旧位不产生越权。
- **移动端员工入口（#3571）**：业务角色权威来源为 `GET /api/users/me` 的 `business_role`（fail-closed，不本地持久化）；前端唯一判据 `frontend-mobile/src/utils/businessRole.js::isInventoryManagerRole` 与 `frontend-mobile/src/hooks/useInventoryManagerRole.js`，可管理白名单 `merchant_admin` / `site_admin`。移动端 `StaffInstruments` 仅管理角色显示「丢失 / 恢复」入口；丢失三页（`/instrument-loss-manage`、`/instrument-loss-register`、`/instrument-loss-detail`）非管理角色直达渲染「无权限访问该页面」（`data-testid="loss-no-permission"`）且不发 `/api/instrument-loss*`、`/api/instruments/:id/lost|restore` 请求；`StaffInstrumentForm` 非管理隐藏「租金设置」且 `POST /api/instruments` 不提交 `base_daily_rate`/`pricing`；`StaffInstrumentDetail` 非管理隐藏「租赁设置」价格块且不显示 `¥0.00` 兜底。
- **启动模板同步**：启动时 `SyncRoleTemplateCusPerm` 会把更新后的角色模板（`site_member`/`merchant_staff` 已移除 `instrument:delete`）写回 IAM role-template。
- **存量 relation cus_perm 迁移**（离线脚本，**默认 dry-run，不在部署/启动自动执行；生产/预生产写 IAM 需 Owner 显式确认**）：

```bash
# 查看离线 fixture 计划（不写；每行 uid|email|cus_perm，无表头行；--fixture - 从 stdin 读取）
printf 'u1|a@b|8\n' | bash scripts/migrate-3568-site-member-cusperm.sh --fixture -
# 离线 fixture 验证（零 IAM 写）
bash scripts/tests/test_migrate_3568.sh
# 实写契约（当前 IAM API 不支持，fail-closed；需 Owner 确认且待 IAM relation 级写 API 就绪）
# IAM_ORG_ID=<org-id> bash scripts/migrate-3568-site-member-cusperm.sh --yes --confirm-rows N
```

脚本仅清除位 3（`instrument:delete`，mask `1<<3`），保留其余所有位（`new = old & ~8`）；已是清除态输出 `ACTION=SKIP`（幂等）；坏行 fail-fast `BAD_ROW=1` exit 3 零写入。

- **live 路径 fail-closed（#3568 审计修复）**：当前 IAM API 不满足迁移所需契约——`GET /api/v1/users/:id` 的 `organizations[]` 不返回 relation 级 `cus_perm`/`cus_perm_ext`，`PUT /api/v1/organizations/:id/users/:uid/customer-permissions` 写的是 `user_permission_overrides`（生效值 `cus_perm` 为 org default ∪ relation ∪ override ∪ role template 的 OR，无法清除 relation/template 位且会丢失 `cus_perm_ext`）。因此 live 发现缺字段时输出 `API_CONTRACT_MISSING=...` + `DB_WRITES=0` + `RESULT: FAIL`（exit 1，绝不静默 `PLAN_UPDATES=0` + `RESULT: PASS`）；live `--yes` 输出 `API_CONTRACT_UNSUPPORTED=relation_cus_perm_write` 拒绝写入（exit 1、零写入）。生产/预生产实际清理须 Owner 显式授权，并先由 IAM 侧提供 relation 级 `cus_perm`/`cus_perm_ext` 读写能力（或按 Owner 授权处理 IAM 库）；未迁移期间旧位不产生越权（见上「双重兜底」）。

## 五、菜单-权限映射

### 5.1 菜单结构

> 来源: `frontend-pc/src/App.jsx` 和 `frontend-pc/src/config/menuPermissions.js`

| 菜单组 | 菜单项 | 路由 | 权限 |
|--------|--------|------|------|
| 基础配置 | 分类设置 | /instruments/categories | cusPerm: category:manage |
| 基础配置 | 属性管理 | /instruments/properties | cusPerm: attribute:manage |
| 基础配置 | 轮播图管理 | /system/banners | cusPerm: banner:manage |
| 经营策略 | 租金设定 | /inventory/rent-setting | cusPerm: instrument:price |
| 经营策略 | 定价策略 | /pricing/config | cusPerm: instrument:price_config |
| 经营策略 | 系统折扣政策 | /system/promo-plans | cusPerm: promo:manage |
| 经营策略 | 维修工单设置 | /repair/settings | cusPerm: instrument:price_config |
| 经营策略 | 返点配置 | /system/rebate-config | cusPerm: rebate:manage |
| 经营策略 | 会员级别管理 | /system/membership-levels | cusPerm: membership:manage |
| 运营管理 | 订单管理 | /orders | cusPerm: order:read |
| 运营管理 | 乐器列表 | /instruments/list | cusPerm: instrument:create/read/update/delete（员工可见，价格字段按管理角色隐藏） |
| 商品管理 | 库存监控 | /site/stock | **businessRoles: merchant_admin / site_admin**（#3568；菜单与 `/site/stock`、`/site/stock/:id` 路由共用 `INVENTORY_STOCK_PERMISSION`；site_member/技工/直属员工/顾客隐藏；`system_admin`/`platform_staff` 走既有系统级旁路且不在治理菜单） |
| 运营管理 | 库管工作台 | /warehouse | cusPerm: instrument:read, instrument:update（#3568 保留给 site_member） |
| 运营管理 | 会话管理 | /maintenance/sessions | cusPerm: instrument:read, instrument:maintain |
| 运营管理 | 中转路由 | /transit-routes | sysPerm: [5] |
| 运营管理 | 逾期告警 | /overdue-alerts | cusPerm: instrument:read |
| 维修管理 | 师傅管理 | /maintenance/workers | cusPerm: instrument:maintain |
| 组织管理 | 网点管理 | /organization/sites | sysPerm: [10] AND cusPerm: [instrument:create, instrument:read] |
| 组织管理 | 人员管理 | /staff | sysPerm: [15] AND cusPerm: [instrument:create, instrument:read] |
| 组织管理 | 维修师档案 | /technician-profiles | cusPerm: member:invite（#3123：商户级人员管理；site_admin/site_member 不可见且直接访问被拒） |
| 组织管理 | 申诉处理 | /appeals | cusPerm: appeal:read |
| 组织管理 | 与 IAM 同步 | /organization/iam-sync | sysPerm: [10] AND cusPerm: [instrument:create, instrument:read] |
| 系统管理 | 商户管理 | /merchants | sysPerm: [5] **OR** businessRole: merchant_admin（本商户，只读且列表收窄；创建/删除/编辑仍仅平台管理员） |
| 系统管理 | 操作日志 | /system/audit-logs | sysPerm: [5] |
| 系统管理 | 权限管理 | /system/permissions | sysPerm: [27] |
| 系统管理 | 警告管理 | /system/warnings | sysPerm: [5] |
| 系统管理 | 警告配置 | /system/warning-settings | sysPerm: [5] |

### 5.2 命名空间管理员白名单绕过

部分菜单项对 `namespace_admin` 角色走**白名单绕过**机制（`getNamespaceAdminMenuKeys()`），即命中白名单后不检查 `cus_perm` 位掩码，直接显示。

```js
// frontend-pc/src/config/menuPermissions.js
function getNamespaceAdminMenuKeys() {
  return ['/', '/merchants', '/system/audit-logs', '/instruments/categories', '/instruments/properties',
    '/system/banners', '/system/promo-plans', '/system/rebate-config', '/system/membership-levels']
}
```

白名单应用场景：
- **菜单渲染**（`App.jsx:385`）：白名单中的菜单项对 namespace_admin 直接可见
- **路由守卫**（`ProtectedRoute.jsx:143`）：白名单中的路由对 namespace_admin 直接放行

> 注：白名单是安全网（补偿 `cus_perm=0` 时的菜单不可见问题），主源仍是 IAM 角色模板 `cus_perm`。

### 5.3 商户管理员的路由级放行（#2546 D13）

商户管理员模板 `sys_perm = 1073740800`（bit 10-29）**不含** tenant bit 5/6/8，因此不能靠 `sys_perm` 进入商户管理。放开方式 = 路由级 `RequireSysPermOrRole(bit, businessRole...)`，**恰好 4 条**：

| 路由 | 中间件 | 数据面 |
|------|--------|--------|
| `GET /api/merchants` | `RequireSysPermOrRole(SysPermTenantList, merchant_admin)` | 按 JWT `oid` 收窄到本商户 |
| `GET /api/merchants/:id` | `RequireSysPermOrRole(SysPermTenantView, merchant_admin)` | 按 `org_id` 收窄 |
| `GET /api/admin/merchants/:id/members` | `RequireSysPermOrRole(SysPermTenantView, merchant_admin)` | `loadMerchantForAccess` |
| `POST /api/merchants/:id/transfer-ownership` | `RequireSysPermOrRole(SysPermTenantUpdate, merchant_admin)` | `loadMerchantForAccess` + IAM 转让 |

仍受 `sys_perm` 门控（商户管理员 `40303`，不得放行）：`POST/PUT/DELETE /api/merchants`、`POST/PUT/DELETE /api/admin/merchants/:id/members`、邀请类端点、前端 `/merchants/new`。

**分账个人接收方扫码授权（#3817）**：
- 管理端 `POST /api/admin/merchant/:id/settlement/receiver-auth` 与 `GET /api/admin/merchant/:id/settlement/receiver-auth/:auth_id` 沿用既有 `settlementConfigAllowed` 作用域（平台管理员本租户全部商户 / 商户管理员本商户，跨租户 `404/40400`），**不新增权限位或角色模板**；
- 公开端点 `POST /api/public/settlement-receiver-auth/:token/confirm` 与 `POST /api/public/settlement-receiver-auth/:token/cancel` **无 JWT**，仅以高熵一次性会话 token 为凭证；服务端兑换 `wx.login` code 获取 openid，不信任客户端 openid，响应仅返回脱敏身份（`receiver_name` / `receiver_account_masked`），不返回原始 openid 或 token；confirm/cancel 幂等与状态校验在服务端事务行锁内完成。

> 不把 bit 5/6 授给商户管理员模板：会连带放开 `/system/user-management`、`/platform-staff`、`/system/warnings` 等平台页。

> **target 侧 owner 守卫（#3255）**——路由层管 caller，handler 管 target：
> - `PUT` / `DELETE /api/sites/:id/members/:uid`：目标若是本组织 OWNER → `403 / 40303` + 「该成员是本组织负责人，请先完成负责人移交」，**0 次 IAM 写、0 次本地写**（守卫排在所有 IAM 写之前）；IAM 关系查询失败 → `502 / 50200`（fail-closed）。
> - `POST /api/merchants/:id/transfer-ownership`：目标**必须已是** `merchant_admin`（`owner ⇒ admin` 不变量），否则 `400 / 40002`「目标用户必须已是商户管理员」，且拒绝路径 0 次 IAM 调用、本地 `admin_uid` 不变。

---

### 5.4 网点创建授权口径（#2602 / beaconiam#515）

> 来源：2026-11-27 预生产实测 —— 商户 ADMIN 建网点被 IAM `403 insufficient permissions` 拒绝，
> tuneloop 又把该 403 压成 `50000` + 英文原文，前端按 #2497 规则降级成「服务器开小差了」。
> Owner 裁定：**商户管理员应能建网点**。

**两层门禁必须同时满足**（缺一即 403）：

| 层 | 判据 | 代码 |
|---|---|---|
| tuneloop 路由 | `sys_perm` bit **12**（organization:create） | `backend/main.go:533` `RequireSysPerm(SysPermOrganizationCreate)` |
| IAM 路由 | 角色级 `PermissionAdmin` 及以上 | beaconiam `cmd/api/main.go` `POST /organizations` |
| IAM handler 范围 | 子组织：`parent` 必须在调用者可见范围（`GetVisibilityScope`）；顶层组织：仅 OWNER 级 | beaconiam `internal/handler/org_handler.go` `authorizeOrgCreate` |

**角色矩阵**：

| 角色 | sys bit 12 | 可建网点的范围 | 顶层组织（新增商户） |
|---|:---:|---|:---:|
| 商户 OWNER | ✅（`tenant_admin` 模板位 10–29） | 本商户 org 及其子树 | ✅ |
| 商户 ADMIN | ✅（同一 `merchant_admin` 模板） | **仅本商户 org 子树**；跨商户/跨命名空间 → 403 | ❌ |
| 网点管理员 / 网点员工 | ❌ | — | ❌ |
| 命名空间管理员 | ❌（位 {5,6,7,8,9,15–19}） | 走平台代建（`merchant_id`）流程，不走本接口 | ✅（IAM 侧） |

**错误码**：`40900` 重名（中文含网点名）/ `40300` 权限不足（中文）/ `40301` 商户归属越权 / `40002` 参数 / `5xx` 中文兜底。详表见 `docs/spec/api/api.md` §4.5.1。


## 六、代码位置索引

### 6.1 后端（Go）

| 文件 | 内容 |
|------|------|
| `backend/middleware/permissions.go` | sys_perm 位码常量定义 (0-29) + RequireSysPerm / RequireCusPerm 中间件 |
| `backend/services/permission_registry.go` | 30 cus_perm 定义 + GetCusPermBit / GetCusPermMapping |
| `backend/services/role_templates.go` | AllRoleTemplates 角色-权限模板 |
| `backend/services/iam_client.go` | SetUserCustomerPermissions / SyncRoleTemplateCusPerm / CreateRoleTemplate |
| `backend/handlers/permission_manage.go` | 成员权限列表 / 设置个人权限 / 分配角色 |
| `backend/handlers/role_manage.go` | 角色 CRUD（调 IAM API + 本地缓存） |
| `backend/main.go` | 路由注册 / 守卫配置 / startup 同步 |

### 6.2 前端（JavaScript）

| 文件 | 内容 |
|------|------|
| `frontend-pc/src/config/menuPermissions.js` | SysPermBits 常量 + checkPermission 函数 |
| `frontend-pc/src/App.jsx` | 菜单结构定义 + 路由注册 |
| `frontend-pc/src/pages/admin/PermissionManage/index.jsx` | 权限管理页（成员权限 + 角色管理） |
| `frontend-pc/src/components/SiteMemberManagement.jsx` | 网点成员角色下拉 |
| `frontend-pc/src/services/api.js` | adminApi (权限管理 API 封装) |

---

## 七、权限检查流程

### 7.1 后端权限检查链路

```
HTTP Request
  → IAMInterceptor (JWT 验证 + 提取 sys_perm/cus_perm/tenant_id)
  → RequireSysPerm(bit) / RequireCusPerm(code) 中间件
  → 位运算判断
  → 放行或 403
```

### 7.2 cus_perm 同步流程（#660 修正）

```
Tuneloop 创建角色 → POST /namespaces/:ns/role-templates (sys_perm=0)
Tuneloop 角色权限 → PUT /role-templates/:id/customer-permissions (cus_perm bitmap)
Tuneloop 分配角色 → POST /users/:id/roles
Tuneloop 个人授权 → PUT /orgs/:id/users/:uid/customer-permissions (raw_bits=true)

IAM JWT 签发时：effective = org.DefaultCusPerm | relation.CusPerm | override.CusPerm | role.CusPerm
```

---

*数据来源: `backend/middleware/permissions.go`、`backend/services/permission_registry.go`、`backend/services/role_templates.go`、`frontend-pc/src/config/menuPermissions.js`、`docs/topics/iam/iam.md`*
