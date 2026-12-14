#!/usr/bin/env bash
# =============================================================================
# scripts/check-evidence-pins.sh — repository-level evidence-runner pin guard (#3434)
#
# Every scripts/verify-*.sh evidence runner must obtain its "fix commit" from an
# immutable pin (FIX_COMMIT_PIN="<40-hex>") instead of deriving it from git
# history (`git log --grep=...` / `git log --format=%H -- <path>`). A derived
# reference drifts whenever the relevant source file changes again, turning
# pre-fix assertions red on a product that never regressed (#3361 / #3389).
#
# Usage:
#   bash scripts/check-evidence-pins.sh [--root DIR] [--allowlist FILE] [--list] [--json]
#
#   --root DIR        scan root (default: git repo top-level)
#   --allowlist FILE  ratchet allowlist (default: <root>/scripts/evidence-pins-allowlist.txt)
#   --list            print every historical-derivation line as file:line:text
#   --json            emit a JSON report instead of NAME=VALUE lines
#
# Exit codes: 0 pass, 1 violation, 2 usage / infrastructure error.
# =============================================================================
set -uo pipefail

ROOT=""
ALLOWLIST=""
LIST=0
JSON=0

usage() {
  cat <<'USAGE'
usage: bash scripts/check-evidence-pins.sh [--root DIR] [--allowlist FILE] [--list] [--json]
exit: 0 pass, 1 violation, 2 usage/infrastructure error
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "ERROR: --root requires a value" >&2; exit 2; }; ROOT="${2:-}"; shift 2 ;;
    --allowlist) [ $# -ge 2 ] || { echo "ERROR: --allowlist requires a value" >&2; exit 2; }; ALLOWLIST="${2:-}"; shift 2 ;;
    --list) LIST=1; shift ;;
    --json) JSON=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ -z "$ROOT" ]; then
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
    echo "ERROR: not a git repository (use --root DIR)" >&2
    exit 2
  }
fi
[ -d "$ROOT" ] || { echo "ERROR: root is not a directory: $ROOT" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd)" || exit 2

shopt -s nullglob
RUNNERS=("$ROOT"/scripts/verify-*.sh)
RUNNER_RELS=()
for f in "${RUNNERS[@]}"; do
  RUNNER_RELS+=("${f#"$ROOT"/}")
done

if [ "$LIST" = "1" ]; then
  if [ "${#RUNNER_RELS[@]}" -gt 0 ]; then
    ( cd "$ROOT" && awk '
      function is_derive(line,   t) {
        t = line
        sub(/^[ \t]+/, "", t)
        if (t ~ /^#/) return 0
        return (line ~ /git log.*(--grep=|--format=%H -- )/)
      }
      is_derive($0) { print FILENAME ":" FNR ":" $0 }
    ' "${RUNNER_RELS[@]}" )
  fi
  exit 0
fi

if [ -z "$ALLOWLIST" ]; then
  ALLOWLIST="$ROOT/scripts/evidence-pins-allowlist.txt"
fi
[ -r "$ALLOWLIST" ] || { echo "ERROR: allowlist not readable: $ALLOWLIST" >&2; exit 2; }

BASELINE="$(sed -n 's/^#[[:space:]]*baseline_count:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$ALLOWLIST" | head -n 1)"
[ -n "$BASELINE" ] || { echo "ERROR: allowlist has no '# baseline_count: <n>' header: $ALLOWLIST" >&2; exit 2; }

ALLOWLIST_ENTRIES=()
while IFS= read -r entry; do
  [ -n "$entry" ] || continue
  ALLOWLIST_ENTRIES+=("$entry")
done <<< "$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$ALLOWLIST" | grep -vE '^(#|$)' || true)"
ALLOWLIST_COUNT="${#ALLOWLIST_ENTRIES[@]}"

FAIL=0
VIOLATIONS=()
add_violation() { VIOLATIONS+=("$1"); FAIL=1; }

PINNED=0
DERIVE_VIOLATIONS=0
ALLOWLIST_STALE=0
ALLOWLIST_GROWTH=0
BASELINE_MISMATCH=0
PIN_UNRESOLVED=0

