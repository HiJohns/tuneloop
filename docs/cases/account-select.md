---
id: P-05
domain: auth
flow: 微信多账户登录分流（weapp）
steps:
  - seq: 1
    action: 触发登录分流（来源 A：个人中心「我的」）
    frontend:
      - platform: [weapp]
        page: /profile
        role: [guest]
        gate: "未登录"
        reach: "底部导航 → 我的 → wx.login → GET /auth/wx-accounts"
        controls: [我的入口]
        displays: []
        ops:
          - {type: api, method: GET, path: /auth/wx-accounts}
    api: {method: GET, path: /auth/wx-accounts, params: [code]}
  - seq: 2
    action: 来源 A 分流：0/1/N 账户（0 账户再查注册会话）
    frontend:
      - platform: [weapp]
        page: /profile
        role: [guest]
        gate: "wx-accounts 返回"
        reach: ""
        controls: []
        displays: []
        ops:
          - {type: navigate, target: /profile, gate: "accounts.length == 1 → wx-login-select 直接登录"}
          - {type: navigate, target: /account-select, gate: "accounts.length >= 2"}
          - {type: api, method: GET, path: /auth/registration-sessions/me, gate: "accounts.length == 0 → 查 pending 会话"}
    api:
      - {method: POST, path: /auth/wx-login-select, params: [code, user_id]}
      - {method: POST, path: /auth/wx-login, params: [code]}
      - {method: GET, path: /auth/registration-sessions/me, params: [code]}
  - seq: 3
    action: 触发登录分流（来源 B：购物车提交/立即租赁）
    frontend:
      - platform: [weapp]
        page: /checkout
        role: [guest]
        gate: "未登录且点击提交/立即租赁"
        reach: "Checkout 提交 / Detail 立即租赁 → wx.login → GET /auth/wx-accounts"
        controls: [提交订单按钮, 立即租赁按钮]
        displays: []
        ops:
          - {type: api, method: GET, path: /auth/wx-accounts}
    api: {method: GET, path: /auth/wx-accounts, params: [code]}
  - seq: 4
    action: 来源 B 分流：有顾客 vs 无顾客
    frontend:
      - platform: [weapp]
        page: /checkout
        role: [guest]
        gate: "wx-accounts 返回"
        reach: ""
        controls: [注册提示弹窗]
        displays: []
        ops:
          - {type: navigate, target: /checkout, gate: "有顾客账户 → wx-login-select 登录后回目标页"}
          - {type: navigate, target: "/profile-complete?mode=member", gate: "无顾客账户 → 弹「您尚未注册会员」→ 是"}
          - {type: navigate, target: /checkout, gate: "无顾客账户 → 弹窗选「否」→ 停留原页"}
    api: {method: POST, path: /auth/wx-login-select, params: [code, user_id]}
  - seq: 5
    action: 登录点选择页展示与登录（同组织多角色 = 一条登录点）
    frontend:
      - platform: [weapp]
        page: /account-select
        role: [guest]
        gate: ""
        reach: "来源 A N 账户 → 账户列表页"
        controls: [登录点登录按钮, 注册为会员链接]
        displays: [登录点 label（服务端唯一口径）, 角色徽标 role_badges, 当前登录点标识]
        ops:
          - {type: api, method: POST, path: /auth/wx-login-select, params: [code, user_id]}
          - {type: navigate, target: /profile-complete, gate: "点击「注册为会员」"}
    api: {method: POST, path: /auth/wx-login-select, params: [code, user_id]}
  - seq: 6
    action: 注册页填写信息 + 支付会员费（两阶段会话制）
    frontend:
      - platform: [weapp]
        page: /profile-complete
        role: [guest]
        gate: ""
        reach: "分流 0 账户 / 来源 B 注册提示 / 会员中心「注册为会员」/「继续完成注册」→ 注册页"
        controls: [昵称输入, 姓名输入, 手机号输入, 邮箱输入, 收货地址选择, 支付会员费按钮, 用户名密码登录链接]
        displays: [会员费金额]
        ops:
          - {type: api, method: POST, path: /auth/registration-sessions, params: [nickname, name, phone, email, exchange_token, address]}
          - {type: navigate, target: "/payment?type=membership&session_id=:id", gate: "会话创建成功 → 跳支付页"}
          - {type: navigate, target: /pages-weapp/login/index, gate: "点击「用户名密码登录」且非 mode=member"}
    api: {method: POST, path: /auth/registration-sessions, params: [nickname, name, phone, email, exchange_token, address]}
  - seq: 6b
    action: 会员费支付（优惠码 + 微信支付）
    frontend:
      - platform: [weapp]
        page: /payment
        role: [guest]
        gate: "type=membership&session_id 存在"
        reach: "注册页「支付会员费」→ 支付页"
        controls: [优惠码输入, 应用优惠码按钮, 发起支付按钮]
        displays: [会员费金额, 优惠后金额, 权益说明]
        ops:
          - {type: api, method: POST, path: /pay/prepay, params: [order_type, session_id, coupon_code, open_id]}
    api: {method: POST, path: /pay/prepay, params: [order_type, session_id, coupon_code, open_id]}
  - seq: 6c
    action: 支付完成自动登录（回调建户后）
    frontend:
      - platform: [weapp]
        page: /payment
        role: [guest]
        gate: "微信支付成功回调"
        reach: "支付成功 → 轮询会话状态 → 触发登录"
        controls: []
        displays: [注册处理中提示]
        ops:
          - {type: api, method: GET, path: /auth/registration-sessions/:id/status}
          - {type: api, method: GET, path: /auth/wx-accounts, gate: "会话 completed → 重新分流登录"}
          - {type: navigate, target: /profile, gate: "wx-accounts 1 账户 → wx-login-select 登录 → 会员中心"}
    api: {method: GET, path: /auth/registration-sessions/:id/status, params: []}
  - seq: 6e
    action: 注册完成回跳原页面（来源 B，#1690）
    frontend:
      - platform: [weapp]
        page: /payment
        role: [guest]
        gate: "来源 B（立即租赁/购物车支付）且存在 post_auth_redirect"
        reach: "支付完成登录后 → 读 session.post_auth_redirect（如 /checkout?id=xx，由入口在 redirectToLogin 前写入）→ 清除标记 → 回跳详情/结算页；无标记 → 默认会员中心"
        controls: []
        displays: []
        ops:
          - {type: navigate, target: "post_auth_redirect（详情/结算页）", gate: "有标记"}
    api: {}
  - seq: 6d
    action: 未支付完成重进 → 继续完成注册
    frontend:
      - platform: [weapp]
        page: /profile
        role: [guest]
        gate: "未登录且存在 pending 会话"
        reach: "会员中心未登录 → GET /auth/registration-sessions/me 查 pending 会话"
        controls: [继续完成注册按钮]
        displays: []
        ops:
          - {type: api, method: GET, path: /auth/registration-sessions/me}
          - {type: navigate, target: "/profile-complete?session_id=:id", gate: "点击「继续完成注册」→ 恢复表单"}
    api: {method: GET, path: /auth/registration-sessions/me, params: [code]}
  - seq: 7
    action: 会员中心切换登录点
    frontend:
      - platform: [weapp]
        page: /profile
        role: [staff, customer]
        gate: "已登录非游客且当前账号 loginPointCount > 1（GET /api/auth/login-contexts 返回 contexts.length > 1，#3805 与 H5 统一）；单登录点/游客/加载中/失败隐藏"
        reach: "会员中心 → 退出登录 + 切换登录点"
        controls: [退出登录, 切换登录点]
        displays: []
        ops:
          - {type: navigate, target: /account-select, gate: "点击「切换登录点」"}
    api: {}
  - seq: 8
    action: 购物车合并去重
    frontend:
      - platform: [weapp]
        page: /cart
        role: [customer]
        gate: "登录后"
        reach: "登录完成后回购物车 → 游客 cart 与 cart_${userId} 合并去重"
        controls: []
        displays: []
        ops: []
    api: {}
