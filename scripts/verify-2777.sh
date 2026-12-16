#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2777.sh — evidence generator for #2777 (api.md endpoint
# completion for 5 families + coverage baseline gate).
#
# Rows (Accepted Plan #2777 §Evidence Contract):
#   r1  13 live endpoints are detected by the #2776 checker (UNKNOWN=0, TOTAL=482)
#   r2  documented field names ⊆ handler/model json tags (no fabricated fields)
#   r3  coverage baseline gate fixtures (equal/up/down/missing/invalid) + suite
#   r4  baselines written and in effect (apidoc delta ≥ +13, stale not up, cases gate)
#   r5  api.md section structure (offline marker, stale paths gone, new sections)
#
# Usage: bash scripts/verify-2777.sh <r1|r2|r3|r4|r5> [more rows...]
# Artifact first line: `# build=1.0.<fix> # commit=<full sha> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="c48f6567fabf50c0c49da34f7b20e238973de702"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="c48f6567fabf50c0c49da34f7b20e238973de702"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

REPO="$(git rev-parse --show-toplevel)" || exit 2
cd "$REPO" || exit 2

ISSUE=2777
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"
EVIDENCE_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR"

CHECK="scripts/api-endpoint-check.sh"
COVERAGE="scripts/api-coverage.sh"
TESTS="scripts/tests/test_api_coverage_baseline.sh"
MAIN_GO="backend/main.go"
DOC="docs/spec/api/api.md"
APIDOC_BASELINE="docs/spec/api/coverage-baseline.json"
CASES_BASELINE="docs/spec/api/cases-coverage-baseline.json"

# Pre-completion apidoc baseline (committed by #2776 in
# docs/spec/api/coverage-baseline.json at base commit e21824ea6). R4 measures the
# improvement against these numbers; they are never re-read from the file, so a
# silently stale baseline cannot mask a regression.
APIDOC_BEFORE_COVERED=278
APIDOC_BEFORE_STALE=94

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
FIX_DATE="$(git show -s --format=%cI "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; }

[ $# -gt 0 ] || { usage; exit 2; }

# The 13 endpoints of the 5 families named by the parent issue (#2772). Order is
# the documented order in api.md §12.6–§12.12.
TARGETS=(
  "GET /api/admin/gift-policies"
  "PUT /api/admin/gift-policies"
  "GET /api/admin/discount-policies"
  "POST /api/admin/discount-policies"
  "GET /api/admin/discount-codes"
  "POST /api/admin/discount-codes"
  "POST /api/discount-codes/apply"
  "GET /api/warning-settings"
  "PUT /api/warning-settings"
  "POST /api/warning-settings/test-webhook"
  "GET /api/merchant/notification-webhook"
  "PUT /api/merchant/notification-webhook"
  "POST /api/merchant/notification-webhook/test"
)

tags_for() { # <files...> → sorted json tag names + gin.H keys
  local f
  for f in "$@"; do
    [ -f "$f" ] || { echo "MISSING_SOURCE:$f" >&2; return 2; }
  done
  # `|| true`: a file may legitimately contain no gin.H key at all, and pipefail
  # would otherwise turn "no match" into a failed row.
  for f in "$@"; do
    { grep -ohE 'json:"[^",]+' "$f" | sed 's/json:"//'; } || true
    { grep -ohE '"[a-z][a-z0-9_]*"[[:space:]]*:' "$f" | sed -E 's/^"([a-z0-9_]+)".*/\1/'; } || true
  done | sort -u
  return 0
}

sources_for() { # <endpoint> → source files whose json tags may be documented
  case "$1" in
    *gift-policies) printf '%s\n' backend/handlers/gift_policies.go backend/models/membership.go ;;
    *discount-policies|*discount-codes*) printf '%s\n' backend/handlers/discount.go backend/models/discount.go ;;
    *warning-settings*) printf '%s\n' backend/handlers/warning.go backend/services/email.go ;;
    *notification-webhook*) printf '%s\n' backend/handlers/webhook_config.go backend/services/webhook.go ;;
    *) return 1 ;;
  esac
}

segment_range() { # <endpoint> → "start end"
  local ep="$1" start end
  start="$(grep -nF "**接口**: \`$ep\`" "$DOC" | head -1 | cut -d: -f1)"
  [ -n "$start" ] || { echo "0 0"; return; }
  end="$(awk -v s="$start" '
    NR > s && /^\*\*接口\*\*: `/ { print NR; exit }
    NR > s && /^---[[:space:]]*$/ { print NR; exit }
  ' "$DOC")"
  [ -n "$end" ] || end="$(wc -l < "$DOC" | tr -d ' ')"
  echo "$start $end"
}

