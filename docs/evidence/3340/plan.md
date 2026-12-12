## Accepted Plan (Rev 3)

Issue: #3340 — [Follow-up of #3339] 按 worker 隔离测试库以启用 handlers 包内并行
Checks-Index: v1

Tags: code:go, test-infra, perf

> **Rev 3 变更摘要（响应评论 #5 `## Plan Gap`，`root_cause: fixture_mismatch`）**
>
> 1. **采纳 O1（失败集合差分）**：R1/R2/R3 的判据由「绝对零失败」改为「**同 commit 的串行 vs 分片失败集合差分**」。`SERIAL_FAIL_COUNT` / `HANDLERS_FAIL` / `SHARDED_FAIL_COUNT` / `ROUND2_FAIL_COUNT` 改为 **derived `<n>`**；R2 新增常量断言 `SHARDED_FAILDIFF=0`（handlers 顶级用例名的 `comm -3` 双向为空）。这不是放宽验收：Issue body 目标 2 的原文就是「**失败集合与非并行基线一致**」；同时变更安全性由独立通道 `pre-ready P5`（HEAD 失败集 ⊆ `--baseline` 失败集）兜底（见 D9）。
> 2. **补齐节点不可达的两个前置**：① 本节点无 IAM（`BEACONIAM_INTERNAL_URL` 空、`:5561` 未监听）→ 9 条 handlers 用例恒红，**不在本单修**，另立 follow-up Issue（R4 断言存在），文档记录；② 旧计划的「`MemAvailable ≥ 2 × 1200MB` 硬门槛」在实测 `MemAvailable`=1776MB 的节点上恒不可满足 → 改为**证据派生的每 worker 内存下限**（R1 用 `/usr/bin/time -v` 测峰值 → `GATE_SHARD_MIN_MEM_MB`），并把内存准入从「exit 2 否决」改为「有界等待 + 记录 + 结果类 token fail-closed」（见 D10）。
> 3. **D2 规则改用差分口径**：默认分片数 2 的条件从 `SHARDED_FAIL_COUNT=0` 改为 `SHARDED_FAILDIFF=0` + `SHARD_CLONE_ERROR=0` + `SHARD_DB_DISTINCT=2` + `TESTS_RUN_EQ_TOTAL=1` + `SQLSTATE_57P01_COUNT=0` + 15% 墙钟收益；否则默认 1。
> 4. **P5 必须显式 `--baseline 592883227`**（D11）：本仓 `origin/main` 落后 `origin/develop` 304 提交，P5 缺省 `merge-base HEAD origin/main`=`e45753bd2` 会拿旧发布树当基线，产生与本单无关的红。
> 5. 新增可审计证据：`docs/evidence/3340/raw/{serial-fails.txt,serial-handlers-fails.txt,r2-fails.txt,r3-fails.txt}`（失败集合落盘，供 review 复算差分），并进入 `### Files`。
> 6. D1（并发单位 = 测试进程，不引入 `t.Parallel`）、D3（`GATE_GO_PARALLEL` 保持 1）、D8（分片 `-v` 纯文本）**不变**。

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,test-infra,perf" --files "backend/handlers/main_test.go,backend/handlers/testfixtures/template.go,scripts/gate.sh,docs/ops/test-db-lifecycle.md,docs/en/ops/test-db-lifecycle.md,docs/ops/gate-wave-budget.md,scripts/verify-3340.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`（与 Rev 2 相同）。
> `WARN:CHECK_UNKNOWN_TAG test-infra` / `perf`（未在 `index.tsv` 注册）→ 记入 D7，其要求由 AGENTS.md 硬规则承载；`WARN:CHECK_CAP dropped=...` 的 13 个模块记 `SKIP:CHECK_NOT_SELECTED`；`enum-validation` / `import-removal` 内容判定不适用（不新增枚举、不移动文件、不删 import）→ `SKIP:NOT_APPLICABLE`。
> **light 边界**：本轮只读 `gh` / `git show|log|merge-base|ls-tree` / `grep` / `sed` / `awk` / `ls` / `env` / `ss` / `/proc/meminfo`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree、未改代码。运行时证据由 `/work` 在 heavy（`MODE=local`）生成。

## 0. 事实口径（只读核对，`origin/develop` @ `592883227`，`origin/issue-3340` @ `4e34daeed`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| handlers 单包运行时 ≈ **800–961s**，占整轮 gate 的绝对主体 | `docs/evidence/batch/2026-11-26-B/full-gate.log`（commit `9ab8b0234`：`ok tuneloop-backend/handlers 800.107s`、`DURATION_SEC=973`）；评论 #5 的 R1 实测 `DURATION_SEC=1023` / `SLOWEST_PKG_SEC=961` | 包级并行收益上限 ≈ 2.7%；数量级收益只能来自 handlers 包内并发（= 分片进程）→ 本单主战场 |
| 用例规模（**不得写进期望值列**） | `git grep -h '^func Test' origin/develop -- 'backend/handlers/*_test.go' | grep -v '^func TestMain(' | wc -l` → **1434**；严格签名正则同值 | `TestMain` 不产生 `=== RUN`，必须排除；分片选择与 `HANDLERS_TEST_TOTAL` 一律动态计算（D2b） |
| `-run` 分片可用性 | handlers 测试文件 0 个 `//go:build`；`git ls-tree -r origin/develop --name-only | grep -c '^backend/handlers/.*_test\.go$'` → **426**；`t.Parallel` 命中 **0** | 静态扫描集合 == 实际可运行集合；顶级用例名无正则元字符 |
| per-test 重置调用点 | `git grep -c 'SetupTestDB(' origin/develop -- 'backend/handlers/*_test.go'` 求和 → **681** | 每调用点一次「建表探测 + 清表 + seed」，对同一 run 库的 `public` schema 是全局效果 |
| handlers 对全局 DB 单例的依赖 | `git grep -h 'database.GetDB()' origin/develop -- 'backend/handlers/*.go' | wc -l` → **837** | 包内 `t.Parallel` 的结构性障碍（§1.4） |
| run 库是**包级单例** | `backend/handlers/main_test.go`（`resolveTestDBName` / `TestMain` / 白名单 `^tuneloop_test(_[a-z0-9_]+)?$`） | 一个测试进程 = 一个 run 库；进程内并发共享同一库 |
| 模板锁边界 | `backend/handlers/testfixtures/template.go`（`EnsureTemplate` 函数内 `pg_advisory_lock(7341001)` 后返回；`CloneTemplate` 无锁；`templateUpToDate` 会开模板库连接） | `CREATE DATABASE … TEMPLATE` 要求无会话连着模板库 → 多 worker 同时 ensure+clone 有竞态 |
| 并行度单一来源 | `scripts/gate.sh`：`PARALLEL="${GATE_GO_PARALLEL:-1}"`、`FULL_GATE_CMD`；`scripts/batch-gate.sh` 默认委托 `bash scripts/gate.sh` | 本单只改 `gate.sh`；batch-gate / pre-ready 调用面不变 |
| gate 日志的**下游解析契约** | `scripts/gate.sh` 预算汇总（`ok|FAIL <pkg> <sec>s`）；`scripts/batch-gate.sh` 用 `^FAIL <pkg>`、`^--- FAIL:`、`^panic:` 统计失败与 flaky 重跑 | 分片必须保持纯文本 `-v`；切 `-json` 会让两处解析静默失效（D8） |
| **串行基线失败集合（本节点实测）** | 评论 #5：修后 commit `6a6a0c500`、`GATE_HANDLERS_SHARDS=1`、host 锁；`FULL_SUITE_EXIT=1`、`SQLSTATE_57P01_COUNT=0`、`--- FAIL:` 共 **11**（9 条 handlers + 2 条 middleware） | 零失败**在本节点不可达**（fixture_mismatch）→ 差分口径（D9） |
| 11 条失败的归因 | 评论 #5 证据 1–3：在 claim base `592883227` 的干净 detached worktree 上，3 条 handlers 用例同样红（`expected 201/200/200`）；`services/iam.go` 的 `iamInternalURL = os.Getenv("BEACONIAM_INTERNAL_URL")` 为空 → `unsupported protocol scheme ""`；2 条 middleware 用例单独跑全绿 | handlers 9 条 = 节点缺 IAM（非本单引入）；middleware 2 条 = 整轮负载下偶发 |
| 节点能力事实 | `env | grep '^BEACONIAM'` → 空；`ss -ltn | grep :5561` → 空；`MemAvailable` → **1776 MB**；`nproc` → **2**；`command -v /usr/bin/time` → 可用（`Maximum resident set size` 可解析） | 决定 D10（内存派生）与「IAM 不在本单」 |
| Issue body 的原始验收口径 | body 目标 2：「连续 2 轮稳定证据（无 `SQLSTATE 57P01`、无互相清表、**失败集合与非并行基线一致**）」 | O1 与 Issue 原意一致，不是放宽 |
| P5 已支持基线差值 | `~/.config/opencode/scripts/pre-ready-check.sh`：HEAD 失败集 ⊆ baseline 失败集即 `pass P5`（`FULL_GATE_NEW_FAILURES=0` 语义） | 变更安全性（串行侧新增失败）由 P5 独立兜底 |
| P5 缺省 baseline 不适用本仓 | `git merge-base origin/issue-3340 origin/main` = **`e45753bd2`**（`origin/main`=`ca5b8ccd2`，落后 develop **304** 提交）；claim base = `git merge-base origin/issue-3340 origin/develop` = **`592883227`** | 必须显式 `--baseline 592883227`（D11） |
| 上游预算 Issue 已存在 | `gh issue view 455 --repo HiJohns/opencode` → OPEN `[Follow-up of #453] 波次单包预算应消费仓库 gate 预算而非固定常量` | R4 的 `UPSTREAM_ISSUE_EXISTS` 依赖此单 |
| 波次单包预算口径 | `HiJohns/opencode` `scripts/gate-wave.sh`（`GATE_WAVE_P4_TIMEOUT` 默认 600）+ `docs/ops/gate-wave-budget.md`（§1 事实表 + §5 机器块 `slowest_pkg_samples_now`） | 只做评估 + 上游 Issue，不改上游代码（D4） |
| 既有实现已落分支 | `origin/issue-3340`：`4423a8764`（隔离/分片/自测/文档/runner）、`830cf5cae`（自测扫描 fixture 目录）、`6a6a0c500`（串行失败集合落盘）、`4e34daeed`（plan 快照 + escalation） | Rev 3 只调整**判据形态**与两个默认值，不重写隔离模型 |

