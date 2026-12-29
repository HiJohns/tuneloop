#!/usr/bin/env bash
# =============================================================================
# scripts/audit-cleanup-3811.sh — read-only audit for #3811 preprod cleanup
#
# Modes:
#   --fixture FILE   audit an offline pipe-delimited snapshot (no DB access)
#   --live           run read-only SELECT queries on prerelease databases
#                    via ssh ${OPENCODE_OPS_SSH_HOST:-cadenza}
#   --expect-clean   require the two target records and QA residuals gone
#
# The script never writes to any database. Live sessions begin with
# `SET default_transaction_read_only = on;` and only run SELECTs.
#
# Output tokens (numeric, reconciled by scripts/verify-3811.sh):
#   AUDIT_TARGET_LOCAL_ROWS / AUDIT_TARGET_LOCAL_MATCH
#   AUDIT_TARGET_IAM_ROWS / AUDIT_TARGET_IAM_MATCH
#   AUDIT_LOCAL_QA_ROWS / AUDIT_IAM_QA_ROWS / AUDIT_EXTRA_QA_ROWS
#   AUDIT_LOCAL_USER_MATCH / AUDIT_IAM_OTHER_REL_ROWS
#   AUDIT_DB_WRITES=0 / RESULT: PASS|FAIL
# Exit: 0 PASS, 1 audit failure, 2 usage/infra/invalid snapshot.
# =============================================================================
set -uo pipefail

TARGET_MERCHANT="03bbbf3f-1670-4a27-9952-434e67337d69"
TARGET_TENANT="435f0c60-25d5-4428-af43-af97c5b15c13"
TARGET_ORG="435f0c60-25d5-4428-af43-af97c5b15c13"
TARGET_LOCAL_USER_ID="3332ac1f-0f8d-4a38-87f3-7ae695833010"
TARGET_IAM_SUB="22bfb6d9-9365-46bd-9660-c036f229ce0e"
TARGET_EMAIL="linwx1978@163.com"
TARGET_LOCAL_MM_ID="874c1c6a-238f-426e-96ac-ce62a47b7a00"
TARGET_IAM_REL_ID="49b75fed-0484-421a-845e-52ae5185a798"

FIXTURE=""
LIVE=0
EXPECT_CLEAN=0

usage() {
  sed -n '2,22p' "$0" >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --fixture) FIXTURE="${2:-}"; [ -n "$FIXTURE" ] || usage; shift 2 ;;
    --fixture=*) FIXTURE="${1#--fixture=}"; shift ;;
    --live) LIVE=1; shift ;;
    --expect-clean) EXPECT_CLEAN=1; shift ;;
    -h|--help) usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "$LIVE" = "1" ] && [ -n "$FIXTURE" ]; then
  echo "ERROR: choose either --fixture or --live" >&2
  exit 2
fi
if [ "$LIVE" = "0" ] && [ -z "$FIXTURE" ]; then
  echo "ERROR: one of --fixture FILE or --live is required" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
mkdir -p "$REPO_ROOT/tmp" || exit 2
ROWS_FILE="$(mktemp "$REPO_ROOT/tmp/audit-cleanup-3811.XXXXXX")" || exit 2
trap 'rm -f "$ROWS_FILE"' EXIT

MODE="fixture"
if [ "$LIVE" = "1" ]; then
  MODE="live"
  SSH_HOST="${OPENCODE_OPS_SSH_HOST:-cadenza}"
  ERR_FILE="$(mktemp "$REPO_ROOT/tmp/audit-cleanup-3811-err.XXXXXX")" || exit 2
  trap 'rm -f "$ROWS_FILE" "$ERR_FILE"' EXIT
  ssh -o BatchMode=yes -o ConnectTimeout=20 "$SSH_HOST" 'bash -s' > "$ROWS_FILE" 2> "$ERR_FILE" <<REMOTE
set -uo pipefail
container="\$(docker ps -qf name=tuneloop-postgres | head -1)"
if [ -z "\$container" ]; then
  echo "ERROR: prerelease postgres container not found" >&2
  exit 2
