#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3590.sh — evidence runner for #3590
#   ref_code referrer lookup must exclude soft-deleted / status=deleted accounts.
#
# 用法：
#   bash scripts/verify-3590.sh r1   # PostRegister ref_code deleted filter
#   bash scripts/verify-3590.sh r2   # grantRegistrationRewards deleted filter
#   bash scripts/verify-3590.sh r3   # go build + regression + fixture guard + static guard
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 唯一源是计划 `## Evidence Contract`）。
#   * 重命令逐条经 heavy-run.sh --scope host 走 host 锁，锁只包单条命令。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR:not-a-git-repo" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3590
OUT_DIR="docs/evidence/$ISSUE"
PLAN="$OUT_DIR/plan.md"
HELPER_FILE="backend/handlers/registration_helpers.go"
AUTH_FILE="backend/handlers/auth.go"
FIXTURE_GUARD="scripts/check-test-fixtures.sh"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR:heavy-run.sh-not-executable:$HEAVY_RUN" >&2; exit 2; }

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3590}"
case "$TUNELOOP_TEST_DB" in
  tuneloop_test|tuneloop_test_*) ;;
  *) echo "ERROR:TUNELOOP_TEST_DB must match ^tuneloop_test(_[a-z0-9_]+)?\$ (got $TUNELOOP_TEST_DB)" >&2; exit 2 ;;
esac

WORK="$(mktemp -d "/home/coder/tmp/verify-$ISSUE-XXXXXX")" || { echo "ERROR:workdir-create-failed" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT_DIR"

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else ACTUAL + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  [ -n "$actual" ] || actual=0
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=$actual"
    fail "$token expected=$expected actual=$actual"
  fi
}

# heavy <timeout> <cwd> <cmd...> — one heavy command under the host lock.
heavy() {
  local tmo="$1" cwd="$2"
  shift 2
  local quoted
  quoted="$(printf '%q ' "$@")"
  bash "$HEAVY_RUN" --scope host --timeout "$tmo" -- bash -c "cd $(printf '%q' "$cwd") && exec $quoted"
}

# tok <log> TOKEN — last emitted value of a test token.
tok() {
  grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | tail -1 | sed -E "s/.*$2=//"
}

# heavy_test <timeout> <cwd> <cmd...> — one heavy test command with test DB env.
heavy_test() {
  local tmo="$1" cwd="$2"
  shift 2
  local quoted
  quoted="$(printf '%q ' env POSTGRES_HOST="$POSTGRES_HOST" POSTGRES_PORT="$POSTGRES_PORT" \
    POSTGRES_USER="$POSTGRES_USER" POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
    TUNELOOP_TEST_DB="$TUNELOOP_TEST_DB" "$@")"
  bash "$HEAVY_RUN" --scope host --timeout "$tmo" -- bash -c "cd $(printf '%q' "$cwd") && exec $quoted"
}

# ---------------------------------------------------------------------------
# R1 — PostRegister: deleted referrer (both / status-only / deleted_at-only)
#      is rejected; active referrer still creates Referral + rewards.
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r1.log" rc
  heavy_test 1800 "$REPO/backend" \
    go test ./handlers -run '^TestReferralDeletedFilter3590PostRegister$' -count=1 -v >"$log" 2>&1
  rc=$?
  grep -E '^(=== RUN|--- (PASS|FAIL|SKIP):|PASS|FAIL|ok )|R1_' "$log" || true
  printf 'R1_GO_TEST_EXIT=%s\n' "$rc"

  want R1_DELETED_BOTH_REJECTED 1 "$(tok "$log" R1_DELETED_BOTH_REJECTED)"
  want R1_STATUS_ONLY_REJECTED 1 "$(tok "$log" R1_STATUS_ONLY_REJECTED)"
  want R1_DELETED_AT_ONLY_REJECTED 1 "$(tok "$log" R1_DELETED_AT_ONLY_REJECTED)"
  want R1_ACTIVE_REF_ACCEPTED 1 "$(tok "$log" R1_ACTIVE_REF_ACCEPTED)"
  want R1_GO_TEST_EXIT 0 "$rc"
  local ok=0
  [ "$rc" = "0" ] && [ "$FAILED" = "0" ] && ok=1
  want R1_OK 1 "$ok"
}

