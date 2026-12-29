# Tuneloop 侧对 IAM 的补充说明和过渡期记录

> IAM 权威文档请直接阅读 `docs/topics/iam/iam.md`（symlink → `../../beaconiam/README.md`）。

## 已知文档差异

### JWT Claims

| 字段 | IAM 文档中写为 | 实际 JWT 中的 Key | 说明 |
|------|-------------|-----------------|------|
| 组织 ID | `gid` (❌ 不存在) | `oid` | beaconiam#315 已报修 |

Tuneloop 的 `IAMClaims` 结构体中同时有 `Oid` 和 `Gid`。`Gid` 在 IAM JWT 中不存在，应废弃。

### UpdateUserRoleInOrg 参数格式（2026-11-24 已切换为 JSON body，#2461）

- beaconiam `a7e2845` 起，`PUT /api/v1/organizations/{org}/users/{user}/role` 只从 **JSON body** `{"role":"STAFF"}` 绑定角色（Echo `DefaultBinder` 对 PUT **不解析 query**）。
- tuneloop 客户端已对齐：`UpdateUserRoleInOrg` / `UpdateUserRoleInOrgWithToken` 只发 JSON body，**不再携带 `?role=`**；继续用 query 会稳定收到 400 `role is required`（表现为「本地改了、IAM 没改」的权限漂移）。
- 失败语义分级（#2461 D2）：
  - **主角色同步失败 = fail-fast**：`PUT /sites/:id/members/:uid` 返回 502/50000 且**不写本地**；
  - **模板/附加权限失败 = 可见**：HTTP 200 + 响应 `data.role_errors` 非空（沿用 #2375 契约），本地主角色照常更新；
  - 换商户管理员 = 补偿式全成败：bind 新 → demote 旧；demote 失败则解绑新管理员并 502；补偿也失败 → 500 + `CRITICAL` 日志（禁止静默）。
- **部署顺序**：beaconiam 必须先包含 `a7e2845`，再发布 tuneloop；否则角色同步仍会 400。预生产实测（日志出现 `Updated user role with user token` 且 IAM `user_org_relations.role` 变化）由部署侧回执承担。

## 身份模型：一人一记录 + 顾客角色 + 组织上下文（#2025 / #2026 / #2027 B1）

> **权威口径**：本节为 S0（#2026）裁定后的身份模型基线，S1–S3（#2027/#2028/#2029）向此看齐。
> IAM 侧权威文档（`beaconiam/README.md`）的同步由 S1 在 beaconiam 仓库完成（`docs/topics/iam/iam.md` 为 symlink，禁止本地改写）。

### 一店多角色（#2034/#2035）

- 一人在同一网点可具**多个角色**：本地由 `site_members.roles`（jsonb）承载，`role` 为主角色；IAM 侧由 `user_org_relations.functional_roles`（数组）承载（**IAM 原生支持，无需改 beaconiam**）
- 读取统一走 `SiteMember.EffectiveRoles()`（`roles` 优先，回退 `[role]`）
- 编辑：`PUT /sites/:id/members/:uid { role, roles[] }`

### relation 角色语义（#2030）

- `user_org_relations.role` 的合法值：`OWNER/ADMIN/STAFF/WORKER/member`（见 beaconiam README `:63/:145`）
- **`member` = 零权限影子**：`permission_calc` 与 `wxAccountPayload` 均显式跳过 → 不产生 org 权限、不给 JWT 带 `tid`/`oid`
- **`USER` 不是合法的 relation 角色**（那是 `users.role` 的值）。历史上有 5 处 relation 创建点默认写 `USER`（register 绑定既有 email / `BindUser` 默认 / confirmation 会话 / batch import / `CreateUser` 带 org），导致顾客 JWT `tid` 非空并可能获得 namespace 主组织权限 → #2030 已统一为 `member`，并加数据迁移（`20260922_user_relation_role_member`）+ 受影响用户补挂 `customer` 角色

### 六原则

1. **一人一记录**：一个自然人 = 一条 `users` 记录（不再为同一人建多户）
2. **微信号 ↔ 用户 = 一对多（绑定表）**：`wx_user_bindings`（openid, user_id）为**唯一权威来源**；`users.wx_openid` 已废弃删除（#2019）。同一 openid 可绑定多个历史账户（兼容期），新流程按一人一记录收敛
3. **多身份**：员工/商户管理员/维修师傅 = 「用户 ↔ 组织」的 `user_org_relations`；**顾客 = 根组织（namespace primary org，即顶层组织）member 关系上的 `customer` 职能角色**（B1，**非独立组织**）。同一用户可同时具备
4. **顾客身份 = 零权限职能角色（B1,#2027）**：`customer` 职能角色附着在用户「**根组织**（namespace primary org）member 关系」的 `functional_roles` 上；bootstrap 为每个 namespace 播种 `customer` 角色模板（零权限）；**不建独立顾客组织**（根组织全员 member，不能当顾客组织）
5. **组织上下文切换**：微信登录返回 `contexts[]{org_id, org_name, label}`；选择某上下文 → 按其 relation 签发 JWT；「切换登录点」= 切换组织上下文
6. **删除 = 解除关联/标记删除**：网点删 relation、商户级联、系统管理员标记删除（记录保留、可重新加回）

