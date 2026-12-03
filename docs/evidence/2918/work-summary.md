## Work Summary — #2918 其余 verify 执行器接入零用例守卫

### 1. 修改内容

- `scripts/go-test-guard.sh`：从「可 source 的断言函数」扩展为「可 source 的运行时守卫」。
  - 新增 `gtg_verify_log <log> <label>`：verbose / `-json` / non-verbose 三形态判定，判据只来自
    运行日志计数（不看选择器文本、不看调用方退出码）；非 verbose 下「`[no tests to run]` /
    `[no test files]` 覆盖全部 `ok` 行」或「无 `ok` 行」⇒ FAIL。
  - 新增 `go()` 包装器（source 后自动启用并 `export -f`）：只拦截 `go test`，输出旁路复制到
    `$GTG_LOG_DIR` 后交 `gtg_verify_log` 判定，返回「测试退出码 或 守卫失败」；编译冒烟
    （`-run '^$'` / `-c` / `-o`）显式豁免并打印 `ZERO_CASE_GUARD: exempt (compile-smoke)`；
    `GTG_DISABLE=1` 可关、`GTG_KEEP_LOG=1` 保留日志。
  - source 进入/退出各快照一次 shell 选项（D6：不改变调用方 `set -u` / `pipefail` / `-e`）。
    Round 1 audit Bug 2 修复：快照改为同 shell 直接读 `$-` + `[[ -o pipefail ]]`
    （旧的 `$(set +o)` 在命令替换子 shell 里丢失 `errexit`，恢复时会关掉调用方的 `-e`）。
  - Round 1 audit Bug 1 修复：child bash（`run_heavy` → heavy-lock、`bash -c`）只继承**导出**的
    函数，因此在导出 `go()` 的同时导出判定 helper（`gtg_verify_log` / `gtg_require_ran` /
    `gtg_count_matches` / `gtg_tests_*`）。此前只导出 `go` → child 里 helper 不可见 →
    `gtg_verify_log: command not found` → **通过的测试被强制 exit 1**（90/144 个接线执行器）。
  - 既有对外面（`--log` / `--self-test` / `gtg_require_ran` 与 9 个自检 token 值）保持不变，
    #2852 已验收的证据口径不受影响。
- 接线：base 清点出的 **144 个**未接入执行器各 **+2 行**（shebang 后注释 + source），不改任何
  调用点、产物路径、token 与退出码语义。
- 新增脚本与文档：`scripts/run-go-test-verified.sh`（包装器不可达点的显式入口）、
  `scripts/audit-verify-guard.py`（清点 / 冻结批 / strict / 死选择器 / 自检）、
  `scripts/verify-2918.sh`（本单 r1–r9 证据执行器）、
  `scripts/fixtures/gtg-synthetic-executor.sh`（R2 合成执行器）、`docs/ops/verify-guard.md`。

### 2. 文件与提交

- fix 提交：`3026bb91f`（144 个执行器 `+2/−0`、守卫扩展、4 个新脚本、1 份运维文档）
  + Round 1 audit 修复提交：`85dfb8d72`（helper 导出 + D6 同 shell 选项快照 + R1/R2/R9 证据增强）。
- 证据提交：`2f9316458`（10 份合同产物 + `docs/evidence/2918/evidence.json` + 三份冻结批清单 +
  `docs/evidence/2918/selector-allowlist.txt` + `docs/evidence/2918/plan.md` + 本摘要），其后追加
  plan 快照（Rev.4）、R10 自引用引导与最终 gate 报告提交（远端 `origin/issue-2918` HEAD）。
- 冻结批清单：`docs/evidence/2918/batch-1-files.txt`（S 类 49）、`docs/evidence/2918/batch-2-files.txt`
  （V 类 79）、`docs/evidence/2918/batch-3-files.txt`（F 类 16），合计 144 =
  base `WITH_GO_TEST(148) − GUARDED(4)`。
