## Accepted Plan (Rev 2)

Issue: #3339 — [Perf] handlers 包运行时 755s→（估 ≥1215s）且用例 1420：profiling + 按包隔离测试库以恢复包级并行
Checks-Index: v1

Tags: code:go, perf, test-infra

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,perf,test-infra" --files "backend/handlers/testfixtures/db.go,backend/handlers/testperf_3339_test.go,scripts/verify-3339.sh,docs/ops/test-db-lifecycle.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器输出 `WARN:CHECK_UNKNOWN_TAG perf` 与 `WARN:CHECK_UNKNOWN_TAG test-infra`（两个标签未在 `index.tsv` 注册）→ 记入 Decision Lock D7，其要求由 AGENTS.md 既有硬规则承载（后端行为必须带测试、禁止静默吞错、pre-ready gate、证据必须持久化）。
> `WARN:CHECK_CAP dropped=...`（cap=5）：被丢弃的 `reachability` / `silent-error-check` / `test-and-audit-card` / `contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence` / `core-doc-check` / `core-update-audit` / `design-doc-coverage` / `db-migration-check` / `migration-audit` / `multi-node-collaboration` 记为 `SKIP:CHECK_NOT_SELECTED`。
> `enum-validation` / `import-removal` 经内容判定**不适用**（本单不新增枚举/状态字符串，也不移动或合并文件、不删除 import）→ `SKIP:NOT_APPLICABLE`。
> **light 边界**：本轮只读 `gh` / `git show|log|diff|ls-tree` / `grep` / `sed` / `jq` / `ls`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。R1/R2 的运行时证据由 `/work` 在 heavy 节点生成。

## Rev 2 变更摘要（plan_gap 补充；实现不变）

来源：本 Issue 的 `## 计划缺口` 评论（2026-12-12，`root_cause: plan_gap`）。Rev 1 落地后，R2 行暴露两个**验收口径**缺陷（不是实现缺陷），Rev 2 只改口径与 runner 的 `emit_r2`：

| # | Rev 1 口径 | Rev 2 口径 | 理由 |
|---|---|---|---|
| 1 | `SUITE_FAIL_COUNT=0`（绝对零失败） | `BASELINE_FAIL_COUNT=<n>` + `NEW_FAILURES=0`（差分；与 pre-ready P5 同口径） | 执行环境的 IAM 实例不可达 → 14 个 IAM 依赖用例固定 ~15s 超时失败，与本单无关；绝对 0 在该环境**不可达**。P5 本身即差分（`pre-ready-check.sh:1064-1071`），R2 不应比 P5 更严 |
| 2 | `RESET_P50_RATIO_PCT` ≤ 60（`total` p50 比值） | `PROBE_P50_RATIO_PCT` ≤ 20（`schema_probe + empty_probe` 的 p50 之和） | `total` 的 66%–83% 是服务端 `TRUNCATE ... CASCADE`（不可压缩，D2 锁定语义），随同机其它运行在 **51%–73%** 漂移；被优化对象本身（探测往返）在 **387ms→25ms** 区间稳定 |
| 3 | `HANDLERS_NO_REGRESSION` = after ≤ before×1.03 | after ≤ before×**1.15**，并新增 `R2_SUITE_RAN=1` | 同提交两次独立运行差 **2.5%**（1186s vs 1157s），1.03 落在噪声带内；实测 after=832s（−28%），1.15 仍有 ≥43% 余量，不会掩盖真回归。`R2_SUITE_RAN` 防「全包没跑成 → 0s 也算不回归」 |
| 4 | `RESET_P50_MS_AFTER` 参与比值门 | 降级为记录值 `RESET_TOTAL_MS_AFTER`（无数值门） | 该阶段不可压缩（scratch 实测 506–571ms），设为门限只会引入漂移；它仍作为「热点占比」证据记录 |
| 5 | 失败口径无审计可见性 | 新增「基线与 fix 侧失败集合」表 + `FAILURE_TABLE_ROWS=<n>` + `FAILURE_TABLE_CONSISTENT=1` | 差分口径必须能被人审阅：表里逐条列出失败用例与其首行错误，行数须与 `BASELINE_FAIL_COUNT` 一致 |

**影响面（限制在 R2）**：Verification Matrix R2 行 / G0 Assertions 的 R2 条目 / Evidence Contract R2 行 / Decision Lock（D5 改写 + D8–D10 新增）/ 执行顺序；runner 只改 `emit_r2`（并顺带修正 R3 G0 的 fixture 描述，见下）。**不改**：`db.go` 实现、`testperf_3339_test.go`、`docs/ops/test-db-lifecycle.md`、R1/R3/R4 的 token 与产物形态、任何用例断言。

> R3 G0 fixture 事实更正：R3 的每包耗时实际取自 **R1 产物**（`## Package elapsed` 表，同一命令形态、同一分支），仓库里已提交的 batch 证据只有聚合墙钟（`full-gate.txt`），不含逐包行；Rev 1 的 G0 写成「两轮 batch gate 日志真身」与 runner 实现不符，Rev 2 改为准确表述。