---

# P-05 微信多账户登录分流

## 前置条件
- weapp 端（微信小程序），beaconiam #483 多绑定已部署
- 依赖后端接口：`GET /auth/wx-accounts`、`POST /auth/wx-login-select`（tuneloop #1638）

## 登录分流规则（核心）

### 来源 A：个人中心「我的」
- **已登录** → 直接进会员中心（不重新查 openid）
- **未登录** → **进入页面时静默查询** `wx.login` → `GET /auth/wx-accounts`，**按钮文案按查询结果动态决定**（非固定「注册为会员」）：
  - **查询完成前默认显示「登录」**（不得闪烁误导文案）
  - 关联账户数 ≥ 1（当前微信用户已注册，只是未登录）→ 按钮「**登录**」→ 点击后 1 账户直接 wx-login-select / N 账户进账户列表页
  - 0 账户 + 有 pending 会话 → 按钮「**继续完成注册**」→ 注册页恢复表单
  - 0 账户 + 无 pending 会话 → 按钮「**注册为会员**」→ 注册页（显示用户名密码登录）
- 点击按钮 → 按上述分流执行（点击时重新 `wx.login` 拿新 code，进入页面时查询消耗的 code 不影响）

### 来源 B：购物车提交 / 立即租赁
- `wx.login` → `GET /auth/wx-accounts`
- 关联账户中**有顾客** → 直接登录该顾客 → 回到目标页
- 关联账户中**无顾客**（0 账户或只有员工）→ 弹「您尚未注册会员，要注册吗？」
  - 是 → 注册页 `?mode=member`（隐藏用户名密码登录）；**该标准注册/员工自助开顾客路径保留会员费**（#3499）；与员工邀请扫码入职的免会员费简化注册页（MI-01 §5.1）不是同一流程
  - 否 → 取消，停留原页

