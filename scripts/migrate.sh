#!/bin/bash
set -euo pipefail

# migrate.sh — Migrate namespace_admin cus_perm for category:manage + attribute:manage
#
# Adds bit 18 (category:manage) and bit 19 (attribute:manage) to cus_perm
# for all namespace_admin users in IAM.
#
# >>> usage
# Usage:
#   ./migrate.sh                          # dry-run plan (no changes)
#   ./migrate.sh --yes --confirm-rows N   # apply, after confirming the row count
#   ./migrate.sh --fixture FILE|-         # offline dry-run against a fixture
#                                         # (feature: uid|email|cus_perm per line)
#
# Safety gates (#2490):
#   * records are parsed with a NON-whitespace separator (`|`) so an empty email
#     keeps its column (previously Tab-IFS collapsed it and shifted cus_perm);
#   * field count != 3, empty uid, or a non-numeric cus_perm → fail-fast (exit 3),
#     no write, no silent default to 0;
#   * `--yes` requires `--confirm-rows N` equal to the planned update count;
#   * `--fixture` is dry-run only and mutually exclusive with `--yes`.
#
# Machine-readable keys: PLAN_UPDATES, SKIPPED, BAD_ROW, ROW_FIELDS, BAD_PERM,
#   MIGRATE_INVALID, APPLY_READY, APPLY_CONFIRM_MISMATCH, DB_WRITES,
#   RESULT: PASS|FAIL.
#
# Primary-organization resolution keys (#3185):
#   ORG_TOTAL, ORG_PAGES, ORG_FETCHED          — pagination accounting
#   ORG_LIST_TRUNCATED                         — 1 when the list could not be read in full
#   ORG_PAGINATION_ABORTED                     — 1 when ORG_PAGE_MAX pages were not enough
#   PRIMARY_ORG_COUNT, PRIMARY_ORG_ID          — 1 is required; the id is the resolved org
#   PRIMARY_ORG_NONE, PRIMARY_ORG_MULTIPLE,
#     PRIMARY_ORG_EMPTY_ID                     — explicit failure reasons (never guessed)
#   CANDIDATE_ORG id=<id> name=<name> is_primary=<true|false>
#
# Exit codes: 0 = success, 1 = runtime/resolution failure (token, namespace,
#   organization list or primary resolution), 2 = bad arguments / confirm
#   mismatch, 3 = malformed input rows. Resolution failures never write.
#
# Env vars (or reads from .env in same directory):
#   BEACONIAM_INTERNAL_URL  — IAM internal URL (default: http://localhost:5561)
#   IAM_CLIENT_ID           — IAM client ID (default: tuneloop)
#   IAM_CLIENT_SECRET       — IAM client secret (also reads IAM_SECRET alias)
#   IAM_NAMESPACE           — IAM namespace (default: tuneloop)
# <<< usage

DRY_RUN=true
FIXTURE=""
CONFIRM_ROWS=""
APPLY_REQUESTED=false

usage() {
  # Marker-based so the help text stays correct when the header grows.
  awk '/^# >>> usage$/{f=1;next} /^# <<< usage$/{f=0} f{sub(/^# ?/,"");print}' "$0"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) DRY_RUN=false; APPLY_REQUESTED=true; shift ;;
    --fixture) FIXTURE="${2:-}"; shift 2 || { echo "ERROR: --fixture requires a path or -"; exit 2; } ;;
    --confirm-rows) CONFIRM_ROWS="${2:-}"; shift 2 || { echo "ERROR: --confirm-rows requires a number"; echo "RESULT: FAIL"; exit 2; } ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1"; usage; echo "RESULT: FAIL"; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Scratch files live under the project tmp/ and are removed on exit (success or
# failure), so one trap covers both the organization accumulator (#3185) and the
# plan file (#2490).
cleanup_scratch() {
  if [[ -n "${PLAN_FILE:-}" ]]; then rm -f "$PLAN_FILE"; fi
  if [[ -n "${ORGS_FILE:-}" ]]; then rm -f "$ORGS_FILE"; fi
}

# ---------------------------------------------------------------- arg gates
if [[ -n "$FIXTURE" && "$APPLY_REQUESTED" = true ]]; then
  # D3: fixture data must never be written to a real IAM.
  echo "ERROR: --fixture is dry-run only and cannot be combined with --yes"
  echo "RESULT: FAIL"
  exit 2