### 四个裁定（用户已批准）

| # | 裁定 | 内容 |
|---|------|------|
| **D1** | 顾客上下文 JWT **tid 保持空** | 顾客身份（`customer` 角色）仅用于身份归属/切换展示，**不改变数据隔离模型**（#688/#833/#1579 地基不动）；顾客仍以 `oid`/`tid` 空、从 instrument/order 反推租户的方式工作，`/api/user*` 保持 userOptionalAuth |
| **D2** | 手机号/邮箱已有账户时 → **唯一性硬校验，禁止管理员代挂**（一人一号） | **不静默复用、不允许管理员从冲突清单挑既有用户挂接**（防误绑）。返回 `40902`「该手机号/邮箱已在本平台注册，请让本人登录后自助加入（作为员工加入 / 注册为顾客）」。**身份追加仅限本人自助**（微信/手机登录即身份凭证）。当前无 SMS provider，不做验证码确认 |
| **B1** | 顾客身份用**角色**而非组织 | `customer` 职能角色（零权限）附着在既有**根组织** `member` 关系上。因载体关系是 `member`（`wxAccountPayload` 显式跳过）→ **D1 自动满足、隔离零改动**。授予：会员注册 / 「注册为顾客」；**管理员建户不给**。撤销 = 移除角色（D4） |
| **D3** | 被标记删除用户再次微信登录 → **重新激活原户** | 保留业务数据归属，避免归属再分裂（不新建户） |
| **D4** | 删除 = **标记删除 + 解除关联** | relation 删除（网点）/商户级联/系统管理员标记删除；用户记录保留、可重新加回 |
| （衔接） | 解绑微信 → **删除绑定行**（#2020） | `wx_user_bindings` 为权威源，解绑必须落在此表 |

### 关键约定

- **登录点选择页展示**：一个登录点 = 一个组织关系 或「顾客」；顶部 greeting「欢迎 {name}」。不再展示「账户昵称」语义（一人一记录）
  - **登录点模型（#3243 D1）**：同一组织的多重角色合并为**一条**登录点，角色是它的徽标；禁止按角色拆出多个选项。维修师由 `functional_roles`（`repair_technician`）承载（#3257/#3258），不是独立身份、不产生第二个选项
  - **角色徽标（D4）**：`角色徽标 = role ∪ functional_roles`（`site_admin` 隐含 `site_member`；展示序 网点管理员 → 员工 → 维修师傅 → 商户管理员 → 商户员工）。顾客标签为「顾客」
  - **label（D2）**：基名 = IAM 覆盖 label → `org_name` → `site_name` → `merchant_name` → `#<org_id:8>`；同响应内重名才逐级升级为「商户名 · 基名」/「商户名 · 网点名」/「基名 · #<org_id 前 6 位>」/**「基名 · #<user_id 前 4 位>」**（跨账户同一 `org_id`：不同用户的同一组织靠 `user_id` 前缀区分），仍重名再按 `(user_id, account)` 追加 ` · #<序数>` 兜底 —— 同一响应内非顾客 label 严格互不相同
- **兼容期**：存量多户（同一 openid 多 user）在 #2029 合并前保持双形态可用；`wx-accounts` 返回旧形态时前端需兼容
- **账密登录上下文派生与选择（#3565）**：
  - beaconiam password grant 与微信流程**共用** `BuildLoginContexts` / `DeriveLoginContexts`：非 `member` 的 active 组织关系 → 组织上下文；用户持有 `customer` 功能角色 → 追加顾客上下文（排在最后）。多上下文时返回 `{needs_context_selection:true, user_id, contexts, exchange_token}` 且不签发 token；单上下文直签；无上下文沿用历史 `resolveUserOrg` 回退。
  - IAM 新增 `POST /api/v1/auth/password-login-select`（消费一次性 `exchange_token` 按 `org_id` / `customer` 签发，reuse/过期 `400 invalid or expired exchange_token`，非成员/`member` 关系 `403`）与 `GET /api/v1/auth/login-contexts`（JWT 保护，返回当前用户 `user_id` + `contexts`）。
  - tuneloop 代理：`POST /api/auth/login-select`（exchange_token 模式或已登录 bearer 模式；bearer 模式复用 IAM `POST /api/v1/auth/select-org`，顾客上下文需携带 `client_id=<namespace>_wechat`，即 `app_type=wechat` 的 client）、`GET /api/auth/login-contexts`；错误映射：过期 `401/40110`、无权 `403/40303`、匿名 `401/40104`、上游异常 `502/50001`。
  - 登录标识表单：用户名 / 邮箱 / **11 位手机号**等价（`#496`）；非 11 位纯数字（如 `456789`）不是手机号、也不是已知用户名 → `40006`。
