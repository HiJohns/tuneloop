## Accepted Plan (Rev 1)

Issue: #3689 — [UX][H5/weapp] 维修服务详情「返回维修列表」按钮被试奏视频挤到费用明细前且灰底不显眼，应置顶/更明显
Checks-Index: v1

Tags: enhancement, status:todo, size:S, code:js, frontend, ui

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S" --files "frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx,frontend-mobile/scripts/page-smoke/repair-service-return-entry-3689.test.jsx,scripts/verify-3689.sh,docs/evidence/3689/plan.md,docs/evidence/3689/R1-mobile-return-entry-render.txt,docs/evidence/3689/R2-regression-build.txt,docs/evidence/3689/evidence.json,docs/evidence/3689/pre-ready-3689.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG`：`enhancement` / `status:todo` / `size:S` 为类型/流程/规模标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（核心文档、迁移、前端诊断、跨端差异等由本文只读核对与 R1–R2 证据覆盖）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`go`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §3.25（维修服务页组说明；当前未定义「返回维修列表」入口的具体位置/样式，本单只调整既有入口位置与视觉，不产生语义冲突）、`docs/spec/api/api.md` §7.15.3（详情接口契约不变）、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`、`docs/cases/repair-service.md`。Issue 正文无 `## Core Update` / `## 核心修改`，且任务目标与核心文档无冲突，不触发 `[Core Update Required]`；`docs/cases/h5-weapp-differences.md` 无需新增条目（H5/weapp 共用同一 `.jsx`，按钮均置于页面内容区最顶部即基础信息卡之前；H5 仍保留既有页头返回箭头/标题，weapp 仍用原生导航栏，无新增可接受差异）；`README.md` 无相关描述，无需同步；`docs/topics/iam/iam.md` 为外部 symlink 不改。

