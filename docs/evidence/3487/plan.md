## Accepted Plan (Rev 1)

Issue: #3487 — [Bug][weapp] 纯顾客账号无「切换账户」入口，退出后被微信自动登录锁死
Checks-Index: v1
Tags: bug, code:js, ui, scope:mobile, weapp

> [Core Update Required] `docs/spec/ui/ui.md`（及同批用例/主题文档）现有口径把「切换登录点」与「用户名密码登录」限制为员工/多上下文，本单按 Issue 期望放开到所有已登录非游客会话，详见 `## Core Update`。
>
> 分析基线：`origin/develop` @ `a8bbfeb6a`（只读扫描，未修改任何代码）。
>
> selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,weapp,frontend" --files "frontend-mobile/src/pages-weapp/Profile.jsx,frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx,frontend-mobile/src/services/api.js" --list`
> → `light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`。
> `WARN:CHECK_UNKNOWN_TAG weapp` / `WARN:CHECK_UNKNOWN_TAG frontend` 记入 D7；`WARN:CHECK_CAP` 丢弃的模块未读取，按内联最小步骤执行：
> 控件可达性由 R1/R2 的 jsdom `render(` + `fireEvent` 承担；跨端导航核对由 R1/R3 承担；不新增 API 路径，既有三端点经 `api-endpoint-check.sh --extract` 确认为 `GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`、`POST /api/auth/login`。
> 重命令（vitest / eslint / build:weapp）全部留给 `/work` 在 heavy worker 执行；本分析只用只读命令，未运行 build/test/lint，未创建 worktree。

## 现状核对（只读，`origin/develop` @ `a8bbfeb6a`）

| # | 事实 | 位置 |
|---|------|------|
| 1 | 纯顾客单上下文登录后 `login_contexts` 不会落盘；Profile 切换入口仅 `hasMultipleContexts 或 isStaff` 显示 | `frontend-mobile/src/pages-weapp/Profile.jsx:227-235,449-456` |
| 2 | 单上下文 `resolveLogin('profile')` 直接 `POST /api/auth/wx-login-select` 自动登录，不进入 account-select | `frontend-mobile/src/services/api.js:265-282` |
| 3 | `resolveLogin` 任意分支都先写 `wx_accounts_prefetched`，但单上下文直登成功后未清除该预取 | `frontend-mobile/src/services/api.js:188-192,265-282` |
| 4 | 单上下文直登/购物车直登未写 `login_context` / `login_contexts`（account-select 登录才写），导致「当前登录点」无记录 | `frontend-mobile/src/services/api.js:219,277`；`AccountSelect.jsx:128-138` |
| 5 | account-select「用户名密码登录」仅 `hasStaff` 时显示，纯顾客列表完全看不到账密入口 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:53-57,274-279` |
| 6 | account-select 账密登录成功后只写 `login_context`，未清除旧 `login_contexts` / `wx_accounts_prefetched` | `AccountSelect.jsx:188-201` |
| 7 | 规格/用例仍写切换入口仅员工或多上下文、账密登录仅员工场景 | `docs/spec/ui/ui.md:1122-1129,1833-1835`；`docs/cases/account-select.md:155-157,214-215,265-266,285`；`docs/cases/navigation.md:72`；`docs/cases/profile.md:145`；`docs/topics/iam/iam-notes.md:70` |
| 8 | H5 登录仍为 IAM OAuth；weapp `account-select` 为独立原生页 | `frontend-mobile/src/pages/account-select/index.tsx:4-7`；`frontend-mobile/src/app.config.ts:38` |

## 变更设计（实现前锁定）

### D1 入口常显与文案保持

- `frontend-mobile/src/pages-weapp/Profile.jsx`：在非游客（`!isGuest`）头部「退出登录」旁始终渲染「切换登录点」按钮，点击 `Taro.navigateTo('/pages-weapp/account-select/index')`；不再以 `hasMultipleContexts 或 isStaff` 作为显示门槛。
- 文案沿用 #3243 D6 的规范名「切换登录点」（Issue 正文的「切换账户」是用户口语；不恢复已废弃旧名）。
- `login_contexts` 仍保留给头部「多身份顾客」徽标判定（`isStaff 或 hasMultipleContexts`），不删除存储读写；游客不显示按钮。

### D2 account-select 始终提供账密登录

- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`：移除 `hasStaff` 对「用户名密码登录」的显示门控，列表加载完成（含纯顾客单上下文、空账户、员工/混合账户）后始终可展开用户名/密码面板，调用既有 `POST /api/auth/login`。
- 「注册为顾客」仍仅在 `!hasCustomer` 时显示，其余排序/徽标/当前登录点/上下文选择逻辑不变。
- 账密登录成功后：写 `token` / `token_expiry` / `refresh_token`（缺失即清，保持 #2111）、写 `login_context`、**清除** `login_contexts`（旧账号上下文列表不跨账号残留）、清除 `wx_accounts_prefetched` / `wx_login_token`，再按原逻辑跳转。

