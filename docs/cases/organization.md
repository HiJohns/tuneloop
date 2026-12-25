---
id: O-01
domain: organization
flow: 新建网点
steps:
  - seq: 1
    action: 进入网点管理
    frontend:
      - platform: [pc]
        page: /sites
        role: [merchant_admin, site_admin]
        gate: "拥有 organization:create 权限"
        reach: "组织管理 → 网点管理"
        controls: [网点树, 创建顶级网点按钮]
        displays: [网点树状列表]
        ops:
          - {type: navigate, target: /sites/new}
  - seq: 2
    action: 填写网点表单
    frontend:
      - platform: [pc]
        page: /sites/new
        role: [merchant_admin, site_admin]
        gate: "名称必填"
        reach: ""
        controls: [名称输入, 类型选择(直营店/加盟店), 地址, 电话, 管理员搜索(直营店可选/可零成员), 创建新用户按钮, 所有人搜索(仅加盟店, 必填)]
        displays: [选中管理员姓名/邮箱, 名称重复校验结果]
        ops:
          - {type: interact}
          - {type: api, method: POST, path: /merchant/sites}
    api: {method: POST, path: /merchant/sites, params: [name, type, address, phone, manager_id]}
  - seq: 3
    action: 提交（IAM 绑定）
    frontend:
      - platform: [pc]
        page: /sites/new
        role: [merchant_admin, site_admin]
        gate: ""
        reach: ""
        controls: [提交按钮]
        displays: [网点树更新, 新网点选中]
        ops:
          - {type: api, method: POST, path: /merchant/sites}
          - {type: navigate, target: /sites/:id}
---

# O-01 新建网点

## 前置条件
- 商户管理员或租户全局权限

## 流程
1. 网点管理 → 创建顶级网点
2. 填表单（名称/类型/地址/电话/管理员）
3. 提交 → 后端 IAM 三步绑定（org 创建 + bind + cus_perm + role 模板）
4. 网点树更新

## 关键规则（2026-11-26 组织模型）
- **直营店**（默认唯一可直接创建的形态）：IAM 建 `parent_id = 商户 org_id` 的**分支组织**（`kind=branch`），**没有 OWNER**，只有管理员；**可以零成员**（不指定管理员也能建）
- **加盟店**：法律上独立 → 在命名空间下建**独立组织**（`kind=franchise`）+ 绑定**所有人（OWNER，必填）** + 建 `org_link(kind=franchise)` 关联当前商户；不允许无 owner 建店
- **合作店**：暂不做（无类型选项、无入口；后续按 `org_link.kind=partner` 扩展）
- 管理员初始角色 site_admin；角色模板由商户 owner 定义，直营店只能分配不能定义
- 本地 site_members 同步

### 组织所有人不变量（Owner 2026-11-26 最终口径）

| 组织类型 | 典型对象 | active OWNER |
|---|---|:---:|
| `namespace` 命名空间组织 | 平台（系统管理员） | **恰好 1** |
| `tenant` 商户组织 | 商户 / 租户 | **恰好 1** |
| `franchise` 加盟网点 | 加盟店 | **恰好 1** |
| `branch` 直营网点 | 直营店、平台直属中转网点 | **必须 0**（只有 admin） |
| `partner` 合作店 | 暂不做 | 启用时按独立组织 = 1 |

- 「有没有 owner」即「独立组织 / 分支机构」的判据；owner 的唯一权威在 **IAM**（本地表只是缓存，不得自行判定谁是所有人）。
- OWNER 唯一、不能删除，只能**转让**（转让后原 OWNER 降 ADMIN）；转让入口在 **PC 后台 → 商户详情 → 所有人**。

### 谁能建网点（#2602 / beaconiam#515，Owner 2026-11-27 裁定）

| 角色 | 能否建网点 | 范围 |
|---|:---:|---|
| 商户 **OWNER** | ✅ | 本商户 |
| 商户 **ADMIN** | ✅（本轮解锁：此前被 IAM 角色级 `RequirePermission(OWNER)` 挡住） | **仅本商户组织子树**；跨商户/跨命名空间 → `403` |
| 网点管理员 / 网点员工 | ❌ | 无 `organization:create` 位 |
| 命名空间管理员 | ❌（走平台代建 `merchant_id` 流程） | — |

