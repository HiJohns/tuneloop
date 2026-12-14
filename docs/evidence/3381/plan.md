## Accepted Plan (Rev 2)

Issue: #3381 — [Follow-up of #3372] H5 横向 ScrollView（scrollX）缺 overflow 契约 → MyLeases 子筛选条撑宽页面、无法横滑
Checks-Index: v1
Tags: bug, code:js, scope:mobile

> **Rev 2 变更摘要（`root_cause: fixture_mismatch`，收口本单 2026-12-13 的 `## Plan Gap`）**
>
> | # | 项 | Rev 1 | Rev 2 | 原因 |
> |---|---|---|---|---|
> | Δ1 | R2/R3 布局夹具视口 | `390×844` | **`375×667`**：`## Verification Matrix` R2「入口/路由」、`## G0 Golden Acceptance` R2 fixture、`### 1` 判别性夹具、`### 3` B3 步骤 3 四处同步；`scripts/verify-3381-layout.mjs` 默认 `VIEWPORT=375,667` | 无 CJK 字体的结点上 `390` 不判别：chips 行按拉丁回退度量实测 364px，装进 358px 内容盒（`scrollWidth == clientWidth` → `CHIPS_SCROLLABLE` 与 `PLANT_PAGE_OVERFLOW_GT0` 均落 0，即判红态）。`375` 在**有/无 CJK 字体**两种结点上都判别：无 CJK 时 364px vs 343px → 溢出 21px；真机 CJK ≈396px vs 343px → 溢出 53px |
> | Δ2 | 工具盲区 | 7 条 | 追加**盲区 8：字体度量**（无 CJK 字体时中文按拉丁回退 ≈0.6em 渲染，「内容是否溢出」类布局断言受结点字体资产影响；替代 = 选两种字体配置都判别的视口宽度） | 由 Δ1 的实测暴露 |
> | Δ3 | 基线刷新 | `origin/develop` @ `63ea04f94` | `origin/develop` @ `1c74a98e5`：依赖 **#3372 已 `status:done` 且已合入**（`ScrollView` = `forwardRef` 组件 + `data-scroll-x`），§2 最大编号 **A29**，§4 **C6 已存在**（预登记行 → `#3381`） | 依赖已满足，`/work` 不再 HOLD；现状/编号与基线同步 |
> | Δ4 | 结论 | — | **断言集、token 名与期望值、plant 剥离方式、路由 `/my-leases`、7 个 chip、chip 点击改筛、`### Files`、`Size: L` 全部不变**；已落地的实现（shim 分支 + R1 用例绿）无需重写，只需按新视口重跑 R2/R3 并产出 R1–R6 产物 | 最小 delta，避免验收面漂移 |
>
> **判别性自证（不新增 token）**：视口本身不设 token；「夹具是否判别」由 R3 反向自证 —— 若新视口下 chips 仍装得进内容盒，`PLANT_PAGE_OVERFLOW_GT0` = 0 → R3 末行 `RESULT: FAIL`，不会静默当作通过。

> **Architect 裁定摘要（只读核对 `origin/develop` @ `1c74a98e5`）**
>
> 1. **缺陷成立且只有一个命中点**：`grep -rn "scrollX" frontend-mobile/src/pages/*.jsx` 全仓 1 命中（`frontend-mobile/src/pages/MyLeases.jsx:177`）。H5 生产包把 `@tarojs/components` alias 到 `frontend-mobile/src/taro-shim.js`（`frontend-mobile/vite.config.mjs`），`scrollX` 在 `div` 上是未知属性 → 容器**没有** `overflow-x` 契约。内层 `flex gap-2 whitespace-nowrap` 的 7 个 chip 不可收缩（`white-space: nowrap` 继承 + flex item `min-width:auto`）→ 内容溢出 `overflow:visible` 的容器 → `documentElement.scrollWidth` 大于视口（`#root` 只约束 `max-width:480px`，不裁剪）→ 整页被撑宽且筛选条本身不能横滑。weapp 走原生 `<scroll-view scroll-x>`，正常。
> 2. **归属判定：容器 overflow 契约族（#3370 族），不是事件族（#3372）**。本单只补**横向** `overflowX` 契约；纵向 `overflowY` 仍归 #3370 逐页收口，触底事件合成仍归 #3372。
> 3. **唯一 owner = `frontend-mobile/src/taro-shim.js` 的 `ScrollView` 组件**：`scrollX` 为真时由 shim 合并横向滚动契约，**调用点零改动**（`MyLeases.jsx` 不打补丁），未来任何 `scrollX` 页面自动受益。正文验收方向 1 的第一选项即此；「#3370 统一 overflow 三件套」是**逐页纵向**方案，用在横向会让后续页面继续踩坑（只有 1 个调用点，逐页改无法证明单一 owner）。
> 4. **前置依赖 `#3372`（Rev 2 复核：`status:done`，组件化已在 `origin/develop`）**：本单的宿主是 #3372 把 `ScrollView` 从字符串 `'div'` 改成 `forwardRef` 组件、显式剥离 Taro 专有 props、并写入 `data-scroll-x="1"` 定位标记的那一版 shim。本单**不重写**该组件，只在其内部追加横向契约（带定点锚点注释供负例剥离），复用 `data-scroll-x` 定位；两者同文件，必须先 #3372 后本单，否则会产生两套 `ScrollView` 实现与合并冲突。`## Dependencies` 已登记为**已满足**，`/work` 可直接执行（开工时按 §1 基线复核逐条自检）。
> 5. **证据形态贴合正文验收方向 2**：R1 = `taro-shim` 的横向契约组件级 jsdom `render(` 证据（正例 + 纵向不受影响 + style 合并 + 标记）；R2 = **真实 Chromium 布局测量**（真实 `MyLeases` 组件 + 真实 Tailwind 产物 CSS）：页面 `scrollWidth - innerWidth == 0`、chip 容器 `scrollWidth > clientWidth`、`scrollLeft` 可写、chip 点击真的改筛并发出 `status=` 请求；R3 = 负例（把契约锚点块剥离后同样夹具必须判「页面被撑宽 + 容器不可横滑」）；R4 = 既有用例回归；R5 = 文档口径；R6 = ESLint + weapp 中性 + 单一 owner 静态证明。
> 6. **零后端、零 API、零 DB、零 migration、零新增控件、零文案**：只改 H5 shim 的一个分支 + 3 个证据文件 + 1 个 runner + 2 份核心文档 + 证据包。

