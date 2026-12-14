# Gate 设计与吞吐治理（#3357 决策记录）

> 本文是 Gate 分层 / 测试影响分析（TIA）/ 证据有效性的**决策记录与口径唯一权威**。
> 规格本体见 `docs/ops/gate-design-review-v3.1.md`（V3.1 冻结版）；与本文冲突时以 V3.1
> 为准，本文只记录 Step 1 的落地决策（D1–D12）、事实表与机器可判定块。
> 涉及仓库：`HiJohns/tuneloop`（`scripts/gate.sh` 等）、跨仓后续见 `HiJohns/opencode#469`。

## 1. 事实表

所有数字都在本树按命令现算（`HEAD` 处），禁止照抄 Issue 正文的快照值。

| 事实 | 值 | 可复现命令 |
|---|---|---|
| handlers 测试文件数 | **433** | `git ls-tree -r HEAD --name-only backend/handlers \| grep -c '_test\.go$'` |
| handlers 顶级用例数 | **1450** | `git grep -c '^func Test' HEAD -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s}'` |
| handlers `t.Skip` 数 | **21** | `git grep -c 't\.Skip' HEAD -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s}'` |
| handlers Issue 编号测试文件数 | **343** | `git ls-tree -r HEAD --name-only backend/handlers \| grep '_test\.go$' \| grep -cE '_[0-9]{3,5}_test\.go$'` |
| handlers `t.Parallel` 调用数 | **0** | `git grep -c 't\.Parallel' HEAD -- 'backend/handlers/*_test.go' \| awk -F: '{s+=$NF} END {print s+0}'` |
| 包级并行度（唯一来源） | **1** | `scripts/gate.sh` 的 `PARALLEL="${GATE_GO_PARALLEL:-1}"` |
| 预算唯一来源 | `GATE_TIMEOUT`（默认 `30m`） | `scripts/gate.sh`；口径见 `docs/ops/gate-wave-budget.md` |

**与 Issue 正文的差异**：Issue #3357 正文记录的是 2026-12-12 快照（421 / 1409 / 330）。
本表以实测为准；机器块 `handlers_*` 键必须与实仓逐项相等（`scripts/verify-3357.sh r12`
的 `R12_FACTS_MATCH_LIVE`）。

## 2. 结果模型与 assurance

`status` 只表示「本次选定测试的执行结果」，不代表质量门禁；下游必须同时读
`level` / `required_level` / `decision_status` / `assurance` / `combination_assurance`。

| level | compile | changed_packages | reverse_dependencies | business_integration | full_regression |
|---|---|---|---|---|---|
| `L0`（纯文档 / 无 Go 执行） | not_verified | not_verified | not_verified | not_verified | not_verified |
| `L1`（`--scope changed`） | verified | verified | verified | not_verified | not_verified |
| `L3`（`--scope all`） | verified | verified | verified | verified | verified |

- `decision_status` 判定顺序（确定性）：执行器/环境错误 → `UNKNOWN`；无 decision /
  无 owner override → `UNVERIFIED`（即使测试通过）；`L0` → `NOT_APPLICABLE`；被测命令
  失败 → `INSUFFICIENT`；TIA `incomplete` / 升级 / `unresolved_changes` 非空 →
  `INSUFFICIENT`；`required_level=L3` 且 `combination_assurance != verified_by_L3` →
  `INSUFFICIENT`；其余 → `SATISFIED`。
- 执行器错误的具体形态（第 1 条的可达实现）：被测命令**未能启动**——`go` 不可执行
  （`ERROR:GATE_EXECUTOR_NOT_FOUND`）或构建进程创建失败（`ERROR:GATE_EXECUTOR_SPAWN_FAILED`，
  退出码 127）→ `status=ERROR` + `decision_status=UNKNOWN`（ad-hoc 仍按第 2 条记
  `UNVERIFIED`），`gate-evidence-lint.sh --require-formal` 判 `REJECT:execution_error`。
  不得把它记成 `FAIL/INSUFFICIENT`：那会把环境问题伪装成代码问题。
- `assurance` 描述「该等级要求的验证轴是否被实际执行」，失败本身由 `status` +
  `decision_status` 承载（不用 `assurance` 表达 PASS/FAIL，否则 schema 无法与 level
  自洽）。
