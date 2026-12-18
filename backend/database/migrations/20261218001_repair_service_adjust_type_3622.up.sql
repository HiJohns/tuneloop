-- #3622: 维修服务加价类型（必选加价/可选增项）与说明列。
ALTER TABLE repair_requests
    ADD COLUMN IF NOT EXISTS adjust_type varchar(20);
ALTER TABLE repair_requests
    ADD COLUMN IF NOT EXISTS adjust_note text;

COMMENT ON COLUMN repair_requests.adjust_type IS '维修服务加价类型：mandatory 必选加价 / optional 可选增项（历史为空，#3622）';
COMMENT ON COLUMN repair_requests.adjust_note IS '维修服务加价说明/费用依据（#3622）';
