# 用例合集

> 版本: v1.0
> 最后更新: 2026-09-17
> 来源: cases.md 迁移拆分（#1583）；顶层编号清洗见 cases/README.md

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`，前端必须分列现金退款/乐币退还/退款合计。

## 管理后台菜单分类（#1545 #1573 重构）

> 按"操作对象"划分，替代原"经营策略/运营管理"混叠方案。

| 菜单组 | 含义 | 包含项 | 角色可见性 |
|--------|------|--------|-----------|
| **平台管理** | 平台级实体（人、组织、权限） | 商户、用户、网点、人员、权限、警告 | sysPerm 控制 |
| **商品管理** | 乐器相关配置与库存 | 分类、属性、乐器列表、库存监控 | 分类/属性/乐器列表：cusPerm；**库存监控 `/site/stock`：仅 `merchant_admin` / `site_admin`**（#3568） |
| **交易管理** | 订单流转与库管操作 | 订单、库管工作台、会话管理 | cusPerm |
| **策略配置** | 定价/折扣/返点等规则 | 租金、定价、折扣、维修工单、返点、会员级别、轮播图 | cusPerm |
| **系统设置** | 纯技术运维项 | 内容编辑、仪表盘 | 基础权限 |

**设计原则**：
- 用"操作对象"（平台/商品/交易/策略/系统）而非笼统的"xxx 管理"
- 商户与用户从"系统管理"移到"平台管理"——都是平台上的实体
- 库存从"运营"移到"商品"——乐器库存是商品维度的属性
- 会员级别从"策略"划分——它是定价规则的一部分

**对应用例**：商户管理 → §0.1；用户管理 → §0.2（#1545）；网点管理 → §2.x；库存监控 → §3.x

> **菜单角色可见性（#3568）**：库存监控 `/site/stock` 仅 `merchant_admin` / `site_admin` 可见可进（`site_member` 等隐藏）；库管工作台 `/warehouse` 保留给 `site_member`（发货/确认收货/归还验收）。

---

## 0. 冷启动 (Bootstrapping)

**目标**: 建立系统第一个超级管理员，并锁定初始化入口。

### 0.1 系统初始化流程

1. **访问首页**: 用户访问 `/`
2. **系统检测**: 后端检测 `User` 表是否为空
3. **路由锁定**:
   - 若 `User` 表为空 → 前端自动跳转至 `/setup`
   - 若 `User` 表不为空且访问 `/setup` → 返回 403 或重定向至登录页
4. **创建系统管理员**:
   - 页面显示表单：邮箱、密码
   - 后端动作：
     a. 调用 IAM 创建该用户（角色：Project Admin）
     b. 在 Tuneloop 本地 `users` 表记录 UID
     c. 标记 `is_system_admin = true`
5. **登录循环**: 创建成功后跳转回 `/`，触发 OIDC 流程跳转 IAM 完成首次认证

---

## 0.1 商户管理 (Merchant Management)

**术语对齐**: 商户 (Merchant) → IAM 组织 (Organization)

### 0.1.1 商户列表

**权限**: 仅 JWT 中带有 `project_admin` 声明的用户可见

- 展示字段：商户名称、创建时间、商户唯一代码 (Code/Slug)
- **删除逻辑**: 若该商户下仍有活跃网点或未结清乐器订单，禁止删除

### 0.1.2 商户创建

**表单字段**:
- 商户名称
- 商户代码（用于 URL 或数据隔离标识）
- 联系人信息（姓名、邮箱、电话）
- **指定管理员**: 支持两种场景：
  1. **已有用户** — 搜索 Tab 输入用户名/邮箱/手机，下拉选中，提交 `admin_uid`
  2. **新建用户** — 创建 Tab 填写用户名/姓名/邮箱/手机，提交时 `admin_uid=null`，后端先创建 IAM 用户再创建组织

**后端动作**:
1. 判断 `admin_uid`：
   - 有值 → 场景1，直接使用该用户 ID 创建组织
   - 为 null → 场景2，先调用 IAM `POST /api/v1/users` 创建用户
2. IAM 用户创建：
   - 成功 → 获取 `user_id`，填入 `admin_uid`，继续创建组织
   - 用户名冲突 → 返回 `409` + 已存在用户信息（id/name/email/phone），前端自动切换为场景1
3. 调用 IAM `POST /api/v1/namespaces/:id/organizations` 创建顶级组织
4. IAM 确认后 302 重定向至 `callback_url`，Tuneloop 执行本地同步操作
5. Tuneloop 本地 `merchants` 表记录商户信息及管理员 UID

---

## 0.2 指定用户流程 (User Selection & Provisioning)

**设计思想**: 表单内联、先查后联、无则创建、确认会话。

> **交互模式变更**: 用户搜索与创建功能**直接内嵌在表单中**，不再使用弹窗对话框。
> 搜索框和创建用户按钮作为表单字段的一部分呈现，已选用户以列表形式显示在表单内。

> **商户创建场景特殊说明**: 管理员指定使用双 Tab 结构（搜索/创建），与下文流程一致。区别在于：
> 1. 创建 Tab 提交时 `admin_uid=null`，管理员信息随商户表单一并提交（无需单独「创建并添加」按钮）
> 2. IAM 用户名冲突时后端返回 `409` + 已存在用户详情，前端**自动切换**为搜索 Tab 并预填选中
> 3. 站点/网点成员管理等其他场景不受影响，使用标准流程（见 §0.2.1 - §0.2.4）

### 0.2.1 用户输入与搜索

**界面元素**（内嵌于表单，Tab 切换）:
- **搜索 Tab**：用户搜索输入框（AutoComplete）+ 搜索结果下拉列表
- **创建 Tab**：点击即显示创建表单
- 已选用户列表（显示在 Tab 区域下方）

**交互流程**:
1. 默认为搜索 Tab
2. 在搜索框中输入用户名、邮箱或手机号
3. 系统自动以输入为关键字搜索（debounce 300ms）
4. 下拉框显示搜索结果（最多10项），每项显示：
   - 用户名
   - 匹配的字段（如匹配到邮箱则显示邮箱）
   - 是否已与当前商户关联（associated 标志）
5. 点击结果项添加到已选用户列表
6. 切换到创建 Tab 显示创建表单（隐藏搜索区域）
7. 已选用户始终显示在 Tab 区域下方，可继续搜索添加（多选场景）

**搜索逻辑**:
- 后端分别模糊匹配 name、email、phone 字段
- 返回匹配的用户列表，每项包含：id、name、email、phone、matched_field、associated
- associated=false 表示该用户尚未与当前商户关联

### 0.2.2 已选用户列表

**列表显示**:
- 用户名
- 邮箱
- 手机号
- 删除按钮（每行）
- associated=false 的用户显示醒目标识

**操作**:
- 点击删除按钮从列表中移除用户
- 单选场景（如指定网点管理员）：只显示一条记录，选中后替换已有选择
- 多选场景（如网点增加成员）：显示多条记录，支持批量选择

### 0.2.3 创建新用户

**触发方式**:
- 点击「创建」Tab，直接显示创建表单（无需额外按钮）

**创建表单**（内联展开）:
- 用户名（必填）
- 邮箱（选填，配置后可支持密码重置）
- 手机号（选填）
- 密码设置：支持手动设密或自动生成（12位随机密码）
- 首次登录强制修改密码开关

**四种创建场景**:

| 场景 | admin 操作 | password | 结果 |
|------|-----------|----------|------|
| A | 手动设密 | 提供 | 用户直接激活，无邮件 |
| B | 自动生成（无邮箱） | 空 | 用户激活，前端展示初始密码 |
| C | 自动生成（有邮箱） | 空 | IAM 生成密码 + 发邮件通知 |
| D | 兼容旧流程 | 空 | IAM 发确认邮件 |

**密码规则**（前后端双重校验）:
- 长度 ≥ 8
- 至少 1 个大写字母
- 至少 1 个小写字母
- 至少 1 个数字

**自动生成算法**: 先保证 1 位数字 + 1 位大写 + 1 位小写，再填充 9 位随机字符（大写+小写+数字），最终 shuffle。

**创建成功后流程**:
- 自动生成密码 → 弹出 Modal 展示初始密码（仅展示一次，关闭后无法查看）
- 手动设置密码 → 直接创建成功
- 邮箱为空时，重置密码按钮灰显

### 0.2.4 确认会话 (Confirmation Session)

**架构决策**: 确认流程委托 IAM 管理，Tuneloop 仅接收回调。

**业务规则**:
- 商户创建时，如指定管理员为新用户，IAM 自动发送确认邮件
- 网点添加成员时，**无需确认**（下级组织仅邮件通知）
- 确认提示（仅在商户创建场景）：
  「管理员需在确认邮件中点击确认链接，才会完成商户创建流程」

**IAM 确认流程**:
1. Tuneloop 调用 IAM API 时传入 `callback_url`
2. IAM 创建确认会话（Redis，TTL=24h），发送确认邮件
3. 用户点击邮件中的确认链接 → IAM `GET /confirm?session={id}&action={accept|reject}`
4. IAM 处理确认后 302 重定向至 `callback_url?result=accept|reject|failed`
5. Tuneloop 回调端点接收重定向，执行本地同步操作

**确认类型 (confirm_type)**:
- `create_user`: 用户 status → active
- `create_org`: 用户 status → active + 完成组织绑定；reject → 组织进入孤儿状态（24h 清理）
- `update_user`: 更新用户邮箱
- `bind`: 完成用户与组织绑定

**本地确认会话（状态跟踪）**:
- Tuneloop 本地 `confirmation_sessions` 表仅用于状态跟踪（**2026-11-26 起该表通过迁移正式创建**，此前从未建表、特性不可用；见 #2543）
- 列：`tenant_id/org_id/user_id/confirm_type/confirm_target/merchant_id/action_type/action_target_id/iam_session_id/callback_url/status/message/token(唯一)/expires_at/confirmed_at/created_at/updated_at`
- **IAM 主体必须以 `users.iam_sub` 为准**：确认执行（如 `merchant_admin` 绑定组织）使用 `iam_sub`，`iam_sub` 为空时确认失败、**不得**发 IAM 请求（更不得发送本地 `users.id`）
- 回调时同步更新本地会话状态

**失败处理**:
- 超过24小时未确认 → IAM 自动将状态更新为 expired
- 回调 result=failed → 本地记录失败日志

### 0.2.5 个人密码重置

**触发方式**: 用户在个人中心点击「通过邮件重置密码」

**角色**: 所有已登录用户

**前置条件**: 用户已绑定邮箱（`users.email` 不为空）

**操作流程**:
1. 用户点击「通过邮件重置密码」按钮
2. 弹窗确认：「系统将向您的邮箱 xxx 发送密码重置邮件，邮件中的链接 24 小时内有效」
3. 确认后调用 `POST /api/user/reset-password`
4. 后端检查频率限制：每用户每 30 分钟最多 3 次
5. 后端查本地 `users` 表获取邮箱，验证不为空
6. 后端通过服务认证（client_credentials）调用 beaconiam `POST /api/v1/users/reset-password?user_ids=xxx`
7. beaconiam 创建 ConfirmationSession（ConfirmSetupPassword），发送中文密码重置邮件
8. 用户点击邮件中链接，在 beaconiam 页面设置新密码

**密码重置后 JWT 状态**:
- 现有 tuneloop JWT Token 仍然有效（直到过期）
- 这是 JWT 无状态特性决定的，非 bug
- 如需强制所有会话失效，需 beaconiam 侧支持 Token Revocation List（TRL）
- 用户可主动登出后重新登录

**频率限制**:
- 每用户每 30 分钟最多 3 次
- 超出返回 `42900`：「操作过于频繁，请 30 分钟后再试」

**错误处理**:
- 邮箱为空：「您的账户未绑定邮箱，请联系管理员」
- 发送失败：「邮件发送失败，请稍后重试」

**API 代理端点**:
- `POST /api/user/reset-password` — tuneloop 后端代理转发到 beaconiam
- 不涉及密码输入/存储，仅做代理转发

### 0.2.6 自服务修改密码

**触发方式**: 用户在个人中心点击「修改密码」或首次登录强制改密

**角色**: 所有已登录用户

**操作流程**:
1. 用户在新密码表单填写新密码 + 确认密码
2. 前端校验：8位 + 大写 + 小写 + 数字
3. 调用 `POST /api/user/change-password`（`{ new_password }`）
4. 后端双重校验密码规则
5. 后端通过服务认证调用 IAM `PUT /api/v1/users/:id`（更新 password 字段）
6. IAM 成功后，后端清除本地 `users.force_password_change` 标志
7. 返回成功

**频率限制**: 每用户每 5 分钟最多 3 次

**首次登录强制改密**:
- 创建用户时设置 `force_password_change=true`
- `GET /api/users/me` 返回 `force_password_change` 字段
- 前端 `GET /api/users/me` 检查该标志，true 时重定向到 `/user/change-password?first_login=1`
- 后端 `RequirePasswordNotForceChange` 中间件拦截所有 API（除 `/user/change-password`），返回 40302

### 0.2.7 后端实现要点

**IAM Client 代理层**:
- `GetClientToken()` → IAM Token Endpoint (client_credentials grant) — 仅用于 M2M 场景（回调、定时任务等）
- `ExtractUserToken(c *gin.Context)` → 从请求 cookie 或 Authorization header 提取用户 JWT — 用于用户发起的操作
- 用户发起的操作（创建组织/绑定用户等）使用用户 JWT，确保 IAM 权限检查（Owner/Admin 角色）通过
- M2M 操作（回调处理等）使用 client_credentials
- `CreateOrganization(name, parentID, adminInfo, callbackURL)` → POST /namespaces/:id/organizations
- `CreateOrganizationWithToken(token, ...)` → 同上，使用用户 JWT 认证
- `CreateUser(username, name, email, phone, callbackURL)` → POST /api/v1/users
- `CreateUserWithToken(token, ...)` → 同上，使用用户 JWT 认证
- `UpdateUser(userID, name, email, phone, password, callbackURL)` → PUT /api/v1/users/:id
- `BindUserToOrganization(userID, orgID, role)` → PUT /users/:uid/organizations/:oid/bind
- `BindUserToOrganizationWithToken(token, userID, orgID, role, operatorID)` → 同上，使用用户 JWT 认证
- `UnbindUserFromOrganization(userID, orgID)` → PUT (action=unbind)

**新增 API**:
- `GET /api/iam/users/search?q=xxx&limit=10&merchant_id=xxx` —— 模糊搜索用户，返回关联状态
- `POST /api/iam/users` —— 创建用户（传入 callback_url，移除 skipEmail）
- `PUT /api/iam/users/:id` —— 修改用户（邮箱变更触发 IAM 确认）
- `GET /api/iam/confirmation-callback` —— 接收 IAM 确认回调（302 重定向）

**修改 API**:
- `POST /api/merchants` —— 调用 IAM Create Organization（传入 admin 信息 + callback_url）
- `POST /api/sites` —— 新增调用 IAM Create Organization (parent_id=商户org_id) + IAM 三步绑定管理员
- `POST /api/sites/:id/members` —— 调用 IAM Bind API + SetUserCustomerPermissions + AssignRoleTemplate（三步绑定）
- `PUT /api/sites/:id/members/:uid` —— 调用 IAM UpdateUserRoleInOrg/Bind + AssignRoleTemplate 同步角色变更

**数据模型**:
- `sites.org_id` 语义变更：网点自身的 IAM 组织 ID（非商户的组织 ID）
- **ID 域（#2511）**：`sites.id` 是站点主键、`sites.org_id` 是组织 ID，两者不可互换。`instruments.current_site_id` 只能由「操作者 `site_members.site_id`」或「`order.OrgID` → `sites.id` 反查（`resolveSiteIDByOrg`：单站点直取；多站点优先锚点 `sites.org_id == sites.tenant_id`，否则 `created_at` 最早；0 个不写入 + WARN）」得到，**任何路径不得直接写入组织 ID**（写入即触发 `instruments_current_site_id_fkey` 23503 / 验收门查不到站点）
- `confirmation_sessions` 新增 `iam_session_id`、`callback_url` 字段

### 通用 IAM 绑定三步骤

所有人-组织-角色绑定操作统一遵循以下顺序：

1. **BindUser** — PUT /organizations/:oid/users/:uid/bind (action=bind)，建立 user-org 关系，设置 org role（OWNER|ADMIN|STAFF|WORKER）
2. **SetUserCustomerPermissions** — PUT /organizations/:oid/users/:uid/customer-permissions (raw_bits=true)，按角色模板写个人 cus_perm 位图
3. **AssignRoleTemplateToUserWithToken** — POST /users/:uid/roles (role_ids=[template_id])，分配功能角色模板决定 JWT roles/sys_perm

角色名映射：site_admin→ADMIN, site_member→STAFF, worker→WORKER（兼容旧格式 Manager/Staff）

本地 DB 缓存（site_members/users）在所有 IAM 调用成功后同步写入。

---


---

## 0.3 乐器与订单状态机 (Instrument & Order State Machine)

### Instrument 状态机

乐器自身状态与订单流转状态分离。乐器状态仅反映物理状态：

```mermaid
flowchart TD
  available[可租 available] -- 用户下单 --> reserved[已预约 reserved]
  reserved -- 支付成功 --> rented[租赁中 rented]
  reserved -- 超时/取消 --> available
  rented -- 员工签收归还,完好 --> available
  rented -- 员工签收归还,有损坏 --> maintenance[维修 maintenance]
  maintenance -- 维修完成 --> available
  available -- 经理下架 --> archived[下架 archived]
  archived -- 经理恢复 --> available
  rented -- 物流丢失 --> lost[丢失 lost]
  available -- 经理标记丢失 --> lost
  maintenance -- 无法修复 --> lost