### 0. 现状判定（逐条，`origin/develop` @ `1c74a98e5`；Rev 2 复核）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/taro-shim.js` 的 `export const ScrollView = forwardRef(...)`（#3372 已合入）；文件内 `overflowX` 命中 **0** | 组件已剥离 `scrollX` / `scrollY` / `enhanced` / `showScrollbar` 等 Taro 专有 props 并写 `data-scroll-x="1"`，但**仍无任何横向 overflow 契约** | **本单改（在 #3372 的组件内追加分支）**：`scrollX` 为真时合并 `overflowX: 'auto'` 等横向契约 |
| 2 | `frontend-mobile/src/pages/MyLeases.jsx:177` 的 `<ScrollView scrollX className="px-4 py-2" enhanced showScrollbar={false}>` | 子筛选 chips 容器；H5 无 `overflow-x` → chips 溢出并撑宽页面 | **不改调用点**：由 shim 契约修复（本单的单一 owner 实证） |
| 3 | `frontend-mobile/src/pages/MyLeases.jsx:153` 根层 `flex flex-col h-screen` + `:193` 纵向 `<ScrollView scrollY className="flex-1 min-h-0">` | 纵向容器缺 `overflowY` → 内容不可达 | **不改**：纵向族归 #3370（本单不写「已可纵向滚动」） |
| 4 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:168` 原生副本 | 用 `Picker` 选状态 + 纵向 `ScrollView`（`overflowX:'hidden'`），**无横向 chips、无 `scrollX`** | **不改**：weapp 不经过 shim（`frontend-mobile/config/index.js` 的 `mini.webpackChain` 不 alias `@tarojs/components`），对 weapp 中性 |
| 5 | `frontend-mobile/src/index.css:25` 的 `#root { max-width: 480px; margin: 0 auto }` | 只限最大宽度，**不裁剪**横向溢出 → 溢出内容计入文档滚动区 | **不改**：根因在容器缺 overflow，全局裁剪会掩盖其它溢出 |
| 6 | `frontend-mobile/src/pages/*.jsx` 的 `overflowX` 使用 | 0 命中（横向契约当前无人承担） | **本单改**：契约下沉到 shim，页面层保持 0 命中 |
| 7 | `frontend-mobile/src/taro-shim.js` 的 `onScrollToLower` 合成 | 已由 #3372 提供并合入（`shouldLoadMore` + 同位置去重） | **不改**：事件侧不属本单 |
| 8 | `frontend-mobile/scripts/page-smoke/` 既有 60+ 用例 | 无任何用例断言「横向容器 overflow 契约」或「页面不被撑宽」 | **无被翻转断言**：本单新增用例，R4 证明既有用例未回归 |
| 9 | `docs/cases/h5-weapp-differences.md` §2（A1–A29）/§4（C1–C6） | §2 最大编号为 **A29**，无横向滚动契约条目；§4 **C6 已存在**（#3372 预登记：`scrollX` 横向变体 → `#3381`，当前为开放行） | **本单改**：新增**开工时下一可用编号**（当前基线最大 `A29` → 预期 `A30` 起，取 `grep` 最大号 +1，不钉死数字）+ 把 C6 标为已收敛（#3381） |
| 10 | `docs/spec/ui/ui.md` §2.1a 跨端渲染准则表 | 有 `min-h-0` / ScrollView 内边距 / 按钮高度等，无**横向滚动容器**准则 | **本单改**：新增一行准则（`scrollX` 唯一写法 + 禁止页面手写 `overflowX`） |
| 11 | `scripts/verify-lib.sh` / `scripts/contract-tokens.sh` | 既有 runner 公共库（token 对账） | **不改**：本单只新增 runner，复用同一库 |

**结论**：本单 = 1 个 shim 分支（带负例锚点）+ 1 个 jsdom 契约用例 + 1 个真实 Chromium 布局夹具 + 1 个证据 runner + 2 份核心文档 + 证据包；**调用点、weapp、后端零改动**。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. H5 组件映射：`frontend-mobile/src/taro-shim.js`（`ScrollView` 的 H5 实现）+ `frontend-mobile/vite.config.mjs`（`@tarojs/components` → shim 的 alias）；
  2. weapp 组件来源：`frontend-mobile/config/index.js` 的 `mini.webpackChain`（**不** alias `@tarojs/components`）→ 原生 `<scroll-view scroll-x>`；H5 修正对 weapp 无影响；
  3. 唯一命中点：`frontend-mobile/src/pages/MyLeases.jsx:177`（`scrollX`）+ 内层 chips 行（7 项，`SUB_FILTERS.active`）；页面根 `:153`、纵向容器 `:193`；
  4. 页面宽度基线：`frontend-mobile/src/index.css` 的 `#root { max-width:480px; margin:0 auto }`（不裁剪溢出）；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`；`include` 仅 `scripts/page-smoke/**/*.test.jsx`）与 `scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`；
  6. 真实浏览器夹具基线：`scripts/verify-3267.mjs`（esbuild 打包真实组件 + `chrome-headless-shell --dump-dom --virtual-time-budget` + `<pre id="result">` base64 回传）与 `scripts/verify-3266.mjs`；本仓无 playwright npm 依赖，沿用 chrome 直跑模式；
  7. 平台口径：`docs/cases/h5-weapp-differences.md`（差异唯一权威）、`docs/spec/ui/ui.md` §2.1a。
- **两端语义推演（供断言，不拍脑袋）**
  - weapp `<scroll-view scroll-x>`：横向滚动容器，内容不收缩（`white-space:nowrap`），页面不因内容撑宽；纵向不滚动；
  - H5 目标语义（本单实现）：`scrollX` 为真 ⇒ `overflowX:auto`（成为横向滚动容器，内容计入自身可滚动溢出、不计入文档）+ `overflowY:hidden`（与 weapp 横向滚动容器一致，不产生纵向滚动条）+ `-webkit-overflow-scrolling:touch`（iOS 惯性）+ `maxWidth:100%`（容器自身永不越过父宽）；
  - 判别性夹具（真实布局，视口 **375×667**；Rev 2 由 `390×844` 下调）：修前 `documentElement.scrollWidth > innerWidth` 且容器 `scrollLeft` 写不进（非滚动容器）；修后 `documentElement.scrollWidth == innerWidth`（容忍 ≤1px 取整）且容器 `scrollWidth > clientWidth` 且 `scrollLeft > 0`。
  - **视口选取依据（字体度量无关）**：chips 行在**无 CJK 字体**的结点上按拉丁回退度量实测 364px（在 390 视口下装进 358px 内容盒 → 不判别），在**真机 CJK** 度量下 ≈396px；375 视口的内容盒为 343px，两种度量下都溢出（21px / 53px），因此 375 是**对结点字体资产不敏感**的最小可用视口。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不改验收断言）**
  1. `grep -c "data-scroll-x" frontend-mobile/src/taro-shim.js` = 1（#3372 已落地组件化 + 定位标记）；
  2. `grep -c "overflowX" frontend-mobile/src/taro-shim.js` = 0（修前无横向契约）；
  3. `grep -c "scrollX" frontend-mobile/src/pages/MyLeases.jsx` = 1（唯一命中点未漂移）；
  4. `grep -c "C6" docs/cases/h5-weapp-differences.md` = 1 且该行含 `#3381`（#3372 的 C6 预登记已落盘）；
  5. `git show origin/develop:docs/cases/h5-weapp-differences.md | grep -oE '^\| A[0-9]+' | tail -1` 记录基线最大 A 编号（Rev 2 基线 `1c74a98e5` 为 `A29`），新行一律取**开工时**最大号 +1 并写入 `R5-docs.txt`，不假设固定数字；
  6. `test ! -f scripts/verify-3381.sh` 且 `test ! -f frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx`；
  7. `gh issue view 2450 --json state -q .state` = `OPEN`（Gate-Board 有效）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 容器不可测量（`clientWidth == 0` / 未挂载）→ 不得判「可横滑」，harness 输出 `MEASURE_UNKNOWN` 并 exit 1；
  2. 页面本来就没有横向溢出（夹具退化，例如 chips 只剩 1 项）→ 负例 `PLANT_PAGE_OVERFLOW_GT0` 无法成立 → 判红（不得把「没东西溢出」当成通过）；
  3. 契约写成「只给 `scrollX` 加 `overflowX` 但纵向容器也加」→ R1 `WRAPPER_SCROLLY_UNAFFECTED` 失配；
  4. 契约落点在调用页（而非 shim）→ R1 全 0 + R6 `PAGE_LEVEL_OVERFLOWX` 非 0（单一 owner 失配）；
  5. 剥离锚点块时锚点缺失 → runner `PLANT_ANCHOR_MISSING` exit 2（不得当作负例成立）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom 不布局**：`clientWidth` / `scrollWidth` / `scrollLeft` 恒 0 → jsdom 只承担**契约形状**（`style.overflowX` 等），**布局结论一律由 R2/R3 的真实 Chromium 承担**，不得用 jsdom 断言「不撑宽页面」；
  2. **Chromium 缺失**（`$HOME/.cache/ms-playwright` 无 `chrome-headless-shell` / `chromium`，可用 `CHROME_BIN` 覆盖）→ `CHROMIUM_NOT_FOUND` exit 2，属基础设施错误，**不得**当作 PASS 或 FAIL；
  3. **Tailwind 产物必须真实**：夹具页必须引用由 `frontend-mobile/tailwind.config.mjs` + `frontend-mobile/src/index.css` 现编译的 CSS（`tailwindcss` CLI，cwd=`frontend-mobile`），否则 `flex` / `whitespace-nowrap` / `px-4` 不生效，布局数字无效；
  4. **API / 路由为夹具替身**：`react-router-dom` 以 stub alias 注入（`useNavigate` / `useSearchParams`），`window.fetch` 以确定性桩替代；被测**页面组件与 shim 是生产源文件**（不经任何改写），与 #3267 的「真实组件 + 真实浏览器」口径一致；
  5. **虚拟时间预算**：`--virtual-time-budget` 驱动定时器；夹具内以 `await wait(...)` 让首屏请求与点击后的续页请求完成后再采样；
  6. **iOS 惯性滚动（`-webkit-overflow-scrolling`）无法在 headless 上产生**：本单只断言样式声明存在（R1），不主张真机惯性；如需真机复核由 `/review` 按 `scripts/ops-followup.sh` 转人力清单；
  7. **weapp 真机回执无法在本机产生**：weapp 不经过 shim，由 R6 的构建链静态证明 + weapp 副本零改动承担，不写「真机已验证」。
  8. **字体度量（Rev 2 新增）**：结点若缺 CJK 字体，中文按拉丁回退度量（≈0.6em/字）渲染，「内容是否溢出」类布局断言会被压窄（实测同一 chips 行 364px vs 真机 ≈396px）→ 视口一律取**两种字体配置都可判别**的 `375×667`；**禁止**用 `letter-spacing` / 手写 `min-width` / 提交字体资产等「造溢出」手段让夹具变绿（布局造假）；判别性由 R3 反向自证（`PLANT_PAGE_OVERFLOW_GT0` 不等于 1 即判红）。
