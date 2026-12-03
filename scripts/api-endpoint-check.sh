#!/usr/bin/env bash
# =============================================================================
# scripts/api-endpoint-check.sh — endpoint existence checker (issue #2776).
#
# Single authority for "which endpoints exist" = the routes registered in
# backend/main.go. Planner documents (Issues, plans) and api.md drift are both
# checked against that registry. Never re-implement route extraction elsewhere
# (#2776 D2).
#
# Modes (all read-only):
#   --extract [--main-go FILE]
#       Prints "METHOD /api/path" per registered route (sorted, de-duplicated)
#       and a final "TOTAL=<n>" line.
#
#   --check FILE [--main-go FILE] [--quiet]
#       Extracts "METHOD <path>" references from FILE (backticked or in table
#       cells) and compares each against the registry:
#         OK: METHOD /api/path
#         UNKNOWN_ENDPOINT: METHOD /api/path (line N)
#         BAD_PREFIX: METHOD <raw path> (line N)   (#2946: no /api prefix)
#       Last line: "OK=<n> UNKNOWN=<m> TOTAL=<t>"; BAD_PREFIX counts as unknown.
#       Zero extracted references print "WARN:NO_ENDPOINTS_FOUND" (no summary
#       line) and exit 1 — an empty document is NOT a pass (#2946 D2).
#       --quiet suppresses only OK lines; failures always print.
#       Exit: 0 = all known, 1 = at least one unknown/bad-prefix/zero refs,
#             2 = unusable input.
#
#   --coverage [--doc FILE] [--main-go FILE] [--json]
#       api.md coverage of the registry: COVERED/MISSING/STALE/TOTAL/PCT.
#       Report-only (thresholds belong to the follow-up task, #2776 D4).
#       Exit: 0 always (2 only when an input file is unusable).
#
# Normalisation (single implementation, see normalize_path):
#   * query / fragment stripped;
#   * {x} / <x> / :x / *x segments collapse to :id;
#   * paths without the /api prefix get it (main.go registers group-relative
#     paths under r.Group("/api")).
#
# Exit: 0 ok, 1 check found unknown endpoints, 2 usage/unusable input.
# =============================================================================
set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
MAIN_GO="$REPO_ROOT/backend/main.go"
DOC="$REPO_ROOT/docs/spec/api/api.md"
MODE=""
CHECK_FILE=""
QUIET=0
JSON_OUT=0
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/api-endpoint-check.XXXXXX")" || exit 2
REGFILE="$WORKDIR/registry.txt"
DOCFILE="$WORKDIR/doc.txt"
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT

usage() {
  sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'
}

die() { echo "ERROR: $*" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --extract) MODE="extract"; shift ;;
    --check) MODE="check"; CHECK_FILE="${2:-}"; shift 2 ;;
    --coverage) MODE="coverage"; shift ;;
    --main-go) MAIN_GO="${2:-}"; shift 2 ;;
    --doc) DOC="${2:-}"; shift 2 ;;
    --quiet) QUIET=1; shift ;;
    --json) JSON_OUT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

[ -n "$MODE" ] || die "no mode given (use --extract, --check FILE or --coverage)"