- **上下文切换后的个人中心显示（#2077/#2078，已确诊）**：
  - **「用户名密码登录」归属（#3805）**：用户名密码登录归登录页（登录态之外，weapp `pages-weapp/login/index`，游客态 Profile / 注册页可达；H5 OAuth 登录流程）；登录点选择页（`/account-select`）只负责登录点选择，不内嵌用户名密码表单；已登录切换页仅展示当前账号登录点（`GET /api/auth/login-contexts`），不展示微信绑定他账号分区；未登录微信绑定账号列表保留为登录流程。其他账号登录走退出登录后的登录页流程。
  - 员工上下文『路人』根因 = **租户自动作用域 × 零租户自注册户**：`addTenantScope`（db.go Query/Delete 回调，#688 地基）按 JWT `tid` 追加 `WHERE tenant_id = ?`；员工上下文 `tid=<组织租户>` 而自注册户本地 `users.tenant_id = 00000000-…`（注册时上下文无租户）→ 按 `iam_sub` 查询仍被过滤 → GET `/users/me` 落 fallback 最小 shape（『路人』/『未绑定手机』）、PUT `/users/me` **静默 0 行更新**。顾客上下文 `tid=""`（D1）回调早退故正常
  - **修复（#2078）**：`database.IdentityCtx(ctx)`（覆盖 `TenantIDKey=""` 使作用域回调早退）用于 GET/PUT `/users/me`——按已验证 JWT `sub`（全局唯一 iam_sub）定位自身记录的身份端点，无跨租户泄漏面；**其他按 iam_sub 查询的员工上下文路径需逐个评估后再用**
  - **备忘记法**：凡「按 JWT 身份键（iam_sub / user.ID）查 users 行」的查询，若运行上下文可能带非零租户声明（员工上下文），必须评估租户作用域是否误伤零租户行

## P3 后的上下文 claim 语义（tuneloop 侧，#2255）

> P3 = 代码侧停用 `tenant_id` 作为自动可见性锚，统一为**商户 org / membership 锚**。矩阵与批次真值见 `docs/ops/tenant-id-audit.md` §A5 / §A7；对外契约总则见 `docs/spec/api/api.md` §1.5.6。

- **claim 本身不变**：员工上下文 JWT 仍带 `tid`（组织租户；多商户共享时该值可能与 `merchants.tenant_id` 相同）与 `oid`；顾客上下文 `tid` 保持空（D1 不变）。P3 不修改 IAM token 结构。
- **`tid` 用途收窄**：`tid` 不再单独决定数据可见性。已迁移路由挂 `middleware.ExplicitTenantScope()` → `database.ExplicitTenantScopeOnly`（`backend/database/db.go:143`）使 `addTenantScope`（同文件 `:103`）跳过自动注入，由 handler 显式按**商户 org** 过滤；未 opt-in 路由仍走 `addTenantScope` 回退。
- **写入归属**：取业务对象（order / instrument / repair_request）的商户 org；不得取 `users.tenant_id` 本地缓存（顾客零租户 / 员工共享 tenant 均不可靠）。
- **身份查询**：按 `iam_sub` / user.ID 查 `users` 时须评估 `addTenantScope` 误伤零租户行；身份端点用 `database.IdentityCtx(ctx)`（`db.go:222`，见 #2078）。
- **共享 tenant 歧义**：`merchants.tenant_id` 为多商户共享值时，`tid` 不能定位唯一商户 → 用 `resolveOperatorMerchant*`（org 优先 → 唯一 tenant → 共享不解析，#2247/#2251/#2255）。
- **真值来源**：`docs/ops/tenant-id-audit.md` §A5（ISO 矩阵）/ §A7（逐批与逐路由判定）。

## 微信小程序登录流程

> 完整架构说明见 `docs/topics/wechat/weapp.md`（#2016 起以 `wx_user_bindings` 为绑定权威源）。

```
wx.login() → code → POST /api/auth/wx-accounts → BeaconIAM
                                              ↓
                                  jscode2session → openid
                                              ↓
                            查 wx_user_bindings WHERE openid
                                  /               \
                              无绑定           有 1..N 绑定
                                ↓                 ↓
                        查注册会话/引导注册    返回 contexts[]
                                              （组织名+标签）
                                                    ↓
                                        选择上下文 → wx-login-select
                                        → 按 relation 签发 JWT
```