## 账户列表页（/account-select，登录点选择）

> **#2025/#2026 身份模型**：一人一记录 + 多组织上下文。列表不再展示「账户昵称（多个账户）」，而是**登录点**：一个组织关系 = 一个登录点（同组织多角色合并为角色徽标），或「顾客」。顶部 greeting「欢迎 {name}」。详见 `docs/topics/iam/iam-notes.md` 身份模型章节。

> **#3243 展示口径（D1–D6）**：与 PC 选择组织页对齐——label 同源（服务端唯一口径）、顺序确定（`rank` 0/1 + 三级全序）、当前登录点可辨识、徽标由服务端 `role_badges` 组合。

- **登录点模型**：同一组织的多重角色**恰一条**登录点（不得按角色拆成多条）；维修师由 `functional_roles` 承载，是同一登录点上的一个徽标（不是独立身份）
- 顾客登录点 → 标签「顾客」
- 组织登录点 → 渲染服务端 `contexts[].label`（基名 = IAM 覆盖 label → `org_name` → `site_name` → `merchant_name` → `#<org_id:8>`；同响应内重名才逐级升级，前端不自拼）
  - 冲突升级：`商户名 · 基名` → `商户名 · 网点名` → `基名 · #<org_id 前 6 位>` → `基名 · #<user_id 前 4 位>`（跨账户同一 `org_id` 靠 `user_id` 前缀区分）→ 仍重名按 `(user_id, account)` 升序追加 ` · #<序数>`（从 2 起）；**同一响应内非顾客 label 严格互不相同**
- **角色徽标（`role_badges`）**：`role ∪ functional_roles` 归一后按固定展示序「网点管理员 → 员工 → 维修师傅 → 商户管理员 → 商户员工」连接；`site_admin` 隐含 `site_member`；缺失字段回退 `identityRoleText`
- **排序（rank 0/1 + 三级全序）**：组织登录点在前、顾客恒最后；规范序 = `rank` 升序 → `label` 码点序 → `user_id`，页面按共享比较器渲染
  - 消歧的作用域是整次响应（多账户时合并全部 `contexts[]` 后统一消歧，再按账户回填），不得按账户各算一次
- **当前登录点**：命中本地 `login_context` 的行显示「当前登录点」徽标 + 按钮「当前」（不重复登录）；无记录不显示
- **切换入口**：个人中心「切换登录点」（#3805 两端统一：已登录非游客且当前账号 `loginPointCount > 1`——`GET /api/auth/login-contexts` 返回 `contexts.length > 1` 才显示；单登录点/游客/加载中/请求失败隐藏（fail-closed）；weapp 跳 `/pages-weapp/account-select/index`，H5 跳 `/account-select`）
- **「用户名密码登录」归属（#3805）**：登录点选择页只负责登录点选择，不内嵌用户名密码表单；用户名密码登录归登录页（weapp `pages-weapp/login/index`，登出后游客态 Profile 与注册页可达；H5 走 OAuth 登录流程）。登录页账密登录逻辑保持既有（成功写 `login_context`，清除旧 `login_contexts`、`wx_accounts_prefetched` 与 `wx_login_token`）
  - 账密登录成功后写 `login_context`，并清除旧 `login_contexts`、`wx_accounts_prefetched` 与 `wx_login_token`（旧账号上下文不跨账号残留）
  - 单上下文直登 / 购物车直登成功后补齐 `login_context` 与 `login_contexts`（当前上下文列表）并清除预取，与登录点选择页口径一致
  - **账密登录（#2080）**：identifier（用户名/邮箱/手机号；手机号登录由 IAM#496 提供）**大小写不敏感**（后端 `LOWER()` 匹配；手机号数字不受影响）；失败文案按类型区分——`40006`「用户名或密码错误」/`40007`「账号未激活，请联系管理员」/`40008`「服务已停用，请联系管理员」/`50001`「登录服务暂不可用，请稍后重试」（不再误用参数错误码 40001）
