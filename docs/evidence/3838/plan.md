## Accepted Plan (Rev 1)

Issue: #3838 — [Bug][weapp] 多个注册页堆叠时协议同意结果丢失：返回后「我已阅读并同意」仍无法勾选
Checks-Index: v1
Tags: bug, status:todo, size:M, code:js, weapp

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,weapp,frontend,code:mobile" --files "frontend-mobile/src/components/AgreementCheckbox.jsx,frontend-mobile/src/pages/ContentPage.jsx,frontend-mobile/src/services/api.js,frontend-mobile/src/pages-weapp/login/Login.jsx,frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/frontend-diag.md` / `prompts/checks/api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG weapp`、`WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG code:mobile`（流程/领域标签，不是 checks 模块名；登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` 由 R1/R2 真实 `render(` + `fireEvent` + `screen` + DOM 断言承担；`render-smoke-check` 由 R1/R2 渲染与 R3/R4 双端 fresh build 承担；`i18n-scan` 不新增用户可见文案/locale；`presentation-contract` 无 section/label/locale/export 体系变更；`contract-check` / `fn-contract-check` 无 API/数据契约变更（仅前端本地导航与组件内部结果传递）；`diag-feasibility` / `ux-walkthrough` 由 R1/R2 组件渲染与流程断言覆盖；`rich-content-check` 本单不改 RichContent。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `node` / `npm` / `vitest` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（#3780/#3793/#3808/#3819/#3828 等，无与 #3838 冲突的既有结论）。
> * `[Core Update Required]`：无（`docs/spec/ui/ui.md:2275-2284`、`docs/cases/account-select.md:365-371`、`docs/topics/wechat/wechat-login.md:466-471` 已要求「返回后勾选框选中/可继续注册」；本单是实现缺陷修复，不改变口径、不改核心文档）。

