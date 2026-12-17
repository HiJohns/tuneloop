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
# Live discovery reads GET /api/v1/organizations/:id/users and GET
# /api/v1/users/:id (organizations[].functional_roles/cus_perm/cus_perm_ext).
# It is fail-closed: when the IAM API cannot supply the relation-level
# cus_perm/cus_perm_ext fields (current beaconiam GetUser has no cus_perm, and
# PUT .../customer-permissions writes user_permission_overrides — not the
# relation snapshot), the script prints API_CONTRACT_MISSING / RESULT: FAIL
# with exit 1 and zero writes instead of reporting a silent no-op PASS.
# Live --yes is likewise refused (API_CONTRACT_UNSUPPORTED=
# relation_cus_perm_write) until IAM exposes a relation-level write API.
# This script is NEVER run automatically by deploy/startup; production IAM
# writes require explicit Owner approval.
#
# Machine-readable keys: ACTION=UPDATE|SKIP, PLAN_UPDATES, SKIPPED, BAD_ROW,
#   ROW_FIELDS, BAD_PERM, MIGRATE_INVALID, APPLY_READY, APPLY_CONFIRM_MISMATCH,
#   API_CONTRACT_MISSING, API_CONTRACT_UNSUPPORTED, DB_WRITES,
#   RESULT: PASS|FAIL.
# Exit codes: 0 success, 1 runtime/I/O/API-contract failure, 2 bad args/confirm
#   mismatch, 3 malformed input rows.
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
  [[ -n "${LIVE_ROWS_FILE:-}" ]] && rm -f "$LIVE_ROWS_FILE"
  [[ -n "${LIVE_EXT_FILE:-}" ]] && rm -f "$LIVE_EXT_FILE"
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

live_fail() {
  echo "ERROR: $*"
  echo "DB_WRITES=0"
  echo "RESULT: FAIL"
  exit 1
}

# Live apply is fail-closed: beaconiam has no relation-level cus_perm write API
# (PUT /organizations/:id/users/:uid/customer-permissions writes a
# user_permission_overrides row, which cannot clear an existing relation bit).
if [[ -z "$FIXTURE" && "$APPLY_REQUESTED" = true ]]; then
  echo "API_CONTRACT_UNSUPPORTED=relation_cus_perm_write"
  live_fail "current IAM API cannot write relation-level cus_perm/cus_perm_ext; refusing to write an override row that cannot clear the relation snapshot"
fi

