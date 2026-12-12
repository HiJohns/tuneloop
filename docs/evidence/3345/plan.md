## Accepted Plan (Rev 1)

Issue: #3345 — [Bug] batch-gate.sh 委托 gate.sh 后 --baseline 恒判 GATE PASS：失败日志被 gate.sh 自吞
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,size:M" --files "scripts/batch-gate.sh,scripts/verify-3345.sh,scripts/verify-3315.sh,docs/ops/gate-wave-budget.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check`。
> - `WARN:CHECK_UNKNOWN_TAG size:M`：`size:M` 是工作量标签，不在 `prompts/checks/index.tsv` 内，不派生检查模块，登记于 Decision Lock D8，不静默忽略。
> - `WARN:PLAN_LINT_TOKEN_CONFLICT`：`plan-lint` 对 `FAIL_COUNT` / `FULL_GATE_NEW_FAILURES` / `BASELINE_FAIL_COUNT` 报 3 条 token 冲突告警——这是**修前/修后对照值**（如失败数修前 0 / 修后 2），不是合同期望值漂移；合同期望值全部是 `R1_*` / `R2_*` / `R3_*` 前缀 token。
> - `WARN:CHECK_CAP dropped=...`：selector 上限丢弃 `reachability` / `silent-error-check` / `core-doc-check` / `migration-audit` 等；按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED frontend-diag`（内联：本单零前端文件，diff 不含 `frontend-*/src/**`）、`SKIP:CHECK_NOT_SELECTED reachability`（内联：新增/改动的判定分支由 R3 的 7 次夹具执行直接跑真实脚本入口，不依赖生产数据前置）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：本单新增分支全部 fail-closed——无失败行、baseline 不可用两种不可归因情形都 `exit rc`，见 D2）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档清单零改动，`AGENTS.md` 保持原文的理由见 Out of Scope 第 1 条）。
> - 本轮只读：`gh` / `git show|log|grep` / `grep` / `sed` / `ls` / `bash -n` 与**本机 tmp 内**的桩脚本（`scripts/gate.sh` / `go` 桩，零真实测试）；未运行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建仓库 worktree（light 边界）。
> - 本机 `heavy-exec.sh --check` → `MODE=local`（重命令在本机执行，经 `heavy-run.sh` 持 host 锁）。

## 现状核对（只读）

| 对象 | 现状 | 位置 |
|---|---|---|
| 批处理默认命令 | `CMD='bash scripts/gate.sh'`（**不带** `--stream`） | `origin/develop:scripts/batch-gate.sh:22` |
| gate.sh 的输出去向 | 无 `--stream` 时被测命令输出整体进 `--log`，stdout 只有 token（`FULL_SUITE_EXIT=` / `RESULT:` …） | `origin/develop:scripts/gate.sh:118-130` |
| batch-gate 的失败解析 | 从**自己**捕获的 `$LOG` 里 `grep '^(--- FAIL:\|FAIL\s)'` / `^panic:`；日志没有这些行 → `FAIL_COUNT=0` / `PANIC_COUNT=0` / `fail_set` 为空 | `origin/develop:scripts/batch-gate.sh:112-118`、`:79-88` |
| `--baseline` 判定 | `RC != 0` 且 `NEW_FAILS` 为空 → `GATE PASS (baseline-diff: no new failures)` + `exit 0` | `origin/develop:scripts/batch-gate.sh:154-159` |
| baseline 分支解析 | baseline 树用**同一条** `$CMD` 运行并重定向到 `full-gate-baseline.log` → 两侧日志同时为空 → 差分为空 | `origin/develop:scripts/batch-gate.sh:125-133` |
| baseline 不可用 | `git worktree add` 失败只 `WARN`，`BASE_FAILS=0` / `NEW_FAILS` 空 → 仍走 PASS 分支 | `origin/develop:scripts/batch-gate.sh:134-137` |
| 本机实测（桩，非真实全量） | 旧脚本 + `--baseline` + 桩 gate 只打 token（RC=1）→ `rc=0`、`FAIL_COUNT=0`、`GATE PASS`；桩 gate 打出真实新失败 `--- FAIL: TestBrandNew` 时旧脚本同样 `rc=0`（新失败被吞） | 本机以 `tmp` 内桩脚本（形态即 R2/R3 夹具）复现；不写路径、不入库 |
| 引用块去向 | `### Batch Gate Reference` 粘贴块在判定**之前**无条件打印，P15 接受 `FULL_GATE_NEW_FAILURES=0 + BASELINE_FAIL_COUNT=<n>` | `origin/develop:scripts/batch-gate.sh:145-153`；`~/.config/opencode/scripts/pre-ready-check.sh:1067-1073` |
| 耦合断言 | `verify-3315.sh` 的 `judge_dir()` 与 R1 用 `grep -qxF "CMD='bash scripts/gate.sh'"` 精确匹配默认命令 | `origin/develop:scripts/verify-3315.sh:70`、`:108-119` |
| 文档口径 | §3 末段写着「`batch-gate.sh` 的默认命令仍是 `bash scripts/gate.sh`（… 本单不改该脚本）」 | `origin/develop:docs/ops/gate-wave-budget.md:50-53` |