**关键点**:
- Tuneloop 仅做代理转发，不直接处理 wx code
- **绑定关系唯一权威源 = `wx_user_bindings`**（`users.wx_openid` 已废弃，#2019 删除本地列）
- 一人一记录：新流程不再为同一 openid 新建第二个用户
- 顾客上下文 `tid` 保持空（D1）
- 下单时检测信息完整性，缺 phone/email 则跳转注册补全页
- 详情见 `docs/topics/wechat/weapp.md`

## 已向 IAM 组提交的 Issue

| Issue | 内容 |
|-------|------|
| [beaconiam#313](https://github.com/HiJohns/beaconiam/issues/313) | UpdateUserRoleInOrg 改为 JSON body |
| [beaconiam#315](https://github.com/HiJohns/beaconiam/issues/315) | JWT Claims 文档修正（oid/gid）|
| [beaconiam#324](https://github.com/HiJohns/beaconiam/issues/324) | CreateUser/CreateOrg 支持 skip_activation 参数 |
| [beaconiam#325](https://github.com/HiJohns/beaconiam/issues/325) | CreateOrg 返回 initial_password |
| [beaconiam#366](https://github.com/HiJohns/beaconiam/issues/366) | 微信小程序登录: wx-login 端点 + users 表 openid 字段 |

## skip_activation 功能说明

Tuneloop `POST /api/merchants` 新增 `skip_activation` 参数（tuneloop #730）。

### 调用路径

**Path A — skip_activation=true**：
```
CreateMerchant → CreateUser(SkipActivation=true, password)  ← CreateOrg(SkipActivation=true)
  → IAM 创建 active 用户                                        → IAM 创建 org + active admin
  → BindUser 立即执行                                            → BindUser 立即执行
  → SetUserCustomerPermissions 立即执行                          → SetUserCustomerPermissions 立即执行
  → AssignRoleTemplate 立即执行                                  → AssignRoleTemplate 立即执行
```
依赖 beaconiam #324（skip_activation API）和 #325（CreateOrg 返回 initial_password）。

**Path B — skip_activation=false**（现有流程）：
```
CreateMerchant → CreateUser(CallbackURL)  ← CreateOrg(CallbackURL)
  → IAM 创建 pending 用户                                       → IAM 创建 org + pending admin
  → BindUser 入队                                                → BindUser 入队
  → SetUserCustomerPermissions 入队（依赖 #323）                → SetUserCustomerPermissions 入队（依赖 #323）
  → 用户确认邮箱 → AcceptTasks 统一执行                          → 用户确认邮箱 → AcceptTasks 统一执行
```
依赖 beaconiam #323（SetUserCustomerPermissions 入队支持）。

## 邀请邮件/二维码建号（成员添加 v2，#3122；#3493 2026-12-14 修订）

成员管理 v2 的 create 模式（网点管理员为**未注册**用户新建成员）在**商户管理员审批通过时**由 tuneloop 调 IAM 建号，**邮箱选填**，tuneloop **不保存密码**：

```
A. password_mode=none + 有邮箱
POST /api/admin/invites/:id/approve
  → IAM CreateUser{ username, name, email, phone, password: "", skip_activation: false }
  → IAM 建 pending 用户 + 发 /confirm 邀请邮件（先点确认 → 跳 /setup-password 设密）
  → 设密完成 → tuneloop 状态 pending_activation → accepted

B. password_mode=none + 无邮箱
POST /api/admin/invites/:id/approve
  → IAM CreateUser{ ..., email: "", password: "", skip_activation: false, 不发邮件 }  ← IAM 需支持无邮箱 pending 建号不发送/不尝试确认邮件
  → 本地 pending_activation（activation_channel=qr_bind，待扫码绑定）；写 X 的组织昵称初值=create.name（#3300）
  → 管理端（商户管理员/提交网点管理员）POST /api/admin/invites/:id/bind-qr 生成绑定二维码（目标 X，TTL 覆盖注册耗时）
  → 用户扫码 Bind 页：wx.login → GET /auth/wx-accounts
     ├─ 已有个人账户 Y → POST /wechat-bind/confirm → IAM wx-bind 返回 needs_merge（target=X, existing=Y）+ merge_ticket
     └─ 无任何绑定账户 → 不调 confirm；带 token 进邀请专用简化注册页（仅姓名/手机号/协议；不显示身份证/第二证件/实名；不收会员费）
          → POST /auth/invite-register → 创建 active 基础顾客 Y + 绑定 openid + 授予 customer + 本地同步 → 回 Bind 页
          → 再 wx-accounts（已有 Y）→ needs_merge
  → Bind 页二次确认：邀请加入 XX（商户名）· YY（网点名，网点邀请）；原预建账号 X 废止、其姓名保留为组织昵称
  → POST /wechat-bind/merge → IAM wx-merge-confirm（扫码路径 allowPendingFrom=true，支持 X=pending/init/active；migratePassword=false）
  → X 置 obsolete；Y 保留并承接组织关系；本地 staff 行迁移 + X 的组织昵称转移为 Y 在本商户的组织昵称（#3300）
  → 邀请 accepted（不要求给 X 设密码；Y 无凭据走 #2446 设置登录账号）

C. password_mode=auto|manual
POST /api/admin/invites/:id/approve → IAM CreateUser(skip_activation=true + 初始密码)
  → 直接 active / accepted（邮箱选填，无邮箱不阻断）；写组织昵称初值（#3300）
```

- **现有能力与缺口（#3493/#3496 列明）**：
  - 已有 `POST /api/v1/auth/setup-password` + `/confirm` 流程（`GET /confirm?action=accept` 后转 `ConfirmSetupPassword`，前端 `ui/src/pages/Activation.tsx`）；有邮箱路径可复用；
  - 已有扫码合并：IAM `wx-bind` 对「openid 已绑其他存活账户 Y」返回 `needs_merge` + `merge_ticket`；`wx-merge-confirm` 扫码路径 `allowPendingFrom=true` 可直接合并 `pending/init/active` 的 X，且 `migratePassword=false` 不把 X 密码迁给 Y；
  - **缺口**：`CreateUser` 非 `skip_activation` 路径当前无条件创建确认会话并调用 `SendConfirmationEmail`；无邮箱 pending 建号需要不发送/不尝试发送邮件（且不向空邮箱投递失败）；
  - **缺口**：现有 `POST /api/users/me/wechat-bind` 只能为当前登录用户生成绑定码，需新增「管理员为目标账号 X 生成绑定二维码」能力；
  - **依赖**：组织昵称模型/解析 #3299 已合入；建员工写初值与合并转移（含停止改 `users.name`/IAM 账户名）由 #3297 子任务 #3300 承接，未落地前不得声称行为已验收；
  - **缺口/新增**：扫码微信无存活个人账户时 `wechat-bind/confirm` 必须返回 `needs_registration`（或等价状态），不得调用 IAM 直接绑定 X；需新增免会员费的邀请简化注册接口（创建基础顾客 Y、绑定 openid、授予 customer、本地同步），并处理预建 X 占用手机号/登录名的唯一键冲突（原子释放/迁移或等价方案，不得简单 409）；邀请上下文需暴露 `merchant_name`/`site_name`/角色供 Bind 页展示；绑定 token TTL 需覆盖注册耗时并可在页面往返/中断恢复中保留；
  - **会员费边界**：邀请简化注册不收会员费；标准顾客注册 / 员工自助开顾客账户（AccountSelect「注册为顾客」/结算拦截→标准 ProfileComplete 两阶段注册）仍收会员费（现状偏差：`POST /user/register-as-customer` 后端存在但前端未调用，`AccountSelect.goRegister` 跳 ProfileComplete，#3499 已记录）；
  - `user.activated` 回调在邮件 `/confirm` 确认时即触发，早于 `/setup-password` 提交；需补充设密完成可观测（影响有邮箱路径完成判定）。
- 申请/审批阶段**不得**提前建 IAM 用户（避免「用户还没接受就有账号」与孤儿）；invite 模式（已注册用户）全程不建号，只 `BindUserToOrganization` + `AssignRoleTemplate`。
- 落地页：有邮箱暂用 IAM `/setup-password`；无邮箱不设 X 密码，走合并流程，Y 无凭据时走既有小程序设置登录账号页（#2446）。
- 权威用例：`docs/cases/member-invitation-v2.md`（MI-01）。

## JWT 主体校验与会话吊销（#1735，配合 beaconiam#487）

> 2026-08-21 起，tuneloop 在 JWT 签名校验通过后增加一层**主体有效性校验**，以 beaconiam 为权威（本地 `users` 仅是缓存）。解决「删号/禁用/改密后旧 token 静默回落路人」问题。

### 校验规则（`backend/middleware/iam.go: enforceSubjectValidity`）

按优先级，签名校验通过后执行（GUEST token 跳过）：

| 条件 | 响应 | 语义 |
|------|------|------|
| IAM 查不到用户 | `40105 account_not_found` | 账户已删除 |
| `status != "active"` | `40106 account_inactive` | 账户已禁用 |
| `iat(秒) < token_version/1000` | `40107 token_revoked` | 改密码/禁用后签发的旧 token 已吊销 |

- **数据来源**：`IAMClient.GetUserAuthState(userID)` → beaconiam `GET /api/v1/users/:id` 的 `token_version` + `status` 字段（beaconiam#487 提供），进程内 TTL 缓存 30s（tuneloop 无 Redis）。
- **秒粒度比较**：JWT `iat` 是秒级 NumericDate、`token_version` 是毫秒——统一折算到秒比较，避免同秒内签发的合法 token 被误杀。
- **fail-open**：beaconiam 网络/5xx 故障时放行（日志告警），避免抖动导致全员登出；下个请求重试。

### 前端清 token 语义

小程序/H5/PC 收到 `40105/40106/40107` → **跳过静默 refresh** → 清除本地凭证 → 引导重新登录。禁止用 refresh 救活已吊销会话；网络错误保持登录态可重试。

### beaconiam 侧配套（#487 / #488）

- `users.token_version`（UnixMilli）：改密码 / 禁用 / 激活时 bump（`BumpTokenVersion()`）
- refresh 端点拒绝非 active 用户
- **refresh token 吊销校验（#488，已修复）**：refresh grant 同样校验 refresh token 自身的 `iat(秒) < token_version/1000` → 401 `token revoked`——改密后旧 refresh token 不再能换新 token，吊销机制在协议层闭环。秒级对称比较与 tuneloop 侧 40107 判定完全一致；`token_version=0`（从未 bump 的 legacy 用户）跳过校验。
  - 部署状态：beaconiam main `82566fb`（待随 #487 一并部署预生产后实测，验证清单见 tuneloop#1736）

### 标记删除账户再登录自助恢复（#2033 / D3，2026-09-24）

- **语义**：tuneloop `POST /admin/user-management/:id/mark-deleted` 经 IAM `DELETE /api/v1/users/:id`（`DeactivateUser`）软删——`users.status=inactive` + 停用全部 relation + 吊销 token。**被标记删除的用户再次微信登录时，beaconiam 自动恢复原户**（`status=active` + 按快照重启用 relation），避免注册路径分裂出新户导致业务数据归属丢失。
- **留痕列（beaconiam）**：`users.deactivated_reason='mark_deleted'` + `users.deactivated_relation_ids`（停用时 active relation ID 快照）。仅按快照恢复，**不复活**管理员此前手动移除的成员关系。
- **保守边界**：`status=deleted` → 维持 404 `wx_user_not_found`（#484 不变，走全新注册）；`inactive` 且**无** `mark_deleted` 留痕（管理员禁用/历史数据）→ 维持 403 `account not active`（不误激活）。
- **前端提示**：`wx-accounts`/多户选择返回 `reactivatable: true`，可用于「重新激活」提示。
- **tuneloop 本地缓存**：`users` 以 `iam_sub` 关联，恢复登录后自然续用；JWT 由恢复后的 relation 重新签发（授权走 JWT claims，不依赖本地缓存）。
- 迁移版本：beaconiam `20260924_mark_deleted_reactivation`。

## 授权码组织上下文与 PC 空上下文拒绝（#2454 / beaconiam#500）

- **授权码携带组织上下文**：`authorization_codes.org_id`（beaconiam 迁移 `20261123_authorization_code_org`）。
  - 单组织登录（或 namespace 过滤后只剩一个组织）签发 code 时直接绑定该组织；
  - 多组织登录签发的 code `org_id IS NULL`，用户在 IAM 组织选择页选定后由 `POST /api/v1/auth/select-org`（body `{org_id, client_id, redirect_uri, state, original_code}`）把组织写回该 code，并在响应中**返回新的 `code`**（`original_code` 即登录时拿到的旧 code）；
  - 授权端必须用 **select-org 返回的 code** 交换 token（用登录时的旧 code 会换回未绑定上下文的 token）。
- **legacy code 显式失败**：多组织账号的未绑定组织 code 交换返回 `400 org_not_selected`，不再静默签发空组织（`oid/tid` 为空、`fn_roles` 为空、零权限）USER token；已使用的 code 不得被 select-org 复用（`400 authorization code already used`）。
- **tuneloop PC 回调拒绝**（Decision Lock D3）：PC 分支（`client_type` 缺失）遇到空上下文 claims → `502` + `50202` + 「登录上下文缺失（未选择组织），请重新登录」，不写 cookie/localStorage；H5/小程序分支（`client_type ∈ {wx,wechat,mobile}`）不受影响（D4）。
- **PC 前端**：`/callback` 失败分支不落任何 token 并展示后端 message（2s 后重新发起 OAuth，可重选组织）；`40104` → `clearTokens()` + `logout_reason=org_context_missing` → 登出页提示「登录上下文缺失，请重新登录并选择组织」。
- **部署顺序**（Ops Follow-up）：beaconiam 先发布（授权码绑定组织），tuneloop 后发布；否则 PC 会稳定收到可诊断的 `50202`（不可登录但不再静默弹回）。
- 相关：#2457（组织名权威源）、#2455（同商户网点名唯一 + 组织名/网点名可辨识）、#2456（PC idle）。

### 2026-11-30 多组织登录回归（beaconiam 主线分叉 → 预生产丢 select-org 回灌）

- **现象**：预生产多组织账号（≥2 条可登录组织关系）在 PC **选完组织仍登不进**，页面只显示 `Authentication Error / 认证失败`；后端 `[Auth] PC callback rejected empty org context`。
- **根因**：beaconiam 本地 `main` 与 `origin/main` **分叉**（`git -C ../beaconiam rev-list --left-right --count origin/main...main` = `7 5`）。#514（select-org 回灌组织绑定 code）只在本地 main；11-30 预生产 IAM 由 `origin/main` 重建 → 回灌能力消失 → 多组织 code 换出空上下文 → tuneloop 50202。反向也一样：11-27 验证过的旧包早于 #508 合入，回退会丢「转让所有权」。
- **判定命令**（发布前后都可跑）：
  - `git -C ../beaconiam merge-base --is-ancestor <sha> origin/main`（#514 `f5a6488`、诊断日志 `7bb6e31`、#515 `6bda540`、#516 `8ca2c0b`、#508 `4a0cb5c`、#511 `8fa5eb9`）；
  - 产物探针：`curl -s https://<iam>/ | grep -oE 'assets/[^"]+\.js'` 取 bundle 后 `grep -c original_code`，**0 = 缺回灌能力**；
  - 日志：`journalctl -u beaconiam --since "10 min ago" | grep -c 'SELECT_ORG'`。
- **解除条件**：`origin/main` 同时含两侧能力（本单以 PR 合入 `fix/2708-reconcile-origin-main`），且预生产由该 `origin/main` 重新构建部署（Ops-Followup 回评 `original_code` ≥ 1）。
- **防复发**：发布检查表新增「beaconiam 主线无分叉」前置校验与「产物含 `original_code`」探针（`docs/ops/release-checklist.md`）。

## 账户生命周期：绑定 → 废止 → 顾客回退（#2567）

> Owner + Ken 2026-11-26 裁定。权威口径：`docs/cases/account-select.md`「扫码绑定的合并语义」。

**三态流转（合并场景，C = 被吸收的员工账户 / A = 保留的顾客账户）**：

| 阶段 | C（被吸收） | A（保留） |
|---|---|---|
| 合并前 | IAM `active` + 组织 relation（org/职能角色）；本地 `users.status=active`、三宿字段=组织身份 | IAM `active`，仅 `customer` 用途；本地 `users.role=USER`、`tenant_id`/`org_id`=nil UUID |
| 合并后（IAM 权威） | `status=obsolete`；组织 relation 停用（**不删除** IAM 用户） | 承接 C 的组织 relation（**同 org 冲突**：IAM 保留 A 的存活关系，并按角色优先级取高 + `functional_roles` 并集——由 beaconiam#522 在共享引擎交付；#522 落地前 A 的关系角色保持原值） |
| 合并后（本地缓存） | `users.status=obsolete`；`role=USER`、三宿字段=nil UUID；不进成员列表/人员管理 | 承接 `merchant_members`/`site_members`/`technician_profiles`；三宿字段镜像为组织身份；**IAM 未授权该组织时本地不迁移 staff 行**（本地不得高于 IAM，fail-closed） |

**同 org 冲突合并（#2794 口径）**：X 与 A 已在同一 org 时，IAM 只把 X 的关系 `is_active=false`，**不会就地升级 A 的关系角色**——「角色优先级取高 + `functional_roles` 并集」由 beaconiam#522 在共享引擎交付。在 #522 落地前，tuneloop 必须**本地不得高于 IAM**：读取 IAM 合并后的最终关系（`IAMClient.GetUserRelations`），逐组织判定是否迁移 staff 行；未授权 → 行留在已废止的 C，`users.roles` 镜像按 IAM 权威集合覆盖（`services.DeriveRoles` + `FilterKnownRoleCodes`）。本地禁止调用 IAM 写接口「补偿」角色（同一策略两份实现，其它消费方仍拿不到角色）。

**本地缓存收口（D2）**：`users.role` / `tenant_id` / `org_id` 是成员关系的**缓存**，任何改变成员的路径（合并、解绑、移除成员）都调用 `backend/handlers/user_cache.go` 的 `reconcileUserCache(tx, userID)` 重算，禁止各处手写这三列。合并路径已接入（本单）；解绑/移除成员由 #2568 接入。

**可见性（D3）**：成员列表（`GET /api/staff`）与人员管理三视图（`GET /api/admin/personnel`）一律只列 `status IN ('active','pending')`。`obsolete`/`disabled`/`deleted` 不出现；`pending` 保留（PC 列表渲染「待确认」、激活流程依赖）。

**可追溯（D5）**：`audit_logs` 的 `ACCOUNT_MERGE` 行记录 `from_local/from_iam_sub/to_local/to_iam_sub/org_id/source:"qr_bind"`，与本地 `obsolete` 行共同构成「A 吸收了哪个员工账号」的反查链。

**跨库红线（D7）**：C 的待办只做**本地**关闭（`staff_invites`→`rejected`、`confirmation_sessions`→`cancelled`）。IAM 侧 `user_task_queues` 属运维范畴，tuneloop 不得直连 IAM 库（见 `docs/ops/pending-user-orphan-cleanup.md` §5），需要清理由运维在 IAM 侧执行。

**密码步骤（D4）**：合并成功后仅当 A 无登录凭据时提示「设置登录密码 + 确认密码」（复用 #2446 凭据表单）；A 已有密码则直接成功页——不得对已有密码账户重复弹窗。

## IAM 孤儿查询端点（#2470 / beaconiam#502）

- **问题**：`GET /api/v1/users?status=pending` 对非全局管理员**按活跃组织关系过滤**
  （beaconiam `internal/handler/user_handler.go`：`VisibleOrgIDs > 0` 时
  `id IN (SELECT user_id FROM user_org_relations WHERE org_id IN … AND is_active)`）。
  创建流程本地事务回滚留下的孤儿**没有任何关系** → 永远不返回；实测 IAM 有 2 个 pending
  而接口 `scanned=1`。
- **上游修复（beaconiam#502）**：新增只读端点，命名空间内全量查询、不套用关系可见性过滤。

| 项 | 契约 |
|---|---|
| 路径 | `GET /api/v1/users/orphans` |
| Query | `min_age_minute`（创建时间早于该分钟数）、`page`、`page_size`（tuneloop 用 100，上限 100 页） |
| 鉴权 | 用户 token（`Authorization`），命名空间管理员及以上 |
| 响应 | `{ "users": [...], "total": n, "scanned_pending": n }`（`users` 与 tuneloop `services.User` 同构：`id`/`username`/`name`/`email`/`phone`/`status`/`org_id`/`created_at`） |
| 语义 | `users` = 满足 `min_age_minute` 的**无活跃关系** pending 候选；`scanned_pending` = 命名空间内全量 pending 数（用于 `scanned` 展示，不得用 `users` 条数推断） |

- **tuneloop 消费与回退（D2，先发 tuneloop 后发 IAM 也安全）**：
  `services.IAMClient.ListOrphanCandidatesWithToken` 先调上述端点；遇到下列任一形态即回退到
  既有 `GET /api/v1/users?status=pending`，置 `Unsupported=true`：
  1. **404 / 405**（旧 IAM 无该端点）；
  2. **`400` 且 `error` 为 `invalid user id`**（路由被 `GET /users/:id` 抢占：`orphans` 不是 UUID，
     见下节「2026-11-30 预生产实测」）；
  3. **响应缺 `users` 字段**（协议错误，区别于「合法空列表」）。

  判据唯一实现：`services.orphanEndpointUnsupported`（404/405）+
  `services.IAMEndpointShadowed`（400 + 机器码，fail-closed，**不扩宽** `IAMEndpointMissing` 的 404 语义）。
  回退日志：`log.Printf("[IAMOrphan] orphan endpoint unsupported (status=%d), fallback to scoped pending list")`
  与 `log.Printf("[IAMOrphan] orphan endpoint unsupported, fallback to scoped pending list")`。

#### 2026-11-30 预生产实测（#2733）

- **现象**：`GET /api/admin/iam-orphans` → `502`，`{"code":50200,"message":"failed to list IAM orphan candidates: … {\"error\":\"invalid user id\"}"}`。
- **根因**：beaconiam `origin/main` 尚未注册 `/api/v1/users/orphans`（beaconiam#502 OPEN），请求被
  `/users/:id` 命中，`id="orphans"` 非 UUID → 上游回 **400**（不是 404）；而客户端当时只把 404/405
  当「端点缺失」→ 不触发回退 → handler 把 `err.Error()` 拼进用户可见 message（上游原文外溢）。
- **修复判定命令**：
  ```bash
  grep -n "IAMEndpointShadowed\|orphanEndpointUnsupported" backend/services/iam_failure.go backend/services/iam_client.go
  grep -n "respondIAMFailure" backend/handlers/iam_orphan.go   # List 与 Purge 两个调用点
  ```
  修复后：400 抢占形态 → `200` + `fallback_unsupported=true` + `endpoint=pending`；
  其它上游失败 → `50200`（瞬时）/ `50015`（持久配置）固定中文，上游 JSON 只进日志。
- **对外标记**：`GET /api/admin/iam-orphans` 响应 `fallback_unsupported`（bool）+
  `endpoint`（`orphans|pending`）+ `scanned`（新端点取 `scanned_pending`，回退取可见 pending 条数）；
  PC 面板据 `fallback_unsupported` 显示「当前 IAM 版本不支持全量孤儿扫描（仅显示可见 pending）」。
- **部署顺序**：tuneloop 先发（带回退）→ beaconiam#502 后发；回退期面板显示能力提示，不静默。
- 相关：#2369（孤儿面板来源）、#2382（预生产回执被本缺陷阻塞）、#2469（同面板空态/告警 UX）。
