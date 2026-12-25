## Accepted Plan (Rev 1)

Issue: #3717 — [Follow-up of #3677][Bug][PC] 维修管理服务单已取消状态显示英文 cancelled（91C0AC）
Checks-Index: v1

Tags: bug, code:js, frontend, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,code:js,frontend,ui" --files "frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-pc/tests/repairServiceStatusLabels-3717.test.mjs,scripts/verify-3717-pc.mjs,frontend-mobile/src/pages/MyRepairs.jsx,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/scripts/page-smoke/repair-service-status-labels-3717.test.jsx,scripts/verify-3717.sh,docs/evidence/3717/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> `WARN:CHECK_UNKNOWN_TAG`：`status:todo` / `size:S` / `frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`node --test`、`vitest`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §3.24 L3607-3633（状态枚举渲染必须映射中文）与 §3.29 L4448-4469（PC 维修管理服务单列表/详情字段、状态筛选占位「全部状态」）、`docs/cases/repair-service.md` RS-11/RS-12（状态集含 `pending_repair` 与查询终态 `cancelled`=「已取消」）、`docs/spec/api/api.md` §7.15（`GET /api/admin/repair-services`、`GET /api/user/repair-services/:id`，不改契约）、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`。本单只补齐前端状态标签映射、颜色与覆盖审计测试，不改接口/模型/页面结构，未与核心文档冲突；Issue 正文无 `## Core Update` / `## 核心修改`，不触发 `[Core Update Required]`；`README.md` 无相关描述，无需同步；`docs/topics/iam/iam.md` 为外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 无需新增（两端均按同一状态集渲染中文，无新增可接受差异）。

## 现状与根因（只读核对，baseline `origin/develop` `3fb435d0e`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | PC 服务单列表与详情 Modal 状态 Tag 渲染 `svcStatusLabels[s.status] \|\| s.status` / `svcStatusLabels[rr.status] \|\| rr.status`；`svcStatusLabels` 缺 `cancelled` 与 `pending_repair`，两者回退英文 key | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:43-46,421,497` | Issue 直接现象：预生产 1.0.145 维修编码 `91C0AC`（顾客拒绝报价后取消）显示原始英文 `cancelled`，未显示「已取消」 |
| F2 | PC 状态筛选下拉由 `Object.entries(svcStatusLabels)` 生成，缺 `cancelled` / `pending_repair` 即缺「已取消」「待维修」筛选项 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:463` | 同一映射对象同时驱动列表/详情/筛选，补齐映射即覆盖三处 |
| F3 | PC `svcStatusColors` 同样缺 `cancelled` / `pending_repair`，Tag `color` 为 `undefined`（仅难看，但属同表完整性缺口） | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:61-65` | 需同步补色值，保持 `closed` 等既有颜色不变 |
| F4 | 服务单状态集（唯一权威）：`pending_quote` → `pending_payment` → `paid` → `shipping` →（`repairing` 或员工代收 `pending_repair` → `repairing`）→ `done_repair` → `closed`；加价分支 `adjust_pending`；拒绝报价终态 `cancelled`；共 10 项 | `docs/cases/repair-service.md:235`；`backend/models/models.go:663-670`（`RepairReqStatus*`）；`backend/handlers/repair_service.go` 与 `backend/handlers/repair_claim.go` 实际引用的 `models.RepairReqStatus*` 恰为上述 10 个常量值 | 当前 PC `svcStatusLabels` 仅 8 项，缺 `cancelled` 与 `pending_repair` |
| F5 | 移动端 `RepairServiceDetail.jsx` 已含完整 10 项（含 `pending_repair: '待维修'`、`cancelled: '已取消'`）；但同族映射表 `MyRepairs.jsx` 的 `svcStatusLabels`（员工本商户服务单列表与顾客列表均用）与 `TechRepairSections.jsx` 的 `svcStatusLabels`（技师工作台）仍缺 `cancelled` / `pending_repair`，同样 `\|\| rr.status` 回退英文 key | `frontend-mobile/src/pages/RepairServiceDetail.jsx:22-26`；`frontend-mobile/src/pages/MyRepairs.jsx:355-359,419,467`；`frontend-mobile/src/components/TechRepairSections.jsx:21-25,263` | 按 AGENTS「Check the Neighbors」同族补齐：`MyRepairs` 补 `pending_repair`/`cancelled`，`TechRepairSections` 补 `cancelled`；不改列表分组/筛选/页面结构（分组语义不在本单） |
| F6 | 现有 PC 测试 `frontend-pc/tests/repairTimelineLabels-3680.test.mjs` 只审计时间线 `record_type` 映射，无服务单状态映射审计；PC 真实 DOM 渲染沿用 `scripts/verify-3680-pc.mjs` 的 esbuild + headless Chromium 模式；移动端有 vitest jsdom `render(` 模式 | `frontend-pc/tests/repairTimelineLabels-3680.test.mjs`；`scripts/verify-3680-pc.mjs`；`frontend-mobile/scripts/page-smoke/*.test.jsx` | 缺状态标签映射覆盖审计与 PC 列表/详情/筛选渲染断言，导致 #3680 补齐时间线后状态标签仍漏映射 |
| F7 | 既有断言影响：仅向映射对象/SVG 无关对象新增 key 并补测试，不改变旧状态文案、fallback 行为、接口响应或页面交互 | `MerchantRepairList.jsx:43-46,61-65`；`MyRepairs.jsx:355-359`；`TechRepairSections.jsx:21-25` | 见「被翻转的既有断言」= 无 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. PC 维修管理服务单列表状态 Tag 不显示英文 `cancelled`，应显示「已取消」 | `MerchantRepairList.jsx` 的 `svcStatusLabels` 补 `cancelled: '已取消'`；R1 Chromium DOM 断言列表行 `91C0AC` 可见「已取消」且列表文本不含 `cancelled` |
| 2. PC 详情 Modal 状态 Tag 显示「已取消」 | 同一映射驱动详情 Modal `:497`；R1 DOM 点击 `91C0AC` 行「详情」断言 Modal 状态显示「已取消」且不含 `cancelled` |
| 3. 状态筛选下拉补充「已取消」选项 | 下拉由同一 `svcStatusLabels` 生成；R1 DOM 打开状态下拉断言存在选项「已取消」与「待维修」 |
| 4. 检查所有服务单状态均有中文映射，避免其他状态再回退英文 | 补齐 PC `svcStatusLabels` 缺的 `pending_repair: '待维修'`（与移动端同文案）及 `svcStatusColors` 缺的 `pending_repair: 'cyan'`、`cancelled: 'default'`；新增 `frontend-pc/tests/repairServiceStatusLabels-3717.test.mjs` 从 `models.go` 解析 `RepairReqStatus*` 常量值并扫描 `repair_service.go` + `repair_claim.go` 引用的常量得到后端服务单状态集合（精确 10 项），断言 PC `svcStatusLabels`/`svcStatusColors` 与移动端三处 `svcStatusLabels`（`MyRepairs`/`TechRepairSections`/`RepairServiceDetail`）全覆盖；文案非空含中文且 ≠key；可证伪负例删 `cancelled`/`pending_repair` 必判红 |
| 5. 同族路径（AGENTS Check the Neighbors）：移动端 `MyRepairs`/`TechRepairSections` 映射表同样缺状态 key | `MyRepairs.jsx` `svcStatusLabels` 补 `pending_repair: '待维修'`、`cancelled: '已取消'`；`TechRepairSections.jsx` `svcStatusLabels` 补 `cancelled: '已取消'`；R2 vitest jsdom 真实 `render(` 断言两组件对 `cancelled`/`pending_repair` 显示中文且无 raw key + Naive 负例 |
| 6. 回归：`91C0AC` 任意位置显示「已取消」，其他状态标签不变 | R1 Node 审计断言既有 8 项 PC 文案逐字保持（`pending_quote:'待报价'` 等）且后端 10 项全部覆盖；R1 DOM fixture 覆盖 10 种状态并断言其他 8 项中文可见、无任何英文 key 泄漏；R3 ESLint + PC/mobile fresh 构建 + wxml 原生 HTML 探针 |

