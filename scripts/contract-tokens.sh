#!/usr/bin/env bash
# =============================================================================
# scripts/contract-tokens.sh — evidence-contract token extractor / verifier (#3046)
#
# The plan's `## Evidence Contract` table is the ONLY source of truth for the
# acceptance tokens an evidence artifact must contain. This tool parses that
# table so that runners never hand-copy tokens:
#
#   contract-tokens.sh --plan <plan.md> [--issue N] --checklist
#   contract-tokens.sh --plan <plan.md> [--issue N] --verify [--dir DIR]
#   contract-tokens.sh --plan <new.md> [--issue N] --diff <old.md>
#   contract-tokens.sh --plan <plan.md> [--issue N] --lint-plan
#
# Contract table (canonical 7 columns):
#   | 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
#
# Token form: NAME=VALUE with NAME = [A-Z][A-Z0-9_]* and VALUE = integer.
# Placeholders such as `<n>` are derived values and are not checked literally.
#
# Diagnostics (stable prefixes):
#   MISS:<row>:<token>
#   VALUE_MISMATCH:<row>:<token> expected=<x> actual=<y>
#   BAD_ARTIFACT:<row>:<path> reason=<missing|empty|tmp|multi|nonrepo>
#   PROVENANCE_MISSING:<row>:<path>
#   NO_TOKENS:<row>
#   TOKEN_DUPLICATE:<row>:<token>
#   INCONSISTENT_GRANULARITY:<row>:<detail>
#   MANUAL_ROW:<row>
#   TOKEN_ADDED / TOKEN_REMOVED / TOKEN_CHANGED (diff mode)
#
# Exit codes: 0 pass, 1 red (contract violated), 2 usage / infrastructure error.
#
# Dependency policy (Decision Lock D6): this tool must stay repo-local and
# self-contained — it must not source anything under ~/.config/opencode.
# =============================================================================
set -uo pipefail

PROG="$(basename "$0")"

usage() {
  cat <<'USAGE'
usage: contract-tokens.sh --plan <plan.md> [--issue N] MODE
  MODE:
    --checklist            print the per-row implementation checklist
    --verify [--dir DIR]   verify each artifact holds the contract tokens/values
    --diff <old.md>        list token add/remove/change vs an older plan
    --lint-plan            validate contract table shape (columns/artifact/tokens)
exit: 0 pass, 1 red, 2 usage or infrastructure error
USAGE
}

PLAN=""
ISSUE=""
MODE=""
OLD_PLAN=""
ARTIFACT_BASE="."

while [ $# -gt 0 ]; do
  case "$1" in
    --plan) PLAN="${2:-}"; shift 2 ;;
    --issue) ISSUE="${2:-}"; shift 2 ;;
    --checklist) MODE="checklist"; shift ;;
    --verify) MODE="verify"; shift ;;
    --lint-plan) MODE="lint"; shift ;;
    --diff) MODE="diff"; OLD_PLAN="${2:-}"; shift 2 ;;
    --dir) ARTIFACT_BASE="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$PLAN" ] || { echo "ERROR: --plan is required" >&2; usage >&2; exit 2; }
[ -n "$MODE" ] || { echo "ERROR: one MODE flag is required" >&2; usage >&2; exit 2; }
[ -r "$PLAN" ] || { echo "ERROR: plan not readable: $PLAN" >&2; exit 2; }
if [ "$MODE" = "diff" ]; then
  [ -n "$OLD_PLAN" ] && [ -r "$OLD_PLAN" ] || { echo "ERROR: --diff needs a readable old plan" >&2; exit 2; }
fi

FAIL=0
red() { printf '%s\n' "$*"; FAIL=1; }

# ---------------------------------------------------------------------------
# Row extraction
#
# Emits one TSV line per contract row:
#   row \t command \t artifact-cell \t assert \t expected \t negative \t owner \t ncols
# ---------------------------------------------------------------------------
parse_rows() { # <plan-file>
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function emit(line,   n, start, end, i, cnt, col) {
      n = split(line, p, "|")
      if (n < 4) return
      start = 1; end = n
      if (trim(p[1]) == "") start = 2
      if (trim(p[n]) == "") end = n - 1
      cnt = end - start + 1
      if (cnt < 3) return
      for (i = start; i <= end; i++) col[i - start + 1] = trim(p[i])
      # header row and markdown separator row
      if (col[1] ~ /行[ \t]*ID/ || col[1] ~ /^Row/) return
      if (col[1] ~ /^[-: ]+$/) return
      if (col[1] == "") return
      for (i = cnt + 1; i <= 7; i++) col[i] = ""
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\n", col[1], col[2], col[3], col[4], col[5], col[6], col[7], cnt
    }
    {
      if ($0 ~ /^#+[ \t]/) {
        head = $0
        sub(/^#+[ \t]+/, "", head)
        sub(/^[0-9]+[.)]?[ \t]+/, "", head)
        insec = (head ~ /^Evidence Contract([ \t]|$)/)
        next
      }
      if (!insec) next
      if ($0 ~ /^[ \t]*\|/) emit($0)
    }
  ' "$1"
}

