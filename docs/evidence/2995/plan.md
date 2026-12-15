## Accepted Plan (Rev 1)

Issue: #2995 — [Task] [S2 of #2993] Server-side price sort with 50-item first screen
Checks-Index: v1

Tags: code:go, code:js, doc

> **selector**：`bash scripts/select-checks.sh --tags "code:go,code:js,doc" --files "backend/handlers/public.go,backend/middleware/gzip.go,backend/middleware/gzip_test.go,frontend-mobile/src/pages/Home.jsx,frontend-mobile/src/pages-weapp/Home.jsx,frontend-mobile/src/utils/homeSort.js,frontend-mobile/scripts/page-smoke/home-sort.test.jsx,docs/spec/api/api.md,docs/topics/frontpage.md,docs/spec/ui/ui.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器输出 `WARN:CHECK_CAP dropped=...`（cap=5）：被 cap 丢弃的模块记为 `SKIP:CHECK_NOT_SELECTED`，其要求由既有硬规则承载（light 边界、后端行为测试、UI render 断言、禁止静默错误、文档 Core Update）。
> 选择器无 `WARN:CHECK_UNKNOWN_TAG`。
> **light 边界**：本计划只根据只读材料生成；未运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。实现与证据由 `/work` 在 heavy 节点生成。

## 0. 现状与根因（`origin/develop` @ `eeb4fba10`，只读）

#3079 在预生产 H5 prewx 的复测失败，触发 #2995 重开：

| 观测（小提琴分类 124 件，首屏 50 条，价格模式） | 实测 | 门槛 |
|---|---|---|
| 取数 `t1-t0` | 823ms / 1185ms | ≤600ms |
| 排序 `t2-t1` | 0ms / 0ms | — |
| 渲染 `t3-t2` | 38ms / 92ms | ≤400ms |
| 全量呈现 `t3-t0` | 861ms / 1277ms | ≤1000ms |
| 价格模式首屏请求数 | 1（带 `category_id` 与 `sort=price_asc`） | 1 |

当前代码事实（`origin/develop`）：

| # | 位置 | 现状 | 本单处置 |
|---|---|---|---|
| 1 | `backend/handlers/public.go` `GetPublicInstruments` | 已由 #3047/#3048 交付服务端 `sort=price_asc` / `price_desc` + 50/页无限滚动；`GET /api/public/instruments` 无 `fields` 投影 | 新增可选 `fields=summary` 卡片白名单投影；排序/过滤/分页/价格口径不变 |
| 2 | `backend/handlers/public.go` 响应构造 | 默认返回 21 键，含 `description`、完整 `images` JSON、`site_address`/`site_name`/`site_phone`、`tenant_name` 等卡片不消费字段；50 条响应实测 65,612 bytes | summary 只返回卡片所需 10 个响应键；`images` 最多 1 张；跳过 sites/tenants/merchants 富化查询 |
| 3 | `backend/main.go` publicGroup | `NoCache()` 后直接返回 JSON，响应无 `Content-Encoding`；实测 50 条响应 gzip 后约 5,021 bytes（summary + gzip 约 3,531 bytes） | publicGroup 增加透明 gzip 中间件（`Accept-Encoding` 协商），保留 `Cache-Control: no-store` 等 no-cache 头 |
| 4 | `frontend-mobile/src/pages/Home.jsx` / `pages-weapp/Home.jsx` | 首页列表请求已带 `page` / `pageSize` / `sort` / `category_id` / `tenant`；未带响应投影参数 | 所有首页列表请求追加 `fields=summary`（首屏与 loadMore 同口径） |
| 5 | `frontend-mobile/src/utils/homeSort.js` | `HOME_CARD_FIELDS` 白名单与 `trimHomeInstrument` 已存在；卡片展示调用 `getHomeDisplayPrice` | 仅集中定义 `fields=summary` 常量供双端复用；不改价格 helper、不改卡片渲染 |
| 6 | 文档 | `docs/spec/api/api.md` 无 `fields` 与 gzip 说明；`docs/topics/frontpage.md` §2.6 与 `docs/spec/ui/ui.md` 首页规格表停留在 #3048 的 `sort` 口径 | 同步登记 `fields=summary` 与响应压缩；A21 已由 #3048 更新为服务端排序口径，本单两端同用 `fields=summary`，无新增可接受差异 |

**根因判断**：服务端排序已生效；首屏 fetch 剩余耗时主要来自 65KB 未压缩响应与 21 键中约半数以上为卡片不消费字段（`pricing` 12KB、`images` 10.5KB、`thumbnail` 6.2KB、`site_address` 5.4KB 等，50 条实测）。只读 curl 实测 prewx 同连接稳态响应耗时接近 RTT，handler 本身仅数毫秒；冷启动首点无法命中任何服务端缓存，因此**不采用服务端短 TTL 响应缓存**（会引入价格/库存陈旧与失效复杂度），改为「卡片字段投影 + gzip 压缩」双管齐下，并保留已有实例缓存（命中 0 请求）。

## 1. Input Truth & Tool Preflight

- **Source of truth**：
  - 排序期望序列与 `display_price_yuan`：只读 `backend/testdata/public_instruments_price_sort.json`（#3047 交付）；本单不修改该夹具，也不复制第二份期望。
  - 排序与卡片价口径：`frontend-mobile/src/utils/pricing.js` / `homeSort.js` 既有实现（#3056 half-up）；本单不改公式。
  - 现有响应契约：`backend/handlers/public.go` 21 键 + `backend/handlers/public_instruments_n1_2451_test.go` / `public_instruments_sort_3047_test.go`；本单不改变 full 模式任何键或顺序。
- **只读实测（预生产 prewx，2026-12-15）**：50 条 `GET /api/public/instruments?page=1&pageSize=50&category_id=<小提琴>&sort=price_asc` → 65,612 bytes；JSON 键体积明细显示 `pricing` 12,253 / `images` 10,502 / `thumbnail` 6,250 / `site_address` 5,450 bytes；`gzip -6` 后 5,021 bytes；按卡片 10 键 + `images` 仅首图投影为 36,058 bytes，`gzip -6` 后 3,531 bytes。响应头无 `Content-Encoding`。
- **兼容性硬约束（修前记录、修后逐项相等）**：
  - full 模式（`fields` 缺省/未知）21 键、顺序、派生值、缺省 archived/lost 不过滤语义逐条保持；
  - summary 模式与 full 模式的排序序列、`total` / `page` / `pageSize`、价格字段（`pricing` JSON、`daily_rate_cents`、`stock_status`）逐件相同；
  - 首页三态胶囊、跨分类保留、重挂载恢复默认、失败回滚 toast「排序失败，请重试」、切换回顶、缓存键 `tenant|category_id|sort` 与 TTL 60s、默认与价格模式 50/页无限滚动逐条保持。
- **损坏输入拒绝**：
  - `images` 为空串/非法 JSON/非数组 → summary 返回 `"[]"` 或最多 1 项，不得 500；
  - 未知 `fields` 值（如 `fields=full` / `fields=unknown`）→ 按缺省 full 响应处理，不报错；
  - `Accept-Encoding` 缺失或 `gzip;q=0` → 不压缩，返回原明文；
  - 夹具缺失/解析失败、Go 测试 exit 非 0、vitest 零用例或失败 → 证据脚本 fail-closed。
- **工具盲区**：
  - analyze 为 light 节点，不运行 Go/vitest/ESLint；下述命令由 `/work` 在 heavy 节点执行。
  - 真机 H5/weapp 网络时延无法在本地复现；本单以响应体积、gzip 压缩比、请求数、渲染断言为机器可验代理，部署后真机复测作为 Owner/Ops 回评（见 Decision Lock D7），不替代本地证据行。

## 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言（文件 / 用例） | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `backend/handlers/public_instruments_n1_2451_test.go` 21 键 / N+1 用例 | full 模式 21 键；每页查询数与 pageSize 无关 | **逐条保持**；新增 summary 用例不修改旧期望值 | 本单 `fields` 为可选参数，缺省路径不变 |
| F2 | `backend/handlers/public_instruments_sort_3047_test.go` 排序序列/三段/稳定序/价格一致性 | `sort` 模式返回 21 键 | **保持排序与价格契约**；summary 模式只改变响应键集合与 `images` 长度，排序序列与价格字段逐件相同 | 本单 B1/B2 |
| F3 | 新增断言：summary 响应键集合 | 无 | 恰好 10 个卡片键：`id`、`sn`、`category_name`、`level_name`、`cover_image`、`thumbnail`、`images`、`daily_rate_cents`、`pricing`、`stock_status`；`images` ≤1 项；不含 `description` / `site_*` / `tenant_*` / `category_id` / `level_id` / `base_daily_rate` / `total_price` | 本单 B2（与 `HOME_CARD_FIELDS` 对应的服务端公开响应子集） |
| F4 | 新增断言：公共响应压缩 | `Accept-Encoding: gzip` 时仍为明文 | `Accept-Encoding` 接受 gzip 时返回 `Content-Encoding: gzip` + `Vary: Accept-Encoding`，解压后 JSON 与明文逐字相等；不接受或 `q=0` 时不压缩 | 本单 B3 |
| F5 | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` 请求 URL 断言 | 价格模式 URL 含 `sort=price_asc` 与 `pageSize=50` | 追加 `fields=summary`；首屏与 loadMore 请求都带该参数；H5 与 weapp 一致 | 本单 B4/B5 |
| F6 | 三态胶囊 / 回顶 / 回滚 / 实例缓存 / 服务端顺序来源 / 默认模式 | 既有 #3048 断言 | **逐条保持**（同一测试文件既有 token 仍为 1 / 期望值） | 本单 D5 |
| F7 | 文档口径 | `docs/spec/api/api.md` 无 `fields` / gzip；`frontpage.md` §2.6 与 `ui.md` 规格表无投影参数 | 同时登记 `fields=summary`、10 键卡片投影与 gzip 压缩；旧「无投影」表述判 stale | 本单 B6 / Core Update |

