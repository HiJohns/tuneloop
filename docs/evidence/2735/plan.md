## Accepted Plan — #2735 [UI] 小程序购物车「已被租出」文案左对齐，建议居中

> **Revision r2（2026-12-01，plan_gap 补计划）**：采纳 Escalation Packet（`root_cause: fixture_mismatch`）——本仓 Taro weapp 产物是**模板化渲染**，`dist-weapp/pages-weapp/cart/index.wxml` 只有一行 `<import src="../../base.wxml"/><template is="taro_tmpl" data="{{root:root}}" />`，文案与内联样式落在页面编译产物 `dist-weapp/pages-weapp/cart/index.js`（`grep -rl "已被租出" dist-weapp --include='*.wxml'` → 0 命中；JS 内为 `\u5df2\u88ab\u79df\u51fa`）。故 r1 计划的 R3「在 wxml 内定位覆盖 View」**不可达**，改为对**页面编译产物 JS 的结构化探针**（`PRODUCT_LABEL_PRESENT` / `PRODUCT_OVERLAY_CENTER` / `PRODUCT_INLINE_ALIGN_REMOVED`）。R1/R2/R4、B1/B2/B3/B5/B6 与全部 Files 路径不变。
>
> **实施状态（Architect 核对，2026-12-01）**：`git log --all --grep=2735` 与本机 `git worktree list` 均无本单 fix 提交（`scripts/verify-2735.sh`、`cart-rented-out-label-2735.test.jsx` 在 `origin/develop` 上不存在），`Cart.jsx:455-464` 仍为修前形态（`textAlign` 在 `Text` 内联样式）。因此本轮 r2 计划由 `/work` **从零实施 B1–B6**，Escalation Packet 中「已完成」的实现需重新落地，不视为既有产出。

Tags: enhancement, code:frontend, code:test, code:doc

> **Architect 裁定摘要**：`已被租出` 覆盖标签的 `Text` 自身写了 `textAlign: 'center'`，但两端 `Text` 都是**内联元素**（H5 `span` / weapp `text`），`text-align` 只对内联子元素的**块级容器**生效 → 视觉上仍贴左。修复点是把居中写在其**块级覆盖容器**（`position:absolute; left:0; right:0` 的 `View`）上，字号/颜色/文案与勾选框禁用语义一律不动。单文件改动（`Cart.jsx`，H5 与 weapp 同源），无前端副本。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 覆盖标签唯一实现就在共享 `Cart.jsx`，H5 与 weapp 同源（weapp 页是薄壳） | `frontend-mobile/src/pages/Cart.jsx:455-464`；`frontend-mobile/src/pages-weapp/cart/index.tsx`（`import Cart from '../../pages/Cart'`） |
| 2 | 居中写在 `Text` 上（内联元素），容器未声明 `textAlign` → 两端都不居中 | `Cart.jsx:462`（`<Text style={{ color:'#fff', fontSize:9, textAlign:'center', fontWeight:'bold' }}>已被租出</Text>`）、`:455-460`（覆盖 `View` style 仅 `position/left/right/bottom/backgroundColor/paddingVertical`） |
| 3 | 显示条件与勾选框禁用同源（`isRentedOut`），不可租行才出现该标签 | `Cart.jsx:413-416`、`:462` |
| 4 | 勾选框禁用语义已有可执行回归（#2616/#2627） | `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`（rented fixture + 打桩 + 选中/禁用断言，`fireEvent` 真实点击） |
| 5 | 购物车页规格在 ui.md §2.7；**未登记**已租出覆盖标签的样式 | `docs/spec/ui/ui.md:1027-1085`（复选框/胶囊/批量删除均有条目，覆盖标签缺失） |
| 6 | weapp 样式禁区：任意值/变体/透明度类会被 postcss 静默删除，新代码禁止新增 | `AGENTS.md` §weapp 样式禁区；`frontend-mobile/postcss.config.mjs` |
| 7 | 两端均无独立副本需要同步（`pages-weapp/cart` 只有 index.tsx 薄壳 + index.config.ts） | 事实 1 |

