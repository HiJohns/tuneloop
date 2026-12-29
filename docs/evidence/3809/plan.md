## Accepted Plan (Rev 1)

Issue: #3809 — [Bug][PC] 商户管理「添加管理员」检测到已注册账号后仍可提交新建用户（重复提示未阻断）
Checks-Index: v1
Tags: bug, status:todo, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-pc/src/components/MerchantMemberManagement.jsx,frontend-pc/src/components/SiteMemberApplyModal.jsx,frontend-pc/src/utils/memberDuplicateGuard.js,frontend-pc/tests/memberDuplicateGuard-3809.test.mjs,frontend-pc/tests/memberDuplicateWiring-3809.test.mjs,scripts/verify-3809-ui.mjs,scripts/verify-3809.sh,docs/spec/ui/ui.md,docs/evidence/3809/plan.md,docs/evidence/3809/R1-member-duplicate-guard.txt,docs/evidence/3809/R2-member-duplicate-wiring.txt,docs/evidence/3809/R3-member-duplicate-ui.txt,docs/evidence/3809/R4-lint-build-regression.txt,docs/evidence/3809/R5-doc-sync.txt,docs/evidence/3809/evidence.json,docs/evidence/3809/pre-ready-3809.json" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`（流程/工作量标签，不是检查模块，登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,evidence-provenance.md,multi-node-collaboration.md`：未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`——`frontend-diag` 无 JS 运行时错误/白屏诉求，根因由源码直接定位（Step 2 direct-fix，不新增诊断 console）；`api-path-check` 只读核对既有端点无 URL/double-prefix 变更；`contract-check` / `external-api-check` 不改请求/响应结构或外部 API；`i18n-scan` 不新增 locale/导出体系，只复用既有中文文案；`migration-audit` / `reachability` / `e2e-replay-assertion` 无迁移/报表/数据链路；`presentation-contract` 不新增 section/label locale/export 体系；其余未选模块按不触发处理。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `nl` / `selector` / `plan-lint.sh`），未运行 `node` / `npm` / `eslint` / `vite build` / `go build` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性（无冲突）**：已读 `AGENTS.md` → `## Core Documents`；`docs/spec/ui/ui.md` 对成员弹窗仅写「命中即标红已注册并提供改为绑定现有用户」，未规定命中后必须禁止 `new_users` 提交，与 Issue 期望不冲突，属补齐既有阻断口径（澄清说明，非产品语义变更）；`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md` 无冲突。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期记录（无与 #3809 冲突的既有结论）。

## 0. 现状核对（只读，baseline `origin/develop` @ `9035ed304c6a82be583c8787c5608bc9067f6cf0`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | 新建用户表单在用户名/邮箱/手机失焦时调用 `GET /api/users/check`；命中后设置 `duplicates[field]=true` 与 `existingUser`，标红「该用户名/邮箱/手机号已注册」 | `frontend-pc/src/components/MerchantMemberManagement.jsx:182-195,606-641` | 重复提示与「改为绑定现有用户」已有，但未参与提交门禁 |
| F2 | `hasDuplicate` 仅用于渲染红色提示与「改为绑定现有用户」链接；`isFormValid()` 只看字段非空与密码输入，`handleSubmit` 在 `formMode !== 'existing'` 时直接 `POST /api/admin/merchants/:id/members` 的 `new_users` | `frontend-pc/src/components/MerchantMemberManagement.jsx:197,227-232,234-306,642-649,672-679` | 检测到已注册账号后「确认添加」仍可点，提交仍走 `new_users` 创建/激活分支（与 #3808 叠加产生跨商户绑定） |
| F3 | 切到「绑定现有用户」后的分支已存在：跨租户发邀请（`InviteKindSelect` 选择直属员工/维修师傅，经 `buildMerchantInvitePayload` 提交 `POST /api/admin/merchants/:id/invites`），同租户直接绑定 `user_ids + selectedRole` | `frontend-pc/src/components/MerchantMemberManagement.jsx:238-277,574-604` | 阻断后必须引导进入该既有分支，不得复制/改写跨租户邀请逻辑 |
| F4 | 同类缺陷（同一模式）存在于网点「添加成员」弹窗：`checkField` / `hasDuplicate` / `isFormValid` / `handleSubmit` 与商户组件逐行同构，命中已注册账号后仍可提交 `new_users` | `frontend-pc/src/components/SiteMemberApplyModal.jsx:69-84,114-119,156-215,348-355,378-390` | 按 AGENTS「Check the Neighbors」同批收敛，避免用户从网点入口重复踩坑 |
| F5 | 全仓 `new_users` 提交点仅上述两处；`StaffManagement.jsx` 撞库走邀请确认框（不改）；后端 `POST /api/admin/merchants/:id/members` / `GET /api/users/check` / `POST /api/admin/merchants/:id/invites` 为既有端点 | `rg -n "new_users" frontend-pc/src`；`backend/main.go:487-499,553` | 前端唯一修复面清晰；后端 #3808、权限 #3810、数据清理 #3811 不在本单 |
| F6 | `frontend-pc` 无 jsdom/vitest（`package.json` 仅 `dev`/`build`/`lint`/`preview`）；既有测试为 `node --test` 纯函数/源码接线断言，真实 DOM 证据由 `esbuild + headless Chromium --dump-dom` 承担 | `frontend-pc/package.json:6-11`；`frontend-pc/tests/` 下既有 `.test.mjs`；`scripts/verify-3759-ui.mjs`、`scripts/verify-3782-ui.mjs` | 证据形态采用纯函数单测 + 源码接线守卫 + 真实浏览器 DOM 流程 |
| F7 | `docs/spec/ui/ui.md` 网点成员弹窗（:3669）与商户「所有人」Tab（:3912）只写到「命中即标红已注册并提供改为绑定现有用户」，未写明命中后禁止 `new_users` 提交；`docs/cases/transit.md:76` 写「exists=true → 标红并切绑定现有用户确认态」 | `docs/spec/ui/ui.md:3669,3912`；`docs/cases/transit.md:76` | 需在 ui.md 补齐重复命中提交门禁说明，避免后续实现再次漏掉 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 检测到 `hasDuplicate` 时阻止「确认添加」提交新建用户（或强制/自动切到绑定现有用户视图），不得再向 `new_users` 发送已存在账号的创建请求 | 新增共享纯函数 `frontend-pc/src/utils/memberDuplicateGuard.js`：`hasRegisteredDuplicate(duplicates)` + `resolveMemberFormSubmit(...)` 返回 `existing` / `blocked-duplicate` / `new` / `invalid`；`MerchantMemberManagement.jsx` 的 `isFormValid()` 仅在 `existing`/`new` 时可提交（`blocked-duplicate` 禁用按钮），`handleSubmit` 首部对 `blocked-duplicate` 早退并 `message.warning`，`invalid` 早退，守卫先于任何 `POST .../members` 的 `new_users` |
| 切到「绑定现有用户」后按现有跨租户分支显示「邀请身份」控件（直属员工/维修师傅）并发送邀请；同租户/同商户行为按产品权限口径单统一 | 保留既有 `switchToExisting` / `existingUser.same_tenant === false` / `InviteKindSelect` / `buildMerchantInvitePayload` / `invitesApi.inviteToMerchant` 与同租户 `user_ids + selectedRole` 分支，不改后端权限与同租户语义；R3 真实 DOM 验证跨租户切换后出现邀请身份控件、选择维修师傅后提交的 `kind` 与选择一致且无 `new_users`；同租户提交 `user_ids` |
| 补 UI 断言 / 真实浏览器复验：已注册账号在新建用户表单无法提交，必须进入绑定/邀请流程；页面提示与最终请求一致 | R2 源码接线守卫（含变异负例）；R3 `esbuild + headless Chromium` 真实 DOM：失焦触发 `GET /api/users/check` 命中 → 红字提示 → 确认按钮禁用 → 0 次 `POST .../members` `new_users` → 移除 disabled 属性强行点击仍被 `handleSubmit` 守卫拦截 → 点「改为绑定现有用户」进入现有视图并完成邀请/绑定；R1 纯函数红绿对照 |
| 同类路径与提示一致性 | 同批在 `SiteMemberApplyModal.jsx` 复用同一 helper 与守卫（F4），R3 增加网点弹窗重复命中阻断 DOM 场景；R2 断言两组件均接入 helper 且 `new_users` POST 前有守卫 |
| 历史/关联边界（#3276、#2546、#3808、#3810、#3811） | 保留 #3276 跨租户邀请身份接线与 #2546 同租户直接绑定（R2/R3/R4 回归）；不改后端（#3808）、不改权限倒置（#3810）、不做数据清理（#3811），均列入 Out of Scope |

