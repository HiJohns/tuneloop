#!/usr/bin/env bash
# =============================================================================
# scripts/tests/test_release_data_gate.sh — red/green for the release entry (#3305)
#
# Modes:
#   r1  DML without contract → blocked (plus a clean-fixture control)
#   r2  production refuses --warn-only (flag and WARN_ONLY=1 env), never runs
#       the gate on the refusal path, still enforces without --warn-only,
#       rejects an unknown environment
#   r3  non-production --warn-only passes (RESULT: WARN), without the flag the
#       same fixture still FAILs, the env-var path behaves like the flag
#   r4  Makefile wiring: release -> release-preflight, production target,
#       gate precedes the first build line, fixture/prod make runs are non-zero
#
# Prints only `NAME=VALUE` facts (integer values) plus a final
# `RESULT=PASS|FAIL` line. No `make release` is ever invoked (it would deploy
# to prerelease); only `release-preflight` and `make -n release` are used.
#
# Usage: bash scripts/tests/test_release_data_gate.sh [r1|r2|r3|r4|all]
# =============================================================================
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
GATE="$REPO_ROOT/scripts/release-data-gate.sh"
MAKEFILE="$REPO_ROOT/Makefile"

MODE="${1:-all}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *) echo "ERROR: unknown mode: $MODE (expect r1|r2|r3|r4|all)" >&2; exit 2 ;;
esac

RC=0
bad() { echo "FAIL: $*"; RC=1; }

mkdir -p "$REPO_ROOT/tmp" 2>/dev/null || true
WORK="$(mktemp -d "$REPO_ROOT/tmp/rdg-test.XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# --- fixtures ---------------------------------------------------------------
# repo:  BASE = schema-only commit, HEAD = commit that adds a DML migration;
#        no VERSION and no docs/ops/releases/ → manifest/contract are missing.
# clean: BASE only, HEAD = BASE → empty migration diff (control: the gate is not
#        permanently red).
make_repo_fixture() { # <dir> <with-dml:0|1>
  local dir="$1" with_dml="$2"
  mkdir -p "$dir/backend/database/migrations"
  (
    cd "$dir" || exit 2
    git init -q
    git config user.email test@example.com
    git config user.name test
    cat > backend/database/migrations/001_base.up.sql <<'SQL'
CREATE TABLE IF NOT EXISTS base (id uuid PRIMARY KEY);
SQL
    git add . >/dev/null && git commit -qm base
    if [ "$with_dml" = "1" ]; then
      cat > backend/database/migrations/002_data.up.sql <<'SQL'
UPDATE base SET name = 'x' WHERE name IS NULL;
SQL
      git add . >/dev/null && git commit -qm data
    fi
  ) || return 2
}

make_repo_fixture "$WORK/repo" 1 || exit 2
make_repo_fixture "$WORK/clean" 0 || exit 2
REPO="$WORK/repo"
CLEAN="$WORK/clean"
BASE="$(git -C "$REPO" rev-parse HEAD~1)"
CLEAN_BASE="$(git -C "$CLEAN" rev-parse HEAD)"

run_gate() { bash "$GATE" "$@" 2>&1; }
rc_of() { # <command...> ; prints output, sets LAST_RC
  LAST_OUT="$("$@" 2>&1)"
  LAST_RC=$?
}

has() { printf '%s\n' "$1" | grep -qF -- "$2"; }
count_result_lines() { printf '%s\n' "$1" | grep -c '^RESULT: ' || true; }

