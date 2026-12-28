## Accepted Plan (Rev 2)

Issue: #3792 — [Follow-up of #3601] [Enhancement][H5] 引入与小程序一致的“切换登录点”入口
Checks-Index: v1
Tags: enhancement, code:js, ui, scope:mobile, h5, doc

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,h5,frontend" --files "frontend-mobile/src/pages/Profile.jsx,frontend-mobile/src/pages/AccountSelect.jsx,frontend-mobile/src/pages/account-select/index.tsx,frontend-mobile/src/utils/accountSelect.mjs,frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG h5`、`WARN:CHECK_UNKNOWN_TAG frontend`（性质/平台标签，不是 checks 模块；登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`；H5 页面控件/切换由 R1–R4 的 jsdom `render(` / `fireEvent` / `screen` 承担，`api-path-check` 只核对既有端点（无新增/修改 API），`frontend-diag` 无 JS 运行时错误/白屏诉求（根因是能力缺口不是崩溃），无新增 locale/export/section 体系。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh`）；未运行 `go` / `node` / `npm` / `eslint` / `vitest` / `vite build` / 全量 pre-ready，未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 的近期上下文（#3487/#3601 等登录点相关记录，无与 #3792 冲突结论）。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md` 的 H5「切换登录点」入口与 H5 登录点选择页口径，并同步 `docs/spec/api/api.md`、`docs/cases/h5-weapp-differences.md`（A23 修订 + 新增 A37）、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md`；详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `6e1cb140e`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | H5 个人中心（`pages/Profile.jsx`）头部只有「退出登录」，没有「切换登录点」；页面只拉 `/users/me`、未读/角色/订单角标，不读取当前账号登录点 | `frontend-mobile/src/pages/Profile.jsx:292-359` | 本单主缺口：需按多登录点显示入口并导航 `/account-select` |
| F2 | H5 `/account-select` 路由存在但页面是占位符「请使用网页版登录 / 微信账户切换仅在小程序中支持」，并直接跳首页 | `frontend-mobile/src/pages/account-select/index.tsx:1-31`；`frontend-mobile/src/App-H5.jsx:288` | 需替换为真实 H5 当前账号登录点选择页 |
| F3 | 登录点展示/排序/当前徽标的共享纯函数已存在且 weapp 正在使用：`buildLoginPoints`、`sortLoginPoints`、`currentLoginPointKey`、`isCurrentLoginPoint`（支持 `user_id` 隔离）；服务端返回的 `contexts[].label` / `role_badges` / `rank` 是唯一展示口径 | `frontend-mobile/src/utils/accountSelect.mjs:54-145`；`docs/spec/ui/ui.md:2062-2080` | H5 复用共享纯函数，不自拼 label/排序 |
| F4 | 后端既有端点已提供所需能力且无新增需求：`GET /api/auth/login-contexts`（Bearer → 当前账号 `user_id` + `contexts[]`）与 `POST /api/auth/login-select`（无 `exchange_token` 的已登录 bearer 模式 → IAM select-org 签发新上下文 token）；`docs/spec/api/api.md:784-821` 已定义响应与错误映射 | `backend/main.go:761-762`；`backend/handlers/auth_login_contexts_3565.go:57-135`；`backend/services/iam.go:431-496` | 只复用既有端点，不改后端/协议 |
| F5 | H5 OAuth 回调只写 token/refresh/user_info/permissions，不写 `login_context` / `login_contexts`；JWT claims 含 `oid` / `user_id` / `sub`，可用于兜底推导当前登录点 | `frontend-mobile/src/App-H5.jsx:204-229`；`frontend-mobile/src/services/api.js:575-618`；`frontend-mobile/src/platform/init.js:14-39` | H5 当前登录点徽标须有 claims 兜底，不依赖历史存储 |
| F6 | H5 刷新/角色/权限基础设施：`storeToken`（refresh set-or-clear）、`cachePermissions`、`eventBus`（H5 用 window 事件）、`hooks/useSiteRoles.js` 监听 `loginSuccess` 并按 token 缓存角色；`pages/Profile.jsx` 挂载拉 `/users/me` 与 `/site-members/me`，但 H5 Profile 未监听 `loginSuccess` | `frontend-mobile/src/platform/init.js:14-39`；`frontend-mobile/src/hooks/useSiteRoles.js:1-103`；`frontend-mobile/src/pages/Profile.jsx:185-319` | 切换后必须写 token/refresh、更新权限缓存、重置/刷新角色缓存并触发 `loginSuccess`，Profile 重取用户/登录点 |
| F7 | 规格/差异/用例当前口径：`ui.md` §2.6.4a 仅写 weapp 入口、§2.24 D6 写「PC 不做」且入口段只写 weapp；`h5-weapp-differences.md` A23 仍写「H5 无 `login_contexts`/切换登录点」；`account-select.md` / `profile.md` / `navigation.md` 仅描述 weapp 行为；`api.md` 未注明 H5 也复用 bearer 模式 | `docs/spec/ui/ui.md:1232-1239,2080-2094`；`docs/cases/h5-weapp-differences.md:49`；`docs/cases/account-select.md:200-227,274-294`；`docs/cases/profile.md:149`；`docs/cases/navigation.md:74`；`docs/spec/api/api.md:784-821` | 必须先同步文档（Core Update），并登记 H5↔weapp 可接受差异 A37 |
| F8 | 测试基线：`frontend-mobile/vitest.config.js`（jsdom，`@tarojs/components`→`src/taro-shim.js`、`@tarojs/taro`→`scripts/page-smoke/taro-stub.js`，include `scripts/page-smoke/**/*.test.jsx`）；已有登录点/Profile 回归 `account-select-2849/3243/3565/3601`、`account-switch-3487`、`cart-profile-scroll-3373`；H5 生产构建为 Vite `npm run build`（`dist/index.html`），weapp 构建 `npm run build:weapp` | `frontend-mobile/vitest.config.js:1-20`；`frontend-mobile/package.json:7-15`；`frontend-mobile/scripts/page-smoke/account-select-*.test.jsx` | 新增 `h5-account-switch-3792.test.jsx` 用真实 `render/fireEvent/screen`，并跑既有定向回归 + fresh 构建 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 验收要点 | 具体处置步骤 |
|---|---|
| H5 个人中心为多登录点账号增加「切换登录点」入口（与小程序位置/语义一致，单登录点/游客隐藏） | D1：`pages/Profile.jsx` 在「退出登录」旁新增「切换登录点」按钮；以 `GET /api/auth/login-contexts` 的 `contexts.length > 1` 为唯一显示门槛（游客/无 token 不请求；单登录点/请求失败隐藏，fail-closed）；点击 `navigate('/account-select')`。R1 用 jsdom 真实渲染断言多/单/游客/失败四态 |
| 打开 H5 登录点选择页，可选择已有登录点（如 `顾客 / 卡丹萨西铁营 / 海淀店`）并切换上下文，避免重复输入账号密码 | D2：替换 `/account-select` 占位符为 H5 真实页 `pages/AccountSelect.jsx`（薄壳 `pages/account-select/index.tsx`）：加载 `GET /api/auth/login-contexts`，复用共享纯函数 `buildLoginPoints`/`sortLoginPoints` 渲染「当前账号登录点」列表（服务端 label/role_badges/rank，当前项「当前登录点」徽标），点击非当前项调用 `POST /api/auth/login-select {context}`（apiFetch 自动带当前 Bearer token），成功后写新 token 并返回个人中心；不新增后端接口。R2/R3 渲染与真实请求断言 |
| 切换后刷新用户/权限/角色缓存，避免沿用旧登录点权限或会员展示 | D3：切换成功时 `storeToken(newToken, expires_in, refresh_token)`（refresh set-or-clear）、`cachePermissions(parseJWT(newToken))`、写 `login_context`（带 `user_id`）与 `login_contexts`、`resetSiteRolesCache()`、`eventBus.emit('loginSuccess')`、`navigate('/profile', { replace: true })`；Profile 监听 `loginSuccess` 并重取 `/users/me` 与登录点，`useSiteRoles` 按新 token 重取角色，`pages/Profile.jsx` 重挂载后重新渲染身份徽标/会员/金刚区。R4 端到端切换后断言 |
| 复用既有登录上下文接口 `/api/auth/login-contexts`、`/api/auth/login-select`，不新增后端接口 | D4：只调用既有 `GET /api/auth/login-contexts` 与 `POST /api/auth/login-select`；`api-path-check` 核对均为 `backend/main.go` 已注册；不改后端/中间件/IAM/测试；`api.md` 补充 H5 复用 bearer 模式说明 |
| 验收：多登录点 H5 可见入口并成功切换；单登录点/游客不显示；切换后权限/身份标识/会员展示与新登录点一致 | R1（入口四态）、R2（列表/切换/存储）、R3（失败重试/无 token 防护）、R4（Profile+AccountSelect 端到端切换后徽标/角色/会员/权限刷新）、R5（lint）、R6（定向回归）、R7（H5+weapp fresh 构建）、R8（文档同步）；负例均可证伪 |

## 变更设计（实现前锁定）

### D1 H5 个人中心入口（`frontend-mobile/src/pages/Profile.jsx`）

- 新增状态 `loginPointCount`；`fetchLoginPoints` 仅在 `getToken()` 存在且非游客（JWT `role !== 'GUEST'`）时调用 `GET /api/auth/login-contexts`（`apiFetch` 自动注入 Bearer）；仅当 `result.code === 20000 && Array.isArray(result.data?.contexts)` 时 `setLoginPointCount(result.data.contexts.length)`，其余/异常一律 `setLoginPointCount(0)`（fail-closed，不阻断 Profile 其它数据；不新增界面错误提示）。
- 入口显示唯一判定：`!isGuest && loginPointCount > 1`；游客/无 token/单登录点/加载中/请求失败均不显示。文案固定「切换登录点」（#3243 D6），位置与「退出登录」同一行、位于其右侧，样式与「退出登录」一致。
- 点击 `navigate('/account-select')`（H5 react-router 短路径）。
- 挂载时拉取一次；`useDidShow` 与 `eventBus.on('loginSuccess')` 时重新拉取登录点并刷新 `/users/me`（H5 从 `/account-select` 返回或 bfcache 返回时入口/身份不陈旧）；卸载/事件清理完整。
- 不读取 `localStorage.login_contexts` 作为入口门槛（H5 OAuth 首次登录可能没有该键；API 为唯一权威）。

### D2 H5 登录点选择页（新增 `frontend-mobile/src/pages/AccountSelect.jsx`，`frontend-mobile/src/pages/account-select/index.tsx` 薄壳）

- `pages/account-select/index.tsx` 由占位符改为 `export { default } from '../AccountSelect'`；H5 路由 `/account-select`（`App-H5.jsx:288`）保持不变；不修改 weapp `pages-weapp/account-select/AccountSelect.jsx`。
- 页面仅针对已登录当前账号：无 token 或游客（JWT `role === 'GUEST'`）时不调用任何 API，渲染「请先登录」+「返回登录」按钮（`navigate('/profile')`），不渲染其他账号/登录入口。
- 有 token 时：`apiFetch(`${env.apiBaseUrl}/auth/login-contexts`)`；成功条件严格为 `result.code === 20000 && Array.isArray(result.data?.contexts)`；`points = sortLoginPoints(buildLoginPoints([{ user_id: result.data.user_id, contexts: result.data.contexts }]))`（复用共享纯函数，不自拼 label/排序/徽标）；失败（HTTP 非 2xx、非 20000、网络异常、缺 `contexts`）→ 渲染「无法加载当前账号登录点，请重试」+「重试」按钮（点击重新拉取，成功后恢复列表；**不回落**渲染其它列表/其它账号）。
- 当前登录点：优先读取本地 `login_context`，仅当其 `user_id` 缺省或等于当前 `data.user_id` 时使用；缺失/跨账号/损坏时用 `loginContextFromClaims(parseJWT(token))` 兜底（`oid` 非空 → `org:oid`，否则 `customer:customer`，带 `user_id`）；`currentKey = currentLoginPointKey(ctx)`，行命中用 `isCurrentLoginPoint(item, currentKey)` 标「当前登录点」徽标与按钮「当前」（点击不发起请求）。
- 列表渲染：标题「选择登录点」、副标题「当前账号有 N 个登录点」、分区标题「当前账号登录点」；每行主文本只渲染 `item.label`（服务端值），副文本 `item.role_badges.join(' · ')`（缺失回退 `identityRoleText` / 顾客「顾客身份」），H5 使用 `View/Text` + `H5PageHeader`（标题「选择登录点」，返回 `navigate('/profile')`），不引入原生 HTML 交互标签。
- 点击非当前行：请求中该行按钮显示「登录中...」，并发点击守卫；`POST `${env.apiBaseUrl}/auth/login-select``（`apiFetch`，`method:'POST'`, body `{ context: item.context }`，自动带当前 `Authorization: Bearer <token>`）；成功条件 `result.code === 20000 && result.data?.access_token`；失败显示 `resolveErrorMessage(result, '登录失败，请重试')`（`dialog.toast`），保持当前页与 token 不变（401/40303/50001 文案来自统一解析层）。
- 不提供「当前微信绑定账号」分区、「用户名密码登录」、「注册为顾客」（H5 无微信 JSAPI 绑定登录语义；见 Decision Lock D2/Out of Scope）。

### D3 切换成功后的缓存刷新

- 成功时依次：`storeToken(data.access_token, data.expires_in || 3600, data.refresh_token)`（缺 refresh 时移除旧值，set-or-clear）；`cachePermissions(parseJWT(data.access_token))`；写 `login_context = { type: item.type, context: item.context, ...(item.user_id ? { user_id: item.user_id } : {}) }`；写 `login_contexts = points.map(p => ({ type: p.type, label: p.label }))`；`resetSiteRolesCache()`；`eventBus.emit('loginSuccess')`；`navigate('/profile', { replace: true })`。
- Profile：监听 `loginSuccess` 刷新 `/users/me` 与登录点；`useSiteRoles` 因 token 变化/事件刷新角色（`/site-members/me` 由新 token 请求）；Profile 重挂载后在 `useEffect` 拉 `/users/me`，身份徽标（`identityBadgeText`）、会员展示（`membership_level_*`）、金刚区（`myRoles`/`isStaff`）均由新上下文数据渲染，不沿用旧上下文。

### D4 共享纯函数扩展（`frontend-mobile/src/utils/accountSelect.mjs`）

- 新增 `loginContextFromClaims(claims)` 纯函数：输入 JWT claims 对象，返回 `{ type: 'org'|'customer', context: 'oid'|'customer', ...(user_id? {user_id}) }` 或 `null`（非法/空对象）；`user_id = String(claims.user_id || claims.sub || '')`，`oid = String(claims.oid || '').trim()`。不修改既有 `buildLoginPoints` / `sortLoginPoints` / `currentLoginPointKey` / `isCurrentLoginPoint` / pending 解析函数语义，weapp 行为不变。

### D5 文档与平台差异登记（Core Update 先行）

- `docs/spec/ui/ui.md`：§2.6.4a 新增 H5 入口行/说明（H5 仅当前账号多登录点显示、单登录点/游客/失败隐藏，跳 `/account-select`；weapp 保持 #3487 常显不变，差异引用 A37）；§2.24 新增「H5 当前账号登录点切换」段落（仅当前账号 `GET /api/auth/login-contexts` 列表、`POST /api/auth/login-select` bearer 切换、当前徽标/加载/失败重试/无 token 态、切换后刷新 token/权限/角色/用户缓存、无微信绑定分区与账密入口）。
- `docs/cases/h5-weapp-differences.md`：修订 A23（去掉「H5 无 `login_contexts`/切换登录点」，保留 H5 无多身份顾客徽标差异并关联 #3792）；新增 §2 行 `A37`（H5 入口仅多登录点 + H5 `/account-select` 仅当前账号登录点、无微信绑定分区/账密入口 vs weapp #3487/#3565 范围；机制差异、核心切换语义等价）。
- `docs/cases/account-select.md`：补充 H5 行为段落（`platform: [h5]`，`/account-select` 当前账号登录点、共享纯函数、当前徽标、失败重试、无 token、bearer `POST /api/auth/login-select {context}`、成功后 token/refresh/login_context/login_contexts/cachePermissions/loginSuccess/回 `/profile`；入口仅多登录点）；验收条款补 H5。
- `docs/cases/profile.md`：补充 H5 多登录点显示「切换登录点」、单/游客隐藏、切换后身份/权限/会员刷新口径。
- `docs/cases/navigation.md`：个人中心「切换登录点」条补 H5 条件与跳转 `/account-select`（多登录点；weapp #3487 常显）。
- `docs/spec/api/api.md`：在 `POST /api/auth/login-select` 与 `GET /api/auth/login-contexts` 小节补充 `#3792` H5 复用说明（H5 个人中心与 `/account-select` 使用既有 bearer 模式；无新端点/字段/错误码）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | §2.6.4a 仅 weapp 切换按钮；§2.24 D6 写 PC 不做、入口段只写 weapp 常显 | 增加 H5 入口可见条件（多登录点/游客与单点隐藏）与 H5 登录点选择页口径（当前账号、切换后缓存刷新、失败/无 token 态）；保留 weapp #3487 常显口径并指向 A37 | 核心 UI 规格必须覆盖新增 H5 交互与两端差异 |
| `docs/spec/api/api.md` | `login-select`/`login-contexts` 已定义 bearer 模式，未注明 H5 调用 | 补充 `#3792` H5 复用既有端点说明，不改请求/响应/错误码 | 标记 H5 消费方，防止误以为新增后端接口 |
| `docs/cases/account-select.md` | 仅 weapp 登录点选择页与入口 | 增加 H5 当前账号登录点页用例/行为与验收条款（入口仅多登录点） | 用例与规格同步 |
| `docs/cases/profile.md` | 切换登录点为「所有已登录非游客（含纯顾客）」，H5 未提及 | 补充 H5 多登录点条件、隐藏条件与切换后刷新 | 个人中心用例同步 |
| `docs/cases/navigation.md` | 仅写 #3487 常显条件 | 补充 H5 多登录点条件与 `/account-select` 跳转 | 导航说明同步 |
| `docs/cases/h5-weapp-differences.md` | A23 称「H5 无 `login_contexts`/切换登录点」；无登录点切换差异条目 | 修订 A23；新增 A37（H5 入口/选择页范围差异、机制差异、核心语义等价） | AGENTS.md 强制同步要求：不得静默引入未登记的平台差异 |

