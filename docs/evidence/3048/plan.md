## Accepted Plan — #3048（Rev 1）首页价格模式切换服务端排序 + 50/页无限滚动 + 口径文档

**Tags**: code:go, code:js, doc
**依赖**: #3047

> **Architect 裁定摘要（`origin/develop` @ `c1082193f`，只读核对）**
>
> 1. 现状是 #2993 的「纯前端」方案：价格模式按 `total` 以 100/页把全量列表拉齐（`frontend-mobile/src/pages/Home.jsx` 的 `fetchAllSorted` → `planPriceFetchPages` → `Promise.all`），再在客户端用 `sortHomeInstruments` 排序；`loadMore` 在价格模式直接 return。实测 fetch 占 92%，3 个请求结构上无法达到目标，故切服务端。
> 2. 切换后**排序的唯一 owner 变成服务端**（#3047）。前端只保留「排序价展示」职责：`getHomeDisplayPrice` 继续供卡片显示，`sortHomeInstruments` 与 `planPriceFetchPages` 变为死代码，**本单删除**（避免双份排序实现漂移 = #2355 红线复发）。
> 3. **缓存口径必须翻转**：`frontend-mobile/src/utils/homeListCache.js` 的键现在是 `tenant|category_id`，理由写的是「排序是确定性纯函数」（#2993 D5）。服务端排序后不同 mode 的首屏内容不同，键必须含 mode，否则 asc/desc 会命中彼此缓存 → 显示错误顺序。
> 4. 文档先于代码：`docs/topics/frontpage.md` §2.6 的 199/200/211 行、`docs/spec/ui/ui.md` 首页规格表「数据」行、`docs/cases/h5-weapp-differences.md` A21 都写死了「全量拉取 / 不分页 / 键不含 mode」，必须同批翻转（D6）。
> 5. 真机 ≤1.0s 由 Owner 在预生产体验版用 HAR 回评；本单只承诺可机器验证的代理指标：价格模式首屏 **1 个请求**、`sort` 参数正确、顺序 == 共享夹具期望序列、两端一致。

### 0. 现状核对（`origin/develop` @ `c1082193f`，只读）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `frontend-mobile/src/pages/Home.jsx` `fetchAllSorted` | 价格模式串行取第 1 页后并发取剩余页，`truncated` 抛错 | 删除该函数；价格模式走分页 `loadMore` |
| 2 | 同上 `fetchInstruments` | `mode !== DEFAULT` 分支整段替换列表并 `hasMore=false` | 改为「带 `sort` 的分页取数」，与默认模式共用同一分页路径 |
| 3 | 同上 `loadMore` | `mode !== DEFAULT` 直接 return（价格模式无滚动加载） | 价格模式同样可 `loadMore` |
| 4 | `frontend-mobile/src/pages-weapp/Home.jsx` | 与 H5 同构（同样的 `fetchAllSorted`/`loadMore` 守卫） | 同步改 |
| 5 | `frontend-mobile/src/utils/homeSort.js` | `SORT_PAGE_SIZE=100`、`planPriceFetchPages`、`sortHomeInstruments` 均被生产代码引用 | `50`；删两个死 helper（保留 `SORT_MODE`/`SORT_LABEL`/`nextSortMode`/`getHomeDisplayPrice`/`trimHomeInstruments`/`normalizeHomeInstrumentPages`/`shouldFetchNextPage`） |
| 6 | `frontend-mobile/src/utils/homeListCache.js` | `homeListCacheKey` = `tenant\|category_id`（不含 mode） | 键元组扩为 `tenant\|category_id\|sort` |
| 7 | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | 821 行；fetch mock 以 `pageSize === 100` 判定价格模式；含 `planPriceFetchPages` 单测与「3 请求 2 轮」断言 | 按 §2 逐条翻转 |
| 8 | `docs/spec/ui/ui.md` ~389 / `docs/topics/frontpage.md` §2.6 / `docs/cases/h5-weapp-differences.md` A21 | 全量拉取 / 不分页 / 键不含 mode | 同批改为服务端排序口径 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  - 排序期望序列与逐件派生价：**只用** #3047 交付的 `backend/testdata/public_instruments_price_sort.json`（`sort_modes` + `rows[].display_price_yuan`），本单**只读不复制**；
  - 请求形状与状态机：`frontend-mobile/src/pages/Home.jsx` / `pages-weapp/Home.jsx` 的实跑产物（vitest 渲染 + fetch mock 断言），不是源码 grep。
