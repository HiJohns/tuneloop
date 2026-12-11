-- #3328：人脸重新提交只作废人脸批次，第二证件复审批次独立存续。
-- 旧索引 (user_id) 让两类批次互斥，导致 SubmitFaceCapture 必须连带驳回
-- second_doc pending（reason 误写成「已重新提交」）。改为 (user_id, kind)：
-- 仍保证「每类至多一个 pending」（并发幂等不减弱），但两类可共存。
DROP INDEX IF EXISTS uq_face_capture_batches_user_pending;
CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_kind_pending
    ON face_capture_batches (user_id, kind) WHERE status = 'pending';
