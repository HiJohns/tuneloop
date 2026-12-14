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
> 来源：#3122 / #2934 / #2935 / #2114 / #2228；Owner 决策 2026-12-05/06；Owner 2026-12-14 补充（#3493）与澄清（#3496）：邮箱选填、`password_mode=none`（完全不生成/不设置密码）、无邮箱时管理端生成绑定二维码；**扫码走既有合并流程（新建账号 X 废止，用户既有个人账户 Y 保留），X 指定的姓名保留为组织内昵称（组织昵称）**。

## 1. 两种模式

| 模式 | 适用 | 是否建 IAM 用户 | 是否需要用户“接受” |
|---|---|---|---|
| **create（新建）** | lookup 未命中任何已注册用户 | 是（审批通过后；`none`+无邮箱时为待合并/待扫码临时账号 X） | 否：有密码模式直接可登录；`none`+有邮箱由用户设密；`none`+无邮箱扫码走合并流程 |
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
- **密码模式含 `none`**（2026-12-14）：可以选择完全不生成、也不设置密码；有邮箱走邀请邮件设密；无邮箱走管理端绑定二维码 + 既有扫码合并流程（见 §5/§6/§7）。
- **无邮箱扫码合并与组织昵称**（2026-12-14 澄清，#3496）：无邮箱+`none` 创建的新账号 X 仅作预建/绑定载体；用户用**已有个人账户 Y** 的微信扫码后走既有合并流程（#2445/#2567/#3297）：
  - **X 废止（`obsolete`）**，不作为最终登录账号，也不要求给 X 设密码；
  - **Y 保留**个人账户与个人姓名/昵称，承接 X 的组织关系/角色；
  - X 中指定的姓名保留为 **Y 在本商户的组织昵称**（`tenant_user_profiles.nickname`，用户×租户；按 #3297/#3299/#3300 口径，**不写入** Y 的 `users.name` / `users.nickname` / IAM 账户名）；
  - Y 若尚无登录凭据（如微信自助注册用户名=手机号），沿用 #2446 设置登录账号流程；Y 已有密码则直接完成。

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
         │    → 管理端生成绑定二维码 → 用户扫码（已有个人账户 Y）
         │    → 既有合并流程 needs_merge 二次确认 → 合并 X→Y
         │    → X obsolete、Y 承接组织关系；X 姓名转 Y 的组织昵称 → completed
         │    （扫码微信无任何存活个人账户时另见 §9 待决；不得把 X 当最终账号）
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
| `pending_activation` | **新增** | **已创建、已批准但尚未激活/未登录**（含两种子态，见下表） |
| `pending` | `pending` | 邀请待接受 |
| `completed` | `accepted` | 完成 |
| `abandoned` | **新增**（或 `rejected` + reason=`merchant_rejected`） | 商户拒绝 |
| `rejected` | `rejected` | 用户拒绝 |
| `expired` | `expired` | 超时 |

### 4.1 `pending_activation` 子态与可见性

以下子态由 `staff_invites` 字段派生/记录（建议字段：`activation_channel`、`activated_at`）：

| 子态 | 判定 | 列表展示 | 管理端操作 |
|---|---|---|---|
| **待激活·邮件已发** | `password_mode=none` 且 `email` 非空且未完成 | 待激活（邀请邮件已发） | 重发邀请邮件（`member:invite`）；无邮箱时不出现此按钮 |
| **待激活·待扫码绑定** | `password_mode=none` 且 `email` 为空且尚未完成合并 | 待激活（待扫码绑定） | 生成绑定二维码（商户管理员或提交申请的网点管理员，限本网点范围）；不是「待设密码」 |

- 「已创建、已批准但尚未登录」= `pending_activation` 的两种子态；**提交申请的网点管理员侧必须可查看**（本网点/本人提交记录），不得只能由商户管理员在邀请管理看到。
- `none`+无邮箱的完成判定：**合并确认成功（X→Y）** 即 `completed`（`accepted`），不要求给 X 设置密码；若用户扫码后取消合并/关闭页面/合并失败，邀请保持 `pending_activation`（待扫码绑定），可重新生成二维码或重新扫码，**不得把 X 激活成最终登录账号**。
- `none`+有邮箱的完成判定：以**密码设置成功**为准；现有 IAM `user.activated` 回调在 `/confirm` 点击时就触发（早于 `/setup-password` 提交），不能单独作为「设密完成」的判据（需 IAM 提供设密完成事件/可查询状态或由 tuneloop 在确认设密完成后落终态）。
- 合并完成后的组织昵称展示归 #3299 展示名解析器（工作场合：组织昵称 → 个人姓名 → 用户名）；本单不自行拼名字。

