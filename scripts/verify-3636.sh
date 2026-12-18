#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3636.sh — evidence runner for #3636
#   * R1: platform-admin settlement config scope (#2260/#2261/#3636 targeted Go tests)
#   * R2: delete network failure toast falls back to Chinese via userFacingErrorMessage
#   * R3: Go build + compile smoke + targeted ESLint + PC vite build
#
# Usage:
#   bash scripts/verify-3636.sh r1
#   bash scripts/verify-3636.sh r2
#   bash scripts/verify-3636.sh r3
#
# Contract (#3046):
#   * source scripts/verify-lib.sh; artifact first line = verify_lib_provenance;
#     last line = RESULT decided by verify_lib_finish (contract-tokens --verify).
#   * heavy commands run one at a time through heavy-run.sh --scope host.
#   * run inside a clean committed worktree (artifacts untracked => dirty=false).
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  -h|--help)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  *)
    echo "usage: $0 <r1|r2|r3>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3636
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
[ -x "$HEAVY_RUN" ] || { echo "ERROR: heavy-run.sh not executable: $HEAVY_RUN" >&2; exit 2; }
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
}

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME"/.nvm/versions/node/v22.*/bin/node "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

NODE="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
export PATH="$(dirname "$NODE"):$PATH"

go_env() {
  export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3636}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3636}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp" "${GOCACHE:-$HOME/.cache/go-build}"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <file> <TOKEN> — last `TOKEN=<int>` value; missing => `-`
tok() {
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9]+" "$1" 2>/dev/null | grep -oE "$2=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  go_env

  local log="$WORK/r1.log" rc guard_out guard_rc failed=0
  ( cd backend && heavy go test ./handlers -run 'TestSettlementConfig_3636|TestSettlementConfig_ExplicitMerchantScope_2261|TestSettlementConfig_AnchoredToMerchantOrg_2260' -count=1 -v ) > "$log" 2>&1
  rc=$?
  printf '# --- cd backend && go test ./handlers -run <3636/2261/2260> -count=1 -v (exit=%s) ---\n' "$rc"
  cat "$log"

  guard_out="$(bash "$REPO/scripts/go-test-guard.sh" --log "$log" "r1" 2>&1)"
  guard_rc=$?
  printf '# go-test-guard exit=%s\n' "$guard_rc"
  printf '%s\n' "$guard_out"

  local tests_ran=0
  if [ "$guard_rc" = "0" ] && printf '%s\n' "$guard_out" | grep -qE '^TESTS_EXECUTED=[1-9]'; then
    tests_ran=1
  fi

  emit R1_GO_TEST_EXIT "$rc"
  emit R1_TESTS_RAN "$tests_ran"
  expect R1_GO_TEST_EXIT "$rc" 0 || failed=1
  expect R1_TESTS_RAN "$tests_ran" 1 || failed=1

  local token actual
  for token in R1_ADMIN_GET_TARGET R1_ADMIN_PUT_TARGET R1_ADMIN_GET_PLATFORM \
               R1_ADMIN_CROSS_TENANT R1_MERCHANT_ADMIN_OWN R1_MERCHANT_ADMIN_CROSS \
               R1_SITE_ADMIN_DENIED R1_EMPTY_TID_ADMIN; do
    actual="$(tok "$log" "$token")"
    emit "$token" "$actual"
    case "$token" in
      *CROSS_TENANT|*MERCHANT_ADMIN_CROSS|*SITE_ADMIN_DENIED) expect "$token" "$actual" 404 || failed=1 ;;
      *) expect "$token" "$actual" 200 || failed=1 ;;
    esac
  done

  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

  local token_file="$WORK/r2-tokens.txt" log="$WORK/r2.log" failed=0
  : > "$token_file"

  ( cd frontend-pc && VERIFY_TOKEN_FILE="$token_file" heavy "$NODE" --test tests/merchantDeleteFailure-3636.test.mjs ) > "$log" 2>&1
  local rc=$?
  printf '# --- node --test frontend-pc/tests/merchantDeleteFailure-3636.test.mjs (exit=%s) ---\n' "$rc"
  cat "$log"
  emit R2_NODE_TEST_EXIT "$rc"
  expect R2_NODE_TEST_EXIT "$rc" 0 || failed=1

  local token actual
  for token in R2_SOURCE_GUARDED R2_DELETE_FAILURE_TEXT_ZH R2_NO_ASCII_LEAK \
               R2_UNKNOWN_ALERT_ABSENT R2_NAIVE_BASELINE_RED R2_APIERROR_PASSTHROUGH; do
    actual="$(tok "$token_file" "$token")"
    [ "$actual" = "-" ] && actual="$(tok "$log" "$token")"
    emit "$token" "$actual"
    expect "$token" "$actual" 1 || failed=1
  done

  local reg_rc
  ( cd frontend-pc && heavy "$NODE" --test tests/operationOutcomeWiring-3330.test.mjs ) > "$WORK/r2-3330.log" 2>&1
  reg_rc=$?
  printf '# --- node --test frontend-pc/tests/operationOutcomeWiring-3330.test.mjs (exit=%s) ---\n' "$reg_rc"
  tail -n 20 "$WORK/r2-3330.log"
  emit R2_REGRESSION_3330_EXIT "$reg_rc"
  expect R2_REGRESSION_3330_EXIT "$reg_rc" 0 || failed=1

  ( cd frontend-pc && heavy "$NODE" --test tests/catchGuardWiring-2700.test.mjs ) > "$WORK/r2-2700.log" 2>&1
  reg_rc=$?
  printf '# --- node --test frontend-pc/tests/catchGuardWiring-2700.test.mjs (exit=%s) ---\n' "$reg_rc"
  tail -n 20 "$WORK/r2-2700.log"
  emit R2_REGRESSION_2700_EXIT "$reg_rc"
  expect R2_REGRESSION_2700_EXIT "$reg_rc" 0 || failed=1

  ( cd frontend-pc && heavy "$NODE" --test tests/merchantCreateSuccess-2841.test.mjs ) > "$WORK/r2-2841.log" 2>&1
  reg_rc=$?
  printf '# --- node --test frontend-pc/tests/merchantCreateSuccess-2841.test.mjs (exit=%s) ---\n' "$reg_rc"
  tail -n 20 "$WORK/r2-2841.log"
  emit R2_REGRESSION_2841_EXIT "$reg_rc"
  expect R2_REGRESSION_2841_EXIT "$reg_rc" 0 || failed=1

  ( cd frontend-pc && heavy "$NODE" --test tests/userFacingErrorMessage.test.mjs ) > "$WORK/r2-2609.log" 2>&1
  local reg2609=$?
  printf '# --- node --test frontend-pc/tests/userFacingErrorMessage.test.mjs (exit=%s) ---\n' "$reg2609"
  tail -n 15 "$WORK/r2-2609.log"
  [ "$reg2609" = "0" ] || failed=1

  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  go_env

  local failed=0
  local build_vlog="$WORK/r3-go-build.log" smoke_log="$WORK/r3-go-smoke.log"
  local eslint_json="$WORK/r3-eslint.json" eslint_err="$WORK/r3-eslint.err"
  local vite_log="$WORK/r3-vite.log"
  local rc_build rc_smoke rc_eslint rc_vite

  ( cd backend && heavy go build ./... ) > "$build_vlog" 2>&1
  rc_build=$?
  printf '# --- cd backend && go build ./... (exit=%s) ---\n' "$rc_build"
  tail -n 20 "$build_vlog"
  emit R3_GO_BUILD_EXIT "$rc_build"
  expect R3_GO_BUILD_EXIT "$rc_build" 0 || failed=1

  ( cd backend && heavy go test ./... -run '^$' -count=1 ) > "$smoke_log" 2>&1
  rc_smoke=$?
  printf '# --- cd backend && go test ./... -run "^$" -count=1 (compile smoke, exit=%s) ---\n' "$rc_smoke"
  tail -n 30 "$smoke_log"
  emit R3_GO_COMPILE_SMOKE_EXIT "$rc_smoke"
  expect R3_GO_COMPILE_SMOKE_EXIT "$rc_smoke" 0 || failed=1

  ( cd frontend-pc && heavy "$NODE" node_modules/eslint/bin/eslint.js src/pages/MerchantManagement.jsx --format json ) > "$eslint_json" 2> "$eslint_err"
  rc_eslint=$?
  printf '# --- eslint MerchantManagement.jsx (exit=%s) ---\n' "$rc_eslint"
  tail -n 20 "$eslint_err"
  local undef
  undef="$(python3 - "$eslint_json" <<'PY'