- 「注册为顾客」入口（无顾客上下文时显示）→ 当前 `goRegister` 跳标准注册页 `/pages-weapp/profile-complete/index`（两阶段注册，**需支付会员费**；员工身份不变）。后端另有 `POST /api/user/register-as-customer`（本人给既有账号追加 `customer` 角色）但前端暂无调用（#3499 记录偏差）。
- **会员费边界（#3499）**：员工**邀请扫码入职**的邀请专用简化注册页**不收会员费**、不显示证件/实名（见 MI-01 §5.1）；**员工自助开顾客账户**（本页「注册为顾客」及来源 B 的「您尚未注册会员，要注册吗？」→ 标准 `profile-complete` 两阶段注册）**保留支付会员费**与标准注册要求。两者不得混用。
- 点击上下文 → `POST /auth/wx-login-select { code, context }`（组织上下文按其 relation、**顾客上下文按 `customer` 角色专用签发**；顾客上下文 tid 保持空，D1）→ 登录 → 回目标页
- **账密多上下文选择（#3565 / #3805，P-05）**：用户名密码登录（weapp 登录页 `pages-weapp/login/index`；本页不内嵌账密面板）返回 `needs_context_selection` 时不写 token，将 `{exchange_token,user_id,contexts}` 存 `session.pwd_login_pending` 并进入本页 pending 步骤（独立页面；不调用 `wx.login`/`wx-accounts`）→ 渲染全部登录点（组织在前、顾客最后）→ 点击项 `POST /auth/login-select {exchange_token, context}` → 成功写 token/refresh（set-or-clear）、`login_context={type,context}`、`login_contexts`（pending 全量），清 `pwd_login_pending`/`wx_accounts_prefetched`/`wx_login_token`；`40110` 提示「登录凭证已过期，请重新登录」并清 pending。
- **已登录切换模式（#3565 / #3805）**：有当前 token 且无 pending 时，本页**只**调用 `GET /auth/login-contexts` 渲染「当前账号登录点」（不调用 `wx-accounts`、不渲染「当前微信绑定账号」分区/跨账号提示/用户名密码面板）；点击当前账号项 → `POST /auth/login-select {context}`（bearer）；未登录微信登录流程的 `POST /auth/wx-login-select` 与 pending 选择保持既有逻辑。
- **账密标识（#3565）**：用户名 / 邮箱 / 11 位手机号等价登录（邮箱/用户名大小写不敏感；手机号支持 `+86`/`86`）；6 位 `456789` 不是合法手机号，按未知用户名返回 `40006`。
- **错误态与跨账号提示（#3601 / #3805）**：已登录当前账号 `GET /auth/login-contexts` 失败/非 200/响应缺 `contexts` → 显示「无法加载当前账号登录点，请重试」+「重试」，**不回落**渲染微信绑定账号列表、不调用 `wx-accounts`，重试成功恢复；`?mode=pwd-select` 且 `pwd_login_pending` 缺失/损坏 → 显示「登录选择已失效，请返回重新登录」+「返回登录」（跳 `/pages-weapp/login/index`），清理坏 pending、不调用 `wx-accounts`；`#3805` 起已登录切换页不再渲染「当前微信绑定账号」分区与跨账号提示（跨账号登录走退出登录后的登录页流程）；`member` 零权限影子组织关系不是登录点（`linwx1978@163.com` 正确为 3 组织 + 顾客 = 4 个登录点）。
- **登录页 pending 校验与残留清理（#3601）**：`needs_context_selection` 响应不完整（空 `exchange_token` 或空 `contexts`）不写 `pwd_login_pending`、不跳转并 toast；合法 selection 清理 `wx_accounts_prefetched`/`wx_login_token` 后写 pending；直接 `access_token` 登录清理旧 `login_contexts`/`wx_accounts_prefetched`/`wx_login_token`。
- **跨账号归属与徽标隔离（#3601 / #3805）**：已登录切换页主标题固定「选择登录点」、副标题「当前账号有 N 个登录点」；`login_context` 写入附带 `user_id`，当前登录点徽标按 `user_id` 隔离（pending 行不显示「当前登录点」且保持可点击）；已登录页面无微信绑定分区（#3805）。
- **H5 登录点选择页（#3792 / #3805）**：H5 `/account-select`（`frontend-mobile/src/pages/AccountSelect.jsx` + `pages/account-select/index.tsx` 薄壳）只展示当前账号登录点：调用既有 `GET /api/auth/login-contexts`（Bearer），复用共享纯函数 `buildLoginPoints` / `sortLoginPoints` / `currentLoginPointKey` / `isCurrentLoginPoint` 渲染服务端 `label` / `role_badges` / `rank`（组织在前、顾客最后），当前项显示「当前登录点」徽标；点击非当前项调用既有 `POST /api/auth/login-select {context}`（Bearer），成功写新 token / refresh（set-or-clear）/ `login_context`（带 `user_id`）/ `login_contexts` / 权限缓存并 `resetSiteRolesCache()`、`eventBus.emit('loginSuccess')`、`navigate('/profile', { replace: true })`；无 token/游客显示「请先登录」不请求；失败显示「无法加载当前账号登录点，请重试」+「重试」不回落；无微信绑定分区、用户名密码登录、注册为顾客入口（A37）。#3805 起 H5 与 weapp 个人中心入口条件统一为当前账号 `loginPointCount > 1`，已登录 `/account-select` 两端职责一致（仅当前账号登录点）。
- 同一微信号的历史多条绑定（存量多户，兼容期）→ 双形态兼容展示，待 #2029 合并

