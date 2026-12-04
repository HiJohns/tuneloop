#!/usr/bin/env bash
# check-coverage-table-3021.sh — as-built gate for ui.md §7 "Features.md 覆盖率验证"
#
# Background (#3021): §7 used to carry 16 rows of unconditional "✅ / 100%" claims
# with no as-built basis, so reviews and planning treated unimplemented
# capabilities (asset map / Timeline / shadow-user badge / rent-to-own progress /
# commission / favorites ...) as delivered. This runner turns "every claim needs
# an as-built basis" into a machine check.
#
# Contract (Accepted Plan #3021 Rev 1):
#   r1  table shape + basis syntax + rate/basis consistency + footer counters
#   r2  basis path existence + page routing + missing: reference + 6 known-false rows
#   r3  red/green: the same parser on the fix parent (16 rows without basis) vs HEAD
#
# Usage:
#   check-coverage-table-3021.sh r1|r2|r3 [--doc PATH] [--out-dir DIR] [--base REF]
#
# Defaults: --doc docs/spec/ui/ui.md, --out-dir docs/evidence/3021.
# Every artifact starts with "# build=<v> # commit=<sha> # dirty=<bool>" and ends
# with "# RESULT=PASS|FAIL". Exit 0 = PASS, 1 = FAIL, 2 = usage/infrastructure.
set -uo pipefail

MODE=""
DOC="docs/spec/ui/ui.md"
OUT_DIR="docs/evidence/3021"
BASE_REF=""

