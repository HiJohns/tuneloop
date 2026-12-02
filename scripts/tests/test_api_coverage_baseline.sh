#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_api_coverage_baseline.sh — gate tests for #2777.
#
# Covers scripts/api-coverage.sh's baseline semantics without touching the real
# docs/cases tree: every case is driven by --cases-dir fixtures generated in a
# temp directory.
#
# Asserted behaviour:
#   * --json              single-line JSON, routes == covered+exempt+uncovered
#   * --baseline FILE     covered/pct at baseline → exit 0; above → exit 0;
#                         below → exit 1 + BASELINE_DROP
#   * --baseline FILE     missing file / invalid JSON / missing field → exit 2
#                         + E_BASELINE_INVALID (never silently treated as 0)
#   * --update-baseline   valid JSON, fixed key order, byte-idempotent rewrite
#   * (default)           no flags → unchanged behaviour: uncovered>0 → exit 1
#   * --json --verbose    mutually exclusive → exit 2
#
# Prints one token block per case; exits 1 if any case fails.
# Usage: bash scripts/tests/test_api_coverage_baseline.sh
# =============================================================================
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/api-coverage.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/api-coverage-baseline.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FAILED=0
note() { printf '%s\n' "$*"; }
fail() { note "FAIL: $*"; FAILED=1; }

# --- fixtures ---------------------------------------------------------------
# Case paths are the *shortest* registered forms on purpose: coverage matching is
# "case path contains route path", so a short case path covers exactly its own
# route and nothing else.
mk_cases() { # <dir> <path>...
  local dir="$1"; shift
  mkdir -p "$dir" || return 1
  local i=0 p
  for p in "$@"; do
    i=$((i + 1))
    printf -- '---\napi:\n  path: %s\n  method: GET\n' "$p" > "$dir/case-$i.md"
  done
}

SAME_DIR="$WORK/cases-same"
UP_DIR="$WORK/cases-up"
DOWN_DIR="$WORK/cases-down"
mk_cases "$SAME_DIR" /api/upload /api/staff /api/notifications
mk_cases "$UP_DIR" /api/upload /api/staff /api/notifications /api/instruments /api/properties
mk_cases "$DOWN_DIR" /api/upload

json_of() { # <cases dir>
  bash "$SCRIPT" --json --cases-dir "$1" 2>&1
}

SAME_JSON="$(json_of "$SAME_DIR")"
if ! jq -e . >/dev/null 2>&1 <<< "$SAME_JSON"; then
  fail "--json is not valid JSON: $SAME_JSON"
  note "TESTS_EXIT=1"
  exit 1
fi

ROUTES="$(jq -r '.routes' <<< "$SAME_JSON")"
COVERED_SAME="$(jq -r '.covered' <<< "$SAME_JSON")"
EXEMPT_SAME="$(jq -r '.exempt' <<< "$SAME_JSON")"
UNCOVERED_SAME="$(jq -r '.uncovered' <<< "$SAME_JSON")"
PCT_SAME="$(jq -r '.pct' <<< "$SAME_JSON")"

note "JSON_SHAPE_OK=1"
note "JSON_ROUTES=$ROUTES"
note "JSON_SAME_COVERED=$COVERED_SAME"

SUM_OK=0
if [ "$((COVERED_SAME + EXEMPT_SAME + UNCOVERED_SAME))" = "$ROUTES" ]; then SUM_OK=1; fi
note "JSON_SUM_OK=$SUM_OK"
[ "$SUM_OK" = "1" ] || fail "covered+exempt+uncovered != routes"

[ "$COVERED_SAME" = "4" ] || fail "cases-same should cover 4 routes (3 case paths + the '/api' root route every path contains; got $COVERED_SAME)"
COVERED_UP="$(json_of "$UP_DIR" | jq -r '.covered')"
COVERED_DOWN="$(json_of "$DOWN_DIR" | jq -r '.covered')"
note "JSON_UP_COVERED=$COVERED_UP"
note "JSON_DOWN_COVERED=$COVERED_DOWN"
[ "$COVERED_UP" -gt "$COVERED_SAME" ] || fail "cases-up must cover more than cases-same"
[ "$COVERED_DOWN" -lt "$COVERED_SAME" ] || fail "cases-down must cover fewer than cases-same"

# --- baselines --------------------------------------------------------------
BASE_OK="$WORK/baseline-equal.json"
cat > "$BASE_OK" <<EOF
{
  "cases": {
    "routes": $ROUTES,
    "covered": $COVERED_SAME,
    "exempt": $EXEMPT_SAME,
    "uncovered": $UNCOVERED_SAME,
    "total": $ROUTES,
    "pct": $PCT_SAME,
    "business_total": $((COVERED_SAME + UNCOVERED_SAME))
  },
  "captured_at": "2026-12-02T00:00:00Z",
  "captured_commit": "0000000000000000000000000000000000000000"
}
EOF

BASE_MISSING="$WORK/baseline-missing.json"
BASE_INVALID="$WORK/baseline-invalid.json"
printf '{ "cases": { "covered": ' > "$BASE_INVALID"
BASE_NOFIELD="$WORK/baseline-nofield.json"
printf '{ "cases": { "routes": 1 } }\n' > "$BASE_NOFIELD"

run_gate() { # <label> <baseline> <cases dir>
  local out rc
  out="$(bash "$SCRIPT" --baseline "$2" --cases-dir "$3" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >> "$WORK/gate-$1.log"
  echo "$rc"
}