## 注册页改造（两阶段会话制，weapp）
- 去掉「用户名」输入框（#1638 后端：username 由 phone 派生）
- 昵称 = 微信昵称（可编辑）：weapp 注册页（ProfileComplete，weapp 独占）用 `type="nickname"` 让微信键盘带出昵称快捷填充；H5 薄壳共享页禁用（#1589 教训：H5 下锁死输入）
- 底部「用户名密码登录」→ 登录页 `/pages-weapp/login/index`（#3805；不再跳账户列表页）
- `?mode=member`（员工弹窗进入）→ 隐藏「用户名密码登录」
- 提交按钮文案：「**支付会员费**」（非「注册」）

### 两阶段注册流程（#1663）
1. **第一阶段**（注册页）：填写表单 → 点击「支付会员费」→ `POST /auth/registration-sessions`（表单 + exchange_token）→ 后端创建会话（status=pending，金额=会员费基准价）→ 返回 `session_id` + `amount`
2. session_id 存本地 `pending_registration_session`
3. **第二阶段**（支付页）：`?type=membership&session_id=:id&amount=:amount` → 输入优惠码 → `POST /pay/prepay { order_type: membership, session_id, coupon_code }` → 后端计算金额 → 微信支付
4. **支付回调建户**（服务端权威）：微信支付成功回调 → 查会话 → 标记 paid → **服务端完成注册**（CreateUser + WxBind/绑定 openid + 本地同步 + 赠点）→ 标记 completed
5. **自动登录**：前端轮询 `GET /auth/registration-sessions/:id/status` → completed → 清除本地 session → 触发 wx-accounts 分流 → 1 账户 → wx-login-select 登录 → 会员中心

### 优惠码（#1719 通用化）

> **金额表示法（#1728）**：API/存储一律分（int64，1 元 = 100 分）；前端显示 ÷100。
- **所有支付页**（membership/rent/repair/renewal/damage）均可输入优惠码（非仅会员费支付页）
- 金额**后端计算**（前端只传 code，不可信）
- 默认优惠码（生产库）：`OREZ`（waive 全额免除 → ¥0，走 waive 记账留痕，直接完成）、`ENO`（percent 1%）
- 优惠码为长期功能（非测试临时码），可用 `active` 状态停用

