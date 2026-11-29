## Accepted Plan — #2660 剩余 41 表逐表语义裁定矩阵（只读，产出批 2..N 的立项输入）

> **来源**：#2256（P4）父任务出口条件 1 未达成 → 本轮父任务验收时生成本单（`Parent: #2256`）。批 1（#2643）已合入 `origin/develop@6027f0774`，剩余 **41 张**均为**有活引用**的表，必须逐表裁定后才能立项实施。
> **本单是分析交付，不是实施**：零 DDL、零业务代码改动、不创建批 2..N 的实现 Issue（批次立项回到 #2256 的 `/analyze`）。

### 范围与被裁定对象（权威来源 = S1 inventory，逐字抄录，禁止手写猜测）

输入文件（只读）：`docs/ops/tenant-id-p4-inventory.md`（§2 矩阵 52 行 + §3 post-snapshot 1 行 + §5 anchor 24 行）、`docs/ops/tenant-id-p4-tables.txt`（53 行 live universe）、`scripts/tenant-id-refscan.sh`（确定性扫描器，无 DB/网络）。

被裁定集合 = live 53 − 批 1 已处置 12 = **41**：

| 分组 | 张数 | 表清单（逐字） |
|---|---:|---|
| `anchor-candidate`（§5，无 `org_id` 且 `identity_refs > 0`） | 24 | `banners` `categories` `clients` `deposits` `instrument_loss_records` `instrument_promo_overrides` `instrument_properties` `invoice_applications` `leases` `merchant_members` `merchant_pricing_configs` `merchant_settlement_configs` `order_refund_records` `payment_sessions` `pending_orders` `points_transactions` `properties` `property_options` `repair_requests` `roles` `settlement_calculations` `site_members` `system_settings` `technician_profiles` |
| `redundant`（已含 `org_id`，批 1 未处置） | 16 | `appeals` `audit_logs` `damage_reports` `electronic_contracts` `forwarding_sessions` `instrument_media` `instruments` `merchants` `notifications` `order_payment_records` `order_status_history` `orders` `sites` `staff_invites` `technicians` `users` |
| `metadata`（无 `org_id` 且零引用，批 1 未处置） | 1 | `order_payment_allocations`（post-snapshot，`gate_refs=1` 为测试夹具） |

> 计数闭合断言：`24 + 16 + 1 = 41`，且 `41 + 12(批 1) = 53 = INV_LIVE`。

### 裁定值域（只有 4 个取值，逐表选一并给依据）

| 裁定 | 适用语义（inventory §5「语义候选」口径） | 后续批次动作（本单不执行） |
|---|---|---|
| `rename-org-anchor` | 商户 org 锚（P2 已回填为商户 org） | `rename tenant_id → org_id` + 代码同批改 + 工件登记 |
| `keep-with-reason` | 平台租户 / 创建者元数据（`tenant_id` 语义正确，保留） | 保留列；登记豁免理由；退出租户过滤（`auto-scope`）替代方案另批 |
| `drop-candidate` | 空表 / 无数据（无回填价值） | 观察期后 `DROP COLUMN`（不可逆，Owner 授权） |
| `owner-decision` | 语义冲突 / 跨表耦合 / 不可单独裁定（如 `site_members` 中转网点 = 平台租户，`payment_sessions` 顾客零租户，`merchant_pricing_configs` 孤儿行） | 阻塞：等 Owner 裁定后才准入任何批次 |

### 批次拓扑（`## Dependencies` 形式，本单只给排序与准入条件）

```
B2 rename-org-anchor（商户 org 锚，P2 已回填）
  └─ B3 redundant 清理（已含 org_id → rename/drop 前需 B2 的代码改动模式复用）
       └─ B4 keep-with-reason 平台表（auto-scope 替代过滤设计；独立前置，可与 B3 并行）
B5 owner-decision（阻塞，需 Owner 裁定 → 裁定后再分配批次）
```

