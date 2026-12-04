## Accepted Plan — #3056（Rev 1）双端排序口径收口：排序价 = 展示价（十进制 half-up）＋ 稳定序 `(sn, id)` 元组

**Tags**: code:go, code:js, api-contract
**依赖**: 无

> **Architect 裁定摘要**（只读核对 `origin/develop` @ `6e75537ee`）
>
> 本单是 #3047 的验收缺口（`followup:acceptance`），缺口成立，但**成因与处置与 Follow-up 正文的两种候选不同**：
>
> 1. **sn 前缀类不是「前端 helper 也对」的等价缺口，而是前端旧 `stableKey` 与 #3047 冻结规范冲突。** #3047 正文第 4 条明确写「稳定序：`sn ASC, id ASC`」（两列元组），而 `frontend-mobile/src/utils/homeSort.js::stableKey` 用 `「sn+id 拼接」` 字符串拼接：`"SN-1|…"` 与 `"SN-10|…"` 在 `|`(0x7C) vs `'0'`(0x30) 处比较 → 前端把 `SN-10` 排在 `SN-1` 前，SQL 把 `SN-1` 排在 `SN-10` 前。**规范是元组，前端是偏差**，因此修前端（`compareStable` 改为元组比较），不改 SQL、不改规范。该项在 #3048（S2b，当前 `status:wip`）删除 `sortHomeInstruments` 后确实会变成死代码，但**在 #3048 合入前它仍是生产路径**（价格模式下客户端排序），所以本单必须修，不依赖 #3048 的时序。
> 2. **舍入类是真缺口，且「前端 toFixed 为权威」这条不可实现。** PG `ROUND(numeric, 2)` 是十进制 half-up；JS `Number(raw.toFixed(2))` 作用在 IEEE-754 双精度上：`1.005`/`2.675` 的最接近双精度值分别落在 `1.00499…`/`2.67499…`，`toFixed` 得 `1.00`/`2.67`；`9.125` 二进制可精确表示，才与 PG 一致（这正是 #3047 夹具只取 `9.125` 的原因）。在 PostgreSQL 里逐位复刻双精度 `toFixed` 不可行，因此**不能在服务端复刻前端**。
> 3. **裁定（D1/D2）**：排序键与卡片展示价是同一个值——**十进制 half-up 保留 2 位**（PG 现有语义），前端 `getHomeDisplayPrice` 由 `toFixed` 改为十进制 half-up 实现。这与 #3047 正文第 2 条「按展示价排序」一致，且 `ROUND` 单调，不会产生「显示价反序」。#2355 红线由此在同一 Issue 内被钉死：卡片价 == 排序键（同一派生实现）。
> 4. **不新增排序 owner、不改排序实现**：SQL 排序表达式与 `publicInstrumentPriceSortOrderSQL` 不动（现状已符合裁定）；本单只补夹具边界、修前端舍入与稳定键、修文档口径陈述、并把「夹具不许回避边界」变成可执行断言（负例注入）。
> 5. **夹具版本号不 bump**：`fixture_version` / `order_contract_version` 保持 `1`——schema 键集、列语义（`display_price_yuan` 仍是卡片价）、消费方契约均未变，本单只**增补 `rows` 与期望序列**并修正注释；#3048 正在按 `fixture_version == 1` 消费该夹具，此时 bump 会造成跨单契约抖动（见 Decision Lock D5）。