- `combination_assurance` 默认 `not_verified`；只有真跑全量（L3）才置
  `verified_by_L3`（L2 落地后才可能出现 `verified_by_L2`）。局部证据不能相加推导
  跨模块组合正确性。
- 观测 token 必须与**实际执行**一致：`GATE_CMD` 打印该 level 真实执行的命令
  （`changed`/L1 是 `go build ./...` + 闭包包定向用例 + 全包编译冒烟，不是
  `FULL_GATE_CMD`）；`GATE_PACKAGE_SCOPE`（`module` / `closure` / `none`）+
  `GATE_PACKAGE_LIST`（`module` 记 `./...`）描述真实范围，`GATE_PACKAGES` 只作为
  闭包包计数（`all` 档不枚举包，保持 `0`）。口径不一致会让分诊读错范围。

## 3. TIA 三态与升级

| 状态 | 判定（`--scope changed`） | `coverage_claim` | 处理 |
|---|---|---|---|
| `complete` | 改动全部可归属到 `go list` 包；无模块根包改动；无未解析依赖 | `exact` | 定向用例（L1） |
| `conservative` | 改动命中模块根包（`package main` 于模块根）：无人 import 它，但接线波及它 import 的包 | `over_approximation` | 闭包 ∪ 根包 `.Deps`；`expansion_rules=["root_package_dependency_closure"]` |
| `incomplete` | `backend/` 下非 `*.go`、`backend/go.mod`/`go.sum`、或 `*.go` 落在包目录之外 | `unknown` | **必须升级 L3**，`decision_status=INSUFFICIENT` |

- `unresolved_dependencies` 非空 → **必须** `incomplete`；`conservative` 必须至少一条
  `expansion_rules`；`complete` 不得有二者（`gate-evidence-lint.sh` 强制）。
- 闭包规则：`changed_pkgs` 经 `go list` 的 `Deps` 反向传递闭包；任何非根包改动都
  把模块根包（二进制入口）纳入范围（集成接线点），但**不**因此把状态标成
  `conservative`。
- 预算：选中包数 > `GATE_L1_MAX_PACKAGES`（默认 8）→ 升级 L3
  （`escalation_reason=budget_exceeded`），**不删包**继续报 L1。
- `omitted` 不是常量承诺：升级 L3 时为空；无法执行的影响必须写进
  `unresolved_changes` 并让 `decision_status=INSUFFICIENT`（`omitted_policy: record_never_silent`）。

## 4. Execution Evidence v1 与 Applicability

- `gate.sh --evidence-out FILE`（或 `GATE_EVIDENCE_OUT`）**显式**写证据；默认不写
  （避免写脏仓库、破坏批次 clean-tree 前置）。
- 必填字段：`schema_version` / `evidence_id` / `commit` / `base` / `scope_requested` /
  `scope` / `level` / `required_level` / `status` / `decision_status` /
  `tia{status,unresolved_dependencies,expansion_rules,coverage_claim}` / `escalated` /
  `escalation_reason` / `assurance{5 维}` /
  `combination_assurance{status,covered_interfaces,covered_flows}` / `packages` /
  `package_dirs` / `omitted` / `unresolved_changes` / `non_go_impacts` /
  `test_selector` / `selector_revision` / `runner_revision` / `environment_revision` /
  `config_hash` / `flow_contract_revision` / `formal` /
  `decision{source,decision_id,decision_hash,required_level,scope,expires_at}` /
  `owner_override` / `duration_sec` / `max_rss_mb` / `rss_source` / `host_load1` /
  `pg_connections` / `timestamp`。
- `evidence_id = gate-<commit12>-<level>-<fingerprint12>`；`fingerprint` 不含时间戳
  （同输入同 ID）。字段集与枚举由 `scripts/gate-evidence-lint.sh` 校验；`formal=false`
  与 `decision_status=UNVERIFIED` 必须成对出现。
- Applicability v0（`scripts/gate-applicability.sh`）三态 `APPLICABLE` / `INVALID` /
  `UNKNOWN`（`assessor_revision=applicability-v0`）：证据 commit 必须是目标 commit
  祖先；证据包闭包被 diff 触及 → `INVALID`；`selector_revision` / `runner_revision`
  变化 → `INVALID`；环境无法证明等价 → `UNKNOWN`。**`UNKNOWN` 永不当作
  `APPLICABLE`**（CLI 返回 3，调用方不得写成布尔分支）。
