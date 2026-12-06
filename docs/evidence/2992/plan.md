## Accepted Plan — #2992 合并后「设置登录账号」必须校验会话身份（服务端 expect_iam_sub + 客户端预检）（rev 1）

Tags: code:go, code:frontend, code:test, bug, doc

### 0. 结论摘要

缺陷成立，且有两层根因（缺一层都不够）：

| 层 | 现状（代码证据） | 后果 |
|---|---|---|
| 客户端 | `frontend-mobile/src/pages-weapp/credentials/Credentials.jsx:43` 只用 `getToken()` 的**存在性**判断登录态；`:98` 直接把 `{username, password}` PUT 到 `/api/users/me` | 谁的 token 在本地，就改谁的凭据。合并成功页 `Bind.jsx:207` 只把**目标账户 A 的建议用户名**作为 query 传入，从未校验「当前会话是不是 A」 |
| 服务端 | `backend/handlers/user_staff.go:1982` `UpdateCurrentUser` 恒用 `middleware.GetUserID(ctx)`（JWT `sub`）作为写入主体，请求体**无法表达目标身份** | 即便客户端带错意图，服务端也只能「按会话写」；无从拒绝、无审计 |

本次事故链（预生产 v1.0.110）：手机残留 163 的会话 → 合并页成功（A 获得员工关系）→ 点「设置登录账号」→ 页面预填 A 的 `13900002263` 却把 `1390000226`/`Debug@2027` 写进 163。

**修法（三层）**：

1. **客户端预检**：`Credentials` 读取 `?to_user_id=`，与当前 token 的 `sub`（`services/api.js` 已导出 `parseJWT`）比对；不一致 → **不渲染表单**、清本地会话、中文提示并引导重新微信登录（复用 `resolveLogin`）。
2. **服务端强制**：`PUT /api/users/me` 新增可选字段 `expect_iam_sub`；当请求**写凭据**（`username` 或 `password` 非空）且 `expect_iam_sub` ≠ 会话 `sub` → `403` + `40304`，**不调用 IAM、不写本地**，并落 `audit_logs` + 结构化日志。
3. **文案收敛**：IAM 409 的 username/email/phone 三类冲突统一中文（复用既有 `iamConflictField`，`user_staff.go:2797`），消除 ASCII 外溢。

不选 Issue 的「方案 B（一次性 credential_ticket）」：需要新增服务端状态与跨端契约，安全收益与 `expect_iam_sub` 重叠，先做低面版本（见 D1、§11）。

### 1. Decision Lock

| 决策项 | 结论 | 依据 / 责任人 | 未锁定时的处理 |
|---|---|---|---|
| **D1** 修法形态 | **「客户端预检 + 服务端 `expect_iam_sub` 强制」**，不采用「合并成功即清 token」（Issue 方案 A 的字面实现）。正常路径（会话已是 A）不打断；异常路径（残留他人会话）在**进入表单前**拦截并强制重登 —— 与方案 A 的安全结果等价 | Architect。依据：Issue 期望 1「进入设置前必须确认会话属于 A」+ 期望 2「`PUT /api/users/me` 命中非目标账户应 400/403 且可观测」；`#2446` 合并后直达入口保留 | 已锁定。**残留风险（接受）**：用户关闭合并页后经无 `to_user_id` 的深链打开设置页 → 页面只表现为「为当前登录账号设置凭据」，不声称是 A，服务端仍按会话写入（无跨账号误写） |
| **D2** 新错误码 | **`40304`**（403 家族，语义「会话主体 ≠ 请求声明的目标」），中文「当前登录的账号不是目标账号，请重新登录后再设置」；前端 `ERROR_CODE_MAP` 同批登记。**不改** 40300/40301/40303 既有语义 | Architect。`grep` 实测 `backend` 未占用 40304；`errorMessages.js:27-29` 现有 40300/40301/40303 映射不重叠 | 已锁定 |
| **D3** 校验触发面 | 仅当请求**写凭据**（`username` 非空 **或** `password` 非空）时校验 `expect_iam_sub`；纯资料更新（姓名/昵称/头像/证件）不因该字段被拒 | Architect。依据：Issue 期望 2 只约束 username/password；扩大面会误伤既有资料页（`EditProfile`） | 已锁定 |
| **D4** 冲突文案 | 复用 `iamConflictField(err)`；username → 保持既有「用户名已被占用，请换一个」（`update_current_user_2446_test.go:137` 既有断言不变），email → 「邮箱已被占用，请换一个」，phone → 「手机号已被占用，请换一个」，未知 → 「资料与已有账号冲突，请检查用户名/邮箱/手机号」；HTTP 码仍 `409` + `40900` | Architect。「check the neighbors」：同一 handler 的 email/phone 分支当前会把 IAM 英文原文直接透传 | 已锁定 |
| **D5** 观测 | 结构化日志 `[UpdateCurrentUser] identity mismatch session_sub=<sub> expect_sub=<expect>` + `audit_logs`（`action=user.credentials_identity_mismatch`，`resource_type=user`，`resource_id=会话 sub`，`details={expect_iam_sub, has_username, has_password}`）；`tenant_id` 取本地 `users.tenant_id`（顾客行可能为零 UUID），取不到用零 UUID 兜底（列是 `uuid not null`，空串会插入失败） | Architect。`models/audit_log.go:7` `tenant_id type:uuid;not null` 实测；`audit_helper.go:22` 是唯一写入入口 | 已锁定 |
| **D6** 不改的身份语义 | `needs_credentials` 派生（`needsCredentialsSetup`，`user_staff.go:2616`）与 Profile「设置登录账号」入口（`Profile.jsx:619`）保持不变；不新增「合并后强制重登」状态机 | Architect。避免与 `#2446` 既有验收冲突 | 已锁定 |