run_r1() {
  local log="$1" work="$2" rc fixture neg
  fixture="$work/targets.md"
  : > "$fixture"
  local ep
  for ep in "${TARGETS[@]}"; do
    printf -- '- `%s`\n' "$ep" >> "$fixture"
  done

  bash "$CHECK" --check "$fixture" > "$work/targets.txt" 2>&1
  rc=$?
  echo "TARGETS_CHECK_EXIT=$rc" >> "$log"
  cat "$work/targets.txt" >> "$log"
  [ "$rc" = "0" ] || RC=1

  local ok_count unknown
  ok_count="$(grep -c '^OK: ' "$work/targets.txt" | tr -d ' ')"
  unknown="$(sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p' "$work/targets.txt" | tail -1)"
  echo "OK_COUNT=$ok_count" >> "$log"
  echo "UNKNOWN=${unknown:-unknown}" >> "$log"
  [ "$ok_count" = "13" ] || RC=1
  [ "${unknown:-0}" = "0" ] || RC=1

  # Registry size is the authority and must be untouched by this Issue.
  bash "$CHECK" --extract > "$work/extract.txt" 2>&1
  echo "EXTRACT_EXIT=$?" >> "$log"
  grep -E '^TOTAL=[0-9]+$' "$work/extract.txt" >> "$log"
  grep -Fxq 'TOTAL=482' "$work/extract.txt" || RC=1

  # Negative: the parent issue's failure shape — a handler name translated into
  # a guessed path (merchant instead of admin) must be rejected.
  neg="$work/negative.md"
  sed 's|`POST /api/admin/discount-policies`|`POST /api/merchant/discount-policies`|' "$fixture" > "$neg"
  bash "$CHECK" --check "$neg" > "$work/negative.txt" 2>&1
  local neg_rc=$?
  local neg_unknown
  neg_unknown="$(grep -c '^UNKNOWN_ENDPOINT: ' "$work/negative.txt" | tr -d ' ')"
  echo "NEGATIVE_EXIT=$neg_rc" >> "$log"
  echo "NEGATIVE_UNKNOWN=$neg_unknown" >> "$log"
  grep '^UNKNOWN_ENDPOINT: ' "$work/negative.txt" >> "$log"
  [ "$neg_rc" = "1" ] || RC=1
  [ "$neg_unknown" = "1" ] || RC=1

  require_tokens "$log" "UNKNOWN=0" "TOTAL=482" "OK_COUNT=13" \
    "NEGATIVE_EXIT=1" "NEGATIVE_UNKNOWN=1"
}

