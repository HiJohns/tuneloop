# 波次 gate 预算（gate-wave budget）

> 来源：#3338 —— 波次单包预算（660s）小于 `tuneloop-backend/handlers` 的历史全绿运行时
> （755.095s），任何「绿包」都会被稳定判红（`*** Test killed with quit: ran too long`）。
> 本文固定预算事实、规则、波次接线与处置方式；预算的**唯一来源**是仓库内
> `scripts/gate.sh` 的 `GATE_TIMEOUT`。

## 1. 事实表

| 事实 | 值 | 可复现来源 |
|---|---|---|
| handlers 历史全绿运行时 | **755.095s**（882 个用例，`-p 1`，同主机） | `docs/evidence/2456/reverify-2456-20261123T221231Z/full-gate.txt:3` |
| 当前 handlers 用例数 | **1434**（快照；排除 `TestMain`） | `git grep -h '^func Test' -- 'backend/handlers/*_test.go' \| grep -v '^func TestMain(' \| wc -l` |
| 按用例规模外推运行时 | **≈1228s**（`755 × 1434 / 882`，取整） | 同上两行 |
| 波次单包预算（失败实测） | **660s**（`ran too long (11m0s)`，`FAIL tuneloop-backend/handlers 660.015s`） | Issue #3338 正文 |
| 缺口 | **≈568s**（外推运行时 − 波次预算） | 上两行相减 |
| 仓库全量预算（唯一来源） | `GATE_TIMEOUT` 默认 `30m`，`-p 1` | `scripts/gate.sh` |

**结论**：预算（660s）**小于**运行时（755s 实测 / ≈1215s 外推）时，失败形态必然是
「进程被看门狗 quit」，它与用例断言无关；把它当代码缺陷立项（`bug` + `from:gate`）
是结构性假红。

## 2. 规则

1. **超时必须 ≥ 2 × 实测最慢包运行时**。当前最慢包 755s（历史绿态实测）→ 外推 1215s
   → 下限 `2 × 1215 ≈ 2430s`；仓库默认 `30m`（1800s）在现有规模下仍可容纳单包运行，
   但余量仅约 32%，由 `WARN:GATE_BUDGET_TIGHT` 提前预警（见第 4 段）。
2. **预算的唯一来源在仓库**：`scripts/gate.sh` 的 `GATE_TIMEOUT`（单包/门禁超时都在
   这里定义一次）。波次、P5、批次 gate 只消费它，不得在主机配置或调用包装里再写一份
   `-timeout` 字面量。
3. **预算告警不改变退出码**：`BUDGET_OK=0` 只是预警，绿色结果不得因为预算紧张被改红；
   预算是否充足由第 4 段的处置动作回答。
4. **失败形态优先于用例名**：`--- FAIL:` 是代码/测试问题；`ran too long` /
   `Test killed with quit` 是预算或环境问题，先核对本文事实表，再决定是否立代码单。

## 3. 波次接线

波次（`~/.config/opencode/scripts/gate-wave.sh` 的 `--command`）**必须**改为调用仓库
入口，而不是自己拼 `go test ./...`：

```bash
--command 'bash scripts/gate.sh --stream'
```

- `--stream` 让被测命令的原始输出（含 `--- FAIL: <Test>`）同时写 stdout，消费方的日志/适配器才能
  保留分诊与基线差分所需的失败行；token 行（`FULL_SUITE_EXIT=` 等）不匹配包汇总行，不干扰包块切片。
- **凡是解析失败行的消费方都必须带 `--stream`**：波次分诊、`pre-ready` 的 P5（`gate-run.sh` 的
  go 适配器从命令 stdout 解析 `--- FAIL:` / `FAIL <pkg>`）都是这一类。P5 的调用口径：
  `--full-gate-cmd 'bash scripts/gate.sh --stream'`。
- 预算调整**只**改仓库内的 `GATE_TIMEOUT`，不在主机 cron 里重复定义。
- **波次/批次只允许 `--scope all`**（#3357）：`--scope changed` 是**单 Issue 实现期
  反馈档**（L1，只跑改动包与反向依赖），只能由实现者在本机手动跑；
  **不得**写进波次的 `--command`、`batch-gate.sh` 的默认命令，也不得作为批次/发布
  证据引用。默认 `--scope all` 行为逐字不变（见
  `docs/ops/gate-design-review.md` D1 与机器块的 `scope_default: all`）。
- 不带 `--stream` 时 `scripts/gate.sh` 的 stdout 只有 token（原始输出在 `--log`），
  只适用于不需要失败行的调用方。`batch-gate.sh` 的默认命令是
  `bash scripts/gate.sh --stream`（#3345）：它用自身捕获的日志统计失败数并做基线差分，
  不带 `--stream` 时日志里没有任何失败行，`--baseline` 会退化成假绿
  （失败集恒为空 → 打印 `GATE PASS (baseline-diff: no new failures)` 并 `exit 0`）。

## 4. 观测与处置

`scripts/gate.sh` 每次执行结束都输出预算报告：

