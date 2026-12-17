#!/usr/bin/env bash
# Offline fixture tests for scripts/migrate-3568-site-member-cusperm.sh.
# Never touches IAM/network. Prints MIGRATE_* contract tokens.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIGRATE="$REPO_ROOT/scripts/migrate-3568-site-member-cusperm.sh"
mkdir -p "$REPO_ROOT/tmp"
TMP_DIR="$(mktemp -d "$REPO_ROOT/tmp/test-migrate-3568.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS: $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
check() { # desc actual expected
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi
}

run_fixture() { # text [extra args...]
  local text="$1"; shift
  local f="$TMP_DIR/fixture.txt"
  printf '%s\n' "$text" > "$f"
  bash "$MIGRATE" --fixture "$f" "$@" 2>&1
}

# --- 1. clear delete bit only (u1: 8 → 0), dry-run --------------------------
OUT="$(run_fixture 'u1|a@b|8')"; RC=$?
check "u1 exit" "$RC" "0"
echo "$OUT" | grep -q '^ACTION=UPDATE uid=u1 email=a@b old_perm=8 new_perm=0$' && ok "u1 action" || bad "u1 action: $(echo "$OUT" | grep '^ACTION=' | head -1)"
PLAN_UPDATES_OK=0
echo "$OUT" | grep -q '^PLAN_UPDATES=1$' && PLAN_UPDATES_OK=1 && ok "PLAN_UPDATES=1" || bad "PLAN_UPDATES=1"
DRY_RUN_WRITES="$(echo "$OUT" | sed -n 's/^DB_WRITES=//p' | head -1)"
check "dry-run DB_WRITES" "${DRY_RUN_WRITES:-missing}" "0"
echo "$OUT" | grep -q '^RESULT: PASS$' && ok "u1 RESULT PASS" || bad "u1 RESULT PASS"
NORMAL_BAD_ROW="$(echo "$OUT" | sed -n 's/^BAD_ROW=//p' | head -1)"
DELETE_BIT_CLEARED=0
echo "$OUT" | grep -q 'new_perm=0' && DELETE_BIT_CLEARED=1

# --- 2. skip already-clean row (u2: 1024), idempotent -----------------------
OUT2="$(run_fixture 'u2|b@b|1024')"; RC=$?
check "u2 exit" "$RC" "0"
echo "$OUT2" | grep -q '^ACTION=SKIP uid=u2 email=b@b old_perm=1024$' && ok "u2 skip" || bad "u2 skip"
SKIPPED_OK=0
echo "$OUT2" | grep -q '^SKIPPED=1$' && SKIPPED_OK=1 && ok "SKIPPED=1" || bad "SKIPPED=1"
OUT2B="$(run_fixture 'u1|a@b|0')"; RC=$?
IDEMPOTENT=0
if [ "$RC" = "0" ] && echo "$OUT2B" | grep -q '^ACTION=SKIP uid=u1 email=a@b old_perm=0$' && echo "$OUT2B" | grep -q '^PLAN_UPDATES=0$'; then
  IDEMPOTENT=1; ok "idempotent skip"
else
  bad "idempotent skip"
fi

# --- 3. other bits preserved (u3: 1032 → 1024) ------------------------------
OUT3="$(run_fixture 'u3|c@c|1032')"; RC=$?
check "u3 exit" "$RC" "0"
OTHER_PRESERVED=0
if echo "$OUT3" | grep -q '^ACTION=UPDATE uid=u3 email=c@c old_perm=1032 new_perm=1024$'; then
  OTHER_PRESERVED=1; ok "other bits preserved"
else
  bad "other bits preserved: $(echo "$OUT3" | grep '^ACTION=' | head -1)"
fi

