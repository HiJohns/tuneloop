# 数据迁移清单 — <VERSION>

> 机器合同：`data-migrations.yaml`（执行器/校验器读取）
> 本文档：人类评审与审计证据（为什么做、怎么做、预演/风险/回滚）。
> 规则：`docs/ops/release-data-migration.md`（三层产物 + 版本/账本 + Phase 1/2/3）。

- 目标数据版本：<!-- 发布后应达到的 data_version（仅水位） -->
- 当前数据版本：<!-- 发布前生产 data_version（无账本时写 0/unknown） -->
- Schema 目标版本：<!-- 发版包内最新 migration 编号 -->
- Required Set：<!-- 必须全部 applied 的步骤，见 YAML required_data_migrations -->

## 变更清单

| migration / 脚本 | 类型（schema/data/recalc） | 说明 | 负责人 |
|---|---|---|---|
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | schema |  |  |
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | data |  |  |
| `scripts/xxx-backfill.sh` | data | 链外，需 ledger |  |

## 数据版本与步进

> 每个数据步骤一行；`data_version` 仅水位，完成判定用 Required Set ⊆ Applied Set。

| step | data_version | name | depends_on | consistency_strategy | verify | recovery | status |
|---|---|---|---|---|---|---|---|
| 1 | 1 |  |  |  |  |  | pending |

## 数据迁移

> 有 DML 的每个 migration / 脚本都必须有一行；字段缺失视为未完成。

| migration / 脚本 | data_version | 影响行数（预估/实测） | 幂等（是/否+机制） | checksum | 锁/耗时 | 回滚/补偿 | 验证 SQL | status |
|---|---|---|---|---|---|---|---|---|
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | 1 |  |  |  |  |  |  | pending |

**Ledger**：`data_migration_definitions` / `data_migration_runs`（Phase 1）；`data_migration_batches`（Phase 2）

## 重算

- 规则/口径：
- 影响范围：
- 策略：读时计算 / 落地重算 / 只标 legacy
- `algorithm_version` / `policy_version` / `input_revision` / `calculation_run_id`：
- 修正/调整记录（禁止覆盖历史财务结果）：
- dry-run diff：附件/命令/结果
- 分批/幂等/完成标记：

## 兼容矩阵

| 组件版本 | Schema vN | Schema vN+1 | Data Step |
|---|---|---|---|
| App vN | 支持 | 支持 | 不依赖 |
| App vN+1 | 不支持 | 支持 | 必须完成 |
| Worker vN | 支持 | 支持 | 不依赖 |
| Worker vN+1 | 不支持 | 支持 | 必须完成 |

## 预演

- 生产快照副本（库名/时间）：
- 执行命令（含 migrate-data 步骤）：
- 结果：行数 / 耗时 / 锁 / 错误
- 与生产数据量差异：

## 回滚

- DB 备份/快照（位置/时间）：
- PITR 恢复点 / 目标 RPO / RTO：
- 迁移 down / 补偿 SQL：
- 链外 backfill 回滚/补偿：
- 应用回滚兼容性（旧版本是否可运行）：
- 回退版本/包：

## 验证

- 结构验证（列/索引）：
- 数据验证（NULL/行数/重复/映射完整）：
- 业务不变量验证（权限/金额/报表）：
- `data_migration_runs` 核对（Required Set ⊆ Applied Set，checksum 一致）：
- `data_version` 达到目标水位：
- 监控项（FATAL/panic/错误率）：

## 启动校验

- 服务启动要求：当前程序版本的 Required Set 已 applied；不满足 fail-closed
- 旧代码兼容窗口：expand/contract 哪一阶段结束
