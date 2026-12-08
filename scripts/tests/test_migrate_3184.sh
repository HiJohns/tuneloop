#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_migrate_3184.sh — offline regression fixture for the
# primary-organization resolution in scripts/migrate.sh (#3185).
#
# The fixture never touches the network, a real IAM or a database:
#   * a `curl` shadow is generated under the case tmp dir and put first in PATH;
#   * it mimics `curl -sf` (unknown path => exit 22, no body), serves the token,
#     namespace, paginated organization list and org-users responses, and logs
#     every call as `<METHOD> <PATH>` for "must not list users" assertions;
#   * the script under test is copied to `<case>/scripts/migrate.sh`, so its
#     SCRIPT_DIR/PROJECT_ROOT point inside the case dir and a repo `.env` can
#     never override the test environment.
#
# Cases:
#   g1        two is_primary organizations => exit 1, PRIMARY_ORG_MULTIPLE=1,
#             candidates listed, no org-users request, no write
#   g2        total=250 with the primary org on page 3 => resolves it
#             (+ truncated-page and page-cap sub-fixtures fail explicitly)
#   g3        exactly one organization, not primary => exit 1, no fallback
#   redgreen  pre-#3184 / #3184 / fixed script on the same fixtures
#   suite2490 scripts/tests/test_migrate_2490.sh must stay green
#
# Usage:
#   bash scripts/tests/test_migrate_3184.sh [--case g1|g2|g3|redgreen|suite2490]
#                                           [--out FILE] [--migrate PATH]
#   (default: all cases)
#
# Exit codes: 0 = every assertion passed, 1 = at least one assertion failed,
#             2 = bad arguments / git reference unavailable.
# =============================================================================
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIGRATE="$REPO_ROOT/scripts/migrate.sh"
CASE="all"
OUT=""

# Git references used by the red/green case (overridable for re-baselining).
RED_PRE3184_REF="${RED_PRE3184_REF:-6a9e96e4b^}"   # before #3184
RED_POST3184_REF="${RED_POST3184_REF:-6a9e96e4b}"  # #3184 merged, #3185 not yet

while [[ $# -gt 0 ]]; do
  case "$1" in
    --case) CASE="${2:-}"; shift 2 || { echo "ERROR: --case requires a value"; exit 2; } ;;
    --out) OUT="${2:-}"; shift 2 || { echo "ERROR: --out requires a path"; exit 2; } ;;
    --migrate) MIGRATE="${2:-}"; shift 2 || { echo "ERROR: --migrate requires a path"; exit 2; } ;;
    -h|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "ERROR: unknown argument: $1"; exit 2 ;;
  esac
done

case "$CASE" in
  all|g1|g2|g3|redgreen|suite2490) ;;
  *) echo "ERROR: unknown case: $CASE"; exit 2 ;;
esac

if [[ ! -f "$MIGRATE" ]]; then
  echo "ERROR: script under test not found: $MIGRATE"
  exit 2
fi

COMMIT="${EVIDENCE_COMMIT:-$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null)}"
if [[ -z "$COMMIT" ]]; then
  echo "ERROR: cannot resolve the current commit (set EVIDENCE_COMMIT)"
  exit 2
fi
BUILD="${EVIDENCE_BUILD:-1.0.$COMMIT}"
# Provenance must fail closed: an artifact produced with uncommitted tracked
# changes reports dirty=true instead of claiming a clean tree.
DIRTY=false
if [[ -n "$(git -C "$REPO_ROOT" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
  DIRTY=true
fi

mkdir -p "$REPO_ROOT/tmp"
TMP_DIR="$(mktemp -d "$REPO_ROOT/tmp/test-migrate-3184.XXXXXX")"
BODY="$TMP_DIR/body.txt"
: > "$BODY"
# shellcheck disable=SC2064
trap "rm -rf '$TMP_DIR'" EXIT

PASS=0
FAIL=0
say() { printf '%s\n' "$*" >> "$BODY"; }
ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); say "FAIL: $1"; }
expect() { # desc actual expected
  if [[ "$2" = "$3" ]]; then ok; else bad "$1 (got '$2', want '$3')"; fi
}

