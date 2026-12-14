#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_check_evidence_pins.sh — self-test for
# scripts/check-evidence-pins.sh (#3434).
#
# Five fixtures prove each guard rule is falsifiable (a guard that always
# reports PASS must fail here):
#   F1 unpinned history derivation not in allowlist -> VIOLATION:UNPINNED_DERIVE
#   F2 derivation with explicit marker              -> exit 0
#   F3 pin + derivation coexist                     -> VIOLATION:PIN_WITH_DERIVE
#   F4 allowlist entry with no derivation           -> VIOLATION:ALLOWLIST_STALE
#   F5 pin differs from evidence provenance mode    -> VIOLATION:BASELINE_MISMATCH
#
# Usage: bash scripts/tests/test_check_evidence_pins.sh
# Exit: 0 all assertions pass, 1 assertion failed.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 2

# shellcheck source=../verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

GUARD="$ROOT/scripts/check-evidence-pins.sh"
WORK="$ROOT/tmp/selftest-3434-pins"
FAIL=0

fail() { echo "FAIL: $*" >&2; FAIL=1; }

verify_lib_provenance 3434

rm -rf "$WORK"
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

[ -x "$GUARD" ] || fail "guard is missing or not executable: $GUARD"

make_repo() { # <dir>
  local d="$1"
  mkdir -p "$d/scripts" "$d/docs/evidence"
  git -C "$d" init -q
  git -C "$d" config user.email selftest@example.invalid
  git -C "$d" config user.name selftest
  git -C "$d" config commit.gpgsign false
}

commit_repo() { # <dir> <message> [--allow-empty]
  local d="$1" msg="$2" extra="${3:-}"
  git -C "$d" add -A
  if [ "$extra" = "--allow-empty" ]; then
    git -C "$d" commit -q --allow-empty -m "$msg"
  else
    git -C "$d" commit -q -m "$msg"
  fi
}

write_allowlist() { # <file> [entries...]
  local file="$1"
  shift
  {
    printf '# baseline_count: %s\n' "$#"
    local e
    for e in "$@"; do
      printf '%s\n' "$e"
    done
  } > "$file"
}

run_guard() { # <dir>
  local d="$1"
  bash "$GUARD" --root "$d" --allowlist "$d/allowlist.txt" 2>&1
}

# ---------------------------------------------------------------------------
# F1: unpinned derivation not in allowlist -> VIOLATION:UNPINNED_DERIVE
# ---------------------------------------------------------------------------
D="$WORK/f1"
make_repo "$D"
cat > "$D/scripts/verify-9901.sh" <<'SH'
#!/usr/bin/env bash
FIX_REF="$(git log -1 --format=%H --grep="^fix(issue-9901)" 2>/dev/null || true)"
SH
write_allowlist "$D/allowlist.txt"
commit_repo "$D" "f1"
OUT="$(run_guard "$D")"
RC=$?
FIXTURE_UNPINNED_RED=0
if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'VIOLATION:UNPINNED_DERIVE'; then
  FIXTURE_UNPINNED_RED=1
else
  fail "F1 expected exit 1 + UNPINNED_DERIVE (rc=$RC, out=$OUT)"
fi
echo "FIXTURE_UNPINNED_RED=$FIXTURE_UNPINNED_RED"

# ---------------------------------------------------------------------------
# F2: explicit marker exempts the derivation line -> exit 0
# ---------------------------------------------------------------------------
D="$WORK/f2"
make_repo "$D"
cat > "$D/scripts/verify-9902.sh" <<'SH'
#!/usr/bin/env bash
FIX_REF="$(git log -1 --format=%H --grep="^fix(issue-9902)" 2>/dev/null || true)" # hist-derive:allow reason=fixture
SH
write_allowlist "$D/allowlist.txt"
commit_repo "$D" "f2"
OUT="$(run_guard "$D")"
RC=$?
FIXTURE_MARKER_EXEMPT=0
if [ "$RC" = "0" ]; then
  FIXTURE_MARKER_EXEMPT=1
