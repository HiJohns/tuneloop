-- #3521: 支付记录乐币抵扣列（分）。
-- 微信回调会覆盖 raw_response, 乐币抵扣额必须独立持久化供扣点使用。
ALTER TABLE order_payment_records
    ADD COLUMN IF NOT EXISTS gift_points_used BIGINT NOT NULL DEFAULT 0;

COMMENT ON COLUMN order_payment_records.gift_points_used IS '本笔支付乐币抵扣金额（分，#3521）';