## Dependencies

none

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 个人中心「切换登录点」入口显隐与导航 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` | `/profile`（H5 `render(` + `fireEvent.click` + `screen`，MemoryRouter） | 多登录点（`contexts` 4 条）/ 单登录点（1 条）/ 游客无 token / `login-contexts` 失败 | H5（jsdom） | 多登录点显示「切换登录点」，点击导航 `/account-select`；单登录点、游客、请求失败均不显示入口 | `bash scripts/verify-3792.sh r1` → `docs/evidence/3792/R1-profile-entry.txt` |
| R2 H5 登录点选择页渲染与上下文切换 | `frontend-mobile/src/pages/AccountSelect.jsx`、`frontend-mobile/src/pages/account-select/index.tsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` | `/account-select`（H5 `render(` + `fireEvent.click` + `screen`） | 当前账号 4 登录点（3 组织 + 顾客），`login_context` 命中顾客 | H5（jsdom） | 按服务端 `rank`/label 渲染 4 行（组织在前顾客最后，当前项标「当前登录点」）；点击组织行发出 `POST /api/auth/login-select`（Bearer + `{context: org_id}`）；成功写新 access_token 并在响应缺 refresh_token 时清除旧 refresh_token（set-or-clear）、`login_context` 含 `user_id`、`login_contexts` 4 条、更新权限缓存、重置/触发 `loginSuccess` 并 `navigate('/profile')` | `bash scripts/verify-3792.sh r2` → `docs/evidence/3792/R2-account-select.txt` |
| R3 H5 登录点选择页失败重试与游客防护 | `frontend-mobile/src/pages/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` | `/account-select`（H5 `render(` + `fireEvent.click` + `screen`） | `login-contexts` 首次 500 → 重试成功；无 token/游客 | H5（jsdom） | 首次失败显示「无法加载当前账号登录点，请重试」+「重试」，点击重试后恢复列出登录点；无 token/游客显示「请先登录」且不调用 `login-contexts` | `bash scripts/verify-3792.sh r3` → `docs/evidence/3792/R3-account-select-fallback.txt` |
| R4 H5 切换后端到端缓存/身份/会员/角色刷新 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages/AccountSelect.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` | MemoryRouter 同时挂 `/profile` 与 `/account-select`（jsdom `render(` + `fireEvent.click` + `waitFor`） | 顾客上下文（会员等级 A、顾客无员工徽标）→ 点击切换为组织上下文（新 token `oid=org-A`、role STAFF、新权限位、会员等级 B），`/users/me` 与 `/site-members/me` 按 Authorization 返回对应数据 | H5（jsdom） | 切换后回 `/profile` 显示新组织身份徽标与员工金刚区（`useSiteRoles` 用新 token 刷新），会员等级显示新上下文值且旧值消失，`user_sys_perm`/`user_cus_perm` 与新 token claims 一致（旧权限被替换），`login_context` 指向新组织 | `bash scripts/verify-3792.sh r4` → `docs/evidence/3792/R4-switch-refresh.txt` |
| R5 改动源码 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages/AccountSelect.jsx`、`frontend-mobile/src/pages/account-select/index.tsx`、`frontend-mobile/src/utils/accountSelect.mjs` | `bash scripts/verify-3792.sh r5`（Node 22 `npx eslint` 4 源文件） | 修后干净工作树 | H5/移动端源码 | 退出码 0，`no-undef` 计数 0，文件数 4 | `bash scripts/verify-3792.sh r5` → `docs/evidence/3792/R5-eslint.txt` |
| R6 定向回归（新 H5 用例 + 既有登录点/Profile 用例） | `frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx`、`scripts/verify-3792.sh` | `bash scripts/verify-3792.sh r6`（Node 22 定向 vitest 7 文件：新用例 + 既有 account-select 2849/3243/3565/3601 + account-switch-3487 + cart-profile-scroll-3373） | 修后干净工作树 | H5/weapp jsdom 回归 | vitest 退出码 0，7 个测试文件全部通过、0 失败（新 H5 用例 + 既有 weapp account-select 共享纯函数/入口回归 + H5 Profile 滚动回归） | `bash scripts/verify-3792.sh r6` → `docs/evidence/3792/R6-regression.txt` |
| R7 H5 + weapp fresh 构建与 weapp 可达性探针 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages/AccountSelect.jsx`、`frontend-mobile/src/pages/account-select/index.tsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`scripts/verify-3792.sh` | `bash scripts/verify-3792.sh r7`（清空 `dist`/`dist-weapp` 后 Node 22 `npm run build` + `npm run build:weapp` + wxml 原生 HTML 探针） | 修后干净工作树 | H5 生产构建 + weapp 构建 | `npm run build` 退出码 0 且产出 `dist/index.html`；`npm run build:weapp` 退出码 0；`dist-weapp` 非 `base.wxml` 的 wxml 原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3792.sh r7` → `docs/evidence/3792/R7-builds.txt` |
| R8 规格/API/差异/用例文档同步（static，非 UI） | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/h5-weapp-differences.md`、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md` | `bash scripts/verify-3792.sh r8`（文档锚点 grep + 旧口径负例） | 修后干净工作树 | 文档 | ui.md 含 `#3792` + H5 多登录点入口/H5 登录点选择页；api.md 含 `#3792` + H5 复用既有端点；h5-weapp-differences.md 含 A37（#3792）且 A23 不再写「H5 无 `login_contexts`/切换登录点」；account-select/profile/navigation 用例均含 `#3792` + H5 口径；全部锚点通过、旧口径残留 0 | `bash scripts/verify-3792.sh r8` → `docs/evidence/3792/R8-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom `render(<Profile />)` + `fireEvent.click` + `screen` 断言真实 H5 Profile 入口四态与导航 |
| R2 | render | jsdom `render(<AccountSelect />)` + `fireEvent.click` + `screen` 断言真实 H5 登录点页渲染、Bearer 请求与存储刷新 |
| R3 | render | jsdom 真实渲染断言失败重试恢复与游客不请求 |
| R4 | render | jsdom MemoryRouter 端到端：Profile → AccountSelect 切换 → Profile 重新渲染身份/角色/会员/权限一致 |
| R5 | command | Node 22 ESLint JSON 统计退出码与 `no-undef` |
| R6 | command | Node 22 定向 vitest 7 文件（含新用例与既有登录点/Profile 回归） |
| R7 | command | Node 22 Vite H5 `npm run build` + weapp fresh build + wxml 原生标签探针 |
| R8 | static | 文档 grep 锚点 + 旧口径负例（非 UI，不适用 `render(`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | token（`role=USER`，`oid` 空，`user_id=u-3792`）；fetch 桩 `/users/me`、`/site-members/me`、`/user/orders/counts`、`/notifications/unread-count`、`/auth/login-contexts` 返回 4/1 contexts；游客无 token；失败返回 500 | `render(<MemoryRouter><Routes><Route path="/profile" element={<Profile />} /><Route path="/account-select" element={<Probe />} /></Routes></MemoryRouter>)` + `fireEvent.click(screen.getByText('切换登录点'))` | `docs/evidence/3792/R1-profile-entry.txt` | `H5_PROFILE_MULTI_SWITCH=1` `H5_PROFILE_SWITCH_NAV=1` `H5_PROFILE_SINGLE_NO_SWITCH=1` `H5_PROFILE_GUEST_NO_SWITCH=1` `H5_PROFILE_FAIL_NO_SWITCH=1` | 去掉 `contexts.length > 1` 门控（单登录点/游客显示）→ `H5_PROFILE_SINGLE_NO_SWITCH=0` / `H5_PROFILE_GUEST_NO_SWITCH=0`；失败时回落显示 → `H5_PROFILE_FAIL_NO_SWITCH=0`；导航目标非 `/account-select` → `H5_PROFILE_SWITCH_NAV=0` |
| R2 | 当前 token（`user_id=u-3792`，`oid=customer` 无组织，role USER）；`/auth/login-contexts` 返回 4 条（3 组织 + 顾客，含 `rank`/`role_badges`/`label`/`org_id`）；`login_context` 设为顾客且带 `user_id=u-3792`；本地已有旧 refresh_token；`/auth/login-select` 返回新 access_token（`oid=org-A`、user_id u-3792、sys_perm/cus_perm 变化）且响应**不含** refresh_token（触发 set-or-clear 清除旧 refresh_token） | `render(<MemoryRouter><Routes><Route path="/account-select" element={<AccountSelect />} /><Route path="/profile" element={<Probe />} /></Routes></MemoryRouter>)` + 点击组织行按钮「登录」 | `docs/evidence/3792/R2-account-select.txt` | `H5_ACCOUNT_SELECT_CONTEXTS=4` `H5_ACCOUNT_SELECT_CURRENT_BADGE=1` `H5_ACCOUNT_SELECT_POST_BEARER=1` `H5_ACCOUNT_SELECT_POST_CONTEXT=1` `H5_ACCOUNT_SELECT_TOKEN_SAVED=1` `H5_ACCOUNT_SELECT_REFRESH_CLEARED=1` `H5_ACCOUNT_SELECT_CONTEXT_SAVED=1` `H5_ACCOUNT_SELECT_STORED_COUNT=4` `H5_ACCOUNT_SELECT_PERMS_UPDATED=1` `H5_ACCOUNT_SELECT_LOGIN_EVENT=1` `H5_ACCOUNT_SELECT_NAV_PROFILE=1` | 列表按输入序而非 `sortLoginPoints`（顾客未最后）→ `H5_ACCOUNT_SELECT_CONTEXTS` 顺序断言失败；不传 `Authorization: Bearer` 或不带 `{context}` → `POST_BEARER`/`POST_CONTEXT=0`；响应缺 refresh 不清旧 refresh/旧 login_contexts → `REFRESH_CLEARED`/`CONTEXTS_SAVED` 失配；不更新权限缓存 → `PERMS_UPDATED=0`；不触发 `loginSuccess`/不导航 `/profile` → `LOGIN_EVENT`/`NAV_PROFILE=0` |
| R3 | token（role USER）但 `/auth/login-contexts` 首次 500 第二次 200 contexts=2；第二场景无 token（localStorage/session 清空） | `render(<MemoryRouter><Routes><Route path="/account-select" element={<AccountSelect />} /><Route path="/profile" element={<Probe />} /></Routes></MemoryRouter>)`；等待错误文案出现后点击「重试」；游客态断言无 fetch `/auth/login-contexts` | `docs/evidence/3792/R3-account-select-fallback.txt` | `H5_ACCOUNT_SELECT_ERROR_TEXT=1` `H5_ACCOUNT_SELECT_RETRY_OK=1` `H5_ACCOUNT_SELECT_GUEST_NO_FETCH=1` | 失败静默空白/回落其它列表 → `H5_ACCOUNT_SELECT_ERROR_TEXT=0`；重试不重新请求 → `H5_ACCOUNT_SELECT_RETRY_OK=0`；无 token 仍发 `login-contexts` → `H5_ACCOUNT_SELECT_GUEST_NO_FETCH=0` |
| R4 | 初始顾客 token（role USER，会员 A、无 oid）；`/auth/login-contexts` 返回 2 条（组织 org-A + 顾客）；`/auth/login-select` 返回组织 token（role STAFF、oid=org-A、tid=tenant-A、sys_perm=7、cus_perm=3）；`/users/me` 按 token 返回顾客（membership_level_name=会员A）或员工（tenant_name=卡丹萨、site_name=西铁营、membership_level_name=会员B）；`/site-members/me` 按 token 返回 roles（顾客 [] / 员工 ["site_admin"]） | MemoryRouter `/profile` + `/account-select`；点击「切换登录点」→ 点击组织行「登录」→ 等待回到 Profile 渲染 | `docs/evidence/3792/R4-switch-refresh.txt` | `H5_E2E_SWITCH_PROFILE_BADGE=1` `H5_E2E_SWITCH_ROLES_REFRESHED=1` `H5_E2E_SWITCH_MEMBERSHIP_NEW=1` `H5_E2E_SWITCH_OLD_PERMS_REPLACED=1` | 不重取 `/users/me` → Profile 仍显示旧顾客/会员A → `MEMBERSHIP_NEW=0`；不 `resetSiteRolesCache`/不触发 `loginSuccess` 或 `/site-members/me` 仍用旧 token → `ROLES_REFRESHED=0`；不更新 `user_sys_perm`/`user_cus_perm` → `OLD_PERMS_REPLACED=0`；身份徽标未切到新组织 → `PROFILE_BADGE=0` |
| R5 | 修后 4 个源码文件 + Node 22 + frontend-mobile 依赖 | `npx eslint`（4 文件，JSON 统计） | `docs/evidence/3792/R5-eslint.txt` | `LINT_EXIT=0` `LINT_NO_UNDEF=0` `LINT_FILES=4` | 漏 import/未定义变量 → `LINT_NO_UNDEF>0`；少 lint 文件 → `LINT_FILES!=4`；语法错误 → `LINT_EXIT!=0` |
| R6 | 修后新用例 + 既有 `account-select-2849/3243/3565/3601`、`account-switch-3487`、`cart-profile-scroll-3373` | Node 22 `vitest run --config vitest.config.js` 7 文件 | `docs/evidence/3792/R6-regression.txt` | `REGRESSION_EXIT=0` `REGRESSION_FILES_PASSED=7` `REGRESSION_FAILED=0` | 任一文件失败 → `REGRESSION_EXIT!=0` / `REGRESSION_FILES_PASSED!=7`；共享纯函数回归破坏既有 weapp 用例 → `REGRESSION_FAILED>0` |
| R7 | 修后源码；清空 `frontend-mobile/dist` 与 `frontend-mobile/dist-weapp`；Node 22 | `npm run build`（Vite H5）+ `npm run build:weapp` + `grep -rlE` wxml 探针 | `docs/evidence/3792/R7-builds.txt` | `H5_BUILD_EXIT=0` `H5_DIST_INDEX=1` `WEAPP_BUILD_EXIT=0` `WEAPP_NATIVE_HTML_WXML=0` | H5/weapp 构建失败或未产出 `dist/index.html` → 对应 token 非 0/0；weapp wxml 命中原生 HTML 控件 → `WEAPP_NATIVE_HTML_WXML>0` |
| R8 | 修后 6 份文档文本；Node/bash grep | `bash scripts/verify-3792.sh r8`（grep -F 锚点 + 旧口径负例） | `docs/evidence/3792/R8-docs.txt` | `DOC_UI_H5_SWITCH=1` `DOC_UI_H5_ACCOUNT_SELECT=1` `DOC_API_H5_REUSE=1` `DOC_DIFF_A37=1` `DOC_DIFF_A23_UPDATED=1` `DOC_CASE_ACCOUNT_SELECT_H5=1` `DOC_CASE_PROFILE_H5=1` `DOC_CASE_NAV_H5=1` `DOCS_CHECK_EXIT=0` | 任一文档缺 `#3792`/H5 锚点 → 对应 `DOC_*=0`；A23 仍残留「H5 无 `login_contexts`/切换登录点」→ `DOC_DIFF_A23_UPDATED=0`；A37 缺失 → `DOC_DIFF_A37=0` |

### Assertions

- **R1**：`H5_PROFILE_MULTI_SWITCH=1`、`H5_PROFILE_SWITCH_NAV=1`、`H5_PROFILE_SINGLE_NO_SWITCH=1`、`H5_PROFILE_GUEST_NO_SWITCH=1`、`H5_PROFILE_FAIL_NO_SWITCH=1`。用户面语义：真实 DOM 中「切换登录点」按钮可见性由多登录点决定，点击后路由为 `/account-select`；负例证明单点/游客/失败不会显示。
- **R2**：`H5_ACCOUNT_SELECT_CONTEXTS=4`、`H5_ACCOUNT_SELECT_CURRENT_BADGE=1`、`H5_ACCOUNT_SELECT_POST_BEARER=1`、`H5_ACCOUNT_SELECT_POST_CONTEXT=1`、`H5_ACCOUNT_SELECT_TOKEN_SAVED=1`、`H5_ACCOUNT_SELECT_REFRESH_CLEARED=1`、`H5_ACCOUNT_SELECT_CONTEXT_SAVED=1`、`H5_ACCOUNT_SELECT_STORED_COUNT=4`、`H5_ACCOUNT_SELECT_PERMS_UPDATED=1`、`H5_ACCOUNT_SELECT_LOGIN_EVENT=1`、`H5_ACCOUNT_SELECT_NAV_PROFILE=1`。用户面语义：页面真实渲染 4 个服务端登录点（label + role_badges），当前项有「当前登录点」，点击发出带 bearer 的 `POST /api/auth/login-select {context}`，成功后持久化新 token/上下文/权限（响应缺 refresh_token 时清除旧 refresh_token）并触发刷新导航。
- **R3**：`H5_ACCOUNT_SELECT_ERROR_TEXT=1`、`H5_ACCOUNT_SELECT_RETRY_OK=1`、`H5_ACCOUNT_SELECT_GUEST_NO_FETCH=1`。错误文案逐字「无法加载当前账号登录点，请重试」；重试后真实恢复列表；游客/无 token 不请求。
- **R4**：`H5_E2E_SWITCH_PROFILE_BADGE=1`、`H5_E2E_SWITCH_ROLES_REFRESHED=1`、`H5_E2E_SWITCH_MEMBERSHIP_NEW=1`、`H5_E2E_SWITCH_OLD_PERMS_REPLACED=1`。端到端语义：切换后 Profile 重新渲染新组织徽标、新会员等级（旧会员 A 不可见）、员工金刚区（新角色）、权限缓存等于新 token claims（旧权限被替换）。
- **R5**：`LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=4`。
- **R6**：`REGRESSION_EXIT=0`、`REGRESSION_FILES_PASSED=7`、`REGRESSION_FAILED=0`。
- **R7**：`H5_BUILD_EXIT=0`、`H5_DIST_INDEX=1`、`WEAPP_BUILD_EXIT=0`、`WEAPP_NATIVE_HTML_WXML=0`。
- **R8**：`DOC_UI_H5_SWITCH=1`、`DOC_UI_H5_ACCOUNT_SELECT=1`、`DOC_API_H5_REUSE=1`、`DOC_DIFF_A37=1`、`DOC_DIFF_A23_UPDATED=1`、`DOC_CASE_ACCOUNT_SELECT_H5=1`、`DOC_CASE_PROFILE_H5=1`、`DOC_CASE_NAV_H5=1`、`DOCS_CHECK_EXIT=0`。
- **provenance**：8 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `### Evidence Contract`，runner `scripts/verify-3792.sh` 通过 `scripts/verify-lib.sh` + `verify_lib_finish 3792` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行；不得使用 `tmp/` 或仓库外路径作为产物。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3792/R1-profile-entry.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R2-account-select.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R3-account-select-fallback.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R4-switch-refresh.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R5-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R6-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R7-builds.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3792/R8-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3792.sh r1` | `docs/evidence/3792/R1-profile-entry.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R1 '` + `render(` + `fireEvent` + `screen`，输出 `H5_PROFILE_MULTI_SWITCH=1`、`H5_PROFILE_SWITCH_NAV=1`、`H5_PROFILE_SINGLE_NO_SWITCH=1`、`H5_PROFILE_GUEST_NO_SWITCH=1`、`H5_PROFILE_FAIL_NO_SWITCH=1`；末行 `RESULT: PASS` | `H5_PROFILE_MULTI_SWITCH=1`、`H5_PROFILE_SWITCH_NAV=1`、`H5_PROFILE_SINGLE_NO_SWITCH=1`、`H5_PROFILE_GUEST_NO_SWITCH=1`、`H5_PROFILE_FAIL_NO_SWITCH=1` | 去掉 `contexts.length > 1` 门控 → `H5_PROFILE_SINGLE_NO_SWITCH=0` / `H5_PROFILE_GUEST_NO_SWITCH=0`；请求失败仍显示入口 → `H5_PROFILE_FAIL_NO_SWITCH=0`；导航目标不是 `/account-select` → `H5_PROFILE_SWITCH_NAV=0` | dev |
| R2 | `bash scripts/verify-3792.sh r2` | `docs/evidence/3792/R2-account-select.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R2 '` + `render(` + `fireEvent` + `screen`，输出 `H5_ACCOUNT_SELECT_CONTEXTS=4`、`H5_ACCOUNT_SELECT_CURRENT_BADGE=1`、`H5_ACCOUNT_SELECT_POST_BEARER=1`、`H5_ACCOUNT_SELECT_POST_CONTEXT=1`、`H5_ACCOUNT_SELECT_TOKEN_SAVED=1`、`H5_ACCOUNT_SELECT_REFRESH_CLEARED=1`、`H5_ACCOUNT_SELECT_CONTEXT_SAVED=1`、`H5_ACCOUNT_SELECT_STORED_COUNT=4`、`H5_ACCOUNT_SELECT_PERMS_UPDATED=1`、`H5_ACCOUNT_SELECT_LOGIN_EVENT=1`、`H5_ACCOUNT_SELECT_NAV_PROFILE=1`；末行 `RESULT: PASS` | `H5_ACCOUNT_SELECT_CONTEXTS=4`、`H5_ACCOUNT_SELECT_CURRENT_BADGE=1`、`H5_ACCOUNT_SELECT_POST_BEARER=1`、`H5_ACCOUNT_SELECT_POST_CONTEXT=1`、`H5_ACCOUNT_SELECT_TOKEN_SAVED=1`、`H5_ACCOUNT_SELECT_REFRESH_CLEARED=1`、`H5_ACCOUNT_SELECT_CONTEXT_SAVED=1`、`H5_ACCOUNT_SELECT_STORED_COUNT=4`、`H5_ACCOUNT_SELECT_PERMS_UPDATED=1`、`H5_ACCOUNT_SELECT_LOGIN_EVENT=1`、`H5_ACCOUNT_SELECT_NAV_PROFILE=1` | 未用 `sortLoginPoints` 排序 → `H5_ACCOUNT_SELECT_CONTEXTS` 顺序断言失败；缺 Bearer 或缺 `{context}` 请求体 → `H5_ACCOUNT_SELECT_POST_BEARER=0` / `H5_ACCOUNT_SELECT_POST_CONTEXT=0`；刷新响应缺 refresh 未清旧值或未写 4 条 `login_contexts` → `H5_ACCOUNT_SELECT_REFRESH_CLEARED=0` / `H5_ACCOUNT_SELECT_STORED_COUNT!=4`；未更新权限缓存/未触发 `loginSuccess`/未导航 `/profile` → 对应 token 0 | dev |
| R3 | `bash scripts/verify-3792.sh r3` | `docs/evidence/3792/R3-account-select-fallback.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R3 '` + `render(` + `fireEvent` + `screen`，输出 `H5_ACCOUNT_SELECT_ERROR_TEXT=1`、`H5_ACCOUNT_SELECT_RETRY_OK=1`、`H5_ACCOUNT_SELECT_GUEST_NO_FETCH=1`；末行 `RESULT: PASS` | `H5_ACCOUNT_SELECT_ERROR_TEXT=1`、`H5_ACCOUNT_SELECT_RETRY_OK=1`、`H5_ACCOUNT_SELECT_GUEST_NO_FETCH=1` | 失败不显示「无法加载当前账号登录点，请重试」→ `H5_ACCOUNT_SELECT_ERROR_TEXT=0`；重试不重新请求/不恢复列表 → `H5_ACCOUNT_SELECT_RETRY_OK=0`；无 token/游客仍请求 `login-contexts` → `H5_ACCOUNT_SELECT_GUEST_NO_FETCH=0` | dev |
| R4 | `bash scripts/verify-3792.sh r4` | `docs/evidence/3792/R4-switch-refresh.txt` | exit 0；首行 provenance；单文件 vitest `-t 'R4 '` + `render(` + `fireEvent` + `waitFor` MemoryRouter 端到端，输出 `H5_E2E_SWITCH_PROFILE_BADGE=1`、`H5_E2E_SWITCH_ROLES_REFRESHED=1`、`H5_E2E_SWITCH_MEMBERSHIP_NEW=1`、`H5_E2E_SWITCH_OLD_PERMS_REPLACED=1`；末行 `RESULT: PASS` | `H5_E2E_SWITCH_PROFILE_BADGE=1`、`H5_E2E_SWITCH_ROLES_REFRESHED=1`、`H5_E2E_SWITCH_MEMBERSHIP_NEW=1`、`H5_E2E_SWITCH_OLD_PERMS_REPLACED=1` | Profile 未重取 `/users/me` 仍显示旧会员 A → `H5_E2E_SWITCH_MEMBERSHIP_NEW=0`；未刷新角色/仍用旧 token 请求 `/site-members/me` → `H5_E2E_SWITCH_ROLES_REFRESHED=0`；未替换权限缓存 → `H5_E2E_SWITCH_OLD_PERMS_REPLACED=0`；身份徽标未切新组织 → `H5_E2E_SWITCH_PROFILE_BADGE=0` | dev |
| R5 | `bash scripts/verify-3792.sh r5` | `docs/evidence/3792/R5-eslint.txt` | exit 0；首行 provenance；Node 22 对 4 个源码文件运行 `npx eslint` JSON 统计，输出 `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=4`；末行 `RESULT: PASS` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=4` | 漏 import/未定义变量 → `LINT_NO_UNDEF` 非 0；少 lint 文件 → `LINT_FILES` 不等于 4；语法错误 → `LINT_EXIT` 非 0 | dev |
| R6 | `bash scripts/verify-3792.sh r6` | `docs/evidence/3792/R6-regression.txt` | exit 0；首行 provenance；Node 22 定向 `vitest run` 7 文件，输出 `REGRESSION_EXIT=0`、`REGRESSION_FILES_PASSED=7`、`REGRESSION_FAILED=0`；末行 `RESULT: PASS` | `REGRESSION_EXIT=0`、`REGRESSION_FILES_PASSED=7`、`REGRESSION_FAILED=0` | 任一既有/新用例失败 → `REGRESSION_EXIT` 非 0 / `REGRESSION_FILES_PASSED` 不等于 7；共享纯函数回归破坏既有 weapp 用例 → `REGRESSION_FAILED` 非 0 | dev |
| R7 | `bash scripts/verify-3792.sh r7` | `docs/evidence/3792/R7-builds.txt` | exit 0；首行 provenance；清空 `frontend-mobile/dist` 与 `frontend-mobile/dist-weapp` 后 Node 22 执行 `npm run build` 与 `npm run build:weapp`（heavy-run host 锁）+ wxml 原生 HTML 探针，输出 `H5_BUILD_EXIT=0`、`H5_DIST_INDEX=1`、`WEAPP_BUILD_EXIT=0`、`WEAPP_NATIVE_HTML_WXML=0`；末行 `RESULT: PASS` | `H5_BUILD_EXIT=0`、`H5_DIST_INDEX=1`、`WEAPP_BUILD_EXIT=0`、`WEAPP_NATIVE_HTML_WXML=0` | H5/weapp 构建失败或复用旧 dist → 对应 `H5_BUILD_EXIT`/`WEAPP_BUILD_EXIT` 非 0 或 `H5_DIST_INDEX=0`；wxml 出现原生 HTML 控件 → `WEAPP_NATIVE_HTML_WXML` 非 0 | dev |
| R8 | `bash scripts/verify-3792.sh r8` | `docs/evidence/3792/R8-docs.txt` | exit 0；首行 provenance；6 份文档 grep 锚点 + 旧口径负例，输出 `DOC_UI_H5_SWITCH=1`、`DOC_UI_H5_ACCOUNT_SELECT=1`、`DOC_API_H5_REUSE=1`、`DOC_DIFF_A37=1`、`DOC_DIFF_A23_UPDATED=1`、`DOC_CASE_ACCOUNT_SELECT_H5=1`、`DOC_CASE_PROFILE_H5=1`、`DOC_CASE_NAV_H5=1`、`DOCS_CHECK_EXIT=0`；末行 `RESULT: PASS` | `DOC_UI_H5_SWITCH=1`、`DOC_UI_H5_ACCOUNT_SELECT=1`、`DOC_API_H5_REUSE=1`、`DOC_DIFF_A37=1`、`DOC_DIFF_A23_UPDATED=1`、`DOC_CASE_ACCOUNT_SELECT_H5=1`、`DOC_CASE_PROFILE_H5=1`、`DOC_CASE_NAV_H5=1`、`DOCS_CHECK_EXIT=0` | 任一份文档未同步 → 对应 `DOC_*=0`；A23 仍含「H5 无 `login_contexts`/切换登录点」→ `DOC_DIFF_A23_UPDATED=0`；缺 A37 → `DOC_DIFF_A37=0` | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  - 行为需求：Issue `#3792` 正文（H5 个人中心为多登录点账号增加「切换登录点」；单登录点/游客隐藏；H5 登录点选择页可选择并切换上下文；切换后刷新用户/权限/角色缓存；复用 `GET /api/auth/login-contexts` 与 `POST /api/auth/login-select`，不新增后端接口）。
  - 端点权威：`backend/main.go:761-762` 注册 `GET /api/auth/login-contexts`、`POST /api/auth/login-select`；`bash scripts/api-endpoint-check.sh --extract` 输出 `GET /api/auth/login-contexts`、`POST /api/auth/login-select`；`backend/handlers/auth_login_contexts_3565.go:57-135` 为 bearer 模式实现；`docs/spec/api/api.md:784-821` 为契约。
  - 展示/纯函数权威：`frontend-mobile/src/utils/accountSelect.mjs`（`buildLoginPoints`/`sortLoginPoints`/`currentLoginPointKey`/`isCurrentLoginPoint`）与 `docs/spec/ui/ui.md` §2.24（label/role_badges/rank/当前登录点）。
  - H5 现状：`frontend-mobile/src/pages/Profile.jsx`（无切换入口/无 login-contexts 拉取）、`frontend-mobile/src/pages/account-select/index.tsx`（占位符）、`frontend-mobile/src/App-H5.jsx:288`（路由已存在）、`frontend-mobile/src/platform/init.js`（`storeToken`/`cachePermissions`）、`frontend-mobile/src/hooks/useSiteRoles.js`（`loginSuccess`/token 缓存刷新）。
  - 文档权威：`AGENTS.md` → `## Core Documents` 与 H5↔weapp 差异强制同步要求；`docs/cases/h5-weapp-differences.md` A23（需修订）与新增 A37。
- **差异核对**
  - 现状与目标差异：F1–F7 即差异清单；`docs/spec/ui/ui.md` / `h5-weapp-differences.md` / `account-select.md` / `profile.md` / `navigation.md` 当前口径落后于本单目标，按 Core Update 先行同步。
  - 平台差异：H5 无微信 JSAPI 绑定账号语义，`/account-select` 只展示当前账号登录点（无微信绑定分区/账密入口）；H5 入口按 Issue 仅多登录点显示（weapp #3487 全非游客常显）；两者核心切换语义等价，登记为 A37，不静默引入。
  - 端点核对：本计划不新增/修改任何 `METHOD /api/...`；只复用既有 `GET /api/auth/login-contexts`、`POST /api/auth/login-select`；`api-endpoint-check.sh --check` 计划文件须 `UNKNOWN=0`。
- **损坏输入拒绝**
  - `GET /api/auth/login-contexts` 响应缺 `contexts`/非 20000/HTTP 非 2xx/网络异常 → AccountSelect 进入错误态「无法加载当前账号登录点，请重试」+重试，不回落其它列表；Profile 仅置 `loginPointCount=0` 隐藏入口。
  - 本地 `login_context` 为坏 JSON/跨账号（`user_id` 不匹配）/缺失 → 用 `loginContextFromClaims(parseJWT(token))` 兜底；仍无法推导→不显示当前徽标（不误禁当前行点击）。
  - `POST /api/auth/login-select` 失败（非 20000/网络异常）→ `resolveErrorMessage` 提示，保持当前 token/页面，不写半截状态。
  - 无 token/游客（role=GUEST）→ 不请求 `login-contexts`，不渲染登录点列表。
- **工具预检 / 盲区**
  - 测试框架：`frontend-mobile/vitest.config.js`（jsdom + taro-shim + taro-stub + setup）；H5 页面用真实 `render(`/`fireEvent`/`screen`；jsdom 无真实浏览器布局/真机，真实预生产 H5 多登录点账号目视确认属验收阶段人工项（Decision Lock D8）。
  - 构建：H5 生产构建 = Vite `npm run build`（`dist/index.html`）；weapp = `npm run build:weapp` + wxml 原生标签探针；重命令由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 单条持锁执行。
  - 选择器盲区：`WARN:CHECK_UNKNOWN_TAG enhancement/h5/frontend` 与 `WARN:CHECK_CAP dropped=...` 未读取模块（`SKIP:CHECK_NOT_SELECTED`），由 R1–R8 的渲染/构建/文档断言覆盖；analyze 阶段未运行任何重命令。
- **Plan Preflight**
  - 每个矩阵行均有对应 Evidence Contract 行、唯一 `docs/evidence/3792/...` 产物、可执行命令、机器断言、期望值与负例；8 矩阵行 = 8 合同行。
  - 命令均为 `bash scripts/verify-3792.sh rN`（无 `...`、无 `|`），产物均在仓库可见 `docs/evidence/3792/`，Files 全列；`### Files` 含持久 gate 报告 `docs/evidence/3792/pre-ready-3792.json`。
  - fixture → 状态 → 期望值逐一推演：R1 四态、R2 4 行排序/当前徽标/请求体/缓存、R3 500→重试/无 token、R4 顾客→组织端到端刷新，期望值与 fixture 一致。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 入口显示条件 | Architect（依据 Issue #3792 验收建议） | H5 仅当当前账号 `GET /api/auth/login-contexts` 返回 `contexts.length > 1` 且已登录非游客时显示「切换登录点」；单登录点/游客/加载中/请求失败隐藏（fail-closed）；weapp 保持 #3487 常显不变，差异登记 A37 | 已锁定（R1 四态负例）；若 Owner 要求 H5 也常显，需另改 Issue 并更新 A37/测试 |
| D2 H5 account-select 范围 | Architect | H5 页面只展示当前账号登录点并通过既有 `POST /api/auth/login-select` bearer 模式切换；不加入「当前微信绑定账号」分区、用户名密码登录、注册为顾客（H5 无微信绑定登录语义，Issue 仅要求切换已有登录点） | 已锁定；若需 H5 账密切换其他账号，另立 Follow-up（不改本单范围） |
| D3 当前登录点判定 | Architect | `login_context` 存储值（仅同 `user_id` 时采纳）优先，否则 `loginContextFromClaims(parseJWT(token))` 兜底；无任何可用信息不显示当前徽标（点击仍可切换） | 已锁定（R2 当前徽标 + R4 切换后上下文落盘） |
| D4 切换后刷新策略 | Architect | 复用 `storeToken`（refresh set-or-clear）+ `cachePermissions` + `resetSiteRolesCache` + `eventBus.emit('loginSuccess')` + `navigate('/profile', { replace: true })`；Profile 监听 `loginSuccess`/`useDidShow` 重取 `/users/me` 与登录点；`useSiteRoles` 按新 token 重取角色 | 已锁定（R4 端到端刷新断言 + 负例） |
| D5 共享纯函数边界 | Architect | 只在 `accountSelect.mjs` 新增 `loginContextFromClaims`，不修改既有 `buildLoginPoints`/`sortLoginPoints`/`currentLoginPointKey`/`isCurrentLoginPoint` 语义；weapp `AccountSelect.jsx` 不改 | 已锁定（R6 既有 weapp 用例回归） |
| D6 文档与平台差异 | Architect（依据 AGENTS 核心文档 + 强制同步要求） | Core Update 先行：`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/h5-weapp-differences.md`（A23 修订 + A37）、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md`；新增 A37 为可接受差异（机制差异、核心语义等价） | 已锁定（R8 静态锚点 + 旧口径负例） |
| D7 选择器标签/CAP 登记 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement` / `h5` / `frontend` 为性质/平台标签非检查模块；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已记录，不静默忽略 |
| D8 真机/预生产人工回评 | Architect | jsdom 渲染 + fresh H5/weapp 构建证明代码路径/控件可达/缓存刷新；预生产 H5 真实多登录点账号（如 `linwx1978@163.com` 的 3 组织 + 顾客）切换后的页面/权限/会员目视核对由验收阶段人工清单承接（AI 无生产账号与真机） | 不阻塞代码验收；若人工回评失败，回本单修代码，不伪造真机证据 |

## Out of Scope

- 不改 weapp `frontend-mobile/src/pages-weapp/Profile.jsx` / `pages-weapp/account-select/AccountSelect.jsx` 的行为、入口常显条件、微信绑定分区、用户名密码登录、注册为顾客；weapp 仅在 R6/R7 做回归与构建验证。
- 不改后端 / IAM / 中间件 / 登录协议 / 数据库模型 / 迁移 / API 契约：不新增 `METHOD /api/...` 路由、不改 `GET /api/auth/login-contexts` 与 `POST /api/auth/login-select` 的请求/响应/错误码；不新增测试后端。
- 不在 H5 OAuth 登录完成时自动跳转 `/account-select`（issue 只要求个人中心入口与选择页；H5 OAuth 当前 token 上下文保持既有行为）；不改 `frontend-mobile/src/App-H5.jsx` 的 OAuth 回调与路由表（`/account-select` 路由已存在且指向薄壳）。
- 不在 H5 页面加入「当前微信绑定账号」「用户名密码登录」「注册为顾客」或跨账号切换（见 D2）；不改 `docs/spec/features.md` / `permissions.md` / `iam.md`（symlink）/ `README.md`。
- 不把全量 `npm run smoke` 或全量 Go 测试作为行级合同命令（#2651 吞吐规则：行级只跑定向 7 文件 + lint + fresh 构建；全量回归由批次 gate/pre-ready baseline 承担）。
- 不修改既有 `docs/evidence/**` 历史快照与 `docs/ops/i18n-inventory.*` 生成物；不做真机截图/预生产账号人工回执（D8，验收阶段人工执行）。
- 不做登录点切换后的会员/身份跨端文案重设计（沿用现有 `identityBadgeText` / `membership_level_*` 渲染逻辑，只确保切换后使用新上下文数据）。

### Workload

- Size: S
- Basis: 4 个前端源文件（Profile H5 入口、新 H5 AccountSelect 页+薄壳、共享纯函数 helper）+ 1 个新 smoke 测试 + 1 个证据 runner + 6 份文档同步 + 10 个证据产物；无后端/DB/migration/外部依赖；重命令仅定向 vitest/ESLint/构建
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages/AccountSelect.jsx`
- `frontend-mobile/src/pages/account-select/index.tsx`
- `frontend-mobile/src/utils/accountSelect.mjs`
- `frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx`
- `scripts/verify-3792.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/cases/account-select.md`
- `docs/cases/profile.md`
- `docs/cases/navigation.md`
- `docs/evidence/3792/plan.md`
- `docs/evidence/3792/R1-profile-entry.txt`
- `docs/evidence/3792/R2-account-select.txt`
- `docs/evidence/3792/R3-account-select-fallback.txt`
- `docs/evidence/3792/R4-switch-refresh.txt`
- `docs/evidence/3792/R5-eslint.txt`
- `docs/evidence/3792/R6-regression.txt`
- `docs/evidence/3792/R7-builds.txt`
- `docs/evidence/3792/R8-docs.txt`
- `docs/evidence/3792/evidence.json`
- `docs/evidence/3792/pre-ready-3792.json`

*Model: DeepSeek V4.1 Flash 1214*


