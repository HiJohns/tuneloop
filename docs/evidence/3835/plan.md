## Accepted Plan (Rev 2)

Issue: #3835 — [UX][H5] 支付确认页「使用乐币」数字输入框缺少内边距/高度不足
Checks-Index: v1

> **Rev 2（plan_gap 修订，R3 baseline 排除）**：`origin/develop` 上既有 `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59` 仍断言 AccountSelect 标题「选择账户」，与 #3792（`79a559a55`）已生效的 `frontend-mobile/src/pages/AccountSelect.jsx:127,174`「选择登录点」不一致（与本单无关；修复由 #3817 Accepted Plan Rev 2 D13 持有）。Rev 2 仅将 R3 的全量 `npm run smoke` 命令限定为 `--exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（D9 登记），产品设计、R1/R2/R4 与 token 取值均不变；`/work` 按 Rev 2 重跑 `bash scripts/verify-3835.sh all`。
Tags: enhancement, status:todo, size:S, ui, frontend, code:js, scope:mobile

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S,ui,frontend,code:js" --files "frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages-weapp/payment/Payment.jsx,frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx,scripts/verify-3835.sh,docs/evidence/3835/plan.md,docs/evidence/3835/evidence.json,docs/evidence/3835/pre-ready-3835.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`、`WARN:CHECK_UNKNOWN_TAG frontend`（流程/规模/框架标签，不是 checks 模块，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` / `render-smoke-check` 由 R1/R2 真实 jsdom `render(` + `fireEvent` + `screen` + `waitFor` 承担；`i18n-scan` 复用既有中文文案常量，不新增文案键；`presentation-contract` 不新增 section/locale/export 体系；`api-path-check` / `contract-check` 本单不改 API/请求/响应/后端文件；`diag-feasibility` / `fn-contract-check` 不新增 console 诊断、不改异步函数返回类型消费；其余未选模块按不触发处理）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint.sh` / `contract-tokens.sh`），未运行 `node` / `npm` / `eslint` / `vitest` / `vite build` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（最近批次至 #3819/#3818，无与 #3835 冲突结论）。

## 0. 现状核对（只读，baseline `origin/develop` @ `bb5c95fbb`）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | H5 支付确认页「使用乐币」数字输入框仅用 Tailwind class `flex-1 border border-zinc-200 rounded-lg px-2 py-1 text-right`，无显式 `height`/`padding`/`fontSize` 内联样式；同页优惠码输入框为 `flex-1 border border-zinc-200 rounded-lg px-3 py-2 text-sm`（更大内边距与字号） | `frontend-mobile/src/pages/Payment.jsx:271-275`（乐币输入框）；`frontend-mobile/src/pages/Payment.jsx:296-302`（优惠码输入框） | 缺陷本体：两输入框 padding/font-size 不一致且乐币输入框缺少显式高度兜底，H5 渲染高度塌陷、内容贴边 |
| F2 | 乐币输入框外层容器 `flex-1 flex items-center gap-2` 无显式高度/对齐兜底；`<input type="number">` 在 H5 为原生 DOM（`Payment.jsx` 直接写 `<input>`，非 Taro `Input`） | `frontend-mobile/src/pages/Payment.jsx:269-276` | 修复必须在 H5 原生 `<input>` 上给显式内联样式并保留可输入/限值逻辑 |
| F3 | weapp 支付页为独立实现（`pages-weapp/payment/Payment.jsx`），乐币 `Input` 已有内联 `padding: '6px 10px', fontSize: 13` 但无显式 `height`，与同页 weapp 优惠码 `Input` `padding: '8px 12px', fontSize: 13` 不一致 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:677-680`；`frontend-mobile/src/pages-weapp/payment/Payment.jsx:713-718` | 按 Issue「weapp 同结构同步检查」同步对齐乐币输入框 padding/height 与优惠码输入框一致（仅样式，不改逻辑） |
| F4 | 支付页现有 page-smoke 测试覆盖乐币纯 0 元 prepay 分支、乐币入口类型、信用/短款等行为，但无任何输入框样式/一致性断言 | `frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx`；`payment-gift-entry-3582.test.jsx`；`payment-membership-3400.test.jsx` | 测试盲区：padding/height 塌陷未被覆盖；需新增样式契约渲染测试 |
| F5 | 既有 page-smoke 测试使用 vitest + jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor`，`Payment` 在 jsdom 可真实渲染；weapp 支付页经 `scripts/page-smoke/taro-stub.js` 渲染为 `<input>` | `frontend-mobile/vitest.config.js:1-20`；`frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx:27-135,188-210` | R1/R2 渲染测试可直接复用既有 fetch 桩与 Taro input 事件模式 |
| F6 | 核心文档核对：`docs/spec/ui/ui.md` 未规定支付页乐币输入框像素高度/内边距；`docs/cases/h5-weapp-differences.md` 无本单平台分歧（两端同对齐同一输入框样式语义，无新增能力差异） | `docs/spec/ui/ui.md` 支付确认页相关章节；`docs/cases/h5-weapp-differences.md` | 无核心文档冲突，无 `## Core Update`；不改核心文档/README/后端/迁移 |
| F7 | 构建产物语义：Taro H5 `build:h5` 产出 `dist-h5/js/app.js`（无 HTML 入口）；发布 H5 用 vite `npm run build` 产出 `dist/index.html`；weapp `npm run build:weapp` 产出 `dist-weapp/pages-weapp/payment/index.js` 与 wxml | `frontend-mobile/config/index.js:15`；`frontend-mobile/package.json`；`Makefile:227`；前例 `docs/evidence/3795/plan.md` F9 | R4 三构建各自断言真实产物，并跑 weapp wxml 原生 HTML 探针 |
| F8 | 基线 smoke 陈旧断言（与本单无关）：`h5-page-header-pages-3765.test.jsx:59` 的 AccountSelect 条目仍断言标题「选择账户」，而 #3792（`79a559a55`）已把 `AccountSelect.jsx:127,174` 的 H5 页头/页面标题改为「选择登录点」；全量 `npm run smoke` 在基线确定性 1 failed（`renders title + back for AccountSelect`） | `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59`；`frontend-mobile/src/pages/AccountSelect.jsx:127,174`；`docs/evidence/3817/plan.md`（Accepted Plan Rev 2 D13） | R3 全量 smoke 强门禁被无关基线漂移阻塞；Rev 2 按 D9 在 R3 排除该文件，fixture 修正由 #3817 Rev 2 D13 持有，本单不改该测试 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 | 具体处置步骤 |
|---|---|
| 乐币输入框缺少内边距、高度明显不足 | D1：H5 `Payment.jsx` 抽出显式内联输入样式常量（`height: 38`、`padding: '8px 12px'`、`fontSize: 14`、`lineHeight: '20px'`、`boxSizing: 'border-box'`），乐币数字输入框与优惠码输入框共用同一常量（乐币额外 `textAlign: 'right'`），不依赖 Tailwind class 生成；R1 真实渲染断言行内样式契约 |
| 与同页优惠码输入框保持一致 | D1 + D1b：H5 两输入框共用同一内联样式对象；weapp 两 `Input` 同步为 `height: 38`、`padding: '8px 12px'`、`fontSize: 13`、`lineHeight: '20px'`、`boxSizing: 'border-box'`；R1/R2 断言乐币与优惠码两输入框 height/padding/fontSize/lineHeight/boxSizing 完全一致 |
| 不依赖可能被覆盖/未生成的类名 | D1：乐币与优惠码输入框的视觉关键属性全部写入内联 `style`；删除冲突的 Tailwind padding/font class（仅保留不影响尺寸的既有语义或直接移除），R1 负例断言旧 class-only 输入的 style 契约判红（`R1_H5_NEGATIVE_OLD_STYLE_RED=1`） |
| 补 H5 真实渲染或截图验证 | R1：`payment-gift-input-3835.test.jsx` 真实 `render(` Payment（`MemoryRouter /payment?type=rent&id=...` + `/pay/calculate` 钱包桩返回可抵乐币），`fireEvent.change` 输入 `12` 断言可输入可读值；截图像素观感归 acceptance 人工确认（Decision Lock D7 / Out of Scope） |
| weapp 同结构同步检查 | D1b + R2：weapp `pages-weapp/payment/Payment.jsx` 乐币 `Input` 同步对齐内联样式；R2 weapp env 真实 `render(` + `fireEvent`/`onInput` 断言同样 style 契约与负例判红 |
| 数值可读、可点击、不贴边 | R1/R2 断言 `height: 38` + `padding: '8px 12px'` + `boxSizing: 'border-box'`（内容不贴边）且输入值可更新（可点击/可输入）；负例旧样式缺 height/padding 判红 |
| 无回归 | R3：改动文件 ESLint `no-undef=0` + 排除 D9 登记基线陈旧测试（`h5-page-header-pages-3765.test.jsx`）后的既有 page-smoke 回归；R4：fresh Taro H5 / vite H5 / weapp 构建 + weapp 页面产物与 wxml 原生 HTML 探针 |

