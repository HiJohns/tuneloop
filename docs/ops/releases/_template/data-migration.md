# 数据迁移清单 — <VERSION>

> 模板：复制到 `docs/ops/releases/<VERSION>/data-migration.md` 后填写。
> 规则：`docs/ops/release-data-migration.md`（三层产物：代码 / Schema / Data + 数据版本）。
> 无数据迁移（仅 schema）时可保留本文件并勾选「无数据迁移」，但 schema 变更仍建议填写预演/回滚。

- 目标数据版本：<!-- 发布后应达到的 data_version -->
- 当前数据版本：<!-- 发布前生产 data_version（无账本时写 0/unknown） -->
- Schema 目标版本：<!-- 发版包内最新 migration 编号 -->

## 变更清单

| migration / 脚本 | 类型（schema/data/recalc） | 说明 | 负责人 |
|---|---|---|---|
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | schema |  |  |
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | data |  |  |
| `scripts/xxx-backfill.sh` | data | 链外，需 ledger |  |

## 数据版本与步进

> 每个数据步骤一行；`data_version` 单调递增，完成一步更新一步。

| step | data_version | name | precondition | verify | rollback/compensation | status |
|---|---|---|---|---|---|---|
| 1 | 1 |  |  |  |  | pending |

## 数据迁移

> 有 DML 的每个 migration / 脚本都必须有一行；字段缺失视为未完成。

| migration / 脚本 | data_version | 影响行数（预估/实测） | 幂等（是/否+机制） | checksum | 锁/耗时 | 回滚/补偿 | 验证 SQL | status |
|---|---|---|---|---|---|---|---|---|
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | 1 |  |  |  |  |  |  | pending |

**重算**：有 / 无
**Ledger**：需要 / 不需要（需要时写 `data_migration_runs` 名称）

## 重算

- 规则/口径：
- 影响范围：
- 策略：读时计算 / 落地重算 / 只标 legacy
- `algorithm_version` / `policy_version`：
- dry-run diff：附件/命令/结果
- 分批/幂等/完成标记：

## 预演

- 生产快照副本（库名/时间）：
- 执行命令（含 migrate-data 步骤）：
- 结果：行数 / 耗时 / 锁 / 错误
- 与生产数据量差异：

## 回滚

- DB 备份/快照（位置/时间）：
- 迁移 down / 补偿 SQL：
- 链外 backfill 回滚/补偿：
- 回退版本/包：

## 验证

- 迁移后计数：
- 抽样查询：
- 接口/报表核对：
- `data_migration_runs` 核对（应跑 = 已跑）：
- `data_version` 达到目标值：
- 监控项（FATAL/panic/错误率）：

## 启动校验

- 服务启动要求：`data_version >= <target>`（不满足 fail-closed）
- 兼容窗口：旧代码在回填期间是否可用（expand/contract）：