### 0. 现状核对（只读，`origin/develop` @ `6e75537ee`）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `frontend-mobile/src/utils/homeSort.js::getHomeDisplayPrice` | `Number(raw.toFixed(2))`——双精度舍入，与 PG 十进制 half-up 在 `1.005`/`2.675` 上分叉 | 改为十进制 half-up（B2） |
| 2 | `frontend-mobile/src/utils/homeSort.js::stableKey` / `compareStable` | `「sn+id 拼接」` 拼接比较，`SN-1`/`SN-10` 与 `sn ASC, id ASC` 反序 | 改为 `(sn, id)` 元组比较（B2） |
| 3 | `backend/handlers/public.go::publicInstrumentPriceSortOrderSQL` | `… COALESCE(sn,'') ASC, id ASC`＋`ROUND(x,2)`，**已是裁定口径** | 不改（只被夹具与测试约束） |
| 4 | `backend/handlers/public_instruments_sort_3047_test.go::sort3047DisplayPrice` | 用 `math.Round(raw*100)/100` 镜像前端 `toFixed`（同样在 `1.005` 上得 `1.00`） | 改为十进制 half-up 镜像（B4） |
| 5 | `backend/testdata/public_instruments_price_sort.json` | 15 行；`sn` 全部等长无前缀关系；3 位小数只取二进制可精确表示的 `9.125`；注释自陈「sn 等长无前缀关系」 | 增补 5 行边界（B3）＋改注释（B3） |
| 6 | `docs/spec/api/api.md` §5.1.1.1 | 第 4 条写「`ROUND(x, 2)`（对齐前端 `Number(raw.toFixed(2))`）」——**陈述与实际不符**（两者只在可精确表示时相同）；稳定序一句用「与前端 `stableKey` 的 `''` 语义一致」暗指拼接 | 更正为十进制 half-up 单一权威 + `(sn, id)` 元组（B6） |
| 7 | `frontend-mobile/scripts/page-smoke/home-sort.test.jsx` | 现有 `getHomeDisplayPrice` 断言只涉 6 / 7.5 / null；排序断言不含 sn 前缀关系 | 期望不变，**不修改**（B2 后逐条仍绿） |

### 1. Input Truth & Tool Preflight

- **Source of truth**
  - 排序期望 = `backend/testdata/public_instruments_price_sort.json`（`rows` 输入 + `sort_modes` 期望 id 序列 + 逐件 `class`/`display_price_yuan`），本单拥有其增补权；#3048 只读消费。
  - 价格口径 = 本单裁定 D1（十进制 half-up 2 位），服务端实现即 `ROUND(numeric, 2)`（已存在），前端实现由 B1/B2 补齐。
  - 稳定序 = #3047 正文第 4 条「`sn ASC, id ASC`」（元组），服务端已符合。
- **修前基线**：`git show origin/develop:backend/handlers/public.go`、`git show origin/develop:frontend-mobile/src/utils/homeSort.js`；`bash scripts/verify-3056.sh r3` 修前应报 `API_DOC_TOFIX_CALLS=1`（证明断言能区分修前/修后）。
- **损坏输入拒绝**：`pricing` 空串/NULL/非法 JSON/`tiers` 非数组/`daily_rate` 非十进制数字面量 → 该行按「无档位 → 回退 → 无价」降级，不得 500；夹具缺 `sort_modes`、id 与 `rows` 集合不一致、`sort_modes` 两模式长度不等 → 测试红（禁止 skip 过关）。
- **工具盲区（必须先声明）**
  1. **夹具可被「按实现回填」**：直接 `sort_modes = 实测输出` 会让断言永真。对策：B4 增加**负例注入**（`-overlay` 注入「拼接稳定键」与「去掉 ROUND」两版缺陷 `public.go`），要求对应 token 转红（`NEG_CONCAT_RED=1`、`NEG_ROUND_RED=1`）；且 B3 的期望序列写在计划正文（§B3 表），不从实现回填。
  2. **JSON 数字字面量 → 双精度**：`pricing` 是字符串承载的 jsonb，`JSON.parse` 后 `1.005` 是双精度；十进制 half-up 必须作用在 `String(value)`（最短往返表示）上，不能先 `value*100`（`1.005*100 = 100.49999999999999`）。
  3. **`jsonb` 数值与 `numeric` 相等性**：PG 侧 `(tier->>'daily_rate')::numeric` 是精确十进制，`ROUND(1.005, 2) = 1.01`；测试比对必须用 `1e-9` 容差（既有做法），不得 `==` 浮点。
  4. **静态扫描不能替代契约**：文档行只用 `grep`（`evidence_type: static` 语义），其余断言必须来自生产 handler 真实响应与真实模块 import。
  5. **不跑全量**：本单行级命令只跑 `-run '^TestPublicInstrumentsPriceSort3047$'`；全量 `go test ./...` 由 Gate-Board #2450 波次承担（P20 不得出现全量痕迹）。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `sort3047DisplayPrice`（测试内镜像） | `math.Round(raw*100)/100`（`1.005 → 1.00`） | 十进制 half-up（`1.005 → 1.01`），与 SQL `ROUND(numeric,2)` 同口径 | D1；夹具新增 `1.005`/`2.675` 行后旧镜像必红 |
