-- #3308（Phase 1B）down：只回滚本单工件（三表 + 不可变触发器函数）。
--
-- ⚠️ down 有损：删除三表即丢弃全部定义与执行历史。它只用于迁移回滚/重建，
-- 生产不单跑（设计 §3「历史执行记录永久保留」在常规路径下成立：正常发布只走 up）。
-- 先删表 → 触发器随表自动删除（`DROP TRIGGER ... ON <table>` 在表缺失时会报错，
-- 会破坏 down 的幂等性）。

DROP TABLE IF EXISTS data_migration_batches;
DROP TABLE IF EXISTS data_migration_runs;
DROP TABLE IF EXISTS data_migration_definitions;
DROP FUNCTION IF EXISTS dm_definitions_immutable_3308();