> `historical_baseline` / `target_semantics`：本单矩阵行全部为 **`target_semantics`**；`historical_baseline` 仅出现在 §9 的旧值列。

### 2. Input Truth & Tool Preflight

- **Source of truth**：Issue #2992 时间线（IAM 日志 `[WX-MERGE]`、`wx-login-select`、`password grant`、IAM/本地 DB 证据）；代码：`Credentials.jsx:43,98`、`Bind.jsx:200-210`、`user_staff.go:1982-2060`、`errorMessages.js:13-29`、`api.js:333-348`（`getToken`）、`api.js:316-325`（`parseJWT`）。
- **身份键唯一性（必须成立才能比对）**：JWT `sub` = IAM user id = 合并响应 `to_user_id`。证据：beaconiam `internal/auth/handler.go:2249` 返回 `to_user_id: toID.String()`（IAM user uuid）；tuneloop 侧 `middleware.GetUserID(ctx)` 取 JWT `sub`，事故日志 `sub=22bfb6d9…`（163 的 IAM id）与之同源。
- **端点权威（Endpoint Table Rule）**：本单只涉及 `GET /api/users/me` 与 `PUT /api/users/me`；`bash scripts/api-endpoint-check.sh --check <计划文件>` = `OK=2 UNKNOWN=0`（`backend/main.go:836-837` 注册于 `userOptionalAuth`）。
- **开工基线**：`origin/develop`（当前 `21fd2f231`）。开工前 `git fetch origin --prune`，并复核 `grep -n "getToken()\|to_user_id\|needs_credentials" frontend-mobile/src/pages-weapp/credentials/Credentials.jsx frontend-mobile/src/pages-weapp/bind/Bind.jsx`，与 §3 不一致 → 以实测为准并先回写计划（`root_cause: plan_gap`）。
- **损坏输入拒绝**：`scripts/verify-2992.sh` 任一步骤缺工具（`go` / `node` / `npx`）→ 输出 `INFRA_MISSING` 且 exit 2，不得打印 PASS；`frontend-mobile/node_modules` 不存在 → 同上；`npm run build:weapp` 需要 Node 22（脚本内 `nvm use 22` 失败即 `INFRA_MISSING`，不得降级到其它 Node 版本静默继续）。
- **工具盲区（实现时必须手工覆盖）**：
  1. `parseJWT` 在 weapp 依赖 `frontend-mobile/src/platform/polyfill.js` 的 `atob`（JSCore 无全局 atob）；**禁止**改用 `Buffer` / `window.atob` / `TextDecoder`。
  2. 页面测试必须经 `scripts/page-smoke/setup.js`（`makeToken()` → `sub=user-1`）；`Taro.getCurrentInstance().router.params` 在 jsdom 下由 `taro-stub.js` 从 `window.location.search` 解析 —— 断言 URL 参数要 `window.history.replaceState({}, '', '/credentials?to_user_id=...')`。
  3. 后端用例复用 `backend/handlers/update_current_user_2446_test.go:34` 的 `setupCredentialTest`（httptest IAM + `services.SetIAMInternalURLForTesting` + 注入 `ContextKeyUserID`/`ContextKeyTenantID`）；不要另建 IAM 真实连接。
  4. `audit_logs.tenant_id` 是 `uuid not null`：顾客上下文 `middleware.GetTenantID(ctx)` 为空 → **必须**回退本地 `users.tenant_id`，否则审计行插入失败、期望 2「可观测」落空（测试要断言行存在，不能只看日志）。
  5. 只比 `to_user_id` 与 `sub` 时须忽略大小写（UUID 十六进制大小写不敏感），且空 `to_user_id` 视为「无声明目标」而不是「不匹配」。