| F2 | `getHomeDisplayPrice` 的舍入实现 | `Number(raw.toFixed(2))` | 十进制 half-up 2 位（`1.005 → 1.01`、`2.675 → 2.68`、`9.125 → 9.13`、`12.5 → 12.5` 不变） | D1 |
| F3 | `compareStable` 稳定键 | `「sn+id 拼接」` 拼接字符串比较 | `(sn, id)` 元组比较（sn 空值按 `''`） | #3047 正文第 4 条（元组是规范） |
| F4 | 夹具 `9.125` 行注释「sn 等长无前缀关系，SQL sn,id 与前端 stableKey 序一致」 | 暗示拼接与元组等价 | 改为：等长/非前缀时两者一致；前缀关系已由 `SN-1`/`SN-10` 行钉死元组语义 | D2 |
| F5 | 既有 page-smoke `homeSort` 用例（`getHomeDisplayPrice` 6/7.5/null；`sortHomeInstruments` 顺序） | 全绿 | **逐条保持**（无 3 位小数、无 sn 前缀关系，语义不变） | 本单 D4 |
| F6 | #3047 的 `FIXTURE_INTEGRITY`（`order_contract_version == 1`、`rows >= 11`、`len(excluded) == 2`） | 全绿 | 保持（不 bump 版本、`excluded` 仍 2 条、`rows` 增至 22） | D5 |

### 3. 变更点（逐项，含验证方式）

- **B1 `frontend-mobile/src/utils/pricing.js`：新增 `roundYuanHalfUpTwo(value)`（导出）**
  最简可证实现：`String(Math.abs(value))` 取最短往返十进制 → 拆整数/小数位 → 保留 2 位、第 3 位 ≥5 进 1 → 还原符号与 `scaled / 100`；`!Number.isFinite` 返回 `null`。科学计数法（价格域不出现）回退 `Math.round(abs*100)/100`。
  验证：R2（`JS_ROUND_HALF_UP=1`），负例 `JS_TOFIX_DIFF=1`（证明 `toFixed` 在 `1.005` 上给 `1.00`，与裁定值 `1.01` 不同 → 该行是真判别位）。
- **B2 `frontend-mobile/src/utils/homeSort.js`：`getHomeDisplayPrice` 改用 B1；`compareStable` 改为元组**
  - `getHomeDisplayPrice` 其余语义（tier 最小正价优先 → `daily_rate_cents/100` 回退 → `≤0` 为无价 → `showFrom`）**逐条不变**，只替换最后一步舍入；
  - `compareStable(a,b)`：先比 `(a.sn || '')` vs `(b.sn || '')`，相同再比 `String(a.id ?? '')` vs `String(b.id ?? '')`；删除 `stableKey` 拼接。
  验证：R2（`JS_PRICE_MISMATCH=0`、`JS_ORDER_OK=1`）；既有 page-smoke 逐条仍绿（F5）。