```

| 状态代码 | 中文名 | 说明 |
|----------|--------|------|
| `available` | 可租 | 乐器在库，可供租赁 |
| `reserved` | 已预约 | 订单已创建但未支付，乐器暂时锁定（超时30分钟自动释放） |
| `rented` | 租赁中 | 乐器已租出（含发货/运输/归还途中） |
| `maintenance` | 维修 | 乐器损坏，等待或正在维修 |
| `archived` | 下架 | 乐器已下架，不对外租赁 |
| `lost` | 丢失 | 乐器已丢失（物流丢失或实物灭失） |

### Order 状态机

订单状态覆盖从下单到完成的完整流转：

```mermaid
flowchart TD
  reserved[已预约 reserved] -- 超时未支付 --> cancelled[已取消 cancelled]
  reserved -- 支付成功 --> paid[已支付 paid]
  paid -- 提交发货 --> pending_shipment[待发货 pending_shipment]
  pending_shipment -- 仓库发货 --> in_transit[运输中 in_transit]
  in_transit -- 到达中转站 --> shipped[已发货 shipped]
  shipped -- 用户签收 --> in_lease[租赁中 in_lease]
   in_lease -- 用户申请归还 --> returning[归还中 returning]
   returning -- 仓库验收完好/净现金退款 --> deposit_refunding[结算处理中 deposit_refunding]
   returning -- 仓库验收完好/无现金退款或补缴 --> completed[已完成 completed]
   returning -- 仓库验收有损坏 --> pending_damage_response[待回复 pending_damage_response]
   pending_damage_response -- 客户接受/净现金退款 --> deposit_refunding
   pending_damage_response -- 客户接受/补缴或仅乐币 --> completed
   pending_damage_response -- 客户拒绝申诉 --> damage_appealing[申诉中 damage_appealing]
   damage_appealing -- 商户管理员终裁 --> deposit_refunding
   damage_appealing -- 终裁补缴或仅乐币 --> completed
   deposit_refunding -- REFUND.SUCCESS --> completed
   in_lease -- 租约超期 --> expired[超期 expired]
  expired -- 用户归还 --> returning
  expired -- 用户续期 --> in_lease
  reserved -- 用户取消 --> cancelled
  paid -- 用户取消 --> cancelled
  in_transit -- 用户取消 --> cancelled
  in_lease -- 租转售 --> transferred[已过户 transferred]
