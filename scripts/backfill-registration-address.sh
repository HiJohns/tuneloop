#!/usr/bin/env bash
# =============================================================================
# scripts/backfill-registration-address.sh — #3320 one-off data repair
#
# Two-phase registration (WeChat mini program main path) stores the form in
# registration_sessions.form_data and creates the account in the payment
# callback. #3313 fixed the runtime path so *new* registrations also write
# form_data.address into user_addresses; this tool repairs the *existing*
# sessions that completed before that fix.
#
# Modes (default: --inventory, strictly read-only):
#
#   bash scripts/backfill-registration-address.sh [--inventory] [--env dev|prerelease|production]
#   bash scripts/backfill-registration-address.sh --apply --confirm-candidates N [--allow-production]
#   bash scripts/backfill-registration-address.sh --sql inventory|apply
#   bash scripts/backfill-registration-address.sh --rollback-sql BATCH_ID
#
# Options:
#   --env dev|prerelease|production   target environment (default dev)
#   --assert-zero                     inventory: exit 3 when candidates > 0
#   --confirm-candidates N            apply: must equal the measured candidate users
#   --allow-production                apply: mandatory extra switch for production
#   --dsn URL                         explicit libpq connection URI (bypasses --env)
#   --psql-cmd CMD                    explicit psql invocation (e.g. an ssh/docker wrapper)
#   --limit N                         inventory: sample rows to print (default 3)
#   --json                            inventory: also print a machine-readable JSON block
#
# Safety (Decision Lock D1/D4/D6):
#   * inventory pins the session to `default_transaction_read_only = on` before
#     any statement, so a write can only fail (READONLY guard).
#   * apply needs OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1 *and*
#     --confirm-candidates equal to the live candidate count, production
#     additionally needs --allow-production. Any gate failure exits 3 with
#     DB_WRITES=0 and leaves the database untouched.
#   * every apply runs in ONE transaction (insert + audit) and prints BATCH_ID.
#
# Business authority (single source of truth, Decision Lock D2/D10):
#   backend/handlers/user_address.go — required set / duplicate key / is_default
#   semantics. scripts/verify-3320.sh r5 parses both sides and fails on drift.
#
# Exit codes: 0 ok, 2 usage/infrastructure (unreachable target, missing env),
#             3 gate refused (nothing written), 4 SQL/transaction failure.
# =============================================================================
set -uo pipefail

ISSUE=3320
ENV_NAME="${BACKFILL_ENV:-dev}"
MODE="inventory"
SQL_KIND=""
BATCH_ID=""
ASSERT_ZERO=0
CONFIRM_CANDIDATES=""
ALLOW_PRODUCTION=0
DSN=""
PSQL_CMD_OVERRIDE="${BACKFILL_PSQL_CMD:-}"
LIMIT=3
JSON=0

usage() { sed -n '2,42p' "$0"; }

die() { # code message
  printf 'ERROR:%s\n' "$2" >&2
  exit "$1"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --inventory) MODE=inventory; shift ;;
    --apply) MODE=apply; shift ;;
    --sql) [ $# -ge 2 ] || die 2 "--sql needs inventory|apply"; SQL_KIND="$2"; MODE=sql; shift 2 ;;
    --rollback-sql) [ $# -ge 2 ] || die 2 "--rollback-sql needs a BATCH_ID"; BATCH_ID="$2"; MODE=rollback; shift 2 ;;
    --env) [ $# -ge 2 ] || die 2 "--env needs dev|prerelease|production"; ENV_NAME="$2"; shift 2 ;;
    --assert-zero) ASSERT_ZERO=1; shift ;;
    --confirm-candidates) [ $# -ge 2 ] || die 2 "--confirm-candidates needs a number"; CONFIRM_CANDIDATES="$2"; shift 2 ;;
    --allow-production) ALLOW_PRODUCTION=1; shift ;;
    --dsn) [ $# -ge 2 ] || die 2 "--dsn needs a connection URI"; DSN="$2"; shift 2 ;;
    --psql-cmd) [ $# -ge 2 ] || die 2 "--psql-cmd needs a command"; PSQL_CMD_OVERRIDE="$2"; shift 2 ;;
    --limit) [ $# -ge 2 ] || die 2 "--limit needs a number"; LIMIT="$2"; shift 2 ;;
    --json) JSON=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die 2 "unknown argument: $1" ;;
  esac