# ---------------------------------------------------------------------------
# R2 — syncLocalUserAndRewards -> grantRegistrationRewards: deleted referrer
#      rejected; active referrer still creates Referral + rewards.
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r2.log" rc
  heavy_test 1800 "$REPO/backend" \
    go test ./handlers -run '^TestReferralDeletedFilter3590GrantRewards$' -count=1 -v >"$log" 2>&1
  rc=$?
  grep -E '^(=== RUN|--- (PASS|FAIL|SKIP):|PASS|FAIL|ok )|R2_' "$log" || true
  printf 'R2_GO_TEST_EXIT=%s\n' "$rc"

  want R2_DELETED_REF_REJECTED 1 "$(tok "$log" R2_DELETED_REF_REJECTED)"
  want R2_ACTIVE_REF_ACCEPTED 1 "$(tok "$log" R2_ACTIVE_REF_ACCEPTED)"
  want R2_GO_TEST_EXIT 0 "$rc"
  local ok=0
  [ "$rc" = "0" ] && [ "$FAILED" = "0" ] && ok=1
  want R2_OK 1 "$ok"
}

# detect_static <helpers.go> <auth.go> — return 0 when the live-referrer static
# guards hold, 1 otherwise.
detect_static() {
  local helper="$1" auth="$2"
  local body hf both unfiltered
  body="$(awk '/^func findActiveReferrerByRefCode\(/{f=1} f{print} f&&/^}/{exit}' "$helper")"
  hf=0
  if printf '%s\n' "$body" | grep -qF 'findActiveReferrerByRefCode' \
    && printf '%s\n' "$body" | grep -qF 'deleted_at IS NULL' \
    && printf '%s\n' "$body" | grep -qF 'status <>'; then
    hf=1
  fi
  both=0
  if grep -qF 'findActiveReferrerByRefCode(h.db, req.Ref)' "$auth" \
    && grep -qF 'findActiveReferrerByRefCode(db, form.Ref)' "$helper"; then
    both=1
  fi
  unfiltered="$(grep -c 'Where("ref_code = ?"' "$auth" "$helper" 2>/dev/null | awk -F: '{s+=$NF} END{print s+0}')"
  [ "$hf" = "1" ] && [ "$both" = "1" ] && [ "$unfiltered" = "0" ]
}

