## Accepted Plan (Rev 1)

Issue: #3565 — [Bug][weapp] 多组织员工用户名密码登录无法选择组织只落顾客身份；切换登录点仍只显示微信绑定顾客账号
Checks-Index: v1
Tags: bug, code:go, code:js, ui, scope:mobile, api-contract

> [Core Update Required] `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/account-select.md` / `docs/topics/iam/iam-notes.md`（及 beaconiam `docs/api.md`）当前只描述「微信上下文 + 账密直签」；本单新增账密多上下文选择、上下文查询与已登录上下文切换，需按 `## Core Update` 同步口径。
>
> 分析基线：`origin/develop` @ `5711ec142`（只读核对，未修改任何业务代码）。
>
> selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:M" --files "backend/handlers/auth.go,backend/services/iam.go,frontend-mobile/src/pages-weapp/login/Login.jsx,frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/account-select.md" --list`
> → `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:M` 记入 D12；`WARN:CHECK_CAP` 丢弃的模块未读取，按内联最小步骤执行：
> UI 控件可达性由 R6/R7/R8 的 jsdom `render(` + `fireEvent` + `screen` 承担；跨端导航核对由 R7/R8 承担；端点存在性由 R13 对新 api.md 小节执行 `scripts/api-endpoint-check.sh --check` 承担。
> 重命令（Go test/build、vitest / eslint / build:weapp）全部留给 `/work` 在 heavy worker 执行；本分析只用只读命令，未运行 build/test/lint，未创建 worktree。

## 现状核对（只读，`origin/develop` @ `5711ec142`）

| # | 事实 | 位置 |
|---|------|------|
| 1 | 账密登录 `PostLogin` 直接调用 `IAMLogin`，把 IAM token 原样返回；无 `needs_context_selection/contexts` 分支，也未校验空上下文 | `backend/handlers/auth.go:390-466`、`backend/services/iam.go:347-390`、`backend/main.go:187` |
| 2 | IAM `handlePasswordGrant` 用 `resolveUserOrg`：拿不到唯一非 member 关系时返回空 `userOrgContext`，仍签发 `oid/tid` 为空、`role=USER` 的 token | beaconiam `internal/auth/handler.go:341-373,972-1080`（只读核对 `origin/main`） |
| 3 | IAM 已有共享上下文派生 `BuildLoginContexts`/`DeriveLoginContexts`（非 member active relation + 持有 customer 角色时追加顾客上下文），但只被 wx/`HandleLogin` 使用 | beaconiam `internal/auth/login_contexts.go:1-190`、`internal/auth/wx_context.go:23-43` |
| 4 | IAM 已有 `POST` `/api/v1/auth/select-org`（JWT 认证，可按 `org_id` 或 `context:"customer"` 为当前用户签发所选上下文 token；顾客分支要求 client 为 `app_type=wechat` 的 `_wechat` app） | beaconiam `internal/auth/handler.go:1794-1915`、`cmd/api/main.go:264` |
| 5 | tuneloop `POST /api/auth/login`（`PostLogin`）是唯一账密入口（`/auth/register` 自动登录与注销二次确认也用 `IAMLogin`，但不消费 token 响应；`PostRegister` 消费 `AccessToken`） | `backend/handlers/auth.go:574,416`、`backend/handlers/user_account_cancel.go:142` |
| 6 | 小程序登录页 `handleIAMLogin` 只在 `result.data?.access_token` 存在时落 token，无选择上下文分支；账密面板 `handlePwdLogin` 同样只认 `access_token` | `frontend-mobile/src/pages-weapp/login/Login.jsx:65-95,158-162`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:172-210` |
| 7 | 登录点选择页 `AccountSelect` 始终以 `wx.login` + `GET /api/auth/wx-accounts` 装载列表，不读当前登录账号；账密登录手机号占位写「用户名 / 手机号 / 邮箱」 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:66-112,266-282` |
| 8 | 个人中心「切换登录点」入口对已登录非游客常显，点击固定进 account-select | `frontend-mobile/src/pages-weapp/Profile.jsx:360-362,449-456` |
| 9 | 展示契约（label 消歧/排序/`role_badges`/`rank`）已收口在 `wxIdentityEntry` + `finalizeWxIdentityResponse` + `wxIdentityContextsJSON`，可直接复用于账密上下文 | `backend/handlers/wx_identity_display.go:220-470`、`backend/handlers/auth.go:1118-1178` |
| 10 | IAM 登录标识已支持用户名/邮箱/11 位手机号（`ParseLoginIdentifier`，`#496`）；`456789` 既不是 11 位手机号也不是已知用户名，属无效标识而非契约缺口 | beaconiam `internal/auth/identifier.go:1-80` |
| 11 | 新端点在本计划中按「方法 + 路径分离」书写（沿用 #3168/#3428 先例，避免 plan-lint 在实现前因未注册路由误报）；实现后 R13 用 `api-endpoint-check.sh --check` 校验新 api.md 小节的 tuneloop 端点 | `docs/evidence/3428/plan.md:34,297` |
| 12 | 跨仓检查目录默认 `$HOME/beaconiam`（可用 `BEACONIAM_DIR` 覆盖）；本分析只读核对使用 `gh api`，不写该 checkout | 本计划 Input Truth |
| 13 | 既有 tuneloop 端点（注册表核对）：`POST /api/auth/login`、`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`、`GET /api/auth/callback` 均在 `backend/main.go` 注册 | `backend/main.go:184-193` |

## 变更设计（实现前锁定）

### Phase A — beaconiam（`HiJohns/beaconiam#583`，必须先于 Phase B 全绿）

1. **`beaconiam/internal/auth/handler.go`**
   - `handlePasswordGrant` 在密码校验/锁定/状态检查通过后改为消费共享上下文派生（与 wx 流程同源：`activeLoginRelations` → 非 `member` active relation 生成组织上下文；`service.IsCustomer` 为真时追加顾客上下文；排序沿用 `BuildLoginContexts`）：
     - 上下文数 `>1`：生成一次性 `exchange_token`（进程内 map + mutex，TTL 5 分钟，单次消费，惰性清理过期项，与 wx exchange token 同款），返回 HTTP 200 `{needs_context_selection:true, user_id, contexts:[...], exchange_token}`，**不返回 `access_token`/`refresh_token`**；
     - 上下文数 `==1`：顾客上下文用 `customerContext(req.ClientID)` 签发；组织上下文按 relation `fillOrgContext` + `role` + `functional_roles` + `injectTenantRole` 签发（复用现有签发/`saveRefreshContext` 路径）；
     - 上下文数 `==0`：保持既有 `resolveUserOrg` 回退（不改写历史空上下文行为）。
   - 新增 `HandlePasswordLoginSelect(c echo.Context)`（公开端点，路由见下）：
     - body `{exchange_token, context, client_id}`；消费一次性 token；过期/已用 → HTTP 400 `{error:"invalid or expired exchange_token"}`；
     - `context=="customer"`：校验 `service.IsCustomer`，签 `customerContext(req.ClientID)`（`tid/oid` 空、`role=USER`、`fn_roles` 含 `customer`）；
     - `context==<org_id>`：校验该用户 `user_org_relations` active 且 `role != "member"` 的关系，按 relation 签发组织上下文；非成员/无权 → 403 `not a member of this organization`；
     - 签发时写 `saveRefreshContext`（#490，刷新不换身份），响应 `{access_token, refresh_token, token_type, expires_in}`。
   - 新增 `HandleLoginContexts(c echo.Context)`（JWT 受保护，路由见下）：读取 `claims.Subject`，返回 `{user_id, contexts}`（`DeriveLoginContexts(db, userID, true)`，排除 `member` 关系，顾客按 `IsCustomer` 追加）。
2. **`beaconiam/cmd/api/main.go`**：注册公开路由 ``POST` `/api/v1/auth/password-login-select`` 与 JWT 组 ``GET` `/api/v1/auth/login-contexts``（`api` 组，`JWTAuth` 不要求 tid 非空，顾客 token 可用）。
3. **`beaconiam/internal/auth/handler_password_login_context_test.go`**（新增）：覆盖多组织+顾客 4 上下文登录返回选择、选择组织得 `oid/tid/role=STAFF/fn_roles`、选择顾客得空 `tid/oid + role=USER`、exchange_token 重用/过期 400、非成员/`member` 关系 403、单组织/纯顾客直接签发、11 位手机号标识登录、`login-contexts` 查询与匿名 401。
4. **`beaconiam/docs/api.md`**：同步 password grant 多上下文响应契约、`POST` `/api/v1/auth/password-login-select`、`GET` `/api/v1/auth/login-contexts`、登录标识（用户名/邮箱/11 位手机号）。

### Phase B — tuneloop

1. **`backend/services/iam.go`**
   - `TokenResponse` 增加兼容字段（`omitempty`）：`needs_context_selection`、`user_id`、`contexts []WxContext`、`exchange_token`；`IAMLogin` 200 时解码上述字段（不改非 200 错误语义）。
   - 新增 `PasswordLoginSelect(exchangeToken, context string) (*TokenResponse, error)` → IAM `POST` `/api/v1/auth/password-login-select`，携带 `client_id: s.clientID`。
   - 新增 `LoginContexts(bearerToken string) (*WxLoginContextsOutcome, error)` → IAM `GET` `/api/v1/auth/login-contexts`（带 `Authorization: Bearer`）。
   - 新增 `SelectOrgContext(bearerToken, context string) (*TokenResponse, error)` → IAM `POST` `/api/v1/auth/select-org`：组织上下文 body `{org_id}`；顾客上下文 body `{context:"customer", client_id: <IAM_NAMESPACE>+"_wechat"}`（`IAM_NAMESPACE` 为空时回退 `IAM_WECHAT_CLIENT_ID`）。
