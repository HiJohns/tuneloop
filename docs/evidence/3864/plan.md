## Accepted Plan (Rev 1)

Issue: #3864 — [Design][Auth] 登录页不应强制勾选协议并等待 15 秒：显性阅读同意流仅用于首次注册/补全
Checks-Index: v1
Tags: enhancement, status:todo, size:M, design, frontend, tests, docs

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,design,frontend,ui,tests,docs" --files "frontend-mobile/src/pages-weapp/login/Login.jsx,frontend-mobile/scripts/page-smoke/login-agreement-3864.test.jsx,frontend-mobile/scripts/page-smoke/agreement-consent-retained-3864.test.jsx,docs/cases/account-select.md,docs/spec/ui/ui.md,docs/cases/h5-weapp-differences.md,docs/topics/wechat/wechat-login.md" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/frontend-ui-interaction-check.md` / `prompts/checks/i18n-scan.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG design`、`WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG tests`、`WARN:CHECK_UNKNOWN_TAG docs`（领域/流程标签，不是 checks 模块名；登记于 Decision Lock D5，不静默忽略）。
> * `WARN:CHECK_CAP dropped=presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,frontend-diag.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`：无 section/export/label/locale 体系变更（presentation-contract）；无 RichContent 变更（rich-content-check）；无 API/数据契约变更（api-path-check/contract-check/fn-contract-check）；UI 交互由 R1/R2 真实 `render(` + `fireEvent` + `screen` + DOM 断言与 `ContentPage` 渲染承担（frontend-ui-interaction-check 已选并执行路由可达性核对：登录页删除的是既有控件，不新增路由，`/pages-weapp/login/index` 仍在 `app.config.ts` 注册，登录后跳转 `profile-complete`/`home`/`profile` 路径不变）；i18n-scan 已选：本单仅删除登录页文案与勾选控件，**不新增任何用户可见字符串/locale key**，既有 `AgreementCheckbox` 文案保留在注册/补全页。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `contract-tokens.sh --lint-plan` / `plan-lint.sh`），未运行 `node` / `npm` / `vitest` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（#3838/#3834/#3824/#3819 等；无与 #3864 冲突的既有结论；#3838 的 request_id 隔离改动保留不动）。
> * `[Core Update Required]`：无（`AGENTS.md` API/DB 核心文档不涉及登录页协议强制流；`docs/cases/*`、`docs/spec/ui/ui.md`、`docs/topics/wechat/wechat-login.md` 属设计/用例文档，本单期望明确要求同步更新，见 R5）。

## 0. 现状核对（只读，baseline `origin/develop`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | weapp 登录页对微信一键登录与用户名密码登录均先校验 `agreed`（默认 `false`），未勾选时 toast「请阅读并同意《相关协议》」并 return；页面渲染 `AgreementCheckbox` | `frontend-mobile/src/pages-weapp/login/Login.jsx:8,156-181,234` | 登录页被强制协议同意阻断（每次登录都要点勾选 → 进 15 秒同意流） |
| F2 | `AgreementCheckbox` 未选中点击 → `?key=related_agreements&consent=1`；`ContentPage` 在该模式下 15 秒倒计时，归零前「同意」不可点 | `frontend-mobile/src/components/AgreementCheckbox.jsx:22-23,66-78`；`frontend-mobile/src/pages/ContentPage.jsx:24,62-76,137-156` | 登录场景被迫等待 15 秒，违反「登录页不应强制阅读协议」的产品结论 |
| F3 | 文档把登录页纳入显性阅读同意流入口：`account-select.md` 入口含「weapp 登录页」；`ui.md` §2.6.2d 适用含「weapp 登录页」；`h5-weapp-differences.md` A19 写登录/补全页承载协议同意且「两端必选同意语义须等价」；`wechat-login.md` 写「weapp 登录页与补全页的协议勾选改为显性阅读同意流」且提交以 `agreed` 为前置校验 | `docs/cases/account-select.md:365-371`；`docs/spec/ui/ui.md:2289-2297`；`docs/cases/h5-weapp-differences.md:45`；`docs/topics/wechat/wechat-login.md:466-473` | 文档口径与 Owner 修正结论冲突，必须同步改为「仅首次注册/补全使用同意流，登录页不强制」 |
| F4 | H5 注册页（`Register.jsx`）与 weapp 补全页（`ProfileComplete.jsx`）仍以 `AgreementCheckbox` + `agreed` 作为首次注册/补全前置（提交按钮 disabled / 未勾选 toast 拦截），属于应保留的首次建立账号/服务关系场景 | `frontend-mobile/src/pages/Register.jsx:314-325,92,80`；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:32,152,418-422` | 保留不动；需回归测试证明未回归 |
| F5 | 既有登录测试为满足旧 `agreed` 校验，预置 `localStorage.agreement_consent_result='agree'` 并等待 Login 内 `AgreementCheckbox` 挂载后消费该键（置 null）；登录页移除勾选控件后该等待必然超时 | `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx:54,72,138`；`login-password-3601.test.jsx:55,73,126,162`；`single-page-nav-3838.test.jsx:120,148` | 必须翻转这 3 个测试的协议前置断言（不再预置/等待登录页消费同意键），否则语义变更后回归假红 |
| F6 | `AgreementCheckbox` / `ContentPage` 的 15s 同意流、`#3838` 多注册页 request_id 隔离测试均只服务首次注册/补全场景 | `frontend-mobile/scripts/page-smoke/agreement-consent-stacked-3838.test.jsx` | 保留不动并纳入 R3 回归 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 1. 登录页移除强制协议勾选与 15 秒同意流：weapp 登录页微信一键登录 + 用户名密码登录不再因未勾选协议阻断登录；或不阻断提示可保留/直接移除 | D1：直接从 `Login.jsx` 移除 `AgreementCheckbox` 导入/渲染、`agreed` state 与两处 `if (!agreed)` toast/return；登录按钮（微信一键登录、用户名密码登录）无条件可提交，不再触发 `consent=1` 导航。**不新增**非阻断提示/链接（Issue 明确授权「或直接移除」；最小改动、零新文案/零 i18n key） |
| 2. 显性阅读同意流保留真正首次同意场景：仅注册页（H5 Register、weapp ProfileComplete）等首次建立账号/服务关系的页面使用 15s 同意流；员工补全页是否保留按产品口径复核 | D2：`Register.jsx` 与 `ProfileComplete.jsx` 保留 `AgreementCheckbox` + `agreed` 前置 + 15s 同意流，代码零改动；产品口径锁定：补全页（含员工首次补全）属于首次建立账号/服务关系，**保留**显性阅读同意流（Out of Scope 仅复核不改） |
| 3. 同步更新 docs/cases/account-select.md、docs/spec/ui/ui.md §2.6.2d、docs/cases/h5-weapp-differences.md A19 及登录/协议相关用例，并补 H5/weapp 渲染/交互测试（登录页无强制勾选、注册页同意流保持） | D3/D4：更新 4 份文档（含 `docs/topics/wechat/wechat-login.md` 登录前置章节）；新增 R1（weapp Login 真实 render：无勾选控件/无阻断 toast/无 consent 跳转/微信与账密登录无同意键均可提交）与 R2（H5 Register + weapp ProfileComplete 仍渲染勾选并要求同意、点击进 consent=1、ContentPage 15s 同意门控保持）两个渲染测试；R5 静态校验文档同步 |
| 4. 回归：注册页 15 秒同意流、协议阅读页、免登录游客浏览、微信/账密登录链路不回归；同时关注 #3838（多注册页堆叠时同意结果丢失） | D3/R3：保留 `AgreementCheckbox`/`ContentPage` 与 #3838 逻辑不动；R3 定向回归 6 个既有测试（含 `login-password-3565`、`login-password-3601`、`single-page-nav-3838`、`agreement-consent-stacked-3838`、`register-address-3313`、`second-doc-type-3562`，其中 3 个做语义翻转后的登录断言）+ fresh H5 构建；R4 fresh weapp 构建 + wxml 原生标签探针；R1 覆盖微信/账密登录与无同意键；R2 覆盖注册/补全同意流与 ContentPage 15s 门控；游客浏览入口（「👀 随便看看」）仍在 Login 渲染并由 R1 断言可见 |