## 3. 变更点（逐项，含验证方式）

- **B1 `fields` 参数解析（`backend/handlers/public.go`）**：
  - `normalizePublicInstrumentFields(c.Query("fields"))`：大小写不敏感、去空格；仅 `summary` 返回 `"summary"`，其余（空串/未知）返回 `""` 走 full 路径；不新增错误响应。
  - 排序、过滤、`total` 计数、`page` / `pageSize`、offset/limit 查询全部复用现有路径，不复制第二套排序 SQL。
  - 验证：R1（`SUMMARY_UNKNOWN_FIELDS_FULL=1`、`SUMMARY_PAGINATION_SAME=1`）。
- **B2 summary 响应构造（`backend/handlers/public.go`）**：
  - summary 响应项恰好 10 键（见 F3）；`cover_image` 沿用 `CoverImage` 为空时回退 `thumbMap`；`thumbnail` 沿用 `thumbMap`；`daily_rate_cents` 沿用 `resolveDailyRateCents`；`pricing` 沿用 `instrumentPricingView`（读时计算，同 #3181）；`stock_status` 原值透传。
  - `images` 保持 full 模式同 wire 类型（JSON 数组字符串）；解析失败/非数组返回 `"[]"`；数组截断为最多 1 项（首图），不得 500。
  - summary 模式跳过 `batchSitesByID` / `batchTenantNames` / `GetMerchantTransitInfos`（summary 不返回这些字段）；缩略图查询与 merchant config join 保留，确保 `cover_image` 与价格一致。full 模式查询与响应逐条不变。
  - 新增 `backend/handlers/public_instruments_summary_2995_test.go`：真实 PG `testfixtures.SetupTestDB(t)` + 共享夹具播种（含长描述、多图、site/tenant/merchant 字段、无价、非可租、同价），分别请求 full 与 summary（default / `sort=price_asc` / `sort=price_desc`），断言：
    1. 逐项 id 序列与 full 完全相同；`total` / `page` / `pageSize` 相同；
    2. summary 恰好 10 键且不含禁止键；`images` 解析后长度 ≤1 且首图等于 full 首图；
    3. `pricing` JSON 字符串、`daily_rate_cents`、`stock_status` 与 full 逐件相同；用共享夹具 `display_price_yuan` 校验 summary 价格与排序键一致（`SUMMARY_PRICE_MATCH=1`）；
    4. 未知 `fields` 返回 full 21 键；坏 `images` 不 500 且返回 `"[]"`。
  - 验证：R1（`SUMMARY_KEYS=10`、`SUMMARY_SORT_ORDER_MATCH=1`、`SUMMARY_PRICE_MATCH=1`、`SUMMARY_IMAGES_MAX1=1`、`SUMMARY_FIELDS_ABSENT=1`、`SUMMARY_PAGINATION_SAME=1`、`SUMMARY_UNKNOWN_FIELDS_FULL=1`、`SUMMARY_BAD_IMAGES_OK=1`、`SUMMARY_TEST_EXIT=0`）。