- **禁止**：把 `to_user_id` 当作可信来源（服务端必须用会话 `sub` 判定）；改 `api.js` 的 `getToken`/`parseJWT` 语义；在 `Credentials.jsx` 内新增第二套会话清理实现（复用既有 `storage.removeItem` 清单，见 §11）。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 服务端目标身份强制（匹配 / 不匹配 / 缺省 / 非凭据更新） | `backend/handlers/user_staff.go`、`backend/handlers/update_current_user_expect_2992_test.go` | `bash scripts/verify-2992.sh r1` | `PUT /api/users/me` 四种请求：`expect_iam_sub`=会话 sub + 新密码；`expect_iam_sub`=他人 sub + 新密码；无 `expect_iam_sub` + 新密码；`expect_iam_sub`=他人 sub + 仅改 `name` | 后端（Go 定向 handler 用例） | `EXPECT_MATCH_ALLOW=1`、`EXPECT_MISMATCH_DENY=1`、`MISMATCH_CODE=40304`、`MISMATCH_NO_IAM_CALL=1`、`MISMATCH_NO_LOCAL_WRITE=1`、`MISMATCH_AUDIT_ROW=1`、`EXPECT_ABSENT_ALLOW=1`、`NON_CREDENTIAL_IGNORES_EXPECT=1`、`R1_MISMATCH=0` | R1 |
| R2 IAM 409 冲突文案中文收敛（username/email/phone + 大写变体） | `backend/handlers/user_staff.go`、`backend/handlers/update_current_user_expect_2992_test.go` | `bash scripts/verify-2992.sh r2` | `PUT /api/users/me` 命中 IAM 409：`username already exists`、`Username already exists`、`email already exists`、`phone already exists` | 后端（Go 定向 handler 用例） | `CONFLICT_USERNAME_ZH=1`、`CONFLICT_EMAIL_ZH=1`、`CONFLICT_PHONE_ZH=1`、`ASCII_LEAK=0`、`R2_MISMATCH=0` | R2 |
| R3 设置页身份预检与提交意图（`render(` + `@testing-library`，DOM 断言） | `frontend-mobile/src/pages-weapp/credentials/Credentials.jsx`、`frontend-mobile/src/services/errorMessages.js`、`frontend-mobile/scripts/page-smoke/credentials-identity-2992.test.jsx` | `bash scripts/verify-2992.sh r3` | `render(` 四种：`?to_user_id=user-2`（与 token `sub=user-1` 不匹配）；`?to_user_id=user-1`（匹配）；无 `to_user_id`；服务端返回 `40304` | weapp 源（jsdom 真实 render） | `MISMATCH_BLOCKS_FORM=1`、`MISMATCH_ALERT_ZH=1`、`MISMATCH_CLEARS_TOKEN=1`、`MATCH_ALLOWS_FORM=1`、`PUT_EXPECT_PRESENT=1`、`PUT_EXPECT_MATCHES_TOKEN=1`、`FORBIDDEN_40304_HANDLED=1`、`R3_MISMATCH=0` | R3 |
| R4 合并页传递目标身份 | `frontend-mobile/src/pages-weapp/bind/Bind.jsx`、`frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx` | `bash scripts/verify-2992.sh r4` | 合并成功且 `needs_credentials=true`，点击「设置登录账号」 | weapp 源（jsdom 真实 render） | `CREDENTIALS_URL_HAS_TO_USER_ID=1`、`CREDENTIALS_URL_HAS_USERNAME=1`、`MERGED_COPY_KEEPS_SWITCH=1`、`R4_MISMATCH=0` | R4 |
| R5 契约文档收口（`api.md` 补 `expect_iam_sub` 与 40304；登录文档补合并后凭据不变量） | `docs/spec/api/api.md`、`docs/topics/wechat/wechat-login.md` | `bash scripts/verify-2992.sh r5` | 源码结构断言（文档口径） | 文档 | `DOC_API_EXPECT_SUB=1`、`DOC_API_40304=1`、`DOC_LOGIN_MERGE_INVARIANT=1`、`R5_MISMATCH=0` | R5 |
| R6 weapp 构建 + 原生 HTML 标签探针 | `frontend-mobile/src/pages-weapp/credentials/Credentials.jsx`、`frontend-mobile/src/pages-weapp/bind/Bind.jsx` | `bash scripts/verify-2992.sh r6` | `npm run build:weapp` 产物检查（`credentials` / `bind` 两页） | weapp 构建产物 | `BUILD_WEAPP_EXIT=0`、`WEAPP_NATIVE_HTML=0`、`R6_MISMATCH=0` | R6 |

