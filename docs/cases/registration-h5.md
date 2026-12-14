---
id: P-03
domain: auth
flow: H5 用户注册
steps:
  - seq: 1
    action: 从 IAM 登录页跳转到注册页
    frontend:
      - platform: [h5]
        page: /register
        role: [guest]
        gate: ""
        reach: "IAM 登录页 → 「没有账号？注册」链接 → H5 注册页"
        controls: []
        displays: []
        ops: []
    api: {}
  - seq: 2
    action: 填写注册信息
    frontend:
      - platform: [h5]
        page: /register
        role: [guest]
        gate: ""
        reach: "/register 页面直接访问"
        controls: [姓名输入, 手机号输入, 邮箱输入, 密码输入, 头像上传, 昵称输入, 收货地址省市区选择, 身份证正反面上传]
        displays: []
        ops: []
    api: {}
  - seq: 3
    action: 提交注册
    frontend:
      - platform: [h5]
        page: /register
        role: [guest]
        gate: ""
        reach: ""
        controls: [注册按钮]
        displays: [提交中状态]
        ops:
          - {type: api, method: POST, path: /auth/register}
    api: {method: POST, path: /auth/register, params: [nickname, name, phone, email, password, ref]}
  - seq: 4
    action: 注册成功后跳转会员费支付
    frontend:
      - platform: [h5]
        page: /payment
        role: [customer]
        gate: "注册成功，token 已存储"
        reach: "注册成功 → redirect 到会员费支付"
        controls: [支付按钮]
        displays: [金额, 会员权益说明]
        ops:
          - {type: api, method: POST, path: /pay/calculate}
    api: {method: POST, path: /pay/calculate, params: [type, id]}
  - seq: 5
    action: 已有账号时从注册页跳回登录
    frontend:
      - platform: [h5]
        page: /register
        role: [guest]
        gate: ""
        reach: "注册页 → 「已有账号？登录」→ IAM 登录页"
        controls: [登录链接]
        displays: []
        ops: []
    api: {}
  - seq: 6
    action: IAM 登录页增加注册入口
    frontend:
      - platform: [beaconiam]
        page: /oauth/authorize
        role: [guest]
        gate: ""
        reach: "IAM 登录页底部 → 「没有账号？注册」→ H5 注册页"
        controls: [注册链接]
        displays: []
        ops: []
    api: {}
---

# P-03 H5 用户注册

## 前置条件
- 用户访问 H5 页面（浏览器），未登录
- IAM namespace 已激活，OAuth app 已注册
- beaconiam 侧已配置 `registration_redirect_url` 指向 tuneloop H5 注册页

> **与员工建号的边界（v2 #3122；#3496/#3499）**：本页是**顾客自注册**（`POST /api/auth/register`），标准注册/员工自助开顾客账户仍按既有会员费规则（H5 注册后可跳会员费支付；weapp 标准 `profile-complete` 两阶段注册需支付会员费）。员工账号不走本页——由网点管理员在 PC「添加成员」提交 create 申请，商户管理员审批通过后调 IAM 建号（邮箱选填：`password_mode=none` 有邮箱发 **IAM 邀请邮件**，用户点链接在 IAM `/setup-password` 设密码；无邮箱不发邮件，生成绑定二维码：用户已有顾客账户微信扫码直接合并 X→Y；无绑定账户先进入**邀请专用简化注册页**（免会员费、不显示证件/实名）创建基础顾客 Y 再回 Bind 页合并 X→Y，X 废止、姓名保留为组织昵称），见 [`member-invitation-v2.md`](./member-invitation-v2.md)。同一手机号已注册为顾客时，员工侧走 invite 复用该账户，不新建。

## 流程
1. IAM 登录页底部显示「没有账号？注册」链接 → 跳转 `/register`
2. 用户填写注册信息（姓名、手机号必填；昵称 = 微信昵称可编辑，#1638 去用户名）→ 提交 `POST /api/auth/register`
3. 后端：IAM 建户（用户名由 phone 派生，无 username 输入路径）→ 微信绑定（H5 无 wx_code，此步跳过）→ 密码登录获取 JWT → 本地 users 表同步 → 注册赠点（99pt）+ 推荐奖励（如有 ref）
4. 前端存储 token → 重定向到会员费支付页（`/payment?type=membership`）
5. 会员费支付完成后 → 会员等级激活（`applySideEffects`）→ 进入首页

## 身份模型（#2025 / #2026）