- **B3 publicGroup gzip 中间件（`backend/middleware/gzip.go` + `backend/main.go`）**：
  - 新增 `middleware.Gzip()`：解析 `Accept-Encoding`（大小写不敏感、支持 `gzip;q=0.8`、识别 `gzip;q=0` 为拒绝），接受时用 `compress/gzip` 包装响应并设置 `Content-Encoding: gzip` 与 `Vary: Accept-Encoding`；不接受时原样透传；保留 `NoCache()` 设置的 `Cache-Control: no-store` 等头；使用 `sync.Pool` 复用 writer，正确 `Close`。
  - 仅挂到 `publicGroup`（`backend/main.go` 的 `publicGroup.Use(middleware.NoCache(), middleware.Gzip())`），不改变 authRequired 或其他响应。
  - 新增 `backend/middleware/gzip_test.go`（`TestGzip2995`）：`Accept-Encoding` 解析（缺失、`gzip`、`br, gzip;q=0.8`、`gzip;q=0`、`*`）、压缩往返逐字相等、`Vary`、无 gzip 请求无 `Content-Encoding`。
  - 新增 handler 集成测试（同 `public_instruments_summary_2995_test.go` 的 `TestPublicInstrumentsSummaryGzip2995`）：真实 PG 50 条 summary 响应经 `NoCache` + `Gzip` 路由，断言 `Content-Encoding: gzip`、gunzip 后与明文 JSON 相同、压缩后字节数 < 原始 50%；`Accept-Encoding: gzip;q=0` 与无头返回明文且无 `Content-Encoding`。
  - 验证：R2（`GZIP_ENCODING=1`、`GZIP_VARY=1`、`GZIP_ROUNDTRIP_MATCH=1`、`GZIP_NO_HEADER_PLAIN=1`、`GZIP_Q0_PLAIN=1`、`GZIP_RATIO_OK=1`、`GZIP_TEST_EXIT=0`）。
- **B4 前端 URL 投影（`frontend-mobile/src/utils/homeSort.js`、`pages/Home.jsx`、`pages-weapp/Home.jsx`）**：
  - `homeSort.js` 导出 `HOME_LIST_FIELDS = 'summary'`（单一常量）；H5/weapp 的 `buildListUrl` 在既有查询串后追加 `fields=${HOME_LIST_FIELDS}`；默认模式、价格排序、loadMore 三条路径共用该函数，天然同口径。
  - 不删除 `trimHomeInstruments` / `HOME_CARD_FIELDS`（仍作防御性裁剪）；不改 `getHomeDisplayPrice`、`SORT_QUERY`、`SORT_PAGE_SIZE`、缓存键、回滚/回顶逻辑、胶囊 UI。
  - 验证：R3（`FIELDS_SUMMARY_FIRST=1`、`FIELDS_SUMMARY_LOADMORE=1`、`WEAPP_FIELDS_SUMMARY=1`）。