## 1. 实现设计（实现前锁定）

### 1.1 新增 `frontend-pc/src/utils/memberDuplicateGuard.js`（纯函数唯一判定）

- `hasRegisteredDuplicate(duplicates = {})`：仅当 `duplicates` 为对象且 `duplicates.username === true` 或 `duplicates.email === true` 或 `duplicates.phone === true` 时返回 `true`；非对象/空值/字符串 `'true'`/`1` 等脏值返回 `false`（防抖/脏 state 不误判）。
- `resolveMemberFormSubmit({ formMode, hasDuplicate, existingUser, username, name, email, phone, autoGenerate, passwordDraft } = {})`，唯一判定优先级：
  1. `formMode === 'existing'` → `existingUser ? 'existing' : 'invalid'`（保留现有绑定/邀请分支前置条件）；
  2. `hasDuplicate` 为真（或由 `duplicates` 经 `hasRegisteredDuplicate` 导出的布尔值为真）→ `'blocked-duplicate'`（对 `new` 模式强制阻断，禁止落入新建分支）；
  3. 新建字段校验与原 `isFormValid()` 等价：`username`/`name`/`phone` trim 后非空，且 `email.trim()` 非空或 `autoGenerate` 为真或 `passwordDraft` 非空 → `'new'`；
  4. 其他 → `'invalid'`。
- 入参兼容非字符串（`String(x ?? '').trim()`），不抛错；禁止依赖 DOM/React，保证 Node 22 纯函数测试可运行。

### 1.2 `frontend-pc/src/components/MerchantMemberManagement.jsx`（主修复）

- 引入 `hasRegisteredDuplicate`、`resolveMemberFormSubmit`；`const hasDuplicate = hasRegisteredDuplicate(duplicates)` 替代现有裸布尔表达式（语义对布尔值等价，对脏值更严格）。
- `isFormValid()` 改为调用 `resolveMemberFormSubmit({...})`，仅当返回 `'existing'` 或 `'new'` 时返回 `true`；因此 `hasDuplicate` 为真且仍处 `new` 模式时「确认添加」按钮 `disabled`。
- 新增 `submitAction`（或等价的统一派生）并在 `handleSubmit` 首部（`setAdding(true)` 之前、任何 `POST` 之前）分支：
  - `'blocked-duplicate'`：`message.warning('该账号已注册，无法按新建用户提交，请改为绑定现有用户')`，立即 `return`（不调用任何 API，不写 `new_users`）；
  - `'invalid'`：立即 `return`（不提交）；
  - `'existing'` / `'new'`：沿用现有分支逻辑，不改变跨租户 `inviteKind` / `buildMerchantInvitePayload` / `identifier` 计算、同租户 `user_ids + selectedRole`、新建用户密码/反馈流程。
- 新建表单重复提示块（`hasDuplicate && existingUser`）保留「该用户已注册」与「改为绑定现有用户」按钮，并补充固定说明「请改为绑定现有用户后再提交（不支持按新用户创建）」；`switchToExisting` / `switchToNew` / `resetForm` 行为不变。
- 不改既有 `existing` 视图的用户信息展示字段、角色、移除/转让所有权逻辑；不改 `isMerchantAdmin` 隐藏逻辑（#3810 另单）；不新增 API 请求。

### 1.3 `frontend-pc/src/components/SiteMemberApplyModal.jsx`（同类路径同批收敛）

- 复用同一 `hasRegisteredDuplicate` / `resolveMemberFormSubmit`：`isFormValid()` 与 `handleSubmit` 首部采用相同 `blocked-duplicate` / `invalid` 早退（`message.warning` 文案一致），阻断 `new_users` 提交；保留其既有 `promptApply`、`isNeedApplyError`、`buildSiteApplyPayload`、同租户 `user_ids` 与角色选择逻辑不变。
- 重复提示块同样保留「改为绑定现有用户」并补充说明；不新增 API 请求。

### 1.4 新测试与真实 DOM 验证

- 新增 `frontend-pc/tests/memberDuplicateGuard-3809.test.mjs`（Node 22 内置 `node:test` 纯函数）：
  - fixture 覆盖：`duplicates={email:true}` + 完整新建字段 → `blocked-duplicate`；`duplicates={username:true}` / `{phone:true}` 同样阻断；`duplicates={}` + 完整字段 → `new`；`autoGenerate:false` 且 `passwordDraft` 空且无邮箱 → `invalid`；`formMode:'existing'` + `existingUser` → `existing`；`formMode:'existing'` + `existingUser:null` → `invalid`；脏值 `{username:'true'}` / `null` / `undefined` → `hasRegisteredDuplicate=false`；
  - 负例红绿：内置「旧实现（只看字段非空，忽略 hasDuplicate）」的合成判定函数，断言同样输入会返回可提交（`new`），证明守卫可证伪；输出 contract tokens。
- 新增 `frontend-pc/tests/memberDuplicateWiring-3809.test.mjs`（源码结构断言，无 UI 行为声称）：
  - 断言两个组件均 import 同一 helper、`hasDuplicate` 经 `hasRegisteredDuplicate` 派生、`isFormValid` 使用 `resolveMemberFormSubmit`、`handleSubmit` 中 `blocked-duplicate` 早退位于 `new_users` POST 之前（按源码位置比较）；断言跨租户 `InviteKindSelect` 与 `buildMerchantInvitePayload` 保留、`user_ids` 同租户分支保留；
  - 内置 3 组变异负例（删掉 `blocked-duplicate` 分支 / 把守卫移到 POST 之后 / 旧形态忽略 `hasDuplicate`），断言扫描函数会判红；输出 contract tokens。
