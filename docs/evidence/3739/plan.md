## Accepted Plan (Rev 1)

Issue: #3739 — [Follow-up] 移动端 MyRepairs 顾客「我的维修服务」列表分状态展示 pending_repair / cancelled
Checks-Index: v1

Tags: followup:acceptance, code:js, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,followup:acceptance,code:js,frontend,ui" --files "frontend-mobile/src/pages/MyRepairs.jsx,frontend-mobile/scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx,scripts/verify-3739.sh,docs/evidence/3739/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG`：`status:todo` / `followup:acceptance` / `frontend` 为流程/规模/宽泛标签；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/cases/repair-service.md` RS-12 L273-279（顾客「我的维修服务」按状态分组 进行中 / 待我处理 / 已完成；拒绝报价后为「已取消」终态 #2093）、RS-11 L233-256（`pending_repair` 为员工代收后、维修师开始维修前的进行中状态）、`docs/spec/ui/ui.md` §3.25 L3652-3667（顾客 `/my-repairs` 仅渲染维修服务、状态枚举渲染中文）、`docs/spec/api/api.md`（不改接口契约）、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`。本单只修正顾客「我的维修服务」列表的分组归属（与 #3717 已补齐的状态中文映射配合），不改接口/模型/页面结构，未与核心文档冲突；Issue 正文无 `## Core Update` / `## 核心修改`，不触发 `[Core Update Required]`；`README.md` 无相关描述，无需同步；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无需新增（H5 与 weapp 共用同一 `.jsx`，无新增差异）。

## 现状与根因（只读核对，baseline `origin/develop`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 顾客「我的维修服务」列表按 `svcGroups` 三组过滤渲染；`doing` 匹配仅 `paid/shipping/repairing/done_repair`（漏 `pending_repair`），`done` 仅匹配 `closed`（漏 `cancelled`） | `frontend-mobile/src/pages/MyRepairs.jsx:374-378,452-453` | `pending_repair` 与 `cancelled` 不匹配任何分组 → 顾客列表完全不渲染这两类服务单（Issue 直接现象） |
| F2 | #3717 已为 `svcStatusLabels` 补齐 `pending_repair: '待维修'`、`cancelled: '已取消'`（共 10 项），但列表过滤先于标签渲染，被分组过滤掉的行永远不会渲染 | `frontend-mobile/src/pages/MyRepairs.jsx:355-359,467`；`docs/evidence/3717/plan.md` D4（分组语义显式排除在本单之外） | 本单仅补分组归属；标签映射不改 |
| F3 | 服务单状态机：`pending_repair` = 员工代收货后、维修师开始维修前（进行中）；`cancelled` = 拒绝报价后终态（无支付无退款，#2093） | `docs/cases/repair-service.md:235,252-253,276`；`backend/models/models.go:663-670` | `pending_repair` 归「进行中」；`cancelled` 归终态「已完成」组且状态显示「已取消」 |
| F4 | 顾客列表数据源 `GET /api/user/repair-services` 按本人 `user_id` 返回全部服务单（可选 `status` csv 过滤；前端当前不传 status） | `backend/handlers/repair_service.go:683-716`；`backend/main.go:855` | 两类状态已由后端正常返回，缺陷仅在前端分组过滤，无需改后端 |
| F5 | 顾客视图判定 `isCustomer = !isStaffRole(token)`；顾客 token `role=USER` 无 `oid/tid`；`MyRepairs` 顾客挂载时请求 `/user/repair-services?sort=-created_at&page=1&page_size=20` 与 `/repair-requests` | `frontend-mobile/src/pages/MyRepairs.jsx:84-87,286-300,303-313,321-326`；`frontend-mobile/src/utils/role.js:9-17`；`frontend-mobile/scripts/page-smoke/mock-platform.js:69-78` | 渲染测试可用 `customerToken()` 真实挂载顾客面板，stub 两接口 |
| F6 | 既有 #3717 测试仅覆盖员工态 `staffServices` 与技师 `TechRepairSections`，未覆盖顾客态 `myServices` 分组 | `frontend-mobile/scripts/page-smoke/repair-service-status-labels-3717.test.jsx` | 缺顾客态分组渲染断言，导致 `svcGroups` 漏状态未被发现 |
| F7 | 既有断言影响：仅将两个已存在状态加入 `svcGroups` 匹配数组，不改变其他分组键/标签/排序、标签映射、`svcTodo`、接口或页面交互 | `frontend-mobile/src/pages/MyRepairs.jsx:374-378` | 见「被翻转的既有断言」= 无 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 顾客「我的维修服务」列表 `pending_repair` 不渲染，需归入「进行中」 | `MyRepairs.jsx` 的 `svcGroups` `doing.match` 增加 `pending_repair`；R1 真实 `render(MyRepairs)` 顾客态断言 `pending_repair` 行可见、显示「待维修」且位于「进行中」组 |
| 2. 顾客「我的维修服务」列表 `cancelled` 不渲染，需作为终态展示（已完成/已取消） | `MyRepairs.jsx` 的 `svcGroups` `done.match` 由 `s.status === 'closed'` 改为 `['closed','cancelled'].includes(s.status)`；R1 断言 `cancelled` 行可见、显示「已取消」且位于「已完成」组 |
| 3. 新增 vitest jsdom 渲染断言：顾客态列表可见「待维修」「已取消」且无 raw status key | 新增 `frontend-mobile/scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx`：真实 `render(` + `screen`，顾客 token fixture + 5 行覆盖三组，断言中文可见、分组计数正确、DOM 不含 10 个 raw status key |
| 4. 可证伪负例（旧分组遗漏两类状态） | 同测试内用旧 `svcGroups` 匹配函数（缺少 `pending_repair`/`cancelled`）过滤同一 fixture，断言旧逻辑丢行且新渲染可见，输出 `CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED` |
| 5. 回归：不改其他状态分组/排序/标签/接口 | R1 断言 `pending_payment` 在「待我处理」、`repairing` 与 `pending_repair` 在「进行中」、`closed` 与 `cancelled` 在「已完成」且计数 1/2/2；R2 ESLint + H5/weapp fresh 构建 + wxml 原生 HTML 探针 |

