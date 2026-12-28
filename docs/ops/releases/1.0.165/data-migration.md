# 数据迁移清单 — 1.0.165

> 机器合同：`docs/ops/releases/1.0.165/data-migrations.yaml`（执行器/校验器读取）
> 本文档：人类评审与审计证据（为什么做、怎么做、预演/风险/回滚）。
> 规则：`docs/ops/release-data-migration.md`。

- 目标数据版本：2
- 当前数据版本：1（1.0.130 `site_type_enum_3256`，`schema_embedded`；本仓库无独立 `data_migration_runs` 记录）
- Schema 目标版本：20261225001（本发布包内最新 migration）
- Required Set：`instrument_org_backfill_3246`
- inventory：schema_changes: 7 / data_changes: 1 / recalc_changes: 0

## 变更清单

本表覆盖 `git diff --name-only <prod-build> <preprod-build> -- 'backend/database/migrations/*.up.sql'` 的全部 8 个文件（prod `e8e11b898` → preprod `7bb14448f`）。每项均有成对 `.down.sql`。

| migration / 脚本 | 类型（schema/data/recalc） | legacy_schema_dml | 说明 | 负责人 |
|---|---|---|---|---|
| `backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql` | schema | 否 | `repair_requests` 增加 `adjust_type` / `adjust_note` 列及注释（#3622） | dev |
| `backend/database/migrations/20261218002_site_member_transfer_requests_3623.up.sql` | schema | 否 | 新建 `site_member_transfer_requests` 表与索引；`notifications.type` 扩宽到 `VARCHAR(64)`（#3623） | dev |
| `backend/database/migrations/20261219001_repair_service_adjust_split_3662.up.sql` | schema | 否 | `repair_requests` 增加 `adjust_labor_cents` / `adjust_material_cents` 列及注释（#3662） | dev |
| `backend/database/migrations/20261220001_repair_request_created_by.up.sql` | schema | 否 | `repair_requests` 增加 `created_by` 列与索引 | dev |
| `backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql` | data | **是** | 回填 `instruments.org_id`：绑定站点取站点 `org_id`，其余 NULL 回退 `tenant_id`；随 `m.Up()` 执行，幂等 | dev |
| `backend/database/migrations/20261224001_repair_request_service_address_3727.up.sql` | schema | 否 | `repair_requests` 增加 `service_address VARCHAR(500) NOT NULL DEFAULT ''`（#3727） | dev |
| `backend/database/migrations/20261224002_rename_service_address_to_return_address.up.sql` | schema | 否 | 将 `repair_requests.service_address` 重命名为 `return_address`（#3727） | dev |
| `backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.up.sql` | schema | 否 | `repair_requests` 增加 `adjust_logistics_cents` 列及注释（#3720） | dev |

规则：7 个 schema-only 迁移仅由 `m.Up()` 建/改结构，不进入 `data_changes`；本发布唯一数据步骤是 `instrument_org_backfill_3246`（`legacy_schema_dml: true`，不得再作为独立 `migrate-data` 步骤执行）。

## 数据版本与步进

| step | 数据版本（data_version） | name | depends_on | applied_evidence | consistency_strategy | verify | recovery | status |
|---|---|---|---|---|---|---|---|---|
| 1 | 2 | `instrument_org_backfill_3246` | — | `schema_embedded` | `maintenance_window` | `instruments_org_nonnull_zero` + `instrument_site_org_aligned_zero`（均 blocking） | `forward_fix`（`down` 为 no-op，不反向删除 org_id） | pending |