# ---------------------------------------------------------------- normalisation
# normalize_path prints the canonical form of a request path.
#
# The registry stores group-relative paths ("/users"), documents usually spell
# the full path ("/api/users"); both must compare equal, and every parameter
# placeholder form must collapse to ":id" so `:uid` and `{id}` are not reported
# as different endpoints.
normalize_path() {
  local raw="$1" seg out="" path
  path="${raw%%\?*}"
  path="${path%%#*}"
  case "$path" in
    /api|/api/*) ;;
    /*) path="/api$path" ;;
    *)  path="/api/$path" ;;
  esac
  local IFS='/'
  local -a segs=()
  read -r -a segs <<< "${path#/}"
  for seg in "${segs[@]}"; do
    [ -n "$seg" ] || continue
    if [[ "$seg" == \{*\} || "$seg" == \<*\> || "$seg" == :* || "$seg" == \** ]]; then
      seg=":id"
    fi
    out="$out/$seg"
  done
  [ -n "$out" ] || out="/"
  printf '%s' "$out"
}

# ---------------------------------------------------------------- route extract
# extract_routes prints "METHOD /api/path" for every registration in main.go.
extract_routes() {
  local f="$1"
  [ -f "$f" ] || die "E_MAIN_GO_INVALID: main.go not found: $f"
  grep -oE '(GET|POST|PUT|DELETE|PATCH)\("[^"]+"' "$f" \
    | sed -E 's/^([A-Z]+)\("(.*)"$/\1 \2/' \
    | while IFS=' ' read -r method path; do
        [ -n "$method" ] || continue
        printf '%s %s\n' "$method" "$(normalize_path "$path")"
      done \
    | sort -u
}

require_registry() {
  local routes
  routes="$(extract_routes "$MAIN_GO")" || exit 2
  if [ -z "$routes" ]; then
    die "E_MAIN_GO_INVALID: no routes parsed from $MAIN_GO"
  fi
  printf '%s\n' "$routes"
}

# ------------------------------------------------------------------ doc extract
# extract_refs prints "LINE<TAB>METHOD<TAB>/api/path" for each endpoint reference
# in a Markdown/text file: backticked references and bare ones inside table
# cells both work, because the pattern only needs METHOD followed by /api/...
extract_refs() {
  local f="$1"
  [ -f "$f" ] || die "E_FILE_INVALID: file not found: $f"
  awk '
    {
      s = $0
      while (match(s, /(GET|POST|PUT|DELETE|PATCH)[ \t]+`?\/api\/[^ \t`"|,;)\]]+/)) {
        ref = substr(s, RSTART, RLENGTH)
        s = substr(s, RSTART + RLENGTH)
        gsub(/`/, "", ref)
        print NR "\t" ref
      }
    }
  ' "$f"
}

# --------------------------------------------------- doc extract (--check only)
# extract_refs_any prints "LINE<TAB>METHOD<TAB>PATH" for endpoint-looking
# references *including* paths without the /api prefix (#2946). Only --check
# consumes it: unprefixed references must surface as BAD_PREFIX instead of
# silently disappearing (the #2772 deviation shape: /merchant/..., /addresses).
#
# The method set matches the external ENDPOINT_RE used by
# ~/.config/opencode/scripts/plan-lint.sh and ops-followup.sh (HEAD/OPTIONS
# included) so an external trigger can never collapse into TOTAL=0 (#2946 D4).
# extract_refs() above is intentionally untouched: --coverage keeps its
# /api-only semantics (#2946 D3).
extract_refs_any() {
  local f="$1"
  [ -f "$f" ] || die "E_FILE_INVALID: file not found: $f"
  awk '
    {
      s = $0
      while (match(s, /(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)[ \t]+`?\/[^ \t`"|,;)\]]+/)) {
        ref = substr(s, RSTART, RLENGTH)
        s = substr(s, RSTART + RLENGTH)
        gsub(/`/, "", ref)
        print NR "\t" ref
      }
    }
  ' "$f"
}

# ------------------------------------------------------------------ check mode
cmd_check() {
  [ -n "$CHECK_FILE" ] || die "E_FILE_INVALID: --check requires a file"
  [ -f "$CHECK_FILE" ] || die "E_FILE_INVALID: file not found: $CHECK_FILE"
  local ok=0 unknown=0 total=0 line method path norm
  require_registry > "$REGFILE" || exit 2

  while IFS=$'\t' read -r line ref; do
    [ -n "${ref:-}" ] || continue
    method="${ref%% *}"
    path="${ref#* }"
    total=$((total + 1))
    # #2946 D1/D5: a path without the /api prefix is a violation, not something
    # to auto-complete (auto-completing would make the #2772 documents look OK).
    # The raw path is printed so the document can be fixed verbatim.
    case "$path" in
      /api|/api/*) ;;
      *)
        unknown=$((unknown + 1))
        printf 'BAD_PREFIX: %s %s (line %s)\n' "$method" "$path" "$line"
        continue
        ;;
    esac
    norm="$(normalize_path "$path")"
    if grep -Fxq -- "$method $norm" "$REGFILE"; then
      ok=$((ok + 1))
      [ "$QUIET" = "1" ] || printf 'OK: %s %s\n' "$method" "$norm"
    else
      unknown=$((unknown + 1))
      printf 'UNKNOWN_ENDPOINT: %s %s (line %s)\n' "$method" "$norm" "$line"
    fi
  done < <(extract_refs_any "$CHECK_FILE")

  # #2946 D2: zero references must fail loudly (empty file / prose-only).
  if [ "$total" -eq 0 ]; then
    printf 'WARN:NO_ENDPOINTS_FOUND\n'
    return 1
  fi

  printf 'OK=%d UNKNOWN=%d TOTAL=%d\n' "$ok" "$unknown" "$total"
  [ "$unknown" -eq 0 ] || return 1
  return 0
}

# --------------------------------------------------------------- coverage mode
cmd_coverage() {
  local covered=0 missing=0 stale=0 total=0 pct=0
  require_registry > "$REGFILE" || exit 2
  [ -f "$DOC" ] || die "E_FILE_INVALID: doc not found: $DOC"

  # Registry and document sets are compared as sorted files: per-entry `grep`
  # pipelines made the counts jitter (SIGPIPE on the writer side) and are slow.
  extract_refs "$DOC" \
    | while IFS=$'\t' read -r _line ref; do
        [ -n "${ref:-}" ] || continue
        printf '%s %s\n' "${ref%% *}" "$(normalize_path "${ref#* }")"
      done \
    | sort -u > "$DOCFILE"

  total="$(wc -l < "$REGFILE" | tr -d ' ')"
  covered="$(comm -12 "$REGFILE" "$DOCFILE" | wc -l | tr -d ' ')"
  missing=$((total - covered))
  stale="$(comm -13 "$REGFILE" "$DOCFILE" | wc -l | tr -d ' ')"

  [ "$total" -gt 0 ] && pct=$((covered * 100 / total))

  if [ "$JSON_OUT" = "1" ]; then
    printf '{"covered":%d,"missing":%d,"stale":%d,"total":%d,"pct":%d}\n' \
      "$covered" "$missing" "$stale" "$total" "$pct"
  else
    printf 'COVERED=%d MISSING=%d STALE=%d TOTAL=%d PCT=%d\n' \
      "$covered" "$missing" "$stale" "$total" "$pct"
  fi
  return 0
}

# ------------------------------------------------------------------------ main
case "$MODE" in
  extract)
    require_registry > "$REGFILE" || exit 2
    cat "$REGFILE"
    printf 'TOTAL=%d\n' "$(wc -l < "$REGFILE" | tr -d ' ')"
    ;;
  check)
    cmd_check
    exit $?
    ;;
  coverage)
    cmd_coverage
    exit $?
    ;;
esac