## 变更设计（实现前锁定）

### D1 `frontend-mobile/src/pages-weapp/login/Login.jsx`：移除登录页协议勾选与阻断

1. 删除 `import AgreementCheckbox from '../../components/AgreementCheckbox'`。
2. 删除组件内 `const [agreed, setAgreed] = useState(false)`。
3. `handleWxLoginClick`：删除 `if (!agreed) { dialog.toast(t("请阅读并同意《相关协议》")); return }`，保留 `loginInFlightRef` 双击防重与 `await handleWxLogin()`（`#3838` 行为不变）。
4. `handleIAMLoginClick`：删除同一 `if (!agreed)` 校验，保留 `loginInFlightRef` 防重与 `await handleIAMLogin(identifier, password)`。
5. JSX 删除 `{/* #2206/#2244: 协议同意（必选，显性阅读同意流） */}` 与 `<AgreementCheckbox agreed={agreed} onChange={setAgreed} style={{ marginTop: 20 }} />`。
6. 其余保持不动：微信一键登录按钮、账密两个 `Input` + `登录` 按钮、游客「👀 随便看看」、版本/开发模式清除 Token、成功后的跳转（`openSinglePage('/pages-weapp/profile-complete/index', { replace: true })` / `post_auth_redirect` / `safeBack` / `switchTab`）。
7. 不新增任何用户可见文案、不新增路由、不修改 `AgreementCheckbox.jsx` / `ContentPage.jsx` / `Register.jsx` / `ProfileComplete.jsx`。

### D2 `Register.jsx` / `ProfileComplete.jsx` / `AgreementCheckbox.jsx` / `ContentPage.jsx`：保持不变（首次注册/补全同意流）

- H5 `Register`：保留 `AgreementCheckbox`（onOpenConsent → `/content?key=related_agreements&consent=1`）、`agreed` 提交校验与按钮 `disabled={saving || !agreed}`。
- weapp `ProfileComplete`：保留 `AgreementCheckbox`、未勾选 toast「请阅读并同意《相关协议》」、按钮 `opacity: agreed ? 1 : 0.5`。
- `AgreementCheckbox` / `ContentPage`：保留 15s 倒计时与 `#3838` request_id 隔离逻辑，零改动。

### D3 既有测试语义翻转（必须与 D1 同批提交）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx:54,72,138` | `beforeEach` 预置 `agreement_consent_result='agree'`；`renderAndSubmitLogin` `waitFor(...===null)` 等 Login 内 `AgreementCheckbox` 消费；Fixture B 重设同意键 | 删除预置与 `waitFor`（登录页不再读取/消费同意键），登录按钮直接可提交；其它请求/跳转/token 断言不变 | 登录页不再有 `AgreementCheckbox`（#3864）；旧断言与需求相反（语义变更强制翻转清单） |
| `frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx:55,73,126,162` | 同上预置+等待消费 | 删除预置与等待，其余 R5 token 不变 | 同上 |
| `frontend-mobile/scripts/page-smoke/single-page-nav-3838.test.jsx:120,148` | 双击用例预置同意键并等待被消费后点微信登录 | 删除预置与等待，仍断言双击只发 1 次 `/auth/wx-login`、1 次 `redirectTo` | 同上；R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST token 不变 |

> 其余既有测试预置 `agreement_consent_result='agree'` 均作用于 `Register` / `ProfileComplete`（同意流保留），**不翻转**并纳入 R3 回归。

### D4 新增测试

1. `frontend-mobile/scripts/page-smoke/login-agreement-3864.test.jsx`（R1，vitest + `@testing-library/react`，weapp 平台 mock = `src/platform/index.weapp`，`Taro` spies：`navigateTo`/`redirectTo`/`switchTab`/`login`/`request`/`showLoading`/`hideLoading`/`getCurrentPages`，`dialog.toast` spy）：
   - 用例 1（无同意控件）：`localStorage`/`sessionStorage` 清空后真实 `render(<Login />)`；DOM 中不存在「我已阅读并同意所有「」文案、无 `AgreementCheckbox` 勾选框（按文本与 `✓` 标记判断）；游客「👀 随便看看」入口存在；输出 `LOGIN_NO_AGREEMENT_CHECKBOX=1`。
   - 用例 2（微信一键登录无同意键可提交）：`Taro.login` 返回 code；`Taro.request` 打桩 `/auth/wx-login` 返回 `code=20000,data={token:'tok-3864',expires_in:3600,is_new:false}`；点击「📱 微信用户一键登录」→ 断言 `/auth/wx-login` 请求发生且 `storage.token === 'tok-3864'`；`dialog.toast` 未被调用「请阅读并同意」；`Taro.navigateTo` 从未收到含 `consent=1` 的 URL；输出 `LOGIN_NO_CONSENT_GATE_WX=1`、`LOGIN_NO_CONSENT_REDIRECT=1`。
   - 用例 3（账密登录无同意键可提交）：输入 `用户名 / 邮箱 / 手机号` 与 `密码`（复用 `login-password-3565` 的 react props `onInput` 注入方式）；`fetch` 打桩 `/auth/login` 返回 `access_token`；点击 `登录` → 断言请求 body 含 identifier/password 且 `storage.token` 写入；`dialog.toast` 无协议阻断文案；输出 `LOGIN_NO_CONSENT_GATE_PWD=1`、`LOGIN_NO_BLOCK_TOAST=1`（两用例共同汇总：`dialog.toast` 调用中不含「请阅读并同意」）。
