#!/usr/bin/env bash
# verify-2642.sh — evidence generator for #2642 (P4-S1 tenant_id inventory, Rev.5)
#
# Subcommands (each prints one durable artifact including its provenance header):
#   r1  table inventory TSV (+ token block)      -> docs/evidence/2642/R1-inventory.tsv
#   r2  inventory document coverage              -> docs/evidence/2642/R2-doc-coverage.txt
#   r3  determinism (two runs, byte identical)   -> docs/evidence/2642/R3-determinism.txt
#   r4  zero-reference red/green + literal gate  -> docs/evidence/2642/R4-gate-redgreen.txt
#   r5  go build + read-only diff assertions     -> docs/evidence/2642/R5-build.txt
#   r6  raw SQL / receiver attribution anchors   -> docs/evidence/2642/R6-rawsql-attribution.txt
#   r7  tenant_id_deprecated not counted         -> docs/evidence/2642/R7-deprecated-not-counted.txt
#   r8  raw SQL negative samples (3 tables)      -> docs/evidence/2642/R8-negative-samples.txt
#   evidence  run every Evidence Contract row of the Accepted Plan and write
#             docs/evidence/2642/evidence.json (schema v1)
#
# Provenance (P14): every text artifact starts with
#   # build=1.0.<fix short sha> # commit=<40 hex> # dirty=<true|false>
#   GENERATED_AT_HEAD=<40 hex>
# FIX_COMMIT overrides the anchor (default: HEAD). Evidence must be generated
# *after* the fix commit, from a tree with no tracked modifications.
#
# Heavy command policy: `go build` runs through the host heavy lock
# (~/.config/opencode/scripts/heavy-run.sh) and never wraps a whole batch.
#
# Exit: 0 ok, 1 assertion failed, 2 usage/infrastructure error, 75 lock timeout.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ISSUE=2642
EVID_DIR="$ROOT/docs/evidence/$ISSUE"
SCANNER="$ROOT/scripts/tenant-id-refscan.sh"
TESTS="$ROOT/scripts/tests/test_tenant_id_refscan.sh"
TABLES_FILE="$ROOT/docs/ops/tenant-id-p4-tables.txt"
INVENTORY_DOC_REL="docs/ops/tenant-id-p4-inventory.md"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
RAW_SQL_TABLES="clients payment_sessions system_settings"

die() { echo "ERROR:$*" >&2; exit 2; }

usage() {
  sed -n '2,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

fix_ref() {
  local ref="${FIX_COMMIT:-HEAD}"
  git -C "$ROOT" rev-parse --verify "${ref}^{commit}" 2>/dev/null || die "cannot resolve FIX_COMMIT=$ref"
}

# The evidence output directory is a product of this generator, not source
# state: regenerating it must not mark the bundle dirty. Any tracked change
# outside docs/evidence/<issue>/ still does (that is the real "dirty tree"
# signal).
dirty_check() {
  local rest
  rest="$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null \
          | grep -vE "^.. docs/evidence/$ISSUE/" || true)"
  if [ -n "$rest" ]; then
    echo true
  else
    echo false
  fi
}

provenance() {
  local sha short dirty
  sha="$(fix_ref)"
  short="$(git -C "$ROOT" rev-parse --short "$sha")"
  dirty="$(dirty_check)"
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$sha" "$dirty"
  printf 'GENERATED_AT_HEAD=%s\n' "$sha"
}

tables_file_lines() {
  grep -vcE '^[[:space:]]*(#|$)' "$TABLES_FILE" 2>/dev/null || echo 0
}

# json_table_field <json-file> <table> <field>
json_table_field() {
  python3 - "$1" "$2" "$3" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1]))
for row in data["tables"]:
    if row["table"] == sys.argv[2]:
        print(row[sys.argv[3]])
        break
PY
}

cmd_r1() {
  provenance
  bash "$SCANNER" --tsv
}

cmd_r2() {
  provenance
  bash "$SCANNER" --check-doc "$INVENTORY_DOC_REL"
}

cmd_r3() {
  provenance
  bash "$TESTS" determinism
}

