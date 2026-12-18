## Accepted Plan (Rev 1)

Issue: #3615 — 【bug】顾客注销账号失败。显示必须需要填写账号、密码。应改为不需要。
Checks-Index: v1

Tags: bug, code:go, code:js, frontend-ux, api-contract

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug" --files "backend/handlers/user_account_cancel.go,backend/handlers/user_account_cancel_test.go,frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/features.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_CAP dropped=enum-validation.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md` 未选模块按内联最小步骤处理（不打开未选模块，记录 `SKIP:CHECK_NOT_SELECTED`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与测试阅读），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/api/api.md` §2.4.2 / §2.4.3 / §2.4.4、`docs/spec/ui/ui.md` §2.26、`docs/spec/features.md` §5。现状均要求「无微信绑定账户必须输入登录密码」（api.md:924/930/955、ui.md:2074、features.md:54），与本单「顾客注销账号不需要填写账号、密码」冲突；本计划标记 `[Core Update Required]`，先按 `## Core Update` 修正三份核心文档，再改实现与测试。

## 0. 事实口径（只读核对，baseline `origin/develop`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 后端当前在 `password == "" && openid == ""` 时返回 `400/40002`「请输入登录密码以确认注销」，无微信绑定的顾客无法免密注销 | `backend/handlers/user_account_cancel.go:307-320` | 根因：`ResolveUserOpenid` 判定无绑定后仍强制 password；有微信绑定时已可免密 |
| F2 | 前端 `AccountCancel` 页面显示「登录密码」输入框；空密码提交时把服务端 40002 落到密码框下方，用户看到必须填写密码 | `frontend-mobile/src/pages/AccountCancel.jsx:169-176,294-311,226-228` | 页面仅需要逐字确认文本即可注销；密码字段为多余要求 |
| F3 | `POST /api/user/account/cancel` 已注册在 `userOptionalAuth` 组；当前唯一调用方 `AccountCancel.jsx` | `backend/main.go:759-760`；`frontend-mobile/src/pages/AccountCancel.jsx:232` | 不改路由、不改鉴权组；端点表 `OK=1 UNKNOWN=0 TOTAL=1` |
| F4 | 注销页为 H5/weapp 共用同一份 `pages/AccountCancel.jsx`；weapp 薄壳 `pages-weapp/account-cancel/index.tsx` | `frontend-mobile/src/pages/account-cancel/index.tsx`、`frontend-mobile/src/pages-weapp/account-cancel/index.tsx` | 一处 JSX 修改覆盖两端；需 fresh `build:h5` + `build:weapp` + wxml 原生 HTML 探针 |
| F5 | 已有密码二次确认与凭据频控/锁定实现覆盖旧客户端显式携带 `password` 的路径 | `backend/handlers/user_account_cancel.go:292-347`；`auth_attempt_throttle.go`；`auth_lockout_3270_test.go` | 保留可选 password 行为（携带时仍校验 + 频控/锁定），仅取消「缺密码即 40002」门槛；不破坏 #3214/#3270 既有合同 |
| F6 | 既有断言固化了旧语义：后端缺密码 40002、前端密码框存在 + 密码错误/频控/锁定分支 | `backend/handlers/user_account_cancel_test.go:488-525`；`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:203-224,320-399` | 必须同批翻转（见「被翻转的既有断言」）；新增 #3615 渲染/请求体断言与可证伪负例 |
| F7 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` 仍描述「无微信绑定必填密码」 | api.md:918-961、ui.md:2069-2089、features.md:54 | `[Core Update Required]`，先文档后代码；docs/ops/account-lifecycle.md 未声明顾客密码必填，无需改 |
| F8 | 当前注销页错误分支 `40923/42900/42300` 只在携带 password 时由服务端产生；页面移除密码输入后不再可达 | `backend/handlers/user_account_cancel.go:298-347`；`AccountCancel.jsx:188-201` | 页面删除对应死分支与倒计时状态；后端保留可选 password 兼容路径与对应 API 文档说明 |

## 1. 实现设计

### 1.0 先文档（[Core Update Required]）

先按 `## Core Update` 修订 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`，把「注销不再要求输入登录密码（#3615）；前端不展示密码输入框、仅提交 confirm_text；旧客户端可选 password 仍校验」写成唯一口径，再改代码与测试。

### 1.1 后端：`backend/handlers/user_account_cancel.go`

1. 删除步骤 9 中的强制密码门槛（`if password == "" && openid == "" { 40002 }`，约 L317-320），注释改为：密码不再必填；`password` 仅作为旧客户端可选字段，非空时仍执行 IAM 密码校验与凭据频控（#3214）及锁定映射（#3270）。
2. 保留 `ResolveUserOpenid(iamSub)` 调用用于响应 `wx_unbound` 与审计 `wx_openid_sha256`（传输失败仍按现有 fail-closed 返回 502，不静默吞错）。
3. 保留 `password != ""` 分支下的 throttle check / `VerifyPassword` / `recordFailure` / `recordSuccess` / 423 映射；不修改唯一一次 IAM 写入、软删事务、订单/账单阻断、员工守卫与错误码 40921/40922/40924/40303/50000。
4. `has_credential` 语义保持「本次实际校验收到的密码」：无密码请求为 `false`，不影响注销成功。

