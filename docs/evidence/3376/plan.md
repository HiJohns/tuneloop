## Accepted Plan (Rev 1) — #3376 [Sub-task of #3370] S4 我的租赁 / 搜索 / 维修报价 / 维修工单详情：h-screen 根层 + ScrollView 缺 overflow

Issue: #3376 — [Sub-task of #3370] S4 我的租赁 / 搜索 / 维修报价 / 维修工单详情：h-screen 根层 + ScrollView 缺 overflow
Checks-Index: v1
Parent: #3370
Tags: bug, code:frontend, scope:mobile, sub-task

> **Architect 裁定摘要（只读核对 `origin/develop @ 63ea04f94`；Issue 基线 `54cdf0168` 与当前基线之间这 4 个文件 + `taro-shim.js` + `pages-weapp/MyLeases.jsx` 的 `git diff --stat` 为空，行号未漂移）**
>
> 1. **缺陷机制唯一、已定案**：H5 生产链路是 Vite（`Makefile:36` / `Makefile:201` → `npm run build`），`frontend-mobile/vite.config.mjs:21` 把 `@tarojs/components` alias 到 `src/taro-shim.js`，其中 `ScrollView = 'div'`（`src/taro-shim.js:5`）→ `scrollY` / `showScrollbar` / `onScrollToLower` 全部失效。这 4 页根层是 `h-screen`（`height:100vh`）flex 列且**不裁剪**，纵向滚动容器自身又没有 `overflow` 契约 → H5 上容器不滚、内容溢出，只能靠整页（document）滚动，`h-screen` 布局意图失效，页首/Tab 随内容滚走；weapp 原生 `ScrollView` 在容器内滚动（页首固定）→ **两端行为不等价**。
> 2. **修法唯一（Issue 已锚定，不得发明新机制）**：只在**纵向滚动容器**补 `data-testid` + inline 四件套 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'` + `WebkitOverflowScrolling: 'touch'`；`className` 逐字保留，`scrollY` / `onScrollToLower` / `lowerThreshold` / `enableBackToTop` 一律保留。
> 3. **`minHeight: 0` 不可省**（与 #3369 同一口径）：flex 列子项默认 `min-height: auto`，只加 `overflowY` 仍会被内容撑高而不滚。因此负例必须覆盖「缺 `overflowY`」与「缺 `minHeight`」两个轴，守卫不得恒真。
> 4. **不碰根层与结构**：`h-screen` 根层、页首标题条、主 Tab、子筛选横向 `ScrollView`（`MyLeases.jsx:177`）、`maxWidth:480`、`padding`、文案、字段、顺序一律不动。Issue 明确排除：`onScrollToLower` 在 H5 不触发属 **#3372**；横向 `scrollX` 不滚属 #3372 判断；`Checkout.jsx:1137` 属 **#3369**。
> 5. **weapp 副本零改动**：`frontend-mobile/src/pages-weapp/**` 全程不得出现在 fix range 内；`pages-weapp/MyLeases.jsx:168` 已是正确形态（三件套已写），**不要动**。
> 6. **与既有规格同向**：`docs/spec/ui/ui.md:131`（§2.1a 表「`min-h-0` 防止 flex-1 溢出」正例 `ScrollView 加 flex-1 min-h-0 overflow-y-auto`）已定义目标口径；本单是**对齐**该规格，不改规格 → 无 Core Update。

### 0. 现状判定（逐条，`origin/develop` @ `63ea04f94`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/MyLeases.jsx:153` | 根层 `<View className="flex flex-col h-screen">`（不裁剪、固定视口高） | 成因：页面级滚动被限定在一屏高 |
| 2 | `frontend-mobile/src/pages/MyLeases.jsx:193` | `<ScrollView scrollY className="flex-1 min-h-0" onScrollToLower={…} lowerThreshold={50} enableBackToTop>`，**无 `style`、无 `overflow`** | 主缺陷：H5 下即 `div`，`flex-1` 只 grow 不裁切 → 不滚 |
| 3 | `frontend-mobile/src/pages/MyLeases.jsx:154-159` | 页首返回 + 「我的租赁」标题条 | 必须在滚动容器**外**（H5 页首固定意图） |
| 4 | `frontend-mobile/src/pages/MyLeases.jsx:162-174` | 主 Tab（进行中 / 已完成）`Button` | 必须在容器**外**；**不改** |
| 5 | `frontend-mobile/src/pages/MyLeases.jsx:177` | 子筛选横向 `<ScrollView scrollX …>` | 不在本单（横向滚动归 #3372 判断）；**不改** |
| 6 | `frontend-mobile/src/pages/MyLeases.jsx:265-326` | 卡片操作区：支付 / 确认收货 / 归还 / 接收 / 发货 / 取消订单 | 修后「归还」（顾客 + `in_lease`）必须是容器内 DOM 顺序最后一个可点控件 |
| 7 | `frontend-mobile/src/pages/Search.jsx:42` | 根层 `<View className="h-screen flex flex-col">` | 成因同上 |
| 8 | `frontend-mobile/src/pages/Search.jsx:56` | `<ScrollView className="flex-1">`（**既无 `minHeight:0` 也无 `overflowY`**，也没有 `scrollY`） | 主缺陷；`className` 与现有 props 逐字保留，本单**不新增 `scrollY`**（H5 shim 忽略；weapp 用独立副本） |
| 9 | `frontend-mobile/src/pages/Search.jsx:43-54` | 页首：返回图标 + 搜索输入框 + 「搜索」 | 必须在容器**外** |
| 10 | `frontend-mobile/src/pages/Search.jsx:60-63` | 历史搜索项（`Text onClick`） | 修后最后一项历史搜索项必须是容器后代且可点 |
| 11 | `frontend-mobile/src/pages/RepairQuote.jsx:76` | 根层 `<View style={{backgroundColor:'#FDFBF7'}} className="flex flex-col h-screen">` | 成因同上 |
| 12 | `frontend-mobile/src/pages/RepairQuote.jsx:85` | `<ScrollView scrollY className="flex-1 px-4 min-h-0">` → **缺 `overflowY`** | 主缺陷；`className` 逐字保留 |
| 13 | `frontend-mobile/src/pages/RepairQuote.jsx:78-83` | `{!env.isMiniProgram && …}` 手写页首「维修报价」（H5 专有） | 必须在容器**外** |
| 14 | `frontend-mobile/src/pages/RepairQuote.jsx:137-142` | `status === 'pending_payment'` → 「确认支付」`Button`（容器内最后一个可点控件） | 修后必须是容器后代且可点 |
| 15 | `frontend-mobile/src/pages/RepairRequestDetail.jsx:298` | 根层 `<View style={{backgroundColor, maxWidth:480, margin:'0 auto'}} className="flex flex-col h-screen">` | 成因同上 |
| 16 | `frontend-mobile/src/pages/RepairRequestDetail.jsx:307` | `<ScrollView scrollY className="flex-1 px-4 min-h-0">` → **缺 `overflowY`** | 主缺陷；`className` 逐字保留 |
| 17 | `frontend-mobile/src/pages/RepairRequestDetail.jsx:300-305` | `{!env.isMiniProgram && …}` 手写页首「维修工单详情」 | 必须在容器**外** |
| 18 | `frontend-mobile/src/pages/RepairRequestDetail.jsx:571-580` | `status === 'pending_payment' && isCustomer` → 「去支付」`Button`（该状态下容器内最后一个操作按钮） | 修后必须是容器后代且可点 |
| 19 | `frontend-mobile/src/taro-shim.js:5` / `vite.config.mjs:21` | `ScrollView = 'div'` / `@tarojs/components` → shim | 平台事实（H5 无原生滚动能力） |
| 20 | `frontend-mobile/src/index.css` / `src/app.css` | `grep -n overflow` 0 命中 | 无全局兜底 → 第 2/8/12/16 条无处补偿 |
| 21 | `frontend-mobile/src/pages-weapp/MyLeases.jsx:168` | `<ScrollView scrollY style={{ flex:'1 1 0%', paddingBottom:72, minHeight:0, overflowY:'auto', overflowX:'hidden', width:'100%' }}>` | **先例**：三件套在原生 `ScrollView` 上中性；`paddingBottom/overflowX` 是 weapp 专有，本单不复制 |
| 22 | `frontend-mobile/src/pages-weapp/my-leases/index.tsx` | `import MyLeases from '../MyLeases'` → `pages-weapp/MyLeases.jsx` | `pages/MyLeases.jsx` = **H5 专有** |
| 23 | `frontend-mobile/src/pages-weapp/repair-quote/index.tsx` / `repair-request/index.tsx` | `import … from '../../pages/RepairQuote'` / `'../../pages/RepairRequestDetail'` | 这两页 **H5 / weapp 共用** → inline 样式会同时作用在原生 `ScrollView`（中性，同第 21 条） |
| 24 | `frontend-mobile/src/pages-weapp/search/index.tsx:3` | `import Search from './Search'` → `pages-weapp/search/Search.jsx`（独立副本） | **Issue 正文「H5 / weapp 共用」为误记**：`pages/Search.jsx` 实为 H5 专有；修正见 §1，不影响修法 |
| 25 | `frontend-mobile/scripts/page-smoke/`（62 个 `*.test.jsx`） | `grep -rl 'MyLeases\|RepairQuote\|RepairRequestDetail'` 输出为空 | 这 4 页**无**既有 page-smoke 用例 → 本单新增渲染用例，不改写任何既有用例 |
| 26 | `docs/spec/ui/ui.md:131`（§2.1a） | 表行「`min-h-0` 防止 flex-1 溢出」正例 = `ScrollView 加 flex-1 min-h-0 overflow-y-auto` | 目标口径已存在 → 本单是对齐，**无 Core Update** |
| 27 | `docs/topics/frontpage.md:398` | 「`taro-shim.js` 把 `ScrollView` 映射为 `div`，H5 下该 prop 失效」 | 同仓先例，口径一致 |