- **注册即授予顾客身份（B1）**：建户成功后，向用户**根组织** `member` 关系的 `functional_roles` 追加 `customer`（零权限、幂等）；这是顾客身份的**唯一**标记，会员费/等级是叠加其上的产品状态
- **一人一记录**：手机号已注册时不再另建账户（详见 D2 管理员信任制 / 「添加成员复用」）；同一人可由任一既有入口（顾客/员工）复用同一 `users` 记录
- **顾客上下文 `tid` 空（D1）**：注册得到的顾客 JWT 不带 `tid`/`oid`，顾客端点走 `userOptionalAuth`（隔离体系零改动）
- **H5 注册保留直接建户**（`POST /api/auth/register`）现状；weapp 两阶段会话制见 P-05

## H5 vs weapp 注册差异

| 维度 | H5 注册 | weapp 注册 (ProfileComplete) |
|------|---------|------------------------------|
| 后端 API | `POST /api/auth/register`（同） | **两阶段会话制**：`POST /auth/registration-sessions`（写会话，不建户）→ 支付回调建户（#1663） |
| 身份来源 | 用户名+密码 | 微信 openid（wx_code / exchange_token） |
| 用户名 | 无输入框（phone 派生） | 无输入框（phone 派生，#1639 改造） |
| 注册时机 | 提交即建户返回 token | **支付会员费完成后才建户**（支付前无账户） |
| 提交按钮 | 注册 | **支付会员费** |
| 会员费 | 注册后跳支付页（可选） | 注册前强制支付（两阶段） |
| 优惠码 | 无 | OREZ（全额免）/ ENO（1%） |
| 注册赠点 | 99pt（同） | 99pt（回调建户时） |
| 推荐系统 | ✅（ref 参数） | ✅（ref 参数 + scene） |
| 头像上传 | ✅（自定义文件选择器） | ✅（微信原生选择器） |
| 身份证上传 | ✅（H5 文件选择器） | ❌（待补） |
| 收货地址 | ✅ 注册成功后独立 `POST /api/user/addresses`（失败弹窗提示，不阻断注册，#3313） | ✅ P-01 覆盖；#3313 起由支付回调建户事务内落 `user_addresses`（失败仅审计，不阻断建户） |

> **注意**：H5 注册保留 `PostRegister` 直接建户的现状（H5 无微信支付会员费强制流程）。两阶段会话制仅 weapp 端（见 `docs/cases/account-select.md` P-05）。

## 与 Onboarding 页面的关系

注册页完成后：
1. `POST /api/auth/register` 返回 token → 用户已登录
2. 注册页本身收集了 Onboarding 所需的全部字段（昵称、地址、身份证）→ Onboarding 对该用户无意义
3. **Onboarding 页面已废弃**：注册用户标记 `onboarding_completed = true`；OAuth 登录回调默认跳首页（不再跳 `/onboarding`）；前端 `/onboarding` 路由与 Onboarding.jsx 已移除（字段收集由注册页 + 编辑资料页承担）
4. 后端 `GET/PUT /user/onboarding` 端点保留（兼容存量数据，无前端调用方）