## 1. 变更设计

### 1.1 目标映射

| Issue 目标 | 本单交付 | 证据行 |
|---|---|---|
| 1. 按 worker 隔离的测试库生命周期，使 handlers 包内可安全并发 | **worker = 测试进程（分片）**：每 worker 一个独立 clone 库（`<base>` / `<base>_w<k>`），模板克隆在同一 advisory-lock 段内串行（修 `EnsureTemplate`/`CloneTemplate` 锁断点） | R2、R3 |
| 2. gate 并行度从 `-p 1` 切到实测安全取值（含 handlers 包内并行开关） | `scripts/gate.sh` 的 `GATE_HANDLERS_SHARDS` + 分片执行/聚合；串行路径（`=1`）命令逐字不变；**安全判据 = 失败集合与非并行基线一致**（Issues body 原文） | R1、R2、R3、R4 |
| 3. 评估 gate-wave 单包预算与运行时解耦 | 文档评估小节 + 漂移快照改可复现命令 + 上游 Issue `HiJohns/opencode#455` | R4 |

### 1.2 隔离模型（worker = 测试进程）

- **并发单位**：一个 handler 测试进程（`go test ./handlers -run <shard-regex>`）。进程内仍串行（不改任何用例、不引入 `t.Parallel`）。
- **N（worker 数）**：`GATE_HANDLERS_SHARDS`；有效值 `N_eff = min(requested, nproc, MemAvailable / GATE_SHARD_MIN_MEM_MB)`。`N_eff < requested` → `WARN:HANDLERS_SHARDS_CLAMPED requested= effective= mem_available_mb= nproc=`（fail-safe，不静默降级）；`N_eff < 1` 取 1。
- **M（进程内并行度）**：1（不设 `-parallel`）。有效并发测试进程数 = N（handlers）+ `GATE_GO_PARALLEL`（非 handlers，默认 1，D3）。
- **命名 / 清理 / 模板复用**：与 Rev 2 相同（worker 0 沿用现有库名；`k>0` → `<base>_w<k>`；各自 `TestMain` 结束 `DROP … WITH (FORCE)`；`KEEP_TEST_DB=1` 保留；`PrepareRunDatabase(opts, runDB)` 在**同一 maintenance 连接 + 同一 `pg_advisory_lock(7341001)`** 内 ensure+clone）。

### 1.3 代码变更

**A. `backend/handlers/main_test.go`**（与 Rev 2 相同）— `TUNELOOP_TEST_WORKER` 后缀（空/`0` → 原库名；正整数 k → `_w<k>`；非法值 FATAL）、`TEST_DB_NAME=` / `TEST_DB_WORKER=` 打印、改用 `testfixtures.PrepareRunDatabase`。

**B. `backend/handlers/testfixtures/template.go`**（与 Rev 2 相同）— 抽 `ensureTemplateOn` / `cloneTemplateOn`，新增 `PrepareRunDatabase`（单锁段），公开包装行为等价。

**C. `scripts/gate.sh`**

1. `GATE_HANDLERS_SHARDS`、`GATE_SHARD_MIN_MEM_MB`（**默认值改为证据派生，见 §1.6**，不再是固定 1200）、`GATE_MEM_AVAILABLE_MB` / `GATE_NPROC` / `GATE_TEST_DIR` / `GO_BIN` / `--selftest`。
2. `shards=1`：`FULL_GATE_CMD` 与今天**逐字相同**，`unset TUNELOOP_TEST_WORKER`。
3. `shards>1`：`go build ./...` → handlers 分片（`TUNELOOP_TEST_WORKER=k go test ./handlers -count=1 -timeout T -v -run '^(A|B|…)$'`，并行启动、各自 `<logdir>/shard-<k>.log`）→ 非 handlers 包 `go test <pkgs> -count=1 -timeout T -p M`（**不注入** worker/test-DB env）。任一分片失败即整体非 0（不吞错）。
4. 证据形态：分片 `-v` 纯文本（**不引入 `-json`**）；每片输出自己的 `ok|FAIL tuneloop-backend/handlers <sec>s` 与 `--- FAIL:` / `panic:` 行，按 k 顺序串接进 `--log`。
5. 分片选择：静态扫描 `^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)`（自然排除 `TestMain`），`LC_ALL=C sort` 后 `i % N` 分配；断言 `Σ分片 = 总数` 且 `重复 = 0`，空分片 → fail-closed。
6. 聚合 token：`GATE_MODE`、`HANDLERS_SHARDS`、`HANDLERS_SHARDS_REQUESTED`、`HANDLERS_SHARDS_DEFAULT`、`HANDLERS_TEST_TOTAL`、`HANDLERS_TESTS_RUN`、`TESTS_RUN_EQ_TOTAL`、`SHARD_COVERAGE_OK`、`SHARD_DUP`、`HANDLERS_FAIL`、`HANDLERS_WALL_SEC`、`SQLSTATE_57P01_COUNT`、`SHARD_CLONE_ERROR`、`SHARD_DB_DISTINCT`、`SHARD_OVERLAP`、`GATE_SHARD_MIN_MEM_MB`。
7. `--print` 保留既有 `FULL_GATE_CMD` / `GATE_PARALLEL` / `GATE_TIMEOUT` / `TEST_DB_TARGET`（`FULL_GATE_CMD` 始终是串行字面量），新增 `GATE_MODE` / `HANDLERS_SHARDS_REQUESTED` / `HANDLERS_SHARDS_DEFAULT` / `HANDLERS_SHARDS` / `HANDLERS_TEST_TOTAL` / `GATE_SHARD_MIN_MEM_MB`。
8. `--selftest`（离线、fake `GO_BIN` + fixture 目录）**8 例不变**，另加 1 例「失败集合解析」→ 共 **9 例**：新增 case 9 断言「`--- FAIL:` 行能被解析成失败名集合，子测试（缩进）不计入」，为差分口径提供离线红绿（`SELFTEST_FAILSET_PARSE=1`）。

**D. `scripts/verify-3340.sh`（证据 runner，Rev 3 改动集中在此）**