done

case "$ENV_NAME" in
  dev|prerelease|production) ;;
  *) die 2 "invalid --env: $ENV_NAME (dev|prerelease|production)" ;;
esac
case "$LIMIT" in
  ''|*[!0-9]*) die 2 "invalid --limit: $LIMIT (non-negative integer)" ;;
esac
if [ -n "$CONFIRM_CANDIDATES" ]; then
  case "$CONFIRM_CANDIDATES" in
    *[!0-9]*) die 2 "invalid --confirm-candidates: $CONFIRM_CANDIDATES (non-negative integer)" ;;
  esac
fi
if [ "$MODE" = "sql" ] && [ "$SQL_KIND" != "inventory" ] && [ "$SQL_KIND" != "apply" ]; then
  die 2 "invalid --sql kind: $SQL_KIND (inventory|apply)"
fi
if [ "$MODE" = "rollback" ]; then
  case "$BATCH_ID" in
    ????????-????-????-????-????????????) ;;
    *) die 2 "invalid --rollback-sql batch id: $BATCH_ID (uuid required)" ;;
  esac
fi

# ----------------------------------------------------------------- provenance
repo_root() { git rev-parse --show-toplevel 2>/dev/null || pwd; }
REPO_ROOT="$(repo_root)"
cd "$REPO_ROOT" || die 2 "cannot enter repo root"

provenance_line() {
  local sha short dirty
  sha="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
  short="$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
  if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    dirty=true
  else
    dirty=false
  fi
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$dirty"
}

# ------------------------------------------------------------------- SQL bodies
# The apply body carries machine-readable headers so that R5 can compare the
# script's predicates with backend/handlers/user_address.go (Decision Lock D2).
sql_inventory() {
  cat <<'SQL'
-- #3320 inventory (READ ONLY). The session is pinned read-only before the
-- first statement: any write in this path is rejected by PostgreSQL.
SET default_transaction_read_only = on;
SET statement_timeout = '60s';
WITH session_resolved AS (
  SELECT s.id AS session_id,
         s.status,
         s.completed_at,
         coalesce(u1.id, u2.id) AS user_id,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'name') = 'string' THEN s.form_data->>'name' ELSE '' END, ''))  AS form_name,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'phone') = 'string' THEN s.form_data->>'phone' ELSE '' END, '')) AS form_phone,
         btrim(coalesce(u1.name, u2.name, ''))      AS user_name,
         btrim(coalesce(u1.phone, u2.phone, ''))    AS user_phone,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'province') = 'string' THEN s.form_data->'address'->>'province' ELSE '' END, ''))    AS province,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'city') = 'string' THEN s.form_data->'address'->>'city' ELSE '' END, ''))        AS city,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'district') = 'string' THEN s.form_data->'address'->>'district' ELSE '' END, ''))    AS district,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'detail') = 'string' THEN s.form_data->'address'->>'detail' ELSE '' END, ''))      AS detail,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'postal_code') = 'string' THEN s.form_data->'address'->>'postal_code' ELSE '' END, '')) AS postal_code,
         (SELECT count(*) FROM user_addresses a
           WHERE a.user_id = coalesce(u1.id, u2.id)) AS existing_rows
    FROM registration_sessions s
    LEFT JOIN users u1 ON u1.id = s.local_user_id
    LEFT JOIN users u2 ON u1.id IS NULL AND u2.iam_sub = s.iam_user_id::text
),
classified AS (
  SELECT *,
         CASE
           WHEN status <> 'completed' THEN 'NOT_COMPLETED'
           WHEN province = '' AND city = '' AND detail = '' THEN 'SKIPPED_NO_ADDRESS'
           WHEN province = '' OR city = '' OR detail = '' THEN 'SKIPPED_INCOMPLETE_ADDRESS'
           WHEN user_id IS NULL THEN 'SKIPPED_NO_LOCAL_USER'
           WHEN (form_name = '' AND user_name = '')
             OR (form_phone = '' AND user_phone = '') THEN 'SKIPPED_INCOMPLETE_CONTACT'
           WHEN existing_rows > 0 THEN 'SKIPPED_HAS_ADDRESS'
           ELSE 'CANDIDATE'
         END AS bucket
    FROM session_resolved
),
ranked AS (
  SELECT *, row_number() OVER (
             PARTITION BY user_id
             ORDER BY completed_at DESC NULLS LAST, session_id DESC) AS rn
    FROM classified
   WHERE bucket = 'CANDIDATE'
),
counts AS (
  SELECT
    (SELECT count(*) FROM classified WHERE bucket = 'CANDIDATE')                        AS cand_sessions,
    (SELECT count(DISTINCT user_id) FROM classified WHERE bucket = 'CANDIDATE')         AS cand_users,
    (SELECT count(*) FROM classified WHERE bucket = 'SKIPPED_HAS_ADDRESS')              AS skip_has_address,
    (SELECT count(*) FROM classified WHERE bucket = 'SKIPPED_NO_ADDRESS')               AS skip_no_address,
    (SELECT count(*) FROM classified WHERE bucket = 'SKIPPED_INCOMPLETE_ADDRESS')       AS skip_incomplete_address,
    (SELECT count(*) FROM classified WHERE bucket = 'SKIPPED_INCOMPLETE_CONTACT')       AS skip_incomplete_contact,
    (SELECT count(*) FROM classified WHERE bucket = 'SKIPPED_NO_LOCAL_USER')            AS skip_no_local_user,
    (SELECT count(*) FROM classified WHERE bucket = 'NOT_COMPLETED')                    AS not_completed
)
SELECT 'INV_CANDIDATE_SESSIONS=' || cand_sessions FROM counts
UNION ALL SELECT 'INV_CANDIDATE_USERS=' || cand_users FROM counts
UNION ALL SELECT 'INV_COLLAPSED=' || (cand_sessions - cand_users) FROM counts
UNION ALL SELECT 'INV_SKIPPED_HAS_ADDRESS=' || skip_has_address FROM counts
UNION ALL SELECT 'INV_SKIPPED_NO_ADDRESS=' || skip_no_address FROM counts
UNION ALL SELECT 'INV_SKIPPED_INCOMPLETE_ADDRESS=' || skip_incomplete_address FROM counts
UNION ALL SELECT 'INV_SKIPPED_INCOMPLETE_CONTACT=' || skip_incomplete_contact FROM counts
UNION ALL SELECT 'INV_SKIPPED_NO_LOCAL_USER=' || skip_no_local_user FROM counts
UNION ALL SELECT 'INV_NOT_COMPLETED=' || not_completed FROM counts
ORDER BY 1;
-- Samples are masked (name = first char + '**', phone = first 3 digits + '****')
-- and capped at --limit rows so the artifact never carries personal data.
SQL
}