```

| 状态代码 | 中文名 | 说明 |
|----------|--------|------|
| `reserved` | 已预约 | 订单已创建，等待支付（30分钟超时自动取消） |
| `paid` | 已支付 | 支付已完成，等待发货 |
| `pending_shipment` | 待发货 | 支付完成，准备物流 |
| `in_transit` | 运输中 | 乐器已发出，到达转运站前（用户可取消） |
| `shipped` | 已发货 | 已到达目的地（不可取消） |
| `in_lease` | 租赁中 | 用户已签收，租期内 |
| `returning` | 归还中 | 用户已提交归还，返程物流中 |
| `returned` | 已归还 | 已废弃（#1544），归还验收后直接进入 completed 或 pending_damage_response |
| `damage_appealing` | 申诉中 | 客户拒绝赔偿后进入申诉，等待商户管理员处理 |
| `deposit_refunding` | 结算处理中 | #3710：现金退款已提交（`settlement.refund_status=refunding`）等待 `REFUND.SUCCESS` 回调 → `completed`；`failed` 可由员工订单详情点「重试退款」；补缴 pending 不阻塞完成（订单直接 `completed`，补缴义务独立保留）；财务/结算路径不改 `instruments.stock_status` |

### 2.1a pending_damage_response（待回复）

| 字段 | 说明 |
|------|------|
| 进入条件 | 仓库验收损坏，员工设定赔偿金额 |
| 分支 | 客户接受 → `deposit_refunding`；客户拒绝 → `damage_appealing` |
| 超时 | 无自动超时——客户**必须**响应 |
| `completed` | 已完成 | 租赁流程全部结束 |
| `cancelled` | 已取消 | 订单已取消 |
| `expired` | 超期 | 租约已过期，可续期或归还；逾期费在归还验收时统一收取（从押金扣除） |
| `transferred` | 已过户 | 租转售完成，乐器所有权转移 |

### 角色可见性

- **用户（顾客）**:
  - 查看乐器列表：除了下架外可见所有乐器，状态只显示"可租"/"不可租"（非 available 即为不可租）
  - 在租赁列表中可看到自己租赁乐器的真实状态
- **员工**:
  - 查看乐器列表：除下架外可见所有乐器及真实状态
- **网点经理**:
  - 查看乐器列表：可见所有乐器（含下架）
  - available/maintenance 状态可切换为 archived，archived 可切换回 available/maintenance
  - 提供开关，可切换查看下级网点乐器（含所属网点列）
- **商户管理员**:
  - 同网点经理，可查看下级网点所有乐器

### 订单可见性

- **用户（顾客）**:
  - 仅可查看自己创建的订单（按 `user_id` 过滤）
- **员工 / 网点管理员**:
  - 可查看所属网点的全部订单（按乐器的 `site_id` 过滤）
  - 不可查看其他网点的订单

---

## 1. 乐器列表
### 1.1 乐器录入

**角色**：租户管理员、网点管理员、网点成员

#### 操作流程

1. **进入乐器录入页面**
   - 从导航栏进入乐器列表 `/instruments`
   - 点击"新建乐器"按钮，跳转至 `/instruments/new`

2. **填写基本信息**
   - **识别码 (sn)**：必填，输入后自动调用后端 API 校验唯一性
   - **乐器分类**：树形下拉框，支持懒加载，点击结点选中，提供链接跳转分类管理
   - **乐器分级**：下拉选择（入门、专业、大师）
   - **归属网点**：
     - 租户管理员：可选任意网点
     - 网点管理员/成员：默认锁定当前所属网点，不可修改

3. **填写附加信息**
   - **描述**：文本输入
    - **动态属性**：根据属性管理中定义的属性，显示对应输入控件
      - 下拉框选择现有值 + 直接输入均可
      - 输入时实时搜索过滤，提供包含输入值的前 3 个常用项
      - 级联选择：选择分类后，category-scoped 属性（如品牌）按分类过滤；选择父属性值后，property-scoped 属性（如型号）按父值过滤
      - 输入已知别名时（如"yamaha"→"雅马哈"），系统自动映射为标准值，无需审批
      - 输入不存在的新值时，该值自动进入"待核定"状态
      - 提供链接跳转属性管理

4. **上传媒体文件**
   - 图片：最多 6 张，支持拖拽上传
   - 视频：最多 1 段
   - 前端先上传媒体文件到服务器，返回文件 UUID
   - 提交表单时将 UUID 附带上

5. **提交或取消**
   - 点击"提交"：创建乐器成功，返回列表页
   - 点击"取消"：直接返回列表页，不保存

#### 权限说明

| 角色 | 创建乐器 | 默认网点锁定 |
|------|---------|-------------|
| 租户管理员 | ✅ | ❌ 可选 |
| 网点管理员 | ✅ | ✅ 锁定当前网点 |
| 网点成员 | ✅ | ✅ 锁定当前网点 |

### 1.2 乐器批量录入

**场景**：租户管理员或网点管理员需要一次性录入大量乐器（如盘点入库）

**角色**：租户管理员、网点管理员

**前置条件**：已准备好 CSV 模板和对应的乐器图片/视频文件

#### 操作流程

1. **下载模板**
   - 进入乐器列表页面
   - 点击"批量导入"按钮
   - 下载 CSV 模板（包含字段：识别码、分类、级别、描述及动态属性列）
   - 参考模板说明填写数据

2. **上传 CSV 校验**
   - 选择已填好的 CSV 文件上传
   - 系统立即解析并在 Grid 表格中展示数据
   - 自动高亮错误行：
     - 识别码与库中重复（红色背景）
     - 识别码在文件内重复（红色背景）
     - 必填项缺失（红色背景）

3. **在线纠错**
   - 双击错误单元格直接修改
   - 无需重新上传文件
   - 修改后自动重新校验

4. **上传媒体文件包（可选）**
   - 上传 ZIP 文件（包含图片/视频，命名格式：识别码_序号.jpg）
   - 系统自动匹配到对应乐器
   - 未匹配的文件显示在"未匹配区"，可修改文件名后重新匹配

5. **确认创建**
   - 点击"确认导入"
   - 系统事务性创建乐器
   - 完成后显示结果：成功 X 条，失败 Y 条及详情

#### 异常处理

- 文件格式错误：提示正确的 CSV 格式
- 识别码重复：阻止导入，提示冲突
- 部分成功：显示成功/失败明细，支持单独重试失败项

### 1.2a 乐器批量删除

**角色**：租户管理员、网点管理员

**场景**：管理员在乐器列表中选择多个乐器进行批量删除。

#### 操作流程

1. 在乐器列表勾选多个乐器
2. 点击"批量删除"按钮
3. 确认弹窗显示删除数量
4. 系统逐个校验删除条件，返回部分成功结果：
   - 全部成功：提示"已成功删除 N 个乐器"
   - 部分失败：弹窗显示"成功删除 X 个，N 个失败"，列出每个失败项及原因

#### 失败原因

| 原因 | 显示 |
|------|------|
| 乐器正在使用中 | 乐器正在使用中，无法删除 |
| 乐器存在关联订单 | 乐器存在关联订单（历史交易），无法删除 |
| 乐器不存在 | 乐器不存在或已被删除 |

### 1.3 游客浏览乐器（新增）

**角色**：游客（未登录用户）

**场景**：用户打开微信前端链接，无需登录即可浏览乐器列表和详情。

#### 操作流程

1. **访问首页（无参数）**
   - 游客打开链接 `/` 或扫描二维码进入
   - 前端调用 `GET /api/public/instruments`（不含 `tenant` 参数）
   - 后端返回**所有租户**的乐器列表
   - 页面展示乐器图片、名称、租金、网点等信息

2. **带租户参数的访问**
   - 游客打开链接 `/?tenant=<tenant_id>`
   - 前端检测 URL 中的 `tenant` 参数并附加到 API 请求
   - 后端仅返回该商户的乐器列表
   - 适用于不同商户的推广链接场景

3. **浏览乐器详情**
   - 点击乐器卡片进入详情页 `/instrument/:id`
   - 调用 `GET /api/public/instruments/:id`
   - 显示完整信息（租金政策、级别选择、网点位置、服务权益对比）

4. **下单入口**
   - 底部"立即租赁"按钮：未登录则跳转登录，已登录则进入结算流程

### 1.4 购物车管理

**角色**：游客 / 已登录用户

**场景**：用户希望一次租赁多部乐器，先收集到购物车再统一下单。

#### 操作流程

1. **悬浮购物车图标**
   - 屏幕右下角悬浮显示购物车图标
   - 图标右上角显示数字角标（购物车中乐器件数）
   - 点击跳转到 `/cart` 购物车页面

2. **加入购物车**
   - 在乐器详情页，若乐器状态为 `available`（可租），底部显示"加入购物车"按钮
   - 若该乐器已在购物车中，按钮显示"已加入"并 disabled
   - 点击"加入购物车"，数据存储到 localStorage `cart` key：
     ```json
     { "items": [{ "id", "instrument_id", "sn", "name", "cover_image", "category_name",
       "daily_rent", "deposit", "shipping_fee", "rent_qty": 30,
       "site_id", "site_name", "site_address", "site_phone",
       "tenant_id", "tenant_name", "level_name" }] }
     ```
   - 弹出"加入成功"Toast，提供两个选项：
     - **继续浏览**：关闭弹窗，留在详情页
     - **去结算**：导航至 `/cart` 购物车页面
   - 悬浮购物车图标数字 +1

3. **查看购物车**
   - 用户访问 `/cart` 页面，从 localStorage 读取购物车数据
   - **三级分组展示**：商户 → 网点 → 乐器
   - 每项显示：复选框、缩略图、SN/名称、级别标签、分类标签、租期调节器（—/N天/+）
    - 每项右侧显示费用明细：租金（日租金×天数）、押金、小计
   - 每项有删除按钮，点击确认后从购物车移除
   - 加载时检查乐器状态，已下架/被租者置灰显示"已失效"，提供"一键清理"

4. **复选框选择**
   - 每项左侧有复选框，默认全选
   - 仅选中项计入**网点小计**和**合计总额**
   - 取消选中后网点小计和合计实时更新
   - 合计为 ¥0 时"去结算"按钮灰色禁用
   - 结算页只包含勾选项（跨端一致，见 `docs/cases/cart.md`「批量结算取数（#3108）」）

5. **网点汇总**
   - 每网点显示：发货仓地址、电话
    - 网点小计 = Σ选中项(租金+押金)（物流费在下单时不收取，#1570）

6. **收货地址**
   - 批量下单在结算页（`/checkout`）收集收货地址
   - 每用户可维护多个地址（CRUD 接口 `user/addresses`）
   - 下单时可选既有地址或填写新地址
   - 填写新地址时，默认勾选「设置为我的收货地址」加入地址簿
   - 无论是否勾选保存，地址均作为订单的 `delivery_address` 写盘
   - 各字段：收货人、电话、省、市、区、详细地址、邮编

7. **费用明细**
   - 每件：日租金 × 租期（默认30天）+ 押金（物流费在发货时确定，下单时不收取）
   - 底部合计：Σ选中项(租金+押金)
   - 结算页只包含勾选项（结算金额与勾选合计同一口径，跨端一致）

6. **空购物车**
   - 购物车为空时显示空状态提示
   - 提供"去逛逛"按钮，点击返回首页

### 1.5 批量下单

**角色**：已登录用户

**场景**：从购物车提交多件乐器的租赁订单。

#### 操作流程

1. **下单校验**
   - 用户点击购物车底部"去结算"按钮
   - 系统检查登录状态：
     - 未登录 → 跳转登录页，登录后返回购物车
     - 已登录 → 导航至 `/checkout` 结算页
   - 结算页仅对选中的商品结算（通过 `cart_checkout` 传递）

2. **结算页（Checkout）**
   - 展示商品清单（按商户→网点分组，含缩略图、SN、分类、租期、小计）
   - 选择/填写收货地址（`user/addresses`）
   - 确认后调用 `POST /api/user/orders/batch` 批量创建订单
   - 订单状态为 `reserved`（已预约），乐器库存标记为 `reserved`
   - 创建成功后，从 `cart` 中移除已下单项，清空 `cart_checkout`
   - **多单落点（#3833）**：有效订单 > 1 时进入批量支付汇总页 `/batch-payment?order_ids=id1,id2,...`（weapp `/pages-weapp/batch-payment/index?order_ids=...`），展示全部订单与合计 21960 元并按单提供「去支付/去评测」入口；仅 1 单时保持既有单订单路由判定（`/payment` 或 `/credit-assessment`），禁止只跳首单支付页

3. **批量支付汇总页（BatchPayment，#3833）**
   - 入参 `order_ids` 逐单调用 `GET /api/orders/:id?logs_limit=0` 取实时 `status` / `payable_amount`（分）/ `requires_assessment` / `credit_state`
   - 展示订单合计与待支付合计；每行独立显示去支付、去评测或已支付/已取消状态
   - 点击去支付/去评测跳转既有支付/评测页并带 `return_path` 回汇总页；支付成功回到汇总页继续支付其余订单
   - 全部支付后显示完成态与「查看我的订单」；缺失 `order_ids` 显示「缺少订单信息」
   ### 一键合并支付（#3880）

   - **一键合并支付（#3880）**：汇总页在无加载失败、无待评测行、可支付行 2–10 单时提供「一键支付全部（N单） ¥X」入口，**金额=待支付合计**（取待支付行 `payableCents` 之和）；点击 `POST /api/pay/prepay` 传 `order_type=rent` + `order_ids`（2–10 单），由后端合单支付协议一次拉起。
   - **合单支付 2–10 单**：采用微信支付 APIv3 合单支付（普通商户，每单独立 `order_payment_records` 并共享 `combine_out_trade_no`）；H5 走合单 Native 二维码，weapp 走合单 JSAPI `Taro.requestPayment`。
   - **逐单入口保留**：阻塞态（**存在待评测行/超过 10 单/加载失败**）不显示一键按钮并给出**失败显式提示**（如「请先完成 N 单信用评测」「单次合并支付最多支持 10 笔订单，请逐单支付」），逐行「去支付/去评测」保持可达。
   - **合单回调与查询**：合单回调按 `sub_orders[]` 逐单校验并记账（全部子单完成才成功，重放幂等、过期金额拒绝）；支付查询对 `combine_out_trade_no` 只调合单查询接口（禁止对合单号调单笔查单）；调度器超时调合单关单并关闭同组 pending 记录/取消 reserved 订单。

4. **统一支付页（Payment）**
   - 调用 `POST /api/pay/calculate { type: "rent", id }` 获取支付详情
    - 展示阶梯定价明细、押金、应付总额（物流费在发货后订单详情中展示，#1570）
    - 支持乐币抵扣（仅 `rent`/`renewal`；押金/物流/补缴/维修/定损/丢失赔偿/会员费/罚金等非租金项禁止）：乐币只抵扣券后租金 `R_after_coupon`，上限 = min(乐币余额, floor(券后租金 × 下单快照 `points_policy_snapshot` 比例))，1 乐币 = 1 元、整点使用；非 `rent`/`renewal` 类型不展示入口（`max_gift_amount = 0`）
    - 现金差额 = 应付总额 - 乐币使用
   - 现金差额 > 0 显示"微信支付"，= 0 显示"确认支付 ¥0（使用点数）"
   - 点击支付 → `POST /api/pay/prepay { order_id, order_type:"rent", amount }`
   - 当前环境（mock=true）：直接显示"支付成功"，跳转 `/success?order_id=...`；付款页同时显示「模拟支付」按钮可跳过微信 JSAPI 调起
   - 生产环境：返回 prepay 参数，调起微信支付 JSAPI
   - **return_path 回跳（#3833）**：仅 `type=rent` 携带合法站内 `return_path` 时，支付成功后返回该路径（批量汇总页），无 `return_path` 仍落 `/success?order_id=...`

5. **完成页（Success）**
   - 显示：订单号、支付状态
   - "完成"按钮 → 回到首页

6. **我的租赁列表**
   - 处于 `reserved` 状态的订单显示"立即支付"按钮
   - 点击直接跳转统一支付页：`/payment?type=rent&id={order_id}`（不经过订单详情）

### 1.6 登录后购物车合并（新增）

**角色**：游客 → 已登录用户

**场景**：未登录时选的乐器，登录后需要合并到数据库。

1. **登录成功后检查**
   - 登录成功后检查 localStorage cart
   - 若不为空，提示"是否合并未登录时选中的商品？"
    - 确认后合并到数据库（预留 API 接口）

### 1.7 属性管理（命名空间管理员）

**角色**：命名空间管理员（cus_perm: `attribute:manage`）

**权限说明**：属性键（Properties）和属性值（PropertyOptions）是平台级共享资源，所有租户可见，仅命名空间管理员可管理。

#### 1.7.1 属性键管理

1. **创建属性键**
   - 名称（name）、类型（property_type: string/int/float/date/time）、说明（description）、单位（unit）
   - 选择 scope_type：global（与类别无关）、category（与类别相关）、property（与父属性相关）
   - 选择 scope_type=category 时，需关联一个乐器分类
   - 选择 scope_type=property 时，需关联一个父属性键
   - 创建后 scope_type 不可修改

2. **查看属性键**
   - 左侧属性列表：名称、类型、说明
   - 选中后右侧显示该属性下的所有属性值

#### 1.7.2 属性值审批

命名空间管理员在属性值矩阵中可查看所有属性值及其状态。属性值有三种状态：

| 状态 | 标签 | 含义 |
|------|------|------|
| pending | 待核定 | 用户新增，等待审批 |
| confirmed | 已核定 | 审批通过，对所有用户可见 |
| abort | 已废弃 | 已归并或废弃，不再使用 |

三种审批场景：

- **场景一（核定）**：新值合理，直接采用。`PUT /api/property/confirm { property_id, value }` → status=confirmed
- **场景二（归并）**：应使用已有值，如用户输入"yamaha"，要求使用"雅马哈"。`PUT /api/property/merge { property_id, source_value, target_value }` → source.status=abort, source.alias=target.id。已使用该值的乐器自动更新为标准值
- **场景三（修正）**：接受但需改名，如 typo 修正。`PUT /api/property/confirm { property_id, value, new_value }` → 创建 confirmed 新值，原值 status=abort 并设为新值的别名。已使用该值的乐器自动更新

#### 1.7.3 属性管理页面布局

左侧属性列表（名称、类型、操作按钮），右侧属性值矩阵（值、状态、使用频次、操作）。pending 状态的属性值显示三个操作按钮：核定、修正、归并。

#### 1.7.4 别名自动映射

用户创建/编辑乐器时，如果输入的属性值是某个已核定属性值的别名（如"yamaha"是"雅马哈"的别名），后端自动解析为标准值。整个过程对用户透明，无需再次审批。

### 1.8 统一支付页

**角色**：已登录用户

**场景**：统一的支付入口，覆盖租赁支付、维修支付、定损支付、退款等所有支付/退款类型。

#### 路由参数

```
/payment?type={type}&id={id}
```

#### 十个支付类型的信息布局

| # | type | 标题 | 费用明细 | 乐币面板 | 按钮文案 |
|---|------|------|---------|:---:|------|
| 1 | `rent` | 租赁支付 | 阶梯定价（tier_segments）+ 押金 | ✅ | 微信支付 / 确认支付 ¥0 |
| 2 | `repair` | 维修工单支付 | 材料费 + 服务费 + 物流费 | ❌ | 同上 |
| 3 | `requote` | 维修工单增补差价 | 新总额 - 已付 = 差额 | ❌ | 同上 |
| 4 | `damage` | 定损赔偿 | 已付明细（租金/押金/物流，灰显）+ 损失评估 + 押金抵扣 + 需补付（红） | ❌ | 微信支付 / 确认支付 ¥0 / 无需支付 |
| 5 | `refund` | 退款确认 | 可退现金 + 乐币退还（单列；仅提前归还可退超额或取消订单全额退点） | ❌ | 确认退款 |
| 6 | `deposit-refund` | 押金退款 | 可退押金（正常返还只退押金，押金不含乐币，不涉及退乐币） | ❌ | 确认退款 |
| 7 | 取消订单退款 | 退款确认 | 同 refund | ❌ | 确认退款 |
| 8 | 结算退款 | 退款确认 | 同 refund | ❌ | 确认退款 |
| 9 | 申诉退款 | 退款确认 | 同 refund | ❌ | 确认退款 |
| 10 | `renewal` | 续期支付 | 续期天数 + 续期费 + 合计 | ✅ | 微信支付 / 确认支付 ¥0 |

#### 操作流程

1. **加载支付详情**
   - 调用 `POST /api/pay/calculate { type, id }` 获取数据
   - 返回：`type`, `title`, `amount`, `wallet`, `details`

2. **费用明细展示**（按 type 不同）
   - `rent`：阶梯定价（tier_segments）、租金小计、押金
   - `repair`/`requote`：材料费、服务费、物流费
   - `damage`：已付部分（租金小计/押金/物流费，灰色只读）+ 已付合计 + 损失评估金额 + 押金抵扣 + 需补付（红色高亮）
     - 金额唯一权威 = `computeDamageBreakdown`（折后租金 + 物流 + 未争议定损 − 已付合计含押金；租金券已折入租金不重复计入；全部分）
     - 需补付 `pay_amount = max(0, rent_subtotal + shipping_fee + damage_amount − paid_total)`（`deposit_deduction` 为信息项，已含在 `paid_total` 内）
   - `points`：不显示费用明细，仅显示充值金额
    - 退款类型（refund/deposit-refund）：可退现金、乐币退还单列；正常返还只退押金（押金不含乐币，不涉及退乐币）；提前归还/取消订单的乐币退还单列展示

3. **使用乐币**（仅 `rent`/`renewal` 且券后租金 > 0；押金/物流/补缴/维修/定损/丢失赔偿/会员费/罚金一律禁止）
    - 显示本次可用乐币（向下取整到整数元，与输入框上限一致）
    - 用户可输入使用乐币（整数，不超过本次可用）
    - 乐币使用上限 = min(乐币余额, floor(券后租金 R_after_coupon × 下单快照 points_policy_snapshot 比例))，整点使用
    - 乐币使用不得超过券后租金的 {max_gift_ratio}%，不足1元的部分不能使用乐币。
    - 现金差额 = 应付金额 - 乐币使用

4. **支付执行**
   - 现金差额 > 0：显示"微信支付 ¥{amount}"按钮
   - 现金差额 ≤ 0：显示"确认支付 ¥0（使用点数）"按钮（绿色）
   - type=damage 且 需补付 = 0：显示"无需支付 ¥0"按钮（绿色）
   - 调用 `POST /api/pay/prepay { order_id, order_type, amount }`
   - **乐币抵扣后现金差额 ≤ 0 仍调用 `POST /api/pay/prepay`**（纯乐币 0 元同样传 `amount=0` + `gift_used>0`，由服务端记账并扣减乐币批次；失败时显示错误，不得跳转成功页）
   - mock 模式：显示"支付成功"并跳转；付款页显示「模拟支付」「模拟退款」按钮（由 `GET /api/pay/config` 控制显隐）
   - 生产模式：微信 JSAPI 不可用（H5）→ 提示"暂不支持H5支付"；可调用（weapp）→ `Taro.requestPayment`

5. **退款执行**（refund/deposit-refund）
   - 退款金额在进入支付页**之前**已由后端处理（`CancelOrderByCustomer` 或 `ConfirmSettlement` 内部创建 `OrderRefundRecord`）
   - 支付页仅展示退款明细，不执行实际退款
    - **退款口径**：正常返还只退押金（押金不含乐币，不涉及退乐币）；提前归还按实际租期券后租金 `R_after_coupon_actual` × 下单快照 `points_policy_snapshot` 比例重算超额退乐币，现金退款单列；取消订单全额退还实际使用乐币为独立合法路径；展示分列现金退款/乐币退还/退款合计
   - 点击"确认退款"按钮 → toast 提示 → 导航回上一页

6. **进入入口**
   - 购物车结算 → `/payment?type=rent&id={order_id}`
   - 我的租赁列表 '立即支付' → 直接跳转支付页
   - 订单详情 '去支付' → 跳转支付页
   - 维修报价 '确认支付' → `/payment?type=repair&id={requestId}`
   - 定损接受 → `/payment?type=damage&id={order_id}`
   - 取消订单 → 后端调 `cancel-by-user`，前端检测 `refund_amount > 0` → `/payment?type=refund&id=...`

### 1.9 定损响应与退款

**角色**：已登录用户、商户管理员

**场景**：仓库验收有损坏，员工设定赔偿金额后，客户必须响应（接受或拒绝）。

#### 流程（#1544）

```
仓库验收有损坏 → 员工设定赔偿金额 → 系统通知客户
→ 订单进入 pending_damage_response（客户必须响应）

场景 A：客户接受（#3710 定稿即落最终结算快照）
  客户 → 接受赔偿 → 同一链路 finalizeSettlementTx
  → net_cash<0：立即幂等创建唯一 pending payment_shortfall（不再创建 pending damage 记录），订单 completed（补缴不阻塞完成，完成后仍可见可付）
  → net_cash>0：现金退款提交后 settlement.refund_status=refunding、订单 deposit_refunding（结算处理中），等待 REFUND.SUCCESS 回调 → completed
  → 仅乐币恢复成功/无现金退款：直接 completed
  → 系统通知按实际账户分列（标题「结算通知」）；补缴义务单独发「订单需补缴」；员工通知保留待退款链接作为兜底/重试

场景 B：客户拒绝
  客户 → 拒绝并填写申诉理由 → 订单 → damage_appealing
  → 网点或商户管理员（PC 端）处理申诉 → 可调整赔偿金额（可选）
  → 通知客户与员工 → 终裁同样调用 finalizeSettlementTx，按 net_cash 分流（补缴 → completed；现金退款 → deposit_refunding 等回调）
