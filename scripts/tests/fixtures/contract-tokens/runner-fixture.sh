#!/usr/bin/env bash
# =============================================================================
# scripts/tests/fixtures/contract-tokens/runner-fixture.sh — minimal evidence
# runner used by scripts/tests/test_verify_lib_finish.sh (#3046).
#
# It exercises the shared tail: provenance line → contract tokens → RESULT line
# (with contract reconciliation via contract-tokens.sh).
#
# Usage: bash scripts/tests/fixtures/contract-tokens/runner-fixture.sh <mode>
#   ok | miss | mismatch | prose
# Exit: 0 reconciled, 1 contract violated.
# =============================================================================
set -uo pipefail

FIXTURE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$FIXTURE_DIR/../../../.." && pwd)"
cd "$REPO_ROOT" || exit 2

# shellcheck source=../../../verify-lib.sh
. "$REPO_ROOT/scripts/verify-lib.sh"

MODE="${1:-ok}"

verify_lib_provenance 3046

case "$MODE" in
  ok)
    verify_lib_emit FIXTURE_ALPHA=1
    verify_lib_emit FIXTURE_BETA=2
    verify_lib_finish 3046 --plan "$FIXTURE_DIR/plan-ok.md"
    ;;
  miss)
    verify_lib_emit FIXTURE_ALPHA=1
    verify_lib_finish 3046 --plan "$FIXTURE_DIR/plan-miss.md"
    ;;
  mismatch)
    verify_lib_emit FIXTURE_ALPHA=1
    verify_lib_emit FIXTURE_BETA=9
    verify_lib_finish 3046 --plan "$FIXTURE_DIR/plan-value-mismatch.md"
    ;;
  prose)
    verify_lib_finish 3046 --plan "$FIXTURE_DIR/plan-prose.md"
    ;;
  *)
    echo "ERROR: unknown mode: $MODE" >&2
    exit 2
    ;;
esac