GATE_EQ_EXIT="$(run_gate eq "$BASE_OK" "$SAME_DIR" | tail -1)"
GATE_UP_EXIT="$(run_gate up "$BASE_OK" "$UP_DIR" | tail -1)"
GATE_DOWN_EXIT="$(run_gate down "$BASE_OK" "$DOWN_DIR" | tail -1)"
GATE_MISSING_EXIT="$(run_gate missing "$BASE_MISSING" "$SAME_DIR" | tail -1)"
GATE_INVALID_EXIT="$(run_gate invalid "$BASE_INVALID" "$SAME_DIR" | tail -1)"
GATE_NOFIELD_EXIT="$(run_gate nofield "$BASE_NOFIELD" "$SAME_DIR" | tail -1)"

note "GATE_EQ_EXIT=$GATE_EQ_EXIT"
note "GATE_UP_EXIT=$GATE_UP_EXIT"
note "GATE_DOWN_EXIT=$GATE_DOWN_EXIT"
note "GATE_MISSING_EXIT=$GATE_MISSING_EXIT"
note "GATE_INVALID_EXIT=$GATE_INVALID_EXIT"
note "GATE_NOFIELD_EXIT=$GATE_NOFIELD_EXIT"

[ "$GATE_EQ_EXIT" = "0" ] || fail "equal coverage should pass the gate"
[ "$GATE_UP_EXIT" = "0" ] || fail "higher coverage should pass the gate"
[ "$GATE_DOWN_EXIT" = "1" ] || fail "lower coverage must fail the gate"
[ "$GATE_MISSING_EXIT" = "2" ] || fail "missing baseline must exit 2"
[ "$GATE_INVALID_EXIT" = "2" ] || fail "invalid baseline JSON must exit 2"
[ "$GATE_NOFIELD_EXIT" = "2" ] || fail "baseline without covered must exit 2"

grep -Fq 'BASELINE_DROP' "$WORK/gate-down.log" || fail "drop must print BASELINE_DROP"
grep -Fq 'E_BASELINE_INVALID' "$WORK/gate-missing.log" || fail "missing baseline must print E_BASELINE_INVALID"
grep -Fq 'E_BASELINE_INVALID' "$WORK/gate-invalid.log" || fail "invalid baseline must print E_BASELINE_INVALID"

# --- update-baseline idempotency -------------------------------------------
UPD="$WORK/baseline-updated.json"
bash "$SCRIPT" --update-baseline "$UPD" --cases-dir "$SAME_DIR" >/dev/null 2>&1
upd_rc=$?
note "UPDATE_EXIT=$upd_rc"
[ "$upd_rc" = "0" ] || fail "--update-baseline must exit 0"
if jq -e . "$UPD" >/dev/null 2>&1; then
  note "UPDATE_JSON_OK=1"
else
  note "UPDATE_JSON_OK=0"
  fail "--update-baseline wrote invalid JSON"
fi
first="$(cat "$UPD" 2>/dev/null)"
bash "$SCRIPT" --update-baseline "$UPD" --cases-dir "$SAME_DIR" >/dev/null 2>&1
second="$(cat "$UPD" 2>/dev/null)"
IDEMPOTENT=0
[ "$first" = "$second" ] && IDEMPOTENT=1
note "UPDATE_IDEMPOTENT=$IDEMPOTENT"
[ "$IDEMPOTENT" = "1" ] || fail "--update-baseline is not byte-idempotent"
key_order="$(jq -r '.cases | keys_unsorted | join(",")' "$UPD" 2>/dev/null)"
note "UPDATE_KEY_ORDER=$key_order"
[ "$key_order" = "routes,covered,exempt,uncovered,total,pct,business_total" ] \
  || fail "baseline key order changed: $key_order"

# the written baseline must hold the gate it produced
bash "$SCRIPT" --baseline "$UPD" --cases-dir "$SAME_DIR" >/dev/null 2>&1
SELF_GATE_EXIT=$?
note "UPDATE_SELF_GATE_EXIT=$SELF_GATE_EXIT"
[ "$SELF_GATE_EXIT" = "0" ] || fail "freshly written baseline must pass its own gate"

# --- default behaviour unchanged -------------------------------------------
DEFAULT_OUT="$(bash "$SCRIPT" 2>&1)"
DEFAULT_EXIT=$?
DEFAULT_UNCOVERED="$(grep -oE '[0-9]+ 未覆盖' <<< "$DEFAULT_OUT" | awk '{print $1}' | head -1)"
DEFAULT_UNCHANGED=0
if [ "$DEFAULT_EXIT" = "1" ] && [ -n "$DEFAULT_UNCOVERED" ] && [ "$DEFAULT_UNCOVERED" -gt 0 ]; then
  DEFAULT_UNCHANGED=1
fi
note "DEFAULT_EXIT=$DEFAULT_EXIT"
note "DEFAULT_UNCOVERED=${DEFAULT_UNCOVERED:-unknown}"
note "DEFAULT_BEHAVIOR_UNCHANGED=$DEFAULT_UNCHANGED"
[ "$DEFAULT_UNCHANGED" = "1" ] || fail "default (no-arg) behaviour changed"

bash "$SCRIPT" --json --verbose >/dev/null 2>&1
MODE_CONFLICT_EXIT=$?
note "MODE_CONFLICT_EXIT=$MODE_CONFLICT_EXIT"
[ "$MODE_CONFLICT_EXIT" = "2" ] || fail "--json + --verbose must exit 2"

bash -n "$SCRIPT" 2>"$WORK/syntax.err"
SYNTAX_RC=$?
note "BASH_SYNTAX_OK=$([ "$SYNTAX_RC" = "0" ] && echo 1 || echo 0)"
[ "$SYNTAX_RC" = "0" ] || { cat "$WORK/syntax.err"; fail "api-coverage.sh has a syntax error"; }

if [ "$FAILED" = "0" ]; then
  note "TESTS_PASSED=1"
  note "TESTS_EXIT=0"
  exit 0
fi
note "TESTS_EXIT=1"
exit 1
