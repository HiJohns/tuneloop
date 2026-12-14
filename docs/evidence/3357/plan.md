## Accepted Plan (Rev 3)

Issue: #3357 — [Design Review][Architect] Gate 分层、测试影响分析与证据有效性
Checks-Index: v1

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "size:M,code:go,doc,perf" --files "scripts/gate.sh,scripts/gate-impact-map.sh,scripts/gate-evidence-lint.sh,scripts/gate-applicability.sh,scripts/verify-request.sh,scripts/verify-3357.sh,docs/ops/gate-design-review.md,docs/ops/gate-design-review-v3.1.md,docs/ops/gate-flow-contract.md,docs/ops/gate-wave-budget.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> - `WARN:CHECK_UNKNOWN_TAG size:M`、`WARN:CHECK_UNKNOWN_TAG perf`：两标签不在 `prompts/checks/index.tsv`，不派生检查模块；登记于 Decision Lock（D12），不静默忽略。
> - `WARN:CHECK_CAP dropped=reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,contract-check.md,external-api-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED reachability`（内联：R2/R3/R4/R6/R7/R8/R9/R11 每条夹具都直接调用真实脚本入口执行，不依赖生产数据前置）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：坏输入 fail-closed exit 2，见 R5；`UNKNOWN` 不得当 `APPLICABLE`，见 R9）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：本单零 migration / 零 DDL）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档清单零改动，见 `## Core Update`）。
> - 本轮只读：`gh` / `git show|log|grep|ls-tree` / `grep` / `sed` / `awk` / `wc` / `jq`；**未**运行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，**未**创建仓库 worktree（light 边界）。
> - 审计上下文：`audit_head=origin/develop@295f40ff8`（本地 `develop` 落后于该提交，全部事实按 `origin/develop` 读取）；`opencode_ref=origin/main`（`gate-run.sh` / `pre-ready-check.sh` / `plan-lint.sh` 的唯一权威）。
> - 规格权威：Issue 正文（V3.1 冻结版，§0–§11）+ 评论 #6（`<!-- gate-design-v3.1-frozen -->`）+ 评论 #7（`<!-- plan-gap:v1 -->`）。本计划的 Rev 3 覆盖 Rev 2；Rev 1 / Rev 2 不得作为实施依据。

## 对 plan-gap（评论 #7）的逐项处置

| # | plan-gap 要求 | 本计划落点 |
|---|---|---|
| 1 | 结果模型加 `required_level` / `decision_status` / `combination_assurance` | D3 + 实现 3（`gate-evidence-lint.sh`）+ R1 |
| 2 | Evidence/Applicability 字段（`evidence_id` / `selector_revision` / `runner_revision` / `omitted` / `flow_contract_revision`）；`UNKNOWN` 不得当 `APPLICABLE`；`assessor_revision` | D5 + 实现 3/4 + R9 |
| 3 | VaaS 执行边界（`verification_decision`；无 decision = ad-hoc `formal:false` / `UNVERIFIED`；不得降级/自选正式测试集；Owner 豁免独立留痕） | D7 + 实现 2/5 + R6 |
| 4 | Evidence 组合规则（只能合并局部覆盖，跨模块组合必须 L2/L3） | D6 + 实现 3 + R1 |
| 5 | 去重 Join（相同 fingerprint 订阅同一执行；锁竞争 ≠ 重跑；异常接管；去重与跨等级复用分开） | D8 + 实现 5 + R8 |
| 6 | 非 Go 改动映射（Go package → non-Go impact → manual → unresolved；高风险 → L2/L3 或 `not_verified`） | D9 + 实现 1 + R11 |
| 7 | L2 契约 `contract_revision` / `flow_contract_revision`；Step 1 只冻结格式与 `missing_test_policy` | D10 + 实现 6 + R12 |
| 8 | 实施顺序：架构约束先定；Step 1 按 §9 S1–S9 与验收条件落矩阵 | 见「实施顺序」+ 矩阵 R1–R12（`R12_STEP1_TASKS=9`） |
| 9 | D1 澄清：Step 1 暂不接 P5，Phase 2 接入，不得冻结成长期口径 | D1（`changed_p5_wiring: follow-up`） |
| 10 | D2 澄清：`omitted` 不得恒空承诺；预算/分析缺口要记录并升级或 `INSUFFICIENT` | D2 + R7（`omitted_policy: record_never_silent`） |
| 11 | D7 澄清：L2 契约补 `contract_revision`；`missing_test_policy` 在 Step 1 冻结 | D10 + `docs/ops/gate-flow-contract.md` + R12 |

## 现状核对（只读，按 `origin/develop`）

| 对象 | 现状 | 位置 |
|---|---|---|
| 全量入口 | `GO_CMD="go build ./... && go test ./... -count=1 -timeout ${TIMEOUT} -p ${PARALLEL}"`，无 scope 选择 | `origin/develop:scripts/gate.sh:92` |
| 并行度唯一来源 | `PARALLEL="${GATE_GO_PARALLEL:-1}"` | `origin/develop:scripts/gate.sh:41` |
| 自锁 | 明确不自锁：注释写「调用方负责 host 锁」 | `origin/develop:scripts/gate.sh:14-16` |
| `--print` | 只输出 `FULL_GATE_CMD` / `GATE_PARALLEL` / `GATE_TIMEOUT` / `TEST_DB_TARGET` + `RESULT: PASS` | `origin/develop:scripts/gate.sh:96-107` |
| 预算报告 | `SLOWEST_PKG(_SEC)` / `GATE_BUDGET_LIMIT_SEC` / `BUDGET_MARGIN_PCT` / `BUDGET_OK`，只告警不改退出码 | `origin/develop:scripts/gate.sh:135-165` |
| 批次入口 | 默认 `CMD='bash scripts/gate.sh --stream'`，判定 fail-closed | `origin/develop:scripts/batch-gate.sh:30`、`:172-211` |
| 波次/预算口径 | 波次命令 = `bash scripts/gate.sh --stream`；预算唯一来源 = `gate.sh` 的 `GATE_TIMEOUT`；机器块 `<!-- gate-wave-budget:v1 -->` 无 scope 键 | `origin/develop:docs/ops/gate-wave-budget.md:36-56`、`:83-95` |
| P5 命令解析 | 已统一到 `gate-command.sh`，本仓解析到 `bash scripts/gate.sh --stream`；HEAD 与 baseline **顺序**各建 clean worktree | `~/.config/opencode` `origin/main:scripts/pre-ready-check.sh:1448-1460`、`:1500-1532` |
| 既有验收工具 | `verify-3315.sh`（并行度字面量 + 批次默认命令）、`verify-3338.sh`（`--print` 契约与预算 token）、`verify-3345.sh`（fail-closed） | `origin/develop:scripts/verify-3315.sh`、`verify-3338.sh`、`verify-3345.sh` |
| handlers 规模 | 426 个 `*_test.go`、1435 个 `top-level func Test`、34 处 `t.Skip`、335 个 Issue 编号文件、0 处 `t.Parallel` | 下表复现命令 |
| 决策文档 | `docs/ops/gate-design-review.md`、`docs/ops/gate-design-review-v3.1.md`、`docs/ops/gate-flow-contract.md` **均不存在** | `git cat-file -e origin/develop:docs/ops/...` → MISSING |
| 证据目录 | `docs/evidence/3357/` 不存在 | `ls` → 无目录 |

复现命令（本轮实测；`/work` 必须在 fix 树上重跑后写入机器块，不得照抄）：

```bash
git ls-tree -r origin/develop --name-only backend/handlers | grep -c '_test\.go$'                                   # 426
git grep -c '^func Test' origin/develop -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s}'          # 1435
git grep -c 't\.Skip' origin/develop -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s}'             # 34
git ls-tree -r origin/develop --name-only backend/handlers | grep '_test\.go$' | grep -cE '_[0-9]{3,5}_test\.go$'    # 335
git grep -c 't\.Parallel' origin/develop -- 'backend/handlers/*_test.go' | awk -F: '{s+=$NF} END {print s+0}'       # 0
```

## 架构决策（V3.1 Step 1，实现前锁定）

### D1 Scope 政策：`all` 逐字不变；`changed` 是 Step 1 的本地反馈档，P5 接入后置

- `scripts/gate.sh` 新增 `--scope all|changed`（默认 `all`，等价 `GATE_SCOPE`）与 `--base REF`（优先于 `GATE_BASE`）。
- `all`：`GO_CMD` / `FULL_GATE_CMD` 与现状**逐字不变**（含 `-timeout ${TIMEOUT}` 与 `-p ${PARALLEL}`），level=`L3`。
- `changed`：`go build ./...`（全量编译）+ 闭包包定向用例 + 全包编译冒烟；level=`L1`（无 Go 改动时 `L0`）。
- **Step 1 不接 P5 / 波次 / 批次**（`changed_p5_wiring: follow-up`，跨仓 `HiJohns/opencode#469`）；这只是 Step 1 的发布边界，**不是**长期口径：Phase 2 允许 P5 分遍 scope（HEAD `changed` / baseline `all`）后再接入。
- 单 Issue 既有吞吐通道不变：`### Batch Gate Reference`（P15 采信）与 `Gate Scope: local + Gate-Board`（#2651）。

### D2 TIA 三态严格语义与升级规则