- 口径理由：一个商户可以有**多名管理员**（OWNER 唯一且只能转让，日常开店不应只能找 OWNER）。
- 但**顶层组织**（= 新增商户）仍只允许 OWNER 级创建，ADMIN 一律拒绝——防止「改一个 parent_id 就建出一个新商户」。
- 失败提示：`40300` → 中文「权限不足：当前账号无权在该商户下创建网点」；`40900` → 中文重名（含网点名）。

## 验收
- `go test -run TestOrgManagement ./handlers/ -v`
- 预生产：商户 ADMIN 建网点成功 / 跨商户 parent → 403 / 顶层组织 → 403（见 `docs/ops/verify-1.0.102-runbook.md` 第 13–14 项）

---
id: O-02
domain: organization
flow: 网点人员管理
steps:
  - seq: 1
    action: 查看人员列表
    frontend:
      - platform: [pc]
        page: /sites/:id/members
        role: [merchant_admin]
        gate: "商户管理员或租户全局权限"
        reach: "网点详情 → 人员"
        controls: [用户搜索框, 创建新用户按钮, 角色切换, 移除按钮]
        displays: [用户名, 角色类别, 操作]
        ops:
          - {type: api, method: GET, path: /sites/:id/members}
    api: {method: GET, path: /sites/:id/members, params: []}
  - seq: 2
    action: 添加成员
    frontend:
      - platform: [pc]
        page: /sites/:id/members
        role: [merchant_admin]
        gate: ""
        reach: ""
        controls: [多选用户, 确认添加按钮]
        displays: [已选用户列表]
        ops:
          - {type: api, method: POST, path: /sites/:id/members}
    api: {method: POST, path: /sites/:id/members, params: [user_ids, role]}
  - seq: 3
    action: 切换角色
    frontend:
      - platform: [pc]
        page: /sites/:id/members
        role: [merchant_admin]
        gate: "非最后一名管理员"
        reach: ""
        controls: [角色下拉]
        displays: []
        ops:
          - {type: api, method: PUT, path: /sites/:id/members/:uid}
    api: {method: PUT, path: /sites/:id/members/:uid, params: [role]}
---

# O-02 网点人员管理

> **v2 口径（#3122，#3493/#3496/#3499 2026-12-14 修订）**：成员添加/邀请的权威用例见 [`member-invitation-v2.md`](./member-invitation-v2.md)。本节的 P1/P2/P3 与“申请加入”字段是旧口径，迁移完成前以 v2 为准：未注册→新建（审批后 IAM 建号；邮箱选填，`password_mode=none` 时有邮箱发邀请邮件、无邮箱走管理端绑定二维码+扫码合并 X→Y、姓名保留为组织昵称；无绑定账户时先进入邀请专用简化注册页（免会员费/无证件实名）创建基础顾客 Y 再合并；`auto`/`manual` 直接激活）；已注册非本商户→邀请（默认需审批，`member:add` 可免审批）；已注册同商户→邀请（免审批）；一人可同时属于多个商户。

## 前置条件
- 商户管理员

## 流程
1. 人员列表 → 搜索/新建用户
2. 添加成员（IAM 三步绑定，初始 site_member）
3. 切换角色（site_admin↔site_member，IAM 同步）
4. 移除成员（#3623）：网点管理员仅有「申请转出」动作 → 商户管理员在「申请/邀请管理 → 转出申请」审批；审批通过后按审批时点身份分流，最后一名管理员保护保持

## 关键规则
- 角色名映射：site_admin→ADMIN, site_member→STAFF, worker→WORKER
- 最后一名管理员不可切换/移除
- **添加成员（#2025 D2 裁定）**：
  - 目标是**本系统既有用户**（已在 users/relations 中）→ 绑定即时生效，无需确认
  - 目标是**手机号已注册但未在本组织**的人 → **不得由管理员挂接**（一人一号）：返回 40902「请让本人登录后自助加入」；身份追加仅限本人自助
