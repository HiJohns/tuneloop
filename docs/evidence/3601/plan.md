## Accepted Plan (Rev 2)

Issue: #3601 — [Bug][P1] 密码登录多登录点账号未出现登录点选择；「切换登录点」显示微信绑定账号（测试1211）的顾客上下文
Checks-Index: v1
Tags: bug, code:go, code:js, ui, scope:mobile

> Rev 2（plan_gap 补遗）：仅在 `### Files` 增列既有夹具 `frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx` 与 `frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`（各仅新增清理共享 `token` 前置，不改既有断言）；实现范围、Verification Matrix、Evidence Contract 不变。
>
> [Core Update Required] `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/account-select.md` 需补充本次错误态与跨账号显示口径（见 `## Core Update`）。
>
> 分析基线：`origin/develop` @ `ff7f830be`（只读核对，未修改任何业务代码）。
>
> selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo" --files "frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx,frontend-mobile/src/pages-weapp/login/Login.jsx,backend/handlers/auth.go,backend/handlers/auth_login_contexts_3565.go,frontend-mobile/src/utils/accountSelect.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/account-select.md,scripts/verify-3601.sh" --list`
> → `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` 记入 D7；`WARN:CHECK_CAP` 丢弃的模块未读取，按内联最小步骤执行：
> UI 可达性由 R2–R5 的 jsdom `render(` + `fireEvent` + `screen` 承担；端点存在性由 R9 的 `api-endpoint-check.sh --check` 承担。
> 重命令（Go test/build、vitest / eslint / build:weapp）全部留给 `/work` 在 heavy worker 执行；本分析只用只读命令，未运行 build/test/lint，未创建 worktree。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | tuneloop 预生产后端 build `5cc399c36`（version 1.0.136）已包含 #3565：`PostLogin` 收到 `NeedsContextSelection` 返回 `needs_context_selection + contexts + exchange_token`（不签 token） | `backend/handlers/auth.go:452-467`；`git merge-base --is-ancestor 2525734a 5cc399c36` 返回 0 |
| 2 | beaconiam `origin/main` 已合并 #583（`02b872410045ca4cefdeaa17279b784f8d917a99`）：password grant 多上下文返回 `needs_context_selection/exchange_token/contexts`，并新增 login-contexts/password-login-select；但该能力依赖**预生产部署到位** | beaconiam `internal/auth/handler.go`（`HandlePasswordLoginSelect`/`HandleLoginContexts`）、`internal/auth/login_contexts.go`；`gh issue view 583 --repo HiJohns/beaconiam` |
| 3 | #3565 处于 `status:waitForConfirm`，其人力验收清单仍未勾选「beaconiam#583(02b8724) 须先部署预生产，再部署 tuneloop 1.0.2525734a30de；真机复测 weapp 多组织账密登录与切换登录点」；若预生产 IAM 仍是旧版，password grant 会用 `resolveUserOrg` 对多关系返回空上下文并直签 `role=USER/oid/tid` 空的 token（现象=直接以顾客进入），且 `GET /api/auth/login-contexts` 404 | `gh issue view 3565`；本单正文 Owner 实测记录 |
| 4 | `AccountSelect` 已登录模式调用 `GET /api/auth/login-contexts`，但失败/非 200/网络异常时静默 `catch`，随后仍调用 `GET /api/auth/wx-accounts`，并以 `showCurrentSection = currentPoints.length > 0` 为假回落把微信 openid 绑定账号（如测试1211）当成唯一登录点列表显示 —— 即 Bug 2「不得显示另一个账号上下文」的直接代码缺口 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:135-186,80-92,470-485` |
| 5 | `AccountSelect` 未读取路由 `mode=pwd-select`：`Login.jsx` 导航带 `?mode=pwd-select`，但 `pwd_login_pending` 缺失/损坏时页面直接 `removeItem` 后落入已登录/微信绑定列表（同样可能显示别的账号）；应显示明确失效态并可返回登录 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:105-120`；`frontend-mobile/src/pages-weapp/login/Login.jsx:76-84` |
| 6 | 已登录且当前账号与微信绑定账号为不同 user_id 时，页面只显示分区标题「当前微信绑定账号」，没有明确提示「这是别的账号，切换将改变登录身份」；同 user_id 隐藏逻辑已存在（R8 已覆盖） | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:80-92,480-484` |
| 7 | `Login.jsx` 账密 pending 分支与直接 token 分支未清理 `wx_accounts_prefetched` / `wx_login_token` 等旧微信登录残留；直接 token 分支未清理旧 `login_contexts`；`needs_context_selection` 响应若结构损坏（空 contexts/exchange_token）仍会写入 pending 并跳转 | `frontend-mobile/src/pages-weapp/login/Login.jsx:66-120`；`frontend-mobile/src/utils/accountSelect.mjs:132-169` |
| 8 | `PostLogin` 在 IAM 返回 200 但既非 `NeedsContextSelection` 又无 `access_token`（异常/版本不匹配）时会继续 `setAuthCookies` 并返回 200 空 token（静默失败）；`PostRegister` 已有 `tokenResp == nil || AccessToken == ""` 显式 500 守卫，二者不对称 | `backend/handlers/auth.go:454-486` 对比 `backend/handlers/auth.go:596-616` |
| 9 | 登录点派生权威（#491 B5）跳过 `member` 关系：`linwx1978@163.com` 的 5 条活跃关系里 `卡丹萨 bd6bfa4b` 为 `member` 且 `functional_roles=[]`（零权限影子），不是可登录点；正确显示应为 3 个组织 + 顾客 = 4 个登录点（与 wx-accounts 同源） | beaconiam `internal/auth/login_contexts.go:28-69`；本单正文 IAM 关系表 |
| 10 | 已注册 tuneloop 端点（`scripts/api-endpoint-check.sh --extract` 核对）：`POST /api/auth/login`、`POST /api/auth/login-select`、`GET /api/auth/login-contexts`、`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select` 均存在 | `backend/main.go:187-191,751-752` |

## 变更设计（实现前锁定）

### Phase A — 前端：失败隔离与明确口径（`AccountSelect.jsx`）

1. **读取路由模式**：页面初始化时通过 `Taro.getCurrentInstance()?.router?.params?.mode` 读取 `mode`（weapp 生产入口真实参数；jsdom 通过 URL query 驱动）。
2. **`mode=pwd-select` 且 pending 缺失/损坏**：
   - `session.pwd_login_pending` 缺失、JSON 损坏、`parsePwdLoginPending` 返回 null 时，**不**落入 token/wx-accounts 分支，不调用 `/auth/login-contexts` 与 `/auth/wx-accounts`；清理坏 pending；
   - 渲染明确失效态：文案 `登录选择已失效，请返回重新登录` + 按钮 `返回登录`（`Taro.redirectTo({ url: '/pages-weapp/login/index' })`）；保留页面返回入口不白屏。
3. **已登录模式（有 token 且无 pending） authoritative current contexts**：
   - 新增状态：`currentLoaded` / `currentError` / `reloadNonce`。
   - 请求 `GET /api/auth/login-contexts`：成功（`code===20000` 且 `Array.isArray(data.contexts)`）→ `currentLoaded=true`，`currentError=''`，记录 `currentUserId` 与 `currentPoints`；
   - 失败（HTTP 非 2xx / 非 20000 / 网络异常 / 响应缺 contexts）→ `currentLoaded=false`，`currentError='无法加载当前账号登录点，请重试'`；**不调用** `GET /api/auth/wx-accounts`，`accounts=[]`，不渲染任何其他账号登录点；渲染错误态（错误文案 + `重试` 按钮，点击 `reloadNonce+1` 重新拉取当前账号上下文；重试成功恢复正常页面）。
   - 成功后才按既有逻辑加载 wx 绑定账号作为**次要分区**；wx 请求失败不覆盖当前账号列表（当前列表仍显示，仅不展示微信分区）。
4. **当前账号列表与微信分区口径**：
   - `showCurrentSection = currentLoaded`；列表为空时显示 `当前账号暂无可用登录点`（不回落 wx 列表）。
   - `wxVisibleAccounts` 仍按 `user_id !== currentUserId` 过滤（同 user_id 不重复展示）；不同 user_id 时保留精确标题 `当前微信绑定账号`，并新增提示文案 `该微信绑定账号与当前登录账号不同，切换后将使用该账号登录`。
   - 保留既有当前账号点击（bearer `POST /api/auth/login-select {context}`）与微信分区点击（`POST /api/auth/wx-login-select {exchange_token, context}`）路径不变。
5. **账密面板 pending 分支**：`needs_context_selection` 解析成功写入 pending 时同步清理 `wx_accounts_prefetched` 与 `wx_login_token`（避免旧微信残留），其余行为与 #3565 R7 一致。

### Phase B — 前端：登录页 pending/直登状态卫生（`Login.jsx`）

1. **`needs_context_selection` 分支**：
   - 导入 `parsePwdLoginPending`；先以 `{exchange_token,user_id,contexts}` 调 `parsePwdLoginPending` 校验，返回 null（空 exchange_token / contexts 非非空数组）时：不写 pending、不跳转，`dialog.toast('登录信息不完整，请重试')` 并结束 loading；
   - 校验通过后：清理 `wx_accounts_prefetched`、`wx_login_token`，写入 `pwd_login_pending` 并回读确认 `parsePwdLoginPending(session.getItem('pwd_login_pending'))` 非空；回读失败不跳转并 toast 明确错误；
   - 导航 `/pages-weapp/account-select/index?mode=pwd-select` 保持不变，不写 token。
2. **直接 token 分支**：保持写 token/expiry/refresh（set-or-clear）/login_context；同步清理旧账号残留 `wx_accounts_prefetched`、`wx_login_token`、`login_contexts`（旧账号上下文列表不跨账号继承）；`pwd_login_pending` 清理保持不变。
3. **占位/协议/微信登录入口**：不改。微信登录 `handleWxLogin` 路径不改（回归由既有 smoke 覆盖）。

### Phase C — 后端：空 token 守卫（`backend/handlers/auth.go`）

1. `PostLogin` 在 `NeedsContextSelection` 分支之后、`setAuthCookies` 之前增加显式失败守卫：
   - `if tokenResp == nil || strings.TrimSpace(tokenResp.AccessToken) == ""` → `log.Printf("[Login] IAM returned empty access token without context selection identifier=%q", req.Identifier)` + `c.JSON(http.StatusBadGateway, gin.H{"code": 50001, "message": "登录服务暂不可用，请稍后重试"})` + return（不写 cookie、不返回成功）。
   - 不改变 `NeedsContextSelection`、单上下文 token、错误映射、频控成功记录语义；与 `PostRegister` 既有空 token 守卫对称。

### Phase D — 文档同步（Core Update，见下表）

### Phase E — 测试

1. 新增 `frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx`（jsdom `render(` + `fireEvent` + `screen`）：
   - `R2 `：已登录 token，`/auth/login-contexts` 失败（HTTP 500 或网络错误），`/auth/wx-accounts` 若被调用将返回 userB 顾客；断言出现 `无法加载当前账号登录点，请重试` 与 `重试`，`/auth/wx-accounts` **未被调用**、页面不含 userB 顾客/`当前账号登录点` 行；点击 `重试` 后第二次返回 3 组织 + 顾客，断言渲染 3 个组织名且错误消失；
   - `R3 `：URL `?mode=pwd-select` 且无 `pwd_login_pending`；以及 pending JSON 损坏的场景；断言显示 `登录选择已失效，请返回重新登录`、未调用 `/auth/wx-accounts`、未渲染其他账号顾客；点击 `返回登录` 调 `Taro.redirectTo` 至 `/pages-weapp/login/index`；坏 pending 被清理；
   - `R4 `：已登录 userA（3 组织 + 顾客），wx 绑定 userB 顾客：断言当前账号组织行 3 个、标题 `当前微信绑定账号` 存在、提示 `该微信绑定账号与当前登录账号不同，切换后将使用该账号登录` 存在、微信顾客行可点击并走 `/auth/wx-login-select`；同 user_id 场景断言无提示且微信分区隐藏（与 #3565 R8 兼容）。
2. 新增 `frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx`：
   - `R5 `：needs_context_selection 前预置旧 `wx_accounts_prefetched`/`wx_login_token`，提交后断言两键被清、pending 写入、跳转 account-select；空 contexts 的 selection 响应断言不写 pending、不跳转、`dialog.toast` 被调用；直接 `access_token` 场景预置旧 `login_contexts`/`wx_accounts_prefetched`/`wx_login_token`，断言 token 写入且三键被清。
3. 新增 `backend/handlers/auth_login_contexts_3601_test.go`：
   - `TestPostLoginEmptyToken3601`：fake IAM `/api/v1/auth/token` 对 control 用户返回有效 access_token，对 malformed 用户返回 HTTP 200 `{}`；断言 malformed 返回 HTTP 502、`code=50001`、`Set-Cookie` 为空、body 无 `access_token`；control 返回 200 且 token 存在（保证守卫不误伤正常单上下文）。
4. 既有 #3565 测试（`account-select-3565.test.jsx`、`login-password-3565.test.jsx`、`auth_login_contexts_3565_test.go`）必须保持通过（`npm run smoke` 与 R1 定向测试覆盖），不得改坏 R6/R7/R8 的既有断言。

### 部署前置（非代码，验收侧）

本单两个现场现象的第一前置是**预生产部署版本**：beaconiam 预生产必须部署含 #583 `02b872410045ca4cefdeaa17279b784f8d917a99` 的构建，再部署含本次 tuneloop 修复的构建；weapp 体验版必须由含本次修复的构建重新生成并上传，且「我的」页底部版本号 `v1.0.<短码>` 为修复后短码。未满足该前置时，旧 IAM 会继续对多关系账号用 `resolveUserOrg` 直签空上下文顾客 token、且 `/api/v1/auth/login-contexts` 404，旧小程序也无法处理 `needs_context_selection`。该前置属 `ops`/人工真机验收（见 D1/Out of Scope），不得用代码单测伪造通过。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | `#### 账密登录多上下文响应（#3565）` 只写 selection/单 token；未写 IAM 返回 200 但空 token 的失败语义 | 补充：`POST /api/auth/login` 在 IAM 响应既非 `needs_context_selection` 又无 `access_token`（异常/版本不匹配）时返回 `502 / 50001`、不写 cookie、不返回空 token；强调 `member` 零权限关系不进入登录点 | API 失败契约变化，防静默空 token；前端/审计直接依赖 |
| `docs/spec/ui/ui.md` | §2.24 #3565 段只描述成功路径；未定义已登录 `login-contexts` 失败、`mode=pwd-select` pending 缺失/损坏、微信绑定不同账号提示 | 补充三条 UI 契约：① 已登录当前账号登录点加载失败显示「无法加载当前账号登录点，请重试」+「重试」，**不回落**渲染微信绑定账号列表；② `?mode=pwd-select` 且 pending 缺失/损坏显示「登录选择已失效，请返回重新登录」+「返回登录」，不调用 `wx-accounts`；③ 微信绑定账号与当前账号不同时保留「当前微信绑定账号」分区并显示「该微信绑定账号与当前登录账号不同，切换后将使用该账号登录」；并注明 `member` 关系不是登录点（linwx1978 正确为 3 组织 + 顾客 = 4 个登录点） | UI 规格是可达性/验收依据；不改会出现「失败静默显示别的账号」无规格约束 |
| `docs/cases/account-select.md` | P-05 仅记录 #3565 成功路径（pending 选择 + 已登录分区） | 在「账户列表页」补充错误态用例：当前账号加载失败不显示其他账号、重试恢复；pending 缺失/损坏失效态与返回登录；微信绑定不同账号提示；标注 `member` 影子关系不显示（4 个登录点口径） | 用例验收口径与代码/测试同步，防旧断言或人工验收按「5 个登录点」误判 |

## Dependencies

none

### 依赖与关联说明

- 关联（不阻塞同仓实现）：#3565（已实现账密多上下文选择/切换并处于验收态，本单补失败隔离、pending 失效态、跨账号提示与空 token 守卫）；beaconiam #583 已在 `origin/main` 实现，本单不修改 beaconiam 代码，部署前置见 D1。
- 跨仓部署顺序：beaconiam 预生产（含 `02b8724`）→ tuneloop 预生产（含本单修复）→ weapp 体验版重新构建上传；顺序不可颠倒。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | Bug 1：`linwx1978@163.com` 密码登录后未出现登录点选择，直接以顾客进入；Bug 2：个人中心「切换登录点」显示微信绑定账号 测试1211 的顾客上下文 |
| trigger | Bug 1：多关系账号 + 预生产 IAM 未部署 #583（旧 `resolveUserOrg` 空上下文直签）且旧 weapp 不识别 selection；Bug 2：页面在 `login-contexts` 失败/404 时静默 `catch` 并回落 `wx-accounts`（openid 绑定账号），或 `mode=pwd-select` pending 缺失时落入 wx 列表 |
| root cause | 第一根因是预生产 IAM/小程序版本未按 #3565 部署清单更新；代码层缺口：已登录当前账号上下文失败无显式错误态且回落其他账号、pending 缺失无失效态、跨账号分区无提示、`PostLogin` 对 IAM 空 token 静默 200、Login 直登不清旧微信/上下文残留 |
| test blind spot | #3565 R8 只测 `login-contexts` 成功返回场景，无失败/404 不回落断言；无 `mode=pwd-select` pending 缺失/损坏断言；无「不同账号提示」断言；`PostLogin` 无「IAM 200 空 token → 502 不写 cookie」断言；`Login` 无 stale key 清理断言 |
| same-class paths | `AccountSelect` 未登录模式与已登录模式共用同一 `contextItems`/`showWxSection` 回落表达式；`AccountSelect.handlePwdLogin` pending 分支与 `Login.handleIAMLogin` pending 分支共用 pending 存储；`PostRegister` 已有空 token 守卫可作为 `PostLogin` 对称参照；`WxLogin`/`wx-login-select` 不经过本单新分支（保持回归） |
| fix layer | 前端 `AccountSelect.jsx`（失败隔离/失效态/跨账号提示）、`Login.jsx`（pending 校验 + stale key 清理）；后端 `auth.go`（PostLogin 空 token 502 守卫）；文档同步；部署前置由 ops/验收执行（不写代码兜底） |
| red-green | 修前：R2 失败态下页面调用 `wx-accounts` 并渲染 顾客 → `CURRENT_FAIL_NO_WX_CALL=0`/`CURRENT_FAIL_NO_OTHER_ACCOUNT=0`；R3 `?mode=pwd-select` 无 pending 落入 wx 列表 → `PWD_MODE_MISSING_NO_WX_CALL=0`；R4 无不同账号提示 → `WX_DIFF_WARNING_SHOWN=0`；R1 fake IAM 空 token 返回 200 → `EMPTY_TOKEN_502=0`；修后全转绿，负例保持拒绝 |
| prevention | 新 jsdom 测试固定失败态/失效态/跨账号提示与既有成功路径双跑；后端空 token 守卫测试与正常 token 对照；文档写死错误文案与 `member` 排除口径；验收侧先核对预生产 IAM 版本与 weapp 版本号再复测 |
| domain semantics authority | `target_semantics`：登录点集合由 beaconiam `BuildLoginContexts`/`DeriveLoginContexts` 单点派生（非 `member` active 关系 + 顾客角色），`member` 零权限影子不是登录点；前端不另拼 label/排序，不本地伪造上下文 |
| blast radius | 仅 weapp 登录点选择页/登录页的账密与切换分支 + tuneloop `POST /api/auth/login` 空 token 失败路径；不改变 wx 登录/绑定/合并、不改变 IAM 接口、不改变 PC/H5 OAuth 与 H5 占位页 |
| rollback | 回退 3 个源文件与 2 个新测试/文档即可；无 DB schema/迁移、无持久化协议变化；空 token 守卫失败时前端保持原「登录失败」体感但不再假成功 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端空 token 守卫 + build | `backend/handlers/auth.go`、`backend/handlers/auth_login_contexts_3601_test.go` | `POST /api/auth/login`（fake IAM httptest） | IAM 200 `{}`（无 selection 无 access_token）；对照正常单上下文 token | 后端（httptest） | malformed 返回 502 `code=50001`、不写 Set-Cookie、body 无 access_token；control 200 正常 token；`go build ./...` 通过 | `bash scripts/verify-3601.sh r1` → `docs/evidence/3601/R1-backend-empty-token-guard.txt` |
| R2 已登录当前账号加载失败不回落 + 重试 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx` | `/pages-weapp/account-select/index`（jsdom render + fireEvent + screen） | 有 token；`/auth/login-contexts` 失败/非 200；wx-accounts 若被调用会返回 userB 顾客；随后重试成功 | weapp（jsdom） | 显示 `无法加载当前账号登录点，请重试` 与 `重试`；未调用 `/auth/wx-accounts`、不渲染 userB 顾客；点击重试后渲染 3 个当前账号组织且错误消失 | `bash scripts/verify-3601.sh r2` → `docs/evidence/3601/R2-current-load-failure.txt` |
| R3 `mode=pwd-select` pending 缺失/损坏失效态 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx` | `/pages-weapp/account-select/index?mode=pwd-select`（jsdom render + fireEvent + screen） | URL 带 `mode=pwd-select` 且 pending 缺失或 JSON 损坏；wx-accounts 若被调用会返回顾客 | weapp（jsdom） | 显示 `登录选择已失效，请返回重新登录`；未调用 `/auth/wx-accounts`、不渲染其他账号顾客；坏 pending 被清理；点击 `返回登录` 调 `Taro.redirectTo` 至 `/pages-weapp/login/index` | `bash scripts/verify-3601.sh r3` → `docs/evidence/3601/R3-pending-missing-state.txt` |
| R4 微信绑定不同账号提示 + 当前账号主区 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx` | `/pages-weapp/account-select/index`（jsdom render + fireEvent + screen） | 已登录 userA（3 组织+顾客）；wx 绑定 userB 顾客；对照同 user_id | weapp（jsdom） | 当前账号 3 组织显示；标题 `当前微信绑定账号` 与提示 `该微信绑定账号与当前登录账号不同，切换后将使用该账号登录` 同时存在；微信顾客点击走 `/auth/wx-login-select`；同 user_id 隐藏微信分区且无提示 | `bash scripts/verify-3601.sh r4` → `docs/evidence/3601/R4-wx-account-disclosure.txt` |
| R5 登录页 pending 校验与 stale 清理 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx` | `/pages-weapp/login/index`（jsdom render + fireEvent + screen） | selection 响应（合法/空 contexts）；直接 access_token；预置旧 `wx_accounts_prefetched`/`wx_login_token`/`login_contexts` | weapp（jsdom） | 合法 selection：清理 wx 残留、写 pending、跳转 account-select 且不写 token；非法 selection：不写 pending、不跳转、toast 错误；直接 token：写 token 并清理三类旧残留 | `bash scripts/verify-3601.sh r5` → `docs/evidence/3601/R5-login-stale-state.txt` |
| R6 前端源码 ESLint | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` | Node 22 `npx eslint` 两文件 | 修后源码 | 前端静态检查 | exit 0；no-undef 计数 0；文件数 2 | `bash scripts/verify-3601.sh r6` → `docs/evidence/3601/R6-eslint.txt` |
| R7 移动端全量 page-smoke 回归 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/pages-weapp/login/Login.jsx` | Node 22 `npm run smoke`（含 #3565 与新 3601 jsdom render 用例） | 修后 frontend-mobile | 移动端 jsdom 回归 | exit 0；至少 1 个 test file passed；无 failed 汇总 | `bash scripts/verify-3601.sh r7` → `docs/evidence/3601/R7-mobile-smoke.txt` |
| R8 weapp fresh 构建 + 原生标签探针 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/pages-weapp/login/Login.jsx` | Node 22 `npm run build:weapp` + wxml 探针 | 清空 `frontend-mobile/dist-weapp` 后 fresh build | weapp 构建 | exit 0；login 与 account-select 产物 JS 存在（2）；非 `base.wxml` 的 wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3601.sh r8` → `docs/evidence/3601/R8-weapp-build.txt` |
| R9 文档同步 + 端点契约 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/account-select.md` | grep 锚点 + `scripts/api-endpoint-check.sh --check` 抽 `#### 账密登录多上下文响应` 到 `### 2.3` 小节 | 修后三文档 | 文档/契约 | 新错误态/提示/`member` 排除锚点命中（6 项为 1）；小节端点检查 `UNKNOWN=0` 且 `TOTAL=4` | `bash scripts/verify-3601.sh r9` → `docs/evidence/3601/R9-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | httptest fake IAM：`/api/v1/auth/token` 对 malformed 用户返回 200 `{}`，对 control 用户返回有效 access_token；`POST /api/auth/login` body `{identifier,password}` | `AuthHandler.PostLogin`（Gin httptest） | `docs/evidence/3601/R1-backend-empty-token-guard.txt` | `BACKEND_BUILD_EXIT=0`、`EMPTY_TOKEN_TESTS_FAIL=0`、`EMPTY_TOKEN_502=1`、`EMPTY_TOKEN_CODE_50001=1`、`EMPTY_TOKEN_NO_COOKIE=1`、`EMPTY_TOKEN_CONTROL_OK=1` | malformed 仍 200 或写 cookie → `EMPTY_TOKEN_502`/`EMPTY_TOKEN_NO_COOKIE` 取 0；正常单 token 被误拒 → `EMPTY_TOKEN_CONTROL_OK` 取 0；编译/测试失败 → `BACKEND_BUILD_EXIT` 非 0 或 `EMPTY_TOKEN_TESTS_FAIL` 非 0 |
| R2 | jsdom localStorage token=userA staffToken；fetch `/auth/login-contexts` 第一次返回 HTTP 500，第二次返回 userA 3 组织+顾客；`/auth/wx-accounts` 若调用返回 userB 顾客 | `render(<AccountSelect />)` + `waitFor` + `fireEvent.click(重试)` + `screen` | `docs/evidence/3601/R2-current-load-failure.txt` | `CURRENT_FAIL_ERROR_SHOWN=1`、`CURRENT_FAIL_NO_WX_CALL=1`、`CURRENT_FAIL_NO_OTHER_ACCOUNT=1`、`CURRENT_RETRY_RECOVERED=1`、`CURRENT_RETRY_ORG_COUNT=3` | 失败时调用 wx-accounts 或渲染 userB 顾客 → `CURRENT_FAIL_NO_WX_CALL` 或 `CURRENT_FAIL_NO_OTHER_ACCOUNT` 取 0；无错误文案/重试无效 → `CURRENT_FAIL_ERROR_SHOWN` 或 `CURRENT_RETRY_RECOVERED` 取 0；重试后组织数非 3 → `CURRENT_RETRY_ORG_COUNT` 失配 |
| R3 | jsdom `window.history` URL `/pages-weapp/account-select/index?mode=pwd-select`；fixture A 无 pending；fixture B `pwd_login_pending='{bad'`（损坏）；wx-accounts 若调用返回 userB 顾客 | `render(<AccountSelect />)` + `fireEvent.click(返回登录)` + `screen` | `docs/evidence/3601/R3-pending-missing-state.txt` | `PWD_MODE_MISSING_EXPIRED_SHOWN=1`、`PWD_MODE_MISSING_NO_WX_CALL=1`、`PWD_MODE_MISSING_NO_OTHER_ACCOUNT=1`、`PWD_MODE_INVALID_PENDING_CLEARED=1`、`PWD_MODE_BACK_TO_LOGIN=1` | 缺失/损坏时落入 wx 列表或渲染顾客 → `PWD_MODE_MISSING_NO_WX_CALL` 或 `PWD_MODE_MISSING_NO_OTHER_ACCOUNT` 取 0；无失效文案/坏 pending 未清/返回登录不跳转 → 对应 token 取 0 |
| R4 | jsdom 已登录 userA；`/auth/login-contexts` 返回 3 组织 + 顾客；fixture A wx-accounts userB 顾客；fixture B wx-accounts userA | `render(<AccountSelect />)` + `fireEvent.click(顾客)` + `screen` | `docs/evidence/3601/R4-wx-account-disclosure.txt` | `WX_DIFF_CURRENT_ORG_COUNT=3`、`WX_DIFF_SECTION_TITLE=1`、`WX_DIFF_WARNING_SHOWN=1`、`WX_DIFF_WX_CUSTOMER_ROW=1`、`WX_DIFF_WX_CLICK_ENDPOINT=1`、`WX_SAME_HIDDEN_NO_HINT=1` | 不同账号无提示 → `WX_DIFF_WARNING_SHOWN` 取 0；当前组织未显示/微信点击端点错误 → `WX_DIFF_CURRENT_ORG_COUNT` 或 `WX_DIFF_WX_CLICK_ENDPOINT` 取 0；同 user_id 仍显示微信分区/提示 → `WX_SAME_HIDDEN_NO_HINT` 取 0 |
| R5 | jsdom Login + mock `/auth/login`：fixture A needs_context_selection（合法 4 contexts）；fixture B needs_context_selection（contexts=[]）；fixture C 直接 access_token；预置旧 `wx_accounts_prefetched`/`wx_login_token`/`login_contexts` | `render(<Login />)` + `fireEvent.click(登录)` + `screen` + mock `Taro.redirectTo` | `docs/evidence/3601/R5-login-stale-state.txt` | `LOGIN_PENDING_CLEARS_WX_PREFETCH=1`、`LOGIN_INVALID_PENDING_BLOCKED=1`、`LOGIN_DIRECT_CLEARS_STALE_CONTEXTS=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_PENDING_NO_TOKEN=1` | 合法 selection 未清 wx 残留/未存 pending/写了 token → 对应 token 取 0；非法 selection 写了 pending 或跳转 → `LOGIN_INVALID_PENDING_BLOCKED` 取 0；直登未清旧上下文或未存 token → `LOGIN_DIRECT_CLEARS_STALE_CONTEXTS`/`LOGIN_DIRECT_TOKEN_OK` 取 0 |
| R6 | 修后两个前端源码文件 + Node 22 | `npx eslint <两文件> -f json` | `docs/evidence/3601/R6-eslint.txt` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=2` | no-undef > 0 → `LINT_NO_UNDEF` 非 0；文件缺失 → `LINT_FILES` 小于 2 |
| R7 | 修后 frontend-mobile 全量 page-smoke（含 #3565/3601 用例） | Node 22 `npm run smoke` | `docs/evidence/3601/R7-mobile-smoke.txt` | `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0` | 任一 smoke 失败 → `SMOKE_EXIT` 非 0；未发现测试文件 → `SMOKE_PASSED_FILES_POSITIVE` 取 0；汇总 failed → `SMOKE_FAILED_TOKENS` 非 0 |
| R8 | 清空后 fresh `frontend-mobile/dist-weapp` + Node 22 | `npm run build:weapp` + wxml 探针 | `docs/evidence/3601/R8-weapp-build.txt` | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0` | 构建失败/产物 JS 缺失 → `WEAPP_BUILD_EXIT` 非 0 或 `WEAPP_PAGES_JS` 失配；wxml 原生 HTML → `WEAPP_NATIVE_HTML_WXML` 非 0 |
| R9 | 修后 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/account-select.md` | grep 锚点 + `api-endpoint-check.sh --check` 抽小节 | `docs/evidence/3601/R9-docs.txt` | `DOC_API_EMPTY_TOKEN_502=1`、`DOC_UI_CURRENT_FAIL_NO_FALLBACK=1`、`DOC_UI_PWD_MODE_EXPIRED=1`、`DOC_UI_WX_DIFF_HINT=1`、`DOC_UI_MEMBER_NOT_LOGIN_POINT=1`、`DOC_CASE_ERROR_STATES=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=4` | 任一锚点缺失 → 对应 `DOC_*` 取 0；api 小节含未注册 tuneloop 端点 → `DOC_ENDPOINT_UNKNOWN` 非 0 或 `TOTAL` 失配 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3601/R1-backend-empty-token-guard.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R2-current-load-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R3-pending-missing-state.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R4-wx-account-disclosure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R5-login-stale-state.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R6-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R7-mobile-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R8-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3601/R9-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**
  - 源码现状（只读 `origin/develop` @ `ff7f830be`）：`backend/handlers/auth.go:452-486`（PostLogin 无空 token 守卫）、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:80-120,135-186,470-485`（login-contexts 失败静默回落 wx、无 mode 判断）、`frontend-mobile/src/pages-weapp/login/Login.jsx:66-120`（pending 未校验/未清 stale）、`frontend-mobile/src/utils/accountSelect.mjs:132-169`（`parsePwdLoginPending` 已存在可直接复用）。
  - 端点注册表（`bash scripts/api-endpoint-check.sh --extract`）：`POST /api/auth/login`、`POST /api/auth/login-select`、`GET /api/auth/login-contexts`、`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select` 均已在 `backend/main.go` 注册；R9 抽取 `docs/spec/api/api.md` 的 `#### 账密登录多上下文响应（#3565）` 到 `### 2.3` 小节，当前只含 4 个已注册端点（`TOTAL=4 UNKNOWN=0`）。
  - 身份/登录点派生权威（只读 beaconiam）：`internal/auth/login_contexts.go:28-69`（跳过 `member` 关系；顾客角色追加顾客上下文）、`internal/auth/handler.go:1203-1307`（password-login-select / login-contexts）、`internal/auth/handler.go:2038-2160`（select-org 切换）；beaconiam `origin/main` 含 #583 提交 `02b872410045ca4cefdeaa17279b784f8d917a99`。
  - 部署侧证据：`gh issue view 3565` 显示 `status:waitForConfirm` 且人力验收清单未勾选「beaconiam#583(02b8724) 先部署预生产 + weapp 重新构建上传 + 真机复测」；本单正文记录预生产 tuneloop build `5cc399c36`（1.0.136）已含 #3565。
- **差异核对**
  - 本单正文「5 个登录点」包含 `卡丹萨 bd6bfa4b member []` 零权限影子关系；按 #491 B5 / #583 派生该关系不进入可登录上下文，实际应为 3 组织 + 顾客 = **4** 个登录点；本计划以 `target_semantics`（共享派生权威）为准，文档同步标注，避免验收按 5 误判。
  - 当前 `Login` 直登分支未清 `login_contexts`/`wx_accounts_prefetched`/`wx_login_token`，与 `docs/cases/account-select.md` 既有「账密登录成功后清除旧 `login_contexts`、预取与 wx_login_token」描述不一致，本单同批修复。
- **损坏输入拒绝**：`pwd_login_pending` 非 JSON / 缺 `exchange_token` / `contexts` 为空或非数组 → `parsePwdLoginPending` 返回 null，页面进入失效态不渲染其他账号；IAM 200 空 token → 502/50001 不写 cookie；前端登录失败/网络错误保留既有 toast。
- **工具盲区**：分析阶段未运行任何 build/test/lint/worktree；跨仓预生产部署/真机复测、weapp 体验版上传与版本号回执无法在轻量分析侧验证，列入 D1/Out of Scope，由 `/work` 之后的验收/ops 人工执行；`frontend-pc`/H5 不受影响未运行；全量 Go 测试由批次 gate 承担（本单只跑 `go build ./...` + 定向 `TestPostLoginEmptyToken3601`）。
- **类型/字段核对**：新增状态均为前端局部 `useState`（`currentLoaded`/`currentError`/`reloadNonce`），不改 API 响应字段、不改数据库/模型/迁移；`PostLogin` 仅新增 502/50001 分支，沿用既有错误消息文案。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 部署前置（Bug 1 第一根因） | ops / Owner 验收 | 预生产 beaconiam 必须部署含 #583 `02b872410045ca4cefdeaa17279b784f8d917a99` 的构建；预生产 tuneloop 必须部署含本单修复的构建；weapp 体验版必须由含本单修复的构建重新生成并上传，真机「我的」页底部版本号为修复后短码；验收时先用 `linwx1978@163.com` 复测 1→2→3（选择卡丹萨西铁营进入员工视图；切换登录点显示当前账号 3 组织 + 顾客；微信登录/单上下文账密回归） | 未部署时旧 IAM 继续直签空上下文顾客 token（Bug 1）且 `/api/v1/auth/login-contexts` 404（Bug 2），本单代码只保证失败不静默显示其他账号；不得用单测替代预生产真机验收，也不得在 `work` 内伪造预生产版本证据 |
| D2 登录点口径权威 | Architect | `target_semantics`：登录点集合唯一由 beaconiam `BuildLoginContexts`/`DeriveLoginContexts` 派生（非 `member` active 组织关系 + 持有 customer 角色时追加顾客）；`member` 零权限影子关系不是登录点，`linwx1978` 显示 3 组织 + 顾客 = 4 个；前端只消费服务端 `contexts[]` | 若验收要求显示 `member` 影子为第 5 个登录点 → 需另立 IAM 规格 Issue 修改共享派生，本单不改 IAM，阻塞当前实现范围 |
| D3 失败隔离语义（Bug 2 代码缺口） | Architect | 已登录模式 `GET /api/auth/login-contexts` 失败 → 显示 `无法加载当前账号登录点，请重试` + `重试`（不发 wx-accounts、不渲染其他账号）；`mode=pwd-select` 且 pending 缺失/损坏 → 显示 `登录选择已失效，请返回重新登录` + `返回登录`（不发 wx-accounts）；不得在任一失败路径展示其他 user_id 的登录点作为当前列表 | 若失败仍回落 wx 列表 → 违反本单「至少不得显示另一个账号上下文」，R2/R3 判红 |
| D4 跨账号提示口径 | Architect | 当前账号上下文成功加载后，若微信 openid 绑定账号 user_id 不同，保留 `当前微信绑定账号` 分区标题 + 新增提示 `该微信绑定账号与当前登录账号不同，切换后将使用该账号登录`；同 user_id 不重复展示且无提示；点击路径保持 `POST /api/auth/wx-login-select` | 未加提示 → R4 `WX_DIFF_WARNING_SHOWN=0` 判红；若隐藏不同账号分区 → 破坏 #3565 R8 既有断言 |
| D5 空 token 守卫范围 | Architect | 仅 `PostLogin` 在 `NeedsContextSelection=false` 且空 `AccessToken` 时返回 `502/50001` 并跳过 cookie；`NeedsContextSelection=true` 行为不变、`PostRegister` 既有守卫不变、`VerifyPassword` 只看 err 不变；不新增校验 IAM 版本/外部探测 | 扩大为版本探测或改 IAM 契约 → 超范围需另立 Issue；若直接放行空 token → R1 判红 |
| D6 静态证据豁免 | Architect | 本单无静态豁免：R2–R5 均为 jsdom `render(` + `fireEvent` + `screen` 证据；R6/R7/R8/R9 为构建/lint/smoke/文档静态行，不承载交互语义 | 若审计要求 R6–R9 进 DOM 包装 → 记验收缺口另议；当前口径锁定 |
| D7 选择器标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签非检查模块；`WARN:CHECK_CAP` 丢弃模块未读取，按内联最小步骤执行（UI 可达性由 R2–R5 jsdom 承担；端点由 R9 api-endpoint-check 承担）；`docs/topics/iam/iam.md` 为跨仓 symlink 不本地修改 | 已记录，不静默忽略 |

## Out of Scope

- 不修改 beaconiam 代码：密码多上下文与 login-contexts/select-org 能力已在 `origin/main` #583 实现；本单只做 tuneloop 前端失败隔离/提示/状态卫生与后端空 token 守卫。
- 不修改微信 openid 绑定数据（`wx_user_bindings`）：Owner 已在预生产完成现场还原；代码不新增数据修复/重绑流程，不改变 `wx-bind`/`wx-merge` 语义与 UI。
- 不修改 `POST /api/auth/wx-login-select`、`POST /api/auth/wx-login`、`POST /api/auth/login-select`、`GET /api/auth/login-contexts` 的成功路径响应契约与 #3243 label/排序/role_badges 展示契约；不改 IAM 端点与 password grant 契约。
- PC OAuth/H5 登录与 H5 `/account-select` 占位页（H5 仍走 IAM OAuth）不改；`frontend-pc` 不运行。
- 预生产/生产部署执行、weapp 体验版上传与微信后台操作、真机截图/账号回执（D1，ops/人工验收）不在 `/work` 代码证据范围；不把未执行的部署写成已完成。
- 不跑全量 Go 测试（批次 gate 承担）；不修改 `docs/evidence/**` 历史快照与生成物。

### Workload

- Size: L
- Basis: 3 个源码文件（2 前端 + 1 后端）+ 3 个新增定向测试 + 2 个既有 page-smoke 夹具（仅清理共享 token 前置，不改既有断言）+ 3 份文档同步 + 1 个证据 runner + 9 条证据行 + 1 份持久 pre-ready 报告；无 migration/DB；跨仓部署前置为人工验收（非代码）。
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`
- `frontend-mobile/src/pages-weapp/login/Login.jsx`
- `backend/handlers/auth.go`
- `frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx`
- `frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-select-2849.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-select-3243.test.jsx`
- `backend/handlers/auth_login_contexts_3601_test.go`
- `scripts/verify-3601.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/account-select.md`
- `docs/evidence/3601/plan.md`
- `docs/evidence/3601/R1-backend-empty-token-guard.txt`
- `docs/evidence/3601/R2-current-load-failure.txt`
- `docs/evidence/3601/R3-pending-missing-state.txt`
- `docs/evidence/3601/R4-wx-account-disclosure.txt`
- `docs/evidence/3601/R5-login-stale-state.txt`
- `docs/evidence/3601/R6-eslint.txt`
- `docs/evidence/3601/R7-mobile-smoke.txt`
- `docs/evidence/3601/R8-weapp-build.txt`
- `docs/evidence/3601/R9-docs.txt`
- `docs/evidence/3601/evidence.json`
- `docs/evidence/3601/pre-ready-3601.json`

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3601.sh r1` | `docs/evidence/3601/R1-backend-empty-token-guard.txt` | exit 0；首行 provenance；`go build ./...` 与定向测试（`-run '^TestPostLoginEmptyToken3601$'`）输出 `BACKEND_BUILD_EXIT=0`、`EMPTY_TOKEN_TESTS_FAIL=0`、`EMPTY_TOKEN_502=1`、`EMPTY_TOKEN_CODE_50001=1`、`EMPTY_TOKEN_NO_COOKIE=1`、`EMPTY_TOKEN_CONTROL_OK=1`；末行 `RESULT: PASS` | `BACKEND_BUILD_EXIT=0`、`EMPTY_TOKEN_TESTS_FAIL=0`、`EMPTY_TOKEN_502=1`、`EMPTY_TOKEN_CODE_50001=1`、`EMPTY_TOKEN_NO_COOKIE=1`、`EMPTY_TOKEN_CONTROL_OK=1` | malformed 仍返回 200 或写 cookie → `EMPTY_TOKEN_502` 或 `EMPTY_TOKEN_NO_COOKIE` 取 0；正常单 token 被拒 → `EMPTY_TOKEN_CONTROL_OK` 取 0；编译/测试失败 → `BACKEND_BUILD_EXIT`/`EMPTY_TOKEN_TESTS_FAIL` 非 0 | dev |
| R2 | `bash scripts/verify-3601.sh r2` | `docs/evidence/3601/R2-current-load-failure.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R2 '` + jsdom render + fireEvent + screen 断言输出 `CURRENT_FAIL_ERROR_SHOWN=1`、`CURRENT_FAIL_NO_WX_CALL=1`、`CURRENT_FAIL_NO_OTHER_ACCOUNT=1`、`CURRENT_RETRY_RECOVERED=1`、`CURRENT_RETRY_ORG_COUNT=3`；末行 `RESULT: PASS` | `CURRENT_FAIL_ERROR_SHOWN=1`、`CURRENT_FAIL_NO_WX_CALL=1`、`CURRENT_FAIL_NO_OTHER_ACCOUNT=1`、`CURRENT_RETRY_RECOVERED=1`、`CURRENT_RETRY_ORG_COUNT=3` | 失败时调 wx-accounts 或渲染其他账号顾客 → `CURRENT_FAIL_NO_WX_CALL`/`CURRENT_FAIL_NO_OTHER_ACCOUNT` 取 0；无错误文案或重试不恢复 → `CURRENT_FAIL_ERROR_SHOWN`/`CURRENT_RETRY_RECOVERED` 取 0；组织数非 3 → `CURRENT_RETRY_ORG_COUNT` 失配 | dev |
| R3 | `bash scripts/verify-3601.sh r3` | `docs/evidence/3601/R3-pending-missing-state.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R3 '` + jsdom render + fireEvent + screen 断言输出 `PWD_MODE_MISSING_EXPIRED_SHOWN=1`、`PWD_MODE_MISSING_NO_WX_CALL=1`、`PWD_MODE_MISSING_NO_OTHER_ACCOUNT=1`、`PWD_MODE_INVALID_PENDING_CLEARED=1`、`PWD_MODE_BACK_TO_LOGIN=1`；末行 `RESULT: PASS` | `PWD_MODE_MISSING_EXPIRED_SHOWN=1`、`PWD_MODE_MISSING_NO_WX_CALL=1`、`PWD_MODE_MISSING_NO_OTHER_ACCOUNT=1`、`PWD_MODE_INVALID_PENDING_CLEARED=1`、`PWD_MODE_BACK_TO_LOGIN=1` | 缺失/损坏时落入 wx 列表或渲染其他账号顾客 → `PWD_MODE_MISSING_NO_WX_CALL` 或 `PWD_MODE_MISSING_NO_OTHER_ACCOUNT` 取 0；无失效文案/坏 pending 未清/未跳转登录 → 对应 token 取 0 | dev |
| R4 | `bash scripts/verify-3601.sh r4` | `docs/evidence/3601/R4-wx-account-disclosure.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R4 '` + jsdom render + fireEvent + screen 断言输出 `WX_DIFF_CURRENT_ORG_COUNT=3`、`WX_DIFF_SECTION_TITLE=1`、`WX_DIFF_WARNING_SHOWN=1`、`WX_DIFF_WX_CUSTOMER_ROW=1`、`WX_DIFF_WX_CLICK_ENDPOINT=1`、`WX_SAME_HIDDEN_NO_HINT=1`；末行 `RESULT: PASS` | `WX_DIFF_CURRENT_ORG_COUNT=3`、`WX_DIFF_SECTION_TITLE=1`、`WX_DIFF_WARNING_SHOWN=1`、`WX_DIFF_WX_CUSTOMER_ROW=1`、`WX_DIFF_WX_CLICK_ENDPOINT=1`、`WX_SAME_HIDDEN_NO_HINT=1` | 不同账号缺提示 → `WX_DIFF_WARNING_SHOWN` 取 0；当前组织未显示/微信点击未走 wx-login-select → `WX_DIFF_CURRENT_ORG_COUNT` 或 `WX_DIFF_WX_CLICK_ENDPOINT` 取 0；同 user_id 仍显示分区或提示 → `WX_SAME_HIDDEN_NO_HINT` 取 0 | dev |
| R5 | `bash scripts/verify-3601.sh r5` | `docs/evidence/3601/R5-login-stale-state.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R5 '` + jsdom render + fireEvent + screen 断言输出 `LOGIN_PENDING_CLEARS_WX_PREFETCH=1`、`LOGIN_INVALID_PENDING_BLOCKED=1`、`LOGIN_DIRECT_CLEARS_STALE_CONTEXTS=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_PENDING_NO_TOKEN=1`；末行 `RESULT: PASS` | `LOGIN_PENDING_CLEARS_WX_PREFETCH=1`、`LOGIN_INVALID_PENDING_BLOCKED=1`、`LOGIN_DIRECT_CLEARS_STALE_CONTEXTS=1`、`LOGIN_DIRECT_TOKEN_OK=1`、`LOGIN_PENDING_NO_TOKEN=1` | 合法 selection 未清 wx 残留或写了 token → `LOGIN_PENDING_CLEARS_WX_PREFETCH`/`LOGIN_PENDING_NO_TOKEN` 取 0；非法 selection 写 pending/跳转 → `LOGIN_INVALID_PENDING_BLOCKED` 取 0；直登未清旧上下文或未存 token → 对应 token 取 0 | dev |
| R6 | `bash scripts/verify-3601.sh r6` | `docs/evidence/3601/R6-eslint.txt` | exit 0；首行 provenance；Node 22 对 2 个前端源码文件运行 `npx eslint`，输出 `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=2`；末行 `RESULT: PASS` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=2` | no-undef > 0 → `LINT_NO_UNDEF` 非 0；文件缺失 → `LINT_FILES` 小于 2 | dev |
| R7 | `bash scripts/verify-3601.sh r7` | `docs/evidence/3601/R7-mobile-smoke.txt` | exit 0；首行 provenance；Node 22 `npm run smoke`（含 jsdom render 用例）输出 `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0` | 任一 smoke 失败 → `SMOKE_EXIT` 非 0；未扫到测试文件 → `SMOKE_PASSED_FILES_POSITIVE` 取 0；汇总 failed → `SMOKE_FAILED_TOKENS` 非 0 | dev |
| R8 | `bash scripts/verify-3601.sh r8` | `docs/evidence/3601/R8-weapp-build.txt` | exit 0；首行 provenance；清空 `dist-weapp` 后 Node 22 `npm run build:weapp` + wxml 探针输出 `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0`；末行 `RESULT: PASS` | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0` | 构建失败或产物 JS 缺失 → `WEAPP_BUILD_EXIT` 非 0 或 `WEAPP_PAGES_JS` 失配；wxml 原生 HTML → `WEAPP_NATIVE_HTML_WXML` 非 0 | dev |
| R9 | `bash scripts/verify-3601.sh r9` | `docs/evidence/3601/R9-docs.txt` | exit 0；首行 provenance；三文档锚点 + 小节端点检查输出 `DOC_API_EMPTY_TOKEN_502=1`、`DOC_UI_CURRENT_FAIL_NO_FALLBACK=1`、`DOC_UI_PWD_MODE_EXPIRED=1`、`DOC_UI_WX_DIFF_HINT=1`、`DOC_UI_MEMBER_NOT_LOGIN_POINT=1`、`DOC_CASE_ERROR_STATES=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=4`；末行 `RESULT: PASS` | `DOC_API_EMPTY_TOKEN_502=1`、`DOC_UI_CURRENT_FAIL_NO_FALLBACK=1`、`DOC_UI_PWD_MODE_EXPIRED=1`、`DOC_UI_WX_DIFF_HINT=1`、`DOC_UI_MEMBER_NOT_LOGIN_POINT=1`、`DOC_CASE_ERROR_STATES=1`、`DOC_ENDPOINT_UNKNOWN=0`、`DOC_ENDPOINT_SECTION_TOTAL=4` | 任一文档未同步 → 对应 `DOC_*` 取 0；api 小节含未注册 tuneloop 端点 → `DOC_ENDPOINT_UNKNOWN` 非 0 或 `TOTAL` 失配 | dev |

*Model: DeepSeek V4.1 Flash 1214*