### 1.2 后端测试：`backend/handlers/user_account_cancel_test.go`

1. 更新 `TestAccountCancelConfirmAndPassword3168`（R4）为确认文本缺失/不匹配（40002）与「携带错误密码」（40923）三条负向、零写入；移除其中「无密码 → 40002」的旧期望。
2. 新增 `TestAccountCancelNoPassword3615`：fixture 为无微信绑定（`openid == ""`、`bindings == 0`）的 active 顾客，调用真实生产路由 `POST /api/user/account/cancel`，body 仅 `{"confirm_text":"注销账号"}`：
   - 断言 HTTP 200 / code 20000；
   - 断言本地行软删（`deleted_at` 非空 + `status=deleted`）、`SELF_CANCEL` 审计 1 行且 `has_credential=false`；
   - 断言 IAM 终态 `deleted` 且生效写恰 1 次；
   - 断言响应不再是旧 40002（`OLD_REQUIRED` 为 0）且 `data.wx_unbound=false`（本 fixture 无绑定）。
   - 测试内用 `tok3615` 输出 `#3615 NAME=<int>` 供 runner 抓取。

### 1.3 前端：`frontend-mobile/src/pages/AccountCancel.jsx`

1. 移除 `password` / `passwordError` 状态与密码输入区块（L294-311）及「登录密码」标签；页面只保留逐字确认输入框（保留 `请输入「注销账号」以确认` 防误触二次确认，不在本单取消）。
2. `handleSubmit` 请求体只发送 `{ confirm_text: trimmed }`（删除 `if (password) body.password = password`）。
3. 删除密码专属错误分支与倒计时：`40923`、`42900`、`42300`、`passwordError`、`cooldown`/`cooldownKind`/`counting` effect、`cooldownSeconds`/`DEFAULT_COOLDOWN_SECONDS`；保留 `40002`（映射到 confirmError）、`40921`、`40922`、`40924`（终态）、`40303`（终态）、`50000` 通用错误、401 数组分支与成功清会话/toast/回首页逻辑。
4. 不改变 `40921` 订单跳转、`40922` 账单跳转、`40924`/`40303` 终态禁用、按钮复用 `primaryButtonStyle()` 与「处理中...」文案；不引入原生 HTML 交互标签（仍用 Taro `View`/`Text`/`Input`/`ScrollView`/`Button`）。

### 1.4 前端测试：`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`

1. 翻转旧断言：R2 渲染断言由「密码框存在且 type=password」改为「`account-cancel-password-input` 不存在且页面不含『登录密码』」；R5 删除 40923/42900/42300 密码/倒计时断言，保留 40924 终态禁用、40303 员工终态禁用、50000 可重试（另补 40002 服务端确认错误落行内）；删除 `typePassword` 与未用 import（`flushAsync` 按需保留，ESLint 零 no-undef）。
2. 新增 `describe('#3615 无密码注销')`：
   - 真实 `render(` + `fireEvent` 渲染 `AccountCancel`（mock platform `request` 返回 200/20000）；
   - 断言 `account-cancel-password-input` 为 null、body 不含「登录密码」与旧错误文案「请输入登录密码以确认注销」；
   - 输入确认文本后点击提交，捕获 `h.request.mock.calls[0]`，解析 `options.body`：断言 `confirm_text === '注销账号'`、对象不含 `password` 键；等待 toast「账号已注销」；
   - 用 `console.info` 输出 `FRONTEND_*` tokens 供 runner 提取；断言失败即测试失败（可证伪：若页面仍有密码框或 body 带 password，对应 token 为 0）。

### 1.5 证据 runner：`scripts/verify-3615.sh`

