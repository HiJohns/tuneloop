# 数据迁移清单 — <VERSION>

> 模板：复制到 `docs/ops/releases/<VERSION>/data-migration.md` 后填写。
> 无数据迁移（仅 schema）时可保留本文件并勾选「无数据迁移」，但 schema 变更仍建议填写预演/回滚。

## 变更清单

| migration / 脚本 | 类型（schema/data/recalc） | 说明 | 负责人 |
|---|---|---|---|
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | schema |  |  |
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` | data |  |  |
| `scripts/xxx-backfill.sh` | data | 链外，需 ledger |  |

## 数据迁移

> 有 DML 的每个 migration / 脚本都必须有一行；字段缺失视为未完成。

| migration / 脚本 | 影响行数（预估/实测） | 幂等（是/否+机制） | 锁/耗时 | 回滚/补偿 | 验证 SQL |
|---|---|---|---|---|---|
| `backend/database/migrations/XXXXXXXXXXX_xxx.up.sql` |  |  |  |  |  |

**重算**：有 / 无
**Ledger**：需要 / 不需要（需要时写 `data_migration_runs` 名称）

## 重算

- 规则/口径：
- 影响范围：
- 策略：读时计算 / 落地重算 / 只标 legacy
- dry-run diff：附件/命令/结果
- 分批/幂等/完成标记：

## 预演

- 生产快照副本（库名/时间）：
- 执行命令：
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
- 监控项（FATAL/panic/错误率）：
