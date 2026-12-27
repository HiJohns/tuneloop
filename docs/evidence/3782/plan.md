## Accepted Plan (Rev 1)

Issue: #3782 — [Follow-up of #3000] [Bug][PC] 未登录访问受保护路由登录后回首页而非原目标路径
Checks-Index: v1
Tags: bug, status:todo

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend,pc,code:js" --files "frontend-pc/src/utils/authRedirect.js,frontend-pc/src/components/ProtectedRoute.jsx,frontend-pc/src/App.jsx,frontend-pc/src/services/api.js,frontend-pc/src/pages/LogoutPage.jsx,frontend-pc/tests/authRedirect-3782.test.mjs,frontend-pc/tests/authRedirectWiring-3782.test.mjs,scripts/verify-3782-ui.mjs,scripts/verify-3782.sh" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG pc`（业务域标签，非流程缺陷；登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=fn-contract-check.md,api-path-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：`frontend-diag` 无 JS 运行时错误/白屏诉求，根因已由源码定位；`diag-feasibility` 本单不新增诊断 console；`frontend-ui-interaction-check` 本单不新增控件，只改登录重定向接线，真实 DOM 由 R3 承担；`api-path-check` 不新增/不改后端端点；`i18n-scan` 不新增用户文案；其余未选模块不触发）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `node` / `npm` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性（`[Core Update Required]`：无）**：已读 `AGENTS.md` → `## Core Documents`；`docs/spec/ui/ui.md` 仅定义移动端/H5 的 `post_auth_redirect`（§2.14/§2.22 等），未定义 PC 登录回跳契约；`docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md` 无冲突。本单只修正 PC 前端既有登录流程的缺陷，不新增产品规格，无需 Core Update。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 的上下文（近期批量完成记录，无与 #3782 冲突的既有结论）。

## 0. 现状核对（只读，baseline `origin/develop` @ `d0a1aad414101f3b286d14a9103177326ad39706`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | `ProtectedRoute.jsx::redirectToLogin` 清 token 后直接 `window.location.href = '/logout'`，未把当前 `pathname + search` 写入 `sessionStorage.post_auth_redirect` | `frontend-pc/src/components/ProtectedRoute.jsx:81-86` | 未登录访问受保护路由时目标路径丢失 |
| F2 | `App.jsx::OAuthCallback` 成功与 existingToken 两个分支都读取 `sessionStorage.getItem('post_auth_redirect') || '/'` 后移除；但整个 PC `src` 中没有任何写入点（`grep -rn "post_auth_redirect" frontend-pc/src` 仅命中 App.jsx 两处读取） | `frontend-pc/src/App.jsx:925-929,999-1004`；全仓 grep | 回调只能回退 `/`，导致登录后回首页 |
| F3 | `MainLayout` 在渲染期就有 `if (!getToken() && pathname !== '/callback' && pathname !== '/logout') redirectToIAMLogin(true)`，它直接 `window.location.href = buildIAMLoginURL()`，绕过 `ProtectedRoute.redirectToLogin` 与 `/logout` | `frontend-pc/src/App.jsx:150-175,628-633` | 未登录访问 `/merchants?x=1` 时最先命中的是这里，必须同样保存目标路径，否则只改 `ProtectedRoute` 仍不回跳 |
| F4 | 主动退出按钮 `handleLogout` 与 `useAuth().logout` 清 token 后跳 IAM / `/`，目前未清理 `post_auth_redirect`；`LogoutPage` 是强制重登中转页（清 token 后跳 IAM），若它清理 `post_auth_redirect` 会抹掉 F3/F1 刚保存的目标 | `frontend-pc/src/App.jsx:107-129`；`frontend-pc/src/components/ProtectedRoute.jsx:215-227`；`frontend-pc/src/pages/LogoutPage.jsx:22-47` | 必须区分「强制重登保留目标」与「主动退出清空目标」 |
| F5 | `services/api.js` 有 5 处认证失败/session 过期/权限版本变化后的 `window.location.href = '/logout'`，均未保存当前路径 | `frontend-pc/src/services/api.js:151,177,300,319,327` | 会话失效重登同样应回到当前页（与未登录深链一致），避免同类路径遗漏 |
| F6 | 目标路由权限仍由 `ProtectedRoute` 的 `requiredRoles` / `requiredPermission` 检查；回跳到 `/merchants` 后无权限仍渲染「权限不足」 | `frontend-pc/src/components/ProtectedRoute.jsx:113-197`；`frontend-pc/src/App.jsx:760-762` | 回跳只是恢复目标 URL，不绕过权限检查 |
| F7 | PC 无 jsdom/vitest 框架；既有测试为 `frontend-pc/tests/*.test.mjs` 的 `node --test` 纯函数/源码接线断言，真实 DOM 证据由 `esbuild + headless Chromium --dump-dom` 脚本承担 | `frontend-pc/package.json`；`frontend-pc/tests/*.test.mjs`；`scripts/verify-3758-ui.mjs` | 本单沿用该证据形态，新增纯函数单测 + 源码接线守卫 + 真实浏览器 DOM 流程 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 未登录访问任意受保护路由 → OAuth 登录 → 回调后回到原目标路径（含 query） | 新增 `utils/authRedirect.js`（`POST_AUTH_REDIRECT_KEY` / `sanitizePostAuthRedirect` / `savePostAuthRedirect` / `saveCurrentPostAuthRedirect` / `consumePostAuthRedirect` / `clearPostAuthRedirect`）；`ProtectedRoute.redirectToLogin`、`App.MainLayout.redirectToIAMLogin(true)`、`services/api.js` 5 处强制重登前调用 `saveCurrentPostAuthRedirect()`；`OAuthCallback` 两处回跳改用 `consumePostAuthRedirect()` |
| 主动退出登录仍回首页/登录默认落点，不误带回旧目标 | `App.handleLogout`、`ProtectedRoute.useAuth().logout` 在清 token 前调用 `clearPostAuthRedirect()`；`LogoutPage` 作为强制重登中转**不清理**保存的目标（保留 F3/F1 写入） |
| 目标路由无权限时按正常权限页处理，不开放绕过 | 不改 `ProtectedRoute` 权限检查；只保存/消费相对路径，拒绝外部 URL 与 `/callback`、`/logout` 登录管道路径；回跳后仍经过 `ProtectedRoute` 权限判断（R1 负例 + R2 接线 + R3 真实流程） |
| 补 `post_auth_redirect` 写入/清理/回跳断言 | R1 纯函数单测（写入含 query/一次性消费/清理/开放重定向负例）；R2 源码接线 + 变异负例（ProtectedRoute/App/api/useAuth/handleLogout）；R3 真实浏览器 DOM 流程（`/merchants?tab=orders&page=2` → `/logout` → IAM authorize 捕获目标；主动 logout 清理并回 `/`）；R5 既有认证/会话回归 |
| 未登录直接访问首页/主动 logout 不受影响 | `savePostAuthRedirect` 在 `pathname === '/'` 时清除旧值并返回 false（不制造回跳）；主动 logout 清理并跳 IAM/`/` 默认落点（R1/R2/R3） |