2. `frontend-mobile/scripts/page-smoke/agreement-consent-retained-3864.test.jsx`（R2，vitest + `@testing-library/react`；H5 Register 用默认 browser 平台，weapp ProfileComplete 用 `vi.mock('../../src/platform', ... index.weapp)` 且 `__envState.miniProgram=true` 或等价现有模式）：
   - 用例 1（H5 Register 同意流保持）：`MemoryRouter initialEntries=['/register']` 真实渲染 `Register`（路由含 `/register` 与 `/content`）；清空 `localStorage`；断言页面存在「我已阅读并同意所有「」与「相关协议」且注册按钮初始 `disabled`（`REGISTER_CONSENT_CHECKBOX_PRESENT=1`、`REGISTER_CONSENT_REQUIRED=1`）；点击勾选方框 → 路由到 `/content?key=related_agreements&consent=1`（输出 `REGISTER_CONSENT_OPENS_FLOW=1`）。
   - 用例 2（ContentPage 15s 门控保持）：用 `MemoryRouter initialEntries=['/content?key=related_agreements&consent=1']` 渲染 `ContentPage`，`Taro.request`/fetch 返回协议内容，`vi.useFakeTimers`；初始文本含 `同意(15)`；点击「同意」在 15s 前不写 `agreement_consent_result='agree'` 且不返回；`vi.advanceTimersByTime(15000)` 后按钮文本为「同意」，点击写入 `agree` 并触发返回；输出 `CONTENT_CONSENT_15S_GATE=1`。
   - 用例 3（weapp ProfileComplete 仍强制同意）：weapp 平台 mock 下真实渲染 `ProfileComplete`（`MemoryRouter initialEntries=['/profile-complete']`，`fetch` 打桩记录 `/auth/registration-sessions` 请求数）；清空 `localStorage`；通过 react props `onInput` 填「姓名」「手机号」→ 点击「支付会员费」→ `dialog.toast` 收到「请阅读并同意《相关协议》」且 `registration-sessions` 请求数为 0；输出 `PROFILE_COMPLETE_CONSENT_REQUIRED=1`。

### D5 文档同步（先于或同批代码更新）

1. `docs/cases/account-select.md`：更新 `## 协议勾选显性阅读同意流（#2244）` 为 `（#2244 / #3864）`；入口改为「**仅首次建立账号/服务关系的页面**：H5 注册页 / weapp 补全页（`ProfileComplete`）」；新增条目「**登录页不适用（#3864）**：weapp 登录页（`pages-weapp/login`，微信一键登录 + 用户名密码登录）不再渲染协议勾选框、不再做未勾选阻断，也不进入 15 秒同意流；登录成功不依赖协议同意状态」；其余倒计时/同意回写规则保留。
2. `docs/spec/ui/ui.md` §2.6.2d（约 2289 行）：标题改 `（#2244 / #3864）`；`**适用**` 改为「**仅首次注册/补全**：H5 注册页 / weapp 补全页（共用 `AgreementCheckbox` 组件）」；新增「**不适用** weapp 登录页」与「**登录页（#3864）**：weapp 登录页不渲染协议勾选框、不做未勾选阻断、不进入 15 秒同意流；微信一键登录与用户名密码登录均不因协议拦截」；其余交互规则保留。
3. `docs/cases/h5-weapp-differences.md` A19 行：更新为「无独立 weapp-only 登录/资料完善路由；H5 注册页使用协议同意流，H5 OAuth 登录无协议勾选」「`pages-weapp/login`（登录页，无强制协议勾选/无 15 秒同意流，微信/账密登录不因协议阻断）、`pages-weapp/profile-complete`（首次注册/补全，使用 15s 显性阅读同意流）」「仅首次注册/补全场景要求必选同意（两端等价）；登录页两端均不得强制阅读协议或阻断登录（#3864）」。
4. `docs/topics/wechat/wechat-login.md` 的 `## 登录前置：协议显性阅读同意（#2244）` 改为 `（#2244 / #3864）`；首段改为「**登录页不要求协议同意（#3864）**：weapp 登录页（`pages-weapp/login`，微信一键登录与用户名密码登录）不渲染协议勾选框、不进入 15 秒同意流，也不因未勾选协议阻断登录」；明确「显性阅读同意流**仅保留在首次注册/补全场景**：weapp 补全页（`pages-weapp/profile-complete`）与 H5 注册页（`pages/Register`）」，其余 15s 与提交校验描述限定到注册/补全。

### D6 证据 runner `scripts/verify-3864.sh`（新增）

- 结构沿用 `scripts/verify-3838.sh`：`set -uo pipefail`；`ISSUE=3864`；`source scripts/verify-lib.sh`；`verify_lib_provenance 3864` 作为产物首行；末行经 `verify_lib_finish 3864` 输出 `RESULT: PASS|FAIL`；支持 `r1` / `r2` / `r3` / `r4` / `r5` / `all`；重命令（vitest / eslint / npm build）经 `heavy-run.sh --scope host` 单条持锁；Node 22 探测；`ensure_frontend_deps` 复用主树 `frontend-mobile/node_modules`；`verify_lib_dirty` 排除 `docs/evidence/3864` 与 `tmp`；产物只写 `docs/evidence/3864/R*.txt`；不跑全量 `npm run smoke` / 全量 Go 测试 / 全量 pre-ready。
- `r1` → 运行 `scripts/page-smoke/login-agreement-3864.test.jsx`，校验 `LOGIN_NO_AGREEMENT_CHECKBOX=1` `LOGIN_NO_CONSENT_GATE_WX=1` `LOGIN_NO_CONSENT_GATE_PWD=1` `LOGIN_NO_BLOCK_TOAST=1` `LOGIN_NO_CONSENT_REDIRECT=1` 并追加 `R1_VITEST_EXIT=0`。
- `r2` → 运行 `scripts/page-smoke/agreement-consent-retained-3864.test.jsx`，校验 `REGISTER_CONSENT_CHECKBOX_PRESENT=1` `REGISTER_CONSENT_REQUIRED=1` `REGISTER_CONSENT_OPENS_FLOW=1` `PROFILE_COMPLETE_CONSENT_REQUIRED=1` `CONTENT_CONSENT_15S_GATE=1` 并追加 `R2_VITEST_EXIT=0`。
- `r3` → Node 22 ESLint `--no-ignore -f json` 扫 `src/pages-weapp/login/Login.jsx`（`no-undef=0`）+ 定向 vitest 6 个既有回归文件（如下）+ 删除 `dist-h5` 后 fresh `npm run build:h5`；输出 `R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0`。
  - 6 个回归文件：`scripts/page-smoke/login-password-3565.test.jsx`、`scripts/page-smoke/login-password-3601.test.jsx`、`scripts/page-smoke/single-page-nav-3838.test.jsx`、`scripts/page-smoke/agreement-consent-stacked-3838.test.jsx`、`scripts/page-smoke/register-address-3313.test.jsx`、`scripts/page-smoke/second-doc-type-3562.test.jsx`。
