## Accepted Plan (Rev 1)

Issue: #3626 — [Follow-up of #3613] RepairWorkflow 验收面板按主角色 role 判定，忽略 roles 多角色集合
Checks-Index: v1

Tags: bug, code:js, frontend-ux, role-gate

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,frontend" --files "frontend-mobile/src/pages/RepairWorkflow.jsx,frontend-mobile/scripts/page-smoke/repair-workflow-accept-3626.test.jsx,scripts/verify-3626.sh,docs/evidence/3626/plan.md,docs/evidence/3626/R1-accept-gate-render.txt,docs/evidence/3626/R2-regression-build.txt" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S` / `WARN:CHECK_UNKNOWN_TAG frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（不打开未选模块，记录 `SKIP:CHECK_NOT_SELECTED`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码与文档阅读 + `api-endpoint-check --extract`），未运行 go/npm/make/vitest/全量 pre-ready，未创建 worktree；运行时/渲染/构建证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单与 `docs/spec/ui/ui.md` §2.9.0 / §2.9.2、`docs/cases/lease-repair.md` R1。文档已写「`/repair` 验收操作仅乐器所在站点的 `site_admin/site_member` 且 `≠ repair_worker_id`（兼职身份也不例外）」，与 #2034 有效角色集合口径一致，无冲突；本单无需 `## Core Update`，不改核心文档。

## 0. 事实口径（只读核对，tracked baseline `origin/develop` @ `116383b87`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 验收面板门控只读主角色 `s.role`：`isSiteStaffHere = siteMemberships.some(s => s.site_id === instrument.current_site_id && ['site_admin','site_member'].includes(s.role))`；`canAccept = status === 'repair_completed' && isSiteStaffHere && currentUserId !== workerId` | `frontend-mobile/src/pages/RepairWorkflow.jsx:156-159`；验收面板渲染 `:329-371` | 复合角色成员（如 `role=repair_technician`、`roles=['site_member','repair_technician']`）被错误判定 `canAccept=false`，看不到「验收通过 / 验收不通过」控件 |
| F2 | 后端 `GetMyRoles` 返回 `sites[].role` 与 `sites[].roles`（`Roles` 列，缺省回退主 `Role` 的 `EffectiveRoles()` 语义）；`roles` 顶层并集已含多角色与 fn_roles | `backend/handlers/role.go:16-85`；`backend/models/models.go:1086-1119` | 前端 `siteMemberships` 来自 `role.data?.sites`，字段结构支持 `roles` 数组 |
| F3 | 后端验收入口 `AcceptRepair` / `RejectRepair` 已用 `hasSiteRole`（内部 `m.Roles` 优先、回退 `m.Role`）判定 `site_admin/site_member`，非本单维修人 | `backend/handlers/repair.go:121-172, 177-230, 678-696` | 后端已接受复合角色；仅前端门控落后，本单只修前端（不改后端、不改后端鉴权） |
| F4 | 页面访问门 `myRoles` 读取 `role.data?.roles`（顶层角色并集），复合角色成员可正常进入 `/repair`；只有 `isSiteStaffHere` 站点维度门控误判 | `frontend-mobile/src/pages/RepairWorkflow.jsx:147-153`；`frontend-mobile/src/pages/RepairWorkflow.jsx:89-92` | 复合角色被挡在验收面板而不是整页「无权访问」 |
| F5 | #3613 的 `effectiveSiteRoles` 改动位于 `origin/issue-3613`（`RepairRequestDetail.jsx`），尚未合入 `origin/develop`；`frontend-mobile/src/utils/role.js` 当前 develop 也没有 #3613 新增函数 | `git show origin/issue-3613:frontend-mobile/src/pages/RepairRequestDetail.jsx`；`frontend-mobile/src/utils/role.js` | 本单不依赖 #3613 分支、不改 `RepairRequestDetail.jsx` / `utils/role.js`；在 `RepairWorkflow.jsx` 用同语义本地纯函数（roles 非空优先、回退 `[role]`、trim+lowercase），避免交叉冲突 |
| F6 | 目标口径来自 #2034 有效角色集合与 `docs/spec/ui/ui.md` §2.9.0 R1 / §2.9.2：验收仅本网点有效角色含 `site_admin`/`site_member`、且非本单维修人；不引入商户级技师兜底、不放宽其他站点/角色 | `docs/spec/ui/ui.md:1350-1351, 1359, 1390-1401`；`docs/cases/lease-repair.md:65-75` | 不翻转既有文档/断言；仅修复前端判定与目标口径对齐 |
| F7 | 现有 page-smoke 无 `RepairWorkflow` 验收门控用例（`rg RepairWorkflow frontend-mobile/scripts/page-smoke` 0 命中）；`h5-scroll-tech-3374.test.jsx` 为技师端相关既有回归 | `frontend-mobile/scripts/page-smoke/`；`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx` | 新增专用渲染测试覆盖正例/负例/回退；R2 带定向 vitest 回归 |
| F8 | 本单仅复用既有端点，不改后端/API/DB：`GET /api/instruments/:id`、`GET /api/repair/:id/records`、`GET /api/site-members/me`、`POST /api/repair/:id/accept`、`POST /api/repair/:id/reject` 均在 `backend/main.go` 注册 | `backend/main.go:371, 622-625, 870`；`bash scripts/api-endpoint-check.sh --extract` | 无新增端点、无 migration、无文档 API 变更 |