- **B3 `backend/testdata/public_instruments_price_sort.json`：增补 5 行边界 + 修正注释 + 重算 `sort_modes`**

  | id 尾号 | sn | `stock_status` | `daily_rate_cents` | `pricing.tiers[].daily_rate` | `class` | `display_price_yuan` | 边界语义 |
  |---|---|---|---|---|---|---|---|
  | `…003064` | `SN-1` | available | 0 | `[{days_max:7,daily_rate:5}]` | 0 | 5 | 前缀关系左：元组序应在 `SN-10` 之前 |
  | `…003065` | `SN-10` | available | 0 | `[{days_max:7,daily_rate:5}]` | 0 | 5 | 前缀关系右：拼接序（旧前端）会把它排到 `SN-1` 前 |
  | `…003066` | `SN-015` | available | 0 | `[{days_max:7,daily_rate:1.005}]` | 0 | 1.01 | 半分段上侧：half-up `1.01`；`toFixed` 给 `1.00` |
  | `…003067` | `SN-016` | available | 0 | `[{days_max:7,daily_rate:2.675}]` | 0 | 2.68 | 半分段上侧（另一数量级）：`toFixed` 给 `2.67` |
  | `…003068` | `SN-017` | available | 0 | `[{days_max:7,daily_rate:1.004}]` | 0 | 1.00 | 半分段下侧：不得进位到 `1.01` |

  `created_at` 顺延为 `2026-01-01T00:00:18Z`…`00:00:22Z`（保持缺省 `created_at DESC` 顺序可推导）。`rows` 15 → 20，`excluded` 仍 2 条，`fixture_version`/`order_contract_version` 仍 `1`（D5）。
  **期望序列（`sort_modes`，20 条，逐字；按 §D1/D3 规则人工推导，禁止用实测输出回填）**
  - `price_asc`：`…003068`(1.00) → `…003066`(1.01) → `…003048`(2) → `…003067`(2.68) → `…003049`(3) → `…003054`(3.5) → `…003050`(4) → `…003064`(5,`SN-1`) → `…003065`(5,`SN-10`) → `…003052`(6) → `…003047`(7,`SN-001`) → `…003058`(7,`SN-008`) → `…003051`(7,`SN-009`) → `…003059`(9.12) → `…003063`(9.13) → `…003055`(12.5) → `…003056`(类 1,`SN-005`) → `…003053`(类 1,`SN-013`) → `…003057`(类 2,`SN-006`) → `…003060`(类 2,`SN-007`)
  - `price_desc`：`…003055` → `…003063` → `…003059` → `…003047` → `…003058` → `…003051` → `…003052` → `…003064` → `…003065` → `…003050` → `…003054` → `…003049` → `…003067` → `…003048` → `…003066` → `…003068` → `…003056` → `…003053` → `…003057` → `…003060`
  （id 全写为 `00000000-0000-4000-8000-0000000030NN`；`desc` 只反转类 0，类 1/2 片段与 `asc` 完全一致。）
  验证：R1（`FIXTURE_ROWS=22`、`FIXTURE_CASES_OK=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`PREFIX_TUPLE_OK=1`、`ROUND_HALF_UP_OK=1`）。
- **B4 `backend/handlers/public_instruments_sort_3047_test.go`**
  - `sort3047DisplayPrice` 的舍入改为十进制 half-up 镜像（F1）；新增十进制 half-up 辅助（`strconv.FormatFloat(raw, 'g', -1, 64)` + 字符串进位），不得用 `math.Round(raw*100)`；
  - 新增 token：`PREFIX_TUPLE_OK`（`asc` 中 `…3064` 紧随且先于 `…3065`，同时断言「拼接序会让 `…3065` 在前」）、`ROUND_HALF_UP_OK`（`…3066` 值 = 1.01、`…3067` 值 = 2.68、`…3068` 值 = 1.00，且 `math.Round(1.005*100)/100 != 1.01` 以证明是真判别位）、`FIXTURE_CASES_OK`（新增 5 行齐备且 `class`/`display_price_yuan` 与 §B3 一致）；
  - 既有 token（`ASC_MATCH`/`DESC_MATCH`/`CLASS_SPLIT`/`STABLE_ORDER`/`PRICE_MATCH`/`BAD_PRICING_OK`/`EXCLUDED_OK`/`DEFAULT_ORDER_SAME`/`UNKNOWN_SORT_DEFAULT`）保持并继续输出。
  验证：R1。
- **B5 `frontend-mobile/src/utils/homeSort3056.test.mjs`（新增，`node --test`）**
  只读夹具 `backend/testdata/public_instruments_price_sort.json`：
  1. 逐行 `getHomeDisplayPrice(row).value === row.display_price_yuan`（null 对 null）→ `JS_PRICE_MISMATCH`；
  2. `roundYuanHalfUpTwo` 边界：`1.005 → 1.01`、`2.675 → 2.68`、`9.125 → 9.13`、`1.004 → 1.00`、`12.5 → 12.5` → `JS_ROUND_HALF_UP`；
  3. 负例：`Number((1.005).toFixed(2)) === 1` 且 `!== 1.01` → `JS_TOFIX_DIFF`（证明旧实现被判红）；
  4. 稳定序：**若模块仍导出 `sortHomeInstruments`**，断言 `sortHomeInstruments(rows, 'asc'|'desc')` 的 id 序列逐字等于 `sort_modes`（含 `…3064` 先于 `…3065`），并额外输出 `SORT_HELPER_PRESENT=1`；**若已被 #3048 删除**（不可 import）则断言跳过、输出 `SORT_HELPER_PRESENT=0`，`JS_ORDER_OK=1` 视为空真。
  验证：R2。
- **B6 `docs/spec/api/api.md` §5.1.1.1**
  - 第 4 条改为：「排序价与卡片展示价是同一个值：**十进制 half-up 保留 2 位**（PG `ROUND(numeric, 2)` 语义）；前端 `getHomeDisplayPrice` 用 `pricing.js::roundYuanHalfUpTwo` 实现同一口径，**不得**用 `Number(raw.toFixed(2))`（双精度舍入在 `1.005`/`2.675` 上给出 `1.00`/`2.67`）」；
  - 稳定序一句改为「`sn ASC, id ASC`（两列**元组**比较，`sn` 为 NULL/空串按 `''`；**不得**用 `「sn+id 拼接」` 拼接字符串——该写法会把 `SN-10` 排到 `SN-1` 前）」；
  - 增加一句「`sort_modes` 的期望序列由夹具拥有，双端都不许按实测输出回填」。
  验证：R3（`API_DOC_ROUND=1`、`API_DOC_TIEBREAK=1`、`API_DOC_TOFIX_CALLS=0`、`ENDPOINT_REGISTRY_OK=1`）。
- **B7 `scripts/verify-3056.sh`（新增，r1/r2/r3）**
  `. scripts/verify-lib.sh`；`verify_lib_provenance 3056` 起首、`verify_lib_finish 3056` 收尾（自动与合同对账 + `RESULT:` 行）；token 只经 `verify_lib_emit` 输出（`NAME=<整数>`）。
  - `r1`：一次性 PG（`127.0.0.1:15433` / 库名 `tuneloop_test_3056`，不碰 `jobmaster-postgres`）播种夹具 → 生产 handler；`go test ./handlers -run '^TestPublicInstrumentsPriceSort3047$' -count=1 -v` 经 `scripts/heavy-run.sh`；再跑两次 `-overlay` 缺陷注入（改 `publicInstrumentPriceSortOrderSQL` 的稳定键为 `sn || '|' || id`；去掉 `ROUND(x,2)`），各自要求用例失败（`NEG_CONCAT_RED`/`NEG_ROUND_RED`）；
  - `r2`：`node --test frontend-mobile/src/utils/homeSort3056.test.mjs`（Node 22；`nvm` 缺失时用仓库既有 `NODE22_PATH` 约定，找不到则 `RESULT: FAIL` 并说明，不许 skip 过绿）；
  - `r3`：静态核对 §5.1.1.1 段 + `bash scripts/api-endpoint-check.sh --extract` 断言 `GET /api/public/instruments` 仍在注册表。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B3+B4+B7 排序契约（夹具边界、元组稳定序、half-up、负例注入） | `backend/handlers/public_instruments_sort_3047_test.go` | `go test ./handlers -run '^TestPublicInstrumentsPriceSort3047$' -count=1 -v` | 修后 HEAD；`bash scripts/verify-3056.sh r1`（一次性 PG 播种夹具 → 生产 handler） | Go + PostgreSQL（一次性） | `FIXTURE_ROWS=22`、`FIXTURE_CASES_OK=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`PREFIX_TUPLE_OK=1`、`ROUND_HALF_UP_OK=1`、`CLASS_SPLIT=3`、`STABLE_ORDER=1`、`PRICE_MATCH=1`、`EXCLUDED_OK=1`、`UNKNOWN_SORT_DEFAULT=1`、`NEG_CONCAT_RED=1`、`NEG_ROUND_RED=1`、`TEST_EXIT=0` | R1（`docs/evidence/3056/R1-sort-contract.txt`） |
