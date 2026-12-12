# 数据迁移清单 — 1.0.130

> 机器合同：`docs/ops/releases/1.0.130/data-migrations.yaml`（执行器/校验器读取）
> 本文档：人类评审与审计证据（为什么做、怎么做、预演/风险/回滚）。
> 规则来源：`docs/ops/release-data-migration.md`（§2.4 Applied Evidence、§4 合同 §9 静态门禁）。

- 目标数据版本：1
- 当前数据版本：—（1.0.130 首次登记；本步骤随 `m.Up()` 执行，无 `data_migration_runs` 记录）
- Schema 目标版本：20261212001
- Required Set：site_type_enum_3256
- inventory：schema_changes: 3 / data_changes: 1 / recalc_changes: 0

## 变更清单

生成命令：`git diff --name-only origin/main...HEAD -- 'backend/database/migrations/*.up.sql'`（下表为该命令的全部命中文件）。

| migration / 脚本 | 类型（schema/data/recalc） | legacy_schema_dml | 说明 | 负责人 |
|---|---|---|---|---|
| `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` | data | **是** | `sites.type` 枚举归一（NULL/空串/`直营店`→`direct`，`加盟店`→`franchise`，其余 fail-fast）；随 `m.Up()` 执行，不得再由 `migrate-data` 执行 | dev |
| `backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql` | schema | 否 | 唯一索引由 `(user_id)` 改为 `(user_id, kind)`；纯 DDL，无数据变更 | dev |
| `backend/database/migrations/20261211002_data_migration_ledger_3308.up.sql` | schema | 否 | 账本三表 + 定义不可变触发器；纯 DDL，无数据变更 | dev |
| `backend/database/migrations/20261212001_tenant_user_profiles_3299.up.sql` | schema | 否 | 新建 `tenant_user_profiles`（组织昵称）+ 唯一索引 `(tenant_id, user_id)` + 注释；纯 DDL，无数据变更 | dev |

规则：schema-only 迁移（上表后三条）不进入 `data_changes`，只由 `m.Up()` 建结构；本发布唯一数据步骤是 `site_type_enum_3256`。

## 数据版本与步进

| step | 数据版本 | name | depends_on | applied_evidence | consistency_strategy | verify | recovery | status |
|---|---|---|---|---|---|---|---|---|
| 1 | 1 | `site_type_enum_3256` | — | `schema_embedded` | `maintenance_window` | `unknown_site_type_zero` + `site_type_count_conserved`（均 blocking） | `reverse_sql`（`down.sql`，有损） | pending |

- 步进：本发布只有 step 1（`data_version` 逐步骤 +1，本步为 1）；无 recalc、无独立 `single` 步骤，因此不需要 `max_expected_rows` 等四项限制。
- 同一步骤不得以独立执行方式重复登记（`legacy_schema_dml: true` 即 `m.Up()` 唯一执行者）。

## 数据迁移

| migration / 脚本 | data_version | 影响行数（scanned/affected/skipped） | 幂等 | checksum | 锁/耗时/超时 | 回滚/补偿 | 验证 | status / verification |
|---|---|---|---|---|---|---|---|---|
| `backend/database/migrations/20261209001_site_type_enum_3256.up.sql` | 1 | 待 #3311 受控副本回填（本单不写库，不记录未观测数值） | 是（等值 UPDATE + 只读校验；重复 `m.Up()` 不产生变更） | `sha256:2262eac3bbbb0883021e3196c56a2421e69aaf3e6921e5c9d0ef02fab4446c3f` | 随 `schema_embedded` 启动迁移窗口执行，不适用 `single` 的 `lock_timeout/statement_timeout` 四项限制 | `backend/database/migrations/20261209001_site_type_enum_3256.down.sql`（有损：NULL/空串与 `直营店` 回滚后统一为 `直营店`） | `unknown_site_type_zero` / `site_type_count_conserved` | pending / pending（1.0.130 尚未发布） |

**执行边界**：

