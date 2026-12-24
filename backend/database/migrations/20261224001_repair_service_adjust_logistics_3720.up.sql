-- #3720: 维修服务加价后新物流费（全量绝对值，分；未传该字段的历史/旧 payload 为 NULL，旧 payload 显式传入时落库）。
ALTER TABLE repair_requests
    ADD COLUMN IF NOT EXISTS adjust_logistics_cents bigint;
COMMENT ON COLUMN repair_requests.adjust_logistics_cents IS '维修服务加价后新物流费（全量绝对值，分；#3720；未传该字段的历史/旧 payload 为 NULL，旧 payload 显式传入时落库）';
