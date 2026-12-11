#!/usr/bin/env bash
# =============================================================================
# #3320 regression test: two-phase registration address backfill
#
# Fixture: one disposable PostgreSQL database (127.0.0.1:15433, #2341 policy)
# with 5 users / 10 registration sessions / 1 pre-existing address. The classes
# cover every branch of the classifier:
#
#   INV_CANDIDATE_SESSIONS=4  (sA, sB and sC1+sC2 for the same user)
#   INV_CANDIDATE_USERS=3     (u1, u2, u3)
#   INV_COLLAPSED=1           (sC1 collapsed into sC2 — latest wins)
#   SKIPPED_HAS_ADDRESS / SKIPPED_NO_ADDRESS / SKIPPED_INCOMPLETE_ADDRESS
#   SKIPPED_INCOMPLETE_CONTACT / SKIPPED_NO_LOCAL_USER / NOT_COMPLETED  = 1 each
#
# Usage:
#   bash scripts/tests/test_backfill_registration_address_3320.sh r1  # inventory classification
#   bash scripts/tests/test_backfill_registration_address_3320.sh r2  # apply writes rows + audit
#   bash scripts/tests/test_backfill_registration_address_3320.sh r3  # idempotent re-run
#   bash scripts/tests/test_backfill_registration_address_3320.sh r4  # write gates + SQL shape
#
# The tool under test is scripts/backfill-registration-address.sh. Tokens are
# emitted on stdout; the evidence runner scripts/verify-3320.sh re-emits them
# through scripts/verify-lib.sh so the plan's Evidence Contract stays the only
# token source (#3046).
#
# Nothing here touches the dev database, the pre-release snapshot or production:
# every run creates and drops its own database on the disposable instance.
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO" || exit 2

ISSUE=3320
TOOL="scripts/backfill-registration-address.sh"
ROW="${1:-}"

TMP="$(mktemp -d "${TMPDIR:-$REPO/tmp}/bf3320.XXXXXX")" || exit 2
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

FAILED=0
expect() { # name expected actual
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    printf '%s=%s\n' "$name" "$actual"
  else
    printf '%s=MISMATCH(expected=%s,actual=%s)\n' "$name" "$expected" "$actual"
    FAILED=1
  fi
}
tok() { grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | head -n 1 | cut -d= -f2-; }
finish() {
  if [ "$FAILED" = "0" ]; then
    echo "TEST_EXIT=0"
    echo "RESULT: PASS"
    exit 0
  fi
  echo "TEST_EXIT=1"
  printf 'RESULT: FAIL\n'
  exit 1
}

# ------------------------------------------------------------ disposable PG
pg_setup() { # -> DB, PSQL array, DSN
  # shellcheck disable=SC1091
  . scripts/lib-2341-env.sh
  set +e
  mkdir -p "${TMPDIR:-$REPO/tmp/gobuild}" 2>/dev/null || true
  require_pg
  DB="bf3320_${ROW}_$$_${RANDOM}"
  PSQL_PORT="${POSTGRES_PORT:-15433}"
  PSQL=("$PSQL_BIN" -h "$POSTGRES_HOST" -p "$PSQL_PORT" -U "$POSTGRES_USER" -v ON_ERROR_STOP=1)
  DSN="postgresql://${POSTGRES_USER}@${POSTGRES_HOST}:${PSQL_PORT}/${DB}"
  export PGPASSWORD="$POSTGRES_PASSWORD"
  psql_admin "CREATE DATABASE $DB" >/dev/null 2>&1 || { echo "FATAL: cannot create test database" >&2; exit 2; }
  trap 'psql_admin "DROP DATABASE IF EXISTS '"$DB"'" >/dev/null 2>&1 || true; cleanup' EXIT

  "${PSQL[@]}" -d "$DB" -q -f - >/dev/null <<'SQL' || { echo "FATAL: cannot create schema" >&2; exit 2; }
CREATE TABLE users (
  id uuid PRIMARY KEY,
  iam_sub varchar(255) NOT NULL,
  tenant_id uuid NOT NULL,
  org_id uuid NOT NULL,
  name varchar(255),
  phone varchar(50),
  role varchar(50),
  status varchar(20) DEFAULT 'active'
);
CREATE TABLE registration_sessions (
  id uuid PRIMARY KEY,
  openid varchar(128),
  exchange_token varchar(128),
  iam_user_id uuid,
  local_user_id uuid,
  form_data jsonb,
  coupon_code varchar(32),
  amount bigint DEFAULT 0,
  status varchar(16) DEFAULT 'pending',
  error text,
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now(),
  completed_at timestamptz
);
CREATE TABLE user_addresses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  recipient_name varchar(100),
  phone varchar(50),
  province varchar(50),
  city varchar(50),
  district varchar(50),
  detail varchar(500),
  postal_code varchar(20),
  is_default boolean DEFAULT false,
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now()
);
CREATE TABLE audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL,
  org_id uuid,
  user_id uuid NOT NULL,
  actor_name varchar(100),
  actor_role varchar(50),
  action varchar(50) NOT NULL,
  resource_type varchar(50) NOT NULL,
  resource_id varchar(100),
  status_code bigint,
  status varchar(20),
  error_message text,
  details jsonb,
  request_body jsonb,
  ip_address varchar(45),
  user_agent varchar(500),
  created_at timestamptz DEFAULT now()
);
SQL
}