1. `failset()`：从日志抽顶级失败名集合 —— `grep -E '^--- FAIL: ' | sed -E 's/^--- FAIL: ([^ ]+).*/\1/' | LC_ALL=C sort -u`（缩进子测试 `    --- FAIL:` 天然不匹配），并落盘 `raw/<tag>-fails.txt`。
2. `handler_failset()`：与静态用例名集合取交集（`comm -12`）→ 排除非 handlers 包的偶发失败，落盘 `raw/<tag>-handlers-fails.txt`。
3. `R1`：串行 gate 用 `/usr/bin/time -v` 包裹（取 `Maximum resident set size (kbytes)` → `SERIAL_PEAK_RSS_MB`）；`rc != 0` 不再直接判红，改为要求 `SERIAL_FAILSET_PARSE_OK=1`（`rc != 0` 但解析不到失败名 → 判红）；`SERIAL_FAIL_COUNT` / `SERIAL_HANDLERS_FAIL_COUNT` 为 derived。
4. `R2`：`SHARDED_FAILDIFF` = `comm -3 raw/serial-handlers-fails.txt raw/r2-handlers-fails.txt | wc -l`；`SHARD_MEM_MIN_MB` = `ceil(SERIAL_PEAK_RSS_MB × 1.25 / 50) × 50`（下限 300），导出 `GATE_SHARD_MIN_MEM_MB` 后再跑分片；内存等待有界（`GATE_SHARD_MEM_WAIT_SEC`，默认 900）并记录 `MEM_AVAILABLE_MB` / `MEM_BELOW_MIN`。
5. `R3`：`ROUND2_FAILDIFF` = R2 vs R3 的 handlers 失败集差分；`STABILITY_TWO_ROUNDS` 按新派生规则（§Assertions）。
6. `R4`：新增文档锚点（`DOC_FAILSET_POLICY`）、内存默认值派生一致性（`GATE_SHARD_MIN_MEM_MB` / `GATE_MEM_DEFAULT_MATCHES_EVIDENCE`）、IAM follow-up Issue 存在性（`IAM_GAP_ISSUE_EXISTS`）；`GATE_DEFAULT_MATCHES_EVIDENCE` 改用 `SHARDED_FAILDIFF`。

**E. 文档**

1. `docs/ops/test-db-lifecycle.md`（中文）：保留 Rev 2 的「按 worker 隔离（#3340）」小节，新增「**失败集合差分口径**」子节（为什么不是零失败、差分算法、`raw/` 产物、与 P5 的分工）与「**每 worker 内存下限的派生**」子节（`SERIAL_PEAK_RSS_MB` → 公式 → 默认值），并把「排障」表 `分片方案暂缓（#2341 Out of Scope）` 指向本小节。
2. `docs/en/ops/test-db-lifecycle.md`：同结构同锚点英文版（双语对等）。
3. `docs/ops/gate-wave-budget.md`：§1 事实表用例数改「可复现命令 + 快照值」；§5 机器块**仅**更新 `slowest_pkg_samples_now` 数值 + 新增 `slowest_pkg_samples_cmd`（评论 #4 约束：其余键逐字不动）；新增「预算与运行时解耦评估（#3340）」小节引用 `HiJohns/opencode#455`。

### 1.4 为什么是「进程 worker」而不是 `t.Parallel`（评估结论，写入文档）

| 障碍 | 事实（可复现） | 对 `t.Parallel` 的影响 |
|---|---|---|
| DB 句柄是进程级全局单例 | `SetDB`/`GetDB` 直读 `var dbInstance *gorm.DB`；handlers 侧 **837** 处 `database.GetDB()` | 并行用例各自 `SetDB` 互相踩；要安全须改成上下文路由 → 触及 837 个生产调用点（远超本单） |
| 每个用例都整库清表 | `SetupTestDB`/`ResetTestDB` 对 `public` 全表 `TRUNCATE`；**681** 个调用点 | 进程内并行仍共享同一库 → 需逐用例分类「可并行/需独占」，426 个测试文件人工分级不可控 |
| 个别用例改进程级 cwd | `backend/handlers/migrate_banner_webp_test.go`（`os.Chdir(t.TempDir())`） | 进程内并行互相踩 cwd；进程隔离天然无此问题 |
| 收益上限 | 2 vCPU；handlers 800–961s | 进程分片与 `t.Parallel` 理论上限相同（≈2×），且无同进程 GC/全局锁竞争 |

结论：本单交付**按 worker 隔离的库生命周期**，并发单位是测试进程；`t.Parallel` 需先把 `database.GetDB()` 改成上下文路由，属独立 Issue（Out of Scope）。

### 1.5 失败集合差分（替代「零失败」）

- **为什么改**：本节点缺 IAM（`:5561` 未监听、`BEACONIAM_INTERNAL_URL` 空）→ 9 条 handlers 用例在**任何**模式下恒红；Issue body 的目标 2 原文即「失败集合与非并行基线一致」，差分是**唯一可执行**且不掩盖并发行风险的判据。
- **算法**：`failset` = 顶级 `^--- FAIL: <Name>` 的名字集合（子测试不计）；`handler failset` = `failset ∩ handlers 静态用例名`；`SHARDED_FAILDIFF` = 串行 handler failset 与分片 handler failset 的 `comm -3` 行数（双向都要为空）。
- **不引入白名单**：串行侧「新失败」由 `pre-ready P5`（HEAD 失败集 ⊆ `--baseline 592883227` 失败集）独立拦截；若本单把串行侧搞红，P5 必红（`fail P5 "full gate has NEW failures vs …"`）。
- **环境自愈友好**：若之后 IAM 就绪（9 条转绿）→ 串行 failset 自然收缩为 0，`SHARDED_FAILDIFF` 仍为 0 → 两种环境都能绿，无需改计划。
- **非 handlers 包**：分片模式下仍 `-p 1`、不注入 worker env → 其失败与串行结构性一致；不纳入 `SHARDED_FAILDIFF`（避免把 middleware 的负载偶发计入判红），由 P5 兜底。

### 1.6 每 worker 内存下限的派生（替代固定 1200MB）

- **测量**：R1 用 `/usr/bin/time -v` 包裹串行 gate，解析 `Maximum resident set size (kbytes)` → `SERIAL_PEAK_RSS_MB`（进程树最大单进程峰值 ≈ handlers 测试二进制峰值）。
- **派生规则**：`GATE_SHARD_MIN_MEM_MB = max(300, ceil(SERIAL_PEAK_RSS_MB × 1.25 / 50) × 50)`；`/work` 依据 R1 实测写入 `scripts/gate.sh` 默认值，R4 用同一公式校验（`GATE_MEM_DEFAULT_MATCHES_EVIDENCE=1`）。
- **准入**：R2/R3 由 R1 值算出 `SHARD_MEM_MIN_MB` 并导出 `GATE_SHARD_MIN_MEM_MB`；runner 等待 `MemAvailable ≥ 2 × SHARD_MEM_MIN_MB`（每 15s 轮询，上限 `GATE_SHARD_MEM_WAIT_SEC`=900s），超时仍不足则**继续运行**并记录 `MEM_BELOW_MIN=1` + `MEM_AVAILABLE_MB`；**不降级为 1 分片**（`HANDLERS_SHARDS=2` 仍为常量断言）。
- **正确性不依赖该启发式**：内存不足会表现为 `SQLSTATE 57P01` / `panic` / 新失败 / 克隆错误 → 这些是**绝对**判红项（不因内存 token 而放宽）。

### 1.7 D2 默认值规则（Rev 3）

`HANDLERS_SHARDS_DEFAULT = 2` 当且仅当同时成立；否则 `1`：

1. `SHARDED_DURATION_SEC ≤ SERIAL_GATE_DURATION_SEC × 0.85`（15% 下限）；
2. `SHARDED_FAILDIFF=0`（含新增失败即判红）；
3. `SHARD_CLONE_ERROR=0`、`SHARD_DB_DISTINCT=2`、`SHARD_OVERLAP=1`、`TESTS_RUN_EQ_TOTAL=1`；
4. `SQLSTATE_57P01_COUNT=0`、`SHARDED_PANIC_COUNT=0`。

