## Accepted Plan (Rev 2)

Issue: #3805 — [Follow-up of #3792] [Enhancement][H5/weapp] 登录点选择与账号切换交互两端一致化（入口显隐/密码登录边界）
Checks-Index: v1
Tags: enhancement, status:accepted, ui, frontend, code:js, scope:mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,frontend,weapp,h5,core-doc" --files "frontend-mobile/src/pages/Profile.jsx,frontend-mobile/src/pages-weapp/Profile.jsx,frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx,frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx,frontend-mobile/src/utils/accountSelect.mjs,frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx,frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx,frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx,frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx,frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx,docs/spec/ui/ui.md,docs/cases/h5-weapp-differences.md,docs/cases/account-select.md,docs/cases/profile.md,docs/cases/navigation.md,docs/topics/iam/iam-notes.md,scripts/verify-3805.sh" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG weapp`、`WARN:CHECK_UNKNOWN_TAG h5`、`WARN:CHECK_UNKNOWN_TAG core-doc`（流程/平台/文档类别标签，不是 checks 模块；登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED <module>`；`frontend-ui-interaction-check` / `render-smoke-check` 由 R1/R2 真实 jsdom `render(` + `fireEvent` + `screen` 承担；`i18n-scan` 仅复用既有中文文案；`api-path-check` 仅核对既有端点（无新增/修改 API）；`contract-check` 无结构性契约变更；`core-doc-check` / `core-update-audit` 已只读核对核心文档并登记 Core Update。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`）；未运行 `node` / `npm` / `eslint` / `vitest` / `vite build` / 全量 pre-ready，未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（#3792/#3487/#3565/#3601 等登录点记录，无与 #3805 冲突结论）。

> `[Core Update Required]`：本单按 Owner 裁定同步核心文档 `docs/spec/ui/ui.md`（§2.6.4a 入口条件两端统一、§2.24 已登录/未登录 account-select 职责边界与密码登录归属），并同步 `docs/cases/h5-weapp-differences.md`（A37 修订）、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md`、`docs/topics/iam/iam-notes.md`；先文档后代码，详见 `## Core Update`。

## Plan Delta (Rev 2 — 响应评论 #4 `plan_gap`)

- **触发**：`/work` 报告 `frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` R4 在切换到 STAFF 组织上下文后仍断言 DOM 出现「会员B」，与 #3791 的会员行门控 `!isStaff && user?.membership_level_id`（`frontend-mobile/src/pages/Profile.jsx:383`）冲突：`newOrgToken` 为 `role: 'STAFF', oid: orgA, tid: 'tenant-3792'`，`isStaffRole` 对 `role !== USER/GUEST` 或 `oid`/`tid` 非空返回 true（`frontend-mobile/src/utils/role.js:8-15`），切换后 `isStaff=true`，会员行按 #3791 规格隐藏。
- **处置（Option 1）**：把 `frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx` 纳入 `### Files` 与「被翻转的既有断言」；翻转 R4 会员断言——切换回 STAFF 组织上下文后断言会员行/「会员B」不显示（`screen.queryByText('会员B')` 为空），同时保留 `/users/me` 已以新 token 重取的断言（fetch 调用含 `Bearer ${newOrgToken}`）、徽标「卡丹萨 · 西铁营 · 管理员」、员工金刚区「订单管理」、权限缓存刷新与 `siteMemberCalls` Bearer 新 token 断言；移除/改名 `H5_E2E_SWITCH_MEMBERSHIP_NEW` 输出为 `H5_E2E_SWITCH_MEMBERSHIP_HIDDEN=1`。
- **影响面**：R3 维持 10 文件定向 vitest（新用例 + 4 个翻转后既有用例 + 5 个登录/Profile 回归）与 `R3_REGRESSION_FILES_PASSED=10`、`R3_REGRESSION_FAILED=0` 不变；R1–R4 合同 token 与产物清单不变。`scripts/verify-3792.sh` 为已关闭 #3792 的历史 runner，本单不修改、不重跑。

## 0. Owner 裁定（唯一权威）

Owner 2026-12-29 在 #3805 评论中裁定：

- **统一口径 A**：以 H5 职责分离为两端统一口径。
- 登录点切换只处理「当前已登录账号的上下文/角色/顾客身份」；个人中心入口仅在当前账号 `loginPointCount > 1` 时显示。
- 已登录 `/account-select` 仅展示**当前账号登录点**，不内嵌用户名密码表单、不展示微信绑定他账号登录。
- 其他账号登录走「退出登录后的登录流程」；**不额外增加**账号切换页底部「使用其他账号登录」次级入口。

## 1. 现状核对（只读，baseline `origin/develop` @ `9035ed304`）

| # | 事实（可复现） | 位置 | 与 Owner 裁定的差距 |
|---|---|---|---|
| F1 | H5 个人中心入口已符合 A：仅 `!isGuest && loginPointCount > 1` 显示「切换登录点」，读取 `GET /api/auth/login-contexts`，游客/失败 fail-closed | `frontend-mobile/src/pages/Profile.jsx:176,182-200,398-408` | 无需行为变更（改为复用共享门槛 helper，防两端漂移） |
| F2 | weapp 个人中心入口当前对所有已登录非游客 `!isGuest` 常显「切换登录点」，未读取 `GET /api/auth/login-contexts`；`multiContextCount` 只来自本地 `login_contexts` 且仅用于徽标 | `frontend-mobile/src/pages-weapp/Profile.jsx:230-237,448-458` | 需改为与 H5 相同 `contexts.length > 1` 门槛；单登录点/游客/失败隐藏 |
| F3 | weapp 已登录切换页当前调用 `GET /api/auth/login-contexts` 后又调用 `wx.login` + `GET /api/auth/wx-accounts`，并渲染「当前微信绑定账号」分区（不同 `user_id` 时）与「用户名密码登录」折叠面板（全模式常显）；点击微信绑定账号走 `POST /api/auth/wx-login-select` | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:70-123,178-247,406-459,570-616` | 需收敛已登录模式：只请求/渲染当前账号登录点；不再调用 `wx-accounts`、不渲染微信绑定分区/账密表单；未登录/ pending 模式保持登录流程可用 |
| F4 | weapp 登出后（`Profile` 游客态）只有微信登录按钮 `handleGuestLogin`（`resolveLogin` 0/1/N）；`pages-weapp/login`（含微信一键登录 + 用户名密码登录）当前仅由 `pending` 失效态 `redirectTo` 可达；注册页「用户名密码登录」当前跳 `/pages-weapp/account-select/index` | `frontend-mobile/src/pages-weapp/Profile.jsx:367-386,411-418`；`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:522-529`；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:284-286,430`；`frontend-mobile/src/app.config.ts:11-12,39` | 需让「退出登录后的登录流程」可达：游客态 Profile 提供「用户名密码登录」入口跳登录页；注册页「用户名密码登录」改跳登录页；account-select 移除账密面板后不产生死链 |
| F5 | H5 `/account-select` 已仅展示当前账号登录点，无微信绑定分区/账密/注册入口 | `frontend-mobile/src/pages/AccountSelect.jsx:20-213` | 无需修改（作为目标口径基准） |
| F6 | 共享纯函数 `buildLoginPoints` / `sortLoginPoints` / `currentLoginPointKey` / `isCurrentLoginPoint` / `loginContextFromClaims` 已存在；入口门槛目前两端各写 `contexts.length` / 本地存储判断 | `frontend-mobile/src/utils/accountSelect.mjs:54-145,150-205` | 新增共享入口门槛 predicate，H5/weapp 两个 Profile 共用 |
| F7 | 规格/用例/主题仍写 weapp 入口 `!isGuest` 常显、已登录 account-select 含微信绑定分区与账密面板、「用户名密码登录始终显示」 | `docs/spec/ui/ui.md:1233-1244,2087-2101`；`docs/cases/h5-weapp-differences.md:63`；`docs/cases/account-select.md:66-94,150-161,214-228,275-296`；`docs/cases/profile.md:149`；`docs/cases/navigation.md:74`；`docs/topics/iam/iam-notes.md:75` | 先按 `## Core Update` 同步文档，避免旧口径固化 |
| F8 | 既有测试断言旧语义：`account-switch-3487` 断言纯顾客/员工 Profile 常显入口 + account-select 账密面板；`account-select-3565` R8 与 `account-select-3601` R4 断言已登录页显示「当前微信绑定账号」分区/提示并走 `wx-login-select`；`h5-account-switch-3792` R4 断言切到 STAFF 上下文后仍显示「会员B」（与 #3791 会员行 `!isStaff` 门控冲突） | `frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx:70-217`；`frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx:178-297`；`frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx:252-402`；`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx:337-417` | 按「被翻转的既有断言」同批翻转，否则回归必红 |
| F9 | 后端既有端点足够，无新增：`GET /api/auth/login-contexts`、`POST /api/auth/login-select`、`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`、`POST /api/auth/login` | `backend/main.go` 注册表；`bash scripts/api-endpoint-check.sh --extract` | 不改后端/协议；仅前端消费既有端点 |