## 根因判定

`scripts/gate.sh`（#3315 引入，#3338 的 `--stream` 补了开关）是**全量 gate 的唯一入口**，它在无 `--stream` 时把被测命令输出整体重定向到自己的 `--log`，stdout 只留 token。`batch-gate.sh`（#3315 起委托它）仍按「命令 stdout 就是测试输出」的旧假设解析 `$LOG`，于是：

1. `FAIL_COUNT` / `PANIC_COUNT` / `fail_set` 全部为空；
2. `--baseline` 下 HEAD 与 baseline 两侧的失败集都为空 → `NEW_FAILS` 为空 → **命中「无新失败」分支 → `exit 0`**；
3. 同一根因还有两条同级假绿：**baseline worktree 建不出来**时（`WARN` + 空差分）与**构建失败 / 超时**（日志里没有 `--- FAIL:`）时，同样落进「无新失败」分支；
4. P15 只读引用块里的 `FULL_GATE_NEW_FAILURES=0`，因此假绿可以一路穿到 `### Batch Gate Reference`。

`gate.sh` 自身退出码正确（`FULL_SUITE_EXIT`），所以缺陷只在「走 batch-gate 的调用方」暴露 —— 与 Issue 描述一致。

## 变更设计（实现前锁定）

### D1 `scripts/batch-gate.sh`：默认命令带 `--stream`，判定改为 fail-closed

1. 默认命令改为 `CMD='bash scripts/gate.sh --stream'`（并行度仍在 `gate.sh` 里定义一次，本文件不得再写 `-p`）。`--stream` 让被测命令输出同时进 stdout 与 `--log`，`batch-gate` 自己捕获的 `$LOG` 因此重新含 `--- FAIL:` / `FAIL <pkg>` / `panic:`。
2. baseline 分支记录 `BASELINE_OK=0|1`（`git worktree add` 成功才置 1），用于区分「差分为空」与「差分没跑成」。
3. 末尾判定改为（顺序即优先级）：

```text
RC == 0                                    -> PASS
fail_set(LOG) 为空（不可归因）             -> GATE FAILED (no attributable failure lines) + exit RC
--baseline 且 BASELINE_OK != 1（不可归因） -> GATE FAILED (baseline diff unavailable)    + exit RC
--baseline 且 NEW_FAILS 为空               -> GATE PASS (baseline-diff)                 + exit 0
其余                                       -> GATE FAILED (rc=RC)                       + exit RC
```

4. **`### Batch Gate Reference` 粘贴块只在 PASS 时打印**（失败仍写 `full-gate.txt` 供诊断）。理由：P15 把该块当作批次 gate 的唯一证据形态，失败时打印 `FULL_GATE_NEW_FAILURES=0 BASELINE_FAIL_COUNT=0` 会把假绿交给下游计划。
5. 产物 token 集合**不新增键**（`FAIL_COUNT` / `FULL_GATE_NEW_FAILURES` / `BASELINE_FAIL_COUNT` / `NEW_FAILURES` 语义不变），避免破坏既有消费面（P15 / 人工引用）。

### D2 同级假绿一并收口（同一根因的邻居路径）

- baseline worktree 不可用 → 不再 PASS（D1 第 3 条第二分支）。
- 日志无失败行（构建失败 / 超时 / 未来再出现「输出被吞」）→ 不再 PASS。
- 两条都在 `stderr` 给出可读原因，便于区分「假绿修复」与「真实红」。

### D3 `scripts/verify-3315.sh`：耦合断言同批更新（不放宽判定）

`judge_dir()` 与 R1 的 `grep -qxF "CMD='bash scripts/gate.sh'"`
→ `grep -qxF "CMD='bash scripts/gate.sh --stream'"`，`dry_cmd` 比较值同步为 `bash scripts/gate.sh --stream`。

判定**更严不更松**：仍要求「批次默认命令必须委托 `scripts/gate.sh`」，只是把委托目标从**非 stream** 修正为 **stream**（Issue 正文第 2 条要求同批更新，理由是修正委托目标而非放宽规则）。

### D4 `docs/ops/gate-wave-budget.md`：§3 口径同步 + 机器块新增一键

- §3 末段改为「`batch-gate.sh` 的默认命令是 `bash scripts/gate.sh --stream`；不带 `--stream` 的调用方拿不到失败行，`--baseline` 会退化成假绿（#3345）」。
- `<!-- gate-wave-budget:v1 -->` 机器块新增 `batch_gate_command: bash scripts/gate.sh --stream`，供 R1 机器可判定断言（不改动既有键，`verify-3338.sh` R2 的 8 条断言不受影响）。

### D5 反例夹具用「固定的修前版本」

