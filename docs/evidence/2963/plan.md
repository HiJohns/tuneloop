## Accepted Plan — #2963 [功能] 购物车条目点击进入乐器详情页（rev 1）

> **[Core Update Required]** `docs/spec/ui/ui.md` §2.7「购物车页」需随本单新增交互演进（条目点击进详情、识别码全文口径）——见 `## Core Update`。

> Tags: code:frontend, code:test, code:doc

> **Architect 裁定摘要**：购物车条目除控件区（勾选热区 / 租期加减 / 删除 / 头部动作 / 去结算）外，全部可点进乐器详情；封面当前只在「未租出」时可点，本单把封面与信息区统一为「任何库存状态都可查看详情」（进详情是只读动作，详情页自身按 `isRentable` 关闭租赁/加购，`#1659`/L-00B 只管选中与提交）。同时把识别码（SN）从「单行省略」改为「允许换行、全文可见」：当前标题列宽约 13 字符，详情页标题（`instrument.name || instrument.sn`）也只有约 26 字符宽且同样是 `nowrap + ellipsis`，只加点击不能保证「看到全文本」，必须两端都改口径才能兑现 Issue 的诉求。实现只在共享 `frontend-mobile/src/pages/Cart.jsx`（H5 与 weapp 同源），不建 weapp 副本。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 购物车唯一实现 = 共享 `Cart.jsx`；weapp 页是薄壳（`import Cart from '../../pages/Cart'`），两端同源，禁止第二份实现 | `frontend-mobile/src/pages/Cart.jsx`；`frontend-mobile/src/pages-weapp/cart/index.tsx` |
| 2 | 现状只有**封面**可点进详情，且被 `rentedOut` 门控：`onClick={rentedOut ? undefined : () => nav(\`/instrument?id=${itemId}\`)}` | `frontend-mobile/src/pages/Cart.jsx:446-450` |
| 3 | 跨端导航映射已存在：`nav()` 把 `/instrument?id=X` 在 weapp 转成 `Taro.navigateTo({url:'/pages-weapp/detail/index?id=X'})`，H5 直接 `navigate('/instrument?id=X')` | `frontend-mobile/src/pages/Cart.jsx:88-98` |
| 4 | H5 详情路由存在：`<Route path="/instrument" element={...<Detail/>} />`；weapp 页面已注册：`pages-weapp/detail/index` | `frontend-mobile/src/App-H5.jsx:308`；`frontend-mobile/src/app.config.ts:5` |
| 5 | 识别码（SN）在购物车标题列里是 `truncate`（`overflow:hidden; text-overflow:ellipsis; white-space:nowrap`），而标题列与租期加减同排（`flex items-start justify-between`，右侧步进器 `flex-shrink-0`），实际可视宽度 ≈ 110–120px ≈ 13 个字符 → 长 SN 被省略且该处**没有点击** | `frontend-mobile/src/pages/Cart.jsx:475-489` |
| 6 | 详情页标题同样单行省略：weapp 为 `overflow:hidden; textOverflow:ellipsis; whiteSpace:nowrap`，H5 为 `truncate`；且公开详情接口未返回 `name`（`frontend-mobile/scripts/page-smoke/fixtures.js` 是合成夹具），真实响应标题实际展示 `sn` | `frontend-mobile/src/pages-weapp/Detail.jsx:268`、`frontend-mobile/src/pages/Detail.jsx:289`、`backend/handlers/public.go:312-334`（响应含 `sn`，无 `name`） |
| 7 | 详情页对不可租乐器已自带门控：`isRentable = instrument?.stock_status === 'available'`，非 available 时租赁/加购区块不渲染 | `frontend-mobile/src/pages-weapp/Detail.jsx:54,427,459`；`frontend-mobile/src/pages/Detail.jsx:55,460,479` |
| 8 | 「已被租出」只禁选中/提交，未禁浏览：L-00B 明确「不可选中/不可提交」，`isRentedOut` 仅用于勾选框/合计/去结算 | `docs/cases/lease.md` L-00B；`frontend-mobile/src/pages/Cart.jsx:100-104,219-227,310` |
| 9 | 既有可执行回归：`cart-checkbox-2616.test.jsx` / `cart-rented-out-label-2735.test.jsx` 用 `render` + `fireEvent` 断言勾选与标签，`npm run smoke` 覆盖全部 page-smoke 用例 | `frontend-mobile/scripts/page-smoke/`；`frontend-mobile/vitest.config.js` |
| 10 | 规格现状：§2.7 未登记「条目点击进详情」，也未规定 SN 展示口径 | `docs/spec/ui/ui.md:1029-1102`；`docs/cases/cart.md` C-01 |