# --------------------------------------------------------------- curl shadow
SHIM="$TMP_DIR/curl-shadow"
cat > "$SHIM" <<'SHIM_EOF'
#!/usr/bin/env bash
# Offline `curl` shadow: mimics `curl -sf` for the IAM endpoints migrate.sh uses.
# Unknown paths exit 22 with no body, exactly like a 404 under `-f`.
set -uo pipefail
BASE="${SHIM_BASE:-http://iam.test}"
LOG="${SHIM_LOG:-/dev/null}"
METHOD=GET
URL=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -X|--request) METHOD="${2:-GET}"; shift 2 ;;
    -H|--header|-d|--data|--data-raw|--data-binary|-o|--output|-w|--write-out) shift 2 ;;
    -s|-f|-S|-L|-sf|-fs|--silent|--fail|--fail-with-body) shift ;;
    http://*|https://*) URL="$1"; shift ;;
    *) shift ;;
  esac
done
PATHQ="${URL#"$BASE"}"
printf '%s %s\n' "$METHOD" "$PATHQ" >> "$LOG"
p="${PATHQ%%\?*}"
q=""
case "$PATHQ" in *\?*) q="${PATHQ#*\?}" ;; esac
qp() {
  local key="$1" item
  local IFS='&'
  for item in $q; do
    case "$item" in "$key="*) printf '%s' "${item#*=}"; return 0 ;; esac
  done
  return 1
}
PAGE_PY='import json, os
total = int(os.environ.get("SHIM_ORG_TOTAL", "0") or "0")
psize = int(os.environ.get("SHIM_PAGE_SIZE", "100") or "100")
page = int(os.environ.get("SHIM_PAGE", "1") or "1")
empty_from = int(os.environ.get("SHIM_EMPTY_FROM_PAGE", "0") or "0")
primary = {}
for item in os.environ.get("SHIM_PRIMARY_MAP", "").split(","):
    item = item.strip()
    if not item:
        continue
    idx, oid, name = item.split(":", 2)
    primary[int(idx)] = (oid, name)
orgs = []
if not (empty_from and page >= empty_from):
    start = (page - 1) * psize
    for i in range(start + 1, min(start + psize, total) + 1):
        if i in primary:
            oid, name = primary[i]
            orgs.append({"id": oid, "name": name, "is_primary": True})
        else:
            orgs.append({"id": "org-%03d" % i, "name": "Org %03d" % i, "is_primary": False})
print(json.dumps({"organizations": orgs, "total": total, "page": page, "page_size": psize}))
'
case "$METHOD $p" in
  "POST /api/v1/auth/token")
    printf '{"access_token":"shim-token"}\n'
    exit 0
    ;;
  "GET /api/v1/namespaces/"*)
    printf '{"id":"%s"}\n' "${SHIM_NS_ID:?SHIM_NS_ID is required}"
    exit 0
    ;;
  "GET /api/v1/organizations")
    page="$(qp page)" || page=1
    psize="$(qp page_size)" || psize=100
    SHIM_PAGE="$page" SHIM_PAGE_SIZE="$psize" python3 -c "$PAGE_PY"
    exit 0
    ;;
  "GET /api/v1/organizations/"*"/users")
    org="${p#/api/v1/organizations/}"
    org="${org%/users}"
    if [[ -n "${SHIM_PRIMARY_ORG_ID:-}" && "$org" = "$SHIM_PRIMARY_ORG_ID" ]]; then
      printf '{"users":%s,"total":1}\n' "${SHIM_USERS_JSON:-[]}"
      exit 0
    fi
    exit 22
    ;;
esac
exit 22
SHIM_EOF
chmod +x "$SHIM"

# ------------------------------------------------------------- case plumbing
CASE_DIR=""
CFG_NS_ID=""
CFG_ORG_TOTAL="0"
CFG_PRIMARY_MAP=""
CFG_PRIMARY_ORG_ID=""
CFG_EMPTY_FROM_PAGE="0"
CFG_USERS_JSON='[{"id":"u-1","email":"admin@example.test","role":"NAMESPACE_ADMIN","cus_perm":196608}]'

NS_ID="11111111-1111-1111-1111-111111111111"
IAM_BASE="http://iam.test"

setup_case() { # case name [script under test]
  local name="$1" script="${2:-$MIGRATE}"
  CASE_DIR="$TMP_DIR/cases/$name"
  mkdir -p "$CASE_DIR/scripts" "$CASE_DIR/bin"
  cp "$script" "$CASE_DIR/scripts/migrate.sh"
  cp "$SHIM" "$CASE_DIR/bin/curl"
  chmod +x "$CASE_DIR/bin/curl" "$CASE_DIR/scripts/migrate.sh"
  : > "$CASE_DIR/calls.log"
}