- `r4` → 删除 `dist-weapp` 后 fresh `npm run build:weapp` + 产物探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\\b' frontend-mobile/dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l`，且 `dist-weapp/app.json` 存在，否则探针计数置 999）；输出 `R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0`。
- `r5` → 静态文档同步检查（`grep -qF` 逐条）：
  - `docs/cases/account-select.md` 含 `仅首次建立账号/服务关系的页面` 与 `登录页不适用（#3864）`，且不再含旧串 `H5 注册页 / weapp 登录页 / weapp 补全页的勾选框` → `DOC_ACCOUNT_SELECT_UPDATED=1`；
  - `docs/spec/ui/ui.md` 含 `**不适用** weapp 登录页` 与 `**登录页（#3864）**` → `DOC_UI_SECTION_UPDATED=1`；
  - `docs/cases/h5-weapp-differences.md` 含 `无强制协议勾选/无 15 秒同意流` 与 `登录页两端均不得强制阅读协议或阻断登录` → `DOC_H5_WEAPP_A19_UPDATED=1`；
  - `docs/topics/wechat/wechat-login.md` 含 `登录页不要求协议同意（#3864）` 与 `仅保留在首次注册/补全场景` → `DOC_WECHAT_LOGIN_UPDATED=1`；
  - 四项全部命中 → `R5_DOC_SYNC_OK=1`（任一未命中则 `R5_DOC_SYNC_OK=0` 并失败）。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3864.sh all` 生成 R1–R5 产物并写 `docs/evidence/3864/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-ui-interaction-check.md` / `i18n-scan.md`）与 `docs/evidence/3864/pre-ready-3864.json`。

## 被翻转的既有断言（语义变更强制清单）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx:54,72,138` | 登录页挂载消费 `agreement_consent_result` 并置 null，按钮才可用 | 不预置/不等待同意键，Login 直接可提交 | #3864 登录页不再渲染 `AgreementCheckbox` |
| `frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx:55,73,126,162` | 同上 | 同上 | 同上 |
| `frontend-mobile/scripts/page-smoke/single-page-nav-3838.test.jsx:120,148` | 预置同意键并等待被 Login 消费后点微信登录 | 删除预置与等待，直接点微信登录 | 同上 |

> 保持不变的既有断言：`agreement-consent-stacked-3838.test.jsx`（首次同意流 request_id 隔离）、`register-address-3313.test.jsx` / `second-doc-type-3562.test.jsx` / `register-password-3528.test.jsx` / `register-region-3558.test.jsx` / `h5-scroll-contract-3377.test.jsx`（作用于 Register/ProfileComplete 的同意流，仍有效）。`scripts/verify-3565.sh` / `scripts/verify-3601.sh` / `scripts/verify-3838.sh` 的 token 与断言不变，对应测试文件名与 token 输出保持兼容。

## Dependencies

无

## Bug Reflection Matrix

