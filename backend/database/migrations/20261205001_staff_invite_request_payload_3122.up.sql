-- #3122: 网点管理员「添加成员」申请的结构化字段 + 审批建号结果用户。
--
-- 申请（POST /api/sites/:id/members/apply）由 {identifier, role, note} 升级为
-- 完整员工信息 {name, username, email, phone, position, bio, role, note}，
-- 落 request_payload（jsonb）；审批（POST /api/admin/invites/:id/approve）据此
-- 直接建号并把新建用户写回 result_user_id。
--
-- 存量行（request_payload IS NULL / ''）保持旧语义：审批 → 发邀请。
ALTER TABLE staff_invites ADD COLUMN IF NOT EXISTS request_payload jsonb;

ALTER TABLE staff_invites ADD COLUMN IF NOT EXISTS result_user_id uuid;

COMMENT ON COLUMN staff_invites.request_payload IS
    '#3122 成员申请结构化字段快照（不含密码）；NULL = #3122 之前的存量申请';

COMMENT ON COLUMN staff_invites.result_user_id IS
    '#3122 审批即建号成功后的本地 users.id';
