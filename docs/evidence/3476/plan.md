## Accepted Plan (Rev 1)

Issue: #3476 — [Follow-up] 页面层 `StaffOrders.jsx` 子筛选条迁移为 `<ScrollView scrollX>` + 页面层 `overflowX`/`overflow-x-auto` 静态守卫
Checks-Index: v1
Tags: followup:acceptance, code:js, scope:mobile

> **Architect 裁定摘要（只读核对 `origin/develop` @ `7b100347b`，含 #3381 合并提交 #3477）**
>
> 1. **缺陷成立且唯一命中点在 `frontend-mobile/src/pages`**：`docs/spec/ui/ui.md` §2.1a 已把横向滚动容器收敛到单一 owner `<ScrollView scrollX>`（H5 由 `frontend-mobile/src/taro-shim.js` 提供 `overflowX: 'auto'`/`overflowY: 'hidden'`/`maxWidth: '100%'`/`data-scroll-x="1"` 契约，weapp 走原生 `<scroll-view scroll-x>`），并明确**禁止**页面手写 `overflowX` / `overflow-x-auto` 或把 chips 行塞进普通 `<View>`。`frontend-mobile/src/pages/**` 当前唯一命中为 `frontend-mobile/src/pages/StaffOrders.jsx:169` 的 `<View className="flex gap-2 overflow-x-auto">`（扫描 103 个文件，`overflowX` 0 命中、`overflow-x-auto` 1 命中；#3381 R6 只统计了 `overflowX`，因此漏掉这一类）。
> 2. **裁定选择「迁移」而非「豁免」**：在 `docs/spec/ui/ui.md` §2.1a 给存量写豁免会制造第二套口径；本单按现有正例迁移 `StaffOrders.jsx` 的子筛选 chips 行为 `<ScrollView scrollX>` 包裹 `<View className="flex gap-2 whitespace-nowrap">`（与 `frontend-mobile/src/pages/MyLeases.jsx:177` 及 §2.1a 正例一致），**不改** shim（契约已由 #3381 提供且调用点零改动）、**不改** `docs/spec/ui/ui.md`、**不写**豁免。
> 3. **weapp 行为**：`frontend-mobile/src/pages/StaffOrders.jsx` 同时被 H5（`App-H5.jsx:309` → `/staff/orders`）与 weapp（`pages-weapp/staff-orders/index.tsx` 直接 import）使用；weapp 构建不 alias `@tarojs/components`（`frontend-mobile/config/index.js`），`ScrollView scrollX` 编译为原生 `<scroll-view scroll-x>`。R3 以 fresh `npm run build:weapp` + 编译产物探针验证（静态证明确认，不主张真机滚动观感）。
> 4. **防复发**：新增独立静态守卫 `scripts/check-page-horizontal-overflow.sh`（支持 `--root` 与 `--files`，exit 0/1/2），一次扫描**同时**覆盖页面层 `overflowX` 与 `overflow-x-auto`/`overflow-x-scroll`；R1 在真实页面目录 + 红绿 selftest + 基线红样上验证守卫不是恒真。
> 5. **证据形态**：R1 静态守卫（`evidence_type: static`，Owner/Architect 豁免见 D3）；R2 H5 jsdom `render(` + `fireEvent` + DOM 断言（真实渲染 `StaffOrders`，契约形状 + chip 点击改筛）；R3 weapp 构建产物（`evidence_type: static`）；R4 既有 jsdom 用例回归（#3372 触底分页 + #3381 scrollX 契约，零改动）。全部重命令（vitest / build:weapp）经 `heavy-run.sh` 取 host 锁；不跑全量套件。
> 6. **零后端、零 API、零 DB、零 migration、零文案、零新增控件**：产品面只改 `frontend-mobile/src/pages/StaffOrders.jsx` 一处 chips 容器（4 行替换为同语义 `<ScrollView scrollX>` 结构），其余为静态守卫、render 用例、证据 runner 与证据包。