- 全量证据（`--scope all`）的 `package_dirs=["backend"]`：backend 内任何 diff 都会
  使该证据 `INVALID`（保守但正确）。
- `flow_contract_revision`：Step 1 记录 `null`，字段存在且可被 L2 填充。

## 5. L3 单飞锁与 Join

- 执行路径（`--print` 与 `L0` 除外）先取 **repo 级** `flock`：锁键 =
  `sha256(git-common-dir|origin-url)` 前 12 位，同仓所有 worktree 共用一把锁；目录
  `GATE_LOCK_DIR` 优先，默认 `${OPENCODE_STATE_DIR:-$HOME/.local/state/opencode}/locks`，
  不可写时回退 `<repo>/tmp/gate-locks` + `WARN:GATE_LOCK_DIR_FALLBACK`。
- 阻塞排队，上限 `GATE_L3_LOCK_TIMEOUT`（默认 3600s）；超时 `ERROR:GATE_L3_LOCK_TIMEOUT`
  + `exit 75`（调用方按「延后」处理）。锁文件写 `owner_pid` / `scope` / `commit` /
  `started_at`；进程被杀由内核释放 fd（不用裸 PID 判活）。
- 与 host scope 锁不互斥：两者不同文件、不同语义；加锁顺序恒为 host → repo，无反向
  获取，无死锁。
- **Join 去重的前提是 `--evidence-out`**：没有证据可引用的调用一律执行（避免静默
  跳过）。相同 fingerprint 的后来请求订阅 leader（`GATE_JOIN=joined`），leader
  异常退出（pid 失活或 lease 过期）由等待者接管（`GATE_JOIN=takeover`），已完成且
  证据仍在 → 复用（`GATE_JOIN=reused`）。
- **fingerprint 必须含 commit**（对 D5/D8 的收紧）：
  `sha256(scope|base|commit|packages|selector_revision|runner_revision|config_hash|decision_hash)`。
  否则不同 commit 的同样 scope/config 会被当成同一执行任务，跨 commit 复用证据是
  错误结论。Join 状态在**证据落地之后**才收口（否则等待者会看到「completed 但证据
  不存在」而重复执行）。
- 去重与跨等级复用是两套机制：不同 scope/level → 不同 fingerprint，只走
  Applicability 判断。

## 6. 非 Go 映射

`scripts/gate-impact-map.sh` 是唯一分类器（`verify-request.sh` 与 `gate.sh` 共用）：

| 类别 | 路径 | action | 默认处理 |
|---|---|---|---|
| `go_package` | `backend/**/*.go`（可归属包） | `l1_candidate` | L1 候选（闭包） |
| `high_risk` | `**/*.sql`、`backend/database/migrations/**`、`docs/spec/api/**`、`docs/spec/events/**`、`*.env.example`、`scripts/cadenza/**` | `escalate_l3` | `required_level=L3` |
| `frontend_manual` | `frontend-pc/**`、`frontend-mobile/**` | `manual_required` | `covered=not_verified` |
| `ops_script` | `scripts/**`、`Makefile*`、`.github/**` | `smoke_required` | `covered=not_verified` |
| `docs_only` | `docs/**`、`*.md` | `l0_ok` | L0 |
| `unresolved` | 其余一切（含未知扩展名、`backend/` 下非 Go、无法归属的 `*.go`） | `escalate_l3_unknown` | `unresolved_changes` + L3 |

硬规则：任何改动不得默认忽略（分类器对每条输入都输出一行）；高风险类别不能只走
L1；`decision.non_go_impacts[]` 逐路径列出并带 `covered` 状态。
改动集口径：`git diff --name-only <base>` **并** `git ls-files -o --exclude-standard`，
并排除 gate 自身产物（`tmp/gate-*.log`、`tmp/gate-shards-*`、`tmp/selftest-*`）——
`verify-request.sh` 与 `gate.sh` 必须同口径，否则 `changed_files_hash` 会对不上。

## 7. VaaS 决策边界

- 强制路径：`scripts/verify-request.sh` → `verification-decision-v1` →
  `gate.sh --decision FILE` → Execution Evidence。