**结论**：用户可见缺陷 = ① 条目（除封面外）点击无反应；② 识别码在购物车被省略，且详情页同样单行省略，用户无处读全码。可交付修复 = ① 条目非控件区统一进详情（含「已被租出」行）；② 识别码改为可换行全文展示（两端同源购物车 + 用例 + 规格/用例文档）；③ 渲染级证据（H5 路由断言 + weapp 平台映射断言 + 非控件区不导航 + 脏条目保护）+ weapp 产物探针。

### 变更点

B1. `frontend-mobile/src/pages/Cart.jsx`（唯一实现文件）：

- 新增局部辅助（组件内，紧跟 `nav` 之后）：

  ```
  const openDetail = (itemId) => {
    if (!itemId) return            // 脏条目（缺 instrument_id/id）不跳 /instrument?id=undefined
    nav(`/instrument?id=${itemId}`)
  }
  ```

- 封面（`Cart.jsx:446-450`）：`onClick={rentedOut ? undefined : () => nav(...)}` → `onClick={() => openDetail(itemId)}`，并补 `data-testid="cart-item-cover"`（D2：浏览详情与库存状态无关）。
- 标题/识别码块（`Cart.jsx:476-482`）：容器 `View` 加 `onClick={() => openDetail(itemId)}` + `data-testid="cart-item-title"`；`style` 仅补 `cursor: 'pointer'`（H5 光标提示，weapp 无副作用）。
- 识别码 `Text`（`Cart.jsx:477`）：去掉 `truncate`，className 保留 `text-base font-black text-black tracking-wide block`，改内联 `style={{ whiteSpace: 'normal', wordBreak: 'break-all' }}`，并补 `data-testid="cart-item-sn"`（D4：长码无断点也折行，全文可见）。
- 阶梯价格块（`Cart.jsx:492-502`）：容器 `View` 加 `onClick={() => openDetail(itemId)}` + `data-testid="cart-item-price"` + `style` 追加 `cursor: 'pointer'`（其余样式不动）。
- **不触碰**：勾选热区/视觉框（`424-442`）、租期加减（`483-489`）、删除（`469`）、头部胶囊/批量删除（`344-372`）、合计与去结算（`529-544`）、分组、库存刷新、合并去重（D6）。

B2. 新增渲染用例 `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（vitest + `@testing-library/react` `render`/`fireEvent`；沿用 `scripts/page-smoke/fixtures.js`、`MemoryRouter`，平台层按 `cart-header-2616.test.jsx` 的写法 `vi.mock('../../src/platform')` 注入 `index.weapp` 实现并暴露可切换 `__envState.miniProgram`，同一文件覆盖 H5 与 weapp 两形态）：

- `R1-*`（H5 形态，`isMiniProgram=false`）：`MemoryRouter` 内挂 `/cart` + 探针路由 `/instrument`（读取 `useSearchParams().get('id')`）；
  - `R1-1` 点识别码块 → 探针渲染且 `id === fixture.instrument_id`（`/instrument?id=inst-1`）；
  - `R1-2` 点阶梯价格块 → 同一目标；
  - `R1-3` 点封面 → 同一目标（既有行为回归）；
  - `R1-4` 「已被租出」行点识别码 → 仍进详情（D2）；
  - `R1-5` 点勾选热区 / 租期 `+` / `-` / 删除 → 探针**不**渲染（仍在 `/cart`），且 `+` 后文案变 `31天`（步进器行为未被劫持）。
- `R2-*`（weapp 形态，`isMiniProgram=true`，`vi.spyOn(Taro,'navigateTo')`）：
  - `R2-1` 点识别码块 → `navigateTo` 收到 `{url:'/pages-weapp/detail/index?id=inst-1'}`；
  - `R2-2` 「已被租出」行 → `{url:'/pages-weapp/detail/index?id=inst-2'}`；
  - `R2-3` 点勾选热区 → `navigateTo` 未被调用。
- `R3-*`（识别码全文与回归）：
  - `R3-1` 长识别码（30 字符，如 `TL-2026-0001234567890-ABCDEFG`）：`cart-item-sn` 的 `textContent` 与夹具**完全一致**、className 不含 `truncate`、内联 `whiteSpace==='normal'`、`wordBreak==='break-all'`；
  - `R3-2` 负例自证伪：用「旧形态」（`className` 含 `truncate`、无 `wordBreak`）的同结构节点断言同一判定为 false（`NAIVE_TRUNCATE_RED=1`）；
  - `R3-3` `#1659` 语义不回退：已租出行点勾选 → 不加选（合计不变）；
  - `R3-4` 脏条目（fixture 去掉 `instrument_id` 与 `id`）：点标题不崩溃且不导航。