sql_inventory_samples() { # $1 = limit
  cat <<SQL
SET default_transaction_read_only = on;
SET statement_timeout = '60s';
WITH session_resolved AS (
  SELECT s.id AS session_id,
         s.completed_at,
         coalesce(u1.id, u2.id) AS user_id,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'name') = 'string' THEN s.form_data->>'name' ELSE '' END, ''))  AS form_name,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'phone') = 'string' THEN s.form_data->>'phone' ELSE '' END, '')) AS form_phone,
         btrim(coalesce(u1.name, u2.name, ''))      AS user_name,
         btrim(coalesce(u1.phone, u2.phone, ''))    AS user_phone,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'province') = 'string' THEN s.form_data->'address'->>'province' ELSE '' END, '')) AS province,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'city') = 'string' THEN s.form_data->'address'->>'city' ELSE '' END, ''))     AS city,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'detail') = 'string' THEN s.form_data->'address'->>'detail' ELSE '' END, ''))   AS detail,
         (SELECT count(*) FROM user_addresses a
           WHERE a.user_id = coalesce(u1.id, u2.id)) AS existing_rows
    FROM registration_sessions s
    LEFT JOIN users u1 ON u1.id = s.local_user_id
    LEFT JOIN users u2 ON u1.id IS NULL AND u2.iam_sub = s.iam_user_id::text
   WHERE s.status = 'completed'
),
candidates AS (
  SELECT *, row_number() OVER (
             PARTITION BY user_id
             ORDER BY completed_at DESC NULLS LAST, session_id DESC) AS rn
    FROM session_resolved
   WHERE user_id IS NOT NULL
     AND province <> '' AND city <> '' AND detail <> ''
     AND (form_name <> '' OR user_name <> '')
     AND (form_phone <> '' OR user_phone <> '')
     AND existing_rows = 0
),
samples AS (
  SELECT session_id,
         user_id,
         coalesce(nullif(form_name, ''), user_name)   AS recipient_name,
         coalesce(nullif(form_phone, ''), user_phone) AS phone,
         province, city, detail
    FROM candidates
   WHERE rn = 1
   ORDER BY completed_at DESC NULLS LAST, session_id DESC
   LIMIT ${1}
)
SELECT 'SAMPLE:' || session_id || ':'
       || left(recipient_name, 1) || '**:'
       || left(phone, 3) || '****:'
       || province || '/' || city || '/' || detail
  FROM samples
 UNION ALL
