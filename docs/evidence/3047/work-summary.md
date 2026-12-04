## Work Summary — #3047 公共乐器列表服务端价格排序 `sort=price_asc|price_desc`

**Commit**: ``aadc00713`（全 `aadc007135490a18c88d9bc9be8ea0ee4861b49b`）`（docs 先行：``05680febf``）
**Worktree**: `/tmp/opencode/tuneloop/wt-3047`（`issue-3047`，base `origin/develop` @ `cbe08e1ec`）

### 修改内容

| 文件 | 改动 |
|------|------|
| `backend/handlers/public.go` | 新增 `sort` 解析与三段价格排序表达式（常量 SQL 片段，无参数拼接）；`sort` 模式服务端过滤 `archived`/`lost`；缺省顺序与可见性保持不变 |
| `backend/handlers/public_instruments_sort_3047_test.go` | 排序契约测试（真实 PG + 生产 handler + JSON 响应）：两个 mode 的完整 id 序列、三段分段、稳定序、逐件展示价（响应派生 + SQL 表达式双检）、坏 pricing 降级、归档/丢失排除、分页自洽、缺省/未知 `sort` 不回归 |
| `backend/testdata/public_instruments_price_sort.json` | 共享排序夹具（S2b 的唯一期望来源）：17 行输入 / 2 个 mode 期望 id 序列 / `excluded` |
| `docs/spec/api/api.md` | 公共乐器列表登记 `sort` 参数 + 新增 5.1.1.1 小节（三段语义、稳定序、过滤、缺省不回归） |
| `scripts/verify-3047.sh` | 证据生成器：r1（契约 + `-overlay` 变异负例）、r2（缺省不回归）、r3（文档登记 + 端点注册表） |

### 关键实现口径（与前端 helper 逐件一致）

1. 展示价（元） = pricing.tiers[].daily_rate 的最小正值 → 回退 `base_daily_rate/100` → pricing.daily_rent；比较前 `ROUND(x, 2)`（对齐 Number(raw.toFixed(2))）。
2. 三段：`cls = 0`（可租有价，按展示价）→ `1`（可租无价）→ `2`（非可租），`price_desc` 只反转第 1 段。
3. 稳定序 `sn, id`；`sn` 为 NULL 时按空串（对齐前端 `stableKey` 的 `''`）。
4. 坏输入降级而非 500：`pricing` 为 jsonb null / `tiers` 非数组 / `daily_rate` 非数字 → 逐级回退到「无价」。
5. 缺省/未知/空 `sort` → `ORDER BY created_at DESC` 且不过滤归档/丢失（#2451 契约不变）。

### 共享夹具消费口径（给 S2b）

`backend/testdata/public_instruments_price_sort.json` 是双端唯一期望来源，消费顺序固定为：

1. **先**按 `excluded`（SN 列表）剔除归档/丢失行——服务端 `sort` 模式已做同样过滤，前端 `normalizeHomeInstrumentPages` 也丢弃这两种状态；
2. **再**对剩余行排序/比对，sort_modes.price_asc / sort_modes.price_desc 就是剔除后的完整 id 序列（15 条）；
3. rows[].class（0/1/2）与 rows[].display_price_yuan（无价行是 `null`）供逐件对照。

直接拿 `rows`（含 `excluded` 行）喂 `sortHomeInstruments` 会把归档/丢失行归入末段，序列会多 2 条——这不是夹具错，而是漏了第 1 步。

### 同类路径对称扫描

`grep -n "Order(\"created_at DESC\")" backend/handlers/*.go` 全库扫描后确认：`GetPublicInstruments` 是本单唯一改动点；其它端点的 `created_at DESC` 与本单语义无关（不改）。`sort` 解析只在 `GetPublicInstruments` 内新增，未引入共享 helper 的第二个调用点；`publicInstrumentVisibleStatusSQL` 仅被这一个 handler 使用。

### 验证层级

- **定向**：`go test ./handlers -run '^(TestPublicInstrumentsPriceSort3047|TestPublicInstruments_QueryCountInvariant_2451|TestPublicInstruments_ResponseContract_2451|TestPublicInstruments_MissingSiteAndTenantDefaults_2451)$' -count=1`（一次性 PG 127.0.0.1:15433 / `tuneloop_test_3047`）。
- **编译**：`go build ./handlers` + `go vet ./handlers`。
- **全量**：本单为子任务（`Gate Scope: local` / `Gate-Board: #2450`），`go build ./...` + `go test ./...` 由批次 #2450 承担。