- **角色（#2035）**：成员可具**多个角色**（一店多角色，如 员工 + 维修师傅）；`PUT /sites/:id/members/:uid` 接受 `roles[]`（`role` 为主角色，兼容单角色旧调用）；IAM `functional_roles` 承载全集
- **移除成员 = 转出申请 → 商户管理员审批（#3623，取代旧「网点直接移除」口径）**：
  - **网点管理员只有「申请转出」一个动作**：不再直接调用 `DELETE /api/sites/:id/members/:uid`（该端点对 site_admin 返回 `403/40301`「网点管理员不能直接移除成员，请提交转出申请」，零 IAM、零删除）；只能对本网点 active 成员提交转出申请（`POST /api/sites/:id/members/:uid/transfer-requests`，同网点+同用户唯一 pending，禁止自批，审批前不产生任何解绑/删除副作用）。
  - **商户管理员审批**（`GET/POST /api/admin/member-transfer-requests*`，`member:invite`，本商户隔离）：审批时点**重新判定**目标当前全部 active 身份（全部网点 `site_members` + 直属 `merchant_members` + 技师 `technician_profiles`），不以提交时快照替代；目标已不在申请网点 → `409/40910` 零写入。
    - **多身份**（存在其它网点/商户直属/维修师任一身份）→ 仅解绑申请网点的 IAM 组织关系、删除该网点 `site_members` 行，保留其它网点/商户直属/维修师身份与权限；申请 `decision_scope=site_only`、`identity_result=multi`，审计 `SITE_MEMBER_TRANSFER_APPROVED`。
    - **单身份**（仅申请网点一个身份）→ **商户级开除**：解绑商户 org + 该商户下全部网点 org、先回收维修师能力、删除 `merchant_members`/`site_members`、技师档案置 `inactive`，保留 `users` 账户 active 可继续以顾客登录/可重新加入；申请 `decision_scope=merchant_dismiss`、`identity_result=single`，审计 `OFFBOARD_MEMBER`（含 `source=site_transfer_request`、`request_id`、`unbind_scope`、`local_removed`）。
    - **拒绝**：仅记录 `rejected` + `reject_reason` + 通知申请人/目标，不调 IAM、不解绑、不删成员。
    - IAM 失败必须显式返回（禁止静默吞错/半态）；已解绑 org 的 404 按幂等成功支持重试。
  - **商户管理员直接移除**（`DELETE /api/admin/merchants/:id/members/:uid`）与单身份开除同源级联：解绑商户 org + 全部网点 org + 回收技师能力 + 三表清理 + 保留 `users` 为顾客 + `OFFBOARD_MEMBER` 审计（`source=merchant_member_remove`）。
  - 审计记录完整（操作者、申请 id、身份判定结果、身份快照、解绑范围、本地清理计数）；通知类型 `member_transfer_application` / `member_transfer_requested` / `member_transfer_approved` / `member_transfer_rejected`。
  - 只有**系统管理员（namespace_admin）**可真正删除用户；商户管理员与网点转出流程**不得**调用 IAM 全局删除。
  - 离职时其在办维修单（`inspecting/quoted/repairing/return_pending`）**挂空**（`worker_id=NULL` + 记录原因），调度显示「待接手」；完整转派手续见 #2568 设计稿。
- **加入网点门禁（#2114，各级管各级）**：网点管理员**只能直接添加/邀请「已是本商户成员」的用户**（P1）；对**非商户成员**（P2 已注册 / P3 未注册）→ 弹「您没有权限邀请该用户，需商户管理员同意，是否提出申请？」→「是」则提交**邀请申请**（`POST /sites/:id/members/apply`），由商户管理员在「邀请管理」审批
- **各级管各级（#2114）**：网点解绑**只解除本网点关系**（IAM 不再上溯删除商户根 member）；商户「开除」= 解绑**商户级**关系并**级联解绑该商户全部网点**；**删除用户仅系统管理员**（namespace_admin）；用户不跨 namespace
- **判定「是否商户成员」**：以 IAM 上**商户根组织关系存在**为准（`member` 或 `staff` 均算；`member` 是平凡角色，仅用于枚举）

---
id: O-03
domain: organization
flow: 删除网点
steps:
  - seq: 1
    action: 删除网点
    frontend:
      - platform: [pc]
        page: /sites/:id
        role: [merchant_admin]
        gate: "通过前置检查"
        reach: "网点详情 → 删除"
        controls: [删除按钮]
        displays: [资产校验提示, 人员校验提示]
        ops:
          - {type: api, method: DELETE, path: /merchant/sites/:id}
    api: {method: DELETE, path: /merchant/sites/:id, params: []}
---

# O-03 删除网点

## 前置条件
- 商户管理员

## 流程
1. 删除前校验：无 available/rented 乐器 + 无成员
2. 通过后删除

## 关键规则
- 有在库乐器 → "请先转移资产"
- 有在租乐器 → "请先处理在租订单"
- 有成员 → "请先移除所有成员"

