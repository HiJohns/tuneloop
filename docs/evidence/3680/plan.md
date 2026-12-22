## Accepted Plan (Rev 1)

Issue: #3680 — [Bug][PC] 维修管理服务单详情时间线：received_by_tech 等 record_type 未本地化
Checks-Index: v1

Tags: bug, code:js, frontend, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,code:js,frontend,ui" --files "frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,frontend-pc/tests/repairTimelineLabels-3680.test.mjs,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx,scripts/verify-3680-pc.mjs,scripts/verify-3680.sh,docs/evidence/3680/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> `WARN:CHECK_UNKNOWN_TAG`：`status:todo` / `size:S` / `frontend` 为流程/规模/宽泛标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、API 路径、迁移、前端交互等由本文只读核对与 R1–R3 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`node --test`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md`（L3611 状态枚举值必须渲染为中文；§3.25 L3607-3633 维修服务页组时间线与 PC 后台）、`docs/spec/api/api.md` §7.15（`GET /api/user/repair-services/:id` 返回 `timeline[].record_type`，不改契约）、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`。本单只补齐前端时间线索中文映射与审计测试，不改接口/模型/页面结构，未与核心文档冲突；Issue 正文无 `## Core Update` / `## 核心修改`，不触发 `[Core Update Required]`；`README.md` 无相关描述，无需同步；`docs/cases/repair-service.md` 非核心文档且无需改动。