```

#### 关键变化 vs 旧流程

| 项 | 旧 | 新 |
|----|----|-----|
| damaged 后状态 | returning（客户可不响应） | pending_damage_response（**必须响应**） |
| 客户接受 | AgreeDamage → completed/deposit_refunding | /appeals/:id/agree → 定稿即结算快照：补缴 pending 且 completed / 现金退款 deposit_refunding → REFUND.SUCCESS → completed |
| 客户拒绝 | 可选 Appeal | POST /appeals → 申诉单 → damage_appealing |
| 申诉处理者 | 平台管理员 | **网点或商户管理员**（可改赔偿额） |
| 退款触发 | InspectReturn(good)自动 / 顾客退款确认页 | 定稿（AgreeDamage/ResolveAppeal/InspectReturn good/ConfirmSettlement）自动发起；员工订单详情「退款」用于兜底/失败重试（deposit_refunding 状态） |

#### 支付页信息布局

```
┌─────────────────────────────────────┐
│  定损赔偿确认                        │
├─────────────────────────────────────┤
│  租金小计        ¥1,050.00   灰色    │
│  押金            ¥245.00     灰色    │
│  物流费          ¥100.00     灰色    │
│  ─────────────────────────          │
│  损失评估        ¥180.00            │
│  押金抵扣        -¥180.00           │
│  需补付          ¥0.00      红色    │
├─────────────────────────────────────┤
│  [无需支付 ¥0] 绿色                 │
└─────────────────────────────────────┘
```

- 金额统一由 `computeDamageBreakdown`（`computeSettlement` 同源）计算：`due = 折后租金 + 物流 + 未争议定损`，`paid_total = 已付合计（含押金/已核销补款；租金券已折入租金，不重复计入）`，`pay_amount = max(0, due − paid_total)`，`refund_amount = max(0, paid_total − due)`
- 小票 `details` 全部为分（int64 分）：`rent_subtotal` / `deposit` / `shipping_fee` / `paid_total` / `damage_amount` / `deposit_deduction` / `pay_amount` / `refund_amount`；等式 `pay_amount = max(0, rent_subtotal + shipping_fee + damage_amount - paid_total)` 成立；`deposit_deduction` 为 `paid_total` 内信息项
- 需补付 = 0 → 绿色按钮"无需支付 ¥0"（直接确认，无需调支付接口）
- 需补付 > 0 → 显示"微信支付 ¥X"按钮（定损补缴属押金/赔偿类非租金项，不可使用乐币，不显示乐币抵扣面板）
- 定损补缴入口先「接受」确认框、订单详情面板、接受接口与支付页必须展示同一金额（禁止前端 `damage_amount − refund` 自算）

## 2. 租赁闭环

### 2.1 库存管理&租金设定
网点经理/管理员（`merchant_admin` / `site_admin`）登录
从右侧导航栏的库存监控进入管理界面，可看到库存中的乐器列表（识别码、分类、级别、品牌、型号、网点、租金基准）；**库存监控仅管理角色可见**（#3568）。网点员工（`site_member`）使用库管工作台 `/warehouse`（发货/确认收货/归还验收），不进入库存监控；乐器列表员工可用但价格字段隐藏。
可设置按品牌、型号、类别、级别筛选乐器
最右列为租金基准，以货币输入框显示每件乐器的日租金、押金、逾期日费，可修改
当经理做了修改，页面上的『保存』按钮就激活，点击就批量完成租金设定

### 2.2 乐器租赁 

用户打开小程序界面可以看到乐器列表，有日租金说明、可以通过类别、网点、级别、可租状态筛选
点选乐器，进入乐器详情，
- 可以看到乐器最新一批图片
- 可以看到品牌、型号、简介
- 可以看到日、周、月租金、押金说明
  - 费用计算公式：费用 = 单期费用 × 期数 + 押金
  - 日租金 = instrument.pricing.daily_rent（对象格式；`base_daily_rate` 与阶梯首档同源）
  - 周租金 = instrument.pricing.weekly_rent（未定义时使用 daily_rent × 6 作为回退）
  - 月租金 = instrument.pricing.monthly_rent（未定义时使用 daily_rent × 25 作为回退）
- 押金：后台设定（乐器归还、质检通过后原路退还，损坏则定损抵扣）
- 物流费：发货时由员工填写（#1541）
- 逾期日费：后台设定（默认等于日租金），逾期后每日自动扣款
- 可以点击下单，选择租期类型（按日/周/月）、数量，确认收货地址，跳转到支付界面
- 完成支付，乐器进入预订状态
- 系统
  - 生成发货通知
  - 系统自动生成一张电子合同或收据（PDF 格式），存入用户的“我的资料”中，作为租赁凭证
租赁期间，用户进入『我的』，
- 可以看到租赁会话列表（乐器类别、到期时间）
- 点击可以查看订单详情
租赁期满，用户进入『我的』，
- 点击期满的租赁会话，在租赁详情中点归还
- 输入物流信息，乐器进入归还状态

### 2.3 库管
员工在PC端登录
检查预订状态的订单列表，安排物流
- **发货前拍照留档**：员工在发货前，按乐器分类对应的拍照要求对乐器进行拍照
  - 拍照要求由商户级配置（当前使用默认占位数据）
  - 每次拍照上传至 instrument_media 表（batch_type='shipping'），同一天同一乐器的员工拍照归为同一 batch_id
  - 系统保留最近一次员工拍照的照片，用于归还验收时对比
- 交付物流后，将物流信息填写在订单上，乐器进入发货状态
每天定时检查发货的订单列表
- 发货状态的乐器物流到达后进入租赁状态，以物流到达时间点为起租点
归还的乐器到货后
- 扫码乐器上的二维码，可以看到乐器相关信息和租赁信息
- 按规定对乐器拍照，照片会上传到服务器
- 若乐器没有损坏，则点击『归还』恢复为在库状态
  - 系统自动生成退还押金事务
- 若乐器损坏，
  - 点击定损，输入评论，金额，点击提交
  - 乐器进入维修状态、创建维修会话待分配状态

## 2.4 申诉
用户小程序上，在有损坏的情况下，
- 收到定损通知（包括照片、评论、金额）
- 点击『同意』，
  - 如果押金足以覆盖赔付，则系统自动扣除定损金额后生成退还押金事务
  - 如果押金不足以覆盖，则进入支付页面
  - 如果支付失败可重试，如果超时未完成则按申诉处理，系统记录申诉
- 点击『申诉』，输入理由，提交。系统记录申诉，乐器进入待处理状态
网点经理可通过查看申诉列表：
- 相关乐器基本信息、租金、当前图片
- 用户、员工信息，员工的定损说明和用户的申诉理由
- 租赁过程
网点经理可以
- 点击『无损坏』，取消赔款，直接生成退还事务，乐器进入在库状态
- 调整定损金额
- 输入说明
- 点击『确定』，乐器进入维修状态。若押金扣除赔款后>0则系统会自动生成退还押金事务。

**争议期金额挂起（#3291）**：顾客提交申诉后，该笔定损金额在本期结算中**挂起**（不进入扣款与退款预览），结算结果为 `settlement_hold=true`、`disputed_amount_cents` = 申诉金额、`damage_deducted` = 0；网点经理裁决（`ResolveAppeal`）结案后再次结算，按裁决结果一次扣款/退款。争议期调用「确认结算」或员工退款入口返回 409/40900（不建结算单、不发起退款）。

### 2.5 逾期扣款生命周期

#### 状态转移

```
到期日 D     D+1 任意时刻
   │              │
   ▼              ▼
 in_lease ─── expired（仅改状态，不扣款）
```

关键规则：
- **状态转移**（任何时刻）：`in_lease` 且 `end_date < today` → 自动转移为 `expired`，仅改状态不扣款
- **停用每日自动扣款**：不再有每天 01:00 的自动扣款，不再产生 `overdue_charges` 挂账记录
- **逾期费收取时机**：逾期费在**归还验收时统一收取**（见 §2.7），按 `overdue_daily_fee`（`instruments.pricing` JSONB）或默认 `1.5 × 基准日租金` 计算，从押金扣除
- **极端欠费**（押金不足以覆盖逾期费+定损）：线下处理，不挂账、不自动告警
- 历史 `overdue_charges` 数据保留（查询兼容），新流程不再写入

### 2.6 续期

#### 触发条件

顾客在订单详情页（`in_lease` 或 `expired` 状态）看到续期按钮，点击进入续期页面。

#### 续期定价

**从逾期日起算，连续覆盖**。续期从**原到期日**（`end_date`）起算，逾期日并入续期阶梯计费（不再单独收逾期费）：

```
例：原租期 10 天（1-10 日，end_date=10 日），15 日续租 20 天

逾期日 = 11 日（end_date+1）起
续期覆盖 11-30 日 → 新 end_date = 30 日 = end_date + 20 天

1-10天   Tier 1  基价（已消费）
11-30天  Tier 1  20天（延续阶梯，逾期日并入计费，不单独收逾期费）