- **检查模块选择**：`select-checks.sh --tags "bug,code:js,scope:mobile" --files <本单 Files>` → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`；`WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP dropped=...`（`frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough` / `core-doc-check` / `core-update-audit` / `design-doc-coverage` / `contract-check` / `api-path-check` / `fn-contract-check` / `e2e-replay-assertion` / `migration-audit` / `silent-error-check` / `reachability` / `import-removal` / `external-api-check` / `test-and-audit-card` / `replay-equivalence` / `multi-node-collaboration`）已在 Decision Lock D9 显式登记，不静默忽略；`frontend-diag` 触发前提（Console 报错 / 新增诊断）本单不适用（缺陷由静态机制 + 真实布局定位，且不新增 console 诊断）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|----------|------|------|------|
| F1 | H5 `ScrollView scrollX` 的横向滚动能力 | 无（容器无 `overflow-x`，`scrollLeft` 无效），内容撑宽页面 | **翻转**：`scrollX` 为真 ⇒ shim 合并 `overflowX:auto` / `overflowY:hidden` / `-webkit-overflow-scrolling:touch` / `maxWidth:100%` | 正文验收方向 1、2 |
| F2 | weapp `<scroll-view scroll-x>` | 原生横向滚动 | **保持**：weapp 构建不经过 shim | 正文「weapp 行为不变」 |
| F3 | H5 纵向 `ScrollView scrollY` 的 overflow | 无 `overflowY`（#3370 族） | **保持**：本单不注入纵向契约，纵向页仍由 #3370 逐页承担 | 正文「不属本单」 |
| F4 | 调用方 `style` 的优先级 | 直接透传到 `div` | **保持**：合并顺序为「横向契约在前、调用方 `style` 在后」，调用方显式 `overflowX` 仍是最终值 | 不破坏既有覆盖语义 |
| F5 | `MyLeases.jsx` 的 chips 容器写法（`scrollX` / `className` / `enhanced` / `showScrollbar`） | 现状即最终值 | **保持**：调用点零改动 | 正文验收方向 1「调用点零改动」 |
| F6 | `data-scroll-x="1"` 定位标记（#3372 引入） | 仅标记，不参与样式 | **保持**：本单复用该标记定位容器，不新增第二个标记 | 与 #3372 同源，避免双标记 |
| F7 | weapp 副本 `pages-weapp/MyLeases.jsx` 的 `Picker` 形态 | 与 H5 chips 形态不同 | **保持**：形态差异归 C3 族，不在本单统一 | 正文未要求统一形态 |
| F8 | `showScrollbar={false}` 的滚动条隐藏语义 | #3372 仅剥离属性，不映射样式 | **保持**：不实现滚动条隐藏（纯外观） | Out of Scope |

- **被翻转的既有断言：无。** `frontend-mobile/scripts/page-smoke/` 现有用例无任何「横向容器 overflow / 页面宽度」断言（已 `grep` 核对：无 `scrollWidth` / `overflowX` / `scrollX` 断言）。R4 以「3 个既有用例文件全绿 + 这 3 个文件零改动」证明未回归。

### 3. 变更点（逐文件，含验证方式）

**3.0 修法对比（单一 owner 的裁定依据）**

| 方案 | 做法 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| **A（选）** | `frontend-mobile/src/taro-shim.js` 的 `ScrollView` 组件内：`scrollX` 为真时合并横向滚动契约（`overflowX:auto` + `overflowY:hidden` + `-webkit-overflow-scrolling:touch` + `maxWidth:100%`） | 单一 owner；调用点零改动；未来 `scrollX` 页面自动受益；可与 #3372 同一组件内共存；负例可定点剥离 | shim 行为增加一个分支（需 R1 契约 + R2/R3 布局双向证明） | **采用** |
| B | 在 `MyLeases.jsx` 的 chips 容器上手写 `style={{overflowX:'auto'}}` | 不动 shim | 判定复制到每个 `scrollX` 调用点（AGENTS 单一 owner 原则冲突；下一处必再踩）；无法证明「调用点零改动」 | 否（D1） |
| C | 走 #3370 的逐页纵向三件套 | 与纵向族同形 | #3370 是**纵向** `overflowY` 逐页收口；横向只有 1 个调用点，逐页改等于把契约散落 | 否（D2） |
| D | 全局 `#root { overflow-x: hidden }` | 一行解决 | 掩盖所有横向溢出（含未来真实缺陷）；不产生滚动容器 → chips 仍不可横滑，与验收方向 2 冲突 | 否（D3） |

**B1 `frontend-mobile/src/taro-shim.js`（核心，H5-only；依赖 #3372 的组件化成果）**
- 在 `ScrollView` 组件已剥离 Taro 专有 props 的位置之后，追加横向契约（顺序：先判定、再合并，调用方 `style` 最后展开）：
  - 锚点注释（负例定点剥离用，逐字保留）：`// #3381:HORIZONTAL_OVERFLOW_CONTRACT:BEGIN` … `// #3381:HORIZONTAL_OVERFLOW_CONTRACT:END`；
  - 判定：`scrollX` 为真（`props.scrollX === true` 或 truthy）→ 契约对象 `{ overflowX: 'auto', overflowY: 'hidden', WebkitOverflowScrolling: 'touch', maxWidth: '100%' }`；否则契约对象为空；
  - 合并：`const mergedStyle = contract ? { ...contract, ...(props.style || {}) } : props.style`（调用方显式值优先）；
  - `scrollX` 仍作为 Taro 专有属性被剥离，不落到 DOM；`data-scroll-x="1"` 保持 #3372 的写法；
  - `scrollY` 路径**不**注入 `overflowX`（F3）。
