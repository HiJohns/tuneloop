ALTER TABLE media_assets DROP COLUMN IF EXISTS content_sha256;
DROP INDEX IF EXISTS idx_identity_media_purge_status;
DROP INDEX IF EXISTS idx_identity_media_purge_user;
DROP INDEX IF EXISTS uq_identity_media_purge_idem;
DROP TABLE IF EXISTS identity_media_purge_tasks;