2. **`backend/handlers/auth.go` — `PostLogin`**
   - `tokenResp.NeedsContextSelection` 为真：不写 auth cookie、不返回 `access_token`；`authPasswordThrottle.recordSuccess(accountKey)`（凭据已验真）；返回 `{code:20000,data:{needs_context_selection:true,user_id,contexts:<enriched>,exchange_token}}`。
   - 单上下文/单组织维持既有 token 响应与 cookie。
   - `PostRegister`：若 `IAMLogin` 返回 `NeedsContextSelection`（防御性，正常新户为单上下文/零关系），选择 `customer` 上下文换取 token；无顾客上下文则显式返回 500/50000 失败语义，禁止用空 `AccessToken` 继续写 cookie（红线：禁止静默吞错）。
3. **`backend/handlers/auth_login_contexts_3565.go`**（新增）
   - 共享展示 helper `loginContextsPayload3565(db, userID, contexts)`：把 IAM 上下文转为 `wxIdentityEntry`（组织上下文带 `merchantAndSiteName2455(db, orgID, "")`），调用既有 `finalizeWxIdentityResponse` 后经 `wxIdentityContextsJSON` 输出（**唯一** label/排序/`role_badges`/`rank` 来源，不得另写组合逻辑）。
   - `PostLoginSelect`：`POST` `/api/auth/login-select`（`userOptionalAuth` 组）body `{exchange_token?, context}`；`context` 必填（缺 → 400/40002 `bindmsg`）。两种模式：
     - `exchange_token` 非空：调 `PasswordLoginSelect` 完成账密多上下文选择；
     - 否则要求已登录（`middleware.GetUserID` 空 → 401/40104），从 Authorization/Cookie 取 bearer token 调 `SelectOrgContext` 切换当前账号上下文；
     - 成功：`setAuthCookies` + 返回 `{code:20000,data:tokenResp}`；失败：过期/已用 exchange_token → 401/40110「登录凭证已过期，请重新登录」，非成员/无权 → 403/40303「无权选择该登录点」，上游异常 → 502/50001（不吞错、不回显上游原文）。
   - `LoginContexts`：`GET` `/api/auth/login-contexts`（`userOptionalAuth` 组）要求登录（空 → 401/40104），取 bearer token 调 IAM `LoginContexts`，用同一 helper 返回 `{code:20000,data:{user_id,contexts}}`。
4. **`backend/main.go`**：在 `userOptionalAuth` 组注册 ``POST` `/api/auth/login-select`` 与 ``GET` `/api/auth/login-contexts``（新路由按方法/路径分离写入本计划，见 D9）。
5. **`frontend-mobile/src/pages-weapp/login/Login.jsx`**
   - `handleIAMLogin`：`result.data?.needs_context_selection` 时**不写 token**，把 `{exchange_token,user_id,contexts}` 存入 `session` 键 `pwd_login_pending`，提示并导航 `/pages-weapp/account-select/index?mode=pwd-select`（独立页面步骤）；
   - 直接 token 分支补齐 `refresh_token` set-or-clear 与基于 claims 的 `login_context`（与 account-select 口径一致）；
   - 占位符改为「用户名 / 邮箱 / 手机号」（与 IAM `#496` 与 cases 文档一致）。
6. **`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` + `frontend-mobile/src/utils/accountSelect.mjs`**
   - `accountSelect.mjs` 新增纯函数解析 `pwd_login_pending`（合法结构要求 `exchange_token` 非空 + `contexts` 数组非空）并把 pending 上下文转为可排序 `loginPoints`（复用 `buildLoginPoints`/`sortLoginPoints`）。
   - 页面三种状态（均复用既有 weapp 组件与共享排序器）：
     - **pending 模式**（从登录页/账密面板进入）：读取 `session` 的 pending，渲染登录点列表（组织在前、顾客最后）；点击项 → ``POST` `/api/auth/login-select` {exchange_token, context}`；成功写 token/expiry/refresh（set-or-clear）、`login_context={type,context}`、`login_contexts`（pending 全量）、清 `pwd_login_pending`/`wx_accounts_prefetched`/`wx_login_token`、`eventBus.emit('loginSuccess')`、回 `post_auth_redirect` 或 profile；40110 清 pending 并提示重试/回登录；pending 模式不调用 `wx.login`/`wx-accounts`。
     - **已登录切换模式**（有 token 且无 pending）：并行/顺序加载 ``GET` `/api/auth/login-contexts``（当前账号上下文）与 `GET /api/auth/wx-accounts`（微信绑定账号上下文）；渲染「当前账号登录点」列表（带「当前登录点」徽标）；仅当微信绑定账号属于**不同 user_id** 时额外渲染「当前微信绑定账号」列表并区分标题，同 user_id 不重复展示；
       - 当前账号项点击 → ``POST` `/api/auth/login-select` {context}`（带当前 bearer token）切换上下文；成功更新 token/refresh、`login_context`、`login_contexts`（当前上下文列表）并 `loginSuccess`；
       - 微信绑定项点击 → 既有 `POST /api/auth/wx-login-select {exchange_token, context}` 路径不变。
     - **未登录模式**：保持既有 `wx-accounts` 列表与「用户名密码登录」面板（#3487 口径不变）；面板账密提交返回 `needs_context_selection` 时写入 pending 并切换到 pending 视图（同一「选择登录点」页），不再把空 token 当成功。
   - H5 占位页 `frontend-mobile/src/pages/account-select/index.tsx` 不改（H5 仍走 IAM OAuth，见 Out of Scope）。
7. **文档同步（Core Update）**：见下表；`docs/topics/iam/iam.md` 为指向 beaconiam README 的符号链接，**禁止本地修改**。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 无账密多上下文响应契约；无账密上下文选择/查询端点；§2.2a/§2.4.4 只描述 wx 流程与 423 | 新增/补充章节：`POST /api/auth/login` 的 `needs_context_selection/contexts/exchange_token` 分支（无 `access_token`、不写 cookie）；`POST` `/api/auth/login-select`（exchange_token 模式与 bearer 切换模式、错误码 40110/40303/40104）；`GET` `/api/auth/login-contexts`（鉴权、响应形状与 #3243 展示契约同源）；账密标识支持用户名/邮箱/11 位手机号 | 对外契约新增与语义变化，前端/审计直接依赖；端点表需可被 `api-endpoint-check` 核对 |
| `docs/spec/ui/ui.md` | §2.24 只描述 `wx-accounts` 列表；账密登录无选择步骤；切换页只呈现微信绑定账号 | §2.24 增加账密多上下文选择（登录页 → account-select pending 步骤，独立页面）与已登录「当前账号登录点 / 当前微信绑定账号」分区展示、点击契约；更新账密占位/`login_context(s)` 写入与 pending 清理口径；保持 #3243 D1–D6 展示规则不变 | UI 规格是可达性验收依据；不更新会出现「规格仍写只有微信列表」冲突 |
| `docs/cases/account-select.md` | P-05 账密只写「登录成功后写 login_context/清旧上下文」；未提多上下文选择与当前账号上下文展示；identifier 说明含手机号但未澄清 `456789` | P-05 seq 5/7 增加账密多上下文 pending 选择与已登录上下文切换步骤；账户列表页补充「当前账号登录点（`/auth/login-contexts`）与当前微信绑定账号分区」；补充账密标识接受表单（用户名/邮箱/11 位手机号；非 11 位纯数字如 `456789` 不是手机号）与 `needs_context_selection` 响应语义 | 用例/验收口径与实现同步，防止旧断言固化「切换页只显示顾客」 |
| `docs/topics/iam/iam-notes.md` | 仅记录 wx 上下文派生与 `select-org`；未记录账密 grant 多上下文 | 补充「账密 grant 与 wx 共用登录上下文派生」「password-login-select / login-contexts 端点」「已登录会话切换复用 select-org（顾客上下文需 `_wechat` app client_id）」；记录登录标识表单与 `456789` 非合法手机号说明 | 主题文档与 beaconiam 身份模型一致，便于跨仓排障 |
| `beaconiam/docs/api.md` | 只写 password grant 单 token 响应 | 补 password grant `needs_context_selection`+`contexts`+`exchange_token`、`POST` `/api/v1/auth/password-login-select`、`GET` `/api/v1/auth/login-contexts`、上下文派生含顾客规则 | beaconiam 权威 API 文档与实现同步（同仓随 Phase A 提交） |

## Dependencies

none

### 依赖与关联说明