| 状态 | 判定（`--scope changed`） | `coverage_claim` | 处理 |
|---|---|---|---|
| `complete` | 改动全部是可归属到 `go list` 包的 `backend/**/*.go`；无模块根包改动；无未跟踪遗漏 | `exact` | 闭包内定向用例 |
| `conservative` | 改动命中模块根包（`package main` 于模块根）：它无人 import，但接线波及所有被它 import 的包 | `over_approximation` | 闭包 ∪ 根包 `.Deps`；`expansion_rules=["root_package_dependency_closure"]`；超预算升级 |
| `incomplete` | 存在 `backend/` 下非 `*.go` 改动、`backend/go.mod|go.sum` 改动、或 `*.go` 落在任何包目录之外 | `unknown` | **必须升级 L3**；不得当作 `conservative` |

硬规则（V3.1 §1）：

1. `unresolved_dependencies` 非空 → **必须** `incomplete`；`conservative` 必须至少一条 `expansion_rules`；`complete` 不得有二者。
2. **`omitted` 不是常量承诺**：`omitted[]` 记录「被有意排除、未执行的包/用例」及原因。升级 L3 时 `omitted=[]`；若实现无法执行某类影响（如非 Go 高风险路径），必须写入 `unresolved_changes[]` 且 `decision_status=INSUFFICIENT`——**不得省略后继续报 SATISFIED**。
3. 预算：选中包数 > `GATE_L1_MAX_PACKAGES`（默认 `8`）→ 升级 L3（`escalation_reason=budget_exceeded`），**不**删包继续报 L1。
4. 选择规则版本化：`selector_revision=tia-v1`，写入 decision 与 evidence。

### D3 结果模型：`status + level + required_level + decision_status + assurance + combination_assurance`

| level | compile | changed_packages | reverse_dependencies | business_integration | full_regression |
|---|---|---|---|---|---|
| `L0`（纯文档，无 Go 执行） | not_verified | not_verified | not_verified | not_verified | not_verified |
| `L1`（`changed`） | verified | verified | verified | not_verified | not_verified |
| `L3`（`all`） | verified | verified | verified | verified | verified |

- `decision_status` 枚举：`SATISFIED` / `INSUFFICIENT` / `UNKNOWN` / `NOT_APPLICABLE`（正式证据），外加 ad-hoc 专用 `UNVERIFIED`（V3.1 §2.3.4；**正式证据永不携带 `UNVERIFIED`**）。
- 判定顺序（确定性）：
  1. 执行器/环境错误（被测命令未启动、JSON/决策损坏）→ `status=ERROR`、`decision_status=UNKNOWN`；
  2. 无 decision / 无 owner override → `formal=false`、`decision_status=UNVERIFIED`（即使测试通过）；
  3. `level=L0` → `NOT_APPLICABLE`；
  4. 被测命令失败 → `INSUFFICIENT`；
  5. `tia=incomplete` 或 `escalated=1` 或 `unresolved_changes` 非空 → `INSUFFICIENT`（升级执行仍标 INSUFFICIENT：决策要求的层级没有被原样满足，下游必须重新授权或显式接受 L3 证据，不得把它当作 L1 决策满足）；
  6. `required_level=L3` 且 `combination_assurance != verified_by_L3` → `INSUFFICIENT`；
  7. 其余 → `SATISFIED`。
- 硬规则：`status: PASS` **只代表本次选定测试通过**；下游必须同时读 `level` / `required_level` / `decision_status` / `assurance` / `combination_assurance`。

### D4 L3 单飞锁：由 `gate.sh` 执行入口自身保证

- 所有**执行**路径（`--print` 与 `L0` 除外）先取 repo 级 `flock`，持 fd 到进程结束（内核释放，不用裸 PID 判活）。
- 锁键 = `sha256(git-common-dir|origin-url)` 前 12 位 → 同仓所有 worktree（P5 的 HEAD/baseline、主树、批次）共用一把锁。
- 目录：`GATE_LOCK_DIR` 优先，默认 `${OPENCODE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/opencode}/locks`；不可写时回退 `${ROOT}/tmp/gate-locks` + `WARN:GATE_LOCK_DIR_FALLBACK`。
- 阻塞排队，上限 `GATE_L3_LOCK_TIMEOUT`（默认 3600s）；超时 `ERROR:GATE_L3_LOCK_TIMEOUT` + `exit 75`（调用方按「延后」处理）。
- 锁文件写 `owner_pid` / `scope` / `commit` / `started_at`；`--print` 不取锁、不建锁文件、不建目录。
- `flock` 不可用 → `WARN:GATE_LOCK_UNAVAILABLE` + `GATE_LOCK=none`（明确降级，不假装已加锁）。

### D5 Execution Evidence v1 + Applicability v0

- `gate.sh --evidence-out FILE`（或 `GATE_EVIDENCE_OUT`）**显式**写 `gate-evidence-v1` JSON；默认不写（避免写脏仓库、破坏 `dirty=false` 与批次 clean-tree 前置）。
- 字段（缺一即 schema 失败）：`schema_version`、`evidence_id`、`commit`、`base`、`scope_requested`、`scope`、`level`、`required_level`、`status`、`decision_status`、`tia{status,unresolved_dependencies,expansion_rules,coverage_claim}`、`escalated`、`escalation_reason`、`assurance{5 维}`、`combination_assurance{status,covered_interfaces,covered_flows}`、`packages[]`、`omitted[]`、`unresolved_changes[]`、`non_go_impacts[]`、`test_selector`、`selector_revision`、`runner_revision`、`environment_revision`、`config_hash`、`flow_contract_revision`、`formal`、`decision{source,decision_id,decision_hash,required_level,scope,expires_at}`、`owner_override`、`duration_sec`、`max_rss_mb`、`rss_source`、`host_load1`、`pg_connections`、`timestamp`。
- `evidence_id = gate-<commit12>-<level>-<fingerprint12>`，`fingerprint = sha256(scope|base|packages|selector_revision|runner_revision|config_hash|decision_hash)` → 同输入同 ID（不含时间戳）。
- `runner_revision = sha256(gate.sh)` 前 12 位、`environment_revision = uname -srm`、`config_hash = sha256(排序后的有效配置串)`。
- Applicability v0（`scripts/gate-applicability.sh`）：`APPLICABLE` / `INVALID` / `UNKNOWN`，`assessor_revision=applicability-v0`；证据 commit 必须是目标 commit 祖先、`diff` 触及证据包闭包 → `INVALID`、selector/runner revision 变化 → `INVALID`、environment 变化无法证明等价 → `UNKNOWN`；**`UNKNOWN` 永不当作 `APPLICABLE`**（CLI 对 UNKNOWN 返回 3，不是 0）。
- `flow_contract_revision`：Step 1 记录 `null`（尚无 flow 实例）；字段存在且可被 L2 填充。

### D6 Evidence 组合规则

- 多份 Evidence 只能合并**局部覆盖**；A 验证模块 X、B 验证模块 Y **不能**推导 X+Y 的组合正确性。
- `combination_assurance.status` 默认 `not_verified`；只有实际执行全量（L3）才能置 `verified_by_L3`（L2 落地后才有 `verified_by_L2`）。
- 跨模块组合风险（接口/共享状态/缓存/事务/事件）必须由 L2/L3 覆盖；L1 证据不得把组合标为已覆盖。
- 批次 L3 证据可覆盖批次内组合风险，但必须验证 Issue fix commit / 文件范围在批次内（Phase 2 的 Applicability 扩展，本单只锁规则）。

### D7 VaaS 执行边界（Phase 1 的诚实边界）

- 强制路径：`scripts/verify-request.sh`（生成 `verification-decision-v1`）→ `gate.sh --decision FILE`（校验）→ Execution Evidence。
- `gate.sh` 校验：文件存在且 JSON 合法、未过期、`commit` 与 HEAD 一致、`scope/required_level` 合法、`selector_revision` / `runner_revision` 与执行器一致、`decision_hash` 重算一致、`changed_files_hash` 与当前改动一致。任一失败 → `ERROR:GATE_DECISION_*` + exit 2，**不执行、不取锁、不写证据**。
- 无 decision：允许作为 ad-hoc 诊断运行，`formal=false` + `decision_status=UNVERIFIED`，并 `WARN:GATE_ADHOC_NO_DECISION`；下游 `gate-evidence-lint.sh --require-formal` 拒绝（exit 3）。
- 不得降级：执行 level = `max(scope 推导档, decision.required_level)`；decision 要求 L3 时传 `--scope changed` 只会被升级到 L3（`escalation_reason=decision_required_level`），不会被降级。
- Agent 不能自选正式测试集：正式证据的 `test_selector` 只能来自 decision（`selector_revision=tia-v1` 派生）；手工 `--selector` 不被接受。
- Owner 豁免：`--owner-override FILE`（`owner-override-v1`：`owner` / `reason` / `scope` / `commit` / `timestamp` / `expires_at` / `override_hash`）→ 写入 evidence 的 `owner_override` 块，`formal=true`，`evidence_id` 纳入 `override_hash`，生成**独立**证据文件命名（`owner-override` 段），不覆盖正常 decision 证据。
- 诚实边界：Phase 1 无 OS/权限隔离，Agent 仍可直接调 `gate.sh`；本单只保证「无 decision 的正式证据不可产生/不可被正式门禁引用」，不得宣传为已强制隔离。

### D8 去重是 Join，不只是 Lock

