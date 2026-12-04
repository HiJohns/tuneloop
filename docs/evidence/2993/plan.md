## Accepted Plan — #2993 首页价格排序取数瘦身 + 实例缓存（Rev 2）

**Tags**: perf, code:js, code:cross-platform, doc

> **Rev 2 变更（回应 Escalation Packet · `root_cause: plan_gap`，仅补计划，不改实现范围）**
>
> 1. **基线红已核实并登记**：`origin/develop @ 8bb46ef05` 全量 `npm run smoke` = 1 failed | 32 passed（文件）、
>    11 failed | 169 passed（用例），唯一红文件为 `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`
>    （`waitForItems` 取到 0 个条目）。根因：#2962 在 `Cart.jsx` 增加 `isStaffRole()` 门控，而全局
>    `page-smoke/setup.js` 的 `beforeEach` 注入的是**员工令牌**；同目录另外 3 个购物车用例已改用
>    `customerToken()`，该文件是唯一漏网 → 与本单改动无关。**另立 #2994** 修复基线红。
> 2. **R8 口径改为「定向冒烟」**：只跑本单新增/改动的两个用例文件 + 改动文件 eslint，并登记 baseline-red
>    排除集合（恰好 1 个文件、绑定 #2994）；**全量 `npm run smoke` / `npm run build` 交批次 gate #2450**。
>    这也修正了 Rev 1 的行级命令越界（行级命令不得跑整包套件，见 `verification-matrix.md` §9.2 / #2651）。
> 3. **§1 开工基线复核**：基线 commit 更新为 `8bb46ef05`；`npm run smoke` 不再是前置（基线即红），
>    改为定向冒烟前置 + baseline-red 登记不扩面。
> 4. **新增 `### Baseline Red Register`**（红样、根因、排除范围、跟踪单、批次归属），正文其余实现/验收面
>    （R1–R7、R9、R10、Out of Scope、Files）**一字不改**。
> 5. 排除集合固定为 1 个文件并绑定 #2994；**禁止**扩大排除集合来迁就基线（Rev 2 的 D11 锁定）。

> **Architect 裁定摘要（develop @ `8bb46ef05`；Rev 1 基线 `21fd2f231`，`frontend-mobile/src/**` 无变化）**
>
> 1. **瓶颈已核实（静态 + Issue 实测数据）**：`fetchAllSorted` 是 `for(;;)` **串行**翻页，
>    `pageSize=100` → 221 件 = **3 次串行**（server 0.88s + 3×RTT）；且每次排序把 221 条
>    **完整 payload**（含 `images`/`description`/`site_*`，共 285 KB）一次性塞进组件 state。
> 2. **本单只做「取数层 + 内存层」**：① 首屏页取 `total` 后**其余页并发**（3 轮 → 2 轮）；
>    ② state 载荷按卡片白名单**裁剪**（`images` 只留首图）；③ 分类级**实例缓存**（TTL 60s，LRU 3）；
>    ④ 可选**计时点**（默认关闭），供 Owner 用真机复测定位剩余耗时归属。
> 3. **不改用户可见契约**：三态胶囊、排序口径（`getHomeDisplayPrice` 唯一口径）、回顶、
>    失败回退、默认模式 50 条/页无限滚动**全部保持**；价格模式仍是「全量拉取 + 一次性渲染」，
>    不引入本地分页/分片 setData（`docs/spec/ui/ui.md:389` 口径保持不变）。
> 4. **不改后端**：`/api/public/instruments`、`maxPageSize=100`、响应字段一字不动；
>    `fields=summary` 投影与服务端排序**不在本单**（改 #2355「不改后端 API、客户端排序」既定口径，需另立 Issue）。
> 5. **渲染占比未知 → 用实测决定 S2**：本单验收为可机器判定的**代理指标**（轮次 3→2、载荷比 ≤0.75、
>    重复切换 0 请求）。真机 ≤1.5s 由 Owner 在预生产体验版用 HAR（#2451 方法）+ 计时点回评；
>    若未达标，按 D9 另立 S2（本地分页需先 Core Update `ui.md`；服务端排序需先改 #2355 口径），**不得静默收口**。