## 0. 现状与根因（只读核对，baseline `origin/develop` `a9afc7c09`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 「返回维修列表」入口位于「基础信息」Card **之后**、「费用明细」Card **之前**；基础信息卡内含描述、照片与 `Video height: 200` 试奏视频 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:506-544`（Card `:507-537`，视频 `:527-533`，入口 `:539-544`，费用明细 `:546`） | Issue 直接现象：有试奏视频时入口被 200px 视频推离首屏，用户以为没有入口 |
| F2 | 入口使用 `btnSecondaryStyle`（`#F4F4F5` 灰底 + `#3F3F46` 灰字），与页面底色 `#FDFBF7` 对比弱、不显眼 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:55-59,541` | Issue 期望 2：改为更清晰的白底描边+深色/主色文字，不与背景融为一体 |
| F3 | 入口仅对顾客渲染（`!isStaffView`），点击 `nav('/my-repairs')`；weapp 经 `toWeappRoute` 映射到 `/pages-weapp/my-repairs/index`（#3661 已验证） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:69-75,111,540-544`；`frontend-mobile/src/pages-weapp/repair-service-detail/index.tsx:1-7` | Issue 期望 3：保持员工/维修师视角不渲染、全状态可见、点击直达 `/my-repairs`（weapp 映射不变） |
| F4 | 页面内容区容器从 `:505` 开始（`padding: 16`，flex column）；基础信息卡是其第一个子节点。H5 页头（返回箭头+标题）在 `:498-503`，weapp 无页内页头（原生导航栏） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:496-505` | 将入口移动到内容区容器第一个子节点（基础信息卡之前）即可同时满足 H5「页面内容最上方」与 weapp「基础信息卡之前、进入即见」，且两端共用同一 `.jsx` |
| F5 | 既有测试 `#3661` 断言入口位于基础信息之后、费用明细之前（`idxBase < idxBtn < idxFee`），本单要求置顶后该旧断言必须翻转 | `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx:95-118` | 语义变更：见「被翻转的既有断言」；翻转后由 R1 同次运行验证 |
| F6 | 既有维修服务详情测试无「含 200px 视频时入口位于首屏顶部且样式显著」断言 | `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-paid-coupon-3677.test.jsx` 等 | 测试盲区：只断言文案存在与位置顺序，未覆盖视频高度挤压场景与灰底样式；本单新增 `repair-service-return-entry-3689.test.jsx` 覆盖 |
| F7 | 既有 `nav('/my-repairs')` 与 `toWeappRoute` 映射无需改动；`repair-service-detail-3661.test.jsx` 的导航/弹窗/回跳断言保持 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:69-75`；`frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx:114-118,340-346` | 本单只调整入口位置与样式，不改导航、状态机或其它动作 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. **位置提前**：放到页面顶部/首屏明显位置；H5 可页头右侧或页面内容最上方；weapp 放基础信息卡之前，不能被视频/图片挤到下方 | 将 `!isStaffView` 的「返回维修列表」`<Button>` 从基础信息卡之后移动到内容区容器 `padding: 16` 内的**第一个子节点**（`:505` 之后、基础信息 `:506` 之前），保留 `marginBottom: 12`；H5 为页面内容最上方（页头下方首屏可见），weapp 为页面滚动区最顶部（基础信息卡/视频之前）。R1 断言按钮是内容容器第一个子元素、在 `repair_code`/200px `Video`/「费用明细」之前，且旧顺序 `base before btn` 不成立 |
| 2. **视觉更显眼**：改为清晰按钮/链接样式（白底描边+深色/主色文字），不要与背景几乎融为一体的灰底 | 新增 `btnReturnListStyle`：`backgroundColor: '#FFFFFF'`、`color: '#18181B'`、`borderWidth: 1`、`borderStyle: 'solid'`（显式 solid，weapp 才能渲染边框）、`borderColor: '#D97706'`、`borderRadius: 10`、`height: 40`、`width: '100%'`、`margin: 0`、flex 居中、`fontSize: 14`、`fontWeight: 'bold'`、`boxSizing: 'border-box'`；替换入口的 `btnSecondaryStyle`。R1 断言白底/深色字/描边显著且非 `#F4F4F5` 灰底；负例证明旧灰底/后置形态被同一判定拒绝 |
| 3. **保持员工/维修师视角不渲染；支持全部状态；点击直达 `/my-repairs`（weapp `pages-weapp/my-repairs/index`）** | 保留 `{!isStaffView && (...)}` 条件与 `onClick={() => nav('/my-repairs')}`、`nav` 函数及 weapp 路由映射不变；入口仍在状态分支之外。R1 断言员工 token 下不渲染、顾客点击后落地 `/my-repairs`；既有 `#3661` 全状态用例（`pending_payment`/`closed`）继续通过并输出 `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` |
| 4. **补回归测试**：含 200px 视频的基础信息场景下，首屏（顶部）可见且可点击 | 新增 `frontend-mobile/scripts/page-smoke/repair-service-return-entry-3689.test.jsx`（vitest + jsdom 真实 `render(` + `screen` + `fireEvent`）：fixture `video_url` 触发 `Video height: 200`，断言按钮是内容区首子元素且在 `repair_code`/`<video>`/「费用明细」之前、样式显著、点击跳转 `/my-repairs`、员工视角隐藏，并含可证伪 Naive 旧形态负例；同步翻转 `#3661` 旧位置断言。见 §1.4 与 R1 |

## 1. 实现设计（实现前锁定）

### 1.1 样式常量（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

在 `btnSecondaryStyle`（`:55-59`）之后新增（不改 `btnSecondaryStyle` 其它调用点）：

```js
// #3689：顾客返回维修列表入口（白底描边+深色文字，显式 solid 边框确保 weapp 渲染）
const btnReturnListStyle = {
  width: '100%', margin: 0, height: 40, display: 'flex', alignItems: 'center',
  justifyContent: 'center', backgroundColor: '#FFFFFF', color: '#18181B',
  borderWidth: 1, borderStyle: 'solid', borderColor: '#D97706',
  borderRadius: 10, fontSize: 14, fontWeight: 'bold', boxSizing: 'border-box',
}
```

### 1.2 入口位置移动（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

- 在内容区容器 `<View style={{ padding: 16, display: 'flex', flexDirection: 'column' }}>`（`:505`）内、`{/* 基础信息 */}`（`:506`）**之前**插入：

```jsx
{/* #3689 顾客返回维修列表入口：置顶于基础信息卡之前，白底描边更显眼；全状态可见；员工视角不渲染 */}
{!isStaffView && (
  <Button onClick={() => nav('/my-repairs')} style={{ ...btnReturnListStyle, marginBottom: 12 }}>
    返回维修列表
  </Button>
)}
```