## 删除语义（#2025 D4 裁定）
- **网点删除**：级联解除该网点全部成员 relation（用户记录保留）
- **商户删除**：级联解除商户 relation + 全部下属网点 relation
- **用户记录**：任何组织删除都不删除 `users`；系统管理员的「标记删除」仅解除全部关联 + 标记状态（可重新加回）

---


---
id: O-03
domain: organization
flow: 商户所有人（OWNER）与管理员（ADMIN）
steps:
  - seq: 1
    action: 查看商户所有人
    frontend:
      - platform: [pc]
        page: /merchants/:id
        role: [merchant_admin]
        reach: "菜单「商户管理」（businessRole=merchant_admin 可见，列表收窄到本商户）→ 本商户详情 → 所有人 Tab"
        controls: [所有人（唯一）卡片, 转让所有权按钮, 管理员列表]
        displays: [所有人姓名/邮箱/加入时间, 管理员姓名/邮箱/加入时间]
        ops:
          - {type: api, method: GET, path: /admin/merchants/:id/members}
  - seq: 2
    action: 转让所有权
    frontend:
      - platform: [pc]
        page: /merchants/:id
        role: [merchant_admin]
        gate: "viewer_is_owner=true（归一化 merchants.admin_uid = 当前登录账号的本地 users.id；禁止用平台级 JWT is_owner）"
        reach: "菜单「商户管理」→ 本商户详情 → 所有人 Tab → 转让所有权"
        controls: [目标成员选择（仅本商户 active 成员）, 二次确认（展示「转让后你将成为管理员」）]
        empty_states: ["admin_uid 无值 → 未锚定所有人（请联系平台核对）", "admin_uid 有值但两种 ID 空间都不命中 → 成员记录缺失，请联系平台"]
        ops:
          - {type: api, method: POST, path: /api/merchants/:id/transfer-ownership}
    # 服务器端动作：
    #   1. IAM POST /organizations/:org/transfer-ownership {user_id}（单事务：旧 OWNER→ADMIN、目标→OWNER、perm_version 递增、审计）
    #   2. 本地同步（单事务）：所有权指针 = merchants.admin_uid，转让即搬指针
    #      （admin_uid = 目标本地 id、admin_pending=false），并把目标 merchant_members.role 提升为 merchant_admin；
    #      两者必须同事务成功，任一 RowsAffected != 1 或报错 → 回滚 + 500/50000（请联系平台人工核对）；
    #      旧 OWNER 行保持 merchant_admin —— merchant_members.role 只表达业务角色，OWNER/ADMIN 同为 merchant_admin
    #   3. 业务角色不变：tuneloop 以 tid == oid 判定 merchant_admin（backend/middleware/iam.go），
    #      原 OWNER 降为 ADMIN 后仍是 merchant_admin，仅失去 IAM 侧「删组织/定义角色模板」
    #   4. 失败不落本地：IAM 403/404/409/400/5xx 一律显式返回（40303/40400/40900/40002/50200）
  - seq: 3
    action: 添加管理员（非所有人）
    frontend:
      - platform: [pc]
        page: /merchants/:id
        role: [tenant_admin]
        reach: "所有人 Tab → 添加管理员"
        controls: [添加管理员按钮, 新建用户/绑定现有用户表单]
        # 只能创建 ADMIN，不再有「设为负责人」选项
        displays: [姓名/用户名/邮箱/电话表单, 跳过邮箱验证]
        ops:
          - {type: api, method: POST, path: /admin/merchants/:id/members}
    # 服务器端动作：成员 bind 走 merchantMemberIAMRole → IAM role = ADMIN；
    # 显式 role=OWNER/owner 请求返回 400/40002（提示走转让），不得静默写成第二个 OWNER。
---

# O-03 商户所有人（OWNER）与管理员（ADMIN）

## 前置条件
- 租户管理员，已进入商户详情