run_r2() {
  local log="$1" work="$2" ep start end fields_file idx field tags
  local field_unknown_total=0 segments=0 fields_total=0 missing_key_total=0

  for ep in "${TARGETS[@]}"; do
    read -r start end <<< "$(segment_range "$ep")"
    if [ "$start" = "0" ]; then
      echo "SEGMENT: $ep MISSING=1" >> "$log"
      RC=1
      continue
    fi
    segments=$((segments + 1))
    fields_file="$work/fields.txt"
    sed -n "${start},${end}p" "$DOC" \
      | awk -F'|' '/^\|/ { c=$2; gsub(/^[ \t]+|[ \t]+$/, "", c); if (c ~ /^[a-z][a-z0-9_]*$/) print c }' \
      | sort -u > "$fields_file"
    tags="$(tags_for $(sources_for "$ep"))" || { RC=1; continue; }
    local n=0 ok=0 unk=0
    while IFS= read -r field; do
      [ -n "$field" ] || continue
      n=$((n + 1))
      if printf '%s\n' "$tags" | grep -Fxq -- "$field"; then
        ok=$((ok + 1))
      else
        unk=$((unk + 1))
        echo "  FIELD_UNKNOWN: $ep :: $field" >> "$log"
      fi
    done < "$fields_file"
    echo "SEGMENT: $ep FIELDS=$n FIELDS_OK=$ok FIELD_UNKNOWN=$unk" >> "$log"
    fields_total=$((fields_total + n))
    field_unknown_total=$((field_unknown_total + unk))
  done

  echo "ENDPOINT_SEGMENTS=$segments" >> "$log"
  echo "FIELDS_TOTAL=$fields_total" >> "$log"
  echo "FIELD_UNKNOWN=$field_unknown_total" >> "$log"
  [ "$segments" = "13" ] || RC=1
  [ "$field_unknown_total" = "0" ] || RC=1

  # Reverse sampling (G0 R2): a doc that omits a key request field must fail.
  local samples=(
    "POST /api/admin/discount-policies|name rent_discount deposit_discount shipping_discount max_amount valid_from valid_to"
    "PUT /api/warning-settings|enabled emails cooldown_minutes webhook_enabled webhook_url"
    "PUT /api/merchant/notification-webhook|enabled url"
  )
  local sample sep_name keys k
  for sample in "${samples[@]}"; do
    ep="${sample%%|*}"
    keys="${sample#*|}"
    read -r start end <<< "$(segment_range "$ep")"
    for k in $keys; do
      if ! sed -n "${start},${end}p" "$DOC" | grep -qE "^\|[[:space:]]*\`?$k\`?[[:space:]]*\|"; then
        missing_key_total=$((missing_key_total + 1))
        echo "  MISSING_KEY_FIELD: $ep :: $k" >> "$log"
      fi
    done
  done
  echo "MISSING_KEY_FIELD=$missing_key_total" >> "$log"
  [ "$missing_key_total" = "0" ] || RC=1

  # Negative proof (red-green): the same machinery must catch (a) a fabricated
  # field and (b) a dropped key field. Both mutations run against a temp copy of
  # the doc — the real api.md is never touched.
  local neg_doc="$work/neg-fabricated.md" neg_doc2="$work/neg-missing.md" neg_unknown=0 neg_missing=0
  read -r start end <<< "$(segment_range 'POST /api/admin/discount-policies')"
  awk -v s="$start" -v e="$end" '
    NR>=s && NR<=e && !done && /^\|[[:space:]]*字段[[:space:]]*\|/ { print; print "| discount_rate | number | 自造字段 |"; done=1; next }
    { print }
  ' "$DOC" > "$neg_doc"
  neg_fields="$(awk -F'|' -v s="$start" -v e="$((end + 1))" 'NR>=s && NR<=e && /^\|/ { c=$2; gsub(/^[ \t]+|[ \t]+$/, "", c); if (c ~ /^[a-z][a-z0-9_]*$/) print c }' "$neg_doc" | sort -u)"
  tags="$(tags_for $(sources_for 'POST /api/admin/discount-policies'))"
  while IFS= read -r field; do
    [ -n "$field" ] || continue
    printf '%s\n' "$tags" | grep -Fxq -- "$field" || neg_unknown=$((neg_unknown + 1))
  done <<< "$neg_fields"
  echo "NEG_FIELD_UNKNOWN=$neg_unknown" >> "$log"
  [ "$neg_unknown" -ge 1 ] || RC=1

  read -r start end <<< "$(segment_range 'POST /api/admin/discount-codes')"
  awk -v s="$start" -v e="$end" '
    NR>=s && NR<=e && /^\|[[:space:]]*`?code`?[[:space:]]*\|/ { next }
    { print }
  ' "$DOC" > "$neg_doc2"
  if sed -n "${start},$((end - 1))p" "$neg_doc2" | grep -qE '^\|[[:space:]]*`?code`?[[:space:]]*\|'; then
    neg_missing=0
  else
    neg_missing=1
  fi
  echo "NEG_MISSING_KEY=$neg_missing" >> "$log"
  [ "$neg_missing" = "1" ] || RC=1

  require_tokens "$log" "FIELD_UNKNOWN=0" "MISSING_KEY_FIELD=0" "ENDPOINT_SEGMENTS=13" \
    "NEG_FIELD_UNKNOWN=1" "NEG_MISSING_KEY=1"
}

run_r3() {
  local log="$1" work="$2"
  bash "$TESTS" > "$work/tests.txt" 2>&1
  local rc=$?
  echo "--- $TESTS exit=$rc" >> "$log"
  cat "$work/tests.txt" >> "$log"
  echo "TESTS_EXIT=$rc" >> "$log"
  [ "$rc" = "0" ] || RC=1

  require_tokens "$log" "GATE_EQ_EXIT=0" "GATE_UP_EXIT=0" "GATE_DOWN_EXIT=1" \
    "GATE_MISSING_EXIT=2" "GATE_INVALID_EXIT=2" "DEFAULT_BEHAVIOR_UNCHANGED=1" \
    "TESTS_EXIT=0"
}