## 1. 实现设计（实现前锁定）

### 1.1 新增 `frontend-pc/src/utils/authRedirect.js`

导出（纯函数，可在 Node 测试中注入 storage，禁止依赖 DOM 全局的强耦合）：

- `export const POST_AUTH_REDIRECT_KEY = 'post_auth_redirect'`
- `export function sanitizePostAuthRedirect(raw)`：
  - 非字符串或空串 → `'/'`；
  - 必须以单个 `/` 开头；拒绝 `//...`、`/\...`、含 `\` 或控制字符（`\^@-\^_`/`\u007f`）、非 `/` 开头的绝对 URL（`https://...` 等）；
  - 取 `raw.split(/[?#]/)[0]` 为路径部分；路径部分恰为 `/callback` 或 `/logout` → `'/'`；
  - 其他合法相对路径（含 query/hash）原样返回。
- `export function savePostAuthRedirect(locationLike, storage)`：
  - `storage` 缺省用 `typeof sessionStorage !== 'undefined' ? sessionStorage : null`；无 storage 返回 false；
  - `pathname = locationLike?.pathname || ''`、`search = locationLike?.search || ''`；
  - `pathname` 为空、非 `/` 开头、为 `/callback` 或 `/logout` → 返回 false（不写、不覆盖）；
  - `pathname === '/'` → `storage.removeItem(POST_AUTH_REDIRECT_KEY)` 并返回 false（默认落点，清掉陈旧值）；
  - 其余用 `sanitizePostAuthRedirect(pathname + search)`，若结果为 `'/'` 返回 false，否则 `storage.setItem` 并返回 true。
- `export function saveCurrentPostAuthRedirect(storage)`：`typeof window === 'undefined'` 时返回 false；否则用 `window.location` 调 `savePostAuthRedirect`。
- `export function consumePostAuthRedirect(storage)`：读取并无论合法与否先 `removeItem(POST_AUTH_REDIRECT_KEY)`，再返回 `sanitizePostAuthRedirect(raw)`（无值/非法值 → `'/'`；一次性消费）。
- `export function clearPostAuthRedirect(storage)`：`storage.removeItem(POST_AUTH_REDIRECT_KEY)`。

### 1.2 `frontend-pc/src/components/ProtectedRoute.jsx`

- 顶部 `import { saveCurrentPostAuthRedirect, clearPostAuthRedirect } from '../utils/authRedirect'`。
- `redirectToLogin(reason)`：在 `clearTokens()` 之前调用 `saveCurrentPostAuthRedirect()`（保存当前 `pathname + search`）；保留 `localStorage.setItem('logout_reason', reason)` 与 `window.location.href = '/logout'`（由 `LogoutPage` 转 IAM，不改既有 reason 文案）。
- `useAuth().logout`：在清理 localStorage 之前调用 `clearPostAuthRedirect()`；保留 `window.location.href = '/'`（默认落点）。
- 不改任何 `requiredRoles` / `requiredPermission` / `excludeSystemRoles` 判定逻辑。

### 1.3 `frontend-pc/src/App.jsx`

- 顶部导入 `saveCurrentPostAuthRedirect, consumePostAuthRedirect, clearPostAuthRedirect`。
- `handleLogout()`（主动退出按钮）：清 token 前调用 `clearPostAuthRedirect()`，保持跳转 `buildIAMLoginURL()`（登录后默认落点 `/`，不恢复旧目标）。
- `MainLayout.redirectToIAMLogin(direct)`：`if (direct)` 分支在清 token / 跳 IAM 前调用 `saveCurrentPostAuthRedirect()`（覆盖渲染期 no-token 检查行 631、30s overlay 自动重登与「立即重新登录」按钮）；`direct` falsy 的会话过期 overlay 分支不改（尚未离开页面，等用户点击/超时进入 direct 分支时再保存）。保留 `last_logout_reason`、cookie 清理与 debug 行为。
- `OAuthCallback` 两个回跳点（existingToken 分支约 `:925-929` 与成功写 token 后约 `:999-1004`）：把 `sessionStorage.getItem('post_auth_redirect') || '/'` + `sessionStorage.removeItem(...)` 合并替换为 `const redirectTo = consumePostAuthRedirect()`；保留 `[CALLBACK DEBUG]` 日志语义（`redirectTo` 仍打印，不输出敏感值）。失败/`relogin`/error param/缺 code 分支不消费，保留目标供重试。

### 1.4 `frontend-pc/src/services/api.js`

- 导入 `{ saveCurrentPostAuthRedirect } from '../utils/authRedirect'`。
- 在 5 处 `window.location.href = '/logout'`（`handleAuthError`、`refreshAccessToken` idle timeout、perm_version 变化、40104 组织上下文缺失、40105/40106/40107 会话失效）之前分别调用 `saveCurrentPostAuthRedirect()`；保持各自 `logout_reason`、`clearTokens()`、返回值/抛出行为不变。

### 1.5 `frontend-pc/src/pages/LogoutPage.jsx`

- 不清理 `sessionStorage.post_auth_redirect`（该页是强制重登中转；主动退出已在 `handleLogout` / `useAuth().logout` 清理）。加一行注释说明，不改重定向 URL 构造、清 token 列表、reason 文案或 UI。

### 1.6 测试与证据脚本

