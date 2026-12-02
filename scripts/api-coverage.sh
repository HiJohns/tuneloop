#!/bin/bash
# api-coverage.sh — route coverage verification (Phase 4, #1583)
#
# Compares all routes registered in backend/main.go against API paths
# referenced in docs/cases/*.md YAML front-matter. Reports covered and
# uncovered routes. Exit code 1 when uncovered routes exist (usable as
# a CI gate).
#
# Usage:
#   bash scripts/api-coverage.sh [--verbose]
#   bash scripts/api-coverage.sh --json
#   bash scripts/api-coverage.sh --baseline <file>
#   bash scripts/api-coverage.sh --update-baseline <file>
#   bash scripts/api-coverage.sh [--cases-dir <dir>]
#
# Modes (#2777):
#   (default)            existing behaviour, byte-identical output; uncovered>0 → exit 1
#   --json               one-line JSON: routes/covered/exempt/uncovered/total/pct/business_total
#   --baseline FILE      "must not go down" gate: covered/pct below the baseline → exit 1
#   --update-baseline    atomically (re)write the baseline; byte-idempotent when the
#                        numbers are unchanged (captured_at/commit are kept)
#   --cases-dir DIR      replaces docs/cases (fixture injection only; never a default change)
#
# Counting contract:
#   routes         = every route registered in backend/main.go (de-duplicated)
#   covered        = routes referenced by the cases documents
#   exempt         = uncovered routes matching is_exempt() (infra/auth/admin families)
#   uncovered      = business routes with no cases reference
#   total          = routes == covered + exempt + uncovered
#   business_total = covered + uncovered (denominator of pct, same as the report line)
#
# Exit: 0 ok / gate held; 1 uncovered business routes (default) or BASELINE_DROP
#       (--baseline); 2 usage or invalid baseline input (never treated as 0).

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAIN_GO="$REPO_ROOT/backend/main.go"
CASES_DIR="$REPO_ROOT/docs/cases"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; NC='\033[0m'

MODE="report"
BASELINE_FILE=""
VERBOSE=0

usage() {
  sed -n '9,16p' "$0" | sed 's/^# \{0,1\}//'
}