- **B5 前端测试更新（`frontend-mobile/scripts/page-smoke/home-sort.test.jsx`）**：
  - 在 H5/weapp 首屏与排序请求断言中追加 `fields=summary`；在 loadMore 请求断言中追加 `fields=summary`；新增并输出 token `FIELDS_SUMMARY_FIRST`、`FIELDS_SUMMARY_LOADMORE`、`WEAPP_FIELDS_SUMMARY`。
  - 既有 `R1_PRICE_REQUESTS`、`R1_SORT_PARAM`、`R1_PAGE_SIZE`、`R2_ROLLBACK`、`R4_CACHE_*`、`R6_INVALIDATE`、`R7_ORDER_FROM_SERVER`、`WEAPP_PARITY` 断言保持全绿。
  - 验证：R3（`R1_PRICE_REQUESTS=1`、`R1_SORT_PARAM=1`、`R1_PAGE_SIZE=50`、`R2_ROLLBACK=1`、`WEAPP_PARITY=1`、`RENDER_TOKENS=1`、`VITEST_EXIT=0`）。
- **B6 核心文档同步（同批提交，文档先行）**：
  - `docs/spec/api/api.md` 公共乐器列表段：新增 `fields` 查询参数（可选值 `summary`；缺省/未知为 full；summary 10 键与 `images` ≤1；不改排序/分页/端点/方法）；补充 publicGroup 对 `Accept-Encoding: gzip` 的透明压缩说明（`Content-Encoding: gzip`、`Vary: Accept-Encoding`）。
  - `docs/topics/frontpage.md` §2.6：首页列表请求统一带 `fields=summary`（默认与价格模式、首屏与 loadMore），记录卡片白名单投影与 gzip 透明压缩；其余排序/分页/缓存/回顶语义不变。
  - `docs/spec/ui/ui.md` 首页价格排序入口规格表「数据」行：补充 `fields=summary` 与响应压缩；保持「服务端排序、50/页无限滚动、失败回退、回顶」表述。
  - 验证：R4（`API_DOC_FIELDS=1`、`API_DOC_SUMMARY=1`、`API_DOC_GZIP=1`、`FRONTPAGE_DOC_SUMMARY=1`、`UI_DOC_SUMMARY=1`、`ENDPOINT_REGISTRY_OK=1`、`DOC_STALE=0`）。
- **B7 证据脚本与质量门（`scripts/verify-2995.sh`）**：
  - 新增 r1–r5 模式，复用 `scripts/verify-lib.sh` 的 provenance/对账（首行 `# build=... # commit=... # dirty=false`，末行 `RESULT: PASS|FAIL`）；重命令经 `scripts/heavy-run.sh` host 锁；Go 测试用一次性 PG（`127.0.0.1:15433` / `tuneloop_test_2995`，不碰开发库）；r5 跑 `cd backend && go build ./...` 与前端 ESLint 定向。
  - 验证：R1–R5 全部 exit 0 且 token 对账通过。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B1+B2 `fields=summary` 投影与排序/价格一致性 | `backend/handlers/public.go` | `GET /api/public/instruments`；`bash scripts/verify-2995.sh r1` | 修后 HEAD；真实 PG 播种共享夹具，full 与 summary 在 default / `sort=price_asc` / `sort=price_desc` 下逐一请求 | Go + PostgreSQL（一次性） | `SUMMARY_KEYS=10`、`SUMMARY_SORT_ORDER_MATCH=1`、`SUMMARY_PRICE_MATCH=1`、`SUMMARY_IMAGES_MAX1=1`、`SUMMARY_FIELDS_ABSENT=1`、`SUMMARY_PAGINATION_SAME=1`、`SUMMARY_UNKNOWN_FIELDS_FULL=1`、`SUMMARY_BAD_IMAGES_OK=1`、`SUMMARY_TEST_EXIT=0` | R1（`docs/evidence/2995/R1-summary-projection.txt`） |
| B3 publicGroup 透明 gzip | `backend/middleware/gzip.go`、`backend/main.go` | `bash scripts/verify-2995.sh r2` | 修后 HEAD；真实 PG 50 条 summary 响应经 `NoCache` + `Gzip` 路由，覆盖 gzip / 无头 / `q=0` | Go + PostgreSQL（一次性） | `GZIP_ENCODING=1`、`GZIP_VARY=1`、`GZIP_ROUNDTRIP_MATCH=1`、`GZIP_NO_HEADER_PLAIN=1`、`GZIP_Q0_PLAIN=1`、`GZIP_RATIO_OK=1`、`GZIP_TEST_EXIT=0` | R2（`docs/evidence/2995/R2-gzip-public.txt`） |
| B4+B5 H5/weapp 列表请求带 `fields=summary` 且既有排序契约保持 | `frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/utils/homeSort.js` | `bash scripts/verify-2995.sh r3` | 修后 HEAD；vitest 渲染 H5 + weapp，mock 服务端响应；首屏、排序切换、loadMore、失败回滚 | jsdom（H5 + weapp 组件） | `FIELDS_SUMMARY_FIRST=1`、`FIELDS_SUMMARY_LOADMORE=1`、`WEAPP_FIELDS_SUMMARY=1`、`R1_PRICE_REQUESTS=1`、`R1_SORT_PARAM=1`、`R1_PAGE_SIZE=50`、`R2_ROLLBACK=1`、`WEAPP_PARITY=1`、`RENDER_TOKENS=1`、`VITEST_EXIT=0` | R3（`docs/evidence/2995/R3-home-fields-summary.txt`） |
| B6 口径文档登记 | `docs/spec/api/api.md`、`docs/topics/frontpage.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2995.sh r4` | 修后 HEAD；静态文档断言 + 端点注册表校验 | 文档 | `API_DOC_FIELDS=1`、`API_DOC_SUMMARY=1`、`API_DOC_GZIP=1`、`FRONTPAGE_DOC_SUMMARY=1`、`UI_DOC_SUMMARY=1`、`ENDPOINT_REGISTRY_OK=1`、`DOC_STALE=0` | R4（`docs/evidence/2995/R4-doc-contract.txt`） |
| B1–B5 编译与静态质量 | `backend/handlers/public.go`、`backend/middleware/gzip.go`、`backend/main.go`、`frontend-mobile/src/pages/Home.jsx`、`frontend-mobile/src/pages-weapp/Home.jsx`、`frontend-mobile/src/utils/homeSort.js` | `bash scripts/verify-2995.sh r5` | 修后 HEAD；后端 `go build ./...` + 前端定向 ESLint | Go + Node 22 + ESLint | `GO_BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0` | R5（`docs/evidence/2995/R5-quality.txt`） |

