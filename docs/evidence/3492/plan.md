## Accepted Plan (Rev 1)

Issue: #3492 — [Follow-up][UX] 网点管理员人员管理入口重复；申请创建后缺少审批去向提示
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,size:M" --files "frontend-pc/src/utils/siteMemberEntry.js,frontend-pc/src/components/SiteMemberApplyModal.jsx,frontend-pc/src/components/SiteMemberManagement.jsx,frontend-pc/src/pages/StaffManagement.jsx,frontend-pc/src/pages/InviteManagement.jsx,frontend-pc/tests/siteMemberEntry.test.mjs,frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs,frontend-pc/tests/deferredRolesWiring-2801.test.mjs,frontend-pc/tests/siteMemberIA-3492.test.mjs,scripts/verify-3492.sh,scripts/verify-3492-ui.mjs,docs/spec/ui/ui.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（只读这 5 个）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:M`：两标签不在 `prompts/checks/index.tsv`，按先例登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：被截断模块本单不读取；其意图以 §Input Truth 的内联最小步骤覆盖（无 JS 运行时错误，frontend-diag 不适用；无新端点，api-path 以现有 `services/api.js` 核对；无 schema/迁移，contract-check 只核对既有提交/响应字段不变）。
> - light 边界：本轮仅 `gh issue view`、`git show/log/grep`、只读源码与 evidence；未运行 `go build/test`、`npm build/test`、`eslint`、Chromium、pre-ready 或创建 worktree。重命令与证据由 `/work` 在 heavy 侧经 `heavy-run.sh` 生成。
> - 基线：`origin/develop` @ `af7ab5249`（`git rev-parse HEAD` 与 `origin/develop` 一致，工作树除无关未跟踪件外未改）。

## 现状核对（只读，本轮 @ `af7ab5249`）

| # | 事实 | 位置 / 证据 | 判定 |
|---|------|-------------|------|
| 1 | 网点管理员 `/staff` 顶部同时渲染「网点成员管理」与「申请加入」两个入口 | `frontend-pc/src/pages/StaffManagement.jsx:64-68, 752-788, 1017-1046`（`网点成员管理` L777，`申请加入` L786） | 外层两个相近入口 |
| 2 | 「网点成员管理」Modal 内嵌 `SiteMemberManagement`，其内部又有「添加成员」按钮与「添加成员」Modal | `frontend-pc/src/components/SiteMemberManagement.jsx:400-414, 413-430`；`StaffManagement.jsx:1021-1037` | 进入人员管理 → 网点成员管理 → 添加成员，嵌套重复 |
| 3 | 「申请加入」弹窗只有 identifier/role/note，标题为「申请加入」，提交成功仅 3 秒 toast「已提交申请，等待商户管理员审批」，无审批入口提示 | `frontend-pc/src/components/SiteMemberApplyModal.jsx:23, 55, 75` | 无审批去向提示 |
| 4 | 直接添加/申请双路径都在 `SiteMemberManagement.handleSubmit`：直接绑定 `POST /api/sites/:id/members`，`40311/40911` 走 `promptApply` → `POST /api/sites/:id/members/apply`，成功仅 toast「申请已提交，等待商户管理员审批」 | `frontend-pc/src/components/SiteMemberManagement.jsx:183-204, 214-340`；`frontend-pc/src/utils/siteMemberApply.js:15-30` | 双路径可保留但语义未在同一处说明，且成功无审批角色/入口 |
| 5 | 入口派生 `resolveSiteMemberEntries('site_admin')` 返回 `{canCreateStaff:false, canManageOwnSite:true, canApplyJoin:true}`；`merchant_admin`/`system_admin` 仅返回 `canCreateStaff:true` | `frontend-pc/src/utils/siteMemberEntry.js:20-58` | 需改派生成单一添加入口 + 审批管理入口 |
| 6 | 商户管理员「邀请管理」入口门控为 `isMerchantAdmin || businessRole === 'system_admin'`，其中 `isMerchantAdmin` 仅读 localStorage 缓存；按钮文案「邀请管理」；页面标题「邀请管理」；默认筛选为全部状态 | `frontend-pc/src/pages/StaffManagement.jsx:75, 103, 738-746, 682`；`frontend-pc/src/pages/InviteManagement.jsx:40, 182, 190-196` | 入口依赖缓存、文案未突出申请审批、落页不是待审批列表 |
| 7 | 既有 #2939 接线守卫与 #2801 顺延提示守卫直接读取 `SiteMemberManagement.jsx` 源码 | `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs:21`；`frontend-pc/tests/deferredRolesWiring-2801.test.mjs:23` | 迁出添加弹窗时须同步测试读取路径（断言语义不变） |
| 8 | 文档 `ui.md` v2 口径已写「网点成员管理」「添加成员」（不再叫申请加入），但正文 §3.28.1/§3.31 仍写「申请加入」，组件说明仍是旧简化弹窗 | `docs/spec/ui/ui.md:4163-4196, 4234-4251` | 需同步文档（Core Update） |
| 9 | `frontend-pc` 无 vitest/jsdom 测试运行器；本仓既有 UI 证据做法为 esbuild 打包真实组件 + headless Chromium `--dump-dom`/交互 | `scripts/verify-3266.mjs:1-12`；`scripts/verify-3122-ui.mjs`（分支参考） | UI 行用真实 DOM 渲染证据，非 grep |

## Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §3.28.1 写「邀请管理」按钮；§3.28.2 标题「邀请管理」且未说默认待审批；§3.28.4/§3.31 写「网点成员管理」「申请加入」两按钮及旧简化弹窗 | ① §3.28.1 入口改「申请/邀请管理」（带待审批徽标，`canManageInvites` 派生）；② §3.28.2 标题改「申请/邀请管理」，默认筛选 `pending_approval`（待审批），可清空看全部；③ §3.28.4/§3.31 改为网点管理员仅「网点成员管理」+ 单入口「添加成员」，`SiteMemberApplyModal.jsx` 重写为唯一添加弹窗（直接绑定同商户成员立即生效 / 申请提交需商户管理员审批并显示审批角色与入口），`SiteMemberManagement` 在 `/staff` 内嵌时 `showAddButton={false}`；同步 `resolveSiteMemberEntries` 字段表 | 文档与实现口径一致；任务目标与 v2 提示一致，无规格冲突 |

## 变更方案（实现步骤）

### 1. 入口派生与唯一文案源

修改 `frontend-pc/src/utils/siteMemberEntry.js`：

- `resolveSiteMemberEntries(businessRole)` 返回 `{ canCreateStaff, canManageOwnSite, canAddSiteMember, canManageInvites }`：
  - `site_admin` → `{ false, true, true, false }`（保留「网点成员管理」；唯一「添加成员」；无邀请管理）
  - `merchant_admin` / `system_admin` → `{ true, false, false, true }`（创建员工 + 申请/邀请管理）
  - `platform_staff` → `{ true, false, false, false }`
  - `site_member` → 全 `false`
  - 未知 / 空 → `{ canCreateStaff:true, 其余 false }`（保持 #2934 D5）
- 移除已废弃的旧简化申请弹窗专用 `buildSiteApplyPayload` / `DEFAULT_APPLY_ROLE` 导出（`SiteMemberApplyModal` 重写后改用 `utils/siteMemberApply.js`）；保留 `buildSiteApplyPayload` 的唯一实现 `frontend-pc/src/utils/siteMemberApply.js`（不翻转其 identifier 规则）。
- 新增唯一文案/审批指南常量（供组件与测试共用，禁止组件内散落多份）：
  - `ADD_MEMBER_LABEL = '添加成员'`、`SITE_MEMBER_MANAGE_LABEL = '网点成员管理'`、`INVITE_MANAGE_LABEL = '申请/邀请管理'`
  - `APPROVAL_GUIDE = { approverRole: '商户管理员', approverCode: 'merchant_admin', entryLabel: '人员管理 → 申请/邀请管理', submittedTitle: '申请已提交，等待商户管理员审批', submittedDetail: '审批人：本商户的商户管理员（merchant_admin）。审批入口：人员管理 → 申请/邀请管理（待审批列表）。', directSemantics: '已是本商户成员：选择「绑定现有用户」直接添加，立即生效，无需审批。', applySemantics: '新用户或非本商户成员：提交申请，由本商户的商户管理员审批后生效；审批入口：人员管理 → 申请/邀请管理。' }`

### 2. 单一「添加成员」弹窗（直接添加 + 申请双语义同处说明）

重写 `frontend-pc/src/components/SiteMemberApplyModal.jsx` 为唯一添加弹窗（不再保留旧 3 字段简化申请表单）：

- 从 `SiteMemberManagement.jsx` 迁入完整添加表单与提交逻辑：existing/new 两模式、`GET /api/users/check` 撞库、`POST /api/sites/:id/members` 直接绑定/新建、`POST /api/sites/:id/members/apply` 申请、`40311`（HTTP 403 → catch 侧 `isNeedApplyError`）/`40911`（HTTP 409 result 分支）引导 `promptApply`、`40902` 提示、表单内冲突提示、`pendingActivationNotice`、初始密码弹窗。
- 弹窗标题「添加成员」（不再出现「申请加入」标题/入口）。
- 顶部固定 `Alert` 同处显示两条路径语义：`APPROVAL_GUIDE.directSemantics`（直接添加立即生效）与 `APPROVAL_GUIDE.applySemantics`（申请需商户管理员审批 + 入口）。
- 直接添加成功：`Modal.success({ title: '成员已添加，立即生效', content: '无需审批，成员已绑定到本网点。' })`（若有初始密码继续弹 `InitialPasswordModal`；`pendingActivationNotice` 仍走 `message.info`）。
- 40311/40911 确认框文案明确审批角色与入口后，仍调用 `POST /api/sites/:id/members/apply`（`buildSiteApplyPayload` 规则不变）；提交成功（20100）后显示 `Modal.success({ title: APPROVAL_GUIDE.submittedTitle, content: APPROVAL_GUIDE.submittedDetail })`，明确「商户管理员」+「人员管理 → 申请/邀请管理（待审批列表）」；`40900` 等冲突保持表单内持久提示。
- 导出 `SiteMemberApplyModal` 默认组件；props `{ open, siteId, siteName, roles, onClose, onAdded }`。

### 3. `SiteMemberManagement` 去重与复用

修改 `frontend-pc/src/components/SiteMemberManagement.jsx`：

- 删除内联添加表单/状态/提交逻辑（迁至 `SiteMemberApplyModal`），仅保留成员列表、角色更新 `PUT /api/sites/:id/members/:id`、移除 `DELETE /api/sites/:id/members/:id`。
- 新增 prop `showAddButton = true`；为 `true` 时保留原「添加成员」按钮并打开共享弹窗（供 `/organization/sites` 等未改造调用方继续使用）；为 `false` 时不渲染按钮/弹窗（供 `/staff` 内嵌管理弹窗去重）。
- 保留 `fetchRoles` 注入逻辑与 `onRefresh`。

### 4. `/staff` 人员管理页入口收口

修改 `frontend-pc/src/pages/StaffManagement.jsx`：

- `siteEntries = resolveSiteMemberEntries(meContext.businessRole || readCachedBusinessRole())`；页面 `effectiveBusinessRole` 同样以 `meContext.businessRole` 权威值优先、缓存兜底（不再只读缓存）。
- 网点管理员（`site_admin`）操作区：
  - 唯一添加入口：主按钮「添加成员」（`siteEntries.canAddSiteMember`，无归属网点时 disabled）→ 打开页面级唯一 `SiteMemberApplyModal`（新 unified 弹窗）。
  - 保留「网点成员管理」按钮（`siteEntries.canManageOwnSite`）→ `Modal` 内嵌 `<SiteMemberManagement showAddButton={false} ... />`，管理现有成员列表/角色/移除，不再有内层「添加成员」按钮/对话框。
  - 移除「申请加入」按钮、旧 `SiteMemberApplyModal` 简化用法与相关 state；无归属网点 warning 改为「未找到您的归属网点，「网点成员管理」「添加成员」暂不可用……」。
- 商户管理员 / 系统管理员：`申请/邀请管理` 入口改由 `siteEntries.canManageInvites` 门控（权威角色 + 缓存兜底，不再只靠 `isMerchantAdmin` 缓存 state），按钮文案「申请/邀请管理」，保留待审批 Badge（`GET /api/admin/invites/pending-count`），点击 `navigate('/staff/invites')`；保留「直属成员管理」。
- 网点成员（`site_member`）仍无管理入口；创建/批量导入/维修师入口行为不变。

### 5. 商户管理员「申请/邀请管理」落页直达待审批

修改 `frontend-pc/src/pages/InviteManagement.jsx`：

- 卡片标题 `申请/邀请管理`。
- 状态筛选初始值 `'pending_approval'`（进入即显示待审批列表；清空筛选可看全部状态）；保留 `pending_approval` 行内同意/拒绝与 `POST /api/admin/invites/:id/approve`、`POST /api/admin/invites/:id/reject` 行为。

### 6. 文档与既有测试同步

- 更新 `docs/spec/ui/ui.md`（见 `## Core Update`）。
- 更新既有测试（**被翻转/迁移的既有断言**，均在 `### Verification Matrix` R1/R2 与 Work Summary 列明）：
  - `frontend-pc/tests/siteMemberEntry.test.mjs`：旧 `site_admin.canApplyJoin === true` / token `ENTRY_SITE_ADMIN_APPLY=1` 与旧 apply payload 导数断言 → 新字段 `canAddSiteMember=true`、`canManageInvites` 矩阵、`APPROVAL_GUIDE` 断言；旧 `canApplyJoin` 字段断言删除（断言翻转理由：需求 #3492 单入口且入口改名「添加成员」）。
  - `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`：读取文件由 `SiteMemberManagement.jsx` 改为 `SiteMemberApplyModal.jsx`（实现从后者执行）；`catch` 守卫、`promptApply`、`userFacingErrorMessage`、2 处 `40311/40911` 响应分支断言全部保持。
  - `frontend-pc/tests/deferredRolesWiring-2801.test.mjs`：`Site` 读取文件改为 `SiteMemberApplyModal.jsx`（`pendingActivationNotice` 调用位置随迁），`SITE_EXISTING_CONSUMES` / `MERCHANT_EXISTING_CONSUMES` 语义不变。