### 0. 现状判定（逐条，`origin/develop` @ `7b100347b`；#3381 已合入）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `docs/spec/ui/ui.md` §2.1a「横向滚动条必须用 `<ScrollView scrollX>`」行（含「禁止在页面手写 `overflowX` / `overflow-x-auto` … 单一 owner：#3381」） | 规则已生效 | **不改**：本单让代码收敛到既有规格，无 Core Update、无豁免 |
| 2 | `frontend-mobile/src/pages/StaffOrders.jsx:169` `<View className="flex gap-2 overflow-x-auto">` | 普通 `View` 承载 chips 行，违反 §2.1a；H5 靠 Tailwind `overflow-x-auto` 生效，weapp 端 `overflow-x-auto` 属变体/非标准布局且与单一 owner 口径不一致 | **本单改**：迁移为 `<ScrollView scrollX>` + 内层 `<View className="flex gap-2 whitespace-nowrap">`，chips 子项与点击/筛选逻辑不变 |
| 3 | `frontend-mobile/src/pages/MyLeases.jsx:177` `<ScrollView scrollX …><View className="flex gap-2 whitespace-nowrap">` | 已符合 §2.1a 正例 | **不改**：作为同构参考 |
| 4 | `frontend-mobile/src/taro-shim.js` `ScrollView` 的 `scrollX` 分支（`#3381:HORIZONTAL_OVERFLOW_CONTRACT` 区间） | 已提供 `overflowX:'auto'` + `overflowY:'hidden'` + `WebkitOverflowScrolling:'touch'` + `maxWidth:'100%'` 与 `data-scroll-x="1"` | **不改**：单一 owner 已由 #3381 建立；R2 断言调用点自动获得契约 |
| 5 | `frontend-mobile/src/pages/**` 页面层扫描（`.jsx/.js/.tsx/.ts`，103 文件） | `overflowX` 0 命中；`overflow-x-auto` 唯一命中 `StaffOrders.jsx:169` | **本单改**：修后两者均 0 命中；新增守卫常驻扫描 |
| 6 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:168` `overflowX: 'hidden'`（纵向 `ScrollView` 辅助） | weapp 原生独立副本，无横向 chips、非横向滚动容器 | **不改**：见 Out of Scope / D2（本单页面层范围 = `frontend-mobile/src/pages/**`，与 #3381 R6 同口径） |
| 7 | `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx` | 已渲染 `StaffOrders` 并验证纵向触底续页（`[data-scroll-y]`） | **不改**：R4 回归面；迁移后必须保持全绿 |
| 8 | `frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx` | 已断言 shim 横向契约三态 | **不改**：R4 回归面；本单不改 shim |
| 9 | `frontend-mobile/config/index.js` | weapp 构建链不 alias `@tarojs/components`（全文件 `@tarojs/components` 命中 0） | **不改**：R3 静态断言 |

- **Core Document Consistency Scan**：`AGENTS.md` 定义的 `docs/spec/ui/ui.md` 与 `docs/cases/h5-weapp-differences.md` 中，本单只做**代码向既有规格收敛**，不改规则/不加差异行，故无 `[Core Update Required]` 也无需 `## Core Update`。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 规格：`docs/spec/ui/ui.md` §2.1a（`ui.md:149`）——横向滚动容器唯一写法 `<ScrollView scrollX>`，禁止页面层 `overflowX` / `overflow-x-auto` / 普通 `<View>` 承载 chips 行；
  2. 平台契约：`frontend-mobile/src/taro-shim.js` 的 `ScrollView`（`scrollX` 为真时合并横向契约并写 `data-scroll-x="1"`，调用方 `style` 在后可覆盖）；`frontend-mobile/config/index.js` 不 alias `@tarojs/components` → weapp 原生 `<scroll-view scroll-x>`；
  3. 违规清单：守卫脚本输出（不手抄清单）。修前基线实测 `grep -rnE "overflowX|overflow-x-(auto|scroll)" frontend-mobile/src/pages` 仅 1 行：`frontend-mobile/src/pages/StaffOrders.jsx:169`；
  4. 调用面：`frontend-mobile/src/pages/StaffOrders.jsx:169` 的 chips 行来源 `SUB_FILTERS.active`（8 项：全部/未支付/待发货/已发货/运输中/租赁中/已超期/归还中）与 `completed`（3 项），点击 `setSubFilter(f.key); setPage(1)` → `useEffect([mainTab, subFilter])` → `fetchOrders` 请求 `/warehouse/orders?...&status=<key>`；
  5. 参考实现：`frontend-mobile/src/pages/MyLeases.jsx:177`（`<ScrollView scrollX>` + 内层 `flex gap-2 whitespace-nowrap`）与 §2.1a 正例；
  6. 测试基线：`frontend-mobile/vitest.config.js`（jsdom，`@tarojs/components` → `src/taro-shim.js`，包含 `scripts/page-smoke/**/*.test.jsx`）；既有 `scroll-pagination-3372.test.jsx` / `scrollx-contract-3381.test.jsx`；weapp 构建命令 `frontend-mobile/package.json` `build:weapp`（`taro build --type weapp`，Node 22）；
  7. 证据契约：`### Evidence Contract` 的 token 是本单唯一 token 源；runner 必须 `source scripts/verify-lib.sh` 且以 `verify_lib_finish 3476` 收尾。

- **两端语义推演（供断言，不拍脑袋）**
  - H5：`<ScrollView scrollX>` → shim 渲染 `div[data-scroll-x="1"]`，行内 `style` 含 `overflowX:auto`、`overflowY:hidden`、`WebkitOverflowScrolling:touch`、`maxWidth:100%`；内层 `<View className="flex gap-2 whitespace-nowrap">` 的 chips 子项保持 `whitespace-nowrap`，内容超宽时由该容器自身横向滚动（#3381 已用真实 Chromium 证明 shim 语义）；`ScrollView` 位于白色卡片内部（卡片已有 `p-4` padding，`ScrollView` 自身不加 padding，符合 §2.1a「ScrollView 内边距范式」）。
  - weapp：`<ScrollView scrollX>` 编译为 Taro 原生 `<scroll-view scroll-x>`（不经过 shim）；内层普通 `View` 与 chips 子项保持原有 flex/nowrap 与点击逻辑；weapp 构建产物页面 JS 应携带 `scrollX` 且不含 `overflow-x-auto` 类。
  - 既有 chips 行为保持：8 个 active chip 全渲染；点击「租赁中」后出现含 `status=in_lease` 的请求；纵向 `ScrollView scrollY` 及其 `[data-scroll-y]` 标记不变（R4 既有触底续页用例回归）。