## 5. 字段与密码模式

### create 表单（不含照片）

姓名（必填）、登录名（必填，全站唯一）、**邮箱（选填）**、手机号（必填）、职位、简介、角色、备注。

> **姓名不丢失（#2989 实测问题）**：create 申请的 `name` 必须随 `POST /api/sites/:id/members/apply` 一同提交并持久化（`staff_invites.invitee_name` 与 `request_payload.name`），邀请管理/申请记录「对象」列展示 `姓名 + 手机号/邮箱`；不得再出现旧流程中「表单填了姓名、`buildSiteApplyPayload` 丢弃、列表显示 `-`」的情况。旧数据 `invitee_name` 为空时列表可回落显示 identifier，但不能覆盖/丢弃新申请的姓名。
>
> **姓名作为组织昵称**：新建员工账号（审批建号或提交时）写入该姓名作为 **组织昵称初值**（#3297/#3300：`tenant_user_profiles(tenant_id, user_id).nickname = name`）；无邮箱扫码合并 X→Y 时，该组织昵称随合并转到 Y（#3300 合并链路），不覆盖 Y 的 `users.name`/`users.nickname`/IAM 账户名。当前 develop 若仍为旧 #3297 实现（写 `users.name`），实现/验收以 #3300 目标口径为准并显式记录依赖。

### 邮箱（选填）

| 填写情况 | 行为 |
|---|---|
| **填写邮箱** | 作为邮件通道；`password_mode=none` 时审批通过后由 IAM 发送邀请/设密邮件（用户点链接设密）；`auto`/`manual` 时邮箱仅作资料/通知用途，不阻断直接激活 |
| **不填写邮箱** | **不发送任何邮件**；`password_mode=none` 时审批通过后为 `pending_activation`（待扫码绑定）；`auto`/`manual` 正常直接激活 |

- 邮箱格式非法（填写了但格式错误）→ 申请提交 `40002`；
- 不再有「无邮箱无法发送邀请邮件」的阻断提示或「无邮箱只能选自动/手动密码」限制；
- 表单在「未填邮箱 + `password_mode=none`」时提示：**「未填写邮箱：审批通过后将生成绑定二维码，用户扫码后合并到本人账户，姓名保留为组织内昵称。」**

### 密码模式（`password_mode`）

| 模式 | 生成/保存密码 | 有邮箱 | 无邮箱 |
|---|---|---|---|
| **`none`（默认）**：完全不生成、也不设置密码 | 审批时不生成密码；tuneloop **不保存密码** | 审批通过 → IAM `pending` 建号并发邀请邮件（`/confirm` → `/setup-password`）→ 用户设密码后完成 | 审批通过 → IAM `pending` 建号且**不发送邮件** → `pending_activation`（待扫码绑定）→ 管理端生成绑定二维码 → 用户用已有个人账户的微信扫码 → 既有合并流程 X→Y（X 废止；Y 承接组织关系；X 姓名保留为 Y 的组织昵称）→ 完成 |
| **`auto`**：自动生成 | 审批时生成一次性初始密码（仅管理员屏幕展示一次，可加密暂存至审批） | 直接激活（`completed`）；不依赖邮箱 | 直接激活（`completed`） |
| **`manual`**：手动填写 | 管理员设定初始密码（加密暂存，可勾选首次登录强制修改） | 直接激活（`completed`）；不依赖邮箱 | 直接激活（`completed`） |

- 选择 `none` 时隐藏自动/手动密码与强制改密选项；
- **命名兼容**：v2 初稿的 `email_invite` 即「`none` + 有邮箱」；本修订后统一用 `password_mode=none|auto|manual`，`email_invite` 如保留仅作旧别名映射到 `none`（且必须有邮箱），不得再要求无邮箱时强制改用密码模式。

### 无邮箱 + `none`：二维码扫码 → 既有合并流程（目标行为）

