## Accepted Plan (Rev 2)

Issue: #3614 — 【bug】顾客注销账号失败。显示必须需要填写账号、密码。应改为不需要。
Checks-Index: v1

Tags: bug, code:go, code:js, api-contract, ui

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,bug,code:go,code:js,ui" --files "backend/handlers/user_account_cancel.go,backend/handlers/user_account_cancel_test.go,backend/handlers/user_account_cancel_3614_test.go,frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx,scripts/verify-3614.sh,docs/cases/h5-weapp-differences.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md,docs/ops/account-lifecycle.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`（baseline 三项齐全，cap 后保留 5 个）。
> `WARN:CHECK_UNKNOWN_TAG status:accepted` 为状态标签、不派生检查模块，登记不忽略。
> `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,multi-node-collaboration.md`：按「未选中即不打开」执行内联最小步骤并登记：
>   - `SKIP:CHECK_NOT_SELECTED reachability` → 内联替代：既有入口（设置页 `account-cancel-entry` → `/account-cancel` / `pages-weapp/account-cancel/index`）保持不变；本单移除确认输入、增加只读账号展示、按平台保留或隐藏密码框；R3/R4 以真实 `render(`/`fireEvent` 断言入口后的提交行为。
>   - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` → 内联替代：§3 角色×状态流程表 + R3/R4 真实 `render(`/`fireEvent` 断言（H5 与 weapp 分支、阻断/错误/成功态）。
>   - `SKIP:CHECK_NOT_SELECTED silent-error-check` → 内联替代：仅删除「逐字确认」与「无微信绑定必填密码」拦截；40921/40922/40923/40924/40303/42300/42900/50000 映射保持可见，R2/R4 覆盖。
>   - `SKIP:CHECK_NOT_SELECTED contract-check` → 内联替代：§1 后端契约核对（省略字段仍 200；显式非法 `confirm_text`/`password` 仍 40002/40923/42300/42900 且零写入），R1/R2 覆盖。
>   - `SKIP:CHECK_NOT_SELECTED core-doc-check` → 内联替代：核心文档与 h5-weapp 差异文档冲突登记为 `[Core Update Required]`，见 `## Core Update`。
>   - `SKIP:CHECK_NOT_SELECTED render-smoke-check` → 内联替代：R3/R4 均为 `@testing-library` 真实 `render(`/`fireEvent` 断言。
>   - 其余 dropped 模块与本次「注销页交互修订 + 可选字段校验」无交集，不适用。
> - `frontend-diag`：本单不是 JS runtime 报错（无 ReferenceError/TypeError/白屏），根因由源码与 Owner Decision 直接定位（旧前端强制逐字确认；旧后端无条件要求 `confirm_text` 与无微信绑定必填 `password`），无需用户 Console 截图。
> - 本轮 `/analyze` 只读：`gh` / `git` / `grep` / `sed` / `bash ~/.config/opencode/scripts/select-checks.sh` / `bash scripts/api-endpoint-check.sh --extract` / `bash ~/.config/opencode/scripts/plan-lint.sh`。**未运行** `go build/test`、`npm build/smoke`、`make`、全量 pre-ready，未创建 worktree。运行期/渲染/构建证据全部由 `/work` 在 heavy 结点生成。

> Owner Decision 权威：本 Rev 2 严格按 Issue 评论 #2（2026-12-18 `## Owner Decision — 注销交互修订`）修订 Rev 1，覆盖其全部 7 条交互/契约/文档/测试要求；重复单 #3615 已关闭，本单为唯一跟踪单。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单及 `docs/spec/api/api.md` §2.4.2–§2.4.4、`docs/spec/features.md` 个人中心、`docs/spec/ui/ui.md` §2.26、`docs/ops/account-lifecycle.md`「自助注销」和 `docs/cases/h5-weapp-differences.md`。现有文档仍声明「必须逐字输入『注销账号』」「无微信绑定缺密码 40002」「注销页两个输入框」，且 H5/weapp 差异未登记；本计划标记 `[Core Update Required]`，先按 `## Core Update` 更新五份文档，再改代码与测试。

## 0. 任务真实性核对（只读，baseline `origin/develop`）

| # | 核对项 | 实测 | 结论 |
|---|--------|------|------|
| 1 | 需求是否变更 | 最新评论 #2 为 Owner Decision（2026-12-18），明确要求 Rev 2 方案，本单处于 `accepted + needMore` | 需求有效：按 Owner Decision 修订计划，先出 Rev 2 再实施 |
| 2 | 重复单 | #3615 与 #3614 重复，Owner 已关闭 #3615；本单为唯一跟踪单 | 本单处理 #3614，不改 #3615 |
| 3 | 前端当前强制输入 | `frontend-mobile/src/pages/AccountCancel.jsx:102-105` 有 `confirmText`/`password` 状态；`:220-224` 客户端逐字校验 `trimmed !== '注销账号'` 不发请求；`:278-312` 渲染逐字确认 `Input` 与登录密码 `Input`（weapp 也渲染密码框） | 正是用户所见「必须填写账号、密码」的 UI 来源；需去掉确认输入、按平台处理密码框、增加只读账号展示 |
| 4 | 后端当前必填校验 | `backend/handlers/user_account_cancel.go:225-229` 无条件要求 `confirm_text == '注销账号'`；`:317-320` 无微信绑定时要求 `password` 非空（40002） | 前后端同时阻塞空字段注销 |
| 5 | 账号手机号来源 | `GET /api/users/me`（`backend/main.go:809`，`userOptionalAuth`）→ `GetCurrentUser`（`backend/handlers/user_staff.go:1891`）返回 `data.phone`（另有 `email`/`username`/`name`/`id`；本地无 users 行的影子分支只回 `id` 等、无 `phone`） | 可读取当前登录用户手机号；无手机号/加载失败时须回退展示账号标识与提示；手机号只展示、不提交，后端始终按 JWT `iam_sub` 定位 |
| 6 | 既有注销成功/失败语义 | `backend/handlers/user_account_cancel_test.go` 覆盖成功、40921/40922、40923、40924、40303、50000；`auth_attempt_throttle_test.go`（#3214）与 `auth_lockout_3270_test.go`（#3270）覆盖 42900/42300 | 本单只去掉「账号/密码必填」，其余语义与文案全部保留并回归 |
| 7 | 微信绑定免密既有语义 | `user_account_cancel.go:307-347`：有微信绑定可免密码；`ResolveUserOpenid` 失败仍 502；唯一一次 IAM 终态写 + token 吊销不变 | 免密要求扩大到所有顾客账户；有微信绑定时仍解绑并 `wx_unbound=true` |
| 8 | 已注册端点 | `POST /api/user/account/cancel`（`backend/main.go:760`）与 `GET /api/users/me`（`backend/main.go:809`）均存在于 `bash scripts/api-endpoint-check.sh --extract` | 端点存在；本单不改路由/方法/权限组，仅新增前端读取 `/users/me` |
| 9 | H5/weapp 差异登记现状 | `docs/cases/h5-weapp-differences.md` 已有 A1–A33，无注销密码框差异条目 | 必须先登记 A34（H5 保留密码框 / 小程序不显示密码框）再实现 |
| 10 | 文档现状 | `docs/spec/api/api.md:924-955` 写 `confirm_text` 必填、无绑定缺 `password` 40002；`docs/spec/features.md:54` 写「二次确认文本 + 密码/微信身份校验」；`docs/spec/ui/ui.md:2071-2076` 写两个输入框；`docs/ops/account-lifecycle.md:89+` 未声明免填写形态 | 需 Core Update 五份文档 |

## 1. 变更设计（实现前锁定）

### 1.0 先文档（[Core Update Required]）

按 `## Core Update` 先更新五份文档（含 `docs/cases/h5-weapp-differences.md`），锁定：注销页不再有逐字确认输入框；只读展示当前账号手机号/标识与确认文案；H5 保留可选登录密码框、weapp 不显示密码框（A34）；后端 `confirm_text`/`password` 均改为可选，`confirm_text` 非空不匹配仍 40002，`password` 非空仍校验/频控/锁定；无强制密码门槛。再改代码与测试。

### 1.1 后端：`backend/handlers/user_account_cancel.go`

1. 请求体保持 JSON 解析（`{}` 合法）；字段 `ConfirmText` / `Password` 保留以兼容旧客户端，但**不再必填**。
2. 第 4 步确认文本改为可选校验：
   ```go
   // 4. Optional confirmation text: clients may omit it ({}); if provided
   // non-empty it must still match exactly.
   if v := strings.TrimSpace(req.ConfirmText); v != "" && v != accountCancelConfirmText {
       c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请输入「注销账号」以确认"})
       return
   }
   ```
3. 删除第 9 步「`password == "" && openid == ""` → 40002 请输入登录密码以确认注销」分支；`password` 仅当非空时走 `VerifyPassword`（错误 → 40923；IAM 锁定 → 42300；频控 → 42900，行为与 #3214/#3270 一致）。
4. 保留 `ResolveUserOpenid(iamSub)`（用于 `wx_unbound`/审计摘要；传输失败仍 502，不得降级为「无绑定」）、唯一一次 IAM 终态写、写后复核、本地事务（软删 + 待处理核身批次 rejected + `SELF_CANCEL` 审计）。`details.has_credential` 仍表示「本次是否真的校验过密码」，无密码提交为 `false`。
5. 更新文件顶部注释与步骤注释（执行顺序：鉴权 → 员工守卫 → 请求体 → 可选 `confirm_text` → 载入本地行 → 订单/账单阻断 → 可选 `password` 频控/校验 → 唯一一次 IAM 终态写 → 本地事务）。

### 1.2 前端：`frontend-mobile/src/pages/AccountCancel.jsx`（H5 与 weapp 共享 jsx）

1. 删除逐字确认输入框与相关状态/错误/JSX（`confirmText`、`confirmError`、`account-cancel-confirm-input`、`account-cancel-confirm-error` 以及「请输入『注销账号』以确认」文案），提交 body 不再包含 `confirm_text`。
2. 新增只读账号展示（不改提交、不参与后端定位）：
   - 页面挂载时调用 `api.get('/users/me')` 读取 `res.data.phone`（`api.get` 保留完整 envelope；须兼容失败/返回 `[]`/非 20000 的情况），只读展示（`Text`/`View`，**不是** `Input`），并带 `data-testid="account-cancel-readonly-account"`。
   - 手机号脱敏展示：11 位手机号显示为 `138****8926`（首 3 尾 4，中间 `****`）；其他长度按安全脱敏（至少隐藏中部）或回退展示账号标识。
   - 确认文案（`data-testid="account-cancel-confirm-hint"`）：
     - 有手机号：`将注销手机号 ${maskedPhone} 绑定的账号，注销后不可恢复`；
     - 无手机号（或 `/users/me` 失败）：展示当前登录账号标识（优先 `email` → `username` → `name` → `id`，均无则 `当前登录账号`）并给出明确提示：`未获取到手机号，将注销当前登录账号 ${identifier}，注销后不可恢复`；加载中可短暂显示 `正在获取当前账号...`，失败/无手机号不得阻断注销。
   - 手机号、账号标识只展示、**绝不写入提交 body**；注销目标始终只取后端 JWT `iam_sub`。
3. 密码框按平台分支：
   - H5（`!env.isMiniProgram`）：保留登录密码输入框（`data-testid="account-cancel-password-input"`，占位「登录密码（微信登录账户可留空）」，可选；H5 渲染 `type="password"` 遮罩，weapp 分支不渲染该控件）。密码非空时才在 body 中携带 `password`；留空时 body 为 `{}`。
   - weapp（`env.isMiniProgram`）：**不渲染密码输入框**，页面只保留 4 条影响说明 + 只读手机号/确认提示 + 48px「注销账号」按钮；点击即提交 `{}`，不得因小程序注册用户无密码/不知道密码形成死胡同。
4. `handleSubmit`：不再做逐字确认校验；`if (submitting || terminal || cooldown > 0) return` 后直接提交；body 构造为 `{}`（仅 H5 且密码非空时 `{ password }`），不包含 `phone`/`account`/`confirm_text`；成功路径保持 `clearSession()` + `dialog.toast('账号已注销')` + 延迟 `navigation.resetToHome()`。
5. 错误映射保持：40002 落顶部 `formError`（防御性，UI 不再产生该字段错误，输入框已移除）；40923 在 H5 落密码框下行内错误（`passwordError`，无密码框分支落顶部 `formError`）；40921/40922 阻断列表 + 跳转按钮不变；42900/42300 倒计时不变（防御性）；40924/40303 终态禁用；50000/502 顶部可重试。删除对已移除确认字段的错误分支赋值。
6. 跨端仍只用 Taro `View/Text/ScrollView/Button/Input`（仅 H5 渲染密码 `Input`），不引入原生 HTML 交互标签；保留 `getInputValue` 仅用于 H5 密码输入。更新顶部注释（#3614：无逐字确认输入；只读账号展示；H5 保留可选密码框、weapp 无密码框；`confirm_text`/`password` 后端均可选）。

### 1.3 后端测试

1. 新增 `backend/handlers/user_account_cancel_3614_test.go`（走真实路由 `POST /api/user/account/cancel` + `testfixtures.SetupTestDB` + 既有有状态假 IAM `newFakeCancelIAM3168` / helpers，输出 `#3614` token）：
   - `TestAccountCancelNoRequiredFields3614`：两个独立夹具（避免同一用户先删）：① 普通顾客（无微信绑定，`openid=""`、`bindings=0`）请求体 `{}` → 200/20000；② 带微信绑定顾客（`openid="wx-openid-3614"`、`bindings=1`）请求体 `{}` → 200/20000 且 `wx_unbound=true`、`bindings=0`。两组均断言本地软删 `deleted_at` 非空且 `status='deleted'`、IAM 终态写 1 次（终态 deleted、token_version 自增、bindings 清空）、审计 `has_credential=false`；无绑定组 `wx_unbound=false`。token：`R1_HTTP=200` / `R1_CODE=20000` / `R1_LOCAL_DELETED=1` / `R1_IAM_WRITES=1` / `R1_AUDIT_HAS_CREDENTIAL=0` / `R1_WX_UNBOUND_NO_BINDING=0` / `R1_WX_UNBOUND_BOUND=1` / `R1_BINDINGS_AFTER=0` / `R1_IAM_FINAL_STATUS=1` / `R1_OK=1`。
   - `TestAccountCancelOptionalFieldValidation3614`：四个独立夹具/独立负例：① 显式 `{"confirm_text":"注销"}`（无 password）→ 400/40002；② 显式 `{"password":"wrong"}`（无 `confirm_text`；假 IAM 返回 401）→ 409/40923；③ `{"password":"pw"}`（假 IAM 返回 423、复用 #3270 throttle 夹具隔离）→ 423/42300 且 `Retry-After` 与 `retry_after_seconds` 保留；④ `{"password":"pw"}` 连续失败达阈值（`installAuthThrottle3214` AccountMax=1，第二次请求；或等价独立夹具）→ 429/42900。四例均断言本地零变更、零 IAM 写。token：`R2_MISMATCH_HTTP=400` / `R2_MISMATCH_CODE=40002` / `R2_WRONG_PASSWORD_HTTP=409` / `R2_WRONG_PASSWORD_CODE=40923` / `R2_LOCKED_HTTP=423` / `R2_LOCKED_CODE=42300` / `R2_THROTTLE_HTTP=429` / `R2_THROTTLE_CODE=42900` / `R2_ZERO_WRITES=1` / `R2_OK=1`。
2. 修改既有 `backend/handlers/user_account_cancel_test.go` 的 `TestAccountCancelConfirmAndPassword3168`（被翻转的既有断言）：删除旧期望「`{}` → 400/40002」「`{"confirm_text":"注销账号"}` 无绑定缺密码 → 400/40002」；该用例只保留两个负例（非空错误 `confirm_text="注销"` → 400/40002；显式错误密码 → 409/40923）并使用独立夹具避免相互影响；无字段成功语义由新 `TestAccountCancelNoRequiredFields3614` 断言。其余既有函数（Success/ActiveOrders/UnsettledBills/WxBoundNoPassword/IAMTerminalFailure/IAMForbidden/LocalWriteFailure/ReregisterPrecondition）保持通过，不改语义；#3214/#3270 既有测试保持通过（其请求携带 `confirm_text`/`password`，不受可选化影响）。

### 1.4 前端测试

1. 修改 `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`（被翻转的既有断言）：更新 `h.request` mock 为按 URL/method 分发（`GET /api/users/me` 返回含 `phone` 的 20000 envelope；`POST /api/user/account/cancel` 返回各用例响应），并把请求计数限定到取消 POST；删除「两个输入框都存在」「逐字确认客户端拦截」「空/不匹配确认文本 0 请求」旧断言，改为：`account-cancel-confirm-input` 不存在（`queryByTestId(...) === null`）、只读手机号/确认提示可见、H5 密码框仍存在且 `type="password"`、直接点击提交即触发取消 POST；保留并适配 40921/40922 阻断、40923 H5 行内密码错误、42900/42300 倒计时、40924/40303 终态、50000 可重试、成功清会话/toast/回首页。
2. 新增 `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`（复用 #3169 的 platform mock / `MemoryRouter` / `safeRender` 模式；`env.isMiniProgram` 为可切换对象以便同文件测两端；真实 `render(` + `fireEvent` + `screen` + `waitFor`）：
   - `AC3614-H5`（H5 分支）：4 条 `NOTICE_ITEMS` 可见；`account-cancel-confirm-input` 不存在；只读账号区域展示脱敏手机号 `138****8926`；确认文案 `将注销手机号 138****8926 绑定的账号，注销后不可恢复` 可见；`account-cancel-password-input` 存在且 `type="password"`、48px/margin 0 提交按钮存在；不输入密码直接点击提交 → `h.request` 对 `/api/user/account/cancel` 的 POST 请求 恰好 1 次、body 解析为 `{}` 且不含 `phone`/`account`/`confirm_text`；mock 200/20000 后清空全部会话键、`dialog.toast('账号已注销')` 1 次、800ms 后 `navigation.resetToHome` 1 次；另测 `/users/me` 失败或无 `phone` 时显示当前账号标识 + 未获取到手机号提示且仍可提交；同文件内联复刻修前 `PriorForm`（渲染两个输入且空值时拦截请求）作为可证伪负例（确认输入存在、空值点击 `request` 调用 0 次）。
   - `AC3614-WEAPP`（`env.isMiniProgram=true`）：无 `account-cancel-confirm-input`、**无 `account-cancel-password-input`**；只读脱敏手机号与确认文案可见；点击 `account-cancel-submit` → `/api/user/account/cancel` 的 POST 请求 1 次、body 为 `{}`、mock 200/20000 后成功流程（清会话/toast/回首页）；`renderErrors=0`。
   - `AC3614-STATE`（无输入直接提交的阻断/错误态，H5 与 weapp 均适用）：40921 渲染订单 + 状态中文 + 跳转 `/my-leases`；40922 渲染账单 + `¥12.00` + 跳转 `/order/:id`；40924/40303 终态禁用不可重试；50000 顶部错误可重试；40923 在 H5 落密码框行内错误、weapp 无密码框时落顶部错误（防御性）。
   - token 经 `console.info` 输出：`R3_H5_RENDER_ERRORS=0` / `R3_H5_CONFIRM_INPUT_ABSENT=1` / `R3_H5_PASSWORD_INPUT_PRESENT=1` / `R3_H5_MASKED_PHONE_VISIBLE=1` / `R3_H5_CONFIRM_HINT_VISIBLE=1` / `R3_H5_NO_PHONE_FALLBACK=1` / `R3_H5_NOTICE_ITEMS=4` / `R3_H5_SUBMIT_HEIGHT=48` / `R3_H5_REQUEST_ON_CLICK=1` / `R3_H5_BODY_NO_FORBIDDEN_FIELDS=1` / `R3_H5_TOKEN_CLEARED=1` / `R3_H5_TOAST_CALLS=1` / `R3_H5_HOME_RESET_CALLS=1` / `R3_H5_PRIOR_FORM_NEGATIVE=1`；`R4_WEAPP_RENDER_ERRORS=0` / `R4_WEAPP_CONFIRM_INPUT_ABSENT=1` / `R4_WEAPP_PASSWORD_INPUT_ABSENT=1` / `R4_WEAPP_MASKED_PHONE_VISIBLE=1` / `R4_WEAPP_SUBMIT_BODY_EMPTY=1` / `R4_WEAPP_SUCCESS=1` / `R4_ORDERS_RENDERED=1` / `R4_ORDER_JUMP=1` / `R4_BILLS_RENDERED=1` / `R4_BILL_JUMP=1` / `R4_FORBIDDEN_NO_RETRY=1` / `R4_SERVER_ERROR_RETRY=1`。

### 1.5 证据 runner：`scripts/verify-3614.sh`

- source `scripts/verify-lib.sh`；首行 `verify_lib_provenance 3614`（dirty 仅统计产品代码，排除 `docs/evidence/3614` 与 `tmp`），末行 `verify_lib_finish 3614` 对账并回写 `RESULT: PASS|FAIL`；支持 `r1..r6` 与 `all`；重命令逐条经 `heavy-run.sh --scope host`；产物只写 `docs/evidence/3614/R*.txt`。
- `r1`：`cd backend && go test ./handlers -run '^TestAccountCancelNoRequiredFields3614$' -count=1 -v`（一次性测试库环境，与 #3168 同口径），提取 R1 tokens。
- `r2`：`cd backend && go test ./handlers -run '^TestAccountCancelOptionalFieldValidation3614$' -count=1 -v`，提取 R2 tokens。
- `r3`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/account-cancel-3614.test.jsx -t AC3614-H5`，提取 R3 tokens + `R3_VITEST_EXIT`（0/1）。
- `r4`：Node 22 同测试文件依次 `-t AC3614-WEAPP` 与 `-t AC3614-STATE`（合并日志），提取 R4 tokens + `R4_VITEST_EXIT`（0/1）。
- `r5`：Node 22：ESLint（`src/pages/AccountCancel.jsx`，`no-undef=0`）+ 定向 vitest（`account-cancel-3614.test.jsx` 与更新后的 `account-cancel-3169.test.jsx`，含真实 `render(`/`fireEvent` 回归）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生 HTML 交互标签探针。
- `r6`：静态断言五份文档新口径（`grep -F`）且旧「必填确认文本/缺密码 40002/两个输入框」措辞已移除，`GET /api/users/me` 与 `POST /api/user/account/cancel` 均在端点注册表；提取 R6 tokens。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/h5-weapp-differences.md` §2 可被接受差异清单（新增 A34） | A1–A33，无注销密码框差异条目 | 新增 A34：注销账号页密码框（#3614）——H5 保留可选登录密码输入框（占位「登录密码（微信登录账户可留空）」）做额外二次确认；weapp 不显示密码输入框，避免小程序注册用户无用户可感知密码/不知道密码形成注销死胡同；两端均无逐字确认输入框、均只读展示脱敏手机号 + 确认提示、点击按钮即确认并提交（weapp `{}`，H5 可带可选 password）；判定依据 Owner Decision 2026-12-18 | AGENTS 强制同步要求；H5/weapp 差异必须先登记再实现 |
| `docs/spec/ui/ui.md` §2.26 我的 → 设置 → 注销账号 | 「二次确认字段」表列逐字确认输入框 + 登录密码输入框（两端恒定）；密码必填条件 = 无微信绑定；错误行内映射写死旧口径 | 删除逐字确认输入框行；改为只读账号展示行（`GET /api/users/me` 的 `phone` 脱敏展示如 `138****8926`，无手机号展示账号标识并提示；确认文案「将注销手机号 138****8926 绑定的账号，注销后不可恢复」；只展示不提交）；密码框行改为 H5 可选展示、weapp 不渲染（引用 `docs/cases/h5-weapp-differences.md` A34）；提交 body 不含 phone/account/confirm_text；40002 改顶部防御性；40923 H5 密码框行内、weapp 顶部；其余 40921/40922/42900/42300/40924/40303/50000 保持 | UI 规格须反映真实控件（可达性）与平台差异，不留必填输入描述 |
| `docs/spec/api/api.md` §2.4.2–§2.4.4 顾客自助注销 | 写 `confirm_text` 必须逐字等于「注销账号」；无微信绑定缺 `password` → 400/40002；请求示例必含 `confirm_text` | §2.4.2 请求示例改 `{}`（字段均可选）；表格注明 `confirm_text` 可选、非空时必须等于「注销账号」；`password` 对所有账户可选、非空时走 IAM 密码校验（40923/42300/42900 仅在携带时可能返回）；删除「无微信绑定的账户缺 password → 40002」错误行；请求体不可解析或 `confirm_text` 非空且不匹配 → 40002；§2.4.3/§2.4.4 注明仅携带 `password` 时参与频控与锁定映射；成功响应不变；`wx_unbound` 仅表达是否解绑微信绑定 | #3614 + Owner Decision：顾客注销不要求填写确认文本/密码；核心 API 文档须与前后端契约同批对齐 |
| `docs/spec/features.md` §一.5 个人中心「账号注销」 | 「二次确认文本 + 密码/微信身份校验」 | 改为「独立确认页点击『注销账号』一键提交（无逐字确认输入；只读展示当前账号手机号/确认提示；H5 保留可选密码框、小程序不显示密码框；兼容旧客户端可选字段）」；保留 IAM 终态/解绑/旧 token 失效/订单账单阻断描述 | 核心功能文档与新交互一致 |
| `docs/ops/account-lifecycle.md` 「自助注销（#3168 / S1）」 | 未声明免填写形态与只读账号展示 | 增补 #3614 条目：不要求确认文本与密码；`POST /api/user/account/cancel` 请求 `{}` 可直接注销（有微信绑定仍解绑并 `wx_unbound=true`）；`confirm_text` 非空不匹配仍 40002、`password` 非空仍校验/频控/锁定；页面只读展示掩码手机号（来自 `GET /api/users/me`，不提交、不参与定位，目标只取 JWT `iam_sub`）；H5 保留可选密码框、小程序不显示密码框（见 h5-weapp-differences A34）；其余终态/审计/阻断语义不变 | 运维与接口语义文档同步 |

## 被翻转的既有断言

- `backend/handlers/user_account_cancel_test.go:490-528`（`TestAccountCancelConfirmAndPassword3168`）：旧断言 `{}` 缺 `confirm_text` → 400/40002、`{"confirm_text":"注销账号"}` 无绑定缺 `password` → 400/40002；新期望：`{}` 无任何字段 → 200/20000（新测试 `TestAccountCancelNoRequiredFields3614`），非空错误 `confirm_text` 仍 40002、显式错误 `password` 仍 40923（新测试 `TestAccountCancelOptionalFieldValidation3614`）；旧测试仅保留两个负例独立夹具。依据：#3614 Owner Decision 2026-12-18 第 5 条。
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:190-220`（R2）：旧断言逐字确认输入框与密码框都存在；新期望：确认输入框不存在、只读脱敏手机号+确认提示可见、H5 密码框存在且 `type="password"`。依据：Owner Decision 第 1/2/4 条。
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:225-248`（R3）：旧断言逐字不匹配不发请求、匹配后才请求；新期望：无逐字确认输入、无需任何输入点击一次提交、body 无 `confirm_text`/`phone`/`account`；旧拦截测试移除/由 `PriorForm` 负例证伪。依据：Owner Decision 第 1/3/4 条。
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:250-346`（R4/R5/R6）：旧用例提交前先填确认文本（部分填密码）；新期望：阻断/成功/错误态直接点击提交（H5 仅 40923/429 场景按需填密码，weapp 无密码框）；mock 需按 `GET /api/users/me` 与 `POST /api/user/account/cancel` 分发。依据：Owner Decision 第 3/4/7 条。
- `docs/cases/h5-weapp-differences.md`（无旧条目）：新增 A34 允许差异（H5 保留密码框 / weapp 无密码框），依据 Owner Decision 第 4 条。
- `docs/spec/api/api.md:924-930,954-955`、`docs/spec/features.md:54`、`docs/spec/ui/ui.md:2071-2076`、`docs/ops/account-lifecycle.md`：旧文档要求必填确认文本/密码、两端两个输入框；新文档改为可选/无确认输入/只读手机号/H5-weapp 差异。依据：#3614 + Owner Decision + `## Core Update`。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客注销页要求填写「注销账号」与登录密码，不填写无法注销 | 顾客在 `/account-cancel` 页直接点「注销账号」 | `AccountCancel.jsx` 保留 `confirmText` 客户端逐字校验且 weapp 也渲染密码框 | #3169 测试只验证「必填/拦截」正向，没有验证「无输入可提交」与 weapp 无密码框 | weapp 共享同一 `AccountCancel.jsx`；H5 同源 | 前端删除逐字确认输入与本地校验，按平台分支密码框 | R3/R4：`render(` 后断言确认输入缺失 + H5 密码框存在/weapp 缺失 + 点击 1 次发请求 + body 无禁用字段；负例 `PriorForm` 必红 | 新增 R3/R4 渲染证据 + 页面测试 |
| 页面未展示当前账号手机号/确认提示，用户不知将注销哪个账号 | 打开注销页 | 旧实现无只读账号展示，无 `/users/me` 读取 | 无任何断言校验手机号脱敏与提示文案 | H5 与 weapp 共享页 | 前端挂载读 `GET /api/users/me`，只读展示掩码手机号 + 确认文案，失败/无手机号回退标识+提示且不阻断 | R3/R4 断言 `138****8926` 与确认文案可见、无手机号回退仍可提交、body 不含 phone/account | R3/R4 双分支夹具 + 负例断言 |
| 即使前端去掉输入框，后端仍要求 `confirm_text`/无微信绑定必填 `password` 返回 40002 | 顾客无字段请求 `{}` 调 `POST /api/user/account/cancel` | `user_account_cancel.go` 无条件校验 `confirm_text` 与非微信绑定 `password` | 既有 R4 仅测试必填失败，未测试空字段成功 | 所有无微信绑定顾客（含手机号/邮箱注册） | 后端把两字段改为可选（非空才校验） | R1 无字段成功 200/20000（绑定/未绑定两组）+ R2 显式错误仍 40002/40923/42300/42900 + 零写入 | R1/R2 正反成对证据 |
| 修复后把 IAM 解绑/终态/token 吊销一并删掉，注销变「假成功」 | 无字段请求成功路径 | 误删步骤 10/11 或改写 IAM 请求 | 仅断言 HTTP 200 无法发现 IAM 未终态 | 所有注销成功路径 | 保持唯一一次 IAM 终态写（终态+空 openid+随机密码）与本地事务不动 | R1：IAM 生效写 1 次、终态 deleted、token_version>0、bindings=0、本地软删与审计 | 复用既有 R1 语义断言 + 新 R1 无字段夹具 |
| 错误密码/错误确认文本被静默接受，安全回归 | 旧客户端仍传 `password='wrong'` 或 `confirm_text='注销'` | 把「可选」误实现为「完全忽略」 | 只测空字段成功会漏掉非法非空值 | 旧客户端兼容路径、频控/锁定入口 | 仅空值放行；非空 `confirm_text` 不匹配 40002、非空 `password` 仍 VerifyPassword 40923/42300/42900 | R2 显式错误 40002/40923/42300/42900 零写入；既有 #3214/#3270 回归保持 | R2 负例 + 既有 throttle/lockout 回归 |
| 微信绑定账户解绑与 `wx_unbound` 响应退化 | 有微信绑定顾客提交 `{}` | 删除密码分支时误删 `ResolveUserOpenid` 或 `wx_unbound` 判定 | 仅测无绑定夹具漏掉绑定路径 | 有微信绑定顾客、审计摘要 | 保留 `ResolveUserOpenid`/空 openid 解绑/审计摘要，仅去掉「无绑定必填密码」判断 | R1 绑定组断言 200/20000、`wx_unbound=true`、bindings 清空、审计 has_credential=false；无绑定组 `wx_unbound=false` | R1 双夹具（绑定/未绑定） |
| H5/小程序注销交互差异未登记即实现，形成未登记平台差异 | 同一 `AccountCancel.jsx` 按 `env.isMiniProgram` 分支密码框 | 直接写平台分支但未更新权威差异清单 | 既有测试只测 H5 单端 | H5 与 weapp 两端 | 先更新 `docs/cases/h5-weapp-differences.md` A34，再实现分支并双端渲染测试 | R6 断言 A34 已登记；R3 H5 有密码框 / R4 weapp 无密码框 | R6 文档断言 + R3/R4 双端夹具 |
| 前端错误/阻断态因删字段被连带删掉（40921/40922/40924/50000） | 顾客有进行中订单/未结清账单/IAM 拒绝 | 重写页面时整块删除过多 | 新测试只测成功路径不覆盖错误态 | 阻断跳转、终态禁用、可重试错误 | 保留全部错误映射与阻断/终态控件，仅移除确认输入相关行内错误并适配 H5 密码行内/weapp 顶部 | R4：真实 `render(` + `fireEvent` 断言阻断渲染/跳转、终态禁用、500 可重试 | R4 + 更新后的 3169 用例全覆盖 |
| 文档仍写「必须逐字确认 + 密码必填」或缺少平台差异，后续实现/验收按旧文回退 | 后续开发者/审计读旧 api/ui/features/lifecycle/h5-weapp 文档 | 只改代码不同步核心文档与差异清单 | 既有文档静态断言未纳入计划 | 5 份文档 | 先执行 Core Update，再改代码；R6 静态断言新口径并断言旧措辞移除 | R6 `DOC_*` 命中新口径且旧措辞不存在 | R6 合同行 + Files 列出 5 份文档 |
| weapp 构建/ESLint 回归或页面引入原生 HTML 控件 | 修改共享 `AccountCancel.jsx` 后构建 | 删导入后留下未使用变量/语法错误，或误用原生标签 | 仅跑 H5 单测不等于 weapp 产物可用 | H5 + weapp 同一 jsx 薄壳 | 清理未用导入，保持 Taro 组件且仅 H5 渲染密码 `Input` | R5：ESLint exit 0/no-undef 0、定向 vitest（含 render 回归）通过、H5/weapp fresh build exit 0、wxml 原生标签 0 | R5 构建探针 + ESLint |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端无字段注销成功（`{}`，无 `confirm_text`/`password`） | `backend/handlers/user_account_cancel.go`、`backend/handlers/user_account_cancel_3614_test.go` | `POST /api/user/account/cancel`（production handler route + testfixtures） | 活跃顾客：无微信绑定 + 有微信绑定两组独立夹具，请求体 `{}` | 后端（Postgres 测试库 + 有状态假 IAM） | 两组均 HTTP 200 / code 20000；本地 `deleted_at` 非空、`status='deleted'`；IAM 生效写 1 次（终态 deleted、token_version>0、bindings=0）；审计 `has_credential=false`；绑定组 `wx_unbound=true`、无绑定组 `wx_unbound=false` | `bash scripts/verify-3614.sh r1` → `docs/evidence/3614/R1-backend-no-fields.txt` |
| R2 后端可选字段仍按非法值拒绝（负例） | `backend/handlers/user_account_cancel.go`、`backend/handlers/user_account_cancel_3614_test.go` | `POST /api/user/account/cancel` | 显式 `confirm_text='注销'` → 400；显式 `password='wrong'`（无 confirm_text）→ 409；显式 password（IAM 423）→ 423；携带 password 达频控 → 429；各独立夹具 | 后端（Postgres 测试库 + 有状态假 IAM） | 错确认文本 400/40002、错密码 409/40923、锁定 423/42300、频控 429/42900；四例本地零变更、零 IAM 写 | `bash scripts/verify-3614.sh r2` → `docs/evidence/3614/R2-backend-optional-validation.txt` |
| R3 H5 注销页无确认输入、只读脱敏手机号、保留密码框、直接提交（真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` | H5 `/account-cancel`（`GET /api/users/me` + `POST /api/user/account/cancel`） | 页面打开加载 20000 phone=`13800008926`；不填密码点击 `account-cancel-submit`；mock 200/20000；`/users/me` 失败/无 phone 回退用例；同文件 `PriorForm` 负例 | mobile H5 共享 jsx（jsdom 真实 `render(`/`fireEvent`） | 4 条影响说明可见；`account-cancel-confirm-input` 不存在；只读区显示 `138****8926` 且确认文案可见；H5 密码框存在且 type=password；无输入点击后 POST 调用 1 次且 body `{}` 无 phone/account/confirm_text；清会话 + toast「账号已注销」1 次 + 延迟回首页 1 次；无手机号显示账号标识+提示且可提交；`PriorForm` 负例空输入时请求 0 次 | `bash scripts/verify-3614.sh r3` → `docs/evidence/3614/R3-h5-ui-render.txt` |
| R4 weapp 注销页无密码框、无确认输入、只读脱敏手机号，直接提交 `{}` 成功；阻断/错误态回归（真实 `render(` + `fireEvent`） | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx` | weapp 共享 jsx（`env.isMiniProgram=true`）+ H5/weapp 状态用例 | `env.isMiniProgram=true` 页面打开；点击 `account-cancel-submit`；mock 200/20000；40921/40922/40924/40303/50000/40923 错误态（无输入直接点击） | mobile weapp/H5 共享 jsx（jsdom 真实 `render(`/`fireEvent`） | weapp 无确认输入、**无密码框**；只读脱敏手机号与确认文案可见；点击 POST 调用 1 次且 body 为 `{}`，成功清会话/toast/回首页；40921 渲染订单+中文状态+跳转 `/my-leases`；40922 渲染账单+`¥12.00`+跳转 `/order/:id`；40924/40303 终态禁用不可重试；50000 可重试；40923 在 H5 密码框行内、weapp 顶部 | `bash scripts/verify-3614.sh r4` → `docs/evidence/3614/R4-weapp-ui-blockers.txt` |
| R5 前端 lint/定向渲染回归/fresh 构建/wxml 探针 | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` | `bash scripts/verify-3614.sh r5`（ESLint + vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22 | mobile H5 + weapp 构建产物 | ESLint exit 0 且 `no-undef=0`；定向 vitest（3614 + 更新后 3169）通过；fresh H5/weapp 构建 exit 0；dist-weapp 非 base.wxml 的 wxml 原生 HTML 交互/媒体标签计数 0 | `bash scripts/verify-3614.sh r5` → `docs/evidence/3614/R5-lint-build-regression.txt` |
| R6 文档与端点同步（静态断言） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/ops/account-lifecycle.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3614.sh r6`（`grep -F` 静态检查） | fix commit 后工作树 | docs（Markdown 静态断言） | api.md 写 `confirm_text`/`password` 可选且删除旧无绑定缺 password 40002 行；ui.md §2.26 无确认输入框、有只读手机号/确认文案与 H5/weapp 密码框差异；features.md 写一键提交/无确认输入/H5 可选密码、weapp 无密码框；lifecycle 增加 #3614 条目；h5-weapp-differences 新增 A34；旧必填措辞不残留；`GET /api/users/me` 与 `POST /api/user/account/cancel` 在端点注册表 | `bash scripts/verify-3614.sh r6` → `docs/evidence/3614/R6-docs-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | 后端真实路由 + Postgres 测试库 + 有状态假 IAM 定向测试 |
| R2 | command | 后端负例定向测试（40002/40923/42300/42900 + 零写入） |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` H5 渲染/交互断言 |
| R4 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` weapp 分支与阻断/错误态断言 |
| R5 | render+command | ESLint + 定向 vitest（`render`/`fireEvent` 回归）+ fresh build + wxml 探针 |
| R6 | static | 五份文档 + 端点注册表静态 `grep -F` 断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | Postgres 测试库；两个独立活跃顾客（无微信绑定 / `openid=wx-openid-3614` 且有绑定）；请求体 `{}`；有状态假 IAM | `bash scripts/verify-3614.sh r1`（`POST /api/user/account/cancel` production handler） | `docs/evidence/3614/R1-backend-no-fields.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_HTTP=200` `R1_CODE=20000` `R1_LOCAL_DELETED=1` `R1_IAM_WRITES=1` `R1_AUDIT_HAS_CREDENTIAL=0` `R1_WX_UNBOUND_NO_BINDING=0` `R1_WX_UNBOUND_BOUND=1` `R1_BINDINGS_AFTER=0` `R1_IAM_FINAL_STATUS=1` `R1_OK=1` | 返回 40002 缺确认文本/密码 → `R1_HTTP` 非 200；本地未软删 → `R1_LOCAL_DELETED=0`；IAM 写次数不是 1/终态仍 active → `R1_IAM_WRITES`/`R1_IAM_FINAL_STATUS`/`R1_OK=0`；绑定未清 → `R1_WX_UNBOUND_BOUND=0` |
| R2 | Postgres 测试库；四个独立活跃顾客；请求 A `{"confirm_text":"注销"}`；请求 B `{"password":"wrong"}`（假 IAM 返回 401）；请求 C `{"password":"pw"}`（假 IAM 返回 423）；请求 D 携带 password 达频控（AccountMax=1 第二次） | `bash scripts/verify-3614.sh r2`（`POST /api/user/account/cancel` production handler） | `docs/evidence/3614/R2-backend-optional-validation.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_MISMATCH_HTTP=400` `R2_MISMATCH_CODE=40002` `R2_WRONG_PASSWORD_HTTP=409` `R2_WRONG_PASSWORD_CODE=40923` `R2_LOCKED_HTTP=423` `R2_LOCKED_CODE=42300` `R2_THROTTLE_HTTP=429` `R2_THROTTLE_CODE=42900` `R2_ZERO_WRITES=1` `R2_OK=1` | 错确认文本/错密码被放行 → 对应 HTTP token 非 400/409/423/429 或 code 非期望；任一负例产生本地/IAM 写入 → `R2_ZERO_WRITES=0` |
| R3 | jsdom + `MemoryRouter` + mock platform；`/account-cancel` H5（`isMiniProgram=false`）；mock `GET /api/users/me` 返回 `phone=13800008926`；点击提交；mock 200/20000；`/users/me` 失败/无 phone 回落用例；`PriorForm` 负例 | `bash scripts/verify-3614.sh r3`（vitest `account-cancel-3614.test.jsx -t AC3614-H5`） | `docs/evidence/3614/R3-h5-ui-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_H5_RENDER_ERRORS=0` `R3_H5_CONFIRM_INPUT_ABSENT=1` `R3_H5_PASSWORD_INPUT_PRESENT=1` `R3_H5_MASKED_PHONE_VISIBLE=1` `R3_H5_CONFIRM_HINT_VISIBLE=1` `R3_H5_NO_PHONE_FALLBACK=1` `R3_H5_NOTICE_ITEMS=4` `R3_H5_SUBMIT_HEIGHT=48` `R3_H5_REQUEST_ON_CLICK=1` `R3_H5_BODY_NO_FORBIDDEN_FIELDS=1` `R3_H5_TOKEN_CLEARED=1` `R3_H5_TOAST_CALLS=1` `R3_H5_HOME_RESET_CALLS=1` `R3_H5_PRIOR_FORM_NEGATIVE=1` `R3_VITEST_EXIT=0` | 页面仍渲染确认输入框 → `R3_H5_CONFIRM_INPUT_ABSENT=0`；密码框缺失/非 password → `R3_H5_PASSWORD_INPUT_PRESENT=0`；只读手机号或确认文案缺失、无手机号回退失效 → 对应 token 0；点击未发请求或 body 含 phone/account/confirm_text → `R3_H5_REQUEST_ON_CLICK`/`R3_H5_BODY_NO_FORBIDDEN_FIELDS=0`；会话/toast/回首页不符 → 对应 token 0；`PriorForm` 负例未拦截 → 断言失败 |
| R4 | jsdom + `MemoryRouter`；weapp 分支（`env.isMiniProgram=true`）；点击提交 mock 200/20000；H5/weapp 状态用例 mock 40921（`in_lease` 订单）/40922（`payment_shortfall` 1200 分）/40924/40303/50000/40923 | `bash scripts/verify-3614.sh r4`（vitest `account-cancel-3614.test.jsx -t AC3614-WEAPP` + `-t AC3614-STATE`） | `docs/evidence/3614/R4-weapp-ui-blockers.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_WEAPP_RENDER_ERRORS=0` `R4_WEAPP_CONFIRM_INPUT_ABSENT=1` `R4_WEAPP_PASSWORD_INPUT_ABSENT=1` `R4_WEAPP_MASKED_PHONE_VISIBLE=1` `R4_WEAPP_SUBMIT_BODY_EMPTY=1` `R4_WEAPP_SUCCESS=1` `R4_ORDERS_RENDERED=1` `R4_ORDER_JUMP=1` `R4_BILLS_RENDERED=1` `R4_BILL_JUMP=1` `R4_FORBIDDEN_NO_RETRY=1` `R4_SERVER_ERROR_RETRY=1` `R4_VITEST_EXIT=0` | weapp 仍渲染确认输入或密码框 → `R4_WEAPP_*_ABSENT=0`；只读手机号缺失 → `R4_WEAPP_MASKED_PHONE_VISIBLE=0`；提交 body 非 `{}`/含禁字段 → `R4_WEAPP_SUBMIT_BODY_EMPTY=0`；阻断列表未渲染、状态未中文化、金额非 `¥` 两位小数、跳转未到目标路由、40924 后仍可点或 50000 后不可重试 → 对应 token 0 |
| R5 | fix commit 后干净工作树；Node 22；变更源文件 ESLint；定向 vitest（3614 + 3169 更新用例）；fresh `dist-h5`/`dist-weapp` + wxml 探针 | `bash scripts/verify-3614.sh r5`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3614/R5-lint-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_ESLINT_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_VITEST_EXIT=0` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML_COUNT=0` | ESLint 失败/`no-undef>0` → 对应 token 非 0；任一 vitest 失败或构建失败 → `R5_*_EXIT` 非 0；wxml 含原生 HTML 交互/媒体标签 → `R5_WEAPP_RAW_HTML_COUNT>0` |
| R6 | 仓库内五份真身文档 + `POST /api/user/account/cancel`、`GET /api/users/me` 端点注册表 | `bash scripts/verify-3614.sh r6`（`grep -F` 静态断言） | `docs/evidence/3614/R6-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R6_DOC_API=1` `R6_DOC_UI=1` `R6_DOC_FEATURES=1` `R6_DOC_LIFECYCLE=1` `R6_DOC_H5WEAPP=1` `R6_DOC_NO_OLD_REQUIRED=1` `R6_ENDPOINT_IN_REGISTRY=1` | 任一文档缺少新口径 → 对应 `R6_DOC_*=0`；仍残留「无微信绑定的账户缺 password」「必须逐字等于」「两个输入框」旧措辞 → `R6_DOC_NO_OLD_REQUIRED=0`；端点提取缺失 → `R6_ENDPOINT_IN_REGISTRY=0` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3614`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{R1_HTTP, R1_CODE, R1_LOCAL_DELETED, R1_IAM_WRITES, R1_AUDIT_HAS_CREDENTIAL, R1_WX_UNBOUND_NO_BINDING, R1_WX_UNBOUND_BOUND, R1_BINDINGS_AFTER, R1_IAM_FINAL_STATUS, R1_OK}`；R2 `{R2_MISMATCH_HTTP, R2_MISMATCH_CODE, R2_WRONG_PASSWORD_HTTP, R2_WRONG_PASSWORD_CODE, R2_LOCKED_HTTP, R2_LOCKED_CODE, R2_THROTTLE_HTTP, R2_THROTTLE_CODE, R2_ZERO_WRITES, R2_OK}`；R3 `{R3_H5_RENDER_ERRORS, R3_H5_CONFIRM_INPUT_ABSENT, R3_H5_PASSWORD_INPUT_PRESENT, R3_H5_MASKED_PHONE_VISIBLE, R3_H5_CONFIRM_HINT_VISIBLE, R3_H5_NO_PHONE_FALLBACK, R3_H5_NOTICE_ITEMS, R3_H5_SUBMIT_HEIGHT, R3_H5_REQUEST_ON_CLICK, R3_H5_BODY_NO_FORBIDDEN_FIELDS, R3_H5_TOKEN_CLEARED, R3_H5_TOAST_CALLS, R3_H5_HOME_RESET_CALLS, R3_H5_PRIOR_FORM_NEGATIVE, R3_VITEST_EXIT}`；R4 `{R4_WEAPP_RENDER_ERRORS, R4_WEAPP_CONFIRM_INPUT_ABSENT, R4_WEAPP_PASSWORD_INPUT_ABSENT, R4_WEAPP_MASKED_PHONE_VISIBLE, R4_WEAPP_SUBMIT_BODY_EMPTY, R4_WEAPP_SUCCESS, R4_ORDERS_RENDERED, R4_ORDER_JUMP, R4_BILLS_RENDERED, R4_BILL_JUMP, R4_FORBIDDEN_NO_RETRY, R4_SERVER_ERROR_RETRY, R4_VITEST_EXIT}`；R5 `{R5_ESLINT_EXIT, R5_ESLINT_UNDEF, R5_VITEST_EXIT, R5_H5_BUILD_EXIT, R5_WEAPP_BUILD_EXIT, R5_WEAPP_RAW_HTML_COUNT}`；R6 `{R6_DOC_API, R6_DOC_UI, R6_DOC_FEATURES, R6_DOC_LIFECYCLE, R6_DOC_H5WEAPP, R6_DOC_NO_OLD_REQUIRED, R6_ENDPOINT_IN_REGISTRY}`。
- language：前端文案逐字断言「注销前请确认」「账号已注销」「将注销手机号 138****8926 绑定的账号，注销后不可恢复」「未获取到手机号」「存在进行中的订单，暂时无法注销」「存在未结清的账单，暂时无法注销」「去处理订单」「去处理账单」；页面不得再渲染「请输入『注销账号』以确认」输入框；weapp 分支不得渲染密码输入框。
- derived values：`R3_H5_SUBMIT_HEIGHT=48`、`R3_H5_NOTICE_ITEMS=4`、`R5_WEAPP_RAW_HTML_COUNT=0`、`R5_ESLINT_UNDEF=0`；HTTP/code 按接口契约取值；其余标志为 0/1。
- provenance：全部产物由 fix commit 之后的干净工作树生成（dirty 只统计 tracked 产品文件，排除 `docs/evidence/3614` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit，`build` 匹配 `^1\.0\.[0-9a-f]{7,40}$`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 归零即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3614.sh r1` | `docs/evidence/3614/R1-backend-no-fields.txt` | `R1_HTTP=200` `R1_CODE=20000` `R1_LOCAL_DELETED=1` `R1_IAM_WRITES=1` `R1_AUDIT_HAS_CREDENTIAL=0` `R1_WX_UNBOUND_NO_BINDING=0` `R1_WX_UNBOUND_BOUND=1` `R1_BINDINGS_AFTER=0` `R1_IAM_FINAL_STATUS=1` `R1_OK=1` | 同左 | 返回 40002 缺确认文本/密码或本地未软删或 IAM 写非 1 次或绑定未清/终态非 deleted → 对应 `R1_*` 非期望值即 FAIL | dev |
| R2 | `bash scripts/verify-3614.sh r2` | `docs/evidence/3614/R2-backend-optional-validation.txt` | `R2_MISMATCH_HTTP=400` `R2_MISMATCH_CODE=40002` `R2_WRONG_PASSWORD_HTTP=409` `R2_WRONG_PASSWORD_CODE=40923` `R2_LOCKED_HTTP=423` `R2_LOCKED_CODE=42300` `R2_THROTTLE_HTTP=429` `R2_THROTTLE_CODE=42900` `R2_ZERO_WRITES=1` `R2_OK=1` | 同左 | 错确认文本/错密码/锁定/频控被放行或映射错误 → HTTP/code token 非期望；任一负例产生本地/IAM 写入 → `R2_ZERO_WRITES=0` 即 FAIL | dev |
| R3 | `bash scripts/verify-3614.sh r3` | `docs/evidence/3614/R3-h5-ui-render.txt` | `R3_H5_RENDER_ERRORS=0` `R3_H5_CONFIRM_INPUT_ABSENT=1` `R3_H5_PASSWORD_INPUT_PRESENT=1` `R3_H5_MASKED_PHONE_VISIBLE=1` `R3_H5_CONFIRM_HINT_VISIBLE=1` `R3_H5_NO_PHONE_FALLBACK=1` `R3_H5_NOTICE_ITEMS=4` `R3_H5_SUBMIT_HEIGHT=48` `R3_H5_REQUEST_ON_CLICK=1` `R3_H5_BODY_NO_FORBIDDEN_FIELDS=1` `R3_H5_TOKEN_CLEARED=1` `R3_H5_TOAST_CALLS=1` `R3_H5_HOME_RESET_CALLS=1` `R3_H5_PRIOR_FORM_NEGATIVE=1` `R3_VITEST_EXIT=0` | 同左 | H5 仍渲染确认输入框或密码框缺失或非 password 或只读手机号/确认文案/无手机号回退缺失或点击不发请求或 body 含 phone/account/confirm_text 或会话未清/toast/回首页不符或 `PriorForm` 负例未拦截 → 对应 `R3_*` 非期望值即 FAIL | dev |
| R4 | `bash scripts/verify-3614.sh r4` | `docs/evidence/3614/R4-weapp-ui-blockers.txt` | `R4_WEAPP_RENDER_ERRORS=0` `R4_WEAPP_CONFIRM_INPUT_ABSENT=1` `R4_WEAPP_PASSWORD_INPUT_ABSENT=1` `R4_WEAPP_MASKED_PHONE_VISIBLE=1` `R4_WEAPP_SUBMIT_BODY_EMPTY=1` `R4_WEAPP_SUCCESS=1` `R4_ORDERS_RENDERED=1` `R4_ORDER_JUMP=1` `R4_BILLS_RENDERED=1` `R4_BILL_JUMP=1` `R4_FORBIDDEN_NO_RETRY=1` `R4_SERVER_ERROR_RETRY=1` `R4_VITEST_EXIT=0` | 同左 | weapp 仍渲染确认输入或密码框或只读手机号缺失或提交 body 非 `{}` 或阻断列表未渲染/状态未中文化/金额非 `¥` 两位小数/跳转未到目标路由/40924 后仍可点/50000 后不可重试 → 对应 `R4_*` 非期望值即 FAIL | dev |
| R5 | `bash scripts/verify-3614.sh r5` | `docs/evidence/3614/R5-lint-build-regression.txt` | `R5_ESLINT_EXIT=0` `R5_ESLINT_UNDEF=0` `R5_VITEST_EXIT=0` `R5_H5_BUILD_EXIT=0` `R5_WEAPP_BUILD_EXIT=0` `R5_WEAPP_RAW_HTML_COUNT=0` | 同左 | ESLint 失败或 `no-undef>0` 或 vitest 失败或 H5/weapp 构建失败或 wxml 含原生 HTML 标签 → 对应 `R5_*` 非期望值即 FAIL | dev |
| R6 | `bash scripts/verify-3614.sh r6` | `docs/evidence/3614/R6-docs-sync.txt` | `R6_DOC_API=1` `R6_DOC_UI=1` `R6_DOC_FEATURES=1` `R6_DOC_LIFECYCLE=1` `R6_DOC_H5WEAPP=1` `R6_DOC_NO_OLD_REQUIRED=1` `R6_ENDPOINT_IN_REGISTRY=1` | 同左 | 任一文档缺新口径或残留旧必填措辞或 A34 未登记或端点不在注册表 → 对应 `R6_*` 为 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3614/R1-backend-no-fields.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3614/R2-backend-optional-validation.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3614/R3-h5-ui-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3614/R4-weapp-ui-blockers.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3614/R5-lint-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3614/R6-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Owner Decision 评论 #2（2026-12-18）为交互/契约/文档最终口径；② 注销请求契约 = `backend/handlers/user_account_cancel.go` 与 `docs/spec/api/api.md` §2.4.2（本单按 #3614 修订为可选字段）；③ 页面控件 = `frontend-mobile/src/pages/AccountCancel.jsx`（H5 与 weapp 同一 jsx，薄壳 `pages/account-cancel/index.tsx` + `pages-weapp/account-cancel/index.tsx`）；只读账号来源 = `GET /api/users/me`（`backend/main.go:809` → `GetCurrentUser` 返回 `data.phone`/`data.email`/`data.username`/`data.name`/`data.id`）；④ IAM 写语义 = `AccountCancelIAM`（`ResolveUserOpenid`/`UpdateUser`/`GetUserStatus`/`VerifyPassword`），唯一一次终态写不新增调用；⑤ 既有错误码/频控/锁定 = `docs/spec/api/api.md` §2.4.3/§2.4.4 + #3214/#3270 既有测试，本单不改其契约；⑥ H5/weapp 允许差异清单 = `docs/cases/h5-weapp-differences.md`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log -1 -- backend/handlers/user_account_cancel.go frontend-mobile/src/pages/AccountCancel.jsx docs/spec/api/api.md docs/cases/h5-weapp-differences.md`；`git grep -n 'R3_H5_CONFIRM_INPUT_ABSENT\|R6_DOC_H5WEAPP\|TestAccountCancelNoRequiredFields3614\|account-cancel-readonly-account' origin/develop`（应 0 命中）；若他人已落地同改动，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/account/cancel` | `backend/main.go:760` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行 | 本单修改其请求体校验（字段可选），路径/方法/权限组不变 |
| `GET /api/users/me` | `backend/main.go:809` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行 | 前端只读获取当前账号 `phone`/标识，不新增端点、不改响应结构 |

  `bash scripts/api-endpoint-check.sh --check`（本计划文件）：`OK=2 UNKNOWN=0 TOTAL=2`。
- **工具预检**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,bug,code:go,code:js,ui" --files "backend/handlers/user_account_cancel.go,backend/handlers/user_account_cancel_test.go,backend/handlers/user_account_cancel_3614_test.go,frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx,scripts/verify-3614.sh,docs/cases/h5-weapp-differences.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md,docs/ops/account-lifecycle.md" --list`，结果见头部；未选模块不打开，执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`。页面 smoke 使用 vitest + jsdom shim，**盲区**：不执行真实微信小程序渲染与真机交互；R3/R4 以真实 `render(`/`fireEvent` 断言 DOM 控件（`env.isMiniProgram` 双分支），R5 以 fresh `build:weapp` + wxml 原生 HTML 探针兜底；真机复测属部署侧验收，不在本单代码 gate 伪造。
- **损坏输入拒绝规则**：JSON 请求体仍须可解析（不可解析 → 400/40002 `bindmsg`）；`confirm_text` 非空且不等于「注销账号」→ 400/40002；`password` 非空但 IAM 401 → 409/40923、IAM 423 → 423/42300、频控 → 429/42900；`ResolveUserOpenid` 传输失败仍 502/50000（不得降级为「无绑定」）；这些负例必须零本地写入零 IAM 写（除失败审计）。空请求 `{}` 是合法正向输入，不得被当作损坏输入拒绝。
- **数据初始化/执行顺序**：先 Core Update 五份文档（含 h5-weapp-differences A34；R6 随后可验）→ 改 `user_account_cancel.go` + 新增/修改后端测试 → 改 `AccountCancel.jsx` + 更新 3169 页面测试 + 新增 3614 页面测试 → 新增 `scripts/verify-3614.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3614.sh all` 生成 R1–R6 产物 → 生成 `docs/evidence/3614/plan.md` 快照、`evidence.json` 与 `pre-ready-3614.json`（`/work` 调用 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 交互：去掉逐字确认输入框；只读展示当前账号手机号（`GET /api/users/me` 的 `phone`，脱敏如 `138****8926`）与确认文案「将注销手机号 138****8926 绑定的账号，注销后不可恢复」；无手机号展示账号标识+明确提示；手机号只展示不提交，注销目标始终只取 JWT `iam_sub` | Architect（Owner Decision 评论 #2 第 1/2 条） | 已锁定：保留独立确认页 + 4 条影响说明 + 只读账号/确认文案 + 提交按钮；移除逐字确认输入 | 无 |
| D2 平台分支：weapp 不显示密码输入框、页面保留影响说明+只读手机号/确认提示+「注销账号」按钮，点击提交 `{}`；H5 保留可选登录密码框（沿用「登录密码（微信登录账户可留空）」），同样无逐字确认输入；该差异为允许特例并先登记 `docs/cases/h5-weapp-differences.md` A34 | Architect（Owner Decision 第 3/4 条） | 已锁定：共享同一 `AccountCancel.jsx` 用 `env.isMiniProgram` 分支；R3 断言 H5 有密码框、R4 断言 weapp 无密码框；R6 断言 A34 | 无 |
| D3 后端 `confirm_text`/`password` 改为可选但保持向后兼容：空/省略放行；非空 `confirm_text` 不匹配仍 400/40002；非空 `password` 仍走 VerifyPassword（40923/42300/42900）；删除无微信绑定缺 password 40002 门槛；保留 `ResolveUserOpenid`/唯一一次 IAM 终态写/本地事务/审计 | Architect（Owner Decision 第 5 条 + 既有 #3168/#3214/#3270 契约） | 已锁定：R1 断言空字段成功（绑定/未绑定双夹具），R2 断言非法非空仍拒绝且零写入 | 无 |
| D4 重复单处置：#3614 与 #3615 重复；#3615 已关闭，本单为唯一跟踪单；本计划不依赖也不修改 #3615 | Architect（Owner Decision 第 2 节） | 已锁定 | 若 #3615 后续有变更引起同文件变动，`/work` 按 `plan_stale`/冲突解决后重跑验证 |
| D5 核心文档冲突标记 `[Core Update Required]`：先按 `## Core Update` 更新五份文档（含 h5-weapp-differences A34），再改代码；文档改动纳入 Files/矩阵 R6 | Architect（Owner Decision 第 6 条） | 已锁定：`docs/cases/h5-weapp-differences.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/ops/account-lifecycle.md` | 无 |
| D6 不改注销入口位置（仍为「我的 → 设置（平台规则页）→ 注销账号」），入口迁移由 #3612 另单负责；不改 IAM 终态写/解绑/token 吊销/订单账单阻断/审计语义；不改 `GET /api/users/me` 响应结构 | Architect（Owner Decision 第 5 条 + Rev 1） | 已锁定；`## Out of Scope` 明确排除入口迁移与 IAM 写改造 | 若 #3612 先合入入口变更，本单不修改 Setting.jsx 入口行 |
| D7 历史证据与 runner：`docs/evidence/3168`、`docs/evidence/3169` 及 `scripts/verify-3168.sh`、`scripts/verify-3169.sh` 属历史快照，不改写/不重跑；但按 Owner Decision 更新 `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` 的被翻转旧断言；本单使用新 `scripts/verify-3614.sh` 与新证据目录 | Architect（Owner Decision 第 7 条 + Rev 1） | 已锁定；新证据只写 `docs/evidence/3614/` | 无 |
| D8 /users/me 读取失败或无 `phone` 时展示当前登录账号标识（`email`→`username`→`name`→`id`，均无则「当前登录账号」）+ 明确「未获取到手机号」提示，不阻断注销提交 | Architect（Owner Decision 第 2 条「无手机号时展示当前登录账号标识并给出明确提示」） | 已锁定：R3 断言回退显示与可提交 | 无 |
| D9 检查模块与未知标签：已登记 `WARN:CHECK_UNKNOWN_TAG status:accepted`；cap 丢弃模块执行内联最小步骤（见头部）；本单不触发数据库迁移、i18n、presentation-contract、rich-content 检查 | Architect | 已登记；无未识别业务标签 | 无 |
| D10 证据语义权威：本计划所有矩阵/合同期望均为 #3614 Owner Decision 的 `target_semantics`；历史行为只作为被翻转断言对照，不作为验收期望 | Architect | 已锁定 | 无 |

## Out of Scope

- 不新增/修改任何 API 路由、HTTP 方法、权限组或响应结构；仅使用 `POST /api/user/account/cancel` 与 `GET /api/users/me`（均保持 `userOptionalAuth`）；不改 IAM 侧协议或唯一一次终态写语义（终态 + 解绑 + token 吊销）。
- 不改变注销目标定位方式：后端始终按 JWT `iam_sub` 定位账户，不接收/不使用手机号或账号作为定位参数；前端手机号/账号标识只读展示、绝不提交。
- 不修改注销入口位置（`Setting.jsx` → `MembershipCenter.jsx` 迁移由 #3612 负责）；不新增「设置」菜单/页面；不修改其他个人中心菜单顺序。
- 不修改员工账户批量删除（`user_staff.go` / PC 管理后台）、不修改 #3214 凭据频控与 #3270 锁定契约、不修改 `ResolveUserOpenid`/`VerifyPassword`/`GET /api/users/me` 的 IAM/后端实现。
- 不改登录/注册/实名/会员费流程；不修改 `docs/cases/h5-weapp-differences.md` 除新增 A34 外的其他条目。
- 不重写历史证据目录 `docs/evidence/3168`、`docs/evidence/3169` 或历史 runner `scripts/verify-3168.sh`、`scripts/verify-3169.sh`；仅按 Owner Decision 更新 `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` 的旧断言。
- 不处理重复单 #3615 的标签/评论/关闭；不在本单运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）；不包含预生产真机复测/小程序上传发布（部署侧验收）。

### Workload

- Size: L
- Basis: 修改 1 个后端 handler + 1 个后端测试并新增 1 个后端测试、1 个前端页面 + 2 个前端页面测试、1 个证据 runner、5 份核心/差异文档；含 1 个 API 契约（请求字段必填→可选）与 1 个 H5/weapp 交互差异登记变更，无 DB migration/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/user_account_cancel.go`
- `backend/handlers/user_account_cancel_test.go`
- `backend/handlers/user_account_cancel_3614_test.go`
- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`
- `scripts/verify-3614.sh`

文档：

- `docs/cases/h5-weapp-differences.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/ops/account-lifecycle.md`

证据产物：

- `docs/evidence/3614/plan.md`
- `docs/evidence/3614/R1-backend-no-fields.txt`
- `docs/evidence/3614/R2-backend-optional-validation.txt`
- `docs/evidence/3614/R3-h5-ui-render.txt`
- `docs/evidence/3614/R4-weapp-ui-blockers.txt`
- `docs/evidence/3614/R5-lint-build-regression.txt`
- `docs/evidence/3614/R6-docs-sync.txt`
- `docs/evidence/3614/evidence.json`
- `docs/evidence/3614/pre-ready-3614.json`

*Model: DeepSeek V4.1 Flash 1214*