### 0. 现状判定（逐条实测）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/Home.jsx:183-212` | `fetchAllSorted`：`for(;;)` 逐页 `await apiFetch`，`SORT_PAGE_SIZE=100` | **串行 3 轮** → 改为「首页 + 并发剩余页」 |
| 2 | `frontend-mobile/src/pages-weapp/Home.jsx:302-331` | 同上（双端同构副本） | 同上 |
| 3 | `frontend-mobile/src/utils/homeSort.js:17-18` | `SORT_PAGE_SIZE=100`、`MAX_SORT_PAGES=100` | 保持 |
| 4 | `frontend-mobile/src/utils/homeSort.js:42-52` | `shouldFetchNextPage`（页码上限 + 未取满判定） | **保持**（既有单测断言不翻转，新 helper 复用） |
| 5 | `frontend-mobile/src/utils/homeSort.js:54-69` | `normalizeHomeInstrumentPages`：去重 + 过滤 `archived/lost` | 保持，其后接裁剪 |
| 6 | `Home.jsx:221-222` / `pages-weapp/Home.jsx:340-341` | 全量结果**原样**写入 `fullInstrumentsRef` 与 `setInstruments`（无裁剪） | 改为裁剪后入库 |
| 7 | `Home.jsx:295-334` / `pages-weapp/Home.jsx:452-490` | `handleSortToggle`：失败 `catch` → 恢复 `sortModeRef` + toast；**不写缓存**（现状无缓存） | 失败语义**保持**，新增「失败不写缓存」 |
| 8 | `pages-weapp/Home.jsx:394-426` | `useDidShow`：非首次 show → `fetchInstruments()` 重取 | **必须**在重取前清缓存（Issue「返回页面即失效」） |
| 9 | `frontend-mobile/src/pages/Home.jsx:81-92,259-263` | H5 无 `useDidShow`，离开即卸载（组件实例销毁） | 缓存放**实例 ref** ⇒ 重挂载天然失效 |
| 10 | `frontend-mobile/src/services/...`（无） | 仓库内**无**首页列表缓存模块 | 新增 `homeListCache.js`（纯函数工厂，可注入时钟） |
| 11 | `frontend-mobile/scripts/page-smoke/taro-stub.js:14` | `useDidShow` 只在挂载时跑一次，**无法**模拟「返回页面」 | 追加回调注册表 + `__fireDidShow()`（向后兼容） |
| 12 | `frontend-mobile/vitest.config.js:19` | `include: ['scripts/page-smoke/**/*.test.jsx']` | 新缓存单测文件名必须 `.test.jsx` |
| 13 | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | 已有 3 态/回顶/失败回退/布局断言（H5 + weapp） | **全部保持**，本单只追加用例 |
| 14 | `docs/spec/ui/ui.md:389` | 「数据：价格模式全量 100/页按 `total` 翻页；默认模式 50/页无限滚动；失败回退……」 | 用户可见契约**不变** → 不改 |
| 15 | `docs/topics/frontpage.md:190-209` | §2.6 价格排序：未记录并发/裁剪/缓存 | 需同步（非核心文档） |
| 16 | `docs/cases/h5-weapp-differences.md:47,52-55` | A21「全量拉取/失败回退语义两端须一致」；§2.1 已核对一致行为表 | 新增 §2.1 parity 登记行（本单两端语义等价） |
| 17 | `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（基线 `8bb46ef05`） | 全量 `npm run smoke` = 1 failed / 32 passed（文件）、11 failed / 169 passed（用例）；该文件 11 用例超时（`waitForItems` 取到 0 个条目） | **基线红，与本单无关** → 登记于 `### Baseline Red Register`，另立 #2994 修复 |
| 18 | `frontend-mobile/scripts/page-smoke/setup.js:36-38` | `beforeEach` 全局写入 `makeToken()`（员工令牌：`role=STAFF` + 非空 `oid`/`tid`）；同目录 3 个购物车用例已显式改用 `customerToken()` | 本单新增用例**必须**显式声明所需身份（纯函数用例不受影响），不得依赖全局令牌 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 后端契约 = `backend/main.go:272` 注册的公共列表端点在 `backend/handlers/public.go:53-217` 的实现
     （`pageSize` 上限由 `backend/handlers/pagination_helpers.go:3` 的 `maxPageSize = 100` 决定）；
  2. 排序/展示价唯一口径 = `frontend-mobile/src/utils/homeSort.js::getHomeDisplayPrice`（#2355）；
  3. 用户可见契约 = `docs/spec/ui/ui.md:377-391`（本单**不改**，只作为「不得漂移」的对照）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect，不自行扩围）：
  1. **定向冒烟全绿**（Node 22）：`cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/home-sort.test.jsx`
     → `failed 0`（本单要改的两个页面/工具所对应的既有用例，改前必须绿）；
  1b. **全量 `npm run smoke` 不作为本单前置**：基线（`8bb46ef05`）已知 **1 红文件 / 11 红用例**，
     红文件 = `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`，根因与跟踪见
     `### Baseline Red Register` + #2994。**除该 1 个文件外**其余 32 个文件必须绿；
  1c. 若开工时红文件集合**不是**恰好 `{cart-item-nav-2963.test.jsx}` → `PRECONDITION_FAIL`（回 Architect，
     禁止把新红文件加入排除集合）；
  2. `grep -n "for (;;)" frontend-mobile/src/pages/Home.jsx frontend-mobile/src/pages-weapp/Home.jsx` = **2 处**
     （证明串行翻页仍是现状，未被他人改动）；
  3. `grep -rn "homeListCache\|__fireDidShow" frontend-mobile/src` = **0**（命名未被占用）。
- **损坏输入拒绝规则**：
  1. 若 `/api/public/instruments` 响应缺 `total`（`Number(result.data?.total) || 0`）→ 保持**串行不退化为错**：
     只取第 1 页并按 `shouldFetchNextPage` 语义收尾（不得并发猜页数）；
  2. 若裁剪后 `pricing` / `daily_rate_cents` / `stock_status` 缺失 → 裁剪函数**必须原样保留**这些键，
     否则排序价会与卡片展示价脱钩（#2355 红线）→ 单测 R3 直接红；
  3. 若实测并发请求被平台限流（weapp 并发上限 10）→ 本单最多并发 `MAX_SORT_PAGES-1` 页，实测 221 件只并发 2 个。
- **工具盲区（显式登记）**：
  1. jsdom **无法**测量真机耗时 / setData 体积 —— 本单用「请求轮次」「并发度」「载荷字节比」做代理证据，
     真机毫秒数必须由 Owner 回评（§12）；
  2. jsdom 的 `ScrollView` 是 `div` 垫片，`scrollHeight` 恒 0 —— 本单**不**改触底加载，故不依赖它；
  3. weapp `useDidShow` 在垫片里只跑一次 → 用 R6 的 `__fireDidShow()` 显式触发第二次；
  4. 计时点默认关闭，开启方式 `storage.home_perf='1'`（真机 vConsole / Remote Debug 可读）。

### Baseline Red Register