## 0. 事实口径（只读核对；Rev 1 为 `origin/develop` @ `32f796d99`，Rev 2 复核为 @ `65af84097` + `origin/issue-3339` @ `9f733d28f`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| handlers 单包运行时 ≈ **800s**，是整轮 gate 的绝对主体 | `docs/evidence/batch/2026-11-26-B/full-gate.log`（commit `9ab8b0234`，命令 `go test ./... -count=1 -timeout 20m -p 2`）：`ok tuneloop-backend/handlers 800.107s`、`services 17.048s`、`database 3.858s`、其余合计 < 1s | 本单主战场就是 handlers；包级并行收益上限 = 非 handlers 之和 |
| 历史同口径读数 | `docs/evidence/batch/drift-backfill-1128/full-gate.log`：`handlers 769.326s`、`services 12.288s`、`database 2.325s` | 两轮独立样本 → 800s±4%，可作基线区间 |
| 用例规模 | `grep -rn '^func Test' backend/handlers/*_test.go \| wc -l` → **1381**；测试文件 **413** | 与 Issue 正文的 1420 同一量级（Issue 用 `git grep -c` 含子目录口径） |
| per-test 重置调用点 | `grep -rn 'SetupTestDB(' backend/handlers/*_test.go` → **654 处**，命中 **299** 个文件 | 每个调用点一次「建表探测 + 清表 + seed」 |
| per-test 重置实现（热点候选） | `backend/handlers/testfixtures/db.go:140-201`（`SetupTestDB`）、`:203-266`（`ResetTestDB`） | 见下两行 |
| 每个 `SetupTestDB` 逐表调用 `Migrator().HasTable` | `backend/handlers/testfixtures/db.go:156-165`（`allTables` 约 90 个模型） | GORM postgres migrator 的 `HasTable` 内部还会再查一次 `CurrentDatabase()` → 每表 **2 次往返** |
| 每个 `ResetTestDB` 逐表空探测 | `backend/handlers/testfixtures/db.go:215-224`（`SELECT 1 FROM "<tb>" LIMIT 1`） | 每次 reset 约 90 次往返；`#2336` 只优化了「TRUNCATE 哪些表」，没有合并探测本身 |
| 清表与兜底语义（必须保持等价） | `db.go:226-262`：`SET LOCAL lock_timeout='20s'` + `TRUNCATE ... RESTART IDENTITY CASCADE`，失败后报告 blockers → 终止泄漏连接 → 重试一次；`:225`/`:265` 调 `SeedTemplateBaseline` | 优化只能改「怎么算出要 truncate 的表集合」，不得改语义 |
| 模板库/run 库生命周期 | `backend/handlers/main_test.go:135-236`（`TestMain`：`EnsureTemplate` → `CloneTemplate` → `AssertCentsSchema` → `m.Run()` → `DROP DATABASE`）；`docs/ops/test-db-lifecycle.md` | run 库是**包级单例**，这是包内并行的根障碍 |
| run 库名解析 | `backend/handlers/main_test.go:29-73`（`resolveTestDBName`：`TUNELOOP_TEST_DB` → `tuneloop_test_<node>_<hash>` → `tuneloop_test`） | 与 services 的解析链共用同一个 env |
| services/database 的库名解析 | `backend/services/testdb_2949_test.go:54-70`（`TUNELOOP_TEST_DB` → `TUNELOOP_DB` → `tuneloop`）、`backend/database/tenant_id_p4_batch1_2643_test.go:101`（缺省 `tuneloop`） | 单次 env 导出会让 handlers 与 services 指向同库 |
| 全量并行度已有单一来源 | `scripts/gate.sh:1-16`（`-p 1` 与其理由注释，来自已关闭的 #3315）；`scripts/batch-gate.sh` 默认命令委托 `bash scripts/gate.sh` | 本单**不改**这两处（Issue Out of Scope） |
| 波次单包预算 | `HiJohns/opencode` 仓库 `scripts/gate-wave.sh:63`（`GATE_WAVE_P4_TIMEOUT` 默认 600s）与 `:766`（`go test <pkg> -timeout`） | #3338 的 660s 超时即命中该预算；本单不改预算 |
| 直接诱因 | #3338 body：`*** Test killed with quit: ran too long (11m0s). FAIL tuneloop-backend/handlers 660.015s`，栈停在 `ResetTestDB` | 说明单次 reset 卡住会直接吃掉整轮预算 |
| Rev 1 轮次实测（三样本，同命令 `cd backend && TUNELOOP_TEST_DB=tuneloop_test_3339 go test ./... -count=1 -json -timeout 30m -p 1`） | base A `fe6ab86b6`：1186s / reset total p50 762ms；base B（干净树重跑）`fe6ab86b6`：1157s / 1102ms；fix `9f733d28f`：832s / 557ms | total p50 比值 73% / 51%（同提交漂移）→ 不能作验收门；墙钟 −28% |
| 探测阶段实测（被优化对象本身） | base：`schema_probe + empty_probe` = 232ms（A）/ 387ms（B）→ fix：**25ms** | 该信号对主机负载不敏感（比值 6%–11%），Rev 2 以其为 R2 主门 |
| 执行环境失败集（14 例，全部 IAM 依赖） | 复现 `cd backend && go test ./handlers -run '^TestTechnicianProfile_CRUD$' -count=1 -v` → `Post "http://<iam>:5561/api/v1/auth/token": context deadline exceeded` → `--- FAIL: TestTechnicianProfile_CRUD (16.02s)`（每例固定 ~15s 客户端超时） | 与本单无关的主机级环境事实；pre-ready P5 已按差分验收（`FULL_GATE_NEW_FAILURES=0` + `BASELINE_FAIL_COUNT=<n>`，`pre-ready-check.sh:1064-1071`） |
| 用例规模漂移（决定 A/B 必须同基线测量） | `586ce4095`（分支基点）**1420** → `origin/issue-3339` **1423** → `origin/develop`（`65af84097`）**1433**（命令 `git grep -h '^func Test' <ref> -- 'backend/handlers/*_test.go' \| wc -l`） | `origin/develop` 已领先分支 **39** 个提交且新增 13 个 handlers 用例 → R1/R2 必须在**同一分支谱系**上先测完，再 merge `origin/develop`，否则墙钟比较混入测试集变化 |
| Rev 1 执行产物（已推送，Rev 2 不重复实现） | `origin/issue-3339`：`fe6ab86b6`（测量夹具 + runner + plan 快照；`db.go` 仅加测量钩子）、`9f733d28f`（§1.2 A+B + 文档 + runner 加固） | R1 的 provenance 基准 = `fe6ab86b6`；R2 = `9f733d28f` 及其后代 |

## 1. 变更设计

### 1.1 目标（与 Issue 三个目标一一对应）

| Issue 目标 | 本单交付 | 证据行 |
|---|---|---|
| 1. 先做 profiling：top 热点（按用例聚合）+ 夹具阶段耗时 | 在 base（含测量夹具的提交）上跑一次 `go test ./... -json` 得 top-10 用例；再用测量夹具按阶段（schema 探测 / 空表探测 / TRUNCATE / seed / 合计）取 p50/p90 | R1 |
| 2. 在热点中落实**至少一项确定性优化**，并有前后对比 | 把 per-test reset 的**逐表往返合并为常数次往返**（语义完全等价），并用同一节点、同一命令给出 `HANDLERS_RUNTIME_SEC` 与探测阶段 p50 的前后值 | R2 |
| 3. 评估「按包隔离测试库」以恢复包级并行 | 用已落库的两轮 batch gate 日志量化包级并行上限，给出「包级并行 ≈ 2.7%，数量级收益只能来自包内 worker 隔离」的结论 + 已另立 follow-up #3340 | R3 |

### 1.2 优化设计（`backend/handlers/testfixtures/db.go`，语义等价）

> **状态**：A/B 已实现并推送（`9f733d28f`，分支 `issue-3339`）；Rev 2 **不改实现**。下面的设计与已落地代码逐条对应（`allExpectedTablesExist` / `nonEmptyTables`），仅作为审计基准。