- 删除原 `:539-544` 位于基础信息卡之后、费用明细之前的同一入口块（避免重复渲染）。
- 不改 H5 页头（`:498-503`）、基础信息卡内部结构（描述/照片/视频/创建时间）、费用明细卡及后续任何状态面板；不改 `nav`、`isStaffView`、`toWeappRoute` 或薄壳。

### 1.3 既有断言翻转（`frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`）

- 将首个用例标题从「位于基础信息与费用明细之间」改为「位于页面内容最顶部、基础信息之前」。
- 将顺序断言由 `idxBase >= 0 && idxBtn > idxBase && idxFee > idxBtn` 改为 `idxBtn >= 0 && idxBase >= 0 && idxBtn < idxBase && idxFee > idxBase`（`idxBtn < idxBase < idxFee`）。
- 其余断言（可见、点击落地 `/my-repairs`、全状态入口、员工隐藏、寄出/评价/拒绝报价/加价回跳、weapp 路由映射、Naive 负例）保持不变。

### 1.4 新增回归测试（`frontend-mobile/scripts/page-smoke/repair-service-return-entry-3689.test.jsx`）

vitest + jsdom + `@testing-library/react`（真实 `render(` + `screen` + `fireEvent`；`process.stdout.write` 输出合同 token；`norm(color)` 做 DOM 颜色归一化）：

- 公共 fixture：`REPAIR_ID='repair-3689-detail'`，顾客 `customerToken()`，`repair_code: 'R3689'`、`status: 'paid'`、`quote_status: 'accepted'`、`description: '钢琴维修'`、`video_url: '/uploads/media/repair-3689-demo.mp4'`、`quote_repair_cents: 20000`、`quote_material_cents: 0`、`quote_logistics_cents: 8000`；`buildDetail` 同 `#3661` 形态（`timeline: []`、`payments` 默认 0）；`MemoryRouter` 路由 `/repair-service-detail?order_id=repair-3689-detail` 与 `/my-repairs`（`LocationProbe` 记录 `pathname`）；stub `fetch` 返回详情。
- 用例 1（200px 视频 + 顶部可见可点 + 显著样式）：
  - `renderDetail(landing)` 后 `await screen.findByText('返回维修列表')`；
  - `btn = screen.getByText('返回维修列表').closest('button')`（Taro `Button` 在 jsdom 映射为 `<button>`）；`base = screen.getByText('R3689')`；`video = document.querySelector('video')`；`fee = screen.getByText('费用明细')`；
  - 断言 `video` 存在且 `video.style.height === '200px'`（证明 200px 试奏视频场景）；`btn.parentElement.firstElementChild === btn`（内容区首子元素）；`isBefore(btn, base) && isBefore(btn, video) && isBefore(base, fee)`（在基础信息/视频/费用明细之前）；旧顺序 `isBefore(base, btn)` 为 `false`；
  - 样式断言：`btn.style.backgroundColor === norm('#FFFFFF')` 且 `!== norm('#F4F4F5')`、`btn.style.borderStyle === 'solid'`、`btn.style.borderColor === norm('#D97706')`、`btn.style.color === norm('#18181B')`；
  - `fireEvent.click(btn)` 后 `waitFor` `landing.path === '/my-repairs'`；
  - 输出 token：`RETURN_ENTRY_TOP_BEFORE_BASE=1`、`RETURN_ENTRY_FIRST_CONTENT=1`、`RETURN_ENTRY_VIDEO_200=1`、`RETURN_ENTRY_STYLE_PROMINENT=1`、`RETURN_ENTRY_NAV_OK=1`；任一断言失败测试失败且对应 token 为 0/缺失。
- 用例 2（员工视角隐藏）：`makeToken()` 员工 token 渲染同一带视频 fixture，`await screen.findByText('等待顾客寄出')`，断言 `screen.queryByText('返回维修列表') === null`，输出 `RETURN_ENTRY_STAFF_HIDDEN=1`。
- 用例 3（可证伪 Naive 旧形态负例）：内联 `NaiveOldReturnEntry` 组件按旧结构先渲染基础信息（含 `height: 200` 视频）再渲染 `#F4F4F5` 灰底按钮；同一判定 `isProminentAndTop(btn, base, video)` 返回 `false`（旧位置/灰底必被拒绝），输出 `NEGATIVE_OLD_ENTRY_REJECTED=1`。
- 既有 `#3661` 测试在同一 R1 命令中运行，断言翻转后通过并输出 `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1`。

