## Accepted Plan (Rev 1)

Issue: #3804 — [Follow-up of #3790] [Enhancement][H5/weapp] 我的金刚区“服务中”标签与“租赁中”筛选文案统一
Checks-Index: v1
Tags: enhancement, status:todo, ui, frontend, code:js

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,ui,frontend,code:js" --files "frontend-mobile/src/pages/Profile.jsx,frontend-mobile/src/pages-weapp/Profile.jsx,frontend-mobile/scripts/page-smoke/profile-lease-label-3804.test.jsx,frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx,frontend-mobile/src/utils/profileBadge.mjs,frontend-mobile/src/utils/profileBadge.test.mjs,docs/spec/ui/ui.md,docs/cases/h5-weapp-differences.md,scripts/verify-3804.sh,docs/evidence/3804/plan.md,docs/evidence/3804/R1-lease-label-render.txt,docs/evidence/3804/R2-regression-build.txt,docs/evidence/3804/R3-doc-sync.txt,docs/evidence/3804/evidence.json,docs/evidence/3804/pre-ready-3804.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend`（流程/框架标签，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED <module>`；`frontend-ui-interaction-check` / `render-smoke-check` 由 R1 真实 `render(` + `fireEvent` + `screen` + `waitFor` + 角色×状态沙盘承担；`i18n-scan` 仅复用既有中文文案、不新增 locale/导出；`api-path-check` / `contract-check` 无新增/修改接口与结构性契约；`core-doc-check` / `core-update-audit` 已只读核对核心文档并登记 Core Update；其余未选模块按不触发处理。
> * **light 边界**：本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint` / `contract-tokens --lint-plan`），未运行 `node --test` / `vitest` / `npm run build` / `eslint` / `make` / 全量 pre-ready，未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：本单按 Issue `## Core Update` 同步核心文档 `docs/spec/ui/ui.md`（§2.6.4 顾客金刚区入口/双端一致性/访客灰态分支与 §2.20 角标口径 `服务中` → `租赁中`）与 `docs/cases/h5-weapp-differences.md`（§2.1 登记两端一致行为）；先文档后代码，详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `271674e8a`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | H5 顾客金刚区第 4 个入口文案为 `服务中`，点击 `navigate('/my-leases?status=in_lease')`；前 3 项为租赁记录 / 维修记录 / 待支付；角标 `orderCounts.in_lease > 0 && <Badge count={orderCounts.in_lease} />` | `frontend-mobile/src/pages/Profile.jsx:494,515-520` | 入口文案与 `#3790` 统一后的 `/my-leases` 二级筛选 `租赁中` 不一致 |
| F2 | weapp 顾客金刚区第 4 项同样为 `服务中`，点击 `goMyLeasesStatus('in_lease')` → `Taro.navigateTo('/pages-weapp/my-leases/index?status=in_lease')`，角标同 H5；weapp 访客灰态分支（`isGuest`，3 项待付款 / 服务中 / 维修中）也显示 `服务中`（opacity 0.5，无点击） | `frontend-mobile/src/pages-weapp/Profile.jsx:386-389,470-480,561,581-587` | 两端顾客入口与访客灰态分支需统一改名为 `租赁中` |
| F3 | MyLeases 两端已由 `#3790` 共享筛选契约：`leaseFilters.mjs` 的 `in_lease` 子筛文案即 `租赁中`；`?status=in_lease` 初始化 `active` 主 Tab + `in_lease` 子筛（`data-active="1"`） | `frontend-mobile/src/utils/leaseFilters.mjs:15,37-41`；`frontend-mobile/src/components/LeaseFilterBar.jsx`；`frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages-weapp/MyLeases.jsx` | 改名后点击入口即可命中同一 `租赁中` 筛选，无需改跳转/筛选逻辑 |
| F4 | 核心文档 `docs/spec/ui/ui.md` 仍定义 `服务中`：§2.6.4 顾客入口（:795）、双端一致性含 weapp 访客 3 项（:800）、§2.20 个人中心角标口径（:1952） | `docs/spec/ui/ui.md:795,800,1952` | 与 Issue 文案目标冲突，须按 `## Core Update` 同步更新（当前 Issue 正文已含 `## Core Update`） |
| F5 | 既有 H5 Profile 渲染测试断言旧文案 `服务中`：`profile-nav-layout-3764.test.jsx` 的等待文本 / `itemLabels(grid).join('|') === '租赁记录|维修记录|待支付|服务中'` / 六个角色案例 / 顾客角标用例 `getByText('服务中')`、`entryFor('服务中')` | `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:268,270,291,358,364,366` | 文案改名后这些既有断言必须随语义翻转（见「被翻转的既有断言」），否则回归失败；不修改其布局/角标 token 名 |
| F6 | 内部注释/用例描述中的旧词：`profileBadge.mjs` 注释（`待支付/服务中`、金刚区「待支付」+「服务中」）、`profileBadge.test.mjs` 的 `why` 描述、`invite-merge-badge-3087.test.jsx` 注释；均非用户可见文案、不影响既有 token/断言 | `frontend-mobile/src/utils/profileBadge.mjs:4,12`；`frontend-mobile/src/utils/profileBadge.test.mjs:21`；`frontend-mobile/scripts/page-smoke/invite-merge-badge-3087.test.jsx:7,154` | 同步注释/描述避免口径漂移；`invite-merge-badge-3087` 不改断言与 token |
| F7 | 差异登记：`docs/cases/h5-weapp-differences.md` §2.1「已核对一致的行为」已有 #3791/#3790 行，无「我的金刚区租赁入口文案」行 | `docs/cases/h5-weapp-differences.md:84-97` | 按 AGENTS.md 强制同步要求登记两端一致行为（#3804） |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 约束 / 验收建议 | 具体处置步骤 |
|---|---|
| 将「我的」金刚区该入口文案由 `服务中` 改为 `租赁中` | H5 `frontend-mobile/src/pages/Profile.jsx:519` 文本与 `:494` 注释 `服务中` → `租赁中`；weapp `frontend-mobile/src/pages-weapp/Profile.jsx:586`（顾客入口）与 `:476`（访客灰态分支）、`:561` 注释同步 `租赁中`；R1 双端真实 `render(` 断言顾客金刚区文本为 `租赁中` 且不再出现 `服务中` |
| H5 与 weapp 两端同步 | 两个页面文件同批改；weapp 访客灰态分支（`isGuest` 3 项）文案也统一为 `租赁中`（核心文档 :800 同步）；R1 断言 H5 顾客、weapp 顾客、weapp 访客三角色场景均显示 `租赁中` |
| 点击后仍进入 `/my-leases?status=in_lease`，筛选命中「租赁中」不变 | 不改 `navigate`/`goMyLeasesStatus`/`onClick`/`data-scroll` 等入口逻辑与角标条件；R1 点击 H5 顾客 `租赁中` 断言落地 `/my-leases?status=in_lease`，并在该 URL 下真实渲染 `MyLeases` 断言 `租赁中` 子筛 `data-active="1"`；weapp 断言 `Taro.navigateTo` 收到 `/pages-weapp/my-leases/index?status=in_lease` 并在该入口渲染 `WeappMyLeases` 断言 `租赁中` 子筛激活 |
| 仅改文案/相关测试断言，不改变入口功能或角标逻辑 | 不改 Profile 任何布局、图标、跳转、角标计算（`orderCounts`/`profileBadgeTotal`/`Badge` 逻辑保持）；R1 断言 `in_lease` 角标数值仍随 `orderCounts.in_lease` 显示；`profile-nav-layout-3764` 布局 token 名与断言结构保持，仅旧文案字面量翻转 |
| 验收建议：H5/weapp 顾客「我的」金刚区均显示 `租赁中`；点击进入租赁记录后对应 `租赁中` 筛选高亮；相关页面截图/渲染断言同步更新 | R1 新增 `profile-lease-label-3804.test.jsx` 覆盖双端渲染/点击/筛选高亮/角标/访客灰态/源码负例；R2 ESLint + 6 文件定向 page-smoke（含翻转后的 `profile-nav-layout-3764`）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针；R3 文档静态审计；真机/浏览器截图观感归 acceptance 人工确认，不入代码证据替代 render 断言 |

