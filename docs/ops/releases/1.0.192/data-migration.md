# 数据迁移清单 — 1.0.192

> 机器合同：`docs/ops/releases/1.0.192/data-migrations.yaml`（执行器/校验器读取）
> 本文档：人类评审与审计证据（为什么做、怎么做、预演/风险/回滚）。
> 规则：`docs/ops/release-data-migration.md`。

- 目标数据版本：3
- 当前数据版本：2（1.0.165 `instrument_org_backfill_3246`，`schema_embedded`；本仓库无独立 `data_migration_runs` 记录）
- Schema 目标版本：20270102001（本发布包内最新 migration）
- Required Set：`identity_review_merged_3876`
- inventory：schema_changes: 0（本次 `d3d99c189..HEAD` 增量无 schema-only migration；唯一新增迁移同时包含 DDL 与 DML，按 DML 登记）/ data_changes: 1 / recalc_changes: 0

## 变更清单

本表覆盖 `git diff --name-only d3d99c1892baa0cec5f592c0a529a49143652f84 HEAD -- 'backend/database/migrations/*.up.sql'` 的全部 1 个新增迁移（preprod 基线 1.0.190 `d3d99c189` → 目标版本 1.0.192）。成对 `.down.sql` 同时新增。

| migration / 脚本 | 类型（schema/data/recalc） | legacy_schema_dml | 说明 | 负责人 |
|---|---|---|---|---|
| `backend/database/migrations/20270102001_identity_review_merged_3876.up.sql` | data | **是** | #3876 合并身份审核：`face_capture_batches` 增加审核会话列；将历史 pending 会话按用户归一（每用户仅一个 pending，二次证件审核并入主审核）；修正 `users.id_photo_other_verified` 不变量；随 `m.Up()` 执行，幂等 | dev |

成对回滚脚本：`backend/database/migrations/20270102001_identity_review_merged_3876.down.sql`（恢复 per-kind pending 唯一索引并删除新增列，不反向回滚数据归一）。

说明：`backend/database/migrations/20270102001_order_payment_records_combine_out_trade_no.up.sql`（schema-only）已包含在 preprod 基线 1.0.190（`d3d99c189`）中，不在本次 `d3d99c189..HEAD` 增量，不重复登记。

规则：唯一变化的 migration 是 `20270102001_identity_review_merged_3876.up.sql`（含 `UPDATE`/`INSERT INTO` 数据归一，门禁判为 DML），因此登记为 `legacy_schema_dml: true` + `execution.mode: schema_embedded`，不得再作为独立 `migrate-data` 步骤执行。

## 数据版本与步进

| step | 数据版本（data_version） | name | depends_on | applied_evidence | consistency_strategy | verify | recovery | status |
|---|---|---|---|---|---|---|---|---|
| 1 | 3 | `identity_review_merged_3876` | — | `schema_embedded` | `maintenance_window` | `identity_pending_one_per_user` + `second_doc_verified_requires_primary` + `legacy_identity_pending_zero`（均 blocking） | `forward_fix`（`down.sql` 仅恢复索引并删除新增列，不反向回滚已归一数据） | pending |

