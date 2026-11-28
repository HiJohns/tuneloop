#!/usr/bin/env bash
# test_tenant_id_refscan.sh — red/green, deprecated and determinism regression for #2642
#
# Usage:
#   bash scripts/tests/test_tenant_id_refscan.sh determinism
#   bash scripts/tests/test_tenant_id_refscan.sh gate
#   bash scripts/tests/test_tenant_id_refscan.sh deprecated
#
# determinism
#   Runs `tenant-id-refscan.sh --tsv` twice on the same tree and asserts:
#     DETERMINISTIC=1  DIFF_LINES=0
#     OUTPUT_HAS_TIMESTAMP=0  OUTPUT_HAS_ABS_PATH=0
#
# gate (R4)
#   Fixture A (live literal + `Model(&models.BrandConfig{})` + a `tenant_id` SQL
#   literal) must turn `--table brand_configs --require-zero` red; fixture B (only
#   `tenant_id_deprecated`) must stay green; after cleanup the gate must be green
#   again. Also asserts the whole-repo literal gate is still red and that no
#   fixture residue is left in the tree:
#     GATE_RED_EXIT=1  DEPRECATED_EXIT=0  GATE_GREEN_EXIT=0
#     LIVE_LITERAL_RED_EXIT=1  FIXTURE_CLEANED=1  LIVE_LITERAL_BASE
#
# deprecated (R7)
#   Fixture with only `tenant_id_deprecated`: the deprecated token must be
#   invisible to every channel:
#     DEPRECATED_EXCLUDED=1  DEPRECATED_IN_IDENTITY=0
#     DEPRECATED_REQUIRE_ZERO_EXIT=0
#
# Exit: 0 all assertions held, 1 assertion failed, 2 infrastructure/usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SCANNER="$ROOT/scripts/tenant-id-refscan.sh"
FIXTURE_DIR="$ROOT/tmp/refscan-fixture"
FIXTURE_FILE="$FIXTURE_DIR/fixture_refs.go"
FIXTURE_TABLE="brand_configs"

MODE="${1:-}"
case "$MODE" in
  determinism|gate|deprecated) : ;;
  *) echo "Usage: $0 determinism|gate|deprecated" >&2; exit 2 ;;
esac

