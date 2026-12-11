# 发布数据迁移与重算清单（Release Data Change Management）

> 适用：tuneloop 生产/预生产大版本升级。
> 核心原则：**Release Data Migration 的完成条件不是迁移脚本执行成功，而是所有必需的数据变更均已执行、通过业务验证、满足应用兼容要求，并且具备明确的故障恢复路径。**

---

## 0. 三层产物模型（Owner 2026-12-11）

每当业务逻辑调整需要同步调整数据库时，必须同时产出：

| # | 产物 | 内容 |
|---|---|---|
| 1 | **代码变更** | 业务逻辑、接口、测试、证据 |
| 2 | **数据库定义调整** | 新库初始化定义；现有库与目标定义的比对/差分升级逻辑（up/down） |
| 3 | **数据调整** | 记录当前**数据版本**；初始化新表/新字段、业务规则变动后的新数据计算等，采用**步进升级**；每完成一步同步更新数据版本 |

当前仓库第 1、2 层已有较完整机制（`backend/database/migrations` + `BootstrapDatabase` + schema/artifact 校验）；第 3 层缺 **数据版本 + 步进账本 + 独立执行器**。本文档定义这三件事。

---

## 1. 范围与阶段

| 阶段 | 范围 | 状态 |
|---|---|---|
| **Phase 1（本设计冻结范围）** | YAML 迁移合同、`definitions/runs` 账本、独立 `migrate-data` 入口、Required Set 校验、静态门禁（含显式 registry）、dry-run/验证/备份要求 | 本次实现 |
| **Phase 2** | `batches` 断点、恢复/接管、限速/暂停、运行指标、PITR 演练、兼容矩阵自动化 | 后续 |
| **Phase 3** | Recalc 独立版本、输入版本追踪、Release Coordinator、跨库 Saga、业务不变量自动验证 | 后续 |

> 不追求一次性建完；Phase 1 先消除「数据迁移不可见、不可审计」。

---

## 2. 版本模型：不要用单一 `data_version` 判定完成

### 2.1 版本分离

| 版本 | 记录位置 | 作用 |
|---|---|---|
| `schema_version` | `schema_migrations`（已有） | DDL 到哪一版 |
| `data_version` | `data_migration_runs` | **水位展示**，不是唯一正确性判据 |
| `algorithm_version` / `policy_version` | 行级字段（部分已有） | 某行按哪版规则计算 |

### 2.2 三层账本

```text
data_migration_definitions   预期执行集合（有哪些步骤、依赖、checksum）
data_migration_runs          实际执行记录（每一步的状态/行数/错误）
data_migration_batches       Phase 2：大批量步骤的断点（每批 last_processed_key）
```

示意 DDL（Phase 1 至少 definitions/runs）：

```sql
CREATE TABLE IF NOT EXISTS data_migration_definitions (
    name            VARCHAR(200) PRIMARY KEY,
    data_version    BIGINT NOT NULL,
    checksum        VARCHAR(128) NOT NULL,
    required        BOOLEAN NOT NULL DEFAULT TRUE,
    depends_on      JSONB NOT NULL DEFAULT '[]'::jsonb,
    registered_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS data_migration_runs (
    name            VARCHAR(200) PRIMARY KEY,
    data_version    BIGINT NOT NULL,
    checksum        VARCHAR(128) NOT NULL,
    status          VARCHAR(20) NOT NULL, -- pending/running/applied/failed/skipped
    started_at      TIMESTAMPTZ,
    completed_at    TIMESTAMPTZ,
    rows_affected   BIGINT,
    error_message   TEXT,
    execution_id    UUID
);
```

### 2.3 完成判定（Required Set）

服务启动/发布后校验的不是 `MAX(data_version) >= N`，而是：

```text
Required Migration Set  ⊆  Successfully Applied Migration Set
且每一步 checksum 与 definition 一致
```

`data_version` 只用于展示水位与排序；允许人工补录、跳过步骤、跨版本部署时不会误判。

---

## 3. 数据步骤合同（YAML）

执行器/校验器读取机器可读合同；Markdown 只负责人类说明与审计证据。