### 红绿实证（`-overlay` 注入缺陷版，逐项证明断言在把关）

| 变异 | 期望转红 | 实测 |
|------|----------|------|
| `direction = "DESC"` → `"ASC"` | `DESC_MATCH=0` | `DESC_MATCH=0` → reproduced |
| 可见性过滤换成 `1 = 1` | `EXCLUDED_OK=0` | `EXCLUDED_OK=0` → reproduced |
| tier 取最小 `MIN(` → `MAX(` | `PRICE_MATCH=0` | `PRICE_MATCH=0` → reproduced |
| 未知 `sort` 落到 `price_asc` | `UNKNOWN_SORT_DEFAULT=0` | `UNKNOWN_SORT_DEFAULT=0` → reproduced |
| 去掉 `jsonb_typeof` 守卫 | 测试 FAIL（坏 pricing 让查询报错） | 用例 FAIL → reproduced |

### 契约三向核对（P7）

| 方向 | 内容 |
|------|------|
| Plan/API | 计划 §3 B1–B7：`sort` 取值、价格口令、三段、稳定序、过滤、文档 |
| 文档 | `docs/spec/api/api.md` 5.1.1 查询参数表 + 新增 5.1.1.1（`api-endpoint-check.sh --check` 对本单新增行：`OK=1 UNKNOWN=0 TOTAL=1`） |
| handler | `GetPublicInstruments` 实际读取 `sort` 并构造 `ORDER BY`；同一常量片段在测试里对每行求值并与夹具 `display_price_yuan` 逐件比对 |

### Accepted Plan 对照

| 计划项 | 完成 |
|--------|------|
| B1 `sort` 解析（大小写不敏感、去空格、未知→缺省） | 完成 |
| B2 价格表达式（tier 最小正值 → base/100 → daily_rent，`ROUND(,2)`） | 完成 |
| B3 三段排序（`price_desc` 只反转类 0） | 完成 |
| B4 `sort` 模式过滤 `archived`/`lost` | 完成 |
| B5 共享夹具 `backend/testdata/public_instruments_price_sort.json` | 完成（17 行 ≥ 11） |
| B6 契约测试 `backend/handlers/public_instruments_sort_3047_test.go` | 完成 |
| B7 `docs/spec/api/api.md` 登记 | 完成 |
| B8 `scripts/verify-3047.sh`（r1/r2/r3 + provenance） | 完成 |

### Verification Matrix（逐行状态）

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） | 状态 |
|--------|-----------|-----------|----------|----------|----------|------------------------|------|
| B1–B6 排序契约（三段/升/降/稳定序/无价/非可租/坏 JSON/过滤） | `backend/handlers/public.go` | `go test ./handlers -run '^TestPublicInstrumentsPriceSort3047$' -count=1 -v` | 修后 HEAD；`bash scripts/verify-3047.sh r1`（一次性 PG 播种夹具后调用生产 handler） | Go + PostgreSQL（一次性） | 11 token 全为期望值 | `docs/evidence/3047/R1-sort-contract.txt` | PASS |
| B2/B3 缺省模式与 #2451 契约不回归 | `backend/handlers/public.go` | `go test ./handlers -count=1 -run` 四条用例（本单契约 + #2451 的 N+1 / 21 键 / 缺省值三例） | 修后 HEAD；`bash scripts/verify-3047.sh r2`（一次性 PG） | Go + PostgreSQL（一次性） | 4 token 全为期望值 | `docs/evidence/3047/R2-default-nonregression.txt` | PASS |
| B7 API 文档登记 | `docs/spec/api/api.md` | `bash scripts/verify-3047.sh r3` | 修后 HEAD，静态口径扫描 + 端点注册表校验 | 文档 | 4 token 全为期望值 | `docs/evidence/3047/R3-api-doc.txt` | PASS |

### Evidence Contract（逐行）

| 行 | 结果 | artifact |
|----|------|----------|
| R1 | PASS — `FIXTURE_ROWS=17`、`FIXTURE_INTEGRITY=1`、`ASC_MATCH=1`、`DESC_MATCH=1`、`CLASS_SPLIT=3`、`STABLE_ORDER=1`、`PRICE_MATCH=1`、`BAD_PRICING_OK=1`、`EXCLUDED_OK=1`、`UNKNOWN_SORT_DEFAULT=1`、`TEST_EXIT=0`；5 个负例全部转红 | `docs/evidence/3047/R1-sort-contract.txt` |
| R2 | PASS — `DEFAULT_ORDER_SAME=1`、`LEGACY_TESTS_PASS=3`、`NPLUS1_OK=1`、`TEST_EXIT=0` | `docs/evidence/3047/R2-default-nonregression.txt` |
| R3 | PASS — `API_DOC_SORT=1`、`API_DOC_SEMANTICS=1`、`API_DOC_DEFAULT=1`、`ENDPOINT_REGISTRY_OK=1` | `docs/evidence/3047/R3-api-doc.txt` |