else
  fail "F2 expected exit 0 with marker (rc=$RC, out=$OUT)"
fi
echo "FIXTURE_MARKER_EXEMPT=$FIXTURE_MARKER_EXEMPT"

# ---------------------------------------------------------------------------
# F3: pin and derivation coexist -> VIOLATION:PIN_WITH_DERIVE
# ---------------------------------------------------------------------------
D="$WORK/f3"
make_repo "$D"
commit_repo "$D" "f3-base" --allow-empty
BASE_SHA="$(git -C "$D" rev-parse HEAD)"
cat > "$D/scripts/verify-9903.sh" <<SH
#!/usr/bin/env bash
FIX_COMMIT_PIN="$BASE_SHA"
FIX_REF="\$(git log -1 --format=%H --grep="^fix(issue-9903)" 2>/dev/null || true)"
SH
write_allowlist "$D/allowlist.txt"
commit_repo "$D" "f3"
OUT="$(run_guard "$D")"
RC=$?
FIXTURE_PIN_AND_DERIVE_RED=0
if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'VIOLATION:PIN_WITH_DERIVE'; then
  FIXTURE_PIN_AND_DERIVE_RED=1
else
  fail "F3 expected exit 1 + PIN_WITH_DERIVE (rc=$RC, out=$OUT)"
fi
echo "FIXTURE_PIN_AND_DERIVE_RED=$FIXTURE_PIN_AND_DERIVE_RED"

# ---------------------------------------------------------------------------
# F4: allowlist lists a runner with no derivation -> VIOLATION:ALLOWLIST_STALE
# ---------------------------------------------------------------------------
D="$WORK/f4"
make_repo "$D"
cat > "$D/scripts/verify-9904.sh" <<'SH'
#!/usr/bin/env bash
echo "already pinned"
SH
write_allowlist "$D/allowlist.txt" "scripts/verify-9904.sh"
commit_repo "$D" "f4"
OUT="$(run_guard "$D")"
RC=$?
FIXTURE_STALE_RED=0
if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'VIOLATION:ALLOWLIST_STALE'; then
  FIXTURE_STALE_RED=1
else
  fail "F4 expected exit 1 + ALLOWLIST_STALE (rc=$RC, out=$OUT)"
fi
echo "FIXTURE_STALE_RED=$FIXTURE_STALE_RED"

# ---------------------------------------------------------------------------
# F5: pin differs from docs/evidence/<N> provenance mode -> BASELINE_MISMATCH
# ---------------------------------------------------------------------------
D="$WORK/f5"
make_repo "$D"
printf 'seed\n' > "$D/README"
commit_repo "$D" "f5-baseline"
BASELINE_SHA="$(git -C "$D" rev-parse HEAD)"
printf 'second\n' >> "$D/README"
commit_repo "$D" "f5-pin"
PIN_SHA="$(git -C "$D" rev-parse HEAD)"
mkdir -p "$D/docs/evidence/9904"
printf '# build=1.0.abcdef123456 # commit=%s # dirty=false\n' "$BASELINE_SHA" > "$D/docs/evidence/9904/R1.txt"
cat > "$D/scripts/verify-9904.sh" <<SH
#!/usr/bin/env bash
FIX_COMMIT_PIN="$PIN_SHA"
SH
write_allowlist "$D/allowlist.txt"
commit_repo "$D" "f5"
OUT="$(run_guard "$D")"
RC=$?
FIXTURE_BASELINE_RED=0
if [ "$RC" = "1" ] && printf '%s\n' "$OUT" | grep -qF 'BASELINE_MISMATCH'; then
  FIXTURE_BASELINE_RED=1
else
  fail "F5 expected exit 1 + BASELINE_MISMATCH (rc=$RC, out=$OUT)"
fi
echo "FIXTURE_BASELINE_RED=$FIXTURE_BASELINE_RED"

echo "SELFTEST_EXIT=$FAIL"
if [ "$FAIL" = "0" ]; then
  verify_lib_result pass
  exit 0
fi
verify_lib_result fail
exit 1