- 步进：上一个已登记数据步骤为 1.0.165 的 `instrument_org_backfill_3246`（`data_version=2`）；本发布推进到 `data_version=3`。
- 无 recalc、无独立 `single` 步骤，因此不适用 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds` 四项限制。
- `legacy_schema_dml: true` 表示唯一执行者是启动链 `m.Up()`；不产生独立 `data_migration_runs.execution_id`。

## 数据迁移

| migration / 脚本 | data_version | 影响行数（scanned/affected/skipped） | 幂等 | checksum | 锁/耗时/超时 | 回滚/补偿 | 验证 | status / verification |
|---|---|---|---|---|---|---|---|---|
| `backend/database/migrations/20270102001_identity_review_merged_3876.up.sql` | 3 | 以启动迁移执行结果为准（不记录未观测值；归一只处理 `face_capture_batches.status='pending'` 与违规 `users.id_photo_other_verified=TRUE` 行） | 是（DDL 使用 `ADD COLUMN IF NOT EXISTS` / `DROP INDEX IF EXISTS`；DML 条件 `UPDATE` 等值归一，重复 `m.Up()` 不产生额外变更） | `sha256:b30ce6029fdcc6b1630242f22efd54cc44bddcd5feeec7a0db0b703b7ea02a5a` | 随 `schema_embedded` 启动迁移窗口在事务内执行；不适用 `single` 的锁/语句超时四项限制 | `down.sql` 仅恢复 per-kind pending 唯一索引并删除新增列，不回滚已归一的 pending 会话/审核数据；异常修正采用新前向迁移补偿 | `identity_pending_one_per_user` / `second_doc_verified_requires_primary` / `legacy_identity_pending_zero` | pending / pending |

**执行边界**：

- 本迁移位于自动迁移链 `backend/database/migrations/`，`legacy_schema_dml: true` 且 `execution.mode: schema_embedded`；登记后不得再以独立 `migrate-data` 执行。
- 不要求 `data_migration_runs.execution_id`（`schema_embedded` 路径不落独立执行记录）；完成证据 = `schema_migrations` 版本 `20270102001` 及其后版本成功 + 包内 migration 文件 sha256 身份匹配。

**Applied Evidence**：

- `schema_migrations` 版本 `>= 20270102001` 且 `dirty=false`；
- 工件身份：`backend/database/migrations/20270102001_identity_review_merged_3876.up.sql` 的 sha256 为 `1b8331c9b2a625ca5675c7f1812fbc03574f828a7e0bbc92577783c253afe7db`，与合同 `artifact.sha256` 一致；
- 版本号本身不能证明执行内容，须同时核对不可变文件身份。

**发布顺序**（路径 A）：

1. 旧应用（预生产 1.0.190 / 生产当前版本）继续运行；
2. 部署 1.0.192 → 启动时 `m.Up()` 执行 `20270102001_identity_review_merged_3876.up.sql`（DDL + 数据归一）；
3. 执行三条 blocking 业务验证（每用户一个 pending、二次证件已验证需主验证、legacy identity pending 为 0）；
4. 新应用进入可服务状态。

fail-closed：Required Set 未 applied 或业务验证不通过时，应用不得进入可服务状态。

## 重算

- 本版本无 `type=recalc` 步骤。
- `algorithm_version` / `policy_version` / `input_revision` / `calculation_run_id`：不适用。
- 策略：不重算任何历史业务数值；仅做 pending 会话归一与不变量修正。

## 兼容矩阵

| 组件 | 最低版本 | 旧版本可用 | Schema 20270102001 | Data Step |
|---|---|---|---|---|
| api | 1.0.192 | 否（旧版本缺少合并审核会话字段与每用户单 pending 不变量） | 支持 | `identity_review_merged_3876` |
| worker | — | 不适用（本仓库无独立 worker 进程） | — | — |

## 预演

- 只读验证计划（预生产快照 `tuneloop_pre_snapshot`）：
  - 部署前执行三条 blocking SQL 基线核对（`identity_pending_one_per_user`、`second_doc_verified_requires_primary`、`legacy_identity_pending_zero`）；记录是否仍有 legacy pending/重复 pending/违规 verified 待归一；
  - 部署后在启动迁移窗口执行 `m.Up()` 并复跑三条 blocking SQL，期望均为 0；
  - 不记录未观测的生产数值；实际 `affected` 以启动迁移执行结果与 `schema_migrations` 为准。
- 复现命令（只读，占位符 `<postgres-container>`）：

  ```bash
  ssh cadenza "docker exec <postgres-container> psql -U tuneloop_user -d tuneloop_pre_snapshot -At -F '|' -c \"
    SELECT (SELECT version FROM schema_migrations ORDER BY version DESC LIMIT 1),
           (SELECT COUNT(*) FROM (SELECT user_id FROM face_capture_batches WHERE status='pending' GROUP BY user_id HAVING COUNT(*) > 1) t),
           (SELECT COUNT(*) FROM users WHERE id_photo_other_verified = TRUE AND COALESCE(face_verified, FALSE) = FALSE),
           (SELECT COUNT(*) FROM face_capture_batches WHERE status='pending' AND kind='identity');
  \""
  ```

- 预演结论：迁移在预生产快照副本上以同一 migration 文件执行；三条 blocking 断言在迁移后必须全为 0；未观测到的生产行数不在本文档填写。

## 回滚

### 单步骤数据恢复

- `data_change_strategy`：`forward_fix`
- `compensation_required`：`false`
- 补偿 SQL/步骤：`20270102001_identity_review_merged_3876.down.sql` 恢复 per-kind pending 唯一索引并删除全部新增审核会话列；**不反向回滚**已归一的 pending 会话/审核数据（保留历史 audit 记录）。如发现归一异常，使用新前向迁移修正并重跑三条 blocking 断言。

### 应用回滚

- 旧版本兼容性：本发布走路径 A 单次切换；旧版本缺少新增列与合并审核逻辑，回退需使用上一版本包。
- 回退版本/包：上一生产/预生产快照包（部署侧按发布记录选择）。

### 灾难恢复

- PITR / 快照：依赖数据库 PITR（`method: pitr`）。
- 恢复点 / RPO / RTO：目标 `15m` / `1h`。
- 恢复演练记录：本单只读静态证据，不执行数据库操作；演练由部署侧按发布流程执行。
- 恢复后数据完整性检查：`schema_migrations` 版本与 migration 文件 sha256、三条 blocking 验证、`face_capture_batches` 每用户 pending 唯一性。

## 验证

- 结构验证：新增审核会话列（`includes_second_doc` / `review_session_token_hash` / `review_session_expires_at` / `reviewer_id` / `review_opened_at` / decisions / reject code+reason）与新的 `uq_face_capture_batches_user_pending` 唯一索引；启动时 `validateModelColumns` 与 `defaultMigrationArtifacts` 校验工件存在，缺失即 FATAL。
- 数据验证：pending 会话按用户归一（仅保留 1 条 registration 优先）；legacy `kind=identity` pending 全部取消；二次证件审核需主验证前提；`id_photo_other_verified=TRUE` 且无主验证的违规行被修正为 FALSE。
- 业务不变量（结构化 assertion）：合同 `verification` 三条 blocking SQL：
  - `identity_pending_one_per_user`（每用户 pending 会话数 >1 的计数 = 0）
  - `second_doc_verified_requires_primary`（`id_photo_other_verified=TRUE` 且 `face_verified=FALSE` 计数 = 0）
  - `legacy_identity_pending_zero`（`status='pending' AND kind='identity'` 计数 = 0）
- Applied Evidence：Required Set `identity_review_merged_3876` ⊆ `schema_migrations` 已应用版本（`20270102001`）∪ 工件身份（sha256 匹配合同 `artifact.sha256`）。
- `data_version` 水位：step 1 → `data_version=3`（展示用，不作为唯一判定）。
- 监控：发布后按 `docs/release-checklist.md` / 发布流程观察窗口确认 FATAL/panic 为空、`/api/config` 版本正确、关键 API 可用；小程序/前端行为不在本单验证范围。

## 启动校验

- 当前程序版本 Required Set 已 applied；不满足时 fail-closed 拒绝进入可服务状态。
- 旧代码兼容窗口：无（路径 A 单次切换；旧版本缺少合并审核会话字段与不变量）。