## Issue / Owner 裁定 → 计划处置（plan-completeness）

| 要求 | 具体处置步骤 |
|---|---|
| 两端入口统一 `loginPointCount > 1` | D1：`accountSelect.mjs` 新增 `loginPointEntryVisible(contexts)`；H5 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 共用该 predicate；weapp 在 `useDidShow` / `loginSuccess` 重取 `GET /api/auth/login-contexts`，游客/无 token/失败 fail-closed 为 false。R1 断言 weapp 多/单/游客/失败与 H5 回归 |
| 已登录 account-select 仅展示当前账号登录点 | D2：`pages-weapp/account-select/AccountSelect.jsx` 在有 token 且无 pending 时只请求 `GET /api/auth/login-contexts`（Bearer），只渲染「当前账号登录点」，不再调用 `wx.login` / `WX` 取 `wx-accounts`，不渲染「当前微信绑定账号」分区；点击项继续 `POST /api/auth/login-select {context}`（Bearer）。R2 断言 4 行当前账号登录点、无 wx 请求/分区/提示、切换请求与存储 |
| 已登录 account-select 不内嵌用户名密码/微信绑定他账号登录 | D2：移除微信绑定分区渲染与 `wx-visible` 计算；移除 `用户名密码登录` 折叠面板及 `handlePwdLogin` / `showPwd` / `identifier` / `password` 状态（登录页负责认证）。R2 断言已登录与未登录模式均无账密表单、无注册入口（已登录）；R3 回归 pending 选择与未登录微信账号列表 |
| 其他账号登录走退出登录后的登录流程；不额外增加次级入口 | D3：weapp 游客态 Profile 增加「用户名密码登录」文字入口（仅 `isGuest` 显示）→ `Taro.navigateTo({url:'/pages-weapp/login/index'})`；注册页 `ProfileComplete.jsx` 既有「用户名密码登录」改 `Taro.redirectTo('/pages-weapp/login/index')`；不在 account-select 添加「使用其他账号登录」次级入口。R1 断言两处跳转目标 |
| 保留 weapp 登录态多模式不破坏（pending / 未登录微信账号列表 / 注册为顾客） | D2：`?mode=pwd-select` 与 `pwd_login_pending` 分支保持原逻辑；无 token 时仍走 prefetch 或 `wx.login` + `GET /api/auth/wx-accounts` 渲染微信绑定账号列表，`!hasCustomer` 仍可「注册为顾客」；只移除账号列表页的账密面板。R2/R3 断言 pending 选择、未登录列表与注册入口可用 |
| 文档同步与旧断言翻转 | D4：Core Update 先改 `ui.md` / `h5-weapp-differences.md` / `account-select.md` / `profile.md` / `navigation.md` / `iam-notes.md`；同批更新 4 个既有 page-smoke 测试断言（见「被翻转的既有断言」，含评论 #4 补充的 `h5-account-switch-3792.test.jsx`），新增 `login-point-consistency-3805.test.jsx` |

## Core Update

[Core Update Required] —— 本单按 Owner 裁定与 AGENTS.md 核心文档/H5↔weapp 强制同步要求，先文档后代码。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.6.4a 写 weapp 入口 `!isGuest` 常显；§2.24 D6/入口写 weapp 常显；「用户名密码登录」写在账号选择页始终显示；#3565 已登录切换模式含微信绑定分区/`wx-login-select`；#3601 跨账号提示/徽标隔离含微信分区 | ① §2.6.4a weapp 行改为「已登录非游客且 `GET /api/auth/login-contexts` 返回 `contexts.length > 1`；单登录点/游客/失败隐藏（fail-closed）」，与 H5 同口径并标注 `#3805`；② §2.24 D6 / 入口去 `!isGuest` 常显，改两端统一多登录点门槛；③ 明确登录点选择页**只负责登录点选择**，用户名密码登录归登录页（weapp `pages-weapp/login/index`，游客态 Profile/注册页可达），账号选择页不内嵌账密表单；④ 已登录切换模式只加载 `GET /api/auth/login-contexts` 渲染当前账号登录点，不调用 `wx-accounts`、不渲染微信绑定分区/跨账号提示；未登录模式的微信绑定账号列表与「注册为顾客」保留为登录流程；⑤ 保留 `member` 非登录点、badge 归属隔离、pending 失效态口径 | 核心 UI 规格必须反映 Owner 裁定的职责分离与两端入口统一，避免旧 #3487/#3565/#3601 口径继续指挥实现 |
| `docs/cases/h5-weapp-differences.md` | A37 仍写「weapp 入口所有已登录非游客 `!isGuest` 常显（#3487）；`/account-select` 另有微信绑定账号分区、用户名密码登录（#3487/#3565）与注册为顾客入口」 | 修订 A37：两端入口均为当前账号 `loginPointCount > 1`；已登录 `/account-select` 两端均只展示当前账号登录点、无微信绑定分区/账密表单；未登录 weapp 的微信绑定账号列表/注册入口与登录页（微信+账密）保留为登录流程，作为剩余平台机制差异登记；标注 `#3805` | AGENTS.md 强制同步要求：不得静默引入未登记差异；旧 A37 与 Owner 裁定相反 |
| `docs/cases/account-select.md` | P-05 seq 5/6/7、功能建模/行为口径/验收写「用户名密码登录始终显示」「已登录切换页分区（#3565）显示当前微信绑定账号」「公众号/会员中心入口 `!isGuest` 常显」 | ① seq 5 登录点选择页控件移除「用户名密码登录链接」（登录流程由登录页承载）；② seq 6 注册页「用户名密码登录」目标改为 `/pages-weapp/login/index`；③ seq 7 gate 改为 `loginPointCount > 1` 并标注 `#3805`；④ 功能口径与验收：账号选择页不内嵌账密/微信绑定他账号；已登录仅当前账号登录点；未登录微信账号列表/注册为顾客保留；更新 #3565/#3601 描述并标注 `#3805` | 用例是行为合同；不改用例会继续把旧多模式写进规格 |
| `docs/cases/profile.md` | 写 weapp「切换登录点」入口对所有已登录非游客 `!isGuest` 始终显示（#3487） | weapp 入口改为与 H5 一致：仅已登录非游客且 `GET /api/auth/login-contexts` 的 `contexts.length > 1` 显示，单登录点/游客/失败隐藏；补 `#3805`；补登出后游客态提供「用户名密码登录」入口到登录页 | 个人中心用例同步 Owner 裁定与登录流程可达性 |
| `docs/cases/navigation.md` | 写 weapp `#3487` `!isGuest` 常显、H5 多登录点 | 两端统一：仅当前账号多登录点显示「切换登录点」，点击分别 `/pages-weapp/account-select/index` 与 `/account-select`；标注 `#3805` | 导航说明同步 |
| `docs/topics/iam/iam-notes.md` | 写「用户名密码登录入口在登录点选择页对所有账户构成始终显示（#3487）」 | 改为：用户名密码登录归登录页（登录态之外），登录点选择页只负责登录点选择；已登录切换页仅当前账号登录点；补 `#3805` | IAM 主题说明与两端职责边界一致 |

## 1. 实现设计（实现前锁定）

### D1 共享入口门槛 + 两端 Profile

- `frontend-mobile/src/utils/accountSelect.mjs` 新增纯函数：
  `export function loginPointEntryVisible(contexts) { return Array.isArray(contexts) && contexts.length > 1 }`
  不修改既有 `buildLoginPoints` / `sortLoginPoints` / `currentLoginPointKey` / `isCurrentLoginPoint` / `loginContextFromClaims` / pending 纯函数语义。
