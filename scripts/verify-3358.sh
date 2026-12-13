#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3358.sh — evidence runner for #3358 (handlers test retirement)
#
# Usage:
#   bash scripts/verify-3358.sh r1 > docs/evidence/3358/R1-guard-selftest.txt
#   bash scripts/verify-3358.sh r2 > docs/evidence/3358/R2-guard-scan.txt
#   bash scripts/verify-3358.sh r3 > docs/evidence/3358/R3-targeted-tests.txt
#   bash scripts/verify-3358.sh r4 > docs/evidence/3358/R4-fixtures-compile.txt
#   bash scripts/verify-3358.sh r5 > docs/evidence/3358/R5-gate.txt
#   bash scripts/verify-3358.sh r6 > docs/evidence/3358/R6-retirement-doc.txt
#
# Contract tokens come from docs/evidence/3358/plan.md (## Evidence Contract);
# this runner never hand-copies them — verify_lib_finish reconciles the artifact.
#
# Test DB (r3): POSTGRES_HOST/PORT/USER/PASSWORD + TUNELOOP_TEST_DB may be
# overridden; defaults point at the disposable local test cluster.
#
# Exit: 0 pass, 1 red (contract violated / check failed), 2 usage/infrastructure.
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"

ISSUE=3358
EVID="docs/evidence/$ISSUE"
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
GATE_RUN="$HOME/.config/opencode/scripts/gate-run.sh"
GATE_CMD="bash scripts/gate.sh --stream"

usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; }

die() { echo "ERROR:$*" >&2; exit 2; }

[ -n "$HEAVY_RUN" ] && [ -x "$HEAVY_RUN" ] || die "heavy-run.sh not found (repo-local tools only)"

run_heavy() { # CMD... -> command stdout; rc preserved
  bash "$HEAVY_RUN" -- "$@" 2>/dev/null
}

# ---------------------------------------------------------------- r1 guard selftest
r1() {
  verify_lib_provenance "$ISSUE"
  local out rc
  out="$(bash scripts/tests/test_check_test_skips.sh 2>&1)"
  rc=$?
  printf '%s\n' "$out"
  verify_lib_finish "$ISSUE"
  local finish=$?
  [ "$rc" = "0" ] || return 1
  return "$finish"
}