| token | 含义 |
|---|---|
| `SLOWEST_PKG` | 本次最慢包（无汇总行时 `none`） |
| `SLOWEST_PKG_SEC` | 最慢包耗时（整数秒；无汇总结时 `0`） |
| `GATE_BUDGET_LIMIT_SEC` | `GATE_TIMEOUT` 折算的秒数 |
| `BUDGET_MARGIN_PCT` | 最慢包占预算的百分比（取整，无耗时行时 `0`） |
| `BUDGET_OK` | `1` = 余量充足；`0` = 触及阈值 |

当出现 `WARN:GATE_BUDGET_TIGHT` 或 `BUDGET_OK=0`：

1. **先调仓库预算**：按实测最慢包上调 `GATE_TIMEOUT`（≥ 2 × 最慢包），提交到
   `scripts/gate.sh` 所在 Issue；
2. **再同步波次侧重试预算**：`~/.config/opencode/scripts/gate-wave.sh` 的 P4 重试超时
   （跨仓，见 `HiJohns/opencode#453`）不得小于首次运行的包预算；
3. **回填事实表**：把本次 `SLOWEST_PKG` / `SLOWEST_PKG_SEC` / `BUDGET_MARGIN_PCT` 写回
   第 1 段（该包运行时的唯一权威来源仍是绿态实测，不是红态快速失败）。

包运行时持续增长（用例数线性外推已经超过单包预算）属于性能/测试库隔离问题，另立
`HiJohns/tuneloop#3339` 跟踪，不在本文范围内解决。

## 4.1 预算与运行时解耦评估（#3340）

**现状**：波次的单包预算 `GATE_WAVE_P4_TIMEOUT`（默认 600s，`HiJohns/opencode` `scripts/gate-wave.sh:63`）是**固定常量**；仓库侧的预算唯一来源是 `scripts/gate.sh` 的 `GATE_TIMEOUT`（默认 30m）。两者没有耦合，于是同一份运行时会在两处得到不同结论（#3338 的 660s 假红就是这样产生的）。

**#3340 带来的变化**：`tuneloop-backend/handlers` 现在可以按 worker（测试进程）分片（`GATE_HANDLERS_SHARDS`，每个分片一个独立 clone 库）。单包墙钟 ≈ 串行运行时 / 有效分片数 + 模板克隆开销，即运行时**随分片数变化**；固定预算无法同时适配 `N_eff=1` 与 `N_eff=2`：

- 预算按串行值设定 → 分片后过松，进程真挂起时要等到超时才暴露；
- 预算按分片值设定 → `GATE_HANDLERS_SHARDS=1` 回退时过紧，绿包被判红。

**评估结论（不改波次代码，仅建议）**：

1. 波次应**消费仓库预算**：读 `scripts/gate.sh --print` 报告的 `GATE_TIMEOUT` 折算秒数，或直接使用同源配置；
2. 若必须保留主机侧兜底，下限取 `max(2 × 实测最慢包, 显式配置值)`，并在超时信息里区分「预算不足」与「用例失败」；
3. 预算调整仍只在仓库 `scripts/gate.sh` 发生，波次侧不得再写一份 `-timeout` 字面量（`min_budget_rule` 的同一原则）。

上游跟踪 Issue：`HiJohns/opencode#455`（本单只建 Issue，不改 `HiJohns/opencode` 代码）。

## 5. 机器可判定块

<!-- gate-wave-budget:v1
wave_command: bash scripts/gate.sh --stream
batch_gate_command: bash scripts/gate.sh --stream
scope_default: all
min_budget_rule: 2x_slowest_pkg
budget_source: scripts/gate.sh GATE_TIMEOUT
slowest_pkg: tuneloop-backend/handlers
slowest_pkg_sec_known: 755
slowest_pkg_samples_then: 882
slowest_pkg_samples_now: 1434
slowest_pkg_samples_cmd: git grep -h '^func Test' -- 'backend/handlers/*_test.go' | grep -v '^func TestMain(' | wc -l
wave_budget_sec_known: 660
perf_followup: HiJohns/tuneloop#3339
opencode_followup: HiJohns/opencode#453
-->

- `wave_command`：波次必须调用的仓库入口（含 `--stream`）。
- `batch_gate_command`：批次 gate 的默认命令（同样含 `--stream`，否则 `--baseline` 假绿）。
- `min_budget_rule`：预算下限（≥ 2 × 实测最慢包）。
- `budget_source`：预算唯一来源（`scripts/gate.sh` 的 `GATE_TIMEOUT`）。
- `slowest_pkg_sec_known` / `slowest_pkg_samples_then` / `slowest_pkg_samples_now`：
  历史绿态实测与用例规模（用于第 1 段外推，回填时同步更新）。
- `slowest_pkg_samples_cmd`：`slowest_pkg_samples_now` 的可复现命令（用例数会随合并漂移，禁止只写死数字）。
- `wave_budget_sec_known`：失败波次的单包预算（#3338 实测）。