## 1. 实现设计（实现前锁定）

### D1 H5 支付确认页（`frontend-mobile/src/pages/Payment.jsx`，唯一 H5 产品改动）

- 在 `Payment.jsx` 模块级新增共享内联样式常量（纯展示常量，不改业务逻辑）：

```js
const PAY_INPUT_STYLE = {
  height: 38,
  padding: '8px 12px',
  fontSize: 14,
  lineHeight: '20px',
  boxSizing: 'border-box',
  border: '1px solid #e4e4e7',
  borderRadius: 8,
  flex: 1,
  minWidth: 0,
}
```

- 乐币数字输入框（baseline `:271-275`）：
  - 增加 `data-testid="payment-gift-input"`；
  - `style={{ ...PAY_INPUT_STYLE, textAlign: 'right' }}`；
  - 移除与内联样式冲突的 `px-2 py-1 text-right` class（保留 `border border-zinc-200 rounded-lg` 或全部由内联样式承担，不得再以 class 决定 padding/height/fontSize）；
  - 保留 `type="number"`、`min`、`max`、`step`、`value={giftUsed}`、`onChange`/`clampPoints` 全部业务逻辑与可访问性属性不变。
- 优惠码输入框（baseline `:296-302`）：
  - 增加 `data-testid="payment-coupon-input"`；
  - `style={PAY_INPUT_STYLE}`（与乐币输入框同源常量，保证 height/padding/fontSize/lineHeight/boxSizing 一致）；
  - 移除冲突的 `flex-1 ... px-3 py-2 text-sm` 尺寸/字号 class；保留 `type="text"`、`value`、`onChange`、`placeholder` 不变。
- 不改 `maxGift`/`giftUsed`/`clampPoints`/`shouldShowGiftEntry`/`/pay/calculate`/`/pay/prepay` 等业务计算、API、文案键；不改其它区块（优惠码按钮、支付按钮、二维码、信用评测等）；不改后端/服务/路由文件。