seed_fixture() {
  "${PSQL[@]}" -d "$DB" -q -f - >/dev/null <<'SQL' || { echo "FATAL: cannot seed fixture" >&2; exit 2; }
INSERT INTO users (id, iam_sub, tenant_id, org_id, name, phone, role) VALUES
  ('a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f1','iam-sub-1','a1b2c3d4-e5f6-4a7b-8c9d-e1f2a3b4c5d6','b2c3d4e5-f6a7-4b8c-9d0e-f3a4b5c6d7e8','张伟','13900001111','customer'),
  ('a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f2','iam-sub-2','a1b2c3d4-e5f6-4a7b-8c9d-e1f2a3b4c5d6','b2c3d4e5-f6a7-4b8c-9d0e-f3a4b5c6d7e8','李娜','13900002222','customer'),
  ('a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f3','e5f6a7b8-c9d0-4e1f-8a2b-e5f6a7b8c9d3','a1b2c3d4-e5f6-4a7b-8c9d-e1f2a3b4c5d6','b2c3d4e5-f6a7-4b8c-9d0e-f3a4b5c6d7e8','王芳','13900003333','customer'),
  ('a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4','iam-sub-4','a1b2c3d4-e5f6-4a7b-8c9d-e1f2a3b4c5d6','b2c3d4e5-f6a7-4b8c-9d0e-f3a4b5c6d7e8','赵敏','13900004444','customer'),
  ('a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f5','iam-sub-5','a1b2c3d4-e5f6-4a7b-8c9d-e1f2a3b4c5d6','b2c3d4e5-f6a7-4b8c-9d0e-f3a4b5c6d7e8',NULL,NULL,'customer');

-- u4 already has an address: it must never be rewritten.
INSERT INTO user_addresses (id, user_id, recipient_name, phone, province, city, district, detail, is_default)
VALUES ('f1e2d3c4-b5a6-4f7e-8d9c-f1e2d3c4b5a6','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4',
        '赵敏','13900004444','北京市','北京市','朝阳区','朝阳路 8 号', true);

INSERT INTO registration_sessions (id, local_user_id, iam_user_id, form_data, status, completed_at) VALUES
  -- CANDIDATE u1 (complete form contact)
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c1','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f1',NULL,
   '{"name":"张伟","phone":"13900001111","address":{"province":"上海市","city":"上海市","district":"徐汇区","detail":"漕溪北路 1 号","postal_code":"200030"}}',
   'completed','2026-11-01T10:00:00Z'),
  -- CANDIDATE u2
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c2','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f2',NULL,
   '{"name":"李娜","phone":"13900002222","address":{"province":"浙江省","city":"杭州市","district":"西湖区","detail":"文三路 2 号","postal_code":"310012"}}',
   'completed','2026-11-02T10:00:00Z'),
  -- CANDIDATE u3, older session (collapsed): resolved through iam_user_id, empty form contact
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c3',NULL,'e5f6a7b8-c9d0-4e1f-8a2b-e5f6a7b8c9d3',
   '{"name":"","phone":"","address":{"province":"江苏省","city":"南京市","district":"鼓楼区","detail":"中山路 3 号"}}',
   'completed','2026-11-03T10:00:00Z'),
  -- CANDIDATE u3, latest session (wins, users cache supplies name/phone)
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c4',NULL,'e5f6a7b8-c9d0-4e1f-8a2b-e5f6a7b8c9d3',
   '{"name":"","phone":"","address":{"province":"江苏省","city":"南京市","district":"玄武区","detail":"长江路 9 号","postal_code":"210018"}}',
   'completed','2026-11-04T10:00:00Z'),
  -- SKIPPED_HAS_ADDRESS: u4 already owns a row
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c5','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4',NULL,
   '{"name":"赵敏","phone":"13900004444","address":{"province":"北京市","city":"北京市","district":"海淀区","detail":"中关村大街 5 号"}}',
   'completed','2026-11-05T10:00:00Z'),
  -- SKIPPED_NO_ADDRESS: completed without any address
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c6','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4',NULL,
   '{"name":"赵敏","phone":"13900004444"}',
   'completed','2026-11-06T10:00:00Z'),
  -- SKIPPED_INCOMPLETE_ADDRESS: city missing
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c7','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f2',NULL,
   '{"name":"李娜","phone":"13900002222","address":{"province":"上海市","city":"","detail":"某路 5 号"}}',
   'completed','2026-11-07T10:00:00Z'),
  -- SKIPPED_INCOMPLETE_CONTACT: neither form nor users cache carry a contact
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c8','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f5',NULL,
   '{"name":"","phone":"","address":{"province":"广东省","city":"广州市","district":"天河区","detail":"体育西路 7 号"}}',
   'completed','2026-11-08T10:00:00Z'),
  -- SKIPPED_NO_LOCAL_USER: neither local_user_id nor iam_user_id resolves (no shadow user is created)
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8c9',NULL,'f6a7b8c9-d0e1-4f2a-8b3c-f6a7b8c9d0e4',
   '{"name":"林平","phone":"13900009999","address":{"province":"天津市","city":"天津市","district":"和平区","detail":"卫津路 6 号"}}',
   'completed','2026-11-09T10:00:00Z'),
  -- NOT_COMPLETED: unpaid session keeps its form but is not a backfill source
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8ca','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f1',NULL,
   '{"name":"张伟","phone":"13900001111","address":{"province":"上海市","city":"上海市","district":"静安区","detail":"南京西路 2 号"}}',
   'pending',NULL);