未满足 → 默认 1（串行路径），R4 记录实测值；不得为凑默认而调阈值（D2 原约束保留）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 串行基线 + 失败集合落盘 + 选择器/隔离自测 + 每 worker 内存峰值：`GATE_HANDLERS_SHARDS=1` 命令逐字不变、worker 后缀未生效、分片选择负例可检出 | `scripts/gate.sh`、`backend/handlers/main_test.go` | `bash scripts/verify-3340.sh r1` | 干净树；`GATE_HANDLERS_SHARDS=1`；真实 PG（模板克隆）；`--selftest` 离线 fixture；本节点无 IAM（已知红集） | backend（Go test / bash，heavy） | `SELFTEST_CASES_RUN=9`、`SELFTEST_CASES_FAIL=0`、`SELFTEST_DROP_DETECTED=1`、`SELFTEST_DUP_DETECTED=1`、`SELFTEST_EMPTY_DETECTED=1`、`SELFTEST_WORKER_DISTINCT=1`、`SELFTEST_FAIL_PROPAGATED=1`、`SELFTEST_MEM_CLAMPED=1`、`SELFTEST_SERIAL_CMD_UNCHANGED=1`、`SELFTEST_FAILSET_PARSE=1`、`SERIAL_FULL_GATE_CMD_UNCHANGED=1`、`SERIAL_GATE_DURATION_SEC=<n>`、`SERIAL_HANDLERS_SEC=<n>`、`SERIAL_FAIL_COUNT=<n>`（derived）、`SERIAL_HANDLERS_FAIL_COUNT=<n>`（derived）、`SERIAL_PANIC_COUNT=0`、`SERIAL_SQLSTATE_57P01=0`、`SERIAL_PEAK_RSS_MB=<n>`、`SERIAL_FAILSET_PARSE_OK=1`、`SERIAL_WORKER_SUFFIX_ABSENT=1` | `docs/evidence/3340/R1-serial-and-selftest.txt` |
| R2 分片第 1 轮：每 worker 独立库、模板克隆无竞态、用例零丢失（实跑 == 静态扫描，且不低于 1420 下界）、**失败集合与非并行基线一致**、有效并发成立、内存下限按 R1 实测派生 | `scripts/gate.sh`、`backend/handlers/testfixtures/template.go` | `bash scripts/verify-3340.sh r2` | 干净树；`GATE_HANDLERS_SHARDS=2`；`GATE_SHARD_MIN_MEM_MB` 由 R1 峰值派生；两分片同时启动 | backend（Go test，heavy） | `HANDLERS_SHARDS=2`、`HANDLERS_TEST_TOTAL=<n>`、`HANDLERS_TESTS_RUN=<n>`、`TESTS_RUN_EQ_TOTAL=1`、`HANDLERS_TEST_TOTAL_MIN=1420`、`SHARD_COVERAGE_OK=1`、`SHARD_DUP=0`、`SHARD_DB_DISTINCT=2`、`SHARD_OVERLAP=1`、`SHARD_CLONE_ERROR=0`、`SQLSTATE_57P01_COUNT=0`、`HANDLERS_FAIL=<n>`（derived）、`SHARDED_FAIL_COUNT=<n>`（derived）、`SHARDED_FAILDIFF=0`、`SHARDED_PANIC_COUNT=0`、`SHARD_MEM_MIN_MB=<n>`、`MEM_AVAILABLE_MB=<n>`、`SHARDED_DURATION_SEC=<n>`、`SPEEDUP_PCT=<n>` | `docs/evidence/3340/R2-shard-round1.txt` |
| R3 分片第 2 轮：连续稳定性（两轮 handlers 失败集合差分 0、无 57P01、无 panic、两库互异） | `scripts/gate.sh` | `bash scripts/verify-3340.sh r3` | 与 R2 同 commit、同 env | backend（Go test，heavy） | `ROUND2_DURATION_SEC=<n>`、`ROUND2_FAIL_COUNT=<n>`（derived）、`ROUND2_FAILDIFF=0`、`ROUND2_SQLSTATE_57P01=0`、`ROUND2_PANIC_COUNT=0`、`ROUND2_SHARD_DB_DISTINCT=2`、`STABILITY_TWO_ROUNDS=1` | `docs/evidence/3340/R3-shard-round2.txt` |
| R4 文档口径（含差分口径与内存派生）+ 默认值一致性 + gate-wave 预算评估 + IAM follow-up 落地（中英双语） | `docs/ops/test-db-lifecycle.md`、`docs/en/ops/test-db-lifecycle.md`、`docs/ops/gate-wave-budget.md` | `bash scripts/verify-3340.sh r4` | 文档/默认值/两个上游 Issue 已落地 | 仓库文档 + `gh` 只读查询 | `DOC_WORKER_SECTION=1`、`DOC_N_M_RELATION=1`、`DOC_TPL_LOCK=1`、`DOC_ROLLBACK=1`、`DOC_NOT_PARALLEL_RATIONALE=1`、`DOC_WAVE_BUDGET=1`、`DOC_EN_PARITY=1`、`DOC_BUDGET_DECOUPLE=1`、`DOC_BUDGET_SNAPSHOT_MATCH=1`、`DOC_FAILSET_POLICY=1`、`GATE_DEFAULT_MATCHES_EVIDENCE=1`、`GATE_SHARDS_DEFAULT=<n>`、`GATE_SHARD_MIN_MEM_MB=<n>`、`GATE_MEM_DEFAULT_MATCHES_EVIDENCE=1`、`UPSTREAM_ISSUE_EXISTS=1`、`IAM_GAP_ISSUE_EXISTS=1` | `docs/evidence/3340/R4-docs-and-budget.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 PG 测试库（`tuneloop_test*` 白名单，模板克隆）；`GATE_HANDLERS_SHARDS=1`；`--selftest` 的 9 个离线 fixture（fake `GO_BIN` + fixture 测试目录）；本节点无 IAM → 已知红集 | `bash scripts/gate.sh --selftest` + `bash scripts/gate.sh --print` + `bash scripts/gate.sh --log …`；`TUNELOOP_TEST_DB=tuneloop_test_3340 TUNELOOP_TEST_WORKER={空,0,1}` 下的 `go test ./handlers -run '^TestDatabaseIsolation$'` | `docs/evidence/3340/R1-serial-and-selftest.txt`（provenance + token + `RESULT:`）+ `docs/evidence/3340/raw/serial-fails.txt` + `docs/evidence/3340/raw/serial-handlers-fails.txt` |
| R2 | 同一测试库命名空间；`GATE_HANDLERS_SHARDS=2`（两进程同时进 `TestMain`）；`GATE_SHARD_MIN_MEM_MB` 由 R1 峰值派生；静态用例数由当轮扫描决定（`<n>`），下界 1420 | `bash scripts/gate.sh --log …`（内部：分片执行 + 聚合） | `docs/evidence/3340/R2-shard-round1.txt` + `docs/evidence/3340/raw/r2-fails.txt` |
| R3 | 同 R2 的 commit/env，第二次运行 | 同 R2 | `docs/evidence/3340/R3-shard-round2.txt` + `docs/evidence/3340/raw/r3-fails.txt` |
| R4 | 三份文档真身 + `scripts/gate.sh` 默认值 + `HiJohns/opencode#455` + IAM follow-up Issue | `grep -n` 锚点计数 + `bash scripts/gate.sh --print` + `gh issue view` | `docs/evidence/3340/R4-docs-and-budget.txt` |

### Assertions

