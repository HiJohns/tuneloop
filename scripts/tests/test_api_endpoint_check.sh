#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_api_endpoint_check.sh — fixture matrix for
# scripts/api-endpoint-check.sh (#2776).
#
# Covers: registry extraction/normalisation, method mismatch, unknown path,
# query stripping, {id}/<id> normalisation, exact /api/users vs /api/users/me,
# coverage counts + JSON shape. Negative cases must fail the checker (exit 1);
# a checker that lets them through fails this test.
#
# Usage: bash scripts/tests/test_api_endpoint_check.sh
# Exit: 0 all assertions pass, 1 assertion failed.
# =============================================================================
set -uo pipefail

REPO="$(git rev-parse --show-toplevel)"
CHECK="$REPO/scripts/api-endpoint-check.sh"
FIX="$REPO/scripts/tests/fixtures/api-endpoint-check"
MAIN_GO="$FIX/main.go.fixture"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/api-endpoint-check-XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

FAIL=0
fail() { echo "FAIL: $*" >&2; FAIL=1; }

check_exit() { # file expected_exit label
  local file="$1" want="$2" label="$3" out rc
  out="$(bash "$CHECK" --check "$file" --main-go "$MAIN_GO" 2>&1)"
  rc=$?
  printf '%s\n' "$out" > "$WORK/out-$label.txt"
  if [ "$rc" != "$want" ]; then
    fail "$label: expected exit $want, got $rc"
    printf '%s\n' "$out" >&2
  fi
}

# ---------------------------------------------------------------- R1 extract
bash "$CHECK" --extract --main-go "$MAIN_GO" > "$WORK/extract.txt" 2>&1
rc=$?
[ "$rc" = "0" ] || fail "extract exit=$rc"

EXPECTED="$WORK/expected.txt"
cat > "$EXPECTED" <<'EOF'
DELETE /api/instruments/media/key/:id
GET /api/users
GET /api/users/me
POST /api/orders
PUT /api/instruments/:id/media/:id
EOF
sed '/^TOTAL=/d' "$WORK/extract.txt" > "$WORK/extract-body.txt"
if ! diff -q "$EXPECTED" "$WORK/extract-body.txt" >/dev/null; then
  fail "extract body mismatch"
  diff "$EXPECTED" "$WORK/extract-body.txt" >&2 || true
fi
if ! grep -Fxq "TOTAL=5" "$WORK/extract.txt"; then
  fail "extract TOTAL != 5"
fi
if grep -q '/api/api' "$WORK/extract.txt"; then
  fail "extract produced /api/api double prefix"
fi

# ------------------------------------------------------------------ R2 check
check_exit "$FIX/doc-good.md" 0 "good"
check_exit "$FIX/doc-method-mismatch.md" 1 "method-mismatch"
check_exit "$FIX/doc-unknown.md" 1 "unknown"
check_exit "$FIX/doc-query.md" 0 "query"
check_exit "$FIX/doc-brace-param.md" 0 "brace"

grep -Fq "UNKNOWN_ENDPOINT: POST /api/users (line 3)" "$WORK/out-method-mismatch.txt" \
  || fail "method mismatch not reported as UNKNOWN_ENDPOINT"
grep -Fq "UNKNOWN_ENDPOINT: GET /api/does-not-exist (line 3)" "$WORK/out-unknown.txt" \
  || fail "unknown path not reported"
grep -Fq "OK=1 UNKNOWN=0 TOTAL=1" "$WORK/out-query.txt" \
  || fail "query string was not stripped"
grep -Fq "OK=1 UNKNOWN=0 TOTAL=1" "$WORK/out-brace.txt" \
  || fail "brace/angle placeholder not normalised"

# Exact match: /api/users/me must not be satisfied by /api/users and vice versa.
cat > "$WORK/me-only.md" <<'EOF'
`GET /api/users/me`
EOF
cat > "$WORK/users-only.md" <<'EOF'
`GET /api/users`
EOF
cat > "$WORK/prefix-trap.md" <<'EOF'
`GET /api/users/me/inbox`
EOF
check_exit "$WORK/me-only.md" 0 "me-only"
check_exit "$WORK/users-only.md" 0 "users-only"
check_exit "$WORK/prefix-trap.md" 1 "prefix-trap"

# --------------------------------------------------------------- R3 coverage
bash "$CHECK" --coverage --main-go "$MAIN_GO" --doc "$FIX/doc-good.md" --json > "$WORK/cov.json" 2>&1
rc=$?
[ "$rc" = "0" ] || fail "coverage exit=$rc"
if command -v jq >/dev/null 2>&1; then
  jq -e . "$WORK/cov.json" >/dev/null 2>&1 || fail "coverage JSON not parseable"
  COV="$(jq -r '.covered' "$WORK/cov.json")"
  MISS="$(jq -r '.missing' "$WORK/cov.json")"
  TOT="$(jq -r '.total' "$WORK/cov.json")"
  STALE="$(jq -r '.stale' "$WORK/cov.json")"
  [ $((COV + MISS)) -eq "$TOT" ] || fail "covered+missing != total ($COV+$MISS!=$TOT)"
  [ "$TOT" = "5" ] || fail "coverage total != 5"
  [ "$COV" = "5" ] || fail "coverage covered != 5 for doc-good"
  [ "$STALE" = "0" ] || fail "coverage stale != 0 for doc-good"
else
  fail "jq not available"
fi

# STALE detection: a doc entry that is not registered must count as stale.
cat > "$WORK/stale.md" <<'EOF'
`GET /api/users`
`GET /api/retired-endpoint`
EOF
bash "$CHECK" --coverage --main-go "$MAIN_GO" --doc "$WORK/stale.md" --json > "$WORK/cov-stale.json" 2>&1
[ "$(jq -r '.stale' "$WORK/cov-stale.json")" = "1" ] || fail "stale not detected"

# ------------------------------------------------------- input damage -> exit 2
bash "$CHECK" --extract --main-go "$WORK/missing.go" > "$WORK/bad-main.txt" 2>&1
[ "$?" = "2" ] || fail "missing main.go should exit 2"
bash "$CHECK" --check "$WORK/missing-doc.md" --main-go "$MAIN_GO" > /dev/null 2>&1
[ "$?" = "2" ] || fail "missing --check file should exit 2"
printf 'package main\n\n// no routes here\n' > "$WORK/empty.go"
bash "$CHECK" --extract --main-go "$WORK/empty.go" > /dev/null 2>&1
[ "$?" = "2" ] || fail "route-less main.go should exit 2"

if [ "$FAIL" = "0" ]; then
  echo "TESTS_PASSED=1"
  echo "RESULT: PASS"
  exit 0
fi
echo "TESTS_PASSED=0"
echo "RESULT: FAIL"
exit 1
