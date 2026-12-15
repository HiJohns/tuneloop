-- #3521: 回滚支付记录乐币抵扣列。
ALTER TABLE order_payment_records
    DROP COLUMN IF EXISTS gift_points_used;