1. 新增 `frontend-pc/tests/authRedirect-3782.test.mjs`（`node --test`，纯函数单测，注入 fake sessionStorage）：
   - 写入：`/merchants` + `?tab=orders&page=2` → key 值为 `/merchants?tab=orders&page=2`；`savePostAuthRedirect` 返回 true。
   - 消费：`consumePostAuthRedirect` 返回保存值且 key 被移除；再次调用返回 `/`（一次性，不重复带旧目标）。
   - 清理/默认落点：`clearPostAuthRedirect` 删除 key；先保存 `/orders` 再 `savePostAuthRedirect({pathname:'/', search:''}, storage)` → key 被清除且返回 false。
   - 负例/安全：`//evil.com/x`、`https://evil.com`、`/\evil.com`、`/callback`、`/logout`、`/orders\nX`、`''`、`null` → `consume`/`sanitize` 均返回 `/`；`save` 对 `/callback`、`/logout` 返回 false 且不覆盖既有值；`/orders?next=%2Fcallback` 被接受。
   - 输出 token：`POST_AUTH_REDIRECT_SAVE_OK=1`、`POST_AUTH_REDIRECT_CONSUME_OK=1`、`POST_AUTH_REDIRECT_CLEAR_OK=1`、`POST_AUTH_REDIRECT_NEGATIVE_OK=1`、`AUTH_REDIRECT_UNIT_EXIT=0`。
2. 新增 `frontend-pc/tests/authRedirectWiring-3782.test.mjs`（`node --test`，读取源码做接线断言 + 变异负例）：
   - `ProtectedRoute.jsx`：截取 `function redirectToLogin` 片段断言含 `saveCurrentPostAuthRedirect()`；截取 `useAuth()` 片段断言含 `clearPostAuthRedirect()`；变异删除调用后断言必须为 false。
   - `App.jsx`：截取 `function handleLogout` 断言含 `clearPostAuthRedirect()`；截取 `MainLayout` 的 `if (direct)` 分支断言含 `saveCurrentPostAuthRedirect()`；全文件断言 `consumePostAuthRedirect()` 出现 2 次且不含 `sessionStorage.getItem('post_auth_redirect')` / `sessionStorage.removeItem('post_auth_redirect')`；对三个变异（删 handleLogout 清理、删 direct 保存、删一处 consume）分别证明断言判红。
   - `services/api.js`：定位全部 5 处 `window.location.href = '/logout'`，每处前 400 字符窗口内必须含 `saveCurrentPostAuthRedirect()`；断言出现 5 次；变异删除任一处调用后断言判红。
   - `LogoutPage.jsx`：断言不含 `clearPostAuthRedirect` / `post_auth_redirect` 删除逻辑（强制重登中转保留目标）。
   - 输出 token：`PROTECTED_ROUTE_SAVES_REDIRECT=1`、`APP_CALLBACK_CONSUMES_REDIRECT=1`、`LOGOUT_CLEARS_REDIRECT=1`、`API_REAUTH_SAVES_REDIRECT=1`、`WIRING_MUTATION_NEGATIVE_CAUGHT=1`、`AUTH_REDIRECT_WIRING_EXIT=0`。