机器可读汇总：`docs/evidence/3047/evidence.json`（`dirty=false`、逐行 `pass=true`、`plan_sha256` 已记录）。

### G0 Golden Acceptance

| 变更点 | fixture | entry | artifact | assertions | negative |
|--------|---------|-------|----------|------------|----------|
| R1 | `backend/testdata/public_instruments_price_sort.json`（17 行，含多档/单档/无 tiers/回退/坏 tiers/坏档值/无价/非可租/同价/空 sn/round 边界/归档/丢失） | `bash scripts/verify-3047.sh r1` | `docs/evidence/3047/R1-sort-contract.txt` | 两 mode id 序列逐字等于 `sort_modes`；`class` 恒 0→1→2；同价与类 1/2 按 `sn,id` 升序；逐件 `display_price_yuan` 与响应派生值及 SQL 表达式值一致；`excluded` 不出现；未知/空 `sort` 顺序 == 缺省顺序 | 见红绿实证表（5/5 转红） |
| R2 | 同一夹具 + 既有 #2451 fixture | `bash scripts/verify-3047.sh r2` | `docs/evidence/3047/R2-default-nonregression.txt` | 缺省序列 == `created_at DESC`；3 条 #2451 用例全绿（含 N+1 不变式） | 缺省顺序被改 → `DEFAULT_ORDER_SAME=0`；N+1 回归 → `NPLUS1_OK=0` |
| R3 | `docs/spec/api/api.md` 新增段落 + `scripts/api-endpoint-check.sh` | `bash scripts/verify-3047.sh r3` | `docs/evidence/3047/R3-api-doc.txt` | 文档含 `sort=price_asc\|price_desc`、三段语义、缺省口径；新增行端点 `OK=1 UNKNOWN=0 TOTAL=1` 且 `GET /api/public/instruments` 仍在 backend/main.go 注册 | 写成新端点/新方法 → `ENDPOINT_REGISTRY_OK=0` |

### Dependency Order / 验收规则

- 前置层：本单是 S2 的 foundation（服务端排序 owner），无上游依赖（`## Dependencies` 为空）；下游 #3048 只读消费本单夹具。
- 未修改任何验收工具/规则（`scripts/api-endpoint-check.sh`、pre-ready-check.sh、矩阵口径均未改；`scripts/verify-3047.sh` 是本单新增的证据执行器）。
- `sort` 模式**未**新增 `exclude_status` 等其它查询参数（D2）；未引入 migration / 新列 / 索引（D4）；未改既有 #2451 断言（D3）。

### 人工/部署侧

- 本单不产生部署侧待办：真机 ≤1.0s 的最终读数由 Owner 预生产体验版 HAR 回评（S2b 之后，属 #2995 父单的部署侧项，不在本单矩阵内）。

### Remote

`remote: origin/issue-3047 (branch tip = 本轮 evidence commit); fix=aadc00713 pushed=yes; evidence pushed=yes`

*Model: DeepSeek V4.1 Flash 1017*

### Pre-ready gate

- 命令：`~/.config/opencode/scripts/pre-ready-check.sh 3047 --summary-file docs/evidence/3047/work-summary.md --changed-files docs/evidence/3047/changed-files.txt --evidence-file docs/evidence/3047/evidence.json --report docs/evidence/3047/pre-ready-3047.json --fix-commit aadc00713 --affected-cmd "cd backend && go test ./handlers -count=1 -run '^TestPublicInstrumentsPriceSort3047$'"`
- `RESULT: PASS`（`overall=PASS`），报告已持久化：`docs/evidence/3047/pre-ready-3047.json`
- 关键行：`P2 PASS`（3/3 矩阵行）、`P4 PASS`（affected 定向测试）、`P12 PASS`（3 行合同）、`P13 PASS`（fix + evidence 在 `origin/issue-3047`）、`P6 PASS`、`P19 PASS`、`P20 PASS`。
- 附加：`go build ./...` 通过（`backend/`，经 heavy-run.sh）。

### 附加说明

- 本单未修改任何前端文件（S2b/#3048 负责消费 `sort`）。
- 夹具消费口径见上「共享夹具消费口径（给 S2b）」一节。