- 每个 `it` 以 `R1-`/`R2-`/`R3-` 前缀命名，供 `vitest -t` 分子集执行。

B3. 新增证据执行器 `scripts/verify-2963.sh`（`r1`–`r4`，沿用 `scripts/verify-2902.sh`/`verify-2934.sh` 结构：首行 provenance、末行 `# RESULT=PASS|FAIL`、只输出 token、`tmp/` 不作证据；weapp 构建经 `~/.config/opencode/scripts/heavy-run.sh` 取锁；vitest 走 `npx vitest run --config vitest.config.js <file> -t 'R1-'` 分子集）：

- `r1`：H5 导航子集（`-t 'R1-'`）+ 断言 `H5_SN_NAV/H5_PRICE_NAV/H5_COVER_NAV/H5_RENTED_NAV/H5_CHECKBOX_NO_NAV/H5_STEPPER_NO_NAV/H5_DELETE_NO_NAV`；
- `r2`：weapp 导航子集（`-t 'R2-'`）+ 断言 `WEAPP_SN_NAV/WEAPP_RENTED_NAV/WEAPP_CHECKBOX_NO_NAV`；
- `r3`：识别码全文与回归子集（`-t 'R3-'`）+ 断言 `SN_FULL_TEXT/SN_NO_TRUNCATE/SN_WORD_BREAK/RENTED_SELECT_DISABLED/INVALID_ITEM_NO_NAV/NAIVE_TRUNCATE_RED`，并附静态断言：`Cart.jsx` 的识别码行不再含 `truncate`；
- `r4`：`rm -rf dist-weapp && npm run build:weapp`（node22，经 `heavy-run.sh`）→ 探针 `dist-weapp/pages-weapp/cart/index.js` 含 `pages-weapp/detail/index?id=` 与 `break-all`；wxml 原生 HTML 标签计数；fix commit 新增行禁区类计数；`npx eslint frontend-mobile/src/pages/Cart.jsx frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` 的 error 数；以及文档口径（`docs/spec/ui/ui.md` §2.7 与 `docs/cases/cart.md` 的 4 个 token）。

B4. `docs/spec/ui/ui.md` §2.7 新增条目「条目点击进详情 + 识别码全文」（见 `## Core Update`）。