```yaml
release: "1.0.130"
release_id: "release-1.0.130"
schema_version: 20261209001

required_data_migrations:
  - site_type_enum_3256

data_changes:
  - name: site_type_enum_3256
    data_version: 1
    checksum: "<sha256>"
    type: data                 # schema | data | recalc
    migration_file: backend/database/migrations/20261209001_site_type_enum_3256.up.sql
    depends_on: []
    execution:
      mode: single             # single | batch (batch 属 Phase 2)
      consistency_strategy: maintenance_window  # static_snapshot | dual_write | incremental_reconcile | maintenance_window
    compatibility:
      min_app_version: "1.0.130"
      old_app_supported: false
    verification:
      - "no unknown site types"
      - "count(direct)+count(franchise)+count(transit)=total"
    recovery:
      strategy: forward_fix    # forward_fix | reverse_sql | pitr
      compensation_required: true

recalc_changes: []
```

### 字段要求

| 字段 | 要求 |
|---|---|
| `name` / `data_version` | 唯一步骤名；版本单调递增 |
| `checksum` | 定义 + 可执行工件 + 参数 + 相关配置 + 构建版本的哈希（Phase 1 至少覆盖定义与工件） |
| `type` | `schema` / `data` / `recalc` |
| `depends_on` | 依赖步骤；执行器按拓扑序 |
| `execution.mode` | Phase 1 支持 `single`；`batch` 预留 |
| `consistency_strategy` | 必须明确：源数据是否变化、是否双写、是否维护窗口 |
| `verification` | 结构 + 数据 + 业务不变量；至少一条可执行断言 |
| `recovery.strategy` | `forward_fix` / `reverse_sql` / `pitr`；不得留空 |

> 旧步骤一旦在生产执行，定义视为不可变；修改必须新增步骤，不能改旧 checksum 后重跑。

---

## 4. 执行模型（Phase 1）

- `schema` 迁移仍随服务启动 `m.Up()`；
- 重数据步骤走独立 `migrate-data`/ops job：
  1. 读 YAML 合同 + `data_migration_definitions`；
  2. 校验 Required Set、checksum、依赖；
  3. 获取 advisory lock（记录 `execution_id`），按拓扑序执行；
  4. 每步 `running → applied/failed`，写 `rows_affected / error_message`；
  5. 失败保留断点，人工修复后从该步重试（Phase 2 自动 resume）；
- 服务启动只做 **Required Set 校验**，不执行重数据步骤；不满足时 fail-closed（或按兼容窗口降级读）；
- Phase 1 每步尽量单事务；`batch`/checkpoint 在 Phase 2 实现。

---

## 5. 回滚与恢复

回滚必须区分三个问题：

| 情况 | 策略 |
|---|---|
| 应用版本回滚 | 部署旧包；数据库需保持向前兼容（Expand/Contract） |
| 数据变更补偿 | `forward_fix` 或 `reverse_sql`；财务数据用修正/调整记录，不覆盖历史 |
| 严重数据损坏 | PITR / 快照恢复（灾难恢复，非常规回滚） |

R4 要求：

- 备份完成时间、覆盖范围；
- 目标 RPO / RTO；
- 恢复演练记录；
- 恢复后数据完整性检查；
- 生产默认 forward-only；PITR 作为灾难恢复能力（基础设施要求，不在本仓库实现）。

---

## 6. Expand / Contract 与兼容矩阵

数据库无停机迁移按阶段编排：

```text
A Expand        加新字段/表/索引，旧代码可运行
B Compatibility 发布兼容版本（新旧读写/双写）
C Backfill      独立 migrate-data，分批回填并追平增量
D Cutover       切读，验证新旧结果一致
E Contract      确认旧版本/旧任务不再依赖后，独立发布删除旧结构
```

Contract **不得**与新版本发布绑定；需观察周期。

发布前填写兼容矩阵（模板见 `data-migration.md`）：

| 组件版本 | Schema vN | Schema vN+1 | Data Step X |
|---|---|---|---|
| App vN | 支持 | 支持 | 不依赖 |
| App vN+1 | 不支持 | 支持 | 必须完成 |
| Worker vN | 支持 | 支持 | 不依赖 |
| Worker vN+1 | 不支持 | 支持 | 必须完成 |

服务启动的 fail-closed 只针对**当前程序版本声明的最低要求**，不假设未来版本全部完成。