## 1. 实现设计（实现前锁定）

### 1.1 PC 映射补齐（`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`）

- 保留现有 `const svcStatusLabels = { ... }` 与 `const svcStatusColors = { ... }` 结构、渲染表达式 `svcStatusLabels[s.status] || s.status` / `svcStatusLabels[rr.status] || rr.status` 与 fallback 语义不变。
- `svcStatusLabels` 补齐为 10 项（与 `docs/cases/repair-service.md` RS-11 状态集及移动端 `RepairServiceDetail.jsx` 文案逐字一致）：
  - `pending_quote: '待报价'`、`pending_payment: '待付款'`、`paid: '已支付·待寄出'`、`shipping: '寄送中'`、`pending_repair: '待维修'`、`repairing: '维修中'`、`adjust_pending: '加价待确认'`、`done_repair: '待发回'`、`closed: '已结算'`、`cancelled: '已取消'`。
- `svcStatusColors` 补齐为 10 项，既有 8 项颜色保持原值，新增：`pending_repair: 'cyan'`、`cancelled: 'default'`。
- 状态筛选 Select 仍由 `Object.entries(svcStatusLabels)` 生成，不新增第二份选项源；列表列、详情 Modal、筛选自动一致。

### 1.2 移动端同族映射补齐

- `frontend-mobile/src/pages/MyRepairs.jsx` 的 `svcStatusLabels` 补齐 `pending_repair: '待维修'`、`cancelled: '已取消'`（共 10 项）；不改 `svcTodo`、`svcGroups` 分组逻辑或页面结构。
- `frontend-mobile/src/components/TechRepairSections.jsx` 的 `svcStatusLabels` 补齐 `cancelled: '已取消'`（共 10 项）；不改分组、卡片样式或按钮。
- `frontend-mobile/src/pages/RepairServiceDetail.jsx` 已完整 10 项，不改。

### 1.3 测试与证据