## 关键规则（2026-11-26 OWNER 模型）
- **每商户恰好 1 个所有人（OWNER）**：IAM `user_org_relations` 部分唯一索引保证；负责人不再是「可多个的商户管理员」
- **本地所有权指针 = `merchants.admin_uid`**：`merchant_members.role` 只表达业务角色（OWNER 与 ADMIN 同为 `merchant_admin`），本地**没有** `is_owner` 列（接口下发的 `is_owner` 只是按 `admin_uid` 计算的响应字段）
- **`admin_uid` 读取侧 ID 空间归一化**（#2546 D1b）：命中 `users.id` 直接用；否则按 `users.iam_sub = admin_uid` 解析本地 id；两者都不命中 → `owner_uid=""` 且前端提示「成员记录缺失」（与「未锚定所有人」区分）；存量写入侧不一致由 #2553 收敛
- **OWNER 不能删除、不能降级、不能清空**：唯一合法路径是「转让所有权」——原 OWNER 自动降为 ADMIN；`PUT /api/merchants/:id` 的 `admin_uid` 变化同样走转让端点，置空 → `40002`
- **添加成员/改角色只能写 ADMIN**：成员 bind 用 `merchantMemberIAMRole`（`merchant_admin → ADMIN`）；显式 `role=OWNER` 请求 `400/40002`
- 管理员（ADMIN）可多个；可建子组织（直营店）、加成员、分配角色、设直授权限
- OWNER 独占：删除组织、定义/修改角色模板、改角色模板权限位
- 业务角色不变：`tid == oid` 判定 merchant_admin，故原 OWNER 降 ADMIN 后 tuneloop 内仍是商户管理员
- 与网点成员「最后一名管理员保护」（O-01）不再同语义：网点没有 OWNER，只有管理员

## 语义变更记录
- 旧用例（#1718）：「负责人 = 商户管理员，可多个」「不得删除最后一个负责人」→ 已被 2026-11-26 OWNER 模型取代（beaconiam#508）

---

# O-04 加入商户/网点的三种情形与「邀请申请」审批（#2114）

## 前置条件
- 网点管理员在网点人员管理页添加成员；商户管理员负责审批

## 三种情形（P1/P2/P3）
| 情形 | 状态 | 网点管理员动作 |
|------|------|----------------|
| **P1** | 已是本商户成员（IAM 商户根关系 active） | 直接绑定/邀请到本网点（`POST /sites/:id/members`，IAM bind 目标网点 + 角色） |
| **P2** | 已在平台注册，但非本商户成员 | **不可直接邀请** → 提交**邀请申请** |
| **P3** | 尚未在平台注册 | 同 P2 → 提交申请（记录手机/邮箱标识） |

## 申请与审批流程
1. 网点管理员提交申请 → `staff_invites.status = pending_approval`（记录 `requested_by` 网点管理员、目标标识、目标网点角色）
2. 商户管理员收到**通知（带按钮直达「邀请管理」）**
3. 商户管理员在**邀请管理**同意/拒绝：
   - **同意** → 发邀请（`pending`）；P3 在被邀请人**接受时自注册**建号
   - **拒绝** → `rejected` + 原因 → 通知申请人（网点管理员）
4. 被邀请人接受 → 建立 `A:member(+customer)` + `B:member` + `C:{role}` → 通知网点管理员

## 关键规则
- 审批 = 邀请，**同一枚业务权限 `member:invite`**（商户管理员默认拥有，可授予商户直属 staff）
- 邀请有效期 **3 天（72h）**；过期 → `expired`
- 申请去重：同商户+网点+目标处于 `pending_approval/pending` 唯一
- **网点管理员不得直接建号（#2934，O-06）**：网点管理员不能经 `/staff`「创建员工」、「批量导入」或「直发邀请」建立/邀请账户——这些端点（`POST /api/users`、`POST /api/admin/bulk-import/accounts`、`POST /api/sites/:id/invites/send`）对其返回 `403/40301` + 固定文案「仅商户管理员可创建/邀请，请提交申请」，且在任何 IAM 建号之前拦截。网点管理员**唯一**可用路径 = 「申请加入」（`POST /api/sites/:id/members/apply` → `pending_approval`）→ 商户管理员审批发邀请。
- **P1 保持**：`POST /api/sites/:id/members` 的 `user_ids`（已是本商户成员）对网点管理员**仍然允许**直接绑定；`new_users`（P3 建号）返回 `40311 + need_apply`（既有 #2114 口径不变）。
- **转出申请不属于邀请申请（#3623）**：网点成员「转出」使用独立请求实体 `site_member_transfer_requests` 与独立端点/审批入口（`申请/邀请管理 → 转出申请`），不复用 `staff_invites` 状态机。
- **转出通知文案与跳转（#3724）**：`member_transfer_application`（发给商户管理员，`action_type=invite_manage`）直达 `/staff/invites?tab=transfer`；`member_transfer_requested` / `member_transfer_approved` / `member_transfer_rejected` 为信息通知（`action_type=info`），不展示「去处理」、点击不跳转；所有转出通知标题/正文必须包含**目标成员姓名 + 申请网点名**以及审批结果/拒绝原因。

