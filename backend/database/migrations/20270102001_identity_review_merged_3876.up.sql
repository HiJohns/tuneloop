-- #3876: merged identity review session (2027-01-01 target semantics)
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS includes_second_doc BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS review_session_token_hash VARCHAR(64);
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS review_session_expires_at TIMESTAMPTZ;
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS reviewer_id VARCHAR(255);
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS review_opened_at TIMESTAMPTZ;
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS primary_decision VARCHAR(16);
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS second_doc_decision VARCHAR(16);
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS primary_reject_code VARCHAR(40);
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS primary_reject_reason TEXT;
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS second_doc_reject_code VARCHAR(40);
ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS second_doc_reject_reason TEXT;

-- Normalize legacy pending sessions into one pending per user (the new invariant).
-- 1) legacy kind=identity pending batches are always cancelled (never produced since #3836).
WITH cancelled AS (
    UPDATE face_capture_batches b
       SET status='rejected',
           reject_reason='identity_review_legacy_cancelled',
           review_session_token_hash=NULL,
           review_session_expires_at=NULL
     WHERE b.status='pending' AND b.kind='identity'
     RETURNING b.id, b.user_id
)
INSERT INTO audit_logs (id, tenant_id, user_id, action, resource_type, resource_id, details, created_at)
SELECT gen_random_uuid(),
       COALESCE((SELECT u.tenant_id FROM users u WHERE u.id = c.user_id), '00000000-0000-0000-0000-000000000000'::uuid),
       c.user_id,
       'identity_review_migration',
       'user',
       c.user_id::text,
       jsonb_build_object('batch_id', c.id, 'user_id', c.user_id, 'from_status', 'pending', 'to_status', 'rejected', 'reason', 'identity_review_legacy_cancelled'),
       NOW()
  FROM cancelled c;

-- 2) empty-material pending batches cancelled.
WITH empty_material AS (
    UPDATE face_capture_batches b
       SET status='rejected',
           reject_reason='证件照缺失，审核申请已自动撤回',
           review_session_token_hash=NULL,
           review_session_expires_at=NULL
      FROM users u
     WHERE b.user_id = u.id
       AND b.status='pending'
       AND (
           (b.kind = 'second_doc' AND BTRIM(COALESCE(u.id_photo_other,''), E' \t\n\r\f\v') = '')
           OR (b.kind IS DISTINCT FROM 'second_doc' AND BTRIM(COALESCE(u.id_photo_front,''), E' \t\n\r\f\v') = '' AND BTRIM(COALESCE(u.id_photo_back,''), E' \t\n\r\f\v') = '')
       )
     RETURNING b.id, b.user_id, b.kind
)
INSERT INTO audit_logs (id, tenant_id, user_id, action, resource_type, resource_id, details, created_at)
SELECT gen_random_uuid(),
       COALESCE((SELECT u.tenant_id FROM users u WHERE u.id = e.user_id), '00000000-0000-0000-0000-000000000000'::uuid),
       e.user_id,
       'identity_review_migration',
       'user',
       e.user_id::text,
       jsonb_build_object('batch_id', e.id, 'user_id', e.user_id, 'from_status', 'pending', 'to_status', 'rejected', 'reason', '证件照缺失，审核申请已自动撤回'),
       NOW()
  FROM empty_material e;

-- 3) second_doc pending without a verified primary identity is cancelled (second doc requires primary).
WITH invalid_second AS (
    UPDATE face_capture_batches b
       SET status='rejected',
           reject_reason='second_doc_requires_primary',
           review_session_token_hash=NULL,
           review_session_expires_at=NULL
      FROM users u
     WHERE b.user_id = u.id
       AND b.status='pending'
       AND b.kind='second_doc'
       AND COALESCE(u.face_verified, FALSE) = FALSE
       AND NOT EXISTS (
           SELECT 1 FROM face_capture_batches r
            WHERE r.user_id=b.user_id AND r.status='pending' AND r.kind='registration'
       )
     RETURNING b.id, b.user_id
)
INSERT INTO audit_logs (id, tenant_id, user_id, action, resource_type, resource_id, details, created_at)
SELECT gen_random_uuid(),
       COALESCE((SELECT u.tenant_id FROM users u WHERE u.id = i.user_id), '00000000-0000-0000-0000-000000000000'::uuid),
       i.user_id,
       'identity_review_migration',
       'user',
       i.user_id::text,
       jsonb_build_object('batch_id', i.id, 'user_id', i.user_id, 'from_status', 'pending', 'to_status', 'rejected', 'reason', 'second_doc_requires_primary'),
       NOW()
  FROM invalid_second i;