## 1. 实现设计（实现前锁定）

### 1.1 顾客列表分组补齐（`frontend-mobile/src/pages/MyRepairs.jsx`）

- 保留现有 `svcGroups` 数组结构、分组顺序（`todo` → `doing` → `done`）、标签（`待我处理` / `进行中` / `已完成`）、`key` 与 `myServices.filter(g.match)` 渲染逻辑不变。
- 仅调整两条匹配谓词：
  - `doing.match`: `['paid', 'shipping', 'pending_repair', 'repairing', 'done_repair'].includes(s.status)`
  - `done.match`: `['closed', 'cancelled'].includes(s.status)`
- 不改 `svcStatusLabels`（已含 `pending_repair: '待维修'`、`cancelled: '已取消'`）、`svcTodo`、排序控件、分页、`fetchMyServices` 请求参数、页面结构或样式。

### 1.2 新增顾客态渲染测试（`frontend-mobile/scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx`）

- vitest + jsdom + `@testing-library/react`：`render(` 真实 `MyRepairs`，`MemoryRouter initialEntries=['/my-repairs']`，token 用 `customerToken()`（`role=USER`、无 `oid/tid`）。
- `vi.stubGlobal('fetch', ...)`：`/user/repair-services` 返回 5 行服务单：
  - `R3739T` status `pending_payment`（归「待我处理」）
  - `R3739P` status `pending_repair`（归「进行中」，文案「待维修」）
  - `R3739R` status `repairing`（归「进行中」）
  - `R3739D` status `closed`（归「已完成」）
  - `R3739C` status `cancelled`（归「已完成」，文案「已取消」）
  - `/repair-requests` 返回 `{list: []}`；其余兜底 `{code:20000,data:{list:[],total:0}}`。
- 断言（等待 `R3739T` 可见后）：
  - 文本可见「待维修」「已取消」，且 `screen.queryByText('pending_repair')` / `screen.queryByText('cancelled')` 为 null；正文不含 10 个 raw status key（`pending_quote`、`pending_payment`、`paid`、`shipping`、`pending_repair`、`repairing`、`adjust_pending`、`done_repair`、`closed`、`cancelled`）。
  - 分组标题计数：`待我处理（1）`、`进行中（2）`、`已完成（2）`；DOM 顺序 `待我处理（1）` < `R3739T` < `进行中（2）` < `R3739P` < `R3739R` < `已完成（2）` < `R3739D` < `R3739C`（`textContent.indexOf` 递增）。
  - 输出 token：`CUSTOMER_PENDING_REPAIR_VISIBLE`、`CUSTOMER_CANCELLED_VISIBLE`、`CUSTOMER_GROUPS_ASSIGNED`、`CUSTOMER_GROUP_COUNTS_CORRECT`、`CUSTOMER_NO_RAW_STATUS_KEY`、`CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED`。