### D3 不绕过既有登录路由

- `frontend-mobile/src/services/api.js` 的 `resolveLogin` 0/1/N 分流保持不变：0 账户 → 注册；1 上下文 → 直登；≥2 登录点 → `account-select`。员工/混合身份的多上下文路径不被纯顾客改动绕过。
- 单上下文直登与购物车直登成功后补齐上下文元数据：
  - `storeLoginToken` 成功时清除 `wx_accounts_prefetched`（避免把已使用的 `exchange_token` 预取留给随后打开的 account-select）；
  - 新增本地 helper 在直登成功后写 `login_context`（`{type:'customer'|'org', context:'customer'|org_id}`）与 `login_contexts`（当前 `contexts` 的 `{type,label}` 列表），与 account-select 登录口径一致；
  - 写失败不阻断登录（与现有 try/catch 存储写法一致）。

### D4 文档同步（Core Update）

- `docs/spec/ui/ui.md`：§2.6.4a 可见条件改为「所有已登录非游客（`!isGuest`）；#3487 纯顾客也显示」；§2.24 D6 /「入口」改为常显非游客；明确「用户名密码登录」对所有账户构成开放（含纯顾客），用于切换其他绑定账号或输入其他账号。
- `docs/cases/account-select.md`：P-05 seq 7 gate 改为已登录非游客；账号列表页约束改为始终显示账密；会员中心/验收条款移除「纯用户只退出登录」「仅员工场景显示」；补充直登落盘 `login_context(s)` 与账密清 `login_contexts` 的说明。
- `docs/cases/navigation.md`、`docs/cases/profile.md`、`docs/topics/iam/iam-notes.md`：同步「切换登录点」可见条件与账密入口判定，不再要求 `login_contexts.length > 1` 或存在非顾客上下文。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | §2.6.4a / §2.24 仅员工或多上下文显示切换登录点；账密未面向纯顾客 | 改为所有已登录非游客显示「切换登录点」；account-select 始终显示「用户名密码登录」（含纯顾客）；保留 #3243 文案与登录点模型 | 本单期望 1/2；纯顾客需能从个人中心进入 account-select / 账密登录切换到其他账号 |
| `docs/cases/account-select.md` | seq 7 gate 仅员工/多上下文；约束写「仅员工场景显示」「纯用户只退出登录」 | seq 7 改为非游客；账密始终显示；更新会员中心与验收条款；补充直登上下文落盘与账密清理口径 | 用例与规格同步，防止旧断言固化「纯用户锁死」 |
| `docs/cases/navigation.md` | 切换登录点条件为员工或可登录上下文 >1 | 改为所有已登录非游客 | 导航页面说明与 ui.md 同步 |
| `docs/cases/profile.md` | 切换登录点条件为员工或可登录上下文 >1 | 改为所有已登录非游客 | 个人中心用例说明与 ui.md 同步 |
| `docs/topics/iam/iam-notes.md` | 账密入口判定 = 关联账户存在非顾客上下文 | 改为始终显示（含纯顾客）；说明纯顾客用账密切换其他账号 | 身份/上下文主题文档与实现口径一致 |

## Dependencies