| B1+B2+B5 前端价与稳定键口径 | `frontend-mobile/src/utils/pricing.js` | `node --test frontend-mobile/src/utils/homeSort3056.test.mjs` | 修后 HEAD；`bash scripts/verify-3056.sh r2`（Node 22，只读共享夹具） | Node 22（ESM） | `JS_PRICE_MISMATCH=0`、`JS_ROUND_HALF_UP=1`、`JS_TOFIX_DIFF=1`、`JS_ORDER_OK=1` | R2（`docs/evidence/3056/R2-js-rounding.txt`） |
| B6 API 文档口径更正 | `docs/spec/api/api.md` | `bash scripts/verify-3056.sh r3` | 修后 HEAD，静态段落核对 + 端点注册表校验 | 文档 | `API_DOC_ROUND=1`、`API_DOC_TIEBREAK=1`、`API_DOC_TOFIX_CALLS=0`、`ENDPOINT_REGISTRY_OK=1` | R3（`docs/evidence/3056/R3-api-doc.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3056.sh r1 > docs/evidence/3056/R1-sort-contract.txt` | `docs/evidence/3056/R1-sort-contract.txt` | exit 0；首行 provenance；含 `FIXTURE_ROWS=22`、`FIXTURE_CASES_OK=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`PREFIX_TUPLE_OK=1`、`ROUND_HALF_UP_OK=1`、`CLASS_SPLIT=3`、`STABLE_ORDER=1`、`PRICE_MATCH=1`、`EXCLUDED_OK=1`、`UNKNOWN_SORT_DEFAULT=1`、`NEG_CONCAT_RED=1`、`NEG_ROUND_RED=1`、`TEST_EXIT=0`；末行 `RESULT: PASS` | 14 token 全为期望值 | 稳定键改回 `sn` 拼接 → `PREFIX_TUPLE_OK=0` 且 `NEG_CONCAT_RED=0`；`ROUND` 被移出排序表达式 → `ROUND_HALF_UP_OK=0`／`ASC_MATCH=0` 且 `NEG_ROUND_RED=0`；夹具少行或回避边界 → `FIXTURE_ROWS`/`FIXTURE_CASES_OK` 不符；`sort_modes` 按实测回填 → 负例注入不再转红（`NEG_*=0`） | dev |
| R2 | `bash scripts/verify-3056.sh r2 > docs/evidence/3056/R2-js-rounding.txt` | `docs/evidence/3056/R2-js-rounding.txt` | exit 0；首行 provenance；含 `JS_PRICE_MISMATCH=0`、`JS_ROUND_HALF_UP=1`、`JS_TOFIX_DIFF=1`、`JS_ORDER_OK=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 仍用 `toFixed` → `JS_ROUND_HALF_UP=0`（并 `JS_PRICE_MISMATCH>0`）；保留 `「sn+id 拼接」` 拼接 → `JS_ORDER_OK=0`；夹具某行价与模块派生不一致 → `JS_PRICE_MISMATCH>0`；`toFixed` 与 half-up 恰好同值 → `JS_TOFIX_DIFF=0`（判别位失效） | dev |
| R3 | `bash scripts/verify-3056.sh r3 > docs/evidence/3056/R3-api-doc.txt` | `docs/evidence/3056/R3-api-doc.txt` | exit 0；首行 provenance；含 `API_DOC_ROUND=1`、`API_DOC_TIEBREAK=1`、`API_DOC_TOFIX_CALLS=0`、`ENDPOINT_REGISTRY_OK=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 文档仍把 `toFixed` 当权威 → `API_DOC_TOFIX_CALLS=1`；未写元组稳定序 → `API_DOC_TIEBREAK=0`；写成新端点/新方法 → `ENDPOINT_REGISTRY_OK=0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `backend/testdata/public_instruments_price_sort.json`（`rows` = 20：`SN-1`/`SN-10` 同价、`1.004`/`1.005`/`2.675`、原有 15 行；`excluded` 2 条） | `bash scripts/verify-3056.sh r1`（一次性 PG 播种 → `GetPublicInstruments`） | `docs/evidence/3056/R1-sort-contract.txt` | 两模式 id 序列逐字等于 `sort_modes`；`…3064` 先于且紧随 `…3065`；`…3066`=1.01、`…3067`=2.68、`…3068`=1.00；三段分段固定；类 1/2 稳定序；`excluded` 不出现；`sort` 缺省/未知不回归；两次缺陷注入各自转红 | 拼接稳定键 → `NEG_CONCAT_RED=0`；去 `ROUND` → `NEG_ROUND_RED=0`；夹具回避边界 → `FIXTURE_CASES_OK=0` |
| R2 | 同一夹具的 `rows[].display_price_yuan` + `roundYuanHalfUpTwo` 边界表 | `bash scripts/verify-3056.sh r2`（`node --test`，import 生产模块） | `docs/evidence/3056/R2-js-rounding.txt` | 逐行派生价 == 夹具值（null 安全）；`1.005→1.01`、`2.675→2.68`、`9.125→9.13`、`1.004→1.00`、`12.5→12.5`；`toFixed` 判别位成立；导出 `sortHomeInstruments` 时其序列 == `sort_modes` | 用 `toFixed` → `JS_ROUND_HALF_UP=0`；拼接稳定键 → `JS_ORDER_OK=0` |
| R3 | `docs/spec/api/api.md` §5.1.1.1 段落 + `scripts/api-endpoint-check.sh --extract` | `bash scripts/verify-3056.sh r3` | `docs/evidence/3056/R3-api-doc.txt` | 段落含 half-up 单一权威、`(sn, id)` 元组、`toFixed` 被明确禁止；端点仍只有 `GET /api/public/instruments` | 出现 `toFixed` → `API_DOC_TOFIX_CALLS=1`；未写元组 → `API_DOC_TIEBREAK=0` |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（由 `verify_lib_provenance 3056` 生成）。
- **title/section order**：provenance → token 行（`NAME=<整数>`）→ `RESULT: PASS|FAIL`；对账失败必须落到 `RESULT: FAIL`。
- **ID set**：R1 = 14 token；R2 = 4；R3 = 4；不得增删（新增/改名必须同批改计划）。
- **语言**：token 名全大写英文、取值整数或 `0|1`；不得用 `>=`/字符串取值（`verify_lib_emit` 会拒绝）。
- **derived values**：`FIXTURE_ROWS` 取夹具 `rows` 长度实测；`CLASS_SPLIT` 取结果中不同 `class` 个数；`TEST_EXIT` 取 `go test` 退出码。
- **semantic rubric（R1，评审角色 = Auditor）**：判定必须来自**生产 handler 的真实响应**（PG 查询 + JSON 序列化）与真实 `-overlay` 缺陷注入，不得用纯函数单测、SQL 字符串 grep 或夹具自证替代。
- **negative**：见 G0 negative 列；`negative_result` 写入 `docs/evidence/3056/evidence.json`。

