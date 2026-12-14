# Gate 设计 V3.1（冻结补充 / Final）

> Status: **FROZEN（2026-12-12 最后一轮小修后冻结）**
> Base: V3（`docs/ops/gate-design-review-v3.md`）
> Rule: 本文件是 V3 的小修冻结补充；与 V3 冲突时以本文件为准。**不扩大架构范围**。
> Scope: 只补 TIA 语义、VaaS 执行边界、Evidence 组合规则、结果模型、非 Go 映射、去重 Join、L2 契约版本、实施顺序与 Step 1 任务/验收。

---

## 0. 冻结结论

- **架构方向：批准。** 四级 Gate、Agent/Integration 分层、TIA、Evidence/Applicability、Scheduler、L2 flow 契约、VaaS 方向成立。
- **当前文本作为实施规格：小修后冻结。** 本文件即小修内容。
- **实施范围：不扩大 Step 1。** 暂缓独立 Scheduler 服务、DB 分片、包内并行、完整 Unit/Integration 分类改造。
- **下一步：** 以 §9 的 Step 1 任务与验收条件拆开发任务；先做规则、证据、执行边界，不做平台化。

---

## 1. TIA `conservative` 的严格语义

### 1.1 三状态定义（修订）

| 状态 | 严格定义 | `coverage_claim` |
|---|---|---|
| `complete` | 已解析的依赖模型足以确定影响范围，无需额外扩大 | `exact` |
| `conservative` | 依赖模型完整，且使用**明确的过近似规则**扩大测试范围；不存在未解析依赖 | `over_approximation` |
| `incomplete` | 依赖模型存在无法消除的缺口，无法证明测试集合覆盖影响范围 | `unknown` |

**关键区别：**

- `conservative` = 有依据的 over-approximation；
- `incomplete` = 无法证明覆盖范围。

**扩大测试范围本身不等于 conservative。** 如果存在未解析依赖，即使多测了若干 package，也必须标记 `incomplete`。

### 1.2 Schema

```yaml
tia:
  status: complete | conservative | incomplete
  unresolved_dependencies: []       # 无法解析的动态依赖/反射/协议/外部消费者
  expansion_rules: []               # conservative 时必填，例如 shared_model_dependency / protocol_impact
  coverage_claim: exact | over_approximation | unknown
```

硬规则：

1. `unresolved_dependencies` 非空 → **必须** `incomplete`，不得标 `conservative`。
2. `conservative` 必须至少有一条 `expansion_rules`；否则视为 `incomplete`。
3. `complete` 不得有 `expansion_rules` / `unresolved_dependencies`。
4. 三状态与 `coverage_claim` 必须一致；不一致 → `decision_status: INSUFFICIENT`。

---

## 2. VaaS 的执行边界（信任边界不能只靠约定）

### 2.1 问题

Agent 如果有 Shell 权限，可以直接调用 `gate.sh`，绕过 `verify-request.sh`。如果这样，VaaS 只是“建议”，不是“执行边界”。

### 2.2 强制路径

```text
Agent
  → verification_request
  → verification_decision
  → gate.sh（验证 decision）
  → Execution Evidence
```

### 2.3 Phase 1 规则

1. **正式验证必须带 decision**：`gate.sh` 接受 `--decision <file>`；校验：
   - decision 存在、未过期；
   - `commit` 与当前 HEAD 一致；
   - `scope/level` 与请求一致；
   - `selector_revision` / `runner_revision` 与执行器一致；
   - decision 由受信任入口生成（Phase 1 用文件 + 签名/哈希；Phase 2 可用服务签发）。
2. **Agent 不能自行降级**：请求 L3 但 decision 为 L1 → 拒绝；只能按 decision 或更高等级执行。
3. **Agent 不能自选任意测试集合并标记为正式验证**：正式证据只接受 decision 中的 selector；临时测试集只能作为 ad-hoc，不得进入正式 Evidence。
4. **直接调用 `gate.sh` 必须走同一策略检查**：
   - 无 decision → 允许作为 ad-hoc 诊断运行，但结果标记 `formal: false` + `decision_status: UNVERIFIED`，不得用于 pre-ready/批次/发布；
   - 有 decision 但校验失败 → 拒绝，不产生正式证据。
5. **Owner 豁免必须可追溯**：`owner_override` 记录 reason / scope / commit / timestamp / owner；生成独立 evidence，不得覆盖或伪装成正常 decision。