1. 商户管理员审批通过（或 `member:add` 免审批直接提交）→ tuneloop 调 IAM 建 `pending` 用户 X（无密码、无邮箱、不发送邮件）；本地 `users`（预建缓存）、组织绑定与 **X 的组织昵称初值=create.name** 落库/排队；`staff_invites.pending_activation`（`activation_channel=qr_bind`，待扫码绑定）；
2. 网点管理员在提交记录/商户管理员在邀请管理看到「待扫码绑定」，点击「生成绑定二维码」；
3. 用户用**已有个人账户 Y 的微信**扫码打开小程序 Bind 页 → `POST /wechat-bind/confirm` → IAM `wx-bind` 返回 `needs_merge`（target=X，existing=Y）→ Bind 页展示合并确认（目标组织、原员工 X 姓名、原员工账户将废止）；
4. 用户确认 → `POST /wechat-bind/merge` → IAM `wx-merge-confirm` 执行合并（扫码路径允许 X 为 `pending/init/active`，不迁移 X 密码到 Y）：
   - X 置 `obsolete`（废止，不可登录，保留审计；不再出现在成员列表）；
   - 组织关系/职能角色迁移/合并到 Y；
   - 本地 staff 行（`site_members`/`merchant_members`/`technician_profiles`）随 IAM 授权迁移到 Y；
   - **X 的组织昵称（管理员指定姓名）转移为 Y 在本商户的组织昵称**（#3300 唯一合并实现；Y 的个人姓名/个人昵称不变）；
   - 邀请 `completed`（`accepted`），二维码 token 状态完成；
5. Y 若尚无登录凭据 → 沿用既有合并成功页/设置登录账号流程（#2446，`/pages-weapp/credentials`）；Y 已有密码 → 直接完成；
6. 若用户取消合并/关闭页面/合并失败：X 保持 `pending_activation`（待扫码绑定），不发邮件；管理端可重新生成二维码/用户重新扫码；**不得把 X 激活为最终账号或要求给 X 设密码**。

- 绑定二维码为**管理员为目标账号 X 一次性生成**（不是当前登录用户自己的绑定码），有短 TTL、单次消费、可重新生成；权限限商户管理员（`member:invite`）或提交该申请的网点管理员（本网点范围）；
- 二维码仅在 `pending_activation` 且待扫码子态可生成；已完成后再次生成/扫码必须显式拒绝或幂等提示，不得改绑；
- **既有合并流程前提**：扫码微信已绑定一个存活的个人账户 Y。若微信未绑定任何存活账户（无 Y），现有 `wx-bind` 会直接绑定到 X、不触发合并；本文档目标要求「X 不成为最终账号」，该边界处理见 §9 待决，不在实现中静默回退成「X 直接登录」。

### invite 表单

手机号/邮箱（lookup 命中）、角色、备注；不设置用户名/密码。

## 6. IAM 调用时机与契约

| 模式 | 时机 | 调用 |
|---|---|---|
| create + `none` + 邮箱 | 商户审批通过（或免审批提交） | `CreateUser`（无 password、`skip_activation=false`、email 非空、发送邀请/确认邮件）→ IAM 发 `/confirm` 邮件；本地 `users.status=pending`；用户点链接转 `/setup-password` 设密；设密完成后本地 `pending_activation→accepted` |
| create + `none` + 无邮箱 | 商户审批通过（或免审批提交） | `CreateUser`（无 password、`skip_activation=false`、email 为空、**不得发送/尝试发送邮件**）→ IAM `pending` 用户 + 本地保存 `iam_user_id`；写 X 的组织昵称初值；`staff_invites.pending_activation`（待扫码绑定） |
| create + `none` + 无邮箱（绑定码） | 管理端点击生成 | 新增管理员授权端点：为目标账号 X 创建短 TTL 绑定 token 并生成小程序码；校验 invite 状态与权限；现有 `wx-bind` 以该 token 目标 X 为 `user_id` |
| create + `none` + 无邮箱（扫码合并） | 用户扫码并确认 | weapp Bind 页 → `POST /wechat-bind/confirm` → IAM `wx-bind` 返回 `needs_merge` + `merge_ticket`（已有存活账户 Y）→ `POST /wechat-bind/merge` → IAM `wx-merge-confirm`（`allowPendingFrom=true`，`migratePassword=false`）→ X obsolete、Y 承接组织关系；本地 `syncMergedAccountLocal` 迁移 staff 行并转移组织昵称（#3300）→ 邀请 `accepted` |
| create + `none` + 邮箱（设密完成） | 用户提交 `/setup-password` | IAM 设密成功；tuneloop 以设密完成事件/查询或回调落 `accepted`（现有 `user.activated` 早于设密提交，需修正/补充判据） |
| create + `auto`/`manual` | 商户审批通过（或免审批提交） | `CreateUser`（password、`skip_activation=true`、`force_password_change` 可选）→ 绑定组织/角色；写组织昵称初值；`completed` |
| invite | 用户接受 | 不建号；`BindUserToOrganization` + `site_members` + 角色模板；角色模板必须用服务身份（不依赖受邀人 token，见 #3066） |
| 1a 合并（含无邮箱扫码） | 用户扫码/绑定微信 | 走现有 X→Y 合并（#522/#2445/#2567/#3297）；X 废止；组织昵称转 Y（#3300）；若 Y 缺少登录凭据则进入现有设置登录账号页（#2446）；不改变 invite 终态语义 |