- Remote：`origin/issue-2918`；fix `3026bb91f` 与 audit 修复 `85dfb8d72` 均已 push（P13 成立）。

### 3. 验证层级

- 本单不改任何业务代码/测试（`backend/**`、`frontend-*/**`），行级验证为：r1/r2（合成夹具 +
  middleware 包真实 `go test`）、r9（`scripts/verify-2423.sh` 的 r1 行，services 纯函数，无 PG）。
- 全量 `go build ./...`：本单单独执行通过（`backend` 下 exit 0，经 host 重命令锁）。
- 全量测试在 pre-ready P5 侧判为 N/A：仓库根没有 Go module / npm manifest，本单也未新增
  `--full-gate-cmd`；Go 侧零改动。按 #2651 吞吐规则，本单的全量回归不落在行级命令里。
- 受影响的「业务」只有仓库脚本：147 个脚本的 `bash -n` 与 `py_compile` 由 R8 覆盖。

### 4. 红绿实证

- 死选择器：`scripts/fixtures/gtg-synthetic-executor.sh` 生成的死选择器执行器
  （`-run '^TestNoSuchGuardFixture_9999$'`）在接线后的守卫下 **exit 1** 且产物含
  `ZERO_CASE_GUARD=FAIL`（R2：`DEAD_SELECTOR_EXIT=1` / `DEAD_SELECTOR_MARKER=1`）。
  同一形态在接线前是 `ok … [no tests to run]` + exit 0（#2852 记录的历史缺陷形态）。
- 零用例日志（verbose / non-verbose 两种形态）判红、真用例判绿、全 skip 判红（R1）。
- 真实执行器回归：`scripts/verify-2423.sh` 的 r1 行重跑 exit 0，产物仍含
  `--- PASS: TestComputeRefundSpecT23_2423`，且新增 `ZERO_CASE_GUARD=PASS` / `TESTS_EXECUTED=1`；
  历史 `docs/evidence/2423/R1-t23.txt` 的 sha256 未变（R9）。
- **child-shell 红绿（audit Bug 1）**：R2 新增 `run_heavy`（heavy-lock child bash）与 `bash -c`
  两形态，各覆盖真/死选择器：
  - 修复版：`CHILD_HEAVY_EXIT=0`、`CHILD_HEAVY_EXECUTED_GE1=1`、`CHILD_HEAVY_DEAD_EXIT=1`、
    `CHILD_BASHC_EXIT=0`、`CHILD_BASHC_DEAD_EXIT=1`、`CHILD_HELPER_MISSING=0`；
  - 缺陷版（上一版守卫，只导出 `go`）：同一 child 拓扑下 `gtg_verify_log: command not found`，
    通过的用例被强制 exit 1（审计复现结论，R9 的 `HEAVY_RED_*` 在真实执行器上再次实证）。
- **真实执行器经 `run_heavy`（audit Bug 1 拓扑）**：一次性 worktree 跑 `scripts/verify-2706.sh r1`
  （内部 `run_heavy go test ./services`）→ `HEAVY_EXECUTOR_EXIT=0`、`HEAVY_REAL_PASS_LINE=1`、
  `TESTS_EXECUTED=1`、`ZERO_CASE_GUARD=PASS`、`HEAVY_HELPER_MISSING=0`；
  同一 worktree 换回上一版守卫 → `HEAVY_RED_EXECUTOR_EXIT=1`、`HEAVY_RED_HELPER_MISSING=1`（红样成立）。
- **D6 红绿（audit Bug 2）**：R1 夹具先 `set -euo pipefail` 再 source，断言 `$-` 逐字不变 →
  修复版 `SOURCE_OPTIONS_BEFORE=ehuB` / `SOURCE_OPTIONS_AFTER=ehuB` / `SOURCE_OPTIONS_PRESERVED=1`；
  上一版守卫（`$(set +o)` 快照）同一夹具 → `SOURCE_OPTIONS_PRESERVED=0`（`DEFECTIVE_GUARD_DETECTED=1`）。

