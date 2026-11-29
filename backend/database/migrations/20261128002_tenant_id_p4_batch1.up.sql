-- #2643（P4-S2 批 1）：12 张零引用表的 tenant_id 列改名 → tenant_id_deprecated
--
-- 表清单逐表抄录 docs/ops/tenant-id-p4-inventory.md §4（#2642 / S1 Rev.5），
-- 规则 class ∈ {backup, redundant, metadata} ∧ gate_refs == 0：
--   3 张 backup（bak_2211_*，仅预生产存在）+ 4 张 metadata + 5 张 redundant = 12。
--
-- 本迁移只做 rename（D1）：不删列、不删模型字段、不删表；bak_2211_* 的表 DROP
-- 移至父任务 #2256 终批（D2，避免把含 PII 的行写入仓库或造成不可逆丢失）。
--
-- RENAME COLUMN 保留 DEFAULT / NOT NULL / 索引 / FK；索引名不改（D5）。
--
-- 三态判定（幂等 + 环境容错 + 漂移 fail-fast）：
--   表不存在                    → NOTICE SKIPPED_TABLE_MISSING（dev/prod 无 bak_2211_*）
--   有 tenant_id、无 deprecated → RENAME
--   两列并存                    → EXCEPTION SCHEMA_DRIFT（不猜哪一列是权威）
--   两列都无                    → NOTICE SKIPPED_COLUMN_ABSENT（已改名或历史形态）
--
-- information_schema 是跨 schema 的全局视图，必须带 table_schema = current_schema()，
-- 否则同库其它 schema 的同名表会污染判定（#2360 实测教训）。

DO $$
DECLARE
    t text;
    has_old boolean;
    has_new boolean;
    -- 权威清单副本：与 docs/ops/tenant-id-p4-inventory.md §4 逐表一致（12 行）。
    batch1 text[] := ARRAY[
        'bak_2211_order_payment_records',
        'bak_2211_points_transactions',
        'bak_2211_users',
        'brand_configs',
        'instrument_photo_specs',
        'inventory_transfers',
        'maintenance_session_records',
        'maintenance_sessions',
        'maintenance_tickets',
        'maintenance_workers',
        'ownership_certificates',
        'site_images'
    ];
BEGIN
    FOREACH t IN ARRAY batch1 LOOP
        IF NOT EXISTS (
            SELECT 1 FROM information_schema.tables
            WHERE table_schema = current_schema() AND table_name = t
        ) THEN
            RAISE NOTICE 'SKIPPED_TABLE_MISSING: %', t;
            CONTINUE;
        END IF;

        SELECT
            EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = current_schema() AND table_name = t
                  AND column_name = 'tenant_id'
            ),
            EXISTS (
                SELECT 1 FROM information_schema.columns
                WHERE table_schema = current_schema() AND table_name = t
                  AND column_name = 'tenant_id_deprecated'
            )
        INTO has_old, has_new;

        IF has_old AND has_new THEN
            RAISE EXCEPTION 'SCHEMA_DRIFT: % has both tenant_id and tenant_id_deprecated', t;
        ELSIF has_old THEN
            EXECUTE format('ALTER TABLE %I RENAME COLUMN tenant_id TO tenant_id_deprecated', t);
            RAISE NOTICE 'RENAMED: %', t;
        ELSE
            RAISE NOTICE 'SKIPPED_COLUMN_ABSENT: %', t;
        END IF;
    END LOOP;
END $$;
