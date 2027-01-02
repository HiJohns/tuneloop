-- #3880: 合单支付总单号列 + 索引（同组合单子单共享 combine_out_trade_no；单笔支付为 NULL）。
ALTER TABLE order_payment_records
    ADD COLUMN IF NOT EXISTS combine_out_trade_no VARCHAR(32);

CREATE INDEX IF NOT EXISTS idx_payment_combine
    ON order_payment_records (combine_out_trade_no);

COMMENT ON COLUMN order_payment_records.combine_out_trade_no IS '合单支付商户订单号列（#3880）';
