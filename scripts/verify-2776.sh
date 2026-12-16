#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2776.sh — evidence generator for #2776 (endpoint existence
# checker + AGENTS plan-level endpoint rule + coverage baseline).
#
# Rows (Accepted Plan #2776 §Evidence Contract):
#   r1  registry extraction/normalisation (real backend/main.go)
#   r2  --check matrix (fixtures) + unit test suite
#   r3  --coverage counts + baseline snapshot
#   r4  the 14 fabricated paths from issue #2772 are all rejected
#   r5  AGENTS.md rule tokens + script syntax
#
# Usage: bash scripts/verify-2776.sh <r1|r2|r3|r4|r5>
# Artifact first line: `# build=1.0.<fix> # commit=<full sha> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="e931f716a1a506bb53b1f82c6a2262372e3e7b3c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="e931f716a1a506bb53b1f82c6a2262372e3e7b3c"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2776
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

CHECK="scripts/api-endpoint-check.sh"
TESTS="scripts/tests/test_api_endpoint_check.sh"
FIX_DIR="scripts/tests/fixtures/api-endpoint-check"
MAIN_GO="backend/main.go"
DOC="docs/spec/api/api.md"
BASELINE="docs/spec/api/coverage-baseline.json"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
FIX_DATE="$(git show -s --format=%cI "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)$BASELINE")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

LOG="$(mktemp "$OUT_DIR/.verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

RC=0
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-$MODE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"; rm -f "$LOG"' EXIT

case "$MODE" in
r1)
  bash "$CHECK" --extract > "$WORK/extract.txt" 2>&1
  rc=$?
  echo "EXTRACT_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1

  body="$WORK/extract-body.txt"
  sed '/^TOTAL=/d' "$WORK/extract.txt" > "$body"
  cat "$body" >> "$LOG"
  lines="$(sed '/^$/d' "$body" | wc -l | tr -d ' ')"
  echo "ENDPOINT_LINES=$lines" >> "$LOG"
  echo "TOTAL_LINE=$(grep -E '^TOTAL=[0-9]+$' "$WORK/extract.txt" | tail -1)" >> "$LOG"

  forbidden="$(grep -c '/api/api' "$WORK/extract.txt" || true)"
  echo "FORBIDDEN_PREFIX=$forbidden" >> "$LOG"
  [ "$forbidden" = "0" ] || RC=1

  # `*storage_key` / `{id}` / `<id>` placeholders must read as :id, never raw.
  raw_params="$(grep -cE '(:[A-Za-z_]|[\{<*])' "$body" | tr -d ' ')"
  star_norm=1
  if grep -qE '\*[A-Za-z_]|\{[A-Za-z_]|<[A-Za-z_]' "$body"; then star_norm=0; fi
  if grep -qE ':id[^/]*:' "$body"; then star_norm=0; fi
  echo "PARAM_STAR_NORMALIZED=$star_norm" >> "$LOG"

  require_tokens "$LOG" "TOTAL=482" "ENDPOINT_LINES=482" "FORBIDDEN_PREFIX=0" "PARAM_STAR_NORMALIZED=1"
  finish "R1-extract.txt"
  ;;