## 1. 实现设计

### 1.1 `frontend-mobile/src/pages/RepairWorkflow.jsx`

1. 在组件外新增模块级纯函数（与 #3613 的 `effectiveSiteRoles` 同语义，#2034 有效角色集合）：
   - 取 `s.roles`：当 `Array.isArray(s?.roles) && s.roles.length > 0` 时使用 `s.roles`；否则回退 `[s?.role]`；
   - 逐项 `String(r || '').trim().toLowerCase()` 归一化；空值过滤后返回数组。
2. 将 `isSiteStaffHere` 改为按本网点有效角色集合判定：
   - `siteMemberships.some(s => s.site_id === instrument.current_site_id && effectiveSiteRoles(s).some(r => ['site_admin', 'site_member'].includes(r)))`
   - 保留 `canAccept = status === 'repair_completed' && isSiteStaffHere && currentUserId !== workerId` 语义不变。
3. 不改验收面板 UI 文案/按钮（`验收通过`、`验收不通过`、`乐器已修复，等待验收` / `乐器已修复，等待网点员工验收`）、不改 `handleAction` 端点与请求体、不增加商户级技师兜底、不改其他状态分支（`repair_pending` / `repair_in_progress` / `takeover`）与页面访问门 `myRoles`。

### 1.2 新增 `frontend-mobile/scripts/page-smoke/repair-workflow-accept-3626.test.jsx`

使用 vitest + jsdom 真实 `render(` + `fireEvent` + `screen` + `@testing-library/react`（`MemoryRouter` 路由 `/repair?instrument_id=inst-1` 挂 `RepairWorkflow`）；`fetch` 桩返回 `/site-members/me`、`/instruments/inst-1`、`/repair/inst-1/records`，`accept` POST 返回 20000；token 由 helper 构造 JWT（payload 含 `sub`、`role=STAFF`、`exp`）并写入 `localStorage.token` / `token_expiry`。每个用例 `afterEach` cleanup + `vi.unstubAllGlobals()`。用例与 token：

- **正例（复合角色成员）**：`sub=staff-1`、`instrument.current_site_id=site-1`、`repair_status=repair_completed`、`repair_worker_id=tech-1`；`/site-members/me` 返回 `roles=['site_member','repair_technician']`、`sites=[{site_id:'site-1', role:'repair_technician', roles:['site_member','repair_technician']}]`；断言「验收通过」「验收不通过」可见（修前因主角色 `repair_technician` 而不可见），`fireEvent.click('验收通过')` 后等待 `/api/repair/inst-1/accept` 的 POST 被调用；输出 `ACCEPT3626_COMPOSITE_VISIBLE=1`、`ACCEPT3626_COMPOSITE_ACCEPT_API=1`。
- **正例（`roles` 缺失/空回退主 `role`）**：`sub=staff-2`；`sites=[{site_id:'site-1', role:'site_admin', roles:[]}]`（以及缺失 `roles` 字段形态）；断言「验收通过」可见；输出 `ACCEPT3626_LEGACY_FALLBACK_VISIBLE=1`。
- **负例（非本网点）**：`sub=staff-3`；`roles=['site_member']`、`sites=[{site_id:'site-2', role:'site_member', roles:['site_member']}]`；断言页面加载完成显示「乐器已修复，等待网点员工验收」，`queryByText('验收通过')` / `queryByText('验收不通过')` 均为 null；输出 `ACCEPT3626_OTHER_SITE_HIDDEN=1`。
- **负例（无员工角色）**：`sub=tech-2`；`roles=['repair_technician']`、`sites=[{site_id:'site-1', role:'repair_technician', roles:['repair_technician']}]`；页面可访问但无验收控件；输出 `ACCEPT3626_NO_STAFF_ROLE_HIDDEN=1`。
- **负例（被指派维修师本人，复合角色）**：`sub=tech-1`（等于 `repair_worker_id=tech-1`）；`roles=['site_member','repair_technician']`、`sites=[{site_id:'site-1', role:'repair_technician', roles:['site_member','repair_technician']}]`；断言无验收控件且显示等待验收文案；输出 `ACCEPT3626_SELF_WORKER_HIDDEN=1`。
- **可证伪负例（修前形态对照）**：定义修前主角色判定 `legacyGate = (sites, siteId) => sites.some(s => s.site_id === siteId && ['site_admin','site_member'].includes(s.role))`，对复合角色正例 fixture 断言 `legacyGate(...) === false`；输出 `ACCEPT3626_LEGACY_GATE_RED=1`（证明正例 fixture 确实能触发旧缺陷，断言非恒真）。
- 所有 token 经 `process.stdout.write` 输出，由 `scripts/verify-3626.sh r1` 采集并断言 `ACCEPT3626_VITEST_EXIT=0`。

