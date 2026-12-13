## Accepted Plan (Rev 3)

Issue: #3339 — [Perf] handlers 包运行时 755s→（估 ≥1215s）且用例 1420：profiling + 按包隔离测试库以恢复包级并行
Checks-Index: v1

Tags: code:go, perf, test-infra

> **selector**（Rev 3 复核，命令与 Rev 2 相同）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,perf,test-infra" --files "backend/handlers/testfixtures/db.go,backend/handlers/testperf_3339_test.go,scripts/verify-3339.sh,docs/ops/test-db-lifecycle.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器仍输出 `WARN:CHECK_UNKNOWN_TAG perf` / `WARN:CHECK_UNKNOWN_TAG test-infra`（两个标签未在 `index.tsv` 注册）→ 见 Decision Lock D7，其要求由 AGENTS.md 既有硬规则承载（后端行为必须带测试、禁止静默吞错、pre-ready gate、证据必须持久化）。
> `WARN:CHECK_CAP dropped=...`（cap=5）同 Rev 2，记为 `SKIP:CHECK_NOT_SELECTED`。`enum-validation` / `import-removal` 经内容判定**不适用**（不新增枚举/状态字符串，不移动或合并文件、不删除 import）→ `SKIP:NOT_APPLICABLE`。
> **light 边界**：本轮只读 `gh` / `git show|log|diff|ls-tree` / `grep` / `sed` / `jq` / `ls` / `sha256sum` / `plan-lint.sh`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。

## Rev 3 变更摘要（plan_gap 补充；实现不变）

来源：本 Issue 的 `## Investigation Packet` 评论（2026-12-12T03:53:57Z，`root_cause: plan_gap`，`plan_sha256: 9ee743192b80bfb66d4e92c563292c6ad15fe5fa900b7a259567a93ff53cffaa`）。触发点是 `pre-ready-check.sh 3339` 的 **P14 artifact provenance** 静态失败（`P14 FAIL provenance mismatch build: artifact=1.0.fe6ab86b6ae5 evidence=1.0.278d2de98e08`），P5 因静态失败被跳过。

Rev 3 **不改任何已落地实现**（`testfixtures/db.go`、`testperf_3339_test.go`、`docs/ops/test-db-lifecycle.md` 一字不动），只改「证据归属口径」与 `scripts/verify-3339.sh` 的 provenance/对账机制：

| # | Rev 2 口径 | Rev 3 口径 | 理由 |
|---|---|---|---|
| 1 | R1 首行锚 base（`FIX_REF=fe6ab86b6`），R2–R4 锚 `278d2de98`，bundle 只记一个 commit | **四条产物首行统一锚「生成提交」G**（`FIX_REF=G`，与 `evidence.json` 的 `build`/`commit` 逐字一致） | 框架侧 `compare_provenance` 只做 build 逐字相等 + commit 前缀相等，**无 ancestor 容忍**；同一 bundle 内混锚在结构上不可满足（packet evidence）。P14 是跨项目防伪门，本单不得削弱 |
| 2 | packet 建议「R2–R4 与 evidence.json 不变」 | R2–R4 与 `evidence.json` **同样重锚到 G** | 若只把 R1 移到 G 而其余仍是 `278d2de98`，P14 依然红；且 `evidence.json.commit` 必须等于 pre-ready 传入的 fix commit（P12）。单一 bundle ⇒ 单一锚点 |
| 3 | R1 合同追加 token `MEASURED_AT_COMMIT=<sha>` | `MEASURED_AT_COMMIT=<40 位 sha>` 只作**正文行**；合同用整数 token 承载可判定性 | `scripts/contract-tokens.sh:134` 只解析 `NAME=[0-9]+`；sha 值无法作为机器 token。信息不丢失：正文保留 sha，另加整数 token 断言其与缓存、与「未优化实现」一致 |
| 4 | 无「基线确实是未优化实现」的断言 | R1 新增 `BASE_MEASURED_AT_MATCH=1` / `BASE_PREDATES_OPTIMISATION=1` / `MEASURED_AT_COMMIT_IS_ANCESTOR=1` | P14 把首行统一到 fix 侧后，单看首行会误读「R1 在 fix 树上测得」。这三个 token 把 packet 的 negative 变成机器判定：基线 sha == 缓存记录，且该 sha 的 `db.go` **不含** `information_schema`（= 未优化实现） |
| 5 | 每行各自调用 `verify_lib_provenance`（R1 用 `FIX_REF=<base>`） | 启动时**只算一次** provenance 并复用；`dirty` 不是 `false` 时直接 `exit 2`（fail-closed）；driver 末尾统一对账，一次调用即可让四行全部 `RESULT: PASS` | 若每行各算一次，第 1 行写出后其余行的 `dirty` 立刻变 `true`（`verify-lib.sh` 的 dirty 统计不含 untracked，但含已跟踪产物），永远拿不到 `dirty=false`；一次算 + 尾部对账同时解决「重渲染收敛」 |
| 6 | pre-ready 未显式指定 fix commit | pre-ready **显式** `--fix-commit <G>` | P12 要求 `evidence.commit` == 最新 fix commit；无 `^fix(issue-3339)` 提交时框架回退 `git log --grep issue-3339 -1`，会命中 merge/docs 提交，导致与产物首行再次错位 |
| 7 | `evidence.json` 记 `278d2de98`、`plan_sha256` = Rev 2 | `evidence.json` 记 `G` + Rev 3 的 `plan_sha256` | 与单锚点、与 Rev 3 计划快照保持一致 |

**影响面**：Verification Matrix R1 行 / G0 `### Assertions` 的 provenance 条目 / Evidence Contract R1 行 / Decision Lock（新增 D11、D12）/ 执行顺序 / `scripts/verify-3339.sh` 的 provenance 与对账 / R1 artifact 与 `evidence.json` 的 R1 `assert`·`actual`。**不改**：`db.go` 实现、`testperf_3339_test.go`、`docs/ops/test-db-lifecycle.md`、R2–R4 的 token 集合与数值、任何用例断言。

