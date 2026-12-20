ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS created_by VARCHAR(255);
CREATE INDEX IF NOT EXISTS idx_repair_requests_created_by ON repair_requests(created_by);