# --- r1: DML without contract is blocked ------------------------------------
mode_r1() {
  local out rc control_out control_rc
  out="$(bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env prerelease 2>&1)"; rc=$?
  control_out="$(bash "$GATE" --repo "$CLEAN" --base "$CLEAN_BASE" --head "$CLEAN_BASE" --env prerelease 2>&1)"; control_rc=$?

  echo "R1_EXIT=$rc"
  [ "$rc" = "1" ] || bad "r1: expected exit 1 for DML without contract, got $rc"
  if has "$out" "RESULT: FAIL"; then echo "R1_RESULT_FAIL=1"; else echo "R1_RESULT_FAIL=0"; bad "r1: gate did not report RESULT: FAIL"; fi
  if has "$out" "MANIFEST=missing"; then echo "R1_MANIFEST_MISSING=1"; else echo "R1_MANIFEST_MISSING=0"; bad "r1: missing MANIFEST=missing"; fi
  if has "$out" "CONTRACT=missing"; then echo "R1_CONTRACT_MISSING=1"; else echo "R1_CONTRACT_MISSING=0"; bad "r1: missing CONTRACT=missing"; fi
  if has "$out" "cp docs/ops/releases/_template/data-migration.md"; then
    echo "R1_FIX_HINT=1"
  else
    echo "R1_FIX_HINT=0"; bad "r1: FIX hint does not name the template copy command"
  fi
  if [ "$control_rc" = "0" ] && has "$control_out" "RESULT: PASS"; then
    echo "R1_CONTROL_PASS=1"
  else
    echo "R1_CONTROL_PASS=0"; bad "r1: control fixture (no migration diff) did not PASS (rc=$control_rc)"
  fi
}

# --- r2: production refuses --warn-only -------------------------------------
mode_r2() {
  local flag_out flag_rc env_out env_rc strict_out strict_rc bad_env_out bad_env_rc
  flag_out="$(bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env production --warn-only 2>&1)"; flag_rc=$?
  env_out="$(WARN_ONLY=1 bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env production 2>&1)"; env_rc=$?
  strict_out="$(bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env production 2>&1)"; strict_rc=$?
  bad_env_out="$(bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env staging-typo 2>&1)"; bad_env_rc=$?

  echo "# R2_NO_GATE_RUN counts RESULT: lines inside the two refusal outputs only"
  echo "R2_FLAG_RC=$flag_rc"
  [ "$flag_rc" = "2" ] || bad "r2: --env production --warn-only expected exit 2, got $flag_rc"
  echo "R2_ENV_RC=$env_rc"
  [ "$env_rc" = "2" ] || bad "r2: WARN_ONLY=1 --env production expected exit 2, got $env_rc"
  if has "$flag_out" "E_PRODUCTION_WARN_ONLY_REFUSED" && has "$env_out" "E_PRODUCTION_WARN_ONLY_REFUSED"; then
    echo "R2_REFUSAL_TOKEN=1"
  else
    echo "R2_REFUSAL_TOKEN=0"; bad "r2: refusal token missing on the flag and/or env path"
  fi
  if [ "$(count_result_lines "$flag_out")" = "0" ] && [ "$(count_result_lines "$env_out")" = "0" ]; then
    echo "R2_NO_GATE_RUN=1"
  else
    echo "R2_NO_GATE_RUN=0"; bad "r2: refusal path still executed the gate (RESULT: line present)"
  fi
  if [ "$strict_rc" = "1" ] && has "$strict_out" "RESULT: FAIL"; then
    echo "R2_PROD_STILL_ENFORCES=1"
  else
    echo "R2_PROD_STILL_ENFORCES=0"; bad "r2: production without --warn-only must still enforce the gate (rc=$strict_rc)"
  fi
  echo "R2_BAD_ENV_RC=$bad_env_rc"
  if [ "$bad_env_rc" = "2" ] && has "$bad_env_out" "E_RELEASE_ENV_INVALID"; then :; else
    bad "r2: unknown environment must be rejected (rc=$bad_env_rc)"
  fi
}

