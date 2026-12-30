DROP INDEX IF EXISTS idx_notifications_user_audience_org_status;
ALTER TABLE notifications DROP COLUMN IF EXISTS audience;