非 bug 标签（enhancement/design，标题无 `[Bug]`）；本单为设计修正：登录页误纳入显性阅读同意流。

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| weapp 登录页每次登录被迫勾选协议并等待 15 秒 | 未勾选点击微信一键登录/账密登录 → toast 阻断；点击勾选 → 进 consent=1 等 15 秒 | #2244 把显性阅读同意流覆盖到已注册用户登录页（`Login.jsx` 的 `agreed` 校验 + `AgreementCheckbox`） | 既有测试预置同意键绕过校验，无「登录页不应出现协议勾选」负向断言 | `frontend-mobile/src/pages-weapp/login/Login.jsx` 两处登录入口；文档 4 处入口口径 | 登录页 UI 与点击前置（前端） | R1：修复前 `LOGIN_NO_AGREEMENT_CHECKBOX=0` / 无同意键时登录被 toast 阻断；修复后 =1 且请求发出 | 新增 R1 断言登录页无勾选控件/无阻断 toast/无 consent=1 跳转 |
| 文档仍把登录页写成强制同意入口 | 只改代码未改 docs/cases/account-select.md、ui.md §2.6.2d、h5-weapp-differences.md A19、wechat-login.md | 设计口径分散在 4 份文档未同步 | 无 docs 同步断言 | 4 份文档入口/适用/差异行 | 文档层 | R5：修复前 `DOC_*_UPDATED=0`；修复后 =1 | R5 静态断言 4 份文档均含新口径且旧串消失 |
| 移除登录页勾选时误删注册/补全页同意流 | 批量删除 `AgreementCheckbox` 或 `agreed` 前置 | 共享组件/相似校验易被一锅端 | 既有注册测试只验证 happy path（预置同意键），未验证「未同意被阻断 + 15s 门控」 | `Register.jsx`、`ProfileComplete.jsx`、`AgreementCheckbox.jsx`、`ContentPage.jsx` | 组件保留（不改） | R2：Register 未同意按钮 disabled、点击进 consent=1、ProfileComplete 未同意 toast 阻断且零请求、ContentPage 15s 前点同意无效、15s 后可同意 | R2 正向+门控断言 + R3 回归 #3838/注册 6 测试 |
| 既有登录测试继续等待 Login 消费同意键导致回归假红 | 只改 Login 代码，不改 3565/3601/3838 测试前置 | 旧断言写死旧语义（`waitFor(...===null)`） | 语义变更未列翻转清单 | 3 个登录渲染测试文件 | 测试层 | R3：翻转前 `waitFor` 超时失败；翻转后 6 文件全绿 | 计划列出「被翻转的既有断言」清单并纳入 R3 回归 token |
| 微信/账密登录或双击防重回归 | 删除勾选相关代码时误改 handler 控制流 | 登录 handler 与防重 `loginInFlightRef` 耦合 | 无「无同意键 + 双击」组合断言 | `Login.jsx` 两处 click handler | 登录页 handler | R1 微信/账密登录成功 + R3 `single-page-nav-3838` 双击 token `R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST=1` | R1 覆盖两条登录链路，R3 覆盖双击防重 |
| 游客免登录浏览入口被误删 | 清理 JSX 时删掉相邻节点 | JSX 局部删除未核对保留项 | 无登录页游客入口断言 | `Login.jsx` Channel 3 游客「👀 随便看看」 | 登录页 JSX | R1 断言登录页仍存在「👀 随便看看」文本（与 `LOGIN_NO_AGREEMENT_CHECKBOX=1` 同用例） | R1 同用例断言游客入口可见 |
| 修改登录页引入 weapp 不可渲染原生 HTML/禁区样式 | 重写登录页 JSX | 未遵循 weapp 组件/样式红线 | 无构建产物探针 | `Login.jsx` | weapp 构建层 | R4：fresh build:weapp 成功且 `R4_WXML_NATIVE_TAGS=0`；R3 ESLint no-undef=0 | 只删 JSX/逻辑不新增标签；R4 探针 + R3 ESLint |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 登录页移除协议强制：无勾选控件、微信/账密登录在无同意键时可提交、无协议阻断 toast、无 consent=1 跳转、游客入口仍在 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/scripts/page-smoke/login-agreement-3864.test.jsx` | `bash scripts/verify-3864.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`/DOM；weapp 平台 mock `platform/index.weapp`；`Taro` spies；`dialog.toast` spy） | fix commit 后干净工作树；清空 storage；真实渲染 `Login`；微信一键登录（`/auth/wx-login` 返回 token）与账密登录（`/auth/login` 返回 access_token） | weapp 平台 mock（jsdom 渲染真实组件；真实 weapp 产物由 R4 探针覆盖） | 页面无「我已阅读并同意所有「」勾选框；游客「👀 随便看看」可见；微信登录发出 `/auth/wx-login` 且写入 token；账密登录发出 `/auth/login` 且写入 token；无「请阅读并同意」toast；无 `consent=1` 导航；`LOGIN_NO_AGREEMENT_CHECKBOX=1` `LOGIN_NO_CONSENT_GATE_WX=1` `LOGIN_NO_CONSENT_GATE_PWD=1` `LOGIN_NO_BLOCK_TOAST=1` `LOGIN_NO_CONSENT_REDIRECT=1` `R1_VITEST_EXIT=0` | `bash scripts/verify-3864.sh r1` → `docs/evidence/3864/R1-login-no-consent.txt` |
| R2 首次同意流保留：H5 Register 勾选框+未同意阻断+点击进 consent=1；ContentPage 15s 门控；weapp ProfileComplete 未同意 toast 阻断且零 session 请求 | `frontend-mobile/scripts/page-smoke/agreement-consent-retained-3864.test.jsx` | `bash scripts/verify-3864.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`/DOM；H5 Register 默认平台 + weapp ProfileComplete 平台 mock；`vi.useFakeTimers` 推进 15000ms） | fix commit 后干净工作树；清空 storage；渲染 `Register`（MemoryRouter `/register` + `/content`）；点击勾选框；渲染 `ContentPage` `/content?key=related_agreements&consent=1` 先在 15s 前点「同意」再推进 15s 后点；渲染 `ProfileComplete` 填姓名/手机号后未勾选点「支付会员费」 | H5 平台（Register/ContentPage jsdom）+ weapp 平台 mock（ProfileComplete jsdom；真实 weapp 构建由 R4 覆盖） | Register 有勾选文案且注册按钮初始 disabled；点击勾选框进入 `/content?key=related_agreements&consent=1`；ContentPage 初始「同意(15)」且 15s 前点击不写 agree/不返回、15s 后「同意」可点并写 agree；ProfileComplete 未同意 toast「请阅读并同意《相关协议》」且 `/auth/registration-sessions` 请求数为 0；`REGISTER_CONSENT_CHECKBOX_PRESENT=1` `REGISTER_CONSENT_REQUIRED=1` `REGISTER_CONSENT_OPENS_FLOW=1` `PROFILE_COMPLETE_CONSENT_REQUIRED=1` `CONTENT_CONSENT_15S_GATE=1` `R2_VITEST_EXIT=0` | `bash scripts/verify-3864.sh r2` → `docs/evidence/3864/R2-consent-retained.txt` |
| R3 改动源文件 ESLint（no-undef=0）+ 6 个既有登录/注册/协议回归（含 3 个语义翻转后的登录断言）+ fresh H5 构建 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx`、`frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx`、`frontend-mobile/scripts/page-smoke/single-page-nav-3838.test.jsx`、`scripts/verify-3864.sh` | `bash scripts/verify-3864.sh r3`（Node 22 ESLint `Login.jsx` + 定向 vitest 6 文件 + 删除 `dist-h5` 后 fresh `npm run build:h5`） | fix commit 后干净工作树；依赖可用；6 个回归文件均存在 | 移动端 H5（JS 构建与 jsdom 回归；登录/注册 UI 行为由 R1/R2 render 承担） | `R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0` | `bash scripts/verify-3864.sh r3` → `docs/evidence/3864/R3-lint-regression-build-h5.txt` |
| R4 fresh weapp 构建 + 产物 wxml 原生 HTML 交互/媒体标签探针 | `frontend-mobile/src/pages-weapp/login/Login.jsx`、`scripts/verify-3864.sh` | `bash scripts/verify-3864.sh r4`（删除 `dist-weapp` 后 fresh `npm run build:weapp` + `dist-weapp/**/*.wxml` 探针） | fix commit 后干净工作树；构建成功且 `dist-weapp/app.json` 存在 | weapp（Taro 构建产物） | `R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0` | `bash scripts/verify-3864.sh r4` → `docs/evidence/3864/R4-build-weapp-probe.txt` |
| R5 四份文档口径同步：登录页移出强制同意入口，同意流仅首次注册/补全 | `docs/cases/account-select.md`、`docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`docs/topics/wechat/wechat-login.md`、`scripts/verify-3864.sh` | `bash scripts/verify-3864.sh r5`（`grep -qF` 逐文档校验新口径与旧串移除） | fix commit 后干净工作树 | 文档（跨端设计口径） | `DOC_ACCOUNT_SELECT_UPDATED=1` `DOC_UI_SECTION_UPDATED=1` `DOC_H5_WEAPP_A19_UPDATED=1` `DOC_WECHAT_LOGIN_UPDATED=1` `R5_DOC_SYNC_OK=1` | `bash scripts/verify-3864.sh r5` → `docs/evidence/3864/R5-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + `@testing-library/react`：真实 `render(` / `fireEvent` / `screen` / DOM；真实 `Login` 组件 + weapp 平台 mock + `Taro`/`dialog` spies |
| R2 | render | vitest + `@testing-library/react`：真实 `render(` / `fireEvent` / `screen` / DOM；真实 `Register` + `ContentPage`（fake timers）+ `ProfileComplete` |
| R3 | static | Node 22 ESLint（no-undef=0）+ 6 文件定向 vitest 回归 + fresh `build:h5` 退出码（UI 行为由 R1/R2 render 承担） |
| R4 | static | fresh `build:weapp` 退出码 + `dist-weapp/**/*.wxml` 原生标签探针（weapp 可达性/构建证据） |
| R5 | static | 4 份文档 `grep -qF` 口径同步断言（新串存在 + 旧串移除） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom 清空 storage 后真实渲染 `Login`；`Taro.login` 返回 code、`/auth/wx-login` 返回 token；账密输入注入 + `fetch` `/auth/login` 返回 access_token；`Taro.navigateTo`/`redirectTo`/`switchTab` 与 `dialog.toast` spies | `bash scripts/verify-3864.sh r1`（`login-agreement-3864.test.jsx`） | `docs/evidence/3864/R1-login-no-consent.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LOGIN_NO_AGREEMENT_CHECKBOX=1` `LOGIN_NO_CONSENT_GATE_WX=1` `LOGIN_NO_CONSENT_GATE_PWD=1` `LOGIN_NO_BLOCK_TOAST=1` `LOGIN_NO_CONSENT_REDIRECT=1` `R1_VITEST_EXIT=0`；用户面语义：登录页无「我已阅读并同意所有「」勾选框、游客「👀 随便看看」可见、微信/账密登录无同意键直接发请求并写 token、无「请阅读并同意」toast、无 `consent=1` 跳转 | 登录页仍渲染勾选文案/`AgreementCheckbox` → `LOGIN_NO_AGREEMENT_CHECKBOX=0`；未同意时微信/账密登录发不出请求或 toast 阻断 → `LOGIN_NO_CONSENT_GATE_*=0`/`LOGIN_NO_BLOCK_TOAST=0`；跳转 `consent=1` → `LOGIN_NO_CONSENT_REDIRECT=0`；vitest 失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | MemoryRouter `['/register']` 清空 localStorage 渲染 `Register`；点击协议勾选框 → 路由 `/content?key=related_agreements&consent=1`；`ContentPage` fake timers：初始「同意(15)」，15s 前点击、推进 15000ms 后点击；weapp 平台 mock 渲染 `ProfileComplete` 填姓名/手机号后未勾选点「支付会员费」 | `bash scripts/verify-3864.sh r2`（`agreement-consent-retained-3864.test.jsx`） | `docs/evidence/3864/R2-consent-retained.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REGISTER_CONSENT_CHECKBOX_PRESENT=1` `REGISTER_CONSENT_REQUIRED=1` `REGISTER_CONSENT_OPENS_FLOW=1` `PROFILE_COMPLETE_CONSENT_REQUIRED=1` `CONTENT_CONSENT_15S_GATE=1` `R2_VITEST_EXIT=0`；用户面语义：H5 注册页仍有协议勾选且未勾选禁用注册、点击进 15s 同意流；weapp 补全页未勾选 toast「请阅读并同意《相关协议》」且零 session 请求；同意按钮归零前不可点/归零后可点写 agree | Register 勾选框被误删或按钮不再禁用 → `REGISTER_CONSENT_CHECKBOX_PRESENT=0`/`REGISTER_CONSENT_REQUIRED=0`；点击不进 consent=1 → `REGISTER_CONSENT_OPENS_FLOW=0`；ProfileComplete 未同意仍发 registration-sessions 请求或无 toast → `PROFILE_COMPLETE_CONSENT_REQUIRED=0`；15s 前同意即生效或无 15s 门控 → `CONTENT_CONSENT_15S_GATE=0`；vitest 失败 → `R2_VITEST_EXIT` 非 0 |
| R3 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；`Login.jsx`；6 个既有回归测试文件；清空 `dist-h5` 后 fresh `npm run build:h5` | `bash scripts/verify-3864.sh r3`（ESLint + 定向 vitest 6 文件 + fresh build:h5） | `docs/evidence/3864/R3-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0` | ESLint 非 0 或 `no-undef>0`；任一既有回归失败或回归文件数非 6（含 3 个翻转后登录测试未改导致超时）；H5 构建失败或复用旧 dist；出现全量 `npm run smoke`/全量 Go 测试痕迹 → 对应 token 非期望值 |
| R4 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；清空 `dist-weapp` 后 fresh `npm run build:weapp`；`dist-weapp/app.json` 存在；扫描 `dist-weapp/**/*.wxml`（排除 `base.wxml`） | `bash scripts/verify-3864.sh r4`（fresh build:weapp + 原生标签探针） | `docs/evidence/3864/R4-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0` | weapp 构建失败或复用旧 dist / 缺 app.json → `R4_BUILD_WEAPP_EXIT` 非 0 或探针计数非 0；wxml 命中 `<div|span|img|button|input|textarea|p|select|a>`（排除 base.wxml）→ `R4_WXML_NATIVE_TAGS` 非 0 |
| R5 | fix commit 后干净工作树；4 份文档已完成新口径改写 | `bash scripts/verify-3864.sh r5`（`grep -qF` 文档口径校验） | `docs/evidence/3864/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_ACCOUNT_SELECT_UPDATED=1` `DOC_UI_SECTION_UPDATED=1` `DOC_H5_WEAPP_A19_UPDATED=1` `DOC_WECHAT_LOGIN_UPDATED=1` `R5_DOC_SYNC_OK=1` | 任一文档仍把 weapp 登录页写为强制同意入口或缺少「登录页不适用/不要求」新口径 → 对应 `DOC_*_UPDATED=0`/`R5_DOC_SYNC_OK=0`；`docs/cases/account-select.md` 仍含旧入口串 `H5 注册页 / weapp 登录页 / weapp 补全页的勾选框` → `DOC_ACCOUNT_SELECT_UPDATED=0` |