# --- 4. malformed rows → exit 3, zero writes --------------------------------
OUT4="$(run_fixture 'u4|a@b')"; RC4=$?
check "short row exit" "$RC4" "3"
echo "$OUT4" | grep -q '^BAD_ROW=1$' && ok "short row BAD_ROW" || bad "short row BAD_ROW"
echo "$OUT4" | grep -q '^DB_WRITES=0$' && ok "malformed no write" || bad "malformed no write"
OUT5="$(run_fixture 'u5|a@b|not-a-number')"; RC5=$?
check "non-numeric perm exit" "$RC5" "3"
grep_bad_perm=0
echo "$OUT5" | grep -q '^BAD_PERM=not-a-number$' && grep_bad_perm=1
check "non-numeric BAD_PERM" "$grep_bad_perm" "1"
MALFORMED_EXIT=0
[ "$RC4" = "3" ] && [ "$RC5" = "3" ] && MALFORMED_EXIT=3

# --- 5. confirmation gates --------------------------------------------------
bash "$MIGRATE" --yes > "$TMP_DIR/yes-no-confirm.txt" 2>&1; RC=$?
check "--yes without confirm exit" "$RC" "2"
grep -q '^APPLY_CONFIRM_MISMATCH=1$' "$TMP_DIR/yes-no-confirm.txt" && ok "confirm required" || bad "confirm required"
grep -q '^DB_WRITES=0$' "$TMP_DIR/yes-no-confirm.txt" && ok "no write on missing confirm" || bad "no write on missing confirm"
CONFIRM_REQUIRED=0
if [ "$RC" = "2" ] && grep -q '^APPLY_CONFIRM_MISMATCH=1$' "$TMP_DIR/yes-no-confirm.txt"; then CONFIRM_REQUIRED=1; fi

printf 'u1|a@b|8\n' > "$TMP_DIR/f.txt"
bash "$MIGRATE" --fixture "$TMP_DIR/f.txt" --yes > "$TMP_DIR/fixture-yes.txt" 2>&1; RC_FY=$?
check "fixture+yes exit" "$RC_FY" "2"
FIXTURE_APPLY_REJECTED=0
if [ "$RC_FY" = "2" ] && grep -q '^DB_WRITES=0$' "$TMP_DIR/fixture-yes.txt"; then FIXTURE_APPLY_REJECTED=1; fi

OUT6="$(run_fixture 'u1|a@b|8' --confirm-rows 9)"; RC6=$?
check "wrong confirm exit" "$RC6" "2"
echo "$OUT6" | grep -q '^APPLY_CONFIRM_MISMATCH=1$' && ok "wrong confirm mismatch" || bad "wrong confirm mismatch"
echo "$OUT6" | grep -q '^DB_WRITES=0$' && ok "wrong confirm no write" || bad "wrong confirm no write"

# --- summary tokens ---------------------------------------------------------
echo "MIGRATE_PLAN_UPDATES=$PLAN_UPDATES_OK"
echo "MIGRATE_SKIPPED=$SKIPPED_OK"
echo "MIGRATE_BAD_ROW=${NORMAL_BAD_ROW:-1}"
echo "MIGRATE_MALFORMED_EXIT=$MALFORMED_EXIT"
echo "MIGRATE_DRY_RUN_WRITES=${DRY_RUN_WRITES:-1}"
echo "MIGRATE_DELETE_BIT_CLEARED=$DELETE_BIT_CLEARED"
echo "MIGRATE_OTHER_BITS_PRESERVED=$OTHER_PRESERVED"
echo "MIGRATE_IDEMPOTENT=$IDEMPOTENT"
echo "MIGRATE_CONFIRM_REQUIRED=$CONFIRM_REQUIRED"
echo "MIGRATE_FIXTURE_APPLY_REJECTED=$FIXTURE_APPLY_REJECTED"
if [ "$FAIL" = "0" ]; then
  echo "MIGRATE_RESULT_PASS=1"
  echo "PASS_COUNT=$PASS FAIL_COUNT=$FAIL"
  exit 0
fi
echo "MIGRATE_RESULT_PASS=0"
echo "PASS_COUNT=$PASS FAIL_COUNT=$FAIL"
exit 1
