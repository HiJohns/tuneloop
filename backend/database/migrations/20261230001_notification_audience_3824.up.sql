-- #3824: notification audience context (customer vs staff org notice).
-- Existing rows stay NULL and are treated as legacy (visible only in scope=all).
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS audience VARCHAR(16);
CREATE INDEX IF NOT EXISTS idx_notifications_user_audience_org_status
    ON notifications(user_id, audience, org_id, status);
