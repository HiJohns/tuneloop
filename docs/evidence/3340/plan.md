## Accepted Plan (Rev 2)

Issue: #3340 — [Follow-up of #3339] 按 worker 隔离测试库以启用 handlers 包内并行
Checks-Index: v1

Tags: code:go, test-infra, perf

> **Rev 2 变更摘要（响应评论 #2 Investigation Packet，`root_cause: plan_gap`）**
>
> 1. 采纳 Packet 选项 1：`HANDLERS_TEST_TOTAL` / `HANDLERS_TESTS_RUN` 由**字面常量**改为 derived `<n>`（只报告不逐字校验），并新增两条常量断言 `TESTS_RUN_EQ_TOTAL=1`（实跑 == 静态扫描）与 `HANDLERS_TEST_TOTAL_MIN=1420`（下界，防用例被删）。§0 事实口径、Verification Matrix R2、Evidence Contract R2、`### Assertions` 的 ID set 与 negative 段同步改写。
> 2. 刷新 Packet 指出的漂移事实：用例数在 `origin/develop@592883227` 已是 **1434**（排除 `TestMain`；计划基线 `586ce4095` 为 1419、计划事实表的 1420 是**含** `TestMain` 的口径）；`scripts/gate.sh` 引用行号 `:41/:92/:93`；`SetupTestDB(` 调用点 **681**；测试文件 **426**。
> 3. 补两处**证据形态**约束（不新增 token 语义，只把既有 gate 契约写清）：分片进程用 `-v` 纯文本（**不用 `-json`**），否则 `scripts/batch-gate.sh` 的 `^FAIL <pkg>` / `^--- FAIL:` / `^panic:` 与 `scripts/gate.sh` 的 `ok|FAIL <pkg> <sec>s` 预算解析会静默失效；`HANDLERS_TESTS_RUN` 只数**顶级** `=== RUN`（子测试 `TestX/sub` 不计）。
> 4. 内存 clamp 由「低于阈值就退 1」细化为 `shards = min(requested, nproc, MemAvailable / GATE_SHARD_MIN_MEM_MB)`（默认 1200MB/worker），使 2 分片在实测机器上可判定（Packet 记录 heavy `MemAvailable`=3179MB → 2；分析节点 1651MB → 1）。
> 5. 文档面补两处：`docs/en/ops/test-db-lifecycle.md`（该文档已有英文版，必须同步）与 `docs/ops/gate-wave-budget.md`（波次预算权威文档，其 `slowest_pkg_samples_now: 1420` 与 `git grep -c '^func Test'` 口径正是本 Packet 揭示的漂移源）。新增 R4 token：`DOC_EN_PARITY` / `DOC_BUDGET_DECOUPLE` / `DOC_BUDGET_SNAPSHOT_MATCH`。
> 6. D1（并发单位 = 测试进程，不引入 `t.Parallel`）与 D3（`GATE_GO_PARALLEL` 保持 1）不变；Packet 只涉及 R2 的用例数断言，未要求改动隔离模型。

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,test-infra,perf" --files "backend/handlers/main_test.go,backend/handlers/testfixtures/template.go,scripts/gate.sh,docs/ops/test-db-lifecycle.md,docs/en/ops/test-db-lifecycle.md,docs/ops/gate-wave-budget.md,scripts/verify-3340.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器输出 `WARN:CHECK_UNKNOWN_TAG test-infra` 与 `WARN:CHECK_UNKNOWN_TAG perf`（两标签未在 `index.tsv` 注册）→ 记入 Decision Lock D7，其要求由 AGENTS.md 既有硬规则承载（后端行为必须带测试、禁止静默吞错、pre-ready gate、证据必须持久化）。
> `WARN:CHECK_CAP dropped=...`（cap=5）：被丢弃的 `reachability` / `silent-error-check` / `test-and-audit-card` / `contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence` / `core-doc-check` / `core-update-audit` / `design-doc-coverage` / `db-migration-check` / `migration-audit` / `multi-node-collaboration` 记为 `SKIP:CHECK_NOT_SELECTED`。
> `enum-validation` / `import-removal` 经内容判定**不适用**（本单不新增枚举/状态字符串，不移动/合并文件，不删除 import）→ `SKIP:NOT_APPLICABLE`。
> **light 边界**：本轮只读 `gh` / `git show|grep|log|ls-tree` / `grep` / `awk` / `ls`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。R1–R3 的运行时证据由 `/work` 在 heavy 节点生成。