- **headers**：四条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3340`）。
- **row count**：R1 的 selftest 汇总恰 9 行 `SELFTEST_CASE_*`；R4 的文档锚点每个恰 1 次命中（中英各一份，锚点按语言分别命中）。
- **ID set**：R1 为 `{SELFTEST_CASES_RUN, SELFTEST_CASES_FAIL, SELFTEST_DROP_DETECTED, SELFTEST_DUP_DETECTED, SELFTEST_EMPTY_DETECTED, SELFTEST_WORKER_DISTINCT, SELFTEST_FAIL_PROPAGATED, SELFTEST_MEM_CLAMPED, SELFTEST_SERIAL_CMD_UNCHANGED, SELFTEST_FAILSET_PARSE, SERIAL_FULL_GATE_CMD_UNCHANGED, SERIAL_GATE_DURATION_SEC, SERIAL_HANDLERS_SEC, SERIAL_FAIL_COUNT, SERIAL_HANDLERS_FAIL_COUNT, SERIAL_PANIC_COUNT, SERIAL_SQLSTATE_57P01, SERIAL_PEAK_RSS_MB, SERIAL_FAILSET_PARSE_OK, SERIAL_WORKER_SUFFIX_ABSENT}`；R2 为 `{HANDLERS_SHARDS, HANDLERS_TEST_TOTAL, HANDLERS_TESTS_RUN, TESTS_RUN_EQ_TOTAL, HANDLERS_TEST_TOTAL_MIN, SHARD_COVERAGE_OK, SHARD_DUP, SHARD_DB_DISTINCT, SHARD_OVERLAP, SHARD_CLONE_ERROR, SQLSTATE_57P01_COUNT, HANDLERS_FAIL, SHARDED_FAIL_COUNT, SHARDED_FAILDIFF, SHARDED_PANIC_COUNT, SHARD_MEM_MIN_MB, MEM_AVAILABLE_MB, SHARDED_DURATION_SEC, SPEEDUP_PCT}`；R3 为 `{ROUND2_DURATION_SEC, ROUND2_FAIL_COUNT, ROUND2_FAILDIFF, ROUND2_SQLSTATE_57P01, ROUND2_PANIC_COUNT, ROUND2_SHARD_DB_DISTINCT, STABILITY_TWO_ROUNDS}`；R4 为 `{DOC_WORKER_SECTION, DOC_N_M_RELATION, DOC_TPL_LOCK, DOC_ROLLBACK, DOC_NOT_PARALLEL_RATIONALE, DOC_WAVE_BUDGET, DOC_EN_PARITY, DOC_BUDGET_DECOUPLE, DOC_BUDGET_SNAPSHOT_MATCH, DOC_FAILSET_POLICY, GATE_DEFAULT_MATCHES_EVIDENCE, GATE_SHARDS_DEFAULT, GATE_SHARD_MIN_MEM_MB, GATE_MEM_DEFAULT_MATCHES_EVIDENCE, UPSTREAM_ISSUE_EXISTS, IAM_GAP_ISSUE_EXISTS}`；不得出现计划外 token。
- **derived values**：`SERIAL_FAIL_COUNT` / `SERIAL_HANDLERS_FAIL_COUNT` / `HANDLERS_FAIL` / `SHARDED_FAIL_COUNT` / `ROUND2_FAIL_COUNT` / `SERIAL_PEAK_RSS_MB` / `SHARD_MEM_MIN_MB` / `MEM_AVAILABLE_MB` / `SHARDED_DURATION_SEC` / `SPEEDUP_PCT` / `GATE_SHARDS_DEFAULT` / `GATE_SHARD_MIN_MEM_MB` 为实测非负整数，只报告不逐字校验；`HANDLERS_TEST_TOTAL` / `HANDLERS_TESTS_RUN` 必须相等（`TESTS_RUN_EQ_TOTAL=1`，由 runner 独立复算，不采信 gate 自报）；`HANDLERS_TEST_TOTAL_MIN` 为常量 1420，低于即置 0 判红；`SHARDED_FAILDIFF = |comm -3 串行handler失败集 分片handler失败集|`；`ROUND2_FAILDIFF = |comm -3 R2handler失败集 R3handler失败集|`；`SPEEDUP_PCT = round((SERIAL_GATE_DURATION_SEC - SHARDED_DURATION_SEC) × 100 / SERIAL_GATE_DURATION_SEC)`；`STABILITY_TWO_ROUNDS = 1` 当且仅当 `SHARDED_FAILDIFF=0`、`ROUND2_FAILDIFF=0`、`SQLSTATE_57P01_COUNT=0`、`ROUND2_SQLSTATE_57P01=0`、`SHARDED_PANIC_COUNT=0`、`ROUND2_PANIC_COUNT=0`、`SHARD_DB_DISTINCT=2`、`ROUND2_SHARD_DB_DISTINCT=2` 同时成立；`GATE_MEM_DEFAULT_MATCHES_EVIDENCE = 1` 当且仅当 `GATE_SHARD_MIN_MEM_MB == max(300, ceil(SERIAL_PEAK_RSS_MB × 1.25 / 50) × 50)` 且该值 ≥ R2 实测 `SHARD_MEM_MIN_MB`；`DOC_BUDGET_SNAPSHOT_MATCH = 1` 当且仅当预算文档 `slowest_pkg_samples_now` 字面值 == R2 的 `HANDLERS_TEST_TOTAL`。
- **provenance**：四条产物均在**包含本单实现**的干净树提交上生成（`dirty=false`），且该提交是最终 HEAD 的祖先；`GATE_SHARDS_DEFAULT` / `GATE_SHARD_MIN_MEM_MB` 默认常量允许在 R1/R2/R3 之后依据实测调整（R1–R3 一律显式传 env，不受默认值影响），调整后**必须重跑 R4**（静态）与 P5。
- **negative**：selftest 负例必须**由实现自己检出**（`*_DETECTED=1` / `SELFTEST_FAILSET_PARSE=1`）；若把 worker 后缀去掉 → `SHARD_DB_DISTINCT=1`（判红）；若去掉克隆锁 → `SHARD_CLONE_ERROR>0`（判红）；若分片丢用例 → `TESTS_RUN_EQ_TOTAL=0` 或 `SHARD_COVERAGE_OK=0`；若用例被删（低于基线 1420）→ `HANDLERS_TEST_TOTAL_MIN=0`；若两片实际串行 → `SHARD_OVERLAP=0`；若分片引入新失败（互相清表 / 57P01 / 克隆竞态 / 用例语义破坏）→ `SHARDED_FAILDIFF>0`；若两次分片轮次失败集合不一致 → `ROUND2_FAILDIFF>0`；若串行 gate 非 0 却解析不到失败名 → `SERIAL_FAILSET_PARSE_OK=0`；若默认值与派生规则不一致 → `GATE_DEFAULT_MATCHES_EVIDENCE=0` / `GATE_MEM_DEFAULT_MATCHES_EVIDENCE=0`；若文档快照与实测不一致 → `DOC_BUDGET_SNAPSHOT_MATCH=0`；若 IAM follow-up 未建 → `IAM_GAP_ISSUE_EXISTS=0`。**禁止**把 `SERIAL_FAIL_COUNT>0` / `HANDLERS_FAIL>0` 本身当作判红条件（本节点缺 IAM 属既有环境事实，判据是差分 + P5）。

## Evidence Types

| 行 ID | evidence_type | runner | 说明 |
|-------|---------------|--------|------|
| R1 | batch | `scripts/gate-run.sh`（host 锁，已持锁时 `VERIFY_3340_NO_LOCK=1`） | 同一 commit 的串行全量（before 侧）+ 每 worker 峰值；selftest 部分离线 |
| R2 | batch | 同上 | 分片全量第 1 轮（after 侧 + 隔离/覆盖率/并发/差分证据） |
| R3 | batch | 同上 | 分片全量第 2 轮（稳定性） |
| R4 | static | `grep` + `bash scripts/gate.sh --print` + `gh issue view` | 文档锚点（中英）、两个默认值派生、预算快照、上游 + IAM follow-up Issue |

## Input Truth & Tool Preflight

- **Source of truth**：① 运行时基线 = `docs/evidence/batch/2026-11-26-B/full-gate.log`（973s / handlers 800s）+ 评论 #5 实测（1023s / 961s）；② 库生命周期 = `backend/handlers/main_test.go` + `backend/handlers/testfixtures/{db.go,template.go}` + `docs/ops/test-db-lifecycle.md`；③ 并行度单一来源 = `scripts/gate.sh`；④ 用例清单 = `backend/handlers/*_test.go` 的 `^func (Test…)\(t \*testing\.T\)` 静态扫描（排除 `TestMain`，不写死数字）；⑤ 波次预算 = `HiJohns/opencode` `scripts/gate-wave.sh` + `docs/ops/gate-wave-budget.md`；⑥ 下游解析契约 = `scripts/gate.sh` 预算汇总 + `scripts/batch-gate.sh`；⑦ 失败归因 = 评论 #5 证据 1–3（claim base `592883227` 干净树复现 + `services/iam.go` 的 URL 空值）。
- **差异核对**：开工先 `git fetch origin --prune`；确认 `scripts/gate.sh` 仍只有一处 `PARALLEL`、`template.go` 的 `EnsureTemplate` 仍只锁 ensure、`CloneTemplate` 仍无锁；确认 `git merge-base origin/issue-3340 origin/develop` == `592883227`（否则 P5 `--baseline` 取值需按新 claim base 调整，记 Work Summary）。若他人已加克隆锁/已引入分片 → 按 `plan_gap` 回 Architect。
- **损坏输入拒绝**：测试库不可达 → 用例/门禁非 0（禁 `TUNELOOP_TEST_ALLOW_SKIP`，runner 必须 `unset`）；分片静态用例数为 0、任一分片为空、`Σ分片 ≠ 总数` 或 `HANDLERS_TESTS_RUN ≠ HANDLERS_TEST_TOTAL` → 判红；串行/分片日志解析不到 `=== RUN` → `TESTS_RUN_EQ_TOTAL=0`；串行 gate 非 0 且解析不到失败名 → `SERIAL_FAILSET_PARSE_OK=0`；`/usr/bin/time` 缺失或峰值解析不到 → `SERIAL_PEAK_RSS_MB=0`（R4 派生校验随之判红）；`--selftest` 任一例失败 → R1 判红；**内存不足时不得降级为 1 分片充数**（`HANDLERS_SHARDS=2` 是常量断言）。
- **工具预检**：写 runner 前 `bash scripts/contract-tokens.sh --plan docs/evidence/3340/plan.md --checklist` 与 `--lint-plan`；`bash scripts/gate.sh --selftest` 必须离线通过（无 DB 依赖）；`command -v /usr/bin/time` 必须存在。
- **库保护**：只允许 `tuneloop_test*` 命名空间（白名单兜底）；**不得**对 `tuneloop`（dev）库执行 `DROP`/`TRUNCATE`；分片库名必须是 `<base>` / `<base>_w<k>`。
- **重命令**：全量 gate / 测试经 `scripts/gate-run.sh` 或 `scripts/heavy-run.sh`（host 锁）；已持锁时 `VERIFY_3340_NO_LOCK=1`；不得直跑无锁。
- **下游解析回归**：改完 `gate.sh` 后必须用 `--print` 与一次真实运行确认 `SLOWEST_PKG` / `BUDGET_OK` 仍非 `none`，`bash scripts/batch-gate.sh --dry-run` 不改命令即兼容。
- **P5 基线**：pre-ready 必须显式 `--baseline 592883227`（D11）；缺省 `merge-base HEAD origin/main`=`e45753bd2` 属旧发布树，会让 P5 产生与本单无关的红。
- **核心文档一致性**：`AGENTS.md` 的 Core Documents 清单与本单无交集；`docs/ops/test-db-lifecycle.md` / `docs/ops/gate-wave-budget.md` 非 Core → **不触发** `[Core Update Required]`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 并发单位锁定为**测试进程（worker=shard）**，不引入 `t.Parallel` | Architect | 837 处 `database.GetDB()` 全局单例 + 681 处整库清表 + 用例级 `os.Chdir`；2 vCPU 下两者上限相同（§1.4） | 若审计坚持 `t.Parallel`：记 `plan_delta:` 回 Architect 另立 Issue |
| D2 `HANDLERS_SHARDS_DEFAULT` 由**实测规则**决定（§1.7：15% 墙钟 + `SHARDED_FAILDIFF=0` + 隔离/覆盖/57P01/panic 全绿 → 2，否则 1） | Architect | AC 要求「实测安全的取值」；15% 为「收益大于复杂度」下限；2 是 nproc 上限 | 若落在 85–95%：仍取 1，R4/Work Summary 记录实测，不得调阈值凑默认 |
| D2b 用例规模**不得**作为契约常量：`HANDLERS_TEST_TOTAL`/`HANDLERS_TESTS_RUN` 用 derived，只由 `TESTS_RUN_EQ_TOTAL` + `HANDLERS_TEST_TOTAL_MIN=1420` 约束 | Architect | 实测漂移 1419→1432→1434；写死常量必然反复 `plan_gap` | 若审计要求具体数字：写进 Work Summary，不进期望值列 |
| D3 `GATE_GO_PARALLEL` 保持 1 | Architect | 非 handlers 合计 ≈22s；`services`/`database` 仍共用 base 库 | 若分片后非 handlers 占比 >20% → 另立「按包隔离库」Issue |
| D4 gate-wave 单包预算只做**评估 + 上游 Issue**（`HiJohns/opencode#455`），不改上游代码 | Architect | 跨仓改动需独立 Issue/评审 | 上游 Issue 查不到 → `IAM_GAP_ISSUE_EXISTS` 类同归为 0 判红，按 `tool_gap` 转 `needs-owner`，不得静默跳过 |
| D5 噪声与阈值：墙钟 ±5%（纯观测差异）；失败集合差分必须为 0；偶发用例的处置 = **同 commit 单独复跑 + 记录**，不得改期望值 | Architect | 两轮独立 batch 样本差 4%；middleware 2 例只在负载下偶发（评论 #5 证据 3） | 若差分非 0：先落 `raw/` 失败集合差异，判定是否新失败；新失败 → 修复后重跑，**禁止**把差分写成 PASS |
| D6 语义权威：纯测试基础设施改造，`historical_baseline` / `target_semantics` 均不适用 | Architect | 不涉及产品语义 | 若审计要求标注 → 记 `historical_baseline` |
| D7 选择器未识别标签 `test-infra` / `perf` | Architect | `WARN:CHECK_UNKNOWN_TAG` 必须显式记录，其要求由 AGENTS.md 硬规则承载 | 后续注册即按新模块补读，不追溯本单 |
| D8 证据形态：分片进程 `-v` 纯文本，禁 `-json` | Architect | `batch-gate` / `gate.sh` / `gate-wave` 依赖纯文本 `ok|FAIL` / `--- FAIL:` / `panic:` | 日志体积不可接受 → 记 `plan_delta:` 回 Architect（需同时改下游） |
| D9 **失败判据 = 同 commit 串行 vs 分片失败集合差分**（`SHARDED_FAILDIFF=0` / `ROUND2_FAILDIFF=0`），不是「绝对零失败」 | Architect | Issue body 目标 2 原文「失败集合与非并行基线一致」；本节点缺 IAM 使 9 条 handlers 恒红（评论 #5 证据 1–2）；`--baseline` P5 已能拦串行侧新失败 | 若审计要求「绿全量」：需先 provisioning IAM（Owner 授权，红线）+ 再跑，改判据需新 Issue；**禁止**在白名单里塞用例来伪造零失败 |
| D10 每 worker 内存下限**证据派生**（`SERIAL_PEAK_RSS_MB × 1.25`，下限 300）；内存准入 = 有界等待 + 记录 + 结果类 token fail-closed，不再 `exit 2` 否决 | Architect | 实测 `MemAvailable`=1776MB < 旧硬门槛 2400MB → 旧规则在本节点恒不可满足（评论 #5 未覆盖但同属 fixture_mismatch）；正确性由 57P01/panic/差分/克隆错误兜底 | 若内存压力导致 OOM/新失败 → 记录 `MEM_BELOW_MIN`，提升等待或释放资源后重跑；**不得**降成 1 分片充数 |
| D11 pre-ready 必须显式 `--baseline 592883227` | Architect | `git merge-base origin/issue-3340 origin/main`=`e45753bd2`，落后 develop 304 提交；P5 缺省基线会拿旧发布树比较 | 若 claim base 变化：按最新 `merge-base origin/issue-3340 origin/develop` 重取并在 Work Summary 记录 |

## Dependencies

无

## Out of Scope

- **不修** 本节点 IAM 测试依赖（`beaconiam@5561` / `BEACONIAM_INTERNAL_URL` / `test-ns` / `test-secret-3340`）：建服务/建库属 Owner 授权红线，另立 follow-up Issue（R4 `IAM_GAP_ISSUE_EXISTS` 断言存在）。
- **不改** `backend/middleware` 的偶发用例（负载敏感属既有问题；本单只做差分记录）。
- **不改** `backend/services/testdb_2949_test.go`、`backend/database/tenant_id_p4_batch1_2643_test.go` 等跨包库名解析（→ 另立「按包隔离测试库」Issue）。
- **不引入** `t.Parallel` / `-parallel`，不改任何用例的语义、期望值、断言、`allTables` 名单。
- **不加失败白名单/跳过名单**：差分由 P5 基线兜底，不用 allowlist 掩盖（D9）。
- **不改** `HiJohns/opencode` 的 `scripts/gate-wave.sh`（只评估 + 引用 `#455`，D4）。
- **不改** `backend/handlers/testfixtures/db.go` 的清表语义；不改模板库构建、迁移链重放、schema 断言、seed 基线。
- **不做** 测试瘦身/合并用例/`-count` 复用/CI 缓存（#3339 本体与后续 perf Issue）。
- **不把** `scripts/batch-gate.sh` / `scripts/gate-run.sh` / `pre-ready-check.sh` 的解析或判定规则改成 JSON/放宽（D8、验收规则独立性）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3340.sh r1` | `docs/evidence/3340/R1-serial-and-selftest.txt` | `SELFTEST_CASES_RUN=<n>`；`SELFTEST_CASES_FAIL=0`；`SELFTEST_DROP_DETECTED=1`；`SELFTEST_DUP_DETECTED=1`；`SELFTEST_EMPTY_DETECTED=1`；`SELFTEST_WORKER_DISTINCT=1`；`SELFTEST_FAIL_PROPAGATED=1`；`SELFTEST_MEM_CLAMPED=1`；`SELFTEST_SERIAL_CMD_UNCHANGED=1`；`SELFTEST_FAILSET_PARSE=1`；`SERIAL_FULL_GATE_CMD_UNCHANGED=1`；`SERIAL_GATE_DURATION_SEC=<n>`；`SERIAL_HANDLERS_SEC=<n>`；`SERIAL_FAIL_COUNT=<n>`；`SERIAL_HANDLERS_FAIL_COUNT=<n>`；`SERIAL_PANIC_COUNT=0`；`SERIAL_SQLSTATE_57P01=0`；`SERIAL_PEAK_RSS_MB=<n>`；`SERIAL_FAILSET_PARSE_OK=1`；`SERIAL_WORKER_SUFFIX_ABSENT=1` | `SELFTEST_CASES_RUN=9`、`SELFTEST_CASES_FAIL=0`、其余 `SELFTEST_*` 均 = 1；`SERIAL_FULL_GATE_CMD_UNCHANGED=1`（与现行串行字面量逐字相等）；`SERIAL_PANIC_COUNT=0`、`SERIAL_SQLSTATE_57P01=0`、`SERIAL_FAILSET_PARSE_OK=1`；`SERIAL_GATE_DURATION_SEC`/`SERIAL_HANDLERS_SEC`/`SERIAL_PEAK_RSS_MB` 为实测正整数；`SERIAL_FAIL_COUNT`/`SERIAL_HANDLERS_FAIL_COUNT` 为实测非负整数（本节点预期 >0，**不判红**） | 分片选择丢用例 → `SELFTEST_DROP_DETECTED=0`；重复用例 → `DUP_DETECTED=0`；空分片 → `EMPTY_DETECTED=0`；fake `GO_BIN` 忽略 worker → `WORKER_DISTINCT=0`；失败不传播 → `FAIL_PROPAGATED=0`；内存 clamp 缺失 → `MEM_CLAMPED=0`；失败名解析把子测试算进来 → `SELFTEST_FAILSET_PARSE=0`；串行命令被改 → `SERIAL_FULL_GATE_CMD_UNCHANGED=0`；worker 后缀泄漏到串行 → `SERIAL_WORKER_SUFFIX_ABSENT=0`；串行 gate 非 0 但解析不到失败名 → `SERIAL_FAILSET_PARSE_OK=0` | dev |
| R2 | `bash scripts/verify-3340.sh r2` | `docs/evidence/3340/R2-shard-round1.txt` | `HANDLERS_SHARDS=2`；`HANDLERS_TEST_TOTAL=<n>`；`HANDLERS_TESTS_RUN=<n>`；`TESTS_RUN_EQ_TOTAL=1`；`HANDLERS_TEST_TOTAL_MIN=1420`；`SHARD_COVERAGE_OK=1`；`SHARD_DUP=0`；`SHARD_DB_DISTINCT=2`；`SHARD_OVERLAP=1`；`SHARD_CLONE_ERROR=0`；`SQLSTATE_57P01_COUNT=0`；`HANDLERS_FAIL=<n>`；`SHARDED_FAIL_COUNT=<n>`；`SHARDED_FAILDIFF=0`；`SHARDED_PANIC_COUNT=0`；`SHARD_MEM_MIN_MB=<n>`；`MEM_AVAILABLE_MB=<n>`；`SHARDED_DURATION_SEC=<n>`；`SPEEDUP_PCT=<n>` | 常量断言：`HANDLERS_SHARDS=2`、`TESTS_RUN_EQ_TOTAL=1`、`HANDLERS_TEST_TOTAL_MIN=1420`、`SHARD_COVERAGE_OK=1`、`SHARD_DUP=0`、`SHARD_DB_DISTINCT=2`、`SHARD_OVERLAP=1`、`SHARD_CLONE_ERROR=0`、`SQLSTATE_57P01_COUNT=0`、`SHARDED_FAILDIFF=0`、`SHARDED_PANIC_COUNT=0`；derived：`HANDLERS_TEST_TOTAL`/`HANDLERS_TESTS_RUN` 为正整数且相等，`HANDLERS_FAIL`/`SHARDED_FAIL_COUNT`/`SHARD_MEM_MIN_MB`/`MEM_AVAILABLE_MB`/`SHARDED_DURATION_SEC`/`SPEEDUP_PCT` 为实测整数 | 两片共用同一库 → `SHARD_DB_DISTINCT=1`；克隆锁缺失 → `SHARD_CLONE_ERROR>0`；丢用例/空分片 → `SHARD_COVERAGE_OK=0` 或 `TESTS_RUN_EQ_TOTAL=0`；用例被删 → `HANDLERS_TEST_TOTAL_MIN=0`；两片串行 → `SHARD_OVERLAP=0`；**分片引入新失败（互相清表 / 57P01 / 克隆竞态 / 用例语义破坏）→ `SHARDED_FAILDIFF>0`**；panic → `SHARDED_PANIC_COUNT>0`；57P01 → `SQLSTATE_57P01_COUNT>0` | dev |
| R3 | `bash scripts/verify-3340.sh r3` | `docs/evidence/3340/R3-shard-round2.txt` | `ROUND2_DURATION_SEC=<n>`；`ROUND2_FAIL_COUNT=<n>`；`ROUND2_FAILDIFF=0`；`ROUND2_SQLSTATE_57P01=0`；`ROUND2_PANIC_COUNT=0`；`ROUND2_SHARD_DB_DISTINCT=2`；`STABILITY_TWO_ROUNDS=1` | 常量：`ROUND2_FAILDIFF=0`、`ROUND2_SQLSTATE_57P01=0`、`ROUND2_PANIC_COUNT=0`、`ROUND2_SHARD_DB_DISTINCT=2`、`STABILITY_TWO_ROUNDS=1`；derived：`ROUND2_DURATION_SEC`、`ROUND2_FAIL_COUNT` 为非负整数 | 第二轮出现第一轮没有的失败 → `ROUND2_FAILDIFF>0`；57P01/panic → 对应 token 非 0；只跑一轮 → `STABILITY_TWO_ROUNDS=0`；第二轮的库与第一轮相同 → `ROUND2_SHARD_DB_DISTINCT≠2` | dev |
| R4 | `bash scripts/verify-3340.sh r4` | `docs/evidence/3340/R4-docs-and-budget.txt` | `DOC_WORKER_SECTION=1`；`DOC_N_M_RELATION=1`；`DOC_TPL_LOCK=1`；`DOC_ROLLBACK=1`；`DOC_NOT_PARALLEL_RATIONALE=1`；`DOC_WAVE_BUDGET=1`；`DOC_EN_PARITY=1`；`DOC_BUDGET_DECOUPLE=1`；`DOC_BUDGET_SNAPSHOT_MATCH=1`；`DOC_FAILSET_POLICY=1`；`GATE_DEFAULT_MATCHES_EVIDENCE=1`；`GATE_SHARDS_DEFAULT=<n>`；`GATE_SHARD_MIN_MEM_MB=<n>`；`GATE_MEM_DEFAULT_MATCHES_EVIDENCE=1`；`UPSTREAM_ISSUE_EXISTS=1`；`IAM_GAP_ISSUE_EXISTS=1` | 全部 `DOC_*` 与 `*_MATCHES_EVIDENCE` / `*_EXISTS` = 1；`DOC_FAILSET_POLICY` 要求中英两份都出现差分小节锚点与 IAM follow-up Issue 号字面量；`DOC_EN_PARITY` = 中英锚点计数逐项相等；`GATE_DEFAULT_MATCHES_EVIDENCE` = `HANDLERS_SHARDS_DEFAULT` 等于 §1.7 规则在 R1/R2 数据上的结论；`GATE_MEM_DEFAULT_MATCHES_EVIDENCE` = `GATE_SHARD_MIN_MEM_MB` 等于 §1.6 公式且 ≥ R2 的 `SHARD_MEM_MIN_MB`；`GATE_SHARDS_DEFAULT` ∈ {1,2} 且为 derived 整数 | 缺小节 → 对应 `DOC_*` 为 0；英文版缺同步 → `DOC_EN_PARITY=0`；差分口径/IAM 单号未写 → `DOC_FAILSET_POLICY=0`；预算文档未加评估小节 → `DOC_BUDGET_DECOUPLE=0`；快照与实测不一致 → `DOC_BUDGET_SNAPSHOT_MATCH=0`；默认值与规则不一致 → `GATE_DEFAULT_MATCHES_EVIDENCE=0`；内存默认值与公式不一致 → `GATE_MEM_DEFAULT_MATCHES_EVIDENCE=0`；上游/IAM Issue 查不到 → 对应 `*_EXISTS=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3340/R1-serial-and-selftest.txt` | `# build=1.0.<short> # commit=<sha> # dirty=false` |
| `docs/evidence/3340/R2-shard-round1.txt` | 同上 |
| `docs/evidence/3340/R3-shard-round2.txt` | 同上 |
| `docs/evidence/3340/R4-docs-and-budget.txt` | 同上 |

- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$（`build=1.0.<short>`、`commit=fix commit`、`dirty=false`、`rows` 与 R1–R4 一一对应且 `pass=true`）。
- 上表 `<short>` / `<sha>` 是**模板占位**（运行时由 `verify_lib_provenance 3340` 写入实测值）。

## Files（变更文件清单）

实现与文档：

- `backend/handlers/main_test.go`（worker 库名 + `TEST_DB_NAME`/`TEST_DB_WORKER` 打印 + 改用 `PrepareRunDatabase`）
- `backend/handlers/testfixtures/template.go`（`ensureTemplateOn`/`cloneTemplateOn` 抽取 + `PrepareRunDatabase` 单锁段）
- `scripts/gate.sh`（`GATE_HANDLERS_SHARDS` 分片执行/聚合/`--print`/`--selftest`；证据派生的 `GATE_SHARD_MIN_MEM_MB` 默认值；串行路径逐字不变）
- `scripts/verify-3340.sh`（证据 runner：r1–r4 + 失败集合落盘 + 峰值测量 + 内存派生）
- `docs/ops/test-db-lifecycle.md`（「按 worker 隔离（#3340）」+ 失败集合差分口径 + 内存派生 + gate-wave 预算评估）
- `docs/en/ops/test-db-lifecycle.md`（同结构英文版）
- `docs/ops/gate-wave-budget.md`（事实表可复现命令 + 快照；机器块仅改 `slowest_pkg_samples_now` 数值与新增 `slowest_pkg_samples_cmd`；新增「预算与运行时解耦评估（#3340）」）

证据与门禁产物：

- `docs/evidence/3340/plan.md`（本计划快照）
- `docs/evidence/3340/R1-serial-and-selftest.txt`
- `docs/evidence/3340/R2-shard-round1.txt`
- `docs/evidence/3340/R3-shard-round2.txt`
- `docs/evidence/3340/R4-docs-and-budget.txt`
- `docs/evidence/3340/raw/serial-fails.txt`
- `docs/evidence/3340/raw/serial-handlers-fails.txt`
- `docs/evidence/3340/raw/r2-fails.txt`
- `docs/evidence/3340/raw/r3-fails.txt`
- `docs/evidence/3340/evidence.json`
- `docs/evidence/3340/pre-ready-3340.json`

## 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3340 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`；worktree 基于 `origin/develop`（claim base `592883227`）。**开工先重扫用例数并记入 Work Summary**（不得写进期望值）。
1. **Go 侧**：改 `template.go`（抽取 + `PrepareRunDatabase`）与 `main_test.go`（worker 后缀 + 打印 + 改调用）。自检：`cd backend && TUNELOOP_TEST_DB=tuneloop_test_3340 go test ./handlers -run '^TestDatabaseIsolation$' -count=1 -v`（`TEST_DB_NAME=tuneloop_test_3340`、`TEST_DB_WORKER=0`）；`TUNELOOP_TEST_WORKER=1` 同命令（`_w1`）；`TUNELOOP_TEST_WORKER=abc` → FATAL。
2. **gate.sh**：分片执行/聚合 + `--print` + `--selftest`（离线 9 例先跑通）；`GATE_SHARD_MIN_MEM_MB` 默认值先填占位（R1 后按 §1.6 写入），`HANDLERS_SHARDS_DEFAULT` 先按 nproc 取 2（R2 后按 D2 规则定稿）。commit。
3. **R1**：`bash scripts/verify-3340.sh r1`（串行全量 ≈17 min，host 锁；含峰值测量与失败集合落盘）。
4. 依 `SERIAL_PEAK_RSS_MB` 按 §1.6 写入 `GATE_SHARD_MIN_MEM_MB` 默认值 → commit。
5. **R2/R3**：`bash scripts/verify-3340.sh r2`、`r3`（各 ≈10 min；runner 自动等待内存并在 `raw/` 落盘失败集合）。
6. 依 §1.7 用 R2/R3 证据定稿 `HANDLERS_SHARDS_DEFAULT`（2 或 1）→ commit；在 `HiJohns/opencode` 确认/更新 `#455` 引用；**新建 IAM follow-up Issue**（`HiJohns/tuneloop`，`status:todo`，标题 `[Follow-up of #3340] handlers 测试缺本地 IAM 依赖（BEACONIAM_INTERNAL_URL / :5561）`，正文列出 9 条用例 + 复现命令 + 两种可选修法），把单号写进 `docs/ops/test-db-lifecycle.md` 与英文版。
7. **R4**：`bash scripts/verify-3340.sh r4`；写 `docs/evidence/3340/evidence.json`（4 行 `pass=true`，`checks_applied` 含 `light-heavy`/`verification-matrix`/`plan-completeness`）。
8. commit → pre-ready（显式基线，避免旧发布树）：
   `env POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust TUNELOOP_TEST_DB=tuneloop_test_3340 TUNELOOP_DB_SIMPLE_PROTOCOL=1 IAM_NAMESPACE=test-ns IAM_SECRET=test-secret-3340 bash ~/.config/opencode/scripts/pre-ready-check.sh 3340 --baseline 592883227 --full-gate-cmd 'bash scripts/gate.sh' --report docs/evidence/3340/pre-ready-3340.json`（HEAD 分片/串行两轮 ≈10–17 min + 基线串行 ≈17 min）→ `exit 0` 才 `status:ready`。**P5 判据 = HEAD 失败集 ⊆ baseline 失败集**（本节点两侧同为 IAM 红集）。
9. Work Summary 必须报告：当轮静态用例数（`HANDLERS_TEST_TOTAL`）与守恒结论、R1 串行墙钟/handlers 单包/`SERIAL_PEAK_RSS_MB`、`SERIAL_FAIL_COUNT` 与 `SERIAL_HANDLERS_FAIL_COUNT`（并归因：9 IAM + 2 middleware 偶发）、R2/R3 分片墙钟与 `SPEEDUP_PCT`、`SHARDED_FAILDIFF`/`ROUND2_FAILDIFF`、`SHARD_DB_DISTINCT`、`SHARD_CLONE_ERROR`、`SHARD_MEM_MIN_MB`/`MEM_AVAILABLE_MB`、最终两个默认值及其判定过程、gate-wave 预算结论 + `#455`、IAM follow-up 单号、中英文档对齐、P5 基线结论。

> **heavy 成本**：R1 ≈17 min + R2/R3 各 ≈10 min + P5（HEAD 10–17 min + 基线 ≈17 min）≈ **65–70 min host 锁**（按单条重命令取锁，不整批持锁）。

### Workload

- Size: M
- Basis: 3 个实现文件（`main_test.go`、`template.go`、`gate.sh`）+ 1 个 runner（判据形态调整）+ 3 个文档（中文、英文、预算）+ 2 个 follow-up Issue（上游 `#455` 已存在、IAM 新建）；4 条证据行（3 条需真实全量运行）；无 migration / API / DB 契约变更
- Confidence: medium（分片加速比仍依赖 2 vCPU + 单 PG 实例实测；D2 已把「收益 <15% → 默认 1」与回退开关写进计划）

*Model: DeepSeek V4.1 Flash 1017*