### Assertions

- **R1**：`LOGIN_NO_AGREEMENT_CHECKBOX=1`、`LOGIN_NO_CONSENT_GATE_WX=1`、`LOGIN_NO_CONSENT_GATE_PWD=1`、`LOGIN_NO_BLOCK_TOAST=1`、`LOGIN_NO_CONSENT_REDIRECT=1`、`R1_VITEST_EXIT=0`。用户面语义：weapp 登录页不出现协议勾选文案/勾选框、游客「👀 随便看看」仍在、微信一键登录与用户名密码登录在无任何同意记录时可提交并写 token、无「请阅读并同意」toast、无 `consent=1` 跳转。
- **R2**：`REGISTER_CONSENT_CHECKBOX_PRESENT=1`、`REGISTER_CONSENT_REQUIRED=1`、`REGISTER_CONSENT_OPENS_FLOW=1`、`PROFILE_COMPLETE_CONSENT_REQUIRED=1`、`CONTENT_CONSENT_15S_GATE=1`、`R2_VITEST_EXIT=0`。语义：H5 注册页与 weapp 补全页仍强制同意并进入 15 秒同意流；ContentPage 同意按钮 15 秒后才可用。
- **R3**：`R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`、`R3_REGRESSION_TESTS=6`、`R3_REGRESSION_EXIT=0`、`R3_BUILD_H5_EXIT=0`。语义：`Login.jsx` 无 `no-undef`；3 个翻转后的登录测试 + `agreement-consent-stacked-3838` + `register-address-3313` + `second-doc-type-3562` 全绿；fresh H5 构建成功。
- **R4**：`R4_BUILD_WEAPP_EXIT=0`、`R4_WXML_NATIVE_TAGS=0`。语义：weapp fresh 构建成功且产物 wxml 无原生 HTML 交互/媒体标签（`base.wxml` 除外）。
- **R5**：`DOC_ACCOUNT_SELECT_UPDATED=1`、`DOC_UI_SECTION_UPDATED=1`、`DOC_H5_WEAPP_A19_UPDATED=1`、`DOC_WECHAT_LOGIN_UPDATED=1`、`R5_DOC_SYNC_OK=1`。语义：4 份文档均改为「登录页不强制协议/不进入 15s 同意流；同意流仅 H5 注册页与 weapp 补全页」。
- **provenance**：5 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3864` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、`FULL_SUITE_EXIT=`、`PANIC_COUNT=`；不得使用 `tmp/` 或仓库外路径作为产物；不得以源码 grep 替代 R1/R2 的真实 `render(`/`fireEvent` 渲染证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3864/R1-login-no-consent.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3864/R2-consent-retained.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3864/R3-lint-regression-build-h5.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3864/R4-build-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3864/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3864/pre-ready-3864.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3864.sh r1` | `docs/evidence/3864/R1-login-no-consent.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LOGIN_NO_AGREEMENT_CHECKBOX=1` `LOGIN_NO_CONSENT_GATE_WX=1` `LOGIN_NO_CONSENT_GATE_PWD=1` `LOGIN_NO_BLOCK_TOAST=1` `LOGIN_NO_CONSENT_REDIRECT=1` `R1_VITEST_EXIT=0` | 6 个 token 取断言列值 | 登录页仍渲染勾选文案/`AgreementCheckbox` → `LOGIN_NO_AGREEMENT_CHECKBOX=0`；无同意键时微信/账密登录被阻断或无请求 → `LOGIN_NO_CONSENT_GATE_WX=0` 或 `LOGIN_NO_CONSENT_GATE_PWD=0`；出现「请阅读并同意」toast → `LOGIN_NO_BLOCK_TOAST=0`；跳转 `consent=1` → `LOGIN_NO_CONSENT_REDIRECT=0`；vitest 失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3864.sh r2` | `docs/evidence/3864/R2-consent-retained.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`REGISTER_CONSENT_CHECKBOX_PRESENT=1` `REGISTER_CONSENT_REQUIRED=1` `REGISTER_CONSENT_OPENS_FLOW=1` `PROFILE_COMPLETE_CONSENT_REQUIRED=1` `CONTENT_CONSENT_15S_GATE=1` `R2_VITEST_EXIT=0` | 6 个 token 取断言列值 | Register 勾选框被删/按钮不再禁用 → `REGISTER_CONSENT_CHECKBOX_PRESENT=0` 或 `REGISTER_CONSENT_REQUIRED=0`；点击勾选框不进 `consent=1` → `REGISTER_CONSENT_OPENS_FLOW=0`；ProfileComplete 未同意仍发 `/auth/registration-sessions` 或无阻断 toast → `PROFILE_COMPLETE_CONSENT_REQUIRED=0`；15s 前点同意即生效或无倒计时门控 → `CONTENT_CONSENT_15S_GATE=0`；vitest 失败 → `R2_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3864.sh r3` | `docs/evidence/3864/R3-lint-regression-build-h5.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` `R3_REGRESSION_TESTS=6` `R3_REGRESSION_EXIT=0` `R3_BUILD_H5_EXIT=0` | 5 个 token 取断言列值 | ESLint 非 0 或 `no-undef` 非 0；回归失败或回归文件数非 6（含 3 个翻转后登录测试未改导致 `waitFor` 超时）；fresh H5 构建失败；跑全量 smoke/全量 Go 测试 → 对应 token 非期望值 | dev |
| R4 | `bash scripts/verify-3864.sh r4` | `docs/evidence/3864/R4-build-weapp-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_BUILD_WEAPP_EXIT=0` `R4_WXML_NATIVE_TAGS=0` | 2 个 token 取断言列值 | weapp 构建失败/复用旧 dist/缺 app.json；wxml 命中原生 HTML 交互/媒体标签（排除 base.wxml）→ 对应 token 非期望值 | dev |
| R5 | `bash scripts/verify-3864.sh r5` | `docs/evidence/3864/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_ACCOUNT_SELECT_UPDATED=1` `DOC_UI_SECTION_UPDATED=1` `DOC_H5_WEAPP_A19_UPDATED=1` `DOC_WECHAT_LOGIN_UPDATED=1` `R5_DOC_SYNC_OK=1` | 5 个 token 取断言列值 | 任一文档仍把 weapp 登录页写为强制同意入口或缺少登录页例外口径 → 对应 `DOC_*_UPDATED=0`/`R5_DOC_SYNC_OK=0`；`docs/cases/account-select.md` 仍含旧串 `H5 注册页 / weapp 登录页 / weapp 补全页的勾选框` → `DOC_ACCOUNT_SELECT_UPDATED=0` | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3864 正文（Owner 人工验收 #3643 反馈）：weapp 用户名密码登录页勾选协议强制进入 15 秒同意流且每次登录被阻断；设计结论「显性阅读同意流仅用于首次注册/补全」；期望登录页移除强制勾选与 15 秒同意流（或非阻断提示/直接移除）、同意流保留 H5 Register/weapp ProfileComplete、同步 4 处文档并补 H5/weapp 渲染交互测试与回归。
  2. 实现真值（baseline `origin/develop`）：`frontend-mobile/src/pages-weapp/login/Login.jsx:1-247`（`agreed` 校验 156-181、`AgreementCheckbox` 渲染 234）；`frontend-mobile/src/components/AgreementCheckbox.jsx:1-96`；`frontend-mobile/src/pages/ContentPage.jsx:1-170`（15s 倒计时 62-76、同意禁用 145-156）；`frontend-mobile/src/pages/Register.jsx:1-330`（`AgreementCheckbox` 314-321、`agreed` 校验 92、按钮 disabled 324）；`frontend-mobile/src/pages-weapp/profile-complete/ProfileComplete.jsx:1-470`（`agreed` 校验 152、勾选渲染 418-422）。
  3. 文档真值：`docs/cases/account-select.md:365-371`；`docs/spec/ui/ui.md:2289-2297`（§2.6.2d）；`docs/cases/h5-weapp-differences.md:45`（A19）；`docs/topics/wechat/wechat-login.md:466-473`。
  4. 既有测试：`frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx`、`login-password-3601.test.jsx`、`single-page-nav-3838.test.jsx`、`agreement-consent-stacked-3838.test.jsx`、`register-address-3313.test.jsx`、`second-doc-type-3562.test.jsx`；`scripts/verify-3565.sh` / `verify-3601.sh` / `verify-3838.sh` 回归入口与 token 不变。
  5. 核心文档/红线：`AGENTS.md` 前后端集成审核、前端流程可达性（weapp 可达控件用 Taro 组件，禁止新增原生 HTML 交互/媒体标签）、weapp 样式禁区（本单仅删除既有 JSX，不新增 class/style）、禁止静默吞错（登录请求错误处理保持）。
- **Selector dry-run 记录**：`select-checks.sh` 输出实际选用 5 模块（light-heavy / verification-matrix / plan-completeness / frontend-ui-interaction-check / i18n-scan），其余 cap 丢弃并在文首记录 `SKIP:CHECK_NOT_SELECTED`。`grep -rn "AgreementCheckbox" frontend-mobile/src` 确认勾选组件仅 4 处挂载（weapp login / weapp profile-complete / H5 Register / ContentPage 导入），本单只改 login 挂载点。`grep -rn "agreement_consent_result" frontend-mobile/scripts/page-smoke` 确认受影响登录测试为 3 个（3565/3601/3838-single-page-nav），其余均作用于 Register/ProfileComplete。
- **盲区与手工步骤**：i18n-scan 为删除文案（无新增字符串/locale key），无需更新 `docs/ops/i18n-inventory.*`；weapp 真机/微信开发者工具人工回评不在本单自动化范围（`R4` wxml 探针 + `R2` weapp 平台 mock 渲染为自动证据）；`docs/blog.recent.md` 缺失按 fallback 读取 `docs/blog.md` 近期条目。

## Decision Lock

| ID | 决策项 | 锁定结论 | 依据/未锁定处理 |
|---|---|---|---|
| D1 | 登录页协议处理方式：保留非阻断提示/链接 vs 直接移除 | **直接移除** `AgreementCheckbox`、`agreed` state 与两处阻断校验；不新增非阻断提示/链接 | Issue 期望 1 明确授权「或直接移除」；最小改动、零新文案/i18n key、无额外路由跳转面；若后续产品要求非阻断提示另立 Issue |
| D2 | 补全页（weapp `ProfileComplete`）是否保留 15s 同意流 | **保留**（含员工首次补全），代码不改 | Issue 期望 2：显性阅读同意流保留首次建立账号/服务关系场景（注册页 H5 Register、weapp ProfileComplete）；补全页即首次注册/补全，非登录页 |
| D3 | 既有登录测试的同意键前置断言 | **翻转** 3 个文件（3565/3601/3838-single-page-nav）的预置+等待消费断言；token 输出保持不变 | 登录页移除 `AgreementCheckbox` 后旧 `waitFor(...===null)` 必超时；语义变更强制翻转清单见上文；不得改验证规则/token 定义 |
| D4 | 文档同步范围 | 更新 4 份：`docs/cases/account-select.md`、`docs/spec/ui/ui.md` §2.6.2d、`docs/cases/h5-weapp-differences.md` A19、`docs/topics/wechat/wechat-login.md`；不改 `AgreementCheckbox`/`ContentPage` 交互规则段落（仅限定适用入口） | Issue 期望 3 明确列出前三份 + 「登录/协议相关用例」；`wechat-login.md` 同属登录/协议口径必须同步避免漂移 |
| D5 | Selector 未知标签告警 | 记录 `WARN:CHECK_UNKNOWN_TAG enhancement/design/frontend/tests/docs`；按已选 5 模块执行，未选模块记录 `SKIP:CHECK_NOT_SELECTED` | 选择器唯一权威；不得静默忽略告警 |
| D6 | H5/weapp 登录链路与游客浏览回归 | 不改变 H5 OAuth 登录（`Register.goLogin`/回调）、weapp 微信登录与账密登录请求/跳转/token/refresh/上下文清理逻辑；保留游客「👀 随便看看」 | 只删除协议阻断分支与勾选渲染；R1/R3 断言请求与跳转保持 |
| D7 | 平台/语言平台 | 仅 weapp 登录页代码改动；文档同步更新；无后端/API/DB 变更、无新用户可见文案 | Login.jsx 仅 weapp 页面；Issue 期望 3 文档；i18n 无新增 key |

## Out of Scope

- 不修改 `AgreementCheckbox.jsx`、`ContentPage.jsx`、`Register.jsx`、`ProfileComplete.jsx`（首次注册/补全同意流与 15s 倒计时保持原样）。
- 不修改 H5 登录/OAuth 流程与 PC 登录页。
- 不新增/修改任何后端 API、数据库、权限或会话逻辑。
- 不改变 `#3838` 多注册页 request_id 隔离机制与其测试 token。
- 不新增登录页的「非阻断协议提示/链接」；如后续产品要求由新 Issue 承接。
- 不修改任何既有验证 runner 的规则或 token（`verify-3565.sh` / `verify-3601.sh` / `verify-3838.sh` 保持不动）。

### Files（变更文件清单）

- `frontend-mobile/src/pages-weapp/login/Login.jsx`
- `frontend-mobile/scripts/page-smoke/login-agreement-3864.test.jsx`
- `frontend-mobile/scripts/page-smoke/agreement-consent-retained-3864.test.jsx`
- `frontend-mobile/scripts/page-smoke/login-password-3565.test.jsx`
- `frontend-mobile/scripts/page-smoke/login-password-3601.test.jsx`
- `frontend-mobile/scripts/page-smoke/single-page-nav-3838.test.jsx`
- `docs/cases/account-select.md`
- `docs/spec/ui/ui.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/topics/wechat/wechat-login.md`
- `scripts/verify-3864.sh`
- `docs/evidence/3864/plan.md`
- `docs/evidence/3864/evidence.json`
- `docs/evidence/3864/pre-ready-3864.json`
- `docs/evidence/3864/R1-login-no-consent.txt`
- `docs/evidence/3864/R2-consent-retained.txt`
- `docs/evidence/3864/R3-lint-regression-build-h5.txt`
- `docs/evidence/3864/R4-build-weapp-probe.txt`
- `docs/evidence/3864/R5-docs-sync.txt`

### Workload

- Size: M
- Basis: 1 个源码文件（Login.jsx，局部删除）+ 2 个新增渲染测试 + 3 个既有登录测试语义翻转 + 4 份文档同步 + 1 个证据 runner；5 条证据行（2 render + 2 build/regression + 1 docs）；无 migration/外部依赖。
- Confidence: high