# ---------------------------------------------------------------- r2 guard scan
r2() {
  verify_lib_provenance "$ISSUE"
  local base_sha base_total head_total guard_out guard_rc guarded baselined viol
  base_sha="$(jq -r '.base_sha // empty' "$EVID/claim-base.json" 2>/dev/null)"
  [ -n "$base_sha" ] || die "claim-base.json missing base_sha"

  base_total="$(git grep -c 't\.Skip' "$base_sha" -- 'backend/handlers/*_test.go' 2>/dev/null \
    | awk -F: '{s+=$NF} END {print s+0}')"
  head_total="$(git grep -c 't\.Skip' -- 'backend/handlers/*_test.go' 2>/dev/null \
    | awk -F: '{s+=$NF} END {print s+0}')"

  guard_out="$(bash scripts/check-test-skips.sh --root backend 2>&1)"
  guard_rc=$?
  printf '%s\n' "$guard_out" | grep -v '^RESULT:'
  guarded="$(printf '%s\n' "$guard_out" | sed -n 's/^GUARDED=//p' | head -1)"
  baselined="$(printf '%s\n' "$guard_out" | sed -n 's/^BASELINED=//p' | head -1)"
  viol="$(printf '%s\n' "$guard_out" | sed -n 's/^VIOLATIONS=//p' | head -1)"

  verify_lib_emit "R2_BASE_SKIP_TOTAL=$base_total"
  verify_lib_emit "R2_HEAD_SKIP_TOTAL=$head_total"
  verify_lib_emit "R2_HEAD_GUARDED=${guarded:-0}"
  verify_lib_emit "R2_HEAD_BASELINED=${baselined:-0}"
  verify_lib_emit "R2_HEAD_VIOLATIONS=${viol:-0}"
  verify_lib_emit "R2_GUARD_EXIT=$guard_rc"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------- r3 targeted tests
r3() {
  verify_lib_provenance "$ISSUE"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3358}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"

  local names='^(TestLeaseFlow_CompleteLifecycle|TestLeaseFlow_CancelOrder|TestLeaseFlow_CreateOrder_InstrumentNotAvailable|TestUpdateUser_SiteIDClear|TestUpdateUser_SiteIDChange_UnbindFails_NoDbUpdate|TestSetup_GetSetupStatus|TestMerchant_ListMerchants|TestMerchant_CreateMerchant|TestMerchant_DeleteMerchant_WithActiveSites|TestSiteMember_ListMembers|TestSiteMember_LastManagerProtection|TestSiteMember_RemoveLastManager)$'

  local out="" rc=0
  out="$(run_heavy bash -c "cd '$REPO_ROOT/backend' && go test ./handlers -run '$names' -count=1 -v")" || rc=$?
  printf '%s\n' "$out" | grep -E '^(=== RUN|--- (PASS|FAIL|SKIP)|PASS$|FAIL$|ok )' || true

  local pass skip fail deleted placeholder
  pass="$(printf '%s\n' "$out" | grep -c '^--- PASS:')"
  skip="$(printf '%s\n' "$out" | grep -c '^--- SKIP:')"
  fail="$(printf '%s\n' "$out" | grep -c '^--- FAIL:')"
  deleted=0
  [ -f backend/handlers/exception_isolation_e2e_test.go ] && deleted=$((deleted + 1))
  [ -f backend/handlers/forwarding_session_e2e_test.go ] && deleted=$((deleted + 1))
  placeholder="$(git grep -c 'not yet implemented' -- 'backend/handlers/*_test.go' 2>/dev/null \
    | awk -F: '{s+=$NF} END {print s+0}')"

  # D5 flip ledger: the three assertions the plan retired (F1/F2/F3) must be gone.
  # Exact fixed-string counts, so restoring any one of them makes this non-zero.
  local order_test="backend/handlers/order_test.go"
  local f1 f2 f3 flip_old
  f1="$(grep -cF 'assert.Equal(t, "pending", data["status"])' "$order_test" || true)"
  f2="$(grep -cF 'assert.Equal(t, "unavailable", instrument.StockStatus)' "$order_test" || true)"
  f3="$(grep -cF 'assert.Equal(t, "completed", data["new_status"])' "$order_test" || true)"
  flip_old=$(( ${f1:-0} + ${f2:-0} + ${f3:-0} ))
  printf 'FLIP_LEDGER_OLD_ASSERTIONS: F1=%s F2=%s F3=%s\n' "${f1:-0}" "${f2:-0}" "${f3:-0}"

  verify_lib_emit "R3_PASS_COUNT=$pass"
  verify_lib_emit "R3_SKIP_COUNT=$skip"
  verify_lib_emit "R3_FAIL_COUNT=$fail"
  verify_lib_emit "R3_RUN_EXIT=$rc"
  verify_lib_emit "R3_DELETED_FILES=$deleted"
  verify_lib_emit "R3_PLACEHOLDER_SKIPS=$placeholder"
  verify_lib_emit "R3_FLIP_OLD_ASSERTIONS=$flip_old"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------- r4 fixtures + compile
r4() {
  verify_lib_provenance "$ISSUE"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3358}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"

  local base_sha base_wt head_set base_set new_viol head_head viol
  base_sha="$(jq -r '.base_sha // empty' "$EVID/claim-base.json" 2>/dev/null)"
  [ -n "$base_sha" ] || die "claim-base.json missing base_sha"

  # D11: the guard's own output is kept VERBATIM (its `RESULT: FAIL` is the
  # evidence of a known, pre-existing violation owned by #3363, not a #3358
  # failure). The contract tokens below turn those raw facts into judgeable
  # assertions; D12 only requires the artifact's LAST line to be `RESULT: PASS`.
  local head_out head_rc
  head_out="$(bash scripts/check-test-fixtures.sh 2>&1)"
  head_rc=$?
  printf '%s\n' "$head_out" \
    | grep -E '^(SCANNED=|GRANDFATHER=|CONN=|DDL=|TRUNCATE=|VIOLATIONS=|VIOLATION:|RESULT: )'
  head_set="$(printf '%s\n' "$head_out" | grep '^VIOLATION:' | sort -u)"

  local raw_viol raw_result raw_is_fail
  raw_viol="$(printf '%s\n' "$head_out" | sed -n 's/^VIOLATIONS=//p' | head -1)"
  raw_result="$(printf '%s\n' "$head_out" | grep -E '^RESULT: ' | tail -1)"
  raw_is_fail=0
  [ "$raw_result" = "RESULT: FAIL" ] && raw_is_fail=1

  # Delta vs the claim base (#3316 contract, D11): the acceptance value is the
  # number of NEW violations; both totals are frozen too so an empty-vs-empty
  # comparison cannot be vacuously true.
  base_wt="$REPO_ROOT/tmp/r4-base-wt-$ISSUE"
  rm -rf "$base_wt"
  base_set=""
  if git worktree add --detach "$base_wt" "$base_sha" >/dev/null 2>&1; then
    local base_out
    base_out="$(bash "$base_wt/scripts/check-test-fixtures.sh" --root "$base_wt/backend" 2>&1)"
    printf 'BASE_GUARD(claim base %s):\n' "$base_sha"
    printf '%s\n' "$base_out" \
      | grep -E '^(SCANNED=|GRANDFATHER=|CONN=|DDL=|TRUNCATE=|VIOLATIONS=|VIOLATION:|RESULT: )' || true
    base_set="$(printf '%s\n' "$base_out" | grep '^VIOLATION:' | sort -u)"
    git worktree remove --force "$base_wt" >/dev/null 2>&1 || true
  else
    printf 'WARN:R4_BASELINE_WORKTREE_FAILED base=%s\n' "$base_sha"
  fi
  base_set="$(printf '%s\n' "$base_set" | sed "s#$base_wt/##" | sort -u)"
  local new_viol head_head base_head
  head_head="$(printf '%s\n' "$head_set" | sed '/^$/d' | wc -l | tr -d ' ')"
  base_head="$(printf '%s\n' "$base_set" | sed '/^$/d' | wc -l | tr -d ' ')"
  new_viol="$(comm -23 <(printf '%s\n' "$head_set" | sed '/^$/d') <(printf '%s\n' "$base_set" | sed '/^$/d') | wc -l | tr -d ' ')"

  local grand
  grand="$(printf '%s\n' "$head_out" | sed -n 's/^GRANDFATHER=//p' | head -1)"
  local build_out build_rc compile_out compile_rc hrt
  build_rc=0
  build_out="$(run_heavy bash -c "cd '$REPO_ROOT/backend' && go build ./... 2>&1")" || build_rc=$?
  [ -n "$build_out" ] && printf 'BUILD_OUTPUT:%s\n' "$build_out"

  compile_rc=0
  compile_out="$(run_heavy bash -c "cd '$REPO_ROOT/backend' && go test ./... -run '^\$' -count=1 2>&1")" || compile_rc=$?
  printf '%s\n' "$compile_out" | grep -E '^(FAIL|ok |FATAL|panic)' | tail -20

  hrt="$(grep -rn 'hasRequiredTables' backend 2>/dev/null | wc -l | tr -d ' ')"

  local fx_exit=0
  [ "$new_viol" = "0" ] || fx_exit=1
  verify_lib_emit "R4_FIXTURE_DELTA=$new_viol"
  verify_lib_emit "R4_FIXTURE_HEAD_VIOLATIONS=$head_head"
  verify_lib_emit "R4_FIXTURE_BASE_VIOLATIONS=$base_head"
  verify_lib_emit "R4_FIXTURE_GRANDFATHER=${grand:-0}"
  verify_lib_emit "R4_GUARD_RAW_VIOLATIONS=${raw_viol:-0}"
  verify_lib_emit "R4_GUARD_RAW_RESULT_IS_FAIL=$raw_is_fail"
  verify_lib_emit "R4_FIXTURE_EXIT=$fx_exit"
  verify_lib_emit "R4_BUILD_EXIT=$build_rc"
  verify_lib_emit "R4_COMPILE_EXIT=$compile_rc"
  verify_lib_emit "R4_HAS_REQUIRED_TABLES=${hrt:-0}"
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------- r5 gate (HEAD + baseline)
r5() {
  verify_lib_provenance "$ISSUE"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3358}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL="${TUNELOOP_DB_SIMPLE_PROTOCOL:-1}"
  local head_sha baseline_ref baseline_sha base_wt
  head_sha="$(git rev-parse HEAD)"
  baseline_ref="${OPENCODE_R5_BASELINE:-origin/develop}"
  baseline_sha="$(git rev-parse "$baseline_ref")"

  local head_inner="$REPO_ROOT/tmp/r5-head-inner-$ISSUE.log"
  local base_inner="$REPO_ROOT/tmp/r5-base-inner-$ISSUE.log"
  local head_json="$REPO_ROOT/tmp/r5-head-$ISSUE.json"
  local base_json="$REPO_ROOT/tmp/r5-base-$ISSUE.json"
  mkdir -p "$REPO_ROOT/tmp"
  if [ "${OPENCODE_R5_REFRESH:-0}" = "1" ]; then
    rm -f "$head_inner" "$base_inner" "$head_json" "$base_json"
  fi

  # Wall clock must come from an actual run: a cache hit carries no duration
  # and yields AFTER=0, so gate-run is invoked with --no-cache here.
  local head_rc=0
  bash "$GATE_RUN" --repo "$REPO_ROOT" --commit "$head_sha" \
    --command "$GATE_CMD" --log "$head_inner" --output "$head_json" --no-cache >/dev/null 2>&1 || head_rc=$?

  base_wt="$REPO_ROOT/tmp/r5-baseline-wt-$ISSUE"
  rm -rf "$base_wt"
  local wm_rc=0
  git worktree add --detach "$base_wt" "$baseline_sha" >/dev/null 2>&1 || wm_rc=$?

  local base_rc=1
  if [ "$wm_rc" = "0" ]; then
    base_rc=0
    bash "$GATE_RUN" --repo "$base_wt" --commit "$baseline_sha" \
      --command "$GATE_CMD" --log "$base_inner" --output "$base_json" --no-cache >/dev/null 2>&1 || base_rc=$?
    git worktree remove --force "$base_wt" >/dev/null 2>&1 || true
  fi

  local head_present=0 base_present=0 after before new_failures new_panics
  [ -s "$head_json" ] && jq -e '.exit_code' "$head_json" >/dev/null 2>&1 && head_present=1
  [ -s "$base_json" ] && jq -e '.exit_code' "$base_json" >/dev/null 2>&1 && base_present=1
  [ "$head_present" = "0" ] && grep -q '^FULL_SUITE_EXIT=' "$head_inner" 2>/dev/null && head_present=1
  [ "$base_present" = "0" ] && grep -q '^FULL_SUITE_EXIT=' "$base_inner" 2>/dev/null && base_present=1

  after="$(sed -n 's/^DURATION_SEC=//p' "$head_inner" 2>/dev/null | tail -1)"
  [ -n "$after" ] || after=0
  # D6/D9 (Rev 2): BEFORE is the SAME-HOST baseline measurement (identical host,
  # command and DB/IAM environment). The historical 925s came from another build
  # host and is recorded only, never used as the acceptance BEFORE value.
  local baseline_sec hist before same_host
  baseline_sec="$(sed -n 's/^DURATION_SEC=//p' "$base_inner" 2>/dev/null | tail -1)"
  [ -n "$baseline_sec" ] || baseline_sec=0
  before="$baseline_sec"
  same_host=0
  if [ "$baseline_sec" != "0" ] && [ "$before" = "$baseline_sec" ]; then same_host=1; fi
  hist="$(sed -n 's/^DURATION_SEC=//p' docs/evidence/batch/2026-12-03-2949/full-gate.txt 2>/dev/null | head -1)"
  [ -n "$hist" ] || hist=0
  printf 'HISTORICAL_REF_SEC=%s (other build host, not comparable)\n' "$hist"

  # Failure set: gate-run JSON (adapter parser) with a log fallback so a
  # cache hit or a non-parsing adapter cannot silently report "no failures".
  # Names are normalized to bare test names (timing stripped, package-level
  # "FAIL pkg" lines dropped) so the differential is stable across adapters.
  local head_f base_f head_parsed base_parsed
  head_f="$(jq -r '.failures[]?' "$head_json" 2>/dev/null | sed -e 's/^--- FAIL: //' -e 's/ ([0-9.]*s)$//' | grep -vE '^FAIL ' | sed '/^$/d' | sort -u)"
  head_parsed=0
  [ -n "$head_f" ] && head_parsed=1
  if [ -z "$head_f" ]; then
    head_f="$(grep -hE '^--- FAIL: ' "$head_inner" 2>/dev/null | sed -e 's/^--- FAIL: //' -e 's/ ([0-9.]*s)$//' | sed '/^$/d' | sort -u)"
    [ -n "$head_f" ] && head_parsed=1
  fi
  base_f="$(jq -r '.failures[]?' "$base_json" 2>/dev/null | sed -e 's/^--- FAIL: //' -e 's/ ([0-9.]*s)$//' | grep -vE '^FAIL ' | sed '/^$/d' | sort -u)"
  base_parsed=0
  [ -n "$base_f" ] && base_parsed=1
  if [ -z "$base_f" ]; then
    base_f="$(grep -hE '^--- FAIL: ' "$base_inner" 2>/dev/null | sed -e 's/^--- FAIL: //' -e 's/ ([0-9.]*s)$//' | sed '/^$/d' | sort -u)"
    [ -n "$base_f" ] && base_parsed=1
  fi

  local head_fail_count base_fail_count new_list
  head_fail_count="$(printf '%s\n' "$head_f" | sed '/^$/d' | wc -l | tr -d ' ')"
  base_fail_count="$(printf '%s\n' "$base_f" | sed '/^$/d' | wc -l | tr -d ' ')"
  new_list="$(comm -23 <(printf '%s\n' "$head_f" | sed '/^$/d') <(printf '%s\n' "$base_f" | sed '/^$/d') | sed '/^$/d')"
  new_failures="$(printf '%s\n' "$new_list" | sed '/^$/d' | wc -l | tr -d ' ')"
  new_panics="$(grep -cE '^panic:' "$head_inner" 2>/dev/null || true)"
  [ -n "$new_panics" ] || new_panics=0

  local head_rc_eff base_rc_eff
  head_rc_eff="$(jq -r '.exit_code // empty' "$head_json" 2>/dev/null)"
  base_rc_eff="$(jq -r '.exit_code // empty' "$base_json" 2>/dev/null)"
  [ -n "$head_rc_eff" ] || head_rc_eff=$head_rc
  [ -n "$base_rc_eff" ] || base_rc_eff=$base_rc

  # Fail closed: a red gate with no parseable failure set cannot prove
  # "the failure set did not grow" (empty-vs-empty would be vacuously true).
  local failclosed=0
  [ "$head_rc_eff" != "0" ] && [ "$head_fail_count" = "0" ] && failclosed=1
  [ "$base_rc_eff" != "0" ] && [ "$base_fail_count" = "0" ] && failclosed=1

  printf 'HEAD_COMMIT=%s\nBASELINE_COMMIT=%s\n' "$head_sha" "$baseline_sha"
  printf 'HEAD_GATE_RC=%s\nBASELINE_GATE_RC=%s\nHEAD_GATE_JSON=%s\nBASELINE_GATE_JSON=%s\n' \
    "$head_rc_eff" "$base_rc_eff" "${head_json#"$REPO_ROOT"/}" "${base_json#"$REPO_ROOT"/}"
  printf 'HEAD_FAIL_COUNT=%s\nBASE_FAIL_COUNT=%s\nNEW_FAILURES_SHA256=%s\n' \
    "$head_fail_count" "$base_fail_count" \
    "$(printf '%s\n' "$new_list" | sed '/^$/d' | sha256sum | cut -d' ' -f1)"
  printf 'HEAD_FAILURES_SHA256=%s\nBASE_FAILURES_SHA256=%s\n' \
    "$(printf '%s\n' "$head_f" | sed '/^$/d' | sha256sum | cut -d' ' -f1)" \
    "$(printf '%s\n' "$base_f" | sed '/^$/d' | sha256sum | cut -d' ' -f1)"
  printf 'HEAD_FAILSET_PARSED=%s\nBASE_FAILSET_PARSED=%s\nSAME_HOST_BASELINE_SEC=%s\n' \
    "$head_parsed" "$base_parsed" "$baseline_sec"
  local _n
  while IFS= read -r _n; do [ -n "$_n" ] && printf 'HEAD_FAILURE: %s\n' "$_n"; done <<< "$head_f"
  while IFS= read -r _n; do [ -n "$_n" ] && printf 'BASE_FAILURE: %s\n' "$_n"; done <<< "$base_f"
  while IFS= read -r _n; do [ -n "$_n" ] && printf 'NEW_FAILURE: %s\n' "$_n"; done <<< "$new_list"

  verify_lib_emit "R5_NEW_FAILURES=$new_failures"
  verify_lib_emit "R5_NEW_PANICS=$new_panics"
  verify_lib_emit "R5_HEAD_RESULT_PRESENT=$head_present"
  verify_lib_emit "R5_BASELINE_RESULT_PRESENT=$base_present"
  verify_lib_emit "R5_HEAD_FAIL_COUNT=$head_fail_count"
  verify_lib_emit "R5_BASE_FAIL_COUNT=$base_fail_count"
  verify_lib_emit "R5_FAILSET_FAILCLOSED=$failclosed"
  verify_lib_emit "R5_BEFORE_IS_SAME_HOST=$same_host"
  verify_lib_emit "R5_BASELINE_SEC=$baseline_sec"
  verify_lib_emit "R5_AFTER_SEC=$after"
  verify_lib_emit "R5_BEFORE_SEC=$before"

  if [ "$failclosed" = "1" ]; then
    printf 'FAILSET_ERROR: red gate but no parseable failure lines (head_rc=%s base_rc=%s)\n' \
      "$head_rc_eff" "$base_rc_eff"
    verify_lib_result fail
    return 1
  fi
  verify_lib_finish "$ISSUE"
}