## IAM 侧改动（beaconiam）
- `AppRegistration` 或 `ActivateNamespace` 时写入 `registration_redirect_url` 字段
- IAM 登录页 (`/oauth/authorize`) 底部渲染此链接：「没有账号？注册」
- 点击后跳转到 `registration_redirect_url`（如 `https://web.cadenzayueqi.com/register`）
- 此改动在 beaconiam 仓库，关联 Issue: [beaconiam#482](https://github.com/HiJohns/beaconiam/issues/482)

## 验收
- Go test: `POST /api/auth/register` with password → 20000，DB 本地用户创建 + 赠点 transaction
- checklist-verify.py: P-03 controls/displays 与注册页 JSX 交叉验证
- 端到端: 注册 → 会员费支付 → 激活 → 首页看到会员等级

## 已知缺口
- 注册页无需微信登录按钮（H5 无 wx.login）
- 注册页无需区分「微信昵称」——昵称即为自由文本
- 密码字段需要二次确认（confirm password，避免 typos）

## 两阶段注册（weapp，#1663）

> 仅 weapp 端（微信小程序）采用两阶段会话制，H5 保留 PostRegister 直接建户。详见 `docs/cases/account-select.md` P-05。

**设计原则**：支付完成前不能使用账户；支付完成后无论何种情况留痕可追溯。

### 数据模型
- `registration_sessions`：会话表（openid / exchange_token / form_data JSONB / coupon_code / amount / status: pending→paid→completed / error / completed_at）
- `coupons`：优惠码表（code / type: waive|percent / value / active）

### 后端接口
| 接口 | 说明 |
|------|------|
| `POST /auth/registration-sessions` | 写注册会话（表单 + exchange_token）→ 返回 session_id + amount（不建户） |
| `GET /auth/registration-sessions/me` | 按 openid 查 pending 会话（「继续完成注册」恢复） |
| `GET /auth/registration-sessions/:id/status` | 查询会话状态（前端轮询） |
| `POST /pay/prepay`（membership 扩展） | 传 session_id + coupon_code → 后端计算金额 |

### 支付回调建户（服务端权威）
微信支付回调 → 查会话 → 标记 paid → 服务端完成注册（CreateUser + 绑定 openid + 本地同步 + 赠点 + 推荐奖励）→ 标记 completed。幂等：completed 只执行一次建户。

### 优惠码（#1719 通用化）

> **金额表示法（#1728）**：API/存储一律分（int64，1 元 = 100 分）；前端显示 ÷100。
- `OREZ`：waive 全额免除（¥0，直接完成注册，仍写 payment record 留痕）
- `ENO`：percent 1%
- 优惠码**所有支付类型通用**（membership/rent/repair/renewal/damage），金额后端计算，前端只传 code；为长期功能（非测试临时码）

---

*Last updated: 2026-08-14*

## 支付成功但微信绑定失败（#2308）

1. 用户提交注册并支付会员费成功（微信侧已扣款）。
2. 后端 `order_payment_records.status=paid`；`applySideEffects` 调 WxBind 返回 `invalid or expired exchange_token`。
3. 断言：支付记录不回滚为 pending；`side_effect_status=needs_rebind`；`registration_sessions.status=needs_rebind`。
4. 支付页轮询到 `needs_rebind`，展示「重新授权微信并完成注册」。
5. 用户点击 → `wx.login` 取新 code → `/auth/wx-accounts` 取新 exchange_token → `POST /auth/registration-sessions/:id/rebind`。
6. 断言：会话 `completed`、IAM 用户 active、本地用户 active；不产生第二笔支付、不重复建号。
7. 若用户不再点击，系统不自动无限重试 WxBind；记录保留 `needs_rebind` 供人工/后续登录恢复。

## 注册中断后继续（#2307）

1. 用户首次提交注册，IAM 预建 `status=init` 用户 + `registration_sessions(pending)`；未支付即离开。
2. 用户用同一手机号再次提交注册：`POST /auth/registration-sessions` 收到 IAM 409。
3. 后端按手机号查本地 init 用户 + 未完成 session，返回 `409 / code 40901 / data.resume_session_id`。
4. 前端复用该 `session_id` 直接进入支付页，不重复创建 IAM 用户/本地用户/session。
5. 断言：IAM 用户仍只有 1 个；session 仍只有 1 个；支付完成后正常激活。
6. 若超过 24h 且无任何支付记录，清理器 purge IAM + 删除本地缓存 + session=failed；有 paid/pending 支付记录时不得清理。

## rebind openid 不匹配（#2308 v3）

1. 用户支付成功但 WxBind 失败，session 进入 `needs_rebind`。
2. 用户 A 打开支付页点击重新授权；后端用新 `wx_code` 调 `wx-accounts` 解析 openid。
3. 若解析出的 openid 与 `registration_sessions.openid` 不一致：
   - 返回 403「微信身份与注册账户不一致」；
   - 不调用 WxBind、不更新 session、不完成注册。
4. 只有 openid 一致时才绑定并完成注册。
5. 仅提交 `exchange_token`（无 wx_code）→ 400，避免无法校验所有权的绑定。

## 40901 action 分流（#2307 v2）

1. 同手机号重试注册，后端返回 40901 + `data.action`。
2. `action=pay`（session pending、无 paid 记录）→ 进入支付页，复用 session。
3. `action=rebind`（session 有 paid 记录或 status=needs_rebind）→ 前端 `wx.login` → rebind(wx_code) → 登录新账户 → 核身页；**不得**再调用 prepay。
4. `action=restart`（status=failed 且无 paid）→ 清除本地 resume，提示重新提交。
5. 负向断言：rebind 分支不产生第二笔支付、不重复建号。
