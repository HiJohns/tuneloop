## Accepted Plan (Rev 2)

Issue: #3372 — [BUG][H5] ScrollView 的 onScrollToLower 在 H5（taro-shim = div）无效 → 列表触底分页不触发
Checks-Index: v1
Tags: bug, code:js, scope:mobile

> **Rev 2（2026-12-13）—— 消解 `/work` 的 plan_gap 并锁定编号口径**
>
> 1. **文档条目编号锁定 `A28`**：Rev 1 写「§2 只到 A24 → 新增 A25」，但 `A25`（#3122 成员添加/邀请）与 `A26`（#3313 注册收货地址）在 Rev 1 自己的基线 `63ea04f94` 就已存在；本次复核 `origin/develop` @ `2b28c405b` 又新增了 `A27`（#3377 定高滚动容器）。故本单的差异条目为 **`A28`**；§4 横向变体仍为 **`C6`**（§4 现到 `C5`，空闲）。
> 2. **R5 的 token 不再锚定字母序**：`DIFF_TABLE_A25` → **`DIFF_TABLE_3372`**、`DIFF_DIVERGENCE_C6` → **`DIFF_DIVERGENCE_3381`**（`UI_SPEC_SCROLL_LOWER` 不变）。断言语义改为「§2 存在一行同时含 `#3372` + `onScrollToLower` + `lowerThreshold` + `50` + 语义等价」「§4 存在一行同时含 `scrollX` + `#3381`」，与仓库既有口径一致（`scripts/verify-3377.sh` 用 `DOC_H5WEAPP_3377` 以 **Issue 号**锚定，而非 `A27`）。理由：`A*` / `C*` 是**共享表的行号**，同族兄弟单（#3370 的子单 S1–S4、#3381）并行登记必然互相占号；token 若写成行号，就会出现「实现正确、token 失配」这类与本单缺陷无关的返工。语义一条不减（阈值 50、语义等价、链 #3381 全部保留）。
> 3. **三处基线漂移已在计划内更正（不改变实现面）**：
>    - `frontend-mobile/src/pages/InstrumentLossManage.jsx:98-99` 现已带 `overflowY: 'auto'`（#3375 已合入）→ §0 与 D8 里「该页仍缺 overflowY」不再成立；
>    - `frontend-mobile/src/pages/MyLeases.jsx:193` 仍缺 `overflowY`，且该页正被同族 S4 **#3376** 改动（wip）→ R2 用度量注入证明**事件契约**，不依赖真实可滚动；R6 的 `CALLSITE_PAGES_UNCHANGED` 只约束**本单 diff**，不约束他人并发改动；
>    - `frontend-mobile/src/taro-shim.js` 第 26 行已有 `import React from 'react'`（供 `RichText` 用）→ B1 是**扩建这一条 import**（加 `forwardRef` / `useRef` 具名导入），不新增第二个 `react` import 语句。

> **Architect 裁定摘要（只读核对 `origin/develop` @ `63ea04f94`）**
>
> 1. **缺陷成立，且根因比正文更集中**：`frontend-mobile/vite.config.mjs` 把 `@tarojs/components` alias 到 `frontend-mobile/src/taro-shim.js`，其中 `ScrollView = 'div'`。React 对 `onScrollToLower`（Taro 专有 camelCase）在 DOM 元素上**不挂监听**——它不是 `onScroll` 的别名，也不在 React 的已知事件表里。因此 H5 端 4 个页面的 `onScrollToLower` 回调**0 触发**（与正文判断一致），而 weapp 走真实 `<scroll-view>` 正常。
> 2. **修法只有一个 owner**：`taro-shim.js` 把 `ScrollView` 由字符串 `'div'` 改为 `forwardRef` 组件——H5 下用 `onScroll` + `scrollHeight - scrollTop - clientHeight <= lowerThreshold`（默认 50，与 weapp 原生 `lowerThreshold` 同名同义）合成 `onScrollToLower`，并剥离 Taro 专有 props（`scrollY` / `scrollX` / `enhanced` / `showScrollbar` / `enableBackToTop` / `scrollWithAnimation` / `lowerThreshold` 等）。**4 个调用页的 `onScrollToLower` 调用点零改动**（它们本来就写了该 prop；唯一页面改动是 `MyRepairs` 的守卫语义，见 §0 第 4 行），不会产生第二套判定，也不动 weapp（weapp 构建不经过 shim，见 §1）。
> 3. **正文的一处前提需要更正（已实证）**：`MyRepairs` 的**顾客**路径存在**独立第二阻塞点**——`frontend-mobile/src/pages/MyRepairs.jsx` 的触底守卫是 `if (svcHasMore && !svcLoadingMore && !loading)`，而 `loading` 只在员工分支 `fetchRepairs()` 里被置 `false`（`:65` `setLoading(true)` / `:104` `setLoading(false)`），顾客从不调用它 → 顾客的 `我的维修服务` 在 **weapp 上也不翻页**。若只修 shim，该页对顾客仍然「只能看到第一页」，与正文验收方向 3 冲突。故本单把该守卫改为 `servicesLoaded`（顾客首屏请求完成后才允许续页；员工服务 tab 无分页列表，`servicesLoaded` 恒 `false` → 不会误翻页）。
> 4. **正文挂起的横向变体（`scrollX`）判为不同族**：它缺的是容器 `overflowX` 契约（#3370 族），不是事件侧；且 #3370 的命中表未覆盖 `MyLeases.jsx:177`。已另立 **#3381**，并在 `docs/cases/h5-weapp-differences.md` §4 登记为 C6。
> 5. **证据形态**：R1 = `taro-shim` 的 `ScrollView` 组件契约（jsdom 真实 `render(` + `fireEvent`，含默认/自定义 `lowerThreshold`、非触底负例、同位置去重、ref 转发、Taro 专有 props 剥离、不可测量负例）；R2 = 4 个页面**各自**一条「触底 → 下一页请求」+ 一条「未触底不请求」负例；R3 = 修前形态自证伪（把 `ScrollView` mock 回字符串 `'div'` → 同样夹具必须判 0）；R4 = 既有页面冒烟/首页/丢失记录回归；R5 = 文档口径；R6 = ESLint + weapp 不经过 shim + 3 个等价调用页与 weapp 副本零改动。
> 6. **零后端、零 API、零 DB、零 migration、零新增控件、零文案**：只改 H5 shim 的一个组件 + 一条守卫 + 测试 + 文档。

### 0. 现状判定（逐条，`origin/develop` @ `63ea04f94`；Rev 2 复核 @ `2b28c405b`）