续费 = 20 × Tier1单价（按已消费天数继续跑阶梯）
```

- **最小续期天数**：逾期时（`today > end_date`）最少续期 `today - end_date`（含端点）天，需覆盖逾期期
- **费用**：`CalculateRenewalPricing` 从已消费天数起算阶梯（现有实现），`total_amount = 续期费`（无逾期费）
- 押金已在首单支付过，续期不重复收；物流费不适用（乐器已到手）

#### 续期流程

1. 用户选择续期天数（少于最小天数时置灰/提示）→ 系统计算费用（仅续期费）
2. 进入支付确认页 → 支付（WeChat Pay JSAPI）
3. 支付成功后：
   - `expired` → `in_lease`，`end_date = 原 end_date + 续期天数`（连续覆盖）
   - 追加订单日志
   - 向顾客发送"续期成功"通知
4. 支付失败：向顾客发通知

### 2.7 归还退款结算（含逾期、提前归还与优惠码）

> 来源：#1737/#1738/#1743 架构与业务裁决。**所有金额计算在服务端，输入输出全量落库**（SettlementCalculation audit 表），前端只显示。

#### 变量定义

| 符号 | 含义 | 数据来源 |
|------|------|---------|
| Ca | 实际租赁天数 | `CalculateLeaseDays(delivered_at → returned_at)`，ceil(hours/24)、**基数 1**（当天收货当天归还 = 1 天，#1665/#1738 统一口径）；已归还订单用 delivered_at 起算，否则 start_date |
| C | 总覆盖天数 = C0 + C1…Cn（初始租期 + 各次续期） | `pricing_breakdown.rent_days`（renewal 累加并重算 tier_segments） |
| P = Period(C) | 按 C 展开的阶梯向量 (P0, P1, P2) | 订单快照 `pricing_breakdown.tier_segments`（**完整快照，模板改价不影响**，#1744） |
| Rn | 各阶梯价格 | 快照 tiers（rate = 基准价，discount = 折扣系数） |
| Re | 应付租金 | `Σ Pn × Rn`，**按 C 封顶**：Ca < C 时按实际天截断折算（提前归还）；Ca > C 时封顶在 C（超出走逾期费，绝不按 Ca 展开） |
| O | 逾期费 | `Ro × max(0, Ca − C)`，验收时一次性计算（#1743：**Ca−C 口径**，非 endDate+1）持久化 `damage_reports.overdue_fee` |
| Dd | 定损赔付额 | `damage_reports.deposit_deducted` |
| S | 物流费 | `orders.shipping_fee` |
| T | 原价总额（优惠前） | `实付总额 + coupon_discount`（#1744 快照） |
| r | 优惠比例 | `实付总额 / T`（无码 = 1；OREZ = 0；ENO = 千分比） |
| due | 应付合计 | `Re + O + Dd + S`（原价空间） |

#### 优惠码规则（#1744 业务裁决）

- **优惠码适用于整单所有费用**（租金 + 押金 + 物流 + 逾期 + 定损），统一折扣：
  - `waive`（OREZ）：整单全免 → 实付 0
  - `percent`（ENO）：整单 × value‰
- **每次支付手动输入**（初期、续期各自输入）：可不同码、可不用（不用无优惠）
- 快照落库：`orders.coupon_code` / `orders.coupon_discount`（分 = 原价 − 折后实付），创建后不可改

#### 计算步骤

1. 读快照：tier_segments（P 向量）、rent_days（C）、coupon 快照
2. 实际天数：`Ca = CalculateLeaseDays(delivered, returned)`（min 1）
3. 应付租金：`Re = Σ Pn × Rn`（Ca < C 截断折算；Ca > C 封顶 C）
4. 逾期费：`O = Ro × max(0, Ca − C)`（验收时算，持久化 damage_reports）
5. 应退原价：`应退原价 = T − due`（due = Re + O + Dd + S）
6. **实退金额 = max(0, 应退原价) × r**（优惠比例折算；OREZ → 0 完全不退）
7. **补缴 = max(0, −应退原价)**（原价空间，补缴时顾客可再输优惠码）
8. 退款顺序（#1537/#3578）：正常返还只退押金（不涉及退乐币，`p_refund=0`）；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额乐币退回原批次，现金退款分账户退回 `order_refund_records`；取消订单全额退还实际使用乐币为独立合法路径；展示分列现金退款/乐币退还/退款合计
9. 全量审计：输入快照 + Ca/C/P 向量 + Re/O/due + 退款/补缴 → `settlement_calculations`（#1738）

#### 分阶段流程（#1494）

**阶段1（顾客点归还）**：`ReturnOrder` 更新订单为 `returning`，前端跳转结算通知页（预估明细 + 感谢语，**不立即退款**）
**阶段2（网点验收+定损）**：`InspectReturn` 计算逾期费（Ca−C）并持久化到 `damage_reports`；damaged 时走申诉 → `ResolveAppeal`/`AgreeDamage`
**阶段2a（#3710 定稿即落补缴义务；#1838 历史残留 reaper）**：
  - 金额定稿（AgreeDamage/ResolveAppeal/InspectReturn good/ConfirmSettlement）同一链路落最终 `settlements` 快照；`net_cash<0` 立即幂等创建唯一 pending `payment_shortfall`（金额 = `-net_cash` 分；不再创建 pending `damage` 记录）
  - **补缴 pending 不阻塞完成**：订单直接 `completed`；重复接收因订单已非 `returning` 返回 40002；完成后 `GET /api/orders/:id` 仍返回真实 `settlement.payable_shortfall`，订单详情保留「需补缴」/顾客「去补缴」/员工「待顾客补缴」
  - 历史残留 pending 行（后续有 paid/closed 记录、结算 `net_cash_cents>=0` 或订单 cancelled/transferred）由统一 reaper 幂等关闭，不暴露为义务
  - 补缴到账（`payment_shortfall` 回调）关闭 pending 记录、重算超收退款、独立发送「补缴成功」通知（幂等），与退款是否发起/完成无关
**阶段3（最终退款，refund_status 状态机）**：定稿即执行（#1537/#3710）：
  - 引擎：`computeSettlement` 按上述公式计算 → 退款（×r）或补缴；`settlement.refund_status` 统一 `pending/refunding/completed/failed`
  - `net_cash>0`：发起现金退款后 `refunding`、订单 `deposit_refunding`（结算处理中）、`deposit_refunded=false`；`REFUND.SUCCESS` 回调置 `completed`/订单 `completed`/无 pending shortfall 时 `deposit_refunded=true`，并发送幂等「结算通知」；发起失败置 `failed` 并保留重试入口/独立失败通知
  - `net_cash<=0`：无现金退款，仅乐币恢复成功即 `completed`；`deposit_refunded=true` 仅当无真实 pending shortfall
  - 乐币恢复 fail-closed：`RestorePointsByTransaction` 实际恢复额必须等于应退点数，不足/失败返回 error 并回滚整个事务（不落 settlement/退款/取消/状态变更）；取消订单/退款纳入同一事务
  - 库存解耦：财务/结算路径（ConfirmSettlement/StaffRefundOrder/补缴回调/退款回调/AgreeDamage/ResolveAppeal/DepositRefundScheduler）不再写 `instruments.stock_status`；仅物理生命周期（InspectReturn good→available、damaged→maintenance、维修/上下架/取消/丢失）写库存
  - 通知独立：结算/退款通知标题统一「结算通知」，按实际账户分列 `退乐币`/`退现金`/`补现金`（不写「仅」）；补缴通知仅围绕补缴义务不引用退款进度；退款成功/失败与补缴成功各自独立记录且幂等
  - 触发路径：`InspectReturn`(good)、`ResolveAppeal`/`AgreeDamage`、`ConfirmSettlement`、`StaffRefundOrder`（兜底/重试）、damage 支付回调；全部统一走 `finalizeSettlementTx`，避免双轨分歧
  - **争议隔离（#3291）**：`computeSettlement` 对 `appeals(category=damage)` 且**未裁决**（`status NOT IN ('resolved','closed')`，覆盖 pending/appealing/reviewing/forwarded/open）的订单做隔离——只扣 `undisputed = 全额扣款 − 争议金额`，争议部分挂起；争议未裁决时 `executeRefund` / `ConfirmSettlement` / `StaffRefundOrder` 一律拒绝（409/40900），申诉结案后一次结算

#### 分账户字段与执行方向（#3709）

- 唯一计算源：`computeSettlement`（内部 `computeSettlementWithDamageOverride`）→ `services.ComputeRefundSpec`；`fee_detail` 与 `GET /api/user/settlements/:id/calculate` 统一输出同名字段：
  - 乐币：`points_account`（`used_points` / `cap_points` / `consumed_points` / `refund_points` 为点；`used_cents` / `consumed_cents` / `refund_cents` 为面值分）；
  - 现金：`cash_account`（`cash_paid_collected_cents` 支付期实收不因退款回调归零、`cash_paid_net_cents`、`cash_refundable_cents`、`cash_shortfall_cents`、`net_cash_cents`、`net_cash_direction`、`cash_refundable_gross_cents`、`payable_shortfall_gross_cents`）；
  - 应付：`payable_account`（`rent_list_cents`、`coupon_discount_cents`、`rent_after_coupon_cents`、`overdue_fee_cents`、`shipping_fee_cents`、`damage_fee_cents`（未争议/已裁决；争议按 #3291 隔离）、`disputed_amount_cents`、`payable_total_cents`），且 `payable_block.subtotal == payable_account.payable_total_cents == 券后实际租金 + 逾期 + 物流 + 未争议损坏赔偿`。
- 现金执行方向唯一由 `net_cash` 决定（>0 应退现金 / <0 应补缴现金 / =0 无现金动作）；`net_block.direction` 与 `net_cash_direction` 同口径（refund/shortfall/none），禁止再用 `total_refund > 0` 判方向；毛额 `*_gross_cents` 仅用于对账/明细，不得作为并存的用户动作；乐币与现金始终分开，不得混加为单一净额/退款合计；旧字段 `total_refund` / `cash_refundable`（毛额旧义）/ `payable_shortfall` / `fee_items` 保留兼容并标注 deprecated。
- **面板口径 supersede（#3709 D11）**：定损面板预览与结算统一同源，面板 `refund` / `shortfall` 取统一账户 `CashRefundableCents` / `CashShortfallCents`（`net_cash` 执行口径，含逾期费/物流费/未争议损坏赔偿，方向由 `net_cash_direction` 决定），不再使用面板 `paid_total - damage - rent - shipping` 旧公式；本条 supersede #3291 D-9 / #3602 D2 的“面板预览不扣逾期”旧口径（#3291 R6 夹具新期望：申诉期 `PANEL_REFUND=40000`、待回应期 `PANEL_PENDING_REFUND=10000`，两态差额 30000 = 争议额，`settlement_hold` 与 `disputed_amount` 不变）。
- **截图订单期望（#3709 fixture）**：纯乐币 10 点（面值 10 元，1000 分）、合同租金 10 元、实际租期 1 天、实际租金 1 元、物流费 1 元、损坏赔偿 1 元、押金 0、比例快照 1/1：
  - 乐币：使用 10 点、可抵上限 1 点、消耗 1 点（面值 1 元 / 100 分）、退还 9 点（面值 9 元 / 900 分）；
  - 应付合计：券后实际租金 1 元 + 物流 1 元 + 损坏赔偿 1 元 = 3 元（300 分；`payable_block.subtotal` 含 `damage_fee.amount=100`）；
  - 现金：已收现金 0，`net_cash = -2 元`（-200 分）→ `net_cash_direction=shortfall`，应补缴现金 2 元、应退现金 0；支付构成为乐币消耗 1 点（面值 1 元）+ 现金补缴 2 元；
  - 定损通知 / 确认框不再出现「应退 ¥7」「应退款 ¥9」混合数字；收据显示应付合计 ¥3.00、乐币消耗 1 点（面值 ¥1.00）、乐币退还 9 点（面值 ¥9.00）、应补缴现金 ¥2.00；补缴页 `shortfall_amount=200`、`payable_total=300`、`paid_total`（现金）0、`points_consumed=1` 且数据自洽。
- **组合覆盖**：退乐币+补现金、退乐币+退现金、仅退乐币、仅退现金、仅补现金、无资金动作，以及毛额两侧同时非零但轧差后单方向（如现金毛额 500 + 补缴毛额 300 → 净现金 200 refund）。

#### 统一义务谓词与全平台门禁（#3710）

- 唯一谓词/服务 `services.ListPendingObligations` 仅含两类：① `order_payment_records.order_type='payment_shortfall' AND status='pending'`（按 `orders.user_id` 关联用户，覆盖历史 IAM-sub/local-id 混存；历史残留由 reaper 关闭）；② `overdue_order` = `orders.status='expired'` 或 `status='in_lease' AND end_date < 今天`；排除普通未支付/damage/loss/repair/renewal pending；查询失败 fail-closed（500/50000）。
- 账号注销 `POST /api/user/account/cancel`：40922 合并统一义务（`payment_shortfall` + `overdue_order`）并保留既有 pending `settlement_refund` 保护；旧 `renewal` 欠款不再拦截。
- 新租 `POST /api/user/orders` / `POST /api/user/orders/batch`：存在义务返回 HTTP 409 + `code=40922` + `{reason:"pending_obligations",count,items:[{type,order_id,order_no,amount,status,end_date}]}`，零写入。
- 续租 `POST /api/orders/:id/renewal/calculate` 返回 `pending_obligations`/`has_pending_obligations` 提示但不阻断，`confirm` 不拦截；续租成功 `expired→in_lease` 自然清除逾期义务。

#### 示例

**例 1（无码，正常还）**：押金 De=¥3000，阶梯 30天@¥50 + 5天@¥47.5，租期 35 天（C=35），实付 T=¥3400（3000 押金 + 400 租金），实际 35 天，无逾期无定损无物流
```
Re = 30×50 + 5×47.5 = ¥1712.5
due = 1712.5；应退原价 = 3400 − 1712.5 = 1687.5（r=1）→ 实退 ¥1687.5
```

**例 2（ENO 1%，提前归还）**：租期 20 天原价租金 ¥1000（无押金无物流），ENO 实付 ¥10，实际 10 天
```
C=20，Ca=10 → Re = 10×50 = ¥500；T = 10 + 990 = 1000；r = 10/1000 = 0.01
应退原价 = 1000 − 500 = 500 → 实退 = 500 × 1% = ¥5
```

**例 3（OREZ，完全免除）**：同例 2 用 OREZ → 实付 0 → r = 0 → 实退 = 500 × 0 = **¥0**（完全不退）

**例 4（无码，逾期补缴）**：租期 35 天（30@¥10 + 5@¥8 → 合同 ¥340），实付 ¥340，实际 40 天，逾期费 Ro=¥15/天，物流 ¥100
```
Ca=40 > C=35 → Re 封顶 340（非 380）；O = 15×5 = 75
due = 340 + 75 + 100 = 515；应退原价 = 340 − 515 = −175 → 补缴 ¥175（原价，可再输码）
```

> 注：逾期费按 `Ro × (Ca − C)` 在归还验收时一次性计算（#1743 口径），持久化到 `damage_reports.overdue_fee`（Cents 列，分）。提前归还时 Re 按实际天数截断折算。退款按优惠比例 r 折算，OREZ（r=0）完全不退。

#### 订单详情费用明细展示（#1800 单一口径）

> 订单详情「费用信息」由后端 `fee_detail` 三段结构（`paid_block` / `payable_block` / `net_block`）渲染，**单一数据源** `computeSettlement`：returning 态实时计算，settled 态从落库 `settlements.breakdown` 重建现场（两态数字一致）。金额全部分，前端 `/100` 显示。

**实付段**（按此顺序）：
```
合同租金 ¥X.XX（下单日期 M月D日）
    第1阶梯 ¥R/天 × D1天 = ¥S1
    第2阶梯 ¥R/天 × D2天 = ¥S2
押金 ¥X.XX
续费 ¥X.XX（续费日期 M月D日）
    第2阶梯 ¥R/天 × D3天 = ¥S3
    ……（其他续费类似；历史记录无 days 时仅金额，无阶梯）
————————
合计实付 ¥X.XX（= 合同租金 + 押金 + Σ续费）
```

**应付段**：
```
实际租金 ¥X.XX
    第1阶梯 ¥R/天 × D1天 = ¥S1