import json
import sys
try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
print(sum(1 for entry in data for message in entry.get('messages', [])
          if message.get('ruleId') == 'no-undef'))
PY
)"
  emit R3_ESLINT_NO_UNDEF "$undef"
  emit R3_ESLINT_EXIT "$rc_eslint"
  expect R3_ESLINT_NO_UNDEF "$undef" 0 || failed=1
  expect R3_ESLINT_EXIT "$rc_eslint" 0 || failed=1

  ( cd frontend-pc && heavy "$NODE" node_modules/vite/bin/vite.js build ) > "$vite_log" 2>&1
  rc_vite=$?
  printf '# --- cd frontend-pc && vite build (exit=%s) ---\n' "$rc_vite"
  tail -n 20 "$vite_log"
  emit R3_PC_BUILD_EXIT "$rc_vite"
  expect R3_PC_BUILD_EXIT "$rc_vite" 0 || failed=1

  return "$failed"
}

artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/%s/R1-settlement-scope.txt\n' "$ISSUE" ;;
    r2) printf 'docs/evidence/%s/R2-delete-toast.txt\n' "$ISSUE" ;;
    r3) printf 'docs/evidence/%s/R3-regression-build.txt\n' "$ISSUE" ;;
  esac
}

OUT="$(artifact_for "$MODE")"
BODY="$WORK/body-$MODE.txt"

case "$MODE" in
  r1) run_r1 > "$BODY" 2>&1 ;;
  r2) run_r2 > "$BODY" 2>&1 ;;
  r3) run_r3 > "$BODY" 2>&1 ;;
esac
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

finish_out="$(verify_lib_finish "$ISSUE" --dir "$OUT_DIR" 2>&1)"
finish_rc=$?
printf '%s\n' "$finish_out" >> "$OUT"
if [ "$finish_rc" != "0" ]; then
  echo "CONTRACT_FAILED=$MODE" >&2
  printf '%s\n' "$finish_out" | tail -n 20 >&2
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi
echo "ARTIFACT:$OUT" >&2
exit 0
