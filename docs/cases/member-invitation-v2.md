---
id: MI-01
domain: member-invitation
flow: 成员添加/邀请（v2，单一权威）
steps:
  - seq: 1
    action: 网点管理员录入手机号/邮箱并 lookup
    frontend:
      - platform: [pc]
        page: /staff
        role: [site_admin]
        gate: "网点管理员且已绑定归属网点"
        reach: "人员管理 → 添加成员"
        controls: [手机号/邮箱输入, 查询结果提示, 姓名, 登录名, 邮箱, 手机号, 职位, 简介, 角色, 备注, 邀请邮件/密码模式]
        displays: [命中类型提示, 审批要求提示]
        ops:
          - {type: api, method: POST, path: /sites/:id/members/apply}
    api: {method: POST, path: /sites/:id/members/apply, params: [identifier, name, username, email, phone, position, bio, role, note, password_mode]}
---

# MI-01 成员添加/邀请 v2（单一权威）

> **本文件是成员添加/邀请的权威用例。** `organization.md` O-02/O-06、`user-management.md` P-07/P-08、`account-lifecycle.md` 邀请章节、`cases.md` §0.2.x、`ui.md` §3.28/§3.30、`api.md` 邀请端点若与本文件冲突，以本文件为准，并按下文「迁移清单」同步。
>
> 来源：#3122 / #2934 / #2935 / #2114 / #2228；Owner 决策 2026-12-05/06。

## 1. 两种模式

| 模式 | 适用 | 是否建 IAM 用户 | 是否需要用户“接受” |
|---|---|---|---|
| **create（新建）** | lookup 未命中任何已注册用户 | 是（审批通过后） | **否**：用户拿账号登录即可 |
| **invite（邀请）** | 命中已注册用户 | 否（只绑定组织关系） | **是**：在有效期内接受 |

## 2. Owner 决策（2026-12-06）

- **一人可同时属于多个商户**：`existing_outside_merchant` 不是冲突，按邀请处理；接受后增加该商户组织关系，登录时出现多商户身份。
- **默认需商户管理员批准**；商户管理员可将 **`member:add`（添加成员）权限**授予网点管理员：
  - 未授予：`not_found`（新建）与 `existing_outside_merchant`（邀请商户外成员）都必须商户审批；
  - 已授予：上述两类**跳过商户审批**，由网点管理员直接提交/建号/发邀请；
  - `existing_same_merchant` 始终免审批（仅加网点关系）；
  - 商户管理员自身不受限。
- `member:add` 是独立权限（不等于审批权 `member:invite`），授予以商户为单位、可撤销、需审计；默认关闭。

## 3. Lookup 判定矩阵（服务端唯一判定）

网点管理员提交手机号/邮箱后，服务端返回以下之一：

| lookup 结果 | 模式 | 默认审批 | 网点管理员有 `member:add` 时 | 后续 |
|---|---|---|---|---|
| `not_found` | create | 需要商户审批 | **免审批** | 审批/直接通过 → IAM 建号/发邀请邮件 → `pending_activation` → 用户设密码/激活 → `completed` |
| `existing_outside_merchant` | invite | 需要商户审批 | **免审批** | 审批/直接通过 → `pending` → 用户接受 → 绑定 → `completed` |
| `existing_same_merchant` | invite | 不需要 | 不需要 | 直接 `pending` → 用户接受 → 绑定网点 → `completed` |
| 多命中 / 手机号与邮箱命中不同用户 | — | — | — | `40900/40002` 阻断，要求管理员确认 |

商户管理员执行 create/invite 时：**跳过商户审批**（商户管理员即审批人）；其余判定相同。

> 多商户：同一用户在不同商户可各有组织关系；邀请/新建只影响当前商户，不要求退出其他商户。

## 4. 状态机