- H5 `frontend-mobile/src/pages/Profile.jsx`：`fetchLoginPoints` 的成功判定改为 `loginPointEntryVisible(result.data?.contexts)`（删除本地 `loginPointCount > 1` 重复推导；状态可改为布尔 `showLoginPointSwitch`）；入口条件 `!isGuest && showLoginPointSwitch`；游客/无 token/`role === 'GUEST'` 不请求并置 false；失败 fail-closed false；保留 `useDidShow` / `loginSuccess` 重取。行为与 #3792 一致，只收敛重复谓词。
- weapp `frontend-mobile/src/pages-weapp/Profile.jsx`：
  - 新增 `showLoginPointSwitch` state（默认 false）与 `fetchLoginPoints` callback：读取 `getToken()` 与 `parseJWT` claims；无 token 或 `role === 'GUEST'` 置 false 不发请求；否则 `apiFetch(`${baseUrl}/auth/login-contexts`)`，`result.code === 20000 && loginPointEntryVisible(result.data?.contexts)` 置 true，其余/异常 fail-closed false（不阻断 Profile 其它数据、不弹错）。
  - 在 `useDidShow` 中调用 `fetchLoginPoints()`；在既有 `loginSuccess` 监听回调中调用 `fetchLoginPoints()`（依赖 `[baseUrl, fetchLoginPoints]`）；`handleLogout` 后置 false。
  - 入口渲染条件由 `!isGuest` 改为 `!isGuest && showLoginPointSwitch`，文案/样式/点击 `handleSwitchAccount`（`/pages-weapp/account-select/index`）保持不变。
  - 保留 `hasMultipleContexts`（本地 `login_contexts`）仅用于头部「多身份顾客」徽标（A23 可接受差异），不再作为入口门槛。
- 不修改 `handleGuestLogin` / `resolveLogin` 的 0/1/N 路由语义；`handleLogout` 仍 `reLaunch` 首页（用户回「我的」游客态走登录流程）。

### D2 weapp 已登录 AccountSelect 收敛（`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`）

- 模式判定（保持既有优先级）：
  1. `routeMode === 'pwd-select'`：读 `pwd_login_pending`，有效 → pending 视图；缺失/损坏/已过期 → 过期态 + 「返回登录」跳 `/pages-weapp/login/index`（不调用 `wx-accounts`）；
  2. `pwd_login_pending` 存在且合法：进入 pending 视图（不调用 `wx.login`/`wx-accounts`）；
  3. 有 token（`getToken()`）：**仅**请求 `GET /api/auth/login-contexts`（Bearer），成功后 `sortLoginPoints(buildLoginPoints([{user_id, contexts}]))` 渲染「当前账号登录点」；失败/缺 `contexts` → 既有错误态「无法加载当前账号登录点，请重试」+「重试」，不回落其它列表；**完全不再调用 `wx.login` 或 `/api/auth/wx-accounts`**；
  4. 无 token（登录流程中的未登录模式）：保留既有 prefetch / `wx.login` + `GET /api/auth/wx-accounts` 获取微信绑定账号列表，按共享比较器渲染登录点；`!hasCustomer` 保留「注册为顾客」跳 `/pages-weapp/profile-complete/index`；当前登录点徽标逻辑保留。
- 移除项：
  - 删除已登录模式「当前微信绑定账号」分区相关计算与 UI（`wxVisibleAccounts`、`wxContextItems`、`showWxSection`、`wxBindNames`、`wxAccountLabel`、`wxDiffHint` 文案/`WX_DIFF_HINT` 提示），删除已登录模式对 `/api/auth/wx-accounts` 的调用及点击微信绑定账号走 `/api/auth/wx-login-select` 的分支；
  - 删除「用户名密码登录」折叠面板与认证状态/函数（`showPwd`、`identifier`、`password`、`pwdLoggingIn`、`handlePwdLogin`、`Input` import、`getInputValue`）；**各模式均不再在账号选择页内嵌账密表单**；登录页 `pages-weapp/login/index` 是用户名密码登录唯一承载页；
  - 不在本页增加「使用其他账号登录」次级入口（Owner 明确不加）。
- 当前账号切换分支保持：点非当前项 → `POST /api/auth/login-select {context}`（Bearer），成功 `persistLogin3565` 写 token/refresh（set-or-clear）/`login_context`（带 `user_id`）/`login_contexts`（当前账号登录点全量）、清 `pwd_login_pending`、`eventBus.emit('loginSuccess')`、`switchTab('/pages-weapp/profile/index')`；当前项显示「当前登录点」徽标且点击不请求。
- pending 分支保持：点击项 `POST /api/auth/login-select {exchange_token, context}`；成功写 token/contexts 并清 pending/prefetch/wx token；`40110` 清 pending + 过期提示。
- 未登录分支保持：`handleContextLogin` 走 `POST /api/auth/wx-login-select {exchange_token, context, user_id}`（沿用既有 `wx_login_token` / 过期重试逻辑）。

### D3 登出后的登录流程可达

- `frontend-mobile/src/pages-weapp/Profile.jsx` 游客分支（`isGuest`）：在微信登录/注册主按钮下方增加次级文字链接「用户名密码登录」（Taro `View/Text`，样式与既有页面文字链接一致），点击 `Taro.navigateTo({ url: '/pages-weapp/login/index' })`；仅在 `isGuest` 渲染（已登录用户不显示）。
- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`：`goAccountSelect` 改为跳登录页 `Taro.redirectTo({ url: '/pages-weapp/login/index' })`（函数名可改为 `goLogin`），`mode !== 'member'` 条件下「用户名密码登录」链接文案不变；`mode=member` 仍隐藏。
- `frontend-mobile/src/pages-weapp/login/Login.jsx` 不改：既有「微信用户一键登录」+「用户名 / 邮箱 / 手机号 + 密码」+ 多上下文 `needs_context_selection` → `/account-select?mode=pwd-select` 链路保持可用。

### D4 测试与断言翻转

- 新增 `frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx`（vitest jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor`；参考 `h5-account-switch-3792.test.jsx` 与 `account-switch-3487.test.jsx` 的 fetch / Taro stub 模式）：
  - **R1 组**（`-t "R1 "`）：
    1. weapp Profile 多登录点 token（`/api/auth/login-contexts` 返回 2 contexts）：显示「切换登录点」，点击 `Taro.navigateTo` 收到 `/pages-weapp/account-select/index`；输出 `R1_WEAPP_MULTI_SWITCH=1`、`R1_WEAPP_SWITCH_NAV=1`。
    2. weapp Profile 单登录点 token（1 context）：等待 `/users/me` 与 `/api/auth/login-contexts` 完成后「切换登录点」不存在；输出 `R1_WEAPP_SINGLE_HIDDEN=1`。
    3. weapp Profile 无 token 游客 + GUEST token：均不请求 `/api/auth/login-contexts` 且不显示「切换登录点」；无 token 游客态显示「用户名密码登录」链接，点击 `Taro.navigateTo` 收到 `/pages-weapp/login/index`；输出 `R1_WEAPP_GUEST_HIDDEN=1`、`R1_GUEST_PWD_LOGIN_NAV=1`。
    4. weapp Profile `login-contexts` 500 失败：fail-closed 不显示入口；输出 `R1_WEAPP_FAIL_HIDDEN=1`。
    5. ProfileComplete（无 `mode=member`）真实渲染，点击「用户名密码登录」`Taro.redirectTo` 收到 `/pages-weapp/login/index`；输出 `R1_PROFILE_COMPLETE_PWD_NAV=1`。
    6. H5 Profile 回归：多 contexts（2 条）显示「切换登录点」→ `navigate('/account-select')`；单 context / 游客隐藏；输出 `R1_H5_MULTI_SWITCH=1`、`R1_H5_SINGLE_HIDDEN=1`。
    7. 用 `R1_VITEST_EXIT=0` 由 runner 输出并校验。
  - **R2 组**（`-t "R2 "`）：
    1. 已登录 AccountSelect：token + `/api/auth/login-contexts` 返回 4 条（3 组织 + 顾客，乱序输入）→ 渲染 4 个当前账号登录点（规范序、顾客最后，当前项徽标）；`document.body.textContent` 不含「当前微信绑定账号」「用户名密码登录」「注册为顾客」；fetch 调用中无 `/api/auth/wx-accounts` 与 `wx.login`；点击组织行发出 `POST /api/auth/login-select`（Bearer + `{context}`，无 `exchange_token`）并写 token/`login_context`/`login_contexts`、触发 `loginSuccess`；输出 `R2_SELECT_CURRENT_ROWS=4`、`R2_SELECT_NO_WX_CALL=1`、`R2_SELECT_NO_WX_SECTION=1`、`R2_SELECT_NO_PWD_FORM=1`、`R2_SELECT_NO_REGISTER=1`、`R2_SELECT_SWITCH_BEARER=1`、`R2_SELECT_SWITCH_SAVED=1`。
    2. 未登录 AccountSelect（prefetch 2 个微信绑定账号、无 token）：渲染 2 个登录点且无「用户名密码登录」表单；输出 `R2_UNLOGGED_NO_PWD=1`、`R2_UNLOGGED_ROWS=2`。
    3. pending AccountSelect（`?mode=pwd-select` + 合法 `pwd_login_pending` 2 contexts）：渲染 2 行，点击发出 `POST /api/auth/login-select {exchange_token, context}` 并清 pending；输出 `R2_PENDING_SELECT_OK=1`。
    4. 用 `R2_VITEST_EXIT=0` 由 runner 输出并校验。