### 1.3 新增证据 runner `scripts/verify-3626.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3626`；末行由 `verify_lib_finish 3626` 对账后输出 `RESULT: PASS|FAIL`；支持 `r1` / `r2` / `all`；重命令逐条经 `heavy-run.sh --scope host`（Node 22）；产物只写 `docs/evidence/3626/R*.txt`；provenance 的 dirty 排除 `docs/evidence/3626` 与 `tmp`；不跑全量套件（避免 P20 `E_LOCAL_FULL_SUITE`）。
- `r1`：vitest 运行 `repair-workflow-accept-3626.test.jsx -t AC3626`，采集并核对 `ACCEPT3626_COMPOSITE_VISIBLE=1`、`ACCEPT3626_COMPOSITE_ACCEPT_API=1`、`ACCEPT3626_LEGACY_FALLBACK_VISIBLE=1`、`ACCEPT3626_OTHER_SITE_HIDDEN=1`、`ACCEPT3626_NO_STAFF_ROLE_HIDDEN=1`、`ACCEPT3626_SELF_WORKER_HIDDEN=1`、`ACCEPT3626_LEGACY_GATE_RED=1`、`ACCEPT3626_VITEST_EXIT=0` → `docs/evidence/3626/R1-accept-gate-render.txt`。
- `r2`：ESLint `--no-ignore` 跑 `src/pages/RepairWorkflow.jsx` 与测试文件（`no-undef` 计数为 0）→ 定向 vitest 回归（新测试文件 + `scripts/page-smoke/h5-scroll-tech-3374.test.jsx`）→ fresh `npm run build:h5` → fresh `npm run build:weapp` → `dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 标签探针；采集 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_VITEST_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` → `docs/evidence/3626/R2-regression-build.txt`。
- `docs/evidence/3626/plan.md`、`docs/evidence/3626/evidence.json`、`docs/evidence/3626/pre-ready-3626.json` 在 fix commit 后由 `/work` 生成并持久化。

## 被翻转的既有断言

