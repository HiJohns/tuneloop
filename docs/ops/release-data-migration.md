# 发布数据迁移与重算清单（Release Data Migration）

> 适用：tuneloop 生产/预生产大版本升级。目标是把「DDL 能自动跑」升级为
> 「DDL + 数据回填 + 规则重算都有清单、有预演、有回滚、有验证」。

## 1. 为什么需要这份清单

现有流程已经覆盖：

- `backend/database/migrations/` 的 up/down 迁移、启动时 `BootstrapDatabase()` 自动执行；
- 包过期保护（DB 版本超前于包 → FATAL）；
- `validateDatabaseSchema`（模型列）与 `verifyMigrationArtifacts`（登记过的表/列）。

但没有覆盖：

- **迁移链之外的 backfill**（`--migrate-*`、`scripts/migrate.sh`、`reconcile-user-cache.sh --apply`）；
- **业务规则变更后的存量重算**（结算/定价/角色/积分等）；
- **数据迁移的完成判定**（版本号到了、列存在，不代表数据已回填）；
- **迁移前备份、预演、数据回滚**。

## 2. 三类变更必须分开写

| 类型 | 示例 | 执行方式 | 必须写进清单 |
|---|---|---|---|
| Schema（DDL） | 加表/加列/索引 | 迁移链自动执行 | 迁移版本、兼容窗口（expand/contract） |
| Data（DML） | `UPDATE` 归一、`INSERT` 初始化、回填 | 迁移链或 ops 脚本 | 影响行数、幂等、锁/耗时、回滚/补偿、验证 SQL |
| Recalc（规则） | 结算算法、定价、角色镜像 | 通常 ops 批处理 | 口径、范围、dry-run diff、分批、幂等、标记 |

> 原则：**能读时计算的就不要落地重算**；必须落地的，先 dry-run diff，再分批、幂等、可回滚。

## 3. 强制规则

### R1 每次发版必须有 manifest（仅当有数据迁移）

变更集包含 `backend/database/migrations/*.up.sql` 且含 DML（`INSERT/UPDATE/DELETE/TRUNCATE/MERGE` 或 `CREATE TABLE AS SELECT`）时：

```
docs/ops/releases/<VERSION>/data-migration.md
```

必须存在，并覆盖本次变更的**每一个** migration 文件。

### R2 manifest 必须包含

- `## 变更清单`：本次所有 migration / 脚本；
- `## 数据迁移`：每项的影响行数、**幂等**、锁/耗时、**回滚/补偿**、**验证** SQL；
- `## 重算`：是否需要重算、口径、范围、dry-run 结果；
- `## 预演`：生产快照副本上的执行结果（行数/耗时/锁）；
- `## 回滚`：DB 快照/补偿 SQL/回退版本；
- `## 验证`：迁移后计数、抽样、接口/报表核对。

### R3 迁移链之外的 backfill 必须有 ledger

`--migrate-*`、`scripts/migrate.sh`、`reconcile-user-cache.sh --apply`、租户 ID 回填等
不随 `m.Up()` 执行的动作，必须：

1. 在 manifest 的 `## 数据迁移` 中列出；
2. 执行后写 `data_migration_runs(name, version, checksum, applied_at)`（或等价 marker 表）；
3. 发布后校验「应跑集合 = 已跑集合」。

### R4 迁移前备份 + 预演

- 生产迁移前做 `pg_dump` 或存储快照，保留回退点；
- 用生产快照副本预演，记录耗时/锁/行数；
- 大表按 expand/contract：加列 → 回填 → 切读 → 删旧列；
- **禁止**在数据迁移上依赖 dirty 自动 `Force`：dirty 必须人工确认后再继续。

### R5 重算口径

- 读时计算优先（定价/角色派生）；
- 必须落地的存量重算：dry-run diff → 分批 → 幂等 → 完成标记；
- 不可追溯的历史数据只标记 `legacy_*`（如 `legacy_underpaid`），**不静默重算**；
- 重算前后都要有可核对的计数/抽样。

## 4. 发布流程（增量）

```bash
# 0) 生成/填写本次 manifest（模板见下）
mkdir -p docs/ops/releases/$(cat VERSION)
cp docs/ops/releases/_template/data-migration.md \
   docs/ops/releases/$(cat VERSION)/data-migration.md

# 1) 结构/数据迁移静态门禁（在发布分支上；不连库）
bash scripts/release-data-migration-check.sh \
  --base origin/main --head HEAD

# 2) 生产快照副本预演（ops）
#    - 跑迁移、记录耗时/锁/行数
#    - 填写 manifest 的 ## 预演 / ## 回滚 / ## 验证

# 3) 发布前 DB 备份
#    pg_dump / 存储快照（保留回退点）

# 4) 正常发布（make release / deploy.sh）
#    启动时自动执行迁移链；链外 backfill 按 manifest 执行并写 ledger

# 5) 发布后验证
#    执行 manifest 的 ## 验证 SQL；核对 data_migration_runs
```

### 静态检查输出

```
MIGRATION_FILES=... SCHEMA_FILES=... DML_FILES=...
MANIFEST=docs/ops/releases/<VERSION>/data-migration.md
RESULT: PASS|WARN|FAIL
```

- `FAIL`：有 DML 但 manifest 缺失/未覆盖文件/缺关键字段；
- `WARN`：只有 schema 变更、没有 manifest（建议补，但不是硬阻断）；
- 退出码：0 通过（含 WARN），1 失败，2 用法/基础设施错误。

## 5. 示例（本仓已发生过的类型）

| 变更 | 类型 | 处理 |
|---|---|---|
| `20261209001_site_type_enum_3256` | Data（UPDATE 归一） | manifest 写影响行数/未知值 fail-fast/回滚 SQL |
| `20261116001_settlement_ledger_2360` | Schema + Data（状态回填） | 历史结算只标 `legacy_*`，不重算；预演 + 验证 |
| `20261128001_users_roles_mirror_2626` | Schema（加列） | 存量留空，跨库回填另立 ops 单并写 ledger |
| `scripts/reconcile-user-cache.sh --apply` | 链外 Data | 写 manifest + `data_migration_runs` + 前后计数 |
| 定价 v2 / 角色派生 | Recalc（读时） | 不落地重算；只验证读路径一致 |

## 6. 非目标

- 不替代 `pre-ready-check`（那是 Issue 级代码/证据门禁）；
- 不自动执行生产迁移；执行仍由发布流程/Owner 决定；
- 不改变现有 `migrations` 命名与 `BootstrapDatabase` 行为。

## 7. 模板

- 空模板：`docs/ops/releases/_template/data-migration.md`
- 当前版本：`docs/ops/releases/<VERSION>/data-migration.md`