## Core Update

[Core Update Required] —— 本单按 Issue 正文 `## Core Update` 同步核心文档口径，先文档后代码。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | :795 顾客入口 `待支付 → …；服务中 → /my-leases?status=in_lease` 且顺序末项为 `服务中`；:800 双端一致 4 项含 `服务中`，weapp 访客 3 项含 `服务中`；:1952 角标口径含 `（顾客）待支付 + 服务中` | ① :795 顾客入口末项改 `租赁中 → /my-leases?status=in_lease`，顺序更新为 `租赁记录 / 维修记录 / 待支付 / 租赁中`，补注 `#3804` 记录由 `服务中` 改名；② :800 双端一致 4 项与 weapp 访客 3 项（`待付款 / 租赁中 / 维修中`）同步为 `租赁中`，补注 `#3804`；③ :1952 角标口径 `（顾客）待支付 + 服务中` → `（顾客）待支付 + 租赁中` | Owner 验收反馈（#3790）入口文案与 `in_lease` 筛选 `租赁中` 不一致；Issue 正文 `## Core Update` 明确要求同步核心文档口径并通过 `/my-leases?status=in_lease` 保持行为不变 |
| `docs/cases/h5-weapp-differences.md` | §2.1 无「我的金刚区租赁入口文案」行 | §2.1 新增一行：`我的金刚区租赁入口文案（#3804）`：H5 `Profile.jsx` 与 weapp `pages-weapp/Profile.jsx`（含 `isGuest` 灰态 3 项）统一显示 `租赁中`，点击进入 `in_lease` 筛选（`/my-leases?status=in_lease` / `/pages-weapp/my-leases/index?status=in_lease`）并高亮 `租赁中`；登记防回归 | 两端一致行为按 AGENTS.md 强制同步要求登记；不新增端间差异 |

## 1. 实现设计（实现前锁定）

### 1.1 H5 `frontend-mobile/src/pages/Profile.jsx`（仅文案）

- `:494` 注释 `{/* #2177 顾客金刚区：租赁记录 / 维修记录 / 待支付 / 服务中 */}` → `{/* #2177 顾客金刚区：租赁记录 / 维修记录 / 待支付 / 租赁中（#3804） */}`。
- `:519` `<Text className="text-xs font-bold text-zinc-700">服务中</Text>` → `租赁中`。
- **保持不动**：入口顺序、图标（💬）、`onClick={() => navigate('/my-leases?status=in_lease')}`、角标 `orderCounts.in_lease > 0 && <Badge count={orderCounts.in_lease} />`、`profileBadgeTotal` 计算、员工/维修师分支、布局样式与 testid。

### 1.2 weapp `frontend-mobile/src/pages-weapp/Profile.jsx`（仅文案）