- 新增 `frontend-pc/tests/siteMemberIA-3492.test.mjs`：静态结构断言锁定 /staff 单添加入口、无旧「申请加入」、内嵌管理 `showAddButton={false}`、商户「申请/邀请管理」入口、InviteManagement 默认待审批、弹窗使用唯一指南常量与唯一标题；并包含旧源码负例对照（从 `FIX_REF^` 读取旧 StaffManagement 验证存在两入口，证明新断言能区分旧实现）。

### 7. 证据脚本

- 新增 `scripts/verify-3492.sh`（source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3492`，末行 `verify_lib_finish 3492`；重命令经 `heavy-run.sh`）：
  - `r1`：`node --test frontend-pc/tests/siteMemberEntry.test.mjs` + baseline 旧源码红绿检查；产物 `docs/evidence/3492/R1-util-redgreen.txt`。
  - `r2`：`node --test frontend-pc/tests/siteMemberIA-3492.test.mjs frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs frontend-pc/tests/deferredRolesWiring-2801.test.mjs` + 源码/文档静态检查；产物 `docs/evidence/3492/R2-static-wiring.txt`。
  - `r3`/`r4`：调用 `scripts/verify-3492-ui.mjs`（esbuild 打包真实组件 + headless Chromium，缺失 Chromium 时 exit 2 判 FAIL，不 SKIP）；分别产出 `docs/evidence/3492/R3-modal-render.txt`、`docs/evidence/3492/R4-entries-render.txt`。
  - `r5`：受限 `npx eslint` 改动 5 个前端源文件 + `npm run build`（`frontend-pc`）+ 文档断言；产物 `docs/evidence/3492/R5-build-docs.txt`。
- 新增 `scripts/verify-3492-ui.mjs`：
  - `modal`：渲染 `SiteMemberApplyModal` 断言标题/字段/双语义 Alert；用 `window.fetch` 桩驱动两种提交：直接添加返回 20000（`POST /api/sites/:id/members` 计数 1、成功标题含「立即生效」）；403 返回 `{code:40311}` 触发「需要商户管理员同意」确认框 → 点「提出申请」→ `POST /api/sites/:id/members/apply` 返回 20100 → 成功弹窗含审批角色「商户管理员」与入口「人员管理 → 申请/邀请管理」，且不出现直接添加成功提示。
  - `entries`：在 `MemoryRouter` 中渲染真实 `StaffManagement`（fetch 桩覆盖 `GET /api/users/me`、`GET /api/admin/personnel`、`GET /api/sites/tree`、`GET /api/admin/invites/pending-count`），分别以 `user_business_role=site_admin` 与 `merchant_admin` 断言：site_admin 仅 1 个「添加成员」、无「申请加入」、点击「网点成员管理」弹窗内无内层「添加成员」、点击「添加成员」开唯一添加弹窗；merchant_admin 有「申请/邀请管理」「直属成员管理」且无网点添加入口；另渲染 `InviteManagement` 断言标题「申请/邀请管理」、初始筛选「待审批」且列表请求带 `status=pending_approval`。
- 预生产真实页面截图对照（网点管理员/商户管理员操作路径）不提交二进制图片（AGENTS 禁止提交图片）；作为部署侧人工验收项，由 `/review` PASS 时经 `scripts/ops-followup.sh --comment --origin 3492 --action screenshot --target preweb ...` 追加到验收清单。
- 最终 gate 报告落 `docs/evidence/3492/pre-ready-3492.json`（`### Files` 已声明）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 入口派生与审批指南纯函数 + baseline 红绿对照 | `frontend-pc/src/utils/siteMemberEntry.js`、`frontend-pc/tests/siteMemberEntry.test.mjs` | `bash scripts/verify-3492.sh r1` | 干净 worktree；site_admin / merchant_admin / system_admin / site_member / 未知 | PC 纯函数（Node） | site_admin = 创建0/管理1/添加1/邀请0；merchant_admin=创建1/管理0/添加0/邀请1；system_admin 邀请1；site_member 无入口；未知保持创建1且邀请0；旧 `canApplyJoin` 字段已移除；`APPROVAL_GUIDE` 含商户管理员、人员管理 → 申请/邀请管理、立即生效、审批语义；旧源码存在「申请加入」+内层「添加成员」两入口（负例对照） | `docs/evidence/3492/R1-util-redgreen.txt` |
| R2 静态接线与既有守卫迁移（单添加入口、无旧申请入口、无内层添加按钮、邀请入口、默认待审批） | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/pages/InviteManagement.jsx`、`frontend-pc/src/components/SiteMemberApplyModal.jsx`、`frontend-pc/tests/siteMemberIA-3492.test.mjs` | `bash scripts/verify-3492.sh r2` | 干净 worktree；静态源码断言 + 既有 #2939/#2801 测试 | PC 源码/Node | StaffManagement 仅 1 处「添加成员」按钮、0 处「申请加入」、内嵌 SiteMemberManagement 传 `showAddButton={false}`；merchant_admin 入口「申请/邀请管理」由 `canManageInvites` 门控；InviteManagement 默认 `pending_approval` 且标题「申请/邀请管理」；弹窗唯一标题「添加成员」、导入 `APPROVAL_GUIDE`；#2939 catch 守卫/2 响应分支与 #2801 顺延提示断言全绿 | `docs/evidence/3492/R2-static-wiring.txt` |
| R3 统一「添加成员」弹窗 DOM 渲染与交互（双语义说明、直接添加立即生效、40311 申请后显示审批角色/入口） | `frontend-pc/src/components/SiteMemberApplyModal.jsx`、`scripts/verify-3492-ui.mjs` | `bash scripts/verify-3492.sh r3` | Chromium 真实渲染：打开弹窗 / 直接添加 20000 / 40311 → 提出申请 20100 | PC Web（esbuild + Chromium） | DOM 标题仅「添加成员」（无「申请加入」）；Alert 同时含「立即生效」+「商户管理员」+「人员管理 → 申请/邀请管理」；直接添加 POST `POST /api/sites/:id/members` 恰好 1 次且成功标题含「立即生效」；40311 出现确认框、点提出申请后 POST `POST /api/sites/:id/members/apply` 恰好 1 次且成功弹窗含审批角色与入口，不出现直接添加成功提示；弹窗字段标签 5 个 | `docs/evidence/3492/R3-modal-render.txt` |
| R4 `/staff` 角色操作路径渲染（site_admin 单入口/无内层添加弹窗；merchant_admin 申请邀请入口；邀请管理落页待审批） | `frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/pages/InviteManagement.jsx`、`scripts/verify-3492-ui.mjs` | `bash scripts/verify-3492.sh r4` | Chromium 真实渲染 MemoryRouter：site_admin / merchant_admin / InviteManagement | PC Web（esbuild + Chromium） | site_admin：添加按钮数=1、旧「申请加入」=0、创建员工=0、网点成员管理=1；点网点成员管理弹窗内内层「添加成员」=0；点添加成员打开唯一弹窗；merchant_admin：有「申请/邀请管理」「直属成员管理」，网点添加入口=0；InviteManagement：标题「申请/邀请管理」、初始筛选「待审批」、fetch 查询含 `status=pending_approval` | `docs/evidence/3492/R4-entries-render.txt` |
| R5 变更源 lint + frontend-pc 构建 + 核心文档同步 | `docs/spec/ui/ui.md`、`frontend-pc/src/pages/StaffManagement.jsx`、`frontend-pc/src/components/SiteMemberApplyModal.jsx` | `bash scripts/verify-3492.sh r5` | 干净 worktree；受限 eslint 5 个改动源文件；vite build | PC Web 构建/文档 | eslint 0 error（`ESLINT_OK=1`）；`npm run build` exit 0（`BUILD_OK=1`）；`ui.md` 含单添加入口、审批角色/入口指南、`SiteMemberApplyModal.jsx` 统一弹窗与默认待审批口径 | `docs/evidence/3492/R5-build-docs.txt` |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | `business_role` 矩阵：site_admin/merchant_admin/system_admin/platform_staff/site_member/未知空；旧源码 `FIX_REF^:frontend-pc/src/pages/StaffManagement.jsx` 作红对照 | `bash scripts/verify-3492.sh r1` | `docs/evidence/3492/R1-util-redgreen.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `ENTRY_SITE_ADMIN_CREATE=0`、`ENTRY_SITE_ADMIN_MANAGE=1`、`ENTRY_SITE_ADMIN_ADD=1`、`ENTRY_SITE_ADMIN_INVITES=0`、`ENTRY_SITE_ADMIN_LEGACY_APPLY=0`、`ENTRY_MERCHANT_CREATE=1`、`ENTRY_MERCHANT_INVITES=1`、`ENTRY_MERCHANT_ADD=0`、`ENTRY_SYSTEM_CREATE=1`、`ENTRY_SYSTEM_INVITES=1`、`ENTRY_SITE_MEMBER_NONE=1`、`ENTRY_UNKNOWN_CREATE=1`、`ENTRY_UNKNOWN_INVITES=0`、`GUIDE_APPROVER_ROLE=1`、`GUIDE_ENTRY_LABEL=1`、`GUIDE_DIRECT_IMMEDIATE=1`、`GUIDE_APPLY_APPROVAL=1`、`REDGREEN_OLD_TWO_ENTRIES=1` | 将 site_admin 仍派生 `canApplyJoin` 双入口 → `ENTRY_SITE_ADMIN_LEGACY_APPLY` 非 0/0 断言失败；merchant_admin `canManageInvites` 非 1 → 失败；旧源码对照若为 0 处旧入口（无法证明断言能区分旧实现）→ `REDGREEN_OLD_TWO_ENTRIES=0` 判红；guide 缺审批角色或入口 → 对应 token 非 1 | `# build=` / `# commit=` / `# dirty=false`（`verify_lib_provenance 3492` 首行） |
| G0-R2 | 修复后源码（5 个前端源文件）+ 既有测试 + 新静态测试；旧源码负例对照 | `bash scripts/verify-3492.sh r2` | `docs/evidence/3492/R2-static-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `STATIC_STAFF_OLD_APPLY_ENTRY=0`、`STATIC_STAFF_SINGLE_ADD_BUTTON=1`、`STATIC_STAFF_MANAGE_BUTTON=1`、`STATIC_STAFF_EMBED_HIDE_ADD=1`、`STATIC_STAFF_ADD_MODAL_COUNT=1`、`STATIC_STAFF_MERCHANT_INVITE_ENTRY=1`、`STATIC_STAFF_SITE_ADMIN_INVITE_ENTRY=0`、`STATIC_INVITE_DEFAULT_PENDING=1`、`STATIC_INVITE_TITLE=1`、`STATIC_MODAL_GUIDE_IMPORT=1`、`STATIC_MODAL_SINGLE_TITLE=1`、`STATIC_MODAL_OLD_APPLY_TITLE=0`、`WIRING_CATCH_GUARD=1`、`WIRING_RESPONSE_BRANCH_KEPT=1`、`SITE_EXISTING_CONSUMES=1`、`MERCHANT_EXISTING_CONSUMES=1` | StaffManagement 仍保留「申请加入」按钮/导入旧弹窗 → `STATIC_STAFF_OLD_APPLY_ENTRY` 非 0 或按钮数 2；内嵌未传 `showAddButton={false}` → `STATIC_STAFF_EMBED_HIDE_ADD=0`；弹窗标题仍是「申请加入」→ `STATIC_MODAL_OLD_APPLY_TITLE=0` 失败；InviteManagement 默认状态非 pending_approval → token 非 1；#2939/#2801 迁路径后断言失败 → 对应 token 非 1 | 同上 |
| G0-R3 | `SiteMemberApplyModal` 打开态（siteId=`site-3492`、roles=[site_admin,site_member]）；fetch 桩：直接添加 20000 / 首次添加 403+40311 → 提出申请 20100 | `bash scripts/verify-3492.sh r3` | `docs/evidence/3492/R3-modal-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `UI_MODAL_TITLE_ADD=1`、`UI_MODAL_TITLE_APPLY=0`、`UI_SEMANTICS_DIRECT_IMMEDIATE=1`、`UI_SEMANTICS_APPLY_APPROVAL=1`、`UI_SEMANTICS_APPROVER_ROLE=1`、`UI_SEMANTICS_ENTRY_LABEL=1`、`UI_MODAL_FIELD_LABELS=5`、`UI_DIRECT_ADD_POST_COUNT=1`、`UI_DIRECT_ADD_SUCCESS_TITLE=1`、`UI_DIRECT_ADD_IMMEDIATE_TEXT=1`、`UI_NEED_APPLY_PROMPT=1`、`UI_APPLY_POST_COUNT=1`、`UI_APPLY_SUCCESS_TITLE=1`、`UI_APPLY_SUCCESS_APPROVER=1`、`UI_APPLY_SUCCESS_ENTRY=1`、`UI_40311_NO_DIRECT_SUCCESS=1` | 40311 被 catch 吞掉/未弹确认框 → `UI_NEED_APPLY_PROMPT=0`；申请成功仍只 3 秒 toast 无审批入口 → `UI_APPLY_SUCCESS_APPROVER=0` 或 `UI_APPLY_SUCCESS_ENTRY=0`；40311 误走直接添加成功提示 → `UI_40311_NO_DIRECT_SUCCESS=0`；直接添加失败/未提示立即生效 → 对应 token 非期望；Chromium 缺失 → exit 2 判 FAIL（不得 SKIP） | 同上 |
| G0-R4 | `StaffManagement` + `MemoryRouter`：site_admin 与 merchant_admin 两套 localStorage/fetch 桩；`InviteManagement` fetch 桩返回 1 条 pending_approval | `bash scripts/verify-3492.sh r4` | `docs/evidence/3492/R4-entries-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `UI_SITE_ADMIN_ADD_BUTTONS=1`、`UI_SITE_ADMIN_OLD_APPLY_BUTTONS=0`、`UI_SITE_ADMIN_CREATE_BUTTONS=0`、`UI_SITE_ADMIN_MANAGE_BUTTONS=1`、`UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD=0`、`UI_SITE_ADMIN_ADD_MODAL_OPEN=1`、`UI_MERCHANT_INVITE_ENTRY=1`、`UI_MERCHANT_DIRECT_ENTRY=1`、`UI_MERCHANT_SITE_ADD_BUTTONS=0`、`UI_INVITE_PAGE_TITLE=1`、`UI_INVITE_DEFAULT_PENDING=1`、`UI_INVITE_PENDING_ROWS=1` | site_admin 仍出现「申请加入」或 2 个添加按钮 → token 非 0/1；网点成员管理弹窗仍有内层添加按钮 → `UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD` 非 0；merchant_admin 看不到「申请/邀请管理」或误见网点添加入口 → token 非期望；InviteManagement 初始筛选不是待审批/请求未带 `status=pending_approval` → token 非 1 | 同上 |
| G0-R5 | 修复后 5 个源文件 + `docs/spec/ui/ui.md` | `bash scripts/verify-3492.sh r5` | `docs/evidence/3492/R5-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `ESLINT_OK=1`、`BUILD_OK=1`、`DOC_UI_SINGLE_ADD=1`、`DOC_UI_APPROVAL_GUIDE=1`、`DOC_UI_COMPONENT_NAME=1`、`DOC_UI_DEFAULT_PENDING=1` | eslint 有 error → `ESLINT_OK=0`；vite build 失败 → `BUILD_OK=0`；ui.md 未写单入口/审批指南/统一弹窗组件/默认待审批 → 对应 DOC token 非 1；重命令未走 heavy-run 或直接判绿 → runner 失败 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3492.sh r1 > docs/evidence/3492/R1-util-redgreen.txt 2>&1` | `docs/evidence/3492/R1-util-redgreen.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `ENTRY_SITE_ADMIN_CREATE=0`、`ENTRY_SITE_ADMIN_MANAGE=1`、`ENTRY_SITE_ADMIN_ADD=1`、`ENTRY_SITE_ADMIN_INVITES=0`、`ENTRY_SITE_ADMIN_LEGACY_APPLY=0`、`ENTRY_MERCHANT_CREATE=1`、`ENTRY_MERCHANT_INVITES=1`、`ENTRY_MERCHANT_ADD=0`、`ENTRY_SYSTEM_CREATE=1`、`ENTRY_SYSTEM_INVITES=1`、`ENTRY_SITE_MEMBER_NONE=1`、`ENTRY_UNKNOWN_CREATE=1`、`ENTRY_UNKNOWN_INVITES=0`、`GUIDE_APPROVER_ROLE=1`、`GUIDE_ENTRY_LABEL=1`、`GUIDE_DIRECT_IMMEDIATE=1`、`GUIDE_APPLY_APPROVAL=1`、`REDGREEN_OLD_TWO_ENTRIES=1` | 18 个 token 全为期望值 | 仍保留 `canApplyJoin` 双入口 → `ENTRY_SITE_ADMIN_LEGACY_APPLY` 非 0；merchant_admin 无邀请入口 → `ENTRY_MERCHANT_INVITES` 非 1；旧源码对照缺失 → `REDGREEN_OLD_TWO_ENTRIES` 非 1；guide 文案缺失 → 对应 GUIDE token 非 1 | dev |
| R2 | `bash scripts/verify-3492.sh r2 > docs/evidence/3492/R2-static-wiring.txt 2>&1` | `docs/evidence/3492/R2-static-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `STATIC_STAFF_OLD_APPLY_ENTRY=0`、`STATIC_STAFF_SINGLE_ADD_BUTTON=1`、`STATIC_STAFF_MANAGE_BUTTON=1`、`STATIC_STAFF_EMBED_HIDE_ADD=1`、`STATIC_STAFF_ADD_MODAL_COUNT=1`、`STATIC_STAFF_MERCHANT_INVITE_ENTRY=1`、`STATIC_STAFF_SITE_ADMIN_INVITE_ENTRY=0`、`STATIC_INVITE_DEFAULT_PENDING=1`、`STATIC_INVITE_TITLE=1`、`STATIC_MODAL_GUIDE_IMPORT=1`、`STATIC_MODAL_SINGLE_TITLE=1`、`STATIC_MODAL_OLD_APPLY_TITLE=0`、`WIRING_CATCH_GUARD=1`、`WIRING_RESPONSE_BRANCH_KEPT=1`、`SITE_EXISTING_CONSUMES=1`、`MERCHANT_EXISTING_CONSUMES=1` | 16 个 token 全为期望值 | StaffManagement 仍有「申请加入」/内嵌未隐藏添加 → 对应 STATIC token 非期望；弹窗标题非「添加成员」→ `STATIC_MODAL_SINGLE_TITLE` 非 1；#2939 catch 守卫/响应分支丢失或 #2801 提示丢失 → WIRING/SITE token 非 1；InviteManagement 默认非待审批 → `STATIC_INVITE_DEFAULT_PENDING` 非 1 | dev |
| R3 | `bash scripts/verify-3492.sh r3 > docs/evidence/3492/R3-modal-render.txt 2>&1` | `docs/evidence/3492/R3-modal-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `UI_MODAL_TITLE_ADD=1`、`UI_MODAL_TITLE_APPLY=0`、`UI_SEMANTICS_DIRECT_IMMEDIATE=1`、`UI_SEMANTICS_APPLY_APPROVAL=1`、`UI_SEMANTICS_APPROVER_ROLE=1`、`UI_SEMANTICS_ENTRY_LABEL=1`、`UI_MODAL_FIELD_LABELS=5`、`UI_DIRECT_ADD_POST_COUNT=1`、`UI_DIRECT_ADD_SUCCESS_TITLE=1`、`UI_DIRECT_ADD_IMMEDIATE_TEXT=1`、`UI_NEED_APPLY_PROMPT=1`、`UI_APPLY_POST_COUNT=1`、`UI_APPLY_SUCCESS_TITLE=1`、`UI_APPLY_SUCCESS_APPROVER=1`、`UI_APPLY_SUCCESS_ENTRY=1`、`UI_40311_NO_DIRECT_SUCCESS=1` | 16 个 token 全为期望值 | 40311 未弹确认框 → `UI_NEED_APPLY_PROMPT` 非 1；申请成功无审批角色/入口 → `UI_APPLY_SUCCESS_APPROVER`/`UI_APPLY_SUCCESS_ENTRY` 非 1；40311 误走直接成功 → `UI_40311_NO_DIRECT_SUCCESS` 非 1；弹窗仍是旧「申请加入」→ `UI_MODAL_TITLE_APPLY` 非 0；无直接添加立即生效反馈 → 对应 token 非 1；Chromium 缺失 → exit 2 判 FAIL | dev |
| R4 | `bash scripts/verify-3492.sh r4 > docs/evidence/3492/R4-entries-render.txt 2>&1` | `docs/evidence/3492/R4-entries-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `UI_SITE_ADMIN_ADD_BUTTONS=1`、`UI_SITE_ADMIN_OLD_APPLY_BUTTONS=0`、`UI_SITE_ADMIN_CREATE_BUTTONS=0`、`UI_SITE_ADMIN_MANAGE_BUTTONS=1`、`UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD=0`、`UI_SITE_ADMIN_ADD_MODAL_OPEN=1`、`UI_MERCHANT_INVITE_ENTRY=1`、`UI_MERCHANT_DIRECT_ENTRY=1`、`UI_MERCHANT_SITE_ADD_BUTTONS=0`、`UI_INVITE_PAGE_TITLE=1`、`UI_INVITE_DEFAULT_PENDING=1`、`UI_INVITE_PENDING_ROWS=1` | 12 个 token 全为期望值 | site_admin 旧入口仍在/按钮数 2 → `UI_SITE_ADMIN_OLD_APPLY_BUTTONS`/`UI_SITE_ADMIN_ADD_BUTTONS` 非期望；内嵌管理弹窗仍有添加按钮 → `UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD` 非 0；merchant_admin 看不到申请/邀请管理 → `UI_MERCHANT_INVITE_ENTRY` 非 1；邀请管理默认非待审批或请求不带 pending_approval → 对应 token 非 1 | dev |
| R5 | `bash scripts/verify-3492.sh r5 > docs/evidence/3492/R5-build-docs.txt 2>&1` | `docs/evidence/3492/R5-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `ESLINT_OK=1`、`BUILD_OK=1`、`DOC_UI_SINGLE_ADD=1`、`DOC_UI_APPROVAL_GUIDE=1`、`DOC_UI_COMPONENT_NAME=1`、`DOC_UI_DEFAULT_PENDING=1` | 6 个 token 全为期望值 | eslint error → `ESLINT_OK` 非 1；vite build 失败 → `BUILD_OK` 非 1；ui.md 缺单入口/审批指南/统一弹窗/默认待审批描述 → 对应 DOC token 非 1 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R2 | static | Architect 豁免：R2 为源码结构接线与既有守卫迁移断言（`node --test` 静态读取源码），不替代 R3/R4 的真实 DOM 渲染证据 |
| R5 | static | Architect 豁免：R5 为受限 eslint / vite 构建与文档同步断言，不替代 R3/R4 的真实 DOM 渲染证据 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3492/R1-util-redgreen.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3492/R2-static-wiring.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3492/R3-modal-render.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3492/R4-entries-render.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3492/R5-build-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 五份产物首行由 `verify_lib_provenance 3492` 生成，`dirty=false` 需在 fix 提交后的干净 worktree 采集；`scripts/verify-3492.sh` 需 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3492` 收尾；首次按 R1 → R2 → R3 → R4 → R5 生成后，待全部产物齐备再重跑一次以得到全绿（`verify_lib_finish` 对账全合同行）。

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 当前实现基线 | `origin/develop` @ `af7ab5249` | `git rev-parse HEAD origin/develop` 相同；相关文件行号见 §现状核对 |
| 入口派生单一出口 | `frontend-pc/src/utils/siteMemberEntry.js` | 现返回 `{canCreateStaff, canManageOwnSite, canApplyJoin}`；本单改为 4 字段含 `canAddSiteMember`/`canManageInvites` |
| 网点管理弹窗 | `frontend-pc/src/components/SiteMemberApplyModal.jsx`、`frontend-pc/src/components/SiteMemberManagement.jsx` | 旧简单申请弹窗仅 StaffManagement 引用；`SiteMemberManagement` 内含完整添加表单/40311 引导；本单合并到同一弹窗组件 |
| 既有 40311 传输契约 | `frontend-pc/src/services/apiError.js:41-64`（403 → throw ApiError）、`frontend-pc/src/utils/siteMemberApply.js:15-31` | `isNeedApplyError` 与 `NEED_APPLY_CODES=[40311,40911]` 保持不变；`409` 仍 result 分支 |
| 请求/响应契约（Contract C/B） | `frontend-pc/src/services/api.js:727-743`；后端路由见 `scripts/api-endpoint-check.sh --extract` | 保留既有：`GET /api/users/check`、`POST /api/sites/:id/members`、`POST /api/sites/:id/members/apply`、`GET /api/admin/invites`、`GET /api/admin/invites/pending-count`、`POST /api/admin/invites/:id/approve`、`POST /api/admin/invites/:id/reject`；请求体 `existing`（`user_ids`）/`new_users` 与 `{identifier, role}` 不变，无 schema/迁移（Contract A/S 不触发） |
| 邀请管理页 | `frontend-pc/src/pages/InviteManagement.jsx` | 列表读取 `resp.data.invites` / `resp.data.total`，行状态 `pending_approval` 已有同意/拒绝，默认筛选改 pending_approval 不改变响应访问路径 |
| 既有 UI 证据方法 | `scripts/verify-3266.mjs`、`scripts/verify-2404.mjs` | esbuild 打包真实 React/antd 组件 + headless Chromium `--dump-dom`，缺失 Chromium 退出 2 |
| 核心文档约束 | `docs/spec/ui/ui.md:4163-4254`、`docs/cases/member-invitation-v2.md:1-120` | v2 口径：网点管理员添加成员需审批，`member:add` 免审批（本单不改该判定）；本单仅收口入口/提示，不改后端审批规则 |

### 开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）

1. `origin/develop` 仍为 `af7ab5249`（或 `git merge-base --is-ancestor af7ab5249 HEAD` 为真且下列行号事实未变）。
2. `frontend-pc/src/pages/StaffManagement.jsx` 同时含 `网点成员管理` 与 `申请加入` 两个按钮；`SiteMemberManagement.jsx` 含 `添加成员` 按钮/Modal；`InviteManagement.jsx:40` 初始 `status` 为 `undefined`、标题「邀请管理」；`utils/siteMemberEntry.js` 返回 `canApplyJoin`。
3. `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs` 与 `frontend-pc/tests/deferredRolesWiring-2801.test.mjs` 当前读取 `SiteMemberManagement.jsx` 且基线通过（`node --test` 仅由 /work 在 heavy 侧跑）。
4. `frontend-pc/package.json` 无 `test` 脚本、无 vitest；Chromium 可从 `$HOME/.cache/ms-playwright` 发现（缺失时 UI 行按 exit 2 判 FAIL，不得 SKIP）。
5. `bash scripts/api-endpoint-check.sh --extract` 包含本计划引用的全部 `METHOD /api/...`（已核对）。

### 损坏输入拒绝规则（负例设计依据）

1. 弹窗标题/文案不能被旧「申请加入」覆盖；两个添加入口（外层 `申请加入` + 内层 `添加成员`）任一仍在 site_admin 页面即判红。
2. `40311` 以 HTTP 403 抛错形态到达时不得回退为通用「操作失败」或直接添加成功提示；`40911` result 分支必须保留（#2939 不回归）。
3. 申请成功反馈必须同时含审批角色（商户管理员）与审批入口（人员管理 → 申请/邀请管理），缺任一项判红。
4. merchant_admin 的「申请/邀请管理」入口不得只依赖 localStorage 缓存（须权威 `/users/me` + 缓存兜底），且 site_admin 不得出现该入口。
5. Chromium/esbuild/Node 缺失时证据行判 FAIL（exit 2），不得 SKIP 充 PASS；旧版截图/旧 commit 产物不得作本单证据。

### 工具盲区（登记）

1. 静态结构断言（`siteMemberIA-3492.test.mjs`）只读源码文本，不能单独证明控件渲染；因此 R3/R4 用真实 DOM 渲染探针，静态断言只锁接线与文案唯一源。
2. Headless Chromium 渲染是隔离组件/DOM 级证据，不是预生产真实账号端到端；预生产截图对照（网点管理员/商户管理员两路径）登记为部署侧人工验收项（review PASS 时 `ops-followup`），不冒充已完成。
3. `window.fetch` 桩覆盖前后端 HTTP 契约形态（200/403/409），不启动真实后端；后端 `member_invite_2114.go` 不在本单修改，既有 #2939 证据覆盖 40311 后端形态。
4. PC 前端无组件测试运行器，`node --test` 只覆盖纯函数与源码结构断言；R5 以 `frontend-pc` 构建与受限 `eslint` 做编译/静态兜底。

## Decision Lock

| # | 决策 | Owner | 备选与否决理由 |
|---|---|---|---|
| **DL-1** | 网点管理员 `/staff` 保留两个顶层入口：「网点成员管理」（管理现有成员：列表/角色/移除，Modal 内嵌 `SiteMemberManagement showAddButton={false}`）与唯一「添加成员」（打开统一添加弹窗）；移除外层「申请加入」，删除内层重复「添加成员」按钮/表单 | Architect | 备选①只保留「网点成员管理」内层添加 → 仍需点两次，正是本 Issue 抱怨；②删掉「网点成员管理」→ 丢失成员角色/移除能力（现有功能回归），拒绝 |
| **DL-2** | 统一添加弹窗复用 `frontend-pc/src/components/SiteMemberApplyModal.jsx` 文件名并整体重写：同时容纳直接添加（同商户成员立即生效）与申请（40311/40911 → 商户管理员审批）；顶部 Alert 同处说明双语义，申请成功以 Modal.success 显示审批角色 + 入口 | Architect | 备选①新建第三个弹窗文件 → 留下重复弹窗与死代码；②保留旧简化申请弹窗 + 内层添加弹窗 → 仍然重复，且 #2989 的 40311 引导分裂；统一后既满足唯一入口语义区分又保留直接添加/申请双路径 |
| **DL-3** | `resolveSiteMemberEntries` 字段固定为 `{canCreateStaff, canManageOwnSite, canAddSiteMember, canManageInvites}`；移除 `canApplyJoin` 与旧简化申请 payload 导出；未知/空角色保持 `canCreateStaff=true`（#2934 D5） | Architect | 保留 `canApplyJoin` 只会导致旧入口继续被渲染；新字段让 StaffManagement 不再自写 `isMerchantAdmin` 缓存判定（顺手修 merchant_admin 入口依赖缓存问题） |
| **DL-4** | 审批指南文案的唯一 owner 是 `utils/siteMemberEntry.js` 的 `APPROVAL_GUIDE` 常量（角色=商户管理员，入口=「人员管理 → 申请/邀请管理」）；不在组件内硬编码多份 | Architect | 多份字面量会在后续改名时漂移，也便于 R1/R3 双端断言；入口路径不写死具体账号邮箱（预生产账号因租户而异，仅要求角色+入口） |
| **DL-5** | `InviteManagement` 默认筛选 `pending_approval`（可清空看全部），标题/按钮统一「申请/邀请管理」；不新增路由、不改后端与审批规则 | Architect | 默认全部状态时审批人仍需自己筛选；新增独立路由/菜单超出本 Issue 且违 §3.31「不新增独立路由」口径；清空筛选保留历史查看 |
| **DL-6** | UI 证据形态：`scripts/verify-3492-ui.mjs` 用 esbuild + headless Chromium 真实渲染/交互（R3/R4），Chromium 缺失 exit 2 判 FAIL，不 SKIP；R2 仅源码结构断言按 Owner 豁免 `evidence_type: static`（不替代 R3/R4 渲染证据） | Architect | PC 无组件测试运行器；grep/构建不足以证明控件可见可点（#3492 正是入口重复/不可达 Discoverability）；沿用 #3266/#3267/#3122 做法；R2 静态豁免避免源码结构断言被误当作真实渲染 |
| **DL-7** | 预生产真实页面截图对照（网点管理员/商户管理员两路径）不提交二进制图片（AGENTS 禁止提交图片）；作为部署侧人工验收项由 review PASS 时 `ops-followup.sh --comment --origin 3492 --action screenshot --target preweb ...` 追加 | Architect | 仓库证据只能文本/JSON；真实账号操作路径需预生产预置账号，代码侧无法替代；此项不阻塞代码验收，但必须在验收清单留痕 |
| **DL-8** | 核心文档 `docs/spec/ui/ui.md` 同步更新（见 Core Update）；不改 README/API/数据库文档（无 API/模型/迁移变化）；不改 `docs/cases/member-invitation-v2.md`（其权威 v2 口径已一致） | Architect | 文档与实现一致；无新端点/表/权限，无需扩大改动面 |
| **DL-9** | 既有 #2939/#2801 测试只迁移读取文件路径到 `SiteMemberApplyModal.jsx`，不删除/弱化任何断言；`siteMemberApply.js` 的 `isNeedApplyError`/`buildSiteApplyPayload` 规则保持逐字不变 | Architect | 需求是 IA 去重，不是推翻 40311/40911 传输契约；改规则会破坏 #2939 已验收流程 |
| **DL-10** | `siteMemberIA-3492.test.mjs` 纳入 `FIX_REF^` 旧源码负例对照（旧 StaffManagement 必须可被识别为两入口） | Architect | 仅断言新源码存在字符串不能证明能拦截旧缺陷；红绿对照证明测试可证伪 |

## Out of Scope

- 不修改后端 `backend/` 任何 handler/模型/迁移/权限（含 `member_invite_2114.go` 的 40311/40911 返回码、`POST /api/sites/:id/members/apply` 字段与状态机）。
- 不实现未合并的 #3122 v2 lookup/create/invite 新表单（不新增 `POST` 以外的 lookup 端点、不新增 `member:add` 权限位/免审批逻辑）——本单只统一现有入口/弹窗与审批去向提示。
- 不改变商户管理员/系统管理员「创建员工」「批量导入」「直属成员管理」「创建维修师」功能与权限门控（除入口派生字段收敛）。
- 不新增菜单项/独立路由；不改移动端（H5/weapp）页面。
- 不修改 `docs/cases/member-invitation-v2.md`、`docs/spec/api/api.md`、`docs/spec/permissions.md`、`database/migrations/`。
- 不把预生产真实截图二进制提交入库（部署侧人工验收项，见 DL-7）；不修改 `~/.config/opencode` 任何文件。

### Workload

- Size: M
- Basis: 5 个前端源文件（1 个工具模块 + 3 组件/页面 + 1 个弹窗重写/抽取）+ 4 个前端测试文件 + 1 个核心文档 + 2 个证据脚本（verify-3492.sh / verify-3492-ui.mjs）+ 5 份证据产物 + 1 份 gate 报告；无后端/DB/迁移/新外部依赖。
- Confidence: high

## Files（变更文件清单）

修改：
- `frontend-pc/src/utils/siteMemberEntry.js`
- `frontend-pc/src/components/SiteMemberApplyModal.jsx`
- `frontend-pc/src/components/SiteMemberManagement.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/pages/InviteManagement.jsx`
- `frontend-pc/tests/siteMemberEntry.test.mjs`
- `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`
- `frontend-pc/tests/deferredRolesWiring-2801.test.mjs`
- `docs/spec/ui/ui.md`

新增：
- `frontend-pc/tests/siteMemberIA-3492.test.mjs`
- `scripts/verify-3492.sh`
- `scripts/verify-3492-ui.mjs`
- `docs/evidence/3492/plan.md`
- `docs/evidence/3492/evidence.json`
- `docs/evidence/3492/R1-util-redgreen.txt`
- `docs/evidence/3492/R2-static-wiring.txt`
- `docs/evidence/3492/R3-modal-render.txt`
- `docs/evidence/3492/R4-entries-render.txt`
- `docs/evidence/3492/R5-build-docs.txt`
- `docs/evidence/3492/pre-ready-3492.json`

## 执行顺序（/work）

1. 复核 §开工基线复核 1–5；`scripts/plan-source.sh --issue 3492 --fresh` 校验 plan 快照。
2. 改 `utils/siteMemberEntry.js`（4 字段派生 + 文案常量 `APPROVAL_GUIDE`），更新 `tests/siteMemberEntry.test.mjs` 并跑 `node --test frontend-pc/tests/siteMemberEntry.test.mjs`。
3. 重写 `SiteMemberApplyModal.jsx`（迁入完整添加表单 + 双语义 Alert + 成功审批指南 Modal.success + 直接添加立即生效 Modal.success），精简 `SiteMemberManagement.jsx`（共享弹窗、`showAddButton`），改 `StaffManagement.jsx`（单添加入口/无申请加入/内嵌 `showAddButton={false}`/`canManageInvites` 办入口）与 `InviteManagement.jsx`（标题/默认待审批）。
4. 更新 `siteMemberApplyWiring-2939.test.mjs`、`deferredRolesWiring-2801.test.mjs` 读取路径；新增 `siteMemberIA-3492.test.mjs`（含 `FIX_REF^` 旧源码红绿对照）；跑三份 node 测试。
5. 更新 `docs/spec/ui/ui.md`（§3.28.1/§3.28.2/§3.28.4/§3.31）；写 `scripts/verify-3492-ui.mjs` 与 `scripts/verify-3492.sh`（source `verify-lib.sh`，`verify_lib_finish 3492`）。
6. `scripts/work_branch_guard.sh 3492` → commit（含 `Model:` 署名）→ push `origin/issue-3492`（fix commit 含实现/测试/文档/脚本，不含 `docs/evidence/` 产物；plan.md 随后随 evidence 提交）。
7. 在 HEAD=fix commit 的干净工作树（重命令经 `heavy-run.sh`）按 R1 → R2 → R3 → R4 → R5 运行 `bash scripts/verify-3492.sh rN > docs/evidence/3492/Rn-*.txt 2>&1`，再写 `docs/evidence/3492/evidence.json`（rows R1–R5 `pass=true`、真实 token、`commit`=fix commit、`dirty=false`、`checks_applied`=本轮 selector 实际读取 5 模块）；提交并 push `docs(evidence): issue-3492 ...`。
8. 跑最终 gate：`bash ~/.config/opencode/scripts/pre-ready-check.sh 3492 --summary-file tmp/work-summary-3492.md --changed-files tmp/changed-3492.txt --evidence-file docs/evidence/3492/evidence.json --report docs/evidence/3492/pre-ready-3492.json` → `RESULT: PASS`；如报告需入库则补 `docs(evidence)` 提交并 push。
9. 收口 Work Summary（逐行 R1–R5 真实 token/产物路径；说明未改后端/未做 #3122；预生产截图对照作为部署侧人工验收项留待 review PASS 时 `ops-followup`），进入 ready。

### Work Summary 必须覆盖

- R1–R5 逐行真实 token 与产物路径（全 `PASS`/无 `RISK`）。
- 单添加入口与无重复弹窗证据（旧「申请加入」已移除、内嵌管理 `showAddButton={false}`）。
- 直接添加立即生效 + 40311/40911 申请流程与审批角色/入口提示不回归/已补齐（含 DOM 交互 token）。
- merchant_admin「申请/邀请管理」入口（权威角色派生 + 待审批徽标）与 InviteManagement 默认待审批列表。
- 既有测试迁移只改读取路径、未弱化断言；无后端/schema/迁移改动；截图对照登记为部署侧人工验收项。

*Model: deepseek/deepseek-flash*