**A. `SetupTestDB` 的建表探测：逐表 `Migrator().HasTable` → 一次 `information_schema` 查询**

- 用 `gorm.Statement` 在内存里把 `allTables` 解析成表名（`stmt.Parse(model)` → `stmt.Table`，纯本地、无往返），进程内缓存一次（`sync.Once`）。
- 一条查询：`SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND table_name = ANY($1)`；与期望表集合比较。
- 集合完整 → 走原 `ResetTestDB`；**缺任一表 → 原样走既有「DROP ALL + CreateTable + invoice_application_orders + iam_sub」兜底分支**（兜底分支代码不改，只改判定入口）。
- 判定必须 fail-closed：查询出错或结果数 < 期望数 → 视为「不完整」走兜底（不得因为查询失败而误判为完整）。

**B. `ResetTestDB` 的空表探测：逐表 `SELECT 1 ... LIMIT 1` → 单条语句**

- 保留第一条 `SELECT tablename FROM pg_tables WHERE schemaname='public'`（1 次往返）拿到表清单。
- 把「哪些表有行」改成**单条**语句：以表清单动态拼一条 `SELECT t FROM (SELECT 'users' AS t WHERE EXISTS (SELECT 1 FROM "users" LIMIT 1) UNION ALL ...) s`，一次取回非空表集合。
- 单条语句失败 → **保守地把全部表纳入 truncate 集合**（等价于旧行为里「探测出错就不跳过该表」）。
- 其余保持原样：`TRUNCATE ... RESTART IDENTITY CASCADE`、同 session 的 `SET LOCAL lock_timeout='20s'`、失败后 blockers 报告 + 终止泄漏连接 + 重试一次、`SeedTemplateBaseline`。

**C. 往返次数变化（目标）**：每个 `SetupTestDB` 从约 `90×2 + 90 + 4 ≈ 274` 次往返降到**≤ 8 次**（终止泄漏连接 1 + 建表探测 1 + 表清单 1 + 空表探测 1 + TRUNCATE 含 BEGIN/SET/COMMIT 3 + seed 1）。

**D. 不做的事**：不改 `TRUNCATE` 语义（不得换成逐表 `DELETE`）、不改 `allTables` 内容、不改模板/克隆生命周期、不引入 `t.Parallel`、不改任何用例断言。

### 1.3 测量夹具与回归守卫（新增 `backend/handlers/testperf_3339_test.go`）

| 用例 | 行为 | 何时跑 |
|---|---|---|
| `TestPerf3339FixturePhases` | `TUNELOOP_PERF_3339=1` 时跑 20 轮：分别计时「建表探测 / 空表探测 / TRUNCATE / seed / `SetupTestDB` 合计」，打印 `PERF339_<PHASE>_P50_MS=` / `_P90_MS=`（整数）；未设该 env 时 `t.Skip` | 仅 R1/R2 的 runner 显式调用（`-run '^TestPerf3339FixturePhases$'`） |
| `TestTestDBResetClearsRows_3339` | 写 3 张表（父表 users + 子表 orders + 无关表 coupons，按 `SeedTenantFK`/`SeedOrderParents` 建成合法 FK 图）→ `SetupTestDB` → 断言三表行数均为 0，且 `pricing_templates` 的 `system_default` 仍存在（seed 未被破坏） | 每次套件（防御优化把清表改坏） |
| `TestTestDBResetRebuildsMissingTable_3339` | 先写一行标记行 → `DROP TABLE coupons CASCADE` → `SetupTestDB` → 断言 `coupons` 已重建、标记行已被清掉、后续 `ResetTestDB` 不再报错 | 每次套件（防御兜底分支被误删） |

> 三张表的选择：`coupons` 无外键子表，`DROP` 成本低；`orders` 依赖 `users/instruments`，走既有 `SeedOrderParents` 保证严格 schema 下可插入。

### 1.4 证据 runner（新增 `scripts/verify-3339.sh`）

- 遵循 #3046：`source scripts/verify-lib.sh`；每个模式首行 `verify_lib_provenance 3339`，末段 `verify_lib_finish 3339 --dir docs/evidence/3339`（整张合同对账，对账失败即 `RESULT: FAIL`）。
- 模式 `r1|r2|r3`：
  - `r1`：**先缓存再渲染**。若 `tmp/3339/handlers-base.json` 缺失，则经 `$HOME/.config/opencode/scripts/gate-run.sh --repo . --commit HEAD --command 'cd backend && go test ./... -count=1 -json -timeout 30m -p 1' --log tmp/3339/handlers-base.jsonl --no-cache` 跑一次（host 锁、约 15 min）；再跑测量夹具（`-run '^TestPerf3339FixturePhases$'`，env `TUNELOOP_PERF_3339=1`）得阶段耗时；`--checklist` 抄写 token 后渲染 `R1-profiling.txt`。
  - `r2`：同样的 `go test ./... -json` 在 fix commit 再跑一次（`tmp/3339/handlers-fix.json`），加跑 `-run 'TestTestDBReset'` 的两个守卫用例；渲染 `R2-reset-opt.txt`。
  - **`r2` 的 Rev 2 口径（只改 `emit_r2`，其余模式不动）**：
    - **探测比值**：`PROBE_P50_MS_BEFORE` = base 采样里 `PERF339_SCHEMA_PROBE_P50_MS + PERF339_EMPTY_PROBE_P50_MS`，`PROBE_P50_MS_AFTER` 同理取自 fix 采样；`PROBE_P50_RATIO_PCT` = `round(AFTER×100/BEFORE)`；`PROBE_P50_WITHIN_TARGET=1` iff 比值 ≤ 20；`PROBE_SAMPLES_OK=1` iff 两侧同一阶段都有 20 轮样本且两值 > 0（防「采样缺失 → 比值 0 → 假绿」）。base 采样优先读 `tmp/3339/perf-base.log`（R1 重渲染时同目录），缺失则回退解析 `R1-profiling.txt` 的阶段表；两者都缺失 → `PROBE_SAMPLES_OK` 不为 1（判红，不得静默跳过）。
    - **失败差分**：`BASELINE_FAIL_COUNT` = base 侧 `Action:"fail"` 的用例数；`NEW_FAILURES` = `comm -13 <base 失败集> <fix 失败集>` 行数；新增「## Failure sets」表，逐条打印 `用例名 | 首行错误`，并给出 `FAILURE_TABLE_ROWS` 与 `FAILURE_TABLE_CONSISTENT=1`（表行数 == `BASELINE_FAIL_COUNT` 且 `NEW_FAILURES=0`）。
    - **墙钟**：`HANDLERS_RUNTIME_SEC_AFTER`（fix 侧 handlers 包 elapsed）+ `R2_SUITE_RAN=1`（runtime>0 且用例数>0）+ `HANDLERS_NO_REGRESSION=1` iff `AFTER ≤ BEFORE×1.15`；
    - **记录值（不设门）**：`RESET_TOTAL_MS_AFTER`（fix 侧 `TOTAL` p50）。
    - 前后对比表：5 个阶段行 + 1 行 `PROBE (derived)` + 1 行 `suite_total` → `R2_PHASE_ROW_COUNT=6`（阶段行数，不含 `suite_total`）。
  - `r3`：只读 + 计算。每包时长取自 **R1 产物的 `## Package elapsed` 表**（同一命令形态、同一分支；仓库里已提交的 batch 证据只有聚合墙钟，不含逐包行）；`grep` 出 `TUNELOOP_TEST_DB` 的非 handlers 解析方（`serviceTestDBName2949` / `p4DSN`）；`gh issue view 3340 --json state` 断言 follow-up 仍 OPEN；渲染 `R3-isolation-eval.txt`。