fi

if [[ "$APPLY_REQUESTED" = true ]]; then
  if [[ -z "$CONFIRM_ROWS" ]]; then
    echo "APPLY_CONFIRM_MISMATCH=1"
    echo "ERROR: --yes requires --confirm-rows <n> (the number printed as PLAN_UPDATES)"
    echo "RESULT: FAIL"
    exit 2
  fi
  if ! [[ "$CONFIRM_ROWS" =~ ^[0-9]+$ ]]; then
    echo "APPLY_CONFIRM_MISMATCH=1"
    echo "ERROR: --confirm-rows must be a non-negative integer"
    echo "RESULT: FAIL"
    exit 2
  fi
fi
if [[ -n "$FIXTURE" ]]; then
  # Fixture mode never touches the network.
  DRY_RUN=true
fi

# Load .env if it exists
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

if [[ -z "$FIXTURE" && -z "$CLIENT_SECRET" ]]; then
  echo "ERROR: IAM_CLIENT_SECRET (or IAM_SECRET) is required (set env var or add to .env)"
  echo "RESULT: FAIL"
  exit 1
fi

# Bits for category:manage (18) and attribute:manage (19)
NEW_BITS_MASK=$(( (1 << 18) | (1 << 19) ))  # 786432

echo "============================================"
echo "  Namespace Admin cus_perm Migration"
echo "============================================"
echo "IAM URL:        $IAM_URL"
echo "Client ID:      $CLIENT_ID"
echo "Bits to set:    18 (category:manage) + 19 (attribute:manage)"
echo "Bitmask:        $NEW_BITS_MASK"
echo "Mode:           $([ "$DRY_RUN" = true ] && echo 'DRY RUN (no changes)' || echo 'LIVE')"
echo "============================================"
echo ""

if [[ -n "$FIXTURE" ]]; then
  echo "[1/4] Reading fixture (offline mode)..."
  if [[ "$FIXTURE" = "-" ]]; then
    ADMIN_USERS="$(cat)"
  else
    if [[ ! -f "$FIXTURE" ]]; then
      echo "ERROR: fixture not found: $FIXTURE"
      echo "RESULT: FAIL"
      exit 2
    fi
    ADMIN_USERS="$(cat "$FIXTURE")"
  fi
  NS_ORG_ID="fixture"
  echo "  Fixture rows: $(printf '%s\n' "$ADMIN_USERS" | grep -c . || true)"
else
  # Step 1: Get client token
  echo "[1/4] Getting IAM client token..."
  TOKEN_RESP=$(curl -sf -X POST "$IAM_URL/api/v1/auth/token" \
    -H 'Content-Type: application/json' \
    -d "{\"grant_type\":\"client_credentials\",\"client_id\":\"$CLIENT_ID\",\"client_secret\":\"$CLIENT_SECRET\"}" 2>&1) || {
    echo "ERROR: Failed to get client token from IAM"
    echo "  Response: $TOKEN_RESP"
    echo "RESULT: FAIL"
    exit 1
  }

  TOKEN=$(echo "$TOKEN_RESP" | python3 -c "import sys,json; print(json.load(sys.stdin).get('access_token',''))" 2>/dev/null)
  if [[ -z "$TOKEN" ]]; then
    echo "ERROR: No access_token in response"
    echo "  Response: $TOKEN_RESP"
    echo "RESULT: FAIL"
    exit 1
  fi
  echo "  Token acquired."

  # Step 2: Find the namespace organization
  echo ""
  echo "[2/4] Finding namespace organization..."
  NS_RESP=$(curl -sf "$IAM_URL/api/v1/namespaces/$NAMESPACE" \
    -H "Authorization: Bearer $TOKEN" 2>&1) || {
    echo "ERROR: Failed to get namespace info"
    echo "  Response: $NS_RESP"
    echo "RESULT: FAIL"
    exit 1
  }

  NS_ID=$(echo "$NS_RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('id','') or d.get('data',{}).get('id',''))" 2>/dev/null)
  if [[ -z "$NS_ID" ]]; then
    echo "ERROR: Could not extract namespace ID"
    echo "  Response: $NS_RESP"
    echo "RESULT: FAIL"
    exit 1
  fi
  echo "  Namespace ID: $NS_ID"

  # #3184 / #3185：namespace.id 不是组织 ID（beaconiam 中 namespaces / organizations
  # 分表），必须解析该命名空间的「主组织」（is_primary=true）。判定口径与后端
  # backend/services/iam_client.go 的 ResolveNamespacePrimaryOrg 一致：
  #   * is_primary 恰好 1 个且 id 非空 → 解析成功；
  #   * 0 个 / 多于 1 个 / id 为空 → 显式失败并列出候选，不猜、不回退。
  # beaconiam 的组织列表固定 ORDER BY created_at DESC（主组织最早创建 → 通常落在
  # 最后一页），所以必须按 total 翻页取全；累计不足 total 时显式失败，不静默截断。
  ORG_PAGE_SIZE=100
  ORG_PAGE_MAX=100
  ORG_PAGE=1
  ORG_TOTAL=0
  ORG_FETCHED=0
  ORG_PAGES=0
  ORG_PAGINATION_ABORTED=0
  mkdir -p "$PROJECT_ROOT/tmp"
  ORGS_FILE="$(mktemp "$PROJECT_ROOT/tmp/migrate-orgs.XXXXXX")"
  trap cleanup_scratch EXIT

  # Emits PAGE_TOTAL=/PAGE_COUNT=/PAGE_ADDED= for one page and appends the new
  # organizations (deduped by id) to the accumulator file.
  ORG_PAGE_PARSER='import json, sys