## 0. 事实口径（只读核对，`origin/develop` @ `592883227`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| handlers 单包运行时 ≈ **800s**，占整轮 gate 的绝对主体 | `docs/evidence/batch/2026-11-26-B/full-gate.log`（commit `9ab8b0234`，命令 `go test ./... -count=1 -timeout 20m -p 2`）：`ok tuneloop-backend/handlers 800.107s`、`services 17.048s`、`database 3.858s`、其余合计 < 1s；同轮 `DURATION_SEC=973` | 包级并行收益上限 ≈ 22s（2.7%）；数量级收益只能来自 handlers 包内并发 → 本单主战场 |
| 用例规模（**会随合并漂移，不得写进期望值列**） | `git grep -h '^func Test' origin/develop -- 'backend/handlers/*_test.go' | grep -v '^func TestMain(' | wc -l` → **1434**（`592883227`）；计划基线 `586ce4095` → **1419**；严格签名正则 `^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)` 同样 **1434** | `TestMain` 不产生 `=== RUN`，**必须排除**；计划 Rev 1 写的 1420 是「含 `TestMain`」的旧口径，且此后 #3291(+8)/#3275(+5) 合并已顶掉该数字 → 分片选择与 `HANDLERS_TEST_TOTAL` 一律**动态计算** |
| `-run` 分片可用性 | handlers 测试文件 0 个 `//go:build` 标签；`git ls-tree -r origin/develop --name-only | grep -c '^backend/handlers/.*_test\.go$'` → **426**；`git grep -h 't\.Parallel' … | wc -l` → **0** | 无构建标签/无 `t.Parallel` → 静态扫描集合 == 实际可运行集合；顶级用例名是合法 Go 标识符（无正则元字符） |
| per-test 重置调用点 | `git grep -c 'SetupTestDB(' origin/develop -- 'backend/handlers/*_test.go'` 求和 → **681** | 每个调用点一次「建表探测 + 清表 + seed」，对同一 run 库的 `public` schema 是全局效果 |
| handlers 对全局 DB 单例的依赖 | `git grep -h 'database.GetDB()' origin/develop -- 'backend/handlers/*.go' | wc -l` → **837**；`database.SetDB` 定义见 `backend/database/db.go`（`SetDB`/`GetDB` 直读 `var dbInstance *gorm.DB`） | 这是包内 `t.Parallel` 的结构性障碍（见 §1.4） |
| run 库是**包级单例** | `backend/handlers/main_test.go:30`（`resolveTestDBName`）、`:135`（`TestMain`）、`:191`（`EnsureTemplate`）、`:197`（`CloneTemplate`）、`:242`（`TestDatabaseIsolation`）；白名单 `:27`（`^tuneloop_test(_[a-z0-9_]+)?$`） | 一个测试进程 = 一个 run 库；进程内并发共享同一库 |
| 模板构建与克隆的锁边界 | `backend/handlers/testfixtures/template.go:122`（`EnsureTemplate`：函数内 `pg_advisory_lock(7341001)`，`defer` 解锁后**返回**）、`:187`（`templateUpToDate`）、`:308`（`CloneTemplate`：**无锁**） | `CREATE DATABASE … TEMPLATE` 要求**无任何会话连着模板库**，而 `templateUpToDate` 会开一条模板库连接 → 多进程/多节点同时 ensure+clone 存在竞态（`source database … is being accessed by other users`） |
| 跨包共享 run 库名的既有缺陷 | `backend/services/testdb_2949_test.go:54-70`（`TUNELOOP_TEST_DB`→`TUNELOOP_DB`→`tuneloop`）、`backend/database/tenant_id_p4_batch1_2643_test.go:101/150`（缺省 `tuneloop`） | #3339/#3315 已把「包级并行」判为不安全；本单不改这两处（见 Out of Scope 与 D3），改为把 handlers 从 `go test ./...` 单进程里拆出来 |
| 并行度单一来源 | `scripts/gate.sh:41`（`PARALLEL="${GATE_GO_PARALLEL:-1}"`）、`:92`（`GO_CMD`）、`:93`（`FULL_GATE_CMD`）；`scripts/batch-gate.sh` 默认命令委托 `bash scripts/gate.sh` | 本单**只改 gate.sh**；batch-gate / pre-ready 的调用面不变 |
| gate 日志的**下游解析契约** | `scripts/gate.sh:140-175` 从 `ok|FAIL <pkg> <sec>s` 汇总行推导 `SLOWEST_PKG` / `BUDGET_OK`；`scripts/batch-gate.sh:72-90` 用 `^FAIL <pkg>`、`^--- FAIL:`、`^panic:` 统计失败与 flaky 重跑 | 分片路径必须**保持纯文本输出**（`-v`），**不能**改成 `-json`，否则两处解析静默失效 |
| 波次单包预算 | `HiJohns/opencode` `scripts/gate-wave.sh:63`（`GATE_WAVE_P4_TIMEOUT` 默认 600）与 `:766`；仓库侧口径 `docs/ops/gate-wave-budget.md`（§1 事实表 + §5 机器块 `slowest_pkg_samples_now: 1420`、`budget_source: scripts/gate.sh GATE_TIMEOUT`） | #3338 的 660s 超时即命中该预算；单包预算仍是**固定常量**，与实测 p95 无耦合 → 本单只做评估 + 上游 Issue，不改该仓库代码（D4） |
| 进程隔离在本仓是**已知可行**的既有做法 | `main_test.go` 已支持 `TUNELOOP_TEST_DB` 覆盖；`docs/ops/test-db-lifecycle.md:64`「套件很慢 … 分片方案暂缓（#2341 Out of Scope）」；英文版 `docs/en/ops/test-db-lifecycle.md` 同位置（该文档**已有 en 版，必须同步**） | 本单把「暂缓」落成实现，并补上克隆锁与 worker 命名 |
| 目标节点容量（用于 N/M 推导） | heavy 节点 `nproc` → **2**，Packet 实测 `MemAvailable` ≈ **3179 MB**；分析节点 `MemAvailable` = 1651 MB（`/proc/meminfo`，2026-12-12） | N 的上限由 CPU 决定（2）；内存按每 worker `GATE_SHARD_MIN_MEM_MB`（默认 1200）做 clamp：`min(requested, nproc, MemAvailable/1200)` → heavy 2 / 1651MB 节点 1 |

## 1. 变更设计

### 1.1 目标映射

| Issue 目标 | 本单交付 | 证据行 |
|---|---|---|
| 1. 按 worker 隔离的测试库生命周期，使 handlers 包内可安全并发 | **worker = 测试进程（分片）**：每个 worker 一个独立 clone 库（`<base>` / `<base>_w<k>`），模板克隆在同一 advisory-lock 段内串行（修掉 `EnsureTemplate`/`CloneTemplate` 锁断点） | R2、R3 |
| 2. gate 并行度从 `-p 1` 切到实测安全取值（含 handlers 包内并行开关） | `scripts/gate.sh` 新增 `GATE_HANDLERS_SHARDS`（默认按 D2 实测规则取值）与分片执行/聚合；串行路径（`=1`）命令字符串**逐字不变** | R1、R2、R4 |
| 3. 评估 gate-wave 单包预算与运行时解耦 | `docs/ops/test-db-lifecycle.md` 新增评估小节；`docs/ops/gate-wave-budget.md` 新增「预算与运行时解耦评估」并把漂移的用例数快照改成可复现命令；在 `HiJohns/opencode` 建 follow-up Issue | R4 |

### 1.2 隔离模型（worker = 测试进程）

- **并发单位**：一个 handler 测试进程（`go test ./handlers -run <shard-regex>`）。进程内仍串行（不改任何用例、不引入 `t.Parallel`）。
- **N（worker 数）**：`GATE_HANDLERS_SHARDS`，默认见 D2；有效值 `N_eff = min(GATE_HANDLERS_SHARDS, nproc, MemAvailable / GATE_SHARD_MIN_MEM_MB)`（`GATE_SHARD_MIN_MEM_MB` 默认 1200）。`N_eff < requested` 时打印 `WARN:HANDLERS_SHARDS_CLAMPED requested=<n> effective=<n> mem_available_mb=<n> nproc=<n>`（fail-safe，不静默降级）；`N_eff < 1` 时取 1。
- **M（进程内并行度）**：1（Go 默认；`-parallel` 不设置）。有效并发测试进程数 = N（handlers）+ `GATE_GO_PARALLEL`（非 handlers 包，默认 1，见 D3）。
- **命名**：worker 0 → 沿用现有 run 库名（`TUNELOOP_TEST_DB` 或 `tuneloop_test_<node>_<hash>`，**串行路径与今天完全一致**）；worker k>0 → `<base>_w<k>`（仍匹配 `^tuneloop_test(_[a-z0-9_]+)?$` 白名单，`main_test.go:27`）。
- **清理**：每个 worker 在自己的 `TestMain` 结束时 `DROP DATABASE <run> WITH (FORCE)`（现状）；`KEEP_TEST_DB=1` 保留；被杀死的 worker 残留库由下一次 `CloneTemplate` 的 `DROP IF EXISTS` 自愈（现状语义）。
- **模板复用**：所有 worker 共用 `tuneloop_test_template`；`EnsureTemplate` + `CloneTemplate` 合并为 `PrepareRunDatabase`，在**同一 maintenance 连接 + 同一 `pg_advisory_lock(7341001)`** 内完成（修竞态；多节点/多 worker 同一把锁）。