## 0. 现状核对（只读，baseline `origin/develop`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | `AgreementCheckbox` 的 `applyResult` 读取**全局单例** `storage['agreement_consent_result']` 后立即 `storage.removeItem(...)`，随后 `onChange(result === 'agree')`；`ContentPage.finishConsent` 写入同一全局键并 `eventBus.emit(AGREEMENT_CONSENT_EVENT)` | `frontend-mobile/src/components/AgreementCheckbox.jsx:17-34`；`frontend-mobile/src/pages/ContentPage.jsx:79-87` | weapp 页面栈多个 `profile-complete` 实例同时挂载时，eventBus 同步触发所有实例监听器；第一个执行者消费掉全局键，其他实例（含用户可见的顶层页）读到空值 → `agreed` 仍 false；返回后 `useDidShow` 再读 storage 已为空，无法恢复 |
| F2 | 同意结果无「发起页/请求」标识：`AgreementCheckbox.openConsent` 跳转 `/pages-weapp/content/index?key=related_agreements&consent=1`，未携带请求 ID；`ContentPage` 也不知道结果应回写给哪一个实例 | `frontend-mobile/src/components/AgreementCheckbox.jsx:38-48`；`frontend-mobile/src/pages/ContentPage.jsx:23,79-87` | 结果只能全局广播 + 一次性消费，无法按页面实例隔离 |
| F3 | 注册入口 `resolveLogin` 在无账号/待续会话/结账无顾客上下文三种分支用 `navigation.navigateTo('/pages-weapp/profile-complete/index...')` 无条件入栈；`navigation.navigateTo` 只是 `Taro.navigateTo({url})`，不检查页面栈是否已有目标路由 | `frontend-mobile/src/services/api.js:248,268,277`；`frontend-mobile/src/platform/index.weapp.js:237-238` | 并发/重复点击（或当前栈已含 `profile-complete`）会继续 push，产生多个 `pages-weapp/profile-complete/index` 实例 |
| F4 | 注册/登录成功跳转同样无条件 `Taro.redirectTo`：`Login` 新用户 → `profile-complete`、`AccountSelect` 注册 → `profile-complete`；`Login` 的微信/账密提交按钮无同步 in-flight 防重，快速双击可发起并行登录并重复跳转 | `frontend-mobile/src/pages-weapp/login/Login.jsx:25-65,67-144,167-181`；`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:391-393` | 重复提交/重复跳转可能保留/制造不可用的重复注册页栈 |
| F5 | 既有测试盲区：无任何测试覆盖「两个 `AgreementCheckbox` 实例同时挂载 + 一次同意结果」「页面栈已含目标路由时的注册/登录跳转」「登录按钮快速双击」；既有注册/登录测试只塞全局 `agreement_consent_result='agree'` 模拟前置 | `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx:54,72`；`register-address-3313.test.jsx:70`；`second-doc-type-3562.test.jsx:115` | 缺陷由测试盲区漏过；需新增 #3838 渲染用例且不翻转既有「全局键挂载回填」断言 |
| F6 | 核心文档/红线：`docs/spec/ui/ui.md:2281-2284` 要求「点同意 → 返回来源页，勾选框选中；点不同意 → 返回保持未选中」；`docs/cases/account-select.md:367-371` 同口径；`docs/topics/wechat/wechat-login.md:469-471` 写 weapp 两页共用 `AgreementCheckbox` 且「同意/不同意返回后回写选中/未选中（storage + useDidShow）」；`docs/cases/h5-weapp-differences.md:45` A19 要求两端同意语义等价、无新增差异；`AGENTS.md` 前端流程可达性红线要求 weapp 可达控件用 Taro 组件（本单只改共享组件逻辑与导航，不新增原生 HTML 标签） | `docs/spec/ui/ui.md:2275-2284`；`docs/cases/account-select.md:365-371`；`docs/topics/wechat/wechat-login.md:466-471`；`docs/cases/h5-weapp-differences.md:45` | 修复方向与核心文档一致；无冲突、无新跨端差异、无 Core Update |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 注册入口未防重复导航/重复页面实例（多次点击会堆叠多个 `profile-complete` 页面） | D1：在 `services/api.js` 新增并导出纯决策 `decideSinglePageNav(stackRoutes, targetUrl, options)` 与执行器 `openSinglePage(url, options)`（基于 `Taro.getCurrentPages()`：顶层已是目标 → no-op；栈内已有目标 → `navigateBack` 回退到既有实例；不存在 → `navigate` 或 `replace` 时 `redirectTo`）。`resolveLogin` 三处 `profile-complete` 入口改走 `openSinglePage`；`Login` 新用户与 `AccountSelect` 注册入口改走 `openSinglePage(..., { replace: true })`（栈内已有则回退复用，不再新增相同路由实例） |
| 重复点击注册/登录触发重复请求/重复导航 | D2：`Login.jsx` 为微信一键登录 / 账密登录按钮加同步 in-flight 守卫（`useRef` 或模块级布尔 + `finally` 复位），双击期间第二次点击直接忽略，只发一次 `wx.login`/`/auth/login` 与一次跳转；`Profile.jsx` 已有 `loginBusy`（#1694）保持不动 |
| `AgreementCheckbox` 全局单例 storage + eventBus 一次性消费，多个注册页实例时结果被第一个监听器吃掉 | D3：改为**按请求 ID 隔离**：点击勾选框时生成唯一 `request_id`，weapp 拼入同意页 URL（`...&consent=1&request_id=<id>`）并存组件 ref；H5 将 `request_id` 写入 `storage['agreement_consent_request']`（组件因 SPA 路由卸载/重挂，需持久化到返回）。`ContentPage.finishConsent` 优先取 `request_id`（query 或 H5 storage fallback），把结果写入 `agreement_consent_result:<request_id>`（无 request_id 时才写旧全局键兼容）；`AgreementCheckbox.applyResult` 只消费自己 `request_id` 对应的结果键（读后删除该键 + H5 清 request key），不匹配的实例看到无结果直接 no-op；旧全局键仍保留挂载回填兼容（既有测试/旧缓存） |
| 从协议同意页返回后当前可见注册页复选框必定选中，可继续注册 | D3：`finishConsent` 写 per-request 结果 → `eventBus.emit(AGREEMENT_CONSENT_EVENT)`（发起页在页面栈中仍挂载，监听器按自身 request_id 命中并 `onChange(true)`）→ `navigateBack`；返回后 `useDidShow` 再次检查同一 request_id 结果（幂等，已消费则 no-op）。隐藏的旧注册页 request_id 不匹配，不消费、不误选、不抢结果。同意/不同意语义保持：agree → 选中，disagree → 保持未选中 |
| 单页正常流程不回归 | D3 保留旧 `agreement_consent_result` 挂载回填路径（`onMount`/`useDidShow`）与旧 `AGREEMENT_CONSENT_RESULT_KEY` / `AGREEMENT_CONSENT_EVENT` 导出；D3 仅在存在 request_id 时改走 per-request 键。既有 H5/weapp 注册/登录冒烟用例（预置全局键）零改动保持通过（R3 回归） |
| 补 H5/weapp 用例（多注册页 stacked 场景） | D4：新增 `agreement-consent-stacked-3838.test.jsx`（weapp 平台 mock：两个 `AgreementCheckbox` 同时挂载 → 顶层实例打开同意页（URL 带 request_id）→ 渲染真实 `ContentPage` 等待倒计时结束点「同意」→ 事件/返回后仅顶层 `onChange(true)`、隐藏实例不被消费/不误选、结果键被消费、旧全局键双实例负例复现丢失）与 `single-page-nav-3838.test.jsx`（纯决策 + `openSinglePage` + `resolveLogin` 复用栈 + `Login` 快速双击只发一次请求/一次跳转）；R1/R2 捕获全部 token |
| 不引入 weapp 原生 HTML 交互/媒体标签；不破坏构建 | D3/D1 只改 JS 逻辑与既有 Taro 组件（`View/Text` 不变），不新增 JSX 原生标签；R4 fresh `build:weapp` + wxml 探针 `R4_WXML_NATIVE_TAGS=0`；R3 fresh `build:h5` + ESLint + 既有回归 |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/services/api.js`：单实例页面栈导航 helper + 注册入口接线

1. 顶部新增 `import Taro from '@tarojs/taro'`（共享模块已有多处直接 import Taro，无新平台依赖）。
2. 新增并导出**纯函数** `decideSinglePageNav(stackRoutes, targetUrl, options = {})`：
   - 归一化路由：取冒号前路径、去首尾 `/`（`pages-weapp/profile-complete/index` 形式），忽略 query。
   - `target` 为空 → `{ type: options.replace ? 'redirect' : 'navigate' }`。
   - `routes = (stackRoutes || []).map(normalize)`；若栈顶 `=== target` → `{ type: 'noop' }`（当前已在目标页，不 push 不 pop）。
   - 若栈内已存在 `target`（取 `lastIndexOf`）→ `delta = routes.length - 1 - idx`；`delta > 0` → `{ type: 'back', delta }`，否则 `{ type: 'noop' }`（复用既有实例，避免堆叠）。
   - 否则 → `{ type: options.replace ? 'redirect' : 'navigate' }`。
3. 新增并导出**执行器** `openSinglePage(url, options = {})`：
   - 读取 `Taro.getCurrentPages()`（不可用/非函数时回退空数组），把每页 `route`（或字符串）传给 `decideSinglePageNav(stack, url, options)`；
   - `noop` → 不调用任何 Taro 导航；`back` → `Taro.navigateBack({ delta })`；`redirect` → `Taro.redirectTo({ url })`；`navigate` → `Taro.navigateTo({ url })`；返回 action 供测试/诊断。
4. `resolveLogin` 三处 `profile-complete` 入口替换：
   - `navigation.navigateTo('/pages-weapp/profile-complete/index?mode=member')` → `openSinglePage('/pages-weapp/profile-complete/index?mode=member')`
   - `navigation.navigateTo('/pages-weapp/profile-complete/index?session_id=...')` → `openSinglePage('/pages-weapp/profile-complete/index?session_id=...')`
   - `navigation.navigateTo('/pages-weapp/profile-complete/index')` → `openSinglePage('/pages-weapp/profile-complete/index')`
   - 其余 `navigation.navigateTo('/pages-weapp/account-select/index')` 不变（非本单注册页堆叠路径）。
5. 不改 `platform/index.weapp.js` / `platform/browser.js`（控制改动面；helper 在共享 service 层使用 Taro 页面栈 API，H5 不调用注册 weapp 路由）。

### D2 `frontend-mobile/src/pages-weapp/login/Login.jsx` + `AccountSelect.jsx`：重复入口与双击防重

1. `Login.jsx`：
   - 从 `services/api` 增补导入 `openSinglePage`；`handleWxLogin` 新用户分支 `Taro.redirectTo({ url: '/pages-weapp/profile-complete/index' })` → `openSinglePage('/pages-weapp/profile-complete/index', { replace: true })`（栈内已有则回退复用；否则成为一次替换，不新增栈深度）。
   - 组件内新增同步 in-flight 守卫（`useRef(false)`；如用模块级布尔需同样 `finally` 复位）：`handleWxLoginClick` / `handleIAMLoginClick` 先校验 `agreed`，若在途直接 `return`；置位后 `await handleWxLogin()` / `await handleIAMLogin(identifier, password)`，`finally` 复位；不改已有校验文案与成功流程。
2. `AccountSelect.jsx`：从 `services/api` 增补导入 `openSinglePage`；`goRegister` 的 `Taro.redirectTo({ url: '/pages-weapp/profile-complete/index' })` → `openSinglePage('/pages-weapp/profile-complete/index', { replace: true })`。
3. 不修改 `Profile.jsx`（其 `loginBusy` 已防重复点击；用户名密码登录打开的是 `login` 页，不是本单 `profile-complete` 堆叠入口）。

### D3 `AgreementCheckbox.jsx` + `ContentPage.jsx`：按 request_id 隔离的协议同意结果

1. `AgreementCheckbox.jsx` 新增导出：
   - `export const AGREEMENT_CONSENT_REQUEST_KEY = 'agreement_consent_request'`
   - `export const agreementConsentResultKey = (requestId) => `agreement_consent_result:${requestId}``
   - 保留 `AGREEMENT_CONSENT_RESULT_KEY` / `AGREEMENT_CONSENT_EVENT` 导出与旧全局键语义（兼容既有测试/旧缓存）。新增内部 `nextConsentRequestId()`（时间戳 + 递增序号/随机串，单页内唯一，纯前端无网络）。
2. `AgreementCheckbox` 内部：
   - `const pendingRequestRef = useRef('')`；
   - `openConsent`：生成 `requestId`，`pendingRequestRef.current = requestId`；weapp：`Taro.navigateTo({ url: `${CONSENT_URL_WEAPP}&request_id=${encodeURIComponent(requestId)}` })`；H5：`storage.setItem(AGREEMENT_CONSENT_REQUEST_KEY, requestId)` 后调用既有 `onOpenConsent()`（回调签名不变，`Register.jsx` 不用改）或 fallback `navigation.redirect`；
   - `applyResult`：先解析当前待决 `requestId = pendingRequestRef.current || (!env.isMiniProgram ? storage.getItem(AGREEMENT_CONSENT_REQUEST_KEY) : '')`；
     - 有 `requestId`：读 `storage.getItem(agreementConsentResultKey(requestId))`；存在则立刻 `storage.removeItem(该键)`，H5 同步删除 `AGREEMENT_CONSENT_REQUEST_KEY`（若值等于该 id），清 `pendingRequestRef.current = ''`，调用 `onChange(result === 'agree')` 并返回；不存在时若为 H5 则删除残留的 `AGREEMENT_CONSENT_REQUEST_KEY` 并返回（不误读旧全局键），weapp 直接返回；
     - 无 `requestId`（单页旧路径/旧测试）：读 `AGREEMENT_CONSENT_RESULT_KEY`，存在则 `removeItem` 并 `onChange(result === 'agree')`（保持既有「挂载即回填并清理全局键」测试语义）。
   - 挂载 `useEffect`、eventBus 监听、weapp `useDidShow` 三路均调用 `applyResult`（幂等：首次消费后后续无键 no-op）。隐藏实例只认自己的 `pendingRequestRef`/结果键，不会消费其他实例的结果。
   - 不改变勾选 UI/`toggle` 交互（已选中点击直接取消；未选中点击进同意流）。
3. `ContentPage.jsx::finishConsent`：
   - 读取 `request_id`：`const requestId = searchParams.get('request_id') || (!env.isMiniProgram ? storage.getItem(AGREEMENT_CONSENT_REQUEST_KEY) || '' : '')`；
   - 结果值 `const result = agree ? 'agree' : 'disagree'`；若 `requestId` 非空 → `storage.setItem(agreementConsentResultKey(requestId), result)`；否则写旧键 `storage.setItem(AGREEMENT_CONSENT_RESULT_KEY, result)`（兼容无 request_id 的直接打开）；
   - 继续 `eventBus.emit(AGREEMENT_CONSENT_EVENT)` 后按原逻辑 `Taro.navigateBack()` / `navigate(-1)`；15 秒倒计时与按钮文案/配色不变。
   - weapp `useSearchParams` 走既有 `src/stubs/react-router-dom.js`（读取当前页 router params），因此 `request_id` query 在 weapp 与 H5 均可见。

### D4 新增测试（vitest/jsdom `frontend-mobile/scripts/page-smoke/`）

- **`agreement-consent-stacked-3838.test.jsx`（R1，weapp 平台 mock = `platform/index.weapp`，`Taro` spies）**：
  - 用例 1（stacked 场景，真实 `render(` + `fireEvent` + `screen`/DOM）：同时挂载两个 `AgreementCheckbox`（隐藏实例 A 与顶层可见实例 B，各自 `onChange` spy）；点 B 勾选框 → `Taro.navigateTo` 收到含 `key=related_agreements`、`consent=1` 与 `request_id=<id>` 的 URL；用该 `request_id` 渲染真实 `ContentPage`（`MemoryRouter initialEntries=['/content?key=related_agreements&consent=1&request_id=<id>']`，`Taro.request` 打桩返回协议内容，`vi.useFakeTimers` 推进 15000ms 后点「同意」）→ `storage[agreement_consent_result:<id>]` 写入 `agree`、event 触发、`Taro.navigateBack` 调用；断言 B 的 `agreed` 变 true（勾选框 ✓ 可见）、A 的 `onChange` 未被调用且保持未选、结果键被消费删除、旧全局键未被写入；输出 `R1_TOP_AGREED=1`、`R1_HIDDEN_UNTOUCHED=1`、`R1_REQUEST_ID_ISOLATED=1`、`R1_RESULT_CONSUMED=1`。
  - 用例 2（单页 legacy 回归）：单实例挂载，预置 `agreement_consent_result='agree'` → 挂载即 `onChange(true)` 且旧键被删除（保持既有行为）；输出 `R1_LEGACY_SINGLE_MOUNT=1`。
  - 用例 3（负例红绿）：同一测试内并行挂载两个实例并预置旧全局键 `agreement_consent_result='agree'`（模拟修复前的全局一次性消费）→ 仅先执行的实例消费、另一实例保持未选（证明旧模型会丢失）；输出 `R1_LEGACY_TWO_INSTANCE_RED=1`。现代码 per-request 路径（用例 1）必须同时为 1。
- **`single-page-nav-3838.test.jsx`（R2，纯函数 + 组件 `render(` + `fireEvent` + `Taro` spies）**：
  - 用例 1：`decideSinglePageNav`：栈顶即目标 → `noop`；目标在栈内下方 → `back` 且 `delta` 正确；栈内无目标 → `navigate`；`{replace:true}` 无目标 → `redirect`；输出 `R2_DUP_TOP_NOOP=1`、`R2_DUP_BELOW_BACK=1`、`R2_OPEN_ABSENT_NAVIGATE=1`、`R2_REPLACE_ABSENT_REDIRECT=1`。
  - 用例 2：`openSinglePage` + 栈 `[pages-weapp/profile/index, pages-weapp/profile-complete/index]` 调 `openSinglePage('/pages-weapp/profile-complete/index')` → `Taro.navigateTo` 0 次（不新增重复实例）；空栈/无目标 → `Taro.navigateTo` 1 次；`{replace:true}` 且无目标 → `Taro.redirectTo` 1 次；输出 `R2_OPEN_SINGLE_PAGE_NO_DUP=1`。
  - 用例 3：`resolveLogin('profile')` 在 mock weapp platform 下返回无账号（0 contexts）且 `Taro.getCurrentPages()` 栈已含 `profile-complete` → 不调用 `Taro.navigateTo` 新增实例（复用/回退），输出 `R2_RESOLVE_LOGIN_REUSES_STACK=1`。
  - 用例 4：渲染真实 `Login`（mock platform=index.weapp，预置旧全局 consent `agree` 使按钮可用，`Taro.login`/`Taro.request` 打桩返回新用户 `is_new:true`，spy `Taro.redirectTo`）→ 连续 `fireEvent.click` 微信登录按钮两次 → 只发生 1 次 `/auth/wx-login` 请求、1 次 `redirectTo` 到 `profile-complete`；输出 `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1`。

### D5 证据 runner `scripts/verify-3838.sh`（新增）

- 结构沿用 `scripts/verify-3819.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3838`；末行 `verify_lib_finish 3838`；支持 `r1` / `r2` / `r3` / `r4` / `all`；重命令（vitest / eslint / npm build）经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测；`ensure_frontend_deps` 复用主树 `node_modules`；`verify_lib_dirty` 排除 `docs/evidence/3838` 与 `tmp`；产物只写 `docs/evidence/3838/R*.txt`；不跑全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready。
- `r1` → `docs/evidence/3838/R1-stacked-consent.txt`：vitest 运行 `scripts/page-smoke/agreement-consent-stacked-3838.test.jsx`，校验 `R1_TOP_AGREED=1` `R1_HIDDEN_UNTOUCHED=1` `R1_REQUEST_ID_ISOLATED=1` `R1_RESULT_CONSUMED=1` `R1_LEGACY_SINGLE_MOUNT=1` `R1_LEGACY_TWO_INSTANCE_RED=1` 并追加 `R1_VITEST_EXIT=0`。
- `r2` → `docs/evidence/3838/R2-single-page-nav.txt`：vitest 运行 `scripts/page-smoke/single-page-nav-3838.test.jsx`，校验 `R2_DUP_TOP_NOOP=1` `R2_DUP_BELOW_BACK=1` `R2_OPEN_ABSENT_NAVIGATE=1` `R2_REPLACE_ABSENT_REDIRECT=1` `R2_OPEN_SINGLE_PAGE_NO_DUP=1` `R2_RESOLVE_LOGIN_REUSES_STACK=1` `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1` 并追加 `R2_VITEST_EXIT=0`。
- `r3` → `docs/evidence/3838/R3-lint-regression-build-h5.txt`：Node 22 ESLint `--no-ignore -f json` 扫 5 个改动源文件（`src/services/api.js`、`src/pages-weapp/login/Login.jsx`、`src/pages-weapp/account-select/AccountSelect.jsx`、`src/components/AgreementCheckbox.jsx`、`src/pages/ContentPage.jsx`，`no-undef=0`）+ 定向 vitest 6 个既有回归文件（`login-password-3565.test.jsx`、`login-password-3601.test.jsx`、`register-address-3313.test.jsx`、`second-doc-type-3562.test.jsx`、`resolve-login-3487.test.jsx`、`account-select-3565.test.jsx`）+ 删除 `dist-h5` 后 fresh `npm run build:h5`。
- `r4` → `docs/evidence/3838/R4-build-weapp-probe.txt`：删除 `dist-weapp` 后 fresh `npm run build:weapp` + 产物探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\\b' frontend-mobile/dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l`，且 `dist-weapp/app.json` 存在，否则探针计数置 999）。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3838.sh all` 生成 R1–R4 产物并写 `docs/evidence/3838/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`）与 `docs/evidence/3838/pre-ready-3838.json`。

## 被翻转的既有断言（语义变更强制清单）

本单无既有断言翻转：既有注册/登录测试预置 `localStorage.agreement_consent_result='agree'` 的「挂载回填并清理全局键」语义保留（无 request_id 时仍走旧键）；`resolveLogin` 多上下文进入 `account-select` 的 `navigation.navigateTo` 行为不变；`AccountSelect`/`Login` 的既有跳转目标不变。

| 文件:行 | 期望（保持） | 理由 |
|---|---|---|
| `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx:54,72` | 预置 `agreement_consent_result='agree'`，登录页挂载后键被删除、按钮可用 | D3 保留无 request_id 时旧全局键回填；R3 回归 |
| `frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx:55,73` | 同上 | 同上；R3 回归 |
| `frontend-mobile/scripts/page-smoke/register-address-3313.test.jsx:70` | 预置全局键后注册提交可用 | 同上；R3 回归 |
| `frontend-mobile/scripts/page-smoke/second-doc-type-3562.test.jsx:115` | 预置全局键后补全页可提交 | 同上；R3 回归 |
| `frontend-mobile/scripts/page-smoke/resolve-login-3487.test.jsx:179` | 多上下文仍 `navigateTo('/pages-weapp/account-select/index')` 一次 | D1 不改 account-select 分支；R3 回归 |
| `frontend-mobile/scripts/page-smoke/account-select-3565.test.jsx` | 账号选择页 pending/当前上下文交互不变 | D2 仅替换 `goRegister` 跳转执行器；R3 回归 |

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 小程序多个注册页堆叠时，从协议同意页返回后 checkbox 仍不勾选、注册按钮禁用 | 页面栈有 ≥2 个 `pages-weapp/profile-complete/index`；点击勾选框进同意页→等待 15s→点同意→返回 | `AgreementCheckbox.applyResult` 读完全局 `agreement_consent_result` 后立即 `removeItem`；多个实例监听同一 `eventBus` 事件，先执行者消费掉结果，顶层可见页读到空；返回后 `useDidShow` 再读已为空 | 既有测试只单实例渲染/预置全局键；无「多实例同时挂载 + 单次同意结果」用例 | 任何复用 `AgreementCheckbox` 的页面（`pages-weapp/login`、`pages-weapp/profile-complete`、H5 `Register`）；当前仅 weapp 存在多页面栈实例 | `AgreementCheckbox` + `ContentPage` 改为 request_id 隔离结果键，实例只消费自己的结果 | R1 用例 1 修复前：A 先消费/ B 仍 false；修复后 B `agreed=true`、A 未变、结果键仅 B 消费删除；用例 3 旧全局键双实例复现丢失 | 新增 stacked 渲染回归断言 request_id 隔离 + 隐藏实例未被消费；保留旧键单页兼容测试 |
| 同意/不同意结果在页面栈内丢失/误消费 | 多个注册页实例同时挂载；顶层打开同意页后返回 | 结果只存全局单键、无发起实例标识；eventBus 广播人人可读 | 无多实例监听消费顺序断言 | `AGREEMENT_CONSENT_RESULT_KEY` 的读写点（组件/ContentPage）；`useDidShow` 回填路径 | 跳转 URL 携带唯一 `request_id`（weapp）/ storage pending id（H5），结果写 `agreement_consent_result:<request_id>`，只有匹配实例删除并应用 | R1 断言 `R1_REQUEST_ID_ISOLATED=1`、`R1_HIDDEN_UNTOUCHED=1`、`R1_RESULT_CONSUMED=1` | 契约化结果键前缀 + 旧全局键仅作无 request_id 兼容 |
| 单页注册/登录正常流程回归（旧键预置/挂载回填失效） | H5/weapp 单页走协议同意或既有测试预置 `agreement_consent_result='agree'` | 若直接删除旧键分支或改写 `openConsent` 回调签名会导致 Register/既有冒烟失败 | 既有 6 个注册/登录冒烟用例只在 R3 回归，默认可能被忽略 | `Register.jsx`、`Login.jsx`、`ProfileComplete.jsx` 的 `AgreementCheckbox` 接入；H5 `onOpenConsent` 回调 | D3 保留旧全局键 mount/useDidShow 回填与 `onOpenConsent()` 无参回调；新路径仅在生成 request_id 时生效 | R1 用例 2 `R1_LEGACY_SINGLE_MOUNT=1`；R3 6 个既有回归测试全绿 | 语义兼容清单 + R3 回归列为硬证据行 |
| 多次点击/重复进入注册入口堆积多个 `profile-complete` 页面 | 并发/重复点击登录或解析登录路由；`navigation.navigateTo` 无条件入栈 | `resolveLogin` 用 `navigation.navigateTo` 无栈检查；`navigation.navigateTo` 只是裸 `Taro.navigateTo` | 无页面栈含目标路由时的导航断言；无重复调用 `resolveLogin` 用例 | `api.js` 三处 `profile-complete` 入口；`Login` 新用户跳转；`AccountSelect` 注册跳转 | `services/api.js` 新增 `decideSinglePageNav`/`openSinglePage`：栈顶目标 no-op、栈内存在 navigateBack、无目标按 replace 选 redirectTo/navigateTo；三个入口接线 | R2 用例 1/2/3：旧实现无条件 navigateTo 会新增栈项；修复后栈已含目标时 `Taro.navigateTo` 0 次、无目标才导航 | 纯决策单测覆盖 top/below/absent/replace + 集成 `openSinglePage`/`resolveLogin` 断言 |
| 快速双击登录/注册按钮并发发起多次登录与跳转 | 用户在 `Login` 微信一键登录/账密登录按钮连续点击两次 | 提交 handler 无同步 in-flight 守卫；异步 wx.login/请求期间第二次点击再次发起并可能重复跳转 | 无连续 `fireEvent.click` 用例 | `Login.jsx` 两个登录按钮（`Profile.jsx` 的 `loginBusy` 已有守卫） | `Login.jsx` 同步 ref/布尔守卫 + `finally` 复位；在途点击直接 return | R2 用例 4：修复前两次点击发出 ≥2 次 `/auth/wx-login`；修复后恰 1 次请求/1 次跳转 | 按钮级双击回归 token `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1` |
| 匿名用户重复从「注册为顾客」/新用户登录进入注册页产生过期栈 | `AccountSelect.goRegister` 或 `Login` 新用户分支 `Taro.redirectTo` 到 `profile-complete`，而栈内已存在旧注册页 | `redirectTo` 只替换当前页，不识别栈内已有同路由实例 → 残留旧实例或形成重复可用性/返回语义混乱 | 无栈内已有目标时的 replace 路径断言 | `Login.jsx` 新用户分支、`AccountSelect.jsx::goRegister`、`ProfileComplete.goLogin`（反向 login，单实例） | 统一经 `openSinglePage(url, { replace: true })`：目标在栈内则 `navigateBack` 回既有实例，否则 `redirectTo` 替换当前页 | R2 用例 1/2/3 验证 `redirect`/`back` 决策与 `Taro.redirectTo` 调用；回归 `account-select-3565`/`login-password-*` | 共享决策函数单点规则，新增入口复用 `openSinglePage` |
| H5 同意流因 SPA 路由卸载/重挂丢失 pending 请求关联 | H5 `Register` 点勾选框 → `navigate('/content?...')` 卸载 Register → 同意 → 返回重挂 | 仅用组件 ref 保存 request_id 会在 H5 卸载后丢失；只用全局键又会重现一次消费问题 | 既有 H5 测试只预置全局键，未覆盖 H5 返回重挂路径 | `Register.jsx` 的 `onOpenConsent` 回调；`AgreementCheckbox` H5 mount/useEffect；`ContentPage` H5 navigate(-1) | H5 将 `request_id` 持久化到 `agreement_consent_request` storage；`ContentPage` 在无 query 时回落读取；返回重挂后 `AgreementCheckbox` 按该 request_id 消费结果并清理 | R3 回归 `register-address-3313`/`second-doc-type-3562`/`login-password-*` 保持通过；R1 保留 legacy 单页回填；实现按 D3 写明 H5 storage fallback | D3 同时覆盖 weapp ref 路径与 H5 storage 路径，旧键兼容明确 |
| 改动引入 weapp 不可渲染原生 HTML/破坏双端构建 | 修改组件时误增原生标签或引入仅 H5 API | `AgreementCheckbox`/`ContentPage` 若使用原生 HTML 或 H5-only API，weapp 静默失效或构建失败 | 无构建产物探针与 ESLint 结果就宣告通过 | `AgreementCheckbox`（weapp/H5 共享）、`ContentPage`、`Login`/`AccountSelect`（weapp 页）、`api.js`（共享 service） | 只改 JS 逻辑与平台已封装 API（`Taro`/`platform`/现有 Taro 组件）；不新增原生 HTML 标签或 weapp 禁区类 | R3 ESLint `R3_ESLINT_EXIT=0`/`R3_ESLINT_UNDEF=0` + fresh H5 build；R4 fresh weapp build + `R4_WXML_NATIVE_TAGS=0` | 双端构建 + wxml 探针 + ESLint 作为硬证据行 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 多注册页 stacked 协议同意：顶层实例打开同意页（URL 带 request_id）→ ContentPage 倒计时后同意 → 顶层 checkbox 选中、隐藏实例不被消费/不误选、结果键消费、旧全局键单页兼容与双实例负例 | `frontend-mobile/src/components/AgreementCheckbox.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/scripts/page-smoke/agreement-consent-stacked-3838.test.jsx` | `bash scripts/verify-3838.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`/DOM；weapp 平台 mock `platform/index.weapp`；真实 `ContentPage` 同意流） | fix commit 后干净工作树；两个 `AgreementCheckbox` 同时挂载；`/content?key=related_agreements&consent=1&request_id=<id>` 点击同意（推进 15000ms）；另测单实例旧全局键挂载、双实例旧全局键负例 | weapp 平台 mock（jsdom 渲染真实组件；真实 weapp 产物由 R4 探针覆盖） | 顶层 B `agreed` 变 true（勾选框 ✓）；隐藏 A `onChange` 未被调用且保持未选；`storage[agreement_consent_result:<id>]` 被写入并随后删除；旧全局键未写入；`R1_TOP_AGREED=1` `R1_HIDDEN_UNTOUCHED=1` `R1_REQUEST_ID_ISOLATED=1` `R1_RESULT_CONSUMED=1` `R1_LEGACY_SINGLE_MOUNT=1` `R1_LEGACY_TWO_INSTANCE_RED=1` `R1_VITEST_EXIT=0` | `bash scripts/verify-3838.sh r1` → `docs/evidence/3838/R1-stacked-consent.txt` |
| R2 重复注册入口/页面栈单实例守卫：纯决策 top/below/absent/replace、`openSinglePage` 栈内已有不新增、`resolveLogin` 复用既有栈、`Login` 快速双击仅一次请求与跳转 | `frontend-mobile/src/services/api.js`、`frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/scripts/page-smoke/single-page-nav-3838.test.jsx` | `bash scripts/verify-3838.sh r2`（vitest jsdom：纯函数断言 + `Taro` spies + 真实 `render(` + `fireEvent` 双击 `Login` 微信登录按钮） | fix commit 后干净工作树；栈 `[profile, profile-complete]` / `[profile]`；`resolveLogin('profile')` 0 contexts；微信登录 `is_new=true` 双击 | weapp 平台 mock（jsdom 渲染组件 + 纯函数；真实 weapp 构建由 R4 覆盖） | `R2_DUP_TOP_NOOP=1` `R2_DUP_BELOW_BACK=1` `R2_OPEN_ABSENT_NAVIGATE=1` `R2_REPLACE_ABSENT_REDIRECT=1` `R2_OPEN_SINGLE_PAGE_NO_DUP=1` `R2_RESOLVE_LOGIN_REUSES_STACK=1` `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1` `R2_VITEST_EXIT=0` | `bash scripts/verify-3838.sh r2` → `docs/evidence/3838/R2-single-page-nav.txt` |
| R3 改动源文件 ESLint（no-undef=0）+ 6 个既有注册/登录/账号选择回归 + fresh H5 构建 | `frontend-mobile/src/services/api.js`、`frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-mobile/src/components/AgreementCheckbox.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`scripts/verify-3838.sh` | `bash scripts/verify-3838.sh r3`（Node 22 ESLint 5 文件 + 定向 vitest 6 文件 + 删除 `dist-h5` 后 fresh `npm run build:h5`） | fix commit 后干净工作树；依赖可用 | 移动端 H5（JS 构建与 jsdom 回归；UI 行为由 R1/R2 render 承担） | `R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0` | `bash scripts/verify-3838.sh r3` → `docs/evidence/3838/R3-lint-regression-build-h5.txt` |
| R4 fresh weapp 构建 + 产物 wxml 原生 HTML 交互/媒体标签探针 | `frontend-mobile/src/components/AgreementCheckbox.jsx`、`frontend-mobile/src/pages/ContentPage.jsx`、`frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`scripts/verify-3838.sh` | `bash scripts/verify-3838.sh r4`（删除 `dist-weapp` 后 fresh `npm run build:weapp` + `dist-weapp/**/*.wxml` 探针） | fix commit 后干净工作树；构建成功且 `dist-weapp/app.json` 存在 | weapp（Taro 构建产物） | `R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0` | `bash scripts/verify-3838.sh r4` → `docs/evidence/3838/R4-build-weapp-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + `@testing-library/react`：真实 `render(` / `fireEvent` / `screen` / DOM；真实 `ContentPage` 同意流 + 两个 `AgreementCheckbox` 实例 + weapp 平台 mock |
| R2 | render | vitest + `@testing-library/react`：真实 `render(` / `fireEvent` 双击 `Login` + `Taro` spies + 纯决策函数断言 |
| R3 | static | Node 22 ESLint（no-undef=0）+ 6 文件定向 vitest 回归 + fresh `build:h5` 退出码（UI 行为由 R1/R2 render 承担，无新增 UI 静态声称） |
| R4 | static | fresh `build:weapp` 退出码 + `dist-weapp/**/*.wxml` 原生标签探针（weapp 可达性/构建证据） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom React 渲染两个 `AgreementCheckbox`（同挂载）与真实 `ContentPage`（`MemoryRouter initialEntries=['/content?key=related_agreements&consent=1&request_id=<id>']`）；`Taro.request` 返回协议内容；`vi.useFakeTimers` 推进 15000ms；点击「同意」；另测单实例预置 `localStorage.agreement_consent_result='agree'`；双实例预置旧键负例 | `bash scripts/verify-3838.sh r1`（`agreement-consent-stacked-3838.test.jsx`） | `docs/evidence/3838/R1-stacked-consent.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_TOP_AGREED=1` `R1_HIDDEN_UNTOUCHED=1` `R1_REQUEST_ID_ISOLATED=1` `R1_RESULT_CONSUMED=1` `R1_LEGACY_SINGLE_MOUNT=1` `R1_LEGACY_TWO_INSTANCE_RED=1` `R1_VITEST_EXIT=0`；用户面语义：顶层可见注册页勾选框显示 ✓ 可继续注册；隐藏旧页不被误选 | 顶层结果被隐藏实例先消费 → `R1_TOP_AGREED=0`/`R1_HIDDEN_UNTOUCHED=0`；request_id 未隔离（两实例共用全局键且被删除）→ `R1_REQUEST_ID_ISOLATED=0`/`R1_RESULT_CONSUMED=0`；单页旧键不回填 → `R1_LEGACY_SINGLE_MOUNT=0`；旧全局键双实例不再丢失（未复现缺陷）→ `R1_LEGACY_TWO_INSTANCE_RED=0`；vitest 失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | `decideSinglePageNav` 输入：stack `['pages-weapp/profile/index','pages-weapp/profile-complete/index']` + target `'/pages-weapp/profile-complete/index'`、stack 含目标下方、空栈、`{replace:true}`；`openSinglePage` 栈已含目标；`resolveLogin('profile')` 0 contexts + 栈已含 PC；`Login` 渲染 + 快速点击微信登录按钮两次 + `Taro.login`/`Taro.request` 返回 `is_new:true` | `bash scripts/verify-3838.sh r2`（`single-page-nav-3838.test.jsx`） | `docs/evidence/3838/R2-single-page-nav.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_DUP_TOP_NOOP=1` `R2_DUP_BELOW_BACK=1` `R2_OPEN_ABSENT_NAVIGATE=1` `R2_REPLACE_ABSENT_REDIRECT=1` `R2_OPEN_SINGLE_PAGE_NO_DUP=1` `R2_RESOLVE_LOGIN_REUSES_STACK=1` `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1` `R2_VITEST_EXIT=0`；用户面语义：重复进入不新增不可用重复注册页，双击登录只发一次请求/一次跳转 | 栈顶目标仍 `navigateTo` → `R2_DUP_TOP_NOOP=0`；栈内目标未 navigateBack/未计算 delta → `R2_DUP_BELOW_BACK=0`；无目标未 navigate/redirect → `R2_OPEN_ABSENT_NAVIGATE=0`/`R2_REPLACE_ABSENT_REDIRECT=0`；`openSinglePage` 仍 push 重复实例 → `R2_OPEN_SINGLE_PAGE_NO_DUP=0`；`resolveLogin` 仍无条件 navigateTo → `R2_RESOLVE_LOGIN_REUSES_STACK=0`；双击发出 ≥2 次请求/跳转 → `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=0`；vitest 失败 → `R2_VITEST_EXIT` 非 0 |
| R3 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；5 个改动源文件；6 个既有回归测试文件；清空 `dist-h5` 后 fresh `npm run build:h5` | `bash scripts/verify-3838.sh r3`（ESLint + 定向 vitest 6 文件 + fresh build:h5） | `docs/evidence/3838/R3-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0` | ESLint 非 0 或 `no-undef>0`；任一既有回归失败或回归文件数非 6；H5 构建失败或复用旧 dist；出现全量 `npm run smoke`/全量 Go 测试痕迹 → 对应 token 非期望值 |
| R4 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；清空 `dist-weapp` 后 fresh `npm run build:weapp`；`dist-weapp/app.json` 存在；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`） | `bash scripts/verify-3838.sh r4`（fresh build:weapp + 原生标签探针） | `docs/evidence/3838/R4-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0` | weapp 构建失败或复用旧 dist / 缺 app.json → `R4_BUILD_WEAPP_EXIT` 非 0 或探针计数非 0；wxml 命中 `<div|span|img|button|input|textarea|p|select|a>`（排除 base.wxml）→ `R4_WXML_NATIVE_TAGS` 非 0 |

### Assertions

- **R1**：`R1_TOP_AGREED=1`、`R1_HIDDEN_UNTOUCHED=1`、`R1_REQUEST_ID_ISOLATED=1`、`R1_RESULT_CONSUMED=1`、`R1_LEGACY_SINGLE_MOUNT=1`、`R1_LEGACY_TWO_INSTANCE_RED=1`、`R1_VITEST_EXIT=0`。用户面语义：多个注册页堆叠时，从协议同意页点「同意」返回后当前可见注册页的「我已阅读并同意」必定变为选中（✓ 可见）且不再被隐藏实例抢占；单页旧路径不回归。
- **R2**：`R2_DUP_TOP_NOOP=1`、`R2_DUP_BELOW_BACK=1`、`R2_OPEN_ABSENT_NAVIGATE=1`、`R2_REPLACE_ABSENT_REDIRECT=1`、`R2_OPEN_SINGLE_PAGE_NO_DUP=1`、`R2_RESOLVE_LOGIN_REUSES_STACK=1`、`R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1`、`R2_VITEST_EXIT=0`。语义：重复/并发注册入口不会新增重复 `profile-complete` 页面实例；已有实例则回退复用；登录按钮双击只发一次请求/一次跳转。
- **R3**：`R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、`R3_REGRESSION_TESTS=6`、`R3_REGRESSION_EXIT=0`、`R3_BUILD_H5_EXIT=0`。语义：5 个改动源文件无 `no-undef`；既有注册/登录/账号选择回归全绿；fresh H5 构建成功。
- **R4**：`R4_BUILD_WEAPP_EXIT=0`、`R4_WXML_NATIVE_TAGS=0`。语义：weapp fresh 构建成功且产物 wxml 无原生 HTML 交互/媒体标签（`base.wxml` 除外）。
- **provenance**：4 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3838` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R1/R2 的真实 `render(`/`fireEvent` 渲染证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3838/R1-stacked-consent.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3838/R2-single-page-nav.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3838/R3-lint-regression-build-h5.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3838/R4-build-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3838/pre-ready-3838.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3838.sh r1` | `docs/evidence/3838/R1-stacked-consent.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_TOP_AGREED=1` `R1_HIDDEN_UNTOUCHED=1` `R1_REQUEST_ID_ISOLATED=1` `R1_RESULT_CONSUMED=1` `R1_LEGACY_SINGLE_MOUNT=1` `R1_LEGACY_TWO_INSTANCE_RED=1` `R1_VITEST_EXIT=0` | 7 个 token 取断言列值 | 顶层结果被隐藏实例消费/隐藏被误选 → `R1_TOP_AGREED` 或 `R1_HIDDEN_UNTOUCHED` 归零；request_id 未隔离或结果键未消费 → `R1_REQUEST_ID_ISOLATED` 或 `R1_RESULT_CONSUMED` 归零；单页旧键不回填 → `R1_LEGACY_SINGLE_MOUNT` 归零；旧全局键双实例不再丢失 → `R1_LEGACY_TWO_INSTANCE_RED` 归零；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3838.sh r2` | `docs/evidence/3838/R2-single-page-nav.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_DUP_TOP_NOOP=1` `R2_DUP_BELOW_BACK=1` `R2_OPEN_ABSENT_NAVIGATE=1` `R2_REPLACE_ABSENT_REDIRECT=1` `R2_OPEN_SINGLE_PAGE_NO_DUP=1` `R2_RESOLVE_LOGIN_REUSES_STACK=1` `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1` `R2_VITEST_EXIT=0` | 8 个 token 取断言列值 | 栈顶/栈内目标未去重 → `R2_DUP_TOP_NOOP` 或 `R2_DUP_BELOW_BACK` 归零；无目标未 navigate/redirect → 对应 token 归零；openSinglePage 仍重复 push → `R2_OPEN_SINGLE_PAGE_NO_DUP` 归零；resolveLogin 无条件 push → `R2_RESOLVE_LOGIN_REUSES_STACK` 归零；登录双击多次请求/跳转 → `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST` 归零；vitest 失败 → `R2_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3838.sh r3` | `docs/evidence/3838/R3-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0` | 5 个 token 取断言列值 | ESLint 非 0 或 `no-undef` 非 0；回归失败或回归文件数非 6；fresh H5 构建失败；跑全量 smoke/全量 Go 测试 → 对应 token 非期望值 | dev |
| R4 | `bash scripts/verify-3838.sh r4` | `docs/evidence/3838/R4-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0` | 2 个 token 取断言列值 | weapp 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 交互/媒体标签（排除 base.wxml）→ 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3838 正文：Owner 人工验收 #3119 期间，weapp 多个 `pages-weapp/profile-complete/index` 页面堆叠后，从 `/pages-weapp/content/index?key=related_agreements&consent=1` 等待 15 秒点同意并返回，checkbox 仍未选中、注册按钮保持禁用；根因方向：注册入口未防重复导航/重复页面实例 + `AgreementCheckbox` 全局单例 storage + eventBus 一次性消费（先执行的实例消费、其他实例含可见页读空、返回后 `useDidShow` 再读为空）；期望：重复进入不产生不可用重复注册页栈（或旧页自动关闭）、返回后当前可见注册页 checkbox 必定选中可继续注册、单页正常流程不回归、补 H5/weapp 用例。
  2. 实现真值（baseline `origin/develop` @ `177b0ae82`）：`frontend-mobile/src/components/AgreementCheckbox.jsx:1-81`；`frontend-mobile/src/pages/ContentPage.jsx:1-170`；`frontend-mobile/src/services/api.js:188-310`（`resolveLogin` 三处 `profile-complete` navigateTo）；`frontend-mobile/src/pages-weapp/login/Login.jsx:1-236`；`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx:385-395`；`frontend-mobile/src/platform/index.weapp.js:230-275`（navigation/eventBus）与 `frontend-mobile/src/platform/browser.js:190-215`。
  3. 核心文档/红线：`docs/spec/ui/ui.md:2275-2284`（协议勾选显性阅读同意流：点同意返回来源页选中、点不同意保持未选中）；`docs/cases/account-select.md:365-371`；`docs/topics/wechat/wechat-login.md:466-471`；`docs/cases/h5-weapp-differences.md:45`（A19 两端同意语义等价、无新增差异）；`AGENTS.md` 前端流程可达性红线（weapp 可达控件用 Taro 组件，禁止原生 HTML 交互/媒体标签）。
  4. 测试基线：`frontend-mobile/vitest.config.js`（`scripts/page-smoke/**/*.test.jsx`、alias `@tarojs/components`→`taro-shim.js`、`@tarojs/taro`→`taro-stub.js`）；`frontend-mobile/scripts/page-smoke/setup.js`；weapp 平台 mock 既有模式（如 `face-verify-exit-click-3573.test.jsx`/`cart-didshow-rented-3109.test.jsx` 取 `platform/index.weapp`）；相关既有测试 `login-password-3565.test.jsx`、`login-password-3601.test.jsx`、`register-address-3313.test.jsx`、`second-doc-type-3562.test.jsx`、`resolve-login-3487.test.jsx`、`account-select-3565.test.jsx`。
- **差异核对（只读）**：F1–F6 为现状与期望差异；差异仅落在 5 个前端实现文件 + 2 个新增 page-smoke 测试 + 证据 runner/产物；不改后端、API、数据库、路由注册、平台层或核心文档。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/边界拒绝规则**
  - `request_id` 缺失（旧链接/直接打开同意页）：`ContentPage` 回写旧全局键；`AgreementCheckbox` 保留旧键挂载回填并清理，单页流程不回归。
  - 多个实例同时挂载：每个实例只消费自身 `pendingRequestRef` / H5 pending storage 对应的 `agreement_consent_result:<id>` 键；不匹配时 no-op，不删除其他实例结果键、不读旧全局键（H5 残留 pending 清理除外）。
  - 页面栈读取不可用（`Taro.getCurrentPages` 非函数/空数组）：`openSinglePage` 退化为按 `replace` 选择 `redirectTo`/`navigateTo`，不得抛错或静默不跳转。
  - 连续点击登录按钮：在途守卫必须同步置位、`finally` 复位，失败路径不得永久锁死按钮。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `node` / `npm` / `vitest` / `eslint` / 构建 / 全量 pre-ready，未创建 worktree。
  2. vitest jsdom 不渲染真实 Taro 小程序运行时；weapp 路径以既有模式 `vi.mock('../../src/platform', ... index.weapp)` + `Taro` spies 校验组件行为/导航调用，并以 R4 fresh `build:weapp` + wxml 探针补足产物层证据（无原生 HTML 交互/媒体标签）。真实真机页面栈手势/视觉归 acceptance 人工确认（D6），不阻塞代码验收。
  3. Node 22 由 runner 探测（`nvm v22.*` 或 PATH node v22）；`frontend-mobile/node_modules` 在 worktree 缺省时复用主树（`ensure_frontend_deps`）；重命令经 `heavy-run.sh --scope host` 单条持锁。
  4. R1/R2 使用真实 `render(`/`fireEvent`/`screen`/DOM；R3/R4 的构建/lint 证据不替代 R1/R2 渲染证据。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 单实例导航 helper 与接线范围 | Architect | 在 `services/api.js` 新增 `decideSinglePageNav`/`openSinglePage`（栈顶 no-op、栈内 back、无目标 navigate/redirect）；`resolveLogin` 三处 `profile-complete` 与 `Login`/`AccountSelect` 注册入口改走 helper；不改 `platform/*`、不改 `account-select` 分支、不改 `Profile.jsx` | 已锁定；若实现需改平台层或新增文件 → 走 `plan_gap` 回 Architect |
| D2 同意结果隔离协议 | Architect | 勾选时生成唯一 `request_id`；weapp 走 URL query，H5 走 `storage['agreement_consent_request']`；`ContentPage` 写 `agreement_consent_result:<request_id>`（无 request_id 才写旧全局键）；`AgreementCheckbox` 只消费匹配自己的结果键并删除，旧全局键保留单页挂载回填兼容 | 已锁定，R1 断言 |
| D3 旧键/旧回调兼容边界 | Architect | 保留 `AGREEMENT_CONSENT_RESULT_KEY` / `AGREEMENT_CONSENT_EVENT` 导出与无 request_id 的旧全局键 mount/useDidShow 回填；`onOpenConsent()` 回调无参签名不变（不改 `Register.jsx`）；既有 6 个回归测试零改动 | 已锁定，R3 回归 |
| D4 重复点击与入口防重 | Architect | `Login.jsx` 微信/账密提交同步 in-flight 守卫 + `finally` 复位；`Login` 新用户与 `AccountSelect.goRegister` 使用 `openSinglePage(..., { replace: true })` | 已锁定，R2 断言 |
| D5 测试与证据边界 | Architect | 新增 2 个 page-smoke 测试文件 + `scripts/verify-3838.sh`（R1–R4）；R3 ESLint 5 文件 + 6 个既有回归 + fresh build:h5；R4 fresh build:weapp + wxml 探针；不跑全量 smoke / 全量 Go / 全量 pre-ready | 已锁定，R1–R4 合同行 |
| D6 真机页面栈/视觉人工项 | Architect | jsdom/构建探针证明组件行为、导航决策与产物可达性；真实微信小程序真机多页面栈手势/复选框视觉在 acceptance 阶段人工确认（非代码未完成项） | 记录于 Out of Scope，不阻塞代码验收 |
| D7 核心文档与跨端差异 | Architect | 不改 `docs/spec/ui/ui.md`、`docs/cases/account-select.md`、`docs/cases/h5-weapp-differences.md`、`docs/topics/wechat/wechat-login.md`、`README.md`、`AGENTS.md`（既有口径与本修复一致，无 Core Update、无新跨端差异） | 已锁定，Out of Scope 登记 |
| D8 selector 告警与标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG weapp/frontend/code:mobile` 为流程/领域标签；selector 返回 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`api-path-check.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D9 静态证据行豁免 | Architect | R3/R4 为 `evidence_type: static` 的 ESLint/既有定向回归/fresh H5-weapp 构建与 wxml 原生标签探针，不声称 UI 交互行为（UI 行为由 R1/R2 真实 render 承担）；给予 Owner 豁免（UI static exemption） | 已锁定 |

## Out of Scope

- 不改 `frontend-mobile/src/platform/browser.js`、`frontend-mobile/src/platform/index.weapp.js`（navigation/eventBus/storage 签名保持）；不改 `frontend-mobile/src/pages/Register.jsx`、`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx`、`Profile.jsx`（`loginBusy` 已存在；PC 页内无新增注册入口）。
- 不重构 `AgreementCheckbox` 勾选 UI/文案/15 秒倒计时/同意流配色；不改 `ContentPage` 内容加载、富文本渲染或协议文案。
- 不修改后端、API、数据库模型/migration、权限、路由注册；不改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/cases/h5-weapp-differences.md`、`docs/cases/account-select.md`、`docs/topics/wechat/wechat-login.md`、`README.md`、`AGENTS.md` 等核心文档（无冲突口径、无 Core Update）。
- 不新增用户可见中文文案/locale 分支；不新增 weapp 禁区样式类（`space-y-*`、变体/透明度/任意值类等）或原生 HTML 交互/媒体标签。
- 不在 `/work` 执行真机截图/人工视觉回执；真实微信小程序真机多页面栈手势与复选框观感归 acceptance 阶段人工确认（D6）。
- 不运行全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready；全量 gate 由批次/父级 gate 承担。

### Workload

- Size: M
- Basis: 4 个产品源文件改动 + 1 个共享 service 改动（`AgreementCheckbox.jsx` 重写同意结果隔离、`ContentPage.jsx` 写 per-request 结果、`services/api.js` 单实例导航 helper + resolveLogin 接线、`Login.jsx` in-flight 守卫 + 替换跳转、`AccountSelect.jsx` 替换跳转）+ 2 个新增 page-smoke 渲染测试文件 + 1 个证据 runner（4 行合同/R1–R4 产物）+ 7 个证据/计划元数据文件；无后端/migration/新端点/外部依赖；重命令仅定向 vitest、ESLint、fresh H5/weapp build。
- Confidence: high（根因已只读定位到 2 个缺陷层；既有 weapp 平台 mock、Taro stub 与 verify runner 模板均有先例）。

### Files（变更文件清单）

实现：

- `frontend-mobile/src/components/AgreementCheckbox.jsx`
- `frontend-mobile/src/pages/ContentPage.jsx`
- `frontend-mobile/src/services/api.js`
- `frontend-mobile/src/pages-weapp/login/Login.jsx`
- `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`

测试：

- `frontend-mobile/scripts/page-smoke/agreement-consent-stacked-3838.test.jsx`
- `frontend-mobile/scripts/page-smoke/single-page-nav-3838.test.jsx`
- `scripts/verify-3838.sh`

证据产物：

- `docs/evidence/3838/plan.md`
- `docs/evidence/3838/R1-stacked-consent.txt`
- `docs/evidence/3838/R2-single-page-nav.txt`
- `docs/evidence/3838/R3-lint-regression-build-h5.txt`
- `docs/evidence/3838/R4-build-weapp-probe.txt`
- `docs/evidence/3838/evidence.json`
- `docs/evidence/3838/pre-ready-3838.json`

*Model: DeepSeek V4.1 Flash 1214*

