-- #3122 回退：移除成员申请结构化字段与审批建号结果用户列（幂等）。
ALTER TABLE staff_invites DROP COLUMN IF EXISTS request_payload;

ALTER TABLE staff_invites DROP COLUMN IF EXISTS result_user_id;
