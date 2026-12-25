#!/usr/bin/env bash
# prerelease.sh — unified prerelease entry (manual /prerelease + wait-confirm daemon)
#
# Usage:
#   scripts/prerelease.sh [--dry-run] [--apply] [--force-server] [--force-weapp]
#                         [--force-all] [--source manual|daemon]
#   scripts/prerelease.sh result <plan#> [apply] [--no-issue-close] [--comment ID] [--json]
#
# The main flow acquires the same host heavy lock used by other heavy operations
# and a per-repository release mutex so manual and scheduled runs never overlap
# or duplicate work. `result` is the old /testplan result workflow migrated into
# scripts/testplan_result.py.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"

if [ "${1:-}" = "result" ]; then
  shift
  exec python3 "$SCRIPT_DIR/testplan_result.py" "$@"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

if [ "${PRERELEASE_NO_LOCK:-0}" = "1" ]; then
  exec python3 "$SCRIPT_DIR/prerelease_core.py" "$@"
fi

# Inner step runs after the host heavy lock is held: take the per-repo release
# mutex (non-blocking) so two queued release operations do not run concurrently.
if [ "${1:-}" = "--_locked" ]; then
  shift
  STATE_DIR="${RELEASE_STATE_DIR:-$HOME/.local/state/opencode/releases}"
  mkdir -p "$STATE_DIR" || { echo "ERROR: cannot create state dir: $STATE_DIR" >&2; exit 2; }
  LOCK_FILE="${RELEASE_LOCK_FILE:-$STATE_DIR/tuneloop.lock}"
  exec 9>"$LOCK_FILE" || { echo "ERROR: cannot open release lock: $LOCK_FILE" >&2; exit 2; }
  if ! flock -n 9; then
    echo "PRERELEASE_RESULT=SKIP_LOCKED"
    echo "SKIP: another prerelease/release operation holds $LOCK_FILE"
    exit 75
  fi
  exec python3 "$SCRIPT_DIR/prerelease_core.py" "$@"
fi

HEAVY_LOCK="${HEAVY_LOCK_BIN:-$HOME/.config/opencode/scripts/heavy-lock.sh}"
if [ -x "$HEAVY_LOCK" ] || [ -f "$HEAVY_LOCK" ]; then
  exec bash "$HEAVY_LOCK" --scope host --timeout "${PRERELEASE_LOCK_TIMEOUT:-3600}" -- \
    bash "$0" --_locked "$@"
fi
echo "WARN: heavy-lock.sh not found at $HEAVY_LOCK; running with project lock only" >&2
exec bash "$0" --_locked "$@"
