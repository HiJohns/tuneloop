-- #3516: 订单日志结构化明细列（金额修改逐项 before/after 等）。
ALTER TABLE order_logs
    ADD COLUMN IF NOT EXISTS detail JSONB;

COMMENT ON COLUMN order_logs.detail IS '订单日志结构化明细（JSON 对象，#3516）';