SUT_OUT=""
SUT_RC=0
run_sut() { # [script]
  local script="${1:-$CASE_DIR/scripts/migrate.sh}"
  SUT_OUT="$(PATH="$CASE_DIR/bin:$PATH" \
    BEACONIAM_INTERNAL_URL="$IAM_BASE" \
    IAM_NAMESPACE="tuneloop" \
    IAM_CLIENT_ID="tuneloop" \
    IAM_CLIENT_SECRET="shim-secret" \
    SHIM_BASE="$IAM_BASE" \
    SHIM_LOG="$CASE_DIR/calls.log" \
    SHIM_NS_ID="$CFG_NS_ID" \
    SHIM_ORG_TOTAL="$CFG_ORG_TOTAL" \
    SHIM_PRIMARY_MAP="$CFG_PRIMARY_MAP" \
    SHIM_PRIMARY_ORG_ID="$CFG_PRIMARY_ORG_ID" \
    SHIM_EMPTY_FROM_PAGE="$CFG_EMPTY_FROM_PAGE" \
    SHIM_USERS_JSON="$CFG_USERS_JSON" \
    bash "$script" 2>&1)"
  SUT_RC=$?
}

val() { printf '%s\n' "$SUT_OUT" | sed -n "s/^$1=//p" | head -1; }
lines() { printf '%s\n' "$SUT_OUT" | grep -c "^$1" || true; }
users_requests() {
  grep -cE '^GET /api/v1/organizations/[^ ?]+/users' "$CASE_DIR/calls.log" 2>/dev/null || true
}
ns_users_requests() {
  grep -cE "^GET /api/v1/organizations/$CFG_NS_ID/users" "$CASE_DIR/calls.log" 2>/dev/null || true
}

configure_g1() {
  CFG_NS_ID="$NS_ID"
  CFG_ORG_TOTAL="2"
  CFG_PRIMARY_MAP="1:org-a:Org A,2:org-b:Org B"
  CFG_PRIMARY_ORG_ID="org-a"
  CFG_EMPTY_FROM_PAGE="0"
}
configure_g2_success() {
  CFG_NS_ID="$NS_ID"
  CFG_ORG_TOTAL="250"
  CFG_PRIMARY_MAP="201:org-primary-201:Primary Org"
  CFG_PRIMARY_ORG_ID="org-primary-201"
  CFG_EMPTY_FROM_PAGE="0"
}
configure_g2_truncated() {
  CFG_NS_ID="$NS_ID"
  CFG_ORG_TOTAL="250"
  CFG_PRIMARY_MAP="201:org-primary-201:Primary Org"
  CFG_PRIMARY_ORG_ID="org-primary-201"
  CFG_EMPTY_FROM_PAGE="2"
}
configure_g2_abort() {
  CFG_NS_ID="$NS_ID"
  CFG_ORG_TOTAL="100000"
  CFG_PRIMARY_MAP=""
  CFG_PRIMARY_ORG_ID=""
  CFG_EMPTY_FROM_PAGE="0"
}
configure_g3() {
  CFG_NS_ID="$NS_ID"
  CFG_ORG_TOTAL="1"
  CFG_PRIMARY_MAP=""
  CFG_PRIMARY_ORG_ID=""
  CFG_EMPTY_FROM_PAGE="0"
}

# --------------------------------------------------------------------- cases
case_g1() {
  setup_case g1
  configure_g1
  run_sut
  local users candidate db_writes update_lines
  users="$(users_requests)"
  candidate="$(lines 'CANDIDATE_ORG ')"
  db_writes="$(val DB_WRITES)"
  update_lines="$(lines 'ACTION=UPDATE')"
  expect "g1 exit" "$SUT_RC" "1"
  expect "g1 PRIMARY_ORG_MULTIPLE" "$(val PRIMARY_ORG_MULTIPLE)" "1"
  expect "g1 PRIMARY_ORG_COUNT" "$(val PRIMARY_ORG_COUNT)" "2"
  expect "g1 candidate count" "$candidate" "2"
  expect "g1 users requests" "$users" "0"
  expect "g1 db writes" "$db_writes" "0"
  expect "g1 no update lines" "$update_lines" "0"
  say "G1_EXIT=$SUT_RC"
  say "G1_PRIMARY_ORG_MULTIPLE=$(val PRIMARY_ORG_MULTIPLE)"
  say "G1_PRIMARY_ORG_COUNT=$(val PRIMARY_ORG_COUNT)"
  say "G1_CANDIDATE_COUNT=$candidate"
  say "G1_USERS_REQUEST=$users"
  say "G1_DB_WRITES=$db_writes"
  say "G1_ACTION_UPDATE_LINES=$update_lines"
}

