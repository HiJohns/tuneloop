-- #3827 (2027-01-03 Owner retention policy): identity photograph archive ledger.
-- ID photos (front/back/other) are retained on review approval; on invalidation or
-- account cancellation they enter this 3-year restricted archive and are deleted /
-- anonymised after expiry. Face captures are still purged immediately after review.
CREATE TABLE IF NOT EXISTS identity_media_archives (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL,
    storage_key     VARCHAR(500) NOT NULL,
    source_type     VARCHAR(30) NOT NULL DEFAULT 'id_photo',
    side            VARCHAR(10),
    source_id       VARCHAR(100),
    file_type       VARCHAR(10),
    size_bytes      BIGINT NOT NULL DEFAULT 0,
    sha256          VARCHAR(64) NOT NULL DEFAULT 'unavailable',
    key_ref         VARCHAR(32) NOT NULL,
    reason          VARCHAR(64) NOT NULL,
    idempotency_key VARCHAR(160) NOT NULL,
    archived_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at      TIMESTAMPTZ NOT NULL,
    status          VARCHAR(20) NOT NULL DEFAULT 'archived',
    attempts        INTEGER NOT NULL DEFAULT 0,
    last_error      TEXT,
    purged_at       TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_identity_media_archive_idem
    ON identity_media_archives (idempotency_key);

CREATE INDEX IF NOT EXISTS idx_identity_media_archive_status_expires
    ON identity_media_archives (status, expires_at);

CREATE INDEX IF NOT EXISTS idx_identity_media_archive_user
    ON identity_media_archives (user_id);

CREATE INDEX IF NOT EXISTS idx_identity_media_archive_storage_key
    ON identity_media_archives (storage_key);

ALTER TABLE identity_media_purge_tasks ADD COLUMN IF NOT EXISTS purge_prefix VARCHAR(300);

COMMENT ON TABLE identity_media_archives IS
    '#3827 实名证件照受限归档台账（2027-01-03 口径：失效/注销后保留 3 年，期满删除或匿名化）';
COMMENT ON COLUMN identity_media_purge_tasks.purge_prefix IS
    '#3827 自拍素材清理前缀列（仅 face_captures/{userID}/，不删除 id_photo）';