- `fingerprint` 与 D5 相同（含 scope/level 派生量）；相同 fingerprint 的后来请求**订阅** leader 执行（`GATE_JOIN=joined`），不重复跑被测命令。
- 锁竞争 ≠ 重跑：等待者先在 join 状态目录查同 fingerprint 的 `running` 任务；有则 Join，无则排队取锁后成为 leader。
- leader 异常退出：等待者按 `pid` 失活或 `lease_until` 过期接管（`attempt` 递增 + fencing），`GATE_JOIN=takeover`。
- 去重与跨等级复用是两套机制：不同 scope/level → 不同 fingerprint，只能走 D5 的 Applicability 判断。
- Phase 1 用锁文件 + join 状态 JSON（`state` / `leader` / `attempt` / `evidence_path` / `lease_until` / `waiters`），不要求服务。

### D9 非 Go 改动映射（单实现，双消费）

`scripts/gate-impact-map.sh` 是唯一分类器（`verify-request.sh` 与 `gate.sh` 共用）：

| 类别 | 路径 | 默认处理 |
|---|---|---|
| `go_package` | `backend/**/*.go`（可归属包） | L1 候选（闭包） |
| `high_risk` | `backend/database/migrations/**`、`**/*.sql`、DDL、`docs/spec/api/**`、`.env.example`、部署模板、事件/队列 schema | **required_level=L3** + `unresolved_changes` 若无法验证 |
| `frontend_manual` | `frontend-pc/**`、`frontend-mobile/**` | `manual_required`（Step 1 不执行前端门禁）→ `not_verified` |
| `ops_script` | `scripts/**`、`Makefile*` | `smoke_required` → `not_verified` |
| `docs_only` | `docs/**`、`*.md` | `l0_ok` |
| `unresolved` | 其余一切（含未知扩展名、无法归属的 `*.go`） | `escalate_l3_unknown` + 写入 `unresolved_changes` |

硬规则：任何改动**不得默认忽略**；`decision.non_go_impacts[]` 必须逐路径列出（含 `covered` 状态）；高风险类别不能只走 L1。

### D10 L2 业务流契约格式 v0（只冻结，不落地）

- `docs/ops/gate-flow-contract.md` 固定模板键：`flow` / `owner` / `contract_revision` / `triggers` / `required_tests` / `environment{database,iam,messaging}` / `criticality` / `missing_test_policy`。
- `contract_revision` 递增规则：`triggers` / `required_tests` / `environment` 任一变化必须 +1；Evidence 记录 `flow_contract_revision`；同一 commit 在不同 contract revision 下的 L2 结果不视为相同。
- `missing_test_policy`：`block`（默认，缺测试即阻塞）/ `warn`（记录并降级）；Step 1 冻结语义，不落 flow 文件、不接线到 gate。

### D11 实施顺序与阶段边界

```text
S1 → S2 / S3 / S6 / S8
S1 + S2 → S4
S4 → S7
S5 独立
S9 最后
```

- 架构约束（D1–D10）在本单锁死；后续阶段只实现该阶段能力，**不得反向改变** Step 1 的规则语义。
- Step 1 不做：独立 Scheduler 服务、DB 分片/包内并行（`-p 1` 保留）、完整 Unit/Integration 分类改造、全量 L2 flow、改变默认 `--scope all`。

### D12 未知标签与资源阈值

- `size:M` / `perf` 不在 `prompts/checks/index.tsv` → 不派生模块，按内联最小步骤执行并登记。
- max RSS / host load 的**判定阈值**由 Owner/ops 在 Phase 0 实测后写入决策文档；本单只**观测并输出**，不设阈值、不改变退出码。

## 变更设计（实现前锁定）

### 实现 1 `scripts/gate-impact-map.sh`（新增，唯一分类器）

- 用法：`gate-impact-map.sh --path <repo 相对路径>` → `<category>\t<action>`；`--file <列表文件>` → `<path>\t<category>\t<action>`。
- 类别/动作见 D9；未知一律 `unresolved`/`escalate_l3_unknown`（fail-closed，不返回空）。
- 未知参数/不可读输入 → exit 2。

### 实现 2 `scripts/verify-request.sh`（新增，decision 生产者）

- 用法：`verify-request.sh --scope all|changed [--base REF] [--level auto|L0|L1|L3] [--commit REF] [--ttl SEC] [--out FILE]`。
- 计算：`commit`（默认 HEAD）、`base`（changed 路径解析：`--base` → 否则 `git merge-base HEAD origin/main`，失败 exit 2）、改动集（`git diff --name-only <base> -- .` **并** `git ls-files -o --exclude-standard`，`LC_ALL=C sort -u`）、`changed_files_hash`、逐路径 `gate-impact-map.sh` 分类。
- `required_level` 推导：含 `high_risk` 或 `unresolved` → `L3`；仅 `docs_only` → `L0`；仅 `go_package` → `L1`；其余（frontend/ops）→ `L3` 且对应 impact `covered=not_verified`。`--level L3` 只能抬高，不能降低。
- 输出 `verification-decision-v1` JSON：`schema_version`、`decision_id`、`commit`、`base`、`scope`、`required_level`、`selector_revision=tia-v1`、`runner_revision`、`changed_files_hash`、`non_go_impacts[]`、`unresolved_changes[]`、`created_at`、`expires_at`、`decision_hash`（对去掉自身的规范化 JSON 求 sha256）。
- 默认输出 `tmp/gate-decision.json`；`--out -` 打印到 stdout。坏输入 exit 2。

### 实现 3 `scripts/gate-evidence-lint.sh`（新增，v1 schema 与正式性判定）

- `--evidence FILE`：校验 D5 必填键、枚举取值、assurance 与 level 一致、`combination_assurance` 枚举、`omitted`/`unresolved_changes` 为数组、`evidence_id` 形状。通过 `EVIDENCE: PASS` + exit 0；失败逐行 `EVIDENCE:<reason>` + exit 1；输入不可读 exit 2。
- `--evidence FILE --require-formal`：`formal=false` 或 `decision_status` ∈ {`UNVERIFIED`,`UNKNOWN`,`INSUFFICIENT`} → `REJECT:<reason>` + exit 3；`SATISFIED` 通过；`NOT_APPLICABLE` 仅当 `level=L0` 通过；带 `owner_override` 且 `formal=true` 通过。**UNKNOWN 永不通过**。

### 实现 4 `scripts/gate-applicability.sh`（新增，Applicability v0）

- 用法：`gate-applicability.sh --evidence FILE --target-commit REF [--json-out FILE]`；打印 `APPLICABILITY:<STATUS>`；exit 0=APPLICABLE、1=INVALID、3=UNKNOWN、2=用法/基础设施。
- 规则见 D5；`--json-out` 写 `gate-applicability-v0`（`assessor_revision`、`evidence_id`、`evidence_commit`、`target_commit`、`status`、`reason`、`checks{ancestor,diff_touches_closure,revision_match}`）。

### 实现 5 `scripts/gate.sh`（扩展；既有行为逐字保留）

1. 参数/Env：`--scope` / `--base` / `--evidence-out` / `--decision` / `--owner-override`（对应 `GATE_SCOPE` / `GATE_BASE` / `GATE_EVIDENCE_OUT` / `GATE_DECISION` / `GATE_OWNER_OVERRIDE`）；未知参数仍 exit 2；`--scope` 非法 → `ERROR:GATE_SCOPE_INVALID` + exit 2。
2. 既有校验（`GATE_TIMEOUT` 折算、`GATE_GO_PARALLEL` 整数、`GATE_BUDGET_TIGHT_PCT` 0–100）与 `PARALLEL="${GATE_GO_PARALLEL:-1}"` 字面量**不动**；预算报告解析**不动**。
3. `all`：`GO_CMD` / `FULL_GATE_CMD` 逐字不变；level=`L3`；不解析 BASE、不调用 `go list`。
4. `changed`：解析 BASE → 改动集（含未跟踪）→ `go list` 包表（`( cd "$ROOT/backend" && go list -f '{{.Dir}}|{{.ImportPath}}|{{join .Deps " "}}' ./... )`，失败 `ERROR:GATE_SCOPE_LIST_FAILED` + exit 2）→ TIA 三态（D2）→ 闭包 → 预算判级 → 命令：
   - `L0`：不执行 Go；
   - `L1`：`go build ./...` + 定向包用例 + 全包编译冒烟；
   - 升级/L3：`all` 的命令。
5. 决策校验（D7）在执行前完成，失败不取锁、不执行、不写证据。
6. 自锁（D4）+ Join（D8）在执行前完成；Join 命中时不执行被测命令、直接引用 leader 证据（`GATE_JOIN=joined|reused|takeover`）。
7. 观测：既有 `DURATION_SEC` 保留；新增 `MAX_RSS_MB` + `RSS_SOURCE=gnu-time|none`（`GATE_TIME_BIN` 可覆盖，默认 `/usr/bin/time`，缺失即 `none`/`0`，不得伪造）、`HOST_LOAD1`（`/proc/loadavg`）、`PG_CONNECTIONS`（`GATE_PG_CONN_CMD` 输出整数，未配置为 `none`）。
8. 证据（D5）：执行结束按 `--evidence-out` 原子写（临时文件 + `mv`）；`--print` 不写。
9. 新增 stdout token（既有 token 一个不删、语义不变）：`GATE_SCOPE_REQUESTED`、`GATE_SCOPE`、`GATE_LEVEL`、`GATE_REQUIRED_LEVEL`、`GATE_DECISION_STATUS`、`GATE_COMBINATION_ASSURANCE`、`GATE_BASE`、`GATE_TIA_STATE`、`GATE_ESCALATED`、`GATE_ESCALATION_REASON`、`GATE_OMITTED`、`GATE_UNRESOLVED`、`GATE_PACKAGES`、`GATE_PACKAGE_LIST`、`GATE_CMD`、`COMPILE_SMOKE`、`GATE_LOCK`、`GATE_JOIN`、`GATE_FORMAL`、`GATE_EVIDENCE`、`GATE_FINGERPRINT`、`MAX_RSS_MB`、`RSS_SOURCE`、`HOST_LOAD1`、`PG_CONNECTIONS`；`FULL_GATE_CMD` / `GATE_PARALLEL` / `GATE_TIMEOUT` / `TEST_DB_TARGET` / `GATE_LOG` / `FULL_SUITE_EXIT` / `SLOWEST_PKG*` / `BUDGET_*` / `RESULT:` 全部保留。
10. `--print`：不执行被测命令、不取锁、不建目录、不写证据；`all` 路径不调用 `go list`；`changed` 路径只解析 BASE + 包表 + 闭包后打印 token（元数据，不是测试执行）。