### 4. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `setupCredentialTest`（`users` 行：`IAMSub=本地 ID=会话 sub`、`tenant_id` 为 uuid、`username=13800002446`）+ httptest IAM 记录 IAM 用户更新接口（`/api/v1/users/:id`）的调用次数；会话 sub 由 `middleware.ContextKeyUserID` 注入 | `cd backend && go test ./handlers -run '^TestUpdateCurrentUserExpectIAMSub2992$' -count=1 -v`（包装于 `scripts/verify-2992.sh r1`） | `docs/evidence/2992/R1-expect-identity.txt` |
| R2 | 同上 DB；httptest IAM 依序返回 409 body `{"error":"username already exists"}`、`{"error":"Username already exists"}`、`{"error":"email already exists"}`、`{"error":"phone already exists"}` | `cd backend && go test ./handlers -run '^TestUpdateCurrentUserConflictCopy2992$' -count=1 -v`（包装于 `scripts/verify-2992.sh r2`） | `docs/evidence/2992/R2-conflict-copy.txt` |
| R3 | `scripts/page-smoke/setup.js` 的默认 token（`sub=user-1`）+ `installFetchMock` 覆写 `/users/me`（GET 返回 `{phone, username}`）与 PUT（`code=20000` 或 `code=40304`）；URL 参数经 `window.history.replaceState` 注入 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/credentials-identity-2992.test.jsx`（包装于 `scripts/verify-2992.sh r3`） | `docs/evidence/2992/R3-credentials-identity.txt` |
| R4 | 既有 `bind-needs-merge.test.jsx` 的合并 fixture：`/wechat-bind/merge` → `{merged:true,to_user_id:'u-y',needs_credentials:true,suggested_username:'13900002445'}` | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/bind-needs-merge.test.jsx`（包装于 `scripts/verify-2992.sh r4`） | `docs/evidence/2992/R4-bind-target-identity.txt` |
| R5 | fix commit 的 `api.md` / `wechat-login.md` 改动行（`expect_iam_sub`、`40304`、合并后不变量） | `grep` 结构断言（包装于 `scripts/verify-2992.sh r5`）；不替代 R1–R4 | `docs/evidence/2992/R5-doc-contract.txt` |
| R6 | fix commit 的两页源码；构建后 `frontend-mobile/dist-weapp/**/*.wxml`（排除 `base.wxml`） | `cd frontend-mobile && nvm use 22 && npm run build:weapp`（包装于 `scripts/verify-2992.sh r6`） | `docs/evidence/2992/R6-weapp-build.txt` |

### 5. Assertions