- **损坏输入拒绝规则（R1–R4 必须覆盖）**
  1. 守卫扫描根缺失/非目录 → exit 2（不得当作 0 违规）；selftest 坏 root 必须 `GUARD_BAD_ROOT_EXIT=2`；
  2. 守卫恒真/漏检：含 `overflow-x-auto` 或 `overflowX: 'auto'` 的夹具必须 exit 1 且分别计数命中；否则 selftest 判红；
  3. 基线 `StaffOrders.jsx` 取不到或本来不含 `overflow-x-auto` → `BASE_GUARD_RED` / `BASE_STAFFORDERS_OVERFLOW_X_AUTO` 判红；
  4. 页面渲染未到达订单列表 / 未找到 `[data-scroll-x="1"]` → R2 对应 token 缺失判红，不得用「无元素即通过」；
  5. 点击 chip 后未发出 `status=in_lease` 请求 → `STAFF_ORDERS_CHIP_CLICK_REQUESTS` 失配判红；
  6. `dist-weapp` 缺失、构建失败或页面 JS 缺失 → R3 判红；R3 必须先 `rm -rf frontend-mobile/dist-weapp` 再 fresh build，禁止复用旧产物；
  7. 既有用例被本单改动（修测试代替修代码）→ `EXISTING_RENDER_UNCHANGED` 失配判红；
  8. 只改守卫/用例不改页面，或只改页面不补守卫 → R1/R2 至少一行判红，整体 FAIL。

- **工具盲区（Work Summary 必须登记）**
  1. 守卫是**行级词法扫描**：仅识别 `overflowX` 属性写法与 `overflow-x-(auto|scroll)` 类 token；动态拼接类名、CSS 文件/内联 `overflow: auto`、AST 结构「chips 行放进普通 View」不在词法覆盖范围（替代：R2 render 断言 `[data-scroll-x="1"]` 与 `data-scroll-x` 契约；结构层面由评审与 ui.md 规则兜底；不 pretend AST 全覆盖）；
  2. jsdom 无布局引擎：R2 只断言契约形状（内联 style/标记）、chips 数量与点击后的实际请求，不主张像素级横向滚动量；H5 横向滚动布局语义已由 #3381 R2/R3 的真实 Chromium 证据承担（本单不改 shim）；
  3. weapp 真机构建无法在本机运行：R3 只验证 fresh `build:weapp` 成功 + 编译产物 `scrollX`/无 `overflow-x-auto` + 无原生 HTML 标签；不主张真机滚动惯性/外观；
  4. `npm run build:weapp` 必须 Node 22（Taro v4 在 Node 24 不兼容）：runner 复用 `$HOME/.nvm/versions/node/v22.*/bin` 探测；缺失 → 显式判红（`MISSING_INFRA`），不得跳过；
  5. 重命令（vitest / build:weapp）必须经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；不得在 analyze 阶段运行；
  6. `select-checks.sh` 未知标签/截断输出由 D6 显式登记，不静默忽略。

### 2. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/StaffOrders.jsx`（产品源，唯一改动点）**
- 将第 169 行子筛选 chips 容器从普通 `View` 迁移为 `ScrollView scrollX`：
  - 外层：`<ScrollView scrollX>`（契约由 `taro-shim.js` 在 H5 统一提供，weapp 走原生 `<scroll-view scroll-x>`；不在页面写 `overflowX` / `overflow-x-auto` / 内联 overflow 样式）；
  - 内层：`<View className="flex gap-2 whitespace-nowrap">`（与 `MyLeases.jsx:177` 及 ui.md §2.1a 正例一致）；
  - `SUB_FILTERS[mainTab].map(...)` 的 chips 子项、`onClick={() => { setSubFilter(f.key); setPage(1) }}`、className（`px-3 py-1.5 rounded-full text-xs font-bold whitespace-nowrap …`）与文案**全部不变**；卡片外层 `p-4` 与 `paddingLeft/paddingRight` 内联布局不变；`ScrollView` 不加 padding class。
- 验证：R1（静态守卫清零）、R2（jsdom render 契约与点击改筛）、R3（weapp fresh build 产物）、R4（既有回归）。

**B2 新增 `scripts/check-page-horizontal-overflow.sh`（静态守卫，独立脚本，不改 `pre-ready` / Makefile）**
- 默认扫描根 `frontend-mobile/src/pages`（递归 `.jsx` / `.js` / `.tsx` / `.ts`，排除 `node_modules`/`dist`）；支持 `--root <dir>` 与 `--files f1,f2,...`；扫描前剥离 `//` 与 `/* … */` 注释（保留行号），避免注释误报；
- 违规判定（两者均计入）：① 行内出现 `overflowX` 属性（正则 `\boverflowX\s*:`，含内联 style 手写）；② 行内出现 Tailwind 类 `overflow-x-auto` / `overflow-x-scroll`（正则 `overflow-x-(auto|scroll)\b`）；
- 输出固定行：`SCANNED_FILES=<n>`、`OVERFLOWX_HITS=<n>`、`OVERFLOW_X_AUTO_HITS=<n>`、`PAGE_OVERFLOW_VIOLATIONS=<n>`，每个违规打印 `VIOLATION=<path>:<line>:<kind>`；
- 退出码：0 = 0 违规；1 = 有违规（打印清单）；2 = 用法错误 / 扫描根缺失 / `--files` 文件不存在；
- 验证：R1（真实页面目录 exit 0 + 0 违规；`tmp/` 红绿夹具 selftest；基线 StaffOrders 红样）。

