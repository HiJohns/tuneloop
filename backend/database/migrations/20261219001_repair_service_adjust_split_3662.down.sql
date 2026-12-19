-- #3662: 回滚维修服务加价拆分列。
ALTER TABLE repair_requests
    DROP COLUMN IF EXISTS adjust_material_cents;
ALTER TABLE repair_requests
    DROP COLUMN IF EXISTS adjust_labor_cents;