write_apidoc_baseline() { # covered missing stale total pct
  cat > "$APIDOC_BASELINE" <<EOF
{
  "apidoc": {
    "covered": $1,
    "missing": $2,
    "stale": $3,
    "total": $4,
    "pct": $5
  },
  "captured_at": "$FIX_DATE",
  "captured_commit": "$FIX_SHA"
}
EOF
}

write_cases_baseline() { # routes covered exempt uncovered total pct business_total
  cat > "$CASES_BASELINE" <<EOF
{
  "cases": {
    "routes": $1,
    "covered": $2,
    "exempt": $3,
    "uncovered": $4,
    "total": $5,
    "pct": $6,
    "business_total": $7
  },
  "captured_at": "$FIX_DATE",
  "captured_commit": "$FIX_SHA"
}
EOF
}

run_r4() {
  local log="$1" work="$2" cov covers missing stale total pct delta stale_delta
  bash "$CHECK" --coverage --doc "$DOC" --main-go "$MAIN_GO" --json > "$work/apidoc.json" 2>&1
  local rc=$?
  echo "APIDOC_COVERAGE_EXIT=$rc" >> "$log"
  cat "$work/apidoc.json" >> "$log"
  jq -e . "$work/apidoc.json" >/dev/null 2>&1 || { echo "APIDOC_JSON_OK=0" >> "$log"; RC=1; return; }
  echo "APIDOC_JSON_OK=1" >> "$log"

  covers="$(jq -r '.covered' "$work/apidoc.json")"
  missing="$(jq -r '.missing' "$work/apidoc.json")"
  stale="$(jq -r '.stale' "$work/apidoc.json")"
  total="$(jq -r '.total' "$work/apidoc.json")"
  pct="$(jq -r '.pct' "$work/apidoc.json")"
  delta=$((covers - APIDOC_BEFORE_COVERED))
  stale_delta=$((stale - APIDOC_BEFORE_STALE))

  echo "APIDOC_COVERED_BEFORE=$APIDOC_BEFORE_COVERED" >> "$log"
  echo "APIDOC_COVERED_AFTER=$covers" >> "$log"
  echo "APIDOC_COVERED_DELTA=$delta" >> "$log"
  echo "APIDOC_STALE_BEFORE=$APIDOC_BEFORE_STALE" >> "$log"
  echo "APIDOC_STALE_AFTER=$stale" >> "$log"
  echo "APIDOC_STALE_DELTA=$stale_delta" >> "$log"
  echo "APIDOC_TOTAL=$total" >> "$log"
  echo "APIDOC_STALE_DELTA_LE_0=$([ "$stale_delta" -le 0 ] && echo 1 || echo 0)" >> "$log"
  echo "APIDOC_COVERED_DELTA_GE_13=$([ "$delta" -ge 13 ] && echo 1 || echo 0)" >> "$log"

  [ "$delta" -ge 13 ] || RC=1
  [ "$stale_delta" -le 0 ] || RC=1
  [ "$total" = "482" ] || RC=1

  # The committed baseline must describe exactly the measured state.
  write_apidoc_baseline "$covers" "$missing" "$stale" "$total" "$pct"
  echo "APIDOC_BASELINE_WRITTEN=1" >> "$log"
  local base_cov base_stale
  base_cov="$(jq -r '.apidoc.covered' "$APIDOC_BASELINE")"
  base_stale="$(jq -r '.apidoc.stale' "$APIDOC_BASELINE")"
  [ "$base_cov" = "$covers" ] || RC=1
  [ "$base_stale" = "$stale" ] || RC=1

  bash "$COVERAGE" --json > "$work/cases.json" 2>&1
  echo "CASES_JSON_EXIT=$?" >> "$log"
  cat "$work/cases.json" >> "$log"
  jq -e . "$work/cases.json" >/dev/null 2>&1 || { echo "CASES_JSON_OK=0" >> "$log"; RC=1; return; }
  echo "CASES_JSON_OK=1" >> "$log"

  local c_routes c_cov c_exempt c_uncov c_total c_pct c_business sum_ok
  c_routes="$(jq -r '.routes' "$work/cases.json")"
  c_cov="$(jq -r '.covered' "$work/cases.json")"
  c_exempt="$(jq -r '.exempt' "$work/cases.json")"
  c_uncov="$(jq -r '.uncovered' "$work/cases.json")"
  c_total="$(jq -r '.total' "$work/cases.json")"
  c_pct="$(jq -r '.pct' "$work/cases.json")"
  c_business="$(jq -r '.business_total' "$work/cases.json")"
  echo "CASES_ROUTES=$c_routes" >> "$log"
  echo "CASES_COVERED=$c_cov" >> "$log"
  echo "CASES_EXEMPT=$c_exempt" >> "$log"
  echo "CASES_UNCOVERED=$c_uncov" >> "$log"
  echo "CASES_TOTAL=$c_total" >> "$log"
  echo "CASES_PCT=$c_pct" >> "$log"

  sum_ok=0
  if [ "$((c_cov + c_exempt + c_uncov))" = "$c_total" ] && \
     [ "$((c_cov + c_uncov))" = "$c_business" ] && \
     [ "$c_total" = "482" ]; then
    sum_ok=1
  fi
  echo "CASES_SUM_OK=$sum_ok" >> "$log"
  [ "$sum_ok" = "1" ] || RC=1

  write_cases_baseline "$c_routes" "$c_cov" "$c_exempt" "$c_uncov" "$c_total" "$c_pct" "$c_business"
  echo "CASES_BASELINE_WRITTEN=1" >> "$log"

  bash "$COVERAGE" --baseline "$CASES_BASELINE" > "$work/gate.txt" 2>&1
  local gate_rc=$?
  cat "$work/gate.txt" >> "$log"
  local gate_pass=0
  [ "$gate_rc" = "0" ] && gate_pass=1
  echo "GATE_PASS=$gate_pass" >> "$log"
  [ "$gate_pass" = "1" ] || RC=1

  local apidoc_gate=0
  if [ "$covers" -ge "$base_cov" ] && [ "$stale" -le "$base_stale" ]; then apidoc_gate=1; fi
  echo "APIDOC_GATE_PASS=$apidoc_gate" >> "$log"
  [ "$apidoc_gate" = "1" ] || RC=1

  require_tokens "$log" "APIDOC_COVERED_DELTA=$delta" "APIDOC_STALE_DELTA=$stale_delta" \
    "APIDOC_STALE_DELTA_LE_0=1" "APIDOC_COVERED_DELTA_GE_13=1" "APIDOC_TOTAL=482" \
    "CASES_TOTAL=482" "CASES_SUM_OK=1" "GATE_PASS=1"
}