### 1.3 代码变更

**A. `backend/handlers/main_test.go`**

1. `resolveTestDBName()`：在既有解析之后追加 worker 后缀——`TUNELOOP_TEST_WORKER`（未设/空/`0` → 无后缀，**串行路径不变**；正整数 k → `<base>_w<k>`）。非法值（非整数、负数、>63）显式返回错误（沿用 `FATAL: …` 退出，不净化后使用）。后缀结果仍过 `validateTestDBName` 白名单。
2. `TestMain` 起始处打印 `TEST_DB_NAME=<name>` 与 `TEST_DB_WORKER=<k>`（机器可判定 token；供分片隔离断言）。
3. 把 `EnsureTemplate` + `CloneTemplate` 两次调用替换为 `testfixtures.PrepareRunDatabase(opts, testDBName)`。

**B. `backend/handlers/testfixtures/template.go`**

1. 抽出 `ensureTemplateOn(conn *sql.Conn, opts)`（原 `EnsureTemplate` 主体）与 `cloneTemplateOn(conn *sql.Conn, opts, runDB)`（原 `CloneTemplate` 主体），公开包装保持不变（行为等价，含 `FORCE_TEMPLATE_REBUILD`）。
2. 新增 `PrepareRunDatabase(opts TemplateOptions, runDB string) (rebuilt bool, err error)`：开 maintenance 连接 → `pg_advisory_lock(templateLockKey)` → `ensureTemplateOn` → `cloneTemplateOn` → unlock（`defer`）。锁内 `templateUpToDate` 的模板库连接因此不会与任何克隆并发。
3. 不新增/修改表、不改迁移、不改模板 meta 语义。

**C. `scripts/gate.sh`（并行度唯一来源）**

1. 新增 `GATE_HANDLERS_SHARDS`（默认见 D2 规则）、`GATE_SHARD_MIN_MEM_MB`（默认 1200，每 worker 内存下限）、`GATE_MEM_AVAILABLE_MB` / `GATE_NPROC`（仅测试/覆盖用）、`GATE_TEST_DIR`（分片用例名扫描目录，默认 `backend/handlers`）、`GO_BIN`（默认 `go`）与 `--selftest` 模式。
2. `shards=1` 路径：命令与今天**逐字相同**（`FULL_GATE_CMD="cd backend && go build ./... && go test ./... -count=1 -timeout ${TIMEOUT} -p ${PARALLEL}"`），并 `unset TUNELOOP_TEST_WORKER`。
3. `shards>1` 路径：`go build ./...` → handlers 分片（N 个进程，`TUNELOOP_TEST_WORKER=k go test ./handlers -count=1 -timeout T -v -run '^(A|B|…)$'`，并行启动，各自写 `<logdir>/shard-<k>.log`）→ 非 handlers 包 `go test <pkgs> -count=1 -timeout T -p M`（环境变量**不注入** `TUNELOOP_TEST_DB`/`TUNELOOP_TEST_WORKER`，保持与串行路径相同解析）。任一分片失败即整体非 0（不吞错）。
4. **证据形态（关键）**：分片进程用 `-v` **纯文本**，不引入 `-json`；每个分片仍输出自己的 `ok|FAIL tuneloop-backend/handlers <sec>s` 汇总行与 `--- FAIL:` / `panic:` 行，分片日志按 k 顺序串接进 `--log`（`--stream` 时同样串接 stdout），使 `scripts/gate.sh` 的预算解析与 `scripts/batch-gate.sh` 的失败/flaky 解析**不改变语义**。
5. 分片选择：静态扫描 `^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)`（自然排除 `TestMain`）得顶级用例名集合，`LC_ALL=C sort` 后 `i % N` 分配（确定性）；断言 `Σ分片 = 总数` 且 `重复 = 0`，空分片 → 显式失败（fail-closed）。
6. `HANDLERS_TESTS_RUN` = 各分片日志中 `^=== RUN   <name>$`（`name` 不含 `/`）的**并集**大小；`TESTS_RUN_EQ_TOTAL = (RUN == TOTAL)`，为 `0` 时 gate 必须非 0 退出（不得只打印）。
7. 聚合 token（写入 gate 日志）：`GATE_MODE`、`HANDLERS_SHARDS`、`HANDLERS_SHARDS_REQUESTED`、`HANDLERS_SHARDS_DEFAULT`、`HANDLERS_TEST_TOTAL`、`HANDLERS_TESTS_RUN`、`TESTS_RUN_EQ_TOTAL`、`SHARD_COVERAGE_OK`、`SHARD_DUP`、`HANDLERS_FAIL`、`HANDLERS_WALL_SEC`、`SQLSTATE_57P01_COUNT`、`SHARD_CLONE_ERROR`、`SHARD_DB_DISTINCT`、`SHARD_OVERLAP`。
8. `--print` 只打印确定性计划（不跑测试、不连库）：既有 `FULL_GATE_CMD` / `GATE_PARALLEL` / `GATE_TIMEOUT` / `TEST_DB_TARGET` **全部保留**（`FULL_GATE_CMD` 始终是串行字面量，语义不漂移），新增 `GATE_MODE`、`HANDLERS_SHARDS_REQUESTED`、`HANDLERS_SHARDS_DEFAULT`、`HANDLERS_SHARDS`（含 clamp 的有效值）、`HANDLERS_TEST_TOTAL`。
9. `--selftest`（离线、fake `GO_BIN` + fixture 目录）覆盖 8 例：选择覆盖率、丢弃一个用例、重复用例、空分片、worker 环境传递（库名互异）、失败传播、内存 clamp、串行命令逐字不变。

**D. 文档**

1. `docs/ops/test-db-lifecycle.md`：新增「按 worker 隔离（#3340）」小节：N/M 关系、库/schema 命名与清理、模板复用与克隆锁、`t.Parallel` 评估结论（§1.4）、`GATE_HANDLERS_SHARDS=1` 一键回退、`-v` 证据形态与下游解析契约；修正「排障」表 `:64`「分片方案暂缓（#2341 Out of Scope）」为指向本小节；补 gate-wave 单包预算评估结论（含上游 Issue 号）。
2. `docs/en/ops/test-db-lifecycle.md`：与 D1 **同结构同锚点**的英文版（该文档已有 en 版，缺同步即双语漂移）。
3. `docs/ops/gate-wave-budget.md`：§1 事实表把「当前 handlers 用例数 1420」改为**可复现命令 + 快照值**（快照值取生成证据时的静态扫描，命令写 `git grep -h '^func Test' … | grep -v '^func TestMain(' | wc -l`）；§5 机器块 `slowest_pkg_samples_now` 同步快照并新增 `slowest_pkg_samples_cmd`；新增「预算与运行时解耦评估（#3340）」小节：固定预算 vs 实测 p95、按包分解、上游 Issue 号。

### 1.4 为什么是「进程 worker」而不是 `t.Parallel`（评估结论，写入文档）

