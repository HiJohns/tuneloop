## Accepted Plan (Rev 1)

Issue: #3339 — [Perf] handlers 包运行时 755s→（估 ≥1215s）且用例 1420：profiling + 按包隔离测试库以恢复包级并行
Checks-Index: v1

Tags: code:go, perf, test-infra

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,perf,test-infra" --files "backend/handlers/testfixtures/db.go,backend/handlers/testperf_3339_test.go,scripts/verify-3339.sh,docs/ops/test-db-lifecycle.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器输出 `WARN:CHECK_UNKNOWN_TAG perf` 与 `WARN:CHECK_UNKNOWN_TAG test-infra`（两个标签未在 `index.tsv` 注册）→ 记入 Decision Lock D7，其要求由 AGENTS.md 既有硬规则承载（后端行为必须带测试、禁止静默吞错、pre-ready gate、证据必须持久化）。
> `WARN:CHECK_CAP dropped=...`（cap=5）：被丢弃的 `reachability` / `silent-error-check` / `test-and-audit-card` / `contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence` / `core-doc-check` / `core-update-audit` / `design-doc-coverage` / `db-migration-check` / `migration-audit` / `multi-node-collaboration` 记为 `SKIP:CHECK_NOT_SELECTED`。
> `enum-validation` / `import-removal` 经内容判定**不适用**（本单不新增枚举/状态字符串，也不移动或合并文件、不删除 import）→ `SKIP:NOT_APPLICABLE`。
> **light 边界**：本轮只读 `gh` / `git show|log|diff|ls-tree` / `grep` / `sed` / `jq` / `ls`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。R1/R2 的运行时证据由 `/work` 在 heavy 节点生成。

## 0. 事实口径（只读核对，`origin/develop` @ `32f796d99`）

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

## 1. 变更设计

### 1.1 目标（与 Issue 三个目标一一对应）

| Issue 目标 | 本单交付 | 证据行 |
|---|---|---|
| 1. 先做 profiling：top 热点（按用例聚合）+ 夹具阶段耗时 | 在 base（含测量夹具的提交）上跑一次 `go test ./... -json` 得 top-10 用例；再用测量夹具按阶段（schema 探测 / 空表探测 / TRUNCATE / seed / 合计）取 p50/p90 | R1 |
| 2. 在热点中落实**至少一项确定性优化**，并有前后对比 | 把 per-test reset 的**逐表往返合并为常数次往返**（语义完全等价），并用同一节点、同一命令给出 `HANDLERS_RUNTIME_SEC` 与 reset p50 的前后值 | R2 |
| 3. 评估「按包隔离测试库」以恢复包级并行 | 用已落库的两轮 batch gate 日志量化包级并行上限，给出「包级并行 ≈ 2.7%，数量级收益只能来自包内 worker 隔离」的结论 + 已另立 follow-up #3340 | R3 |

### 1.2 优化设计（`backend/handlers/testfixtures/db.go`，语义等价）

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
  - `r2`：同样的 `go test ./... -json` 在 fix commit 再跑一次（`tmp/3339/handlers-fix.json`），加跑 `-run 'TestTestDBReset'` 的两个守卫用例；渲染 `R2-reset-opt.txt`（含与 R1 的比值、失败集合差分）。
  - `r3`：只读 + 计算。从 `docs/evidence/batch/2026-11-26-B/full-gate.log` 与 `docs/evidence/batch/drift-backfill-1128/full-gate.log` 提取每包时长；`grep` 出 `TUNELOOP_TEST_DB` 的读取方；`gh issue view 3340` 断言 follow-up 存在；渲染 `R3-isolation-eval.txt`。
- 缓存的意义：`verify_lib_finish` 要对**整张合同**对账，首遍兄弟产物未齐时必然红；重跑 `r1`/`r2` 若命中 `tmp/3339/` 的原始日志则**不再重跑 15 min 的测试**，只重渲染 + 对账。因此执行顺序是：`r1 → r2 → r3 → 再跑一遍 r1 r2 r3`，三条产物最终均为 `RESULT: PASS`。
- 重命令统一走 `$HOME/.config/opencode/scripts/gate-run.sh`（host 锁）；该脚本缺失时回退 `heavy-run.sh --scope host --`，再缺失才直跑（并在产物里记录 `RUNNER=`）。

### 1.5 文档（`docs/ops/test-db-lifecycle.md`）