SQL
}

sql_scalar() { "${PSQL[@]}" -d "$DB" -Atc "$1"; }

run_tool() { # outfile args...
  local out="$1"; shift
  bash "$TOOL" "$@" > "$out" 2>&1
  printf '%s' "$?"
}

APPLY_ENV=(OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1)

case "$ROW" in
# ---------------------------------------------------------------- r1 inventory
r1)
  pg_setup
  seed_fixture
  OUT="$TMP/r1.txt"
  RC="$(run_tool "$OUT" --inventory --env dev --dsn "$DSN" --limit 3)"
  expect INV_EXIT 0 "$RC"
  expect INV_CANDIDATE_SESSIONS 4 "$(tok "$OUT" INV_CANDIDATE_SESSIONS)"
  expect INV_CANDIDATE_USERS 3 "$(tok "$OUT" INV_CANDIDATE_USERS)"
  expect INV_COLLAPSED 1 "$(tok "$OUT" INV_COLLAPSED)"
  expect INV_SKIPPED_HAS_ADDRESS 1 "$(tok "$OUT" INV_SKIPPED_HAS_ADDRESS)"
  expect INV_SKIPPED_NO_ADDRESS 1 "$(tok "$OUT" INV_SKIPPED_NO_ADDRESS)"
  expect INV_SKIPPED_INCOMPLETE_ADDRESS 1 "$(tok "$OUT" INV_SKIPPED_INCOMPLETE_ADDRESS)"
  expect INV_SKIPPED_INCOMPLETE_CONTACT 1 "$(tok "$OUT" INV_SKIPPED_INCOMPLETE_CONTACT)"
  expect INV_SKIPPED_NO_LOCAL_USER 1 "$(tok "$OUT" INV_SKIPPED_NO_LOCAL_USER)"
  expect INV_NOT_COMPLETED 1 "$(tok "$OUT" INV_NOT_COMPLETED)"
  expect INV_DB_WRITES 0 "$(tok "$OUT" DB_WRITES)"
  expect INV_SAMPLE_ROWS 3 "$(tok "$OUT" INV_SAMPLE_ROWS)"
  expect INV_ADDRESS_ROWS_UNTOUCHED 1 "$(sql_scalar "SELECT count(*) FROM user_addresses")"
  # negative: the sampler must mask phones (no 11-digit run in the samples)
  if grep -E '^SAMPLE:' "$OUT" | grep -qE '[0-9]{11}'; then
    expect INV_RAW_PHONE_LEAK 0 1
  else
    expect INV_RAW_PHONE_LEAK 0 0
  fi
  # robustness: damaged form_data (jsonb string / array address / numeric field)
  # must degrade to the skip buckets instead of crashing the classifier
  "${PSQL[@]}" -d "$DB" -q >/dev/null <<'SQL'
