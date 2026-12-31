---
id: P-02
domain: administration
flow: 平台管理员用户管理
steps:
  - seq: 1
    action: 查看用户列表
    frontend:
      - platform: [pc]
        page: /system/user-management
        role: [namespace_admin]
        gate: "拥有 sys_perm bit[16]（平台管理员）"
        reach: "系统管理 → 用户管理"
        controls: [搜索框, 导出CSV按钮, 列表表格, 昵称列（可点击）, 操作列（详情/标记删除）]
        displays: [昵称, 微信绑定, 电话, 当前等级, 当前积分（点）, 注册时间, 最新活动, 状态]
        ops:
          - {type: api, method: GET, path: /admin/user-management}
          - {type: interact}
    api: {method: GET, path: /admin/user-management, params: [page, pageSize, search]}
    rule: "#1807 修订：第一列为昵称（nickname，空则回退 username/phone），点击昵称打开详情/编辑 Modal；**#2108 设计变更（覆盖 #1807 的「不再有独立操作列」约束）**：恢复列表「操作」列（详情 + 标记删除危险按钮）——用户台账走查反馈「找不到删除入口」而删除原本仅埋于详情弹窗；当前积分按点显示（1点=1元，后端存分 promo_points/100）；**状态列四态中文：active=可用（绿）/disabled=已禁用（红）/deleted=已删除（橙）/init=待激活（金）**；列表查询豁免 tenant scoping（平台级全量用户，含空租户顾客）"
  - seq: 2
    action: 查看用户详情并编辑
    frontend:
      - platform: [pc]
        page: /system/user-management
        role: [namespace_admin]
        gate: ""
        reach: "列表 → 点击昵称 → Modal 弹窗"
        controls: [等级输入, 积分输入（点）, 禁用/可用开关, 身份证正反面预览, 其他证件预览（含类型）, 保存按钮]
        displays: [当前等级, 当前积分, 当前状态, 身份证正面图, 身份证反面图, 其他证件图（类型标签）]
        ops:
          - {type: api, method: GET, path: /admin/user-management/:id}
          - {type: api, method: PUT, path: /admin/user-management/:id}
    api: {method: PUT, path: /admin/user-management/:id, params: [membership_level_id, promo_points, status]}
    rule: "积分编辑按点（保存时 ×100 转分）；证件照 URL 防双前缀（历史数据存完整 URL /uploads/media/... 直接返回）；其他证件 id_photo_other（readOnly 展示；#3562：类型 `id_photo_other_type` 为现行字段，有值时只读展示中文标签（学生证/教职工证/工作证/其他），空值（历史数据）只读兼容显示「未指定（历史数据）」，不恢复类型编辑）；**#2108**：`personnel_type=staff` 时隐藏顾客专属区块（身份证照片/其他证件照片/介绍信/实名核身）；介绍信 `intro_letter_url` 为历史只读字段（#3162 已退役），有历史值时仍以图片预览展示"
  - seq: 3
    action: 导出用户 CSV
    frontend:
      - platform: [pc]
        page: /system/user-management
        role: [namespace_admin]
        gate: ""
        reach: "列表 → 导出CSV按钮"
        controls: [导出CSV按钮]
        displays: []
        ops:
          - {type: api, method: GET, path: /admin/user-management/export}
    api: {method: GET, path: /admin/user-management/export, params: [search]}
  - seq: 4
    action: 禁用用户登录
    frontend:
      - platform: [pc]
        page: /system/user-management
        role: [namespace_admin]
        gate: ""
        reach: "列表 → 详情 → 禁用开关"
        controls: [禁用/可用开关, 保存按钮]
        displays: [当前状态]
        ops:
          - {type: api, method: PUT, path: /admin/user-management/:id}
    api: {method: PUT, path: /admin/user-management/:id, params: [status]}
---

# P-02 平台管理员用户管理

## 前置条件
- 平台管理员（namespace_admin）已登录 PC 端
- 拥有 sys_perm bit[16]（系统管理权限）

