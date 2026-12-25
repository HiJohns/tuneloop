#!/usr/bin/env bash
# release.sh — production release entry (/release)
#
# Promotes the exact package currently serving preprod, runs the production
# data-migration gate, builds/uploads prod weapp from the last preprod weapp
# commit, verifies production and rolls back with evidence on failure.
#
# Default is dry-run. Mutating production requires:
#   scripts/release.sh --apply --confirm-production [--summary TEXT]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

if [ "${RELEASE_NO_LOCK:-0}" = "1" ]; then
  exec python3 "$SCRIPT_DIR/release_prod.py" "$@"
fi

if [ "${1:-}" = "--_locked" ]; then
  shift
  STATE_DIR="${RELEASE_STATE_DIR:-$HOME/.local/state/opencode/releases}"
  mkdir -p "$STATE_DIR" || { echo "ERROR: cannot create state dir: $STATE_DIR" >&2; exit 2; }
  LOCK_FILE="${RELEASE_LOCK_FILE:-$STATE_DIR/tuneloop.lock}"
  exec 9>"$LOCK_FILE" || { echo "ERROR: cannot open release lock: $LOCK_FILE" >&2; exit 2; }
  if ! flock -n 9; then
    echo "RELEASE_RESULT=SKIP_LOCKED"
    echo "SKIP: another prerelease/release operation holds $LOCK_FILE"
    exit 75
  fi
  exec python3 "$SCRIPT_DIR/release_prod.py" "$@"
fi

HEAVY_LOCK="${HEAVY_LOCK_BIN:-$HOME/.config/opencode/scripts/heavy-lock.sh}"
if [ -x "$HEAVY_LOCK" ] || [ -f "$HEAVY_LOCK" ]; then
  exec bash "$HEAVY_LOCK" --scope host --timeout "${RELEASE_LOCK_TIMEOUT:-3600}" -- \
    bash "$0" --_locked "$@"
fi
echo "WARN: heavy-lock.sh not found at $HEAVY_LOCK; running with project lock only" >&2
exec bash "$0" --_locked "$@"