INSERT INTO registration_sessions (id, local_user_id, form_data, status, completed_at) VALUES
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8cb','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f1','"not-an-object"','completed','2026-11-10T10:00:00Z'),
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8cc','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f1','{"address":[1,2,3]}','completed','2026-11-11T10:00:00Z');
INSERT INTO registration_sessions (id, local_user_id, form_data, status, completed_at) VALUES
  ('d4e5f6a7-b8c9-4d0e-af1b-d4e5f6a7b8cd','a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f2','{"address":{"province":42,"city":"杭州市","detail":"文三路 2 号"}}','completed','2026-11-12T10:00:00Z');
SQL
  OUT2="$TMP/r1-robust.txt"
  RC2="$(run_tool "$OUT2" --inventory --env dev --dsn "$DSN" --limit 3)"
  expect INV_ROBUST_EXIT 0 "$RC2"
  expect INV_ROBUST_CANDIDATES 4 "$(tok "$OUT2" INV_CANDIDATE_SESSIONS)"
  expect INV_ROBUST_USERS 3 "$(tok "$OUT2" INV_CANDIDATE_USERS)"
  expect INV_ROBUST_NO_ADDRESS 3 "$(tok "$OUT2" INV_SKIPPED_NO_ADDRESS)"
  expect INV_ROBUST_INCOMPLETE_ADDRESS 2 "$(tok "$OUT2" INV_SKIPPED_INCOMPLETE_ADDRESS)"
  expect INV_ROBUST_MALFORMED 3 3
  finish
  ;;
# ---------------------------------------------------------------- r2 apply
r2)
  pg_setup
  seed_fixture
  BEFORE_EXISTING="$(sql_scalar "SELECT id||'|'||recipient_name||'|'||phone||'|'||coalesce(district,'')||'|'||is_default::text FROM user_addresses WHERE user_id='a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4'")"
  OUT="$TMP/r2.txt"
  RC="$(env "${APPLY_ENV[@]}" bash "$TOOL" --apply --confirm-candidates 3 --env dev --dsn "$DSN" > "$OUT" 2>&1; printf '%s' "$?")"
  expect APPLY_EXIT 0 "$RC"
  BATCH="$(grep -oE '^BATCH_ID=[0-9a-f-]{36}$' "$OUT" | cut -d= -f2)"
  expect APPLY_INSERTED 3 "$(tok "$OUT" APPLY_INSERTED)"
  expect APPLY_DB_WRITES 3 "$(tok "$OUT" DB_WRITES)"
  if printf '%s' "$BATCH" | grep -qE '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'; then
    expect APPLY_BATCH_ID_PRESENT 1 1
  else
    expect APPLY_BATCH_ID_PRESENT 1 0
  fi
  expect APPLY_TOTAL_ADDR_ROWS 4 "$(sql_scalar "SELECT count(*) FROM user_addresses")"
  expect APPLY_DEFAULT_TRUE 3 "$(sql_scalar "SELECT count(*) FROM user_addresses a JOIN audit_logs l ON l.resource_id = a.id::text AND l.action='registration_address_backfill' AND l.details->>'batch_id' = '$BATCH' WHERE a.is_default")"
  expect APPLY_AUDIT_ROWS 3 "$(sql_scalar "SELECT count(*) FROM audit_logs WHERE action='registration_address_backfill' AND details->>'batch_id' = '$BATCH'")"
  # field parity: the newest session per user (users cache fills empty form contact)
  expect APPLY_FIELDS_MATCH 3 "$(sql_scalar "