### 1.5 证据 runner（`scripts/verify-3689.sh`）

结构复用 `scripts/verify-3680.sh`（移动端部分）：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3689`；末行 `verify_lib_finish 3689`；`verify_lib_dirty` 只统计 tracked 产品文件并排除 `docs/evidence/3689` 与 `tmp`；支持 `r1` / `r2` / `all`；重命令经 `heavy-run.sh --scope host --timeout ...` 单条持锁；产物只写 `docs/evidence/3689/R*.txt`；Node 22 缺失/依赖缺失 exit 2 不得 PASS；每个合同 token 做 `expect`，不符则该行失败并最终输出 `RESULT: FAIL`。

- `r1`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-return-entry-3689.test.jsx scripts/page-smoke/repair-service-detail-3661.test.jsx`；从日志提取 `RETURN_ENTRY_TOP_BEFORE_BASE`、`RETURN_ENTRY_FIRST_CONTENT`、`RETURN_ENTRY_VIDEO_200`、`RETURN_ENTRY_STYLE_PROMINENT`、`RETURN_ENTRY_NAV_OK`、`RETURN_ENTRY_STAFF_HIDDEN`、`CUSTOMER_RETURN_ENTRY_ALL_STATUSES`、`NEGATIVE_OLD_ENTRY_REJECTED` 并逐个 `expect` 为 1；按 vitest 退出码输出 `MOBILE_RETURN_TEST_EXIT=0`；写 `docs/evidence/3689/R1-mobile-return-entry-render.txt`。
- `r2`：Node 22：
  - `cd frontend-mobile && ./node_modules/.bin/eslint --no-ignore -f json -o <tmp-json> src/pages/RepairServiceDetail.jsx`，统计 `no-undef` 数；输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`；
  - 定向 vitest 回归（真实 `render(`）：`scripts/page-smoke/repair-service-return-entry-3689.test.jsx`、`repair-service-detail-3661.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx`、`repair-service-complete-photo-3673.test.jsx`、`repair-service-paid-coupon-3677.test.jsx`、`repair-service-timeline-labels-3680.test.jsx`；输出 `MOBILE_REGRESSION_EXIT=0`；
  - `rm -rf dist-h5 dist-weapp` 后 `npm run build:h5`（`MOBILE_H5_BUILD_EXIT=0`）、`npm run build:weapp`（`MOBILE_WEAPP_BUILD_EXIT=0`）；
  - wxml 原生 HTML 探针：`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$' | wc -l` 计数必须为 0（`WEAPP_RAW_HTML_COUNT=0`）；
  - 写 `docs/evidence/3689/R2-regression-build.txt`。
- `/work` 在 fix commit 后生成 `docs/evidence/3689/plan.md`（与本计划评论一致）、`docs/evidence/3689/evidence.json`（schema v1，`dirty=false`，`commit` 等于最新 fix commit，`build` 含该 commit 短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3689/pre-ready-3689.json`。

## 被翻转的既有断言（语义变更）

| 文件:行（baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx:95-112` | 用例标题「位于基础信息与费用明细之间」；`idxBase < idxBtn < idxFee`（入口在基础信息之后） | 用例标题「位于页面内容最顶部、基础信息之前」；`idxBtn >= 0 && idxBtn < idxBase && idxFee > idxBase`（入口在基础信息之前、费用明细之前） | #3689 要求将入口置顶到基础信息卡之前（内容区最顶部），避免被 200px 试奏视频推离首屏；旧断言固化 #3661 位置，按新语义翻转。同用例其余断言（点击落地 `/my-repairs`、全状态入口、员工隐藏等）保持不变 |
| 其它维修服务测试（`repair-service-detail-3657` / `adjust-3622` / `adjust-split-3662` / `complete-photo-3673` / `paid-coupon-3677` / `timeline-labels-3680`） | 不涉及返回入口顺序/样式断言 | 保持通过 | 仅移动既有入口并改其样式，不改变其断言的其它区域；R2 定向回归验证 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 顾客「返回维修列表」入口置顶到内容区第一个子元素（基础信息卡/200px 试奏视频/费用明细之前）、白底描边深色文字显著样式、员工隐藏、点击直达 `/my-repairs`；含 200px 视频场景与 Naive 旧形态负例；既有 `#3661` 顺序断言翻转后通过且全状态入口保持 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-return-entry-3689.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`、`scripts/verify-3689.sh` | `bash scripts/verify-3689.sh r1`（Node 22 vitest jsdom 真实 `render(` + `screen` + `fireEvent` 渲染 `RepairServiceDetail`，stub 详情 GET） | 顾客 token `customerToken()`，`status='paid'` 且 `video_url` 触发 `Video height: 200`；员工 token `makeToken()`；Naive 旧形态组件（后置+灰底） | mobile H5 + weapp 共享 `.jsx`（jsdom 真实 DOM 渲染） | DOM 可见「返回维修列表」；`video` 高度 200px；按钮是内容区首子元素且在 `R3689`/视频/「费用明细」之前；白底 `#FFFFFF`、深色字 `#18181B`、实线描边 `#D97706` 且非 `#F4F4F5`；点击落地 `/my-repairs`；员工视角不渲染；Naive 旧形态被拒；`MOBILE_RETURN_TEST_EXIT=0` `RETURN_ENTRY_TOP_BEFORE_BASE=1` `RETURN_ENTRY_FIRST_CONTENT=1` `RETURN_ENTRY_VIDEO_200=1` `RETURN_ENTRY_STYLE_PROMINENT=1` `RETURN_ENTRY_NAV_OK=1` `RETURN_ENTRY_STAFF_HIDDEN=1` `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` `NEGATIVE_OLD_ENTRY_REJECTED=1` | `bash scripts/verify-3689.sh r1` → `docs/evidence/3689/R1-mobile-return-entry-render.txt` |
| R2 移动端回归与双端构建：变更源文件 ESLint `no-undef=0`；维修服务详情相关定向 vitest render 回归全部通过；fresh `build:h5` / `build:weapp` 通过；weapp wxml 不含原生 HTML 交互/媒体标签 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-return-entry-3689.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`、`scripts/verify-3689.sh` | `bash scripts/verify-3689.sh r2`（Node 22：ESLint JSON 统计 `no-undef` + 8 个维修服务定向 vitest render 回归 + fresh `npm run build:h5` + `npm run build:weapp` + wxml `grep` 计数） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用；无原生 HTML 新增 | mobile H5 构建产物 + weapp 构建产物（DOM render 回归） | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0`；负例：任一 ESLint/回归/构建非 0、`no-undef>0`、`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签即 FAIL | `bash scripts/verify-3689.sh r2` → `docs/evidence/3689/R2-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `screen` + `fireEvent` 渲染 `RepairServiceDetail`，断言顶部顺序/200px 视频/样式/导航/员工隐藏 + Naive 旧形态负例 + 既有 `#3661` 翻转断言 |
| R2 | command+render | ESLint 变更源文件 + 维修服务定向 vitest render 回归 + fresh H5/weapp 构建 + wxml 原生标签探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `RepairServiceDetail` 夹具：顾客 `customerToken()`；详情 GET 返回 `repair_code='R3689'`、`status='paid'`、`quote_status='accepted'`、`video_url='/uploads/media/repair-3689-demo.mp4'`、金额 20000/0/8000；员工 `makeToken()` 同 fixture；内联 `NaiveOldReturnEntry`（先基础信息+200px 视频、后 `#F4F4F5` 灰底按钮） | `bash scripts/verify-3689.sh r1`（`vitest run --config vitest.config.js scripts/page-smoke/repair-service-return-entry-3689.test.jsx scripts/page-smoke/repair-service-detail-3661.test.jsx`；真实 `render(` `RepairServiceDetail` in `MemoryRouter /repair-service-detail?order_id=repair-3689-detail`） | `docs/evidence/3689/R1-mobile-return-entry-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`MOBILE_RETURN_TEST_EXIT=0` `RETURN_ENTRY_TOP_BEFORE_BASE=1` `RETURN_ENTRY_FIRST_CONTENT=1` `RETURN_ENTRY_VIDEO_200=1` `RETURN_ENTRY_STYLE_PROMINENT=1` `RETURN_ENTRY_NAV_OK=1` `RETURN_ENTRY_STAFF_HIDDEN=1` `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` `NEGATIVE_OLD_ENTRY_REJECTED=1` | 入口仍在基础信息/视频之后（`RETURN_ENTRY_TOP_BEFORE_BASE` 或 `RETURN_ENTRY_FIRST_CONTENT` 非 1）；`video` 非 200px（`RETURN_ENTRY_VIDEO_200` 非 1）；仍用灰底 `#F4F4F5` 或无实线描边（`RETURN_ENTRY_STYLE_PROMINENT` 非 1）；点击未到 `/my-repairs`（`RETURN_ENTRY_NAV_OK` 非 1）；员工视角渲染入口（`RETURN_ENTRY_STAFF_HIDDEN` 非 1）；全状态入口缺失（`CUSTOMER_RETURN_ENTRY_ALL_STATUSES` 非 1）；Naive 旧形态未被拒绝（`NEGATIVE_OLD_ENTRY_REJECTED` 非 1）；vitest 非 0 |
| R2 | fix commit 后干净工作树；Node 22；变更源文件 `RepairServiceDetail.jsx`；维修服务 8 个定向 page-smoke 测试；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3689.sh r2`（ESLint JSON 统计 `no-undef` + 定向 vitest render 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep） | `docs/evidence/3689/R2-regression-build.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3689`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 9 个 token；R2 6 个 token）。
- ID set：R1 tokens = `MOBILE_RETURN_TEST_EXIT`、`RETURN_ENTRY_TOP_BEFORE_BASE`、`RETURN_ENTRY_FIRST_CONTENT`、`RETURN_ENTRY_VIDEO_200`、`RETURN_ENTRY_STYLE_PROMINENT`、`RETURN_ENTRY_NAV_OK`、`RETURN_ENTRY_STAFF_HIDDEN`、`CUSTOMER_RETURN_ENTRY_ALL_STATUSES`、`NEGATIVE_OLD_ENTRY_REJECTED`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`。
- language：用户面中文文案逐字断言「返回维修列表」「维修服务详情」「费用明细」「试奏视频」「等待顾客寄出」；按钮文本为「返回维修列表」。
- derived values：`video.style.height == '200px'`；按钮 `backgroundColor == rgb(255,255,255)`（非 `rgb(244,244,245)`）、`color == rgb(24,24,27)`、`borderStyle == solid`、`borderColor == rgb(217,119,6)`；按钮为内容容器 `firstElementChild`；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`。
- title/section order：R1 真实 DOM 顺序为「返回维修列表 → 基础信息（R3689/描述/视频）→ 费用明细」，且按钮位于内容区第一个子元素；R2 先 ESLint 后定向 vitest 回归再 fresh H5/weapp 构建与 wxml 探针，任一失败该行失败。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3689` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3689.sh r1` | `docs/evidence/3689/R1-mobile-return-entry-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_RETURN_TEST_EXIT=0` `RETURN_ENTRY_TOP_BEFORE_BASE=1` `RETURN_ENTRY_FIRST_CONTENT=1` `RETURN_ENTRY_VIDEO_200=1` `RETURN_ENTRY_STYLE_PROMINENT=1` `RETURN_ENTRY_NAV_OK=1` `RETURN_ENTRY_STAFF_HIDDEN=1` `CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` `NEGATIVE_OLD_ENTRY_REJECTED=1` | 同左 | 入口仍在基础信息/视频之后或非首子元素；视频非 200px；仍灰底无描边；点击未到 `/my-repairs`；员工视角渲染入口；全状态入口缺失；Naive 旧形态未被拒绝；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3689.sh r2` | `docs/evidence/3689/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` | 同左 | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3689/R1-mobile-return-entry-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3689/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 页面实现 = `frontend-mobile/src/pages/RepairServiceDetail.jsx:55-59,69-75,111,496-546`（`btnSecondaryStyle`、`nav`、`isStaffView`、H5 页头、内容区容器、基础信息卡含 200px 视频、旧入口位置、费用明细卡）；② weapp 薄壳 = `frontend-mobile/src/pages-weapp/repair-service-detail/index.tsx:1-7`（`PageShell` + 共享 `.jsx`）；③ 既有测试 = `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx:94-151,340-346`（旧顺序断言与全状态/员工隐藏/路由映射）；④ 测试运行配置 = `frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`，`Button='button'`、`Video='video'`）；⑤ 页面冒烟 token 模式 = `repair-service-paid-coupon-3677.test.jsx` / `repair-service-timeline-labels-3680.test.jsx`；⑥ 证据框架 = `scripts/verify-lib.sh` + `scripts/contract-tokens.sh`，runner 模式参照 `scripts/verify-3680.sh`；⑦ 规范 = `AGENTS.md` 跨端 UI/可达性/样式禁区规则（显式 `borderStyle: 'solid'`、不用 `lineHeight` 数字、weapp 原生 HTML 探针）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log --oneline -5 origin/develop -- frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`；`git grep -n '返回维修列表\|btnSecondaryStyle' origin/develop -- frontend-mobile/src/pages/RepairServiceDetail.jsx frontend-mobile/scripts/page-smoke`；确认旧入口仍位于基础信息卡之后且既有测试仍断言 `idxBase < idxBtn < idxFee`。若代码已被他单改动或与当前基线不同，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖、不重复改动；`docs/evidence/3689/` 当前不存在（无已接受旧计划）。
- **文档差异**：`docs/spec/ui/ui.md` §3.25 未定义该入口位置/样式，无冲突；本单只改移动端页面与测试，不改接口/模型/迁移，`docs/spec/api/api.md` §7.15.3 无需修改；`docs/cases/h5-weapp-differences.md` 无需新增条目（同一 `.jsx` 两端同样置顶）；`docs/cases/repair-service.md` 非核心文档且无需改动；`README.md` 无相关描述；`docs/topics/iam/iam.md`（symlink）不改。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改端点）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`repairServiceHandler.Get`（`backend/handlers/repair_service.go:785`） | 详情页既有读取入口（R1 渲染 fixture 驱动；不改响应契约） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3689/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；本计划端点引用可在注册表命中。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行微信原生渲染与真机触摸；weapp 以 R2 fresh `build:weapp` + wxml 原生 HTML 探针兜底，按钮为 Taro `Button` 且样式显式 `borderStyle: 'solid'`/无 Tailwind 禁区类；真实真机/预生产复测归人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序**：改 `RepairServiceDetail.jsx`（新增样式常量 + 入口移动到内容区首子节点并删旧块）→ 翻转 `repair-service-detail-3661.test.jsx` 顺序断言 → 新增 `repair-service-return-entry-3689.test.jsx` → 新增 `scripts/verify-3689.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3689.sh all` 生成 R1–R2 产物 → 生成 `docs/evidence/3689/plan.md` / `evidence.json` / `pre-ready-3689.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 入口位置统一放在内容区容器第一个子节点（基础信息卡之前）：H5 为页面内容最上方（页头下方首屏可见），weapp 为滚动区最顶部（视频之前）；不改 H5 页头结构、不新增 weapp 自定义导航 | Architect（依据 Issue 期望 1「H5 页面内容最上方或页头右侧；weapp 基础信息卡之前」与共享 `.jsx` 单一实现） | 已锁定：R1 `RETURN_ENTRY_FIRST_CONTENT=1`、`RETURN_ENTRY_TOP_BEFORE_BASE=1`、`RETURN_ENTRY_VIDEO_200=1` | 无 |
| D2 视觉样式：`btnReturnListStyle` 白底 `#FFFFFF` + 深色字 `#18181B` + 显式 `1px solid #D97706` 描边，替换灰底 `btnSecondaryStyle`；不改 `btnSecondaryStyle` 其它调用点 | Architect（依据 Issue 期望 2 与 AGENTS #2834 显式 `borderStyle` 要求） | 已锁定：R1 `RETURN_ENTRY_STYLE_PROMINENT=1`；负例 `NEGATIVE_OLD_ENTRY_REJECTED=1` | 无 |
| D3 员工/维修师视角不渲染、全状态可见、点击 `nav('/my-repairs')` 与 weapp 路由映射保持不变；不改状态机/动作/弹窗逻辑 | Architect（依据 Issue 期望 3 与既有 `#3661` 测试） | 已锁定：R1 `RETURN_ENTRY_STAFF_HIDDEN=1`、`RETURN_ENTRY_NAV_OK=1`、`CUSTOMER_RETURN_ENTRY_ALL_STATUSES=1` | 无 |
| D4 既有断言翻转：仅翻转 `repair-service-detail-3661.test.jsx:95-112` 的位置顺序断言（`idxBase < idxBtn < idxFee` → `idxBtn < idxBase < idxFee`）与用例标题；其余断言与其它测试保持不变 | Architect（依据 AGENTS 语义变更强制翻转旧断言；Issue 期望 1 新位置） | 已锁定：R1 运行翻转后测试通过；R2 定向回归 8 个维修服务测试通过 | 无 |
| D5 证据形态：R1 用 vitest jsdom 真实 `render(` + `screen` + `fireEvent` 断言 200px 视频/顶部顺序/样式/导航/员工隐藏 + Naive 负例；R2 用 ESLint + 定向 vitest render 回归 + fresh `build:h5`/`build:weapp` + wxml 探针；不把 build 通过当作 UI 行唯一证据 | Architect（依据 Issue「补回归测试」与 `verification-matrix.md` §2.2 / Evidence Types） | 已锁定：R1 render tokens、R2 build/regression tokens；Evidence Types 两行登记 | 无 |
| D6 标签/检查模块与运行边界：`WARN:CHECK_UNKNOWN_TAG` 对 `enhancement`/`status:todo`/`size:S` 登记为类型/流程/规模标签；`checks_applied` = `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`；被 cap 丢弃模块记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D7 核心文档与跨端差异：`docs/spec/ui/ui.md` §3.25 无冲突、无 Core Update；`docs/spec/api/api.md` 无契约改动；`docs/cases/h5-weapp-differences.md` 无新增差异；不改 `README.md` 与 `docs/cases/repair-service.md` | Architect（依据 AGENTS `## Core Documents` 只读核对） | 已锁定：无 Core Update 章节；Out of Scope 列出不改文档 | 无 |
| D8 计划工作量：原 Issue `size:S` 标签不改变评估口径；本单含 1 个产品源文件 + 2 个测试文件（1 改 1 新）+ 1 个证据 runner + 2 行合同/2 份证据产物，按 rubric 标 M，`accept` 以 `workload-label.sh` 更新 `size:*` | Architect（依据 `docs/ops/workload-sizing.md`） | 已在 `### Workload` 写入 `Size: M` | 无 |

## Out of Scope

- 不修改后端 handler/模型/数据库迁移/API 路由与响应契约（`GET /api/user/repair-services/:id` 为既有消费，不改字段）。
- 不修改 H5 页头返回箭头/标题结构，不新增 weapp 自定义导航栏；按钮统一放在内容区最顶部（基础信息卡之前），两端共用同一 `.jsx`。
- 不修改员工/维修师视角的其它面板、状态机、支付、评价、物流、报价、加价、时间线等逻辑；不改变 `nav('/my-repairs')` 路由映射与 `toWeappRoute` 规则。
- 不修改其它既有测试断言（除明确列出的 `repair-service-detail-3661.test.jsx` 位置顺序断言翻转）；不运行全量 `npm run smoke` 或后端测试作为行级证据（由批次 gate 承担）；不执行预生产部署、真机/H5 人工复测（另走人工验收清单）。
- 不修改核心文档（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md`）与 `README.md`、`docs/cases/repair-service.md`。

### Workload

- Size: M
- Basis: 1 个产品源文件（`RepairServiceDetail.jsx` 入口移动+新样式）+ 2 个测试文件（翻转 `#3661` 断言 + 新增 `#3689` 200px 视频渲染/样式/负例测试）+ 1 个证据 runner（2 行合同：render、ESLint/定向回归/双端构建）+ 2 个证据产物 + plan/evidence/pre-ready 文件；无迁移、无新增端点、无新增页面
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-return-entry-3689.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-detail-3661.test.jsx`
- `scripts/verify-3689.sh`

证据产物：

- `docs/evidence/3689/plan.md`
- `docs/evidence/3689/R1-mobile-return-entry-render.txt`
- `docs/evidence/3689/R2-regression-build.txt`
- `docs/evidence/3689/evidence.json`
- `docs/evidence/3689/pre-ready-3689.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*

