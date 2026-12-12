-- #3308（Phase 1B）：Release Data Migration 账本三表 + 定义不可变触发器。
--
-- 权威口径：docs/ops/release-data-migration.md §2.2（列集合逐字一致，不增删列）、
-- §2.5（双状态模型）、§3（已执行定义不可静默修改；同名不同 checksum → 拒绝；
-- 历史执行记录永久保留）。
--
-- 幂等：表/索引一律 CREATE ... IF NOT EXISTS；触发器前 DROP TRIGGER IF EXISTS；
-- 函数 CREATE OR REPLACE（迁移链与 scratch schema 重放均可重复执行）。
-- 无 tenant_id / org_id：账本是平台级发布治理数据，不属于任何租户。

CREATE TABLE IF NOT EXISTS data_migration_definitions (
    name            VARCHAR(200) PRIMARY KEY,
    data_version    BIGINT NOT NULL,
    checksum        VARCHAR(128) NOT NULL,
    depends_on      JSONB NOT NULL DEFAULT '[]'::jsonb,
    artifact_path   TEXT,
    artifact_sha256 VARCHAR(128),
    registered_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- runs 是一次执行，不是定义；name 不是主键，保留每次失败/重试历史。
CREATE TABLE IF NOT EXISTS data_migration_runs (
    execution_id        UUID PRIMARY KEY,
    name                VARCHAR(200) NOT NULL REFERENCES data_migration_definitions(name),
    data_version        BIGINT NOT NULL,
    checksum            VARCHAR(128) NOT NULL,
    status              VARCHAR(20) NOT NULL,
    verification_status VARCHAR(20) NOT NULL DEFAULT 'pending',
    started_at          TIMESTAMPTZ NOT NULL,
    completed_at        TIMESTAMPTZ,
    rows_scanned        BIGINT,
    rows_affected       BIGINT,
    rows_skipped        BIGINT,
    error_message       TEXT,
    executor_version    VARCHAR(100),
    git_commit          VARCHAR(64),
    initiated_by        VARCHAR(200),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT data_migration_runs_status_chk
        CHECK (status IN ('pending','running','applied','failed')),
    CONSTRAINT data_migration_runs_verification_chk
        CHECK (verification_status IN ('pending','running','passed','failed'))
);

CREATE INDEX IF NOT EXISTS idx_data_migration_runs_name ON data_migration_runs(name);

-- Phase 2：大批量步骤断点；Phase 1 建表但不用（status 值域由 Phase 2 定义，本阶段不加 CHECK）。
CREATE TABLE IF NOT EXISTS data_migration_batches (
    execution_id       UUID NOT NULL REFERENCES data_migration_runs(execution_id),
    batch_no           INTEGER NOT NULL,
    last_processed_key TEXT,
    rows_scanned       BIGINT,
    rows_affected      BIGINT,
    status             VARCHAR(20) NOT NULL,
    started_at         TIMESTAMPTZ,
    completed_at       TIMESTAMPTZ,
    PRIMARY KEY (execution_id, batch_no)
);

-- 定义不可变（#3308，Decision Lock D3）：注册后修改 checksum / artifact_* / data_version
-- 一律拒绝，修正只能新增定义名。完全等值 UPDATE（NEW IS NOT DISTINCT FROM OLD）放行，
-- 以便幂等重放脚本；错误码用 Postgres 标准 check_violation = 23514，不引入自定义
-- SQLSTATE 类。应用层（#3309 Register）仍保留 ErrChecksumConflict 提供可读错误，
-- 触发器负责「不可绕过」。
CREATE OR REPLACE FUNCTION dm_definitions_immutable_3308() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW IS NOT DISTINCT FROM OLD THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION
        'data_migration_definitions is immutable: % cannot be updated (register a new definition instead)',
        OLD.name
        USING ERRCODE = '23514';
END;
$$;

DROP TRIGGER IF EXISTS trg_dm_definitions_immutable_3308 ON data_migration_definitions;
CREATE TRIGGER trg_dm_definitions_immutable_3308
    BEFORE UPDATE ON data_migration_definitions
    FOR EACH ROW EXECUTE FUNCTION dm_definitions_immutable_3308();