SELECT 'INV_SAMPLE_ROWS=' || count(*) FROM samples;
SQL
}

sql_apply() {
  cat <<'SQL'
-- #3320 apply (single transaction: insert + audit).
-- required_fields: recipient_name,phone,province,city,detail
-- dedupe_key: user_id,recipient_name,phone,detail
-- default_rule: is_default = NOT EXISTS(existing user_addresses rows for the user)
-- Run with: psql ... -v batch_id=<uuid> -f <this-file>
BEGIN;
SET LOCAL statement_timeout = '120s';

CREATE TEMP TABLE bf_candidates ON COMMIT DROP AS
WITH session_resolved AS (
  SELECT s.id AS session_id,
         s.completed_at,
         coalesce(u1.id, u2.id) AS user_id,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'name') = 'string' THEN s.form_data->>'name' ELSE '' END, ''))  AS form_name,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'phone') = 'string' THEN s.form_data->>'phone' ELSE '' END, '')) AS form_phone,
         btrim(coalesce(u1.name, u2.name, ''))      AS user_name,
         btrim(coalesce(u1.phone, u2.phone, ''))    AS user_phone,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'province') = 'string' THEN s.form_data->'address'->>'province' ELSE '' END, ''))    AS province,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'city') = 'string' THEN s.form_data->'address'->>'city' ELSE '' END, ''))        AS city,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'district') = 'string' THEN s.form_data->'address'->>'district' ELSE '' END, ''))    AS district,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'detail') = 'string' THEN s.form_data->'address'->>'detail' ELSE '' END, ''))      AS detail,
         btrim(coalesce(CASE WHEN jsonb_typeof(s.form_data->'address'->'postal_code') = 'string' THEN s.form_data->'address'->>'postal_code' ELSE '' END, '')) AS postal_code,
         (SELECT count(*) FROM user_addresses a
           WHERE a.user_id = coalesce(u1.id, u2.id)) AS existing_rows
    FROM registration_sessions s
    LEFT JOIN users u1 ON u1.id = s.local_user_id
    LEFT JOIN users u2 ON u1.id IS NULL AND u2.iam_sub = s.iam_user_id::text
   WHERE s.status = 'completed'
),
ranked AS (
  SELECT *, row_number() OVER (
             PARTITION BY user_id
             ORDER BY completed_at DESC NULLS LAST, session_id DESC) AS rn
    FROM session_resolved
   WHERE user_id IS NOT NULL
     AND province <> '' AND city <> '' AND detail <> ''
)
SELECT session_id, user_id,
       coalesce(nullif(form_name, ''), user_name)   AS recipient_name,
       coalesce(nullif(form_phone, ''), user_phone) AS phone,
       province, city, district, detail, postal_code
  FROM ranked r
 WHERE rn = 1
   AND (form_name <> '' OR user_name <> '')
   AND (form_phone <> '' OR user_phone <> '')
   AND existing_rows = 0;

CREATE TEMP TABLE bf_inserted (id uuid, user_id uuid, session_id uuid) ON COMMIT DROP;

WITH ins AS (
  INSERT INTO user_addresses (id, user_id, recipient_name, phone, province, city,
                              district, detail, postal_code, is_default,
                              created_at, updated_at)
  SELECT gen_random_uuid(), c.user_id, c.recipient_name, c.phone, c.province, c.city,
         c.district, c.detail, c.postal_code,
         NOT EXISTS (SELECT 1 FROM user_addresses a0 WHERE a0.user_id = c.user_id),
         now(), now()
    FROM bf_candidates c
   WHERE NOT EXISTS (
           SELECT 1 FROM user_addresses a1
            WHERE a1.user_id = c.user_id
              AND a1.recipient_name = c.recipient_name
              AND a1.phone = c.phone
              AND a1.detail = c.detail)
  RETURNING id, user_id
)
INSERT INTO bf_inserted (id, user_id, session_id)
SELECT ins.id, ins.user_id, c.session_id
  FROM ins JOIN bf_candidates c ON c.user_id = ins.user_id;

