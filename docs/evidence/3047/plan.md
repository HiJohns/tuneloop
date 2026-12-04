## Accepted Plan — #3047（Rev 1）公共乐器列表服务端价格排序 `sort=price_asc|price_desc` + 共享排序夹具

**Tags**: code:go
**依赖**: 无

> **Architect 裁定摘要（`origin/develop` @ `c1082193f`，只读核对）**
>
> 1. `GetPublicInstruments`（`backend/handlers/public.go`）当前只有 `created_at DESC` 一种顺序，价格排序完全由前端 `sortHomeInstruments` 承担；本单把排序 owner 迁到 SQL。
> 2. **价格口径必须与前端 helper 逐件一致**，否则会复现 #2355 的「显示价与排序价不一致」返工模式：
>    - 展示价（元）= `pricing.tiers[].daily_rate` 的**最小正值**；无有效档位 → `daily_rate_cents / 100`，而响应里的 `daily_rate_cents` 由 `resolveDailyRateCents` 派生（`base_daily_rate` 优先，其次 `pricing.daily_rent` 元）；
>    - 前端对展示价做 `Number(raw.toFixed(2))`，因此 SQL 侧也必须 `ROUND(x, 2)` 后再比较，否则 9.004 vs 9.005 这类会在双端排出不同顺序。
> 3. **三个分段**（可租有价 → 可租无价 → 非可租）在 `ORDER BY` 里显式编码；`price_desc` 只反转第一段，第二/三段仍按 `sn, id` 稳定序。
> 4. **`sort` 模式下必须服务端过滤 `stock_status IN ('archived','lost')`**：否则分页页长被客户端二次过滤后不足，`total` 与实际列表不自洽。该端点**不新增** `exclude_status` 参数（最小面；后端已有 `exclude_status` 的端点语义不受影响）。
> 5. **缺省不回归**：`sort` 缺失/未知值 → 原 `created_at DESC` 且**不过滤** archived/lost（现状行为），`testfixtures` 既有 2451 用例必须逐条仍绿。

### 0. 现状核对（`origin/develop` @ `c1082193f`，只读）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `backend/handlers/public.go` `GetPublicInstruments` | 只读 `page/pageSize/category_id/site_id/level_id/tenant`；`Order("created_at DESC")` | 新增 `sort` 解析与排序/过滤分支 |
| 2 | 同上 | 无 `stock_status` 过滤（archived/lost 由前端丢弃） | `sort` 模式服务端过滤；缺省模式不变 |
| 3 | `backend/models/models.go` `Instrument.Pricing` | `string` 承载 `jsonb`（`gorm:"type:jsonb"`），`BaseDailyRate *Cents` | SQL 侧 `NULLIF(pricing,'')::jsonb` 防御坏/空值 |
| 4 | `frontend-mobile/src/utils/pricing.js::getMinTierDailyRateYuan` | 最小正 `daily_rate`（元），解析失败 → null | 作为 SQL 口径唯一依据 |
| 5 | `frontend-mobile/src/utils/homeSort.js::getHomeDisplayPrice` | 无 tier 价时回退 `daily_rate_cents/100`；`toFixed(2)` | SQL 同样 round 2 位后比较 |
| 6 | `backend/handlers/public_instruments_n1_2451_test.go` | 已有 N+1 / 21 键响应契约 / 缺省值用例（真实 PG fixture） | 作为「缺省不回归」基线，逐条仍绿 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  - 排序期望 = 本单交付的 `backend/testdata/public_instruments_price_sort.json`（`rows` 输入 + `sort_modes` 期望 id 序列 + 逐件 `class`/`display_price_yuan`）；该文件同时是 S2b 的唯一期望来源，**不得由双端各自维护**。
  - 价格口径 = `frontend-mobile/src/utils/{pricing.js,homeSort.js}` 的现有实现（只读）；计划§0 表已把差异点列出。