usage() {
  sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    r1|r2|r3) MODE="$1"; shift ;;
    --doc) DOC="${2:-}"; shift 2 ;;
    --out-dir) OUT_DIR="${2:-}"; shift 2 ;;
    --base) BASE_REF="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$MODE" ] || { usage >&2; exit 2; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR:not a git repository" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd -P)" || exit 2
cd "$ROOT" || exit 2

case "$DOC" in /*) DOC_ABS="$DOC" ;; *) DOC_ABS="$ROOT/${DOC#./}" ;; esac
case "$OUT_DIR" in /*) OUT_ABS="$OUT_DIR" ;; *) OUT_ABS="$ROOT/${OUT_DIR#./}" ;; esac
[ -f "$DOC_ABS" ] || { echo "ERROR:doc not found: $DOC" >&2; exit 2; }

case "$MODE" in
  r1) ARTIFACT="R1-table-shape.txt" ;;
  r2) ARTIFACT="R2-basis-paths.txt" ;;
  r3) ARTIFACT="R3-baseline-red.txt" ;;
esac

# ---------------------------------------------------------------- provenance
HEAD_SHA="$(git rev-parse HEAD)"
BUILD="1.0.$(git rev-parse --short HEAD)"
# Evidence artifacts and tmp/ scratch are the outputs of this very run; a clean
# source tree is what the provenance line must describe.
DIRTY_LINES="$(git status --porcelain 2>/dev/null | grep -Ev '^(..|\?\?) (docs/evidence/3021/|tmp/)' || true)"
if [ -n "$DIRTY_LINES" ]; then DIRTY=true; else DIRTY=false; fi
PROVENANCE="# build=$BUILD # commit=$HEAD_SHA # dirty=$DIRTY"

EXPECTED_ROWS=16

FAILED=0
report() { printf '%s\n' "$*"; }

# --------------------------------------------------------------- extraction
# Prints the markdown table rows of §7 as TAB-separated fields:
#   idx  module  items  mini  pc  rate  basis  ncols
SECTION_RE='^## 五、Features[.]md 覆盖率验证'
section_lines() { # file
  awk -v re="$SECTION_RE" '
    $0 ~ re { ins = 1; next }
    ins && /^##[[:space:]]/ { exit }
    ins { print }
  ' "$1"
}

table_rows() { # file
  section_lines "$1" | awk -F'|' '
    /^\|/ {
      line = $0
      n = split(line, a, "|")
      split("", f)
      for (i = 1; i <= n; i++) {
        v = a[i]
        gsub(/^[[:space:]]+/, "", v)
        gsub(/[[:space:]]+$/, "", v)
        f[i] = v
      }
      if (f[2] == "功能模块") next
      if (f[2] ~ /^:?-+:?$/) next
      mod = f[2]
      gsub(/^\*+/, "", mod)
      gsub(/\*+$/, "", mod)
      printf "%d\t%s\t%s\t%s\t%s\t%s\t%s\t%d\n", idx + 1, mod, f[3], f[4], f[5], f[6], f[7], n - 2
      idx++
    }'
}

valid_basis() { # basis
  case "$1" in
    evidence:*) [[ "$1" =~ ^evidence:[^[:space:]]+$ ]] ;;
    partial:*) [[ "$1" =~ ^partial:[^[:space:]]+$ ]] ;;
    missing:*) [[ "$1" =~ ^missing:#[0-9]+$ ]] || [ "$1" = "missing:unfiled" ] ;;
    *) return 1 ;;
  esac
}

basis_class() { # basis -> evidence|partial|missing|<empty>
  case "$1" in
    evidence:*) printf 'evidence' ;;
    partial:*) printf 'partial' ;;
    missing:*) printf 'missing' ;;
    *) printf '' ;;
  esac
}

basis_path() { printf '%s' "${1#*:}"; }

rate_ok() { # class rate
  local cls="$1" rate="$2"
  case "$cls" in
    evidence) [ "$rate" = "100%" ] ;;
    partial) [ "$rate" != "100%" ] && [[ "$rate" =~ ^[0-9]{1,3}%$ ]] ;;
    missing) [ "$rate" = "0%" ] || [[ "$rate" == *未实现* ]] ;;
    *) return 1 ;;
  esac
}

page_routing() { # return routed|unrouted|na for a PC page path
  local rel="$1"
  case "$rel" in
    frontend-pc/src/pages/*) ;;
    *) printf 'na'; return 0 ;;
  esac
  local module="./pages/${rel#frontend-pc/src/pages/}"
  module="${module%.jsx}"
  local app import_line comp
  app="$(git show HEAD:frontend-pc/src/App.jsx 2>/dev/null)" || { printf 'unrouted'; return 0; }
  import_line="$(printf '%s\n' "$app" | grep -F "'$module'" | head -1)"
  [ -n "$import_line" ] || { printf 'unrouted'; return 0; }
  comp="$(printf '%s' "$import_line" | sed -E "s/^.*import[[:space:]]+([A-Za-z0-9_]+)[[:space:]]+from.*$/\1/")"
  [ -n "$comp" ] || { printf 'unrouted'; return 0; }
  if printf '%s\n' "$app" | grep -E "<${comp}[[:space:]/>]" >/dev/null; then
    printf 'routed'
  else
    printf 'unrouted'
  fi
}

known_false_keys() { printf '%s\n' "个人中心" "租转售" "财务结算" "资产审计" "管理增强" "技术增强@影子用户标识"; }

row_matches_known_false() { # module items key
  local module="$1" items="$2" key="$3"
  case "$key" in
    *"@"*)
      local base="${key%%@*}" marker="${key#*@}"
      [ "$module" = "$base" ] && [[ "$items" == *"$marker"* ]] ;;
    *)
      [ "$module" = "$key" ] ;;
  esac
}

# ---------------------------------------------------------------- r1 checks
run_r1() {
  local rows rows_count invalid_basis mismatch footer_raw footer_ok=0
  local e_cnt=0 p_cnt=0 m_cnt=0
  rows="$(table_rows "$DOC_ABS")"
  rows_count="$(printf '%s\n' "$rows" | sed '/^$/d' | wc -l | tr -d ' ')"

  invalid_basis=0
  mismatch=0
  while IFS=$'\t' read -r idx module items mini pc rate basis ncols; do
    [ -n "${idx:-}" ] || continue
    local cls row_ok=1
    cls="$(basis_class "$basis")"
    if [ "$ncols" != "6" ] || ! valid_basis "$basis"; then
      invalid_basis=$((invalid_basis + 1)); row_ok=0
    fi
    if [ -z "$cls" ] || ! rate_ok "$cls" "$rate"; then
      mismatch=$((mismatch + 1)); row_ok=0
    fi
    case "$cls" in
      evidence) e_cnt=$((e_cnt + 1)) ;;
      partial) p_cnt=$((p_cnt + 1)) ;;
      missing) m_cnt=$((m_cnt + 1)) ;;
    esac
    local verdict=ok; [ "$row_ok" = "1" ] || verdict=bad
    report "ROW=$idx MODULE=$module BASIS=${cls:-invalid} RATE=$rate RESULT=$verdict"
  done <<< "$rows"

  footer_raw="$(section_lines "$DOC_ABS" | grep -E '^\*\*总体覆盖率' | head -1)"
  local f_e f_p f_m f_t
  f_e="$(printf '%s' "$footer_raw" | sed -nE 's/.*evidence: ([0-9]+) 项.*/\1/p')"
  f_p="$(printf '%s' "$footer_raw" | sed -nE 's/.*partial: ([0-9]+) 项.*/\1/p')"
  f_m="$(printf '%s' "$footer_raw" | sed -nE 's/.*missing: ([0-9]+) 项.*/\1/p')"
  f_t="$(printf '%s' "$footer_raw" | sed -nE 's/.*= ([0-9]+) 项.*/\1/p')"
  if [ -n "$f_e" ] && [ -n "$f_p" ] && [ -n "$f_m" ] && [ -n "$f_t" ] \
     && [ "$f_e" = "$e_cnt" ] && [ "$f_p" = "$p_cnt" ] && [ "$f_m" = "$m_cnt" ] \
     && [ "$f_t" = "$EXPECTED_ROWS" ] && [ "$((e_cnt + p_cnt + m_cnt))" = "$EXPECTED_ROWS" ]; then
    footer_ok=1
  fi

  report "COVERAGE_ROWS=$rows_count"
  report "COVERAGE_ROWS_INVALID_BASIS=$invalid_basis"
  report "COVERAGE_RATE_BASIS_MISMATCH=$mismatch"
  report "COVERAGE_FOOTER_CONSISTENT=$footer_ok"
  report "COVERAGE_FOOTER=${footer_raw:-<missing>}"

  if [ "$rows_count" = "$EXPECTED_ROWS" ] && [ "$invalid_basis" = "0" ] \
     && [ "$mismatch" = "0" ] && [ "$footer_ok" = "1" ]; then
    report "R1_OK=1"
    return 0
  fi
  report "R1_OK=0"
  return 1
}