- 缓存的意义：`verify_lib_finish` 要对**整张合同**对账，首遍兄弟产物未齐时必然红；重跑 `r1`/`r2` 若命中 `tmp/3339/` 的原始日志则**不再重跑 ~20 min 的全包**，只重渲染 + 对账。因此执行顺序是：`r1 → r2 → r3 → r4 → 再整体 r1 r2 r3 r4`，四条产物最终均为 `RESULT: PASS`。
- 重命令统一走 `$HOME/.config/opencode/scripts/gate-run.sh`（host 锁）；该脚本缺失时回退 `heavy-run.sh --scope host --`，再缺失才直跑（并在产物里记录 `RUNNER=`）。

### 1.5 文档（`docs/ops/test-db-lifecycle.md`）

在「初始化顺序」之后新增一节 **「per-test 重置（#3339）」**：写明 `SetupTestDB` 的判定入口（一次 `information_schema` 查询 + fail-closed 兜底）、`ResetTestDB` 的单语句空表探测 + 保守回退、往返次数由 ~274 降到 ≤ 8、以及「库/模式仍是包级单例，包内并行属 #3340」。该文件不在 AGENTS.md 的 Core Documents 清单内，故不触发 `[Core Update Required]`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 热点 profiling：top-10 用例 + 夹具五阶段耗时 + reset 占比（base，含测量夹具未含优化） | `backend/handlers/testperf_3339_test.go` | `bash scripts/verify-3339.sh r1` | 干净树、`TUNELOOP_PERF_3339=1`、真实 PG 测试库（模板克隆） | backend（Go test，heavy） | `HANDLERS_RUNTIME_SEC=<n>`、`HANDLERS_TEST_CASES=<n>`、`TOP10_ROW_COUNT=10`、`PHASE_ROW_COUNT=5`、`RESET_P50_MS_BEFORE=<n>`、`RESET_P90_MS_BEFORE=<n>`、`RESET_CALLS=<n>`、`RESET_SHARE_PCT_BEFORE=<n>`；产物含 top-10 表与五阶段表 | `docs/evidence/3339/R1-profiling.txt` |
| R2 确定性优化：per-test reset 往返 ~274 → ≤ 8，语义等价；探测阶段耗时大幅下降、墙钟不回归、失败集合不扩大 | `backend/handlers/testfixtures/db.go` | `bash scripts/verify-3339.sh r2` | fix commit、与 R1 同一分支谱系、同节点、同命令、`TUNELOOP_PERF_3339=1` | backend（Go test，heavy） | `PROBE_P50_MS_BEFORE=<n>`、`PROBE_P50_MS_AFTER=<n>`、`PROBE_P50_RATIO_PCT=<n>`、`PROBE_P50_WITHIN_TARGET=1`、`PROBE_SAMPLES_OK=1`、`RESET_TOTAL_MS_AFTER=<n>`、`HANDLERS_RUNTIME_SEC_AFTER=<n>`、`R2_SUITE_RAN=1`、`HANDLERS_NO_REGRESSION=1`、`BASELINE_FAIL_COUNT=<n>`、`NEW_FAILURES=0`、`FAILURE_TABLE_ROWS=<n>`、`FAILURE_TABLE_CONSISTENT=1`、`R2_PHASE_ROW_COUNT=6`、`RESET_CLEARS_ROWS=1`、`RESET_REBUILDS_AFTER_DROP=1` | `docs/evidence/3339/R2-reset-opt.txt` |
| R3 按包隔离评估：量化包级并行上限，给出「数量级收益在包内 worker 隔离」的结论并落地 follow-up | `docs/evidence/3339/R3-isolation-eval.txt`、#3340 | `bash scripts/verify-3339.sh r3` | 只读既有 batch 证据 + 静态口径 + `gh` 查询 | backend/仓库文档 | `PKG_HANDLERS_SEC=<n>`、`PKG_NON_HANDLERS_SEC=<n>`、`PKG_SERIAL_SUITE_SEC=<n>`、`PKG_HANDLERS_SHARE_PCT=<n>`、`PKG_PARALLEL_GAIN_PCT=<n>`、`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`WITHIN_PKG_CEILING_SEC=<n>`、`ENV_OVERRIDE_READER_FILES=2`、`DEFAULT_DB_NAME_SHARED=1`、`FOLLOWUP_ISSUE_EXISTS=1` | `docs/evidence/3339/R3-isolation-eval.txt` |
| R4 文档口径：per-test 重置的判定入口/往返次数/不改变隔离边界写进运维文档 | `docs/ops/test-db-lifecycle.md` | `grep -n 'per-test 重置（#3339）' docs/ops/test-db-lifecycle.md` | 文档落地后 | 仓库文档 | 命中 1 处小节标题，且同节含 `information_schema`、`≤ 8`、`#3340` 三个锚点 | `docs/evidence/3339/R4-doc.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 PG 测试库（`tuneloop_test_*`，由模板克隆）；`TUNELOOP_PERF_3339=1`；base 提交的 `backend/handlers` 全包 | `go test ./... -json -p 1`（经 `scripts/gate-run.sh`）+ `go test ./handlers -run '^TestPerf3339FixturePhases$'` | `docs/evidence/3339/R1-profiling.txt`（文本：provenance + 表格 + token + `RESULT:`） |
| R2 | 同 R1 的库与分支谱系，但提交为 fix commit；reset 前后各 20 轮采样；失败集与 base 逐条比对 | `bash scripts/verify-3339.sh r2`（内部：全包 `-json` + `-run '^TestPerf3339FixturePhases$'` + `-run '^TestTestDBReset'`，经 `scripts/gate-run.sh`） | `docs/evidence/3339/R2-reset-opt.txt` |
| R3 | R1 产物的 `## Package elapsed` 表（同一命令形态、同分支）+ `backend/handlers/main_test.go`、`backend/services/testdb_2949_test.go`、`backend/database/tenant_id_p4_batch1_2643_test.go` 源码 + Issue #3340（`gh issue view 3340 --json state`） | `bash scripts/verify-3339.sh r3`（`awk`/`grep` + `gh issue view 3340`） | `docs/evidence/3339/R3-isolation-eval.txt` |
| R4 | `docs/ops/test-db-lifecycle.md` 真身 | `grep -n`（静态锚点计数） | `docs/evidence/3339/R4-doc.txt` |