逾期费 ¥X.XX（D 天）
物流费 ¥X.XX
——
实际应付 ¥X.XX（= 实际租金 + 逾期费 + 物流费）
```

**净额段**（无差额时不显示）：
```
应退款 / 应补缴 ¥X.XX
```

**阶梯编号全局连续**：首期阶梯从第 1 阶梯起；续费阶梯延续首期后的编号（如首期占满第 1 阶梯，续费从第 2 阶梯起）。阶梯明细只取决于下单时定价策略 + 基准价（首日日租），续费沿用，不按续费时点重新定价。

### 2.8 订单详情页展示原则 — 合同快照 vs 实际结算分离

**订单详情页是下单时的合同快照，不是实际结算页。**

| 页面 | 场景 | 展示内容 |
|------|------|---------|
| OrderDetail / StaffOrderDetail | A: 合同快照（下单收据） | 合同租期、合同阶梯定价、总金额、押金、物流、合计 |
| ReturnSettlement | B: 实际结算（对账退款） | 实际租期、实际应付、合同差额、退款明细 |

**区隔规则**：
1. 合同租期始终来自 `pricing_breakdown.rent_days`
2. 阶梯定价明细始终展示合同版本 —— 这是用户下单时看到的定价
3. 当实际租期 ≠ 合同租期时，订单详情仅附加灰色提示行：「实际租期 X天（提前归还）」，不替换合同数据
4. 实际天数计算：已归还订单用 `CalculateLeaseDays(delivered_at, returned_at)`（ceil、基数 1，#1738 统一口径，与结算/定损预览一致）
5. 所有退/补款逻辑（现金退回、乐币退还单列；展示分列现金退款/乐币退还/退款合计）仅在 ReturnSettlement 页展示；正常返还只退押金，不涉及退乐币


# 3. 维修

> **已迁移**：维修域完整内容已迁入 `cases/repair.md`（R-01 客户维修工单 v3 / R-02 报价调整）、`cases/lease-repair.md`（R-03 租赁乐器维修）、`domains/repair.md`（域索引：角色权限 R1-R7、数据模型、费用模型、页面路由、API 汇总）。本节保留索引，正文不再重复。
>
> - 维修状态机（§3.1）、维修流程 R1-R5 规则 → `domains/repair.md` §2 + `cases/lease-repair.md` R-03
> - 客户维修工单 v3（§3.4，全权/合作路径、状态机、角色视角、费用模型）→ `cases/repair.md` R-01 + `domains/repair.md` §4-5
> - 维修师傅管理（§3.2，⚠️ 已废弃 #1888 R6）→ `domains/repair.md` §2

# 4. 组织管理

## 4.1 网点管理

### 4.1.1 网点列表

网点经理登录PC端
从左侧导航栏的组织管理->网点管理进入
左侧显示网点树状列表（懒加载）
可点击展开查看子网点
右上角有『创建顶级网点』按钮

### 4.1.2 新建网点（2026-11-26 组织模型）

点击『创建顶级网点』
URL切换到/sites/new
右侧显示新建网点表单
填写网点名称、**类型（直营店 / 加盟店）**、地址、联系电话

> **类型语义**：合作店暂不提供（无选项、无入口）。存量网点全部按**直营店**处理。

**直营店**（默认）
- IAM 建 `parent_id = 所属商户 org_id` 的**分支组织**（`kind=branch`），**没有 OWNER**
- 管理员**可选**：可零成员建店；指定时内嵌用户搜索（§0.2）+「创建新用户」，初始角色 `site_admin`
- 角色模板由商户 **OWNER** 定义，直营店管理员只能分配、不能定义

**加盟店**
- 法律上独立：在**命名空间下建独立组织**（`kind=franchise`），**必须同步指定所有人（OWNER）**——不允许无 owner 建店
- 建店后由商户代建 `org_link(kind=franchise)` 关联当前商户（默认继承角色模板）
- 所有人选择器：本商户/命名空间内 active 用户，单选，必填

提交前检查网点名是否重复
**后端动作（直营店）**:
1. 调用 IAM `POST /api/v1/organizations` 创建子组织（`parent_id = 所属商户 org_id`，`kind=branch`；ADMIN 即可创建子组织）
2. 存储返回的 org_id 到 site 记录（网点自身的 IAM 组织 ID）
3. 若指定了管理员：IAM `bind`（role=ADMIN）+ `customer-permissions`（按 site_admin 模板）+ `PUT /organizations/:oid/users/:uid/functional-roles`（集合语义，body `{"roles":["site_admin"]}`）
4. 本地 `site_members` 表同步创建成员记录（零成员时不写）

**后端动作（加盟店）**:
1. IAM 建**独立组织**（`parent_id = null`，`kind=franchise`，namespace = 当前命名空间）→ 需 OWNER/命名空间管理员权限
2. 绑定所选所有人：IAM `bind`（role=OWNER，首次绑定允许）+ `merchant`/`franchise` 模板
3. 建 `org_link(kind=franchise, from=新建组织, to=当前商户)`（由 beaconiam#509 提供）
4. 本地 `sites` + `site_members` 同步

提交成功后左侧网点树自动更新并选中新建网点

### 4.1.3 查看网点详情

点击网点树节点
URL切换到/sites/:id
右侧显示网点详情（名称、类型、地址、电话、管理员列表）
- **直营店**：显示「管理员（可多个）」，不显示所有人
- **加盟店**：显示「所有人（唯一，OWNER）」+ 管理员列表；所有人可链接跳转 `/staff/:id`
- 网点没有 OWNER 时不得显示「负责人」字样（避免与 OWNER 混淆）

### 4.1.4 编辑网点

在详情页点击『编辑』按钮
URL切换到/sites/:id/edit
右侧显示编辑网点表单（可复用新建表单）
提交后返回详情页，左侧网点树同步更新

### 4.1.5 网点人员管理

**权限**: 商户管理员或具有租户全局权限的用户

#### 4.1.5.1 人员列表展示

| **用户名** | **角色类别 (Role)** | **操作**        |
| ---------- | ------------------- | --------------- |
| 张三       | 管理员 (Manager)    | 切换角色 / 移除 |
| 李四       | 成员 (Staff)        | 切换角色 / 移除 |

#### 4.1.5.2 角色切换逻辑

- **规则保护**: 若该用户是当前网点**最后一名管理员**，禁止将其切换为成员或删除
- IAM 侧同步（升级/降级均需）：
  a. PUT /organizations/:oid/users/:uid/role — 更新 org role（ADMIN↔STAFF）
  b. PUT /organizations/:oid/users/:uid/functional-roles — **集合覆盖**（body `{"roles":[...]}`），不是 ADD；非受管码（customer/namespace_admin/自定义）必须保留（#2506）
- 角色模板定义权：由**该组织 OWNER**（直营店 = 所属商户 OWNER；加盟店 = 自身 OWNER）定义，网点管理员只能分配
- 本地 `site_members` 表同步更新角色字段

#### 4.1.5.3 增加成员

- 成员列表上方内嵌用户搜索框 + 「创建新用户」虚线按钮（见 §0.2），多选模式
- 选中用户后显示在已选列表中，可继续搜索添加
- 点击「确认添加」后，执行 IAM 同步：
  1. PUT /organizations/:oid/users/:uid/bind — 绑定用户到网点，设置 org role（ADMIN|STAFF|WORKER）
  2. PUT /organizations/:oid/users/:uid/customer-permissions (raw_bits=true) — 按角色模板写个人 cus_perm 位图（直授权限）
  3. PUT /organizations/:oid/users/:uid/functional-roles — **集合覆盖**写入功能角色集合（替代旧的 ADD 式 `POST /users/:uid/roles`，见 #2506）
- 角色名映射规则：site_admin→ADMIN, site_member→STAFF, worker→WORKER（兼容旧格式 Manager/Staff）
- 下级组织绑定仅需邮件通知，**无需用户确认**，即时生效
- 本地 `site_members` 表同步创建记录
- 初始角色默认为 `site_member`

#### 4.1.5.4 移除成员

- 点击『移除』按钮
- **保护规则**: 最后一名管理员不可移除
- 在 `site_members` 表删除对应记录

### 4.1.6 删除网点

**前置检查**（重要安全校验）：

1. **资产校验**: 调用库存模块接口，检查该网点下 `instruments` 表：
   - 若有 `stock_status = 'available'`（在库）的乐器 → 警告并拒绝删除，提示"请先转移资产"
   - 若有 `stock_status = 'rented'`（在租）的乐器 → 警告并拒绝删除，提示"请先处理在租订单"
   
2. **人员检查**: 若 `site_members` 表中仍有成员 → 提示"请先移除所有成员"

**删除流程**:
- 在详情页点击『删除』按钮
- 系统执行上述校验
- 全部通过时弹出确认对话框
- 确认后调用API删除网点（软删除，状态设为 'closed'）
- 左侧网点树同步移除该节点

---

### 4.1.5 中转网点

中转网点是受控商户与顾客之间的物流和信息隔离层。受控商户的货物通过中转网点转发，双方信息相互不可见。

**创建**：中转网点由系统管理员创建，是**平台直属直营分支**——IAM `parent_id = 命名空间组织`（`kind=branch`，**没有 OWNER**），复用标准网点管理界面。在网点表单中选择类型为"中转网点"。

> ⚠️ 2026-11-26 模型：中转网点**必须有自己的一级组织**（见 #2547）。现状实现只写本地 `sites` 行、成员直绑平台租户组织，属于待修复偏差；成员应绑定到 `sites.org_id` 指向的中转网点组织，角色模板继承命名空间级（系统管理员定义）。

**路由配置**：系统管理员在路由配置界面（PC端）为每个受控商户网点指定对应的中转网点。一个受控网点只能对应一个中转网点，一个中转网点可服务多个受控网点。

**角色**：中转网点员工不需要特殊权限——同一 API 对不同角色输出不同粒度的信息（信息混淆，非权限控制）。

| 角色 | 可见信息 |
|------|----------|
| 中转网点员工 | 全量（顾客 + 受控商户信息） |
| 顾客 | 商品调配中/已发货（不暴露受控商户名称） |
| 受控商户员工 | 商品发往顾客/已收货（不暴露顾客姓名） |

**流程**：中转网点在租赁订单、归还、维修工单三条线中均有独立流程，详见 §3.3 客户维修工单和 §5.

> 📌 **详细设计**（会话状态与段映射 / 物流费分段与承担矩阵 / 中转网点配置字段 / 中转工作台交互）：见 `docs/cases/transit.md`。

---

### 4.1.6 微信绑定

**角色**：网点管理员 / 商户管理员

**场景**：管理员在 PC 端为人员生成微信绑定二维码，人员用微信扫码完成绑定，此后可在微信小程序中一键登录。

#### 绑定流程时序图

```mermaid
sequenceDiagram
    actor Admin as 管理员 (PC)
    participant PC as PC 前端
    participant API as Tuneloop API
    participant IAM as Beacon IAM
    actor Staff as 人员 (手机微信)
    participant WX as 微信服务器

    Admin->>PC: 点击「绑定微信」
    PC->>API: POST /api/users/me/wechat-bind
    API->>IAM: 校验当前用户身份
    IAM-->>API: user_id
    API->>API: 生成 bind_token (16位hex, 5min TTL)<br/>存入内存 map
    API->>WX: getwxacodeunlimit<br/>{scene: "bind_"+token, page: pages-weapp/bind/index, env_version}
    WX-->>API: 小程序码图片
    API-->>PC: {token, wxacode_base64}
    PC->>PC: 渲染小程序码图片
    PC-->>Admin: 显示二维码弹窗
    Admin-->>Staff: 指向屏幕让人员扫码
    PC->>API: 轮询 GET /api/users/me/wechat-bind/{token} (每2秒)

    Staff->>WX: 微信扫一扫

    rect rgb(240, 248, 255)
        Note over Staff, API: 小程序内绑定 (获取真实 openid)
        WX-->>Staff: 打开小程序 Bind 页<br/>scene=bind_xxx
        Staff->>Staff: wx.login() 获取 code
        Staff->>API: GET /auth/wx-accounts?code=...
        API->>WX: jscode2session
        WX-->>API: {openid (真实)}
        API-->>Staff: {openid, accounts, exchange_token}
        Staff->>API: POST /api/wechat-bind/confirm<br/>{token, exchange_token}<br/>(wx_openid 兼容字段，忽略)
    end

    rect rgb(255, 248, 240)
        Note over API, IAM: 绑定走 auth/wx-bind（#2410 D1；禁止 UpdateUser 直写 wx_openid）
        API->>IAM: POST /api/v1/auth/wx-bind<br/>{client_id, user_id: iam_sub, exchange_token, code: ""}
        alt openid 未被其他存活账户占用
            IAM->>IAM: upsert wx_user_bindings (openid, user_id)
            API->>API: token status → bound
            API-->>Staff: 绑定成功
        else openid 已绑定其他存活账户（needs_merge）
            IAM-->>API: {needs_merge:true, existing_user_id, target_user_id, openid, merge_ticket}
            API->>API: token status → needs_merge（不落 bound）
            API-->>Staff: 409 / 40900 + merge_ticket（不显示绑定成功）
            Note over Staff,API: Bind 页展示「合并到我的个人账户」确认（#2445）
            Staff->>API: POST /api/wechat-bind/merge<br/>{token, merge_ticket}
            API->>IAM: POST /api/v1/auth/wx-merge-confirm<br/>{merge_ticket}
            IAM->>IAM: X（管理员预建）→ obsolete；组织关系/职能角色 → Y；不迁移 X 密码
            IAM-->>API: {merged:true, from_user_id, to_user_id, openid}
            API->>API: 本地 site_members/merchant_members/technician_profiles X→Y<br/>token status → merged
            API-->>Staff: 合并成功；清理会话并引导重新登录
        end
    end

    PC->>API: 轮询到 status=bound / needs_merge / merged
    alt status=bound
        PC->>PC: 关闭二维码弹窗<br/>显示「已绑定」
        PC-->>Admin: 绑定完成
    else status=needs_merge
        PC->>PC: 提示「该微信已绑定其他账户，请在小程序端确认合并」
        PC-->>Admin: 等待员工确认
    else status=merged
        PC->>PC: 提示「该微信已合并到员工个人账户，请员工重新登录并切换登录点」
        PC-->>Admin: 合并完成
    end
```

#### 接口清单

| 方法 | 路径 | 端 | 说明 |
|------|------|:--:|------|
| `POST` | `/api/users/me/wechat-bind` | PC | 生成绑定 token + 小程序码（需登录态） |
| `GET` | `/api/users/me/wechat-bind/:token` | PC | PC 轮询绑定状态 |
| `GET` | `/api/wechat-bind/confirm-page` | 微信 | 旧二维码引导页（已降级：绑定须在小程序完成，不再提供 OAuth 网页确认） |
| `POST` | `/api/wechat-bind/confirm` | 小程序 | 确认绑定（token + exchange_token；wx_openid 仅兼容字段、忽略）。走 IAM `/api/v1/auth/wx-bind`；`needs_merge` → 409/40900 + `merge_ticket`，不落绑定 |
| `POST` | `/api/wechat-bind/merge` | 小程序 | **#2445** 扫码冲突合并（token + merge_ticket）：X→obsolete、关系迁移到 Y、本地员工表同步、token → `merged` |
| `POST` | `/api/users/me/wechat-unbind` | PC | 解绑微信 |

#### token 生命周期

```
生成 (POST /users/me/wechat-bind) → pending
    ├── 扫码确认 (POST /wechat-bind/confirm) 成功 → bound → 删除
    ├── 扫码确认返回 needs_merge → needs_merge（不落绑定；等员工在 Bind 页确认）
    │      └── 合并成功 (POST /wechat-bind/merge) → merged（PC 轮询提示；再次调用幂等）
    └── 超时 5 分钟 → expired → 定时清理删除
```

#### 关键规则

1. **二维码值**：使用当前 PC 端的 `origin`（`window.location.origin`）+ `/api/wechat-bind/confirm-page?token=...`，不硬编码域名，确保开发/预生产/生产环境均可使用
2. **OAuth 授权**：确认页首次访问无 `code` 参数时，302 重定向到 `https://open.weixin.qq.com/connect/oauth2/authorize`，scope 为 `snsapi_base`（静默授权，无需用户确认即可获取 openid）
3. **token 一次性**：确认后立即标记 bound 并清除，不可重放
4. **轮询频率**：PC 端每 2 秒轮询一次，5 分钟超时自动关闭弹窗
5. **绑定语义（#2016/#2025 一人一记录）**：绑定关系唯一权威源 = `wx_user_bindings`（openid ↔ user_id）；`users.wx_openid`（旧缓存列）已废弃。同一微信号在兼容期内可存在多条历史绑定（存量多户），新流程按一人一记录收敛（不再为同一人新建第二户）。PC 扫码确认（#2410）只走 IAM `/api/v1/auth/wx-bind`，`exchange_token` 为唯一权威；`IAMClient.UpdateUser` / `UpdateUserWithToken` 对非空 `wx_openid` 在发请求前直接拒绝，空值解绑仍走 IAM 删除绑定行，禁止绕过 `needs_merge`
6. **解绑（#2020，D4 衔接）**：`POST /api/users/me/wechat-unbind` 必须**删除该用户对应的 `wx_user_bindings` 行**（beaconiam `UpdateUser` 空 `wx_openid` 分支由 no-op 改为 DELETE）；解绑后 `wx-accounts` 不再返回该账户
7. **扫码冲突合并（#2445）**：`needs_merge` 时 IAM 的 `merge_ticket` 是唯一授权（一次性、5 分钟）。合并方向固定为 **X（绑定二维码目标/管理员预建）→ obsolete，Y（openid 已绑定的员工个人账户）保留**。**不迁移 X 的密码**（防止管理员初始密码静默覆盖员工个人密码）；组织关系/职能角色由 IAM 迁移，本地 `site_members` / `merchant_members` / `technician_profiles` 由 tuneloop 同步（`user.account_merged` 回调兜底）；合并后小程序清理会话，重新登录即可在个人中心看到「切换登录点」。
8. **合并后设置登录凭据（#2446 / #3546）**：P1 合并响应返回 `needs_credentials` / `suggested_username`。若为 true，Bind 成功页显示「设置登录账号」；员工个人中心在 `/users/me.needs_credentials=true` 时不再显示独立行，入口**并入「个人资料」页**（weapp-only、仅员工上下文且 `needs_credentials=true` 时显示，点击进入 `/pages-weapp/credentials/index`）；纯顾客不显示（`GET /api/users/me` 对纯顾客恒返回 `needs_credentials=false`）。表单用户名 4–32 位字母/数字/下划线、**不得等于手机号**（否则 `needs_credentials` 仍为 true）；密码 ≥8 位且含大小写/数字。`PUT /users/me` 成功返回 `relogin=true`，清会话重新登录；之后用新用户名/密码登录 PC 后台。

## 4.2 人员管理


### 4.2.1 人员列表

从左侧导航栏的组织管理->人员管理进入
URL为/staff
主体显示人员列表（姓名、邮箱、电话、归属网点、职位、角色、状态）
支持按姓名和网点搜索
支持分页
姓名可点击查看用户详情

### 4.2.2 创建用户

点击『创建用户』按钮
弹出用户创建对话框
填写用户名、姓名、邮箱、电话、归属网点、职位、角色
归属网点下拉框采用树状展示
点击提交
- 系统���查邮箱/电话唯一性
- 如有冲突，弹出选择对话框列出已有用户
- 可选择"继续创建"或"选择已有用户"
- **手机号已注册（#2025 D2 裁定·细化）**：**不允许管理员代为挂接**（一人一号，防误绑）；返回 40902「该手机号/邮箱已在本平台注册，请让本人登录后自助加入（作为员工加入 / 注册为顾客）」（当前无 SMS provider，不引入短信验证）
创建成功，对话框关闭，列表刷新

### 4.2.3 编辑用户

点击人员列表中的『编辑』按钮
弹出用户编辑对话框
可修改姓名、归属网点、职位、角色
可修改邮箱和电话：
- 邮箱变更：调用 IAM `PUT /api/v1/users/:id`，传入 `callback_url`，IAM 自动发送确认邮件
- 确认后回调 Tuneloop 更新本地邮箱记录
- 手机号变更：留 Stub（IAM 侧暂不实现）
提交后列表刷新


---

## 附录：权限相关流程总结

### 1. 权限体系架构

TuneLoop 使用 **双层位图** 实现权限控制：

| 层级 | 来源 | 字段 | 用途 |
|------|------|------|------|
| **sys_perm** | IAM 内置位码 (0-24) | JWT 字段 | 控制结构操作：网点管理、人员管理、角色配置等 |
| **cus_perm** | TuneLoop 业务注册 | JWT 字段 | 控制业务操作：乐器 CRUD、库存、订单、维修等 |

**关键概念澄清**：
- sys_perm 和 cus_perm 只是**权限来源不同**，不是级别高低
- site_admin 可以有 sys_perm（看到菜单）+ cus_perm（业务操作）
- **授权范围**由后端 API 的 site_id/org_id 过滤控制（不是前端菜单）

### 2. 角色模板定义位置

**Beaconiam 端** (`internal/models/functional_role_template.go`)：
- 存储角色模板基础信息
- 包含 `cus_perm`（客户权限位图）
- **当前缺失 `sys_perm` 字段**（见 beaconiam Issue #157）

**TuneLoop 端** (`backend/services/role_templates.go`)：
- 定义完整的角色权限映射
- 包含 `SysPermBits`（系统权限位码数组）
- 包含 `CusPermCodes`（客户权限代码数组）

### 3. 权限计算流程（登录时）

