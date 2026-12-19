#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_verify_runners_use_lib.sh — runner adoption guard (#3046).
#
# Issue acceptance matrix row 8: every evidence runner that is NOT frozen in
# scripts/tests/verify-runners-allowlist.txt must source scripts/verify-lib.sh;
# the allowlist itself may only shrink (Decision Lock D3).
#
# Negative proof: a temporary runner that does not source the lib must be
# flagged (a scanner that stays green fails here).
#
# Usage: bash scripts/tests/test_verify_runners_use_lib.sh
# Exit: 0 all assertions pass, 1 assertion failed.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 2

# shellcheck source=../verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ALLOWLIST="scripts/tests/verify-runners-allowlist.txt"
LIB="scripts/verify-lib.sh"
# #3473: scripts/verify-request.sh is the verification-decision producer CLI
# (#3357), not an evidence runner. It is exempt by exact path only.
PROD_CLI="scripts/verify-request.sh"
WORK="$ROOT/tmp/selftest-3046-runners"
FAIL=0

fail() { echo "FAIL: $*" >&2; FAIL=1; }

verify_lib_provenance 3046

[ -r "$ALLOWLIST" ] || { echo "FAIL: allowlist missing: $ALLOWLIST" >&2; FAIL=1; }

BASELINE="$(sed -n 's/^#[[:space:]]*baseline_count:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$ALLOWLIST" | head -n 1)"
[ -n "$BASELINE" ] || fail "allowlist has no '# baseline_count: <n>' header"

COUNT="$(grep -v '^[[:space:]]*#' "$ALLOWLIST" | grep -c . || true)"

# Paths that are frozen and therefore exempt from the lib requirement.
is_allowlisted() { # <path>
  grep -qxF -- "$1" "$ALLOWLIST"
}

# Exact-path exemption for the production CLI (never basename/glob).
is_production_cli() { # <path>
  [ "$1" = "$PROD_CLI" ]
}

sources_lib() { # <path>
  grep -qE '^[[:space:]]*(\.[[:space:]]|source[[:space:]])[^#]*verify-lib\.sh' "$1" 2>/dev/null
}

# scan_runners <path...> -> prints every non-allowlisted runner that does not
# source the shared lib (the lib itself defines, it does not source).
scan_runners() {
  local f
  for f in "$@"; do
    [ -n "$f" ] || continue
    [ "$f" = "$LIB" ] && continue
    is_production_cli "$f" && continue
    is_allowlisted "$f" && continue
    sources_lib "$f" && continue
    printf '%s\n' "$f"
  done
}

# --- real scan ------------------------------------------------------------
mapfile -t RUNNERS < <(git ls-files 'scripts/verify-*.sh')
[ "${#RUNNERS[@]}" -gt 0 ] || fail "git ls-files found no evidence runners"

NONCOMPLIANT="$(scan_runners "${RUNNERS[@]}")"
RUNNERS_NONCOMPLIANT=0
if [ -n "$NONCOMPLIANT" ]; then
  RUNNERS_NONCOMPLIANT="$(printf '%s\n' "$NONCOMPLIANT" | grep -c . || true)"
  fail "runners missing 'source scripts/verify-lib.sh': $(printf '%s\n' "$NONCOMPLIANT" | paste -sd, -)"
fi
echo "RUNNERS_NONCOMPLIANT=$RUNNERS_NONCOMPLIANT"

# --- evidence runner fix-commit pin guard (#3642) -------------------------
# Any new runner that derives its fix commit from git history must be blocked
# here, so it cannot regress the pinned-fix-commit baseline (#3434/#3436).
EVIDENCE_PINS_PASS=0
PINS_OUT="$(bash "$ROOT/scripts/check-evidence-pins.sh" 2>&1)"
PINS_RC=$?
if [ "$PINS_RC" = "0" ] && printf '%s\n' "$PINS_OUT" | grep -q '^RESULT: PASS$'; then
  EVIDENCE_PINS_PASS=1
else
  fail "check-evidence-pins.sh failed (rc=$PINS_RC): $(printf '%s\n' "$PINS_OUT" | tail -n 3 | paste -sd' ' -)"
fi
echo "EVIDENCE_PINS_PASS=$EVIDENCE_PINS_PASS"

# --- allowlist freeze (may only shrink) ----------------------------------
[ -n "$BASELINE" ] || BASELINE=0
echo "ALLOWLIST_BASELINE=$BASELINE"
echo "ALLOWLIST_COUNT=$COUNT"
ALLOWLIST_SHRINK_OK=0
if [ "$COUNT" -le "$BASELINE" ]; then
  ALLOWLIST_SHRINK_OK=1
else
  fail "allowlist grew: COUNT=$COUNT > BASELINE=$BASELINE (only shrink)"
fi
echo "ALLOWLIST_SHRINK_OK=$ALLOWLIST_SHRINK_OK"

# --- negative proof: an unlisted runner without the lib must be flagged ---
rm -rf "$WORK"
mkdir -p "$WORK"
cat > "$WORK/noncompliant.sh" <<'RUNNER'
#!/usr/bin/env bash
# Temporary fixture: legacy-style runner that hand-writes tokens and never
# sources scripts/verify-lib.sh. The scanner MUST flag it.
echo "FIXTURE_ALPHA=1"
echo "RESULT: PASS"
RUNNER
cat > "$WORK/compliant.sh" <<'RUNNER'
#!/usr/bin/env bash
# shellcheck source=../../../scripts/verify-lib.sh
. "$(git rev-parse --show-toplevel)/scripts/verify-lib.sh"
verify_lib_provenance 3046
verify_lib_finish 3046 --plan scripts/tests/fixtures/contract-tokens/plan-ok.md
RUNNER

UNLISTED_FAIL=0
FLAGGED="$(scan_runners "$WORK/noncompliant.sh")"
if [ "$FLAGGED" = "$WORK/noncompliant.sh" ]; then
  UNLISTED_FAIL=1
else
  fail "scanner missed an unlisted runner that does not source the lib"
fi
echo "UNLISTED_FAIL=$UNLISTED_FAIL"

# extra invariant (no dedicated token): a compliant runner is not flagged
CLEAN="$(scan_runners "$WORK/compliant.sh")"
if [ -n "$CLEAN" ]; then
  fail "scanner flagged a compliant runner: $CLEAN"
fi

# #3473: exact-path production CLI exemption must hold and must not widen.
cat > "$WORK/verify-request.sh" <<'RUNNER'
#!/usr/bin/env bash
# Lookalike fixture in tmp/: same basename, not the production CLI path.
echo "LOOKALIKE=1"
RUNNER
EXEMPT_CLI_OK=0
PROD_FLAGGED="$(scan_runners "$PROD_CLI")"
LOOKALIKE_FLAGGED="$(scan_runners "$WORK/verify-request.sh")"
if [ -z "$PROD_FLAGGED" ] && [ "$LOOKALIKE_FLAGGED" = "$WORK/verify-request.sh" ]; then
  EXEMPT_CLI_OK=1
else
  fail "production CLI exemption broken: prod=${PROD_FLAGGED:-<empty>} lookalike=${LOOKALIKE_FLAGGED:-<empty>}"
fi
echo "EXEMPT_CLI_OK=$EXEMPT_CLI_OK"
rm -rf "$WORK"

echo "SELFTEST_EXIT=$FAIL"
if [ "$FAIL" = "0" ]; then
  verify_lib_result pass
  exit 0
fi
verify_lib_result fail
exit 1