- B2/B3/B4 的执行顺序由 #2256 下一次 `/analyze` 立项时按此拓扑取**单批**；
- 任何 `owner-decision` 行在裁定落地前**不得**进入 B2/B3/B4。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 矩阵完整性：41 行且表名与 inventory 逐字一致 | `docs/ops/tenant-id-p4-adjudication.md`；`scripts/verify-2660.sh` | `bash scripts/verify-2660.sh r1` | 修后清洁树（只读扫描 inventory 与文档） | CLI（bash + python） | `MATRIX_ROWS=41`、`TABLE_SET_MATCH=1`、`GROUP_ANCHOR=24`、`GROUP_REDUNDANT=16`、`GROUP_METADATA=1`、`CLASS_SUM_OK=1`、`EXIT=0` | R1 |
| R2 裁定枚举合法 + 依据非空 + §5 候选全覆盖 | `docs/ops/tenant-id-p4-adjudication.md`；`scripts/verify-2660.sh` | `bash scripts/verify-2660.sh r2` | 同上（逐行解析文档矩阵） | CLI（bash + python） | `DECISION_VALUES_OK=1`、`EMPTY_CELLS=0`、`ANCHOR_COVERED=24`、`SEMANTIC_KINDS=4`、`EXIT=0` | R2 |
| R3 Owner 待决清单与 `owner-decision` 行一一对应 | `docs/ops/tenant-id-p4-adjudication.md`；`scripts/verify-2660.sh` | `bash scripts/verify-2660.sh r3` | 同上 | CLI（bash + python） | `OWNER_ROWS=4`、`OWNER_PENDING_ENTRIES=4`、`OWNER_FIELDS_OK=1`、`EXIT=0` | R3 |
| R4 只读边界：无 DDL / 无代码改动 | `scripts/verify-2660.sh` | `bash scripts/verify-2660.sh r4` | 修后清洁树（对比 `origin/develop`） | CLI（git + grep） | `CHANGED_FILES_ALLOWED=1`、`DDL_HITS=0`、`CODE_DIFF_LINES=0`、`EXIT=0` | R4 |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威，禁止二次手写）**
  - 表全集与分组 = `docs/ops/tenant-id-p4-inventory.md` §2/§3/§5 + `docs/ops/tenant-id-p4-tables.txt`（`INV_LIVE=53`）；
  - 参考计数 = `CLASS_REDUNDANT=21`、`CLASS_ANCHOR=24`、`CLASS_METADATA=5`、`CLASS_BACKUP=3`（inventory §2 计数 token）；
  - 语义候选 = inventory §5 「语义候选 + 依据」列（**不得**用表名臆测替代；与之冲突必须写「口径冲突 + 处置」行）；
  - 既有硬口径：`site_members.tenant_id` 在中转网点必须 = 平台租户（#2552/#2554、AGENTS.md 隔离规则 8）；`payments_sessions` 顾客零租户（P2 §3）；`merchant_pricing_configs` 孤儿行「不猜测」（#2251）。
- **实施前差异核对（先跑，结果写 Work Summary）**
  - `bash scripts/tenant-id-refscan.sh --tsv | wc -l` → 期望 53 行数据（不含注释头）；
  - `grep -c '^| `' docs/ops/tenant-id-p4-inventory.md`（§5 段）→ 24 行 anchor；
  - `gh issue view 2643 --json state` → `CLOSED`（批 1 已合入，剩余集合成立）；
  - `git merge-base --is-ancestor origin/issue-2643 origin/develop` → 0。
- **损坏输入 / 边界拒绝规则**
  - inventory 与 `tenant-id-p4-tables.txt` 表集合不一致 → 不产出文档，`exit 2` 并在 Work Summary 记录（不得自行选一个口径）；
  - 同一表在 §2 与 §3 重复 → 同上；
  - 文档矩阵出现 inventory 中不存在的表名 / 缺失表 → `TABLE_SET_MATCH=0` 判红；
  - 决策值不在 4 值域内 / 依据为空 / 批次为空 → `DECISION_VALUES_OK=0` 或 `EMPTY_CELLS>0` 判红。
- **工具盲区（必须人工复核并写入 Work Summary）**
  - 静态扫描器看不到 DB 侧 DEFAULT/索引/约束（inventory §6 已登记）；本单**不连库**，文档必须标注「DB 实测待补」并要求 ops 只读回执（不回执不阻塞本单，但阻塞对应批次实施）；
  - 扫描器盲区（无表名 raw SQL、反射字段、动态列名）见 inventory §8，本单沿用其登记，不重复实现；
  - `identity_refs` 是**排序依据**而非放行依据（inventory §8 末尾四要件）——文档不得把该列当作「可删列」判据。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 裁定值域固定 4 值（`rename-org-anchor` / `keep-with-reason` / `drop-candidate` / `owner-decision`），逐表必选其一并给依据 | Architect | 本计划锁定 | 新增取值 → 回 Architect（会改变后续批次准入语义） |