**结论**：用户可见缺陷 = 覆盖标签在封面上贴左。可交付修复 = ① 居中改写到块级覆盖容器（内联样式，零新增 class）；② 新增渲染用例锁住「标签块级居中 + 字号/颜色不变 + 非租出行无标签」；③ 复跑 #2616 用例证明勾选框禁用不回退；④ weapp 构建产物探针证明居中样式在编译后仍存在且无禁区类；⑤ ui.md §2.7 登记该条目。

### 变更点

B1. `frontend-mobile/src/pages/Cart.jsx`（已租出覆盖层）：

- 覆盖容器 `View` 的 style 追加 `textAlign: 'center'`（块级容器生效），`Text` 上移除失效的 `textAlign`（保留 `color: '#fff'`、`fontSize: 9`、`fontWeight: 'bold'`）；
- 文案、显示条件（`isRentedOut(item)`）、勾选框判定与禁用逻辑**一律不变**；不新增任何 `className`（避免禁区类）；
- 不改封面图灰化、删除按钮、价格区、分组头部、批量选择逻辑。

B2. 新增渲染用例 `frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`（vitest + @testing-library，H5 platform，沿用 `fixtures.js` / `setup.js` 与 #2616 的打桩方式）：

- 已租出行：`已被租出` 叶子文案存在；其**父级覆盖容器** `textAlign === 'center'`（DOM 归一化断言）；`fontSize`/`color`/`fontWeight` 与现状一致（9 / 白色 / bold）；
- 混合购物车：可租行（`available`）不出现 `已被租出`；
- 负例（判红）：把 `textAlign` 从容器移回 `Text`（旧实现形态）→ 断言必须失败，证明用例可证伪。

B3. 回归：复跑既有 `frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx`（**不修改该用例**），证明「已租出勾选框置灰不可点」不回退。

B4. weapp 产物探针（`scripts/verify-2735.sh r3`，目标 = **页面编译产物 JS**，非 wxml）：