- 新增 `frontend-pc/tests/repairServiceStatusLabels-3717.test.mjs`（`node --test`，无 DOM，导入 `node:test`/`assert`/`fs`/`path`）：
  - 解析 `backend/models/models.go` 中 `RepairReqStatus\w+ = "value"` 常量映射；扫描 `backend/handlers/repair_service.go` 与 `backend/handlers/repair_claim.go` 中引用的 `models.RepairReqStatus\w+`，得到后端服务单实际引用状态值集合；断言精确等于 10 项（`pending_quote`、`pending_payment`、`paid`、`shipping`、`pending_repair`、`repairing`、`adjust_pending`、`done_repair`、`closed`、`cancelled`）。
  - 从 4 个源文件解析 `svcStatusLabels` 对象（PC `MerchantRepairList.jsx`、mobile `MyRepairs.jsx`、mobile `TechRepairSections.jsx`、mobile `RepairServiceDetail.jsx`）和 PC `svcStatusColors` 对象为 Map；解析失败/空 map 必须失败。
  - 断言：① 4 个 `svcStatusLabels` 与 PC `svcStatusColors` 均覆盖后端 10 项（`BACKEND_STATUSES_COVERED_PC=1`、`BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS=1`、`BACKEND_STATUSES_COVERED_MOBILE_TECH=1`、`BACKEND_STATUSES_COVERED_MOBILE_DETAIL=1`）；② 4 个 map 的 `cancelled` 文案均为「已取消」（`REQUIRED_CANCELLED_LABELS=1`），PC/MyRepairs/Detail 的 `pending_repair` 文案均为「待维修」（`REQUIRED_PENDING_REPAIR_LABELS=1`）；③ 所有标签非空、含中文且值 ≠ key；④ PC 既有 8 项文案逐字不变（快照断言）；⑤ 可证伪负例：从 PC 映射副本删除 `cancelled` 后缺失检测返回非空并记录 `NEGATIVE_MISSING_STATUS_DETECTED=1`；同法删除 `pending_repair` 与 `svcStatusColors.cancelled` 也须被检出；⑥ 输出 `PC_STATUS_LABEL_AUDIT_EXIT=0`。
