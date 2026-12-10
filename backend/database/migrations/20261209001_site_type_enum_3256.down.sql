-- #3260（父单 #3256）：sites.type 枚举归一的回滚。
--
--   1. 'direct'    → '直营店'
--   2. 'franchise' → '加盟店'
--   3. 'transit'   不变
--
-- ⚠️ down 有损：原始 '' 与 NULL 的差异在 up 后都变成 'direct'，无法区分，
-- 回滚统一恢复为 '直营店'；'partner' / '合作店' 等非法值已在上线前清理，不会出现在 down。
UPDATE sites SET type = '直营店' WHERE type = 'direct';
UPDATE sites SET type = '加盟店' WHERE type = 'franchise';
