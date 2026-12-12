## Accepted Plan (Rev 1)

Issue: #3338 — [gate-wave] tuneloop-backend/handlers failure at 32f796d
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,from:gate" --files "scripts/gate.sh,docs/ops/gate-wave-budget.md,scripts/verify-3338.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG from:gate`：两个标签只标注状态与来源，不在 `prompts/checks/index.tsv` 内，按 D7 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：selector 上限丢弃了 `reachability` / `silent-error-check` / `core-doc-check` / `migration-audit` 等；按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED frontend-diag`（内联：本单零前端文件、零 UI 改动，diff 不含 `frontend-*/src/**`）、`SKIP:CHECK_NOT_SELECTED reachability`（内联：新增逻辑入口是 `scripts/gate.sh` 的 `--stream` 与预算报告，由 R1 的桩 `go` 直接执行真实入口，不依赖生产数据前置）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：新增分支均 fail-closed——`GATE_TIMEOUT` 非法或无包耗时行时显式 `ERROR:`/`SLOWEST_PKG=none`，不吞错）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档清单内的 `README.md` / `AGENTS.md` / `docs/spec/**` 全零改动，本单只新增 `docs/ops/gate-wave-budget.md`）。
> - 本轮只读：`gh` / `git log|grep|show` / `grep` / `sed` / `ss` / `ls`；**未**运行 `go build` / `go test` / `make` / 全量 pre-ready，未创建 worktree（light 边界）。运行期证据全部由 `/work` 在 heavy 阶段生成。
> - 本机 `heavy-exec.sh --check` → `MODE=local`（重命令在本机执行，经 `heavy-run.sh` 持 host 锁）。

## 现状核对（只读）

| 对象 | 现状 | 位置 |
|---|---|---|
| 波次失败形态 | `class: test` / `shape: package-level` / `tests: (package-level failure)`；日志 `*** Test killed with quit: ran too long (11m0s).` + `FAIL	tuneloop-backend/handlers	660.015s` | Issue #3338 正文 |
| 失败区间内的 Go 改动 | **零**：`git diff --stat c4c50af..32f796d` 只有 `docs/**`、`scripts/**`、`.gitignore`（20 文件 / +2275 −2） | `git diff --stat c4c50afd659eac8dd68971bd0890bbccf1a27169..32f796d99e61c3fbd4191eb291edc362043b15ef` |
| 该包历史全绿运行时 | `ok  	tuneloop-backend/handlers	755.095s`（同一台 heavy 主机 `/home/coder`，`-timeout 15m`，串行） | `docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt:3` |
| 该包用例规模变化 | `^func Test`：882（`7e1a90f`，2026-11-23）→ **1420**（`HEAD`，2026-12-12） | `git grep -c '^func Test' <sha> -- 'backend/handlers/*_test.go'` |
| 单测夹具调用规模 | `SetupTestDB(t)` 调用 672 次；每次含 `HasTable` 循环（85 模型）+ 逐表空探测 + `TRUNCATE ... CASCADE` + 11 条 seed 往返 | `backend/handlers/testfixtures/db.go:140-191`、`:203-266`、`backend/handlers/testfixtures/template.go:80-88` |
| 本仓全量预算（唯一来源） | `-timeout 30m`（`GATE_TIMEOUT` 默认）、`-p 1` | `scripts/gate.sh:30-31`、`:70` |
| 波次单包预算（实测） | 660s（`ran too long (11m0s)`），**小于**该包历史全绿运行时 755s | Issue #3338 正文 |
| 波次分诊口径 | 只识别环境 token（ENOSPC/OOM/连接类）；`ran too long` 无归类 → 按代码缺陷立项 | `~/.config/opencode/docs/ops/gate-wave.md`（§分诊 1–4 条） |
| 波次 P4 重试预算 | `P4_TIMEOUT` 默认 600s（**小于**首次运行预算 660s） | `~/.config/opencode/scripts/gate-wave.sh:63`、`:766` |
| 波次默认 Go 命令 | `go build ./... && go test ./...`（无 `-timeout`，Go 每测试二进制默认 10m） | `~/.config/opencode/scripts/gate-wave.sh:889-892` |
| 波次日志采集方式 | `gate-run.sh` 把 `--command` 的 stdout/stderr 整体重定向进波次日志 → 命令自己打印的 `--- FAIL:` 可被分诊解析 | `~/.config/opencode/scripts/gate-run.sh:295-299` |
| 本节点环境 | `heavy-exec.sh --check` → `MODE=local`；PostgreSQL `:5432` / `:15433` 在听；**无 beaconiam（`:5561` 未监听）**、无 `tuneloop` 库 → 全量套件存在既有环境红（#3315 实测 13 个，baseline 同样红） | 本机 `ss -ltn`、`heavy-exec.sh --check` |

