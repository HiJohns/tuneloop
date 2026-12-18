-- #3622: 回滚维修服务加价类型与说明列。
ALTER TABLE repair_requests
    DROP COLUMN IF EXISTS adjust_note;
ALTER TABLE repair_requests
    DROP COLUMN IF EXISTS adjust_type;