- 验证：R1（`WRAPPER_*`）、R2/R3（真实布局）、R6（ESLint）。

**B2 新增 `frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx`（R1，组件契约，jsdom `render(`）**
- `import { ScrollView } from '../../src/taro-shim'`；`render(<ScrollView scrollX style={{ padding: 8 }}>…</ScrollView>)` 后取根元素断言：
  1. `el.style.overflowX === 'auto'`、`el.style.overflowY === 'hidden'`、`el.style.webkitOverflowScrolling === 'touch'`、`el.style.maxWidth === '100%'`；
  2. 调用方 `style.padding` 仍在（合并未丢失调用方值）；
  3. `el.getAttribute('data-scroll-x') === '1'`，且**不**存在 `scrollx` / `enhanced` / `showscrollbar` DOM 属性；
  4. 纵向：`render(<ScrollView scrollY>…)` 的根元素**无** `overflowX`、无 `maxWidth:100%` 契约（`WRAPPER_SCROLLY_UNAFFECTED`）；
  5. 调用方显式 `style={{overflowX:'scroll'}}` 时最终值为 `scroll`（F4 覆盖顺序）。
- 验证：R1。

**B3 新增 `scripts/verify-3381-layout.mjs`（R2/R3，真实 Chromium 布局夹具，repo 根，仿 `scripts/verify-3267.mjs`）**
- 入参：`node scripts/verify-3381-layout.mjs <main|plant> <outdir>`；
- 步骤（main）：
  1. 以 `frontend-mobile` 为 cwd 生成真实 CSS：`node_modules/.bin/tailwindcss -c tailwind.config.mjs -i src/index.css -o <outdir>/tailwind.css`（失真即 exit 2）；
  2. 用 `frontend-mobile/node_modules/esbuild` 打包入口：`import MyLeases from '<repo>/frontend-mobile/src/pages/MyLeases.jsx'` + `createRoot`，alias `@tarojs/components` → `frontend-mobile/src/taro-shim.js`、`react-router-dom` → 生成的 stub（`useNavigate` / `useSearchParams`）、`@tarojs/taro` → `frontend-mobile/scripts/page-smoke/taro-stub.js`，`jsx: 'automatic'`；
  3. 写夹具页：`<link rel=stylesheet href=tailwind.css>` + 预置脚本（`localStorage.token` 写顾客 JWT 形状、`window.fetch` 确定性桩：任意 `/orders?...` 返回 `{code:20000,data:{list:[…],total:2}}` 并记录 URL）+ bundle；视口 `--window-size=375,667`（脚本默认 `VIEWPORT=375,667`，可用 `LAYOUT_VIEWPORT` 覆盖但不得偏离计划值）；
  4. `chrome-headless-shell --headless=new --no-sandbox --disable-gpu --virtual-time-budget=20000 --dump-dom`，从 `<pre id="result">` 取 base64 JSON；
  5. 采样：`INNER_WIDTH`、`DOC_SCROLL_WIDTH`、`PAGE_OVERFLOW_PX = max(0, round(DOC_SCROLL_WIDTH - INNER_WIDTH))`（≤1px 取整归零）、容器 `document.querySelector('[data-scroll-x="1"]')` 的 `clientWidth/scrollWidth`、`scrollLeft` 赋值 200 后回读、容器内 `button` 计数、点击「租赁中」chip 后再等一拍并统计含 `status=in_lease` 的请求数、`window.onerror` 收集；
- 步骤（plant）：把 `frontend-mobile/src/taro-shim.js` 复制为 `frontend-mobile/scripts/page-smoke/__plant-3381-shim.js`（运行时生成、trap 删除、不入库），删除 `#3381:HORIZONTAL_OVERFLOW_CONTRACT:BEGIN…END` 区间（锚点缺失 → `PLANT_ANCHOR_MISSING` exit 2），alias 指向该副本，其余夹具完全相同；
- 输出：向 stdout 打印测量行，由 runner 转成 token；不落 `tmp/` 作为唯一证据。
- 验证：R2 / R3。

**B4 新增 `scripts/verify-3381.sh`（`r1`–`r6`；`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3381`；末行 `verify_lib_finish 3381`；重命令经 `~/.config/opencode/scripts/heavy-run.sh`；含 `node22_env` 与依赖自检，结构对照 `scripts/verify-3160.sh` / `scripts/verify-3108.sh`）**
- `r1` 跑 `scrollx-contract-3381.test.jsx`（vitest，`--config vitest.config.js`，cwd=`frontend-mobile`）；`r2` 跑 `node scripts/verify-3381-layout.mjs main <outdir>`；`r3` 跑 `node scripts/verify-3381-layout.mjs plant <outdir>`；`r4` 一次跑 3 个既有用例（`smoke.test.jsx` / `home-scroll-layout.test.jsx` / `instrument-loss-2615.test.jsx`）并断言这 3 个文件未被本单改动；`r5` 文档口径静态断言；`r6` ESLint（shim + 新用例）+ `WEAPP_SHIM_ALIAS` + 调用点/weapp 副本零改动 + 页面层 `overflowX` 计数。
- 验证：R1–R6 各自产物。