case_g2() {
  local pages total fetched primary plan ns_users trunc_exit trunc_key abort_exit abort_key

  setup_case g2-success
  configure_g2_success
  run_sut
  pages="$(val ORG_PAGES)"
  total="$(val ORG_TOTAL)"
  fetched="$(val ORG_FETCHED)"
  primary="$(val PRIMARY_ORG_ID)"
  plan="$(val PLAN_UPDATES)"
  ns_users="$(ns_users_requests)"
  expect "g2 success exit" "$SUT_RC" "0"
  expect "g2 success pages" "$pages" "3"
  expect "g2 success total" "$total" "250"
  expect "g2 success fetched" "$fetched" "250"
  expect "g2 success primary" "$primary" "org-primary-201"
  expect "g2 success plan updates" "$plan" "1"
  expect "g2 success ns-id users requests" "$ns_users" "0"

  setup_case g2-truncated
  configure_g2_truncated
  run_sut
  trunc_exit="$SUT_RC"
  trunc_key="$(val ORG_LIST_TRUNCATED)"
  expect "g2 truncated exit" "$trunc_exit" "1"
  expect "g2 truncated key" "$trunc_key" "1"

  setup_case g2-abort
  configure_g2_abort
  run_sut
  abort_exit="$SUT_RC"
  abort_key="$(val ORG_PAGINATION_ABORTED)"
  expect "g2 abort exit" "$abort_exit" "1"
  expect "g2 abort key" "$abort_key" "1"

  say "G2_SUCCESS_EXIT=0"
  say "G2_SUCCESS_ORG_PAGES=$pages"
  say "G2_SUCCESS_ORG_TOTAL=$total"
  say "G2_SUCCESS_ORG_FETCHED=$fetched"
  say "G2_SUCCESS_PRIMARY_ORG_ID=$primary"
  say "G2_SUCCESS_PLAN_UPDATES=$plan"
  say "G2_SUCCESS_NS_ID_USERS_REQUEST=$ns_users"
  say "G2_TRUNC_EXIT=$trunc_exit"
  say "G2_TRUNC_ORG_LIST_TRUNCATED=$trunc_key"
  say "G2_ABORT_EXIT=$abort_exit"
  say "G2_ABORT_ORG_PAGINATION_ABORTED=$abort_key"
}

case_g3() {
  setup_case g3
  configure_g3
  run_sut
  local users candidate db_writes
  users="$(users_requests)"
  candidate="$(lines 'CANDIDATE_ORG ')"
  db_writes="$(val DB_WRITES)"
  expect "g3 exit" "$SUT_RC" "1"
  expect "g3 PRIMARY_ORG_NONE" "$(val PRIMARY_ORG_NONE)" "1"
  expect "g3 PRIMARY_ORG_COUNT" "$(val PRIMARY_ORG_COUNT)" "0"
  expect "g3 candidate count" "$candidate" "1"
  expect "g3 users requests" "$users" "0"
  expect "g3 db writes" "$db_writes" "0"
  say "G3_EXIT=$SUT_RC"
  say "G3_PRIMARY_ORG_NONE=$(val PRIMARY_ORG_NONE)"
  say "G3_PRIMARY_ORG_COUNT=$(val PRIMARY_ORG_COUNT)"
  say "G3_CANDIDATE_COUNT=$candidate"
  say "G3_USERS_REQUEST=$users"
  say "G3_DB_WRITES=$db_writes"
}

# Green half of the red/green case: the fixed script must satisfy g1/g2/g3 on
# the same fixtures without depending on the other cases having run.
green_suite() { # sets GREEN_FAIL
  GREEN_FAIL=0
  setup_case redgreen-green-g1
  configure_g1
  run_sut
  if [[ "$SUT_RC" != "1" || "$(val PRIMARY_ORG_MULTIPLE)" != "1" || "$(users_requests)" != "0" ]]; then
    GREEN_FAIL=$((GREEN_FAIL + 1))
  fi

  setup_case redgreen-green-g2
  configure_g2_success
  run_sut
  if [[ "$SUT_RC" != "0" || "$(val ORG_PAGES)" != "3" || "$(val PRIMARY_ORG_ID)" != "org-primary-201" ]]; then
    GREEN_FAIL=$((GREEN_FAIL + 1))
  fi

  setup_case redgreen-green-g3
  configure_g3
  run_sut
  if [[ "$SUT_RC" != "1" || "$(val PRIMARY_ORG_NONE)" != "1" || "$(users_requests)" != "0" ]]; then
    GREEN_FAIL=$((GREEN_FAIL + 1))
  fi
}

