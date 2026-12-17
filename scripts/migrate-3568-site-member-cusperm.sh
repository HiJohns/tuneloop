#!/usr/bin/env bash
# =============================================================================
# scripts/migrate-3568-site-member-cusperm.sh
#
# #3568: clear bit 3 (instrument:delete, mask 1<<3 = 8) from stale IAM
# user-organization relation cus_perm snapshots of site_member / merchant_staff
# accounts. Other bits are preserved (new = old & ~8). Role templates are synced
# at startup separately; this script only cleans pre-existing relation snapshots.
#
# Usage:
#   ./scripts/migrate-3568-site-member-cusperm.sh                 # dry-run plan
#   ./scripts/migrate-3568-site-member-cusperm.sh --fixture FILE|- # offline dry-run
#   ./scripts/migrate-3568-site-member-cusperm.sh --yes --confirm-rows N
#
# Fixture rows: uid|email|cus_perm (non-whitespace separator; empty email kept).
# Malformed rows (fields != 3, empty uid, non-numeric cus_perm) → BAD_ROW=1 and
# exit 3 with zero writes. --fixture is dry-run only and cannot be combined with
# --yes. --yes requires --confirm-rows exactly equal to PLAN_UPDATES (exit 2
# otherwise, APPLY_CONFIRM_MISMATCH=1, zero writes).
#
# Live mode requires (env or scripts/.env):
#   BEACONIAM_INTERNAL_URL, IAM_CLIENT_ID, IAM_CLIENT_SECRET (or IAM_SECRET),
#   IAM_NAMESPACE, IAM_ORG_ID (target organization / merchant root org id).
# This script is NEVER run automatically by deploy/startup; production IAM
# writes require explicit Owner approval.
#
# Machine-readable keys: ACTION=UPDATE|SKIP, PLAN_UPDATES, SKIPPED, BAD_ROW,
#   ROW_FIELDS, BAD_PERM, MIGRATE_INVALID, APPLY_READY, APPLY_CONFIRM_MISMATCH,
#   DB_WRITES, RESULT: PASS|FAIL.
# Exit codes: 0 success, 1 runtime/I/O failure, 2 bad args/confirm mismatch,
#   3 malformed input rows.
# =============================================================================
set -uo pipefail

DRY_RUN=true
FIXTURE=""
CONFIRM_ROWS=""
APPLY_REQUESTED=false

usage() {
  awk '/^# Usage:/{f=1} /^# Machine-readable/{f=0} f{sub(/^# ?/,"");print}' "$0"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) DRY_RUN=false; APPLY_REQUESTED=true; shift ;;
    --fixture) FIXTURE="${2:-}"; shift 2 || { echo "ERROR: --fixture requires a path or -"; echo "RESULT: FAIL"; exit 2; } ;;
    --confirm-rows) CONFIRM_ROWS="${2:-}"; shift 2 || { echo "ERROR: --confirm-rows requires a number"; echo "RESULT: FAIL"; exit 2; } ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1"; usage; echo "RESULT: FAIL"; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

cleanup_scratch() {
  [[ -n "${PLAN_FILE:-}" ]] && rm -f "$PLAN_FILE"
}

# --- argument gates ---------------------------------------------------------
if [[ -n "$FIXTURE" && "$APPLY_REQUESTED" = true ]]; then
  echo "ERROR: --fixture is dry-run only and cannot be combined with --yes"
  echo "DB_WRITES=0"
  echo "RESULT: FAIL"
  exit 2
fi
if [[ "$APPLY_REQUESTED" = true ]]; then
  if [[ -z "$CONFIRM_ROWS" ]]; then
    echo "APPLY_CONFIRM_MISMATCH=1"
    echo "ERROR: --yes requires --confirm-rows <n> (the number printed as PLAN_UPDATES)"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 2
  fi
  if ! [[ "$CONFIRM_ROWS" =~ ^[0-9]+$ ]]; then
    echo "APPLY_CONFIRM_MISMATCH=1"
    echo "ERROR: --confirm-rows must be a non-negative integer"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 2
  fi
fi
if [[ -n "$CONFIRM_ROWS" && ! "$CONFIRM_ROWS" =~ ^[0-9]+$ ]]; then
  echo "APPLY_CONFIRM_MISMATCH=1"
  echo "ERROR: --confirm-rows must be a non-negative integer"
  echo "DB_WRITES=0"
  echo "RESULT: FAIL"
  exit 2