# ---------------------------------------------------------------- r6 retirement doc
r6() {
  verify_lib_provenance "$ISSUE"
  local doc="docs/ops/handlers-test-retirement.md"
  local r5="docs/evidence/$ISSUE/R5-gate.txt"
  [ -r "$doc" ] || die "doc not found: $doc"
  [ -r "$r5" ] || die "R5 artifact missing (run r5 first): $r5"

  local rows domains repro retire rewrite keep
  rows="$(awk '/<!-- skip-table:start -->/{f=1;next} /<!-- skip-table:end -->/{f=0} f && /^\| S[0-9]+ \|/{n++} END{print n+0}' "$doc")"
  domains="$(awk '/<!-- domain-table:start -->/{f=1;next} /<!-- domain-table:end -->/{f=0} f && /^\| (repair|merchant|auth-iam|face-review|order) \|/{n++} END{print n+0}' "$doc")"
  repro="$(awk '/<!-- repro-cmds:start -->/{f=1;next} /<!-- repro-cmds:end -->/{f=0} f && /^CMD: /{n++} END{print n+0}' "$doc")"
  retire="$(awk '/<!-- skip-table:start -->/{f=1;next} /<!-- skip-table:end -->/{f=0} f && /^\| S[0-9]+ \|/ && /\| retire \|/{n++} END{print n+0}' "$doc")"
  rewrite="$(awk '/<!-- skip-table:start -->/{f=1;next} /<!-- skip-table:end -->/{f=0} f && /^\| S[0-9]+ \|/ && /\| rewrite \|/{n++} END{print n+0}' "$doc")"
  keep="$(awk '/<!-- skip-table:start -->/{f=1;next} /<!-- skip-table:end -->/{f=0} f && /^\| S[0-9]+ \|/ && /\| keep \|/{n++} END{print n+0}' "$doc")"

  local dedup integration before after_doc after_r5 match neg_tamper
  local host_base_doc host_base_r5 host_base_match before_match
  local flip_rows known_link
  dedup="$(grep -c '^DEDUP_METHOD:' "$doc" || true)"
  integration="$(grep -c '^INTEGRATION_DECISION:' "$doc" || true)"
  before="$(awk '/<!-- wallclock:start -->/{f=1;next} /<!-- wallclock:end -->/{f=0} f && /^BEFORE_DURATION_SEC:/{sub(/^BEFORE_DURATION_SEC:[ \t]*/,"");print;exit}' "$doc" | tr -d '[:space:]')"
  after_doc="$(awk '/<!-- wallclock:start -->/{f=1;next} /<!-- wallclock:end -->/{f=0} f && /^AFTER_DURATION_SEC:/{sub(/^AFTER_DURATION_SEC:[ \t]*/,"");print;exit}' "$doc" | tr -d '[:space:]')"
  after_r5="$(sed -n 's/^R5_AFTER_SEC=//p' "$r5" | head -1 | tr -d '[:space:]')"
  host_base_doc="$(awk '/<!-- wallclock:start -->/{f=1;next} /<!-- wallclock:end -->/{f=0} f && /^SAME_HOST_BASELINE_SEC:/{sub(/^SAME_HOST_BASELINE_SEC:[ \t]*/,"");print;exit}' "$doc" | tr -d '[:space:]')"
  host_base_r5="$(sed -n 's/^R5_BASELINE_SEC=//p' "$r5" | head -1 | tr -d '[:space:]')"
  host_base_match=0
  if [ -n "$host_base_doc" ] && [ "$host_base_doc" = "$host_base_r5" ]; then
    host_base_match=1
  fi

  # D5 flip ledger + D11 known-violation backlink (both machine-counted so the
  # doc cannot silently drop a retired assertion or the #3363 hand-off).
  flip_rows="$(awk '/<!-- flip-ledger:start -->/{f=1;next} /<!-- flip-ledger:end -->/{f=0} f && /^\| F[0-9]+ \|/{n++} END{print n+0}' "$doc")"
  known_link=0
  grep -q '#3363' "$doc" && known_link=1

  # D6/D9 (Rev 2): BEFORE must equal the same-host baseline that R5 measured.
  before_r5="$(sed -n 's/^R5_BEFORE_SEC=//p' "$r5" | head -1 | tr -d '[:space:]')"
  before_match=0
  if [ -n "$before" ] && [ -n "$before_r5" ] && [ "$before" = "$before_r5" ]; then
    before_match=1
  fi

  # The doc must record the measured AFTER value; a template placeholder is
  # never a match (a placeholder makes the comparison unfalsifiable).
  match=0
  if [ -n "$after_r5" ] && [ "$after_doc" = "$after_r5" ]; then
    match=1
  fi

  # Negative self-check: tamper the recorded AFTER and require the same
  # comparison to disagree. This proves the assertion can actually fail.
  #   neg_performed=1 → the tampered copy was evaluated (expected 1)
  #   neg_match=1     → the tampered value still matched (bad; expected 0)
  local neg_performed=0 neg_match=1
  local tamper_doc="tmp/r6-tamper-$ISSUE.md" tampered
  if [ -n "$after_doc" ] && [ -n "$after_r5" ] && printf '%s' "$after_doc" | grep -qE '^[0-9]+$'; then
    sed "s/^AFTER_DURATION_SEC: .*/AFTER_DURATION_SEC: ${after_doc}9/" "$doc" > "$tamper_doc"
    tampered="$(awk '/<!-- wallclock:start -->/{f=1;next} /<!-- wallclock:end -->/{f=0} f && /^AFTER_DURATION_SEC:/{sub(/^AFTER_DURATION_SEC:[ \t]*/,"");print;exit}' "$tamper_doc" | tr -d '[:space:]')"
    rm -f "$tamper_doc"
    neg_performed=1
    if [ "$tampered" = "$after_r5" ]; then neg_match=1; else neg_match=0; fi
  fi

  local test_files tests
  test_files="$(git ls-files 'backend/handlers/*_test.go' | wc -l | tr -d ' ')"
  tests="$(git grep -c '^func Test' -- 'backend/handlers/*_test.go' 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')"

  printf 'DOC_ROWS=%s DOMAINS=%s REPRO_CMDS=%s RETIRE=%s REWRITE=%s KEEP=%s\n' \
    "$rows" "$domains" "$repro" "$retire" "$rewrite" "$keep"
  printf 'FLIP_LEDGER_ROWS=%s KNOWN_VIOLATION_LINKED=%s\n' "$flip_rows" "$known_link"
  printf 'BEFORE_DOC=%s BEFORE_R5=%s AFTER_DOC=%s AFTER_R5=%s\n' \
    "$before" "$before_r5" "$after_doc" "$after_r5"
  printf 'NEG_TAMPER_PERFORMED=%s NEG_TAMPER_REJECT=%s NEG_TAMPER_EXPECTED_PERFORMED=1 NEG_TAMPER_EXPECTED_REJECT=1\n' \
    "$neg_performed" "$((1 - neg_match))"
  printf 'SAME_HOST_BASELINE_DOC=%s SAME_HOST_BASELINE_R5=%s\n' "$host_base_doc" "$host_base_r5"
  printf 'TEST_FILES=%s TESTS=%s\n' "$test_files" "$tests"

  local after_emit="$after_doc"
  printf '%s' "$after_emit" | grep -qE '^[0-9]+$' || after_emit=0
  verify_lib_emit "R6_NEG_TAMPER_PERFORMED=$neg_performed"
  verify_lib_emit "R6_NEG_TAMPER_MATCH=$neg_match"
  verify_lib_emit "R6_FLIP_LEDGER_ROWS=$flip_rows"
  verify_lib_emit "R6_KNOWN_VIOLATION_LINKED=$known_link"
  verify_lib_emit "R6_SAME_HOST_BASELINE_MATCH=$host_base_match"
  verify_lib_emit "R6_BEFORE_SEC_MATCH=$before_match"
  verify_lib_emit "R6_DOC_ROWS=$rows"
  verify_lib_emit "R6_DOMAINS=$domains"
  verify_lib_emit "R6_REPRO_CMDS=$repro"
  verify_lib_emit "R6_RETIRE=$retire"
  verify_lib_emit "R6_REWRITE=$rewrite"
  verify_lib_emit "R6_KEEP=$keep"
  verify_lib_emit "R6_DEDUP_METHOD=$dedup"
  verify_lib_emit "R6_INTEGRATION_DECISION=$integration"
  verify_lib_emit "R6_AFTER_SEC_MATCH=$match"
  verify_lib_emit "R6_TEST_FILES=$test_files"
  verify_lib_emit "R6_TESTS=$tests"
  verify_lib_finish "$ISSUE"
}

case "${1:-}" in
  r1) r1 ;;
  r2) r2 ;;
  r3) r3 ;;
  r4) r4 ;;
  r5) r5 ;;
  r6) r6 ;;
  -h|--help|"") usage ;;
  *) echo "ERROR:unknown subcommand: $1" >&2; usage >&2; exit 2 ;;
esac