## 根因判定（本单不是 handlers 代码缺陷）

1. **失败形态**：进程被 Go 测试看门狗 `quit`，不是 `--- FAIL:` 断言失败；指纹不含任何用例名（`shape: package-level`）。
2. **无回归**：失败区间 `c4c50af..32f796d` 零 Go 改动（表中第 2 行），`backend/handlers` 在该区间内未被修改。
3. **预算不足**：该包在同一台 heavy 主机上历史全绿运行时就需 **755.095s**，而波次单包预算为 **660s**；用例数已从 882 涨到 1420（+61%），按用例数线性外推 ≈ **1215s**。任何小于运行时的预算都会让「绿包」稳定判红。
4. **重试无法纠偏**：波次对失败包做一次 `-timeout 600s` 的重试（第 9 行），预算比重试对象更小 → 必然继续超时，`FLAKY` 分流形同虚设。
5. **分诊把预算问题当成代码问题**：`ran too long` 不在环境/budget 类 token 内 → 每波次都会新立一个 `bug` + `from:gate` 单。

**结论**：本单要修的是「**预算与分诊**」，不是用例。仓库侧能做且唯一能长期维持的修法是把预算的唯一来源交回仓库（`scripts/gate.sh` 的 `GATE_TIMEOUT`），并让波次可以直接调用它而仍保留 `--- FAIL:` 供分诊解析；跨仓的分诊/默认预算缺口另立 opencode#453。

## 变更设计（实现前锁定）

### D1 `scripts/gate.sh` 增加 `--stream` 与预算报告

现状：`scripts/gate.sh` 把被测命令的输出整体重定向到自身 `--log`（stdout 只剩 token），因此波次若直接调用它，分诊拿不到 `--- FAIL:`，会被判为 `unparsed`。新增：

```text
bash scripts/gate.sh --print            # 不变：只回显命令与预算，不跑测试
bash scripts/gate.sh [--stream] [--log FILE]
```

- `--stream`：被测命令输出**同时**写 stdout（`tee --log`），使 `gate-run.sh` 的波次日志保留 `--- FAIL:`；token 仍打到 stdout（分诊只认 `^(ok|FAIL)\s+<pkg>` 汇总行，token 行不匹配，不干扰包块切片）。
- 退出码语义不变（= 被测命令退出码）；`--print` 语义不变（P15/pre-ready 的既有消费面零破坏）。
- **预算报告**（每次运行结束都输出，供波次/P5 记录与他人复核）：
  - `SLOWEST_PKG=<包名|none>`、`SLOWEST_PKG_SEC=<整数秒>`、`GATE_BUDGET_LIMIT_SEC=<GATE_TIMEOUT 折算秒>`、`BUDGET_MARGIN_PCT=<slowest*100/limit 取整>`、`BUDGET_OK=<1|0>`；
  - `BUDGET_OK=0` 时 stderr 追加 `WARN:GATE_BUDGET_TIGHT slowest=... sec=... limit=... pct=...`（阈值 `GATE_BUDGET_TIGHT_PCT`，默认 60），**只告警不改变退出码**（预算告警不能把绿灯改红）。