**B3 新增 `frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`（R2 H5 render 用例）**
- 结构对照 `scroll-pagination-3372.test.jsx`：`MemoryRouter` 渲染 `/staff/orders` 的 `<StaffOrders />`；默认员工 token；`globalThis.fetch` 桩对 `/warehouse/orders` 返回 `{code:20000,data:{list:[2 条 paid 订单], total:2}}` 并记录 URL；等待订单列表就绪（`waitFor` 含 `#order-1` 或订单文案）；
- 断言（`render(` + `fireEvent` + DOM）：
  1. `container.querySelector('[data-scroll-x="1"]')` 存在，且是 shim 的横向 ScrollView 容器；
  2. 容器 `style.overflowX === 'auto'`、`style.overflowY === 'hidden'`、`style.maxWidth === '100%'`；
  3. 容器直接子元素为 `display:flex` 的普通 `View`（className 含 `flex`、`gap-2`、`whitespace-nowrap`）；
  4. chips 数量 = 8（active 子筛选全部项）；
  5. 点击「租赁中」chip 触发一次含 `status=in_lease` 的 `/warehouse/orders` 请求（`STAFF_ORDERS_CHIP_CLICK_REQUESTS`）；
  6. 页面 DOM 中 `overflow-x-auto` 类命中 0（负例：旧写法不再存在）；渲染无错误（`window.error`/unhandledrejection/console fatal 捕获为 0）；
  7. 通过 `process.stdout.write` 输出与合同同名的 token（参考 `scrollx-contract-3381.test.jsx` 的 emit 模式）；
- 验证：R2。

**B4 新增 `scripts/verify-3476.sh`（r1–r4 证据 runner，source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3476`，末行 `verify_lib_finish 3476`）**
- 结构对照 `scripts/verify-3381.sh`：`FIX_REF` 默认 `git log -1 --format=%H --grep="^fix(issue-3476)"`（回退 HEAD）；`heavy()` 经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；`node22_env` 探测 Node 22；`ensure_frontend_deps` 复用主树 `node_modules`；`tmp/` 目录放运行时夹具与日志，不作为最终证据；每行写 `docs/evidence/3476/<R*.txt>` 并调 `verify_lib_finish 3476`；
- `r1`：① `bash scripts/check-page-horizontal-overflow.sh --root frontend-mobile/src/pages` 期望 exit 0，采集 `PAGE_OVERFLOW_VIOLATIONS=0`、`OVERFLOWX_HITS=0`、`OVERFLOW_X_AUTO_HITS=0`，`SCANNED_FILES` >0 → `SCANNED_FILES_OK=1`；② 生成 `tmp/` 红绿夹具（`bad/legacy.jsx` 含 `<View className="flex gap-2 overflow-x-auto">`；`bad/inline.jsx` 含 `style={{ overflowX: 'auto' }}`；`good/ok.jsx` 含 `<ScrollView scrollX><View className="flex gap-2 whitespace-nowrap">`），分别断言红夹具 exit 1、两类命中各 1、违规总数 2（`SELFTEST_OVERFLOWX_CAUGHT=1`、`SELFTEST_OVERFLOW_X_AUTO_CAUGHT=1`、`GUARD_SELFTEST_RED=1`），绿夹具 exit 0（`GUARD_SELFTEST_GREEN=1`），坏 root exit 2（`GUARD_BAD_ROOT_EXIT=2`）；③ 基线红样：用 `git merge-base origin/develop HEAD` 取 `frontend-mobile/src/pages/StaffOrders.jsx` 写入 `tmp/` 基线树并跑守卫，断言 exit 1 且 `overflow-x-auto` 命中 1（`BASE_GUARD_RED=1`、`BASE_STAFFORDERS_OVERFLOW_X_AUTO=1`）；
- `r2`：`ensure_frontend_deps` 后经 `heavy` 跑 `./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/staff-orders-scrollx-3476.test.jsx --reporter=verbose`，剥离 ANSI 后采集测试 stdout token，输出 `RENDER_TEST_EXIT=<rc>`；
- `r3`：`ensure_frontend_deps` 后先 `rm -rf frontend-mobile/dist-weapp`，经 `heavy` 在 `frontend-mobile` 下以 Node 22 跑 `npm run build:weapp`，采集 `WEAPP_BUILD_EXIT`；断言 `dist-weapp/pages-weapp/staff-orders/index.js` 存在（`WEAPP_PAGE_JS_PRESENT=1`）、其内容含 `scrollX`（`WEAPP_STAFF_ORDERS_SCROLLX=1`）、不含 `overflow-x-auto`（`WEAPP_STAFF_ORDERS_OVERFLOW_X_AUTO=0`）；按 AGENTS 产物探针 `grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 输出为空（`WEAPP_NATIVE_HTML_WXML=0`）；`frontend-mobile/config/index.js` 中 `@tarojs/components` 命中 0（`WEAPP_SHIM_ALIAS=0`）；
- `r4`：经 `heavy` 一次 vitest 跑 `scripts/page-smoke/scroll-pagination-3372.test.jsx` 与 `scripts/page-smoke/scrollx-contract-3381.test.jsx` 两文件（`EXISTING_RENDER_TESTS=2`、`EXISTING_RENDER_EXIT=<rc>`），并用 `git diff --name-only <merge-base origin/develop HEAD> HEAD` 断言这两个文件不在变更集内（`EXISTING_RENDER_UNCHANGED=1`）；
- 行内 `assert` / `negative` 文本与合同保持一致；产物生成说明：首次依次跑 `r1 → r2 → r3 → r4` 时，早跑的行在其余产物未落盘前会被 `verify_lib_finish` 判 `RESULT: FAIL`（预期），四份产物齐备后再按任意顺序重跑一遍即全绿（与 #3381 同口径）。

**B5 文档 / 核心文档**：不改（`docs/spec/ui/ui.md` §2.1a 与 `docs/cases/h5-weapp-differences.md` A30/C6 已是本单口径；本单不做 Core Update、不写存量豁免）。