| 障碍 | 事实（可复现） | 对 `t.Parallel` 的影响 |
|---|---|---|
| DB 句柄是进程级全局单例 | `backend/database/db.go` 的 `SetDB`/`GetDB` 直读 `var dbInstance *gorm.DB`；handlers 侧 **837** 处 `database.GetDB()` | 并行用例各自 `SetDB` 会互相踩；要安全必须把 DB 解析改成按 goroutine/上下文路由 → 触及 837 个生产调用点（远超本单范围） |
| 每个用例都整库清表 | `SetupTestDB`/`ResetTestDB`（`testfixtures/db.go:140-201/203-266`）对 `public` 全表 `TRUNCATE`；**681** 个调用点 | 即使每 worker 一个库，进程内并行仍共享同一库 → 必须逐用例分类「可并行/需独占」，426 个测试文件人工分级不可控 |
| 个别用例改进程级 cwd | `backend/handlers/migrate_banner_webp_test.go:24-35`（`os.Chdir(t.TempDir())`） | 进程内并行会互相踩 cwd；进程隔离天然无此问题 |
| 收益上限 | 2 vCPU；handlers 800s | 进程分片与 `t.Parallel` 的**理论上限相同**（≈2×）；进程分片还避免同进程 GC/全局锁竞争 |

结论：本单交付**按 worker 隔离的库生命周期**（Issue 允许的「每 worker 一个 clone 库」形态），并发单位是测试进程；`t.Parallel` 需要先把 `database.GetDB()` 改成上下文路由，属独立 Issue（不在本单，见 Out of Scope）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 串行基线 + 选择器/隔离自测：`GATE_HANDLERS_SHARDS=1` 命令逐字不变、worker 命名未生效、分片选择负例可检出 | `scripts/gate.sh`、`backend/handlers/main_test.go` | `bash scripts/verify-3340.sh r1` | 干净树；`GATE_HANDLERS_SHARDS=1`；真实 PG（模板克隆）；`--selftest` 离线 fixture | backend（Go test / bash，heavy） | `SELFTEST_CASES_RUN=8`、`SELFTEST_CASES_FAIL=0`、`SELFTEST_DROP_DETECTED=1`、`SELFTEST_DUP_DETECTED=1`、`SELFTEST_EMPTY_DETECTED=1`、`SELFTEST_WORKER_DISTINCT=1`、`SELFTEST_FAIL_PROPAGATED=1`、`SELFTEST_MEM_CLAMPED=1`、`SELFTEST_SERIAL_CMD_UNCHANGED=1`、`SERIAL_FULL_GATE_CMD_UNCHANGED=1`、`SERIAL_GATE_DURATION_SEC=<n>`、`SERIAL_HANDLERS_SEC=<n>`、`SERIAL_FAIL_COUNT=0`、`SERIAL_PANIC_COUNT=0`、`SERIAL_SQLSTATE_57P01=0`、`SERIAL_WORKER_SUFFIX_ABSENT=1` | `docs/evidence/3340/R1-serial-and-selftest.txt` |
| R2 分片第 1 轮：每 worker 独立库、模板克隆无竞态、用例零丢失（实跑 == 静态扫描，且不低于 1420 下界）、失败集合不扩大、有效并发成立 | `scripts/gate.sh`、`backend/handlers/testfixtures/template.go` | `bash scripts/verify-3340.sh r2` | 干净树；`GATE_HANDLERS_SHARDS=2`；`MemAvailable ≥ 2 × GATE_SHARD_MIN_MEM_MB`；两分片同时启动 | backend（Go test，heavy） | `HANDLERS_SHARDS=2`、`HANDLERS_TEST_TOTAL=<n>`、`HANDLERS_TESTS_RUN=<n>`、`TESTS_RUN_EQ_TOTAL=1`、`HANDLERS_TEST_TOTAL_MIN=1420`、`SHARD_COVERAGE_OK=1`、`SHARD_DUP=0`、`SHARD_DB_DISTINCT=2`、`SHARD_OVERLAP=1`、`SHARD_CLONE_ERROR=0`、`SQLSTATE_57P01_COUNT=0`、`HANDLERS_FAIL=0`、`SHARDED_FAIL_COUNT=0`、`SHARDED_PANIC_COUNT=0`、`SHARDED_DURATION_SEC=<n>`、`SPEEDUP_PCT=<n>`（`<n>` 为实测正整数；`TESTS_RUN_EQ_TOTAL=1` 表示实跑 == 静态扫描数；`HANDLERS_TEST_TOTAL_MIN` 是常量下界，用例被删时判红） | `docs/evidence/3340/R2-shard-round1.txt` |
| R3 分片第 2 轮：连续稳定性（同一失败集合、无 57P01、无 panic） | `scripts/gate.sh` | `bash scripts/verify-3340.sh r3` | 与 R2 同 commit、同 env | backend（Go test，heavy） | `ROUND2_DURATION_SEC=<n>`、`ROUND2_FAIL_COUNT=0`、`ROUND2_FAILDIFF=0`、`ROUND2_SQLSTATE_57P01=0`、`ROUND2_PANIC_COUNT=0`、`ROUND2_SHARD_DB_DISTINCT=2`、`STABILITY_TWO_ROUNDS=1` | `docs/evidence/3340/R3-shard-round2.txt` |
| R4 文档口径 + 默认值一致性 + gate-wave 预算评估落地（中英双语 + 权威预算文档） | `docs/ops/test-db-lifecycle.md`、`docs/en/ops/test-db-lifecycle.md`、`docs/ops/gate-wave-budget.md` | `bash scripts/verify-3340.sh r4` | 文档/默认值/上游 Issue 已落地 | 仓库文档 + `gh` 只读查询 | `DOC_WORKER_SECTION=1`、`DOC_N_M_RELATION=1`、`DOC_TPL_LOCK=1`、`DOC_ROLLBACK=1`、`DOC_NOT_PARALLEL_RATIONALE=1`、`DOC_WAVE_BUDGET=1`、`DOC_EN_PARITY=1`、`DOC_BUDGET_DECOUPLE=1`、`DOC_BUDGET_SNAPSHOT_MATCH=1`、`GATE_DEFAULT_MATCHES_EVIDENCE=1`、`GATE_SHARDS_DEFAULT=<n>`、`UPSTREAM_ISSUE_EXISTS=1` | `docs/evidence/3340/R4-docs-and-budget.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 PG 测试库（`tuneloop_test*` 白名单，模板克隆）；`GATE_HANDLERS_SHARDS=1`；`--selftest` 的 8 个离线 fixture（fake `GO_BIN` + fixture 测试目录） | `bash scripts/gate.sh --selftest` + `bash scripts/gate.sh --print` + `bash scripts/gate.sh --log …`；`TUNELOOP_TEST_DB=tuneloop_test_3340 TUNELOOP_TEST_WORKER={空,0,1}` 下的 `go test ./handlers -run '^TestDatabaseIsolation$'` | `docs/evidence/3340/R1-serial-and-selftest.txt`（provenance + token + `RESULT:`） |
| R2 | 同一测试库命名空间；`GATE_HANDLERS_SHARDS=2`（两进程同时进 `TestMain`）；静态用例数由当轮扫描决定（`<n>`），下界 1420 | `bash scripts/gate.sh --log …`（内部：分片执行 + 聚合） | `docs/evidence/3340/R2-shard-round1.txt` |
| R3 | 同 R2 的 commit/env，第二次运行 | 同 R2 | `docs/evidence/3340/R3-shard-round2.txt` |
| R4 | `docs/ops/test-db-lifecycle.md` / `docs/en/ops/test-db-lifecycle.md` / `docs/ops/gate-wave-budget.md` 真身 + `scripts/gate.sh` 默认值 + 上游 Issue | `grep -n` 锚点计数 + `bash scripts/gate.sh --print` + `gh issue view` | `docs/evidence/3340/R4-docs-and-budget.txt` |

### Assertions

- **headers**：四条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3340`）。
- **row count**：R1 的 selftest 汇总恰 8 行 `SELFTEST_CASE_*`；R4 的文档锚点每个恰 1 次命中（中英各一份，锚点按语言分别命中）。
- **ID set**：R1 为 `{SELFTEST_CASES_RUN, SELFTEST_CASES_FAIL, SELFTEST_DROP_DETECTED, SELFTEST_DUP_DETECTED, SELFTEST_EMPTY_DETECTED, SELFTEST_WORKER_DISTINCT, SELFTEST_FAIL_PROPAGATED, SELFTEST_MEM_CLAMPED, SELFTEST_SERIAL_CMD_UNCHANGED, SERIAL_FULL_GATE_CMD_UNCHANGED, SERIAL_GATE_DURATION_SEC, SERIAL_HANDLERS_SEC, SERIAL_FAIL_COUNT, SERIAL_PANIC_COUNT, SERIAL_SQLSTATE_57P01, SERIAL_WORKER_SUFFIX_ABSENT}`；R2 为 `{HANDLERS_SHARDS, HANDLERS_TEST_TOTAL, HANDLERS_TESTS_RUN, TESTS_RUN_EQ_TOTAL, HANDLERS_TEST_TOTAL_MIN, SHARD_COVERAGE_OK, SHARD_DUP, SHARD_DB_DISTINCT, SHARD_OVERLAP, SHARD_CLONE_ERROR, SQLSTATE_57P01_COUNT, HANDLERS_FAIL, SHARDED_FAIL_COUNT, SHARDED_PANIC_COUNT, SHARDED_DURATION_SEC, SPEEDUP_PCT}`；R3 为 `{ROUND2_DURATION_SEC, ROUND2_FAIL_COUNT, ROUND2_FAILDIFF, ROUND2_SQLSTATE_57P01, ROUND2_PANIC_COUNT, ROUND2_SHARD_DB_DISTINCT, STABILITY_TWO_ROUNDS}`；R4 为 `{DOC_WORKER_SECTION, DOC_N_M_RELATION, DOC_TPL_LOCK, DOC_ROLLBACK, DOC_NOT_PARALLEL_RATIONALE, DOC_WAVE_BUDGET, DOC_EN_PARITY, DOC_BUDGET_DECOUPLE, DOC_BUDGET_SNAPSHOT_MATCH, GATE_DEFAULT_MATCHES_EVIDENCE, GATE_SHARDS_DEFAULT, UPSTREAM_ISSUE_EXISTS}`；不得出现计划外 token。
- **derived values**：`HANDLERS_TEST_TOTAL` / `HANDLERS_TESTS_RUN` 为实测正整数且必须相等（`TESTS_RUN_EQ_TOTAL=1`）；`TESTS_RUN_EQ_TOTAL` 由 **runner 独立复算**（不采信 gate 自报值）；`HANDLERS_TEST_TOTAL_MIN` 为常量 1420，`TOTAL < 1420` 时置 0 并判红；`SPEEDUP_PCT = round((SERIAL_GATE_DURATION_SEC - SHARDED_DURATION_SEC) * 100 / SERIAL_GATE_DURATION_SEC)`；`STABILITY_TWO_ROUNDS = 1` 当且仅当 R2 与 R3 的 `*_FAIL_COUNT=0`、`SQLSTATE_57P01_COUNT=0`、`ROUND2_FAILDIFF=0`、`SHARD_DB_DISTINCT=2` 同时成立；`DOC_BUDGET_SNAPSHOT_MATCH = 1` 当且仅当 `docs/ops/gate-wave-budget.md` 的 `slowest_pkg_samples_now` 字面值 == R2 的 `HANDLERS_TEST_TOTAL`。
- **provenance**：四条产物均由 fix commit 之后（或其后代）的干净树生成；`dirty=false`。
- **negative**：selftest 负例必须**由实现自己检出**（`*_DETECTED=1`）；若把 worker 后缀去掉 → `SHARD_DB_DISTINCT=1`（判红）；若去掉克隆锁 → `SHARD_CLONE_ERROR>0`（判红）；若分片丢用例 → `TESTS_RUN_EQ_TOTAL=0` 或 `SHARD_COVERAGE_OK=0`；若用例被删（总量低于基线 1420）→ `HANDLERS_TEST_TOTAL_MIN=0`；若两片实际串行 → `SHARD_OVERLAP=0`；若默认值与证据不一致 → `GATE_DEFAULT_MATCHES_EVIDENCE=0`；若文档快照与实测不一致 → `DOC_BUDGET_SNAPSHOT_MATCH=0`。