| # | 位置（内容锚定） | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/taro-shim.js` 的 `export const ScrollView = 'div'` | ScrollView 是字符串 → React 渲染裸 `div`；Taro 专有事件/属性无落点 | **本单改**：改为 `forwardRef` 组件（合成 `onScrollToLower` + 剥离专有 props） |
| 2 | `frontend-mobile/vite.config.mjs` 的 `alias: { '@tarojs/components': ... }` | H5（Vite）把组件库整体替换为 shim；`Makefile` 的 H5 构建走 `npm run build`（Vite） | **不改**：这是 H5 架构基线 |
| 3 | `frontend-mobile/config/index.js` 的 `mini.webpackChain` alias | weapp（Taro webpack5）只 alias `react-router-dom` / `lucide-react` / `antd` / `@ant-design/icons`，**不 alias** `@tarojs/components` | **不改**：weapp 走原生组件 → 本单对 weapp 中性 |
| 4 | `frontend-mobile/src/pages/MyRepairs.jsx` 触底守卫（`onScrollToLower={() => { if (svcHasMore && !svcLoadingMore && !loading) setSvcPage(p => p + 1) }}`） | `loading` 只在员工分支 `fetchRepairs()` 置 `false`；**顾客路径永为 `true`** → 两端都不翻页 | **本单改**：守卫改为 `servicesLoaded`（顾客首屏完成后才续页） |
| 5 | `frontend-mobile/src/pages/StaffOrders.jsx`（`:144`）、`InstrumentLossManage.jsx`（`:98`）、`MyLeases.jsx`（`:194`） | 三页守卫只依赖分页状态（`loadingMore` / `hasMore` / `busyRef`），无第二阻塞点 | **不改**：页面零改动，由 shim 修复后自动生效 |
| 6 | `frontend-mobile/src/utils/scrollLayout.js` 的 `shouldLoadMore` | 已是纯函数（`scrollTop + viewportHeight >= scrollHeight - threshold`；`scrollHeight <= 0` 时返回 `false`），默认阈值 300 仅供首页 | **复用不改**：shim 传入显式 `threshold`（默认 50） |
| 7 | `frontend-mobile/src/pages/Home.jsx` 的 `onScroll` 手写 300px 触底判定 | 首页自己算阈值（`LOAD_MORE_THRESHOLD=300`），两端同源（weapp 走 `shouldLoadMore`） | **不改**：既有实现已两端等价，重构无收益且触及 #1540 敏感层 |
| 8 | `frontend-mobile/scripts/page-smoke/` 既有用例 | 无任何用例断言「滚动到底 → 请求下一页」，也无 `fireEvent.scroll` 触底用例 | **无被翻转断言**；本单新增用例，R4 证明既有用例未回归 |
| 9 | `docs/cases/h5-weapp-differences.md` | §2 已到 **A27**（A25=成员添加/邀请 #3122、A26=注册收货地址 #3313、A27=定高滚动容器 #3377）；无「触底事件跨端实现」条目。§4 现到 **C5**，无横向滚动变体条目（`C6` 空闲） | **本单改**：新增 **A28**（可接受差异）+ **C6**（真分歧 → #3381） |
| 10 | `docs/spec/ui/ui.md` §2.1a 跨端渲染准则 | 无 ScrollView 触底事件的跨端准则（只有 `min-h-0` / 内边距两条） | **本单改**：新增一行准则 |
| 11 | `docs/topics/frontpage.md:398` | 写「**不用** `onScrollToLower`（`taro-shim.js` 把 `ScrollView` 映射为 `div`，H5 下该 prop 失效）」——修后该理由**失效** | **本单改**：更正为「首页保留自有 300px 口径；新增页面一律用 `onScrollToLower`」 |
| 12 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:98-99` | Rev 1 记为「容器缺 `overflowY`」；`origin/develop` @ `2b28c405b` 已有 `overflowY: 'auto'`（#3375 合入） | **不改**：本单只证事件契约；该页事件侧仍走 `onScrollToLower`（`:100`） |
| 13 | `frontend-mobile/src/pages/MyLeases.jsx:193-194` | 容器仍缺 `overflowY`（#3370 族）；同族 S4 **#3376** 正在改该页 | **不改**：R2 用度量注入证事件；`MyLeases.jsx` 不在本单 `### Files`，R6 只断言本单 diff 未触碰它 |

**结论**：本单 = 1 个 shim 组件 + 1 条页面守卫 + 3 个 jsdom 用例文件 + 1 个证据 runner + 3 份文档 + 证据包；**其它 3 个页面的调用点零改动**（单一 owner 的实证）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. H5 组件映射：`frontend-mobile/src/taro-shim.js`（`ScrollView` 原为 `'div'`）+ `frontend-mobile/vite.config.mjs`（alias）+ `Makefile` 的 H5 构建行（`VITE_APP_VERSION=npm run build`，即 Vite/shim 路径）；
  2. weapp 组件来源：`frontend-mobile/config/index.js` 的 `mini.webpackChain`（不 alias `@tarojs/components`）→ 原生 `<scroll-view>`；
  3. 触底数学：`frontend-mobile/src/utils/scrollLayout.js` 的 `shouldLoadMore`（纯函数，`scrollHeight <= 0` 返回 `false`）；
  4. 4 个调用点：`frontend-mobile/src/pages/{MyRepairs,StaffOrders,InstrumentLossManage,MyLeases}.jsx`；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`；`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`；
  6. 平台口径：`docs/cases/h5-weapp-differences.md`（差异唯一权威）、`docs/spec/ui/ui.md` §2.1a、`docs/topics/frontpage.md` 第七节。
- **两端语义推演（供断言，不拍脑袋）**：weapp `bindscrolltolower` 的默认 `lowerThreshold` = 50px，即「距底 ≤ 50px 时回调」。H5 复刻 = `scrollTop + clientHeight >= scrollHeight - threshold`。判别性夹具：
  - 触底：`st=600, vh=600, sh=1200` → `1200 >= 1150` ✅ 回调；
  - 远离底部：`st=0, vh=600, sh=1200` → `600 < 1150` ❌ 不回调；
  - 默认阈值边界：`st=540, vh=600, sh=1200` → `1140 < 1150` ❌ 不回调（距离 60 > 50）；
  - 同一位置 + `lowerThreshold=100`：`1140 >= 1100` ✅ 回调（证明 prop 被尊重，且默认值确实是 50 而不是任意大）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c "export const ScrollView = 'div'" frontend-mobile/src/taro-shim.js` = 1（修前形态）；
  2. `grep -c "onScrollToLower" frontend-mobile/src/taro-shim.js` = 0（无桥接）；
  3. `grep -c "onScrollToLower" frontend-mobile/src/pages/MyRepairs.jsx` = 1 且该行含 `!loading`；
  4. `grep -c "setLoading(false)" frontend-mobile/src/pages/MyRepairs.jsx` = 1（仅员工分支）→ 顾客 `loading` 永真；
  5. `test ! -f frontend-mobile/scripts/page-smoke/scroll-bridge-3372.test.jsx`、`test ! -f scripts/verify-3372.sh`；
  6. `gh issue view 2450 --json state -q .state` = `OPEN` 且含 `type:batch`（Gate Scope 绑定有效）。
  7. `grep -cE '^\| A28 \|' docs/cases/h5-weapp-differences.md` = 0（`A28` 未被占用；当前 `^\| A27 \|` = 1，属 #3377）；
  8. `grep -cE '^\| C6 \|' docs/cases/h5-weapp-differences.md` = 0（§4 现到 `C5`）；
  9. `grep -c 'onScrollToLower' docs/spec/ui/ui.md` = 0（§2.1a 尚无触底事件准则）。
- **损坏输入拒绝规则（负例设计依据）**
  1. `scrollHeight <= 0`（不可测量 / `display:none`）→ **不得**回调（避免误翻页）；
  2. 未触底 → **不得**回调；
  3. 同一 `(scrollTop, scrollHeight, clientHeight)` 重复滚动 → **只能回调一次**（H5 `scroll` 事件 60Hz 级频率 + 页面守卫是异步 state，重复回调会让 `setPage(p => p + 1)` 连跳两页）；
  4. `lowerThreshold` 非数值/负数 → 回落默认 50，不得当成 0（0 会让「远未触底」也命中）；
  5. Taro 专有 props 不得落到 DOM（`scrolly` / `enablebacktotop` 等属性今天会被 React 原样透传并产生警告）。
- **工具盲区（登记，逐条给替代）**
  1. **jsdom 不布局**：`scrollHeight` / `clientHeight` 恒 0 → 用例必须 `Object.defineProperty` 精确注入度量（已验证可用，见下条）；
  2. **jsdom 度量注入可行性（已探针）**：`node` + `frontend-mobile/node_modules/jsdom` 实测 `defineProperty(el,'scrollHeight'/'clientHeight')` + `el.scrollTop = N` 读写正常、`dispatchEvent(new Event('scroll'))` 正常触发监听（探针脚本 `tmp/probe-3372-jsdom.cjs`，不入库）；
  3. **`vi.mock` 与 alias 解析**：修前自证伪需要把 `ScrollView` mock 回字符串 `'div'`；vitest 按**解析后 id**匹配，故 R3 用相对路径 `vi.mock('../../src/taro-shim.js', ...)`（与 alias 解析到同一 id），工厂内 `await importOriginal()` 后覆盖 `ScrollView`；
  4. **真机（weapp 原生 `bindscrolltolower`）无法在本机产生**：本单不写「真机已验证」；weapp 侧中性由 R6 的静态证明（weapp 构建链无 shim alias）+ R4 的 weapp 副本渲染承担；
  5. **`InstrumentLossManage` / `MyLeases` 的 H5 容器当前仍缺 `overflowY`（#3370）**：R2 证明的是**事件契约**（滚动事件 → 续页请求），不依赖真实可滚动；两页的用户可见滚动效果需 #3370 落地后才完整（见 §10 D8、§11）。