`scripts/verify-3345.sh` 的红绿对照使用 `docs/evidence/3345/claim-base.json` 的 `base_sha`（claim 时的 `origin/develop`，必然早于本单 fix）：

```bash
git show "$(jq -r .base_sha docs/evidence/3345/claim-base.json):scripts/batch-gate.sh"
```

即「修前版本」是**不可变的历史对象**，不做文本反推；缺失时回退 `BP_LEGACY_REF`，仍缺失则 `exit 2`（基础设施错误，不得静默跳过）。

### 实现约束（/work 必读，均来自本轮原型验证）

1. **`scripts/verify-3345.sh` 内不得出现非 1 的并行度字面量**：`verify-3315.sh` 的 `judge_dir()` 会扫
   `scripts/*.sh`；`-p 1` 出现在注释或断言里允许（判定只看「数字 ≠ 1」）。需要负数时才用变量拼接。
2. **修前版本的取法**：`docs/evidence/3345/claim-base.json` 的 `base_sha` → `BP_LEGACY_REF` → `merge-base HEAD origin/develop`；
   `git show <ref>:scripts/batch-gate.sh` 不可读 → `exit 2`（基础设施错误，禁止用当前文件反推）。
3. **夹具仓**：`git init -b develop` + 一次 commit；桩 `scripts/gate.sh`（`--stream` 感知）与
   `scripts/token-gate.sh`（只打 token）放在夹具仓内且**保持未跟踪**——`batch-gate.sh` 的 clean 检查
   只过滤 `^??`，因此未跟踪桩不会触发 `working tree not clean`。
4. **桩 `go` 必须 PATH 首位且绝不产生 `--- PASS:` 行**：否则 `rerun_flaky()` 会把失败用例判成 flaky，
   并从 `NEW_FAILS` 中剔除，使「两侧失败一致 → PASS」场景变成假 PASS。
5. **断言辅助**：`want NAME actual expected` 同时 `verify_lib_emit` 与比对；末尾 `FAILED != 0` 时
   打印 `RESULT: FAIL` 并 `exit 1`——断言失败绝不能被 `verify_lib_finish` 的对账结论覆盖成绿产出。
6. **输出契约**：`full-gate.txt` 在 PASS/FAIL 两种路径都 `cat` 到 stdout（诊断信息不丢）；
   `### Batch Gate Reference` 只在 PASS 分支出现（R3 的 `*_REF_BLOCK` 断言依赖该顺序）。
7. **证据两遍生成**：R1→R2→R3 各生成一次，再按同序重跑覆盖（首遍缺其余产物会含 `BAD_ARTIFACT:`）。
8. **`docs/evidence/3345/plan.md`** 由 `/work` 在 claim 后按 Accepted Plan 评论**逐字**写入（`scripts/plan-source.sh --issue 3345 --fresh` 的前置）。

## Core Update