- 既有测试翻转（见「被翻转的既有断言」）：
  - `account-switch-3487.test.jsx`：R1 改为 stub `/api/auth/login-contexts` 返回多上下文（2 条）才能显示入口；单上下文/游客不显示；R2 改为断言未登录 account-select **不再**显示「用户名密码登录」面板、仍渲染微信绑定登录点；移除旧账密提交/落盘断言，改由登录页既有测试承担。
  - `account-select-3565.test.jsx` R8：stub `/api/auth/login-contexts` 后断言已登录页只有当前账号登录点、不渲染「当前微信绑定账号」、不调用 `/api/auth/wx-accounts`、不渲染账密面板；点击当前项仍 `POST /api/auth/login-select` 带 Bearer；删除 `wx-login-select` 点击断言。
  - `account-select-3601.test.jsx` R4：改为断言已登录页不同 `user_id` 也不渲染微信绑定分区/提示、不调用 `/api/auth/wx-accounts`；保留当前账号加载失败/重试、pending 过期态与 `login_context` user_id 隔离断言；R2/R3 其余用例保持通过。
  - `h5-account-switch-3792.test.jsx` R4（Plan Delta Rev 2）：切换到 STAFF 组织上下文后，改为断言会员行/「会员B」不显示（符合 #3791 会员行 `!isStaff` 门控），保留徽标「卡丹萨 · 西铁营 · 管理员」、员工金刚区「订单管理」、权限缓存刷新与 `siteMemberCalls` Bearer 新 token 断言，并断言 `/users/me` 已以 `Bearer ${newOrgToken}` 重取；`H5_E2E_SWITCH_MEMBERSHIP_NEW` 输出改为 `H5_E2E_SWITCH_MEMBERSHIP_HIDDEN=1`。
- `account-select-3243.test.jsx` 全部用例为**无 token**（未登录/微信账号列表）模式，期望 4 行排序/徽标/当前标记保持成立，不需翻转；作为 R3 回归。

### D5 文档同步（先文档后代码）

按 `## Core Update` 更新 6 份文档；`docs/spec/api/api.md` 无端点/字段变化不修改；`docs/spec/features.md`、`docs/spec/permissions.md`、`README.md` 无冲突不修改。

### D6 证据 runner `scripts/verify-3805.sh`（新增）

- 沿用 `scripts/verify-3804.sh` / `scripts/verify-3792.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3805`；末行 `verify_lib_finish 3805`；支持 `r1|r2|r3|r4|all`；`verify_lib_dirty` 排除 `docs/evidence/3805` 与 `tmp`；重命令（vitest/eslint/build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测/依赖缺失 exit 2。
- `r1` → `docs/evidence/3805/R1-profile-entry-login-entry.txt`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/login-point-consistency-3805.test.jsx -t "R1 "`，收集 9 个 R1 token + `R1_VITEST_EXIT=0`。
- `r2` → `docs/evidence/3805/R2-account-select-logged-in.txt`：Node 22 同文件 `-t "R2 "`，收集 10 个 R2 token + `R2_VITEST_EXIT=0`。
- `r3` → `docs/evidence/3805/R3-regression-build.txt`：Node 22 ESLint 5 个源码文件（`src/pages/Profile.jsx src/pages-weapp/Profile.jsx src/pages-weapp/account-select/AccountSelect.jsx src/pages-weapp/profile-complete/ProfileComplete.jsx src/utils/accountSelect.mjs`，JSON 统计 `no-undef=0`，`R3_ESLINT_FILES=5`）+ 10 文件定向 vitest（`login-point-consistency-3805.test.jsx` 新用例、4 个翻转后既有用例 `account-switch-3487.test.jsx`/`account-select-3565.test.jsx`/`account-select-3601.test.jsx`/`h5-account-switch-3792.test.jsx`、5 个登录/Profile 回归 `account-select-3243.test.jsx`/`login-password-3565.test.jsx`/`login-password-3601.test.jsx`/`resolve-login-3487.test.jsx`/`profile-nav-layout-3764.test.jsx`；`passed=10`、`failed=0`）+ 清空 `dist`/`dist-weapp` 后 fresh `npm run build`（H5）+ `npm run build:weapp` + wxml 原生 HTML 探针（`<div|span|img|button|input|textarea|p|select|a>`，排除 `base.wxml`）。
- `r4` → `docs/evidence/3805/R4-doc-sync.txt`：只读 grep/静态断言 6 份文档（见 Verification Matrix R4 锚点 + 旧口径负例）。
- `/work` 在 fix commit 后干净树运行 `bash scripts/verify-3805.sh all` 生成 R1–R4 产物，再生成 `docs/evidence/3805/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 selector 返回的 5 个模块）与 `docs/evidence/3805/pre-ready-3805.json`。