B5. `docs/cases/cart.md` C-01 增补一个 step（seq 4）「点击条目进入乐器详情」，并在「关键规则」加「识别码全文展示」小节。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 H5：条目非控件区点击进详情；控件区不导航 | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` | `bash scripts/verify-2963.sh r1` | 点识别码/价格/封面（available）与识别码（rented）；点勾选、`+`、`-`、删除 | H5（jsdom 真实 `render` + `fireEvent`） | 前四者渲染探针路由且 `id=inst-1`/`inst-2`；后四者不渲染探针、`+` 后步进器显示 `31天` | R1 |
| R2 weapp：点击映射到 `pages-weapp/detail/index` | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` | `bash scripts/verify-2963.sh r2` | `isMiniProgram=true`；点识别码（available/rented）；点勾选 | weapp（平台层 `index.weapp` 真实渲染 + `Taro.navigateTo` spy） | `navigateTo` 实参 `{url:'/pages-weapp/detail/index?id=inst-1'}` / `{...inst-2}`；勾选不触发 | R2 |
| R3 识别码全文（不省略）+ 既有勾选语义不回退 | `frontend-mobile/src/pages/Cart.jsx`、`frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` | `bash scripts/verify-2963.sh r3` | 30 字符长识别码；已租出行点勾选；缺 id 脏条目点标题 | H5（jsdom 真实 `render`） | 识别码 `textContent` 全文一致、className 无 `truncate`、`whiteSpace=normal`、`wordBreak=break-all`；已租出不可选；脏条目不导航不崩溃；旧形态负例判假 | R3 |
| R4 weapp 产物 + lint + 规格/用例口径（共享源 `Cart.jsx` 的 render 结果进入 weapp 编译产物） | `frontend-mobile/src/pages/Cart.jsx`、`scripts/verify-2963.sh`、`docs/spec/ui/ui.md`、`docs/cases/cart.md` | `bash scripts/verify-2963.sh r4` | `rm -rf dist-weapp` 后 `npm run build:weapp`；fix commit 新增行扫描；§2.7 / C-01 文本断言 | weapp + 文档 | 构建 exit 0；页面 JS 命中 `pages-weapp/detail/index?id=` 与 `break-all`；`wxml` 原生 HTML 标签 0；新增禁区类 0；eslint error 0；ui/case 文档各 2 个 token 命中 | R4 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（机器可判定） |
|---|---|---|---|---|
| R1 | `fixtures.cartItem`（`instrument_id=inst-1`, available）+ 同构 rented 变体（`instrument_id=inst-2`, `stock_status=rented`，`/public/instruments/inst-2` 打桩返回 rented，避免 `checkStockStatus` 刷回 available）；`MemoryRouter initialEntries=['/cart']` + 探针路由 `/instrument` | `bash scripts/verify-2963.sh r1`（内部 `npx vitest run --config vitest.config.js scripts/page-smoke/cart-item-nav-2963.test.jsx -t 'R1-'`） | `docs/evidence/2963/R1-h5-detail-nav.txt` | `VITEST_EXIT=0`、`H5_SN_NAV=/instrument?id=inst-1`、`H5_PRICE_NAV=/instrument?id=inst-1`、`H5_COVER_NAV=/instrument?id=inst-1`、`H5_RENTED_NAV=/instrument?id=inst-2`、`H5_CHECKBOX_NO_NAV=1`、`H5_STEPPER_NO_NAV=1`、`H5_DELETE_NO_NAV=1` |
| R2 | 同 R1 fixture；平台层 mock 为 `src/platform/index.weapp` + `__envState.miniProgram=true`；`Taro.navigateTo` 由 `vi.spyOn` 拦截 | `bash scripts/verify-2963.sh r2`（`-t 'R2-'`） | `docs/evidence/2963/R2-weapp-detail-nav.txt` | `VITEST_EXIT=0`、`WEAPP_SN_NAV=/pages-weapp/detail/index?id=inst-1`、`WEAPP_RENTED_NAV=/pages-weapp/detail/index?id=inst-2`、`WEAPP_CHECKBOX_NO_NAV=1` |
| R3 | 长识别码夹具（`sn='TL-2026-0001234567890-ABCDEFG'`）+ rented 变体 + 脏条目（无 `instrument_id`/`id`）+ 「旧形态」负例节点 | `bash scripts/verify-2963.sh r3`（`-t 'R3-'` + 源码静态断言） | `docs/evidence/2963/R3-sn-full-text.txt` | `VITEST_EXIT=0`、`SN_FULL_TEXT=1`、`SN_NO_TRUNCATE=1`、`SN_WORD_BREAK=break-all`、`RENTED_SELECT_DISABLED=1`、`INVALID_ITEM_NO_NAV=1`、`NAIVE_TRUNCATE_RED=1`、`SOURCE_TRUNCATE_REMOVED=1` |
| R4 | fix commit 的 `Cart.jsx` + 干净 `dist-weapp` 产物（`pages-weapp/cart/index.js`）+ 修后 `ui.md` §2.7 / `docs/cases/cart.md` | `bash scripts/verify-2963.sh r4`（内部 `heavy-run.sh -- npm run build:weapp`） | `docs/evidence/2963/R4-weapp-artifact-docs.txt` | `WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_ROUTE=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`、`UI_DOC_NAV_SPEC=1`、`CASE_DOC_NAV_SPEC=1` |