### 5. Accepted Plan 对照（逐条，n/n 完成）

| 计划项（Rev.3） | 状态 | 证据 |
|---|---|---|
| §3.1 守卫扩展（`gtg_verify_log` / `go()` / 编译冒烟豁免 / D6 选项快照） | 完成 | `docs/evidence/2918/R1-guard-selftest.txt`、`docs/evidence/2918/R2-shim-runtime.txt` |
| §3.2 显式入口 `scripts/run-go-test-verified.sh` | 完成 | `docs/evidence/2918/R2-shim-runtime.txt`（`RUNNER_EXIT=0`） |
| §3.3 清点工具（`--ref` / `--out` / `--strict` / `--selectors` / `--self-test` / `--freeze-batches`） | 完成 | `docs/evidence/2918/R3-inventory-baseline.tsv`、`docs/evidence/2918/R7-strict-audit.tsv` |
| §3.4 执行器接线（+2 行/文件，范围 = base 清点） | 完成（144 个） | `docs/evidence/2918/R8-syntax-and-diff.txt` |
| §3.5 证据执行器 r1–r9 | 完成 | `docs/evidence/2918/R1-guard-selftest.txt` … `docs/evidence/2918/R9-real-executor.txt` |
| §3.6 计划源同步（`docs/evidence/2918/plan.md` 与最新 Accepted Plan 逐字一致） | 完成 | `scripts/plan-source.sh --fresh` = `PLAN_SOURCE: FRESH sha=fe2679b0…` |
| D2 不改写既有调用点 | 遵守（`git diff` 仅 +2/−0） | `docs/evidence/2918/R8-syntax-and-diff.txt`（`NON_CONVERSION_HUNKS=0`） |
| D5 既有 9 个自检 token 不变 | 遵守 | `docs/evidence/2918/R1-guard-selftest.txt`（`SELFTEST=PASS`） |
| D9 不改产物路径 / token / 退出码语义 | 遵守 | `docs/evidence/2918/R8-syntax-and-diff.txt`（`REMOVED_LINES=0`） |
| D13 计数由工具产出、不写死 | 遵守（R3 只断言文件集事实 / 恒等式 / 下界 / 确定性） | `docs/evidence/2918/R3-inventory-baseline.tsv` |
| D14 主类别 S>V>F、单文件单批 | 遵守（49/79/16，互斥且合计 144） | `docs/evidence/2918/R3-inventory-baseline.tsv`（`BATCH_INVENTORY_MATCH=1`） |

### 6. 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 判据红绿：verbose 零用例/全 skip FAIL、真用例 PASS、non-verbose 零 FAIL、json PASS、编译冒烟 exempt | PASS | `docs/evidence/2918/R1-guard-selftest.txt` |
| R2 shim 运行期：真选择器 PASS、死选择器 FAIL、无选择器全包 PASS、编译冒烟 exempt | PASS | `docs/evidence/2918/R2-shim-runtime.txt` |
| R3 基线清点：解析器无关的文件集事实 + 恒等式 + 确定性 + 冻结批清单一致性（不写死计数） | PASS | `docs/evidence/2918/R3-inventory-baseline.tsv` |
| R4 批 1（S 类）覆盖审计 + 负例自检 | PASS | `docs/evidence/2918/R4-batch1-audit.tsv` |
| R5 批 2（V 类）覆盖审计 + 负例自检 | PASS | `docs/evidence/2918/R5-batch2-audit.tsv` |
| R6 批 3（F 类）覆盖审计 + 负例自检 | PASS | `docs/evidence/2918/R6-batch3-audit.tsv` |
| R7 HEAD strict 覆盖 + 死选择器清点（allowlist 3 gated） | PASS | `docs/evidence/2918/R7-strict-audit.tsv` |
| R8 语法 + diff 形态恒等式（每文件 +2/-0，无其它 hunk） | PASS | `docs/evidence/2918/R8-syntax-and-diff.txt` |
| R9 真实执行器回归：既有 PASS 行仍在 + 守卫标记出现 + 历史产物未动 | PASS | `docs/evidence/2918/R9-real-executor.txt` |
| R10 门禁：pre-ready 全 PASS（P12 合同完整、P13 push、P20 N/A） | PASS | `docs/evidence/2918/pre-ready-2918.json` |