## 被翻转的既有断言（语义变更强制清单）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx:5-11,70-116` | 纯顾客/员工 Profile 无 `/api/auth/login-contexts` 也显示「切换登录点」，游客不显示 | 仅 `/api/auth/login-contexts` 返回 `contexts.length > 1` 时显示；单上下文隐藏、游客仍隐藏；fixture 增补 login-contexts stub | Owner 裁定 A：入口仅当前账号 `loginPointCount > 1`；#3805 替代 #3487 常显语义 |
| `frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx:129-217` | 未登录 account-select 常显「用户名密码登录」并可提交 `/api/auth/login`、落盘 token、清旧上下文 | account-select 不再渲染用户名密码登录面板（未登录/已登录均移除）；未登录仍渲染微信绑定登录点；账号密码登录改由 `/pages-weapp/login/index` 承载 | Owner 裁定 A：认证表单不在登录点选择页；#3805 替代 #3487 D2 |
| `frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx:7-8,178-297` | 已登录 account-select 调用 `/api/auth/wx-accounts`、不同 user_id 显示「当前微信绑定账号」分区、可点击走 `/api/auth/wx-login-select` | 已登录 account-select 只请求 `/api/auth/login-contexts` 并只渲染当前账号登录点；不调用 `/api/auth/wx-accounts`、不渲染微信绑定分区、无 `/api/auth/wx-login-select` 点击路径；当前账号项切换仍走 Bearer `POST /api/auth/login-select` | Owner 裁定 A：已登录切换页不内嵌微信绑定他账号登录 |
| `frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx:9-12,252-402` | 已登录 account-select 不同 user_id 显示「当前微信绑定账号」标题 + 跨账号提示，点击走 `/api/auth/wx-login-select` | 已登录 account-select 无论微信绑定账号是否不同都不显示微信绑定分区/跨账号提示、不调用 `/api/auth/wx-accounts`；保留当前账号加载失败/重试、pending 过期/隔离与 `login_context` user_id 精确匹配断言 | Owner 裁定 A；#3601 跨账号分区属于被移除的登录流程能力（移至登录页/未登录流程） |
| `frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx:337-417` | 切换到 STAFF 组织上下文后断言 DOM 显示成员新会员「会员B」并输出 `H5_E2E_SWITCH_MEMBERSHIP_NEW=1` | 切换到 STAFF 组织上下文后断言会员行/「会员B」不显示（`!isStaff` 门控，符合 #3791），保留徽标/员工金刚区/权限缓存/`siteMemberCalls` Bearer 新 token 与 `/users/me` 新 token 重取断言；输出 `H5_E2E_SWITCH_MEMBERSHIP_HIDDEN=1` | #3791 已把会员行门控为 `!isStaff && user?.membership_level_id`，STAFF 上下文按规格隐藏会员行；评论 #4 plan_gap |
| `docs/spec/ui/ui.md:1233-1244,2087-2101` | weapp 入口 `!isGuest` 常显；已登录 account-select 含微信绑定分区/账密面板；用户名密码登录始终显示 | 两端入口 `contexts.length > 1`；已登录 account-select 仅当前账号登录点；密码登录归登录页；未登录微信账号列表/注册保留 | `## Core Update` 规格口径翻转 |
| `docs/cases/account-select.md:66-94,150-161,214-228,275-296` | 登录点选择页控件含「用户名密码登录链接」；注册页链接目标 `/account-select`；入口 `!isGuest` 常显 | 登录点选择页无账密链接；注册页链接目标 `/pages-weapp/login/index`；入口 `loginPointCount > 1`；已登录仅当前账号登录点 | 用例口径翻转 |
| `docs/cases/profile.md:149`、`docs/cases/navigation.md:74`、`docs/cases/h5-weapp-differences.md:63`、`docs/topics/iam/iam-notes.md:75` | weapp 入口 `!isGuest` 常显；A37 写 weapp 另有微信绑定分区/账密；IAM 写账密入口在账号选择页始终显示 | 两端统一 `loginPointCount > 1`；A37 登记两端已登录页一致 + 剩余登录流程机制差异；账密入口归登录页 | 文档口径翻转，防旧断言固化 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 两端 Profile 入口统一 `loginPointCount > 1`（weapp 多/单/游客/失败 + H5 回归）与登出后登录流程可达（游客 Profile / ProfileComplete → 登录页） | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx` | `bash scripts/verify-3805.sh r1`（Node 22 vitest jsdom 真实 `render(` + `fireEvent.click` + `screen` + `waitFor`；weapp Profile/ProfileComplete + H5 Profile `MemoryRouter`） | 多登录点（2 contexts）/ 单登录点（1 context）/ 无 token 游客 / GUEST token / `login-contexts` 500；ProfileComplete 无 `mode=member` | weapp + H5（jsdom 真实渲染） | weapp 多登录点显示「切换登录点」点击 `Taro.navigateTo` 目标 `/pages-weapp/account-select/index`；单/游客/GUEST/失败均不显示且隐藏态输出；游客态显示「用户名密码登录」点击目标 `/pages-weapp/login/index`；ProfileComplete「用户名密码登录」点击 `Taro.redirectTo` `/pages-weapp/login/index`；H5 多/单/游客回归与 #3792 一致；tokens `R1_WEAPP_MULTI_SWITCH=1` `R1_WEAPP_SWITCH_NAV=1` `R1_WEAPP_SINGLE_HIDDEN=1` `R1_WEAPP_GUEST_HIDDEN=1` `R1_WEAPP_FAIL_HIDDEN=1` `R1_GUEST_PWD_LOGIN_NAV=1` `R1_PROFILE_COMPLETE_PWD_NAV=1` `R1_H5_MULTI_SWITCH=1` `R1_H5_SINGLE_HIDDEN=1` `R1_VITEST_EXIT=0` | `bash scripts/verify-3805.sh r1` → `docs/evidence/3805/R1-profile-entry-login-entry.txt` |
| R2 weapp 已登录 account-select 仅当前账号登录点（不调用 wx-accounts、无微信绑定分区/账密/注册），当前账号 Bearer 切换可用；未登录微信账号列表与 pending 选择保留 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx` | `bash scripts/verify-3805.sh r2`（Node 22 vitest jsdom 真实 `render(` + `fireEvent.click` + `screen` + `waitFor`） | 已登录 token + 4 contexts（3 组织 + 顾客，乱序输入）；未登录 prefetch 2 账号；`?mode=pwd-select` + 合法 pending 2 contexts | weapp（jsdom） | 已登录渲染 4 行当前账号登录点（排序规范、当前徽标），无「当前微信绑定账号」「用户名密码登录」「注册为顾客」文本；fetch 无 `/api/auth/wx-accounts`；点击组织行 `POST /api/auth/login-select` 带 Bearer 与 `{context}` 并写 token/context/contexts + `loginSuccess`；未登录渲染 2 行且无账密表单；pending 渲染 2 行点击 `POST /api/auth/login-select {exchange_token, context}` 并清 pending；tokens `R2_SELECT_CURRENT_ROWS=4` `R2_SELECT_NO_WX_CALL=1` `R2_SELECT_NO_WX_SECTION=1` `R2_SELECT_NO_PWD_FORM=1` `R2_SELECT_NO_REGISTER=1` `R2_SELECT_SWITCH_BEARER=1` `R2_SELECT_SWITCH_SAVED=1` `R2_UNLOGGED_NO_PWD=1` `R2_UNLOGGED_ROWS=2` `R2_PENDING_SELECT_OK=1` `R2_VITEST_EXIT=0` | `bash scripts/verify-3805.sh r2` → `docs/evidence/3805/R2-account-select-logged-in.txt` |
| R3 ESLint + 10 文件定向 page-smoke（新用例 + 翻转后的 4 个既有用例 + 5 个登录/Profile 回归）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`frontend-mobile/src/utils/accountSelect.mjs`、`frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx`、`frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx`、`frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx`、`frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx`、`scripts/verify-3805.sh` | `bash scripts/verify-3805.sh r3`（Node 22 ESLint JSON + 10 文件 `vitest run --config vitest.config.js` + 清空 dist 后 `npm run build` / `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；依赖可用；含翻转后的既有断言与未登录模式回归 | H5 构建 + weapp 构建/探针 + 定向回归 | `R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_ESLINT_FILES=5` `R3_REGRESSION_EXIT=0` `R3_REGRESSION_FILES_PASSED=10` `R3_REGRESSION_FAILED=0` `R3_H5_BUILD_EXIT=0` `R3_H5_DIST_INDEX=1` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | `bash scripts/verify-3805.sh r3` → `docs/evidence/3805/R3-regression-build.txt` |
| R4 核心/差异/用例/主题文档同步静态审计（两端入口统一、已登录 account-select 职责边界、密码登录归登录页） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md`、`docs/topics/iam/iam-notes.md`、`scripts/verify-3805.sh` | `bash scripts/verify-3805.sh r4`（只读 grep/静态断言） | 修后干净工作树；先文档后代码 | 文档（静态，非 UI 声称） | ui.md 含 `#3805`、weapp 入口 `contexts.length > 1`、已登录 account-select 仅当前账号登录点/无微信绑定分区/无账密且无旧 `!isGuest` 常显句；h5-weapp-differences 的 A37 含 `#3805` 且不再写 weapp `!isGuest` 常显/已登录另有微信绑定分区；account-select.md/profile.md/navigation.md/iam-notes.md 均含 `#3805` 与新口径且旧「始终显示用户名密码登录」「已登录切换页分区（#3565）」句已移除；tokens `R4_UI_ENTRY_UNIFIED=1` `R4_UI_ACCOUNT_SELECT_SCOPE=1` `R4_DIFF_A37_UPDATED=1` `R4_CASE_ACCOUNT_SELECT_UPDATED=1` `R4_CASE_PROFILE_UPDATED=1` `R4_CASE_NAV_UPDATED=1` `R4_IAM_NOTES_UPDATED=1` `R4_DOC_AUDIT_EXIT=0` | `bash scripts/verify-3805.sh r4` → `docs/evidence/3805/R4-doc-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom `render(` + `fireEvent.click` + `screen` 断言 weapp/H5 Profile 入口四态与游客/注册页登录页入口 |
| R2 | render | jsdom 真实渲染断言已登录 account-select 仅当前账号登录点、无 wx 请求/分区/账密，未登录与 pending 登录流程回归 |
| R3 | static | Node 22 ESLint + 10 文件定向 vitest + fresh H5/weapp 构建 + wxml 原生 HTML 探针（UI 新行为由 R1/R2 真实 render 承担；Owner 豁免见 Decision Lock D7） |
| R4 | static | 只读文档静态锚点 + 旧口径负例（非 UI，不适用 render） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom；weapp Profile：token（role USER，`/api/auth/login-contexts` 分别返回 2 条/1 条/500）+ 无 token 游客 + GUEST token；`/users/me`、`/notifications/unread-count`、`/site-members/me`、`/user/invitations/pending`、`/user/orders/counts` 桩；ProfileComplete 无 `mode=member`；H5 Profile：多/单/游客与 `MemoryRouter` + 路由探针 | `bash scripts/verify-3805.sh r1`（vitest `login-point-consistency-3805.test.jsx -t "R1 "`） | `docs/evidence/3805/R1-profile-entry-login-entry.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_WEAPP_MULTI_SWITCH=1` `R1_WEAPP_SWITCH_NAV=1` `R1_WEAPP_SINGLE_HIDDEN=1` `R1_WEAPP_GUEST_HIDDEN=1` `R1_WEAPP_FAIL_HIDDEN=1` `R1_GUEST_PWD_LOGIN_NAV=1` `R1_PROFILE_COMPLETE_PWD_NAV=1` `R1_H5_MULTI_SWITCH=1` `R1_H5_SINGLE_HIDDEN=1` `R1_VITEST_EXIT=0` | 仍用 `!isGuest` 常显 → `R1_WEAPP_SINGLE_HIDDEN=0` / `R1_WEAPP_GUEST_HIDDEN=0`；失败仍显示 → `R1_WEAPP_FAIL_HIDDEN=0`；导航不是 account-select → `R1_WEAPP_SWITCH_NAV=0`；游客/注册页用户名密码登录不跳登录页 → `R1_GUEST_PWD_LOGIN_NAV=0` / `R1_PROFILE_COMPLETE_PWD_NAV=0`；H5 门槛被破坏 → `R1_H5_SINGLE_HIDDEN=0` |
| R2 | jsdom；已登录 token（userA）+ `/api/auth/login-contexts` 4 contexts（3 org + customer 乱序）+ `/api/auth/login-select` 返回新 token；未登录 prefetch 2 账号（含非顾客/顾客）+ exchange_token；`?mode=pwd-select` + 合法 pending 2 contexts；`wxLogin` mock | `bash scripts/verify-3805.sh r2`（vitest `login-point-consistency-3805.test.jsx -t "R2 "`） | `docs/evidence/3805/R2-account-select-logged-in.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_SELECT_CURRENT_ROWS=4` `R2_SELECT_NO_WX_CALL=1` `R2_SELECT_NO_WX_SECTION=1` `R2_SELECT_NO_PWD_FORM=1` `R2_SELECT_NO_REGISTER=1` `R2_SELECT_SWITCH_BEARER=1` `R2_SELECT_SWITCH_SAVED=1` `R2_UNLOGGED_NO_PWD=1` `R2_UNLOGGED_ROWS=2` `R2_PENDING_SELECT_OK=1` `R2_VITEST_EXIT=0` | 已登录仍调用 `/api/auth/wx-accounts` → `R2_SELECT_NO_WX_CALL=0`；渲染微信绑定分区/跨账号提示 → `R2_SELECT_NO_WX_SECTION=0`；仍渲染用户名密码登录/注册为顾客 → `R2_SELECT_NO_PWD_FORM=0` / `R2_SELECT_NO_REGISTER=0`；切换缺 Bearer 或缺 `{context}` 或未写上下文 → `R2_SELECT_SWITCH_BEARER=0` / `R2_SELECT_SWITCH_SAVED=0`；移除过度导致未登录/pending 列表断裂 → `R2_UNLOGGED_ROWS!=2` / `R2_PENDING_SELECT_OK=0` |
| R3 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；5 个源码文件；10 文件定向 page-smoke（新用例 + 4 个翻转后既有用例：account-switch-3487、account-select-3565、account-select-3601、h5-account-switch-3792 + 5 个登录/Profile 回归：account-select-3243、login-password-3565、login-password-3601、resolve-login-3487、profile-nav-layout-3764）；清空 `dist`/`dist-weapp` 后 fresh 双构建；wxml 原生 HTML 探针 | `bash scripts/verify-3805.sh r3` | `docs/evidence/3805/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_ESLINT_FILES=5` `R3_REGRESSION_EXIT=0` `R3_REGRESSION_FILES_PASSED=10` `R3_REGRESSION_FAILED=0` `R3_H5_BUILD_EXIT=0` `R3_H5_DIST_INDEX=1` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | ESLint 非 0 或 `no-undef` 非 0 或文件数不对；任一既有/新用例失败、通过文件数不为 10 或存在 failed；H5/weapp 构建失败、缺 `dist/index.html` 或 wxml 原生 HTML 命中非 0；任一 token 偏离期望值 |
| R4 | 修后 `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md`、`docs/topics/iam/iam-notes.md`（先文档后代码） | `bash scripts/verify-3805.sh r4`（只读文档静态审计） | `docs/evidence/3805/R4-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_UI_ENTRY_UNIFIED=1` `R4_UI_ACCOUNT_SELECT_SCOPE=1` `R4_DIFF_A37_UPDATED=1` `R4_CASE_ACCOUNT_SELECT_UPDATED=1` `R4_CASE_PROFILE_UPDATED=1` `R4_CASE_NAV_UPDATED=1` `R4_IAM_NOTES_UPDATED=1` `R4_DOC_AUDIT_EXIT=0` | ui.md 缺 `#3805`/`contexts.length > 1`/已登录仅当前账号登录点任一或残留旧 `!isGuest` 常显句 → 对应 token 归零；A37 缺 `#3805` 或仍写「另有微信绑定账号分区、用户名密码登录」→ `R4_DIFF_A37_UPDATED=0`；account-select/profile/navigation/iam-notes 缺 `#3805` 或残留旧口径句 → 对应 token 归零；审计脚本异常 → `R4_DOC_AUDIT_EXIT` 非 0 |

### Assertions

- **R1**：`R1_WEAPP_MULTI_SWITCH=1`、`R1_WEAPP_SWITCH_NAV=1`、`R1_WEAPP_SINGLE_HIDDEN=1`、`R1_WEAPP_GUEST_HIDDEN=1`、`R1_WEAPP_FAIL_HIDDEN=1`、`R1_GUEST_PWD_LOGIN_NAV=1`、`R1_PROFILE_COMPLETE_PWD_NAV=1`、`R1_H5_MULTI_SWITCH=1`、`R1_H5_SINGLE_HIDDEN=1`、`R1_VITEST_EXIT=0`。用户面语义：真实 DOM 中「切换登录点」显隐由 API `contexts.length > 1` 决定，游客/注册页通过明确文字入口进入登录页。
- **R2**：`R2_SELECT_CURRENT_ROWS=4`、`R2_SELECT_NO_WX_CALL=1`、`R2_SELECT_NO_WX_SECTION=1`、`R2_SELECT_NO_PWD_FORM=1`、`R2_SELECT_NO_REGISTER=1`、`R2_SELECT_SWITCH_BEARER=1`、`R2_SELECT_SWITCH_SAVED=1`、`R2_UNLOGGED_NO_PWD=1`、`R2_UNLOGGED_ROWS=2`、`R2_PENDING_SELECT_OK=1`、`R2_VITEST_EXIT=0`。用户面语义：已登录账号选择页只展示当前账号登录点；认证表单不在本页；点击当前项发出 Bearer `POST /api/auth/login-select {context}` 并更新会话；未登录微信登录点列表与 pending 多上下文选择不断链。
- **R3**：`R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、`R3_ESLINT_FILES=5`、`R3_REGRESSION_EXIT=0`、`R3_REGRESSION_FILES_PASSED=10`、`R3_REGRESSION_FAILED=0`、`R3_H5_BUILD_EXIT=0`、`R3_H5_DIST_INDEX=1`、`R3_WEAPP_BUILD_EXIT=0`、`R3_WEAPP_RAW_HTML=0`。
- **R4**：`R4_UI_ENTRY_UNIFIED=1`、`R4_UI_ACCOUNT_SELECT_SCOPE=1`、`R4_DIFF_A37_UPDATED=1`、`R4_CASE_ACCOUNT_SELECT_UPDATED=1`、`R4_CASE_PROFILE_UPDATED=1`、`R4_CASE_NAV_UPDATED=1`、`R4_IAM_NOTES_UPDATED=1`、`R4_DOC_AUDIT_EXIT=0`。
- **provenance**：4 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3805` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行；不得使用 `tmp/` 或仓库外路径作为产物；不以构建通过/静态 grep 替代 R1/R2 的 render 证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3805/R1-profile-entry-login-entry.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3805/R2-account-select-logged-in.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3805/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3805/R4-doc-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3805.sh r1` | `docs/evidence/3805/R1-profile-entry-login-entry.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；单文件 vitest `-t "R1 "` + `render(` + `fireEvent` + `screen`，输出 `R1_WEAPP_MULTI_SWITCH=1` `R1_WEAPP_SWITCH_NAV=1` `R1_WEAPP_SINGLE_HIDDEN=1` `R1_WEAPP_GUEST_HIDDEN=1` `R1_WEAPP_FAIL_HIDDEN=1` `R1_GUEST_PWD_LOGIN_NAV=1` `R1_PROFILE_COMPLETE_PWD_NAV=1` `R1_H5_MULTI_SWITCH=1` `R1_H5_SINGLE_HIDDEN=1` `R1_VITEST_EXIT=0` | `R1_WEAPP_MULTI_SWITCH=1` `R1_WEAPP_SWITCH_NAV=1` `R1_WEAPP_SINGLE_HIDDEN=1` `R1_WEAPP_GUEST_HIDDEN=1` `R1_WEAPP_FAIL_HIDDEN=1` `R1_GUEST_PWD_LOGIN_NAV=1` `R1_PROFILE_COMPLETE_PWD_NAV=1` `R1_H5_MULTI_SWITCH=1` `R1_H5_SINGLE_HIDDEN=1` `R1_VITEST_EXIT=0` | 仍用 `!isGuest` 常显 → `R1_WEAPP_SINGLE_HIDDEN=0` / `R1_WEAPP_GUEST_HIDDEN=0`；失败仍显示 → `R1_WEAPP_FAIL_HIDDEN=0`；导航目标不是 account-select → `R1_WEAPP_SWITCH_NAV=0`；游客/注册页用户名密码登录不跳登录页 → `R1_GUEST_PWD_LOGIN_NAV=0` / `R1_PROFILE_COMPLETE_PWD_NAV=0`；H5 门槛被破坏 → `R1_H5_SINGLE_HIDDEN=0` | dev |
| R2 | `bash scripts/verify-3805.sh r2` | `docs/evidence/3805/R2-account-select-logged-in.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；单文件 vitest `-t "R2 "` + `render(` + `fireEvent` + `screen`，输出 `R2_SELECT_CURRENT_ROWS=4` `R2_SELECT_NO_WX_CALL=1` `R2_SELECT_NO_WX_SECTION=1` `R2_SELECT_NO_PWD_FORM=1` `R2_SELECT_NO_REGISTER=1` `R2_SELECT_SWITCH_BEARER=1` `R2_SELECT_SWITCH_SAVED=1` `R2_UNLOGGED_NO_PWD=1` `R2_UNLOGGED_ROWS=2` `R2_PENDING_SELECT_OK=1` `R2_VITEST_EXIT=0` | `R2_SELECT_CURRENT_ROWS=4` `R2_SELECT_NO_WX_CALL=1` `R2_SELECT_NO_WX_SECTION=1` `R2_SELECT_NO_PWD_FORM=1` `R2_SELECT_NO_REGISTER=1` `R2_SELECT_SWITCH_BEARER=1` `R2_SELECT_SWITCH_SAVED=1` `R2_UNLOGGED_NO_PWD=1` `R2_UNLOGGED_ROWS=2` `R2_PENDING_SELECT_OK=1` `R2_VITEST_EXIT=0` | 已登录仍调用 `/api/auth/wx-accounts` → `R2_SELECT_NO_WX_CALL=0`；渲染微信绑定分区/跨账号提示 → `R2_SELECT_NO_WX_SECTION=0`；仍渲染用户名密码登录/注册为顾客 → `R2_SELECT_NO_PWD_FORM=0` / `R2_SELECT_NO_REGISTER=0`；切换缺 Bearer/context 或未写会话 → `R2_SELECT_SWITCH_BEARER=0` / `R2_SELECT_SWITCH_SAVED=0`；未登录或 pending 列表断裂 → `R2_UNLOGGED_ROWS!=2` / `R2_PENDING_SELECT_OK=0` | dev |
| R3 | `bash scripts/verify-3805.sh r3` | `docs/evidence/3805/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；Node 22 ESLint 5 文件 + 10 文件定向 vitest + fresh `npm run build`/`npm run build:weapp` + wxml 探针，输出 `R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_ESLINT_FILES=5` `R3_REGRESSION_EXIT=0` `R3_REGRESSION_FILES_PASSED=10` `R3_REGRESSION_FAILED=0` `R3_H5_BUILD_EXIT=0` `R3_H5_DIST_INDEX=1` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | `R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_ESLINT_FILES=5` `R3_REGRESSION_EXIT=0` `R3_REGRESSION_FILES_PASSED=10` `R3_REGRESSION_FAILED=0` `R3_H5_BUILD_EXIT=0` `R3_H5_DIST_INDEX=1` `R3_WEAPP_BUILD_EXIT=0` `R3_WEAPP_RAW_HTML=0` | ESLint 非 0 / `no-undef` 非 0 / 文件数 ≠5；定向回归失败、通过文件数 ≠10 或 failed 非 0；H5 构建失败/缺 `dist/index.html`；weapp 构建失败或 wxml 原生 HTML 命中非 0 | dev |
| R4 | `bash scripts/verify-3805.sh r4` | `docs/evidence/3805/R4-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；只读文档静态审计，输出 `R4_UI_ENTRY_UNIFIED=1` `R4_UI_ACCOUNT_SELECT_SCOPE=1` `R4_DIFF_A37_UPDATED=1` `R4_CASE_ACCOUNT_SELECT_UPDATED=1` `R4_CASE_PROFILE_UPDATED=1` `R4_CASE_NAV_UPDATED=1` `R4_IAM_NOTES_UPDATED=1` `R4_DOC_AUDIT_EXIT=0` | `R4_UI_ENTRY_UNIFIED=1` `R4_UI_ACCOUNT_SELECT_SCOPE=1` `R4_DIFF_A37_UPDATED=1` `R4_CASE_ACCOUNT_SELECT_UPDATED=1` `R4_CASE_PROFILE_UPDATED=1` `R4_CASE_NAV_UPDATED=1` `R4_IAM_NOTES_UPDATED=1` `R4_DOC_AUDIT_EXIT=0` | ui.md 缺 `#3805`/`contexts.length > 1`/已登录仅当前账号登录点或残留旧 `!isGuest` 常显句 → 对应 token 归零；A37 缺 `#3805` 或仍写已登录另有微信绑定分区/账密 → `R4_DIFF_A37_UPDATED=0`；account-select/profile/navigation/iam-notes 缺 `#3805` 或残留旧口径句 → 对应 token 归零；审计异常 → `R4_DOC_AUDIT_EXIT` 非 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Owner 裁定（#3805 评论 2026-12-29T14:33:42Z）：统一口径 A（H5 职责分离）；入口仅 `loginPointCount > 1`；已登录 account-select 仅当前账号登录点、不内嵌用户名密码/微信绑定他账号登录；其他账号登录走退出登录后的登录流程；不额外增加次级入口。
  2. 实现真值（baseline `origin/develop` @ `9035ed304`）：H5 `Profile.jsx:176,182-200,398-408`、`AccountSelect.jsx:20-213`；weapp `pages-weapp/Profile.jsx:230-237,367-386,411-458`、`pages-weapp/account-select/AccountSelect.jsx:70-123,178-247,406-459,522-616`、`pages-weapp/profile-complete/ProfileComplete.jsx:284-286,430`、`pages-weapp/login/Login.jsx`；共享纯函数 `utils/accountSelect.mjs`。
  3. 端点权威：`backend/main.go` 注册表；`bash scripts/api-endpoint-check.sh --extract` 已列出本计划引用的全部 已注册的 /api/auth 端点（见下表），本单不新增/修改后端路由。
  4. 文档权威：`AGENTS.md` `## Core Documents` 与 H5↔weapp 强制同步要求；`docs/spec/ui/ui.md` §2.6.4a / §2.24；`docs/cases/h5-weapp-differences.md` A37；`docs/cases/account-select.md` P-05；`docs/cases/profile.md`；`docs/cases/navigation.md`；`docs/topics/iam/iam-notes.md`。
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + taro-shim + taro-stub + setup）；`frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx`（Profile/AccountSelect 渲染 + Taro spy + fetch 桩）、`account-select-3565/3601.test.jsx`（已登录/ pending /错误态）、`h5-account-switch-3792.test.jsx`（H5 `MemoryRouter` + `render(`）、`login-password-3601.test.jsx`（Login 页输入 helper）。
- **差异核对（只读，baseline `origin/develop` @ `9035ed304`）**：F1–F8 为现状与 Owner 裁定差异清单（含评论 #4 plan_gap 的 `h5-account-switch-3792` R4 会员断言翻转，见 Plan Delta Rev 2）；差异均落在前端 + 文档，无后端/迁移/新端点；若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入拒绝**
  - `GET /api/auth/login-contexts` 失败/非 `20000`/缺 `contexts`/网络异常：Profile 置 `showLoginPointSwitch=false`（隐藏入口，不阻断其它数据）；AccountSelect 保持既有错误态「无法加载当前账号登录点，请重试」+「重试」，不回落其它列表、不调用 `wx-accounts`。
  - 无 token / `role=GUEST`：不请求 `login-contexts`，不显示入口；已登录 AccountSelect 由 Profile/路由进入时若无 token 走未登录登录流程分支（不误显示当前账号登录点）。
  - `pwd_login_pending` 缺失/损坏/过期：保持既有「登录选择已失效，请返回重新登录」+「返回登录」跳登录页，清坏 pending，不调用 `wx-accounts`。
  - `login_context` 坏 JSON/跨账号：AccountSelect 读取失败保持空 key（不显示当前徽标），不误禁其它行点击；`currentLoginPointKey`/`isCurrentLoginPoint` 既有 user_id 隔离保持。
  - `POST /api/auth/login-select` 失败：沿用 `resolveErrorMessage` toast，保持当前 token/页面，不写半截状态。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/auth/login-contexts` | `backend/handlers/auth_login_contexts_3565.go`；`backend/main.go` | Profile 入口门槛与 AccountSelect 当前账号登录点只读消费；本单不改后端 |
| `POST /api/auth/login-select` | `backend/main.go` | 已登录当前账号上下文切换（Bearer）与 pending 账密多上下文选择（exchange_token）；只读消费既有契约 |
| `GET /api/auth/wx-accounts` | `backend/main.go` | 未登录 AccountSelect 微信绑定账号列表（登录流程保留）；已登录模式不再调用 |
| `POST /api/auth/wx-login-select` | `backend/main.go` | 未登录微信绑定登录点选择；已登录模式不再调用 |
| `POST /api/auth/login` | `backend/main.go` | 登录页用户名密码登录；本轮文档/可达性不改协议 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3805/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check --extract` / `plan-lint` / `contract-tokens --lint-plan`），未运行 Node/vitest/build/eslint/全量 pre-ready/未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
  2. vitest jsdom 不是真实微信小程序，但 R1/R2 用既有 `@tarojs/components` shim + `@tarojs/taro` stub 真实渲染 DOM、点击与 `Taro.navigateTo/redirectTo` spy；weapp fresh 构建与 wxml 原生 HTML 探针由 R3 兜底。
  3. R3 定向 10 文件避开全量 `npm run smoke` 慢/基线噪声；不运行全量 Go 测试（本单未改后端）；重命令单条持锁。
  4. 可见性/观感截图与真机回评属 acceptance 人工确认（D9），不作为 `/work` 未完成项，也不以静态探针替代 R1/R2 的 render 证据；token 唯一源为本计划合同表。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|---|---|
| D1 | 入口门槛统一：`accountSelect.mjs` 新增 `loginPointEntryVisible(contexts)`（非数组/false；`length > 1` 才 true）；H5 与 weapp Profile 共用；weapp 通过 `GET /api/auth/login-contexts`（Bearer，游客/无 token 不请求）读取，失败/加载中 fail-closed 隐藏；`login_contexts` 仅继续用于 weapp 头部多身份徽标 | Architect 已锁定（Owner 裁定 A） |
| D2 | 已登录 AccountSelect 收敛：仅请求 `GET /api/auth/login-contexts` 并只渲染「当前账号登录点」；不再调用 `wx.login`/`/api/auth/wx-accounts`；删除微信绑定分区/跨账号提示/用户名密码折叠面板/`handlePwdLogin`；各模式账密表单移除；未登录微信账号列表与「注册为顾客」、pending `mode=pwd-select` 保留；不添加「使用其他账号登录」次级入口 | Architect 已锁定（Owner 裁定 A + 登录流程不断链） |
| D3 | 登录流程可达：weapp 游客态 Profile 增加「用户名密码登录」→ `/pages-weapp/login/index`；`ProfileComplete` 账密链接同样改跳 `/pages-weapp/login/index`（`mode=member` 仍隐藏）；不改 `Login.jsx` 认证逻辑与 `resolveLogin` 0/1/N 路由 | Architect 已锁定（Owner 裁定「其他账号登录走退出登录后的登录流程」） |
| D4 | 共享纯函数边界：只新增 `loginPointEntryVisible`，不改既有 `buildLoginPoints`/`sortLoginPoints`/`currentLoginPointKey`/`isCurrentLoginPoint`/`loginContextFromClaims`/pending 解析语义；weapp 未登录模式继续复用共享比较器 | Architect 已锁定（R3 account-select-3243 回归） |
| D5 | 既有断言翻转：`account-switch-3487`（入口常显→多登录点门槛；账密面板移除）、`account-select-3565` R8 与 `account-select-3601` R4（已登录 wx 绑定分区/跨账号提示/`wx-login-select`→仅当前账号登录点、无 wx 调用）、`h5-account-switch-3792` R4（STAFF 上下文会员行按 #3791 隐藏，保留徽标/员工区/权限/`siteMemberCalls` 新 token 与 `/users/me` 新 token 重取断言）；`account-select-3243` 为无 token 模式保持通过 | Architect 已锁定（见翻转清单；Rev 2 吸收评论 #4 plan_gap） |
| D6 | 文档与差异登记：Core Update 先行同步 `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`（A37 修订）、`docs/cases/account-select.md`、`docs/cases/profile.md`、`docs/cases/navigation.md`、`docs/topics/iam/iam-notes.md`；`docs/spec/api/api.md`/`features.md`/`permissions.md`/`README.md` 无冲突不改 | Architect 已锁定（R4 静态审计） |
| D7 | UI static exemption：R3/R4 为静态构建/回归/文档行（`evidence_type: static`），无 UI 新行为声称；UI 新行为由 R1/R2 真实 `render(` + `fireEvent` + `screen`（@testing-library/react）承担；给予 Architect 豁免 | Architect 已锁定 |
| D8 | 选择器/标签登记：`WARN:CHECK_UNKNOWN_TAG enhancement`/`frontend`/`weapp`/`h5`/`core-doc` 为流程/平台/文档标签；selector 返回 5 模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED` | Architect 已锁定 |
| D9 | 人工回评：jsdom 渲染 + fresh H5/weapp 构建证明代码路径/控件可达；预生产 H5/weapp 真机账号（如 `linwx1978@163.com` 的 3 组织 + 顾客）登录点切换、退出后用户名密码登录登录页目视核对由 acceptance 阶段人工清单承接（AI 无生产账号与真机） | 不阻塞代码验收；若人工回评失败，回本单修代码，不伪造真机证据 |
| D10 | Plan Delta Rev 2：`h5-account-switch-3792.test.jsx` R4 会员断言按 #3791 翻转（STAFF 上下文隐藏会员行），输出改为 `H5_E2E_SWITCH_MEMBERSHIP_HIDDEN=1`；该文件纳入 Files 与翻转清单；R3 仍为 10 文件 passed=10；`scripts/verify-3792.sh`（已关闭 #3792 历史 runner）不改不重跑 | Architect 已锁定（评论 #4 plan_gap Option 1） |

## Out of Scope

- 不修改后端 / IAM / 中间件 / 登录协议 / 数据库模型 / 迁移 / API 契约：不新增任何后端路由，不改 `GET /api/auth/login-contexts`、`POST /api/auth/login-select`、`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`、`POST /api/auth/login` 的请求/响应/错误码；不改 `docs/spec/api/api.md`。
- 不修改 H5 `/account-select`（`frontend-mobile/src/pages/AccountSelect.jsx`）的现有范围与样式；不修改 H5 OAuth 登录流程与 `App-H5.jsx` 路由；不改登录页 `pages-weapp/login/Login.jsx` 的认证/多上下文分流逻辑（只作为登录流程目标入口）。
- 不修改 weapp 未登录 AccountSelect 的微信登录点选择（`/api/auth/wx-login-select`）与 pending（`mode=pwd-select`）选择逻辑；不删除待处理 `pwd_login_pending`、`wx_accounts_prefetched` 缓存口径；不修改 `resolveLogin` 0/1/N 路由；不修改 `pages-weapp/login` / `profile-complete` 其它注册字段与协议流程。
- 不在 AccountSelect 添加「使用其他账号登录」次级入口（Owner 明确不加）；不把登录点切换扩展为账号切换（不跨账号切同微信绑定账号/不内嵌账密）。
- 不修改 `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/spec/api/api.md`、`README.md`、`AGENTS.md` 与 `docs/topics/iam/iam.md`（symlink）；不修改既有历史 `docs/evidence/**` 快照。
- 不运行全量 `go test ./...` / 全量 `npm run smoke`；不部署预生产/生产；真机截图/人工回评归 acceptance（D9），不作为 `/work` 未完成项。
- 不修改 `scripts/verify-3792.sh`（已关闭 #3792 的历史证据 runner，仅 `h5-account-switch-3792.test.jsx` 本单按 #3791 翻转 R4 会员断言；R3 只按文件级 passed/failed 消费该测试）。

### Workload

- Size: M
- Basis: 5 个前端源文件（H5/weapp Profile 入口门槛、weapp AccountSelect 收敛、ProfileComplete 登录链接、共享纯函数 helper）+ 1 个新 page-smoke 测试 + 4 个既有测试断言翻转 + 6 份文档同步 + 1 个 verify runner（4 行合同/R1–R4 产物）+ plan/evidence/pre-ready 元数据；无后端/DB/migration/新端点/新依赖；重命令仅定向 vitest/ESLint/双构建。
- Confidence: high（基线行为、Owner 裁定、既有测试断言与文档锚点均已只读核对；现有 jsdom Profile/AccountSelect/Login 测试与 verify-lib runner 模式可复用）。

### Files（变更文件清单）

- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`
- `frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`
- `frontend-mobile/src/utils/accountSelect.mjs`
- `frontend-mobile/scripts/page-smoke/login-point-consistency-3805.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-select-3601.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-account-switch-3792.test.jsx`
- `scripts/verify-3805.sh`
- `docs/spec/ui/ui.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/cases/account-select.md`
- `docs/cases/profile.md`
- `docs/cases/navigation.md`
- `docs/topics/iam/iam-notes.md`
- `docs/evidence/3805/plan.md`
- `docs/evidence/3805/R1-profile-entry-login-entry.txt`
- `docs/evidence/3805/R2-account-select-logged-in.txt`
- `docs/evidence/3805/R3-regression-build.txt`
- `docs/evidence/3805/R4-doc-sync.txt`
- `docs/evidence/3805/evidence.json`
- `docs/evidence/3805/pre-ready-3805.json`

*Model: deepseek/deepseek-flash*