- **修前基线**：`git show origin/develop:backend/handlers/public.go`；`go test ./handlers -run '^(TestPublicInstruments_QueryCountInvariant_2451|TestPublicInstruments_ResponseContract_2451|TestPublicInstruments_MissingSiteAndTenantDefaults_2451)$' -count=1` 全绿快照。
- **兼容性硬约束（修后逐项相等）**：21 键响应体、每页查询数与 `pageSize` 解耦（#2451）、`total`/`page`/`pageSize` 回显、缺省 `created_at DESC` 顺序、缺省模式不过滤 archived/lost。
- **损坏输入拒绝**：`pricing` 为空串/NULL/非法 JSON/`tiers` 非数组 → 该行不得让查询 500，按「无 tier 价 → 回退 → 无价」降级；夹具缺 `sort_modes` 或 id 集合与 `rows` 不一致 → 测试失败（不允许 skip 过关）。
- **工具盲区**：
  1. 结构体 `Pricing` 是 string，SQL 必须显式转型；`''` 直接 `::jsonb` 会抛错 → 统一 `NULLIF(TRIM(pricing), '')::jsonb`；
  2. GORM 的 `Order()` 不接受参数化表达式，排序表达式必须是**常量 SQL 片段**（不得拼接请求参数）；
  3. `jsonb_array_elements` 在 `tiers` 非数组时会报错 → 用 `jsonb_typeof(...) = 'array'` 守卫；
  4. 本单不评估索引（221 量级、单表 3 万级以内可接受）；若 EXPLAIN 出现全表扫描放大，记 RISK 并在 S2b 后另立索引单，不在本单建索引。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `GetPublicInstruments` 排序 | 恒 `created_at DESC` | `sort=price_asc|price_desc` 时按三段价格序；缺省/未知值仍 `created_at DESC` | 本单 |
| F2 | `sort` 模式可见性 | 无过滤（前端丢弃 archived/lost） | `sort` 模式服务端排除 `archived`/`lost`；缺省模式不变 | 本单（分页自洽） |
| F3 | `pricing` 解析失败的处理 | 无（响应体透传原串） | 排序表达式降级为「回退 → 无价」，**响应体字段不变** | 本单 |
| F4 | 既有 2451 用例（N+1 / 21 键 / 缺省值） | 全绿 | **逐条保持**，不得修改期望值 | 本单 D3 |

### 3. 变更点（逐项，含验证方式）

- **B1 `sort` 解析与分支**：`c.Query("sort")` 仅接受 `price_asc` / `price_desc`（大小写不敏感、去空格），其它值按缺省处理（不报错，保持兼容）。验证：R1（`UNKNOWN_SORT_DEFAULT=1`）。
- **B2 价格表达式（SQL 常量片段）**：
  - `tier_min = (SELECT MIN((t->>'daily_rate')::numeric) FROM jsonb_array_elements(CASE WHEN jsonb_typeof(price_json)='array' THEN price_json ELSE '[]'::jsonb END) t WHERE (t->>'daily_rate') ~ '^[0-9]+(\.[0-9]+)?$' AND (t->>'daily_rate')::numeric > 0)`，其中 `price_json = (NULLIF(TRIM(pricing),''))::jsonb->'tiers'`；
  - `display_yuan = ROUND(COALESCE(NULLIF(tier_min,0), NULLIF(base_daily_rate,0)/100.0, NULLIF((price_json_root->>'daily_rent')::numeric,0)), 2)`；
  - 无价 = `display_yuan IS NULL OR display_yuan <= 0`。
  验证：R1（`PRICE_MATCH=1`、`BAD_PRICING_OK=1`）。