---

## 7. 规则重算（Recalc）

- 优先读时计算；必须落地的，按 `algorithm_version` 标记；
- 重算记录至少保留：`algorithm_version / policy_version / input_revision / calculation_run_id / calculated_at / source_reference`；
- **禁止覆盖历史财务结果**：原结算 100 → 修正为 95 时，生成修正/调整记录，保留原始记录；
- dry-run diff → 分批 → 幂等 → 完成标记；
- 不可追溯历史只标 `legacy_*`（如 `legacy_underpaid`），不静默重算。

---

## 8. 静态门禁与 registry（Phase 1）

### 8.1 显式 registry 为主

所有可能修改生产数据的入口都必须登记在 YAML 合同的 `data_changes` 中：

- SQL migration（DML）；
- Go/Python/Shell 回填脚本（`migrate-*` / `*backfill*` / `*reconcile*` / `*recalc*`）；
- 既有 `--migrate-*` flag、`scripts/migrate.sh`、`reconcile-user-cache.sh --apply`。

门禁检查：

```text
发现的可执行数据变更集合  ==  已登记的数据变更集合
```

SQL DML 关键词/AST 只做交叉校验，不是唯一发现手段（Go/Shell 入口无法靠 grep 覆盖）。

### 8.2 每次发布生成 migration inventory

即使本次没有数据迁移，也记录：

```text
schema_changes: N
data_changes: 0
recalc_changes: 0
```

让发布审计知道「检查过」，而不是「没检查」。

### 8.3 命令

```bash
bash scripts/release-data-migration-check.sh \
  --base origin/main --head HEAD \
  --contract docs/ops/releases/$(cat VERSION)/data-migrations.yaml
```

输出：`MIGRATION_FILES / SCHEMA_FILES / DML_FILES / CONTRACT / RESULT: PASS|WARN|FAIL`。

- 有 DML 或登记了 `data_changes` → YAML 合同 + Markdown 清单必须存在且覆盖每个文件；
- 仅 schema 变更 → 建议清单，可用 `--strict-schema` 强制；
- 退出码：0 通过（含 WARN），1 失败，2 用法/基础设施错误。

---

## 9. 推荐发布流程（10 阶段）

1. Release Planning：生成 YAML + Markdown 清单，确定依赖与兼容窗口；
2. Static Validation：清单、checksum、依赖、SQL/代码入口校验；
3. Production-like Rehearsal：生产快照副本预演；
4. Backup & Recovery Readiness：备份/PITR/恢复点确认；
5. Expand Deployment：部署向后兼容的 Schema + 应用；
6. Data Migration Execution：独立执行器，记录批次/步骤；
7. Data Verification：结构/数据/业务不变量；
8. Application Cutover：切换读写路径并观察；
9. Contract Deployment：兼容窗口结束后清理旧结构；
10. Release Closure：账本、验证结果、审计证据归档。

不是每次发布都跑全部阶段，但每个阶段必须能独立判断是否需要执行。

---

## 10. 评审决定（2026-12-11）

| 问题 | 决定 |
|---|---|
| 数据版本粒度 | 全局 release + 每步 `data_version`；域级版本后续再引入 |
| 执行时机 | 重数据步骤统一独立 Job；启动只校验 |
| 回滚策略 | 生产默认 forward-only + 补偿；PITR 作为灾难恢复 |
| 重算边界 | 读时优先；财务历史禁止静默覆盖 |
| 跨库迁移 | 各库独立账本 + Release Coordinator（Phase 3） |

---

## 11. 非目标

- 不替代 Issue 级 `pre-ready-check`；
- 不自动执行生产迁移；执行仍由发布流程/Owner 决定；
- 不引入完整 SQL Parser；Phase 1 以显式 registry + 关键词/AST 交叉校验为准；
- 不在本仓库实现 PITR；仅定义发布检查项；
- 不在 Phase 1 实现批次断点/跨库 Saga/域级数据版本。

---

## 12. 模板

- 人工清单：`docs/ops/releases/_template/data-migration.md`
- 机器合同：`docs/ops/releases/_template/data-migrations.yaml`
- 当前版本：`docs/ops/releases/<VERSION>/data-migration.md` + `data-migrations.yaml`