### 会话恢复（继续完成注册）
- 支付未完成（pending），再次打开会员中心（未登录）：
  - `GET /auth/registration-sessions/me`（wx.login code → 后端兑换 openid 查会话）
  - 有 pending 会话 → 登录按钮「**继续完成注册**」→ 打开注册页恢复表单（form_data 预填）
  - 无会话 → 登录按钮「**注册为会员**」→ 注册页
- 会话按 openid 关联：换设备/清本地缓存也能找回

### 关键约束
- 支付完成前不创建任何账户（users 表无记录 → 无孤儿）
- 服务端支付回调为权威：建户只在回调内完成，客户端提交仅为查询/兜底
- 会话状态机幂等：pending → paid → completed；completed 只执行一次建户；回调可重复到达
- exchange_token 过期（#1648）：前端清除旧 token 重试走新 wx.login code

## 会话上下文防护（#2111）

> 背景：beaconiam 的 refresh token 不携带登录上下文（刷新时 `resolveUserOrg` 重建默认 org 上下文）→ 顾客会话刷新后可能静默变成员工上下文。前端防护（根因见 beaconiam#490）：

- **refresh_token set-or-clear**：所有登录路径（账密 / wx-login-select / OAuth 回调 / 静默）响应**缺失 refresh_token 时必须清除旧值**——杜绝陈旧/跨上下文 refresh token 被继续用于刷新
- **所选上下文记录**：登录成功后写 `login_context = {type:'customer'|'org', context:'<org_id>'}`；登出与会话失效清理时一并删除
- **刷新后漂移检测**：refresh 成功后比对 `login_context` 与新令牌 claims（`utils/sessionContext.js isContextDrift`）——顾客期望无 `oid` 且 `role=USER`；组织期望 `oid` 一致。**漂移即清会话并提示「身份已变化，请重新登录」**（不静默换 UI）

## 会员中心（Profile）
- #3805 起两端统一：「退出登录」对所有已登录非游客常显（其他账号登录走退出登录后的登录流程）；「切换登录点」→ 登录点选择页（组织上下文 / 顾客）仅在当前账号 `GET /api/auth/login-contexts` 返回 `contexts.length > 1`（`loginPointCount > 1`）时显示；单登录点/游客/加载中/请求失败隐藏
- 登录点选择页只负责登录点选择，不内嵌用户名密码表单（用户名密码登录归登录页 `pages-weapp/login/index`，游客态 Profile / 注册页可达）#3805
- **未登录（guest）** → 登录按钮三态：
  - 有 pending 注册会话 → 「**继续完成注册**」→ 注册页恢复表单
  - 无会话且微信未注册 → 「**注册为会员**」→ 注册页
  - （微信已注册 → 走 wx-login 正常登录，见登录分流规则）

## 购物车合并（方案 b：前端去重合并）
- 登录后，游客购物车（`cart`）与账户购物车（`cart_${userId}`）合并**去重**（按 instrument_id + 租期）
- 合并后清空游客 cart，写入账户 cart

## 验收
- 我的：0/1/N 账户分叉正确
- 购物车提交/立即租赁：有顾客直接登录回目标页；无顾客弹注册提示
- 登录点选择页：一条登录点 = 一个组织关系或「顾客」（同组织多角色合并为角色徽标）；主文本 = 服务端 `label`（基名 = IAM 组织名，冲突才加商户前缀），排序 `rank` 0/1 → label → user_id（顾客恒最后），当前登录点有徽标，欢迎语「欢迎 {name}」
- 注册页：无用户名、昵称可编辑、mode=member 隐藏用户名密码登录、提交按钮「支付会员费」
- **身份模型（#2025/#2027 B1）**：注册即授予 **`customer` 顾客角色**（零权限，附着顶层组织 member 关系；一人一记录）；手机号已注册的添加成员按 D2 **管理员信任制直接复用**（无 SMS 验证）；被标记删除用户再登录按 D3 重新激活原户；解绑按 D4/#2020 删除 `wx_user_bindings` 行
- 两阶段注册：会话创建 → 支付 → 回调建户 → 自动登录
- 优惠码：OREZ→¥0 直接完成（留痕）、ENO→¥0.99，金额后端计算
- 会话恢复：未支付重进 → 「继续完成注册」恢复表单；未注册无缓存 → 「注册为会员」
- 会员中心：#3805 两端统一「退出登录」对已登录非游客常显；仅当前账号多登录点（`GET /api/auth/login-contexts` 返回 `contexts.length > 1`）显示切换登录点；单登录点/游客隐藏；登录点选择页不内嵌用户名密码表单（用户名密码登录归登录页）；未登录三态按钮
- **H5 登录点选择页（#3792）**：多登录点账号在 H5 个人中心显示「切换登录点」（单登录点/游客隐藏）并可进入 `/account-select` 切换当前账号登录点；切换后 token/refresh/login_context/login_contexts/权限/角色刷新并按新上下文回 Profile 渲染
- 支付完成前无孤儿用户（users 表无记录）
- 购物车合并去重
- eslint 0 no-undef + H5/weapp build 通过
- checklist-verify.py --behavioral 通过（本 cases 的 navigate/gate 条目兜底）
- 注册 exchange_token 过期后重试走新 code（无死循环）