### 7. Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/2918/R1-guard-selftest.txt` |
| R2 | PASS | `docs/evidence/2918/R2-shim-runtime.txt` |
| R3 | PASS | `docs/evidence/2918/R3-inventory-baseline.tsv` |
| R4 | PASS | `docs/evidence/2918/R4-batch1-audit.tsv` |
| R5 | PASS | `docs/evidence/2918/R5-batch2-audit.tsv` |
| R6 | PASS | `docs/evidence/2918/R6-batch3-audit.tsv` |
| R7 | PASS | `docs/evidence/2918/R7-strict-audit.tsv` |
| R8 | PASS | `docs/evidence/2918/R8-syntax-and-diff.txt` |
| R9 | PASS | `docs/evidence/2918/R9-real-executor.txt` |
| R10 | PASS | `docs/evidence/2918/pre-ready-2918.json` |

合同来源：`docs/evidence/2918/evidence.json`（10 行，逐行 `pass=true`，产物均为仓库内持久化路径）。

### 8. G0 Golden Acceptance

| 行 | artifact | assertions（可执行断言） |
|---|---|---|
| R1 | `docs/evidence/2918/R1-guard-selftest.txt` | `SELFTEST=PASS`、`VERBOSE_ZERO_EXIT=1`、`VERBOSE_ZERO_MARKER=1`、`ALL_SKIP_EXIT=1`、`VERBOSE_REAL_EXIT=0`、`NONVERBOSE_ZERO_EXIT=1`、`NONVERBOSE_REAL_EXIT=0`、`JSON_SELECTOR_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`SOURCE_OPTIONS_PRESERVED=1`、`RESULT: PASS` |
| R2 | `docs/evidence/2918/R2-shim-runtime.txt` | `REAL_SELECTOR_EXIT=0`、`REAL_SELECTOR_EXECUTED_GE1=1`、`DEAD_SELECTOR_EXIT=1`、`DEAD_SELECTOR_MARKER=1`、`FULL_PKG_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`RUNNER_EXIT=0`、`RESULT: PASS` |
| R3 | `docs/evidence/2918/R3-inventory-baseline.tsv` | `GUARDED_BEFORE=4`、`GUARDED_NAMES_MATCH=1`、`WITH_GO_TEST_GE_145=1`、`UNGUARDED_IDENTITY=1`、`RAW_GO_TEST_OCCURRENCES_GE_400=1`、`INVOCATIONS_GE_FILES=1`、`CATEGORY_SUM_IDENTITY=1`、`LITERAL_GE_50=1`、`VARIABLE_GE_100=1`、`NO_SELECTOR_GE_50=1`、`COMPILE_SMOKE_GE_30=1`、`TOOL_DETERMINISTIC=1`、`BATCH_TOTAL_MATCH_UNGUARDED=1`、`BATCH_LISTS_DISJOINT=1`、`BATCH_NONEMPTY=3`、`BATCH_INVENTORY_MATCH=1`、`BATCH_LISTS_MATCH_BASELINE=1`、`RESULT: PASS` |
| R4 | `docs/evidence/2918/R4-batch1-audit.tsv` | `BATCH=1`、`BATCH_FILES=49`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`BATCH_INVOCATIONS_GE_1=1`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` |
| R5 | `docs/evidence/2918/R5-batch2-audit.tsv` | `BATCH=2`、`BATCH_FILES=79`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`BATCH_INVOCATIONS_GE_1=1`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` |
| R6 | `docs/evidence/2918/R6-batch3-audit.tsv` | `BATCH=3`、`BATCH_FILES=16`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`BATCH_INVOCATIONS_GE_1=1`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` |
| R7 | `docs/evidence/2918/R7-strict-audit.tsv` | `TOTAL_FILES_WITH_GO_TEST=149`、`GUARDED_FILES=149`、`GUARDED_EQ_TOTAL=1`、`UNGUARDED_FILES=0`、`DEAD_UNEXEMPTED=0`、`GATED_DEAD=3`、`SELECTORS_RESOLVED_GE_100=1`、`AUDIT_SELFTEST_DETECTS_DEAD_SELECTOR=1`、`RESULT: PASS` |
| R8 | `docs/evidence/2918/R8-syntax-and-diff.txt` | `BASH_N_FILES=147`、`BASH_N_FAIL=0`、`PY_COMPILE_OK=1`、`VERIFY_FILES_CHANGED=144`、`VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL=1`、`ADDED_LINES=288`、`ADDED_LINES_EQ_2X=1`、`REMOVED_LINES=0`、`NON_CONVERSION_HUNKS=0`、`RESULT: PASS` |
| R9 | `docs/evidence/2918/R9-real-executor.txt` | `EXECUTOR_EXIT=0`、`REAL_PASS_LINE=1`、`SHIM_MARKER=1`、`TESTS_EXECUTED_GE1=1`、`HISTORICAL_UNTOUCHED=1`、`RESULT: PASS` |

### 9. Dependency Order / 验收规则

- 前置层：#2852 的守卫判据与 4 个已接入执行器均已 `status:done`；本单只扩展、不修改其判据与 token。
  `scripts/go-test-guard.sh` 是唯一判据实现，没有第二份复制。
- 本单**未**修改任何验收工具/规则来适配自己的输出：共享校验器（pre-ready、plan-lint、
  evidence-artifacts 等）均未改动；`git diff` 仅含 `scripts/verify-*`、守卫、新增脚本、运维文档与
  本单证据目录。
- 静态清点工具按 D1 / D13 只作 report-only，未接入常驻门禁（D11）。

### 10. 人工 / 部署侧

- 无。本单只改仓库脚本与证据产物，不触碰预生产/生产，无部署侧待办。

### 11. Pre-ready gate

- 报告：`docs/evidence/2918/pre-ready-2918.json`（`RESULT: PASS`）。

```
P1   PASS   plan has Verification Matrix / Input Truth & Tool Preflight / Decision Lock / Out of Scope
P2   PASS   Work Summary covers all 10 matrix rows with PASS/N/A
P3   PASS   all referenced evidence paths exist and are durable
P4   WARN   no --affected-cmd supplied; affected-package tests were not run（计划命令未带该参数，同 Round 1 审计记录）
P5   N/A    no go.mod/package.json and no --full-gate-cmd: full gate not applicable
P6   PASS   all changed files are declared in the Accepted Plan
P11  PASS   fix commit(s) are ancestors of HEAD; worktree guard: PASS isolated worktree
P12  PASS   Evidence Contract complete: 10 row(s) match the plan and have durable artifacts
P13  PASS   fix commit and evidence artifacts are on origin/issue-2918
P14  PASS   artifact provenance matches evidence (10 artifacts)
P17  PASS   plan snapshot and Accepted Plan comment match the gated plan
P18  PASS   tooling_commit matches the running scripts (8f41a0c4974ce90acd4bc2d590c8667e025d4066)
P19  PASS   claim-time base 07d6be1 is an ancestor of HEAD
P20  N/A    independent issue: P5 owns the full gate
REPORT: docs/evidence/2918/pre-ready-2918.json
RESULT: PASS（0 FAIL，1 WARN = P4）
```

*Model: DeepSeek V4.1 Flash 1017*
