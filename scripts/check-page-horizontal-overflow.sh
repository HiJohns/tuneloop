#!/usr/bin/env bash
# =============================================================================
# scripts/check-page-horizontal-overflow.sh — page-level horizontal overflow guard (#3476)
#
# Pages must not hand-write overflowX or Tailwind overflow-x-auto / overflow-x-scroll
# (docs/spec/ui/ui.md §2.1a): horizontal scrolling containers are owned by
# <ScrollView scrollX> (H5 shim contract / weapp native scroll-view).
#
# Usage:
#   check-page-horizontal-overflow.sh [--root DIR] [--files f1,f2,...]
#
#   --root DIR       directory to scan recursively (.jsx/.js/.tsx/.ts; default:
#                    frontend-mobile/src/pages; excludes node_modules/dist)
#   --files LIST     comma-separated explicit files (each must exist)
#
# Output (fixed lines):
#   VIOLATION=<path>:<line>:<kind>    one per hit
#   SCANNED_FILES=<n>
#   OVERFLOWX_HITS=<n>
#   OVERFLOW_X_AUTO_HITS=<n>
#   PAGE_OVERFLOW_VIOLATIONS=<n>
#
# Exit codes: 0 = no violations, 1 = violations found, 2 = usage / missing root or file.
# =============================================================================
set -uo pipefail

ROOT="frontend-mobile/src/pages"
FILES_LIST=""
MODE="root"

usage() {
  sed -n '2,26p' "$0" >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --root)
      [ $# -ge 2 ] || usage
      ROOT="${2:-}"; MODE="root"; shift 2 ;;
    --root=*)
      ROOT="${1#--root=}"; MODE="root"; shift ;;
    --files)
      [ $# -ge 2 ] || usage
      FILES_LIST="${2:-}"; MODE="files"; shift 2 ;;
    --files=*)
      FILES_LIST="${1#--files=}"; MODE="files"; shift ;;
    -h|--help) usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage ;;
  esac
done

if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 is required" >&2
  exit 2
fi

FILES=()
if [ "$MODE" = "files" ]; then
  [ -n "$FILES_LIST" ] || { echo "ERROR: --files requires a comma-separated list" >&2; exit 2; }
  IFS=',' read -r -a RAW_FILES <<< "$FILES_LIST"
  for f in "${RAW_FILES[@]}"; do
    [ -n "$f" ] || continue
    if [ ! -f "$f" ]; then
      echo "ERROR: file not found: $f" >&2
      exit 2
    fi
    FILES+=("$f")
  done
  [ "${#FILES[@]}" -gt 0 ] || { echo "ERROR: --files requires at least one file" >&2; exit 2; }
else
  if [ ! -d "$ROOT" ]; then
    echo "ERROR: scan root not found or not a directory: $ROOT" >&2
    exit 2
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    FILES+=("$f")
  done < <(
    find "$ROOT" \
      \( -name node_modules -o -name dist -o -name dist-weapp \) -prune -o \
      -type f \( -name '*.jsx' -o -name '*.js' -o -name '*.tsx' -o -name '*.ts' \) -print \
      | LC_ALL=C sort
  )
fi

SCANNED=0
OVERFLOWX=0
OVERFLOW_AUTO=0

for f in "${FILES[@]}"; do
  SCANNED=$((SCANNED + 1))
  violations="$(python3 - "$f" <<'PY'
import re
import sys

path = sys.argv[1]
try:
    with open(path, 'r', encoding='utf-8', errors='replace') as fh:
        text = fh.read()
except OSError as exc:
    print(f"ERROR: cannot read {path}: {exc}", file=sys.stderr)
    sys.exit(2)

def blank_keep_newlines(match):
    return re.sub(r'[^\n]', ' ', match.group(0))

# Strip /* ... */ comments (preserving newlines/line numbers), then // line
# comments (not the "://" inside URLs).
text = re.sub(r'/\*.*?\*/', blank_keep_newlines, text, flags=re.S)
text = re.sub(r'(?<!:)//[^\n]*', '', text)

for lineno, line in enumerate(text.split('\n'), 1):
    if re.search(r'\boverflowX\s*:', line):
        print(f"VIOLATION={path}:{lineno}:overflowX")
    for m in re.finditer(r'overflow-x-(?:auto|scroll)\b', line):
        print(f"VIOLATION={path}:{lineno}:{m.group(0)}")
PY
  )"
  py_rc=$?
  if [ "$py_rc" != "0" ]; then
    echo "ERROR: failed to scan $f" >&2
    exit 2
  fi
  if [ -n "$violations" ]; then
    while IFS= read -r viol; do
      [ -n "$viol" ] || continue
      printf '%s\n' "$viol"
      case "$viol" in
        *:overflowX) OVERFLOWX=$((OVERFLOWX + 1)) ;;
        *) OVERFLOW_AUTO=$((OVERFLOW_AUTO + 1)) ;;
      esac
    done <<< "$violations"
  fi
done

TOTAL=$((OVERFLOWX + OVERFLOW_AUTO))

printf 'SCANNED_FILES=%s\n' "$SCANNED"
printf 'OVERFLOWX_HITS=%s\n' "$OVERFLOWX"
printf 'OVERFLOW_X_AUTO_HITS=%s\n' "$OVERFLOW_AUTO"
printf 'PAGE_OVERFLOW_VIOLATIONS=%s\n' "$TOTAL"

if [ "$TOTAL" -gt 0 ]; then
  exit 1
fi
exit 0