- 步进：上一个已登记数据步骤为 1.0.130 的 `site_type_enum_3256`（`data_version=1`）；本发布推进到 `data_version=2`。
- 无 recalc、无独立 `single` 步骤，因此不适用 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds` 四项限制。
- `legacy_schema_dml: true` 表示唯一执行者是启动链 `m.Up()`；不产生独立 `data_migration_runs.execution_id`。

## 数据迁移

| migration / 脚本 | data_version | 影响行数（scanned/affected/skipped） | 幂等 | checksum | 锁/耗时/超时 | 回滚/补偿 | 验证 | status / verification |
|---|---|---|---|---|---|---|---|---|
| `backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql` | 2 | 生产/预生产只读核对当前 `instruments` 221 行、`org_id IS NULL` 0 行、站点 org 不一致 0 行；实际 `affected` 以启动迁移执行结果为准（不记录未观测值） | 是（两条条件 `UPDATE`，等值/幂等；重复 `m.Up()` 不产生额外变更） | `sha256:2df6fb0d640c61befaeed8a0e28611fd81090b2d77b11e2eee89b476f151ef0e` | 随 `schema_embedded` 启动迁移窗口在事务内执行；不适用 `single` 的锁/语句超时四项限制 | `down.sql` 为 no-op（不反向清空 `org_id`，避免重新隐藏乐器）；异常修正采用新前向迁移补偿 | `instruments_org_nonnull_zero` / `instrument_site_org_aligned_zero` | pending / pending |

**执行边界**：

- 本迁移位于自动迁移链 `backend/database/migrations/`，`legacy_schema_dml: true` 且 `execution.mode: schema_embedded`；登记后不得再以独立 `migrate-data` 执行。
- 不要求 `data_migration_runs.execution_id`（`schema_embedded` 路径不落独立执行记录）；完成证据 = `schema_migrations` 版本 `20261222001` 及其后版本成功 + 包内 migration 文件 sha256 身份匹配。

**Applied Evidence**：

- `schema_migrations` 版本 `>= 20261222001` 且 `dirty=false`；
- 工件身份：`backend/database/migrations/20261222001_instrument_org_backfill_3246.up.sql` 的 sha256 为 `b353f312db927a5685dfed997d203b12883c9e1eba8bd30258fcb79357cb227d`，与合同 `artifact.sha256` 一致；
- 版本号本身不能证明执行内容，须同时核对不可变文件身份。

**发布顺序**（路径 A）：

1. 旧应用（1.0.138）继续运行；
2. 部署 1.0.165 → 启动时 `m.Up()` 依次执行 7 个 schema 迁移与 `20261222001` 数据回填；
3. 执行两条 blocking 业务验证（org_id 无 NULL、站点 org 对齐差集 0）；
4. 新应用进入可服务状态。

fail-closed：Required Set 未 applied 或业务验证不通过时，应用不得进入可服务状态。

## 重算

- 本版本无 `type=recalc` 步骤。
- `algorithm_version` / `policy_version` / `input_revision` / `calculation_run_id`：不适用。
- 策略：不重算任何历史业务数值。

## 兼容矩阵

| 组件 | 最低版本 | 旧版本可用 | Schema 20261225001 | Data Step |
|---|---|---|---|---|
| api | 1.0.165 | 否（旧版本缺少新列/权限与 org 回填） | 支持 | `instrument_org_backfill_3246` |
| worker | — | 不适用（本仓库无独立 worker 进程） | — | — |

## 预演

- 只读核对（`SELECT`，不改数据）：
  - 生产库 `tuneloop`：`schema_migrations` 版本 `20261217001`；`instruments` 221 行，`org_id IS NULL` 0 行，站点 org 不一致 0 行。
  - 预生产快照 `tuneloop_pre_snapshot`：`schema_migrations` 版本 `20261225001`（本发布包迁移均已执行）；`instruments` 221 行，`org_id IS NULL` 0 行，站点 org 不一致 0 行；`data_migration_definitions` / `data_migration_runs` 为空（`schema_embedded` 不写独立账本）。
- 预演结论：生产当前无待回填 NULL/站点不一致行，迁移在生产为幂等空/少量补偿操作；预生产已验证相同迁移链与业务不变量。
- 复现命令（只读）：

  ```bash
  # 生产
  ssh cadenza "docker exec <postgres-container> psql -U tuneloop_user -d tuneloop -At -F '|' -c \"
    SELECT (SELECT version FROM schema_migrations ORDER BY version DESC LIMIT 1),
           (SELECT COUNT(*) FROM instruments),
           (SELECT COUNT(*) FROM instruments WHERE org_id IS NULL),
           (SELECT COUNT(*) FROM instruments i JOIN sites s ON s.id=i.site_id WHERE s.org_id IS NOT NULL AND i.org_id IS DISTINCT FROM s.org_id);
  \""
  # 预生产
  ssh cadenza "docker exec <postgres-container> psql -U tuneloop_user -d tuneloop_pre_snapshot -At -F '|' -c \"
    SELECT (SELECT version FROM schema_migrations ORDER BY version DESC LIMIT 1),
           (SELECT COUNT(*) FROM instruments),
           (SELECT COUNT(*) FROM instruments WHERE org_id IS NULL),
           (SELECT COUNT(*) FROM instruments i JOIN sites s ON s.id=i.site_id WHERE s.org_id IS NOT NULL AND i.org_id IS DISTINCT FROM s.org_id);
  \""
  ```

## 回滚

### 单步骤数据恢复

- `data_change_strategy`：`forward_fix`
- `compensation_required`：`false`
- 说明：`20261222001_instrument_org_backfill_3246.down.sql` 为 no-op；反向清空 `org_id` 会导致站点/租户数据重新不可见，故不自动反向；如发现回填异常，使用新前向迁移修正并重新验证两条 blocking 断言。

### 应用回滚

- 旧版本兼容性：本发布走路径 A 单次切换；回退到上一生产包 `tuneloop_20261218-144251_e8e11b898.zip`。
- 回退后 schema 可能保留新列/新表（Expanded DDL 对旧代码向后兼容），数据回填保留（不被旧代码阻断）；必需时由后续发布继续修正。

### 灾难恢复

- PITR / 快照：依赖数据库 PITR（`method: pitr`）。
- RPO / RTO：`15m` / `1h`（目标值）。
- 恢复后数据完整性检查：`schema_migrations` 版本与 migration 文件 sha256、两条 blocking 验证、`instruments` 计数核对。

## 验证

- 结构验证：7 个 schema 迁移新增列/表/索引/列重命名；启动时 `validateModelColumns` 与 `defaultMigrationArtifacts` 校验工件存在，缺失即 FATAL。
- 数据验证：
  - `SELECT COUNT(*) FROM instruments WHERE org_id IS NULL;` → 0
  - `SELECT COUNT(*) FROM instruments i JOIN sites s ON s.id=i.site_id WHERE s.org_id IS NOT NULL AND i.org_id IS DISTINCT FROM s.org_id;` → 0
- 业务不变量：以上两条即合同 `verification` 的 blocking assertion。
- Applied Evidence：Required Set `instrument_org_backfill_3246` ⊆ `schema_migrations` 已应用版本（`20261222001`）∪ 工件身份（sha256 匹配）。
- `data_version` 水位：step 1 → `data_version=2`（展示用，不作为唯一判定）。
- 监控：发布后观察窗口按 `docs/ops/release-checklist.md`（若存在）/发布流程要求，确认 FATAL/panic 为空、`/api/config` 版本正确、关键 API 可用。

## 启动校验

- 当前程序版本 Required Set 已 applied；不满足时 fail-closed 拒绝进入可服务状态。
- 旧代码兼容窗口：无（路径 A 单次切换；旧版本缺少新列与新权限/组织回填）。