无：核心文档清单（`README.md` / `AGENTS.md` / `docs/spec/**` / `docs/topics/**` / `docs/cases/**` / `docs/ops/account-lifecycle.md`）零改动；本单只改 `scripts/**` 与 `docs/ops/gate-wave-budget.md`（非核心文档）。`AGENTS.md` 批次验收行的处理理由见 `## Out of Scope` 第 1 条。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 接线与耦合断言：批次默认命令委托 `gate.sh` 且带 `--stream`；并行度字面量不回到 `batch-gate.sh`；`gate.sh` 仍是 `-p 1` 单一来源；`verify-3315.sh` 的精确匹配断言已同批改为 stream 且其 R1 判据为绿；两个脚本语法检查通过 | `scripts/batch-gate.sh`、`scripts/verify-3315.sh` | `bash scripts/verify-3345.sh r1` | 修后工作树；`batch-gate.sh --dry-run`（不跑测试）+ `gate.sh --print`（不跑测试）+ `verify-3315.sh r1`（纯静态/桩，无真实套件） | Linux shell（确定性，无 DB/网络） | 组件 1：`COMMAND=bash scripts/gate.sh --stream`；组件 2：`scripts/batch-gate.sh` 内 0 条 `-p N` 字面量；组件 3：`gate.sh --print` 含 `-p 1`；组件 4：`verify-3315.sh` 精确匹配 stream 字面量且 `r1` exit 0；组件 5：`bash -n` 0 | `docs/evidence/3345/R1-wiring.txt` |
| R2 默认命令端到端透传失败行：真实 `scripts/batch-gate.sh` 在夹具仓里用**默认命令**跑桩 `scripts/gate.sh`，失败行进入自身日志并被统计；同一夹具换修前版本则统计为 0（红证） | `scripts/batch-gate.sh`、`scripts/verify-3345.sh` | `bash scripts/verify-3345.sh r2` | 修后工作树；`tmp` 内 `git init` 夹具仓 + 桩 `scripts/gate.sh`（仅在收到 `--stream` 时把 `--- FAIL:` 打到 stdout）+ PATH 注入桩 `go`（`test` 子命令退出 1、无 PASS 行 → flaky 判定确定性为空） | Linux shell（确定性） | 修后：日志 `FAIL_COUNT=2`；修前版本：日志 `FAIL_COUNT=0`（默认命令不 stream） | `docs/evidence/3345/R2-stream.txt` |
| R3 判定 fail-closed 与既有 baseline 差分保留：只打 token 的 gate + `--baseline` 不得判 PASS、不打印引用块；baseline 不可用不得判 PASS；两侧失败一致时仍允许 PASS；出现新失败时必须非 0；全绿时 PASS 并打印引用块；同一夹具换修前版本则回到假绿（红证） | `scripts/batch-gate.sh`、`scripts/verify-3345.sh`、`docs/ops/gate-wave-budget.md` | `bash scripts/verify-3345.sh r3` | 修后工作树；同一夹具仓的 5 个修后场景（token-only / baseline 不可用 / 两侧同败 / 新失败 / 全绿）+ 2 个修前对照 | Linux shell（确定性） | token-only：`rc!=0`、无 `GATE PASS`、无引用块、产物 `FULL_GATE_NEW_FAILURES=0`（旧输入）；baseline 不可用：`rc!=0`；两侧同败：`rc=0` + `BASELINE_FAIL_COUNT=2` + 引用块；新失败：`rc!=0` + `FULL_GATE_NEW_FAILURES=1`；全绿：`rc=0` + 引用块；修前对照：token-only 与 baseline 不可用两例均 `rc=0`（假绿） | `docs/evidence/3345/R3-verdict.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后工作树（`scripts/batch-gate.sh` + `scripts/verify-3315.sh` + `docs/ops/gate-wave-budget.md`）+ `batch-gate.sh --dry-run` + `gate.sh --print` + `verify-3315.sh r1` | 真实脚本 `bash scripts/verify-3345.sh r1`（内部调用真实 `scripts/batch-gate.sh` / `scripts/gate.sh` / `scripts/verify-3315.sh`，桩只替换 `go`） | `docs/evidence/3345/R1-wiring.txt` |
| R2 | `tmp` 内夹具仓（`git init -b develop` + 1 次 commit）+ 桩 `scripts/gate.sh`（`--stream` 感知）+ 桩 `go`（test 退出 1）+ 修前版本（`claim-base.json` 的 `base_sha` 取 `scripts/batch-gate.sh`） | 真实 `bash scripts/batch-gate.sh`（默认 `CMD`，不传 `--cmd`），工作目录 = 夹具仓 | `docs/evidence/3345/R2-stream.txt` |
| R3 | 同一夹具仓的 6 个场景：`--cmd` 指向只打 token 的桩 gate（RC=1）+ `--baseline HEAD`；`--baseline` 指向不存在的 ref；两侧同败（`--- FAIL: TestProbe` + `FAIL tuneloop-backend/handlers 12.5s`）；`.stub-newfail` 存在 → HEAD 为 `--- FAIL: TestBrandNew`（baseline 仍是 TestProbe）；全绿（RC=0）；以及修前版本对前两场景的对照 | 真实 `bash scripts/batch-gate.sh`（`--cmd` / `--baseline` 组合），工作目录 = 夹具仓 | `docs/evidence/3345/R3-verdict.txt` |

### Assertions

- **R1**：`R1_DRYRUN_CMD_STREAM=1`（`--dry-run` 的 `COMMAND` 逐字等于 `bash scripts/gate.sh --stream`）、`R1_NO_NONUNIT_PARALLEL=1`（`scripts/batch-gate.sh` 内 `-p <n>` 命中 0）、`R1_GATE_OWN_P1=1`（`gate.sh --print` 的 `FULL_GATE_CMD` 含 `-p 1`）、`R1_VERIFY3315_PIN_STREAM=1`（`verify-3315.sh` 精确匹配 stream 字面量且不再精确匹配非 stream 字面量）、`R1_VERIFY3315_R1_EXIT=0`（`bash scripts/verify-3315.sh r1` 退出 0，缺失 3315 证据时记 `-`）、`R1_BASH_SYNTAX=0`（`bash -n` 两个脚本）、`R1_DOC_MACHINE_KEY=1`（`docs/ops/gate-wave-budget.md` 机器块含 `batch_gate_command`）。
  - 用户面语义：断言对象是**脚本可执行契约**（真实脚本的 stdout / 退出码 / 文档机器块），不是注释文本。
- **R2**：`R2_NEW_LOG_FAIL_LINES=2`（修后默认命令的日志里 `--- FAIL:` + `FAIL <pkg>` 共 2 行）、`R2_NEW_FAIL_COUNT=2`（`full-gate.txt` 的 `FAIL_COUNT=2`）、`R2_LEGACY_LOG_FAIL_LINES=0`、`R2_LEGACY_FAIL_COUNT=0`（修前版本同一夹具统计为 0 → 红证）。
- **R3**：`R3_TOKENONLY_EXIT_NONZERO=1`、`R3_TOKENONLY_PASS_MARKER=0`（stderr 无 `GATE PASS`）、`R3_TOKENONLY_REF_BLOCK=0`（stdout 无 `### Batch Gate Reference`）、`R3_TOKENONLY_NEW_FAILURES=0`（产物里旧输入确实是「无新失败」）、`R3_LEGACY_TOKENONLY_PASS=1`（修前版本同夹具 `rc=0` → 假绿红证）、`R3_BASELINE_UNAVAIL_EXIT_NONZERO=1`、`R3_LEGACY_BASELINE_UNAVAIL_PASS=1`、`R3_IDENTICAL_PASS=1`、`R3_IDENTICAL_REF_BLOCK=1`、`R3_IDENTICAL_BASELINE_FAILS=2`、`R3_NEWFAIL_EXIT_NONZERO=1`、`R3_NEWFAIL_COUNT=1`、`R3_GREEN_PASS=1`、`R3_GREEN_REF_BLOCK=1`。
- **文档**：`docs/ops/gate-wave-budget.md` 机器块含 `batch_gate_command: bash scripts/gate.sh --stream`（R1 断言），且 §3 不再声称「`batch-gate.sh` 的默认命令不带 `--stream`」。
- **provenance**：3 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish 3345` 完成，token 唯一源是本计划 `### Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3345/R1-wiring.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3345/R2-stream.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3345/R3-verdict.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3345.sh r1 > docs/evidence/3345/R1-wiring.txt` | `docs/evidence/3345/R1-wiring.txt` | exit 0；首行 provenance；`--dry-run` 的 `COMMAND` 值；`scripts/batch-gate.sh` 的并行度字面量计数；`gate.sh --print` 的 `-p 1`；`verify-3315.sh` 的精确匹配字面量；`verify-3315.sh r1` 退出码；`bash -n` 退出码；文档机器块键；末行 `RESULT: PASS` | `R1_DRYRUN_CMD_STREAM=1`、`R1_NO_NONUNIT_PARALLEL=1`、`R1_GATE_OWN_P1=1`、`R1_VERIFY3315_PIN_STREAM=1`、`R1_VERIFY3315_R1_EXIT=0`、`R1_BASH_SYNTAX=0`、`R1_DOC_MACHINE_KEY=1` | 默认命令改回不带 `--stream` → `R1_DRYRUN_CMD_STREAM` 变 `0`；在 `batch-gate.sh` 里再写一次并行度 → `R1_NO_NONUNIT_PARALLEL` 变 `0`；`verify-3315.sh` 仍精确匹配非 stream 字面量 → `R1_VERIFY3315_PIN_STREAM` 变 `0` 且 `R1_VERIFY3315_R1_EXIT` 非 0；语法错误 → `R1_BASH_SYNTAX` 非 0 | dev |
| R2 | `bash scripts/verify-3345.sh r2 > docs/evidence/3345/R2-stream.txt` | `docs/evidence/3345/R2-stream.txt` | exit 0；首行 provenance；夹具仓里真实 `batch-gate.sh` 默认命令的日志失败行计数与产物 `FAIL_COUNT`；修前版本同夹具的对应计数；末行 `RESULT: PASS` | `R2_NEW_LOG_FAIL_LINES=2`、`R2_NEW_FAIL_COUNT=2`、`R2_LEGACY_LOG_FAIL_LINES=0`、`R2_LEGACY_FAIL_COUNT=0` | 去掉 `--stream` → `R2_NEW_LOG_FAIL_LINES` 与 `R2_NEW_FAIL_COUNT` 变 `0`（不是 2）；桩 gate 忽略 `--stream` → 同上 | dev |
| R3 | `bash scripts/verify-3345.sh r3 > docs/evidence/3345/R3-verdict.txt` | `docs/evidence/3345/R3-verdict.txt` | exit 0；首行 provenance；5 个修后场景与 2 个修前对照的退出码 / `GATE PASS` 标记 / 引用块 / 产物 token；修前版本对照；末行 `RESULT: PASS` | `R3_TOKENONLY_EXIT_NONZERO=1`、`R3_TOKENONLY_PASS_MARKER=0`、`R3_TOKENONLY_REF_BLOCK=0`、`R3_TOKENONLY_NEW_FAILURES=0`、`R3_LEGACY_TOKENONLY_PASS=1`、`R3_BASELINE_UNAVAIL_EXIT_NONZERO=1`、`R3_LEGACY_BASELINE_UNAVAIL_PASS=1`、`R3_IDENTICAL_PASS=1`、`R3_IDENTICAL_REF_BLOCK=1`、`R3_IDENTICAL_BASELINE_FAILS=2`、`R3_NEWFAIL_EXIT_NONZERO=1`、`R3_NEWFAIL_COUNT=1`、`R3_GREEN_PASS=1`、`R3_GREEN_REF_BLOCK=1` | 去掉 fail-closed 守卫（回到「`NEW_FAILS` 空即 PASS」）→ `R3_TOKENONLY_EXIT_NONZERO` 变 `0`、`R3_TOKENONLY_PASS_MARKER` 变 `1`、`R3_TOKENONLY_REF_BLOCK` 变 `1`；baseline 不可用仍 PASS → `R3_BASELINE_UNAVAIL_EXIT_NONZERO` 变 `0`；把 baseline 差分整体改成恒 PASS → `R3_IDENTICAL_*` 与 `R3_NEWFAIL_*` 冲突（`R3_NEWFAIL_EXIT_NONZERO` 变 `0`、`R3_NEWFAIL_COUNT` 变 `0`）；失败时仍打印引用块 → `R3_TOKENONLY_REF_BLOCK` 变 `1` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 缺陷定义（假绿路径） | Issue #3345 正文 | 与 `origin/develop:scripts/batch-gate.sh` 逐条对齐（现状核对表第 1/4/5 行） |
| 失败日志去向 | `origin/develop:scripts/gate.sh:118-130` | 无 `--stream` 走 `>"$LOG" 2>&1`（stdout 仅 token）；`--stream` 走 `tee "$LOG"` |
| `--stream` 引入理由 | `docs/ops/gate-wave-budget.md` §3（#3338） | 原文已写明「凡是解析失败行的消费方都必须带 `--stream`」，并自认 `batch-gate.sh` 未改 |
| P15 的判据 | `~/.config/opencode/scripts/pre-ready-check.sh:1067-1073` | 接受 `FULL_GATE_NEW_FAILURES=0` + `BASELINE_FAIL_COUNT=<n>` → 引用块是假绿的下一跳 |
| 耦合断言 | `origin/develop:scripts/verify-3315.sh:70`、`:108-119` | `grep -qxF "CMD='bash scripts/gate.sh'"` 精确匹配，改字面量会判红 |
| 修前版本 | `docs/evidence/3345/claim-base.json` 的 `base_sha`（claim 时写入） | 由 D5 固定为不可变历史对象，不做文本反推 |
| 本机执行位置 | `bash ~/.config/opencode/scripts/heavy-exec.sh --check` | `MODE=local` |

