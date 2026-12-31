-- #3827: durable post-review identity media deletion tasks + media content hash.
-- Review approve/reject clears identity media columns and registers a purge task
-- in the same transaction; physical deletion is retried by the scheduler.
CREATE TABLE IF NOT EXISTS identity_media_purge_tasks (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    idempotency_key VARCHAR(120) NOT NULL,
    user_id         UUID NOT NULL,
    batch_id        UUID,
    kind            VARCHAR(20),
    payload         JSONB NOT NULL DEFAULT '[]'::jsonb,
    status          VARCHAR(20) NOT NULL DEFAULT 'pending',
    attempts        INTEGER NOT NULL DEFAULT 0,
    last_error      TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at    TIMESTAMPTZ
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_identity_media_purge_idem
    ON identity_media_purge_tasks (idempotency_key);

CREATE INDEX IF NOT EXISTS idx_identity_media_purge_user
    ON identity_media_purge_tasks (user_id);

CREATE INDEX IF NOT EXISTS idx_identity_media_purge_status
    ON identity_media_purge_tasks (status);

ALTER TABLE media_assets ADD COLUMN IF NOT EXISTS content_sha256 VARCHAR(64);

COMMENT ON TABLE identity_media_purge_tasks IS
    '#3827 审核完成后身份媒体清理任务（唯一幂等键 + 失败重试 + 耗尽审计）';
COMMENT ON COLUMN media_assets.content_sha256 IS
    '#3827 媒体内容 SHA-256（可空；历史数据为 NULL）';