declare -A PIN_FLAG=()
declare -A PIN_VAL=()
declare -A DERIVE_COUNT=()
declare -A DERIVE_NUMS=()

if [ "${#RUNNER_RELS[@]}" -gt 0 ]; then
  while IFS=$'\t' read -r kind rel val; do
    case "$kind" in
      PIN)
        if [ "${PIN_FLAG[$rel]:-0}" = "0" ]; then
          PIN_FLAG["$rel"]=1
          PIN_VAL["$rel"]="$val"
        fi
        ;;
      DERIVE)
        DERIVE_COUNT["$rel"]=$(( ${DERIVE_COUNT[$rel]:-0} + 1 ))
        DERIVE_NUMS["$rel"]="${DERIVE_NUMS[$rel]:-} $val"
        ;;
    esac
  done < <( cd "$ROOT" && awk '
    function trim(s) { sub(/^[ \t]+/, "", s); return s }
    function is_derive(line,   t) {
      t = trim(line)
      if (t ~ /^#/) return 0
      return (line ~ /git log.*(--grep=|--format=%H -- )/)
    }
    function has_marker(line) {
      return (line ~ /# hist-derive:allow reason=[A-Za-z0-9._-]+/)
    }
    {
      line = $0
      t = trim(line)
      if (!(FILENAME in pin_seen) && t ~ /^FIX_COMMIT_PIN=/) {
        pin_seen[FILENAME] = 1
        val = ""
        if (match(line, /FIX_COMMIT_PIN="[^"]*"/)) {
          val = substr(line, RSTART + length("FIX_COMMIT_PIN=\""), RLENGTH - length("FIX_COMMIT_PIN=\"") - 1)
        }
        printf "PIN\t%s\t%s\n", FILENAME, val
      }
      if (is_derive(line)) {
        if (!has_marker(line) && !has_marker(prev[FILENAME])) {
          printf "DERIVE\t%s\t%d\n", FILENAME, FNR
        }
      }
      prev[FILENAME] = line
    }
  ' "${RUNNER_RELS[@]}" )
fi

in_allowlist() { # <rel>
  local rel="$1" e
  for e in "${ALLOWLIST_ENTRIES[@]}"; do
    [ "$e" = "$rel" ] && return 0
  done
  return 1
}

if [ "$ALLOWLIST_COUNT" -gt "$BASELINE" ]; then
  ALLOWLIST_GROWTH=$((ALLOWLIST_COUNT - BASELINE))
  add_violation "VIOLATION:ALLOWLIST_GROWTH entries=$ALLOWLIST_COUNT baseline=$BASELINE"
fi

for rel in "${RUNNER_RELS[@]}"; do
  if [ "${PIN_FLAG[$rel]:-0}" = "1" ]; then
    PINNED=$((PINNED + 1))
    pin="${PIN_VAL[$rel]:-}"
    if [ "${DERIVE_COUNT[$rel]:-0}" -gt 0 ]; then
      for ln in ${DERIVE_NUMS[$rel]:-}; do
        DERIVE_VIOLATIONS=$((DERIVE_VIOLATIONS + 1))
        add_violation "VIOLATION:PIN_WITH_DERIVE $rel:$ln"
      done
    fi
    if ! printf '%s\n' "$pin" | grep -qE '^[0-9a-f]{40}$'; then
      PIN_UNRESOLVED=$((PIN_UNRESOLVED + 1))
      add_violation "VIOLATION:PIN_UNRESOLVED $rel pin=$pin"
    elif ! git -C "$ROOT" rev-parse --verify "${pin}^{commit}" >/dev/null 2>&1; then
      PIN_UNRESOLVED=$((PIN_UNRESOLVED + 1))
      add_violation "VIOLATION:PIN_UNRESOLVED $rel pin=$pin"
    else
      if ! git -C "$ROOT" merge-base --is-ancestor "$pin" HEAD >/dev/null 2>&1; then
        add_violation "VIOLATION:PIN_NOT_ANCESTOR $rel pin=$pin"
      fi
      base_name="$(basename "$rel")"
      issue_num="$(printf '%s\n' "$base_name" | sed -n 's/^verify-\([0-9][0-9]*\).*/\1/p')"
      if [ -n "$issue_num" ]; then
        ev_dir="$ROOT/docs/evidence/$issue_num"
        if [ -d "$ev_dir" ]; then
          prov="$(grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' "$ev_dir" 2>/dev/null \
            | sed 's/.*commit=//' | sort | uniq -c | sort -rn || true)"
          if [ -n "$prov" ]; then
            baseline="$(printf '%s\n' "$prov" | awk 'NR==1 {print $2}')"
            top_n="$(printf '%s\n' "$prov" | awk 'NR==1 {print $1}')"
            second_n="$(printf '%s\n' "$prov" | awk 'NR==2 {print $1}')"
            if [ -n "$second_n" ] && [ "$second_n" = "$top_n" ]; then
              add_violation "VIOLATION:BASELINE_AMBIGUOUS $rel pin=$pin baseline=$baseline count=$top_n"
            elif [ "$baseline" != "$pin" ]; then
              BASELINE_MISMATCH=$((BASELINE_MISMATCH + 1))
              add_violation "VIOLATION:BASELINE_MISMATCH $rel pin=$pin baseline=$baseline"
            fi
          fi
        fi
      fi
    fi
  elif [ "${DERIVE_COUNT[$rel]:-0}" -gt 0 ]; then
    if ! in_allowlist "$rel"; then
      DERIVE_VIOLATIONS=$((DERIVE_VIOLATIONS + 1))
      add_violation "VIOLATION:UNPINNED_DERIVE $rel"
    fi
  fi
done

for entry in "${ALLOWLIST_ENTRIES[@]}"; do
  if [ ! -f "$ROOT/$entry" ] || [ "${DERIVE_COUNT[$entry]:-0}" -eq 0 ]; then
    ALLOWLIST_STALE=$((ALLOWLIST_STALE + 1))
    add_violation "VIOLATION:ALLOWLIST_STALE $entry"
  fi
done

if [ "$JSON" = "1" ]; then
  esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }
  printf '{"root":"%s","allowlist":"%s","pinned":%s,"allowlisted":%s,"allowlist_baseline":%s,"derive_violations":%s,"allowlist_stale":%s,"allowlist_growth":%s,"baseline_mismatch":%s,"pin_unresolved":%s,"violations":[' \
    "$(esc "$ROOT")" "$(esc "$ALLOWLIST")" "$PINNED" "$ALLOWLIST_COUNT" "$BASELINE" \
    "$DERIVE_VIOLATIONS" "$ALLOWLIST_STALE" "$ALLOWLIST_GROWTH" "$BASELINE_MISMATCH" "$PIN_UNRESOLVED"
  first=1
  for v in "${VIOLATIONS[@]}"; do
    if [ "$first" = "1" ]; then first=0; else printf ','; fi
    printf '"%s"' "$(esc "$v")"
  done
  printf '],"result":"%s"}\n' "$([ "$FAIL" = "0" ] && echo PASS || echo FAIL)"
else
  for v in "${VIOLATIONS[@]}"; do
    printf '%s\n' "$v"
  done
  printf 'PINNED=%s\n' "$PINNED"
  printf 'ALLOWLISTED=%s\n' "$ALLOWLIST_COUNT"
  printf 'ALLOWLIST_BASELINE=%s\n' "$BASELINE"
  printf 'DERIVE_VIOLATIONS=%s\n' "$DERIVE_VIOLATIONS"
  printf 'ALLOWLIST_STALE=%s\n' "$ALLOWLIST_STALE"
  printf 'ALLOWLIST_GROWTH=%s\n' "$ALLOWLIST_GROWTH"
  printf 'BASELINE_MISMATCH=%s\n' "$BASELINE_MISMATCH"
  printf 'PIN_UNRESOLVED=%s\n' "$PIN_UNRESOLVED"
  if [ "$FAIL" = "0" ]; then
    echo "RESULT: PASS"
  else
    echo "RESULT: FAIL"
  fi
fi

[ "$FAIL" = "0" ] && exit 0 || exit 1