| 项 | 值 |
|---|---|
| 基线 commit | `origin/develop @ 8bb46ef05`（`frontend-mobile/src/**` 与 `21fd2f231` 相同，仅多一个 docs 提交，行号未漂移） |
| 红样（全量 `npm run smoke`） | 1 failed / 32 passed（文件）、11 failed / 169 passed（用例），exit 1 |
| 红文件（**唯一**） | `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx` |
| 失败形态 | 11 个用例全部在 `waitForItems`（该文件 `:92`）超时：`byTestId` 取到 0 个购物车条目（`expected +0 to be 1`） |
| 根因 | #2962（`2fc02e9a2`）在 `frontend-mobile/src/pages/Cart.jsx:352-378` 新增 `isStaffRole()` 门控 → 员工身份只渲染 `cart-staff-blocked`；而全局 `frontend-mobile/scripts/page-smoke/setup.js:36-38` 的 `beforeEach` 注入 `makeToken()`（员工令牌），该用例文件（`0a3c4fbbc` 引入，早于门控落地）未像同目录 3 个购物车用例（`cart-checkbox-2616` / `cart-header-2616` / `cart-rented-out-label-2735`）那样改用 `customerToken()` |
| 与本单的关系 | **无关**：本单只改首页取数/裁剪/缓存 + `taro-stub` + 新增纯函数；不改 `Cart.jsx`，不改 `setup.js` 的全局令牌，不碰该用例文件 |
| 排除范围（**锁定**） | 恰好 1 个文件（上述）；**禁止扩面**：若开工或验收时红文件集合 ≠ 该 1 个文件 → `PRECONDITION_FAIL`，回 Architect（D11） |
| 跟踪单 | #2994（`bug` + `status:todo` + `from:gate`）：补 `customerToken()` 后该文件转绿，全量 smoke 恢复 33/33 |
| 全量回归归属 | 批次 gate #2450（`Gate Scope: local` 的绑定看板）：全量 `npm run smoke` / `npm run build` 在批次波次执行，本单不重复 |

- 红样来自 claim 时在干净 worktree（未做任何改动）的实测：`cd frontend-mobile && nvm use 22 && npm run smoke`
  （日志 `tmp/smoke-baseline-2993.log`，临时文件，不作为持久证据）。R8 只断言**排除集合大小与跟踪单号**
  以及定向冒烟结果，不编造运行时全量计数。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `frontend-mobile/src/utils/homeSort.js` | 新增纯函数：`HOME_CARD_FIELDS`（卡片白名单）、`trimHomeInstrument` / `trimHomeInstruments`（`images` 归一为 ≤1 元素数组，其余键按白名单保留）、`planPriceFetchPages({ total, pageSize, firstPageCount, maxPages })` → `{ pages: number[], truncated: boolean }`（复用 `shouldFetchNextPage` 判定首页后是否还有余页；`needed > maxPages` 时 `truncated=true`）。**既有导出全部保持**（`SORT_MODE` / `SORT_LABEL` / `SORT_PAGE_SIZE` / `MAX_SORT_PAGES` / `nextSortMode` / `computeMenuAvailWidth` / `getHomeDisplayPrice` / `normalizeHomeInstrumentPages` / `shouldFetchNextPage` / `sortHomeInstruments` 逻辑一字不动） |
| C2 | `frontend-mobile/src/utils/homeListCache.js`（新增） | `HOME_LIST_CACHE_TTL_MS=60000`、`HOME_LIST_CACHE_MAX_ENTRIES=3`、`homeListCacheKey({ tenant, categoryId })` → `tenant|categoryId`（空值归一为空串）；`createHomeListCache({ ttlMs, maxEntries, now })` 返回 `{ get, set, clear, size }`：`get` 命中刷新 LRU 序、过期删除并返回 `null`；`set` 超上限淘汰最久未用；`now` 可注入（单测确定性） |
| C3 | `frontend-mobile/src/utils/homePerf.js`（新增） | `isHomePerfEnabled(storageRef)`（`home_perf === '1'`，异常返回 `false`）+ `createHomePerfMeter(enabled)` → `{ mark(name), dump() }`：关闭时 `mark`/`dump` 为**空操作**，开启时累计 `t0_sort_click` / `t1_pages_loaded` / `t2_sorted` / `t3_rendered` 并以单条 `[home-perf]` 输出（不落 storage、不上报） |
| C4 | `frontend-mobile/src/pages/Home.jsx` | ① `fetchAllSorted`：先查实例缓存（key = `tenant|category_id`）→ 命中直接返回；未命中取第 1 页 → `planPriceFetchPages` → `Promise.all` 并取余页（`truncated` → throw `too many pages`；`received < total` → throw `incomplete list`）→ `normalize` → `trim` → 写缓存；请求序号 `requestSeqRef` 判定**保持**；② `fetchDefaultPage` 成功后 `cache.clear()`；③ 新增 `listCacheRef`（`useRef`，实例级）；④ 计时点接入 `handleSortToggle`（t0/t1/t2/t3）；⑤ 渲染路径**不动** |
| C5 | `frontend-mobile/src/pages-weapp/Home.jsx` | 同 C4；另在 `useDidShow` 的「非首次 show」分支里 `cache.clear()` **先于** `fetchInstruments()`；`loadingMore`/`hasMore`/回顶逻辑**不动** |
| C6 | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | 追加 5 组用例：并发轮次（R1）、并行页失败回退（R2）、裁剪白名单（R3，纯函数）、缓存命中 0 请求（R4，H5+weapp）、返回失效（R6，weapp `__fireDidShow` + H5 重挂载）。用例内 `console.log` 输出 §5 的 token 供 `verify-2993.sh` grep |
| C7 | `frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx`（新增） | 缓存模块单测：TTL 命中/过期、LRU 淘汰、key 组合（tenant/category/空值）、`clear()`（R5） |
| C8 | `frontend-mobile/scripts/page-smoke/taro-stub.js` | `useDidShow` 改为「注册 + 首挂载即调用 + 卸载注销」，新增 `__fireDidShow()`（挂在 `Taro` 对象上）；既有行为不变（其余用例零影响） |
| C9 | `scripts/verify-2993.sh`（新增） | 证据 runner：`r1..r10`，每行写 `docs/evidence/2993/<artifact>`，首行 provenance，末行 `# RESULT=PASS/FAIL`；重命令（定向 vitest / eslint）经 `scripts/heavy-run.sh`；Node 必须 22（否则 exit 2）；工作树脏（排除 `docs/evidence/2993`、`tmp`）→ exit 3。**`r8` 只跑定向套件**（`home-sort.test.jsx` + `home-list-cache.test.jsx`）与改动文件 eslint，并打印 baseline-red 排除登记（恰好 1 文件 + #2994）；**禁止**在 `r8` 内执行全量 `npm run smoke`（交批次 #2450） |
| C10 | `docs/topics/frontpage.md` | §2.6 增补「取数并发」「卡片载荷白名单」「实例缓存 TTL/失效」「计时点开关」四段；三态/口径/回顶/失败回退原文保持 |
| C11 | `docs/cases/h5-weapp-differences.md` | §2.1「已核对一致的行为」新增一行：首页价格排序缓存两端等价（H5 重挂载失效 ≡ weapp `useDidShow` 失效，TTL 60s，均 0 请求命中后 ≤60s 陈旧上限） |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `shouldFetchNextPage` 四条边界（`home-sort.test.jsx:181-187`） | 通过 | **保持**（逻辑不动，新 helper 复用） | §0 #4 |
| F2 | `normalizeHomeInstrumentPages` 去重/过滤（`:189-197`） | 通过 | **保持**（裁剪在其后叠加，不改其语义） | §0 #5 |
| F3 | `sortHomeInstruments` 三序 + 同价 SN 稳定（`:199-207`） | 通过 | **保持**（展示价口径未改） | §0 #3 |
| F4 | H5 / weapp 三态切换、跨分类保留、重挂载恢复默认（`:221-307`） | 通过 | **保持**（仅请求轮次变化，断言不涉及轮次） | §0 #13 |
| F5 | 全量排序失败 → 恢复原模式 + 原列表 + toast（`:255-266`） | 通过 | **保持**，并新增负例（并行页失败同样不提交部分结果） | §0 #7 |
| F6 | 「价格模式不分页加载（`loadMore` no-op）」 | 文档+实现 | **保持**（本单不做本地分页） | `frontpage.md:199` |
| F7 | 价格模式单次全量取数的**轮次** | 3 轮串行（未断言） | **变更**：2 轮（第 1 页串行 → 其余并发）；新增 R1 断言 | Issue「并行分页」 |
| F8 | state 中的乐器对象**字段集** | 全字段（未断言） | **变更**：白名单（`images` ≤1）；新增 R3 断言 | Issue「3b 裁剪」 |
| F9 | 重复进入同一分类的取数 | 每次 3 请求（未断言） | **变更**：TTL 60s 内 0 请求；新增 R4/R5/R6 断言 | Issue「5 缓存」 |