mkdir -p "$PROJECT_ROOT/tmp"
PLAN_FILE="$(mktemp "$PROJECT_ROOT/tmp/migrate-3568-plan.XXXXXX")"
trap cleanup_scratch EXIT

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
    live_fail "IAM_CLIENT_SECRET (or IAM_SECRET) is required in live mode"
  fi
  if [[ -z "$ORG_ID" ]]; then
    live_fail "IAM_ORG_ID is required in live mode (target merchant/site organization id)"
  fi
  TOKEN_RESP=$(curl -sf -X POST "$IAM_URL/api/v1/auth/token" \
    -H 'Content-Type: application/json' \
    -d "{\"grant_type\":\"client_credentials\",\"client_id\":\"$CLIENT_ID\",\"client_secret\":\"$CLIENT_SECRET\"}" 2>&1) || \
    live_fail "Failed to get IAM client token: $TOKEN_RESP"
  TOKEN=$(printf '%s' "$TOKEN_RESP" | python3 -c "import sys,json; print(json.load(sys.stdin).get('access_token',''))" 2>/dev/null) || \
    live_fail "no access_token in IAM response"
  if [[ -z "$TOKEN" ]]; then
    live_fail "no access_token in IAM response"
  fi
  USERS_RESP=$(curl -sf "$IAM_URL/api/v1/organizations/$ORG_ID/users" \
    -H "Authorization: Bearer $TOKEN" 2>&1) || \
    live_fail "Failed to list organization users: $USERS_RESP"
  USER_IDS=$(printf '%s' "$USERS_RESP" | python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception as exc:
    print("ERROR:invalid JSON in organization users response: %s" % exc)
    sys.exit(1)
users = data.get("users") if isinstance(data, dict) else None
if not isinstance(users, list):
    print("ERROR:organization users response missing users list")
    sys.exit(1)
for u in users:
    if not isinstance(u, dict):
        print("ERROR:malformed user row")
        sys.exit(1)
    uid = u.get("user_id") or u.get("id")
    if not uid:
        print("ERROR:user row missing user_id")
        sys.exit(1)
    print(uid)
') || live_fail "failed to parse IAM user list: $USER_IDS"

  LIVE_ROWS_FILE="$(mktemp "$PROJECT_ROOT/tmp/migrate-3568-live-rows.XXXXXX")"
  LIVE_EXT_FILE="$(mktemp "$PROJECT_ROOT/tmp/migrate-3568-live-ext.XXXXXX")"
  API_MISSING=""
  while IFS= read -r uid; do
    [[ -z "$uid" ]] && continue
    USER_RESP=$(curl -sf "$IAM_URL/api/v1/users/$uid" \
      -H "Authorization: Bearer $TOKEN" 2>&1) || \
      live_fail "Failed to fetch IAM user detail for $uid: $USER_RESP"
    USER_PARSE=$(printf '%s' "$USER_RESP" | python3 -c '
import json, sys
org_id, uid = sys.argv[1], sys.argv[2]
try:
    data = json.load(sys.stdin)
except Exception as exc:
    print("PARSE_ERROR=invalid JSON: %s" % exc)
    sys.exit(0)
user = data.get("user") or {}
email = user.get("email", "")
orgs = data.get("organizations")
if not isinstance(orgs, list):
    print("CONTRACT_MISSING=organizations")
    sys.exit(0)
membership = None
for o in orgs:
    if isinstance(o, dict) and str(o.get("id", o.get("org_id", ""))) == str(org_id):
        membership = o
        break
if membership is None:
    print("CONTRACT_MISSING=membership(org_id=%s)" % org_id)
    sys.exit(0)
missing = []
if "functional_roles" not in membership:
    missing.append("organizations[].functional_roles")
    roles = []
else:
    raw = membership.get("functional_roles")
    roles = []
    if isinstance(raw, str):
        text = raw.strip()
        if text not in ("", "null"):
            try:
                parsed = json.loads(text)
                if isinstance(parsed, list):
                    roles = parsed
                else:
                    missing.append("organizations[].functional_roles(invalid)")
            except Exception:
                missing.append("organizations[].functional_roles(invalid_json)")
    elif isinstance(raw, list):
        roles = raw
    elif raw is not None:
        missing.append("organizations[].functional_roles(invalid_type)")
target = any(str(r).lower() in ("site_member", "merchant_staff") for r in roles)
if target:
    if "cus_perm" not in membership:
        missing.append("organizations[].cus_perm")
    else:
        cp = membership.get("cus_perm")
        if isinstance(cp, bool) or not isinstance(cp, int) or cp < 0:
            missing.append("organizations[].cus_perm(invalid)")
    if "cus_perm_ext" not in membership:
        missing.append("organizations[].cus_perm_ext")
if missing:
    print("CONTRACT_MISSING=" + ",".join(missing))
    sys.exit(0)
if target:
    cp = membership.get("cus_perm")
    ext = membership.get("cus_perm_ext")
    if ext is None:
        ext = ""
    if not isinstance(ext, str):
        print("CONTRACT_MISSING=organizations[].cus_perm_ext(invalid)")
        sys.exit(0)
    print("ROW|%s|%s|%d|%s" % (uid, email, cp, ext))
' "$ORG_ID" "$uid") || live_fail "failed to parse IAM user detail for $uid"
    if printf '%s\n' "$USER_PARSE" | grep -q '^PARSE_ERROR='; then
      live_fail "failed to parse IAM user detail for $uid"
    fi
    MISSING="$(printf '%s\n' "$USER_PARSE" | sed -n 's/^CONTRACT_MISSING=//p')"
    if [[ -n "$MISSING" ]]; then
      API_MISSING="${API_MISSING}${API_MISSING:+,}uid=${uid}:${MISSING}"
    fi
    ROW_LINE="$(printf '%s\n' "$USER_PARSE" | grep '^ROW|' || true)"
    if [[ -n "$ROW_LINE" ]]; then
      IFS='|' read -r _tag ruid remail rperm rext <<< "$ROW_LINE"
      printf '%s|%s|%s\n' "$ruid" "$remail" "$rperm" >> "$LIVE_ROWS_FILE"
      printf '%s|%s\n' "$ruid" "$rext" >> "$LIVE_EXT_FILE"
    fi
  done <<< "$USER_IDS"

  if [[ -n "$API_MISSING" ]]; then
    echo "API_CONTRACT_MISSING=$API_MISSING"
    live_fail "IAM API cannot supply relation-level cus_perm/cus_perm_ext for target memberships; refusing to report a silent no-op PASS"
  fi
  ROWS="$(cat "$LIVE_ROWS_FILE")"
fi

# --- parse + validate (fail-fast, exit 3 on malformed input) ----------------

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
  if [[ -z "$FIXTURE" ]]; then
    echo "NOTE: live apply is fail-closed until IAM exposes a relation-level cus_perm/cus_perm_ext write API"
  fi
  echo "RESULT: PASS"
  exit 0
fi

echo "API_CONTRACT_UNSUPPORTED=relation_cus_perm_write"
live_fail "live apply is not supported against the current IAM API (refusing zero/override writes)"