- **既有自动化断言**：无翻转；当前无针对 `RepairWorkflow` 验收门控的 page-smoke 断言（F7），新增测试不修改既有测试文件。`h5-scroll-tech-3374.test.jsx` 作为回归套件保持不变。
- **既有文档契约**：不翻转。`docs/spec/ui/ui.md` §2.9.0 R1 / §2.9.2 已定义「本网点 `site_admin/site_member` 且非本单维修人」，`docs/cases/lease-repair.md` R1 已写「含兼职（site_member + repair_technician）」；本计划把前端实现对齐既有目标语义，无需 Core Update。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 复合角色员工（主角色 `repair_technician`、`roles` 含 `site_member`）在已修复乐器上看不到「验收通过 / 验收不通过」 | 复合角色成员打开 `/repair?instrument_id=`，乐器 `repair_completed` 且当前用户非维修人 | `isSiteStaffHere` 只读 `s.role`，忽略 #2034 `s.roles` 有效角色集合 | 现无 `RepairWorkflow` 验收门控 page-smoke 用例；#1882 只有单角色夹具 | `RepairRequestDetail` 站点角色门控（#3613 已修）；其他按 `sites[].role` 判定站点的页面 | `RepairWorkflow.jsx` 新增 `effectiveSiteRoles` 并在 `isSiteStaffHere` 按有效集合判定 | R1 正例复合角色可见「验收通过/不通过」并点击发起 `/api/repair/inst-1/accept` 的 POST；修前主角色 gate 负例 token 为 1 证明可判红 | R1 render+fireEvent 双向断言 + 合同 token；与 #2034/后端 `EffectiveRoles` 同口径 |
| 后端允许但前端隐藏验收，角色集合口径前后端分叉 | 复合角色成员提交验收（后端 `hasSiteRole` 读 `Roles`） | 前端用主角色字符串判定，未复用有效角色集合语义 | 未覆盖「复合角色」正例；仅单角色测试通过掩盖 | 页面上其他 `sites.some(... role ...)` 判定（本单只修本路径，其他另立） | 前端本地 helper 与后端 `EffectiveRoles` 同语义（roles 优先、回退 role） | R1 正例+负例证明前端门控与后端 `site_admin/site_member` 判定对齐 | 计划 Decision Lock 锁定只改前端门控不改后端鉴权 |
| 旧响应无 `roles` 字段或 `roles:[]` 时，站点员工被误拒绝（回归风险） | 旧接口/兼容夹具只返回 `sites[].role` | 若直接 `s.roles.includes(...)` 会在 `roles` 缺失时抛错或恒假 | 无 `roles` 缺失/空的渲染用例 | 其他消费 `/site-members/me` 的页面 | helper 对非空数组才优先，空/缺失回退 `[s.role]` | R1 回退正例：`role=site_admin`、`roles=[]` 时按钮可见，token 为 1 | R1 `ACCEPT3626_LEGACY_FALLBACK_VISIBLE` 合同断言 |
| 修复过度放宽，导致非本网点员工或纯维修师看到验收控件 | 员工仅属于 site-2；或用户仅 `repair_technician` 无员工角色 | 误把 `roles` 含任意角色或顶层 `roles` 当成站点员工身份 | 只有正例无负例时无法证明收紧边界 | 其他按站点过滤的页面 / 商户级技师兜底逻辑 | 仍要求 `s.site_id === instrument.current_site_id` 且有效角色精确含 `site_admin` 或 `site_member` | R1 负例：非本网点 `OTHER_SITE_HIDDEN=1`、无员工角色 `NO_STAFF_ROLE_HIDDEN=1` 且页面显示等待验收文案 | R1 双向 DOM 断言 + Decision Lock D2 |
| 修复复合角色时误让维修师本人自验收（兼职身份） | 当前用户 `sub` 等于 `repair_worker_id`，同时 `roles` 含 `site_member` | 若忘记保留 `currentUserId !== workerId` 或拆错条件 | 现有测试未覆盖兼职本人的 self-accept 场景 | `AcceptRepair`/`RejectRepair` 后端 R1 同一自验收禁令 | 保持 `canAccept` 的 `currentUserId !== workerId` 条件不变 | R1 负例：复合角色且 `workerId===sub` 时无按钮，`SELF_WORKER_HIDDEN=1` | R1 负例 + `## Out of Scope` 禁止改后端 |
| 复合角色能进页面但被 `myRoles` 门挡成「无权访问」的误判 | 页面访问门读取 `/site-members/me` 的 `data.roles` 并集 | 误改顶层 `roles` 门控或依赖 `sites[].roles` 覆盖顶层 | 无页面访问门回归用例 | 同文件 `myRoles` gate / `isPureTechnician` | 不改 `myRoles` gate；只改 `isSiteStaffHere` | R1 负例「无员工角色」与正例均能渲染页面本体，证明未误伤页面访问门 | R1 页面文案断言 + 只改 1 处判定 |
| weapp 与 H5 共享 `RepairWorkflow.jsx`，只看 H5 渲染可能漏构建/原生标签问题 | weapp 薄壳渲染同一共享页 | 新增/改动跨端共享 UI 时 weapp 构建产物可能失败或引入原生 HTML 交互标签 | 仅 vitest H5 jsdom 渲染不会验证 weapp 编译与 wxml | 其他共享页跨端改动 | 修改共享 JSX（仅 JS 条件，无新增控件/标签），R2 跑双端构建 + wxml 探针 | R2 `build:h5` / `build:weapp` exit 0 且 `WEAPP_RAW_HTML_COUNT=0` | R2 合同行 + AGENTS 前端流程可达性/weapp 探针规则 |
| 改动未检查变更文件 ESLint 导致 `no-undef` 或语法回归 | 修改 `RepairWorkflow.jsx` 新增 helper/测试文件 | 仅运行 vitest 编译缓存可能掩盖 ESLint 错误 | 无 lint 门禁时容易遗漏 | 所有前端变更文件 | R2 ESLint 覆盖变更源文件与测试文件，并跑相关回归 vitest | R2 `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_VITEST_EXIT=0` | R2 证据合同行 + pre-ready gate |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 验收面板门控按 `s.roles` 有效角色集合（空/缺失回退 `[s.role]`）判定：复合角色 `role=repair_technician` + `roles=['site_member','repair_technician']` 在 `repair_completed` 乐器可见「验收通过/验收不通过」且点击调用 `/api/repair/inst-1/accept` 的 POST；保留 `roles` 缺失回退；非本网点、无员工角色、被指派维修师本人不可验收；修前 gate 负例可证伪 | `frontend-mobile/src/pages/RepairWorkflow.jsx`、`frontend-mobile/scripts/page-smoke/repair-workflow-accept-3626.test.jsx` | `bash scripts/verify-3626.sh r1`（vitest jsdom `render(` + `fireEvent` + `screen`，路由 `/repair?instrument_id=inst-1`；`@testing-library/react`） | H5 env；fetch 桩 `/site-members/me`、`/instruments/inst-1`、`/repair/inst-1/records`；5 组站点/角色 fixture；`repair_completed` 乐器 | mobile H5（共享 JSX 的 jsdom 渲染验证，覆盖 weapp 同一业务逻辑） | 复合角色按钮可见且点击发出 accept POST；`roles=[]` 回退正例按钮可见；非本网点/无员工角色/维修师本人用例显示「乐器已修复，等待网点员工验收」且 `queryByText('验收通过')` 为 null；修前主角色 gate 对复合 fixture 返回 false | `bash scripts/verify-3626.sh r1` → `docs/evidence/3626/R1-accept-gate-render.txt` |
| R2 变更源文件与测试 ESLint（`no-undef=0`）+ 定向 vitest 回归（新测试 + `h5-scroll-tech-3374.test.jsx`）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 | `scripts/verify-3626.sh`、`frontend-mobile/src/pages/RepairWorkflow.jsx`、`frontend-mobile/scripts/page-smoke/repair-workflow-accept-3626.test.jsx` | `bash scripts/verify-3626.sh r2`（Node 22；重命令经 `heavy-run.sh --scope host`） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5 + weapp 构建与移动端定向回归渲染 | ESLint exit 0 且 `MOBILE_ESLINT_UNDEF=0`；定向 vitest exit 0；`build:h5` / `build:weapp` exit 0；`dist-weapp` wxml（排除 `base.wxml`）原生 HTML 标签命中 0 | `bash scripts/verify-3626.sh r2` → `docs/evidence/3626/R2-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` 渲染 `RepairWorkflow` 正例/负例/回退与可证伪负例 |
| R2 | render+command | 定向 vitest 渲染回归 + ESLint + H5/weapp fresh 构建 + wxml 原生 HTML 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | H5 env；token `sub=staff-1`；`/site-members/me` → `{roles:['site_member','repair_technician'], sites:[{site_id:'site-1', role:'repair_technician', roles:['site_member','repair_technician']}]}`；乐器 `inst-1` `current_site_id=site-1` `repair_status=repair_completed` `repair_worker_id=tech-1`；records 空；accept mock 20000；回退 fixture `role=site_admin, roles=[]`；负例 fixture 非本网点 site-2 / 纯技师 / 本人 `sub=tech-1` | `bash scripts/verify-3626.sh r1`（vitest `repair-workflow-accept-3626.test.jsx -t AC3626`） | `docs/evidence/3626/R1-accept-gate-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`ACCEPT3626_COMPOSITE_VISIBLE=1` `ACCEPT3626_COMPOSITE_ACCEPT_API=1` `ACCEPT3626_LEGACY_FALLBACK_VISIBLE=1` `ACCEPT3626_OTHER_SITE_HIDDEN=1` `ACCEPT3626_NO_STAFF_ROLE_HIDDEN=1` `ACCEPT3626_SELF_WORKER_HIDDEN=1` `ACCEPT3626_LEGACY_GATE_RED=1` `ACCEPT3626_VITEST_EXIT=0` | 复合角色看不到「验收通过」→ `ACCEPT3626_COMPOSITE_VISIBLE` 归零；点击后无 accept POST → `ACCEPT3626_COMPOSITE_ACCEPT_API` 归零；`roles=[]` 回退不可见 → `ACCEPT3626_LEGACY_FALLBACK_VISIBLE` 归零；任一负例出现验收控件 → 对应 `*_HIDDEN` 归零；修前主角色 gate 未判假 → `ACCEPT3626_LEGACY_GATE_RED` 归零；vitest 失败 `ACCEPT3626_VITEST_EXIT!=0` 即 FAIL |
| R2 | fix commit 后干净工作树、Node 22、frontend-mobile 依赖；`RepairWorkflow.jsx` + 新测试文件；定向 vitest 回归（新测试 + `h5-scroll-tech-3374.test.jsx`）；fresh `dist-h5`/`dist-weapp` 与 wxml 探针 | `bash scripts/verify-3626.sh r2`（ESLint + 定向 vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3626/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | ESLint 失败或 `no-undef>0` → 对应 `MOBILE_ESLINT_*` 非期望值；回归/新测试失败 → `MOBILE_REGRESSION_VITEST_EXIT!=0`；H5/weapp 构建失败 → 对应 `*_BUILD_EXIT!=0`；wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT` 非 0；跑全量套件命中 P20 `E_LOCAL_FULL_SUITE` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3626`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值。
- ID set：R1 `{ACCEPT3626_COMPOSITE_VISIBLE, ACCEPT3626_COMPOSITE_ACCEPT_API, ACCEPT3626_LEGACY_FALLBACK_VISIBLE, ACCEPT3626_OTHER_SITE_HIDDEN, ACCEPT3626_NO_STAFF_ROLE_HIDDEN, ACCEPT3626_SELF_WORKER_HIDDEN, ACCEPT3626_LEGACY_GATE_RED, ACCEPT3626_VITEST_EXIT}`；R2 `{MOBILE_ESLINT_EXIT, MOBILE_ESLINT_UNDEF, MOBILE_REGRESSION_VITEST_EXIT, MOBILE_H5_BUILD_EXIT, MOBILE_WEAPP_BUILD_EXIT, WEAPP_RAW_HTML_COUNT}`。
- language：用户文案逐字断言「验收通过」「验收不通过」「乐器已修复，等待验收」「乐器已修复，等待网点员工验收」「无权访问：维修工作台仅对网点员工与维修师开放」。
- derived values：布尔标志为 1 或 0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 先等待页面加载（等待验收文案或按钮）再断言按钮/文案；正例在点击「验收通过」前先断言两侧按钮可见；负例先断言页面本体文案「乐器已修复，等待网点员工验收」再断言 `queryByText('验收通过')` 为 null。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3626` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3626.sh r1` | `docs/evidence/3626/R1-accept-gate-render.txt` | `ACCEPT3626_COMPOSITE_VISIBLE=1` `ACCEPT3626_COMPOSITE_ACCEPT_API=1` `ACCEPT3626_LEGACY_FALLBACK_VISIBLE=1` `ACCEPT3626_OTHER_SITE_HIDDEN=1` `ACCEPT3626_NO_STAFF_ROLE_HIDDEN=1` `ACCEPT3626_SELF_WORKER_HIDDEN=1` `ACCEPT3626_LEGACY_GATE_RED=1` `ACCEPT3626_VITEST_EXIT=0` | 同左 | 复合角色无验收控件或点击不发 accept POST；fallback 不可见；非本网点/无员工角色/维修师本人任一出现验收控件；修前主角色 gate 对复合 fixture 未判假；vitest 非 0，均归零或非 0 即 FAIL | dev |
| R2 | `bash scripts/verify-3626.sh r2` | `docs/evidence/3626/R2-regression-build.txt` | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_VITEST_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | ESLint 失败或 `no-undef>0`；定向 vitest 回归失败；H5/weapp 构建失败；wxml 命中原生 HTML 标签，任一偏离期望值即 FAIL；全量套件触发 P20 `E_LOCAL_FULL_SUITE` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3626/R1-accept-gate-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3626/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 验收门控实现 = `frontend-mobile/src/pages/RepairWorkflow.jsx:156-159`（`isSiteStaffHere` / `canAccept`）；② 角色数据契约 = `GET /api/site-members/me`（`backend/handlers/role.go:16-85`，`sites[].role` + `sites[].roles` 有效角色集合）；③ 后端鉴权权威 = `backend/handlers/repair.go` `AcceptRepair` / `RejectRepair` / `hasSiteRole`（已按 `Roles` 优先判定，本单不改）；④ 目标 UI 口径 = `docs/spec/ui/ui.md` §2.9.0 R1 / §2.9.2 与 `docs/cases/lease-repair.md` R1；⑤ 回归契约 = `frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx`（既有技师端渲染回归，不修改）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'isSiteStaffHere\|effectiveSiteRoles' origin/develop -- frontend-mobile/src/pages/RepairWorkflow.jsx frontend-mobile/src/pages/RepairRequestDetail.jsx frontend-mobile/src/utils/role.js`；确认 F1/F4/F5 与上述一致（#3613 的 `effectiveSiteRoles` 不在 develop，不依赖其文件；若 start 时 `RepairWorkflow.jsx` 已被他人改动同一门控，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖）。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/instruments/:id` | `backend/main.go:371`；`RepairWorkflow.jsx` 既有调用 | 读取乐器（只读，不改） |
| `GET /api/repair/:id/records` | `backend/main.go:625`；`RepairWorkflow.jsx` 既有调用 | 读取维修记录（只读，不改） |
| `GET /api/site-members/me` | `backend/main.go:870`；`RepairWorkflow.jsx` 既有调用 | 读取站点角色（只读，不改） |
| `POST /api/repair/:id/accept` | `backend/main.go:622`；`RepairWorkflow.jsx` 既有调用 | 验收通过（测试断言既有调用，不改） |
| `POST /api/repair/:id/reject` | `backend/main.go:623`；`RepairWorkflow.jsx` 既有调用 | 验收不通过（只读引用，不改） |

  `bash scripts/api-endpoint-check.sh --extract | grep -E '^(GET|POST) /api/(instruments/:id|repair/:id/(records|accept|reject)|site-members/me)$'` 输出上述 5 条完整路径，均存在于 `backend/main.go`。