- 新增 `scripts/verify-3717-pc.mjs`（复用 `scripts/verify-3680-pc.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式；Chromium 缺失 exit 2 判 FAIL 不 SKIP）：
  - 打包真实 `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`；stub `GET /api/site-members/me` 返回商户管理员 `repair_access`（`tabs=['service','warranty']`，`service_scopes=['all']`，`work_scopes=['all']`，`default_tab='service'`）；stub `GET /api/admin/repair-services` 返回 10 条服务单（状态各覆盖 10 种，其中 `repair_code='91C0AC'` 的 `status='cancelled'`）；stub `GET /api/user/repair-services/:id` 返回 `91C0AC` 详情 `status='cancelled'`。
  - 通过 Tabs 进入服务单 Tab，断言列表行 `91C0AC` 文本含「已取消」、列表表格文本不含英文 `cancelled` 与其他 9 个 raw status key；全部 10 个中文状态文案可见（含「待维修」「已结算」等既有文案）；打开状态下拉断言选项含「已取消」「待维修」且共 10 个中文选项；点击 `91C0AC` 行「详情」打开 Modal 断言状态 Tag 文本含「已取消」且 Modal 文本不含 `cancelled`；runtime error 为 0。
  - 输出 token：`PC_STATUS_DOM_RENDER_EXIT=0`、`PC_DOM_CANCELLED_VISIBLE=1`、`PC_DOM_NO_RAW_CANCELLED=1`、`PC_DOM_FILTER_HAS_CANCELLED=1`、`PC_DOM_PENDING_REPAIR_VISIBLE=1`、`PC_DOM_OTHER_LABELS_VISIBLE=1`、`PC_STATUS_RENDER_FATAL=0`。
  - 负例承载：英文 key 缺失检测由 R1 Node 映射审计负例与 R2 mobile Naive 负例锁定。
- 新增 `frontend-mobile/scripts/page-smoke/repair-service-status-labels-3717.test.jsx`（vitest + jsdom + `@testing-library/react`：真实 `render(` + `screen` + `fireEvent`；stub 接口）：
  - MyRepairs 员工态 fixture：`GET /api/site-members/me` 返回 `tabs=['service']`、`service_scopes=['all']`、`default_service_scope='all'` 等合法 `repair_access`；`GET /api/admin/repair-services?scope=all` 返回两条服务单（`91C0AC` `cancelled`、`91C0AC2` `pending_repair`）；断言 DOM 可见「已取消」「待维修」，且 `screen.queryByText('cancelled')` / `screen.queryByText('pending_repair')` 为 null；
  - TechRepairSections fixture：stub `GET /api/repair-services?scope=mine` 返回 `cancelled` 与 `pending_repair` 行；断言 DOM 可见「已取消」「待维修」且无 raw key；
  - 可证伪负例：内联 `NaiveOldStatusBadge` 使用缺 `cancelled` 的旧映射渲染 `cancelled`，断言 DOM 出现英文 `cancelled`（证明检测有效）→ `MOBILE_NEGATIVE_RAW_STATUS_DETECTED=1`；
  - 记录 `MOBILE_CANCELLED_LABEL_VISIBLE=1`、`MOBILE_PENDING_REPAIR_LABEL_VISIBLE=1`、`MOBILE_TECH_CANCELLED_LABEL_VISIBLE=1`、`MOBILE_NO_RAW_STATUS_KEY=1`、`MOBILE_STATUS_TEST_EXIT=0`。
- 新增 `scripts/verify-3717.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3717`；末行 `verify_lib_finish 3717`；`dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3717` 与 `tmp`；支持 `r1`/`r2`/`r3`/`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3717/R*.txt`；Node 22/Chromium 缺失 exit 2 不得 PASS）：
  - `r1`：Node 22 执行 `cd frontend-pc && node --test tests/repairServiceStatusLabels-3717.test.mjs` + `node scripts/verify-3717-pc.mjs`，收集/校验 R1 token 写 `docs/evidence/3717/R1-pc-status-labels-render.txt`；
  - `r2`：Node 22 执行 `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-status-labels-3717.test.jsx`，收集/校验 R2 token 写 `docs/evidence/3717/R2-mobile-status-labels-render.txt`；
  - `r3`：Node 22：PC 变更源文件 `npx eslint src/pages/admin/repair/MerchantRepairList.jsx`（统计 `no-undef`）+ `npm run build`；移动端变更源文件 `npx eslint src/pages/MyRepairs.jsx src/components/TechRepairSections.jsx`（统计 `no-undef`）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数 0；写 `docs/evidence/3717/R3-regression-build.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3717/plan.md`（与本计划评论一致）、`docs/evidence/3717/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3717/pre-ready-3717.json`。

## 被翻转的既有断言（语义变更）

无。本单仅向后端已有服务单状态集补齐中文映射与颜色并新增测试，不改变既有状态文案、fallback 行为、接口响应或页面交互，旧测试断言保持成立。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC 服务单列表 `91C0AC` 状态显示英文 `cancelled` | 商户管理员打开 PC 维修管理 → 服务单 Tab | `MerchantRepairList.jsx:43-46` 的 `svcStatusLabels` 缺 `cancelled`，`:421` 回退英文 key | `frontend-pc/tests` 无服务单状态标签映射渲染/审计用例 | PC 详情 Modal `:497`、状态下拉 `:463`、`pending_repair` 同对象同样缺失 | 在 `svcStatusLabels` 补 `cancelled: '已取消'`（与移动端详情同文案） | R1 DOM 渲染断言 `91C0AC` 显示「已取消」且无 `cancelled`（修前必红） | R1 Chromium DOM 渲染 + R1 映射覆盖审计 |
| PC 服务单详情 Modal 状态 Tag 显示英文 `cancelled` | 打开 `91C0AC` 详情 Modal | 同上映射缺 key，`:497` 回退 `rr.status` | 无 PC 详情状态 Tag 渲染断言 | 列表列、筛选下拉 | 同 1.1 补 `cancelled: '已取消'` | R1 DOM 断言 Modal 状态含「已取消」且不含 `cancelled` | R1 渲染 + 后端状态集合覆盖测试 |
| PC 服务单状态筛选下拉无「已取消」选项 | 打开状态筛选 Select | `:463` 由 `Object.entries(svcStatusLabels)` 生成，缺映射即缺选项 | 无筛选选项断言 | 列表/详情共用同一 map | 同 1.1 补 key（单一选项源不改架构） | R1 DOM 断言下拉选项含「已取消」「待维修」 | R1 DOM 筛选选项断言 |
| PC 状态 Tag 显示英文 `pending_repair` | 员工代收货后服务单进入 `pending_repair`，商户管理员查看列表/详情 | `svcStatusLabels` 同时缺 `pending_repair`（移动端已有「待维修」） | 无全状态集覆盖审计 | `svcStatusColors` 同时缺 `pending_repair` | 补 `pending_repair: '待维修'` + 颜色 `cyan` | R1 Node 审计 `BACKEND_STATUSES_COVERED_PC=1`、DOM 断言「待维修」可见 | R1 映射覆盖审计扫描后端 10 状态 |
| PC 状态 Tag `color` 为 undefined（`cancelled`/`pending_repair`） | 列表/详情渲染新增状态 | `svcStatusColors` 未同步补齐 | 无颜色完整性断言 | 同对象 `svcStatusLabels` | 补 `cancelled: 'default'`、`pending_repair: 'cyan'` | R1 审计断言 PC colors 覆盖全部 10 项、负例删色值判红 | R1 映射+颜色覆盖审计 |
| 移动端 `MyRepairs` 服务单列表显示英文 `cancelled`/`pending_repair` | 员工/顾客在移动端查看服务单列表 | `MyRepairs.jsx:355-359` `svcStatusLabels` 缺两 key，`:419/:467` 回退英文 | 移动端无服务单状态标签渲染断言 | `TechRepairSections.jsx:21-25` 同表缺 `cancelled` | 两处映射补齐（与详情一致中文） | R2 vitest jsdom 断言「已取消」「待维修」可见且无 raw key | R2 移动端渲染测试 |
| 移动端 `TechRepairSections` 卡片状态显示英文 `cancelled` | 技师工作台卡片含 `cancelled` 记录 | `TechRepairSections.jsx:21-25` 缺 `cancelled` | 无技师工作台标签映射断言 | `MyRepairs`/PC 同表 | 补 `cancelled: '已取消'` | R2 断言技师组件「已取消」可见、无 `cancelled` | R2 渲染测试 |
| 后端新增服务单状态后前端映射再次漏配 | 未来修改 `repair_service.go`/`models.go` 引入新状态 | 映射表手工维护、无后端状态集合对照测试 | 无扫描 `models.RepairReqStatus*` 引用与前端口径对照的测试 | PC 与移动端三套独立映射表 | 新增 `repairServiceStatusLabels-3717.test.mjs` 扫描后端状态集合对照 4 个映射 + PC 颜色 | R1 审计 10/10 覆盖；负例删 `cancelled`/`pending_repair` 判红 | 后端状态覆盖审计测试纳入 R1 合同 |
| PC/移动端映射改动引入构建或 weapp 标签回归 | 修改 PC 页面与移动端共享 `.jsx` 后构建 | 无构建/lint 证据无法发现语法/未定义变量/weapp 原生标签回归 | 旧计划仅跑单测不跑 build | PC 与移动端共用规则/构建链 | 仅改映射对象，不新增原生 HTML/路由/结构；R3 跑 ESLint 与双端构建 + wxml 探针 | R3 `PC_ESLINT_UNDEF=0`、`PC_BUILD_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | R3 回归与构建合同行 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 服务单 10 种状态映射/颜色全覆盖（含 `cancelled`/`pending_repair`）+ 列表/详情/筛选 Chromium DOM 渲染 + 可证伪缺失负例 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/tests/repairServiceStatusLabels-3717.test.mjs`、`scripts/verify-3717-pc.mjs` | `bash scripts/verify-3717.sh r1`（Node 22 `node --test` 源码状态映射审计 + esbuild 打包真实 `MerchantRepairList.jsx` + headless Chromium DOM 渲染 `GET /api/site-members/me`/`GET /api/admin/repair-services`/`GET /api/user/repair-services/:id`） | 商户管理员权限；服务单列表 10 条覆盖 10 状态（`91C0AC`=`cancelled`）；详情 `91C0AC`=`cancelled`；负例映射副本缺 `cancelled`/`pending_repair` | PC 浏览器（Chromium DOM 渲染）+ Node 映射审计 | 列表行 `91C0AC` 显示「已取消」且表格无 raw status key；详情 Modal 状态 Tag 显示「已取消」且无 `cancelled`；状态下拉选项含「已取消」「待维修」共 10 项；其他 9 项中文文案可见且不变；后端 10 状态被 PC 标签/颜色与移动端三处映射全覆盖；负例缺失被审计检出；`PC_STATUS_RENDER_FATAL=0` | `bash scripts/verify-3717.sh r1` → `docs/evidence/3717/R1-pc-status-labels-render.txt` |
| R2 移动端 `MyRepairs` / `TechRepairSections` 状态映射补齐并渲染验证（含 `cancelled`/`pending_repair`） | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-status-labels-3717.test.jsx` | `bash scripts/verify-3717.sh r2`（Node 22 vitest jsdom 真实 `render(` + `screen` + `fireEvent` 渲染 `MyRepairs` 与 `TechRepairSections`，stub 接口） | 员工 token；`MyRepairs` 服务单列表含 `91C0AC`（`cancelled`）与 `pending_repair` 行；技师工作台含 `cancelled`/`pending_repair` 行；负例 Naive 旧映射渲染 `cancelled` | mobile H5 + weapp 共享 `.jsx`（jsdom 渲染） | 两组件 DOM 均可见「已取消」「待维修」，不出现英文 `cancelled`/`pending_repair`；Naive 缺映射负例输出英文 `cancelled` 被判红；`MOBILE_STATUS_TEST_EXIT=0` | `bash scripts/verify-3717.sh r2` → `docs/evidence/3717/R2-mobile-status-labels-render.txt` |
| R3 源码回归与构建：PC/移动端变更源文件 ESLint（`no-undef=0`）、PC `npm run build`、移动端 fresh `build:h5`/`build:weapp` 与 wxml 原生标签探针 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`scripts/verify-3717.sh` | `bash scripts/verify-3717.sh r3`（Node 22：PC ESLint + `npm run build`；移动端 ESLint + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；PC/mobile 依赖可用 | PC 构建产物 + mobile H5/weapp 构建产物 | `PC_ESLINT_EXIT=0`、`PC_ESLINT_UNDEF=0`、`PC_BUILD_EXIT=0`、`MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | `bash scripts/verify-3717.sh r3` → `docs/evidence/3717/R3-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | Node 状态映射覆盖审计 + Chromium DOM 真实渲染 `MerchantRepairList` 列表/详情 Modal/筛选下拉 + 可证伪缺失负例 |
| R2 | render | vitest jsdom 真实 `render(` + `screen` + `fireEvent` 渲染 `MyRepairs`/`TechRepairSections` 中文标签 + Naive 负例 |
| R3 | command | ESLint 变更源文件 + PC/mobile fresh 构建 + wxml 原生标签探针（无 UI 行为断言，由 R1/R2 承担） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 真实 `MerchantRepairList.jsx` + `backend/models/models.go`/`repair_service.go`/`repair_claim.go`/移动端 3 份映射源码；PC DOM fixture：`repair_access` 商户管理员、列表 10 条服务单覆盖 10 状态（`91C0AC`=`cancelled`）、详情 `91C0AC`=`cancelled`；Node 审计负例：PC 映射副本删除 `cancelled`/`pending_repair`/颜色 | `bash scripts/verify-3717.sh r1`（`node --test tests/repairServiceStatusLabels-3717.test.mjs` + `node scripts/verify-3717-pc.mjs`；Chromium 打开 `/repair/requests?tab=service` → 服务单 Tab → 行「详情」Modal + 状态筛选 Select） | `docs/evidence/3717/R1-pc-status-labels-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`PC_STATUS_LABEL_AUDIT_EXIT=0` `BACKEND_STATUSES_COVERED_PC=1` `BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS=1` `BACKEND_STATUSES_COVERED_MOBILE_TECH=1` `BACKEND_STATUSES_COVERED_MOBILE_DETAIL=1` `REQUIRED_CANCELLED_LABELS=1` `REQUIRED_PENDING_REPAIR_LABELS=1` `NEGATIVE_MISSING_STATUS_DETECTED=1` `PC_STATUS_DOM_RENDER_EXIT=0` `PC_DOM_CANCELLED_VISIBLE=1` `PC_DOM_NO_RAW_CANCELLED=1` `PC_DOM_FILTER_HAS_CANCELLED=1` `PC_DOM_PENDING_REPAIR_VISIBLE=1` `PC_DOM_OTHER_LABELS_VISIBLE=1` `PC_STATUS_RENDER_FATAL=0` | 列表/详情/下拉缺「已取消」或「待维修」；表格/Modal 文本出现 `cancelled` 或任一 raw status key；其他状态文案变化；后端 10 状态未被任一映射/PC 颜色覆盖；负例副本缺 key/颜色未被审计判红；Chromium 缺失（exit 2 不得 SKIP）；Node 审计非 0；任一 token 不符 |
| R2 | `MyRepairs` 员工态 fixture：`repair_access` service/all，列表含 `91C0AC`（`cancelled`）与 `pending_repair` 行；`TechRepairSections` fixture：`GET /api/repair-services?scope=mine` 返回 `cancelled`/`pending_repair` 行；内联 `NaiveOldStatusBadge` 缺 `cancelled` 映射负例 | `bash scripts/verify-3717.sh r2`（`vitest run --config vitest.config.js scripts/page-smoke/repair-service-status-labels-3717.test.jsx`；真实 `render(` `MyRepairs` 与 `TechRepairSections`） | `docs/evidence/3717/R2-mobile-status-labels-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_STATUS_TEST_EXIT=0` `MOBILE_CANCELLED_LABEL_VISIBLE=1` `MOBILE_PENDING_REPAIR_LABEL_VISIBLE=1` `MOBILE_TECH_CANCELLED_LABEL_VISIBLE=1` `MOBILE_NO_RAW_STATUS_KEY=1` `MOBILE_NEGATIVE_RAW_STATUS_DETECTED=1` | 移动端 DOM 未显示「已取消」或「待维修」或出现英文 `cancelled`/`pending_repair`；Naive 负例未输出英文 `cancelled`（判据不可假）；vitest 非 0；任一 token 不符 |
| R3 | fix commit 后干净工作树；Node 22；变更源文件 `MerchantRepairList.jsx`、`MyRepairs.jsx`、`TechRepairSections.jsx`；PC `dist` 与 mobile `dist-h5`/`dist-weapp` fresh 构建 | `bash scripts/verify-3717.sh r3`（PC ESLint + `npm run build`；mobile ESLint + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep） | `docs/evidence/3717/R3-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` / 全量后端测试作为行级命令（由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3717`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 15 个 token；R2 6 个 token；R3 8 个 token）。
- ID set：R1 tokens = `PC_STATUS_LABEL_AUDIT_EXIT`、`BACKEND_STATUSES_COVERED_PC`、`BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS`、`BACKEND_STATUSES_COVERED_MOBILE_TECH`、`BACKEND_STATUSES_COVERED_MOBILE_DETAIL`、`REQUIRED_CANCELLED_LABELS`、`REQUIRED_PENDING_REPAIR_LABELS`、`NEGATIVE_MISSING_STATUS_DETECTED`、`PC_STATUS_DOM_RENDER_EXIT`、`PC_DOM_CANCELLED_VISIBLE`、`PC_DOM_NO_RAW_CANCELLED`、`PC_DOM_FILTER_HAS_CANCELLED`、`PC_DOM_PENDING_REPAIR_VISIBLE`、`PC_DOM_OTHER_LABELS_VISIBLE`、`PC_STATUS_RENDER_FATAL`；R2 tokens = `MOBILE_STATUS_TEST_EXIT`、`MOBILE_CANCELLED_LABEL_VISIBLE`、`MOBILE_PENDING_REPAIR_LABEL_VISIBLE`、`MOBILE_TECH_CANCELLED_LABEL_VISIBLE`、`MOBILE_NO_RAW_STATUS_KEY`、`MOBILE_NEGATIVE_RAW_STATUS_DETECTED`；R3 tokens = `PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_BUILD_EXIT`、`MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`。
- language：中文文案逐字断言 `待报价`、`待付款`、`已支付·待寄出`、`寄送中`、`待维修`、`维修中`、`加价待确认`、`待发回`、`已结算`、`已取消`；禁止出现 10 个英文 status key 文本（`pending_quote`、`pending_payment`、`paid`、`shipping`、`pending_repair`、`repairing`、`adjust_pending`、`done_repair`、`closed`、`cancelled`）。
- derived values：后端服务单状态集合由 `models.go` 常量 + `repair_service.go`/`repair_claim.go` 引用精确推导为 10 项；4 个前端映射表覆盖 10/10；PC 颜色表覆盖 10/10；布尔 token 为 1/0；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 先执行 Node 审计后执行 Chromium DOM 渲染，任一失败该行失败；R2 真实 `render(` 后断言中文可见与 raw key 不可见成对成立；PC 与移动端各自独立 artifact。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3717` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3717.sh r1` | `docs/evidence/3717/R1-pc-status-labels-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_STATUS_LABEL_AUDIT_EXIT=0` `BACKEND_STATUSES_COVERED_PC=1` `BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS=1` `BACKEND_STATUSES_COVERED_MOBILE_TECH=1` `BACKEND_STATUSES_COVERED_MOBILE_DETAIL=1` `REQUIRED_CANCELLED_LABELS=1` `REQUIRED_PENDING_REPAIR_LABELS=1` `NEGATIVE_MISSING_STATUS_DETECTED=1` `PC_STATUS_DOM_RENDER_EXIT=0` `PC_DOM_CANCELLED_VISIBLE=1` `PC_DOM_NO_RAW_CANCELLED=1` `PC_DOM_FILTER_HAS_CANCELLED=1` `PC_DOM_PENDING_REPAIR_VISIBLE=1` `PC_DOM_OTHER_LABELS_VISIBLE=1` `PC_STATUS_RENDER_FATAL=0` | 同左 | 列表/详情/下拉缺「已取消」或「待维修」；出现英文 `cancelled` 或任一 raw status key；其他状态文案变化；后端 10 状态未被任一映射/PC 颜色覆盖；负例缺 key/颜色审计未判红；Chromium 被当作 SKIP；Node 审计非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3717.sh r2` | `docs/evidence/3717/R2-mobile-status-labels-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_STATUS_TEST_EXIT=0` `MOBILE_CANCELLED_LABEL_VISIBLE=1` `MOBILE_PENDING_REPAIR_LABEL_VISIBLE=1` `MOBILE_TECH_CANCELLED_LABEL_VISIBLE=1` `MOBILE_NO_RAW_STATUS_KEY=1` `MOBILE_NEGATIVE_RAW_STATUS_DETECTED=1` | 同左 | 移动端 DOM 未显示「已取消」或「待维修」或出现英文 `cancelled`/`pending_repair`；Naive 负例未输出英文 `cancelled`；vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3717.sh r3` | `docs/evidence/3717/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/构建非 0；`no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` / 全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3717/R1-pc-status-labels-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3717/R2-mobile-status-labels-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3717/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① PC 服务单映射/颜色/渲染/筛选 = `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:43-46,61-65,421,463,497`；② 移动端同族映射 = `frontend-mobile/src/pages/MyRepairs.jsx:355-359`、`frontend-mobile/src/components/TechRepairSections.jsx:21-25`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:22-26`；③ 服务单状态集权威 = `backend/models/models.go:663-670`（`RepairReqStatus*` 常量，服务单 6 个专属值）+ `backend/handlers/repair_service.go` 与 `backend/handlers/repair_claim.go` 实际引用的 10 个常量值 + `docs/cases/repair-service.md:233-256` RS-11 状态机；④ PC 列表入口 = `GET /api/admin/repair-services`（`backend/main.go:494`，`ListMerchantRepairServices`）；⑤ 详情入口 = `GET /api/user/repair-services/:id`（`backend/main.go:856`，`repairServiceHandler.Get`）；⑥ 权限上下文入口 = `GET /api/site-members/me`（`backend/main.go` 注册，`repair_access` 唯一能力来源）；⑦ 本地化规范 = `docs/spec/ui/ui.md:3607-3633`（状态枚举值必须渲染中文）与 §3.29 L4448-4469；⑧ 既有测试/渲染模式 = `frontend-pc/tests/repairTimelineLabels-3680.test.mjs`、`scripts/verify-3680-pc.mjs`、`frontend-mobile/scripts/page-smoke/*.test.jsx`；⑨ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-mobile/src/pages/MyRepairs.jsx frontend-mobile/src/components/TechRepairSections.jsx`；`git grep -n 'svcStatusLabels\|svcStatusColors' origin/develop -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-mobile/src/pages/MyRepairs.jsx frontend-mobile/src/components/TechRepairSections.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx`；若同区域已被他人改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md` §3.24/§3.29 已规定状态枚举中文映射与筛选「全部状态」；`docs/cases/repair-service.md` RS-11/RS-12 已定义 `pending_repair`/`cancelled`（「已取消」）；`docs/spec/api/api.md` 不改契约；`docs/cases/h5-weapp-differences.md` 无需新增（两端均按同一状态集渲染中文）；`README.md` 无相关描述。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/site-members/me` | `backend/main.go`；`site-members/me` handler | 渲染 fixture 的 `repair_access` 能力来源 |
| `GET /api/admin/repair-services` | `backend/main.go:494`；`ListMerchantRepairServices` | PC 服务单列表（含状态筛选 `status`）渲染 fixture 驱动 |
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`repairServiceHandler.Get` | 服务单详情 Modal 渲染 fixture 驱动 |
| `GET /api/repair-services` | `backend/main.go`；技师任务列表 handler | 移动端 `TechRepairSections` 渲染 fixture 驱动 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3717/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`node --test`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：`node --test` 状态集合推导靠源码正则解析 `models.go` 常量与 handler 引用（当前 `repair_service.go` + `repair_claim.go` 引用恰为 10 个服务单状态，动态拼接状态不在当前代码中），由 R1 Chromium DOM 渲染兜底；Chromium 缺失时 runner 判 FAIL exit 2 不得 SKIP；jsdom/Chromium 不执行真实微信原生渲染，weapp 以 R3 fresh `build:weapp` + wxml 原生 HTML 探针兜底；真实真机/预生产 1.0.145+ 复测归人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序**：改 PC `MerchantRepairList.jsx` 映射/颜色与移动端 `MyRepairs.jsx`/`TechRepairSections.jsx` 映射 → 新增 PC 映射审计测试与 Chromium 渲染脚本、移动端渲染测试 → 新增 `scripts/verify-3717.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3717.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3717/plan.md` / `evidence.json` / `pre-ready-3717.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 PC `svcStatusLabels` 补齐 `pending_repair: '待维修'`、`cancelled: '已取消'`（共 10 项，与移动端详情及 `docs/cases/repair-service.md` 同文案），既有 8 项文案与 fallback 表达式保持不变 | Architect（依据 Issue 期望 1/3 与 `RepairServiceDetail.jsx:22-26`、`docs/spec/ui/ui.md:3607-3633`） | 已锁定：R1 `REQUIRED_CANCELLED_LABELS=1`、`REQUIRED_PENDING_REPAIR_LABELS=1`、`PC_DOM_OTHER_LABELS_VISIBLE=1` | 无 |
| D2 PC `svcStatusColors` 同表补齐 `pending_repair: 'cyan'`、`cancelled: 'default'`，既有 8 项颜色不变 | Architect（依据 `MerchantRepairList.jsx:61-65` 同表完整性） | 已锁定：R1 `BACKEND_STATUSES_COVERED_PC=1` 含颜色覆盖断言、负例删色值判红 | 无 |
| D3 状态筛选下拉继续由 `Object.entries(svcStatusLabels)` 单一源生成，不另建选项数组；补齐映射即补「已取消」「待维修」选项 | Architect（依据 `MerchantRepairList.jsx:463` 既有实现） | 已锁定：R1 `PC_DOM_FILTER_HAS_CANCELLED=1` | 无 |
| D4 移动端同族映射补齐：`MyRepairs.jsx` 补 `pending_repair`/`cancelled`；`TechRepairSections.jsx` 补 `cancelled`；不改 `svcGroups`/`svcTodo`/页面结构与分组归属 | Architect（依据 AGENTS Check the Neighbors 与 F5；分组语义属既有行为，不在本单） | 已锁定：R2 `MOBILE_CANCELLED_LABEL_VISIBLE=1`、`MOBILE_PENDING_REPAIR_LABEL_VISIBLE=1`、`MOBILE_TECH_CANCELLED_LABEL_VISIBLE=1` | 无 |
| D5 不修改后端 handler/模型/迁移/API 契约与响应结构；仅前端映射、颜色与测试；`GET /api/admin/repair-services` 的 `status` 过滤已支持任意 csv 状态（`repair_service_admin_2129.go:47-48`） | Architect（依据 Issue 根因限定 `frontend-pc` 映射与 F4） | 已锁定：Out of Scope 明确；Files 不含后端文件；R3 仅前端构建 | 无 |
| D6 证据形态：PC 用 `node --test` 状态映射覆盖审计 + Chromium DOM 真实渲染（列表/详情/筛选）；移动端用 vitest jsdom `render(` 真实渲染；R3 用 ESLint + PC/mobile fresh 构建 + wxml 探针；不把 build 通过当作 UI 行唯一证据 | Architect（依据 `verification-matrix.md` §2.2 / Evidence Types 与 3680 先例） | 已锁定：R1 render tokens、R2 render tokens、R3 build tokens；Evidence Types 三行登记 | 无 |
| D7 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG` 对 `status:todo`/`size:S`/`frontend` 登记为流程/规模/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D8 计划工作量：原 Issue `size:S` 标签不改变评估口径；本单含 PC 映射/颜色 + 2 个移动端映射文件 + 2 个渲染/审计测试 + 1 个 PC Chromium 渲染脚本 + 1 个证据 runner（3 行合同：PC DOM + 审计、移动端 render、ESLint/双端构建）+ 3 个证据产物，Workload 按 rubric 标 M，`accept` 以 `workload-label.sh` 更新 `size:*` | Architect（依据 `docs/ops/workload-sizing.md`） | 已在 `### Workload` 写入 `Size: M` | 无 |
| D9 核心文档与跨端差异：`docs/spec/ui/ui.md` 已要求状态枚举中文映射，`docs/spec/api/api.md` 无契约改动，`docs/cases/h5-weapp-differences.md` 无新增差异；不触发 `[Core Update Required]`；不改 `README.md` 与 `docs/cases/repair-service.md` | Architect（依据 AGENTS `## Core Documents` 只读核对） | 已锁定：无 Core Update 章节；Out of Scope 列出不改文档 | 无 |

## Out of Scope

- 不修改后端 handler/模型/数据库迁移/API 路由与响应契约（`GET /api/admin/repair-services`、`GET /api/user/repair-services/:id`、`GET /api/site-members/me`、`GET /api/repair-services` 均既有；`status` csv 过滤已存在）。
- 不修改 PC 服务单列表列/详情 Modal 布局、筛选器结构、转派、支付汇总、时间线（时间线映射已由 #3680 覆盖）、照片解析、评价展示；不修改 `WarrantyList` 工单状态映射（工单状态集独立且未使用 `cancelled`）。
- 不修改移动端 `MyRepairs.jsx` 的 `svcGroups` 分组归属/排序/筛选与 `TechRepairSections.jsx` 的分组/卡片结构/按钮逻辑（本单只补状态标签映射，避免夹带产品分组变更）。
- 不修改移动端 `RepairServiceDetail.jsx`（已完整 10 项映射）。
- 不改变 PC/移动端未知状态值的 fallback 表达式与文案框架；不新增通用 i18n 库或共享跨仓包。
- 不修改核心文档（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` 等）与 `README.md` / `docs/cases/repair-service.md`。
- 不运行全量 `npm run smoke` / `go test ./...` 作为行级证据（由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测（accept 后人工验收另走清单）；不修改与本单无关的既有测试断言。

### Workload

- Size: M
- Basis: 3 个产品源文件（PC `MerchantRepairList.jsx` 标签+颜色补齐；移动端 `MyRepairs.jsx`/`TechRepairSections.jsx` 同族映射补齐）+ 2 个新渲染/审计测试 + 1 个 PC Chromium 渲染脚本 + 1 个证据 runner（3 行合同：PC DOM + 审计、移动端 render、ESLint/双端构建）+ 3 个证据产物 + plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/tests/repairServiceStatusLabels-3717.test.mjs`
- `scripts/verify-3717-pc.mjs`
- `frontend-mobile/src/pages/MyRepairs.jsx`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-status-labels-3717.test.jsx`
- `scripts/verify-3717.sh`

证据产物：

- `docs/evidence/3717/plan.md`
- `docs/evidence/3717/R1-pc-status-labels-render.txt`
- `docs/evidence/3717/R2-mobile-status-labels-render.txt`
- `docs/evidence/3717/R3-regression-build.txt`
- `docs/evidence/3717/evidence.json`
- `docs/evidence/3717/pre-ready-3717.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