**B5 文档（R5，`[Core Update Required]`）**
- `docs/cases/h5-weapp-differences.md`：§2 新增**下一可用编号**（当前基线最大 `A29` → 预期 `A30` 起；取开工时最大号 +1。`scrollX` 横向滚动：H5 由 `taro-shim` 的 `ScrollView` 补 `overflowX:auto` + `overflowY:hidden` + `-webkit-overflow-scrolling:touch` + `maxWidth:100%`；weapp 原生 `<scroll-view scroll-x>`；判定「可接受差异 + 语义等价」：内容不收缩、页面不被撑宽、容器可横滑）；§4 把 **C6** 更新为已收敛（`#3381`），保留行文形如 C2/C4/C5。
- `docs/spec/ui/ui.md` §2.1a：新增一行准则「横向滚动条必须用 `<ScrollView scrollX>`（H5 由 `taro-shim` 提供 `overflowX` 契约，weapp 原生）；内容 `whitespace-nowrap`；禁止在页面手写 `overflowX` / `overflow-x-auto` 或把 chips 行塞进普通 `<View>`」。
- 验证：R5。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `ScrollView` 横向契约组件级（`overflowX/overflowY/webkit/maxWidth` + style 合并 + 标记 + 纵向不受影响 + 调用方覆盖；jsdom `render(`） | `frontend-mobile/src/taro-shim.js`、`frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx` | `bash scripts/verify-3381.sh r1` | 横向 `scrollX` / 纵向 `scrollY` / 调用方显式 `overflowX` 三态 | H5（Vite/shim，jsdom） | `WRAPPER_SCROLLX_OVERFLOWX=1`、`WRAPPER_SCROLLX_OVERFLOWY=1`、`WRAPPER_SCROLLY_UNAFFECTED=1`、`WRAPPER_STYLE_MERGED=1`、`WRAPPER_MARKER=1`、`VITEST_EXIT_WRAPPER=0` | R1（`docs/evidence/3381/R1-contract.txt`） |
| R2 真实布局正例：chips 条可横滑、页面不被撑宽、chip 可点且改筛（真实 Chromium + 真实 Tailwind CSS + 真实页面组件，调用点零改动） | `scripts/verify-3381-layout.mjs`（夹具入口为生产页面组件与生产 shim） | `bash scripts/verify-3381.sh r2`（路由 `/my-leases`，视口 375×667） | 首屏 `total=2`；容器内 7 个 chip；点「租赁中」 | H5（真实 Chromium 布局引擎） | `PAGE_OVERFLOW_PX=0`、`CHIPS_SCROLLABLE=1`、`CHIPS_SCROLLED=1`、`CHIPS_COUNT=7`、`CHIP_CLICK_REQUESTS=1`、`RENDER_ERRORS=0`、`HARNESS_EXIT=0` | R2（`docs/evidence/3381/R2-layout.txt`） |
| R3 负例：剥离横向契约锚点块 → 同一夹具页面被撑宽且容器不可横滑（红绿可证） | `frontend-mobile/src/taro-shim.js`（运行时 plant 副本）、`scripts/verify-3381-layout.mjs` | `bash scripts/verify-3381.sh r3` | 同 R2 夹具，alias 指向剥离契约的 shim 副本 | H5（真实 Chromium 布局引擎） | `PLANT_PAGE_OVERFLOW_GT0=1`、`PLANT_CHIPS_SCROLLED=0`、`PLANT_RENDER_ERRORS=0`、`HARNESS_PLANT_EXIT=0` | R3（`docs/evidence/3381/R3-negative.txt`） |
| R4 既有用例回归（shim 属共享层，必须证明未回归且既有用例零改动） | `frontend-mobile/scripts/page-smoke/`（3 个既有文件，未改） | `bash scripts/verify-3381.sh r4`（一次 vitest 跑 3 个文件） | fix commit 的既有用例 | H5（jsdom） | `REGRESSION_FILES=3`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3381/R4-regression.txt`） |
| R5 文档口径（evidence_type: static）：§2 新增横向滚动行（下一可用 A 编号）、C6 收敛、§2.1a 新准则 | `docs/cases/h5-weapp-differences.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3381.sh r5` | 修后文档 | 不适用（文档） | `DIFF_TABLE_SCROLLX_ROW=1`、`DIFF_C6_RESOLVED=1`、`UI_SPEC_SCROLL_X=1`、`DOCS_EXIT=0` | R5（`docs/evidence/3381/R5-docs.txt`） |
| R6 静态隔离（evidence_type: static）：ESLint 零 no-undef、weapp 构建链无 shim alias、调用点与 weapp 副本零改动、页面层零 `overflowX` | `frontend-mobile/src/taro-shim.js`（另对 weapp 构建链配置、H5 调用点与 weapp 原生副本做只读断言） | `bash scripts/verify-3381.sh r6` | fix commit 的变更集 | 不适用（静态） | `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`、`WEAPP_SHIM_ALIAS=0`、`CALLSITE_UNCHANGED=1`、`WEAPP_COPY_UNCHANGED=1`、`PAGE_LEVEL_OVERFLOWX=0` | R6（`docs/evidence/3381/R6-static.txt`） |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `render(<ScrollView scrollX style={{padding:8}} onScrollToLower={spy}>chips</ScrollView>)`；纵向 `render(<ScrollView scrollY>…)`；覆盖态 `render(<ScrollView scrollX style={{overflowX:'scroll'}}>…)` | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/scrollx-contract-3381.test.jsx`（包装于 `scripts/verify-3381.sh r1`） | `docs/evidence/3381/R1-contract.txt` | 横向根元素 `style.overflowX==='auto'`、`style.overflowY==='hidden'`、`webkitOverflowScrolling==='touch'`、`maxWidth==='100%'`；调用方 `padding:8px` 保留；`data-scroll-x==='1'`；无 `scrollx`/`enhanced`/`showscrollbar` DOM 属性；纵向根元素**无** `overflowX` 与 `maxWidth:100%`；覆盖态最终值 `scroll` | 判定条件丢掉 `scrollX`（纵向也注入）→ `WRAPPER_SCROLLY_UNAFFECTED` 失配；把契约写在调用页 → R1 各项为 0；合并顺序颠倒（契约盖掉调用方）→ 覆盖态取值失配 |
| R2 | 真实 Chromium（视口 375×667）、真实 `tailwind.config.mjs` 产物 CSS、真实 `frontend-mobile/src/pages/MyLeases.jsx` + 真实 shim；`localStorage.token`=顾客 JWT 形状；`window.fetch` 桩对 `/orders?...` 返回 `{code:20000,data:{list:[2 条],total:2}}` 并记录 URL | `bash scripts/verify-3381.sh r2`（`scripts/verify-3381-layout.mjs main`） | `docs/evidence/3381/R2-layout.txt` | `documentElement.scrollWidth - innerWidth` 取整后为 0；`[data-scroll-x="1"]` 的 `scrollWidth > clientWidth`；该容器 `scrollLeft` 赋 200 后回读大于 0；容器内 `button` 恰好 7 个；点击「租赁中」后出现含 `status=in_lease` 的请求；`window.onerror` 为空 | 容器无 `overflowX` 时页面被撑宽（R3 判定）；chips 只剩 1 项（夹具退化）→ 溢出量 0 → R3 判红；容器不可横滑（`scrollLeft` 回读 0）→ `CHIPS_SCROLLED` 失配 |
| R3 | 与 R2 完全相同的夹具、CSS、视口与页面组件，只把 `@tarojs/components` alias 指向「剥离 `#3381:HORIZONTAL_OVERFLOW_CONTRACT` 区间」的 shim 副本（运行时生成） | `bash scripts/verify-3381.sh r3`（`scripts/verify-3381-layout.mjs plant`） | `docs/evidence/3381/R3-negative.txt` | 页面横向溢出量大于 0（宽于视口）；容器 `scrollLeft` 赋 200 后回读仍为 0；渲染无 error | 锚点缺失 → exit 2（不得判负例成立）；plant 未生效（仍走修后 shim）→ 溢出量 0 → 判红；用 `tmp/` 手搓 HTML 代替真实组件 → 与 R2 夹具不一致，判红 |
| R4 | fix commit 的 3 个既有用例（`smoke.test.jsx` / `home-scroll-layout.test.jsx` / `instrument-loss-2615.test.jsx`），未改动 | `bash scripts/verify-3381.sh r4` | `docs/evidence/3381/R4-regression.txt` | vitest 三文件 exit 0；`git diff --name-only $(git merge-base origin/develop HEAD) HEAD` 的变更集不含这 3 个文件 | 任一既有用例失败 → `REGRESSION_EXIT` 非 0；为适配本单改动既有用例 → `REGRESSION_UNCHANGED` 失配 |
| R5 | 修后 `docs/cases/h5-weapp-differences.md`（§2 横向滚动新行、§4 C6 收敛行）与 `docs/spec/ui/ui.md`（§2.1a 新行） | `bash scripts/verify-3381.sh r5` | `docs/evidence/3381/R5-docs.txt` | §2 该行含 `scrollX`、`overflowX`、`overflowY`、`data-scroll-x`、判定「语义等价」（编号不钉死，只断言行存在且唯一）；C6 行含 `#3381` 且含「已收敛」；§2.1a 新行含 `scrollX` 与 `taro-shim` 与「禁止」 | 只改一份文档 → 对应 token 失配；C6 未链 `#3381` 或未标收敛 → `DIFF_C6_RESOLVED` 失配；§2.1a 未写禁止页面手写 `overflowX` → `UI_SPEC_SCROLL_X` 失配 |
| R6 | fix commit 的 shim + 新用例 + `frontend-mobile/config/index.js`（只读断言）+ 调用点与 weapp 副本（只读断言） | `bash scripts/verify-3381.sh r6` | `docs/evidence/3381/R6-static.txt` | ESLint 对 shim + 新用例 exit 0 且 `no-undef` 计数 0；`config/index.js` 中 `@tarojs/components` 命中 0；`git diff --name-only $(git merge-base origin/develop HEAD) HEAD` 不含 `frontend-mobile/src/pages/MyLeases.jsx` 与 `frontend-mobile/src/pages-weapp/MyLeases.jsx`；`frontend-mobile/src/pages/*.jsx` 中 `overflowX` 命中 0 | 漏 import / 用未定义变量 → `LINT_NO_UNDEF` 非 0；把 shim alias 进 weapp 构建 → `WEAPP_SHIM_ALIAS` 非 0；顺手改调用点 → `CALLSITE_UNCHANGED` 失配；把契约写进调用页 → `PAGE_LEVEL_OVERFLOWX` 非 0 |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3381.sh r1` | `docs/evidence/3381/R1-contract.txt` | exit 0；首行 provenance；含 `WRAPPER_SCROLLX_OVERFLOWX=1`、`WRAPPER_SCROLLX_OVERFLOWY=1`、`WRAPPER_SCROLLY_UNAFFECTED=1`、`WRAPPER_STYLE_MERGED=1`、`WRAPPER_MARKER=1`、`VITEST_EXIT_WRAPPER=0`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 判定条件去掉 `scrollX`（纵向也注入）→ `WRAPPER_SCROLLY_UNAFFECTED` 失配；把契约写进调用页 → R1 各项为 0；合并顺序颠倒 → 覆盖态取值失配 | dev |
| R2 | `bash scripts/verify-3381.sh r2` | `docs/evidence/3381/R2-layout.txt` | exit 0；首行 provenance；含 `PAGE_OVERFLOW_PX=0`、`CHIPS_SCROLLABLE=1`、`CHIPS_SCROLLED=1`、`CHIPS_COUNT=7`、`CHIP_CLICK_REQUESTS=1`、`RENDER_ERRORS=0`、`HARNESS_EXIT=0`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 页面被撑宽 → `PAGE_OVERFLOW_PX` 非 0；容器不可横滑 → `CHIPS_SCROLLED` 失配；chips 少渲染 → `CHIPS_COUNT` 失配；chip 点击未改筛 → `CHIP_CLICK_REQUESTS` 失配 | dev |
| R3 | `bash scripts/verify-3381.sh r3` | `docs/evidence/3381/R3-negative.txt` | exit 0；首行 provenance；含 `PLANT_PAGE_OVERFLOW_GT0=1`、`PLANT_CHIPS_SCROLLED=0`、`PLANT_RENDER_ERRORS=0`、`HARNESS_PLANT_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | plant 未生效（仍走修后 shim）→ `PLANT_PAGE_OVERFLOW_GT0` 失配；锚点缺失 → exit 2（不得判负例成立）；夹具退化（chips 只剩 1 项）→ 溢出量 0 → 判红 | dev |
| R4 | `bash scripts/verify-3381.sh r4` | `docs/evidence/3381/R4-regression.txt` | exit 0；首行 provenance；含 `REGRESSION_FILES=3`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一既有用例失败 → `REGRESSION_EXIT` 非 0；为适配本单改动既有用例 → `REGRESSION_UNCHANGED` 失配；少跑一个文件 → `REGRESSION_FILES` 失配 | dev |
| R5 | `bash scripts/verify-3381.sh r5` | `docs/evidence/3381/R5-docs.txt` | exit 0；首行 provenance；含 `DIFF_TABLE_SCROLLX_ROW=1`、`DIFF_C6_RESOLVED=1`、`UI_SPEC_SCROLL_X=1`、`DOCS_EXIT=0`；末行 `RESULT: PASS`；`evidence_type: static` | 4 个 token 全为期望值 | 只改一份文档 → 对应 token 失配；C6 未链 #3381 或未标收敛 → `DIFF_C6_RESOLVED` 失配；§2.1a 未写禁止页面手写 overflowX → `UI_SPEC_SCROLL_X` 失配 | dev |
| R6 | `bash scripts/verify-3381.sh r6` | `docs/evidence/3381/R6-static.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`、`WEAPP_SHIM_ALIAS=0`、`CALLSITE_UNCHANGED=1`、`WEAPP_COPY_UNCHANGED=1`、`PAGE_LEVEL_OVERFLOWX=0`；末行 `RESULT: PASS`；`evidence_type: static` | 6 个 token 全为期望值 | 漏 import / 用未定义变量 → `LINT_NO_UNDEF` 非 0；把 shim alias 进 weapp → `WEAPP_SHIM_ALIAS` 非 0；顺手改调用点或 weapp 副本 → 对应 token 失配；把契约写进调用页 → `PAGE_LEVEL_OVERFLOWX` 非 0 | dev |