## Evidence Types

| 行 ID | evidence_type | runner | 说明 |
|-------|---------------|--------|------|
| R1 | batch | `scripts/gate-run.sh`（host 锁，已持锁时 `VERIFY_3340_NO_LOCK=1`） | 同一 commit 的串行全量计时（前后对比的 before 侧）；selftest 部分为离线 |
| R2 | batch | 同上 | 分片全量第 1 轮（after 侧 + 隔离/覆盖率/并发证据） |
| R3 | batch | 同上 | 分片全量第 2 轮（稳定性） |
| R4 | static | `grep` + `bash scripts/gate.sh --print` + `gh issue view` | 文档锚点（中英）、默认值一致性、预算快照一致性、上游 Issue |

## Input Truth & Tool Preflight

- **Source of truth**：① 运行时基线 = `docs/evidence/batch/2026-11-26-B/full-gate.log`（973s / handlers 800s）；② 库生命周期 = `backend/handlers/main_test.go` + `backend/handlers/testfixtures/{db.go,template.go}` + `docs/ops/test-db-lifecycle.md`；③ 并行度单一来源 = `scripts/gate.sh`（`:41/:92/:93`）；④ 用例清单 = `backend/handlers/*_test.go` 的 `^func (Test…)\(t \*testing\.T\)` 静态扫描（**排除 `TestMain`**，不得写死数字）；⑤ 波次预算 = `HiJohns/opencode` `scripts/gate-wave.sh:63/:766` 与 `docs/ops/gate-wave-budget.md`；⑥ 下游解析契约 = `scripts/batch-gate.sh:72-90`。
- **差异核对**：开工先 `git fetch origin --prune`，并确认 `scripts/gate.sh` 仍只有 `-p` 一处定义（`:92`）、`template.go` 的 `EnsureTemplate` 仍只锁 ensure（`:135`）、`CloneTemplate` 仍无锁（`:308`）。若他人已加克隆锁或已引入分片 → 按 `plan_gap` 回 Architect，不重复实现。
- **损坏输入拒绝**：测试库不可达 → 用例/门禁非 0（禁 `TUNELOOP_TEST_ALLOW_SKIP`，runner 必须 `unset`）；分片静态用例数为 0、任一分片为空、`Σ分片 ≠ 总数` 或 `HANDLERS_TESTS_RUN ≠ HANDLERS_TEST_TOTAL` → 判红（不得「空跑算通过」）；`go test` 输出解析不到 `=== RUN` → `HANDLERS_TESTS_RUN=0` 判红；`--selftest` 任一例失败 → R1 判红；`MemAvailable < 2 × 1200MB` 时 **R2 不得降级为 1 分片充数**（先释放内存/等待，仍不足则 `escalation_router.sh --cause tool_gap`）。
- **工具预检**：写 runner 前 `bash scripts/contract-tokens.sh --plan docs/evidence/3340/plan.md --checklist` 与 `--lint-plan`；`bash scripts/gate.sh --selftest` 必须在 heavy 上离线通过（无 DB 依赖）。
- **库保护**：只允许 `tuneloop_test*` 命名空间（`main_test.go:27` 白名单兜底）；**不得**对 `tuneloop`（dev）库执行 `DROP`/`TRUNCATE`；分片库名必须是 `<base>` / `<base>_w<k>`。
- **重命令**：全量 gate / 测试通过 `scripts/gate-run.sh`（host 锁）；若已被外层锁包裹用 `VERIFY_3340_NO_LOCK=1`；不得直跑无锁。
- **下游解析回归**：改完 `gate.sh` 后必须用 `bash scripts/gate.sh --print` 与一次真实运行确认 `SLOWEST_PKG` / `BUDGET_OK` 仍非 `none`，且 `bash scripts/batch-gate.sh --dry-run` 不用改命令即兼容。
- **核心文档一致性**：`AGENTS.md` 的 Core Documents 清单（`docs/spec/**`、`docs/cases/h5-weapp-differences.md`、`docs/topics/**`、`docs/ops/account-lifecycle.md`）与本单无交集；`docs/ops/test-db-lifecycle.md` / `docs/ops/gate-wave-budget.md` 非 Core → **不触发** `[Core Update Required]`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 并发单位锁定为**测试进程（worker=shard）**，本单不引入 `t.Parallel` | Architect | `database.GetDB()` 是进程级全局单例（837 处调用）+ 681 处整库清表 + 用例级 `os.Chdir`；改上下文路由远超本单范围；2 vCPU 下两者上限相同（§1.4 表） | 若审计坚持 `t.Parallel`：记 `plan_delta:` 回 Architect 另立 Issue，本单不得扩张到 837 个调用点 |
| D2 `GATE_HANDLERS_SHARDS` 默认值由**实测规则**决定：`SHARDED_DURATION_SEC ≤ SERIAL_GATE_DURATION_SEC × 0.85` 且 `SHARDED_FAIL_COUNT=0` 且 `SQLSTATE_57P01_COUNT=0` → 默认 2；否则默认 1 | Architect | AC 要求「实测安全的取值」；15% 为「收益大于复杂度」的下限；2 是 nproc 上限 | 若夹在 85–95%：仍按规则取 1，并在 R4/Work Summary 记录实测值，不得为凑默认值调阈值 |
| D2b 用例规模**不得**作为契约常量：`HANDLERS_TEST_TOTAL`/`HANDLERS_TESTS_RUN` 用 derived `<n>`，只由 `TESTS_RUN_EQ_TOTAL` + `HANDLERS_TEST_TOTAL_MIN=1420` 约束 | Architect | Packet 证据：1419（基线，排除 `TestMain`）→ 1432 → 1434 两次漂移；写死常量必然反复 `plan_gap` | 若审计要求具体数字：写进 Work Summary 报告，不得写进期望值列 |
| D3 `GATE_GO_PARALLEL` 保持 1（非 handlers 包仍 `-p 1`） | Architect | 非 handlers 合计 ≈22s（2.7%），且 `services`/`database` 仍共用 base 库（`testdb_2949_test.go:54-70`、`tenant_id_p4_batch1_2643_test.go:101`）；改这两处属跨包 DB 重命名，收益 <3% 但回归面大 | 若实测 handlers 分片后非 handlers 占比 >20% → 回 Architect 另立「按包隔离库」Issue |
| D4 gate-wave 单包预算只做**评估 + 上游 Issue**，不改 `HiJohns/opencode` 代码 | Architect | 跨仓改动需独立 Issue/评审；本仓只能记录建议（预算来自实测 p95，或按包分解） | 上游 Issue 创建失败（权限/网络）→ `/work` 走 `escalation_router.sh --cause tool_gap` 落 `accepted + needs-owner`，不得静默跳过 |
| D5 噪声与阈值：墙钟 ±5%，两次分片轮次失败集合必须逐字相同 | Architect | 两轮独立 batch 样本差 4%（800.107s vs 769.326s）；失败集合用 `comm` 比较 | 若 R2/R3 出现偶发失败 → `rounds-guard`/flaky 记录，不得把失败集合差分写成 PASS |
| D6 语义权威：纯测试基础设施改造，`historical_baseline` / `target_semantics` 均不适用 | Architect | 不涉及产品语义 | 若审计要求标注 → 记 `historical_baseline`（以现行实现为准） |
| D7 选择器未识别标签 `test-infra` / `perf` | Architect | `WARN:CHECK_UNKNOWN_TAG` 必须显式记录，其要求由 AGENTS.md 既有硬规则承载（行为必须带测试、禁止静默吞错、pre-ready gate、证据必须持久化） | 若后续 `index.tsv` 注册这两个标签 → 下一轮计划按新模块补读，不追溯本单 |
| D8 证据形态：分片进程 `-v` 纯文本，禁 `-json` | Architect | 下游 `scripts/batch-gate.sh:72-90` 与 `scripts/gate.sh:140-175` 依赖纯文本 `ok|FAIL <pkg> <sec>s` / `--- FAIL:` / `panic:`；改 `-json` 会让批次 gate 的失败统计静默归零 | 若日志体积不可接受 → 记 `plan_delta:` 回 Architect（需要同时改下游解析，属另一单），不得单方面切 `-json` |