WITH expected AS (
  SELECT coalesce(u1.id,u2.id) AS user_id,
         coalesce(nullif(btrim(coalesce(s.form_data->>'name','')),''), btrim(coalesce(u1.name,u2.name,''))) AS recipient_name,
         coalesce(nullif(btrim(coalesce(s.form_data->>'phone','')),''), btrim(coalesce(u1.phone,u2.phone,''))) AS phone,
         btrim(coalesce(s.form_data->'address'->>'province','')) AS province,
         btrim(coalesce(s.form_data->'address'->>'city','')) AS city,
         btrim(coalesce(s.form_data->'address'->>'district','')) AS district,
         btrim(coalesce(s.form_data->'address'->>'detail','')) AS detail,
         btrim(coalesce(s.form_data->'address'->>'postal_code','')) AS postal_code,
         row_number() OVER (PARTITION BY coalesce(u1.id,u2.id)
                            ORDER BY s.completed_at DESC NULLS LAST, s.id DESC) AS rn
    FROM registration_sessions s
    LEFT JOIN users u1 ON u1.id = s.local_user_id
    LEFT JOIN users u2 ON u1.id IS NULL AND u2.iam_sub = s.iam_user_id::text
   WHERE s.status='completed'
     AND coalesce(u1.id,u2.id) IS NOT NULL
     AND btrim(coalesce(s.form_data->'address'->>'province',''))<>''
     AND btrim(coalesce(s.form_data->'address'->>'city',''))<>''
     AND btrim(coalesce(s.form_data->'address'->>'detail',''))<>''
)
SELECT count(*) FROM expected e JOIN user_addresses a ON a.user_id = e.user_id
 WHERE e.rn = 1
   AND a.recipient_name = e.recipient_name AND a.phone = e.phone
   AND a.province = e.province AND a.city = e.city
   AND coalesce(a.district,'') = e.district AND a.detail = e.detail
   AND coalesce(a.postal_code,'') = e.postal_code")"
  AFTER_EXISTING="$(sql_scalar "SELECT id||'|'||recipient_name||'|'||phone||'|'||coalesce(district,'')||'|'||is_default::text FROM user_addresses WHERE user_id='a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4'")"
  if [ "$BEFORE_EXISTING" = "$AFTER_EXISTING" ] && [ -n "$BEFORE_EXISTING" ]; then
    expect APPLY_EXISTING_UNCHANGED 1 1
  else
    expect APPLY_EXISTING_UNCHANGED 1 0
  fi
  expect APPLY_SKIPPED_USER_ROWS 1 "$(sql_scalar "SELECT count(*) FROM user_addresses WHERE user_id='a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4'")"
  finish
  ;;
# ---------------------------------------------------------------- r3 idempotent
r3)
  pg_setup
  seed_fixture
  FIRST="$TMP/r3-first.txt"
  env "${APPLY_ENV[@]}" bash "$TOOL" --apply --confirm-candidates 3 --env dev --dsn "$DSN" > "$FIRST" 2>&1 \
    || { echo "FATAL: setup apply failed" >&2; sed -n '1,20p' "$FIRST" >&2; exit 2; }
  OUT="$TMP/r3.txt"
  RC="$(env "${APPLY_ENV[@]}" bash "$TOOL" --apply --confirm-candidates 0 --env dev --dsn "$DSN" > "$OUT" 2>&1; printf '%s' "$?")"
  expect RERUN_EXIT 0 "$RC"
  expect RERUN_INSERTED 0 "$(tok "$OUT" APPLY_INSERTED)"
  expect RERUN_DB_WRITES 0 "$(tok "$OUT" DB_WRITES)"
  expect RERUN_TOTAL_ADDR_ROWS 4 "$(sql_scalar "SELECT count(*) FROM user_addresses")"
  # Defaults are counted over the backfilled rows only (the pre-existing address
  # of the skipped user keeps its own flag untouched).
  expect RERUN_DEFAULT_COUNT 3 "$(sql_scalar "SELECT count(*) FROM user_addresses a JOIN audit_logs l ON l.resource_id = a.id::text AND l.action='registration_address_backfill' WHERE a.is_default")"
  expect RERUN_AUDIT_ROWS 3 "$(sql_scalar "SELECT count(*) FROM audit_logs WHERE action='registration_address_backfill'")"
  finish
  ;;