- source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3615`，末行 `verify_lib_finish 3615`；支持 `r1|r2|r3|r4|all`；重命令逐条经 `heavy-run.sh --scope host --timeout 1800`；产物只写 `docs/evidence/3615/R*.txt`。
- `r1`（后端）：`cd backend && go build ./...` → `BACKEND_BUILD_EXIT`；`go test ./... -run '^$' -count=1` 编译冒烟 → `BACKEND_COMPILE_EXIT`；`go test ./handlers -run 'TestAccountCancelNoPassword3615|TestAccountCancelConfirmAndPassword3168|TestAccountCancelSuccess3168|TestAccountCancelWxBoundNoPassword3168|TestCancelLockout3270|TestAuthThrottleCancelAccountDimension3214' -count=1 -v` → `BACKEND_TESTS_EXIT` + 从 `#3615` 日志提取 `NO_PASSWORD_*` tokens。测试库采用一次性库 env（`POSTGRES_PORT=15433`、`TUNELOOP_TEST_DB=tuneloop_test_3615`），与 #3168/#3214/#3270 runner 同口径；DB 不可达直接非 0。
- `r2`（前端行为）：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/account-cancel-3169.test.jsx -t '#3615 无密码注销' --reporter=verbose`，提取 `FRONTEND_*` tokens 并写 `FRONTEND_VITEST_EXIT`。
- `r3`（前端回归/构建）：Node 22 `eslint --no-ignore src/pages/AccountCancel.jsx scripts/page-smoke/account-cancel-3169.test.jsx`（exit + `no-undef` 计数）→ `MOBILE_ESLINT_EXIT`/`MOBILE_ESLINT_UNDEF`；`vitest run ... scripts/page-smoke/account-cancel-3169.test.jsx`（整文件回归）→ `MOBILE_VITEST_EXIT`；fresh `npm run build:h5` / `npm run build:weapp` → `MOBILE_H5_BUILD_EXIT`/`MOBILE_WEAPP_BUILD_EXIT`；weapp wxml 原生 HTML 交互/媒体标签探针计数 → `WEAPP_RAW_HTML_COUNT`。
- `r4`（文档静态）：`grep -F` 断言 `docs/spec/api/api.md` 含 `注销不再要求输入登录密码` 与 `password 仅保留为旧客户端可选字段`；`docs/spec/ui/ui.md` 含 `不展示登录密码输入框`；`docs/spec/features.md` 含 `注销不再要求输入登录密码`；并负向统计旧契约片段（`无微信绑定的账户缺 \`password\``、`密码/微信身份校验`、`登录密码（微信登录账户可留空）`）命中数须为 0。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §2.4.2 / §2.4.3 / §2.4.4（L918-961、L981-1004、L1047） | §2.4.2 声明 `password`「可选：无微信绑定的账户必填」，错误表含「无微信绑定的账户缺 password → 400 40002 请输入登录密码以确认注销」；§2.4.3/§2.4.4 写注销二次确认共用密码校验口径 | §2.4.2 语义改为「只读前置校验（订单 → 账单 → 确认文本 → 可选密码）」，明确 `注销不再要求输入登录密码`、`password 仅保留为旧客户端可选字段`（提供时仍执行 IAM 校验/频控/423 映射，不提供不产生 40923/42900/42300）；删除「无微信绑定缺 password → 40002」行；请求体示例与字段表改 `password` 可选；§2.4.3/§2.4.4 标注注销仅当请求显式携带 `password` 时进入频控/锁定分支 | #3615 要求顾客注销不需要填写账号、密码；API 契约须与实现一致，保留旧客户端兼容语义 |
| `docs/spec/ui/ui.md` §2.26（L2069-2089） | 二次确认字段表含「登录密码输入框（恒定展示为可选，占位『登录密码（微信登录账户可留空）』）；无微信绑定时服务端 40002 落密码框下方」；错误表含 40923/42900/42300 行 | 删除「登录密码输入框」行，改为唯一口径：`不展示登录密码输入框`（#3615 起注销不需要密码），页面仅保留逐字确认输入框、提交仅发送 `confirm_text`；删除 40923/42900/42300 页面展示行（页面不再产生/渲染密码错误与倒计时）；保留 40921/40922/40924/40303/40002/50000 与成功流程 | #3615 用户可见行为：注销页不得再显示密码必填/密码输入框 |
| `docs/spec/features.md` §5（L54） | 写「二次确认文本 + 密码/微信身份校验」 | 改为「逐字二次确认文本（注销不再要求输入登录密码；旧客户端可选 password 仍校验）」 | 功能需求文档同步 #3615 新口径 |

## 被翻转的既有断言