- `gate.sh` 校验：文件可读且 JSON 合法、`schema_version` 正确、未过期、`commit` 与
  HEAD 一致、`scope`/`required_level` 合法、**`scope` 与本次请求（`--scope`）一致**
  （不一致 → `ERROR:GATE_DECISION_SCOPE_MISMATCH`，不得跨档接受而跳过
  `changed_files_hash`）、`selector_revision=tia-v1`、
  `runner_revision` 与执行器一致、`decision_hash` 重算一致、`changed_files_hash` 与
  当前改动集一致。任一失败 → `ERROR:GATE_DECISION_*` + exit 2，**不执行、不取锁、
  不写证据**。
- 无 decision：`formal=false` + `decision_status=UNVERIFIED` +
  `WARN:GATE_ADHOC_NO_DECISION`；下游 `gate-evidence-lint.sh --require-formal` 拒绝
  （exit 3）。
- 不得降级：执行 level = `max(scope 推导档, decision.required_level)`。
- Agent 不能自选正式测试集：`test_selector` 由 scope/level 派生（`tia-v1`），不读
  命令行自定义集合。
- Owner 豁免：`--owner-override FILE`（`owner-override-v1`：`owner` / `reason` /
  `scope` / `commit` / `timestamp` / `expires_at` / `override_hash`）→ 写入证据的
  `owner_override` 块，`formal=true`，证据文件名带 `.owner-override.` 段，不覆盖正常
  decision 证据。
- **诚实边界**：Phase 1 没有 OS/权限隔离，Agent 仍可直接执行 `gate.sh`；本单只保证
  「无 decision 的正式证据不可产生/不可被正式门禁引用」，不得宣传为已强制隔离。

## 8. L2 契约格式

格式与 `contract_revision` / `missing_test_policy` 语义见
`docs/ops/gate-flow-contract.md`（本单只冻结格式，不落 flow 文件、不接线到 gate）。

## 9. 决策 D1…D12

### D1 Scope 政策

`all`（默认）逐字不变（level `L3`）；`changed` 是 Step 1 的**单 Issue 实现期反馈档**
（`L1`，无 Go 改动时 `L0`）。Step 1 不接 P5 / 波次 / 批次
（`changed_p5_wiring: follow-up`，`HiJohns/opencode#469`）；这不是长期口径，Phase 2
允许 P5 分遍 scope（HEAD `changed` / baseline `all`）后再接入。单 Issue 既有吞吐通道
（`### Batch Gate Reference`、`Gate Scope: local` + `Gate-Board`）不变。

### D2 TIA 三态与升级

见 §3。三态严格语义 + `unresolved` 非空即 `incomplete` + 预算超限升级 + `omitted`
不得静默。

### D3 结果模型与 assurance

见 §2。`status + level + required_level + decision_status + assurance +
combination_assurance`；枚举与判定顺序固定。

### D4 L3 单飞锁

见 §5。`gate.sh` 自持 repo 级 `flock`（阻塞、超时 75、元数据、`--print`/`L0` 除外）。

### D5 Evidence v1 与 Applicability v0

见 §4。字段 / ID 规则 / 三态；`UNKNOWN` 永不 `APPLICABLE`；`flow_contract_revision`
字段存在。

### D6 Evidence 组合规则

见 §2 与 V3.1 §3。只能合并局部覆盖；跨模块组合必须 L2/L3；默认 `not_verified`。

### D7 VaaS 决策边界

见 §7。decision 校验、ad-hoc 标记、禁止降级、Owner 豁免留痕、Phase 1 诚实边界。

### D8 去重 Join

见 §5。同 fingerprint 订阅 leader、锁竞争不重跑、异常接管、与跨等级复用分离、需要
证据落地才参与 Join。

### D9 非 Go 映射

见 §6。六类 + action + unresolved 升级；单实现双消费。

### D10 L2 契约格式

见 `docs/ops/gate-flow-contract.md`。8 键模板 + `contract_revision` 规则 +
`missing_test_policy`；Step 1 不落 flow。

### D11 实施顺序与阶段边界

`S1 → S2/S3/S6/S8`；`S1 + S2 → S4`；`S4 → S7`；`S5` 独立；`S9` 最后。后续阶段
不得反向改变 Step 1 的规则语义。

### D12 未知标签与资源阈值