run_r5() {
  local log="$1" work="$2"
  local s1210 s1211 s1212 offline stale_paths section_order
  s1210="$(grep -c '^### 12\.10 ' "$DOC" | tr -d ' ')"
  s1211="$(grep -c '^### 12\.11 ' "$DOC" | tr -d ' ')"
  s1212="$(grep -c '^### 12\.12 ' "$DOC" | tr -d ' ')"
  echo "SEC_12_10=$s1210" >> "$log"
  echo "SEC_12_11=$s1211" >> "$log"
  echo "SEC_12_12=$s1212" >> "$log"
  [ "$s1210" = "1" ] && [ "$s1211" = "1" ] && [ "$s1212" = "1" ] || RC=1

  # §12.6 keeps the offline notice (plain text, no METHOD+/api/ form) and points
  # at the live replacement.
  local s126_start s126_end
  s126_start="$(grep -n '^### 12\.6 ' "$DOC" | head -1 | cut -d: -f1)"
  s126_end="$(awk -v s="$s126_start" 'NR > s && /^### / { print NR; exit }' "$DOC")"
  sed -n "${s126_start},${s126_end}p" "$DOC" > "$work/sec126.txt"
  offline=0
  grep -q '已下线' "$work/sec126.txt" && grep -q '§12\.10' "$work/sec126.txt" && offline=1
  echo "OFFLINE_MARKER=$offline" >> "$log"
  [ "$offline" = "1" ] || RC=1

  # No "METHOD /api/..." reference to the retired paths anywhere in the doc.
  local stale_refs
  stale_refs="$(grep -cE '(GET|POST|PUT|DELETE|PATCH)[[:space:]]+`?/api/[^ `"|,;)]*(rebate-config|promo-plans)' "$DOC" | tr -d ' ')"
  echo "STALE_PATH_REFS=$stale_refs" >> "$log"
  local stale_paths_removed=0
  [ "$stale_refs" = "0" ] && stale_paths_removed=1
  echo "STALE_PATHS_REMOVED=$stale_paths_removed" >> "$log"
  [ "$stale_paths_removed" = "1" ] || RC=1

  # §12.7 must describe the live discount families instead.
  local s127_start s127_end live_refs
  s127_start="$(grep -n '^### 12\.7 ' "$DOC" | head -1 | cut -d: -f1)"
  s127_end="$(awk -v s="$s127_start" 'NR > s && /^### / { print NR; exit }' "$DOC")"
  sed -n "${s127_start},${s127_end}p" "$DOC" > "$work/sec127.txt"
  live_refs="$(grep -cE '(GET|POST)[[:space:]]+`?/api/admin/(discount-policies|discount-codes)' "$work/sec127.txt" | tr -d ' ')"
  echo "SEC_12_7_LIVE_REFS=$live_refs" >> "$log"
  [ "$live_refs" -ge 4 ] || RC=1
  grep -qE 'POST[[:space:]]+`?/api/discount-codes/apply' "$work/sec127.txt" && echo "SEC_12_7_CUSTOMER_APPLY=1" >> "$log" \
    || { echo "SEC_12_7_CUSTOMER_APPLY=0" >> "$log"; RC=1; }

  # Documented order: 12.6 → 12.7 → 12.10 → 12.11 → 12.12 (append-only, D6).
  section_order="$(grep -nE '^### 12\.(6|7|10|11|12) ' "$DOC" | cut -d: -f1 | tr '\n' ',')"
  echo "SECTION_ORDER_LINES=$section_order" >> "$log"
  local ordered=0
  ordered="$(awk -F, '{ ok=1; for (i=2;i<=NF;i++) if ($i!="" && $i+0 <= $(i-1)+0) ok=0; print ok }' <<< "$section_order")"
  echo "SECTION_ORDER_OK=$ordered" >> "$log"
  [ "$ordered" = "1" ] || RC=1

  # Negative proofs (red-green): the same detectors must flag (a) a retired path
  # re-introduced as an endpoint and (b) a missing section. Both run on temp
  # copies; the real api.md is never modified.
  local neg_doc="$work/neg-stale.md" neg_doc2="$work/neg-section.md"
  awk '{ print } NR==1 { print "**接口**: `GET /api/admin/promo-plans` — 已下线（负例样本）" }' "$DOC" > "$neg_doc"
  local neg_stale_refs=0
  neg_stale_refs="$(grep -cE '(GET|POST|PUT|DELETE|PATCH)[[:space:]]+`?/api/[^ `"|,;)]*(rebate-config|promo-plans)' "$neg_doc" | tr -d ' ')"
  echo "NEG_STALE_REF_REINTRODUCED=$neg_stale_refs" >> "$log"
  [ "$neg_stale_refs" -ge 1 ] || RC=1

  grep -v '^### 12\.11 ' "$DOC" > "$neg_doc2"
  local neg_sec_missing
  neg_sec_missing="$(grep -c '^### 12\.11 ' "$neg_doc2" | tr -d ' ')"
  echo "NEG_SECTION_MISSING=$([ "$neg_sec_missing" = "0" ] && echo 1 || echo 0)" >> "$log"
  [ "$neg_sec_missing" = "0" ] || RC=1

  require_tokens "$log" "SEC_12_10=1" "SEC_12_11=1" "SEC_12_12=1" "OFFLINE_MARKER=1" \
    "STALE_PATHS_REMOVED=1" "NEG_STALE_REF_REINTRODUCED=1" "NEG_SECTION_MISSING=1"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

artifact_for() {
  case "$1" in
    r1) echo "R1-endpoint-check.txt" ;;
    r2) echo "R2-field-accuracy.txt" ;;
    r3) echo "R3-gate.txt" ;;
    r4) echo "R4-baseline.txt" ;;
    r5) echo "R5-docs-structure.txt" ;;
  esac
}

OVERALL=0
for mode in "$@"; do
  case "$mode" in
    r1|r2|r3|r4|r5) ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown row: $mode" >&2; exit 2 ;;
  esac

  RC=0
  WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-$mode-XXXXXX")" || exit 2
  LOG="$(mktemp "$OUT_DIR/.verify-$ISSUE-$mode-XXXXXX.log")" || exit 2

  "run_$mode" "$LOG" "$WORK"

  art="$OUT_DIR/$(artifact_for "$mode")"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  rm -rf "$WORK"; rm -f "$LOG"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($mode)" >&2
    OVERALL=1
  else
    echo "RESULT: PASS ($mode)"
  fi
done

exit "$OVERALL"