- R1：`EXPECT_MATCH_ALLOW=1`（`200` + `20000`，IAM 收到 1 次 update）、`EXPECT_MISMATCH_DENY=1`（`403`）、`MISMATCH_CODE=40304`、`MISMATCH_NO_IAM_CALL=1`（IAM mock 计数 0）、`MISMATCH_NO_LOCAL_WRITE=1`（`users.username` 仍为 `13800002446`、`force_password_change` 未变）、`MISMATCH_AUDIT_ROW=1`（`audit_logs` 有 `action=user.credentials_identity_mismatch`、`resource_id=会话 sub`、`tenant_id=该用户 tenant`）、`EXPECT_ABSENT_ALLOW=1`（无该字段 → 兼容旧客户端，`200`）、`NON_CREDENTIAL_IGNORES_EXPECT=1`（仅改 `name` 且 `expect_iam_sub` 为他人 → `200`）、`R1_MISMATCH=0`。
- R2：`CONFLICT_USERNAME_ZH=1`（响应含「用户名已被占用」）、`CONFLICT_EMAIL_ZH=1`（含「邮箱已被占用」）、`CONFLICT_PHONE_ZH=1`（含「手机号已被占用」）、`ASCII_LEAK=0`（响应体不出现 `already exists`）、`R2_MISMATCH=0`；HTTP 码保持 `409`。
- R3：`MISMATCH_BLOCKS_FORM=1`（不渲染 `保存登录账号` 按钮）、`MISMATCH_ALERT_ZH=1`（提示含「不是目标账号」）、`MISMATCH_CLEARS_TOKEN=1`（`localStorage.token` 被移除）、`MATCH_ALLOWS_FORM=1`（匹配时渲染表单且不提示）、`PUT_EXPECT_PRESENT=1`（PUT body 含 `expect_iam_sub`）、`PUT_EXPECT_MATCHES_TOKEN=1`（无 `to_user_id` 时 `expect_iam_sub == token.sub`）、`FORBIDDEN_40304_HANDLED=1`（提交返回 `40304` → 清 token + 中文提示，不再重试）、`R3_MISMATCH=0`。
- R4：`CREDENTIALS_URL_HAS_TO_USER_ID=1`（跳转 URL 含 `to_user_id=u-y`）、`CREDENTIALS_URL_HAS_USERNAME=1`（仍含 `username=13900002445`）、`MERGED_COPY_KEEPS_SWITCH=1`（既有「切换身份」文案与 `goRelogin` 行为不变）、`R4_MISMATCH=0`。
- R5：`DOC_API_EXPECT_SUB=1`、`DOC_API_40304=1`、`DOC_LOGIN_MERGE_INVARIANT=1`、`R5_MISMATCH=0`。
- R6：`BUILD_WEAPP_EXIT=0`、`WEAPP_NATIVE_HTML=0`（两页 wxml 无 `div/span/img/button/input/textarea/p/select/a` 原生标签）、`R6_MISMATCH=0`。
- **负例（必须判红，不得恒真）**：R1 `expect_iam_sub` 不匹配仍返回 `200`、或拒绝路径仍调用 IAM、或本地 `username` 被改写、或无审计行、或仅改 `name` 被误拒 → `R1_MISMATCH>0` FAIL；R2 任一冲突返回英文 `already exists` → FAIL；R3 不匹配时仍渲染表单或 PUT 仍发出、或 `40304` 被当成普通失败重试、或匹配时被误拦 → `R3_MISMATCH>0` FAIL；R4 跳转 URL 缺 `to_user_id`、或把「切换身份」文案删掉 → FAIL；R5 文档未登记 `expect_iam_sub`/`40304` → FAIL；R6 构建失败或产物出现原生 HTML 交互标签 → FAIL。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2992.sh r1 > docs/evidence/2992/R1-expect-identity.txt` | `docs/evidence/2992/R1-expect-identity.txt` | exit 0 且含 `EXPECT_MATCH_ALLOW=1` `EXPECT_MISMATCH_DENY=1` `MISMATCH_CODE=40304` `MISMATCH_NO_IAM_CALL=1` `MISMATCH_NO_LOCAL_WRITE=1` `MISMATCH_AUDIT_ROW=1` `EXPECT_ABSENT_ALLOW=1` `NON_CREDENTIAL_IGNORES_EXPECT=1` `R1_MISMATCH=0` | PASS（9 项 token 全为期望值） | 不匹配放行、拒绝仍调 IAM、本地被改写、缺审计行、仅改资料被误拒 → FAIL | dev |
| R2 | `bash scripts/verify-2992.sh r2 > docs/evidence/2992/R2-conflict-copy.txt` | `docs/evidence/2992/R2-conflict-copy.txt` | exit 0 且含 `CONFLICT_USERNAME_ZH=1` `CONFLICT_EMAIL_ZH=1` `CONFLICT_PHONE_ZH=1` `ASCII_LEAK=0` `R2_MISMATCH=0` | PASS（5 项 token 全为期望值） | 任一冲突透传英文、或 HTTP 码不再是 409 → FAIL | dev |
| R3 | `bash scripts/verify-2992.sh r3 > docs/evidence/2992/R3-credentials-identity.txt` | `docs/evidence/2992/R3-credentials-identity.txt` | exit 0 且含 `MISMATCH_BLOCKS_FORM=1` `MISMATCH_ALERT_ZH=1` `MISMATCH_CLEARS_TOKEN=1` `MATCH_ALLOWS_FORM=1` `PUT_EXPECT_PRESENT=1` `PUT_EXPECT_MATCHES_TOKEN=1` `FORBIDDEN_40304_HANDLED=1` `R3_MISMATCH=0` | PASS（8 项 token 全为期望值） | 不匹配仍渲染表单或仍 PUT、40304 被当可重试、匹配被误拦 → FAIL | dev |
| R4 | `bash scripts/verify-2992.sh r4 > docs/evidence/2992/R4-bind-target-identity.txt` | `docs/evidence/2992/R4-bind-target-identity.txt` | exit 0 且含 `CREDENTIALS_URL_HAS_TO_USER_ID=1` `CREDENTIALS_URL_HAS_USERNAME=1` `MERGED_COPY_KEEPS_SWITCH=1` `R4_MISMATCH=0` | PASS（4 项 token 全为期望值） | 跳转缺 `to_user_id`、或删掉「切换身份」/`goRelogin` → FAIL | dev |
| R5 | `bash scripts/verify-2992.sh r5 > docs/evidence/2992/R5-doc-contract.txt` | `docs/evidence/2992/R5-doc-contract.txt` | exit 0 且含 `DOC_API_EXPECT_SUB=1` `DOC_API_40304=1` `DOC_LOGIN_MERGE_INVARIANT=1` `R5_MISMATCH=0` | PASS（4 项 token 全为期望值） | 文档未写 `expect_iam_sub`/`40304`/合并不变量 → FAIL | dev |
| R6 | `bash scripts/verify-2992.sh r6 > docs/evidence/2992/R6-weapp-build.txt` | `docs/evidence/2992/R6-weapp-build.txt` | exit 0 且含 `BUILD_WEAPP_EXIT=0` `WEAPP_NATIVE_HTML=0` `R6_MISMATCH=0` | PASS（3 项 token 全为期望值） | 构建非 0、或产物检出原生 HTML 交互标签 → FAIL | dev |

### 7. Artifact Provenance

- 生成器：`scripts/verify-2992.sh`（`r1`–`r6`；首行 provenance；`FIX_REF` 可覆盖锚点，默认 `git log -1 --format=%H --grep='^fix(issue-2992)'`；`go test` / `vitest` / `build:weapp` 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁；`tmp/` 不作证据；每行只输出 `KEY=VALUE`，禁止输出包级汇总行）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2992/`）：
  - `docs/evidence/2992/R1-expect-identity.txt`
  - `docs/evidence/2992/R2-conflict-copy.txt`
  - `docs/evidence/2992/R3-credentials-identity.txt`
  - `docs/evidence/2992/R4-bind-target-identity.txt`
  - `docs/evidence/2992/R5-doc-contract.txt`
  - `docs/evidence/2992/R6-weapp-build.txt`