| D2 | `site_members` 不接受「drop」裁定，除非给出反证（#2552/#2554 中转网点 = 平台租户）；默认落 `owner-decision` 或 `keep-with-reason` | Architect | 本计划锁定 | 若 Owner 裁定改为 rename → 需重开本单 D2 |
| D3 | `owner-decision` 行数不做预设；文档 §4 必须逐条给出「责任人 / 锁定条件 / 阻塞的批次」；该清单是 B5 的准入开关 | Architect | 本计划锁定 | 若要求本单直接裁定全部 4 类语义 → 回 Architect（跨产品决策，超出分析单权限） |
| D4 | 本单**不创建**批 2..N 实现 Issue，也不写迁移/代码；批次立项由 #2256 下次 `/analyze` 依据本单文档生成 | Architect | 本计划锁定 | 若要求本单一并立项 → 回 Architect（会把分析单与实施单混在一起，重现 #2256 早期空转） |
| D5 | 不修改 `docs/ops/tenant-id-p4-inventory.md` 既有行（新裁定写新文档），避免两处口径分叉 | Architect | 本计划锁定 | 若要求回写 inventory → 回 Architect（会破坏 #2642 的冻结证据对齐） |
| D6 | `order_payment_allocations`（post-snapshot，`gate_refs=1` 仅测试夹具）按 `metadata` 口径裁定，允许 `drop-candidate` 或 `keep-with-reason`，但必须在依据列写明「测试夹具随字段改动同批修正」 | Architect | 本计划锁定 | 若要求先删测试夹具 → 超出分析单范围 |

## Out of Scope

- 任何 `ALTER TABLE` / `DROP COLUMN` / `CREATE INDEX` 等 DDL，以及 pre / prod 连接（含只读查询回执）；
- `backend/**` 代码与迁移文件改动（模型 gorm tag、`auto-scope` 替代过滤实现、测试夹具）；
- 批 2..N 实现 Issue 的创建与排期（归 #2256 的 `/analyze`）；
- `docs/ops/tenant-id-p4-inventory.md` 既有行的回写；`docs/evidence/2642/*`、`docs/evidence/2643/*` 的修改；
- 文档终态口径同步（`AGENTS.md` 数据模型段、`docs/ops/account-lifecycle.md`）——归 #2256 出口条件 5；
- 观察期与 drop 执行（不可逆，Owner 授权 + 运维回执）。

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `docs/ops/tenant-id-p4-inventory.md` + `docs/ops/tenant-id-p4-tables.txt` + 修后 `docs/ops/tenant-id-p4-adjudication.md` | `bash scripts/verify-2660.sh r1`（解析文档矩阵与 inventory 表格，做集合差） | `docs/evidence/2660/R1-matrix-reconcile.txt` |
| R2 | 同上；文档 §2 每行 8 列（table / class / identity_refs / plumbing_dep / 裁定 / 依据 / 批次 / 语义） | `bash scripts/verify-2660.sh r2` | `docs/evidence/2660/R2-decision-values.txt` |
| R3 | 文档 §2 中裁定 = `owner-decision` 的行 + 文档 §4 待决清单 | `bash scripts/verify-2660.sh r3` | `docs/evidence/2660/R3-owner-pending.txt` |
| R4 | 修后清洁树 vs `origin/develop`（`git diff --name-only` + DDL 关键词扫描） | `bash scripts/verify-2660.sh r4` | `docs/evidence/2660/R4-readonly.txt` |

### Assertions

- R1：`MATRIX_ROWS=41`、`TABLE_SET_MATCH=1`、`GROUP_ANCHOR=24`、`GROUP_REDUNDANT=16`、`GROUP_METADATA=1`、`CLASS_SUM_OK=1`、`EXIT=0`。
  - 负例：把某张 anchor 表（如 `site_members`）漏写 → `MATRIX_ROWS=40` 或 `TABLE_SET_MATCH=0` → FAIL；把批 1 已处置表（如 `brand_configs`）写进矩阵 → 集合差非空 → FAIL。