### 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 页面层 `overflowX` / `overflow-x-auto` 静态守卫清零 + 红绿 selftest + 基线红样（`evidence_type: static`，Owner/Architect 豁免见 D3） | `scripts/check-page-horizontal-overflow.sh`、`frontend-mobile/src/pages/StaffOrders.jsx` | `bash scripts/verify-3476.sh r1` | 修后 `frontend-mobile/src/pages/**` 全量扫描；`tmp/` 红绿夹具；基线 StaffOrders 红样 | 源码（H5/weapp 共用） | `GUARD_EXIT=0`、`PAGE_OVERFLOW_VIOLATIONS=0`、`OVERFLOWX_HITS=0`、`OVERFLOW_X_AUTO_HITS=0`、`SCANNED_FILES_OK=1`、`GUARD_SELFTEST_RED=1`、`SELFTEST_OVERFLOWX_CAUGHT=1`、`SELFTEST_OVERFLOW_X_AUTO_CAUGHT=1`、`GUARD_SELFTEST_GREEN=1`、`GUARD_BAD_ROOT_EXIT=2`、`BASE_GUARD_RED=1`、`BASE_STAFFORDERS_OVERFLOW_X_AUTO=1` | R1（`docs/evidence/3476/R1-static-guard.txt`） |
| R2 H5 渲染：`StaffOrders` 子筛选 chips 行由 `<ScrollView scrollX>` 承载，契约生效、8 chips 全渲染、点击「租赁中」改筛（jsdom `render(` + `fireEvent` + DOM） | `frontend-mobile/src/pages/StaffOrders.jsx`、`frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx` | `bash scripts/verify-3476.sh r2`（路由 `/staff/orders`） | 首屏加载 active 子筛选 8 个 chip；点击「租赁中」 | H5（Vite/shim，jsdom） | `RENDER_TEST_EXIT=0`、`STAFF_ORDERS_SCROLLX_CONTAINER=1`、`STAFF_ORDERS_SCROLLX_CONTRACT=1`、`STAFF_ORDERS_CHIPS_INNER_VIEW=1`、`STAFF_ORDERS_CHIPS_COUNT=8`、`STAFF_ORDERS_CHIP_CLICK_REQUESTS=1`、`STAFF_ORDERS_PLAIN_OVERFLOW_X_AUTO=0`、`STAFF_ORDERS_RENDER_ERRORS=0` | R2（`docs/evidence/3476/R2-h5-render.txt`） |
| R3 weapp 构建产物：fresh `build:weapp` 成功、staff-orders 产物携带 `scrollX`、无 `overflow-x-auto`、无原生 HTML 标签（`evidence_type: static`，Owner/Architect 豁免见 D3） | `frontend-mobile/src/pages/StaffOrders.jsx`、`scripts/verify-3476.sh` | `bash scripts/verify-3476.sh r3` | 清空 `dist-weapp` 后 Node 22 执行 `npm run build:weapp` | weapp（Taro 原生组件） | `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGE_JS_PRESENT=1`、`WEAPP_STAFF_ORDERS_SCROLLX=1`、`WEAPP_STAFF_ORDERS_OVERFLOW_X_AUTO=0`、`WEAPP_NATIVE_HTML_WXML=0`、`WEAPP_SHIM_ALIAS=0` | R3（`docs/evidence/3476/R3-weapp-build.txt`） |
| R4 既有 jsdom render 用例回归（#3372 触底分页 + #3381 scrollX 契约），既有用例文件零改动 | `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`、`frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx` | `bash scripts/verify-3476.sh r4` | fix commit 的既有用例全量运行 | H5（jsdom） | `EXISTING_RENDER_TESTS=2`、`EXISTING_RENDER_EXIT=0`、`EXISTING_RENDER_UNCHANGED=1` | R4（`docs/evidence/3476/R4-regression.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（机器可判定） | negative（必须失败的反例） |
|--------|----------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修后 `frontend-mobile/src/pages/**`（103 文件）+ `tmp/` 夹具（`overflow-x-auto` 红件、`overflowX:'auto'` 红件、`<ScrollView scrollX>` 绿件）+ `origin/develop` 基线 `StaffOrders.jsx` | `bash scripts/check-page-horizontal-overflow.sh --root frontend-mobile/src/pages`（包装于 `scripts/verify-3476.sh r1`） | `docs/evidence/3476/R1-static-guard.txt` | 真实扫描 exit 0 且 `PAGE_OVERFLOW_VIOLATIONS=0`、`OVERFLOWX_HITS=0`、`OVERFLOW_X_AUTO_HITS=0`、`SCANNED_FILES_OK=1`；红夹具 exit 1 且两类命中各 1（`GUARD_SELFTEST_RED=1`、`SELFTEST_OVERFLOWX_CAUGHT=1`、`SELFTEST_OVERFLOW_X_AUTO_CAUGHT=1`）；绿夹具 exit 0（`GUARD_SELFTEST_GREEN=1`）；坏 root exit 2（`GUARD_BAD_ROOT_EXIT=2`）；基线红样 exit 1 且 `overflow-x-auto` 命中 1（`BASE_GUARD_RED=1`、`BASE_STAFFORDERS_OVERFLOW_X_AUTO=1`） | 页面残留 `overflowX` 或 `overflow-x-auto` → 对应 HITS/VIOLATIONS 非 0；守卫漏检红夹具或恒绿 → selftest 失配；坏 root 不 exit 2 → `GUARD_BAD_ROOT_EXIT` 失配；基线 StaffOrders 不复现红样 → `BASE_GUARD_RED` 失配 |
| R2 | `MemoryRouter` `/staff/orders` 渲染真实 `<StaffOrders />`；默认员工 token；`fetch` 桩对 `/warehouse/orders?...` 返回 `{code:20000,data:{list:[2 条 paid 订单],total:2}}`（记录 URL） | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`（包装于 `scripts/verify-3476.sh r2`） | `docs/evidence/3476/R2-h5-render.txt` | 存在 `[data-scroll-x="1"]`；该元素 `style.overflowX === 'auto'`、`style.overflowY === 'hidden'`、`style.maxWidth === '100%'`；直接子元素 `display:flex` 且 className 含 `flex gap-2 whitespace-nowrap`；chips 数 8；点击「租赁中」后出现含 `status=in_lease` 的请求；`.overflow-x-auto` 命中 0；无渲染错误；`RENDER_TEST_EXIT=0` | 回退为普通 `View`（无 `data-scroll-x`）→ 容器/契约 token 失配；chips 缺项或残留 `overflow-x-auto` → 计数 token 失配；点击未改筛 → `STAFF_ORDERS_CHIP_CLICK_REQUESTS` 失配；渲染抛错 → `STAFF_ORDERS_RENDER_ERRORS` 非 0 |
| R3 | 修后源码 + 清空后的 fresh `frontend-mobile/dist-weapp`（Node 22 `npm run build:weapp`）；只读 `frontend-mobile/config/index.js` | `cd frontend-mobile && npm run build:weapp`（包装于 `scripts/verify-3476.sh r3`，经 heavy-run） | `docs/evidence/3476/R3-weapp-build.txt` | 构建 exit 0；`dist-weapp/pages-weapp/staff-orders/index.js` 存在且含 `scrollX`、不含 `overflow-x-auto`；`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' \| grep -v '/base.wxml$'` 为空；`frontend-mobile/config/index.js` 中 `@tarojs/components` 命中 0；对应 6 个 token 全为期望值 | 构建失败或复用旧 `dist-weapp` → `WEAPP_BUILD_EXIT`/`WEAPP_PAGE_JS_PRESENT` 失配；编译产物仍为 `overflow-x-auto` 或无 `scrollX` → 对应 token 失配；weapp 构建链 alias shim → `WEAPP_SHIM_ALIAS` 非 0；wxml 出现原生 HTML 标签 → `WEAPP_NATIVE_HTML_WXML` 非 0 |
| R4 | fix commit 的既有用例：`scroll-pagination-3372.test.jsx` + `scrollx-contract-3381.test.jsx`（两文件零改动） | `bash scripts/verify-3476.sh r4`（一次 vitest 跑两文件） | `docs/evidence/3476/R4-regression.txt` | 两文件 vitest exit 0（`EXISTING_RENDER_TESTS=2`、`EXISTING_RENDER_EXIT=0`）；`git diff --name-only <merge-base origin/develop HEAD> HEAD` 不含两文件（`EXISTING_RENDER_UNCHANGED=1`） | 任一既有用例失败 → `EXISTING_RENDER_EXIT` 非 0；为适配本单改动既有用例 → `EXISTING_RENDER_UNCHANGED` 失配；少跑一个文件 → `EXISTING_RENDER_TESTS` 失配 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3476.sh r1` | `docs/evidence/3476/R1-static-guard.txt` | exit 0；首行 provenance；含 `GUARD_EXIT=0`、`PAGE_OVERFLOW_VIOLATIONS=0`、`OVERFLOWX_HITS=0`、`OVERFLOW_X_AUTO_HITS=0`、`SCANNED_FILES_OK=1`、`GUARD_SELFTEST_RED=1`、`SELFTEST_OVERFLOWX_CAUGHT=1`、`SELFTEST_OVERFLOW_X_AUTO_CAUGHT=1`、`GUARD_SELFTEST_GREEN=1`、`GUARD_BAD_ROOT_EXIT=2`、`BASE_GUARD_RED=1`、`BASE_STAFFORDERS_OVERFLOW_X_AUTO=1`；末行 `RESULT: PASS`；`evidence_type: static` | 12 项 token 全为期望值 | 页面层残留 `overflowX` 或 `overflow-x-auto` → HITS/VIOLATIONS 非 0；守卫漏检旧写法或坏 root 不 exit 2 → selftest token 失配；基线 StaffOrders 本来合规 → BASE_GUARD_RED 失配 | dev |
| R2 | `bash scripts/verify-3476.sh r2` | `docs/evidence/3476/R2-h5-render.txt` | exit 0；首行 provenance；含 `RENDER_TEST_EXIT=0`、`STAFF_ORDERS_SCROLLX_CONTAINER=1`、`STAFF_ORDERS_SCROLLX_CONTRACT=1`、`STAFF_ORDERS_CHIPS_INNER_VIEW=1`、`STAFF_ORDERS_CHIPS_COUNT=8`、`STAFF_ORDERS_CHIP_CLICK_REQUESTS=1`、`STAFF_ORDERS_PLAIN_OVERFLOW_X_AUTO=0`、`STAFF_ORDERS_RENDER_ERRORS=0`；末行 `RESULT: PASS`；`evidence_type: render` | 8 项 token 全为期望值 | 容器回退为普通 View 或未带 `scrollX` → CONTAINER/CONTRACT 失配；chips 缺项或残留 `overflow-x-auto` → CHIPS_COUNT/PLAIN_OVERFLOW_X_AUTO 失配；点击 chip 未改筛 → CHIP_CLICK_REQUESTS 失配；渲染抛错 → RENDER_ERRORS 非 0 | dev |
| R3 | `bash scripts/verify-3476.sh r3` | `docs/evidence/3476/R3-weapp-build.txt` | exit 0；首行 provenance；含 `WEAPP_BUILD_EXIT=0`、`WEAPP_PAGE_JS_PRESENT=1`、`WEAPP_STAFF_ORDERS_SCROLLX=1`、`WEAPP_STAFF_ORDERS_OVERFLOW_X_AUTO=0`、`WEAPP_NATIVE_HTML_WXML=0`、`WEAPP_SHIM_ALIAS=0`；末行 `RESULT: PASS`；`evidence_type: static` | 6 项 token 全为期望值 | `build:weapp` 失败或复用旧 dist → BUILD_EXIT/PAGE_JS_PRESENT 失配；产物仍为 `overflow-x-auto` 或无 `scrollX` → 对应 token 失配；weapp 构建链 alias shim 或出现原生 HTML 标签 → SHIM_ALIAS/NATIVE_HTML_WXML 非 0 | dev |
| R4 | `bash scripts/verify-3476.sh r4` | `docs/evidence/3476/R4-regression.txt` | exit 0；首行 provenance；含 `EXISTING_RENDER_TESTS=2`、`EXISTING_RENDER_EXIT=0`、`EXISTING_RENDER_UNCHANGED=1`；末行 `RESULT: PASS`；`evidence_type: render` | 3 项 token 全为期望值 | 既有触底分页或 scrollX 契约用例失败 → EXISTING_RENDER_EXIT 非 0；为适配本单改动既有用例 → UNCHANGED 失配；少跑一个文件 → TESTS 失配 | dev |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3476`）；`dirty=true` 视为无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3476` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：首次 `r1 → r2 → r3 → r4`，再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：静态清零与守卫红绿只由 R1 承担；H5 契约形状与 chip 交互只由 R2 承担；weapp 编译产物只由 R3 承担；既有回归只由 R4 承担。禁止用「构建通过」「源码 grep 到 `scrollX`」替代 R2 的渲染/交互断言；禁止用 jsdom 断言冒充 weapp 真机布局。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3476/R1-static-guard.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3476/R2-h5-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3476/R3-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3476/R4-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3476/pre-ready-3476.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3476/evidence.json`：`schema_version=1`、`issue=3476`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）。
evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 页面层源码静态守卫（行级扫描 + 红绿 selftest + 基线红样；非 UI 交互行，D3 的 Owner static exemption） |
| R2 | render | jsdom 真实 `render(` + `fireEvent` + DOM 断言：ScrollView 契约、chips 数量、点击改筛 |
| R3 | static | weapp fresh 构建产物探针（非 UI 交互行，D3 的 Owner static exemption；不主张真机滚动观感） |
| R4 | render | 既有 jsdom render 用例回归（两文件一次 vitest） |

