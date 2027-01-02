-- #3880: 回滚合单支付总单号列与索引。
DROP INDEX IF EXISTS idx_payment_combine;
ALTER TABLE order_payment_records
    DROP COLUMN IF EXISTS combine_out_trade_no;