## 流程
1. 系统管理 → 用户管理 → 列表（搜索/分页）
2. 点击昵称 → Modal 弹窗（等级/积分/禁用开关/证件照）
3. 保存 → PUT /admin/user-management/:id
4. 导出 CSV → GET /admin/user-management/export
5. 禁用用户 → 下次登录返回 403"该账户已被禁用"（后端 EnsureLocalUser + WxLogin 双重拦截）

## 关键规则
- 禁用用户对所有认证接口生效（EnsureLocalUser 统一入口）
- 列表字段：nickname（第一列，可点击）, 微信绑定（`wx_user_bindings`，已废弃 `users.wx_openid` —— #2019）, phone, level(会员等级名), points(显示点=分/100), registered_at, last_active(取 UpdatedAt), status
- 搜索覆盖 nickname/name/username/phone/微信绑定 openid（经 `wx_user_bindings` 关联；不再直查 `users.wx_openid`）
- **用户列表（#2025 D4）**：平台级全量用户；提供**标记删除**（解除全部关联，用户记录保留、可重新加回）；既有「顾客列表（不可删）」保留
- **tenant scoping 豁免**：List/Get/Update/Export/AdminUploadIDPhoto/AdminDeleteIdPhoto 使用清空 TenantIDKey 的 context（platformDB）——用户管理是平台级功能，必须显示全部注册用户（含空租户顾客 tenant_id=00000000，否则新注册会员不显示）
- 证件照 URL：resolveStorageKey 防双前缀（key 已含 /uploads/media/ 或 http(s):// 直接返回；历史数据 front/back 误存完整 URL）
- 详情 Modal 展示：身份证正反面（可替换/删除）+ 其他证件照（readOnly；#3562：类型标签为现行字段，有值显示中文标签，空值（历史数据）只读兼容显示「未指定（历史数据）」；不恢复类型编辑，列表不恢复「有照片·类型未定」筛选）
- **#2108 员工门控**：`personnel_type=staff` → 详情 Modal 隐藏顾客专属资料区块（身份证照/其他证件照/介绍信/实名核身概不展示）；禁用/乐币/标记删除保留
- CSV 导出复用列表查询参数（支持搜索过滤），列含 nickname
- 等级输入：membership_level_id（整数），前端默认配置的 level ID
- 积分输入：按点（1点=1元），保存时 Math.round(points*100) 存分（promo_points 为 Cents）

## 验收
- `go test ./handlers/ -count=1` 回归通过
- PC `npm run build` 通过

---

# P-07 邀请与直属成员管理（#2114）

> **v2 口径（#3122；#3493/#3496 2026-12-14 修订）**：本主题的权威用例见 [`member-invitation-v2.md`](./member-invitation-v2.md)。本节的“P3 接受时自注册”“申请加入仅 identifier/role/note”为旧口径；v2 改为：未注册→新建（审批后 IAM 建号；邮箱选填，`password_mode=none` 时有邮箱发邀请邮件设密、无邮箱走绑定二维码+扫码合并 X→Y（X 废止、姓名保留为组织昵称），`auto`/`manual` 直接激活）、已注册非本商户→邀请需审批、已注册同商户→邀请免审批。

> 阶段 2 业务层（各级管各级）。领域契约见 [organization.md](./organization.md) O-02/O-04/O-05；UI 见 [ui.md §3.28](../spec/ui/ui.md)。

## 前置条件
- 商户管理员（`member:invite`）或系统管理员（system_admin）已登录 PC
- 待邀请对象已在本平台注册（手机号/邮箱可定位到账户）

## 流程
1. **邀请管理**（人员管理 → 邀请管理，`/staff/invites`）
   - 网点管理员为非本商户成员（P2 已注册 / P3 未注册）提交加入申请 → `POST /api/sites/:id/members/apply`
   - 商户管理员在列表看到 `pending_approval` → **同意**（`POST /api/admin/invites/:id/approve`，转 `pending` 并发邀请）或 **拒绝**（`POST /api/admin/invites/:id/reject`，带原因）
   - 邀请有效期 72h；被邀请人接受时（移动端「我的 → 系统消息」）自注册/绑定 → `accepted`