## Artifact Provenance

- 每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，由 `verify_lib_provenance 3056` 生成（`FIX_REF` 可覆盖并校验为本单 fix commit 的祖先）；`dirty` 只统计 tracked 修改。
- `docs/evidence/3056/evidence.json`：evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$，写 `commit` / `dirty:false` / `plan_sha256` / 每条合同行恰好一条 `pass=true` 记录。
- artifact 清单（逐项出现在 `### Files`）：
  - `docs/evidence/3056/R1-sort-contract.txt` — 14 token + `RESULT: PASS`
  - `docs/evidence/3056/R2-js-rounding.txt` — 4 token + `RESULT: PASS`
  - `docs/evidence/3056/R3-api-doc.txt` — 4 token + `RESULT: PASS`

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §5.1.1.1 第 4 条把「`ROUND(x,2)` 对齐前端 `Number(raw.toFixed(2))`」当权威；稳定序用「与前端 `stableKey` 一致」措辞（暗指拼接） | 第 4 条改为「排序价 = 展示价 = 十进制 half-up 2 位（PG `ROUND(numeric,2)`），前端用 `pricing.js::roundYuanHalfUpTwo`；禁止 `toFixed`」；稳定序改为「`sn ASC, id ASC` 两列元组，禁止 `「sn+id 拼接」` 拼接」；补一句「`sort_modes` 不许按实测回填」 | 双端在 3 位小数半分段与 sn 前缀关系上会排出不同顺序；文档必须写可实现的单一权威，否则同类返工复发 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|---|---|---|---|
| D1 排序价与展示价同一值，口径 = **十进制 half-up 保留 2 位**（PG `ROUND(numeric,2)`）；前端实现 `roundYuanHalfUpTwo`，禁用 `toFixed` | Architect | 本计划接受即锁定 | 保留 `toFixed` → `JS_ROUND_HALF_UP=0` + `PRICE_MATCH`/`ASC_MATCH` 必红；改为「按未舍入原值排序」→ 夹具 `display_price_yuan` 无法表达顺序（同类值并列但要求不同序）→ 计划自相矛盾 |
| D2 稳定序 = `(sn, id)` **两列元组**（#3047 正文第 4 条），前端 `「sn+id 拼接」` 拼接为偏差、必须修 | Architect | 本计划接受即锁定 | 保留拼接 → `PREFIX_TUPLE_OK=0`／`JS_ORDER_OK=0`；改为服务端复刻拼接 → 与冻结规范冲突且 `NEG_CONCAT_RED` 失效 |
| D3 夹具 `sort_modes` 由计划 §B3 人工推导，**禁止按实测输出回填** | Architect | 本计划接受即锁定 | 回填 → 负例注入不再转红（`NEG_*=0`）→ 本单验收不成立 |
| D4 既有 page-smoke `homeSort` 断言与 #2451 响应契约逐条保持（`target_semantics` 只覆盖舍入/稳定键两处） | Architect | 本计划接受即锁定 | 顺手改既有期望值 = 用新实现重写历史断言 → REJECT |
| D5 夹具 `fixture_version` / `order_contract_version` 保持 `1`（只增行 + 改注释） | Architect | 本计划接受即锁定 | bump 会让 #3048（在飞，按 `==1` 消费）契约抖动；若正文/字段集变化则必须 bump，届时回 Architect |
| D6 与 #3048 的同文件重叠：本单只改 `getHomeDisplayPrice` 的最后一步舍入与 `compareStable`；若 #3048 先合入并删除 `sortHomeInstruments`，B2 的 `compareStable` 与 B5 第 4 项降级为 no-op（`SORT_HELPER_PRESENT=0`），其余不变 | Architect | 本计划接受即锁定 | 试图改 #3048 的取数/删除范围 → 跨单扩权，HOLD 回 Architect |
| D7 `pricing.tiers[].daily_rate` 只接受十进制数字面量（现有 SQL 正则口径）；指数记数法/前导空格等形态按「无档位」处理，本单不收敛 | Architect | 本计划接受即锁定 | 该形态由本仓写入路径（`services/pricing.go` 序列化）不会产生；若真实数据出现 → 另立 Issue（RISK 记录在 `work-summary.md`） |

