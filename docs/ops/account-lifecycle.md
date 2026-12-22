# 账户生命周期与数据完整性

> 一个可登录、有权限、有关联网点的用户，必须在三个系统中同时存在且数据一致。

## 系统分布

| 系统 | 数据库 | 表 | 存储内容 |
|------|--------|-----|----------|
| **IAM** | `beaconiam_debug` | `users` | IAM 侧用户身份 |
| **IAM** | `beaconiam_debug` | `user_org_relations` | 组织绑定 + 权限位图 |
| **Tuneloop** | `tuneloop_debug` | `users` | 本地用户记录 |
| **Tuneloop** | `tuneloop_debug` | `site_members` | 网点关联 |

## 创建流程

### 普通创建（需邮箱确认）
```mermaid
sequenceDiagram
    participant F as 前端
    participant B as Tuneloop
    participant I as IAM
    
    F->>B: POST /api/users {name, phone, email, username, site_id}
    B->>B: 校验唯一性（phone/email/username）
    B->>I: POST /api/v1/users (创建 IAM 用户)
    I-->>B: {user_id: "..."} ← 注意响应格式是扁平 JSON
    B->>B: 校验 iamResp.UserID != ""
    B->>I: BindUserToOrganization (组织绑定)
    B->>I: SetUserCustomerPermissions (设置权限位图)
    B->>B: db.Create(&user) (写入本地 users 表)
    B->>B: db.Create(&site_member) (写入 site_members 表)
    B-->>F: {code: 20000}
```

### skip_activation=true（直接激活）

管理员创建时可以使用 `skip_activation=true` 跳过邮箱确认流程，用户直接激活：

```mermaid
sequenceDiagram
    participant F as 前端
    participant B as Tuneloop
    participant I as IAM
    
    F->>B: POST /api/merchants {admin_name, admin_email, skip_activation: true}
    B->>I: CreateUser(SkipActivation=true, password) 或 CreateOrg(SkipActivation=true)
    I-->>B: {user_id, status: "active", initial_password}
    B->>I: BindUserToOrganization (立即执行，不入队)
    B->>I: SetUserCustomerPermissions (立即执行)
    B->>I: AssignRoleTemplate (立即执行)
    B-->>F: {code: 20100, data: {initial_password: "..."}}
```

**关键差异**：
- IAM 用户状态直接为 `active`，无需邮箱确认
- BindUser、SetUserCustomerPermissions、AssignRoleTemplate 全部同步执行，不入队
- 响应中返回 `initial_password`，前端需展示给管理员

## 用户数据完整性清单

一个完整的用户账户，必须满足以下全部条件：

### 1. IAM 侧
- [ ] `beaconiam_debug.users` 有记录 → `id` 即为 IAM 用户 ID
- [ ] `beaconiam_debug.user_org_relations` 有记录:
  - `user_id` = IAM 用户 ID
  - `org_id` = 所属组织的 ID（朝阳店 = `65ad8d7f-...`）
  - `role` = 业务角色（`site_member` / `site_admin` 等）
  - `cus_perm` ≠ 0（非零权限位图）
  - `sys_perm` 按角色需求设定

### 2. Tuneloop 侧
- [ ] `tuneloop_debug.users` 有记录:
  - `iam_sub` = IAM 用户 ID（与 IAM 侧的 `id` 一致）
  - `tenant_id` = 租户 ID
  - `org_id` = 组织 ID
- [ ] `tuneloop_debug.site_members` 有记录:
  - `user_id` = 本地用户 ID
  - `site_id` = 关联网点 ID
  - `role` = 网点角色（`site_member`）

## 标记删除与自助恢复（#2033 / D3）

- `POST /admin/user-management/:id/mark-deleted` = **软删**：IAM `status=inactive` + 停用 relation + 吊销 token（留痕 `deactivated_reason='mark_deleted'` + relation ID 快照）。
- **再登录自助恢复**：被标记删除的用户再次微信登录 → beaconiam 自动恢复原户（`status=active` + 按快照重启用 relation），数据归属不变。
- 不可恢复：`status=deleted`（404，走全新注册）；`inactive` 无留痕（403，管理员禁用）。
- 运维含义：误标记删除可让用户重新登录自助回滚；如需彻底不可登录，应走禁用（非 mark-deleted）或 purge。

## 自助注销（#3168 / S1）

> 端点：`POST /api/user/account/cancel`（契约见 `docs/spec/api/api.md` §2.4.2）。前端入口与二次确认页由 S2 承担。