- 新增 `scripts/verify-3809-ui.mjs`（esbuild 打包真实组件 + headless Chromium `--dump-dom` 真实 DOM `render(`，stub `window.fetch`，Chromium 缺失 exit 2 不静默 SKIP）：
  - 场景 A（商户弹窗跨租户）：渲染 `MerchantMemberManagement merchantId="m-3809" businessRole="platform_admin"`，stub 列表 URL（`GET /api/admin/merchants/:id/members`，`:id` 取 `m-3809`）返回空列表、`GET /api/users/check`（`email=...`） 返回 `{exists:true,user:{id:'u-ext',name:'外部账号',username_masked:'ext***',email_masked:'ext***@example.com',phone_masked:'138****0000',same_tenant:false}}`；点「添加管理员」打开 Modal，输入用户名/姓名/邮箱/手机并让邮箱失焦（原生 setter + input/change/blur），等待红字「该用户已注册」；断言「确认添加」按钮 `disabled`、`window.fetch` 记录中 0 次 `new_users` 请求；在 DOM 中移除按钮 `disabled` 属性后强行 `click()`，断言仍无 `new_users`/member POST 且出现阻断 warning（handler 守卫生效）；点「改为绑定现有用户」，断言进入现有用户视图且出现「邀请身份」控件与「直属员工」「维修师傅」选项；选择「维修师傅」并点「确认添加」，断言发出 `POST /api/admin/merchants/:id/invites`（`:id=m-3809`）且 body `{identifier, kind:'repair_technician'}`、0 次 `new_users`；
  - 场景 B（商户弹窗同租户）：同流程但 stub 返回 `same_tenant:true`；重复命中后确认禁用且 0 次 `new_users`；切「改为绑定现有用户」后点确认，断言发出 `POST /api/admin/merchants/:id/members`（`:id=m-3809`）且 body 含 `user_ids:[{user_id:'u-same',role:'merchant_admin'}]`、0 次 `new_users`、0 次邀请；
  - 场景 C（网点弹窗同类路径）：渲染 `SiteMemberApplyModal open siteId="s-3809" siteName="测试网点" roles=[...]`，输入并失焦命中 `GET /api/users/check`，断言红字提示、确认按钮 `disabled`、0 次 `new_users`；移除 `disabled` 强行点击仍被守卫阻断；
  - 全程监听 `error` / `unhandledrejection`，要求 0 JS 错误；脚本输出 R3 tokens，任一断言失败 exit 非 0。

### 1.5 证据 runner `scripts/verify-3809.sh`（新增）

- 结构沿用 `scripts/verify-3782.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3809`；末行 `verify_lib_finish 3809`；支持 `r1|r2|r3|r4|r5|all`；`verify_lib_dirty` 排除 `docs/evidence/3809` 与 `tmp`；重命令（node/eslint/build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；Node 22 缺失 exit 2。
- `r1` → `docs/evidence/3809/R1-member-duplicate-guard.txt`：`cd frontend-pc && node --test tests/memberDuplicateGuard-3809.test.mjs`，收集 R1 tokens + `GUARD_UNIT_EXIT=0`。
- `r2` → `docs/evidence/3809/R2-member-duplicate-wiring.txt`：`cd frontend-pc && node --test tests/memberDuplicateWiring-3809.test.mjs`，收集 R2 tokens + `WIRING_EXIT=0`。
- `r3` → `docs/evidence/3809/R3-member-duplicate-ui.txt`：`node scripts/verify-3809-ui.mjs`，收集 R3 tokens + `UI_NO_JS_ERRORS=1`、`UI_RENDER_EXIT=0`。
- `r4` → `docs/evidence/3809/R4-lint-build-regression.txt`：Node 22 ESLint JSON 统计改动源文件 `no-undef=0` 与 `LINT_EXIT=0`；`npm run build`（vite fresh）`BUILD_EXIT=0`；既有 `cd frontend-pc && node --test tests/inviteMerchantCrossTenant-3276.test.mjs` 输出 `EXISTING_3276_EXIT=0`；既有 `node --test tests/siteMemberApply-2939.test.mjs tests/siteMemberApplyWiring-2939.test.mjs` 输出 `EXISTING_2939_EXIT=0`；汇总 `REGRESSION_EXIT=0`。
- `r5` → `docs/evidence/3809/R5-doc-sync.txt`：只读静态审计 `docs/spec/ui/ui.md` 含 `#3809` 且商户/网点成员两处重复命中阻断说明齐全，输出 R5 tokens + `DOC_AUDIT_EXIT=0`。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3809.sh all` 生成 R1–R5 产物，再生成 `docs/evidence/3809/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`api-path-check.md`）与 `docs/evidence/3809/pre-ready-3809.json`。

### 1.6 文档同步