- **检查模块选择**：`select-checks.sh --tags "bug,code:js,scope:mobile" --files <本单 Files>` → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`；`WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP dropped=`（`core-doc-check` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough` / `api-path-check` / `fn-contract-check` / `design-doc-coverage` / `core-update-audit`）已在 §10 D7 显式登记，不静默忽略。`frontend-diag` / `diag-feasibility` 的触发条件（Console 报错 / 新增诊断）本单不适用：缺陷由静态机制直接定位，且不新增任何 console 诊断。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | H5 `ScrollView` 的 `onScrollToLower` | 0 触发（字符串 `'div'`，React 无该事件） | **翻转**：按 `onScroll` + 距底 ≤ `lowerThreshold`（默认 50）合成 | 正文验收方向 2 与 4 |
| F2 | weapp `onScrollToLower`（原生 `bindscrolltolower`） | 原生触发 | **保持**：weapp 构建不经过 shim | 正文「weapp 侧行为不变」 |
| F3 | 触底阈值 | weapp 默认 50；H5 无 | **翻转**：H5 默认 50，`lowerThreshold` prop 优先 | 正文验收方向 4 |
| F4 | 页面级去重（`hasMore` / `loadingMore` / `busyRef`） | 三页正确，`MyRepairs` 顾客被 `!loading` 卡死 | **翻转（仅 MyRepairs 守卫）**：`!loading` → `servicesLoaded`；其余守卫不动 | 正文验收方向 3 + §0 第 4 行实证 |
| F5 | `ScrollView` 上 Taro 专有 props（`scrollY` / `scrollX` / `enhanced` / `showScrollbar` / `enableBackToTop` / `scrollWithAnimation` / `lowerThreshold` 等） | 作为未知属性透传到 DOM（`scrolly="true"` 等 + React 警告） | **翻转**：在 shim 内剥离（不改变任何视觉/交互） | 组件化后必须显式处理，避免 → DOM 警告与脏属性 |
| F6 | `ScrollView` 的 `ref`（`Home.jsx` 用 `listScrollRef.current.scrollTop = 0`） | 直接拿到 `div` | **保持**：`forwardRef` 转发到 `div` | 首页价格排序回顶依赖它（`docs/cases/h5-weapp-differences.md` A21） |
| F7 | 首页 300px 手写触底判定（`Home.jsx` `onScroll`） | 两端等价 | **保持**：不重构 | 非本单目标；#1540 敏感层 |
| F8 | 容器 `overflowY`（H5 内容不可达） | 缺（`#3370` 族） | **保持**：不在本单改 | 正文「不属本单」 |

- **被翻转的既有断言：无。** `frontend-mobile/scripts/page-smoke/` 现有用例没有任何一条断言「触底 → 续页请求」，也没有 `fireEvent.scroll` 触底用例（已 `grep` 核对：仅 `home-sort` / `home-default-category-3080` 用 `CustomEvent('scroll')` 驱动**首页自有**的 `onScroll` 判定，该路径不受本单影响）。R4 用「4 个既有用例文件全绿 + 这 4 个文件零改动」证明未回归。

### 3. 变更点（逐文件，含验证方式）

**3.0 修法对比（正文要求「择一并给出对比与选择理由」）**

| 方案 | 做法 | 优点 | 缺点 | 结论 |
|---|---|---|---|---|
| **A（选）** | `taro-shim.js` 里把 `ScrollView` 做成 `forwardRef` 组件：H5 用 `onScroll` + `scrollHeight - scrollTop - clientHeight <= lowerThreshold`（默认 50）合成 `onScrollToLower` | 单一 owner；4 页调用点零改动；未来新页面自动受益；与 weapp 原生语义同名同义（`lowerThreshold`）；可单点单测 | shim 变成组件，需要显式剥离 Taro 专有 props（已列入 B1 清单，并有 R1 断言 + R4 首页回归兜底） | **采用** |
| B | 4 个页面各自绑定 `onScroll` + 阈值 | 不动 shim | 同一判定复制 4 份（正文与 AGENTS 单一 owner 原则冲突）；新页面继续踩坑；4 处阈值漂移无人发现 | 否（D1） |
| C | 改用 Taro 官方 H5 构建（`npm run build:h5`）替换 Vite/shim | 组件语义天然正确 | 架构级变更（构建链、发布流程、既有 32 页回归面），远超本单范围 | 否（§11） |
| D | 每页加一个底部哨兵节点 + `IntersectionObserver` | 不依赖滚动度量 | 需改 4 个页面 + 新增 DOM 节点（weapp 布局无对应物 → 两端结构分叉）；jsdom 不支持真实 IO（测不了）；与 weapp `scrolltolower` 语义不一致 | 否（与 A25 的「语义等价」目标相反） |

**B1 `frontend-mobile/src/taro-shim.js`（核心，H5-only）**
- `export const ScrollView = 'div'` → `export const ScrollView = forwardRef(function ScrollView(props, ref) { ... })`，渲染 `createElement('div', domProps, children)`；
- 语义（全部显式，禁止隐式约定）：
  1. `TARO_ONLY_PROPS`（`scrollX` / `scrollY` / `scrollTop` / `scrollLeft` / `scrollWithAnimation` / `scrollIntoView` / `enhanced` / `showScrollbar` / `enableBackToTop` / `enableFlex` / `pagingEnabled` / `fastDeceleration` / `bounces` / `usingSticky` / `refresherEnabled` / `refresherThreshold` / `refresherDefaultStyle` / `refresherBackground` / `lowerThreshold` / `upperThreshold` / `onScrollToLower` / `onScrollToUpper` / `onDragStart` / `onDragEnd`）必须从 DOM props 中剥离；
  2. `scrollY` 为真时给容器加 `data-scroll-y="1"`（`scrollX` 为真时 `data-scroll-x="1"`）——仅作为**测试/调试**定位标记，不参与样式；
  3. `onScroll`：先调用调用方传入的 `onScroll(event)`（首页依赖），再从 `event.currentTarget ?? event.target` 读 `scrollTop` / `clientHeight` / `scrollHeight`，用 `shouldLoadMore({ scrollTop, viewportHeight: clientHeight, scrollHeight, threshold })` 判定（`threshold = Number(lowerThreshold)` 有限且 `>= 0` ? 它 : 50）；
  4. 命中阈值时，若 `(scrollTop, scrollHeight, clientHeight)` 与上次**命中**三元组相同 → 不重复回调（见 §1 拒绝规则 3）；否则记录并回调 `onScrollToLower(event)`；
  5. 未传 `onScrollToLower` → 不挂任何合成逻辑（`onScroll` 透传行为不变）；
  6. `ref` 经 `forwardRef` 转发到 `div`；
  7. 合并文件顶部现有 `import React from 'react'`，新增 `forwardRef` / `useRef` 具名导入（不新增第二个 `react` import 语句）。
- 验证：R1（`WRAPPER_*`）、R3（修前自证伪）、R6（ESLint）。

**B2 `frontend-mobile/src/pages/MyRepairs.jsx`（1 行，第二根因）**
- 触底守卫 `if (svcHasMore && !svcLoadingMore && !loading)` → `if (svcHasMore && !svcLoadingMore && servicesLoaded)`；
- 理由：`loading` 是**员工**首屏状态（顾客路径永为 `true`，§0 第 4 行）；`servicesLoaded` 是顾客「我的维修服务」首屏请求完成标志（`fetchMyServices` 末尾置 `true`），员工服务 tab 无分页列表 → 恒 `false`，不会误翻页。
- 验证：R2（`MYREPAIRS_PAGE2` / `MYREPAIRS_EARLY`）。