### Decision Lock

| # | 决策 | 依据 / 责任 |
|---|------|------|
| D1 | **修法选择：迁移，不写豁免** —— `StaffOrders.jsx` chips 行改为 `<ScrollView scrollX>` 包裹 `<View className="flex gap-2 whitespace-nowrap">`；不改 `docs/spec/ui/ui.md` §2.1a、不登记存量豁免；chips 子项结构/文案/点击逻辑保持 | 单一 owner 原则 + Issue `proposed_acceptance` 第 1 选项；Architect 锁定 |
| D2 | **页面层静态守卫范围 = `frontend-mobile/src/pages/**`**（递归 `.jsx/.js/.tsx/.ts`，与 #3381 R6 的 `pages/*.jsx` 同口径扩展）；**不扫描** `frontend-mobile/src/pages-weapp/**`（weapp 独立原生页，其中 `pages-weapp/MyLeases.jsx:168` 的 `overflowX:'hidden'` 属纵向 ScrollView 辅助，不在本单横向滚动容器迁移范围）；如需纳入另立 Issue | 范围最小化 + 既有用例事实；Architect 锁定 |
| D3 | **UI static exemption（Owner 豁免）**：R1/R3 为静态源码/构建产物断言（`evidence_type: static`），不适用 `render(` 形状；R2/R4 必须是真实 jsdom `render(` 证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D4 | **守卫保持独立脚本**：`scripts/check-page-horizontal-overflow.sh` 不进 `pre-ready-check.sh` / Makefile（避免验收工具同单改动；后续接入另立 Issue） | 与 #2837 D3 同口径 |
| D5 | **不修改 #3381 已冻结证据与工具**：`scripts/verify-3381.sh`、`scripts/verify-3381-layout.mjs`、`scrollx-contract-3381.test.jsx` 零改动；`taro-shim.js` 零改动；`docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md` 零改动 | Acceptance Freeze + 本单只做代码收敛 |
| D6 | **Check index 诊断登记**：`select-checks.sh --tags "followup:acceptance,code:js,scope:mobile" --files <本单 Files>` 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`；`WARN:CHECK_UNKNOWN_TAG followup:acceptance`、`WARN:CHECK_UNKNOWN_TAG scope:mobile` 及 `WARN:CHECK_CAP` 丢弃的其余模块（未读取）在此显式登记，不静默忽略；`diag-feasibility` 无新增 console 诊断，`fn-contract-check` 不改 async 返回类型/消费方式（`apiFetch` 用法不变） | checks selector 唯一权威 + #346 |
| D7 | **不跑全量套件**：本单只跑 R1–R4 行级命令；全量 `go test ./...` / `npm run smoke` 由 Gate-Board #2450 承担；R3 的 `npm run build:weapp` 是单条 heavy 命令（经 `heavy-run.sh` 取 host 锁），非全量 suite 行 | #2651 吞吐规则 |
| D8 | **既有用例不改写**：R4 回归的 `scroll-pagination-3372.test.jsx` 与 `scrollx-contract-3381.test.jsx` 逐字保持并全绿（`EXISTING_RENDER_UNCHANGED=1`） | 语义不变更 + Issue 固定验收面 |
| D9 | **权威口径**：本单 `historical_baseline` = 修前 `StaffOrders.jsx:169` 普通 `View` + `overflow-x-auto`（仅用于 R1 基线红样与负例自证）；`target_semantics` = §2.1a 的 `<ScrollView scrollX>` 单一 owner 口径，仅 target 进入正向断言 | 本计划锁定 |

### Out of Scope

- 不改 `frontend-mobile/src/pages-weapp/**`（含 `pages-weapp/MyLeases.jsx:168` 的 `overflowX:'hidden'`）：weapp 独立原生页面，非横向滚动容器迁移对象；如需纳入另立 Issue。
- 不改 `docs/spec/ui/ui.md` §2.1a、不加存量豁免、不改 `docs/cases/h5-weapp-differences.md`（已有 A30/C6 与规格口径一致）；无 Core Update。
- 不改 `frontend-mobile/src/taro-shim.js` / `ScrollView` 契约（#3381 已完成用真实 Chromium 验证）、不改 `frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/config/index.js`。
- 不改 `scripts/verify-3381.sh` / `scripts/verify-3381-layout.mjs` / 任何 #3381 冻结证据或验收工具；不把新守卫接入 `pre-ready-check.sh` / Makefile / 其它共享校验器。
- 不改 `StaffOrders.jsx` 的 chips 文案/顺序/样式/点击逻辑、搜索框、订单列表、纵向 `ScrollView scrollY`、底部导航、API 参数格式；不改后端 / API / DB / migration / i18n。
- 不做 `npm run smoke` / `go test ./...` 全量（Gate-Board #2450，D7）。
- 不做 weapp 真机滚动观感/惯性回执；R3 只验证 fresh 构建产物与契约（不写「真机已验证」）。
- 不新增页面、组件、控件或路由；不改 `package.json` / lockfile。

### Files（变更文件清单）

- `frontend-mobile/src/pages/StaffOrders.jsx`（B1：子筛选 chips 行迁移为 `<ScrollView scrollX>` + 内层 `<View className="flex gap-2 whitespace-nowrap">`，移除 `overflow-x-auto`）
- `frontend-mobile/src/taro-shim.js`（**零改动**：H5 `ScrollView scrollX` 契约单一 owner，R2 只读依赖）
- `frontend-mobile/config/index.js`（**零改动**：weapp 构建链不 alias `@tarojs/components`，R3 只读断言）
- `scripts/check-page-horizontal-overflow.sh`（新增：页面层 `overflowX` / `overflow-x-auto` 静态守卫）
- `scripts/verify-3476.sh`（新增：r1–r4 证据 runner，source `scripts/verify-lib.sh`，`verify_lib_finish 3476` 收尾）
- `frontend-mobile/scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`（新增：R2 H5 jsdom `render(` + `fireEvent` 用例）
- `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`（**零改动**：R4 回归面）
- `frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx`（**零改动**：R4 回归面）
- `docs/evidence/3476/plan.md`（本计划存档）
- `docs/evidence/3476/R1-static-guard.txt`
- `docs/evidence/3476/R2-h5-render.txt`
- `docs/evidence/3476/R3-weapp-build.txt`
- `docs/evidence/3476/R4-regression.txt`
- `docs/evidence/3476/evidence.json`
- `docs/evidence/3476/work-summary.md`
- `docs/evidence/3476/changed-files.txt`
- `docs/evidence/3476/pre-ready-3476.json`

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3476.sh r1`（静态守卫）/ `r2`（H5 render）/ `r3`（weapp fresh build 产物）/ `r4`（既有回归）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3476 --summary-file docs/evidence/3476/work-summary.md --changed-files docs/evidence/3476/changed-files.txt --evidence-file docs/evidence/3476/evidence.json --report docs/evidence/3476/pre-ready-3476.json`
- 全量：`go build ./...` 编译冒烟（本单无 Go 改动）；`go test ./...`、`npm run smoke` 由 Gate-Board #2450 波次承担（D7）
- 前端 lint：`cd frontend-mobile && ./node_modules/.bin/eslint src/pages/StaffOrders.jsx scripts/page-smoke/staff-orders-scrollx-3476.test.jsx`（在 R2/R3 或 work 自检执行；要求 `no-undef` 为 0）

### Workload

- Size: M
- Basis: 4 个产品/测试/工具文件（1 个页面源 4 行结构迁移 + 1 个静态守卫脚本 + 1 个 jsdom render 用例 + 1 个证据 runner；零后端/零 API/零 migration/零 DB/零外部依赖）+ 4 条证据行（静态守卫 + H5 render + weapp 构建产物 + 既有回归），按 rubric（3–5 文件、2–4 证据行）计 M；不拆分：页面迁移、守卫与 render 证据互为红绿闭环，拆开会造成旧写法无断言覆盖
- Confidence: high（缺陷点与迁移模式均在本仓有先例；契约 owner 已由 #3381 真实 Chromium 验证；R2/R4 可确定性 jsdom 重现；仅 weapp 真机滚动观感未主张）

*Model: DeepSeek V4.1 Flash 1214*