fi
if [[ -n "$FIXTURE" ]]; then
  DRY_RUN=true
fi

if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

IAM_URL="${BEACONIAM_INTERNAL_URL:-http://localhost:5561}"
CLIENT_ID="${IAM_CLIENT_ID:-tuneloop}"
CLIENT_SECRET="${IAM_CLIENT_SECRET:-${IAM_SECRET:-}}"
NAMESPACE="${IAM_NAMESPACE:-tuneloop}"
ORG_ID="${IAM_ORG_ID:-}"
DELETE_MASK=8

echo "============================================"
echo "  #3568 site_member cus_perm migration"
echo "============================================"
echo "Mode:        $([[ "$DRY_RUN" = true ]] && echo 'DRY RUN (no changes)' || echo 'LIVE')"
echo "Bit to clear: 3 (instrument:delete, mask $DELETE_MASK)"
echo "Preserve:    new_perm = old_perm & ~$DELETE_MASK"
echo "============================================"

ROWS=""
if [[ -n "$FIXTURE" ]]; then
  if [[ "$FIXTURE" = "-" ]]; then
    ROWS="$(cat)"
  else
    if [[ ! -f "$FIXTURE" ]]; then
      echo "ERROR: fixture not found: $FIXTURE"
      echo "DB_WRITES=0"
      echo "RESULT: FAIL"
      exit 2
    fi
    ROWS="$(cat "$FIXTURE")"
  fi
else
  if [[ -z "$CLIENT_SECRET" ]]; then
    echo "ERROR: IAM_CLIENT_SECRET (or IAM_SECRET) is required in live mode"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  fi
  if [[ -z "$ORG_ID" ]]; then
    echo "ERROR: IAM_ORG_ID is required in live mode (target merchant/site organization id)"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  fi
  TOKEN_RESP=$(curl -sf -X POST "$IAM_URL/api/v1/auth/token" \
    -H 'Content-Type: application/json' \
    -d "{\"grant_type\":\"client_credentials\",\"client_id\":\"$CLIENT_ID\",\"client_secret\":\"$CLIENT_SECRET\"}" 2>&1) || {
    echo "ERROR: Failed to get IAM client token: $TOKEN_RESP"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  }
  TOKEN=$(printf '%s' "$TOKEN_RESP" | python3 -c "import sys,json; print(json.load(sys.stdin).get('access_token',''))" 2>/dev/null)
  if [[ -z "$TOKEN" ]]; then
    echo "ERROR: no access_token in IAM response"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  fi
  USERS_RESP=$(curl -sf "$IAM_URL/api/v1/organizations/$ORG_ID/users" \
    -H "Authorization: Bearer $TOKEN" 2>&1) || {
    echo "ERROR: Failed to list organization users: $USERS_RESP"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  }
  ROWS=$(printf '%s' "$USERS_RESP" | python3 -c "
import sys, json
data = json.load(sys.stdin)
users = data.get('users', data.get('data', []))
if isinstance(users, dict):
    users = users.get('users', users.get('data', []))
for u in users:
    role = str(u.get('role_template', u.get('role', ''))).lower()
    roles = u.get('roles') or u.get('functional_roles') or []
    blob = role + ' ' + ' '.join(str(r).lower() for r in roles)
    if 'site_member' not in blob and 'merchant_staff' not in blob:
        continue
    uid = u.get('id', u.get('user_id', ''))
    email = u.get('email', '')
    cus_perm = u.get('cus_perm', 0)
    print(f'{uid}|{email}|{cus_perm}')
" 2>/dev/null) || {
    echo "ERROR: failed to parse IAM user list"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  }
fi

# --- parse + validate (fail-fast, exit 3 on malformed input) ----------------
mkdir -p "$PROJECT_ROOT/tmp"
PLAN_FILE="$(mktemp "$PROJECT_ROOT/tmp/migrate-3568-plan.XXXXXX")"
trap cleanup_scratch EXIT