**B3 新增 `frontend-mobile/scripts/page-smoke/scroll-bridge-3372.test.jsx`（R1，组件契约）**
- 直接 `import { ScrollView } from '../../src/taro-shim'`；`render(<ScrollView scrollY lowerThreshold=... onScrollToLower={spy}>…</ScrollView>)`；
- 度量注入：`Object.defineProperty(el, 'scrollHeight', { value: N, configurable: true })` + 同法 `clientHeight` + `el.scrollTop = N`；`fireEvent.scroll(el)`；
- 用例：触底回调 / 远离底部不回调 / 默认阈值边界（距离 60 不回调）/ `lowerThreshold=100` 边界（距离 60 回调）/ 同位置去重（两次事件 1 次回调，内容增长后新位置再回调）/ `ref` 指向 `div` 且 `data-scroll-y` 存在 / Taro 专有 props 不外泄（`scrolly` / `enablebacktotop` / `showscrollbar` 均不存在）/ 调用方 `onScroll` 仍被调用 / `scrollHeight=0` 不回调 / children 渲染。
- 验证：R1。

**B4 新增 `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`（R2，4 页各自正/负例）**
- 夹具：`stubFetch` 记录全部 URL；`/user/repair-services` → `{code:20000,data:{list:[20 条],total:40}}`；`/warehouse/orders` → `total:40`；`/instrument-loss` → `total:40`；`/orders` → `total:30`；其余返回 `{code:20000,data:{list:[]}}`（沿用 `instrument-loss-2615.test.jsx` 的 `jsonResponse` 手法）；
- 每页两态：`waitFor` 首屏完成 → 取 `[data-scroll-y]` 容器 → 注入度量（触底 `st=600,vh=600,sh=1200`）→ `fireEvent.scroll` → 断言出现 `page=2` 请求（正例）；另一次全新渲染把度量设为未触底（`st=0,vh=600,sh=1200`）→ 断言**无** `page=2` 请求（负例）；
- 身份：`MyRepairs` 用 `customerToken()`（顾客路径，正是 B2 修的那条）；`StaffOrders` / `InstrumentLossManage` 用默认员工 token；`MyLeases` 用 `customerToken()`；
- 验证：R2。

**B5 新增 `frontend-mobile/scripts/page-smoke/scroll-prefix-3372.test.jsx`（R3，修前自证伪）**
- 文件级 `vi.mock('../../src/taro-shim.js', async (importOriginal) => ({ ...(await importOriginal()), ScrollView: 'div' }))`；
- 用例 1：同一 `MyRepairs` 顾客夹具 + 同一触底事件 → 断言**无** `page=2` 请求（证明 R2 的绿是修复带来的，不是夹具恒定判绿）；
- 用例 2（机制层）：`render(createElement('div', { onScrollToLower: spy }))` → `dispatchEvent(new Event('scroll'))` → `spy` 未被调用，且元素 `onscroll === null`（证明「字符串 `div` + 该 prop」就是今天 H5 的失效机制）；
- 验证：R3。

**B6 新增 `scripts/verify-3372.sh`（`r1`–`r6`；`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3372`；末行 `verify_lib_finish 3372`；重命令经 `scripts/heavy-run.sh`；照 `scripts/verify-3073.sh` 结构，含 `node22_env` / `ensure_frontend_deps` / `log_token`；同时设 `VERIFY_TOKEN_FILE` 并优先读该文件，规避 vitest stdout 交错）**
- `r1` 跑 `scroll-bridge-3372.test.jsx`；`r2` 跑 `scroll-pagination-3372.test.jsx`；`r3` 跑 `scroll-prefix-3372.test.jsx`；`r4` 一次跑 4 个既有用例（`smoke.test.jsx` / `instrument-loss-2615.test.jsx` / `home-sort.test.jsx` / `home-default-category-3080.test.jsx`）并断言这 4 个文件未被本单改动；`r5` 文档口径静态断言（只截取对应小节）；`r6` ESLint（`taro-shim.js` / `MyRepairs.jsx` / 3 个新用例）+ `WEAPP_SHIM_ALIAS`（`frontend-mobile/config/index.js` 无 `@tarojs/components` alias）+ `CALLSITE_PAGES_UNCHANGED`（`git diff --name-only` 断言 StaffOrders / InstrumentLossManage / MyLeases 未改）+ `NATIVE_COPY_TOUCHED`（`pages-weapp/MyLeases.jsx` 未改）+ `MYREPAIRS_DIFF_1_1`（`git diff --numstat` 对 `MyRepairs.jsx` 恰为 `1 1`，证明只改了守卫一行）。
- 验证：R1–R6 各自产物。