**结论**：本单 = 4 个滚动容器各一行 inline 样式 + `data-testid`，外加 1 个 jsdom 渲染用例文件、1 个证据 runner、6 条证据行；**零后端、零接口、零文案、零字段增删、零根层改动、零 weapp 副本改动**。

### 0.5 前端流程可达性沙盘（角色 × 状态，AGENTS「流程可达性审计」首查项）

| 页面 | 1 谁能进 | 2 看到什么 | 3 能做什么（修前 → 修后） | 4 哪个控件完成 | 5 修前可见可点吗（H5） |
|------|----------|------------|----------------------------|----------------|--------------------------|
| 我的租赁 `/my-leases` | 顾客（`role=USER`）与员工（`role≠USER`）；H5 路由 `App-H5.jsx:288`（`ProtectedRoute`） | 页首「我的租赁」+ 主 Tab（进行中/已完成）+ 子筛选条 + 租约卡片列表 | 浏览列表；支付 / 确认收货 / **归还** / 接收 / 发货 / 取消订单 → 修前列表在固定高容器内**不滚**，第二屏卡片与操作不可达 → 修后可滚，操作可达 | 卡片操作区 `Button`（`MyLeases.jsx:269-318`） | **修前不可达**；修后「归还」为容器内最后一个可点控件 |
| 乐器搜索 `/search` | 顾客/员工；H5 路由 `App-H5.jsx:276`（`requireAuth={false}`） | 页首搜索输入 + 「搜索」+ 历史搜索 + 结果卡 | 输入搜索词、点「搜索」、点历史项重搜、点结果进详情 → 修前历史/结果超出视口**不可达** → 修后可滚 | 输入框（`:45`）、「搜索」`Text`（`:53`）、历史项 `Text`（`:61`）、结果卡（`:69`） | **修前不可达**；修后最后一项历史搜索项可点 |
| 维修报价 `/repair-quote?request_id=` | 顾客；H5 路由 `App-H5.jsx:321` | 页首「维修报价」+ 费用明细卡 +（`pending_payment`）「确认支付」 | 查看费用明细、确认支付 → 修前费用明细/支付按钮在固定高容器内不可达 → 修后可滚 | 「确认支付」`Button`（`RepairQuote.jsx:138`） | **修前不可达**；修后「确认支付」为容器内最后一个可点控件 |
| 维修工单详情 `/repair-request?request_id=` | 顾客 / 网点员工 / 维修师傅；H5 路由 `App-H5.jsx:320` | 页首「维修工单详情」+ 工单信息 + 记录 + 报价 + 状态操作面板 | 查看信息；随状态：去支付 / 提交发货 / 确认收货 / 发回物流 / 转出处理 → 修前长页面内容不可达 → 修后可滚 | 状态面板末位 `Button`（`pending_payment` 为「去支付」`:575`） | **修前不可达**；修后「去支付」为容器内最后一个可点控件 |

> 判据取「控件可见可点」（AGENTS 前端流程可达性审计），不看「构建通过」或「文案在产物里」。jsdom 不做布局，本单证明的是**可滚动所需的显式契约** + **控件在容器内/外与可点行为**；像素观感由验收阶段人力回执承接（Decision Lock D9）。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 缺陷面：`frontend-mobile/src/pages/MyLeases.jsx:153/193`、`frontend-mobile/src/pages/Search.jsx:42/56`、`frontend-mobile/src/pages/RepairQuote.jsx:76/85`、`frontend-mobile/src/pages/RepairRequestDetail.jsx:298/307`；
  2. 平台事实：`frontend-mobile/src/taro-shim.js:5`（`ScrollView = 'div'`）、`frontend-mobile/vite.config.mjs:21`（H5 alias）、`frontend-mobile/src/index.css` + `src/app.css`（`grep -n overflow` 0 命中）；
  3. 构建链路：`Makefile:36`（`mobile: build-mobile` → `VERSION=… npm run build`）、`Makefile:201`（release 的 `--mode prerelease`）；
  4. 同仓先例：`docs/topics/frontpage.md:398`、`frontend-mobile/src/pages-weapp/MyLeases.jsx:168`、#1424（`Detail.jsx` `overflowY:'scroll'`）、#2042（`Cart.jsx` 显式 `flex/minHeight`）、#3369（同族 `/checkout` 批量结算，已接受）；
  5. 规格：`docs/spec/ui/ui.md:131`（§2.1a）、`docs/spec/ui/ui.md:69`（§1.5 常驻功能绝对脱离）；
  6. 测试基线：`frontend-mobile/vitest.config.js`（jsdom；`@tarojs/components → src/taro-shim.js`；`@tarojs/taro → scripts/page-smoke/taro-stub.js`；`include` 仅 `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/{setup.js,harness.jsx,mock-platform.js,fixtures.js}`、模型用例 `cart-empty-state-3073.test.jsx`（`process.stdout.write` 发 token + 负例自证伪）、`checkout-batch-total-2436.test.jsx`；
  7. ESLint：`frontend-mobile/eslint.config.mjs`（`no-undef: error`；`ignores` 含 `**/*.test.jsx` → 新增用例文件不参与 lint，lint 只跑 4 个产品文件）。

- **Issue 正文勘误（已在 §0 第 24 条登记，修法不变）**
  - Issue 表格称「乐器搜索 … H5 / weapp 共用（`pages-weapp/search/index.tsx`）」。实测：`pages-weapp/search/index.tsx:3` 是 `import Search from './Search'` → **`pages-weapp/search/Search.jsx` 独立副本**；`pages/Search.jsx` 只经 `pages/search/index.tsx` 供 H5 使用。结论：`pages/Search.jsx` 为 **H5 专有**，本单只改它；weapp 副本（`pages-weapp/search/Search.jsx:47` `<ScrollView style={{ flex: 1 }}>`）**零改动**。
  - 该勘误不改变任何验收断言：4 页的 H5 侧都必须是可滚容器；weapp 侧重合面（`RepairQuote` / `RepairRequestDetail` 共用）仍用「文件中不出现 `pages-weapp/**` 改动」证明中性。

- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**
  1. `grep -c 'flex flex-col h-screen' frontend-mobile/src/pages/MyLeases.jsx` = 1；
  2. `grep -c 'h-screen flex flex-col' frontend-mobile/src/pages/Search.jsx` = 1；
  3. `grep -c 'flex flex-col h-screen' frontend-mobile/src/pages/RepairQuote.jsx` = 1；
  4. `grep -c 'flex flex-col h-screen' frontend-mobile/src/pages/RepairRequestDetail.jsx` = 1；
  5. `grep -c 'data-testid'` = 0（4 个文件各自）；`grep -c 'overflowY'` = 0（4 个文件各自）；
  6. `grep -c 'min-h-0'` → MyLeases=1、RepairQuote=1、RepairRequestDetail=1、**Search=0**；
  7. `grep -c '<ScrollView scrollY className="flex-1 min-h-0"' frontend-mobile/src/pages/MyLeases.jsx` = 1；
  8. `grep -c '<ScrollView className="flex-1">' frontend-mobile/src/pages/Search.jsx` = 1；
  9. `grep -c '<ScrollView scrollY className="flex-1 px-4 min-h-0">'` → RepairQuote=1、RepairRequestDetail=1；
  10. `grep -c "export const ScrollView = 'div'" frontend-mobile/src/taro-shim.js` = 1；
  11. `grep -c "'@tarojs/components'" frontend-mobile/vite.config.mjs` = 1；
  12. `grep -c "ScrollView scrollY style={{ flex: '1 1 0%'" frontend-mobile/src/pages-weapp/MyLeases.jsx` = 1（weapp 侧已是正确形态）；
  13. `test ! -f frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx` 且 `test ! -f scripts/verify-3376.sh`；
  14. 这 4 页无既有用例：`grep -rl 'MyLeases\|RepairQuote\|RepairRequestDetail' frontend-mobile/scripts/page-smoke/` 输出为空，且 `ls frontend-mobile/scripts/page-smoke/*.test.jsx \| wc -l` = 62。

- **损坏输入拒绝规则（负例设计依据）**
  1. 只补 `overflowY` 不补 `minHeight: 0` → flex 子项 `min-height:auto` 仍撑高 → 守卫必须判假（`*_NO_MIN_HEIGHT_RED=1` 证明）；
  2. 只补 `minHeight:0` 不补 `overflowY` → 不滚 → 守卫必须判假（`*_NO_OVERFLOW_RED=1` 证明）；
  3. 把三者写到根层（`h-screen`）而不是滚动容器 → 页首/Tab 被卷入、容器仍不滚 → `*_HEADER_OUTSIDE` / `*_TABS_OUTSIDE` / `*_LAST_ACTION_IN_SCROLL` 判 0；
  4. 把 `data-testid` 挂到子筛选横向 `ScrollView`（`MyLeases.jsx:177`）→ `*_LAST_ACTION_IN_SCROLL` 判 0（卡片操作区不在该容器）；
  5. 改 `className` / `scrollY` / `onScrollToLower` / `lowerThreshold` / `enableBackToTop` / 文案 / 字段顺序 → 与 §3 的「逐字保留」冲突，评审直接 REJECT；
  6. 触碰 `frontend-mobile/src/pages-weapp/**` → R5 的 `WEAPP_FILES_CHANGED` ≠ 0；
  7. 为「适配本单」改写既有 page-smoke 用例 → R5 的 `SMOKE_EXISTING_MODIFIED` ≠ 0。

- **工具盲区（登记）**
  1. **jsdom 不做布局**：无法直接证明「出现滚动条」的像素事实。R1–R4 断言的是**可滚动所需的显式契约**（`flexBasis=0%` / `minHeight=0` / `computed overflowY=auto`）、**控件归属**（容器内最后一个可点控件、页首/Tab 在容器外）与**可点行为**（`fireEvent.click` 后路由探针命中），并用两条等价容器负例证明守卫**可证伪**。已实测 jsdom 会把 `flex: '1 1 0%'` 展开为 `flexBasis: '0%'`，`getComputedStyle` 同样可读（本机 `frontend-mobile/node_modules/jsdom` 验证）。
  2. **jsdom 里 `<Button>` = `button`、`<ScrollView>` = `div`**（`src/taro-shim.js`）：`getAllByRole('button')` 只覆盖 Taro `Button`，不覆盖 `Text onClick`（Search 历史项）→ Search 行用文本定位 + fetch 探针证明可点，其余 3 页用 role 定位。
  3. 需要 Node 22（Taro/vitest 约定）；本单**不跑** `build:weapp`（weapp 副本零改动，无需重建产物）。
  4. vitest reporter 可能给输出加前缀 → token 采集按「任意位置出现 `TOKEN=VALUE`」匹配，不锚定行首；`setup.js` 已 mock `console.log`，用例一律用 `process.stdout.write`。
  5. 真机/H5 像素回执不在机器内产生（D9 → 验收人力清单）。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 4 页 H5 纵向内容区可滚动 | 容器无 `overflow` → 不滚 | **钉死**：`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'` | §0 第 2/8/12/16/19/20 条 |
| F2 | 页首标题条 / 主 Tab 固定不随内容滚走 | 结构上已在容器外，但因整页滚动而滚走 | **钉死**：页首/Tab 必须是滚动容器**之外**的节点（`parentElement` 不含 testid） | `docs/spec/ui/ui.md:69`（§1.5） |
| F3 | 容器内最后一个操作控件可达可点 | 落在视口外、不可达 | **钉死**：必须是容器后代且可点（MyLeases「归还」/ Search 最后历史项 / RepairQuote「确认支付」/ RepairRequestDetail「去支付」） | §0 第 6/10/14/18 条 |
| F4 | weapp 副本与共用页的 weapp 表现 | `pages-weapp/**` 三件套已正确；共用页原生 `ScrollView` 带 inline 三件套中性 | **保持**：零 diff；共用页新增样式对 weapp 中性（先例 `pages-weapp/MyLeases.jsx:168`） | §0 第 21/22/23 条 |
| F5 | 根层 `h-screen` / `maxWidth:480` / `padding` / 文案 / 字段顺序 / `scrollY` / `onScrollToLower` / `lowerThreshold` / `enableBackToTop` | 现状 | **逐字保持** | Issue「修法」+「禁止」段 |
| F6 | `onScrollToLower` 在 H5 是否触发 | 不触发（shim 为 `div`） | **不在本单**（#3372）；本单不引入滚动事件桥接或分页改动 | Issue「不属本单」段 |
| F7 | 子筛选横向 `ScrollView scrollX`（`MyLeases.jsx:177`）在 H5 是否滚 | 不滚（shim 不认 `scrollX`） | **不在本单**（#3372 判断）；不改 | Issue「不属本单」段 |
| F8 | `Checkout.jsx` 批量结算滚动容器 | #3369 已接受计划，独立实施 | **不在本单**；不动 | Issue「不属本单」段 |

- **被翻转的既有断言：无。** `grep -rn 'data-testid="my-leases-scroll"\|search-scroll\|repair-quote-scroll\|repair-request-scroll\|overflowY' frontend-mobile/scripts/page-smoke/` 修前 0 命中；这 4 页没有任何既有用例（§0 第 25 条），本单只新增用例文件，不改写其它既有断言，也不修改任何验收工具。

### 3. 变更点（逐文件，含验证方式）

**B1 `frontend-mobile/src/pages/MyLeases.jsx:193`（纵向滚动容器）**：

```jsx
      <ScrollView
        data-testid="my-leases-scroll"
        scrollY
        className="flex-1 min-h-0"
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
        onScrollToLower={() => {
          if (!loadingMore && hasMore) {
            setLoadingMore(true)
            setPage(prev => prev + 1)
          }
        }}
        lowerThreshold={50}
        enableBackToTop
      >
```

`className`（`flex-1 min-h-0`）与 `scrollY` / `onScrollToLower` / `lowerThreshold={50}` / `enableBackToTop` 逐字保留；只新增 `data-testid` 与 `style`。
验证：R1（`MYLEASES_SCROLL_PRESENT` / `_FLEX_BASIS_0` / `_MIN_HEIGHT_0` / `_OVERFLOW_AUTO` / `_LAST_ACTION_IN_SCROLL` / `_LAST_ACTION_CLICK_OK` / `_HEADER_OUTSIDE` / `_TABS_OUTSIDE` / 两条负例）。

