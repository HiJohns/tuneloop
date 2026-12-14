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
        controls: [手机号/邮箱输入, 查询结果提示, 姓名, 登录名, 邮箱(选填), 手机号, 职位, 简介, 角色, 备注, 密码模式]
        displays: [命中类型提示, 审批要求提示, 无邮箱+不设密码提示]
        ops:
          - {type: api, method: POST, path: /sites/:id/members/apply}
    api: {method: POST, path: /sites/:id/members/apply, params: [identifier, name, username, email, phone, position, bio, role, note, password_mode, password?, force_password_change?]}
---

# MI-01 成员添加/邀请 v2（单一权威）

> **本文件是成员添加/邀请的权威用例。** `organization.md` O-02/O-06、`user-management.md` P-07/P-08、`account-lifecycle.md` 邀请章节、`cases.md` §0.2.x、`ui.md` §3.28/§3.30、`api.md` 邀请端点若与本文件冲突，以本文件为准，并按下文「迁移清单」同步。
>
> 来源：#3122 / #2934 / #2935 / #2114 / #2228；Owner 决策 2026-12-05/06；**Owner 2026-12-14 补充**（#3493）：邮箱选填、`password_mode=none`（完全不生成/不设置密码）、无邮箱时管理端生成绑定二维码、绑定后设置密码。

## 1. 两种模式

| 模式 | 适用 | 是否建 IAM 用户 | 是否需要用户“接受” |
|---|---|---|---|
| **create（新建）** | lookup 未命中任何已注册用户 | 是（审批通过后） | 否：有密码模式直接可登录；`none` 模式由用户设密码/激活 |
| **invite（邀请）** | 命中已注册用户 | 否（只绑定组织关系） | **是**：在有效期内接受 |

## 2. Owner 决策

- **一人可同时属于多个商户**（2026-12-06）：`existing_outside_merchant` 不是冲突，按邀请处理；接受后增加该商户组织关系，登录时出现多商户身份。
- **默认需商户管理员批准**；商户管理员可将 **`member:add`（添加成员）权限**授予网点管理员：
  - 未授予：`not_found`（新建）与 `existing_outside_merchant`（邀请商户外成员）都必须商户审批；
  - 已授予：上述两类**跳过商户审批**，由网点管理员直接提交/建号/发邀请；
  - `existing_same_merchant` 始终免审批（仅加网点关系）；
  - 商户管理员自身不受限。
- `member:add` 是独立权限（不等于审批权 `member:invite`），授予以商户为单位、可撤销、需审计；默认关闭。
- **邮箱选填**（2026-12-14）：创建（create）表单的邮箱不是必填；填写时按所选密码模式发送邮件，不填写时不发送任何邮件，也不得阻断建号/申请。
- **密码模式含 `none`**（2026-12-14）：可以选择完全不生成、也不设置密码；有邮箱走邀请邮件设密，无邮箱走管理端绑定二维码 + 绑定后设密（见 §5/§6）。

## 3. Lookup 判定矩阵（服务端唯一判定）

网点管理员提交手机号/邮箱后，服务端返回以下之一：

| lookup 结果 | 模式 | 默认审批 | 网点管理员有 `member:add` 时 | 后续 |
|---|---|---|---|---|
| `not_found` | create | 需要商户审批 | **免审批** | 审批/直接通过 → 按 `password_mode` 与邮箱分支处理（见 §4/§5） |
| `existing_outside_merchant` | invite | 需要商户审批 | **免审批** | 审批/直接通过 → `pending` → 用户接受 → 绑定 → `completed` |
| `existing_same_merchant` | invite | 不需要 | 不需要 | 直接 `pending` → 用户接受 → 绑定网点 → `completed` |
| 多命中 / 手机号与邮箱命中不同用户 | — | — | — | `40900/40002` 阻断，要求管理员确认 |

商户管理员执行 create/invite 时：**跳过商户审批**（商户管理员即审批人）；其余判定相同。

> 多商户：同一用户在不同商户可各有组织关系；邀请/新建只影响当前商户，不要求退出其他商户。

## 4. 状态机