### 6. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3381`）；`dirty=true` 视为证据无效（必须在 fix commit 之后的干净树重跑）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3381` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r5 → r6 → r4 → r1 → r3 → r2`，再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：组件契约只由 R1 承担；真实布局「可横滑 + 不撑宽 + chip 可点」只由 R2；红绿可证只由 R3；回归只由 R4；规格口径只由 R5；lint + weapp 中性 + 单一 owner 只由 R6。禁止用「构建通过」「源码里 grep 到 `scrollX`」「jsdom 样式对象」替代 R2/R3 的布局结论。
- **用户面语义**：R2 断言对象是**浏览器里的布局事实**（页面 `scrollWidth`、容器 `scrollLeft`、实际发出的 `status=` 请求），不是源码变量名。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3381/R1-contract.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3381/R2-layout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3381/R3-negative.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3381/R4-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3381/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3381/R6-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3381/pre-ready-3381.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3381/evidence.json`：`schema_version=1`、`issue=3381`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(`：`ScrollView` 横向契约形状、style 合并、标记、纵向中性 |
| R2 | render | 真实 Chromium 布局：页面不被撑宽、容器可横滑、chip 可点并改筛 |
| R3 | render | 真实 Chromium 负例：剥离契约后页面撑宽、容器不可横滑 |
| R4 | render | 既有 3 个 jsdom 用例回归 |
| R5 | static | 文档口径静态断言（非 UI 行；Decision Lock D9 的 Owner 豁免） |
| R6 | static | ESLint + weapp 构建链 + 变更集静态断言（非 UI 行；同上） |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一 owner = `frontend-mobile/src/taro-shim.js` 的 `ScrollView`**；`MyLeases.jsx` 调用点零改动（R6 `CALLSITE_UNCHANGED` 为硬约束）；禁止各页手写 `overflowX`（R6 `PAGE_LEVEL_OVERFLOWX` 为硬约束） | Architect（正文验收方向 1 第一选项 + AGENTS 单一 owner） |
| D2 | **不采用 #3370 的逐页纵向三件套做横向**：#3370 是纵向 `overflowY` 逐页收口；横向只有 1 个调用点，逐页改会让契约散落且无法证明单一 owner | Architect（正文「不属本单」+ §3.0 方案 C） |
| D3 | **不做全局 `#root { overflow-x:hidden }`**：会掩盖未来真实横向溢出，且不产生滚动容器（chips 仍不可横滑） | Architect（§3.0 方案 D） |
| D4 | **契约值固定**：`overflowX:'auto'`（可横滑）+ `overflowY:'hidden'`（不产生纵向滚动，与 weapp 横向容器一致）+ `WebkitOverflowScrolling:'touch'` + `maxWidth:'100%'`；`scrollY` 路径不注入 | Architect（F1/F3；R1 断言逐项） |
| D5 | **合并顺序 = 契约在前、调用方 `style` 在后**：调用方显式 `overflowX` 仍可覆盖，不破坏既有覆盖语义 | Architect（F4；R1 覆盖态断言） |
| D6 | **`scrollX` 仍被剥离、`data-scroll-x="1"` 复用**（#3372 的标记），不新增第二标记 | Architect（与 #3372 同源） |
| D7 | **前置依赖 `#3372`**：本单只在其组件化成果上追加分支；#3372 未达 `ready`/`done` 前 `/work` 必须 HOLD，禁止自行重写 `ScrollView` | Architect（同文件、同 owner，避免双实现与合并冲突） |
| D8 | **布局结论只由真实 Chromium 承担**（jsdom 无布局）：R2/R3 是唯一布局证据；jsdom 只承担契约形状（R1） | Architect（正文验收方向 2；§1 工具盲区 1） |
| D9 | **UI static exemption（Owner 豁免）**：R5 / R6 断言的是文档与静态检查（`evidence_type: static`），不适用 `render(` 形状要求；R1–R4 是行为级 `render(` 证据。selector 告警 `WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP dropped=...`（`frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough` / `core-doc-check` / `core-update-audit` / `design-doc-coverage` / `contract-check` / `api-path-check` / `fn-contract-check` / `e2e-replay-assertion` / `migration-audit` / `silent-error-check` / `reachability` / `import-removal` / `external-api-check` / `test-and-audit-card` / `replay-equivalence` / `multi-node-collaboration`）本单不适用：无新增控件/交互、无多 section/locale/export、无富文本、无 API/契约变更；已显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D10 | **weapp 中性由静态证明承担**：weapp 构建链不 alias `@tarojs/components`（R6 `WEAPP_SHIM_ALIAS`），weapp 副本零改动（R6 `WEAPP_COPY_UNCHANGED`）；**不写**「weapp 真机已验证」 | Architect（正文「weapp 行为不变」；§1 盲区 7） |
| D11 | **真机惯性/滚动条外观不作矩阵行**：`-webkit-overflow-scrolling` 只断言声明存在；若 Owner 需要真机复核，由 `/review` 按 `scripts/ops-followup.sh --origin 3381` 生成人力清单，不写成本单已完成 | Architect（§1 盲区 6） |
| D12 | **口径权威**：`historical_baseline` = 修前（H5 无 `overflowX`、页面被撑宽、容器 `scrollLeft` 无效）；`target_semantics` = 修后（`scrollX` ⇒ 横向滚动容器、页面不撑宽、chip 可点）。历史基线只用于 R3 自证伪，正向断言只允许目标口径 | 本计划锁定（避免两套口径混用） |
| D13 | **不改 AGENTS.md**：其对 `taro-shim.js` 的摘要（「Vite 模式：@tarojs/components → HTML 元素映射」）在摘要粒度仍成立；细则进 `docs/spec/ui/ui.md` §2.1a | Architect（文档层级） |
| D14 | **记录非本机状态**：本计划不写入任何单机路径/私有脚本；基线 commit、行号锚点与判据命令均可由 `git show` / `grep` 复现；Chromium 定位以 `CHROME_BIN` 或 `$HOME/.cache/ms-playwright` 扫描的**代码机制**表述 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |
| D15 | **§2 差异编号不钉死**：基线最大号是 `A29`（`1c74a98e5`），且前置 #3372 落地新增了行 → 本单新增行取**开工时** `grep` 最大号 +1（预期 `A30` 起），R5 只断言「该行存在且唯一 + 内容齐备」，不断言具体编号 | Architect（编号并发写入冲突防护；D7 依赖带来的编号漂移） |
| D16 | **布局夹具视口固定 `375×667`（Rev 2）**：`390×844` 在无 CJK 字体的结点上不判别（chips 行 364px < 358px 内容盒），375 在有/无 CJK 字体两种结点上都判别；视口本身不设 token，「是否判别」由 R3 反向自证（`PLANT_PAGE_OVERFLOW_GT0` 必须为 1，否则 `RESULT: FAIL`）。禁止用字体资产、`letter-spacing`、`min-width` 等手段造溢出 | Architect（`fixture_mismatch` 升级收口；正文验收方向 2「一条 H5 渲染证据 + 一条负例」） |

