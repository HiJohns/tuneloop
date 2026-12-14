#!/usr/bin/env bash
# =============================================================================
# scripts/run-static-guards.sh — single aggregate entry point for static guards (#3473).
#
# Usage:
#   bash scripts/run-static-guards.sh [--list] [--root DIR]
#
#   --list      print the registered guard paths (one per line) and exit 0
#   --root DIR  repository root used to resolve guard paths (default: git toplevel)
#
# Registered guards (one per line; add new guards to the array below and update
# docs/ops/static-guards.md):
#   scripts/tests/test_verify_heavy_lock_dir.sh
#   scripts/tests/test_verify_runners_use_lib.sh
#
# Output tokens: GUARDS_LISTED / GUARDS_RUN / GUARDS_FAILED / GUARDS_MISSING,
# followed by `RESULT: PASS|FAIL`. Exit 0 only when every registered guard
# exists and exits 0 (fail-closed: a missing guard is a failure).
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT=""
LIST_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --list) LIST_ONLY=1; shift ;;
    --root) ROOT="${2:-}"; shift 2 || { echo "ERROR:--root requires a directory" >&2; exit 2; } ;;
    --root=*) ROOT="${1#--root=}"; shift ;;
    -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; exit 2 ;;
  esac
done

GUARDS=(
  "scripts/tests/test_verify_heavy_lock_dir.sh"
  "scripts/tests/test_verify_runners_use_lib.sh"
)

if [ "$LIST_ONLY" = "1" ]; then
  printf '%s\n' "${GUARDS[@]}"
  exit 0
fi

if [ -z "$ROOT" ]; then
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null || dirname "$SCRIPT_DIR")"
fi
[ -d "$ROOT" ] || { echo "ERROR:root not found: $ROOT" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd)" || exit 2

printf 'GUARDS_LISTED=%s\n' "${#GUARDS[@]}"
RUN=0
FAILED=0
MISSING=0
cd "$ROOT" || exit 2

for g in "${GUARDS[@]}"; do
  path="$ROOT/$g"
  if [ ! -f "$path" ]; then
    printf 'GUARD_MISSING:%s\n' "$g"
    MISSING=$((MISSING + 1))
    FAILED=$((FAILED + 1))
    continue
  fi
  RUN=$((RUN + 1))
  printf 'GUARD_START:%s\n' "$g"
  bash "$path"
  rc=$?
  printf 'GUARD_EXIT:%s=%s\n' "$g" "$rc"
  if [ "$rc" != "0" ]; then
    FAILED=$((FAILED + 1))
    printf 'GUARD_FAILED:%s rc=%s\n' "$g" "$rc"
  fi
done

printf 'GUARDS_RUN=%s\n' "$RUN"
printf 'GUARDS_FAILED=%s\n' "$FAILED"
printf 'GUARDS_MISSING=%s\n' "$MISSING"
if [ "$FAILED" != "0" ] || [ "$MISSING" != "0" ] || [ "$RUN" != "${#GUARDS[@]}" ]; then
  printf 'RESULT: FAIL\n'
  exit 1
fi
printf 'RESULT: PASS\n'
exit 0
