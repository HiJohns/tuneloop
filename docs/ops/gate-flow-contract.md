# L2 业务流契约格式 v0（#3357 / V3.1 §7）

> Status: **Step 1 只冻结格式与语义，不落 flow 文件、不接线到 gate。**
> 来源：`docs/ops/gate-design-review-v3.1.md` §7（L2 flow 契约增加 `contract_revision`）
> 与 `docs/ops/gate-design-review.md` D10。
> 目的：任何「某个业务流的改动必须跑哪些用例」都必须可审计、可版本化、可 diff；
> 而不是靠人的记忆或 issue 里的口头约定。

## 1. 为什么需要契约

L1（`--scope changed`）只知道「哪些包被改」；它不知道「这个改动会破坏哪个业务流」。
L2 用**业务流**（下单、支付、收货、退还…）把「改动触发点」与「必须通过的关键用例」
绑定起来，并且**版本化**：同一 commit 在不同契约版本下不能视为相同结果。

## 2. 模板（8 个固定键）

```yaml
flow: order                       # 业务流标识（稳定、小写、唯一）
owner: order-domain-owner         # 该流的负责人/责任团队
contract_revision: 1              # 契约版本（见 §3 递增规则）
triggers:                         # 改动触发点（路径前缀或 glob）
  - backend/models/order*
  - backend/services/order*
  - backend/handlers/order*
required_tests:                   # 必须通过的用例（顶级 Test 名）
  - TestOrderCreate
  - TestOrderUpdate
  - TestOrderCancel
environment:                      # 该流执行所需的外部依赖
  database: required              # required | optional | none
  iam: optional
  messaging: none
criticality: high                 # high | medium | low
missing_test_policy: block        # block（默认）| warn
```

- `flow` 必须唯一；`owner` 必填（无 owner 的流不得进入 L2）。
- `triggers` 至少一条；`required_tests` 至少一条（`missing_test_policy` 只管「用例
  在仓库里找不到」，不管「一条都没写」）。
- `environment` 的三个子键必须显式出现（缺省不是 `none`，是格式错误）。
- `criticality` 决定 L2 失败是否阻塞：`high` 必须阻塞。

## 3. `contract_revision` 递增规则

1. `triggers` 变化 → **必须 +1**；
2. `required_tests` 增删或改名 → **必须 +1**；
3. `environment` 任一子键变化 → **必须 +1**；
4. `owner` / `criticality` / `missing_test_policy` 变化 → **必须 +1**（语义变化同样
   改变验收口径）；
5. 纯注释/格式调整不递增。

**硬规则**：`contract_revision` 只能递增，不得回退。Evidence 必须记录
`flow_contract_revision`（Step 1 记录 `null`，字段已存在）；**同一 commit 在不同
`contract_revision` 下的 L2 结果不能视为相同结果**（Applicability 判 `INVALID`）。

## 4. `missing_test_policy`

| 值 | 语义 | 处理 |
|---|---|---|
| `block` | 默认。`required_tests` 里有名字在仓库中找不到 → 阻塞 | L2 `INSUFFICIENT`，必须补测试或改契约 |
| `warn` | 记录并降级 | 证据记 `missing_tests[]`，`assurance.business_integration=partial` |

Step 1 冻结语义但**不落地**：`scripts/gate.sh` 不读 flow 文件，也不因为 flow 缺失
而改变行为。

## 5. Step 1 边界（不扩大）

- 不要求所有业务流写契约（`l2_contract: documented_only`）；
- 不实现 L2 执行器，也不把 flow 接线到 `gate.sh`；
- Phase 2 落地时必须沿用本格式与 §3 的递增规则，**不得反向改变 Step 1 的规则语义**。

## 6. 机器可判定块

<!-- gate-flow-contract:v1
template_keys: flow,owner,contract_revision,triggers,required_tests,environment,criticality,missing_test_policy
contract_revision_rule: increment_on_semantic_change_only
contract_revision_min: 1
flow_contract_revision_recorded: true
missing_test_policy_default: block
missing_test_policy_values: block|warn
environment_keys: database,iam,messaging
step1_status: documented_only
-->