### 10. Out of Scope

- **纵向 `overflowY` 契约缺失**（固定高度根层 + ScrollView 无 overflow → 内容不可达）→ #3370 及其子单；本单不写「已可纵向滚动」，也不改 `frontend-mobile/src/pages/MyLeases.jsx:193` 的纵向容器。
- **`onScrollToLower` / `onScrollToUpper` / `scrollIntoView` 等事件与滚动方法合成**→ #3372；本单不碰事件层。
- **`onScrollToRight` / 横向下拉刷新**：全仓 H5 页面 0 使用（已 `grep`），不实现。
- **`showScrollbar={false}` 的滚动条隐藏外观**（`scrollbar-width` / `::-webkit-scrollbar`）：纯外观、无功能影响，本单不实现。
- **H5 chips 与 weapp `Picker` 的形态统一**：属 C3（双实现页漂移）族，需独立收敛，不在本单。
- **其它页面横向溢出兜底**：本单只在 shim 提供 `scrollX` 契约；未使用 `scrollX` 的普通容器横向溢出属新缺陷，须另立 Issue。
- **真机（weapp / iOS Safari 惯性）回执**：本机无法产生，由 `/review` 人力清单承接。
- 不跑全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）；不跑 `npm run build:weapp`（weapp 源零改动，由 R6 静态证明构建链不经过 shim）。
- 不改后端 / API / DB / migration / i18n 文案 / 控件结构 / 新增页面。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5「我的租赁」子筛选条撑宽整页、无法横滑 | 进入 `/my-leases`，chips 超出视口 | `taro-shim.js` 把 `ScrollView` 映射为 `div`，`scrollX` 无落点，容器无 `overflow-x` | 无任何用例断言横向容器 overflow / 页面宽度；既有用例只断言首屏文案 | 任何未来用 `scrollX` 的 H5 容器 | H5 shim（`scrollX` ⇒ 横向契约） | R2（页面溢出 0）/ R3（剥离契约后溢出大于 0） | 单一 owner 的 shim 契约 + §2 差异行登记 + §2.1a 准则 |
| 页面级横向滚动导致左右整页拖动、顶栏错位 | 同上 | 溢出内容计入文档滚动区（`#root` 只限最大宽度，不裁剪） | 无用例测量 `documentElement.scrollWidth` | 所有 `overflow:visible` 且内容超宽的容器 | H5 shim（容器自身可滚动溢出） | R2 `PAGE_OVERFLOW_PX` | 真实布局测量进入 G0（R2/R3） |
| 修好一处又在另一处复发 | 新增 `scrollX` 页面 | 契约若写在调用页，会逐页复制 | 无「单一 owner」静态断言 | 全仓 `scrollX` 调用点 | H5 shim（集中一处） | R6 `PAGE_LEVEL_OVERFLOWX` | 文档 §2.1a 明确唯一写法 |
| 纵向容器被误伤（出现纵向滚动条 / 高度塌陷） | 在 `scrollY` 上也注入 `overflowX`/`overflowY` | 判定条件写成「所有 ScrollView」 | 无用例断言纵向中性 | 所有纵向 ScrollView（首页/购物车/订单列表） | H5 shim（仅 `scrollX` 分支） | R1 `WRAPPER_SCROLLY_UNAFFECTED` | R1 三态夹具（横向/纵向/覆盖） |
| 调用方自定义 `overflowX` 被 shim 覆盖 | 页面显式传 `style.overflowX` | 合并顺序把契约放最后 | 无用例断言覆盖顺序 | 所有给 ScrollView 传 `style` 的页面 | H5 shim（契约在前） | R1 覆盖态 | D5 + R1 |
| 用 jsdom 样式对象冒充「不撑宽页面」 | 只跑 vitest | jsdom 无布局引擎（`clientWidth`/`scrollWidth` 恒 0） | 此前无真实布局证据 | 所有布局类验收 | 证据层（真实 Chromium） | R2/R3 布局事实 | D8 写进 Decision Lock + §1 盲区 1 |
| 夹具 CSS 非生产产物导致布局失真 | 手搓 `style="display:flex"` 的静态页 | 未编译 Tailwind，`flex`/`whitespace-nowrap`/`px-4` 缺失 | 无「CSS 来源」断言 | 所有真实浏览器布局夹具 | 证据层（tailwind CLI 现编译） | R2/R3 同一 CSS 产物 | §1 盲区 3 + R2 assertion |
| 负例失效（红绿不可证） | plant 未真正剥离契约 | 剥离去掉了整段函数或锚点漂移 | 无负例自证 | 所有红绿行 | 证据层（锚点区间剥离） | R3 `PLANT_PAGE_OVERFLOW_GT0` | 锚点注释 + `PLANT_ANCHOR_MISSING` exit 2 |
| weapp 被误改或误以为通过 shim 生效 | 同一 `ScrollView` 组件被两端相信共用 | H5 走 Vite alias，weapp 走 Taro 原生组件 | 无构建链断言 | 所有 shim 组件 | 静态证明（R6） | R6 `WEAPP_SHIM_ALIAS` / `WEAPP_COPY_UNCHANGED` | D10 + R6 |
| 与 #3372 并行产生两套 `ScrollView` | 两单同改 shim | 未声明依赖 | 无依赖断言 | shim 组件化 | 流程层（Dependencies + HOLD） | 开工基线复核第 1 条 | D7 + `## Dependencies` |