`size:M` / `perf` 不在 `prompts/checks/index.tsv`，不派生检查模块（已登记，不静默
忽略）；max RSS / host load 的**判定阈值**由 Owner/ops 在 Phase 0 实测后写入决策
文档——本单只观测并输出，不设阈值、不改变退出码。

## 10. 路线与归属

| 内容 | 归属 |
|---|---|
| Step 1（本单）：S1–S9 | `HiJohns/tuneloop#3357` |
| P5 分遍 scope（HEAD `changed` / baseline `all`）、`.opencode-full-gate` | `HiJohns/opencode#469` |
| 测试退役 / 去重 | `HiJohns/tuneloop#3358` |
| 测试库隔离 / 分片与包内并行 | `#3340` / `#3339` |
| L2 flow 落地、Applicability 扩展、VaaS 服务、Scheduler | Phase 2+（各单独立项） |

Step 1 **不做**：独立 Scheduler 服务、DB 分片/包内并行（`-p 1` 保留）、完整
Unit/Integration 分类改造、全量 L2 flow、改变默认 `--scope all` 行为。

## 11. 机器可判定块

<!-- gate-scope:v1
scope_default: all
scope_values: all|changed
changed_consumers: local_feedback
changed_p5_wiring: follow-up
changed_p5_wiring_issue: HiJohns/opencode#469
changed_closure: reverse_deps
compile_smoke: go_test_run_empty
levels: L0|L1|L3
result_model: status+level+required_level+decision_status+assurance+combination_assurance
decision_status_values: SATISFIED|INSUFFICIENT|UNKNOWN|NOT_APPLICABLE|UNVERIFIED
formal_requires_decision: true
adhoc_formal: false
adhoc_decision_status: UNVERIFIED
downgrade_policy: refuse
owner_override: traced
tia_states: complete|conservative|incomplete
incomplete_policy: escalate_l3
budget_overflow_policy: escalate_l3_insufficient
omitted_policy: record_never_silent
assurance_dimensions: compile,changed_packages,reverse_dependencies,business_integration,full_regression
combination_assurance_values: not_verified|verified_by_L2|verified_by_L3
l3_lock: flock_per_repo
l3_lock_source: scripts/gate.sh
l3_lock_timeout_default_sec: 3600
join_policy: same_fingerprint_join
join_vs_reuse: separate
non_go_mapping: go_package,high_risk,frontend_manual,ops_script,docs_only,unresolved
unresolved_policy: escalate_or_insufficient
evidence_schema: gate-evidence-v1
evidence_emit: --evidence-out
evidence_emit_default: none
applicability_schema: gate-applicability-v0
applicability_values: APPLICABLE|INVALID|UNKNOWN
unknown_policy: never_applicable
l2_contract: documented_only
l2_contract_revision: required
l2_flow_contract_revision_recorded: true
step1_tasks: S1|S2|S3|S4|S5|S6|S7|S8|S9
test_retirement_issue: HiJohns/tuneloop#3358
handlers_test_files: 433
handlers_top_tests: 1450
handlers_skips: 21
handlers_issue_files: 343
handlers_parallel_calls: 0
-->

- `scope_default` / `scope_values`：默认档与合法值；`changed` 只用于单 Issue 反馈。
- `result_model` / `decision_status_values`：下游必须同时读 level、required_level、
  decision_status、assurance、combination_assurance。
- `l3_lock*`：repo 级 `flock` 的唯一实现点是 `scripts/gate.sh`。
- `evidence_schema` / `evidence_emit*`：证据默认不落盘，必须显式 `--evidence-out`。
- `unknown_policy`：Applicability `UNKNOWN` 永不当作可复用。
- `handlers_*`：§1 事实表的机器镜像（`verify-3357.sh r12` 逐项与实仓比对）。

## 12. 关联

- 规格：`docs/ops/gate-design-review-v3.1.md`（V3.1 冻结）
- 波次/预算：`docs/ops/gate-wave-budget.md`
- L2 契约：`docs/ops/gate-flow-contract.md`
- 实现：`scripts/gate.sh`、`scripts/gate-impact-map.sh`、
  `scripts/gate-evidence-lint.sh`、`scripts/gate-applicability.sh`、
  `scripts/verify-request.sh`、`scripts/verify-3357.sh`
- 证据：`docs/evidence/3357/R1..R12`