**B2 `frontend-mobile/src/pages/Search.jsx:56`（纵向滚动容器）**：

```jsx
      <ScrollView
        data-testid="search-scroll"
        className="flex-1"
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      >
```

`className="flex-1"` 逐字保留；**不新增 `scrollY`**（H5 shim 忽略该 prop；weapp 走独立副本 `pages-weapp/search/Search.jsx`，本单不碰）。
验证：R2（`SEARCH_SCROLL_*` / `_LAST_ITEM_IN_SCROLL` / `_LAST_ITEM_CLICK_OK` / `_HEADER_OUTSIDE` / 两条负例）。

**B3 `frontend-mobile/src/pages/RepairQuote.jsx:85`（纵向滚动容器）**：

```jsx
      <ScrollView
        scrollY
        data-testid="repair-quote-scroll"
        className="flex-1 px-4 min-h-0"
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      >
```

`className`（`flex-1 px-4 min-h-0`，含 `px-4`）与 `scrollY` 逐字保留。
验证：R3（`RQUOTE_SCROLL_*` / `_LAST_ACTION_IN_SCROLL` / `_LAST_ACTION_CLICK_OK` / `_HEADER_OUTSIDE` / 两条负例）。

**B4 `frontend-mobile/src/pages/RepairRequestDetail.jsx:307`（纵向滚动容器）**：

```jsx
      <ScrollView
        scrollY
        data-testid="repair-request-scroll"
        className="flex-1 px-4 min-h-0"
        style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}
      >
```

`className` 与 `scrollY` 逐字保留。
验证：R4（`RREQ_SCROLL_*` / `_LAST_ACTION_IN_SCROLL` / `_LAST_ACTION_CLICK_OK` / `_HEADER_OUTSIDE` / 两条负例）。

**B5 无其他产品代码改动**：根层（`:153` / `:42` / `:76` / `:298`）、页首（`:154-159` / `:43-54` / `:78-83` / `:300-305`）、主 Tab（`MyLeases.jsx:162-174`）、子筛选横向 `ScrollView`（`MyLeases.jsx:177`）、`maxWidth:480`、卡片操作区、字段与文案、`pages-weapp/**` **一律不动**。
验证：R5（`WEAPP_FILES_CHANGED=0` / `WEAPP_LEASES_UNCHANGED=1` / `SMOKE_EXISTING_MODIFIED=0`）。

**B6 新增 `frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx`**（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM）：

- 共用守卫 `isScrollableContainer(el)`（本文件唯一判定）：
  `getComputedStyle(el).overflowY === 'auto'` **且** `el.style.flexBasis === '0%'`（jsdom 会把 `flex:'1 1 0%'` 展开为 longhand）**且** `parseFloat(el.style.minHeight) === 0`；返回布尔。
- 负例探针组件 `<div data-testid="scroll-probe" style={…}/>`：两条等价容器（`{flex:'1 1 0%', minHeight:0}` 缺 `overflowY`；`{flex:'1 1 0%', overflowY:'auto'}` 缺 `minHeight`）必须被同一守卫判假。
- 路由探针 `<Probe/>`：`useLocation()` 回读 `pathname+search`，证明「可点」不是「no-op」。
- **R1 MyLeases**：`customerToken()`；`/orders?page=1&page_size=10` → `{list:[{id:'ord-1',status:'in_lease',instrument_name:'冒烟乐器',instrument_id:'inst-1',created_at:'2026-12-01T00:00:00Z',deposit:10000,pricing_breakdown:{total_amount:30000}}],total:1}`；`await screen.findByText('我的租赁')`；`[data-testid="my-leases-scroll"]` 存在 → `MYLEASES_SCROLL_PRESENT=1`；三个属性 token；`within(el).getAllByRole('button')` 末位 = 「归还」→ `MYLEASES_LAST_ACTION_IN_SCROLL=1`；`fireEvent.click` 后探针 = `/return?order_id=ord-1&instrument=inst-1` → `MYLEASES_LAST_ACTION_CLICK_OK=1`；「我的租赁」`closest('[data-testid="my-leases-scroll"]')===null` → `MYLEASES_HEADER_OUTSIDE=1`；「进行中」同理 → `MYLEASES_TABS_OUTSIDE=1`；两条负例 → `MYLEASES_NO_OVERFLOW_RED=1` / `MYLEASES_NO_MIN_HEIGHT_RED=1`。
- **R2 Search**：`storage.setJSON('search_history', ['吉他','泰勒'])`；`await screen.findByText('历史搜索')`；`[data-testid="search-scroll"]` 三个属性 token；最后一个历史项（`泰勒`）是容器后代 → `SEARCH_LAST_ITEM_IN_SCROLL=1`；`fireEvent.click` 后 fetch 探针命中 `q=泰勒` → `SEARCH_LAST_ITEM_CLICK_OK=1`；`getByPlaceholderText('搜索乐器 SN')` 在容器外 → `SEARCH_HEADER_OUTSIDE=1`；两条负例。
- **R3 RepairQuote**：路由 `/repair-quote?request_id=rq-1`；`/repair-requests/rq-1/quotes` → `{list:[{id:'q-1',status:'accepted',material_fee:1000,service_fee:2000,logistics_fee:0,total_amount:3000}],accepted_quote:null}`；`/repair-requests/rq-1` → `{id:'rq-1',status:'pending_payment',merchant_type:'direct'}`；`await screen.findByText('费用明细')`；容器三属性；末位 `Button` = 「确认支付」→ `RQUOTE_LAST_ACTION_IN_SCROLL=1`；点击后探针 = `/payment?type=repair&id=rq-1` → `RQUOTE_LAST_ACTION_CLICK_OK=1`；「维修报价」在容器外 → `RQUOTE_HEADER_OUTSIDE=1`；两条负例。
- **R4 RepairRequestDetail**：路由 `/repair-request?request_id=rq-1`；`/repair-requests/rq-1/records` → `{records:[]}`；`/repair-requests/rq-1/quotes` → `{list:[],accepted_quote:null}`；`/site-members/me` → `{roles:[],sites:[]}`；`/repair-requests/rq-1` → `{id:'rq-1',status:'pending_payment',instrument_sn:'SN-1',merchant_type:'direct'}`；`await screen.findByText('维修工单信息')`；容器三属性；末位 `Button` = 「去支付」→ `RREQ_LAST_ACTION_IN_SCROLL=1`；点击后探针 = `/repair-quote?request_id=rq-1` → `RREQ_LAST_ACTION_CLICK_OK=1`；「维修工单详情」在容器外 → `RREQ_HEADER_OUTSIDE=1`；两条负例。
- 每页 `describe` 名为 `h5-scroll-3376: <Page>`，供 runner 用 `-t` 单页执行（一行一产物）。