# ---------------------------------------------------------------------------
# R3 — go build + targeted regression + fixture guard + static guards
#      (including a negative control copy that must be detected red).
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2

  local build_log="$WORK/r3-build.log" build_rc
  heavy 1800 "$REPO/backend" go build ./... >"$build_log" 2>&1
  build_rc=$?
  tail -20 "$build_log" || true
  printf 'R3_BUILD_EXIT=%s\n' "$build_rc"

  local reg_log="$WORK/r3-regression.log" reg_rc
  heavy_test 1800 "$REPO/backend" \
    go test ./handlers -run '^(TestPostRegister_RefConsumption|TestGiftRegistration)$' -count=1 -v >"$reg_log" 2>&1
  reg_rc=$?
  grep -E '^(=== RUN|--- (PASS|FAIL|SKIP):|PASS|FAIL|ok )' "$reg_log" || true
  printf 'R3_REGRESSION_EXIT=%s\n' "$reg_rc"

  local guard_log="$WORK/r3-fixture-guard.log" guard_rc
  bash "$REPO/$FIXTURE_GUARD" >"$guard_log" 2>&1
  guard_rc=$?
  grep -E '^(SCANNED=|GRANDFATHER=|CONN=|DDL=|TRUNCATE=|VIOLATIONS=|VIOLATION:|RESULT:)' "$guard_log" || true
  printf 'R3_FIXTURE_GUARD_EXIT=%s\n' "$guard_rc"

  local hf=0 both=0 unfiltered=0
  if detect_static "$HELPER_FILE" "$AUTH_FILE"; then
    hf=1
    both=1
    unfiltered=0
  else
    # Report each sub-guard independently so the failing token is visible.
    local body
    body="$(awk '/^func findActiveReferrerByRefCode\(/{f=1} f{print} f&&/^}/{exit}' "$HELPER_FILE")"
    if printf '%s\n' "$body" | grep -qF 'deleted_at IS NULL' \
      && printf '%s\n' "$body" | grep -qF 'status <>'; then
      hf=1
    fi
    if grep -qF 'findActiveReferrerByRefCode(h.db, req.Ref)' "$AUTH_FILE" \
      && grep -qF 'findActiveReferrerByRefCode(db, form.Ref)' "$HELPER_FILE"; then
      both=1
    fi
    unfiltered="$(grep -c 'Where("ref_code = ?"' "$AUTH_FILE" "$HELPER_FILE" 2>/dev/null | awk -F: '{s+=$NF} END{print s+0}')"
  fi
  printf 'R3_HELPER_FILTER_PRESENT=%s\n' "$hf"
  printf 'R3_BOTH_CALLERS_USE_HELPER=%s\n' "$both"
  printf 'R3_UNFILTERED_REF_QUERY=%s\n' "$unfiltered"

  # Negative control: strip the helper filter in a temporary copy; the same
  # detector must turn red.
  local neg_dir="$WORK/neg" neg_rc
  mkdir -p "$neg_dir" || { fail "negative control: mkdir failed"; neg_rc=0; }
  cp "$HELPER_FILE" "$neg_dir/registration_helpers.go"
  cp "$AUTH_FILE" "$neg_dir/auth.go"
  sed -i 's/ref_code = ? AND deleted_at IS NULL AND status <> ?/ref_code = ?/; s/refCode, "deleted")/refCode)/' \
    "$neg_dir/registration_helpers.go"
  if detect_static "$neg_dir/registration_helpers.go" "$neg_dir/auth.go"; then
    neg_rc=0
  else
    neg_rc=1
  fi
  printf 'R3_NEG_DETECTOR=%s\n' "$neg_rc"

  want R3_BUILD_EXIT 0 "$build_rc"
  want R3_REGRESSION_EXIT 0 "$reg_rc"
  want R3_FIXTURE_GUARD_EXIT 0 "$guard_rc"
  want R3_HELPER_FILTER_PRESENT 1 "$hf"
  want R3_BOTH_CALLERS_USE_HELPER 1 "$both"
  want R3_UNFILTERED_REF_QUERY 0 "$unfiltered"
  want R3_NEG_DETECTOR 1 "$neg_rc"
  local ok=0
  [ "$build_rc" = "0" ] && [ "$reg_rc" = "0" ] && [ "$guard_rc" = "0" ] && [ "$FAILED" = "0" ] && ok=1
  want R3_OK 1 "$ok"
}

case "$MODE" in
  r1) ARTIFACT="$OUT_DIR/R1-postregister-deleted-ref.txt"; runner=run_r1 ;;
  r2) ARTIFACT="$OUT_DIR/R2-grant-rewards-deleted-ref.txt"; runner=run_r2 ;;
  r3) ARTIFACT="$OUT_DIR/R3-build-regression.txt"; runner=run_r3 ;;
esac

BODY="$WORK/body.txt"
"$runner" >"$BODY" 2>&1
MODE_RC=$?
cat "$BODY"
cp "$BODY" "$ARTIFACT"
if [ "$MODE_RC" != "0" ] || [ "$FAILED" != "0" ]; then
  verify_lib_result fail | tee -a "$ARTIFACT"
  exit 1
fi
RECON="$WORK/reconcile.txt"
verify_lib_finish "$ISSUE" >"$RECON" 2>&1
RECON_RC=$?
cat "$RECON" | tee -a "$ARTIFACT"
exit "$RECON_RC"