2. **直属成员管理**（人员管理 → 直属成员管理，`/staff/direct`）
   - 商户管理员：`GET /api/admin/my-merchant` 取本商户 → 「邀请直属员工」`POST /api/admin/merchants/:id/invites {kind:'merchant_staff'}`；「创建员工」跳 `/staff`
   - **创建维修师**（#2122）：商户管理员在直属成员管理 →「创建维修师」→ `POST /api/users {user_type:'repair_technician'}`（**直属商户**，建师傅档案，不挂靠网点）；网点人员管理不再创建维修师
   - 平台管理员：「邀请平台员工」`POST /api/admin/platform-staff/invites`
3. **消息中心**（PC 顶栏铃铛）：未读徽标 + 列表 + 动作直达（`invite_manage` → `/staff/invites`）

## 关键规则
- **各级管各级**：网点管理员只能直接添加「已是本商户成员」的用户（P1）；其余一律走申请审批（P2/P3 返回 `40311 need_apply`）。商户管理员 / 系统管理员 / 平台员工不受限；中转网点（`type=transit`）豁免（#1938）。
- **审批 = 邀请**：同一枚权限 `member:invite`；`merchant_admin` 模板默认含。
- **`member` 为平凡角色**：仅用于枚举，不参与门禁；判定「是否 B 成员」以 IAM 上 B 关系 active 为准（member 或 staff 均算）。
- **邀请有效期 72h**；先支持单人（一人一行）。
- **P3 自注册**：被邀请人接受时自注册建号（见 [account-lifecycle.md](../ops/account-lifecycle.md)）。
- 前端入口：人员管理「邀请管理」(待审批徽标) + 「直属成员管理」，仅 `merchant_admin`/`system_admin` 可见。

## 验收
- `go build .` + `go test ./handlers/ -run TestMemberInvite2114` 通过
- PC `npm run build`（vite build）通过；ESLint 无新增 `no-undef`
- 端到端：网点管理员申请 → 商户管理员审批 → 被邀请人接受（自注册）→ 关系正确（A:member / B:member / C:role）

---

# P-08 平台/商户创建员工与维修师档案归属（#2247）

## 前置条件
- 平台管理员（namespace_admin，IAM 组织 `is_primary=true`）或商户管理员（OWNER）已登录 PC
- 目标账号已注册且 `status=active`

## 流程
1. **平台管理员创建用户**：`POST /api/users` 不接受商户员工/维修师类型（`site_staff` / `repair_technician` / `merchant_direct`）→ **403 / code 40310**。平台侧创建商户负责人的入口是「创建商户」（`POST /admin/merchants`）。
2. **商户管理员创建员工/维修师**：`POST /api/users {user_type}`
   - 用户 `users.tenant_id`、维修师档案 `technician_profiles.tenant_id`、直属成员 `merchant_members.tenant_id` 统一写**商户 org**
   - 直属员工（`merchant_direct`）只挂本商户（不再按 tenant 任取第一个商户）
3. **商户管理员关联已注册用户为维修师**：`POST /technician-profiles {user_id}`
   - 目标账号必须存在、`status=active`、且属于本商户（`users.tenant_id` 或 `users.org_id` = 商户 org）；否则 400
   - 档案 `tenant_id` = 商户 org

## 关键规则
- **归属锚 = 商户 org**（`merchants.org_id`）；`merchants.tenant_id` 可能是多商户共享值，**不得**用作档案/成员归属。
- `GET /technician-profiles` 读取范围：解析操作者商户 → `tenant_id = 商户 org`；仅当 tenant **唯一**归属一个商户时才作为兼容值追加；共享 tenant 不参与（#2248 同口径）。
- 无法解析商户的操作者（如平台管理员）→ 按自身 tenant 键读取（确定性回退，不再无序命中任意商户）。
- IAM 组织绑定：员工/维修师绑定 `merchant.OrgID`（非 namespace tenant）。
- 历史档案回填：`technician_profiles.tenant_id` 按 `users.tenant_id → merchants.org_id` 规范化（迁移 `20261020001`，执行需授权）。
- **成员详情承载与入口下线（#2393）**：独立维修师档案页/菜单/路由**已下线**，访问 `/technician-profiles` 直接 404；档案随人员管理成员详情抽屉承载，档案段落始终显示。历史档案（如 linghuqi）按 `user_id` 展示，不做数据迁移；成员停用/未激活或档案停用时只读且**停用不删档案**；无档案技师可补录（1:1），非技师成员不提供补录。档案端点仍由 `member:invite`（bit 30）门控（`site_admin` / `site_member` 仅见权限提示，`403 / 40305`）；转派下拉走 `repair:read` 的窄读选项端点（方法 GET；路径 `/api/technician-options`），不受档案页权限影响。