### Assertions

- R1：`VITEST_EXIT=0`、`H5_SN_NAV=/instrument?id=inst-1`、`H5_PRICE_NAV=/instrument?id=inst-1`、`H5_COVER_NAV=/instrument?id=inst-1`、`H5_RENTED_NAV=/instrument?id=inst-2`、`H5_CHECKBOX_NO_NAV=1`、`H5_STEPPER_NO_NAV=1`、`H5_DELETE_NO_NAV=1`。
- R2：`VITEST_EXIT=0`、`WEAPP_SN_NAV=/pages-weapp/detail/index?id=inst-1`、`WEAPP_RENTED_NAV=/pages-weapp/detail/index?id=inst-2`、`WEAPP_CHECKBOX_NO_NAV=1`。
- R3：`VITEST_EXIT=0`、`SN_FULL_TEXT=1`、`SN_NO_TRUNCATE=1`、`SN_WORD_BREAK=break-all`、`RENTED_SELECT_DISABLED=1`、`INVALID_ITEM_NO_NAV=1`、`NAIVE_TRUNCATE_RED=1`、`SOURCE_TRUNCATE_REMOVED=1`。
- R4：`WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_ROUTE=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`、`UI_DOC_NAV_SPEC=1`、`CASE_DOC_NAV_SPEC=1`。
- 负例（必须判红，不得恒真）：删掉标题块的 `onClick` → `H5_SN_NAV=`（空）/探针不渲染，R1 判红；把 `openDetail` 换成 `nav('/instrument?id=')` 之类缺 id 的调用 → `H5_*_NAV` 与 `WEAPP_*_NAV` 期望值不匹配，R1/R2 判红；把点击处理挂到整行（含步进器）→ `H5_STEPPER_NO_NAV` 归 0 判红；恢复 `truncate` → `SN_NO_TRUNCATE`／`SOURCE_TRUNCATE_REMOVED` 归 0 判红，且 R3 的旧形态负例断言会被证伪失败；识别码只换行但保留 `className="truncate"` → `SN_NO_TRUNCATE` 归 0；`nav()` 的 `/instrument?` 分支写坏 → R2 `WEAPP_SN_NAV` 不等于期望路径；产物丢了内联 `break-all` → `ARTIFACT_BREAK_ALL` 归 0；引入原生 HTML 交互标签 → `WXML_NATIVE_TAG>0`；文档未改 → `UI_DOC_NAV_SPEC`／`CASE_DOC_NAV_SPEC` 归 0。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2963.sh r1 > docs/evidence/2963/R1-h5-detail-nav.txt` | `docs/evidence/2963/R1-h5-detail-nav.txt` | exit 0 且含 `VITEST_EXIT=0`、`H5_SN_NAV=/instrument?id=inst-1`、`H5_PRICE_NAV=/instrument?id=inst-1`、`H5_COVER_NAV=/instrument?id=inst-1`、`H5_RENTED_NAV=/instrument?id=inst-2`、`H5_CHECKBOX_NO_NAV=1`、`H5_STEPPER_NO_NAV=1`、`H5_DELETE_NO_NAV=1`（`@testing-library render` + `fireEvent` 后读取探针路由渲染结果） | PASS（8 项 token 全为期望值） | 点识别码/价格/封面不导航、控件区误导航、已租出行不导航 → FAIL | dev |
| R2 | `bash scripts/verify-2963.sh r2 > docs/evidence/2963/R2-weapp-detail-nav.txt` | `docs/evidence/2963/R2-weapp-detail-nav.txt` | exit 0 且含 `VITEST_EXIT=0`、`WEAPP_SN_NAV=/pages-weapp/detail/index?id=inst-1`、`WEAPP_RENTED_NAV=/pages-weapp/detail/index?id=inst-2`、`WEAPP_CHECKBOX_NO_NAV=1`（weapp 平台层真实 `render` + `Taro.navigateTo` spy） | PASS（4 项 token 全为期望值） | weapp 仍走 Taro shim 的 `/pages/instrument/index`、已租出行不可点、勾选触发导航 → FAIL | dev |
| R3 | `bash scripts/verify-2963.sh r3 > docs/evidence/2963/R3-sn-full-text.txt` | `docs/evidence/2963/R3-sn-full-text.txt` | exit 0 且含 `VITEST_EXIT=0`、`SN_FULL_TEXT=1`、`SN_NO_TRUNCATE=1`、`SN_WORD_BREAK=break-all`、`RENTED_SELECT_DISABLED=1`、`INVALID_ITEM_NO_NAV=1`、`NAIVE_TRUNCATE_RED=1`、`SOURCE_TRUNCATE_REMOVED=1`（`render` 后读 DOM 文本/内联样式 + 源码静态断言） | PASS（8 项 token 全为期望值） | 识别码仍省略、旧形态负例恒真（`NAIVE_TRUNCATE_RED` 归 0）、已租出可变选、脏条目导航到 `id=undefined` → FAIL | dev |
| R4 | `bash scripts/verify-2963.sh r4 > docs/evidence/2963/R4-weapp-artifact-docs.txt` | `docs/evidence/2963/R4-weapp-artifact-docs.txt` | exit 0 且含 `WEAPP_BUILD_EXIT=0`、`ARTIFACT_DETAIL_ROUTE=1`、`ARTIFACT_BREAK_ALL=1`、`WXML_NATIVE_TAG=0`、`FORBIDDEN_CLASS_ADDED=0`、`ESLINT_ERRORS=0`、`UI_DOC_NAV_SPEC=1`、`CASE_DOC_NAV_SPEC=1`（共享源 `Cart.jsx` 的 render 结果在 weapp 编译产物中的锚点探针 + 文档口径） | PASS（8 项 token 全为期望值） | 构建失败/产物无导航目标或无 `break-all`、wxml 出现原生 HTML 标签、新增禁区类、eslint error、文档口径缺失 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2963.sh`（`r1`–`r4`；首行 provenance、末行 `# RESULT=PASS|FAIL`、只打印 token；vitest 用 `npx vitest run --config vitest.config.js … -t 'R<k>-'` 分子集；weapp 构建经 `~/.config/opencode/scripts/heavy-run.sh` 取锁；node 22 探测缺失则 `RISK:no-node-v22` 且非 0 退出；`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2963/`）：
  - `docs/evidence/2963/R1-h5-detail-nav.txt`
  - `docs/evidence/2963/R2-weapp-detail-nav.txt`
  - `docs/evidence/2963/R3-sn-full-text.txt`
  - `docs/evidence/2963/R4-weapp-artifact-docs.txt`