- `docs/spec/ui/ui.md:3669`（网点成员弹窗）与 `:3912`（商户「所有人」Tab 管理员列表/跨租户分支）各补一句 `#3809` 口径：新建用户表单 `GET /api/users/check` 命中已注册账号时，`确认添加` 必须禁用且提交守卫拒绝 `new_users`，须先切「绑定现有用户」；跨租户走邀请（供选邀请身份）/网点申请分支、同租户直接绑定语义保持不变。
- 不改 `docs/cases/transit.md:76` 既有描述（已写命中即切绑定确认态，与本修复一致）；不改 `docs/spec/api/api.md`、`docs/spec/permissions.md`；不改 `docs/cases/h5-weapp-differences.md`（PC-only 修复，无 H5/weapp 差异）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 已注册账号在商户新建用户表单仍可点「确认添加」，返回 201 并生成 `new_users` 创建/激活 | 新建用户表单填已存在邮箱/用户名/手机并失焦触发 `GET /api/users/check` 命中后点击确认 | `hasDuplicate` 只用于红字提示/链接，未进入 `isFormValid()` 与 `handleSubmit` 门禁（`MerchantMemberManagement.jsx:197,227-232,234-306`） | 既有 #3276 只断言 `existing` 分支跨租户邀请身份接线，未断言「重复命中 → 提交被禁用/拦截」；PC 无断言把提示状态与请求计数关联 | `SiteMemberApplyModal.jsx:69-84,114-119,156-215` 逐行同构，同样可提交 `new_users` | 共享纯函数 `utils/memberDuplicateGuard.js` + 两个组件接入（`isFormValid` 禁用 + `handleSubmit` 首部守卫） | R1 旧实现（忽略 hasDuplicate）合成函数返回可提交被断言判红；R3 修前真实 DOM 点击确认会发出 `new_users` 请求，修后 0 次且按钮 disabled | R1 纯函数夹具、R2 源码接线+变异负例、R3 真实 DOM 请求计数三者持续断言 |
| 移除按钮 disabled 属性或程序化触发提交仍可能绕过前端门禁 | 在重复命中状态强行派发点击 / 键盘触发提交 | 只在 UI 禁用按钮、`handleSubmit` 未做 `blocked-duplicate` 早退 | 无「禁用态被绕过仍不得发请求」断言 | 两个表单弹窗的 `handleSubmit` | `handleSubmit` 首部 `resolveMemberFormSubmit` 返回 `blocked-duplicate` 立即 `return` 并 warning | R3 在 DOM 移除 disabled 后 click，断言 fetch 无 `new_users`/member POST 与 warning 存在；R2 断言守卫位于 POST 之前并变异（移到 POST 后）判红 | R2 位置断言 + 变异负例；R3 强行点击场景 |
| 阻断后用户无法进入绑定/邀请流程，或跨租户仍走直接绑定 | 命中重复后未提供可用切换路径 / 切到 existing 分支后 `same_tenant=false` 未显示邀请身份 | 若修复只禁用确认而不保留现有切换与跨租户邀请分支，或复制改写邀请逻辑 | 无「重复命中 → 切换 → 邀请身份控件 → 实际邀请请求 kind」端到端断言 | `MerchantMemberManagement.jsx` 既有 `switchToExisting` 与 `InviteKindSelect` / `buildMerchantInvitePayload`；`SiteMemberApplyModal.jsx` 的 `promptApply` 分支 | 保留既有 existing 分支不动，仅新增阻断与引导 | R3 场景 A 点击「改为绑定现有用户」后断言邀请身份选项存在、选择维修师傅后 `POST /api/admin/merchants/:id/invites` body `kind=repair_technician` 且无 `new_users`；R4 既有 #3276 测试通过 | R3 端到端 DOM 场景 A；R2 断言 `InviteKindSelect` 与 `buildMerchantInvitePayload` 仍存在 |
| 同租户重复账号被误发邀请或同租户直接绑定回归 | 命中 `same_tenant:true` 账号后切换绑定并提交 | 阻断逻辑若按 `hasDuplicate` 一刀切改写 `existing` 分支或错用 `inviteKind` | 无「同租户仍 `user_ids` 直接绑定、0 邀请」断言 | `MerchantMemberManagement.jsx:238-277` `existing` 同租户分支；`SiteMemberApplyModal.jsx` 同租户直绑分支 | 阻断只作用于 `formMode === 'new'`；`existing` 分支保持不变 | R3 场景 B 断言提交 `POST /api/admin/merchants/:id/members` body `user_ids:[{user_id:'u-same',role:'merchant_admin'}]` 且无邀请/无 `new_users`；R1 `existing` 判定通过 | R1 `existing` 夹具 + R3 场景 B + R4 既有回归 |
| 网点成员弹窗存在完全相同的重复提交缺陷 | 网点「添加成员」新建用户表单填已注册账号后点击确认 | 同一模式复制在两个组件，修复只改商户组件会漏掉网点入口 | 无跨组件同构扫描/断言；既有 #2939 只覆盖 40311/40911 need-apply 判定 | `SiteMemberApplyModal.jsx:69-84,114-119,156-215,348-355` | 两个组件复用同一 helper 与相同早退守卫 | R2 断言 `WIRING_SITE_MODAL_GUARD=1`（两组件均 import helper 且守卫位置正确）；R3 场景 C 真实 DOM 命中后确认禁用且 0 `new_users`；合成旧形态被 R1 负例判红 | AGENTS 邻居检查；R2 两文件同源接线断言 + R3 三场景 DOM |
| 重复检查结果因输入修改被清除后仍残留 `existingUser`，状态不一致 | 命中重复后改字段清 `duplicates[field]=false`，但 `existingUser` 仍在；或脏值被当成真 | 现有状态分散（`duplicates` 布尔、`existingUser` 对象），裸 `||` 判定无显式类型收口 | 无脏值/非布尔夹具；仅测试正常布尔 | 两个组件的 `duplicates` state 与 `hasDuplicate` 派生点 | `hasRegisteredDuplicate` 严格只认布尔 `true`，集中派生；`resolveMemberFormSubmit` 统一优先级 | R1 断言 `{username:'true'}`/`null`/`undefined` 不阻断、`{email:true}` 阻断；R2 断言两组件不再使用裸 `duplicates.username || ...` 表达式 | R1 脏值负例 + R2 源码断言统一入口 |
| 文案/提示与最终请求不一致，用户不知道为何不能提交 | 命中重复后按钮禁用但无说明，或确认后提示与请求分支不符 | 阻断静默发生、提示块未解释下一步；既有提示只说「该用户已注册」 | 无「禁用原因文案 + 请求分支」一致性断言 | 两个表单重复提示块与 `message.warning` | 提示块补充「请改为绑定现有用户后再提交」，`message.warning` 同义；保留原红字与切换链接 | R3 断言 DOM 含「该用户已注册」「改为绑定现有用户」且强点后 warning 文本出现；R1/R2 断言 guard 返回 `blocked-duplicate` | R3 DOM 文本断言 + R5 文档同步 |
| 后续重构再次把 `hasDuplicate` 从提交门禁漏掉导致回归 | 未来修改表单校验/提交逻辑只保留视觉提示 | 缺少单一判定 owner 与源码接线守卫，提示与门禁可再次分叉 | 无源码结构断言/变异负例保护 | 两个组件 `isFormValid`/`handleSubmit`；`SiteMemberApplyModal` 后续共用页面 | `utils/memberDuplicateGuard.js` 单一判定 + 两组件接线 + R2 变异负例 | R2 合成三种变异（删早退/移后/旧形态）必须判红；R1 旧实现红绿对照 | R1/R2/R3 持久测试 + R5 ui.md 规格说明 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享纯函数判定：重复命中阻断新建、existing 分支放行、无重复合法新建放行、缺字段/脏值拒绝、旧实现负例红绿 | `frontend-pc/src/utils/memberDuplicateGuard.js`、`frontend-pc/tests/memberDuplicateGuard-3809.test.mjs`、`scripts/verify-3809.sh` | `bash scripts/verify-3809.sh r1`（Node 22 `node --test tests/memberDuplicateGuard-3809.test.mjs`） | `duplicates` 为 `{email:true}`、`{username:true}`、`{phone:true}`、`{}`、脏值；`formMode` 为 `new`/`existing`；`autoGenerate` 与 `passwordDraft` 组合 | PC 前端纯函数（Node 22，无 UI 行为声称） | 重复命中返回 `blocked-duplicate`；无重复完整字段返回 `new`；existing+user 返回 `existing`；existing 无 user/缺字段返回 `invalid`；脏值不阻断；旧实现合成函数在重复命中时返回可提交被断言判红；tokens `GUARD_DUPLICATE_BLOCKS_NEW=1` `GUARD_EXISTING_ALLOWED=1` `GUARD_NO_DUPLICATE_VALID=1` `GUARD_MISSING_FIELDS_BLOCKED=1` `GUARD_NAIVE_OLD_FORM_RED=1` `GUARD_UNIT_EXIT=0` | `bash scripts/verify-3809.sh r1` → `docs/evidence/3809/R1-member-duplicate-guard.txt` |
| R2 源码接线守卫：两组件接入同一 helper、`isFormValid` 与 `handleSubmit` 守卫位于 `new_users` POST 之前、跨租户邀请身份/同租户绑定保留、变异负例判红 | `frontend-pc/src/components/MerchantMemberManagement.jsx`、`frontend-pc/src/components/SiteMemberApplyModal.jsx`、`frontend-pc/src/utils/memberDuplicateGuard.js`、`frontend-pc/tests/memberDuplicateWiring-3809.test.mjs`、`scripts/verify-3809.sh` | `bash scripts/verify-3809.sh r2`（Node 22 `node --test tests/memberDuplicateWiring-3809.test.mjs`，源码结构断言，无 UI 行为声称） | 读取两组件与 helper 源码；合成 3 组旧/变异源码片段 | PC 源码接线（Node 22 `node --test`；真实 DOM 行为由 R3 承担） | 两组件均导入 `hasRegisteredDuplicate`/`resolveMemberFormSubmit` 且无裸 `duplicates.username ||`；`blocked-duplicate` 早退在 `new_users` POST 之前；`InviteKindSelect` / `buildMerchantInvitePayload` / `user_ids` 分支保留；删守卫、移守卫到 POST 后、旧形态三种变异均被捕获；tokens `WIRING_HELPER_IMPORTED=1` `WIRING_VALIDITY_USES_GUARD=1` `WIRING_SUBMIT_GUARD_BEFORE_NEW_USERS_POST=1` `WIRING_INVITE_KIND_RETAINED=1` `WIRING_SITE_MODAL_GUARD=1` `WIRING_MUTATION_NEGATIVE_CAUGHT=1` `WIRING_EXIT=0` | `bash scripts/verify-3809.sh r2` → `docs/evidence/3809/R2-member-duplicate-wiring.txt` |
| R3 真实浏览器 DOM 流程：重复命中提示+确认禁用+0 `new_users`+强行点击被守卫拦截+切绑定后跨租户邀请身份与 kind 一致/同租户直接绑定+网点弹窗同类阻断+0 JS 错误 | `frontend-pc/src/components/MerchantMemberManagement.jsx`、`frontend-pc/src/components/SiteMemberApplyModal.jsx`、`frontend-pc/src/utils/memberDuplicateGuard.js`、`scripts/verify-3809-ui.mjs`、`scripts/verify-3809.sh` | `bash scripts/verify-3809.sh r3`（esbuild 打包真实组件 + headless Chromium 真实 DOM `render(` 与点击/输入事件 + `--dump-dom`；`node scripts/verify-3809-ui.mjs`） | 场景 A：商户弹窗跨租户 `same_tenant:false` 重复命中；场景 B：同租户 `same_tenant:true`；场景 C：网点弹窗重复命中；含移除 disabled 强行 click | PC 真实浏览器 DOM | 场景 A：红字「该用户已注册」显示、确认按钮禁用、0 次 `new_users`；强点后仍 0 次且出现 warning；切现有后出现「邀请身份」（直属员工/维修师傅），选维修师傅提交发出 `POST /api/admin/merchants/:id/invites` body `{identifier, kind:'repair_technician'}`；场景 B：确认禁用且 0 `new_users`，切现有后提交 `POST /api/admin/merchants/:id/members` `user_ids:[{user_id:'u-same',role:'merchant_admin'}]` 且 0 邀请；场景 C：网点弹窗红字、确认禁用、强点 0 `new_users`；全程 0 JS 错误；tokens `UI_DUPLICATE_WARNING_SHOWN=1` `UI_CONFIRM_DISABLED_ON_DUPLICATE=1` `UI_NO_NEW_USERS_POST_ON_DUPLICATE=1` `UI_FORCED_CLICK_BLOCKED=1` `UI_SWITCH_EXISTING_VIEW=1` `UI_CROSS_TENANT_INVITE_KIND_CONTROL=1` `UI_CROSS_TENANT_INVITE_SENT=1` `UI_INVITE_KIND_MATCHES_SELECTION=1` `UI_SAME_TENANT_DIRECT_BIND=1` `UI_SITE_MODAL_DUPLICATE_BLOCKED=1` `UI_NO_JS_ERRORS=1` `UI_RENDER_EXIT=0` | `bash scripts/verify-3809.sh r3` → `docs/evidence/3809/R3-member-duplicate-ui.txt` |
| R4 静态回归：改动源文件 ESLint（`no-undef=0`）+ fresh `npm run build` + 既有 #3276 跨租户邀请身份测试 + 既有 #2939 网点弹窗测试 | `frontend-pc/src/components/MerchantMemberManagement.jsx`、`frontend-pc/src/components/SiteMemberApplyModal.jsx`、`frontend-pc/src/utils/memberDuplicateGuard.js`、`frontend-pc/tests/inviteMerchantCrossTenant-3276.test.mjs`、`frontend-pc/tests/siteMemberApply-2939.test.mjs`、`frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`、`scripts/verify-3809.sh` | `bash scripts/verify-3809.sh r4`（Node 22 ESLint JSON + `npm run build` + 既有定向 `node --test`） | fix commit 后干净工作树；Node 22；前端依赖可用；跑 #3276/#2939 既有定向测试（不跑全量 `node --test`） | PC 构建 + 静态 lint + 既有回归 | `LINT_EXIT=0` `LINT_UNDEF=0` `BUILD_EXIT=0` `EXISTING_3276_EXIT=0` `EXISTING_2939_EXIT=0` `REGRESSION_EXIT=0` | `bash scripts/verify-3809.sh r4` → `docs/evidence/3809/R4-lint-build-regression.txt` |
| R5 文档同步静态审计：`docs/spec/ui/ui.md` 商户「所有人」与网点成员弹窗两处含 `#3809` 重复命中阻断说明（先文档后代码） | `docs/spec/ui/ui.md`、`scripts/verify-3809.sh` | `bash scripts/verify-3809.sh r5`（只读 grep/静态文档断言） | 修后工作树；先文档后代码 | 文档（静态） | ui.md 网点成员弹窗与商户管理员两处均含 `#3809` 重复命中禁用 `确认添加`/拒绝 `new_users`/须切「绑定现有用户」口径；tokens `DOC_UI_SPEC_MERCHANT_BLOCK=1` `DOC_UI_SPEC_SITE_BLOCK=1` `DOC_AUDIT_EXIT=0` | `bash scripts/verify-3809.sh r5` → `docs/evidence/3809/R5-doc-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | Node 22 `node --test` 纯函数单元测试（判定优先级、脏值、负例红绿；无 UI 行为声称） |
| R2 | static | Node 22 `node --test` 源码接线断言 + 变异负例（无 UI 行为声称；真实 DOM 由 R3 承担；UI static exemption 见 D4） |
| R3 | render | esbuild 打包真实组件 + headless Chromium 真实 DOM `render(` + 原生输入/点击事件 + `--dump-dom`（三场景 + 请求计数与载荷断言） |
| R4 | static | Node 22 ESLint JSON + fresh Vite build + 既有定向 Node 测试退出码（无 UI 行为声称；UI 由 R3 承担） |
| R5 | static | 只读文档静态断言（`docs/spec/ui/ui.md`，无 UI 声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 纯函数输入：`{formMode:'new',hasDuplicate:true,username:'linwx1978',name:'林',email:'linwx1978@163.com',phone:'13800000000',autoGenerate:true,passwordDraft:''}`；`hasDuplicate:false` 同字段；`formMode:'existing',existingUser:{id:'u-ext',same_tenant:false}`；`existingUser:null`；`autoGenerate:false,passwordDraft:'',email:''`；脏值 `{username:'true'}` / `null` / `undefined`；旧实现合成函数 | `bash scripts/verify-3809.sh r1`（Node 22 `node --test tests/memberDuplicateGuard-3809.test.mjs`） | `docs/evidence/3809/R1-member-duplicate-guard.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GUARD_DUPLICATE_BLOCKS_NEW=1` `GUARD_EXISTING_ALLOWED=1` `GUARD_NO_DUPLICATE_VALID=1` `GUARD_MISSING_FIELDS_BLOCKED=1` `GUARD_NAIVE_OLD_FORM_RED=1` `GUARD_UNIT_EXIT=0`；重复命中返回 `blocked-duplicate`；旧实现返回 `new` | 重复命中仍返回 `new`/可提交；existing+user 被判 invalid；无重复合法新建被判 invalid；脏值被判阻断；旧实现合成函数未被断言判红；任一 token 偏离期望值 |
| R2 | 两组件源码 + helper 源码；合成变异源码：删 `blocked-duplicate` 分支、把早退移到 `new_users` POST 之后、恢复旧形态 `duplicates.username || duplicates.email || duplicates.phone` | `bash scripts/verify-3809.sh r2`（Node 22 `node --test tests/memberDuplicateWiring-3809.test.mjs`） | `docs/evidence/3809/R2-member-duplicate-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WIRING_HELPER_IMPORTED=1` `WIRING_VALIDITY_USES_GUARD=1` `WIRING_SUBMIT_GUARD_BEFORE_NEW_USERS_POST=1` `WIRING_INVITE_KIND_RETAINED=1` `WIRING_SITE_MODAL_GUARD=1` `WIRING_MUTATION_NEGATIVE_CAUGHT=1` `WIRING_EXIT=0` | 任一组件未导入 helper；`isFormValid` 未用 helper；`blocked-duplicate` 早退缺失或位于 `new_users` POST 之后；`InviteKindSelect`/`buildMerchantInvitePayload`/`user_ids` 丢失；三种变异未被判红；任一 token 偏离期望值 |
| R3 | 本地 `file://` 页面 + stub `window.fetch`：列表 URL（`GET /api/admin/merchants/:id/members`，`:id=m-3809`）返回空列表/`total:0`/`owner_uid:''`/`viewer_is_owner:false`；`GET /api/users/check`（`email=...`）场景 A 返回 `exists:true,user:{id:'u-ext',name:'外部账号',username_masked:'ext***',email_masked:'ext***@example.com',phone_masked:'138****0000',same_tenant:false}`，场景 B 返回 `same_tenant:true,id:'u-same'`，场景 C 同理；`POST /api/admin/merchants/:id/invites`（`:id=m-3809`）返回 `20100`；`POST /api/admin/merchants/:id/members`（`:id=m-3809`）返回 `20000`；DOM 输入触发 blur + 移除 disabled 强行 click；headless Chromium `--dump-dom` | `bash scripts/verify-3809.sh r3`（esbuild + headless Chromium 真实 DOM `render(` + 点击/输入） | `docs/evidence/3809/R3-member-duplicate-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI_DUPLICATE_WARNING_SHOWN=1` `UI_CONFIRM_DISABLED_ON_DUPLICATE=1` `UI_NO_NEW_USERS_POST_ON_DUPLICATE=1` `UI_FORCED_CLICK_BLOCKED=1` `UI_SWITCH_EXISTING_VIEW=1` `UI_CROSS_TENANT_INVITE_KIND_CONTROL=1` `UI_CROSS_TENANT_INVITE_SENT=1` `UI_INVITE_KIND_MATCHES_SELECTION=1` `UI_SAME_TENANT_DIRECT_BIND=1` `UI_SITE_MODAL_DUPLICATE_BLOCKED=1` `UI_NO_JS_ERRORS=1` `UI_RENDER_EXIT=0`；场景 A invite body `kind=repair_technician` 且 0 次 `new_users`；场景 B 请求含 `user_ids` 且 0 邀请/0 `new_users` | 命中后无红字或确认按钮仍可点；出现任何 `new_users` POST；强点后仍发请求；切换后无「邀请身份」或选项缺失；提交 kind 与所选不一致；同租户误发邀请；网点弹窗仍可提交 `new_users`；出现 JS 错误；Chromium 缺失 exit 2 不得判 PASS；任一 token 偏离期望值 |
| R4 | fix commit 后干净工作树；Node 22 + `frontend-pc/node_modules`；改动源文件 + 既有 `inviteMerchantCrossTenant-3276.test.mjs`、`siteMemberApply-2939.test.mjs`、`siteMemberApplyWiring-2939.test.mjs`；fresh `npm run build` | `bash scripts/verify-3809.sh r4` | `docs/evidence/3809/R4-lint-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LINT_EXIT=0` `LINT_UNDEF=0` `BUILD_EXIT=0` `EXISTING_3276_EXIT=0` `EXISTING_2939_EXIT=0` `REGRESSION_EXIT=0` | ESLint 非 0 或 `no-undef>0`；`npm run build` 非 0 或缺 dist；任一既有测试非 0；复用旧 dist/跑全量 `node --test`；任一 token 偏离期望值 |
| R5 | 修后 `docs/spec/ui/ui.md:3669,3912`（先文档后代码）；含 `#3809` 与禁用/拒绝 `new_users`/切绑定说明 | `bash scripts/verify-3809.sh r5`（只读文档静态审计） | `docs/evidence/3809/R5-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_SPEC_MERCHANT_BLOCK=1` `DOC_UI_SPEC_SITE_BLOCK=1` `DOC_AUDIT_EXIT=0` | ui.md 商户或网点任一处缺 `#3809` 阻断说明；仍声称命中后可直接新建；文档读取异常；任一 token 偏离期望值 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3809`）；`dirty=true` 无效；必须在 fix commit 后干净工作树重跑。
- **对账**：token 唯一源为本计划 `## Evidence Contract`；`verify_lib_finish 3809` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **row count**：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- **ID set**：R1 6 token；R2 7 token；R3 12 token；R4 6 token；R5 3 token（与 Evidence Contract 逐字一致）。
- **title/section order**：R3 场景 A/B/C 在真实 DOM 中按「打开弹窗 → 输入/失焦 → 红字 → 禁点 → 强点无请求 → 切换 → 邀请/绑定」顺序断言；R3 事件记录顺序中 `GET /api/users/check` 先于任何提交尝试。
- **language**：仅复用既有中文文案并新增固定中文提示「该账号已注册，无法按新建用户提交，请改为绑定现有用户」「请改为绑定现有用户后再提交（不支持按新用户创建）」；不新增 locale/导出字段。
- **derived values**：`hasDuplicate` 由 `hasRegisteredDuplicate(duplicates)` 派生；提交分支由 `resolveMemberFormSubmit` 派生；`kind` 由 `InviteKindSelect` 选择经 `buildMerchantInvitePayload` 归一化；请求计数由 stub `window.fetch` 记录派生；布尔 token 由真实 DOM/请求/退出码断言计算。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → pre-ready P20 判红（本单不动后端）；不得以构建通过/源码静态断言替代 R3 的真实 DOM 证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3809/R1-member-duplicate-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3809/R2-member-duplicate-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3809/R3-member-duplicate-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3809/R4-lint-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3809/R5-doc-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3809.sh r1` | `docs/evidence/3809/R1-member-duplicate-guard.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GUARD_DUPLICATE_BLOCKS_NEW=1` `GUARD_EXISTING_ALLOWED=1` `GUARD_NO_DUPLICATE_VALID=1` `GUARD_MISSING_FIELDS_BLOCKED=1` `GUARD_NAIVE_OLD_FORM_RED=1` `GUARD_UNIT_EXIT=0` | 同左 | 重复命中仍判可新建；existing+user 被误拒；无重复合法新建被误拒；缺字段/脏值误判；旧实现合成函数未被判红；任一 token 偏离期望值 | dev |
| R2 | `bash scripts/verify-3809.sh r2` | `docs/evidence/3809/R2-member-duplicate-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WIRING_HELPER_IMPORTED=1` `WIRING_VALIDITY_USES_GUARD=1` `WIRING_SUBMIT_GUARD_BEFORE_NEW_USERS_POST=1` `WIRING_INVITE_KIND_RETAINED=1` `WIRING_SITE_MODAL_GUARD=1` `WIRING_MUTATION_NEGATIVE_CAUGHT=1` `WIRING_EXIT=0` | 同左 | 任一组件未接 helper 或 `isFormValid` 未用判定；`blocked-duplicate` 早退缺失/位于 POST 后；跨租户邀请身份或同租户 `user_ids` 丢失；删/移/旧形态三种变异未被捕获；任一 token 偏离期望值 | dev |
| R3 | `bash scripts/verify-3809.sh r3` | `docs/evidence/3809/R3-member-duplicate-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`UI_DUPLICATE_WARNING_SHOWN=1` `UI_CONFIRM_DISABLED_ON_DUPLICATE=1` `UI_NO_NEW_USERS_POST_ON_DUPLICATE=1` `UI_FORCED_CLICK_BLOCKED=1` `UI_SWITCH_EXISTING_VIEW=1` `UI_CROSS_TENANT_INVITE_KIND_CONTROL=1` `UI_CROSS_TENANT_INVITE_SENT=1` `UI_INVITE_KIND_MATCHES_SELECTION=1` `UI_SAME_TENANT_DIRECT_BIND=1` `UI_SITE_MODAL_DUPLICATE_BLOCKED=1` `UI_NO_JS_ERRORS=1` `UI_RENDER_EXIT=0` | 同左 | 命中后红字/禁用缺失；出现任意 `new_users` 请求；移除 disabled 后强点仍发请求；切现有后无邀请身份或 kind 与选择不符；同租户误发邀请/不发 `user_ids`；网点弹窗仍可提交 `new_users`；出现 JS 错误；Chromium 缺失被当 PASS；任一 token 偏离期望值 | dev |
| R4 | `bash scripts/verify-3809.sh r4` | `docs/evidence/3809/R4-lint-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LINT_EXIT=0` `LINT_UNDEF=0` `BUILD_EXIT=0` `EXISTING_3276_EXIT=0` `EXISTING_2939_EXIT=0` `REGRESSION_EXIT=0` | 同左 | ESLint 非 0 或 `no-undef>0`；`npm run build` 非 0 或缺 dist；#3276/#2939 既有测试非 0；复用旧 dist 或跑全量 `node --test`；任一 token 偏离期望值 | dev |
| R5 | `bash scripts/verify-3809.sh r5` | `docs/evidence/3809/R5-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_UI_SPEC_MERCHANT_BLOCK=1` `DOC_UI_SPEC_SITE_BLOCK=1` `DOC_AUDIT_EXIT=0` | 同左 | ui.md 商户或网点任一处缺 `#3809` 重复命中阻断说明；仍声称命中后可直接提交新建；文档读取异常；任一 token 偏离期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  1. Issue #3809 正文与期望（检测到 `hasDuplicate` 时禁止以 `new_users` 提交；切「绑定现有用户」后保留跨租户邀请身份/同租户绑定既有分支；补 UI/真实浏览器复验）；
  2. 实现真值：`frontend-pc/src/components/MerchantMemberManagement.jsx:182-195,197,227-232,234-306,574-604,642-649,672-679`；同类路径 `frontend-pc/src/components/SiteMemberApplyModal.jsx:69-84,114-119,156-215,348-355,378-390`；
  3. 跨租户邀请身份真值（#3276）：`frontend-pc/src/utils/inviteKind.js`（`MERCHANT_INVITE_KINDS`、`DEFAULT_INVITE_KIND`、`buildMerchantInvitePayload`）与 `frontend-pc/tests/inviteMerchantCrossTenant-3276.test.mjs`；
  4. 后端响应真值（只读，不改）：`GET /api/users/check` 返回 `{exists, user:{id,name,username_masked,phone_masked,email_masked,same_tenant,merchant_name,source,matched_fields}}`（`backend/handlers/user_staff.go:3073-3168`）；`POST /api/admin/merchants/:id/members` 与 `POST /api/admin/merchants/:id/invites` 既有契约不变；
  5. 文档真值：`docs/spec/ui/ui.md:3669,3912`；`docs/cases/transit.md:76`；`AGENTS.md` 前端流程可达性审计/Check the Neighbors/核心文档；
  6. 证据框架：`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`prompts/checks/verification-matrix.md`；既有 PC 真实 DOM 先例 `scripts/verify-3759-ui.mjs` / `scripts/verify-3782-ui.mjs`。
- **差异/基线核对（只读，baseline `origin/develop` @ `9035ed304c6a82be583c8787c5608bc9067f6cf0`）**：`gh issue view 3809 --json labels` = `bug,status:todo,size:S`；`nl -ba` 核对 F1–F7 行号；`rg -n "new_users" frontend-pc/src` 仅命中上述两组件；`rg -n "hasDuplicate" frontend-pc/src` 仅命中上述两组件且均只用于渲染提示；若 `/work` 发现基线漂移或同文件冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/check` | `backend/main.go:553`；`handlers.UserStaffHandler.CheckUserExists` | 新建用户表单失焦重复检查（既有）；本单只消费响应 |
| `GET /api/admin/merchants/:id/members` | `backend/main.go:487`；`merchantMemberHandler.ListMembers` | 组件挂载/分页列表读取（既有）；本单不改 |
| `POST /api/admin/merchants/:id/members` | `backend/main.go:488`；`merchantMemberHandler.AddMember` | 同租户 `user_ids` 绑定 / 新建 `new_users`（本单阻断重复账号的 `new_users`）；后端逻辑不改（#3808） |
| `POST /api/admin/merchants/:id/invites` | `backend/main.go:499`；`handlers.InviteToMerchant` | 跨租户加入邀请（既有 `InviteKindSelect` + `buildMerchantInvitePayload`）；本单不改 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3809/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划仅引用注册表内既有端点。API path 核对：`services/api.js` 的 `API_BASE_URL='/api'`，调用侧仅写 `/users/check`、`/admin/merchants/...`，无 `/api/api` 双前缀（`api-path-check` 内联最小结果）。
- **工具预检 / 盲区**：
  1. 本轮 `/analyze` 只读（`gh` / `git` / `rg` / `sed` / `nl` / selector / `plan-lint` / `api-endpoint-check`），未运行 Node/npm/eslint/vite build/go build/全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成；
  2. `frontend-pc` 无 jsdom/vitest（`package.json` 仅 `dev`/`build`/`lint`/`preview`），R1/R2 用 Node 22 内置 `node --test`，R3 用 `esbuild + headless Chromium --dump-dom` 真实 DOM（沿用 `scripts/verify-3759-ui.mjs` 模式）；Chromium 缺失 exit 2 不静默 SKIP；R4 ESLint 统计 JSON `no-undef` 次数；
  3. 真实浏览器脚本需 stub `window.fetch`（父组件列表 + `/users/check` + `/invites` + `/members`），并用原生 input setter + `input`/`change`/`blur` 事件驱动受控 antd `Input`；若某场景因 antd 受控组件事件时序不稳，须在 `/work` 内修正测试驱动方式并以真实 DOM 断言通过为准，不得降级为纯静态 grep 替代 R3；
  4. 不跑全量 `node --test`、不跑全量 `npm run smoke`（PC 无该脚本）、不把全量 pre-ready 作为行级命令；全量回归由批次 gate 承担；
  5. 真机/真实预生产浏览器人工走查归 acceptance/部署侧，不作为 `/work` 未完成项，也不以静态探针替代 R3 的真实 DOM 证据；token 唯一源为本计划合同表。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 阻断策略：检测到 `hasDuplicate`（用户名/邮箱/手机任一命中已注册）时禁用「确认添加」；`handleSubmit` 首部对 `blocked-duplicate` 早退并 `message.warning`，禁止以 `new_users` 提交已存在账号；不自动切换视图，保留「改为绑定现有用户」显式入口与既有 `switchToExisting`/`switchToNew`/`resetForm` 行为 | Architect 已锁定 |
| D2 | 切「绑定现有用户」后的分支沿用现状：跨租户（`same_tenant === false`）保留 `InviteKindSelect`（直属员工/维修师傅）+ `buildMerchantInvitePayload` 发 `POST /api/admin/merchants/:id/invites`；同租户保持 `POST /api/admin/merchants/:id/members` `user_ids + role=merchant_admin`；不改权限倒置（#3810）、不改同租户语义、不改后端（#3808） | Architect 已锁定（Issue 期望 + #3276/#2546） |
| D3 | 同类路径同批收敛：`SiteMemberApplyModal.jsx` 复用同一 `memberDuplicateGuard` helper 与相同 `blocked-duplicate` 早退（网点弹窗既有 `promptApply` / `user_ids` 分支不变）；不另立缺陷单、不重复实现第二套守卫 | Architect 已锁定（AGENTS Check the Neighbors） |
| D4 | 证据形态：R1/R2 为 Node 22 `node --test` 纯函数/源码接线（R2 含变异负例）；R3 为 esbuild + headless Chromium 真实 DOM `render(` + 输入/点击事件 + `--dump-dom`；R4 ESLint + fresh build + 既有 #3276/#2939 定向回归；R5 文档静态审计；`UI static exemption`：R2 静态接线不声称 UI 行为（真实 DOM 由 R3 承担） | Architect 已锁定（verification-matrix §2.1 + 既有 PC 证据模式） |
| D5 | Core Docs：`docs/spec/ui/ui.md` 现有描述未规定重复命中后的提交门禁，与目标无冲突；本单在 :3669/:3912 补充 `#3809` 阻断说明（先文档后代码，澄清既有「提供改为绑定」口径），不改 `docs/spec/api/api.md`/`permissions.md`/`features.md`/`h5-weapp-differences.md` | Architect 已锁定 |
| D6 | 范围边界：只改 PC 前端两个弹窗组件 + 共享纯函数 + 对应测试/证据/UI 规格；不改后端 `AddMember`/`CheckUserExists`/邀请端点（#3808）、不改成员管理权限倒置（#3810）、不做数据清理（#3811）、不改 `MerchantManagement.jsx` 的 `isMerchantAdmin` 隐藏逻辑、不改移动端/H5、不引入新依赖/测试框架 | Architect 已锁定（Issue 边界 + Out of Scope） |
| D7 | 验证范围：行级只跑 R1–R5（定向 Node 测试 + 真实 DOM + ESLint/build + 既有 3276/2939 回归 + 文档静态）；不跑全量 `node --test`、不跑全量 pre-ready；全量回归由批次 gate 承担 | Architect 已锁定（#70 验证层级 + #2651 吞吐规则） |
| D8 | 检查模块/标签：`WARN:CHECK_UNKNOWN_TAG status:todo`、`size:S` 为流程/工作量标签；selector 返回 5 模块（`light-heavy.md`、`verification-matrix.md`、`plan-completeness.md`、`frontend-diag.md`、`api-path-check.md`）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect 已登记，无未知业务缺陷阻塞 |

## Out of Scope

- 不改后端 `backend/handlers/merchant_member.go` / `user_staff.go` / `member_invite_2114.go` 与任何 Go 测试（重复绑定守卫 #3808、权限口径倒置 #3810 另单）。
- 不改 `docs/spec/permissions.md`、`docs/spec/api/api.md`、`frontend-pc/src/pages/MerchantManagement.jsx` 的 `isMerchantAdmin` 只读视角与 `MerchantMemberManagement.jsx` 的隐藏逻辑（#3810 另单）。
- 不改同租户直接绑定、跨租户邀请身份白名单/载荷结构、网点弹窗 `promptApply` / `isNeedApplyError` / `buildSiteApplyPayload` 既有逻辑（只加重复命中阻断）。
- 不改既有用户信息展示字段、不修复 `existingUser.username/email` 掩码字段展示差异（非本单缺陷）、不改转让所有权/移除成员/分页/搜索逻辑。
- 不做 #3811 数据清理、不改生产库、不改移动端/H5/微信小程序。
- 不修改 `docs/evidence/` 下其他 Issue 的历史证据与 runner；不改 `docs/cases/h5-weapp-differences.md`（PC-only）。
- 不引入新依赖/测试框架/jsdom/vitest；不运行全量 `node --test`、全量 `npm run smoke`（PC 无该脚本）、全量 pre-ready（analyze 只读；行级证据只跑定向测试/真实 DOM/ESLint/build/既有回归）。

### Workload

- Size: S
- Basis: 2 个 PC 组件小改 + 1 个新增纯函数 util + 2 个 Node 测试 + 1 个真实 DOM 验证脚本 + 1 个证据 runner + 1 处 UI 规格同步 + 5 行证据产物 + evidence.json/pre-ready 报告；无后端/模型迁移/端点/外部依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-pc/src/utils/memberDuplicateGuard.js`
- `frontend-pc/src/components/MerchantMemberManagement.jsx`
- `frontend-pc/src/components/SiteMemberApplyModal.jsx`
- `docs/spec/ui/ui.md`

测试与证据 runner：

- `frontend-pc/tests/memberDuplicateGuard-3809.test.mjs`
- `frontend-pc/tests/memberDuplicateWiring-3809.test.mjs`
- `frontend-pc/tests/inviteMerchantCrossTenant-3276.test.mjs`
- `frontend-pc/tests/siteMemberApply-2939.test.mjs`
- `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`
- `scripts/verify-3809-ui.mjs`
- `scripts/verify-3809.sh`

证据与报告：

- `docs/evidence/3809/R1-member-duplicate-guard.txt`
- `docs/evidence/3809/R2-member-duplicate-wiring.txt`
- `docs/evidence/3809/R3-member-duplicate-ui.txt`
- `docs/evidence/3809/R4-lint-build-regression.txt`
- `docs/evidence/3809/R5-doc-sync.txt`
- `docs/evidence/3809/plan.md`
- `docs/evidence/3809/evidence.json`
- `docs/evidence/3809/pre-ready-3809.json`

*Model: DeepSeek V4.1 Flash 1214*