none

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 微信已绑定纯顾客账号登录后，个人中心只有退出登录；退出后点登录被单上下文自动登录回同一账号，无法进入 account-select，也看不到用户名密码登录，无法切换到其他账号 |
| trigger | 微信绑定仅 1 个顾客上下文（`contexts.length === 1` 或 legacy 单 customer 账户）→ Profile 的 `hasMultipleContexts 或 isStaff` 为 false → account-select 的 `hasStaff` 为 false |
| root cause | 登录点切换入口把「入口存在」错误绑定到「员工/多上下文」（#2081 条件）而非「已登录可切换」；account-select 把「账密登录」错误绑定到 `hasStaff`（#1639 旧门控），同时单上下文直登未落盘上下文元数据 |
| test blind spot | 既有 page-smoke 只覆盖员工/多上下文 account-select 渲染与展示排序，无「纯顾客 Profile 显示切换入口并导航」与「纯顾客 account-select 显示账密入口并提交」断言；构建/Lint 全绿时入口不可见 |
| same-class paths | `pages/Profile.jsx`（H5）走 IAM OAuth，无同一登录点切换语义；`Bind.jsx` / `Credentials.jsx` 已清 `login_contexts`；`resolveLogin` 的 checkout 直登也需与 profile 直登一致落盘/清预取，避免同族路径残留 |
| fix layer | weapp 前端：Profile 入口条件、AccountSelect 账密门控与登录后清理、services/api 直登上下文/预取；零后端/接口/路由改动 |
| red-green | 修前 Profile 纯顾客无「切换登录点」、AccountSelect 纯顾客无「用户名密码登录」→ 对应 token 为 0；修后 R1/R2 渲染断言转绿；R3 负例验证多上下文仍走 account-select、单上下文仍直登 |
| prevention | 新增 #3487 page-smoke 固定纯顾客入口/账密切换/路由回归；文档同批翻转旧门控；构建冒烟覆盖 weapp 页面产物 |
| blast radius | 仅 weapp Profile 头部按钮条件、AccountSelect 账密显示条件及登录后存储清理、resolveLogin 直登元数据；不修改登录协议、不修改 H5 |
| rollback | 三个源码文件小范围 diff，revert 即恢复旧门控；无 schema/迁移/接口变更 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 纯顾客 Profile 显示「切换登录点」并可进入 account-select；员工仍显示；游客不显示 | `frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx` | `/pages-weapp/profile/index`（jsdom `render(` + `fireEvent.click` + `screen`） | 顾客 token（无 `login_contexts`）、员工 token、游客（无 token） | weapp（jsdom） | 顾客/员工均显示「切换登录点」；点击后 `Taro.navigateTo` 目标为 `/pages-weapp/account-select/index`；游客不显示该按钮 | `bash scripts/verify-3487.sh r1` → `docs/evidence/3487/R1-profile-switch.txt` |
| R2 纯顾客 account-select 显示并提交用户名密码登录；员工/混合登录点回归 | `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx` | `/pages-weapp/account-select/index`（jsdom `render(` + `fireEvent` + `screen`） | 纯顾客单上下文 prefetch + 提交 `POST /api/auth/login`；员工/混合 4 登录点 prefetch | weapp（jsdom） | 纯顾客可见「用户名密码登录」；展开并提交账密后调用 `/api/auth/login`、落盘 token、清旧 `login_contexts`/预取；员工/混合仍显示账密入口且 4 个登录点完整渲染 | `bash scripts/verify-3487.sh r2` → `docs/evidence/3487/R2-account-select-pwd.txt` |
| R3 登录路由回归：单上下文仍直登且落盘上下文/清预取；多上下文仍进 account-select 不直登 | `frontend-mobile/src/services/api.js`、`frontend-mobile/scripts/page-smoke/resolve-login-3487.test.jsx` | `resolveLogin('profile')`（mock platform，jsdom/vitest） | `GET /api/auth/wx-accounts` 返回 1 个顾客上下文 / 返回 2 个登录点 | weapp 逻辑层（vitest） | 1 上下文：直登成功、写 `login_context`/`login_contexts`、清 `wx_accounts_prefetched`、不导航 account-select；多上下文：不调 `/auth/wx-login-select`，导航 `/pages-weapp/account-select/index` 并保留预取 | `bash scripts/verify-3487.sh r3` → `docs/evidence/3487/R3-login-routing.txt` |
| R4 改动源码 ESLint `no-undef` 为 0 | `frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/services/api.js` | `bash scripts/verify-3487.sh r4`（Node 22 `npx eslint` 3 文件） | 修后工作树 | weapp 源码 | 退出码 0，`no-undef` 计数 0，文件数 3 | `bash scripts/verify-3487.sh r4` → `docs/evidence/3487/R4-eslint.txt` |
| R5 规格/用例/主题文档同步且旧门控清零（static，Owner 豁免见 D6） | `docs/spec/ui/ui.md`、`docs/cases/account-select.md`、`docs/cases/navigation.md`、`docs/cases/profile.md`、`docs/topics/iam/iam-notes.md` | `bash scripts/verify-3487.sh r5`（grep 锚点） | 修后工作树 | 文档 | 五份文档均出现 #3487 / 常显非游客口径与账密常显口径；旧的「仅员工场景显示」「纯用户只退出登录」「当前为员工上下文或可登录上下文 >1」门控残留为 0 | `bash scripts/verify-3487.sh r5` → `docs/evidence/3487/R5-docs.txt` |
| R6 移动端全量 smoke 回归通过（batch） | `frontend-mobile/scripts/page-smoke/` | `bash scripts/verify-3487.sh r6`（Node 22 `npm run smoke`） | 修后工作树 | H5/weapp jsdom 全量 | 退出码 0，通过文件数 >0，失败计数 0 | `bash scripts/verify-3487.sh r6` → `docs/evidence/3487/R6-smoke.txt` |
| R7 weapp 生产构建通过且产物无原生 HTML 控件（static，Owner 豁免见 D6） | `frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`scripts/verify-3487.sh` | `bash scripts/verify-3487.sh r7`（Node 22 `npm run build:weapp` + wxml 探针） | 清空 `dist-weapp` 后 fresh build | weapp | 构建退出码 0；profile 与 account-select 页面 JS 存在（2）；wxml 原生 HTML 标签命中 0 | `bash scripts/verify-3487.sh r7` → `docs/evidence/3487/R7-weapp-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom `render(` + `fireEvent.click` + `screen` DOM 断言真实 Profile 组件 |
| R2 | render | jsdom `render(` + `fireEvent` + `screen` 断言真实 AccountSelect 组件与账密提交 |
| R3 | static | vitest mock platform 的登录路由真值表；Owner static exemption 见 D6 |
| R4 | command | ESLint 退出码 + `no-undef` 计数 |
| R5 | static | 文档 grep 锚点；UI static exemption 见 D6 |
| R6 | batch | `npm run smoke` 全量回归 |
| R7 | static | weapp fresh 构建产物探针；Owner static exemption 见 D6 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 顾客 token（role=USER、无 oid、无 `login_contexts`）；员工 token（role=STAFF、oid=org-1）；游客（无 token）；fetch 桩返回 `/users/me` 等 | `render(<WeappProfile />)` + `fireEvent.click(screen.getByText('切换登录点'))` + Taro.navigateTo spy | `docs/evidence/3487/R1-profile-switch.txt` | `PROFILE_CUSTOMER_SWITCH=1`、`PROFILE_SWITCH_NAV=1`、`PROFILE_STAFF_SWITCH=1`、`PROFILE_GUEST_NO_SWITCH=1` | 保留旧条件 `hasMultipleContexts 或 isStaff` → 顾客 SWITCH=0；游客显示按钮 → GUEST_NO_SWITCH=0；导航目标错误 → SWITCH_NAV=0 |
| R2 | 纯顾客单上下文 prefetch（1 个 customer context）+ 旧 `login_contexts=[stale]`；账密 POST 返回 token；员工/混合 4 登录点 prefetch | `render(<AccountSelect />)` + 点击「用户名密码登录」+ 输入账密 + 点击面板「登录」 | `docs/evidence/3487/R2-account-select-pwd.txt` | `ACCOUNT_SELECT_CUSTOMER_PWD_LINK=1`、`ACCOUNT_SELECT_PWD_SUBMIT=1`、`ACCOUNT_SELECT_PWD_TOKEN=1`、`ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED=1`、`ACCOUNT_SELECT_STAFF_LINK=1`、`ACCOUNT_SELECT_STAFF_ITEMS=4` | 恢复 `hasStaff` 门控 → CUSTOMER_PWD_LINK=0；未发 `/api/auth/login` 或未写 token → PWD_SUBMIT/PWD_TOKEN=0；不清旧 `login_contexts` → STALE_CONTEXTS_CLEARED=0 |
| R3 | mock `GET /api/auth/wx-accounts`：fixture A=1 个 customer context；fixture B=2 个登录点（org + customer）；mock `POST /api/auth/wx-login-select` 返回 access/refresh token | `await resolveLogin('profile')`（services/api） | `docs/evidence/3487/R3-login-routing.txt` | `LOGIN_SINGLE_AUTO=1`、`LOGIN_SINGLE_CONTEXT_SAVED=1`、`LOGIN_PREFETCH_CLEARED=1`、`LOGIN_MULTI_SELECT_PAGE=1`、`LOGIN_MULTI_NO_AUTO=1` | 单上下文改走 account-select → LOGIN_SINGLE_AUTO=0；不清 prefetch → LOGIN_PREFETCH_CLEARED=0；多上下文被直登绕过 → LOGIN_MULTI_SELECT_PAGE=0 / LOGIN_MULTI_NO_AUTO=0 |
| R4 | 修后 3 个前端源文件 + Node 22 | `npx eslint`（3 文件） | `docs/evidence/3487/R4-eslint.txt` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3` | 漏 import / 未定义变量 → LINT_NO_UNDEF 非 0；少 lint 文件 → LINT_FILES != 3 |
| R5 | 修后 5 份文档 | grep 锚点 | `docs/evidence/3487/R5-docs.txt` | `DOC_UI_SWITCH_ALL=1`、`DOC_UI_PWD_ALL=1`、`DOC_CASE_SWITCH_ALL=1`、`DOC_CASE_PWD_ALL=1`、`DOC_NAV_SWITCH_ALL=1`、`DOC_PROFILE_SWITCH_ALL=1`、`DOC_IAM_PWD_ALL=1`、`DOC_OLD_GATES_ABSENT=1` | 遗漏任一文档同步 → 对应 DOC_*=0；旧门控残留 → DOC_OLD_GATES_ABSENT=0 |
| R6 | 修后 frontend-mobile 全量 page-smoke（含新用例） | `npm run smoke` | `docs/evidence/3487/R6-smoke.txt` | `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0` | 任一既有/新增用例失败 → SMOKE_EXIT 非 0；新用例未被发现 → SMOKE_PASSED_FILES_POSITIVE=0 |
| R7 | 清空后的 fresh `frontend-mobile/dist-weapp` + Node 22 | `npm run build:weapp` + 页面 JS 存在性与 wxml 探针 | `docs/evidence/3487/R7-weapp-build.txt` | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0` | 构建失败 → WEAPP_BUILD_EXIT 非 0；页面 JS 缺失 → WEAPP_PAGES_JS != 2；wxml 出现原生 HTML 控件 >0 → WEAPP_NATIVE_HTML_WXML 非 0 |