```text
create（默认需审批）:
  waiting_approval
    ├─ 商户拒绝 → abandoned（实现可写 rejected + reject_reason=merchant_rejected）
    └─ 商户同意
         ├─ password_mode=none + 有邮箱
         │    → pending_activation（activation_channel=email，邀请邮件已发）
         │    → 用户点邮件链接确认 → 设置密码 → completed
         ├─ password_mode=none + 无邮箱
         │    → pending_activation（activation_channel=qr_bind，未发邮件）
         │    → 管理端生成绑定二维码 → 用户扫码绑定 → 设置密码 → completed
         └─ password_mode=auto|manual
              → completed（IAM 用户已建且已可登录）

create（网点管理员有 member:add）:
  同上，跳过 waiting_approval
  （none+邮箱/无邮箱 → pending_activation；auto/manual → completed）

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
| `pending_activation` | **新增** | **已创建、已批准但尚未激活/未登录**（含三种子态，见下表） |
| `pending` | `pending` | 邀请待接受 |
| `completed` | `accepted` | 完成 |
| `abandoned` | **新增**（或 `rejected` + reason=`merchant_rejected`） | 商户拒绝 |
| `rejected` | `rejected` | 用户拒绝 |
| `expired` | `expired` | 超时 |

### 4.1 `pending_activation` 子态与可见性

以下子态均由 `staff_invites` 字段派生/记录（建议字段：`activation_channel`、`bound_at`、`activated_at`）：

| 子态 | 判定 | 列表展示 | 管理端操作 |
|---|---|---|---|
| **待激活·邮件已发** | `password_mode=none` 且 `email` 非空且未完成 | 待激活（邀请邮件已发） | 重发邀请邮件（`member:invite`）；无邮箱时不出现此按钮 |
| **待激活·待扫码绑定** | `password_mode=none` 且 `email` 为空且未绑定 | 待激活（待扫码绑定） | 生成绑定二维码（商户管理员或提交申请的网点管理员，限本网点范围） |
| **待激活·已绑定待设密码** | 扫码绑定成功但尚未设置密码 | 待激活（已绑定，待设置密码） | 重新生成绑定二维码 / 用户重新扫码继续设置密码 |

- 「已创建、已批准但尚未登录」= `pending_activation` 的三种子态；**提交申请的网点管理员侧必须可查看**（本网点/本人提交记录），不得只能由商户管理员在邀请管理看到。
- 子态推进到 `completed` 的判定：`none` 模式必须以**密码设置成功**为准；现有 IAM `user.activated` 回调在 `/confirm` 点击时就触发（早于 `/setup-password` 提交），不能单独作为「设密完成」的判据（需 IAM 提供设密完成事件/可查询状态或由 tuneloop 在设密接口成功后落终态）。
- 二维码绑定并设置密码成功后 → `accepted`；若中途退出未设密码，保持 `pending_activation`（已绑定待设密码），可重新扫码完成。

## 5. 字段与密码模式

### create 表单（不含照片）

姓名（必填）、登录名（必填，全站唯一）、**邮箱（选填）**、手机号（必填）、职位、简介、角色、备注。

> **姓名不丢失（#2989 实测问题）**：create 申请的 `name` 必须随 `POST /api/sites/:id/members/apply` 一同提交并持久化（`staff_invites.invitee_name` 与 `request_payload.name`），邀请管理/申请记录「对象」列展示 `姓名 + 手机号/邮箱`；不得再出现旧流程中「表单填了姓名、`buildSiteApplyPayload` 丢弃、列表显示 `-`」的情况。旧数据 `invitee_name` 为空时列表可回落显示 identifier，但不能覆盖/丢弃新申请的姓名。

### 邮箱（选填）

| 填写情况 | 行为 |
|---|---|
| **填写邮箱** | 作为邮件通道；`password_mode=none` 时审批通过后由 IAM 发送邀请/设密邮件（用户点链接设密）；`auto`/`manual` 时邮箱仅作资料/通知用途，不阻断直接激活 |
| **不填写邮箱** | **不发送任何邮件**；`password_mode=none` 时审批通过后为 `pending_activation`（待扫码绑定）；`auto`/`manual` 正常直接激活 |

- 邮箱格式非法（填写了但格式错误）→ 申请提交 `40002`；
- 不再有「无邮箱无法发送邀请邮件」的阻断提示或「无邮箱只能选自动/手动密码」限制；
- 表单在「未填邮箱 + `password_mode=none`」时提示：**「未填写邮箱：审批通过后将生成绑定二维码，用户扫码绑定并设置密码。」**

### 密码模式（`password_mode`）

| 模式 | 生成/保存密码 | 有邮箱 | 无邮箱 |
|---|---|---|---|
| **`none`（默认）**：完全不生成、也不设置密码 | 审批时不生成密码；tuneloop **不保存密码** | 审批通过 → IAM `pending` 建号并发邀请邮件（`/confirm` → `/setup-password`）→ 用户设密码后完成 | 审批通过 → IAM `pending` 建号且**不发送邮件** → `pending_activation`（待扫码绑定）→ 管理端生成绑定二维码 → 用户扫码绑定并进入设置密码页 → 设密后完成 |
| **`auto`**：自动生成 | 审批时生成一次性初始密码（仅管理员屏幕展示一次，可加密暂存至审批） | 直接激活（`completed`）；不依赖邮箱 | 直接激活（`completed`） |
| **`manual`**：手动填写 | 管理员设定初始密码（加密暂存，可勾选首次登录强制修改） | 直接激活（`completed`）；不依赖邮箱 | 直接激活（`completed`） |

- 选择 `none` 时隐藏自动/手动密码与强制改密选项；
- **命名兼容**：v2 初稿的 `email_invite` 即「`none` + 有邮箱」；本修订后统一用 `password_mode=none|auto|manual`，`email_invite` 如保留仅作旧别名映射到 `none`（且必须有邮箱），不得再要求无邮箱时强制改用密码模式。

### 无邮箱 + `none`：二维码绑定与设密流程（目标行为）

1. 商户管理员审批通过（或 `member:add` 免审批直接提交）→ tuneloop 调 IAM 建 `pending` 用户（无密码、无邮箱邮件）；本地 `users`/成员关系待激活；
2. 网点管理员在提交记录/商户管理员在邀请管理看到 `pending_activation`（待扫码绑定），点击「生成绑定二维码」；
3. 用户用微信扫码打开小程序 Bind 页 → 绑定该目标账号的 openid（`wx-bind`）：
   - openid 未绑定任何存活账号 → 绑定成功，进入设置密码页；
   - openid 已绑定其他存活账号 Y → 走既有 `needs_merge` 二次确认（见 §7），不得静默多绑定/合并；
4. 设置密码页提交新密码（用户名沿用建号时的登录名；密码规则与现有凭证页一致：≥8 位且含大小写/数字）；
5. 密码设置成功 → 目标 IAM 用户置 `active`（设密并激活）→ 邀请 `accepted`，二维码 token 状态完成；
6. 若用户中途退出未设密码：保持 `pending_activation`（已绑定待设密码），管理端可重新生成二维码/用户重新扫码继续；此期间该账号不可登录（wx-login 对非 active 拒绝）。

- 绑定二维码为**管理员为目标账号一次性生成**（不是当前登录用户自己的绑定码），有短 TTL、单次消费、可重新生成；权限限商户管理员（`member:invite`）或提交该申请的网点管理员（本网点范围）；
- 二维码仅在 `pending_activation` 且需要扫码的子态可生成；已完成后再次生成/扫码必须显式拒绝或幂等提示，不得改绑。

### invite 表单

手机号/邮箱（lookup 命中）、角色、备注；不设置用户名/密码。

## 6. IAM 调用时机与契约

| 模式 | 时机 | 调用 |
|---|---|---|
| create + `none` + 邮箱 | 商户审批通过（或免审批提交） | `CreateUser`（无 password、`skip_activation=false`、email 非空、发送邀请/确认邮件）→ IAM 发 `/confirm` 邮件；本地 `users.status=pending`；用户点链接转 `/setup-password` 设密；设密完成后本地 `pending_activation→accepted` |
| create + `none` + 无邮箱 | 商户审批通过（或免审批提交） | `CreateUser`（无 password、`skip_activation=false`、email 为空、**不得发送/尝试发送邮件**）→ IAM `pending` 用户 + 本地保存 `iam_user_id`；`staff_invites.pending_activation`（待扫码绑定） |
| create + `none` + 无邮箱（绑定码） | 管理端点击生成 | 新增管理员签名/授权端点：为目标账号创建短 TTL 绑定 token 并生成小程序码；校验 invite 状态与权限 |
| create + `none` + 无邮箱（扫码） | 用户扫码 | weapp Bind 页 → `POST /wechat-bind/confirm` → IAM `wx-bind`；成功且目标无密码时返回 `needs_password_setup` + 一次性 `setup_ticket`；已绑定存活账号 → `needs_merge` 既有分支 |
| create + `none` + 无邮箱（设密） | 用户提交设置密码页 | 校验一次性 `setup_ticket`（绑定目标账号/openid/短 TTL）→ 设置密码并激活 IAM 用户（复用/对齐 IAM setup-password 或服务端设密+激活路径）→ 本地 `accepted`；**不得要求尚未激活的用户先登录取得 token** |
| create + `none` + 邮箱（设密完成） | 用户提交 `/setup-password` | IAM 设密成功；tuneloop 以设密完成事件/查询或回调落 `accepted`（现有 `user.activated` 早于设密提交，需修正/补充判据） |
| create + `auto`/`manual` | 商户审批通过（或免审批提交） | `CreateUser`（password、`skip_activation=true`、`force_password_change` 可选）→ 绑定组织/角色；`completed` |
| invite | 用户接受 | 不建号；`BindUserToOrganization` + `site_members` + 角色模板；角色模板必须用服务身份（不依赖受邀人 token，见 #3066） |
| 1a 合并 | 用户登录后绑定微信 / 扫码合并 | 走现有 X→Y 合并（#522/#2445/#2567）；若 Y 缺少登录凭据则进入现有设置登录账号页（#2446）；不改变 invite 终态语义 |

- 申请/审批阶段**不得**提前创建 IAM 用户（`invite` 模式在用户接受后仅绑定）；
- IAM 建号成功但本地失败 → 补偿/孤儿记录；本地成功但 IAM 失败 → 不留半成品；
- **现有 IAM 能力缺口（实现前需补齐/确认）**：
  1. `CreateUser` 非 `skip_activation` 路径当前会无条件创建确认会话并发送确认邮件；无邮箱 pending 建号必须支持不发送邮件（不得向空邮箱投递），且返回可用于后续绑定/激活的用户 id；
  2. 现有 `POST /api/users/me/wechat-bind` 只能为当前登录用户生成绑定码；需新增**管理员为目标账号生成绑定码**端点与权限校验；
  3. `wx-bind` 可绑定 openid 到 pending 目标用户，但 `wx-login` 要求 `status=active`；且现有 `/pages-weapp/credentials` 需要登录 token；需提供「绑定成功后无需登录即可设密并激活」的一次性凭证/接口（或由 tuneloop 在验证绑定凭证后调用 IAM 设密并置 active）；
  4. `user.activated` 回调当前在邮件 `/confirm` 确认时即触发、早于 `/setup-password` 提交；需能观测「密码已设置完成」，避免列表提前标为已激活/已登录；
  5. 现有 `needs_credentials` 仅判断 `username` 为空或等于手机号，不能识别「已指定登录名但未设密码」；如中途退出需要个人中心/后续入口继续设密，应补充 `has_password`/`needs_password_setup` 判据。

## 7. 场景 1a：新建员工 + 已有个人顾客账户

1. 网点管理员按 `not_found` 建申请（实际用户已有个人账户，只是未命中该手机号/邮箱）；
2. 审批通过 → IAM 建新员工账户 X（按密码模式：`none` 时待激活；`auto/manual` 直接激活）；
3. 用户用 X 登录后台/小程序，或在 `none`+无邮箱时扫管理员生成的绑定二维码；
4. 该微信已绑个人账户 Y → 提示合并（确认页展示目标组织/原员工/原员工账户将废止）；
5. 合并后 Y 保留，X 废止，组织关系转入 Y；
6. 不需要“接受邀请”；合并完成后用 Y 登录/切换员工身份；Y 若尚无登录凭据则按 #2446 进入设置登录账号页；Y 已有密码则直接完成。

依赖：#522（角色升级）、#2992（合并后设置登录账号不能写错账户）。

## 8. 错误与竞态

| 场景 | 处理 |
|---|---|
| 登录名/手机号/邮箱冲突 | 申请时预检 + 审批时二次校验；`409` + 中文原因 |
| 邮箱未填 + `password_mode=none` | 合法，不发邮件；进入待扫码绑定流程（不得报「邮箱必填」或强制改密码模式） |
| 邮箱已填但格式非法 | 提交 `40002`，不创建申请 |
| 未填邮箱 + 选择 old `email_invite` 别名 | 视同 `none`（若无邮箱按二维码绑定）或按兼容规则明确提示；不得静默改成 auto/manual 密码模式 |
| 提交后用户注册（create→invite 竞态） | 审批时重新 lookup；命中已注册则转 invite 或要求商户确认，不能盲目建号 |
| 邀请邮件发送失败（有邮箱路径） | 审批返回失败，保持 `pending_approval`；提供「重发邀请」；无邮箱路径不得尝试发邮件 |
| 绑定二维码过期/已使用/目标状态不符 | 显式 400/40002 或 409 中文提示（可行动：让管理员重新生成）；不得显示绑定成功 |
| 用户扫码绑定后未设置密码中途退出 | 保持 `pending_activation`（已绑定待设密码）；管理端可重新生成二维码，用户重新扫码继续设密；期间不可登录 |
| 扫码微信已绑定其他存活账户 | 必须 `needs_merge` 二次确认（X→Y 合并）；拒绝/取消不改绑定；不得静默多绑定 |
| 绑定设密时密码不合规 | 沿用既有密码规则（≥8 位含大小写/数字），表单内提示，不消费 ticket 或可重试（需幂等/明确错误） |
| pending 用户长期不激活 | `pending_activation` 超时 → `expired`；清理/重发；IAM 孤儿面板兜底 |
| 邀请接受时角色模板 403 | 依赖 #3066 / beaconiam#526；失败不得半写入 |
| 重复申请 | 同网点 + 同标识 + 活跃状态 → `40900` |
| 已在本网点 | 提示已是成员，不重复绑定 |
| `name` 缺失/被丢弃 | create 表单姓名必填；后端 `apply` 持久化并在列表展示；缺失返回 `40002`，不得静默写空导致对象列 `-` |

## 9. 待决

1. 邀请邮件/设密链接的落地页与品牌：有邮箱默认使用 IAM `/setup-password`；无邮箱扫码绑定后的设置密码页默认使用小程序内页面（复用设置登录账号表单的密码部分，以一次性绑定凭证提交，用户名取建号登录名）。
2. `member:add` 的授予粒度：按网点管理员个人授予，还是按商户给 `site_admin` 角色模板统一授予？默认按商户模板授予（可撤销，审计留痕）。
3. 无邮箱二维码绑定后的「激活与设密顺序」：默认按本文档为**设密成功后才置 active**（绑定成功但未设密保持 pending_activation）；如需允许微信先登录再补设密码，另需扩展 `needs_credentials`/`has_password` 并明确 PC 登录门禁。
4. 管理端生成绑定二维码的权限范围与入口：默认商户管理员 + 提交该申请的网点管理员（仅本网点），入口位于申请人可见的申请状态/邀请管理行操作；二维码 TTL 建议沿用 5 分钟、可重新生成。

> 一人多商户、默认需审批、`member:add` 可免审批已由 Owner 2026-12-06 拍板，不再作为未决项。邮箱选填、`password_mode=none`、无邮箱二维码绑定已由 Owner 2026-12-14 提出并通过流程推演，作为本文件目标口径。

## 10. 迁移清单（文档）

| 文件 | 动作 | 状态 |
|---|---|---|
| `docs/cases/member-invitation-v2.md`（本文件） | 邮箱选填、`password_mode=none`、`pending_activation` 子态、无邮箱二维码绑定/设密、姓名不丢失、IAM 缺口 | ✅ 2026-12-14 已修订（#3493） |
| `docs/cases/organization.md` O-02/O-06 | v2 口径提示 + 指针；O-06「必填邮箱+手机」改为邮箱选填，补充无邮箱二维码绑定分支 | ✅ 2026-12-14 已同步 |
| `docs/cases/user-management.md` P-07/P-08 | 同上 | ✅ 提示已加（2026-12-14 核对） |
| `docs/ops/account-lifecycle.md` 邀请章节 | create 分支按 `password_mode`/邮箱列表化；补充无邮箱二维码绑定与 IAM 缺口 | ✅ 2026-12-14 已同步 |
| `docs/cases/cases.md` §#2448 场景 | 邮箱选填、`password_mode=none`、绑定二维码设密 | ✅ 2026-12-14 已同步 |
| `docs/spec/ui/ui.md` §3.28/§3.30/§3.31 | 邮箱选填、密码模式三值、状态子态、网点管理员申请记录与绑定二维码入口、姓名展示 | ✅ 2026-12-14 已同步 |
| `docs/spec/api/api.md` 邀请端点 | lookup、apply 参数、approve/resend、bind-qr/setup-password、状态机、`member:add` | ✅ 2026-12-14 已同步 |
| `docs/spec/database/database.md` §2.3.1 | `staff_invites` 新列/状态/索引（`password_mode` 三值、`activation_channel`、`bound_at`） | ✅ 2026-12-14 已同步 |
| `docs/spec/permissions.md` | `member:add`（bit 31，见既有 PR #3130；实施计划另有 bit 冲突修订） | ✅ 既有 |
| `docs/spec/features.md` §5 组织管理 | 成员添加/邀请 v2 摘要 | ✅ 已加（2026-12-14 核对） |
| `docs/cases/account-select.md` | 1a：新建员工账号 + 已有顾客账户 → 合并 | ✅ 已加（2026-12-14 核对） |
| `docs/cases/transit.md` §4.1 | 中转网点 v2 提示（无商户审批） | ✅ 提示已加 |
| `docs/cases/registration-h5.md` | 顾客自注册 vs 员工建号边界 | ✅ 已加 |
| `docs/cases/h5-weapp-differences.md` | 新增 A24（成员添加/邀请，无差异） | ✅ 已加 |
| `docs/topics/iam/iam-notes.md` | 邀请建号时序（补充 `none` 分支 + IAM 缺口） | ✅ 2026-12-14 已同步 |

> 代码落地（#3122）时需把 organization/user-management 的旧 P1/P2/P3 段落正式替换，而不是只保留提示；#3122 Accepted Plan 需按本文件修订后再执行（v2 初稿的 `email_invite` +「无邮箱强制密码模式」口径作废）。

## 11. 实施拆分建议（代码）

| 阶段 | 内容 | 依赖 |
|---|---|---|
| S1 | 后端：`members/lookup`、`apply` 扩展字段（含 name/email 选填/`password_mode=none|auto|manual`）、`staff_invites` 迁移（`invitee_name`/`request_payload`/`activation_channel`/`bound_at` 等）、状态机 | — |
| S2 | 后端：approve 分派（create: `none`+email 邀请邮件；`none`+无邮箱免邮件建 pending；`auto/manual` 直接激活；invite→`pending`）、`resend`（仅邮件路径）、`password_ciphertext` 加密 | S1 |
| S3 | 前端：`SiteMemberApplyModal` lookup + create/invite 双表单（邮箱选填、密码模式三选、无邮箱提示、姓名保留）、无照片 | S1 |
| S4 | 前端：邀请管理/网点管理员申请记录：`pending_activation` 子态展示、重发邀请邮件、生成绑定二维码 Modal（轮询状态）、无法生成时的明确文案 | S2/S7 |
| S5 | 权限：`member:add` 注册与授予/撤销 + 审计 | — |
| S6 | 测试：审批/免审批/邮箱选填/none 邮件/none 无邮箱二维码绑定设密/中途退出/超时/竞态/合并（1a） | S2/S3/S7 |
| S7 | 跨仓（beaconiam）：无邮箱 pending 建号不发送确认邮件；管理员代生成绑定码/绑定后设密激活/设密完成可观测（has_password 或回调）；对齐 `user.activated` 时点 | — |