### Assertions

- **headers**：四条产物首行严格匹配 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- **row count**：R1 的 top-10 表恰 10 行、阶段表恰 5 行；R2 的前后对比表恰 **6 行阶段**（5 个实测阶段 + 1 行派生 `PROBE`，token `R2_PHASE_ROW_COUNT=6`）+ 1 行 `suite_total`，失败集合表行数 == `BASELINE_FAIL_COUNT`（`FAILURE_TABLE_CONSISTENT=1`）；R4 锚点恰 1 个小节标题。
- **ID set**：R1 `{HANDLERS_RUNTIME_SEC, HANDLERS_TEST_CASES, TOP10_ROW_COUNT, PHASE_ROW_COUNT, RESET_P50_MS_BEFORE, RESET_P90_MS_BEFORE, RESET_CALLS, RESET_SHARE_PCT_BEFORE}`；R2 `{PROBE_P50_MS_BEFORE, PROBE_P50_MS_AFTER, PROBE_P50_RATIO_PCT, PROBE_P50_WITHIN_TARGET, PROBE_SAMPLES_OK, RESET_TOTAL_MS_AFTER, HANDLERS_RUNTIME_SEC_AFTER, R2_SUITE_RAN, HANDLERS_NO_REGRESSION, BASELINE_FAIL_COUNT, NEW_FAILURES, FAILURE_TABLE_ROWS, FAILURE_TABLE_CONSISTENT, R2_PHASE_ROW_COUNT, RESET_CLEARS_ROWS, RESET_REBUILDS_AFTER_DROP}`；R3 `{PKG_HANDLERS_SEC, PKG_NON_HANDLERS_SEC, PKG_SERIAL_SUITE_SEC, PKG_HANDLERS_SHARE_PCT, PKG_PARALLEL_GAIN_PCT, PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE, WITHIN_PKG_CEILING_SEC, ENV_OVERRIDE_READER_FILES, DEFAULT_DB_NAME_SHARED, FOLLOWUP_ISSUE_EXISTS}`；不得出现计划外 token（Rev 1 的 `RESET_P50_RATIO_PCT` / `RESET_P50_WITHIN_TARGET` / `SUITE_FAIL_COUNT` 已删除，见 Rev 2 变更摘要）。
- **derived values**：`PROBE_P50_RATIO_PCT` = `round((SCHEMA_PROBE_P50 + EMPTY_PROBE_P50)_after × 100 / (schema_probe + empty_probe)_before)`（同一 runner 采样，20 轮）；`RESET_SHARE_PCT_BEFORE` = `round(RESET_P50_MS_BEFORE × RESET_CALLS / (HANDLERS_RUNTIME_SEC × 1000) × 100)`；`FAILURE_TABLE_ROWS` = 失败集合表数据行数；`HANDLERS_NO_REGRESSION=1` iff `HANDLERS_RUNTIME_SEC_AFTER ≤ HANDLERS_RUNTIME_SEC × 1.15`；`PKG_PARALLEL_GAIN_PCT` = `round(PKG_NON_HANDLERS_SEC × 100 / PKG_SERIAL_SUITE_SEC)`；`WITHIN_PKG_CEILING_SEC` = `ceil(PKG_HANDLERS_SEC / nproc)`。
- **language**：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- **provenance**：R1 由「测量夹具提交」`fe6ab86b6`（base，fix 的祖先）生成；R2/R3/R4 由 fix commit（`9f733d28f` 或其后的 runner 提交）之后、`dirty=false` 的干净树生成。
- **negative**：R1 若 `-json` 解析出 0 个用例或 0 时长 → `HANDLERS_TEST_CASES=0`（判红），证明不是「空跑也算通过」；R2 若把 §1.2 的批处理退回逐表探测 → `PROBE_P50_RATIO_PCT` > 20、`PROBE_P50_WITHIN_TARGET` 变 0；若把 `TRUNCATE` 换成逐表 `DELETE`（不清行/不重置自增）→ `RESET_CLEARS_ROWS` 变 0；若删掉兜底分支 → `RESET_REBUILDS_AFTER_DROP` 变 0；若出现 base 集合之外的失败 → `NEW_FAILURES>0`、`FAILURE_TABLE_CONSISTENT` 变 0；若全包没跑成（0 用例 / 0s）→ `R2_SUITE_RAN` 变 0（防止「0s 也算不回归」）；若墙钟 after > before×1.15 → `HANDLERS_NO_REGRESSION` 变 0；R3 若包级并行收益被算成 ≥10% → `PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE` 变 1（与实测矛盾，判红）。

## Evidence Types

| 行 ID | evidence_type | runner | 说明 |
|-------|---------------|--------|------|
| R1 | batch | `scripts/gate-run.sh`（host 锁） | 全包计时证据：只为拿 `HANDLERS_RUNTIME_SEC` 与 top-10 用例；**不是**验收回归 |
| R2 | batch | `scripts/gate-run.sh`（host 锁） | 同上，fix commit 侧的同命令计时；失败验收为 **base↔fix 差分**（`NEW_FAILURES=0`），与 pre-ready P5 同口径 |
| R3 | static | `scripts/verify-3339.sh r3` | 只读既有 batch 日志 + 源码口径 + `gh` 查询，无重命令 |
| R4 | static | `grep` | 文档锚点计数 |

## Input Truth & Tool Preflight