- **B3 三段排序**：`cls = CASE WHEN stock_status <> 'available' THEN 2 WHEN display_yuan IS NULL THEN 1 ELSE 0 END`；`ORDER BY cls ASC, (CASE WHEN cls = 0 THEN display_yuan END) <ASC|DESC>, sn ASC, id ASC`。验证：R1（`ASC_MATCH=1`、`DESC_MATCH=1`、`STABLE_ORDER=1`）。
- **B4 `sort` 模式过滤**：`stock_status NOT IN ('archived','lost')`。验证：R1（`EXCLUDED_OK=1`）。
- **B5 共享夹具 `backend/testdata/public_instruments_price_sort.json`**：schema 与 #2995 的分单正文一致（`fixture_version` / `order_contract_version` / `sort_modes` / `rows[]`（含 `class`、`display_price_yuan`）/ `excluded[]`）；必备案例：多档取最小、单档、无 `pricing`、坏 JSON、无价、非可租、同价并列、`sn` 缺失、`id` 缺失、归档、丢失（`rows` ≥ 11）。验证：R1（`FIXTURE_ROWS>=11`、`FIXTURE_INTEGRITY=1`）。
- **B6 契约测试 `backend/handlers/public_instruments_sort_3047_test.go`**：用 `testfixtures.SetupTestDB(t)` 建真实 PG，按夹具 `rows` 播种，逐 mode 调用 handler 并比对**完整 id 序列**；另测缺省/未知 `sort` 的回归、坏 `pricing`、`excluded` 不出现。验证：R1。
- **B7 `docs/spec/api/api.md`**：公共乐器列表段登记 `sort` 参数、三段语义、缺省不回归、`sort` 模式的 archived/lost 过滤。验证：R3。
- **B8 `scripts/verify-3047.sh`**（r1–r3，首行 provenance、末行 `RESULT: PASS|FAIL`，重命令经 `heavy-run.sh`，一次性 PG 用 127.0.0.1:15433 + 独立库名，不碰 `jobmaster-postgres`）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B1–B6 排序契约（三段/升/降/稳定序/无价/非可租/坏 JSON/过滤） | `backend/handlers/public.go` | `go test ./handlers -run '^TestPublicInstrumentsPriceSort3047$' -count=1 -v` | 修后 HEAD；`bash scripts/verify-3047.sh r1`（一次性 PG 播种夹具后调用生产 handler） | Go + PostgreSQL（一次性） | `FIXTURE_ROWS>=11`、`FIXTURE_INTEGRITY=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`CLASS_SPLIT=3`、`STABLE_ORDER=1`、`PRICE_MATCH=1`、`BAD_PRICING_OK=1`、`EXCLUDED_OK=1`、`UNKNOWN_SORT_DEFAULT=1`、`TEST_EXIT=0` | R1（`docs/evidence/3047/R1-sort-contract.txt`） |
| B2/B3 缺省模式与 #2451 契约不回归 | `backend/handlers/public.go` | `go test ./handlers -run '^(TestPublicInstrumentsPriceSort3047|TestPublicInstruments_QueryCountInvariant_2451|TestPublicInstruments_ResponseContract_2451|TestPublicInstruments_MissingSiteAndTenantDefaults_2451)$' -count=1` | 修后 HEAD；`bash scripts/verify-3047.sh r2`（一次性 PG） | Go + PostgreSQL（一次性） | `DEFAULT_ORDER_SAME=1`、`LEGACY_TESTS_PASS=3`、`NPLUS1_OK=1`、`TEST_EXIT=0` | R2（`docs/evidence/3047/R2-default-nonregression.txt`） |
| B7 API 文档登记 | `docs/spec/api/api.md` | `bash scripts/verify-3047.sh r3` | 修后 HEAD，静态口径扫描 + 端点注册表校验 | 文档 | `API_DOC_SORT=1`、`API_DOC_SEMANTICS=1`、`API_DOC_DEFAULT=1`、`ENDPOINT_REGISTRY_OK=1` | R3（`docs/evidence/3047/R3-api-doc.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3047.sh r1 > docs/evidence/3047/R1-sort-contract.txt` | `docs/evidence/3047/R1-sort-contract.txt` | exit 0；首行 provenance；含 `FIXTURE_ROWS>=11`、`FIXTURE_INTEGRITY=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`CLASS_SPLIT=3`、`STABLE_ORDER=1`、`PRICE_MATCH=1`、`BAD_PRICING_OK=1`、`EXCLUDED_OK=1`、`UNKNOWN_SORT_DEFAULT=1`、`TEST_EXIT=0`；末行 `RESULT: PASS` | 11 token 全为期望值 | 排序表达式漏 round 2 位 → `PRICE_MATCH=0`；`price_desc` 整体反转（二/三段被倒序）→ `DESC_MATCH=0`；不过滤 archived/lost → `EXCLUDED_OK=0`；坏 `pricing` 让查询 500 → `BAD_PRICING_OK=0`；未知 `sort` 改变缺省顺序 → `UNKNOWN_SORT_DEFAULT=0` | dev |
| R2 | `bash scripts/verify-3047.sh r2 > docs/evidence/3047/R2-default-nonregression.txt` | `docs/evidence/3047/R2-default-nonregression.txt` | exit 0；首行 provenance；含 `DEFAULT_ORDER_SAME=1`、`LEGACY_TESTS_PASS=3`、`NPLUS1_OK=1`、`TEST_EXIT=0`；末行 `RESULT: PASS` | 4 token 全为期望值 | 缺省顺序被改 → `DEFAULT_ORDER_SAME=0`；N+1 回归 → `NPLUS1_OK=0`；2451 用例被改期望值 → `LEGACY_TESTS_PASS<3` | dev |
| R3 | `bash scripts/verify-3047.sh r3 > docs/evidence/3047/R3-api-doc.txt` | `docs/evidence/3047/R3-api-doc.txt` | exit 0；首行 provenance；含 `API_DOC_SORT=1`、`API_DOC_SEMANTICS=1`、`API_DOC_DEFAULT=1`、`ENDPOINT_REGISTRY_OK=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 文档缺 `sort` 说明 → `API_DOC_SORT=0`；写成新端点/新方法 → `ENDPOINT_REGISTRY_OK=0`；未写缺省不回归 → `API_DOC_DEFAULT=0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `backend/testdata/public_instruments_price_sort.json`（`rows` ≥11，含多档/单档/无 pricing/坏 JSON/无价/非可租/同价/缺 sn/缺 id/归档/丢失） | `bash scripts/verify-3047.sh r1`（真实 PG 播种 → 生产 handler） | `docs/evidence/3047/R1-sort-contract.txt` | 两 mode 的 id 序列逐字等于 `sort_modes`；`class` 分段为 3 段且顺序固定；同价按 `sn,id`；逐件 `display_price_yuan` 与响应派生价一致；`excluded` 不出现；未知 `sort` 顺序 == 缺省顺序 | 漏 round → `PRICE_MATCH=0`；desc 整体反转 → `DESC_MATCH=0`；未过滤 → `EXCLUDED_OK=0`；坏 JSON 500 → `BAD_PRICING_OK=0` |
| R2 | 同一夹具 + 既有 2451 fixture（`testfixtures`） | `bash scripts/verify-3047.sh r2` | `docs/evidence/3047/R2-default-nonregression.txt` | 缺省查询 id 序列与修前快照逐字相同；2451 三条用例全绿；每页查询数仍与 `pageSize` 解耦 | 缺省加过滤 → `DEFAULT_ORDER_SAME=0`；逐条富化 → `NPLUS1_OK=0` |
| R3 | `docs/spec/api/api.md` 公共乐器列表段 + `scripts/api-endpoint-check.sh --extract` | `bash scripts/verify-3047.sh r3` | `docs/evidence/3047/R3-api-doc.txt` | 文档含 `sort=price_asc|price_desc`、三段语义、缺省口径；`GET /api/public/instruments` 仍在注册表内且方法不变 | 文档写成新端点/新方法 → `ENDPOINT_REGISTRY_OK=0` |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，第二行 `GENERATED_AT_HEAD=<sha>`。
- **title/section order**：provenance → 计数 token → `TEST_EXIT` → `RESULT: PASS|FAIL`。
- **ID set**：R1 = 11 token；R2 = 4；R3 = 4；不得增删。
- **language**：token 名全大写英文；取值整数或 `0|1`。
- **derived values**：`FIXTURE_ROWS` 取夹具 `rows` 长度实测（≥11）；`CLASS_SPLIT` 取排序结果里 `class` 的不同取值个数（3）；`LEGACY_TESTS_PASS` 取 `--- PASS:` 计数。
- **semantic rubric（R1，评审角色 = Auditor）**：判定必须来自**生产 handler 的真实响应**（PG 查询 + JSON 序列化），不得用纯函数单测、SQL 字符串 grep 或夹具自证替代。
- **negative**：见 G0 negative 列；`negative_result` 写入 `docs/evidence/3047/evidence.json`。