---

*Last updated: 2026-08-13*

---

## 登录预取与点击兜底（#2118）

> 症状：退出登录后点「登录」约 1 分钟才进入账户选择页。

- **根因**：`AccountSelect` 挂载时**二次 `wx.login`**（`resolveLogin` 已做过一次）——退出后紧接的第二次 wx.login 被微信端节流，页面停在 loading（该窗口内无服务端请求）。
- **修复**：
  1. **预取**：`resolveLogin` 拿到 `wx-accounts` 结果后写入 `session('wx_accounts_prefetched')`（含 `accounts/exchange_token/ts`，TTL 2 分钟）；`AccountSelect` 挂载**优先消费预取**直接渲染，命中即**无二次 wx.login**；缺失/过期才回退自取。预取键在退出登录/会话失效/上下文漂移时清除。
  2. **点击兜底**：`handleGuestLogin` 点击即 `showLoading('登录中...')`，**总超时 12s**（Promise.race）→「登录超时，请重试」；`loginBusy` 期间按钮置灰。
  3. **诊断**：`resolveLogin` 记录阶段耗时（`wx.login`/`wx-accounts`）到 `session('login_diag')`（滚动保留 8 条），供真机排障。

---

## 微信绑定冲突 → 账户合并（2026-10-16 裁定；权威定义见 `organization.md` O-06）

- 用户名/密码登录后绑定微信时，若该微信**已绑定另一账户 Y**：
  - **拒绝** → 放弃绑定（当前账户不变）
  - **同意** → 合并：当前账户 X 的**组织绑定改挂到 Y** + X 标记 **`obsolete`** + **密码随迁** + **自动登出**；重新登录后可见「**切换登录点**」（＝现有登录点切换，`login_contexts`）
- **扫码绑定二维码（#2445 / #2567，Bind 页）**：管理员预建账户 C 的绑定二维码发给顾客 A 扫描 → BIND 页提示「将绑定到 {组织}（原员工 {C}），原员工账户将**废止**」→ A 确认后：
  - **C 置 `obsolete`（废止）**：保留可追溯、不可登录、不再出现在成员列表；
  - **A 绑定到组织**，成员列表显示 **A**；`users.role/tenant_id/org_id` 经 `reconcileUserCache` 镜像；
  - **密码**：A 尚无密码 → 合并确认后提示「设置登录密码 + 确认密码」；A 已有密码 → 跳过（**不迁移 C 的密码**）；
  - 本地 `staff_invites(pending)`→`rejected(reason=account_merged)`、`confirmation_sessions(waiting)`→`cancelled`；IAM 队列归运维侧；
  - 写审计 `ACCOUNT_MERGE`（from/to `iam_sub`、组织、来源 `qr_bind`）。
- 与本文档既有「一微信多账户**分流/切换**」的关系：**新模型收敛为「一微信一账户」**，冲突走**合并**而非并存；存量"一 openid 多账户"需迁移/清理（生产当前为 0）

### 扫码绑定的合并语义（#2567，Owner + Ken 2026-11-26 裁定）

> 措辞统一为「**废止**」——不出现「删除员工账号」；X 的 `users` 行保留可追溯。