## 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2995.sh r1 > docs/evidence/2995/R1-summary-projection.txt` | `docs/evidence/2995/R1-summary-projection.txt` | exit 0；首行 provenance；含 `SUMMARY_KEYS=10`、`SUMMARY_SORT_ORDER_MATCH=1`、`SUMMARY_PRICE_MATCH=1`、`SUMMARY_IMAGES_MAX1=1`、`SUMMARY_FIELDS_ABSENT=1`、`SUMMARY_PAGINATION_SAME=1`、`SUMMARY_UNKNOWN_FIELDS_FULL=1`、`SUMMARY_BAD_IMAGES_OK=1`、`SUMMARY_TEST_EXIT=0`；末行 `RESULT: PASS` | 9 token 全为期望值 | summary 混入 description 或非卡片字段 → `SUMMARY_FIELDS_ABSENT=0`；images 超过 1 张 → `SUMMARY_IMAGES_MAX1=0`；summary 顺序或价格与 full 不一致 → `SUMMARY_SORT_ORDER_MATCH=0` 或 `SUMMARY_PRICE_MATCH=0`；坏 images 导致 500 → `SUMMARY_BAD_IMAGES_OK=0` | dev |
| R2 | `bash scripts/verify-2995.sh r2 > docs/evidence/2995/R2-gzip-public.txt` | `docs/evidence/2995/R2-gzip-public.txt` | exit 0；首行 provenance；含 `GZIP_ENCODING=1`、`GZIP_VARY=1`、`GZIP_ROUNDTRIP_MATCH=1`、`GZIP_NO_HEADER_PLAIN=1`、`GZIP_Q0_PLAIN=1`、`GZIP_RATIO_OK=1`、`GZIP_TEST_EXIT=0`；末行 `RESULT: PASS` | 7 token 全为期望值 | 浏览器声明 gzip 但响应未压缩 → `GZIP_ENCODING=0`；解压后与明文不一致 → `GZIP_ROUNDTRIP_MATCH=0`；`gzip;q=0` 仍压缩 → `GZIP_Q0_PLAIN=0`；压缩后不小于原始 50% → `GZIP_RATIO_OK=0` | dev |
| R3 | `bash scripts/verify-2995.sh r3 > docs/evidence/2995/R3-home-fields-summary.txt` | `docs/evidence/2995/R3-home-fields-summary.txt` | exit 0；首行 provenance；含 `FIELDS_SUMMARY_FIRST=1`、`FIELDS_SUMMARY_LOADMORE=1`、`WEAPP_FIELDS_SUMMARY=1`、`R1_PRICE_REQUESTS=1`、`R1_SORT_PARAM=1`、`R1_PAGE_SIZE=50`、`R2_ROLLBACK=1`、`WEAPP_PARITY=1`、`RENDER_TOKENS=1`、`VITEST_EXIT=0`；末行 `RESULT: PASS` | 10 token 全为期望值 | 首屏缺 `fields=summary` → `FIELDS_SUMMARY_FIRST=0`；loadMore 缺 `fields=summary` → `FIELDS_SUMMARY_LOADMORE=0`；weapp 未同步 → `WEAPP_FIELDS_SUMMARY=0`；测试退化源码 grep 无 render/fireEvent/screen → `RENDER_TOKENS=0`；既有排序/回滚回归 → 对应 token 非期望值 | dev |
| R4 | `bash scripts/verify-2995.sh r4 > docs/evidence/2995/R4-doc-contract.txt` | `docs/evidence/2995/R4-doc-contract.txt` | exit 0；首行 provenance；含 `API_DOC_FIELDS=1`、`API_DOC_SUMMARY=1`、`API_DOC_GZIP=1`、`FRONTPAGE_DOC_SUMMARY=1`、`UI_DOC_SUMMARY=1`、`ENDPOINT_REGISTRY_OK=1`、`DOC_STALE=0`；末行 `RESULT: PASS` | 7 token 全为期望值 | api.md 缺 `fields=summary` → `API_DOC_FIELDS=0` 或 `API_DOC_SUMMARY=0`；缺 gzip 说明 → `API_DOC_GZIP=0`；frontpage/ui 未同步 → 对应 token=0；任一文档残留「无投影」旧口径 → `DOC_STALE=1`；文档写成新端点或改方法 → `ENDPOINT_REGISTRY_OK=0` | dev |
| R5 | `bash scripts/verify-2995.sh r5 > docs/evidence/2995/R5-quality.txt` | `docs/evidence/2995/R5-quality.txt` | exit 0；首行 provenance；含 `GO_BUILD_EXIT=0`、`ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`；末行 `RESULT: PASS` | 3 token 全为期望值 | 后端编译失败 → `GO_BUILD_EXIT` 非 0；前端引入未定义引用 → `ESLINT_NO_UNDEF>0` 或 `ESLINT_EXIT` 非 0 | dev |