- 可证伪负例：同文件定义 `oldMatch`（复现修前 `doing` 无 `pending_repair`、`done` 仅 `closed`）过滤同一 5 行 fixture，断言 `oldVisible` 不含 `R3739P`/`R3739C`（证明旧逻辑确实丢行），同时当前渲染 DOM 含两者 → `CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED=1`；修前运行本测试时「待维修/已取消/分组计数」断言必红。
- 测试输出 `MY_SERVICES_GROUP_TEST_EXIT`（由 runner 按 vitest 退出码生成）。

### 1.3 证据 runner（`scripts/verify-3739.sh`）

- 沿用 `scripts/verify-3717.sh` 约定：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3739`；末行 `verify_lib_finish 3739`；`verify_lib_dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3739` 与 `tmp`；支持 `r1`/`r2`/`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 缺失 exit 2 不得 PASS；产物只写 `docs/evidence/3739/*.txt`。
- `r1`：Node 22 执行 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx`，收集并校验 R1 tokens（含 vitest 退出码映射 `MY_SERVICES_GROUP_TEST_EXIT`），写 `docs/evidence/3739/R1-customer-my-services-groups-render.txt`。
- `r2`：Node 22 执行移动端 ESLint `src/pages/MyRepairs.jsx`（JSON 统计 `no-undef`）+ `rm -rf dist-h5 dist-weapp` 后 fresh `npm run build:h5` + `npm run build:weapp` + wxml 原生 HTML 探针（`base.wxml` 除外）计数 0，写 `docs/evidence/3739/R2-regression-build.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3739/plan.md`（与本计划评论一致）、`docs/evidence/3739/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）与 `docs/evidence/3739/pre-ready-3739.json`。

## 被翻转的既有断言（语义变更）