# ---------------------------------------------------------------- r2 checks
run_r2() {
  local rows paths_missing=0 no_evidence=0 missing_no_ref=0 known_corrected=0
  local known_total=0
  rows="$(table_rows "$DOC_ABS")"

  while IFS=$'\t' read -r idx module items mini pc rate basis ncols; do
    [ -n "${idx:-}" ] || continue
    local cls routing=- note=""
    # A "missing:" claim must name an existing requirement Issue (#N) or be
    # explicitly unfiled. A bare/ill-formed reference is its own defect class.
    if [[ "$basis" == missing:* ]]; then
      if [ "$basis" = "missing:unfiled" ] || [[ "$basis" =~ ^missing:#[0-9]+$ ]]; then
        report "ROW=$idx MODULE=$module BASIS=missing REF=$(basis_path "$basis") RESULT=ok"
      else
        missing_no_ref=$((missing_no_ref + 1))
        report "ROW=$idx MODULE=$module BASIS=${basis:-<empty>} RESULT=bad(no-ref)"
      fi
      continue
    fi
    cls="$(basis_class "$basis")"
    if [ -z "$cls" ] || ! valid_basis "$basis"; then
      no_evidence=$((no_evidence + 1))
      report "ROW=$idx MODULE=$module BASIS=${basis:-<empty>} RESULT=bad(no-basis)"
      continue
    fi
    case "$cls" in
      evidence|partial)
        local path
        path="$(basis_path "$basis")"
        if ! git cat-file -e "HEAD:$path" 2>/dev/null; then
          paths_missing=$((paths_missing + 1))
          note="PATH_MISSING"
        else
          routing="$(page_routing "$path")"
          if [ "$cls" = "evidence" ] && [ "$routing" = "unrouted" ]; then
            paths_missing=$((paths_missing + 1))
            note="UNROUTED_EVIDENCE"
          fi
        fi
        report "ROW=$idx MODULE=$module BASIS=$cls PATH=$path ROUTING=$routing RESULT=${note:-ok}"
        ;;
    esac
  done <<< "$rows"

  # The six claims proven false by #3021 §0 must no longer read 100%.
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    known_total=$((known_total + 1))
    local found=0 corrected=0
    while IFS=$'\t' read -r idx module items mini pc rate basis ncols; do
      [ -n "${idx:-}" ] || continue
      if row_matches_known_false "$module" "$items" "$key"; then
        if [ "$module" = "技术增强" ] && [[ "$items" == *白标化* ]] && [[ "$key" == *影子用户标识* ]]; then
          continue
        fi
        found=1
        if [ "$rate" != "100%" ]; then corrected=1; fi
        report "KNOWN_FALSE KEY=$key ROW=$idx RATE=$rate CORRECTED=$corrected"
        break
      fi
    done <<< "$rows"
    if [ "$found" = "1" ] && [ "$corrected" = "1" ]; then
      known_corrected=$((known_corrected + 1))
    fi
  done <<< "$(known_false_keys)"

  report "COVERAGE_EVIDENCE_PATHS_MISSING=$paths_missing"
  report "COVERAGE_CLAIM_WITHOUT_EVIDENCE=$no_evidence"
  report "COVERAGE_MISSING_WITHOUT_REF=$missing_no_ref"
  report "COVERAGE_KNOWN_FALSE_CORRECTED=$known_corrected"
  report "COVERAGE_KNOWN_FALSE_TOTAL=$known_total"

  if [ "$paths_missing" = "0" ] && [ "$no_evidence" = "0" ] \
     && [ "$missing_no_ref" = "0" ] && [ "$known_corrected" = "6" ]; then
    report "R2_OK=1"
    return 0
  fi
  report "R2_OK=0"
  return 1
}

# ---------------------------------------------------------------- r3 checks
run_r3() {
  local fix base base_kind base_rows base_without head_without red_green=0
  fix="$(git log --format=%H --grep='^fix(issue-3021)' -1 2>/dev/null || true)"
  if [ -z "$fix" ]; then
    fix="$(git log --format=%H --grep='issue-3021' --reverse 2>/dev/null | head -1 || true)"
  fi
  if [ -n "$BASE_REF" ] && [ -n "$fix" ] && [ "$(git rev-parse "${fix}^" 2>/dev/null)" = "$(git rev-parse "$BASE_REF" 2>/dev/null)" ]; then
    base="$(git rev-parse "$BASE_REF")"; base_kind=parent
  elif [ -n "$BASE_REF" ]; then
    base="$(git rev-parse "$BASE_REF" 2>/dev/null || true)"; base_kind=explicit
  elif [ -n "$fix" ]; then
    base="$(git rev-parse "${fix}^" 2>/dev/null || true)"; base_kind=parent
  else
    base=""; base_kind=none
  fi

  if [ -z "$base" ]; then
    report "R3_BASE_KIND=none"
    report "R3_BASE_CLAIM_WITHOUT_EVIDENCE=-1"
    report "R3_HEAD_CLAIM_WITHOUT_EVIDENCE=-1"
    report "R3_RED_GREEN=0"
    report "R3_OK=0"
    return 1
  fi

  local tmp_base
  mkdir -p "$ROOT/tmp"
  tmp_base="$(mktemp "$ROOT/tmp/coverage3021-base.XXXXXX")"
  git show "$base:docs/spec/ui/ui.md" > "$tmp_base" 2>/dev/null || {
    rm -f "$tmp_base"
    report "R3_BASE_KIND=$base_kind"
    report "R3_BASE_CLAIM_WITHOUT_EVIDENCE=-1"
    report "R3_HEAD_CLAIM_WITHOUT_EVIDENCE=-1"
    report "R3_RED_GREEN=0"
    report "R3_OK=0"
    return 1
  }

  base_rows="$(table_rows "$tmp_base" | sed '/^$/d' | wc -l | tr -d ' ')"
  base_without="$(count_without_evidence "$tmp_base")"
  head_without="$(count_without_evidence "$DOC_ABS")"
  rm -f "$tmp_base"

  if [ "$base_kind" = "parent" ] && [ "$base_rows" = "$EXPECTED_ROWS" ] \
     && [ "$base_without" = "$EXPECTED_ROWS" ] && [ "$head_without" = "0" ]; then
    red_green=1
  fi

  report "R3_BASE=$(git rev-parse --short "$base")"
  report "R3_BASE_KIND=$base_kind"
  report "R3_BASE_ROWS=$base_rows"
  report "R3_BASE_CLAIM_WITHOUT_EVIDENCE=$base_without"
  report "R3_HEAD_CLAIM_WITHOUT_EVIDENCE=$head_without"
  report "R3_RED_GREEN=$red_green"
  if [ "$red_green" = "1" ]; then
    report "R3_OK=1"
    return 0
  fi
  report "R3_OK=0"
  return 1
}

count_without_evidence() { # file
  local rows n=0
  rows="$(table_rows "$1")"
  while IFS=$'\t' read -r idx module items mini pc rate basis ncols; do
    [ -n "${idx:-}" ] || continue
    if [ "$ncols" != "6" ] || ! valid_basis "$basis"; then
      n=$((n + 1))
    fi
  done <<< "$rows"
  printf '%s' "$n"
}

# ------------------------------------------------------------------- driver
mkdir -p "$ROOT/tmp"
BODY="$(mktemp "$ROOT/tmp/coverage3021-body.XXXXXX")"
trap 'rm -f "$BODY"' EXIT

RC=0
{
  report "$PROVENANCE"
  report "# issue=3021 mode=$MODE doc=${DOC#"$ROOT"/} head=$(git rev-parse --short HEAD)"
  report ""
  case "$MODE" in
    r1) run_r1 || RC=1 ;;
    r2) run_r2 || RC=1 ;;
    r3) run_r3 || RC=1 ;;
  esac
} > "$BODY" 2>&1

if [ "$RC" = "0" ]; then
  report "# RESULT=PASS" >> "$BODY"
else
  report "# RESULT=FAIL" >> "$BODY"
fi

if [ "$DIRTY" = "true" ]; then
  # Dirty source tree cannot produce trustworthy evidence (plan R1/R2/R3 contract).
  report "# WARN=dirty-tree" >> "$BODY"
  sed -i 's/^# RESULT=PASS$/# RESULT=FAIL/' "$BODY" 2>/dev/null || true
  RC=1
fi

mkdir -p "$OUT_ABS"
cp "$BODY" "$OUT_ABS/$ARTIFACT"
cat "$BODY"
if [ "$RC" = "0" ]; then exit 0; fi
exit 1
