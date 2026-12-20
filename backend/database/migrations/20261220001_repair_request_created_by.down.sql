DROP INDEX IF EXISTS idx_repair_requests_created_by;
ALTER TABLE repair_requests DROP COLUMN IF EXISTS created_by;