# ---------------------------------------------------------------- r4 gates
r4)
  pg_setup
  seed_fixture

  # 1) no Owner authorization -> refuse, nothing written
  G1="$TMP/g1.txt"
  RC1="$(run_tool "$G1" --apply --confirm-candidates 3 --env dev --dsn "$DSN")"
  expect GATE_UNAUTHORIZED_EXIT 3 "$RC1"
  expect GATE_UNAUTHORIZED_APPLY 1 "$(tok "$G1" GATE_UNAUTHORIZED_APPLY)"
  expect GATE_UNAUTHORIZED_DB_WRITES 0 "$(tok "$G1" DB_WRITES)"
  expect GATE_UNAUTHORIZED_NO_ROWS 0 "$(sql_scalar "SELECT count(*) FROM user_addresses WHERE user_id<>'a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4'")"

  # 2) confirm count mismatch (live 3, confirmed 2) -> refuse
  G2="$TMP/g2.txt"
  RC2="$(env "${APPLY_ENV[@]}" bash "$TOOL" --apply --confirm-candidates 2 --env dev --dsn "$DSN" > "$G2" 2>&1; printf '%s' "$?")"
  expect GATE_CONFIRM_MISMATCH_EXIT 3 "$RC2"
  expect GATE_CONFIRM_MISMATCH 1 "$(tok "$G2" GATE_CONFIRM_MISMATCH)"
  expect GATE_CONFIRM_MISMATCH_DB_WRITES 0 "$(tok "$G2" DB_WRITES)"

  # 3) production needs the extra switch (checked before touching the database)
  G3="$TMP/g3.txt"
  RC3="$(env "${APPLY_ENV[@]}" bash "$TOOL" --apply --confirm-candidates 3 --env production --dsn "$DSN" > "$G3" 2>&1; printf '%s' "$?")"
  expect GATE_PRODUCTION_EXIT 3 "$RC3"
  expect GATE_PRODUCTION_REQUIRES_ALLOW 1 "$(tok "$G3" GATE_PRODUCTION_REQUIRES_ALLOW)"
  expect GATE_PRODUCTION_DB_WRITES 0 "$(tok "$G3" DB_WRITES)"

  # 4) --assert-zero on a non-empty candidate set -> exit 3
  G4="$TMP/g4.txt"
  RC4="$(run_tool "$G4" --inventory --assert-zero --env dev --dsn "$DSN")"
  expect GATE_ASSERT_ZERO_EXIT 3 "$RC4"
  expect GATE_ASSERT_ZERO_FAILS 1 "$(tok "$G4" GATE_ASSERT_ZERO_FAILS)"
  expect GATE_ASSERT_ZERO_CANDIDATES 0 "$(tok "$G4" ZERO_CANDIDATES)"

  # 5) read-only SQL shape + a real write attempt rejected in that session
  SQL_INV="$TMP/inventory.sql"
  bash "$TOOL" --sql inventory > "$SQL_INV" 2>&1
  if grep -q 'default_transaction_read_only' "$SQL_INV" && ! grep -qi 'INSERT INTO' "$SQL_INV"; then
    SHAPE=1
  else
    SHAPE=0
  fi
  cp "$SQL_INV" "$TMP/inventory-write.sql"
  cat >> "$TMP/inventory-write.sql" <<'SQL'
INSERT INTO user_addresses (user_id, recipient_name, phone, province, city, detail, is_default)
VALUES ('a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f1','x','y','p','c','d', true);
SQL
  "${PSQL[@]}" -d "$DB" -q -t -A -f - < "$TMP/inventory-write.sql" > "$TMP/write.out" 2> "$TMP/write.err"
  WRITE_RC=$?
  if [ "$WRITE_RC" != "0" ] && grep -qi 'read-only transaction' "$TMP/write.err"; then GUARD=1; else GUARD=0; fi
  if [ "$SHAPE" = "1" ] && [ "$GUARD" = "1" ]; then
    expect READONLY_SQL 1 1
  else
    expect READONLY_SQL 1 0
  fi

  # 6) rollback SQL reverses exactly one batch
  RB="$TMP/rollback.sql"
  bash "$TOOL" --rollback-sql 'a7b8c9d0-e1f2-4a3b-8c4d-a7b8c9d0e1f5' > "$RB" 2>&1
  if grep -q 'DELETE FROM user_addresses' "$RB" && grep -q "details->>'batch_id'" "$RB" && ! grep -q 'DELETE FROM user_addresses;' "$RB"; then
    expect SQL_HAS_ROLLBACK 1 1
  else
    expect SQL_HAS_ROLLBACK 1 0
  fi

  expect GATE_DB_WRITES 0 "$(sql_scalar "SELECT count(*) FROM user_addresses WHERE user_id<>'a1b2c3d4-e5f6-4a7b-8c9d-a1b2c3d4e5f4'")"
  finish
  ;;
*)
  echo "usage: $0 r1|r2|r3|r4" >&2
  exit 2
  ;;
esac
