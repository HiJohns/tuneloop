-- #3260（父单 #3256）：sites.type 枚举归一。
--
-- 目标枚举 = {direct, franchise, transit}（docs/spec/database/database.md）。
--   1. NULL / 空串 / '直营店' → 'direct'
--   2. '加盟店'               → 'franchise'
--   3. 'direct' / 'franchise' / 'transit' 保持不变
--   4. 其余值（'合作店' / 'partner' / 'merchant' / 'normal' / 未知）→ fail-fast，
--      把所有违规行聚合进一条 RAISE EXCEPTION（含 id/tenant_id/name/type）。
--      禁止用 CASE ... ELSE 'direct' 静默归类：上线前先用只读清单
--      `bash scripts/site-type-inventory.sh --report` 核对存量。
--
-- 幂等：只做等值 UPDATE + 只读校验，重复执行无副作用。
-- 不加 CHECK 约束（Decision Lock D-6）：测试夹具与历史写入路径仍存在非枚举值，
-- DB 强约束会连带打破既有用例；枚举由应用层白名单（services.NormalizeSiteType*）守住。
--
-- 数据迁移无表/列变更 → 不登记 backend/database/db.go 的 defaultMigrationArtifacts（D-7）。
DO $$
DECLARE
    bad_count integer;
    bad_detail text;
BEGIN
    UPDATE sites SET type = 'direct'
     WHERE type IS NULL
        OR btrim(type) = ''
        OR type = '直营店';

    UPDATE sites SET type = 'franchise'
     WHERE type = '加盟店';

    SELECT count(*),
           string_agg(
               format('id=%s tenant_id=%s name=%s type=%s', id, tenant_id, name, coalesce(type, '<null>')),
               '; ' ORDER BY id
           )
      INTO bad_count, bad_detail
      FROM sites
     WHERE type IS NULL
        OR type NOT IN ('direct', 'franchise', 'transit');

    IF bad_count > 0 THEN
        RAISE EXCEPTION
            'sites.type normalization failed: n=% unknown types, rows: %',
            bad_count, bad_detail
            USING HINT = 'Run `bash scripts/site-type-inventory.sh --report` and decide each row before rerunning this migration (#3260).';
    END IF;
END $$;