fi
docker exec "\$container" psql -U tuneloop_user -d tuneloop_pre_snapshot -X -q -A -t -F '|' -v ON_ERROR_STOP=1 \\
  -c "SET default_transaction_read_only = on;" \\
  -c "SELECT 'LOCAL', id, merchant_id, tenant_id, user_id, role, status FROM merchant_members WHERE id = '${TARGET_LOCAL_MM_ID}' OR (merchant_id = '${TARGET_MERCHANT}' AND (user_id = '${TARGET_IAM_SUB}' OR user_id = '${TARGET_LOCAL_USER_ID}'));" \\
  -c "SELECT 'USER', id, iam_sub, email, status FROM users WHERE id = '${TARGET_LOCAL_USER_ID}' OR iam_sub = '${TARGET_IAM_SUB}';" || exit 2
docker exec "\$container" psql -U beaconiam_user -d beaconiam_pre_snapshot -X -q -A -t -F '|' -v ON_ERROR_STOP=1 \\
  -c "SET default_transaction_read_only = on;" \\
  -c "SELECT 'IAM', id, user_id, org_id, role, COALESCE(replace(functional_roles::text, '|', ','), ''), CASE WHEN is_active THEN 'true' ELSE 'false' END FROM user_org_relations WHERE id = '${TARGET_IAM_REL_ID}' OR user_id = '${TARGET_IAM_SUB}';" || exit 2
REMOTE
  live_rc=$?
  if [ "$live_rc" != "0" ]; then
    echo "ERROR: live read-only audit failed via ssh $SSH_HOST (exit=$live_rc)" >&2
    sed -n '1,10p' "$ERR_FILE" >&2 || true
    exit 2
  fi
else
  [ -f "$FIXTURE" ] || { echo "ERROR: fixture not found: $FIXTURE" >&2; exit 2; }
  cp "$FIXTURE" "$ROWS_FILE" || exit 2
fi

local_rows=0
local_match=0
iam_rows=0
iam_match=0
local_qa_rows=0
iam_qa_rows=0
extra_qa_rows=0
local_user_match=0
iam_other_rel_rows=0
data_lines=0

lower() { printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]'; }
is_true() {
  case "$(lower "${1:-}")" in
    1|t|true|yes) return 0 ;;
    *) return 1 ;;
  esac
}