- **工具预检**：页面 smoke 使用 vitest + jsdom + `@tarojs/components` → `src/taro-shim.js` + `@tarojs/taro` → `scripts/page-smoke/taro-stub.js`，**盲区**：不执行真实微信原生渲染/真机，也不做后端集成；由 R1 DOM 正负例断言（共享 JSX 逻辑）+ R2 fresh `build:h5`/`build:weapp` 与 wxml 原生 HTML 探针补充；真机/预生产复测不在本单范围。`select-checks.sh` 输出见头部；未选模块按内联最小步骤处理，记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。analyze 阶段只读，未运行任何重命令。
- **数据初始化/执行顺序**：修改 `RepairWorkflow.jsx` 的 `effectiveSiteRoles` + `isSiteStaffHere` → 新增 `repair-workflow-accept-3626.test.jsx` → 新增 `scripts/verify-3626.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3626.sh all` 生成 R1/R2 产物 → 生成 `docs/evidence/3626/evidence.json` 与 `docs/evidence/3626/pre-ready-3626.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 唯一判定：`isSiteStaffHere` 用站点成员有效角色集合（`s.roles` 非空数组优先，否则回退 `[s.role]`，trim+lowercase）包含 `site_admin` 或 `site_member`，且 `s.site_id === instrument.current_site_id`；`canAccept` 仍要求 `status === 'repair_completed'` 且 `currentUserId !== workerId` | Architect（#2034 / #1882 R1 / docs/spec/ui/ui.md §2.9.0 R1） | 已锁定：R1 正例复合角色可见 + 负例非本网点/无员工角色/本人隐藏；不引入商户级技师兜底 | 无 |
| D2 只改 `RepairWorkflow.jsx` 前端门控；不改后端 `AcceptRepair` / `RejectRepair` / `hasSiteRole` / API / 模型 / migration；不改 `RepairRequestDetail.jsx` / `utils/role.js`（#3613 分支未合入，避免交叉） | Architect（Issue `evidence_requirements` 不改变既有 `canAccept` 语义；#3626 scope） | 已锁定：`## Out of Scope` 显式排除后端/文档/其他页面；本地 helper 与 #3613 同语义但不改其文件 | 若开工发现后端行为与目标不一致 → 走 `root_cause: plan_gap` 回 Architect，不擅自改后端 |
| D3 测试必须双向（正例+负例+回退+可证伪修前 gate 负例），使用真实 `render(` + `fireEvent` + `screen`，禁止仅用字符串扫描/构建成功代替 UI 验证 | Architect（verification-matrix §2.1 UI 行） | 已锁定：R1 含 `render(`/`fireEvent` 证据与 7 个功能 token；R2 仅补充 lint/构建/探针，不冒充 UI 渲染 | 无 |
| D4 不修改 `docs/spec/ui/ui.md` / `docs/cases/lease-repair.md` / `docs/spec/api/api.md`：现有核心文档已写本网点 `site_admin/site_member` 且非本单维修人，属一致扩展而非冲突 | Architect | 已锁定：无 `## Core Update`，Files 不含文档；若评审认为需补「有效角色集合」文字说明，按 `accepted + needs-owner`/Follow-up 另议，不阻塞本单 | 无 |
| D5 不翻转既有断言：新增测试文件不修改既有测试；R2 运行 `h5-scroll-tech-3374.test.jsx` 作为回归；不跑全量 `npm run smoke` / `go test ./...` / 全量 pre-ready（P20 `E_LOCAL_FULL_SUITE` 风险） | Architect | 已锁定：R2 只跑定向回归 + ESLint + 双端构建 + wxml 探针；全量回归由批次 gate 承担 | 若既有回归失败 → 核对是否本单引入，不修改既有断言 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` / `frontend` 为流程/规模/泛化标签，非任务特征；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤（`SKIP:CHECK_NOT_SELECTED`）；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check` | Architect | 已登记；无未知业务标签 | 无 |
| D7 证据 runner 按 #3046 契约：`scripts/verify-3626.sh` `source scripts/verify-lib.sh`，产物写 `docs/evidence/3626/R*.txt`（非 tmp），首行 provenance 末行 `RESULT: PASS`，重命令经 `heavy-run.sh --scope host`；`docs/evidence/3626/plan.md` 由 `/work` 写入并与本评论一致 | Architect | 已锁定：Evidence Contract / Artifact Provenance / Files 均按此声明 | 对账失败按 `verify_lib_finish` 返回 FAIL，不放行 |