- `:476` `isGuest` 灰态分支 `<Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>服务中</Text>` → `租赁中`（该分支保持 `opacity: 0.5`、🔒、无点击、3 项顺序 `待付款 / 租赁中 / 维修中`）。
- `:561` 注释 `{/* #2177 顾客金刚区：租赁记录 / 维修记录 / 待支付 / 服务中 */}` → `{/* #2177 顾客金刚区：租赁记录 / 维修记录 / 待支付 / 租赁中（#3804） */}`。
- `:586` 顾客入口 `<Text style={{ fontSize: 12, fontWeight: '700', color: '#3f3f46' }}>服务中</Text>` → `租赁中`。
- **保持不动**：`goMyLeasesStatus('in_lease')` → `/pages-weapp/my-leases/index?status=in_lease`、`onClick`、角标 `orderCounts.in_lease`、其余金刚区项、`nav()`/`useDidShow`/薄壳/路由配置。

### 1.3 注释与用例描述同步（非用户可见）

- `frontend-mobile/src/utils/profileBadge.mjs:4,12` 注释中「待支付/服务中」「「服务中」」→「待支付/租赁中」「「租赁中」」；**不改任何导出函数/计算/口径**。
- `frontend-mobile/src/utils/profileBadge.test.mjs:21` `why` 描述「+ 服务中 2」→「+ 租赁中 2」；**不改断言输入/期望值/token**。
- `frontend-mobile/scripts/page-smoke/invite-merge-badge-3087.test.jsx:7,154` 注释描述同步为「租赁中」；**不改断言**（该文件不在本单回归必需列表时也保持通过）。

### 1.4 文档同步

- `docs/spec/ui/ui.md`：按 `## Core Update` 更新 :795 / :800 / :1952；先改文档再改代码。
- `docs/cases/h5-weapp-differences.md`：§2.1 新增 #3804 一致行为行；不改其他条目。

### 1.5 测试与断言翻转

- 修改既有 `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`：仅把断言中的旧文案字面量 `服务中` 改为 `租赁中`（:268 等待文本、:270 `itemLabels(grid).join('|') === '租赁记录|维修记录|待支付|租赁中'`、:291 案例 `wait: '租赁中'`、:358 用例标题、:364 `renderH5Fixture(..., '租赁中')`、:366 `entryFor('租赁中')`）；保持 `isSingleRowGrid`、角标断言、token 名（`R1_CUSTOMER_4_ITEMS_PRESERVED`、`R2_CUSTOMER_BADGE_PRESERVED` 等）与结构不变。
- 新增 `frontend-mobile/scripts/page-smoke/profile-lease-label-3804.test.jsx`（vitest jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor`；参考 `profile-nav-layout-3764.test.jsx` 的 fetch 桩/Taro stub/MemoryRouter 模式，测试名含 `#3804`）：
  - **角色×状态沙盘**：角色 = 顾客（H5 token `role:'USER'` / weapp 顾客），weapp 访客（无 token → `isGuest` 灰态）；状态 = `/profile`（H5）、`/pages-weapp/profile/index`（weapp），以及点击入口后目标页 `/my-leases?status=in_lease` / `/pages-weapp/my-leases/index?status=in_lease`。
  - Fixture：`/users/me` 顾客资料；`/user/orders/counts` 返回 `{ reserved: 3, in_lease: 2, returning: 0, completed: 0 }`；`/site-members/me` `{ roles: [], sites: [] }`；其余端点空/零值桩；`Taro.navigateTo` spy；`Taro.getCurrentInstance().router.params` 指向 `{ status: 'in_lease' }`（weapp MyLeases 场景）。
  - 用例与 token：
    1. H5 顾客：`renderH5ProfileRoute()` 等 `租赁记录` 渲染后，断言顾客金刚区 4 项文本精确序列为 `租赁记录|维修记录|待支付|租赁中`，且 `grid.textContent` 不含 `服务中`；点击 `screen.getByText('租赁中')` → 落地组件 `data-testid="landing"` 文本为 `/my-leases?status=in_lease`；再在该路径渲染 `MyLeases`（`MemoryRouter initialEntries=['/my-leases?status=in_lease']`）断言 `leases-subfilter-in_lease` 的 `data-active="1"` 且文本为 `租赁中`；输出 `R1_H5_CUSTOMER_LABEL=1`、`R1_H5_CLICK_NAV=1`。
    2. weapp 顾客：`render(<WeappProfile />)` 等 `租赁记录` 后断顾客金刚区 4 项文本序列 `租赁记录|维修记录|待支付|租赁中` 且不含 `服务中`；点击 `租赁中` → `Taro.navigateTo` 调用 URL 等于 `/pages-weapp/my-leases/index?status=in_lease`；渲染 `WeappMyLeases`（router `params.status='in_lease'`）断言 `leases-subfilter-in_lease` `data-active="1"`、文本 `租赁中`；输出 `R1_WEAPP_CUSTOMER_LABEL=1`、`R1_WEAPP_CLICK_NAV=1`。
    3. weapp 访客灰态：无 token/guest 上下文 `render(<WeappProfile />)` 等 `待付款` 后断言灰态 3 项文本序列 `待付款|租赁中|维修中` 且不含 `服务中`；输出 `R1_WEAPP_GUEST_LABEL=1`。
    4. 角标保持：H5 顾客 `租赁中` 入口 `textContent` 含 `2`（来自 `orderCounts.in_lease=2`），`待支付` 含 `3`；weapp 顾客同断言；输出 `R1_BADGE_PRESERVED=1`。
    5. 源码负例守卫：读取 `src/pages/Profile.jsx` 与 `src/pages-weapp/Profile.jsx`，断言两文件中均不存在 `服务中` 作为金刚区文案/注释（全文不再含 `服务中`）；用合成旧片段（含 `>服务中<`）验证守卫函数会判失败（可证伪）；输出 `R1_SOURCE_OLD_LABEL_ABSENT=1`、`R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS=1`。
  - 任一用例失败使 vitest exit 非 0，由 runner 输出 `R1_VITEST_EXIT`。