die() { echo "ERROR: $*" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --json) MODE="json"; shift ;;
    --verbose) VERBOSE=1; shift ;;
    --baseline) [ $# -ge 2 ] || die "--baseline requires a file"; MODE="baseline"; BASELINE_FILE="$2"; shift 2 ;;
    --update-baseline) [ $# -ge 2 ] || die "--update-baseline requires a file"; MODE="update-baseline"; BASELINE_FILE="$2"; shift 2 ;;
    --cases-dir) [ $# -ge 2 ] || die "--cases-dir requires a directory"; CASES_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

[ "$MODE" = "json" ] && [ "$VERBOSE" = "1" ] && die "E_MODE_CONFLICT: --json and --verbose are mutually exclusive"

# 1. Extract all routes from main.go: METHOD + path (path params → :id).
#    Routes are registered under r.Group("/api"), so prefix accordingly.
extract_routes() {
  grep -oE '(GET|POST|PUT|DELETE|PATCH)\("[^"]+"' "$MAIN_GO" \
    | sed -E 's/^([A-Z]+)\("([^"]+)"/\1 \2/' \
    | awk '{print $1, "/api" $2}'
}

# 2. Extract API paths referenced in cases YAML (api.path + ops paths).
#    Normalize: strip template placeholders (/api/path), ensure /api prefix.
extract_case_apis() {
  grep -hoE '(path: /)[^,}"]+' "$CASES_DIR"/*.md 2>/dev/null \
    | sed -E 's/^.*path: //; s/[,"}]$//' \
    | grep -vE '^/api/path$' \
    | sed -E 's|^/api||; s|^|/api|' \
    | sort -u
}

# 3. Query strings are stripped from each route path before matching
#    (`${path%%\?*}` at the call site — the previous `normalize()` helper did the
#    same through a subshell).

ROUTES=$(extract_routes)
APIS=$(extract_case_apis)
ROUTE_COUNT=$(printf '%s\n' "$ROUTES" | sed '/^$/d' | wc -l | tr -d ' ')

# The cases reference set is loaded once into an array.
#
# Matching semantics are unchanged from the original implementation
# (`echo "$APIS" | grep -qF "$norm"`): a registered route counts as covered when
# ANY cases path contains it as a substring. Applying the same rule with `[[ ]]`
# keeps the result identical while avoiding the ~1400 process forks per run
# (measured: 37s → <1s), which made fixture-driven gates impractical.
mapfile -t CASE_PATHS <<< "$APIS"

is_covered() { # <normalized path>
  local norm="$1" cp
  for cp in "${CASE_PATHS[@]}"; do
    [ -n "$cp" ] || continue
    [[ "$cp" == *"$norm"* ]] && return 0
  done
  return 1
}

COVERED=0
UNCOVERED=0
EXEMPT=0

# The report header and the per-route warnings stay in the default (report) mode
# only: --json must emit a single JSON line and --baseline must stay greppable.
[ "$MODE" = "report" ] && echo "=== API 路由覆盖矩阵 ==="

# Routes that are intentionally outside the use-case scope (infra/auth/
# admin/system). These do not fail the gate.
is_exempt() {
  case "$1" in
    /api/health|/api/config*|/api/auth/*|/api/wx/*|/api/wechatpay/*|/api/setup/*|/api/iam/*|/api/wechat-bind/*|/api/admin/*|/api/merchant/*|/api/audit*|/api/users/*) return 0 ;;
    *) return 1 ;;
  esac
}

while IFS=' ' read -r method path; do
  [ -n "${method:-}" ] || continue
  norm="${path%%\?*}"

  # Match: any case API with same path (method-agnostic for now, since
  # YAML may omit the method on pure-display GET steps).
  if is_covered "$norm"; then
    COVERED=$((COVERED + 1))
    if [ "$VERBOSE" = "1" ]; then
      echo -e "  ${GREEN}✅ $method $path${NC}"
    fi
  elif is_exempt "$norm"; then
    EXEMPT=$((EXEMPT + 1))
  else
    UNCOVERED=$((UNCOVERED + 1))
    [ "$MODE" = "report" ] && echo -e "  ${YELLOW}⚠️  $method $path${NC}"
  fi
done <<< "$ROUTES"

BUSINESS_TOTAL=$((COVERED + UNCOVERED))
PCT=0
if [ "$BUSINESS_TOTAL" -gt 0 ]; then
  PCT=$((COVERED * 100 / BUSINESS_TOTAL))
fi

json_line() {
  printf '{"routes":%d,"covered":%d,"exempt":%d,"uncovered":%d,"total":%d,"pct":%d,"business_total":%d}\n' \
    "$ROUTE_COUNT" "$COVERED" "$EXEMPT" "$UNCOVERED" "$ROUTE_COUNT" "$PCT" "$BUSINESS_TOTAL"
}

# read_baseline <file> <key> → prints the field or returns 2 with E_BASELINE_INVALID.
# Accepts a sectioned file ({"cases": {...}}) or a flat object.
read_baseline() {
  local file="$1" key="$2" section=""
  [ -f "$file" ] || die "E_BASELINE_INVALID: baseline file not found: $file"
  jq -e . "$file" >/dev/null 2>&1 || die "E_BASELINE_INVALID: not valid JSON: $file"
  if jq -e '.cases | type == "object"' "$file" >/dev/null 2>&1; then
    section=".cases"
  elif jq -e '.apidoc | type == "object"' "$file" >/dev/null 2>&1; then
    section=".apidoc"
  fi
  local val
  val="$(jq -r "${section}[\"$key\"] // empty" "$file" 2>/dev/null)"
  case "$val" in
    ''|null|*[!0-9-]*) die "E_BASELINE_INVALID: missing/non-numeric '$key' in $file" ;;
  esac
  printf '%s' "$val"
}

write_baseline() {
  local file="$1" dir tmp prev_at="" prev_commit="" at commit
  dir="$(dirname "$file")"
  mkdir -p "$dir" || die "E_BASELINE_WRITE_FAILED: cannot create $dir"

  # byte-idempotent: reuse the previous stamp when the numbers did not change.
  if [ -f "$file" ] && jq -e . "$file" >/dev/null 2>&1; then
    local prev_covered prev_pct
    prev_covered="$(jq -r '.cases.covered // empty' "$file" 2>/dev/null)"
    prev_pct="$(jq -r '.cases.pct // empty' "$file" 2>/dev/null)"
    if [ "$prev_covered" = "$COVERED" ] && [ "$prev_pct" = "$PCT" ]; then
      prev_at="$(jq -r '.captured_at // empty' "$file" 2>/dev/null)"
      prev_commit="$(jq -r '.captured_commit // empty' "$file" 2>/dev/null)"
    fi
  fi

  at="${prev_at:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
  commit="${prev_commit:-$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)}"

  tmp="$(mktemp "$dir/.cases-coverage-baseline.XXXXXX")" || die "E_BASELINE_WRITE_FAILED: mktemp failed"
  cat > "$tmp" <<EOF
{
  "cases": {
    "routes": $ROUTE_COUNT,
    "covered": $COVERED,
    "exempt": $EXEMPT,
    "uncovered": $UNCOVERED,
    "total": $ROUTE_COUNT,
    "pct": $PCT,
    "business_total": $BUSINESS_TOTAL
  },
  "captured_at": "$at",
  "captured_commit": "$commit"
}
EOF
  mv "$tmp" "$file" || die "E_BASELINE_WRITE_FAILED: cannot replace $file"
  echo "BASELINE_WRITTEN=$file covered=$COVERED pct=$PCT routes=$ROUTE_COUNT"
}

case "$MODE" in
  json)
    json_line
    exit 0
    ;;
  baseline)
    base_covered="$(read_baseline "$BASELINE_FILE" covered)" || exit 2
    base_pct="$(read_baseline "$BASELINE_FILE" pct)" || exit 2
    echo "BASELINE: covered=$COVERED baseline_covered=$base_covered pct=$PCT baseline_pct=$base_pct"
    if [ "$COVERED" -lt "$base_covered" ]; then
      echo "BASELINE_DROP: covered $COVERED < baseline $base_covered ($BASELINE_FILE)"
      exit 1
    fi
    if [ "$PCT" -lt "$base_pct" ]; then
      echo "BASELINE_DROP: pct $PCT < baseline $base_pct ($BASELINE_FILE)"
      exit 1
    fi
    echo "BASELINE_OK"
    exit 0
    ;;
  update-baseline)
    write_baseline "$BASELINE_FILE"
    exit 0
    ;;
  report)
    echo ""
    echo "=== 结果: $COVERED 已覆盖 / $EXEMPT 豁免 / $UNCOVERED 未覆盖 (业务覆盖 $PCT%) ==="
    if [ "$UNCOVERED" -gt 0 ]; then
      echo "⚠️  存在 $UNCOVERED 条未覆盖业务路由（见上方清单）"
      exit 1
    fi
    echo "✅ 全部业务用例路由已被覆盖"
    exit 0
    ;;
esac

die "unknown mode: $MODE"