3. 新增 `scripts/verify-3782-ui.mjs`（esbuild + headless Chromium `--dump-dom`，沿用 `verify-3758-ui.mjs` 的 Chrome 探测/Chromium 缺失 exit 2 `CHROMIUM_NOT_FOUND`/base64 result 模式；不新增测试框架）：
   - 启动同源本地 HTTP server（`127.0.0.1` 临时端口），提供：
     - HTTP 路径 `/merchants?tab=orders&page=2`：HTML 载入 esbuild bundle（`React` + `BrowserRouter` + `ProtectedRoute`，无 token），真实渲染 `ProtectedRoute`；其 effect 触发 `redirectToLogin` 后浏览器真实导航到 `/logout`。
     - HTTP 路径 `/logout`：HTML 先设置 `window.APP_CONFIG = { pc: { iamExternalUrl: '<origin>/iam', iamClientId: 'test', iamRedirectUri: '<origin>/callback' } }`，再载入挂载真实 `LogoutPage` 的 bundle；`LogoutPage` 清 token 后真实导航到 `/iam/oauth/authorize?...`。
     - HTTP 路径 `/iam/oauth/authorize`：结果页内联脚本读取 `sessionStorage.getItem('post_auth_redirect')` 与 `location.pathname`，写入 `<pre id="result">` base64 JSON。
     - HTTP 路径 `/active-logout`：HTML 先设置 `sessionStorage.post_auth_redirect='/merchants?tab=orders'`，载入挂载真实 `useAuth().logout` 按钮并自动 click 的 bundle；`logout` 清目标后导航 [`/`](http://127.0.0.1/)。
     - HTTP 路径 `/`：结果页内联脚本读取 `sessionStorage.getItem('post_auth_redirect')` 与 `location.pathname` 写入 `<pre id="result">`。
   - 页面 prelude 记录 `error`/`unhandledrejection` 到 `sessionStorage.__ui3782_errors`，结果页汇总输出到 payload。
   - 用 Chromium `--headless=new --no-sandbox --disable-gpu --disable-dev-shm-usage --virtual-time-budget=30000 --dump-dom` 分别访问 `/merchants?tab=orders&page=2` 与 `/active-logout`，解析最终 `<pre id="result">`：
     - 流程 1 断言：最终 `pathname === '/iam/oauth/authorize'` 且 `redirect === '/merchants?tab=orders&page=2'`（ProtectedRoute 写入、LogoutPage 中转保留、含 query）。
     - 流程 2 断言：最终 `pathname === '/'` 且 `redirect === null`（主动 logout 清理目标并回默认落点）。
     - 断言累计 JS 错误为空。
   - 输出 token：`UI_PROTECTED_REDIRECT_SAVES_TARGET=1`、`UI_REDIRECT_TARGET_QUERY_PRESERVED=1`、`UI_FORCED_RELOGIN_PRESERVES_TARGET=1`、`UI_ACTIVE_LOGOUT_CLEARS_TARGET=1`、`UI_ACTIVE_LOGOUT_LANDS_HOME=1`、`PC_UI_NO_JS_ERRORS=1`、`PC_UI_RENDER_EXIT=0`。
4. 新增 `scripts/verify-3782.sh`（遵循 #3046）：`source scripts/verify-lib.sh`、`verify_lib_provenance 3782`、`verify_lib_finish 3782`、`verify_lib_dirty()` 排除 `docs/evidence/3782` 与 `tmp`；支持 `r1|r2|r3|r4|r5|all`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；`node22_env` 探测（缺失 exit 2，不静默 SKIP）。各行：
   - `r1`：`cd frontend-pc && heavy node --test tests/authRedirect-3782.test.mjs` → `docs/evidence/3782/R1-auth-redirect-unit.txt`，输出 4 个 `OK` token + `AUTH_REDIRECT_UNIT_EXIT=0`。
   - `r2`：`cd frontend-pc && heavy node --test tests/authRedirectWiring-3782.test.mjs` → `docs/evidence/3782/R2-auth-redirect-wiring.txt`，输出 4 个接线 token + `WIRING_MUTATION_NEGATIVE_CAUGHT=1` + `AUTH_REDIRECT_WIRING_EXIT=0`。
   - `r3`：`heavy node scripts/verify-3782-ui.mjs` → `docs/evidence/3782/R3-auth-redirect-ui.txt`，输出 6 个 UI token + `PC_UI_RENDER_EXIT=0`。
   - `r4`：Node 22 `cd frontend-pc && heavy ./node_modules/.bin/eslint src/utils/authRedirect.js src/components/ProtectedRoute.jsx src/App.jsx src/services/api.js src/pages/LogoutPage.jsx -f json`（统计 `no-undef` 次数）+ `cd frontend-pc && heavy npm run build` → `docs/evidence/3782/R4-pc-lint-build.txt`，输出 `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0`。
   - `r5`：Node 22 `cd frontend-pc && heavy node --test tests/authCallbackFailure.test.mjs tests/authCallbackFailureCopy-2732.test.mjs tests/pcSession.test.mjs tests/repairAccess-3656.test.mjs` → `docs/evidence/3782/R5-pc-auth-regression.txt`，输出 `PC_EXISTING_AUTH_TESTS_EXIT=0` `R5_PC_REGRESSION_EXIT=0`。
5. `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3782.sh all` 生成 R1–R5 产物、`docs/evidence/3782/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码 `1.0.<fix 短码>`，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3782/pre-ready-3782.json`。

### 被翻转的既有断言（语义变更强制清单）

- 无既有断言被翻转：既有 `authCallbackFailure.test.mjs`、`authCallbackFailureCopy-2732.test.mjs`、`pcSession.test.mjs`、`repairAccess-3656.test.mjs` 保持成立（本单不改回调失败视图、不改权限判定、不改 idle/session 语义）；`authCallbackFailureCopy-2732` 截取 `if (errorMsg) {` … `if (loading) {` 片段，本单不修改该片段。若实施中发现既有测试因源码片段变化失败，按 `root_cause: plan_gap` 走 `scripts/escalation_router.sh`，不得静默改断言。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 未登录访问 `/merchants` 登录后落首页 | 清空 token 后直接打开受保护深链 | `ProtectedRoute.redirectToLogin` 只跳 `/logout`，未写 `post_auth_redirect` | PC 无登录回跳测试；App 读取 `post_auth_redirect` 但无写入点未被发现 | `MainLayout` 渲染期 no-token 直接跳 IAM（F3）；`api.js` 5 处强制重登（F5） | 前端认证重定向层（`utils/authRedirect.js` + 接线） | R1 修前 `savePostAuthRedirect` 不存在/断言失败；R3 修前 `/logout` 后无目标 | R1/R2/R3 持续断言写入+含 query+消费 |
| 带 query 的目标（`/merchants?tab=orders&page=2`）登录后丢 query | 只保存 `location.pathname` | 若实现只写 pathname 不写 search | 无 query 保留断言 | `ProtectedRoute`、`App.redirectToIAMLogin`、`api.js` | 前端认证重定向层（`pathname + search`） | R1 断言保存值含 `?tab=orders&page=2`；R3 真实导航 payload 逐字比对 | R1/R3 固定含 query 的 fixture |
| 未登录访问深链不经过 `ProtectedRoute`，改后仍落首页 | `MainLayout` 先用 `!getToken()` 渲染期跳 IAM（F3） | `MainLayout.redirectToIAMLogin(true)` 直接 `buildIAMLoginURL()`，无保存点 | 无深链首跳断言 | 30s overlay 自动重登、立即重新登录按钮 | 前端认证重定向层（`MainLayout` direct 分支） | R2 片段断言 direct 分支含保存调用 + 变异负例；R3 真实从 `/merchants?...` 起跳 | R2 源码接线守卫锁定三入口均保存 |
| 主动退出后登录误回上次受保护页 | 用户点退出，但 `sessionStorage.post_auth_redirect` 残留旧值 | `handleLogout` / `useAuth.logout` 未清理该 key | 无主动退出清理断言 | `useAuth().logout`、`LogoutPage` 中转页 | 前端退出清理层（显式 logout 清空） | R1 清理断言；R2 清理接线 + 变异；R3 `/active-logout` 最终 redirect 为空 | R1/R2/R3 负例断言退出后目标不存在 |
| 强制重登中转页 `LogoutPage` 误清刚保存的目标 | 在 `LogoutPage` 无条件清理 `post_auth_redirect` | 若把「/logout 页」当主动退出处理会抹掉保存目标 | 无中转保留断言 | `ProtectedRoute→/logout→IAM`、`api.js→/logout→IAM` | 前端退出/中转职责分离（LogoutPage 只清 token） | R2 断言 LogoutPage 无清理；R3 经过真实 LogoutPage 后 payload 仍含目标 | R2+R3 流程断言中转保留 |
| 外部/协议相对 URL 造成开放重定向 | `post_auth_redirect` 被伪造为 `//evil.com` 或 `https://evil.com` | 若 `consume` 原样透传 `window.location.href` | 无安全负例 | `/callback`、`/logout` 作为回跳目标造成登录循环 | `utils/authRedirect.js` 白名单 sanitize | R1 对 `//evil.com`、`https://evil.com`、`/\evil.com`、`/callback`、`/logout`、控制字符断言返回 `/` | R1 安全负例 + R2 App 只调用统一 consume |
| 回跳目标无权限仍可绕过页面 | 回跳 `/merchants` 但账号无权限 | 若为回跳新增跳过权限的分支 | 无权限判定回归 | 所有 `ProtectedRoute requiredPermission` 路由 | 前端权限层保持不变（仅恢复 URL） | R2 确认未改权限判定；R5 `repairAccess-3656` 权限回归通过；目标仍渲染权限不足 | 不改 `ProtectedRoute` 权限逻辑；R5 回归 |
| 未登录直接访问首页被旧目标带回 | 用户在访问 `/` 前 sessionStorage 有旧值 | `savePostAuthRedirect('/')` 若不清理旧值 | 无默认落点清理断言 | 主动 logout、手动访问 `/` | `utils/authRedirect.js`（`pathname === '/'` 清空） | R1 断言保存 `/` 后 key 被移除且返回 false；R3 主动 logout 最终 `/` | R1/R3 负例断言默认落点 |
| 会话过期/401 重登后回首页而非当前页 | API 返回 401/40104/idle timeout/perm_version 变化 | `api.js` 5 处 `/logout` 跳转未保存当前路径（F5） | 无 api.js 认证失败回跳接线断言 | `handleAuthError`、refresh idle、perm_version、40104、40105-07 | `services/api.js` 统一在 `/logout` 前保存 | R2 逐个扫描 5 处窗口并变异删除判红 | R2 源码接线守卫锁定 5 处 |
| 回调失败/relogin 重试时目标丢失 | OAuth error/缺 code/relogin 分支提前消费 | 若在 failure 分支调用 `consumePostAuthRedirect` 会删掉目标 | 无失败保留断言 | `OAuthCallback` error 分支、缺 code 分支、relogin 分支 | `App.jsx OAuthCallback` 仅成功与 existingToken 分支消费 | R2 断言 `consumePostAuthRedirect()` 恰 2 处（成功/existingToken）且 failure 分支无消费；R1 断言行一次性消费 | R2 计数+片段守卫；R1 消费单测 |
| PC 与 H5 登录回跳实现不一致引发后续漂移 | PC 修完但 H5 已有独立实现 | 无统一 PC 侧 helper，重复手写 sessionStorage 读写 | 跨端差异文档未登记 PC 特定修复 | H5 `App-H5.jsx` 既有 `post_auth_redirect` 逻辑（不改） | 前端 PC 认证工具层（单文件 helper） | R1 统一入口测试；R2 禁止 App.jsx 裸 sessionStorage 读写 | 单一 `utils/authRedirect.js` + R2 禁止重复访问断言 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `post_auth_redirect` 纯函数契约：保存含 query、一次性消费、清理、安全白名单与开放重定向负例 | `frontend-pc/src/utils/authRedirect.js`、`frontend-pc/tests/authRedirect-3782.test.mjs`、`scripts/verify-3782.sh` | `bash scripts/verify-3782.sh r1`（Node 22 `node --test tests/authRedirect-3782.test.mjs`） | 合法相对路径与 `/`、`/callback`、`/logout`、`//evil.com`、`https://evil.com`、`/\evil.com`、控制字符、空值 | PC 前端纯函数（Node 22） | 保存 `/merchants?tab=orders&page=2` 后逐字读回；consume 返回保存值并移除 key，第二次返回 `/`；clear/保存 `/` 清除 key；非法输入全部回退 `/`；tokens `POST_AUTH_REDIRECT_SAVE_OK=1` `POST_AUTH_REDIRECT_CONSUME_OK=1` `POST_AUTH_REDIRECT_CLEAR_OK=1` `POST_AUTH_REDIRECT_NEGATIVE_OK=1` `AUTH_REDIRECT_UNIT_EXIT=0` | `bash scripts/verify-3782.sh r1` → `docs/evidence/3782/R1-auth-redirect-unit.txt` |
| R2 认证重定向接线守卫（保存/消费/清理 + 5 处 api 强制重登 + LogoutPage 不清理 + 变异负例） | `frontend-pc/src/components/ProtectedRoute.jsx`、`frontend-pc/src/App.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/src/pages/LogoutPage.jsx`、`frontend-pc/tests/authRedirectWiring-3782.test.mjs`、`scripts/verify-3782.sh` | `bash scripts/verify-3782.sh r2`（Node 22 `node --test tests/authRedirectWiring-3782.test.mjs`） | 源码接线（`redirectToLogin` / `MainLayout direct` / `handleLogout` / `useAuth.logout` / `OAuthCallback` 两处 consume / `api.js` 5 处 / `LogoutPage` 保目标）与对应变异负例 | PC 源码接线（Node 22 `node --test`，无 UI 行为声称；真实 DOM 由 R3 承担） | 所有接线断言通过且 4 组变异被捕获；`App.jsx` 无裸 `sessionStorage` 读写 `post_auth_redirect`；tokens `PROTECTED_ROUTE_SAVES_REDIRECT=1` `APP_CALLBACK_CONSUMES_REDIRECT=1` `LOGOUT_CLEARS_REDIRECT=1` `API_REAUTH_SAVES_REDIRECT=1` `WIRING_MUTATION_NEGATIVE_CAUGHT=1` `AUTH_REDIRECT_WIRING_EXIT=0` | `bash scripts/verify-3782.sh r2` → `docs/evidence/3782/R2-auth-redirect-wiring.txt` |
| R3 真实浏览器 DOM 认证流程：未登录访问 `/merchants?tab=orders&page=2` 经 `ProtectedRoute` + `LogoutPage` 保存目标并到 IAM；主动 logout 清目标并回 `/` | `scripts/verify-3782-ui.mjs`、`frontend-pc/src/utils/authRedirect.js`、`frontend-pc/src/components/ProtectedRoute.jsx`、`frontend-pc/src/pages/LogoutPage.jsx`、`scripts/verify-3782.sh` | `bash scripts/verify-3782.sh r3`（esbuild + headless Chromium 真实 DOM `render(` + 真实导航 `--dump-dom`；`node scripts/verify-3782-ui.mjs`） | 无 token 打开 `/merchants?tab=orders&page=2`；预置旧目标 `/merchants?tab=orders` 后 autouse `useAuth().logout` 自动 click | PC 真实浏览器 DOM | 流程 1 最终 URL 为 `/iam/oauth/authorize` 且 `post_auth_redirect` 逐字 `/merchants?tab=orders&page=2`（含 query；经真实 `LogoutPage` 未丢）；流程 2 最终 URL `/` 且 `post_auth_redirect` 为 null；无 JS 错误；tokens `UI_PROTECTED_REDIRECT_SAVES_TARGET=1` `UI_REDIRECT_TARGET_QUERY_PRESERVED=1` `UI_FORCED_RELOGIN_PRESERVES_TARGET=1` `UI_ACTIVE_LOGOUT_CLEARS_TARGET=1` `UI_ACTIVE_LOGOUT_LANDS_HOME=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0` | `bash scripts/verify-3782.sh r3` → `docs/evidence/3782/R3-auth-redirect-ui.txt` |
| R4 PC 改动文件 ESLint（no-undef=0）与 fresh 构建（evidence_type: static；UI 行为由 R3 承担） | `frontend-pc/src/utils/authRedirect.js`、`frontend-pc/src/components/ProtectedRoute.jsx`、`frontend-pc/src/App.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/src/pages/LogoutPage.jsx`、`scripts/verify-3782.sh` | `bash scripts/verify-3782.sh r4`（Node 22 ESLint 5 个源文件 + `npm run build`） | fix commit 后干净工作树；Node 22；`frontend-pc/node_modules` 可用 | PC 构建产物 | `PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | `bash scripts/verify-3782.sh r4` → `docs/evidence/3782/R4-pc-lint-build.txt` |
| R5 既有认证/会话/权限回归测试保持全绿 | `frontend-pc/tests/authCallbackFailure.test.mjs`、`frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs`、`frontend-pc/tests/pcSession.test.mjs`、`frontend-pc/tests/repairAccess-3656.test.mjs`、`scripts/verify-3782.sh` | `bash scripts/verify-3782.sh r5`（Node 22 `node --test` 4 个既有测试文件） | fix commit 后干净工作树；既有回调失败视图、PC session idle、repair 权限守卫 | PC 既有回归（Node 22） | 4 个既有测试全绿；tokens `PC_EXISTING_AUTH_TESTS_EXIT=0` `R5_PC_REGRESSION_EXIT=0` | `bash scripts/verify-3782.sh r5` → `docs/evidence/3782/R5-pc-auth-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | Node 22 `node --test` 纯函数单元测试（保存/消费/清理/安全负例；无 UI 行为声称） |
| R2 | static | Node 22 `node --test` 源码接线断言 + 变异负例（无 UI 行为声称；真实 DOM 由 R3 承担） |
| R3 | render | esbuild + headless Chromium 真实 DOM `render(` + 真实导航 `--dump-dom`（流程 1/2，含 query 与清理断言） |
| R4 | static | Node 22 ESLint + fresh `npm run build` 退出码（无 UI 行为声称） |
| R5 | static | Node 22 既有认证/会话/权限测试退出码（无 UI 行为声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | fake sessionStorage Map；location 对象 `{pathname:'/merchants',search:'?tab=orders&page=2'}` 与负例集合 `//evil.com/x`、`https://evil.com`、`/\evil.com`、`/callback`、`/logout`、`/orders\nX`、空值 | `bash scripts/verify-3782.sh r1`（Node 22 `node --test tests/authRedirect-3782.test.mjs`） | `docs/evidence/3782/R1-auth-redirect-unit.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`POST_AUTH_REDIRECT_SAVE_OK=1` `POST_AUTH_REDIRECT_CONSUME_OK=1` `POST_AUTH_REDIRECT_CLEAR_OK=1` `POST_AUTH_REDIRECT_NEGATIVE_OK=1` `AUTH_REDIRECT_UNIT_EXIT=0`；保存值逐字 `/merchants?tab=orders&page=2`；consume 第二次返回 `/`；全部非法输入返回 `/` | 保存时丢 query；consume 不删除 key 导致重复回跳；非法路径/协议相对 URL 原样返回；保存 `/` 不清旧值；任一 token 非期望值 |
| R2 | fix commit 后干净工作树；5 个源文件当前源码；变异片段（删除对应保存/消费/清理调用） | `bash scripts/verify-3782.sh r2`（Node 22 `node --test tests/authRedirectWiring-3782.test.mjs`） | `docs/evidence/3782/R2-auth-redirect-wiring.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PROTECTED_ROUTE_SAVES_REDIRECT=1` `APP_CALLBACK_CONSUMES_REDIRECT=1` `LOGOUT_CLEARS_REDIRECT=1` `API_REAUTH_SAVES_REDIRECT=1` `WIRING_MUTATION_NEGATIVE_CAUGHT=1` `AUTH_REDIRECT_WIRING_EXIT=0`；`consumePostAuthRedirect()` 恰 2 处且无裸 sessionStorage `post_auth_redirect`；5 处 `/logout` 前均有保存；LogoutPage 无清理 | 任一入口缺保存/消费/清理调用；api.js 任一 `/logout` 缺保存；LogoutPage 误清目标；变异负例未被判红；任一 token 非期望值 |
| R3 | 本地 HTTP server 两流程：`/merchants?tab=orders&page=2`（无 token，经真实 ProtectedRoute → /logout LogoutPage → /iam/oauth/authorize）；`/active-logout`（预置 `post_auth_redirect=/merchants?tab=orders`，真实 `useAuth().logout` click → `/`） | `bash scripts/verify-3782.sh r3`（esbuild + headless Chromium 真实 DOM `render(` / 真实导航 `--dump-dom`） | `docs/evidence/3782/R3-auth-redirect-ui.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI_PROTECTED_REDIRECT_SAVES_TARGET=1` `UI_REDIRECT_TARGET_QUERY_PRESERVED=1` `UI_FORCED_RELOGIN_PRESERVES_TARGET=1` `UI_ACTIVE_LOGOUT_CLEARS_TARGET=1` `UI_ACTIVE_LOGOUT_LANDS_HOME=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0`；流程 1 payload `pathname=/iam/oauth/authorize` 且 `redirect=/merchants?tab=orders&page=2`；流程 2 payload `pathname=/` 且 `redirect=null` | 流程 1 最终落 `/logout` 或目标为空/丢 query；LogoutPage 清掉目标；主动 logout 后仍残留 `/merchants?tab=orders`；流程 2 未回 `/`；出现 JS runtime error；任一 token 非期望值 |
| R4 | fix commit 后干净工作树；Node 22；5 个 PC 源文件；清空/重建 `frontend-pc/dist` fresh 构建 | `bash scripts/verify-3782.sh r4`（Node 22 ESLint 5 文件 + `npm run build`） | `docs/evidence/3782/R4-pc-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | ESLint error/no-undef>0；`npm run build` 非 0；任一 token 非期望值 |
| R5 | fix commit 后干净工作树；4 个既有测试文件 | `bash scripts/verify-3782.sh r5`（Node 22 `node --test` 既有认证/会话/权限测试） | `docs/evidence/3782/R5-pc-auth-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_EXISTING_AUTH_TESTS_EXIT=0` `R5_PC_REGRESSION_EXIT=0` | 任一既有认证/会话/权限测试失败；任一 token 非期望值 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3782`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 5 token；R2 6 token；R3 7 token；R4 4 token；R5 2 token（与 Evidence Contract 逐字一致）。
- title/section order：R3 流程 1 最终路径必须是 `/iam/oauth/authorize` 且保存目标逐字 `/merchants?tab=orders&page=2`；流程 2 最终路径 `/` 且目标为 null。
- language：不新增用户可见文案/i18n key；保留既有中文 reason 与 console 诊断前缀。
- derived values：仅保存 `pathname + search` 原值；不构造/重写路径；消费端不猜目标，非法值回退 `/`。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3782` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3782/R1-auth-redirect-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3782/R2-auth-redirect-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3782/R3-auth-redirect-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3782/R4-pc-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3782/R5-pc-auth-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3782.sh r1` | `docs/evidence/3782/R1-auth-redirect-unit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`POST_AUTH_REDIRECT_SAVE_OK=1` `POST_AUTH_REDIRECT_CONSUME_OK=1` `POST_AUTH_REDIRECT_CLEAR_OK=1` `POST_AUTH_REDIRECT_NEGATIVE_OK=1` `AUTH_REDIRECT_UNIT_EXIT=0` | 5 个 token 取断言列值 | 保存丢 query；consume 不删 key；非法/外部 URL 原样返回；保存 `/` 不清旧值；任一 token 非期望值 | dev |
| R2 | `bash scripts/verify-3782.sh r2` | `docs/evidence/3782/R2-auth-redirect-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PROTECTED_ROUTE_SAVES_REDIRECT=1` `APP_CALLBACK_CONSUMES_REDIRECT=1` `LOGOUT_CLEARS_REDIRECT=1` `API_REAUTH_SAVES_REDIRECT=1` `WIRING_MUTATION_NEGATIVE_CAUGHT=1` `AUTH_REDIRECT_WIRING_EXIT=0` | 6 个 token 取断言列值 | 任一入口缺保存/消费/清理；api.js 任一 `/logout` 缺保存；LogoutPage 误清目标；变异负例未判红；任一 token 非期望值 | dev |
| R3 | `bash scripts/verify-3782.sh r3` | `docs/evidence/3782/R3-auth-redirect-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI_PROTECTED_REDIRECT_SAVES_TARGET=1` `UI_REDIRECT_TARGET_QUERY_PRESERVED=1` `UI_FORCED_RELOGIN_PRESERVES_TARGET=1` `UI_ACTIVE_LOGOUT_CLEARS_TARGET=1` `UI_ACTIVE_LOGOUT_LANDS_HOME=1` `PC_UI_NO_JS_ERRORS=1` `PC_UI_RENDER_EXIT=0` | 7 个 token 取断言列值 | 流程 1 丢目标/丢 query；LogoutPage 清目标；主动 logout 残留旧目标或未回 `/`；出现 JS runtime error；任一 token 非期望值 | dev |
| R4 | `bash scripts/verify-3782.sh r4` | `docs/evidence/3782/R4-pc-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_NO_UNDEF=0` `PC_BUILD_EXIT=0` `R4_LINT_BUILD_EXIT=0` | 4 个 token 取断言列值 | ESLint error 或 no-undef>0；`npm run build` 非 0；任一 token 非期望值 | dev |
| R5 | `bash scripts/verify-3782.sh r5` | `docs/evidence/3782/R5-pc-auth-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_EXISTING_AUTH_TESTS_EXIT=0` `R5_PC_REGRESSION_EXIT=0` | 2 个 token 取断言列值 | 任一既有认证/会话/权限测试失败；任一 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3782 正文（现象/根因方向/期望/验收建议：未登录访问受保护路由登录回原目标含 query；主动退出不误带旧目标；无权限按正常权限页处理；补写入/清理/回跳断言）；② 现有实现真值：`frontend-pc/src/components/ProtectedRoute.jsx:81-86`（只跳 `/logout`）、`frontend-pc/src/App.jsx:925-929,999-1004`（读 `post_auth_redirect` 但无写入）、`App.jsx:150-175,628-633`（no-token 直接跳 IAM）、`App.jsx:107-129`（主动 logout）、`services/api.js:151,177,300,319,327`（强制重登）、`pages/LogoutPage.jsx:22-47`（强制重登中转）；③ 角色清单：`docs/spec/permissions.md` 权限矩阵与 `App.jsx:760-762` `/merchants` 等路由的 `ProtectedRoute` 权限守卫（回跳不改变权限判定）。
- **差异核对**：`git fetch origin --prune`；baseline `origin/develop`=`d0a1aad414101f3b286d14a9103177326ad39706`；`grep -rn "post_auth_redirect" frontend-pc/src` 仅命中 `App.jsx:927,928,1001,1003`（无写入）；`grep -rn "location.href = '/logout'" frontend-pc/src` 命中 `services/api.js` 5 处 + `ProtectedRoute.jsx:85`。若 `/work` 发现基线已漂移或同文件存在冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **差异核对（核心文档）**：`docs/spec/ui/ui.md` 的 `post_auth_redirect` 条目均为移动端/H5 购物车/结算流程；PC 后台登录回跳无既有规格 → 无 Core Update；`docs/cases/h5-weapp-differences.md` 无 H5↔weapp 新差异。
- **端点表**：本单纯前端，不新增/不修改任何后端端点或 API 路径；无 `docs/spec/api/api.md` 变更。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`plan-lint`），未运行 Node/npm/eslint/build/全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点执行。盲区：`frontend-pc` 无 jsdom/vitest，R1/R2 用 Node 22 内置测试，R3 用 esbuild + headless Chromium 真实 DOM + 同源本地 HTTP server 导航；Chromium 缺失 exit 2 不静默 SKIP；R4 ESLint 统计 JSON 中 `no-undef` 次数；R5 仅运行 4 个既有认证/会话/权限测试文件，不跑全量 `node --test` / 全量 `npm run smoke`。
- **执行顺序**：先新增 `frontend-pc/src/utils/authRedirect.js` → 接线 `ProtectedRoute.jsx` / `App.jsx` / `services/api.js` / `LogoutPage.jsx` → 新增测试/证据脚本 → fix commit 后干净 worktree 运行 `bash scripts/verify-3782.sh all` → 生成 `docs/evidence/3782/evidence.json` 与 `pre-ready-3782.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 保存口径：未登录/强制重登时保存当前 `pathname + search` 原值；`pathname === '/'` 清空；仅接受单 `/` 开头相对路径，拒绝 `//`、`/\`、绝对 URL、控制字符、`/callback`、`/logout` | Architect（Issue 期望 + 安全基线） | 已锁定：R1 保存/消费/清理/负例；R2 App 无裸 sessionStorage；R3 含 query 真实流程 | 无；非法路径原样透传或丢 query 即 FAIL |
| D2 强制重登 vs 主动退出：`ProtectedRoute.redirectToLogin`、`MainLayout.redirectToIAMLogin(true)`、`api.js` 5 处保存目标；`handleLogout`、`useAuth().logout` 清理目标；`LogoutPage` 作为强制重登中转不清理 | Architect（F3/F4/F5 职责分离） | 已锁定：R2 接线与变异负例；R3 两流程真实 DOM 验证 | 无；若 LogoutPage 清目标则 R3 流程 1 失败 |
| D3 权限不绕过：回跳只恢复 URL，不跳过 `ProtectedRoute` 的 role/permission 检查；不新增任何绕过分支或白名单 | Architect（Issue 期望「目标路由无权限时按正常权限页处理」） | 已锁定：不改权限判定；R5 `repairAccess-3656` 回归；R2 仅改 redirect/save/consume 调用 | 若实施需要权限改动 → `plan_gap` 回 Architect |
| D4 证据形态：R1/R2 为 Node 22 `node --test`（R2 源码接线 + 变异负例，不声称 UI 行为）；R3 为真实浏览器 DOM `render(` + 真实导航；R4 ESLint + fresh build；R5 既有回归；`UI static exemption`：R2 静态接线不视为 UI 行为声称（UI 由 R3 承担） | Architect（verification-matrix §2.1 + 既有 PC 证据模式） | 已锁定：Evidence Types 标注；R3 token 含 DOM 断言；Decision Lock 本行 | 无 |
| D5 范围边界：仅 PC 后台登录重定向链路；不改移动端/H5（已有 `post_auth_redirect`）、不改后端/IAM/OAuth 端点、不改登录页文案/密码登录、不改权限判定、不改 `docs/spec/**` 核心文档 | Architect（Issue 范围 + 现状 F1–F6） | 已锁定：`## Out of Scope` 列出；Files allowlist 精确列出变更文件 | 若实施发现跨端需求 → `plan_gap` 回 Architect |
| D6 Core Docs：`docs/spec/ui/ui.md` / `docs/spec/features.md` / `docs/spec/api/api.md` / `docs/spec/permissions.md` / `docs/topics/iam/iam.md`（symlink）/ `docs/cases/h5-weapp-differences.md` 无 PC 登录回跳规格冲突，无需 Core Update | Architect（core-doc 只读核对） | 已锁定：无 Core Update 章节；不改核心文档 | 无 |
| D7 检查模块/标签：`WARN:CHECK_UNKNOWN_TAG frontend` / `pc` 为业务域标签；selector 返回 5 模块（baseline 3 + `frontend-diag` + `diag-feasibility`）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务缺陷阻塞 | 无 |
| D8 验证范围：行级只跑 R1–R5（定向 Node 测试 + 真实 DOM + ESLint/build + 既有 4 文件回归）；不跑全量 `node --test`、不跑 `npm run smoke`（PC 无该脚本）、不把全量 pre-ready 作为行级命令；全量回归由批次 gate 承担 | Architect（#70 验证层级 +#2651 吞吐规则） | 已锁定：R1–R5 token 集合与命令；全量由批次 gate 承担 | 无 |

## Out of Scope

- 不改 `frontend-mobile/**` / H5 `App-H5.jsx`（其 `post_auth_redirect` 写入/消费已有独立实现，本单仅修复 PC 后台 `/merchants` 等路由）。
- 不改后端 Go / IAM / OAuth authorize/callback 协议、路由、配置或 token 结构；不新增端点；不改 `docs/spec/api/api.md`。
- 不改登录页/回调失败视图文案、密码登录、`authCallbackFailure.js` 文案 owner、`apiError.js` 错误语义。
- 不改 `ProtectedRoute` 的 `requiredRoles` / `requiredPermission` / `isSystemLevelRole` / `excludeSystemRoles` 权限判定；不新增权限白名单或回跳绕过。
- 不改 `LogoutPage` 的 token/cookie 清理清单、reason 文案、UI 渲染或 IAM authorize URL 参数（仅不清理 `post_auth_redirect` 并加注释）。
- 不改 idle/session 过期 overlay 的 30s 计时、`last_logout_reason`、`auth_debug` 调试字段。
- 不引入新依赖/测试框架/jsdom/vitest；不运行全量 `node --test`、全量 `npm run smoke`、全量 pre-ready（analyze 只读；行级证据只跑定向测试/真实 DOM/ESLint/build/既有回归）。
- 不修改 `docs/evidence/3782/plan.md` 之外的既有证据目录或无关测试。

### Workload

- Size: M
- Basis: 5 个 PC 源文件（1 个新增纯函数 util + 4 个接线文件）+ 2 个 Node 测试 + 1 个真实浏览器 DOM 验证脚本 + 1 个证据 runner + 5 行证据产物 + evidence.json/pre-ready 报告；无后端/模型迁移/端点/外部依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-pc/src/utils/authRedirect.js`
- `frontend-pc/src/components/ProtectedRoute.jsx`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/pages/LogoutPage.jsx`

测试与证据 runner：

- `frontend-pc/tests/authRedirect-3782.test.mjs`
- `frontend-pc/tests/authRedirectWiring-3782.test.mjs`
- `frontend-pc/tests/authCallbackFailure.test.mjs`
- `frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs`
- `frontend-pc/tests/pcSession.test.mjs`
- `frontend-pc/tests/repairAccess-3656.test.mjs`
- `scripts/verify-3782-ui.mjs`
- `scripts/verify-3782.sh`

证据与报告：

- `docs/evidence/3782/R1-auth-redirect-unit.txt`
- `docs/evidence/3782/R2-auth-redirect-wiring.txt`
- `docs/evidence/3782/R3-auth-redirect-ui.txt`
- `docs/evidence/3782/R4-pc-lint-build.txt`
- `docs/evidence/3782/R5-pc-auth-regression.txt`
- `docs/evidence/3782/plan.md`
- `docs/evidence/3782/evidence.json`
- `docs/evidence/3782/pre-ready-3782.json`

*Model: deepseek-v4.1-flash*