## Dependencies

无

## Out of Scope

- **不改** `backend/services/testdb_2949_test.go`、`backend/database/tenant_id_p4_batch1_2643_test.go` 等跨包库名解析（→ 需要时另立「按包隔离测试库」Issue，见 D3）。
- **不引入** `t.Parallel` / `-parallel`，不改任何用例的语义、期望值、断言、`allTables` 名单。
- **不改** `HiJohns/opencode` 的 `scripts/gate-wave.sh`（只评估 + 建上游 Issue，D4）。
- **不改** `backend/handlers/testfixtures/db.go` 的清表语义（`TRUNCATE … RESTART IDENTITY CASCADE` 保持现状；本单只按进程隔离库）。
- **不改** 模板库构建、迁移链重放、`AssertCentsSchema`、`SeedTemplateBaseline` 语义。
- **不做** 测试瘦身/合并用例/`-count` 复用/CI 缓存（#3339 本体与后续 perf Issue）。
- **不动** 生产/预生产代码路径（`testfixtures` 只在测试构建中使用）。
- **不把** `scripts/batch-gate.sh` / `scripts/gate-run.sh` 的解析改成 JSON（D8）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3340.sh r1` | `docs/evidence/3340/R1-serial-and-selftest.txt` | `SELFTEST_CASES_RUN=<n>`；`SELFTEST_CASES_FAIL=0`；`SELFTEST_DROP_DETECTED=1`；`SELFTEST_DUP_DETECTED=1`；`SELFTEST_EMPTY_DETECTED=1`；`SELFTEST_WORKER_DISTINCT=1`；`SELFTEST_FAIL_PROPAGATED=1`；`SELFTEST_MEM_CLAMPED=1`；`SELFTEST_SERIAL_CMD_UNCHANGED=1`；`SERIAL_FULL_GATE_CMD_UNCHANGED=1`；`SERIAL_GATE_DURATION_SEC=<n>`；`SERIAL_HANDLERS_SEC=<n>`；`SERIAL_FAIL_COUNT=0`；`SERIAL_PANIC_COUNT=0`；`SERIAL_SQLSTATE_57P01=0`；`SERIAL_WORKER_SUFFIX_ABSENT=1` | `SELFTEST_CASES_RUN=8`、其余 selftest token 均 = 1 且 `CASES_FAIL=0`；`SERIAL_FULL_GATE_CMD_UNCHANGED=1`（与 `scripts/gate.sh:93` 现字符串逐字相等）；`SERIAL_FAIL_COUNT=0`、`SERIAL_PANIC_COUNT=0`、`SERIAL_SQLSTATE_57P01=0`；`SERIAL_GATE_DURATION_SEC` / `SERIAL_HANDLERS_SEC` 为实测正整数 | 分片选择丢用例 → `SELFTEST_DROP_DETECTED=0`；重复用例 → `DUP_DETECTED=0`；空分片 → `EMPTY_DETECTED=0`；fake `GO_BIN` 忽略 worker → `WORKER_DISTINCT=0`；失败不传播 → `FAIL_PROPAGATED=0`；内存 clamp 缺失 → `MEM_CLAMPED=0`；串行命令被改 → `SERIAL_FULL_GATE_CMD_UNCHANGED=0`；worker 后缀泄漏到串行路径 → `SERIAL_WORKER_SUFFIX_ABSENT=0`；DB 不可用却 skip → 用例数不足（runner 断言 `TEST_DB_NAME` 行存在） | dev |
| R2 | `bash scripts/verify-3340.sh r2` | `docs/evidence/3340/R2-shard-round1.txt` | `HANDLERS_SHARDS=2`；`HANDLERS_TEST_TOTAL=<n>`；`HANDLERS_TESTS_RUN=<n>`；`TESTS_RUN_EQ_TOTAL=1`；`HANDLERS_TEST_TOTAL_MIN=1420`；`SHARD_COVERAGE_OK=1`；`SHARD_DUP=0`；`SHARD_DB_DISTINCT=2`；`SHARD_OVERLAP=1`；`SHARD_CLONE_ERROR=0`；`SQLSTATE_57P01_COUNT=0`；`HANDLERS_FAIL=0`；`SHARDED_FAIL_COUNT=0`；`SHARDED_PANIC_COUNT=0`；`SHARDED_DURATION_SEC=<n>`；`SPEEDUP_PCT=<n>` | `HANDLERS_SHARDS=2`、`TESTS_RUN_EQ_TOTAL=1`、`HANDLERS_TEST_TOTAL_MIN=1420`、`SHARD_COVERAGE_OK=1`、`SHARD_DUP=0`、`SHARD_DB_DISTINCT=2`、`SHARD_OVERLAP=1`、`SHARD_CLONE_ERROR=0`、`SQLSTATE_57P01_COUNT=0`、`HANDLERS_FAIL=0`、`SHARDED_FAIL_COUNT=0`、`SHARDED_PANIC_COUNT=0` 精确等于上表值；`HANDLERS_TEST_TOTAL` / `HANDLERS_TESTS_RUN` 为实测正整数且相等；`SPEEDUP_PCT` 为实测整数（>0 表示分片更快） | 两片共用同一库（worker 后缀未生效）→ `SHARD_DB_DISTINCT=1`；克隆锁缺失 → `SHARD_CLONE_ERROR>0`；丢用例/空分片 → `SHARD_COVERAGE_OK=0` 或 `TESTS_RUN_EQ_TOTAL=0`；用例被删（总量低于基线 1420）→ `HANDLERS_TEST_TOTAL_MIN=0`；两片串行 → `SHARD_OVERLAP=0`；任一分片失败 → `HANDLERS_FAIL>0`；出现 57P01 → `SQLSTATE_57P01_COUNT>0` | dev |
| R3 | `bash scripts/verify-3340.sh r3` | `docs/evidence/3340/R3-shard-round2.txt` | `ROUND2_DURATION_SEC=<n>`；`ROUND2_FAIL_COUNT=0`；`ROUND2_FAILDIFF=0`；`ROUND2_SQLSTATE_57P01=0`；`ROUND2_PANIC_COUNT=0`；`ROUND2_SHARD_DB_DISTINCT=2`；`STABILITY_TWO_ROUNDS=1` | 全部精确等于上表值；`STABILITY_TWO_ROUNDS=1` 按 G0 派生规则计算 | 第二轮出现第一轮没有的失败 → `ROUND2_FAILDIFF>0`；出现 57P01/panic → 对应 token 非 0；只跑一轮就声明稳定 → `STABILITY_TWO_ROUNDS=0` | dev |
| R4 | `bash scripts/verify-3340.sh r4` | `docs/evidence/3340/R4-docs-and-budget.txt` | `DOC_WORKER_SECTION=1`；`DOC_N_M_RELATION=1`；`DOC_TPL_LOCK=1`；`DOC_ROLLBACK=1`；`DOC_NOT_PARALLEL_RATIONALE=1`；`DOC_WAVE_BUDGET=1`；`DOC_EN_PARITY=1`；`DOC_BUDGET_DECOUPLE=1`；`DOC_BUDGET_SNAPSHOT_MATCH=1`；`GATE_DEFAULT_MATCHES_EVIDENCE=1`；`GATE_SHARDS_DEFAULT=<n>`；`UPSTREAM_ISSUE_EXISTS=1` | 九个 `DOC_*` 均 = 1（`DOC_EN_PARITY` = 中英两份文档的锚点计数逐项相等；`DOC_BUDGET_SNAPSHOT_MATCH` = `docs/ops/gate-wave-budget.md` 的 `slowest_pkg_samples_now` == R2 的 `HANDLERS_TEST_TOTAL`）；`GATE_DEFAULT_MATCHES_EVIDENCE=1`（`scripts/gate.sh` 的 `HANDLERS_SHARDS_DEFAULT` == D2 规则在 R1/R2 数据上的结论）；`UPSTREAM_ISSUE_EXISTS=1` 且 `GATE_SHARDS_DEFAULT ∈ {1,2}` | 缺小节 → 对应 `DOC_*` 为 0；只写「已实现」不写 N/M 关系或回退开关 → 对应锚点 0；英文版缺同步 → `DOC_EN_PARITY=0`；预算文档未加评估小节 → `DOC_BUDGET_DECOUPLE=0`；预算文档快照与实测不一致 → `DOC_BUDGET_SNAPSHOT_MATCH=0`；默认值与实测结论不一致 → `GATE_DEFAULT_MATCHES_EVIDENCE=0`；上游 Issue 未建/查不到 → `UPSTREAM_ISSUE_EXISTS=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3340/R1-serial-and-selftest.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false` |
| `docs/evidence/3340/R2-shard-round1.txt` | 同上（fix commit 或其后代） |
| `docs/evidence/3340/R3-shard-round2.txt` | 同上 |
| `docs/evidence/3340/R4-docs-and-budget.txt` | 同上 |

- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$（即 `build=1.0.<short>`，`commit` = fix commit，`dirty=false`，`rows` 与 R1–R4 一一对应且 `pass=true`）。
- 说明：上表 `<short>` / `<sha>` 是**模板占位**（运行时由 `verify_lib_provenance 3340` 写入实测值）。

## Files（变更文件清单）

实现与文档：

- `backend/handlers/main_test.go`（worker 库名 + `TEST_DB_NAME`/`TEST_DB_WORKER` 打印 + 改用 `PrepareRunDatabase`）
- `backend/handlers/testfixtures/template.go`（`ensureTemplateOn`/`cloneTemplateOn` 抽取 + `PrepareRunDatabase` 单锁段）
- `scripts/gate.sh`（`GATE_HANDLERS_SHARDS` 分片执行/聚合/`--print`/`--selftest`；串行路径逐字不变）
- `docs/ops/test-db-lifecycle.md`（「按 worker 隔离（#3340）」小节 + gate-wave 预算评估 + 修正「分片方案暂缓」行）
- `docs/en/ops/test-db-lifecycle.md`（上述小节的英文同构版本，保持双语对齐）
- `docs/ops/gate-wave-budget.md`（事实表用例数改为可复现命令 + 快照；机器块补 `slowest_pkg_samples_cmd`；新增「预算与运行时解耦评估（#3340）」）
- `scripts/verify-3340.sh`（证据 runner：r1–r4）

证据与门禁产物：

- `docs/evidence/3340/plan.md`（本计划快照）
- `docs/evidence/3340/R1-serial-and-selftest.txt`
- `docs/evidence/3340/R2-shard-round1.txt`
- `docs/evidence/3340/R3-shard-round2.txt`
- `docs/evidence/3340/R4-docs-and-budget.txt`
- `docs/evidence/3340/evidence.json`
- `docs/evidence/3340/pre-ready-3340.json`

## 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3340 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`；worktree 基于 `origin/develop`。**开工先重扫用例数并记入 Work Summary**（不得写进期望值）。
1. **Go 侧**：改 `template.go`（抽取 + `PrepareRunDatabase`）与 `main_test.go`（worker 后缀 + 打印 + 改调用）。自检：`cd backend && TUNELOOP_TEST_DB=tuneloop_test_3340 go test ./handlers -run '^TestDatabaseIsolation$' -count=1 -v`（打印 `TEST_DB_NAME=tuneloop_test_3340`、`TEST_DB_WORKER=0`）；再 `TUNELOOP_TEST_WORKER=1` 同命令（打印 `_w1`）。
2. **gate.sh**：实现分片执行/聚合 + `--print` + `--selftest`（离线，先于任何全量运行跑通 8 例）；用 `--print` 确认 `SLOWEST_PKG` 相关既有 token 未变。
3. **R1**：`bash scripts/verify-3340.sh r1`（内含一次串行全量 gate，约 16 min，host 锁）。
4. **R2/R3**：`bash scripts/verify-3340.sh r2`、`r3`（各约 10 min，两轮同 commit）；R2 前先确认 `MemAvailable ≥ 2400MB`，否则先释放内存，不得降级成 1 分片充数。
5. 按 D2 规则把实测结论写进 `scripts/gate.sh` 默认值与文档（中英）；在 `HiJohns/opencode` 建 gate-wave 预算 follow-up Issue（`status:todo`，标题/正文引用 #3338/#3340），把 Issue 号写进 `docs/ops/gate-wave-budget.md` 评估小节。
6. **R4**：`bash scripts/verify-3340.sh r4`；写 `docs/evidence/3340/evidence.json`（4 行 `pass=true`，`checks_applied` 含 `light-heavy`/`verification-matrix`/`plan-completeness`）。
7. commit → `~/.config/opencode/scripts/pre-ready-check.sh 3340 --full-gate-cmd 'bash scripts/gate.sh' --report docs/evidence/3340/pre-ready-3340.json`（P5 HEAD/baseline 两轮，约 26–32 min）→ `exit 0` 才 `status:ready`。
8. Work Summary 必须报告：当轮静态用例数（`HANDLERS_TEST_TOTAL`）与守恒结论、R1 串行墙钟与 handlers 单包时长、R2/R3 分片墙钟与 `SPEEDUP_PCT`、`SHARD_DB_DISTINCT`、克隆竞态是否出现（`SHARD_CLONE_ERROR`）、最终默认值及 D2 规则的判定过程、gate-wave 预算结论与上游 Issue 号、中英文档对齐结论。

> **heavy 成本**：R1 ≈16 min + R2/R3 各 ≈10 min + P5 两轮 ≈26–32 min ≈ **65 min host 锁**（按单条重命令取锁，不整批持锁）。

### Workload

- Size: M
- Basis: 3 个实现文件（`main_test.go`、`template.go`、`gate.sh`）+ 3 个文档（中文、英文、预算文档）+ 1 个证据 runner；4 条证据行（3 条需真实全量运行）；无 migration / API / DB 契约变更；无跨仓代码依赖（上游只建 Issue）
- Confidence: medium（分片加速比依赖 2 vCPU 上的 PG 竞争实测；若 <15% 则按 D2 落回默认 1，指标与回退路径已在计划内锁定）

*Model: DeepSeek V4.1 Flash 1017*