## 验收
- 平台管理员创建维修师 → 403/40310；商户管理员创建 → 档案 tenant = 商户 org
- 非本商户 / 非 active 用户关联维修师 → 400
- 商户管理员列表可见本商户档案；其他商户不可见（含共享 tenant 场景）

## 人员创建/邀请与重置权限（#2448）

### 角色矩阵

| 角色 | 创建账号 | 邀请未绑定用户 | 加入已有商户成员到网点 | 重置密码 |
|---|---|---|---|---|
| 平台管理员 | 平台 staff | 平台级 | — | 平台级 |
| 商户管理员 | 商户直属/维修师 | 允许（`/staff`） | 任意网点 | 有邮箱邮件重置；无邮箱直设归 #2374 |
| 网点管理员 | **禁止**（UI 隐藏 + API 403） | **禁止**；只能提交申请 | 本网点（已有商户成员） | 禁止直设；无邮箱提示由商户管理员处理 |
| 网点成员 | 禁止 | 禁止 | 禁止 | 禁止 |

### 两种流程（只有两种）

- **A. 网点管理员申请 → 商户管理员审批**：网点管理员选择姓名/手机号或邮箱/角色/网点/备注，提交后状态为 `pending_approval`；商户管理员审批后进入 `pending`（已发邀请），被邀请人接受后 `accepted`。
- **B. 商户管理员直接执行**：商户管理员在 `/staff` 或 `/staff/direct` 创建/邀请，成功后按 #2388 的通道分支反馈。

网点管理员页面只保留「网点成员管理」与「申请加入」，**不得显示「创建员工」「批量导入」「邀请」**；后端 `POST /api/users` 对网点管理员返回 **403**，文案：「仅商户管理员可创建/邀请，请提交申请」。

### 申请状态机与约束

```
pending_approval → pending（已发邀请） → accepted
        ├→ rejected
        ├→ cancelled
        └→ expired（72h）
```

- **审批前不得创建 IAM 用户**；外部人员在被批准并接受邀请后才创建账号。
- 同 `(tenant, site, identifier)` 在 `pending_approval|pending` 只允许一条；禁止自批；跨租户冲突 `40911`。
- 失败必须显式：不得静默成功，不得留下不可见 IAM 孤儿（复用 #2369 面板与回滚）。

### 转移语义

- **默认 `transfer`**：加入新网点时移出原网点，避免重复占用。
- 商户管理员可选择 **`multi_site`** 保留原网点；多网点当前站点由 `/users/me.site_id` 按 JWT `oid` 解析（#2449）。

### 移除成员（离职）与删除账号（Owner 2026-11-26 裁定）

| 动作 | 语义 | 谁能做 | 结果 |
|---|---|---|---|
| **申请转出**（#3623） | 网点管理员仅提交转出申请（`site_member_transfer_requests`，同网点+用户唯一 pending）；审批前零 IAM/零删除 | **网点管理员**（本网点 active site_admin） | 等待商户管理员审批；成员列表显示「转出审批中 / 转出被拒绝」 |
| **审批转出（多身份）** | 审批时点重判：存在其它网点/商户直属/维修师身份 → 仅解绑申请网点 IAM 关系 + 删除该网点 `site_members` 行 | **商户管理员**（本商户，`member:invite`） | 其它身份与权限保留；审计 `SITE_MEMBER_TRANSFER_APPROVED` |
| **审批转出（单身份）** | 审批时点仅申请网点一个身份 → **商户级开除**：解绑商户 org + 全部网点 org + 回收技师能力 + 删除 `merchant_members`/`site_members` + 技师 `inactive` + `reconcileUserCache` | **商户管理员** | 保留 `users` 记录（`status=active`、角色回落 `USER`），账号可继续以**顾客**身份登录与下单、可重新加入；审计 `OFFBOARD_MEMBER` |
| **商户管理员直接移除** | `DELETE /api/admin/merchants/:id/members/:uid` 与单身份开除同源级联（全部网点 + 技师回收 + 保留 users） | **商户管理员**（本商户） | 与上同；审计 `OFFBOARD_MEMBER`（`source=merchant_member_remove`） |
| **拒绝转出** | 仅记录 `status=rejected` + 原因 + 通知，不调 IAM、不解绑、不删成员 | **商户管理员** | 成员身份不变；审计 `SITE_MEMBER_TRANSFER_REJECTED` |
| **删除账号** | IAM 全局 `status=deleted`（账号消失） | **仅命名空间管理员（系统管理员）** | 全局不可登录；商户侧入口已移除（`merchant_admin` 模板移除 `sys_perm` bit19） |