## Out of Scope

- 不改 `backend/handlers/public.go` 的排序表达式与三段分段（现状已符合 D1/D2）；本单只用测试与负例注入约束它。
- 不改 Home 页取数与缓存键（由 #3048 负责；其删除的客户端排序调用点不在本单范围）。
- 不新增查询参数、不改端点、不改响应字段集（21 键契约与 `total`/`pageSize` 语义不变）。
- 不引入 migration / 新列 / 索引。
- 不收敛 `pricing` 的历史脏值（分/元混写）与指数记数法（D7）。
- 本地不跑全量 `go test ./...`，由 Gate-Board #2450 波次承担。

## Dependencies

无

### Files

- `backend/testdata/public_instruments_price_sort.json`
- `backend/handlers/public_instruments_sort_3047_test.go`
- `frontend-mobile/src/utils/pricing.js`
- `frontend-mobile/src/utils/homeSort.js`
- `frontend-mobile/src/utils/homeSort3056.test.mjs`
- `docs/spec/api/api.md`
- `scripts/verify-3056.sh`
- `docs/evidence/3056/plan.md`
- `docs/evidence/3056/R1-sort-contract.txt`
- `docs/evidence/3056/R2-js-rounding.txt`
- `docs/evidence/3056/R3-api-doc.txt`
- `docs/evidence/3056/evidence.json`
- `docs/evidence/3056/work-summary.md`
- `docs/evidence/3056/changed-files.txt`
- `docs/evidence/3056/pre-ready-3056.json`

### Workload

- Size: L
- Basis: 7 个实现/文档文件（夹具 + Go 契约测试 + 2 个前端 helper + 新 JS 测试 + API 文档 + 证据 runner）＋ 3 条证据行；含 API 契约文档口径变更、一次性 PG 与负例注入；无 migration、无新列、无跨仓依赖
- Confidence: medium（主要风险是十进制 half-up 的 JS 实现与 `String()` 最短往返表示的依赖，已由夹具判别位 + `JS_TOFIX_DIFF` 负例兜底）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3056.sh r1`（一次性 PG + 两次缺陷注入）/ `r2`（Node 22）/ `r3`（秒级静态）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3056 --summary-file docs/evidence/3056/work-summary.md --changed-files docs/evidence/3056/changed-files.txt --evidence-file docs/evidence/3056/evidence.json --report docs/evidence/3056/pre-ready-3056.json`
- 全量：`go build ./...` 本地执行；`go test ./...` 由 Gate-Board #2450 波次承担。

*Model: DeepSeek V4.1 Flash 1017*