- **Source of truth**：① 运行时事实 = 两轮已落库 batch gate 日志（`docs/evidence/batch/2026-11-26-B/full-gate.log`、`docs/evidence/batch/drift-backfill-1128/full-gate.log`）；② 重置语义 = `backend/handlers/testfixtures/db.go` 当前实现 + `docs/ops/test-db-lifecycle.md`；③ 并行度单一来源 = `scripts/gate.sh`；④ 库名解析 = `backend/handlers/main_test.go`、`backend/services/testdb_2949_test.go`、`backend/database/tenant_id_p4_batch1_2643_test.go`；⑤ follow-up = Issue #3340。
- **差异核对**：开工先 `git fetch origin --prune`，并 `git grep -n 'HasTable\|SELECT 1 FROM\|TRUNCATE TABLE' origin/develop -- backend/handlers/testfixtures/db.go`；若 `origin/develop` 已把逐表探测改为批处理（他人先做）→ 停手按 `plan_gap` 回 Architect，不重复实现。
- **损坏输入拒绝**：测量夹具在测试库不可用时必须**红**（`TUNELOOP_TEST_ALLOW_SKIP` 不得用于 R1/R2 的 runner，runner 需 `unset`）；`go test -json` 解析不到 `Action:"pass"` 事件即判红，不得以 `exit 0` 冒充；`PERF339_*` 行缺失某项即判红；R2 侧 `PROBE_SAMPLES_OK` 不为 1（任一侧无 20 轮样本）或 `R2_SUITE_RAN` 不为 1（0 用例 / 0s）一律判红，禁止用「比值 0%」冒充达标；失败差分只认 `Action:"fail"` 的用例名集合，禁止用「失败数相近」代替集合比对。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3339/plan.md --checklist` 与 `--lint-plan`；`-run` 选择器在 heavy 上先 `-list` 确认非空（`TestPerf3339FixturePhases`、`TestTestDBResetClearsRows_3339`、`TestTestDBResetRebuildsMissingTable_3339` 各命中 1 条）。
- **模板/库保护**：R1/R2 只允许写 `tuneloop_test*` 命名空间（`resolveTestDBName` 白名单已强制）；**不得**对 `tuneloop`（dev）库跑 `DROP`/`TRUNCATE`；`TUNELOOP_TEST_DB` 必须显式设为 `tuneloop_test_3339*` 形式。
- **核心文档一致性**：`AGENTS.md` 的 Core Documents 清单（`docs/spec/**`、`docs/cases/h5-weapp-differences.md`、`docs/topics/**`、`docs/ops/account-lifecycle.md` 等）与本单无交集；本单只改测试基础设施与 `docs/ops/test-db-lifecycle.md`（非 Core）→ **不触发** `[Core Update Required]`，也无需改 Issue 正文。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 优化目标锁定为 per-test reset 路径，**不由 profiling 结果自由选择** | Architect | Issue 目标 2 把 reset 成本列为候选 1，且该路径对 654 个调用点一次性生效；profiling 只用于量化占比与给出热点表 | 若 profiling 显示 reset 占比 < 5%：仍按 p50 比值验收，并在 R2 记录墙钟实收益；不得改验收口径 |
| D2 reset 语义必须完全等价（TRUNCATE 非空表 + RESTART IDENTITY + lock_timeout + 泄漏连接重试 + seed） | Architect | `docs/ops/test-db-lifecycle.md` 与 `db.go` 现状是权威；改语义会让 1381 个用例的隔离假设失效 | 若发现某用例依赖「逐表探测出错时的宽松行为」→ 该处保留旧路径并在 R2 记录，不得静默放开 |
| D3 全包计时的执行方式 = `scripts/gate-run.sh`（host 锁、`--no-cache`），属 `evidence_type: batch` 计时证据 | Architect | 行级命令禁止直接跑包套件（`E_SUBTASK_GATE`）；回归验收不在本单行级，由 P5 全量 gate 承担 | 若 gate-run 在目标机不可用 → 回退 `heavy-run.sh --scope host --` 并在产物 `RUNNER=` 记明，不得直跑无锁 |
| D4 按包隔离只做评估，**不实装**、不改 `scripts/gate.sh` 的 `-p 1` | Architect | Issue Out of Scope 明写「隔离改造完成后再单独改」；实测证据表明包级并行上限仅 ~2.7% | 若要实装 → 走 #3340（已建），本单不得扩张范围 |
| D5 噪声与阈值：探测 p50 比值阈值 ≤ 20%（主门）；handlers 墙钟 after ≤ before×1.15（辅门）；total p50 只记录 | Architect | 同提交两次独立运行墙钟差 2.5%（1186s vs 1157s），total p50 比值在同提交上可漂 51%–73%（`TRUNCATE ... CASCADE` 服务端耗时主导，不可压缩）；探测阶段（387ms→25ms）是往返主导、对负载不敏感 → 只有它能作稳定门 | 若某次探测比值落在 20%–30%：允许复查采样（确认 stage 是否走了 fail-closed 兜底或库不干净）后重测一次；**不得上调 20% 阈值**。墙钟若落在 1.10–1.15 之间：记录并在 Work Summary 说明（不额外加重跑），> 1.15 判红 |
| D6 语义权威：本单不涉及产品语义，`historical_baseline` / `target_semantics` 均不适用 | Architect | 纯测试基础设施改造 | 若审计要求标注 → 记 `historical_baseline`（以现行实现为准） |
| D7 选择器未识别标签 `perf` / `test-infra` | Architect | `WARN:CHECK_UNKNOWN_TAG` 必须显式记录，其要求由 AGENTS.md 既有硬规则承载（行为必须带测试、禁止静默吞错、证据必须持久化、P5 全量 gate） | 若后续 `index.tsv` 注册了这两个标签 → 下一轮计划按新模块补读，不追溯本单 |
| D8 失败验收 = **差分**（`BASELINE_FAIL_COUNT` 记录 + `NEW_FAILURES=0`），不再是绝对零失败 | Architect | 执行环境 IAM 不可达 → 14 个 IAM 依赖用例固定超时失败（复现命令见 §0），与本单无关；`pre-ready` P5 本身即差分口径（`pre-ready-check.sh:1064-1071`），R2 不得比 P5 更严 | 若 fix 侧出现 base 集合之外的失败 → 判红（不得归因为「环境」而未在 base 出现）；若 base 失败集为空（环境齐备）→ 合同同样成立（`NEW_FAILURES` 仍须 0） |
| D9 A/B 必须在**同一分支谱系**上测量：先跑 R1/R2，再 merge `origin/develop` | Architect | `origin/develop` 已领先分支 39 提交并新增 13 个 handlers 用例（1420→1433），会把测试集变化混进墙钟；R1 base = `fe6ab86b6`（仅加测量钩子）与 R2 fix 树仅差 §1.2 的 `db.go` 改动 | 若必须先在合并后的树上测 → 则该轮 R2 只保留探测比值与差分失败口径，`HANDLERS_NO_REGRESSION` 记为 `SKIP:CHECK_NOT_SELECTED` 等价的「记录值」，并在 Work Summary 说明理由与用例数差 |
| D10 本单不改 Issue 正文的验收文字 | Architect | Issue 三项验收（热点表 / 前后对比 / 库隔离评估）在 Rev 2 中全部保留映射：R1、R2（`HANDLERS_RUNTIME_SEC`↔`HANDLERS_RUNTIME_SEC_AFTER`）、R3（评估 + #3340） | 若审计认为需要把「差分失败口径」写进正文 → 由 Owner 决定，不阻塞本计划 |

## Dependencies

无

## Out of Scope

- **不改** `scripts/gate.sh` 的 `-p 1`、不改 `scripts/batch-gate.sh` 默认命令、不改 `HiJohns/opencode` 的 `scripts/gate-wave.sh` 单包预算（#3338 的 660s 红线不在本单收口）。
- **不实装**按包/按 worker 隔离测试库、不引入 `t.Parallel`、不改 `TestMain` 的库生命周期（→ #3340）。
- **不改任何用例的语义/期望值/断言**；不改 `allTables` 名单；不改模板库构建与迁移链重放。
- **不新增 go benchmark 文件**（避免给全量 gate 增负）；测量夹具默认 `t.Skip`，只在 runner 显式开启时执行。
- **不做** CI/编译缓存、`-count` 复用、测试数据瘦身、慢用例拆分。
- **不改**生产/预生产代码路径（`testfixtures` 只在测试构建中使用）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3339.sh r1` | `docs/evidence/3339/R1-profiling.txt` | `HANDLERS_RUNTIME_SEC=<n>`；`HANDLERS_TEST_CASES=<n>`；`TOP10_ROW_COUNT=10`；`PHASE_ROW_COUNT=5`；`RESET_P50_MS_BEFORE=<n>`；`RESET_P90_MS_BEFORE=<n>`；`RESET_CALLS=<n>`；`RESET_SHARE_PCT_BEFORE=<n>` | `TOP10_ROW_COUNT=10`、`PHASE_ROW_COUNT=5` 精确相等；其余为实测整数且 > 0 | `-json` 解析出 0 用例 / 阶段表缺行 → `HANDLERS_TEST_CASES=0` 或 `PHASE_ROW_COUNT<5`，判红；直接把 `go test` 输出贴进产物（无 top-10 聚合）→ 行数断言失败 | dev |
| R2 | `bash scripts/verify-3339.sh r2` | `docs/evidence/3339/R2-reset-opt.txt` | `PROBE_P50_MS_BEFORE=<n>`；`PROBE_P50_MS_AFTER=<n>`；`PROBE_P50_RATIO_PCT=<n>`；`PROBE_P50_WITHIN_TARGET=1`；`PROBE_SAMPLES_OK=1`；`RESET_TOTAL_MS_AFTER=<n>`；`HANDLERS_RUNTIME_SEC_AFTER=<n>`；`R2_SUITE_RAN=1`；`HANDLERS_NO_REGRESSION=1`；`BASELINE_FAIL_COUNT=<n>`；`NEW_FAILURES=0`；`FAILURE_TABLE_ROWS=<n>`；`FAILURE_TABLE_CONSISTENT=1`；`R2_PHASE_ROW_COUNT=6`；`RESET_CLEARS_ROWS=1`；`RESET_REBUILDS_AFTER_DROP=1` | `PROBE_P50_WITHIN_TARGET=1`（探测 p50 比值 ≤ 20）、`PROBE_SAMPLES_OK=1`（两侧各 20 轮且值 > 0）、`R2_SUITE_RAN=1`、`HANDLERS_NO_REGRESSION=1`（after ≤ before×1.15）、`NEW_FAILURES=0`、`FAILURE_TABLE_CONSISTENT=1`、`R2_PHASE_ROW_COUNT=6`、两个守卫均 1；`BASELINE_FAIL_COUNT` 只记录环境既有失败数（**不设 0 门**，见 Decision Lock D8） | 退回逐表探测 → 比值 > 20 → `PROBE_P50_WITHIN_TARGET` 变 0；采样缺失/轮数不足 → `PROBE_SAMPLES_OK` 变 0；把 TRUNCATE 换成 DELETE → `RESET_CLEARS_ROWS` 变 0；删兜底 → `RESET_REBUILDS_AFTER_DROP` 变 0；出现 base 集合之外的失败 → `NEW_FAILURES` > 0 且 `FAILURE_TABLE_CONSISTENT` 变 0；全包没跑成（0s / 0 用例）→ `R2_SUITE_RAN` 变 0；墙钟 > before×1.15 → `HANDLERS_NO_REGRESSION` 变 0 | dev |
| R3 | `bash scripts/verify-3339.sh r3` | `docs/evidence/3339/R3-isolation-eval.txt` | `PKG_HANDLERS_SEC=<n>`；`PKG_NON_HANDLERS_SEC=<n>`；`PKG_SERIAL_SUITE_SEC=<n>`；`PKG_HANDLERS_SHARE_PCT=<n>`；`PKG_PARALLEL_GAIN_PCT=<n>`；`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`；`WITHIN_PKG_CEILING_SEC=<n>`；`ENV_OVERRIDE_READER_FILES=2`；`DEFAULT_DB_NAME_SHARED=1`；`FOLLOWUP_ISSUE_EXISTS=1` | `PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`ENV_OVERRIDE_READER_FILES=2`、`DEFAULT_DB_NAME_SHARED=1`、`FOLLOWUP_ISSUE_EXISTS=1` | 把包级收益算成 ≥10% → 该 token 变 1（与日志矛盾）；漏掉 services 的 env 读取方 → `ENV_OVERRIDE_READER_FILES<2`；#3340 被关闭/删除 → `FOLLOWUP_ISSUE_EXISTS` 变 0 | dev |
| R4 | `bash scripts/verify-3339.sh r4` | `docs/evidence/3339/R4-doc.txt` | `DOC_SECTION_HITS=1`；`DOC_ANCHOR_INFORMATION_SCHEMA=1`；`DOC_ANCHOR_RTT_LE_8=1`；`DOC_ANCHOR_FOLLOWUP=1` | 四个 token 均 = 1 | 小节缺失 → `DOC_SECTION_HITS` 变 0；只写「优化了」不写往返口径 → 锚点 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3339/R1-profiling.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3339`，`FIX_REF=fe6ab86b6`；sha = 测量夹具提交，R2 的祖先） |
| `docs/evidence/3339/R2-reset-opt.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false`（sha = fix commit 或其后代） |
| `docs/evidence/3339/R3-isolation-eval.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false` |
| `docs/evidence/3339/R4-doc.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false` |

- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$（即 `build=1.0.<short>`，`commit` = fix commit，`dirty=false`，`rows` 与上表 R1–R4 一一对应）

## Files（变更文件清单）

- `backend/handlers/testfixtures/db.go`（R2 优化：建表探测 + 空表探测批量化，兜底与语义不变）
- `backend/handlers/testperf_3339_test.go`（R1 测量夹具 + R2 两条回归守卫，新增）
- `scripts/verify-3339.sh`（证据 runner，新增）
- `docs/ops/test-db-lifecycle.md`（R4 文档口径）
- `docs/evidence/3339/plan.md`（本计划快照）
- `docs/evidence/3339/R1-profiling.txt`
- `docs/evidence/3339/R2-reset-opt.txt`
- `docs/evidence/3339/R3-isolation-eval.txt`
- `docs/evidence/3339/R4-doc.txt`
- `docs/evidence/3339/evidence.json`
- `docs/evidence/3339/pre-ready-3339.json`

## 2. 执行顺序（/work，Rev 2 恢复点）

> **恢复点**：`origin/issue-3339` 已有 2 个提交（`fe6ab86b6` 测量夹具 + runner；`9f733d28f` §1.2 实现 + 文档 + runner 加固），**不要重复实现**。Rev 1 的 worktree 已被清理、`tmp/3339/` 原始日志随之丢失 → R1/R2 必须重跑（各约 20 min），不能只重渲染。

1. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3339 --fresh` → 用本 Rev 2 计划覆盖 `docs/evidence/3339/plan.md`（出现 `REFRESH:` 提示时照做）；worktree 基于 **`origin/issue-3339`**（不要从 `origin/develop` 切新分支，会丢掉两个提交）。
2. `bash scripts/contract-tokens.sh --plan docs/evidence/3339/plan.md --lint-plan` 与 `--checklist`：确认 R2 token 集合与本计划一致（实现前先对账）。
3. 只改 runner 的 `emit_r2`（§1.4 的 Rev 2 口径）；`db.go`、`testperf_3339_test.go`、`docs/ops/test-db-lifecycle.md`、R1/R3/R4 的渲染逻辑一律不动。commit（该提交即 R2 的 provenance）。
4. **R1（base）必须跑在 fix 之前**：同一 worktree 内 `git checkout fe6ab86b6`（detached，仅含测量钩子、未含 §1.2 优化）→ `bash scripts/verify-3339.sh r1`（全包 `-json` + 20 轮采样，约 20 min）；此时 `RESULT: FAIL` 属预期（兄弟产物未齐）。运行后 `tmp/3339/{handlers-base.jsonl,perf-base.log,base.commit}` 被缓存。
5. `git checkout issue-3339` 回分支 → `bash scripts/verify-3339.sh r1` 再渲染一次（命中缓存，秒级；产物 `commit=fe6ab86b6`、`dirty=false`）。
6. `bash scripts/verify-3339.sh r2`（fix 侧全包 + 测量夹具 + 两条守卫，约 20 min）→ 首遍仍可能 `RESULT: FAIL`（R3/R4 未生成）。
7. `bash scripts/verify-3339.sh r3`、`r4` → 再整体 `r1 r2 r3 r4` 重渲染一次（全部命中缓存）→ 四条产物 `RESULT: PASS`，且 `bash scripts/contract-tokens.sh --plan docs/evidence/3339/plan.md --verify` 整体 PASS。
8. 写 `docs/evidence/3339/evidence.json`（4 行 `pass=true`、`dirty=false`、`commit`=R2 的 fix commit、`checks_applied` 含 `light-heavy` / `verification-matrix` / `plan-completeness`）并 commit 证据。
9. **merge `origin/develop`**（领先 39 提交，handlers 用例 1423 → 1433）：`git fetch origin --prune && git merge origin/develop`；本单只动 `testfixtures/db.go`/新测试/runner，冲突面极小。合并后确认 `git merge-base --is-ancestor <R1 sha> HEAD` 与 `<R2 sha> HEAD` 均成立（证据 provenance 仍有效）。
10. `~/.config/opencode/scripts/pre-ready-check.sh 3339 --full-gate-cmd 'bash scripts/gate.sh' --report docs/evidence/3339/pre-ready-3339.json`（独立 Issue，P5 baseline + HEAD 两轮全量，约 30 min；失败验收本就是差分口径）→ `exit 0` 才 `status:ready`。
11. Work Summary 必须报告：R1 top-10 与五阶段表；R2 的 `PROBE_P50_MS_BEFORE`/`PROBE_P50_MS_AFTER`/`PROBE_P50_RATIO_PCT`/`RESET_TOTAL_MS_AFTER`；`HANDLERS_RUNTIME_SEC` ↔ `HANDLERS_RUNTIME_SEC_AFTER`；`BASELINE_FAIL_COUNT` 与失败归类（IAM 不可达 vs 其它）；是否仍超 #3338 的 660s 预算（若仍超：明确写「#3338 的预算问题未由本单解决，需要 #3340 或调预算」）；以及 Rev 1 → Rev 2 口径变化对结论的影响（探测阶段 −94%，墙钟 −28%）。

> **heavy 成本**：R1 约 20 min + R2 约 20 min + P5 两轮约 30 min ≈ **70 min host 锁**。这是 profiling 与前后对比的固有成本；锁按单条重命令粒度获取，不做整批持锁。

### Workload

- Size: M
- Basis: Rev 1 的代码已落地（2 提交）；Rev 2 增量 = `scripts/verify-3339.sh` 的 `emit_r2` 口径改造 + 重跑 R1/R2 + 证据重渲染 + merge `origin/develop` + 一次 P5；无 migration、无 API/DB 契约变更、无跨仓依赖
- Confidence: medium（探测比值 ≤ 20% 有 6%–11% 实测区间支撑；墙钟 1.15 档在 −28% 实测改善下仍有 ≥43% 余量）

*Model: DeepSeek V4.1 Flash 1017*