### Assertions

- **R1**：`PROFILE_CUSTOMER_SWITCH=1`、`PROFILE_SWITCH_NAV=1`、`PROFILE_STAFF_SWITCH=1`、`PROFILE_GUEST_NO_SWITCH=1`。
  用户面语义：断言真实渲染 DOM 中的「切换登录点」按钮与 `Taro.navigateTo` 实参，不是源码字符串；负例保留旧条件即判红。
- **R2**：`ACCOUNT_SELECT_CUSTOMER_PWD_LINK=1`、`ACCOUNT_SELECT_PWD_SUBMIT=1`、`ACCOUNT_SELECT_PWD_TOKEN=1`、`ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED=1`、`ACCOUNT_SELECT_STAFF_LINK=1`、`ACCOUNT_SELECT_STAFF_ITEMS=4`。
  用户面语义：断言纯顾客页面可见「用户名密码登录」、展开后可输入并实际发出 `POST /api/auth/login`、成功后落盘 token；员工/混合 4 登录点回归不被破坏。
- **R3**：`LOGIN_SINGLE_AUTO=1`、`LOGIN_SINGLE_CONTEXT_SAVED=1`、`LOGIN_PREFETCH_CLEARED=1`、`LOGIN_MULTI_SELECT_PAGE=1`、`LOGIN_MULTI_NO_AUTO=1`。
  路由回归：单上下文保持直登并补齐上下文/清预取；多上下文保持 account-select 不被绕过。