## 0. 事实口径（只读核对；Rev 3 复核 `origin/develop` @ `592883227`、`origin/issue-3339` @ `4b8071055`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| handlers 单包运行时 ≈ **800s**，是整轮 gate 的绝对主体 | `docs/evidence/batch/2026-11-26-B/full-gate.log`（commit `9ab8b0234`，命令 `go test ./... -count=1 -timeout 20m -p 2`）：`ok tuneloop-backend/handlers 800.107s`、`services 17.048s`、`database 3.858s` | 本单主战场就是 handlers；包级并行收益上限 = 非 handlers 之和 |
| 历史同口径读数 | `docs/evidence/batch/drift-backfill-1128/full-gate.log`：`handlers 769.326s`、`services 12.288s`、`database 2.325s` | 两轮独立样本 → 800s±4%，可作基线区间 |
| 用例规模 | `git grep -h '^func Test' origin/issue-3339 -- 'backend/handlers/*_test.go' \| wc -l` → **1423**（Rev 2 记录：`586ce4095` 1420、`origin/develop` 1433） | Issue 正文的 1420 是 2026-12-12 的量级口径 |
| per-test 重置调用点 | `grep -rn 'SetupTestDB(' backend/handlers/*_test.go \| wc -l` → **654**，命中 **299** 个文件 | 每个调用点一次「建表探测 + 清表 + seed」 |
| per-test 重置实现（热点） | `backend/handlers/testfixtures/db.go`（`allExpectedTablesExist` 一次 `information_schema` 查询；`nonEmptyTables` 单语句探测） | Rev 1/Rev 2 已落地（`9f733d28f`），Rev 3 不动 |
| 未优化实现的可判定标记 | `git show fe6ab86b6:backend/handlers/testfixtures/db.go \| grep -c information_schema` → **0**；`git show 9f733d28f:…` → **3** | Rev 3 用它把「R1 测的是未优化实现」变成机器 token（`BASE_PREDATES_OPTIMISATION`） |
| 模板库/run 库生命周期 | `backend/handlers/main_test.go:135-236`（`TestMain`：`EnsureTemplate` → `CloneTemplate` → `AssertSchema` → `m.Run()` → `DROP DATABASE`）；`docs/ops/test-db-lifecycle.md` | run 库是**包级单例**，这是包内并行的根障碍 |
| 全量并行度已有单一来源 | `scripts/gate.sh`（`-p 1` 与其理由注释，来自已关闭的 #3315） | 本单**不改**（Issue Out of Scope） |
| 波次单包预算 | `HiJohns/opencode` 仓库 `scripts/gate-wave.sh:63`（`GATE_WAVE_P4_TIMEOUT` 默认 600s） | #3338 的 660s 超时即命中该预算；本单不改预算 |
| 当前分支 5 个提交 | `git log --oneline origin/develop..origin/issue-3339` → `4b8071055`（merge develop）/ `9ef877dd0`（证据重渲染）/ `278d2de98`（R2 口径切换）/ `9f733d28f`（§1.2 A+B）/ `fe6ab86b6`（测量夹具 + runner） | Rev 3 的返回值：**不重复实现**，只加 G 这一个 runner 提交 |
| R1 已落库数值（base 侧） | `docs/evidence/3339/R1-profiling.txt`：`HANDLERS_RUNTIME_SEC=1157`、`HANDLERS_TEST_CASES=1422`、`RESET_P50_MS_BEFORE=1102`、`RESET_P90_MS_BEFORE=1328`、`RESET_CALLS=678`、`RESET_SHARE_PCT_BEFORE=65`、top-10 表 10 行、五阶段表 5 行 | Rev 3 只改首行与新增 token，数值不变 |
| R2 已落库数值（fix 侧） | `docs/evidence/3339/R2-reset-opt.txt`：`PROBE_P50_MS_BEFORE=387`、`PROBE_P50_MS_AFTER=25`、`PROBE_P50_RATIO_PCT=6`、`RESET_TOTAL_MS_AFTER=557`、`HANDLERS_RUNTIME_SEC_AFTER=832`、`BASELINE_FAIL_COUNT=14`、`NEW_FAILURES=0`、`FAILURE_TABLE_ROWS=14` | 墙钟 −28%；探测阶段 −94% |
| R3/R4 已落库数值 | `R3-isolation-eval.txt`：`PKG_HANDLERS_SEC=1157`、`PKG_NON_HANDLERS_SEC=31`、`PKG_HANDLERS_SHARE_PCT=97`、`PKG_PARALLEL_GAIN_PCT=3`、`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`FOLLOWUP_ISSUE_EXISTS=1`；`R4-doc.txt` 四个锚点均 1 | 结论不变：包级并行不是数量级杠杆 |
| P14 失败事实（Rev 3 唯一触发原因） | packet 引用的门禁输出 `SUMMARY: pass=12 warn=1 fail=1 na=8`；`compare_provenance` 无 ancestor 分支 | 除 P14 外全绿；P5 因静态失败被跳过 |
| 合同 token 的机器格式 | `scripts/contract-tokens.sh:134`（`TABLE_TOKEN_RE` 只取 `NAME=[0-9]+`） | sha 值不能作为 contract token → Rev 3 用整数 token + 正文 sha |
| 原始运行日志缓存 | `tmp/3339/{handlers-base.jsonl,perf-base.log,base.commit,handlers-fix.jsonl,perf-fix.log,guard-fix.log}`（不入库） | 缓存命中 ⇒ Rev 3 **不需要**重跑 ~40 min 的套件；缓存缺失 ⇒ 按 §2 的 fallback 重跑 |

## 1. 变更设计

### 1.1 目标（与 Issue 三个目标一一对应）

| Issue 目标 | 本单交付 | 证据行 |
|---|---|---|
| 1. 先做 profiling：top 热点（按用例聚合）+ 夹具阶段耗时 | base 侧 `go test ./... -json` 得 top-10 用例；测量夹具按阶段（schema 探测 / 空表探测 / TRUNCATE / seed / 合计）取 p50/p90 | R1 |
| 2. 在热点中落实**至少一项确定性优化**，并有前后对比 | per-test reset 的逐表往返合并为常数次往返（语义完全等价），同节点同命令给出 `HANDLERS_RUNTIME_SEC` ↔ `HANDLERS_RUNTIME_SEC_AFTER` 与探测阶段 p50 | R2 |
| 3. 评估「按包隔离测试库」以恢复包级并行 | 用 R1 的逐包耗时量化包级并行上限（≈3%），结论「数量级收益只能来自包内 worker 隔离」+ follow-up #3340 | R3 |

### 1.2 优化设计（`backend/handlers/testfixtures/db.go`，语义等价，**已落地，Rev 3 不改**）

**A. `SetupTestDB` 的建表探测**：`allTables` 在内存里解析成表名（`sync.Once` 缓存），一条 `information_schema.tables` 查询与期望集合比较；集合完整 → 走 `ResetTestDB`；缺表或查询出错 → 原样走既有「DROP ALL + CreateTable + 兜底表」分支（fail-closed）。

**B. `ResetTestDB` 的空表探测**：保留一条 `pg_tables` 查询拿表清单，再用**单条** `SELECT ... UNION ALL ... EXISTS` 取回非空表集合；单条失败 → 保守地把全部表纳入 truncate 集合。

**C. 往返次数**：约 `90×2 + 90 + 4 ≈ 274` → **≤ 8**。

**D. 不做的事**：不改 `TRUNCATE ... RESTART IDENTITY CASCADE` 语义、不改 `allTables`、不改模板/克隆生命周期、不引入 `t.Parallel`、不改用例断言。

### 1.3 测量夹具与回归守卫（`backend/handlers/testperf_3339_test.go`，**已落地，Rev 3 不改**）

| 用例 | 行为 | 何时跑 |
|---|---|---|
| `TestPerf3339FixturePhases` | `TUNELOOP_PERF_3339=1` 时跑 20 轮，打印 `PERF339_<PHASE>_{P50,P90}_MS=`；未设该 env 时 `t.Skip` | 仅 runner 显式 `-run '^TestPerf3339FixturePhases$'` |
| `TestTestDBResetClearsRows_3339` | 写父表/子表/无关表 → `SetupTestDB` → 三表清空且 `pricing_templates.system_default` 仍在 | 每次套件 |
| `TestTestDBResetRebuildsMissingTable_3339` | `DROP TABLE coupons CASCADE` → `SetupTestDB` → 表重建、标记行被清 | 每次套件 |

### 1.4 证据 runner（`scripts/verify-3339.sh`，Rev 3 只改这一处）

沿用 #3046：`source scripts/verify-lib.sh`；首行 provenance；末行 `verify_lib_finish` 对账后的 `RESULT:`。Rev 3 的三点改造：

1. **single anchor（D11）**：脚本启动时（`source` 之后、任何产物写入之前）计算一次
   `PROV_LINE="$(FIX_REF="$ANCHOR" verify_lib_provenance "$ISSUE")"`，`ANCHOR="${FIX_REF:-HEAD}"`；
   `emit_r1..emit_r4` 全部打印这一行（不再各自调用）。若 `PROV_LINE` 不含 `dirty=false` →
   `ERROR:PROVENANCE_DIRTY` + `exit 2`（fail-closed；恢复动作是 `git checkout -- docs/evidence/3339`）。
2. **基线可判定性（R1）**：`emit_r1` 在 header 块新增
   - 正文行 `MEASURED_AT_COMMIT=<40 位 sha>`（取自 `tmp/3339/base.commit`，即 R1 原始日志被采集的树）；
   - `BASE_MEASURED_AT_MATCH=<0|1>`：`git log -1 --format=%H -- backend/handlers/testperf_3339_test.go`
     （测量夹具提交，独立来源）**等于** `base.commit` 时为 1；
   - `BASE_PREDATES_OPTIMISATION=<0|1>`：`git show <base>:backend/handlers/testfixtures/db.go` 中
     `information_schema` 命中数为 0 时为 1（证明基线跑的是**未优化**实现）；
   - `MEASURED_AT_COMMIT_IS_ANCESTOR=<0|1>`：`git merge-base --is-ancestor <base> HEAD`。
3. **一次收敛（D12）**：`render_row` 不再逐行追加 `RESULT:`；driver 在四行都写完后对每个产物跑一次
   `verify_lib_finish`，删除尾部既有 `RESULT:` 行并追加统一判定。这样 `bash scripts/verify-3339.sh r1 r2 r3 r4`
   单次调用即让四条产物全部 `RESULT: PASS`（首遍缺兄弟产物的假红不再需要第二遍手跑）。

其余模式（`r1` 的缓存/重命令路径、`r2` 的探测比值与差分失败口径、`r3` 的只读计算、`r4` 的文档锚点）与 Rev 2 完全一致；重命令仍统一走 `$HOME/.config/opencode/scripts/gate-run.sh`（host 锁，`--no-cache`），缺失时回退 `heavy-run.sh --scope host --`，再缺失才直跑并记 `RUNNER=`。

### 1.5 文档（`docs/ops/test-db-lifecycle.md`，**已落地，Rev 3 不改**）

「per-test 重置（#3339）」小节已写明判定入口（一次 `information_schema` + fail-closed 兜底）、单语句空表探测 + 保守回退、往返次数 ~274 → ≤ 8、以及「库/模式仍是包级单例，包内并行属 #3340」。该文件不在 AGENTS.md 的 Core Documents 清单内 → 不触发 `[Core Update Required]`。

### 1.6 provenance 口径（D11 / D12）

- **bundle 单一锚点**：`evidence.json` 的 `build`/`commit` 与四条产物首行必须逐字/前缀一致（P14）。
  锚点 = **生成提交 G**（Rev 3 的 runner 提交），不是测量提交。
- **测量事实进正文**：R1 的 `MEASURED_AT_COMMIT` + 两个整数 token 说明「数据来自哪个树」，
  从而在不削弱 P14 的前提下保住 A/B 语义。
- **dirty=false 的可重复性**：provenance 在写任何产物之前算一次，且只对「已跟踪源文件」计 dirty；
  产物自身是该次运行的输出。重渲染前若树上有未提交产物改动，先 `git checkout -- docs/evidence/3339`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 热点 profiling：top-10 用例 + 夹具五阶段耗时 + reset 占比（base = 未优化实现），首行锚生成提交并标注测量提交 | `backend/handlers/testperf_3339_test.go` | `bash scripts/verify-3339.sh r1` | 干净树（`git checkout -- docs/evidence/3339` 后）、`FIX_REF=<G>`、真实 PG 测试库（模板克隆）、base 原始日志命中 `tmp/3339/` | backend（Go test，heavy） | `HANDLERS_RUNTIME_SEC=<n>`、`HANDLERS_TEST_CASES=<n>`、`TOP10_ROW_COUNT=10`、`PHASE_ROW_COUNT=5`、`RESET_P50_MS_BEFORE=<n>`、`RESET_P90_MS_BEFORE=<n>`、`RESET_CALLS=<n>`、`RESET_SHARE_PCT_BEFORE=<n>`、`BASE_MEASURED_AT_MATCH=1`、`BASE_PREDATES_OPTIMISATION=1`、`MEASURED_AT_COMMIT_IS_ANCESTOR=1`；正文含 `MEASURED_AT_COMMIT=<sha>` 与 top-10/五阶段表 | `docs/evidence/3339/R1-profiling.txt` |
| R2 确定性优化：per-test reset 往返 ~274 → ≤ 8，语义等价；探测阶段耗时大幅下降、墙钟不回归、失败集合不扩大 | `backend/handlers/testfixtures/db.go` | `bash scripts/verify-3339.sh r2` | 干净树、`FIX_REF=<G>`、fix 原始日志命中 `tmp/3339/`、与 R1 同一分支谱系 | backend（Go test，heavy） | `PROBE_P50_MS_BEFORE=<n>`、`PROBE_P50_MS_AFTER=<n>`、`PROBE_P50_RATIO_PCT=<n>`、`PROBE_P50_WITHIN_TARGET=1`、`PROBE_SAMPLES_OK=1`、`RESET_TOTAL_MS_AFTER=<n>`、`HANDLERS_RUNTIME_SEC_AFTER=<n>`、`R2_SUITE_RAN=1`、`HANDLERS_NO_REGRESSION=1`、`BASELINE_FAIL_COUNT=<n>`、`NEW_FAILURES=0`、`FAILURE_TABLE_ROWS=<n>`、`FAILURE_TABLE_CONSISTENT=1`、`R2_PHASE_ROW_COUNT=6`、`RESET_CLEARS_ROWS=1`、`RESET_REBUILDS_AFTER_DROP=1` | `docs/evidence/3339/R2-reset-opt.txt` |
| R3 按包隔离评估：量化包级并行上限，结论「数量级收益在包内 worker 隔离」+ follow-up 落地 | `docs/evidence/3339/R3-isolation-eval.txt`、#3340 | `bash scripts/verify-3339.sh r3` | 只读 R1 的逐包耗时 + 源码静态口径 + `gh` 查询 | backend/仓库文档 | `PKG_HANDLERS_SEC=<n>`、`PKG_NON_HANDLERS_SEC=<n>`、`PKG_SERIAL_SUITE_SEC=<n>`、`PKG_HANDLERS_SHARE_PCT=<n>`、`PKG_PARALLEL_GAIN_PCT=<n>`、`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`WITHIN_PKG_CEILING_SEC=<n>`、`ENV_OVERRIDE_READER_FILES=2`、`DEFAULT_DB_NAME_SHARED=1`、`FOLLOWUP_ISSUE_EXISTS=1` | `docs/evidence/3339/R3-isolation-eval.txt` |
| R4 文档口径：per-test 重置的判定入口/往返次数/隔离边界写进运维文档 | `docs/ops/test-db-lifecycle.md` | `bash scripts/verify-3339.sh r4` | 文档落地后（静态） | 仓库文档 | `DOC_SECTION_HITS=1`、`DOC_ANCHOR_INFORMATION_SCHEMA=1`、`DOC_ANCHOR_RTT_LE_8=1`、`DOC_ANCHOR_FOLLOWUP=1` | `docs/evidence/3339/R4-doc.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 真实 PG 测试库（`tuneloop_test_*`，模板克隆）；`TUNELOOP_PERF_3339=1`；base 原始日志（`tmp/3339/base.commit` 记录的树） | `bash scripts/verify-3339.sh r1`（内部：全包 `-json` + `-run '^TestPerf3339FixturePhases$'`，经 `scripts/gate-run.sh`） | `docs/evidence/3339/R1-profiling.txt`（文本：provenance + 测量提交 + token + 表格 + `RESULT:`） |
| R2 | 同 R1 的库与分支谱系，fix 侧原始日志；reset 前后各 20 轮采样；失败集与 base 逐条比对 | `bash scripts/verify-3339.sh r2`（内部：全包 `-json` + 测量夹具 + `-run '^TestTestDBReset'`，经 `scripts/gate-run.sh`） | `docs/evidence/3339/R2-reset-opt.txt` |
| R3 | R1 产物的 `## Package elapsed` 表 + 三个库名解析器源码 + Issue #3340（`gh issue view 3340 --json state`） | `bash scripts/verify-3339.sh r3` | `docs/evidence/3339/R3-isolation-eval.txt` |
| R4 | `docs/ops/test-db-lifecycle.md` 真身 | `bash scripts/verify-3339.sh r4` | `docs/evidence/3339/R4-doc.txt` |