r2)
  check_one() { # fixture label
    local f="$1" label="$2" rc
    bash "$CHECK" --check "$FIX_DIR/$f" --main-go "$FIX_DIR/main.go.fixture" > "$WORK/check-$label.txt" 2>&1
    rc=$?
    echo "--- $label ($f) exit=$rc" >> "$LOG"
    cat "$WORK/check-$label.txt" >> "$LOG"
    echo "$rc"
  }

  good="$(check_one doc-good.md good | tail -1)"
  mismatch="$(check_one doc-method-mismatch.md method-mismatch | tail -1)"
  unknown="$(check_one doc-unknown.md unknown | tail -1)"
  query="$(check_one doc-query.md query | tail -1)"
  brace="$(check_one doc-brace-param.md brace | tail -1)"

  # Exact match: /api/users/me must not be reachable via /api/users and a
  # deeper non-existent path must still fail.
  printf '`GET /api/users/me`\n' > "$WORK/me-only.md"
  printf '`GET /api/users/me/inbox`\n' > "$WORK/prefix-trap.md"
  bash "$CHECK" --check "$WORK/me-only.md" --main-go "$FIX_DIR/main.go.fixture" > "$WORK/me.txt" 2>&1
  echo "--- me-only exit=$?" >> "$LOG"
  bash "$CHECK" --check "$WORK/prefix-trap.md" --main-go "$FIX_DIR/main.go.fixture" > "$WORK/trap.txt" 2>&1
  trap_rc=$?
  echo "--- prefix-trap exit=$trap_rc" >> "$LOG"
  cat "$WORK/trap.txt" >> "$LOG"

  echo "GOOD_EXIT=$good" >> "$LOG"
  echo "METHOD_MISMATCH_EXIT=$mismatch" >> "$LOG"
  echo "UNKNOWN_EXIT=$unknown" >> "$LOG"
  [ "$good" = "0" ] && echo "QUERY_STRIPPED=$( [ "$query" = "0" ] && echo 1 || echo 0 )" >> "$LOG" \
    || echo "QUERY_STRIPPED=0" >> "$LOG"
  [ "$brace" = "0" ] && echo "BRACE_PARAM_NORMALIZED=1" >> "$LOG" \
    || echo "BRACE_PARAM_NORMALIZED=0" >> "$LOG"
  [ "$trap_rc" = "1" ] && echo "USERS_ME_EXACT=1" >> "$LOG" \
    || echo "USERS_ME_EXACT=0" >> "$LOG"

  bash "$TESTS" > "$WORK/tests.txt" 2>&1
  tests_rc=$?
  echo "--- unit tests exit=$tests_rc" >> "$LOG"
  tail -20 "$WORK/tests.txt" >> "$LOG"
  echo "TESTS_EXIT=$tests_rc" >> "$LOG"
  [ "$tests_rc" = "0" ] || RC=1

  require_tokens "$LOG" "GOOD_EXIT=0" "METHOD_MISMATCH_EXIT=1" "UNKNOWN_EXIT=1" \
    "QUERY_STRIPPED=1" "BRACE_PARAM_NORMALIZED=1" "USERS_ME_EXACT=1" "TESTS_EXIT=0"
  finish "R2-check.txt"
  ;;
r3)
  bash "$CHECK" --coverage --doc "$DOC" --main-go "$MAIN_GO" --json > "$WORK/cov.json" 2>&1
  rc=$?
  echo "COVERAGE_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1
  cat "$WORK/cov.json" >> "$LOG"

  parse_ok=0
  if jq -e . "$WORK/cov.json" >/dev/null 2>&1; then parse_ok=1; fi
  echo "JSON_PARSE_OK=$parse_ok" >> "$LOG"
  [ "$parse_ok" = "1" ] || RC=1

  if [ "$parse_ok" = "1" ]; then
    covered="$(jq -r '.covered' "$WORK/cov.json")"
    missing="$(jq -r '.missing' "$WORK/cov.json")"
    stale="$(jq -r '.stale' "$WORK/cov.json")"
    total="$(jq -r '.total' "$WORK/cov.json")"
    pct="$(jq -r '.pct' "$WORK/cov.json")"
    sum_ok=0
    [ $((covered + missing)) -eq "$total" ] && sum_ok=1
    echo "SUM_OK=$sum_ok" >> "$LOG"
    [ "$sum_ok" = "1" ] || RC=1
    echo "TOTAL=$total" >> "$LOG"
    echo "COVERED_GT_0=$(( covered > 0 ? 1 : 0 ))" >> "$LOG"
    echo "STALE_GT_0=$(( stale > 0 ? 1 : 0 ))" >> "$LOG"

    # Deterministic snapshot: captured_commit/at come from the fix commit, so
    # re-running this row reproduces the same bytes.
    mkdir -p "$(dirname "$BASELINE")"
    cat > "$BASELINE" <<EOF
{
  "apidoc": {
    "covered": $covered,
    "missing": $missing,
    "stale": $stale,
    "total": $total,
    "pct": $pct
  },
  "captured_at": "$FIX_DATE",
  "captured_commit": "$FIX_SHA"
}
EOF
    baseline_written=0
    baseline_total="none"
    if jq -e . "$BASELINE" >/dev/null 2>&1; then
      baseline_written=1
      baseline_total="$(jq -r '.apidoc.total' "$BASELINE")"
    fi
    echo "BASELINE_WRITTEN=$baseline_written" >> "$LOG"
    echo "BASELINE_TOTAL=$baseline_total" >> "$LOG"
  fi

  require_tokens "$LOG" "JSON_PARSE_OK=1" "SUM_OK=1" "TOTAL=482" "COVERED_GT_0=1" \
    "STALE_GT_0=1" "BASELINE_WRITTEN=1" "BASELINE_TOTAL=482"
  finish "R3-coverage.txt"
  ;;