### D1b weapp 支付页（`frontend-mobile/src/pages-weapp/payment/Payment.jsx`，仅样式同步）

- 乐币 `Input`（baseline `:677-680`）style 改为显式：
  `{ flex: 1, height: 38, border: '1px solid #e4e4e7', borderRadius: 8, padding: '8px 12px', fontSize: 13, lineHeight: '20px', boxSizing: 'border-box', textAlign: 'right' }`；增加 `data-testid="payment-gift-input"`；保留 `type="number"`、`value={String(giftUsed || '')}`、`onInput`/`clampPoints` 不变。
- 同页优惠码 `Input`（baseline `:713-718`）style 同步为 `{ flex: 1, height: 38, border: '1px solid #e4e4e7', borderRadius: 10, padding: '8px 12px', fontSize: 13, lineHeight: '20px', boxSizing: 'border-box' }`（仅补 `height`/`lineHeight`/`boxSizing`，保留自身 borderRadius），增加 `data-testid="payment-coupon-input"`；不改 `defaultValue`/`onInput`/`placeholder`。
- 不改 weapp 支付页任何业务逻辑/API/文案/其它区块；不新增 weapp 禁区 class（仅内联 style）。

### D2 新增测试 `frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx`

沿用 `payment-gift-3521.test.jsx` / `payment-gift-entry-3582.test.jsx` 的 vitest + jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `screen` + `waitFor` 模式；`emit(name, value)` 写 `process.stdout`；fetch 桩复用 `/pay/calculate`（rent，amount 10000，wallet `{promo_points:10000, max_gift_amount:10000, max_gift_ratio:1}`）+ `/credit-status` 返回 approved；`useCustomerToken()` 使用 `customerToken()`。

公共判据（新/旧片段共用）：
- `styleContract(el, { fontSize })`：读取 `el.style`，要求 `height === '38px'`、`padding === '8px 12px'`、`fontSize === fontSize`、`lineHeight === '20px'`、`boxSizing === 'border-box'`；乐币输入额外要求 `textAlign === 'right'`。
- `consistent(giftEl, couponEl)`：两输入框 `height/padding/fontSize/lineHeight/boxSizing` 逐项相等。

`#3835 H5` describe（真实 `render(` `Payment`，`MemoryRouter initialEntries=['/payment?type=rent&id=5b3e1d2f-9a8c-4f0e-b1d2-3c4e5f6a7b8c']`）：
1. `waitFor` 出现 `[data-testid="payment-gift-input"]`（`input[type="number"]`）与 `[data-testid="payment-coupon-input"]`；断言 `styleContract(gift, {fontSize:'14px'})` → `emit('R1_H5_GIFT_INPUT_STYLE_CONTRACT', ok ? 1 : 0)`；断言 `consistent(gift, coupon)` → `emit('R1_H5_GIFT_COUPON_CONSISTENT', ...)`。
2. `fireEvent.change(gift, { target: { value: '12' } })` 后断言 `gift.value === '12'` 且 `styleContract` 仍成立 → `emit('R1_H5_GIFT_INPUT_ACCEPTS_VALUE', ...)`。
3. 负例：`render()` 一段旧标记 `<input type="number" className="flex-1 border border-zinc-200 rounded-lg px-2 py-1 text-right" />`（无内联 height/padding）；`styleContract(old, {fontSize:'14px'})` 必须为 `false` → `emit('R1_H5_NEGATIVE_OLD_STYLE_RED', ...)`。

`#3835 WEAPP` describe（真实 `render(` `pages-weapp/payment/Payment`，`MemoryRouter` 路径 `/weapp-payment?type=rent&id=...`）：
1. `waitFor` 出现 `[data-testid="payment-gift-input"]` 与 `[data-testid="payment-coupon-input"]`；断言 `styleContract(gift, {fontSize:'13px'})` → `emit('R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT', ...)`；断言 `consistent(gift, coupon)` → `emit('R2_WEAPP_GIFT_COUPON_CONSISTENT', ...)`。
2. 负例：渲染旧 weapp 内联样式片段 `style={{ flex:1, border:'1px solid #e4e4e7', borderRadius:8, padding:'6px 10px', fontSize:13, textAlign:'right' }}`（缺 height/lineHeight/boxSizing），`styleContract(old, {fontSize:'13px'})` 必须为 `false` → `emit('R2_WEAPP_NEGATIVE_OLD_STYLE_RED', ...)`。

每个用例在 `expect` 断言前用同一判据计算并 emit token；断言失败 → vitest 退出码非 0 → runner `*_RENDER_EXIT` 非 0。

### D3 新增证据 runner `scripts/verify-3835.sh`

遵循 #3046：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3835`（dirty 只统计 tracked 产品文件，排除 `docs/evidence/3835` 与 `tmp`）；末行 `verify_lib_finish 3835` 对账并输出 `RESULT: PASS|FAIL`；支持 `r1|r2|r3|r4|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测，缺失依赖 exit 2；产物只写 `docs/evidence/3835/R*.txt`；复用 `scripts/verify-3795.sh` 的结构（provenance、token 采集、artifact_for、finalize 对账）。