INSERT INTO audit_logs (tenant_id, org_id, user_id, action, resource_type,
                        resource_id, details, created_at)
SELECT u.tenant_id, u.org_id, i.user_id, 'registration_address_backfill',
       'user_address', i.id::text,
       jsonb_build_object('batch_id', :'batch_id',
                          'session_id', i.session_id,
                          'source', 'registration_session_backfill'),
       now()
  FROM bf_inserted i
  JOIN users u ON u.id = i.user_id;

SELECT 'APPLY_INSERTED=' || count(*) FROM bf_inserted;
COMMIT;
SQL
}

sql_rollback() { # $1 = batch id
  cat <<SQL
-- #3320 rollback for BATCH_ID=$1. Reverse the audit ledger of that batch only;
-- rows created outside the batch are never touched. Run inside a transaction
-- and diff the counts before COMMIT.
BEGIN;
CREATE TEMP TABLE bf_rollback ON COMMIT DROP AS
SELECT resource_id::uuid AS address_id
  FROM audit_logs
 WHERE action = 'registration_address_backfill'
   AND details->>'batch_id' = '$1';
DELETE FROM user_addresses a USING bf_rollback r WHERE a.id = r.address_id;
DELETE FROM audit_logs
 WHERE action = 'registration_address_backfill'
   AND details->>'batch_id' = '$1';
COMMIT;
SQL
}

# --sql mode never touches a database: it prints the operator-runnable body.
if [ "$MODE" = "sql" ]; then
  if [ "$SQL_KIND" = "inventory" ]; then
    sql_inventory
    sql_inventory_samples "$LIMIT"
  else
    sql_apply
  fi
  exit 0
fi

if [ "$MODE" = "rollback" ]; then
  sql_rollback "$BATCH_ID"
  exit 0
fi

# ---------------------------------------------------------------- transport
PSQL_BIN="${PSQL_BIN:-$(command -v psql || echo /home/coder/opt/pg/bin/psql)}"
OPS_SSH_HOST="${OPENCODE_OPS_SSH_HOST:-cadenza}"
REMOTE_USER="${BACKFILL_REMOTE_USER:-tuneloop_user}"
TRANSPORT="local"
DB_NAME=""
PG_HOST="${PGHOST:-127.0.0.1}"
PG_PORT="${PGPORT:-5432}"
PG_USER="${PGUSER:-tuneloop_user}"
PG_PASS="${PGPASSWORD:-}"

case "$ENV_NAME" in
  prerelease) DB_NAME="tuneloop_pre_snapshot"; TRANSPORT="remote" ;;
  production) DB_NAME="tuneloop"; TRANSPORT="remote" ;;
  dev)        DB_NAME="${TUNELOOP_DB:-tuneloop_debug}"; TRANSPORT="local" ;;
esac

if [ -n "$DSN" ]; then
  TRANSPORT="dsn"
fi

PSQL=()
if [ -n "$PSQL_CMD_OVERRIDE" ]; then
  # Explicit transport (e.g. an ssh/docker wrapper). Whitespace separated.
  # shellcheck disable=SC2206
  PSQL=($PSQL_CMD_OVERRIDE)
elif [ "$TRANSPORT" = "dsn" ]; then
  PSQL=("$PSQL_BIN" "$DSN")
elif [ "$TRANSPORT" = "remote" ]; then
  command -v ssh >/dev/null 2>&1 || die 2 "MISSING_ENV=ssh"
  CONTAINER="$(ssh -o ConnectTimeout=20 "$OPS_SSH_HOST" \
      "docker ps -qf name=tuneloop-postgres" 2>/dev/null | head -n 1 || true)"
  [ -n "$CONTAINER" ] || die 2 "DB_UNREACHABLE:${ENV_NAME}:no tuneloop-postgres container on $OPS_SSH_HOST"
  PSQL=(ssh -o ConnectTimeout=20 "$OPS_SSH_HOST" \
        "docker exec -i $CONTAINER psql -U $REMOTE_USER -d $DB_NAME")
