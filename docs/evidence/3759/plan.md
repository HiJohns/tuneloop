## Accepted Plan (Rev 1)

Issue: #3759 — [Follow-up of #3746] [Bug][PC] 订单详情退款方式显示原始 wechat_pay 未中文化
Checks-Index: v1
Tags: bug, status:todo, ui, frontend, code:js

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:js,ui,frontend,bug,status:todo" --files "frontend-pc/src/pages/OrderDetail.jsx,frontend-pc/tests/orderDetail-3759.test.mjs,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-detail-refund-method-3759.test.jsx,scripts/verify-3759-ui.mjs,scripts/verify-3759.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG status:todo`（流程/框架标签，登记于 Decision Lock D7，不静默忽略）。
> * `WARN:CHECK_CAP dropped=fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：`frontend-ui-interaction-check` / `render-smoke-check` 由 R1–R3 真实 DOM 渲染断言承担；`frontend-diag` 无 JS 运行时错误/白屏诉求，根因已由源码定位；`diag-feasibility` 本单不新增 console 诊断日志；`i18n-scan` 只复用既有中文映射函数；`presentation-contract` 复用既有 `settlementPresentation.js` / `refundDisplay.js` 单一 owner，不新增映射/拷贝；`api-path-check` 不新增/不改端点；其余未选模块不触发）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `node` / `vitest` / `npm run build` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e80b5bdd`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | PC 订单详情「结算状态与操作」直接把 `settlement.refund_method` 原值渲染到「退款方式」行；文件已 import `formatRefundMethodLabel`（`settlementPresentation.js`）但只用于 `refund_records`，未用于该字段 | `frontend-pc/src/pages/OrderDetail.jsx:28,678-680,721`；`frontend-pc/src/utils/settlementPresentation.js:81-86,316-319` | 数据库/接口原值 `wechat_pay` / `cash_withdrawal` / `gift_points` 直接暴露给用户 |
| F2 | PC 已存在唯一映射 `formatRefundMethodLabel`：`wechat_pay`→`现金退款（微信）`、`cash_withdrawal`→`现金退款`、`gift_points`→`乐币退还`、`prepaid`→`预付点`、空/未知→`退款`（fail-safe） | `frontend-pc/src/utils/settlementPresentation.js:81-86,316-319`；`frontend-pc/tests/settlementPresentation-3746.test.mjs:281-286` | 无需新建映射；只需在展示点调用 |
| F3 | 移动端 H5 订单详情同样直接渲染 `settlement.refund_method`；已 import `formatRefundMethodLabel`（`refundDisplay.js`）但未用于该字段 | `frontend-mobile/src/pages/OrderDetail.jsx:3,1141-1145`；`frontend-mobile/src/utils/refundDisplay.js:4-26` | H5 订单详情存在同类 bug |
| F4 | 移动端 weapp 订单详情同样直接渲染 `order.settlement.refund_method`；已 import `formatRefundMethodLabel`（`refundDisplay.js`）但未用于该字段；`Row` 支持 `valueTestId` | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:3,887-889,1373-1382`；`frontend-mobile/src/utils/refundDisplay.js:4-26` | weapp 订单详情存在同类 bug |
| F5 | 移动端既有映射 `formatRefundMethodLabel` 与 PC 映射语义一致：`wechat_pay`→`现金退款（微信）`、`cash_withdrawal`→`现金退款`、`gift_points`→`乐币退还`、`prepaid`→`预付点`、空/未知→`退款`；既有 `settlementPresentation.test.mjs` 与 `order-refund-split-3584.test.jsx` 已覆盖函数值 | `frontend-mobile/src/utils/refundDisplay.js:4-26`；`frontend-mobile/src/utils/settlementPresentation.test.mjs:215-220`；`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx:156-163` | 不改映射语义；只需接入页面并使空值/未知渲染可断言 |
| F6 | 既有测试盲区：PC #3746 fixture 的 `refund_method` 为 `'wechat'` 且未断言退款方式文案；移动端 #3747 fixture 使用 `wechat_pay` 但未断言 `退款方式` 行或原值是否泄露；#3746/#3747 page-smoke 均未覆盖「`refund_method` 字段渲染中文化」 | `scripts/verify-3746-ui.mjs:178,216,405`；`frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx:94,382,437-452,550,626` | 需补 PC/H5/weapp 真实渲染断言（含空值与未知回退）与回归 |
| F7 | 后端 `settlement.refund_method` 取值（含 `wechat_pay` / `cash_withdrawal` / `gift_points` / `prepaid`）由接口原样返回；本单不改变字段语义 | `backend/models/models.go:311`；`backend/handlers/order.go:255`；`docs/spec/api/api.md:4062,6659` | 只改前端展示层；不改后端/接口/模型 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| PC 订单详情「退款方式」显示原始 `wechat_pay`，需中文化 | 修改 `frontend-pc/src/pages/OrderDetail.jsx` 的「退款方式」行：`formatRefundMethodLabel(settlement.refund_method)`，输出包 `<span data-testid="refund-method">`；复用既有 `formatRefundMethodLabel`（与 `settlementPresentation.js` 既有方法映射同源），不新建映射、不改函数返回语义 |
| 移动端（若展示该字段）统一走中文映射函数 | 修改 H5 `frontend-mobile/src/pages/OrderDetail.jsx`：`<Text data-testid="refund-method" ...>{formatRefundMethodLabel(settlement.refund_method)}</Text>`；修改 weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`：`<Row ... value={formatRefundMethodLabel(order.settlement.refund_method)} valueTestId="refund-method" />`；两端均复用既有 `refundDisplay.js` 的 `formatRefundMethodLabel` |
| 未知值保留可读回退；不改变后端字段语义 | 保持既有映射函数语义：空/未知返回「退款」（fail-safe，不显示原始 snake_case、不误显「微信」）；空字符串时组件维持既有 `&&` 条件不渲染该行；不修改 `backend/**`、映射常量与后端字段 |
| 补 `wechat_pay` / `cash_withdrawal` / `gift_points` / 空值渲染断言 | R1 PC 真实 DOM：`wechat_pay`→`现金退款（微信）`、`cash_withdrawal`→`现金退款`、`gift_points`→`乐币退还`、空值不渲染「退款方式」行、未知→`退款`，且页面文本不出现原值 `wechat_pay`；R2 H5 真实 `render(` 同等断言；R3 weapp 真实 `render(` 同等断言；R4 纯函数/既有回归；R5 lint/build/wxml 探针 |

## 1. 实现设计（实现前锁定）

### 1.1 PC `frontend-pc/src/pages/OrderDetail.jsx`

- 已 import `formatRefundMethodLabel`（第 28 行，来自 `../utils/settlementPresentation`），无需新增 import。
- 「结算状态与操作」卡片的「退款方式」行：
  - 条件保持 `settlement && settlement.refund_method`（空值不渲染行）；
  - 值从原始插值改为 `formatRefundMethodLabel(settlement.refund_method)`，并用 `<span data-testid="refund-method">` 包裹（仅增加稳定 DOM 定位属性，不改变视觉/布局/文案语义）。
  - 目标形态：`<Descriptions.Item label={SETTLEMENT_TEXT.labels.refundMethod}><span data-testid="refund-method">{formatRefundMethodLabel(settlement.refund_method)}</span></Descriptions.Item>`。
- 不改 `settlementPresentation.js` 映射、不改页面其他区块/写入口（`PUT /api/orders/:id/amounts` 保持原样）。

### 1.2 移动端 H5 `frontend-mobile/src/pages/OrderDetail.jsx`

- 已 import `formatRefundMethodLabel`（第 3 行，来自 `../utils/refundDisplay`），无需新增 import。
- 「结算状态与操作」的退款方式行：条件保持 `settlement.refund_method`，文本改为 `formatRefundMethodLabel(settlement.refund_method)`，`<Text>` 增加 `data-testid="refund-method"`。
- 不改 `refundDisplay.js` 映射、不改其它区块。

### 1.3 移动端 weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

- 已 import `formatRefundMethodLabel`（第 3 行，来自 `../../utils/refundDisplay`），无需新增 import。
- 「结算状态与操作」的退款方式行：`<Row label={SETTLEMENT_TEXT.labels.refundMethod} value={formatRefundMethodLabel(order.settlement.refund_method)} valueTestId="refund-method" />`（`Row` 已支持 `valueTestId`，仍只用 Taro `View`/`Text`，不新增原生 HTML 标签）。
- 不改 `refundDisplay.js` 映射、不改其它区块。

### 1.4 测试与证据脚本

1. `frontend-pc/tests/orderDetail-3759.test.mjs`（`node --test`）：
   - 断言 `formatRefundMethodLabel`：`wechat_pay`→`现金退款（微信）`、`cash_withdrawal`→`现金退款`、`gift_points`→`乐币退还`、`prepaid`→`预付点`、`''`→`退款`、`unknown_channel`→`退款`；
   - 源码静态守卫：`OrderDetail.jsx` 含 `formatRefundMethodLabel(settlement.refund_method)` 且不存在原始插值 `>{settlement.refund_method}<`。
2. `scripts/verify-3759-ui.mjs`（沿用 `scripts/verify-3746-ui.mjs` 的 esbuild + headless Chromium `--dump-dom` 模式，不新增测试框架）：
   - 以真实 `OrderDetail` 组件 + MemoryRouter + mock fetch 渲染（真实 DOM），逐个切换 `settlement.refund_method`：
     - `wechat_pay`：`[data-testid="refund-method"]` 文本 === `现金退款（微信）`，页面文本不含 `wechat_pay`；
     - `cash_withdrawal`：文本 === `现金退款`，不含 `cash_withdrawal`；
     - `gift_points`：文本 === `乐币退还`，不含 `gift_points`；
     - `''`：无 `[data-testid="refund-method"]`，页面无「退款方式」行值；
     - `legacy_channel`：文本 === `退款`（未知回退），页面不含 `legacy_channel`；
   - 断言无 JS runtime error；输出 tokens 见 Verification Matrix / Evidence Contract。
3. `frontend-mobile/scripts/page-smoke/order-detail-refund-method-3759.test.jsx`（vitest jsdom + `@testing-library/react` 真实 `render(` + `waitFor`，沿用 `order-detail-settlement-3747.test.jsx` 的 H5 真实 platform / weapp `vi.doMock` platform 模式）：
   - H5 describe（测试名含 `3759 H5`）与 WEAPP describe（测试名含 `3759 WEAPP`）各自用同一组 `refund_method` fixture 渲染订单详情；
   - 断言 `[data-testid="refund-method"]` 文本逐项 === 中文映射；空值无该节点；未知映射 === `退款`；页面文本不含任何原始 snake_case 值；
   - 输出 H5 / WEAPP 两套 tokens；`scripts/verify-3759.sh r2` 用 vitest `-t "3759 H5"` 取 H5 证据，`r3` 用 `-t "3759 WEAPP"` 取 weapp 证据（不同平台各自独立产物，不复用同一证据）。
4. `scripts/verify-3759.sh`（遵循 #3046）：
   - `source scripts/verify-lib.sh`、`verify_lib_provenance 3759`、`verify_lib_finish 3759`、dirty 排除 `docs/evidence/3759` 与 `tmp`；支持 `r1|r2|r3|r4|r5|all`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测/缺失 exit 2；不跑全量 `npm run smoke`；
   - `r1`：`heavy node scripts/verify-3759-ui.mjs` → `docs/evidence/3759/R1-pc-refund-method-render.txt`（emit PC tokens + `PC_RENDER_EXIT=0`）；
   - `r2`：`cd frontend-mobile && heavy npx vitest run scripts/page-smoke/order-detail-refund-method-3759.test.jsx -t "3759 H5"` → `docs/evidence/3759/R2-mobile-h5-refund-method-render.txt`；
   - `r3`：`cd frontend-mobile && heavy npx vitest run scripts/page-smoke/order-detail-refund-method-3759.test.jsx -t "3759 WEAPP"` → `docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt`；
   - `r4`：PC `cd frontend-pc && heavy node --test tests/orderDetail-3759.test.mjs`（`PC_UNIT_TEST_EXIT`）+ `cd frontend-pc && heavy node --test tests/settlementPresentation-3746.test.mjs tests/orderDetail-3515.test.mjs tests/orderAmountEdit-3516.test.mjs`（`PC_EXISTING_TESTS_EXIT`）+ 移动端 `cd frontend-mobile && heavy node --test src/utils/settlementPresentation.test.mjs`（`MOBILE_UNIT_TEST_EXIT`）+ `cd frontend-mobile && heavy npx vitest run scripts/page-smoke/order-detail-settlement-3747.test.jsx scripts/page-smoke/order-refund-split-3584.test.jsx scripts/page-smoke/order-detail-settlement-status-3710.test.jsx scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`（`MOBILE_EXISTING_TESTS_EXIT`）→ `docs/evidence/3759/R4-regression-tests.txt`；
   - `r5`：PC ESLint 改动源文件（`./node_modules/.bin/eslint src/pages/OrderDetail.jsx src/utils/settlementPresentation.js`，统计 `no-undef=0`）+ PC `npm run build`；移动端 Node 22 ESLint 改动源文件（`./node_modules/.bin/eslint src/pages/OrderDetail.jsx src/pages-weapp/order-detail/OrderDetail.jsx src/utils/refundDisplay.js`，统计 `no-undef=0`）+ 清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5` / `npm run build:weapp` + wxml 原生 HTML 探针（grep 命中文件数=0）→ `docs/evidence/3759/R5-lint-build.txt`。
5. `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3759.sh all` 生成 R1–R5 产物、`docs/evidence/3759/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3759/pre-ready-3759.json`。

### 被翻转的既有断言（语义变更强制清单）

- 无既有断言被翻转：既有 `settlementPresentation-3746.test.mjs` / `order-refund-split-3584.test.jsx` / `settlementPresentation.test.mjs` 对 `formatRefundMethodLabel` 的断言保持成立（本单复用既有映射，不改变返回值）；既有 #3746/#3747 页面测试未断言 `refund_method` 显示原值，保持兼容。仅新增本单断言。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC 订单详情「退款方式」显示 `wechat_pay` | 订单 `settlement.refund_method='wechat_pay'` 时打开 `/orders/:id` | `OrderDetail.jsx` 直接插值 `settlement.refund_method`，未调用已 import 的 `formatRefundMethodLabel` | #3746 UI fixture 用 `refund_method='wechat'` 且未断言退款方式文案 | `frontend-mobile/src/pages/OrderDetail.jsx:1144`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:888` 同类原始插值 | 前端展示层（页面调用既有 presentation owner 映射函数） | 修复前 R1 可见原值 `wechat_pay` → 断言失败；修复后见中文映射且原值不出现 | R1 真实 Chromium DOM 断言 + R4 纯函数/回归持续验证 |
| H5 订单详情「退款方式」显示 `wechat_pay` | 移动端订单详情 `settlement.refund_method` 为原值 | H5 `OrderDetail.jsx` 直接渲染原值，未调用既有 `refundDisplay.formatRefundMethodLabel` | #3747 page-smoke fixture 虽含 `wechat_pay`，但未断言退款方式行中文/原值泄露 | PC 与 weapp 同类展示点 | 前端展示层（复用 `refundDisplay.js` 单一 owner） | 修复前 R2 行文本为 `wechat_pay`；修复后为 `现金退款（微信）` | R2 vitest jsdom 真实 render 固定断言 + R4 既有 page-smoke 回归 |
| weapp 订单详情「退款方式」显示 `wechat_pay` | weapp 订单详情 `order.settlement.refund_method` 为原值 | weapp `OrderDetail.jsx` 的 `Row value` 直接传原值，未调用既有映射 | #3747 weapp 用例未断言该行文本 | PC 与 H5 同类展示点 | 前端展示层（weapp `Row` 调用既有映射，`valueTestId` 定位） | 修复前 R3 行文本为 `wechat_pay`；修复后为 `现金退款（微信）` | R3 weapp 真实 render 断言 + R5 weapp 构建/wxml 探针 |
| 退款方式值 `cash_withdrawal` / `gift_points` 未中文化 | 结算退款方式为其他后端枚举值 | 同一原始插值问题 | 既有测试只覆盖 `refund_records.method` 映射，不覆盖 `settlement.refund_method` 展示 | 三个页面同一行 | 前端展示层（统一调用映射函数） | 修复前对应原值可见；修复后分别为 `现金退款` / `乐币退还`，原值不出现 | R1/R2/R3 对每种枚举值逐一断言 |
| 空 `refund_method` 渲染空行或误显「退款」 | `settlement.refund_method=''` 或缺省 | 组件用 `&&` 条件本应隐藏行；若改成无条件渲染会新增空行 | 既有 fixture 虽有空值但未断言该行不存在/无原值 | 三个页面同一条件分支 | 前端展示层（保留条件渲染 + 映射函数空值回退） | 修复后空值不出现 `refund-method` 行且页面无原值/无额外「退款」行；若条件被破坏则 token=0 | R1/R2/R3 空值 DOM 断言 + 纯函数空值断言 |
| 未知 `refund_method` 暴露原值 | 后端返回未来新增枚举（如 `legacy_channel`） | 原始插值会把未知枚举直接暴露；仅靠映射表查不到时需 fail-safe | 既有纯函数测试有未知回退但页面未接入映射 | 三个页面同一行 | 前端展示层（既有映射返回「退款」fail-safe） | 修复后未知值渲染 `退款` 且原值不出现；若回退为原值则 token=0 | R1/R2/R3 未知值 fixture 断言 + PC/移动纯函数回归 |
| PC 与移动端映射语义漂移 | 两端各自维护映射模块 | PC `settlementPresentation.js` 与移动 `refundDisplay.js` 独立 owner（既有架构） | 无跨端一致性断言 | 三端展示点 | 复用各自既有 owner，不复制新映射；测试对三端使用同一组期望值 | 任一平台值与期望不一致 → 对应 R1/R2/R3 token=0 | R1–R3 同一 fixture 期望表；R4 两套纯函数回归 |
| 后端字段语义被前端改动波及 | 误改 `refund_method` 存储值或 API 响应 | 根因仅展示层；若在后端重命名/改值会破坏历史数据/契约 | 本单不应触碰后端 | `backend/models/models.go`、`handlers/order.go` | Out of Scope 锁定不改后端；仅前端消费原值 | 若有意/无意修改后端文件 → P6 scope fail / 审计 REJECT | Files allowlist + Out of Scope + R4 既有后端无关回归 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 订单详情退款方式中文化（真实 DOM 渲染） | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/settlementPresentation.js`、`scripts/verify-3759-ui.mjs`、`scripts/verify-3759.sh` | `bash scripts/verify-3759.sh r1`（esbuild + headless Chromium 真实 DOM 渲染；`node scripts/verify-3759-ui.mjs`） | `settlement.refund_method` 分别为 `wechat_pay` / `cash_withdrawal` / `gift_points` / 空值 / 未知值 | PC `/orders/:id` | `[data-testid="refund-method"]` 依次显示 `现金退款（微信）` / `现金退款` / `乐币退还`；空值无该行；未知显示 `退款`；页面文本不出现任何原始 snake_case 值；无 JS 错误；tokens `PC_REFUND_METHOD_WECHAT=1` `PC_REFUND_METHOD_CASH=1` `PC_REFUND_METHOD_GIFT=1` `PC_REFUND_METHOD_EMPTY=1` `PC_REFUND_METHOD_UNKNOWN=1` `PC_RAW_METHOD_ABSENT=1` `PC_NO_JS_ERRORS=1` `PC_RENDER_EXIT=0` | `bash scripts/verify-3759.sh r1` → `docs/evidence/3759/R1-pc-refund-method-render.txt` |
| R2 移动端 H5 订单详情退款方式中文化（真实 render 渲染） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/scripts/page-smoke/order-detail-refund-method-3759.test.jsx`、`scripts/verify-3759.sh` | `bash scripts/verify-3759.sh r2`（vitest jsdom 真实 `render(` + `waitFor`；`-t "3759 H5"`） | `settlement.refund_method` 分别为 `wechat_pay` / `cash_withdrawal` / `gift_points` / 空值 / 未知值 | 移动端 H5 订单详情 | 真实 DOM 中 `[data-testid="refund-method"]` 显示对应中文；空值无该行；未知 `退款`；页面文本不出现原始值；tokens `H5_REFUND_METHOD_WECHAT=1` `H5_REFUND_METHOD_CASH=1` `H5_REFUND_METHOD_GIFT=1` `H5_REFUND_METHOD_EMPTY=1` `H5_REFUND_METHOD_UNKNOWN=1` `H5_RAW_METHOD_ABSENT=1` `H5_RENDER_EXIT=0` | `bash scripts/verify-3759.sh r2` → `docs/evidence/3759/R2-mobile-h5-refund-method-render.txt` |
| R3 移动端 weapp 订单详情退款方式中文化（真实 render 渲染） | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/utils/refundDisplay.js`、`frontend-mobile/scripts/page-smoke/order-detail-refund-method-3759.test.jsx`、`scripts/verify-3759.sh` | `bash scripts/verify-3759.sh r3`（vitest jsdom + weapp platform mock 真实 `render(` + `waitFor`；`-t "3759 WEAPP"`） | `order.settlement.refund_method` 分别为 `wechat_pay` / `cash_withdrawal` / `gift_points` / 空值 / 未知值 | 移动端 weapp 订单详情 | 真实 DOM 中 `[data-testid="refund-method"]` 显示对应中文；空值无该行；未知 `退款`；页面文本不出现原始值；tokens `WEAPP_REFUND_METHOD_WECHAT=1` `WEAPP_REFUND_METHOD_CASH=1` `WEAPP_REFUND_METHOD_GIFT=1` `WEAPP_REFUND_METHOD_EMPTY=1` `WEAPP_REFUND_METHOD_UNKNOWN=1` `WEAPP_RAW_METHOD_ABSENT=1` `WEAPP_RENDER_EXIT=0` | `bash scripts/verify-3759.sh r3` → `docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt` |
| R4 映射纯函数与既有回归 | `frontend-pc/tests/orderDetail-3759.test.mjs`、`frontend-pc/tests/settlementPresentation-3746.test.mjs`、`frontend-pc/tests/orderDetail-3515.test.mjs`、`frontend-pc/tests/orderAmountEdit-3516.test.mjs`、`frontend-mobile/src/utils/settlementPresentation.test.mjs`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`、`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`、`scripts/verify-3759.sh` | `bash scripts/verify-3759.sh r4`（PC `node --test` 定向文件 + 移动端 `node --test` 纯函数 + 移动端 vitest 定向 page-smoke 回归） | fix commit 后干净工作树；既有测试保持兼容；新增纯函数断言覆盖 wechat_pay/cash_withdrawal/gift_points/prepaid/空/未知 | PC + 移动端 H5/weapp（回归） | `PC_UNIT_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `MOBILE_UNIT_TEST_EXIT=0` `MOBILE_EXISTING_TESTS_EXIT=0` `R4_REGRESSION_EXIT=0`；既有断言无翻转、无回归 | `bash scripts/verify-3759.sh r4` → `docs/evidence/3759/R4-regression-tests.txt` |
| R5 PC/移动端 ESLint、fresh 构建与 weapp wxml 原生 HTML 探针 | `frontend-pc/src/pages/OrderDetail.jsx`、`frontend-pc/src/utils/settlementPresentation.js`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/utils/refundDisplay.js`、`scripts/verify-3759.sh` | `bash scripts/verify-3759.sh r5`（Node 22 ESLint 改动源文件 + PC `npm run build` + 移动端 fresh `npm run build:h5` / `npm run build:weapp` + wxml 原生 HTML 探针） | fix commit 后干净工作树；Node 22；`frontend-pc/node_modules` 与 `frontend-mobile/node_modules` 可用 | PC 构建 + 移动端 H5/weapp 构建产物 | `PC_ESLINT_EXIT=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `MOBILE_WEAPP_RAW_HTML_COUNT=0` `R5_LINT_BUILD_EXIT=0` | `bash scripts/verify-3759.sh r5` → `docs/evidence/3759/R5-lint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | esbuild + headless Chromium 真实 DOM 渲染（PC `render(` / DOM 文本与 testid 断言，含负例） |
| R2 | render | vitest jsdom 真实 `render(` + `waitFor`（移动端 H5 订单详情） |
| R3 | render | vitest jsdom + weapp platform mock 真实 `render(` + `waitFor`（移动端 weapp 订单详情） |
| R4 | static | `node --test` / vitest 定向回归与纯函数断言退出码（无 UI 行为声称；UI 行为由 R1–R3 render 承担） |
| R5 | static | Node 22 ESLint + fresh 构建 + wxml 探针退出码（无 UI 行为声称；UI static exemption / Owner 豁免见 Decision Lock D4） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `OrderDetail` 订单对象：`settlement.refund_method` 依次 `wechat_pay` / `cash_withdrawal` / `gift_points` / `''` / `legacy_channel`；最小合法 `fee_detail` 与状态字段 | `bash scripts/verify-3759.sh r1`（esbuild + headless Chromium 真实 DOM 渲染 `OrderDetail`，`--dump-dom` 读取 testid 与 body 文本） | `docs/evidence/3759/R1-pc-refund-method-render.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_REFUND_METHOD_WECHAT=1` `PC_REFUND_METHOD_CASH=1` `PC_REFUND_METHOD_GIFT=1` `PC_REFUND_METHOD_EMPTY=1` `PC_REFUND_METHOD_UNKNOWN=1` `PC_RAW_METHOD_ABSENT=1` `PC_NO_JS_ERRORS=1` `PC_RENDER_EXIT=0`；标签「退款方式」在非空 fixture 出现，值逐字等于期望中文 | 仍渲染原值 `wechat_pay`/`cash_withdrawal`/`gift_points`/`legacy_channel`；空值仍出现 `[data-testid="refund-method"]` 或空「退款方式」行；未知值渲染原值而非 `退款`；页面含任一原始 snake_case；有 JS error → 对应 token=0 |
| R2 | 订单 fixture `settlement.refund_method` 依次 `wechat_pay` / `cash_withdrawal` / `gift_points` / `''` / `legacy_channel`；沿用 `order-detail-settlement-3747.test.jsx` 的 H5 真实 platform + `installFetchMock` | `bash scripts/verify-3759.sh r2`（vitest jsdom 真实 `render(` + `waitFor`，`-t "3759 H5"`） | `docs/evidence/3759/R2-mobile-h5-refund-method-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_REFUND_METHOD_WECHAT=1` `H5_REFUND_METHOD_CASH=1` `H5_REFUND_METHOD_GIFT=1` `H5_REFUND_METHOD_EMPTY=1` `H5_REFUND_METHOD_UNKNOWN=1` `H5_RAW_METHOD_ABSENT=1` `H5_RENDER_EXIT=0` | H5 DOM 显示原始 `wechat_pay`/其他 snake_case；空值出现空「退款方式」行；未知值非 `退款`；任一映射值不匹配 → 对应 token=0 |
| R3 | 订单 fixture 同 R2；weapp `vi.doMock('../../src/platform')` 调 `platform/index.weapp.js` + Taro request spy；`order.settlement.refund_method` 五态 | `bash scripts/verify-3759.sh r3`（vitest jsdom + weapp platform mock 真实 `render(` + `waitFor`，`-t "3759 WEAPP"`） | `docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_REFUND_METHOD_WECHAT=1` `WEAPP_REFUND_METHOD_CASH=1` `WEAPP_REFUND_METHOD_GIFT=1` `WEAPP_REFUND_METHOD_EMPTY=1` `WEAPP_REFUND_METHOD_UNKNOWN=1` `WEAPP_RAW_METHOD_ABSENT=1` `WEAPP_RENDER_EXIT=0` | weapp `Row` 显示原始 snake_case；空值出现空行；未知值非 `退款`；任一期望中文不匹配 → 对应 token=0 |
| R4 | fix commit 后干净工作树；新增 PC 纯函数/源码守卫测试 + 既有 PC/移动端映射与订单详情回归文件 | `bash scripts/verify-3759.sh r4`（PC `node --test` + 移动端 `node --test` + 移动端 vitest 4 个 page-smoke 文件） | `docs/evidence/3759/R4-regression-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_UNIT_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `MOBILE_UNIT_TEST_EXIT=0` `MOBILE_EXISTING_TESTS_EXIT=0` `R4_REGRESSION_EXIT=0` | 任一测试文件失败/缺失；纯函数映射断言失败；既有 #3746/#3747/#3710/#3619/#3584 page-smoke 回归失败 → 对应 token 非 0 |
| R5 | fix commit 后干净工作树；Node 22 + 两套 `node_modules`；改动源文件；清空 `dist-h5`/`dist-weapp` 后 fresh 构建 | `bash scripts/verify-3759.sh r5`（ESLint + PC build + 移动端 build:h5/build:weapp + wxml 探针） | `docs/evidence/3759/R5-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `MOBILE_WEAPP_RAW_HTML_COUNT=0` `R5_LINT_BUILD_EXIT=0` | ESLint error/no-undef；PC 或 H5/weapp build 非 0；wxml 非 base 命中原生 HTML 交互/媒体标签计数非 0；任一 token 非期望值 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3759`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 8 token；R2 7 token；R3 7 token；R4 5 token；R5 7 token（与 Evidence Contract 逐字一致）。
- title/section order：三端「退款方式」行标签文案均为 `SETTLEMENT_TEXT.labels.refundMethod` = `退款方式`；非空 fixture 行值逐字为 `现金退款（微信）` / `现金退款` / `乐币退还` / `退款`；空值行不渲染。
- ID set negative：页面文本不得出现 `wechat_pay`、`cash_withdrawal`、`gift_points`、`prepaid`、`legacy_channel`（`PC_RAW_METHOD_ABSENT=1` / `H5_RAW_METHOD_ABSENT=1` / `WEAPP_RAW_METHOD_ABSENT=1`）。
- language：用户面中文映射，不得混入原始英文枚举名；未知值 fail-safe 为「退款」，不得回退「微信」。
- derived values：直接使用既有 `formatRefundMethodLabel` 返回值，不在页面做字符串替换/新映射；空值条件渲染保持原逻辑。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3759` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3759/R1-pc-refund-method-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3759/R2-mobile-h5-refund-method-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3759/R4-regression-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3759/R5-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3759.sh r1` | `docs/evidence/3759/R1-pc-refund-method-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_REFUND_METHOD_WECHAT=1` `PC_REFUND_METHOD_CASH=1` `PC_REFUND_METHOD_GIFT=1` `PC_REFUND_METHOD_EMPTY=1` `PC_REFUND_METHOD_UNKNOWN=1` `PC_RAW_METHOD_ABSENT=1` `PC_NO_JS_ERRORS=1` `PC_RENDER_EXIT=0` | 8 个 token 取断言列值 | 显示原值 `wechat_pay` 或其他 snake_case；空值出现退款方式行；未知值非「退款」；页面有 JS 错误；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3759.sh r2` | `docs/evidence/3759/R2-mobile-h5-refund-method-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_REFUND_METHOD_WECHAT=1` `H5_REFUND_METHOD_CASH=1` `H5_REFUND_METHOD_GIFT=1` `H5_REFUND_METHOD_EMPTY=1` `H5_REFUND_METHOD_UNKNOWN=1` `H5_RAW_METHOD_ABSENT=1` `H5_RENDER_EXIT=0` | 7 个 token 取断言列值 | H5 显示原始 snake_case；空值出现行；未知值非「退款」；任一映射值不匹配；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3759.sh r3` | `docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`WEAPP_REFUND_METHOD_WECHAT=1` `WEAPP_REFUND_METHOD_CASH=1` `WEAPP_REFUND_METHOD_GIFT=1` `WEAPP_REFUND_METHOD_EMPTY=1` `WEAPP_REFUND_METHOD_UNKNOWN=1` `WEAPP_RAW_METHOD_ABSENT=1` `WEAPP_RENDER_EXIT=0` | 7 个 token 取断言列值 | weapp 显示原始 snake_case；空值出现行；未知值非「退款」；任一映射值不匹配；任一 token 反向 | dev |
| R4 | `bash scripts/verify-3759.sh r4` | `docs/evidence/3759/R4-regression-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_UNIT_TEST_EXIT=0` `PC_EXISTING_TESTS_EXIT=0` `MOBILE_UNIT_TEST_EXIT=0` `MOBILE_EXISTING_TESTS_EXIT=0` `R4_REGRESSION_EXIT=0` | 5 个 token 取断言列值 | 任一测试文件失败/缺失；既有回归失败；纯函数映射断言失败；任一 token 非 0 | dev |
| R5 | `bash scripts/verify-3759.sh r5` | `docs/evidence/3759/R5-lint-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_ESLINT_EXIT=0` `PC_BUILD_EXIT=0` `MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `MOBILE_WEAPP_RAW_HTML_COUNT=0` `R5_LINT_BUILD_EXIT=0` | 7 个 token 取断言列值 | ESLint error/no-undef；PC 或 H5/weapp build 非 0；wxml 原生 HTML 标签计数非 0；任一 token 非期望值 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3759 正文（现象/期望/验收建议）；② 既有展示映射单一 owner：`frontend-pc/src/utils/settlementPresentation.js:81-86,316-319`（`formatRefundMethodLabel`）与 `frontend-mobile/src/utils/refundDisplay.js:4-26`（`formatRefundMethodLabel`）；③ 既有字段契约：`docs/spec/ui/ui.md:1667,1690-1718,4673-4675`（`settlement.refund_method` 只读；退款渠道中文映射表；界面不展示原始 method）；`docs/spec/api/api.md:4062,6659`；`backend/models/models.go:311`、`backend/handlers/order.go:255`（后端原值不改）；④ 现有展示点：§0 F1/F3/F4（`git grep -n refund_method -- frontend-pc/src frontend-mobile/src` 确认仅这三处展示，不含其他页面）；⑤ 既有测试真值：§0 F5/F6。
- **差异核对**：`git fetch origin --prune`；baseline `origin/develop`=`0e80b5bdd`；如 `/work` 发现基线已漂移或同文件存在冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改后端路由，仅消费既有字段）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go:785`；`handlers.GetOrder` | 读取 `settlement.refund_method` 等既有字段，展示时按映射函数中文化 |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3759/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Node/vitest/build/eslint/全量 pre-ready/未创建 worktree；运行期证据由 `/work` 在 heavy 结点执行。盲区：jsdom 不执行真实布局/微信导航栈，但可验证 Taro 组件文本、`data-testid` 与条件渲染；weapp 原生 HTML 由 R5 编译产物 wxml 探针兜底；PC headless Chromium 验证真实 DOM 文本/无 JS 错误；ESLint 忽略 `*.test.*`，测试由 `node --test`/vitest 执行验证。
- **执行顺序**：改 PC `OrderDetail.jsx` → 改 H5 `OrderDetail.jsx` → 改 weapp `OrderDetail.jsx` → 新增 PC 测试与 PC DOM 脚本 → 新增移动端 H5/weapp page-smoke 测试 → 新增 `scripts/verify-3759.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3759.sh all` → 生成 `docs/evidence/3759/plan.md`/`evidence.json`/`pre-ready-3759.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 映射单一来源：PC 复用 `frontend-pc/src/utils/settlementPresentation.js` 的 `formatRefundMethodLabel`；移动端 H5/weapp 复用 `frontend-mobile/src/utils/refundDisplay.js` 的 `formatRefundMethodLabel`；不新建映射、不改映射常量/返回语义 | Architect（Issue 期望 + 既有 owner） | 已锁定：R1/R2/R3 映射值与既有纯函数一致；R4 既有映射测试通过 | 无 |
| D2 展示范围：三端订单详情「退款方式」行全部中文化；`git grep refund_method -- frontend-pc/src frontend-mobile/src` 仅此三处展示；不改其他页面/后端/文档 | Architect（Issue 验收建议） | 已锁定：Files allowlist 仅三产品文件；R4/R5 回归通过 | 无 |
| D3 空值/未知回退：沿用既有函数 `空/未知 → 退款`（fail-safe，不显示原值/不误显微信）；组件保留 `&&` 条件使空值不渲染行；测试同时断言函数回退与空值 DOM 不渲染 | Architect（既有 `settlementPresentation-3746.test.mjs:285-286`、`settlementPresentation.test.mjs:219-220` 语义） | 已锁定：R1/R2/R3 `*_METHOD_EMPTY=1` / `*_METHOD_UNKNOWN=1`；R4 纯函数断言 | 无 |
| D4 静态行证据说明：R4/R5 为回归/lint/build/wxml 命令退出码，不声称 UI 行为；UI 行为由 R1–R3 真实 DOM render 承担；R4/R5 适用 UI static exemption / Owner 豁免（不替代 R1–R3） | Architect | 已锁定：Evidence Types 标注 static；Decision Lock 本行记录豁免 | 无 |
| D5 Core 文档一致性：`docs/spec/ui/ui.md` 已定义退款渠道中文映射与只读字段，无与任务冲突口径；本单仅修复展示调用点，不改核心文档，无需 `## Core Update` | Architect（core-doc-check 只读核对） | 已锁定：不修改 `docs/spec/ui/ui.md` 与其它核心文档 | 无 |
| D6 全量 smoke 边界：不跑全量 `npm run smoke`（超范围/耗时）；运行新增 H5/weapp 测试 + 受影响 page-smoke 文件 + PC 既有测试；全量回归由批次 gate 承担（本单为独立 follow-up，R5 仍做 PC 与 H5/weapp fresh 构建） | Architect（沿用 #3762 模式） | 已锁定：R4 定向回归 + R5 构建通过 | 无 |
| D7 检查模块/标签登记：`WARN:CHECK_UNKNOWN_TAG frontend` / `status:todo` 为流程/框架标签；selector 返回 5 模块（baseline 3 + `frontend-diag` + `diag-feasibility`）；`checks_applied` 按此写入；drop 模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |

## Out of Scope

- 不修改后端任何代码/字段/模型/路由/计算（`settlement.refund_method` 原值语义保持不变）；不新增后端字段。
- 不修改 `frontend-pc/src/utils/settlementPresentation.js` 与 `frontend-mobile/src/utils/refundDisplay.js` 的既有映射常量/返回语义（只读复用）。
- 不修改 `frontend-pc`/`frontend-mobile` 中除三端 `OrderDetail.jsx` 展示调用外的页面区块、样式、路由、写入口与弹窗；不修改 Payment/ReturnSettlement/MessageDetail 等未展示该字段的页面。
- 不修改 `docs/spec/ui/ui.md` 或其它核心/规格文档（无冲突、无 Core Update）；不改数据库/迁移。
- 不运行全量 `npm run smoke` / 全量 Go gate / 全量 pre-ready（analyze 只读；行级证据只跑定向测试、ESLint、fresh 构建与 wxml 探针）。
- 不引入新设计系统/新测试框架/新依赖；不照搬原型代码。

### Workload

- Size: M
- Basis: 3 个产品源文件（PC/H5/weapp 各一处展示点）+ 2 个新增测试文件（PC node --test + 移动 H5/weapp page-smoke）+ 2 个证据脚本（`verify-3759-ui.mjs` / `verify-3759.sh`）+ 5 行证据产物 + 持久 gate；跨 PC/H5/weapp 三端展示与回归；无后端/迁移/新端点/外部依赖
- Confidence: high

### Files（变更文件清单）

实现与既有映射复用（不改映射常量）：

- `frontend-pc/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-pc/src/utils/settlementPresentation.js`
- `frontend-mobile/src/utils/refundDisplay.js`

测试与证据 runner：

- `frontend-pc/tests/orderDetail-3759.test.mjs`
- `frontend-mobile/scripts/page-smoke/order-detail-refund-method-3759.test.jsx`
- `scripts/verify-3759-ui.mjs`
- `scripts/verify-3759.sh`
- `frontend-pc/tests/settlementPresentation-3746.test.mjs`
- `frontend-pc/tests/orderDetail-3515.test.mjs`
- `frontend-pc/tests/orderAmountEdit-3516.test.mjs`
- `frontend-mobile/src/utils/settlementPresentation.test.mjs`
- `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`

证据与报告：

- `docs/evidence/3759/R1-pc-refund-method-render.txt`
- `docs/evidence/3759/R2-mobile-h5-refund-method-render.txt`
- `docs/evidence/3759/R3-mobile-weapp-refund-method-render.txt`
- `docs/evidence/3759/R4-regression-tests.txt`
- `docs/evidence/3759/R5-lint-build.txt`
- `docs/evidence/3759/plan.md`
- `docs/evidence/3759/evidence.json`
- `docs/evidence/3759/pre-ready-3759.json`

*Model: deepseek-v4.1-flash*

