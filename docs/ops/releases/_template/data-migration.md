# 数据迁移清单 — <VERSION>

> 机器合同：`data-migrations.yaml`（执行器/校验器读取）
> 本文档：人类评审与审计证据（为什么做、怎么做、预演/风险/回滚）。
> 规则：`docs/ops/release-data-migration.md`。

- 目标数据版本：<!-- 水位 -->
- 当前数据版本：<!-- 生产当前水位 -->
- Schema 目标版本：<!-- 发版包内最新 migration 编号 -->
- Required Set：<!-- 见 YAML required_data_migrations -->

## 变更清单

| migration / 脚本 | 类型（schema/data/recalc） | legacy_schema_dml | 说明 | 负责人 |
|---|---|---|---|---|
| `scripts/data-migrations/xxx.sql` | data | 否 | 独立执行 |  |
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | data | **是** | 随 m.Up()，不得重复执行 |  |

## 数据版本与步进

| step | data_version | name | depends_on | applied_evidence | consistency_strategy | verify | recovery | status |
|---|---|---|---|---|---|---|---|---|
| 1 | 1 |  |  | schema_embedded / data_migration_runs |  |  |  | pending |

## 数据迁移

| migration / 脚本 | data_version | 影响行数（scanned/affected/skipped） | 幂等 | checksum | 锁/耗时/超时 | 回滚/补偿 | 验证 | status / verification |
|---|---|---|---|---|---|---|---|---|
| `scripts/data-migrations/xxx.sql` | 1 |  |  |  |  |  |  | pending / pending |

**single 限制**：`max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds`（超出在提交前中止；不可靠中止的工件不得用 single）

**Ledger**：`data_migration_definitions` / `data_migration_runs`（Phase 1B）；`data_migration_batches`（Phase 2）

**执行边界**：
- `legacy_schema_dml: true` → 由 `m.Up()` 执行，登记后不得再由 `migrate-data` 执行；
- 其他 → 必须由独立 `migrate-data`/ops job 执行。

**Applied Evidence**：
- `schema_embedded` → `schema_migrations` 对应版本 + 工件身份（sha256 / 不可变 migration）；不要求 `data_migration_runs`；
- 独立 `single` → `data_migration_runs` 对应定义 `status=applied` + checksum；
- Required Set 校验使用两者并集。

**发布顺序**（A/B 二选一）：
- A：迁移先于新应用（旧应用运行 → Expand → Data Migration → Verify → 新应用 → Cutover）
- B：兼容版本过渡（Expand → 兼容版本 → Data Migration → Verify → 正式版本 → Cutover）
- fail-closed：不满足 Required Set 时应用不得进入可服务状态（退出或 readiness 不通过）

## 重算

- 规则/口径：
- 影响范围：
- `algorithm_version` / `policy_version` / `input_revision` / `calculation_run_id`：
- 策略：读时计算 / 落地重算 / 只标 legacy
- 修正/调整记录（禁止覆盖历史财务结果）：
- dry-run diff：
- 分批/幂等/完成标记：

## 兼容矩阵

| 组件 | 最低版本 | 旧版本可用 | Schema vN | Schema vN+1 | Data Step |
|---|---|---|---|---|---|
| api |  |  | 支持 | 支持/不支持 |  |
| worker |  |  | 支持 | 支持/不支持 |  |

## 预演

- 生产快照副本（库名/时间）：
- 执行命令（含 migrate-data 步骤）：
- 结果：行数 / 耗时 / 锁 / 错误
- 与生产数据量差异：

## 回滚

### 单步骤数据恢复

- `data_change_strategy`：forward_fix / reverse_sql
- 补偿 SQL/步骤：
- 补偿验证（生产快照副本）：

### 应用回滚

- 旧版本兼容性（Expand/Contract 阶段）：
- 回退版本/包：

### 灾难恢复

- PITR / 快照：
- 恢复点 / RPO / RTO：
- 恢复演练记录：
- 恢复后数据完整性检查：

## 验证

- 结构验证（列/索引）：
- 数据验证（NULL/行数/重复/映射完整）：
- 业务不变量（结构化 assertion）：
- `data_migration_runs`：Required Set ⊆ Applied Set，checksum 一致
- `status=applied` 且 `verification_status=passed`
- `data_version` 水位：
- 监控（FATAL/panic/错误率）：

## 启动校验

- 当前程序版本 Required Set 已 applied；不满足 fail-closed
- 旧代码兼容窗口：expand/contract 哪一阶段结束
