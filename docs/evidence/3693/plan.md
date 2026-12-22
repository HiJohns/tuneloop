## Accepted Plan (Rev 1)

Issue: #3693 — [Task] Add confirmation dialog before account cancellation
Checks-Index: v1

Tags: code:js, ui

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,code:js,ui" --files "frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3693.test.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx,scripts/verify-3693.sh,docs/spec/ui/ui.md,docs/spec/features.md,docs/ops/account-lifecycle.md,docs/cases/h5-weapp-differences.md,docs/evidence/3693/plan.md,docs/evidence/3693/R1-confirm-dialog-render.txt,docs/evidence/3693/R2-lint-build-regression.txt,docs/evidence/3693/R3-docs-sync.txt,docs/evidence/3693/pre-ready-3693.json" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `diag-feasibility` / `fn-contract-check`（baseline 三项齐全，cap 后保留 5 个）。
> `WARN:CHECK_UNKNOWN_TAG status:todo` 为流程状态标签、不派生检查模块，登记于 Decision Lock D6。
> `WARN:CHECK_CAP dropped=frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`：按「未选中即不打开」执行内联最小步骤并登记：
>   - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` → 内联替代：§1.4 角色×状态流程表（已登录顾客 H5/weapp，入口保持 我的 → 会员中心 → 注销账号）；R1 以真实 `render(` + `fireEvent` + `screen` 断言「点击 → 确认弹窗 → 取消/确认」全路径。
>   - `SKIP:CHECK_NOT_SELECTED render-smoke-check` → 内联替代：R1 为 `@testing-library/react` jsdom 真实 `render(`/`fireEvent` 双端分支；R2 跑 ESLint + 定向 vitest 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针。
>   - `SKIP:CHECK_NOT_SELECTED core-doc-check` / `SKIP:CHECK_NOT_SELECTED core-update-audit` → 内联替代：已读 `AGENTS.md` 核心文档清单、`docs/spec/ui/ui.md` §2.26、`docs/spec/features.md` 账号注销、`docs/ops/account-lifecycle.md`「自助注销」、`docs/cases/h5-weapp-differences.md` A34。现有文档写「点击即确认并提交」/「一键提交」，与新需求「先弹二次确认」冲突，计划登记 `## Core Update`（先更新文档再改代码）。
>   - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` 的角色/权限核对：本单不新增/移除入口、不改变角色门控或平台显隐（A34 保持不变），仅在既有 `handleSubmit` 前增加跨端 `dialog.confirm` 二次确认。
>   - `SKIP:CHECK_NOT_SELECTED silent-error-check` → 内联替代：不改错误码映射；`dialog.confirm` 抛错时显式 `setFormError('确认对话框打开失败，请重试')` 且不发请求，不静默吞错；R1 覆盖取消/确认/弹窗异常。
>   - 其余 dropped 模块与「注销页新增二次确认弹窗」无交集，不适用。
> - `frontend-diag` / `diag-feasibility`：本单不是 JS runtime 报错（无 ReferenceError/TypeError/白屏），根因由 Issue 正文与 `AccountCancel.jsx` 直接定位（#3614 移除逐字确认输入后，`handleSubmit` 点击即调用 `POST /api/user/account/cancel`）；不添加 console 诊断。
> - 本轮 `/analyze` 只读：`gh` / `git` / `grep` / `sed` / `bash ~/.config/opencode/scripts/select-checks.sh` / `bash scripts/api-endpoint-check.sh --extract` / `bash ~/.config/opencode/scripts/plan-lint.sh`。**未运行** `go build/test`、`npm build/smoke`、`make`、全量 pre-ready，未创建 worktree；运行期/渲染/构建证据全部由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读核心文档后发现冲突并登记 `## Core Update`（4 份文档），先更新文档再改代码。需求来源：#3614 人工验收反馈「现在点击注销，会直接注销。可能引起误操作，需增加二次确认」。恢复「逐字确认输入框」不在此需求内（#3614 Owner Decision 已移除），本单只加二次确认弹窗。

## 0. 任务真实性核对（只读，baseline `origin/develop`）

| # | 核对项 | 实测（可复现） | 结论 |
|---|--------|----------------|------|
| 1 | 需求是否已实现 | `frontend-mobile/src/pages/AccountCancel.jsx:247-270`：`handleSubmit` 仅守卫 `submitting/terminal/cooldown`，随后直接 `api.post('/user/account/cancel', body)`；全文件无 `dialog.confirm` 调用（`git grep -n 'dialog\.' frontend-mobile/src/pages/AccountCancel.jsx` 仅 `dialog.toast('账号已注销')`） | 需求未实现：点击「注销账号」立即发 POST，无二次确认 |
| 2 | 是否重复 Issue | `gh issue list --state all --search "注销 二次确认"` 命中既有 #3169/#3614/#3612/#3167 均为入口/免填写/后台等历史单，无「注销页二次确认弹窗」同类单 | 本单有效且无重复 |
| 3 | 弹窗跨端能力 | `frontend-mobile/src/platform/browser.js:150-164` 与 `platform/index.weapp.js:180-208` 均导出 `dialog.confirm(msg, opts)`（H5 自绘 `AppDialog` 或 `window.confirm`，weapp 原生 `Taro.showModal` 或自绘）；`AppDialog.jsx:297/315` 支持 `cancelText`/`confirmText`；`dialog.confirm` 返回 Promise<boolean> | 复用既有平台 `dialog.confirm`，不新建弹窗组件、不引入原生 HTML 标签 |
| 4 | 既有页面行为 | `AccountCancel.jsx` 当前提交 body：H5 非空密码才带 `password`，weapp 为 `{}`；错误映射/阻断/倒计时/成功清理会话保持 #3614 语义 | 二次确认只前置，确认后既有提交逻辑/body/错误映射/成功流程完全不变 |
| 5 | 既有测试是否受影响 | `account-cancel-3169.test.jsx:52`、`account-cancel-3614.test.jsx:47`、`account-cancel-3630.test.jsx:42` 的 platform mock 均为 `confirm: vi.fn()`（返回 `undefined`），且 3169/3614/3630 用例均有点击提交断言 | 加严格 `=== true` 确认后旧 mock 会拦截提交，必须把三份测试的 `confirm` 改为 resolve `true`；这是配合新交互的 mock 更新，不删除既有断言 |
| 6 | 跨端差异是否新增 | `docs/cases/h5-weapp-differences.md:60` A34 仅定义密码框差异（H5 保留可选密码框 / weapp 不显示）；二次确认两端都使用 `dialog.confirm` | 无新平台差异；只更新 A34 中「点击即确认并提交」过时描述为「先弹二次确认，确认后提交」 |
| 7 | 文档现状 | `docs/spec/ui/ui.md:2095` 写「点击即确认并提交 `{}`」；`docs/spec/features.md:56` 写「点击『注销账号』一键提交」；`docs/ops/account-lifecycle.md:104-107` 未提二次确认；`docs/cases/h5-weapp-differences.md:60` 写「点击『注销账号』即确认并提交」 | 需 Core Update 四份文档与新交互一致；`docs/spec/api/api.md` 不改（后端契约不变） |
| 8 | 端点是否现成 | `bash scripts/api-endpoint-check.sh --extract` 含 `POST /api/user/account/cancel`（`backend/main.go:760`）与 `GET /api/users/me`（`backend/main.go:809`） | 无新增/修改端点；本单纯前端交互 |
| 9 | 范围边界 | 仅改共享 `frontend-mobile/src/pages/AccountCancel.jsx`（H5 `/account-cancel` 与 weapp `pages-weapp/account-cancel/index` 同一 JSX）、相关 page-smoke 测试、证据 runner 与四份文档 | ≤5 个实现/测试文件（不含证据与文档），单工作流，无需拆分 |

## 1. 变更设计（实现前锁定）

### 1.0 先文档（Core Update Required）

按 `## Core Update` 更新四份文档，把「点击即确认并提交」/「一键提交」改为「点击先弹二次确认（`dialog.confirm`），确认后提交」。后端 API 契约（`docs/spec/api/api.md`）不变，不要求/不展示确认输入框。

### 1.1 前端共享页 `frontend-mobile/src/pages/AccountCancel.jsx`

1. 复用已导入的 `useRef` 与 `dialog`（`import { env, dialog, navigation, storage, session, getInputValue } from '../platform'` 已存在），不新增导入、不新增原生 HTML 控件。
2. 在组件内新增并发守卫 ref：`const confirmingRef = useRef(false)`（与 `homeRedirectTimer` 并列）。
3. `handleSubmit` 最前面守卫改为：`if (submitting || terminal || cooldown > 0 || confirmingRef.current) return`。
4. 在 `resetFeedback()` 与 `setSubmitting(true)` **之前**插入跨端二次确认：
   ```jsx
   confirmingRef.current = true
   let confirmed = false
   try {
     confirmed = (await dialog.confirm(
       '注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？',
       { title: '确认注销账号', confirmText: '确认注销', cancelText: '取消' },
     )) === true
   } catch (err) {
     setFormError('确认对话框打开失败，请重试')
     return
   } finally {
     confirmingRef.current = false
   }
   if (!confirmed) return
   ```
   仅 `true` 视为确认；`false`/`undefined`/关闭弹窗一律不发请求。取消时**不**调用 `resetFeedback()`、**不**清空已输入密码、**不**改按钮/错误区；取消后再次点击可重新弹窗。弹窗打开期间连点提交只弹一次（`confirmingRef` 守卫）；弹窗抛错显式显示顶部错误且不发请求。
5. 确认后逻辑保持现状：`resetFeedback()` → 构造 `body`（H5 非空 `password`，weapp `{}`）→ `setSubmitting(true)` → `api.post('/user/account/cancel', body)` → 既有 `20000` 清会话 + `dialog.toast('账号已注销')` + 延迟 `navigation.resetToHome()`；既有错误映射（40002/40921/40922/40923/42900/42300/40924/40303/50000）不变。
6. **不恢复** #3614 已移除的逐字确认输入框/`confirm_text` 字段与 `confirmError`；不新增页面内常驻确认控件；不改只读手机号展示、确认文案、密码框平台分支（A34）、阻断/倒计时/终态逻辑；不改后端。

### 1.2 更新既有 page-smoke（配合新交互，不删既有断言）

- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:52`、`account-cancel-3614.test.jsx:47`、`account-cancel-3630.test.jsx:42`：platform mock 的 `dialog.confirm` 从 `vi.fn()`（返回 `undefined`）改为默认放行 `vi.fn(() => Promise.resolve(true))`（或共享 `h.confirm` 默认 resolve true）。
- 不改既有用例断言语义、不删除/跳过任何既有断言；#3169/#3614/#3630 在「确认后」路径下继续全绿。

### 1.3 新增交互测试 `frontend-mobile/scripts/page-smoke/account-cancel-3693.test.jsx`

复用 #3614/#3630 的 platform mock / `MemoryRouter` / `@testing-library/react` 模式，真实 `render(` + `fireEvent` + `screen` + `waitFor`：

- `AC3693-H5`（`env.isMiniProgram=false`，`/users/me` 返回 `phone=13800008926`）：
  - `dialog.confirm` 用可控 pending Promise；先输入密码 `pw-3693`，点击 `account-cancel-submit` 一次后再连点一次 → `confirm` 调用次数恰为 1，挂起期间取消请求（`POST /api/user/account/cancel`）次数为 0；断言 `confirm` 首参严格等于 `注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？`，选项含 `title='确认注销账号'`、`confirmText='确认注销'`、`cancelText='取消'`。
  - resolve `false` → 取消 POST 次数仍为 0、toast 0 次、`resetToHome` 0 次、按钮可点、密码输入框值仍为 `pw-3693`（表单/错误保留）。
  - 令 `confirm` resolve `true` 后再点击提交 → 取消 POST 恰 1 次、body 为 `{}`（无 phone/account/confirm_text）、成功 toast「账号已注销」、清会话、延迟回首页 1 次。
  - 弹窗异常安全：`confirm.mockRejectedValueOnce(new Error('dialog failed'))` 后点击 → 取消 POST 0 次、顶部 `account-cancel-error` 显示「确认对话框打开失败，请重试」、按钮恢复可点。
- `AC3693-LEGACY-NEGATIVE`：内联 `DirectCancelForm` 复刻「无二次确认、点击直接 `api.post('/user/account/cancel', {})`」的旧行为；点击一次 → 取消 POST 次数为 1，证明若实现跳过确认，本单 `CANCEL_ZERO_POST` 断言可被证伪（`CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE=1`）。
- `AC3693-WEAPP`（`env.isMiniProgram=true`）：无密码框；`confirm` resolve `false` 点击 → `confirm` 1 次、POST 0 次；`confirm` resolve `true` 点击 → POST 1 次、body `{}`、成功 toast 并清会话；同样断言确认文案/选项一致。
- 契约 token 由 `console.info` 输出，由 `scripts/verify-3693.sh r1` 采集。

### 1.4 跨端/角色可达性说明（内联最小步骤）

| 角色 | 入口 | 状态 | 操作 | 控件 | 目标端可见可点 |
|------|------|------|------|------|----------------|
| 已登录顾客（普通/微信绑定） | 我的 → 会员中心 → 注销账号 → `/account-cancel` / `pages-weapp/account-cancel/index` | 页面打开、无 40921/40922 阻断、无倒计时/终态 | 点击「注销账号」→ 弹二次确认 → 取消（不发请求、保留表单）或确认（提交一次） | 既有 48px Taro `Button` `account-cancel-submit` + 平台 `dialog.confirm` | H5 自绘 `AppDialog` / `window.confirm`；weapp 原生 `Taro.showModal`；两端均由 R1 真实 `render(`/`fireEvent` 断言，R2 fresh `build:weapp` + wxml 探针兜底 |
| 员工账户 / 阻断态 / 终态 | 同上 | 40303 / 40921 / 40922 / 40924 | 既有逻辑不变 | 既有阻断/终态控件 | 既有 3169/3614/3630 定向回归（R2） |
| 已登录顾客 | 同上 | 已有倒计时（42900/42300）或 `terminal` | 点击提交 | 按钮保持 disabled（既有守卫先于 confirm） | 本单不改守卫顺序，R2 回归 |

- 角色门控/入口未改；不引入原生 HTML 标签；不新增平台差异（H5/weapp 均经 `dialog.confirm`）。

### 1.5 证据 runner `scripts/verify-3693.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3693`（dirty 只统计产品代码，排除 `docs/evidence/3693` 与 `tmp`）；末行 `verify_lib_finish 3693` 对账并输出 `RESULT: PASS|FAIL`；支持 `r1`/`r2`/`r3`/`all`；重命令逐条经 `heavy-run.sh --scope host`（Node 22）；产物只写 `docs/evidence/3693/R*.txt`；不跑全量套件（避免 P20 `E_LOCAL_FULL_SUITE`）。
- `r1`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/account-cancel-3693.test.jsx`，采集并核对 `CONFIRM3693_H5_RENDER_ERRORS=0`、`CONFIRM3693_H5_CONFIRM_CALLS=1`、`CONFIRM3693_H5_MESSAGE_OK=1`、`CONFIRM3693_H5_OPTIONS_OK=1`、`CONFIRM3693_H5_DOUBLE_CLICK_GUARD=1`、`CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST=1`、`CONFIRM3693_H5_CANCEL_KEEPS_FORM=1`、`CONFIRM3693_H5_CONFIRM_POST_ONCE=1`、`CONFIRM3693_H5_DIALOG_ERROR_SAFE=1`、`CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE=1`、`CONFIRM3693_WEAPP_CONFIRM_REQUIRED=1`、`CONFIRM3693_WEAPP_CANCEL_ZERO_POST=1`、`CONFIRM3693_WEAPP_CONFIRM_POST_EMPTY_BODY=1`、`CONFIRM3693_VITEST_EXIT=0` → `docs/evidence/3693/R1-confirm-dialog-render.txt`。
- `r2`：Node 22：ESLint（`src/pages/AccountCancel.jsx` + 新增 `account-cancel-3693.test.jsx`，`no-undef=0`）→ 定向 vitest 回归（`account-cancel-3693.test.jsx` + 更新的 `account-cancel-3169.test.jsx` / `account-cancel-3614.test.jsx` / `account-cancel-3630.test.jsx`）→ fresh `npm run build:h5` → fresh `npm run build:weapp` → `dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 交互/媒体标签探针；采集 `CONFIRM3693_ESLINT_EXIT=0`、`CONFIRM3693_ESLINT_UNDEF=0`、`CONFIRM3693_REGRESSION_VITEST_EXIT=0`、`CONFIRM3693_H5_BUILD_EXIT=0`、`CONFIRM3693_WEAPP_BUILD_EXIT=0`、`CONFIRM3693_WEAPP_RAW_HTML_COUNT=0` → `docs/evidence/3693/R2-lint-build-regression.txt`。
- `r3`：静态断言 4 份文档已写二次确认且移除旧「点击即确认并提交」/「一键提交」措辞、`GET /api/users/me` 与 `POST /api/user/account/cancel` 在端点注册表；采集 `CONFIRM3693_DOC_UI=1`、`CONFIRM3693_DOC_FEATURES=1`、`CONFIRM3693_DOC_LIFECYCLE=1`、`CONFIRM3693_DOC_H5WEAPP=1`、`CONFIRM3693_DOC_OLD_DIRECT_REMOVED=1`、`CONFIRM3693_ENDPOINT_IN_REGISTRY=1` → `docs/evidence/3693/R3-docs-sync.txt`。
- `docs/evidence/3693/plan.md`、`evidence.json`、`pre-ready-3693.json` 在 fix commit 后由 `/work` 生成并持久化；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。

## 被翻转的既有断言

- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:52`、`account-cancel-3614.test.jsx:47`、`account-cancel-3630.test.jsx:42` 的 platform mock `dialog.confirm: vi.fn()`（返回 `undefined`）旧期望等价于「点击提交无需确认」；新期望：点击提交先经 `dialog.confirm` 且仅在 resolve `true` 时提交，因此默认 mock 改为 `vi.fn(() => Promise.resolve(true))`。不删除任何既有断言；新增 #3693 测试覆盖取消/确认/闸门负例。依据：Issue #3693「需增加二次确认」。
- 文档契约：`docs/spec/ui/ui.md` §2.26 / `docs/spec/features.md` / `docs/ops/account-lifecycle.md` / `docs/cases/h5-weapp-differences.md` A34 中「点击即确认并提交」/「一键提交」改为「先弹二次确认，确认后提交」，见 `## Core Update`。
- 无后端断言翻转；后端 0 改动。

## Core Update

[Core Update Required]（先更新文档，再实现代码与测试）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.26 | 表内 weapp 行写「点击即确认并提交 `{}`」；无二次确认弹窗说明 | 新增/补充「二次确认弹窗」说明：点击「注销账号」先经 `dialog.confirm`（标题「确认注销账号」，正文「注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？」，按钮「取消」/「确认注销」）；取消不发请求、保留表单；确认后才提交（body 仍只含可选 `password`，weapp `{}`）；weapp 行改为「先弹二次确认，确认后提交 `{}`」；明确不恢复逐字确认输入框；错误/阻断/成功流程不变 | UI 规格不能继续声明点击即提交 |
| `docs/spec/features.md` §一.5「账号注销」 | 写「独立确认页点击『注销账号』一键提交（无需填写确认文本或登录密码…）」 | 改为「独立确认页点击『注销账号』先弹二次确认对话框（`dialog.confirm`），确认后提交（无需填写确认文本或登录密码；只读展示当前账号脱敏手机号与确认提示；H5 保留可选密码框、小程序不显示密码框，见 A34；兼容旧客户端可选字段）」；其余终态/解绑/token/阻断描述保留 | 核心功能文档与新交互一致 |
| `docs/ops/account-lifecycle.md`「交互与契约修订（#3614）」 | 只写不要求确认文本/密码、只读账号、H5/weapp 密码框差异；未写二次确认 | 增补 `#3693` 条目：注销页点击「注销账号」先经 `dialog.confirm` 二次确认（取消零请求/保留表单；确认后才调用 `POST /api/user/account/cancel`；后端契约不变、不恢复 `confirm_text` 输入框）；H5/weapp 均适用 | 运维/接口语义文档同步 |
| `docs/cases/h5-weapp-differences.md` §2 A34 | 写「点击『注销账号』即确认并提交（weapp `{}`，H5 可带可选 `password`）」 | 改为「点击『注销账号』先经二次确认弹窗（H5/weapp 均使用 `dialog.confirm`），确认后提交（weapp `{}`，H5 可带可选 `password`）」；密码框差异描述不变 | 平台差异清单必须反映真实交互且不新增差异 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 注销页点击「注销账号」先弹二次确认：取消零请求且保留表单，确认后仅提交 1 次；连点仅弹 1 次；弹窗异常显式报错零请求；weapp 同样必须先确认且确认后 body `{}`；无确认直接提交负例可证伪 | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3693.test.jsx` | `bash scripts/verify-3693.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`，`@testing-library/react`，`/account-cancel`） | H5 打开页后输入密码并点击 `account-cancel-submit`，`dialog.confirm` 挂起/返回 false/返回 true/抛错；连点 2 次；weapp 打开页后 confirm false/true；`DirectCancelForm` 负例 | mobile H5 + weapp 共享 JSX（`env.isMiniProgram` 双分支，jsdom 真实 `render(` + `fireEvent`） | `dialog.confirm` 恰 1 次且文案/选项正确；取消/挂起期间 POST 0 次、toast 0 次、回首页 0 次、按钮可点、密码值保留；确认后 POST 1 次 body `{}`，成功 toast「账号已注销」+ 清会话 + 延迟回首页；弹窗异常显示「确认对话框打开失败，请重试」且 POST 0 次；weapp 无密码框且 confirm false 时 POST 0、confirm true 时 POST 1 body `{}`；无确认负例点击 1 次直接 POST 1 次 | `bash scripts/verify-3693.sh r1` → `docs/evidence/3693/R1-confirm-dialog-render.txt` |
| R2 变更源文件与新增测试 ESLint（`no-undef=0`）+ 定向 vitest 回归（3693 + 更新的 3169/3614/3630）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 | `scripts/verify-3693.sh`、`frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3693.test.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx` | `bash scripts/verify-3693.sh r2`（Node 22；重命令经 `heavy-run.sh --scope host`） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5 + weapp 构建与移动端定向回归（`render(` 渲染回归） | ESLint exit 0 且 `no-undef=0`；定向 vitest exit 0；`build:h5` / `build:weapp` exit 0；`dist-weapp` wxml（排除 `base.wxml`）原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3693.sh r2` → `docs/evidence/3693/R2-lint-build-regression.txt` |
| R3 文档同步与端点注册表静态断言 | `docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/ops/account-lifecycle.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3693.sh r3`（`grep -F` 静态检查 + `scripts/api-endpoint-check.sh --extract`） | fix commit 后工作树 | docs（Markdown 静态断言） | 四份文档包含「二次确认」与「确认注销账号」/「确认注销」口径；ui.md 无「点击即确认并提交」、features.md 无「一键提交」、A34 无「即确认并提交」旧措辞；`GET /api/users/me` 与 `POST /api/user/account/cancel` 在端点注册表 | `bash scripts/verify-3693.sh r3` → `docs/evidence/3693/R3-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor` 断言弹窗调用/取消/确认/异常/连点与 weapp 分支、旧直接提交负例 |
| R2 | render+command | ESLint + 定向 vitest（新 3693 + 更新后的 3169/3614/3630 回归）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 |
| R3 | static | 四份文档静态 `grep -F` 断言 + 端点注册表校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | jsdom + `MemoryRouter` `/account-cancel` + platform mock；H5 `env.isMiniProgram=false`，`/users/me` 返回 `phone=13800008926`，密码输入 `pw-3693`；`dialog.confirm` 依次挂起→resolve false→resolve true→reject；weapp `env.isMiniProgram=true`；`DirectCancelForm` 无确认负例 | `bash scripts/verify-3693.sh r1`（vitest `account-cancel-3693.test.jsx`，真实 `render(` + `fireEvent`） | `docs/evidence/3693/R1-confirm-dialog-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`CONFIRM3693_H5_RENDER_ERRORS=0` `CONFIRM3693_H5_CONFIRM_CALLS=1` `CONFIRM3693_H5_MESSAGE_OK=1` `CONFIRM3693_H5_OPTIONS_OK=1` `CONFIRM3693_H5_DOUBLE_CLICK_GUARD=1` `CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST=1` `CONFIRM3693_H5_CANCEL_KEEPS_FORM=1` `CONFIRM3693_H5_CONFIRM_POST_ONCE=1` `CONFIRM3693_H5_DIALOG_ERROR_SAFE=1` `CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE=1` `CONFIRM3693_WEAPP_CONFIRM_REQUIRED=1` `CONFIRM3693_WEAPP_CANCEL_ZERO_POST=1` `CONFIRM3693_WEAPP_CONFIRM_POST_EMPTY_BODY=1` `CONFIRM3693_VITEST_EXIT=0` | 点击后未调用 `dialog.confirm` → `CONFIRM3693_H5_CONFIRM_CALLS` 为 0 且 `LEGACY_DIRECT_NEGATIVE` 暴露；取消仍发 POST → `CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST` 为 0；取消清空表单 → `CONFIRM3693_H5_CANCEL_KEEPS_FORM` 为 0；确认后未发/多发 POST 或 body 含禁字段 → `CONFIRM3693_H5_CONFIRM_POST_ONCE` 为 0；连点弹两次窗 → `CONFIRM3693_H5_DOUBLE_CLICK_GUARD` 为 0；弹窗文案/选项不符 → `CONFIRM3693_H5_MESSAGE_OK` / `CONFIRM3693_H5_OPTIONS_OK` 为 0；弹窗异常后仍发请求或未显式报错 → `CONFIRM3693_H5_DIALOG_ERROR_SAFE` 为 0；weapp 取消仍发请求/确认 body 非空 → 对应 `CONFIRM3693_WEAPP_*` 为 0；vitest 失败 → `CONFIRM3693_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22；`AccountCancel.jsx`、`account-cancel-3693.test.jsx`、更新的 3169/3614/3630；ESLint + 定向 vitest 回归 + fresh `dist-h5`/`dist-weapp` + wxml 探针 | `bash scripts/verify-3693.sh r2`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3693/R2-lint-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CONFIRM3693_ESLINT_EXIT=0` `CONFIRM3693_ESLINT_UNDEF=0` `CONFIRM3693_REGRESSION_VITEST_EXIT=0` `CONFIRM3693_H5_BUILD_EXIT=0` `CONFIRM3693_WEAPP_BUILD_EXIT=0` `CONFIRM3693_WEAPP_RAW_HTML_COUNT=0` | ESLint 失败或 `no-undef>0` → `CONFIRM3693_ESLINT_EXIT` / `CONFIRM3693_ESLINT_UNDEF` 非期望值；定向/回归 vitest 失败 → `CONFIRM3693_REGRESSION_VITEST_EXIT` 非 0；H5/weapp 构建失败 → 对应 `*_BUILD_EXIT` 非 0；wxml 含原生 HTML 交互/媒体标签 → `CONFIRM3693_WEAPP_RAW_HTML_COUNT` 非 0；跑全量套件触发 P20 `E_LOCAL_FULL_SUITE` |
| R3 | 仓库内四份文档 + `GET /api/users/me`、`POST /api/user/account/cancel` 端点注册表 | `bash scripts/verify-3693.sh r3`（`grep -F` 静态断言 + `scripts/api-endpoint-check.sh --extract`） | `docs/evidence/3693/R3-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CONFIRM3693_DOC_UI=1` `CONFIRM3693_DOC_FEATURES=1` `CONFIRM3693_DOC_LIFECYCLE=1` `CONFIRM3693_DOC_H5WEAPP=1` `CONFIRM3693_DOC_OLD_DIRECT_REMOVED=1` `CONFIRM3693_ENDPOINT_IN_REGISTRY=1` | 任一文档缺「二次确认」/「确认注销账号」新口径 → 对应 `CONFIRM3693_DOC_*` 为 0；仍残留「点击即确认并提交」/「一键提交」/「即确认并提交」→ `CONFIRM3693_DOC_OLD_DIRECT_REMOVED` 为 0；端点不在注册表 → `CONFIRM3693_ENDPOINT_IN_REGISTRY` 为 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3693`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在该产物内出现且值等于合同期望值。
- ID set：R1 `{CONFIRM3693_H5_RENDER_ERRORS, CONFIRM3693_H5_CONFIRM_CALLS, CONFIRM3693_H5_MESSAGE_OK, CONFIRM3693_H5_OPTIONS_OK, CONFIRM3693_H5_DOUBLE_CLICK_GUARD, CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST, CONFIRM3693_H5_CANCEL_KEEPS_FORM, CONFIRM3693_H5_CONFIRM_POST_ONCE, CONFIRM3693_H5_DIALOG_ERROR_SAFE, CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE, CONFIRM3693_WEAPP_CONFIRM_REQUIRED, CONFIRM3693_WEAPP_CANCEL_ZERO_POST, CONFIRM3693_WEAPP_CONFIRM_POST_EMPTY_BODY, CONFIRM3693_VITEST_EXIT}`；R2 `{CONFIRM3693_ESLINT_EXIT, CONFIRM3693_ESLINT_UNDEF, CONFIRM3693_REGRESSION_VITEST_EXIT, CONFIRM3693_H5_BUILD_EXIT, CONFIRM3693_WEAPP_BUILD_EXIT, CONFIRM3693_WEAPP_RAW_HTML_COUNT}`；R3 `{CONFIRM3693_DOC_UI, CONFIRM3693_DOC_FEATURES, CONFIRM3693_DOC_LIFECYCLE, CONFIRM3693_DOC_H5WEAPP, CONFIRM3693_DOC_OLD_DIRECT_REMOVED, CONFIRM3693_ENDPOINT_IN_REGISTRY}`。
- language：弹窗文案逐字断言「注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？」「确认注销账号」「确认注销」「取消」；弹窗异常错误「确认对话框打开失败，请重试」；既有「账号已注销」「注销前请确认」「存在进行中的订单，暂时无法注销」「存在未结清的账单，暂时无法注销」保持。
- derived values：计数 token 按精确次数（`CONFIRM3693_H5_CONFIRM_CALLS=1`、`CONFIRM3693_H5_CONFIRM_POST_ONCE=1` 等）；错误/提示文案匹配；`*_EXIT=0`、`*_UNDEF=0`、`*_RAW_HTML_COUNT=0`。
- title/section order：R1 先等待 `/users/me` 只读账号加载再交互；点击提交后先断言弹窗挂起期间 0 POST，再 resolve false 断言仍 0 POST 且表单保留，再 resolve true 断言恰好 1 POST；weapp 独立用例；弹窗异常用例独立渲染。
- derived：连点两次按钮在弹窗挂起期只调用 `dialog.confirm` 1 次；取消后再次点击可重新弹窗并提交。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3693` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit，`build` 匹配 `^1\.0\.[0-9a-f]{7,40}$`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3693.sh r1` | `docs/evidence/3693/R1-confirm-dialog-render.txt` | `CONFIRM3693_H5_RENDER_ERRORS=0` `CONFIRM3693_H5_CONFIRM_CALLS=1` `CONFIRM3693_H5_MESSAGE_OK=1` `CONFIRM3693_H5_OPTIONS_OK=1` `CONFIRM3693_H5_DOUBLE_CLICK_GUARD=1` `CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST=1` `CONFIRM3693_H5_CANCEL_KEEPS_FORM=1` `CONFIRM3693_H5_CONFIRM_POST_ONCE=1` `CONFIRM3693_H5_DIALOG_ERROR_SAFE=1` `CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE=1` `CONFIRM3693_WEAPP_CONFIRM_REQUIRED=1` `CONFIRM3693_WEAPP_CANCEL_ZERO_POST=1` `CONFIRM3693_WEAPP_CONFIRM_POST_EMPTY_BODY=1` `CONFIRM3693_VITEST_EXIT=0` | 同左 | 未弹确认/取消仍发请求/取消清表单/确认多发或 body 含禁字段/连点弹两次/文案或选项不符/弹窗异常未安全拦截/weapp 未要求确认或 body 非空/vitest 非 0 → 对应 token 非期望值即 FAIL | dev |
| R2 | `bash scripts/verify-3693.sh r2` | `docs/evidence/3693/R2-lint-build-regression.txt` | `CONFIRM3693_ESLINT_EXIT=0` `CONFIRM3693_ESLINT_UNDEF=0` `CONFIRM3693_REGRESSION_VITEST_EXIT=0` `CONFIRM3693_H5_BUILD_EXIT=0` `CONFIRM3693_WEAPP_BUILD_EXIT=0` `CONFIRM3693_WEAPP_RAW_HTML_COUNT=0` | 同左 | ESLint 失败或 `no-undef>0`；定向/回归 vitest 失败；H5/weapp 构建失败；wxml 命中原生 HTML 交互/媒体标签；跑全量套件触发 P20 `E_LOCAL_FULL_SUITE` | dev |
| R3 | `bash scripts/verify-3693.sh r3` | `docs/evidence/3693/R3-docs-sync.txt` | `CONFIRM3693_DOC_UI=1` `CONFIRM3693_DOC_FEATURES=1` `CONFIRM3693_DOC_LIFECYCLE=1` `CONFIRM3693_DOC_H5WEAPP=1` `CONFIRM3693_DOC_OLD_DIRECT_REMOVED=1` `CONFIRM3693_ENDPOINT_IN_REGISTRY=1` | 同左 | 任一文档缺二次确认新口径或残留「点击即确认并提交」/「一键提交」旧措辞或端点不在注册表 → 对应 token 为 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3693/R1-confirm-dialog-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3693/R2-lint-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3693/R3-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 需求 = Issue #3693「点击注销会直接注销，可能引起误操作，需增加二次确认」（#3614 人工验收反馈）；② 当前实现 = `frontend-mobile/src/pages/AccountCancel.jsx:247-270`（`handleSubmit` 无确认直接 `api.post('/user/account/cancel', body)`）；③ 跨端确认能力 = `frontend-mobile/src/platform/browser.js:150-164` 与 `frontend-mobile/src/platform/index.weapp.js:180-208` 的 `dialog.confirm(msg, opts)`（返回 Promise<boolean>），`AppDialog.jsx:297/315` 使用 `cancelText`/`confirmText`；④ 后端契约不变 = `backend/handlers/user_account_cancel.go`（#3168/#3614 字段可选化）与 `docs/spec/api/api.md` §2.4.2；⑤ UI/功能/运维/差异文档 = `docs/spec/ui/ui.md` §2.26、`docs/spec/features.md` §一.5、`docs/ops/account-lifecycle.md`「交互与契约修订」、`docs/cases/h5-weapp-differences.md` A34；⑥ 既有回归 = `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`、`account-cancel-3614.test.jsx`、`account-cancel-3630.test.jsx`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log -1 -- frontend-mobile/src/pages/AccountCancel.jsx`；`git grep -n 'dialog\.confirm\|CONFIRM3693_' origin/develop -- frontend-mobile/src/pages/AccountCancel.jsx`（应 0 命中）；若发现已有二次确认实现，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/account/cancel` | `backend/main.go:760` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行 | 只读引用：页面既有提交端点；本单不改路径/方法/权限组/请求体字段/响应 |
| `GET /api/users/me` | `backend/main.go:809` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行 | 只读引用：页面既有只读账号展示；本单不改响应结构 |

  `bash scripts/api-endpoint-check.sh --check tmp/plan-3693.md` 必须 `OK=14 UNKNOWN=0 TOTAL=14`（均为上述 2 条已知端点，重复引用逐行 OK）。
- **工具预检**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,code:js,ui" --files "..." --list` 输出见头部；页面 smoke 使用 vitest + jsdom + `@tarojs/components` → `src/taro-shim.js` + `@tarojs/taro` → `scripts/page-smoke/taro-stub.js`。**盲区**：jsdom 不执行真实微信原生 `Taro.showModal` / 真机渲染，R1 以 mock `dialog.confirm` 验证页面调用契约（H5/weapp 分支），R2 以 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；平台层 `dialog.confirm` 自身原生行为属既有 #2415/#2431 测试覆盖，不在本单改动；真机复测属部署侧验收，不在本单代码 gate 伪造。`diag-feasibility`/`fn-contract-check` 已读：不添加 console 诊断；`dialog.confirm` 返回 Promise<boolean>，`handleSubmit` 以 `=== true` 消费（不使用 Response 属性）。
- **损坏输入/异常拒绝规则**：`dialog.confirm` 返回非 `true`（false/undefined/关闭）一律视为取消，零请求且保留表单；`dialog.confirm` reject 时显式 `setFormError('确认对话框打开失败，请重试')`、零请求、按钮恢复；JS 接受合法布尔/异常，不得把 undefined 当确认。
- **数据初始化/执行顺序**：先更新四份文档（Core Update）→ 修改 `AccountCancel.jsx`（`confirmingRef` + `handleSubmit` 二次确认）→ 更新 3169/3614/3630 的 `confirm` mock 默认 resolve true → 新增 `account-cancel-3693.test.jsx` → 新增 `scripts/verify-3693.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3693.sh all` 生成 R1/R2/R3 产物 → 生成 `docs/evidence/3693/evidence.json` 与 `docs/evidence/3693/pre-ready-3693.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 二次确认形态 = 复用平台 `dialog.confirm`（跨端 H5 自绘/原生 `window.confirm`，weapp 原生/自绘）；文案固定「注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？」，标题「确认注销账号」，确认按钮「确认注销」，取消按钮「取消」；取消零请求、保留表单、再次点击可重开 | Architect（Issue #3693 + 既有平台 `dialog.confirm` 模式，如 Cart/OrderDetail/MyLeases） | 已锁定：只在确认 `=== true` 后提交；不恢复 #3614 已移除的逐字确认输入框/`confirm_text` | 如 Owner 要求不同文案/确认方式（如输入文本）→ 另立 Issue/`root_cause: plan_gap`，不在本单擅自扩张 |
| D2 不改后端/API/DB/权限/页面入口/只读账号/密码框平台差异（A34）；`docs/spec/api/api.md` 不改 | Architect（纯前端二次确认） | 已锁定：`## Out of Scope` 显式排除后端、端点契约、UI 文案区/错误映射/成功流程、其他页面 | 开工发现后端也要求二次确认字段 → 按 plan_stale 回 Architect |
| D3 严格 `=== true` 才确认；`dialog.confirm` 抛错显式顶部错误且零请求；`confirmingRef` 守卫连点仅弹 1 次、不发重复请求；确认前不 `resetFeedback`/不清密码 | Architect（防误操作 + 不静默） | 已锁定：R1 覆盖取消/确认/异常/连点及旧直接提交负例 | 若实现需放宽 undefined 为确认 → 违反防误操作，拒绝 |
| D4 既有 3169/3614/3630 测试只更新 `confirm` mock 默认 resolve true，不删除任何既有断言；新增独立 3693 测试；R2 跑四份定向回归（不跑全量套件） | Architect | 已锁定：被翻转断言仅 mock 配合新交互；全量回归由批次 gate 承担 | 既有断言失败 → 核对是否本单引入，不改既有断言语义 |
| D5 核心文档四份按 `## Core Update` 先改（ui/features/lifecycle/h5-weapp）；`docs/spec/api/api.md` 不改；无新平台差异（A34 保持密码框差异，仅去掉「即确认并提交」旧措辞） | Architect | 已锁定：R3 静态断言新旧措辞与端点 | 若文档措辞与实现冲突 → 回 Architect 更新计划 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤（`SKIP:CHECK_NOT_SELECTED`）；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `diag-feasibility` / `fn-contract-check` | Architect | 已登记；无未知业务标签 | 无 |
| D7 证据 runner 按 #3046 契约：`scripts/verify-3693.sh` `source scripts/verify-lib.sh`，产物写 `docs/evidence/3693/R*.txt`（非 tmp），首行 provenance 末行 `RESULT: PASS`，重命令经 `heavy-run.sh --scope host`；`docs/evidence/3693/plan.md`、`evidence.json`、`pre-ready-3693.json` 持久化并在 Files 列出 | Architect | 已锁定：Evidence Contract / Artifact Provenance / Files 均按此声明 | 对账失败按 `verify_lib_finish` 返回 FAIL，不放行 |

## Out of Scope

- 不恢复#3614 已移除的逐字确认输入框、`confirm_text` 请求字段、`confirmError` 节点；不改 `POST /api/user/account/cancel` 请求/响应/错误码。
- 不改后端任何代码（`backend/` 无 diff）：不改 `user_account_cancel.go`、IAM 调用/频控/锁定/软删/核身批次作废/审计、模型、数据库/migration。
- 不改 `AccountCancel.jsx` 的页面布局/块级容器（#3630 已修）、只读账号展示/脱敏、确认提示文案、密码框平台显隐（A34）、错误映射（40002/40921/40922/40923/42900/42300/40924/40303/50000）、阻断卡片/跳转路由、倒计时/终态、`body` 构造与成功清会话逻辑（仅在其前增加一次确认）。
- 不改 `docs/spec/api/api.md`、`docs/cases/profile.md`、`docs/cases/membership.md`；不新增平台差异条目（A34 只修正旧措辞）。
- 不改 `account-cancel-entry-3612.test.jsx`、其他页面/PC 端；不改 `scripts/verify-*` 既有共享工具或平台 `dialog` 实现。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready；全量回归由批次 gate 承担；analyze 阶段不运行任何重命令。

### Workload

- Size: S
- Basis: 1 个实现文件（`AccountCancel.jsx`）+ 1 个新增测试 + 3 个既有测试 mock 更新 + 1 个新 runner + 4 份文档；3 条证据行；无后端/API/DB/migration；无外部依赖
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3693.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx`
- `scripts/verify-3693.sh`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/ops/account-lifecycle.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/evidence/3693/plan.md`
- `docs/evidence/3693/R1-confirm-dialog-render.txt`
- `docs/evidence/3693/R2-lint-build-regression.txt`
- `docs/evidence/3693/R3-docs-sync.txt`
- `docs/evidence/3693/evidence.json`
- `docs/evidence/3693/pre-ready-3693.json`

*Model: DeepSeek V4.1 Flash 1214*