## Artifact Provenance

- 每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，由 `scripts/verify-3047.sh` 计算（`FIX_REF` 可覆盖，并校验为本单 fix commit 的祖先）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$ ，并写 `commit` / `dirty:false` / `plan_sha256` / `tooling_commit`。
- artifact 清单（逐项出现在 `### Files`）：
  - `docs/evidence/3047/R1-sort-contract.txt` — token：`FIXTURE_ROWS=<n>=11`、`FIXTURE_INTEGRITY=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`CLASS_SPLIT=3`、`STABLE_ORDER=1`、`PRICE_MATCH=1`、`BAD_PRICING_OK=1`、`EXCLUDED_OK=1`、`UNKNOWN_SORT_DEFAULT=1`、`TEST_EXIT=0`、`RESULT: PASS`
  - `docs/evidence/3047/R2-default-nonregression.txt` — token：`DEFAULT_ORDER_SAME=1`、`LEGACY_TESTS_PASS=3`、`NPLUS1_OK=1`、`TEST_EXIT=0`、`RESULT: PASS`
  - `docs/evidence/3047/R3-api-doc.txt` — token：`API_DOC_SORT=1`、`API_DOC_SEMANTICS=1`、`API_DOC_DEFAULT=1`、`ENDPOINT_REGISTRY_OK=1`、`RESULT: PASS`

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 公共乐器列表（`GET /api/public/instruments`）只登记 `page` / `pageSize` / `category_id` / `site_id` / `level_id` / `tenant` | 追加 `sort`（`price_asc` / `price_desc` / 缺省）、三段排序语义（可租有价按展示价、可租无价、非可租）、稳定序 `sn,id`、`sort` 模式过滤 `archived`/`lost`、缺省口径不变 | 新增公开查询参数，且排序价必须与前端展示价同口径 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 排序口径唯一来源 = `frontend-mobile/src/utils/{pricing.js,homeSort.js}` 的现有语义（含 round 2 位） | Architect | 本计划接受即锁定 | 自创口径 → `PRICE_MATCH=0` FAIL + S2b 端逐件不一致 |
| D2 `sort` 模式服务端过滤 archived/lost；**不**新增 `exclude_status` 参数 | Architect | 本计划接受即锁定 | 新增参数 = 改 #3048 冻结计划的请求形状 → REJECT |
| D3 缺省/未知 `sort` 行为、21 键响应体、N+1 不变式逐条保持 | Architect | 本计划接受即锁定 | 改既有 2451 期望值 = 用新实现重写历史断言 → REJECT |
| D4 不引入 migration / 新列 / 索引 | Architect | 本计划接受即锁定 | 需要物化列或索引 → 回 Architect 另立单，本单不得带迁移 |
| D5 夹具路径与 schema 由本单拥有，S2b 只读 | Architect | 本计划接受即锁定 | 双端各自维护夹具 → `FIXTURE_INTEGRITY=0` + 审计 REJECT |

## Out of Scope

- 不改前端（S2b 负责）；不改详情/创建/更新端点的顺序。
- 不新增 `exclude_status` / `fields` / 其它查询参数。
- 不建索引、不物化价格列（若确需，另立 Issue）。
- 本地不跑全量 `go test ./...`（Gate-Board #2450 波次承担）。

## Dependencies

无

### Files

- `backend/handlers/public.go`
- `backend/handlers/public_instruments_sort_3047_test.go`
- `backend/testdata/public_instruments_price_sort.json`
- `docs/spec/api/api.md`
- `scripts/verify-3047.sh`
- `docs/evidence/3047/plan.md`
- `docs/evidence/3047/R1-sort-contract.txt`
- `docs/evidence/3047/R2-default-nonregression.txt`
- `docs/evidence/3047/R3-api-doc.txt`
- `docs/evidence/3047/evidence.json`
- `docs/evidence/3047/work-summary.md`
- `docs/evidence/3047/changed-files.txt`
- `docs/evidence/3047/pre-ready-3047.json`

### Workload

- Size: M
- Basis: 1 个 handler 文件 + 1 个契约测试 + 1 个共享夹具 + 1 份 API 文档 + 证据脚本；3 条证据行；无 migration、无新列、无跨仓依赖
- Confidence: medium（SQL 侧价格表达式与前端 helper 的逐件一致性是主要风险，已由夹具 + 逐件断言兜底）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3047.sh r1` / `r2` / `r3`（r1/r2 需一次性 PG；r3 为秒级静态扫描）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3047 --summary-file docs/evidence/3047/work-summary.md --changed-files docs/evidence/3047/changed-files.txt --evidence-file docs/evidence/3047/evidence.json --report docs/evidence/3047/pre-ready-3047.json`
- 全量：`go build ./...` + `go test ./...` 由 Gate-Board #2450 波次承担。

*Model: DeepSeek V4.1 Flash 1017*