- `r1` → `docs/evidence/3835/R1-h5-gift-input-render.txt`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/payment-gift-input-3835.test.jsx -t "#3835 H5"`；采集并校验 `R1_H5_GIFT_INPUT_STYLE_CONTRACT=1`、`R1_H5_GIFT_COUPON_CONSISTENT=1`、`R1_H5_GIFT_INPUT_ACCEPTS_VALUE=1`、`R1_H5_NEGATIVE_OLD_STYLE_RED=1`；记录 `R1_RENDER_EXIT=0`。
- `r2` → `docs/evidence/3835/R2-weapp-gift-input-render.txt`：同测试文件 `-t "#3835 WEAPP"`；采集并校验 `R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT=1`、`R2_WEAPP_GIFT_COUPON_CONSISTENT=1`、`R2_WEAPP_NEGATIVE_OLD_STYLE_RED=1`；记录 `R2_RENDER_EXIT=0`。
- `r3` → `docs/evidence/3835/R3-regression.txt`：Node 22 ESLint（`src/pages/Payment.jsx`、`src/pages-weapp/payment/Payment.jsx`、`scripts/page-smoke/payment-gift-input-3835.test.jsx`，JSON 统计 `no-undef`）→ `R3_ESLINT_UNDEF=0`、`R3_ESLINT_EXIT=0`；再按 D9 执行 `npm run smoke -- --retry=2 --exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（vitest 2.1.9 CLI `--exclude` 追加到 test exclude glob；相对 root=`frontend-mobile` 匹配排除该基线陈旧测试文件）→ `R3_SMOKE_EXIT=0`、`R3_SMOKE_TESTS_PASS=1`（退出码 0 且输出含 `[0-9]+ passed`、无 `[0-9]+ failed`）；产物内记录 `info` 行写明实际 smoke 命令与排除原因。
- `r4` → `docs/evidence/3835/R4-build.txt`：`rm -rf dist dist-h5 dist-weapp` 后 fresh 三构建：`npm run build:h5`（Taro H5 → `dist-h5/js/app.js` 存在非空，`R4_H5_TARO_APP_JS=1`）、`npm run build`（vite H5 → `dist/index.html` 存在非空，`R4_H5_INDEX=1`）、`npm run build:weapp`（→ `dist-weapp/pages-weapp/payment/index.js` 存在，`R4_WEAPP_PAGE_JS=1`；wxml 原生 HTML 探针统计 = 0，`R4_WEAPP_RAW_HTML=0`）。
- `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3835.sh all` 生成 R1–R4 产物、`docs/evidence/3835/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`）与 `docs/evidence/3835/pre-ready-3835.json`。

### D4 被翻转/保持的既有断言