```text
create（默认需审批）:
  waiting_approval
    ├─ 商户拒绝 → abandoned
    └─ 商户同意
         ├─ 邀请邮件模式 → pending_activation →（用户设密码/激活）→ completed
         └─ 密码模式     → completed（IAM 用户已可登录）

create（网点管理员有 member:add）:
  pending_activation（邀请邮件）/ completed（密码模式），无 waiting_approval

invite（默认需审批，existing_outside_merchant）:
  waiting_approval
    ├─ 商户拒绝 → abandoned
    └─ 商户同意 → pending
invite（免审批：existing_same_merchant / member:add / 商户管理员）:
  pending
    ├─ 用户在有效期内接受 → completed
    ├─ 用户拒绝 → rejected
    └─ 超时（72h）→ expired（可重发）
```

状态映射到现有 `staff_invites.status`：

| 新语义 | 现有值 | 说明 |
|---|---|---|
| `waiting_approval` | `pending_approval` | 待商户审批 |
| `pending_activation` | **新增** | IAM 用户已建、邀请邮件已发，待设密码/激活 |
| `pending` | `pending` | 邀请待接受 |
| `completed` | `accepted` | 完成 |
| `abandoned` | **新增**（或 `rejected` + reason=`merchant_rejected`） | 商户拒绝 |
| `rejected` | `rejected` | 用户拒绝 |
| `expired` | `expired` | 超时 |

## 5. 字段与密码模式

### create 表单（不含照片）

姓名（必填）、登录名（必填，全站唯一）、邮箱、手机号（必填）、职位、简介、角色、备注。

密码模式：

| 模式 | 条件 | 行为 |
|---|---|---|
| **邀请邮件（推荐）** | 填写邮箱 | 审批通过时 IAM 建 `pending` 用户并发送 `/confirm` 邀请邮件；用户点链接设置密码；tuneloop **不保存密码** |
| 自动生成 | 无邮箱或管理员选择 | 审批通过时生成一次性初始密码；密码需在申请阶段加密暂存，审批时解密建号 |
| 手动填写 | 无邮箱或管理员选择 | 管理员设定初始密码；密码需加密暂存；可勾选「首次登录强制修改」 |

- 选择邀请邮件时，隐藏自动/手动密码与强制改密选项；
- 无邮箱时只能选自动/手动密码（表单提示「无邮箱无法发送邀请邮件」）；
- **照片不在此表单**（照片仅维修师需要，员工后续可补）。

### invite 表单

手机号/邮箱（lookup 命中）、角色、备注；不设置用户名/密码。

## 6. IAM 调用时机

| 模式 | 时机 | 调用 |
|---|---|---|
| create + 邀请邮件 | 商户审批通过 | `CreateUser`（无 password、`skip_activation=false`、`send_notification_email=true`、email）→ IAM 发 `/confirm` 邮件；本地 `users.status=pending`；组织绑定可排队，`user.activated` 回调落地 |
| create + 密码 | 商户审批通过 | `CreateUser`（password、`skip_activation=true`、`force_password_change`）→ 绑定组织/角色 |
| invite | 用户接受 | 不建号；`BindUserToOrganization` + `site_members` + 角色模板；角色模板必须用服务身份（不依赖受邀人 token，见 #3066） |
| 1a 合并 | 用户登录后绑定微信 | 走现有 X→Y 合并（#522）；个人账户 Y 保留，组织关系迁移；不改变申请状态 |

- 申请/审批阶段 **不得**创建 IAM 用户（邀请邮件模式在审批通过后才建）；
- IAM 建号成功但本地失败 → 补偿/孤儿记录；本地成功但 IAM 失败 → 不留半成品。

## 7. 场景 1a：新建员工 + 已有个人顾客账户

1. 网点管理员按 `not_found` 建申请（实际用户已有个人账户，只是未命中该手机号/邮箱）；
2. 审批通过 → IAM 建新员工账户 X（或邀请邮件模式 → 用户设密码）；
3. 用户用 X 登录后台/小程序 → 个人中心绑定微信；
4. 该微信已绑个人账户 Y → 提示合并；
5. 合并后 Y 保留，X 废止，组织关系转入 Y；
6. 不需要“接受邀请”；合并完成后用 Y 登录/切换员工身份。

依赖：#522（角色升级）、#2992（合并后设置登录账号不能写错账户）。

## 8. 错误与竞态