## Out of Scope

- 不改后端任何代码（`backend/` 无 diff）：不改 `AcceptRepair` / `RejectRepair` / `hasSiteRole` / `merchantTechnicianCoversSite`，不改 `GetMyRoles`，不改 API 契约、模型、数据库/migration。
- 不改 `frontend-mobile/src/pages/RepairRequestDetail.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/utils/role.js`（#3613 的 `effectiveSiteRoles` / `isMerchantLevelTechnician` 在未合入分支，本单不合并、不移植其其他改动）。
- 不改 `RepairWorkflow.jsx` 验收面板之外的按钮/文案/接口调用（`repair_pending` 开始维修、`repair_in_progress` 添加记录/拍照/完成/接手、驳回 `REJECT` 弹窗文案），不新增商户级技师验收兜底；其他页面（`MyRepairs` 待验收列表 `acceptanceRepairs` 等）的站点角色门控不在本单范围。
- 不改核心文档（`docs/spec/ui/ui.md` / `docs/cases/lease-repair.md` / `docs/spec/api/api.md`），不引入 H5↔weapp 新平台差异（共享 JSX 逻辑，不修改 `docs/cases/h5-weapp-differences.md`）；不改 PC 端。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate；全量回归由批次 gate 承担；analyze 阶段不运行任何重命令。
- 不含预生产部署/真机复测/小程序上传发布（部署侧验收由后续流程执行）。

### Workload

- Size: S
- Basis: 1 个前端源文件（`RepairWorkflow.jsx` 单点门控 + helper）+ 1 个新 page-smoke 渲染测试 + 1 个新证据 runner + 2 条证据合同行；无后端/迁移/文档/构建配置改动
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairWorkflow.jsx`
- `frontend-mobile/scripts/page-smoke/repair-workflow-accept-3626.test.jsx`
- `scripts/verify-3626.sh`

证据产物：

- `docs/evidence/3626/plan.md`
- `docs/evidence/3626/R1-accept-gate-render.txt`
- `docs/evidence/3626/R2-regression-build.txt`
- `docs/evidence/3626/evidence.json`
- `docs/evidence/3626/pre-ready-3626.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