- 红样对照：`BASE_REF`（默认 `origin/develop` merge-base）用于 `git show <base>:frontend-mobile/src/pages-weapp/credentials/Credentials.jsx`、`git show <base>:frontend-mobile/src/pages-weapp/bind/Bind.jsx` 与 `git show <base>:backend/handlers/user_staff.go`，断言基线「无 `expect_iam_sub` 校验、合并页只传 `username`」= `BASE_NO_EXPECT_GUARD=1`、`BASE_BIND_NO_TO_USER_ID=1`，只作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2992 --summary-file tmp/pre-ready-2992-summary.md --changed-files tmp/pre-ready-2992-changed.txt --evidence-file docs/evidence/2992/evidence.json --report docs/evidence/2992/pre-ready-2992.json`（`--affected-cmd "cd backend && go test ./handlers -run '^Test(UpdateCurrentUserExpectIAMSub2992|UpdateCurrentUserConflictCopy2992)$' -count=1"`）。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | test | Go 定向 handler 用例（四种请求形态 + IAM 计数 + 本地不变 + 审计行），非全量套件 |
| R2 | test | Go 定向 handler 用例（四种 IAM 409 body），非全量套件 |
| R3 | render | `render(` + `@testing-library` 真实渲染设置页，DOM 断言表单可见性与 PUT body |
| R4 | render | `render(` + `@testing-library` 真实渲染合并页，断言跳转 URL 参数 |
| R5 | static | 文档契约结构断言；不替代 R1–R4 |
| R6 | build | weapp 构建产物 + 原生 HTML 标签探针（AGENTS §前端流程可达性审计） |

### 9. 被翻转的既有断言（语义变更清单）

| 位置 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/update_current_user_2446_test.go:137`（username 冲突文案） | 响应含「用户名已被占用」 | **保持**（D4 复用同一文案），仅把产生方式换成 `iamConflictField` | 语义不变，避免无谓翻转 |
| `frontend-mobile/scripts/page-smoke/credentials-2446.test.jsx`（PUT body 只断言 `username`/`password`） | 表单直接可提交 | **保持**：无 `to_user_id` 且 token `sub=user-1` 时仍渲染表单、PUT 成功；新增字段不影响既有断言 | D3（仅凭据写入校验）+ 无声明目标时以会话为准 |
| `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx:117`（合并成功文案含「切换身份」） | 含「切换身份」 | **保持**（文案与 `goRelogin` 不动），本单只新增「跳转 URL 带 `to_user_id`」断言 | 避免破坏 #2445 既有验收 |
| `frontend-mobile/src/pages-weapp/credentials/Credentials.jsx:43,98`（仅凭 `getToken()` 存在性提交） | 有 token 即可提交 | 必须「声明目标 == 会话主体」；声明缺失时以会话主体为目标并显式随请求发送 | 本次事故根因层 |
| `backend/handlers/user_staff.go:2040`（仅 username 冲突中文化） | 仅 `username already exists` 映射中文，email/phone 透传英文 | username/email/phone 三类均中文（`iamConflictField`） | 同一 handler 同类缺陷（check the neighbors） |

## Bug Reflection Matrix

| 维度 | 本单结论 | 证据 / 落点 |
|---|---|---|
| symptom（现象） | 合并成功页「设置登录账号」把用户名/密码写进**另一个账户**（163），目标账户 A 的密码未变 | Issue 时间线 `08:49:51` `PUT /api/users/me` `sub=22bfb6d9…`（163）+ IAM/本地 DB 对比 |
| trigger（触发条件） | 手机残留前一账户的 token + 同一微信完成合并 + A 满足 `needs_credentials`（`username == phone`） | `Bind.jsx:200-210` 直达 credentials；`Credentials.jsx:43` 只判存在性 |
| root cause（根因） | ① 客户端：守卫条件是「有没有 token」而不是「token 是不是合并目标」；② 服务端：`PUT /api/users/me` 请求体无法表达目标身份，恒按会话写 | `Credentials.jsx:43,98`；`user_staff.go:1982-2046` |
| test blind spot（测试盲区） | `credentials-2446.test.jsx` 只覆盖「有 token → 表单可提交」，从未构造「token 属于他人」；无 `expect_iam_sub` 任何断言 | `frontend-mobile/scripts/page-smoke/credentials-2446.test.jsx:20-70` |
| same-class paths（同类路径） | 任何「以他人/目标身份为语义、却按当前会话写入」的入口：H5 个人资料改密（`EditProfile`）、PC 用户管理改角色、后台代客设置凭据 | §2 写入清单 + R1 的 `NON_CREDENTIAL_IGNORES_EXPECT` 边界；`EditProfile.jsx:195` 同类清会话逻辑 |
| fix layer（修复层） | 客户端预检（进入表单前）+ 服务端强制（凭据写入时 `expect_iam_sub`）+ 文案层（409 中文化）；**不下沉到 IAM**（会话签发语义不变） | R3（客户端）、R1（服务端）、R2（文案） |
| red-green（红绿实证） | 基线 `BASE_NO_EXPECT_GUARD=1` / `BASE_BIND_NO_TO_USER_ID=1`；修复后不匹配必须 `403` + `40304` 且零 IAM 调用、零本地写入、零 `site_members` 变更 | §7 红样对照 + R1 负例 |
| prevention（防复发） | `api.md` 登记 `expect_iam_sub`/`40304`；`wechat-login.md` §7.5 写明「合并目标 == 会话主体」不变量；R3 用例把「不匹配不得渲染表单」固化为断言 | R5 文档合同 + R3 渲染用例 |

### 10. Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | `PUT /api/users/me` 未记录目标身份校验；`40304` 未登记 | 补 `expect_iam_sub`（可选，仅在写 `username`/`password` 时校验；与 JWT `sub` 不一致 → `403` + `40304` + 中文，且不写库不调 IAM）；补 409 冲突中文口径（username/email/phone） | 调用方需要可核对的契约；不写进 spec，下一个「代客设置/合并后设置」入口会重复同一泄漏 |
| `docs/topics/wechat/wechat-login.md` | §7.5 合并流程未约束「合并后设置凭据」的会话主体 | 追加安全不变量：合并目标 = `to_user_id`；设置凭据前必须确认会话 `sub` 等于该目标（客户端预检 + 服务端 `expect_iam_sub` 强制）；不一致即拒绝并引导重新登录 | 这是本次事故的根因层，必须写入权威文档防复发 |

### 11. Out of Scope

- **不改 IAM / beaconiam**：不新增 merge 后下发会话或一次性 ticket 的跨仓契约。
- **不实现 Issue 方案 B（credential_ticket）**：需新增服务端状态与跨端契约，与本方案安全收益重叠，另立评估。
- **不重构各页重复的「清会话」代码**（`Profile.jsx`、`Bind.jsx`、`Credentials.jsx`、`EditProfile.jsx`、`api.js` 共 6 处）：本单只在设置页按既有清单清理，抽取公共 helper 另立 Issue。
- **不改 `needs_credentials` 派生与 Profile 入口**（#2446 D2/D4 语义保持）。
- **不改 H5**：`pages-weapp/credentials` 为 weapp-only，差异已登记 `docs/cases/h5-weapp-differences.md` A22。
- **不修复合并后的本地缓存同步告警**（`wechat_bind.go` `localSyncErr` 分支，#2445 既有行为）。
- **不动 `PUT /api/users/me` 的其他字段语义**（证件/头像/姓名等）。

### 12. Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/update_current_user_expect_2992_test.go`
- `frontend-mobile/src/pages-weapp/credentials/Credentials.jsx`
- `frontend-mobile/src/pages-weapp/bind/Bind.jsx`
- `frontend-mobile/src/services/errorMessages.js`
- `frontend-mobile/scripts/page-smoke/credentials-identity-2992.test.jsx`
- `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx`
- `docs/spec/api/api.md`
- `docs/topics/wechat/wechat-login.md`
- `scripts/verify-2992.sh`
- `docs/evidence/2992/plan.md`
- `docs/evidence/2992/R1-expect-identity.txt`
- `docs/evidence/2992/R2-conflict-copy.txt`
- `docs/evidence/2992/R3-credentials-identity.txt`
- `docs/evidence/2992/R4-bind-target-identity.txt`
- `docs/evidence/2992/R5-doc-contract.txt`
- `docs/evidence/2992/R6-weapp-build.txt`
- `docs/evidence/2992/evidence.json`
- `docs/evidence/2992/pre-ready-2992.json`

### Workload

- Size: M
- Basis: 2 个后端文件（1 实现 + 1 新增用例）、5 个前端文件（2 页 + 错误码表 + 2 个页面用例）、2 个核心文档、1 个验证脚本、6 条证据产物 + gate 报告；无 migration、无外部依赖
- Confidence: high（缺陷与修法均由代码行与事故日志双向定位；唯一未实测项为 weapp 构建耗时，R6 已登记 `INFRA_MISSING` 拒绝路径）

*Model: DeepSeek V4.1 Flash 1017*