- 修前红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）→ `git show <base>:frontend-mobile/src/pages/Cart.jsx` 断言基线「识别码行含 `truncate`、标题块无 `onClick`、封面被 `rentedOut` 门控」= `BASE_TRUNCATE_PRESENT=1` / `BASE_TITLE_NO_CLICK=1`，仅作红绿对照，不复制旧实现进证据。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2963 --summary-file tmp/pre-ready-2963-summary.md --changed-files tmp/pre-ready-2963-changed.txt --evidence-file docs/evidence/2963/evidence.json --report docs/evidence/2963/pre-ready-2963.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 组件单一源 = `frontend-mobile/src/pages/Cart.jsx`（`pages-weapp/cart/index.tsx` 只是薄壳，禁止第二份实现）；
  - 跨端导航 = `Cart.jsx` 的 `nav()`（weapp 目标 `/pages-weapp/detail/index` 以 `app.config.ts` 注册为准，H5 以 `App-H5.jsx` 的 `/instrument` 路由为准）；
  - 展示口径 = 本单更新后的 `docs/spec/ui/ui.md` §2.7 与 `docs/cases/cart.md` C-01；
  - weapp 样式禁区 = `AGENTS.md` §weapp 样式禁区（本单只用内联样式，不新增 Tailwind class）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -n "truncate\|cart-item-sn\|openDetail" frontend-mobile/src/pages/Cart.jsx` → 修前：识别码行含 `truncate`、无 `openDetail`；修后：识别码行无 `truncate`、出现 `openDetail` 3 处调用；
  - `grep -n "rentedOut ? undefined" frontend-mobile/src/pages/Cart.jsx` → 修前 1 处（封面门控）；修后 0 处；
  - `grep -rn "pages-weapp/detail/index?id=" frontend-mobile/src` → 修前仅 `Cart.jsx:95`（nav 映射）；修后不变（点击复用同一映射，不新增第二套路径）；
  - `git diff --stat <fix>` 只应出现 `Cart.jsx` + 新测试 + verify 脚本 + `ui.md` + `docs/cases/cart.md` + `docs/evidence/2963/*`。
- **损坏输入拒绝规则（R1–R4 必须覆盖）**：
  - 用例未对 `/public/instruments/<id>` 打桩 → `checkStockStatus` 会把本地 `rented` 刷回 `available`，「已租出」分支断言失效 → R1/R2/R3 判红（#2616/#2735 教训）；
  - `dist-weapp` 不存在或构建失败 → R4 判红（不得跳过、不得复用旧产物；r4 先 `rm -rf dist-weapp`）；
  - `dist-weapp/pages-weapp/cart/index.js` 缺失，或找不到 `pages-weapp/detail/index?id=` / `break-all` → `ARTIFACT_*` 判 0（本仓 weapp 产物是模板化渲染，样式/逻辑在页面 JS，wxml 只有 `<import>`/`<template>`）；
  - 脏条目（无 `instrument_id`/`id`）→ 必须不导航（`INVALID_ITEM_NO_NAV=1`），不得拼出 `/instrument?id=undefined`；
  - fix commit 新增行出现禁区类（`space-y`/`space-x`/分数类/变体类/透明度类/任意值 `[...]`）→ `FORBIDDEN_CLASS_ADDED>0` 判红。
- **工具盲区（必须由 Work Summary 记录）**：
  - jsdom 只证明 DOM/路由/内联样式语义，**不能**证明真机点按手感与换行视觉；真机确认属部署侧（见 Out of Scope）；
  - `npm run build:weapp` 必须 node 22（Taro v4 在 node 24 报 `module is not defined in ES module scope`）；
  - `vitest -t` 过滤按 `it` 标题子串匹配：用例必须严格以 `R1-`/`R2-`/`R3-` 前缀命名，否则子集为空会静默通过（脚本内断言 `TOKEN_COUNT` 下限兜底）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 交付范围 = 「条目非控件区点击进乐器详情」+「识别码全文可见」；实现只在共享 `Cart.jsx`，H5/weapp 同源 | 本计划锁定 |
| D2 | 导航对 `stock_status` 不做门控（含「已被租出」行），封面与信息区一致：进详情是只读动作，详情页按 `isRentable` 关闭租赁/加购；`#1659`/L-00B 只禁选中与提交 | 本计划锁定 |
| D3 | 可点区域 = 封面、标题/识别码块、阶梯价格块；**排除**勾选热区、租期加减、删除、头部动作（返回/批量删除）、去结算按钮 | 本计划锁定 |
| D4 | 识别码全文可见 = 去掉 `truncate`，改 `whiteSpace: normal` + `wordBreak: break-all`；理由：标题列可视宽度 ≈13 字符、详情页标题也单行省略 ≈26 字符，仅「点击进详情」无法保证读全码 | 本计划锁定 |
| D5 | **不改**详情页（`frontend-mobile/src/pages/Detail.jsx`、`frontend-mobile/src/pages-weapp/Detail.jsx`）标题截断策略（`#1842` 为防与押金交叠而设的单行省略）；如后续仍需详情页内展示全码，另立 Issue | 本计划锁定 |
| D6 | 勾选/合计/去结算/批量删除/分组/库存刷新/游客合并逻辑一律不改（R3 只做不回退断言） | 本计划锁定 |
| D7 | 文档同步：`docs/spec/ui/ui.md` §2.7 新增「条目点击进详情 + 识别码全文」；`docs/cases/cart.md` C-01 增补 step 与规则 | 本计划锁定 |
| D8 | 证据全部由 `scripts/verify-2963.sh` 生成；重命令（`npm run build:weapp`）经 `heavy-run.sh` 取锁；`tmp/` 不作证据；`npm run smoke`（全量页面烟测）作为 Work Summary 的必跑验证但不作为合同行（独立 Issue 的 P5 由 pre-ready 全量门禁承担） | 本计划锁定 |
| D9 | 脏条目（缺 `instrument_id`/`id`）不导航（`openDetail` 内守卫），不改其它脏数据处理 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest + `@testing-library` `render`/`fireEvent` 真实渲染 H5 共享组件，读探针路由渲染结果判定导航目标 |
| R2 | render | 同上，平台层切换为 `index.weapp` 实现并 spy `Taro.navigateTo`，断言 weapp 目标路径 |
| R3 | render | `render` 后读 DOM 文本/内联样式，判定识别码全文与勾选语义不回退；含旧形态负例自证伪 |
| R4 | build | `npm run build:weapp` 产物锚点探针 + wxml 原生标签扫描 + 禁区类 diff + 定向 eslint + 文档口径断言 |

### Out of Scope

- 详情页标题/识别码展示改版（D5，另立 Issue）。
- 购物车其它视觉改版（勾选框、分组头、底部结算栏、批量删除入口）。
- 真机 iOS/Android 点按手感与换行视觉截图确认（部署侧，收口时按需建 `waitForConfirm` 跟踪 Issue，不计入合同行）。
- weapp 副本实现（`pages-weapp/cart` 保持薄壳；出现副本漂移另立收敛 Issue）。
- 购物车数据层（storage key、合并去重、库存刷新）与后端接口变更。

### Dependencies

- 无

### Workload

- Size: M
- Basis: 1 个实现文件（`Cart.jsx`）+ 1 个新渲染用例 + 1 个证据脚本 + 2 份文档（`ui.md` §2.7、`docs/cases/cart.md`）+ 4 条证据行；无接口/数据/迁移变更；无跨仓阻塞
- Confidence: high

### Files（变更文件清单）

- `frontend-mobile/src/pages/Cart.jsx`
- `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`
- `scripts/verify-2963.sh`
- `docs/spec/ui/ui.md`
- `docs/cases/cart.md`
- `docs/evidence/2963/plan.md`
- `docs/evidence/2963/R1-h5-detail-nav.txt`
- `docs/evidence/2963/R2-weapp-detail-nav.txt`
- `docs/evidence/2963/R3-sn-full-text.txt`
- `docs/evidence/2963/R4-weapp-artifact-docs.txt`
- `docs/evidence/2963/evidence.json`
- `docs/evidence/2963/pre-ready-2963.json`

### Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.7「购物车页」 | 只描述分组/删除/阶梯计价/押金/合并/下单/勾选视觉/胶囊/批量删除/已租出标签；未提条目点击进详情，也未规定识别码展示口径 | 新增两条用户可见契约：① **条目点击进详情**——封面、识别码块、阶梯价格块均可点，H5 `navigate('/instrument?id=<instrument_id>')`、weapp `Taro.navigateTo('/pages-weapp/detail/index?id=<id>')`；勾选/加减/删除/头部动作/去结算不触发；`stock_status` 不门控浏览（已租出行同样可进详情）；② **识别码全文**——标题列 SN 不得单行省略，允许换行（`whiteSpace: normal` + `wordBreak: break-all`） | Issue 明确要求条目可点进详情；仅加点击无法保证读全码（购物车 ≈13 字符、详情页 ≈26 字符均省略），规格必须与实现同口径，否则 plan-lint `E_SEMANTICS_AUTHORITY` 与 R4 文档断言相互矛盾 |

Model: DeepSeek V4.1 Flash 1017