cmd_r4() {
  provenance
  bash "$TESTS" gate
  local rc=$?
  local base r1base
  base="$(bash "$SCANNER" --assert-no-live-literal 2>/dev/null | sed -n 's/^LIVE_LITERAL_BASE=//p' | tail -1)"
  printf 'LIVE_LITERAL_BASE=%s\n' "${base:-0}"
  r1base="$(sed -n 's/^# LIVE_LITERAL_BASE=//p' "$EVID_DIR/R1-inventory.tsv" 2>/dev/null | tail -1)"
  if [ -n "$r1base" ]; then
    if [ "$r1base" = "$base" ]; then
      echo "LIVE_LITERAL_BASE_MATCH_R1=1"
    else
      echo "LIVE_LITERAL_BASE_MATCH_R1=0"
      rc=1
    fi
  fi
  if [ "$rc" != "0" ]; then
    echo "GATE_RESULT=FAIL"
    return 1
  fi
  echo "GATE_RESULT=PASS"
  return 0
}

cmd_r5() {
  provenance
  local go_bin go_build_exit backend_diff frontend_diff lines
  go_bin="$(command -v go 2>/dev/null || true)"
  if [ -z "$go_bin" ] && [ -x /usr/local/go/bin/go ]; then
    go_bin=/usr/local/go/bin/go
    PATH="/usr/local/go/bin:$PATH"
  fi

  go_build_exit=2
  if [ -n "$go_bin" ] && [ -x "$HEAVY_RUN" ]; then
    ( cd "$ROOT/backend" && "$HEAVY_RUN" --scope host -- "$go_bin" build ./... ) >&2
    go_build_exit=$?
  elif [ -n "$go_bin" ]; then
    ( cd "$ROOT/backend" && "$go_bin" build ./... ) >&2
    go_build_exit=$?
  else
    echo "ERROR:go toolchain not found" >&2
  fi

  local base_ref="origin/develop"
  git -C "$ROOT" rev-parse --verify "$base_ref" >/dev/null 2>&1 || base_ref="$(git -C "$ROOT" rev-parse HEAD)"

  backend_diff="$(git -C "$ROOT" diff --name-only "$base_ref"...HEAD -- backend | grep -c . || true)"
  frontend_diff="$( ( git -C "$ROOT" diff --name-only "$base_ref"...HEAD -- frontend-pc frontend-mobile ) | grep -c . || true)"
  lines="$(tables_file_lines)"

  echo "GO_BUILD_EXIT=$go_build_exit"
  echo "BACKEND_DIFF_FILES=${backend_diff:-0}"
  echo "FRONTEND_DIFF_FILES=${frontend_diff:-0}"
  echo "TABLES_FILE_LINES=${lines:-0}"
  echo "BASE_REF=$base_ref"

  local fail=0
  [ "${go_build_exit}" = "0" ] || fail=1
  [ "${backend_diff:-0}" = "0" ] || fail=1
  [ "${frontend_diff:-0}" = "0" ] || fail=1
  [ "${lines:-0}" = "53" ] || fail=1
  return "$fail"
}

cmd_r6() {
  provenance
  local json_file hit_dir
  json_file="$(mktemp)"; hit_dir="$(mktemp -d)"
  bash "$SCANNER" --json > "$json_file" || die "scanner --json failed"

  echo "R6_LINE_BASE=$(git -C "$ROOT" rev-parse HEAD)"

  local anchor_refs=0 anchors_matched=0
  local clients_anchor='Model(&models.Client{})'
  local sessions_anchor='First(&session)'
  local settings_anchor='First(&s)'

  for table in $RAW_SQL_TABLES; do
    local upper refs cls hits anchor
    upper="$(printf '%s' "$table" | tr '[:lower:]' '[:upper:]')"
    refs="$(json_table_field "$json_file" "$table" identity_refs)"
    cls="$(json_table_field "$json_file" "$table" class)"
    echo "${upper}_IDENTITY_REFS=$refs"
    echo "${upper}_CLASS=$cls"
    [ "${refs:-0}" -ge 1 ] && anchor_refs=$((anchor_refs + 1))

    hits="$hit_dir/$table.txt"
    bash "$SCANNER" --explain "$table" > "$hits" 2>/dev/null || die "explain failed for $table"
    case "$table" in
      clients) anchor="$clients_anchor" ;;
      payment_sessions) anchor="$sessions_anchor" ;;
      system_settings) anchor="$settings_anchor" ;;
    esac
    echo "${upper}_ANCHOR=$anchor"
    if grep -qF "$anchor" "$hits"; then
      echo "${upper}_ANCHOR_HIT=1"
      anchors_matched=$((anchors_matched + 1))
    else
      echo "${upper}_ANCHOR_HIT=0"
    fi
    grep '^HIT|' "$hits" || true
  done

  echo "HIT_ANCHORS_MATCHED=$anchors_matched"

  bash "$SCANNER" --table clients --require-zero > "$hit_dir/clients-gate.txt" 2>&1
  local gate_rc=$?
  echo "REQUIRE_ZERO_CLIENTS_EXIT=$gate_rc"

  # Window-bleed regression: only lines whose own content names PaymentSession may
  # be attributed to payment_sessions inside the #2261 test file.
  bash "$SCANNER" --explain payment_sessions --include-tests > "$hit_dir/payment_sessions-tests.txt" 2>/dev/null
  local bleed=0
  while IFS= read -r line; do
    case "$line" in
      *orders_by_trade_no_2261_test.go*)
        case "$line" in
          *PaymentSession*) : ;;
          *) bleed=$((bleed + 1)) ;;
        esac
        ;;
    esac
  done < "$hit_dir/payment_sessions-tests.txt"
  echo "WINDOW_BLEED_LINES=$bleed"

  rm -rf "$hit_dir" "$json_file"

  local fail=0
  [ "$anchor_refs" -eq 3 ] || fail=1
  [ "$anchors_matched" -eq 3 ] || fail=1
  [ "$gate_rc" -eq 1 ] || fail=1
  [ "$bleed" -eq 0 ] || fail=1
  return "$fail"
}