## 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 summary 投影与排序一致性 | `backend/testdata/public_instruments_price_sort.json` 行集 + 长描述/多图/site/tenant/merchant/坏 images 夹具，真实 PG `SetupTestDB` | `bash scripts/verify-2995.sh r1`（生产 handler `GetPublicInstruments`） | `docs/evidence/2995/R1-summary-projection.txt` | 逐 mode 比较 full 与 summary：id 序列相等、10 键集合精确、images ≤1、pricing/daily_rate_cents/stock_status 逐件相等、total/page/pageSize 相等、未知 fields 为 full 21 键、坏 images 不 500；`SUMMARY_KEYS=10` 等 9 token 全期望 | summary 带 description → `SUMMARY_FIELDS_ABSENT=0`；images >1 → `SUMMARY_IMAGES_MAX1=0`；顺序/价格漂移 → 对应 match=0；坏 images 500 → `SUMMARY_BAD_IMAGES_OK=0` |
| R2 gzip 透明压缩 | 同一 PG 夹具 50 条 summary 响应 + `Accept-Encoding` 变体（`gzip` / 无 / `gzip;q=0`） | `bash scripts/verify-2995.sh r2`（`NoCache` + `Gzip` + `GetPublicInstruments` 路由与中间件单测） | `docs/evidence/2995/R2-gzip-public.txt` | `Content-Encoding: gzip` 且 `Vary: Accept-Encoding`；gunzip 后与明文 JSON 逐字相等；无头/`q=0` 明文；压缩体积 < 原 50%；`GZIP_*` 7 token 全期望 | 声明 gzip 却明文 → `GZIP_ENCODING=0`；往返不等 → `GZIP_ROUNDTRIP_MATCH=0`；`q=0` 仍压缩 → `GZIP_Q0_PLAIN=0`；压缩比不达标 → `GZIP_RATIO_OK=0` |
| R3 H5/weapp 请求投影与既有排序契约 | 页面 mock（#3048 同源 CATEGORIES/INSTRUMENTS + 失败注入 + loadMore 场景） | `bash scripts/verify-2995.sh r3`（vitest 渲染 `Home.jsx` 与 `pages-weapp/Home.jsx`） | `docs/evidence/2995/R3-home-fields-summary.txt` | 首屏/排序/loadMore 请求 URL 均含 `fields=summary`（两端）；价格模式请求 1 个、含 `sort=price_asc`、`pageSize=50`；回滚/缓存/服务端顺序/WEAPP_PARITY 既有 token 全期望；`RENDER_TOKENS=1`；`VITEST_EXIT=0` | 缺 fields 参数 → `FIELDS_SUMMARY_*` 或 `WEAPP_FIELDS_SUMMARY=0`；价格模式多请求或漏 sort → `R1_PRICE_REQUESTS` 或 `R1_SORT_PARAM` 非期望；无渲染断言 → `RENDER_TOKENS=0` |
| R4 文档登记 | `docs/spec/api/api.md` 5.1.1 段落 + `docs/topics/frontpage.md` §2.6 + `docs/spec/ui/ui.md` 首页价格排序规格表 + 端点注册表 | `bash scripts/verify-2995.sh r4` | `docs/evidence/2995/R4-doc-contract.txt` | 三处新口径关键字命中；`fields=summary` 10 键/gzip 说明存在；旧口径 stale 0 命中；`scripts/api-endpoint-check.sh --check` 对 `GET /api/public/instruments` 返回 UNKNOWN=0 且 TOTAL>0；7 token 全期望 | 任一文档缺新口径 → 对应 `*_DOC_*` token=0；旧口径残留 → `DOC_STALE=1`；新增/修改端点 → `ENDPOINT_REGISTRY_OK=0` |
| R5 编译与 ESLint | 修后 HEAD 全量源码（后端模块 + 3 个前端改动文件） | `bash scripts/verify-2995.sh r5` | `docs/evidence/2995/R5-quality.txt` | `cd backend && go build ./...` exit 0；ESLint 定向 `no-undef` 0、exit 0；3 token 全期望 | 编译错误 → `GO_BUILD_EXIT` 非 0；残留未定义变量/import → `ESLINT_NO_UNDEF>0` |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，第二行 `GENERATED_AT_HEAD=<sha>`。
- **title/section order**：provenance → 计数 token → `*_EXIT` → `RESULT: PASS`（失败时 `RESULT: FAIL`）。
- **row count**：每个 artifact 合同行恰好一条；Evidence Contract 5 行、Verification Matrix 5 行、G0 5 行一一对应。
- **ID set**：R1=9 token、R2=7 token、R3=10 token、R4=7 token、R5=3 token；不得增删或改名。
- **language**：token 名为全大写英文；取值为整数或 0/1（`R1_PAGE_SIZE` 为 50）。
- **derived values**：`SUMMARY_KEYS` 取真实响应键计数；`GZIP_RATIO_OK` 由实际压缩/原始字节数计算（<50%）；`RENDER_TOKENS` 由测试文件 `captureRender(`/`render(`、`fireEvent.`、`screen.` 实际出现计数派生；`DOC_STALE` 由旧口径关键词扫描派生。
- **semantic rubric（R1/R2/R3）**：断言必须来自生产 handler 真实响应（PG 查询 + JSON 序列化）、真实中间件路由，以及 vitest `render/fireEvent/screen` 驱动；不得以源码 grep、夹具自证或只看 `build` 代替；R1 的 summary 排序期望以共享夹具为唯一权威。
- **provenance**：post-fix、干净 worktree，由 `scripts/verify-2995.sh` 计算并校验 `FIX_REF` 是本单 fix commit 祖先。
- **negative**：见各行 G0 negative 列；`negative_result` 写入 `docs/evidence/2995/evidence.json`（合法取值 `reproduced` 或对应 token 实测值）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2995/R1-summary-projection.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2995/R2-gzip-public.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2995/R3-home-fields-summary.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2995/R4-doc-contract.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2995/R5-quality.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 每份 artifact 第二行 `GENERATED_AT_HEAD=<40 位 SHA>`，末行 `RESULT: PASS|FAIL`；由 `scripts/verify-2995.sh` 在执行后生成/落盘，`FIX_REF` 可覆盖并校验为 fix commit 祖先。
- `evidence.json` 写 `schema_version:1`、`issue:2995`、`build`、`commit`（本轮最新 fix commit）、`dirty:false`、`plan_sha256`、`tooling_commit`、5 条 `rows`（每行命令/断言/期望/负例与合同逐字一致，`checks_applied` 包含 `light-heavy`、`verification-matrix`、`plan-completeness`、`enum-validation`、`import-removal`）。

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 5.1.1 参数表只有 `page` / `pageSize` / `category_id` / `site_id` / `level_id` / `tenant` / `sort`；无 `fields` 与 gzip 说明 | 在参数表新增 `fields`（可选值 `summary`；缺省/未知为 full）；新增说明 `fields=summary` 返回 10 个卡片键、`images` ≤1 项、排序/过滤/`total`/分页不变、非卡片字段省略；补充 publicGroup 对 `Accept-Encoding: gzip` 透明压缩（`Content-Encoding: gzip`、`Vary: Accept-Encoding`）；不新增端点/方法/其它参数 | 公共 API 新增可选查询参数与响应形态，且压缩行为需对外可预期 |
| `docs/topics/frontpage.md` | §2.6 已写服务端 `sort` + 50/页 + 缓存键含 mode；无 `fields=summary` 与压缩说明 | §2.6「取数与分页」补充：首页默认/价格模式与 loadMore 统一请求 `fields=summary`；说明卡片白名单投影与 gzip 透明压缩；其余排序/分页/缓存/回顶/回退语义保持不变 | 前端取数口径与实现同步 |
| `docs/spec/ui/ui.md` | 首页价格排序入口规格表「数据」行写服务端排序 + 50/页无限滚动 + 失败回退；无投影/压缩 | 「数据」行补充 `fields=summary` 卡片投影与响应压缩；保留「服务端排序、50/页无限滚动、失败回退原模式原列表」语义 | UI 规格表与首页实际请求一致 |