- **状态语义（终态、不可恢复）**：注销后 IAM `status='deleted'`、本地 `users.deleted_at` 非空 + `users.status='deleted'`。与「标记删除（#2033 / `inactive` + `mark_deleted`）」不同，`deleted` **不会**被再次微信登录自动复活（`reactivateMarkedDeletedUser` 只认 `inactive + mark_deleted`），因此**没有冷静期、没有恢复入口**；数据保留（订单/乐器/审计）不动。
- **IAM 侧只有一次写**：`PUT /api/v1/users/:id` 同时写入终态、解绑微信绑定（空 `wx_openid`）、轮换密码（触发 `token_version` 自增）。**不使用** `DELETE /api/v1/users/:id`：该 handler（`DeactivateUser`）会把状态覆盖成 `inactive + mark_deleted`（即 `reactivateMarkedDeletedUser` 的复活组合），且 tuneloop 的 client token 无 functional roles，调用恒 403。写后必须 `GET /api/v1/users/:id` 复核 `status='deleted'`。
- **旧 token 立即失效**：随机密码轮换使 IAM `token_version` 自增 → 旧 access token 变 `40107`、refresh 变 `token revoked`；同时 `middleware.enforceSubjectValidity` 每个请求向 IAM 取 `status`/`token_version`，非 `active` → `40106`。随机密码只用于这一次调用，**不落日志、不入审计、不进响应**。
- **微信解绑**：空 `wx_openid` 是文档化的解绑形态，清空 `wx_user_bindings` 全部绑定行。解绑而非改索引，是为了避免已注销账户出现在微信登录的「切换登录点」列表里。
- **核身批次作废**：该用户 `status='pending'` 的 `face_capture_batches` 置 `rejected` + `reject_reason='账号已注销'`（复用既有 rejected 语义，不新增枚举），同时释放 `uq_face_capture_batches_user_kind_pending`（`(user_id, kind) WHERE status='pending'`，#3328）部分唯一索引；`approved` 行保持原样。仍按「全部 kind 一并作废」处理的入口不止注销：管理员驳回证件（`backend/handlers/user_management_idcard.go`）与身份信息变更（`backend/handlers/user_staff.go`）同样作废该用户全部 pending；#3328 只把人脸重提收窄为 `kind != 'second_doc'` 的 pending。
- **失败语义（不静默）**：IAM 拒绝终止（`403`/`404`，如账户没有任何活跃组织关系）→ `409` + `40924` + `audit_logs.action='SELF_CANCEL_IAM_FORBIDDEN'`，本地零变更（不可重试，需人工）；其他 IAM 失败或写后复核未达终态 → `502` + `SELF_CANCEL_IAM_FAILED`，本地零变更（可重试）；IAM 已终止但本地事务失败（含 `RowsAffected != 1`）→ `500` + 事务外 `SELF_CANCEL_LOCAL_WRITE_FAILED`。
- **重新注册前置**：tuneloop 侧不再把已注销账户当作可复用账户——`services.scanUserConflicts` 跳过 `inactive`/`deleted`（员工 create-or-get 会新建账号），`findLocalUserForSync` 只匹配存活行（同步不会把已注销的本地行「复活」）。端到端「同手机/邮箱/用户名重新注册成功」依赖 IAM `CreateUser` 唯一性收口（HiJohns/beaconiam#530）。
- **阻断条件**：进行中订单（11 个状态，见 api.md §2.4.2）与未结清账单（欠款 `order_payment_records` + 待退 `settlements`）任一存在 → 409，且**零写入**。
- **审计**：`audit_logs.action='SELF_CANCEL'`（事务内），`details` 含 `reason`/`has_credential`/`wx_openid_sha256`/`face_batches_rejected`/`token_revoked`/`iam_final_status`（openid 只存 sha256，不存原文）；三类失败审计在事务外独立写入，不随回滚消失。

### 交互与契约修订（#3614 / Owner Decision 2026-12-18）