- 不改其余既有测试语义；`profile-nav-layout-3764.test.jsx` 的断言按「被翻转的既有断言」清单翻转。

### 1.6 证据 runner `scripts/verify-3804.sh`（新增）

- 结构沿用 `scripts/verify-3791.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3804`、末行 `verify_lib_finish 3804`；支持 `r1|r2|r3|all`；`verify_lib_dirty` 排除 `docs/evidence/3804` 与 `tmp`；重命令（vitest/eslint/build）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测/前端依赖缺失 exit 2（不降级 PASS）。
- `r1` → `docs/evidence/3804/R1-lease-label-render.txt`：Node 22 `./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/profile-lease-label-3804.test.jsx -t "#3804"`，收集 8 个 R1 token + `R1_VITEST_EXIT=0`。
- `r2` → `docs/evidence/3804/R2-regression-build.txt`：Node 22 ESLint `src/pages/Profile.jsx src/pages-weapp/Profile.jsx`（统计 `no-undef=0`，输出 `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`）+ 6 文件定向 page-smoke（`profile-lease-label-3804.test.jsx`、`profile-nav-layout-3764.test.jsx`、`profile-identity-badge-2502.test.jsx`、`profile-repair-group-3679.test.jsx`、`profile-membership-gate-3791.test.jsx`、`cart-profile-scroll-3373.test.jsx`，输出 `R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`；不跑全量 `npm run smoke`）+ 清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5`/`npm run build:weapp`（`R2_H5_BUILD_EXIT=0`、`R2_WEAPP_BUILD_EXIT=0`）+ weapp wxml 原生 HTML 探针文件数 0（`R2_WEAPP_RAW_HTML=0`）。
- `r3` → `docs/evidence/3804/R3-doc-sync.txt`：只读 grep/静态断言：`docs/spec/ui/ui.md` 含 `` `租赁中` → `/my-leases?status=in_lease` ``、`待支付 / 租赁中`、`待付款 / 租赁中 / 维修中`、`（顾客）待支付 + 租赁中` 与 `#3804`，且不再含旧入口形态 `` `服务中` → `/my-leases?status=in_lease` ``（输出 `R3_UI_SPEC_LEASE_LABEL=1`、`R3_UI_SPEC_BADGE_LABEL=1`、`R3_UI_SPEC_GUEST_LABEL=1`）；`docs/cases/h5-weapp-differences.md` §2.1 含 `#3804` 一致行为行（`R3_H5_WEAPP_DIFF_REGISTERED=1`）；文档审计退出码 `R3_DOC_AUDIT_EXIT=0`。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3804.sh all` 生成 R1–R3 产物，再生成 `docs/evidence/3804/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`diag-feasibility.md`/`fn-contract-check.md`）与 `docs/evidence/3804/pre-ready-3804.json`。