- 申请/审批阶段**不得**提前创建 IAM 用户（`invite` 模式在用户接受后仅绑定）；
- IAM 建号成功但本地失败 → 补偿/孤儿记录；本地成功但 IAM 失败 → 不留半成品；
- **现有能力/缺口（实现前需补齐/确认）**：
  1. `CreateUser` 非 `skip_activation` 路径当前会无条件创建确认会话并发送确认邮件；无邮箱 pending 建号必须支持不发送邮件（不得向空邮箱投递），且返回可用于后续绑定/合并的用户 id；
  2. 现有 `POST /api/users/me/wechat-bind` 只能为当前登录用户生成绑定码；需新增**管理员为目标账号 X 生成绑定码**端点与权限校验；
  3. IAM `wx-merge-confirm` 扫码路径已支持 `allowPendingFrom=true`（X 可为 `active/init/pending`）且不迁移 X 密码——**现有能力可复用**（验收需覆盖 X 为 pending 的合并）；
  4. 组织昵称数据模型/写入/合并转移由 #3297 子任务（#3299 已提供 `tenant_user_profiles` + 解析器，#3300 负责建员工写初值/合并转移/停止改 `users.name`/IAM 账户名）承接；#3300 未落地前不得声称组织昵称行为已验收；
  5. `user.activated` 回调当前在邮件 `/confirm` 确认时即触发、早于 `/setup-password` 提交；需能观测「密码已设置完成」，避免列表提前标为已激活/已登录（仅影响有邮箱路径）；
  6. **扫码微信未绑定任何存活个人账户（无 Y）**：现有 `wx-bind` 会直接绑定到 X，不触发合并；目标口径要求 X 不成为最终账号，需决定处理方式（见 §9）。

## 7. 场景 1a：新建员工 + 已有个人顾客账户

1. 网点管理员按 `not_found` 建申请（实际用户已有个人账户，只是未命中该手机号/邮箱）；
2. 审批通过 → IAM 建新员工账户 X（按密码模式：`none`+邮箱待激活；`none`+无邮箱为待扫码合并的临时账号；`auto/manual` 直接激活）；同时写入 X 的组织昵称初值=管理员指定姓名；
3. 用户以 X 登录后绑定微信，或在 `none`+无邮箱时直接用已有个人账户 Y 的微信扫管理员生成的绑定二维码；
4. 该微信已绑个人账户 Y → 提示合并（确认页展示目标组织/原员工/原员工账户将废止）；确认后：
   - X 废止（`obsolete`），组织关系/角色与 staff 行转入 Y；
   - X 指定的姓名成为 **Y 在本商户的组织昵称**（不覆盖 Y 个人姓名/昵称）；工作场合按 #3299 解析器展示该组织昵称；
   - Y 若尚无登录凭据则按 #2446 进入设置登录账号页；Y 已有密码则直接完成；
5. 不需要“接受邀请”；合并完成后用 Y 登录/切换员工身份；网点管理员原告知的 X 账号作废（如曾告知）。