r4)
  # The 14 fabricated paths measured in issue #2772 (12 table rows, two of which
  # list a pair). Every one of them must be unknown.
  DEVIATIONS="$WORK/deviations.md"
  cat > "$DEVIATIONS" <<'EOF'
# Fabricated endpoint baseline (issue #2772)
`POST /api/merchant/discount-policies`
`POST /api/merchant/discount-codes`
`PUT /api/merchant/gift-policies`
`PUT /api/merchant/instruments/:id/promo-overrides`
`PUT /api/merchant/membership-levels/:id/benefits`
`POST /api/merchant/membership-levels`
`PUT /api/merchant/membership-levels/:id`
`POST /api/merchant/users/:id/points`
`PUT /api/admin/warning-settings`
`PUT /api/merchant/webhook`
`POST /api/addresses`
`POST /api/guarantors`
`POST /api/leases`
`POST /api/deposits`
EOF

  rows="$(grep -cE '^`(GET|POST|PUT|DELETE|PATCH) /api/' "$DEVIATIONS" | tr -d ' ')"
  echo "DEVIATION_ROWS=$rows" >> "$LOG"

  bash "$CHECK" --check "$DEVIATIONS" --main-go "$MAIN_GO" > "$WORK/deviation.txt" 2>&1
  dev_rc=$?
  cat "$WORK/deviation.txt" >> "$LOG"
  unknown="$(grep -c '^UNKNOWN_ENDPOINT: ' "$WORK/deviation.txt" | tr -d ' ')"
  echo "DEVIATION_UNKNOWN=$unknown" >> "$LOG"
  echo "DEVIATION_EXIT=$dev_rc" >> "$LOG"

  require_tokens "$LOG" "DEVIATION_ROWS=14" "DEVIATION_UNKNOWN=14" "DEVIATION_EXIT=1"
  finish "R4-deviation.txt"
  ;;
r5)
  section=0; extract_cmd=0; forbid=0; samples=0
  grep -Fq '### Endpoint Table Rule（计划 / 单据）' AGENTS.md && section=1
  grep -Fq 'api-endpoint-check.sh --extract' AGENTS.md && extract_cmd=1
  if grep -Fq '禁止' AGENTS.md && grep -Fq '臆造' AGENTS.md; then forbid=1; fi
  samples="$(grep -cE '^\| `(GET|POST|PUT|DELETE|PATCH) /' AGENTS.md | tr -d ' ')"
  bash -n "$CHECK" 2>"$WORK/syntax.err"
  syntax_rc=$?

  echo "RULE_SECTION=$section" >> "$LOG"
  echo "RULE_EXTRACT_CMD=$extract_cmd" >> "$LOG"
  echo "RULE_FORBID_GUESS=$forbid" >> "$LOG"
  echo "DEVIATION_SAMPLES=$samples" >> "$LOG"
  echo "BASH_SYNTAX_OK=$( [ "$syntax_rc" = "0" ] && echo 1 || echo 0 )" >> "$LOG"
  cat "$WORK/syntax.err" >> "$LOG" 2>/dev/null || true

  require_tokens "$LOG" "RULE_SECTION=1" "RULE_EXTRACT_CMD=1" "RULE_FORBID_GUESS=1" \
    "DEVIATION_SAMPLES=14" "BASH_SYNTAX_OK=1"
  finish "R5-rule.txt"
  ;;
esac