**B7 文档（R5）**
- `docs/cases/h5-weapp-differences.md`：§2 新增 **A28**（H5 合成 vs weapp 原生 `scrolltolower`，判定「可接受差异 + 语义等价」：阈值同为 `lowerThreshold` 默认 50、未触底不回调、不可测量不回调、H5 额外同位置去重；行内须带 `#3372` 便于按 Issue 锚定断言，**不**要求 token 依赖 `A28` 这个字母）；§4 新增 **C6**（`scrollX` 横向变体 → **#3381**，行内带 `#3381`）。
- `docs/spec/ui/ui.md` §2.1a：新增一行准则「ScrollView 触底加载必须用 `onScrollToLower`；H5 由 `taro-shim` 合成（默认 50px，可 `lowerThreshold` 覆盖），weapp 原生；禁止每页手写阈值（`Home.jsx` 的 300px 为历史实现，保持不改）」。
- `docs/topics/frontpage.md:398`：把「**不用** `onScrollToLower`（该 prop 在 H5 失效）」更正为「首页保留自有 300px 口径；**新增页面**一律用 `onScrollToLower`（2026-12 起 H5 由 `taro-shim` 合成，见 `docs/spec/ui/ui.md` §2.1a）」。
- 验证：R5。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `ScrollView` 组件契约（触底回调 / 非触底负例 / 默认 50 与 prop 覆盖 / 同位置去重 / ref 转发 / 专有 props 剥离 / 不可测量负例；jsdom 真实 `render(` + `fireEvent.scroll`） | `frontend-mobile/src/taro-shim.js`、`frontend-mobile/scripts/page-smoke/scroll-bridge-3372.test.jsx`（复用既有 `shouldLoadMore` 纯函数，不新增数学） | `bash scripts/verify-3372.sh r1` | 度量注入 `st=600/540/0`、`vh=600`、`sh=1200/0`；`lowerThreshold` 缺省与 100 两态 | H5（Vite/shim，jsdom） | `WRAPPER_BOTTOM_FIRE=1`、`WRAPPER_FAR_NO_FIRE=1`、`WRAPPER_THRESHOLD_DEFAULT=1`、`WRAPPER_THRESHOLD_PROP=1`、`WRAPPER_DEDUPE=1`、`WRAPPER_REF_DOM=1`、`WRAPPER_PROPS_STRIPPED=1`、`WRAPPER_USER_ONSCROLL=1`、`WRAPPER_UNMEASURABLE=1`、`VITEST_EXIT_WRAPPER=0` | R1（`docs/evidence/3372/R1-wrapper.txt`） |
| R2 四页触底续页（每页正例 + 每页未触底负例，jsdom 真实 `render(` + `fireEvent.scroll`） | `frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`，以及零改动的 StaffOrders / InstrumentLossManage / MyLeases | `bash scripts/verify-3372.sh r2`（四页入口分别为 /my-repairs、/staff/orders、/instrument-loss、/my-leases） | 首屏 `total` 40/40/40/30；触底与未触底两态；`MyRepairs` 走顾客路径（B2 修复的那条） | H5（Vite/shim，jsdom） | `MYREPAIRS_PAGE2=1`、`MYREPAIRS_EARLY=0`、`STAFFORDERS_PAGE2=1`、`STAFFORDERS_EARLY=0`、`LOSS_PAGE2=1`、`LOSS_EARLY=0`、`LEASES_PAGE2=1`、`LEASES_EARLY=0`、`PAGES_TOTAL=4`、`VITEST_EXIT_PAGES=0` | R2（`docs/evidence/3372/R2-pages.txt`） |
| R3 修前形态自证伪（把 `ScrollView` mock 回字符串 `div` → 同夹具必须判红） | `frontend-mobile/scripts/page-smoke/scroll-prefix-3372.test.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx` | `bash scripts/verify-3372.sh r3` | 与 R2 相同的顾客夹具与触底事件；另一条为裸 `div` + `onScrollToLower` 机制用例 | H5（修前 shim 形态，jsdom） | `PREFIX_PAGE2=0`、`PREFIX_DIV_PROP_INERT=1`、`PREFIX_SCROLL_EVENTS=2`、`VITEST_EXIT_PREFIX=0` | R3（`docs/evidence/3372/R3-prefix.txt`） |
| R4 既有页面回归（首页自有 `onScroll` 触底判定、丢失记录三页、全站关键路由渲染）且 4 个用例文件零改动 | `scripts/verify-3372.sh`（r4 模式），被回归的 4 个文件不改 | `bash scripts/verify-3372.sh r4`（用例：smoke.test.jsx、instrument-loss-2615.test.jsx、home-sort.test.jsx、home-default-category-3080.test.jsx） | 修后 HEAD；同一 vitest 配置 | H5（jsdom 渲染）+ weapp 源副本渲染 | `REGRESSION_FILES=4`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1` | R4（`docs/evidence/3372/R4-regression.txt`） |
| R5 规格口径：A28 可接受差异 + C6 真分歧（→ #3381）+ ui.md 准则 + frontpage 旧口径已更正 | `docs/cases/h5-weapp-differences.md`、`docs/spec/ui/ui.md`、`docs/topics/frontpage.md` | `bash scripts/verify-3372.sh r5` | 修后文档（内容锚定 §2 表尾 / §4 表尾 / §2.1a 表尾 / frontpage 第七节） | 文档 | `DOCS_EXIT=0`、`DIFF_TABLE_3372=1`、`DIFF_DIVERGENCE_3381=1`、`UI_SPEC_SCROLL_LOWER=1`、`FRONTPAGE_STALE_GUIDANCE=0` | R5（`docs/evidence/3372/R5-docs.txt`） |
| R6 变更文件 ESLint 无 `no-undef` + weapp 构建链不经过 shim + 等价调用页/weapp 副本零改动 + MyRepairs 仅改守卫一行 | `frontend-mobile/src/taro-shim.js`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/scripts/page-smoke/scroll-bridge-3372.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`、`frontend-mobile/scripts/page-smoke/scroll-prefix-3372.test.jsx` | `bash scripts/verify-3372.sh r6`（另读 config/index.js 的 weapp alias 与 fix 变更集） | 修后 HEAD；`frontend-mobile` cwd | H5 + weapp 共用源码 | `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`、`WEAPP_SHIM_ALIAS=0`、`CALLSITE_PAGES_UNCHANGED=3`、`NATIVE_COPY_TOUCHED=0`、`MYREPAIRS_DIFF_1_1=1` | R6（`docs/evidence/3372/R6-static.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3372.sh r1 > docs/evidence/3372/R1-wrapper.txt` | `docs/evidence/3372/R1-wrapper.txt` | exit 0；首行 provenance；含 `WRAPPER_BOTTOM_FIRE=1`、`WRAPPER_FAR_NO_FIRE=1`、`WRAPPER_THRESHOLD_DEFAULT=1`、`WRAPPER_THRESHOLD_PROP=1`、`WRAPPER_DEDUPE=1`、`WRAPPER_REF_DOM=1`、`WRAPPER_PROPS_STRIPPED=1`、`WRAPPER_USER_ONSCROLL=1`、`WRAPPER_UNMEASURABLE=1`、`VITEST_EXIT_WRAPPER=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 回到「`ScrollView = 'div'`」→ `WRAPPER_BOTTOM_FIRE` 变 0；阈值写成 0 或任意大数 → `WRAPPER_THRESHOLD_DEFAULT` 或 `WRAPPER_THRESHOLD_PROP` 变 0；去掉同位置去重 → `WRAPPER_DEDUPE` 变 0；不转发 ref → `WRAPPER_REF_DOM` 变 0；把 `scrollY` 透传到 DOM → `WRAPPER_PROPS_STRIPPED` 变 0；`scrollHeight=0` 仍回调 → `WRAPPER_UNMEASURABLE` 变 0；vitest 失败 → `VITEST_EXIT_WRAPPER` 非 0 | dev |
| R2 | `bash scripts/verify-3372.sh r2 > docs/evidence/3372/R2-pages.txt` | `docs/evidence/3372/R2-pages.txt` | exit 0；首行 provenance；含 `MYREPAIRS_PAGE2=1`、`MYREPAIRS_EARLY=0`、`STAFFORDERS_PAGE2=1`、`STAFFORDERS_EARLY=0`、`LOSS_PAGE2=1`、`LOSS_EARLY=0`、`LEASES_PAGE2=1`、`LEASES_EARLY=0`、`PAGES_TOTAL=4`、`VITEST_EXIT_PAGES=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 任一页未触底就请求 → 对应 `*_EARLY` 变 1；把 `MyRepairs` 守卫回退成 `!loading`（顾客路径）→ `MYREPAIRS_PAGE2` 变 0；删掉某页的 `onScrollToLower` → 该页 `*_PAGE2` 变 0；四条页面用例合并成「一页代表」→ `PAGES_TOTAL` 小于 4 | dev |
| R3 | `bash scripts/verify-3372.sh r3 > docs/evidence/3372/R3-prefix.txt` | `docs/evidence/3372/R3-prefix.txt` | exit 0；首行 provenance；含 `PREFIX_PAGE2=0`、`PREFIX_DIV_PROP_INERT=1`、`PREFIX_SCROLL_EVENTS=2`、`VITEST_EXIT_PREFIX=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | mock 未生效（仍走修后组件）→ `PREFIX_PAGE2` 变 1（自证伪失效）；把机制用例写成「只断言 prop 存在」→ `PREFIX_DIV_PROP_INERT` 变 0；滚动事件未真正派发 → `PREFIX_SCROLL_EVENTS` 小于 2 | dev |
| R4 | `bash scripts/verify-3372.sh r4 > docs/evidence/3372/R4-regression.txt` | `docs/evidence/3372/R4-regression.txt` | exit 0；首行 provenance；含 `REGRESSION_FILES=4`、`REGRESSION_EXIT=0`、`REGRESSION_UNCHANGED=1`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 任一既有用例失败 → `REGRESSION_EXIT` 非 0；为适配本单改动这 4 个文件之一 → `REGRESSION_UNCHANGED` 变 0（验收规则不得随实现一起改）；删掉某个文件 → `REGRESSION_FILES` 小于 4 | dev |
| R5 | `bash scripts/verify-3372.sh r5 > docs/evidence/3372/R5-docs.txt` | `docs/evidence/3372/R5-docs.txt` | exit 0；首行 provenance；含 `DOCS_EXIT=0`、`DIFF_TABLE_3372=1`、`DIFF_DIVERGENCE_3381=1`、`UI_SPEC_SCROLL_LOWER=1`、`FRONTPAGE_STALE_GUIDANCE=0`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | 只改一份文档 → 对应 token 变 0；C6 未链 #3381 → `DIFF_DIVERGENCE_3381` 变 0；frontpage 仍写「不用 `onScrollToLower`（H5 失效）」→ `FRONTPAGE_STALE_GUIDANCE` 变 1 | dev |
| R6 | `bash scripts/verify-3372.sh r6 > docs/evidence/3372/R6-static.txt` | `docs/evidence/3372/R6-static.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`LINT_NO_UNDEF=0`、`WEAPP_SHIM_ALIAS=0`、`CALLSITE_PAGES_UNCHANGED=3`、`NATIVE_COPY_TOUCHED=0`、`MYREPAIRS_DIFF_1_1=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 漏 import `forwardRef` / `shouldLoadMore` → `LINT_NO_UNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；把 shim 也 alias 进 weapp 构建 → `WEAPP_SHIM_ALIAS` 变 1；顺手改了 `StaffOrders` / `InstrumentLossManage` / `MyLeases` 之一 → `CALLSITE_PAGES_UNCHANGED` 小于 3；改了 weapp 专属副本 `pages-weapp/MyLeases.jsx` → `NATIVE_COPY_TOUCHED` 变 1；`MyRepairs` 改动超出守卫一行 → `MYREPAIRS_DIFF_1_1` 变 0 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `render(<ScrollView scrollY onScrollToLower={spy}>child</ScrollView>)`；度量三元组 `(st, vh, sh)` 逐用例注入：`(600,600,1200)` 触底 / `(0,600,1200)` 远离 / `(540,600,1200)` 阈值边界 / `(540,600,1200)+lowerThreshold=100` / 去重后 `(1800,600,2400)` / `(0,600,0)` 不可测量 | `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/scroll-bridge-3372.test.jsx`（包装于 `scripts/verify-3372.sh r1`） | `docs/evidence/3372/R1-wrapper.txt` | 触底恰 1 次回调；远离 0 次；默认阈值下距离 60 不回调、`lowerThreshold=100` 下同位置回调；同位置两次事件仅 1 次、内容增长后新位置再 1 次；`ref.current.tagName === 'DIV'` 且含 `data-scroll-y`；容器无 `scrolly` / `enablebacktotop` / `showscrollbar` 属性；调用方 `onScroll` 被调用 1 次且参数是同一事件；`sh=0` 时 0 次回调；children 文本出现 | 触底不回调（修前形态）；任意距离都回调（阈值写成 0）；同一位置重复回调（无去重）；`scrollY` 透传成 DOM 属性 |
| R2 | 顾客 token（`customerToken()`）用于 `MyRepairs` / `MyLeases`，员工默认 token 用于 `StaffOrders` / `InstrumentLossManage`；首屏响应 `total` 分别 40 / 30 / 40 / 40，每页 20（`MyLeases` 10）条同形记录；触底态 `(600,600,1200)`，未触底态 `(0,600,1200)` | 同上 vitest，文件 `scroll-pagination-3372.test.jsx`（包装于 `scripts/verify-3372.sh r2`） | `docs/evidence/3372/R2-pages.txt` | 每页触底后 fetch 记录中出现该页 `page=2` 请求（4 页各 1 条）；每页未触底时无 `page=2` 请求（4 页各 0 条）；`PAGES_TOTAL=4` | 未触底也请求（负例变红）；`MyRepairs` 守卫仍为 `!loading`（顾客 → 0 请求）；某页删掉 `onScrollToLower`（该页 0 请求） |
| R3 | 与 R2 完全相同的 `MyRepairs` 顾客夹具与触底事件；另加 `createElement('div', { onScrollToLower: spy })` 机制用例 | 同上 vitest，文件 `scroll-prefix-3372.test.jsx`（包装于 `scripts/verify-3372.sh r3`） | `docs/evidence/3372/R3-prefix.txt` | 修前形态（`ScrollView='div'`）下 `MyRepairs` 触底后 0 个 `page=2` 请求；裸 `div` 上 `onScrollToLower` 派发滚动后 `spy` 0 次且元素 `onscroll === null`；两条用例各派发 1 次滚动事件（共 2） | mock 未生效 → `PREFIX_PAGE2` 变 1；不派发滚动事件就断言（恒绿）→ `PREFIX_SCROLL_EVENTS` 不为 2 |
| R4 | fix commit 的 4 个既有用例（`smoke.test.jsx` / `instrument-loss-2615.test.jsx` / `home-sort.test.jsx` / `home-default-category-3080.test.jsx`），未改动 | `bash scripts/verify-3372.sh r4`（一次 vitest 跑 4 个文件） | `docs/evidence/3372/R4-regression.txt` | 4 个文件均 exit 0；`git diff --name-only` 的变更集不含这 4 个文件 | 任一用例失败 → `REGRESSION_EXIT` 非 0；改动既有用例以适配本单 → `REGRESSION_UNCHANGED` 变 0 |
| R5 | 修后 `docs/cases/h5-weapp-differences.md`（§2 A28、§4 C6）、`docs/spec/ui/ui.md`（§2.1a 新行）、`docs/topics/frontpage.md`（第七节触底段） | `bash scripts/verify-3372.sh r5` | `docs/evidence/3372/R5-docs.txt` | §2 中存在一行同时含 `#3372`、`onScrollToLower`、`lowerThreshold`、`50`、判定「语义等价」（该行当前编号为 `A28`，但断言按 Issue 号锚定，兄弟单并行占号不影响判定）；§4 中存在一行含 `scrollX` 与 `#3381`；ui.md §2.1a 含 `onScrollToLower` 与 `taro-shim`；frontpage 第七节不再出现「H5 下该 prop 失效」的旧理由（`FRONTPAGE_STALE_GUIDANCE=0`） | 只改 ui.md → `DIFF_TABLE_3372` 变 0；C6 不链 Issue（无 `#3381`）→ `DIFF_DIVERGENCE_3381` 变 0；frontpage 保持旧理由 → `FRONTPAGE_STALE_GUIDANCE` 变 1 |
| R6 | fix commit 的 5 个源/用例文件 + `frontend-mobile/config/index.js` | `bash scripts/verify-3372.sh r6` | `docs/evidence/3372/R6-static.txt` | ESLint 对 5 个文件 exit 0 且 `no-undef` 计数 0；`config/index.js` 中 `@tarojs/components` 命中 0；`git diff --name-only` 中 StaffOrders / InstrumentLossManage / MyLeases 命中 0、`pages-weapp/MyLeases.jsx` 命中 0；`git diff --numstat` 对 `MyRepairs.jsx` 恰为 `1 1` | 漏 import → `LINT_NO_UNDEF` 大于 0；把 shim alias 进 weapp → `WEAPP_SHIM_ALIAS` 变 1；顺手改等价调用页 → `CALLSITE_PAGES_UNCHANGED` 小于 3；`MyRepairs` 改动超出守卫一行 → `MYREPAIRS_DIFF_1_1` 变 0 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3372`）；`dirty=true` 视为证据无效（必须在 fix commit 之后的干净树重跑）。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3372` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **产物生成顺序**：先 `r5 → r6 → r4 → r1 → r3 → r2`，再按任意顺序重跑一遍即全绿；中间态 `RESULT: FAIL` 属预期（兄弟产物尚未落盘），不得据此判红或跳过。
- **归属**：组件契约只由 R1 承担；四页用户路径只由 R2；红绿可证只由 R3；回归只由 R4；规格口径只由 R5；lint + weapp 中性只由 R6。禁止用「构建通过」「源码里 grep 到 `onScrollToLower`」替代 R1/R2。
- **用户面语义**：R2 断言对象是**实际发出的下一页请求**（URL 里的 `page=2`），不是源码变量名；R1 断言对象是**回调次数**，不是「prop 存在」。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3372/R1-wrapper.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3372/R2-pages.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3372/R3-prefix.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3372/R4-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3372/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3372/R6-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3372/pre-ready-3372.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3372/evidence.json`：`schema_version=1`、`issue=3372`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与本合同**逐字一致**，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `diag-feasibility`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom 真实 `render(` + `fireEvent.scroll`：组件触底契约、阈值、去重、ref、props 剥离 |
| R2 | render | jsdom 真实 `render(` + `fireEvent.scroll`：四页各一条正例与负例 |
| R3 | render | 修前形态自证伪（mock 回字符串 `div`）+ 裸 div 机制用例 |
| R4 | render | 既有 4 个 jsdom 渲染用例回归 |
| R5 | static | 文档口径静态断言（非 UI 行；由 §10 D7 的 Owner 豁免承接） |
| R6 | static | ESLint + weapp 构建链/变更集静态断言（非 UI 行；同上） |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一 owner = `frontend-mobile/src/taro-shim.js` 的 `ScrollView` 组件**；4 个调用页的 `onScrollToLower` **调用点零改动**（唯一页面改动是 `MyRepairs` 守卫语义，D5），禁止在各页手写 `onScroll` + 阈值（正文选项 B 被否：4 份重复判定，违反单一 owner） | Architect（正文验收方向 2 的第一选项；R6 的 `CALLSITE_PAGES_UNCHANGED=3` 与 `MYREPAIRS_DIFF_1_1=1` 是硬约束） |
| D2 | **阈值语义 = weapp 原生**：默认 `lowerThreshold=50`，prop 优先；判定式复用 `utils/scrollLayout.js` 的 `shouldLoadMore`（不另写一份数学） | Architect（正文验收方向 4；A25 登记） |
| D3 | **同位置去重**：同一 `(scrollTop, scrollHeight, clientHeight)` 命中只回调一次；位置/高度变化后重新武装。理由：H5 `scroll` 事件 ~60Hz，而四页守卫是 React state（异步）→ 不去重会 `setPage(p => p + 1)` 连跳两页。该去重**不改变用户可见结果**（weapp 上被页面守卫挡掉的重复回调同样无副作用） | Architect（H5 事件频率差异；R1 `WRAPPER_DEDUPE`） |
| D4 | **Taro 专有 props 显式剥离**（含 `scrollX` / `scrollY` 等），`scrollY`/`scrollX` 仅映射为 `data-scroll-y` / `data-scroll-x` 定位标记 | Architect（复用 `div` 时未知属性会透传并告警；标记供测试定位） |
| D5 | **`MyRepairs` 守卫改为 `servicesLoaded`**：这是同一用户可见症状的**第二根因**（顾客 `loading` 永真，weapp 亦不翻页）。不改则本单的 MyRepairs 验收行无法在真实顾客路径成立 | Architect（§0 第 4 行实证；R2 `MYREPAIRS_PAGE2`） |
| D6 | **`scrollX` 横向变体不在本单**：属容器 overflow 族（#3370），且 #3370 命中表未覆盖；已立 **#3381** 并在 `docs/cases/h5-weapp-differences.md` §4 登记 C6 | Architect（正文「不属本单」+ 延迟项必须落 Issue） |
| D7 | **UI static exemption（Owner 复核）**：R5 / R6 断言的是文档与静态检查（`evidence_type: static`），不适用 `render(` 形状要求；R1–R4 是行为级 `render(` 证据。selector 告警 `WARN:CHECK_UNKNOWN_TAG scope:mobile` 与 `WARN:CHECK_CAP dropped=...`（`core-doc-check` / `core-update-audit` / `frontend-ui-interaction-check` / `i18n-scan` / `presentation-contract` / `render-smoke-check` / `rich-content-check` / `ux-walkthrough` / `api-path-check` / `fn-contract-check` / `design-doc-coverage`）本单不适用：无新增控件/交互、无多 section/locale/export、无富文本、无 API 变更；已显式登记，不静默忽略 | plan-lint `E_UI_EVIDENCE` 口径 + Architect |
| D8 | **`#3370` 不是本单前置**：本单证明的是「滚动事件 → 续页请求」契约（jsdom 注入度量，不依赖真实可滚动）；`InstrumentLossManage` / `MyLeases` 的 H5 用户可见滚动效果需 #3370 落地后才完整，本单不写「已可滚动」 | Architect（正文「不属本单」；避免把相邻缺陷算成本单达成） |
| D9 | **口径权威**：`historical_baseline` = 修前（`ScrollView='div'`、`onScrollToLower` 0 触发、`MyRepairs` 顾客守卫 `!loading` 永假）；`target_semantics` = 修后（合成触底 + 50px 默认 + 同位置去重 + 守卫 `servicesLoaded`）。只允许 target 口径进入 R1/R2 正向断言，历史基线只用于 R3 自证伪 | 本计划锁定（避免两套口径混用） |
| D10 | **不改既有 4 个用例**：任何为适配实现而修改既有用例的行为判红（`REGRESSION_UNCHANGED` 失配） | 验收规则独立性（review Step 6.5） |
| D11 | **`AGENTS.md` 不改**：其对 `taro-shim.js` 的一行摘要（「Vite 模式：@tarojs/components → HTML 元素映射」）在摘要粒度仍成立（`ScrollView` 渲染的仍是 `div`）；细则写在 `docs/spec/ui/ui.md` §2.1a，避免核心文档无谓扩散 | Architect（文档层级：细则进 spec，不进总纲） |
| D12 | **记录非本机状态**：本计划不写入任何单机路径/私有脚本；基线 commit、行号锚点与判据命令均可由 `git show` / `grep` 复现 | AGENTS.md「禁止把本机状态写进 Issue/计划」 |

| D13 | **文档条目编号是共享表的行号，不进 token**：本单 §2 条目为 `A28`、§4 条目为 `C6`（写入时按当时 `HEAD` 的下一个空闲号；Rev 2 复核 `origin/develop` @ `2b28c405b` 为 `A27`/`C5`）。R5 的机器 token 以 **Issue 号**锚定（`DIFF_TABLE_3372` / `DIFF_DIVERGENCE_3381`），断言「行内同时含 `#3372` / `#3381` + 语义」，**不得**改回字母序 token（`DIFF_TABLE_A28`）——同族兄弟单并行登记会占号，导致实现正确而 token 失配 | plan_gap（/work comment）+ `scripts/verify-3377.sh` 的 `DOC_H5WEAPP_3377` 既有口径；责任：Architect |
| D14 | **兄弟单并发不改变本单验收口径**：`MyLeases.jsx` 正被 #3376 修改、`InstrumentLossManage.jsx` 已由 #3375 补上 `overflowY`。本单只对**自己的 diff** 负责（R6 `CALLSITE_PAGES_UNCHANGED=3` 与 `MYREPAIRS_DIFF_1_1=1`），R2 用度量注入证明事件契约；实现落地时若与 #3376 冲突，只保留对方的 `overflow` 改动、不得改动其 `onScrollToLower` 语义 | Architect（`### 11. Out of Scope` + D8） |

### 11. Out of Scope

- **容器 `overflowY` 契约缺失**（固定高度根层 + ScrollView 无 overflow → H5 内容不可达）→ #3370 及其子单；本单不写「已可滚动」。
- **`scrollX` 横向滚动**（`MyLeases.jsx:177` 子筛选条）→ **#3381**（`docs/cases/h5-weapp-differences.md` §4 C6）。
- **`onScrollToUpper` / `onScrollToRight` / 下拉刷新（`refresherEnabled`）合成**：全仓 H5 页面 0 使用（已 `grep`），本单不实现（shim 仅剥离，不合成）。
- **首页 300px 手写触底判定重构**（`Home.jsx`）：两端已等价，重构触及 #1540 敏感层，无收益。
- **改用 Taro H5 构建（`npm run build:h5`）替换 Vite/shim**：架构级变更，另立议题。
- **真机（weapp 原生 `bindscrolltolower`）回执**不作为矩阵行：本单机器无法产生真机证据；weapp 侧中性由 R6（构建链无 shim alias）+ R4（weapp 副本渲染）承担。若 Owner 需要真机复核，由 `/review` 阶段按 `scripts/ops-followup.sh --origin 3372` 生成人力验收清单项，不写成本单已完成。
- 不跑全量 `npm run smoke` / `go test ./...`（批次门禁由 Gate-Board #2450 承担，见 Gate Scope）；本单不跑 `npm run build:weapp`（weapp 源零改动，且 `config/index.js` 静态证明不经过 shim）。
- 不改后端 / API / DB / migration / i18n 文案 / 控件。
- **依赖关系判读**：`#3370`（容器 overflow）是相邻缺陷而非本单前置——本单证明的是「滚动事件 → 续页请求」契约，用 jsdom 注入度量，不依赖真实可滚动；`#3381` 是本单拆出的 follow-up（横向 `scrollX`），不反向阻塞本单。

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| H5 列表滚到底不追加下一页 | 触底滚动（H5，4 个页面） | `taro-shim.js` 把 `ScrollView` 映射为字符串 `'div'`，React 对 `onScrollToLower` 无监听 | 无用例断言「触底 → 下一页请求」；既有用例只断言首屏渲染 | 任何 H5 页面上的 Taro 专有事件 prop（`onScrollToLower` / `onScrollToUpper` / 下拉刷新） | H5 shim 组件 | R2（修后 1 请求）/ R3（修前 0 请求） | 单一 owner 的 shim 合成 + R1 组件契约 + A25 登记 |
| weapp 顾客「我的维修服务」也只显示第一页 | 顾客滚动到底（两端） | `MyRepairs` 守卫用 `!loading`，而 `loading` 只由员工分支 `fetchRepairs()` 置 `false` | 无顾客路径分页用例 | 所有「员工/顾客共用同一 loading 标志」的页面（守卫语义错位） | 页面守卫（`servicesLoaded`） | R2 `MYREPAIRS_PAGE2`（修后 1）/ 回退守卫（0） | 守卫只依赖自己列表的加载状态；R2 用顾客 token |
| H5 触底后连跳两页（page 2 被跳过） | 高频 `scroll` 事件 + 页面 state 守卫（异步） | 无事件层去重 | 无「同一位置多次事件」用例 | 任何依赖 state 守卫的分页页 | H5 shim（三元组去重） | R1 `WRAPPER_DEDUPE` | 去重放在事件层，页面守卫保持原语义 |
| 触底阈值与 weapp 不一致（提前/滞后加载） | 自定义 `lowerThreshold` 或默认值 | H5 无阈值概念 | 无边界值用例 | 任何合成事件的阈值语义 | H5 shim（默认 50 + prop） | R1 `WRAPPER_THRESHOLD_DEFAULT` / `WRAPPER_THRESHOLD_PROP` | 复用 `shouldLoadMore` 单一数学 + A25 写明 |
| 容器不可测量（隐藏/未布局）时误翻页 | `display:none` / 折叠面板内列表 | 无 `scrollHeight <= 0` 守卫 | 无用例 | 所有注入度量的滚动判定 | H5 shim（`shouldLoadMore` 内置守卫） | R1 `WRAPPER_UNMEASURABLE` | 拒绝规则写入 §1 + R1 |
| Taro 专有 props 泄漏到 DOM（React 警告、脏属性） | 任何 `<ScrollView scrollY ...>` | 字符串映射无法剥离 | 无用例断言属性集合 | 所有 Taro 专有 prop（`enhanced` / `showScrollbar` / `enableBackToTop`） | H5 shim（显式剥离） | R1 `WRAPPER_PROPS_STRIPPED` | 剥离清单集中一处，新增 prop 同步该清单 |
| 首页回顶失效（ref 拿不到 DOM） | 价格排序后回顶 | 组件化后未转发 ref | 既有 `home-sort` 只驱动 `onScroll`，未断言回顶 | 所有依赖 `ScrollView` ref 的页面 | H5 shim（`forwardRef`） | R1 `WRAPPER_REF_DOM` + R4 回归 | 组件化必须转发 ref，并在 R1 断言 |
| 把「相邻样式缺陷」（内容不可滚动）误算成本单达成 | 两页（loss / leases）H5 实际仍不可滚 | `#3370` 未落地 | 无「事件契约 vs 样式契约」分层用例 | 所有 `flex:1, minHeight:0` 无 overflow 的容器 | 分层：本单只认事件 | R2 注入度量（不依赖真实可滚动）+ D8 | Out of Scope 显式声明 + 证据口径写进 §7 |
| 横向 `scrollX` 被静默当成「同一个 bug」 | 只修事件侧 | 横向缺的是 `overflowX`（#3370 族） | 无横向用例 | 所有 `scrollX` 容器 | 另立 #3381 | R5 `DIFF_DIVERGENCE_3381` | 差异登记 + 真分歧必须落 Issue |

### Files（变更文件清单）

- `frontend-mobile/src/taro-shim.js`（`ScrollView`: 字符串 → `forwardRef` 组件，合成 `onScrollToLower` + 剥离 Taro 专有 props）
- `frontend-mobile/src/pages/MyRepairs.jsx`（触底守卫 `!loading` → `servicesLoaded`）
- `frontend-mobile/scripts/page-smoke/scroll-bridge-3372.test.jsx`（新增：R1 组件契约）
- `frontend-mobile/scripts/page-smoke/scroll-pagination-3372.test.jsx`（新增：R2 四页正/负例）
- `frontend-mobile/scripts/page-smoke/scroll-prefix-3372.test.jsx`（新增：R3 修前自证伪）
- `scripts/verify-3372.sh`（新增：`r1`–`r6` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/cases/h5-weapp-differences.md`（§2 新增 A28，含 `#3372`；§4 新增 C6 → #3381）
- `docs/spec/ui/ui.md`（§2.1a 新增 ScrollView 触底事件跨端准则）
- `docs/topics/frontpage.md`（第七节触底段旧理由更正）
- `docs/evidence/3372/plan.md`（本计划存档）
- `docs/evidence/3372/R1-wrapper.txt`
- `docs/evidence/3372/R2-pages.txt`
- `docs/evidence/3372/R3-prefix.txt`
- `docs/evidence/3372/R4-regression.txt`
- `docs/evidence/3372/R5-docs.txt`
- `docs/evidence/3372/R6-static.txt`
- `docs/evidence/3372/evidence.json`
- `docs/evidence/3372/changed-files.txt`
- `docs/evidence/3372/work-summary.md`
- `docs/evidence/3372/pre-ready-3372.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3372.sh r1`（组件契约）/ `r2`（四页触底）/ `r3`（修前自证伪）/ `r4`（既有回归）/ `r5`（文档口径）/ `r6`（ESLint + weapp 中性）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3372 --summary-file docs/evidence/3372/work-summary.md --changed-files docs/evidence/3372/changed-files.txt --evidence-file docs/evidence/3372/evidence.json --report docs/evidence/3372/pre-ready-3372.json`
- 全量：`go build ./...` 编译冒烟本地执行（本单无 Go 改动）；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担；`npm run build:weapp` 不在本单执行（weapp 源零改动，由 R6 静态证明构建链不经过 shim）。
- 前端 lint：`cd frontend-mobile && npx eslint <5 个源/用例文件>`（包在 `r6` 内）。

### Workload

- Size: L
- Basis: 9 个交付文件（2 个产品源文件：1 个 shim 组件 + 1 行页面守卫；3 个新增 jsdom 用例；1 个证据 runner；3 份文档）+ 6 条证据行（R1–R6，含 4 次 vitest 定向运行与 1 次既有用例回归）；无后端、无 migration、无 API 契约、无 DB、无跨仓依赖。产品实现面虽小，但验收面覆盖「组件契约 + 四页用户路径 + 红绿自证 + 既有回归 + 规格口径 + 静态隔离」，按 rubric（>5 文件 / >4 证据行）计 L；不拆分：拆开会让「shim 组件」与「四页证据」分属两单，证据与实现脱钩。
- Confidence: high（缺陷由 `taro-shim.js` 字符串映射静态定位；jsdom 度量注入已探针验证；verify runner / 修前自证伪 / 既有用例回归三条路径均有同仓先例 #3073 / #3081 / #3108）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/cases/h5-weapp-differences.md`（核心文档）§2 差异表 | 已到 A27（A25=#3122、A26=#3313、A27=#3377），无触底事件条目 | 新增 **A28**：H5 由 `taro-shim` 的 `ScrollView` 组件用 `onScroll` + 距底 ≤ `lowerThreshold`（默认 50）合成 `onScrollToLower`；weapp 原生 `bindscrolltolower`；判定「可接受差异 + 语义等价」（阈值一致、未触底不回调、不可测量不回调、H5 额外同位置去重） | 本单引入新的平台实现差异，按文件顶部「强制同步要求」必须先登记 |
| `docs/cases/h5-weapp-differences.md`（核心文档）§4 真分歧表 | 无横向滚动条目 | 新增 **C6**：`scrollX` 横向容器缺 `overflowX` → MyLeases 子筛选条撑宽页面、无法横滑 → **#3381** | 正文挂起的横向变体判为真分歧，必须落 Issue 并登记（延迟项必须有 Issue） |
| `docs/spec/ui/ui.md` §2.1a 跨端渲染基本准则 | 只有 `min-h-0` / 内边距 / 表单间距等，无 ScrollView 事件准则 | 新增一行：**ScrollView 触底加载必须用 `onScrollToLower`**；H5 由 `taro-shim` 合成（默认 50px，`lowerThreshold` 可覆盖），weapp 原生；禁止每页手写阈值（`Home.jsx` 的 300px 为历史实现，保持） | 规格层缺少「触底事件怎么写」的权威口径，是本次 4 页各自写 `onScrollToLower` 却无人验证的根因之一 |
| `docs/topics/frontpage.md` §7 触底检测 | 写「不用 `onScrollToLower`（H5 下该 prop 失效）」 | 更正为：首页保留自有 300px 口径（两端已等价）；**新增页面**一律用 `onScrollToLower`（2026-12 起 H5 由 `taro-shim` 合成，见 `docs/spec/ui/ui.md` §2.1a） | 修后旧理由失效，留着会误导后续实现绕开正确 API |

*Model: DeepSeek V4.1 Flash 1017*