```
用户登录
  ↓
Beaconiam /oauth/token
  ↓ 计算最终权限：
  - SysPerm = organization.sys_perm OR user_org_relations.sys_perm OR functional_role_templates.sys_perm
  - CusPerm = organization.cus_perm OR user_org_relations.cus_perm OR functional_role_templates.cus_perm
  ↓
生成 JWT Token（包含 sys_perm, cus_perm）
  ↓
返回给前端
```

### 4. 前端菜单过滤流程

```
用户登录成功
  ↓
App.jsx 解析 JWT：
  - sys_perm = payload.sys_perm || payload.sysPerm
  - cus_perm = payload.cus_perm || payload.cusPerm
  - 从 localStorage 读取 permission_mapping
  ↓
filterMenuByRole() - 角色过滤
  ↓
checkRule() - 权限位过滤
  - 检查 menuRules 中的 sysPermBits / cusPermCodes
  - requireAllGroups: true 要求两个条件同时满足
  ↓
渲染可见菜单
```

### 5. 修改角色权限后的刷新问题

当修改 `backend/services/role_templates.go` 后：
- **已登录用户的权限不会自动刷新**（JWT token 已签发）
- 需要用户**清除 localStorage 并重新登录**
- 如果用户不主动刷新，需要实现 perm_version 机制（见 tunerloop Issues #446, #447 及 beaconiam Issue #156）

### 6. 相关 Issue

| Issue | 仓库 | 标题 | 状态 |
|-------|------|------|------|
| #156 | beaconiam | JWT 权限变更后需手动清除 localStorage，缺乏自动刷新机制 | todo |
| #157 | beaconiam | FunctionalRoleTemplate 缺少 sys_perm 字段 | todo |
| #446 | tuneloop | 后端权限变更时递增 JWT perm_version | todo |
| #447 | tuneloop | 前端 JWT perm_version 检测 | todo |

### 7. sys_perm 位码对照表

| 位码 | 名称 | 控制的菜单 |
|------|------|-----------|
| 0 | namespace_view | 客户端管理 |
| 5 | tenant_view | 商户管理 |
| 10 | organization_view | 网点管理 |
| 11 | organization_list | 网点管理 |
| 15 | user_view | 人员管理 |
| 16 | user_list | 人员管理 |
| 17 | user_create | 人员批量导入 |
| 20 | role_view | 角色管理 |

---
*最后更新: 2026-06-30*

# 5. 中转工作流

> 源自 #1132 设计文档。中转网点是受控商户与顾客之间的物流和信息隔离层。

## 5.1 租赁订单—受控商户发货

```
顾客下单 → 生成订单（收货人=中转网点地址）
       → 生成中转订单（status = dispatching）
受控商户 → 发货留言填中转单号 → 调配中(dispatching)
中转网点 → 收货拆包、拍照记录 → arrived
       → 转包（填写物流公司+单号）→ repacked → 发出 → shipped
顾客端 → dispatching 时显示"商品调配中"
       → shipped 后显示"已发货"
受控商户端 → shipped 后显示"商品发往顾客"
```

## 5.2 租赁订单—顾客归还

```
顾客归还 → 归还界面自动填中转网点地址和电话
       → 提醒在物流留言中填写中转单号
中转网点 → 收货拆包拍照 → 按识别码找到中转订单
       → 重新打包发往受控网点 → 流转中
受控商户 → 收货定损 → 流程结束
```

## 5.3 维修工单—顾客发往受控商户（v3）

> v3 与旧版差异：**报价前置且多受控网点竞价**（非中转网点单选转发）；**单一维修工单+双向脱敏**（非另建"真实维修工单"）；实物运输在付款后。详见 `docs/domains/repair.md` §4-5。

```
顾客创建维修工单 → 选"合作商户" → 选一个中转网点（受控网点不可见）→ transit_processing(中转处理中)
中转网点员工 → 填 中转服务费+中转物流费 → 提交 → 对该中转网点关联的所有受控网点可见 → pending_assessment(待估价)
受控网点师傅（多家竞价，跨网点互不可见）→ 各自远程报价（材料+服务+物流(C段)+工期+评论，评论禁联系方式）
顾客 → 查看报价(仅报价单号) → 择一接受 → 付款(材料+服务+物流+中转服务+中转物流) → pending_ship(待发送)
顾客 → 填物流(收货人=中转网点, 转入单号写入留言, 激活转入单) → shipping(已发货)
中转网点 → 扫转入单号/拆箱拍照/重装/发受控网点 → transit_in(转入中) → 受控网点收货 → repairing(维修中)
```

## 5.4 维修工单—受控商户发回（v3）

```
受控网点师傅 → 维修完成(或中断回退) → return_pending(待发回)
受控网点/员工 → 打包发往中转网点(转出单号写入留言, 激活转出单)
中转网点 → 扫转出单号/拆箱拍照/重装/发顾客 → transit_out(转出中) → returned(已发回)
顾客端 → 确认收货 → 评价(网点+师傅+商户, 展示脱敏) / 申诉(经中转网点人工核查双向脱敏→受控网点管理员)
```

> 中断回退（维修中师傅重新报价被拒）：仅收 检查费+物流(C)+中转服务+中转物流(B+D)，多余退款封底 0，乐器按上方发回路径返还。

---

## 调试模式（DEBUG_MODE=true）

启用后商户管理员和网点管理员在管理后台额外可操作：

### 乐器状态修改
- 乐器详情/列表页 → 点击状态标签 → 下拉修改（可租/租赁中/维护中/库存/报废）
- `PUT /instruments/:id/status`

### 订单修改
- 订单详情页 → 可修改起止时间（start_date / end_date）
- 订单状态（reserved/paid/in_lease/completed 等）
- `PUT /orders/:id/admin-update`

### 角色
- merchant_admin: 本商户
- site_admin: 本网点

---

---

### 场景：小程序两阶段会员注册（#1663/#1845）

**入口/前置**：微信小程序内无账号游客进入注册页（`/pages-weapp/profile-complete/index`，标题「注册账号」）；可携带 `?session_id=`（中断恢复）、`?ref=`/`scene=ref=`（推荐码）、`?phone=`。

**提交前校验（本地，不建号）**：
- 必填：姓名、手机号、协议同意（#1923）
- 实名证件（#1924/#3562 现行口径）：**身份证正面/反面均必填并上传**（不做年龄判定）；**第二证件照（`side=other`）选填**，但已选/已传第二证件时必须选择**第二证件类型**（四选项：学生证/教职工证/工作证/其他），无类型提示「请先选择第二证件类型」并中止提交（零请求）；类型随第二证件持久化；无介绍信控件（#3162 退役）；旧客户端不传类型按新校验拒绝
- 校验失败 toast「请先上传身份证正反面照片」阻断，不发任何请求

| 证件照片槽位 | 是否必填 | 说明 |
|------|:---:|------|
| 身份证正面（`side=front`） | 必填 | #1924 取消旧豁免，与反面一起纳入必填校验 |
| 身份证反面（`side=back`） | 必填 | 同上 |
| 第二证件照（`side=other`） | 选填 | 上传前必须先选第二证件类型（`student/teacher/work/other`），无类型不可提交；无介绍信控件（#3162 退役） |

**提交流程**：
1. 通过校验 → `POST /auth/registration-sessions` 创建 pending session（exchange_token + 新 wx_code；表单含姓名/昵称/手机/邮箱/地址等；携带第二证件时带 `id_photo_other_type`，无类型或非法类型 `40002`）→ 拿 `session_id`；会话上传 `side=other` 必填合法的 `second_doc_type`（缺失/非法 `40002` 零副作用）；`intro_letter_url` 仍接受并忽略、不落库
2. **仅对「本地已选图」的槽位**调用 `uploadPending(session_id)` 串行上传（会话级匿名端点）；空槽返回 skip **不计失败**（修复：只传身份证不再误报「证件照上传失败」）；resume 会话已传侧自动跳过
3. 真实上传失败 → modal 精确到失败侧面（如「身份证正面上传失败，可在注册后于『编辑资料』补传」）[继续支付 / 重试]
4. `redirectTo /payment?type=membership&session_id=xxx&amount=xx`

