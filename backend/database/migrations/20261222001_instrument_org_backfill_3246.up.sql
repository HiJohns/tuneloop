-- #3246: backfill instruments.org_id so the by-ID visibility predicate
-- (resolveInstrumentScope / applyInstrumentListScope) sees legacy/imported rows.
--   1) rows attached to a site take that site's org (idempotent on org drift);
--   2) remaining rows with NULL org_id fall back to their tenant_id.
-- Data-only backfill: no schema change, idempotent on repeated runs.
UPDATE instruments i
SET org_id = s.org_id
FROM sites s
WHERE i.site_id = s.id
  AND s.org_id IS NOT NULL
  AND i.org_id IS DISTINCT FROM s.org_id;

UPDATE instruments
SET org_id = tenant_id
WHERE org_id IS NULL
  AND tenant_id IS NOT NULL;