- `cd frontend-mobile && rm -rf dist-weapp && npm run build:weapp`（node 22），判 `WEAPP_BUILD_EXIT=0`；`dist-weapp/pages-weapp/cart/index.js` 必须存在（缺失即判红，不得复用旧产物）；
- `PRODUCT_LABEL_PRESENT=1`：在该 `index.js` 中命中标签字面量（`\u5df2\u88ab\u79df\u51fa` 或明文 `已被租出`，二者皆可）；
- `PRODUCT_OVERLAY_CENTER=1`（**锚点 + 截断，避免恒真**）：取锚点 `position:"absolute",left:0,right:0,bottom:0,backgroundColor:"rgba(0,0,0,0.55)"` 之后到**第一个 `}`** 的片段（= 覆盖容器 style 对象本身，扁平对象、无嵌套），断言该片段匹配 `textAlign\s*:\s*"center"`；**禁止**对整文件 grep `textAlign:"center"`（页头「购物车」标题等其它元素已含该串，会恒真）；
- `PRODUCT_INLINE_ALIGN_REMOVED=1`（旧形态不再发生）：从 `style:{color:"#fff",fontSize:9` 到**第一个 `}`** 的子样式对象内 `textAlign` 出现次数必须为 0（修前该处含 `textAlign:"center"`）；
- `PROBE_SELFTEST_OLD_FORM=1`（探针可证伪）：把修前形态的单行片段（覆盖容器无 `textAlign` + 子 `Text` 有 `textAlign`）写入 `tmp/`，用同一探针函数判定 → 必须得到 `OVERLAY_CENTER=0` 且 `INLINE_ALIGN_REMOVED=0`；该临时文件不入证据、不复制旧实现进 `docs/`；
- `NATIVE_HTML_TAGS=0`（AGENTS.md 原生 HTML 探针，仍按 wxml 判）：`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 输出为空；
- `FORBIDDEN_CLASS_ADDED=0`：fix commit 的 `Cart.jsx` 新增行不得含 `text-[`、`space-y`、`space-x`、`active:`、`hover:`、`focus:`、`/[0-9]`、`bg-.*/`（diff 级断言）。

B5. 文档：`docs/spec/ui/ui.md` §2.7 增补「已租出覆盖标签」条目（文案、条件、居中位置、字号/颜色保持、两端同源）。

B6. 新增 `scripts/verify-2735.sh`（`r1`–`r4`，沿用 `scripts/verify-2502.sh` / `verify-2729.sh` 结构：provenance 首行、node 22 探测、`FIX_REF` 锚点、重命令经 `heavy-run.sh`、`tmp/` 不作证据）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 覆盖标签块级居中（渲染断言，@testing-library `render` + DOM 归一化） | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx` | `bash scripts/verify-2735.sh r1` | `stock_status=rented` 行（禁用态）；对照 `available` 行 | H5（jsdom 真实渲染，共享 .jsx） | 覆盖容器 `textAlign === 'center'`；文案 `已被租出` 存在；字号 9/白色/bold 不变；可租行不出现该文案；把 `textAlign` 移回内联 `Text` 时用例判红 | R1 |
| R2 勾选框禁用语义回归（不修改既有用例） | scripts/page-smoke/cart-checkbox-2616.test.jsx（frontend-mobile 内既有 render/fireEvent 用例） | `bash scripts/verify-2735.sh r2` | 已租出行勾选框（禁用）与可租行对照 | H5（jsdom 真实渲染） | 既有 #2616 用例全绿：禁用态颜色/opacity 不变、点击不改变选择；本单未修改该文件 | R2 |
| R3 weapp 构建产物：居中样式存活 + 旧形态消失 + 无原生 HTML + 无新增禁区类 | `frontend-mobile/src/pages/Cart.jsx`、产物 dist-weapp 中 cart 编译产物 JS | `bash scripts/verify-2735.sh r3` | `npm run build:weapp`（node 22，先 rm `dist-weapp`）后检查 cart 编译产物 JS | weapp | `PRODUCT_LABEL_PRESENT=1`、`PRODUCT_OVERLAY_CENTER=1`（锚点片段内含 `textAlign:"center"`）、`PRODUCT_INLINE_ALIGN_REMOVED=1`、`PROBE_SELFTEST_OLD_FORM=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`、`WEAPP_BUILD_EXIT=0` | R3 |
| R4 文档口径 | `docs/spec/ui/ui.md` | `bash scripts/verify-2735.sh r4` | 修后文档 §2.7 | 文档 | §2.7 含「已租出覆盖标签」条目：文案、条件（`stock_status !== 'available'`）、位于封面底部、块级居中、字号/颜色保持、H5 与 weapp 同源 | R4 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `fixtures.cartItem` + rented 变体（`stock_status=rented`，打桩 `/public/instruments/<id>` 返回 rented，避免 `checkStockStatus` 刷回 available）+ available 变体 | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-rented-out-label-2735.test.jsx --reporter=verbose`（包装于 `scripts/verify-2735.sh r1`） | `docs/evidence/2735/R1-render-center.txt` |
| R2 | 既有 #2616 fixture/打桩（rentedItem + `cart-select-hit` / `cart-select-box` testid） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/cart-checkbox-2616.test.jsx --reporter=verbose`（包装于 `scripts/verify-2735.sh r2`） | `docs/evidence/2735/R2-checkbox-regression.txt` |
| R3 | fix commit 的 `Cart.jsx` + `dist-weapp` 构建产物（`pages-weapp/cart/index.js`） | `cd frontend-mobile && rm -rf dist-weapp && npm run build:weapp` 后由 `scripts/verify-2735.sh r3` 做「锚点片段居中 / 子样式无 textAlign / 探针自证伪 / 原生 HTML(wxml) / 禁区类」五项探针 | `docs/evidence/2735/R3-weapp-artifact.txt` |
| R4 | 修后 `docs/spec/ui/ui.md` §2.7 | `bash scripts/verify-2735.sh r4` | `docs/evidence/2735/R4-docs.txt` |

### Assertions

- R1：`VITEST_EXIT=0`、`LABEL_TEXT=已被租出`、`OVERLAY_TEXT_ALIGN=center`、`LABEL_FONT_SIZE=9`、`LABEL_COLOR=none-white`、`LABEL_FONT_WEIGHT=bold`、`AVAILABLE_ROW_NO_LABEL=1`、`NAIVE_INLINE_RED=1`。
- R2：`VITEST_EXIT=0`、`DISABLED_CLICK_NO_SELECT=1`、`CHECKBOX_TEST_UNCHANGED=1`。
- R3：`WEAPP_BUILD_EXIT=0`、`PRODUCT_LABEL_PRESENT=1`、`PRODUCT_OVERLAY_CENTER=1`、`PRODUCT_INLINE_ALIGN_REMOVED=1`、`PROBE_SELFTEST_OLD_FORM=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`。
- R4：`DOCS_EXIT=0`、`UI_CART_RENTED_LABEL=1`、`UI_LABEL_CENTER_SPEC=1`、`UI_LABEL_STYLE_KEPT=1`。
- 负例（必须判红，不得恒真）：把 `textAlign` 移回内联 `Text`（旧形态）→ R1 的 `OVERLAY_TEXT_ALIGN` 非 `center`，`NAIVE_INLINE_RED=0`；新增任一禁区 class → `FORBIDDEN_CLASS_ADDED>0`；标签容器改为 flex 居中但块级 `text-align` 缺失 → 页面编译产物 JS 的覆盖容器片段无 `textAlign:"center"` → `PRODUCT_OVERLAY_CENTER=0`；`textAlign` 留在子 `Text` → `PRODUCT_INLINE_ALIGN_REMOVED=0`；改动 `cart-checkbox-2616.test.jsx` → `CHECKBOX_TEST_UNCHANGED=0`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2735.sh r1 > docs/evidence/2735/R1-render-center.txt` | `docs/evidence/2735/R1-render-center.txt` | exit 0 且含 `VITEST_EXIT=0` `LABEL_TEXT=已被租出` `OVERLAY_TEXT_ALIGN=center` `LABEL_FONT_SIZE=9` `LABEL_FONT_WEIGHT=bold` `AVAILABLE_ROW_NO_LABEL=1` `NAIVE_INLINE_RED=1` | PASS（7 项 token 全为期望值） | 旧形态（textAlign 在内联 Text）仍判绿、可租行出现标签、字号/字重漂移 → FAIL | dev |
| R2 | `bash scripts/verify-2735.sh r2 > docs/evidence/2735/R2-checkbox-regression.txt` | `docs/evidence/2735/R2-checkbox-regression.txt` | exit 0 且含 `VITEST_EXIT=0` `DISABLED_CLICK_NO_SELECT=1` `CHECKBOX_TEST_UNCHANGED=1` | PASS（3 项 token 全为期望值） | 禁用行可被选中、既有用例被改动以迁就实现 → FAIL | dev |
| R3 | `bash scripts/verify-2735.sh r3 > docs/evidence/2735/R3-weapp-artifact.txt` | `docs/evidence/2735/R3-weapp-artifact.txt` | exit 0 且含 `WEAPP_BUILD_EXIT=0` `PRODUCT_LABEL_PRESENT=1` `PRODUCT_OVERLAY_CENTER=1` `PRODUCT_INLINE_ALIGN_REMOVED=1` `PROBE_SELFTEST_OLD_FORM=1` `NATIVE_HTML_TAGS=0` `FORBIDDEN_CLASS_ADDED=0` | PASS（7 项 token 全为期望值） | 构建失败、页面 JS 缺失、覆盖容器片段无居中、子样式仍含 textAlign、探针自证伪失败（旧形态被误判为绿）、出现原生 HTML 标签、新增禁区类 → FAIL | dev |
| R4 | `bash scripts/verify-2735.sh r4 > docs/evidence/2735/R4-docs.txt` | `docs/evidence/2735/R4-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `UI_CART_RENTED_LABEL=1` `UI_LABEL_CENTER_SPEC=1` `UI_LABEL_STYLE_KEPT=1` | PASS（4 项 token 全为期望值） | §2.7 缺条目、未写居中/字号保持、写成 weapp 专属实现 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2735.sh`（`r1`–`r4`；首行 provenance、node 22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点、vitest/Taro 构建经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2735)"`）。
- 逐条清单（全部位于 `docs/evidence/2735/`）：
  - `docs/evidence/2735/R1-render-center.txt`
  - `docs/evidence/2735/R2-checkbox-regression.txt`
  - `docs/evidence/2735/R3-weapp-artifact.txt`
  - `docs/evidence/2735/R4-docs.txt`
- 修前红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）用于 `git show <base>:frontend-mobile/src/pages/Cart.jsx`，断言基线「`textAlign` 在 `Text` 上、容器无 `textAlign`」= `BASE_INLINE_ALIGN_ONLY=1`，只作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2735 --summary-file tmp/pre-ready-2735-summary.md --changed-files tmp/pre-ready-2735-changed.txt --evidence-file docs/evidence/2735/evidence.json --report docs/evidence/2735/pre-ready-2735.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 组件单一源 = `frontend-mobile/src/pages/Cart.jsx`（weapp `pages-weapp/cart/index.tsx` 是薄壳，不允许出现第二份覆盖标签实现）；
  - 勾选框契约 = `docs/spec/ui/ui.md:1078-1082`（#2616 已登记，本单不改）；
  - 样式禁区清单 = `AGENTS.md` §weapp 样式禁区（硬禁区 `space-y`/分数类；软禁区变体/透明度/任意值）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rn "已被租出" frontend-mobile/src` → 修前 1 处（`Cart.jsx:462`）+ i18n 文案键（`zh-CN.json:209`，非本标签）；修后仍为 1 处实现；
  - `grep -n "textAlign" frontend-mobile/src/pages/Cart.jsx` → 修前在 `Text` 行，修后在覆盖容器 `View`；
  - `grep -rn "已被租出" frontend-mobile/src/pages-weapp` → 必须为 0（无副本漂移）；
  - `git diff --stat <fix>` 只应出现 `Cart.jsx` + 新测试 + `ui.md` + verify 脚本。
- **损坏输入拒绝规则（R1/R3 必须覆盖）**：
  - `dist-weapp` 不存在或构建失败 → R3 判红（不得跳过或复用旧产物；r3 先 `rm -rf dist-weapp` 再构建）；
  - 页面编译产物 `dist-weapp/pages-weapp/cart/index.js` 不存在，或其中找不到覆盖容器锚点 / 标签字面量 → `PRODUCT_LABEL_PRESENT=0` 判红；
  - 文案或样式被搬到 `base.wxml` / 其它页面的产物（探针目标页错误）→ 判红（只认 `pages-weapp/cart/index.js`）；
  - 原生 HTML 标签探针输出非空 → 判红（weapp 不渲染即流程/观感缺陷）；
  - 新增行含禁区 class → 判红（weapp 静默失效）；
  - `checkStockStatus` 会把本地 rented 刷回 available（#2616 教训）→ 用例必须打桩 `/public/instruments/<id>` 返回 rented，否则夹具失真、断言恒真。
- **工具盲区（必须由 Work Summary 记录）**：
  - jsdom 只能断言 DOM/内联样式，**不能**证明像素级居中 → 真机（iOS/Android）截图属部署侧（D5）；
  - `npm run build:weapp` 必须 node 22（Taro v4 在 v24 报 `module is not defined in ES module scope`）；
  - **本仓 Taro weapp 产物是模板化渲染**：页面 wxml 只有 `<import .../><template is="taro_tmpl" data="{{root:root}}" />`，文案与内联样式编译进页面 JS（`pages-weapp/cart/index.js`，中文以 `\uXXXX` 转义）。因此产物探针必须落在页面 JS，且断言只能取「覆盖容器 style 对象片段」，禁止整文件 grep（页头「购物车」标题已含 `textAlign:"center"`，会恒真）；
  - esbuild 保留对象字面量属性顺序，锚点 `position:"absolute",left:0,right:0,bottom:0,backgroundColor:"rgba(0,0,0,0.55)"` 后到首个 `}` 即容器 style；若后续压缩器改写该顺序，`PROBE_SELFTEST_OLD_FORM` 会判红（探针失效可见）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 居中实现 = 块级覆盖容器 `textAlign: 'center'`（内联样式），移除内联 `Text` 上的失效 `textAlign`；不引入新 class、不改结构 | 本计划锁定 |
| D2 | 字号/颜色/字重/文案/显示条件一律保持现状（Issue 明确「字号/颜色保持现状」） | 本计划锁定 |
| D3 | 只改共享 `Cart.jsx`（H5/weapp 同源）；不新建 weapp 副本，不改 `pages-weapp/cart/index.tsx` 薄壳 | 本计划锁定 |
| D4 | 既有 `cart-checkbox-2616.test.jsx` **不修改**，仅复跑作回归证据（验收面独立） | 本计划锁定 |
| D5 | 真机 iOS/Android 截图确认属部署侧：收口时创建 `[Ops-Followup of #2735]`（`waitForConfirm`，无 `status:*`），**不作为合同行** | Architect / ops |
| D6 | 覆盖标签的 `paddingVertical`（非标准 CSS 键）与内边距/高度观感不在本单调整（Owner 仅要求居中，改动会改视觉高度）；如需另评估，另立 Issue | 本计划锁定 |
| D7 | ui.md §2.7 只增补「已租出覆盖标签」条目，不改既有复选框/胶囊/批量删除口径 | 本计划锁定 |
| D8 | 证据行 R1–R4 全部由 `scripts/verify-2735.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 不作证据 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest + @testing-library `render` 真实渲染 H5 共享组件，DOM 归一化断言 |
| R2 | render | 既有 #2616 用例 `render` + `fireEvent` 回归 |
| R3 | build | `npm run build:weapp` 产物 + 页面 JS 结构化探针（居中片段/旧形态消失/自证伪）+ wxml 原生标签 + 禁区类探针 |
| R4 | doc | ui.md §2.7 口径断言 |

### Out of Scope

- 已租出文案的字号/颜色/内边距/圆角改版（D2/D6）。
- 封面图灰化效果、删除按钮、价格区、分组头部、勾选框视觉与禁用语义（既有 #2616 契约不动）。
- weapp 独立副本（本单坚持单一源；若后续出现副本漂移，另立收敛 Issue）。
- 真机 iOS/Android 像素级截图确认（部署侧 Follow-up，D5）。
- 全量前端构建/H5 生产构建（由批次 gate 承担；本单只做 weapp 产物探针这一条验收必需的构建）。

### Dependencies

- 无

### Workload

- Size: M
- Basis: 1 个实现文件（`Cart.jsx`）+ 1 个渲染用例文件 + 1 个 weapp 产物证据脚本 + 1 份文档 + 4 条证据行；无接口/数据/迁移变更；无跨仓阻塞
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`
- `frontend-mobile/scripts/page-smoke/cart-rented-out-label-2735.test.jsx`
- `scripts/verify-2735.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2735/plan.md`
- `docs/evidence/2735/R1-render-center.txt`
- `docs/evidence/2735/R2-checkbox-regression.txt`
- `docs/evidence/2735/R3-weapp-artifact.txt`
- `docs/evidence/2735/R4-docs.txt`
- `docs/evidence/2735/evidence.json`
- `docs/evidence/2735/pre-ready-2735.json`

Model: DeepSeek V4.1 Flash 1017