### 2.4 Phase 1 的诚实边界

如果第一阶段没有 OS/权限隔离（Agent 仍可直接执行 `gate.sh`）：

- 必须明确：这是**信任边界上的临时限制**，不是强制安全边界；
- `gate.sh` 至少要做到“无 decision 的正式证据不可产生/不可被正式门禁引用”；
- 下游（pre-ready / batch / release）必须拒绝 `formal: false` 或 `decision_status: UNVERIFIED` 的证据；
- 不得把“约定”宣传成“已强制隔离”。

---

## 3. Evidence 组合规则（跨版本组合不能自动证明）

### 3.1 硬规则

**多份 Evidence 可以合并其局部验证覆盖，但不能据此推导出未实际验证过的跨模块组合正确性。**

- A 验证模块 X、B 验证模块 Y，不能证明 C（同时含 X+Y）的组合行为；
- 跨模块接口、共享状态、缓存、事务、事件消息等组合风险，必须由 L2 或 L3 覆盖；
- 组合覆盖必须显式记录，不能从局部证据“相加”推断。

### 3.2 Schema 扩展

```yaml
combination_assurance:
  status: not_verified | verified_by_L2 | verified_by_L3
  covered_interfaces: []
  covered_flows: []
```

### 3.3 规则

1. 合并多份 Evidence 时，`combination_assurance` 默认 `not_verified`。
2. 只有 L2 业务流或 L3 全量证据可以把它置为 `verified_by_L2` / `verified_by_L3`。
3. `decision_status: SATISFIED` 要求 `required_level` 对应的 `combination_assurance` 满足；L1 不能把组合风险标为已覆盖。
4. 批次 L3 证据可以覆盖批次内的组合风险，但必须验证 Issue fix commit / 文件范围在批次内。

---

## 4. Gate 结果模型：增加 `decision_status`

### 4.1 结果字段

```yaml
gate_result:
  status: PASS | FAIL | ERROR          # 仅表示本次选定测试的执行结果
  level: L0 | L1 | L2 | L3             # 验证等级
  required_level: L0 | L1 | L2 | L3    # 来自 verification_decision
  decision_status: SATISFIED | INSUFFICIENT | UNKNOWN | NOT_APPLICABLE
  assurance:
    compile: verified | not_verified
    changed_packages: verified | not_verified
    reverse_dependencies: verified | partial | not_verified
    business_integration: verified | not_verified
    full_regression: verified | not_verified
  combination_assurance: not_verified | verified_by_L2 | verified_by_L3
```

### 4.2 判定

| 场景 | `status` | `decision_status` |
|---|---|---|
| 选定测试全过，assurance 满足 required_level | PASS | SATISFIED |
| 选定测试全过，但 TIA `incomplete` / 闭包未覆盖 / 组合未验证 | PASS | INSUFFICIENT |
| 测试失败 | FAIL | INSUFFICIENT（或按决策 FAIL） |
| 执行器/环境错误 | ERROR | UNKNOWN |
| 纯文档/非代码，L0 足够 | PASS | NOT_APPLICABLE |

硬规则：

- `PASS` **只代表本次选定测试执行通过**，不代表满足质量门禁；
- 下游必须同时检查 `level`、`required_level`、`decision_status`、`assurance`、`combination_assurance`；
- 不能把 `status: PASS` 单独作为 Agent 任务完成的依据；
- `decision_status: UNKNOWN` 不得当作 `SATISFIED`。

---

## 5. 非 Go 改动的映射策略

### 5.1 映射链

```text
changed file
  → Go package mapping
  → non-Go impact mapping
  → manual impact mapping
  → unresolved change classification
```

### 5.2 类别与默认处理

| 类别 | 例子 | 默认处理 |
|---|---|---|
| Go 后端 | `backend/**/*.go` | Go package + 反向依赖闭包 |
| 前端 | `frontend-pc/**`、`frontend-mobile/**` | 前端构建 + 对应页面/组件测试；weapp 需产物探针 |
| SQL/schema/migration | `backend/database/migrations/**`、DDL | **高风险**：L2/L3；schema 兼容/迁移工件检查 |
| API/协议 | `docs/spec/api/**`、handler 请求/响应字段 | 原型/契约测试 + 受影响消费者；必要时 L2 |
| 配置模板 | `.env.example`、部署模板、feature flag | 配置解析/启动冒烟；高风险配置 → L2 |
| 部署脚本 | `scripts/**`、`Makefile`、CI | shellcheck/干跑/构建冒烟；发布脚本 → L3 |
| 消息/事件结构 | 事件 schema、队列 payload | 兼容性/消费者测试；必要时 L2 |
| 数据迁移 | 迁移 SQL、回填脚本 | L2/L3 + 迁移工件断言 |