### 实现 6 文档

1. `docs/ops/gate-design-review-v3.1.md`：按 Issue 正文 §0–§11 冻结入库（`Status: **FROZEN（2026-12-12）**`、`Base: V3`、`Supersedes: Rev 1/Rev 2`），S1–S9 任务表与依赖顺序逐条保留。
2. `docs/ops/gate-design-review.md`：本单决策记录（口径唯一权威）。章节顺序固定：`# Gate 设计与吞吐治理（#3357 决策记录）` → `## 1. 事实表`（5 项 handlers 统计 + `-p 1` + 预算唯一来源，每行附复现命令）→ `## 2. 结果模型与 assurance` → `## 3. TIA 三态与升级` → `## 4. Execution Evidence v1 与 Applicability` → `## 5. L3 单飞锁与 Join` → `## 6. 非 Go 映射` → `## 7. VaaS 决策边界` → `## 8. L2 契约格式` → `## 9. 决策 D1…D12`（每节 `### D<n> …`）→ `## 10. 路线与归属` → `## 11. 机器可判定块` → `## 12. 关联`。
3. `docs/ops/gate-flow-contract.md`：L2 契约模板 + `contract_revision` 规则 + `missing_test_policy` 语义 + 机器块 `<!-- gate-flow-contract:v1 -->`（见 R12）。
4. `docs/ops/gate-wave-budget.md`：§3 追加「波次/批次只允许 `--scope all`；`--scope changed` 只用于单 Issue 实现期反馈，不得写进 `--command`、`batch-gate.sh` 或其计划引用块」；机器块新增 `scope_default: all`（不改既有键、不加 `|`）。

机器块键（`docs/ops/gate-design-review.md`，R12 逐键断言）：

```text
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
handlers_test_files: <实测>
handlers_top_tests: <实测>
handlers_skips: <实测>
handlers_issue_files: <实测>
handlers_parallel_calls: <实测>
-->
```

### 实现 7 `scripts/verify-3357.sh`（新增，确定性证据 runner）

- 结构照 `scripts/verify-3345.sh`：`set -uo pipefail`、`. "$SCRIPT_DIR/verify-lib.sh"`、`verify_lib_provenance 3357` 开头、`verify_lib_finish 3357` 收尾；子命令 `r1`…`r12`，缺参数/未知 case → exit 2。
- 夹具：`mktemp -d "${WORK_BASE:-$REPO/tmp}/verify-3357-XXXXXX"`，`git init -b main` + 1 次提交 + `git update-ref refs/remotes/origin/main HEAD`；复制真实 `gate.sh` / `gate-impact-map.sh` / `gate-evidence-lint.sh` / `gate-applicability.sh` / `verify-request.sh` 到夹具 `scripts/`；`backend/go.mod`（`module tuneloop-backend`）；6 个包：`backend/main.go`（`package main`，import `services`）、`backend/models/pricing.go`、`backend/services/svc.go`（import `models`）、`backend/handlers/order.go`（import `models`）、`backend/util/str.go`、`backend/cmd/tool/main.go`。
- 桩 `go`（PATH 首位，`<fixture>/bin/go`）：`list` 打印 `Dir|ImportPath|Deps`（稳定排序；`STUB_LIST_FAIL=1` → exit 1）；`build` / `test` 把 `go <args>` 追加到 `$STUB_LOG` 后 exit `${STUB_EXIT:-0}`（`STUB_SLEEP=<秒>` 先 sleep，R8 用）。
- 断言用 `verify_lib_emit NAME=VALUE`（整数）；**不得**把 `gate.sh` 原始 stdout 整段 `cat` 进产物（避免把 `FULL_SUITE_EXIT=` 等全量痕迹带进证据），只 `sed -n 's/^TOKEN=//p'` 取值后转成 `R*_` token。
- 两遍流程（合同对账要求全部产物存在）：先按 `r1`…`r12` 各跑一次生成 12 份产物（首轮 `verify_lib_finish` 会因他行产物缺失判红，属预期），再按同一顺序重跑一次得到全绿 `RESULT: PASS`；`/work` 的 Work Summary 必须记录首轮红/次轮绿的实测行。

## Core Update