### Assertions

- **headers**：四条产物首行严格匹配 `# build=1.0.<short> # commit=<G> # dirty=false`（`verify_lib_provenance`，启动时以 `FIX_REF=<G>` 计算一次），与 `docs/evidence/3339/evidence.json` 的 `build`/`commit` 逐字/前缀一致。
- **measured-at（R1）**：正文必须含 `MEASURED_AT_COMMIT=<40 位 sha>`，且 `BASE_MEASURED_AT_MATCH=1`（等于 `tmp/3339/base.commit`、且等于测量夹具提交）、`BASE_PREDATES_OPTIMISATION=1`（该 sha 的 `db.go` 不含 `information_schema`）、`MEASURED_AT_COMMIT_IS_ANCESTOR=1`。因此「首行锚 fix 侧」不等于「R1 在 fix 树上测得」。
- **row count**：R1 top-10 表恰 10 行、阶段表恰 5 行；R2 前后对比表恰 6 行阶段（`R2_PHASE_ROW_COUNT=6`）+ 1 行 `suite_total`，失败集合表行数 == `BASELINE_FAIL_COUNT`（`FAILURE_TABLE_CONSISTENT=1`）；R4 锚点恰 1 个小节标题。
- **ID set**：R1 `{HANDLERS_RUNTIME_SEC, HANDLERS_TEST_CASES, TOP10_ROW_COUNT, PHASE_ROW_COUNT, RESET_P50_MS_BEFORE, RESET_P90_MS_BEFORE, RESET_CALLS, RESET_SHARE_PCT_BEFORE, BASE_MEASURED_AT_MATCH, BASE_PREDATES_OPTIMISATION, MEASURED_AT_COMMIT_IS_ANCESTOR}`；R2 `{PROBE_P50_MS_BEFORE, PROBE_P50_MS_AFTER, PROBE_P50_RATIO_PCT, PROBE_P50_WITHIN_TARGET, PROBE_SAMPLES_OK, RESET_TOTAL_MS_AFTER, HANDLERS_RUNTIME_SEC_AFTER, R2_SUITE_RAN, HANDLERS_NO_REGRESSION, BASELINE_FAIL_COUNT, NEW_FAILURES, FAILURE_TABLE_ROWS, FAILURE_TABLE_CONSISTENT, R2_PHASE_ROW_COUNT, RESET_CLEARS_ROWS, RESET_REBUILDS_AFTER_DROP}`；R3/R4 同 Rev 2；不得出现计划外 token（Rev 2 已删除的 `RESET_P50_RATIO_PCT` / `RESET_P50_WITHIN_TARGET` / `SUITE_FAIL_COUNT` 仍不得复活）。
- **derived values**：`PROBE_P50_RATIO_PCT` = `round((SCHEMA_PROBE_P50 + EMPTY_PROBE_P50)_after × 100 / (schema_probe + empty_probe)_before)`；`RESET_SHARE_PCT_BEFORE` = `round(RESET_P50_MS_BEFORE × RESET_CALLS / (HANDLERS_RUNTIME_SEC × 1000) × 100)`；`HANDLERS_NO_REGRESSION=1` iff `HANDLERS_RUNTIME_SEC_AFTER ≤ HANDLERS_RUNTIME_SEC × 1.15`；`PKG_PARALLEL_GAIN_PCT` = `round(PKG_NON_HANDLERS_SEC × 100 / PKG_SERIAL_SUITE_SEC)`。
- **language**：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- **provenance**：四条产物由**同一个**生成提交 G 产出（`dirty=false`、G 已推送且是 HEAD 的祖先）；`evidence.json` 的 `build`/`commit` = G；R1 的测量树由正文 `MEASURED_AT_COMMIT` + 三个整数 token 证明。
- **negative**：R1 若把 `MEASURED_AT_COMMIT` 指向 fix 侧（或指向含 `information_schema` 的实现）→ `BASE_PREDATES_OPTIMISATION` 变 0；若 `base.commit` 与测量夹具提交不一致（缓存被错误重建）→ `BASE_MEASURED_AT_MATCH` 变 0；若把任一行首行改回各自锚点 → P14 `provenance mismatch` 判红；若 `-json` 解析出 0 用例/0 时长 → `HANDLERS_TEST_CASES=0` 判红；R2 若退回逐表探测 → `PROBE_P50_RATIO_PCT` > 20、`PROBE_P50_WITHIN_TARGET` 变 0；把 `TRUNCATE` 换 `DELETE` → `RESET_CLEARS_ROWS=0`；删兜底 → `RESET_REBUILDS_AFTER_DROP=0`；出现 base 之外的失败 → `NEW_FAILURES>0` 且 `FAILURE_TABLE_CONSISTENT=0`；全包没跑成（0s/0 用例）→ `R2_SUITE_RAN=0`；墙钟 after > before×1.15 → `HANDLERS_NO_REGRESSION=0`；R3 若把包级收益算成 ≥10% → `PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE` 变 1。

