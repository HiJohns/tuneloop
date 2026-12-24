-- #3720: 回滚维修服务加价后新物流费列。
ALTER TABLE repair_requests
    DROP COLUMN IF EXISTS adjust_logistics_cents;