**差异核对与损坏输入拒绝**

- Issue 正文的复现命令（桩 `go` + `--baseline` 判定）与本轮原型一致；正文未提「baseline 不可用」与「构建失败」两条同级路径，本单按 D2 一并收口并在此登记（不视为范围扩张，属同根因邻居路径）。
- `scripts/batch-gate.sh` / `scripts/gate.sh` 若在 `/work` 期间被其他分支并发改动（`git log -1 --format=%H -- scripts/batch-gate.sh` 出现新提交）→ 先 `git merge --ff-only origin/develop` 再继续；语义冲突 → `root_cause: plan_gap` 回 Architect，**不得**静默覆盖他人改动。
- `claim-base.json` 的 `base_sha` 若取不到 `scripts/batch-gate.sh`（对象缺失 / 路径不存在）→ runner `exit 2`（基础设施错误），不得用「当前文件反推修前版本」冒充红证。
- 夹具仓若被真实 `go` 抢先（PATH 顺序错）→ `rerun_flaky` 会真跑测试，R2/R3 的计数断言必须**红**（不得把红当绿）；runner 必须先 `command -v` 校验桩 `go` 在 PATH 首位。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git show|log` / `grep` / `sed` / `ls` / `bash -n` 与本机 `tmp/` 内的桩脚本；未运行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建仓库 worktree。
- `/work` 的重命令只有三段 runner（全部为 shell + 桩，单段 < 60s）——逐段经 `~/.config/opencode/scripts/heavy-run.sh --` 持 host 锁；`gate.sh` 自身不加锁（沿用 #3315 D3）。
- **产物对账需要两遍**：`verify_lib_finish` 校验**全部 3 行**，单行首次生成时其余产物尚不存在 → 首遍末行可能是 `RESULT: FAIL` 且含 `BAD_ARTIFACT:`。正确顺序：R1→R2→R3 各生成一次，再按同序重跑覆盖，最终 3 份均以 `RESULT: PASS` 结尾。

### Gate 执行口径

- 本单**零 Go 改动**（只有 `scripts/**` + `docs/**`）：`/work` 调用 pre-ready 时传 `--no-full-gate`，并在 Work Summary 写明确理由（零 Go 改动；本仓全量套件在缺少 beaconiam 的环境下存在既有红，`#3315` R4 已实测记录，与本单无关）。
- `--affected-cmd` 至少三条：`bash scripts/verify-3345.sh r1`、`bash scripts/verify-3345.sh r2`、`bash scripts/verify-3345.sh r3`（另可加 `bash -n` 与 `bash scripts/gate.sh --print`）。
- 不新增 `### Batch Gate Reference`（本单不跑全量套件，batch gate 与本单验收无关）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 默认命令改为 `bash scripts/gate.sh --stream` | Architect | `gate.sh` 是全量唯一入口；`--stream` 已由 #3338 交付并写进 `docs/ops/gate-wave-budget.md` §3 作为消费方口径；并行度仍只在 `gate.sh` 定义 | 若 Owner 选择「解析 gate.sh 的 `--log` 而不是 `--stream`」→ R1/R2 的断言与 D3 的耦合断言需重写（多一条日志路径耦合，风险更高） |
| **D2** 无失败行 / baseline 不可用一律 fail-closed | Architect | Issue 正文的复现本身就是「不可归因却 PASS」；同级两条路径（构建失败、baseline 不可用）同一判定缺失，属同根因邻居 | 若要求只修 token 吞噬、保留「不可归因也 PASS」→ R3 的守卫断言失效，需 Rev 2 |
| **D3** `verify-3315.sh` 同批改为精确匹配 stream | Architect | Issue 正文第 2 条明确要求同批更新；修改方向是**收紧**（委托目标从非 stream 改为 stream），不是放宽判定 | 若要求另立 Issue 改验收规则 → `verify-3315.sh` 会持续判红，本单无法通过自身 gate（禁止） |
| **D4** 引用块只在 PASS 时打印 | Architect | P15 只读引用块；失败时打印会让假绿穿到计划。`full-gate.txt` 仍写出，诊断信息不丢 | 若不改打印位置 → 需在 P15 侧（跨仓 `HiJohns/opencode`）加「引用不得来自失败 gate」判定，属另一 Issue |
| **D5** 修前版本取自 `claim-base.json` 的 `base_sha` | Architect | 不可变历史对象，可复现；文本反推脆弱且会把「修前语义」写死在 runner 里 | 若对象缺失 → `exit 2`，由 `/work` 重新 claim 取 base（禁止伪造红证） |
| **D6** 产物 token 集合不新增键 | Architect | `FAIL_COUNT` / `FULL_GATE_NEW_FAILURES` / `BASELINE_FAIL_COUNT` 已被 P15 与人工引用消费；新增键需同步跨仓消费方 | 若要新增键 → 先在 `HiJohns/opencode` 的 P15 侧登记，本单不先行 |
| **D7** 本单 4 个实现/文档文件（>3）不拆分 | Architect | 4 个文件是同一修复的最小闭环：脚本修复 + 证据执行器 + 被 Issue 点名的耦合断言 + 被同一缺陷证伪的文档句；拆开会让「修脚本」与「改自身验收断言」分居两单，审计期必然一红一绿 | 若 Owner 要求严格 3 文件 → 删 D4（文档同步）另立 doc 单，代价是该句在修复后保持错误 |
| **D8** `WARN:CHECK_UNKNOWN_TAG size:M` | Architect | 工作量标签，不派生检查模块 | 已登记（本行），不静默忽略 |

## Out of Scope

- **不改核心文档 `AGENTS.md`**：其批次验收行「`bash scripts/batch-gate.sh --batch <id>`（默认委托 `bash scripts/gate.sh`）」在修复后**仍然成立**（默认命令依旧委托 `gate.sh`，`--stream` 是修饰），`--stream` 的细节由 `docs/ops/gate-wave-budget.md` §3 承载；Issue 正文无 `## Core Update` 章节，按宪法不在本单改核心文档。若审计要求同步口径 → 另立 doc 单或由 Owner 在 Issue 补 `## Core Update` 后 Rev 2。
- **不改 `scripts/gate.sh`**：`--stream` 与预算报告已由 #3338 交付且经其证据验收；本单只消费，不重开该文件。
- **不改 `~/.config/opencode/**`**：P15 的引用块判据属跨仓（`HiJohns/opencode`），本单只在仓内收口；若需「引用不得来自失败 gate」的强判定，另立 opencode 单（D4）。
- **不改 flaky 守卫语义**：`rerun_flaky` / `FLAKY_TESTS` 行为不变；夹具用桩 `go` 使其判定确定性为空，不改生产逻辑。
- **不跑真实全量套件**：本单零 Go 改动，全量在当前环境为既有红态（`#3315` R4 记录），本单证据全部来自桩与夹具。
- **不清理历史批次产物**：`docs/evidence/batch/**` 既有产物保持原样（其中可能含修复前的假绿 `full-gate.txt`，属历史记录，不做回溯改写）。

### Files（变更文件清单）

- `scripts/batch-gate.sh`
- `scripts/verify-3345.sh`
- `scripts/verify-3315.sh`
- `docs/ops/gate-wave-budget.md`
- `docs/evidence/3345/plan.md`
- `docs/evidence/3345/claim-base.json`
- `docs/evidence/3345/evidence.json`
- `docs/evidence/3345/pre-ready-3345.json`
- `docs/evidence/3345/R1-wiring.txt`
- `docs/evidence/3345/R2-stream.txt`
- `docs/evidence/3345/R3-verdict.txt`

### Workload

- Size: M
- Basis: 4 个实现/文档文件（`scripts/batch-gate.sh` 修判定、新增 `scripts/verify-3345.sh`、`scripts/verify-3315.sh` 一句耦合断言、`docs/ops/gate-wave-budget.md` 一段口径 + 一个机器键）+ 3 条证据行；零 Go/前端/migration 改动；三段 runner 全部为 shell + 桩（单段 < 60s）；1 次额外模型无关的静态跑（`verify-3315.sh r1`）
- Confidence: high

## Bug Reflection Matrix

| # | symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| 1 | `batch-gate.sh --baseline` 恒打印 `GATE PASS` 并 `exit 0` | 全量套件失败 + 默认命令委托 `gate.sh`（无 `--stream`） | 消费方按「命令 stdout 就是测试输出」解析，而 `gate.sh` 把输出收进自己的 `--log` | #3315 的验收只看「默认命令是否委托 gate.sh」，未验证委托后的**输出形态** | baseline 树用同一条 `$CMD` → 两侧同时为空 | `scripts/batch-gate.sh`（默认命令 + 判定） | R2 修后 `FAIL_COUNT=2` vs 修前 `0`；R3 token-only 修后 `rc!=0` vs 修前 `rc=0` | 默认命令带 `--stream`；R1 逐字断言 `--dry-run` 的 `COMMAND` |
| 2 | 真实新失败被当作「既有失败」放行 | 同上 | `NEW_FAILS` 为空即 PASS，缺少「差异是否有依据」的前置 | 无「失败集为空但 RC!=0」的夹具 | 任意「空集 = 相等」的差分实现 | 同上 | R3 新失败场景 `FULL_GATE_NEW_FAILURES=1` + `rc!=0` | fail-closed 三分支（D1 第 3 条） |
| 3 | baseline worktree 建不出来仍判 PASS | `--baseline` 指向不存在/不可解析的 ref | `WARN` 后继续，`BASE_FAILS=0` + `NEW_FAILS` 空 | 无「baseline 不可用」夹具 | 任何「取不到基线 → 当作无差异」的脚本 | 同上（`BASELINE_OK`） | R3 `R3_BASELINE_UNAVAIL_EXIT_NONZERO=1`（修前 `0`） | baseline 不可用即不可归因，显式 `exit rc` |
| 4 | 构建失败 / 超时被当作「无新失败」 | `go build` 失败或 `timeout` 杀掉套件 | 同上（日志无 `--- FAIL:`） | 只测「有 `--- FAIL:` 的失败」 | 任何从日志抽失败集的消费者 | 同上 | R3 `R3_TOKENONLY_EXIT_NONZERO=1` | 同上 |
| 5 | 假绿可一路穿到计划验收 | 修前版本在失败时仍打印引用块 | 引用块在判定之前无条件打印，P15 只读该块 | 无「失败 gate 不得产出引用」的断言 | `gate-run.sh` 的适配器输出、任何「先打印后判定」的脚本 | `scripts/batch-gate.sh`（打印位置） | R3 `R3_TOKENONLY_REF_BLOCK=0`（修前 `1`） | 引用块只在 PASS 分支打印 |
| 6 | 修脚本会立刻判红自身验收 | `verify-3315.sh` 精确匹配非 stream 字面量 | 断言的**唯一源**写死成旧委托目标 | 无「断言与实现口径一致性」的检查 | 其他 `verify-*.sh` 里的字面量精确匹配 | `scripts/verify-3315.sh` | R1 `R1_VERIFY3315_R1_EXIT=0` + `R1_VERIFY3315_PIN_STREAM=1` | 同批更新断言；把「消费方必须 `--stream`」写进文档 §3 |
| 7 | 文档继续教「batch-gate 默认命令不带 `--stream`」 | 只改脚本不改 §3 | #3338 把本脚本显式排除在范围外，文档留下了「本单不改该脚本」的化石句 | 文档断言只覆盖 `wave_command`，不覆盖批次入口 | 其他「某单不改 X」式临时说明 | `docs/ops/gate-wave-budget.md` | R1 断言机器块 `batch_gate_command` | 文档同步 + 机器可判定键（不再靠散文） |
| 8 | 同类缺陷无法被持续拦住 | 修完就结束 | 缺少「不可归因不得 PASS」的永久夹具 | 手工复现，不进证据 | 其他从日志推导结论的 gate 脚本 | `scripts/verify-3345.sh`（常驻执行器） | R2/R3 共 20 条断言，含修前版本红证 | runner 常驻仓库，可在后续 Issue 复用 `BP_LEGACY_REF` 做红绿对照 |

## Dependencies

无

### 关联（不阻塞本单）

- `HiJohns/opencode#453` — 波次预算分诊与 `--stream` 自动识别（已 done；本单消费其结论，不改该仓）
- `#3315` / `#3338` — 全量入口与 `--stream` 的来源单（已 done / 待验收），本单修正其遗留的消费方假设
- 跨仓候选（不在本单）：P15 若需「引用不得来自失败 gate」的强判定 → 另立 `HiJohns/opencode` 单（见 D4）

*Model: deepseek/deepseek-flash*