无。本单只将已有状态 `pending_repair` / `cancelled` 加入既有分组的匹配集合，不改变其他状态分组归属、分组标签、排序、状态标签文案、fallback 行为、接口响应或页面交互，旧测试断言保持成立。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 顾客「我的维修服务」列表不显示 `pending_repair` 服务单 | 员工代收货后服务单进入 `pending_repair`，顾客打开 `/my-repairs` | `MyRepairs.jsx:374-378` `doing.match` 状态数组漏 `pending_repair`，`:452-453` 过滤后整行不渲染 | `#3717` 测试只覆盖员工列表与技师工作台，未覆盖顾客 `myServices` 分组渲染 | `svcGroups` 其余分组谓词与 `svcStatusLabels`（标签已由 #3717 补齐） | 在 `doing.match` 补 `pending_repair` | R1 真实 `render(` 断言 `R3739P` 可见且显示「待维修」、进行中计数含它（修前必红） | R1 顾客态渲染测试 + 负例旧分组丢行检测 |
| 顾客列表不显示 `cancelled` 服务单 | 顾客拒绝报价后服务单进入终态 `cancelled`，顾客打开 `/my-repairs` | `MyRepairs.jsx:377` `done.match` 仅 `s.status === 'closed'`，漏 `cancelled` | 同上 | 同 `svcGroups` 其他分组 | `done.match` 改为 `['closed','cancelled'].includes(s.status)` | R1 断言 `R3739C` 可见且显示「已取消」、已完成计数含它（修前必红） | R1 顾客态渲染测试 + 负例 |
| raw status key 泄漏到顾客列表 | 新增状态分组后标签映射缺 key | `svcStatusLabels[s.status] \|\| s.status` 对未知 key 回退英文；#3717 已补齐 10 项 | 无顾客态 no-raw-key 回归断言 | 员工列表/技师/详情映射（#3717 已审计） | 不改映射，仅用 R1 断言 10 个 raw key 均不出现在顾客列表正文 | R1 `CUSTOMER_NO_RAW_STATUS_KEY` | R1 全状态集 raw key 负向扫描 |
| 分组计数/排序被改动破坏 | 修改 `svcGroups` 时误改分组顺序或其他匹配项 | 无回归守卫保护既有分组归属 | 无顾客态三组计数/顺序断言 | `pending_payment`→待我处理、`repairing`→进行中、`closed`→已完成 | 仅追加两个匹配值，不改顺序/标签 | R1 断言三组计数 1/2/2 与 DOM 顺序 | R1 分组计数与 DOM 顺序断言 |
| 修改共享 `.jsx` 引入 ESLint/构建/weapp 标签回归 | 修改 `MyRepairs.jsx` 后构建 | 无构建/lint 证据无法发现语法/未定义变量/weapp 原生标签回归 | 旧测试只跑单用例不跑构建 | H5 与 weapp 共用同一 `.jsx` | 仅改匹配谓词，不新增原生 HTML/样式类/路由 | R2 `MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | R2 ESLint + 双端 fresh 构建 + wxml 探针 |
| weapp 样式禁区类回归 | 修改 `MyRepairs.jsx` 时新增禁区 class | #1831 规则：weapp wxsCompat 静默删除该类样式 | 无样式禁区检查证据 | 同文件共享 H5/weapp | 本单不改任何样式/className，只改 JS 匹配数组 | R2 构建通过且 diff 无新增 class（人工/审查核对） | 计划 Out of Scope 禁止样式改动 + R2 构建 |
| 数据源端过滤导致两类状态不返回 | 后端 `ListMine` 加默认 status 白名单 | 当前 `GET /api/user/repair-services` 不带 status 时返回全部本人服务单 | 无后端过滤断言 | 其他列表端点 | 本单不改后端；Input Truth 已核对 handler 全量返回 | R1 fixture 走真实返回形状含 5 状态且全部渲染 | 计划 Out of Scope 禁止改后端；如未来加白名单需另立单 |
| 未来新增状态再漏分组 | 服务单状态集扩展 | 分组匹配数组手工维护、无与状态集对照的测试 | 仅有 #3717 状态标签覆盖审计，无分组覆盖 | 顾客列表分组 | R1 fixture 覆盖当前 10 状态中的代表 + 断言未覆盖状态不存在于目标集合；新增状态仍由后续 Issue 处理 | R1 负例复现旧分组漏两状态；当前两类已闭环 | 本单矩阵/G0 记录；建议后续可加全状态分组覆盖审计（不阻塞本单） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 顾客「我的维修服务」列表分组补齐 `pending_repair`（进行中）/ `cancelled`（已完成，显示已取消），三组计数与顺序正确、无 raw status key + 可证伪旧分组负例 | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx`、`scripts/verify-3739.sh` | `bash scripts/verify-3739.sh r1`（Node 22 vitest jsdom 真实 `render(` `MyRepairs`，顾客 token，stub `GET /api/user/repair-services` 返回 5 行覆盖三组 + `GET /api/repair-requests` 空） | 顾客 token（role=USER 无 oid/tid）；服务单列表含 `pending_payment`/`pending_repair`/`repairing`/`closed`/`cancelled`；旧分组匹配负例 | mobile H5 + weapp 共享 `.jsx`（jsdom 渲染） | DOM 可见「待维修」「已取消」；分组标题 `待我处理（1）`/`进行中（2）`/`已完成（2）` 且 `R3739P` 在「进行中」、`R3739C` 在「已完成」；正文不含 10 个 raw status key；旧分组负例丢行被检出；`MY_SERVICES_GROUP_TEST_EXIT=0` | `bash scripts/verify-3739.sh r1` → `docs/evidence/3739/R1-customer-my-services-groups-render.txt` |
| R2 源码回归与构建：移动端变更源文件 ESLint（`no-undef=0`）、fresh `build:h5` / `build:weapp` 与 wxml 原生 HTML 标签探针 | `frontend-mobile/src/pages/MyRepairs.jsx`、`scripts/verify-3739.sh` | `bash scripts/verify-3739.sh r2`（Node 22：ESLint JSON + `rm -rf dist-h5 dist-weapp` + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；移动端依赖可用 | mobile H5/weapp 构建产物 | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | `bash scripts/verify-3739.sh r2` → `docs/evidence/3739/R2-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `screen` 渲染顾客态 `MyRepairs` 列表分组与中文标签 + 可证伪旧分组负例 |
| R2 | command | 移动端 ESLint 变更源文件 + fresh H5/weapp 构建 + wxml 原生标签探针（无 UI 行为断言，由 R1 承担） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 真实 `MyRepairs.jsx`；顾客 token（`role=USER` 无 `oid/tid`）；`GET /api/user/repair-services` fixture 5 行：`R3739T=pending_payment`、`R3739P=pending_repair`、`R3739R=repairing`、`R3739D=closed`、`R3739C=cancelled`；`GET /api/repair-requests` 空列表；负例旧 `svcGroups` 匹配函数（无 `pending_repair`/`cancelled`） | `bash scripts/verify-3739.sh r1`（`vitest run --config vitest.config.js scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx`；真实 `render(<MemoryRouter>/my-repairs<MyRepairs/>)` → 顾客「我的维修服务」面板） | `docs/evidence/3739/R1-customer-my-services-groups-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`CUSTOMER_PENDING_REPAIR_VISIBLE=1` `CUSTOMER_CANCELLED_VISIBLE=1` `CUSTOMER_GROUPS_ASSIGNED=1` `CUSTOMER_GROUP_COUNTS_CORRECT=1` `CUSTOMER_NO_RAW_STATUS_KEY=1` `CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED=1` `MY_SERVICES_GROUP_TEST_EXIT=0` | DOM 缺「待维修」或「已取消」；`R3739P` 不在「进行中」或 `R3739C` 不在「已完成」；分组计数非 1/2/2；正文出现任一 raw status key；旧分组负例未丢行（判据不可假）；vitest 非 0；任一 token 不符 |
| R2 | fix commit 后干净工作树；Node 22；变更源文件 `frontend-mobile/src/pages/MyRepairs.jsx`；fresh `dist-h5`/`dist-weapp` 构建 | `bash scripts/verify-3739.sh r2`（移动端 ESLint JSON + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep） | `docs/evidence/3739/R2-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` / 后端测试作为行级命令；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3739`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 7 个 token；R2 5 个 token）。
- ID set：R1 tokens = `CUSTOMER_PENDING_REPAIR_VISIBLE`、`CUSTOMER_CANCELLED_VISIBLE`、`CUSTOMER_GROUPS_ASSIGNED`、`CUSTOMER_GROUP_COUNTS_CORRECT`、`CUSTOMER_NO_RAW_STATUS_KEY`、`CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED`、`MY_SERVICES_GROUP_TEST_EXIT`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`。
- language：中文文案逐字断言 `待维修`、`已取消`、`待我处理（1）`、`进行中（2）`、`已完成（2）`；禁止顾客列表正文出现 10 个英文 status key 文本（`pending_quote`、`pending_payment`、`paid`、`shipping`、`pending_repair`、`repairing`、`adjust_pending`、`done_repair`、`closed`、`cancelled`）。
- derived values：分组归属：`pending_repair`∈进行中、`cancelled`∈已完成；计数 `todo=1`（`pending_payment`）、`doing=2`（`pending_repair`+`repairing`）、`done=2`（`closed`+`cancelled`）；布尔 token 为 1/0；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 真实 `render(` 后先断言中文可见与分组顺序，再断言 raw key 不可见与旧分组负例；R2 ESLint 后 fresh build:h5 再 build:weapp 再 wxml 探针，任一失败该行失败。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3739` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。自检结论行必须全部为 OK/PASS，出现任一 FAIL/ERROR/MISMATCH/ANOMALY 结论则该行失败。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3739.sh r1` | `docs/evidence/3739/R1-customer-my-services-groups-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CUSTOMER_PENDING_REPAIR_VISIBLE=1` `CUSTOMER_CANCELLED_VISIBLE=1` `CUSTOMER_GROUPS_ASSIGNED=1` `CUSTOMER_GROUP_COUNTS_CORRECT=1` `CUSTOMER_NO_RAW_STATUS_KEY=1` `CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED=1` `MY_SERVICES_GROUP_TEST_EXIT=0` | 同左 | DOM 缺「待维修」或「已取消」；`R3739P`/`R3739C` 不在预期分组；分组计数非 1/2/2；出现任一 raw status key；旧分组负例未丢行；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3739.sh r2` | `docs/evidence/3739/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/构建非 0；`no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` / 后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3739/R1-customer-my-services-groups-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3739/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 顾客列表分组/标签/渲染 = `frontend-mobile/src/pages/MyRepairs.jsx:355-378,430-480`；② 服务单状态机与 RS-12 分组语义 = `docs/cases/repair-service.md:233-256,261-279`；③ 后端列表数据源 = `backend/main.go:855` + `backend/handlers/repair_service.go:683-716`（`ListMine` 按 `user_id` 返回，`status` 可选 csv 过滤）；④ 状态常量 = `backend/models/models.go:663-670`；⑤ 角色判定 = `frontend-mobile/src/utils/role.js:9-17` + 顾客 token 构造 `frontend-mobile/scripts/page-smoke/mock-platform.js:69-78`；⑥ 既有测试模式 = `frontend-mobile/scripts/page-smoke/repair-service-status-labels-3717.test.jsx`、`scroll-pagination-3372.test.jsx`；⑦ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`；⑧ 核心文档 = `docs/spec/ui/ui.md` §3.25 L3652-3667、`docs/cases/repair-service.md` RS-11/RS-12、`docs/spec/api/api.md`、`docs/cases/h5-weapp-differences.md`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-mobile/src/pages/MyRepairs.jsx`；`git grep -n 'svcGroups\|svcStatusLabels' origin/develop -- frontend-mobile/src/pages/MyRepairs.jsx`；若同区域已被他人改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/cases/repair-service.md` RS-12 已规定顾客列表按状态分组（进行中 / 待我处理 / 已完成）且拒绝报价后为「已取消」终态；`docs/spec/ui/ui.md` §3.25 已要求顾客 `/my-repairs` 仅渲染维修服务；`docs/spec/api/api.md` 不改契约；`docs/cases/h5-weapp-differences.md` 无需新增（共用 `.jsx`）；`README.md` 无相关描述。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services` | `backend/main.go:855`；`repairServiceHandler.ListMine` | 顾客「我的维修服务」列表渲染 fixture 驱动（`sort`/`page`/`page_size` 既有参数） |
| `GET /api/repair-requests` | `backend/main.go`；顾客历史维修工单列表 | `MyRepairs` 顾客挂载时并行请求的 legacy 列表，fixture 返回空列表 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3739/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行真实微信原生渲染，weapp 以 R2 fresh `build:weapp` + wxml 原生 HTML 探针兜底；jsdom 中 `MemoryRouter` 真实挂载 `MyRepairs` 覆盖组件渲染与分组过滤，但未覆盖真机滚动分页（由既有 `scroll-pagination-3372` 覆盖，本单不改分页）；mock fetch 的 fixture 走与真实接口一致的响应形状 `{code:20000,data:{list,total}}`。
- **数据初始化/执行顺序**：改 `MyRepairs.jsx` 的 `svcGroups` 匹配谓词 → 新增顾客态渲染测试 → 新增 `scripts/verify-3739.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3739.sh all` 生成 R1–R2 产物 → 生成 `docs/evidence/3739/plan.md` / `evidence.json` / `pre-ready-3739.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 `pending_repair` 归入顾客列表「进行中」组（`doing.match`），与 `paid`/`shipping`/`repairing`/`done_repair` 同组；不改组标签/顺序 | Architect（依据 RS-12 分组语义与 RS-11 `pending_repair` 处于员工代收→开始维修之间，`docs/cases/repair-service.md:252-253,276`） | 已锁定：R1 `CUSTOMER_PENDING_REPAIR_VISIBLE=1`、`CUSTOMER_GROUPS_ASSIGNED=1` | 无 |
| D2 `cancelled` 归入顾客列表「已完成」组（终态，`done.match` 含 `closed` 与 `cancelled`），状态标签继续显示「已取消」；不新增第四分组、不改 `done` 标签 | Architect（Issue 期望「已完成/已取消」终态展示；RS-12 三组固定 进行中 / 待我处理 / 已完成；#3717 已补 `cancelled:'已取消'`） | 已锁定：R1 `CUSTOMER_CANCELLED_VISIBLE=1`、`CUSTOMER_GROUP_COUNTS_CORRECT=1` | 无 |
| D3 不改 `svcStatusLabels` / `svcTodo` / 排序控件 / 分页 / `fetchMyServices` 请求参数 / 页面结构样式；不改任何样式 class（避免 weapp 禁区类） | Architect（Issue 范围与 #3717 D4 分工；`svcStatusLabels` 已在 #3717 补齐） | 已锁定：Out of Scope；R1 断言 raw key 不出现、其他状态文案不变；R2 构建绿色 | 无 |
| D4 不修改后端 handler/模型/迁移/API 契约；`GET /api/user/repair-services` 已按 `user_id` 返回全量并支持可选 `status` 过滤 | Architect（依据 F4 与 Input Truth handler 核对） | 已锁定：Out of Scope 明确；Files 不含后端文件；R2 仅移动端构建 | 无 |
| D5 证据形态：R1 用 vitest jsdom 真实 `render(`（顾客 token）断言分组/中文/无 raw key/旧分组负例；R2 用 ESLint + fresh build:h5/build:weapp + wxml 探针；不把 build 通过当作 UI 行证据 | Architect（依据 `verification-matrix.md` §2.2 / Evidence Types 与 #3717 先例） | 已锁定：R1 render tokens、R2 command tokens；Evidence Types 两行登记 | 无 |
| D6 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG` 对 `status:todo`/`followup:acceptance`/`frontend` 登记为流程/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D7 核心文档与跨端差异：`docs/cases/repair-service.md` RS-12 已规定分组语义与终态「已取消」，`docs/spec/ui/ui.md` §3.25 已规定顾客 `/my-repairs` 内容，`docs/spec/api/api.md` 无契约改动，`docs/cases/h5-weapp-differences.md` 无新增差异；不触发 `[Core Update Required]`；不改 `README.md` | Architect（依据 AGENTS `## Core Documents` 只读核对） | 已锁定：无 Core Update 章节；Out of Scope 列出不改文档 | 无 |
| D8 计划工作量：1 个移动端产品源文件（仅 `svcGroups` 两处匹配谓词）+ 1 个顾客态渲染测试 + 1 个证据 runner（2 行合同：render + 构建回归）+ 2 个证据产物 + plan/evidence/pre-ready；无迁移、无新增端点、无新增页面 | Architect（依据 `docs/ops/workload-sizing.md`） | 已在 `### Workload` 写入 `Size: S` | 无 |

## Out of Scope

- 不修改后端 handler/模型/数据库迁移/API 路由与响应契约（`GET /api/user/repair-services`、`GET /api/repair-requests` 均既有且不改）。
- 不修改 `MyRepairs.jsx` 的 `svcStatusLabels`、`svcTodo`、排序/分页/筛选控件、页面结构、样式/className、Tab 权限与 `repair_access` 门控；不新增顾客状态筛选 UI（RS-12 的「状态筛选」不属于本 Follow-up 的已观察缺陷，已有独立历史范围）。
- 不修改员工态 `staffServices` 列表、技师 `TechRepairSections`、详情页 `RepairServiceDetail.jsx` 或其他页面（#3717 已覆盖其状态标签映射）。
- 不修改 `docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/repair-service.md`、`docs/cases/h5-weapp-differences.md` 与 `README.md`（核心文档已一致，无 Core Update）。
- 不改变未知状态值的 fallback 表达式与文案框架；不新增通用 i18n 库或共享跨仓包。
- 不运行全量 `npm run smoke` / `go test ./...` 作为行级证据（由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测；不修改与本单无关的既有测试断言。

### Workload

- Size: S
- Basis: 1 个移动端产品源文件（`MyRepairs.jsx` 的 `svcGroups` 两处匹配谓词）+ 1 个顾客态渲染测试 + 1 个证据 runner（2 行合同：jsdom 渲染 + ESLint/双端构建）+ 2 个证据产物 + plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增页面、无样式改动
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/MyRepairs.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-my-list-groups-3739.test.jsx`
- `scripts/verify-3739.sh`

证据产物：

- `docs/evidence/3739/plan.md`
- `docs/evidence/3739/R1-customer-my-services-groups-render.txt`
- `docs/evidence/3739/R2-regression-build.txt`
- `docs/evidence/3739/evidence.json`
- `docs/evidence/3739/pre-ready-3739.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