### 5.3 硬规则

1. 任何改动**不得默认忽略**；没有映射规则 → `unresolved`。
2. `unresolved` 必须显式记录，并升级 L2/L3，或标记 `decision_status: INSUFFICIENT`。
3. schema / migration / protocol / config 这类高风险文件，不能只用 L1 放行。
4. `unresolved_changes` 进入 Evidence 与 `verification_decision`。

---

## 6. 去重是 Join，不只是 Lock

### 6.1 语义

相同 fingerprint 的并发请求应**加入同一个执行任务**，而不是排队后重复执行。

```text
Agent A ─┐
         ├─ 同一 L3 执行任务 → 同一 Execution Evidence
Agent B ─┘
```

### 6.2 规则

1. **进行中 Join**：相同 fingerprint 的后来请求订阅 leader 的结果，不重复执行。
2. **已完成复用**：完成后按 Applicability 规则复用 Evidence。
3. **锁竞争 ≠ 重跑**：等待锁的请求先检查是否有同 fingerprint 的进行中任务；有则 Join。
4. **异常恢复**：leader 异常退出时，等待者按 lease/超时接管；使用 fencing token/attempt id 防止双执行。
5. **去重与跨等级复用是两套机制**：
   - 相同 fingerprint（含 scope）→ 同一个执行任务；
   - 不同 scope/level → 不是同一执行任务，只能走 Evidence Applicability 判断。
6. Phase 1 可用锁文件 + join 状态 JSON 实现；不要求服务。

### 6.3 最小状态

```yaml
fingerprint: <sha>
state: running | completed | failed | orphaned
leader: <runner-id>
attempt: <n>
evidence_id: <id>
waiters: [...]
lease_until: <iso8601>
```

---

## 7. L2 flow 契约增加 `contract_revision`

```yaml
flow: order
owner: order-domain-owner
contract_revision: 3

triggers:
  - backend/models/order*
  - backend/services/order*
  - backend/handlers/order*

required_tests:
  - TestOrderCreate
  - TestOrderUpdate
  - TestOrderCancel

environment:
  database: required
  iam: optional

criticality: high
missing_test_policy: block | warn
```

规则：

1. `required_tests` 变化、环境依赖变化、triggers 变化 → `contract_revision` 必须递增。
2. Evidence 必须记录 `flow_contract_revision`；同一 commit 在不同 contract revision 下的 L2 结果不能视为相同。
3. `selector_revision` 可以包含 contract revision，但必须显式记录 `flow_contract_revision`，便于审计。
4. Step 1 不要求所有 flow 落地，但必须冻结契约格式与 `missing_test_policy` 语义。

---

## 8. 实施顺序：架构约束先定，能力可分阶段启用

**所有架构约束在 Step 1 开始前确定；各阶段只实现该阶段需要的能力，不要求所有后续能力在 Step 1 一次完成。**

具体：

- Step 1 不启用 L2 → 不要求所有 L2 flow 的测试契约已完成，但必须确定 **L2 契约格式**和 **missing_test_policy**；
- Evidence v1 可以先实现基础字段，但**未知字段/未知状态不得解释为有效**；`UNKNOWN` 必须保持 `UNKNOWN`；
- 后续能力（L2 全量 flow、Scheduler 服务、DB 隔离）不得反向改变 Step 1 的规则语义。

---

## 9. Step 1 可执行任务与验收条件

> 目标：先把规则、证据、执行边界做正确；不扩大架构范围。默认 `--scope all` 行为不得改变。