> `docs/cases/h5-weapp-differences.md` A21 已由 #3048 更新为「服务端排序取数（`sort=price_asc` / `price_desc`，50/页无限滚动）」；本单 H5 与 weapp 同用 `fields=summary`，不产生新的可接受差异，无需再次修改该文档。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 summary 响应键集合固定为 10 个卡片键（`id`、`sn`、`category_name`、`level_name`、`cover_image`、`thumbnail`、`images`、`daily_rate_cents`、`pricing`、`stock_status`）；`pricing` 与 `daily_rate_cents` 必须与 full 同值 | Architect | 本计划接受即锁定 | 改价格公式或漏 `pricing`/`daily_rate_cents`/`stock_status` → 与 #2355 口径漂移，`SUMMARY_PRICE_MATCH=0` 并 REJECT |
| D2 `fields` 仅接受 `summary`；缺省或未知值走 full 21 键；不新增端点/方法/其它参数；排序/过滤/total/分页完全复用现有路径 | Architect | 本计划接受即锁定 | 改变 full 缺省行为、新增端点或复制第二套排序 SQL → `SUMMARY_UNKNOWN_FIELDS_FULL=0` / `ENDPOINT_REGISTRY_OK=0` / REJECT |
| D3 响应压缩在 Go `publicGroup` 中间件实现，按 `Accept-Encoding` 协商（含 `q=0` 拒绝），保留 `NoCache` 头；**不采用服务端短 TTL 响应缓存** | Architect | 本计划接受即锁定 | 缓存引入价格/库存陈旧与失效缺口，或对非 public 路由压缩 → 越界 REJECT；`q=0` 仍压缩 → `GZIP_Q0_PLAIN=0` |
| D4 summary 的 `images` 保持 full 同 wire 类型（JSON 数组字符串）且最多 1 项；坏 JSON/空值降级为 `"[]"`，不得 500 | Architect | 本计划接受即锁定 | 改为数组改变前端解析契约或坏数据 500 → REJECT / `SUMMARY_BAD_IMAGES_OK=0` |
| D5 前端只追加 `fields=summary` 查询参数；三态胶囊、跨分类保留、重挂载恢复默认、回顶、失败回退、缓存键/TTL、50/页、服务端排序 owner 全部保持不变 | Architect | 本计划接受即锁定 | 改动控件/样式/分页/缓存/客户端排序 → `R1_PRICE_REQUESTS` / `R1_PAGE_SIZE` / `R2_ROLLBACK` / `WEAPP_PARITY` 回归失败并 REJECT |
| D6 文档与代码同批提交，Core Update 三份文档先行并在证据中验证新口径与旧口径清零 | Architect | 本计划接受即锁定 | 只改代码不改文档 → `*_DOC_*` 或 `DOC_STALE` 失败 |
| D7 预发布真机复测（首屏 fetch ≤0.6s、全量 ≤1.0s）由 Owner/Ops 在合并部署 prewx 后按既有测试计划 #3142 的 #3079 项回评，不阻塞本地证据门；若仍超门槛，另开后续优化单并保留实测与 HAR | Owner | 本计划接受即锁定 | 本地以真机读数为由拒绝本单或把真机读数写成已完成 → 与本单机器可验代理口径冲突；仍失败则按新证据另立 Follow-up |
| D8 状态/历史基线口径：本单以 `origin/develop` 当前已合入的 #3047/#3048 服务端排序实现为 `target_semantics`，不重新打开 #2355「不改后端」历史口径 | Architect | 本计划接受即锁定 | 回退到客户端排序 → 与 #3048 已锁定契约冲突 REJECT |