依赖：#522（角色升级）、#2992（合并后设置登录账号不能写错账户）、#3297/#3299/#3300（组织昵称模型/转移）、#2445/#2567（扫码合并）。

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
| 扫码后用户取消合并/关闭页面/合并失败 | 邀请保持 `pending_activation`（待扫码绑定）；X 不激活、不可登录、不要求设密码；管理端可重新生成二维码/用户重新扫码 |
| 扫码微信已绑定其他存活账户 Y | 走既有 `needs_merge` 二次确认（X→Y 合并）；拒绝/取消不改绑定；不得静默多绑定 |
| 扫码微信未绑定任何存活账户（无 Y） | 不得把 X 当作最终登录账号（当前 `wx-bind` 会直接绑定 X 属于待补边界，见 §9）；需显式提示/阻断或按确认后的方案处理，不得静默成功 |
| 合并后组织昵称转移失败 | 整笔合并/本地同步失败显式返回（`local_sync=false` + warning / 回调重试），不得静默丢姓名；最终以 #3300 幂等实现为准 |
| 合并后 Y 无登录凭据 | 走既有 #2446 设置登录账号页；不得把 X 密码迁给 Y（扫码合并 `migratePassword=false`） |
| pending 用户长期不激活/未合并 | `pending_activation` 超时 → `expired`；清理/重发二维码；IAM 孤儿面板兜底 |
| 邀请接受时角色模板 403 | 依赖 #3066 / beaconiam#526；失败不得半写入 |
| 重复申请 | 同网点 + 同标识 + 活跃状态 → `40900` |
| 已在本网点 | 提示已是成员，不重复绑定 |
| `name` 缺失/被丢弃 | create 表单姓名必填；后端 `apply` 持久化并在列表展示；缺失返回 `40002`，不得静默写空导致对象列 `-` |

## 9. 待决

1. 邀请邮件/设密链接的落地页与品牌：有邮箱默认使用 IAM `/setup-password`；无邮箱扫码路径**不设 X 密码**，合并到 Y 后若 Y 无凭据走既有 #2446 设置登录账号页。
2. `member:add` 的授予粒度：按网点管理员个人授予，还是按商户给 `site_admin` 角色模板统一授予？默认按商户模板授予（可撤销，审计留痕）。
3. **扫码微信未绑定任何存活个人账户（无 Y）的边界**：现有 `wx-bind` 无 Y 时会直接绑定 openid 到 X，不触发合并，与「X 必废止」目标冲突。待确认方案：引导先登录/注册顾客账户 Y 再扫码合并，或扫码时自动建立顾客账户 Y 再将 X 合并入 Y；在确认前不得静默回退为 X 直接登录。
4. 管理端生成绑定二维码的权限范围与入口：默认商户管理员 + 提交该申请的网点管理员（仅本网点），入口位于申请人可见的申请状态/邀请管理行操作；二维码 TTL 建议沿用 5 分钟、可重新生成。
5. 组织昵称依赖：#3300 需覆盖 v2 create 建号路径（写组织昵称初值=create.name）与扫码/登录合并路径转移；若暂未落地，须显式列为依赖而非用旧 `users.name` 镜像替代。

> 一人多商户、默认需审批、`member:add` 可免审批已由 Owner 2026-12-06 拍板，不再作为未决项。邮箱选填、`password_mode=none`、无邮箱二维码绑定、扫码走既有合并 X→Y 且姓名保留为组织昵称已由 Owner 2026-12-14 提出/澄清，作为本文件目标口径。

## 10. 迁移清单（文档）

