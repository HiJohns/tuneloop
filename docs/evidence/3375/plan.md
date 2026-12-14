## Accepted Plan (Rev 1) — #3375 [Sub-task of #3370] S3 乐器报损 3 页：固定 100vh 根层 + ScrollView 缺 overflowY

Issue: #3375 — [Sub-task of #3370] S3 乐器报损 3 页：固定 100vh 根层 + ScrollView 缺 overflowY（H5/weapp 行为不等价）
Checks-Index: v1

> **Architect 裁定摘要（只读核对 `origin/develop` @ `63ea04f94`）**
>
> 1. **缺陷是「滚动语义缺失 + 两端不等价」，不是视觉问题**：3 个页面在 H5 与 weapp 共用同一 `.jsx`
>    （`frontend-mobile/src/pages-weapp/{instrument-loss-manage,instrument-loss-detail,instrument-loss-register}/index.tsx`
>    → `import … from '../../pages/…'`）。根层是 `height:'100vh'` 的 flex 列（`InstrumentLossManage.jsx:89`、
>    `InstrumentLossDetail.jsx:129`、`InstrumentLossRegister.jsx:136`），滚动容器是
>    `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>`（`:98` / `:137` / `:144`）——**没有任何 `overflow` 契约**。
>    weapp 端原生 `scroll-view` 自己带滚动，页首标题条固定在容器上方；H5 端 `ScrollView` 被 alias 成普通 `div`
>    （`frontend-mobile/src/taro-shim.js:5`，`vite.config.mjs:21`），`scrollY` 不生效，容器不滚、内容溢出到容器外，
>    实际由 **document 滚动** → H5 上页首标题条随内容滚走，与 weapp 行为不等价，也违反 `docs/spec/ui/ui.md:131`（§2.1a：
>    `ScrollView 加 flex-1 min-h-0 overflow-y-auto`）。
> 2. **修法唯一且已被本仓既有契约覆盖**：只给滚动容器自身补 inline `flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`
>    + `WebkitOverflowScrolling:'touch'`，外加唯一 `data-testid`。不发明新机制、不动根层、不动页首标题条、不动卡片/文案/字段/顺序。
>    `minHeight:0` **不可省**：flex 子项默认 `min-height:auto` 会被内容撑高，只写 `overflowY` 仍不滚（#3369/#3376 已锁定同一口径）。
> 3. **既有先例（同一形态，weapp 端中性）**：`frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、
>    `frontend-mobile/src/pages-weapp/Profile.jsx:395` 已在**原生** `ScrollView` 上写同样的三件套；`pages/MyRepairs.jsx:327/335`
>    与 `pages/StaffOrders.jsx:143` 用 `className="flex-1 min-h-0 overflow-y-auto"` 达成同一契约（反例：不得回退）。
> 4. **必须提供 weapp 中性证据**：改的是共用 `.jsx`，样式会进 weapp 产物；本单以「3 个共用页仍能被 weapp 壳渲染出同一组件」
>    （R4）+「`pages-weapp/**` 零改动」（R5）双证，且不新增任何 weapp 样式禁区类（无 `[` 任意值、无变体、无透明度类）。
> 5. **既有渲染夹具必须原样通过**：`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`（#2615 的 3 页验收）
>    不得被修改，R6 跑它必须全绿（修前基线也必须是绿，否则 `PRECONDITION_FAIL`）。
> 6. **相邻缺口不并入**：`onScrollToLower` 在 H5 不触发（shim 无滚动事件桥接）已单独立项 **#3372**，本单**不得**引入滚动事件桥接、
>    `onScroll` 换算或分页改动。

### 0. 现状判定（逐条，`origin/develop` @ `63ea04f94`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:89` | 根层 `style={{ backgroundColor:'#FDFBF7', display:'flex', flexDirection:'column', height:'100vh' }}` | 固定视口高、**不裁剪**（`overflow` 未设置） |
| 2 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:98` | `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }} onScrollToLower={loadMore}>` | **主缺陷**：H5 即 `div`，无 `overflow` → 容器不滚 |
| 3 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:91-96` | 页首标题条 `{!env.isMiniProgram && (…)}`（`‹` + `丢失记录`） | H5 独有；必须留在滚动容器**外**（weapp 用原生导航栏） |
| 4 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:101` | 唯一登记入口 `<Button data-testid="loss-register-entry">` | 容器内第一个可点控件（单一入口原则，不改） |
| 5 | `frontend-mobile/src/pages/InstrumentLossManage.jsx:154-155` | 列表行 `data-testid="loss-row"`（整行 `onClick` → 详情）是容器内 **DOM 顺序最后一个**交互控件；`:155` 收口 `</ScrollView>` | R1 的「末位控件」断言对象 |
| 6 | `frontend-mobile/src/pages/InstrumentLossDetail.jsx:129` | 根层同上 | 固定视口高、不裁剪 |
| 7 | `frontend-mobile/src/pages/InstrumentLossDetail.jsx:137` | `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>` | **主缺陷**（无 `overflow`） |
| 8 | `frontend-mobile/src/pages/InstrumentLossDetail.jsx:130-135` | 页首标题条（`‹` + `丢失记录详情`） | H5 独有，必须在容器外 |
| 9 | `frontend-mobile/src/pages/InstrumentLossDetail.jsx:224-226` | 未恢复记录底部 `data-testid="loss-open-restore"` `Button`（「恢复上架」） | 容器内 DOM 顺序最后一个可点控件（R2 断言对象）；展开后 `loss-submit-restore` 在 `:259`（R2 的「可点」探针） |
| 10 | `frontend-mobile/src/pages/InstrumentLossRegister.jsx:136` | 根层同上 | 固定视口高、不裁剪 |
| 11 | `frontend-mobile/src/pages/InstrumentLossRegister.jsx:144` | `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>` | **主缺陷**（无 `overflow`） |
| 12 | `frontend-mobile/src/pages/InstrumentLossRegister.jsx:137-142` | 页首标题条（`‹` + `登记丢失`） | H5 独有，必须在容器外 |
| 13 | `frontend-mobile/src/pages/InstrumentLossRegister.jsx:223-226` | 提交按钮 `data-testid="loss-submit"`（「提交丢失登记」）在容器内，`:229` 收口 `</ScrollView>` | 容器内 DOM 顺序最后一个可点控件（R3 断言对象）；提交校验 `请选择丢失的乐器`（`:102`）可作「可点」探针 |
| 14 | `frontend-mobile/src/taro-shim.js:5` | `export const ScrollView = 'div'` | 平台事实：H5 无滚动能力，`scrollY` 失效 |
| 15 | `frontend-mobile/vite.config.mjs:21` | `alias: { '@tarojs/components': … 'src/taro-shim.js' }` | 平台事实：H5 生产链路（`npm run build`）确实走 shim |
| 16 | `frontend-mobile/src/index.css` / `src/app.css` | `grep -n overflow` → 0 命中；`#root { min-height: 100vh }` 不裁剪 | 无全局兑底 → 第 2/7/11 条无处补偿 |
| 17 | `docs/spec/ui/ui.md:121`（§2.1a）/ `:131` | 正例：`ScrollView 加 flex-1 min-h-0 overflow-y-auto` | 规格已定义目标行为 → 本单是**对齐**，不需要新规格 |
| 18 | `frontend-mobile/src/pages/MyRepairs.jsx:327/335`、`StaffOrders.jsx:143` | `className="flex-1 min-h-0 overflow-y-auto"` | 反例/先例：已有契约，不得回退 |
| 19 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、`Profile.jsx:395` | 原生 `ScrollView` 上同形态三件套 | weapp 端中性先例 |
| 20 | `frontend-mobile/src/pages-weapp/{instrument-loss-*}/index.tsx`（3 个） | `import … from '../../pages/…'` + `PageShell` + `useIdentityGuard` | 3 页确为共用实现 → 改动进 weapp 产物，必须给中性证据（R4/R5） |
| 21 | `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx` | 唯一覆盖 3 页的渲染夹具（`LOSS_LIST_*` / `LOSS_REG_*` / 详情恢复流） | 回归面：R6 跑、R5 证未改；**不得修它** |
| 22 | `docs/cases/h5-weapp-differences.md` | `grep -c A25` = 0（该机制差异由 #3369 单一 owner 登记） | 本单不重复登记（D10） |

**结论**：本单 = 3 个滚动容器各补 `data-testid` + 三项显式样式 + 1 个新 jsdom 用例文件 + 1 个证据 runner；
零后端、零接口、零文案、零字段增删、零 `pages-weapp/**` 改动、零根层改动。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS「前端流程可达性审计」首查项）

| 步骤 | 内容 |
|------|------|
| 1 谁能进 | 员工（网点点位/门店员工；`pages-weapp/*` 薄壳外层已有 `useIdentityGuard`，浏览放行 #3004）。入口：H5 路由 `/instrument-loss-manage`；登记 `/instrument-loss-register`；详情 `/instrument-loss-detail?id=…` |
| 2 看到什么 | 列表：页首「‹ 丢失记录」+「＋ 登记丢失」+ 「丢失记录（N）」+ 记录行（SN/类别/状态/丢失时间/责任方/赔偿）；详情：页首「‹ 丢失记录详情」+ 乐器卡 + 丢失信息卡 + 现场照片 + （未恢复时）「恢复上架」；登记：页首「‹ 登记丢失」+ 选择乐器 / 责任方 / 比例 / 金额 / 描述 / 照片 / 提交按钮 |
| 3 能做什么（修前 H5） | 列表：**可**点「＋ 登记丢失」/刷新（在首屏），**✗** 滚不到靠后的记录行（内容溢出容器、只能整页 document 滚动，页首随内容滚走）；详情：**✗** 「恢复上架」在长记录下不可达；登记：**✗** 靠后的金额/描述/照片/提交按钮不可达 |
| 4 哪个控件完成 | 登记入口 `loss-register-entry`（Button `:101`）；记录行 `loss-row`（View `onClick`，`:154` 前的 map）；详情恢复 `loss-open-restore`（Button）；登记提交 `loss-submit`（Button）；H5 页首回退 `‹`（`Text onClick`） |
| 5 **它可见可点吗（目标端）** | **H5 修前：不可达**（内部滚动容器无 `overflow`，容器在 `100vh` 根层内被内容撑高、溢出到容器外，页面级滚动替代了容器滚动）。**修后**：容器自身可纵滚（`flex:1 1 0%` + `minHeight:0` + `overflowY:auto`），页首标题条固定在容器外，3 页的「末位交互控件」（Manage 最后一条记录行 / Detail 恢复上架 / Register 提交按钮）都可滚动到并点击。**weapp**：原生 `ScrollView` 本来就滚，本单只给它同一个 inline 三件套（与 `pages-weapp/MyLeases.jsx:168` 同形），无行为变化（R4 证明共用页仍能被 weapp 壳渲染） |

> 判据取「控件可见可点 + 两端等价」，不看「构建通过」或「文案在产物里」。像素级几何观感走验收人力回执（D9）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/InstrumentLossManage.jsx:89/98/91-96/101/154-155`、
     `InstrumentLossDetail.jsx:129/137/130-135/236-238`、`InstrumentLossRegister.jsx:136/144/137-142/223-226/102`；
  2. 平台事实：`frontend-mobile/src/taro-shim.js:5`（`ScrollView = 'div'`）、`frontend-mobile/vite.config.mjs:21`（H5 alias）、
     `frontend-mobile/src/index.css` + `src/app.css`（无全局 `overflow`）；
  3. 规格：`docs/spec/ui/ui.md` §2.1a（`:121`，正例在 `:131`）、`docs/topics/frontpage.md:398`（`taro-shim` 把 `ScrollView` 映射为 `div`）；
  4. 同仓先例/反例：`pages/MyRepairs.jsx:327/335`、`pages/StaffOrders.jsx:143`、`pages/Detail.jsx:212`（`overflowY:'scroll'`）、
     `pages-weapp/MyLeases.jsx:168`、`pages-weapp/Profile.jsx:395`；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`；
     `include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`、
     夹具 `scripts/page-smoke/instrument-loss-2615.test.jsx`（`stubFetch` + `jsonResponse` + token 输出写法）；
  6. 兄弟单已锁定口径：#3376 的 Accepted Plan（同一族 S4，同一三件套 + 同一守卫函数 + 同一静态豁免写法）、#3369（A25 单一 owner）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**
  1. `grep -c "flex: 1, minHeight: 0" frontend-mobile/src/pages/InstrumentLoss{Manage,Detail,Register}.jsx` → 每个文件 `1`（修前滚动容器无 `overflow`）；
  2. `grep -c "overflowY" frontend-mobile/src/pages/InstrumentLoss{Manage,Detail,Register}.jsx` → 每个文件 `0`；
  3. `grep -rc "loss-manage-scroll\|loss-detail-scroll\|loss-register-scroll" frontend-mobile/src` → 0（修前无 testid）；
  4. `grep -c "export const ScrollView = 'div'" frontend-mobile/src/taro-shim.js` = 1；`grep -c "'@tarojs/components'" frontend-mobile/vite.config.mjs` = 1；
  5. `git status --porcelain frontend-mobile/src/pages-weapp` 空（weapp 侧无未提交改动）；
  6. `test -f frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx` 且 `test ! -f frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx` 且 `test ! -f scripts/verify-3375.sh`；
  7. **R6 基线必须在 claim base（未改产品代码）上全绿**：
     `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/instrument-loss-2615.test.jsx` → 退出 0。
     若基线已红 → `PRECONDITION_FAIL`（不得把既有失败算进本单，也不得顺手改夹具）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 只补 `overflowY` 不补 `minHeight:0` → 仍不滚（flex 子项 `min-height:auto`）→ `*_NO_MIN_HEIGHT_RED` 必须判 1；
  2. 只补 `minHeight:0`/`flex` 不补 `overflowY` → 仍不滚 → `*_NO_OVERFLOW_RED` 必须判 1；
  3. 把样式挂到根层（`:89`/`:129`/`:136`）而不是滚动容器 → 页首被一起卷走 → `*_HEADER_OUTSIDE` / `*_LAST_ACTION_IN_SCROLL` 判 0；
  4. 把 `flex: 1` 原样保留（不写 `1 1 0%`）→ `*_SCROLL_FLEX_BASIS_0` 判 0；
  5. 改页首标题条/卡片/文案/字段/顺序/padding，或删/改写 `scrollY`/`onScrollToLower` → R1–R3 结构断言与 R6 既有夹具判红；
  6. 触碰 `frontend-mobile/src/pages-weapp/**` → `WEAPP_FILES_CHANGED` 非 0（R5）；
  7. 修改既有夹具 `instrument-loss-2615.test.jsx` 以求通过 → `SMOKE_2615_MODIFIED` 非 0（R5）。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：不能证明「滚动条出现」的像素事实。R1–R3 断言的是**可滚动所需的显式契约**（容器身份 / `overflowY:auto` /
     `flex-basis:0%` / `min-height:0`）+ **控件归属**（末位交互控件是该容器后代、页首在其外）+ **可点行为**（点击后路由/展开/校验探针），
     并用每页两条等价容器负例证明守卫**可证伪**；几何观感由验收阶段人力回执承接（D9）。
  2. **shim 下 `Text` 是 `span`、`View` 是 `div`**：`onClick` 挂在 React 合成事件上，DOM 无 `onclick` 属性 →
     「末位交互控件」用元素集合（`button, input, textarea, select, a, [data-testid="loss-row"]`）按文档顺序取末位，不用 `[onclick]` 选择器。
  3. **weapp 壳在 jsdom 下仍编译为 shim**：R4 只断言「壳能渲染出共用页的关键控件」，不灌 weapp 风格输入、不跑 `build:weapp`
     （weapp 副本零改动，无需重建产物）。
  4. **vitest reporter 可能给 `console.log` 加前缀**：token 采集按「任意非空行内出现 `NAME=VALUE`」匹配，不锚定行首。
  5. 真机/H5 像素回执不在本单机器内产生（D9）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | H5 3 页内部滚动 | 容器无 `overflow` → 容器不滚，靠 document 滚 | **钉死**：`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'` | §0 第 1/2/6/7/10/11/14/15/16 条 |
| F2 | H5 页首标题条固定（不随内容滚走） | H5 上随 document 滚走 | **钉死**：标题条仍在滚动容器**外**（结构不动） | §0 第 3/8/12 条；§0.5 步骤 5 |
| F3 | 3 页的末位交互控件可达可点 | 长内容时不可达 | **钉死**：Manage 最后一条 `loss-row` 可点 → 详情；Detail `loss-open-restore` 可点 → 展开；Register `loss-submit` 可点 → 校验 | §0 第 5/9/13 条 |
| F4 | 根层 `height:'100vh'`、卡片/flex 结构、padding `12px 16px 96px` | 现状 | **逐字保持** | 最小变更 + Issue「禁止」段 |
| F5 | `scrollY` / `onScrollToLower` / `lowerThreshold` | Manage `:98` 有 `scrollY` + `onScrollToLower` | **逐字保持**（R1 断言仍在） | Issue「禁止…删除或改写」段 |
| F6 | 字段/文案/顺序/校验文案（`请选择丢失的乐器` 等） | 现状 | **逐字保持** | R3 用该文案当「可点」探针 |
| F7 | weapp 副本 `pages-weapp/**` | 3 个薄壳 `import` 共用页 | **零改动** | §0 第 20 条；R5 |
| F8 | 既有夹具 `instrument-loss-2615.test.jsx`（#2615） | 4 组用例，断言行信息/单一入口/载荷/恢复流 | **不改、不翻转**，R6 必须仍全绿 | §0 第 21 条 |

- **被翻转的既有断言：无。** 该夹具断言的是业务信息与交互结果，本单只加容器 testid 与 inline 样式，不改任何文案/结构；
  `grep -rn 'loss-manage-scroll\|loss-detail-scroll\|loss-register-scroll' frontend-mobile/scripts/page-smoke/` 修前 0 命中，
  新增用例文件是**新增**（`SMOKE_3375_ADDED=1`），不改写旧文件（`SMOKE_2615_MODIFIED=0`）。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/InstrumentLossManage.jsx:98`（列表滚动容器）**：

```jsx
<ScrollView data-testid="loss-manage-scroll" scrollY
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
  onScrollToLower={loadMore}>
```

`scrollY` / `onScrollToLower` / 容器内第一个子 `<View style={{ padding: '12px 16px 96px', boxSizing: 'border-box' }}>` 逐字保留。
验证：R1（`LOSS_MANAGE_SCROLL_*` / `LOSS_MANAGE_LAST_ACTION_*` / `LOSS_MANAGE_HEADER_OUTSIDE`）。

**B2 `frontend-mobile/src/pages/InstrumentLossDetail.jsx:137`（详情滚动容器）**：

```jsx
<ScrollView data-testid="loss-detail-scroll" scrollY
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

验证：R2（`LOSS_DETAIL_SCROLL_*` / `LOSS_DETAIL_LAST_ACTION_*` / `LOSS_DETAIL_HEADER_OUTSIDE`）。

**B3 `frontend-mobile/src/pages/InstrumentLossRegister.jsx:144`（登记滚动容器）**：

```jsx
<ScrollView data-testid="loss-register-scroll" scrollY
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

验证：R3（`LOSS_REGISTER_SCROLL_*` / `LOSS_REGISTER_LAST_ACTION_*` / `LOSS_REGISTER_HEADER_OUTSIDE`）。

**B4 无其他产品代码改动**：3 个根层（`:89`/`:129`/`:136`）、3 个页首标题条、卡片结构、`padding`、文案、字段、顺序、
`pages-weapp/**`、`utils/`、`services/`、`platform/` **一律不动**。验证：R1–R3 结构断言 + R5 静态 diff。

**B5 新增 `frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`**（jsdom 真实 `render(` + `fireEvent` + `screen`，不得修改既有夹具）：

- 公共设施（本文件内唯一判定，禁止各页各写一份）：
  - `isScrollableContainer(el)`：`getComputedStyle(el).overflowY === 'auto'` **且**（`el.style.flexBasis === '0%'` 或 `el.style.flex` 含 `1 1 0%`）**且** `parseFloat(el.style.minHeight || 'NaN') === 0` → 返回布尔，token 布尔转 `1/0`；
  - `INTERACTIVE = 'button, input, textarea, select, a, [data-testid="loss-row"]'`；`lastInteractiveIn(scope)` 按文档顺序取末位元素；
  - `stubFetch(handler)` / `jsonResponse(body)` 沿用 `instrument-loss-2615.test.jsx` 的写法（每用例独立 stub，`finally` 恢复）；
  - `negativeContainers()`：用 `document.createElement('div')` 构造两个等价容器——(a) 只有 `flex: '1 1 0%'`（无 `overflowY`）、(b) 有 `overflowY:'auto'` 但无 `minHeight:0`——两者都必须被 `isScrollableContainer` 判假。
- 夹具（本文件自持，不复用 2615 的导出）：1 条 `in_lease` 语义无关的丢失记录 × 3（`rec-open-1` 未恢复 / `rec-open-2` 未恢复 / `rec-done-1` 已恢复），
  字段与 #2615 同形（`instrument_brief.{sn,category_name,level_name,cover_image}` / `compensation_cents` / `user_burden_cents` / `created_at` / `restored_at`）。
- 每页一个 `describe`：`h5-scroll-3375: <Page>`，供 runner 用 `-t` 单页执行（一行一产物）。

**R1 Manage**：路由 `/instrument-loss-manage`；`/instrument-loss?…page=1…` → `{code:20000,data:{list:3 条,total:3}}`；
`await waitFor(() => expect(container.querySelectorAll('[data-testid="loss-row"]').length).toBe(3))`；
`[data-testid="loss-manage-scroll"]` 三属性 → 4 个 token；`lastInteractiveIn(scroll)` 必须等于最后一条 `loss-row` → `LOSS_MANAGE_LAST_ACTION_IN_SCROLL=1`；
点击它 → `detail-route` 探针出现 → `LOSS_MANAGE_LAST_ACTION_CLICK_OK=1`；页首 `‹` 不在容器内 → `LOSS_MANAGE_HEADER_OUTSIDE=1`；
根层父节点 `height:100vh` 且不是滚动容器 → `LOSS_MANAGE_ROOT_BOUNDED=1`；两条负例。

**R2 Detail**：路由 `/instrument-loss-detail?id=rec-open-1`；`/instrument-loss/rec-open-1` → `rec-open-1`（`restored_at:null`）；
`await screen.findByText('SN: SN-3375-1')`；容器三属性（`loss-detail-scroll`）；`lastInteractiveIn(scroll)` 必须等于 `[data-testid="loss-open-restore"]` → `LOSS_DETAIL_LAST_ACTION_IN_SCROLL=1`；
点击它 → `[data-testid="loss-submit-restore"]` 出现（恢复表单展开）→ `LOSS_DETAIL_LAST_ACTION_CLICK_OK=1`；`‹` 在容器外；两条负例。

**R3 Register**：路由 `/instrument-loss-register`；`await screen.findByText('提交丢失登记')`；容器三属性（`loss-register-scroll`）；
`lastInteractiveIn(scroll)` 必须等于 `[data-testid="loss-submit"]` → `LOSS_REGISTER_LAST_ACTION_IN_SCROLL=1`；
点击它（未选乐器）→ `dialog.alert` 调用文案含 `请选择丢失的乐器` 且无 `POST /api/instruments/:id/lost` → `LOSS_REGISTER_LAST_ACTION_CLICK_OK=1`；
`‹` 在容器外；两条负例。

**R4 weapp 薄壳中性**：分别 `import` `../../src/pages-weapp/{instrument-loss-manage,instrument-loss-detail,instrument-loss-register}/index.tsx`
（`MemoryRouter` + 同一 fetch stub），断言壳渲染出共用页关键控件：`loss-register-entry` / `loss-open-restore` / `loss-submit`，
以及 `loss-*-scroll` 三个 testid 仍在 → `WEAPP_SHELL_MANAGE_RENDER=1` / `WEAPP_SHELL_DETAIL_RENDER=1` / `WEAPP_SHELL_REGISTER_RENDER=1`。

**B6 新增 `scripts/verify-3375.sh`**：`r1`–`r7` 七个子命令；`source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3375`、
末行 `verify_lib_finish 3375`（自动按合同对账 token）；重命令（vitest / eslint）经 `scripts/heavy-run.sh --scope host`
（#2651 单条重命令持锁，不包整批）；`r1`–`r4` 各跑单页 `-t` 并采 `NAME=VALUE`，`r5` 静态 git 断言，`r6` 跑既有夹具，`r7` eslint。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 丢失记录列表：滚动容器三件套 + 记录行末位可点 + 页首在容器外 + 两条自证伪负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/InstrumentLossManage.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx` | `bash scripts/verify-3375.sh r1` | 员工浏览丢失台账；`/instrument-loss?page=1&pageSize=20&status=all` → 3 条记录（`total=3`） | H5（jsdom，`@tarojs/components` → `taro-shim`，与生产 Vite alias 一致） | `LOSS_MANAGE_SCROLL_PRESENT=1`、`LOSS_MANAGE_SCROLL_FLEX_BASIS_0=1`、`LOSS_MANAGE_SCROLL_MIN_HEIGHT_0=1`、`LOSS_MANAGE_SCROLL_OVERFLOW_AUTO=1`、`LOSS_MANAGE_LAST_ACTION_IN_SCROLL=1`、`LOSS_MANAGE_LAST_ACTION_CLICK_OK=1`、`LOSS_MANAGE_HEADER_OUTSIDE=1`、`LOSS_MANAGE_ROOT_BOUNDED=1`、`LOSS_MANAGE_NO_OVERFLOW_RED=1`、`LOSS_MANAGE_NO_MIN_HEIGHT_RED=1`、`LOSS_MANAGE_VITEST_EXIT=0` | R1（`docs/evidence/3375/R1-loss-manage.txt`） |
| R2 丢失记录详情：滚动容器三件套 + 「恢复上架」末位可点（点击展开恢复表单）+ 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/InstrumentLossDetail.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx` | `bash scripts/verify-3375.sh r2` | `?id=rec-open-1`；`restored_at=null`（未恢复 → 渲染「恢复上架」） | H5（jsdom，同上） | `LOSS_DETAIL_SCROLL_PRESENT=1`、`LOSS_DETAIL_SCROLL_FLEX_BASIS_0=1`、`LOSS_DETAIL_SCROLL_MIN_HEIGHT_0=1`、`LOSS_DETAIL_SCROLL_OVERFLOW_AUTO=1`、`LOSS_DETAIL_LAST_ACTION_IN_SCROLL=1`、`LOSS_DETAIL_LAST_ACTION_CLICK_OK=1`、`LOSS_DETAIL_HEADER_OUTSIDE=1`、`LOSS_DETAIL_NO_OVERFLOW_RED=1`、`LOSS_DETAIL_NO_MIN_HEIGHT_RED=1`、`LOSS_DETAIL_VITEST_EXIT=0` | R2（`docs/evidence/3375/R2-loss-detail.txt`） |
| R3 登记丢失：滚动容器三件套 + 「提交丢失登记」末位可点（点击触发就地校验）+ 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/InstrumentLossRegister.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx` | `bash scripts/verify-3375.sh r3` | 路由 `/instrument-loss-register`；未选乐器直接点提交 | H5（jsdom，同上） | `LOSS_REGISTER_SCROLL_PRESENT=1`、`LOSS_REGISTER_SCROLL_FLEX_BASIS_0=1`、`LOSS_REGISTER_SCROLL_MIN_HEIGHT_0=1`、`LOSS_REGISTER_SCROLL_OVERFLOW_AUTO=1`、`LOSS_REGISTER_LAST_ACTION_IN_SCROLL=1`、`LOSS_REGISTER_LAST_ACTION_CLICK_OK=1`、`LOSS_REGISTER_HEADER_OUTSIDE=1`、`LOSS_REGISTER_NO_OVERFLOW_RED=1`、`LOSS_REGISTER_NO_MIN_HEIGHT_RED=1`、`LOSS_REGISTER_VITEST_EXIT=0` | R3（`docs/evidence/3375/R3-loss-register.txt`） |
| R4 weapp 薄壳仍能渲染同一共用页（3 个薄壳 × 关键控件在场 + 容器 testid 在场；jsdom `render(`） | `frontend-mobile/src/pages-weapp/instrument-loss-manage/index.tsx`、`frontend-mobile/src/pages-weapp/instrument-loss-detail/index.tsx`、`frontend-mobile/src/pages-weapp/instrument-loss-register/index.tsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx` | `bash scripts/verify-3375.sh r4` | 3 个薄壳各渲染一次（`MemoryRouter` + 同一 fetch stub） | weapp 壳（jsdom 下的 shim 渲染；`env.isMiniProgram` 为假） | `WEAPP_SHELL_MANAGE_RENDER=1`、`WEAPP_SHELL_DETAIL_RENDER=1`、`WEAPP_SHELL_REGISTER_RENDER=1`、`WEAPP_SHELL_VITEST_EXIT=0` | R4（`docs/evidence/3375/R4-weapp-shell.txt`） |
| R5 weapp 副本零改动 + 既有夹具零改写 + 新用例/runner 已新增（`evidence_type: static`） | `frontend-mobile/src/pages-weapp/instrument-loss-manage/index.tsx`、`frontend-mobile/src/pages-weapp/instrument-loss-detail/index.tsx`、`frontend-mobile/src/pages-weapp/instrument-loss-register/index.tsx`、`frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`、`scripts/verify-3375.sh` | `bash scripts/verify-3375.sh r5` | 修后 HEAD 相对 `git merge-base origin/develop HEAD` 的 diff | 静态（git diff，非 UI 行） | `WEAPP_FILES_CHANGED=0`、`SMOKE_2615_MODIFIED=0`、`SMOKE_3375_ADDED=1`、`VERIFY_SCRIPT_ADDED=1` | R5（`docs/evidence/3375/R5-neutral.txt`） |
| R6 既有 #2615 渲染夹具全绿（原文件未改，jsdom `render(` 套件单文件运行） | `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`、`frontend-mobile/vitest.config.js` | `bash scripts/verify-3375.sh r6` | 修后 HEAD；只跑该单文件（不跑全量 `npm run smoke`） | H5（jsdom，`render(` + `fireEvent` 断言行信息/单一入口/载荷/恢复流） | `SMOKE2615_VITEST_EXIT=0` | R6（`docs/evidence/3375/R6-smoke-2615.txt`） |
| R7 变更产品文件 ESLint `no-undef` 0（`evidence_type: static`） | `frontend-mobile/src/pages/InstrumentLossManage.jsx`、`frontend-mobile/src/pages/InstrumentLossDetail.jsx`、`frontend-mobile/src/pages/InstrumentLossRegister.jsx` | `bash scripts/verify-3375.sh r7` | 修后 HEAD；`frontend-mobile` 下 eslint 只跑 3 个产品文件 | 静态 lint（非 UI 行） | `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`ESLINT_FILES=3` | R7（`docs/evidence/3375/R7-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3375.sh r1 > docs/evidence/3375/R1-loss-manage.txt` | `docs/evidence/3375/R1-loss-manage.txt` | exit 0；首行 provenance；含 `LOSS_MANAGE_SCROLL_PRESENT=1`、`LOSS_MANAGE_SCROLL_FLEX_BASIS_0=1`、`LOSS_MANAGE_SCROLL_MIN_HEIGHT_0=1`、`LOSS_MANAGE_SCROLL_OVERFLOW_AUTO=1`、`LOSS_MANAGE_LAST_ACTION_IN_SCROLL=1`、`LOSS_MANAGE_LAST_ACTION_CLICK_OK=1`、`LOSS_MANAGE_HEADER_OUTSIDE=1`、`LOSS_MANAGE_ROOT_BOUNDED=1`、`LOSS_MANAGE_NO_OVERFLOW_RED=1`、`LOSS_MANAGE_NO_MIN_HEIGHT_RED=1`、`LOSS_MANAGE_VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 容器缺 `overflowY` → `LOSS_MANAGE_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `LOSS_MANAGE_SCROLL_MIN_HEIGHT_0` 变 0；`flex:1` 未写成 `1 1 0%` → `LOSS_MANAGE_SCROLL_FLEX_BASIS_0` 变 0；样式/testid 挂到根层或列表子容器 → `LOSS_MANAGE_LAST_ACTION_IN_SCROLL` 变 0；页首被卷进容器 → `LOSS_MANAGE_HEADER_OUTSIDE` 变 0；末位行点击不跳详情 → `LOSS_MANAGE_LAST_ACTION_CLICK_OK` 变 0；守卫恒真 → `LOSS_MANAGE_NO_OVERFLOW_RED` / `LOSS_MANAGE_NO_MIN_HEIGHT_RED` 变 0；vitest 失败 → `LOSS_MANAGE_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3375.sh r2 > docs/evidence/3375/R2-loss-detail.txt` | `docs/evidence/3375/R2-loss-detail.txt` | exit 0；首行 provenance；含 `LOSS_DETAIL_SCROLL_PRESENT=1`、`LOSS_DETAIL_SCROLL_FLEX_BASIS_0=1`、`LOSS_DETAIL_SCROLL_MIN_HEIGHT_0=1`、`LOSS_DETAIL_SCROLL_OVERFLOW_AUTO=1`、`LOSS_DETAIL_LAST_ACTION_IN_SCROLL=1`、`LOSS_DETAIL_LAST_ACTION_CLICK_OK=1`、`LOSS_DETAIL_HEADER_OUTSIDE=1`、`LOSS_DETAIL_NO_OVERFLOW_RED=1`、`LOSS_DETAIL_NO_MIN_HEIGHT_RED=1`、`LOSS_DETAIL_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 缺 `overflowY` → `LOSS_DETAIL_SCROLL_OVERFLOW_AUTO` 变 0；「恢复上架」不在容器内 → `LOSS_DETAIL_LAST_ACTION_IN_SCROLL` 变 0；点击不展开恢复表单 → `LOSS_DETAIL_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `LOSS_DETAIL_HEADER_OUTSIDE` 变 0；守卫恒真 → `LOSS_DETAIL_NO_OVERFLOW_RED` / `LOSS_DETAIL_NO_MIN_HEIGHT_RED` 变 0；vitest 失败 → `LOSS_DETAIL_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3375.sh r3 > docs/evidence/3375/R3-loss-register.txt` | `docs/evidence/3375/R3-loss-register.txt` | exit 0；首行 provenance；含 `LOSS_REGISTER_SCROLL_PRESENT=1`、`LOSS_REGISTER_SCROLL_FLEX_BASIS_0=1`、`LOSS_REGISTER_SCROLL_MIN_HEIGHT_0=1`、`LOSS_REGISTER_SCROLL_OVERFLOW_AUTO=1`、`LOSS_REGISTER_LAST_ACTION_IN_SCROLL=1`、`LOSS_REGISTER_LAST_ACTION_CLICK_OK=1`、`LOSS_REGISTER_HEADER_OUTSIDE=1`、`LOSS_REGISTER_NO_OVERFLOW_RED=1`、`LOSS_REGISTER_NO_MIN_HEIGHT_RED=1`、`LOSS_REGISTER_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 缺 `minHeight:0` → `LOSS_REGISTER_SCROLL_MIN_HEIGHT_0` 变 0；提交按钮被移出容器 → `LOSS_REGISTER_LAST_ACTION_IN_SCROLL` 变 0；点击未触发「请选择丢失的乐器」校验（或误发 `POST /api/instruments/:id/lost`）→ `LOSS_REGISTER_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `LOSS_REGISTER_HEADER_OUTSIDE` 变 0；守卫恒真 → 两条负例 token 变 0；vitest 失败 → `LOSS_REGISTER_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3375.sh r4 > docs/evidence/3375/R4-weapp-shell.txt` | `docs/evidence/3375/R4-weapp-shell.txt` | exit 0；首行 provenance；含 `WEAPP_SHELL_MANAGE_RENDER=1`、`WEAPP_SHELL_DETAIL_RENDER=1`、`WEAPP_SHELL_REGISTER_RENDER=1`、`WEAPP_SHELL_VITEST_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 薄壳无法渲染共用页（关键控件缺失）→ 对应 `WEAPP_SHELL_*_RENDER` 变 0；薄壳 import 路径被改成 weapp 独立副本 → 同上；vitest 失败 → `WEAPP_SHELL_VITEST_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3375.sh r5 > docs/evidence/3375/R5-neutral.txt` | `docs/evidence/3375/R5-neutral.txt` | exit 0；首行 provenance；含 `WEAPP_FILES_CHANGED=0`、`SMOKE_2615_MODIFIED=0`、`SMOKE_3375_ADDED=1`、`VERIFY_SCRIPT_ADDED=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | fix range 触碰 `frontend-mobile/src/pages-weapp/**`（哪怕加同一行样式）→ `WEAPP_FILES_CHANGED` 大于 0；改写既有夹具 → `SMOKE_2615_MODIFIED` 大于 0；新用例未新增 → `SMOKE_3375_ADDED` 变 0；runner 未新增 → `VERIFY_SCRIPT_ADDED` 变 0 | dev |
| R6 | `bash scripts/verify-3375.sh r6 > docs/evidence/3375/R6-smoke-2615.txt` | `docs/evidence/3375/R6-smoke-2615.txt` | exit 0；首行 provenance；含 `SMOKE2615_VITEST_EXIT=0`；末行 `RESULT: PASS` | `SMOKE2615_VITEST_EXIT=0` | 改动页面结构/文案/testid 导致 #2615 夹具失败 → `SMOKE2615_VITEST_EXIT` 非 0（修前基线若已红则 `PRECONDITION_FAIL`，不得改夹具） | dev |
| R7 | `bash scripts/verify-3375.sh r7 > docs/evidence/3375/R7-eslint.txt` | `docs/evidence/3375/R7-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`ESLINT_FILES=3`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；漏 lint 某个改动文件 → `ESLINT_FILES` 小于 3 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 3 条丢失记录（`rec-open-1/2` 未恢复、`rec-done-1` 已恢复）；`/instrument-loss?…` → `{list:3,total:3}`；路由 `/instrument-loss-manage`（`MemoryRouter`） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/h5-scroll-loss-3375.test.jsx -t 'h5-scroll-3375: LossManage'`（包装于 `scripts/verify-3375.sh r1`） | `docs/evidence/3375/R1-loss-manage.txt` | 出现 3 条 `loss-row`；`[data-testid="loss-manage-scroll"]` 存在且 `flexBasis=0%` / `minHeight=0px` / computed `overflowY=auto`；容器内末位交互元素 = 最后一条 `loss-row`，点击后路由探针 = 详情；页首 `‹` 不在容器内；父节点 `100vh`；两条等价容器被同一守卫判假 | 回退为无 `style` 的容器 → 四个 `LOSS_MANAGE_SCROLL_*` 失配；去掉 `minHeight:0` → `LOSS_MANAGE_SCROLL_MIN_HEIGHT_0` 与 `LOSS_MANAGE_NO_MIN_HEIGHT_RED` 失配；把 testid 挂到根层 → `LOSS_MANAGE_LAST_ACTION_IN_SCROLL` / `LOSS_MANAGE_HEADER_OUTSIDE` 失配 |
| R2 | `?id=rec-open-1`；`/instrument-loss/rec-open-1` → `{restored_at:null, photos:['k1','k2'], instrument_brief:{sn:'SN-3375-1'}}`；路由 `/instrument-loss-detail` | `npx vitest run … -t 'h5-scroll-3375: LossDetail'`（包装于 `scripts/verify-3375.sh r2`） | `docs/evidence/3375/R2-loss-detail.txt` | 出现 `SN: SN-3375-1`；`[data-testid="loss-detail-scroll"]` 三属性成立；末位交互元素 = `loss-open-restore` 且可点，点击后 `loss-submit-restore` 出现；页首 `‹` 在容器外；两条负例判假 | 缺 `overflowY` → `LOSS_DETAIL_SCROLL_OVERFLOW_AUTO` 与 `LOSS_DETAIL_NO_OVERFLOW_RED` 失配；把恢复按钮移出容器 → `LOSS_DETAIL_LAST_ACTION_IN_SCROLL` 失配 |
| R3 | 路由 `/instrument-loss-register`；未选乐器、未填描述；`dialog.alert` 探针 | `npx vitest run … -t 'h5-scroll-3375: LossRegister'`（包装于 `scripts/verify-3375.sh r3`） | `docs/evidence/3375/R3-loss-register.txt` | 出现「提交丢失登记」；`[data-testid="loss-register-scroll"]` 三属性成立；末位交互元素 = `loss-submit`；点击后 `dialog.alert` 文案含 `请选择丢失的乐器` 且无 `POST /api/instruments/:id/lost`；页首 `‹` 在容器外；两条负例判假 | 样式写到根层 → `LOSS_REGISTER_LAST_ACTION_IN_SCROLL` / `LOSS_REGISTER_HEADER_OUTSIDE` 失配；守卫恒真 → 负例 token 变 0 |
| R4 | 3 个 weapp 薄壳；同一 fetch stub；`MemoryRouter` | `npx vitest run … -t 'h5-scroll-3375: weapp shells'`（包装于 `scripts/verify-3375.sh r4`） | `docs/evidence/3375/R4-weapp-shell.txt` | 每个薄壳渲染出共用页关键控件（`loss-register-entry` / `loss-open-restore` / `loss-submit`）与对应 `loss-*-scroll` testid | 薄壳改指向 weapp 独立副本或渲染失败 → 对应 `WEAPP_SHELL_*_RENDER` 变 0 |
| R5 | 修后 HEAD；`BASE=$(git merge-base origin/develop HEAD)` | `bash scripts/verify-3375.sh r5` | `docs/evidence/3375/R5-neutral.txt` | `git diff --name-only BASE..HEAD -- frontend-mobile/src/pages-weapp` 计数 0；`git diff --name-only BASE..HEAD -- frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx` 计数 0；`git diff --name-status BASE..HEAD` 中该两文件之外的 `A` 含新用例与新 runner | 触碰 weapp 副本 → `WEAPP_FILES_CHANGED` 非 0；改写既有夹具 → `SMOKE_2615_MODIFIED` 非 0 |
| R6 | 修后 HEAD；单文件 `instrument-loss-2615.test.jsx` | `bash scripts/verify-3375.sh r6` | `docs/evidence/3375/R6-smoke-2615.txt` | vitest 退出 0（4 组既有用例全绿） | 页面结构/文案被改 → 夹具断言失败（exit 非 0）；改夹具求绿 → 被 R5 拦下 |
| R7 | 修后 3 个产品文件；`frontend-mobile/eslint.config.mjs`（`no-undef: error`） | `bash scripts/verify-3375.sh r7` | `docs/evidence/3375/R7-eslint.txt` | `npx eslint` 退出 0；输出中 `no-undef` 计数 0；参与 lint 的文件数 3 | 引入未定义变量 → `no-undef` 计数大于 0 且退出非 0；`ESLINT_FILES` 小于 3 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3375`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑，`docs/evidence/3375/` 自身不计入 dirty）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3375` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：3 页的滚动契约 + 控件归属 + 可点行为只由 R1–R3 承担（jsdom `render(` / `fireEvent` / `screen`）；weapp 中性只由 R4（壳渲染）+ R5（静态 diff）承担；既有夹具回归只由 R6 承担；lint 只由 R7 承担。禁止用「构建通过」「源码 grep 到 `overflowY`」替代 R1–R3。
- **用户面语义**：R1–R4 断言对象是用户可见文案/控件（`丢失记录` / `丢失记录详情` / `登记丢失` / `恢复上架` / `提交丢失登记`）与其可点行为/归属，不是 `className` 拼写本身（样式只作为**可滚动所需契约**的结构证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上落地 B5 用例并跑一次，保存失败日志到 `tmp/red-green-3375.log`（本地复核物，不入证据），确认 `*_SCROLL_*` token 缺席或为 0；再落地 B1–B3 后重跑取得全绿。每页两条负例（`*_NO_OVERFLOW_RED` / `*_NO_MIN_HEIGHT_RED`）作为常驻可证伪守卫。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3375/R1-loss-manage.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/R2-loss-detail.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/R3-loss-register.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/R4-weapp-shell.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/R5-neutral.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/R6-smoke-2615.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/R7-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3375/pre-ready-3375.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3375/evidence.json`：`schema_version=1`、`issue=3375`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（容器契约 / 末位控件归属 / 点击跳转 / 两条等价容器负例） |
| R2 | render | 同上（文本定位 + 展开探针） |
| R3 | render | 同上（`dialog.alert` 校验探针 + 无 POST 断言） |
| R4 | render | 同上（3 个 weapp 薄壳渲染共用页，`render(` 断言关键控件在场） |
| R5 | static | git diff 静态断言（weapp 目录零改动 + 既有夹具零改写 + 新用例/runner 已新增）——非 UI 行，Owner 豁免见 D7 |
| R6 | render | 既有 #2615 渲染夹具单文件运行（`render(` + `fireEvent`），断言退出 0 |
| R7 | static | eslint 静态断言（`no-undef` = 0）——非 UI 行，Owner 豁免见 D7 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定**：3 页 H5 的可滚动性由滚动容器上的三项显式契约表达（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`），三者缺一判红；不依赖任何全局 CSS、不依赖 `taro-shim` 变更 | Architect（平台事实 §0 第 14/15/16 条） |
| D2 | **不改页面结构**：3 个根层 `height:'100vh'`、3 个页首标题条、卡片结构、`padding:'12px 16px 96px'`、文案、字段、顺序全部保持；本单只补 `data-testid` + `style` | 最小变更 + Issue「禁止」段 + `ui.md:121`（§2.1a） |
| D3 | **保留 `scrollY` / `onScrollToLower`**：Manage 的 `onScrollToLower={loadMore}`（`:98`）与三处 `scrollY` 逐字保留；H5 shim 虽忽略 `scrollY`，但它是 weapp 语义的一部分，删除/改写属未授权变更 | Issue「禁止…删除或改写 `scrollY` / `showScrollbar` / `onScrollToLower` / `lowerThreshold`」 |
| D4 | **weapp 副本零改动**：`frontend-mobile/src/pages-weapp/**` 不得出现在 fix range（R5）；3 个薄壳只在 R4 里被**读取渲染**，不产生任何 diff | §0 第 20 条；R4/R5 断言 |
| D5 | **不动相邻缺陷**：`onScrollToLower` 在 H5 不触发 → #3372；`Checkout.jsx:1137` → #3369；其它 `h-screen`/`100vh` 族页面 → #3370 分诊 | Issue「不属本单」段 |
| D6 | **不跑全量套件**：本单只跑 R1–R7 行级命令 + `go build ./...` 编译冒烟；`go test ./...`、全量 `npm run smoke`、`npm run build:weapp` 由 Gate-Board #2450 批次承担（weapp 副本零改动，无需重建产物） | #2651 吞吐规则 |
| D7 | **UI static exemption（Owner 豁免）**：R5/R7 为静态证据行（git diff / eslint），不适用 `render(` 形状要求；R1–R4/R6 仍是行为级证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D8 | `historical_baseline` = 修前「滚动容器无 `style` 的 `overflow`、`flex:1` 无 basis」；`target_semantics` = 修后「三项显式滚动契约」。本单**只允许** target 口径进入断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D9 | **几何观感走人力回执**：H5 浏览器的「能滚到并点」像素级确认在验收阶段由 Owner 复核（`/review` 收口时经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不在本单造跟踪 Issue，也不以「jsdom 不报错」冒充像素证据 | §1 工具盲区第 1 条 |
| D10 | **H5/weapp 差异登记单一 owner**：H5「需显式 `overflowY`、weapp 原生滚动」这一机制差异由 **#3369 的 Accepted Plan 以 A25 条目登记**（`docs/cases/h5-weapp-differences.md`）；本单**不重复登记**（避免同义条目双写），仅在 `## Out of Scope` 明确引用 | AGENTS「H5 ↔ weapp 强制同步要求」+ 单 owner 原则 |

### 11. Out of Scope

- `onScrollToLower` 在 H5 不触发（`InstrumentLossManage.jsx:98`）：归 **#3372**；本单**不**引入滚动事件桥接、`onScroll` 换算或分页改动。
- `frontend-mobile/src/pages/Checkout.jsx:1137` 批量结算滚动容器：归 **#3369**，本单不改。
- 同族其它子单（S1 `Cart.jsx`/`Profile.jsx` → #3373；S2 技师端 3 页 → #3374；S4 → #3376；S5 → #3377）：本单不改。
- 根层 `100vh` 改 `100dvh`、固定底栏方案替换、布局重构：**不做**。
- 字段/文案/校验/提交链路/照片上传：**不做**。
- weapp 原生端的滚动表现改造（例如给 `pages-weapp/**` 补样式）：**不做**（本单是 H5 缺陷族，weapp 原生 `scroll-view` 自带滚动）。
- 真机/H5 像素截图回执：由验收阶段人力清单承接（D9），不另开跟踪 Issue。
- `docs/cases/h5-weapp-differences.md` 的 A25 差异登记：由 **#3369** 单一 owner 落地（D10），本单不重复登记。
- 不跑 `go test ./...` / 全量 `npm run smoke` / `npm run build:weapp`（#2450 批次 / 无改动需求，D6）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/InstrumentLossManage.jsx`（B1：滚动容器 `data-testid="loss-manage-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/InstrumentLossDetail.jsx`（B2：滚动容器 `data-testid="loss-detail-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/InstrumentLossRegister.jsx`（B3：滚动容器 `data-testid="loss-register-scroll"` + `style` 三件套）
- `frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`（新增：R1–R4 用例 + 每页两条负例）
- `scripts/verify-3375.sh`（新增：`r1`–`r7` 证据生成器，source `scripts/verify-lib.sh`）
- `frontend-mobile/src/pages-weapp/instrument-loss-manage/index.tsx`（**零改动**：R4 渲染对象，不产生 diff）
- `frontend-mobile/src/pages-weapp/instrument-loss-detail/index.tsx`（**零改动**：R4 渲染对象，不产生 diff）
- `frontend-mobile/src/pages-weapp/instrument-loss-register/index.tsx`（**零改动**：R4 渲染对象，不产生 diff）
- `frontend-mobile/scripts/page-smoke/instrument-loss-2615.test.jsx`（**零改动**：R5/R6 断言对象）
- `frontend-mobile/vitest.config.js`（**零改动**：R1–R6 的 jsdom 配置，不产生 diff）
- `docs/evidence/3375/plan.md`（本计划存档）
- `docs/evidence/3375/R1-loss-manage.txt`
- `docs/evidence/3375/R2-loss-detail.txt`
- `docs/evidence/3375/R3-loss-register.txt`
- `docs/evidence/3375/R4-weapp-shell.txt`
- `docs/evidence/3375/R5-neutral.txt`
- `docs/evidence/3375/R6-smoke-2615.txt`
- `docs/evidence/3375/R7-eslint.txt`
- `docs/evidence/3375/evidence.json`
- `docs/evidence/3375/changed-files.txt`
- `docs/evidence/3375/work-summary.md`
- `docs/evidence/3375/pre-ready-3375.json`

## Bug Reflection Matrix

| 症状 | 触发 | 根因 | 测试盲区 | 同类路径 | 修复层 | 红绿 | 预防 |
|------|------|------|----------|----------|--------|------|------|
| H5 上丢失台账滚不到靠后的记录行 | 打开 `/instrument-loss-manage`，记录数超过一屏 | 根层 `100vh` 固定视口 + 纵向滚动容器无 `overflow` 契约（H5 shim 的 `ScrollView` = `div`） | 3 页没有「容器可滚 + 末位控件可达」断言；#2615 夹具只断言内容与交互结果 | 同族 10+ 个 `100vh`/`h-screen` + `ScrollView` 页面（#3370 分诊表） | 滚动容器 inline 三件套（`flex`/`minHeight`/`overflowY`） | 修前：新用例 `LOSS_MANAGE_SCROLL_*` token 缺席/为 0（`tmp/red-green-3375.log`）；修后全 1 | 新增渲染用例常驻 + 收进 #3370 族册，后续页面按 §2.1a 写容器 |
| H5 上详情页「恢复上架」在视口外，用户以为无恢复入口 | 打开未恢复记录详情，内容超过一屏 | 同上 | 无「末位操作控件在容器内且可点」断言 | `MyRepairs.jsx` / `StaffOrders.jsx` 等已带契约的页面 | 同上（`loss-detail-scroll`） | 修前 `LOSS_DETAIL_LAST_ACTION_IN_SCROLL` 0；修后 1 + 点击展开探针命中 | R2 断言「容器内末位交互元素」而非「按钮存在」 |
| H5 上登记页金额/描述/照片/提交按钮在视口外 | 打开 `/instrument-loss-register` | 同上 | 无既有容器断言 | `Cart.jsx` / `Invoice.jsx` 等同族 | 同上（`loss-register-scroll`） | 修前 `LOSS_REGISTER_LAST_ACTION_IN_SCROLL` 0；修后 1 + 校验探针命中 | R3 同时断言三轴 + 提交可点 |
| H5 页首标题条随内容滚走，weapp 固定 → 两端不等价 | 任意长内容页面滚动 | 容器不滚 → 退化为 document 滚动 | 无两端等价断言 | #3370 全族 | 容器可滚 + 页首留在容器外 | `LOSS_*_HEADER_OUTSIDE=1`（3 页） | 计划把「页首归属」写成独立 token |
| 「只加 `overflowY` 不滚」的假修复 | 照抄 Tailwind `overflow-y-auto` 但漏 `minHeight` | flex 子项默认 `min-height:auto` | 若无负例，单测会「看着绿」 | 任何 `flex-1` + `overflow` 组合 | 守卫三轴 AND | `*_NO_MIN_HEIGHT_RED=1` 证明守卫可证伪 | 计划强制每页两条负例 |
| 「把样式写到根层」的假修复 | 认为根层 `100vh` 加 `overflow` 即可 | 根层不是滚动容器；加 `overflow` 会把页首一起卷走 | 只断言「有 overflow」会放过 | 同族页面 | 断言 testid 命中滚动容器 + 页首在容器外 | `*_HEADER_OUTSIDE` / `*_LAST_ACTION_IN_SCROLL` 在错位时变 0 | 计划把「归属」写成独立 token |
| weapp 被误伤（共用页加样式导致原生端漂移） | 直接改 `pages-weapp/**` 或加 weapp 不支持的属性 | 两端实现漂移 | 无 weapp 断言 | `pages-weapp/instrument-loss-*` | 零改动 + diff 断言 + 壳渲染 | `WEAPP_FILES_CHANGED=0` / `WEAPP_SHELL_*_RENDER=1` | R4/R5 把 weapp 中性变成合同 token |

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3375.sh r1`（Manage）/ `r2`（Detail）/ `r3`（Register）/ `r4`（weapp 壳）/ `r5`（weapp 中性 + 既有夹具零改写）/ `r6`（既有 #2615 夹具）/ `r7`（eslint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3375 --summary-file docs/evidence/3375/work-summary.md --changed-files docs/evidence/3375/changed-files.txt --evidence-file docs/evidence/3375/evidence.json --report docs/evidence/3375/pre-ready-3375.json`
- 编译冒烟：`go build ./...`（本地执行）
- 全量：`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D6）

### Workload

- Size: S
- Basis: 3 个产品文件各一行 inline 样式 + 1 个新增 jsdom 用例文件 + 1 个证据 runner；7 条证据行（4 render + 1 static diff + 1 既有夹具回归 + 1 eslint）；无后端、无 migration、无 API 契约、无 weapp 构建
- Confidence: high（缺陷可静态定位到 3 个滚动容器；平台链路 `vite build → taro-shim` 与「无全局 `overflow`」均已核对；同仓先例 #3369/#3376 与 `docs/topics/frontpage.md:398` 一致）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.1a（`:121`，正例 `:131`） | 已含「`min-h-0` 防止 flex-1 溢出」正例：`ScrollView 加 flex-1 min-h-0 overflow-y-auto` | **不改**（本单是**对齐**该既有口径） | 规格已定义目标行为；缺陷是 3 个页面未遵守，不需要新规格 |
| `docs/cases/h5-weapp-differences.md` §2 | 尚无 A25（`grep -c A25` = 0） | **不改**（单一 owner = #3369，D10） | 避免同一机制差异双写同义条目；本单两端**用户可见结果等价**（都能滚到并操作），不引入新的两端功能差异 |

### Out of Scope (split out)

- gap: none（本单 3 页由父单 #3370 的 S3 分片覆盖；相邻缺口 `onScrollToLower` 已有 #3372，`Checkout.jsx` 已有 #3369，其它族页面归 #3370 分诊）
  evidence: §0 第 14/15/16/17/22 条 + `docs/topics/frontpage.md:398`
  followup: #3370

Model: DeepSeek V4.1 Flash 1017