while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"
  [ -n "$line" ] || continue
  case "$line" in '#'*) continue ;; esac
  data_lines=$((data_lines + 1))
  IFS='|' read -r -a f <<< "$line"
  kind="${f[0]:-}"
  case "$kind" in
    LOCAL)
      if [ "${#f[@]}" -ne 7 ]; then
        echo "ERROR: malformed LOCAL row (expected 7 fields, got ${#f[@]})" >&2
        exit 2
      fi
      id="${f[1]}"; merchant_id="${f[2]}"; tenant_id="${f[3]}"; user_id="${f[4]}"; role="$(lower "${f[5]}")"; status="$(lower "${f[6]}")"
      if [ "$id" = "$TARGET_LOCAL_MM_ID" ]; then
        local_rows=$((local_rows + 1))
        if [ "$merchant_id" = "$TARGET_MERCHANT" ] && [ "$tenant_id" = "$TARGET_TENANT" ] && \
           [ "$user_id" = "$TARGET_IAM_SUB" ] && [ "$role" = "merchant_admin" ] && [ "$status" = "active" ]; then
          local_match=$((local_match + 1))
        fi
      fi
      if [ "$merchant_id" = "$TARGET_MERCHANT" ] && { [ "$user_id" = "$TARGET_IAM_SUB" ] || [ "$user_id" = "$TARGET_LOCAL_USER_ID" ]; }; then
        local_qa_rows=$((local_qa_rows + 1))
        if ! { [ "$id" = "$TARGET_LOCAL_MM_ID" ] && [ "$tenant_id" = "$TARGET_TENANT" ] && \
               [ "$user_id" = "$TARGET_IAM_SUB" ] && [ "$role" = "merchant_admin" ] && [ "$status" = "active" ]; }; then
          extra_qa_rows=$((extra_qa_rows + 1))
        fi
      fi
      ;;
    IAM)
      if [ "${#f[@]}" -ne 7 ]; then
        echo "ERROR: malformed IAM row (expected 7 fields, got ${#f[@]})" >&2
        exit 2
      fi
      id="${f[1]}"; user_id="${f[2]}"; org_id="${f[3]}"; role="$(lower "${f[4]}")"; active="${f[6]}"
      if [ "$id" = "$TARGET_IAM_REL_ID" ]; then
        iam_rows=$((iam_rows + 1))
        if [ "$user_id" = "$TARGET_IAM_SUB" ] && [ "$org_id" = "$TARGET_ORG" ] && \
           [ "$role" = "admin" ] && is_true "$active"; then
          iam_match=$((iam_match + 1))
        fi
      fi
      if [ "$org_id" = "$TARGET_ORG" ] && [ "$user_id" = "$TARGET_IAM_SUB" ]; then
        iam_qa_rows=$((iam_qa_rows + 1))
        if ! { [ "$id" = "$TARGET_IAM_REL_ID" ] && [ "$role" = "admin" ] && is_true "$active"; }; then
          extra_qa_rows=$((extra_qa_rows + 1))
        fi
      fi
      if [ "$user_id" = "$TARGET_IAM_SUB" ] && [ "$id" != "$TARGET_IAM_REL_ID" ] && [ "$org_id" != "$TARGET_ORG" ]; then
        iam_other_rel_rows=$((iam_other_rel_rows + 1))
      fi
      ;;
    USER)
      if [ "${#f[@]}" -ne 5 ]; then
        echo "ERROR: malformed USER row (expected 5 fields, got ${#f[@]})" >&2
        exit 2
      fi
      id="${f[1]}"; iam_sub="${f[2]}"; email="$(lower "${f[3]}")"
      if [ "$id" = "$TARGET_LOCAL_USER_ID" ] && [ "$iam_sub" = "$TARGET_IAM_SUB" ] && \
         [ "$email" = "$(lower "$TARGET_EMAIL")" ]; then
        local_user_match=$((local_user_match + 1))
      fi
      ;;
    *)
      echo "ERROR: unknown fixture row prefix: $kind" >&2
      exit 2
      ;;
  esac
done < "$ROWS_FILE"

if [ "$data_lines" -eq 0 ]; then
  echo "ERROR: empty audit snapshot" >&2
  exit 2
fi

passed=1
if [ "$local_rows" -gt 1 ] || [ "$local_rows" -ne "$local_match" ]; then
  passed=0
fi
if [ "$iam_rows" -gt 1 ] || [ "$iam_rows" -ne "$iam_match" ]; then
  passed=0
fi
if [ "$extra_qa_rows" -ne 0 ] || [ "$local_user_match" -ne 1 ]; then
  passed=0
fi
if [ "$EXPECT_CLEAN" = "1" ]; then
  if [ "$local_rows" -ne 0 ] || [ "$iam_rows" -ne 0 ] || \
     [ "$local_qa_rows" -ne 0 ] || [ "$iam_qa_rows" -ne 0 ]; then
    passed=0
  fi
fi

printf 'AUDIT_MODE=%s\n' "$MODE"
printf 'AUDIT_TARGET_LOCAL_ROWS=%s\n' "$local_rows"
printf 'AUDIT_TARGET_LOCAL_MATCH=%s\n' "$local_match"
printf 'AUDIT_TARGET_IAM_ROWS=%s\n' "$iam_rows"
printf 'AUDIT_TARGET_IAM_MATCH=%s\n' "$iam_match"
printf 'AUDIT_LOCAL_QA_ROWS=%s\n' "$local_qa_rows"
printf 'AUDIT_IAM_QA_ROWS=%s\n' "$iam_qa_rows"
printf 'AUDIT_EXTRA_QA_ROWS=%s\n' "$extra_qa_rows"
printf 'AUDIT_LOCAL_USER_MATCH=%s\n' "$local_user_match"
printf 'AUDIT_IAM_OTHER_REL_ROWS=%s\n' "$iam_other_rel_rows"
printf 'AUDIT_DB_WRITES=0\n'
if [ "$passed" = "1" ]; then
  printf 'RESULT: PASS\n'
  exit 0
fi
printf 'RESULT: FAIL\n'
exit 1
