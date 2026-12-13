-- 回滚到「每用户仅一个 pending」：每用户保留 submitted_at 最新的一条，其余置 rejected
-- （不静默删行；reason 可审计）。之后重建旧索引。
UPDATE face_capture_batches AS b
   SET status = 'rejected',
       reject_reason = '回滚到单 pending 不变式（#3328 down migration）'
 WHERE b.status = 'pending'
   AND b.id NOT IN (
       SELECT DISTINCT ON (user_id) id
         FROM face_capture_batches
        WHERE status = 'pending'
        ORDER BY user_id, submitted_at DESC, id
   );
DROP INDEX IF EXISTS uq_face_capture_batches_user_kind_pending;
CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_pending
    ON face_capture_batches (user_id) WHERE status = 'pending';
