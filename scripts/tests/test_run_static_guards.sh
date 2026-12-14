#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_run_static_guards.sh — self-test for run-static-guards.sh (#3473)
#
# Four cases:
#   1. normal root with two passing guards -> aggregate PASS (RUN=2, FAILED=0)
#   2. one guard exits 1 -> aggregate FAIL (FAILED=1), exit 1
#   3. a missing guard -> fail-closed (MISSING=1, FAILED>=1), exit 1
#   4. --list reports exactly the two registered guard paths
#
# Usage: bash scripts/tests/test_run_static_guards.sh
# Exit: 0 all cases pass, 1 any case failed.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$ROOT" || exit 2

AGG="$ROOT/scripts/run-static-guards.sh"
WORK="$ROOT/tmp/selftest-3473-guards"
RUN=0
FAIL=0

case_pass() { RUN=$((RUN + 1)); echo "GUARD_SELFTEST_CASE_${RUN}=PASS"; }
case_fail() { RUN=$((RUN + 1)); FAIL=$((FAIL + 1)); echo "GUARD_SELFTEST_CASE_${RUN}=FAIL $1"; }

tok() { printf '%s\n' "${1:-}" | sed -n "s/^$2=//p" | tail -1; }

[ -r "$AGG" ] || { echo "ERROR: missing aggregator: $AGG" >&2; exit 2; }
rm -rf "$WORK"
mkdir -p "$WORK"

make_guard() { # <root> <relpath> <exit-code>
  local root="$1" rel="$2" code="$3"
  mkdir -p "$root/$(dirname "$rel")"
  cat > "$root/$rel" <<EOF
#!/usr/bin/env bash
echo "FAKE_GUARD_OK=1"
exit $code
EOF
  chmod +x "$root/$rel"
}

# 1) normal root: two passing guards
NORMAL="$WORK/normal"
make_guard "$NORMAL" "scripts/tests/test_verify_heavy_lock_dir.sh" 0
make_guard "$NORMAL" "scripts/tests/test_verify_runners_use_lib.sh" 0
out="$(bash "$AGG" --root "$NORMAL" 2>&1)"; rc=$?
if [ "$rc" = "0" ] \
   && [ "$(tok "$out" GUARDS_LISTED)" = "2" ] \
   && [ "$(tok "$out" GUARDS_RUN)" = "2" ] \
   && [ "$(tok "$out" GUARDS_FAILED)" = "0" ] \
   && [ "$(tok "$out" GUARDS_MISSING)" = "0" ] \
   && printf '%s\n' "$out" | grep -qx 'RESULT: PASS'; then
  case_pass
else
  case_fail "normal rc=$rc out=$(printf '%s' "$out" | tr '\n' ';')"
fi

# 2) one guard exits 1: must fail closed
BROKEN="$WORK/broken"
make_guard "$BROKEN" "scripts/tests/test_verify_heavy_lock_dir.sh" 0
make_guard "$BROKEN" "scripts/tests/test_verify_runners_use_lib.sh" 1
out="$(bash "$AGG" --root "$BROKEN" 2>&1)"; rc=$?
if [ "$rc" = "1" ] \
   && [ "$(tok "$out" GUARDS_RUN)" = "2" ] \
   && [ "$(tok "$out" GUARDS_FAILED)" = "1" ] \
   && printf '%s\n' "$out" | grep -qx 'RESULT: FAIL'; then
  case_pass
else
  case_fail "broken rc=$rc out=$(printf '%s' "$out" | tr '\n' ';')"
fi

# 3) missing guard: reported as missing, not silently skipped
MISSING="$WORK/missing"
make_guard "$MISSING" "scripts/tests/test_verify_heavy_lock_dir.sh" 0
out="$(bash "$AGG" --root "$MISSING" 2>&1)"; rc=$?
if [ "$rc" = "1" ] \
   && [ "$(tok "$out" GUARDS_MISSING)" = "1" ] \
   && [ "$(tok "$out" GUARDS_FAILED)" = "1" ] \
   && printf '%s\n' "$out" | grep -qx 'RESULT: FAIL'; then
  case_pass
else
  case_fail "missing rc=$rc out=$(printf '%s' "$out" | tr '\n' ';')"
fi

# 4) --list exposes exactly the two registered guards
list_out="$(bash "$AGG" --list 2>&1)"; rc=$?
list_count="$(printf '%s\n' "$list_out" | grep -c . || true)"
if [ "$rc" = "0" ] && [ "$list_count" = "2" ] \
   && printf '%s\n' "$list_out" | grep -qx 'scripts/tests/test_verify_heavy_lock_dir.sh' \
   && printf '%s\n' "$list_out" | grep -qx 'scripts/tests/test_verify_runners_use_lib.sh'; then
  case_pass
else
  case_fail "list rc=$rc count=$list_count out=$(printf '%s' "$list_out" | tr '\n' ';')"
fi

rm -rf "$WORK"

echo "GUARD_SELFTEST_CASES_RUN=$RUN"
echo "GUARD_SELFTEST_CASES_FAIL=$FAIL"
if [ "$FAIL" = "0" ] && [ "$RUN" = "4" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL"
exit 1