无：核心文档清单（`README.md` / `AGENTS.md` / `docs/spec/**` / `docs/topics/**` / `docs/cases/**` / `docs/ops/account-lifecycle.md`）零改动。本单改 `scripts/**` 与 `docs/ops/**`（非核心文档），且不放宽 `AGENTS.md` 的「批次全量」口径（`all` 逐字不变）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 S1 结果模型与 schema：`status/level/required_level/decision_status/assurance/combination_assurance` 与 TIA 字段齐全、枚举合法、assurance 随 level 变化 | `scripts/gate-evidence-lint.sh` / `scripts/gate.sh` | `bash scripts/verify-3357.sh r1` | 夹具仓三次执行（L0/L1/L3）各写一份 evidence，交给真实 lint 校验；另注入坏证据（缺键、L1 写 `business_integration=verified`、非法 `combination_assurance` 枚举） | Linux shell（确定性，无 DB/网络） | 好证据 `EVIDENCE: PASS`；坏证据 exit 1 且命中对应 `EVIDENCE:` 原因 | `docs/evidence/3357/R1-result-model.txt` |
| R2 S2 `changed` 闭包=反向依赖：只选改动包及其反向依赖，不选无关包；默认 base 可解析 | `scripts/gate.sh` | `bash scripts/verify-3357.sh r2` | 夹具仓改 `handlers` 包后提交；不传 `--base`（走默认 `origin/main`） | Linux shell（确定性） | `GATE_BASE` 解析为夹具 base sha；`GATE_PACKAGES=2`；列表含 `handlers` 与根包，不含 `models`/`services`/`util`/`cmd/tool`；`GATE_LEVEL=L1` | `docs/evidence/3357/R2-changed-closure.txt` |
| R3 S2 无 Go 改动 → `L0`：不执行任何 Go 命令，记录 `NOT_APPLICABLE` | `scripts/gate.sh` | `bash scripts/verify-3357.sh r3` | 夹具仓只改 `docs/notes.md`，用 decision 执行 `changed` | Linux shell（确定性） | 包数 0；level `L0`；桩 `go` 调用 0 次；`decision_status=NOT_APPLICABLE`；`omitted` 空 | `docs/evidence/3357/R3-changed-empty.txt` |
| R4 S1/S2 TIA 三态严格化：`complete` / `conservative`（根包扩大）/ `incomplete`（含未解析依赖必然升级且 `INSUFFICIENT`） | `scripts/gate.sh` | `bash scripts/verify-3357.sh r4` | 夹具仓三组改动：只改 `handlers` 包；改模块根包（`package main` 于模块根）；在 `backend` 下新增一个非 Go 文件（SQL 脚本） | Linux shell（确定性） | 三态各命中一次；`conservative` 包数大于 `complete` 闭包（根包与其 `.Deps` 并入）；`incomplete` 升级 L3 真跑全量且 `decision_status=INSUFFICIENT`；`unresolved_dependencies` 非空时不得标 `conservative` | `docs/evidence/3357/R4-tia-states.txt` |
| R5 S1/S2 坏输入 fail-closed：非法 scope / 不可解析 base / `go list` 失败 / decision 非法都 exit 2，且不执行、不取锁、不写证据 | `scripts/gate.sh` | `bash scripts/verify-3357.sh r5` | 夹具仓五个坏输入场景（含 `STUB_LIST_FAIL=1`、commit 不匹配的 decision） | Linux shell（确定性） | 五例 exit 2 且分别输出对应 `ERROR:GATE_*`；桩日志 0 行；无锁文件、无证据文件 | `docs/evidence/3357/R5-fail-closed.txt` |
| R6 S7 VaaS 决策边界：有效 decision → 正式证据；无 decision → ad-hoc 不可当正式；不得降级；Owner 豁免独立留痕 | `scripts/verify-request.sh` / `scripts/gate.sh` / `scripts/gate-evidence-lint.sh` | `bash scripts/verify-3357.sh r6` | 夹具仓：verify-request 生成 decision 后执行；无 decision 直接执行并写证据；decision 要求 L3 时传 `changed`；owner-override 文件执行 | Linux shell（确定性） | 正式证据 `formal=true`；ad-hoc `formal=false` 且 `decision_status=UNVERIFIED` 并被下游 exit 3 拒绝；`changed` 请求被升级到 L3；override 写入独立块且 `formal=true` | `docs/evidence/3357/R6-vaas-boundary.txt` |
| R7 S2 预算超限升级：包数超限升级 L3 并标 `INSUFFICIENT`，不删包继续报 L1 | `scripts/gate.sh` | `bash scripts/verify-3357.sh r7` | 夹具仓改 `handlers` 且置 `GATE_L1_MAX_PACKAGES=1` | Linux shell（确定性） | `GATE_ESCALATED=1`、原因 `budget_exceeded`、`GATE_LEVEL=L3`、全量命令执行 1 次、`GATE_OMITTED=none`、`decision_status=INSUFFICIENT` | `docs/evidence/3357/R7-budget-escalation.txt` |
| R8 S3 L3 单飞锁 + Join 去重：并发同 fingerprint 只执行一次并复用证据；leader 被杀可接管；不同 scope 不 Join | `scripts/gate.sh` | `bash scripts/verify-3357.sh r8` | 夹具仓并发两次 `--scope all`（桩 `go` sleep）；另跑一次 `--print`；kill leader 后重跑 | Linux shell（确定性） | 运行期锁被占用且元数据键齐全；结束后可重获；`--print` 不取锁；两并发只执行 1 次、第二个 `GATE_JOIN=joined`；接管成功；`changed` 与 `all` 不 Join | `docs/evidence/3357/R8-lock-join.txt` |
| R9 S4 Evidence v1 + Applicability v0：`evidence_id` 确定性；祖先/闭包/revision 判定；`UNKNOWN` 不被当 `APPLICABLE` | `scripts/gate-applicability.sh` / `scripts/gate-evidence-lint.sh` | `bash scripts/verify-3357.sh r9` | 夹具仓用同一输入跑两次生成证据；再对新提交、改动的闭包、篡改 revision、篡改 environment 分别评估 | Linux shell（确定性） | 两次 `evidence_id` 相同；同 commit → `APPLICABLE`；闭包被改 → `INVALID`；selector/runner 变 → `INVALID`；environment 变 → `UNKNOWN`（exit 3）且正式校验拒绝 | `docs/evidence/3357/R9-evidence-applicability.txt` |
| R10 S5 观测：时长/RSS/host load/PG 连接可解析，缺失时显式 `none`，不改变退出码 | `scripts/gate.sh` | `bash scripts/verify-3357.sh r10` | 夹具仓：`GATE_TIME_BIN` 指向桩（输出 KB）与不存在路径两例；`GATE_PG_CONN_CMD` 未配置；`STUB_EXIT=7` 一例 | Linux shell（确定性） | `DURATION_SEC`/`MAX_RSS_MB` 为整数；`RSS_SOURCE` ∈ {`gnu-time`,`none`}；`HOST_LOAD1` 为整数；`PG_CONNECTIONS=none`；失败场景退出码仍为 7 | `docs/evidence/3357/R10-observation.txt` |
| R11 S6 非 Go 映射：六类分类、高风险提升 L3、前端/脚本记为未验证、未知不静默忽略 | `scripts/gate-impact-map.sh` / `scripts/verify-request.sh` | `bash scripts/verify-3357.sh r11` | 夹具仓：分类器输入覆盖六类的路径表；verify-request 分别以 `.sql`、`frontend-pc` 路径、未知扩展名生成 decision | Linux shell（确定性） | 输出恰好 6 个类别；`.sql` → `required_level=L3`；前端路径进入 `non_go_impacts` 且 `covered=not_verified`；未知扩展名进入 `unresolved_changes`；每条输入路径都在输出中 | `docs/evidence/3357/R11-non-go-map.txt` |
| R12 S8/S9 文档与口径收口：V3.1 冻结入库、决策记录 D1–D12 + 机器块、L2 契约格式、波次 scope pin、事实值与实仓一致、批次默认命令未变 | `docs/ops/gate-design-review-v3.1.md` / `docs/ops/gate-design-review.md` / `docs/ops/gate-flow-contract.md` / `docs/ops/gate-wave-budget.md` | `bash scripts/verify-3357.sh r12` | 真实仓库文件（非夹具）；handlers 统计与机器块按本树现算并比对 | Linux shell（确定性） | `### D1`…`### D12` 各 1 次；机器块键齐全；5 个统计值与实仓逐项相等；V3.1 章节 0–11 与 S1–S9 齐全；L2 契约 8 键与 `contract_revision` 规则齐全；`batch-gate.sh` 默认命令未变且 0 处 `--scope changed`；波次机器块含 `scope_default: all` | `docs/evidence/3357/R12-docs-pin.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 夹具仓 + 真实脚本副本 + 桩 `go`；三份手工坏证据 JSON | `bash <fixture>/scripts/gate.sh --scope all --evidence-out …` 与 `bash <fixture>/scripts/gate-evidence-lint.sh --evidence …` | `docs/evidence/3357/R1-result-model.txt` |
| R2 | 夹具仓；`backend/handlers/order.go` 改动提交；`refs/remotes/origin/main` 指向 base | `bash <fixture>/scripts/gate.sh --print --scope changed` | `docs/evidence/3357/R2-changed-closure.txt` |
| R3 | 夹具仓；仅 `docs/notes.md` 变更；`verify-request` 生成 changed decision | `bash <fixture>/scripts/gate.sh --scope changed --decision … --evidence-out …`（执行分支） | `docs/evidence/3357/R3-changed-empty.txt` |
| R4 | 三组改动：`handlers` 单包；`backend/main.go`；`backend/db/schema.sql` | 前两组 `--print`，第三组执行分支 | `docs/evidence/3357/R4-tia-states.txt` |
| R5 | 五个坏输入：`--scope bogus`；`--base nosuchref`；`STUB_LIST_FAIL=1`；commit 不匹配 decision；过期 decision | `bash <fixture>/scripts/gate.sh …`（五例） | `docs/evidence/3357/R5-fail-closed.txt` |
| R6 | 夹具仓 + `verify-request.sh` decision；无 decision 一例；`--level L3` decision 配 `--scope changed` 一例；`owner-override` 一例 | 执行分支 + `gate-evidence-lint.sh --require-formal` | `docs/evidence/3357/R6-vaas-boundary.txt` |
| R7 | 夹具仓 `handlers` 改动 + `GATE_L1_MAX_PACKAGES=1` | 执行分支（断言命令为全量） | `docs/evidence/3357/R7-budget-escalation.txt` |
| R8 | 夹具仓 + `GATE_LOCK_DIR=<fixture>/locks` + `STUB_SLEEP=2` | 并发两次执行分支 + `flock -n` 探测 + `--print` + kill leader 后重跑 | `docs/evidence/3357/R8-lock-join.txt` |
| R9 | 夹具仓一次正式执行产出证据；四个评估场景（同 commit / 新 commit 触闭包 / 改 selector / 改 environment） | `bash <fixture>/scripts/gate-applicability.sh --evidence … --target-commit …` | `docs/evidence/3357/R9-evidence-applicability.txt` |
| R10 | 夹具仓 + `GATE_TIME_BIN` 桩与 `/nonexistent` 两例 + `STUB_EXIT=7` | 执行分支 | `docs/evidence/3357/R10-observation.txt` |
| R11 | 六类路径表 + 三份 decision（`.sql` / 前端 / 未知扩展名） | `bash <fixture>/scripts/gate-impact-map.sh --file …` 与 `bash <fixture>/scripts/verify-request.sh …` | `docs/evidence/3357/R11-non-go-map.txt` |
| R12 | 真实工作树：四份文档、`scripts/gate.sh`、`scripts/batch-gate.sh` | `bash scripts/verify-3357.sh r12`（真实文件 + 真实 `git` 计数） | `docs/evidence/3357/R12-docs-pin.txt` |

### Assertions

- **R1**：`R1_SCHEMA_OK=1`、`R1_KEYS_OK=1`、`R1_REQUIRED_LEVEL_OK=1`、`R1_DECISION_ENUM_OK=1`、`R1_ASSURANCE_OK=1`、`R1_COMBINATION_OK=1`；负例：缺 `decision_status` → `R1_KEYS_OK` 变 `0`；`L1` 把 `business_integration` 写 `verified` → `R1_ASSURANCE_OK` 变 `0`；`combination_assurance` 写非法枚举 → `R1_COMBINATION_OK` 变 `0`。
- **R2**：`R2_BASE_RESOLVED=1`、`R2_PKG_COUNT=2`、`R2_REVERSE_DEP=1`、`R2_EXCLUDE_UNRELATED=1`、`R2_LEVEL_L1=1`；负例：只取改动包不做反向闭包 → `R2_REVERSE_DEP` 变 `0`；按目录硬编码白名单 → `R2_EXCLUDE_UNRELATED` 变 `0`；默认 base 解析失败仍继续 → `R2_BASE_RESOLVED` 变 `0`。
- **R3**：`R3_LEVEL_L0=1`、`R3_PKG_COUNT=0`、`R3_GO_RUNS=0`、`R3_DECISION_STATUS_NOTA=1`、`R3_OMITTED_NONE=1`；负例：空闭包仍跑 Go → `R3_GO_RUNS` 变 `1`；纯文档仍报 `L1` → `R3_LEVEL_L0` 变 `0`；`omitted` 非空 → `R3_OMITTED_NONE` 变 `0`。
- **R4**：`R4_TIA_COMPLETE=1`、`R4_TIA_CONSERVATIVE=1`、`R4_CONSERVATIVE_WIDENED=1`、`R4_TIA_INCOMPLETE=1`、`R4_INCOMPLETE_ESCALATES=1`、`R4_INCOMPLETE_INSUFFICIENT=1`、`R4_UNRESOLVED_NOT_CONSERVATIVE=1`；负例：`incomplete` 当作 `conservative` 继续跑定向用例 → `R4_INCOMPLETE_ESCALATES` 变 `0`；根包改动不扩大 → `R4_CONSERVATIVE_WIDENED` 变 `0`；`unresolved_dependencies` 非空仍标 `conservative` → `R4_UNRESOLVED_NOT_CONSERVATIVE` 变 `0`。
- **R5**：`R5_BAD_SCOPE_EXIT=2`、`R5_BAD_BASE_EXIT=2`、`R5_LIST_FAIL_EXIT=2`、`R5_BAD_DECISION_EXIT=2`、`R5_NO_EXEC_ON_ERROR=1`、`R5_NO_LOCK_ON_ERROR=1`、`R5_NO_EVIDENCE_ON_ERROR=1`；负例：坏输入降级为「没有包」继续跑 → 对应 `*_EXIT` 变 `0`；先 build 再校验 → `R5_NO_EXEC_ON_ERROR` 变 `0`；先取锁再校验 → `R5_NO_LOCK_ON_ERROR` 变 `0`；错误路径仍写证据 → `R5_NO_EVIDENCE_ON_ERROR` 变 `0`。
- **R6**：`R6_FORMAL_TRUE=1`、`R6_ADHOC_FORMAL_FALSE=1`、`R6_ADHOC_UNVERIFIED=1`、`R6_DOWNSTREAM_REJECT=1`、`R6_NO_DOWNGRADE=1`、`R6_OVERRIDE_RECORDED=1`、`R6_OVERRIDE_FORMAL=1`；负例：ad-hoc 证据被下游接受 → `R6_DOWNSTREAM_REJECT` 变 `0`；decision 要求 L3 却被降到 `changed`/`L1` → `R6_NO_DOWNGRADE` 变 `0`；override 不落记录 → `R6_OVERRIDE_RECORDED` 变 `0`；override 证据 `formal=false` → `R6_OVERRIDE_FORMAL` 变 `0`。
- **R7**：`R7_ESCALATED=1`、`R7_REASON_BUDGET=1`、`R7_LEVEL_L3=1`、`R7_DECISION_INSUFFICIENT=1`、`R7_OMITTED_NONE=1`、`R7_FULL_SUITE_RUNS=1`；负例：超预算删包继续报 L1 → `R7_ESCALATED` 变 `0`；升级原因写成 `none` → `R7_REASON_BUDGET` 变 `0`；升级后仍标 `SATISFIED` → `R7_DECISION_INSUFFICIENT` 变 `0`；省略包 → `R7_OMITTED_NONE` 变 `0`。
- **R8**：`R8_LOCK_HELD=1`、`R8_LOCK_RELEASED=1`、`R8_LOCK_META_OK=1`、`R8_JOIN_SINGLE_EXEC=1`、`R8_JOIN_REUSED=1`、`R8_TAKEOVER=1`、`R8_SCOPE_SPLIT=1`；负例：去掉自锁 → `R8_LOCK_HELD` 变 `0`；不写元数据 → `R8_LOCK_META_OK` 变 `0`；并发跑两次 → `R8_JOIN_SINGLE_EXEC` 变 `0`；`changed` 与 `all` 互相 Join → `R8_SCOPE_SPLIT` 变 `0`。
- **R9**：`R9_EVIDENCE_ID_STABLE=1`、`R9_APPLICABLE=1`、`R9_INVALID_DIFF=1`、`R9_INVALID_REVISION=1`、`R9_UNKNOWN_ENV=1`、`R9_UNKNOWN_NOT_ACCEPTED=1`；负例：`evidence_id` 含时间戳 → `R9_EVIDENCE_ID_STABLE` 变 `0`；`UNKNOWN` 返回 0 或被当 `APPLICABLE` → `R9_UNKNOWN_NOT_ACCEPTED` 变 `0`；闭包被改仍判 `APPLICABLE` → `R9_INVALID_DIFF` 变 `0`。
- **R10**：`R10_DURATION_INT=1`、`R10_RSS_INT=1`、`R10_RSS_SOURCE_OK=1`、`R10_HOST_LOAD=1`、`R10_PG_NONE=1`、`R10_EXIT_UNCHANGED=1`；负例：`/usr/bin/time` 缺失却伪造 RSS → `R10_RSS_SOURCE_OK` 变 `0`；观测失败改写退出码 → `R10_EXIT_UNCHANGED` 变 `0`；`PG_CONNECTIONS` 伪造数字 → `R10_PG_NONE` 变 `0`。
- **R11**：`R11_MAP_CATEGORIES=6`、`R11_HIGH_RISK_L3=1`、`R11_FRONTEND_DECLARED=1`、`R11_UNRESOLVED_RECORDED=1`、`R11_NO_SILENT_IGNORE=1`；负例：未知扩展名被静默丢弃 → `R11_UNRESOLVED_RECORDED` 变 `0`；`.sql` 改动只走 L1 → `R11_HIGH_RISK_L3` 变 `0`；前端改动未写入 impacts → `R11_FRONTEND_DECLARED` 变 `0`。
- **R12**：`R12_DECISION_COUNT=12`、`R12_STEP1_TASKS=9`、`R12_MACHINE_BLOCK=1`、`R12_V31_SPEC_OK=1`、`R12_FLOW_CONTRACT_OK=1`、`R12_FACTS_MATCH_LIVE=1`、`R12_BATCH_NO_CHANGED=1`、`R12_WAVE_SCOPE_PIN=1`；负例：只写 11 条决策 → `R12_DECISION_COUNT` 变 `11`；照抄旧统计与实仓不一致 → `R12_FACTS_MATCH_LIVE` 变 `0`；批次默认命令写入 `changed` → `R12_BATCH_NO_CHANGED` 变 `0`；V3.1 缺章节 → `R12_V31_SPEC_OK` 变 `0`。
- **provenance**：12 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish 3357` 完成，token 唯一源是本计划 `### Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`、`FULL_SUITE_EXIT=`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3357/R1-result-model.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R2-changed-closure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R3-changed-empty.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R4-tia-states.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R5-fail-closed.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R6-vaas-boundary.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R7-budget-escalation.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R8-lock-join.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R9-evidence-applicability.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R10-observation.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R11-non-go-map.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3357/R12-docs-pin.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3357.sh r1 > docs/evidence/3357/R1-result-model.txt` | `docs/evidence/3357/R1-result-model.txt` | exit 0；首行 provenance；真实 lint 对三份好证据判 PASS、对三份坏证据判红并命中原因；必填键/枚举/assurance 一致性；末行 RESULT 行 | `R1_SCHEMA_OK=1`、`R1_KEYS_OK=1`、`R1_REQUIRED_LEVEL_OK=1`、`R1_DECISION_ENUM_OK=1`、`R1_ASSURANCE_OK=1`、`R1_COMBINATION_OK=1` | 缺 `decision_status` → `R1_KEYS_OK` 变 `0`；L1 写 `business_integration=verified` → `R1_ASSURANCE_OK` 变 `0`；非法组合枚举 → `R1_COMBINATION_OK` 变 `0` | dev |
| R2 | `bash scripts/verify-3357.sh r2 > docs/evidence/3357/R2-changed-closure.txt` | `docs/evidence/3357/R2-changed-closure.txt` | exit 0；首行 provenance；默认 base 解析出的 sha；包计数；包含/排除项；level；末行 RESULT 行 | `R2_BASE_RESOLVED=1`、`R2_PKG_COUNT=2`、`R2_REVERSE_DEP=1`、`R2_EXCLUDE_UNRELATED=1`、`R2_LEVEL_L1=1` | 去掉反向依赖闭包 → `R2_REVERSE_DEP` 变 `0`；目录白名单 → `R2_EXCLUDE_UNRELATED` 变 `0`；base 解析失败仍继续 → `R2_BASE_RESOLVED` 变 `0` | dev |
| R3 | `bash scripts/verify-3357.sh r3 > docs/evidence/3357/R3-changed-empty.txt` | `docs/evidence/3357/R3-changed-empty.txt` | exit 0；首行 provenance；包数/level；桩 `go` 调用次数；decision_status；omitted；末行 RESULT 行 | `R3_LEVEL_L0=1`、`R3_PKG_COUNT=0`、`R3_GO_RUNS=0`、`R3_DECISION_STATUS_NOTA=1`、`R3_OMITTED_NONE=1` | 空闭包仍跑 Go → `R3_GO_RUNS` 变 `1`；纯文档报 L1 → `R3_LEVEL_L0` 变 `0`；omitted 非空 → `R3_OMITTED_NONE` 变 `0` | dev |
| R4 | `bash scripts/verify-3357.sh r4 > docs/evidence/3357/R4-tia-states.txt` | `docs/evidence/3357/R4-tia-states.txt` | exit 0；首行 provenance；三态命中；包数比较；升级后 level 与全量调用次数；decision_status；末行 RESULT 行 | `R4_TIA_COMPLETE=1`、`R4_TIA_CONSERVATIVE=1`、`R4_CONSERVATIVE_WIDENED=1`、`R4_TIA_INCOMPLETE=1`、`R4_INCOMPLETE_ESCALATES=1`、`R4_INCOMPLETE_INSUFFICIENT=1`、`R4_UNRESOLVED_NOT_CONSERVATIVE=1` | incomplete 当 conservative → `R4_INCOMPLETE_ESCALATES` 变 `0`；根包不扩大 → `R4_CONSERVATIVE_WIDENED` 变 `0`；unresolved 非空仍标 conservative → `R4_UNRESOLVED_NOT_CONSERVATIVE` 变 `0` | dev |
| R5 | `bash scripts/verify-3357.sh r5 > docs/evidence/3357/R5-fail-closed.txt` | `docs/evidence/3357/R5-fail-closed.txt` | exit 0；首行 provenance；五例退出码与 ERROR 文案；桩日志行数；锁文件与证据文件是否存在；末行 RESULT 行 | `R5_BAD_SCOPE_EXIT=2`、`R5_BAD_BASE_EXIT=2`、`R5_LIST_FAIL_EXIT=2`、`R5_BAD_DECISION_EXIT=2`、`R5_NO_EXEC_ON_ERROR=1`、`R5_NO_LOCK_ON_ERROR=1`、`R5_NO_EVIDENCE_ON_ERROR=1` | 坏输入降级继续 → 对应 `*_EXIT` 变 `0`；先执行再校验 → `R5_NO_EXEC_ON_ERROR` 变 `0`；先取锁再校验 → `R5_NO_LOCK_ON_ERROR` 变 `0`；错误路径写证据 → `R5_NO_EVIDENCE_ON_ERROR` 变 `0` | dev |
| R6 | `bash scripts/verify-3357.sh r6 > docs/evidence/3357/R6-vaas-boundary.txt` | `docs/evidence/3357/R6-vaas-boundary.txt` | exit 0；首行 provenance；正式/ad-hoc 证据字段；下游退出码；降级场景 level；override 块；末行 RESULT 行 | `R6_FORMAL_TRUE=1`、`R6_ADHOC_FORMAL_FALSE=1`、`R6_ADHOC_UNVERIFIED=1`、`R6_DOWNSTREAM_REJECT=1`、`R6_NO_DOWNGRADE=1`、`R6_OVERRIDE_RECORDED=1`、`R6_OVERRIDE_FORMAL=1` | ad-hoc 被下游接受 → `R6_DOWNSTREAM_REJECT` 变 `0`；decision L3 被降级 → `R6_NO_DOWNGRADE` 变 `0`；override 无记录 → `R6_OVERRIDE_RECORDED` 变 `0`；override 非正式 → `R6_OVERRIDE_FORMAL` 变 `0` | dev |
| R7 | `bash scripts/verify-3357.sh r7 > docs/evidence/3357/R7-budget-escalation.txt` | `docs/evidence/3357/R7-budget-escalation.txt` | exit 0；首行 provenance；升级标志/原因/level；全量调用次数；omitted；decision_status；末行 RESULT 行 | `R7_ESCALATED=1`、`R7_REASON_BUDGET=1`、`R7_LEVEL_L3=1`、`R7_DECISION_INSUFFICIENT=1`、`R7_OMITTED_NONE=1`、`R7_FULL_SUITE_RUNS=1` | 删包继续报 L1 → `R7_ESCALATED` 变 `0`；原因为 none → `R7_REASON_BUDGET` 变 `0`；升级后 SATISFIED → `R7_DECISION_INSUFFICIENT` 变 `0`；省略包 → `R7_OMITTED_NONE` 变 `0` | dev |
| R8 | `bash scripts/verify-3357.sh r8 > docs/evidence/3357/R8-lock-join.txt` | `docs/evidence/3357/R8-lock-join.txt` | exit 0；首行 provenance；运行期持锁探测；元数据键；释放后重获；并发执行次数与 join 标记；接管；跨 scope 不 Join；末行 RESULT 行 | `R8_LOCK_HELD=1`、`R8_LOCK_RELEASED=1`、`R8_LOCK_META_OK=1`、`R8_JOIN_SINGLE_EXEC=1`、`R8_JOIN_REUSED=1`、`R8_TAKEOVER=1`、`R8_SCOPE_SPLIT=1` | 无自锁 → `R8_LOCK_HELD` 变 `0`；缺元数据 → `R8_LOCK_META_OK` 变 `0`；并发执行两次 → `R8_JOIN_SINGLE_EXEC` 变 `0`；跨 scope Join → `R8_SCOPE_SPLIT` 变 `0` | dev |
| R9 | `bash scripts/verify-3357.sh r9 > docs/evidence/3357/R9-evidence-applicability.txt` | `docs/evidence/3357/R9-evidence-applicability.txt` | exit 0；首行 provenance；两次 evidence_id 相等；四种 Applicability 场景的 status/exit；正式校验对 UNKNOWN 的拒绝；末行 RESULT 行 | `R9_EVIDENCE_ID_STABLE=1`、`R9_APPLICABLE=1`、`R9_INVALID_DIFF=1`、`R9_INVALID_REVISION=1`、`R9_UNKNOWN_ENV=1`、`R9_UNKNOWN_NOT_ACCEPTED=1` | id 含时间戳 → `R9_EVIDENCE_ID_STABLE` 变 `0`；UNKNOWN 当 APPLICABLE → `R9_UNKNOWN_NOT_ACCEPTED` 变 `0`；闭包被改仍 APPLICABLE → `R9_INVALID_DIFF` 变 `0` | dev |
| R10 | `bash scripts/verify-3357.sh r10 > docs/evidence/3357/R10-observation.txt` | `docs/evidence/3357/R10-observation.txt` | exit 0；首行 provenance；时长/RSS 整数性；RSS 来源枚举；host load；PG 连接；失败场景退出码；末行 RESULT 行 | `R10_DURATION_INT=1`、`R10_RSS_INT=1`、`R10_RSS_SOURCE_OK=1`、`R10_HOST_LOAD=1`、`R10_PG_NONE=1`、`R10_EXIT_UNCHANGED=1` | 缺 time 却伪造 RSS → `R10_RSS_SOURCE_OK` 变 `0`；观测改写退出码 → `R10_EXIT_UNCHANGED` 变 `0`；伪造 PG 数字 → `R10_PG_NONE` 变 `0` | dev |
| R11 | `bash scripts/verify-3357.sh r11 > docs/evidence/3357/R11-non-go-map.txt` | `docs/evidence/3357/R11-non-go-map.txt` | exit 0；首行 provenance；类别计数；高风险 required_level；前端 impact 记录；未知路径落 unresolved；输入路径全量出现；末行 RESULT 行 | `R11_MAP_CATEGORIES=6`、`R11_HIGH_RISK_L3=1`、`R11_FRONTEND_DECLARED=1`、`R11_UNRESOLVED_RECORDED=1`、`R11_NO_SILENT_IGNORE=1` | 未知扩展名被丢弃 → `R11_UNRESOLVED_RECORDED` 变 `0`；`.sql` 只走 L1 → `R11_HIGH_RISK_L3` 变 `0`；前端未写 impacts → `R11_FRONTEND_DECLARED` 变 `0` | dev |
| R12 | `bash scripts/verify-3357.sh r12 > docs/evidence/3357/R12-docs-pin.txt` | `docs/evidence/3357/R12-docs-pin.txt` | exit 0；首行 provenance；决策块计数；机器块键；任务表 S1–S9；V3.1 章节；L2 契约键；统计值对账；批次/波次 pin；末行 RESULT 行 | `R12_DECISION_COUNT=12`、`R12_STEP1_TASKS=9`、`R12_MACHINE_BLOCK=1`、`R12_V31_SPEC_OK=1`、`R12_FLOW_CONTRACT_OK=1`、`R12_FACTS_MATCH_LIVE=1`、`R12_BATCH_NO_CHANGED=1`、`R12_WAVE_SCOPE_PIN=1` | 少一条决策 → `R12_DECISION_COUNT` 变 `11`；统计与实仓不一致 → `R12_FACTS_MATCH_LIVE` 变 `0`；批次写入 changed → `R12_BATCH_NO_CHANGED` 变 `0`；V3.1 缺章节 → `R12_V31_SPEC_OK` 变 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| V3.1 冻结规格 | Issue 正文 §0–§11 + 评论 #6 `<!-- gate-design-v3.1-frozen -->` | 逐条对照 D1–D12；无一条被放宽；S1–S9 全量进入矩阵 |
| plan-gap 八项 + 三项澄清 | 评论 #7 `<!-- plan-gap:v1 -->` | 见「对 plan-gap 的逐项处置」表，11 项全部有落点 |
| 全量入口与默认并行度 | `origin/develop:scripts/gate.sh` | `PARALLEL` 默认 1、`GO_CMD` 无 scope、`--print` 分支纯净、预算块只告警 |
| 批次入口与失败语义 | `origin/develop:scripts/batch-gate.sh` | 默认 `--stream`；判定 fail-closed；本单不改 |
| P5 命令解析与判定形状 | `~/.config/opencode` `origin/main:scripts/gate-command.sh`、`pre-ready-check.sh` | 解析到 `bash scripts/gate.sh --stream`；HEAD 与 baseline 顺序执行 |
| 既有验收工具的字面量耦合 | `origin/develop:scripts/verify-3315.sh`、`verify-3338.sh`、`verify-3345.sh` | `judge_dir` 依赖 `PARALLEL="${GATE_GO_PARALLEL:-1}"` 与 batch 默认命令；`verify-3338` 依赖 `--print` 无预算 token |
| 契约对账工具 | `origin/develop:scripts/verify-lib.sh`、`scripts/contract-tokens.sh` | token 只能来自本计划合同；产物首行 provenance、末行 RESULT |
| handlers 规模 | `origin/develop`（`git ls-tree`/`git grep`） | 426 / 1435 / 34 / 335 / 0 |

**差异核对与冲突处理**

- 自锁（D4）与调用方 host 锁**不互斥**：两者锁文件不同（host 锁在 `~/.local/state/opencode/locks` 的 host scope；gate 锁按 repo 指纹），加锁顺序恒为 host→gate，无反向获取，无死锁。
- `PASS` 语义变化：V3.1 之后 `RESULT: PASS` 只代表选定测试通过；因此新增 `GATE_DECISION_STATUS`，下游必须读它。既有消费者（P5 / 批次 / 波次）仍只看 `RESULT` 与 `FULL_SUITE_EXIT`，行为不变（`all` 路径不受 `decision_status` 影响退出码）。
- Issue 正文的 3 个静态数字（421 / 1409 / 330）与实测（426 / 1435 / 335）不一致 → 以实测为准；决策文档记录实测 + 复现命令并注明「Issue 正文为 2026-12-12 快照」。
- 未跟踪文件不进 `git diff` → `changed` 改动集必须并上 `git ls-files -o --exclude-standard`，否则新增文件被漏掉。
- `--print --scope changed` 会执行 `go list`（元数据解析），与 `all` 路径「零子进程」不同；R1/R3 只对执行路径断言，避免把元数据解析误判成测试执行。

**Tool Preflight（盲区与兜底）**

| 工具/步骤 | dry-run 与覆盖 | 已知盲区 | 兜底 |
|---|---|---|---|
| `git diff --name-only <base>` + `git ls-files -o` | 覆盖已跟踪与未跟踪 | 删除文件仍以路径出现 | 删除路径按 `docs_only`/类别映射处理；R3/R4 覆盖非 Go 与新增文件 |
| `go list -f '{{.Dir}}|{{.ImportPath}}|{{join .Deps " "}}' ./...` | 桩输出 3 列，`awk -F'|'` 解析 | `.Dir` 可能是物理路径；`Deps` 不含 test-only 依赖 | `pwd -P` 归一；全包编译冒烟兜底；失败 fail-closed |
| 反向依赖闭包 | `.Deps` 已是传递闭包 | 动态 `plugin` / `go:generate` 不体现 | 落非 Go 文件 → `incomplete` 升级 |
| `flock` | 夹具内真实探测（非 mock） | 非 Linux 无 `flock` | `WARN:GATE_LOCK_UNAVAILABLE` + `GATE_LOCK=none`；R8 在 Linux 断言真实持锁 |
| `/usr/bin/time -f '%M'` | 夹具内真实调用 + 桩 | 平台缺失 | `GATE_TIME_BIN` 可覆盖；缺失 `RSS_SOURCE=none`/`MAX_RSS_MB=0`，不得伪造 |
| PG 连接观测 | `GATE_PG_CONN_CMD` 显式注入 | 无 cmd 时无法得知 | 输出 `PG_CONNECTIONS=none`（显式，不是 0） |
| 桩 `go` | 只验证脚本编排与 token，不验证真实编译 | 真实工具链语义 | 由 P5 `all` 与批次 gate 承担（本单不放宽任何全量义务） |
| 文档断言 | 只看机器块与章节标题 | 散文质量不可机器判定 | 决策正文由 D1–D12 承担，R12 只判结构与事实对账 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 Scope 政策 | architect | 已锁定：默认 `all` 逐字不变（historical_baseline）；`changed` 为新增目标档（target_semantics）；Step 1 不接 P5/批次/波次 | 已锁定，可实施 |
| D2 TIA 三态与升级 | architect | 已锁定：`complete`/`conservative`/`incomplete`；`unresolved` 非空即 `incomplete`；超预算升级；`omitted` 记录不静默 | 已锁定 |
| D3 结果模型与 assurance | architect | 已锁定：`status+level+required_level+decision_status+assurance+combination_assurance`；enum 与判定顺序固定 | 已锁定 |
| D4 L3 单飞锁 | architect | 已锁定：`gate.sh` 自持 `flock`（repo 指纹、阻塞、超时 75、元数据、`--print` 除外） | 已锁定 |
| D5 Evidence v1 + Applicability v0 | architect | 已锁定：字段/ID 规则/Applicability 三态；`UNKNOWN` 永不 APPLICABLE；`flow_contract_revision` 字段存在 | 已锁定 |
| D6 Evidence 组合规则 | architect | 已锁定：只合并局部覆盖；组合由 L2/L3 覆盖；默认 `not_verified` | 已锁定 |
| D7 VaaS 决策边界 | architect | 已锁定：decision 校验、ad-hoc 标记、禁止降级、Owner override 留痕；Phase 1 诚实边界 | 已锁定 |
| D8 去重 Join | architect | 已锁定：同 fingerprint Join、锁竞争不重跑、异常接管、与跨等级复用分离 | 已锁定 |
| D9 非 Go 映射 | architect | 已锁定：六类 + action + unresolved 升级；单实现双消费 | 已锁定 |
| D10 L2 契约格式 | architect | 已锁定：8 键模板 + `contract_revision` 规则 + `missing_test_policy`；不落 flow | 已锁定 |
| D11 实施顺序/阶段边界 | architect | 已锁定：S1→S2/S3/S6/S8→S4→S7；S5 独立；S9 最后；后续阶段不得反向改语义 | 已锁定 |
| D12 未知标签与资源阈值 | Owner / ops | `size:M`/`perf` 不在索引，不派生模块（已登记）；RSS/load 阈值需 Phase 0 实测 | **未锁定**：不阻塞本单，矩阵不依赖阈值 |

## Out of Scope

1. **P5 分遍 scope（HEAD `changed` / baseline `all`）与仓库级 `.opencode-full-gate`**：属跨仓改动 `HiJohns/opencode#469`。本单不改 `pre-ready-check.sh` / `gate-command.sh` / `gate-wave.sh`，也不提交 `.opencode-full-gate`。
2. **测试退役/去重**：`HiJohns/tuneloop#3358`。本单不删任何测试、不改 `t.Skip`。
3. **测试库隔离/分片与包内并行**：`#3340` / `#3339`。本单不引入第二处并行度、不改 `TestMain`/`testfixtures`。
4. **L2 业务流落地**：flow 文件、owner 指派、与 gate 接线均后置（本单只冻结格式与 `missing_test_policy`）。
5. **Applicability 评估器扩展 / 证据复用 Store / VaaS 服务 / 独立 Scheduler 服务 / DB 分片**：Phase 2+ 单独立项；本单只落 schema、规则与 v0 CLI。
6. **前端门禁与渲染验证**：本单零前端文件改动；`npm run build` / `build:weapp` 不在本单范围；前端改动在映射中显式记为 `manual_required`/`not_verified`，不静默通过。
7. **`--scope product` 第三档、unit/integration/full 分类、build tag 方案**：需先有测试分类机制，另立。
8. **不改既有验收工具与判定**：`scripts/verify-3315.sh`、`scripts/verify-3338.sh`、`scripts/verify-3345.sh`、`scripts/batch-gate.sh` 的判定与默认命令在本单保持原样（避免同单修改验收规则）。