| 场景 | 处理 |
|---|---|
| 登录名/手机号/邮箱冲突 | 申请时预检 + 审批时二次校验；`409` + 中文原因 |
| 提交后用户注册（create→invite 竞态） | 审批时重新 lookup；命中已注册则转 invite 或要求商户确认，不能盲目建号 |
| 邀请邮件发送失败 | 审批返回失败，保持 `waiting_approval`；提供「重发邀请」 |
| pending 用户长期不激活 | `pending_activation` 超时 → `expired`；清理/重发；IAM 孤儿面板兜底 |
| 邀请接受时角色模板 403 | 依赖 #3066 / beaconiam#526；失败不得半写入 |
| 重复申请 | 同网点 + 同标识 + 活跃状态 → `40900` |
| 已在本网点 | 提示已是成员，不重复绑定 |

## 9. 待决

1. 邀请邮件链接的落地页/品牌（IAM 页面 vs tuneloop 页面）需与 IAM 对齐；默认使用 IAM `/setup-password`。
2. `member:add` 的授予粒度：按网点管理员个人授予，还是按商户给 `site_admin` 角色模板统一授予？默认按商户模板授予（可撤销，审计留痕）。

> 一人多商户、默认需审批、`member:add` 可免审批已由 Owner 2026-12-06 拍板，不再作为未决项。

## 10. 迁移清单（文档）

| 文件 | 动作 | 状态 |
|---|---|---|
| `docs/cases/organization.md` O-02/O-06 | v2 口径提示 + 指向本文件（P1/P2/P3 段落替换待代码落地时同步） | ✅ 提示已加 |
| `docs/cases/user-management.md` P-07/P-08 | 同上 | ✅ 提示已加 |
| `docs/ops/account-lifecycle.md` 邀请章节 | 改为审批时建号 + `pending_activation` + IAM 邀请邮件 | ✅ 已重写 |
| `docs/cases/cases.md` §#2448 场景 | create/invite + 审批/免审批 + 邀请邮件 | ✅ 已重写 |
| `docs/spec/ui/ui.md` §3.28/§3.30 | 「添加成员」文案、字段、审批矩阵、状态、密码模式 | ✅ 已改 |
| `docs/spec/api/api.md` 邀请端点 | lookup、请求字段、状态机、`member:add`、approve/resend | ✅ 已改 |
| `docs/spec/database/database.md` | `staff_invites` 新列/状态/索引（§2.3.1） | ✅ 已加 |
| `docs/spec/permissions.md` | `member:add`（bit 31） | ✅ 已加 |
| `docs/spec/features.md` §5 组织管理 | 成员添加/邀请 v2 摘要 | ✅ 已加 |
| `docs/cases/account-select.md` | 1a：新建员工账号 + 已有顾客账户 → 合并 | ✅ 已加 |
| `docs/cases/transit.md` §4.1 | 中转网点 v2 提示（无商户审批） | ✅ 提示已加 |
| `docs/cases/registration-h5.md` | 顾客自注册 vs 员工建号边界 | ✅ 已加 |
| `docs/cases/h5-weapp-differences.md` | 新增 A24（成员添加/邀请，无差异） | ✅ 已加 |
| `docs/topics/iam/iam-notes.md` | IAM 邀请邮件建号时序 | ✅ 已加 |

> 代码落地（#3122）时需把 organization/user-management 的旧 P1/P2/P3 段落正式替换，而不是只保留提示。

## 11. 实施拆分建议（代码）

| 阶段 | 内容 | 依赖 |
|---|---|---|
| S1 | 后端：`members/lookup`、`apply` 扩展字段/`password_mode`、`staff_invites` 迁移、状态机 | — |
| S2 | 后端：approve 分派（create→IAM 建号/邀请邮件；invite→`pending`）、`resend`、`password_ciphertext` 加密 | S1 |
| S3 | 前端：`SiteMemberApplyModal` lookup + create/invite 双表单、无照片 | S1 |
| S4 | 前端：邀请管理 `pending_activation`/`abandoned` 状态与「重发邀请」 | S2 |
| S5 | 权限：`member:add` bit 31 + 商户配置页授予/撤销 + 审计 | — |
| S6 | 测试：审批/免审批/邀请邮件/超时/竞态/合并（1a） | S2/S3 |