| ID | 任务 | 交付物 | 验收条件 |
|---|---|---|---|
| **S1** | Gate 结果/TIA/Evidence 契约 | 文档 + JSON schema/示例：`status/level/required_level/decision_status/assurance/combination_assurance`；TIA 三状态字段 | schema 校验通过；`incomplete + PASS → decision_status=INSUFFICIENT` 有夹具；`unresolved` 非空 → 不能标 conservative |
| **S2** | L1 `--scope changed` + 反向依赖 + 预算升级 | `gate.sh --scope changed --base <ref>`；build 全量；变更包 + 反向依赖；编译冒烟 | 默认 `all` 不变；changed 只跑选定包；预算超限 → `decision_status=INSUFFICIENT` + 升级提示，**不缩小后报 PASS**；无 Go 改动 → 跳过 Go 测试并记录 |
| **S3** | L3 单飞 + Join 去重 | `gate.sh` 内置 `flock`/`fcntl`；fingerprint/join 状态；lease/fencing | 并发两个 L3：一个执行、另一个 Join；完成后复用 Evidence；kill leader 后锁释放/等待者接管；不同 scope 不 Join |
| **S4** | Execution Evidence v1 + Applicability v0 | Evidence JSON（evidence_id/commit/scope/packages/env/template/config/selector/runner/duration/max_rss/omitted/formal）；Applicability JSON（APPLICABLE/INVALID/UNKNOWN） | 不可覆盖、唯一 ID；UNKNOWN 不被当作 APPLICABLE；diff 触及闭包 → INVALID；selector/runner 变化 → INVALID/UNKNOWN |
| **S5** | 观测 | gate 报告：总时长、per-package、max RSS、PG 连接、host load；可选 top-N 慢测试 | 每次 gate 产出可解析 token；L3 单飞下 RSS/load 可对比；不改变退出码 |
| **S6** | 非 Go 映射 v0 | 映射表 + `unresolved_changes` + 高风险类别升级规则 | 配置/schema/migration/protocol 改动不能只走 L1；无映射 → unresolved + escalation/INSUFFICIENT；有夹具 |
| **S7** | VaaS decision 边界 v0 | `verify-request` CLI + decision 文件 + `gate.sh --decision` 校验；ad-hoc 标记 `formal:false/UNVERIFIED` | 无 decision 的直接调用不能产生正式证据；Agent 不能降级/自选正式测试集；Owner override 有独立记录；下游拒绝 UNVERIFIED |
| **S8** | L2 契约格式 v0 | YAML 模板：owner/contract_revision/triggers/required_tests/environment/criticality/missing_test_policy | schema 校验；contract_revision 递增规则；Step 1 不要求全量 flow，但格式冻结 |
| **S9** | 文档/证据/验收收口 | 更新 V3.1、Step 1 evidence、pre-ready 报告 | 所有任务有证据；默认 `all` 兼容；无静默缩小；`UNKNOWN` 不通过正式门禁 |

依赖顺序：

```text
S1 → S2/S3/S6/S8
S1 + S2 → S4
S4 → S7
S5 独立
S9 最后
```

Step 1 **不做**：

- 独立 Scheduler 服务；
- 测试 DB 分片 / 包内并行（`-p 1` 保留）；
- 完整 Unit/Integration/Full 分类改造；
- 所有 L2 flow 的完整测试契约（只冻结格式）；
- 改变默认 `--scope all` 行为。

---

## 10. 冻结声明

- V3.1 是本轮最终小修；**不再扩大架构范围**。
- 六项实施前约束 + 本轮三项架构修正（TIA conservative、VaaS 执行边界、Evidence 组合）全部纳入。
- 下一步：按 §9 拆 Step 1 开发任务，并为每个任务落地验收条件；在 Step 1 完成前不启动 L2/服务化/DB 隔离。

---

## 11. V3.1 与 V3 的差异

| 项 | V3 | V3.1 |
|---|---|---|
| TIA conservative | 主动扩大范围 | 完整模型 + 明确 over-approximation；有 unresolved 即 incomplete |
| VaaS | 方向 + CLI | 明确 gate.sh 校验 decision；ad-hoc 标记；信任边界诚实说明 |
| Evidence 组合 | 未明确 | 只能合并局部覆盖；跨模块组合必须 L2/L3 |
| Gate 结果 | status/level/assurance | 增加 required_level + decision_status + combination_assurance |
| 非 Go 改动 | 未展开 | 映射链 + 类别表 + unresolved 规则 |
| 去重 | 指纹去重 | Join 语义 + 异常接管 + 去重/跨等级复用分离 |
| L2 契约 | owner/triggers/tests | 增加 contract_revision + flow_contract_revision |
| 实施顺序 | 六项在实施前 | 架构约束先定；能力分阶段启用；Step 1 任务/验收表 |