- **fail-closed**：`GATE_TIMEOUT` 无法折算为 ≥1 的整数秒（支持 `Ns`/`Nm`/`Nh`，如 `30m`）→ `ERROR:GATE_TIMEOUT_INVALID` + exit 2；该校验发生在 `--print` 短路**之前**，因此 `--print` 也 fail-closed。
- 包耗时只用被测命令的输出（`^(ok|FAIL)\s+<pkg>\s+<秒>s`）推导；无匹配行（如 build 失败）→ `SLOWEST_PKG=none`、`SLOWEST_PKG_SEC=0`、`BUDGET_MARGIN_PCT=0`、`BUDGET_OK=1`（预算不是该次失败的原因，不得伪造耗时）。

### D2 新增 `docs/ops/gate-wave-budget.md`（预算事实 + 规则 + 波次接线）

内容固定 5 段：

1. **事实表**：handlers 755.095s（882 用例，`docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt:3`）、当前 1420 用例、外推 ≈1215s、波次预算 660s（#3338）；点明「预算 < 运行时 → 结构性假红」。
2. **规则**：单包/门禁超时必须 **≥ 2 × 实测最慢包运行时**；预算的唯一来源在仓库（`scripts/gate.sh` 的 `GATE_TIMEOUT`），波次/门禁只消费，不另写一份。
3. **波次接线**：`--command 'bash scripts/gate.sh --stream'`（保留 `--- FAIL:`；预算调整只改 `GATE_TIMEOUT`）。
4. **观测与处置**：出现 `WARN:GATE_BUDGET_TIGHT` 或 `BUDGET_OK=0` 时按「先调 `GATE_TIMEOUT`（仓库内），再同步 opencode 侧 `GATE_WAVE_P4_TIMEOUT`」处理，并回填事实表。
5. **机器可判定块**（`<!-- gate-wave-budget:v1 ... -->`），供 R2/R3 断言与后续自动巡检复用。

### D3 跨仓：分诊与默认预算缺口（不在本仓修改）

已立 `HiJohns/opencode#453`：`ran too long` 未归类为预算/环境类、`P4_TIMEOUT` 默认 600s 小于首次预算、波次默认 Go 命令无 `-timeout`。本单只在其计划与文档中引用，不改 `~/.config/opencode/**`。

### D4 收尾 follow-up

- 运维动作（heavy 主机波次 cron 的 `--command` 改为 `bash scripts/gate.sh --stream`）：由 `/review` 收尾时经 `scripts/ops-followup.sh` 立 `waitForConfirm` 跟踪单（无 `status:*`），不手建。
- 该包运行时增长（1420 用例 / 外推 ≈1215s）：已立 `#3339`（profiling + 按包隔离测试库以恢复 `-p>1`）。

### D5 验收边界（为什么用「历史实测 + 规模外推」而不是本机现测）

本节点**无 beaconiam（`:5561` 未监听）**、无 `tuneloop` 库，handlers 在此是**红态**（#3315 实测 13 个环境红）。红态运行时（用例快速失败）**不代表**绿态运行时，用它当预算证据会低估。因此：

- 运行时事实取**同主机历史全绿实测**（755.095s）+ **用例规模增长**（882 → 1420）外推（≈1215s），两者都可复现；
- 真实绿态运行时由「下一次 `bash scripts/gate.sh`（P5 或波次）的 `SLOWEST_PKG_SEC` / `BUDGET_MARGIN_PCT`」回填进 `docs/ops/gate-wave-budget.md` 的事实表（文档第 4 段已把回填写成维护动作）；
- 本单**不**新增 `go test ./handlers` 全包测量行（既有的 P5 全量已覆盖，重复测量无新信息）。

## Core Update

