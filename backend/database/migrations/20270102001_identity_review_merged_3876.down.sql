-- #3876 down migration: restore per-kind pending uniqueness and remove new columns.
-- Data normalization is intentionally not reversed; audit records are preserved.
DROP INDEX IF EXISTS uq_face_capture_batches_user_pending;
CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_kind_pending
    ON face_capture_batches (user_id, kind) WHERE status = 'pending';
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS second_doc_reject_reason;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS second_doc_reject_code;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS primary_reject_reason;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS primary_reject_code;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS second_doc_decision;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS primary_decision;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS review_opened_at;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS reviewer_id;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS review_session_expires_at;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS review_session_token_hash;
ALTER TABLE face_capture_batches DROP COLUMN IF EXISTS includes_second_doc;