## Dependencies

无

## 前置与在飞事项

- 前置已合入（无需等待）：#3315（`gate.sh` 单入口 + `-p 1`）、#3345（`batch-gate.sh --stream` + fail-closed）、#3338（预算口径）、HiJohns/opencode#459（`gate-command.sh` 统一解析）。
- 在飞但**不阻塞**本单：#3340（handlers shard + per-worker 库）。本单不得改动 `PARALLEL` 字面量、`TestMain` 或测试库生命周期。
- 后续（不在本单交付）：HiJohns/opencode#469、#3358、#3339。
- 回归防线：本单改 `scripts/gate.sh` 后，`scripts/verify-3315.sh` 的 `judge_dir` 与 `scripts/verify-3338.sh` 的 `--print`/预算断言必须仍成立；`/work` 的 Work Summary 需记录 `bash -n` 与 r1/r2/r3 的实跑结果。

### Workload

- Size: L
- Basis: 5 个新增脚本（impact-map / evidence-lint / applicability / verify-request / verify-3357）+ 1 个脚本扩展（gate.sh：scope/TIA/锁/Join/证据/决策）+ 4 份文档（V3.1 规格/决策记录/L2 契约/波次 pin）+ 12 条证据行；零 migration、零前端、零外部依赖
- Confidence: medium