- **修前快照**：`git show origin/develop:frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 与 §2 列出的既有断言行号，作为翻转基线。
- **兼容性硬约束（修前记录、修后逐项相等）**：三态循环 `价格⇅ → 价格↑ → 价格↓`、`nextSortMode`、胶囊 52×32 与避让宽度、跨分类保留、重挂载恢复默认、失败回滚 toast 文案「排序失败，请重试」、列表回顶、`trimHomeInstrument` 11 键白名单与 `images≤1`、默认模式 50/页无限滚动。
- **损坏输入拒绝**：夹具缺失/解析失败 → `FIXTURE_ROWS=0` 判红；夹具 `sort_modes` 与 `rows` id 集合不一致 → `FIXTURE_INTEGRITY=0` 判红；vitest 零用例（文件被改名/全 skip）→ 守卫判红（沿用 `scripts/go-test-guard.sh` 的同族口径，本单用 `vitest` 的 `--reporter` 计数断言）。
- **工具盲区**：
  1. vitest 只跑 `scripts/page-smoke/**/*.test.jsx`（`vitest.config.js` 的 `include`），纯函数断言需放 `node --test` 的 `.test.mjs`，两者分工固定；
  2. `pages-weapp/Home.jsx` 由 vitest 直接渲染（Taro 由 `scripts/page-smoke/taro-stub.js` 替身），**不等于**真机 wxml 渲染；真实机由 Owner 回评，weapp 产物探针由批次 gate 承担（Out of Scope 已列）；
  3. 服务端排序在本地不重跑（#3047 负责），本单只消费其夹具；
  4. 计时点（#2993）默认关闭，本单不改其语义。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言（文件:行 / 用例名） | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `home-sort.test.jsx:485` `plans the remaining pages after a serial first page` | `planPriceFetchPages` 返回页列表 | **删除**该用例与 helper | 服务端分页，不再有「全量页计划」 |
| F2 | `home-sort.test.jsx:203` `sorts available priced first, invalid prices before unavailable, ties by SN` | 客户端 `sortHomeInstruments` 三类排序 | **删除**；改为「服务端顺序 == 夹具 `sort_modes`」+「卡片价 == 夹具 `display_price_yuan`」 | 排序 owner 迁移到服务端（#3047） |
| F3 | `home-sort.test.jsx:517` `R1 fetches the remaining pages in parallel: 3 requests in 2 rounds, 2 in flight` | 价格模式 3 请求 / 2 轮 | 价格模式首屏 **1 请求**，URL 同时含 `sort=` 与 `pageSize=50` | 本单 |
| F4 | `home-sort.test.jsx:544` `R2 rolls back the label and list when a parallel page fails` | 并发页失败回滚 | 首屏（唯一请求）失败回滚 + toast，列表保持原状 | 本单（契约不变，失败面收窄为 1 个请求） |
| F5 | `home-sort.test.jsx:631` `R4 serves a repeat category/sort switch from the instance cache` | 键 `tenant\|category_id`，asc↔desc 复用同一份缓存 | 键含 mode：**同 mode** 重复切换 0 请求；**不同 mode** 必须重新请求 | 服务端排序后不同 mode 内容不同（§0 #6） |
| F6 | `home-sort.test.jsx:696` `R6 invalidates the cache when the page is shown again (weapp) or remounted (H5)` | 失效语义 | **保持**（token 名与判定不变） | 无变更 |
| F7 | `home-sort.test.jsx:740` `R7 marks t3 after commit: at dump time the DOM already shows the new order` | 顺序来自客户端排序 | 顺序来自夹具对应 mode 的服务端序列 | 本单 |
| F8 | `home-sort.test.jsx:185` `fetches the next page only while total remains and below the cap` | 以 `pageSize=100` 构造 | 改为 `pageSize=50`（`shouldFetchNextPage` 语义保持） | 本单 |
| F9 | `home-sort.test.jsx:112/229/234/288/293/441` fetch mock 与 `pageSize=100` 判定 | 价格模式识别 = `pageSize === 100` | 价格模式识别 = URL 含 `sort=`；`pageSize` 一律 50 | 本单 |
| F10 | `docs/spec/ui/ui.md` ~389「数据」行 / `docs/topics/frontpage.md` §2.6（199/200/211 行）/ `docs/cases/h5-weapp-differences.md` A21 | 全量 100/页翻页；`loadMore` no-op；缓存键不含 mode | 服务端 `sort` + 50/页无限滚动；缓存键含 mode；两端口径一致 | 本单 D6 |
| F11 | 三态胶囊 / 回顶 / 跨分类保留 / 重挂载恢复 / 11 键裁剪 / 默认模式 50/页 | — | **逐条保持**（不改文案、不改尺寸、不改默认模式） | 本单 D5 |

### 3. 变更点（逐项，含验证方式）

- **B1 文档先行**（顺序：先文档后代码，同批提交）：翻转 F10 三处，写明服务端 `sort=price_asc|price_desc`、50/页、三类分段与稳定序由服务端承担、缓存键含 mode。验证：R1。
- **B2 `homeSort.js` 收敛**：`SORT_PAGE_SIZE` 100→50；删除 `planPriceFetchPages`、`sortHomeInstruments`；保留并导出 `SORT_MODE`/`SORT_LABEL`/`nextSortMode`/`computeMenuAvailWidth`/`getHomeDisplayPrice`/`shouldFetchNextPage`/`normalizeHomeInstrumentPages`/`trimHomeInstruments`/`HOME_CARD_FIELDS`。验证：R2（`DEAD_HELPERS=0`、`PRICE_MISMATCH=0`）、R4（lint 无未定义）。
- **B3 `homeListCache.js` 键扩元**：`homeListCacheKey({ tenant, categoryId, sort })` → `tenant|category_id|sort`；`sort` 缺省为空串（默认模式键 = 旧行为的形式）。验证：R2（`CACHE_KEY_MODE=1`）、R3（`R4_CACHE_*`）。
- **B4 H5 `pages/Home.jsx`**：删除 `fetchAllSorted`/`fullInstrumentsRef` 价格分支；`fetchInstruments` 统一分页（价格模式追加 `sort` 参数）；`loadMore` 去掉 `mode !== DEFAULT` 提前 return；缓存写入形态改为 `{ items, page, total, hasMore }`（键含 mode）；切换 mode 时先读缓存（命中则 0 请求 + 回顶），未命中则取第 1 页；失败保持原列表 + toast + 标签回滚。验证：R3（H5 用例）。
- **B5 weapp `pages-weapp/Home.jsx`**：与 B4 同构（不复制新控件；胶囊与回顶沿用现有实现）。验证：R3（weapp 用例 + `WEAPP_PARITY=1`）。
- **B6 测试翻转**：按 §2 F1–F9 逐条改 `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`；新增 `frontend-mobile/src/utils/homeSort3048.test.mjs`（`node --test`，读夹具做逐件价断言 + 缓存键断言）。验证：R2、R3。
- **B7 `scripts/verify-3048.sh`**（4 模式 r1–r4，首行 provenance、末行 `RESULT: PASS|FAIL`，重命令经 `heavy-run.sh` 取锁；node 需 v22，按仓库既有做法解析 PATH）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B1 口径文档翻转 | `docs/spec/ui/ui.md` | `bash scripts/verify-3048.sh r1` | 修后 HEAD，静态口径扫描 | 文档 | `UI_DOC_NEW=1`、`UI_DOC_STALE=0`、`FRONTPAGE_DOC_NEW=1`、`FRONTPAGE_DOC_STALE=0`、`H5WEAPP_DOC_NEW=1`、`H5WEAPP_DOC_STALE=0` | R1（`docs/evidence/3048/R1-doc-contract.txt`） |
| B2+B3 契约层收敛（删死 helper、价展示对齐夹具、缓存键含 mode） | `frontend-mobile/src/utils/homeSort.js` | `bash scripts/verify-3048.sh r2` | 修后 HEAD，`node --test src/utils/homeSort3048.test.mjs` | Node 22 | `FIXTURE_ROWS>=11`、`FIXTURE_INTEGRITY=1`、`PRICE_MISMATCH=0`、`CACHE_KEY_MODE=1`、`DEAD_HELPERS=0` | R2（`docs/evidence/3048/R2-js-contract.txt`） |
| B4+B5+B6 H5/weapp 交互与渲染（价格模式 1 请求、排序切换、缓存、回滚、回顶） | `frontend-mobile/src/pages/Home.jsx` | `bash scripts/verify-3048.sh r3` | 修后 HEAD，`vitest run scripts/page-smoke/home-sort.test.jsx`（`render(` + `fireEvent` + `screen` 驱动） | jsdom（H5 + weapp 组件） | `R1_PRICE_REQUESTS=1`、`R1_SORT_PARAM=1`、`R1_PAGE_SIZE=50`、`R2_ROLLBACK=1`、`R4_CACHE_SAME_MODE=1`、`R4_CACHE_OTHER_MODE=0`、`R6_INVALIDATE=1`、`R7_ORDER_FROM_SERVER=1`、`WEAPP_PARITY=1`、`RENDER_TOKENS=1` | R3（`docs/evidence/3048/R3-ui-home-sort.txt`） |
| B2+B4+B5 静态质量 | `frontend-mobile/src/pages-weapp/Home.jsx` | `bash scripts/verify-3048.sh r4` | 修后 HEAD，ESLint 定向 | Node 22 + ESLint | `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0` | R4（`docs/evidence/3048/R4-eslint.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3048.sh r1 > docs/evidence/3048/R1-doc-contract.txt` | `docs/evidence/3048/R1-doc-contract.txt` | exit 0；首行 provenance；含 `UI_DOC_NEW=1`、`UI_DOC_STALE=0`、`FRONTPAGE_DOC_NEW=1`、`FRONTPAGE_DOC_STALE=0`、`H5WEAPP_DOC_NEW=1`、`H5WEAPP_DOC_STALE=0`；末行 `RESULT: PASS` | 6 token 全为期望值 | 文档仍写「全量 100/页」→ `*_STALE=1` 判红；只改一处 → 对应 `*_DOC_NEW=0` 判红 | dev |
| R2 | `bash scripts/verify-3048.sh r2 > docs/evidence/3048/R2-js-contract.txt` | `docs/evidence/3048/R2-js-contract.txt` | exit 0；首行 provenance；含 `FIXTURE_ROWS>=11`、`FIXTURE_INTEGRITY=1`、`PRICE_MISMATCH=0`、`CACHE_KEY_MODE=1`、`DEAD_HELPERS=0`；末行 `RESULT: PASS` | 5 token 全为期望值 | 夹具缺失/坏 JSON → `FIXTURE_ROWS=0` 判红；卡片价与夹具不一致（如未 round 2 位）→ `PRICE_MISMATCH>0` 判红；缓存键仍不含 mode → `CACHE_KEY_MODE=0` 判红；`sortHomeInstruments`/`planPriceFetchPages` 仍被导出或引用 → `DEAD_HELPERS=1` 判红 | dev |
| R3 | `bash scripts/verify-3048.sh r3 > docs/evidence/3048/R3-ui-home-sort.txt` | `docs/evidence/3048/R3-ui-home-sort.txt` | exit 0；首行 provenance；含 `R1_PRICE_REQUESTS=1`、`R1_SORT_PARAM=1`、`R1_PAGE_SIZE=50`、`R2_ROLLBACK=1`、`R4_CACHE_SAME_MODE=1`、`R4_CACHE_OTHER_MODE=0`、`R6_INVALIDATE=1`、`R7_ORDER_FROM_SERVER=1`、`WEAPP_PARITY=1`、`RENDER_TOKENS=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 11 token 全为期望值 | 价格模式仍打 3 个请求 → `R1_PRICE_REQUESTS≠1` 判红；URL 缺 `sort` → `R1_SORT_PARAM=0` 判红；asc/desc 互相命中缓存 → `R4_CACHE_OTHER_MODE=1` 判红；weapp 未同步 → `WEAPP_PARITY=0` 判红；测试未用 `render/fireEvent/screen` → `RENDER_TOKENS=0` 判红 | dev |
| R4 | `bash scripts/verify-3048.sh r4 > docs/evidence/3048/R4-eslint.txt` | `docs/evidence/3048/R4-eslint.txt` | exit 0；首行 provenance；含 `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`；末行 `RESULT: PASS` | 2 token 全为期望值 | 删除 helper 后仍有残留 import → `ESLINT_NO_UNDEF>0` 判红；eslint 配置错误 → `ESLINT_EXIT≠0` 判红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 三份文档的目标段落（§2 表 F10 定位） | `bash scripts/verify-3048.sh r1` | `docs/evidence/3048/R1-doc-contract.txt` | 新口径关键字命中 3 处、旧口径（全量 100/页 / 键不含 mode / loadMore no-op）0 命中、`RESULT: PASS` | 任一文档未改 → 对应 `*_DOC_NEW=0`；旧句残留 → `*_STALE=1` |
| R2 | `backend/testdata/public_instruments_price_sort.json`（#3047 交付，只读） | `bash scripts/verify-3048.sh r2` | `docs/evidence/3048/R2-js-contract.txt` | `FIXTURE_ROWS>=11`、`rows` 与 `sort_modes` id 集合一致、逐行 `getHomeDisplayPrice == display_price_yuan`、缓存键随 mode 变化、死 helper 不再导出 | 夹具与 `sort_modes` 不一致 → `FIXTURE_INTEGRITY=0`；价不一致 → `PRICE_MISMATCH>0`；键不含 mode → `CACHE_KEY_MODE=0`；残留导出 → `DEAD_HELPERS=1` |
| R3 | 页面 mock：夹具首屏（50 条，按 mode 分组的服务端序列）+ 失败注入（首屏 500） | `bash scripts/verify-3048.sh r3` | `docs/evidence/3048/R3-ui-home-sort.txt` | 点击胶囊（`fireEvent`）后：请求数 1、URL 含 `sort=price_asc`、`pageSize=50`、DOM 顺序 == 夹具序列；再点一次（desc）重新请求；同 mode 重复切换 0 请求；失败回滚 toast「排序失败，请重试」；weapp 组件同断言 | 3 请求 → `R1_PRICE_REQUESTS=3`；缺 `sort` → `R1_SORT_PARAM=0`；跨 mode 命中缓存 → `R4_CACHE_OTHER_MODE=1`；失败后列表被清空 → `R2_ROLLBACK=0` |
| R4 | 4 个改动源文件 + 1 个测试文件 | `bash scripts/verify-3048.sh r4` | `docs/evidence/3048/R4-eslint.txt` | `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`、`RESULT: PASS` | 残留 import → `ESLINT_NO_UNDEF>0` |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，第二行 `GENERATED_AT_HEAD=<sha>`。
- **title/section order**：provenance → 计数 token → `*_EXIT` → `RESULT: PASS|FAIL`。
- **ID set**：R1 = 6 token；R2 = 5；R3 = 11；R4 = 2；不得增删。
- **language**：token 名全大写英文，取值整数或 `0|1`。
- **derived values**：`FIXTURE_ROWS` 取夹具 `rows` 长度实测（≥11，不写死）；`RENDER_TOKENS` 由测试文件里 `render(`/`fireEvent(`/`screen` 的实际出现计数派生，不手填。
- **semantic rubric（R3，评审角色 = Auditor）**：断言必须来自**渲染后的 DOM**（`screen`/`fireEvent`）与**真实请求 URL**，不得用源码 grep 或 helper 单测替代；H5 与 weapp 两套用例都要在同一个 vitest 运行里出现。
- **negative**：见 G0 negative 列；`negative_result` 必须写入 `docs/evidence/3048/evidence.json`。

## Artifact Provenance

- 每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，由 `scripts/verify-3048.sh` 计算（`FIX_REF` 可覆盖，并校验是本单 fix commit 的祖先）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$ ，并写 `commit` / `dirty:false` / `plan_sha256` / `tooling_commit`。
- artifact 清单（逐项出现在 `### Files`）：
  - `docs/evidence/3048/R1-doc-contract.txt` — token：`UI_DOC_NEW=1`、`UI_DOC_STALE=0`、`FRONTPAGE_DOC_NEW=1`、`FRONTPAGE_DOC_STALE=0`、`H5WEAPP_DOC_NEW=1`、`H5WEAPP_DOC_STALE=0`、`RESULT: PASS`
  - `docs/evidence/3048/R2-js-contract.txt` — token：`FIXTURE_ROWS=<n>=11`、`FIXTURE_INTEGRITY=1`、`PRICE_MISMATCH=0`、`CACHE_KEY_MODE=1`、`DEAD_HELPERS=0`、`RESULT: PASS`
  - `docs/evidence/3048/R3-ui-home-sort.txt` — token：`R1_PRICE_REQUESTS=1`、`R1_SORT_PARAM=1`、`R1_PAGE_SIZE=50`、`R2_ROLLBACK=1`、`R4_CACHE_SAME_MODE=1`、`R4_CACHE_OTHER_MODE=0`、`R6_INVALIDATE=1`、`R7_ORDER_FROM_SERVER=1`、`WEAPP_PARITY=1`、`RENDER_TOKENS=1`、`VITEST_EXIT=0`、`RESULT: PASS`
  - `docs/evidence/3048/R4-eslint.txt` — token：`ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`、`RESULT: PASS`

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | 首页价格胶囊规格表「数据」行写「价格模式全量 100/页按 `total` 翻页；默认模式 50/页无限滚动」 | 改为「价格模式带 `sort=price_asc|price_desc` 服务端排序、50/页无限滚动；默认模式 50/页无限滚动；失败回退原模式与原列表」 | 取数结构由 3 请求全量改为 1 请求分页 |
| `docs/topics/frontpage.md` | §2.6 第 199–211 行写「价格模式不分页加载（`loadMore` no-op）」「asc→desc 复用已拉取全量列表」「缓存键 = `tenant\|category_id`（不含 mode）」 | 改为：价格模式 `loadMore` 分页；排序由服务端 `sort` 承担（三类分段 + 稳定序 `sn,id`）；缓存键扩为 `tenant\|category_id\|mode`；删除「全量拉取」表述 | 排序 owner 迁移到服务端，缓存键必须含 mode |
| `docs/cases/h5-weapp-differences.md` | A21 行末「三态/价格口径/全量拉取/默认分页/失败回退语义两端须一致」 | 「全量拉取」→「服务端排序取数」；仍声明两端语义一致、不新增可接受差异 | 差异清单必须与实现口径同步（AGENTS.md 强制） |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 排序唯一 owner = 服务端（#3047）；前端删除 `sortHomeInstruments` / `planPriceFetchPages` | Architect | 本计划接受即锁定 | 前端保留第二套排序 = #2355 漂移红线复发 → REJECT |
| D2 排序期望序列只来自 `backend/testdata/public_instruments_price_sort.json`，禁止复制夹具 | Architect | #3047 合入即生效 | 复制夹具 → `FIXTURE_INTEGRITY` 失效 + 审计 REJECT |
| D3 缓存键含 mode，`asc` 与 `desc` 不得互相命中 | Architect | 本计划接受即锁定 | 键不含 mode → `CACHE_KEY_MODE=0` / `R4_CACHE_OTHER_MODE=1` FAIL |
| D4 价格模式首屏 1 请求、50/页；默认模式行为逐条不变 | Architect | 本计划接受即锁定 | 仍 3 请求 → `R1_PRICE_REQUESTS≠1` FAIL |
| D5 三态胶囊文案/尺寸/回顶/跨分类/重挂载/11 键裁剪不得改动 | Architect | 本计划接受即锁定 | 改动这些 = 越界 → 审计 REJECT |
| D6 文档先于代码同批提交（Core Update 三份） | Architect | 本计划接受即锁定 | 只改代码不改文档 → `*_DOC_NEW=0` FAIL |
| D7 真机 ≤1.0s 由 Owner 预生产 HAR 回评，不阻塞本单收口 | Owner | 本计划接受即锁定 | 以真机读数为由拒绝本单 = 与 #2995 的代理指标口径冲突 |

## Out of Scope

- 不改后端（`sort` 实现与夹具归 #3047）；不改公共列表其它端点。
- 不改 `getHomeDisplayPrice` 的计价语义（阶梯最小日均价 / `daily_rate_cents` 回退 / round 2 位）。
- 不新增 UI 控件、不改胶囊样式与尺寸、不改默认模式取数。
- 不本地跑 `npm run build:weapp` 与 weapp 产物探针（由 Gate-Board #2450 波次承担）；真机 ≤1.0s 由 Owner 回评。
- `fields=summary` 载荷投影不在本单。

## Dependencies

- #3047

S2a 交付的共享排序夹具 `backend/testdata/public_instruments_price_sort.json` 本单只读；该前置未合入时 `/work` 必须 HOLD，禁止本地造夹具开始实现。

### Files

- `frontend-mobile/src/utils/homeSort.js`
- `frontend-mobile/src/utils/homeListCache.js`
- `frontend-mobile/src/pages/Home.jsx`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`
- `frontend-mobile/src/utils/homeSort3048.test.mjs`
- `docs/spec/ui/ui.md`
- `docs/topics/frontpage.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3048.sh`
- `backend/testdata/public_instruments_price_sort.json`
- `docs/evidence/3048/plan.md`
- `docs/evidence/3048/R1-doc-contract.txt`
- `docs/evidence/3048/R2-js-contract.txt`
- `docs/evidence/3048/R3-ui-home-sort.txt`
- `docs/evidence/3048/R4-eslint.txt`
- `docs/evidence/3048/evidence.json`
- `docs/evidence/3048/work-summary.md`
- `docs/evidence/3048/changed-files.txt`
- `docs/evidence/3048/pre-ready-3048.json`

### Workload

- Size: L
- Basis: 4 个前端源文件 + 2 个测试文件 + 3 份核心文档 + 1 个证据脚本；4 条证据行（1 条 UI 渲染行）；跨前后端契约（消费 #3047 夹具）；无 migration
- Confidence: medium（UI 测试翻转面较大：F1–F9 九处；服务端行为已由 #3047 独立锁定）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3048.sh r1` / `r2` / `r3` / `r4`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3048 --summary-file docs/evidence/3048/work-summary.md --changed-files docs/evidence/3048/changed-files.txt --evidence-file docs/evidence/3048/evidence.json --report docs/evidence/3048/pre-ready-3048.json`
- 全量：`go build ./...` + `go test ./...` 与 `npm run build:weapp` 由 Gate-Board #2450 波次承担。

*Model: DeepSeek V4.1 Flash 1017*