无：`README.md` / `AGENTS.md` / `docs/spec/**` 等核心文档零改动；本单只新增 `docs/ops/gate-wave-budget.md` 与非核心脚本。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `--stream` 透传与预算报告的脚本契约：`--print` 语义不变；`--stream` 让原始输出进入 stdout 供波次分诊；非 `--stream` 不回显原始输出；退出码透传；预算 token 从真实汇总行推导；预算用尽时只告警不改退出码；`GATE_TIMEOUT` 非法 fail-closed | `scripts/gate.sh`、`scripts/verify-3338.sh` | `bash scripts/verify-3338.sh r1` | 修后工作树；`PATH` 注入桩 `go`（build 子命令退出 0，test 子命令打印 `--- FAIL: TestProbe` + `ok|FAIL <pkg> <秒>s` 并按 `STUB_EXIT` 退出） | Linux shell（无 DB、无网络、确定性） | 12 个断言全中（见 Assertions R1）；`bash -n` 语法检查 0 | `bash scripts/verify-3338.sh r1 > docs/evidence/3338/R1-gate-budget.txt` |
| R2 预算文档契约：事实表（755s / 882→1420 用例 / 660s 波次预算）、`≥ 2 × 最慢包` 规则、预算唯一来源在 `scripts/gate.sh`、波次接线 `--stream`、`WARN:GATE_BUDGET_TIGHT` 处置、两个 follow-up 编号 | `docs/ops/gate-wave-budget.md`、`scripts/verify-3338.sh` | `bash scripts/verify-3338.sh r2` | 修后工作树（文档已提交） | 文档（机器可判定块） | 8 个特征断言全中（见 Assertions R2） | `bash scripts/verify-3338.sh r2 > docs/evidence/3338/R2-budget-doc.txt` |
| R3 预算缺口静态证明：历史全绿运行时 755s（仓库内产物）+ 当前用例数 ≥1400 + 外推 ≥1200s + 波次预算 660s ⇒ 缺口 ≥400s，判定 `budget insufficient`（不是用例缺陷） | `docs/ops/gate-wave-budget.md`、`scripts/verify-3338.sh` | `bash scripts/verify-3338.sh r3` | 修后工作树；输入全部仓库可见、可复现（`git grep` + 历史产物 + 文档事实块） | Linux shell（确定性） | 6 个断言全中（见 Assertions R3） | `bash scripts/verify-3338.sh r3 > docs/evidence/3338/R3-budget-gap.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | `tmp/stub-go-3338/`（桩 `go`：`build` 退出 0；`test` 打印固定汇总行，`STUB_SEC`/`STUB_PKG`/`STUB_EXIT` 控制）+ 三种调用（`--print` / `--stream` / 无 `--stream`）+ 宽预算与紧预算两档 + 非法 `GATE_TIMEOUT` | 真实脚本 `bash scripts/gate.sh`（不是复制的副本），桩只替换 `go` | `docs/evidence/3338/R1-gate-budget.txt` | 见 Assertions R1 | 去掉 `--stream` 的 `tee` → `R1_STREAM_RAW=0`；把紧预算阈值放宽到 100 → `R1_TIGHT_OK=1`；`GATE_TIMEOUT` 非法值不 fail-closed → `R1_BAD_TIMEOUT_EXIT=0`；预算告警被写成 `exit 1` → `R1_EXIT_PROPAGATED=1` 且紧用例退出码非桩值 |
| R2 | 修后 `docs/ops/gate-wave-budget.md`（含 `<!-- gate-wave-budget:v1 -->` 块） | `grep -F` 对文档特征行与机器块的断言 | `docs/evidence/3338/R2-budget-doc.txt` | 见 Assertions R2 | 文档仍教「波次直接跑全量套件」→ `R2_WAVE_CMD=0`；缺 `2x_slowest_pkg` 规则 → `R2_MIN_BUDGET_RULE=0`；缺 755s 历史实测 → `R2_KNOWN_SEC=0`；缺 follow-up 编号 → 对应断言为 0 |
| R3 | 历史产物 `docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt`（含 `ok  tuneloop-backend/handlers  755.095s`）+ 当前 `git grep -c '^func Test'` + 文档事实块（`wave_budget_sec_known: 660`） | 判据函数：解析历史产物 → 取 755；统计当前用例数 → 与 882 比例外推；与 660 比较 | `docs/evidence/3338/R3-budget-gap.txt` | 见 Assertions R3 | 历史产物被改写/删除 → `HANDLERS_RUNTIME_KNOWN_SEC=0`；用例数回落到 <1400 → `HANDLERS_TESTS_AT_LEAST_1400=0`；文档里的波次预算被改成 ≥ 外推值 → `VERDICT_BUDGET_INSUFFICIENT=0` |

### Assertions

- **R1**：`R1_PRINT_P1=1`（`--print` 输出含 `-p 1`）、`R1_PRINT_NO_BUDGET=1`（`--print` 不输出 `SLOWEST_PKG=`）、`R1_STREAM_RAW=1`（`--stream` 的 stdout 含桩打印的 `--- FAIL: TestProbe`）、`R1_NONSTREAM_RAW=0`（无 `--stream` 时 stdout 不含该行）、`R1_EXIT_PROPAGATED=1`（桩 `test` 退出 7 → gate.sh 退出 7）、`R1_SLOWEST_SEC=755`、`R1_MARGIN_PCT=41`（755×100/1800 取整）、`R1_BUDGET_OK=1`、`R1_TIGHT_OK=0`（1700s vs 1800s → 94%）、`R1_TIGHT_WARN=1`（stderr 含 `WARN:GATE_BUDGET_TIGHT`）、`R1_BAD_TIMEOUT_EXIT=2`、`R1_SYNTAX=0`。
  - 用户面语义：断言对象是**脚本可执行契约**（真实 `bash scripts/gate.sh` 的 stdout/stderr/退出码），不是注释文本。
- **R2**：`R2_WAVE_CMD=1`（文档机器块含 `wave_command: bash scripts/gate.sh --stream`）、`R2_MIN_BUDGET_RULE=1`（含 `min_budget_rule: 2x_slowest_pkg`）、`R2_BUDGET_SOURCE=1`（含 `budget_source: scripts/gate.sh GATE_TIMEOUT`）、`R2_KNOWN_SEC=755`（含 `slowest_pkg_sec_known: 755`）、`R2_GROWTH_TESTS=1`（含 `slowest_pkg_samples_then: 882` 与当前用例数段落）、`R2_TIGHT_WARN_GUIDE=1`（含 `WARN:GATE_BUDGET_TIGHT` 处置段）、`R2_FOLLOWUP_OPENCODE=1`（含 `HiJohns/opencode#453`）、`R2_FOLLOWUP_PERF=1`（含 `HiJohns/tuneloop#3339`）。
- **R3**：`HANDLERS_TESTS_AT_LEAST_1400=1`、`HANDLERS_RUNTIME_KNOWN_SEC=755`、`EST_RUNTIME_AT_LEAST_1200=1`（755×now/882 ≥ 1200）、`WAVE_BUDGET_SEC=660`、`SHORTFALL_AT_LEAST_400=1`（外推 − 660 ≥ 400）、`VERDICT_BUDGET_INSUFFICIENT=1`。
- **provenance**：3 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish 3338` 完成，token 唯一源是本计划 `### Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3338/R1-gate-budget.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3338/R2-budget-doc.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3338/R3-budget-gap.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3338.sh r1 > docs/evidence/3338/R1-gate-budget.txt` | `docs/evidence/3338/R1-gate-budget.txt` | exit 0；首行 provenance；桩 `go` 下真实 `scripts/gate.sh` 的 `--print` / `--stream` / 非 `--stream` 三种调用的 stdout 与退出码；预算 token 取自桩汇总行；紧预算告警；非法 `GATE_TIMEOUT` 的 fail-closed；末行 `RESULT: PASS` | `R1_PRINT_P1=1`、`R1_PRINT_NO_BUDGET=1`、`R1_STREAM_RAW=1`、`R1_NONSTREAM_RAW=0`、`R1_EXIT_PROPAGATED=1`、`R1_SLOWEST_SEC=755`、`R1_MARGIN_PCT=41`、`R1_BUDGET_OK=1`、`R1_TIGHT_OK=0`、`R1_TIGHT_WARN=1`、`R1_BAD_TIMEOUT_EXIT=2`、`R1_SYNTAX=0` | 去掉 `tee` → `R1_STREAM_RAW` 变 `0`；阈值放宽到 100 → `R1_TIGHT_OK` 变 `1`；非法 `GATE_TIMEOUT` 放行 → `R1_BAD_TIMEOUT_EXIT` 变 `0`；告警路径写成 `exit 1` → `R1_EXIT_PROPAGATED` 变 `0` 或紧用例退出码偏离桩值 | dev |
| R2 | `bash scripts/verify-3338.sh r2 > docs/evidence/3338/R2-budget-doc.txt` | `docs/evidence/3338/R2-budget-doc.txt` | exit 0；首行 provenance；`docs/ops/gate-wave-budget.md` 的机器块与处置段特征断言；末行 `RESULT: PASS` | `R2_WAVE_CMD=1`、`R2_MIN_BUDGET_RULE=1`、`R2_BUDGET_SOURCE=1`、`R2_KNOWN_SEC=755`、`R2_GROWTH_TESTS=1`、`R2_TIGHT_WARN_GUIDE=1`、`R2_FOLLOWUP_OPENCODE=1`、`R2_FOLLOWUP_PERF=1` | 波次接线写回直调全量套件 → `R2_WAVE_CMD` 变 `0`；删掉 `2x_slowest_pkg` → `R2_MIN_BUDGET_RULE` 变 `0`；删掉 755s 实测 → `R2_KNOWN_SEC` 变 `0`；删掉 follow-up 编号 → 对应断言变 `0` | dev |
| R3 | `bash scripts/verify-3338.sh r3 > docs/evidence/3338/R3-budget-gap.txt` | `docs/evidence/3338/R3-budget-gap.txt` | exit 0；首行 provenance；历史产物解析出的运行时；当前用例数与 882 的比例外推；与文档事实块的波次预算比较；末行 `RESULT: PASS` | `HANDLERS_TESTS_AT_LEAST_1400=1`、`HANDLERS_RUNTIME_KNOWN_SEC=755`、`EST_RUNTIME_AT_LEAST_1200=1`、`WAVE_BUDGET_SEC=660`、`SHORTFALL_AT_LEAST_400=1`、`VERDICT_BUDGET_INSUFFICIENT=1` | 历史产物缺失或被改写 → `HANDLERS_RUNTIME_KNOWN_SEC` 变 `0`；用例数 <1400 → `HANDLERS_TESTS_AT_LEAST_1400` 变 `0`；外推值 <1200 → `EST_RUNTIME_AT_LEAST_1200` 变 `0`；波次预算被改成 ≥ 外推值 → `VERDICT_BUDGET_INSUFFICIENT` 变 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 波次失败事实 | Issue #3338 正文（`ran too long (11m0s)` / `660.015s`） | 原文核对，`class: test` / `shape: package-level` / 零用例名 |
| 失败区间零 Go 改动 | `git diff --stat c4c50afd659eac8dd68971bd0890bbccf1a27169..32f796d99e61c3fbd4191eb291edc362043b15ef` | 20 文件全部 `docs/**` + `scripts/**` + `.gitignore` |
| 该包历史全绿运行时 | `docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt:3` | `ok  	tuneloop-backend/handlers	755.095s` |
| 用例规模 | `git grep -c '^func Test' <sha> -- 'backend/handlers/*_test.go'` | 882（`7e1a90f`）vs 1420（`HEAD`） |
| 夹具成本结构 | `backend/handlers/testfixtures/db.go:140-191`、`:203-266`、`template.go:80-88` | `HasTable` 循环 85 模型；逐表空探测；`TRUNCATE ... CASCADE`；11 条 seed 往返 |
| 全量预算 | `scripts/gate.sh:30-31`、`:70` | `GATE_TIMEOUT` 默认 `30m`、`-p 1` |
| 波次预算/重试/分诊 | `~/.config/opencode/scripts/gate-wave.sh:63`、`:766`、`:889-892`；`~/.config/opencode/docs/ops/gate-wave.md` | 660s 实测 vs 600s 重试 vs 默认 10m；分诊无 budget 类 |
| 波次日志采集 | `~/.config/opencode/scripts/gate-run.sh:295-299` | `--command` 的 stdout/stderr 全部进波次日志 → `--stream` 可行 |
| 本节点执行位置 | `bash ~/.config/opencode/scripts/heavy-exec.sh --check` | `MODE=local` |
| 本节点环境缺口 | `ss -ltn`、`gh issue view #3315` | 无 `:5561` → handlers 红态；运行时取历史绿态实测（D5） |