-- 4) second_doc pending with verified primary: mark as includes_second_doc.
UPDATE face_capture_batches b
   SET includes_second_doc = TRUE
  FROM users u
 WHERE b.user_id = u.id
   AND b.status='pending'
   AND b.kind='second_doc'
   AND COALESCE(u.face_verified, FALSE) = TRUE;

-- 5) multiple pending sessions for same user: keep one registration as merged session,
--    cancel remaining second_doc with merged_into_primary_review; if only second_doc remains keep it.
WITH ranked AS (
    SELECT id, user_id, kind,
           ROW_NUMBER() OVER (
               PARTITION BY user_id
               ORDER BY CASE WHEN kind='registration' THEN 0 WHEN kind='second_doc' THEN 1 ELSE 2 END,
                        submitted_at DESC, id
           ) AS rn
      FROM face_capture_batches
     WHERE status='pending'
),
to_cancel AS (
    UPDATE face_capture_batches b
       SET status='rejected',
           reject_reason=CASE WHEN b.kind='second_doc' THEN 'merged_into_primary_review' ELSE '已重新提交' END,
           review_session_token_hash=NULL,
           review_session_expires_at=NULL
      FROM ranked r
     WHERE b.id = r.id AND r.rn > 1
     RETURNING b.id, b.user_id, b.kind, b.reject_reason
)
INSERT INTO audit_logs (id, tenant_id, user_id, action, resource_type, resource_id, details, created_at)
SELECT gen_random_uuid(),
       COALESCE((SELECT u.tenant_id FROM users u WHERE u.id = c.user_id), '00000000-0000-0000-0000-000000000000'::uuid),
       c.user_id,
       'identity_review_migration',
       'user',
       c.user_id::text,
       jsonb_build_object('batch_id', c.id, 'user_id', c.user_id, 'from_status', 'pending', 'to_status', 'rejected', 'reason', c.reject_reason),
       NOW()
  FROM to_cancel c;

-- Mark surviving registration pending as merged if user has an unverified second document photo.
WITH kept AS (
    SELECT DISTINCT ON (b.user_id) b.id, b.user_id
      FROM face_capture_batches b
     WHERE b.status='pending' AND b.kind='registration'
     ORDER BY b.user_id, b.submitted_at DESC, b.id
)
UPDATE face_capture_batches b
   SET includes_second_doc = TRUE
  FROM kept k, users u
 WHERE b.id = k.id AND u.id = k.user_id
   AND BTRIM(COALESCE(u.id_photo_other,''), E' \t\n\r\f\v') <> ''
   AND COALESCE(u.id_photo_other_verified, FALSE) = FALSE;

-- 6) Repair invariant violations: id_photo_other_verified=true without face_verified or valid approved snapshot/photo.
WITH repaired AS (
    UPDATE users u
       SET id_photo_other_verified = FALSE
     WHERE u.id_photo_other_verified = TRUE
       AND (
           COALESCE(u.face_verified, FALSE) = FALSE
           OR (
               BTRIM(COALESCE(u.id_photo_other,''), E' \t\n\r\f\v') = ''
               AND NOT EXISTS (
                   SELECT 1 FROM face_capture_batches b
                    WHERE b.user_id = u.id AND b.status='approved'
                      AND (b.kind='second_doc' OR b.second_doc_decision='accepted')
               )
           )
       )
     RETURNING u.id, u.tenant_id
)
INSERT INTO audit_logs (id, tenant_id, user_id, action, resource_type, resource_id, details, created_at)
SELECT gen_random_uuid(),
       COALESCE(r.tenant_id, '00000000-0000-0000-0000-000000000000'::uuid),
       r.id,
       'identity_other_invariant_repaired',
       'user',
       r.id::text,
       jsonb_build_object('user_id', r.id, 'reason', 'id_photo_other_verified_invariant'),
       NOW()
  FROM repaired r;

-- 6b) Re-mark merged pending sessions after invariant repair.
UPDATE face_capture_batches b
   SET includes_second_doc = TRUE
  FROM users u
 WHERE b.user_id = u.id AND b.status='pending' AND b.kind='registration'
   AND BTRIM(COALESCE(u.id_photo_other,''), E' \t\n\r\f\v') <> ''
   AND COALESCE(u.id_photo_other_verified,FALSE) = FALSE;

-- 7) Swap pending uniqueness index: per (user_id, kind) -> per user_id.
DROP INDEX IF EXISTS uq_face_capture_batches_user_kind_pending;
DROP INDEX IF EXISTS uq_face_capture_batches_user_pending;
CREATE UNIQUE INDEX uq_face_capture_batches_user_pending
    ON face_capture_batches (user_id) WHERE status = 'pending';