else
  # dev: prefer explicit PG* env, otherwise backend/.env (never prints secrets).
  if [ -r backend/.env ]; then
    env_user="$(sed -n 's/^POSTGRES_USER=//p' backend/.env | head -n 1)"
    env_pass="$(sed -n 's/^POSTGRES_PASSWORD=//p' backend/.env | head -n 1)"
    env_db="$(sed -n 's/^TUNELOOP_DB=//p' backend/.env | head -n 1)"
    [ -n "${PGUSER:-}" ] || [ -z "$env_user" ] || PG_USER="$env_user"
    [ -n "${PGPASSWORD:-}" ] || [ -z "$env_pass" ] || PG_PASS="$env_pass"
    [ -n "${TUNELOOP_DB:-}" ] || [ -z "$env_db" ] || DB_NAME="$env_db"
  fi
  PSQL=("$PSQL_BIN" -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$DB_NAME")
fi

if [ "$TRANSPORT" = "local" ] && [ -n "$PG_PASS" ]; then
  export PGPASSWORD="$PG_PASS"
fi

psql_run() { # <sql-file> [extra psql args...]
  local sqlf="$1"; shift
  "${PSQL[@]}" -v ON_ERROR_STOP=1 -q -t -A -f - "$@" < "$sqlf"
}

WORK_DIR="$(mktemp -d "${TMPDIR:-$REPO_ROOT/tmp}/backfill-3320.XXXXXX")" || die 2 "MISSING_ENV=TMPDIR"
cleanup() { rm -rf "$WORK_DIR"; }
trap cleanup EXIT

db_writes=0
emit() { printf '%s\n' "$*"; }

# ------------------------------------------------------------------ inventory
if [ "$MODE" = "inventory" ]; then
  prov="$(provenance_line)"

  printf '%s\n' "$prov"
  emit "ENV=$ENV_NAME"
  emit "MODE=inventory"
  emit "DB=${DSN:-$DB_NAME}"

  sql_inventory > "$WORK_DIR/inventory.sql"
  if ! INV_OUT="$(psql_run "$WORK_DIR/inventory.sql" 2> "$WORK_DIR/inv.err")"; then
    sed -n '1,10p' "$WORK_DIR/inv.err" >&2
    die 2 "DB_UNREACHABLE:${ENV_NAME}:inventory query failed (see stderr)"
  fi

  sql_inventory_samples "$LIMIT" > "$WORK_DIR/samples.sql"
  if ! SMP_OUT="$(psql_run "$WORK_DIR/samples.sql" 2> "$WORK_DIR/smp.err")"; then
    sed -n '1,10p' "$WORK_DIR/smp.err" >&2
    die 2 "DB_UNREACHABLE:${ENV_NAME}:sample query failed (see stderr)"
  fi

  printf '%s\n' "$INV_OUT" | grep -E '^INV_[A-Z_]+=[0-9]+$'
  CAND_USERS="$(printf '%s\n' "$INV_OUT" | sed -n 's/^INV_CANDIDATE_USERS=//p')"
  printf '%s\n' "$SMP_OUT" | grep -E '^(SAMPLE:|INV_SAMPLE_ROWS=)'

  # RAW_PHONE_LEAK is scoped to the masked sample lines: the provenance line
  # carries a 40-char hex sha that can legitimately contain 11 digits.
  leak=0
  if printf '%s\n' "$SMP_OUT" | grep -E '^SAMPLE:' | grep -qE '[0-9]{11}'; then
    leak=1
  fi
  emit "DB_WRITES=0"
  emit "INV_DB_WRITES=0"
  emit "RAW_PHONE_LEAK=$leak"
  emit "INV_RAW_PHONE_LEAK=$leak"
  emit "READONLY_SQL=1"

  if [ "$ASSERT_ZERO" = "1" ]; then
    if [ "${CAND_USERS:-0}" = "0" ]; then
      emit "ZERO_CANDIDATES=1"
    else
      emit "ZERO_CANDIDATES=0"
      emit "GATE_ASSERT_ZERO_FAILS=1"
      printf 'RESULT: FAIL\n'
      echo "ERROR:--assert-zero refused: candidates=$CAND_USERS" >&2
      exit 3
    fi
  fi

  if [ "$JSON" = "1" ]; then
    printf '%s\n' "$INV_OUT" | awk -F= '
      BEGIN { printf "{" }
      { printf "%s\"%s\":%s", (n++ ? "," : ""), tolower($1), $2 }
      END { printf "}\n" }'
  fi

  printf 'RESULT: PASS\n'
  exit 0
fi

# ---------------------------------------------------------------------- apply
if [ "$MODE" = "apply" ]; then
  prov="$(provenance_line)"

  refuse() { # token message
    printf '%s\n' "$prov"
    emit "ENV=$ENV_NAME"
    emit "MODE=apply"
    emit "DB=${DSN:-$DB_NAME}"
    emit "GATE_$1=1"
    emit "DB_WRITES=0"
    printf 'RESULT: FAIL\n'
    echo "ERROR:$2" >&2
    exit 3
  }

  if [ "${OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL:-0}" != "1" ]; then
    refuse UNAUTHORIZED_APPLY \
      "apply requires OWNER_APPROVED_REGISTRATION_ADDRESS_BACKFILL=1 (Owner authorization, Decision Lock D4)"
  fi
  if [ -z "$CONFIRM_CANDIDATES" ]; then
    refuse CONFIRM_MISMATCH "--confirm-candidates is mandatory for --apply"
  fi
  if [ "$ENV_NAME" = "production" ] && [ "$ALLOW_PRODUCTION" != "1" ]; then
    refuse PRODUCTION_REQUIRES_ALLOW "--env production requires --allow-production"
  fi

  # Measure candidates on the same connection before writing (D4 gate 2).
  sql_inventory > "$WORK_DIR/inventory.sql"
  if ! INV_OUT="$(psql_run "$WORK_DIR/inventory.sql" 2> "$WORK_DIR/inv.err")"; then
    sed -n '1,10p' "$WORK_DIR/inv.err" >&2
    die 2 "DB_UNREACHABLE:${ENV_NAME}:inventory query failed (see stderr)"
  fi
  LIVE_USERS="$(printf '%s\n' "$INV_OUT" | sed -n 's/^INV_CANDIDATE_USERS=//p')"
  LIVE_USERS="${LIVE_USERS:-0}"
  if [ "$LIVE_USERS" != "$CONFIRM_CANDIDATES" ]; then
    printf '%s\n' "$prov"
    emit "ENV=$ENV_NAME"
    emit "MODE=apply"
    emit "DB=${DSN:-$DB_NAME}"
    emit "GATE_CONFIRM_MISMATCH=1"
    emit "LIVE_CANDIDATES=$LIVE_USERS"
    emit "DB_WRITES=0"
    printf 'RESULT: FAIL\n'
    echo "ERROR:--confirm-candidates=$CONFIRM_CANDIDATES does not match live candidates=$LIVE_USERS" >&2
    exit 3
  fi

  BATCH="$(uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid)"
  sql_apply > "$WORK_DIR/apply.sql"
  if ! APPLY_OUT="$(psql_run "$WORK_DIR/apply.sql" -v "batch_id=$BATCH" 2> "$WORK_DIR/apply.err")"; then
    sed -n '1,20p' "$WORK_DIR/apply.err" >&2
    printf '%s\n' "$prov"
    emit "ENV=$ENV_NAME"
    emit "MODE=apply"
    emit "BATCH_ID=$BATCH"
    emit "DB_WRITES=0"
    printf 'RESULT: FAIL\n'
    echo "ERROR:apply transaction rolled back (single transaction, nothing written)" >&2
    exit 4
  fi
  INSERTED="$(printf '%s\n' "$APPLY_OUT" | sed -n 's/^APPLY_INSERTED=//p' | head -n 1)"
  INSERTED="${INSERTED:-0}"

  printf '%s\n' "$prov"
  emit "ENV=$ENV_NAME"
  emit "MODE=apply"
  emit "DB=${DSN:-$DB_NAME}"
  emit "BATCH_ID=$BATCH"
  emit "CANDIDATES=$LIVE_USERS"
  emit "INSERTED=$INSERTED"
  emit "APPLY_INSERTED=$INSERTED"
  emit "DB_WRITES=$INSERTED"
  emit "APPLY_DB_WRITES=$INSERTED"
  printf 'RESULT: PASS\n'
  exit 0
fi

die 2 "unreachable mode: $MODE"
