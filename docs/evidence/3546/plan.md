## Accepted Plan (Rev 1)

Issue: #3546 — [Bug][UX] 纯顾客个人中心出现「设置登录账号」入口（needs_credentials 口径过宽）；建议并入个人资料
Checks-Index: v1

Tags: bug, code:go, code:js, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:S" --files "frontend-mobile/src/pages-weapp/Profile.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,backend/handlers/user_staff.go,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/cases/cases.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> * `WARN:CHECK_UNKNOWN_TAG size:S`：`size:S` 是规模标签不是检查模块类型，按标签忽略并记录，不静默。
> * `WARN:CHECK_CAP` 丢弃的模块未读取，按内联最小步骤承担并逐条记录：`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`docs/spec/ui/ui.md` 与 `docs/spec/api/api.md` 属核心文档 → 已写 `## Core Update` + R4）；`SKIP:CHECK_NOT_SELECTED reachability`（内联：`GET /api/users/me` 生产入口 + Profile/EditProfile 渲染入口，R1–R3 覆盖可达性）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：R2/R3 用 `render(` + `@testing-library/react` 真渲染 + `fireEvent`，weapp 只使用 Taro `<View>/<Text>`，未新增原生 HTML 交互/媒体标签）；`SKIP:CHECK_NOT_SELECTED enum-validation`（内联：无新增业务枚举/字段，仍用既有 `needs_credentials` 布尔）；`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：不改外部 API 调用错误处理，`GetCurrentUser` 既有错误路径不吞错）；`SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/DDL/迁移变更）。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R6）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，origin/develop）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 入口可见条件过宽 | `frontend-mobile/src/pages-weapp/Profile.jsx:622-631`：`!isGuest && user?.needs_credentials` | 未限制员工上下文；与 `docs/spec/ui/ui.md:1167` 的菜单行并列展示，纯顾客也会看到 |
| 后端 `needs_credentials` 未看身份上下文 | `backend/handlers/user_staff.go:2106`：`result["needs_credentials"] = needsCredentialsSetup(&user)` | 只按 `username == "" || username == phone` 派生；H5 注册 `username = req.Phone`（`backend/handlers/auth.go:499`）→ 纯顾客也命中 |
| 既有派生函数语义 | `backend/handlers/user_staff.go:2887-2894` `needsCredentialsSetup` | 语义是「用户从未设置独立用户名」，本单不改该函数本身，只在 `GET /api/users/me` 按员工上下文收口暴露面 |
| 员工判定单一口径 | `backend/middleware/iam.go:624-677` `GetBusinessRole`；前端 `frontend-mobile/src/pages-weapp/Profile.jsx:219`、`EditProfile.jsx:86` `isStaff = role && role !== 'USER'` | 员工上下文 = `GetBusinessRole != BusinessRoleCustomer`；纯顾客（role=USER/空，无组织）恒为 customer |
| 用例/规格口径 | `docs/cases/cases.md:1368`：「员工个人中心在 `/users/me.needs_credentials=true` 时显示同一入口」；`docs/spec/ui/ui.md:1144/1184`；`docs/cases/h5-weapp-differences.md:48` A22：页面仅服务员工 PC 登录凭据，无 H5 对等入口 | 目标语义是员工/合并员工，纯顾客不显示；入口归属「个人资料」页 |
| 个人资料页实现 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:326-460`（共享 H5/weapp） | 已有 `isStaff` 与 `env.isMiniProgram` 判定；可在页内新增 weapp-only「登录账号」区块，复用 Taro `<View>/<Text>` |
| #2446/#2992 契约不得破坏 | `backend/handlers/wechat_bind.go:402`（合并响应独立派生）；`frontend-mobile/src/pages-weapp/bind/Bind.jsx:200-214`；`Credentials.jsx:55-161`（`expect_iam_sub`） | 本单只改 `GET /api/users/me 的 needs_credentials` 与入口位置；合并成功页与凭据页身份校验不动 |
| 既有测试被影响点 | `backend/handlers/update_current_user_2446_test.go:75-99,153-174`：`setupCredentialTest` 未写 `ContextKeyRole`（默认 customer），`TestGetCurrentUser_2446_NeedsCredentials` 断言 `needs_credentials=true` | 新口径下该测试上下文是纯顾客 → 需给测试注入员工角色声明（`ContextKeyRole=STAFF`、org/tenant），期望 true/false 保持；并新增纯顾客 0 用例。PUT 响应本单不改，PUT 测试不受影响 |
| 前端旧入口断言 | `frontend-mobile/scripts/page-smoke/` 无 Profile「设置登录账号」行断言；`credentials-2446.test.jsx` 只测凭据页表单 | 无与新语义相反的前端既有断言；新增 page-smoke 用例锁红绿 |

## 1. 实现设计

### 1.1 后端：`GET /api/users/me 的 needs_credentials` 仅对员工上下文生效

`backend/handlers/user_staff.go` `GetCurrentUser`（`:2106`）改为：

```go
isStaffContext := middleware.GetBusinessRole(ctx) != middleware.BusinessRoleCustomer
result["needs_credentials"] = isStaffContext && needsCredentialsSetup(&user)
```

- 纯顾客（`role == "" / USER`）→ 恒 `false`，即使 `username == phone`；
- 员工/合并后员工（`GetBusinessRole != customer`）→ 仍按 `username == "" || username == phone` 派生；
- 影子账号早退路径（`:1918`）已固定 `false`，不动；
- `needsCredentialsSetup` 保持唯一派生函数，不复制到前端/其它 handler；
- `PUT /api/users/me` 响应、`POST /api/wechat-bind/merge` 响应的 `needs_credentials` **不改**（#2446 合并成功页主链路保持）。

### 1.2 前端：移除个人中心独立菜单行，入口并入「个人资料」页（weapp-only）

1. `frontend-mobile/src/pages-weapp/Profile.jsx`：删除 `3.1 设置登录账号` 菜单行（`:622-631`），个人中心不再出现独立入口。
2. `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`：
   - 新增 state `needsCredentials`，在 `fetchUser()` 成功时从 `result.data.needs_credentials` 读取（默认 `false`）；
   - 在页面主卡片内（「微信账户」区块之后、保存按钮之前）新增 `登录账号` 区块：仅当 `env.isMiniProgram && isStaff && needsCredentials` 时渲染一个可点击行/按钮「设置登录账号」，使用 Taro `<View>`/`<Text>`（不引入原生 HTML 交互标签），点击调用 `Taro.navigateTo({ url: '/pages-weapp/credentials/index' })`；
   - 不满足条件（纯顾客、`needs_credentials=false`、H5）时该区块**完全不渲染**（不留下空标题/空白占位）；
   - 不改 `EditProfile` 其他表单、保存、实名、微信绑定逻辑。
3. H5 无入口：按 `docs/cases/h5-weapp-differences.md` A22 保持 H5 不提供该入口。

### 1.3 测试（红绿实证）

**后端** `backend/handlers/needs_credentials_3546_test.go`（新，遵循测试夹具契约：只用 `testfixtures.SetupTestDB(t)`，不 `gorm.Open`/不 DDL/不 TRUNCATE）：

| 用例 | fixture（claims 上下文 × users 行） | 期望（修复前 → 修复后） |
|---|---|---|
| `TestGetCurrentUser_3546_NeedsCredentialsStaffOnly` | ① 纯顾客 `role=USER, oid="", tid=""`, username=phone ② 纯顾客 `role="", oid="", tid=""`, username=phone ③ 员工 `role=STAFF, oid/tid=org`, username=phone ④ 员工 `role=STAFF`, username="custom3546" ⑤ 纯顾客 `role=USER`, username="custom3546" | ①false ②false ③true ④false ⑤false（修复前 ①② 为 true → 红） |

同时更新 `backend/handlers/update_current_user_2446_test.go` 的 `setupCredentialTest`：注入 `middleware.ContextKeyRole = "STAFF"` 与 `ContextKeyOrgID = tenantID`，使既有 `TestGetCurrentUser_2446_NeedsCredentials` 的 true/false 断言继续表示员工上下文（不翻转期望值，只修正夹具身份）。

**前端** `frontend-mobile/scripts/page-smoke/credentials-entry-3546.test.jsx`（新，jsdom 真实 `render(` + `fireEvent` + `@testing-library/react`，输出机器 token）：

| 用例 | fixture | 期望 |
|---|---|---|
| R2 Profile 独立入口消失 | 员工与纯顾客 token 各渲染 `pages-weapp/Profile`，`/users/me` 返回 `needs_credentials:true` | 两者页面均**不出现**「设置登录账号」文本；「个人资料」菜单仍渲染（页面未崩） |
| R3 EditProfile 员工入口可见可点 | 员工 token（`role=STAFF`）+ `env.isMiniProgram=true` + `/users/me` 返回 `needs_credentials:true` | 页面出现「设置登录账号」；`fireEvent.click` 后 `Taro.navigateTo` 收到 `/pages-weapp/credentials/index` |
| R3 负例：纯顾客/无需求/H5 不渲染 | ① 纯顾客 token + `needs_credentials:true` ② 员工 token + `needs_credentials:false` ③ 员工 token + `env.isMiniProgram=false` | 三种情况均**不出现**「设置登录账号」文本 |

### 1.4 文档（`## Core Update`）

- `docs/spec/ui/ui.md`：§2.6.4 菜单表移除 🔐 独立行；§2.6.2 编辑资料页新增「登录账号入口（#3546）」说明；更新 §2.6.4 下方设置登录账号备注为「入口在个人资料页内、weapp-only、员工上下文且 `needs_credentials=true`」。
- `docs/spec/api/api.md` §2.4.1：`GET /api/users/me 的 needs_credentials` 增加员工上下文限定（纯顾客恒 false）；注明 `PUT /api/users/me` 与合并响应不变。
- `docs/cases/cases.md:1368`、`docs/cases/h5-weapp-differences.md:48` 同步入口位置与可见条件。

## 2. 执行顺序（`/work`）

1. 按 `## Core Update` 先更新文档（核心文档先于代码）；
2. 后端 `user_staff.go` + 后端测试（先跑旧口径用例确认红/夹具调整，再新增 3546 用例绿）→ `cd backend && go build ./...` + `go test ./handlers -run '3546|TestGetCurrentUser_2446_NeedsCredentials' -count=1`；
3. 前端 `Profile.jsx` + `EditProfile.jsx` + page-smoke 新用例 → 定向 vitest + ESLint（`no-undef` 0）；
4. 新增 `scripts/verify-3546.sh`（`source scripts/verify-lib.sh`，6 个模式 r1–r6；重命令经 `heavy-run.sh`），生成 `R1–R6` 产物 + `evidence.json` + `pre-ready-3546.json`；每条命令输出 `RESULT: PASS`。

## Core Update

[Core Update Required]

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.6.4 菜单表含独立行 `🔐 设置登录账号 \| !isGuest && user.needs_credentials`；§2.6.2 无登录账号入口 | §2.6.4 删除该独立菜单行，备注改为「入口在个人资料页内」；§2.6.2 新增区块说明：仅 weapp、员工上下文（`isStaff`）且 `/users/me.needs_credentials=true` 时显示「设置登录账号」，点击进入 `/pages-weapp/credentials/index`；纯顾客不显示 | #3546 Owner 反馈入口归属个人资料且纯顾客不应看到；与 #2446 员工凭据主链路一致 |
| `docs/spec/api/api.md` | §2.4.1 `GET /api/users/me 的 needs_credentials=true` 仅按 username 为空或等于手机号 | 追加：仅员工上下文（`GetBusinessRole != customer`）按该规则返回；纯顾客恒 `false`；`PUT /api/users/me` 与 `POST /api/wechat-bind/merge` 响应字段语义不变 | 后端 `GET /api/users/me` 暴露面收口，防止纯顾客被误判 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 后端 needs_credentials 仅员工上下文为 true | `backend/handlers/user_staff.go`、`backend/handlers/needs_credentials_3546_test.go`、`backend/handlers/update_current_user_2446_test.go` | `GET /api/users/me` | 纯顾客 username=phone / 员工 username=phone / 员工用户名已设置 | backend（Go + PG 测试库） | 纯顾客 false；员工 true；员工已设置用户名 false；既有 #2446 员工断言保持 | `docs/evidence/3546/R1-needs-credentials.txt`（R1） |
| M2 个人中心不再有独立「设置登录账号」菜单行 | `frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/scripts/page-smoke/credentials-entry-3546.test.jsx` | `pages-weapp/Profile`（jsdom render） | 员工与纯顾客 token；`/users/me` 返回 `needs_credentials:true` | mobile weapp（jsdom `render(` + `@testing-library/react`） | 页面均无「设置登录账号」；「个人资料」菜单仍渲染可点 | `docs/evidence/3546/R2-profile-menu.txt`（R2） |
| M3 个人资料页内员工入口可见可点并跳转凭据页 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/scripts/page-smoke/credentials-entry-3546.test.jsx` | `pages-weapp/profile/edit/index`（jsdom render + `fireEvent`） | 员工 + `needsCredentials=true`；负例：纯顾客 / `needsCredentials=false` / H5 | mobile weapp + H5 负例（jsdom） | 员工 weapp 出现「设置登录账号」，点击 `navigateTo('/pages-weapp/credentials/index')`；三类负例不渲染入口 | `docs/evidence/3546/R3-edit-profile-entry.txt`（R3） |
| M4 核心文档与用例同步 | `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/cases/cases.md`、`docs/cases/h5-weapp-differences.md` | docs 静态断言 | fix commit 后工作树 | docs（Markdown） | ui.md 含「并入个人资料/仅员工/纯顾客不显示」且菜单表无独立 🔐 行；api.md 含员工上下文限定；cases 两份含 #3546 口径 | `docs/evidence/3546/R4-docs.txt`（R4） |
| M5 Go 编译 + 前端 ESLint 无 no-undef | `backend/handlers/user_staff.go`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3546.sh r5` | fix commit 后干净工作树 | backend + mobile | `go build ./...` exit 0；改动 JSX ESLint `no-undef` 计数 0 | `docs/evidence/3546/R5-build-lint.txt`（R5） |
| M6 weapp 构建成功且产物无原生 HTML 交互标签 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx` | `bash scripts/verify-3546.sh r6`（weapp fresh build + wxml 探针） | fix commit 后干净工作树 | mobile weapp | `npm run build:weapp` exit 0；`dist-weapp/**/*.wxml`（除 `base.wxml`）无 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` | `docs/evidence/3546/R6-weapp-build.txt`（R6） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| G0-1 | `users` 行 username=phone 与 custom 两种；claims 五组：USER 无组织、空 role、STAFF+org、STAFF+custom、USER+custom | `bash scripts/verify-3546.sh r1`（`go test ./handlers -run 'TestGetCurrentUser_3546_NeedsCredentialsStaffOnly|TestGetCurrentUser_2446_NeedsCredentials'`） | `docs/evidence/3546/R1-needs-credentials.txt` |
| G0-2 | 员工/顾客 token；fetch 打桩 `/users/me` 返回 `needs_credentials:true`；`render(` `/pages-weapp/Profile` | `bash scripts/verify-3546.sh r2`（vitest jsdom） | `docs/evidence/3546/R2-profile-menu.txt` |
| G0-3 | 员工 + `needs_credentials:true` / 纯顾客 + true / 员工 + false / 员工 H5 四组；`render(` EditProfile | `bash scripts/verify-3546.sh r3`（vitest jsdom + `fireEvent.click`） | `docs/evidence/3546/R3-edit-profile-entry.txt` |
| G0-4 | 仓库内 4 份真身文档（fix commit 后） | `bash scripts/verify-3546.sh r4`（grep 计数） | `docs/evidence/3546/R4-docs.txt` |
| G0-5 | 仓库工作树（fix commit 后、`dirty=false`） | `bash scripts/verify-3546.sh r5`（`go build ./...` + ESLint JSON） | `docs/evidence/3546/R5-build-lint.txt` |
| G0-6 | 仓库工作树（fix commit 后、`dirty=false`，Node 22） | `bash scripts/verify-3546.sh r6`（`npm run build:weapp` + wxml grep） | `docs/evidence/3546/R6-weapp-build.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一 token 在产物内只出现 1 次。
- ID set：R1 `{STAFF_PHONE_NEEDS_CREDENTIALS, STAFF_CUSTOM_NEEDS_CREDENTIALS, CUSTOMER_PHONE_NEEDS_CREDENTIALS, CUSTOMER_EMPTY_ROLE_NEEDS_CREDENTIALS, CUSTOMER_CUSTOM_NEEDS_CREDENTIALS}`；R2 `{PROFILE_STANDALONE_CREDENTIALS_ROW, PROFILE_MENU_PRESENT}`；R3 `{EDIT_CREDENTIAL_ENTRY_STAFF, EDIT_CREDENTIAL_ENTRY_CLICK_NAV, EDIT_CREDENTIAL_ENTRY_CUSTOMER, EDIT_CREDENTIAL_ENTRY_NEEDS_FALSE, EDIT_CREDENTIAL_ENTRY_H5}`；R4 `{DOC_UI_3546, DOC_API_3546, DOC_CASES_3546, DOC_H5_DIFF_3546}`；R5 `{GO_BUILD_EXIT, ESLINT_NO_UNDEF}`；R6 `{WEAPP_BUILD_EXIT, WEAPP_NATIVE_HTML_TAGS}`；不得出现计划外 token。
- language：token 行由 `verify_lib_emit` / page-smoke stdout 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1 `STAFF_PHONE_NEEDS_CREDENTIALS=1`、`STAFF_CUSTOM_NEEDS_CREDENTIALS=0`、三个 `CUSTOMER_*_NEEDS_CREDENTIALS=0`；R2 `PROFILE_STANDALONE_CREDENTIALS_ROW=0`、`PROFILE_MENU_PRESENT=1`；R3 `EDIT_CREDENTIAL_ENTRY_STAFF=1`、`EDIT_CREDENTIAL_ENTRY_CLICK_NAV=1`，三个负例 token 全 0；R4 四个 `DOC_*=1`；R5 `GO_BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`；R6 `WEAPP_BUILD_EXIT=0`、`WEAPP_NATIVE_HTML_TAGS=0`。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 文件）。
- negative：R1 任一为 0/1 不符（纯顾客仍为 true 或员工变 false）即 FAIL；R2 `PROFILE_STANDALONE_CREDENTIALS_ROW` 为 1（独立菜单行仍存在）即 FAIL；R3 `EDIT_CREDENTIAL_ENTRY_STAFF` 或 `CLICK_NAV` 为 0，或任一负例 token 为 1 即 FAIL；R4 任一为 0（Core Update 未落地）即 FAIL；R5 exit 非 0 即 FAIL；R6 exit 非 0 或 `WEAPP_NATIVE_HTML_TAGS` 非 0（weapp 可达路径出现原生 HTML 标签）即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3546.sh r1` | `docs/evidence/3546/R1-needs-credentials.txt` | `STAFF_PHONE_NEEDS_CREDENTIALS=1` `STAFF_CUSTOM_NEEDS_CREDENTIALS=0` `CUSTOMER_PHONE_NEEDS_CREDENTIALS=0` `CUSTOMER_EMPTY_ROLE_NEEDS_CREDENTIALS=0` `CUSTOMER_CUSTOM_NEEDS_CREDENTIALS=0` | 同左 | 纯顾客任一 token 为 1，或员工 `STAFF_PHONE_NEEDS_CREDENTIALS` 为 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3546.sh r2` | `docs/evidence/3546/R2-profile-menu.txt` | `PROFILE_STANDALONE_CREDENTIALS_ROW=0` `PROFILE_MENU_PRESENT=1` | 同左 | `PROFILE_STANDALONE_CREDENTIALS_ROW` 为 1（独立菜单行仍出现）或 `PROFILE_MENU_PRESENT` 为 0（页面未渲染）即 FAIL | dev |
| R3 | `bash scripts/verify-3546.sh r3` | `docs/evidence/3546/R3-edit-profile-entry.txt` | `EDIT_CREDENTIAL_ENTRY_STAFF=1` `EDIT_CREDENTIAL_ENTRY_CLICK_NAV=1` `EDIT_CREDENTIAL_ENTRY_CUSTOMER=0` `EDIT_CREDENTIAL_ENTRY_NEEDS_FALSE=0` `EDIT_CREDENTIAL_ENTRY_H5=0` | 同左 | 员工入口/跳转任一为 0，或纯顾客/无需求/H5 任一负例为 1 即 FAIL | dev |
| R4 | `bash scripts/verify-3546.sh r4` | `docs/evidence/3546/R4-docs.txt` | `DOC_UI_3546=1` `DOC_API_3546=1` `DOC_CASES_3546=1` `DOC_H5_DIFF_3546=1` | 同左 | 任一为 0（Core Update / 用例文档未同步）即 FAIL | dev |
| R5 | `bash scripts/verify-3546.sh r5` | `docs/evidence/3546/R5-build-lint.txt` | `GO_BUILD_EXIT=0` `ESLINT_NO_UNDEF=0` | 同左 | `GO_BUILD_EXIT` 非 0 或 `ESLINT_NO_UNDEF` 非 0 即 FAIL | dev |
| R6 | `bash scripts/verify-3546.sh r6` | `docs/evidence/3546/R6-weapp-build.txt` | `WEAPP_BUILD_EXIT=0` `WEAPP_NATIVE_HTML_TAGS=0` | 同左 | `WEAPP_BUILD_EXIT` 非 0 或 `WEAPP_NATIVE_HTML_TAGS` 非 0（原生 HTML 控件不可达）即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/3546/R1-needs-credentials.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3546/R2-profile-menu.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3546/R3-edit-profile-entry.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3546/R4-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3546/R5-build-lint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3546/R6-weapp-build.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 纯顾客个人中心出现「设置登录账号」入口 | H5 注册用户名=手机号 → `needsCredentialsSetup=true`，Profile 只判 `!isGuest && needs_credentials` | 前端未按员工上下文门控；后端 `needs_credentials` 也无身份上下文限定 | #2446 测试只测 `username==phone` 与 custom 两态，未覆盖纯顾客身份上下文 | Profile.jsx 菜单行、EditProfile 入口、后端 GET /api/users/me | 后端 `GetCurrentUser` 员工上下文门控 + 前端移除独立行 | R1 修复前纯顾客=1 → 修复后 0；R2 修复前菜单行存在=1 → 修复后 0 | 后端字段 + 前端渲染双门控，R1/R2 双向断言 |
| 微信自助注册纯顾客同样看到入口 | 微信注册 username=phone | 同上 | 无纯顾客 usernames fixture 的身份矩阵 | 同上 | 同上 | R1 `CUSTOMER_PHONE_NEEDS_CREDENTIALS` 1→0 | 同一谓词覆盖所有 username 形态 |
| 入口与个人资料并列，Owner 找不到在个人资料内 | Profile 菜单行 3.1 独立展示 | 入口归属未按产品/规格放进「个人资料」页 | 无关性测试只验证凭据页，不验证入口位置 | Profile 菜单、EditProfile 页面 | 前端移除菜单行 + EditProfile 新增区块 | R2 旧行=1→0；R3 新入口=0→1 | 入口位置用渲染锚点断言 |
| 员工合并后仍需要设置 PC 登录凭据，但不能破坏主链路 | 合并成功响应 `needs_credentials`；#2992 `expect_iam_sub` | 若误改合并响应或凭据页会破坏现有链路 | #2446/#2992 只锁各自页面与接口，不锁 Profile 入口迁移 | Bind.jsx、Credentials.jsx、wechat_bind.go | 不改这两条链路，只在 Profile/EditProfile/GET /api/users/me 调整 | R1 员工 true 保留；R3 员工入口可点跳转；R2 菜单行移除 | Out of Scope 明文排除，R3 验证跳转目标 URL 含 `/pages-weapp/credentials/index` |
| H5 误显示 weapp-only 入口 | 共享 EditProfile.jsx 被 H5 `/profile/edit` 复用 | 未加 `env.isMiniProgram` 判定 | A22 只做文档，无渲染负例 | `frontend-mobile/src/pages/profile/edit/index.tsx` 薄壳 | EditProfile 条件加 `env.isMiniProgram` | R3 H5 负例 token 1→0 | 三平台负例同用例断言 |
| 员工已设置独立用户名后入口仍显示 | `needs_credentials=false` 但前端无门控 | 入口只读旧状态/缓存 | 无 EditProfile 入口显隐测试 | EditProfile fetchUser 状态同步 | 从 `GET /api/users/me` 即时写入 state 并在渲染判定 | R3 `EDIT_CREDENTIAL_ENTRY_NEEDS_FALSE` 1→0 | fetch 后 state 驱动显隐 + 渲染断言 |
| 后端修了但前端仍用旧响应字段渲染独立行 | 旧客户端缓存 `/users/me` 或未刷新 | 前端单独依赖 `user.needs_credentials` 未按位置渲染 | 没有 Profile 菜单行移除断言 | Profile.jsx | 删除 Profile 独立菜单行，入口移入 EditProfile | R2 `PROFILE_STANDALONE_CREDENTIALS_ROW` 1→0 | 删除旧入口 + 新入口双断言 |
| 文档继续写独立菜单行与纯顾客 true | 只改代码未做 Core Update | ui.md/api.md/cases 未登记新口径 | 无文档口径断言 | docs/spec/ui/ui.md、docs/spec/api/api.md、docs/cases/* | docs | R4 四个文档 token 修复前 0→1 | Core Update 强制执行 + R4 合同行 |

### Files（变更文件清单）

实现与测试：

- `backend/handlers/user_staff.go`（GET /api/users/me needs_credentials 员工上下文门控）
- `backend/handlers/needs_credentials_3546_test.go`（新增：R1 员工/纯顾客矩阵用例）
- `backend/handlers/update_current_user_2446_test.go`（夹具补员工角色声明，保持既有断言语义）
- `frontend-mobile/src/pages-weapp/Profile.jsx`（移除独立设置登录账号菜单行）
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`（个人资料页新增 weapp-only 员工登录账号入口）
- `frontend-mobile/scripts/page-smoke/credentials-entry-3546.test.jsx`（新增：R2/R3 jsdom 渲染用例）
- `scripts/verify-3546.sh`（新增证据 runner，`source scripts/verify-lib.sh`）

文档：

- `docs/spec/ui/ui.md`（Core Update）
- `docs/spec/api/api.md`（Core Update）
- `docs/cases/cases.md`
- `docs/cases/h5-weapp-differences.md`

证据产物：

- `docs/evidence/3546/plan.md`
- `docs/evidence/3546/R1-needs-credentials.txt`
- `docs/evidence/3546/R2-profile-menu.txt`
- `docs/evidence/3546/R3-edit-profile-entry.txt`
- `docs/evidence/3546/R4-docs.txt`
- `docs/evidence/3546/R5-build-lint.txt`
- `docs/evidence/3546/R6-weapp-build.txt`
- `docs/evidence/3546/evidence.json`
- `docs/evidence/3546/pre-ready-3546.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 需求 = Issue #3546 正文「期望」段与 Owner 反馈（纯顾客不显示；入口并入个人资料；不改变 #2446/#2992）；② 员工判定 = `backend/middleware/iam.go` `GetBusinessRole` + 前端 `isStaff = claims.role && claims.role !== 'USER'`（`Profile.jsx:219`、`EditProfile.jsx:86`）；③ needs_credentials 派生 = `backend/handlers/user_staff.go:2887-2894` `needsCredentialsSetup`；④ 页面位置权威 = `docs/spec/ui/ui.md` §2.6.4/§2.6.2、`docs/cases/cases.md:1368`、`docs/cases/h5-weapp-differences.md:48`。
- **差异核对（开工即做）**：`git fetch origin --prune` 后 `git grep -n 'needs_credentials' origin/develop -- backend frontend-mobile docs`；若他人已落地员工门控/入口迁移，停并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。
- **语义翻转清单**：`backend/handlers/update_current_user_2446_test.go` 的 `setupCredentialTest` 当前不设置 `ContextKeyRole`（等价 customer），`TestGetCurrentUser_2446_NeedsCredentials` 期望 true → 新语义下需给夹具注入员工角色（不翻转期望，只修正夹具身份）；`TestUpdateCurrentUser_*`（PUT 响应）不变；`credentials-2446.test.jsx` / `credentials-identity-2992.test.jsx` / `bind-needs-merge.test.jsx` 不涉及 Profile 菜单行，不改。若发现其他测试断言「纯顾客 GET /api/users/me 的 needs_credentials=true」→ 按 `plan_gap` 回 Architect。
- **损坏/缺失输入拒绝规则**：`GET /api/users/me` 在无 token 时仍 40104；`needs_credentials` 字段缺失时 EditProfile 视为 false；`result.data` 读取异常不崩溃；weapp build 失败或原生 HTML grep 命中 → R6 判红（不得跳过）；runner 找不到 `node_modules/.bin/vitest` / Node 22 必须显式 `exit 1`，禁止静默跳过 R2/R3/R5/R6。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3546/plan.md --checklist` 与 `--lint-plan`（token 只从合同表照抄）；`cd backend && go test ./handlers -list '3546|TestGetCurrentUser_2446_NeedsCredentials'` 必须非空；`scripts/verify-3546.sh` 必须 `source scripts/verify-lib.sh` 并用 `verify_lib_finish 3546` 收尾；重命令（go build/test、vitest、eslint、build:weapp）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`。
- **静态扫描盲区**：`needs_credentials` 生产读取点仅 `Profile.jsx:623`、`user_staff.go:1918/2106/2471`、`wechat_bind.go:323/402`、`Bind.jsx:200`；本单只改 `user_staff.go:2106` 与 Profile/EditProfile 渲染；若发现第 5 个入口读取 `needs_credentials` 渲染入口 → 回本计划补行。grep 契约须带显式根（`git grep -- backend frontend-mobile/src docs`）。
- **核心文档一致性**：`docs/spec/ui/ui.md`、`docs/spec/api/api.md` 属 `AGENTS.md` `## Core Documents` → 已登记 `[Core Update Required]` 与 `## Core Update`，先改文档再改代码。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`；未选中模块按上文逐条 `SKIP:CHECK_NOT_SELECTED` 内联；`WARN:CHECK_UNKNOWN_TAG size:S` 已记录。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 纯顾客不显示入口（本单不新增普通修改密码入口） | Architect（本单） | Issue 期望「纯顾客不显示该入口（或对其改为普通修改密码入口）」二选一；既有 `Credentials` 文案「用于 PC 管理后台登录」与 A22「仅服务员工 PC 登录凭据」→ 选不显示；普通改密另立 Issue | 若 Owner 改判需要纯顾客改密入口 → 另立 Issue，本单不回退 |
| D-2 员工判定 = 当前上下文 `GetBusinessRole != BusinessRoleCustomer` | Architect（本单） | 与 `Profile.jsx:219`/`EditProfile.jsx:86` 的 `isStaff`（role 非 USER）及 ui.md「员工个人中心」一致；合并后员工以员工上下文登录时显示；顾客上下文隐藏，可经「切换登录点」进入员工上下文 | 若要求按「任意组织关系」而非当前上下文显示 → 需新增后端字段/查询，另立 Issue |
| D-3 入口位置 = 个人资料页（`EditProfile`）内 weapp-only 区块；Profile 独立菜单行删除 | Architect（本单） | Owner 反馈「应放在个人资料里」+ Issue 期望「并入个人资料页/菜单的交互位置」+ A22 无 H5 入口；只用 Taro `<View>/<Text>` 可点击行 | 若 Owner 要求保留个人中心菜单行 → 属产品变更，回 Architect |
| D-4 不改 #2446 合并成功页与 #2992 身份校验，不改 PUT /api/users/me 与合并响应字段 | Architect（本单） | Issue 明确「不改变 #2446 合并后员工设置 PC 登录凭据主链路与 #2992 身份校验」；本单只收口 GET /api/users/me 暴露面 + 入口位置 | 若审计要求 PUT 响应也按员工上下文门控 → 另立 Issue，不动本单主链路 |
| D-5 不改凭据页深链可直达性 | Architect（本单） | 本单缺陷是「Profile 入口误出现 + 归属位置」，凭据页无导航入口时不应独立判定权限；#2992 页面身份校验保持原样 | 若要求纯顾客直链 `/pages-weapp/credentials/index` 拦截 → 另立 Follow-up（会触碰 #2992 页面守卫） |
| D-6 `needs_credentials` 函数语义与字段名不变 | Architect（本单） | 兼容 #2446 合并响应与旧客户端；只改 `GET /api/users/me` 的返回值门控 | 若要求新增字段名 → 违反不改变主链路，另立 Issue |
| D-7 测试证据形态 = jsdom 真实渲染 + Go 定向测试 + weapp 构建探针 | Architect（本单） | 流水线无真机；AGENTS 要求「控件可见可点」而非仅文案；R2/R3 用 `render(`/`fireEvent`，R6 用已编译 wxml 探针兜底 | 真机截图由 Ops/验收阶段补充；本单合同不要求真机截图 |

## Out of Scope

- **普通顾客修改密码流程**：本单不在 weapp 为纯顾客新增改密页面/入口（D-1）。
- **凭据页深链对纯顾客的拦截**：`Credentials.jsx` 页面本身与 `/pages-weapp/credentials/index` 路由守卫不动（D-5）。
- **#2446 合并成功页（`Bind.jsx`）与 #2992 `expect_iam_sub` 身份校验**：不改（D-4）。
- **`PUT /api/users/me` 与 `POST /api/wechat-bind/merge` 响应中的 `needs_credentials`**：不改（D-4/D-6）。
- **H5 新增设置登录账号入口**：A22 明确无 H5 对等入口，不改。
- **真实微信真机截图/生产数据验证**：流水线内不执行；由 Ops 验收阶段按需补。

### Workload

- Size: S
- Basis: 2 个实现源文件（`user_staff.go` + 2 个前端 JSX）+ 2 个测试文件（后端测试 + page-smoke）+ 1 个 evidence runner + 4 份文档；6 条合同行；无 migration、无新增依赖、无新增路由、无外部依赖；单一 Bug 口径收口 + 入口归属迁移。
- Confidence: high

## Dependencies

无前置 Issue（`## Dependencies`：无）。不拆分：本单是同一缺陷的两层修复（后端 `needs_credentials` 员工上下文收口 + 前端入口迁移），拆开会产生「纯顾客后端已 false、个人中心仍因旧字段显示 false 但入口位置未迁移」不一致中间态。

*Model: deepseek/deepseek-flash*

