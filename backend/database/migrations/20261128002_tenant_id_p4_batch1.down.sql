-- #2643（P4-S2 批 1）回滚：tenant_id_deprecated → tenant_id
--
-- 与 up 对称：同一 12 表清单、同一三态语义 + 漂移 fail-fast。
-- 回滚载体：发布包内含 up/down；回退旧包（旧 binary 期望 tenant_id 列）前先对本包执行
-- 本 down 迁移（见 Accepted Plan Decision Lock D1/D2）。
--
-- 三态判定：
--   表不存在                      → NOTICE SKIPPED_TABLE_MISSING
--   有 deprecated、无 tenant_id   → RENAME 回来
--   两列并存                      → EXCEPTION SCHEMA_DRIFT
--   两列都无                      → NOTICE SKIPPED_COLUMN_ABSENT

DO $$
DECLARE
    t text;
    has_old boolean;
    has_new boolean;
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
        ELSIF has_new THEN
            EXECUTE format('ALTER TABLE %I RENAME COLUMN tenant_id_deprecated TO tenant_id', t);
            RAISE NOTICE 'RESTORED: %', t;
        ELSE
            RAISE NOTICE 'SKIPPED_COLUMN_ABSENT: %', t;
        END IF;
    END LOOP;
END $$;