## Evidence Types

| 行 ID | evidence_type | runner | 说明 |
|-------|---------------|--------|------|
| R1 | batch | `scripts/gate-run.sh`（host 锁） | 全包计时证据：只为拿 `HANDLERS_RUNTIME_SEC` 与 top-10 用例；**不是**验收回归（Rev 3 缓存命中时不重跑） |
| R2 | batch | `scripts/gate-run.sh`（host 锁） | 同上，fix 侧同命令；失败验收为 base↔fix 差分（`NEW_FAILURES=0`），与 pre-ready P5 同口径 |
| R3 | static | `scripts/verify-3339.sh r3` | 只读既有 batch 证据 + 源码口径 + `gh` 查询，无重命令 |
| R4 | static | `scripts/verify-3339.sh r4` | 文档锚点计数 |

## Input Truth & Tool Preflight

- **Source of truth**：① 运行时事实 = 两轮已落库 batch gate 日志 + `docs/evidence/3339/` 已落库证据；② 重置语义 = `backend/handlers/testfixtures/db.go` + `docs/ops/test-db-lifecycle.md`；③ 并行度单一来源 = `scripts/gate.sh`；④ 库名解析 = `backend/handlers/main_test.go`、`backend/services/testdb_2949_test.go`、`backend/database/tenant_id_p4_batch1_2643_test.go`；⑤ provenance 规则 = 框架 `evidence-artifacts.sh` 的 `compare_provenance` + `scripts/contract-tokens.sh` 的 token 格式；⑥ follow-up = Issue #3340。
- **差异核对**：开工先 `git fetch origin --prune`，并 `git grep -n 'information_schema' origin/issue-3339 -- backend/handlers/testfixtures/db.go` 确认优化仍在、`git log --oneline origin/develop..origin/issue-3339` 确认 5 个提交；若 `origin/develop` 已把 `db.go` 改成别的形态（他人先做）→ 停手按 `plan_gap` 回 Architect。
- **损坏输入拒绝**：测量夹具在测试库不可用时必须**红**（`TUNELOOP_TEST_ALLOW_SKIP` 不得用于 R1/R2 的 runner，runner 需 `unset`）；`go test -json` 解析不到 `Action:"pass"` 事件即判红，不得以 `exit 0` 冒充；`PERF339_*` 行缺失即判红；R2 侧 `PROBE_SAMPLES_OK` / `R2_SUITE_RAN` 不为 1 一律判红；失败差分只认 `Action:"fail"` 的用例名集合。
- **provenance 拒绝**：启动时 `dirty` 不是 `false` → `ERROR:PROVENANCE_DIRTY` + `exit 2`（不得写脏产物蒙过 gate）；四行必须共享同一 `PROV_LINE`（逐行自算会让后续行 `dirty=true`）；`FIX_REF` 不是 HEAD 祖先 → 由 `verify_lib_commit` 拒绝。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3339/plan.md --checklist` 与 `--lint-plan`；`-run` 选择器在 heavy 上先 `-list` 确认非空（`TestPerf3339FixturePhases`、`TestTestDBResetClearsRows_3339`、`TestTestDBResetRebuildsMissingTable_3339` 各命中 1 条）。
- **模板/库保护**：R1/R2 只允许写 `tuneloop_test*` 命名空间（`resolveTestDBName` 白名单已强制）；**不得**对 `tuneloop`（dev）库跑 `DROP`/`TRUNCATE`；`TUNELOOP_TEST_DB` 必须显式设为 `tuneloop_test_3339*` 形式。
- **核心文档一致性**：AGENTS.md 的 Core Documents 清单（`docs/spec/**`、`docs/cases/h5-weapp-differences.md`、`docs/topics/**`、`docs/ops/account-lifecycle.md` 等）与本单无交集；本单只改测试基础设施、证据与 `docs/ops/test-db-lifecycle.md`（非 Core）→ **不触发** `[Core Update Required]`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 优化目标锁定为 per-test reset 路径，**不由 profiling 结果自由选择** | Architect | Issue 目标 2 把 reset 成本列为候选 1，且该路径对 654 个调用点一次性生效；profiling 只用于量化占比与给出热点表 | profiling 显示占比 < 5% 时仍按探测比值验收，并在 R2 记录墙钟实收益；不得改验收口径 |
| D2 reset 语义必须完全等价（TRUNCATE 非空表 + RESTART IDENTITY + lock_timeout + 泄漏连接重试 + seed） | Architect | `docs/ops/test-db-lifecycle.md` 与 `db.go` 现状是权威；改语义会让 1423 个用例的隔离假设失效 | 若发现某用例依赖「逐表探测出错时的宽松行为」→ 该处保留旧路径并在 R2 记录，不得静默放开 |
| D3 全包计时的执行方式 = `scripts/gate-run.sh`（host 锁、`--no-cache`），属 `evidence_type: batch` 计时证据 | Architect | 行级命令禁止直接跑包套件（`E_SUBTASK_GATE`）；回归验收由 P5 全量 gate 承担 | gate-run 不可用时回退 `heavy-run.sh --scope host --` 并在产物 `RUNNER=` 记明，不得直跑无锁 |
| D4 按包隔离只做评估，**不实装**、不改 `scripts/gate.sh` 的 `-p 1` | Architect | Issue Out of Scope 明写「隔离改造完成后再单独改」；实测包级并行上限 ≈ 3% | 若要实装 → 走 #3340（已建），本单不得扩张范围 |
| D5 噪声与阈值：探测 p50 比值 ≤ 20%（主门）；handlers 墙钟 after ≤ before×1.15（辅门）；total p50 只记录 | Architect | 同提交两次独立运行墙钟差 2.5%；total p50 比值在同提交上可漂 51%–73%（`TRUNCATE ... CASCADE` 服务端耗时主导）；探测阶段（387ms→25ms）是往返主导 | 探测比值落在 20%–30%：复查采样后重测一次；**不得上调 20%**。墙钟 1.10–1.15 记录并在 Work Summary 说明；> 1.15 判红 |
| D6 语义权威：本单不涉及产品语义，`historical_baseline` / `target_semantics` 均不适用 | Architect | 纯测试基础设施改造 | 若审计要求标注 → 记 `historical_baseline`（以现行实现为准） |
| D7 选择器未识别标签 `perf` / `test-infra` | Architect | `WARN:CHECK_UNKNOWN_TAG` 必须显式记录，其要求由 AGENTS.md 既有硬规则承载 | 若后续 `index.tsv` 注册了这两个标签 → 下一轮计划按新模块补读，不追溯本单 |
| D8 失败验收 = **差分**（`BASELINE_FAIL_COUNT` 记录 + `NEW_FAILURES=0`），不再是绝对零失败 | Architect | 执行环境 IAM 不可达 → 14 个 IAM/组织数相关用例固定失败（复现见 R2 失败集合表），与本单无关；pre-ready P5 本身即差分口径 | fix 侧出现 base 集合之外的失败 → 判红；base 失败集为空时合同同样成立（`NEW_FAILURES` 仍须 0） |
| D9 A/B 必须在**同一分支谱系**上测量 | Architect | base = `fe6ab86b6`（仅测量夹具，`db.go` 无 `information_schema`），fix = `9f733d28f` 的 `db.go`；两者均已是 G 的祖先 | 若必须在合并后的树上重测 → 该轮 R2 只保留探测比值与差分口径，`HANDLERS_NO_REGRESSION` 记为记录值并在 Work Summary 说明 |
| D10 本单不改 Issue 正文的验收文字 | Architect | Issue 三项验收在 Rev 3 中全部保留映射（R1、R2、R3） | 若审计认为需要把「差分失败口径」写进正文 → 由 Owner 决定，不阻塞本计划 |
| **D11 bundle 单一 provenance 优先于 per-row 锚点；测量提交降为正文事实** | Architect | P14 的 `compare_provenance` 对整份 bundle 只认一个 `build`/`commit`，无 ancestor 容忍；ad-hoc 修改框架会让所有项目的 P14 失效 | 所有行统一 `FIX_REF=G` 生成；R1 的被测树由 `MEASURED_AT_COMMIT` + `BASE_MEASURED_AT_MATCH` / `BASE_PREDATES_OPTIMISATION` / `MEASURED_AT_COMMIT_IS_ANCESTOR` 承载。**禁止**把 R1 首行改回锚 base，也禁止从 bundle 里删 R1（P12 要求每行有产物） |
| **D12 `dirty=false` 必须在写产物之前算一次；脏树直接失败** | Architect | `verify-lib.sh` 的 dirty 只看已跟踪文件；逐行重算会让第 2 行起恒 `dirty=true` | 启动时算 `PROV_LINE` 一次并复用；`dirty!=false` → `exit 2`；重渲染前 `git checkout -- docs/evidence/3339`。**禁止**硬编码 `dirty=false` |

## Dependencies

无

## Out of Scope

- **不改** `scripts/gate.sh` 的 `-p 1`、`scripts/batch-gate.sh` 默认命令、`HiJohns/opencode` 的 `scripts/gate-wave.sh` 单包预算（#3338 的 660s 红线不在本单收口）。
- **不改**框架侧 provenance 规则（`evidence-artifacts.sh` / `pre-ready-check.sh` 的 P14）与 `scripts/verify-lib.sh`；跨项目规则变更另立 Issue。
- **不实装**按包/按 worker 隔离测试库、不引入 `t.Parallel`、不改 `TestMain` 的库生命周期（→ #3340）。
- **不改任何用例的语义/期望值/断言**；不改 `allTables` 名单；不改模板库构建与迁移链重放。
- **不新增 go benchmark 文件**；测量夹具默认 `t.Skip`。
- **不做** CI/编译缓存、`-count` 复用、测试数据瘦身、慢用例拆分。
- **不改**生产/预生产代码路径（`testfixtures` 只在测试构建中使用）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3339.sh r1` | `docs/evidence/3339/R1-profiling.txt` | `HANDLERS_RUNTIME_SEC=<n>`；`HANDLERS_TEST_CASES=<n>`；`TOP10_ROW_COUNT=10`；`PHASE_ROW_COUNT=5`；`RESET_P50_MS_BEFORE=<n>`；`RESET_P90_MS_BEFORE=<n>`；`RESET_CALLS=<n>`；`RESET_SHARE_PCT_BEFORE=<n>`；`BASE_MEASURED_AT_MATCH=1`；`BASE_PREDATES_OPTIMISATION=1`；`MEASURED_AT_COMMIT_IS_ANCESTOR=1` | `TOP10_ROW_COUNT=10`、`PHASE_ROW_COUNT=5` 精确相等；`BASE_MEASURED_AT_MATCH`、`BASE_PREDATES_OPTIMISATION`、`MEASURED_AT_COMMIT_IS_ANCESTOR` 均 = 1；其余为实测整数且 > 0；正文含 `MEASURED_AT_COMMIT=<40 位 sha>`（sha 值不是机器 token，由三个整数 token 交叉证明） | `-json` 解析出 0 用例/阶段表缺行 → `HANDLERS_TEST_CASES=0` 或 `PHASE_ROW_COUNT<5` 判红；`MEASURED_AT_COMMIT` 指向 fix 侧或指向含 `information_schema` 的实现 → `BASE_PREDATES_OPTIMISATION` 变 0；缓存被错误重建（`base.commit` ≠ 测量夹具提交）→ `BASE_MEASURED_AT_MATCH` 变 0；把任一行首行改回各自锚点 → P14 provenance mismatch | dev |
| R2 | `bash scripts/verify-3339.sh r2` | `docs/evidence/3339/R2-reset-opt.txt` | `PROBE_P50_MS_BEFORE=<n>`；`PROBE_P50_MS_AFTER=<n>`；`PROBE_P50_RATIO_PCT=<n>`；`PROBE_P50_WITHIN_TARGET=1`；`PROBE_SAMPLES_OK=1`；`RESET_TOTAL_MS_AFTER=<n>`；`HANDLERS_RUNTIME_SEC_AFTER=<n>`；`R2_SUITE_RAN=1`；`HANDLERS_NO_REGRESSION=1`；`BASELINE_FAIL_COUNT=<n>`；`NEW_FAILURES=0`；`FAILURE_TABLE_ROWS=<n>`；`FAILURE_TABLE_CONSISTENT=1`；`R2_PHASE_ROW_COUNT=6`；`RESET_CLEARS_ROWS=1`；`RESET_REBUILDS_AFTER_DROP=1` | `PROBE_P50_WITHIN_TARGET=1`（探测 p50 比值 ≤ 20）、`PROBE_SAMPLES_OK=1`（两侧各 20 轮且值 > 0）、`R2_SUITE_RAN=1`、`HANDLERS_NO_REGRESSION=1`（after ≤ before×1.15）、`NEW_FAILURES=0`、`FAILURE_TABLE_CONSISTENT=1`、`R2_PHASE_ROW_COUNT=6`、两个守卫均 1；`BASELINE_FAIL_COUNT` 只记录环境既有失败数（不设 0 门，见 D8） | 退回逐表探测 → 比值 > 20 → `PROBE_P50_WITHIN_TARGET` 变 0；采样缺失/轮数不足 → `PROBE_SAMPLES_OK` 变 0；把 TRUNCATE 换成 DELETE → `RESET_CLEARS_ROWS` 变 0；删兜底 → `RESET_REBUILDS_AFTER_DROP` 变 0；出现 base 集合之外的失败 → `NEW_FAILURES` > 0 且 `FAILURE_TABLE_CONSISTENT` 变 0；全包没跑成（0s / 0 用例）→ `R2_SUITE_RAN` 变 0；墙钟 > before×1.15 → `HANDLERS_NO_REGRESSION` 变 0 | dev |
| R3 | `bash scripts/verify-3339.sh r3` | `docs/evidence/3339/R3-isolation-eval.txt` | `PKG_HANDLERS_SEC=<n>`；`PKG_NON_HANDLERS_SEC=<n>`；`PKG_SERIAL_SUITE_SEC=<n>`；`PKG_HANDLERS_SHARE_PCT=<n>`；`PKG_PARALLEL_GAIN_PCT=<n>`；`PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`；`WITHIN_PKG_CEILING_SEC=<n>`；`ENV_OVERRIDE_READER_FILES=2`；`DEFAULT_DB_NAME_SHARED=1`；`FOLLOWUP_ISSUE_EXISTS=1` | `PKG_PARALLEL_IS_ORDER_OF_MAGNITUDE=0`、`ENV_OVERRIDE_READER_FILES=2`、`DEFAULT_DB_NAME_SHARED=1`、`FOLLOWUP_ISSUE_EXISTS=1` | 把包级收益算成 ≥10% → 该 token 变 1（与日志矛盾）；漏掉 services 的 env 读取方 → `ENV_OVERRIDE_READER_FILES<2`；#3340 被关闭/删除 → `FOLLOWUP_ISSUE_EXISTS` 变 0 | dev |
| R4 | `bash scripts/verify-3339.sh r4` | `docs/evidence/3339/R4-doc.txt` | `DOC_SECTION_HITS=1`；`DOC_ANCHOR_INFORMATION_SCHEMA=1`；`DOC_ANCHOR_RTT_LE_8=1`；`DOC_ANCHOR_FOLLOWUP=1` | 四个 token 均 = 1 | 小节缺失 → `DOC_SECTION_HITS` 变 0；只写「优化了」不写往返口径 → 锚点 token 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3339/R1-profiling.txt` | `# build=1.0.<G short> # commit=<G> # dirty=false`（`verify_lib_provenance 3339`，启动时 `FIX_REF=<G>`；G = Rev 3 的 runner 提交）；正文第一段另含 `MEASURED_AT_COMMIT=<base sha>` |
| `docs/evidence/3339/R2-reset-opt.txt` | `# build=1.0.<G short> # commit=<G> # dirty=false` |
| `docs/evidence/3339/R3-isolation-eval.txt` | `# build=1.0.<G short> # commit=<G> # dirty=false` |
| `docs/evidence/3339/R4-doc.txt` | `# build=1.0.<G short> # commit=<G> # dirty=false` |

- `docs/evidence/3339/evidence.json`：`build` = `1.0.<G short>`、`commit` = G、`dirty` = false、`plan_sha256` = Rev 3 计划哈希，`rows` 与上表 R1–R4 一一对应。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$（即 `build=1.0.<short>`，`commit` = 生成提交 G，`dirty=false`；四条产物首行与 bundle 逐字一致）
- pre-ready 必须显式 `--fix-commit <G>`：否则 P12 的 `commit == latest fix commit` 会回退到 `git log --grep issue-3339 -1`（命中 merge/docs 提交），与产物首行再次错位。

## Files（变更文件清单）

- `scripts/verify-3339.sh`（Rev 3：启动时单次 provenance + dirty fail-closed、R1 测量提交 token、尾部统一对账）
- `backend/handlers/testfixtures/db.go`（Rev 1/Rev 2 已落地：建表探测 + 空表探测批量化，Rev 3 不改）
- `backend/handlers/testperf_3339_test.go`（Rev 1 已落地：测量夹具 + 两条回归守卫，Rev 3 不改）
- `docs/ops/test-db-lifecycle.md`（Rev 2 已落地：per-test 重置口径，Rev 3 不改）
- `docs/evidence/3339/plan.md`（Rev 3 计划快照）
- `docs/evidence/3339/R1-profiling.txt`
- `docs/evidence/3339/R2-reset-opt.txt`
- `docs/evidence/3339/R3-isolation-eval.txt`
- `docs/evidence/3339/R4-doc.txt`
- `docs/evidence/3339/evidence.json`
- `docs/evidence/3339/pre-ready-3339.json`

## 2. 执行顺序（/work，Rev 3 恢复点）

> **恢复点**：`origin/issue-3339` 已有 5 个提交（`fe6ab86b6` 测量夹具+runner、`9f733d28f` §1.2 实现+文档、`278d2de98` R2 口径、`9ef877dd0` 证据重渲染、`4b8071055` merge `origin/develop`），**不要重复实现**。`tmp/3339/` 的原始日志仍在 ⇒ **本轮不重跑 ~40 min 的套件**，heavy 成本只剩 P5 两轮（约 30 min）。

1. `git fetch origin --prune`；worktree 基于 **`origin/issue-3339`**（不要从 `origin/develop` 切新分支，会丢掉 5 个提交）；确认树干净。
2. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3339 --fresh` → 按 `REFRESH:` 把 Rev 3 计划写入 `docs/evidence/3339/plan.md`（与 Issue 评论逐字一致），再跑一次 `--fresh` 得 `PLAN_SOURCE: FRESH`。
3. `bash scripts/contract-tokens.sh --plan docs/evidence/3339/plan.md --lint-plan` 与 `--checklist`：确认 R1 token 集合已含 `BASE_MEASURED_AT_MATCH` / `BASE_PREDATES_OPTIMISATION` / `MEASURED_AT_COMMIT_IS_ANCESTOR`，R2–R4 token 集合与 Rev 2 一致。
4. 只改 `scripts/verify-3339.sh`（§1.4 的三点：启动单次 `PROV_LINE` + dirty fail-closed、`emit_r1` 的 `MEASURED_AT_COMMIT` 与两个整数 token、driver 尾部统一对账）；`db.go`、`testperf_3339_test.go`、`docs/ops/test-db-lifecycle.md` 一律不动。
5. 确认缓存：`ls -l tmp/3339/{handlers-base.jsonl,perf-base.log,base.commit,handlers-fix.jsonl,perf-fix.log,guard-fix.log}`。
   **缺失时**才重建（各约 20 min）：base 侧 `git checkout fe6ab86b6` → `FIX_REF=$(git rev-parse HEAD) bash scripts/verify-3339.sh r1`（中间产物直接丢弃）→ `git checkout issue-3339`；fix 侧 `bash scripts/verify-3339.sh r2`。
6. commit **G** = runner 改动 + `docs/evidence/3339/plan.md` 快照（建议 subject `fix(issue-3339): re-anchor #3339 evidence provenance to the generation commit`），`G=$(git rev-parse HEAD)`，push。**G 提交后树必须干净**（`git status --porcelain` 只剩 `tmp/`，已被 `.gitignore` 排除），否则下一步 `PROV_LINE` 会因 `dirty=true` fail-closed。
7. 渲染：`FIX_REF="$G" bash scripts/verify-3339.sh r1 r2 r3 r4`（缓存命中，分钟级）。期望四条产物 `RESULT: PASS` 且 `bash scripts/contract-tokens.sh --plan docs/evidence/3339/plan.md --verify` 整体 PASS。若报 `ERROR:PROVENANCE_DIRTY`：`git checkout -- docs/evidence/3339` 后重试（该命令只回滚本次运行的输出）。
8. 写 `docs/evidence/3339/evidence.json`：`build=1.0.<G short12>`、`commit=G`、`dirty=false`、`plan_sha256`=Rev 3 哈希、4 行 `pass=true`，`assert`/`expected`/`negative` 与合同逐字一致（R1 的 `actual` 追加三个新 token），`checks_applied` 含 `light-heavy` / `verification-matrix` / `plan-completeness`。
9. commit 证据（`docs(evidence): ...`）并 push；`bash ~/.config/opencode/scripts/plan-source.sh --issue 3339` 四源一致。
10. `~/.config/opencode/scripts/pre-ready-check.sh 3339 --fix-commit "$G" --full-gate-cmd 'bash scripts/gate.sh' --report docs/evidence/3339/pre-ready-3339.json`（独立 Issue：P5 baseline + HEAD 两轮全量，约 30 min；失败验收本就是差分口径）→ `exit 0` 才 `status:ready`；P12/P14 必须 PASS（P14 是 Rev 3 的收口点）。
11. commit gate 报告并 push（`### Files` 要求持久报告）。
12. Work Summary 必须报告：R1 top-10 与五阶段表；R1 `MEASURED_AT_COMMIT` 与三个整数 token；R2 的 `PROBE_P50_MS_BEFORE`/`AFTER`/`RATIO_PCT`/`RESET_TOTAL_MS_AFTER`；`HANDLERS_RUNTIME_SEC` ↔ `HANDLERS_RUNTIME_SEC_AFTER`；`BASELINE_FAIL_COUNT` 与失败归类；是否仍超 #3338 的 660s 预算（若仍超：明确写「#3338 的预算问题未由本单解决，需要 #3340 或调预算」）；以及 Rev 2 → Rev 3 的口径影响（首行统一锚 G、测量事实进正文、P14 由红转绿，数值不变）。

### Workload

- Size: M
- Basis: Rev 3 增量 = `scripts/verify-3339.sh` 的 provenance/对账改造 + 四条证据重渲染（缓存命中）+ `evidence.json` 重写 + 一次 P5 全量；无 migration、无 API/DB 契约变更、无跨仓依赖
- Confidence: high（P14 的失败原因与修复路径已由 packet 逐条复现；探测比值/墙钟阈值沿用 Rev 2 实测区间，数值不变）

*Model: DeepSeek V4.1 Flash 1017*

