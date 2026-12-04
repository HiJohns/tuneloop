#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_verify_lib_finish.sh — end-to-end checks for
# scripts/verify-lib.sh (#3046).
#
# Covers: provenance first line, RESULT last line, contract reconciliation
# passing/failing through the shared tail, `tmp/` artifact rejection, and the
# verify_lib_emit form guard.
#
# Usage: bash scripts/tests/test_verify_lib_finish.sh
# Exit: 0 all assertions pass, 1 assertion failed.
# =============================================================================
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT" || exit 2

# shellcheck source=../verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

FIX="scripts/tests/fixtures/contract-tokens"
RUNNER="$FIX/runner-fixture.sh"
FAIL=0
WORK="$ROOT/tmp/selftest-3046-verify-lib"

fail() { echo "FAIL: $*" >&2; FAIL=1; }
rm -rf "$WORK"
mkdir -p "$WORK"

verify_lib_provenance 3046

# --- 1. reconciled runner exits 0 and ends with RESULT: PASS --------------
OK_OUT="$(bash "$RUNNER" ok 2>&1)"
OK_RC=$?
if [ "$OK_RC" = "0" ]; then
  echo "LIB_PASS_EXIT=0"
else
  fail "ok runner: expected exit 0, got $OK_RC"
  printf '%s\n' "$OK_OUT" >&2
  echo "LIB_PASS_EXIT=$OK_RC"
fi

# --- 2. provenance is the FIRST artifact line ----------------------------
LIB_PROVENANCE_LINE=0
FIRST_LINE="$(printf '%s\n' "$OK_OUT" | head -n 1)"
if printf '%s\n' "$FIRST_LINE" \
     | grep -qE '^#[[:space:]]+build=1\.0\.[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+commit=[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+dirty=(true|false)'; then
  LIB_PROVENANCE_LINE=1
else
  fail "provenance line missing/invalid: $FIRST_LINE"
fi
echo "LIB_PROVENANCE_LINE=$LIB_PROVENANCE_LINE"

# --- 3. RESULT is the LAST artifact line ---------------------------------
LAST_LINE="$(printf '%s\n' "$OK_OUT" | tail -n 1)"
LIB_RESULT_LINE=0
if [ "$LAST_LINE" = "RESULT: PASS" ]; then
  LIB_RESULT_LINE=1
else
  fail "last line is not 'RESULT: PASS': $LAST_LINE"
fi
echo "LIB_RESULT_LINE=$LIB_RESULT_LINE"

# --- 4. contract violation propagates (missing token -> exit 1) ----------
MISS_OUT="$(bash "$RUNNER" miss 2>&1)"
MISS_RC=$?
if [ "$MISS_RC" = "1" ] \
   && printf '%s\n' "$MISS_OUT" | grep -qF 'MISS:R1:FIXTURE_BETA' \
   && [ "$(printf '%s\n' "$MISS_OUT" | tail -n 1)" = "RESULT: FAIL" ]; then
  LIB_MISS_EXIT=1
else
  fail "miss runner: expected exit 1 + MISS token + RESULT: FAIL (got rc=$MISS_RC)"
  LIB_MISS_EXIT=$MISS_RC
fi
echo "LIB_MISS_EXIT=$LIB_MISS_EXIT"

# --- 5. tmp/ artifacts are rejected -------------------------------------
cat > "$WORK/plan-tmp-artifact.md" <<'PLAN'
## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh ok` | `tmp/selftest-3046-verify-lib/out.txt` | exit 0；含 `FIXTURE_ALPHA=1` | 1 token | tmp 产物被接受 | dev |
PLAN
printf '# build=1.0.abcdef012345 # commit=0123456789abcdef0123456789abcdef01234567 # dirty=false\nFIXTURE_ALPHA=1\n' \
  > "$WORK/out.txt"
TMP_OUT="$(bash -c '. "$1/scripts/verify-lib.sh"; verify_lib_finish 3046 --plan "$2"' _ "$ROOT" "$WORK/plan-tmp-artifact.md" 2>&1)"
TMP_RC=$?
if [ "$TMP_RC" = "1" ] && printf '%s\n' "$TMP_OUT" | grep -qF 'BAD_ARTIFACT:R1:'; then
  echo "LIB_TMP_ARTIFACT_EXIT=1"
else
  fail "tmp artifact: expected exit 1 + BAD_ARTIFACT (got rc=$TMP_RC)"
  echo "LIB_TMP_ARTIFACT_EXIT=$TMP_RC"
fi

# --- 6. extra invariants (no dedicated token) ---------------------------
EMIT_OUT="$(bash -c '. "$1/scripts/verify-lib.sh"; verify_lib_emit BAD_TOKEN' _ "$ROOT" 2>&1)"
EMIT_RC=$?
if [ "$EMIT_RC" = "0" ]; then
  fail "verify_lib_emit accepted an invalid token form"
fi
EMIT_OK_OUT="$(bash -c '. "$1/scripts/verify-lib.sh"; verify_lib_emit FIXTURE_ALPHA=1' _ "$ROOT" 2>&1)"
EMIT_OK_RC=$?
if [ "$EMIT_OK_RC" != "0" ] || [ "$EMIT_OK_OUT" != "FIXTURE_ALPHA=1" ]; then
  fail "verify_lib_emit rejected a valid token: rc=$EMIT_OK_RC out=$EMIT_OK_OUT"
fi
PROSE_OUT="$(bash "$RUNNER" prose 2>&1)"
PROSE_RC=$?
if [ "$PROSE_RC" != "0" ] || ! printf '%s\n' "$PROSE_OUT" | grep -qF 'MANUAL_ROW:R1'; then
  fail "prose row: expected exit 0 + MANUAL_ROW:R1 (got rc=$PROSE_RC)"
fi
MISMATCH_OUT="$(bash "$RUNNER" mismatch 2>&1)"
MISMATCH_RC=$?
if [ "$MISMATCH_RC" != "1" ] || ! printf '%s\n' "$MISMATCH_OUT" | grep -qF 'VALUE_MISMATCH:R1:FIXTURE_BETA'; then
  fail "mismatch row: expected exit 1 + VALUE_MISMATCH (got rc=$MISMATCH_RC)"
fi

echo "SELFTEST_EXIT=$FAIL"
if [ "$FAIL" = "0" ]; then
  verify_lib_result pass
  exit 0
fi
verify_lib_result fail
exit 1