extract_ref_script() { # ref dest
  git -C "$REPO_ROOT" show "$1:scripts/migrate.sh" > "$2" 2>/dev/null
}

case_redgreen() {
  local pre_script="$TMP_DIR/migrate-pre-3184.sh"
  local post_script="$TMP_DIR/migrate-post-3184.sh"
  local ref_ok=1 pre_exit pre_ns_users post_g1_exit post_g2_exit

  if ! extract_ref_script "$RED_PRE3184_REF" "$pre_script"; then
    bad "red ref $RED_PRE3184_REF unavailable"
    ref_ok=0
  fi
  if ! extract_ref_script "$RED_POST3184_REF" "$post_script"; then
    bad "red ref $RED_POST3184_REF unavailable"
    ref_ok=0
  fi
  say "RED_REF_UNAVAILABLE=$(( 1 - ref_ok ))"

  pre_exit="NA"
  pre_ns_users="NA"
  post_g1_exit="NA"
  post_g2_exit="NA"
  if [[ "$ref_ok" = "1" ]]; then
    # pre-#3184: uses namespace.id as the org id -> the users call 404s.
    setup_case redgreen-pre3184 "$pre_script"
    configure_g2_success
    run_sut
    pre_exit="$SUT_RC"
    pre_ns_users="$(ns_users_requests)"
    expect "red pre-3184 exit" "$pre_exit" "1"
    expect "red pre-3184 ns-id users request" "$pre_ns_users" "1"

    # #3184 merged: several primaries are still silently accepted (g1 defect).
    setup_case redgreen-post3184-g1 "$post_script"
    configure_g1
    run_sut
    post_g1_exit="$SUT_RC"
    expect "red #3184 g1 exit" "$post_g1_exit" "0"

    # #3184 merged: a single unpaginated page cannot find the primary (g2).
    setup_case redgreen-post3184-g2 "$post_script"
    configure_g2_success
    run_sut
    post_g2_exit="$SUT_RC"
    expect "red #3184 g2 exit" "$post_g2_exit" "1"
  fi

  green_suite
  if [[ "$GREEN_FAIL" = "0" ]]; then ok; else bad "green suite failures: $GREEN_FAIL"; fi

  say "RED_PRE_3184_EXIT=$pre_exit"
  say "RED_PRE_3184_NS_ID_USERS_REQUEST=$pre_ns_users"
  say "RED_PRE_3185_G1_EXIT=$post_g1_exit"
  say "RED_PRE_3185_G2_EXIT=$post_g2_exit"
  say "GREEN_FAIL_COUNT=$GREEN_FAIL"
  if [[ "$ref_ok" = "1" && "$GREEN_FAIL" = "0" ]]; then
    say "GREEN_ALL=1"
  else
    say "GREEN_ALL=0"
  fi
}

case_suite2490() {
  local out="$TMP_DIR/suite2490.txt" rc summary fail_count
  bash "$REPO_ROOT/scripts/tests/test_migrate_2490.sh" > "$out" 2>&1
  rc=$?
  summary="$(grep '^SUMMARY ' "$out" | tail -1)"
  fail_count="$(printf '%s\n' "$summary" | sed -n 's/.*fail=\([0-9]*\).*/\1/p')"
  fail_count="${fail_count:-1}"
  expect "suite2490 exit" "$rc" "0"
  expect "suite2490 fail count" "$fail_count" "0"
  say "MIGRATE_2490_EXIT=$rc"
  say "MIGRATE_2490_FAIL_COUNT=$fail_count"
  say "MIGRATE_2490_SUMMARY=${summary:-SUMMARY missing}"
}

say "CASE=$CASE"
case "$CASE" in
  all)
    case_g1
    case_g2
    case_g3
    case_redgreen
    case_suite2490
    ;;
  g1) case_g1 ;;
  g2) case_g2 ;;
  g3) case_g3 ;;
  redgreen) case_redgreen ;;
  suite2490) case_suite2490 ;;
esac

say "TOTAL_CHECKS=$((PASS + FAIL)) PASS_CHECKS=$PASS FAIL_CHECKS=$FAIL"
if [[ "$FAIL" -ne 0 ]]; then
  say "RESULT: FAIL"
else
  say "RESULT: PASS"
fi

REPORT="$TMP_DIR/report.txt"
{
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$DIRTY"
  cat "$BODY"
} > "$REPORT"
if [[ -n "$OUT" ]]; then
  mkdir -p "$(dirname "$OUT")"
  cp "$REPORT" "$OUT"
fi
cat "$REPORT"

[[ "$FAIL" -eq 0 ]] || exit 1
exit 0