- **不要求填写确认文本与密码**：`POST /api/user/account/cancel` 请求体 `{}` 即可注销（有微信绑定仍解绑并 `wx_unbound=true`）；`confirm_text` 非空不匹配仍 `40002`，`password` 非空仍走 IAM 密码校验/频控/锁定（`40923` / `42300` / `42900`，仅携带时可能返回）；无密码提交同样完成唯一一次 IAM 终态写（`status=deleted` + 清微信绑定 + 随机密码吊销 token）、本地软删、`pending` 核身批次 `rejected` 与 `SELF_CANCEL` 审计。
- **页面只读展示当前账号**：注销页从 `GET /api/users/me` 读取 `phone` 并脱敏只读展示（如 `138****8926`；无手机号/读取失败时展示当前登录账号标识并提示「未获取到手机号」），同时展示确认文案「将注销手机号 … 绑定的账号，注销后不可恢复」；手机号/账号标识只展示、不提交、不参与后端定位，注销目标始终只取 JWT `iam_sub`。
- **H5/weapp 密码框差异**：H5 保留可选登录密码框做额外二次确认；weapp 不显示密码输入框（避免小程序注册用户无用户可感知密码/不知道密码形成注销死胡同），见 `docs/cases/h5-weapp-differences.md` A34。其余终态/审计/阻断语义不变。
- **二次确认弹窗（#3693）**：注销页点击「注销账号」先经平台 `dialog.confirm` 二次确认（标题「确认注销账号」，正文「注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？」，按钮「取消」/「确认注销」）；仅确认（严格返回 `true`）后才调用 `POST /api/user/account/cancel`，取消/关闭零请求并保留表单，弹窗异常顶部显式报错且零请求；H5/weapp 均适用，后端契约不变、不恢复 `confirm_text` 输入框。

**已知限制（运维需知）**

- **IAM 组织关系未停用**：`user_org_relations.is_active` 仍为 `true`，只影响 IAM 侧成员列表展示，不构成登录或复活通道（登录判定读 `users.status`）。「一次性终止（终态 + relation 停用 + token 吊销）」的原子能力由 HiJohns/beaconiam#531 承接。
- **无组织关系的账户**：当前 IAM 的 `UpdateUser` 对非本人调用要求目标用户至少 1 条活跃 relation，因此没有 relation 行的账户会返回 `40924`，需人工处置（`GrantCustomerRole` 需要 `namespace_id`，tuneloop 只持有 namespace 名，不为「注销而授予角色」）。

## 邀请加入与 P3 自注册建号（#2114）

> **v2 口径（#3122，#3493/#3496 2026-12-14 修订）**：权威用例见 [`docs/cases/member-invitation-v2.md`](../cases/member-invitation-v2.md)。本节“P3 被邀请人接受时自注册建号”是旧口径；v2 改为未注册用户在**商户审批通过时**由 tuneloop 调 IAM 建号（`password_mode=none`：有邮箱发邀请邮件设密，无邮箱走管理端绑定二维码+扫码合并 X→Y（X 废止、姓名保留为组织昵称）；`auto`/`manual`：初始密码直接激活），邀请模式只对已注册用户。

> 各级管各级：网点管理员不能直接创建/挂接非本商户成员；须经商户管理员审批后由**被邀请人本人**接受时建号（一人一号，禁止管理员代挂）。领域契约见 [organization.md](../cases/organization.md) O-02/O-04/O-05。

### 三条加入链路（v2）

| 链路 | 场景 | v2 结果 |
|------|------|---------|
| **P1** | 目标已是本商户成员 | 网点管理员直接 `bind(C, role)`，本地 `site_members`，通知本人 |
| **P2** | 已注册、非本商户成员 | 网点管理员 lookup → invite 申请；默认商户审批 → `pending` → 本人接受 → 绑定；有 `member:add` 可免审批 |
| **P3** | 未注册 | create 申请；默认商户审批 → **审批通过时** tuneloop 调 IAM 建号（`password_mode=none`：有邮箱邀请邮件设密 / 无邮箱绑定二维码+扫码合并 X→Y；`auto`/`manual`：初始密码）→ `pending_activation` 或直接完成；**不再接受时自注册** |

### create（P3）审批通过后的建号

1. 商户管理员 `approve`（或 `member:add` 免审批提交）→ tuneloop 调 IAM `CreateUser`：
   - `password_mode=none` + 邮箱非空：无密码、`skip_activation=false`、发送邀请/确认邮件 → IAM 发 `/confirm` 链接 → 用户 `/setup-password` 设密；
   - `password_mode=none` + 邮箱为空：无密码、`skip_activation=false`、**不发送/不尝试邮件**（需 IAM 支持无邮箱 pending 建号）→ `pending_activation`（待扫码绑定）；管理端生成绑定二维码 X → 用户扫码：
     - 已有个人账户 Y → 既有合并流程（needs_merge 二次确认 → `wx-merge-confirm`）→ X 废止、Y 保留并承接组织关系；
     - 无任何绑定账户 → 绑定页带 token 进**邀请专用简化注册页**（只保留姓名/手机号/协议，不显示身份证/第二证件/实名，**不收会员费**）→ 创建基础顾客 Y + 绑定 openid → 回 Bind 页确认合并；
     **不给 X 设密码**；
   - `password_mode=auto|manual`：`skip_activation=true` + 初始密码 + `force_password_change`（邮箱选填）；