path = sys.argv[1]
try:
    d = json.load(sys.stdin)
except Exception:
    print("PARSE_ERROR=1")
    raise SystemExit(0)
if not isinstance(d, dict):
    print("PARSE_ERROR=1")
    raise SystemExit(0)
data = d.get("data") if isinstance(d.get("data"), dict) else {}
orgs = d.get("organizations")
if orgs is None:
    orgs = data.get("organizations")
if orgs is None:
    orgs = []
total = d.get("total", data.get("total", 0))
try:
    total = int(total)
except Exception:
    total = 0
seen = set()
try:
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                oid = json.loads(line).get("id", "")
            except Exception:
                continue
            seen.add(oid)
except FileNotFoundError:
    seen = set()
added = 0
with open(path, "a", encoding="utf-8") as fh:
    for o in orgs:
        if not isinstance(o, dict):
            continue
        oid = (o.get("id") or "").strip()
        if not oid or oid in seen:
            continue
        seen.add(oid)
        fh.write(json.dumps({"id": oid, "name": o.get("name", ""), "is_primary": bool(o.get("is_primary"))}) + "\n")
        added += 1
print("PAGE_TOTAL=%d" % total)
print("PAGE_COUNT=%d" % len(orgs))
print("PAGE_ADDED=%d" % added)
'

  # Decides the primary organization from the accumulated list. Never picks the
  # first of several, never falls back to a single non-primary organization.
  ORG_RESOLVE_PARSER='import json, sys
path = sys.argv[1]
recs = []
try:
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                recs.append(json.loads(line))
            except Exception:
                continue
except FileNotFoundError:
    recs = []
primaries = [r for r in recs if r.get("is_primary")]
print("PRIMARY_ORG_COUNT=%d" % len(primaries))
for r in recs:
    print("CANDIDATE_ORG id=%s name=%s is_primary=%s" % (
        r.get("id", ""),
        r.get("name", ""),
        "true" if r.get("is_primary") else "false",
    ))
if len(primaries) == 1:
    pid = (primaries[0].get("id") or "").strip()
    if pid:
        print("PRIMARY_ORG_ID=%s" % pid)
        print("STATUS=ok")
    else:
        print("STATUS=empty_id")
elif len(primaries) == 0:
    print("STATUS=none")
else:
    print("STATUS=multiple")