**差异核对与损坏输入拒绝**

- Issue 正文的 `wave commit` / `range` / 包名与 `git log` 一致；区间内零 Go 改动，无需修正正文。
- `docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt` 是历史产物：**只读引用，禁止修改**（R3 的输入真值）。
- `scripts/gate.sh` 若在 `/work` 期间被其他分支并发改动（`git log -1 -- scripts/gate.sh` 出现新提交）→ 先 `git merge --ff-only origin/develop` 再继续；冲突或语义冲突 → `root_cause: plan_gap` 回 Architect，不得静默覆盖。
- 桩 `go` 若被真实 `go` 抢先（PATH 顺序错）→ R1 会实测到真实全量，判据必须**红**（`R1_SLOWEST_SEC` 非 755），不得把红当绿。

**工具预检（light 边界）**

- 本轮只用 `gh` / `git` / `grep` / `sed` / `ls` / `ss`；未运行 `go build`、`go test`、`make`、全量 pre-ready，未创建 worktree。
- `/work` 的重命令（R1/R2/R3 内的 stub 与 git grep、以及 pre-ready 的 P5 全量）必须经 `~/.config/opencode/scripts/heavy-run.sh --` 逐命令持锁；`scripts/gate.sh` 自身不加锁（沿用 #3315 的 D3）。
- **产物对账需要两遍**：`verify_lib_finish` 校验的是**全部 3 行**，单行首次生成时其余产物尚不存在 → 首遍会含 `BAD_ARTIFACT:` 且末行 `RESULT: FAIL`。正确顺序：按 R1→R2→R3 各生成一次，再按同一顺序重跑一遍覆盖，最终提交的 3 份产物每份都以 `RESULT: PASS` 结尾。
- pre-ready P5：按 #3315 的既有环境口径执行（`--full-gate-cmd 'bash scripts/gate.sh'`，基线差分），不得把「13 个既有环境红」当成本单判据；本单零 Go 改动，P5 只作为回归兜底。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------|
| **D1** 预算唯一来源交回仓库：`scripts/gate.sh` 增加 `--stream` + 预算报告，波次改用它 | Architect | #3315 已把全量命令的单一来源定为 `scripts/gate.sh`；波次当前绕过它（默认 `go test ./...` 无 `-timeout`）导致本次假红；`gate-run.sh` 把命令 stdout 整体入日志，故 `--stream` 足以保留分诊所需的 `--- FAIL:` | 若 Owner 选择只改主机 cron 的 `-timeout` 字面量：R1/D2 的第 3 段需回 Architect 重写（预算会继续散落在主机配置里，本单价值降级为文档） |
| **D2** 预算规则 = 「≥ 2 × 实测最慢包运行时」 | Architect | 2× 给用例增长留一档余量；当前最慢包 755s（历史）→ 外推 1215s → 建议 ≥ 45m；`gate.sh` 默认 30m 在绿态下仍够用（1215s < 1800s），但余量仅 32% → 由 `WARN:GATE_BUDGET_TIGHT`（60% 阈值）提前预警 | 若 Owner 要求固定 30m 不预警：删除 `BUDGET_OK` 告警路径 → R1 的两条断言失效，需 Rev 2 |
| **D3** 波次分诊/默认预算缺口不在本仓修 | Architect | 跨仓边界：修改对象是 `~/.config/opencode/scripts/gate-wave.sh`；已立 `HiJohns/opencode#453` | 若要求本单跨仓混改：回 Architect 拆单，禁止在同一分支改两个仓库 |
| **D4** 不做本机现测运行时（红态不代表绿态） | Architect | 本节点无 beaconiam（`:5561` 未监听）→ handlers 红态运行时会低估；历史绿态实测（755.095s）+ 用例规模（882→1420）外推可复现 | 若 Owner 要求现测：先 provisioning beaconiam + 建库（另立单），Rev 2 恢复绿态测量行 |
| **D5** 主机 cron 改为 `bash scripts/gate.sh --stream` 属运维动作 | Architect | 主机配置不在仓库内，Developer 无权限；按 Step 5.5 由 `/review` 收尾立 `waitForConfirm` 跟踪单（`scripts/ops-followup.sh`），不手建 | 若不立跟踪单：波次仍按旧命令运行，#3338 会以相同指纹再次立项（禁止静默收口） |
| **D6** 该包运行时增长另立 `#3339` | Architect | 3 周 +61% 用例、外推 ≈1215s；性能/库隔离改造与「预算与分诊」是两个工作流 | 若要求合并处理：超出 3 文件上限，必须拆单 |
| **D7** `WARN:CHECK_UNKNOWN_TAG status:todo` / `from:gate` | Architect | 两个标签仅标注状态与来源，不派生检查模块 | 已登记（本行），不静默忽略 |
| **D8** R3 用 `VERDICT_BUDGET_INSUFFICIENT` 而非「运行时测量值」作为判据 | Architect | 判据必须在任何节点确定性可复现；运行时测量值随机器/环境漂移，不能进合同期望值 | 若要求合同断言实测秒数：需固定机器指纹与绿态前置（D4 的 provisioning），另立单 |