# ---------------------------------------------------------------------------
# Cell helpers
# ---------------------------------------------------------------------------

# Backticked, space-free spans of an artifact cell (one span = one artifact).
extract_artifacts() { # <cell>
  printf '%s\n' "$1" \
    | grep -oE '`[^`]+`' 2>/dev/null \
    | sed 's/^`//; s/`$//' \
    | grep -vE '[[:space:]]' || true
}

# NAME=VALUE tokens of an assertion cell (integers only; placeholders skipped).
extract_tokens() { # <text>
  local text="$1"
  [ -n "$text" ] || return 0
  printf '%s\n' "$text" \
    | grep -oE '[A-Z][A-Z0-9_]*=[0-9]+' 2>/dev/null \
    | awk '!seen[$0]++' || true
}

# Derived placeholders (NAME=<n> style) — reported, never verified literally.
extract_derived() { # <text>
  printf '%s\n' "$1" | grep -oE '[A-Z][A-Z0-9_]*=<[A-Za-z0-9_]+>' 2>/dev/null | awk '!seen[$0]++' || true
}

is_prose() { # <row-assert-text>
  printf '%s' "$1" | grep -q 'assert_type:[[:space:]]*prose'
}

has_aggregate_decl() { # <full row line material>
  printf '%s' "$1" | grep -q 'aggregate_of:'
}