2. 本地 `users`（`iam_sub`）+ 组织绑定（A:member / B:member / C:{role}）+ `site_members` 落库；写 X 的组织昵称初值=create.name（#3300）；`staff_invites` 记录 `activation_channel`/`activated_at`；
3. 邀请邮件模式：用户点链接并设置密码成功后 → 状态 `accepted`（注意现有 IAM `user.activated` 在 `/confirm` 点击即触发，早于设密提交，不能单独据此判完成）；无邮箱模式：用户扫码确认合并 X→Y 后 → `accepted`（X obsolete、Y 保留；X 的组织昵称转 Y；Y 无登录凭据走 #2446 设置登录账号；取消/失败保持 `pending_activation` 待扫码）；密码模式：建号完成即 `accepted`；
4. 失败不标记完成；IAM 建号成功但本地失败 → 补偿/孤儿记录，禁止静默。
5. 能力/依赖（实现前补齐）：无邮箱 pending 建号不发送邮件；管理员为目标账号 X 生成绑定二维码（tuneloop 新端点，邀请上下文含商户名/网点名/角色，TTL 覆盖注册）；`wechat-bind/confirm` 对无账户微信返回 `needs_registration`（不得直接绑 X）；邀请简化注册接口（免会员费、无证件/实名，创建客户 Y、授予 customer、绑定 openid；处理预建 X 占用手机号/登录名冲突）；IAM `wx-merge-confirm` 现有 `allowPendingFrom=true` 可合并 pending X（复用）；组织昵称建号初值/合并转移依赖 #3300（#3299 模型/解析器已合入）。
6. 会员费边界（#3499）：邀请入职简化注册**不收会员费**；员工**自助开顾客账户**（AccountSelect「注册为顾客」/结算拦截「尚未注册会员」→ 标准 `profile-complete` 两阶段注册）**保留会员费**与标准注册要求。

### invite（P2）接受时只绑定

1. 用户在移动端「我的 → 系统消息」接受（`POST /api/user/invitations/:id/accept`）；
2. 不创建 IAM 用户；`BindUserToOrganization` + `AssignRoleTemplate`（必须用服务身份，见 #3066）+ 本地 `site_members`；
3. 置邀请 `accepted` + 通知网点管理员；失败不标记完成，重试幂等。

### 完整性要求

- [ ] IAM `users` 有记录；`user_org_relations` 含 A:member / B:member / C:{role} 三段（member 为零权限枚举角色）
- [ ] 本地 `users`（`iam_sub` 一致）+ `site_members`（网点关联）落库
- [ ] assign 失败**不标记 accepted**（可重试）+ accept 幂等（已 bind 跳过，仅补 assign）；失败不静默吞错（红线）
- [ ] 无邮箱 + `password_mode=none`：不发送邮件、生成绑定二维码；已有个人账户直接合并 X→Y；无绑定账户先走邀请专用简化注册（免会员费/无证件实名）建基础顾客 Y 再回 Bind 合并（X 废止、Y 承接组织关系、姓名转组织昵称）；不给 X 设密码；姓名 `invitee_name` 持久化并在列表展示

## PC 管理后台静置超时（#2456）

**策略**：PC 管理后台静置 **1 小时**退出；微信小程序 / H5 前端**不受影响**（保持既有长期登录行为）。

| 端 | 会话事实源 | 续期语义 |
|----|-----------|---------|
| PC（**仅** OAuth 回调，`client_type` 非 wx/wechat/mobile） | 本地 `pc_sessions`（`iam_sub` + `refresh_hash` + `last_activity_at TIMESTAMPTZ`） | `/auth/refresh` 校验静置时长，超时返回 HTTP 401 `code 40110`，不再向 IAM 续期；**续期不前移活动时间** |
| H5（`client_type=wx`）/ 小程序（`/auth/wx-login`、`/auth/login` 账密登录） | 无 `pc_sessions` 行 | 保持既有 7 天 refresh 语义，不套用 idle |