在「初始化顺序」之后新增一节 **「per-test 重置（#3339）」**：写明 `SetupTestDB` 的判定入口（一次 `information_schema` 查询 + fail-closed 兜底）、`ResetTestDB` 的单语句空表探测 + 保守回退、往返次数由 ~274 降到 ≤ 8、以及「库/模式仍是包级单例，包内并行属 #3340」。该文件不在 AGENTS.md 的 Core Documents 清单内，故不触发 `[Core Update Required]`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 热点 profiling：top-10 用例 + 夹具五阶段耗时 + reset 占比（base，含测量夹具未含优化） | `backend/handlers/testperf_3339_test.go` | `bash scripts/verify-3339.sh r1` | 干净树、`TUNELOOP_PERF_3339=1`、真实 PG 测试库（模板克隆） | backend（Go test，heavy） | `HANDLERS_RUNTIME_SEC=<n>`、`HANDLERS_TEST_CASES=<n>`、`TOP10_ROW_COUNT=10`、`PHASE_ROW_COUNT=5`、`RESET_P50_MS_BEFORE=<n>`、`RESET_P90_MS_BEFORE=<n>`、`RESET_CALLS=<n>`、`RESET_SHARE_PCT_BEFORE=<n>`；产物含 top-10 表与五阶段表 | `docs/evidence/3339/R1-profiling.txt` |
| R2 确定性优化：per-test reset 往返 ~274 → ≤ 8，语义等价；墙钟不回归、失败集合不扩大 | `backend/handlers/testfixtures/db.go` | `bash scripts/verify-3339.sh r2` | fix commit、同节点、同命令、`TUNELOOP_PERF_3339=1` | backend（Go test，heavy） | `RESET_P50_MS_AFTER=<n>`、`RESET_P50_RATIO_PCT=<n>`、`RESET_P50_WITHIN_TARGET=1`、`HANDLERS_RUNTIME_SEC_AFTER=<n>`、`HANDLERS_NO_REGRESSION=1`、`SUITE_FAIL_COUNT=0`、`NEW_FAILURES=0`、`RESET_CLEARS_ROWS=1`、`RESET_REBUILDS_AFTER_DROP=1` | `docs/evidence/3339/R2-reset-opt.txt` |
| R3 按包隔离评估：量化包级并行上限，给出「数量级收益在包内 worker 隔离」的结论并落地 follow-up | `docs/evidence/3339/R3-isolation-eval.txt`、#3340 | `bash scripts/verify-3339.sh r3` | 只读既有 batch 证据 + 静态口径 + `gh` 查询 | backend/仓库文档 | `PKG_HANDLERS_SEC=<n>`、`PKG_NON_HANDLERS_SEC=<n>`、`PKG_SERIAL_SUITE_SEC=<n>`、`PKG_HANDLERS_SHARE_PCT=<n>`、`PKG_PARALLEL_GAIN_PCT=<n>`、`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`WITHIN_PKG_CEILING_SEC=<n>`、`ENV_OVERRIDE_READER_FILES=2`、`DEFAULT_DB_NAME_SHARED=1`、`FOLLOWUP_ISSUE_EXISTS=1` | `docs/evidence/3339/R3-isolation-eval.txt` |
| R4 文档口径：per-test 重置的判定入口/往返次数/不改变隔离边界写进运维文档 | `docs/ops/test-db-lifecycle.md` | `grep -n 'per-test 重置（#3339）' docs/ops/test-db-lifecycle.md` | 文档落地后 | 仓库文档 | 命中 1 处小节标题，且同节含 `information_schema`、`≤ 8`、`#3340` 三个锚点 | `docs/evidence/3339/R4-doc.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 PG 测试库（`tuneloop_test_*`，由模板克隆）；`TUNELOOP_PERF_3339=1`；base 提交的 `backend/handlers` 全包 | `go test ./... -json -p 1`（经 `scripts/gate-run.sh`）+ `go test ./handlers -run '^TestPerf3339FixturePhases$'` | `docs/evidence/3339/R1-profiling.txt`（文本：provenance + 表格 + token + `RESULT:`） |
| R2 | 同 R1 的库，但提交为 fix commit；reset 前后各 20 轮采样 | 同上 + `go test ./handlers -run 'TestTestDBReset'` | `docs/evidence/3339/R2-reset-opt.txt` |
| R3 | 仓库内两轮 batch gate 日志真身（`2026-11-26-B`、`drift-backfill-1128`）+ `backend/handlers/main_test.go`、`backend/services/testdb_2949_test.go` 源码 + Issue #3340 | `bash scripts/verify-3339.sh r3`（`grep`/`awk` + `gh issue view 3340`） | `docs/evidence/3339/R3-isolation-eval.txt` |
| R4 | `docs/ops/test-db-lifecycle.md` 真身 | `grep -n`（静态锚点计数） | `docs/evidence/3339/R4-doc.txt` |

### Assertions

- **headers**：四条产物首行严格匹配 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- **row count**：R1 的 top-10 表恰 10 行、阶段表恰 5 行；R2 的前后对比表恰 5 行阶段 + 1 行合计；R4 锚点恰 1 个小节标题。
- **ID set**：R1 `{HANDLERS_RUNTIME_SEC, HANDLERS_TEST_CASES, TOP10_ROW_COUNT, PHASE_ROW_COUNT, RESET_P50_MS_BEFORE, RESET_P90_MS_BEFORE, RESET_CALLS, RESET_SHARE_PCT_BEFORE}`；R2 `{RESET_P50_MS_AFTER, RESET_P50_RATIO_PCT, RESET_P50_WITHIN_TARGET, HANDLERS_RUNTIME_SEC_AFTER, HANDLERS_NO_REGRESSION, SUITE_FAIL_COUNT, NEW_FAILURES, RESET_CLEARS_ROWS, RESET_REBUILDS_AFTER_DROP}`；R3 `{PKG_HANDLERS_SEC, PKG_NON_HANDLERS_SEC, PKG_SERIAL_SUITE_SEC, PKG_HANDLERS_SHARE_PCT, PKG_PARALLEL_GAIN_PCT, PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE, WITHIN_PKG_CEILING_SEC, ENV_OVERRIDE_READER_FILES, DEFAULT_DB_NAME_SHARED, FOLLOWUP_ISSUE_EXISTS}`；不得出现计划外 token。
- **derived values**：`RESET_P50_RATIO_PCT` = `round(RESET_P50_MS_AFTER * 100 / RESET_P50_MS_BEFORE)`；`RESET_SHARE_PCT_BEFORE` = `round(RESET_P50_MS_BEFORE * RESET_CALLS / (HANDLERS_RUNTIME_SEC * 1000) * 100)`；`PKG_PARALLEL_GAIN_PCT` = `round(PKG_NON_HANDLERS_SEC * 100 / PKG_SERIAL_SUITE_SEC)`；`WITHIN_PKG_CEILING_SEC` = `ceil(PKG_HANDLERS_SEC / nproc)`。
- **language**：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- **provenance**：R1 由「测量夹具提交」（base，fix 的祖先）生成；R2/R3/R4 由 fix commit 之后的干净树生成。
- **negative**：R1 若 `-json` 解析出 0 个用例或 0 时长 → `HANDLERS_TEST_CASES=0`（判红），证明不是「空跑也算通过」；R2 若 reset p50 比值 > 60 → `RESET_P50_WITHIN_TARGET` 变 0（判红）；若把 `TRUNCATE` 换成逐表 `DELETE`（不清行/不重置自增）→ `RESET_CLEARS_ROWS` 变 0；若删掉兜底分支 → `RESET_REBUILDS_AFTER_DROP` 变 0；R2 若出现 R1 没有的失败 → `NEW_FAILURES>0`；R3 若包级并行收益被算成 ≥10% → `PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE` 变 1（与实测矛盾，判红）。

## Evidence Types

| 行 ID | evidence_type | runner | 说明 |
|-------|---------------|--------|------|
| R1 | batch | `scripts/gate-run.sh`（host 锁） | 全包计时证据：只为拿 `HANDLERS_RUNTIME_SEC` 与 top-10 用例；**不是**验收回归 |
| R2 | batch | `scripts/gate-run.sh`（host 锁） | 同上，fix commit 侧的同命令计时；回归验收仍由 P5 baseline 差分承担 |
| R3 | static | `scripts/verify-3339.sh r3` | 只读既有 batch 日志 + 源码口径 + `gh` 查询，无重命令 |
| R4 | static | `grep` | 文档锚点计数 |

## Input Truth & Tool Preflight

- **Source of truth**：① 运行时事实 = 两轮已落库 batch gate 日志（`docs/evidence/batch/2026-11-26-B/full-gate.log`、`docs/evidence/batch/drift-backfill-1128/full-gate.log`）；② 重置语义 = `backend/handlers/testfixtures/db.go` 当前实现 + `docs/ops/test-db-lifecycle.md`；③ 并行度单一来源 = `scripts/gate.sh`；④ 库名解析 = `backend/handlers/main_test.go`、`backend/services/testdb_2949_test.go`、`backend/database/tenant_id_p4_batch1_2643_test.go`；⑤ follow-up = Issue #3340。
- **差异核对**：开工先 `git fetch origin --prune`，并 `git grep -n 'HasTable\|SELECT 1 FROM\|TRUNCATE TABLE' origin/develop -- backend/handlers/testfixtures/db.go`；若 `origin/develop` 已把逐表探测改为批处理（他人先做）→ 停手按 `plan_gap` 回 Architect，不重复实现。
- **损坏输入拒绝**：测量夹具在测试库不可用时必须**红**（`TUNELOOP_TEST_ALLOW_SKIP` 不得用于 R1/R2 的 runner，runner 需 `unset`）；`go test -json` 解析不到 `Action:"pass"` 事件即判红，不得以 `exit 0` 冒充；`PERF339_*` 行缺失某项即判红。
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
| D5 噪声与阈值：handlers 墙钟 ±3%，reset p50 比值阈值 ≤ 60% | Architect | 两轮独立 batch 样本差 4%（800.107s vs 769.326s）；p50 比值对固定开销敏感、对墙钟噪声不敏感 | 若比值落在 60–70% → 允许追加「单条 DO 块」合并 TRUNCATE 的第二次实现，但仍须 ≤ 60%；不得上调阈值 |
| D6 语义权威：本单不涉及产品语义，`historical_baseline` / `target_semantics` 均不适用 | Architect | 纯测试基础设施改造 | 若审计要求标注 → 记 `historical_baseline`（以现行实现为准） |
| D7 选择器未识别标签 `perf` / `test-infra` | Architect | `WARN:CHECK_UNKNOWN_TAG` 必须显式记录，其要求由 AGENTS.md 既有硬规则承载（行为必须带测试、禁止静默吞错、证据必须持久化、P5 全量 gate） | 若后续 `index.tsv` 注册了这两个标签 → 下一轮计划按新模块补读，不追溯本单 |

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
| R2 | `bash scripts/verify-3339.sh r2` | `docs/evidence/3339/R2-reset-opt.txt` | `RESET_P50_MS_AFTER=<n>`；`RESET_P50_RATIO_PCT=<n>`；`RESET_P50_WITHIN_TARGET=1`；`HANDLERS_RUNTIME_SEC_AFTER=<n>`；`HANDLERS_NO_REGRESSION=1`；`SUITE_FAIL_COUNT=0`；`NEW_FAILURES=0`；`RESET_CLEARS_ROWS=1`；`RESET_REBUILDS_AFTER_DROP=1` | `RESET_P50_WITHIN_TARGET=1`（比值 ≤ 60）、`HANDLERS_NO_REGRESSION=1`（after ≤ before×1.03）、`SUITE_FAIL_COUNT=0`、`NEW_FAILURES=0`、两条守卫均 1 | 比值 > 60（批处理未生效/走了兜底）→ 0；把 TRUNCATE 换成 DELETE → `RESET_CLEARS_ROWS` 变 0；删兜底 → `RESET_REBUILDS_AFTER_DROP` 变 0；出现新失败 → `NEW_FAILURES>0`；墙钟重跑后慢 > 3% → `HANDLERS_NO_REGRESSION` 变 0 | dev |
| R3 | `bash scripts/verify-3339.sh r3` | `docs/evidence/3339/R3-isolation-eval.txt` | `PKG_HANDLERS_SEC=<n>`；`PKG_NON_HANDLERS_SEC=<n>`；`PKG_SERIAL_SUITE_SEC=<n>`；`PKG_HANDLERS_SHARE_PCT=<n>`；`PKG_PARALLEL_GAIN_PCT=<n>`；`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`；`WITHIN_PKG_CEILING_SEC=<n>`；`ENV_OVERRIDE_READER_FILES=2`；`DEFAULT_DB_NAME_SHARED=1`；`FOLLOWUP_ISSUE_EXISTS=1` | `PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`ENV_OVERRIDE_READER_FILES=2`、`DEFAULT_DB_NAME_SHARED=1`、`FOLLOWUP_ISSUE_EXISTS=1` | 把包级收益算成 ≥10% → 该 token 变 1（与日志矛盾）；漏掉 services 的 env 读取方 → `ENV_OVERRIDE_READER_FILES<2`；#3340 被关闭/删除 → `FOLLOWUP_ISSUE_EXISTS` 变 0 | dev |
| R4 | `bash scripts/verify-3339.sh r4` | `docs/evidence/3339/R4-doc.txt` | `DOC_SECTION_HITS=1`；`DOC_ANCHOR_INFORMATION_SCHEMA=1`；`DOC_ANCHOR_RTT_LE_8=1`；`DOC_ANCHOR_FOLLOWUP=1` | 四个 token 均 = 1 | 小节缺失 → `DOC_SECTION_HITS` 变 0；只写「优化了」不写往返口径 → 锚点 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3339/R1-profiling.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3339`；sha = 测量夹具提交） |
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

## 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3339 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`；worktree 基于 `origin/develop`（本仓集成分支）。
1. **先只提交测量夹具**：新增 `backend/handlers/testperf_3339_test.go`（含两个守卫用例 + 默认 skip 的测量用例），`cd backend && go test ./handlers -run 'TestTestDBReset|TestPerf3339FixturePhases' -count=1 -v` 确认守卫在**未优化**状态下也是绿的（证明守卫只钉语义、不钉实现）。commit（该提交即 R1 的 provenance 基准）。
2. **R1**：`bash scripts/verify-3339.sh r1`（首次会跑 ~15 min 全包 `-json`；产物首遍 `RESULT: FAIL` 属预期，因兄弟产物未齐）。
3. **实现 §1.2 的 A+B**（只改 `db.go`），自己先 `go test ./handlers -run 'TestTestDBReset' -count=1` + 一次定向 smoke（如 `-run 'TestConfirm3176SubjectFallback|TestCreateOrder'`）确认无回归；commit。
4. **R2**：`bash scripts/verify-3339.sh r2`（再跑一次 ~15 min 全包 + 守卫）。
5. **R3/R4**：`bash scripts/verify-3339.sh r3`、`r4`。
6. 重跑一遍 `r1 r2 r3 r4`（命中 `tmp/3339/` 原始日志 → 只重渲染 + 对账），四条产物均须 `RESULT: PASS`，此时 `contract-tokens.sh --verify` 应整体 PASS。
7. 写 `docs/evidence/3339/evidence.json`（4 行 `pass=true`、`dirty=false`、`commit`=fix commit、`checks_applied` 含 `light-heavy` / `verification-matrix` / `plan-completeness`）。
8. commit（证据）→ `~/.config/opencode/scripts/pre-ready-check.sh 3339 --full-gate-cmd 'bash scripts/gate.sh' --report docs/evidence/3339/pre-ready-3339.json`（独立 Issue，P5 baseline + HEAD 两轮全量，约 30 min）→ `exit 0` 才 `status:ready`。
9. Work Summary 必须报告：R1 的 top-10 与五阶段表、R2 的前后 `HANDLERS_RUNTIME_SEC`、p50 比值、是否仍超 660s（若仍超，明确记录「#3338 的预算问题未由本单解决，需要 #3340 或调预算」）。

> **heavy 成本**：R1 约 15 min + R2 约 15 min + P5 两轮约 30 min ≈ **60 min host 锁**。这是本单的固有成本（profiling 与前后对比都需要真实全包运行）；锁按单条重命令粒度获取，不做整批持锁。

### Workload

- Size: M
- Basis: 4 个实现/文档文件（`testfixtures/db.go`、`testperf_3339_test.go`、`verify-3339.sh`、`docs/ops/test-db-lifecycle.md`）+ 3 条运行时证据行 + 1 条文档行；无 migration、无 API/DB 契约变更、无跨仓依赖；heavy 约 60 min（R1/R2/P5）
- Confidence: medium（p50 比值阈值依赖「往返主导」的推断；若 profiling 显示 TRUNCATE 服务端时间主导，按 D5 追加单条 DO 块实现，不改阈值）

*Model: DeepSeek V4.1 Flash 1017*