## 被翻转的既有断言（语义变更强制清单）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:268` | `renderH5Fixture(..., '服务中')` 等待文本 | 等待 `'租赁中'` | 顾客金刚区第 4 项文案由 `服务中` 改为 `租赁中`（#3804） |
| `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:270` | `itemLabels(grid).join('\|') === '租赁记录\|维修记录\|待支付\|服务中'` | `=== '租赁记录\|维修记录\|待支付\|租赁中'` | 同上；顺序/4 项不变，仅末项文案翻转 |
| `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:291` | 六角色案例顾客项 `wait: '服务中'` | `wait: '租赁中'` | 同上 |
| `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:358` | 用例标题「顾客待支付/服务中角标与点击跳转保持」 | 「顾客待支付/租赁中角标与点击跳转保持」 | 同上（标题描述同步） |
| `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:364` | `renderH5Fixture(..., '服务中')` | `renderH5Fixture(..., '租赁中')` | 同上 |
| `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx:366` | `entryFor('服务中')` | `entryFor('租赁中')` | 同上；角标 token `R2_CUSTOMER_BADGE_PRESERVED` 语义与断言结构不变 |
| `frontend-mobile/src/utils/profileBadge.test.mjs:21` | `why` 描述「+ 服务中 2」 | 「+ 租赁中 2」 | 用例描述与入口文案一致；输入/期望/token 不变（非语义翻转，仅描述字符串） |
| `docs/spec/ui/ui.md:795,800,1952` | 核心文档口径为 `服务中` | `租赁中`（含访客 3 项与角标口径） | 按 Issue `## Core Update` 同步（文档口径翻转） |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 双端顾客金刚区文案 `租赁中` + weapp 访客灰态 `租赁中` + 点击仍进 `/my-leases?status=in_lease` / weapp `…/my-leases/index?status=in_lease` 且 `租赁中` 筛选高亮 + `in_lease` 角标保持 + 源码旧词负例守卫 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-lease-label-3804.test.jsx`、`scripts/verify-3804.sh` | `bash scripts/verify-3804.sh r1`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`；H5 `MemoryRouter /profile` + `MyLeases`，weapp `WeappProfile` + `WeappMyLeases`） | 顾客 H5/weapp 与 weapp 访客灰态；`?status=in_lease` 初始化；`orderCounts.in_lease=2`；源码旧文案负例守卫 | mobile H5 + weapp 真实 DOM（render） | H5 顾客 4 项文本序列 `租赁记录\|维修记录\|待支付\|租赁中` 且无 `服务中`；weapp 顾客同序列无 `服务中`；weapp 访客 3 项 `待付款\|租赁中\|维修中` 无 `服务中`；点击 H5 落地 `/my-leases?status=in_lease` 且 `leases-subfilter-in_lease` `data-active="1"`；点击 weapp `Taro.navigateTo` URL `/pages-weapp/my-leases/index?status=in_lease` 且 weapp `MyLeases` 子筛 `data-active="1"`；`in_lease` 角标显示 `2`；源码两文件无 `服务中` 且合成旧片段被守卫拒绝；tokens `R1_H5_CUSTOMER_LABEL=1` `R1_H5_CLICK_NAV=1` `R1_WEAPP_CUSTOMER_LABEL=1` `R1_WEAPP_CLICK_NAV=1` `R1_WEAPP_GUEST_LABEL=1` `R1_BADGE_PRESERVED=1` `R1_SOURCE_OLD_LABEL_ABSENT=1` `R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS=1` `R1_VITEST_EXIT=0` | `bash scripts/verify-3804.sh r1` → `docs/evidence/3804/R1-lease-label-render.txt` |
| R2 静态回归：两页面 ESLint + 6 文件定向 page-smoke（含翻转后的 `profile-nav-layout-3764`）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 | `frontend-mobile/src/pages/Profile.jsx`、`frontend-mobile/src/pages-weapp/Profile.jsx`、`frontend-mobile/scripts/page-smoke/profile-lease-label-3804.test.jsx`、`frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`、`scripts/verify-3804.sh` | `bash scripts/verify-3804.sh r2`（Node 22 ESLint JSON + 6 文件 `vitest run --config vitest.config.js` + 清空 dist 后 `npm run build:h5`/`npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；依赖可用；定向回归含新测试、翻转后的布局/角标测试与既有 Profile 测试 | mobile H5 构建 + weapp 构建/探针 + 定向回归 | `R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_TARGETED_SMOKE_EXIT=0` `R2_TARGETED_SMOKE_PASSED=1` `R2_H5_BUILD_EXIT=0` `R2_WEAPP_BUILD_EXIT=0` `R2_WEAPP_RAW_HTML=0` | `bash scripts/verify-3804.sh r2` → `docs/evidence/3804/R2-regression-build.txt` |
| R3 核心/差异文档同步静态审计（ui.md 顾客入口/双端一致/访客灰态/角标口径 + h5-weapp-differences §2.1 #3804 登记） | `docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`scripts/verify-3804.sh` | `bash scripts/verify-3804.sh r3`（只读 grep/静态文档断言） | 修后工作树；先文档后代码 | 文档（静态） | ui.md 含 `租赁中 → /my-leases?status=in_lease`、顾客 4 项 `待支付 / 租赁中`、访客 3 项 `待付款 / 租赁中 / 维修中`、`（顾客）待支付 + 租赁中` 与 `#3804`，且旧入口 `服务中 → /my-leases?status=in_lease` 不存在；h5-weapp-differences §2.1 含 #3804 一致行为行；`R3_UI_SPEC_LEASE_LABEL=1` `R3_UI_SPEC_BADGE_LABEL=1` `R3_UI_SPEC_GUEST_LABEL=1` `R3_H5_WEAPP_DIFF_REGISTERED=1` `R3_DOC_AUDIT_EXIT=0` | `bash scripts/verify-3804.sh r3` → `docs/evidence/3804/R3-doc-sync.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 MemoryRouter + weapp Taro stub）：双端顾客/访客文案、点击导航与筛选高亮、角标、源码负例守卫 |
| R2 | static | Node 22 ESLint + 6 文件定向 page-smoke 退出码 + fresh H5/weapp 构建 + wxml 原生 HTML 静态探针（无 UI 新行为声称，UI 行为由 R1 真实 render 承担；UI static exemption 见 D5） |
| R3 | static | 只读文档静态断言（`docs/spec/ui/ui.md` / `docs/cases/h5-weapp-differences.md`，无 UI 声称） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter`；顾客 token（H5 `role:'USER'`；weapp 无/顾客 token）；weapp 访客无 token（`isGuest`）；`/users/me` 顾客资料、`/user/orders/counts` 返回 `{reserved:3,in_lease:2,returning:0,completed:0}`、`/site-members/me` 空角色；`MyLeases`/`WeappMyLeases` 以 `status=in_lease` 初始化；合成旧文案片段（含 `>服务中<`）作负例 | `bash scripts/verify-3804.sh r1`（vitest `profile-lease-label-3804.test.jsx -t "#3804"`） | `docs/evidence/3804/R1-lease-label-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_CUSTOMER_LABEL=1` `R1_H5_CLICK_NAV=1` `R1_WEAPP_CUSTOMER_LABEL=1` `R1_WEAPP_CLICK_NAV=1` `R1_WEAPP_GUEST_LABEL=1` `R1_BADGE_PRESERVED=1` `R1_SOURCE_OLD_LABEL_ABSENT=1` `R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS=1` `R1_VITEST_EXIT=0` | 任一端顾客仍显示 `服务中` 或缺 `租赁中`；weapp 访客灰态仍为 `服务中`；点击未跳转 `/my-leases?status=in_lease` 或 weapp 未 `navigateTo` `…?status=in_lease`；`租赁中` 筛选未 `data-active="1"`；角标丢失/数值错；源码残留 `服务中` 或合成旧片段未被守卫拒绝；任一用例失败使 `R1_VITEST_EXIT` 非期望值 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；改动 2 个产品页面文件；6 文件定向 page-smoke（本单新测试 + 翻转断言后的 `profile-nav-layout-3764` + `profile-identity-badge-2502` + `profile-repair-group-3679` + `profile-membership-gate-3791` + `cart-profile-scroll-3373`）；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建；wxml 原生 HTML 探针 | `bash scripts/verify-3804.sh r2` | `docs/evidence/3804/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_TARGETED_SMOKE_EXIT=0` `R2_TARGETED_SMOKE_PASSED=1` `R2_H5_BUILD_EXIT=0` `R2_WEAPP_BUILD_EXIT=0` `R2_WEAPP_RAW_HTML=0` | ESLint 非 0 或 `no-undef` 大于 0；6 文件定向 smoke 任一失败、输出无 passed 或含 failed；H5/weapp 构建失败或复用旧 dist；wxml 命中 `<div\|span\|img\|button\|input\|textarea\|p\|select\|a>` 原生标签（`base.wxml` 除外）；任一 token 偏离期望值 |
| R3 | 修后 `docs/spec/ui/ui.md` :795/:800/:1952 与 `docs/cases/h5-weapp-differences.md` §2.1（先文档后代码） | `bash scripts/verify-3804.sh r3`（只读文档静态审计） | `docs/evidence/3804/R3-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UI_SPEC_LEASE_LABEL=1` `R3_UI_SPEC_BADGE_LABEL=1` `R3_UI_SPEC_GUEST_LABEL=1` `R3_H5_WEAPP_DIFF_REGISTERED=1` `R3_DOC_AUDIT_EXIT=0` | ui.md 缺 `租赁中` 入口/双端一致/访客 3 项/角标口径任一 → 对应 token 归零；ui.md 仍含旧入口 `服务中` → 旧词 token 归零；h5-weapp-differences 缺 #3804 行 → 登记 token 归零；审计脚本异常 → `R3_DOC_AUDIT_EXIT` 非期望值 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3804`）；`dirty=true` 无效；必须在 fix commit 后干净工作树重跑。
- **对账**：token 唯一源为本计划 `## Evidence Contract`；`verify_lib_finish 3804 --dir docs/evidence/3804` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **row count**：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- **ID set**：R1 9 token；R2 7 token；R3 5 token（与 Evidence Contract 逐字一致）。
- **title/section order**：H5/weapp 顾客金刚区 4 项顺序固定 `租赁记录` → `维修记录` → `待支付` → `租赁中`；weapp 访客 3 项固定 `待付款` → `租赁中` → `维修中`；`MyLeases` 子筛 `租赁中` 为 `in_lease`。
- **language**：仅复用既有中文文案 `租赁中`（替换 `服务中`）；不新增 locale/导出字段；weapp 不出现原生 HTML 交互/媒体标签。
- **derived values**：`data-active` 由 `leaseFilters`/`LeaseFilterBar` 既有逻辑计算；角标数值由既有 `orderCounts.in_lease` 渲染；布尔 token 由真实 DOM/URL/请求/退出码断言计算。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → pre-ready P20 判红（本单不动后端）；不得以构建通过/静态 grep 替代 R1 的 render 证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3804/R1-lease-label-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3804/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3804/R3-doc-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3804.sh r1` | `docs/evidence/3804/R1-lease-label-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_CUSTOMER_LABEL=1` `R1_H5_CLICK_NAV=1` `R1_WEAPP_CUSTOMER_LABEL=1` `R1_WEAPP_CLICK_NAV=1` `R1_WEAPP_GUEST_LABEL=1` `R1_BADGE_PRESERVED=1` `R1_SOURCE_OLD_LABEL_ABSENT=1` `R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS=1` `R1_VITEST_EXIT=0` | 同左 | 任一端顾客仍显示 `服务中` 或缺 `租赁中`；weapp 访客灰态仍为 `服务中`；点击未跳转 `status=in_lease` 或 weapp `navigateTo` URL 不符；`租赁中` 筛选未激活；角标丢失/数值错；源码残留 `服务中` 或合成旧片段未被守卫拒绝；任一用例失败 → 对应 token 偏离或 `R1_VITEST_EXIT` 非期望值 | dev |
| R2 | `bash scripts/verify-3804.sh r2` | `docs/evidence/3804/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_TARGETED_SMOKE_EXIT=0` `R2_TARGETED_SMOKE_PASSED=1` `R2_H5_BUILD_EXIT=0` `R2_WEAPP_BUILD_EXIT=0` `R2_WEAPP_RAW_HTML=0` | 同左 | ESLint 非 0 或 `no-undef` 大于 0；6 文件定向 smoke 失败、无 passed 或含 failed；`build:h5`/`build:weapp` 非 0 或缺产物；wxml 探针命中非 0 原生 HTML 标签；复用旧 dist 或跑全量 smoke → 对应 token 偏离期望值 | dev |
| R3 | `bash scripts/verify-3804.sh r3` | `docs/evidence/3804/R3-doc-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UI_SPEC_LEASE_LABEL=1` `R3_UI_SPEC_BADGE_LABEL=1` `R3_UI_SPEC_GUEST_LABEL=1` `R3_H5_WEAPP_DIFF_REGISTERED=1` `R3_DOC_AUDIT_EXIT=0` | 同左 | ui.md 缺 `租赁中` 入口/双端一致/访客 3 项/角标口径或仍含旧入口 `服务中` → 对应 token 偏离；h5-weapp-differences 缺 #3804 登记行 → 登记 token 偏离；文档读取/审计异常 → `R3_DOC_AUDIT_EXIT` 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  1. Issue #3804 正文（含 `## Core Update`）：将 H5/weapp 顾客金刚区入口由 `服务中` 改为 `租赁中`，点击仍进入 `/my-leases?status=in_lease`，仅改文案/相关测试断言；
  2. 实现真值：H5 `frontend-mobile/src/pages/Profile.jsx:494,515-520`；weapp `frontend-mobile/src/pages-weapp/Profile.jsx:386-389,470-480,561,581-587`；
  3. 共享筛选真值（#3790）：`frontend-mobile/src/utils/leaseFilters.mjs:15,37-41`（`in_lease` 文案 `租赁中`、`leaseInitFilter` 映射）、`frontend-mobile/src/components/LeaseFilterBar.jsx`（`data-testid="leases-subfilter-in_lease"`、`data-active`）；
  4. 文档真值：`docs/spec/ui/ui.md:795,800,1952`；`docs/cases/h5-weapp-differences.md:84-97`（§2.1）；`AGENTS.md` §Core Documents / 前端流程可达性审计；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom + `@testing-library/react`）；`frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`（H5/weapp Profile 渲染、fetch 桩、Taro `navigateTo` spy、`itemLabels`/`entryFor` 模式）；`frontend-mobile/scripts/page-smoke/my-leases-filter-unify-3790.test.jsx`（`LeaseFilterBar`/`MyLeases` 双端断言与 `leases-subfilter-in_lease` testid 模式）；`scripts/verify-3791.sh`（verify-lib runner 先例）；
  6. 证据框架：`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`prompts/checks/verification-matrix.md`。
- **差异/基线核对（只读，baseline `origin/develop` @ `271674e8a`）**：`git fetch origin --prune` 后 `origin/develop` = `271674e8a`；`git grep -n "服务中" -- frontend-mobile/src frontend-mobile/scripts docs/spec/ui/ui.md` 命中 F1/F2/F4/F5/F6；`docs/spec/ui/ui.md` 为唯一描述旧入口文案的核心文档；若基线在 `/work` 前漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/me` | `backend/main.go:818`；`staffHandler.GetCurrentUser` | Profile 页面/测试 fixture 只读消费；本单不改后端 |
| `GET /api/user/orders/counts` | `backend/main.go:783`；`userRentalHandler.GetOrderCounts` | Profile 角标数据（`reserved`/`in_lease`）只读消费；本单不改 |
| `GET /api/orders` | `backend/main.go:784`；`handlers.GetOrders` | MyLeases 列表只读消费（`status=in_lease` 筛选），本单不改 |
| `GET /api/notifications/unread-count` | `backend/main.go:873`；`handlers.GetUnreadCount` | Profile 角标只读消费（既有）；本单不改 |
| `GET /api/user/invitations/pending` | `backend/main.go:772`；`handlers.ListMyPendingInvitations` | Profile 角标只读消费（既有）；本单不改 |
| `GET /api/site-members/me` | `backend/main.go:879`；`handlers.GetMyRoles` | Profile 角色判定（既有）；本单不改 |
| `GET /api/repair-services` | `backend/main.go:709`；`repairServiceHandler.ListTasks` | Profile 角标只读消费（既有）；本单不改 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3804/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划仅引用注册表内既有端点。
- **工具预检 / 盲区**：
  1. 本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint` / `contract-tokens --lint-plan` / `api-endpoint-check --extract`），未运行 Node/vitest/build/eslint/全量 pre-ready/未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成；
  2. vitest jsdom 不渲染真实微信小程序，但 R1 用既有 `@tarojs/components` shim + `WeappProfile`/`WeappMyLeases` 真实 React 渲染断言 DOM 文本、点击与 `Taro.navigateTo` 参数；weapp 构建与 wxml 原生 HTML 探针由 R2 兜底；
  3. 6 文件定向 smoke 避开既有基线失败 #3772（不要求全量 `npm run smoke` exit 0），覆盖本单新测试、翻转断言后的布局/角标测试与既有 Profile 回归；
  4. 真机/浏览器截图观感归 acceptance 人工确认，不作为 `/work` 未完成项，也不以静态探针替代 R1 的 render 证据；token 唯一源为本计划合同表。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 文案统一为 `租赁中`：H5 `Profile.jsx:519` 与 weapp `pages-weapp/Profile.jsx:586` 顾客入口，以及 weapp 访客 `isGuest` 灰态 3 项（`pages-weapp/Profile.jsx:476`，顺序保持 `待付款 / 租赁中 / 维修中`）；注释同步；不改图标/顺序/样式/布局/角标逻辑/点击处理 | Architect 已锁定 |
| D2 | 跳转与筛选语义不变：H5 `navigate('/my-leases?status=in_lease')`、weapp `goMyLeasesStatus('in_lease')` → `/pages-weapp/my-leases/index?status=in_lease`；R1 断言落地/调用 URL 与 `MyLeases` 的 `租赁中` 子筛 `data-active="1"`；不改 `LeaseFilterBar`/`leaseFilters.mjs` | Architect 已锁定 |
| D3 | 既有断言翻转：仅 `profile-nav-layout-3764.test.jsx` 的 6 处旧文案字面量（:268/:270/:291/:358/:364/:366）改为 `租赁中`，token 名与布局/角标断言结构不变；`profileBadge.test.mjs:21`/`profileBadge.mjs` 注释/`invite-merge-badge-3087.test.jsx` 注释仅描述同步、不改断言 | Architect 已锁定 |
| D4 | 新增 `profile-lease-label-3804.test.jsx` 作为 R1 唯一渲染断言源（H5/weapp 顾客 + weapp 访客 + 点击导航 + MyLeases 高亮 + 角标 + 源码旧词负例守卫）；R2 只做 lint/定向 smoke/双构建/wxml 探针 | Architect 已锁定 |
| D5 | UI static exemption：R2/R3 为静态构建/回归/文档行（`evidence_type: static`），无 UI 新行为声称；UI 行为由 R1 真实 `render(` + `fireEvent` + `screen`（@testing-library/react）承担；给予 Architect 豁免 | Architect 已锁定 |
| D6 | 检查模块/标签登记：`WARN:CHECK_UNKNOWN_TAG enhancement`/`status:todo`/`frontend` 为流程/框架标签；selector 返回 5 模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`；`diag-feasibility` 结论：不新增 console 诊断日志；analyze 保持 light 只读 | Architect 已锁定 |
| D7 | 核心文档同步（Core Update）：`docs/spec/ui/ui.md` :795/:800/:1952 `服务中` → `租赁中`（含 weapp 访客灰态 3 项与角标口径，补注 `#3804`）；`docs/cases/h5-weapp-differences.md` §2.1 新增 #3804 一致行为行；先文档后代码；其他核心文档（`api.md`/`features.md`/`permissions.md`/`README.md`）无冲突不改 | Architect 已锁定 |
| D8 | 工作量：2 个产品页面文件 + 1 个新测试 + 1 个既有测试断言翻转 + 2 个描述/注释同步文件 + 1 个差异登记测试注释 + 2 份文档 + 1 个 runner + 3 条证据 + plan/evidence/pre-ready；无后端/迁移/新端点/新页面/新依赖 | Architect 已锁定 |
| D9 | 不跑全量 `npm run smoke`（既有基线失败 #3772 与本单无关）；R2 用 6 文件定向回归覆盖本单新测试、布局/角标测试与 Profile 相关页面 | Architect 已锁定 |

## Out of Scope

- 不修改 `frontend-mobile/src/components/LeaseFilterBar.jsx`、`frontend-mobile/src/utils/leaseFilters.mjs`、`frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages-weapp/MyLeases.jsx`：`#3790` 已统一筛选文案为 `租赁中`，本单不改筛选/跳转/请求逻辑。
- 不修改 `frontend-mobile/src/pages/Profile.jsx` / `pages-weapp/Profile.jsx` 的金刚区布局（单行均布/窄屏收缩）、图标、顺序、角标计算（`orderCounts`/`profileBadgeTotal`/`Badge`）、员工/纯维修师/员工兼师傅分支、导航封装、薄壳/路由注册与 `useDidShow`。
- 不修改 `profileBadge.mjs` 的导出函数/计算口径与 `profileBadge.test.mjs` 的输入/期望值/token（仅同步描述/注释字符串）；不修改 `invite-merge-badge-3087.test.jsx` 断言。
- 不修改任何后端 handler/service/model/数据库迁移/API 端点/请求与响应契约、PC 前端、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/permissions.md`、`README.md`、其他核心文档条目。
- 不删除/弱化 `profile-nav-layout-3764.test.jsx` 的布局/角标断言结构（仅翻转旧文案字面量）；不改其他既有测试断言或历史证据。
- 不运行全量 `go test ./...` / 全量 `npm run smoke`；不修复既有基线失败 #3772；不部署预生产/生产；真机/浏览器截图观感归 acceptance 人工确认，不作为 `/work` 未完成项。

### Workload

- Size: S
- Basis: 2 个产品页面文件（各仅 2–3 处文案/注释）+ 1 个新 page-smoke 渲染测试 + 1 个既有 page-smoke 测试 6 处旧文案字面量翻转 + 2 个注释/描述同步文件 + 2 份文档同步（ui.md 三处 + h5-weapp-differences §2.1 一行）+ 1 个 verify runner（3 行合同/R1–R3 产物）+ plan/evidence/pre-ready 元数据；无后端/API/迁移/新依赖/新路由。
- Confidence: high（文案位置、既有断言行号、筛选高亮 testid 与 Core Update 目标均已只读核对；现有 vitest/jsdom Profile/MyLeases 渲染测试与 verify-lib runner 模式成熟可复用）。

### Files（变更文件清单）

实现与描述同步：

- `frontend-mobile/src/pages/Profile.jsx`
- `frontend-mobile/src/pages-weapp/Profile.jsx`
- `frontend-mobile/src/utils/profileBadge.mjs`
- `frontend-mobile/src/utils/profileBadge.test.mjs`
- `frontend-mobile/scripts/page-smoke/invite-merge-badge-3087.test.jsx`

测试与证据 runner：

- `frontend-mobile/scripts/page-smoke/profile-lease-label-3804.test.jsx`
- `frontend-mobile/scripts/page-smoke/profile-nav-layout-3764.test.jsx`
- `frontend-mobile/scripts/page-smoke/profile-identity-badge-2502.test.jsx`
- `frontend-mobile/scripts/page-smoke/profile-repair-group-3679.test.jsx`
- `frontend-mobile/scripts/page-smoke/profile-membership-gate-3791.test.jsx`
- `frontend-mobile/scripts/page-smoke/cart-profile-scroll-3373.test.jsx`
- `scripts/verify-3804.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/h5-weapp-differences.md`

证据与计划：

- `docs/evidence/3804/plan.md`
- `docs/evidence/3804/R1-lease-label-render.txt`
- `docs/evidence/3804/R2-regression-build.txt`
- `docs/evidence/3804/R3-doc-sync.txt`
- `docs/evidence/3804/evidence.json`
- `docs/evidence/3804/pre-ready-3804.json`

*Model: DeepSeek V4.1 Flash 1214*