- `legacy_schema_dml: true` → 由 `m.Up()` 执行；登记后不得再由 `migrate-data` 执行（双重执行会重复写数据/重复审计）。
- 不要求 `data_migration_runs.execution_id`（`schema_embedded` 路径不落独立执行记录）。

**Applied Evidence**：

- 判据一：`schema_migrations` 存在 `version >= 20261209001` 且 `dirty = false`；
- 判据二（工件身份）：`sha256sum backend/database/migrations/20261209001_site_type_enum_3256.up.sql` 等于合同 `artifact.sha256`（`5bf4a979013a7ce5dba9841a2e75c832a661c7cdb445b3cfd3e8ce89ad3694a8`）。
- **版本号本身不能证明执行的是哪份 SQL**，必须同时核对工件身份；已执行 migration 不可变（修复只能新增迁移步骤）。

**发布顺序**（路径 A）：

1. 旧应用继续运行；
2. 部署 1.0.130 → 启动时 `m.Up()` 先执行 `20261209001`（数据归一）与三个 schema 迁移；
3. 执行两条 blocking 业务验证（未知类型 0、计数守恒）；
4. 新应用进入可服务状态。

fail-closed：Required Set（`site_type_enum_3256`）未 applied 或业务验证不通过时，应用不得进入可服务状态。`api` 旧版本可用性 = 否（旧写入仍会产生 `直营店/加盟店` 或未知值，破坏归一枚举）。

## 重算

- 本版本无 `type=recalc` 步骤。
- `algorithm_version` / `policy_version` / `input_revision` / `calculation_run_id`：不适用（本发布不重算任何历史业务数值）。
- 策略：不适用。

## 兼容矩阵

| 组件 | 最低版本 | 旧版本可用 | Schema 20261209001 | Data Step |
|---|---|---|---|---|
| api | 1.0.130 | 否（旧版本仍可能写入非归一枚举值） | 支持 | `site_type_enum_3256` |
| worker | — | 不适用（本仓库无独立 worker 进程） | — | — |

## 预演

- 快照库：`tuneloop_pre_snapshot`（预生产快照库；预生产环境运行 1.0.130，`/api/config` 的 `build` 短码 `d3ad16a9c`）。
- 执行来源：预生产 1.0.130 部署时由 `m.Up()` 执行该迁移（不是单独 `migrate-data`；无 `data_migration_runs` 行）。
- 只读核对（全部是 `SELECT`，不改数据）：

| 核对项 | 观测值 | 判据 |
|---|---|---|
| 当前库 | `tuneloop_pre_snapshot` | 必须是快照库，不是其它库 |
| `schema_migrations` 行数 | 1 行 | 单行即本步骤已提交 |
| `schema_migrations` 版本 / dirty | `20261209001` / `false` | 版本 >= 20261209001 且未 dirty |
| `sites` 总行数 | 9 | 单一快照内计数 |
| `sites.type` 分布 | direct 7 / franchise 0 / transit 2 | 三者之和必须等于总行数 |
| 未知类型（`type IS NULL` 或非枚举） | 0 | 必须为 0 |

- 复现命令（只读，可重复执行）：

  ```bash
  # 库名与容器
  ssh cadenza "docker ps --format '{{.Names}}' | grep -i postgres"
  # Applied Evidence + 业务验证（同一快照、单条 SQL）
  ssh cadenza "docker exec <postgres-container> psql -U tuneloop_user -d tuneloop_pre_snapshot -At -F '|' -c \"
    SELECT current_database(),
           (SELECT COUNT(*) FROM schema_migrations),
           (SELECT COUNT(*) FROM schema_migrations WHERE version >= 20261209001 AND NOT dirty),
           (SELECT COUNT(*) FROM schema_migrations WHERE version >= 20261209001 AND dirty),
           (SELECT COUNT(*) FROM sites),
           (SELECT COUNT(*) FROM sites WHERE type = 'direct'),
           (SELECT COUNT(*) FROM sites WHERE type = 'franchise'),
           (SELECT COUNT(*) FROM sites WHERE type = 'transit'),
           (SELECT COUNT(*) FROM sites WHERE type IS NULL OR btrim(type) = '' OR type NOT IN ('direct','franchise','transit'));
  \""
  # 工件身份（与合同 artifact.sha256 比对）
  sha256sum backend/database/migrations/20261209001_site_type_enum_3256.up.sql
  ```