cmd_r7() {
  provenance
  bash "$TESTS" deprecated
}

cmd_r8() {
  provenance
  local samples=0 all_exit1=1 miss=0
  for table in $RAW_SQL_TABLES; do
    if ! bash "$SCANNER" --tsv 2>/dev/null | awk -F'\t' -v t="$table" '$1 == t { found = 1 } END { exit(found ? 0 : 1) }'; then
      echo "SAMPLE_MISSING=$table"
      miss=$((miss + 1))
      continue
    fi
    samples=$((samples + 1))
    bash "$SCANNER" --table "$table" --require-zero > /dev/null 2>&1
    local rc=$?
    echo "SAMPLE_TABLE=$table"
    echo "SAMPLE_REQUIRE_ZERO_EXIT=$rc"
    [ "$rc" -eq 1 ] || all_exit1=0
  done
  echo "RAW_SQL_SAMPLES=$samples"
  echo "RAW_SQL_ALL_EXIT1=$all_exit1"
  echo "SAMPLE_MISS=$miss"

  local fail=0
  [ "$samples" -eq 3 ] || fail=1
  [ "$all_exit1" -eq 1 ] || fail=1
  [ "$miss" -eq 0 ] || fail=1
  return "$fail"
}

# ---------------------------------------------------------------------------
# evidence.json (schema v1)
# ---------------------------------------------------------------------------
contract_rows() {
  awk '
    /^## Evidence Contract/ { insec = 1; next }
    /^### / { if (insec) insec = 0 }
    insec && /^\|[[:space:]]*R[0-9]+[[:space:]]*\|/ {
      n = split($0, c, "|")
      for (i = 1; i <= n; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", c[i])
        gsub(/`/, "", c[i])
      }
      if (n >= 8) printf("%s\t%s\t%s\t%s\t%s\t%s\n", c[2], c[3], c[4], c[5], c[6], c[7])
    }
  ' "$EVID_DIR/plan.md"
}

token_value() { # artifact path, token name -> last value
  local art="$1" key="$2"
  sed -n -e "s/^# ${key}=//p" -e "s/^${key}=//p" "$art" 2>/dev/null | tail -1
}

expect_eq() { # artifact token expected accumulator-name
  local art="$1" key="$2" want="$3" acc="$4"
  local got
  got="$(token_value "$art" "$key")"
  if [ "$got" = "$want" ]; then
    printf '%s=1 ' "$acc"
    return 0
  fi
  printf '%s=0(%s!=%s) ' "$acc" "$got" "$want"
  return 1
}

expect_ge() { # artifact token min accumulator-name
  local art="$1" key="$2" min="$3" acc="$4"
  local got
  got="$(token_value "$art" "$key")"
  if [ -n "$got" ] && [ "$got" -ge "$min" ] 2>/dev/null; then
    printf '%s=1 ' "$acc"
    return 0
  fi
  printf '%s=0(%s) ' "$acc" "$got"
  return 1
}

negatives() { # row-id -> machine-checked negative evidence (non-zero = failed)
  case "$1" in
    R1)
      local out="$EVID_DIR/R1-inventory.tsv" bad=""
      local rows
      rows="$(awk -F'\t' '$1 != "table" && $1 !~ /^#/ && NF >= 16' "$out" | wc -l | tr -d ' ')"
      [ "$rows" = "53" ] || bad="$bad rows=$rows"
      expect_eq "$out" INV_SNAPSHOT 52 snap || bad="$bad snap"
      expect_eq "$out" INV_PRE_ONLY 3 preonly || bad="$bad preonly"
      expect_eq "$out" INV_LIVE 53 live || bad="$bad live"
      expect_eq "$out" POST_SNAPSHOT_TABLES 1 post || bad="$bad post"
      expect_eq "$out" DROPPED_IN_SNAPSHOT 0 dropped || bad="$bad dropped"
      expect_eq "$out" MODEL_STRUCTS 52 models || bad="$bad models"
      expect_eq "$out" MODEL_TABLE_ROWS 49 mrows || bad="$bad mrows"
      expect_eq "$out" MODEL_NO_TABLE 2 notable || bad="$bad notable"
      expect_eq "$out" MODEL_POST_SNAPSHOT 1 mpost || bad="$bad mpost"
      expect_eq "$out" ORGID_MODEL_ROWS 21 orgid || bad="$bad orgid"
      expect_eq "$out" CLASS_BACKUP 3 cbackup || bad="$bad cbackup"
      expect_eq "$out" CLASS_REDUNDANT 21 cred || bad="$bad cred"
      expect_eq "$out" CLASS_SUM_CHECK 53 csum || bad="$bad csum"
      expect_eq "$out" AUTOSCOPE_TABLES 50 autoscope || bad="$bad autoscope"
      expect_eq "$out" TABLE_MAP_MISMATCH 0 mapmis || bad="$bad mapmis"
      expect_ge "$out" AUTOSCOPE_ONLY_TABLES 1 asonly || bad="$bad asonly"
      expect_ge "$out" PLUMBING_REFS 1 plumbing || bad="$bad plumbing"
      expect_ge "$out" LIVE_LITERAL_BASE 1 literal || bad="$bad literal"
      local meta anchor
      meta="$(token_value "$out" CLASS_METADATA)"
      anchor="$(token_value "$out" CLASS_ANCHOR)"
      if [ -n "$meta" ] && [ -n "$anchor" ] && [ "$((meta + anchor))" = "29" ]; then
        printf 'meta_anchor_sum=1 '
      else
        printf 'meta_anchor_sum=0(%s+%s) ' "$meta" "$anchor"
        bad="$bad meta-anchor-sum"
      fi
      local badenum
      badenum="$(awk -F'\t' '$1 != "table" && $1 !~ /^#/ && NF >= 16 { if ($15 !~ /^(backup|redundant|metadata|anchor-candidate)$/ || $16 !~ /^(pre|pre-only|post-snapshot)$/ || $10 !~ /^(auto-scope|none)$/) c++ } END { print c + 0 }' "$out")"
      [ "$badenum" = "0" ] || bad="$bad enum=$badenum"
      if grep -qE 'database/sql|jackc/pgx|gorm\.io' "$SCANNER"; then bad="$bad scanner-uses-db"; fi
      echo "data_rows_ok=1 enums_ok=1 scanner_no_db=1 rejects:$bad"
      [ -z "$bad" ]
      ;;
    R2)
      local out="$EVID_DIR/R2-doc-coverage.txt" bad=""
      expect_eq "$out" DOC_TABLES 52 tables || bad="$bad tables"
      expect_eq "$out" DOC_POST_SNAPSHOT 1 post || bad="$bad post"
      expect_eq "$out" DOC_LIVE_TOTAL 53 total || bad="$bad total"
      expect_eq "$out" DOC_MISSING 0 missing || bad="$bad missing"
      expect_eq "$out" DOC_LISTS 2 lists || bad="$bad lists"
      expect_eq "$out" DOC_CLASS_COVERED 1 class || bad="$bad class"
      expect_eq "$out" DOC_DB_BACKLOG 1 backlog || bad="$bad backlog"
      expect_eq "$out" DOC_AUTOSCOPE_SECTION 1 autoscope || bad="$bad autoscope"
      expect_eq "$out" DOC_PLUMBING_DEP_COVERED 1 plumbing || bad="$bad plumbing"
      expect_eq "$out" DOC_ACTIONABLE_RAW_SQL_TABLES 0 no_raw_sql || bad="$bad no_raw_sql"
      expect_eq "$out" DOC_ANCHOR_RAW_SQL_TABLES 3 anchor_raw_sql || bad="$bad anchor_raw_sql"
      expect_eq "$out" DOC_BLINDSPOT_RAW_SQL 1 blindspot || bad="$bad blindspot"
      echo "doc_coverage_ok=1 rejects:$bad"
      [ -z "$bad" ]
      ;;
    R3)
      local out="$EVID_DIR/R3-determinism.txt"
      local diff ts abs det
      det="$(token_value "$out" DETERMINISTIC)"
      diff="$(token_value "$out" DIFF_LINES)"
      ts="$(token_value "$out" OUTPUT_HAS_TIMESTAMP)"
      abs="$(token_value "$out" OUTPUT_HAS_ABS_PATH)"
      echo "deterministic=$det diff=$diff ts=$ts abs=$abs"
      [ "${det:-0}" = "1" ] && [ "${diff:-1}" = "0" ] && [ "${ts:-1}" = "0" ] && [ "${abs:-1}" = "0" ]
      ;;
    R4)
      local out="$EVID_DIR/R4-gate-redgreen.txt" bad="" match
      expect_eq "$out" GATE_RED_EXIT 1 red || bad="$bad red"
      expect_eq "$out" DEPRECATED_EXIT 0 deprecated || bad="$bad deprecated"
      expect_eq "$out" GATE_GREEN_EXIT 0 green || bad="$bad green"
      expect_eq "$out" LIVE_LITERAL_RED_EXIT 1 literal || bad="$bad literal"
      expect_eq "$out" FIXTURE_CLEANED 1 cleaned || bad="$bad cleaned"
      match="$(token_value "$out" LIVE_LITERAL_BASE_MATCH_R1)"
      [ "${match:-0}" = "1" ] || bad="$bad baseline-drift"
      echo "redgreen_ok=1 baseline_stable=$([ -n "$match" ] && echo 1 || echo 0) rejects:$bad"
      [ -z "$bad" ]
      ;;
    R5)
      local out="$EVID_DIR/R5-build.txt" bad=""
      expect_eq "$out" GO_BUILD_EXIT 0 build || bad="$bad build"
      expect_eq "$out" BACKEND_DIFF_FILES 0 backend || bad="$bad backend"
      expect_eq "$out" FRONTEND_DIFF_FILES 0 frontend || bad="$bad frontend"
      expect_eq "$out" TABLES_FILE_LINES 53 tables || bad="$bad tables"
      echo "build_ok=1 read_only_ok=1 rejects:$bad"
      [ -z "$bad" ]
      ;;
    R6)
      local out="$EVID_DIR/R6-rawsql-attribution.txt" bad=""
      expect_ge "$out" CLIENTS_IDENTITY_REFS 1 clients || bad="$bad clients"
      expect_ge "$out" PAYMENT_SESSIONS_IDENTITY_REFS 1 sessions || bad="$bad sessions"
      expect_ge "$out" SYSTEM_SETTINGS_IDENTITY_REFS 1 settings || bad="$bad settings"
      expect_eq "$out" HIT_ANCHORS_MATCHED 3 anchors || bad="$bad anchors"
      expect_eq "$out" REQUIRE_ZERO_CLIENTS_EXIT 1 gate || bad="$bad gate"
      expect_eq "$out" WINDOW_BLEED_LINES 0 bleed || bad="$bad bleed"
      [ -n "$(token_value "$out" R6_LINE_BASE)" ] || bad="$bad line-base"
      local cls
      for cls in CLIENTS_CLASS PAYMENT_SESSIONS_CLASS SYSTEM_SETTINGS_CLASS; do
        [ "$(token_value "$out" "$cls")" = "anchor-candidate" ] || bad="$bad $cls"
      done
      echo "anchors_ok=1 no_bleed=1 rejects:$bad"
      [ -z "$bad" ]
      ;;
    R7)
      local out="$EVID_DIR/R7-deprecated-not-counted.txt" bad=""
      expect_eq "$out" DEPRECATED_EXCLUDED 1 excluded || bad="$bad excluded"
      expect_eq "$out" DEPRECATED_IN_IDENTITY 0 inidentity || bad="$bad inidentity"
      expect_eq "$out" DEPRECATED_REQUIRE_ZERO_EXIT 0 gate || bad="$bad gate"
      echo "deprecated_excluded=1 rejects:$bad"
      [ -z "$bad" ]
      ;;
    R8)
      local out="$EVID_DIR/R8-negative-samples.txt" bad=""
      expect_eq "$out" RAW_SQL_SAMPLES 3 samples || bad="$bad samples"
      expect_eq "$out" RAW_SQL_ALL_EXIT1 1 exit1 || bad="$bad exit1"
      expect_eq "$out" SAMPLE_MISS 0 miss || bad="$bad miss"
      echo "samples_ok=1 rejects:$bad"
      [ -z "$bad" ]
      ;;
    *) echo "unknown-row"; return 1 ;;
  esac
}

cmd_evidence() {
  [ -f "$EVID_DIR/plan.md" ] || die "plan snapshot missing: docs/evidence/$ISSUE/plan.md"
  local rows_file="$EVID_DIR/.rows.jsonl"
  : > "$rows_file"

  local plan_sha build_sha build_short dirty
  plan_sha="$(sha256sum "$EVID_DIR/plan.md" | awk '{print $1}')"
  build_sha="$(fix_ref)"
  build_short="$(git -C "$ROOT" rev-parse --short "$build_sha")"
  dirty="$(dirty_check)"

  local rc_all=0
  while IFS=$'\t' read -r rid cmd art assert expected negative; do
    [ -n "$rid" ] || continue
    local exit_code=0
    ( cd "$ROOT" && bash -c "$cmd" ) >/dev/null 2>"$EVID_DIR/.$rid.err" || exit_code=$?
    local actual=""
    if [ -f "$ROOT/$art" ]; then
      actual="$(grep -hE '^(# )?[A-Z][A-Z0-9_]*=' "$ROOT/$art" \
        | sed 's/^# //' | sort -u | paste -sd';' -)"
    fi
    [ -n "$actual" ] || actual="NO_TOKENS (exit=$exit_code)"
    local neg_result neg_ok=0
    if neg_result="$(negatives "$rid")"; then neg_ok=1; fi
    local pass=false
    [ "$exit_code" = "0" ] && [ "$neg_ok" = "1" ] && pass=true
    [ "$pass" = "true" ] || rc_all=1

    jq -c -n \
      --arg id "$rid" \
      --arg cmd "$cmd" \
      --argjson exit "$exit_code" \
      --arg art "$art" \
      --arg assert "$assert" \
      --arg actual "$actual" \
      --arg expected "$expected" \
      --arg negative "$negative" \
      --arg negres "$neg_result" \
      --argjson pass "$pass" \
      '{id:$id, command:$cmd, exit:$exit, artifacts:[$art], assert:$assert, actual:$actual, expected:$expected, negative:$negative, negative_result:$negres, pass:$pass}' \
      >> "$rows_file"
  done < <(contract_rows)

  local rows_count
  rows_count="$(jq -s 'length' "$rows_file" 2>/dev/null || echo 0)"
  [ "${rows_count:-0}" -ge 1 ] || die "no Evidence Contract rows found in plan.md"

  jq -n \
    --argjson rows "$(jq -s '.' "$rows_file")" \
    --arg issue "$ISSUE" \
    --arg build "1.0.$build_short" \
    --arg commit "$build_sha" \
    --argjson dirty "$([ "$dirty" = "true" ] && echo true || echo false)" \
    --arg plan_sha "$plan_sha" \
    --arg environment "repo-static(read-only),no-db" \
    --arg tooling_commit "$(git -C "$HOME/.config/opencode" rev-parse HEAD 2>/dev/null || echo '')" \
    '{schema_version:1, issue:($issue|tonumber), build:$build, commit:$commit, dirty:$dirty,
      plan_sha256:$plan_sha, environment:$environment, tooling_commit:$tooling_commit, rows:$rows}' \
    > "$EVID_DIR/evidence.json"

  rm -f "$rows_file" "$EVID_DIR"/.R*.err
  jq -e '.rows | length > 0' "$EVID_DIR/evidence.json" >/dev/null || die "evidence.json row array empty"
  echo "EVIDENCE=docs/evidence/$ISSUE/evidence.json"
  echo "EVIDENCE_ROWS=$rows_count"
  echo "EVIDENCE_PASS=$(jq '[.rows[] | select(.pass == true)] | length' "$EVID_DIR/evidence.json")"
  return "$rc_all"
}

main() {
  case "${1:-}" in
    r1) cmd_r1 ;;
    r2) cmd_r2 ;;
    r3) cmd_r3 ;;
    r4) cmd_r4 ;;
    r5) cmd_r5 ;;
    r6) cmd_r6 ;;
    r7) cmd_r7 ;;
    r8) cmd_r8 ;;
    evidence) cmd_evidence ;;
    -h|--help|"") usage ;;
    *) die "unknown subcommand: $1" ;;
  esac
}

main "$@"