- **网点管理员不能直接移除**：`DELETE /api/sites/:id/members/:uid` 对 site_admin 返回 `403/40301`（零 IAM/零删除），只能走「申请转出」→ 商户管理员审批；禁止自批、跨商户审批 `403/40303`；提交后身份变化以审批时点重判为准。
- 事实来源：用户/组织/权限/角色一律以 **IAM** 为准，本地表只是缓存。
- **在办资产**：离职时其在办维修单（`inspecting/quoted/repairing/return_pending`）`worker_id` **挂空** + 记录原因（`record_type=worker_unassigned`），调度列表显示「待接手」；完整转派手续见 #2568 设计稿。
- 直属员工/维修师同样必须有「移除成员（离职）」入口（此前只有「前往人员管理」，导致运营只能点「删除员工」→ 误删账号）。
- 审计：`OFFBOARD_MEMBER`（单）/`OFFBOARD_MEMBERS`（批），含 `org_id`、移除行数、挂空工单数、操作者；转出申请另记 `SITE_MEMBER_TRANSFER_REQUESTED/APPROVED/REJECTED`（含 `operator_id`、`request_id`、`identity_result`、`identities`、`unbind_scope`、`local_removed`）。

### 无邮箱密码重置

- 有邮箱：行内与批量均发送邮件重置。
- 无邮箱（#2374 完成前）：行内/批量统一弹框——标题「该账号未配置邮箱」，正文「无法通过邮件重置密码。请由商户管理员在成员详情中直接设置临时密码（功能对接中）。」，仅「知道了」；**不得发 reset-password 请求**，不得提示已发送。
- 批量混合：有邮箱的正常发送；无邮箱列入 `skipped_no_email` 并明示。

### 编辑员工切换归属网点（#2466）

- 「归属网点」以 `site_members` 主行为事实源（`sites.created_at ASC, site_members.created_at ASC` 首行）。
- 保存 `PUT /users/:id` 且 `site_id` 与主网点不同时：
  - 用户已隶属目标网点 → 删除旧主行（主网点切换，不产生唯一键冲突）；
  - 否则迁移旧主行 `site_id` 到目标网点（保留 role/roles）；
  - 无 `site_members` 行 → 按 `users.role`（缺省 `site_member`）插入目标网点行。
- 仅在组织（org）变化时重绑 IAM：`unbind(旧 org)` → `bind(新 org, toIAMRole(主行角色))`（`site_admin→ADMIN`、`site_member/merchant_staff→STAFF`）→ 按角色模板设置客户权限 → 按主行 `roles` 集合重建 `functional_roles`。
- 失败语义（禁止半态）：任一 IAM 步骤失败 → HTTP 502 +「切换网点失败：…」，本地 `users.org_id` 与 `site_members` 均不变；已完成的 IAM 步骤尽力补偿，补偿失败 → HTTP 500 +「请联系管理员人工核对 IAM 组织关系」+ CRITICAL 日志。
- 审计日志：`user.site_transfer`（`from_site`/`to_site`/`from_org`/`to_org`/`iam_role`）。
- #3623 说明：`PUT /api/users/:id` 主动调岗流程本身不变，不与网点转出申请自动合并/去重；转出审批在审批时点按最新身份重判。
- 目标网点不存在/跨租户/非 active → `400/40001`。