## Out of Scope

- 不修改服务端价格排序 SQL 的三段分段、`sn,id` 稳定序、折扣解析与 half-up 价格公式（#3047 / #3181 / #3244 已有契约）；不改共享夹具 `backend/testdata/public_instruments_price_sort.json`。
- 不引入服务端短 TTL 响应缓存、Redis 或 prewarm；不改浏览器 `Cache-Control: no-store` 契约；不改其它端点响应形态（gzip 为 publicGroup 透明压缩，不改变 JSON 语义）。
- 不新增数据库表/列/索引，不写 migration。
- 不新增/修改 UI 控件、胶囊样式尺寸、滚动回顶实现、实例缓存键/TTL、排序状态机、失败 toast 文案。
- 不修改 `getHomeDisplayPrice` / `getMinTierDailyRateYuan` / `roundYuanHalfUpTwo` 计价公式，不做客户端二次排序。
- 不本地运行 `npm run build:weapp` / weapp 产物探针（由 Gate-Board #2450 波次承担）；不在 analyze/review 节点跑 `go test` / vitest / ESLint。
- 不修改 `docs/cases/h5-weapp-differences.md`（A21 已由 #3048 对齐，本单无新增差异）。

## Dependencies

- 无

本单前置的服务端排序实现与共享排序夹具已随前序单合入；本单只读该夹具，不复制第二份期望。

### Files

- `backend/handlers/public.go`
- `backend/handlers/public_instruments_summary_2995_test.go`
- `backend/middleware/gzip.go`
- `backend/middleware/gzip_test.go`
- `backend/main.go`
- `frontend-mobile/src/utils/homeSort.js`
- `frontend-mobile/src/pages/Home.jsx`
- `frontend-mobile/src/pages-weapp/Home.jsx`
- `frontend-mobile/scripts/page-smoke/home-sort.test.jsx`
- `docs/spec/api/api.md`
- `docs/topics/frontpage.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-2995.sh`
- `docs/evidence/2995/plan.md`
- `docs/evidence/2995/R1-summary-projection.txt`
- `docs/evidence/2995/R2-gzip-public.txt`
- `docs/evidence/2995/R3-home-fields-summary.txt`
- `docs/evidence/2995/R4-doc-contract.txt`
- `docs/evidence/2995/R5-quality.txt`
- `docs/evidence/2995/evidence.json`
- `docs/evidence/2995/work-summary.md`
- `docs/evidence/2995/changed-files.txt`
- `docs/evidence/2995/pre-ready-2995.json`

### Workload

- Size: L
- Basis: 后端 handler 投影 + 新 gzip 中间件 + 2 个 Go 测试文件 + 3 个前端源文件 + 1 个前端测试文件 + 3 份核心文档 + 1 个证据脚本；5 条证据行（1 条 UI 渲染行，1 条文档静态行，1 条质量行）；无 migration
- Confidence: medium（服务端排序与价格契约已由 #3047/#3048 锁定，本单只做投影/压缩；真机时延需预发布回评确认）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-2995.sh r1` / `r2` / `r3` / `r4` / `r5`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2995 --summary-file docs/evidence/2995/work-summary.md --changed-files docs/evidence/2995/changed-files.txt --evidence-file docs/evidence/2995/evidence.json --report docs/evidence/2995/pre-ready-2995.json`
- 全量：`go build ./...` + `go test ./...` 与 `npm run build:weapp` 由 Gate-Board #2450 波次承担。

*Model: DeepSeek V4.1 Flash 1214*

