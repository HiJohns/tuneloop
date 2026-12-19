-- #3662: 维修服务加价拆分（加价后新工时费 / 新物料费，绝对值，分）。
ALTER TABLE repair_requests
    ADD COLUMN IF NOT EXISTS adjust_labor_cents bigint;
ALTER TABLE repair_requests
    ADD COLUMN IF NOT EXISTS adjust_material_cents bigint;

COMMENT ON COLUMN repair_requests.adjust_labor_cents IS '维修服务加价后新工时费（绝对值，分；拆分加价记录，#3662）';
COMMENT ON COLUMN repair_requests.adjust_material_cents IS '维修服务加价后新物料费（绝对值，分；拆分加价记录，#3662）';