| 环节 | 语义 |
|---|---|
| 触发 | 顾客账户 A（个人微信/手机注册）扫码拿到组织 B 的员工账户 C 的绑定二维码 |
| 确认页 | 展示「将绑定到 **{组织名}**（原员工：**{C 姓名}**），原员工账户将被**废止**」→ **二次确认**（`dialog.confirm`）后才执行合并 |
| C（被吸收方） | `status=obsolete`；不再出现在成员列表/人员管理；本地待办关闭（`staff_invites`→`rejected(account_merged)`、`confirmation_sessions`→`cancelled`）；IAM 用户保留，仅组织关系停用 |
| A（保留方） | 继承 `merchant_members` / `site_members` / `technician_profiles`；`users.role/tenant_id/org_id` 经 `reconcileUserCache` 镜像为组织身份（→ 人员管理可见） |
| 组织昵称（#3297/#3299/#3300） | C（管理员创建时指定姓名）作为本商户**组织昵称**保留：建号（`POST /api/users`）同事务写 `tenant_user_profiles` 初值；合并时按 `Migrated > 0` 把 C 的组织昵称（缺失回退 C 的 `users.name`）upsert 到 A 在本商户的 `tenant_user_profiles.nickname`；A 的个人姓名/个人昵称不变；工作场景按 #3299 解析器展示组织昵称；审计 `details.org_nickname_transfer` = `migrated`/`none` |
| 密码步骤 | 合并成功后，**A 无登录密码** → 进入「设置登录密码 + 确认密码」（`/pages-weapp/credentials`，复用 #2446 表单）；**A 已有密码** → 直接成功页 |
| 审计 | `audit_logs` 写 `ACCOUNT_MERGE`（from/to `iam_sub`、组织、来源 `qr_bind`），事务内写入失败即回滚 |

- 合并完成后重新登录 → 登录点选择页 → 个人中心「切换登录点」进入员工身份。

### 1a：新建员工账号 + 已有个人顾客账户（v2 #3122）

> 场景：网点管理员按“未注册”新建员工账号 X（`password_mode=auto/manual` 初始密码、`none`+邮箱邀请邮件、或 `none`+无邮箱绑定二维码），但用户实际上已有个人顾客账户 Y。

1. 网点管理员提交 create 申请 → 商户管理员批准 → IAM 建 X（`password_mode=none` 时为 `pending_activation`：有邮箱发邀请邮件；无邮箱生成绑定二维码；`auto`/`manual` 直接 `completed`）；
2. `password_mode=none`+无邮箱：用户**直接用已有个人账户 Y 的微信扫码**，不走「先登录 X 再绑微信」；扫码后走既有合并确认（needs_merge）→ X 废止、Y 保留并承接组织关系；
3. 有邮箱/有初始密码路径：网点管理员线下告知 X 的账号 → 用户用 X 登录 PC/小程序 → 个人中心绑定微信 → 若该微信已绑定 Y → 合并确认「X 的组织身份转入 Y，X 废止」；
4. 合并后 **Y 保留**并继承组织关系；X `obsolete`；X 指定的姓名保留为 Y 在本商户的组织昵称（不覆盖 Y 个人姓名/昵称）；不需要“接受邀请”；
5. 用户以 Y 登录/切换员工身份；网点管理员原告知的 X 账号作废；Y 无登录凭据则按 #2446 设置登录账号。

- 依赖：#522（角色升级）、#2992（合并后设置登录账号不得写错账户）、#3297/#3299/#3300（组织昵称模型与合并转移）、#2445/#2567（扫码合并）。
- 负例：合并后仍以 X 登录、或 Y 未获得组织关系、或 Y 个人姓名/昵称被 X 指定名覆盖、或组织昵称未保留、或密码被写到第三账户 → FAIL。

---

## 协议勾选显性阅读同意流（#2244 / #3864）

- 入口：**仅首次建立账号/服务关系的页面**：H5 注册页 / weapp 补全页（`ProfileComplete`）的勾选框（共用 `AgreementCheckbox`）
- **登录页不适用（#3864）**：weapp 登录页（`pages-weapp/login`，微信一键登录 + 用户名密码登录）不再渲染协议勾选框、不再做未勾选阻断，也不进入 15 秒同意流；登录成功不依赖协议同意状态
- 勾选框默认**未选中**；未选中时点击 → 合并阅读页同意流（`?key=related_agreements&consent=1`）
- 合并页依次展示：**租用服务协议、乐器损耗与赔偿标准、个人信息保护政策**（三份正文，分割线分隔）
- 同意流：打开即 **15 秒倒计时**（`同意(15)` → `同意(1)`，归零后显示「同意」），结束前「同意」不可点；「不同意」随时可点
- 「同意」→ 返回来源页并**选中**；「不同意」→ 返回并保持**未选中**；已选中时点击 → 直接取消