- 跨仓同批：`external:HiJohns/beaconiam#583`（本计划 Phase A R1/R2 即其实现验收；beaconiam 改动先在 beaconiam 仓库提交并部署预生产，再部署 tuneloop，顺序不可颠倒）。不登记为同仓硬依赖（plan-lint 的 `## Dependencies` 只接受纯数字同仓形式），实施时 Phase A 必须先全绿。
- 关联（不阻塞）：#3487（切换入口常显与账密入口）、#3243（登录点展示契约）、#2454/#2708（select-org 契约）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 预生产 1.0.133 小程序用 `linwx1978@163.com` 账密登录后只显示「顾客身份」；点「切换登录点」只看到微信 openid 绑定的顾客 `436591912`，无法选择 `卡丹萨西铁营`/`海淀店` 等员工组织 |
| trigger | 账密账号存在 >1 个非 `member` active 组织关系（`len(loginableRels)>=2`）→ IAM `resolveUserOrg` 返回空上下文 → 签发 `oid/tid` 空、`role=USER` token；account-select 无条件以 `wx.login`+`wx-accounts` 装载，忽略当前账密账号 |
| root cause | 账密 password grant 没有「多上下文选择」步骤（无 `needs_context_selection`/选择端点）；tuneloop 后端未透传/未校验该状态；前端没有「当前账号上下文」查询与切换通道；account-select 把「当前微信绑定账号」当作唯一登录点来源 |
| test blind spot | 既有 auth_test 只测单组织/单顾客 token 通过；无「多组织账密登录不签发空 token、选择 org 得 STAFF token」断言；page-smoke 无「账密 pending 选择」与「已登录账密账号切换页展示组织上下文」用例；`build`/ESLint 全绿时功能不可达 |
| same-class paths | wx 流程 `wx-login`/`wx-login-select` 已有选择（#533）但 password grant 未对齐；注册后自动登录 `PostRegister` 与注销二次确认 `VerifyPassword` 同用 `IAMLogin`，需确保新增状态不破坏它们（VerifyPassword 只看 err；PostRegister 防御处理）；已登录切换链路（wx/账密任一 token）都需能列出当前上下文 |
| fix layer | beaconiam：password grant 多上下文响应 + `password-login-select` + `login-contexts`；tuneloop 后端：`PostLogin` 分支 + ``POST` `/api/auth/login-select`` + ``GET` `/api/auth/login-contexts`` + 展示 helper 复用；tuneloop weapp：登录页/登录点选择页接线与分区展示；文档同批同步 |
| red-green | 修前：IAM 多组织 password grant 返回空上下文 token（无 `needs_context_selection`）→ R1 失败；tuneloop `POST /api/auth/login` 响应无 selection 字段 → R3 失败；account-select 只渲染微信顾客 1 条、无当前账号上下文 → R7/R8 失败；修后对应 token 转绿；负例验证单组织/纯顾客仍直签、过期 token 40110、匿名 40104 |
| prevention | 新测试固定：IAM 多组织+顾客 4 上下文选择/单组织直签/手机号登录；tuneloop 代理与展示契约；前端 pending 与已登录切换页双模式；文档 Endpoint check 与旧「只显示微信」口径清零；发布顺序（IAM 先）写入 Dependencies/D10 |
| blast radius | 仅认证登录链路（password grant 多上下文、账密选择/上下文查询/切换、登录页与登录点选择页）；不改 PC OAuth 授权码/select-org 现有语义、不改 wx-login-select 契约、不改顾客数据隔离模型（D1 tid 保持空） |
| rollback | 回滚 tuneloop 两后端端点与两个 weapp 页面接线恢复旧直登；beaconiam 回滚 password grant 分支与两个新端点；无 DB schema/迁移变更，可独立回退 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 beaconiam password grant 多上下文选择 + 单组织/顾客直签 | `beaconiam/internal/auth/handler.go`、`beaconiam/internal/auth/handler_password_login_context_test.go` | IAM `POST` `/api/v1/auth/token`（password grant）与 `POST` `/api/v1/auth/password-login-select` | 多组织 STAFF+customer 用户（3 组织 + 顾客）；单组织用户；纯顾客；11 位手机号标识；重复/过期 exchange_token；非成员/`member` org | IAM（Go 测试，beaconiam repo） | 多上下文返回 `needs_context_selection=true` + 4 contexts + exchange_token 且无 access_token；选 org 得 `oid/tid/role=STAFF/fn_roles` 非空；选 customer 得空 tid/oid+role USER；复用/过期 400；非成员 403；单组织/纯顾客直接签发 token；手机号可登录 | `bash scripts/verify-3565.sh r1` → `docs/evidence/3565/R1-iam-password-contexts.txt` |
| R2 beaconiam `login-contexts` 查询 | `beaconiam/internal/auth/handler.go`、`beaconiam/internal/auth/handler_password_login_context_test.go`、`beaconiam/cmd/api/main.go` | IAM `GET` `/api/v1/auth/login-contexts`（JWT） | 多组织 STAFF+customer 用户带有效 JWT；匿名请求 | IAM（Go 测试） | 200 返回 3 个组织上下文 + 顾客上下文（排序：组织前顾客后）；匿名 401 | `bash scripts/verify-3565.sh r2` → `docs/evidence/3565/R2-iam-login-contexts.txt` |
| R3 tuneloop `PostLogin` 透传多上下文选择并复用展示契约 | `backend/handlers/auth.go`、`backend/handlers/auth_login_contexts_3565.go`、`backend/handlers/auth_login_contexts_3565_test.go`、`backend/services/iam.go` | `POST /api/auth/login` | fake IAM 返回 needs_context_selection（3 org + customer）；对照单 token 响应 | 后端（httptest + fake IAM） | 200 data 含 needs_context_selection=true、exchange_token、contexts（org 在前、customer 在后、含 role_badges/rank、label 同 #3243 口径）、无 access_token，未写 cookie；单 token 响应保持原样 | `bash scripts/verify-3565.sh r3` → `docs/evidence/3565/R3-login-password-selection.txt` |
| R4 tuneloop `login-select` 双模式（pending 选择 + 已登录切换）与错误映射 | `backend/handlers/auth_login_contexts_3565.go`、`backend/handlers/auth_login_contexts_3565_test.go`、`backend/services/iam.go`、`backend/services/wx_auth_error.go` | `POST` `/api/auth/login-select` | A：exchange_token + context；B：bearer + org context；C：bearer + customer context；D：过期 token；E：匿名无 token；F：非成员 | 后端（httptest + fake IAM） | A/B/C 200 返回 token 并 set-cookie；customer 切换转发 `context:"customer"` 且 client_id 为 `_wechat` app；过期映射 401/40110；匿名 401/40104；非成员 403/40303 | `bash scripts/verify-3565.sh r4` → `docs/evidence/3565/R4-login-select.txt` |
| R5 tuneloop `login-contexts` 代理与鉴权 | `backend/handlers/auth_login_contexts_3565.go`、`backend/handlers/auth_login_contexts_3565_test.go`、`backend/services/iam.go` | `GET` `/api/auth/login-contexts` | 带当前 JWT；匿名请求 | 后端（httptest + fake IAM） | 200 返回 user_id + 3 组织 + customer contexts（含 role_badges/rank）；转发 Authorization 到 IAM；匿名 401/40104 | `bash scripts/verify-3565.sh r5` → `docs/evidence/3565/R5-login-contexts.txt` |
| R6 登录页账密多上下文 UI 流程 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx` | `/pages-weapp/login/index`（jsdom `render(` + `fireEvent` + `screen`） | 提交账密返回 needs_context_selection；对照直接返回 access_token | weapp（jsdom） | 不写 token、session 存 `pwd_login_pending`、导航 `/pages-weapp/account-select/index?mode=pwd-select`；直接 token 正常落盘并写 `login_context`；占位含「用户名/邮箱/手机号」 | `bash scripts/verify-3565.sh r6` → `docs/evidence/3565/R6-login-password-ui.txt` |
| R7 登录点选择页 pending 账密选择流程 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx` | `/pages-weapp/account-select/index?mode=pwd-select`（jsdom `render(` + `fireEvent` + `screen`） | session 存在合法 `pwd_login_pending`（3 org + customer）；点击组织项；返回 40110 过期 | weapp（jsdom） | 渲染 3 org + customer（org 在前）；点击组织调 ``POST` `/api/auth/login-select`` 带 exchange_token+org_id、存 STAFF token、写 `login_context`/`login_contexts`、清 pending、不调 wx-accounts；40110 显示过期提示并清 pending | `bash scripts/verify-3565.sh r7` → `docs/evidence/3565/R7-account-select-pending.txt` |
| R8 已登录切换页展示当前账号上下文并区分微信绑定账号 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx` | `/pages-weapp/account-select/index`（jsdom `render(` + `fireEvent` + `screen`） | 当前 token（账密账号 userA：3 组织）；wx-accounts 返回不同 userB 顾客；或同 userA 对照 | weapp（jsdom） | 调 ``GET` `/api/auth/login-contexts`` 并渲染「当前账号登录点」3 org；不同 user 时显示独立的「当前微信绑定账号」顾客区；同 user 不重复显示；点当前账号 org 调 ``POST` `/api/auth/login-select` {context}`；点微信区调 `POST /api/auth/wx-login-select` | `bash scripts/verify-3565.sh r8` → `docs/evidence/3565/R8-account-select-switch.txt` |
| R9 改动前端源码 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`scripts/verify-3565.sh` | `bash scripts/verify-3565.sh r9`（Node 22 `npx eslint` 3 文件） | 修后工作树 | weapp 源码 | 退出码 0，`no-undef` 计数 0，文件数 3 | `bash scripts/verify-3565.sh r9` → `docs/evidence/3565/R9-eslint.txt` |
| R10 移动端全量 page-smoke 回归 | `frontend-mobile/scripts/page-smoke/`、`scripts/verify-3565.sh` | `bash scripts/verify-3565.sh r10`（Node 22 `npm run smoke`） | 修后工作树 | H5/weapp jsdom 全量 | 退出码 0，通过文件数 >0，失败计数 0 | `bash scripts/verify-3565.sh r10` → `docs/evidence/3565/R10-mobile-smoke.txt` |
| R11 weapp 生产构建通过且产物无原生 HTML 控件 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`scripts/verify-3565.sh` | `bash scripts/verify-3565.sh r11`（Node 22 `npm run build:weapp` + wxml 探针） | 清空 `dist-weapp` 后 fresh build | weapp | 构建退出码 0；login 与 account-select 页面 JS 存在（2）；wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3565.sh r11` → `docs/evidence/3565/R11-weapp-build.txt` |
| R12 tuneloop 后端构建与 3565 定向测试 | `backend/main.go`、`backend/handlers/auth.go`、`backend/handlers/auth_login_contexts_3565.go`、`backend/handlers/auth_login_contexts_3565_test.go`、`backend/services/iam.go`、`backend/services/wx_auth_error.go` | `bash scripts/verify-3565.sh r12`（`cd backend && go build ./...` + `cd backend && go test ./handlers ./services -run '3565' -count=1`） | 修后工作树 | 后端 | build 退出 0；定向测试 0 FAIL 且实际运行用例数 >0 | `bash scripts/verify-3565.sh r12` → `docs/evidence/3565/R12-backend-build.txt` |
| R13 文档/端点契约同步（static，Owner 豁免见 D8） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/account-select.md`、`docs/topics/iam/iam-notes.md`、`beaconiam/docs/api.md`、`scripts/verify-3565.sh` | `bash scripts/verify-3565.sh r13`（grep 锚点 + 新 api.md 小节 `api-endpoint-check.sh --check`） | 修后工作树 | 文档 | 四份 tuneloop 文档与 beaconiam api.md 均含新口径；旧「切换页只显示微信绑定顾客」口径清零；新 api.md 小节 tuneloop 端点数 2 且未知 0 | `bash scripts/verify-3565.sh r13` → `docs/evidence/3565/R13-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | beaconiam 定向测试行为断言（多上下文/选择/错误路径） |
| R2 | command | beaconiam 定向测试 `login-contexts` 行为断言 |
| R3 | command | tuneloop handler httptest + fake IAM 断言 `PostLogin` 响应/展示契约 |
| R4 | command | tuneloop handler httptest + fake IAM 断言双模式与错误码 |
| R5 | command | tuneloop handler httptest + fake IAM 断言代理与鉴权 |
| R6 | render | jsdom `render(` + `fireEvent` + `screen` 断言真实 Login 组件 |
| R7 | render | jsdom `render(` + `fireEvent` + `screen` 断言真实 AccountSelect pending 流程 |
| R8 | render | jsdom `render(` + `fireEvent` + `screen` 断言真实 AccountSelect 已登录分区切换 |
| R9 | command | ESLint 退出码 + `no-undef` 计数 |
| R10 | batch | `npm run smoke` 全量回归 |
| R11 | static | weapp fresh 构建产物探针（Owner static exemption 见 D8） |
| R12 | command | `go build ./...` + 定向测试（不跑全量 suite） |
| R13 | static | 文档 grep 锚点 + 端点注册表核对（Owner static exemption 见 D8） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | beaconiam sqlite fixture：user `linwx3565`（password `secret123` + 11 位 phone）持有 3 条非 member active 关系（orgA/orgB/orgC，含 STAFF/site_admin 角色）+ customer 角色；对照单组织 user、纯顾客 user | beaconiam `POST` `/api/v1/auth/token` password grant + `POST` `/api/v1/auth/password-login-select`（httptest） | `docs/evidence/3565/R1-iam-password-contexts.txt` | `IAM_MULTI_NEEDS_SELECTION=1`、`IAM_MULTI_NO_ACCESS_TOKEN=1`、`IAM_MULTI_ORG_CONTEXTS=3`、`IAM_MULTI_CUSTOMER_CONTEXT=1`、`IAM_SELECT_ORG_OID_MATCH=1`、`IAM_SELECT_ORG_ROLE_STAFF=1`、`IAM_SELECT_ORG_FN_ROLES_NONEMPTY=1`、`IAM_SELECT_CUSTOMER_TID_EMPTY=1`、`IAM_EXCHANGE_REUSE_400=1`、`IAM_NON_MEMBER_403=1`、`IAM_SINGLE_ORG_DIRECT=1`、`IAM_PURE_CUSTOMER_DIRECT=1`、`IAM_PHONE_IDENTIFIER_OK=1` | 多组织仍返回空上下文 access_token → `IAM_MULTI_NEEDS_SELECTION` 取 0 且 `IAM_MULTI_NO_ACCESS_TOKEN` 取 0；选定 org 的 oid/role 不匹配 → `IAM_SELECT_ORG_OID_MATCH` 或 `IAM_SELECT_ORG_ROLE_STAFF` 取 0；重用 exchange_token 被接受 → `IAM_EXCHANGE_REUSE_400` 取 0；单组织返回选择页 → `IAM_SINGLE_ORG_DIRECT` 取 0；手机号标识登录失败 → `IAM_PHONE_IDENTIFIER_OK` 取 0 |
| R2 | 同上多组织+customer user 的有效 JWT；匿名请求 | beaconiam `GET` `/api/v1/auth/login-contexts`（httptest） | `docs/evidence/3565/R2-iam-login-contexts.txt` | `IAM_LOGIN_CONTEXTS_200=1`、`IAM_LOGIN_CONTEXTS_ORG_COUNT=3`、`IAM_LOGIN_CONTEXTS_CUSTOMER=1`、`IAM_LOGIN_CONTEXTS_ANON_401=1` | 漏顾客上下文或组织数错 → `IAM_LOGIN_CONTEXTS_ORG_COUNT`/`IAM_LOGIN_CONTEXTS_CUSTOMER` 失配；匿名被放行 → `IAM_LOGIN_CONTEXTS_ANON_401` 取 0 |
| R3 | fake IAM 返回 `{needs_context_selection:true,user_id:"u3565",contexts:[3 org + customer],exchange_token:"ex-3565"}`；本地 DB 含 sites/merchants 映射；对照单 token IAM 响应 | `AuthHandler.PostLogin`（httptest `POST /api/auth/login`） | `docs/evidence/3565/R3-login-password-selection.txt` | `POSTLOGIN_NEEDS_SELECTION=1`、`POSTLOGIN_EXCHANGE_TOKEN_PRESENT=1`、`POSTLOGIN_NO_ACCESS_TOKEN=1`、`POSTLOGIN_ORG_FIRST=1`、`POSTLOGIN_CUSTOMER_LAST=1`、`POSTLOGIN_ROLE_BADGES=1`、`POSTLOGIN_NO_COOKIE=1`、`POSTLOGIN_SINGLE_TOKEN_UNCHANGED=1` | 多上下文仍返回 access_token/写 cookie → `POSTLOGIN_NO_ACCESS_TOKEN` 或 `POSTLOGIN_NO_COOKIE` 取 0；顾客排在组织前 → `POSTLOGIN_ORG_FIRST` 或 `POSTLOGIN_CUSTOMER_LAST` 取 0；缺 role_badges/rank → `POSTLOGIN_ROLE_BADGES` 取 0；单 token 响应被破坏 → `POSTLOGIN_SINGLE_TOKEN_UNCHANGED` 取 0 |
| R4 | fake IAM stub 记录 requests：exchange_token 有效/过期（400 invalid or expired exchange_token）、bearer case、非成员 403 | `AuthHandler.PostLoginSelect`（httptest ``POST` `/api/auth/login-select``） | `docs/evidence/3565/R4-login-select.txt` | `LOGIN_SELECT_EXCHANGE_OK=1`、`LOGIN_SELECT_TOKEN_SET=1`、`LOGIN_SELECT_EXPIRED_40110=1`、`LOGIN_SELECT_BEARER_ORG_OK=1`、`LOGIN_SELECT_BEARER_CUSTOMER_CLIENT=1`、`LOGIN_SELECT_ANON_40104=1`、`LOGIN_SELECT_NON_MEMBER_403=1` | 过期 token 未映射 401/40110 → `LOGIN_SELECT_EXPIRED_40110` 取 0；customer 切换未带 `_wechat` client_id → `LOGIN_SELECT_BEARER_CUSTOMER_CLIENT` 取 0；匿名/非成员被放行 → `LOGIN_SELECT_ANON_40104`/`LOGIN_SELECT_NON_MEMBER_403` 取 0 |
| R5 | fake IAM ``GET` `/api/v1/auth/login-contexts`` 返回 3 org + customer；断言请求头 Authorization 透传；匿名对照 | `AuthHandler.LoginContexts`（httptest ``GET` `/api/auth/login-contexts``） | `docs/evidence/3565/R5-login-contexts.txt` | `LOGIN_CONTEXTS_200=1`、`LOGIN_CONTEXTS_ORG_COUNT=3`、`LOGIN_CONTEXTS_CUSTOMER=1`、`LOGIN_CONTEXTS_ROLE_BADGES=1`、`LOGIN_CONTEXTS_ANON_40104=1`、`LOGIN_CONTEXTS_FORWARDS_BEARER=1` | 未转发 bearer 或返回未富化上下文 → `LOGIN_CONTEXTS_FORWARDS_BEARER`/`LOGIN_CONTEXTS_ROLE_BADGES` 取 0；匿名可查询 → `LOGIN_CONTEXTS_ANON_40104` 取 0 |
| R6 | mock `POST /api/auth/login`：fixture A=needs_context_selection（3 org+customer+exchange_token），fixture B=access_token+refresh_token；jsdom render Login | `render(<Login />)` + 输入账密 + `fireEvent.click(登录)` + mock navigate | `docs/evidence/3565/R6-login-password-ui.txt` | `LOGIN_NEEDS_SELECTION_NO_TOKEN=1`、`LOGIN_PENDING_SAVED=1`、`LOGIN_NAVIGATE_ACCOUNT_SELECT=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_DIRECT_CONTEXT_SAVED=1`、`LOGIN_PLACEHOLDER_USERNAME=1` | needs_context_selection 仍写 token → `LOGIN_NEEDS_SELECTION_NO_TOKEN` 取 0；未存 pending/未导航 → `LOGIN_PENDING_SAVED`/`LOGIN_NAVIGATE_ACCOUNT_SELECT` 取 0；直接 token 未落 login_context → `LOGIN_DIRECT_CONTEXT_SAVED` 取 0；占位缺用户名 → `LOGIN_PLACEHOLDER_USERNAME` 取 0 |
| R7 | session `pwd_login_pending`（3 org+customer，exchange_token=ex-3565）；mock ``POST` `/api/auth/login-select`` 返回 STAFF token；对照 40110 响应；mock fetch 断言无 wx-accounts 调用 | `render(<AccountSelect />)`（jsdom，`?mode=pwd-select`）+ 点击组织项 | `docs/evidence/3565/R7-account-select-pending.txt` | `PENDING_RENDERS_ORG_COUNT=3`、`PENDING_CUSTOMER_ROW=1`、`PENDING_CLICK_ORG_LOGIN_SELECT=1`、`PENDING_STAFF_TOKEN_STORED=1`、`PENDING_LOGIN_CONTEXT_ORG=1`、`PENDING_LOGIN_CONTEXTS_SAVED=1`、`PENDING_CLEARED=1`、`PENDING_NO_WX_ACCOUNTS_CALL=1`、`PENDING_EXPIRED_MESSAGE=1` | 未渲染 3 org 或顾客行 → 对应计数失配；点击未调 login-select 或未存 STAFF token → `PENDING_CLICK_ORG_LOGIN_SELECT`/`PENDING_STAFF_TOKEN_STORED` 取 0；未清 pending / 调了 wx-accounts → `PENDING_CLEARED`/`PENDING_NO_WX_ACCOUNTS_CALL` 取 0；40110 无提示 → `PENDING_EXPIRED_MESSAGE` 取 0 |
| R8 | 已登录 token（userA）；mock ``GET` `/api/auth/login-contexts``→userA 3 org；mock `GET /api/auth/wx-accounts`→userB 顾客（fixture A）或 userA（fixture B） | `render(<AccountSelect />)`（jsdom，已登录无 pending）+ 点击当前 org/微信项 | `docs/evidence/3565/R8-account-select-switch.txt` | `SWITCH_CURRENT_CONTEXTS_FETCHED=1`、`SWITCH_CURRENT_ORG_COUNT=3`、`SWITCH_WX_DISTINCT_SECTION=1`、`SWITCH_WX_SAME_USER_HIDDEN=1`、`SWITCH_CLICK_ORG_LOGIN_SELECT=1`、`SWITCH_CLICK_WX_SELECT=1` | 恢复旧逻辑只渲染 wx 顾客 → `SWITCH_CURRENT_ORG_COUNT` 取 0 且 `SWITCH_WX_DISTINCT_SECTION` 取 0；未隐藏同 user 微信区 → `SWITCH_WX_SAME_USER_HIDDEN` 取 0；当前 org 点击走错端点 → `SWITCH_CLICK_ORG_LOGIN_SELECT` 取 0；微信项点击未走 wx-login-select → `SWITCH_CLICK_WX_SELECT` 取 0 |
| R9 | 修后 3 个前端源文件 + Node 22 | `npx eslint`（3 文件） | `docs/evidence/3565/R9-eslint.txt` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3` | 未定义变量/漏 import → `LINT_NO_UNDEF` 非 0；文件数不足 → `LINT_FILES` 不等于 3 |
| R10 | 修后 frontend-mobile 全量 page-smoke（含新增 3565 用例） | `npm run smoke` | `docs/evidence/3565/R10-mobile-smoke.txt` | `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0` | 任一既有/新增用例失败 → `SMOKE_EXIT` 非 0；用例未被发现 → `SMOKE_PASSED_FILES_POSITIVE` 取 0；汇总出现 failed → `SMOKE_FAILED_TOKENS` 非 0 |
| R11 | 清空后的 fresh `frontend-mobile/dist-weapp` + Node 22 | `npm run build:weapp` + 页面 JS 存在性与 wxml 探针 | `docs/evidence/3565/R11-weapp-build.txt` | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0` | 构建失败 → `WEAPP_BUILD_EXIT` 非 0；页面 JS 缺失 → `WEAPP_PAGES_JS` 失配；wxml 出现原生 HTML 控件 → `WEAPP_NATIVE_HTML_WXML` 非 0 |
| R12 | 修后 tuneloop backend 工作树（含 3565 定向测试） | `cd backend && go build ./...` + `cd backend && go test ./handlers ./services -run '3565' -count=1` | `docs/evidence/3565/R12-backend-build.txt` | `BACKEND_BUILD_EXIT=0`、`BACKEND_TESTS_FAIL=0`、`BACKEND_TESTS_RUN_POSITIVE=1` | 编译失败 → `BACKEND_BUILD_EXIT` 非 0；定向测试 FAIL → `BACKEND_TESTS_FAIL` 非 0；未实际跑用例 → `BACKEND_TESTS_RUN_POSITIVE` 取 0 |
| R13 | 修后四份 tuneloop 文档 + beaconiam api.md；新 api.md 小节仅抽 tuneloop 端点 | grep 锚点 + `sed` 抽小节 + `bash scripts/api-endpoint-check.sh --check` | `docs/evidence/3565/R13-docs.txt` | `DOC_API_LOGIN_SELECT=1`、`DOC_API_LOGIN_CONTEXTS=1`、`DOC_UI_PASSWORD_SELECTION=1`、`DOC_UI_SWITCH_CURRENT=1`、`DOC_CASE_PASSWORD_SELECTION=1`、`DOC_IAM_IDENTIFIER=1`、`DOC_OLD_WX_ONLY_ABSENT=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=2` | 任一文档未同步 → 对应 `DOC_*` 取 0；旧「切换页只显示微信绑定顾客」口径残留 → `DOC_OLD_WX_ONLY_ABSENT` 取 0；新小节引用未注册 tuneloop 端点 → `DOC_ENDPOINT_UNKNOWN` 非 0 或 `DOC_ENDPOINT_SECTION_TOTAL` 失配 |

### Assertions

- **R1**：`IAM_MULTI_NEEDS_SELECTION=1`、`IAM_MULTI_NO_ACCESS_TOKEN=1`、`IAM_MULTI_ORG_CONTEXTS=3`、`IAM_MULTI_CUSTOMER_CONTEXT=1`、`IAM_SELECT_ORG_OID_MATCH=1`、`IAM_SELECT_ORG_ROLE_STAFF=1`、`IAM_SELECT_ORG_FN_ROLES_NONEMPTY=1`、`IAM_SELECT_CUSTOMER_TID_EMPTY=1`、`IAM_EXCHANGE_REUSE_400=1`、`IAM_NON_MEMBER_403=1`、`IAM_SINGLE_ORG_DIRECT=1`、`IAM_PURE_CUSTOMER_DIRECT=1`、`IAM_PHONE_IDENTIFIER_OK=1`。
  用户面语义：断言多组织账密登录必须经过上下文选择、选中组织签发带对应 `oid/tid/role=STAFF/fn_roles` 的 token、顾客上下文保持 `tid` 空；负例覆盖空 token 回归、选择越权与 token 重用。
- **R2**：`IAM_LOGIN_CONTEXTS_200=1`、`IAM_LOGIN_CONTEXTS_ORG_COUNT=3`、`IAM_LOGIN_CONTEXTS_CUSTOMER=1`、`IAM_LOGIN_CONTEXTS_ANON_401=1`。
- **R3**：`POSTLOGIN_NEEDS_SELECTION=1`、`POSTLOGIN_EXCHANGE_TOKEN_PRESENT=1`、`POSTLOGIN_NO_ACCESS_TOKEN=1`、`POSTLOGIN_ORG_FIRST=1`、`POSTLOGIN_CUSTOMER_LAST=1`、`POSTLOGIN_ROLE_BADGES=1`、`POSTLOGIN_NO_COOKIE=1`、`POSTLOGIN_SINGLE_TOKEN_UNCHANGED=1`。
  用户面语义：断言 `POST /api/auth/login` 对多上下文响应不发放未选上下文的 token、把 IAM 上下文转为 #3243 展示契约（org 在前、顾客在后、含 role_badges）且不破坏单上下文原响应。
- **R4**：`LOGIN_SELECT_EXCHANGE_OK=1`、`LOGIN_SELECT_TOKEN_SET=1`、`LOGIN_SELECT_EXPIRED_40110=1`、`LOGIN_SELECT_BEARER_ORG_OK=1`、`LOGIN_SELECT_BEARER_CUSTOMER_CLIENT=1`、`LOGIN_SELECT_ANON_40104=1`、`LOGIN_SELECT_NON_MEMBER_403=1`。
- **R5**：`LOGIN_CONTEXTS_200=1`、`LOGIN_CONTEXTS_ORG_COUNT=3`、`LOGIN_CONTEXTS_CUSTOMER=1`、`LOGIN_CONTEXTS_ROLE_BADGES=1`、`LOGIN_CONTEXTS_ANON_40104=1`、`LOGIN_CONTEXTS_FORWARDS_BEARER=1`。
- **R6**：`LOGIN_NEEDS_SELECTION_NO_TOKEN=1`、`LOGIN_PENDING_SAVED=1`、`LOGIN_NAVIGATE_ACCOUNT_SELECT=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_DIRECT_CONTEXT_SAVED=1`、`LOGIN_PLACEHOLDER_USERNAME=1`。
- **R7**：`PENDING_RENDERS_ORG_COUNT=3`、`PENDING_CUSTOMER_ROW=1`、`PENDING_CLICK_ORG_LOGIN_SELECT=1`、`PENDING_STAFF_TOKEN_STORED=1`、`PENDING_LOGIN_CONTEXT_ORG=1`、`PENDING_LOGIN_CONTEXTS_SAVED=1`、`PENDING_CLEARED=1`、`PENDING_NO_WX_ACCOUNTS_CALL=1`、`PENDING_EXPIRED_MESSAGE=1`。
- **R8**：`SWITCH_CURRENT_CONTEXTS_FETCHED=1`、`SWITCH_CURRENT_ORG_COUNT=3`、`SWITCH_WX_DISTINCT_SECTION=1`、`SWITCH_WX_SAME_USER_HIDDEN=1`、`SWITCH_CLICK_ORG_LOGIN_SELECT=1`、`SWITCH_CLICK_WX_SELECT=1`。
- **R9**：`LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3`。
- **R10**：`SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0`。
- **R11**：`WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0`。
- **R12**：`BACKEND_BUILD_EXIT=0`、`BACKEND_TESTS_FAIL=0`、`BACKEND_TESTS_RUN_POSITIVE=1`。
- **R13**：`DOC_API_LOGIN_SELECT=1`、`DOC_API_LOGIN_CONTEXTS=1`、`DOC_UI_PASSWORD_SELECTION=1`、`DOC_UI_SWITCH_CURRENT=1`、`DOC_CASE_PASSWORD_SELECTION=1`、`DOC_IAM_IDENTIFIER=1`、`DOC_OLD_WX_ONLY_ABSENT=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=2`。
- **provenance**：13 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `### Evidence Contract`，runner 由 `scripts/verify-3565.sh` 调用 `scripts/verify-lib.sh` + `verify_lib_finish 3565` 对账；R1/R2 产物额外包含 `BEACONIAM_COMMIT=<sha>`（beaconiam 仓库 HEAD，dirty=false）。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3565/R1-iam-password-contexts.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R2-iam-login-contexts.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R3-login-password-selection.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R4-login-select.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R5-login-contexts.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R6-login-password-ui.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R7-account-select-pending.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R8-account-select-switch.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R9-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R10-mobile-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R11-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R12-backend-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3565/R13-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**
  - 源码现状：`backend/handlers/auth.go:390-466`（PostLogin 无 selection 分支）、`backend/handlers/auth.go:574`（PostRegister 消费 AccessToken）、`backend/services/iam.go:347-390`（IAMLogin 只用 TokenResponse）、`frontend-mobile/src/pages-weapp/login/Login.jsx:65-95`（账密只认 access_token）、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:66-112,172-210`（只加载 wx-accounts）、`frontend-mobile/src/pages-weapp/Profile.jsx:360-362,449-456`（切换入口）。
  - IAM 能力与根因（只读 `gh api` 核对 `HiJohns/beaconiam` `origin/main`）：`internal/auth/handler.go:341-373`（`resolveUserOrg` 多关系返回空 ctx）、`:972-1080`（`handlePasswordGrant` 空上下文签发）、`internal/auth/login_contexts.go`（`BuildLoginContexts`/`DeriveLoginContexts`）、`internal/auth/wx_context.go:23-43`（`contextsForUser`）、`internal/auth/identifier.go`（用户名/邮箱/11 位手机号）、`cmd/api/main.go:225-265`（现有公开/JWT 路由）、`internal/auth/handler.go:1794-1915`（`HandleSelectOrg` 与 customer 分支 client 判定）。
  - 行为契约：Issue #3565 期望 1–4；`docs/spec/api/api.md` §2.2a/§2.4.4；`docs/spec/ui/ui.md` §2.24；`docs/cases/account-select.md` P-05；`docs/topics/iam/iam-notes.md` 身份模型。
  - 既有端点（`bash scripts/api-endpoint-check.sh --extract` 核对）：`POST /api/auth/login`、`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`、`GET /api/auth/callback`；本单新增 tuneloop 端点以「方法 + 路径分离」书写（D9），实现后 R13 对新 api.md 小节执行 `--check` 断言 `DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=2`。
  - 测试基线：后端 `backend/handlers/auth_test.go` 等已有 httptest + fake IAM 的 `setupMockIAMAndDB` 模式；beaconiam 用 `setupAuthTestDB`（sqlite）与 Echo httptest；前端 `frontend-mobile/vitest.config.js` 收 `scripts/page-smoke/**/*.test.jsx`，`taro-stub` 提供 storage/导航 spy。重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22（Taro v4 不兼容 Node 24）。
- **跨仓证据前置**：`scripts/verify-3565.sh r1/r2` 使用 `BEACONIAM_DIR`（默认 `$HOME/beaconiam`）执行 beaconiam 定向测试；目录缺失或 git 状态不干净 → **INFRA-BLOCKED**（runner exit 2，不输出伪造 token）。beaconiam 改动提交记录 `BEACONIAM_COMMIT=<sha>` 进 R1/R2 产物；发布顺序 beaconiam → tuneloop（Dependencies/D10）。
- **差异核对**：`456789` 为 6 位数字，不匹配 IAM `ParseLoginIdentifier` 的手机号候选（仅 11 位 / 86 前缀 13 位 / +86），也不是已知用户名；`linwx1978@163.com` / `linwx1978` 才是有效标识。H5 占位页 `/account-select` 仍为占位（H5 走 IAM OAuth），本单不改。
- **损坏输入拒绝**：`/api/auth/login` 缺 identifier/password → 400/40002 `bindmsg`；`/api/auth/login-select` 缺 context → 400/40002；exchange_token 过期/重放 → 401/40110；匿名/无 token 切换 → 401/40104；非成员 org → 403/40303；IAM 传输/5xx → 502/50001（不吞错、不回显上游原文）。前端 `pwd_login_pending` 损坏/过期/空 contexts → 丢弃并回退未登录列表或密码面板，不白屏。
- **工具盲区**：无真机/预生产账号证据（D10/验收）；`frontend-pc` 不受影响未运行；全量 Go 测试由批次 gate 承担（本单只跑 `cd backend && go build ./...` + backend 定向测试 `-run 3565`）；beaconiam 只跑定向包测试。分析阶段未运行任何 build/test/lint/worktree。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 账密多上下文权威 | Architect | 登录上下文枚举与 token 签发唯一权威在 beaconiam；password grant 多上下文返回 `needs_context_selection:true` + `contexts` + 一次性 `exchange_token`，**不返回**部分 token；tuneloop 不本地伪造 `oid/tid` | 已锁定；若要求保留旧空上下文 token 兼容 → 需另立设计，阻塞实现 |
| D2 上下文派生口径 | Architect | password grant / password-login-select / login-contexts 与 wx 流程共用 `BuildLoginContexts`/`DeriveLoginContexts`：非 `member` active relation 为组织上下文，`service.IsCustomer` 为真时追加顾客上下文；不按 `clientAllowsCustomer` 隐藏顾客（tuneloop client_id 为 namespace 级，PC OAuth `HandleLogin` 语义不变） | 已锁定（R1 4 上下文与 R3 顾客最后） |
| D3 一次性选择凭证 | Architect | 进程内单次消费 `exchange_token`（TTL 300s，惰性清理过期项），错误串固定 `invalid or expired exchange_token`，tuneloop 映射 401/40110；前端只存 pending 于 session、不存密码/不重发密码 | 已锁定（R4 过期 40110、R1 重用 400） |
| D4 展示契约单一 owner | Architect | 账密上下文复用既有 `finalizeWxIdentityResponse` + `wxIdentityContextsJSON`（label 消歧、排序、`role_badges`、`rank` 同 #3243）；不新增第二套 label/排序逻辑 | 已锁定（R3/R5 `ROLE_BADGES`、R3 `ORG_FIRST`/`CUSTOMER_LAST`） |
| D5 已登录切换复用 IAM select-org | Architect | `POST` `/api/auth/login-select` 的 bearer 模式调 `<IAM>/api/v1/auth/select-org`：org 传 `{org_id}`；customer 传 `{context:"customer", client_id:<namespace>_wechat}`；不新增 IAM 切换端点，忽略返回的 bound code | 已锁定（R4 `BEARER_CUSTOMER_CLIENT`） |
| D6 account-select 分区与 pending 流程 | Architect | 登录页 → account-select pending 选择（独立页面步骤）；已登录切换页展示「当前账号登录点」（``GET` `/api/auth/login-contexts``）并在微信绑定账号属于不同 user_id 时分区展示「当前微信绑定账号」；同 user_id 不重复显示；未登录保持既有 wx 列表与账密面板 | 已锁定（R7/R8 渲染断言与负例） |
| D7 登录标识表单 | Architect | IAM 已支持用户名/邮箱/11 位手机号（`#496`）；前端占位与文档写「用户名/邮箱/手机号」，文档注明 6 位 `456789` 非合法手机号；若预生产 IAM 构建缺 `#496`，属部署侧版本核对（D10），tuneloop 不做本机兜底 | 已锁定（R1 `PHONE_IDENTIFIER_OK`、R6 `PLACEHOLDER_USERNAME`、R13 `DOC_IAM_IDENTIFIER`） |
| D8 静态证据豁免（UI static exemption / Owner 豁免，Architect 授予） | Architect（沿用同类计划口径） | R11（weapp 构建产物探针）与 R13（文档 grep + 端点注册表核对）为 static，不适用 `render(` 形状；R6/R7/R8 必须为真实 jsdom `render(` 证据；R1–R5/R12 为 Go 测试证据 | 若审计要求文档/构建行加 DOM 包装 → 记验收缺口另议；当前豁免锁定 |
| D9 新端点计划书写方式 | Architect | 本计划新端点按「方法 + 路径分离」书写（沿用 #3168/#3428 先例）以通过 plan-lint 端点门；实现后 R13 对新 api.md 小节（仅 tuneloop 端点）执行 `api-endpoint-check.sh --check` 断言 `DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=2`；代码注册后审查阶段可全量核对 | 未按分离书写会导致 plan-lint 误报 `E_ENDPOINT_UNKNOWN`；不得为绕过而遗漏实现路由 |
| D10 部署侧/真机验收 | Architect / ops | beaconiam 必须先部署预生产再部署 tuneloop（旧 IAM 忽略 `contexts`/exchange_token 会继续返回空上下文）；预生产真机用 `linwx1978@163.com` 选择 `卡丹萨西铁营` 看到员工视图/订单、`456789` 登录失败提示、微信顾客账号切换后看到当前上下文，属部署/验收阶段人工回评（AI 无真机与账号权限），不作代码证据 | 未满足时回本单修代码或另立 Ops-Followup；不伪造真机证据 |
| D11 本地上下文存储 | Architect | `login_contexts` 仍为 `{type,label}[]`；pending 只存 session 键 `pwd_login_pending`，成功/过期/退出/会话失效清除；不新增持久存储字段、不改 `accountSelect.mjs` 既有排序/当前登录点纯函数语义 | 已锁定（R7 `PENDING_CLEARED`/`LOGIN_CONTEXTS_SAVED`） |
| D12 选择器标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` 为流程标签非检查模块；`WARN:CHECK_CAP` 丢弃模块未读取；`docs/topics/iam/iam.md` 为跨仓 symlink 不本地修改（权威文档随 beaconiam 仓库同步，本单改 `docs/topics/iam/iam-notes.md` 与 `beaconiam/docs/api.md`） | 已记录，不静默忽略 |

## Out of Scope

- PC OAuth 登录页/选择组织页（beaconiam `HandleLogin`/`SelectOrg.tsx`）改造：保持 `clientAllowsCustomer` 对 web 后台的既有约束，不改授权码/`select-org` 现有响应兼容语义。
- H5 登录（`frontend-mobile/src/pages/Profile.jsx` 等）与 H5 `/account-select` 占位页：H5 仍走 IAM OAuth，不新增 H5 账密选择页。
- 密码/登录标识体系改造（不新增短信验证码、不改 IAM `#496` 标识解析、不改密码策略/锁定/频控逻辑）；`456789` 不视为手机号。
- 微信绑定/合并（wx-bind/wx-merge）流程与 `wx-accounts` 响应契约；`#3243` 展示规则本身；`#3487` 入口可见性与账密入口常显口径（保持）。
- 真机截图、预生产/生产部署与账号回执（D10，部署/验收侧人工执行）；不跑全量 Go 测试（批次 gate 承担）；不修改 `docs/evidence/**` 历史快照与生成物。

### Workload

- Size: L
- Basis: 跨仓 2 阶段：beaconiam 1 handler + 1 route 注册 + 1 新测试 + 1 文档；tuneloop 后端 2 生产文件 + 1 新 handler 文件 + 1 新测试 + 1 路由 + 2 文档；weapp 3 前端文件 + 2 新增 render 测试 + 5 份文档同步 + 1 证据 runner + 13 条证据行 + 1 持久 gate 报告；无 migration；跨仓依赖 beaconiam#583。
- Confidence: high

### Files（变更文件清单）

- `beaconiam/internal/auth/handler.go`
- `beaconiam/cmd/api/main.go`
- `beaconiam/internal/auth/handler_password_login_context_test.go`
- `beaconiam/docs/api.md`
- `backend/handlers/auth.go`
- `backend/handlers/auth_login_contexts_3565.go`
- `backend/handlers/auth_login_contexts_3565_test.go`
- `backend/services/iam.go`
- `backend/services/wx_auth_error.go`
- `backend/main.go`
- `frontend-mobile/src/pages-weapp/login/Login.jsx`
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`
- `frontend-mobile/src/utils/accountSelect.mjs`
- `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx`
- `scripts/verify-3565.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/account-select.md`
- `docs/topics/iam/iam-notes.md`
- `docs/evidence/3565/plan.md`
- `docs/evidence/3565/R1-iam-password-contexts.txt`
- `docs/evidence/3565/R2-iam-login-contexts.txt`
- `docs/evidence/3565/R3-login-password-selection.txt`
- `docs/evidence/3565/R4-login-select.txt`
- `docs/evidence/3565/R5-login-contexts.txt`
- `docs/evidence/3565/R6-login-password-ui.txt`
- `docs/evidence/3565/R7-account-select-pending.txt`
- `docs/evidence/3565/R8-account-select-switch.txt`
- `docs/evidence/3565/R9-eslint.txt`
- `docs/evidence/3565/R10-mobile-smoke.txt`
- `docs/evidence/3565/R11-weapp-build.txt`
- `docs/evidence/3565/R12-backend-build.txt`
- `docs/evidence/3565/R13-docs.txt`
- `docs/evidence/3565/evidence.json`
- `docs/evidence/3565/pre-ready-3565.json`

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3565.sh r1` | `docs/evidence/3565/R1-iam-password-contexts.txt` | exit 0；首行 provenance；beaconiam 定向测试（`-run 'TestPasswordLoginContext3565'`）输出 `IAM_MULTI_NEEDS_SELECTION=1`、`IAM_MULTI_NO_ACCESS_TOKEN=1`、`IAM_MULTI_ORG_CONTEXTS=3`、`IAM_MULTI_CUSTOMER_CONTEXT=1`、`IAM_SELECT_ORG_OID_MATCH=1`、`IAM_SELECT_ORG_ROLE_STAFF=1`、`IAM_SELECT_ORG_FN_ROLES_NONEMPTY=1`、`IAM_SELECT_CUSTOMER_TID_EMPTY=1`、`IAM_EXCHANGE_REUSE_400=1`、`IAM_NON_MEMBER_403=1`、`IAM_SINGLE_ORG_DIRECT=1`、`IAM_PURE_CUSTOMER_DIRECT=1`、`IAM_PHONE_IDENTIFIER_OK=1`；末行 `RESULT: PASS` | `IAM_MULTI_NEEDS_SELECTION=1`、`IAM_MULTI_NO_ACCESS_TOKEN=1`、`IAM_MULTI_ORG_CONTEXTS=3`、`IAM_MULTI_CUSTOMER_CONTEXT=1`、`IAM_SELECT_ORG_OID_MATCH=1`、`IAM_SELECT_ORG_ROLE_STAFF=1`、`IAM_SELECT_ORG_FN_ROLES_NONEMPTY=1`、`IAM_SELECT_CUSTOMER_TID_EMPTY=1`、`IAM_EXCHANGE_REUSE_400=1`、`IAM_NON_MEMBER_403=1`、`IAM_SINGLE_ORG_DIRECT=1`、`IAM_PURE_CUSTOMER_DIRECT=1`、`IAM_PHONE_IDENTIFIER_OK=1` | 多组织仍返回空上下文 access_token → `IAM_MULTI_NEEDS_SELECTION` 或 `IAM_MULTI_NO_ACCESS_TOKEN` 取 0；选择 org 的 oid/role 不匹配 → `IAM_SELECT_ORG_OID_MATCH` 或 `IAM_SELECT_ORG_ROLE_STAFF` 取 0；重用 exchange_token 被接受 → `IAM_EXCHANGE_REUSE_400` 取 0；单组织返回选择页 → `IAM_SINGLE_ORG_DIRECT` 取 0；手机号登录失败 → `IAM_PHONE_IDENTIFIER_OK` 取 0 | dev |
| R2 | `bash scripts/verify-3565.sh r2` | `docs/evidence/3565/R2-iam-login-contexts.txt` | exit 0；首行 provenance；beaconiam 定向测试输出 `IAM_LOGIN_CONTEXTS_200=1`、`IAM_LOGIN_CONTEXTS_ORG_COUNT=3`、`IAM_LOGIN_CONTEXTS_CUSTOMER=1`、`IAM_LOGIN_CONTEXTS_ANON_401=1`；末行 `RESULT: PASS` | `IAM_LOGIN_CONTEXTS_200=1`、`IAM_LOGIN_CONTEXTS_ORG_COUNT=3`、`IAM_LOGIN_CONTEXTS_CUSTOMER=1`、`IAM_LOGIN_CONTEXTS_ANON_401=1` | 少顾客上下文或组织数错 → `IAM_LOGIN_CONTEXTS_ORG_COUNT` 或 `IAM_LOGIN_CONTEXTS_CUSTOMER` 失配；匿名放行 → `IAM_LOGIN_CONTEXTS_ANON_401` 取 0 | dev |
| R3 | `bash scripts/verify-3565.sh r3` | `docs/evidence/3565/R3-login-password-selection.txt` | exit 0；首行 provenance；tuneloop 定向测试 `PostLogin`（httptest + fake IAM）输出 `POSTLOGIN_NEEDS_SELECTION=1`、`POSTLOGIN_EXCHANGE_TOKEN_PRESENT=1`、`POSTLOGIN_NO_ACCESS_TOKEN=1`、`POSTLOGIN_ORG_FIRST=1`、`POSTLOGIN_CUSTOMER_LAST=1`、`POSTLOGIN_ROLE_BADGES=1`、`POSTLOGIN_NO_COOKIE=1`、`POSTLOGIN_SINGLE_TOKEN_UNCHANGED=1`；末行 `RESULT: PASS` | `POSTLOGIN_NEEDS_SELECTION=1`、`POSTLOGIN_EXCHANGE_TOKEN_PRESENT=1`、`POSTLOGIN_NO_ACCESS_TOKEN=1`、`POSTLOGIN_ORG_FIRST=1`、`POSTLOGIN_CUSTOMER_LAST=1`、`POSTLOGIN_ROLE_BADGES=1`、`POSTLOGIN_NO_COOKIE=1`、`POSTLOGIN_SINGLE_TOKEN_UNCHANGED=1` | 多上下文返回 access_token 或写 cookie → `POSTLOGIN_NO_ACCESS_TOKEN` 或 `POSTLOGIN_NO_COOKIE` 取 0；顾客排在组织前 → `POSTLOGIN_ORG_FIRST` 或 `POSTLOGIN_CUSTOMER_LAST` 取 0；缺 role_badges → `POSTLOGIN_ROLE_BADGES` 取 0；单 token 响应被改坏 → `POSTLOGIN_SINGLE_TOKEN_UNCHANGED` 取 0 | dev |
| R4 | `bash scripts/verify-3565.sh r4` | `docs/evidence/3565/R4-login-select.txt` | exit 0；首行 provenance；tuneloop 定向测试 `PostLoginSelect`（双模式 + 错误映射）输出 `LOGIN_SELECT_EXCHANGE_OK=1`、`LOGIN_SELECT_TOKEN_SET=1`、`LOGIN_SELECT_EXPIRED_40110=1`、`LOGIN_SELECT_BEARER_ORG_OK=1`、`LOGIN_SELECT_BEARER_CUSTOMER_CLIENT=1`、`LOGIN_SELECT_ANON_40104=1`、`LOGIN_SELECT_NON_MEMBER_403=1`；末行 `RESULT: PASS` | `LOGIN_SELECT_EXCHANGE_OK=1`、`LOGIN_SELECT_TOKEN_SET=1`、`LOGIN_SELECT_EXPIRED_40110=1`、`LOGIN_SELECT_BEARER_ORG_OK=1`、`LOGIN_SELECT_BEARER_CUSTOMER_CLIENT=1`、`LOGIN_SELECT_ANON_40104=1`、`LOGIN_SELECT_NON_MEMBER_403=1` | 过期 exchange_token 未映射 401/40110 → `LOGIN_SELECT_EXPIRED_40110` 取 0；customer 切换未带 `_wechat` client_id → `LOGIN_SELECT_BEARER_CUSTOMER_CLIENT` 取 0；匿名或非成员被放行 → `LOGIN_SELECT_ANON_40104` 或 `LOGIN_SELECT_NON_MEMBER_403` 取 0 | dev |
| R5 | `bash scripts/verify-3565.sh r5` | `docs/evidence/3565/R5-login-contexts.txt` | exit 0；首行 provenance；tuneloop 定向测试 `LoginContexts` 输出 `LOGIN_CONTEXTS_200=1`、`LOGIN_CONTEXTS_ORG_COUNT=3`、`LOGIN_CONTEXTS_CUSTOMER=1`、`LOGIN_CONTEXTS_ROLE_BADGES=1`、`LOGIN_CONTEXTS_ANON_40104=1`、`LOGIN_CONTEXTS_FORWARDS_BEARER=1`；末行 `RESULT: PASS` | `LOGIN_CONTEXTS_200=1`、`LOGIN_CONTEXTS_ORG_COUNT=3`、`LOGIN_CONTEXTS_CUSTOMER=1`、`LOGIN_CONTEXTS_ROLE_BADGES=1`、`LOGIN_CONTEXTS_ANON_40104=1`、`LOGIN_CONTEXTS_FORWARDS_BEARER=1` | 未转发 bearer 或上下文未富化 → `LOGIN_CONTEXTS_FORWARDS_BEARER` 或 `LOGIN_CONTEXTS_ROLE_BADGES` 取 0；匿名可查 → `LOGIN_CONTEXTS_ANON_40104` 取 0 | dev |
| R6 | `bash scripts/verify-3565.sh r6` | `docs/evidence/3565/R6-login-password-ui.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R6 '` + `render(` + `fireEvent` + `screen` 断言，输出 `LOGIN_NEEDS_SELECTION_NO_TOKEN=1`、`LOGIN_PENDING_SAVED=1`、`LOGIN_NAVIGATE_ACCOUNT_SELECT=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_DIRECT_CONTEXT_SAVED=1`、`LOGIN_PLACEHOLDER_USERNAME=1`；末行 `RESULT: PASS` | `LOGIN_NEEDS_SELECTION_NO_TOKEN=1`、`LOGIN_PENDING_SAVED=1`、`LOGIN_NAVIGATE_ACCOUNT_SELECT=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_DIRECT_CONTEXT_SAVED=1`、`LOGIN_PLACEHOLDER_USERNAME=1` | needs_context_selection 仍写 token → `LOGIN_NEEDS_SELECTION_NO_TOKEN` 取 0；未存 pending 或未导航 → `LOGIN_PENDING_SAVED` 或 `LOGIN_NAVIGATE_ACCOUNT_SELECT` 取 0；直接登未写 login_context → `LOGIN_DIRECT_CONTEXT_SAVED` 取 0；占位缺用户名 → `LOGIN_PLACEHOLDER_USERNAME` 取 0 | dev |
| R7 | `bash scripts/verify-3565.sh r7` | `docs/evidence/3565/R7-account-select-pending.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R7 '` + `render(` + `fireEvent` + `screen` 断言，输出 `PENDING_RENDERS_ORG_COUNT=3`、`PENDING_CUSTOMER_ROW=1`、`PENDING_CLICK_ORG_LOGIN_SELECT=1`、`PENDING_STAFF_TOKEN_STORED=1`、`PENDING_LOGIN_CONTEXT_ORG=1`、`PENDING_LOGIN_CONTEXTS_SAVED=1`、`PENDING_CLEARED=1`、`PENDING_NO_WX_ACCOUNTS_CALL=1`、`PENDING_EXPIRED_MESSAGE=1`；末行 `RESULT: PASS` | `PENDING_RENDERS_ORG_COUNT=3`、`PENDING_CUSTOMER_ROW=1`、`PENDING_CLICK_ORG_LOGIN_SELECT=1`、`PENDING_STAFF_TOKEN_STORED=1`、`PENDING_LOGIN_CONTEXT_ORG=1`、`PENDING_LOGIN_CONTEXTS_SAVED=1`、`PENDING_CLEARED=1`、`PENDING_NO_WX_ACCOUNTS_CALL=1`、`PENDING_EXPIRED_MESSAGE=1` | 未渲染 3 org/顾客行 → 对应计数失配；点击未调 login-select 或未存 STAFF token → `PENDING_CLICK_ORG_LOGIN_SELECT` 或 `PENDING_STAFF_TOKEN_STORED` 取 0；未清 pending 或调了 wx-accounts → `PENDING_CLEARED` 或 `PENDING_NO_WX_ACCOUNTS_CALL` 取 0；40110 无提示 → `PENDING_EXPIRED_MESSAGE` 取 0 | dev |
| R8 | `bash scripts/verify-3565.sh r8` | `docs/evidence/3565/R8-account-select-switch.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R8 '` + `render(` + `fireEvent` + `screen` 断言，输出 `SWITCH_CURRENT_CONTEXTS_FETCHED=1`、`SWITCH_CURRENT_ORG_COUNT=3`、`SWITCH_WX_DISTINCT_SECTION=1`、`SWITCH_WX_SAME_USER_HIDDEN=1`、`SWITCH_CLICK_ORG_LOGIN_SELECT=1`、`SWITCH_CLICK_WX_SELECT=1`；末行 `RESULT: PASS` | `SWITCH_CURRENT_CONTEXTS_FETCHED=1`、`SWITCH_CURRENT_ORG_COUNT=3`、`SWITCH_WX_DISTINCT_SECTION=1`、`SWITCH_WX_SAME_USER_HIDDEN=1`、`SWITCH_CLICK_ORG_LOGIN_SELECT=1`、`SWITCH_CLICK_WX_SELECT=1` | 恢复旧逻辑只渲染 wx 顾客 → `SWITCH_CURRENT_ORG_COUNT` 或 `SWITCH_WX_DISTINCT_SECTION` 取 0；未隐藏同 user 微信区 → `SWITCH_WX_SAME_USER_HIDDEN` 取 0；当前 org 点击走错端点 → `SWITCH_CLICK_ORG_LOGIN_SELECT` 取 0；微信项未走 wx-login-select → `SWITCH_CLICK_WX_SELECT` 取 0 | dev |
| R9 | `bash scripts/verify-3565.sh r9` | `docs/evidence/3565/R9-eslint.txt` | exit 0；首行 provenance；Node 22 对 3 个前端源码文件运行 `npx eslint`，输出 `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3`；末行 `RESULT: PASS` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3` | 未定义变量/漏 import → `LINT_NO_UNDEF` 非 0；lint 文件数少于 3 → `LINT_FILES` 不等于 3 | dev |
| R10 | `bash scripts/verify-3565.sh r10` | `docs/evidence/3565/R10-mobile-smoke.txt` | exit 0；首行 provenance；Node 22 `npm run smoke` 输出 `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0` | 任一既有或新增 smoke 失败 → `SMOKE_EXIT` 非 0；新用例未被扫描 → `SMOKE_PASSED_FILES_POSITIVE` 取 0；汇总出现 failed → `SMOKE_FAILED_TOKENS` 非 0 | dev |
| R11 | `bash scripts/verify-3565.sh r11` | `docs/evidence/3565/R11-weapp-build.txt` | exit 0；首行 provenance；清空 `dist-weapp` 后 Node 22 `npm run build:weapp`（heavy-run host 锁）并探针输出 `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0`；末行 `RESULT: PASS` | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0` | 构建失败或复用旧 dist → `WEAPP_BUILD_EXIT` 或 `WEAPP_PAGES_JS` 失配；wxml 出现原生 HTML 标签 → `WEAPP_NATIVE_HTML_WXML` 非 0 | dev |
| R12 | `bash scripts/verify-3565.sh r12` | `docs/evidence/3565/R12-backend-build.txt` | exit 0；首行 provenance；`cd backend && go build ./...` 与 backend 定向测试（`-run 3565` 过滤），输出 `BACKEND_BUILD_EXIT=0`、`BACKEND_TESTS_FAIL=0`、`BACKEND_TESTS_RUN_POSITIVE=1`；末行 `RESULT: PASS` | `BACKEND_BUILD_EXIT=0`、`BACKEND_TESTS_FAIL=0`、`BACKEND_TESTS_RUN_POSITIVE=1` | 编译失败 → `BACKEND_BUILD_EXIT` 非 0；定向测试 FAIL → `BACKEND_TESTS_FAIL` 非 0；未实际运行测试 → `BACKEND_TESTS_RUN_POSITIVE` 取 0 | dev |
| R13 | `bash scripts/verify-3565.sh r13` | `docs/evidence/3565/R13-docs.txt` | exit 0；首行 provenance；四份 tuneloop 文档 + beaconiam api.md 锚点与旧口径清零输出 `DOC_API_LOGIN_SELECT=1`、`DOC_API_LOGIN_CONTEXTS=1`、`DOC_UI_PASSWORD_SELECTION=1`、`DOC_UI_SWITCH_CURRENT=1`、`DOC_CASE_PASSWORD_SELECTION=1`、`DOC_IAM_IDENTIFIER=1`、`DOC_OLD_WX_ONLY_ABSENT=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=2`；末行 `RESULT: PASS` | `DOC_API_LOGIN_SELECT=1`、`DOC_API_LOGIN_CONTEXTS=1`、`DOC_UI_PASSWORD_SELECTION=1`、`DOC_UI_SWITCH_CURRENT=1`、`DOC_CASE_PASSWORD_SELECTION=1`、`DOC_IAM_IDENTIFIER=1`、`DOC_OLD_WX_ONLY_ABSENT=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=2` | 任一文档未同步 → 对应 `DOC_*` 取 0；旧「切换页只显示微信绑定顾客」口径残留 → `DOC_OLD_WX_ONLY_ABSENT` 取 0；新小节引用未注册 tuneloop 端点 → `DOC_ENDPOINT_UNKNOWN` 非 0 或 `DOC_ENDPOINT_SECTION_TOTAL` 失配 | dev |

*Model: DeepSeek V4.1 Flash 1214*

