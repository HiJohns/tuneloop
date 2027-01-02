ALTER TABLE identity_media_purge_tasks DROP COLUMN IF EXISTS purge_prefix;
DROP INDEX IF EXISTS idx_identity_media_archive_storage_key;
DROP INDEX IF EXISTS idx_identity_media_archive_user;
DROP INDEX IF EXISTS idx_identity_media_archive_status_expires;
DROP INDEX IF EXISTS uq_identity_media_archive_idem;
DROP TABLE IF EXISTS identity_media_archives;