## 现状与根因（只读核对，baseline `origin/develop` `6bd782e16`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | PC 服务单详情「状态时间线」使用本地 `svcTimelineLabels` 映射 `record_type`，缺失时直接渲染英文 key：`{svcTimelineLabels[t.record_type] \|\| t.record_type}` | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:34-41`、`:510` | Issue 直接现象 `[12月21日 09:07] received_by_tech — 维修师确认收货（拍照留档）`；当前映射只有 16 项，缺 5 项 |
| F2 | PC `svcTimelineLabels` 缺少的后端实际产生类型：`received_by_tech`（维修师收货）、`received_by_staff`（网点代收货）、`repair_started`（开始维修）、`quote_declined`（拒绝报价）、`payment_timeout`（支付超时关闭，历史记录兼容） | PC 映射 `MerchantRepairList.jsx:34-41`；移动端已有同语义映射 `frontend-mobile/src/pages/RepairServiceDetail.jsx:35-44`（#2116 / #2093 / #2094） | 后端 `appendRepairServiceTimeline` 实际写入前 4 项；`payment_timeout` 为 #2094 历史记录类型，移动端映射已保留 |
| F3 | 后端维修服务时间线所有写入点：`appendRepairServiceTimeline`（18 处调用）+ `appendRepairServiceTimelineWithPhotos`（`repair_completed`）+ `wechatpay_callback.go` 3 处（`adjust_paid` / `shortfall_paid` / `paid`）；其中 `Receive` 的 `timelineType` 变量值为 `received_by_staff` / `received_by_tech` | `backend/handlers/repair_service.go:334,344,594,906,1036,1130,1179,1247,1298,1373,1408,1462,1613,1618,1637,1642,1711,1753,1803,1990,2086`；`backend/handlers/wechatpay_callback.go:366,380,383` | 后端共产生 20 个 distinct `record_type`：`created`、`technician_selected`、`reassigned`、`quoted`、`quote_accepted`、`quote_declined`、`shipped`、`received_by_staff`、`received_by_tech`、`repair_started`、`leg_fee`、`adjust_requested`、`adjust_accepted`、`adjust_declined`、`adjust_paid`、`repair_completed`、`shortfall_paid`、`settled`、`reviewed`、`paid` |
| F4 | 移动端 `timelineLabels` 已含本单 5 项 + `payment_timeout`，但缺后端 `Reassign`（#2229）产生的 `reassigned`（PC 映射有），属同表同缺陷；移动端渲染同样 `timelineLabels[entry.record_type] \|\| entry.record_type` | `frontend-mobile/src/pages/RepairServiceDetail.jsx:35-44`、`:1067`；后端 `Reassign` 写 `reassigned` 于 `repair_service.go:1036` | 按 AGENTS「Check the Neighbors」一并补齐 `reassigned: '转派'`，使 PC / 移动端映射覆盖后端完整集合（含历史 `payment_timeout` 共 21 项） |
| F5 | 详情数据来源：PC 服务单列表走 `GET /api/admin/repair-services`，详情 Modal 走 `GET /api/user/repair-services/:id`（`timeline[]` 已返回记录，含 `record_type`/`comment`/`photos`）；后端不改 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:366,385`；`backend/main.go:494,856`；`backend/handlers/repair_service.go:785` | 纯前端展示映射缺陷，无需后端/迁移/API 变更 |
| F6 | 现有 PC 测试 `frontend-pc/tests/*.test.mjs` 均为 `node --test`（无 jsdom/vitest，无 timeline label 渲染断言）；PC 真实 DOM 渲染沿用 `scripts/verify-3673-pc.mjs` 的 esbuild + headless Chromium 模式；移动端有 vitest jsdom `render(` 模式 | `frontend-pc/tests/repairAccess-3656.test.mjs`；`scripts/verify-3673-pc.mjs`；`frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx`；`frontend-mobile/scripts/page-smoke/repair-service-detail-3657.test.jsx` | 需补映射覆盖审计（扫描后端全部 `appendRepairServiceTimeline*` 类型）与 PC DOM 渲染、移动端 `reassigned` 渲染测试；测试盲区导致缺映射落库 |
| F7 | 既有断言影响：仅向映射对象新增 key，不改变旧类型文案与 fallback 行为，无需翻转既有断言 | `MerchantRepairList.jsx:34-41`；`RepairServiceDetail.jsx:35-44` | 见「被翻转的既有断言」= 无 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. **`received_by_tech` 未本地化**，直接暴露内部 `record_type` | PC `MerchantRepairList.jsx` 的 `svcTimelineLabels` 补 `received_by_tech: '维修师收货'`（与移动端一致）；R1 DOM 断言渲染中文「维修师收货」且不出现英文 `received_by_tech` |
| 2. **补齐 5 项缺失映射**（`received_by_tech` / `received_by_staff` / `repair_started` / `quote_declined` / `payment_timeout`） | 同对象补齐：`received_by_staff: '网点代收货'`、`repair_started: '开始维修'`、`quote_declined: '拒绝报价'`、`payment_timeout: '支付超时关闭'`；移动端同表补 `reassigned: '转派'`；R1 断言 5 项中文文案全部可见 + 无 `payment_timeout` / `quote_declined` 等英文 key；R2 断言移动端「转派」可见且无 `reassigned` |
| 3. **核查后端所有 `appendRepairServiceTimeline` 产生的 `record_type` 是否全部有映射，避免再出现英文 key** | 新增 `frontend-pc/tests/repairTimelineLabels-3680.test.mjs`：只读扫描 `backend/handlers/repair_service.go` + `backend/handlers/wechatpay_callback.go` 的 `appendRepairServiceTimeline*` 第 4 参数 literal 与 `timelineType` 赋值，得到后端完整类型集合（20 项）；断言 PC 与移动端映射均覆盖该集合（+ 历史 `payment_timeout` 共 21 项）、每个文案非空且含中文、标签≠key；带可证伪负例（移除 `received_by_tech` 必须被审计判红） |
| 4. **补渲染测试覆盖 `received_by_tech` / `received_by_staff` / `repair_started` 等时间线记录** | 新增 `scripts/verify-3680-pc.mjs`：esbuild 打包真实 `MerchantRepairList.jsx` + headless Chromium 打开服务单详情 Modal，fixture timeline 覆盖全部 21 种 `record_type`，断言中文文案可见且 Modal 内无任何英文 `record_type`；新增移动端 `repair-service-timeline-labels-3680.test.jsx`（vitest jsdom 真实 `render(` + `screen` + `fireEvent`）覆盖 `reassigned`；R1/R2 产出独立平台证据 |

## 1. 实现设计（实现前锁定）

### 1.1 PC 时间线映射（`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`）

- 保留现有 `const svcTimelineLabels = { ... }` 结构（不新建抽象层、不改 `:510` 渲染表达式 `svcTimelineLabels[t.record_type] || t.record_type` 与 fallback 语义），在对象中补齐缺失 key（与移动端文案逐字一致）：
  - `quote_declined: '拒绝报价'`
  - `received_by_tech: '维修师收货'`
  - `received_by_staff: '网点代收货'`
  - `repair_started: '开始维修'`
  - `payment_timeout: '支付超时关闭'`（#2094 历史记录兼容）
- 最终对象覆盖 21 项（F3 的 20 个后端类型 + `payment_timeout`）：`created`、`technician_selected`、`reassigned`、`quoted`、`quote_accepted`、`quote_declined`、`paid`、`shipped`、`received_by_staff`、`received_by_tech`、`repair_started`、`leg_fee`、`adjust_requested`、`adjust_accepted`、`adjust_declined`、`adjust_paid`、`repair_completed`、`shortfall_paid`、`settled`、`reviewed`、`payment_timeout`。
- 不修改 Modal 布局、照片解析、评价、筛选、列表或转派逻辑。

### 1.2 移动端同表补齐（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

- 在 `timelineLabels` 补 `reassigned: '转派'`（与 PC 文案一致），其余 20 项保持原样；渲染表达式 `:1067` 不变。
- 仅改共用 `.jsx` 数据映射，不新增/修改 Taro 控件、不新增原生 HTML 标签、不改路由或薄壳。

### 1.3 测试与证据

- 新增 `frontend-pc/tests/repairTimelineLabels-3680.test.mjs`（`node --test`，无 DOM，导入 `node:test`/`assert`/`fs`/`path`）：
  - 从 `MerchantRepairList.jsx` 源码解析 `svcTimelineLabels` 对象体（缺失则失败），从 `RepairServiceDetail.jsx` 解析 `timelineLabels` 对象体（缺失则失败）；解析为 `Map<string,string>`。
  - 从 `backend/handlers/repair_service.go` 与 `backend/handlers/wechatpay_callback.go` 提取 `appendRepairServiceTimeline(...)` / `appendRepairServiceTimelineWithPhotos(...)` 的第 4 个实参（字符串 literal），加上 `timelineType` 赋值 literal（`received_by_staff` / `received_by_tech`），得到后端 `record_type` 集合（非空，至少 20 项）。
  - 断言：① 后端每个类型在 PC 映射与移动端映射中均存在（`BACKEND_TYPES_COVERED_PC=1`、`BACKEND_TYPES_COVERED_MOBILE=1`）；② PC 必含 5 项 issue 文案（`REQUIRED_FIVE_LABELS_PC=1`）；③ PC 与移动端所有映射值非空且含中文字符、值不等于 key；④ 可证伪负例：从 PC 映射副本删除 `received_by_tech` 后，同一 `missingRecordTypes` 检查必须返回非空并记录 `NEGATIVE_MISSING_LABEL_DETECTED=1`；⑤ 断言测试执行成功输出 `PC_LABEL_AUDIT_EXIT=0`。
- 新增 `scripts/verify-3680-pc.mjs`（复用 `scripts/verify-3673-pc.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式；Chromium 缺失 exit 2 判 FAIL 不 SKIP）：
  - 打包真实 `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`，stub 列表 GET 接口返回一条服务单 `pc-3680`、stub 详情 GET 接口返回 `timeline` 含全部 21 种 `record_type` 记录（comments 均不含英文 key 文本，确保无 raw key 漏网），商户管理员 localStorage 权限态；
  - 通过 Tabs 点击「服务单」→ 行「详情」打开 Modal，收集 `.ant-modal-wrap` 文本与 runtime error；
  - 断言：中文文案 `创建维修单`、`选择维修师`、`转派`、`维修师报价`、`接受报价`、`拒绝报价`、`支付成功`、`乐器寄出`、`网点代收货`、`维修师收货`、`开始维修`、`分段物流费登记`、`维修师发起加价`、`同意加价`、`拒绝加价`、`补差价到账`、`完成修理`、`补缴到账`、`发回结算`、`提交评价`、`支付超时关闭` 均在 Modal 文本中；英文 key 集合（21 个 record_type 原文）均不在 Modal 文本中；runtime error 为 0；
  - 负例承载：英文 key 缺失检测由 R1 的 Node 映射审计负例（`NEGATIVE_MISSING_LABEL_DETECTED=1`）与 R2 移动端 Naive 负例分别锁定；本脚本输出 `PC_DOM_RENDER_EXIT=0`、`PC_DOM_REQUIRED_LABELS_VISIBLE=1`、`PC_DOM_NO_RAW_RECORD_TYPE=1`、`PC_RENDER_FATAL=0`。
- 新增 `frontend-mobile/scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx`（vitest + jsdom + `@testing-library/react`：真实 `render(` + `screen` + `fireEvent`；stub 详情 GET 接口返回 timeline 含 `reassigned` 及其他代表性记录；`makeToken()` 员工 token；`MemoryRouter` 路由 `/repair-service-detail?order_id=r-3680`）：
  - 断言 DOM 可见 `转派`、`维修师收货`、`网点代收货`、`开始维修`、`拒绝报价`、`支付超时关闭` 等中文文案且 `screen.queryByText('reassigned')` 为 null；记录 `MOBILE_REASSIGNED_LABEL_VISIBLE=1`、`MOBILE_NO_RAW_RECORD_TYPE=1`；
  - 可证伪负例：内联 `NaiveOldTimeline` 使用缺 `reassigned` 的映射渲染一条 `reassigned` 记录，断言 DOM 出现英文 `reassigned`（证明检测有效）→ `MOBILE_NEGATIVE_RAW_LABEL_DETECTED=1`；
  - 测试通过输出 `MOBILE_LABEL_TEST_EXIT=0`。
- 新增 `scripts/verify-3680.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3680`；末行 `verify_lib_finish 3680`；`dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3680` 与 `tmp`；支持 `r1`/`r2`/`r3`/`all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物仅写 `docs/evidence/3680/R*.txt`；Node 22/Chromium 缺失 exit 2 不得 PASS）：
  - `r1`：Node 22 执行 `cd frontend-pc && node --test tests/repairTimelineLabels-3680.test.mjs` + `node scripts/verify-3680-pc.mjs`（从仓库根运行 Chromium 渲染），收集/校验 R1 token 写 `docs/evidence/3680/R1-pc-timeline-labels-render.txt`；
  - `r2`：Node 22 执行 `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx`，收集/校验 R2 token 写 `docs/evidence/3680/R2-mobile-reassigned-label-render.txt`；
  - `r3`：Node 22：PC 变更源文件 `npx eslint src/pages/admin/repair/MerchantRepairList.jsx`（统计 `no-undef`）+ `npm run build`；移动端变更源文件 `npx eslint src/pages/RepairServiceDetail.jsx`（统计 `no-undef`）+ fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生 HTML 探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 计数 0；写 `docs/evidence/3680/R3-regression-build.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3680/plan.md`（与本计划评论一致）、`docs/evidence/3680/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3680/pre-ready-3680.json`。

## 被翻转的既有断言（语义变更）

无。本单仅向后端已有类型补齐中文映射并新增测试，不改变既有类型的文案、`record_type` fallback 行为、接口响应或页面交互，旧测试断言保持成立。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC 服务单详情时间线出现 `[时间] received_by_tech — 维修师确认收货（拍照留档）` | 打开维修服务单详情 Modal，时间线含 `received_by_tech` | `MerchantRepairList.jsx:34-41` 的 `svcTimelineLabels` 缺该 key，`:510` 回退到英文 key | `frontend-pc/tests` 无时间线标签渲染用例；既有 #3673 只覆盖照片 | `received_by_staff`、`repair_started`、`quote_declined`、`payment_timeout` 同对象同样缺失 | 在 `svcTimelineLabels` 补齐 key（与移动端同文案） | R1 DOM 渲染断言显示「维修师收货」且无 `received_by_tech`（修前必红） | R1 Chromium DOM 渲染 + R1 映射覆盖审计 |
| PC 时间线出现 `received_by_staff`（网点代收货记录） | 网点员工代收货后打开详情 | 同上映射缺 key | 无 PC 时间线渲染断言 | 同对象其他后端类型 | 同 1.1 补 `received_by_staff: '网点代收货'` | R1 DOM 断言「网点代收货」可见且无 `received_by_staff` | R1 渲染 + 后端类型覆盖测试 |
| PC 时间线出现 `repair_started`（开始维修记录） | 维修师开始维修后打开详情 | 同上映射缺 key | 无 PC 时间线渲染断言 | 同对象其他后端类型 | 同 1.1 补 `repair_started: '开始维修'` | R1 DOM 断言「开始维修」可见且无 `repair_started` | R1 渲染 + 后端类型覆盖测试 |
| PC 时间线出现 `quote_declined`（拒绝报价记录） | 顾客拒绝报价后打开详情 | 同上映射缺 key | 无 PC 时间线渲染断言 | 同对象其他后端类型 | 同 1.1 补 `quote_declined: '拒绝报价'` | R1 DOM 断言「拒绝报价」可见且无 `quote_declined` | R1 渲染 + 后端类型覆盖测试 |
| PC 时间线出现 `payment_timeout`（历史超时关闭记录） | 历史记录含 #2094 `payment_timeout`，打开详情 | 同上映射缺 key；移动端已保留该历史映射 | 无 PC 历史记录渲染断言 | 移动端映射已有，PC 遗漏 | 同 1.1 补 `payment_timeout: '支付超时关闭'` | R1 DOM 断言「支付超时关闭」可见且无 `payment_timeout` | R1 渲染 + 文案含中文断言 |
| 后端新增 `appendRepairServiceTimeline` 类型后某端再次漏映射 | 未来修改 `repair_service.go`/`wechatpay_callback.go` 写入新 `record_type` | 映射表手工维护、无后端类型对照测试 | 无扫描 `appendRepairServiceTimeline*` 实参的测试 | PC 与移动端两套独立映射 | 新增 `repairTimelineLabels-3680.test.mjs` 扫描后端调用点对照两端映射 | R1 `BACKEND_TYPES_COVERED_PC=1`/`MOBILE=1`；负例缺 `received_by_tech` 判红 | 后端类型覆盖审计测试纳入 R1 合同 |
| 移动端详情时间线出现英文 `reassigned`（#2229 转派记录） | 网点管理员转派后，移动端打开同一服务单详情 | `RepairServiceDetail.jsx:35-44` 的 `timelineLabels` 缺 #2229 新增的 `reassigned` | 移动端既有时间线测试只覆盖照片/#3657 角色，无标签映射断言 | PC 已有 `reassigned: '转派'`，移动端遗漏 | 移动端补 `reassigned: '转派'` | R2 vitest 渲染断言「转派」可见且无 `reassigned`；负例缺映射判红 | R2 渲染测试 + R1 后端类型覆盖审计（移动端） |
| PC 修改影响构建或 PC 旧功能回归 / 移动端加映射影响双端构建 | 修改 PC 页面与移动端共享 `.jsx` 后构建/回归 | 无构建/lint 证据则无法发现语法/未定义变量/weapp 标签回归 | 旧计划仅跑单测不跑 build | PC 与移动端共用规则/构建链 | 仅改映射对象，不引入原生 HTML/路由变更；R3 跑 ESLint 与双端构建 | R3 `PC_ESLINT_UNDEF=0`、`PC_BUILD_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | R3 回归与构建合同行 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 服务单详情时间线 21 种 `record_type` 全部本地化 + 后端全部 `appendRepairServiceTimeline*` 产出的类型在 PC/移动端映射均覆盖 + 可证伪缺失负例 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-pc/tests/repairTimelineLabels-3680.test.mjs`、`scripts/verify-3680-pc.mjs` | `bash scripts/verify-3680.sh r1`（Node 22 `node --test` 源码映射覆盖审计 + esbuild 打包真实 `MerchantRepairList.jsx` + headless Chromium DOM 渲染 `GET /api/admin/repair-services`/`GET /api/user/repair-services/:id` 详情 Modal） | 商户管理员权限；服务单 `pc-3680` 详情 timeline 含全部 21 种 `record_type`（含 `received_by_tech`/`received_by_staff`/`repair_started`/`quote_declined`/`payment_timeout`）；负面 fixture 缺 `received_by_tech` | PC 浏览器（Chromium DOM 渲染）+ Node 映射审计 | Modal 中 21 个中文文案全部可见（含「维修师收货」「网点代收货」「开始维修」「拒绝报价」「支付超时关闭」），Modal 文本不含任何英文 `record_type` key；后端 20 类型在 PC 与移动端映射均覆盖；负例缺映射被审计检出；`PC_RENDER_FATAL=0` | `bash scripts/verify-3680.sh r1` → `docs/evidence/3680/R1-pc-timeline-labels-render.txt` |
| R2 移动端 `timelineLabels` 补 `reassigned: '转派'` 并渲染验证 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx` | `bash scripts/verify-3680.sh r2`（Node 22 vitest jsdom 真实 `render(` + `screen` + `fireEvent` 渲染 `RepairServiceDetail`，stub 详情接口） | 员工 token（`makeToken()`）；timeline 含 `reassigned` 及 `received_by_tech`/`received_by_staff`/`repair_started`/`quote_declined`/`payment_timeout`；负例 Naive 缺映射片段渲染英文 key | mobile H5 + weapp 共享 `.jsx`（jsdom 渲染） | DOM 出现「转派」及上述中文文案，不出现英文 `reassigned`；Naive 缺映射负例输出英文 `reassigned` 被判红；`MOBILE_LABEL_TEST_EXIT=0` | `bash scripts/verify-3680.sh r2` → `docs/evidence/3680/R2-mobile-reassigned-label-render.txt` |
| R3 源码回归与构建：PC/移动端变更源文件 ESLint（`no-undef=0`）、PC `npm run build`、移动端 fresh `build:h5`/`build:weapp` 与 wxml 原生标签探针 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`scripts/verify-3680.sh` | `bash scripts/verify-3680.sh r3`（Node 22：PC ESLint + `npm run build`；移动端 ESLint + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；PC/mobile 依赖可用 | PC 构建产物 + mobile H5/weapp 构建产物 | `PC_ESLINT_EXIT=0`、`PC_ESLINT_UNDEF=0`、`PC_BUILD_EXIT=0`、`MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0` | `bash scripts/verify-3680.sh r3` → `docs/evidence/3680/R3-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | Chromium DOM 真实渲染 `MerchantRepairList` 详情 Modal 断言 21 个中文文案与无英文 key + Node 映射覆盖审计 + 可证伪缺失负例 |
| R2 | render | vitest jsdom 真实 `render(` + `screen` + `fireEvent` 断言移动端「转派」可见、无 `reassigned` + Naive 负例 |
| R3 | command | ESLint 变更源文件 + PC/mobile fresh 构建 + wxml 原生标签探针（无 UI 行为断言，由 R1/R2 承担） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 真实 `MerchantRepairList.jsx` 源码 + 后端 `repair_service.go`/`wechatpay_callback.go`；PC DOM fixture：服务单 `pc-3680` 列表 + 详情 `timeline` 含 21 条记录（评论不含英文 key 文本），商户管理员 localStorage 权限；Node 审计负例：PC 映射副本删除 `received_by_tech` | `bash scripts/verify-3680.sh r1`（`node --test tests/repairTimelineLabels-3680.test.mjs` + `node scripts/verify-3680-pc.mjs`；Chromium 打开 `/repair/requests?tab=service` → 服务单 Tab → 行「详情」Modal） | `docs/evidence/3680/R1-pc-timeline-labels-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`PC_LABEL_AUDIT_EXIT=0` `BACKEND_TYPES_COVERED_PC=1` `BACKEND_TYPES_COVERED_MOBILE=1` `REQUIRED_FIVE_LABELS_PC=1` `NEGATIVE_MISSING_LABEL_DETECTED=1` `PC_DOM_RENDER_EXIT=0` `PC_DOM_REQUIRED_LABELS_VISIBLE=1` `PC_DOM_NO_RAW_RECORD_TYPE=1` `PC_RENDER_FATAL=0` | Modal 缺任一中文文案；Modal 文本出现任一英文 `record_type`（如 `received_by_tech`/`received_by_staff`/`repair_started`/`quote_declined`/`payment_timeout`）；后端类型未被 PC 或移动端映射覆盖；审计对负例副本未判红；Chromium 缺失（exit 2 不得 SKIP）；Node 审计非 0；任一 token 不符 |
| R2 | `RepairServiceDetail` 夹具：员工 token；详情 GET 接口返回 timeline 含 `reassigned` 与 `received_by_tech`/`received_by_staff`/`repair_started`/`quote_declined`/`payment_timeout` 记录；内联 `NaiveOldTimeline` 缺 `reassigned` 映射负例 | `bash scripts/verify-3680.sh r2`（`vitest run --config vitest.config.js scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx`；真实 `render(` `RepairServiceDetail` in `MemoryRouter`） | `docs/evidence/3680/R2-mobile-reassigned-label-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_LABEL_TEST_EXIT=0` `MOBILE_REASSIGNED_LABEL_VISIBLE=1` `MOBILE_NO_RAW_RECORD_TYPE=1` `MOBILE_NEGATIVE_RAW_LABEL_DETECTED=1` | DOM 未显示「转派」或显示英文 `reassigned`；其他中文标签缺失；Naive 缺映射负例未输出英文 key（判据不可假）；vitest 非 0；任一 token 不符 |
| R3 | fix commit 后干净工作树；Node 22；变更源文件 `MerchantRepairList.jsx`、`RepairServiceDetail.jsx`；PC `dist` 与 mobile `dist-h5`/`dist-weapp` fresh 构建 | `bash scripts/verify-3680.sh r3`（PC ESLint + `npm run build`；mobile ESLint + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep） | `docs/evidence/3680/R3-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/构建非 0；ESLint `no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` / 全量后端测试作为行级命令（由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3680`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 9 个 token；R2 4 个 token；R3 8 个 token）。
- ID set：R1 tokens = `PC_LABEL_AUDIT_EXIT`、`BACKEND_TYPES_COVERED_PC`、`BACKEND_TYPES_COVERED_MOBILE`、`REQUIRED_FIVE_LABELS_PC`、`NEGATIVE_MISSING_LABEL_DETECTED`、`PC_DOM_RENDER_EXIT`、`PC_DOM_REQUIRED_LABELS_VISIBLE`、`PC_DOM_NO_RAW_RECORD_TYPE`、`PC_RENDER_FATAL`；R2 tokens = `MOBILE_LABEL_TEST_EXIT`、`MOBILE_REASSIGNED_LABEL_VISIBLE`、`MOBILE_NO_RAW_RECORD_TYPE`、`MOBILE_NEGATIVE_RAW_LABEL_DETECTED`；R3 tokens = `PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_BUILD_EXIT`、`MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`。
- language：中文文案逐字断言 `创建维修单`、`选择维修师`、`转派`、`维修师报价`、`接受报价`、`拒绝报价`、`支付成功`、`乐器寄出`、`网点代收货`、`维修师收货`、`开始维修`、`分段物流费登记`、`维修师发起加价`、`同意加价`、`拒绝加价`、`补差价到账`、`完成修理`、`补缴到账`、`发回结算`、`提交评价`、`支付超时关闭`；禁止出现英文 key 文本。
- derived values：后端类型集合精确为 20 项（`created`…`paid`），映射表覆盖后端 20 项 + 历史 `payment_timeout` = 21 项；布尔 token 为 1/0；`*_EXIT=0`、`ESLINT_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 先执行 Node 审计后执行 Chromium DOM 渲染，任一失败该行失败；R2 真实 `render(` 后断言中文可见与 `reassigned` 不可见成对成立；PC 与移动端各自独立 artifact。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3680` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3680.sh r1` | `docs/evidence/3680/R1-pc-timeline-labels-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_LABEL_AUDIT_EXIT=0` `BACKEND_TYPES_COVERED_PC=1` `BACKEND_TYPES_COVERED_MOBILE=1` `REQUIRED_FIVE_LABELS_PC=1` `NEGATIVE_MISSING_LABEL_DETECTED=1` `PC_DOM_RENDER_EXIT=0` `PC_DOM_REQUIRED_LABELS_VISIBLE=1` `PC_DOM_NO_RAW_RECORD_TYPE=1` `PC_RENDER_FATAL=0` | 同左 | Modal 缺中文文案或出现英文 `record_type`；后端类型未被 PC/移动端映射覆盖；负例缺 `received_by_tech` 审计未判红；Chromium 被当作 SKIP；Node 审计非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3680.sh r2` | `docs/evidence/3680/R2-mobile-reassigned-label-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_LABEL_TEST_EXIT=0` `MOBILE_REASSIGNED_LABEL_VISIBLE=1` `MOBILE_NO_RAW_RECORD_TYPE=1` `MOBILE_NEGATIVE_RAW_LABEL_DETECTED=1` | 同左 | 移动端 DOM 未显示「转派」或出现英文 `reassigned`；其他中文文案缺失；Naive 负例未输出英文 key；vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3680.sh r3` | `docs/evidence/3680/R3-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/构建非 0；`no-undef>0`；`dist-weapp` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` / 全量后端测试作为行级命令 → 不允许（由批次 gate 承担）；任一 token 不符 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3680/R1-pc-timeline-labels-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3680/R2-mobile-reassigned-label-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3680/R3-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① PC 时间线映射与渲染 = `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:34-41,510`；② 移动端映射与渲染 = `frontend-mobile/src/pages/RepairServiceDetail.jsx:35-44,1067`；③ 后端 `record_type` 产生点 = `backend/handlers/repair_service.go`（`appendRepairServiceTimeline` / `appendRepairServiceTimelineWithPhotos` 与 `Receive` 的 `timelineType`）与 `backend/handlers/wechatpay_callback.go:366,380,383`；④ 时间线读取入口 = `GET /api/user/repair-services/:id`（`backend/main.go:856`，`repairServiceHandler.Get` 于 `repair_service.go:684,785` 返回 `timeline`）；⑤ PC 列表入口 = `GET /api/admin/repair-services`（`backend/main.go:494`）；⑥ UI 规范 = `docs/spec/ui/ui.md:3611`（英文枚举值渲染必须映射中文）与 §3.25 L3607-3633；⑦ 时间线文档 = `docs/spec/api/api.md:5018,5024,5246`（`record_type` 仅返回，不改契约）；⑧ 既有渲染测试模式 = `scripts/verify-3673-pc.mjs`（PC esbuild+Chromium）与 `frontend-mobile/scripts/page-smoke/repair-service-complete-photo-3673.test.jsx` / `repair-service-detail-3657.test.jsx`（vitest jsdom `render(`）；⑨ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx`；`git grep -n 'svcTimelineLabels\|timelineLabels\|appendRepairServiceTimeline' origin/develop -- frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx frontend-mobile/src/pages/RepairServiceDetail.jsx backend/handlers/repair_service.go backend/handlers/wechatpay_callback.go`；若同区域已被他人改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **文档差异**：`docs/spec/ui/ui.md:3611` 已规定英文枚举值渲染必须中文映射，§3.25 已定义维修服务时间线与 PC 后台详情，与本单一致；`docs/spec/api/api.md` 仅描述 `record_type` 返回字段，无需修改；`docs/cases/h5-weapp-differences.md` 无需新增（两端口径均为中文映射，无新增可接受差异）；`docs/cases/repair-service.md` 非核心文档，不改；`README.md` 无相关描述，无需同步。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/repair-services` | `backend/main.go:494`；`ListMerchantRepairServices` | PC 服务单列表（渲染证据 fixture 驱动） |
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`repairServiceHandler.Get` | 服务单详情/timeline 读取（PC 与移动端渲染 fixture 驱动） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3680/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划端点引用均可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`node --test`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：`node --test` 映射审计靠源码正则识别调用实参与变量赋值（覆盖 F3 全部调用点，动态拼接类型不在当前代码中），由 R1 Chromium DOM 渲染兜底；Chromium 缺失时 runner 判 FAIL exit 2 不得 SKIP；jsdom/Chromium 不执行真实微信原生渲染，weapp 以 R3 fresh `build:weapp` + wxml 原生 HTML 探针兜底；真实真机/预生产复测归人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序**：改 PC `MerchantRepairList.jsx` 映射与移动端 `RepairServiceDetail.jsx` 映射 → 新增 PC 映射审计测试与 Chromium 渲染脚本、移动端渲染测试 → 新增 `scripts/verify-3680.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3680.sh all` 生成 R1–R3 产物 → 生成 `docs/evidence/3680/plan.md` / `evidence.json` / `pre-ready-3680.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 PC `svcTimelineLabels` 补齐 5 项：`quote_declined: '拒绝报价'`、`received_by_tech: '维修师收货'`、`received_by_staff: '网点代收货'`、`repair_started: '开始维修'`、`payment_timeout: '支付超时关闭'`；保留现有 16 项文案与 fallback 表达式不变；总覆盖 21 项（后端 20 类型 + 历史 `payment_timeout`） | Architect（依据 Issue 期望 1 与移动端同文案 `RepairServiceDetail.jsx:35-44`、`docs/spec/ui/ui.md:3611`） | 已锁定：R1 `REQUIRED_FIVE_LABELS_PC=1`、`PC_DOM_REQUIRED_LABELS_VISIBLE=1`、`PC_DOM_NO_RAW_RECORD_TYPE=1` | 无 |
| D2 移动端补 `reassigned: '转派'`（同表同缺陷，按 AGENTS Check the Neighbors）；不改移动端其他 20 项文案、渲染表达式或页面结构 | Architect（依据 `repair_service.go:1036` 与 `RepairServiceDetail.jsx:35-44` 映射缺口） | 已锁定：R2 `MOBILE_REASSIGNED_LABEL_VISIBLE=1`、`MOBILE_NO_RAW_RECORD_TYPE=1`；R1 `BACKEND_TYPES_COVERED_MOBILE=1` | 无 |
| D3 不改变未知 `record_type` 的 fallback 行为（仍显示原 key）；以「后端产生类型集合全覆盖」审计测试防止已知类型再漏映射，不新增全局映射框架 | Architect（依据最小修复与 Issue「避免再出现英文 key」） | 已锁定：R1 `BACKEND_TYPES_COVERED_PC=1`、`BACKEND_TYPES_COVERED_MOBILE=1`、`NEGATIVE_MISSING_LABEL_DETECTED=1` | 无 |
| D4 不修改后端 handler/模型/迁移/API 契约与响应结构；仅前端映射与测试（列表/详情端点均为既有消费） | Architect（依据 Issue 根因限定 `frontend-pc` 映射与 F5） | 已锁定：Out of Scope 明确；Files 不含后端文件；R3 仅前端构建 | 无 |
| D5 证据形态：PC 用 `node --test` 映射覆盖审计 + Chromium DOM 真实渲染；移动端用 vitest jsdom `render(` 真实渲染；R3 用 ESLint + PC/mobile fresh 构建 + wxml 探针；不把 build 通过当作 UI 行唯一证据 | Architect（依据 Issue「补渲染测试」与 `verification-matrix.md` §2.2 / Evidence Types） | 已锁定：R1 render tokens、R2 render tokens、R3 build tokens；Evidence Types 三行登记 | 无 |
| D6 核心文档与跨端差异：`docs/spec/ui/ui.md` 已要求中文映射，`docs/spec/api/api.md` 无契约改动，`docs/cases/h5-weapp-differences.md` 无新增差异；不触发 `[Core Update Required]`；不改 `README.md` 与 `docs/cases/repair-service.md` | Architect（依据 AGENTS `## Core Documents` 只读核对） | 已锁定：无 Core Update 章节；Out of Scope 列出不改文档 | 无 |
| D7 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG` 对 `status:todo`/`size:S`/`frontend` 登记为流程/规模/宽泛标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D8 计划工作量：原 Issue `size:S` 标签不改变评估口径；本单实际含 PC/移动端映射、2 个渲染/审计测试、3 行合同与 3 份证据产物，Workload 按 rubric 标 M，`accept` 以 `workload-label.sh` 更新 `size:*` | Architect（依据 `docs/ops/workload-sizing.md`） | 已在 `### Workload` 写入 `Size: M` | 无 |

## Out of Scope

- 不修改后端 handler/模型/数据库迁移/API 路由与响应契约（`GET /api/admin/repair-services`、`GET /api/user/repair-services/:id` 均既有）。
- 不修改既有 `repair_request_records` 非服务单 legacy 流程（warranty）由 `createRepairRecord` 写入的类型（`progress`、`quote_submitted`、`transit_processed`、`received`、`transit_relayed`、`receipt_confirmed`、`completed`、`return_shipped`、`requoted`、`requote_rejected`）；本单只覆盖维修服务单 `appendRepairServiceTimeline*` 类型 + 历史 `payment_timeout`。
- 不改变 PC/移动端未知 `record_type` 的 fallback 表达式与文案框架；不新增通用 i18n 库或共享跨仓包。
- 不修改 `MerchantRepairList.jsx` 的列表、筛选、转派、照片解析、评价展示与 Modal 布局；不修改 `RepairServiceDetail.jsx` 的其它控件、路由、导航或薄壳。
- 不修改核心文档（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` 等）与 `README.md` / `docs/cases/repair-service.md`。
- 不运行全量 `npm run smoke` / `go test ./...` 作为行级证据（由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测（accept 后人工验收另走清单）；不修改与本单无关的既有测试断言。

### Workload

- Size: M
- Basis: 2 个产品源文件（PC `MerchantRepairList.jsx` 映射补齐 + 移动端 `RepairServiceDetail.jsx` 补 `reassigned`）+ 2 个新渲染/审计测试 + 1 个 PC Chromium 渲染脚本 + 1 个证据 runner（3 行合同：PC DOM + 审计、移动端 render、ESLint/双端构建）+ 3 个证据产物 + plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-pc/tests/repairTimelineLabels-3680.test.mjs`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-timeline-labels-3680.test.jsx`
- `scripts/verify-3680-pc.mjs`
- `scripts/verify-3680.sh`

证据产物：

- `docs/evidence/3680/plan.md`
- `docs/evidence/3680/R1-pc-timeline-labels-render.txt`
- `docs/evidence/3680/R2-mobile-reassigned-label-render.txt`
- `docs/evidence/3680/R3-regression-build.txt`
- `docs/evidence/3680/evidence.json`
- `docs/evidence/3680/pre-ready-3680.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