### Files（变更文件清单）

- `scripts/gate.sh`
- `scripts/gate-impact-map.sh`
- `scripts/gate-evidence-lint.sh`
- `scripts/gate-applicability.sh`
- `scripts/verify-request.sh`
- `scripts/verify-3357.sh`
- `docs/ops/gate-design-review-v3.1.md`
- `docs/ops/gate-design-review.md`
- `docs/ops/gate-flow-contract.md`
- `docs/ops/gate-wave-budget.md`
- `docs/evidence/3357/plan.md`
- `docs/evidence/3357/R1-result-model.txt`
- `docs/evidence/3357/R2-changed-closure.txt`
- `docs/evidence/3357/R3-changed-empty.txt`
- `docs/evidence/3357/R4-tia-states.txt`
- `docs/evidence/3357/R5-fail-closed.txt`
- `docs/evidence/3357/R6-vaas-boundary.txt`
- `docs/evidence/3357/R7-budget-escalation.txt`
- `docs/evidence/3357/R8-lock-join.txt`
- `docs/evidence/3357/R9-evidence-applicability.txt`
- `docs/evidence/3357/R10-observation.txt`
- `docs/evidence/3357/R11-non-go-map.txt`
- `docs/evidence/3357/R12-docs-pin.txt`
- `docs/evidence/3357/evidence.json`
- `docs/evidence/3357/pre-ready-3357.json`

*Model: DeepSeek V4.1 Flash 1017*