- R2：`DECISION_VALUES_OK=1`、`EMPTY_CELLS=0`、`ANCHOR_COVERED=24`、`SEMANTIC_KINDS=4`、`EXIT=0`。
  - 负例：裁定写成 `todo` / `TBD` / 空 → `DECISION_VALUES_OK=0`；4 类语义只覆盖 3 类 → `SEMANTIC_KINDS=3` → FAIL。
- R3：`OWNER_ROWS=OWNER_PENDING_ENTRIES`、`OWNER_FIELDS_OK=1`、`EXIT=0`（每条待决含责任人、锁定条件、阻塞批次三列且非空）。
  - 负例：文档写「其余由 Owner 决定」但 §2 无 `owner-decision` 行 → 计数不等 → FAIL；待决条目缺「锁定条件」→ `OWNER_FIELDS_OK=0` → FAIL。
- R4：`CHANGED_FILES_ALLOWED=1`、`DDL_HITS=0`、`CODE_DIFF_LINES=0`、`EXIT=0`。
  - 负例：顺手新增 `backend/database/migrations/*.up.sql` → `DDL_HITS>0` → FAIL；改动 `backend/**` → `CODE_DIFF_LINES>0` → FAIL。
- 通用 provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`，第二行 `# tree=<HEAD>`。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2660/R1-matrix-reconcile.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2660/R2-decision-values.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2660/R3-owner-pending.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2660/R4-readonly.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2660.sh r1` | `docs/evidence/2660/R1-matrix-reconcile.txt` | exit 0；grep `MATRIX_ROWS=41`、`TABLE_SET_MATCH=1`、`GROUP_ANCHOR=24`、`GROUP_REDUNDANT=16`、`GROUP_METADATA=1`、`CLASS_SUM_OK=1` | PASS | 漏写一张 anchor 表（`MATRIX_ROWS=40`）或写入批 1 已处置表（`TABLE_SET_MATCH=0`）→ FAIL | dev |
| R2 | `bash scripts/verify-2660.sh r2` | `docs/evidence/2660/R2-decision-values.txt` | exit 0；grep `DECISION_VALUES_OK=1`、`EMPTY_CELLS=0`、`ANCHOR_COVERED=24`、`SEMANTIC_KINDS=4` | PASS | 裁定出现 `TBD`/空（`DECISION_VALUES_OK=0`）或语义只覆盖 3 类（`SEMANTIC_KINDS=3`）→ FAIL | dev |
| R3 | `bash scripts/verify-2660.sh r3` | `docs/evidence/2660/R3-owner-pending.txt` | exit 0；grep `OWNER_ROWS=OWNER_PENDING_ENTRIES` 对应的具体数值、`OWNER_FIELDS_OK=1` | PASS | §2 有 `owner-decision` 行但 §4 缺条目（计数不等）或条目缺锁定条件（`OWNER_FIELDS_OK=0`）→ FAIL | dev |
| R4 | `bash scripts/verify-2660.sh r4` | `docs/evidence/2660/R4-readonly.txt` | exit 0；grep `CHANGED_FILES_ALLOWED=1`、`DDL_HITS=0`、`CODE_DIFF_LINES=0` | PASS | 新增迁移文件（`DDL_HITS>0`）或改动 `backend/**`（`CODE_DIFF_LINES>0`）→ FAIL | dev |

### Workload

- Size: M
- Basis: 1 个新文档（41 行矩阵 + 4 节）+ 1 个只读校验脚本 + 4 条证据行；零 DDL、零代码、零外部依赖
- Confidence: high（输入全部为已冻结的 S1 inventory 与 §5 语义候选，表集合可机械对账）

### Files（变更文件清单）

- `docs/ops/tenant-id-p4-adjudication.md`
- `scripts/verify-2660.sh`
- `docs/evidence/2660/plan.md`
- `docs/evidence/2660/R1-matrix-reconcile.txt`
- `docs/evidence/2660/R2-decision-values.txt`
- `docs/evidence/2660/R3-owner-pending.txt`
- `docs/evidence/2660/R4-readonly.txt`
- `docs/evidence/2660/evidence.json`
- `docs/evidence/2660/pre-ready-2660.json`