- `backend/handlers/user_account_cancel_test.go:499,512-513,521`：`noPassword` 请求 `{"confirm_text":"注销账号"}`（无微信绑定）旧期望 `400/40002`「请输入登录密码以确认注销」→ **新期望** `200/20000` 成功注销（由新测试 `TestAccountCancelNoPassword3615` 断言本地软删 + IAM 终态 + 审计）。依据：#3615「应改为不需要」。
- `backend/handlers/user_account_cancel_test.go:488-489` 注释「four confirmation failures (40002 ×3, 40923 ×1)」同步改为三条既有负例；`TestAccountCancelConfirmAndPassword3168` 移除缺密码期望，不改 40002 confirm_text 与 40923 错误密码断言。
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:203-224`（R2）：密码输入框存在且 `type='password'`、控制台 token `R2_PASSWORD_INPUT` 原值为 1 → **新期望** 无 `account-cancel-password-input`、页面不含「登录密码」、该 token 改为 0。
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx:320-399`（R5）：40923 密码错误行内、42900 频控倒计时 + 密码保留、42300 锁定倒计时 → **移除**（页面不再有密码输入/不发送 password，这些响应不再可达）；保留并继续断言 40924 终态禁用、50000 可重试，补 40303 员工终态禁用与 40002 行内错误。脚本内旧的 `R5_PASSWORD_RETAINED`/`R5_THROTTLE_*`/`R5_LOCKED_*` token 不再产出。
- 文档化契约翻转（需 Core Update）：`docs/spec/api/api.md:924,930,955`、`docs/spec/ui/ui.md:2074,2084-2086`、`docs/spec/features.md:54` 的「无微信绑定必填密码 / 密码框必需」→「注销不再要求输入登录密码；页面不展示密码输入框；旧客户端可选 password 仍兼容」。依据：#3615。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客在注销页输入确认文本后不填密码提交，收到 40002「请输入登录密码以确认注销」，注销失败 | 无微信绑定的顾客（`ResolveUserOpenid` 返回空）在 `/account-cancel` 只填确认文本提交 | 后端步骤 9 在 `password == "" && openid == ""` 时硬性 40002；未区分「无密码」与「密码错误」 | 既有 R4 测试把「无微信绑定缺密码 → 40002」当作预期固化；R5 前端只测密码框存在 | 同一端点携带错误密码仍应 40923；有微信绑定免密路径 R5 已存在 | 删除强制密码门槛；保留可选 password 校验分支；前端移除密码输入并只提交 confirm_text | R1：新测试无绑定无密码真实路由 → 200/20000 + 本地软删 + IAM deleted + 旧 40002 token 为 0；R2：`render(` 页面无密码框 + 请求体无 password + `fireEvent` 提交成功 | 前端不再展示密码字段、请求体断言无 password；后端新测试固定无密码成功 |
| 前端页面仍显示「登录密码」输入框与「请输入登录密码以确认注销」提示，用户误以为必须填写账号密码 | 打开注销确认页（H5/weapp 共用 jsx） | `AccountCancel.jsx` 保留密码状态/输入/错误分支，沿袭旧 D2 设计 | page-smoke R2 断言密码框存在，未断言不存在；无请求体断言 | H5 与 weapp 共用同一 jsx；weapp 薄壳自动继承 | 删除密码输入区块、passwordError、40923/42900/42300 分支与倒计时状态 | R2：渲染断言 `queryByTestId('account-cancel-password-input')` 为 null、body 不含「登录密码」；R3：fresh H5/weapp 构建 + 既有页面回归 | R2 新增 `FRONTEND_PASSWORD_INPUT_ABSENT` 与请求体无 password 双断言；R5 旧 token 不再存在 |
| 删除密码要求过宽把「确认文本」也删掉，误触注销无二次确认 | 误把整页表单/校验删除 | 修复如果同时移除 `confirm_text` 校验或按钮门控 | 已有 R3 逐字确认客户端拦截仅覆盖 mismatch 不发请求 | 其他危险操作二次确认（删除证件照等） | 只移除密码要求；保留逐字确认输入与 mismatch 40002/行内错误 | R2/R3：原有确认文本拦截断言保留并通过；R4 后端 confirm_text 缺失/不符仍 40002 | 计划明确 Out of Scope「不取消逐字确认」；R1 保留 40002 负例 |
| 删除强制密码门槛时误删可选密码校验/频控，导致旧客户端携带密码可免校验注销 | 旧版客户端仍发送 `password` 字段 | 误将整个步骤 9 删除而非仅删除 `password == ""` 门槛 | #3214/#3270 仅测「带密码」路径；若不回归会漏 | 登录/注销共用凭据频控与 423 映射 | 仅删除强制门槛；保留 `password != ""` 的 throttle/VerifyPassword/423 分支 | R1 说明运行 `TestCancelLockout3270` 与 `TestAuthThrottleCancelAccountDimension3214` 回归通过；既有 `TestAccountCancelConfirmAndPassword3168` 的 40923 保留 | 保留旧测试名并纳入 r1 定向集合；契约 R1 要求 `BACKEND_TESTS_EXIT` 为 0 |
| 后端无密码成功路径只改了返回码，但没有完成本地软删/IAM 终态/审计，形成假成功 | 删除 40002 后直接继续原流程但遗漏写入分支 | 修复若提前 return 200 或跳过 IAM/本地事务 | 旧测试只断言 40002，从不走无密码成功路径 | 微信绑定免密成功路径 R5 已有，但无绑定无密码是首次 | 无密码请求沿原唯一一次 IAM 写 + 本地 soft-delete + SELF_CANCEL 审计路径执行 | R1：新测试断言 HTTP 200、本地 deleted、IAM status deleted、IAM writes=1、审计 has_credential=false | 新测试同时断言响应码与两侧终态，不只断言 200 |
| 文档仍写「无微信绑定的账户必填密码」，后续开发者按文档加回校验 | 后续修改注销端点时查阅 api.md/ui.md/features.md | 核心文档未同批更新 | 既有文档断言只测旧字段存在，不测新口径 | api §2.4.3/2.4.4 对注销密码路径的描述、features 账号注销条目 | 先 Core Update 三份文档，r4 静态 grep 新旧口径 | R4：新口径短语命中 3 份文档，旧契约片段命中数为 0 | 计划标记 `[Core Update Required]`；R4 双向前缀/负向断言纳入合同 |
| weapp 仍渲染不支持控件或构建失败（共享 jsx 改动后两端不一致） | 修改共享 `AccountCancel.jsx` 使 weapp 产物异常 | JSX 中误用原生 HTML 标签或引入 Node-only 依赖 | 仅 H5 page-smoke 不够覆盖 weapp 构建 | H5/weapp 共用页面的跨端渲染约束 | 保持 Taro 组件（`View`/`Text`/`Input`/`ScrollView`/`Button`），删改不引入原生标签 | R3：fresh `vue`/Taro `build:h5` 与 `build:weapp` exit 0，wxml 原生 HTML 探针计数为 0 | R3 固定双端 fresh 构建 + 原生标签探针；页面 smoke 用 `render(`/`fireEvent` |
| 页面移除密码后仍保留死分支/未使用 import 导致 lint 失败或审计死代码 | 删除密码状态但残留 `passwordError`/`flushAsync` 等引用 | 局部删除不彻底 | 无 ESLint no-undef 断言在旧测试 | 同文件其他错误分支（cooldown、typePassword） | 整体清理密码相关状态/分支/常量/helper，保留必要 import | R3：ESLint 退出码 0 且 no-undef 计数 0；page-smoke 全文件通过 | R3 纳入契约；旧 R5 密码分支断言同步删除而非跳过 |
| 历史证据 runner（#3168/#3169/#3214/#3270）与新语义冲突被误改/误判 | 为让旧脚本通过而修改旧合同或旧 artifacts | 语义变更影响旧测试文件（同一测试被旧 runner 引用） | 旧 runner 固定旧 FIX_REF；当前测试文件已被翻转 | #3168 R4 缺密码、#3169 R2/R5 密码分支 | 不修改历史 runner/artifacts；仅翻转活跃源码断言并在本单 runner/计划中记录新契约 | R1/R2/R3 新 runner 以新语义独立验收；旧 runner 留在历史 commit 证据 | Out of Scope 明确冻结历史 runner；新合同 token 独立命名避免冲突 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端无密码注销成功：无微信绑定顾客仅提交 confirm_text → 200/20000，IAM 终态 deleted + 本地软删 + 审计，且旧 40002 行为消失；可选 password 旧路径与频控/锁定回归不破坏；后端编译通过 | `backend/handlers/user_account_cancel.go`、`backend/handlers/user_account_cancel_test.go` | `bash scripts/verify-3615.sh r1`（`cd backend && go build ./...` + 编译冒烟 + `go test ./handlers -run ... -count=1 -v`；真实 gin 路由 `POST /api/user/account/cancel`） | 无微信绑定 active 顾客；body 仅 `{"confirm_text":"注销账号"}`；fixture 状态 openid 空、bindings=0；旧客户端错误密码仍触发 40923 | backend（Go） | HTTP 200 / code 20000；本地 `deleted_at` 非空 + `status=deleted`；IAM status deleted 且生效写 1 次；`SELF_CANCEL` 审计 1 行且 has_credential=false；旧「缺密码 → 40002」计数为 0；`BACKEND_BUILD_EXIT`、`BACKEND_COMPILE_EXIT`、`BACKEND_TESTS_EXIT` 均为 0；定向含 #3214/#3270 注销回归用例 | `bash scripts/verify-3615.sh r1` → `docs/evidence/3615/R1-backend-no-password.txt` |
| R2 前端注销页不再展示密码框/登录密码文案，提交体仅含 confirm_text 且成功 toast（真实 `render(` + `fireEvent` + 请求体捕获） | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` | `bash scripts/verify-3615.sh r2`（Node 22 vitest jsdom `render(` + `fireEvent` + `waitFor`，`-t '#3615 无密码注销'`） | mock API `POST /api/user/account/cancel` 返回 200/20000；输入「注销账号」点击提交 | mobile H5（共用 jsx，jsdom shim 渲染验证） | 页面无 `account-cancel-password-input` 且 body 不含「登录密码」/「请输入登录密码以确认注销」；请求 `options.body` 解析后 `confirm_text` 为「注销账号」且无 `password` 键；toast 调用「账号已注销」；`FRONTEND_*` token 全 1、`FRONTEND_VITEST_EXIT` 为 0 | `bash scripts/verify-3615.sh r2` → `docs/evidence/3615/R2-frontend-no-password.txt` |
| R3 前端回归 + H5/weapp fresh 构建 + wxml 原生日标探针 + ESLint（真实 `render(`/`fireEvent` 全文件回归） | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx` | `bash scripts/verify-3615.sh r3`（Node 22：ESLint + 全文件 vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用；页面原有 R1/R3/R4/R6 回归场景继续跑 | H5 + weapp 构建与 mobile 回归 | ESLint exit 0 且 no-undef 计数 0；`account-cancel-3169.test.jsx` 全文件通过（含 R5 更新后的 40924/40303/50000 分支）；H5/weapp 构建 exit 0；weapp 产物 wxml 原生 HTML 命中原生标签计数 0 | `bash scripts/verify-3615.sh r3` → `docs/evidence/3615/R3-regression-build.txt` |
| R4 核心文档同步修订：api.md 声明注销不再要求密码且 password 仅旧客户端可选；ui.md 不展示密码输入框；features.md 更新；旧契约片段归零（静态 grep） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md` | `bash scripts/verify-3615.sh r4`（`grep -F` 新旧口径计数，无网络无 DB） | fix commit 后工作树；三份文档已按 Core Update 修订 | docs（Markdown 静态断言） | api.md 命中「注销不再要求输入登录密码」+「password 仅保留为旧客户端可选字段」；ui.md 命中「不展示登录密码输入框」；features.md 命中「注销不再要求输入登录密码」；旧片段 `无微信绑定的账户缺 \`password\``、`密码/微信身份校验`、`登录密码（微信登录账户可留空）` 命中数为 0 | `bash scripts/verify-3615.sh r4` → `docs/evidence/3615/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | command | Go 定向测试走真实生产 handler + gin 路由 + testfixtures 一次性 DB；含编译/构建退出码与 token 断言 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` 渲染注销页并断言请求体 |
| R3 | render+command | vitest 全文件回归（`render`/`fireEvent`）+ ESLint + fresh H5/weapp 构建 + wxml 探针 |
| R4 | static | 三份核心文档文字口径静态 grep 校验 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | active 顾客 fixture：`openid=""`、`bindings=0`、无进行中订单/未结清账单；请求 body `{"confirm_text":"注销账号"}`；IAM 状态机 fake 初始 active；回归集含错误 password 请求 | `bash scripts/verify-3615.sh r1`（`cd backend` 编译 + `go test ./handlers -run ...` 真实 gin 路由） | `docs/evidence/3615/R1-backend-no-password.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`NO_PASSWORD_HTTP=200` `NO_PASSWORD_CODE=20000` `NO_PASSWORD_LOCAL_DELETED=1` `NO_PASSWORD_IAM_DELETED=1` `NO_PASSWORD_IAM_WRITES=1` `NO_PASSWORD_AUDIT_HAS_CREDENTIAL=0` `NO_PASSWORD_OLD_REQUIRED=0` `BACKEND_BUILD_EXIT=0` `BACKEND_COMPILE_EXIT=0` `BACKEND_TESTS_EXIT=0` | 无密码请求仍返回 400/40002（旧行为）或本地/IAM 未达终态或出现二次 IAM 写或审计缺失 → 对应 `NO_PASSWORD_*` 不满足即 FAIL；构建/编译/定向测试非 0 → `BACKEND_*_EXIT` 失败；若删除可选密码校验导致错误密码不再 40923 → 回 `TestAccountCancelConfirmAndPassword3168` 失败 |
| R2 | H5 env；`render(` `AccountCancel`；mock `/user/account/cancel` 返回 200/20000；`fireEvent.input` 输入「注销账号」，`fireEvent.click` 提交；旧文案/未输入密码场景为正例 | `bash scripts/verify-3615.sh r2`（vitest jsdom `account-cancel-3169.test.jsx -t '#3615 无密码注销'`） | `docs/evidence/3615/R2-frontend-no-password.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`FRONTEND_PASSWORD_INPUT_ABSENT=1` `FRONTEND_PASSWORD_LABEL_ABSENT=1` `FRONTEND_REQUEST_NO_PASSWORD=1` `FRONTEND_REQUEST_CONFIRM_TEXT=1` `FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT=1` `FRONTEND_VITEST_EXIT=0` | 页面仍渲染 `account-cancel-password-input` 或含「登录密码」 → `FRONTEND_PASSWORD_INPUT_ABSENT`/`FRONTEND_PASSWORD_LABEL_ABSENT` 为 0；请求体含 `password` 键或 `confirm_text` 不为「注销账号」→ `FRONTEND_REQUEST_NO_PASSWORD`/`FRONTEND_REQUEST_CONFIRM_TEXT` 为 0；旧错误文案仍在 body → `FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT` 为 0；vitest 失败 → `FRONTEND_VITEST_EXIT` 非 0 |
| R3 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；ESLint 两改动前端文件；`account-cancel-3169.test.jsx` 全文件（含更新后的 R2/R5 与 #3615 describe）；fresh `dist-h5`/`dist-weapp` 构建与 wxml 探针 | `bash scripts/verify-3615.sh r3`（ESLint + vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3615/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 fixture/既有断言失败 → `MOBILE_VITEST_EXIT` 非 0；ESLint 失败或 `no-undef` 非 0 → `MOBILE_ESLINT_*` 失败；H5/weapp 构建失败 → `MOBILE_*_BUILD_EXIT` 非 0；weapp 产物 wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT` 非 0；跑全量 `npm run smoke`/`go test ./...` 无 `-run` → P20 `E_LOCAL_FULL_SUITE` |
| R4 | 仓库内三份核心文档真身（api.md §2.4.2-2.4.4、ui.md §2.26、features.md §5）修订后文本；旧片段作为负向对照 | `bash scripts/verify-3615.sh r4`（`grep -F` 命中计数，无网络无 DB） | `docs/evidence/3615/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_3615=1` `DOC_UI_3615=1` `DOC_FEATURES_3615=1` `OLD_PASSWORD_DOC_HITS=0` | 三份文档任一缺少新口径 → 对应 `DOC_*` 为 0；仍残留「无微信绑定的账户缺 `password`」/「密码/微信身份校验」/「登录密码（微信登录账户可留空）」之一 → `OLD_PASSWORD_DOC_HITS` 非 0，FAIL |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3615`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{NO_PASSWORD_HTTP, NO_PASSWORD_CODE, NO_PASSWORD_LOCAL_DELETED, NO_PASSWORD_IAM_DELETED, NO_PASSWORD_IAM_WRITES, NO_PASSWORD_AUDIT_HAS_CREDENTIAL, NO_PASSWORD_OLD_REQUIRED, BACKEND_BUILD_EXIT, BACKEND_COMPILE_EXIT, BACKEND_TESTS_EXIT}`；R2 `{FRONTEND_PASSWORD_INPUT_ABSENT, FRONTEND_PASSWORD_LABEL_ABSENT, FRONTEND_REQUEST_NO_PASSWORD, FRONTEND_REQUEST_CONFIRM_TEXT, FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT, FRONTEND_VITEST_EXIT}`；R3 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`；R4 `{DOC_API_3615, DOC_UI_3615, DOC_FEATURES_3615, OLD_PASSWORD_DOC_HITS}`。
- language：用户文案逐字断言：页面不含「登录密码」「请输入登录密码以确认注销」；确认输入占位「请输入「注销账号」以确认」保留；成功 toast「账号已注销」保留；后端无密码成功 message「注销成功」。
- derived values：所有布尔 token 取 0/1；所有 exit token 为 0；`OLD_PASSWORD_DOC_HITS` 为 0；`NO_PASSWORD_IAM_WRITES` 为 1。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件）；`evidence.json` 的 `commit` 等于最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 不满足即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3615.sh r1` | `docs/evidence/3615/R1-backend-no-password.txt` | `NO_PASSWORD_HTTP=200` `NO_PASSWORD_CODE=20000` `NO_PASSWORD_LOCAL_DELETED=1` `NO_PASSWORD_IAM_DELETED=1` `NO_PASSWORD_IAM_WRITES=1` `NO_PASSWORD_AUDIT_HAS_CREDENTIAL=0` `NO_PASSWORD_OLD_REQUIRED=0` `BACKEND_BUILD_EXIT=0` `BACKEND_COMPILE_EXIT=0` `BACKEND_TESTS_EXIT=0` | 同左 | 无密码请求仍 400/40002 或本地/IAM 未终态或写次数不为 1 → `NO_PASSWORD_*` 不符；编译/构建/定向测试失败 → `BACKEND_*_EXIT` 非 0；删除可选密码校验致错误密码不再 40923 → 定向测试失败 | dev |
| R2 | `bash scripts/verify-3615.sh r2` | `docs/evidence/3615/R2-frontend-no-password.txt` | `FRONTEND_PASSWORD_INPUT_ABSENT=1` `FRONTEND_PASSWORD_LABEL_ABSENT=1` `FRONTEND_REQUEST_NO_PASSWORD=1` `FRONTEND_REQUEST_CONFIRM_TEXT=1` `FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT=1` `FRONTEND_VITEST_EXIT=0` | 同左 | 页面仍出现密码框或「登录密码」→ 对应 `FRONTEND_*_ABSENT` 为 0；请求体含 password 或 confirm_text 不符 → `FRONTEND_REQUEST_*` 为 0；旧错误文案仍在 → `FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT` 为 0；vitest 失败 → `FRONTEND_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3615.sh r3` | `docs/evidence/3615/R3-regression-build.txt` | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | ESLint 失败或 no-undef 非 0 → `MOBILE_ESLINT_*` 不符；页面回归/新测试失败 → `MOBILE_VITEST_EXIT` 非 0；H5/weapp 构建失败 → `MOBILE_*_BUILD_EXIT` 非 0；wxml 命中原生 HTML 标签 → `WEAPP_RAW_HTML_COUNT` 非 0 | dev |
| R4 | `bash scripts/verify-3615.sh r4` | `docs/evidence/3615/R4-docs.txt` | `DOC_API_3615=1` `DOC_UI_3615=1` `DOC_FEATURES_3615=1` `OLD_PASSWORD_DOC_HITS=0` | 同左 | 任一文档缺新口径 → 对应 `DOC_*` 为 0；旧密码必填/密码框片段残留 → `OLD_PASSWORD_DOC_HITS` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3615/R1-backend-no-password.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3615/R2-frontend-no-password.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3615/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3615/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 注销端点注册 = `backend/main.go` 的 `userOptionalAuth.POST("/user/account/cancel", ...)`（`bash scripts/api-endpoint-check.sh --extract` 可复现）；② 现有强制密码逻辑 = `backend/handlers/user_account_cancel.go:307-320`；③ 页面字段/请求 = `frontend-mobile/src/pages/AccountCancel.jsx:215-254,294-311`；④ 文档权威 = `docs/spec/api/api.md` §2.4.2-2.4.4、`docs/spec/ui/ui.md` §2.26、`docs/spec/features.md` §5；⑤ 旧断言位置见「被翻转的既有断言」。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n '登录密码（微信登录账户可留空）\|请输入登录密码以确认注销' origin/develop -- backend frontend-mobile docs`（应仅见本计划待改位置，确认无人先改）；`git log -1 -- backend/handlers/user_account_cancel.go frontend-mobile/src/pages/AccountCancel.jsx docs/spec/api/api.md docs/spec/ui/ui.md docs/spec/features.md`；若同区域已被他人修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/user/account/cancel` | `backend/main.go:759-760` 路由注册；`frontend-mobile/src/pages/AccountCancel.jsx:232` 既有调用 | 本单修改其无密码分支语义（不改路径/方法/鉴权组） |

  `bash scripts/api-endpoint-check.sh --check`（上述端点文件）：`OK=1 UNKNOWN=0 TOTAL=1`。
- **工具预检**：① backend 定向测试走 `testfixtures.SetupTestDB` + 真实 gin 路由，需要一次性 test DB env（`POSTGRES_PORT=15433`、`TUNELOOP_TEST_DB=tuneloop_test_3615`）；盲区：不覆盖真实 IAM 部署（由 fake stateful IAM double 模拟 IAM `PUT` `users/:id` 与 status 回读，沿用 #3168 口径）；② page-smoke vitest/jsdom shim 盲区：不等于微信真机原生跳转/真机渲染，由 R3 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针 + 既有页面回归补充；真机/预生产复测不在本单范围；③ `select-checks.sh` 输出见头部，未选模块按内联最小步骤处理，不打开未选模块，记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。
- **数据初始化/执行顺序**：先 Core Update 三份文档 → 改后端 handler + 翻转/新增后端测试 → 改前端 `AccountCancel.jsx` + 更新 page-smoke 测试 → 新增 `scripts/verify-3615.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3615.sh all` 生成 R1–R4 产物 → 生成 `docs/evidence/3615/evidence.json` 与 `pre-ready-3615.json`（`/work` 通过 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 注销不再要求输入登录密码：后端删除 `password == "" && openid == ""` 的 40002 门槛；所有顾客（有/无微信绑定）均可无密码注销 | Architect（本计划锁定，依据 #3615「应改为不需要」） | 已锁定：R1「无绑定无密码 → 200/20000 + IAM 终态 + 本地软删」与旧 40002 消失断言 | 无 |
| D2 前端 `AccountCancel` 页面移除登录密码输入框与密码相关错误/倒计时分支；提交体仅 `{"confirm_text":"注销账号"}`；逐字确认文本保留（防误触），不在本单取消 | Architect | 已锁定：R2 断言密码框/登录密码文案不存在 + 请求体无 password；R3 回归确认文本拦截仍有效 | 若 Owner 要求连确认文本也移除，另立产品决策 Issue，不在本单静默扩大 |
| D3 旧客户端兼容：`password` 字段保留为可选；携带时仍执行 IAM 密码校验、42900 频控与 42300 锁定映射（#3214/#3270 合同不变） | Architect | 已锁定：仅删除强制门槛，保留 `password != ""` 分支；R1 定向回归 `TestCancelLockout3270`/`TestAuthThrottleCancelAccountDimension3214` 与 40923 断言 | 无 |
| D4 核心文档冲突：`[Core Update Required]`，先按 `## Core Update` 修订 `docs/spec/api/api.md` §2.4.2-2.4.4、`docs/spec/ui/ui.md` §2.26、`docs/spec/features.md` §5 再改代码；`docs/ops/account-lifecycle.md` 无需改（未声明顾客密码必填） | Architect | 已锁定：三份文档纳入 Files/R4 静态断言 `DOC_*` 与旧片段归零 | 无 |
| D5 重复 Issue：#3614 与本单标题/正文相同（同一作者、无 agent 标签），本单 #3615 为已认领执行目标；不重复实现，待 #3615 完成时由 Owner/流程关闭重复项；#3612「入口迁移"会员中心"」是独立任务（改 Setting/MembershipCenter），不在本单范围 | Architect | 已锁定：Out of Scope 记录 #3612/#3614，不触碰 Setting/MembershipCenter | 若 Owner 要求合并处理 #3612，另走依赖/新计划 |
| D6 标签与检查模块：`Tags: bug, code:go, code:js, frontend-ux, api-contract`；已选并读取 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`api-path-check`；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤，记录 `SKIP:CHECK_NOT_SELECTED`；无 `WARN:CHECK_UNKNOWN_TAG` | Architect | 已登记 | 无 |
| D7 历史证据冻结：不修改 `scripts/verify-3168.sh` / `verify-3169.sh` / `verify-3214.sh` / `verify-3270.sh` 及其历史 artifacts；本单以新 runner `scripts/verify-3615.sh` 与翻转后的活跃测试独立验收 | Architect | 已锁定：R1/R2/R3 新合同 token 命名独立；历史 runner 保持 pinned commit | 无 |

## Out of Scope

- 不取消逐字确认文本「注销账号」输入校验（仍保留客户端拦截 + 服务端 40002），只取消登录密码必填。
- 不删除后端对旧客户端可选 `password` 的校验/频控/423 映射；不改 #3214/#3270 已关闭合同的现有测试行为。
- 不改注销端点路径、方法、鉴权组（`userOptionalAuth`）、IAM 唯一写/终态复核、本地软删事务、订单/账单阻断、员工守卫、审计字段与 `docs/ops/account-lifecycle.md`。
- 不处理 #3612（注销入口从设置/平台规则迁移到会员中心，`Setting.jsx`/`MembershipCenter.jsx` 不在本单）；不处理重复 #3614 的关闭操作；不处理 PC 端账号管理后台。
- 不修改历史证据 runner（#3168/#3169/#3214/#3270）及 `docs/evidence/<旧Issue>/` artifacts；不修改 `frontend-mobile/src/pages-weapp/account-cancel/index.tsx` 薄壳（共用 jsx 已覆盖）。
- 不运行全量 `go test ./...`（无 `-run`）/ `npm run smoke` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担；analyze 阶段不运行任何重命令）；不包含预生产真机复测与小程序上传发布。

### Workload

- Size: L
- Basis: 8 个非证据变更文件（后端 handler + 后端测试 + 前端页面 + page-smoke 测试 + 新 verify runner + 3 份核心文档）+ API 契约行为变更 + 4 条证据行；无 migration/新外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/user_account_cancel.go`
- `backend/handlers/user_account_cancel_test.go`
- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3169.test.jsx`
- `scripts/verify-3615.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`

证据产物：

- `docs/evidence/3615/plan.md`
- `docs/evidence/3615/R1-backend-no-password.txt`
- `docs/evidence/3615/R2-frontend-no-password.txt`
- `docs/evidence/3615/R3-regression-build.txt`
- `docs/evidence/3615/R4-docs.txt`
- `docs/evidence/3615/evidence.json`
- `docs/evidence/3615/pre-ready-3615.json`

*Model: DeepSeek V4.1 Flash 1214*