# --- r3: non-production --warn-only passes ----------------------------------
mode_r3() {
  local out rc noflag_out noflag_rc env_out env_rc
  out="$(bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env prerelease --warn-only 2>&1)"; rc=$?
  noflag_out="$(bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD --env prerelease 2>&1)"; noflag_rc=$?
  env_out="$(RELEASE_ENV=prerelease WARN_ONLY=1 bash "$GATE" --repo "$REPO" --base "$BASE" --head HEAD 2>&1)"; env_rc=$?

  echo "R3_RC=$rc"
  [ "$rc" = "0" ] || bad "r3: prerelease --warn-only expected exit 0, got $rc"
  if has "$out" "RESULT: WARN"; then echo "R3_RESULT_WARN=1"; else echo "R3_RESULT_WARN=0"; bad "r3: expected RESULT: WARN"; fi
  if has "$out" "WARN_ONLY_ACTIVE=1" && ! has "$out" "WARN_ONLY_REFUSED"; then
    echo "R3_WARN_ONLY_ACTIVE=1"
  else
    echo "R3_WARN_ONLY_ACTIVE=0"; bad "r3: WARN_ONLY_ACTIVE missing (or refusal appeared) on the non-prod path"
  fi
  echo "R3_NO_WARN_RC=$noflag_rc"
  [ "$noflag_rc" = "1" ] || bad "r3: same fixture without --warn-only must still FAIL, got $noflag_rc"
  echo "R3_ENV_PATH_RC=$env_rc"
  [ "$env_rc" = "0" ] || bad "r3: RELEASE_ENV/WARN_ONLY env path expected exit 0, got $env_rc"
}

# --- r4: Makefile wiring ----------------------------------------------------
mode_r4() {
  local dry gate_line build_line out rc prod_out prod_rc

  if grep -qE '^release: release-preflight' "$MAKEFILE"; then
    echo "R4_WIRING=1"
  else
    echo "R4_WIRING=0"; bad "r4: 'release' does not depend on release-preflight"
  fi
  if grep -q '^release-prod-preflight:' "$MAKEFILE" && grep -q 'RELEASE_ENV=production' "$MAKEFILE"; then
    echo "R4_PROD_TARGET=1"
  else
    echo "R4_PROD_TARGET=0"; bad "r4: release-prod-preflight target missing or does not pin production"
  fi

  dry="$(make -C "$REPO_ROOT" --no-print-directory -n release 2>&1 || true)"
  gate_line="$(printf '%s\n' "$dry" | grep -n 'release-data-gate\.sh' | head -1 | cut -d: -f1)"
  build_line="$(printf '%s\n' "$dry" | grep -n 'npm run build' | head -1 | cut -d: -f1)"
  if [ -n "$gate_line" ] && [ -n "$build_line" ] && [ "$gate_line" -lt "$build_line" ]; then
    echo "R4_ORDER=1"
  else
    echo "R4_ORDER=0"; bad "r4: gate line (${gate_line:-none}) is not before the first build line (${build_line:-none})"
  fi

  out="$(make -C "$REPO" --no-print-directory -f "$MAKEFILE" release-preflight \
    RELEASE_GATE="$GATE" RELEASE_BASE="$BASE" RELEASE_HEAD=HEAD RELEASE_ENV=prerelease 2>&1)"; rc=$?
  if [ "$rc" != "0" ] && has "$out" "RESULT: FAIL"; then
    echo "R4_FIXTURE_MAKE_NONZERO=1"
  else
    echo "R4_FIXTURE_MAKE_NONZERO=0"; bad "r4: make release-preflight succeeded on the DML fixture (rc=$rc)"
  fi

  prod_out="$(make -C "$REPO_ROOT" --no-print-directory release-preflight \
    RELEASE_ENV=production WARN_ONLY=1 2>&1)"; prod_rc=$?
  if [ "$prod_rc" != "0" ]; then
    echo "R4_PROD_MAKE_NONZERO=1"
  else
    echo "R4_PROD_MAKE_NONZERO=0"; bad "r4: make release-preflight RELEASE_ENV=production WARN_ONLY=1 was allowed"
  fi
  if has "$prod_out" "E_PRODUCTION_WARN_ONLY_REFUSED"; then
    echo "R4_PROD_REFUSAL_TOKEN=1"
  else
    echo "R4_PROD_REFUSAL_TOKEN=0"; bad "r4: production refusal token missing from the make run"
  fi
}

case "$MODE" in
  r1) mode_r1 ;;
  r2) mode_r2 ;;
  r3) mode_r3 ;;
  r4) mode_r4 ;;
  all)
    mode_r1; mode_r2; mode_r3; mode_r4 ;;
esac

if [ "$RC" -eq 0 ]; then
  echo "RESULT=PASS"
else
  echo "RESULT=FAIL"
fi
exit "$RC"