- 覆盖缺口（不掩盖）：该快照没有 `franchise` 行，`加盟店 → franchise` 映射分支未被真实数据覆盖；未单独重放 `up/down`。缺口由 #3311（受控隔离副本重放）承担。
- 不记录未观测的耗时 / 锁等待 / affected 数值；这些数值发布后由 #3311 与发布记录回填。

## 回滚

### 单步骤数据恢复

- `data_change_strategy`：`reverse_sql`
- 补偿脚本：`backend/database/migrations/20261209001_site_type_enum_3256.down.sql`
- 有损说明：up 之后 NULL 与空串都无法与 `direct` 区分，down 统一回写 `直营店`；`transit` 不变。补偿后需重跑两条 blocking 验证（未知类型 0、计数守恒）并人工确认归属。
- 补偿验证：在受控副本（#3311）或预生产快照副本执行 down → 重新执行 up → 校验计数守恒与未知类型归零。

### 应用回滚

- 回退到上一发布包（`VERSION` 上一次值）；路径 A 无长期双写窗口，回退后旧应用按旧枚举写入，需在下一次发布前重新归一并验证。
- 数据步骤不回滚时，旧应用仍能读到 `direct`/`franchise`（旧版本读路径未强校验枚举），但需要人工确认无未知值。

### 灾难恢复

- PITR / 快照：预生产与生产均依赖数据库 PITR（`method: pitr`）。
- RPO / RTO：`15m` / `1h` —— **目标值**（设计模板口径），由发布记录最终确认；演练属 Phase 2。
- 恢复后数据完整性检查：`schema_migrations` 版本与工件 sha256、两条 blocking 验证、`sites` 计数守恒。

## 验证

- 结构验证：本步骤无表/列/约束变更（仅等值 UPDATE），因此不登记 `defaultMigrationArtifacts`。
- 数据验证：
  - 未知类型 0（显式覆盖 NULL）：`SELECT COUNT(*) FROM sites WHERE type IS NULL OR btrim(type) = '' OR type NOT IN ('direct','franchise','transit');` → 0
  - 总量守恒（同一快照）：`SELECT (SELECT COUNT(*) FROM sites) - (SELECT COUNT(*) FROM sites WHERE type IN ('direct','franchise','transit'));` → 0
- 业务不变量：以上两条即合同 `verification` 的 blocking assertion。
- Applied Evidence：Required Set（`site_type_enum_3256`）⊆ `schema_migrations` 已应用版本 ∪ 工件身份（sha256）。
- 双状态分离：`status=applied` 且 `verification_status=failed` 时只重跑验证，不得重跑已成功 SQL。
- `data_version` 水位：step 1 → `data_version=1`（展示用，不作为唯一判定）。
- 监控：发布后观察窗口见 `docs/ops/release-checklist.md` §6（FATAL/panic/错误率/关键接口）。

## 启动校验

- 当前程序版本 Required Set 已 applied；不满足时 fail-closed（拒绝进入可服务状态）。
- 旧代码兼容窗口：无（路径 A 单次切换；`api` 旧版本不支持新枚举写入语义）。

## Provenance

- 变更清单来源：`git diff --name-only origin/main...HEAD -- 'backend/database/migrations/*.up.sql'`（4 个文件，其中 1 个 DML）。
- 工件 sha256：`sha256sum backend/database/migrations/20261209001_site_type_enum_3256.up.sql`。
- 合同校验：`bash scripts/release-data-migration-check.sh --base origin/main --head HEAD`。