**resume 中断恢复**（带 `?session_id=` 重进）：GET session → 回填姓名/昵称/手机/邮箱/地址/**已上传证件侧**（`id_photos` map，前端只认 `front`/`back`/`other`）与 `id_photo_other_type`（历史空类型保持空并要求本次选择）；必填校验按「已传侧 ∪ 本轮新选图」计算，不重复上传旧照片

**支付与入会（payment 页 membership）**：
1. 微信支付成功 → toast「支付成功，注册处理中」→ 1.5s 后轮询 `GET /auth/registration-sessions/:id/status`（≤20 次 × 1s，约 20s 窗口）等待回调建号（`completeRegistrationFromSession`）
2. 会话 completed → 以新用户身份自动登录（wx-accounts 取 exchange_token → wx-login-select 指定 user_id），落地顺序：
   - ① `post_auth_redirect`（购物车/立即租赁来源）回跳原页
   - ② 否则 `switchTab` 个人中心/回首页，并提示「可稍后完成实名认证」（#3006，**不强制进入 `face-verify`**）
3. 轮询超时（>20s）/ 异常 / 请求永不返回 → **35s 保险丝兜底必达出口**：modal「注册处理中，请稍后返回首页刷新」→ 2s 后回首页；redirectTo 失败也 fallback switchTab——任何路径不得滞留「处理中」按钮（#1845 修复：支付成功卡死只能杀进程）
4. 人脸核身：FaceVerify 基于已上传证件照状态进入采集（**身份证正/反面是实名前置**；第二证件照不参与人脸核身、不影响 `face_verified`）；提交 `face-capture` → 员工 `face_review` approve → `face_verified=true`
   - **#2105 视频失败口径**：提交响应 `video_saved=false`（视频格式不支持/保存失败）→ 前端 toast「视频保存失败，仅照片已提交，请稍后重试」；批次照常 pending 但仅含照片（不再静默）
5. 第二证件独立复审（#2311/#3562）：注册完成时若存在第二证件照，服务端将用户所选类型写入 `users.id_photo_other_type` 并**幂等创建 `kind=second_doc`、`status=pending` 批次**；approve 只写 `id_photo_other_verified=true` 且不采用请求类型（**不影响 `face_verified`**），审核快照记录用户当前 `second_doc_type`（历史空类型省略键）

**关键规则**：
- 证件照片三槽：身份证正面/反面（约 48% 宽，必填）+ 第二证件照（选填；标题「第二证件照（可选）」；**第二证件类型必选**四选项 Picker，无类型不可提交/上传；无介绍信控件）
- 「继续支付」保留：个别证件上传失败不阻断入会，注册后可在编辑资料补传
- 会员费 99 元 → 回调 `applySideEffects` membership：按金额匹配最高会员等级 + 赠点（规则同下节「会员注册 — 支付 — 激活」）

---

### 场景：会员注册 — 支付 — 激活

**前置条件**：用户完成注册（PostRegister 创建本地用户 + 生成 ref_code）

**流程**：
1. 注册完成后跳转支付页（`/pages-weapp/payment/index?type=membership&amount=99`）
2. 支付页显示**标准收据**（#1575）：
   - 费用明细：VIP 会员注册 ¥99.00 + 合计 ¥99.00
   - 权益说明：解锁全部乐器租赁服务；获赠 {membership_gift_points} 赠点（默认 99，可配置；每次最多抵扣租金 {max_pay_ratio}%）
   - 不显示点数抵扣滑块（membership 不适用点数支付）
3. 支付（微信支付 / 模拟支付）→ 回调 `applySideEffects` case membership：
   - 按 `MembershipLevel.MinAmount ≤ 支付金额` 匹配最高等级 → 更新 `users.membership_level_id`
   - 赠点 99 已在注册时（PostRegister `membership_gift_points`）发放，回调不重复赠送
4. 支付成功 toast：「会员已激活，赠点已到账」→ 跳转个人中心

**关键规则**：
- 等级激活条件：`amount >= level.MinAmount`（如 99 元 → 初级/VIP 等级）
- 会员中心显示当前等级（不再是"普通会员"）
- `GET /api/user/points/balance` 返回当前级别 `max_pay_ratio`（乐币规则 `gift_policies.pay_ratio`，供前端展示抵扣上限；旧 PointsPolicy.MaxPayRatio 默认 0.3 已并入乐币规则）与 `membership_gift_points`（来自 `system_settings.membership_gift_points`，默认 99）

---

### 场景：会员推广二维码

- **前置条件**：用户已登录，ref_code 已生成
- **用户操作**：会员中心 → 点击"获取推广二维码"
- **系统行为**：
  - 后端调用微信 wxacode.getUnlimited 生成小程序码，同时返回 H5 落地链接
  - 前端展示二维码（小程序环境优先展示微信原生码，H5 环境展示普通 QR 码）
- **好友操作**：扫码 → 进入注册页（携带 ref 参数）→ 完成注册
- **结果**：referrals 表记录推荐关系（referrer_id: 推荐人, referee_id: 被推荐人, ref_code, status=registered）

---

### 场景：会员中心 — 编辑资料

- **前置条件**：用户已登录
- **用户操作**：
  1. H5：个人中心 / 会员中心 → 点击「编辑资料」
  2. 微信小程序：个人中心 → 点击头像区域或「✏️ 编辑资料」
- **系统行为**：
  - H5：跳转独立编辑资料页 `/profile/edit`（name/phone/email 可编辑，`PUT /users/me` 保存）
  - 微信小程序：跳转 `/pages-weapp/profile/edit/index`（同字段）
- **结果**：用户资料更新后，个人中心/会员中心即时刷新显示新信息

#### 编辑资料 — 手机号/邮箱冲突

- **前置条件**：用户 A 正在编辑资料；用户 B 已占用手机号 `138XXXX` 或邮箱 `a@b.com`
- **用户操作**：用户 A 将手机号或邮箱改为已被占用的值，提交
- **系统行为**：
  1. 前端 `PUT /users/me { phone, email }` → tuneloop → IAM UpdateUser
  2. IAM 检测到 phone/email 已被另一 active 用户占用 → 返回 409 `phone/email already exists`
  3. tuneloop 透传 40900 给前端，**不更新本地 DB**（#1600）
- **结果**：前端显示冲突提示（如「手机号已被占用」），表单不保存

---

### 场景：商户配置定价策略

- **前置条件**：商户管理员登录 PC 端，已有乐器数据
- **系统入口**：左侧菜单 → 经营策略 → **定价策略**（`/pricing/config`）
- **页面展示**：
  - 当前生效的定价策略（阶梯折扣表 + 押金模式）
  - 若未配置，显示系统默认策略
- **阶梯配置**：
  - 每个阶梯定义：天数上限 + 折扣率（%）
  - 示例：前 30 天 0% 折扣、31-180 天 5% 折扣、180 天以上 10% 折扣
  - 支持添加/删除阶梯，最后一行自动设为"不限"
- **押金模式**：
  - **按原价比列**：押金 = 乐器原价 × 比列（默认 100%）
  - **自定义金额**：在乐器编辑中逐件设置押金
- **用户操作**：修改阶梯/折扣/押金模式 → 点击"保存配置"
- **系统行为**：
  - 写入 `merchant_pricing_configs` 表
  - 此后所有该商户下的乐器，前端展示和结算计算均使用此策略
  - `CalculatePricing(baseDailyRate, totalPrice, config)` 基于阶梯表计算每件乐器的实际日租金
- **结果**：定价策略保存成功，顾客端乐器详情页展示对应阶梯价格

---

### 场景：批量设定乐器租金

- **前置条件**：网点管理员登录 PC 端，已有乐器数据
- **系统入口**：经营策略 → **租金设定**（`/inventory/rent-setting`）
- **页面展示**：乐器列表（识别码、分类、网点、级别、日租金、押金、逾期日费）
- **用户操作**：修改任意乐器的日租金/押金/逾期日费 → 点击保存
- **系统行为**：`PUT /api/inventory/rent-setting/batch` 批量更新选定乐器的定价字段
- **结果**：定价字段立即生效，顾客端按新价格展示

---

## 完整退货-定损-申诉-退款用例

> 来源：#1600 审核及重构。覆盖归还→验收→good/damaged分流→申诉→终审→退款全链路。

### 路径总览

```
顾客点"归还"（in_lease/expired）
  → 填写物流公司+单号+归还拍照
  → POST /orders/:id/return → 订单 → returning
  → 结算预览页（ReturnSettlement）：
      - 显示预估结算明细（租金、押金、物流费，醒目标记"等待验收"）
      - 此时不退款

网点员工"接收"（returning）
  → PC 库管工作台（/warehouse）returning 行与扫码验收弹窗提供「无损坏」/「有损坏」按钮
      （无损坏→验收通过/自动结算；有损坏→定损录入/提交定损），不再使用「通过/拒绝」
  → InspectReturn — 追缴费用区块（逾期未缴租金/追加物流费/损坏维修赔偿/备注 4 输入框）
  │  有无损坏由「损坏维修赔偿」金额判断：=0 → 无损，>0 → 有损
  ├── 路径 A：damage_amount=0（无损坏）→ 订单 → completed
  │      → 差额结算退款（含物流费扣除、逾期费、追加物流费，现金退款/乐币退还/退款合计分列，见「退款差额结算」）
  │      → 发完成通知（标准收据 + 感谢 + 现金退款/乐币退还/退款合计分列 + 会员中心链接）
  │      → 顾客看到退款明细，"已退款"状态
  │
  └── 路径 B：damage_amount>0（有损坏）→ 订单 → pending_damage_response
         → 发系统通知给顾客（actionType=damage_accept_reject，
            ActionData 含 damage_amount/deposit/order_id）
         → MessageDetail 渲染"接受"/"拒绝"按钮
         │
         ├── B1：顾客接受
         │      → POST /appeals/:id/agree
         │      → 订单 → deposit_refunding
         │      → 系统通知员工（含订单链接）
         │      → 员工在消息中心打开通知 → 点击链接跳订单详情
         │      → 员工点击「退款」→ POST /orders/:id/refund
         │      → 执行差额结算（现金退款/乐币退还分列，见「退款差额结算」）
         │      → 订单 → completed → 跳转支付页退款收据
         │      → 完成通知（收据 + 感谢 + 现金退款/乐币退还/退款合计分列 + 会员中心链接）
         │
         └── B2：顾客拒绝（申诉）
                → 填写申诉理由 → POST /appeals
                → 订单 → damage_appealing
                → 通知网点管理员（actionType=repair_request）
                │
                └── 网点/商户管理员处理申诉
                       → PC 端 /appeals → 可调整赔偿金额（可选）→ 提交
                       → ResolveAppeal（终审）→ 订单 → deposit_refunding
                       → 两条通知：
                          ① 顾客：终审结果 + 收据预览
                          ② 员工：终审完成 + 订单链接
                       → 员工点链接跳订单详情 → 点击「退款」
                       → POST /orders/:id/refund → 差额结算
                       → 订单 → completed → 支付页退款收据 → 完成通知
```

### 退款通知格式（标准收据）

> 适用于路径 A（good 验收）和路径 B1/B2（终审后）的退款通知。收据明细直接写入通知 Content。

```
┌──────────────────────────────────────────┐
│  租赁结算明细                              │
│                                          │
│  乐器：{SN}（{分类}）                      │
│  实际租期          {N} 天                 │
│  ────────────────────────────             │
│  租金              ¥{rent}               │
│  物流费            ¥{shipping_fee}        │
│  逾期费            ¥{overdue_fee}         │
│  损坏赔偿          ¥{damage_amount}        │
│  续期费用          ¥{renewal_total}       │
│  ────────────────────────────             │
│  应付合计          ¥{total_charged}        │  // 券后租金+物流+逾期+损坏（payable_total_cents）
│  乐币消耗：{p_consumed} 点（面值 ¥{...}）  │
│  乐币退还：{p_refund} 点（面值 ¥{...}）    │  // 有退还时显示
│  ────────────────────────────             │
│  已收（含押金）     ¥{cash_collected}      │
│  押金退还          ¥{deposit_refunded}     │
│  ────────────────────────────             │
│  退回微信 / 应补缴现金（互斥，按 net_cash 方向） │
│  前往会员中心查看 → /membership            │
└──────────────────────────────────────────┘
```

> **#3709 分账户口径**：收据/通知/补缴/定损/申诉/支付确认页全部复用 `computeSettlement` 分账户结果（`points_account` / `cash_account` / `payable_account`）。乐币与现金始终分列，不出现混合「实际退款合计」；现金方向唯一由 `net_cash` 决定（>0 退回微信、<0 应补缴现金、=0 无现金动作）；结算通知按实际存在项分列乐币/现金（有几项写几项，不写「仅」字，不混加乐币面值与现金合计）；补缴通知只围绕补缴义务、不引用退款进度/退款金额；补缴成功（`payment_shortfall` 回调首次把 pending 补缴记录关闭时）单独发送「补缴成功」通知（幂等，重放与并发回调不重发）；定损通知/确认框只展示现金 `refund`/`shortfall` 与乐币 `points_refund` 分列项，不出现旧「应退 ¥7」「应退款 ¥9」混合数字。

各行的取值逻辑：
- **租金**：实际天数 × 阶梯定价（与 §2.7 `computeSettlement` 同算法）
- **物流费**：`order.shipping_fee`，无则为 0（不显示行）
- **逾期费**：`damage_reports.overdue_fee`（归还验收时一次性计算，Cents 列，#1743 口径），无则为 0
- **损坏赔偿**：damaged 验收时 `req.DamageAmount`（申诉终审后为 adjust 金额），good 时为 0
- **续期费用**：续期支付记录的 SUM(amount)，无续期为 0
- **已收**：所有支付记录 SUM（租金+押金+物流费预收+续期）
- **乐币消耗**：仅 `rent`/`renewal`；以实际租期券后租金 `R_after_coupon_actual` × 下单快照 `points_policy_snapshot` 比例计算 `p_cap = floor(R_after_coupon_actual × ratio_snapshot)`、`p_consumed = min(p_used, p_cap)`（整点）；收据「乐币消耗」行取 `points_account.consumed_points`（禁止用 `order.GiftPointsUsed` 使用点数顶替）
- **现金应付/分账户**：`points_account` / `cash_account` / `payable_account` 统一输出；`cash_paid_collected_cents` = 支付时实收现金（不因退款回调归零）；`cash_refundable_cents` 与 `cash_shortfall_cents` 互斥（按 `net_cash` 方向）；毛额 `*_gross_cents` 仅对账/明细
- **退回乐币**：仅提前归还超额时 `p_refund = p_used − p_consumed`（整点），按 `points_account.refund_points` / `refund_cents` 分列入收据与通知；**正常返还只退押金**（押金不含乐币，不涉及退乐币，`gift_points_refunded = 0`）；取消订单全额退还实际使用乐币为独立合法路径
- **退回现金**：`net_cash > 0` 的 `cash_account.cash_refundable_cents`，按分账户走微信原路退款；`net_cash < 0` 时输出应补缴现金 `cash_shortfall_cents`；不得把乐币退还混入微信退款
- **退款合计**：旧混合 `total_refund` 仅兼容展示（deprecated），不得用于方向/通知/收据；乐币退还与现金退款始终分列；`refund_records` 的 `method=wechat_pay` 仅实际微信现金退款，乐币退还单列 `method=gift_points`
- **不再发放退款返点**（#1945 取消"退款返点给自己"，`refund_ratio` 字段废弃）

### 关键规则

| 规则 | 说明 |
|------|------|
| 物流费支付 | **归还时填写物流单号，但费用计入结算**——不单独收费，作为结算明细的独立行（`shipping_fee`）；**押金仅扣逾期/定损，物流费不再从押金里统一扣**（#1784） |
| good 验收后 | **自动执行差额结算退款**（含物流费/逾期费，现金退款/乐币退还/退款合计分列），发收据通知 |
| damaged 验收后 | **不退款**——需顾客先响应（接受/申诉），响应后由员工触发退款 |
| 顾客接受后 | 订单 → deposit_refunding → 通知员工 → 员工订单详情点「退款」→ 差额结算 |
| 申诉终审后 | ResolveAppeal → deposit_refunding → 双通知 → 员工订单详情点「退款」→ 差额结算 |
| 退款通知 | 所有退款通知均包含标准收据明细（含乐币分账行 + 会员中心链接） |
| 关单与累计 | 退款执行后订单 `completed`（已完成/done），`total_spending` 按 **C1**（实付现金）累计 |
| 结算预览页 | ReturnSettlement 显示"等待定损，非最终费用"醒目提示 |

### 退款差额结算（乐币规则）

> 统一定义：付款时 `R0 = C0 + A0`（现金 + 乐币抵扣）；退款时按调整后应付 `R1` 重算。

#### 付款侧（仅 rent/renewal 通用）
- 仅 `rent`（初次付款）与 `renewal`（续期/续租）可使用乐币；押金、物流费、补缴（`payment_shortfall`）、维修、定损、丢失赔偿、会员费、罚金一律禁止
- 乐币抵扣上限：`A0 ≤ floor(券后租金 R_after_coupon × 下单快照 points_policy_snapshot 比例)`（整点；押金/物流不进基数）
- 比例来源：**乐币规则**（`gift_policies` 表按会员级别配置，下单时快照 `points_policy_snapshot`；不溯既往）
- 支付快照必须落库 `ratio_snapshot`（`PointsPolicySnapshot` 存齐比例）

#### 退款侧差额结算
- 调整后应付：`R_after_coupon_actual`（实际租期券后租金；含阶梯折算/逾期租金，不含押金/物流/定损）；`overdue_penalty` 不计入
- **优惠码折算（#1743）**：实退金额 = 应退原价 × r（r = 实付/原价总额，整单折扣含押金）；OREZ（r=0）完全不退；补缴 = 应退原价负值（原价，可再输码）
- 提前归还重算乐币上限：`p_cap = floor(R_after_coupon_actual × ratio_snapshot)`；`p_consumed = min(p_used, p_cap)`；`p_refund = p_used − p_consumed`（整点）
- 分账规则：
  - **正常返还只退押金**（押金不含乐币，不涉及退乐币，`gift_points_refunded = 0`）
  - 提前归还 `p_refund > 0`：乐币退回原批次（保留原到期日）；现金按分账户退（租金退款 + 押金退款）
  - 取消订单：全额退还该订单实际使用乐币（整点）为独立合法路径，不套用提前归还差额法
  - 守恒校验：`退乐币价值 + 退现金 = 实收 − 实付`；`现金退款 ≤ 实收现金`、`退款合计 ≤ 实付总额`
  - 展示/账本：API `cash_refundable` = 现金退款毛额（租金可退 + 押金可退，不含乐币）；API `payable_shortfall` = 毛额缺口；`net_cash` = 执行口径（>0 退款、<0 补缴、=0 直接 completed）；落库 `settlements.cash_refundable` = 实际现金净退款；`gift_points_refunded` = 乐币退还面值；`total_refund` = API `cash_refundable`（现金退款毛额）+ 乐币退还面值；`refund_records` 中 `method=wechat_pay` 仅包含实际微信现金退款，乐币退还单列 `method=gift_points`；前端分列现金退款/乐币退还/退款合计
- 支付回调若用了乐币，必须同步扣减 `cash_paid`（防结算双计）

#### 退款后动作
1. 订单状态 → `completed`（已完成/done）
2. `total_spending += C1`（**实付现金口径**——行业惯例按实付计成长值，防乐币循环放大）
3. **不再发放退款返点**（#1945 取消"退款返点给自己"）
4. 完成通知：完整收据 + 感谢语 + 现金退款/乐币退还/退款合计分列（乐币退仅在提前归还超额时出现；正常返还只退押金，不涉及退乐币）+ 会员中心链接

#### 累计花销口径决策（R1 vs C1）
**采用 C1（实付现金）**：
- 行业惯例：航司里程/信用卡积分/电商成长值均按实付金额累计
- 防循环：若按 R1（含乐币面值），「用乐币→累计消费→升级→返更多乐币」形成复利放大

---

### 场景：网点管理员申请人员加入（#2448 / v2 #3122）

> **v2 口径**：权威用例见 [`member-invitation-v2.md`](./member-invitation-v2.md)。以下为流程摘要，旧「接受时自注册」已废止。

1. 网点管理员打开 `/staff`：只见「网点成员管理」「添加成员」，无「创建员工/批量导入/邀请」。
2. 填写手机号/邮箱后由服务端 lookup：
   - 未注册 → 新建模式：填写姓名/登录名/**邮箱（选填）**/手机号/职位/简介/角色/备注 + 密码模式（`none` 不生成/不设置密码（默认）/ `auto` 自动生成 / `manual` 手动填写），`POST /api/sites/:id/members/apply`；
   - 已注册非本商户 → 邀请模式（一人可同时属于多个商户）；
   - 已注册同商户 → 邀请模式，免商户审批，直接 `pending`。
3. 默认需商户审批；若商户管理员已授予网点管理员 `member:add`，新建/商户外邀请也免审批。商户管理员审批通过后：新建模式按 `password_mode`/邮箱分支处理——`none`+有邮箱调 IAM 建 pending 用户并发邀请邮件（`/confirm` → `/setup-password`）；`none`+无邮箱不发送邮件、状态 `pending_activation`（待扫码绑定），管理端可生成绑定二维码，用户扫码：
   - 已有个人账户 → 走既有合并流程（展示「邀请加入 XX（商户名）· YY（网点名）」，X 废止、Y 保留并承接组织关系、X 指定姓名保留为组织昵称；不给 X 设密码）；
   - 无任何绑定账户 → 进入邀请专用简化注册页（仅姓名/手机号/协议，**不收会员费、不显示身份证/第二证件/实名**）创建基础顾客 Y 并绑定 openid → 回 Bind 页确认合并；
   `auto`/`manual` 直接建号激活；邀请模式转 `pending`；拒绝 → `abandoned`。
4. 新建模式完成：`none`+邮箱以用户设密码成功为准；`none`+无邮箱以扫码合并确认成功（X→Y）为准（取消/失败/注册中途退出保持待扫码）；`auto`/`manual` 建号完成即完成，无需接受；邀请模式用户在有效期内接受 → 绑定组织/网点 → `completed`。网点管理员侧可查看自己提交的申请状态（已创建/已批准/尚未登录）并生成绑定二维码；合并后工作场合按组织昵称展示管理员指定姓名。员工自助开顾客账户（AccountSelect「注册为顾客」/结算拦截「尚未注册会员」→ 标准 `profile-complete`）仍收会员费。
5. 网点流转默认 `transfer`；商户管理员可选 `multi_site` 保留原网点；多网点切换后 `/users/me.site_id` 跟随 JWT `oid`（#2449）。
6. 无邮箱账号重置：行内/批量统一弹框提示由商户管理员处理，不发重置请求；有邮箱仍走邮件重置。