| 文件 | 旧期望 | 处理 | 理由 |
|---|---|---|---|
| 既有 page-smoke（`npm run smoke`，按 D9 排除基线陈旧的 `h5-page-header-pages-3765.test.jsx`） | 各自页面行为/样式/交互断言 | 保持；本单不修改任何既有测试文件 | 本单仅新增 `payment-gift-input-3835.test.jsx`；若 `payment-gift-3521` 等对输入框仅按 `input[type="number"]` 取值则不依赖 class，保持通过；被排除文件的陈旧断言 `选择账户`→`选择登录点` 由 #3817 Rev 2 D13 修正（见 D9） |
| `frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx` | 乐币 `input[type="number"]` 输入 100 → prepay `gift_used=100` | 保持；`data-testid` 增加与内联样式不改 `value/onChange` | 不改变支付逻辑 |
| `frontend-mobile/src/pages/Payment.jsx` 现有文案/交互（优惠码、支付、二维码、信用评测） | 原行为 | 保持；仅输入框样式与 `data-testid` 变化 | 不改变业务流程 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5 支付确认页乐币数字输入框显式样式契约（height 38px / padding 8px 12px / fontSize 14px / lineHeight 20px / boxSizing border-box / textAlign right）、与同页优惠码输入框一致、可输入数值；旧 class-only 样式负例判红 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx`、`scripts/verify-3835.sh` | `bash scripts/verify-3835.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`，`-t "#3835 H5"`） | H5 进入 `/payment?type=rent&id=...`，`/pay/calculate` 返回可抵乐币钱包（10000 乐币）；输入 `12`；旧样式片段负例 | 移动端 H5（jsdom 渲染样式契约） | `R1_H5_GIFT_INPUT_STYLE_CONTRACT=1`、`R1_H5_GIFT_COUPON_CONSISTENT=1`、`R1_H5_GIFT_INPUT_ACCEPTS_VALUE=1`、`R1_H5_NEGATIVE_OLD_STYLE_RED=1`、`R1_RENDER_EXIT=0` | `bash scripts/verify-3835.sh r1` → `docs/evidence/3835/R1-h5-gift-input-render.txt` |
| R2 weapp 支付页乐币输入框同结构同步对齐（height 38px / padding 8px 12px / fontSize 13px / lineHeight 20px / boxSizing border-box / textAlign right）、与同页优惠码输入框一致；旧内联样式负例判红 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx`、`scripts/verify-3835.sh` | `bash scripts/verify-3835.sh r2`（vitest jsdom weapp env 真实 `render(` + `fireEvent` + `screen` + `waitFor`，`-t "#3835 WEAPP"`） | weapp env 渲染 `/weapp-payment?type=rent&id=...`，`/pay/calculate` 返回可抵乐币钱包；旧样式片段负例 | 移动端 weapp（jsdom 渲染样式契约） | `R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT=1`、`R2_WEAPP_GIFT_COUPON_CONSISTENT=1`、`R2_WEAPP_NEGATIVE_OLD_STYLE_RED=1`、`R2_RENDER_EXIT=0` | `bash scripts/verify-3835.sh r2` → `docs/evidence/3835/R2-weapp-gift-input-render.txt` |
| R3 改动文件 ESLint 与排除 D9 基线陈旧测试后的既有 page-smoke 回归（`evidence_type: static`，无 UI 行为声称） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx`、`scripts/verify-3835.sh` | `bash scripts/verify-3835.sh r3`（Node 22 ESLint JSON + `npm run smoke -- --retry=2 --exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx`） | fix commit 后干净工作树；Node 22 与 frontend-mobile 依赖可用；排除仅限 D9 登记的基线陈旧文件 | 移动端 H5/weapp（ESLint + 既有 smoke 回归） | `R3_ESLINT_UNDEF=0`、`R3_ESLINT_EXIT=0`、`R3_SMOKE_EXIT=0`、`R3_SMOKE_TESTS_PASS=1` | `bash scripts/verify-3835.sh r3` → `docs/evidence/3835/R3-regression.txt` |
| R4 fresh Taro H5 / vite H5 / weapp 三构建与 weapp 支付页产物/wxml 原生 HTML 探针（`evidence_type: static`，无 UI 行为声称） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`scripts/verify-3835.sh` | `bash scripts/verify-3835.sh r4`（Node 22 清空 `dist`/`dist-h5`/`dist-weapp` 后 `npm run build:h5` + `npm run build` + `npm run build:weapp` + 产物检查 + wxml grep 探针） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | 移动端 H5（Taro + vite）构建 + weapp 构建/探针 | `R4_H5_BUILD_EXIT=0`、`R4_H5_TARO_APP_JS=1`、`R4_H5_VITE_BUILD_EXIT=0`、`R4_H5_INDEX=1`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_PAGE_JS=1`、`R4_WEAPP_RAW_HTML=0` | `bash scripts/verify-3835.sh r4` → `docs/evidence/3835/R4-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 乐币输入框 inline style 契约、与优惠码输入框一致、可输入数值、旧样式负例） |
| R2 | render | vitest jsdom weapp env 真实 `render(` + `fireEvent` + `screen` + `waitFor`（weapp 乐币输入框 inline style 契约、与优惠码输入框一致、旧样式负例） |
| R3 | static | Node 22 ESLint `no-undef=0` + 排除 D9 基线陈旧测试后的既有 page-smoke 退出码/通过行（无 UI 新行为声称，UI static exemption 见 D5） |
| R4 | static | fresh Taro H5 / vite H5 / weapp 构建退出码 + 产物存在性（`dist-h5/js/app.js`、`dist/index.html`、`dist-weapp/pages-weapp/payment/index.js`）+ weapp wxml 原生 HTML 静态探针（无 UI 新行为声称，UI static exemption 见 D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `MemoryRouter /payment?type=rent&id=5b3e1d2f-9a8c-4f0e-b1d2-3c4e5f6a7b8c` = 真实 H5 `Payment`；`/pay/calculate` 桩返回 `amount:10000`、`wallet:{promo_points:10000,max_gift_amount:10000,max_gift_ratio:1}`；客户 token；`fireEvent.change(gift,{target:{value:'12'}})`；旧 class-only 输入片段 | `bash scripts/verify-3835.sh r1`（vitest `payment-gift-input-3835.test.jsx -t "#3835 H5"`） | `docs/evidence/3835/R1-h5-gift-input-render.txt` | exit 0；首行 provenance；`R1_H5_GIFT_INPUT_STYLE_CONTRACT=1`、`R1_H5_GIFT_COUPON_CONSISTENT=1`、`R1_H5_GIFT_INPUT_ACCEPTS_VALUE=1`、`R1_H5_NEGATIVE_OLD_STYLE_RED=1`、`R1_RENDER_EXIT=0`；末行 `RESULT: PASS` | 乐币输入缺 `height:38px`/`padding:8px 12px`/`fontSize:14px`/`lineHeight:20px`/`boxSizing:border-box`/`textAlign:right`、与优惠码输入框不相等、输入 `12` 后 `value !== '12'`、旧 class-only 片段被判 true → 对应 token 为 0；vitest 失败 → `R1_RENDER_EXIT` 非 0 |
| R2 | jsdom weapp env + `MemoryRouter /weapp-payment?type=rent&id=...` = 真实 weapp `Payment`；同一 `/pay/calculate` 钱包桩；旧 weapp 内联样式片段（缺 height/lineHeight/boxSizing） | `bash scripts/verify-3835.sh r2`（vitest `payment-gift-input-3835.test.jsx -t "#3835 WEAPP"`） | `docs/evidence/3835/R2-weapp-gift-input-render.txt` | exit 0；首行 provenance；`R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT=1`、`R2_WEAPP_GIFT_COUPON_CONSISTENT=1`、`R2_WEAPP_NEGATIVE_OLD_STYLE_RED=1`、`R2_RENDER_EXIT=0`；末行 `RESULT: PASS` | weapp 乐币输入缺 `height:38px`/`padding:8px 12px`/`fontSize:13px`/`lineHeight:20px`/`boxSizing:border-box`/`textAlign:right`、与优惠码输入框不相等、旧内联样式片段被判 true → 对应 token 为 0；vitest 失败 → `R2_RENDER_EXIT` 非 0 |
| R3 | fix commit 后干净工作树；Node 22 + frontend-mobile `node_modules`；ESLint 3 个改动文件；`npm run smoke -- --retry=2 --exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（仅排除 D9 登记的基线陈旧测试，其余既有 page-smoke 全部运行） | `bash scripts/verify-3835.sh r3` | `docs/evidence/3835/R3-regression.txt` | exit 0；首行 provenance；`R3_ESLINT_UNDEF=0`、`R3_ESLINT_EXIT=0`、`R3_SMOKE_EXIT=0`、`R3_SMOKE_TESTS_PASS=1`；末行 `RESULT: PASS` | ESLint `no-undef>0` 或 exit 非 0、`npm run smoke` 其余任一测试失败或输出含 failed/无 passed → 对应 token 非期望值；未带 `--exclude` 时基线陈旧测试失败 → 对应 token 非期望值；脚本异常 → exit 非 0 |
| R4 | fix commit 后干净工作树；Node 22；清空 `dist`/`dist-h5`/`dist-weapp` 后 fresh 三构建（Taro H5 `npm run build:h5` → `dist-h5/js/app.js`；vite H5 `npm run build` → `dist/index.html`；weapp `npm run build:weapp` → `dist-weapp/pages-weapp/payment/index.js`）；wxml 原生 HTML 探针 | `bash scripts/verify-3835.sh r4` | `docs/evidence/3835/R4-build.txt` | exit 0；首行 provenance；`R4_H5_BUILD_EXIT=0`、`R4_H5_TARO_APP_JS=1`、`R4_H5_VITE_BUILD_EXIT=0`、`R4_H5_INDEX=1`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_PAGE_JS=1`、`R4_WEAPP_RAW_HTML=0`；末行 `RESULT: PASS` | Taro H5/vite H5/weapp 任一构建失败或复用旧 dist、`dist-h5/js/app.js` 缺失、`dist/index.html` 缺失、`dist-weapp/pages-weapp/payment/index.js` 缺失、wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非期望值或 exit 非 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3835`，dirty 只统计 tracked 产品文件，排除 `docs/evidence/3835` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3835` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **derived values**：R1/R2 各 token 由真实 DOM inline style 判据（`height/padding/fontSize/lineHeight/boxSizing/textAlign` 与两输入框逐项相等）及 `fireEvent.change` 输入值计算得出；R3 `R3_SMOKE_TESTS_PASS=1` 由按 D9 排除基线陈旧测试后的 smoke 退出码 0 且 vitest 输出含通过数、无 failed 判定；R4 `R4_H5_TARO_APP_JS=1` 由 `dist-h5/js/app.js` 存在且非空判定、`R4_H5_INDEX=1` 由 vite 构建产出 `dist/index.html` 存在且非空判定、`R4_WEAPP_PAGE_JS=1` 由 `dist-weapp/pages-weapp/payment/index.js` 存在判定、`R4_WEAPP_RAW_HTML=0` 由 `dist-weapp` 下 wxml 排除 `base.wxml` 后命中原生 HTML 标签文件数计算得出。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不动后端；全量 Go gate 由批次 gate 承担）。
- **禁止替代证据**：R1/R2 必须真实 `render(` + `fireEvent`，不得用源码 grep/构建通过替代；R4 不得复用旧 dist；R3/R4 的 static 行不替代 R1/R2 的 UI 渲染证据。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3835/R1-h5-gift-input-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3835/R2-weapp-gift-input-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3835/R3-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3835/R4-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3835/pre-ready-3835.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3835.sh r1` | `docs/evidence/3835/R1-h5-gift-input-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_GIFT_INPUT_STYLE_CONTRACT=1` `R1_H5_GIFT_COUPON_CONSISTENT=1` `R1_H5_GIFT_INPUT_ACCEPTS_VALUE=1` `R1_H5_NEGATIVE_OLD_STYLE_RED=1` `R1_RENDER_EXIT=0` | 5 个 token 取断言列值 | 乐币输入缺 height/padding/fontSize/lineHeight/boxSizing/textAlign、与优惠码输入框不一致、输入 `12` 后值不等于 `12`、旧 class-only 片段被判 true → 对应 token 非期望值；vitest 失败 → `R1_RENDER_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3835.sh r2` | `docs/evidence/3835/R2-weapp-gift-input-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT=1` `R2_WEAPP_GIFT_COUPON_CONSISTENT=1` `R2_WEAPP_NEGATIVE_OLD_STYLE_RED=1` `R2_RENDER_EXIT=0` | 4 个 token 取断言列值 | weapp 乐币输入 style 契约任一缺失、与优惠码输入框不一致、旧内联样式片段被判 true → 对应 token 非期望值；vitest 失败 → `R2_RENDER_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3835.sh r3` | `docs/evidence/3835/R3-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_UNDEF=0` `R3_ESLINT_EXIT=0` `R3_SMOKE_EXIT=0` `R3_SMOKE_TESTS_PASS=1` | 4 个 token 取断言列值 | ESLint no-undef>0 或 exit 非 0、排除 D9 基线陈旧测试后 `npm run smoke` 仍失败/输出含 failed/无 passed → 对应 token 非期望值；未按 D9 排除时基线陈旧测试失败 → `R3_SMOKE_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3835.sh r4` | `docs/evidence/3835/R4-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_H5_BUILD_EXIT=0` `R4_H5_TARO_APP_JS=1` `R4_H5_VITE_BUILD_EXIT=0` `R4_H5_INDEX=1` `R4_WEAPP_BUILD_EXIT=0` `R4_WEAPP_PAGE_JS=1` `R4_WEAPP_RAW_HTML=0` | 7 个 token 取断言列值 | Taro H5/vite H5/weapp 任一构建失败或复用旧 dist、`dist-h5/js/app.js` 缺失、`dist/index.html` 缺失、`dist-weapp/pages-weapp/payment/index.js` 缺失、wxml 命中原生 HTML 交互/媒体标签 → 对应 token 非期望值或 exit 非 0 | dev |

### Files（变更文件清单）

- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx`
- `scripts/verify-3835.sh`
- `docs/evidence/3835/plan.md`
- `docs/evidence/3835/R1-h5-gift-input-render.txt`
- `docs/evidence/3835/R2-weapp-gift-input-render.txt`
- `docs/evidence/3835/R3-regression.txt`
- `docs/evidence/3835/R4-build.txt`
- `docs/evidence/3835/evidence.json`
- `docs/evidence/3835/pre-ready-3835.json`

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3835 正文（Owner 人工验收 #3038 发现） | 已读：H5 支付确认页「使用乐币」数字输入框缺内边距、高度不足、内容贴边；期望与同页优惠码输入框一致（显式 height/padding、不依赖类名）；补 H5 真实渲染/截图验证并同步检查 weapp |
| H5 产品源码（唯一缺陷面） | `frontend-mobile/src/pages/Payment.jsx:261-305` | baseline 乐币输入框 `className="flex-1 border border-zinc-200 rounded-lg px-2 py-1 text-right"` 无内联样式；优惠码输入框 `px-3 py-2 text-sm`；两处均无显式 height |
| weapp 产品源码 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:670-720` | baseline 乐币 `Input` style `{flex:1,border,borderRadius:8,padding:'6px 10px',fontSize:13,textAlign:'right'}` 无 height；优惠码 `Input` padding `8px 12px` fontSize 13 |
| 页面路由/入口 | `frontend-mobile/src/app.config.ts`（`pages-weapp/payment/index`）；H5 路由 `/payment` | H5 与 weapp 各自页面文件均存在，互不复用（独立实现），需分别改样式与断言 |
| 测试基线 | `frontend-mobile/vitest.config.js`；`frontend-mobile/scripts/page-smoke/payment-gift-3521.test.jsx`；`payment-gift-entry-3582.test.jsx` | jsdom + `@testing-library/react` 真实 `render(`/`fireEvent`/`screen`/`waitFor`；`@tarojs/components` alias 到 `taro-shim.js`；`Input` 渲染为原生 `<input>` 且透传 `data-testid`；既有 `/pay/calculate` 钱包桩可复用 |
| 基线 smoke 漂移（Rev 2 核对） | `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx:59`；`frontend-mobile/src/pages/AccountSelect.jsx:127,174`；`frontend-mobile/node_modules/vitest/dist/chunks/cac.CB_9Zo9Q.js:1128,1493` | AccountSelect 标题在 #3792 已改为「选择登录点」，#3765 测试仍期望「选择账户」→ 全量 `npm run smoke` 基线确定性 1 failed；vitest 2.1.9 CLI 支持 `--exclude <glob>`（`cliExclude` 并入 test exclude），R3 按 D9 排除该文件；该 fixture 修正由 #3817 Rev 2 D13 持有 |
| 构建产物语义 | `frontend-mobile/config/index.js:15`；`frontend-mobile/package.json`；`Makefile:227`；`docs/evidence/3795/plan.md` F9 | Taro H5 `outputRoot=dist-h5`（产物 `dist-h5/js/app.js`，无 HTML 入口）；vite 发布 H5 `npm run build` 产出 `dist/index.html`；weapp `npm run build:weapp` 产出 `dist-weapp/pages-weapp/payment/index.js` |
| 核心文档一致性 | `AGENTS.md` §核心文档；`docs/spec/ui/ui.md`；`docs/cases/h5-weapp-differences.md` | 无核心文档冲突；无新增平台能力差异；本单无 Core Update，不改 README/后端/迁移 |
| Tool Preflight / 盲区 | vitest jsdom + `@testing-library/react` 真实 `render(`；Node 22 ESLint JSON；`npm run smoke`；fresh 三构建 + wxml 探针 | 盲区 1：jsdom 无 CSS 布局引擎，R1/R2 断言渲染 DOM 的 inline style 契约与输入交互，不声称像素级截图；真机/浏览器像素观感归 acceptance 人工确认（Out of Scope / D7）。盲区 2：weapp 原生渲染由 R2 env 渲染 + R4 fresh `build:weapp` + wxml 探针兜底。盲区 3：重命令（smoke/build/ESLint）必须经 `heavy-run.sh --scope host` 与 Node 22，analyze 阶段不执行 |
| token 唯一源 | 本文 `## Evidence Contract` | 断言列 token 唯一源；runner `scripts/verify-3835.sh` 用 `scripts/verify-lib.sh` 对账并输出 `RESULT` |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 输入框显式样式契约（H5） | Architect | `PAY_INPUT_STYLE` 常量 `height: 38`、`padding: '8px 12px'`、`fontSize: 14`、`lineHeight: '20px'`、`boxSizing: 'border-box'`、`border: '1px solid #e4e4e7'`、`borderRadius: 8`、`flex: 1`、`minWidth: 0`；乐币输入额外 `textAlign: 'right'`；乐币与优惠码输入框共用同源常量，不依赖 Tailwind padding/font class | 已锁定；R1 以真实 `render(` DOM style 契约断言；不得退化为仅改 class |
| D1b weapp 样式同步 | Architect | weapp 乐币/优惠码 `Input` 同源属性 `height: 38`、`padding: '8px 12px'`、`fontSize: 13`、`lineHeight: '20px'`、`boxSizing: 'border-box'`；乐币额外 `textAlign: 'right'`；保留各自 borderRadius（8/10）；仅样式与 `data-testid` | 已锁定；R2 真实渲染契约覆盖 |
| D2 业务逻辑与范围 | Architect | 仅改两输入框样式与 `data-testid`；不改 `clampPoints`/`maxGift`/`giftUsed`/`shouldShowGiftEntry`/`/pay/calculate`/`/pay/prepay`/文案键/其它区块；不改后端/API/迁移/核心文档/README/pages-weapp 其它页 | 已锁定；若需改逻辑或其它页面 → 回 Architect 另立 Issue |
| D3 测试文件 | Architect | 新增 `frontend-mobile/scripts/page-smoke/payment-gift-input-3835.test.jsx`（`-t "#3835 H5"` / `-t "#3835 WEAPP"` 分组，真实 `render(` + `fireEvent` + `screen` + `waitFor`）；不修改既有支付页测试 | 已锁定；R1/R2 由其承担 |
| D4 证据 runner | Architect | 新增 `scripts/verify-3835.sh`（source `verify-lib.sh`，`verify_lib_provenance 3835`，`verify_lib_finish 3835`，支持 `r1|r2|r3|r4|all`，重命令经 `heavy-run.sh --scope host`，产物仅 `docs/evidence/3835/R*.txt`）；R3 的 smoke 命令为 `npm run smoke -- --retry=2 --exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（D9）；不改 `scripts/verify-3795.sh` 等历史 runner | 已锁定；R1–R4 由其对账 |
| D5 UI static exemption | Architect | R3（ESLint + smoke）与 R4（build + wxml 探针）标记 `evidence_type: static`，为回归/构建静态行、无 UI 行为声称；真实 UI 行为由 R1/R2 的 `render(`/`fireEvent`/`screen` 承担。给予 Architect 豁免（UI static exemption） | 已锁定，plan-lint 可验证 |
| D6 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG enhancement`、`status:todo`、`size:S`、`frontend` 为流程/规模/框架标签，非 checks 模块；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D7 真机/浏览器像素与验收 | Architect | jsdom 验证 DOM style 契约与输入交互；H5/weapp 真机或浏览器窄屏像素观感（如 375px 真实浏览器截图）由 acceptance 阶段人工确认（非代码未完成项）；R3/R4 不替代 R1/R2 | 记录于 Out of Scope，不阻塞代码验收 |
| D8 语义与两轮失败升级 | Architect | 本单无基线/目标口径混用；若 R1–R4 同一验收行连续两轮失败，按 `verification-matrix.md` §8 回 Architect 更新计划或输入，不叠局部补丁 | 已锁定 |
| D9 R3 基线 smoke 排除口径 | Architect | R3 的 smoke 命令固定带 `--exclude scripts/page-smoke/h5-page-header-pages-3765.test.jsx`；排除原因：基线 `h5-page-header-pages-3765.test.jsx:59` AccountSelect 标题期望「选择账户」与 #3792 已生效的「选择登录点」不一致（F8），与本单支付页输入框样式无关；仅允许此一项排除，其余既有 page-smoke 全部运行且必须 exit 0；不修改该测试文件（fixture 修正由 #3817 Accepted Plan Rev 2 D13 持有，本单不重复认领以免同文件双重修改）；若 #3817 先合入使该测试恢复通过，保留排除参数仍为有效命令 | 已锁定；R3 以排除后的 smoke `R3_SMOKE_EXIT=0`/`R3_SMOKE_TESTS_PASS=1` 判定，不得扩大排除清单或改为只跑部分测试 |

## Out of Scope

- 不改支付页其它输入框/按钮/区块（优惠码应用按钮、支付按钮、二维码、信用评测、退款说明、会员权益卡等）的样式与逻辑。
- 不改任何后端 handler/service/model/数据库迁移/API 端点/请求参数/响应结构；不改 `frontend-mobile/src/services/**`、`frontend-mobile/src/platform/**`、`frontend-mobile/src/taro-shim.js`。
- 不改 `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 以外的 weapp 页面与路由配置；不改其它页面中任何 `type="number"` 输入框（非本 Issue 触发面）。
- 不新增真实浏览器/真机截图自动化（像素级观感由 acceptance 人工确认，见 D7）；不修改 `docs/spec/ui/ui.md` / `docs/cases/h5-weapp-differences.md` / README / 后端文档。
- 不修改既有 `payment-gift-3521.test.jsx` / `payment-gift-entry-3582.test.jsx` / `h5-page-header-pages-3765.test.jsx` 等历史测试与 `scripts/verify-3795.sh` 等历史 runner；不修改 `frontend-mobile/src/pages/AccountSelect.jsx`（基线陈旧断言修正由 #3817 Rev 2 D13 持有，本单仅在 R3 按 D9 排除该测试文件）。

### Workload

- Size: S
- Basis: 2 个产品源文件（仅输入框样式同步）+ 1 个新增渲染测试 + 1 个新增 evidence runner + 4 行证据（H5/weapp 渲染 + ESLint/smoke[按 D9 排除无关基线陈旧测试] + fresh 构建）；无 migration、无后端改动、无外部依赖
- Confidence: high

*Model: deepseek/deepseek-flash*