- **R4**：`LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3`。
- **R5**：`DOC_UI_SWITCH_ALL=1`、`DOC_UI_PWD_ALL=1`、`DOC_CASE_SWITCH_ALL=1`、`DOC_CASE_PWD_ALL=1`、`DOC_NAV_SWITCH_ALL=1`、`DOC_PROFILE_SWITCH_ALL=1`、`DOC_IAM_PWD_ALL=1`、`DOC_OLD_GATES_ABSENT=1`。
- **R6**：`SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0`。
- **R7**：`WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0`。
- **provenance**：7 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `### Evidence Contract`，runner 由 `scripts/verify-3487.sh` 调用 `scripts/verify-lib.sh` + `verify_lib_finish 3487` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3487/R1-profile-switch.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3487/R2-account-select-pwd.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3487/R3-login-routing.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3487/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3487/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3487/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3487/R7-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3487.sh r1` | `docs/evidence/3487/R1-profile-switch.txt` | exit 0；首行 provenance；单文件 `vitest run -t 'R1 '` + `render(` + `fireEvent.click` + `screen` 断言，输出 `PROFILE_CUSTOMER_SWITCH=1`、`PROFILE_SWITCH_NAV=1`、`PROFILE_STAFF_SWITCH=1`、`PROFILE_GUEST_NO_SWITCH=1`；末行 `RESULT: PASS` | `PROFILE_CUSTOMER_SWITCH=1`、`PROFILE_SWITCH_NAV=1`、`PROFILE_STAFF_SWITCH=1`、`PROFILE_GUEST_NO_SWITCH=1` | 恢复旧条件 `hasMultipleContexts 或 isStaff` → `PROFILE_CUSTOMER_SWITCH=0`；游客显示切换按钮 → `PROFILE_GUEST_NO_SWITCH=0`；导航目标不是 account-select → `PROFILE_SWITCH_NAV=0` | dev |
| R2 | `bash scripts/verify-3487.sh r2` | `docs/evidence/3487/R2-account-select-pwd.txt` | exit 0；首行 provenance；单文件 `vitest run -t 'R2 '` + `render(` + `fireEvent` + `screen` 断言，输出 `ACCOUNT_SELECT_CUSTOMER_PWD_LINK=1`、`ACCOUNT_SELECT_PWD_SUBMIT=1`、`ACCOUNT_SELECT_PWD_TOKEN=1`、`ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED=1`、`ACCOUNT_SELECT_STAFF_LINK=1`、`ACCOUNT_SELECT_STAFF_ITEMS=4`；末行 `RESULT: PASS` | `ACCOUNT_SELECT_CUSTOMER_PWD_LINK=1`、`ACCOUNT_SELECT_PWD_SUBMIT=1`、`ACCOUNT_SELECT_PWD_TOKEN=1`、`ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED=1`、`ACCOUNT_SELECT_STAFF_LINK=1`、`ACCOUNT_SELECT_STAFF_ITEMS=4` | 恢复 `hasStaff` 门控 → `ACCOUNT_SELECT_CUSTOMER_PWD_LINK=0`；提交未发 `/api/auth/login` 或未写 token → `ACCOUNT_SELECT_PWD_SUBMIT=0` / `ACCOUNT_SELECT_PWD_TOKEN=0`；不清旧 `login_contexts` → `ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED=0` | dev |
| R3 | `bash scripts/verify-3487.sh r3` | `docs/evidence/3487/R3-login-routing.txt` | exit 0；首行 provenance；`vitest run --config vitest.config.js scripts/page-smoke/resolve-login-3487.test.jsx` mock platform 断言，输出 `LOGIN_SINGLE_AUTO=1`、`LOGIN_SINGLE_CONTEXT_SAVED=1`、`LOGIN_PREFETCH_CLEARED=1`、`LOGIN_MULTI_SELECT_PAGE=1`、`LOGIN_MULTI_NO_AUTO=1`；末行 `RESULT: PASS` | `LOGIN_SINGLE_AUTO=1`、`LOGIN_SINGLE_CONTEXT_SAVED=1`、`LOGIN_PREFETCH_CLEARED=1`、`LOGIN_MULTI_SELECT_PAGE=1`、`LOGIN_MULTI_NO_AUTO=1` | 单上下文改走 account-select → `LOGIN_SINGLE_AUTO=0`；未落盘上下文 → `LOGIN_SINGLE_CONTEXT_SAVED=0`；未清预取 → `LOGIN_PREFETCH_CLEARED=0`；多上下文被直登绕过 → `LOGIN_MULTI_SELECT_PAGE=0` / `LOGIN_MULTI_NO_AUTO=0` | dev |
| R4 | `bash scripts/verify-3487.sh r4` | `docs/evidence/3487/R4-eslint.txt` | exit 0；首行 provenance；Node 22 对 3 个源码文件运行 `npx eslint`，输出 `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3`；末行 `RESULT: PASS` | `LINT_EXIT=0`、`LINT_NO_UNDEF=0`、`LINT_FILES=3` | 漏 import / 未定义变量 → `LINT_NO_UNDEF` 非 0；只 lint 少于 3 文件 → `LINT_FILES` 不等于 3 | dev |
| R5 | `bash scripts/verify-3487.sh r5` | `docs/evidence/3487/R5-docs.txt` | exit 0；首行 provenance；5 份文档 grep 锚点输出 `DOC_UI_SWITCH_ALL=1`、`DOC_UI_PWD_ALL=1`、`DOC_CASE_SWITCH_ALL=1`、`DOC_CASE_PWD_ALL=1`、`DOC_NAV_SWITCH_ALL=1`、`DOC_PROFILE_SWITCH_ALL=1`、`DOC_IAM_PWD_ALL=1`、`DOC_OLD_GATES_ABSENT=1`；末行 `RESULT: PASS` | `DOC_UI_SWITCH_ALL=1`、`DOC_UI_PWD_ALL=1`、`DOC_CASE_SWITCH_ALL=1`、`DOC_CASE_PWD_ALL=1`、`DOC_NAV_SWITCH_ALL=1`、`DOC_PROFILE_SWITCH_ALL=1`、`DOC_IAM_PWD_ALL=1`、`DOC_OLD_GATES_ABSENT=1` | 任一份文档未同步 → 对应 `DOC_*=0`；旧门控语句残留 → `DOC_OLD_GATES_ABSENT=0` | dev |
| R6 | `bash scripts/verify-3487.sh r6` | `docs/evidence/3487/R6-smoke.txt` | exit 0；首行 provenance；Node 22 `npm run smoke`（经 heavy-run host 锁）退出码与汇总输出 `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `SMOKE_EXIT=0`、`SMOKE_PASSED_FILES_POSITIVE=1`、`SMOKE_FAILED_TOKENS=0` | 任一既有或新增 smoke 失败 → `SMOKE_EXIT` 非 0；新用例未被扫描 → `SMOKE_PASSED_FILES_POSITIVE=0`；汇总出现 failed → `SMOKE_FAILED_TOKENS` 非 0 | dev |
| R7 | `bash scripts/verify-3487.sh r7` | `docs/evidence/3487/R7-weapp-build.txt` | exit 0；首行 provenance；清空 `dist-weapp` 后 Node 22 `npm run build:weapp`（heavy-run host 锁）并探针输出 `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0`；末行 `RESULT: PASS` | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGES_JS=2`、`WEAPP_NATIVE_HTML_WXML=0` | 构建失败或复用旧 dist → `WEAPP_BUILD_EXIT` / `WEAPP_PAGES_JS` 失配；wxml 出现原生 HTML 标签 → `WEAPP_NATIVE_HTML_WXML` 非 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth**
  - 源码现状：`frontend-mobile/src/pages-weapp/Profile.jsx:227-235,449-456`（入口条件）、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:53-57,175-216,274-292`（账密门控与登录）、`frontend-mobile/src/services/api.js:143-155,174-290`（登录路由与预取）、`frontend-mobile/src/utils/accountSelect.mjs`（登录点纯函数）。
  - 行为契约：Issue #3487 期望 1–3；`docs/cases/account-select.md` P-05（登录分流 0/1/N 保持不变）；`docs/spec/ui/ui.md` §2.6.4a / §2.24（登录点模型与入口文案，需按 Core Update 更新可见条件）。
  - 端点：`GET /api/auth/wx-accounts`、`POST /api/auth/wx-login-select`、`POST /api/auth/login`（`bash scripts/api-endpoint-check.sh --extract` 核对均在注册表）。
  - 测试基线：`frontend-mobile/vitest.config.js`（jsdom、`@tarojs/components`→`src/taro-shim.js`、`@tarojs/taro`→`scripts/page-smoke/taro-stub.js`、include `scripts/page-smoke/**/*.test.jsx`）；`npm run smoke`、`npm run build:weapp`（Node 22，Taro v4 不兼容 Node 24）。
- **差异核对**：`grep -n "切换登录点" frontend-mobile/src/pages-weapp/Profile.jsx` 显示目前条件为 `(hasMultipleContexts 或 isStaff)`；`grep -n "hasStaff" frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` 显示门控账密入口；docs 多处仍写旧口径（见现状 #7），本单同批翻转。
- **损坏输入拒绝**：`wx_accounts_prefetched` 为脏 JSON / 过期（`isAccountPrefetchFresh` false）→ 现有 account-select 回退 `wx.login`；`accounts` 为空/无 `contexts` → legacy 映射保持；`/api/auth/login` 非 20000 → 保持 `resolveErrorMessage` 提示且不写 token；不新增吞错路径。
- **工具前置**：Node 22、`frontend-mobile/node_modules` 已装；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；本分析阶段只读命令，未执行任何重命令。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 入口文案 | Architect | 沿用 #3243 D6 规范名「切换登录点」，不恢复旧名「切换账户」/「切换身份」；Issue 的「切换账户」理解为该入口 | 已锁定；若 Owner 要求改字面文案，需另立文案更新并同步 #3243 口径 |
| D2 入口显示条件 | Architect | 所有已登录非游客（`!isGuest`）始终显示；游客不显示；只改 weapp Profile，H5 不改 | 已锁定（R1 负例：顾客显示、游客隐藏） |
| D3 账密入口显示条件 | Architect | account-select 对所有账户构成（含纯顾客、空账户、员工/混合）始终显示「用户名密码登录」；不改变「注册为顾客」的 `!hasCustomer` 条件 | 已锁定（R2 纯顾客与员工/混合双语用例） |
| D4 登录分流不变 | Architect | 保持 `resolveLogin` 0/1/N：单上下文仍直登、多上下文仍进 account-select；仅补充直登上下文落盘与清除陈旧预取，不改变员工/混合现有能力 | 已锁定（R3 多上下文负例） |
| D5 账密登录后存储 | Architect | 写 token/refresh/login_context；清 `login_contexts`、`wx_accounts_prefetched`、`wx_login_token`；不迁移其它账号上下文 | 已锁定（R2 `ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED`） |
| D6 静态证据豁免（Owner 豁免 / UI static exemption） | Architect（沿用同类 UI 计划口径） | R3 为 mock platform 登录路由真值表、R5 为文档 grep、R7 为 weapp 构建产物探针，不适用 `render(` 形状；R1/R2 必须为真实 jsdom `render(` 证据 | 未豁免时需为文档/构建增加无意义 DOM 包装；接受本豁免 |
| D7 选择器标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG weapp` / `frontend` 为平台/领域标签，非检查模块；`WARN:CHECK_CAP` 丢弃模块未读取；`docs/topics/iam/iam-notes.md` 同步属于 Core Update 配套 | 已记录，不静默忽略 |
| D8 真机回执 | Architect | jsdom + weapp 构建证明代码路径与 DOM 可达；真实体验版用 `436591912` 切到 `linwx1978@163.com` / `cust2263@example.test` 的账号操作由发布/验收阶段人工回评（AI 无真机与账号权限），不作为本单代码证据 | 验收阶段若失败，回本单修代码；不伪造真机证据 |

## Out of Scope

- H5 登录/切换（`frontend-mobile/src/pages/Profile.jsx` 走 IAM OAuth；`pages/account-select/index.tsx` 为占位，不新增 H5 account-select 能力）。
- 后端 / IAM 登录协议与端点：不改 `POST /api/auth/login`、`POST /api/auth/wx-login-select`、`GET /api/auth/wx-accounts` 的契约、token 签发、`login_context` 字段语义；不新增路由或迁移。
- 不改 `resolveLogin` 现有 0/1/N 分流文案与注销行为（退出后仍可凭微信直登单上下文；本单通过常显入口保证可再切换，不强制退出后进入选择页）。
- 不改注册页 `ProfileComplete.jsx`、`Credentials.jsx`、`Bind.jsx`、`wx-merge` 流程；不改「账户合并」语义。
- 不新增 `switch account` 专用后端接口；不改 `accountSelect.mjs` 排序/标签/徽标共享契约。
- 不改 `docs/evidence/**` 历史快照；不改 `docs/ops/i18n-inventory.*` 生成物。
- 不做真机截图/账号切换回执（D8，验收阶段人工执行）；不做全量 `go test ./...`（无后端 diff）。

### Workload

- Size: S
- Basis: 3 个前端源文件小改动 + 2 个定向 smoke 测试文件 + 1 个证据 runner + 5 份文档同步 + 7 个证据产物；无迁移/无外部依赖/无后端变更
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`
- `frontend-mobile/src/services/api.js`
- `frontend-mobile/scripts/page-smoke/account-switch-3487.test.jsx`
- `frontend-mobile/scripts/page-smoke/resolve-login-3487.test.jsx`
- `scripts/verify-3487.sh`
- `docs/spec/ui/ui.md`
- `docs/cases/account-select.md`
- `docs/cases/navigation.md`
- `docs/cases/profile.md`
- `docs/topics/iam/iam-notes.md`
- `docs/evidence/3487/plan.md`
- `docs/evidence/3487/R1-profile-switch.txt`
- `docs/evidence/3487/R2-account-select-pwd.txt`
- `docs/evidence/3487/R3-login-routing.txt`
- `docs/evidence/3487/R4-eslint.txt`
- `docs/evidence/3487/R5-docs.txt`
- `docs/evidence/3487/R6-smoke.txt`
- `docs/evidence/3487/R7-weapp-build.txt`
- `docs/evidence/3487/evidence.json`
- `docs/evidence/3487/pre-ready-3487.json`


*Model: DeepSeek V4.1 Flash 1214*