### Files（变更文件清单）

- `frontend-mobile/src/taro-shim.js`（`ScrollView`：`scrollX` ⇒ 横向滚动契约 + 负例锚点注释）
- `frontend-mobile/scripts/page-smoke/scrollx-contract-3381.test.jsx`（新增：R1 组件契约）
- `scripts/verify-3381-layout.mjs`（新增：R2/R3 真实 Chromium 布局夹具 + plant 负例）
- `scripts/verify-3381.sh`（新增：`r1`–`r6` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/cases/h5-weapp-differences.md`（§2 新增横向滚动行（下一可用 A 编号）；§4 C6 标为已收敛 #3381）
- `docs/spec/ui/ui.md`（§2.1a 新增横向滚动容器准则）
- `docs/evidence/3381/plan.md`（本计划存档）
- `docs/evidence/3381/R1-contract.txt`
- `docs/evidence/3381/R2-layout.txt`
- `docs/evidence/3381/R3-negative.txt`
- `docs/evidence/3381/R4-regression.txt`
- `docs/evidence/3381/R5-docs.txt`
- `docs/evidence/3381/R6-static.txt`
- `docs/evidence/3381/evidence.json`
- `docs/evidence/3381/changed-files.txt`
- `docs/evidence/3381/work-summary.md`
- `docs/evidence/3381/pre-ready-3381.json`

### Dependencies

- #3372

> 依赖理由：本单只在其 `ScrollView` 组件化成果上追加横向分支（同一文件、同一 owner）。Rev 2 复核：前置已满足（`status:done`，`ScrollView` 组件化与 `data-scroll-x` 已在 `origin/develop` @ `1c74a98e5`），`/work` 可直接执行（开工时按 §1 基线复核逐条自检），禁止自行重写 `ScrollView`（见 D7）。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3381.sh r1`（组件契约）/ `r2`（真实布局正例）/ `r3`（负例红绿）/ `r4`（既有回归）/ `r5`（文档口径）/ `r6`（ESLint + weapp 中性 + 单一 owner）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3381 --summary-file docs/evidence/3381/work-summary.md --changed-files docs/evidence/3381/changed-files.txt --evidence-file docs/evidence/3381/evidence.json --report docs/evidence/3381/pre-ready-3381.json`
- 全量：`go build ./...` 编译冒烟本地执行（本单无 Go 改动）；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担；`npm run build:weapp` 不在本单执行（weapp 源零改动，R6 静态证明构建链不经过 shim）。
- 前端 lint：`cd frontend-mobile && npx eslint src/taro-shim.js scripts/page-smoke/scrollx-contract-3381.test.jsx`（包在 `r6` 内）。

### Workload

- Size: L
- Rev 2 重估：**不变** —— Δ1/Δ2 只改夹具视口与盲区登记，不增删文件与证据行；Δ3 只是基线刷新
- Basis: 8 个交付文件（1 个产品源：shim 横向分支；1 个 jsdom 用例；1 个真实 Chromium 布局夹具；1 个证据 runner；2 份核心文档；plan 快照）+ 6 条证据行（含 2 次真实浏览器布局运行与 1 次既有用例回归）；无后端、无 migration、无 API 契约、无 DB、无跨仓依赖。产品实现面虽小，但验收面覆盖「组件契约 + 真实布局 + 红绿自证 + 既有回归 + 规格口径 + 静态隔离」，按 rubric（>5 文件 / >4 证据行）计 L；不拆分：拆开会让 shim 分支与布局证据分属两单，证据与实现脱钩。
- Confidence: medium（缺陷由静态机制定位且沙盘可推演；真实 Chromium 夹具在本仓首次用于 mobile 页面，虚拟时间 / Tailwind CLI / 度量取整均由 R2 自身断言兜底；Rev 2 已把**字体度量**列为盲区 8，并用「两种字体配置都判别的 375 视口 + R3 反向自证」兜底）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/cases/h5-weapp-differences.md`（核心文档）§2 差异表 | A1–A29，无横向滚动契约条目 | 新增**下一可用编号**（开工时最大号 +1，基线为 `A29` → 预期 `A30`；编号不钉死）：H5 `ScrollView scrollX` 由 shim 补 `overflowX:auto` + `overflowY:hidden` + `-webkit-overflow-scrolling:touch` + `maxWidth:100%`；weapp 原生 `<scroll-view scroll-x>`；判定「可接受差异 + 语义等价」（内容不收缩、页面不被撑宽、容器可横滑） | 本单引入新的平台实现差异，按文件顶部「强制同步要求」必须先登记 |
| `docs/cases/h5-weapp-differences.md`（核心文档）§4 真分歧表 | C6 已存在（#3372 预登记：`scrollX` 横向变体 → #3381），当前仍为开放行 | 把 C6 更新为**已收敛（#3381）**，保留行文形如 C2/C4/C5 | 真分歧落地后必须闭链，不能长期滞留 |
| `docs/spec/ui/ui.md`（核心文档）§2.1a 跨端渲染基本准则 | 无横向滚动容器准则 | 新增一行：**横向滚动条必须用 `<ScrollView scrollX>`**（H5 由 `taro-shim` 提供 `overflowX` 契约，weapp 原生）；内容 `whitespace-nowrap`；**禁止**页面手写 `overflowX` / `overflow-x-auto` 或把 chips 行塞进普通 `<View>` | 规格层缺少「横向滚动容器怎么写」的权威口径，是本缺陷无人拦截的根因之一 |

*Model: DeepSeek V4.1 Flash 1017*