> 注：F7–F9 属于**新增能力**，不存在与新语义相反的旧断言，故无「翻转」行；F1–F6 全部保持不动。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 取数改「首屏页串行 + 其余页并发」：221 件 = 3 请求、**2 轮**、最大并发 2 | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | `bash scripts/verify-2993.sh r1` | 价格模式 asc 首次切换（fixture 3 页：100/100/21） | H5 + weapp（同构用例） | `R1_REQUESTS=3`、`R1_ROUNDS=2`、`R1_MAX_INFLIGHT=2`、`R1_ITEMS=221`、`R1_OK=1` | R1 |
| R2 任一并发页失败：不提交部分结果、模式与列表回退、toast | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | `bash scripts/verify-2993.sh r2` | 价格模式 asc，第 3 页返回 `code=50000` | H5 + weapp | `R2_PRICE_REQUESTS=3`、`R2_ITEMS=50`、`R2_LABEL=default`、`R2_TOAST=1`、`R2_OK=1` | R2 |
| R3 卡片载荷白名单：键集固定、`images` ≤1、`pricing`/`daily_rate_cents`/`stock_status` 保留、字节比 ≤0.75 | `frontend-mobile/src/utils/homeSort.js`、`frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | `bash scripts/verify-2993.sh r3` | 纯函数（重载荷 fixture：`description` 8KB + `site_*` + `images` 4 张） | Node（纯函数） | `R3_KEYS=11`、`R3_IMAGES_MAX=1`、`R3_PRICING_KEPT=1`、`R3_BYTES_RATIO_OK=1`、`R3_DROPPED=3`、`R3_OK=1` | R3 |
| R4 分类级实例缓存：回切同分类排序 **0 请求**，排序结果与首次一致 | `frontend-mobile/src/utils/homeListCache.js`、`frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | `bash scripts/verify-2993.sh r4` | 全部 → asc（3 请求）→ 切分类（3 请求）→ 切回（0 请求） | H5 + weapp | `R4_H5_HIT_REQUESTS=0`、`R4_WEAPP_HIT_REQUESTS=0`、`R4_H5_ORDER_STABLE=1`、`R4_WEAPP_ORDER_STABLE=1`、`R4_OK=1` | R4 |
| R5 缓存 TTL 60s / LRU 3 / key 组合 | `frontend-mobile/src/utils/homeListCache.js`、`frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx` | `bash scripts/verify-2993.sh r5` | 注入时钟 t0/t0+59s/t0+61s；4 个 key 依次写入 | Node（纯函数） | `R5_TTL_HIT=1`、`R5_TTL_EXPIRED_MISS=1`、`R5_LRU_EVICTED=1`、`R5_KEY_TENANT=1`、`R5_KEY_EMPTY=1`、`R5_CLEAR_EMPTIES=1`、`R5_OK=1` | R5 |
| R6 返回页面即失效：weapp `useDidShow` 清缓存后重取；H5 重挂载不复用旧缓存 | `frontend-mobile/scripts/page-smoke/taro-stub.js`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/pages/Home.jsx` | `bash scripts/verify-2993.sh r6` | 缓存已填充后触发第二次 show / 重新挂载 | H5 + weapp | `R6_WEAPP_DIDSHOW_REFETCH=3`、`R6_WEAPP_CACHE_CLEARED=1`、`R6_H5_REMOUNT_HIT_REQUESTS=0`、`R6_OK=1` | R6 |
| R7 计时点默认关闭零副作用、开启时输出 4 个 mark | `frontend-mobile/src/utils/homePerf.js`、`frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx` | `bash scripts/verify-2993.sh r7` | `home_perf` 未设置 / `='1'` | Node（纯函数） | `R7_DISABLED_LOGS=0`、`R7_ENABLED_MARKS=4`、`R7_MARK_KEYS=4`、`R7_OK=1` | R7 |
| R8 强制验证：定向页面冒烟（本单 2 个用例文件）+ 改动文件 lint + baseline-red 排除登记 | `frontend-mobile`（定向冒烟）、6 个改动源文件（eslint） | `bash scripts/verify-2993.sh r8` | 修后工作树（Node 22） | H5 + weapp（jsdom 垫片） | `R8_TARGETED_FILES=2`、`R8_TARGETED_FAILED=0`、`R8_ESLINT_ERRORS=0`、`R8_BASELINE_EXCLUDED=1`、`R8_BASELINE_EXCLUDED_REF=2994`、`R8_OK=1` | R8 |
| R9 文档口径：并发取数 / 载荷白名单 / 缓存 TTL 与失效 / 两端等价登记 | `docs/topics/frontpage.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-2993.sh r9` | 修后文档只读 token 断言 | 文档 | `R9_DOC_PARALLEL=1`、`R9_DOC_TRIM=1`、`R9_DOC_CACHE_TTL=1`、`R9_DOC_PARITY=1`、`R9_OK=1` | R9 |
| R10 pre-ready 门禁（静态 + 证据 + 门禁） | `docs/evidence/2993/pre-ready-2993.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2993 --summary-file docs/evidence/2993/work-summary.md --changed-files docs/evidence/2993/changed-files.txt --evidence-file docs/evidence/2993/evidence.json --report docs/evidence/2993/pre-ready-2993.json` | 修后 HEAD 干净树 + 已 push `origin/issue-2993` | 仓库 + 门禁 | `summary.result=PASS`、`fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 | R10 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2993.sh r1` | `docs/evidence/2993/R1-parallel.txt` | exit 0；产物首行 provenance；含 `R1_REQUESTS=3`、`R1_ROUNDS=2`、`R1_MAX_INFLIGHT=2`、`R1_ITEMS=221`、`R1_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 首屏仍串行（轮次为 3）或并发度仅为 1 或渲染条目非 221 或末行非 PASS → 失败 | dev |
| R2 | `bash scripts/verify-2993.sh r2` | `docs/evidence/2993/R2-failure.txt` | exit 0；含 `R2_PRICE_REQUESTS=3`、`R2_ITEMS=50`、`R2_LABEL=default`、`R2_TOAST=1`、`R2_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 提交了部分结果（渲染条目为 200）或胶囊未回退（仍停在 asc）或未提示 toast → 失败 | dev |
| R3 | `bash scripts/verify-2993.sh r3` | `docs/evidence/2993/R3-trim.txt` | exit 0；含 `R3_KEYS=11`、`R3_IMAGES_MAX=1`、`R3_PRICING_KEPT=1`、`R3_BYTES_RATIO_OK=1`、`R3_DROPPED=3`、`R3_OK=1`；末行 `# RESULT=PASS` | 6 个 token 全为期望值 | 展示价脱钩（`pricing` 被裁掉）或 `images` 超过 1 张或字节比未下降 → 失败 | dev |
| R4 | `bash scripts/verify-2993.sh r4` | `docs/evidence/2993/R4-cache-hit.txt` | exit 0；含 `R4_H5_HIT_REQUESTS=0`、`R4_WEAPP_HIT_REQUESTS=0`、`R4_H5_ORDER_STABLE=1`、`R4_WEAPP_ORDER_STABLE=1`、`R4_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 命中后仍发 3 次请求（缓存未生效）或回切后顺序与首次不一致 → 失败 | dev |
| R5 | `bash scripts/verify-2993.sh r5` | `docs/evidence/2993/R5-cache-unit.txt` | exit 0；含 `R5_TTL_HIT=1`、`R5_TTL_EXPIRED_MISS=1`、`R5_LRU_EVICTED=1`、`R5_KEY_TENANT=1`、`R5_KEY_EMPTY=1`、`R5_CLEAR_EMPTIES=1`、`R5_OK=1`；末行 `# RESULT=PASS` | 7 个 token 全为期望值 | 过期仍命中或 LRU 不淘汰或 key 不区分 tenant → 失败 | dev |
| R6 | `bash scripts/verify-2993.sh r6` | `docs/evidence/2993/R6-invalidation.txt` | exit 0；jsdom `render(` + `fireEvent` + `screen` 计数；含 `R6_WEAPP_DIDSHOW_REFETCH=3`、`R6_WEAPP_CACHE_CLEARED=1`、`R6_H5_REMOUNT_HIT_REQUESTS=0`、`R6_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | weapp 第二次 show 未重取（被缓存挡住）或 H5 重挂载复用旧缓存 → 失败 | dev |
| R7 | `bash scripts/verify-2993.sh r7` | `docs/evidence/2993/R7-perf-meter.txt` | exit 0；含 `R7_DISABLED_LOGS=0`、`R7_ENABLED_MARKS=4`、`R7_MARK_KEYS=4`、`R7_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | 关闭态仍打日志（`R7_DISABLED_LOGS>0`）或开启态 mark 不足 4 个 → 失败 | dev |
| R8 | `bash scripts/verify-2993.sh r8` | `docs/evidence/2993/R8-verify.txt` | exit 0；含 `R8_TARGETED_FILES=2`、`R8_TARGETED_FAILED=0`、`R8_ESLINT_ERRORS=0`、`R8_BASELINE_EXCLUDED=1`、`R8_BASELINE_EXCLUDED_REF=2994`、`R8_OK=1`；末行 `# RESULT=PASS` | 6 个 token 全为期望值 | 定向用例出现失败（`TARGETED_FAILED>0`）或 eslint error>0 或排除集合不等于 1 个文件 / 未绑定 #2994 / 该行执行了全量 smoke → 失败 | dev |
| R9 | `bash scripts/verify-2993.sh r9` | `docs/evidence/2993/R9-doc.txt` | exit 0；含 `R9_DOC_PARALLEL=1`、`R9_DOC_TRIM=1`、`R9_DOC_CACHE_TTL=1`、`R9_DOC_PARITY=1`、`R9_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 文档未记录并发或缓存 TTL 或缺失两端等价登记 → 失败 | dev |
| R10 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2993 --summary-file docs/evidence/2993/work-summary.md --changed-files docs/evidence/2993/changed-files.txt --evidence-file docs/evidence/2993/evidence.json --report docs/evidence/2993/pre-ready-2993.json` | `docs/evidence/2993/pre-ready-2993.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行 / P13 未 push / P14 provenance 失配 / P5 `E_GATE_SCOPE_UNBOUND`） → 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 3 页共 221 条（100/100/21），`fetch` 桩记录 in-flight 与启动轮次；page1 5ms、其余 20ms 后 resolve | 首页价格胶囊点击 → `Home.fetchAllSorted`（`pages/Home.jsx`、`pages-weapp/Home.jsx`） | `docs/evidence/2993/R1-parallel.txt` |
| R2 | 同上 3 页，第 3 页 `code=50000` | 同上（asc 首次切换失败路径） | `docs/evidence/2993/R2-failure.txt` |
| R3 | 单条重载荷对象：`description` 8KB、`site_name/site_address/site_phone`、`images` 4 张 | 纯函数 `trimHomeInstrument`（`utils/homeSort.js`） | `docs/evidence/2993/R3-trim.txt` |
| R4 | 2 个分类 × 1 页 100 条；同一实例内 A→asc→B→A | 分类点击 + 价格胶囊点击（同 R1 入口） | `docs/evidence/2993/R4-cache-hit.txt` |
| R5 | 注入 `now`：t0 / t0+59_000 / t0+61_000；4 个 key 顺序写入（上限 3） | 纯函数 `createHomeListCache`（`utils/homeListCache.js`） | `docs/evidence/2993/R5-cache-unit.txt` |
| R6 | 缓存已填充后：weapp 触发 `Taro.__fireDidShow()`；H5 `cleanup()` 后重新 `render` | `pages-weapp/Home.jsx` 的 did-show 分支 / H5 组件重挂载 | `docs/evidence/2993/R6-invalidation.txt` |
| R7 | 关闭态（`home_perf` 未设）+ 开启态（`home_perf='1'`） | 纯函数 `createHomePerfMeter`（`utils/homePerf.js`） | `docs/evidence/2993/R7-perf-meter.txt` |
| R8 | 修后工作树（Node 22），定向 vitest：`home-sort.test.jsx` + `home-list-cache.test.jsx` + 6 个改动源文件 eslint；baseline-red 排除登记恰好 1 文件（#2994） | `npx vitest run`（两个文件）/ `npx eslint`（`verify-2993.sh r8`） | `docs/evidence/2993/R8-verify.txt` |
| R9 | 修后 `frontpage.md` §2.6 与 `h5-weapp-differences.md` §2.1 | 只读 token 断言（`verify-2993.sh r9`） | `docs/evidence/2993/R9-doc.txt` |
| R10 | 修后 HEAD（干净树、已 push `origin/issue-2993`） | `pre-ready-check.sh` | `docs/evidence/2993/pre-ready-2993.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=<含 fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build/commit/dirty` 逐字一致（P14）。
- **自检结论**：每份文本产物末行必须为 `# RESULT=PASS`（runner 自检行），且 `<RN>_OK=1` 存在。
- **R1**：`R1_REQUESTS=3` 且 `R1_ROUNDS=2` 且 `R1_MAX_INFLIGHT=2` 且 `R1_ITEMS=221`（负例：轮次仍为 3、并发度仅为 1、条目数非 221）。
- **R2**：`R2_PRICE_REQUESTS=3`、`R2_ITEMS=50`、`R2_LABEL=default`、`R2_TOAST=1`（负例：渲染条目为 200、胶囊停在 asc、无 toast）。
- **R3**：`R3_KEYS=11`（白名单键数恒定）、`R3_IMAGES_MAX=1`、`R3_PRICING_KEPT=1`、`R3_BYTES_RATIO_OK=1`、`R3_DROPPED=3`（`description`/`site_address`/`images[1..]` 不得出现）。
- **R4**：命中后请求增量为 0（`R4_H5_HIT_REQUESTS=0` / `R4_WEAPP_HIT_REQUESTS=0`），且回切顺序与首次 asc 逐字相同（`R4_*_ORDER_STABLE=1`）。
- **R5**：`TTL_HIT=1` 且 `TTL_EXPIRED_MISS=1` 且 `LRU_EVICTED=1` 且 `KEY_TENANT=1` 且 `KEY_EMPTY=1` 且 `CLEAR_EMPTIES=1`。
- **R6**：weapp 第二次 show 触发 3 次重取（`DIDSHOW_REFETCH=3`）且缓存已清（`CACHE_CLEARED=1`）；H5 重挂载命中数 0。
- **R7**：关闭态日志 0 条；开启态 4 个 mark 且键集合恰为 `t0_sort_click`/`t1_pages_loaded`/`t2_sorted`/`t3_rendered`。
- **R8**：`TARGETED_FILES=2`（恰好 `home-sort.test.jsx` + `home-list-cache.test.jsx`）、`TARGETED_FAILED=0`（vitest 汇总 `failed 0`）、`ESLINT_ERRORS=0`（无 ` error ` 行）、`BASELINE_EXCLUDED=1` 且 `BASELINE_EXCLUDED_REF=2994`（排除登记与跟踪单一致）。负例：排除集合为 0 或 >1 个文件、未绑定 #2994、定向文件出现失败、或该行实际执行了全量 `npm run smoke`（无文件参数）→ 失败。
- **R9**：4 个文档 token；负例：`frontpage.md` 仍只写串行取数、或缺失缓存 TTL/失效描述、或缺失两端等价登记。
- **R10**：`jq -r .summary.result` = `PASS` 且 `.summary.fail` = `0`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 go 测试行 → P20 判红（本单不跑全量 gate）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2993/R1-parallel.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R2-failure.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R3-trim.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R4-cache-hit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R5-cache-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R6-invalidation.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R7-perf-meter.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R8-verify.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/R9-doc.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/2993/pre-ready-2993.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/2993/evidence.json` 的 `build` 必须包含 fix commit 短码（`1.0.<short>`），`dirty=false`；
  每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 自由产物（非合同产物）：`docs/evidence/2993/plan.md`、`docs/evidence/2993/work-summary.md`、
  `docs/evidence/2993/changed-files.txt`。

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom `render(` + `fireEvent` + `screen`，真实点击胶囊后统计请求轮次/并发度 |
| R2 | render | 同上，失败路径（第 3 页 50000） |
| R3 | static | 纯函数断言（键集合/字节比） |
| R4 | render | 双端真实点击分类与胶囊，统计命中请求增量 |
| R5 | static | 纯函数（注入时钟） |
| R6 | render | weapp `__fireDidShow()` + H5 重挂载 |
| R7 | static | 纯函数（开关开/关） |
| R8 | render | 定向 vitest 真实渲染用例（`home-sort.test.jsx` + `home-list-cache.test.jsx`，jsdom `render(` + `fireEvent`）+ 改动文件 eslint |
| R9 | static | 文档 token 断言 |
| R10 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **保留客户端排序**，不改 `/api/public/instruments`、不加 `fields=summary`、不做服务端排序 | #2355 既定口径「不改后端 API、客户端排序」；服务端排序需在 SQL 复刻阶梯最低日均价（`pricing.tiers`），与 `getHomeDisplayPrice` 双口径风险高 → 需另立 Issue 并改口径 |
| D2 | **首屏页仍串行**：必须先拿 `total` 才能定并发页数；不做「投机并发第 2 页」（小分类会白打一次请求） | 221 件实测只需 2 轮；收益/风险最优 |
| D3 | **不做本地分页/分片 setData**：价格模式仍是「全量拉取 + 一次性渲染」 | `docs/spec/ui/ui.md:389` 与 `frontpage.md:199` 的既有可见契约保持不变；分页会改可见契约，且 weapp 数组 setData 的增量子集行为不由本单保证 |
| D4 | **缓存放实例 `useRef`**（非模块级全局）：H5 离开即卸载 ⇒ 重挂载天然失效；weapp 保活页用 `useDidShow` 显式失效 | Issue「返回页面必须失效」；避免跨实例陈旧 |
| D5 | **TTL = 60s、LRU = 3 条**，键 = `tenant|category_id`（**不含 mode**） | 排序是确定性纯函数（221 条 <1ms），按 mode 复制缓存只会放大内存与失效面；模式仍在 `sortModeRef` 单点维护 |
| D6 | **裁剪白名单 11 键**：`id/sn/name/category_name/level_name/cover_image/thumbnail/images/daily_rate_cents/pricing/stock_status`；`images` 归一为 ≤1 元素 | 卡片全部消费点 `Home.jsx:70-116`；`pricing`/`daily_rate_cents`/`stock_status` 缺失会使排序与展示价脱钩（#2355 红线）→ R3 硬断言 |
| D7 | **失败不写缓存**：任一并发页失败 → 抛错 → 回退原模式/原列表 + toast，缓存保持未写 | 与既有失败语义一致；避免「部分数据被缓存」二次污染 |
| D8 | **计时点默认关闭**，仅 `storage.home_perf='1'` 时输出；不引入上报 | Issue「前置建议：先加计时点」；真机仅 vConsole/Remote Debug 可读 |
| D9 | **真机耗时由 Owner 回评**（预生产体验版 HAR + 计时点）。若首次切换 >1.5s → 另立 S2：优先「本地分页（首屏 30）」但**必须先 Core Update `docs/spec/ui/ui.md:389`**；或服务端排序（先改 #2355 口径）。**不得**在本单静默收口 | `verification-matrix.md` §2 第 5 条（部署侧验证单独标注）；Issue 验收表 |
| D10 | `historical_baseline` = 串行 3 轮 + 全字段 payload；`target_semantics` = 2 轮 + 11 键白名单 + 60s 实例缓存 | 本计划锁定 |
| D11 | **baseline-red 排除锁定**：R8 的排除集合**恰好 1 个文件**（`cart-item-nav-2963.test.jsx`），绑定跟踪单 #2994；开工/验收时红集合 ≠ 该文件 → `PRECONDITION_FAIL` 回 Architect。**禁止**以扩面排除来让 R8 变绿（`verification-matrix.md` §9.1 Plan Freeze / §9.2 行级命令边界） | Architect 在本轮 Rev 2 锁定；基线事实见 `### Baseline Red Register`；Developer 无权重定义排除集合 |
| D12 | **全量回归只由批次 gate #2450 承担**：本单 R8 只跑定向套件 + 改动文件 eslint；`npm run build` / `build:weapp` / 全量 `npm run smoke` 不在本单执行（#2651 吞吐规则） | `Gate Scope: local` + `Gate-Board: #2450`；批次失败 → 本单不 ready |

### 10. Out of Scope

- 不改后端（`backend/**`）：端点、`maxPageSize`、响应字段、`sort` 参数一律不动；`fields=summary` 投影不在本单。
- 不改 `docs/spec/ui/ui.md`（用户可见契约不变：三态/尺寸/回顶/失败回退/默认分页）。
- 不做本地分页 / 分片 setData / 虚拟列表（见 D3、D9）。
- 不改 `getHomeDisplayPrice`、`sortHomeInstruments`、`shouldFetchNextPage`、`normalizeHomeInstrumentPages` 的逻辑。
- 不改默认模式 50 条/页无限滚动、触底加载阈值（`utils/scrollLayout.js`）、banner/菜单 Z 轴与滚动不变量（#1540/#2066/#2343）。
- 不跑全量 `npm run build` / `build:weapp`（交批次波次 #2450）；全量 `npm run smoke` 亦交批次 #2450，
  本单只跑**定向** vitest（`home-sort.test.jsx` + `home-list-cache.test.jsx`）+ 改动文件 eslint（见 D12）。
- 不修基线红 `frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx`（#2962 员工门控 + 全局员工令牌夹具所致）：
  由 #2994 单独修复，**不阻塞本单**；本单不得改动 `Cart.jsx` 与 `page-smoke/setup.js` 的全局令牌。
- 不为搜索页/乐器列表页（`/instruments`）引入同类优化（另立 Issue）。

### 11. Cross-Platform Checklist（`code:cross-platform`）

本单**不新增/不修改**任何 `<ScrollView>` 结构与列表布局，以下四项为「保持不破坏」的检查项（R8 定向冒烟 + 批次全量 smoke 覆盖渲染不回归）：

| 项 | 现状 | 本单动作 |
|---|---|---|
| `scrollY` prop ↔ className `overflow-y-auto` | H5 `pages/Home.jsx:468`（`flex-1 min-h-0 overflow-y-auto`）；weapp `:535`（`height:100%`） | 不动 |
| flex 列布局三要素 `flex-1` + `min-h-0` + `overflow-y-auto` | H5 已具备；weapp 用绝对定高容器（既有实现） | 不动 |
| Taro 行为 prop（`scrollY`/`catchMove`）有对应 CSS | 既有 | 不动 |
| 外层容器 `h-screen`（非 `min-h-screen`） | H5 `h-screen w-screen`；weapp `height:100vh` | 不动 |

### 12. 部署侧与后续

- **Owner 回评（部署侧）**：`make release` 后（不含 weapp），需 `make weapp-build-pre` + `make weapp-upload-dev`
  并在微信后台设体验版，然后用 HAR（#2451 方法）+ `storage.home_perf='1'` 采集
  `t0→t1`（取数）/`t1→t2`（排序）/`t2→t3`（render）三段，回评首屏切「价格↑」总时长。
  目标：首次 ≤1.5s（Issue 验收表），重复切换 ≤0.2s。
- 若未达标 → 按 D9 开 S2 并关联 #2993；若达标 → 在 Issue 记录实测三段耗时后收口。
- 关闭本单时按 `prompts/instructions.md` §7 Step 5.5/2b：把「真机复测回评」落成 `waitForConfirm` 跟踪单（不带 `status:*`）。

### 13. Files（变更文件清单）

- `frontend-mobile/src/pages/Home.jsx`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/src/utils/homeSort.js`
- `frontend-mobile/src/utils/homeListCache.js`
- `frontend-mobile/src/utils/homePerf.js`
- `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`
- `frontend-mobile/scripts/page-smoke/home-list-cache.test.jsx`
- `frontend-mobile/scripts/page-smoke/taro-stub.js`
- `scripts/verify-2993.sh`
- `docs/topics/frontpage.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/evidence/2993/R1-parallel.txt`
- `docs/evidence/2993/R2-failure.txt`
- `docs/evidence/2993/R3-trim.txt`
- `docs/evidence/2993/R4-cache-hit.txt`
- `docs/evidence/2993/R5-cache-unit.txt`
- `docs/evidence/2993/R6-invalidation.txt`
- `docs/evidence/2993/R7-perf-meter.txt`
- `docs/evidence/2993/R8-verify.txt`
- `docs/evidence/2993/R9-doc.txt`
- `docs/evidence/2993/pre-ready-2993.json`
- `docs/evidence/2993/evidence.json`
- `docs/evidence/2993/plan.md`
- `docs/evidence/2993/work-summary.md`
- `docs/evidence/2993/changed-files.txt`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

> 前端-only 单：全量 `npm run build` / `build:weapp`、全量 `npm run smoke` 与后端全量 `go test` 由批次波次（#2450，`type:batch`）承担；
> 本单只跑**定向** vitest（`home-sort.test.jsx` + `home-list-cache.test.jsx`）+ 改动文件 eslint + 纯函数单测（#2651 吞吐规则，D12）。
> 若 #2450 在 `/work` 前关闭 → 显式记录理由或改跑全量 gate，不静默跳过。

### Workload

- Size: L
- Basis: 3 个实现文件（2 页面 + 1 共享工具）+ 2 个新增工具模块 + 1 个测试桩 + 2 个测试文件 + 1 个证据脚本 + 2 份文档 + 10 条证据行；无 migration、无 API/DB 契约变更、无外部依赖；Rev 2 仅改 R8 口径与基线登记，**文件集合不变**
- Confidence: medium（取数/载荷/缓存均可机器判定；真机毫秒数依赖部署后回评，渲染占比由 D9 的 S2 兜底）

*Model: DeepSeek V4.1 Flash 1017*