resolve_artifact() { # <artifact> <base-dir> -> path or empty
  local art="$1" base="$2"
  case "$art" in
    /*) [ -f "$art" ] && printf '%s\n' "$art" && return 0 ;;
  esac
  if [ -n "$base" ] && [ -f "$base/$art" ]; then printf '%s\n' "$base/$art"; return 0; fi
  [ -f "$art" ] && printf '%s\n' "$art" && return 0
  return 1
}

provenance_line_ok() { # <file>
  head -n 1 "$1" 2>/dev/null | grep -qE '^#[[:space:]]+build=1\.0\.[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+commit=[0-9a-f]{7,40}[[:space:]]+#[[:space:]]+dirty=(true|false)'
}

# Granularity: a token name that is simultaneously a standalone token and a
# prefix (NAME + "_") of another token in the same row mixes aggregate with
# per-platform granularity and must be declared with `aggregate_of:`.
granularity_conflict() { # <newline separated tokens> -> detail or empty
  local names name other
  names="$(printf '%s\n' "$1" | cut -d= -f1 | awk 'NF')"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    while IFS= read -r other; do
      [ -n "$other" ] || continue
      [ "$name" = "$other" ] && continue
      case "$other" in
        "${name}_"*) printf '%s/%s\n' "$name" "$other"; return 0 ;;
      esac
    done <<< "$names"
  done <<< "$names"
  return 1
}

# ---------------------------------------------------------------------------
# Modes
# ---------------------------------------------------------------------------

ROWS="$(parse_rows "$PLAN")"
if [ -z "$ROWS" ]; then
  case "$MODE" in
    diff) : ;;
    *) echo "ERROR: no contract rows found in $PLAN (missing '## Evidence Contract' table?)" >&2; exit 2 ;;
  esac
fi

mode_checklist() {
  local row cmd art_cell assert expected negative owner ncols
  while IFS=$'\t' read -r row cmd art_cell assert expected negative owner ncols; do
    [ -n "$row" ] || continue
    local artifacts tokens
    artifacts="$(extract_artifacts "$art_cell")"
    if is_prose "$assert"; then
      printf 'CHECKLIST:%s|%s|PROSE(manual)|%s\n' "$row" "${artifacts:-none}" "$(printf '%s' "$cmd" | tr -d '`')"
      continue
    fi
    tokens="$(extract_tokens "$assert")"
    if [ -z "$tokens" ]; then tokens="$(extract_tokens "$expected")"; fi
    local joined
    joined="$(printf '%s\n' "$tokens" | awk 'NF' | paste -sd' ' -)"
    printf 'CHECKLIST:%s|%s|%s|%s\n' "$row" "${artifacts:-none}" "${joined:-none}" "$(printf '%s' "$cmd" | tr -d '`')"
  done <<< "$ROWS"
  exit 0
}

mode_lint() {
  local row cmd art_cell assert expected negative owner ncols
  while IFS=$'\t' read -r row cmd art_cell assert expected negative owner ncols; do
    [ -n "$row" ] || continue

    if [ "${ncols:-0}" -lt 7 ]; then
      red "BAD_COLUMNS:$row:got=${ncols} expected=7"
    fi

    local artifacts
    artifacts="$(extract_artifacts "$art_cell")"
    local art_count
    art_count="$(printf '%s\n' "$artifacts" | awk 'NF' | wc -l | tr -d ' ')"
    if [ "$art_count" = "0" ]; then
      red "BAD_ARTIFACT:$row:${art_cell:-<empty>} reason=missing"
    elif [ "$art_count" -gt 1 ]; then
      red "BAD_ARTIFACT:$row:$(printf '%s\n' "$artifacts" | paste -sd, -) reason=multi"
    else
      case "$artifacts" in
        tmp/*|*/tmp/*) red "BAD_ARTIFACT:$row:$artifacts reason=tmp" ;;
      esac
    fi

    if is_prose "$assert"; then
      printf 'PROSE_ROW:%s\n' "$row"
      continue
    fi

    local tokens
    tokens="$(extract_tokens "$assert")"
    if [ -z "$tokens" ]; then tokens="$(extract_tokens "$expected")"; fi
    local derived
    derived="$(extract_derived "$assert")"
    if [ -n "$derived" ]; then
      printf 'DERIVED_TOKEN:%s:%s\n' "$row" "$(printf '%s\n' "$derived" | paste -sd, -)"
    fi

    if [ -z "$tokens" ]; then
      red "NO_TOKENS:$row"
      continue
    fi
    local detail
    if ! has_aggregate_decl "$cmd|$art_cell|$assert|$expected|$negative"; then
      if detail="$(granularity_conflict "$tokens")"; then
        red "INCONSISTENT_GRANULARITY:$row:$detail"
      fi
    fi
    local dup
    dup="$(printf '%s\n' "$tokens" | cut -d= -f1 | sort | uniq -d | paste -sd, -)"
    if [ -n "$dup" ]; then red "TOKEN_DUPLICATE:$row:$dup"; fi
  done <<< "$ROWS"

  if [ "$FAIL" = "0" ]; then
    echo "LINT: PASS"
    exit 0
  fi
  echo "LINT: FAIL"
  exit 1
}

mode_verify() {
  local hit=0 miss=0 mismatch=0 manual=0
  local row cmd art_cell assert expected negative owner ncols
  while IFS=$'\t' read -r row cmd art_cell assert expected negative owner ncols; do
    [ -n "$row" ] || continue

    if is_prose "$assert"; then
      printf 'MANUAL_ROW:%s\n' "$row"
      manual=$((manual + 1))
      continue
    fi

    local artifacts art_count
    artifacts="$(extract_artifacts "$art_cell")"
    art_count="$(printf '%s\n' "$artifacts" | awk 'NF' | wc -l | tr -d ' ')"
    if [ "$art_count" = "0" ]; then
      red "BAD_ARTIFACT:$row:${art_cell:-<empty>} reason=missing"
      continue
    fi
    if [ "$art_count" -gt 1 ]; then
      red "BAD_ARTIFACT:$row:$(printf '%s\n' "$artifacts" | paste -sd, -) reason=multi"
      continue
    fi
    local art path
    art="$(printf '%s\n' "$artifacts" | head -n 1)"
    case "$art" in
      tmp/*|*/tmp/*) red "BAD_ARTIFACT:$row:$art reason=tmp"; continue ;;
    esac
    if ! path="$(resolve_artifact "$art" "$ARTIFACT_BASE")"; then
      red "BAD_ARTIFACT:$row:$art reason=missing"
      continue
    fi
    if [ ! -s "$path" ]; then
      red "BAD_ARTIFACT:$row:$art reason=empty"
      continue
    fi
    if ! provenance_line_ok "$path"; then
      red "PROVENANCE_MISSING:$row:$art"
    fi

    local tokens
    tokens="$(extract_tokens "$assert")"
    if [ -z "$tokens" ]; then tokens="$(extract_tokens "$expected")"; fi
    if [ -z "$tokens" ]; then
      red "NO_TOKENS:$row"
      continue
    fi

    if ! has_aggregate_decl "$cmd|$art_cell|$assert|$expected|$negative"; then
      local detail
      if detail="$(granularity_conflict "$tokens")"; then
        red "INCONSISTENT_GRANULARITY:$row:$detail"
      fi
    fi

    local entry
    while IFS= read -r entry; do
      [ -n "$entry" ] || continue
      local name want actuals bad rc
      name="${entry%%=*}"
      want="${entry#*=}"
      actuals="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$path" 2>/dev/null \
        | grep -oE "${name}=[0-9]+" | cut -d= -f2 | sort -u || true)"
      if [ -z "$actuals" ]; then
        red "MISS:$row:$name"
        miss=$((miss + 1))
        continue
      fi
      bad="$(printf '%s\n' "$actuals" | grep -vx -- "$want" || true)"
      if [ -n "$bad" ]; then
        red "VALUE_MISMATCH:$row:$name expected=$want actual=$(printf '%s\n' "$bad" | paste -sd, -)"
        mismatch=$((mismatch + 1))
        continue
      fi
      hit=$((hit + 1))
    done <<< "$tokens"
  done <<< "$ROWS"

  printf 'VERIFY_HIT=%s\nVERIFY_MISS=%s\nVERIFY_MISMATCH=%s\nVERIFY_MANUAL=%s\n' \
    "$hit" "$miss" "$mismatch" "$manual"
  if [ "$FAIL" = "0" ]; then
    echo "VERIFY: PASS"
    exit 0
  fi
  echo "VERIFY: FAIL"
  exit 1
}

mode_diff() {
  local old_rows
  old_rows="$(parse_rows "$OLD_PLAN")"

  local tmpdir
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/contract-tokens-diff-XXXXXX")" || exit 2
  # shellcheck disable=SC2064
  trap "rm -rf '$tmpdir'" EXIT

  flatten() { # <rows> -> row \t name \t value
    local row cmd art_cell assert expected negative owner ncols
    while IFS=$'\t' read -r row cmd art_cell assert expected negative owner ncols; do
      [ -n "$row" ] || continue
      is_prose "$assert" && continue
      local tokens
      tokens="$(extract_tokens "$assert")"
      if [ -z "$tokens" ]; then tokens="$(extract_tokens "$expected")"; fi
      local entry
      while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        printf '%s\t%s\t%s\n' "$row" "${entry%%=*}" "${entry#*=}"
      done <<< "$tokens"
    done <<< "$1"
  }

  flatten "$old_rows" | sort > "$tmpdir/old.tsv"
  flatten "$ROWS" | sort > "$tmpdir/new.tsv"

  local added removed changed
  added="$(comm -13 "$tmpdir/old.tsv" "$tmpdir/new.tsv" || true)"
  removed="$(comm -23 "$tmpdir/old.tsv" "$tmpdir/new.tsv" || true)"

  local n_add=0 n_rem=0 n_chg=0
  local row name value
  while IFS=$'\t' read -r row name value; do
    [ -n "${row:-}" ] || continue
    printf 'TOKEN_ADDED:%s:%s=%s\n' "$row" "$name" "$value"
    n_add=$((n_add + 1))
  done <<< "$added"
  while IFS=$'\t' read -r row name value; do
    [ -n "${row:-}" ] || continue
    printf 'TOKEN_REMOVED:%s:%s=%s\n' "$row" "$name" "$value"
    n_rem=$((n_rem + 1))
  done <<< "$removed"

  # value changes: same row + same token name, different value
  while IFS=$'\t' read -r row name value; do
    [ -n "${row:-}" ] || continue
    local old_value
    old_value="$(awk -F'\t' -v r="$row" -v n="$name" '$1==r && $2==n {print $3}' "$tmpdir/old.tsv" | head -n 1)"
    if [ -n "$old_value" ] && [ "$old_value" != "$value" ]; then
      printf 'TOKEN_CHANGED:%s:%s old=%s new=%s\n' "$row" "$name" "$old_value" "$value"
      n_chg=$((n_chg + 1))
    fi
  done <<< "$(cat "$tmpdir/new.tsv")"

  # renames: one removed + one added with the same value inside the same row
  local r_name a_name a_value old_value
  while IFS=$'\t' read -r row r_name old_value; do
    [ -n "${row:-}" ] || continue
    while IFS=$'\t' read -r _ a_name a_value; do
      [ -n "${a_name:-}" ] || continue
      [ "$a_name" = "$r_name" ] && continue
      if [ "$a_value" = "$old_value" ]; then
        printf 'TOKEN_CHANGED:%s:%s->%s value=%s\n' "$row" "$r_name" "$a_name" "$a_value"
      fi
    done <<< "$(awk -F'\t' -v r="$row" '$1==r' "$tmpdir/new.tsv")"
  done <<< "$removed"

  printf 'DIFF_ADDED=%s\nDIFF_REMOVED=%s\nDIFF_CHANGED=%s\n' "$n_add" "$n_rem" "$n_chg"
  exit 0
}

case "$MODE" in
  checklist) mode_checklist ;;
  lint) mode_lint ;;
  verify) mode_verify ;;
  diff) mode_diff ;;
  *) echo "ERROR: unknown mode" >&2; exit 2 ;;
esac