---

# O-05 邀请管理与直属成员管理（#2114）

- **邀请管理**（人员管理子页，`/staff` → 「邀请管理」）：列表展示 提交网点 / 对象姓名 / 邮件 / 职位 / 时间 / 状态（待审批·等待中·已接受·已拒绝）；行内「同意/拒绝」；按钮显示**待审批数徽标**
- **直属成员管理**（人员管理子页）：
  - 商户：商户直属员工（`merchant_staff`，复用现有角色），可直接**邀请/创建**
  - 平台：平台员工（`system_admin`）
- **商户管理员两个「直接创建」入口的语义区分（#2934 裁定）**：
  - `/staff`「创建员工」= **商户直属员工**（`merchant_direct` → `merchant_members`，角色 `merchant_staff`），归属商户根组织；
  - 网点页「添加成员」（`/organization/sites` → 成员，或 `/staff`「网点成员管理」）= **该网点成员**（`site_member` / `site_admin` → `site_members`），归属该网点组织。
  - 两个入口都保留，不得合并：前者是商户直属雇员，后者是网点归属成员，`personnel_type` 与数据面（直属筛选/网点筛选）不同。
- **PC 消息中心（#2114）**：顶栏铃铛 + 未读红点 + 消息列表；`invite_application` 通知可**按钮直达邀请管理**；复用既有 `notifications` 表与端点
- **顾客不允许登录后台**：后台登录上下文不列「顾客」项（beaconiam#491 B5）

---

# O-06 邀请模型 v2：一人一账户 + 商户管理员发邀请（2026-10-16 产品裁定）

> **权威性**：本节为最新裁定；与 O-04/O-05 中「匿名邀请码 / 网点直发 / 管理员创建+初始密码 / 微信多账户并存」冲突处，**以本节为准**。

## 原则
1. **一人一账户**（可落地的约束＝一手机号一账户；**手机号与邮箱均全局唯一**，邮箱填写时唯一；未填写不占唯一键）
2. **邀请一律由商户管理员发出** —— 网点**不可直发**（网点仅可提交「添加成员」申请，由商户管理员审批后发出邀请/建号）
3. 创建员工账户：**手机必填；邮箱选填**（`docs/cases/member-invitation-v2.md` §5；填写邮箱才作为邮件通道）
4. 唯一性在**预建 `status='init'` 阶段**即校验/占用（IAM `idx_users_phone_init` / `idx_users_email_init` / `idx_users_username_init`）

## 两场景
| 场景 | 判定 | 系统动作 | 受邀人动作 |
|---|---|---|---|
| **A 未注册** | 按手机查无账户 | create：审批通过后按 `password_mode`/邮箱处理——`none`+有邮箱发**邀请邮件**（IAM `/confirm` → `/setup-password`）；`none`+无邮箱不发邮件、生成**绑定二维码**（已有个人账户 Y 扫码走既有合并 X→Y；无绑定账户先进入邀请专用简化注册页，**免会员费/无证件实名**，创建基础顾客 Y 后回 Bind 页确认合并；X 废止、姓名保留为组织昵称）；`auto`/`manual` 直接建号激活 | 有邮箱点链接 → 设密码 → 完成；无邮箱扫码/简化注册后确认合并到本人账户 → 完成（Y 无凭据再设登录账号）；有初始密码直接登录 |
| **B 已注册** | 按手机查到账户 | 发**站内消息**（系统消息） | 点击接受 → 完成组织绑定 |

## 账户状态
- 预建账户 `status='init'`（未激活）→ 接受/激活后 `status='active'`
- **未激活（init）的维修师不得在顾客侧前台可见**（维修师列表/详情仅列 active）
- 未接受前账户不可登录（IAM 拒绝 `init` 登录）

## 微信绑定冲突与合并（登录期，对应 P-05）