'

  while :; do
    if [[ "$ORG_PAGE" -gt "$ORG_PAGE_MAX" ]]; then
      ORG_PAGINATION_ABORTED=1
      break
    fi
    PAGE_RESP=$(curl -sf "$IAM_URL/api/v1/organizations?namespace_id=$NS_ID&page=$ORG_PAGE&page_size=$ORG_PAGE_SIZE" \
      -H "Authorization: Bearer $TOKEN" 2>&1) || {
      echo "ERROR: Failed to list namespace organizations (page=$ORG_PAGE)"
      echo "  Response: $PAGE_RESP"
      echo "ORG_TOTAL=$ORG_TOTAL"
      echo "ORG_PAGES=$ORG_PAGES"
      echo "ORG_FETCHED=$ORG_FETCHED"
      echo "DB_WRITES=0"
      echo "RESULT: FAIL"
      exit 1
    }
    PAGE_STATS=$(printf '%s' "$PAGE_RESP" | python3 -c "$ORG_PAGE_PARSER" "$ORGS_FILE") || PAGE_STATS="PARSE_ERROR=1"
    if printf '%s\n' "$PAGE_STATS" | grep -q '^PARSE_ERROR=1$'; then
      echo "ERROR: Could not parse namespace organization list (page=$ORG_PAGE)"
      echo "  Response: $PAGE_RESP"
      echo "ORG_TOTAL=$ORG_TOTAL"
      echo "ORG_PAGES=$ORG_PAGES"
      echo "ORG_FETCHED=$ORG_FETCHED"
      echo "DB_WRITES=0"
      echo "RESULT: FAIL"
      exit 1
    fi
    PAGE_TOTAL=$(printf '%s\n' "$PAGE_STATS" | sed -n 's/^PAGE_TOTAL=//p' | head -1)
    PAGE_COUNT=$(printf '%s\n' "$PAGE_STATS" | sed -n 's/^PAGE_COUNT=//p' | head -1)
    ORG_TOTAL="${PAGE_TOTAL:-0}"
    ORG_PAGES=$((ORG_PAGES + 1))
    ORG_FETCHED=$(grep -c . "$ORGS_FILE" 2>/dev/null || true)
    ORG_FETCHED="${ORG_FETCHED:-0}"
    if [[ "$ORG_TOTAL" -gt 0 && "$ORG_FETCHED" -ge "$ORG_TOTAL" ]]; then
      break
    fi
    if [[ "${PAGE_COUNT:-0}" -eq 0 ]]; then
      break
    fi
    ORG_PAGE=$((ORG_PAGE + 1))
  done

  echo "ORG_TOTAL=$ORG_TOTAL"
  echo "ORG_PAGES=$ORG_PAGES"
  echo "ORG_FETCHED=$ORG_FETCHED"

  if [[ "$ORG_PAGINATION_ABORTED" = "1" ]]; then
    echo "ORG_PAGINATION_ABORTED=1"
    echo "ERROR: organization list needs more than $ORG_PAGE_MAX pages (namespace=$NS_ID, fetched=$ORG_FETCHED total=$ORG_TOTAL)"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  fi
  if [[ "$ORG_TOTAL" -gt 0 && "$ORG_FETCHED" -lt "$ORG_TOTAL" ]]; then
    echo "ORG_LIST_TRUNCATED=1"
    echo "ERROR: organization list truncated (namespace=$NS_ID, fetched=$ORG_FETCHED total=$ORG_TOTAL)"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  fi

  RESOLVE_OUT=$(python3 -c "$ORG_RESOLVE_PARSER" "$ORGS_FILE") || RESOLVE_OUT=""
  PRIMARY_STATUS=$(printf '%s\n' "$RESOLVE_OUT" | sed -n 's/^STATUS=//p' | head -1)
  PRIMARY_ORG_COUNT=$(printf '%s\n' "$RESOLVE_OUT" | sed -n 's/^PRIMARY_ORG_COUNT=//p' | head -1)
  PRIMARY_ORG_ID=$(printf '%s\n' "$RESOLVE_OUT" | sed -n 's/^PRIMARY_ORG_ID=//p' | head -1)
  if [[ -z "$PRIMARY_STATUS" ]]; then
    echo "ERROR: Could not resolve namespace primary organization (namespace=$NS_ID)"
    echo "DB_WRITES=0"
    echo "RESULT: FAIL"
    exit 1
  fi
  echo "PRIMARY_ORG_COUNT=${PRIMARY_ORG_COUNT:-0}"
  printf '%s\n' "$RESOLVE_OUT" | grep '^CANDIDATE_ORG ' || true

  case "$PRIMARY_STATUS" in
    ok)
      NS_ORG_ID="$PRIMARY_ORG_ID"
      echo "PRIMARY_ORG_ID=$NS_ORG_ID"
      echo "  Namespace org ID: $NS_ORG_ID (primary)"
      ;;
    none)
      echo "PRIMARY_ORG_NONE=1"
      echo "ERROR: namespace has no is_primary organization (namespace=$NS_ID); refusing to guess"
      echo "DB_WRITES=0"
      echo "RESULT: FAIL"
      exit 1
      ;;
    multiple)
      echo "PRIMARY_ORG_MULTIPLE=1"
      echo "ERROR: namespace has ${PRIMARY_ORG_COUNT:-0} is_primary organizations (namespace=$NS_ID); expected exactly 1"
      echo "DB_WRITES=0"
      echo "RESULT: FAIL"
      exit 1
      ;;
    *)
      echo "PRIMARY_ORG_EMPTY_ID=1"
      echo "ERROR: namespace primary organization has an empty id (namespace=$NS_ID)"
      echo "DB_WRITES=0"
      echo "RESULT: FAIL"
      exit 1
      ;;
  esac

  # Step 3: List users in the namespace org and find admins
  echo ""
  echo "[3/4] Listing users in namespace org..."
  USERS_RESP=$(curl -sf "$IAM_URL/api/v1/organizations/$NS_ORG_ID/users" \
    -H "Authorization: Bearer $TOKEN" 2>&1) || {
    echo "ERROR: Failed to list org users"
    echo "  Response: $USERS_RESP"
    echo "RESULT: FAIL"
    exit 1
  }

  # Parse users with role OWNER or namespace_admin.
  # #2490: `|` separator (email may legitimately be empty for phone-only admins;
  # a Tab-IFS reader would collapse the empty column and shift cus_perm left).
  ADMIN_USERS=$(echo "$USERS_RESP" | python3 -c "
import sys, json
data = json.load(sys.stdin)
users = data.get('users', data.get('data', []))
if isinstance(users, dict):
    users = users.get('users', users.get('data', []))
for u in users:
    role = u.get('role', '').upper()
    if role in ('OWNER', 'NAMESPACE_ADMIN') or 'namespace_admin' in str(u.get('roles', [])):
        uid = u.get('id', u.get('user_id', ''))
        email = u.get('email', '')
        cus_perm = u.get('cus_perm', 0)
        print(f'{uid}|{email}|{cus_perm}')
" 2>/dev/null)

  if [[ -z "$ADMIN_USERS" ]]; then
    echo "  No namespace_admin users found. Nothing to migrate."
    echo "RESULT: PASS"
    exit 0
  fi

  echo "  Found namespace_admin users:"
  echo "  USER_ID                               EMAIL                      CUS_PERM"
  while IFS='|' read -r uid email cus_perm; do
    [[ -z "$uid" ]] && continue
    printf "  %-38s %-27s %s\n" "$uid" "$email" "$cus_perm"
  done <<< "$ADMIN_USERS"
fi

# ------------------------------------------------------- parse + validate
# Emits one normalized record per valid row; any malformed row aborts the run
# (fail-fast, exit 3) so nothing is written from a mis-parsed record.
# Scratch file lives under the project tmp/ (never a system temp dir).
mkdir -p "$PROJECT_ROOT/tmp"
PLAN_FILE="$(mktemp "$PROJECT_ROOT/tmp/migrate-plan.XXXXXX")"
trap cleanup_scratch EXIT

BAD_ROW=0
MIGRATE_INVALID=0
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  ROW_FIELDS=$(printf '%s' "$line" | awk -F'|' '{print NF}')
  if [[ "$ROW_FIELDS" != "3" ]]; then
    echo "BAD_ROW=1"
    echo "ROW_FIELDS=$ROW_FIELDS"
    echo "ERROR: expected 3 fields (uid|email|cus_perm), got $ROW_FIELDS: $line"
    BAD_ROW=1
    MIGRATE_INVALID=1
    continue
  fi
  IFS='|' read -r uid email cus_perm <<< "$line"
  if [[ -z "$uid" ]]; then
    echo "BAD_ROW=1"
    echo "ERROR: empty uid in row: $line"
    BAD_ROW=1
    MIGRATE_INVALID=1
    continue
  fi
  if ! [[ "${cus_perm:-}" =~ ^[0-9]+$ ]]; then
    echo "BAD_ROW=1"
    echo "BAD_PERM=${cus_perm:-}"
    echo "MIGRATE_INVALID=1"
    echo "ERROR: cus_perm must be a non-negative integer (got '${cus_perm:-}'): $line"
    BAD_ROW=1
    MIGRATE_INVALID=1
    continue
  fi
  printf '%s|%s|%s\n' "$uid" "$email" "$cus_perm" >> "$PLAN_FILE"
done <<< "$ADMIN_USERS"

if [[ "$BAD_ROW" = "1" ]]; then
  echo "BAD_ROW=1"
  echo "MIGRATE_INVALID=$MIGRATE_INVALID"
  echo "DB_WRITES=0"
  echo "ERROR: aborting migration because of malformed input (no changes were made)"
  echo "RESULT: FAIL"
  exit 3
fi
echo "MIGRATE_INVALID=0"

# Step 4: plan + apply
echo ""
echo "[4/4] Updating cus_perm..."

UPDATED=0
SKIPPED=0

while IFS='|' read -r uid email cus_perm; do
  [[ -z "$uid" ]] && continue
  CURRENT_PERM=$((cus_perm))
  NEW_PERM=$(( CURRENT_PERM | NEW_BITS_MASK ))

  if [[ $(( CURRENT_PERM & NEW_BITS_MASK )) -eq $NEW_BITS_MASK ]]; then
    echo "ACTION=SKIP uid=$uid email=$email old_perm=$CURRENT_PERM"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  echo "ACTION=UPDATE uid=$uid email=$email old_perm=$CURRENT_PERM new_perm=$NEW_PERM"
  UPDATED=$((UPDATED + 1))
done < "$PLAN_FILE"

echo "PLAN_UPDATES=$UPDATED"
echo "SKIPPED=$SKIPPED"

# ------------------------------------------------------ write confirmation
# D4: --confirm-rows must equal the planned update count exactly (including the
# zero-update case: a stale count must never be treated as "close enough").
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

DB_WRITES=0
if [[ "$DRY_RUN" = true ]]; then
  echo "DB_WRITES=0"
  echo ""
  echo "============================================"
  echo "  Migration plan only (dry run)"
  echo "  To update: $UPDATED  Skipped: $SKIPPED"
  echo "  (DRY RUN — no changes were made)"
  if [[ -z "$FIXTURE" ]]; then
    echo "  Re-run with: ./migrate.sh --yes --confirm-rows $UPDATED"
  fi
  echo "============================================"
  echo "RESULT: PASS"
  exit 0
fi

DB_FAILURES=0
while IFS='|' read -r uid email cus_perm; do
  [[ -z "$uid" ]] && continue
  CURRENT_PERM=$((cus_perm))
  NEW_PERM=$(( CURRENT_PERM | NEW_BITS_MASK ))
  [[ $(( CURRENT_PERM & NEW_BITS_MASK )) -eq $NEW_BITS_MASK ]] && continue

  RESP=$(curl -sf -X PUT "$IAM_URL/api/v1/organizations/$NS_ORG_ID/users/$uid/customer-permissions" \
    -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' \
    -d "{\"raw_bits\":true,\"cus_perm\":$NEW_PERM}" 2>&1) || {
    echo "    ERROR: Failed to update $email"
    echo "    Response: $RESP"
    DB_FAILURES=$((DB_FAILURES + 1))
    continue
  }
  echo "    OK — $email updated"
  DB_WRITES=$((DB_WRITES + 1))
done < "$PLAN_FILE"

echo "DB_WRITES=$DB_WRITES"
echo ""
echo "============================================"
echo "  Migration complete"
echo "  Updated: $DB_WRITES  Skipped: $SKIPPED"
if [[ "$DB_FAILURES" -gt 0 ]]; then
  echo "  Failures: $DB_FAILURES"
  echo "============================================"
  echo "RESULT: FAIL"
  exit 1
fi
echo "============================================"
echo "RESULT: PASS"
