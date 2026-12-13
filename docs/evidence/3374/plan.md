## Accepted Plan (Rev 1) — #3374 [Sub-task of #3370] S2 技师端 3 页：固定 100vh 根层 + ScrollView 缺 overflowY（H5/weapp 行为不等价）

Issue: #3374 — [Sub-task of #3370] S2 技师端 3 页：固定 100vh 根层 + ScrollView 缺 overflowY（H5/weapp 行为不等价）
Checks-Index: v1

> **Architect 裁定摘要（只读核对 `origin/develop` @ `63ea04f94`；3 个目标文件相对 Issue 基线 `54cdf0168` 的 `git diff --stat` 为空，行号有效）**
>
> 1. **缺陷是「滚动语义缺失 + 两端不等价」，不是视觉问题**：3 个页面在 H5 与 weapp 共用同一 `.jsx`
>    （`frontend-mobile/src/pages-weapp/{tech-list,tech-detail,tech-repair-workbench}/index.tsx` → `import … from '../../pages/…'`）。
>    根层是 `height:'100vh'` 的 flex 列（`TechList.jsx:69`、`TechDetail.jsx:57`、`TechRepairWorkbench.jsx:20`），
>    滚动容器是 `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>`（`:89` / `:66` / `:29`）——**没有任何 `overflow` 契约**。
>    weapp 端原生 `scroll-view` 自带滚动，页首/底部操作区固定在容器外；H5 端 `ScrollView` 被 alias 成普通 `div`
>    （`frontend-mobile/src/taro-shim.js:5`，`vite.config.mjs:21`），`scrollY` 不生效，容器不滚、内容溢出到容器外，
>    实际退化为 **document 滚动** → H5 上页首标题条与底部操作区随内容滚走/错位，与 weapp 行为不等价，
>    也违反 `docs/spec/ui/ui.md:131`（§2.1a：`ScrollView 加 flex-1 min-h-0 overflow-y-auto`）。
> 2. **修法唯一且已被本仓既有契约覆盖**：只给滚动容器自身补 inline `flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`
>    + `WebkitOverflowScrolling:'touch'`，外加唯一 `data-testid`。不发明新机制、不动根层、不动页首标题条、不动底栏、
>    不动 `position:fixed` 操作区、不动内容 `padding`/文案/字段/顺序。
>    `minHeight:0` **不可省**：flex 子项默认 `min-height:auto` 会被内容撑高，只写 `overflowY` 仍不滚（#3369/#3375/#3376 同口径）。
> 3. **既有先例（同一形态，weapp 端中性）**：`frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、
>    `pages-weapp/Profile.jsx:395` 已在**原生** `ScrollView` 上写同样的三件套；`pages/MyRepairs.jsx:327/335`、
>    `pages/StaffOrders.jsx:143`、`pages/RepairWorkflow.jsx:170` 用 `className="flex-1 min-h-0 overflow-y-auto"` 达成同一契约（反例：不得回退）。
> 4. **必须提供 weapp 中性证据**：改的是共用 `.jsx`，样式会进 weapp 产物；本单以「3 个 weapp 壳仍能渲染出同一共用页
>    且滚动容器 testid 仍在」（R4）+「`pages-weapp/**` 零改动」（R5）双证，且不新增任何 weapp 样式禁区类
>    （无 `[` 任意值、无变体类、无透明度类）。
> 5. **既有渲染夹具必须原样通过**：`frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`（#3227 列表卡片契约）
>    不得被修改，R6 跑它必须全绿（修前基线也必须是绿，否则 `PRECONDITION_FAIL`）。
> 6. **相邻缺口**：其它同族子单见 #3370 的 Split Summary；`Checkout.jsx:1137` 归 #3369。本单不扩大范围。

### 0. 现状判定（逐条，`origin/develop` @ `63ea04f94`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/TechList.jsx:69` | 根层 `style={{ backgroundColor:'#FDFBF7', display:'flex', flexDirection:'column', height:'100vh' }}` | 固定视口高、**不裁剪**（`overflow` 未设置） |
| 2 | `frontend-mobile/src/pages/TechList.jsx:89` | `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>` | **主缺陷**：H5 即 `div`，无 `overflow` → 容器不滚 |
| 3 | `frontend-mobile/src/pages/TechList.jsx:71-87` | 头部「维修」+「我的维修」入口（`View onClick`） | 在滚动容器**外**（must stay） |
| 4 | `frontend-mobile/src/pages/TechList.jsx:156-166` | 卡片唯一入口 `Button data-testid="tech-detail-cta"`（「维修师详情」） | 容器内 DOM 顺序**最后一个**交互控件（R1 断言对象） |
| 5 | `frontend-mobile/src/pages/TechList.jsx:173-177` | `env.isMiniProgram ? <BottomNavWeapp active="service"/> : <BottomNav active="service" navigate={navigate}/>` | 在滚动容器**外**（must stay；R1 断言 `NAV_OUTSIDE`） |
| 6 | `frontend-mobile/src/pages/TechDetail.jsx:57` | 根层同上 `height:'100vh'` flex 列 | 固定视口高、不裁剪 |
| 7 | `frontend-mobile/src/pages/TechDetail.jsx:66` | `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>` | **主缺陷**（无 `overflow`） |
| 8 | `frontend-mobile/src/pages/TechDetail.jsx:59-64` | 页首标题条（`‹` + `维修师`）仅 H5 | H5 独有，必须留在滚动容器**外**（weapp 用原生导航栏） |
| 9 | `frontend-mobile/src/pages/TechDetail.jsx:110-116` | `position:'fixed'; bottom:0` 的「创建维修订单」`Button` | DOM 顺序最后一个交互控件，且必须**不在**容器内（R2 断言对象） |
| 10 | `frontend-mobile/src/pages/TechRepairWorkbench.jsx:20` | 根层同上 | 固定视口高、不裁剪 |
| 11 | `frontend-mobile/src/pages/TechRepairWorkbench.jsx:29` | `<ScrollView scrollY style={{ flex: 1, minHeight: 0 }}>` | **主缺陷**（无 `overflow`） |
| 12 | `frontend-mobile/src/pages/TechRepairWorkbench.jsx:22-27` | 页首标题条（`‹` + `维修服务 · 维修师工作台`）仅 H5 | 必须在滚动容器**外** |
| 13 | `frontend-mobile/src/pages/TechRepairWorkbench.jsx:30-32` + `components/TechRepairSections.jsx:286-292` | 容器内 `TechRepairSections` 的行内 `Button`（如「填写报价」/「开始维修」/「完成修理」） | 容器内 DOM 顺序**最后一个**交互控件（R3 断言对象） |
| 14 | `frontend-mobile/src/taro-shim.js:5` | `export const ScrollView = 'div'` | 平台事实：H5 无滚动能力，`scrollY` 失效 |
| 15 | `frontend-mobile/vite.config.mjs:21` | `alias: { '@tarojs/components': … 'src/taro-shim.js' }` | 平台事实：H5 生产链路（`npm run build`）确实走 shim |
| 16 | `frontend-mobile/src/index.css` / `src/app.css` | `grep -n overflow` → 0 命中；`#root { min-height: 100vh }` 不裁剪 | 无全局兜底 → 第 2/7/11 条无处补偿 |
| 17 | `docs/spec/ui/ui.md:121`（§2.1a）/ `:131` | 正例：`ScrollView 加 flex-1 min-h-0 overflow-y-auto` | 规格已定义目标行为 → 本单是**对齐**，不需要新规格 |
| 18 | `frontend-mobile/src/pages/MyRepairs.jsx:327/335`、`StaffOrders.jsx:143`、`RepairWorkflow.jsx:170` | `className="flex-1 min-h-0 overflow-y-auto"` | 反例/先例：已有契约，不得回退 |
| 19 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、`Profile.jsx:395` | 原生 `ScrollView` 上同形态三件套 | weapp 端中性先例 |
| 20 | `frontend-mobile/src/pages-weapp/{tech-list,tech-detail,tech-repair-workbench}/index.tsx` | `useIdentityGuard` + `PageShell` + `import … from '../../pages/…'` | 3 页确为共用实现 → 改动进 weapp 产物，必须给中性证据（R4/R5） |
| 21 | `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx` | 唯一覆盖 `TechList` 的渲染夹具（卡片结构/CTA/截断） | 回归面：R6 跑、R5 证未改；**不得修它** |
| 22 | `docs/cases/h5-weapp-differences.md` | `grep -c A25` = 0（该机制差异由 #3369 单一 owner 登记） | 本单不重复登记（D10） |

**结论**：本单 = 3 个滚动容器各补 `data-testid` + 三项显式样式 + 1 个新 jsdom 用例文件 + 1 个证据 runner；
零后端、零接口、零文案、零字段增删、零 `pages-weapp/**` 改动、零根层/底栏/固定操作区改动。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS「前端流程可达性审计」首查项）

| 步骤 | 内容 |
|------|------|
| 1 谁能进 | 顾客（`customerToken()`，`isStaffRole()` 为假；员工进入 `/tech-list` 会重定向，见 `TechList.jsx:36-44`）。入口：H5 路由 `/tech-list` → 卡片「维修师详情」→ `/tech-detail?technician_id=…` → 「创建维修订单」→ `/repair-service-create?technician_id=…`；工作台 `/tech-repair-workbench`（RS-02 深链，也从 `/my-repairs` 维修服务 Tab 进） |
| 2 看到什么 | 列表：页首「维修」+「我的维修」+ 卡片（108px 头像/姓名/3 行 craft/4 行简介/通栏按钮）+ 底部导航；详情：H5 页首「‹ 维修师」+ 头像/姓名 + 专长与年限 + 详细介绍 + 底部固定「创建维修订单」；工作台：H5 页首「‹ 维修服务 · 维修师工作台」+ 列表范围/刷新 + 排序 + 六宫格看板 + 当前组卡片 |
| 3 能做什么（修前 H5） | 列表：**可**点首屏卡片 CTA；**✗** 靠后卡片随内容溢出容器、靠整页 document 滚动且页首/底栏一起滚走；详情：**✗** 长简介下内容与底部固定区错位（固定区 `bottom:0` 相对视口，页面被 document 拖动后与内容叠压）；工作台：**✗** 靠后卡片与其「填写报价/开始维修/完成修理」按钮随内容溢出容器 |
| 4 哪个控件完成 | 列表卡片 CTA `tech-detail-cta`（Button）；列表头部「我的维修」（`View onClick`）；详情底部「创建维修订单」（Button，`position:fixed`）；工作台页首 `‹`（`Text onClick`）+ `TechRepairSections` 行内 Button（`填写报价` 等） |
| 5 **它可见可点吗（目标端）** | **H5 修前：不可达/错位**（内部滚动容器无 `overflow`，容器被内容撑高、溢出到容器外，页面级 document 滚动替代容器滚动；页首与底栏随之滚走）。**修后**：容器自身可纵滚（`flex:1 1 0%` + `minHeight:0` + `overflowY:auto`），页首标题条/底栏/固定操作区留在容器外并保持固定，3 页的「末位交互控件」（列表最后一张卡 CTA / 详情固定「创建维修订单」/ 工作台当前组卡片按钮）可滚动到达并点击。**weapp**：原生 `ScrollView` 本来就滚，本单只给它同一个 inline 三件套（与 `pages-weapp/MyLeases.jsx:168` 同形），无行为变化（R4 证明共用页仍能被 weapp 壳渲染） |

> 判据取「控件可见可点 + 两端等价」，不看「构建通过」或「文案在产物里」。像素级几何观感走验收人力回执（D9）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/TechList.jsx:69/89/71-87/156-166/173-177`、
     `TechDetail.jsx:57/66/59-64/110-116`、`TechRepairWorkbench.jsx:20/29/22-27/30-32` + `components/TechRepairSections.jsx:286-292`；
  2. 平台事实：`frontend-mobile/src/taro-shim.js:5`（`ScrollView = 'div'`、`Button = 'button'`、`View = 'div'`、`Text = 'span'`）、
     `frontend-mobile/vite.config.mjs:21`（H5 alias）、`frontend-mobile/src/index.css` + `src/app.css`（无全局 `overflow`）；
  3. 规格：`docs/spec/ui/ui.md` §2.1a（`:121`，正例在 `:131`）、`docs/topics/frontpage.md:398`（`taro-shim` 把 `ScrollView` 映射为 `div`）；
  4. 同仓先例/反例：`pages/MyRepairs.jsx:327/335`、`pages/StaffOrders.jsx:143`、`pages/RepairWorkflow.jsx:170`、
     `pages/Detail.jsx:212`（`overflowY:'scroll'`）、`pages-weapp/MyLeases.jsx:168`、`pages-weapp/Profile.jsx:395`；
  5. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`；
     `include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`、
     模板夹具 `scripts/page-smoke/tech-list-3227.test.jsx`（`customerToken` + `installTechFetch` + `emit` token 写法）、
     `scripts/page-smoke/instrument-loss-2615.test.jsx`（同类内联 style 页面渲染写法）；
  6. 兄弟单已锁定口径：#3375 / #3376 的 Accepted Plan（同族 S3/S4，同一三件套 + 同一守卫函数 + 同一静态豁免写法）、#3369（A25 单一 owner + #3369 已定的 `flex:'1 1 0%'` 口径）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**
  1. `grep -c "flex: 1, minHeight: 0" frontend-mobile/src/pages/TechList.jsx frontend-mobile/src/pages/TechDetail.jsx frontend-mobile/src/pages/TechRepairWorkbench.jsx` → 每个文件 `1`（修前滚动容器无 `overflow`）；
  2. `grep -c "overflowY" frontend-mobile/src/pages/Tech{List,Detail,RepairWorkbench}.jsx` → 每个文件 `0`；
  3. `grep -rc "tech-list-scroll\|tech-detail-scroll\|tech-workbench-scroll" frontend-mobile/src` → 0（修前无这些 testid）；
  4. `grep -c "export const ScrollView = 'div'" frontend-mobile/src/taro-shim.js` = 1；`grep -c "'@tarojs/components'" frontend-mobile/vite.config.mjs` = 1；
  5. `git status --porcelain frontend-mobile/src/pages-weapp` 空（weapp 侧无未提交改动）；
  6. `test -f frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx` 且 `test ! -f frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx` 且 `test ! -f scripts/verify-3374.sh`；
  7. **R6 基线必须在 claim base（未改产品代码）上全绿**：
     `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/tech-list-3227.test.jsx` → 退出 0。
     若基线已红 → `PRECONDITION_FAIL`（不得把既有失败算进本单，也不得顺手改夹具）。
- **损坏输入拒绝规则（负例设计依据）**
  1. 只补 `overflowY` 不补 `minHeight:0` → 仍不滚（flex 子项 `min-height:auto`）→ `*_NO_MIN_HEIGHT_RED` 必须判 1；
  2. 只补 `minHeight:0`/`flex` 不补 `overflowY` → 仍不滚 → `*_NO_OVERFLOW_RED` 必须判 1；
  3. 把样式/testid 挂到根层（`:69`/`:57`/`:20`）而不是滚动容器 → 页首被一起卷走/末位控件归属错 → `*_LAST_ACTION_IN_SCROLL` / `*_HEADER_OUTSIDE` 判 0；
  4. 保留 `flex: 1` 不写 `1 1 0%` → `*_SCROLL_FLEX_BASIS_0` 判 0；
  5. 改页首标题条/底栏/固定操作区/卡片/文案/字段/顺序/`padding`，或删改 `scrollY` → R1–R3 结构断言与 R6 既有夹具判红；
  6. 触碰 `frontend-mobile/src/pages-weapp/**` → `WEAPP_FILES_CHANGED` 非 0（R5）；
  7. 修改既有夹具 `tech-list-3227.test.jsx` 以求通过 → `SMOKE_3227_MODIFIED` 非 0（R5）。
- **工具盲区（登记）**
  1. **jsdom 不做布局**：不能证明「滚动条出现」的像素事实。R1–R3 断言的是**可滚动所需的显式契约**（容器身份 / `overflowY:auto` /
     `flex-basis:0%` / `min-height:0`）+ **控件归属**（末位交互控件是该容器后代、页首/底栏在其外）+ **可点行为**（点击后路由/展开探针），
     并用每页两条等价容器负例证明守卫**可证伪**；几何观感由验收阶段人力回执承接（D9）。
  2. **shim 下 `Text` 是 `span`、`View` 是 `div`、`Button` 是 `button`**：`onClick` 挂在 React 合成事件上，DOM 无 `onclick` 属性 →
     「末位交互控件」用元素集合（`button, input, textarea, select, a`）按文档顺序取末位，不用 `[onclick]` 选择器；
     页首/底栏这类 `View onClick` 用**文本定位 + `scroll.contains(el)`** 判定归属。
  3. **`TechDetail` 的 `technician_id` 在 H5 读 `window.location.search`**（`:29-35`）：用例必须在 `render` 前
     `window.history.replaceState({}, '', '/tech-detail?technician_id=tech-1')`；`setup.js` 的 `beforeEach` 会把 URL 复位为 `/`，两条路径都要显式设置。
  4. **weapp 壳在 jsdom 下仍编译为 shim**：R4 只断言「壳能渲染出共用页的关键控件与滚动容器 testid」，不灌 weapp 风格输入、不跑 `build:weapp`
     （weapp 副本零改动，无需重建产物）。
  5. **vitest reporter 可能给 `console.log` 加前缀**：token 采集按「任意非空行内出现 `NAME=VALUE`」匹配，不锚定行首。
  6. 真机/H5 像素回执不在本单机器内产生（D9）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | H5 3 页内部滚动 | 容器无 `overflow` → 容器不滚，靠 document 滚 | **钉死**：`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'` | §0 第 1/2/6/7/10/11/14/15/16 条 |
| F2 | H5 页首标题条固定（不随内容滚走） | H5 上随 document 滚走 | **钉死**：标题条仍在滚动容器**外**（结构不动） | §0 第 3/8/12 条；§0.5 步骤 5 |
| F3 | 列表底栏（`BottomNav`/`BottomNavWeapp`）固定在容器下方 | 随 document 滚走 | **钉死**：仍在容器外，`active="service"` 与两条分支逐字保留 | §0 第 5 条 |
| F4 | 详情底部 `position:fixed`「创建维修订单」 | 随 document 滚走并压住内容 | **钉死**：仍是容器外最后一个交互控件且可点 | §0 第 9 条 |
| F5 | 3 页的末位交互控件可达可点 | 长内容时不可达 | **钉死**：列表最后一张卡 CTA 可点 → 详情；工作台卡片按钮可点 → 展开报价表单；详情固定 CTA 可点 → 创建页 | §0 第 4/9/13 条 |
| F6 | 根层 `height:'100vh'`、卡片/flex 结构、内容 `padding`（`12px 16px 96px` / `12px 16px 120px`） | 现状 | **逐字保持** | 最小变更 + Issue「禁止」段 |
| F7 | `scrollY` | 3 处 | **逐字保持**（R1–R3 不删不改） | Issue「禁止…删除或改写 `scrollY`」段 |
| F8 | 文案/字段/顺序/校验（`维修师详情`、`创建维修订单`、`维修服务 · 维修师工作台`） | 现状 | **逐字保持** | R1–R3 用这些文案当定位锚点 |
| F9 | weapp 副本 `pages-weapp/**` | 3 个薄壳 `import` 共用页 | **零改动** | §0 第 20 条；R5 |
| F10 | 既有夹具 `tech-list-3227.test.jsx`（#3227） | 5 组用例，断言行结构/CTA 目标/头像/简介截断 | **不改、不翻转**，R6 必须仍全绿 | §0 第 21 条 |

- **被翻转的既有断言：无。** 该夹具断言的是卡片布局与交互结果，本单只加容器 testid 与 inline 样式，不改任何文案/结构；
  `grep -rn 'tech-list-scroll\|tech-detail-scroll\|tech-workbench-scroll' frontend-mobile/scripts/page-smoke/` 修前 0 命中，
  新增用例文件是**新增**（`SMOKE_3374_ADDED=1`），不改写旧文件（`SMOKE_3227_MODIFIED=0`）。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/TechList.jsx:89`（列表滚动容器）**：

```jsx
<ScrollView data-testid="tech-list-scroll" scrollY
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

`scrollY`、头部（`:71-87`）、底部导航两条分支（`:173-177`）、卡片结构（`:105-167`）与内容 `padding`（`:90`）逐字保留。
验证：R1（`TECH_LIST_SCROLL_*` / `TECH_LIST_LAST_ACTION_*` / `TECH_LIST_HEADER_OUTSIDE` / `TECH_LIST_NAV_OUTSIDE`）。

**B2 `frontend-mobile/src/pages/TechDetail.jsx:66`（详情滚动容器）**：

```jsx
<ScrollView data-testid="tech-detail-scroll" scrollY
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

`scrollY`、H5 页首（`:59-64`）、`position:fixed` 底部区（`:110-116`，含 `btnPrimaryStyle` 与跳转目标）逐字保留。
验证：R2（`TECH_DETAIL_SCROLL_*` / `TECH_DETAIL_CTA_OUTSIDE` / `TECH_DETAIL_LAST_ACTION_OUTSIDE` / `TECH_DETAIL_CTA_CLICK_OK`）。

**B3 `frontend-mobile/src/pages/TechRepairWorkbench.jsx:29`（工作台滚动容器）**：

```jsx
<ScrollView data-testid="tech-workbench-scroll" scrollY
  style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}>
```

`scrollY`、H5 页首（`:22-27`）、`<TechRepairSections />`（`:31`）与内容 `padding`（`:30`）逐字保留。
验证：R3（`TECH_WORKBENCH_SCROLL_*` / `TECH_WORKBENCH_LAST_ACTION_*` / `TECH_WORKBENCH_HEADER_OUTSIDE`）。

**B4 无其他产品代码改动**：3 个根层、3 个页首标题条、列表底栏、详情固定操作区、卡片/文案/字段/顺序/`padding`、`pages-weapp/**`、
`components/`、`utils/`、`services/`、`platform/` **一律不动**。验证：R1–R3 结构断言 + R5 静态 diff。

**B5 新增 `frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx`**（jsdom 真实 `render(` + `fireEvent` + `screen`，不得修改既有夹具）：

- 公共设施（本文件内唯一判定，禁止各页各写一份）：
  - `isScrollableContainer(el)`：`getComputedStyle(el).overflowY === 'auto'` **且**（`el.style.flexBasis === '0%'` 或 `el.style.flex` 含 `1 1 0%`）**且** `parseFloat(el.style.minHeight || 'NaN') === 0` → 返回布尔，token 布尔转 `1/0`；
  - `INTERACTIVE = 'button, input, textarea, select, a'`；`lastInteractiveIn(scope)` 按文档顺序（`querySelectorAll` 返回序）取末位元素；
  - `insideScroll(el, scroll)` = `scroll.contains(el)`（`el` 为 null → false）；
  - `jsonResponse(data)` / 每用例独立 `vi.stubGlobal('fetch', …)`，`afterEach` 做 `cleanup()` + `vi.unstubAllGlobals()`；
  - `negativeContainers()`：用 `document.createElement('div')` 构造两个等价容器——(a) 只有 `flex:'1 1 0%'`（无 `overflowY`）、(b) 有 `overflowY:'auto'` 但无 `minHeight:0`——两者都必须被 `isScrollableContainer` 判假。
- 夹具（本文件自持）：
  - 列表：3 个维修师（`tech-1` 有图 2 条 experience、`tech-2` 无图 1 条、`tech-3` 无图 4 条），字段与 `tech-list-3227.test.jsx` 同形（`technician_id/name/avatar_thumb/experience/bio`）；`/common/repair-technicians` → `{list:3}`、`/common/repair-technicians/active-session-count` → `{count:1}`。
  - 详情：`tech-1`（`avatar`、`experience` 2 条、`bio` 纯文本，无 `<a>`）。
  - 工作台：`/repair-services?…status=pending_quote…` → 1 条（`{id:'rr-1', repair_code:'RS-3374-1', status:'pending_quote', user_name:'张三', created_at:'2026-12-01T02:00:00Z', description:'琴颈校正', photos:[], video_url:null}`），其余 5 个状态查询 → `{list:[]}`（六宫格其余组为空，`activeGroup` 自动落到 `pending_quote`）。
- **R1（describe `h5-scroll-3374: TechList`）**：`customerToken()`（`isStaffRole()` 为假）；`MemoryRouter initialEntries=['/tech-list']` + `/tech-detail` 探针路由渲染 `../../src/pages/TechList`；
  `await waitFor(() => expect(container.querySelectorAll('[data-testid="tech-card"]').length).toBe(3))`；
  `[data-testid="tech-list-scroll"]` 存在 → `TECH_LIST_SCROLL_PRESENT=1`；三属性 → `TECH_LIST_SCROLL_FLEX_BASIS_0=1` / `TECH_LIST_SCROLL_MIN_HEIGHT_0=1` / `TECH_LIST_SCROLL_OVERFLOW_AUTO=1`；
  `lastInteractiveIn(scroll)` 必须等于**最后一张卡**的 `[data-testid="tech-detail-cta"]` → `TECH_LIST_LAST_ACTION_IN_SCROLL=1`；点击它 → 路由探针 = `/tech-detail?technician_id=tech-3` → `TECH_LIST_LAST_ACTION_CLICK_OK=1`；
  头部「我的维修」不在容器内 → `TECH_LIST_HEADER_OUTSIDE=1`；底栏文本「首页」不在容器内 → `TECH_LIST_NAV_OUTSIDE=1`；
  `scroll.parentElement.style.height === '100vh'` 且该父层 `overflowY !== 'auto'` → `TECH_LIST_ROOT_BOUNDED=1`；两条等价容器负例 → `TECH_LIST_NO_OVERFLOW_RED=1` / `TECH_LIST_NO_MIN_HEIGHT_RED=1`。
- **R2（describe `h5-scroll-3374: TechDetail`）**：`window.history.replaceState({}, '', '/tech-detail?technician_id=tech-1')` 后渲染；
  `await screen.findByText('创建维修订单')`；`[data-testid="tech-detail-scroll"]` 三属性 → 4 个 token；
  CTA 是 `<button>` 且 `insideScroll(cta, scroll) === false` → `TECH_DETAIL_CTA_OUTSIDE=1`；
  `lastInteractiveIn(document.body)` === 该 CTA（容器外最后一个交互控件）→ `TECH_DETAIL_LAST_ACTION_OUTSIDE=1`；
  点击 CTA → 路由探针 = `/repair-service-create?technician_id=tech-1` → `TECH_DETAIL_CTA_CLICK_OK=1`；
  H5 页首 `‹` 不在容器内 → `TECH_DETAIL_HEADER_OUTSIDE=1`；两条负例。
- **R3（describe `h5-scroll-3374: TechRepairWorkbench`）**：`MemoryRouter initialEntries=['/tech-repair-workbench']` 渲染 `../../src/pages/TechRepairWorkbench`；
  `await screen.findByText('RS-3374-1', { exact: false })`（`编码 RS-3374-1`）；`[data-testid="tech-workbench-scroll"]` 三属性 → 4 个 token；
  `lastInteractiveIn(scroll)` 的文案必须是 `填写报价` → `TECH_WORKBENCH_LAST_ACTION_IN_SCROLL=1`；
  点击它 → `screen.findByText('提交报价')` 出现（报价面板展开）→ `TECH_WORKBENCH_LAST_ACTION_CLICK_OK=1`；
  页首 `‹` 不在容器内 → `TECH_WORKBENCH_HEADER_OUTSIDE=1`；两条负例。
- **R4（describe `h5-scroll-3374: weapp shells`）**：分别 `import` `../../src/pages-weapp/{tech-list,tech-detail,tech-repair-workbench}/index.tsx`（`MemoryRouter` + 同一 fetch stub；详情壳先设置 URL query），断言
  - 列表壳：`[data-testid="tech-list-scroll"]` 在场 + 至少 1 个 `[data-testid="tech-detail-cta"]` → `WEAPP_SHELL_LIST_RENDER=1`；
  - 详情壳：`[data-testid="tech-detail-scroll"]` 在场 + `创建维修订单` 文案在场 → `WEAPP_SHELL_DETAIL_RENDER=1`；
  - 工作台壳：`[data-testid="tech-workbench-scroll"]` 在场 + `RS-3374-1` 文案在场 → `WEAPP_SHELL_WORKBENCH_RENDER=1`。
- 输出：`process.stdout.write('TOKEN=VALUE\n')`（沿用 `tech-list-3227.test.jsx` 的 `emit` 写法；`console.log` 已被 setup mock）；vitest 退出码由 runner 采集。

**B6 新增 `scripts/verify-3374.sh`**：`r1`–`r7` 七个子命令；`source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3374`、
末行 `verify_lib_finish 3374`（自动按合同对账 token）；重命令（vitest / eslint）经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`
（#2651 单条重命令持锁，不包整批）；`r1`–`r4` 各跑单 describe `-t` 并采 `NAME=VALUE`，`r5` 静态 git 断言，`r6` 跑既有夹具，`r7` eslint。
Node 22：沿用 `scripts/verify-3227.sh` 的 `NODE22_BIN` 探测（Taro v4 不兼容 Node 24）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 维修师列表：滚动容器三件套 + 最后一张卡 CTA 为容器内末位控件且可点（跳详情）+ 头部/底栏在容器外 + 根层限高 + 两条自证伪负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/TechList.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx` | `bash scripts/verify-3374.sh r1` | 顾客 token；`/common/repair-technicians` → 3 个维修师；`active-session-count` → 1 | H5（jsdom，`@tarojs/components` → `taro-shim`，与生产 Vite alias 一致） | `TECH_LIST_SCROLL_PRESENT=1`、`TECH_LIST_SCROLL_FLEX_BASIS_0=1`、`TECH_LIST_SCROLL_MIN_HEIGHT_0=1`、`TECH_LIST_SCROLL_OVERFLOW_AUTO=1`、`TECH_LIST_LAST_ACTION_IN_SCROLL=1`、`TECH_LIST_LAST_ACTION_CLICK_OK=1`、`TECH_LIST_HEADER_OUTSIDE=1`、`TECH_LIST_NAV_OUTSIDE=1`、`TECH_LIST_ROOT_BOUNDED=1`、`TECH_LIST_NO_OVERFLOW_RED=1`、`TECH_LIST_NO_MIN_HEIGHT_RED=1`、`TECH_LIST_VITEST_EXIT=0` | R1（`docs/evidence/3374/R1-tech-list.txt`） |
| R2 维修师详情：滚动容器三件套 + 固定「创建维修订单」为容器外末位控件且可点（跳创建页）+ H5 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/TechDetail.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx` | `bash scripts/verify-3374.sh r2` | `?technician_id=tech-1`；`/common/repair-technicians/tech-1` → 含 `avatar/experience/bio` | H5（jsdom，同上） | `TECH_DETAIL_SCROLL_PRESENT=1`、`TECH_DETAIL_SCROLL_FLEX_BASIS_0=1`、`TECH_DETAIL_SCROLL_MIN_HEIGHT_0=1`、`TECH_DETAIL_SCROLL_OVERFLOW_AUTO=1`、`TECH_DETAIL_CTA_OUTSIDE=1`、`TECH_DETAIL_LAST_ACTION_OUTSIDE=1`、`TECH_DETAIL_CTA_CLICK_OK=1`、`TECH_DETAIL_HEADER_OUTSIDE=1`、`TECH_DETAIL_NO_OVERFLOW_RED=1`、`TECH_DETAIL_NO_MIN_HEIGHT_RED=1`、`TECH_DETAIL_VITEST_EXIT=0` | R2（`docs/evidence/3374/R2-tech-detail.txt`） |
| R3 维修师工作台：滚动容器三件套 + 卡片内「填写报价」为容器内末位控件且可点（展开报价面板）+ H5 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/TechRepairWorkbench.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx` | `bash scripts/verify-3374.sh r3` | `/repair-services?…status=pending_quote…` → 1 条待报价单；其余状态空 | H5（jsdom，同上） | `TECH_WORKBENCH_SCROLL_PRESENT=1`、`TECH_WORKBENCH_SCROLL_FLEX_BASIS_0=1`、`TECH_WORKBENCH_SCROLL_MIN_HEIGHT_0=1`、`TECH_WORKBENCH_SCROLL_OVERFLOW_AUTO=1`、`TECH_WORKBENCH_LAST_ACTION_IN_SCROLL=1`、`TECH_WORKBENCH_LAST_ACTION_CLICK_OK=1`、`TECH_WORKBENCH_HEADER_OUTSIDE=1`、`TECH_WORKBENCH_NO_OVERFLOW_RED=1`、`TECH_WORKBENCH_NO_MIN_HEIGHT_RED=1`、`TECH_WORKBENCH_VITEST_EXIT=0` | R3（`docs/evidence/3374/R3-tech-workbench.txt`） |
| R4 weapp 薄壳仍能渲染同一共用页（3 个薄壳 × 关键控件 / 滚动容器 testid 在场；jsdom `render(`） | `frontend-mobile/src/pages-weapp/tech-list/index.tsx`、`frontend-mobile/src/pages-weapp/tech-detail/index.tsx`、`frontend-mobile/src/pages-weapp/tech-repair-workbench/index.tsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx` | `bash scripts/verify-3374.sh r4` | 3 个薄壳各渲染一次（`MemoryRouter` + 同一 fetch stub） | weapp 壳（jsdom 下的 shim 渲染；`env.isMiniProgram` 为假） | `WEAPP_SHELL_LIST_RENDER=1`、`WEAPP_SHELL_DETAIL_RENDER=1`、`WEAPP_SHELL_WORKBENCH_RENDER=1`、`WEAPP_SHELL_VITEST_EXIT=0` | R4（`docs/evidence/3374/R4-weapp-shell.txt`） |
| R5 weapp 副本零改动 + 既有夹具零改写 + 新用例/runner 已新增（`evidence_type: static`，静态结构断言） | `frontend-mobile/src/pages-weapp/tech-list/index.tsx`、`frontend-mobile/src/pages-weapp/tech-detail/index.tsx`、`frontend-mobile/src/pages-weapp/tech-repair-workbench/index.tsx`、`frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx`、`scripts/verify-3374.sh` | `bash scripts/verify-3374.sh r5` | 修后 HEAD 相对 `git merge-base origin/develop HEAD` 的 diff | 静态（git diff，非 UI 行） | `WEAPP_FILES_CHANGED=0`、`SMOKE_3227_MODIFIED=0`、`SMOKE_3374_ADDED=1`、`VERIFY_SCRIPT_ADDED=1` | R5（`docs/evidence/3374/R5-neutral.txt`） |
| R6 既有 #3227 渲染夹具全绿（原文件未改，jsdom `render(` 套件单文件运行） | `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`、`frontend-mobile/vitest.config.js` | `bash scripts/verify-3374.sh r6` | 修后 HEAD；只跑该单文件（不跑全量 `npm run smoke`） | H5（jsdom，`render(` + `fireEvent` 断言行结构/CTA 目标/头像/简介截断） | `SMOKE3227_VITEST_EXIT=0` | R6（`docs/evidence/3374/R6-smoke-3227.txt`） |
| R7 变更产品文件 ESLint `no-undef` 0（`evidence_type: static`，静态断言） | `frontend-mobile/src/pages/TechList.jsx`、`frontend-mobile/src/pages/TechDetail.jsx`、`frontend-mobile/src/pages/TechRepairWorkbench.jsx` | `bash scripts/verify-3374.sh r7` | 修后 HEAD；`frontend-mobile` 下 eslint 只跑 3 个产品文件 | 静态 lint（非 UI 行） | `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`ESLINT_FILES=3` | R7（`docs/evidence/3374/R7-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3374.sh r1 > docs/evidence/3374/R1-tech-list.txt` | `docs/evidence/3374/R1-tech-list.txt` | exit 0；首行 provenance；含 `TECH_LIST_SCROLL_PRESENT=1`、`TECH_LIST_SCROLL_FLEX_BASIS_0=1`、`TECH_LIST_SCROLL_MIN_HEIGHT_0=1`、`TECH_LIST_SCROLL_OVERFLOW_AUTO=1`、`TECH_LIST_LAST_ACTION_IN_SCROLL=1`、`TECH_LIST_LAST_ACTION_CLICK_OK=1`、`TECH_LIST_HEADER_OUTSIDE=1`、`TECH_LIST_NAV_OUTSIDE=1`、`TECH_LIST_ROOT_BOUNDED=1`、`TECH_LIST_NO_OVERFLOW_RED=1`、`TECH_LIST_NO_MIN_HEIGHT_RED=1`、`TECH_LIST_VITEST_EXIT=0`；末行 `RESULT: PASS` | 12 个 token 全为期望值 | 容器缺 `overflowY` → `TECH_LIST_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `TECH_LIST_SCROLL_MIN_HEIGHT_0` 变 0；`flex:1` 未写成 `1 1 0%` → `TECH_LIST_SCROLL_FLEX_BASIS_0` 变 0；testid/样式挂到根层或卡片子容器 → `TECH_LIST_LAST_ACTION_IN_SCROLL` / `TECH_LIST_ROOT_BOUNDED` 变 0；头部或底栏被卷进容器 → `TECH_LIST_HEADER_OUTSIDE` / `TECH_LIST_NAV_OUTSIDE` 变 0；末位 CTA 点击不跳详情 → `TECH_LIST_LAST_ACTION_CLICK_OK` 变 0；守卫恒真 → 两条 `_RED` 变 0；vitest 失败 → `TECH_LIST_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3374.sh r2 > docs/evidence/3374/R2-tech-detail.txt` | `docs/evidence/3374/R2-tech-detail.txt` | exit 0；首行 provenance；含 `TECH_DETAIL_SCROLL_PRESENT=1`、`TECH_DETAIL_SCROLL_FLEX_BASIS_0=1`、`TECH_DETAIL_SCROLL_MIN_HEIGHT_0=1`、`TECH_DETAIL_SCROLL_OVERFLOW_AUTO=1`、`TECH_DETAIL_CTA_OUTSIDE=1`、`TECH_DETAIL_LAST_ACTION_OUTSIDE=1`、`TECH_DETAIL_CTA_CLICK_OK=1`、`TECH_DETAIL_HEADER_OUTSIDE=1`、`TECH_DETAIL_NO_OVERFLOW_RED=1`、`TECH_DETAIL_NO_MIN_HEIGHT_RED=1`、`TECH_DETAIL_VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 缺 `overflowY` → `TECH_DETAIL_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `TECH_DETAIL_SCROLL_MIN_HEIGHT_0` 变 0；把 CTA 移进滚动容器 → `TECH_DETAIL_CTA_OUTSIDE` / `TECH_DETAIL_LAST_ACTION_OUTSIDE` 变 0；CTA 点击目标错误 → `TECH_DETAIL_CTA_CLICK_OK` 变 0；H5 页首被卷进容器 → `TECH_DETAIL_HEADER_OUTSIDE` 变 0；守卫恒真 → 两条 `_RED` 变 0；vitest 失败 → `TECH_DETAIL_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3374.sh r3 > docs/evidence/3374/R3-tech-workbench.txt` | `docs/evidence/3374/R3-tech-workbench.txt` | exit 0；首行 provenance；含 `TECH_WORKBENCH_SCROLL_PRESENT=1`、`TECH_WORKBENCH_SCROLL_FLEX_BASIS_0=1`、`TECH_WORKBENCH_SCROLL_MIN_HEIGHT_0=1`、`TECH_WORKBENCH_SCROLL_OVERFLOW_AUTO=1`、`TECH_WORKBENCH_LAST_ACTION_IN_SCROLL=1`、`TECH_WORKBENCH_LAST_ACTION_CLICK_OK=1`、`TECH_WORKBENCH_HEADER_OUTSIDE=1`、`TECH_WORKBENCH_NO_OVERFLOW_RED=1`、`TECH_WORKBENCH_NO_MIN_HEIGHT_RED=1`、`TECH_WORKBENCH_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 缺 `overflowY` → `TECH_WORKBENCH_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `TECH_WORKBENCH_SCROLL_MIN_HEIGHT_0` 变 0；卡片按钮被移出容器（或容器内无按钮）→ `TECH_WORKBENCH_LAST_ACTION_IN_SCROLL` 变 0；点击不展开报价面板（无 `提交报价`）→ `TECH_WORKBENCH_LAST_ACTION_CLICK_OK` 变 0；H5 页首被卷进容器 → `TECH_WORKBENCH_HEADER_OUTSIDE` 变 0；守卫恒真 → 两条 `_RED` 变 0；vitest 失败 → `TECH_WORKBENCH_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3374.sh r4 > docs/evidence/3374/R4-weapp-shell.txt` | `docs/evidence/3374/R4-weapp-shell.txt` | exit 0；首行 provenance；含 `WEAPP_SHELL_LIST_RENDER=1`、`WEAPP_SHELL_DETAIL_RENDER=1`、`WEAPP_SHELL_WORKBENCH_RENDER=1`、`WEAPP_SHELL_VITEST_EXIT=0`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | 薄壳无法渲染共用页（关键控件或缺滚动容器 testid 缺失）→ 对应 `WEAPP_SHELL_*_RENDER` 变 0；薄壳 import 路径被改成 weapp 独立副本 → 同上；vitest 失败 → `WEAPP_SHELL_VITEST_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3374.sh r5 > docs/evidence/3374/R5-neutral.txt` | `docs/evidence/3374/R5-neutral.txt` | exit 0；首行 provenance；含 `WEAPP_FILES_CHANGED=0`、`SMOKE_3227_MODIFIED=0`、`SMOKE_3374_ADDED=1`、`VERIFY_SCRIPT_ADDED=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | fix range 触碰 `frontend-mobile/src/pages-weapp/**`（哪怕加同一行样式）→ `WEAPP_FILES_CHANGED` 大于 0；改写既有夹具 → `SMOKE_3227_MODIFIED` 大于 0；新用例未新增 → `SMOKE_3374_ADDED` 变 0；runner 未新增 → `VERIFY_SCRIPT_ADDED` 变 0 | dev |
| R6 | `bash scripts/verify-3374.sh r6 > docs/evidence/3374/R6-smoke-3227.txt` | `docs/evidence/3374/R6-smoke-3227.txt` | exit 0；首行 provenance；含 `SMOKE3227_VITEST_EXIT=0`；末行 `RESULT: PASS` | `SMOKE3227_VITEST_EXIT=0` | 改动页面结构/文案/testid 导致 #3227 夹具失败 → `SMOKE3227_VITEST_EXIT` 非 0（修前基线若已红则 `PRECONDITION_FAIL`，不得改夹具） | dev |
| R7 | `bash scripts/verify-3374.sh r7 > docs/evidence/3374/R7-eslint.txt` | `docs/evidence/3374/R7-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`ESLINT_FILES=3`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；漏 lint 某个改动文件 → `ESLINT_FILES` 小于 3 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | `localStorage.token = customerToken()`（`role=USER`，无 `oid`/`tid`）；3 个维修师（`tech-1/2/3`）；`/common/repair-technicians` → `{list:3}`、`active-session-count` → `{count:1}`；路由 `/tech-list`（`MemoryRouter`） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/h5-scroll-tech-3374.test.jsx -t 'h5-scroll-3374: TechList'`（包装于 `scripts/verify-3374.sh r1`） | `docs/evidence/3374/R1-tech-list.txt` | 出现 3 张 `tech-card`；`[data-testid="tech-list-scroll"]` 存在且 `flexBasis=0%` / `minHeight=0px` / computed `overflowY=auto`；容器内末位交互元素 = 最后一张卡的 `tech-detail-cta`，点击后路由探针 = `/tech-detail?technician_id=tech-3`；「我的维修」与底栏「首页」不在容器内；父层 `100vh` 且非滚动容器；两条等价容器被同一守卫判假 | 回退为无 `style` 的容器 → 4 个 `TECH_LIST_SCROLL_*` 失配；去掉 `minHeight:0` → `TECH_LIST_SCROLL_MIN_HEIGHT_0` 与 `TECH_LIST_NO_MIN_HEIGHT_RED` 失配；testid 挂到根层 → `TECH_LIST_LAST_ACTION_IN_SCROLL` / `TECH_LIST_ROOT_BOUNDED` 失配；底栏移进容器 → `TECH_LIST_NAV_OUTSIDE` 失配 |
| R2 | `window.history.replaceState({}, '', '/tech-detail?technician_id=tech-1')`；`/common/repair-technicians/tech-1` → `{technician_id:'tech-1', name:'张鸿波', avatar:'/uploads/media/z.jpg', experience:[2 条], bio:'<p>纯文本介绍</p>'}`；路由 `/tech-detail` | `npx vitest run … -t 'h5-scroll-3374: TechDetail'`（包装于 `scripts/verify-3374.sh r2`） | `docs/evidence/3374/R2-tech-detail.txt` | 出现「创建维修订单」；`[data-testid="tech-detail-scroll"]` 三属性成立；CTA 是 `button` 且不在容器内；`document.body` 末位交互元素 === 该 CTA；点击后路由探针 = `/repair-service-create?technician_id=tech-1`；H5 页首 `‹` 在容器外；两条负例判假 | 缺 `overflowY` → `TECH_DETAIL_SCROLL_OVERFLOW_AUTO` 与 `TECH_DETAIL_NO_OVERFLOW_RED` 失配；把底部固定区放进 `ScrollView` 内 → `TECH_DETAIL_CTA_OUTSIDE` / `TECH_DETAIL_LAST_ACTION_OUTSIDE` 失配；改跳转目标 → `TECH_DETAIL_CTA_CLICK_OK` 失配 |
| R3 | 路由 `/tech-repair-workbench`；`/repair-services?…status=pending_quote…` → 1 条（`RS-3374-1`，`pending_quote`），其余状态 → `{list:[]}`；`/site-members/me` → 空角色 | `npx vitest run … -t 'h5-scroll-3374: TechRepairWorkbench'`（包装于 `scripts/verify-3374.sh r3`） | `docs/evidence/3374/R3-tech-workbench.txt` | 出现 `编码 RS-3374-1`；`[data-testid="tech-workbench-scroll"]` 三属性成立；容器内末位交互元素文案 = `填写报价`；点击后出现 `提交报价`；页首 `‹` 在容器外；两条负例判假 | 样式写到根层 → `TECH_WORKBENCH_LAST_ACTION_IN_SCROLL` / `TECH_WORKBENCH_HEADER_OUTSIDE` 失配；面板不展开 → `TECH_WORKBENCH_LAST_ACTION_CLICK_OK` 失配；守卫恒真 → 两条 `_RED` 变 0 |
| R4 | 3 个 weapp 薄壳；同一 fetch stub；`MemoryRouter`；详情壳先设置 URL query | `npx vitest run … -t 'h5-scroll-3374: weapp shells'`（包装于 `scripts/verify-3374.sh r4`） | `docs/evidence/3374/R4-weapp-shell.txt` | 每个薄壳渲染出共用页关键控件（`tech-detail-cta` / `创建维修订单` / `RS-3374-1`）与对应滚动容器 testid（`tech-list-scroll` / `tech-detail-scroll` / `tech-workbench-scroll`） | 薄壳改指向 weapp 独立副本或渲染失败 → 对应 `WEAPP_SHELL_*_RENDER` 变 0 |
| R5 | 修后 HEAD；`BASE=$(git merge-base origin/develop HEAD)` | `bash scripts/verify-3374.sh r5` | `docs/evidence/3374/R5-neutral.txt` | `git diff --name-only BASE..HEAD -- frontend-mobile/src/pages-weapp` 计数 0；同一区间对 `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx` 计数 0；新用例与新 runner 在 `git diff --name-status BASE..HEAD` 中为 `A` | 触碰 weapp 副本 → `WEAPP_FILES_CHANGED` 非 0；改写既有夹具 → `SMOKE_3227_MODIFIED` 非 0 |
| R6 | 修后 HEAD；单文件 `tech-list-3227.test.jsx` | `bash scripts/verify-3374.sh r6` | `docs/evidence/3374/R6-smoke-3227.txt` | vitest 退出 0（5 组既有用例全绿） | 页面结构/文案被改 → 夹具断言失败（exit 非 0）；改夹具求绿 → 被 R5 拦下 |
| R7 | 修后 3 个产品文件；`frontend-mobile/eslint.config.mjs`（`no-undef: error`） | `bash scripts/verify-3374.sh r7` | `docs/evidence/3374/R7-eslint.txt` | `npx eslint` 退出 0；输出中 `no-undef` 计数 0；参与 lint 的文件数 3 | 引入未定义变量 → `no-undef` 计数大于 0 且退出非 0；`ESLINT_FILES` 小于 3 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3374`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑，`docs/evidence/3374/` 自身不计入 dirty）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3374` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：3 页的滚动契约 + 控件归属 + 可点行为只由 R1–R3 承担（jsdom `render(` / `fireEvent` / `screen`）；weapp 中性只由 R4（壳渲染）+ R5（静态 diff）承担；既有夹具回归只由 R6 承担；lint 只由 R7 承担。禁止用「构建通过」「源码 grep 到 `overflowY`」替代 R1–R3。
- **用户面语义**：R1–R4 断言对象是用户可见文案/控件（`维修师详情` / `创建维修订单` / `维修服务 · 维修师工作台` / `填写报价` / `提交报价` / `编码 RS-3374-1`）与其可点行为/归属，不是样式拼写本身（样式只作为**可滚动所需契约**的结构证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上落地 B5 用例并跑一次，保存失败日志到 `tmp/red-green-3374.log`（本地复核物，不入证据），确认 `*_SCROLL_*` token 缺席或为 0；再落地 B1–B3 后重跑取得全绿。每页两条负例（`*_NO_OVERFLOW_RED` / `*_NO_MIN_HEIGHT_RED`）作为常驻可证伪守卫。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3374/R1-tech-list.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/R2-tech-detail.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/R3-tech-workbench.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/R4-weapp-shell.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/R5-neutral.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/R6-smoke-3227.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/R7-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3374/pre-ready-3374.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3374/evidence.json`：`schema_version=1`、`issue=3374`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（容器契约 / 末位控件归属 / 点击跳转 / 头部与底栏归属 / 两条等价容器负例） |
| R2 | render | 同上（固定 CTA 归属 + 跳转探针 + 两条负例） |
| R3 | render | 同上（容器内末位按钮 + 展开面板探针 + 两条负例） |
| R4 | render | 同上（3 个 weapp 薄壳渲染共用页，`render(` 断言关键控件与容器 testid 在场） |
| R5 | static | git diff 静态断言（weapp 目录零改动 + 既有夹具零改写 + 新用例/runner 已新增）——非 UI 行，Owner 豁免见 D7 |
| R6 | render | 既有 #3227 渲染夹具单文件运行（`render(` + `fireEvent`），断言退出 0 |
| R7 | static | eslint 静态断言（`no-undef` = 0）——非 UI 行，Owner 豁免见 D7 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定**：3 页 H5 的可滚动性由滚动容器上的三项显式契约表达（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`），三者缺一判红；不依赖任何全局 CSS、不依赖 `taro-shim` 变更 | Architect（平台事实 §0 第 14/15/16 条） |
| D2 | **不改页面结构**：3 个根层 `height:'100vh'`、3 个页首标题条、列表底栏、详情固定操作区、卡片结构、内容 `padding`、文案、字段、顺序全部保持；本单只补 `data-testid` + `style` | 最小变更 + Issue「禁止」段 + `ui.md:121`（§2.1a） |
| D3 | **保留 `scrollY`**：3 处 `scrollY` 逐字保留；H5 shim 虽忽略它，但它是 weapp 语义的一部分，删除/改写属未授权变更 | Issue「禁止…删除或改写 `scrollY` / `showScrollbar`」 |
| D4 | **weapp 副本零改动**：`frontend-mobile/src/pages-weapp/**` 不得出现在 fix range（R5）；3 个薄壳只在 R4 里被**读取渲染**，不产生任何 diff | §0 第 20 条；R4/R5 断言 |
| D5 | **不动相邻缺陷**：其它同族子单（#3373 / #3375 / #3376 / #3377）与 `Checkout.jsx:1137`（#3369）一律不改；根层 `100vh → 100dvh`、布局重构**不做** | Issue「不属本单」段 + #3370 分诊表 |
| D6 | **不跑全量套件**：本单只跑 R1–R7 行级命令；全量 `npm run smoke`、`npm run build:h5`、`npm run build:weapp`、`go test ./...` 由 Gate-Board #2450 批次承担（weapp 副本零改动，无需重建产物） | #2651 吞吐规则 |
| D7 | **UI static exemption（Owner 豁免）**：R5/R7 为静态证据行（git diff / eslint），不适用 `render(` 形状要求；R1–R4/R6 仍是行为级证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D8 | `historical_baseline` = 修前「滚动容器无 `overflow` 契约、`flex:1` 无 basis」；`target_semantics` = 修后「三项显式滚动契约」。本单**只允许** target 口径进入断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D9 | **几何观感走人力回执**：H5 浏览器的「能滚到并点」像素级确认在验收阶段由 Owner 复核（`/review` 收口时经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不在本单造跟踪 Issue，也不以「jsdom 不报错」冒充像素证据 | §1 工具盲区第 1/6 条 |
| D10 | **H5/weapp 差异登记单一 owner**：H5「需显式 `overflowY`、weapp 原生滚动」这一机制差异由 **#3369 的 Accepted Plan 以 A25 条目登记**（`docs/cases/h5-weapp-differences.md`）；本单**不重复登记**（避免同义条目双写），仅在 `## Out of Scope` 明确引用 | AGENTS「H5 ↔ weapp 强制同步要求」+ 单 owner 原则 |

### 11. Out of Scope

- 同族其它子单：S1 购物车 / 我的 → **#3373**；S3 乐器报损 3 页 → **#3375**；S4 我的租赁 / 搜索 / 维修报价 / 维修工单详情 → **#3376**；S5 会员中心 / 注册 / 发票 → **#3377**。本单不改。
- `frontend-mobile/src/pages/Checkout.jsx:1137` 批量结算滚动容器：归 **#3369**，本单不改（**排除**）。
- 根层 `100vh` 改 `100dvh`、固定底栏方案替换、布局重构：**不做**。
- 字段/文案/校验/提交链路/照片上传/`TechRepairSections` 业务逻辑：**不做**。
- `TechList` 角色互斥（`isStaffRole()` 重定向）、`BottomNav`/`BottomNavWeapp` 的 tab 构造：**不做**。
- weapp 原生端的滚动表现改造（例如给 `pages-weapp/**` 补样式）：**不做**（本单是 H5 缺陷族，weapp 原生 `scroll-view` 自带滚动）。
- 真机/H5 像素截图回执：由验收阶段人力清单承接（D9），不另开跟踪 Issue。
- `docs/cases/h5-weapp-differences.md` 的 A25 差异登记：由 **#3369** 单一 owner 落地（D10），本单不重复登记。
- `TechDetail` / `TechRepairWorkbench` 目前无既有渲染用例：本单新增用例覆盖（**排除**「为它们补业务级用例」的更大范围，只覆盖滚动契约与末位控件归属）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/TechList.jsx`（B1：滚动容器 `data-testid="tech-list-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/TechDetail.jsx`（B2：滚动容器 `data-testid="tech-detail-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/TechRepairWorkbench.jsx`（B3：滚动容器 `data-testid="tech-workbench-scroll"` + `style` 三件套）
- `frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx`（新增：R1–R4 用例 + 每页两条负例）
- `scripts/verify-3374.sh`（新增：`r1`–`r7` 证据生成器，source `scripts/verify-lib.sh`）
- `frontend-mobile/src/pages-weapp/tech-list/index.tsx`（**零改动**：R4 渲染对象，不产生 diff）
- `frontend-mobile/src/pages-weapp/tech-detail/index.tsx`（**零改动**：R4 渲染对象，不产生 diff）
- `frontend-mobile/src/pages-weapp/tech-repair-workbench/index.tsx`（**零改动**：R4 渲染对象，不产生 diff）
- `frontend-mobile/scripts/page-smoke/tech-list-3227.test.jsx`（**零改动**：R5/R6 断言对象）
- `frontend-mobile/vitest.config.js`（**零改动**：R1–R6 的 jsdom 配置，不产生 diff）
- `docs/evidence/3374/plan.md`（本计划存档）
- `docs/evidence/3374/R1-tech-list.txt`
- `docs/evidence/3374/R2-tech-detail.txt`
- `docs/evidence/3374/R3-tech-workbench.txt`
- `docs/evidence/3374/R4-weapp-shell.txt`
- `docs/evidence/3374/R5-neutral.txt`
- `docs/evidence/3374/R6-smoke-3227.txt`
- `docs/evidence/3374/R7-eslint.txt`
- `docs/evidence/3374/evidence.json`
- `docs/evidence/3374/changed-files.txt`
- `docs/evidence/3374/work-summary.md`
- `docs/evidence/3374/pre-ready-3374.json`

### Workload

- Size: S
- Basis: 3 个产品文件各一行 inline 样式 + 1 个新增 jsdom 用例文件 + 1 个证据 runner；7 条证据行（4 render + 1 static diff + 1 既有夹具回归 + 1 eslint）；无后端、无 migration、无 API 契约、无 weapp 构建
- Confidence: high（缺陷可静态定位到 3 个滚动容器；平台链路 `vite build → taro-shim` 与「无全局 `overflow`」均已核对；同仓先例 #3369/#3375/#3376 与 `docs/topics/frontpage.md:398` 一致）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.1a（`:131`） | 已含「`min-h-0` 防止 flex-1 溢出」正例：`ScrollView 加 flex-1 min-h-0 overflow-y-auto` | **不改**（本单是**对齐**该既有口径） | 规格已定义目标行为；缺陷是 3 个页面未遵守，不需要新规格 |
| `docs/cases/h5-weapp-differences.md` §2 | #3369 的 Accepted Plan 以 A25 条目登记「H5 需显式 `overflowY`、weapp 原生滚动」 | **不改**（单一 owner = #3369，D10） | 避免同一机制差异双写同义条目；本单两端**用户可见结果等价**（都能滚到并操作），未引入新的两端功能差异，不属于「静默引入差异」 |

## Bug Reflection Matrix

| 症状 | 触发 | 根因 | 测试盲区 | 同类路径 | 修复层 | 红绿 | 预防 |
|------|------|------|----------|----------|--------|------|------|
| H5 上维修师列表靠后的卡片随内容溢出容器，页首/底栏一起滚走 | 打开 `/tech-list`，卡片数超过一屏 | 根层 `100vh` 固定视口 + 纵向滚动容器无 `overflow` 契约（H5 shim 的 `ScrollView` = `div`） | 3 页没有「容器可滚 + 末位控件可达 + 页首/底栏归属」断言；#3227 夹具只断言卡片内容与 CTA 目标 | 同族 10+ 个 `100vh`/`h-screen` + `ScrollView` 页面（#3370 分诊表） | 滚动容器 inline 三件套（`flex`/`minHeight`/`overflowY`） | 修前：新用例 `TECH_LIST_SCROLL_*` token 缺席/为 0（`tmp/red-green-3374.log`）；修后全 1 | 新增渲染用例常驻 + 收进 #3370 族册，后续页面按 §2.1a 写容器 |
| H5 详情页底部固定「创建维修订单」与内容叠压/错位 | 打开 `/tech-detail`，简介较长 | 同上（容器不滚 → 退化为 document 滚动，`position:fixed` 参照视口） | 无「固定 CTA 在容器外且是文档末位交互控件」断言 | `pages/ReturnConfirm` 等固定底栏页面 | 同上（`tech-detail-scroll`） | 修前 `TECH_DETAIL_CTA_OUTSIDE` / `TECH_DETAIL_LAST_ACTION_OUTSIDE` 0；修后 1 + 跳转探针命中 | R2 断言「文档末位交互元素 === CTA 且不在容器内」而非「按钮存在」 |
| H5 工作台靠后卡片的「填写报价/开始维修/完成修理」不可达 | 打开 `/tech-repair-workbench`，当前组多条 | 同上 | 无既有用例 | `MyRepairs` 内联同一组件（已带契约的页面） | 同上（`tech-workbench-scroll`） | 修前 `TECH_WORKBENCH_LAST_ACTION_IN_SCROLL` 0；修后 1 + 展开面板探针命中 | R3 同时断言三轴 + 容器内末位按钮可点 |
| 「只加 `overflowY` 不滚」的假修复 | 照抄 Tailwind `overflow-y-auto` 但漏 `minHeight` | flex 子项默认 `min-height:auto` | 若无负例，单测会「看着绿」 | 任何 `flex-1` + `overflow` 组合 | 守卫三轴 AND | `*_NO_MIN_HEIGHT_RED=1` 证明守卫可证伪 | 计划强制每页两条负例 |
| 「把样式写到根层」的假修复 | 认为根层 `100vh` 加 `overflow` 即可 | 根层不是滚动容器；加 `overflow` 会把页首一起卷走 | 只断言「有 overflow」会放过 | 同族页面 | 断言 testid 命中滚动容器 + 页首/底栏在容器外 | `*_HEADER_OUTSIDE` / `TECH_LIST_NAV_OUTSIDE` / `*_LAST_ACTION_IN_SCROLL` 在错位时变 0 | 计划把「归属」写成独立 token |
| weapp 被误伤（共用页加样式导致原生端漂移） | 直接改 `pages-weapp/**` 或加 weapp 不支持的属性 | 两端实现漂移 | 无 weapp 断言 | `pages-weapp/tech-*` 3 个薄壳 | 零改动 + diff 断言 + 壳渲染 | `WEAPP_FILES_CHANGED=0` / `WEAPP_SHELL_*_RENDER=1` | R4/R5 把 weapp 中性变成合同 token |

### Dependencies

- none

*Model: DeepSeek V4.1 Flash 1017*