> **2026-11-26 裁定（Owner + Ken）**：扫码绑定 = 账户合并，语义「顾客账户吃掉员工账户」，权威定义见 #2567。
> - 组织 B 的员工账户 C 的绑定二维码发给顾客 A → A 扫码后提示「将绑定到 {组织}（原员工 {C}），原员工账户将**废止**」→ A 确认；
> - 确认后：**C 置 `obsolete`（废止，保留可追溯、不再登录/不再出现在成员列表）**；**A 绑定到组织 B**，组织 B 成员列表显示 **A**；`users.role/tenant_id/org_id` 经 `reconcileUserCache` 镜像；
> - **密码**：A 尚无密码 → 合并确认后提示「设置登录密码 + 确认密码」；A 已有密码 → 跳过；
> - **审计**：写 `audit_logs`（`ACCOUNT_MERGE`，含 from/to `iam_sub`、组织、来源 `qr_bind`）；**按状态 CAS 幂等**——同步调用与 `user.account_merged` 回调重放/并发只写 1 条；
> - **本地待办/邀请**：C 的 `staff_invites(pending)` → `rejected(reason=account_merged)`、`confirmation_sessions(waiting)` → `cancelled`；IAM 的 `user_task_queues` 归运维侧（tuneloop 不直连 IAM 库）。
>
> **角色规则（#2794，跨仓）**：C 的组织 relation 转入 A 时，**同 org 冲突**（A 已有存活关系）不就地升级 A 的角色——「按角色优先级取高 + `functional_roles` 并集」由
> **beaconiam#522** 在 IAM 共享引擎交付；在此之前本地镜像**不得高于 IAM**：tuneloop 读取 IAM 合并后的最终关系（`GetUserRelations`）逐组织判定，
> IAM 未授权该组织 → **不迁移** C 的 staff 行（行留在已废止的 C），`users.roles` 按 IAM 权威集合覆盖写。禁止在 tuneloop 调 IAM 写接口「补偿」角色。

- 用户以用户名/密码登录后绑定微信，若该微信**已绑定另一账户 Y**：
  1. 提示「发现您已使用此微信号注册有账户，将合并」→ **拒绝**＝放弃绑定（当前账户不变）；**同意**＝执行合并
  2. **合并**：将当前账户 X 的**组织绑定**改为绑定到 Y；X 标记 **`obsolete`（废弃）**；**密码随迁**（X→Y）；**自动登出**
  3. 重新登录后可见「**切换登录点**」入口
- `obsolete` 账户：不可登录、不可再被邀请；**不可删除**（审计留痕）
- ⚠️ 未决（实现评审）：合并的**业务数据范围**（本流程限"商户邀请全新用户"，理论上 X 无业务数据）；`obsolete` 是否**释放手机号/邮箱唯一键**；合并的**原子性/回滚/审计**、是否通知商户侧

## 实现接入（IAM 已具备，tuneloop 待接线）
- **IAM**：`POST /api/v1/users {status:"pending", callback_url, org_id?, role?}` → 建 init 用户 + 确认会话 + 发邀请邮件；`GET /confirm` → **激活** + 派发 **`user.activated` 回调** + 按参数建组织关系 → 转 `/setup-password` 设密码；`POST /api/users/resend-confirmation` 重发；`status='init'` 唯一索引
- **tuneloop**：`iam_proxy.go` 已支持 `status:"pending"` 分支（当前默认走 `skip_activation=true` 初始密码 → **改为邀请**）；需**注册并处理 IAM 回调**（`HandleIAMCallback` 未注册路由、未处理 `user.activated`）以完成本地组织绑定 / 角色分配（#2032）/ 维修师可见性
- **弃用**：匿名邀请码（`POST /sites/:id/invites` 已于 #2216 删除）、管理员创建+初始密码（统一为邀请）、微信一账户多绑定并存（改为合并）

## 网点人员流转边界（#2448）

- **网点管理员**：只能对本网点已存在的商户成员做网点级管理；新增人员必须提交 **申请**（`members/apply`），不得直接创建/邀请/重置。
- **商户管理员**：可直接创建直属员工/维修师、邀请未绑定用户、将已有商户成员加入任意网点，并审批网点管理员的申请。
- 申请状态机：`pending_approval → pending（已发邀请）→ accepted`，或 `rejected / cancelled / expired(72h)`；审批前不创建 IAM 用户。
- 网点转移默认 **`transfer`**（移出原网点）；商户管理员可显式选择 **`multi_site`** 保留原网点。多网点当前站点以 JWT `oid` 为准（#2449）。
- 复用 #2114 的 `staff_invites`、`members/apply`、审批与通知，不新增重复表；同 `(tenant, site, identifier)` 在 `pending_approval|pending` 唯一，禁止自批。