## Out of Scope

- **不改 `backend/**`**：本单零 Go 代码/测试改动；不优化 `testfixtures`、不改用例、不调 `-p`。
- **不修改 `~/.config/opencode/**`**：波次分诊、`P4_TIMEOUT`、默认命令属跨仓（D3 / opencode#453）。
- **不改主机 cron / 波次配置**：属运维动作，收尾立 `waitForConfirm` 跟踪单（D5）。
- **不做 handlers 运行时性能改造**：另立 `#3339`（D6）。
- **不改历史证据**：`docs/evidence/2456/**` 只读引用（R3 输入真值）。
- **不新增全包测量行**：`go test ./handlers` 全包运行由 P5 全量覆盖（D5），避免重复测量。
- **不改 `scripts/gate.sh --print` 的既有消费面**：P15 / pre-ready 的 `FULL_GATE_CMD` / `GATE_PARALLEL` / `GATE_TIMEOUT` 解析保持不变。

### Files（变更文件清单）

- `scripts/gate.sh`
- `docs/ops/gate-wave-budget.md`
- `scripts/verify-3338.sh`
- `docs/evidence/3338/plan.md`
- `docs/evidence/3338/claim-base.json`
- `docs/evidence/3338/evidence.json`
- `docs/evidence/3338/pre-ready-3338.json`
- `docs/evidence/3338/R1-gate-budget.txt`
- `docs/evidence/3338/R2-budget-doc.txt`
- `docs/evidence/3338/R3-budget-gap.txt`

### Workload

- Size: M
- Basis: 3 个实现/文档文件（改 `scripts/gate.sh`、新增 `docs/ops/gate-wave-budget.md`、新增 `scripts/verify-3338.sh`）+ 3 条证据行；零 Go 改动、零 migration、零前端、零跨仓改动；重命令只有 pre-ready P5 一次全量（既有口径）
- Confidence: high

## Dependencies

无

### 关联 follow-up（不阻塞本单）

仓库侧三项改动（`scripts/gate.sh` / `docs/ops/gate-wave-budget.md` / `scripts/verify-3338.sh`）互相独立且不依赖其它 Issue。以下为已归档的关联项：

- `HiJohns/opencode#453` — 波次分诊与默认预算缺口（跨仓，本单不修改；见 D3）
- `HiJohns/tuneloop#3339` — handlers 包运行时增长（性能/隔离，另立单；见 D6）
- 运维跟踪单 — 主机 cron 改 `bash scripts/gate.sh --stream`（收尾时由 `/review` 经 `scripts/ops-followup.sh` 建立；见 D5）

*Model: opencode-go/deepseek-v4.1-flash*