BAD_ROW=0
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  ROW_FIELDS=$(printf '%s' "$line" | awk -F'|' '{print NF}')
  if [[ "$ROW_FIELDS" != "3" ]]; then
    echo "BAD_ROW=1"
    echo "ROW_FIELDS=$ROW_FIELDS"
    echo "ERROR: expected 3 fields (uid|email|cus_perm), got $ROW_FIELDS: $line"
    BAD_ROW=1
    continue
  fi
  IFS='|' read -r uid email cus_perm <<< "$line"
  if [[ -z "$uid" ]]; then
    echo "BAD_ROW=1"
    echo "ERROR: empty uid in row: $line"
    BAD_ROW=1
    continue
  fi
  if ! [[ "${cus_perm:-}" =~ ^[0-9]+$ ]]; then
    echo "BAD_ROW=1"
    echo "BAD_PERM=${cus_perm:-}"
    echo "ERROR: cus_perm must be a non-negative integer (got '${cus_perm:-}'): $line"
    BAD_ROW=1
    continue
  fi
  printf '%s|%s|%s\n' "$uid" "$email" "$cus_perm" >> "$PLAN_FILE"
done <<< "$ROWS"

if [[ "$BAD_ROW" = "1" ]]; then
  echo "MIGRATE_INVALID=1"
  echo "DB_WRITES=0"
  echo "ERROR: aborting migration because of malformed input (no changes were made)"
  echo "RESULT: FAIL"
  exit 3
fi
echo "BAD_ROW=0"
echo "MIGRATE_INVALID=0"

# --- plan -------------------------------------------------------------------
UPDATED=0
SKIPPED=0
while IFS='|' read -r uid email cus_perm; do
  [[ -z "$uid" ]] && continue
  CURRENT_PERM=$((cus_perm))
  NEW_PERM=$(( CURRENT_PERM & ~DELETE_MASK ))
  if [[ "$CURRENT_PERM" = "$NEW_PERM" ]]; then
    echo "ACTION=SKIP uid=$uid email=$email old_perm=$CURRENT_PERM"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi
  echo "ACTION=UPDATE uid=$uid email=$email old_perm=$CURRENT_PERM new_perm=$NEW_PERM"
  UPDATED=$((UPDATED + 1))
done < "$PLAN_FILE"

echo "PLAN_UPDATES=$UPDATED"
echo "SKIPPED=$SKIPPED"

if [[ -n "$CONFIRM_ROWS" && "$CONFIRM_ROWS" != "$UPDATED" ]]; then
  echo "APPLY_CONFIRM_MISMATCH=1"
  echo "ERROR: --confirm-rows=$CONFIRM_ROWS does not match PLAN_UPDATES=$UPDATED"
  echo "DB_WRITES=0"
  echo "RESULT: FAIL"
  exit 2
fi
if [[ -n "$CONFIRM_ROWS" ]]; then
  echo "APPLY_READY=1"
fi

if [[ "$DRY_RUN" = true ]]; then
  echo "DB_WRITES=0"
  echo "DRY RUN — no changes were made (updates=$UPDATED skipped=$SKIPPED)"
  [[ -z "$FIXTURE" ]] && echo "Re-run with: $0 --yes --confirm-rows $UPDATED"
  echo "RESULT: PASS"
  exit 0
fi

DB_WRITES=0
DB_FAILURES=0
while IFS='|' read -r uid email cus_perm; do
  [[ -z "$uid" ]] && continue
  CURRENT_PERM=$((cus_perm))
  NEW_PERM=$(( CURRENT_PERM & ~DELETE_MASK ))
  [[ "$CURRENT_PERM" = "$NEW_PERM" ]] && continue
  RESP=$(curl -sf -X PUT "$IAM_URL/api/v1/organizations/$ORG_ID/users/$uid/customer-permissions" \
    -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' \
    -d "{\"raw_bits\":true,\"cus_perm\":$NEW_PERM}" 2>&1) || {
    echo "ERROR: failed to update $email ($uid): $RESP"
    DB_FAILURES=$((DB_FAILURES + 1))
    continue
  }
  echo "OK uid=$uid email=$email new_perm=$NEW_PERM"
  DB_WRITES=$((DB_WRITES + 1))
done < "$PLAN_FILE"

echo "DB_WRITES=$DB_WRITES"
if [[ "$DB_FAILURES" -gt 0 ]]; then
  echo "DB_FAILURES=$DB_FAILURES"
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
