## Accepted Plan (Rev 1)

Issue: #3791 — [Bug][H5] 员工登录点个人中心错误显示会员等级“演奏家会员”
Checks-Index: v1
Tags: bug, status:todo

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo" --files "frontend-mobile/src/pages/Profile.jsx,frontend-mobile/scripts/page-smoke/profile-membership-gate-3791.test.jsx,scripts/verify-3791.sh,docs/spec/ui/ui.md,docs/cases/h5-weapp-differences.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `api-path-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`：流程标签不是 checks 模块，登记于 Decision Lock D6，不静默忽略。
> * `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：未选模块不打开，按内联最小步骤执行（`frontend-ui-interaction-check` / `render-smoke-check` 由 R1 的真实 `render(` + `screen` + `@testing-library/react` 承担；`api-path-check` / `contract-check` / `external-api-check` 本单不新增或修改任何 API 端点/请求/响应/后端文件；`i18n-scan` 不新增用户文案，仅复用既有会员等级名称；`ux-walkthrough` 的入口/角色/显示矩阵见 §0 与 R1）记录 `SKIP:CHECK_NOT_SELECTED`。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `vitest` / `node` / `npm run build` / `eslint` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性**：`docs/spec/ui/ui.md` §2.5a 未定义会员等级行；§3.23 仅通用描述「展示当前用户会员级别名称」，与本单「员工登录点隐藏会员等级行」无硬冲突（既有 weapp #2117 行为亦已存在）；本单在修复同时同步补充 §2.5a/§3.23 的顾客/员工可见性口径，并登记 `docs/cases/h5-weapp-differences.md` §2.1 防回归（不涉及需求变更，Issue 正文无需 Core Update 章节；详见 D4）。

## 0. 现状核对（只读，baseline `origin/develop` @ `75a0761a5`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | H5 个人中心头部会员等级行直接以 `user?.membership_level_id && (` 渲染，缺少员工门控；`isStaff` 由 `isStaffRole(token)` 得出（`oid`/`tid` 非空或非 `USER`/`GUEST` 角色即为员工）。员工登录点 token 携带 `oid`/`tid` 且 `role=STAFF`，同时 `/users/me` 返回个人 `membership_level_id`/`membership_level_name` → 头部同时出现「卡丹萨 · 卡丹萨西铁营 · 管理员」与「演奏家会员」 | `frontend-mobile/src/pages/Profile.jsx:242-245,343-350`；`frontend-mobile/src/utils/role.js:10-17` | 直接缺陷：员工上下文泄漏顾客个人会员等级 |
| F2 | weapp 个人中心已有 `#2117` 门控：`{!isStaff && user?.membership_level_id && (...)}`；weapp `isStaff = !!claims.role && claims.role !== 'USER'`，对员工 token（`role=STAFF`）与 H5 `isStaffRole` 同为真 | `frontend-mobile/src/pages-weapp/Profile.jsx:221,435-441` | 目标口径：H5 补齐同一门控，两端一致 |
| F3 | H5 其他顾客专属会员标识已仅顾客显示：会员中心入口 `{!isStaff && (...)}`、申请发票 `{!isStaff && (...)}`、头部手机号 `{!isStaff && (...)}`；与 weapp 对应门控一致。全仓 H5 `membership_level_id` 仅 `Profile.jsx` 与共享页 `MembershipCenter.jsx` 引用（会员中心入口两端都仅顾客显示，共享页本身无角色门控，属既有两端一致行为） | `frontend-mobile/src/pages/Profile.jsx:337-340,487-496,517-524`；`frontend-mobile/src/pages-weapp/Profile.jsx:441-444,604-610`；`frontend-mobile/src/pages/MembershipCenter.jsx:146-167` | 「同步检查其他会员标识」结论：入口一致；本单只需修头部会员等级行 |
| F4 | 文档现状：`docs/spec/ui/ui.md` §2.5a 只定义身份徽标、未写会员等级行可见性；§3.23 泛述移动端 Profile 展示会员级别；`docs/cases/h5-weapp-differences.md` 无会员等级行/会员中心入口条目（H5 员工泄漏与 weapp 不一致属于真分歧，按强制同步要求需登记收敛/防回归） | `docs/spec/ui/ui.md:765-778,3736-3745`；`docs/cases/h5-weapp-differences.md:60-80` | 修复需同步文档口径并登记两端一致行为 |
| F5 | 前端测试基线：`vitest` jsdom + `@testing-library/react` 已可真实渲染 H5 与 weapp Profile（含 fetch 桩与 `MemoryRouter`）；既有 `profile-identity-badge-2502.test.jsx`、`profile-repair-group-3679.test.jsx`、`profile-nav-layout-3764.test.jsx` 可作渲染模式与回归 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/profile-identity-badge-2502.test.jsx` | 新增回归测试可确定性捕获员工泄漏与顾客显示 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| H5 员工/商户/网点登录点个人中心不显示会员等级行（与小程序一致） | `frontend-mobile/src/pages/Profile.jsx` 头部会员等级行条件改为 `{!isStaff && user?.membership_level_id && (`；不改文案/样式/数据源；`/users/me` 合约不变 |
| H5 顾客登录点仍正常显示会员等级 | 同一条件保留顾客分支：`isStaffRole` 为假且 `membership_level_id` 非空 → 继续渲染 `membership_level_name \|\| Level <id>`；R1 用顾客 fixture 断言可见 |
| 同步检查其他会员标识（会员中心入口等）是否一致 | 已核对 F3：H5 会员中心入口/申请发票/手机号已 `!isStaff`，与 weapp 一致；R1 同时断言员工隐藏、顾客显示「会员中心」，防回归；不改 `MembershipCenter.jsx` 与 weapp |
| weapp 员工/顾客对照不回归 | 不修改 `frontend-mobile/src/pages-weapp/Profile.jsx`；R1 渲染 `WeappProfile` 双角色对照（员工隐藏、顾客显示），R2 重新构建 weapp 并跑 wxml 探针 |
| 验收建议：H5 员工不出现「演奏家会员」、顾客仍显示 | R1 真实 jsdom `render(` 断言：员工 body 不含「演奏家会员」「Level 3」「会员中心」；顾客含「演奏家会员」「会员中心」；负例守卫（源码未门控表达式）可证伪 |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/pages/Profile.jsx`（唯一产品代码修改）

- 将头部会员等级行（现 `:346` 附近）：
  ```jsx
  {!isStaff && user?.membership_level_id && (
    <Text className="text-xs text-amber-700 mt-0.5">
      {user.membership_level_name || `Level ${user.membership_level_id}`}
    </Text>
  )}
  ```
- 仅补 `!isStaff`；保留 `isStaff = isStaffRole(token)`、`showStaffBadge`（#2502 D6）、头部身份徽标、手机号、会员中心入口、申请发票等其他门控不变；不改变 `isStaffRole` 判定或任何 API 调用。
- 不修改 `frontend-mobile/src/pages-weapp/Profile.jsx`、`MembershipCenter.jsx`、后端/数据库/路由。

### 1.2 回归测试 `frontend-mobile/scripts/page-smoke/profile-membership-gate-3791.test.jsx`（新增）

- vitest jsdom + `@testing-library/react` + `MemoryRouter`，参考 `profile-identity-badge-2502.test.jsx` 的 fetch 桩；测试名含 `#3791` 以便 `-t` 过滤。
- Fixtures：
  - 员工 token：`role: 'STAFF'`, `oid: 'org-3791'`, `tid: 'tenant-3791'`；`/users/me` 返回 `{ id, name: '员工甲', membership_level_id: 3, membership_level_name: '演奏家会员', tenant_name: '卡丹萨', site_name: '卡丹萨西铁营' }`；`/site-members/me` 返回 `{ roles: ['site_admin'], sites: [] }`。
  - 顾客 token：`role: 'USER'`（无 `oid`/`tid`）；`/users/me` 返回 `{ id, name: '顾客乙', membership_level_id: 3, membership_level_name: '演奏家会员' }`；`/site-members/me` 返回 `{ roles: [], sites: [] }`。
  - 其余端点（`/notifications/unread-count`、`/user/orders/counts`、`/user/invitations/pending`、`/repair-services`、`/user/pending-orders` 等）返回空/零值桩，避免未解请求。
- 用例与 token（`process.stdout.write('KEY=value')`）：
  1. H5 员工：`renderH5()` 等待 `员工甲` 渲染完成后，断言 `document.body.textContent` **不含**「演奏家会员」「Level 3」「会员中心」；输出 `R1_H5_STAFF_MEMBERSHIP_HIDDEN=1`、`R1_H5_STAFF_MEMBER_CENTER_HIDDEN=1`。
  2. H5 顾客：`renderH5()` 等待 `顾客乙` 完成后，断言 body **含**「演奏家会员」「会员中心」；输出 `R1_H5_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R1_H5_CUSTOMER_MEMBER_CENTER_SHOWN=1`。
  3. weapp 员工：`render(<WeappProfile />)` 等待 `员工甲` 后，断言 body 不含「演奏家会员」「会员中心」；输出 `R1_WEAPP_STAFF_MEMBERSHIP_HIDDEN=1`。
  4. weapp 顾客：等待 `顾客乙` 后，断言 body 含「演奏家会员」「会员中心」；输出 `R1_WEAPP_CUSTOMER_MEMBERSHIP_SHOWN=1`。
  5. 源码门控负例守卫：读取 `frontend-mobile/src/pages/Profile.jsx`，断言存在 `!isStaff && user?.membership_level_id &&` 门控，且不存在未门控形态 `{user?.membership_level_id && (`；用合成旧表达式字符串验证守卫会拒绝（可证伪）；输出 `R1_SOURCE_GATE_PRESENT=1`、`R1_NEGATIVE_UNGATED_GUARD_REJECTS=1`。
- 所有断言使用 `render(` + `screen`/DOM，不以构建/静态 grep 替代 UI 行为；任何用例失败使 vitest 非 0，由 runner 输出 `R1_VITEST_EXIT`。

### 1.3 文档同步（非需求冲突）

- `docs/spec/ui/ui.md` §2.5a 增加「会员等级行可见性（#2117 / #3791）」：仅顾客上下文（`!isStaff`）且 `/users/me.membership_level_id` 非空时在头部显示 `membership_level_name || Level <id>`；员工/商户/网点登录点不显示；与 weapp 一致；会员中心入口同样仅顾客显示。
- `docs/spec/ui/ui.md` §3.23 增加一句：移动端「我的」（`Profile.jsx` / `pages-weapp/Profile.jsx`）仅顾客上下文展示会员等级行；PC `UserProfile.jsx` 保持既有展示。
- `docs/cases/h5-weapp-differences.md` §2.1「已核对一致的行为」新增一行：个人中心会员等级行与会员中心入口（#3791）——两端员工登录点隐藏、顾客显示（收敛 H5 泄漏，登记防回归）。

### 1.4 证据 runner `scripts/verify-3791.sh`（新增）

- 结构沿用 `scripts/verify-3764.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3791`、末行 `verify_lib_finish 3791`；支持 `r1|r2|r3|all`；`verify_lib_dirty` 排除 `docs/evidence/3791` 与 `tmp`；重命令（vitest/eslint/build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测/前端依赖缺失 exit 2（不降级 PASS）。
- `r1` → `docs/evidence/3791/R1-membership-gate-render.txt`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/profile-membership-gate-3791.test.jsx -t "#3791"`，采集 8 个 R1 token 与退出码 `R1_VITEST_EXIT=0`。
- `r2` → `docs/evidence/3791/R2-regression-build.txt`：Node 22 ESLint `src/pages/Profile.jsx`（统计 `no-undef=0`，输出 `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`）+ 5 文件定向 page-smoke 回归（`profile-membership-gate-3791.test.jsx`、`profile-identity-badge-2502.test.jsx`、`profile-repair-group-3679.test.jsx`、`profile-nav-layout-3764.test.jsx`、`cart-profile-scroll-3373.test.jsx`，输出 `R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`；不跑全量 `npm run smoke`，避免与既有基线失败 #3772 混杂）+ 清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5`/`npm run build:weapp`（`R2_H5_BUILD_EXIT=0`、`R2_WEAPP_BUILD_EXIT=0`）+ weapp wxml 原生 HTML 探针文件数 0（`R2_WEAPP_RAW_HTML=0`）。
- `r3` → `docs/evidence/3791/R3-doc-sync.txt`：只读 grep/静态断言 `docs/spec/ui/ui.md` 含员工隐藏/顾客显示/两端一致条款（`R3_UI_SPEC_STAFF_MEMBERSHIP_HIDDEN=1`、`R3_UI_SPEC_CUSTOMER_MEMBERSHIP_SHOWN=1`）、`docs/cases/h5-weapp-differences.md` §2.1 含 #3791 一致行为行（`R3_H5_WEAPP_DIFF_CONVERGED=1`）、文档审计退出码 `R3_DOC_AUDIT_EXIT=0`；缺任一条款 token 为 0 且行失败。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3791.sh all` 生成 R1–R3 产物，再生成 `docs/evidence/3791/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`api-path-check.md`）与 `docs/evidence/3791/pre-ready-3791.json`。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5 员工个人中心头部出现「演奏家会员」 | 员工登录点（如卡丹萨西铁营）打开 H5 `/profile`，`/users/me` 返回个人会员字段 | H5 `Profile.jsx` 会员等级行缺少 `!isStaff` 门控，直接由 `user?.membership_level_id` 渲染 | 既有 Profile 渲染测试未加载 `membership_level_id`/`membership_level_name`，员工隐藏行为无断言 | H5 Profile 会员中心入口/申请发票/手机号（已门控）；weapp `Profile.jsx:436`（已门控） | H5 页面渲染条件增加 `!isStaff` | R1 员工 fixture 修复前 body 出现「演奏家会员」→ FAIL，修复后消失 → PASS | R1 双端双角色 render + 源码门控负例守卫 |
| H5 与 weapp 员工态表现不一致 | 同一员工 token 分别在 H5 与 weapp 登录 | weapp #2117 只改了 `pages-weapp/Profile.jsx`，H5 独立文件漏改 | 两端无对照回归用例（#2117 无 H5 断言） | 双实现页面（Home/Profile/Checkout 等）单侧修改遗漏 | 补齐 H5 门控，统一两端可见性 | R1 同时渲染 H5/weapp 员工/顾客四组 fixture 对照 | R1 四象限断言 + `h5-weapp-differences` §2.1 登记 |
| 顾客会员等级被误隐藏（修复过度） | 顾客登录点（role=USER，无组织）打开 `/profile` | 若错误地按 `showStaffBadge` 或恒隐藏条件修复会误伤顾客 | 无顾客会员等级可见性断言 | 会员中心入口、申请发票等顾客入口 | 仅以 `!isStaff` 门控，保留顾客分支 | R1 顾客 fixture 修复后仍含「演奏家会员」与「会员中心」→ PASS | R1 顾客正向断言 + R2 定向回归 |
| 员工切换登录点后会员行重新泄漏 | 同一账号多登录点在 H5 切换员工上下文后重载 Profile | 会员行条件不随 `isStaff` 重新计算（若使用挂载期常量或旧缓存） | 登录点切换后会员行的回归未覆盖 | H5 Profile 其他 `isStaff` 门控区域（金刚区/入口） | 保持 `isStaff = isStaffRole(token)` 每次渲染从当前 token 计算 | R1 员工 token 断言隐藏；R1 顾客 token 断言显示（同文件顺序渲染清理） | R1 双角色隔离渲染 + 回归测试 |
| 源码回归（未来改动删掉 `!isStaff`） | 后续修改 H5 Profile 头部 | 无静态接线守卫，仅靠人工审计 | 既有测试不检查会员行条件结构 | 其他 `!isStaff` 条件（头部手机号、会员中心、申请发票） | R1 源码门控负例守卫断言 `!isStaff && user?.membership_level_id` 存在且未门控形态不存在 | 守卫对合成未门控表达式返回拒绝（可证伪）→ 修复前/删除门控后 FAIL | R1 守卫 + R2 定向回归 |
| weapp 员工/顾客行为被连带改坏 | 修改共享样式/工具或误改 weapp Profile | weapp 已有正确门控，若错误认为两端共用而改动 weapp | 既有 weapp 测试未覆盖会员行可见性 | weapp `pages-weapp/Profile.jsx` 会员行（#2117） | 不修改 weapp 文件；测试以 weapp 渲染对照验证未变 | R1 weapp 员工隐藏/顾客显示均 PASS；R2 weapp 构建 + wxml 探针通过 | R1 weapp 对照 + R2 回归构建 |
| 其他会员入口（会员中心/申请发票）不一致 | 员工登录点查看抽屉菜单 | 入口已 `!isStaff` 门控，但缺少统一回归断言 | 既有测试未断言员工隐藏会员中心入口 | H5 Profile 抽屉会员中心/申请发票、weapp 对应入口 | 不改入口代码，仅回归断言 | R1 员工断言不含「会员中心」，顾客含「会员中心」→ PASS | R1 入口对照 token |
| 规格/差异文档继续漂移 | 后续维护者不了解员工态会员行规则 | `ui.md` §2.5a 未写会员行可见性，`h5-weapp-differences.md` 未登记此两端一致行为 | 文档无强制同步检查项 | `docs/spec/ui/ui.md` §2.5a/§3.23；`docs/cases/h5-weapp-differences.md` §2.1 | 同步更新两份文档 | R3 修前缺条款 token=0/exit 1；修后 R3_* = 1/exit 0 | R3 文档静态审计 + R1/R2 代码回归 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 员工会员等级行隐藏 + 顾客仍显示 + 会员中心入口一致 + weapp 双角色对照 + 源码门控负例 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-membership-gate-3791.test.jsx`、`scripts/verify-3791.sh` | `bash scripts/verify-3791.sh r1`（vitest jsdom 真实 `render(` + `screen` + `@testing-library/react`，H5 `MemoryRouter /profile` + weapp `WeappProfile`） | H5 员工/顾客 fixture（`/users/me` 均返回 `membership_level_id=3`、「演奏家会员」）；weapp 员工/顾客对照；源码门控负例守卫 | 移动端 H5 + weapp | H5 员工 body 不含「演奏家会员」「Level 3」「会员中心」，顾客含「演奏家会员」「会员中心」；weapp 员工隐藏/顾客显示；源码含 `!isStaff && user?.membership_level_id` 且未门控形态被守卫拒绝；`R1_H5_STAFF_MEMBERSHIP_HIDDEN=1`、`R1_H5_STAFF_MEMBER_CENTER_HIDDEN=1`、`R1_H5_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R1_H5_CUSTOMER_MEMBER_CENTER_SHOWN=1`、`R1_WEAPP_STAFF_MEMBERSHIP_HIDDEN=1`、`R1_WEAPP_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R1_SOURCE_GATE_PRESENT=1`、`R1_NEGATIVE_UNGATED_GUARD_REJECTS=1`、`R1_VITEST_EXIT=0` | `bash scripts/verify-3791.sh r1` → `docs/evidence/3791/R1-membership-gate-render.txt` |
| R2 ESLint + 5 文件定向 page-smoke 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-membership-gate-3791.test.jsx`、`scripts/verify-3791.sh` | `bash scripts/verify-3791.sh r2`（Node 22 ESLint + 5 文件 `vitest run --config vitest.config.js` + 清空 dist 后 `npm run build:h5`/`npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；依赖可用；定向回归含本单测试与既有 Profile 渲染测试 | 移动端 H5 构建 + weapp 构建/探针 + 定向回归 | `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`、`R2_H5_BUILD_EXIT=0`、`R2_WEAPP_BUILD_EXIT=0`、`R2_WEAPP_RAW_HTML=0` | `bash scripts/verify-3791.sh r2` → `docs/evidence/3791/R2-regression-build.txt` |
| R3 核心/差异文档同步静态审计（ui.md §2.5a/§3.23 + h5-weapp-differences §2.1） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`scripts/verify-3791.sh` | `bash scripts/verify-3791.sh r3`（只读 grep/静态文档断言） | 修后工作树 | 文档（静态） | ui.md 含员工隐藏/顾客显示/两端一致及会员中心入口条款；h5-weapp-differences §2.1 含 #3791 一致行为登记；`R3_DOC_AUDIT_EXIT=0`、`R3_UI_SPEC_STAFF_MEMBERSHIP_HIDDEN=1`、`R3_UI_SPEC_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R3_H5_WEAPP_DIFF_CONVERGED=1` | `bash scripts/verify-3791.sh r3` → `docs/evidence/3791/R3-doc-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `screen` + `@testing-library/react`：H5/weapp 员工与顾客四象限、会员中心入口对照、源码门控负例守卫 |
| R2 | static | Node 22 ESLint + 5 文件定向 page-smoke 退出码 + fresh H5/weapp 构建 + wxml 原生 HTML 静态探针（无 UI 新行为声称，UI 行为由 R1 真实 render 承担；UI static exemption 见 D5） |
| R3 | static | 只读文档静态断言（`docs/spec/ui/ui.md` / `docs/cases/h5-weapp-differences.md`，无 UI 声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter /profile`；员工 token（`role:'STAFF'`, `oid:'org-3791'`, `tid:'tenant-3791'`）与 `/users/me` 返回 `membership_level_id:3, membership_level_name:'演奏家会员', tenant_name:'卡丹萨', site_name:'卡丹萨西铁营'`；顾客 token（`role:'USER'`）与同名会员字段；weapp 同两套 fixture；fetch 桩覆盖 `/site-members/me`、`/users/me`、`/notifications/unread-count`、`/user/orders/counts`、`/user/invitations/pending`、`/repair-services`、`/user/pending-orders`；合成未门控源码片段作负例 | `bash scripts/verify-3791.sh r1`（vitest `profile-membership-gate-3791.test.jsx -t "#3791"`） | `docs/evidence/3791/R1-membership-gate-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_STAFF_MEMBERSHIP_HIDDEN=1`、`R1_H5_STAFF_MEMBER_CENTER_HIDDEN=1`、`R1_H5_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R1_H5_CUSTOMER_MEMBER_CENTER_SHOWN=1`、`R1_WEAPP_STAFF_MEMBERSHIP_HIDDEN=1`、`R1_WEAPP_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R1_SOURCE_GATE_PRESENT=1`、`R1_NEGATIVE_UNGATED_GUARD_REJECTS=1`、`R1_VITEST_EXIT=0` | 修复前 H5 员工 body 含「演奏家会员」/「会员中心」或「Level 3」；H5 顾客缺「演奏家会员」或「会员中心」；weapp 员工含会员等级或顾客缺会员等级；源码缺 `!isStaff` 门控或未门控形态被守卫误放行；任一用例失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；变更 1 个产品文件 `src/pages/Profile.jsx`；5 文件定向 page-smoke（本单测试 + `profile-identity-badge-2502.test.jsx` + `profile-repair-group-3679.test.jsx` + `profile-nav-layout-3764.test.jsx` + `cart-profile-scroll-3373.test.jsx`）；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建；wxml 原生 HTML 探针 | `bash scripts/verify-3791.sh r2` | `docs/evidence/3791/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`、`R2_H5_BUILD_EXIT=0`、`R2_WEAPP_BUILD_EXIT=0`、`R2_WEAPP_RAW_HTML=0` | ESLint 非 0 或 `no-undef` > 0；5 文件定向 smoke 任一失败、输出无 passed 或含 failed；H5/weapp 构建失败或复用旧 dist；wxml 命中 `<div\|span\|img\|button\|input\|textarea\|p\|select\|a>` 原生标签（base.wxml 除外）→ 对应 token 非期望值或 exit 非 0 |
| R3 | 修后 `docs/spec/ui/ui.md` §2.5a/§3.23 与 `docs/cases/h5-weapp-differences.md` §2.1 | `bash scripts/verify-3791.sh r3`（只读文档静态审计） | `docs/evidence/3791/R3-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_DOC_AUDIT_EXIT=0`、`R3_UI_SPEC_STAFF_MEMBERSHIP_HIDDEN=1`、`R3_UI_SPEC_CUSTOMER_MEMBERSHIP_SHOWN=1`、`R3_H5_WEAPP_DIFF_CONVERGED=1` | ui.md 缺员工隐藏/顾客显示/两端一致条款 → 对应 token 归零；h5-weapp-differences 缺 #3791 一致行为行 → 一致行为登记 token 归零；审计脚本异常 → `R3_DOC_AUDIT_EXIT` 非 0 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3791`）；`dirty=true` 无效；必须在 fix commit 后干净工作树重跑。
- **对账**：token 唯一源为本计划 `## Evidence Contract`；`verify_lib_finish 3791 --dir docs/evidence/3791` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：真实 `render(` H5 与 weapp 四象限；员工 body 无会员等级/会员中心，顾客有；源码门控守卫命中且负例合成表达式被拒绝；`R1_VITEST_EXIT=0`。
- **R2**：ESLint errorCount=0 且 `no-undef=0`；5 文件定向 smoke exit 0 且输出含 `passed` 不含 `failed`；fresh `build:h5`/`build:weapp` exit 0；wxml 原生 HTML 探针文件数 0。
- **R3**：两份文档包含员工隐藏、顾客显示、两端一致与 #3791 登记条款；审计退出码 0。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → pre-ready P20 判红（本单不动后端）；不得以构建通过/静态 grep 替代 R1 的 render 证据。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3791.sh r1` | `docs/evidence/3791/R1-membership-gate-render.txt` | exit 0；首行 provenance；`R1_H5_STAFF_MEMBERSHIP_HIDDEN=1` `R1_H5_STAFF_MEMBER_CENTER_HIDDEN=1` `R1_H5_CUSTOMER_MEMBERSHIP_SHOWN=1` `R1_H5_CUSTOMER_MEMBER_CENTER_SHOWN=1` `R1_WEAPP_STAFF_MEMBERSHIP_HIDDEN=1` `R1_WEAPP_CUSTOMER_MEMBERSHIP_SHOWN=1` `R1_SOURCE_GATE_PRESENT=1` `R1_NEGATIVE_UNGATED_GUARD_REJECTS=1` `R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 9 个 token 取断言列值 | 修复前/缺门控时 H5 员工 body 出现「演奏家会员」或「会员中心」→ 对应隐藏 token 为 0；顾客被误隐藏 → 显示 token 为 0；weapp 对照回归 → weapp token 为 0；源码缺门控或合成未门控片段未被拒绝 → 守卫 token 为 0；任一用例失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3791.sh r2` | `docs/evidence/3791/R2-regression-build.txt` | exit 0；首行 provenance；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_TARGETED_SMOKE_EXIT=0` `R2_TARGETED_SMOKE_PASSED=1` `R2_H5_BUILD_EXIT=0` `R2_WEAPP_BUILD_EXIT=0` `R2_WEAPP_RAW_HTML=0`；末行 `RESULT: PASS` | 7 个 token 取断言列值 | ESLint 非 0 或 `no-undef` 大于 0；5 文件定向 smoke 失败、无 passed 或含 failed；`build:h5`/`build:weapp` 非 0 或缺产物；wxml 探针命中非 0 原生 HTML 标签 → 对应 token 失配或 exit 非 0 | dev |
| R3 | `bash scripts/verify-3791.sh r3` | `docs/evidence/3791/R3-doc-sync.txt` | exit 0；首行 provenance；`R3_DOC_AUDIT_EXIT=0` `R3_UI_SPEC_STAFF_MEMBERSHIP_HIDDEN=1` `R3_UI_SPEC_CUSTOMER_MEMBERSHIP_SHOWN=1` `R3_H5_WEAPP_DIFF_CONVERGED=1`；末行 `RESULT: PASS` | 4 个 token 取断言列值 | ui.md 缺员工隐藏或顾客显示条款 → 对应 token 归零；h5-weapp-differences 缺 #3791 登记行 → 一致行为登记 token 归零；文档读取/审计异常 → `R3_DOC_AUDIT_EXIT` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3791/R1-membership-gate-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3791/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3791/R3-doc-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：
  1. H5 缺陷现状 = `frontend-mobile/src/pages/Profile.jsx:242-245,337-350,487-524`（`isStaff = isStaffRole(token)`；会员等级行无 `!isStaff`；会员中心/申请发票/手机号已 `!isStaff`）；角色判定 = `frontend-mobile/src/utils/role.js:10-17`；
  2. weapp 目标口径 = `frontend-mobile/src/pages-weapp/Profile.jsx:221,435-444,604-610`（`isStaff = role 非空且非 USER`；会员行/会员中心 `!isStaff`）；
  3. 共享 `MembershipCenter.jsx:146-167` 两端同一实现、无角色门控（入口两端仅顾客显示，不纳入本单修改）；
  4. 文档 = `docs/spec/ui/ui.md:765-778,3736-3745`；`docs/cases/h5-weapp-differences.md` §2 可接受差异表 / §2.1 已核对一致行为表；
  5. 测试模式 = `frontend-mobile/vitest.config.js`（jsdom + `@testing-library/react`）；`frontend-mobile/scripts/page-smoke/profile-identity-badge-2502.test.jsx`（H5+weapp 真实 render 与 fetch 桩）；`scripts/verify-3764.sh`（verify-lib runner 先例）。
- **差异/基线核对（只读，baseline `75a0761a5`）**：`git grep -n "membership_level_id\|membership_level_name" -- frontend-mobile/src` 仅 `pages/Profile.jsx:346-348`、`pages-weapp/Profile.jsx:436-438`、`pages/MembershipCenter.jsx`；H5/weapp 头部会员行门控差异已确认（F1/F2）。
- **损坏输入拒绝规则**：
  1. 若实现仍以 `user?.membership_level_id` 无条件渲染（或无 `!isStaff`）→ R1 员工隐藏断言 FAIL，必须修正实现而非改断言；
  2. 若员工隐藏但顾客也被隐藏，或 weapp 被误改 → R1 顾客/weapp token 失配；
  3. 若文档条款缺失或与代码相反（例如写「员工显示会员等级」）→ R3 token 0/exit 1；
  4. 若 runner 在 Node 22/依赖/Chromium 等基础设施缺失时降级 PASS（exit 0）→ 违反契约，须 exit 2/FAIL。
- **Tool Preflight / 盲区**：
  1. vitest jsdom 不渲染真实微信小程序，但 R1 用既有 `@tarojs/components` shim + `WeappProfile` 真实 React 渲染断言 DOM 文本可见性；weapp 构建/wxml 探针由 R2 覆盖；
  2. 5 文件定向 smoke 避开既有基线失败 #3772（不要求全量 `npm run smoke` exit 0），只跑 Profile 相关回归；
  3. 重命令（vitest/eslint/build）在 `/work` 经 `heavy-run.sh --scope host`；本轮 `/analyze` 未执行；
  4. 证据产物首行 provenance、末行 RESULT 由 `verify_lib_*` 生成；token 唯一源为本计划合同表。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | H5 头部会员等级行唯一门控 = `!isStaff && user?.membership_level_id`（与 weapp #2117 相同语义）；保留 `isStaffRole(token)`/`showStaffBadge`/其它 `!isStaff` 门控与文案/数据源不变；不改 weapp、后端、API、路由 | Architect 已锁定 |
| D2 | 会员中心入口/申请发票/手机号现状已仅顾客显示（F3），本单不改其代码，只在 R1 增加员工隐藏/顾客显示回归断言 | Architect 已锁定 |
| D3 | 新增 `profile-membership-gate-3791.test.jsx` 作为 R1 唯一渲染断言源（H5/weapp 员工/顾客四象限 + 源码门控负例守卫）；R2 只做 lint/定向 smoke/双构建/wxml 探针 | Architect 已锁定 |
| D4 | 文档同步：`docs/spec/ui/ui.md` §2.5a/§3.23 补充会员等级行可见性；`docs/cases/h5-weapp-differences.md` §2.1 登记为两端一致行为（#3791）。与核心文档无需求冲突，不要求 Issue 正文补 Core Update；文档纳入 R3 验收 | Architect 已锁定 |
| D5 | UI static exemption：R2/R3 为静态构建/回归/文档行（`evidence_type: static`），无 UI 新行为声称；UI 行为由 R1 真实 `render(` + `screen`（@testing-library/react）承担；给予 Architect 豁免 | Architect 已锁定 |
| D6 | `WARN:CHECK_UNKNOWN_TAG status:todo` 为流程标签非 checks 模块，登记于此不阻塞；`WARN:CHECK_CAP` 未选模块按头部内联最小步骤执行 | Architect 已锁定 |
| D7 | 工作量 Size: S（1 个产品文件 + 1 个新测试 + 1 个 runner + 2 份文档；无后端/迁移/新依赖/新端点） | Architect 已锁定 |
| D8 | 不跑全量 `npm run smoke`（既有基线失败 #3772 与本单无关）；R2 用 5 文件定向回归覆盖 Profile 相关页面 | Architect 已锁定 |

## Out of Scope

- 不修改 `frontend-mobile/src/pages-weapp/Profile.jsx` 或任何 weapp 产品文件；weapp 既有 #2117 门控保持不变，仅通过 R1 渲染对照与 R2 weapp 构建/探针验证未回归。
- 不修改 `frontend-mobile/src/pages/MembershipCenter.jsx`（两端共享页、无角色门控属既有行为）；不新增会员中心页面的角色拦截。
- 不修改 `frontend-mobile/src/utils/role.js` 的 `isStaffRole` 判定、`utils/identity.js`、任何后端 handler/service/model/数据库迁移/API 端点/请求与响应契约。
- 不修改会员等级文案、样式、数据来源、`/users/me` 契约或 PC 端 `frontend-pc/src/pages/UserProfile.jsx`。
- 不修改其他会员入口（会员中心/申请发票）的实现（已正确门控，只加 R1 回归断言）；不修改既有测试断言或历史证据。
- 不运行全量 `go test ./...` / 全量 `npm run smoke`；不修复既有基线失败 #3772；不部署预生产/生产、不进行真机截图（验收阶段人工真机/浏览器复核由 Owner 按验收建议执行，不作为 `/work` 未完成项）。

### Workload

- Size: S
- Basis: 1 个 H5 产品文件单行门控修改 + 1 个 page-smoke 回归测试（H5/weapp 四象限）+ 1 个 verify runner（3 行合同/R1–R3 产物）+ 2 份文档同步 + evidence/plan 元数据；无后端/API/迁移/新依赖/新路由。
- Confidence: high（缺陷与 weapp 对照行号已只读核对；现有 vitest/jsdom Profile 渲染测试与 verify-lib runner 模式成熟可复用；文档同步范围明确）。

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/scripts/page-smoke/profile-membership-gate-3791.test.jsx`
- `scripts/verify-3791.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/h5-weapp-differences.md`

证据与计划：

- `docs/evidence/3791/plan.md`
- `docs/evidence/3791/R1-membership-gate-render.txt`
- `docs/evidence/3791/R2-regression-build.txt`
- `docs/evidence/3791/R3-doc-sync.txt`
- `docs/evidence/3791/evidence.json`
- `docs/evidence/3791/pre-ready-3791.json`

*Model: DeepSeek V4.1 Flash 1214*

