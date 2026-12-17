-- #3516: 回滚订单日志结构化明细列。
ALTER TABLE order_logs
    DROP COLUMN IF EXISTS detail;