- **活动信号**：只有显式用户交互（`POST /auth/pc-activity`，前端 60s 节流 + 服务端 60s 节流）。后台轮询/定时请求不计活动，**续期本身也不前移活动时间**，否则 60s 轮询会把会话永久保活。
- **配置**：`PC_IDLE_TIMEOUT_MINUTES` 默认 60；`0` 禁用；负数/非法回落 60；上限 1440（超出截断）。会话策略属部署配置，不设后台配置页。
- **既有令牌（部署前签发、无 `pc_sessions` 行）**：不做追溯拒绝，下次登录起生效。
- **前端行为**：收到 `40110` → 清空本地 token + `logout_reason=idle_timeout` → `/logout` 提示「登录已超时，请重新登录」。

## 常见缺失模式与症状

| 缺失环节 | 症状 |
|----------|------|
| `iam_sub` 为空 | IAM 用户已创建但本地未关联 → 可登录 IAM 但 JWT 无 tid/oid → 40104 被踢回登录页 |
| 无 `user_org_relations` | IAM 用户有但无组织绑定 → JWT 无 tid/oid → 同上 |
| `cus_perm = 0` | 组织绑定有但权限位图未设 → 前端菜单全部隐藏，显示"权限不足" |
| 无 `site_members` | 本地记录有但无网点关联 → 人员管理列表"关联网点"为空 |

## 关键陷阱

### IAM CreateUser 响应格式
IAM API 返回**扁平**格式 `{"user_id": "xxx"}`，但 `iam_client.go` 先尝试解析嵌套格式 `{"data": {"user_id": "xxx"}}`。
- 第一层 `json.Unmarshal` 对扁平响应**静默成功**（缺失的 `data` 键→零值，不报错）
- `UserID` 为空 → 后续绑定全部跳过
- **修复**：`err != nil || result.Data.UserID == ""` 条件触发 fallback

### 角色权限位图
`cus_perm` 是位图整数，由 `ComputeCusPermBitmapExt` 根据 `PermissionRegistry` 的 bit 映射计算:
- site_member (值=8679): instrument:create/read/update/maintain + order:create/read/update + audit_log:read
- site_admin (值=待确认): 包含以上 + instrument:delete + order:cancel + appeal:read/handle
- `sys_perm` 为 0 时中间件 pass-through，不阻塞请求

## 手动修复参考

```bash
# 1. 设 iam_sub
docker exec -it jobmaster-postgres psql -U tuneloop_user -d tuneloop_debug \
  -c "UPDATE users SET iam_sub = '<IAM_USER_ID>' WHERE id = '<LOCAL_USER_ID>';"

# 2. 建立 IAM 组织绑定
docker exec -it jobmaster-postgres psql -U iam_user -d beaconiam_debug \
  -c "INSERT INTO user_org_relations (id, user_id, org_id, role, is_active, created_at, updated_at)
       VALUES (gen_random_uuid(), '<IAM_USER_ID>', '<ORG_ID>', 'site_member', true, now(), now());"

# 3. 设 IAM 权限位图
docker exec -it jobmaster-postgres psql -U iam_user -d beaconiam_debug \
  -c "UPDATE user_org_relations SET cus_perm = 8679
       WHERE user_id = '<IAM_USER_ID>' AND org_id = '<ORG_ID>';"

# 4. 建本地网点关联
docker exec -it jobmaster-postgres psql -U tuneloop_user -d tuneloop_debug \
  -c "INSERT INTO site_members (tenant_id, site_id, user_id, role)
       VALUES ('<TENANT_ID>', '<SITE_ID>', '<LOCAL_USER_ID>', 'site_member');"
```

---

## 六、媒体数据生命周期

### 6.1 基本规则

`instrument_media` 表记录的媒体数据遵循以下生命周期规则：

| 事件 | 行为 | 说明 |
|------|------|------|
| 用户移除（网点/商户） | 记录保留 | 媒体归属乐器而非用户，ON DELETE SET NULL |
| 乐器删除 | 级联删除 | `instrument_id` 外键 `ON DELETE CASCADE` |
| 商户/租户删除 | 手动清理 | MediaCleanupService 输出待清理列表，管理员确认后执行 |

### 6.2 定时清理

- **服务**: `MediaCleanupService`（`backend/services/media_cleanup.go`）
- **间隔**: 每 24 小时执行一次
- **保留期**: `MEDIA_RETENTION_YEARS`（默认 5 年），通过环境变量或 `system_settings` 表配置
- **行为**: 仅输出待清理批次列表和 SQL 提示，不自动删除（需人工确认后手动执行）
- **红线**: AGENTS.md 禁止 AI 自行修改数据库，清理必须由用户确认

---

> 来源: #701 事故 — IAM 响应格式变迁导致 `iam_sub` 为空，连锁引发绑定、权限、网点三缺。