| 文件 | 动作 | 状态 |
|---|---|---|
| `docs/cases/member-invitation-v2.md`（本文件） | 邮箱选填、`password_mode=none`、`pending_activation` 子态、无邮箱二维码→既有合并 X→Y、姓名→组织昵称、IAM/子任务依赖 | ✅ 2026-12-14 已修订（#3493/#3496） |
| `docs/cases/organization.md` O-02/O-06 | v2 口径提示 + 指针；O-06「必填邮箱+手机」改为邮箱选填；无邮箱扫码走合并 + 组织昵称 | ✅ 2026-12-14 已同步 |
| `docs/cases/user-management.md` P-07/P-08 | 同上 | ✅ 2026-12-14 已同步 |
| `docs/ops/account-lifecycle.md` 邀请章节 | create 分支按 `password_mode`/邮箱列表化；补充无邮箱扫码合并、组织昵称与依赖 | ✅ 2026-12-14 已同步 |
| `docs/cases/cases.md` §#2448 场景 | 邮箱选填、`password_mode=none`、扫码走合并 + 组织昵称 | ✅ 2026-12-14 已同步 |
| `docs/spec/ui/ui.md` §3.28/§3.30/§3.31/扫码绑定 | 邮箱选填、密码模式三值、状态子态、网点管理员申请记录与绑定二维码入口、姓名/组织昵称展示 | ✅ 2026-12-14 已同步 |
| `docs/spec/api/api.md` 邀请端点/扫码绑定 | lookup、apply、approve/resend、bind-qr、既有 confirm→needs_merge→merge 扩展、状态机、组织昵称转移引用 | ✅ 2026-12-14 已同步 |
| `docs/spec/database/database.md` §2.3.1 | `staff_invites` 新列/状态/索引（`password_mode` 三值、`activation_channel`）；组织昵称表见 #3299 | ✅ 2026-12-14 已同步 |
| `docs/spec/permissions.md` | `member:add`（bit 31，见既有 PR #3130；实施计划另有 bit 冲突修订） | ✅ 既有 |
| `docs/spec/features.md` §5 组织管理 | 成员添加/邀请 v2 摘要 | ✅ 2026-12-14 已同步 |
| `docs/cases/account-select.md` | 1a：新建员工账号 + 已有顾客账户 → 合并；姓名→组织昵称 | ✅ 2026-12-14 已同步 |
| `docs/cases/transit.md` §4.1 | 中转网点 v2 提示（无商户审批） | ✅ 提示已加 |
| `docs/cases/registration-h5.md` | 顾客自注册 vs 员工建号边界 | ✅ 已加 |
| `docs/cases/h5-weapp-differences.md` | 新增 A24（成员添加/邀请，无差异） | ✅ 已加 |
| `docs/topics/iam/iam-notes.md` | 邀请建号时序（补充 `none` 分支、扫码合并与缺口） | ✅ 2026-12-14 已同步 |

> 代码落地（#3122）时需把 organization/user-management 的旧 P1/P2/P3 段落正式替换，而不是只保留提示；#3122 Accepted Plan 需按本文件修订后再执行（v2 初稿的 `email_invite` +「无邮箱强制密码模式」口径作废）。组织昵称落地依赖 #3297 子任务 #3300（#3299 已提供模型/解析器）。

## 11. 实施拆分建议（代码）

| 阶段 | 内容 | 依赖 |
|---|---|---|
| S1 | 后端：`members/lookup`、`apply` 扩展字段（含 name/email 选填/`password_mode=none|auto|manual`）、`staff_invites` 迁移（`invitee_name`/`request_payload`/`activation_channel` 等）、状态机 | — |
| S2 | 后端：approve 分派（create: `none`+email 邀请邮件；`none`+无邮箱免邮件建 pending X；`auto/manual` 直接激活；invite→`pending`）、`resend`（仅邮件路径）、`password_ciphertext` 加密；写 X 的组织昵称初值 | S1、S7 |
| S3 | 前端：`SiteMemberApplyModal` lookup + create/invite 双表单（邮箱选填、密码模式三选、无邮箱提示、姓名保留）、无照片 | S1 |
| S4 | 前端：邀请管理/网点管理员申请记录：`pending_activation` 子态展示、重发邀请邮件、生成绑定二维码 Modal（轮询状态直至合并完成/取消）、无法生成时的明确文案 | S2 |
| S5 | 权限：`member:add` 注册与授予/撤销 + 审计 | — |
| S6 | 测试：审批/免审批/邮箱选填/none 邮件/none 无邮箱扫码合并 X→Y（含 X=pending、取消合并、无 Y 阻断、组织昵称转移、Y 无凭据）/超时/竞态 | S2/S3/S7 |
| S7 | 依赖：组织昵称模型/解析 #3299（已合入，待验收）+ 建员工写初值/合并转移 #3300；跨仓 beaconiam：无邮箱 pending 建号不发送确认邮件；对齐 `user.activated` 时点（仅邮件路径） | — |