**B7 新增 `scripts/verify-3376.sh`**：`r1`–`r6` 六个子命令 + `selfcheck`；`source scripts/verify-lib.sh`；每模式首行 `verify_lib_provenance 3376`、末行 `verify_lib_finish 3376`（自动按合同对账 token）；重命令（vitest / eslint）经 `scripts/heavy-run.sh --scope host`（#2651 单条重命令持锁，不包整批）；`r1`–`r4` 各跑单页 `-t` 并采 `TOKEN=VALUE`，`r5` 静态 git 断言，`r6` eslint。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 我的租赁：滚动容器三件套 + 「归还」为容器内最后一个可点控件 + 页首/主 Tab 在容器外 + 两条自证伪负例（jsdom 真实 `render(` + `fireEvent` + `screen` + DOM） | `frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx` | `bash scripts/verify-3376.sh r1` | 顾客 token（`role=USER`）；`/orders?page=1&page_size=10` = 1 条 `in_lease` 订单 | H5（jsdom，`@tarojs/components` → `taro-shim`，与生产 Vite alias 一致） | `MYLEASES_SCROLL_PRESENT=1`、`MYLEASES_SCROLL_FLEX_BASIS_0=1`、`MYLEASES_SCROLL_MIN_HEIGHT_0=1`、`MYLEASES_SCROLL_OVERFLOW_AUTO=1`、`MYLEASES_LAST_ACTION_IN_SCROLL=1`、`MYLEASES_LAST_ACTION_CLICK_OK=1`、`MYLEASES_HEADER_OUTSIDE=1`、`MYLEASES_TABS_OUTSIDE=1`、`MYLEASES_NO_OVERFLOW_RED=1`、`MYLEASES_NO_MIN_HEIGHT_RED=1`、`MYLEASES_VITEST_EXIT=0` | R1（`docs/evidence/3376/R1-my-leases.txt`） |
| R2 乐器搜索：滚动容器三件套 + 最后一项历史搜索项在容器内且可点 + 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/Search.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx` | `bash scripts/verify-3376.sh r2` | `search_history = ['吉他','泰勒']`；`/public/instruments/search?q=泰勒` → 0 条结果 | H5（jsdom，同上） | `SEARCH_SCROLL_PRESENT=1`、`SEARCH_SCROLL_FLEX_BASIS_0=1`、`SEARCH_SCROLL_MIN_HEIGHT_0=1`、`SEARCH_SCROLL_OVERFLOW_AUTO=1`、`SEARCH_LAST_ITEM_IN_SCROLL=1`、`SEARCH_LAST_ITEM_CLICK_OK=1`、`SEARCH_HEADER_OUTSIDE=1`、`SEARCH_NO_OVERFLOW_RED=1`、`SEARCH_NO_MIN_HEIGHT_RED=1`、`SEARCH_VITEST_EXIT=0` | R2（`docs/evidence/3376/R2-search.txt`） |
| R3 维修报价：滚动容器三件套 + 「确认支付」为容器内最后一个可点控件 + 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/RepairQuote.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx` | `bash scripts/verify-3376.sh r3` | `?request_id=rq-1`；工单 `status=pending_payment`；accepted 报价 1 条（合计 3000 分） | H5（jsdom，同上） | `RQUOTE_SCROLL_PRESENT=1`、`RQUOTE_SCROLL_FLEX_BASIS_0=1`、`RQUOTE_SCROLL_MIN_HEIGHT_0=1`、`RQUOTE_SCROLL_OVERFLOW_AUTO=1`、`RQUOTE_LAST_ACTION_IN_SCROLL=1`、`RQUOTE_LAST_ACTION_CLICK_OK=1`、`RQUOTE_HEADER_OUTSIDE=1`、`RQUOTE_NO_OVERFLOW_RED=1`、`RQUOTE_NO_MIN_HEIGHT_RED=1`、`RQUOTE_VITEST_EXIT=0` | R3（`docs/evidence/3376/R3-repair-quote.txt`） |
| R4 维修工单详情：滚动容器三件套 + 「去支付」为容器内最后一个可点控件 + 页首在容器外 + 两条负例（jsdom `render(` + `fireEvent` + `screen`） | `frontend-mobile/src/pages/RepairRequestDetail.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx` | `bash scripts/verify-3376.sh r4` | `?request_id=rq-1`；顾客 token；工单 `status=pending_payment`；records/quotes 为空 | H5（jsdom，同上） | `RREQ_SCROLL_PRESENT=1`、`RREQ_SCROLL_FLEX_BASIS_0=1`、`RREQ_SCROLL_MIN_HEIGHT_0=1`、`RREQ_SCROLL_OVERFLOW_AUTO=1`、`RREQ_LAST_ACTION_IN_SCROLL=1`、`RREQ_LAST_ACTION_CLICK_OK=1`、`RREQ_HEADER_OUTSIDE=1`、`RREQ_NO_OVERFLOW_RED=1`、`RREQ_NO_MIN_HEIGHT_RED=1`、`RREQ_VITEST_EXIT=0` | R4（`docs/evidence/3376/R4-repair-request.txt`） |
| R5 weapp 中性 + 既有用例零改写（`evidence_type: static`） | `frontend-mobile/src/pages-weapp/MyLeases.jsx`、`frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx` | `bash scripts/verify-3376.sh r5` | 修后 HEAD 相对 `git merge-base origin/develop HEAD` 的 diff | 静态（git diff，非 UI 行） | `WEAPP_FILES_CHANGED=0`、`WEAPP_LEASES_UNCHANGED=1`、`SMOKE_EXISTING_MODIFIED=0`、`SMOKE_NEW_ADDED=1` | R5（`docs/evidence/3376/R5-weapp-neutral.txt`） |
| R6 变更产品文件 ESLint `no-undef` 0（`evidence_type: static`） | `frontend-mobile/src/pages/MyLeases.jsx`、`frontend-mobile/src/pages/Search.jsx`、`frontend-mobile/src/pages/RepairQuote.jsx`、`frontend-mobile/src/pages/RepairRequestDetail.jsx` | `bash scripts/verify-3376.sh r6` | 修后 HEAD；`frontend-mobile` 下 eslint 只跑 4 个产品文件 | 静态 lint（非 UI 行） | `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`ESLINT_FILES=4` | R6（`docs/evidence/3376/R6-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3376.sh r1 > docs/evidence/3376/R1-my-leases.txt` | `docs/evidence/3376/R1-my-leases.txt` | exit 0；首行 provenance；含 `MYLEASES_SCROLL_PRESENT=1`、`MYLEASES_SCROLL_FLEX_BASIS_0=1`、`MYLEASES_SCROLL_MIN_HEIGHT_0=1`、`MYLEASES_SCROLL_OVERFLOW_AUTO=1`、`MYLEASES_LAST_ACTION_IN_SCROLL=1`、`MYLEASES_LAST_ACTION_CLICK_OK=1`、`MYLEASES_HEADER_OUTSIDE=1`、`MYLEASES_TABS_OUTSIDE=1`、`MYLEASES_NO_OVERFLOW_RED=1`、`MYLEASES_NO_MIN_HEIGHT_RED=1`、`MYLEASES_VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 全为期望值 | 滚动容器缺 `overflowY` → `MYLEASES_SCROLL_OVERFLOW_AUTO` 变 0；缺 `minHeight:0` → `MYLEASES_SCROLL_MIN_HEIGHT_0` 变 0；缺 `flex:'1 1 0%'` → `MYLEASES_SCROLL_FLEX_BASIS_0` 变 0；把 testid/样式挂到根层或子筛选横向容器 → `MYLEASES_LAST_ACTION_IN_SCROLL` 变 0；页首/Tab 被卷进容器 → `MYLEASES_HEADER_OUTSIDE` / `MYLEASES_TABS_OUTSIDE` 变 0；守卫恒真（对缺 `overflowY` 或缺 `minHeight` 的等价容器仍判可滚）→ `MYLEASES_NO_OVERFLOW_RED` / `MYLEASES_NO_MIN_HEIGHT_RED` 变 0；vitest 失败 → `MYLEASES_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3376.sh r2 > docs/evidence/3376/R2-search.txt` | `docs/evidence/3376/R2-search.txt` | exit 0；首行 provenance；含 `SEARCH_SCROLL_PRESENT=1`、`SEARCH_SCROLL_FLEX_BASIS_0=1`、`SEARCH_SCROLL_MIN_HEIGHT_0=1`、`SEARCH_SCROLL_OVERFLOW_AUTO=1`、`SEARCH_LAST_ITEM_IN_SCROLL=1`、`SEARCH_LAST_ITEM_CLICK_OK=1`、`SEARCH_HEADER_OUTSIDE=1`、`SEARCH_NO_OVERFLOW_RED=1`、`SEARCH_NO_MIN_HEIGHT_RED=1`、`SEARCH_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 缺 `minHeight:0` → `SEARCH_SCROLL_MIN_HEIGHT_0` 与 `SEARCH_NO_MIN_HEIGHT_RED` 失配；历史项被挤出容器（无 testid 命中）→ `SEARCH_LAST_ITEM_IN_SCROLL` 变 0；点击不触发搜索（fetch 探针未命中 `q=泰勒`）→ `SEARCH_LAST_ITEM_CLICK_OK` 变 0；页首输入框被卷进容器 → `SEARCH_HEADER_OUTSIDE` 变 0；vitest 失败 → `SEARCH_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3376.sh r3 > docs/evidence/3376/R3-repair-quote.txt` | `docs/evidence/3376/R3-repair-quote.txt` | exit 0；首行 provenance；含 `RQUOTE_SCROLL_PRESENT=1`、`RQUOTE_SCROLL_FLEX_BASIS_0=1`、`RQUOTE_SCROLL_MIN_HEIGHT_0=1`、`RQUOTE_SCROLL_OVERFLOW_AUTO=1`、`RQUOTE_LAST_ACTION_IN_SCROLL=1`、`RQUOTE_LAST_ACTION_CLICK_OK=1`、`RQUOTE_HEADER_OUTSIDE=1`、`RQUOTE_NO_OVERFLOW_RED=1`、`RQUOTE_NO_MIN_HEIGHT_RED=1`、`RQUOTE_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 缺 `overflowY` → `RQUOTE_SCROLL_OVERFLOW_AUTO` 变 0；「确认支付」不在容器内 → `RQUOTE_LAST_ACTION_IN_SCROLL` 变 0；点击不跳支付 → `RQUOTE_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `RQUOTE_HEADER_OUTSIDE` 变 0；vitest 失败 → `RQUOTE_VITEST_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3376.sh r4 > docs/evidence/3376/R4-repair-request.txt` | `docs/evidence/3376/R4-repair-request.txt` | exit 0；首行 provenance；含 `RREQ_SCROLL_PRESENT=1`、`RREQ_SCROLL_FLEX_BASIS_0=1`、`RREQ_SCROLL_MIN_HEIGHT_0=1`、`RREQ_SCROLL_OVERFLOW_AUTO=1`、`RREQ_LAST_ACTION_IN_SCROLL=1`、`RREQ_LAST_ACTION_CLICK_OK=1`、`RREQ_HEADER_OUTSIDE=1`、`RREQ_NO_OVERFLOW_RED=1`、`RREQ_NO_MIN_HEIGHT_RED=1`、`RREQ_VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 缺 `overflowY` → `RREQ_SCROLL_OVERFLOW_AUTO` 变 0；「去支付」不在容器内 → `RREQ_LAST_ACTION_IN_SCROLL` 变 0；点击不跳报价页 → `RREQ_LAST_ACTION_CLICK_OK` 变 0；页首被卷进容器 → `RREQ_HEADER_OUTSIDE` 变 0；vitest 失败 → `RREQ_VITEST_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3376.sh r5 > docs/evidence/3376/R5-weapp-neutral.txt` | `docs/evidence/3376/R5-weapp-neutral.txt` | exit 0；首行 provenance；含 `WEAPP_FILES_CHANGED=0`、`WEAPP_LEASES_UNCHANGED=1`、`SMOKE_EXISTING_MODIFIED=0`、`SMOKE_NEW_ADDED=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | fix range 触碰 `pages-weapp/**`（哪怕加同一行 `overflowY`）→ `WEAPP_FILES_CHANGED` 大于 0；直接改 `pages-weapp/MyLeases.jsx` → `WEAPP_LEASES_UNCHANGED` 变 0；为通过而改写既有用例 → `SMOKE_EXISTING_MODIFIED` 大于 0；用例文件未新增 → `SMOKE_NEW_ADDED` 变 0 | dev |
| R6 | `bash scripts/verify-3376.sh r6 > docs/evidence/3376/R6-eslint.txt` | `docs/evidence/3376/R6-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_EXIT=0`、`ESLINT_NOUNDEF=0`、`ESLINT_FILES=4`；末行 `RESULT: PASS` | 3 个 token 全为期望值 | 引入未定义标识符 → `ESLINT_NOUNDEF` 大于 0 且 `ESLINT_EXIT` 非 0；漏 lint 某个改动文件 → `ESLINT_FILES` 小于 4 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 顾客 token（`role=USER`，无 `oid`/`tid`）；`/orders?page=1&page_size=10` 返回 `[{id:'ord-1',status:'in_lease',…}]`；路由 `/my-leases`（`MemoryRouter`） | `cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/h5-scroll-family-3376.test.jsx -t 'h5-scroll-3376: MyLeases'`（包装于 `scripts/verify-3376.sh r1`） | `docs/evidence/3376/R1-my-leases.txt` | 出现「我的租赁」；`[data-testid="my-leases-scroll"]` 存在且 `flexBasis=0%` / `minHeight=0px` / `computed overflowY=auto`；容器内最后一个 `button` = 「归还」；点击后路由探针 = `/return?order_id=ord-1&instrument=inst-1`；「我的租赁」与「进行中」均不在该容器内；两条等价容器被同一守卫判假 | 回退为无 `style` 的容器 → 四个 `MYLEASES_SCROLL_*` 失配；去掉 `minHeight:0` → `MYLEASES_SCROLL_MIN_HEIGHT_0` 与 `MYLEASES_NO_MIN_HEIGHT_RED` 失配；把 testid 挂到根层 → `MYLEASES_LAST_ACTION_IN_SCROLL` 失配 |
| R2 | `localStorage.search_history = ['吉他','泰勒']`；`/public/instruments/search?q=泰勒` → `{list:[]}`；路由 `/search` | `npx vitest run … -t 'h5-scroll-3376: Search'`（包装于 `scripts/verify-3376.sh r2`） | `docs/evidence/3376/R2-search.txt` | 出现「历史搜索」；`[data-testid="search-scroll"]` 三属性成立；`泰勒` 是容器后代且点击后 fetch 命中 `q=泰勒`；`搜索乐器 SN` 输入框不在容器内；两条负例判假 | 去掉 `overflowY` → `SEARCH_SCROLL_OVERFLOW_AUTO` 与 `SEARCH_NO_OVERFLOW_RED` 失配；把历史列表移出容器 → `SEARCH_LAST_ITEM_IN_SCROLL` 失配 |
| R3 | `?request_id=rq-1`；工单 `{status:'pending_payment',merchant_type:'direct'}`；quotes `[{status:'accepted',material_fee:1000,service_fee:2000,total_amount:3000}]` | `npx vitest run … -t 'h5-scroll-3376: RepairQuote'`（包装于 `scripts/verify-3376.sh r3`） | `docs/evidence/3376/R3-repair-quote.txt` | 出现「费用明细」；`[data-testid="repair-quote-scroll"]` 三属性成立；容器内最后一个 `button` = 「确认支付」且可点，点击后探针 = `/payment?type=repair&id=rq-1`；「维修报价」在容器外；两条负例判假 | 缺 `minHeight:0` → `RQUOTE_SCROLL_MIN_HEIGHT_0` 失配；把支付按钮移出容器 → `RQUOTE_LAST_ACTION_IN_SCROLL` 失配 |
| R4 | `?request_id=rq-1`；顾客 token；工单 `{status:'pending_payment'}`；records `[]`；quotes `{list:[]}`；`/site-members/me` 空角色 | `npx vitest run … -t 'h5-scroll-3376: RepairRequestDetail'`（包装于 `scripts/verify-3376.sh r4`） | `docs/evidence/3376/R4-repair-request.txt` | 出现「维修工单信息」；`[data-testid="repair-request-scroll"]` 三属性成立；容器内最后一个 `button` = 「去支付」且可点，点击后探针 = `/repair-quote?request_id=rq-1`；「维修工单详情」在容器外；两条负例判假 | 样式写到根层（`h-screen`）→ `RREQ_LAST_ACTION_IN_SCROLL` 与 `RREQ_HEADER_OUTSIDE` 失配；守卫恒真 → 负例 token 变 0 |
| R5 | 修后 HEAD；`BASE=$(git merge-base origin/develop HEAD)` | `bash scripts/verify-3376.sh r5` | `docs/evidence/3376/R5-weapp-neutral.txt` | `git diff --name-only BASE..HEAD -- frontend-mobile/src/pages-weapp` 计数 0；`git diff --quiet BASE..HEAD -- frontend-mobile/src/pages-weapp/MyLeases.jsx` 成立；`git diff --name-status BASE..HEAD -- 'frontend-mobile/scripts/page-smoke/*.test.jsx'` 的 `M|D|R` 计数 0、`A` 计数 1 | 触碰 weapp 副本 → `WEAPP_FILES_CHANGED` 非 0；改写既有用例 → `SMOKE_EXISTING_MODIFIED` 非 0 |
| R6 | 修后 4 个产品文件；`frontend-mobile/eslint.config.mjs`（`no-undef: error`） | `bash scripts/verify-3376.sh r6` | `docs/evidence/3376/R6-eslint.txt` | `npx eslint` 退出 0；输出中 `no-undef` 计数 0；参与 lint 的文件数 4 | 引入未定义变量 → `no-undef` 计数大于 0 且退出非 0；`ESLINT_FILES` 小于 4 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3376`）；`dirty=true` 视为证据无效（必须在 fix commit 后、干净树上重跑）。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3376` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：4 页的滚动契约 + 控件归属 + 可点行为只由 R1–R4 承担（jsdom `render(` / `fireEvent` / `screen`）；weapp 中性 + 既有用例零改写只由 R5 承担（静态 diff）；lint 只由 R6 承担。禁止用「构建通过」「源码 grep 到 `overflowY`」替代 R1–R4。
- **用户面语义**：R1–R4 断言的对象是用户可见文案（`我的租赁` / `进行中` / `历史搜索` / `泰勒` / `费用明细` / `确认支付` / `维修工单信息` / `去支付`）与其可点行为/归属，不是 `className` 拼写本身（样式只作为**可滚动所需契约**的结构证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。
- **红绿实证要求**：`/work` 必须先在**未改产品代码**的树上落地 B6 用例并跑一次，保存失败日志到 `tmp/red-green-3376.log`（本地复核物，不入证据），确认 `MYLEASES_SCROLL_*` / `SEARCH_SCROLL_*` / `RQUOTE_SCROLL_*` / `RREQ_SCROLL_*` token 缺席或为 0；再落地 B1–B4 后重跑取得全绿。两条负例（`*_NO_OVERFLOW_RED` / `*_NO_MIN_HEIGHT_RED`）作为常驻可证伪守卫。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3376/R1-my-leases.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3376/R2-search.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3376/R3-repair-quote.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3376/R4-repair-request.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3376/R5-weapp-neutral.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3376/R6-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3376/pre-ready-3376.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3376/evidence.json`：`schema_version=1`、`issue=3376`、`build` / `commit` / `dirty=false`；每行 `command` / `assert` / `expected` / `negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`；`checks_applied` 非空（P21：`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render(` + `fireEvent` + `screen` + DOM（容器契约 / 控件归属 / 可点行为 / 两条等价容器负例） |
| R2 | render | 同上（历史项用文本定位 + fetch 探针，因 shim 下 `Text` 为 `span` 无 role） |
| R3 | render | 同上（role 定位「确认支付」+ 路由探针） |
| R4 | render | 同上（role 定位「去支付」+ 路由探针） |
| R5 | static | git diff 静态断言（weapp 目录零改动 + 既有用例零改写）——非 UI 行，Owner 豁免见 D7 |
| R6 | static | eslint 静态断言（`no-undef` = 0）——非 UI 行，Owner 豁免见 D7 |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **唯一判定**：4 页 H5 的可滚动性由滚动容器上的三项显式契约表达（`flex:'1 1 0%'` + `minHeight:0` + `overflowY:'auto'`），三者缺一判红；不依赖任何全局 CSS、不依赖 `taro-shim` 变更 | Architect（平台事实 §0 第 19/20 条） |
| D2 | **不改页面结构**：根层 `h-screen`、页首标题条、主 Tab、子筛选横向 `ScrollView`、`maxWidth:480`、`px-4`、卡片操作区、字段/文案/顺序全部保持；本单只补 `data-testid` + `style` | 最小变更 + Issue「禁止」段 + `ui.md:69`（§1.5） |
| D3 | **Search 不新增 `scrollY`**：`pages/Search.jsx` 为 H5 专有（§0 第 24 条），shim 忽略 `scrollY`；weapp 用独立副本且本单不碰。新增该 prop 无收益且属未授权语义变更 | §0 第 8/24 条；Issue「禁止…改写 `scrollY`」 |
| D4 | **weapp 副本零改动**：`frontend-mobile/src/pages-weapp/**` 不得出现在 fix range；`pages-weapp/MyLeases.jsx:168` 已是正确形态 | §0 第 21/22 条；R5 断言 |
| D5 | **不动相邻缺陷**：`onScrollToLower`/`scrollX` 在 H5 失效归 #3372；`Checkout.jsx` 归 #3369；其它 `h-screen` 族页面归 #3370 分诊 | Issue「不属本单」段 |
| D6 | **不跑全量套件**：本单只跑 R1–R6 行级命令 + `go build ./...` 编译冒烟；`go test ./...`、全量 `npm run smoke` 由 Gate-Board #2450 批次承担；`npm run build:weapp` 不属本单必要命令（weapp 副本零改动） | #2651 吞吐规则 |
| D7 | **UI static exemption（Owner 豁免）**：R5/R6 为静态证据行（git diff / eslint），不适用 `render(` 形状要求；R1–R4 仍是行为级证据 | plan-lint `E_UI_EVIDENCE` 口径 + Architect 显式豁免 |
| D8 | `historical_baseline` = 修前「滚动容器无 `style`/无 `overflow`」；`target_semantics` = 修后「三项显式滚动契约」。本单**只允许** target 口径进入断言，历史基线仅用于负例自证伪与红绿对照 | 本计划锁定 |
| D9 | **几何观感走人力回执**：H5 真机/浏览器的「能滚到并点」像素级确认在验收阶段由 Owner 复核（`/review` 收口时经 `scripts/ops-followup.sh` 挂到验收 Issue 的人力验收清单），不在本单造跟踪 Issue，也不以「jsdom 不报错」冒充像素证据 | §1 工具盲区第 1 条 |
| D10 | **H5/weapp 差异登记单一 owner**：H5「需显式 `overflowY`、weapp 原生滚动」这一机制差异由 **#3369 的 Accepted Plan 以 A25 条目登记**（`docs/cases/h5-weapp-differences.md`）；本单**不重复登记**（避免同义条目双写），仅在 `## Out of Scope` 明确引用 | AGENTS「H5 ↔ weapp 强制同步要求」+ 单 owner 原则 |

### 11. Out of Scope

- `onScrollToLower` 在 H5 不触发（`MyLeases.jsx:194`）：归 **#3372**；本单**不**引入滚动事件桥接、`onScroll` 换算或分页改动。
- `scrollX` 横向滚动（`MyLeases.jsx:177` 子筛选条）：机制同类但**不属于「固定高度根层不可滚」**；是否修由 **#3372** 判断，本单不改。
- `Checkout.jsx:1137` 批量结算滚动容器：归 **#3369**，本单不改。
- 同族其它页面（`Messages.jsx` / `ReceivingInterface.jsx` / `ShippingInterface.jsx` / `StaffReceiveConfirm.jsx` / `ReturnConfirm.jsx` / `Renewal.jsx` / `Setting.jsx` 等 `min-h-screen` 形态）：不属于本族，归 **#3370** 分诊。
- **weapp 独立副本的 weapp 侧形态**：`frontend-mobile/src/pages-weapp/search/Search.jsx:47` 为 `<ScrollView style={{ flex: 1 }}>`（无 `scroll-y`），在原生小程序下可能不可纵滚——属 **weapp 侧**问题（本单是 H5 缺陷族），本单**不改**；如需修复归 **#3370** 分诊另立 Issue（需真机先确认）。
- 根层 `h-screen` 改为 `100dvh`、固定底栏方案替换、布局重构：**不做**。
- 地址/字段/文案/校验/提交链路：**不做**。
- 真机/H5 像素截图回执：由验收阶段人力清单承接（D9），不另开跟踪 Issue。
- `docs/cases/h5-weapp-differences.md` 的 A25 差异登记：由 **#3369** 单一 owner 落地（D10），本单不重复登记。
- 不跑 `go test ./...` / 全量 `npm run smoke` / `npm run build:weapp`（#2450 批次 / 无改动需求，D6）。

### 12. Files（变更文件清单）

- `frontend-mobile/src/pages/MyLeases.jsx`（B1：滚动容器 `data-testid="my-leases-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/Search.jsx`（B2：滚动容器 `data-testid="search-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/RepairQuote.jsx`（B3：滚动容器 `data-testid="repair-quote-scroll"` + `style` 三件套）
- `frontend-mobile/src/pages/RepairRequestDetail.jsx`（B4：滚动容器 `data-testid="repair-request-scroll"` + `style` 三件套）
- `frontend-mobile/scripts/page-smoke/h5-scroll-family-3376.test.jsx`（新增：R1–R4 渲染用例 + 每页两条负例）
- `scripts/verify-3376.sh`（新增：`r1`–`r6` 证据生成器，source `scripts/verify-lib.sh`）
- `frontend-mobile/src/pages-weapp/MyLeases.jsx`（**零改动**：仅作为 R5「weapp 副本未被触碰」的断言对象，不产生任何 diff）
- `docs/evidence/3376/plan.md`（本计划存档）
- `docs/evidence/3376/R1-my-leases.txt`
- `docs/evidence/3376/R2-search.txt`
- `docs/evidence/3376/R3-repair-quote.txt`
- `docs/evidence/3376/R4-repair-request.txt`
- `docs/evidence/3376/R5-weapp-neutral.txt`
- `docs/evidence/3376/R6-eslint.txt`
- `docs/evidence/3376/evidence.json`
- `docs/evidence/3376/changed-files.txt`
- `docs/evidence/3376/work-summary.md`
- `docs/evidence/3376/pre-ready-3376.json`

## Bug Reflection Matrix

| 症状 | 触发 | 根因 | 测试盲区 | 同类路径 | 修复层 | 红绿 | 预防 |
|------|------|------|----------|----------|--------|------|------|
| H5 页面内容超出一屏后看不到底部，页首/底栏随内容滚走 | 打开 `/my-leases`、`/search`、`/repair-quote`、`/repair-request`，内容超过一屏 | 根层 `h-screen` 固定视口高 + 纵向滚动容器无 `overflow` 契约（H5 shim 的 `ScrollView` = `div`） | 4 页没有任何 page-smoke 用例；既有 `npm run smoke` 未覆盖这 4 个路由 | 同族 10+ 个 `h-screen` + `ScrollView` 页面（#3370 分诊表） | 滚动容器 inline 三件套（`flex`/`minHeight`/`overflowY`） | 修前：新用例 `*_SCROLL_*` token 缺席/为 0（`tmp/red-green-3376.log`）；修后全 1 | 新增渲染用例常驻 + 收进 #3370 族册，后续页面按 §2.1a 写容器 |
| 详情页最后一个操作按钮点不到（「归还」不可达） | 顾客在 `/my-leases` 选中 `in_lease` 订单 | 同上（容器不滚 → 卡片操作区在视口外） | 无既有断言覆盖「最后一个操作控件在容器内且可点」 | `MyRepairs.jsx` / `StaffOrders.jsx` 等已带契约的页面 | 同上（`my-leases-scroll`） | 修前 `MYLEASES_LAST_ACTION_IN_SCROLL` 0；修后 1 + 点击后路由探针命中 | R1 断言「容器内最后一个 `button`」而非「按钮存在」 |
| 搜索历史/结果列表滑不到底 | `/search` 输入后列表变长 | 同上 + 该容器还缺 `minHeight:0` | 无既有用例 | `Cart.jsx` / `Invoice.jsx` 等同族 | 同上（`search-scroll`） | 修前 `SEARCH_SCROLL_MIN_HEIGHT_0` 0；修后 1 | R2 同时断言两个轴（`overflowY` / `minHeight`） |
| 维修报价「确认支付」在视口外，用户以为无支付入口 | `/repair-quote` 工单 `pending_payment` | 同上 | 无既有用例 | 维修链路其它页 | 同上（`repair-quote-scroll`） | 修前 `RQUOTE_LAST_ACTION_IN_SCROLL` 0；修后 1 | 每页一条「末位操作控件」断言 |
| 维修工单详情长内容（记录/报价/操作面板）不可达 | `/repair-request` 任意长工单 | 同上 | 无既有用例 | 同上 | 同上（`repair-request-scroll`） | 修前 `RREQ_SCROLL_OVERFLOW_AUTO` 0；修后 1 | 同上 |
| 「只加 `overflowY` 不滚」的假修复 | 开发者照抄 Tailwind `overflow-y-auto` 但漏 `minHeight` | flex 子项默认 `min-height:auto` | 若无负例，单测会「看着绿」 | 任何 `flex-1` + `overflow` 组合 | 守卫三轴 AND | `*_NO_MIN_HEIGHT_RED=1` 证明守卫可证伪 | 计划强制每页两条负例 |
| 「把样式写到根层」的假修复 | 认为根层 `h-screen` 加 `overflow` 即可 | 根层不是滚动容器；加 `overflow` 会把页首/Tab 一起卷走 | 只断言「有 overflow」会放过 | 同族页面 | 断言 testid 命中滚动容器 + 页首在容器外 | `*_HEADER_OUTSIDE` / `*_LAST_ACTION_IN_SCROLL` 在错位时变 0 | 计划把「归属」写成独立 token |
| weapp 被误伤（共用页加样式导致原生端样式漂移） | 直接改 `pages-weapp/**` 或给共用页加 weapp 不支持的属性 | 两端实现漂移 | 无 weapp 断言 | `pages-weapp/MyLeases.jsx` 等 | 零改动 + diff 断言 | `WEAPP_FILES_CHANGED=0` / `WEAPP_LEASES_UNCHANGED=1` | R5 把「weapp 目录零改动」变成合同 token |

### Dependencies

- none


### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3376.sh r1`（MyLeases）/ `r2`（Search）/ `r3`（RepairQuote）/ `r4`（RepairRequestDetail）/ `r5`（weapp 中性 + 既有用例零改写）/ `r6`（eslint）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3376 --summary-file docs/evidence/3376/work-summary.md --changed-files docs/evidence/3376/changed-files.txt --evidence-file docs/evidence/3376/evidence.json --report docs/evidence/3376/pre-ready-3376.json`
- 编译冒烟：`go build ./...`（本地执行）
- 全量：`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（D6）

### Workload

- Size: L
- Basis: 6 个改动文件（4 个产品页面各一行 inline 样式 + 1 个新增 jsdom 用例文件 + 1 个证据 runner）+ 6 条证据行（4 render + 2 static）；无后端、无 migration、无 API 契约、无 weapp 构建；机械重复度高（同一种一行改动 ×4），实际不确定性低
- Confidence: high（缺陷可静态定位到 4 个滚动容器；平台链路 `Makefile → vite build → taro-shim` 与「无全局 `overflow`」均已核对；同仓先例 #1424/#2042/#3369 与 `docs/topics/frontpage.md:398` 一致）

### Core Update（核心文档同步）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.1a（`:131`） | 已含「`min-h-0` 防止 flex-1 溢出」正例：`ScrollView 加 flex-1 min-h-0 overflow-y-auto` | **不改**（本单是**对齐**该既有口径） | 规格已定义目标行为；缺陷是 4 个页面未遵守，不需要新规格 |
| `docs/cases/h5-weapp-differences.md` §2 | #3369 的 Accepted Plan 以 A25 条目登记「H5 需显式 `overflowY`、weapp 原生滚动」 | **不改**（单一 owner = #3369，D10） | 避免同一机制差异双写同义条目；本单两端**用户可见结果等价**（都能滚到并操作），未引入新的两端功能差异，不属于「静默引入差异」 |

### Out of Scope (split out)

- gap: none（本单的 4 页由父单 #3370 的 S4 分片覆盖；相邻缺口 `onScrollToLower`/`scrollX` 已有 #3372，`Checkout.jsx` 已有 #3369，weapp 独立副本形态归 #3370 分诊）
  evidence: §0 第 5/24 条 + `docs/topics/frontpage.md:398`
  followup: #3370

Model: DeepSeek V4.1 Flash 1017

