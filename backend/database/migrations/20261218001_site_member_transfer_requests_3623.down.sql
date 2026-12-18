-- #3623: 回滚网点成员转出申请表与通知类型宽度。
DROP TABLE IF EXISTS site_member_transfer_requests;
ALTER TABLE notifications ALTER COLUMN type TYPE VARCHAR(20) USING LEFT(type, 20);