[ -f "$SCANNER" ] || { echo "ERROR:scanner missing: scripts/tenant-id-refscan.sh" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/refscan-test.XXXXXX")" || { echo "ERROR:temp dir" >&2; exit 2; }

cleanup() {
  rm -rf "$FIXTURE_DIR"
  rm -rf "$WORK"
}
trap cleanup EXIT

fail=0
note() { printf '%s\n' "$*"; }

write_live_fixture() {
  mkdir -p "$FIXTURE_DIR"
  cat > "$FIXTURE_FILE" <<'EOF'
package refscanfixture

// Red probe for scripts/tenant-id-refscan.sh --table <T> --require-zero.
// Created only for the duration of test_tenant_id_refscan.sh and removed
// afterwards; it never reaches a commit. Shape matches production code:
// Model(&models.X{}) plus a raw SQL tenant_id predicate.
func redFixture(db interface {
	Model(interface{}) interface{ Where(string, ...interface{}) interface{} }
}) {
	db.Model(&models.BrandConfig{}).Where("tenant_id = ?", "x")
}
EOF
}

write_deprecated_fixture() {
  mkdir -p "$FIXTURE_DIR"
  cat > "$FIXTURE_FILE" <<'EOF'
package refscanfixture

// Deprecated-only probe: only `tenant_id_deprecated` appears, no live literal.
const deprecatedFixtureSQL = "SELECT * FROM brand_configs WHERE tenant_id_deprecated = ?"
EOF
}

clear_fixture() {
  rm -rf "$FIXTURE_DIR"
}

fixture_residue() {
  git -C "$ROOT" status --porcelain -- tmp/refscan-fixture 2>/dev/null | wc -l | tr -d ' '
}

if [ "$MODE" = "determinism" ]; then
  bash "$SCANNER" --tsv > "$WORK/a.tsv" 2> "$WORK/a.err"
  rc_a=$?
  bash "$SCANNER" --tsv > "$WORK/b.tsv" 2> "$WORK/b.err"
  rc_b=$?
  if [ "$rc_a" -ne 0 ] || [ "$rc_b" -ne 0 ]; then
    note "SCANNER_EXIT=$rc_a/$rc_b"
    cat "$WORK/a.err" "$WORK/b.err"
    exit 1
  fi

  diff_lines="$(diff "$WORK/a.tsv" "$WORK/b.tsv" | grep -cE '^[<>]' || true)"
  diff_lines="${diff_lines:-0}"

  has_ts=0
  if grep -qE '[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}' "$WORK/a.tsv"; then
    has_ts=1
  fi
  if grep -qE '(^|[^0-9])(0[0-9]|1[0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]' "$WORK/a.tsv"; then
    has_ts=1
  fi

  has_abs=0
  if grep -qF "$ROOT" "$WORK/a.tsv"; then
    has_abs=1
  fi
  if grep -qE '(^|[[:space:]])/(home|root|tmp|usr|var)/' "$WORK/a.tsv"; then
    has_abs=1
  fi

  deterministic=0
  if [ "$diff_lines" -eq 0 ] && [ "$has_ts" -eq 0 ] && [ "$has_abs" -eq 0 ]; then
    deterministic=1
  fi

  note "RUNS=2"
  note "SCANNER_EXIT=$rc_a"
  note "DIFF_LINES=$diff_lines"
  note "OUTPUT_HAS_TIMESTAMP=$has_ts"
  note "OUTPUT_HAS_ABS_PATH=$has_abs"
  note "DETERMINISTIC=$deterministic"

  [ "$deterministic" -eq 1 ] || fail=1
  [ "$fail" -eq 0 ] && note "RESULT=PASS" || note "RESULT=FAIL"
  exit "$fail"
fi

if [ "$MODE" = "deprecated" ]; then
  write_deprecated_fixture
  dep_out="$(bash "$SCANNER" --table "$FIXTURE_TABLE" --require-zero 2>&1)"
  dep_rc=$?
  dep_refs="$(printf '%s\n' "$dep_out" | sed -n 's/^REQUIRE_ZERO_GATE_REFS=//p' | tail -1)"
  dep_hits="$(printf '%s\n' "$dep_out" | grep -c '^HIT|' || true)"
  clear_fixture

  explain_out="$(bash "$SCANNER" --explain "$FIXTURE_TABLE" 2>&1)"
  explain_dep="$(printf '%s\n' "$explain_out" | grep -c 'tenant_id_deprecated' || true)"

  excluded=0
  if [ "${dep_hits:-0}" -eq 0 ] && [ "${explain_dep:-1}" -eq 0 ]; then
    excluded=1
  fi
  in_identity=0
  [ "${dep_refs:-1}" -eq 0 ] || in_identity=1
  grep -q 'tenant_id_deprecated' <(printf '%s\n' "$explain_out") && in_identity=1

  note "FIXTURE_TABLE=$FIXTURE_TABLE"
  note "DEPRECATED_REFS=${dep_refs:-unknown}"
  note "DEPRECATED_HITS=${dep_hits:-0}"
  note "DEPRECATED_IN_IDENTITY=$in_identity"
  note "DEPRECATED_EXCLUDED=$excluded"
  note "DEPRECATED_REQUIRE_ZERO_EXIT=$dep_rc"

  [ "$dep_rc" -eq 0 ] || fail=1
  [ "$in_identity" -eq 0 ] || fail=1
  [ "$excluded" -eq 1 ] || fail=1

  [ "$fail" -eq 0 ] && note "RESULT=PASS" || note "RESULT=FAIL"
  exit "$fail"
fi

# ---------------------------------------------------------------- gate mode
write_live_fixture
red_out="$(bash "$SCANNER" --table "$FIXTURE_TABLE" --require-zero 2>&1)"
red_rc=$?
red_refs="$(printf '%s\n' "$red_out" | sed -n 's/^REQUIRE_ZERO_GATE_REFS=//p' | tail -1)"

write_deprecated_fixture
dep_out="$(bash "$SCANNER" --table "$FIXTURE_TABLE" --require-zero 2>&1)"
dep_rc=$?
dep_refs="$(printf '%s\n' "$dep_out" | sed -n 's/^REQUIRE_ZERO_GATE_REFS=//p' | tail -1)"

clear_fixture
green_out="$(bash "$SCANNER" --table "$FIXTURE_TABLE" --require-zero 2>&1)"
green_rc=$?
green_refs="$(printf '%s\n' "$green_out" | sed -n 's/^REQUIRE_ZERO_GATE_REFS=//p' | tail -1)"

live_out="$(bash "$SCANNER" --assert-no-live-literal 2>&1)"
live_rc=$?
live_base="$(printf '%s\n' "$live_out" | sed -n 's/^LIVE_LITERAL_BASE=//p' | tail -1)"

residue="$(fixture_residue)"
fixture_cleaned=1
[ "$residue" = "0" ] || fixture_cleaned=0

note "FIXTURE_TABLE=$FIXTURE_TABLE"
note "FIXTURE_RED_REFS=${red_refs:-0}"
note "FIXTURE_DEPRECATED_REFS=${dep_refs:-0}"
note "FIXTURE_GREEN_REFS=${green_refs:-0}"
note "GATE_RED_EXIT=$red_rc"
note "DEPRECATED_EXIT=$dep_rc"
note "GATE_GREEN_EXIT=$green_rc"
note "LIVE_LITERAL_BASE=${live_base:-0}"
note "LIVE_LITERAL_RED_EXIT=$live_rc"
note "FIXTURE_CLEANED=$fixture_cleaned"

[ "$red_rc" -eq 1 ] || fail=1
[ "$dep_rc" -eq 0 ] || fail=1
[ "$green_rc" -eq 0 ] || fail=1
[ "$live_rc" -eq 1 ] || fail=1
[ "$fixture_cleaned" -eq 1 ] || fail=1
[ "${red_refs:-0}" -ge 1 ] 2>/dev/null || fail=1
[ "${green_refs:-1}" -eq 0 ] 2>/dev/null || fail=1

[ "$fail" -eq 0 ] && note "RESULT=PASS" || note "RESULT=FAIL"
exit "$fail"
